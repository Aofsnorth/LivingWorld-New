// Java Edition 26.3 (Protocol 777) Brigadier Commands packet tree and serializer.
//
// Invariants:
// - Builds an acyclic command node graph rooted at index 0 (`root_idx`) using only Java 26.3
//   (Protocol 777) `JCMD_PARSER_*` argument parser IDs.
// - Node child indices always reference valid entries in `nodes` (`0 <= idx < nodes.len`), and
//   command visibility is filtered by caller op level via `command::registry`.
namespace java_packets;

import binary;
import protocol.codec;
import protocol.java_packets.constants;
import protocol.java_packets.commands_builders;
import protocol.java_packets.commands_ext;
import command.state.registry;
import command.state.gamerule;

fn jcmd_attach_spec_tree(nodes: JavaCmdNode[>..]&, root_idx: i32, sp: command::CommandSpec) {
    let nm = sp.name;
    if nm == "list" || nm == "lwversion" || nm == "ops" || nm == "seed" || nm == "stop" ||
       nm == "save-on" || nm == "save-off" || nm == "reload" || nm == "version" || nm == "unpublish" {
        let _ = jcmd_add_lit(nodes, root_idx, nm, true);
        return;
    }
    if nm == "help" {
        let c = jcmd_add_lit(nodes, root_idx, nm, true);
        let _ = jcmd_add_word(nodes, c, "command", true);
        return;
    }
    if nm == "msg" {
        let c = jcmd_add_lit(nodes, root_idx, nm, false);
        let p = jcmd_add_players(nodes, c, "targets", false);
        let _ = jcmd_add_message(nodes, p, "message", true);
        return;
    }
    if nm == "me" {
        let c = jcmd_add_lit(nodes, root_idx, nm, false);
        let _ = jcmd_add_message(nodes, c, "action", true);
        return;
    }
    if nm == "say" {
        let c = jcmd_add_lit(nodes, root_idx, nm, false);
        let _ = jcmd_add_message(nodes, c, "message", true);
        return;
    }
    if nm == "gamemode" {
        let c = jcmd_add_lit(nodes, root_idx, nm, false);
        let m = jcmd_add_gamemode(nodes, c, "gamemode", true);
        let _ = jcmd_add_players(nodes, m, "target", true);
        return;
    }
    if nm == "tp" {
        let c = jcmd_add_lit(nodes, root_idx, nm, false);
        let _ = jcmd_add_vec3(nodes, c, "location", true);
        let t = jcmd_add_entities(nodes, c, "targets", true);
        let _ = jcmd_add_entity(nodes, t, "destination", true);
        let _ = jcmd_add_vec3(nodes, t, "location", true);
        return;
    }
    if nm == "give" {
        let c = jcmd_add_lit(nodes, root_idx, nm, false);
        let t = jcmd_add_players(nodes, c, "targets", false);
        let it = jcmd_add_item_stack(nodes, t, "item", true);
        let _ = jcmd_add_int(nodes, it, "count", true);
        return;
    }
    if nm == "clear" {
        let c = jcmd_add_lit(nodes, root_idx, nm, true);
        let t = jcmd_add_players(nodes, c, "targets", true);
        let it = jcmd_add_item_pred(nodes, t, "item", true);
        let _ = jcmd_add_int(nodes, it, "maxCount", true);
        return;
    }
    if nm == "enchant" {
        let c = jcmd_add_lit(nodes, root_idx, nm, false);
        let t = jcmd_add_entities(nodes, c, "targets", false);
        let e = jcmd_add_resource(nodes, t, "enchantment", "minecraft:enchantment", true);
        let _ = jcmd_add_int(nodes, e, "level", true);
        return;
    }
    if nm == "time" {
        let c = jcmd_add_lit(nodes, root_idx, nm, false);
        let q = jcmd_add_lit(nodes, c, "query", true);
        let _ = jcmd_add_lit(nodes, q, "daytime", true);
        let _ = jcmd_add_lit(nodes, q, "gametime", true);
        let _ = jcmd_add_lit(nodes, q, "day", true);
        let s = jcmd_add_lit(nodes, c, "set", false);
        let _ = jcmd_add_lit(nodes, s, "day", true);
        let _ = jcmd_add_lit(nodes, s, "noon", true);
        let _ = jcmd_add_lit(nodes, s, "night", true);
        let _ = jcmd_add_lit(nodes, s, "midnight", true);
        let _ = jcmd_add_time(nodes, s, "time", 0, true);
        let a = jcmd_add_lit(nodes, c, "add", false);
        let _ = jcmd_add_time(nodes, a, "time", 0, true);
        return;
    }
    if nm == "weather" {
        let c = jcmd_add_lit(nodes, root_idx, nm, false);
        let w0 = jcmd_add_lit(nodes, c, "clear", true);
        let w1 = jcmd_add_lit(nodes, c, "rain", true);
        let w2 = jcmd_add_lit(nodes, c, "thunder", true);
        let d = jcmd_add_time(nodes, w0, "duration", 0, true);
        jcmd_add_child(nodes, w1, d);
        jcmd_add_child(nodes, w2, d);
        return;
    }
    if nm == "summon" {
        let c = jcmd_add_lit(nodes, root_idx, nm, false);
        let e = jcmd_add_resource(nodes, c, "entity", "minecraft:entity_type", true);
        jcmd_set_suggestions(nodes, e, "minecraft:summonable_entities");
        let _ = jcmd_add_vec3(nodes, e, "pos", true);
        return;
    }
    if nm == "setblock" {
        let c = jcmd_add_lit(nodes, root_idx, nm, false);
        let pos = jcmd_add_block_pos(nodes, c, "pos", false);
        let b = jcmd_add_block_state(nodes, pos, "block", true);
        let _ = jcmd_add_lit(nodes, b, "replace", true);
        let _ = jcmd_add_lit(nodes, b, "keep", true);
        let _ = jcmd_add_lit(nodes, b, "destroy", true);
        return;
    }
    if nm == "fill" {
        let c = jcmd_add_lit(nodes, root_idx, nm, false);
        let from = jcmd_add_block_pos(nodes, c, "from", false);
        let to = jcmd_add_block_pos(nodes, from, "to", false);
        let b = jcmd_add_block_state(nodes, to, "block", true);
        let _ = jcmd_add_lit(nodes, b, "replace", true);
        let _ = jcmd_add_lit(nodes, b, "keep", true);
        let _ = jcmd_add_lit(nodes, b, "destroy", true);
        let _ = jcmd_add_lit(nodes, b, "hollow", true);
        let _ = jcmd_add_lit(nodes, b, "outline", true);
        return;
    }
    if nm == "clone" {
        let c = jcmd_add_lit(nodes, root_idx, nm, false);
        let b1 = jcmd_add_block_pos(nodes, c, "begin", false);
        let b2 = jcmd_add_block_pos(nodes, b1, "end", false);
        let dst = jcmd_add_block_pos(nodes, b2, "destination", true);
        let m0 = jcmd_add_lit(nodes, dst, "replace", true);
        let m1 = jcmd_add_lit(nodes, dst, "masked", true);
        let m2 = jcmd_add_lit(nodes, dst, "filtered", true);
        let cm0 = jcmd_add_lit(nodes, m0, "normal", true);
        let cm1 = jcmd_add_lit(nodes, m0, "force", true);
        let cm2 = jcmd_add_lit(nodes, m0, "move", true);
        jcmd_add_child(nodes, m1, cm0);
        jcmd_add_child(nodes, m1, cm1);
        jcmd_add_child(nodes, m1, cm2);
        jcmd_add_child(nodes, m2, cm0);
        jcmd_add_child(nodes, m2, cm1);
        jcmd_add_child(nodes, m2, cm2);
        return;
    }
    if nm == "xp" {
        let c = jcmd_add_lit(nodes, root_idx, nm, false);
        let a = jcmd_add_lit(nodes, c, "add", false);
        let s = jcmd_add_lit(nodes, c, "set", false);
        let q = jcmd_add_lit(nodes, c, "query", false);
        let t_as = jcmd_add_players(nodes, a, "targets", false);
        jcmd_add_child(nodes, s, t_as);
        let amt = jcmd_add_int(nodes, t_as, "amount", true);
        let _ = jcmd_add_lit(nodes, amt, "points", true);
        let _ = jcmd_add_lit(nodes, amt, "levels", true);
        let t_q = jcmd_add_player(nodes, q, "targets", true);
        let _ = jcmd_add_lit(nodes, t_q, "points", true);
        let _ = jcmd_add_lit(nodes, t_q, "levels", true);
        return;
    }
    if nm == "effect" {
        let c = jcmd_add_lit(nodes, root_idx, nm, false);
        let g = jcmd_add_lit(nodes, c, "give", false);
        let tg = jcmd_add_entities(nodes, g, "targets", false);
        let eg = jcmd_add_resource(nodes, tg, "effect", "minecraft:mob_effect", true);
        let sec = jcmd_add_int(nodes, eg, "seconds", true);
        let amp = jcmd_add_int(nodes, sec, "amplifier", true);
        let _ = jcmd_add_bool(nodes, amp, "hideParticles", true);
        let cl = jcmd_add_lit(nodes, c, "clear", true);
        let tc = jcmd_add_entities(nodes, cl, "targets", true);
        let _ = jcmd_add_resource(nodes, tc, "effect", "minecraft:mob_effect", true);
        return;
    }
    if nm == "title" {
        let c = jcmd_add_lit(nodes, root_idx, nm, false);
        let t = jcmd_add_players(nodes, c, "targets", false);
        let _ = jcmd_add_lit(nodes, t, "clear", true);
        let _ = jcmd_add_lit(nodes, t, "reset", true);
        let s0 = jcmd_add_lit(nodes, t, "title", false);
        let s1 = jcmd_add_lit(nodes, t, "subtitle", false);
        let s2 = jcmd_add_lit(nodes, t, "actionbar", false);
        let txt = jcmd_add_component(nodes, s0, "title", true);
        jcmd_add_child(nodes, s1, txt);
        jcmd_add_child(nodes, s2, txt);
        let tm = jcmd_add_lit(nodes, t, "times", false);
        let fi = jcmd_add_int(nodes, tm, "fadeIn", false);
        let st = jcmd_add_int(nodes, fi, "stay", false);
        let _ = jcmd_add_int(nodes, st, "fadeOut", true);
        return;
    }
    if nm == "playsound" {
        let c = jcmd_add_lit(nodes, root_idx, nm, false);
        let snd = jcmd_add_res_loc(nodes, c, "sound", false);
        jcmd_set_suggestions(nodes, snd, "minecraft:available_sounds");
        let s0 = jcmd_add_lit(nodes, snd, "master", false);
        let s1 = jcmd_add_lit(nodes, snd, "music", false);
        let s2 = jcmd_add_lit(nodes, snd, "record", false);
        let s3 = jcmd_add_lit(nodes, snd, "weather", false);
        let s4 = jcmd_add_lit(nodes, snd, "block", false);
        let s5 = jcmd_add_lit(nodes, snd, "hostile", false);
        let s6 = jcmd_add_lit(nodes, snd, "neutral", false);
        let s7 = jcmd_add_lit(nodes, snd, "player", false);
        let s8 = jcmd_add_lit(nodes, snd, "ambient", false);
        let s9 = jcmd_add_lit(nodes, snd, "voice", false);
        let t = jcmd_add_players(nodes, s0, "targets", true);
        jcmd_add_child(nodes, s1, t);
        jcmd_add_child(nodes, s2, t);
        jcmd_add_child(nodes, s3, t);
        jcmd_add_child(nodes, s4, t);
        jcmd_add_child(nodes, s5, t);
        jcmd_add_child(nodes, s6, t);
        jcmd_add_child(nodes, s7, t);
        jcmd_add_child(nodes, s8, t);
        jcmd_add_child(nodes, s9, t);
        let pos = jcmd_add_vec3(nodes, t, "pos", true);
        let vol = jcmd_add_float(nodes, pos, "volume", true);
        let pit = jcmd_add_float(nodes, vol, "pitch", true);
        let _ = jcmd_add_float(nodes, pit, "minVolume", true);
        return;
    }
    if nm == "particle" {
        let c = jcmd_add_lit(nodes, root_idx, nm, false);
        let pt = jcmd_add_particle(nodes, c, "name", true);
        let pos = jcmd_add_vec3(nodes, pt, "pos", true);
        let dlt = jcmd_add_vec3(nodes, pos, "delta", false);
        let spd = jcmd_add_float(nodes, dlt, "speed", false);
        let cnt = jcmd_add_int(nodes, spd, "count", true);
        let m0 = jcmd_add_lit(nodes, cnt, "force", true);
        let m1 = jcmd_add_lit(nodes, cnt, "normal", true);
        let v = jcmd_add_players(nodes, m0, "viewers", true);
        jcmd_add_child(nodes, m1, v);
        return;
    }
    if nm == "locate" {
        let c = jcmd_add_lit(nodes, root_idx, nm, false);
        let st = jcmd_add_lit(nodes, c, "structure", false);
        let _ = jcmd_add_res_or_tag_key(nodes, st, "structure", "minecraft:worldgen/structure", true);
        let bm = jcmd_add_lit(nodes, c, "biome", false);
        let _ = jcmd_add_res_or_tag_key(nodes, bm, "biome", "minecraft:worldgen/biome", true);
        let po = jcmd_add_lit(nodes, c, "poi", false);
        let _ = jcmd_add_res_or_tag_key(nodes, po, "poi", "minecraft:point_of_interest_type", true);
        return;
    }
    if nm == "fillbiome" {
        let c = jcmd_add_lit(nodes, root_idx, nm, false);
        let from = jcmd_add_block_pos(nodes, c, "from", false);
        let to = jcmd_add_block_pos(nodes, from, "to", false);
        let bm = jcmd_add_resource(nodes, to, "biome", "minecraft:worldgen/biome", true);
        let rep = jcmd_add_lit(nodes, bm, "replace", false);
        let _ = jcmd_add_res_or_tag_key(nodes, rep, "filter", "minecraft:worldgen/biome", true);
        return;
    }
    if nm == "place" {
        let c = jcmd_add_lit(nodes, root_idx, nm, false);
        let ft = jcmd_add_lit(nodes, c, "feature", false);
        let ft_id = jcmd_add_resource_key(nodes, ft, "feature", "minecraft:worldgen/configured_feature", true);
        let _ = jcmd_add_block_pos(nodes, ft_id, "pos", true);
        let jg = jcmd_add_lit(nodes, c, "jigsaw", false);
        let jg_pool = jcmd_add_resource_key(nodes, jg, "pool", "minecraft:worldgen/template_pool", false);
        let jg_tgt = jcmd_add_res_loc(nodes, jg_pool, "target", false);
        let jg_dep = jcmd_add_int(nodes, jg_tgt, "max_depth", true);
        let _ = jcmd_add_block_pos(nodes, jg_dep, "position", true);
        let st = jcmd_add_lit(nodes, c, "structure", false);
        let st_id = jcmd_add_resource_key(nodes, st, "structure", "minecraft:worldgen/structure", true);
        let _ = jcmd_add_block_pos(nodes, st_id, "pos", true);
        let tp = jcmd_add_lit(nodes, c, "template", false);
        let tp_id = jcmd_add_res_loc(nodes, tp, "template", true);
        let _ = jcmd_add_block_pos(nodes, tp_id, "pos", true);
        return;
    }
    if nm == "ban-ip" {
        let c = jcmd_add_lit(nodes, root_idx, nm, false);
        let t = jcmd_add_word(nodes, c, "target", true);
        let _ = jcmd_add_message(nodes, t, "reason", true);
        return;
    }
    if nm == "pardon-ip" {
        let c = jcmd_add_lit(nodes, root_idx, nm, false);
        let _ = jcmd_add_word(nodes, c, "target", true);
        return;
    }
    if nm == "banlist" {
        let c = jcmd_add_lit(nodes, root_idx, nm, true);
        let _ = jcmd_add_lit(nodes, c, "ips", true);
        let _ = jcmd_add_lit(nodes, c, "players", true);
        return;
    }
    if nm == "save-all" {
        let c = jcmd_add_lit(nodes, root_idx, nm, true);
        let _ = jcmd_add_lit(nodes, c, "flush", true);
        return;
    }
    if nm == "perf" {
        let c = jcmd_add_lit(nodes, root_idx, nm, false);
        let _ = jcmd_add_lit(nodes, c, "start", true);
        let _ = jcmd_add_lit(nodes, c, "stop", true);
        return;
    }
    if nm == "spawnpoint" {
        let c = jcmd_add_lit(nodes, root_idx, nm, true);
        let t = jcmd_add_players(nodes, c, "targets", true);
        let pos = jcmd_add_block_pos(nodes, t, "pos", true);
        let _ = jcmd_add_float(nodes, pos, "angle", true);
        return;
    }
    if nm == "setworldspawn" {
        let c = jcmd_add_lit(nodes, root_idx, nm, true);
        let pos = jcmd_add_block_pos(nodes, c, "pos", true);
        let _ = jcmd_add_float(nodes, pos, "angle", true);
        return;
    }
    if nm == "op" {
        let c = jcmd_add_lit(nodes, root_idx, nm, false);
        let p = jcmd_add_profile(nodes, c, "targets", true);
        let _ = jcmd_add_int(nodes, p, "level", true);
        return;
    }
    if nm == "deop" || nm == "pardon" {
        let c = jcmd_add_lit(nodes, root_idx, nm, false);
        let _ = jcmd_add_profile(nodes, c, "targets", true);
        return;
    }
    if nm == "whitelist" {
        let c = jcmd_add_lit(nodes, root_idx, nm, false);
        let _ = jcmd_add_lit(nodes, c, "on", true);
        let _ = jcmd_add_lit(nodes, c, "off", true);
        let _ = jcmd_add_lit(nodes, c, "list", true);
        let a = jcmd_add_lit(nodes, c, "add", false);
        let r = jcmd_add_lit(nodes, c, "remove", false);
        let p = jcmd_add_profile(nodes, a, "targets", true);
        jcmd_add_child(nodes, r, p);
        return;
    }
    if nm == "kick" {
        let c = jcmd_add_lit(nodes, root_idx, nm, false);
        let t = jcmd_add_players(nodes, c, "targets", true);
        let _ = jcmd_add_message(nodes, t, "reason", true);
        return;
    }
    if nm == "ban" {
        let c = jcmd_add_lit(nodes, root_idx, nm, false);
        let p = jcmd_add_profile(nodes, c, "targets", true);
        let _ = jcmd_add_message(nodes, p, "reason", true);
        return;
    }
    if nm == "perm" {
        let c = jcmd_add_lit(nodes, root_idx, nm, false);
        let s0 = jcmd_add_lit(nodes, c, "check", false);
        let s1 = jcmd_add_lit(nodes, c, "group", false);
        let s2 = jcmd_add_lit(nodes, c, "set", false);
        let s3 = jcmd_add_lit(nodes, c, "grant", false);
        let s4 = jcmd_add_lit(nodes, c, "revoke", false);
        let s5 = jcmd_add_lit(nodes, c, "unset", false);
        let s6 = jcmd_add_lit(nodes, c, "oplevel", false);
        let p = jcmd_add_player(nodes, s0, "player", false);
        jcmd_add_child(nodes, s1, p);
        jcmd_add_child(nodes, s2, p);
        jcmd_add_child(nodes, s3, p);
        jcmd_add_child(nodes, s4, p);
        jcmd_add_child(nodes, s5, p);
        jcmd_add_child(nodes, s6, p);
        let _ = jcmd_add_greedy(nodes, p, "value", true);
        return;
    }
    if nm == "gamerule" {
        let c = jcmd_add_lit(nodes, root_idx, nm, true);
        for gi in command::GAMERULE_COUNT {
            let r = jcmd_add_lit(nodes, c, command::gamerule_name_at(gi), true);
            if command::gamerule_is_int(gi) {
                let _ = jcmd_add_int(nodes, r, "value", true);
            } else {
                let _ = jcmd_add_bool(nodes, r, "value", true);
            }
        }
        return;
    }
    if nm == "kill" {
        let c = jcmd_add_lit(nodes, root_idx, nm, true);
        let _ = jcmd_add_entities(nodes, c, "targets", true);
        return;
    }
    if nm == "difficulty" {
        let c = jcmd_add_lit(nodes, root_idx, nm, true);
        let _ = jcmd_add_lit(nodes, c, "peaceful", true);
        let _ = jcmd_add_lit(nodes, c, "easy", true);
        let _ = jcmd_add_lit(nodes, c, "normal", true);
        let _ = jcmd_add_lit(nodes, c, "hard", true);
        return;
    }
    if nm == "advancement" {
        let c = jcmd_add_lit(nodes, root_idx, nm, false);
        let g = jcmd_add_lit(nodes, c, "grant", false);
        let r = jcmd_add_lit(nodes, c, "revoke", false);
        let t = jcmd_add_players(nodes, g, "targets", false);
        jcmd_add_child(nodes, r, t);
        let _ = jcmd_add_lit(nodes, t, "everything", true);
        let m0 = jcmd_add_lit(nodes, t, "only", false);
        let m1 = jcmd_add_lit(nodes, t, "from", false);
        let m2 = jcmd_add_lit(nodes, t, "through", false);
        let m3 = jcmd_add_lit(nodes, t, "until", false);
        let a = jcmd_add_res_loc(nodes, m0, "advancement", true);
        jcmd_add_child(nodes, m1, a);
        jcmd_add_child(nodes, m2, a);
        jcmd_add_child(nodes, m3, a);
        return;
    }
    if nm == "recipe" {
        let c = jcmd_add_lit(nodes, root_idx, nm, false);
        let g = jcmd_add_lit(nodes, c, "give", false);
        let tk = jcmd_add_lit(nodes, c, "take", false);
        let t = jcmd_add_players(nodes, g, "targets", false);
        jcmd_add_child(nodes, tk, t);
        let _ = jcmd_add_lit(nodes, t, "*", true);
        let _ = jcmd_add_res_loc(nodes, t, "recipe", true);
        return;
    }
    if nm == "tick" {
        let c = jcmd_add_lit(nodes, root_idx, nm, false);
        let _ = jcmd_add_lit(nodes, c, "query", true);
        let _ = jcmd_add_lit(nodes, c, "freeze", true);
        let _ = jcmd_add_lit(nodes, c, "unfreeze", true);
        let s0 = jcmd_add_lit(nodes, c, "step", true);
        let _ = jcmd_add_word(nodes, s0, "time", true);
        let s1 = jcmd_add_lit(nodes, c, "rate", false);
        let _ = jcmd_add_float(nodes, s1, "rate", true);
        let s2 = jcmd_add_lit(nodes, c, "sprint", true);
        let _ = jcmd_add_word(nodes, s2, "time", true);
        return;
    }
    if jcmd_attach_ext_tree(nodes, root_idx, nm) {
        return;
    }
    let c = jcmd_add_lit(nodes, root_idx, nm, sp.optional_args);
    let _ = jcmd_add_greedy(nodes, c, "args", true);
}

