// Player management commands (/gamemode, /tp, /give, /xp; delegates meta commands to cmd_player_meta).
namespace command;

import std;
import math;
import gameplay.item;
import gameplay.enchant;
import gameplay.container;
import gameplay.permission;
import gameplay.experience;
import world.world;
import entity.player;
import entity.drops;
import command.parser.parser;
import command.selector.selector;
import command.state.advancement;
import command.handlers.player_meta;

// Vanilla Java 26.3 GiveCommand.giveItem + Player.createItemStackToDrop(stack, false):
// drop Y = getEyeY() - 0.30 (standing 1.62, sneaking 1.27, swimming 0.40).
const GIVE_DROP_Y_STANDING:   f64 = 1.32;
const GIVE_DROP_Y_SNEAKING:   f64 = 0.97;
const GIVE_DROP_Y_SWIMMING:   f64 = 0.10;
const GIVE_FAKE_PICKUP_DELAY: i32 = 32767; // ItemEntity.INFINITE_PICKUP_DELAY (makeFakeItem)
const MAX_PENDING_GIVE_DROPS: i64 = 256;

struct PendingGiveDrop {
    dim:     i32             = 0,
    x:       f64             = 0.0,
    y:       f64             = 0.0,
    z:       f64             = 0.0,
    yaw:     f32             = 0.0,
    pitch:   f32             = 0.0,
    stack:   item::ItemStack = item::ItemStack {},
    is_fake: bool            = false,
}

var g_pending_give_drops: PendingGiveDrop[>..] = [];

const MAX_SLOT_ENCHANT_ENTRIES: i64 = 1024;

struct SlotEnchantEntry {
    entity_id: i32                 = 0,
    slot:      i64                 = 0,
    item_id:   u16                 = 0,
    enchants:  enchant::EnchantSet = enchant::EnchantSet {},
}

var g_slot_enchants: SlotEnchantEntry[>..] = [];

fn clear_slot_enchants(entity_id: i32, slot: i64) {
    var i: i64 = 0;
    while i < g_slot_enchants.len {
        if g_slot_enchants[i].entity_id == entity_id && g_slot_enchants[i].slot == slot {
            let last = g_slot_enchants.len - 1;
            if i != last {
                g_slot_enchants[i] = g_slot_enchants[last];
            }
            let _ = g_slot_enchants.pop();
            return;
        }
        i++;
    }
}

fn clear_all_slot_enchants() {
    g_slot_enchants.clear();
}

fn get_slot_enchants(entity_id: i32, slot: i64, item_id: u16) -> enchant::EnchantSet {
    if item_id == item::ITEM_AIR { return enchant::EnchantSet {}; }
    for i in g_slot_enchants.len {
        if g_slot_enchants[i].entity_id == entity_id && g_slot_enchants[i].slot == slot {
            if g_slot_enchants[i].item_id == item_id {
                return g_slot_enchants[i].enchants;
            }
            return enchant::EnchantSet {};
        }
    }
    return enchant::EnchantSet {};
}

fn apply_slot_enchant(entity_id: i32, slot: i64, item_id: u16, ench_id: u8, lvl: u8) -> bool {
    if slot < 0 || slot >= player::INVENTORY_SIZE {
        return false;
    }
    if item_id == item::ITEM_AIR || ench_id == enchant::ENCH_NONE || lvl == 0 {
        return false;
    }
    let max_lvl = enchant::max_level(ench_id);
    if max_lvl == 0 || lvl > max_lvl {
        return false;
    }
    for i in g_slot_enchants.len {
        if g_slot_enchants[i].entity_id == entity_id && g_slot_enchants[i].slot == slot {
            if g_slot_enchants[i].item_id != item_id {
                g_slot_enchants[i].item_id = item_id;
                enchant::clear_enchants(g_slot_enchants[i].enchants);
            }
            return enchant::set_enchant(g_slot_enchants[i].enchants, ench_id, lvl);
        }
    }
    var es = enchant::EnchantSet {};
    if !enchant::set_enchant(es, ench_id, lvl) {
        return false;
    }
    if g_slot_enchants.len >= MAX_SLOT_ENCHANT_ENTRIES {
        var j: i64 = 0;
        while j + 1 < g_slot_enchants.len {
            g_slot_enchants[j] = g_slot_enchants[j + 1];
            j++;
        }
        let _ = g_slot_enchants.pop();
    }
    g_slot_enchants.push(SlotEnchantEntry {
        entity_id: entity_id,
        slot:      slot,
        item_id:   item_id,
        enchants:  es,
    });
    return true;
}

fn enqueue_pending_drop(
    dim:     i32,
    x:       f64,
    y:       f64,
    z:       f64,
    yaw:     f32,
    pitch:   f32,
    stack:   item::ItemStack,
    is_fake: bool,
) {
    if !is_finite(x) || !is_finite(y) || !is_finite(z) { return; }
    if g_pending_give_drops.len >= MAX_PENDING_GIVE_DROPS {
        if is_fake { return; }
        // Evict a cosmetic fake pickup drop so real overflow drops are never starved.
        for i in g_pending_give_drops.len {
            if g_pending_give_drops[i].is_fake {
                g_pending_give_drops[i] = PendingGiveDrop {
                    dim:     dim,
                    x:       x,
                    y:       y,
                    z:       z,
                    yaw:     yaw,
                    pitch:   pitch,
                    stack:   stack,
                    is_fake: false,
                };
                return;
            }
        }
        return;
    }
    g_pending_give_drops.push(PendingGiveDrop {
        dim:     dim,
        x:       x,
        y:       y,
        z:       z,
        yaw:     yaw,
        pitch:   pitch,
        stack:   stack,
        is_fake: is_fake,
    });
}

