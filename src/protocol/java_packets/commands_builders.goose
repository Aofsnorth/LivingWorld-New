// Java Edition 26.3 (Protocol 777) Brigadier command node struct and argument builders.
namespace java_packets;

import protocol.java_packets.constants;

struct JavaCmdNode {
    flags:     u8          = 0,
    children:  i32[..128]  = [],
    name:      const u8[:] = "",
    parser_id: i32         = -1,
    prop_i32:  i32         = 0,
    prop_str:  const u8[:] = "",
}

fn jcmd_add_child(nodes: JavaCmdNode[>..]&, parent: i32, child: i32) {
    if parent >= 0 && parent < nodes.len && nodes[parent].children.len < 128 {
        nodes[parent].children.push(child);
    }
}

fn jcmd_add_lit(nodes: JavaCmdNode[>..]&, parent: i32, name: const u8[:], exec: bool) -> i32 {
    let idx = nodes.len as i32;
    let fl: u8 = if exec { 0x05 } else { 0x01 };
    nodes.push(JavaCmdNode { flags: fl, name: name, parser_id: -1, prop_i32: 0, prop_str: "" });
    jcmd_add_child(nodes, parent, idx);
    return idx;
}

fn jcmd_add_arg(
    nodes:     JavaCmdNode[>..]&,
    parent:    i32,
    name:      const u8[:],
    parser_id: i32,
    prop_i32:  i32,
    prop_str:  const u8[:],
    exec:      bool,
) -> i32 {
    let idx = nodes.len as i32;
    let fl: u8 = if exec { 0x06 } else { 0x02 };
    nodes.push(JavaCmdNode {
        flags:     fl,
        name:      name,
        parser_id: parser_id,
        prop_i32:  prop_i32,
        prop_str:  prop_str,
    });
    jcmd_add_child(nodes, parent, idx);
    return idx;
}

fn jcmd_add_bool(nodes: JavaCmdNode[>..]&, parent: i32, name: const u8[:], exec: bool) -> i32 {
    return jcmd_add_arg(nodes, parent, name, JCMD_PARSER_BOOL, 0, "", exec);
}

fn jcmd_add_float(nodes: JavaCmdNode[>..]&, parent: i32, name: const u8[:], exec: bool) -> i32 {
    return jcmd_add_arg(nodes, parent, name, JCMD_PARSER_FLOAT, 0, "", exec);
}

fn jcmd_add_int(nodes: JavaCmdNode[>..]&, parent: i32, name: const u8[:], exec: bool) -> i32 {
    return jcmd_add_arg(nodes, parent, name, JCMD_PARSER_INT, 0, "", exec);
}

fn jcmd_add_word(nodes: JavaCmdNode[>..]&, parent: i32, name: const u8[:], exec: bool) -> i32 {
    return jcmd_add_arg(nodes, parent, name, JCMD_PARSER_STRING, 0, "", exec);
}

fn jcmd_add_greedy(nodes: JavaCmdNode[>..]&, parent: i32, name: const u8[:], exec: bool) -> i32 {
    return jcmd_add_arg(nodes, parent, name, JCMD_PARSER_STRING, 2, "", exec);
}

fn jcmd_add_entities(nodes: JavaCmdNode[>..]&, parent: i32, name: const u8[:], exec: bool) -> i32 {
    return jcmd_add_arg(nodes, parent, name, JCMD_PARSER_ENTITY, 0, "", exec);
}

fn jcmd_add_entity(nodes: JavaCmdNode[>..]&, parent: i32, name: const u8[:], exec: bool) -> i32 {
    return jcmd_add_arg(nodes, parent, name, JCMD_PARSER_ENTITY, 1, "", exec);
}

fn jcmd_add_players(nodes: JavaCmdNode[>..]&, parent: i32, name: const u8[:], exec: bool) -> i32 {
    return jcmd_add_arg(nodes, parent, name, JCMD_PARSER_ENTITY, 2, "", exec);
}

