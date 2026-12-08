// Bedrock Edition 26.66 Login JWT & Certificate Chain Parsing & ES384 Verification (Protocol 2225).
// Invariants: `parse_*` functions are structural/claim parsers ONLY (never crypto auth); callers needing
// authenticity MUST call `verify_bedrock_*_es384` (`alg == "ES384"`, on-curve P-384 SPKI, 96B R||S sig).
// `parse_bedrock_login_payload_with_cape` resets outputs, rejects Guest (`AuthenticationType == 1`) and
// truncated/negative LE32 frames, caps SkinData (512 KiB) / CapeData (128 KiB), and falls back to offline UUID v3.
namespace auth;

import std;
import os;
import json;
import core.auth.crypto;
import core.auth.types;

const MAX_JWT_PART_LEN:          i64 = 2097152; // 2 MiB ceiling (covers ClientData with 512 KiB skin + 128 KiB cape)
const MAX_JWT_HDR_LEN:           i64 = 16384;   // 16 KiB ceiling for JWT header / signature / identity JWT segments
const MAX_CERT_CHAIN_LEN:        i64 = 8;       // Bedrock chains have 1-3 links; cap at 8 to prevent chain-flood DoS
const MAX_LOGIN_CHAIN_BYTES:     i64 = 262144;  // 256 KiB ceiling for LE32 chain JSON frame (8 links + OIDC Token)
const MAX_LOGIN_RAW_TOKEN_BYTES: i64 = 4194304; // 4 MiB ceiling for trailing LE32 ClientData JWT frame
const JWT_TIME_SKEW_SEC:         i64 = 300;     // 5-minute RFC 7519 clock-skew leeway for nbf/exp checks
const ES384_SIG_LEN:             i64 = 96;      // Raw R(48) || S(48) JWS ES384 signature length
const P384_SPKI_DER_LEN:         i64 = 120;     // SubjectPublicKeyInfo DER length for uncompressed P-384 key

// Hoisted non-aliasing module-level scratch buffers for transient JWT/JSON/SPKI decoding.
// All json::Node[>..] buffers remain local to preserve Goose §5.1 alias safety.
var g_bauth_hdr_buf:          u8[>..] = [];
var g_bauth_hdr_dec:          u8[>..] = [];
var g_bauth_sig_chk_buf:      u8[>..] = [];
var g_bauth_spki_der:         u8[>..] = [];
var g_bauth_unused_x5u:       u8[>..] = [];
var g_bauth_verify_pub96:     u8[>..] = [];
var g_bauth_verify_sig:       u8[>..] = [];
var g_bauth_vchain_x5u:       u8[>..] = [];
var g_bauth_vchain_x5u_pub:   u8[>..] = [];
var g_bauth_vchain_pay:       u8[>..] = [];
var g_bauth_vchain_pdec:      u8[>..] = [];
var g_bauth_vchain_pub:       u8[>..] = [];
var g_bauth_id_pay:           u8[>..] = [];
var g_bauth_id_dec:           u8[>..] = [];
var g_bauth_pchain_x5u:       u8[>..] = [];
var g_bauth_pchain_pay:       u8[>..] = [];
var g_bauth_pchain_pdec:      u8[>..] = [];
var g_bauth_cd_pay:           u8[>..] = [];
var g_bauth_cd_dec:           u8[>..] = [];
var g_bauth_login_chain:      u8[>..] = [];
var g_bauth_login_dec:        u8[>..] = [];
var g_bauth_login_tok:        u8[>..] = [];
var g_bauth_login_cert_str:   u8[>..] = [];
var g_bauth_login_chain_flat: u8[>..] = [];
var g_bauth_tok_pay:          u8[>..] = [];
var g_bauth_tok_dec:          u8[>..] = [];
var g_bauth_cert_buf:         u8[>..] = [];
var g_bauth_cert_dec:         u8[>..] = [];
var g_bauth_cert_flat:        u8[>..] = [];
var g_bauth_uuid_tmp:         u8[>..] = [];
var g_bauth_xid_tmp:          u8[>..] = [];
var g_bauth_unused_cape:      u8[>..] = [];

