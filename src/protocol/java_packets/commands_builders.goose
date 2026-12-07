// Java Edition 26.3 (Protocol 777) Brigadier command node struct and argument builders.
namespace java_packets;

import protocol.java_packets.constants;

// Additional Java 26.3 (Protocol 777) command_argument_type parser IDs.
const JCMD_PARSER_DOUBLE:                 i32 = 2;  // brigadier:double
const JCMD_PARSER_COLUMN_POS:             i32 = 9;  // minecraft:column_pos
const JCMD_PARSER_VEC2:                   i32 = 11; // minecraft:vec2
const JCMD_PARSER_BLOCK_PREDICATE:        i32 = 13; // minecraft:block_predicate
const JCMD_PARSER_TEAM_COLOR:             i32 = 16; // minecraft:team_color
const JCMD_PARSER_HEX_COLOR:              i32 = 17; // minecraft:hex_color
const JCMD_PARSER_COMPONENT:              i32 = 18; // minecraft:component
const JCMD_PARSER_NBT_COMPOUND_TAG:       i32 = 21; // minecraft:nbt_compound_tag
const JCMD_PARSER_NBT_PATH:               i32 = 23; // minecraft:nbt_path
const JCMD_PARSER_OBJECTIVE:              i32 = 24; // minecraft:objective
const JCMD_PARSER_OBJECTIVE_CRITERIA:     i32 = 25; // minecraft:objective_criteria
const JCMD_PARSER_OPERATION:              i32 = 26; // minecraft:operation
const JCMD_PARSER_ROTATION:               i32 = 29; // minecraft:rotation
const JCMD_PARSER_SCOREBOARD_SLOT:        i32 = 30; // minecraft:scoreboard_slot
const JCMD_PARSER_SCORE_HOLDER:           i32 = 31; // minecraft:score_holder
const JCMD_PARSER_SWIZZLE:                i32 = 32; // minecraft:swizzle
const JCMD_PARSER_TEAM:                   i32 = 33; // minecraft:team
const JCMD_PARSER_ITEM_SLOT:              i32 = 34; // minecraft:item_slot
const JCMD_PARSER_FUNCTION:               i32 = 37; // minecraft:function
const JCMD_PARSER_ENTITY_ANCHOR:          i32 = 38; // minecraft:entity_anchor
const JCMD_PARSER_INT_RANGE:              i32 = 39; // minecraft:int_range
const JCMD_PARSER_DIMENSION:              i32 = 41; // minecraft:dimension
const JCMD_PARSER_TIME:                   i32 = 43; // minecraft:time
const JCMD_PARSER_RESOURCE_OR_TAG:        i32 = 44; // minecraft:resource_or_tag
const JCMD_PARSER_RESOURCE_SELECTOR:      i32 = 48; // minecraft:resource_selector
const JCMD_PARSER_HEIGHTMAP:              i32 = 51; // minecraft:heightmap
const JCMD_PARSER_CONTEXT_FLOAT_PROVIDER: i32 = 55; // minecraft:context_float_provider
const JCMD_PARSER_CONTEXT_INT_PROVIDER:   i32 = 56; // minecraft:context_int_provider
const JCMD_PARSER_DIALOG:                 i32 = 58; // minecraft:dialog
const JCMD_PARSER_SWING_ANIMATION:        i32 = 60; // minecraft:swing_animation
const JCMD_PARSER_UUID:                   i32 = 61; // minecraft:uuid

const JCMD_TYPE_MASK:        u8 = 0x03;
const JCMD_TYPE_ROOT:        u8 = 0x00;
const JCMD_TYPE_LITERAL:     u8 = 0x01;
const JCMD_TYPE_ARGUMENT:    u8 = 0x02;
const JCMD_FLAG_EXECUTABLE:  u8 = 0x04;
const JCMD_FLAG_REDIRECT:    u8 = 0x08;
const JCMD_FLAG_SUGGESTIONS: u8 = 0x10;
const JCMD_BOUND_MIN:        u8 = 0x01;
const JCMD_BOUND_MAX:        u8 = 0x02;

