// Java Edition 26.3 (Protocol 777) typed Brigadier subtrees for /damage, /execute, and PL9/PL10 commands.
namespace java_packets;

import protocol.java_packets.constants;
import protocol.java_packets.commands_builders;

// Zero-property Java 26.3 (Protocol 777) command_argument_type parsers used in extended subtrees.
const JPCE_PARSER_STYLE:          i32 = 19; // minecraft:style
const JPCE_PARSER_NBT_TAG:        i32 = 22; // minecraft:nbt_tag
const JPCE_PARSER_FLOAT_RANGE:    i32 = 40; // minecraft:float_range
const JPCE_PARSER_LOOT_TABLE:     i32 = 52; // minecraft:loot_table
const JPCE_PARSER_LOOT_PREDICATE: i32 = 53; // minecraft:loot_predicate
const JPCE_PARSER_LOOT_MODIFIER:  i32 = 54; // minecraft:loot_modifier
const JPCE_PARSER_SLOT_SOURCE:    i32 = 57; // minecraft:slot_source

fn jpce_add_style(nodes: JavaCmdNode[>..]&, parent: i32, name: const u8[:], exec: bool) -> i32 {
    return jcmd_add_arg(nodes, parent, name, JPCE_PARSER_STYLE, 0, "", exec);
}

fn jpce_add_nbt_tag(nodes: JavaCmdNode[>..]&, parent: i32, name: const u8[:], exec: bool) -> i32 {
    return jcmd_add_arg(nodes, parent, name, JPCE_PARSER_NBT_TAG, 0, "", exec);
}

fn jpce_add_float_range(nodes: JavaCmdNode[>..]&, parent: i32, name: const u8[:], exec: bool) -> i32 {
    return jcmd_add_arg(nodes, parent, name, JPCE_PARSER_FLOAT_RANGE, 0, "", exec);
}

fn jpce_add_loot_table(nodes: JavaCmdNode[>..]&, parent: i32, name: const u8[:], exec: bool) -> i32 {
    return jcmd_add_arg(nodes, parent, name, JPCE_PARSER_LOOT_TABLE, 0, "", exec);
}

fn jpce_add_loot_predicate(nodes: JavaCmdNode[>..]&, parent: i32, name: const u8[:], exec: bool) -> i32 {
    return jcmd_add_arg(nodes, parent, name, JPCE_PARSER_LOOT_PREDICATE, 0, "", exec);
}

fn jpce_add_loot_modifier(nodes: JavaCmdNode[>..]&, parent: i32, name: const u8[:], exec: bool) -> i32 {
    return jcmd_add_arg(nodes, parent, name, JPCE_PARSER_LOOT_MODIFIER, 0, "", exec);
}

fn jpce_add_slot_source(nodes: JavaCmdNode[>..]&, parent: i32, name: const u8[:], exec: bool) -> i32 {
    return jcmd_add_arg(nodes, parent, name, JPCE_PARSER_SLOT_SOURCE, 0, "", exec);
}

fn jcmd_attach_damage_tree(nodes: JavaCmdNode[>..]&, root_idx: i32) {
    let c = jcmd_add_lit(nodes, root_idx, "damage", false);
    let target = jcmd_add_entity(nodes, c, "target", false);
    let amount = jcmd_add_float_min(nodes, target, "amount", 0.0, true);
    let dtype = jcmd_add_resource(nodes, amount, "damageType", "minecraft:damage_type", true);
    let at_lit = jcmd_add_lit(nodes, dtype, "at", false);
    let _ = jcmd_add_vec3(nodes, at_lit, "location", true);
    let by_lit = jcmd_add_lit(nodes, dtype, "by", false);
    let by_ent = jcmd_add_entity(nodes, by_lit, "entity", true);
    let from_lit = jcmd_add_lit(nodes, by_ent, "from", false);
    let _ = jcmd_add_entity(nodes, from_lit, "cause", true);
}

fn jcmd_attach_execute_cond(nodes: JavaCmdNode[>..]&, cond_lit: i32, exec_node: i32) {
    let ent_lit = jcmd_add_lit(nodes, cond_lit, "entity", false);
    let ent_arg = jcmd_add_entities(nodes, ent_lit, "entities", true);
    jcmd_set_redirect(nodes, ent_arg, exec_node);

    let blk_lit = jcmd_add_lit(nodes, cond_lit, "block", false);
    let blk_pos = jcmd_add_block_pos(nodes, blk_lit, "pos", false);
    let blk_pred = jcmd_add_block_pred(nodes, blk_pos, "block", true);
    jcmd_set_redirect(nodes, blk_pred, exec_node);

    let blks_lit = jcmd_add_lit(nodes, cond_lit, "blocks", false);
    let b_start = jcmd_add_block_pos(nodes, blks_lit, "start", false);
    let b_end = jcmd_add_block_pos(nodes, b_start, "end", false);
    let b_dst = jcmd_add_block_pos(nodes, b_end, "destination", false);
    let b_all = jcmd_add_lit(nodes, b_dst, "all", true);
    let b_masked = jcmd_add_lit(nodes, b_dst, "masked", true);
    jcmd_set_redirect(nodes, b_all, exec_node);
    jcmd_set_redirect(nodes, b_masked, exec_node);

    let sc_lit = jcmd_add_lit(nodes, cond_lit, "score", false);
    let sc_tgt = jcmd_add_score_holder(nodes, sc_lit, "target", false, false);
    let sc_obj = jcmd_add_objective(nodes, sc_tgt, "targetObjective", false);
    let sc_match = jcmd_add_lit(nodes, sc_obj, "matches", false);
    let sc_rng = jcmd_add_int_range(nodes, sc_match, "range", true);
    jcmd_set_redirect(nodes, sc_rng, exec_node);
    let op_eq = jcmd_add_lit(nodes, sc_obj, "=", false);
    let op_lt = jcmd_add_lit(nodes, sc_obj, "<", false);
    let op_le = jcmd_add_lit(nodes, sc_obj, "<=", false);
    let op_gt = jcmd_add_lit(nodes, sc_obj, ">", false);
    let op_ge = jcmd_add_lit(nodes, sc_obj, ">=", false);
    let sc_src = jcmd_add_score_holder(nodes, op_eq, "source", false, false);
    jcmd_add_child(nodes, op_lt, sc_src); jcmd_add_child(nodes, op_le, sc_src);
    jcmd_add_child(nodes, op_gt, sc_src); jcmd_add_child(nodes, op_ge, sc_src);
    let sc_sobj = jcmd_add_objective(nodes, sc_src, "sourceObjective", true);
    jcmd_set_redirect(nodes, sc_sobj, exec_node);

    let dim_lit = jcmd_add_lit(nodes, cond_lit, "dimension", false);
    jcmd_set_redirect(nodes, jcmd_add_dimension(nodes, dim_lit, "dimension", true), exec_node);
    let load_lit = jcmd_add_lit(nodes, cond_lit, "loaded", false);
    jcmd_set_redirect(nodes, jcmd_add_block_pos(nodes, load_lit, "pos", true), exec_node);
    let bio_lit = jcmd_add_lit(nodes, cond_lit, "biome", false);
    let bio_pos = jcmd_add_block_pos(nodes, bio_lit, "pos", false);
    jcmd_set_redirect(nodes, jcmd_add_resource_or_tag(nodes, bio_pos, "biome", "minecraft:worldgen/biome", true), exec_node);
    let pred_lit = jcmd_add_lit(nodes, cond_lit, "predicate", false);
    jcmd_set_redirect(nodes, jpce_add_loot_predicate(nodes, pred_lit, "predicate", true), exec_node);

    let data_lit = jcmd_add_lit(nodes, cond_lit, "data", false);
    let db = jcmd_add_block_pos(nodes, jcmd_add_lit(nodes, data_lit, "block", false), "source", false);
    let de = jcmd_add_entity(nodes, jcmd_add_lit(nodes, data_lit, "entity", false), "source", false);
    let ds = jcmd_add_res_loc(nodes, jcmd_add_lit(nodes, data_lit, "storage", false), "source", false);
    let dp = jcmd_add_nbt_path(nodes, db, "path", true);
    jcmd_add_child(nodes, de, dp);
    jcmd_add_child(nodes, ds, dp);
    jcmd_set_redirect(nodes, dp, exec_node);

    let fn_lit = jcmd_add_lit(nodes, cond_lit, "function", false);
    jcmd_set_redirect(nodes, jcmd_add_function(nodes, fn_lit, "name", false), exec_node);

    let itm_lit = jcmd_add_lit(nodes, cond_lit, "items", false);
    let ib = jcmd_add_block_pos(nodes, jcmd_add_lit(nodes, itm_lit, "block", false), "source", false);
    let ie = jcmd_add_entities(nodes, jcmd_add_lit(nodes, itm_lit, "entity", false), "source", false);
    let islot = jpce_add_slot_source(nodes, ib, "slots", false);
    jcmd_add_child(nodes, ie, islot);
    jcmd_set_redirect(nodes, jcmd_add_item_pred(nodes, islot, "item_predicate", true), exec_node);

    let slt_lit = jcmd_add_lit(nodes, cond_lit, "slots", false);
    let sb = jcmd_add_block_pos(nodes, jcmd_add_lit(nodes, slt_lit, "block", false), "source", false);
    let se = jcmd_add_entities(nodes, jcmd_add_lit(nodes, slt_lit, "entity", false), "source", false);
    let sslot = jpce_add_slot_source(nodes, sb, "slots", true);
    jcmd_add_child(nodes, se, sslot);
    jcmd_set_redirect(nodes, sslot, exec_node);

    let sw_lit = jcmd_add_lit(nodes, cond_lit, "stopwatch", false);
    let sw_id = jcmd_add_res_loc(nodes, sw_lit, "id", false);
    jcmd_set_redirect(nodes, jpce_add_float_range(nodes, sw_id, "range", true), exec_node);
}