fn read_le32(buf: const u8[:], off: i64) -> i32, bool {
    if off < 0 || off + 4 > buf.len { return 0, false; }
    let b0: u32 = buf[off];
    let v:  u32 = b0
        | ((buf[off + 1] as u32) << 8)
        | ((buf[off + 2] as u32) << 16)
        | ((buf[off + 3] as u32) << 24);
    return v as! i32, true;
}

// Split compact JWS into strictly 3 non-empty dot-separated parts (header.payload.signature).
fn split_jwt_parts_ex(jwt: const u8[:], require_sig: bool) -> i64, i64, bool {
    var dot1: i64 = -1;
    var dot2: i64 = -1;
    for i in jwt.len {
        if jwt[i] == '.' {
            if dot1 < 0 { dot1 = i; }
            else if dot2 < 0 { dot2 = i; }
            else { return -1, -1, false; }
        }
    }
    if dot1 <= 0 || dot2 <= dot1 + 1 || (require_sig && dot2 + 1 >= jwt.len) { return -1, -1, false; }
    return dot1, dot2, true;
}

fn split_jwt_parts(jwt: const u8[:]) -> i64, i64, bool {
    return split_jwt_parts_ex(jwt, true);
}

fn decode_jwt_part(part: const u8[:], out: u8[>..]&) -> bool {
    if part.len == 0 || part.len > MAX_JWT_PART_LEN { return false; }
    let before = out.len;
    if !base64url_decode(part, out) { return false; }
    return out.len > before;
}

fn ascii_lower(b: u8) -> u8 {
    if b >= 'A' && b <= 'Z' { return b + 32; }
    return b;
}

fn is_alg_none(alg: const u8[:]) -> bool {
    if alg.len != 4 { return false; }
    return ascii_lower(alg[0]) == 'n'
        && ascii_lower(alg[1]) == 'o'
        && ascii_lower(alg[2]) == 'n'
        && ascii_lower(alg[3]) == 'e';
}

// Validate compact JWS header Base64URL/JSON and `alg` (rejects empty/`"none"`); optionally extracts `x5u`.
fn validate_jwt_header(hdr_part: const u8[:], require_es384: bool, out_x5u: u8[>..]&) -> bool {
    if hdr_part.len == 0 || hdr_part.len > MAX_JWT_HDR_LEN { return false; }
    g_bauth_hdr_buf.clear();
    if !decode_jwt_part(hdr_part, g_bauth_hdr_buf) { return false; }
    var hdoc: json::Node[>..] = [];
    g_bauth_hdr_dec.clear();
    let hroot, _ = json::parse(g_bauth_hdr_buf, hdoc, g_bauth_hdr_dec);
    guard hroot else { return false; }
    let alg, ok_alg = json::as_string(json::member(hroot, "alg"));
    if !ok_alg || alg.len == 0 || is_alg_none(alg) { return false; }
    if require_es384 && alg != "ES384" { return false; }
    let x5u, ok_x = json::as_string(json::member(hroot, "x5u"));
    if ok_x && x5u.len > 0 { out_x5u.append(x5u); }
    return true;
}

// Structural check that JWS signature segment is bounded, non-empty Base64URL (not crypto verification).
fn validate_jwt_sig_encoding(sig_part: const u8[:]) -> bool {
    if sig_part.len == 0 || sig_part.len > MAX_JWT_HDR_LEN { return false; }
    g_bauth_sig_chk_buf.clear();
    return decode_jwt_part(sig_part, g_bauth_sig_chk_buf);
}

// Decode a Base64-encoded X.509 SPKI DER P-384 public key into a validated 96-byte on-curve key.
fn decode_p384_spki_b64(spki_b64: const u8[:], out_pub96: u8[>..]&) -> bool {
    if spki_b64.len == 0 || spki_b64.len > 256 { return false; }
    g_bauth_spki_der.clear();
    if !decode_jwt_part(spki_b64, g_bauth_spki_der) { return false; }
    if g_bauth_spki_der.len != P384_SPKI_DER_LEN { return false; }
    return p384_spki_to_pub(g_bauth_spki_der, out_pub96);
}

