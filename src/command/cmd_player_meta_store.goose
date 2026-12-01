// Player status & progression commands (/effect, /kill, /advancement, /recipe).
namespace command;

import std;
import core.version;
import gameplay.permission;
import world.world;
import entity.player;
import command.parser;
import command.selector;
import command.advancement;
import command.recipe_book;

// =============================================================================
// Hard-DAG Domain State & Event Queues (ICR-XT4-01: zero src/protocol/* imports)
// =============================================================================

struct AttrEntry {
    entity: u8[..32] = "",
    attr:   u8[..64] = "",
    base:   f64      = 0.0,
}

struct TagEntry {
    entity: u8[..32] = "",
    tag:    u8[..32] = "",
}

struct TitleEvent {
    target:   u8[..32]  = "",
    kind:     u8[..16]  = "", // clear, reset, title, subtitle, actionbar, times
    text:     u8[..128] = "",
    fade_in:  i32       = 10,
    stay:     i32       = 70,
    fade_out: i32       = 20,
}

struct ScoreObjective {
    name:         u8[..32] = "",
    criteria:     u8[..32] = "dummy",
    display_name: u8[..64] = "",
}

struct ScoreValue {
    holder:    u8[..32] = "",
    objective: u8[..32] = "",
    value:     i32      = 0,
}

struct TeamRecord {
    name:          u8[..32] = "",
    color:         u8[..24] = "reset",
    friendly_fire: bool     = true,
    prefix:        u8[..32] = "",
    suffix:        u8[..32] = "",
}

struct TeamMember {
    member: u8[..32] = "",
    team:   u8[..32] = "",
}

struct BossbarRecord {
    id:      u8[..64]  = "",
    name:    u8[..128] = "",
    color:   u8[..16]  = "white",
    style:   u8[..24]  = "progress",
    value:   i32       = 0,
    max_val: i32       = 100,
    visible: bool      = true,
}

struct SoundCmdEvent {
    target: u8[..32] = "",
    sound:  u8[..64] = "",
    source: u8[..24] = "master",
    stop:   bool     = false,
    x:      f64      = 0.0,
    y:      f64      = 0.0,
    z:      f64      = 0.0,
    volume: f32      = 1.0,
    pitch:  f32      = 1.0,
}

struct ParticleCmdEvent {
    name:  u8[..64] = "",
    x:     f64      = 0.0,
    y:     f64      = 0.0,
    z:     f64      = 0.0,
    dx:    f64      = 0.0,
    dy:    f64      = 0.0,
    dz:    f64      = 0.0,
    speed: f64      = 0.0,
    count: i32      = 1,
}

root struct Pl9DomainStore {
    attrs:             AttrEntry[>..]        = [],
    tags:              TagEntry[>..]         = [],
    title_events:      TitleEvent[>..]       = [],
    objectives:        ScoreObjective[>..]   = [],
    scores:            ScoreValue[>..]       = [],
    display_sidebar:   u8[..32]              = "",
    display_list:      u8[..32]              = "",
    display_belowname: u8[..32]              = "",
    teams:             TeamRecord[>..]       = [],
    team_members:      TeamMember[>..]       = [],
    bossbars:          BossbarRecord[>..]    = [],
    sound_events:      SoundCmdEvent[>..]    = [],
    particle_events:   ParticleCmdEvent[>..] = [],
}

var g_pl9_store = Pl9DomainStore {};

fn reset_pl9_stores() {
    g_pl9_store.attrs.clear();
    g_pl9_store.tags.clear();
    g_pl9_store.title_events.clear();
    g_pl9_store.objectives.clear();
    g_pl9_store.scores.clear();
    g_pl9_store.display_sidebar.clear();
    g_pl9_store.display_list.clear();
    g_pl9_store.display_belowname.clear();
    g_pl9_store.teams.clear();
    g_pl9_store.team_members.clear();
    g_pl9_store.bossbars.clear();
    g_pl9_store.sound_events.clear();
    g_pl9_store.particle_events.clear();
}