fn jcmd_attach_execute_tree(nodes: JavaCmdNode[>..]&, root_idx: i32) {
    let c = jcmd_add_lit(nodes, root_idx, "execute", false);
    jcmd_set_redirect(nodes, jcmd_add_lit(nodes, c, "run", false), root_idx);
    jcmd_set_redirect(nodes, jcmd_add_entities(nodes, jcmd_add_lit(nodes, c, "as", false), "targets", false), c);
    jcmd_set_redirect(nodes, jcmd_add_entities(nodes, jcmd_add_lit(nodes, c, "at", false), "targets", false), c);

    let pos_lit = jcmd_add_lit(nodes, c, "positioned", false);
    jcmd_set_redirect(nodes, jcmd_add_vec3(nodes, pos_lit, "pos", false), c);
    jcmd_set_redirect(nodes, jcmd_add_entities(nodes, jcmd_add_lit(nodes, pos_lit, "as", false), "targets", false), c);
    jcmd_set_redirect(nodes, jcmd_add_heightmap(nodes, jcmd_add_lit(nodes, pos_lit, "over", false), "heightmap", false), c);

    let rot_lit = jcmd_add_lit(nodes, c, "rotated", false);
    jcmd_set_redirect(nodes, jcmd_add_rotation(nodes, rot_lit, "rot", false), c);
    jcmd_set_redirect(nodes, jcmd_add_entities(nodes, jcmd_add_lit(nodes, rot_lit, "as", false), "targets", false), c);

    let fac_lit = jcmd_add_lit(nodes, c, "facing", false);
    jcmd_set_redirect(nodes, jcmd_add_vec3(nodes, fac_lit, "pos", false), c);
    let fac_tgt = jcmd_add_entities(nodes, jcmd_add_lit(nodes, fac_lit, "entity", false), "targets", false);
    jcmd_set_redirect(nodes, jcmd_add_entity_anchor(nodes, fac_tgt, "anchor", false), c);

    jcmd_set_redirect(nodes, jcmd_add_swizzle(nodes, jcmd_add_lit(nodes, c, "align", false), "axes", false), c);
    jcmd_set_redirect(nodes, jcmd_add_entity_anchor(nodes, jcmd_add_lit(nodes, c, "anchored", false), "anchor", false), c);
    jcmd_set_redirect(nodes, jcmd_add_dimension(nodes, jcmd_add_lit(nodes, c, "in", false), "dimension", false), c);

    let on_lit = jcmd_add_lit(nodes, c, "on", false);
    let on_names: const u8[:][8] = ["attacker", "controller", "leasher", "origin", "owner", "passengers", "target", "vehicle"];
    for oi in 8 { jcmd_set_redirect(nodes, jcmd_add_lit(nodes, on_lit, on_names[oi], false), c); }

    let sum_lit = jcmd_add_lit(nodes, c, "summon", false);
    jcmd_set_redirect(nodes, jcmd_add_resource(nodes, sum_lit, "entity", "minecraft:entity_type", false), c);

    jcmd_attach_execute_cond(nodes, jcmd_add_lit(nodes, c, "if", false), c);
    jcmd_attach_execute_cond(nodes, jcmd_add_lit(nodes, c, "unless", false), c);

    let st_lit = jcmd_add_lit(nodes, c, "store", false);
    let st_res = jcmd_add_lit(nodes, st_lit, "result", false);
    let st_suc = jcmd_add_lit(nodes, st_lit, "success", false);
    let st_sc = jcmd_add_lit(nodes, st_res, "score", false);
    jcmd_add_child(nodes, st_suc, st_sc);
    let st_sc_t = jcmd_add_score_holder(nodes, st_sc, "targets", true, false);
    jcmd_set_redirect(nodes, jcmd_add_objective(nodes, st_sc_t, "objective", false), c);
    let st_bb = jcmd_add_lit(nodes, st_res, "bossbar", false);
    jcmd_add_child(nodes, st_suc, st_bb);
    let st_bb_id = jcmd_add_res_loc(nodes, st_bb, "id", false);
    jcmd_set_redirect(nodes, jcmd_add_lit(nodes, st_bb_id, "value", false), c);
    jcmd_set_redirect(nodes, jcmd_add_lit(nodes, st_bb_id, "max", false), c);
    let st_blk = jcmd_add_lit(nodes, st_res, "block", false);
    jcmd_add_child(nodes, st_suc, st_blk);
    let st_blk_t = jcmd_add_block_pos(nodes, st_blk, "target", false);
    let st_ent = jcmd_add_lit(nodes, st_res, "entity", false);
    jcmd_add_child(nodes, st_suc, st_ent);
    let st_ent_t = jcmd_add_entity(nodes, st_ent, "target", false);
    let st_sto = jcmd_add_lit(nodes, st_res, "storage", false);
    jcmd_add_child(nodes, st_suc, st_sto);
    let st_sto_t = jcmd_add_res_loc(nodes, st_sto, "target", false);
    let st_sto_p = jcmd_add_nbt_path(nodes, st_sto_t, "path", false);
    jcmd_add_child(nodes, st_blk_t, st_sto_p);
    jcmd_add_child(nodes, st_ent_t, st_sto_p);
    let st_t0 = jcmd_add_lit(nodes, st_sto_p, "byte", false);
    let st_t1 = jcmd_add_lit(nodes, st_sto_p, "short", false);
    let st_t2 = jcmd_add_lit(nodes, st_sto_p, "int", false);
    let st_t3 = jcmd_add_lit(nodes, st_sto_p, "long", false);
    let st_t4 = jcmd_add_lit(nodes, st_sto_p, "float", false);
    let st_t5 = jcmd_add_lit(nodes, st_sto_p, "double", false);
    let st_scale = jcmd_add_double(nodes, st_t0, "scale", false);
    jcmd_add_child(nodes, st_t1, st_scale); jcmd_add_child(nodes, st_t2, st_scale);
    jcmd_add_child(nodes, st_t3, st_scale); jcmd_add_child(nodes, st_t4, st_scale);
    jcmd_add_child(nodes, st_t5, st_scale);
    jcmd_set_redirect(nodes, st_scale, c);
}