// Verify Bedrock ES384 JWS (`alg == "ES384"`, on-curve P-384 SPKI, 96B raw R||S sig over `hdr.pay`).
fn verify_bedrock_jwt_es384(jwt: const u8[:], spki_b64: const u8[:]) -> bool {
    let dot1, dot2, ok = split_jwt_parts_ex(jwt, true);
    if !ok { return false; }
    if dot2 - (dot1 + 1) > MAX_JWT_PART_LEN { return false; }
    if jwt.len - (dot2 + 1) > MAX_JWT_HDR_LEN { return false; }
    g_bauth_unused_x5u.clear();
    if !validate_jwt_header(jwt[..dot1], true, g_bauth_unused_x5u) { return false; }
    g_bauth_verify_pub96.clear();
    if !decode_p384_spki_b64(spki_b64, g_bauth_verify_pub96) { return false; }
    if g_bauth_unused_x5u.len > 0 {
        var hdr_pub96: u8[>..] = [];
        if !decode_p384_spki_b64(g_bauth_unused_x5u, hdr_pub96) { return false; }
        if hdr_pub96 != g_bauth_verify_pub96 { return false; }
    }
    g_bauth_verify_sig.clear();
    if !decode_jwt_part(jwt[dot2 + 1..], g_bauth_verify_sig) { return false; }
    if g_bauth_verify_sig.len != ES384_SIG_LEN { return false; }
    return p384_verify_es384(g_bauth_verify_pub96, jwt[..dot2], g_bauth_verify_sig);
}

// Validate JWT `nbf`/`exp`/`iat` numeric claims (5-minute RFC 7519 clock-skew leeway).
// When `require_bounds` is true, both `nbf` and `exp` MUST be present and wall clock MUST be valid (`now_sec > 0`).
fn check_jwt_time_claims_ex(proot: json::Node?, require_bounds: bool) -> bool {
    let now_sec = time_ns() / 1000000000;
    if require_bounds && now_sec <= 0 { return false; }
    var has_nbf = false;
    var has_exp = false;
    var nbf_val: i64 = 0;
    let nbf_node = json::member(proot, "nbf");
    if nbf_node {
        let nbf, ok_nbf = json::as_i64(json::member(proot, "nbf"));
        if !ok_nbf || nbf < 0 { return false; }
        if now_sec > 0 && now_sec + JWT_TIME_SKEW_SEC < nbf { return false; }
        has_nbf = true;
        nbf_val = nbf;
    }
    let exp_node = json::member(proot, "exp");
    if exp_node {
        let exp, ok_exp = json::as_i64(json::member(proot, "exp"));
        if !ok_exp || exp <= 0 { return false; }
        if has_nbf && exp < nbf_val { return false; }
        if now_sec > 0 && now_sec - JWT_TIME_SKEW_SEC > exp { return false; }
        has_exp = true;
    }
    let iat_node = json::member(proot, "iat");
    if iat_node {
        let iat, ok_iat = json::as_i64(json::member(proot, "iat"));
        if !ok_iat || iat < 0 { return false; }
        if now_sec > 0 && now_sec + JWT_TIME_SKEW_SEC < iat { return false; }
    }
    if require_bounds && (!has_nbf || !has_exp) { return false; }
    return true;
}

// Validate JWT `nbf`/`exp`/`iat` numeric claims when present (5-minute RFC 7519 clock-skew leeway).
// Used by unverified offline/structural parsers; authenticated ES384 verification uses `check_jwt_time_claims_ex(..., true)`.
fn check_jwt_time_claims(proot: json::Node?) -> bool {
    return check_jwt_time_claims_ex(proot, false);
}