fn give_drop_y(p: player::Player&) -> f64 {
    if p.swimming { return p.y + GIVE_DROP_Y_SWIMMING; }
    if p.sneaking { return p.y + GIVE_DROP_Y_SNEAKING; }
    return p.y + GIVE_DROP_Y_STANDING;
}

fn has_pending_give_drops() -> bool {
    return g_pending_give_drops.len > 0;
}

fn clear_pending_give_drops() {
    g_pending_give_drops.clear();
}

// Drain queued /give item entities into `drop_store` (fake 1-tick ItemEntity on full fit,
// real zero-pickup-delay ItemEntity on partial/full inventory overflow).
fn flush_pending_give_drops(drop_store: drops::Store&) {
    if g_pending_give_drops.len == 0 { return; }
    for &d in g_pending_give_drops {
        if d.is_fake {
            let id = drops::spawn_with_vel_dim(drop_store, d.dim, d.x, d.y, d.z, 0.0, 0.0, 0.0, d.stack, GIVE_FAKE_PICKUP_DELAY);
            if id != 0 {
                let idx = drops::find_drop(drop_store, id);
                if idx >= 0 {
                    drop_store.items[idx].age_ticks = drops::DESPAWN_TICKS - 1;
                }
            }
        } else {
            let id = drops::spawn_from_player_dim(drop_store, d.dim, d.x, d.y, d.z, d.pitch, d.yaw, d.stack);
            if id != 0 {
                let idx = drops::find_drop(drop_store, id);
                if idx >= 0 {
                    drop_store.items[idx].pickup_delay = 0;
                }
            }
        }
    }
    g_pending_give_drops.clear();
}

fn strip_item_components(tok: const u8[:]) -> const u8[:] {
    for i in tok.len {
        if tok[i] == '[' { return tok[..i]; }
    }
    return tok;
}

fn is_known_item_component_key(key: const u8[:]) -> bool {
    let bare = strip_minecraft_prefix(key);
    return bare == "potion_contents"
        || bare == "custom_name"
        || bare == "item_name"
        || bare == "lore"
        || bare == "enchantments"
        || bare == "stored_enchantments"
        || bare == "damage"
        || bare == "max_damage"
        || bare == "max_stack_size"
        || bare == "unbreakable"
        || bare == "custom_data"
        || bare == "food"
        || bare == "consumable"
        || bare == "equippable"
        || bare == "attribute_modifiers"
        || bare == "dyed_color"
        || bare == "trim"
        || bare == "profile"
        || bare == "bundle_contents"
        || bare == "charged_projectiles"
        || bare == "container"
        || bare == "fireworks"
        || bare == "firework_explosion"
        || bare == "written_book_content"
        || bare == "writable_book_content"
        || bare == "instrument"
        || bare == "ominous_bottle_amplifier"
        || bare == "jukebox_playable"
        || bare == "repair_cost"
        || bare == "rarity"
        || bare == "tooltip_display"
        || bare == "use_cooldown"
        || bare == "enchantable"
        || bare == "repairable"
        || bare == "glider"
        || bare == "damage_resistant"
        || bare == "tool"
        || bare == "weapon"
        || bare == "blocks_attacks"
        || bare == "death_protection"
        || bare == "bucket_entity_data"
        || bare == "entity_data"
        || bare == "block_entity_data"
        || bare == "block_state"
        || bare == "bees"
        || bare == "lock"
        || bare == "container_loot"
        || bare == "can_place_on"
        || bare == "can_break"
        || bare == "recipes"
        || bare == "lodestone_tracker"
        || bare == "map_id"
        || bare == "map_color"
        || bare == "map_decorations"
        || bare == "map_post_processing"
        || bare == "suspicious_stew_effects"
        || bare == "debug_stick_state"
        || bare == "banner_patterns"
        || bare == "base_color"
        || bare == "pot_decorations"
        || bare == "note_block_sound"
        || bare == "intangible_projectile"
        || bare == "enchantment_glint_override"
        || bare == "item_model"
        || bare == "tooltip_style"
        || bare == "custom_model_data"
        || bare == "break_sound"
        || bare == "provides_banner_patterns"
        || bare == "provides_trim_material"
        || bare == "potion_duration_scale";
}

