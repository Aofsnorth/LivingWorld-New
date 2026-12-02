// Bedrock Edition 26.66 Login JWT & Certificate Chain Parsing (Protocol 2225).
//
// Public invariants:
// - `parse_bedrock_login_payload_with_cape` resets `out_id` and `out_cd` before parsing, rejects
//   `AuthenticationType == 1` (Guest) and truncated/negative LE32 frames without panicking.
// - All extracted identity/client strings are bounded-copied into fixed inline buffers; base64url
//   decoding caps `SkinData` at 524,288 bytes and `CapeData` at 131,072 bytes before decoding.
// - Falls back to deterministic offline UUID v3 when identity is parsed without an explicit UUID.
namespace auth;

import std;
import json;
import core.auth.crypto;
import core.auth.types;

fn read_le32(buf: const u8[:], off: i64) -> i32, bool {
    if off < 0 || off + 4 > buf.len { return 0, false; }
    let b0: u32 = buf[off];
    let v:  u32 = b0
        | ((buf[off + 1] as u32) << 8)
        | ((buf[off + 2] as u32) << 16)
        | ((buf[off + 3] as u32) << 24);
    return v as! i32, true;
}

fn split_jwt_parts(jwt: const u8[:]) -> i64, i64, bool {
    var dot1: i64 = -1;
    var dot2: i64 = -1;
    for i in jwt.len {
        if jwt[i] == '.' {
            if dot1 < 0 { dot1 = i; }
            else { dot2 = i; break; }
        }
    }
    if dot1 <= 0 || dot2 <= dot1 + 1 { return -1, -1, false; }
    return dot1, dot2, true;
}

fn decode_jwt_part(part: const u8[:], out: u8[>..]&) -> bool {
    if part.len == 0 { return false; }
    return base64url_decode(part, out);
}

fn extract_json_string(raw_json: const u8[:], key: const u8[:], out: u8[>..]&) -> bool {
    var buf: u8[>..] = [];
    buf.append(raw_json);
    var doc:     json::Node[>..] = [];
    var decoded: u8[>..]         = [];
    let root, _ = json::parse(buf, doc, decoded);
    if root {
        var kbuf: u8[>..] = [];
        kbuf.append(key);
        let s, ok = json::as_string(json::member(root, kbuf));
        if ok && s.len > 0 {
            out.append(s);
            return true;
        }
    }
    // Fallback substring scan for partial/nested JSON snippets (backwards compat).
    var needle: u8[>..] = [];
    format(needle, "\"", key, "\":\"");
    if raw_json.len < needle.len { return false; }
    var pos: i64 = -1;
    var i:   i64 = 0;
    while i + needle.len <= raw_json.len {
        if raw_json[i..i + needle.len] == needle {
            pos = i + needle.len;
            break;
        }
        i++;
    }
    if pos < 0 { return false; }
    var end = pos;
    while end < raw_json.len && raw_json[end] != '"' { end++; }
    if end <= pos { return false; }
    out.append(raw_json[pos..end]);
    return true;
}

// Parse Bedrock Xbox Live JWT (header.payload.signature) to extract displayName/xname and XUID/xid claims.
fn parse_bedrock_jwt_identity(jwt: const u8[:], out_display_name: u8[>..]&, out_xuid: u8[>..]&) -> bool {
    let dot1, dot2, ok = split_jwt_parts(jwt);
    if !ok { return false; }
    var payload_json: u8[>..] = [];
    if !decode_jwt_part(jwt[dot1 + 1..dot2], payload_json) { return false; }

    var doc:     json::Node[>..] = [];
    var decoded: u8[>..]         = [];
    let root, _ = json::parse(payload_json, doc, decoded);
    if root {
        // Modern 1.26.x OIDC claims (xname, xid)
        let xname, has_xname = json::as_string(json::member(root, "xname"));
        if has_xname && xname.len > 0 {
            out_display_name.append(xname);
            let xid, has_xid = json::as_string(json::member(root, "xid"));
            if has_xid { out_xuid.append(xid); }
            return true;
        }
        // Flat top-level displayName / XUID
        let flat_dn, has_flat = json::as_string(json::member(root, "displayName"));
        if has_flat && flat_dn.len > 0 {
            out_display_name.append(flat_dn);
            let x, has_x = json::as_string(json::member(root, "XUID"));
            if has_x { out_xuid.append(x); }
            return true;
        }
    }
    let ok1 = extract_json_string(payload_json, "displayName", out_display_name);
    let _ = extract_json_string(payload_json, "XUID", out_xuid);
    return ok1;
}

