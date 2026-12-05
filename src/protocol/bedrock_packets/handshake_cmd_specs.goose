// Bedrock Edition Protocol 2225 AvailableCommands argument symbols, enum IDs, and per-command overload specs.
namespace bedrock_packets;

import std;
import binary;
import protocol.codec;
import command.state.registry;

// Exact Protocol 2225 (v1.26.66) CommandArgType symbols.
const BCMD_ARG_INT:      u32 = 0x100001; // CommandArgValid | CommandArgTypeInt (1)
const BCMD_ARG_FLOAT:    u32 = 0x100003; // CommandArgValid | CommandArgTypeFloat (3)
const BCMD_ARG_TARGET:   u32 = 0x100008; // CommandArgValid | CommandArgTypeTarget (8)
const BCMD_ARG_STRING:   u32 = 0x100038; // CommandArgValid | CommandArgTypeString (56)
const BCMD_ARG_BLOCKPOS: u32 = 0x100040; // CommandArgValid | CommandArgTypeBlockPosition (64)
const BCMD_ARG_POS:      u32 = 0x100041; // CommandArgValid | CommandArgTypePosition (65)
const BCMD_ARG_MESSAGE:  u32 = 0x100043; // CommandArgValid | CommandArgTypeMessage (67)
const BCMD_ARG_RAWTEXT:  u32 = 0x100046; // CommandArgValid | CommandArgTypeRawText (70)
const BCMD_ENUM_FLAG:    u32 = 0x300000; // CommandArgValid | CommandArgEnum
const BCMD_ALIASES_NONE: u32 = 0xFFFFFFFF;

const BCMD_OPT_NONE:          u8 = 0;
const BCMD_OPT_COLLAPSE_ENUM: u8 = 1; // ParamOptionCollapseEnum: show <name: EnumType> in usage bar

// Enum table indices emitted in encode_available_commands_for_level.
const BENUM_GAMEMODE:           u32 = 0;
const BENUM_WEATHER:            u32 = 1;
const BENUM_TIME_ACTION:        u32 = 2;
const BENUM_TIME_PRESET:        u32 = 3;
const BENUM_DIFFICULTY:         u32 = 4;
const BENUM_WHITELIST_ACTION:   u32 = 5;
const BENUM_EFFECT_ACTION:      u32 = 6;
const BENUM_XP_ACTION:          u32 = 7;
const BENUM_ADVANCEMENT_ACTION: u32 = 8;
const BENUM_ADVANCEMENT_MODE:   u32 = 9;
const BENUM_RECIPE_ACTION:      u32 = 10;
const BENUM_TICK_ACTION:        u32 = 11;
const BENUM_PERM_ACTION:        u32 = 12;
const BENUM_BLOCK_MODE:         u32 = 13;
const BENUM_FILL_MODE:          u32 = 14;
const BENUM_CLONE_MASK_MODE:    u32 = 15;
const BENUM_CLONE_MODE:         u32 = 16;
const BENUM_TITLE_ACTION:       u32 = 17;
const BENUM_TITLE_CLEAR:        u32 = 18;
const BENUM_LOCATE_CATEGORY:    u32 = 19;
const BENUM_BOOL:               u32 = 20;
const BENUM_GAMERULE:           u32 = 21;
const BENUM_EFFECT:             u32 = 22;
const BENUM_ENCHANTMENT:        u32 = 23;
const BENUM_ENTITY_TYPE:        u32 = 24;
const BENUM_ITEM:               u32 = 25;
const BENUM_BLOCK:              u32 = 26;

fn bcmd_enum(idx: u32) -> u32 {
    return BCMD_ENUM_FLAG | idx;
}

fn write_avail_param_opt(body: u8[>..]&, name: const u8[:], param_type: u32, optional: bool, options: u8) {
    codec::write_string(body, name);
    binary::write_u32le(body, param_type);
    body.push(if optional { 1 } else { 0 });
    body.push(options);
}

fn write_avail_param(body: u8[>..]&, name: const u8[:], param_type: u32, optional: bool) {
    write_avail_param_opt(body, name, param_type, optional, BCMD_OPT_NONE);
}

fn write_avail_enum_u32(body: u8[>..]&, type_name: const u8[:], indices: const u32[:]) {
    codec::write_string(body, type_name);
    codec::write_u32(body, indices.len as u32);
    for i in indices.len {
        // Protocol 2225 Cereal AvailableCommandsPacketEnumData.Values encodes each index as fixed u32le.
        binary::write_u32le(body, indices[i]);
    }
}

fn write_avail_enum_range(body: u8[>..]&, type_name: const u8[:], start_idx: u32, count: u32) {
    codec::write_string(body, type_name);
    codec::write_u32(body, count);
    for i in count {
        binary::write_u32le(body, start_idx + i);
    }
}

fn write_avail_cmd_header(body: u8[>..]&, sp: command::CommandSpec, overload_count: u32) {
    codec::write_string(body, sp.name);
    codec::write_string(body, sp.description);
    binary::write_u16le(body, 0); // Flags
    let op_only = !sp.default_allowed && sp.op_level > 0;
    codec::write_string(body, if op_only { "gamedirectors" } else { "any" });
    binary::write_u32le(body, BCMD_ALIASES_NONE); // AliasesOffset = none
    codec::write_u32(body, 0); // ChainedSubcommandOffsets count = 0
    codec::write_u32(body, overload_count);
}

fn write_avail_overload(body: u8[>..]&, param_count: u32) {
    body.push(0); // Chaining = false
    codec::write_u32(body, param_count);
}