// Verify one ES384 certificate chain link using disjoint module-level scratch buffers.
// Compares decoded 96-byte P-384 public keys, enforces mandatory nbf/exp bounds, and rejects pre-root/non-leaf extraData.
fn verify_cert_chain_link(
    jwt_s:            const u8[:],
    link_idx:         i64,
    is_intermediate:  bool,
    prev_ipk:         u8[..192]&,
    prev_pub96:       u8[>..]&,
    trusted_root_pub: const u8[:],
    root_idx:         i64&,
) -> bool {
    let dot1, dot2, ok_jwt = split_jwt_parts_ex(jwt_s, true);
    if !ok_jwt { return false; }
    if dot2 - (dot1 + 1) > MAX_JWT_HDR_LEN { return false; }

    g_bauth_vchain_x5u.clear();
    g_bauth_vchain_x5u_pub.clear();
    g_bauth_vchain_pay.clear();
    g_bauth_vchain_pdec.clear();
    g_bauth_vchain_pub.clear();

    if !validate_jwt_header(jwt_s[..dot1], true, g_bauth_vchain_x5u) { return false; }
    if g_bauth_vchain_x5u.len == 0 { return false; }
    if !decode_p384_spki_b64(g_bauth_vchain_x5u, g_bauth_vchain_x5u_pub) { return false; }

    if link_idx > 0 && g_bauth_vchain_x5u_pub != prev_pub96 { return false; }
    if !verify_bedrock_jwt_es384(jwt_s, g_bauth_vchain_x5u) { return false; }
    if trusted_root_pub.len > 0 && g_bauth_vchain_x5u_pub == trusted_root_pub && root_idx < 0 {
        root_idx = link_idx;
    }

    if !decode_jwt_part(jwt_s[dot1 + 1..dot2], g_bauth_vchain_pay) { return false; }
    var pdoc: json::Node[>..] = [];
    let proot, _ = json::parse(g_bauth_vchain_pay, pdoc, g_bauth_vchain_pdec);
    guard proot else { return false; }

    if !check_jwt_time_claims_ex(proot, true) { return false; }
    if (root_idx < 0 || is_intermediate) && json::member(proot, "extraData") { return false; }
    if is_intermediate {
        let ca, ok_ca = json::as_bool(json::member(proot, "certificateAuthority"));
        if !ok_ca || !ca { return false; }
    } else if json::member(proot, "certificateAuthority") {
        let ca, ok_ca = json::as_bool(json::member(proot, "certificateAuthority"));
        if !ok_ca || ca { return false; }
    }

    let ipk, ok_ipk = json::as_string(json::member(proot, "identityPublicKey"));
    if !ok_ipk || ipk.len == 0 || ipk.len > 192 { return false; }
    var next_ipk: u8[..192] = "";
    copy_s192(next_ipk, ipk);
    if !decode_p384_spki_b64(next_ipk, g_bauth_vchain_pub) { return false; }

    prev_pub96.clear();
    prev_pub96.append(g_bauth_vchain_pub);
    copy_s192(prev_ipk, next_ipk);
    return true;
}

// Snapshot up to MAX_CERT_CHAIN_LEN non-empty JWT strings from `chain_node` into caller-cleared `flat`.
fn snapshot_chain_jwts(
    chain_node: json::Node?,
    flat:       u8[>..]&,
    starts:     i64[8]&,
    ends:       i64[8]&,
) -> i64, bool {
    if !aucr_is_json_arr(chain_node) { return 0, false; }
    guard chain_node else { return 0, false; }
    var count: i64 = 0;
    var cur = chain_node.first;
    while cur {
        if count >= MAX_CERT_CHAIN_LEN { return 0, false; }
        let jwt_s, ok_s = json::as_string(cur);
        if !ok_s || jwt_s.len == 0 || jwt_s.len > MAX_LOGIN_CHAIN_BYTES { return 0, false; }
        starts[count] = flat.len;
        flat.append(jwt_s);
        ends[count] = flat.len;
        count++;
        cur .= cur.next;
    }
    return count, true;
}

// Verify Bedrock certificate `chain` (1..MAX_CERT_CHAIN_LEN ES384 links, x5u continuity, required non-empty trusted root)
// and append the final leaf `identityPublicKey` (Base64 SPKI) into `out_leaf_pub_b64`.
fn verify_bedrock_certificate_chain_es384(
    chain_node:            json::Node?,
    trusted_root_spki_b64: const u8[:],
    out_leaf_pub_b64:      u8[>..]&,
) -> bool {
    if trusted_root_spki_b64.len == 0 { return false; }
    // Snapshot chain JWTs into one local buffer so `chain_node` dies before global scratch `.clear()` (§5.1).
    var jwt_flat:   u8[>..] = [];
    var jwt_starts: i64[8]  = [0; 8];
    var jwt_ends:   i64[8]  = [0; 8];
    let link_count, ok_snap = snapshot_chain_jwts(chain_node, jwt_flat, jwt_starts, jwt_ends);
    if !ok_snap || link_count == 0 { return false; }

    var trusted_root_pub: u8[>..] = [];
    if !decode_p384_spki_b64(trusted_root_spki_b64, trusted_root_pub) { return false; }

    var prev_ipk:   u8[..192] = "";
    var prev_pub96: u8[>..]   = [];
    var root_idx:   i64       = -1;
    for i in link_count {
        if !verify_cert_chain_link(
            jwt_flat[jwt_starts[i]..jwt_ends[i]], i, i + 1 < link_count, prev_ipk, prev_pub96, trusted_root_pub, root_idx,
        ) {
            return false;
        }
    }
    if prev_ipk.len == 0 || root_idx < 0 { return false; }
    out_leaf_pub_b64.append(prev_ipk);
    return true;
}

