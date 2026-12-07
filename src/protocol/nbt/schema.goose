// Canonical Java 26.3 (DataVersion 5023) Entity & BlockEntity NBT Schema Codecs.
namespace nbt;

import std;
import world.persistence_upgrade;
import protocol.nbt.dom;
import protocol.nbt.encode;
import protocol.nbt.decode;
import protocol.nbt.snbt_encode;
import protocol.nbt.snbt_parse;

const ENTITY_UUID_INTS:                         i64 = 4;
const ENTITY_VEC3_LEN:                          i64 = 3;
const ENTITY_ROT_LEN:                           i64 = 2;
const PERSIST_ID_MAX_BYTES:                     i64 = 64;
const BLOCK_ENTITY_COMPONENTS_SNBT_MAX_BYTES:   i64 = 512;
const BLOCK_ENTITY_COMPONENTS_SNBT_DYNAMIC_MAX: i64 = 65536;

// Reusable scratch buffers for block-entity SNBT component encode/decode (ICR-NET-02).
var g_nbt_cerr:     u8[>..] = [];
var g_nbt_snbt_buf: u8[>..] = [];

fn encode_entity_nbt(e: persistence_upgrade::EntityPersistData&, fmt: u8, out: u8[>..]&) -> bool {
    var doc = NbtDoc {};
    let root = new_compound(doc);

    compound_put(doc, root, "id", new_string(doc, e.id));
    compound_put(doc, root, "UUID", new_int_array(doc, e.uuid));

    let pos_list = new_list(doc, TAG_DOUBLE);
    for i in ENTITY_VEC3_LEN { list_push(doc, pos_list, new_double(doc, e.pos[i])); }
    compound_put(doc, root, "Pos", pos_list);

    let mot_list = new_list(doc, TAG_DOUBLE);
    for i in ENTITY_VEC3_LEN { list_push(doc, mot_list, new_double(doc, e.motion[i])); }
    compound_put(doc, root, "Motion", mot_list);

    let rot_list = new_list(doc, TAG_FLOAT);
    for i in ENTITY_ROT_LEN { list_push(doc, rot_list, new_float(doc, e.rotation[i])); }
    compound_put(doc, root, "Rotation", rot_list);

    compound_put(doc, root, "Health", new_float(doc, e.health));
    compound_put(doc, root, "Air", new_short(doc, e.air));
    compound_put(doc, root, "Fire", new_short(doc, e.fire));
    compound_put(doc, root, "OnGround", new_byte(doc, if e.on_ground { 1 } else { 0 }));
    compound_put(doc, root, "Invulnerable", new_byte(doc, if e.invulnerable { 1 } else { 0 }));
    compound_put(doc, root, "PortalCooldown", new_int(doc, e.portal_cooldown));
    let dv = if e.data_version > 0 { e.data_version } else { persistence_upgrade::DATA_VERSION_26_3 };
    compound_put(doc, root, "DataVersion", new_int(doc, dv));

    return encode_doc(doc, root, "", fmt, out);
}