fn write_avail_cmd_spec_extended(body: u8[>..]&, sp: command::CommandSpec) -> bool {
    let nm = sp.name;
    if nm == "defaultgamemode" {
        write_avail_cmd_header(body, sp, 1);
        write_avail_overload(body, 1);
        write_avail_param(body, "gameMode", bcmd_enum(BENUM_GAMEMODE), false);
        return true;
    }
    if nm == "damage" {
        write_avail_cmd_header(body, sp, 3);
        // Overload 1: /damage <target> <amount> [damageType]
        write_avail_overload(body, 3);
        write_avail_param(body, "target", BCMD_ARG_TARGET, false);
        write_avail_param(body, "amount", BCMD_ARG_FLOAT, false);
        write_avail_param(body, "damageType", BCMD_ARG_STRING, true);
        // Overload 2: /damage <target> <amount> <damageType> at <location>
        write_avail_overload(body, 5);
        write_avail_param(body, "target", BCMD_ARG_TARGET, false);
        write_avail_param(body, "amount", BCMD_ARG_FLOAT, false);
        write_avail_param(body, "damageType", BCMD_ARG_STRING, false);
        write_avail_param(body, "at", BCMD_ARG_STRING, false);
        write_avail_param(body, "location", BCMD_ARG_POS, false);
        // Overload 3: /damage <target> <amount> <damageType> by <entity> [from <cause>]
        write_avail_overload(body, 7);
        write_avail_param(body, "target", BCMD_ARG_TARGET, false);
        write_avail_param(body, "amount", BCMD_ARG_FLOAT, false);
        write_avail_param(body, "damageType", BCMD_ARG_STRING, false);
        write_avail_param(body, "by", BCMD_ARG_STRING, false);
        write_avail_param(body, "entity", BCMD_ARG_TARGET, false);
        write_avail_param(body, "from", BCMD_ARG_STRING, true);
        write_avail_param(body, "cause", BCMD_ARG_TARGET, true);
        return true;
    }
    if nm == "execute" {
        write_avail_cmd_header(body, sp, 1);
        write_avail_overload(body, 2);
        write_avail_param(body, "subcommand", BCMD_ARG_STRING, false);
        write_avail_param(body, "args", BCMD_ARG_RAWTEXT, false);
        return true;
    }
    if nm == "item" {
        write_avail_cmd_header(body, sp, 3);
        // Overload 1: /item <replace|override|fill> entity <targets> <slot> with <item> [count]
        write_avail_overload(body, 7);
        write_avail_param(body, "action", BCMD_ARG_STRING, false);
        write_avail_param(body, "targetKind", BCMD_ARG_STRING, false);
        write_avail_param(body, "targets", BCMD_ARG_TARGET, false);
        write_avail_param(body, "slot", BCMD_ARG_STRING, false);
        write_avail_param(body, "mode", BCMD_ARG_STRING, false);
        write_avail_param_opt(body, "itemName", bcmd_enum(BENUM_ITEM), false, BCMD_OPT_COLLAPSE_ENUM);
        write_avail_param(body, "count", BCMD_ARG_INT, true);
        // Overload 2: /item <replace|override|fill> block <pos> <slot> with <item> [count]
        write_avail_overload(body, 7);
        write_avail_param(body, "action", BCMD_ARG_STRING, false);
        write_avail_param(body, "targetKind", BCMD_ARG_STRING, false);
        write_avail_param(body, "pos", BCMD_ARG_BLOCKPOS, false);
        write_avail_param(body, "slot", BCMD_ARG_STRING, false);
        write_avail_param(body, "mode", BCMD_ARG_STRING, false);
        write_avail_param_opt(body, "itemName", bcmd_enum(BENUM_ITEM), false, BCMD_OPT_COLLAPSE_ENUM);
        write_avail_param(body, "count", BCMD_ARG_INT, true);
        // Overload 3: /item <action> entity <targets> <slot> <args> (from/modify variants)
        write_avail_overload(body, 5);
        write_avail_param(body, "action", BCMD_ARG_STRING, false);
        write_avail_param(body, "targetKind", BCMD_ARG_STRING, false);
        write_avail_param(body, "targets", BCMD_ARG_TARGET, false);
        write_avail_param(body, "slot", BCMD_ARG_STRING, false);
        write_avail_param(body, "args", BCMD_ARG_RAWTEXT, false);
        return true;
    }
    if nm == "ride" {
        write_avail_cmd_header(body, sp, 1);
        write_avail_overload(body, 3);
        write_avail_param(body, "target", BCMD_ARG_TARGET, false);
        write_avail_param(body, "action", BCMD_ARG_STRING, false);
        write_avail_param(body, "vehicle", BCMD_ARG_TARGET, true);
        return true;
    }
    if nm == "attribute" {
        write_avail_cmd_header(body, sp, 3);
        // Overload 1: /attribute <target> <attribute> get [scale]
        write_avail_overload(body, 4);
        write_avail_param(body, "target", BCMD_ARG_TARGET, false);
        write_avail_param(body, "attribute", BCMD_ARG_STRING, false);
        write_avail_param(body, "action", BCMD_ARG_STRING, false);
        write_avail_param(body, "scale", BCMD_ARG_FLOAT, true);
        // Overload 2: /attribute <target> <attribute> base <get|set> [value]
        write_avail_overload(body, 5);
        write_avail_param(body, "target", BCMD_ARG_TARGET, false);
        write_avail_param(body, "attribute", BCMD_ARG_STRING, false);
        write_avail_param(body, "base", BCMD_ARG_STRING, false);
        write_avail_param(body, "subaction", BCMD_ARG_STRING, false);
        write_avail_param(body, "value", BCMD_ARG_FLOAT, true);
        // Overload 3: /attribute <target> <attribute> modifier <args>
        write_avail_overload(body, 4);
        write_avail_param(body, "target", BCMD_ARG_TARGET, false);
        write_avail_param(body, "attribute", BCMD_ARG_STRING, false);
        write_avail_param(body, "modifier", BCMD_ARG_STRING, false);
        write_avail_param(body, "args", BCMD_ARG_RAWTEXT, false);
        return true;
    }
    if nm == "tag" {
        write_avail_cmd_header(body, sp, 1);
        write_avail_overload(body, 3);
        write_avail_param(body, "targets", BCMD_ARG_TARGET, false);
        write_avail_param(body, "action", BCMD_ARG_STRING, false);
        write_avail_param(body, "name", BCMD_ARG_STRING, true);
        return true;
    }
    if nm == "scoreboard" {
        write_avail_cmd_header(body, sp, 1);
        write_avail_overload(body, 3);
        write_avail_param(body, "category", BCMD_ARG_STRING, false);
        write_avail_param(body, "action", BCMD_ARG_STRING, false);
        write_avail_param(body, "args", BCMD_ARG_RAWTEXT, true);
        return true;
    }
    if nm == "team" {
        write_avail_cmd_header(body, sp, 1);
        write_avail_overload(body, 3);
        write_avail_param(body, "action", BCMD_ARG_STRING, false);
        write_avail_param(body, "team", BCMD_ARG_STRING, true);
        write_avail_param(body, "args", BCMD_ARG_RAWTEXT, true);
        return true;
    }
    if nm == "bossbar" {
        write_avail_cmd_header(body, sp, 1);
        write_avail_overload(body, 3);
        write_avail_param(body, "action", BCMD_ARG_STRING, false);
        write_avail_param(body, "id", BCMD_ARG_STRING, true);
        write_avail_param(body, "args", BCMD_ARG_RAWTEXT, true);
        return true;
    }
    if nm == "stopsound" {
        write_avail_cmd_header(body, sp, 1);
        write_avail_overload(body, 3);
        write_avail_param(body, "targets", BCMD_ARG_TARGET, false);
        write_avail_param(body, "source", BCMD_ARG_STRING, true);
        write_avail_param(body, "sound", BCMD_ARG_STRING, true);
        return true;
    }
    if nm == "worldborder" {
        write_avail_cmd_header(body, sp, 3);
        // Overload 1: /worldborder <get|set|add> [distance] [time]
        write_avail_overload(body, 3);
        write_avail_param(body, "action", BCMD_ARG_STRING, false);
        write_avail_param(body, "distance", BCMD_ARG_FLOAT, true);
        write_avail_param(body, "time", BCMD_ARG_INT, true);
        // Overload 2: /worldborder center <x> <z>
        write_avail_overload(body, 3);
        write_avail_param(body, "center", BCMD_ARG_STRING, false);
        write_avail_param(body, "x", BCMD_ARG_FLOAT, false);
        write_avail_param(body, "z", BCMD_ARG_FLOAT, false);
        // Overload 3: /worldborder <damage|warning> <option> <value>
        write_avail_overload(body, 3);
        write_avail_param(body, "category", BCMD_ARG_STRING, false);
        write_avail_param(body, "option", BCMD_ARG_STRING, false);
        write_avail_param(body, "value", BCMD_ARG_FLOAT, false);
        return true;
    }
    if nm == "data" {
        write_avail_cmd_header(body, sp, 3);
        // Overload 1: /data <get|merge|remove|modify> storage <id> [path] [value]
        write_avail_overload(body, 5);
        write_avail_param(body, "action", BCMD_ARG_STRING, false);
        write_avail_param(body, "targetKind", BCMD_ARG_STRING, false);
        write_avail_param(body, "id", BCMD_ARG_STRING, false);
        write_avail_param(body, "path", BCMD_ARG_STRING, true);
        write_avail_param(body, "value", BCMD_ARG_RAWTEXT, true);
        // Overload 2: /data <action> block <pos> [args]
        write_avail_overload(body, 4);
        write_avail_param(body, "action", BCMD_ARG_STRING, false);
        write_avail_param(body, "targetKind", BCMD_ARG_STRING, false);
        write_avail_param(body, "pos", BCMD_ARG_BLOCKPOS, false);
        write_avail_param(body, "args", BCMD_ARG_RAWTEXT, true);
        // Overload 3: /data <action> entity <target> [args]
        write_avail_overload(body, 4);
        write_avail_param(body, "action", BCMD_ARG_STRING, false);
        write_avail_param(body, "targetKind", BCMD_ARG_STRING, false);
        write_avail_param(body, "target", BCMD_ARG_TARGET, false);
        write_avail_param(body, "args", BCMD_ARG_RAWTEXT, true);
        return true;
    }
    if nm == "ban-ip" {
        write_avail_cmd_header(body, sp, 1);
        write_avail_overload(body, 2);
        write_avail_param(body, "ip", BCMD_ARG_STRING, false);
        write_avail_param(body, "reason", BCMD_ARG_MESSAGE, true);
        return true;
    }
    if nm == "pardon-ip" {
        write_avail_cmd_header(body, sp, 1);
        write_avail_overload(body, 1);
        write_avail_param(body, "ip", BCMD_ARG_STRING, false);
        return true;
    }
    if nm == "banlist" {
        write_avail_cmd_header(body, sp, 1);
        write_avail_overload(body, 1);
        write_avail_param(body, "type", BCMD_ARG_STRING, true);
        return true;
    }
    if nm == "save-all" {
        write_avail_cmd_header(body, sp, 1);
        write_avail_overload(body, 1);
        write_avail_param(body, "mode", BCMD_ARG_STRING, true);
        return true;
    }
    if nm == "perf" || nm == "jfr" {
        write_avail_cmd_header(body, sp, 1);
        write_avail_overload(body, 1);
        write_avail_param(body, "action", BCMD_ARG_STRING, false);
        return true;
    }
    if nm == "place" {
        write_avail_cmd_header(body, sp, 1);
        write_avail_overload(body, 3);
        write_avail_param(body, "kind", BCMD_ARG_STRING, false);
        write_avail_param(body, "id", BCMD_ARG_STRING, false);
        write_avail_param(body, "pos", BCMD_ARG_BLOCKPOS, true);
        return true;
    }
    if nm == "fillbiome" {
        write_avail_cmd_header(body, sp, 1);
        write_avail_overload(body, 5);
        write_avail_param(body, "from", BCMD_ARG_BLOCKPOS, false);
        write_avail_param(body, "to", BCMD_ARG_BLOCKPOS, false);
        write_avail_param(body, "biome", BCMD_ARG_STRING, false);
        write_avail_param(body, "replace", BCMD_ARG_STRING, true);
        write_avail_param(body, "filter", BCMD_ARG_STRING, true);
        return true;
    }
    if nm == "loot" {
        write_avail_cmd_header(body, sp, 3);
        // Overload 1: /loot give <players> <source> <loot_table...>
        write_avail_overload(body, 4);
        write_avail_param(body, "give", BCMD_ARG_STRING, false);
        write_avail_param(body, "players", BCMD_ARG_TARGET, false);
        write_avail_param(body, "source", BCMD_ARG_STRING, false);
        write_avail_param(body, "lootTable", BCMD_ARG_RAWTEXT, false);
        // Overload 2: /loot <spawn|insert> <pos> <source> <loot_table...>
        write_avail_overload(body, 4);
        write_avail_param(body, "target", BCMD_ARG_STRING, false);
        write_avail_param(body, "pos", BCMD_ARG_POS, false);
        write_avail_param(body, "source", BCMD_ARG_STRING, false);
        write_avail_param(body, "lootTable", BCMD_ARG_RAWTEXT, false);
        // Overload 3: /loot replace <args...>
        write_avail_overload(body, 2);
        write_avail_param(body, "target", BCMD_ARG_STRING, false);
        write_avail_param(body, "args", BCMD_ARG_RAWTEXT, false);
        return true;
    }
    if nm == "tellraw" {
        write_avail_cmd_header(body, sp, 1);
        write_avail_overload(body, 2);
        write_avail_param(body, "targets", BCMD_ARG_TARGET, false);
        write_avail_param(body, "rawJsonMessage", BCMD_ARG_RAWTEXT, false);
        return true;
    }
    if nm == "rotate" {
        write_avail_cmd_header(body, sp, 3);
        // Overload 1: /rotate <target> <yaw> <pitch>
        write_avail_overload(body, 3);
        write_avail_param(body, "target", BCMD_ARG_TARGET, false);
        write_avail_param(body, "yaw", BCMD_ARG_FLOAT, false);
        write_avail_param(body, "pitch", BCMD_ARG_FLOAT, false);
        // Overload 2: /rotate <target> facing <location>
        write_avail_overload(body, 3);
        write_avail_param(body, "target", BCMD_ARG_TARGET, false);
        write_avail_param(body, "facing", BCMD_ARG_STRING, false);
        write_avail_param(body, "location", BCMD_ARG_POS, false);
        // Overload 3: /rotate <target> facing entity <facingTarget>
        write_avail_overload(body, 4);
        write_avail_param(body, "target", BCMD_ARG_TARGET, false);
        write_avail_param(body, "facing", BCMD_ARG_STRING, false);
        write_avail_param(body, "entity", BCMD_ARG_STRING, false);
        write_avail_param(body, "facingTarget", BCMD_ARG_TARGET, false);
        return true;
    }
    if nm == "spreadplayers" {
        write_avail_cmd_header(body, sp, 2);
        // Overload 1: /spreadplayers <x> <z> <dist> <maxRange> <respectTeams> <targets>
        write_avail_overload(body, 6);
        write_avail_param(body, "x", BCMD_ARG_FLOAT, false);
        write_avail_param(body, "z", BCMD_ARG_FLOAT, false);
        write_avail_param(body, "spreadDistance", BCMD_ARG_FLOAT, false);
        write_avail_param(body, "maxRange", BCMD_ARG_FLOAT, false);
        write_avail_param(body, "respectTeams", bcmd_enum(BENUM_BOOL), false);
        write_avail_param(body, "targets", BCMD_ARG_TARGET, false);
        // Overload 2: /spreadplayers <x> <z> <dist> <maxRange> under <maxHeight> <respectTeams> <targets>
        write_avail_overload(body, 8);
        write_avail_param(body, "x", BCMD_ARG_FLOAT, false);
        write_avail_param(body, "z", BCMD_ARG_FLOAT, false);
        write_avail_param(body, "spreadDistance", BCMD_ARG_FLOAT, false);
        write_avail_param(body, "maxRange", BCMD_ARG_FLOAT, false);
        write_avail_param(body, "under", BCMD_ARG_STRING, false);
        write_avail_param(body, "maxHeight", BCMD_ARG_INT, false);
        write_avail_param(body, "respectTeams", bcmd_enum(BENUM_BOOL), false);
        write_avail_param(body, "targets", BCMD_ARG_TARGET, false);
        return true;
    }
    if nm == "spectate" {
        write_avail_cmd_header(body, sp, 1);
        write_avail_overload(body, 2);
        write_avail_param(body, "target", BCMD_ARG_TARGET, true);
        write_avail_param(body, "player", BCMD_ARG_TARGET, true);
        return true;
    }
    if nm == "trigger" {
        write_avail_cmd_header(body, sp, 1);
        write_avail_overload(body, 3);
        write_avail_param(body, "objective", BCMD_ARG_STRING, false);
        write_avail_param(body, "action", BCMD_ARG_STRING, true);
        write_avail_param(body, "value", BCMD_ARG_INT, true);
        return true;
    }
    if nm == "swing" {
        write_avail_cmd_header(body, sp, 1);
        write_avail_overload(body, 4);
        write_avail_param(body, "targets", BCMD_ARG_TARGET, false);
        write_avail_param(body, "hand", BCMD_ARG_STRING, false);
        write_avail_param(body, "duration", BCMD_ARG_INT, true);
        write_avail_param(body, "animation", BCMD_ARG_STRING, true);
        return true;
    }
    if nm == "dialog" {
        write_avail_cmd_header(body, sp, 1);
        write_avail_overload(body, 3);
        write_avail_param(body, "action", BCMD_ARG_STRING, false);
        write_avail_param(body, "targets", BCMD_ARG_TARGET, false);
        write_avail_param(body, "dialog", BCMD_ARG_STRING, true);
        return true;
    }
    if nm == "posteffect" {
        write_avail_cmd_header(body, sp, 1);
        write_avail_overload(body, 3);
        write_avail_param(body, "action", BCMD_ARG_STRING, false);
        write_avail_param(body, "targets", BCMD_ARG_TARGET, false);
        write_avail_param(body, "effect", BCMD_ARG_STRING, true);
        return true;
    }
    if nm == "waypoint" {
        write_avail_cmd_header(body, sp, 2);
        // Overload 1: /waypoint list
        write_avail_overload(body, 1);
        write_avail_param(body, "action", BCMD_ARG_STRING, false);
        // Overload 2: /waypoint modify <target> <color|style> [value...]
        write_avail_overload(body, 4);
        write_avail_param(body, "action", BCMD_ARG_STRING, false);
        write_avail_param(body, "target", BCMD_ARG_TARGET, false);
        write_avail_param(body, "property", BCMD_ARG_STRING, false);
        write_avail_param(body, "value", BCMD_ARG_RAWTEXT, true);
        return true;
    }
    if nm == "forceload" {
        write_avail_cmd_header(body, sp, 2);
        // Overload 1: /forceload <add|remove|query> [fromX] [fromZ] [toX] [toZ]
        write_avail_overload(body, 5);
        write_avail_param(body, "action", BCMD_ARG_STRING, false);
        write_avail_param(body, "fromX", BCMD_ARG_INT, true);
        write_avail_param(body, "fromZ", BCMD_ARG_INT, true);
        write_avail_param(body, "toX", BCMD_ARG_INT, true);
        write_avail_param(body, "toZ", BCMD_ARG_INT, true);
        // Overload 2: /forceload remove all
        write_avail_overload(body, 2);
        write_avail_param(body, "action", BCMD_ARG_STRING, false);
        write_avail_param(body, "all", BCMD_ARG_STRING, false);
        return true;
    }
    if nm == "random" {
        write_avail_cmd_header(body, sp, 2);
        // Overload 1: /random <value|roll> <range> [sequence]
        write_avail_overload(body, 3);
        write_avail_param(body, "action", BCMD_ARG_STRING, false);
        write_avail_param(body, "range", BCMD_ARG_STRING, false);
        write_avail_param(body, "sequence", BCMD_ARG_STRING, true);
        // Overload 2: /random reset <sequence> [seed] [includeWorldSeed] [includeSequenceId]
        write_avail_overload(body, 5);
        write_avail_param(body, "action", BCMD_ARG_STRING, false);
        write_avail_param(body, "sequence", BCMD_ARG_STRING, false);
        write_avail_param(body, "seed", BCMD_ARG_INT, true);
        write_avail_param(body, "includeWorldSeed", bcmd_enum(BENUM_BOOL), true);
        write_avail_param(body, "includeSequenceId", bcmd_enum(BENUM_BOOL), true);
        return true;
    }
    if nm == "setidletimeout" {
        write_avail_cmd_header(body, sp, 1);
        write_avail_overload(body, 1);
        write_avail_param(body, "minutes", BCMD_ARG_INT, false);
        return true;
    }
    if nm == "stopwatch" {
        write_avail_cmd_header(body, sp, 1);
        write_avail_overload(body, 3);
        write_avail_param(body, "action", BCMD_ARG_STRING, false);
        write_avail_param(body, "id", BCMD_ARG_STRING, false);
        write_avail_param(body, "scale", BCMD_ARG_FLOAT, true);
        return true;
    }
    if nm == "compute" {
        write_avail_cmd_header(body, sp, 1);
        write_avail_overload(body, 1);
        write_avail_param(body, "expression", BCMD_ARG_RAWTEXT, false);
        return true;
    }
    if nm == "return" {
        write_avail_cmd_header(body, sp, 2);
        // Overload 1: /return <value: int>
        write_avail_overload(body, 1);
        write_avail_param(body, "value", BCMD_ARG_INT, false);
        // Overload 2: /return <fail | run <command>>
        write_avail_overload(body, 2);
        write_avail_param(body, "action", BCMD_ARG_STRING, false);
        write_avail_param(body, "command", BCMD_ARG_RAWTEXT, true);
        return true;
    }
    if nm == "function" {
        write_avail_cmd_header(body, sp, 1);
        write_avail_overload(body, 2);
        write_avail_param(body, "name", BCMD_ARG_STRING, false);
        write_avail_param(body, "arguments", BCMD_ARG_RAWTEXT, true);
        return true;
    }
    if nm == "schedule" {
        write_avail_cmd_header(body, sp, 1);
        write_avail_overload(body, 4);
        write_avail_param(body, "action", BCMD_ARG_STRING, false);
        write_avail_param(body, "function", BCMD_ARG_STRING, false);
        write_avail_param(body, "time", BCMD_ARG_STRING, true);
        write_avail_param(body, "mode", BCMD_ARG_STRING, true);
        return true;
    }
    if nm == "datapack" {
        write_avail_cmd_header(body, sp, 1);
        write_avail_overload(body, 3);
        write_avail_param(body, "action", BCMD_ARG_STRING, false);
        write_avail_param(body, "name", BCMD_ARG_STRING, true);
        write_avail_param(body, "priority", BCMD_ARG_RAWTEXT, true);
        return true;
    }
    if nm == "debug" {
        write_avail_cmd_header(body, sp, 1);
        write_avail_overload(body, 2);
        write_avail_param(body, "action", BCMD_ARG_STRING, false);
        write_avail_param(body, "name", BCMD_ARG_STRING, true);
        return true;
    }
    if nm == "transfer" {
        write_avail_cmd_header(body, sp, 1);
        write_avail_overload(body, 3);
        write_avail_param(body, "hostname", BCMD_ARG_STRING, false);
        write_avail_param(body, "port", BCMD_ARG_INT, true);
        write_avail_param(body, "players", BCMD_ARG_TARGET, true);
        return true;
    }
    if nm == "fetchprofile" {
        write_avail_cmd_header(body, sp, 1);
        write_avail_overload(body, 2);
        write_avail_param(body, "kind", BCMD_ARG_STRING, false);
        write_avail_param(body, "value", BCMD_ARG_STRING, false);
        return true;
    }
    if nm == "test" {
        write_avail_cmd_header(body, sp, 1);
        write_avail_overload(body, 2);
        write_avail_param(body, "action", BCMD_ARG_STRING, false);
        write_avail_param(body, "args", BCMD_ARG_RAWTEXT, true);
        return true;
    }
    if nm == "publish" {
        write_avail_cmd_header(body, sp, 1);
        write_avail_overload(body, 3);
        write_avail_param(body, "allowCommands", bcmd_enum(BENUM_BOOL), true);
        write_avail_param(body, "gamemode", bcmd_enum(BENUM_GAMEMODE), true);
        write_avail_param(body, "port", BCMD_ARG_INT, true);
        return true;
    }
    return false;
}