// Validates 1.20.5+/26.3 item component bracket syntax and known component keys.
fn validate_item_components(tok: const u8[:]) -> bool {
    if tok.len > 192 { return false; }
    let lc = lower_copy192(tok);
    var lb: i64 = -1;
    for i in lc.len {
        if lc[i] == '[' {
            lb = i;
            break;
        }
    }
    if lb < 0 { return true; }
    if lc.len <= lb + 1 || lc[lc.len - 1] != ']' { return false; }
    var pos: i64 = lb + 1;
    let end: i64 = lc.len - 1;
    while pos < end {
        while pos < end && (lc[pos] == ' ' || lc[pos] == '\t') { pos++; }
        if pos >= end { break; }
        let is_removal = lc[pos] == '!';
        if is_removal { pos++; }
        let kstart = pos;
        while pos < end {
            let c = lc[pos];
            if c == '=' || c == ',' || c == ' ' || c == '\t' { break; }
            if c == '[' || c == ']' || c == '{' || c == '}' { return false; }
            pos++;
        }
        if pos <= kstart { return false; }
        if !is_known_item_component_key(lc[kstart..pos]) { return false; }
        while pos < end && (lc[pos] == ' ' || lc[pos] == '\t') { pos++; }
        if is_removal {
            if pos < end && lc[pos] != ',' { return false; }
            if pos < end && lc[pos] == ',' { pos++; }
            continue;
        }
        if pos >= end || lc[pos] != '=' { return false; }
        pos++;
        while pos < end && (lc[pos] == ' ' || lc[pos] == '\t') { pos++; }
        if pos >= end { return false; }
        let vstart = pos;
        var depth_brace:   i32 = 0;
        var depth_bracket: i32 = 0;
        var quote:         u8  = 0;
        var escaped = false;
        while pos < end {
            let c = lc[pos];
            if quote != 0 {
                if escaped {
                    escaped = false;
                } else if c == '\\' {
                    escaped = true;
                } else if c == quote {
                    quote = 0;
                }
            } else {
                if c == '"' || c == '\'' {
                    quote = c;
                } else if c == '{' {
                    depth_brace++;
                } else if c == '}' {
                    depth_brace--;
                    if depth_brace < 0 { return false; }
                } else if c == '[' {
                    depth_bracket++;
                } else if c == ']' {
                    depth_bracket--;
                    if depth_bracket < 0 { return false; }
                } else if c == ',' && depth_brace == 0 && depth_bracket == 0 {
                    break;
                }
            }
            pos++;
        }
        if quote != 0 || depth_brace != 0 || depth_bracket != 0 || pos <= vstart {
            return false;
        }
        if pos < end && lc[pos] == ',' { pos++; }
    }
    return true;
}

fn copy_tok192(src: const u8[:]) -> u8[..192] {
    var out: u8[..192] = "";
    let n = if src.len < 192 { src.len } else { 192 };
    for i in n { out.push(src[i]); }
    return out;
}

fn lower_copy192(src: const u8[:]) -> u8[..192] {
    var out: u8[..192] = "";
    let n = if src.len < 192 { src.len } else { 192 };
    for i in n {
        let c = src[i];
        if c >= 'A' && c <= 'Z' {
            out.push(c + 32);
        } else {
            out.push(c);
        }
    }
    return out;
}

fn canonical_minecraft_id(id: const u8[:]) -> u8[..96] {
    let bare = strip_minecraft_prefix(id);
    var out: u8[..96] = "minecraft:";
    for i in bare.len {
        if out.len < 96 { out.push(bare[i]); }
    }
    return out;
}

fn match_at(hay: const u8[:], pos: i64, needle: const u8[:]) -> bool {
    if pos < 0 || pos + needle.len > hay.len { return false; }
    for j in needle.len {
        if hay[pos + j] != needle[j] { return false; }
    }
    return true;
}

// Extracts the potion ID from item component specs such as:
//   potion[potion_contents={potion:"minecraft:long_turtle_master"}]
//   splash_potion[minecraft:potion_contents={potion:'swiftness'}]
//   lingering_potion[potion_contents="minecraft:healing"]
fn extract_potion_contents_id(tok: const u8[:]) -> u8[..96], bool {
    let lc = lower_copy192(tok);
    var lb: i64 = -1;
    for i in lc.len {
        if lc[i] == '[' {
            lb = i;
            break;
        }
    }
    if lb < 0 { return "", false; }

    let key = "potion_contents";
    var pos: i64 = -1;
    var i:   i64 = lb + 1;
    while i + key.len <= lc.len {
        if match_at(lc, i, key) {
            pos = i + key.len;
            break;
        }
        i++;
    }
    if pos < 0 { return "", false; }

    while pos < lc.len && (lc[pos] == ' ' || lc[pos] == '\t') { pos++; }
    if pos >= lc.len || lc[pos] != '=' { return "", false; }
    pos++;
    while pos < lc.len && (lc[pos] == ' ' || lc[pos] == '\t') { pos++; }
    if pos >= lc.len { return "", false; }

    if lc[pos] == '{' {
        pos++;
        let pkey = "potion";
        var found: i64 = -1;
        while pos < lc.len && lc[pos] != '}' {
            let prev = lc[pos - 1];
            let boundary = prev == '{' || prev == ',' || prev == ' ' || prev == '\t';
            if boundary && match_at(lc, pos, pkey) {
                var after = pos + pkey.len;
                while after < lc.len && (lc[after] == ' ' || lc[after] == '\t') { after++; }
                if after < lc.len && lc[after] == ':' {
                    found = after + 1;
                    break;
                }
            }
            pos++;
        }
        if found < 0 { return "", false; }
        pos = found;
        while pos < lc.len && (lc[pos] == ' ' || lc[pos] == '\t') { pos++; }
        if pos >= lc.len { return "", false; }
    }

    var quote: u8 = 0;
    if lc[pos] == '"' || lc[pos] == '\'' {
        quote = lc[pos];
        pos++;
    }
    var out: u8[..96] = "";
    while pos < lc.len {
        let c = lc[pos];
        if quote != 0 {
            if c == quote { break; }
        } else {
            if c == ',' || c == '}' || c == ']' || c == ' ' || c == '\t' { break; }
        }
        if out.len < 96 { out.push(c); }
        pos++;
    }
    if out.len == 0 { return "", false; }
    return out, true;
}

fn cmdinv_max_stack(iid: u16) -> i64 {
    let raw_max: i64 = item::max_stack(iid);
    if raw_max < 1 { return 1; }
    if raw_max > 99 { return 99; }
    return raw_max;
}

fn cmdinv_resolve_potion_proto(pot_canon: const u8[:]) -> i16 {
    let resolved_pid = container::potion_id_by_name(pot_canon);
    if resolved_pid >= 0 && resolved_pid <= 32767 {
        return resolved_pid as i16;
    }
    return -1;
}