// Cryptographically verify a Bedrock ClientData RawToken JWT with the verified client leaf P-384 key.
fn verify_bedrock_client_data_es384(raw_token: const u8[:], client_pub_spki_b64: const u8[:]) -> bool {
    return verify_bedrock_jwt_es384(raw_token, client_pub_spki_b64);
}

// Unverified structural parser for Bedrock Xbox Live / OIDC JWT (displayName/xname, XUID/xid).
fn parse_bedrock_jwt_identity(jwt: const u8[:], out_display_name: u8[>..]&, out_xuid: u8[>..]&) -> bool {
    let dot1, dot2, ok = split_jwt_parts_ex(jwt, false);
    if !ok { return false; }
    g_bauth_unused_x5u.clear();
    if !validate_jwt_header(jwt[..dot1], false, g_bauth_unused_x5u) { return false; }
    if !validate_jwt_sig_encoding(jwt[dot2 + 1..]) { return false; }
    if dot2 - (dot1 + 1) > MAX_JWT_HDR_LEN { return false; }

    g_bauth_id_pay.clear();
    if !decode_jwt_part(jwt[dot1 + 1..dot2], g_bauth_id_pay) { return false; }

    var doc: json::Node[>..] = [];
    g_bauth_id_dec.clear();
    let root, _ = json::parse(g_bauth_id_pay, doc, g_bauth_id_dec);
    guard root else { return false; }
    if !check_jwt_time_claims(root) { return false; }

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
    // Nested legacy extraData.{displayName, XUID}
    let extra = json::member(root, "extraData");
    if extra {
        let edn, has_edn = json::as_string(json::member(extra, "displayName"));
        if has_edn && edn.len > 0 {
            out_display_name.append(edn);
            let ex, has_ex = json::as_string(json::member(extra, "XUID"));
            if has_ex { out_xuid.append(ex); }
            return true;
        }
    }
    return false;
}

