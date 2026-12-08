// Single-source-of-truth command metadata registry for /help, permission checks, and usage docs.
namespace command;

import std;
import gameplay.permission;
import command.parser.parser;

struct CommandSpec {
    name:            const u8[:] = "",
    perm_node:       const u8[:] = "",
    op_level:        u8          = 0,
    default_allowed: bool        = false,
    optional_args:   bool        = false,
    usage:           const u8[:] = "",
    description:     const u8[:] = "",
}

const BUILTIN_SPEC_COUNT:  i64 = 23;
const TOTAL_SPEC_COUNT:    i64 = 97;
const EXTENDED_SPEC_COUNT: i64 = 97;

fn spec_count() -> i64 {
    return BUILTIN_SPEC_COUNT;
}

fn total_spec_count() -> i64 {
    return TOTAL_SPEC_COUNT;
}

fn all_spec_count() -> i64 {
    return EXTENDED_SPEC_COUNT;
}

fn spec_allowed_for_op_level(sp: CommandSpec, op_level: u8) -> bool {
    if sp.name.len == 0 || sp.perm_node.len == 0 { return false; }
    if sp.default_allowed { return true; }
    if sp.op_level == 0 { return false; }
    return op_level >= sp.op_level;
}

fn count_for_op_level(op_level: u8) -> i64 {
    var n: i64 = 0;
    for i in TOTAL_SPEC_COUNT {
        if spec_allowed_for_op_level(spec_at(i), op_level) {
            n++;
        }
    }
    return n;
}

fn count_all_for_op_level(op_level: u8) -> i64 {
    var n: i64 = 0;
    for i in EXTENDED_SPEC_COUNT {
        if spec_allowed_for_op_level(spec_at(i), op_level) {
            n++;
        }
    }
    return n;
}