fn pl9_clear_title_events() {
    g_pl9_store.title_events.clear();
}

fn pl9_clear_sound_events() {
    g_pl9_store.sound_events.clear();
}

fn pl9_clear_particle_events() {
    g_pl9_store.particle_events.clear();
}

fn copy_m16(dst: u8[..16]&, src: const u8[:]) {
    dst.clear();
    let n = if src.len < 16 { src.len } else { 16 };
    for i in n { dst.push(src[i]); }
}

fn copy_m24(dst: u8[..24]&, src: const u8[:]) {
    dst.clear();
    let n = if src.len < 24 { src.len } else { 24 };
    for i in n { dst.push(src[i]); }
}

fn copy_m32(dst: u8[..32]&, src: const u8[:]) {
    dst.clear();
    let n = if src.len < 32 { src.len } else { 32 };
    for i in n { dst.push(src[i]); }
}

fn copy_m64(dst: u8[..64]&, src: const u8[:]) {
    dst.clear();
    let n = if src.len < 64 { src.len } else { 64 };
    for i in n { dst.push(src[i]); }
}

fn copy_m128(dst: u8[..128]&, src: const u8[:]) {
    dst.clear();
    let n = if src.len < 128 { src.len } else { 128 };
    for i in n { dst.push(src[i]); }
}

fn pl9_find_objective(name: const u8[:]) -> i64 {
    for i in g_pl9_store.objectives.len {
        if eq_ci(g_pl9_store.objectives[i].name, name) { return i; }
    }
    return -1;
}

fn pl9_find_score(holder: const u8[:], obj: const u8[:]) -> i64 {
    for i in g_pl9_store.scores.len {
        if eq_ci(g_pl9_store.scores[i].holder, holder) && eq_ci(g_pl9_store.scores[i].objective, obj) {
            return i;
        }
    }
    return -1;
}

fn pl9_find_team(name: const u8[:]) -> i64 {
    for i in g_pl9_store.teams.len {
        if eq_ci(g_pl9_store.teams[i].name, name) { return i; }
    }
    return -1;
}

fn pl9_find_bossbar(id: const u8[:]) -> i64 {
    for i in g_pl9_store.bossbars.len {
        if eq_ci(g_pl9_store.bossbars[i].id, id) { return i; }
    }
    return -1;
}