fn jcmd_attach_scoreboard_tree(nodes: JavaCmdNode[>..]&, root_idx: i32) {
    let c = jcmd_add_lit(nodes, root_idx, "scoreboard", false);
    let objs = jcmd_add_lit(nodes, c, "objectives", false);
    let _ = jcmd_add_lit(nodes, objs, "list", true);
    let o_add = jcmd_add_lit(nodes, objs, "add", false);
    let o_aname = jcmd_add_word(nodes, o_add, "objective", false);
    let o_acrit = jcmd_add_objective_criteria(nodes, o_aname, "criteria", true);
    let _ = jcmd_add_component(nodes, o_acrit, "displayName", true);
    let o_rem = jcmd_add_lit(nodes, objs, "remove", false);
    let _ = jcmd_add_objective(nodes, o_rem, "objective", true);
    let o_disp = jcmd_add_lit(nodes, objs, "setdisplay", false);
    let o_slot = jcmd_add_scoreboard_slot(nodes, o_disp, "slot", true);
    let _ = jcmd_add_objective(nodes, o_slot, "objective", true);
    let o_mod = jcmd_add_lit(nodes, objs, "modify", false);
    let o_mobj = jcmd_add_objective(nodes, o_mod, "objective", false);
    let o_mau = jcmd_add_lit(nodes, o_mobj, "displayautoupdate", false);
    let _ = jcmd_add_bool(nodes, o_mau, "value", true);
    let o_mdn = jcmd_add_lit(nodes, o_mobj, "displayname", false);
    let _ = jcmd_add_component(nodes, o_mdn, "displayName", true);
    let o_mnf = jcmd_add_lit(nodes, o_mobj, "numberformat", true);
    let _ = jcmd_add_lit(nodes, o_mnf, "blank", true);
    let o_mfix = jcmd_add_lit(nodes, o_mnf, "fixed", false);
    let _ = jcmd_add_component(nodes, o_mfix, "contents", true);
    let o_msty = jcmd_add_lit(nodes, o_mnf, "styled", false);
    let _ = jpce_add_style(nodes, o_msty, "style", true);
    let o_mrt = jcmd_add_lit(nodes, o_mobj, "rendertype", false);
    let _ = jcmd_add_lit(nodes, o_mrt, "hearts", true);
    let _ = jcmd_add_lit(nodes, o_mrt, "integer", true);

    let plrs = jcmd_add_lit(nodes, c, "players", false);
    let p_list = jcmd_add_lit(nodes, plrs, "list", true);
    let _ = jcmd_add_score_holder(nodes, p_list, "target", false, true);
    let p_get = jcmd_add_lit(nodes, plrs, "get", false);
    let p_gt = jcmd_add_score_holder(nodes, p_get, "target", false, false);
    let _ = jcmd_add_objective(nodes, p_gt, "objective", true);
    let p_set = jcmd_add_lit(nodes, plrs, "set", false);
    let p_st = jcmd_add_score_holder(nodes, p_set, "targets", true, false);
    let p_so = jcmd_add_objective(nodes, p_st, "objective", false);
    let _ = jcmd_add_int(nodes, p_so, "score", true);
    let p_add = jcmd_add_lit(nodes, plrs, "add", false);
    let p_rem = jcmd_add_lit(nodes, plrs, "remove", false);
    let p_mt = jcmd_add_score_holder(nodes, p_add, "targets", true, false);
    jcmd_add_child(nodes, p_rem, p_mt);
    let p_mo = jcmd_add_objective(nodes, p_mt, "objective", false);
    let _ = jcmd_add_int_min(nodes, p_mo, "score", 0, true);
    let p_disp = jcmd_add_lit(nodes, plrs, "display", false);
    let p_dnm = jcmd_add_lit(nodes, p_disp, "name", false);
    let p_dnt = jcmd_add_score_holder(nodes, p_dnm, "targets", true, false);
    let p_dno = jcmd_add_objective(nodes, p_dnt, "objective", true);
    let _ = jcmd_add_component(nodes, p_dno, "name", true);
    let p_dnf = jcmd_add_lit(nodes, p_disp, "numberformat", false);
    let p_dnft = jcmd_add_score_holder(nodes, p_dnf, "targets", true, false);
    let p_dnfo = jcmd_add_objective(nodes, p_dnft, "objective", true);
    let _ = jcmd_add_lit(nodes, p_dnfo, "blank", true);
    let p_dfix = jcmd_add_lit(nodes, p_dnfo, "fixed", false);
    let _ = jcmd_add_component(nodes, p_dfix, "contents", true);
    let p_dsty = jcmd_add_lit(nodes, p_dnfo, "styled", false);
    let _ = jpce_add_style(nodes, p_dsty, "style", true);
    let p_rst = jcmd_add_lit(nodes, plrs, "reset", false);
    let p_rt = jcmd_add_score_holder(nodes, p_rst, "targets", true, true);
    let _ = jcmd_add_objective(nodes, p_rt, "objective", true);
    let p_en = jcmd_add_lit(nodes, plrs, "enable", false);
    let p_et = jcmd_add_score_holder(nodes, p_en, "targets", true, false);
    let _ = jcmd_add_objective(nodes, p_et, "objective", true);
    let p_op = jcmd_add_lit(nodes, plrs, "operation", false);
    let p_ot = jcmd_add_score_holder(nodes, p_op, "targets", true, false);
    let p_oo = jcmd_add_objective(nodes, p_ot, "targetObjective", false);
    let p_oop = jcmd_add_operation(nodes, p_oo, "operation", false);
    let p_os = jcmd_add_score_holder(nodes, p_oop, "source", true, false);
    let _ = jcmd_add_objective(nodes, p_os, "sourceObjective", true);
}

