// Bedrock Edition Protocol 2225 AvailableCommands (0x4C) encoder.
namespace bedrock_packets;

import std;
import protocol.codec;
import protocol.bedrock_packets.constants;
import protocol.bedrock_packets.raknet;
import protocol.bedrock_packets.handshake_cmd_specs;
import gameplay.blocks;
import gameplay.item;
import command.state.registry;
import command.state.gamerule;

// Protocol 2225 AvailableCommands (0x4C, v1.26.66):
// advertises LivingWorld commands from command::registry filtered by OP level with full vanilla enums & overloads.
fn encode_available_commands_for_level(out: u8[>..]&, op_level: u8) {
    // 1. Fixed base action/keyword enum values (indices 0..59)
    let base_vals: const u8[:][60] = [
        "survival", "creative", "adventure", "spectator",     // 0..3
        "clear", "rain", "thunder",                           // 4..6
        "query", "set", "add",                                // 7..9
        "day", "noon", "night", "midnight",                   // 10..13
        "peaceful", "easy", "normal", "hard",                 // 14..17
        "on", "off", "remove", "list",                        // 18..21
        "give",                                               // 22
        "grant", "revoke",                                    // 23..24
        "everything", "only", "from", "through", "until",     // 25..29
        "take",                                               // 30
        "freeze", "unfreeze", "step", "rate", "sprint",       // 31..35
        "check", "group", "unset", "oplevel",                 // 36..39
        "replace", "keep", "destroy", "hollow", "outline",    // 40..44
        "masked", "filtered", "force", "move",                // 45..48
        "title", "subtitle", "actionbar", "reset",            // 49..52
        "structure", "biome", "poi",                          // 53..55
        "true", "false",                                      // 56..57
        "water", "lava",                                      // 58..59
    ];
    let effect_vals: const u8[:][40] = [
        "speed", "slowness", "haste", "mining_fatigue", "strength",
        "instant_health", "instant_damage", "jump_boost", "nausea", "regeneration",
        "resistance", "fire_resistance", "water_breathing", "invisibility", "blindness",
        "night_vision", "hunger", "weakness", "poison", "wither",
        "health_boost", "absorption", "saturation", "glowing", "levitation",
        "luck", "unluck", "slow_falling", "conduit_power", "dolphins_grace",
        "bad_omen", "hero_of_the_village", "darkness", "trial_omen", "raid_omen",
        "wind_charged", "weaving", "oozing", "infested", "breath_of_the_nautilus",
    ];
    let enchant_vals: const u8[:][43] = [
        "sharpness", "efficiency", "fortune", "silk_touch", "protection",
        "feather_falling", "knockback", "unbreaking", "smite", "bane_of_arthropods",
        "fire_aspect", "looting", "sweeping_edge", "fire_protection", "blast_protection",
        "projectile_protection", "thorns", "respiration", "aqua_affinity", "depth_strider",
        "power", "punch", "flame", "infinity", "mending",
        "frost_walker", "soul_speed", "swift_sneak", "binding_curse", "vanishing_curse",
        "loyalty", "impaling", "riptide", "channeling", "multishot",
        "piercing", "quick_charge", "luck_of_the_sea", "lure", "density",
        "breach", "wind_burst", "lunge",
    ];
    let entity_vals: const u8[:][56] = [
        "zombie", "skeleton", "creeper", "spider", "cave_spider", "enderman", "witch", "slime",
        "magma_cube", "blaze", "ghast", "zombie_villager", "husk", "stray", "drowned", "phantom",
        "pillager", "vindicator", "evoker", "ravager", "vex", "piglin", "piglin_brute", "hoglin",
        "zoglin", "zombified_piglin", "wither_skeleton", "guardian", "elder_guardian", "shulker",
        "silverfish", "endermite", "warden", "breeze", "bogged", "creaking",
        "cow", "pig", "sheep", "chicken", "wolf", "cat", "horse", "donkey", "mule", "llama",
        "villager", "wandering_trader", "iron_golem", "snow_golem", "bee", "fox", "rabbit",
        "allay", "happy_ghast", "copper_golem",
    ];

    var vals_buf:  u8[>..] = [];
    var val_count: u32     = 0;

    for v in base_vals {
        codec::write_string(vals_buf, v);
        val_count++;
    }
    let gr_start = val_count;
    for gi in command::GAMERULE_COUNT {
        var gr_lower: u8[>..] = [];
        let gr_name = command::gamerule_name_at(gi);
        for ci in gr_name.len {
            let ch = gr_name[ci];
            if ch >= 'A' && ch <= 'Z' {
                gr_lower.push(ch + 32);
            } else {
                gr_lower.push(ch);
            }
        }
        codec::write_string(vals_buf, gr_lower);
        val_count++;
    }
    let eff_start = val_count;
    for v in effect_vals {
        codec::write_string(vals_buf, v);
        val_count++;
    }
    let ench_start = val_count;
    for v in enchant_vals {
        codec::write_string(vals_buf, v);
        val_count++;
    }
    let ent_start = val_count;
    for v in entity_vals {
        codec::write_string(vals_buf, v);
        val_count++;
    }

    // Dynamic Item & Block enum values populated directly from the authoritative 26.3 item registry.
    var item_indices:  u32[>..] = [];
    var block_indices: u32[>..] = [];
    let air_idx = val_count;
    codec::write_string(vals_buf, "air");
    val_count++;
    let fire_idx = val_count;
    codec::write_string(vals_buf, "fire");
    val_count++;
    block_indices.push(air_idx);
    block_indices.push(58); // water
    block_indices.push(59); // lava
    block_indices.push(fire_idx);

    var tmp_name: u8[>..] = [];
    let icount = item::count();
    var item_id: i32 = 1;
    while item_id < icount {
        tmp_name.clear();
        item::append_name(item_id as u16, tmp_name);
        if tmp_name.len > 0 {
            let idx = val_count;
            if tmp_name.len > 10 && tmp_name[0] == 'm' && tmp_name[9] == ':' {
                codec::write_string(vals_buf, tmp_name[10..]);
            } else {
                codec::write_string(vals_buf, tmp_name);
            }
            val_count++;
            item_indices.push(idx);
            if item::places_block(item_id as u16) != blocks::AIR {
                block_indices.push(idx);
            }
        }
        item_id++;
    }

    var body: u8[>..] = [];
    codec::write_u32(body, val_count);
    body.append(vals_buf);
    codec::write_u32(body, 0); // ChainedSubcommandValues
    codec::write_u32(body, 0); // Suffixes

    // 27 command parameter enums matching BENUM_* constants (0..26)
    codec::write_u32(body, 27);
    let e0:  u32[4] = [0, 1, 2, 3];
    let e1:  u32[3] = [4, 5, 6];
    let e2:  u32[3] = [7, 8, 9];
    let e3:  u32[4] = [10, 11, 12, 13];
    let e4:  u32[4] = [14, 15, 16, 17];
    let e5:  u32[5] = [18, 19, 9, 20, 21];
    let e6:  u32[2] = [22, 4];
    let e7:  u32[3] = [9, 8, 7];
    let e8:  u32[2] = [23, 24];
    let e9:  u32[5] = [25, 26, 27, 28, 29];
    let e10: u32[2] = [22, 30];
    let e11: u32[6] = [7, 31, 32, 33, 34, 35];
    let e12: u32[7] = [36, 37, 8, 23, 24, 38, 39];
    let e13: u32[3] = [40, 41, 42];
    let e14: u32[5] = [40, 41, 42, 43, 44];
    let e15: u32[3] = [40, 45, 46];
    let e16: u32[3] = [16, 47, 48];
    let e17: u32[3] = [49, 50, 51];
    let e18: u32[2] = [4, 52];
    let e19: u32[3] = [53, 54, 55];
    let e20: u32[2] = [56, 57];

    write_avail_enum_u32(body, "GameMode", e0);
    write_avail_enum_u32(body, "Weather", e1);
    write_avail_enum_u32(body, "TimeAction", e2);
    write_avail_enum_u32(body, "TimePreset", e3);
    write_avail_enum_u32(body, "Difficulty", e4);
    write_avail_enum_u32(body, "WhitelistAction", e5);
    write_avail_enum_u32(body, "EffectAction", e6);
    write_avail_enum_u32(body, "XpAction", e7);
    write_avail_enum_u32(body, "AdvancementAction", e8);
    write_avail_enum_u32(body, "AdvancementMode", e9);
    write_avail_enum_u32(body, "RecipeAction", e10);
    write_avail_enum_u32(body, "TickAction", e11);
    write_avail_enum_u32(body, "PermAction", e12);
    write_avail_enum_u32(body, "BlockMode", e13);
    write_avail_enum_u32(body, "FillMode", e14);
    write_avail_enum_u32(body, "CloneMaskMode", e15);
    write_avail_enum_u32(body, "CloneMode", e16);
    write_avail_enum_u32(body, "TitleAction", e17);
    write_avail_enum_u32(body, "TitleClearAction", e18);
    write_avail_enum_u32(body, "LocateCategory", e19);
    write_avail_enum_u32(body, "Boolean", e20);
    write_avail_enum_range(body, "GameRule", gr_start, command::GAMERULE_COUNT as u32);
    write_avail_enum_range(body, "Effect", eff_start, 40);
    write_avail_enum_range(body, "Enchantment", ench_start, 43);
    write_avail_enum_range(body, "EntityType", ent_start, 56);
    write_avail_enum_u32(body, "Item", item_indices);
    write_avail_enum_u32(body, "Block", block_indices);

    codec::write_u32(body, 0); // ChainedSubcommands
    let n_cmds = command::count_for_op_level(op_level);
    codec::write_u32(body, n_cmds as u32);
    let total = command::total_spec_count();
    for i in total {
        let sp = command::spec_at(i);
        if command::spec_allowed_for_op_level(sp, op_level) {
            write_avail_cmd_spec(body, sp);
        }
    }
    codec::write_u32(body, 0); // DynamicEnums
    codec::write_u32(body, 0); // Constraints
    wrap_game_batch(out, PK_AVAILABLE_COMMANDS, body);
}

fn encode_available_commands(out: u8[>..]&) {
    encode_available_commands_for_level(out, 4);
}