fn decode_entity_nbt(
    data:    const u8[:],
    fmt:     u8,
    out_e:   persistence_upgrade::EntityPersistData&,
    err_out: u8[>..]&,
) -> bool {
    var doc = NbtDoc {};
    let root, _, ok = decode_doc(data, fmt, doc, err_out);
    if !ok { return false; }
    if doc.nodes[root].tag != TAG_COMPOUND {
        err_out.append("entity NBT root must be TAG_Compound");
        return false;
    }

    out_e = persistence_upgrade::EntityPersistData {};

    let id_idx = find_child(doc, root, "id");
    if id_idx < 0 || doc.nodes[id_idx].tag != TAG_STRING {
        err_out.append("entity NBT missing TAG_String 'id'");
        return false;
    }
    let id_str = node_string(doc, id_idx);
    if id_str.len > PERSIST_ID_MAX_BYTES {
        err_out.append("entity NBT 'id' exceeds 64-byte capacity");
        return false;
    }
    persistence_upgrade::copy_to_64(out_e.id, id_str);

    let uuid_idx = find_child(doc, root, "UUID");
    if uuid_idx >= 0 && doc.nodes[uuid_idx].tag == TAG_INT_ARRAY && doc.nodes[uuid_idx].data_len == ENTITY_UUID_INTS {
        let uarr = node_int_array(doc, uuid_idx);
        for i in ENTITY_UUID_INTS { out_e.uuid[i] = uarr[i]; }
    } else {
        let most_idx = find_child(doc, root, "UUIDMost");
        let least_idx = find_child(doc, root, "UUIDLeast");
        if most_idx >= 0 && least_idx >= 0
            && doc.nodes[most_idx].tag == TAG_LONG
            && doc.nodes[least_idx].tag == TAG_LONG
        {
            out_e.uuid = persistence_upgrade::upgrade_legacy_uuid_most_least(
                doc.nodes[most_idx].i_val,
                doc.nodes[least_idx].i_val,
            );
            out_e.upgraded_from_legacy_uuid = true;
        }
    }

    let pos_idx = find_child(doc, root, "Pos");
    if pos_idx >= 0 && doc.nodes[pos_idx].tag == TAG_LIST && doc.nodes[pos_idx].child_count == ENTITY_VEC3_LEN {
        for i in ENTITY_VEC3_LEN {
            let e = list_elem_at(doc, pos_idx, i);
            if e >= 0 && doc.nodes[e].tag == TAG_DOUBLE { out_e.pos[i] = doc.nodes[e].f64_val; }
        }
    }

    let mot_idx = find_child(doc, root, "Motion");
    if mot_idx >= 0 && doc.nodes[mot_idx].tag == TAG_LIST && doc.nodes[mot_idx].child_count == ENTITY_VEC3_LEN {
        for i in ENTITY_VEC3_LEN {
            let e = list_elem_at(doc, mot_idx, i);
            if e >= 0 && doc.nodes[e].tag == TAG_DOUBLE { out_e.motion[i] = doc.nodes[e].f64_val; }
        }
    }

    let rot_idx = find_child(doc, root, "Rotation");
    if rot_idx >= 0 && doc.nodes[rot_idx].tag == TAG_LIST && doc.nodes[rot_idx].child_count == ENTITY_ROT_LEN {
        for i in ENTITY_ROT_LEN {
            let e = list_elem_at(doc, rot_idx, i);
            if e >= 0 && doc.nodes[e].tag == TAG_FLOAT { out_e.rotation[i] = doc.nodes[e].f32_val; }
        }
    }

    let hp_idx = find_child(doc, root, "Health");
    if hp_idx >= 0 && doc.nodes[hp_idx].tag == TAG_FLOAT {
        out_e.health = doc.nodes[hp_idx].f32_val;
    }

    let air_idx = find_child(doc, root, "Air");
    if air_idx >= 0 && doc.nodes[air_idx].tag == TAG_SHORT {
        out_e.air = doc.nodes[air_idx].i_val as i16;
    }

    let fire_idx = find_child(doc, root, "Fire");
    if fire_idx >= 0 && doc.nodes[fire_idx].tag == TAG_SHORT {
        out_e.fire = doc.nodes[fire_idx].i_val as i16;
    }

    let og_idx = find_child(doc, root, "OnGround");
    if og_idx >= 0 && doc.nodes[og_idx].tag == TAG_BYTE {
        out_e.on_ground = doc.nodes[og_idx].i_val != 0;
    }

    let inv_idx = find_child(doc, root, "Invulnerable");
    if inv_idx >= 0 && doc.nodes[inv_idx].tag == TAG_BYTE {
        out_e.invulnerable = doc.nodes[inv_idx].i_val != 0;
    }

    let pc_idx = find_child(doc, root, "PortalCooldown");
    if pc_idx >= 0 && doc.nodes[pc_idx].tag == TAG_INT {
        out_e.portal_cooldown = doc.nodes[pc_idx].i_val as i32;
    }

    let dv_idx = find_child(doc, root, "DataVersion");
    if dv_idx >= 0 && doc.nodes[dv_idx].tag == TAG_INT {
        out_e.data_version = doc.nodes[dv_idx].i_val as i32;
    } else {
        out_e.data_version = persistence_upgrade::DATA_VERSION_26_3;
    }

    return persistence_upgrade::validate_entity_persist(out_e, err_out);
}

fn encode_block_entity_components(doc: NbtDoc&, root: i64, snbt: const u8[:]) -> bool {
    if snbt.len == 0 { return true; }
    if snbt.len > BLOCK_ENTITY_COMPONENTS_SNBT_DYNAMIC_MAX { return false; }
    var cdoc = NbtDoc {};
    g_nbt_cerr.clear();
    let croot, cok = parse_snbt(snbt, cdoc, g_nbt_cerr);
    if !cok || cdoc.nodes[croot].tag != TAG_COMPOUND { return false; }
    let cloned = clone_subtree_into(cdoc, croot, doc, 1);
    if cloned < 0 { return false; }
    compound_put(doc, root, "components", cloned);
    return true;
}

fn encode_block_entity_nbt_with_components(
    be:              persistence_upgrade::BlockEntityPersistData&,
    components_snbt: const u8[:],
    fmt:             u8,
    out:             u8[>..]&,
) -> bool {
    var doc = NbtDoc {};
    let root = new_compound(doc);

    compound_put(doc, root, "id", new_string(doc, be.id));
    compound_put(doc, root, "x", new_int(doc, be.x));
    compound_put(doc, root, "y", new_int(doc, be.y));
    compound_put(doc, root, "z", new_int(doc, be.z));
    compound_put(doc, root, "keepPacked", new_byte(doc, if be.keep_packed { 1 } else { 0 }));

    if components_snbt.len > 0 {
        if !encode_block_entity_components(doc, root, components_snbt) { return false; }
    } else if be.has_components && be.components_snbt.len > 0 {
        if !encode_block_entity_components(doc, root, be.components_snbt) { return false; }
    }

    let dv = if be.data_version > 0 { be.data_version } else { persistence_upgrade::DATA_VERSION_26_3 };
    compound_put(doc, root, "DataVersion", new_int(doc, dv));
    return encode_doc(doc, root, "", fmt, out);
}