fn spec_at(idx: i64) -> CommandSpec {
    if idx == 0 {
        return CommandSpec { name: "help", perm_node: "help", op_level: 0, default_allowed: true, optional_args: true, usage: "/help [command]", description: "List commands or inspect usage" };
    }
    if idx == 1 {
        return CommandSpec { name: "list", perm_node: "list", op_level: 0, default_allowed: true, optional_args: true, usage: "/list", description: "List online players" };
    }
    if idx == 2 {
        return CommandSpec { name: "lwversion", perm_node: "lwversion", op_level: 0, default_allowed: true, optional_args: true, usage: "/lwversion", description: "Show LivingWorld protocol & build info" };
    }
    if idx == 3 {
        return CommandSpec { name: "msg", perm_node: "msg", op_level: 0, default_allowed: true, usage: "/msg <player> <text>", description: "Send a private message (aliases: /tell, /w)" };
    }
    if idx == 4 {
        return CommandSpec { name: "me", perm_node: "me", op_level: 0, default_allowed: true, usage: "/me <action>", description: "Broadcast an emote action" };
    }
    if idx == 5 {
        return CommandSpec { name: "say", perm_node: "say", op_level: 2, default_allowed: false, usage: "/say <message>", description: "Broadcast a server chat message" };
    }
    if idx == 6 {
        return CommandSpec { name: "gamemode", perm_node: "gamemode", op_level: 2, default_allowed: false, usage: "/gamemode <mode> [targets]", description: "Change gamemode (alias: /gm)" };
    }
    if idx == 7 {
        return CommandSpec { name: "tp", perm_node: "tp", op_level: 2, default_allowed: false, usage: "/tp [targets] <target|x y z>", description: "Teleport player (alias: /teleport)" };
    }
    if idx == 8 {
        return CommandSpec { name: "give", perm_node: "give", op_level: 2, default_allowed: false, usage: "/give [targets] <item> [count]", description: "Give items to a player" };
    }
    if idx == 9 {
        return CommandSpec { name: "time", perm_node: "time", op_level: 2, default_allowed: false, usage: "/time <query|set|add> [value]", description: "Query or change world time" };
    }
    if idx == 10 {
        return CommandSpec { name: "weather", perm_node: "weather", op_level: 2, default_allowed: false, usage: "/weather <clear|rain|thunder> [sec]", description: "Change world weather" };
    }
    if idx == 11 {
        return CommandSpec { name: "summon", perm_node: "summon", op_level: 2, default_allowed: false, usage: "/summon <mob> [x y z]", description: "Summon a mob entity" };
    }
    if idx == 12 {
        return CommandSpec { name: "setblock", perm_node: "setblock", op_level: 2, default_allowed: false, usage: "/setblock <x> <y> <z> <block> [replace|keep|destroy]", description: "Place a single block" };
    }
    if idx == 13 {
        return CommandSpec { name: "fill", perm_node: "fill", op_level: 2, default_allowed: false, usage: "/fill <x1> <y1> <z1> <x2> <y2> <z2> <block> [replace|keep|destroy|hollow|outline]", description: "Fill a region (up to 32768 blocks)" };
    }
    if idx == 14 {
        return CommandSpec { name: "xp", perm_node: "xp", op_level: 2, default_allowed: false, usage: "/xp <add|set|query> <targets> [amount]", description: "Manage player XP (alias: /experience)" };
    }
    if idx == 15 {
        return CommandSpec { name: "effect", perm_node: "effect", op_level: 2, default_allowed: false, usage: "/effect <give|clear> <targets> ...", description: "Apply or clear status effects" };
    }
    if idx == 16 {
        return CommandSpec { name: "op", perm_node: "op", op_level: 3, default_allowed: false, usage: "/op <player> [1..4]", description: "Grant operator privileges" };
    }
    if idx == 17 {
        return CommandSpec { name: "deop", perm_node: "deop", op_level: 3, default_allowed: false, usage: "/deop <player>", description: "Revoke operator privileges" };
    }
    if idx == 18 {
        return CommandSpec { name: "ops", perm_node: "ops", op_level: 3, default_allowed: false, optional_args: true, usage: "/ops", description: "List server operators" };
    }
    if idx == 19 {
        return CommandSpec { name: "whitelist", perm_node: "whitelist", op_level: 3, default_allowed: false, usage: "/whitelist <on|off|add|remove|list>", description: "Manage server whitelist" };
    }
    if idx == 20 {
        return CommandSpec { name: "kick", perm_node: "kick", op_level: 3, default_allowed: false, usage: "/kick <targets> [reason]", description: "Disconnect a player" };
    }
    if idx == 21 {
        return CommandSpec { name: "perm", perm_node: "perm", op_level: 3, default_allowed: false, usage: "/perm <check|group|set|grant|revoke|unset|oplevel> ...", description: "Manage RBAC permission nodes (aliases: /perms, /permission)" };
    }
    if idx == 22 {
        return CommandSpec { name: "stop", perm_node: "stop", op_level: 4, default_allowed: false, optional_args: true, usage: "/stop", description: "Gracefully stop the server" };
    }
    if idx == 23 {
        return CommandSpec { name: "gamerule", perm_node: "gamerule", op_level: 2, default_allowed: false, optional_args: true, usage: "/gamerule [rule] [value]", description: "Query or set vanilla 26.3 gamerules" };
    }
    if idx == 24 {
        return CommandSpec { name: "kill", perm_node: "kill", op_level: 2, default_allowed: false, optional_args: true, usage: "/kill [targets]", description: "Kill target players" };
    }
    if idx == 25 {
        return CommandSpec { name: "seed", perm_node: "seed", op_level: 2, default_allowed: false, optional_args: true, usage: "/seed", description: "Display world seed" };
    }
    if idx == 26 {
        return CommandSpec { name: "difficulty", perm_node: "difficulty", op_level: 2, default_allowed: false, optional_args: true, usage: "/difficulty [peaceful|easy|normal|hard]", description: "Query or change world difficulty" };
    }
    if idx == 27 {
        return CommandSpec { name: "advancement", perm_node: "advancement", op_level: 2, default_allowed: false, usage: "/advancement <grant|revoke> <targets> <everything|only|from|through|until> [advancement]", description: "Grant or revoke player advancements" };
    }
    if idx == 28 {
        return CommandSpec { name: "recipe", perm_node: "recipe", op_level: 2, default_allowed: false, usage: "/recipe <give|take> <targets> <*|recipe>", description: "Give or take recipe book entries" };
    }
    if idx == 29 {
        return CommandSpec { name: "ban", perm_node: "ban", op_level: 3, default_allowed: false, usage: "/ban <player> [reason]", description: "Ban a player from the server" };
    }
    if idx == 30 {
        return CommandSpec { name: "pardon", perm_node: "pardon", op_level: 3, default_allowed: false, usage: "/pardon <player>", description: "Unban a player from the server" };
    }
    if idx == 31 {
        return CommandSpec { name: "tick", perm_node: "tick", op_level: 3, default_allowed: false, usage: "/tick <query|freeze|unfreeze|step|rate|sprint> [args]", description: "Control server tick rate, freezing, stepping, and sprinting" };
    }
    if idx == 32 { return CommandSpec { name: "damage", perm_node: "damage", op_level: 2, default_allowed: false, usage: "/damage <target> <amount> [<damageType>] [at <location> | by <entity> [from <cause>]]", description: "Apply typed damage to a target entity" }; }
    if idx == 33 { return CommandSpec { name: "execute", perm_node: "execute", op_level: 2, default_allowed: false, usage: "/execute <as|at|positioned|rotated|facing|align|anchored|in|if|unless|store|run> ...", description: "Execute a command with modified context and conditions" }; }
    if idx == 34 { return CommandSpec { name: "clear", perm_node: "clear", op_level: 2, default_allowed: false, optional_args: true, usage: "/clear [targets] [item] [maxCount]", description: "Clear items from player inventory" }; }
    if idx == 35 { return CommandSpec { name: "item", perm_node: "item", op_level: 2, default_allowed: false, usage: "/item <replace|override|fill> entity <targets> <slot> with <item> [count]", description: "Modify items in inventory slots" }; }
    if idx == 36 { return CommandSpec { name: "enchant", perm_node: "enchant", op_level: 2, default_allowed: false, usage: "/enchant <targets> <enchantment> [level]", description: "Enchant a player's held item" }; }
    if idx == 37 { return CommandSpec { name: "spawnpoint", perm_node: "spawnpoint", op_level: 2, default_allowed: false, optional_args: true, usage: "/spawnpoint [targets] [x y z] [angle]", description: "Set a player's respawn point" }; }
    if idx == 38 { return CommandSpec { name: "ride", perm_node: "ride", op_level: 2, default_allowed: false, usage: "/ride <target> <mount <vehicle>|dismount>", description: "Mount or dismount entities" }; }
    if idx == 39 { return CommandSpec { name: "attribute", perm_node: "attribute", op_level: 2, default_allowed: false, usage: "/attribute <target> <attribute> <get|base get|base set <value>>", description: "Query or modify entity attributes" }; }
    if idx == 40 { return CommandSpec { name: "tag", perm_node: "tag", op_level: 2, default_allowed: false, usage: "/tag <targets> <add|remove|list> [name]", description: "Manage entity scoreboard tags" }; }
    if idx == 41 { return CommandSpec { name: "title", perm_node: "title", op_level: 2, default_allowed: false, usage: "/title <targets> <clear|reset|title|subtitle|actionbar|times> ...", description: "Display screen titles and actionbar text" }; }
    if idx == 42 { return CommandSpec { name: "scoreboard", perm_node: "scoreboard", op_level: 2, default_allowed: false, usage: "/scoreboard <objectives|players> ...", description: "Manage scoreboard objectives and player scores" }; }
    if idx == 43 { return CommandSpec { name: "team", perm_node: "team", op_level: 2, default_allowed: false, usage: "/team <list|add|remove|empty|join|leave|modify> ...", description: "Manage scoreboard teams" }; }
    if idx == 44 { return CommandSpec { name: "bossbar", perm_node: "bossbar", op_level: 2, default_allowed: false, usage: "/bossbar <list|add|remove|get|set> ...", description: "Manage custom bossbars" }; }
    if idx == 45 { return CommandSpec { name: "playsound", perm_node: "playsound", op_level: 2, default_allowed: false, usage: "/playsound <sound> <source> <targets> [x y z] [vol] [pitch]", description: "Play a sound to target players" }; }
    if idx == 46 { return CommandSpec { name: "stopsound", perm_node: "stopsound", op_level: 2, default_allowed: false, usage: "/stopsound <targets> [source] [sound]", description: "Stop playing sounds for target players" }; }
    if idx == 47 { return CommandSpec { name: "particle", perm_node: "particle", op_level: 2, default_allowed: false, usage: "/particle <name> [x y z] [dx dy dz] [speed] [count]", description: "Spawn particle effects" }; }
    if idx == 48 { return CommandSpec { name: "clone", perm_node: "clone", op_level: 2, default_allowed: false, usage: "/clone <x1> <y1> <z1> <x2> <y2> <z2> <dx> <dy> <dz> [replace|masked] [normal|force|move]", description: "Clone a region of blocks" }; }
    if idx == 49 { return CommandSpec { name: "worldborder", perm_node: "worldborder", op_level: 2, default_allowed: false, usage: "/worldborder <get|set|add|center|damage|warning> ...", description: "Manage the world border" }; }
    if idx == 50 { return CommandSpec { name: "setworldspawn", perm_node: "setworldspawn", op_level: 2, default_allowed: false, optional_args: true, usage: "/setworldspawn [x y z] [angle]", description: "Set the world spawn point" }; }
    if idx == 51 { return CommandSpec { name: "data", perm_node: "data", op_level: 2, default_allowed: false, usage: "/data <get|merge|modify|remove> <block|entity|storage> <target> [path] ...", description: "Read or modify block, entity, or storage NBT data" }; }
    if idx == 52 { return CommandSpec { name: "ban-ip", perm_node: "ban-ip", op_level: 3, default_allowed: false, usage: "/ban-ip <ip> [reason]", description: "Ban an IP address from the server" }; }
    if idx == 53 { return CommandSpec { name: "pardon-ip", perm_node: "pardon-ip", op_level: 3, default_allowed: false, usage: "/pardon-ip <ip>", description: "Unban an IP address from the server" }; }
    if idx == 54 { return CommandSpec { name: "banlist", perm_node: "banlist", op_level: 3, default_allowed: false, optional_args: true, usage: "/banlist [players|ips]", description: "List banned players or IP addresses" }; }
    if idx == 55 { return CommandSpec { name: "save-all", perm_node: "save-all", op_level: 4, default_allowed: false, optional_args: true, usage: "/save-all [flush]", description: "Save the server world to disk" }; }
    if idx == 56 { return CommandSpec { name: "save-on", perm_node: "save-on", op_level: 4, default_allowed: false, optional_args: true, usage: "/save-on", description: "Enable automatic world saving" }; }
    if idx == 57 { return CommandSpec { name: "save-off", perm_node: "save-off", op_level: 4, default_allowed: false, optional_args: true, usage: "/save-off", description: "Disable automatic world saving" }; }
    if idx == 58 { return CommandSpec { name: "reload", perm_node: "reload", op_level: 2, default_allowed: false, optional_args: true, usage: "/reload", description: "Reload server data and configurations" }; }
    if idx == 59 { return CommandSpec { name: "perf", perm_node: "perf", op_level: 4, default_allowed: false, usage: "/perf <start|stop>", description: "Start or stop 10-second server profiling" }; }
    if idx == 60 { return CommandSpec { name: "place", perm_node: "place", op_level: 2, default_allowed: false, usage: "/place <feature|structure|jigsaw|template> <id> [x y z]", description: "Place a feature, structure, jigsaw, or template" }; }
    if idx == 61 { return CommandSpec { name: "fillbiome", perm_node: "fillbiome", op_level: 2, default_allowed: false, usage: "/fillbiome <from> <to> <biome> [replace <filter>]", description: "Fill a region with a biome" }; }
    if idx == 62 { return CommandSpec { name: "locate", perm_node: "locate", op_level: 2, default_allowed: false, usage: "/locate <structure|biome|poi> <id>", description: "Locate the nearest structure, biome, or POI" }; }
    if idx == 63 { return CommandSpec { name: "loot", perm_node: "loot", op_level: 2, default_allowed: false, usage: "/loot <give|spawn|insert|replace> ... loot <loot_table>", description: "Drop or give items from a loot table" }; }
    if idx == 64 { return CommandSpec { name: "experience", perm_node: "xp", op_level: 2, default_allowed: false, usage: "/experience <add|set|query> <targets> [amount]", description: "Manage player XP (redirect to /xp)" }; }
    if idx == 65 { return CommandSpec { name: "teleport", perm_node: "tp", op_level: 2, default_allowed: false, usage: "/teleport [targets] <target|x y z>", description: "Teleport entities (redirect to /tp)" }; }
    if idx == 66 { return CommandSpec { name: "tell", perm_node: "msg", op_level: 0, default_allowed: true, usage: "/tell <targets> <message>", description: "Send a private message (redirect to /msg)" }; }
    if idx == 67 { return CommandSpec { name: "w", perm_node: "msg", op_level: 0, default_allowed: true, usage: "/w <targets> <message>", description: "Send a private whisper (redirect to /msg)" }; }
    if idx == 68 { return CommandSpec { name: "teammsg", perm_node: "teammsg", op_level: 0, default_allowed: true, usage: "/teammsg <message>", description: "Send a message to all players on your team" }; }
    if idx == 69 { return CommandSpec { name: "tm", perm_node: "teammsg", op_level: 0, default_allowed: true, usage: "/tm <message>", description: "Send a team message (redirect to /teammsg)" }; }
    if idx == 70 { return CommandSpec { name: "tellraw", perm_node: "tellraw", op_level: 2, default_allowed: false, usage: "/tellraw <targets> <message>", description: "Display a JSON text component message to players" }; }
    if idx == 71 { return CommandSpec { name: "rotate", perm_node: "rotate", op_level: 2, default_allowed: false, usage: "/rotate <target> (<yaw> <pitch> | facing <pos|entity>)", description: "Rotate an entity to specific angles or target" }; }
    if idx == 72 { return CommandSpec { name: "spreadplayers", perm_node: "spreadplayers", op_level: 2, default_allowed: false, usage: "/spreadplayers <x> <z> <dist> <maxRange> [under <y>] <respectTeams> <targets>", description: "Spread entities randomly across an area" }; }
    if idx == 73 { return CommandSpec { name: "spectate", perm_node: "spectate", op_level: 2, default_allowed: false, optional_args: true, usage: "/spectate [<target> [<player>]]", description: "Make a spectator follow a target entity" }; }
    if idx == 74 { return CommandSpec { name: "trigger", perm_node: "trigger", op_level: 0, default_allowed: true, usage: "/trigger <objective> [add <val> | set <val>]", description: "Modify a trigger-type scoreboard objective" }; }
    if idx == 75 { return CommandSpec { name: "swing", perm_node: "swing", op_level: 2, default_allowed: false, usage: "/swing <targets> <mainhand|offhand> [duration] [animation]", description: "Trigger arm swing animation for entities" }; }
    if idx == 76 { return CommandSpec { name: "dialog", perm_node: "dialog", op_level: 2, default_allowed: false, usage: "/dialog <show <targets> <dialog> | clear <targets>>", description: "Show or clear a client dialog screen" }; }
    if idx == 77 { return CommandSpec { name: "posteffect", perm_node: "posteffect", op_level: 2, default_allowed: false, usage: "/posteffect <set <targets> <effect> | clear <targets>>", description: "Apply or clear a post-processing shader effect" }; }
    if idx == 78 { return CommandSpec { name: "waypoint", perm_node: "waypoint", op_level: 2, default_allowed: false, usage: "/waypoint <list | modify <target> <color|style> ...>", description: "List or modify entity locator waypoints" }; }
    if idx == 79 { return CommandSpec { name: "forceload", perm_node: "forceload", op_level: 2, default_allowed: false, usage: "/forceload <add|remove|query> [args]", description: "Force chunks to remain loaded" }; }
    if idx == 80 { return CommandSpec { name: "random", perm_node: "random", op_level: 2, default_allowed: false, usage: "/random <value|roll|reset> <range|sequence> [args]", description: "Generate or reset deterministic random numbers" }; }
    if idx == 81 { return CommandSpec { name: "defaultgamemode", perm_node: "defaultgamemode", op_level: 2, default_allowed: false, usage: "/defaultgamemode <survival|creative|adventure|spectator>", description: "Set the default gamemode for new players" }; }
    if idx == 82 { return CommandSpec { name: "setidletimeout", perm_node: "setidletimeout", op_level: 3, default_allowed: false, usage: "/setidletimeout <minutes>", description: "Set idle kick timeout in minutes" }; }
    if idx == 83 { return CommandSpec { name: "version", perm_node: "version", op_level: 2, default_allowed: false, optional_args: true, usage: "/version", description: "Display Minecraft Java 26.3 server version metadata" }; }
    if idx == 84 { return CommandSpec { name: "stopwatch", perm_node: "stopwatch", op_level: 2, default_allowed: false, usage: "/stopwatch <create|query|restart|remove> <id> [scale]", description: "Create, query, restart, or remove named stopwatches" }; }
    if idx == 85 { return CommandSpec { name: "compute", perm_node: "compute", op_level: 2, default_allowed: false, usage: "/compute <expression>", description: "Evaluate an arithmetic expression" }; }
    if idx == 86 { return CommandSpec { name: "return", perm_node: "return", op_level: 2, default_allowed: false, usage: "/return (<value> | fail | run <command>)", description: "Control command execution return value" }; }
    if idx == 87 { return CommandSpec { name: "function", perm_node: "function", op_level: 2, default_allowed: false, usage: "/function <name> [with ...]", description: "Run a registered datapack function" }; }
    if idx == 88 { return CommandSpec { name: "schedule", perm_node: "schedule", op_level: 2, default_allowed: false, usage: "/schedule <function <id> <time> [append|replace] | clear <id>>", description: "Delay or cancel execution of a function" }; }
    if idx == 89 { return CommandSpec { name: "datapack", perm_node: "datapack", op_level: 2, default_allowed: false, usage: "/datapack <list|enable|disable> [args]", description: "List, enable, or disable server data packs" }; }
    if idx == 90 { return CommandSpec { name: "debug", perm_node: "debug", op_level: 3, default_allowed: false, usage: "/debug <start|stop|function <name>>", description: "Start or stop debug profiling" }; }
    if idx == 91 { return CommandSpec { name: "jfr", perm_node: "jfr", op_level: 4, default_allowed: false, usage: "/jfr <start|stop>", description: "Start or stop JFR profiling" }; }
    if idx == 92 { return CommandSpec { name: "transfer", perm_node: "transfer", op_level: 3, default_allowed: false, usage: "/transfer <hostname> [port] [players]", description: "Transfer players to another server" }; }
    if idx == 93 { return CommandSpec { name: "fetchprofile", perm_node: "fetchprofile", op_level: 2, default_allowed: false, usage: "/fetchprofile <name <username> | id <uuid>>", description: "Look up a player profile by name or UUID" }; }
    if idx == 94 { return CommandSpec { name: "test", perm_node: "test", op_level: 2, default_allowed: false, usage: "/test <verify|run|runall|clearall|pos|stop>", description: "Run or manage GameTest suites" }; }
    if idx == 95 { return CommandSpec { name: "publish", perm_node: "publish", op_level: 4, default_allowed: false, optional_args: true, usage: "/publish [allowCommands] [gamemode] [port]", description: "Open local game to LAN" }; }
    if idx == 96 { return CommandSpec { name: "unpublish", perm_node: "unpublish", op_level: 4, default_allowed: false, optional_args: true, usage: "/unpublish", description: "Close local LAN game" }; }
    return CommandSpec {};
}