fn jcmd_attach_ext_tree(nodes: JavaCmdNode[>..]&, root_idx: i32, nm: const u8[:]) -> bool {
    if nm == "damage" {
        jcmd_attach_damage_tree(nodes, root_idx);
        return true;
    }
    if nm == "execute" {
        jcmd_attach_execute_tree(nodes, root_idx);
        return true;
    }
    if nm == "scoreboard" {
        jcmd_attach_scoreboard_tree(nodes, root_idx);
        return true;
    }
    if nm == "tag" {
        let c = jcmd_add_lit(nodes, root_idx, nm, false);
        let t = jcmd_add_entities(nodes, c, "targets", false);
        let a = jcmd_add_lit(nodes, t, "add", false);
        let r = jcmd_add_lit(nodes, t, "remove", false);
        let name_arg = jcmd_add_word(nodes, a, "name", true);
        jcmd_add_child(nodes, r, name_arg);
        let _ = jcmd_add_lit(nodes, t, "list", true);
        return true;
    }
    if nm == "team" {
        let c = jcmd_add_lit(nodes, root_idx, nm, false);
        let l = jcmd_add_lit(nodes, c, "list", true);
        let _ = jcmd_add_team(nodes, l, "team", true);
        let a = jcmd_add_lit(nodes, c, "add", false);
        let an = jcmd_add_word(nodes, a, "team", true);
        let _ = jcmd_add_component(nodes, an, "displayName", true);
        let r = jcmd_add_lit(nodes, c, "remove", false);
        let _ = jcmd_add_team(nodes, r, "team", true);
        let e = jcmd_add_lit(nodes, c, "empty", false);
        let _ = jcmd_add_team(nodes, e, "team", true);
        let j = jcmd_add_lit(nodes, c, "join", false);
        let jt = jcmd_add_team(nodes, j, "team", true);
        let _ = jcmd_add_score_holder(nodes, jt, "members", true, true);
        let lv = jcmd_add_lit(nodes, c, "leave", false);
        let _ = jcmd_add_score_holder(nodes, lv, "members", true, true);
        let m = jcmd_add_lit(nodes, c, "modify", false);
        let mt = jcmd_add_team(nodes, m, "team", false);
        let cr = jcmd_add_lit(nodes, mt, "collisionRule", false);
        let _ = jcmd_add_lit(nodes, cr, "always", true);
        let _ = jcmd_add_lit(nodes, cr, "never", true);
        let _ = jcmd_add_lit(nodes, cr, "pushOtherTeams", true);
        let _ = jcmd_add_lit(nodes, cr, "pushOwnTeam", true);
        let mc = jcmd_add_lit(nodes, mt, "color", false);
        let _ = jcmd_add_lit(nodes, mc, "reset", true);
        let _ = jcmd_add_team_color(nodes, mc, "value", true);
        let dmv = jcmd_add_lit(nodes, mt, "deathMessageVisibility", false);
        let _ = jcmd_add_lit(nodes, dmv, "always", true);
        let _ = jcmd_add_lit(nodes, dmv, "hideForOtherTeams", true);
        let _ = jcmd_add_lit(nodes, dmv, "hideForOwnTeam", true);
        let _ = jcmd_add_lit(nodes, dmv, "never", true);
        let dn = jcmd_add_lit(nodes, mt, "displayName", false);
        let _ = jcmd_add_component(nodes, dn, "displayName", true);
        let ff = jcmd_add_lit(nodes, mt, "friendlyFire", false);
        let _ = jcmd_add_bool(nodes, ff, "allowed", true);
        let ntv = jcmd_add_lit(nodes, mt, "nametagVisibility", false);
        let _ = jcmd_add_lit(nodes, ntv, "always", true);
        let _ = jcmd_add_lit(nodes, ntv, "hideForOtherTeams", true);
        let _ = jcmd_add_lit(nodes, ntv, "hideForOwnTeam", true);
        let _ = jcmd_add_lit(nodes, ntv, "never", true);
        let pf = jcmd_add_lit(nodes, mt, "prefix", false);
        let _ = jcmd_add_component(nodes, pf, "prefix", true);
        let sfi = jcmd_add_lit(nodes, mt, "seeFriendlyInvisibles", false);
        let _ = jcmd_add_bool(nodes, sfi, "allowed", true);
        let sf = jcmd_add_lit(nodes, mt, "suffix", false);
        let _ = jcmd_add_component(nodes, sf, "suffix", true);
        return true;
    }
    if nm == "bossbar" {
        let c = jcmd_add_lit(nodes, root_idx, nm, false);
        let _ = jcmd_add_lit(nodes, c, "list", true);
        let a = jcmd_add_lit(nodes, c, "add", false);
        let aid = jcmd_add_res_loc(nodes, a, "id", false);
        let _ = jcmd_add_component(nodes, aid, "name", true);
        let g = jcmd_add_lit(nodes, c, "get", false);
        let gid = jcmd_add_res_loc(nodes, g, "id", false);
        jcmd_set_suggestions(nodes, gid, "minecraft:ask_server");
        let _ = jcmd_add_lit(nodes, gid, "max", true);
        let _ = jcmd_add_lit(nodes, gid, "players", true);
        let _ = jcmd_add_lit(nodes, gid, "value", true);
        let _ = jcmd_add_lit(nodes, gid, "visible", true);
        let r = jcmd_add_lit(nodes, c, "remove", false);
        let rid = jcmd_add_res_loc(nodes, r, "id", true);
        jcmd_set_suggestions(nodes, rid, "minecraft:ask_server");
        let s = jcmd_add_lit(nodes, c, "set", false);
        let sid = jcmd_add_res_loc(nodes, s, "id", false);
        jcmd_set_suggestions(nodes, sid, "minecraft:ask_server");
        let sv = jcmd_add_lit(nodes, sid, "value", false);
        let _ = jcmd_add_int_min(nodes, sv, "value", 0, true);
        let sm = jcmd_add_lit(nodes, sid, "max", false);
        let _ = jcmd_add_int_min(nodes, sm, "max", 1, true);
        let svis = jcmd_add_lit(nodes, sid, "visible", false);
        let _ = jcmd_add_bool(nodes, svis, "visible", true);
        let sname = jcmd_add_lit(nodes, sid, "name", false);
        let _ = jcmd_add_component(nodes, sname, "name", true);
        let spl = jcmd_add_lit(nodes, sid, "players", true);
        let _ = jcmd_add_players(nodes, spl, "targets", true);
        let scol = jcmd_add_lit(nodes, sid, "color", false);
        let bb_colors: const u8[:][7] = ["blue", "green", "pink", "purple", "red", "white", "yellow"];
        for ci in 7 { let _ = jcmd_add_lit(nodes, scol, bb_colors[ci], true); }
        let ssty = jcmd_add_lit(nodes, sid, "style", false);
        let bb_styles: const u8[:][5] = ["notched_6", "notched_10", "notched_12", "notched_20", "progress"];
        for si in 5 { let _ = jcmd_add_lit(nodes, ssty, bb_styles[si], true); }
        return true;
    }
    if nm == "attribute" {
        let c = jcmd_add_lit(nodes, root_idx, nm, false);
        let t = jcmd_add_entity(nodes, c, "target", false);
        let attr = jcmd_add_resource(nodes, t, "attribute", "minecraft:attribute", false);
        let g = jcmd_add_lit(nodes, attr, "get", true);
        let _ = jcmd_add_double(nodes, g, "scale", true);
        let b = jcmd_add_lit(nodes, attr, "base", false);
        let bg = jcmd_add_lit(nodes, b, "get", true);
        let _ = jcmd_add_double(nodes, bg, "scale", true);
        let bs = jcmd_add_lit(nodes, b, "set", false);
        let _ = jcmd_add_double(nodes, bs, "value", true);
        let _ = jcmd_add_lit(nodes, b, "reset", true);
        let m = jcmd_add_lit(nodes, attr, "modifier", false);
        let ma = jcmd_add_lit(nodes, m, "add", false);
        let maid = jcmd_add_res_loc(nodes, ma, "id", false);
        let maval = jcmd_add_double(nodes, maid, "value", false);
        let _ = jcmd_add_lit(nodes, maval, "add_value", true);
        let _ = jcmd_add_lit(nodes, maval, "add_multiplied_base", true);
        let _ = jcmd_add_lit(nodes, maval, "add_multiplied_total", true);
        let mr = jcmd_add_lit(nodes, m, "remove", false);
        let _ = jcmd_add_res_loc(nodes, mr, "id", true);
        let mv = jcmd_add_lit(nodes, m, "value", false);
        let mvg = jcmd_add_lit(nodes, mv, "get", false);
        let mvid = jcmd_add_res_loc(nodes, mvg, "id", true);
        let _ = jcmd_add_double(nodes, mvid, "scale", true);
        return true;
    }
    if nm == "item" {
        let c = jcmd_add_lit(nodes, root_idx, nm, false);
        let mod_l = jcmd_add_lit(nodes, c, "modify", false);
        let mb = jcmd_add_lit(nodes, mod_l, "block", false);
        let mbp = jcmd_add_block_pos(nodes, mb, "target", false);
        let me = jcmd_add_lit(nodes, mod_l, "entity", false);
        let met = jcmd_add_entities(nodes, me, "target", false);
        let mslot = jpce_add_slot_source(nodes, mbp, "slots", false);
        jcmd_add_child(nodes, met, mslot);
        let _ = jpce_add_loot_modifier(nodes, mslot, "modifier", true);
        let fill_l = jcmd_add_lit(nodes, c, "fill", false);
        let ovr_l = jcmd_add_lit(nodes, c, "override", false);
        let rep = jcmd_add_lit(nodes, c, "replace", false);
        let rb = jcmd_add_lit(nodes, rep, "block", false);
        let rbp = jcmd_add_block_pos(nodes, rb, "target", false);
        let re = jcmd_add_lit(nodes, rep, "entity", false);
        let ret = jcmd_add_entities(nodes, re, "target", false);
        jcmd_add_child(nodes, fill_l, rb);
        jcmd_add_child(nodes, fill_l, re);
        jcmd_add_child(nodes, ovr_l, rb);
        jcmd_add_child(nodes, ovr_l, re);
        let slot = jpce_add_slot_source(nodes, rbp, "slots", false);
        jcmd_add_child(nodes, ret, slot);
        let w = jcmd_add_lit(nodes, slot, "with", false);
        let it = jcmd_add_item_stack(nodes, w, "item", true);
        let _ = jcmd_add_int_bounds(nodes, it, "count", 1, 99, true);
        let fr = jcmd_add_lit(nodes, slot, "from", false);
        let fb = jcmd_add_lit(nodes, fr, "block", false);
        let fbp = jcmd_add_block_pos(nodes, fb, "source", false);
        let fe = jcmd_add_lit(nodes, fr, "entity", false);
        let fet = jcmd_add_entities(nodes, fe, "source", false);
        let fslot = jpce_add_slot_source(nodes, fbp, "sourceSlots", true);
        jcmd_add_child(nodes, fet, fslot);
        let _ = jpce_add_loot_modifier(nodes, fslot, "modifier", true);
        return true;
    }
    if nm == "ride" {
        let c = jcmd_add_lit(nodes, root_idx, nm, false);
        let t = jcmd_add_entity(nodes, c, "target", false);
        let m = jcmd_add_lit(nodes, t, "mount", false);
        let _ = jcmd_add_entity(nodes, m, "vehicle", true);
        let _ = jcmd_add_lit(nodes, t, "dismount", true);
        return true;
    }
    if nm == "stopsound" {
        let c = jcmd_add_lit(nodes, root_idx, nm, false);
        let t = jcmd_add_players(nodes, c, "targets", true);
        let sources: const u8[:][12] = [
            "*", "master", "music", "record", "weather", "block",
            "hostile", "neutral", "player", "ambient", "voice", "ui",
        ];
        let s0 = jcmd_add_lit(nodes, t, sources[0], false);
        let snd = jcmd_add_res_loc(nodes, s0, "sound", true);
        jcmd_set_suggestions(nodes, snd, "minecraft:available_sounds");
        for si in 1..12 {
            let sn = jcmd_add_lit(nodes, t, sources[si], true);
            jcmd_add_child(nodes, sn, snd);
        }
        return true;
    }
    if nm == "worldborder" {
        let c = jcmd_add_lit(nodes, root_idx, nm, false);
        let _ = jcmd_add_lit(nodes, c, "get", true);
        let s = jcmd_add_lit(nodes, c, "set", false);
        let sd = jcmd_add_double_bounds(nodes, s, "distance", -59999968.0, 59999968.0, true);
        let _ = jcmd_add_time(nodes, sd, "time", 0, true);
        let a = jcmd_add_lit(nodes, c, "add", false);
        let ad = jcmd_add_double_bounds(nodes, a, "distance", -59999968.0, 59999968.0, true);
        let _ = jcmd_add_time(nodes, ad, "time", 0, true);
        let ctr = jcmd_add_lit(nodes, c, "center", false);
        let _ = jcmd_add_vec2(nodes, ctr, "pos", true);
        let dmg = jcmd_add_lit(nodes, c, "damage", false);
        let da = jcmd_add_lit(nodes, dmg, "amount", false);
        let _ = jcmd_add_float_min(nodes, da, "damagePerBlock", 0.0, true);
        let db = jcmd_add_lit(nodes, dmg, "buffer", false);
        let _ = jcmd_add_float_min(nodes, db, "distance", 0.0, true);
        let wrn = jcmd_add_lit(nodes, c, "warning", false);
        let wd = jcmd_add_lit(nodes, wrn, "distance", false);
        let _ = jcmd_add_int_min(nodes, wd, "distance", 0, true);
        let wt = jcmd_add_lit(nodes, wrn, "time", false);
        let _ = jcmd_add_time(nodes, wt, "time", 0, true);
        return true;
    }
    if nm == "tellraw" {
        let c = jcmd_add_lit(nodes, root_idx, nm, false);
        let t = jcmd_add_players(nodes, c, "targets", false);
        let _ = jcmd_add_component(nodes, t, "message", true);
        return true;
    }
    if nm == "forceload" {
        let c = jcmd_add_lit(nodes, root_idx, nm, false);
        let a = jcmd_add_lit(nodes, c, "add", false);
        let af = jcmd_add_column_pos(nodes, a, "from", true);
        let _ = jcmd_add_column_pos(nodes, af, "to", true);
        let r = jcmd_add_lit(nodes, c, "remove", false);
        let _ = jcmd_add_lit(nodes, r, "all", true);
        let rf = jcmd_add_column_pos(nodes, r, "from", true);
        let _ = jcmd_add_column_pos(nodes, rf, "to", true);
        let q = jcmd_add_lit(nodes, c, "query", true);
        let _ = jcmd_add_column_pos(nodes, q, "pos", true);
        return true;
    }
    if nm == "random" {
        let c = jcmd_add_lit(nodes, root_idx, nm, false);
        let v = jcmd_add_lit(nodes, c, "value", false);
        let r = jcmd_add_lit(nodes, c, "roll", false);
        let rng = jcmd_add_int_range(nodes, v, "range", true);
        jcmd_add_child(nodes, r, rng);
        let _ = jcmd_add_res_loc(nodes, rng, "sequence", true);
        let rst = jcmd_add_lit(nodes, c, "reset", false);
        let r_all = jcmd_add_lit(nodes, rst, "*", true);
        let r_seq = jcmd_add_res_loc(nodes, rst, "sequence", true);
        let r_seed = jcmd_add_int(nodes, r_all, "seed", true);
        jcmd_add_child(nodes, r_seq, r_seed);
        let r_iws = jcmd_add_bool(nodes, r_seed, "includeWorldSeed", true);
        let _ = jcmd_add_bool(nodes, r_iws, "includeSequenceId", true);
        return true;
    }
    if nm == "defaultgamemode" {
        let c = jcmd_add_lit(nodes, root_idx, nm, false);
        let _ = jcmd_add_gamemode(nodes, c, "gamemode", true);
        return true;
    }
    if nm == "setidletimeout" {
        let c = jcmd_add_lit(nodes, root_idx, nm, false);
        let _ = jcmd_add_int_min(nodes, c, "minutes", 0, true);
        return true;
    }
    if nm == "return" {
        let c = jcmd_add_lit(nodes, root_idx, nm, false);
        let _ = jcmd_add_int(nodes, c, "value", true);
        let _ = jcmd_add_lit(nodes, c, "fail", true);
        let r = jcmd_add_lit(nodes, c, "run", false);
        jcmd_set_redirect(nodes, r, root_idx);
        return true;
    }
    if nm == "function" {
        let c = jcmd_add_lit(nodes, root_idx, nm, false);
        let fn_arg = jcmd_add_function(nodes, c, "name", true);
        let _ = jcmd_add_nbt_compound(nodes, fn_arg, "arguments", true);
        let w = jcmd_add_lit(nodes, fn_arg, "with", false);
        let wb = jcmd_add_lit(nodes, w, "block", false);
        let wbp = jcmd_add_block_pos(nodes, wb, "source", true);
        let we = jcmd_add_lit(nodes, w, "entity", false);
        let wet = jcmd_add_entity(nodes, we, "source", true);
        let ws = jcmd_add_lit(nodes, w, "storage", false);
        let wst = jcmd_add_res_loc(nodes, ws, "source", true);
        let wpth = jcmd_add_nbt_path(nodes, wbp, "path", true);
        jcmd_add_child(nodes, wet, wpth);
        jcmd_add_child(nodes, wst, wpth);
        return true;
    }
    if nm == "datapack" {
        let c = jcmd_add_lit(nodes, root_idx, nm, false);
        let l = jcmd_add_lit(nodes, c, "list", true);
        let _ = jcmd_add_lit(nodes, l, "available", true);
        let _ = jcmd_add_lit(nodes, l, "enabled", true);
        let e = jcmd_add_lit(nodes, c, "enable", false);
        let en = jcmd_add_arg(nodes, e, "name", JCMD_PARSER_STRING, 1, "", true);
        jcmd_set_suggestions(nodes, en, "minecraft:ask_server");
        let _ = jcmd_add_lit(nodes, en, "first", true);
        let _ = jcmd_add_lit(nodes, en, "last", true);
        let eb = jcmd_add_lit(nodes, en, "before", false);
        let ea = jcmd_add_lit(nodes, en, "after", false);
        let ex = jcmd_add_arg(nodes, eb, "existing", JCMD_PARSER_STRING, 1, "", true);
        jcmd_set_suggestions(nodes, ex, "minecraft:ask_server");
        jcmd_add_child(nodes, ea, ex);
        let d = jcmd_add_lit(nodes, c, "disable", false);
        let dn = jcmd_add_arg(nodes, d, "name", JCMD_PARSER_STRING, 1, "", true);
        jcmd_set_suggestions(nodes, dn, "minecraft:ask_server");
        let cr = jcmd_add_lit(nodes, c, "create", false);
        let cid = jcmd_add_arg(nodes, cr, "id", JCMD_PARSER_STRING, 1, "", false);
        let _ = jcmd_add_component(nodes, cid, "description", true);
        return true;
    }
    if nm == "spectate" {
        let c = jcmd_add_lit(nodes, root_idx, nm, true);
        let t = jcmd_add_entity(nodes, c, "target", true);
        let _ = jcmd_add_player(nodes, t, "player", true);
        return true;
    }
    if nm == "trigger" {
        let c = jcmd_add_lit(nodes, root_idx, nm, false);
        let o = jcmd_add_objective(nodes, c, "objective", true);
        let a = jcmd_add_lit(nodes, o, "add", false);
        let s = jcmd_add_lit(nodes, o, "set", false);
        let v = jcmd_add_int(nodes, a, "value", true);
        jcmd_add_child(nodes, s, v);
        return true;
    }
    if nm == "rotate" {
        let c = jcmd_add_lit(nodes, root_idx, nm, false);
        let t = jcmd_add_entity(nodes, c, "target", false);
        let _ = jcmd_add_rotation(nodes, t, "rotation", true);
        let f = jcmd_add_lit(nodes, t, "facing", false);
        let _ = jcmd_add_vec3(nodes, f, "facingLocation", true);
        let fe = jcmd_add_lit(nodes, f, "entity", false);
        let fet = jcmd_add_entity(nodes, fe, "facingEntity", true);
        let _ = jcmd_add_entity_anchor(nodes, fet, "facingAnchor", true);
        return true;
    }
    if nm == "data" {
        let c = jcmd_add_lit(nodes, root_idx, nm, false);
        let g = jcmd_add_lit(nodes, c, "get", false);
        let gb = jcmd_add_block_pos(nodes, jcmd_add_lit(nodes, g, "block", false), "target", true);
        let ge = jcmd_add_entity(nodes, jcmd_add_lit(nodes, g, "entity", false), "target", true);
        let gs = jcmd_add_res_loc(nodes, jcmd_add_lit(nodes, g, "storage", false), "target", true);
        let gp = jcmd_add_nbt_path(nodes, gb, "path", true);
        jcmd_add_child(nodes, ge, gp);
        jcmd_add_child(nodes, gs, gp);
        let _ = jcmd_add_double(nodes, gp, "scale", true);

        let m = jcmd_add_lit(nodes, c, "merge", false);
        let mrb = jcmd_add_block_pos(nodes, jcmd_add_lit(nodes, m, "block", false), "target", false);
        let mre = jcmd_add_entity(nodes, jcmd_add_lit(nodes, m, "entity", false), "target", false);
        let mrs = jcmd_add_res_loc(nodes, jcmd_add_lit(nodes, m, "storage", false), "target", false);
        let nbt = jcmd_add_nbt_compound(nodes, mrb, "nbt", true);
        jcmd_add_child(nodes, mre, nbt);
        jcmd_add_child(nodes, mrs, nbt);

        let r = jcmd_add_lit(nodes, c, "remove", false);
        let rmb = jcmd_add_block_pos(nodes, jcmd_add_lit(nodes, r, "block", false), "target", false);
        let rme = jcmd_add_entity(nodes, jcmd_add_lit(nodes, r, "entity", false), "target", false);
        let rms = jcmd_add_res_loc(nodes, jcmd_add_lit(nodes, r, "storage", false), "target", false);
        let rp = jcmd_add_nbt_path(nodes, rmb, "path", true);
        jcmd_add_child(nodes, rme, rp);
        jcmd_add_child(nodes, rms, rp);

        let mod_l = jcmd_add_lit(nodes, c, "modify", false);
        let mb = jcmd_add_block_pos(nodes, jcmd_add_lit(nodes, mod_l, "block", false), "target", false);
        let me = jcmd_add_entity(nodes, jcmd_add_lit(nodes, mod_l, "entity", false), "target", false);
        let ms = jcmd_add_res_loc(nodes, jcmd_add_lit(nodes, mod_l, "storage", false), "target", false);
        let mp = jcmd_add_nbt_path(nodes, mb, "targetPath", false);
        jcmd_add_child(nodes, me, mp); jcmd_add_child(nodes, ms, mp);
        let m_app = jcmd_add_lit(nodes, mp, "append", false);
        let m_mrg = jcmd_add_lit(nodes, mp, "merge", false);
        let m_pre = jcmd_add_lit(nodes, mp, "prepend", false);
        let m_set = jcmd_add_lit(nodes, mp, "set", false);
        let m_ins = jcmd_add_int(nodes, jcmd_add_lit(nodes, mp, "insert", false), "index", false);
        let src_cmp = jcmd_add_lit(nodes, m_app, "compute", false);
        let src_from = jcmd_add_lit(nodes, m_app, "from", false);
        let src_str = jcmd_add_lit(nodes, m_app, "string", false);
        let src_val = jcmd_add_lit(nodes, m_app, "value", false);
        let _ = jpce_add_nbt_tag(nodes, src_val, "value", true);
        let m_ops = [m_mrg, m_pre, m_set, m_ins];
        for mo in m_ops {
            jcmd_add_child(nodes, mo, src_cmp);
            jcmd_add_child(nodes, mo, src_from);
            jcmd_add_child(nodes, mo, src_str);
            jcmd_add_child(nodes, mo, src_val);
        }
        let cb = jcmd_add_block_pos(nodes, jcmd_add_lit(nodes, src_cmp, "block", false), "computePos", false);
        let cd = jcmd_add_lit(nodes, src_cmp, "default", false);
        let ce = jcmd_add_entity(nodes, jcmd_add_lit(nodes, src_cmp, "entity", false), "computeTarget", false);
        let cfl = jcmd_add_lit(nodes, cb, "float", false);
        let _ = jcmd_add_context_float_provider(nodes, cfl, "provider", true);
        let cin = jcmd_add_lit(nodes, cb, "integer", false);
        let _ = jcmd_add_context_int_provider(nodes, cin, "provider", true);
        jcmd_add_child(nodes, cd, cfl); jcmd_add_child(nodes, cd, cin);
        jcmd_add_child(nodes, ce, cfl); jcmd_add_child(nodes, ce, cin);
        let fb = jcmd_add_block_pos(nodes, jcmd_add_lit(nodes, src_from, "block", false), "source", true);
        let fe = jcmd_add_entity(nodes, jcmd_add_lit(nodes, src_from, "entity", false), "source", true);
        let fs = jcmd_add_res_loc(nodes, jcmd_add_lit(nodes, src_from, "storage", false), "source", true);
        let fp = jcmd_add_nbt_path(nodes, fb, "sourcePath", true);
        jcmd_add_child(nodes, fe, fp); jcmd_add_child(nodes, fs, fp);
        let sb = jcmd_add_block_pos(nodes, jcmd_add_lit(nodes, src_str, "block", false), "source", true);
        let se = jcmd_add_entity(nodes, jcmd_add_lit(nodes, src_str, "entity", false), "source", true);
        let ss = jcmd_add_res_loc(nodes, jcmd_add_lit(nodes, src_str, "storage", false), "source", true);
        let sp_n = jcmd_add_nbt_path(nodes, sb, "sourcePath", true);
        jcmd_add_child(nodes, se, sp_n); jcmd_add_child(nodes, ss, sp_n);
        let s_st = jcmd_add_int(nodes, sp_n, "start", true);
        let _ = jcmd_add_int(nodes, s_st, "end", true);
        return true;
    }
    if nm == "schedule" {
        let c = jcmd_add_lit(nodes, root_idx, nm, false);
        let f = jcmd_add_lit(nodes, c, "function", false);
        let fn_arg = jcmd_add_function(nodes, f, "function", false);
        let tm = jcmd_add_time(nodes, fn_arg, "time", 0, true);
        let _ = jcmd_add_lit(nodes, tm, "append", true);
        let _ = jcmd_add_lit(nodes, tm, "replace", true);
        let cl = jcmd_add_lit(nodes, c, "clear", false);
        let clf = jcmd_add_res_loc(nodes, cl, "function", true);
        jcmd_set_suggestions(nodes, clf, "minecraft:ask_server");
        return true;
    }
    if nm == "tell" || nm == "w" {
        let c = jcmd_add_lit(nodes, root_idx, nm, false);
        let p = jcmd_add_players(nodes, c, "targets", false);
        let _ = jcmd_add_message(nodes, p, "message", true);
        return true;
    }
    if nm == "teammsg" || nm == "tm" {
        let c = jcmd_add_lit(nodes, root_idx, nm, false);
        let _ = jcmd_add_message(nodes, c, "message", true);
        return true;
    }
    if nm == "teleport" {
        let c = jcmd_add_lit(nodes, root_idx, nm, false);
        let _ = jcmd_add_entity(nodes, c, "destination", true);
        let _ = jcmd_add_vec3(nodes, c, "location", true);
        let t = jcmd_add_entities(nodes, c, "targets", false);
        let _ = jcmd_add_entity(nodes, t, "destination", true);
        let loc = jcmd_add_vec3(nodes, t, "location", true);
        let _ = jcmd_add_rotation(nodes, loc, "rotation", true);
        let fac = jcmd_add_lit(nodes, loc, "facing", false);
        let _ = jcmd_add_vec3(nodes, fac, "facingLocation", true);
        let fe = jcmd_add_entity(nodes, jcmd_add_lit(nodes, fac, "entity", false), "facingEntity", true);
        let _ = jcmd_add_entity_anchor(nodes, fe, "facingAnchor", true);
        return true;
    }
    if nm == "experience" {
        let c = jcmd_add_lit(nodes, root_idx, nm, false);
        let a = jcmd_add_lit(nodes, c, "add", false);
        let t_a = jcmd_add_players(nodes, a, "target", false);
        let amt_a = jcmd_add_int(nodes, t_a, "amount", true);
        let _ = jcmd_add_lit(nodes, amt_a, "points", true);
        let _ = jcmd_add_lit(nodes, amt_a, "levels", true);
        let s = jcmd_add_lit(nodes, c, "set", false);
        let t_s = jcmd_add_players(nodes, s, "target", false);
        let amt_s = jcmd_add_int_min(nodes, t_s, "amount", 0, true);
        let _ = jcmd_add_lit(nodes, amt_s, "points", true);
        let _ = jcmd_add_lit(nodes, amt_s, "levels", true);
        let q = jcmd_add_lit(nodes, c, "query", false);
        let t_q = jcmd_add_player(nodes, q, "target", false);
        let _ = jcmd_add_lit(nodes, t_q, "points", true);
        let _ = jcmd_add_lit(nodes, t_q, "levels", true);
        return true;
    }
    if nm == "spreadplayers" {
        let c = jcmd_add_lit(nodes, root_idx, nm, false);
        let ctr = jcmd_add_vec2(nodes, c, "center", false);
        let dist = jcmd_add_float_min(nodes, ctr, "spreadDistance", 0.0, false);
        let maxr = jcmd_add_float_min(nodes, dist, "maxRange", 1.0, false);
        let rt = jcmd_add_bool(nodes, maxr, "respectTeams", false);
        let _ = jcmd_add_entities(nodes, rt, "targets", true);
        let und = jcmd_add_lit(nodes, maxr, "under", false);
        let mh = jcmd_add_int(nodes, und, "maxHeight", false);
        jcmd_add_child(nodes, mh, rt);
        return true;
    }
    if nm == "loot" {
        let c = jcmd_add_lit(nodes, root_idx, nm, false);
        let give_l = jcmd_add_lit(nodes, c, "give", false);
        let give_p = jcmd_add_players(nodes, give_l, "players", false);
        let ins_l = jcmd_add_lit(nodes, c, "insert", false);
        let ins_pos = jcmd_add_block_pos(nodes, ins_l, "targetPos", false);
        let spn_l = jcmd_add_lit(nodes, c, "spawn", false);
        let spn_pos = jcmd_add_vec3(nodes, spn_l, "targetPos", false);
        let rep_l = jcmd_add_lit(nodes, c, "replace", false);
        let rep_blk = jcmd_add_lit(nodes, rep_l, "block", false);
        let rep_bpos = jcmd_add_block_pos(nodes, rep_blk, "targetPos", false);
        let rep_bslot = jcmd_add_item_slot(nodes, rep_bpos, "slot", false);
        let rep_bcnt = jcmd_add_int_min(nodes, rep_bslot, "count", 0, false);
        let rep_ent = jcmd_add_lit(nodes, rep_l, "entity", false);
        let rep_ents = jcmd_add_entities(nodes, rep_ent, "entities", false);
        let rep_eslot = jcmd_add_item_slot(nodes, rep_ents, "slot", false);
        let rep_ecnt = jcmd_add_int_min(nodes, rep_eslot, "count", 0, false);

        // Shared source subtrees attached to all target endpoints.
        let src_loot = jcmd_add_lit(nodes, give_p, "loot", false);
        let _ = jpce_add_loot_table(nodes, src_loot, "loot_table", true);
        let src_kill = jcmd_add_lit(nodes, give_p, "kill", false);
        let _ = jcmd_add_entity(nodes, src_kill, "target", true);
        let src_fish = jcmd_add_lit(nodes, give_p, "fish", false);
        let fish_tbl = jpce_add_loot_table(nodes, src_fish, "loot_table", false);
        let fish_pos = jcmd_add_block_pos(nodes, fish_tbl, "pos", true);
        let tool_main = jcmd_add_lit(nodes, fish_pos, "mainhand", true);
        let tool_off = jcmd_add_lit(nodes, fish_pos, "offhand", true);
        let tool_item = jcmd_add_item_stack(nodes, fish_pos, "tool", true);
        let src_mine = jcmd_add_lit(nodes, give_p, "mine", false);
        let mine_pos = jcmd_add_block_pos(nodes, src_mine, "pos", true);
        jcmd_add_child(nodes, mine_pos, tool_main);
        jcmd_add_child(nodes, mine_pos, tool_off);
        jcmd_add_child(nodes, mine_pos, tool_item);

        let endpoints = [ins_pos, spn_pos, rep_bslot, rep_bcnt, rep_eslot, rep_ecnt];
        for ep in endpoints {
            jcmd_add_child(nodes, ep, src_loot);
            jcmd_add_child(nodes, ep, src_kill);
            jcmd_add_child(nodes, ep, src_fish);
            jcmd_add_child(nodes, ep, src_mine);
        }
        return true;
    }
    if nm == "transfer" {
        let c = jcmd_add_lit(nodes, root_idx, nm, false);
        let host = jcmd_add_arg(nodes, c, "hostname", JCMD_PARSER_STRING, 1, "", true);
        let port = jcmd_add_int_bounds(nodes, host, "port", 1, 65535, true);
        let _ = jcmd_add_players(nodes, port, "players", true);
        return true;
    }
    if nm == "debug" {
        let c = jcmd_add_lit(nodes, root_idx, nm, false);
        let _ = jcmd_add_lit(nodes, c, "start", true);
        let _ = jcmd_add_lit(nodes, c, "stop", true);
        let f = jcmd_add_lit(nodes, c, "function", false);
        let _ = jcmd_add_function(nodes, f, "name", true);
        return true;
    }
    if nm == "jfr" {
        let c = jcmd_add_lit(nodes, root_idx, nm, false);
        let _ = jcmd_add_lit(nodes, c, "start", true);
        let _ = jcmd_add_lit(nodes, c, "stop", true);
        return true;
    }
    if nm == "publish" {
        let c = jcmd_add_lit(nodes, root_idx, nm, true);
        let ac = jcmd_add_bool(nodes, c, "allowCommands", true);
        let _ = jcmd_add_int_bounds(nodes, ac, "port", 0, 65535, true);
        return true;
    }
    if nm == "stopwatch" {
        let c = jcmd_add_lit(nodes, root_idx, nm, false);
        let cr = jcmd_add_lit(nodes, c, "create", false);
        let _ = jcmd_add_res_loc(nodes, cr, "id", true);
        let qr = jcmd_add_lit(nodes, c, "query", false);
        let qid = jcmd_add_res_loc(nodes, qr, "id", true);
        let _ = jcmd_add_double(nodes, qid, "scale", true);
        let rm = jcmd_add_lit(nodes, c, "remove", false);
        let _ = jcmd_add_res_loc(nodes, rm, "id", true);
        let rs = jcmd_add_lit(nodes, c, "restart", false);
        let _ = jcmd_add_res_loc(nodes, rs, "id", true);
        return true;
    }
    if nm == "waypoint" {
        let c = jcmd_add_lit(nodes, root_idx, nm, false);
        let _ = jcmd_add_lit(nodes, c, "list", true);
        let m = jcmd_add_lit(nodes, c, "modify", false);
        let wp = jcmd_add_entity(nodes, m, "waypoint", false);
        let col = jcmd_add_lit(nodes, wp, "color", false);
        let _ = jcmd_add_team_color(nodes, col, "color", true);
        let hx = jcmd_add_lit(nodes, col, "hex", false);
        let _ = jcmd_add_hex_color(nodes, hx, "color", true);
        let _ = jcmd_add_lit(nodes, col, "reset", true);
        let st = jcmd_add_lit(nodes, wp, "style", false);
        let _ = jcmd_add_lit(nodes, st, "reset", true);
        let st_set = jcmd_add_lit(nodes, st, "set", false);
        let _ = jcmd_add_res_loc(nodes, st_set, "style", true);
        return true;
    }
    if nm == "fetchprofile" {
        let c = jcmd_add_lit(nodes, root_idx, nm, false);
        let fe = jcmd_add_lit(nodes, c, "entity", false);
        let _ = jcmd_add_entity(nodes, fe, "entity", true);
        let fi = jcmd_add_lit(nodes, c, "id", false);
        let _ = jcmd_add_uuid(nodes, fi, "id", true);
        let fnm = jcmd_add_lit(nodes, c, "name", false);
        let _ = jcmd_add_greedy(nodes, fnm, "name", true);
        return true;
    }
    if nm == "dialog" {
        let c = jcmd_add_lit(nodes, root_idx, nm, false);
        let clr = jcmd_add_lit(nodes, c, "clear", false);
        let _ = jcmd_add_players(nodes, clr, "targets", true);
        let shw = jcmd_add_lit(nodes, c, "show", false);
        let tgt = jcmd_add_players(nodes, shw, "targets", false);
        let _ = jcmd_add_dialog(nodes, tgt, "dialog", true);
        return true;
    }
    if nm == "posteffect" {
        let c = jcmd_add_lit(nodes, root_idx, nm, false);
        let pa = jcmd_add_lit(nodes, c, "add", false);
        let pat = jcmd_add_players(nodes, pa, "targets", false);
        let _ = jcmd_add_res_loc(nodes, pat, "posteffect", true);
        let pc = jcmd_add_lit(nodes, c, "clear", false);
        let _ = jcmd_add_players(nodes, pc, "targets", true);
        let pl = jcmd_add_lit(nodes, c, "list", false);
        let _ = jcmd_add_player(nodes, pl, "target", true);
        let pr = jcmd_add_lit(nodes, c, "remove", false);
        let prt = jcmd_add_players(nodes, pr, "targets", false);
        let _ = jcmd_add_res_loc(nodes, prt, "posteffect", true);
        return true;
    }
    if nm == "swing" {
        let c = jcmd_add_lit(nodes, root_idx, nm, true);
        let tgt = jcmd_add_entities(nodes, c, "targets", true);
        let mh = jcmd_add_lit(nodes, tgt, "mainhand", true);
        let oh = jcmd_add_lit(nodes, tgt, "offhand", true);
        let anim = jcmd_add_swing_animation(nodes, mh, "animation", true);
        jcmd_add_child(nodes, oh, anim);
        let _ = jcmd_add_time(nodes, anim, "duration", 1, true);
        return true;
    }
    if nm == "compute" {
        let c = jcmd_add_lit(nodes, root_idx, nm, false);
        let blk = jcmd_add_lit(nodes, c, "block", false);
        let bpos = jcmd_add_block_pos(nodes, blk, "computePos", false);
        let def = jcmd_add_lit(nodes, c, "default", false);
        let ent = jcmd_add_lit(nodes, c, "entity", false);
        let etgt = jcmd_add_entity(nodes, ent, "computeTarget", false);
        let fl_lit = jcmd_add_lit(nodes, bpos, "float", false);
        let fp = jcmd_add_context_float_provider(nodes, fl_lit, "provider", true);
        let _ = jcmd_add_float(nodes, fp, "scale", true);
        let in_lit = jcmd_add_lit(nodes, bpos, "integer", false);
        let _ = jcmd_add_context_int_provider(nodes, in_lit, "provider", true);
        jcmd_add_child(nodes, def, fl_lit);
        jcmd_add_child(nodes, def, in_lit);
        jcmd_add_child(nodes, etgt, fl_lit);
        jcmd_add_child(nodes, etgt, in_lit);
        return true;
    }
    if nm == "test" {
        let c = jcmd_add_lit(nodes, root_idx, nm, false);
        let ca = jcmd_add_lit(nodes, c, "clearall", true);
        let _ = jcmd_add_int(nodes, ca, "radius", true);
        let _ = jcmd_add_lit(nodes, c, "clearthat", true);
        let _ = jcmd_add_lit(nodes, c, "clearthese", true);
        let cr = jcmd_add_lit(nodes, c, "create", false);
        let cid = jcmd_add_res_loc(nodes, cr, "id", true);
        let cw = jcmd_add_int(nodes, cid, "width", true);
        let ch = jcmd_add_int(nodes, cw, "height", false);
        let _ = jcmd_add_int(nodes, ch, "depth", true);
        let loc = jcmd_add_lit(nodes, c, "locate", false);
        let _ = jcmd_add_resource_selector(nodes, loc, "tests", "minecraft:test_instance", true);
        let ps = jcmd_add_lit(nodes, c, "pos", true);
        let _ = jcmd_add_word(nodes, ps, "var", true);
        let _ = jcmd_add_lit(nodes, c, "resetclosest", true);
        let _ = jcmd_add_lit(nodes, c, "resetthat", true);
        let _ = jcmd_add_lit(nodes, c, "resetthese", true);
        let rn = jcmd_add_lit(nodes, c, "run", false);
        let rnt = jcmd_add_resource_selector(nodes, rn, "tests", "minecraft:test_instance", true);
        let rnn = jcmd_add_int_min(nodes, rnt, "numberOfTimes", 0, true);
        let rnu = jcmd_add_bool(nodes, rnn, "untilFailed", true);
        let rnr = jcmd_add_int(nodes, rnu, "rotationSteps", true);
        let _ = jcmd_add_int(nodes, rnr, "testsPerRow", true);
        let rc = jcmd_add_lit(nodes, c, "runclosest", true);
        let rth = jcmd_add_lit(nodes, c, "runthat", true);
        let rts = jcmd_add_lit(nodes, c, "runthese", true);
        let rsn = jcmd_add_int_min(nodes, rc, "numberOfTimes", 0, true);
        let _ = jcmd_add_bool(nodes, rsn, "untilFailed", true);
        jcmd_add_child(nodes, rth, rsn);
        jcmd_add_child(nodes, rts, rsn);
        let rf = jcmd_add_lit(nodes, c, "runfailed", true);
        jcmd_add_child(nodes, rf, rnn);
        let rfo = jcmd_add_bool(nodes, rf, "onlyRequiredTests", true);
        jcmd_add_child(nodes, rfo, rnn);
        let rm = jcmd_add_lit(nodes, c, "runmultiple", false);
        let rmt = jcmd_add_resource_selector(nodes, rm, "tests", "minecraft:test_instance", true);
        let _ = jcmd_add_int(nodes, rmt, "amount", true);
        let _ = jcmd_add_lit(nodes, c, "stop", true);
        let vf = jcmd_add_lit(nodes, c, "verify", false);
        let _ = jcmd_add_resource_selector(nodes, vf, "tests", "minecraft:test_instance", true);
        return true;
    }
    return false;
}