fn cmdinv_parse_slot_index(tok: const u8[:], max_idx: i64) -> i64, bool {
    if tok.len == 0 || tok.len > 4 { return 0, false; }
    var acc: i64 = 0;
    for i in tok.len {
        let c = tok[i];
        if c < '0' || c > '9' { return 0, false; }
        let d: i64 = c - '0';
        acc = acc * 10 + d;
        if acc > max_idx { return 0, false; }
    }
    return acc, true;
}

fn dispatch_player_inv(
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
    // --- /give ----------------------------------------------------------------------
    if cmd == "give" {
        if !check_perm_level(sender, is_console, perms, "give", permission::OP_LEVEL_GAMEMASTER, false) { res = deny(res, "give"); return true; }
        if nargs < 1 {
            res.ok = false;
            set_out(res, "Usage: /give <targets> <item> [count] | /give <item> [count]");
            return true;
        }
        var targets = TargetList {};
        var item_tok:    u8[..192] = "";
        var cnt_tok_idx: i64       = -1;
        if nargs == 1 {
            let sidx = find_player_ci(pmgr, sender);
            if sidx >= 0 { targets.indices.push(sidx); }
            item_tok = copy_tok192(args.tokens[1]);
        } else {
            let t_try, ok_try = resolve_targets(pmgr, sender, args.tokens[1]);
            if ok_try && t_try.indices.len > 0 {
                targets = t_try;
                item_tok = copy_tok192(args.tokens[2]);
                if nargs >= 3 { cnt_tok_idx = 3; }
            } else {
                let direct_item = item::id_by_name(lower_copy96(strip_item_components(args.tokens[1])));
                if direct_item != item::ITEM_AIR {
                    let sidx = find_player_ci(pmgr, sender);
                    if sidx >= 0 { targets.indices.push(sidx); }
                    item_tok = copy_tok192(args.tokens[1]);
                    cnt_tok_idx = 2;
                }
            }
        }
        if targets.indices.len == 0 {
            res.ok = false;
            set_out(res, "Player not found");
            return true;
        }
        if !validate_item_components(item_tok) {
            res.ok = false;
            set_out(res, "Invalid item component syntax or unknown component");
            return true;
        }
        let iid = item::id_by_name(lower_copy96(strip_item_components(item_tok)));
        if iid == item::ITEM_AIR {
            res.ok = false;
            set_out(res, "Unknown item name");
            return true;
        }
        let pot_id, has_pot = extract_potion_contents_id(item_tok);
        var pot_canon: u8[..96] = "";
        var pot_proto: i16      = -1;
        if has_pot {
            if !item::is_valid_potion_type(pot_id) {
                res.ok = false;
                set_out(res, "Unknown potion type");
                return true;
            }
            pot_canon = canonical_minecraft_id(pot_id);
            pot_proto = cmdinv_resolve_potion_proto(pot_canon);
        }
        var cnt: i64 = 1;
        if cnt_tok_idx >= 0 && args.tokens[cnt_tok_idx].len > 0 {
            let parsed, ok_cnt = parse_strict_i64(args.tokens[cnt_tok_idx]);
            if !ok_cnt || parsed < 1 || parsed > 2147483647 {
                res.ok = false;
                set_out(res, "Invalid item count");
                return true;
            }
            cnt = parsed;
        }
        let max_st = cmdinv_max_stack(iid);
        let max_give_cnt: i64 = if max_st * 100 > 2304 { 2304 } else { max_st * 100 };
        if cnt > max_give_cnt {
            res.ok = false;
            set_out(res, "Item count exceeds maximum allowed");
            return true;
        }
        for pidx in targets.indices {
            var pre_empty: bool[..36] = [];
            for si in player::MAIN_INVENTORY_SIZE {
                let st = pmgr.players[pidx].inventory[si];
                pre_empty.push(st.item_id == item::ITEM_AIR || st.count == 0);
            }
            var rem = cnt;
            while rem > 0 {
                let stack_cnt = if rem > max_st { max_st } else { rem };
                let leftover = player::give_item_remainder(pmgr.players[pidx], item::ItemStack {
                    item_id:   iid,
                    count:     stack_cnt as u8,
                    potion_id: pot_proto,
                });
                let is_fake = leftover == 0;
                let drop_y = give_drop_y(pmgr.players[pidx]);
                let drop_cnt: u8 = if is_fake { 1 } else { leftover };
                enqueue_pending_drop(
                    pmgr.players[pidx].dim,
                    pmgr.players[pidx].x,
                    drop_y,
                    pmgr.players[pidx].z,
                    pmgr.players[pidx].yaw,
                    pmgr.players[pidx].pitch,
                    item::ItemStack { item_id: iid, count: drop_cnt, potion_id: pot_proto },
                    is_fake,
                );
                rem -= stack_cnt;
            }
            for si in pre_empty.len {
                if pre_empty[si] {
                    let st = pmgr.players[pidx].inventory[si];
                    if st.item_id != item::ITEM_AIR && st.count > 0 {
                        clear_slot_enchants(pmgr.players[pidx].entity_id, si);
                    }
                }
            }
            let _ = trigger_inventory_changed(g_advancements, pmgr.players[pidx].username, item_tok);
        }
        let first_p = targets.indices[0];
        res.action = CommandActionKind.GiveItem;
        set_target(res, pmgr.players[first_p].username);
        res.block_id = iid;
        res.arg_i32 = cnt as i32;
        var buf: u8[>..] = [];
        if targets.indices.len == 1 {
            if has_pot {
                format(buf, "Gave ", cnt, "x ", item_tok, " (", pot_canon, ") to ", pmgr.players[first_p].username);
            } else {
                format(buf, "Gave ", cnt, "x ", item_tok, " to ", pmgr.players[first_p].username);
            }
        } else {
            if has_pot {
                format(buf, "Gave ", cnt, "x ", item_tok, " (", pot_canon, ") to ", targets.indices.len, " player(s)");
            } else {
                format(buf, "Gave ", cnt, "x ", item_tok, " to ", targets.indices.len, " player(s)");
            }
        }
        set_out(res, buf);
        return true;
    }

    // --- /xp (alias: /experience) ---------------------------------------------------
    if cmd == "xp" {
        if !check_perm_level(sender, is_console, perms, "xp", permission::OP_LEVEL_GAMEMASTER, false) { res = deny(res, "xp"); return true; }
        if nargs < 2 {
            res.ok = false;
            set_out(res, "Usage: /xp <add|set|query> <targets> [amount[L]] [points|levels]");
            return true;
        }
        let sub = lower_copy32(args.tokens[1]);
        let targets, ok_sel = resolve_targets(pmgr, sender, args.tokens[2]);
        if !ok_sel || targets.indices.len == 0 {
            res.ok = false;
            set_out(res, "Player not found");
            return true;
        }
        if sub == "query" {
            let pidx = targets.indices[0];
            let cur = pmgr.players[pidx].xp_state;
            let orb_cnt = experience::count_orbs(cur.total_xp);
            let pct = (cur.progress * 100.0) as i32;
            res.arg_i32 = cur.level;
            res.arg_i64 = cur.total_xp;
            var buf: u8[>..] = [];
            format(
                buf,
                pmgr.players[pidx].username,
                " is at Level ",
                cur.level,
                " (",
                cur.total_xp,
                " total XP, ",
                pct,
                "% to next, ",
                orb_cnt,
                " orbs)",
            );
            set_out(res, buf);
            return true;
        }
        if sub != "add" && sub != "set" {
            res.ok = false;
            set_out(res, "Usage: /xp <add|set|query> <targets> [amount[L]] [points|levels]");
            return true;
        }
        if nargs < 3 {
            res.ok = false;
            set_out(res, "Usage: /xp <add|set> <targets> <amount[L]> [points|levels]");
            return true;
        }
        var raw_amt: const u8[:] = args.tokens[3];
        var is_levels = false;
        if raw_amt.len > 1 && (raw_amt[raw_amt.len - 1] == 'L' || raw_amt[raw_amt.len - 1] == 'l') {
            is_levels = true;
            raw_amt = raw_amt[..raw_amt.len - 1];
        }
        if nargs >= 4 {
            let unit = lower_copy32(args.tokens[4]);
            if unit.len > 0 && unit[0] == 'l' { is_levels = true; }
        }
        let val64, ok_val = parse_strict_i64(raw_amt);
        if !ok_val || val64 < -2147483648 || val64 > 2147483647 {
            res.ok = false;
            set_out(res, "Invalid XP amount");
            return true;
        }
        if sub == "set" && val64 < 0 {
            res.ok = false;
            set_out(res, "XP amount must be non-negative");
            return true;
        }
        let max_lvl64: i64 = experience::MAX_LEVEL_I32;
        var val: i32 = val64 as i32;
        if is_levels {
            if val64 > max_lvl64 { val = experience::MAX_LEVEL_I32; }
            else if val64 < -max_lvl64 { val = -experience::MAX_LEVEL_I32; }
        }
        var any_xp_updated = false;
        for pidx in targets.indices {
            var next = pmgr.players[pidx].xp_state;
            if sub == "add" {
                if is_levels {
                    next = experience::add_levels(next, val);
                } else {
                    next = experience::add_points(next, val);
                }
                pmgr.players[pidx].xp_state = next;
                any_xp_updated = true;
            } else {
                if is_levels {
                    pmgr.players[pidx].xp_state = experience::set_levels(next, val);
                    any_xp_updated = true;
                } else {
                    let updated, ok_pts = experience::set_points(next, val);
                    if ok_pts {
                        pmgr.players[pidx].xp_state = updated;
                        any_xp_updated = true;
                    }
                }
            }
        }
        if !any_xp_updated {
            res.ok = false;
            set_out(res, "Cannot set experience points higher than max for current level");
            return true;
        }
        let first_p = targets.indices[0];
        let fxp = pmgr.players[first_p].xp_state;
        res.action = CommandActionKind.XpChange;
        set_target(res, pmgr.players[first_p].username);
        res.arg_i32 = fxp.level;
        res.arg_i64 = fxp.total_xp;
        var buf: u8[>..] = [];
        if targets.indices.len == 1 {
            format(buf, pmgr.players[first_p].username, " XP: ", fxp.total_xp, " (level ", fxp.level, ")");
        } else {
            format(buf, "Updated XP for ", targets.indices.len, " player(s)");
        }
        set_out(res, buf);
        return true;
    }

    // --- /clear [targets] [item] [maxCount] -----------------------------------------
    if cmd == "clear" {
        if !check_perm_level(sender, is_console, perms, "clear", permission::OP_LEVEL_GAMEMASTER, false) { res = deny(res, "clear"); return true; }
        let target_tok: const u8[:] = if nargs >= 1 { args.tokens[1] } else { sender };
        let targets, ok_sel = resolve_targets(pmgr, sender, target_tok);
        if !ok_sel || targets.indices.len == 0 {
            return fail_cmd(res, "Player not found");
        }
        var filter_item = false;
        var filter_iid: u16 = item::ITEM_AIR;
        var filter_pot = false;
        var filter_pot_proto: i16 = -1;
        if nargs >= 2 {
            if !validate_item_components(args.tokens[2]) {
                return fail_cmd(res, "Invalid item component syntax or unknown component");
            }
            let iid = item::id_by_name(lower_copy96(strip_item_components(args.tokens[2])));
            if iid == item::ITEM_AIR {
                return fail_cmd(res, "Unknown item name");
            }
            let pot_id, has_pot = extract_potion_contents_id(args.tokens[2]);
            if has_pot {
                if !item::is_valid_potion_type(pot_id) {
                    return fail_cmd(res, "Unknown potion type");
                }
                let pot_canon = canonical_minecraft_id(pot_id);
                filter_pot_proto = cmdinv_resolve_potion_proto(pot_canon);
                filter_pot = true;
            }
            filter_item = true;
            filter_iid = iid;
        }
        var max_cnt: i32 = -1;
        if nargs >= 3 {
            let parsed, ok_m = parse_strict_i64(args.tokens[3]);
            if !ok_m || parsed < 0 || parsed > 2147483647 {
                return fail_cmd(res, "Invalid maxCount");
            }
            max_cnt = parsed as i32;
        }
        var total_removed: i64 = 0;
        for pidx in targets.indices {
            var remaining = max_cnt;
            for si in player::INVENTORY_SIZE {
                if max_cnt > 0 && remaining == 0 { break; }
                let st = pmgr.players[pidx].inventory[si];
                if st.item_id == item::ITEM_AIR || st.count == 0 { continue; }
                if filter_item && st.item_id != filter_iid { continue; }
                if filter_pot && st.potion_id != filter_pot_proto { continue; }
                let have: i32 = st.count;
                if max_cnt == 0 {
                    total_removed += have;
                } else if remaining < 0 || remaining >= have {
                    pmgr.players[pidx].inventory[si] = item::ItemStack {};
                    clear_slot_enchants(pmgr.players[pidx].entity_id, si);
                    total_removed += have;
                    if remaining > 0 { remaining -= have; }
                } else if remaining > 0 {
                    pmgr.players[pidx].inventory[si].count = (have - remaining) as u8;
                    total_removed += remaining;
                    remaining = 0;
                }
            }
        }
        if max_cnt != 0 && total_removed > 0 {
            res.action = CommandActionKind.GiveItem;
            set_target(res, pmgr.players[targets.indices[0]].username);
        }
        res.arg_i32 = if total_removed > 2147483647 { 2147483647 } else { total_removed as i32 };
        var buf: u8[>..] = [];
        format(buf, "Cleared ", total_removed, " item(s)");
        set_out(res, buf);
        return true;
    }

    // --- /item <replace|override|fill> entity <targets> <slot> with <item> [count] --
    if cmd == "item" {
        if !check_perm_level(sender, is_console, perms, "item", permission::OP_LEVEL_GAMEMASTER, false) { res = deny(res, "item"); return true; }
        let mode = if nargs >= 1 { lower_copy32(args.tokens[1]) } else { lower_copy32("") };
        let valid_mode = mode == "replace" || mode == "override" || mode == "fill";
        if nargs < 6 || nargs > 7 || !valid_mode || lower_copy32(args.tokens[2]) != "entity" || lower_copy32(args.tokens[5]) != "with" {
            return fail_cmd(res, "Usage: /item <replace|override|fill> entity <targets> <slot> with <item> [count]");
        }
        let targets, ok_sel = resolve_targets(pmgr, sender, args.tokens[3]);
        if !ok_sel || targets.indices.len == 0 {
            return fail_cmd(res, "Player not found");
        }
        let slot_idx, ok_slot = resolve_item_slot_name(args.tokens[4]);
        if !ok_slot {
            return fail_cmd(res, "Unknown inventory slot");
        }
        if !validate_item_components(args.tokens[6]) {
            return fail_cmd(res, "Invalid item component syntax or unknown component");
        }
        let iid = item::id_by_name(lower_copy96(strip_item_components(args.tokens[6])));
        if iid == item::ITEM_AIR {
            return fail_cmd(res, "Unknown item name");
        }
        let pot_id, has_pot = extract_potion_contents_id(args.tokens[6]);
        var pot_proto: i16 = -1;
        if has_pot {
            if !item::is_valid_potion_type(pot_id) {
                return fail_cmd(res, "Unknown potion type");
            }
            let pot_canon = canonical_minecraft_id(pot_id);
            pot_proto = cmdinv_resolve_potion_proto(pot_canon);
        }
        let max_st = cmdinv_max_stack(iid);
        var cnt: i64 = 1;
        if nargs >= 7 {
            let parsed, ok_c = parse_strict_i64(args.tokens[7]);
            if !ok_c || parsed < 1 || parsed > max_st {
                return fail_cmd(res, "Invalid item count for item max stack");
            }
            cnt = parsed;
        }
        var modified: i32 = 0;
        for pidx in targets.indices {
            let idx_slot: i64 = if slot_idx < 0 { pmgr.players[pidx].selected_slot } else { slot_idx };
            if slot_idx < 0 {
                if idx_slot < 0 || idx_slot >= player::HOTBAR_SIZE { continue; }
            } else if idx_slot < 0 || idx_slot >= player::INVENTORY_SIZE {
                continue;
            }
            if mode == "fill" {
                let cur = pmgr.players[pidx].inventory[idx_slot];
                if cur.item_id != item::ITEM_AIR && cur.count > 0 {
                    continue;
                }
            }
            pmgr.players[pidx].inventory[idx_slot] = item::ItemStack { item_id: iid, count: cnt as u8, potion_id: pot_proto };
            clear_slot_enchants(pmgr.players[pidx].entity_id, idx_slot);
            modified++;
        }
        if modified > 0 {
            res.action = CommandActionKind.GiveItem;
            set_target(res, pmgr.players[targets.indices[0]].username);
        }
        res.block_id = iid;
        res.arg_i32 = modified;
        var buf: u8[>..] = [];
        let verb: const u8[:] = if mode == "fill" { "Filled" } else if mode == "override" { "Overrode" } else { "Replaced" };
        format(buf, verb, " slot ", args.tokens[4], " on ", modified, " player(s)");
        set_out(res, buf);
        return true;
    }

    // --- /enchant <targets> <enchantment> [level] -----------------------------------
    if cmd == "enchant" {
        if !check_perm_level(sender, is_console, perms, "enchant", permission::OP_LEVEL_GAMEMASTER, false) { res = deny(res, "enchant"); return true; }
        if nargs < 2 || nargs > 3 {
            return fail_cmd(res, "Usage: /enchant <targets> <enchantment> [level]");
        }
        let targets, ok_sel = resolve_targets(pmgr, sender, args.tokens[1]);
        if !ok_sel || targets.indices.len == 0 {
            return fail_cmd(res, "No entity was found");
        }
        if args.tokens[2].len > 96 {
            return fail_cmd(res, "Unknown enchantment");
        }
        let ench_lc = lower_copy96(args.tokens[2]);
        let ench = strip_minecraft_prefix(ench_lc);
        let ench_id = enchant::id_by_name(ench);
        let max_lvl: i64 = enchant::max_level(ench_id);
        if ench_id == enchant::ENCH_NONE || max_lvl <= 0 {
            return fail_cmd(res, "Unknown enchantment");
        }
        var lvl: i64 = 1;
        if nargs >= 3 {
            let parsed, ok_l = parse_strict_i64(args.tokens[3]);
            if !ok_l || parsed < 1 || parsed > max_lvl {
                return fail_cmd(res, "Invalid enchantment level");
            }
            lvl = parsed;
        }
        var applied:      i32 = 0;
        var not_holding:  i32 = 0;
        var incompatible: i32 = 0;
        var conflict:     i32 = 0;
        for pidx in targets.indices {
            let hslot: i64 = pmgr.players[pidx].selected_slot;
            if hslot < 0 || hslot >= player::HOTBAR_SIZE {
                not_holding++;
                continue;
            }
            let held = pmgr.players[pidx].inventory[hslot];
            if held.item_id == item::ITEM_AIR || held.count == 0 {
                not_holding++;
                continue;
            }
            if !enchant::is_applicable_to_item(ench_id, held.item_id) {
                incompatible++;
                continue;
            }
            if !apply_slot_enchant(pmgr.players[pidx].entity_id, hslot, held.item_id, ench_id, lvl as u8) {
                conflict++;
                continue;
            }
            applied++;
        }
        if applied == 0 {
            if conflict > 0 {
                return fail_cmd(res, "Enchantment is incompatible with existing enchantments on target item");
            }
            if incompatible > 0 {
                return fail_cmd(res, "Target item cannot support that enchantment");
            }
            return fail_cmd(res, "Target is not holding an item");
        }
        res.arg_i32 = applied;
        var buf: u8[>..] = [];
        format(buf, "Applied enchantment minecraft:", ench, " ", lvl, " to ", applied, " entity(ies)");
        set_out(res, buf);
        return true;
    }

    // --- /spawnpoint [targets] [x y z] [angle] --------------------------------------
    if cmd == "spawnpoint" {
        if !check_perm_level(sender, is_console, perms, "spawnpoint", permission::OP_LEVEL_GAMEMASTER, false) { res = deny(res, "spawnpoint"); return true; }
        if nargs == 2 || nargs == 3 {
            return fail_cmd(res, "Usage: /spawnpoint [targets] [x y z] [angle]");
        }
        let target_tok: const u8[:] = if nargs >= 1 { args.tokens[1] } else { sender };
        let targets, ok_sel = resolve_targets(pmgr, sender, target_tok);
        if !ok_sel || targets.indices.len == 0 {
            return fail_cmd(res, "Player not found");
        }
        var sx, sy, sz = sender_pos(pmgr, sender);
        var angle: f32 = 0.0;
        if nargs >= 4 {
            let nx, ox = parse_coord_f64(args.tokens[2], sx);
            let ny, oy = parse_coord_f64(args.tokens[3], sy);
            let nz, oz = parse_coord_f64(args.tokens[4], sz);
            if !ox || !oy || !oz || !is_finite(nx) || !is_finite(ny) || !is_finite(nz) {
                return fail_cmd(res, "Invalid coordinates for /spawnpoint");
            }
            sx = nx;
            sy = ny;
            sz = nz;
        }
        if nargs >= 5 {
            let syaw, _ = sender_rot(pmgr, sender);
            let parsed_angle, ok_ang = parse_spawn_angle(args.tokens[5], syaw);
            if !ok_ang {
                return fail_cmd(res, "Invalid angle for /spawnpoint");
            }
            angle = parsed_angle;
        }
        let sdim = sender_dim(pmgr, sender);
        for pidx in targets.indices {
            pmgr.players[pidx].has_respawn_point = true;
            pmgr.players[pidx].respawn_x = sx;
            pmgr.players[pidx].respawn_y = sy;
            pmgr.players[pidx].respawn_z = sz;
            pmgr.players[pidx].respawn_dim = sdim;
            pmgr.players[pidx].respawn_angle = angle;
            pmgr.players[pidx].respawn_forced = true;
        }
        res.arg_i32 = targets.indices.len as i32;
        res.fx = sx;
        res.fy = sy;
        res.fz = sz;
        res.dim = sdim;
        var buf: u8[>..] = [];
        format(buf, "Set spawn point to ", sx, " ", sy, " ", sz, " [", angle, "] for ", targets.indices.len, " player(s)");
        set_out(res, buf);
        return true;
    }

    // --- /ride <target> <mount <vehicle>|dismount> ----------------------------------
    if cmd == "ride" {
        if !check_perm_level(sender, is_console, perms, "ride", permission::OP_LEVEL_GAMEMASTER, false) { res = deny(res, "ride"); return true; }
        if nargs < 2 {
            return fail_cmd(res, "Usage: /ride <target> <mount <vehicle>|dismount>");
        }
        let targets, ok_sel = resolve_targets(pmgr, sender, args.tokens[1]);
        if !ok_sel || targets.indices.len != 1 {
            return fail_cmd(res, "Exactly one rider entity is required");
        }
        let r_idx = targets.indices[0];
        let sub = lower_copy32(args.tokens[2]);
        if sub == "dismount" {
            if pmgr.players[r_idx].riding_entity_id < 0 {
                return fail_cmd(res, "Target is not riding any vehicle");
            }
            pmgr.players[r_idx].riding_entity_id = -1;
            res.arg_i32 = 0;
            var buf: u8[>..] = [];
            format(buf, pmgr.players[r_idx].username, " dismounted");
            set_out(res, buf);
            return true;
        }
        if sub == "mount" {
            if nargs < 3 {
                return fail_cmd(res, "Usage: /ride <target> mount <vehicle>");
            }
            let vehs, ok_v = resolve_targets(pmgr, sender, args.tokens[3]);
            if !ok_v || vehs.indices.len != 1 {
                return fail_cmd(res, "Exactly one vehicle entity is required");
            }
            let v_idx = vehs.indices[0];
            if v_idx == r_idx {
                return fail_cmd(res, "Entity cannot mount itself");
            }
            if pmgr.players[r_idx].dim != pmgr.players[v_idx].dim {
                return fail_cmd(res, "Cannot mount entity in another dimension");
            }
            let rider_eid = pmgr.players[r_idx].entity_id;
            var cur_vid = pmgr.players[v_idx].riding_entity_id;
            var hops: i64 = 0;
            while cur_vid >= 0 && hops < pmgr.players.len {
                if cur_vid == rider_eid {
                    return fail_cmd(res, "Cannot mount entity: ride cycle detected");
                }
                var next_vid: i32 = -1;
                for i in pmgr.players.len {
                    if pmgr.players[i].entity_id == cur_vid {
                        next_vid = pmgr.players[i].riding_entity_id;
                        break;
                    }
                }
                cur_vid = next_vid;
                hops++;
            }
            pmgr.players[r_idx].riding_entity_id = pmgr.players[v_idx].entity_id;
            res.arg_i32 = pmgr.players[v_idx].entity_id;
            var buf: u8[>..] = [];
            format(buf, pmgr.players[r_idx].username, " started riding ", pmgr.players[v_idx].username);
            set_out(res, buf);
            return true;
        }
        return fail_cmd(res, "Usage: /ride <target> <mount <vehicle>|dismount>");
    }

    return dispatch_player_meta(cmd, args, nargs, sender, is_console, w, pmgr, perms, res);
}