fn encode_commands_for_level(out: u8[>..]&, op_level: u8) {
    var nodes: JavaCmdNode[>..] = [];
    // Node 0: root
    nodes.push(JavaCmdNode { flags: 0x00, name: "", parser_id: -1, prop_i32: 0, prop_str: "" });
    let total = command::total_spec_count();
    for i in total {
        let sp = command::spec_at(i);
        if command::spec_allowed_for_op_level(sp, op_level) {
            jcmd_attach_spec_tree(nodes, 0, sp);
        }
    }
    var body: u8[>..] = [];
    codec::write_i32(body, nodes.len as i32);
    for &n in nodes {
        let ntype = n.flags & 0x03;
        let has_sugg = ntype == 2 && n.suggestions_type.len > 0;
        var flags: u8 = n.flags;
        if has_sugg {
            flags = flags | JCMD_FLAG_SUGGESTIONS;
        } else if (flags & JCMD_FLAG_SUGGESTIONS) != 0 {
            flags = flags ^ JCMD_FLAG_SUGGESTIONS;
        }
        body.push(flags);
        codec::write_i32(body, n.children.len as i32);
        for ci in n.children.len {
            codec::write_i32(body, n.children[ci]);
        }
        if (flags & JCMD_FLAG_REDIRECT) != 0 {
            codec::write_i32(body, n.redirect_node);
        }
        if ntype == 1 {
            codec::write_string(body, n.name);
        } else if ntype == 2 {
            codec::write_string(body, n.name);
            codec::write_i32(body, n.parser_id);
            if n.parser_id == JCMD_PARSER_FLOAT {
                body.push(n.bounds_flags);
                if (n.bounds_flags & JCMD_BOUND_MIN) != 0 { binary::write_f32be(body, n.min_f32); }
                if (n.bounds_flags & JCMD_BOUND_MAX) != 0 { binary::write_f32be(body, n.max_f32); }
            } else if n.parser_id == JCMD_PARSER_INT {
                body.push(n.bounds_flags);
                if (n.bounds_flags & JCMD_BOUND_MIN) != 0 { binary::write_i32be(body, n.min_i32); }
                if (n.bounds_flags & JCMD_BOUND_MAX) != 0 { binary::write_i32be(body, n.max_i32); }
            } else if n.parser_id == JCMD_PARSER_DOUBLE {
                body.push(n.bounds_flags);
                if (n.bounds_flags & JCMD_BOUND_MIN) != 0 { binary::write_f64be(body, n.min_f64); }
                if (n.bounds_flags & JCMD_BOUND_MAX) != 0 { binary::write_f64be(body, n.max_f64); }
            } else if n.parser_id == JCMD_PARSER_TIME {
                binary::write_i32be(body, n.min_i32);
            } else if n.parser_id == JCMD_PARSER_STRING {
                codec::write_i32(body, n.prop_i32); // 0 = SINGLE_WORD, 1 = QUOTABLE, 2 = GREEDY_PHRASE
            } else if n.parser_id == JCMD_PARSER_ENTITY || n.parser_id == JCMD_PARSER_SCORE_HOLDER {
                body.push(n.prop_i32 as u8); // entity: 0x01=single,0x02=playersOnly; score_holder: 0x01=multi
            } else if n.parser_id == JCMD_PARSER_RESOURCE
                || n.parser_id == JCMD_PARSER_RESOURCE_KEY
                || n.parser_id == JCMD_PARSER_RESOURCE_OR_TAG
                || n.parser_id == JCMD_PARSER_RESOURCE_OR_TAG_KEY
                || n.parser_id == JCMD_PARSER_RESOURCE_SELECTOR {
                codec::write_string(body, n.prop_str);
            }
            if has_sugg {
                codec::write_string(body, n.suggestions_type);
            }
        }
    }
    codec::write_i32(body, 0); // root index = 0
    codec::frame_java_packet(out, CB_PLAY_COMMANDS, body);
}