fn encode_block_entity_nbt(be: persistence_upgrade::BlockEntityPersistData&, fmt: u8, out: u8[>..]&) -> bool {
    return encode_block_entity_nbt_with_components(be, "", fmt, out);
}

fn decode_block_entity_nbt_with_components(
    data:                const u8[:],
    fmt:                 u8,
    out_be:              persistence_upgrade::BlockEntityPersistData&,
    components_snbt_out: u8[>..]&,
    err_out:             u8[>..]&,
) -> bool {
    components_snbt_out.clear();
    var doc = NbtDoc {};
    let root, _, ok = decode_doc(data, fmt, doc, err_out);
    if !ok { return false; }
    if doc.nodes[root].tag != TAG_COMPOUND {
        err_out.append("block entity NBT root must be TAG_Compound");
        return false;
    }

    out_be = persistence_upgrade::BlockEntityPersistData {};

    let id_idx = find_child(doc, root, "id");
    let x_idx = find_child(doc, root, "x");
    let y_idx = find_child(doc, root, "y");
    let z_idx = find_child(doc, root, "z");
    if id_idx < 0 || doc.nodes[id_idx].tag != TAG_STRING
        || x_idx < 0 || doc.nodes[x_idx].tag != TAG_INT
        || y_idx < 0 || doc.nodes[y_idx].tag != TAG_INT
        || z_idx < 0 || doc.nodes[z_idx].tag != TAG_INT
    {
        err_out.append("block entity NBT missing required id/x/y/z fields");
        return false;
    }

    let id_str = node_string(doc, id_idx);
    if id_str.len > PERSIST_ID_MAX_BYTES {
        err_out.append("block entity NBT 'id' exceeds 64-byte capacity");
        return false;
    }
    persistence_upgrade::copy_to_64(out_be.id, id_str);
    out_be.x = doc.nodes[x_idx].i_val as i32;
    out_be.y = doc.nodes[y_idx].i_val as i32;
    out_be.z = doc.nodes[z_idx].i_val as i32;

    let kp_idx = find_child(doc, root, "keepPacked");
    if kp_idx >= 0 && doc.nodes[kp_idx].tag == TAG_BYTE {
        out_be.keep_packed = doc.nodes[kp_idx].i_val != 0;
    }

    let comp_idx = find_child(doc, root, "components");
    if comp_idx >= 0 {
        if doc.nodes[comp_idx].tag != TAG_COMPOUND {
            err_out.append("block entity NBT 'components' must be TAG_Compound");
            return false;
        }
        if !to_snbt(doc, comp_idx, components_snbt_out) {
            err_out.append("failed to serialize block entity components to SNBT");
            return false;
        }
        if components_snbt_out.len > BLOCK_ENTITY_COMPONENTS_SNBT_DYNAMIC_MAX {
            components_snbt_out.clear();
            err_out.append("block entity NBT 'components' SNBT exceeds 65536-byte capacity");
            return false;
        }
        out_be.has_components = true;
        if components_snbt_out.len <= BLOCK_ENTITY_COMPONENTS_SNBT_MAX_BYTES {
            persistence_upgrade::copy_to_512(out_be.components_snbt, components_snbt_out);
        }
    }

    let dv_idx = find_child(doc, root, "DataVersion");
    if dv_idx >= 0 && doc.nodes[dv_idx].tag == TAG_INT {
        out_be.data_version = doc.nodes[dv_idx].i_val as i32;
    } else {
        out_be.data_version = persistence_upgrade::DATA_VERSION_26_3;
    }

    return persistence_upgrade::validate_block_entity_persist(out_be, err_out);
}

fn decode_block_entity_nbt(
    data:    const u8[:],
    fmt:     u8,
    out_be:  persistence_upgrade::BlockEntityPersistData&,
    err_out: u8[>..]&,
) -> bool {
    g_nbt_snbt_buf.clear();
    if !decode_block_entity_nbt_with_components(data, fmt, out_be, g_nbt_snbt_buf, err_out) {
        return false;
    }
    if out_be.has_components && g_nbt_snbt_buf.len > BLOCK_ENTITY_COMPONENTS_SNBT_MAX_BYTES {
        out_be.has_components = false;
        out_be.components_snbt.clear();
        err_out.append("block entity NBT 'components' SNBT exceeds 512-byte inline capacity");
        return false;
    }
    return true;
}