fn parse_certificate_chain_array(chain_node: json::Node?, out_id: BedrockIdentityData&, merge_title_only: bool) -> bool {
    guard chain_node else { return false; }
    var found = false;
    var cur = chain_node.first;
    while cur {
        let jwt_s, ok_s = json::as_string(cur);
        if ok_s && jwt_s.len > 0 {
            let dot1, dot2, ok_jwt = split_jwt_parts(jwt_s);
            if ok_jwt {
                if !merge_title_only && out_id.client_pub_b64.len == 0 {
                    var hdr_buf: u8[>..] = [];
                    if decode_jwt_part(jwt_s[..dot1], hdr_buf) {
                        var hdoc: json::Node[>..] = [];
                        var hdec: u8[>..]         = [];
                        let hroot, _ = json::parse(hdr_buf, hdoc, hdec);
                        let x5u, ok_x = json::as_string(json::member(hroot, "x5u"));
                        if ok_x && x5u.len > 0 { copy_s192(out_id.client_pub_b64, x5u); }
                    }
                }
                var pay_buf: u8[>..] = [];
                if decode_jwt_part(jwt_s[dot1 + 1..dot2], pay_buf) {
                    var pdoc: json::Node[>..] = [];
                    var pdec: u8[>..]         = [];
                    let proot, _ = json::parse(pay_buf, pdoc, pdec);
                    if proot {
                        if !merge_title_only {
                            let ipk, ok_ipk = json::as_string(json::member(proot, "identityPublicKey"));
                            if ok_ipk && ipk.len > 0 { copy_s192(out_id.client_pub_b64, ipk); }
                        }
                        let extra = json::member(proot, "extraData");
                        if extra {
                            let tid, ok_tid = json::as_string(json::member(extra, "titleId"));
                            let xuid, ok_x = json::as_string(json::member(extra, "XUID"));
                            if merge_title_only {
                                if ok_tid && tid.len > 0 && (!ok_x || xuid == out_id.xuid) {
                                    copy_s24(out_id.title_id, tid);
                                }
                            } else {
                                let dn, ok_dn = json::as_string(json::member(extra, "displayName"));
                                let idu, ok_idu = json::as_string(json::member(extra, "identity"));
                                if ok_dn && dn.len > 0 {
                                    copy_s32(out_id.display_name, dn);
                                    found = true;
                                }
                                if ok_idu && idu.len > 0 { copy_s40(out_id.identity_uuid, idu); }
                                if ok_x && xuid.len > 0 { copy_s32(out_id.xuid, xuid); }
                                if ok_tid && tid.len > 0 { copy_s24(out_id.title_id, tid); }
                            }
                        }
                    }
                }
            }
        }
        cur .= cur.next;
    }
    return found;
}

