// Player status & progression commands (/effect, /kill, /advancement, /recipe).
namespace command;

import std;
import gameplay.permission;
import world.world;
import entity.player;
import entity.sound;
import command.parser.parser;
import command.selector.selector;
import command.state.advancement;
import command.state.recipe_book;

// =============================================================================
// Hard-DAG Domain State & Event Queues (ICR-XT4-01: zero src/protocol/* imports)
// =============================================================================

const PMST_MAX_BOSSBARS:        i64 = 1024;
const PMST_MAX_BOSSBAR_PLAYERS: i64 = 8192;
const PMST_MAX_SOUND_EVENTS:    i64 = 4096;
const PMST_MAX_PARTICLE_EVENTS: i64 = 4096;

fn pmst_is_finite_f64(v: f64) -> bool {
    return (v - v) == 0.0;
}

fn pmst_is_finite_f32(v: f32) -> bool {
    return (v - v) == 0.0;
}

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
    id:           u8[..64]  = "",
    name:         u8[..128] = "",
    color:        u8[..16]  = "white",
    style:        u8[..24]  = "progress",
    value:        i32       = 0,
    max_val:      i32       = 100,
    visible:      bool      = true,
    has_players:  bool      = false,
    player_count: i32       = 0,
}

struct BossbarPlayer {
    bossbar_id: u8[..64] = "",
    player:     u8[..32] = "",
}

struct SoundCmdEvent {
    target:     u8[..32]  = "",
    sound:      u8[..128] = "",
    source:     u8[..24]  = "master",
    source_id:  i32       = 0,
    stop:       bool      = false,
    x:          f64       = 0.0,
    y:          f64       = 0.0,
    z:          f64       = 0.0,
    volume:     f32       = 1.0,
    pitch:      f32       = 1.0,
    min_volume: f32       = 0.0,
    dim:        i32       = 0,
}

struct ParticleCmdEvent {
    name:           u8[..64] = "",
    particle_id:    i32      = -1,
    x:              f64      = 0.0,
    y:              f64      = 0.0,
    z:              f64      = 0.0,
    dx:             f64      = 0.0,
    dy:             f64      = 0.0,
    dz:             f64      = 0.0,
    speed:          f64      = 0.0,
    count:          i32      = 1,
    force:          bool     = false,
    viewers:        u8[..32] = "",
    range_filtered: bool     = false,
    viewer_mask:    u64      = 0,
    dim:            i32      = 0,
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
    score_rev:         u64                   = 0,
    teams:             TeamRecord[>..]       = [],
    team_members:      TeamMember[>..]       = [],
    bossbars:          BossbarRecord[>..]    = [],
    bossbar_players:   BossbarPlayer[>..]    = [],
    boss_rev:          i64                   = 0,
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
    g_pl9_store.score_rev = 0;
    g_pl9_store.teams.clear();
    g_pl9_store.team_members.clear();
    g_pl9_store.bossbars.clear();
    g_pl9_store.bossbar_players.clear();
    g_pl9_store.boss_rev = 0;
    g_pl9_store.sound_events.clear();
    g_pl9_store.particle_events.clear();
}