// Parse one structural link of a Bedrock certificate `chain` array; returns (found_display_name, ok).
// Identity claims (`extraData`) are extracted strictly from the leaf link (`is_leaf == true`).
fn parse_cert_chain_link(jwt_s: const u8[:], out_id: BedrockIdentityData&, merge_title_only: bool, is_leaf: bool) -> bool, bool {
    let dot1, dot2, ok_jwt = split_jwt_parts_ex(jwt_s, false);
    if !ok_jwt { return false, false; }

    g_bauth_pchain_x5u.clear();
    g_bauth_pchain_pay.clear();
    g_bauth_pchain_pdec.clear();

    if !validate_jwt_header(jwt_s[..dot1], false, g_bauth_pchain_x5u) { return false, false; }
    if !validate_jwt_sig_encoding(jwt_s[dot2 + 1..]) { return false, false; }
    if dot2 - (dot1 + 1) > MAX_JWT_HDR_LEN { return false, false; }

    if !merge_title_only && out_id.client_pub_b64.len == 0 && g_bauth_pchain_x5u.len > 0 {
        copy_s192(out_id.client_pub_b64, g_bauth_pchain_x5u);
    }

    if !decode_jwt_part(jwt_s[dot1 + 1..dot2], g_bauth_pchain_pay) { return false, false; }
    var pdoc: json::Node[>..] = [];
    let proot, _ = json::parse(g_bauth_pchain_pay, pdoc, g_bauth_pchain_pdec);
    guard proot else { return false, false; }
    if !check_jwt_time_claims(proot) { return false, false; }

    if !merge_title_only {
        let ipk, ok_ipk = json::as_string(json::member(proot, "identityPublicKey"));
        if ok_ipk && ipk.len > 0 { copy_s192(out_id.client_pub_b64, ipk); }
    }
    var found_dn = false;
    if is_leaf {
        let extra = json::member(proot, "extraData");
        if extra {
            let tid, ok_tid = json::as_string(json::member(extra, "titleId"));
            let xuid, ok_x = json::as_string(json::member(extra, "XUID"));
            if merge_title_only {
                let xuid_ok = if out_id.xuid.len > 0 { ok_x && xuid == out_id.xuid } else { !ok_x || xuid.len == 0 };
                if ok_tid && tid.len > 0 && xuid_ok {
                    copy_s24(out_id.title_id, tid);
                }
            } else {
                let dn, ok_dn = json::as_string(json::member(extra, "displayName"));
                let idu, ok_idu = json::as_string(json::member(extra, "identity"));
                if ok_dn && dn.len > 0 {
                    copy_s32(out_id.display_name, dn);
                    found_dn = true;
                }
                if ok_idu && idu.len > 0 { copy_s40(out_id.identity_uuid, idu); }
                if ok_x && xuid.len > 0 { copy_s32(out_id.xuid, xuid); }
                if ok_tid && tid.len > 0 { copy_s24(out_id.title_id, tid); }
            }
        }
    }
    return found_dn, true;
}

fn parse_chain_snapshot(
    flat:             const u8[:],
    starts:           const i64[8],
    ends:             const i64[8],
    count:            i64,
    out_id:           BedrockIdentityData&,
    merge_title_only: bool,
) -> bool {
    var found = false;
    for i in count {
        let link_found, ok_link = parse_cert_chain_link(
            flat[starts[i]..ends[i]], out_id, merge_title_only, i + 1 == count,
        );
        if !ok_link { return false; }
        if link_found { found = true; }
    }
    return found;
}

// Unverified structural parser for Bedrock certificate `chain` JSON array (call verify_* for crypto auth).
fn parse_certificate_chain_array(chain_node: json::Node?, out_id: BedrockIdentityData&, merge_title_only: bool) -> bool {
    // Snapshot chain JWTs into one local buffer so `chain_node` dies before global scratch `.clear()` (§5.1).
    var jwt_flat:   u8[>..] = [];
    var jwt_starts: i64[8]  = [0; 8];
    var jwt_ends:   i64[8]  = [0; 8];
    let count, ok_snap = snapshot_chain_jwts(chain_node, jwt_flat, jwt_starts, jwt_ends);
    if !ok_snap { return false; }
    return parse_chain_snapshot(jwt_flat, jwt_starts, jwt_ends, count, out_id, merge_title_only);
}