fn parse_bedrock_client_data_jwt(
    raw_token:     const u8[:],
    out_cd:        BedrockClientData&,
    out_skin_rgba: u8[>..]&,
    out_cape_rgba: u8[>..]&,
) -> bool {
    let dot1, dot2, ok = split_jwt_parts(raw_token);
    if !ok { return false; }
    var pay: u8[>..] = [];
    if !decode_jwt_part(raw_token[dot1 + 1..dot2], pay) { return false; }

    var doc:     json::Node[>..] = [];
    var decoded: u8[>..]         = [];
    let root, _ = json::parse(pay, doc, decoded);
    guard root else { return false; }

    let sid, ok_sid = json::as_string(json::member(root, "SkinId"));
    if ok_sid { copy_s128(out_cd.skin_id, sid); }
    let sw, ok_sw = json::as_i64(json::member(root, "SkinImageWidth"));
    if ok_sw { out_cd.skin_width = sw as i32; }
    let sh, ok_sh = json::as_i64(json::member(root, "SkinImageHeight"));
    if ok_sh { out_cd.skin_height = sh as i32; }
    let scol, ok_scol = json::as_string(json::member(root, "SkinColor"));
    if ok_scol { copy_s16(out_cd.skin_color, scol); }
    let arm, ok_arm = json::as_string(json::member(root, "ArmSize"));
    if ok_arm { copy_s16(out_cd.arm_size, arm); }

    let sdata, ok_sdata = json::as_string(json::member(root, "SkinData"));
    if ok_sdata && sdata.len > 0 && sdata.len <= 524288 {
        let _ = base64url_decode(sdata, out_skin_rgba);
    }

    let cid, ok_cid = json::as_string(json::member(root, "CapeId"));
    if ok_cid { copy_s64(out_cd.cape_id, cid); }
    let cw, ok_cw = json::as_i64(json::member(root, "CapeImageWidth"));
    if ok_cw { out_cd.cape_width = cw as i32; }
    let ch, ok_ch = json::as_i64(json::member(root, "CapeImageHeight"));
    if ok_ch { out_cd.cape_height = ch as i32; }
    let cdata, ok_cdata = json::as_string(json::member(root, "CapeData"));
    if ok_cdata && cdata.len > 0 && cdata.len <= 131072 {
        let _ = base64url_decode(cdata, out_cape_rgba);
    }

    let dos, ok_dos = json::as_i64(json::member(root, "DeviceOS"));
    if ok_dos { out_cd.device_os = dos as i32; }
    let did, ok_did = json::as_string(json::member(root, "DeviceId"));
    if ok_did { copy_s64(out_cd.device_id, did); }
    let dmod, ok_dmod = json::as_string(json::member(root, "DeviceModel"));
    if ok_dmod { copy_s64(out_cd.device_model, dmod); }
    let gv, ok_gv = json::as_string(json::member(root, "GameVersion"));
    if ok_gv { copy_s32(out_cd.game_version, gv); }
    let lang, ok_lang = json::as_string(json::member(root, "LanguageCode"));
    if ok_lang { copy_s16(out_cd.language_code, lang); }
    let srv, ok_srv = json::as_string(json::member(root, "ServerAddress"));
    if ok_srv { copy_s96(out_cd.server_address, srv); }
    let tpn, ok_tpn = json::as_string(json::member(root, "ThirdPartyName"));
    if ok_tpn { copy_s32(out_cd.third_party_name, tpn); }
    let ssid, ok_ssid = json::as_string(json::member(root, "SelfSignedId"));
    if ok_ssid { copy_s40(out_cd.self_signed_id, ssid); }
    let pfid, ok_pfid = json::as_string(json::member(root, "PlayFabId"));
    if ok_pfid { copy_s32(out_cd.playfab_id, pfid); }

    let crid, ok_crid = json::as_i64(json::member(root, "ClientRandomId"));
    if ok_crid { out_cd.client_random_id = crid; }
    let cim, ok_cim = json::as_i64(json::member(root, "CurrentInputMode"));
    if ok_cim { out_cd.current_input_mode = cim as i32; }
    let dim, ok_dim = json::as_i64(json::member(root, "DefaultInputMode"));
    if ok_dim { out_cd.default_input_mode = dim as i32; }
    let gs, ok_gs = json::as_i64(json::member(root, "GuiScale"));
    if ok_gs { out_cd.gui_scale = gs as i32; }

    let ps, ok_ps = json::as_bool(json::member(root, "PersonaSkin"));
    if ok_ps { out_cd.persona_skin = ps; }
    let pr, ok_pr = json::as_bool(json::member(root, "PremiumSkin"));
    if ok_pr { out_cd.premium_skin = pr; }
    let tr, ok_tr = json::as_bool(json::member(root, "TrustedSkin"));
    if ok_tr { out_cd.trusted_skin = tr; }
    return true;
}