fn dispatch_player_meta_audio(
    cmd:        const u8[:],
    args:       ArgList&,
    nargs:      i64,
    sender:     const u8[:],
    is_console: bool,
    w:          world::World&,
    pmgr:       player::Manager&,
    perms:      permission::Engine&,
    res:        CommandResult&,
) -> bool {
    // --- /bossbar <list|add|remove|get|set> ... -------------------------------------
    if cmd == "bossbar" {
        if !check_perm_level(sender, is_console, perms, "bossbar", permission::OP_LEVEL_GAMEMASTER, false) { res = deny(res, "bossbar"); return true; }
        if nargs < 1 { return fail_cmd(res, "Usage: /bossbar <list|add|remove|get|set> ..."); }
        let sub = lower_copy32(args.tokens[1]);
        if sub == "list" {
            res.arg_i32 = g_pl9_store.bossbars.len as i32;
            set_out(res, "Listed bossbars");
            return true;
        }
        if sub == "add" && nargs >= 3 {
            if pl9_find_bossbar(args.tokens[2]) >= 0 { return fail_cmd(res, "Bossbar already exists"); }
            var bb = BossbarRecord {};
            copy_m64(bb.id, args.tokens[2]);
            copy_m128(bb.name, args.tokens[3]);
            g_pl9_store.bossbars.push(bb);
            res.arg_i32 = g_pl9_store.bossbars.len as i32;
            set_out(res, "Created custom bossbar");
            return true;
        }
        if sub == "remove" && nargs >= 2 {
            let bi = pl9_find_bossbar(args.tokens[2]);
            if bi < 0 { return fail_cmd(res, "Unknown bossbar"); }
            let last = g_pl9_store.bossbars.len - 1;
            if bi != last { g_pl9_store.bossbars[bi] = g_pl9_store.bossbars[last]; }
            let _ = g_pl9_store.bossbars.pop();
            set_out(res, "Removed custom bossbar");
            return true;
        }
        if sub == "get" && nargs >= 3 {
            let bi = pl9_find_bossbar(args.tokens[2]);
            if bi < 0 { return fail_cmd(res, "Unknown bossbar"); }
            let prop = lower_copy32(args.tokens[3]);
            if prop == "value" { res.arg_i32 = g_pl9_store.bossbars[bi].value; }
            else if prop == "max" { res.arg_i32 = g_pl9_store.bossbars[bi].max_val; }
            else if prop == "visible" { res.arg_i32 = if g_pl9_store.bossbars[bi].visible { 1 } else { 0 }; }
            else { return fail_cmd(res, "Unknown bossbar property"); }
            set_out(res, "Queried custom bossbar");
            return true;
        }
        if sub == "set" && nargs >= 4 {
            let bi = pl9_find_bossbar(args.tokens[2]);
            if bi < 0 { return fail_cmd(res, "Unknown bossbar"); }
            let prop = lower_copy32(args.tokens[3]);
            if prop == "value" {
                let v, ok = parse_strict_i64(args.tokens[4]);
                if !ok || v < 0 { return fail_cmd(res, "Invalid bossbar value"); }
                g_pl9_store.bossbars[bi].value = v as i32;
            } else if prop == "max" {
                let v, ok = parse_strict_i64(args.tokens[4]);
                if !ok || v < 1 { return fail_cmd(res, "Invalid bossbar max"); }
                g_pl9_store.bossbars[bi].max_val = v as i32;
            } else if prop == "visible" {
                let b = lower_copy32(args.tokens[4]);
                if b != "true" && b != "false" { return fail_cmd(res, "Expected true or false"); }
                g_pl9_store.bossbars[bi].visible = b == "true";
            } else if prop == "color" {
                copy_m16(g_pl9_store.bossbars[bi].color, args.tokens[4]);
            } else if prop == "style" {
                copy_m24(g_pl9_store.bossbars[bi].style, args.tokens[4]);
            } else if prop == "name" {
                copy_m128(g_pl9_store.bossbars[bi].name, args.tokens[4]);
            } else {
                return fail_cmd(res, "Unknown bossbar property");
            }
            set_out(res, "Updated custom bossbar");
            return true;
        }
        return fail_cmd(res, "Usage: /bossbar <list|add|remove|get|set> ...");
    }

    // --- /playsound <sound> <source> <targets> [x y z] [vol] [pitch] ----------------
    if cmd == "playsound" {
        if !check_perm_level(sender, is_console, perms, "playsound", permission::OP_LEVEL_GAMEMASTER, false) { res = deny(res, "playsound"); return true; }
        if nargs < 3 { return fail_cmd(res, "Usage: /playsound <sound> <source> <targets> [x y z] [volume] [pitch]"); }
        let targets, ok_sel = resolve_targets(pmgr, sender, args.tokens[3]);
        if !ok_sel || targets.indices.len == 0 { return fail_cmd(res, "No player was found"); }
        var sx, sy, sz = sender_pos(pmgr, sender);
        if nargs >= 6 {
            let nx, ox = parse_coord_f64(args.tokens[4], sx);
            let ny, oy = parse_coord_f64(args.tokens[5], sy);
            let nz, oz = parse_coord_f64(args.tokens[6], sz);
            if !ox || !oy || !oz { return fail_cmd(res, "Invalid coordinates for /playsound"); }
            sx = nx; sy = ny; sz = nz;
        }
        var vol: f32 = 1.0;
        var pit: f32 = 1.0;
        if nargs >= 7 {
            let v, ok = parse_f64(args.tokens[7]);
            if !ok || v < 0.0 { return fail_cmd(res, "Invalid volume"); }
            vol = v as f32;
        }
        if nargs >= 8 {
            let p, ok = parse_f64(args.tokens[8]);
            if !ok || p < 0.0 || p > 2.0 { return fail_cmd(res, "Invalid pitch (0..2)"); }
            pit = p as f32;
        }
        for pidx in targets.indices {
            var ev = SoundCmdEvent {};
            copy_m32(ev.target, pmgr.players[pidx].username);
            copy_m64(ev.sound, args.tokens[1]);
            copy_m24(ev.source, args.tokens[2]);
            ev.stop = false;
            ev.x = sx; ev.y = sy; ev.z = sz;
            ev.volume = vol; ev.pitch = pit;
            g_pl9_store.sound_events.push(ev);
        }
        res.arg_i32 = targets.indices.len as i32;
        set_out(res, "Played sound");
        return true;
    }

    // --- /stopsound <targets> [source] [sound] --------------------------------------
    if cmd == "stopsound" {
        if !check_perm_level(sender, is_console, perms, "stopsound", permission::OP_LEVEL_GAMEMASTER, false) { res = deny(res, "stopsound"); return true; }
        if nargs < 1 { return fail_cmd(res, "Usage: /stopsound <targets> [source] [sound]"); }
        let targets, ok_sel = resolve_targets(pmgr, sender, args.tokens[1]);
        if !ok_sel || targets.indices.len == 0 { return fail_cmd(res, "No player was found"); }
        let src: const u8[:] = if nargs >= 2 { args.tokens[2] } else { "*" };
        let snd: const u8[:] = if nargs >= 3 { args.tokens[3] } else { "" };
        for pidx in targets.indices {
            var ev = SoundCmdEvent {};
            copy_m32(ev.target, pmgr.players[pidx].username);
            copy_m24(ev.source, src);
            copy_m64(ev.sound, snd);
            ev.stop = true;
            g_pl9_store.sound_events.push(ev);
        }
        res.arg_i32 = targets.indices.len as i32;
        set_out(res, "Stopped sound");
        return true;
    }

    // --- /particle <name> [x y z] [dx dy dz] [speed] [count] ------------------------
    if cmd == "particle" {
        if !check_perm_level(sender, is_console, perms, "particle", permission::OP_LEVEL_GAMEMASTER, false) { res = deny(res, "particle"); return true; }
        if nargs < 1 { return fail_cmd(res, "Usage: /particle <name> [x y z] [dx dy dz] [speed] [count]"); }
        var ev = ParticleCmdEvent {};
        copy_m64(ev.name, args.tokens[1]);
        let sx, sy, sz = sender_pos(pmgr, sender);
        ev.x = sx; ev.y = sy; ev.z = sz;
        if nargs >= 4 {
            let nx, ox = parse_coord_f64(args.tokens[2], sx);
            let ny, oy = parse_coord_f64(args.tokens[3], sy);
            let nz, oz = parse_coord_f64(args.tokens[4], sz);
            if !ox || !oy || !oz { return fail_cmd(res, "Invalid coordinates for /particle"); }
            ev.x = nx; ev.y = ny; ev.z = nz;
        }
        if nargs >= 9 {
            let dx, o1 = parse_f64(args.tokens[5]);
            let dy, o2 = parse_f64(args.tokens[6]);
            let dz, o3 = parse_f64(args.tokens[7]);
            let sp, o4 = parse_f64(args.tokens[8]);
            let cnt, o5 = parse_strict_i64(args.tokens[9]);
            if !o1 || !o2 || !o3 || !o4 || !o5 || cnt < 0 { return fail_cmd(res, "Invalid /particle parameters"); }
            ev.dx = dx; ev.dy = dy; ev.dz = dz; ev.speed = sp; ev.count = cnt as i32;
        }
        g_pl9_store.particle_events.push(ev);
        res.arg_i32 = ev.count;
        set_out(res, "Displayed particle");
        return true;
    }

    return false;
}