struct JavaCmdNode {
    flags:            u8          = 0,
    children:         i32[..128]  = [],
    redirect_node:    i32         = -1,
    name:             const u8[:] = "",
    parser_id:        i32         = -1,
    prop_i32:         i32         = 0,
    prop_str:         const u8[:] = "",
    bounds_flags:     u8          = 0,
    min_f32:          f32         = 0.0,
    max_f32:          f32         = 0.0,
    min_f64:          f64         = 0.0,
    max_f64:          f64         = 0.0,
    min_i32:          i32         = 0,
    max_i32:          i32         = 0,
    suggestions_type: const u8[:] = "",
}

fn jpcb_sanitize_parser_id(parser_id: i32) -> i32 {
    if parser_id < 0 || parser_id > JCMD_PARSER_UUID {
        return JCMD_PARSER_STRING;
    }
    return parser_id;
}

fn jpcb_sanitize_prop_i32(parser_id: i32, prop_i32: i32) -> i32 {
    if parser_id == JCMD_PARSER_STRING {
        if prop_i32 < 0 || prop_i32 > 2 {
            return 0;
        }
        return prop_i32;
    }
    if parser_id == JCMD_PARSER_ENTITY {
        return prop_i32 & 0x03;
    }
    if parser_id == JCMD_PARSER_SCORE_HOLDER {
        return prop_i32 & 0x01;
    }
    return prop_i32;
}

fn jcmd_set_redirect(nodes: JavaCmdNode[>..]&, idx: i32, target: i32) {
    if idx < 0 || idx >= nodes.len || target < 0 || target >= nodes.len || idx == target {
        return;
    }
    if (nodes[idx].flags & JCMD_TYPE_MASK) == JCMD_TYPE_ROOT {
        return;
    }
    nodes[idx].flags = nodes[idx].flags | JCMD_FLAG_REDIRECT;
    nodes[idx].redirect_node = target;
}

fn jcmd_set_suggestions(nodes: JavaCmdNode[>..]&, idx: i32, suggestion_id: const u8[:]) {
    if idx < 0 || idx >= nodes.len || suggestion_id.len == 0 {
        return;
    }
    if (nodes[idx].flags & JCMD_TYPE_MASK) != JCMD_TYPE_ARGUMENT {
        return;
    }
    nodes[idx].flags = nodes[idx].flags | JCMD_FLAG_SUGGESTIONS;
    nodes[idx].suggestions_type = suggestion_id;
}

fn jcmd_add_child(nodes: JavaCmdNode[>..]&, parent: i32, child: i32) {
    if parent < 0 || parent >= nodes.len || child < 0 || child >= nodes.len || parent == child {
        return;
    }
    if (nodes[child].flags & JCMD_TYPE_MASK) == JCMD_TYPE_ROOT {
        return;
    }
    if nodes[parent].children.len >= 128 {
        return;
    }
    for ci in nodes[parent].children.len {
        if nodes[parent].children[ci] == child {
            return;
        }
    }
    nodes[parent].children.push(child);
}