fn parse_spawn_angle(tok: const u8[:], base_yaw: f32) -> f32, bool {
    if tok.len == 0 { return 0.0, false; }
    var deg: f64 = 0.0;
    if tok[0] == '~' {
        let base64: f64 = base_yaw;
        if !is_finite(base64) { return 0.0, false; }
        if tok.len == 1 {
            deg = base64;
        } else {
            let d, ok = parse_f64(tok[1..]);
            if !ok || !is_finite(d) { return 0.0, false; }
            deg = base64 + d;
        }
    } else {
        let v, ok = parse_f64(tok);
        if !ok || !is_finite(v) { return 0.0, false; }
        deg = v;
    }
    if !is_finite(deg) { return 0.0, false; }
    return wrap_degrees_180(deg) as f32, true;
}

fn resolve_item_slot_name(raw: const u8[:]) -> i64, bool {
    if raw.len > 32 { return 0, false; }
    let s = lower_copy32(raw);
    if s == "weapon.mainhand" || s == "weapon" { return -1, true; }
    if s == "weapon.offhand" { return player::SLOT_OFFHAND, true; }
    if s == "armor.feet" { return player::SLOT_BOOTS, true; }
    if s == "armor.legs" { return player::SLOT_LEGGINGS, true; }
    if s == "armor.chest" { return player::SLOT_CHESTPLATE, true; }
    if s == "armor.head" { return player::SLOT_HELMET, true; }
    if s.len > 7 && s[..7] == "hotbar." {
        let n, ok = cmdinv_parse_slot_index(s[7..], 8);
        if ok { return n, true; }
    }
    if s.len > 10 && s[..10] == "inventory." {
        let n, ok = cmdinv_parse_slot_index(s[10..], 26);
        if ok { return 9 + n, true; }
    }
    if s.len > 10 && s[..10] == "container." {
        let n, ok = cmdinv_parse_slot_index(s[10..], 35);
        if ok { return n, true; }
    }
    return 0, false;
}

fn enchant_max_level(ench: const u8[:]) -> i64 {
    return enchant::max_level(enchant::id_by_name(ench));
}