fn find_spec(raw_name: const u8[:]) -> CommandSpec, bool {
    let canon = canonical_command(raw_name);
    for i in EXTENDED_SPEC_COUNT {
        let sp = spec_at(i);
        if sp.name == canon { return sp, true; }
    }
    return CommandSpec {}, false;
}

// Dynamically build the /help command listing filtered by the sender's permissions.
fn format_help_list(
    sender:     const u8[:],
    is_console: bool,
    perms:      permission::Engine&,
    out:        u8[>..]&,
) {
    out.clear();
    out.append("Commands:");
    for i in EXTENDED_SPEC_COUNT {
        let sp = spec_at(i);
        if check_perm_level(sender, is_console, perms, sp.perm_node, sp.op_level, sp.default_allowed) {
            out.append(" /");
            out.append(sp.name);
        }
    }
}

fn format_help_detail(raw_name: const u8[:], out: u8[>..]&) -> bool {
    let sp, ok = find_spec(raw_name);
    if !ok { return false; }
    out.clear();
    format(out, sp.usage, " — ", sp.description);
    return true;
}

fn format_help_detail_for_sender(
    sender:     const u8[:],
    is_console: bool,
    perms:      permission::Engine&,
    raw_name:   const u8[:],
    out:        u8[>..]&,
) -> bool {
    let sp, ok = find_spec(raw_name);
    if !ok { return false; }
    if !check_perm_level(sender, is_console, perms, sp.perm_node, sp.op_level, sp.default_allowed) {
        return false;
    }
    out.clear();
    format(out, sp.usage, " — ", sp.description);
    return true;
}