fn jcmd_add_lit(nodes: JavaCmdNode[>..]&, parent: i32, name: const u8[:], exec: bool) -> i32 {
    let idx = nodes.len as i32;
    let fl: u8 = if exec { JCMD_TYPE_LITERAL | JCMD_FLAG_EXECUTABLE } else { JCMD_TYPE_LITERAL };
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
    let fl: u8 = if exec { JCMD_TYPE_ARGUMENT | JCMD_FLAG_EXECUTABLE } else { JCMD_TYPE_ARGUMENT };
    let safe_parser = jpcb_sanitize_parser_id(parser_id);
    let safe_prop = jpcb_sanitize_prop_i32(safe_parser, prop_i32);
    nodes.push(JavaCmdNode {
        flags:     fl,
        name:      name,
        parser_id: safe_parser,
        prop_i32:  safe_prop,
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

fn jcmd_add_float_min(nodes: JavaCmdNode[>..]&, parent: i32, name: const u8[:], min_val: f32, exec: bool) -> i32 {
    let idx = jcmd_add_arg(nodes, parent, name, JCMD_PARSER_FLOAT, 0, "", exec);
    if min_val == min_val {
        nodes[idx].bounds_flags = JCMD_BOUND_MIN;
        nodes[idx].min_f32 = min_val;
    }
    return idx;
}

fn jcmd_add_float_bounds(nodes: JavaCmdNode[>..]&, parent: i32, name: const u8[:], min_val: f32, max_val: f32, exec: bool) -> i32 {
    let idx = jcmd_add_arg(nodes, parent, name, JCMD_PARSER_FLOAT, 0, "", exec);
    let min_ok = min_val == min_val;
    let max_ok = max_val == max_val;
    if min_ok && max_ok {
        let lo = if min_val <= max_val { min_val } else { max_val };
        let hi = if min_val <= max_val { max_val } else { min_val };
        nodes[idx].bounds_flags = JCMD_BOUND_MIN | JCMD_BOUND_MAX;
        nodes[idx].min_f32 = lo;
        nodes[idx].max_f32 = hi;
    } else if min_ok {
        nodes[idx].bounds_flags = JCMD_BOUND_MIN;
        nodes[idx].min_f32 = min_val;
    } else if max_ok {
        nodes[idx].bounds_flags = JCMD_BOUND_MAX;
        nodes[idx].max_f32 = max_val;
    }
    return idx;
}

fn jcmd_add_int_min(nodes: JavaCmdNode[>..]&, parent: i32, name: const u8[:], min_val: i32, exec: bool) -> i32 {
    let idx = jcmd_add_arg(nodes, parent, name, JCMD_PARSER_INT, 0, "", exec);
    nodes[idx].bounds_flags = JCMD_BOUND_MIN;
    nodes[idx].min_i32 = min_val;
    return idx;
}

fn jcmd_add_int_bounds(nodes: JavaCmdNode[>..]&, parent: i32, name: const u8[:], min_val: i32, max_val: i32, exec: bool) -> i32 {
    let idx = jcmd_add_arg(nodes, parent, name, JCMD_PARSER_INT, 0, "", exec);
    let lo = if min_val <= max_val { min_val } else { max_val };
    let hi = if min_val <= max_val { max_val } else { min_val };
    nodes[idx].bounds_flags = JCMD_BOUND_MIN | JCMD_BOUND_MAX;
    nodes[idx].min_i32 = lo;
    nodes[idx].max_i32 = hi;
    return idx;
}

fn jcmd_add_double(nodes: JavaCmdNode[>..]&, parent: i32, name: const u8[:], exec: bool) -> i32 {
    return jcmd_add_arg(nodes, parent, name, JCMD_PARSER_DOUBLE, 0, "", exec);
}

fn jcmd_add_vec2(nodes: JavaCmdNode[>..]&, parent: i32, name: const u8[:], exec: bool) -> i32 {
    return jcmd_add_arg(nodes, parent, name, JCMD_PARSER_VEC2, 0, "", exec);
}

fn jcmd_add_block_pred(nodes: JavaCmdNode[>..]&, parent: i32, name: const u8[:], exec: bool) -> i32 {
    return jcmd_add_arg(nodes, parent, name, JCMD_PARSER_BLOCK_PREDICATE, 0, "", exec);
}

fn jcmd_add_component(nodes: JavaCmdNode[>..]&, parent: i32, name: const u8[:], exec: bool) -> i32 {
    return jcmd_add_arg(nodes, parent, name, JCMD_PARSER_COMPONENT, 0, "", exec);
}

fn jcmd_add_nbt_compound(nodes: JavaCmdNode[>..]&, parent: i32, name: const u8[:], exec: bool) -> i32 {
    return jcmd_add_arg(nodes, parent, name, JCMD_PARSER_NBT_COMPOUND_TAG, 0, "", exec);
}

fn jcmd_add_nbt_path(nodes: JavaCmdNode[>..]&, parent: i32, name: const u8[:], exec: bool) -> i32 {
    return jcmd_add_arg(nodes, parent, name, JCMD_PARSER_NBT_PATH, 0, "", exec);
}

fn jcmd_add_objective(nodes: JavaCmdNode[>..]&, parent: i32, name: const u8[:], exec: bool) -> i32 {
    return jcmd_add_arg(nodes, parent, name, JCMD_PARSER_OBJECTIVE, 0, "", exec);
}

fn jcmd_add_objective_criteria(nodes: JavaCmdNode[>..]&, parent: i32, name: const u8[:], exec: bool) -> i32 {
    return jcmd_add_arg(nodes, parent, name, JCMD_PARSER_OBJECTIVE_CRITERIA, 0, "", exec);
}

fn jcmd_add_operation(nodes: JavaCmdNode[>..]&, parent: i32, name: const u8[:], exec: bool) -> i32 {
    return jcmd_add_arg(nodes, parent, name, JCMD_PARSER_OPERATION, 0, "", exec);
}

fn jcmd_add_rotation(nodes: JavaCmdNode[>..]&, parent: i32, name: const u8[:], exec: bool) -> i32 {
    return jcmd_add_arg(nodes, parent, name, JCMD_PARSER_ROTATION, 0, "", exec);
}

fn jcmd_add_scoreboard_slot(nodes: JavaCmdNode[>..]&, parent: i32, name: const u8[:], exec: bool) -> i32 {
    return jcmd_add_arg(nodes, parent, name, JCMD_PARSER_SCOREBOARD_SLOT, 0, "", exec);
}

fn jcmd_add_score_holder(nodes: JavaCmdNode[>..]&, parent: i32, name: const u8[:], multiple: bool, exec: bool) -> i32 {
    let flags: i32 = if multiple { 1 } else { 0 };
    return jcmd_add_arg(nodes, parent, name, JCMD_PARSER_SCORE_HOLDER, flags, "", exec);
}

fn jcmd_add_swizzle(nodes: JavaCmdNode[>..]&, parent: i32, name: const u8[:], exec: bool) -> i32 {
    return jcmd_add_arg(nodes, parent, name, JCMD_PARSER_SWIZZLE, 0, "", exec);
}

fn jcmd_add_team(nodes: JavaCmdNode[>..]&, parent: i32, name: const u8[:], exec: bool) -> i32 {
    return jcmd_add_arg(nodes, parent, name, JCMD_PARSER_TEAM, 0, "", exec);
}

fn jcmd_add_item_slot(nodes: JavaCmdNode[>..]&, parent: i32, name: const u8[:], exec: bool) -> i32 {
    return jcmd_add_arg(nodes, parent, name, JCMD_PARSER_ITEM_SLOT, 0, "", exec);
}

fn jcmd_add_function(nodes: JavaCmdNode[>..]&, parent: i32, name: const u8[:], exec: bool) -> i32 {
    return jcmd_add_arg(nodes, parent, name, JCMD_PARSER_FUNCTION, 0, "", exec);
}

fn jcmd_add_entity_anchor(nodes: JavaCmdNode[>..]&, parent: i32, name: const u8[:], exec: bool) -> i32 {
    return jcmd_add_arg(nodes, parent, name, JCMD_PARSER_ENTITY_ANCHOR, 0, "", exec);
}

fn jcmd_add_int_range(nodes: JavaCmdNode[>..]&, parent: i32, name: const u8[:], exec: bool) -> i32 {
    return jcmd_add_arg(nodes, parent, name, JCMD_PARSER_INT_RANGE, 0, "", exec);
}

fn jcmd_add_dimension(nodes: JavaCmdNode[>..]&, parent: i32, name: const u8[:], exec: bool) -> i32 {
    return jcmd_add_arg(nodes, parent, name, JCMD_PARSER_DIMENSION, 0, "", exec);
}

fn jcmd_add_heightmap(nodes: JavaCmdNode[>..]&, parent: i32, name: const u8[:], exec: bool) -> i32 {
    return jcmd_add_arg(nodes, parent, name, JCMD_PARSER_HEIGHTMAP, 0, "", exec);
}

fn jcmd_add_double_min(nodes: JavaCmdNode[>..]&, parent: i32, name: const u8[:], min_val: f64, exec: bool) -> i32 {
    let idx = jcmd_add_arg(nodes, parent, name, JCMD_PARSER_DOUBLE, 0, "", exec);
    if min_val == min_val {
        nodes[idx].bounds_flags = JCMD_BOUND_MIN;
        nodes[idx].min_f64 = min_val;
    }
    return idx;
}

fn jcmd_add_double_bounds(nodes: JavaCmdNode[>..]&, parent: i32, name: const u8[:], min_val: f64, max_val: f64, exec: bool) -> i32 {
    let idx = jcmd_add_arg(nodes, parent, name, JCMD_PARSER_DOUBLE, 0, "", exec);
    let min_ok = min_val == min_val;
    let max_ok = max_val == max_val;
    if min_ok && max_ok {
        let lo = if min_val <= max_val { min_val } else { max_val };
        let hi = if min_val <= max_val { max_val } else { min_val };
        nodes[idx].bounds_flags = JCMD_BOUND_MIN | JCMD_BOUND_MAX;
        nodes[idx].min_f64 = lo;
        nodes[idx].max_f64 = hi;
    } else if min_ok {
        nodes[idx].bounds_flags = JCMD_BOUND_MIN;
        nodes[idx].min_f64 = min_val;
    } else if max_ok {
        nodes[idx].bounds_flags = JCMD_BOUND_MAX;
        nodes[idx].max_f64 = max_val;
    }
    return idx;
}

fn jcmd_add_time(nodes: JavaCmdNode[>..]&, parent: i32, name: const u8[:], min_ticks: i32, exec: bool) -> i32 {
    let idx = jcmd_add_arg(nodes, parent, name, JCMD_PARSER_TIME, 0, "", exec);
    nodes[idx].min_i32 = if min_ticks < 0 { 0 } else { min_ticks };
    return idx;
}

fn jcmd_add_resource_or_tag(nodes: JavaCmdNode[>..]&, parent: i32, name: const u8[:], registry: const u8[:], exec: bool) -> i32 {
    return jcmd_add_arg(nodes, parent, name, JCMD_PARSER_RESOURCE_OR_TAG, 0, registry, exec);
}

fn jcmd_add_resource_selector(nodes: JavaCmdNode[>..]&, parent: i32, name: const u8[:], registry: const u8[:], exec: bool) -> i32 {
    return jcmd_add_arg(nodes, parent, name, JCMD_PARSER_RESOURCE_SELECTOR, 0, registry, exec);
}

fn jcmd_add_column_pos(nodes: JavaCmdNode[>..]&, parent: i32, name: const u8[:], exec: bool) -> i32 {
    return jcmd_add_arg(nodes, parent, name, JCMD_PARSER_COLUMN_POS, 0, "", exec);
}

fn jcmd_add_team_color(nodes: JavaCmdNode[>..]&, parent: i32, name: const u8[:], exec: bool) -> i32 {
    return jcmd_add_arg(nodes, parent, name, JCMD_PARSER_TEAM_COLOR, 0, "", exec);
}

fn jcmd_add_hex_color(nodes: JavaCmdNode[>..]&, parent: i32, name: const u8[:], exec: bool) -> i32 {
    return jcmd_add_arg(nodes, parent, name, JCMD_PARSER_HEX_COLOR, 0, "", exec);
}

fn jcmd_add_context_float_provider(nodes: JavaCmdNode[>..]&, parent: i32, name: const u8[:], exec: bool) -> i32 {
    return jcmd_add_arg(nodes, parent, name, JCMD_PARSER_CONTEXT_FLOAT_PROVIDER, 0, "", exec);
}

fn jcmd_add_context_int_provider(nodes: JavaCmdNode[>..]&, parent: i32, name: const u8[:], exec: bool) -> i32 {
    return jcmd_add_arg(nodes, parent, name, JCMD_PARSER_CONTEXT_INT_PROVIDER, 0, "", exec);
}

fn jcmd_add_dialog(nodes: JavaCmdNode[>..]&, parent: i32, name: const u8[:], exec: bool) -> i32 {
    return jcmd_add_arg(nodes, parent, name, JCMD_PARSER_DIALOG, 0, "", exec);
}

fn jcmd_add_swing_animation(nodes: JavaCmdNode[>..]&, parent: i32, name: const u8[:], exec: bool) -> i32 {
    return jcmd_add_arg(nodes, parent, name, JCMD_PARSER_SWING_ANIMATION, 0, "", exec);
}

fn jcmd_add_uuid(nodes: JavaCmdNode[>..]&, parent: i32, name: const u8[:], exec: bool) -> i32 {
    return jcmd_add_arg(nodes, parent, name, JCMD_PARSER_UUID, 0, "", exec);
}