// Parse full Bedrock 26.66 / Protocol 2225 Login ConnectionRequest bytes including CapeData:
//   LE32(chain_json_len) + chain_json + LE32(raw_token_len) + raw_token (ClientData JWT).
// Supports Protocol 2225 OIDC `Token` (xname/xid/cpk/leguuid) and SelfSigned `Certificate`/`chain` extraData.
fn parse_bedrock_login_payload_with_cape(
    conn_req:      const u8[:],
    out_id:        BedrockIdentityData&,
    out_cd:        BedrockClientData&,
    out_skin_rgba: u8[>..]&,
    out_cape_rgba: u8[>..]&,
) -> bool {
    out_id = BedrockIdentityData {};
    out_cd = BedrockClientData {};

    let chain_len_i, ok1 = read_le32(conn_req, 0);
    if !ok1 || chain_len_i <= 0 { return false; }
    let chain_len = chain_len_i as i64;
    if 4 + chain_len > conn_req.len { return false; }
    let chain_bytes = conn_req[4..4 + chain_len];

    var chain_buf: u8[>..] = [];
    chain_buf.append(chain_bytes);
    var doc:     json::Node[>..] = [];
    var decoded: u8[>..]         = [];
    let root, _ = json::parse(chain_buf, doc, decoded);
    guard root else { return false; }

    let atype, ok_at = json::as_i64(json::member(root, "AuthenticationType"));
    if ok_at {
        out_id.auth_type = atype as i32;
        if atype == 1 { return false; } // Guest authentication unsupported (gophertunnel request.go:277)
    }

    var got_identity = false;
    let tok_s, ok_tok = json::as_string(json::member(root, "Token"));
    if ok_tok && tok_s.len > 0 {
        let dot1, dot2, ok_jwt = split_jwt_parts(tok_s);
        if ok_jwt {
            var pay: u8[>..] = [];
            if decode_jwt_part(tok_s[dot1 + 1..dot2], pay) {
                var tdoc: json::Node[>..] = [];
                var tdec: u8[>..]         = [];
                let troot, _ = json::parse(pay, tdoc, tdec);
                if troot {
                    let xname, ok_xn = json::as_string(json::member(troot, "xname"));
                    let xid, ok_xi = json::as_string(json::member(troot, "xid"));
                    let cpk, ok_cpk = json::as_string(json::member(troot, "cpk"));
                    let leguuid, ok_lu = json::as_string(json::member(troot, "leguuid"));
                    let mid, ok_mid = json::as_string(json::member(troot, "mid"));
                    let tid, ok_tid = json::as_string(json::member(troot, "tid"));
                    if ok_xn && xname.len > 0 {
                        copy_s32(out_id.display_name, xname);
                        out_id.is_oidc = true;
                        got_identity = true;
                    }
                    if ok_xi && xid.len > 0 { copy_s32(out_id.xuid, xid); }
                    if ok_cpk && cpk.len > 0 { copy_s192(out_id.client_pub_b64, cpk); }
                    if ok_mid && mid.len > 0 { copy_s32(out_id.playfab_id, mid); }
                    if ok_tid && tid.len > 0 { copy_s16(out_id.playfab_title_id, tid); }
                    if ok_lu && leguuid.len > 0 {
                        copy_s40(out_id.identity_uuid, leguuid);
                    } else if ok_xi && xid.len > 0 {
                        var derived: u8[>..] = [];
                        bedrock_identity_from_xuid(xid, derived);
                        copy_s40(out_id.identity_uuid, derived);
                    }
                }
            }
        }
    }

    // Parse Certificate (stringified JSON {"chain":[...]}) or direct {"chain":[...]}.
    let cert_str, ok_cert_str = json::as_string(json::member(root, "Certificate"));
    if ok_cert_str && cert_str.len > 0 {
        var cbuf: u8[>..] = [];
        cbuf.append(cert_str);
        var cdoc: json::Node[>..] = [];
        var cdec: u8[>..]         = [];
        let croot, _ = json::parse(cbuf, cdoc, cdec);
        let chain_arr = json::member(croot, "chain");
        if parse_certificate_chain_array(chain_arr, out_id, got_identity) {
            got_identity = true;
        }
    } else {
        let cert_obj = json::member(root, "Certificate");
        let chain_arr = if cert_obj { json::member(cert_obj, "chain") } else { json::member(root, "chain") };
        if parse_certificate_chain_array(chain_arr, out_id, got_identity) {
            got_identity = true;
        }
    }

    // Fallback offline UUID if identity_uuid is still empty and display_name is known.
    if got_identity && out_id.identity_uuid.len == 0 {
        var off_uuid: u8[>..] = [];
        generate_offline_uuid(out_id.display_name, off_uuid);
        copy_s40(out_id.identity_uuid, off_uuid);
    }

    // Parse optional trailing LE32 RawToken (ClientData JWT).
    let raw_off = 4 + chain_len;
    if raw_off < conn_req.len {
        if raw_off + 4 > conn_req.len { return false; }
        let raw_len_i, ok2 = read_le32(conn_req, raw_off);
        if !ok2 || raw_len_i < 0 { return false; }
        let raw_len = raw_len_i as i64;
        if raw_off + 4 + raw_len > conn_req.len { return false; }
        if raw_len > 0 {
            let _ = parse_bedrock_client_data_jwt(
                conn_req[raw_off + 4..raw_off + 4 + raw_len], out_cd, out_skin_rgba, out_cape_rgba,
            );
        }
    }
    return got_identity;
}

// Wrapper preserving the 4-argument signature for callers that do not need CapeData RGBA bytes.
fn parse_bedrock_login_payload(
    conn_req:      const u8[:],
    out_id:        BedrockIdentityData&,
    out_cd:        BedrockClientData&,
    out_skin_rgba: u8[>..]&,
) -> bool {
    var unused_cape: u8[>..] = [];
    return parse_bedrock_login_payload_with_cape(conn_req, out_id, out_cd, out_skin_rgba, unused_cape);
}