fn parse_bedrock_client_data_jwt(
    raw_token:     const u8[:],
    out_cd:        BedrockClientData&,
    out_skin_rgba: u8[>..]&,
    out_cape_rgba: u8[>..]&,
) -> bool {
    let dot1, dot2, ok = split_jwt_parts_ex(raw_token, false);
    if !ok { return false; }
    g_bauth_unused_x5u.clear();
    if !validate_jwt_header(raw_token[..dot1], false, g_bauth_unused_x5u) { return false; }
    if !validate_jwt_sig_encoding(raw_token[dot2 + 1..]) { return false; }
    g_bauth_cd_pay.clear();
    if !decode_jwt_part(raw_token[dot1 + 1..dot2], g_bauth_cd_pay) { return false; }

    var doc: json::Node[>..] = [];
    g_bauth_cd_dec.clear();
    let root, _ = json::parse(g_bauth_cd_pay, doc, g_bauth_cd_dec);
    guard root else { return false; }
    if !check_jwt_time_claims(root) { return false; }

    let sid, ok_sid = json::as_string(json::member(root, "SkinId"));
    if ok_sid { copy_s128(out_cd.skin_id, sid); }
    let sw, ok_sw = json::as_i64(json::member(root, "SkinImageWidth"));
    if ok_sw {
        if sw < 0 || sw > 4096 { return false; }
        out_cd.skin_width = sw as i32;
    }
    let sh, ok_sh = json::as_i64(json::member(root, "SkinImageHeight"));
    if ok_sh {
        if sh < 0 || sh > 4096 { return false; }
        out_cd.skin_height = sh as i32;
    }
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
    if ok_cw {
        if cw < 0 || cw > 4096 { return false; }
        out_cd.cape_width = cw as i32;
    }
    let ch, ok_ch = json::as_i64(json::member(root, "CapeImageHeight"));
    if ok_ch {
        if ch < 0 || ch > 4096 { return false; }
        out_cd.cape_height = ch as i32;
    }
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

// Structural parser for Protocol 2225 OIDC `Token` JWT claims using disjoint scratch buffers.
fn parse_oidc_token_jwt(tok_s: const u8[:], out_id: BedrockIdentityData&) -> bool {
    let dot1, dot2, ok_jwt = split_jwt_parts_ex(tok_s, false);
    if !ok_jwt { return false; }
    g_bauth_unused_x5u.clear();
    g_bauth_tok_pay.clear();
    g_bauth_tok_dec.clear();
    g_bauth_uuid_tmp.clear();
    g_bauth_xid_tmp.clear();
    if !validate_jwt_header(tok_s[..dot1], false, g_bauth_unused_x5u)
        || !validate_jwt_sig_encoding(tok_s[dot2 + 1..])
        || dot2 - (dot1 + 1) > MAX_JWT_HDR_LEN
    {
        return false;
    }
    if !decode_jwt_part(tok_s[dot1 + 1..dot2], g_bauth_tok_pay) { return false; }
    var tdoc: json::Node[>..] = [];
    let troot, _ = json::parse(g_bauth_tok_pay, tdoc, g_bauth_tok_dec);
    guard troot else { return false; }
    if !check_jwt_time_claims(troot) { return false; }

    let xname, ok_xn = json::as_string(json::member(troot, "xname"));
    if !ok_xn || xname.len == 0 { return false; }
    let xid, ok_xi = json::as_string(json::member(troot, "xid"));
    let cpk, ok_cpk = json::as_string(json::member(troot, "cpk"));
    let leguuid, ok_lu = json::as_string(json::member(troot, "leguuid"));
    let mid, ok_mid = json::as_string(json::member(troot, "mid"));
    let tid, ok_tid = json::as_string(json::member(troot, "tid"));
    copy_s32(out_id.display_name, xname);
    out_id.is_oidc = true;
    if ok_xi && xid.len > 0 { copy_s32(out_id.xuid, xid); }
    if ok_cpk && cpk.len > 0 { copy_s192(out_id.client_pub_b64, cpk); }
    if ok_mid && mid.len > 0 { copy_s32(out_id.playfab_id, mid); }
    if ok_tid && tid.len > 0 { copy_s16(out_id.playfab_title_id, tid); }
    if ok_lu && leguuid.len > 0 {
        copy_s40(out_id.identity_uuid, leguuid);
    } else if ok_xi && xid.len > 0 {
        g_bauth_xid_tmp.append(xid);
        bedrock_identity_from_xuid(g_bauth_xid_tmp, g_bauth_uuid_tmp);
        copy_s40(out_id.identity_uuid, g_bauth_uuid_tmp);
    }
    return true;
}

// Parse stringified JSON `Certificate` (`{"chain":[...]}`) using disjoint scratch buffers.
fn parse_certificate_json_str(cert_str: const u8[:], out_id: BedrockIdentityData&, merge_title_only: bool) -> bool {
    g_bauth_cert_buf.clear();
    g_bauth_cert_dec.clear();
    g_bauth_cert_flat.clear();
    g_bauth_cert_buf.append(cert_str);
    var cdoc: json::Node[>..] = [];
    let croot, _ = json::parse(g_bauth_cert_buf, cdoc, g_bauth_cert_dec);
    guard croot else { return false; }
    let chain_arr = json::member(croot, "chain");
    var starts: i64[8] = [0; 8];
    var ends:   i64[8] = [0; 8];
    let count, ok_snap = snapshot_chain_jwts(chain_arr, g_bauth_cert_flat, starts, ends);
    if !ok_snap { return false; }
    return parse_chain_snapshot(g_bauth_cert_flat, starts, ends, count, out_id, merge_title_only);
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
    if chain_len > MAX_LOGIN_CHAIN_BYTES || 4 + chain_len > conn_req.len { return false; }
    let chain_bytes = conn_req[4..4 + chain_len];

    g_bauth_login_chain.clear();
    g_bauth_login_dec.clear();
    g_bauth_login_tok.clear();
    g_bauth_login_cert_str.clear();
    g_bauth_login_chain_flat.clear();
    g_bauth_login_chain.append(chain_bytes);
    var doc: json::Node[>..] = [];
    let root, _ = json::parse(g_bauth_login_chain, doc, g_bauth_login_dec);
    guard root else { return false; }

    let atype_node = json::member(root, "AuthenticationType");
    if atype_node {
        let atype, ok_at = json::as_i64(json::member(root, "AuthenticationType"));
        if !ok_at || (atype != 0 && atype != 2) { return false; } // Reject Guest (1) or unknown AuthenticationType
        out_id.auth_type = atype as i32;
    }

    // Copy Token and Certificate/chain out of `root` before invoking sub-parsers that clear scratch buffers (§5.1).
    let tok_s, ok_tok = json::as_string(json::member(root, "Token"));
    if ok_tok && tok_s.len > 0 { g_bauth_login_tok.append(tok_s); }

    let cert_str, ok_cert_str = json::as_string(json::member(root, "Certificate"));
    var has_cert_str = false;
    var direct_starts: i64[8] = [0; 8];
    var direct_ends:   i64[8] = [0; 8];
    var direct_count:  i64    = 0;
    var direct_ok = false;
    if ok_cert_str && cert_str.len > 0 {
        g_bauth_login_cert_str.append(cert_str);
        has_cert_str = true;
    } else {
        let cert_obj = json::member(root, "Certificate");
        let chain_arr = if cert_obj { json::member(cert_obj, "chain") } else { json::member(root, "chain") };
        let cnt, ok_snap = snapshot_chain_jwts(chain_arr, g_bauth_login_chain_flat, direct_starts, direct_ends);
        direct_count = cnt;
        direct_ok = ok_snap;
    }

    var got_identity = false;
    if g_bauth_login_tok.len > 0 {
        if !parse_oidc_token_jwt(g_bauth_login_tok, out_id) { return false; }
        got_identity = true;
    }

    // Parse Certificate (stringified JSON {"chain":[...]}) or direct {"chain":[...]}.
    if has_cert_str {
        if parse_certificate_json_str(g_bauth_login_cert_str, out_id, got_identity) {
            got_identity = true;
        }
    } else if direct_ok {
        if parse_chain_snapshot(
            g_bauth_login_chain_flat, direct_starts, direct_ends, direct_count, out_id, got_identity,
        ) {
            got_identity = true;
        }
    }

    // Fallback offline UUID if identity_uuid is still empty and display_name is known.
    if got_identity && out_id.identity_uuid.len == 0 {
        g_bauth_uuid_tmp.clear();
        generate_offline_uuid(out_id.display_name, g_bauth_uuid_tmp);
        copy_s40(out_id.identity_uuid, g_bauth_uuid_tmp);
    }

    // Parse optional trailing LE32 RawToken (ClientData JWT).
    let raw_off = 4 + chain_len;
    if raw_off < conn_req.len {
        if raw_off + 4 > conn_req.len { return false; }
        let raw_len_i, ok2 = read_le32(conn_req, raw_off);
        if !ok2 || raw_len_i < 0 { return false; }
        let raw_len = raw_len_i as i64;
        if raw_len > MAX_LOGIN_RAW_TOKEN_BYTES || raw_off + 4 + raw_len != conn_req.len { return false; }
        if raw_len > 0 {
            if !parse_bedrock_client_data_jwt(
                conn_req[raw_off + 4..raw_off + 4 + raw_len], out_cd, out_skin_rgba, out_cape_rgba,
            ) {
                return false;
            }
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
    g_bauth_unused_cape.clear();
    return parse_bedrock_login_payload_with_cape(conn_req, out_id, out_cd, out_skin_rgba, g_bauth_unused_cape);
}