fn write_avail_cmd_spec(body: u8[>..]&, sp: command::CommandSpec) {
    let nm = sp.name;
    if nm == "list" || nm == "lwversion" || nm == "ops" || nm == "seed" || nm == "stop"
        || nm == "save-on" || nm == "save-off" || nm == "reload" || nm == "version" || nm == "unpublish" {
        write_avail_cmd_header(body, sp, 1);
        body.push(0); // Chaining = false
        codec::write_u32(body, 0);
        return;
    }
    if nm == "help" {
        write_avail_cmd_header(body, sp, 1);
        body.push(0);
        codec::write_u32(body, 1);
        write_avail_param(body, "command", BCMD_ARG_STRING, true);
        return;
    }
    if nm == "msg" || nm == "tell" || nm == "w" {
        write_avail_cmd_header(body, sp, 1);
        body.push(0);
        codec::write_u32(body, 2);
        write_avail_param(body, "target", BCMD_ARG_TARGET, false);
        write_avail_param(body, "message", BCMD_ARG_MESSAGE, false);
        return;
    }
    if nm == "me" || nm == "say" || nm == "teammsg" || nm == "tm" {
        write_avail_cmd_header(body, sp, 1);
        body.push(0);
        codec::write_u32(body, 1);
        write_avail_param(body, "message", BCMD_ARG_MESSAGE, false);
        return;
    }
    if nm == "gamemode" {
        write_avail_cmd_header(body, sp, 1);
        body.push(0);
        codec::write_u32(body, 2);
        write_avail_param(body, "gameMode", bcmd_enum(BENUM_GAMEMODE), false);
        write_avail_param(body, "player", BCMD_ARG_TARGET, true);
        return;
    }
    if nm == "tp" || nm == "teleport" {
        write_avail_cmd_header(body, sp, 3);
        // Overload 1: /tp <destination: x y z>
        body.push(0);
        codec::write_u32(body, 1);
        write_avail_param(body, "destination", BCMD_ARG_POS, false);
        // Overload 2: /tp <victim: target> <destination: x y z>
        body.push(0);
        codec::write_u32(body, 2);
        write_avail_param(body, "victim", BCMD_ARG_TARGET, false);
        write_avail_param(body, "destination", BCMD_ARG_POS, false);
        // Overload 3: /tp <victim: target> <destination: target>
        body.push(0);
        codec::write_u32(body, 2);
        write_avail_param(body, "victim", BCMD_ARG_TARGET, false);
        write_avail_param(body, "destination", BCMD_ARG_TARGET, true);
        return;
    }
    if nm == "give" {
        write_avail_cmd_header(body, sp, 1);
        body.push(0);
        codec::write_u32(body, 3);
        write_avail_param(body, "player", BCMD_ARG_TARGET, false);
        write_avail_param_opt(body, "itemName", bcmd_enum(BENUM_ITEM), false, BCMD_OPT_COLLAPSE_ENUM);
        write_avail_param(body, "amount", BCMD_ARG_INT, true);
        return;
    }
    if nm == "clear" {
        write_avail_cmd_header(body, sp, 1);
        body.push(0);
        codec::write_u32(body, 3);
        write_avail_param(body, "player", BCMD_ARG_TARGET, true);
        write_avail_param_opt(body, "itemName", bcmd_enum(BENUM_ITEM), true, BCMD_OPT_COLLAPSE_ENUM);
        write_avail_param(body, "maxCount", BCMD_ARG_INT, true);
        return;
    }
    if nm == "enchant" {
        write_avail_cmd_header(body, sp, 1);
        body.push(0);
        codec::write_u32(body, 3);
        write_avail_param(body, "player", BCMD_ARG_TARGET, false);
        write_avail_param_opt(body, "enchantmentName", bcmd_enum(BENUM_ENCHANTMENT), false, BCMD_OPT_COLLAPSE_ENUM);
        write_avail_param(body, "level", BCMD_ARG_INT, true);
        return;
    }
    if nm == "time" {
        write_avail_cmd_header(body, sp, 2);
        // Overload 1: /time <query|set|add> [day|noon|night|midnight]
        body.push(0);
        codec::write_u32(body, 2);
        write_avail_param(body, "action", bcmd_enum(BENUM_TIME_ACTION), false);
        write_avail_param(body, "time", bcmd_enum(BENUM_TIME_PRESET), true);
        // Overload 2: /time <query|set|add> <amount: int>
        body.push(0);
        codec::write_u32(body, 2);
        write_avail_param(body, "action", bcmd_enum(BENUM_TIME_ACTION), false);
        write_avail_param(body, "amount", BCMD_ARG_INT, false);
        return;
    }
    if nm == "weather" {
        write_avail_cmd_header(body, sp, 1);
        body.push(0);
        codec::write_u32(body, 2);
        write_avail_param(body, "type", bcmd_enum(BENUM_WEATHER), false);
        write_avail_param(body, "duration", BCMD_ARG_INT, true);
        return;
    }
    if nm == "summon" {
        write_avail_cmd_header(body, sp, 1);
        body.push(0);
        codec::write_u32(body, 2);
        write_avail_param_opt(body, "entityType", bcmd_enum(BENUM_ENTITY_TYPE), false, BCMD_OPT_COLLAPSE_ENUM);
        write_avail_param(body, "spawnPos", BCMD_ARG_POS, true);
        return;
    }
    if nm == "setblock" {
        write_avail_cmd_header(body, sp, 1);
        body.push(0);
        codec::write_u32(body, 3);
        write_avail_param(body, "position", BCMD_ARG_BLOCKPOS, false);
        write_avail_param_opt(body, "tileName", bcmd_enum(BENUM_BLOCK), false, BCMD_OPT_COLLAPSE_ENUM);
        write_avail_param(body, "mode", bcmd_enum(BENUM_BLOCK_MODE), true);
        return;
    }
    if nm == "fill" {
        write_avail_cmd_header(body, sp, 1);
        body.push(0);
        codec::write_u32(body, 4);
        write_avail_param(body, "from", BCMD_ARG_BLOCKPOS, false);
        write_avail_param(body, "to", BCMD_ARG_BLOCKPOS, false);
        write_avail_param_opt(body, "tileName", bcmd_enum(BENUM_BLOCK), false, BCMD_OPT_COLLAPSE_ENUM);
        write_avail_param(body, "mode", bcmd_enum(BENUM_FILL_MODE), true);
        return;
    }
    if nm == "clone" {
        write_avail_cmd_header(body, sp, 1);
        body.push(0);
        codec::write_u32(body, 5);
        write_avail_param(body, "begin", BCMD_ARG_BLOCKPOS, false);
        write_avail_param(body, "end", BCMD_ARG_BLOCKPOS, false);
        write_avail_param(body, "destination", BCMD_ARG_BLOCKPOS, false);
        write_avail_param(body, "maskMode", bcmd_enum(BENUM_CLONE_MASK_MODE), true);
        write_avail_param(body, "cloneMode", bcmd_enum(BENUM_CLONE_MODE), true);
        return;
    }
    if nm == "xp" || nm == "experience" {
        write_avail_cmd_header(body, sp, 1);
        body.push(0);
        codec::write_u32(body, 3);
        write_avail_param(body, "action", bcmd_enum(BENUM_XP_ACTION), false);
        write_avail_param(body, "player", BCMD_ARG_TARGET, false);
        write_avail_param(body, "amount", BCMD_ARG_INT, true);
        return;
    }
    if nm == "effect" {
        write_avail_cmd_header(body, sp, 2);
        // Overload 1: /effect <give|clear> <player: target> [effect: Effect] [seconds: int] [amplifier: int] [hideParticles: Boolean]
        body.push(0);
        codec::write_u32(body, 6);
        write_avail_param(body, "action", bcmd_enum(BENUM_EFFECT_ACTION), false);
        write_avail_param(body, "player", BCMD_ARG_TARGET, false);
        write_avail_param_opt(body, "effect", bcmd_enum(BENUM_EFFECT), true, BCMD_OPT_COLLAPSE_ENUM);
        write_avail_param(body, "seconds", BCMD_ARG_INT, true);
        write_avail_param(body, "amplifier", BCMD_ARG_INT, true);
        write_avail_param(body, "hideParticles", bcmd_enum(BENUM_BOOL), true);
        // Overload 2 (Bedrock-native style): /effect <player: target> <effect: Effect> [seconds: int] [amplifier: int] [hideParticles: Boolean]
        body.push(0);
        codec::write_u32(body, 5);
        write_avail_param(body, "player", BCMD_ARG_TARGET, false);
        write_avail_param_opt(body, "effect", bcmd_enum(BENUM_EFFECT), false, BCMD_OPT_COLLAPSE_ENUM);
        write_avail_param(body, "seconds", BCMD_ARG_INT, true);
        write_avail_param(body, "amplifier", BCMD_ARG_INT, true);
        write_avail_param(body, "hideParticles", bcmd_enum(BENUM_BOOL), true);
        return;
    }
    if nm == "title" {
        write_avail_cmd_header(body, sp, 3);
        // Overload 1: /title <player: target> <clear|reset>
        body.push(0);
        codec::write_u32(body, 2);
        write_avail_param(body, "player", BCMD_ARG_TARGET, false);
        write_avail_param(body, "action", bcmd_enum(BENUM_TITLE_CLEAR), false);
        // Overload 2: /title <player: target> <title|subtitle|actionbar> <titleText: message>
        body.push(0);
        codec::write_u32(body, 3);
        write_avail_param(body, "player", BCMD_ARG_TARGET, false);
        write_avail_param(body, "location", bcmd_enum(BENUM_TITLE_ACTION), false);
        write_avail_param(body, "titleText", BCMD_ARG_MESSAGE, false);
        // Overload 3: /title <player: target> times <fadeIn: int> <stay: int> <fadeOut: int>
        body.push(0);
        codec::write_u32(body, 5);
        write_avail_param(body, "player", BCMD_ARG_TARGET, false);
        write_avail_param(body, "times", BCMD_ARG_STRING, false);
        write_avail_param(body, "fadeIn", BCMD_ARG_INT, false);
        write_avail_param(body, "stay", BCMD_ARG_INT, false);
        write_avail_param(body, "fadeOut", BCMD_ARG_INT, false);
        return;
    }
    if nm == "playsound" {
        write_avail_cmd_header(body, sp, 1);
        body.push(0);
        codec::write_u32(body, 6);
        write_avail_param(body, "sound", BCMD_ARG_STRING, false);
        write_avail_param(body, "player", BCMD_ARG_TARGET, true);
        write_avail_param(body, "position", BCMD_ARG_POS, true);
        write_avail_param(body, "volume", BCMD_ARG_FLOAT, true);
        write_avail_param(body, "pitch", BCMD_ARG_FLOAT, true);
        write_avail_param(body, "minimumVolume", BCMD_ARG_FLOAT, true);
        return;
    }
    if nm == "particle" {
        write_avail_cmd_header(body, sp, 1);
        body.push(0);
        codec::write_u32(body, 2);
        write_avail_param(body, "effect", BCMD_ARG_STRING, false);
        write_avail_param(body, "position", BCMD_ARG_POS, true);
        return;
    }
    if nm == "locate" {
        write_avail_cmd_header(body, sp, 1);
        body.push(0);
        codec::write_u32(body, 2);
        write_avail_param(body, "category", bcmd_enum(BENUM_LOCATE_CATEGORY), false);
        write_avail_param(body, "target", BCMD_ARG_STRING, false);
        return;
    }
    if nm == "spawnpoint" {
        write_avail_cmd_header(body, sp, 1);
        body.push(0);
        codec::write_u32(body, 2);
        write_avail_param(body, "player", BCMD_ARG_TARGET, true);
        write_avail_param(body, "spawnPos", BCMD_ARG_BLOCKPOS, true);
        return;
    }
    if nm == "setworldspawn" {
        write_avail_cmd_header(body, sp, 1);
        body.push(0);
        codec::write_u32(body, 1);
        write_avail_param(body, "spawnPoint", BCMD_ARG_BLOCKPOS, true);
        return;
    }
    if nm == "op" {
        write_avail_cmd_header(body, sp, 1);
        body.push(0);
        codec::write_u32(body, 2);
        write_avail_param(body, "player", BCMD_ARG_TARGET, false);
        write_avail_param(body, "level", BCMD_ARG_INT, true);
        return;
    }
    if nm == "deop" || nm == "pardon" {
        write_avail_cmd_header(body, sp, 1);
        body.push(0);
        codec::write_u32(body, 1);
        write_avail_param(body, "player", BCMD_ARG_TARGET, false);
        return;
    }
    if nm == "whitelist" {
        write_avail_cmd_header(body, sp, 1);
        body.push(0);
        codec::write_u32(body, 2);
        write_avail_param(body, "action", bcmd_enum(BENUM_WHITELIST_ACTION), false);
        write_avail_param(body, "player", BCMD_ARG_STRING, true);
        return;
    }
    if nm == "kick" {
        write_avail_cmd_header(body, sp, 1);
        body.push(0);
        codec::write_u32(body, 2);
        write_avail_param(body, "name", BCMD_ARG_TARGET, false);
        write_avail_param(body, "reason", BCMD_ARG_MESSAGE, true);
        return;
    }
    if nm == "ban" {
        write_avail_cmd_header(body, sp, 1);
        body.push(0);
        codec::write_u32(body, 2);
        write_avail_param(body, "player", BCMD_ARG_TARGET, false);
        write_avail_param(body, "reason", BCMD_ARG_MESSAGE, true);
        return;
    }
    if nm == "perm" {
        write_avail_cmd_header(body, sp, 1);
        body.push(0);
        codec::write_u32(body, 3);
        write_avail_param(body, "action", bcmd_enum(BENUM_PERM_ACTION), false);
        write_avail_param(body, "player", BCMD_ARG_TARGET, false);
        write_avail_param(body, "value", BCMD_ARG_RAWTEXT, false);
        return;
    }
    if nm == "gamerule" {
        write_avail_cmd_header(body, sp, 2);
        // Overload 1: /gamerule [rule: GameRule] [value: Boolean]
        body.push(0);
        codec::write_u32(body, 2);
        write_avail_param_opt(body, "rule", bcmd_enum(BENUM_GAMERULE), true, BCMD_OPT_COLLAPSE_ENUM);
        write_avail_param(body, "value", bcmd_enum(BENUM_BOOL), true);
        // Overload 2: /gamerule <rule: GameRule> <value: int>
        body.push(0);
        codec::write_u32(body, 2);
        write_avail_param_opt(body, "rule", bcmd_enum(BENUM_GAMERULE), false, BCMD_OPT_COLLAPSE_ENUM);
        write_avail_param(body, "value", BCMD_ARG_INT, false);
        return;
    }
    if nm == "kill" {
        write_avail_cmd_header(body, sp, 1);
        body.push(0);
        codec::write_u32(body, 1);
        write_avail_param(body, "target", BCMD_ARG_TARGET, true);
        return;
    }
    if nm == "difficulty" {
        write_avail_cmd_header(body, sp, 1);
        body.push(0);
        codec::write_u32(body, 1);
        write_avail_param(body, "difficulty", bcmd_enum(BENUM_DIFFICULTY), true);
        return;
    }
    if nm == "advancement" {
        write_avail_cmd_header(body, sp, 1);
        body.push(0);
        codec::write_u32(body, 4);
        write_avail_param(body, "action", bcmd_enum(BENUM_ADVANCEMENT_ACTION), false);
        write_avail_param(body, "targets", BCMD_ARG_TARGET, false);
        write_avail_param(body, "mode", bcmd_enum(BENUM_ADVANCEMENT_MODE), false);
        write_avail_param(body, "advancement", BCMD_ARG_STRING, true);
        return;
    }
    if nm == "recipe" {
        write_avail_cmd_header(body, sp, 1);
        body.push(0);
        codec::write_u32(body, 3);
        write_avail_param(body, "action", bcmd_enum(BENUM_RECIPE_ACTION), false);
        write_avail_param(body, "targets", BCMD_ARG_TARGET, false);
        write_avail_param(body, "recipe", BCMD_ARG_STRING, false);
        return;
    }
    if nm == "tick" {
        write_avail_cmd_header(body, sp, 1);
        body.push(0);
        codec::write_u32(body, 2);
        write_avail_param(body, "action", bcmd_enum(BENUM_TICK_ACTION), false);
        write_avail_param(body, "value", BCMD_ARG_STRING, true);
        return;
    }
    if write_avail_cmd_spec_extended(body, sp) {
        return;
    }
    write_avail_cmd_header(body, sp, 1);
    body.push(0);
    codec::write_u32(body, 1);
    write_avail_param(body, "args", BCMD_ARG_RAWTEXT, sp.optional_args);
}
