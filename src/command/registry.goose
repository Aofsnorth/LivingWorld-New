// Single-source-of-truth command metadata registry for /help, permission checks, and usage docs.
namespace command;

import std;
import gameplay.permission;
import command.parser;

struct CommandSpec {
    name:            const u8[:] = "",
    perm_node:       const u8[:] = "",
    default_allowed: bool        = false,
    optional_args:   bool        = false,
    usage:           const u8[:] = "",
    description:     const u8[:] = "",
}

const BUILTIN_SPEC_COUNT: i64 = 23;

fn spec_count() -> i64 {
    return BUILTIN_SPEC_COUNT;
}

fn spec_at(idx: i64) -> CommandSpec {
    if idx == 0 {
        return CommandSpec { name: "help", perm_node: "help", default_allowed: true, optional_args: true, usage: "/help [command]", description: "List commands or inspect usage" };
    }
    if idx == 1 {
        return CommandSpec { name: "list", perm_node: "list", default_allowed: true, optional_args: true, usage: "/list", description: "List online players" };
    }
    if idx == 2 {
        return CommandSpec { name: "lwversion", perm_node: "lwversion", default_allowed: true, optional_args: true, usage: "/lwversion", description: "Show LivingWorld protocol & build info" };
    }
    if idx == 3 {
        return CommandSpec { name: "msg", perm_node: "msg", default_allowed: true, usage: "/msg <player> <text>", description: "Send a private message (aliases: /tell, /w)" };
    }
    if idx == 4 {
        return CommandSpec { name: "me", perm_node: "me", default_allowed: true, usage: "/me <action>", description: "Broadcast an emote action" };
    }
    if idx == 5 {
        return CommandSpec { name: "say", perm_node: "say", default_allowed: true, usage: "/say <message>", description: "Broadcast a server chat message" };
    }
    if idx == 6 {
        return CommandSpec { name: "gamemode", perm_node: "gamemode", default_allowed: false, usage: "/gamemode <mode> [player|@s|@p]", description: "Change gamemode (alias: /gm)" };
    }
    if idx == 7 {
        return CommandSpec { name: "tp", perm_node: "tp", default_allowed: false, usage: "/tp [player] <target|x y z>", description: "Teleport player (alias: /teleport)" };
    }
    if idx == 8 {
        return CommandSpec { name: "give", perm_node: "give", default_allowed: false, usage: "/give [player|@s|@p] <item> [count]", description: "Give items to a player" };
    }
    if idx == 9 {
        return CommandSpec { name: "time", perm_node: "time", default_allowed: false, usage: "/time <query|set|add> [value]", description: "Query or change world time" };
    }
    if idx == 10 {
        return CommandSpec { name: "weather", perm_node: "weather", default_allowed: false, usage: "/weather <clear|rain|thunder> [sec]", description: "Change world weather" };
    }
    if idx == 11 {
        return CommandSpec { name: "summon", perm_node: "summon", default_allowed: false, usage: "/summon <mob> [x y z]", description: "Summon a mob entity" };
    }
    if idx == 12 {
        return CommandSpec { name: "setblock", perm_node: "setblock", default_allowed: false, usage: "/setblock <x> <y> <z> <block>", description: "Place a single block" };
    }
    if idx == 13 {
        return CommandSpec { name: "fill", perm_node: "fill", default_allowed: false, usage: "/fill <x1> <y1> <z1> <x2> <y2> <z2> <block>", description: "Fill a region (up to 32768 blocks)" };
    }
    if idx == 14 {
        return CommandSpec { name: "xp", perm_node: "xp", default_allowed: false, usage: "/xp <add|set|query> <player|@s|@p> [amount]", description: "Manage player XP (alias: /experience)" };
    }
    if idx == 15 {
        return CommandSpec { name: "effect", perm_node: "effect", default_allowed: false, usage: "/effect <player|@s|@p> <give|clear> ...", description: "Apply or clear status effects" };
    }
    if idx == 16 {
        return CommandSpec { name: "op", perm_node: "op", default_allowed: false, usage: "/op <player>", description: "Grant operator privileges" };
    }
    if idx == 17 {
        return CommandSpec { name: "deop", perm_node: "deop", default_allowed: false, usage: "/deop <player>", description: "Revoke operator privileges" };
    }
    if idx == 18 {
        return CommandSpec { name: "ops", perm_node: "op", default_allowed: false, optional_args: true, usage: "/ops", description: "List server operators" };
    }
    if idx == 19 {
        return CommandSpec { name: "whitelist", perm_node: "whitelist", default_allowed: false, usage: "/whitelist <on|off|add|remove|list>", description: "Manage server whitelist" };
    }
    if idx == 20 {
        return CommandSpec { name: "kick", perm_node: "kick", default_allowed: false, usage: "/kick <player> [reason]", description: "Disconnect a player" };
    }
    if idx == 21 {
        return CommandSpec { name: "perm", perm_node: "perm", default_allowed: false, usage: "/perm <allow|deny|unset|check> ...", description: "Manage RBAC permission nodes (aliases: /perms, /permission)" };
    }
    if idx == 22 {
        return CommandSpec { name: "stop", perm_node: "stop", default_allowed: false, optional_args: true, usage: "/stop", description: "Gracefully stop the server" };
    }
    return CommandSpec {};
}

fn find_spec(raw_name: const u8[:]) -> CommandSpec, bool {
    let canon = canonical_command(raw_name);
    for i in BUILTIN_SPEC_COUNT {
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
    for i in BUILTIN_SPEC_COUNT {
        let sp = spec_at(i);
        if check_perm(sender, is_console, perms, sp.perm_node, sp.default_allowed) {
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