fn bump_score_rev() {
    g_pl9_store.score_rev++;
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

fn sound_source_category_id(src: const u8[:]) -> i32 {
    return sound::sound_category_id(sound::sound_category_from_name(src));
}

fn normalize_sound_id(dst: u8[..128]&, raw: const u8[:]) {
    dst.clear();
    if raw.len == 0 { return; }
    var has_colon = false;
    for i in raw.len {
        if raw[i] == ':' {
            has_colon = true;
            break;
        }
    }
    if !has_colon {
        let pfx: const u8[:] = "minecraft:";
        for i in pfx.len {
            if dst.len < 128 { dst.push(pfx[i]); }
        }
    }
    for i in raw.len {
        if dst.len < 128 { dst.push(raw[i]); }
    }
}

fn strip_particle_options(raw: const u8[:]) -> const u8[:] {
    for i in raw.len {
        if raw[i] == '{' { return raw[..i]; }
    }
    return raw;
}

// Canonical Java 26.3 (Protocol 777) minecraft:particle_type registry IDs (0..127).
fn particle_type_protocol_id(raw: const u8[:]) -> i32 {
    let stripped = strip_particle_options(raw);
    let base: const u8[:] = if stripped.len >= 10 && eq_ci(stripped[..10], "minecraft:") {
        stripped[10..]
    } else {
        stripped
    };
    var name: u8[..64] = "";
    let n = if base.len < 64 { base.len } else { 64 };
    for i in n {
        let ch = base[i];
        name.push(if ch >= 'A' && ch <= 'Z' { ch + 32 } else { ch });
    }
    if name == "angry_villager" { return 0; }
    if name == "block" { return 1; }
    if name == "block_marker" { return 2; }
    if name == "bubble" { return 3; }
    if name == "sulfur_bubbles" { return 4; }
    if name == "noxious_gas" { return 5; }
    if name == "noxious_gas_cloud" { return 6; }
    if name == "geyser" { return 7; }
    if name == "geyser_base" { return 8; }
    if name == "geyser_poof" { return 9; }
    if name == "geyser_plume" { return 10; }
    if name == "cloud" { return 11; }
    if name == "copper_fire_flame" { return 12; }
    if name == "crit" { return 13; }
    if name == "damage_indicator" { return 14; }
    if name == "dragon_breath" { return 15; }
    if name == "dripping_lava" { return 16; }
    if name == "falling_lava" { return 17; }
    if name == "landing_lava" { return 18; }
    if name == "dripping_water" { return 19; }
    if name == "falling_water" { return 20; }
    if name == "dust" { return 21; }
    if name == "dust_color_transition" { return 22; }
    if name == "effect" { return 23; }
    if name == "elder_guardian" { return 24; }
    if name == "enchanted_hit" { return 25; }
    if name == "enchant" { return 26; }
    if name == "end_rod" { return 27; }
    if name == "entity_effect" { return 28; }
    if name == "explosion_emitter" { return 29; }
    if name == "explosion" { return 30; }
    if name == "gust" { return 31; }
    if name == "small_gust" { return 32; }
    if name == "gust_emitter_large" { return 33; }
    if name == "gust_emitter_small" { return 34; }
    if name == "sonic_boom" { return 35; }
    if name == "falling_dust" { return 36; }
    if name == "firework" { return 37; }
    if name == "fishing" { return 38; }
    if name == "flame" { return 39; }
    if name == "infested" { return 40; }
    if name == "cherry_leaves" { return 41; }
    if name == "pale_oak_leaves" { return 42; }
    if name == "red_poplar_leaves" { return 43; }
    if name == "orange_poplar_leaves" { return 44; }
    if name == "yellow_poplar_leaves" { return 45; }
    if name == "tinted_leaves" { return 46; }
    if name == "sculk_soul" { return 47; }
    if name == "sculk_charge" { return 48; }
    if name == "sculk_charge_pop" { return 49; }
    if name == "soul_fire_flame" { return 50; }
    if name == "soul" { return 51; }
    if name == "flash" { return 52; }
    if name == "happy_villager" || name == "villager_happy" { return 53; }
    if name == "composter" { return 54; }
    if name == "heart" { return 55; }
    if name == "instant_effect" { return 56; }
    if name == "item" { return 57; }
    if name == "vibration" { return 58; }
    if name == "trail" { return 59; }
    if name == "pause_mob_growth" { return 60; }
    if name == "reset_mob_growth" { return 61; }
    if name == "item_slime" { return 62; }
    if name == "item_cobweb" { return 63; }
    if name == "item_snowball" { return 64; }
    if name == "large_smoke" { return 65; }
    if name == "lava" { return 66; }
    if name == "mycelium" { return 67; }
    if name == "note" { return 68; }
    if name == "poof" { return 69; }
    if name == "portal" { return 70; }
    if name == "rain" { return 71; }
    if name == "smoke" { return 72; }
    if name == "white_smoke" { return 73; }
    if name == "sneeze" { return 74; }
    if name == "spit" { return 75; }
    if name == "squid_ink" { return 76; }
    if name == "sweep_attack" { return 77; }
    if name == "totem_of_undying" { return 78; }
    if name == "underwater" { return 79; }
    if name == "splash" { return 80; }
    if name == "witch" { return 81; }
    if name == "bubble_pop" { return 82; }
    if name == "current_down" { return 83; }
    if name == "bubble_column_up" { return 84; }
    if name == "nautilus" { return 85; }
    if name == "dolphin" { return 86; }
    if name == "campfire_cosy_smoke" { return 87; }
    if name == "campfire_signal_smoke" { return 88; }
    if name == "dripping_honey" { return 89; }
    if name == "falling_honey" { return 90; }
    if name == "landing_honey" { return 91; }
    if name == "falling_nectar" { return 92; }
    if name == "falling_spore_blossom" { return 93; }
    if name == "ash" { return 94; }
    if name == "crimson_spore" { return 95; }
    if name == "warped_spore" { return 96; }
    if name == "spore_blossom_air" { return 97; }
    if name == "dripping_obsidian_tear" { return 98; }
    if name == "falling_obsidian_tear" { return 99; }
    if name == "landing_obsidian_tear" { return 100; }
    if name == "reverse_portal" { return 101; }
    if name == "white_ash" { return 102; }
    if name == "small_flame" { return 103; }
    if name == "snowflake" { return 104; }
    if name == "dripping_dripstone_lava" { return 105; }
    if name == "falling_dripstone_lava" { return 106; }
    if name == "dripping_dripstone_water" { return 107; }
    if name == "falling_dripstone_water" { return 108; }
    if name == "glow_squid_ink" { return 109; }
    if name == "glow" { return 110; }
    if name == "wax_on" { return 111; }
    if name == "wax_off" { return 112; }
    if name == "electric_spark" { return 113; }
    if name == "scrape" { return 114; }
    if name == "shriek" { return 115; }
    if name == "egg_crack" { return 116; }
    if name == "dust_plume" { return 117; }
    if name == "trial_spawner_detection" { return 118; }
    if name == "trial_spawner_detection_ominous" { return 119; }
    if name == "vault_connection" { return 120; }
    if name == "dust_pillar" { return 121; }
    if name == "ominous_spawning" { return 122; }
    if name == "raid_omen" { return 123; }
    if name == "trial_omen" { return 124; }
    if name == "block_crumble" { return 125; }
    if name == "firefly" { return 126; }
    if name == "sulfur_cube_goo" { return 127; }
    return -1;
}

fn pl9_find_objective(name: const u8[:]) -> i64 {
    if name.len == 0 || name.len > 32 { return -1; }
    for i in g_pl9_store.objectives.len {
        if eq_ci(g_pl9_store.objectives[i].name, name) { return i; }
    }
    return -1;
}

fn pl9_find_score(holder: const u8[:], obj: const u8[:]) -> i64 {
    if holder.len == 0 || holder.len > 32 || obj.len == 0 || obj.len > 32 { return -1; }
    for i in g_pl9_store.scores.len {
        if eq_ci(g_pl9_store.scores[i].holder, holder) && eq_ci(g_pl9_store.scores[i].objective, obj) {
            return i;
        }
    }
    return -1;
}

fn pl9_find_team(name: const u8[:]) -> i64 {
    if name.len == 0 || name.len > 32 { return -1; }
    for i in g_pl9_store.teams.len {
        if eq_ci(g_pl9_store.teams[i].name, name) { return i; }
    }
    return -1;
}

fn normalize_bossbar_id(dst: u8[..64]&, raw: const u8[:]) {
    dst.clear();
    if raw.len == 0 { return; }
    var has_colon = false;
    for i in raw.len {
        if raw[i] == ':' {
            has_colon = true;
            break;
        }
    }
    if !has_colon {
        let pfx: const u8[:] = "minecraft:";
        for i in pfx.len {
            if dst.len < 64 { dst.push(pfx[i]); }
        }
    }
    for i in raw.len {
        if dst.len < 64 { dst.push(raw[i]); }
    }
}

fn pl9_find_bossbar(id: const u8[:]) -> i64 {
    var canon_q: u8[..64] = "";
    normalize_bossbar_id(canon_q, id);
    if canon_q.len == 0 { return -1; }
    for i in g_pl9_store.bossbars.len {
        var canon_e: u8[..64] = "";
        normalize_bossbar_id(canon_e, g_pl9_store.bossbars[i].id);
        if eq_ci(canon_e, canon_q) { return i; }
    }
    return -1;
}

fn pl9_bossbar_has_player(bossbar_id: const u8[:], username: const u8[:]) -> bool {
    var canon_q: u8[..64] = "";
    normalize_bossbar_id(canon_q, bossbar_id);
    if canon_q.len == 0 || username.len == 0 { return false; }
    let u_cmp: const u8[:] = if username.len > 32 { username[..32] } else { username };
    for i in g_pl9_store.bossbar_players.len {
        var canon_e: u8[..64] = "";
        normalize_bossbar_id(canon_e, g_pl9_store.bossbar_players[i].bossbar_id);
        if eq_ci(canon_e, canon_q)
            && eq_ci(g_pl9_store.bossbar_players[i].player, u_cmp)
        {
            return true;
        }
    }
    return false;
}

fn pl9_clear_bossbar_players(bossbar_id: const u8[:]) {
    var canon_q: u8[..64] = "";
    normalize_bossbar_id(canon_q, bossbar_id);
    if canon_q.len == 0 { return; }
    var i: i64 = 0;
    while i < g_pl9_store.bossbar_players.len {
        var canon_e: u8[..64] = "";
        normalize_bossbar_id(canon_e, g_pl9_store.bossbar_players[i].bossbar_id);
        if eq_ci(canon_e, canon_q) {
            let last = g_pl9_store.bossbar_players.len - 1;
            if i != last {
                g_pl9_store.bossbar_players[i] = g_pl9_store.bossbar_players[last];
            }
            let _ = g_pl9_store.bossbar_players.pop();
        } else {
            i++;
        }
    }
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
            var canon_id: u8[..64] = "";
            normalize_bossbar_id(canon_id, args.tokens[2]);
            if canon_id.len == 0 { return fail_cmd(res, "Invalid bossbar id"); }
            if pl9_find_bossbar(canon_id) >= 0 { return fail_cmd(res, "Bossbar already exists"); }
            if g_pl9_store.bossbars.len >= PMST_MAX_BOSSBARS { return fail_cmd(res, "Bossbar limit reached"); }
            var bb = BossbarRecord {};
            copy_m64(bb.id, canon_id);
            copy_m128(bb.name, args.tokens[3]);
            g_pl9_store.bossbars.push(bb);
            g_pl9_store.boss_rev++;
            res.arg_i32 = g_pl9_store.bossbars.len as i32;
            set_out(res, "Created custom bossbar");
            return true;
        }
        if sub == "remove" && nargs >= 2 {
            let bi = pl9_find_bossbar(args.tokens[2]);
            if bi < 0 { return fail_cmd(res, "Unknown bossbar"); }
            var bbid: u8[..64] = "";
            copy_m64(bbid, g_pl9_store.bossbars[bi].id);
            pl9_clear_bossbar_players(bbid);
            let last = g_pl9_store.bossbars.len - 1;
            if bi != last { g_pl9_store.bossbars[bi] = g_pl9_store.bossbars[last]; }
            let _ = g_pl9_store.bossbars.pop();
            g_pl9_store.boss_rev++;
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
            else if prop == "players" { res.arg_i32 = g_pl9_store.bossbars[bi].player_count; }
            else { return fail_cmd(res, "Unknown bossbar property"); }
            set_out(res, "Queried custom bossbar");
            return true;
        }
        if sub == "set" && nargs >= 3 {
            let bi = pl9_find_bossbar(args.tokens[2]);
            if bi < 0 { return fail_cmd(res, "Unknown bossbar"); }
            let prop = lower_copy32(args.tokens[3]);
            if prop == "players" {
                var bbid: u8[..64] = "";
                copy_m64(bbid, g_pl9_store.bossbars[bi].id);
                if nargs >= 4 {
                    let targets, ok_sel = resolve_targets(pmgr, sender, args.tokens[4]);
                    if !ok_sel { return fail_cmd(res, "No player was found"); }
                    pl9_clear_bossbar_players(bbid);
                    var stored: i32 = 0;
                    for pidx in targets.indices {
                        if pidx < 0 || pidx >= pmgr.players.len { continue; }
                        if g_pl9_store.bossbar_players.len >= PMST_MAX_BOSSBAR_PLAYERS { break; }
                        if !pl9_bossbar_has_player(bbid, pmgr.players[pidx].username) {
                            var bp = BossbarPlayer {};
                            copy_m64(bp.bossbar_id, bbid);
                            copy_m32(bp.player, pmgr.players[pidx].username);
                            g_pl9_store.bossbar_players.push(bp);
                            stored++;
                        }
                    }
                    g_pl9_store.bossbars[bi].player_count = stored;
                    g_pl9_store.bossbars[bi].has_players = stored > 0;
                } else {
                    pl9_clear_bossbar_players(bbid);
                    g_pl9_store.bossbars[bi].player_count = 0;
                    g_pl9_store.bossbars[bi].has_players = false;
                }
            } else if nargs < 4 {
                return fail_cmd(res, "Usage: /bossbar <list|add|remove|get|set> ...");
            } else if prop == "value" {
                let v, ok = parse_strict_i64(args.tokens[4]);
                if !ok || v < 0 || v > 2147483647 { return fail_cmd(res, "Invalid bossbar value"); }
                g_pl9_store.bossbars[bi].value = v as i32;
            } else if prop == "max" {
                let v, ok = parse_strict_i64(args.tokens[4]);
                if !ok || v < 1 || v > 2147483647 { return fail_cmd(res, "Invalid bossbar max"); }
                g_pl9_store.bossbars[bi].max_val = v as i32;
            } else if prop == "visible" {
                let b = lower_copy32(args.tokens[4]);
                if b != "true" && b != "false" { return fail_cmd(res, "Expected true or false"); }
                g_pl9_store.bossbars[bi].visible = b == "true";
            } else if prop == "color" {
                let c = lower_copy32(args.tokens[4]);
                if c != "pink" && c != "blue" && c != "red" && c != "green"
                    && c != "yellow" && c != "purple" && c != "white"
                {
                    return fail_cmd(res, "Unknown bossbar color");
                }
                copy_m16(g_pl9_store.bossbars[bi].color, c);
            } else if prop == "style" {
                let st = lower_copy32(args.tokens[4]);
                if st != "progress" && st != "notched_6" && st != "notched_10"
                    && st != "notched_12" && st != "notched_20"
                {
                    return fail_cmd(res, "Unknown bossbar style");
                }
                copy_m24(g_pl9_store.bossbars[bi].style, st);
            } else if prop == "name" {
                copy_m128(g_pl9_store.bossbars[bi].name, args.tokens[4]);
            } else {
                return fail_cmd(res, "Unknown bossbar property");
            }
            g_pl9_store.boss_rev++;
            set_out(res, "Updated custom bossbar");
            return true;
        }
        return fail_cmd(res, "Usage: /bossbar <list|add|remove|get|set> ...");
    }

    // --- /playsound <sound> <source> <targets> [x y z] [vol] [pitch] [minVolume] ----
    if cmd == "playsound" {
        if !check_perm_level(sender, is_console, perms, "playsound", permission::OP_LEVEL_GAMEMASTER, false) { res = deny(res, "playsound"); return true; }
        if nargs < 3 { return fail_cmd(res, "Usage: /playsound <sound> <source> <targets> [x y z] [volume] [pitch] [minVolume]"); }
        if args.tokens[1].len == 0 { return fail_cmd(res, "Invalid sound id"); }
        let cat, ok_cat = sound::sound_category_try_from_name(args.tokens[2]);
        if !ok_cat { return fail_cmd(res, "Unknown sound source"); }
        let targets, ok_sel = resolve_targets(pmgr, sender, args.tokens[3]);
        if !ok_sel || targets.indices.len == 0 { return fail_cmd(res, "No player was found"); }
        var sx, sy, sz = sender_pos(pmgr, sender);
        if nargs == 4 || nargs == 5 {
            return fail_cmd(res, "Invalid coordinates for /playsound");
        }
        if nargs >= 6 {
            let nx, ox = parse_coord_f64(args.tokens[4], sx);
            let ny, oy = parse_coord_f64(args.tokens[5], sy);
            let nz, oz = parse_coord_f64(args.tokens[6], sz);
            if !ox || !oy || !oz || !pmst_is_finite_f64(nx) || !pmst_is_finite_f64(ny) || !pmst_is_finite_f64(nz) {
                return fail_cmd(res, "Invalid coordinates for /playsound");
            }
            sx = nx; sy = ny; sz = nz;
        }
        var vol:     f32 = 1.0;
        var pit:     f32 = 1.0;
        var min_vol: f32 = 0.0;
        if nargs >= 7 {
            let v, ok = parse_f64(args.tokens[7]);
            let vf = v as f32;
            if !ok || !pmst_is_finite_f64(v) || !pmst_is_finite_f32(vf) || !sound::is_valid_playsound_volume(vf) {
                return fail_cmd(res, "Invalid volume");
            }
            vol = vf;
        }
        if nargs >= 8 {
            let p, ok = parse_f64(args.tokens[8]);
            let pf = p as f32;
            if !ok || !pmst_is_finite_f64(p) || !pmst_is_finite_f32(pf) || !sound::is_valid_playsound_pitch(pf) {
                return fail_cmd(res, "Invalid pitch (0..2)");
            }
            pit = pf;
        }
        if nargs >= 9 {
            let mv, ok = parse_f64(args.tokens[9]);
            let mvf = mv as f32;
            if !ok || !pmst_is_finite_f64(mv) || !pmst_is_finite_f32(mvf) || !sound::is_valid_playsound_min_volume(mvf) {
                return fail_cmd(res, "Invalid minVolume (0..1)");
            }
            min_vol = mvf;
        }
        let cat_id = sound::sound_category_id(cat);
        let sdim = sender_dim(pmgr, sender);
        var sent: i32 = 0;
        for pidx in targets.indices {
            if pidx < 0 || pidx >= pmgr.players.len { continue; }
            if pmgr.players[pidx].dim != sdim { continue; }
            if g_pl9_store.sound_events.len >= PMST_MAX_SOUND_EVENTS { break; }
            var ev = SoundCmdEvent {};
            copy_m32(ev.target, pmgr.players[pidx].username);
            normalize_sound_id(ev.sound, args.tokens[1]);
            copy_m24(ev.source, args.tokens[2]);
            ev.source_id = cat_id;
            ev.stop = false;
            ev.x = sx; ev.y = sy; ev.z = sz;
            ev.volume = vol; ev.pitch = pit; ev.min_volume = min_vol;
            ev.dim = sdim;
            g_pl9_store.sound_events.push(ev);
            sent++;
        }
        if sent == 0 { return fail_cmd(res, "No player was found"); }
        res.arg_i32 = sent;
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
        var cat_id: i32 = -1;
        if src.len > 0 && src != "*" {
            let cat, ok_cat = sound::sound_category_try_from_name(src);
            if !ok_cat { return fail_cmd(res, "Unknown sound source"); }
            cat_id = sound::sound_category_id(cat);
        }
        var sent: i32 = 0;
        for pidx in targets.indices {
            if pidx < 0 || pidx >= pmgr.players.len { continue; }
            if g_pl9_store.sound_events.len >= PMST_MAX_SOUND_EVENTS { break; }
            var ev = SoundCmdEvent {};
            copy_m32(ev.target, pmgr.players[pidx].username);
            copy_m24(ev.source, src);
            ev.source_id = cat_id;
            normalize_sound_id(ev.sound, snd);
            ev.stop = true;
            ev.dim = pmgr.players[pidx].dim;
            g_pl9_store.sound_events.push(ev);
            sent++;
        }
        if sent == 0 { return fail_cmd(res, "No player was found"); }
        res.arg_i32 = sent;
        set_out(res, "Stopped sound");
        return true;
    }

    // --- /particle <name> [x y z] [dx dy dz] [speed] [count] [force|normal] [viewers]
    if cmd == "particle" {
        if !check_perm_level(sender, is_console, perms, "particle", permission::OP_LEVEL_GAMEMASTER, false) { res = deny(res, "particle"); return true; }
        if nargs < 1 { return fail_cmd(res, "Usage: /particle <name> [x y z] [dx dy dz] [speed] [count]"); }
        var ev = ParticleCmdEvent {};
        let base_name = strip_particle_options(args.tokens[1]);
        copy_m64(ev.name, base_name);
        ev.particle_id = particle_type_protocol_id(base_name);
        if ev.particle_id == -1 { return fail_cmd(res, "Unknown particle type"); }
        let sx, sy, sz = sender_pos(pmgr, sender);
        ev.x = sx; ev.y = sy; ev.z = sz;
        if nargs == 2 || nargs == 3 {
            return fail_cmd(res, "Invalid coordinates for /particle");
        }
        if nargs >= 4 {
            let nx, ox = parse_coord_f64(args.tokens[2], sx);
            let ny, oy = parse_coord_f64(args.tokens[3], sy);
            let nz, oz = parse_coord_f64(args.tokens[4], sz);
            if !ox || !oy || !oz || !((nx - nx) == 0.0 && (ny - ny) == 0.0 && (nz - nz) == 0.0) {
                return fail_cmd(res, "Invalid coordinates for /particle");
            }
            ev.x = nx; ev.y = ny; ev.z = nz;
        }
        if nargs >= 5 && nargs < 9 {
            return fail_cmd(res, "Invalid /particle parameters");
        }
        if nargs >= 9 {
            let dx, o1 = parse_f64(args.tokens[5]);
            let dy, o2 = parse_f64(args.tokens[6]);
            let dz, o3 = parse_f64(args.tokens[7]);
            let sp, o4 = parse_f64(args.tokens[8]);
            let cnt, o5 = parse_strict_i64(args.tokens[9]);
            if !o1 || !o2 || !o3 || !o4 || !o5 || cnt < 0 || cnt > 2147483647
                || !(sp >= 0.0)
                || !((dx - dx) == 0.0 && (dy - dy) == 0.0 && (dz - dz) == 0.0 && (sp - sp) == 0.0)
            {
                return fail_cmd(res, "Invalid /particle parameters");
            }
            ev.dx = dx; ev.dy = dy; ev.dz = dz; ev.speed = sp; ev.count = cnt as i32;
        }
        if nargs >= 10 {
            let mode = lower_copy32(args.tokens[10]);
            if mode != "force" && mode != "normal" { return fail_cmd(res, "Expected force or normal"); }
            ev.force = mode == "force";
        }
        if nargs >= 11 {
            copy_m32(ev.viewers, args.tokens[11]);
        }
        // Vanilla ServerLevel.sendParticles distance culling: 32.0 (normal) / 512.0 (force).
        let sdim = sender_dim(pmgr, sender);
        let max_dist_sq: f64 = if ev.force { 512.0 * 512.0 } else { 32.0 * 32.0 };
        ev.range_filtered = true;
        var viewer_count: i32 = 0;
        if nargs >= 11 {
            let targets, ok_sel = resolve_targets(pmgr, sender, args.tokens[11]);
            if !ok_sel { return fail_cmd(res, "No player was found"); }
            for pidx in targets.indices {
                if pidx >= 0 && pidx < pmgr.players.len && pmgr.players[pidx].dim == sdim {
                    let ddx = pmgr.players[pidx].x - ev.x;
                    let ddy = pmgr.players[pidx].y - ev.y;
                    let ddz = pmgr.players[pidx].z - ev.z;
                    if ddx * ddx + ddy * ddy + ddz * ddz <= max_dist_sq {
                        if pidx < 64 {
                            let bit = (1 as u64) << (pidx as u64);
                            if (ev.viewer_mask & bit) == 0 {
                                ev.viewer_mask = ev.viewer_mask | bit;
                                viewer_count++;
                            }
                        } else {
                            viewer_count++;
                        }
                    }
                }
            }
        } else {
            for pidx in pmgr.players.len {
                if pmgr.players[pidx].dim == sdim {
                    let ddx = pmgr.players[pidx].x - ev.x;
                    let ddy = pmgr.players[pidx].y - ev.y;
                    let ddz = pmgr.players[pidx].z - ev.z;
                    if ddx * ddx + ddy * ddy + ddz * ddz <= max_dist_sq {
                        if pidx < 64 {
                            ev.viewer_mask = ev.viewer_mask | ((1 as u64) << (pidx as u64));
                        }
                        viewer_count++;
                    }
                }
            }
        }
        ev.dim = sdim;
        if g_pl9_store.particle_events.len >= PMST_MAX_PARTICLE_EVENTS {
            return fail_cmd(res, "Particle event queue full");
        }
        g_pl9_store.particle_events.push(ev);
        res.arg_i32 = viewer_count;
        set_out(res, "Displayed particle");
        return true;
    }

    return false;
}