fn jcmd_add_player(nodes: JavaCmdNode[>..]&, parent: i32, name: const u8[:], exec: bool) -> i32 {
    return jcmd_add_arg(nodes, parent, name, JCMD_PARSER_ENTITY, 3, "", exec);
}

fn jcmd_add_profile(nodes: JavaCmdNode[>..]&, parent: i32, name: const u8[:], exec: bool) -> i32 {
    return jcmd_add_arg(nodes, parent, name, JCMD_PARSER_GAME_PROFILE, 0, "", exec);
}

fn jcmd_add_block_pos(nodes: JavaCmdNode[>..]&, parent: i32, name: const u8[:], exec: bool) -> i32 {
    return jcmd_add_arg(nodes, parent, name, JCMD_PARSER_BLOCK_POS, 0, "", exec);
}

fn jcmd_add_vec3(nodes: JavaCmdNode[>..]&, parent: i32, name: const u8[:], exec: bool) -> i32 {
    return jcmd_add_arg(nodes, parent, name, JCMD_PARSER_VEC3, 0, "", exec);
}

fn jcmd_add_block_state(nodes: JavaCmdNode[>..]&, parent: i32, name: const u8[:], exec: bool) -> i32 {
    return jcmd_add_arg(nodes, parent, name, JCMD_PARSER_BLOCK_STATE, 0, "", exec);
}

fn jcmd_add_item_stack(nodes: JavaCmdNode[>..]&, parent: i32, name: const u8[:], exec: bool) -> i32 {
    return jcmd_add_arg(nodes, parent, name, JCMD_PARSER_ITEM_STACK, 0, "", exec);
}

fn jcmd_add_item_pred(nodes: JavaCmdNode[>..]&, parent: i32, name: const u8[:], exec: bool) -> i32 {
    return jcmd_add_arg(nodes, parent, name, JCMD_PARSER_ITEM_PREDICATE, 0, "", exec);
}

fn jcmd_add_message(nodes: JavaCmdNode[>..]&, parent: i32, name: const u8[:], exec: bool) -> i32 {
    return jcmd_add_arg(nodes, parent, name, JCMD_PARSER_MESSAGE, 0, "", exec);
}

fn jcmd_add_particle(nodes: JavaCmdNode[>..]&, parent: i32, name: const u8[:], exec: bool) -> i32 {
    return jcmd_add_arg(nodes, parent, name, JCMD_PARSER_PARTICLE, 0, "", exec);
}

fn jcmd_add_res_loc(nodes: JavaCmdNode[>..]&, parent: i32, name: const u8[:], exec: bool) -> i32 {
    return jcmd_add_arg(nodes, parent, name, JCMD_PARSER_RESOURCE_LOCATION, 0, "", exec);
}

fn jcmd_add_gamemode(nodes: JavaCmdNode[>..]&, parent: i32, name: const u8[:], exec: bool) -> i32 {
    return jcmd_add_arg(nodes, parent, name, JCMD_PARSER_GAMEMODE, 0, "", exec);
}

fn jcmd_add_resource(nodes: JavaCmdNode[>..]&, parent: i32, name: const u8[:], registry: const u8[:], exec: bool) -> i32 {
    return jcmd_add_arg(nodes, parent, name, JCMD_PARSER_RESOURCE, 0, registry, exec);
}

fn jcmd_add_resource_key(nodes: JavaCmdNode[>..]&, parent: i32, name: const u8[:], registry: const u8[:], exec: bool) -> i32 {
    return jcmd_add_arg(nodes, parent, name, JCMD_PARSER_RESOURCE_KEY, 0, registry, exec);
}

fn jcmd_add_res_or_tag_key(nodes: JavaCmdNode[>..]&, parent: i32, name: const u8[:], registry: const u8[:], exec: bool) -> i32 {
    return jcmd_add_arg(nodes, parent, name, JCMD_PARSER_RESOURCE_OR_TAG_KEY, 0, registry, exec);
}
