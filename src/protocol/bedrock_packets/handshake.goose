// Bedrock Edition Protocol 2225 StartGame, ItemRegistry, commands, abilities, and initial player state codecs.
namespace bedrock_packets;

import std;
import binary;
import protocol.codec;
import protocol.blockconv;
import protocol.bedrock_packets.constants;
import protocol.bedrock_packets.raknet;
import command.registry;

// NetworkLittleEndian NBT compound for JigsawStructureData (ID 313) with 4 required empty lists.
fn encode_jigsaw_structure_data(out: u8[>..]&) {
    var body: u8[>..] = [];
    body.push(10); // TAG_Compound
    body.push(0);  // empty root name (VarUInt 0)
    let keys: const u8[:][4] = ["processors", "template_pools", "jigsaws", "structure_sets"];
    for k in keys {
        body.push(9); // TAG_List
        codec::write_string(body, k);
        body.push(10); // element type = TAG_Compound
        codec::write_zigzag32(body, 0); // list length = 0
    }
    body.push(0); // TAG_End
    wrap_game_batch(out, PK_JIGSAW_STRUCTURE_DATA, body);
}

// Empty VoxelShapes (ID 337) required before StartGame in 26.66.
fn encode_voxel_shapes(out: u8[>..]&) {
    var body: u8[>..] = [];
    codec::write_u32(body, 0); // Shapes
    codec::write_u32(body, 0); // NameMap
    binary::write_u16le(body, 0); // CustomShapeCount
    wrap_game_batch(out, PK_VOXEL_SHAPES, body);
}

// Baked 26.66 ItemRegistry (ID 162, 2,076 vanilla items) required right after StartGame.
fn encode_item_registry(out: u8[>..]&) {
    var body: u8[>..] = [];
    blockconv::append_item_registry(body);
    wrap_game_batch(out, PK_ITEM_REGISTRY, body);
}

fn encode_chunk_radius_updated(out: u8[>..]&, radius: i32) {
    var body: u8[>..] = [];
    codec::write_zigzag32(body, radius);
    wrap_game_batch(out, PK_CHUNK_RADIUS_UPDATED, body);
}

fn encode_network_chunk_publisher_update(out: u8[>..]&, x: i32, y: i32, z: i32, radius_blocks: u32) {
    var body: u8[>..] = [];
    codec::write_zigzag32(body, x);
    codec::write_zigzag32(body, y);
    codec::write_zigzag32(body, z);
    codec::write_u32(body, radius_blocks);
    binary::write_u32le(body, 0); // SavedChunks count = 0
    wrap_game_batch(out, PK_NET_CHUNK_PUBLISHER_UPDATE, body);
}

// Protocol 2225 (26.66) StartGame packet wire layout (bedrock-protocol-docs v1.26.66 / gophertunnel v1.63.0).
fn encode_start_game_with_weather(
    out:             u8[>..]&,
    entity_id:       i64,
    gamemode:        i32,
    x:               f32,
    y:               f32,
    z:               f32,
    seed:            i64,
    level_name:      const u8[:],
    rain_level:      f32,
    lightning_level: f32,
) {
    var body: u8[>..] = [];
    codec::write_zigzag64(body, entity_id);       // EntityUniqueID (Varint64)
    codec::write_i64(body, entity_id);            // EntityRuntimeID (Varuint64)
    codec::write_zigzag32(body, gamemode);        // PlayerGameMode
    binary::write_f32le(body, x);                 // PlayerPosition.X
    binary::write_f32le(body, y);                 // PlayerPosition.Y
    binary::write_f32le(body, z);                 // PlayerPosition.Z
    binary::write_f32le(body, 0.0);               // Pitch
    binary::write_f32le(body, 0.0);               // Yaw
    binary::write_i64le(body, seed);              // WorldSeed (int64 LE)
    binary::write_i16le(body, 0);                 // SpawnBiomeType
    codec::write_string(body, "plains");          // UserDefinedBiomeName
    codec::write_zigzag32(body, 0);               // Dimension = Overworld
    codec::write_zigzag32(body, 1);               // Generator = Overworld
    codec::write_zigzag32(body, gamemode);        // WorldGameMode
    body.push(0);                                 // Hardcore = false
    codec::write_zigzag32(body, 2);               // Difficulty = normal
    // WorldSpawn BlockPos (3x Varint32)
    codec::write_zigzag32(body, x as i32);
    codec::write_zigzag32(body, y as i32);
    codec::write_zigzag32(body, z as i32);
    body.push(1);                                 // AchievementsDisabled = true (matches gophertunnel)
    codec::write_zigzag32(body, 0);               // EditorWorldType = 0
    body.push(0);                                 // CreatedInEditor = false
    body.push(0);                                 // ExportedFromEditor = false
    codec::write_zigzag32(body, 0);               // EditorLevelMigrationVersion = 0 (Legacy, int8 Compression)
    codec::write_zigzag32(body, -1);              // DayCycleLockTime = -1 (unlocked daylight cycle)
    codec::write_u32(body, 0);                    // EducationEditionOffer = 0
    body.push(1);                                 // EducationFeaturesEnabled = true (matches gophertunnel)
    codec::write_string(body, "");                // EducationProductID
    binary::write_f32le(body, rain_level);        // RainLevel
    binary::write_f32le(body, lightning_level);   // LightningLevel
    body.push(0);                                 // ConfirmedPlatformLockedContent
    body.push(1);                                 // MultiPlayerGame = true
    body.push(1);                                 // LANBroadcastEnabled = true
    codec::write_zigzag32(body, 0);               // XBLBroadcastMode = None (matches LivingWorld Go)
    codec::write_zigzag32(body, 0);               // PlatformBroadcastMode = None (matches LivingWorld Go)
    body.push(1);                                 // CommandsEnabled = true
    body.push(0);                                 // TexturePackRequired = false
    codec::write_u32(body, 0);                    // GameRules count = 0
    binary::write_u32le(body, 0);                 // Experiments (uint32 count = 0)
    body.push(0);                                 // ExperimentsPreviouslyToggled
    body.push(0);                                 // BonusChestEnabled
    body.push(0);                                 // StartWithMapEnabled
    codec::write_zigzag32(body, 2);               // PlayerPermissions = Operator (2, int8 Compression per LevelSettings.json)
    binary::write_i32le(body, 4);                 // ServerChunkTickRadius
    body.push(0);                                 // HasLockedBehaviourPack
    body.push(0);                                 // HasLockedTexturePack
    body.push(0);                                 // FromLockedWorldTemplate
    body.push(0);                                 // MSAGamerTagsOnly
    body.push(0);                                 // FromWorldTemplate
    body.push(0);                                 // WorldTemplateSettingsLocked
    body.push(0);                                 // OnlySpawnV1Villagers
    body.push(0);                                 // PersonaDisabled
    body.push(0);                                 // CustomSkinsDisabled
    body.push(0);                                 // EmoteChatMuted
    codec::write_string(body, "1.26.66");         // BaseGameVersion (3-part wire SemVersion for Protocol 2225 / 26.66)
    binary::write_i32le(body, 0);                 // LimitedWorldWidth
    binary::write_i32le(body, 0);                 // LimitedWorldDepth
    body.push(0);                                 // NewNether
    codec::write_string(body, "");                // EducationSharedResourceURI.ButtonName
    codec::write_string(body, "");                // EducationSharedResourceURI.LinkURI
    body.push(0);                                 // ForceExperimentalGameplay (Optional = absent)
    body.push(0);                                 // ChatRestrictionLevel = None
    body.push(0);                                 // DisablePlayerInteractions
    codec::write_zigzag32(body, 0);               // ServerEditorConnectionPolicy
    body.push(0);                                 // AllowAnonymousBlockDropsInEditorWorlds
    codec::write_string(body, "livingworld");     // LevelID
    codec::write_string(body, level_name);        // WorldName
    codec::write_string(body, "");                // TemplateContentIdentity
    body.push(0);                                 // Trial = false
    // PlayerMovementSettings: RewindHistorySize (Varint32) + ServerAuthoritativeBlockBreaking (bool)
    codec::write_zigzag32(body, 0);
    body.push(1);
    binary::write_i64le(body, 1000);              // Time (int64 LE)
    codec::write_zigzag32(body, 0);               // EnchantmentSeed
    blockconv::append_custom_blocks(body);        // Baked 98 data-driven blocks (Protocol 2225)
    codec::write_string(body, "00000000-0000-0000-0000-000000000000"); // MultiPlayerCorrelationID
    body.push(1);                                 // ServerAuthoritativeInventory = true
    codec::write_string(body, "1.26.66");         // GameVersion (3-part wire SemVersion for Protocol 2225 / 26.66)
    // PropertyData: empty NetworkLittleEndian NBT compound
    body.push(10);
    body.push(0);
    body.push(0);
    binary::write_u64le(body, 0);                 // ServerBlockStateChecksum
    for _ in 16 { body.push(0); }                 // WorldTemplateID (UUID)
    body.push(0);                                 // ClientSideGeneration = false
    body.push(0);                                 // UseBlockNetworkIDHashes = false
    body.push(0);                                 // ServerAuthoritativeSound = false
    body.push(0);                                 // ServerJoinInformation (Optional = absent)
    codec::write_string(body, "");                // ServerID
    codec::write_string(body, "");                // ScenarioID
    codec::write_string(body, "");                // WorldID
    codec::write_string(body, "");                // OwnerID
    wrap_game_batch(out, PK_START_GAME, body);
}

fn encode_start_game(
    out:        u8[>..]&,
    entity_id:  i64,
    gamemode:   i32,
    x:          f32,
    y:          f32,
    z:          f32,
    seed:       i64,
    level_name: const u8[:],
) {
    encode_start_game_with_weather(out, entity_id, gamemode, x, y, z, seed, level_name, 0.0, 0.0);
}

fn encode_set_local_player_init(out: u8[>..]&, runtime_id: u64) {
    var body: u8[>..] = [];
    codec::write_i64(body, runtime_id as! i64);
    wrap_game_batch(out, PK_SET_LOCAL_PLAYER_INIT, body);
}

fn encode_creative_content_empty(out: u8[>..]&) {
    var body: u8[>..] = [];
    codec::write_u32(body, 0); // Groups count = 0
    codec::write_u32(body, 0); // Items count = 0
    wrap_game_batch(out, PK_CREATIVE_CONTENT, body);
}

fn encode_set_commands_enabled(out: u8[>..]&, enabled: bool) {
    var body: u8[>..] = [];
    body.push(if enabled { 1 } else { 0 });
    wrap_game_batch(out, PK_SET_COMMANDS_ENABLED, body);
}

const BCMD_ARG_INT:     u32 = 0x100001; // CommandArgValid | CommandArgTypeInt (1)
const BCMD_ARG_RAWTEXT: u32 = 0x100046; // CommandArgValid | CommandArgTypeRawText (70)

fn bcmd_enum(idx: u32) -> u32 {
    return 0x300000 | idx; // CommandArgValid | CommandArgEnum | enum_index
}

fn write_avail_param(body: u8[>..]&, name: const u8[:], param_type: u32, optional: bool) {
    codec::write_string(body, name);
    binary::write_u32le(body, param_type);
    body.push(if optional { 1 } else { 0 });
    body.push(0); // Options = 0
}

fn write_avail_enum(body: u8[>..]&, type_name: const u8[:], indices: const u8[:]) {
    codec::write_string(body, type_name);
    codec::write_u32(body, indices.len as u32);
    for i in indices.len {
        // Protocol 880+ / 2225 Cereal AvailableCommandsPacketEnumData.Values encodes each index as fixed u32le.
        binary::write_u32le(body, indices[i]);
    }
}

fn write_avail_cmd_header(body: u8[>..]&, sp: command::CommandSpec, overload_count: u32) {
    codec::write_string(body, sp.name);
    codec::write_string(body, sp.description);
    binary::write_u16le(body, 0); // Flags
    let op_only = !sp.default_allowed && sp.op_level > 0;
    codec::write_string(body, if op_only { "gamedirectors" } else { "any" });
    binary::write_u32le(body, 0xFFFFFFFF); // AliasesOffset = none
    codec::write_u32(body, 0); // ChainedSubcommandOffsets count = 0
    codec::write_u32(body, overload_count);
}

fn write_avail_cmd_spec(body: u8[>..]&, sp: command::CommandSpec) {
    let nm = sp.name;
    if nm == "list" || nm == "lwversion" || nm == "ops" || nm == "seed" || nm == "stop" {
        write_avail_cmd_header(body, sp, 1);
        body.push(0); // Chaining = false
        codec::write_u32(body, 0);
        return;
    }
    if nm == "help" {
        write_avail_cmd_header(body, sp, 1);
        body.push(0);
        codec::write_u32(body, 1);
        write_avail_param(body, "command", BCMD_ARG_RAWTEXT, true);
        return;
    }
    if nm == "msg" {
        write_avail_cmd_header(body, sp, 1);
        body.push(0);
        codec::write_u32(body, 2);
        write_avail_param(body, "player", BCMD_ARG_RAWTEXT, false);
        write_avail_param(body, "message", BCMD_ARG_RAWTEXT, false);
        return;
    }
    if nm == "me" {
        write_avail_cmd_header(body, sp, 1);
        body.push(0);
        codec::write_u32(body, 1);
        write_avail_param(body, "action", BCMD_ARG_RAWTEXT, false);
        return;
    }
    if nm == "say" {
        write_avail_cmd_header(body, sp, 1);
        body.push(0);
        codec::write_u32(body, 1);
        write_avail_param(body, "message", BCMD_ARG_RAWTEXT, false);
        return;
    }
    if nm == "gamemode" {
        write_avail_cmd_header(body, sp, 1);
        body.push(0);
        codec::write_u32(body, 2);
        write_avail_param(body, "gameMode", bcmd_enum(0), false);
        write_avail_param(body, "targets", BCMD_ARG_RAWTEXT, true);
        return;
    }
    if nm == "tp" {
        write_avail_cmd_header(body, sp, 1);
        body.push(0);
        codec::write_u32(body, 2);
        write_avail_param(body, "target", BCMD_ARG_RAWTEXT, false);
        write_avail_param(body, "destination", BCMD_ARG_RAWTEXT, true);
        return;
    }
    if nm == "give" {
        write_avail_cmd_header(body, sp, 1);
        body.push(0);
        codec::write_u32(body, 3);
        write_avail_param(body, "targets", BCMD_ARG_RAWTEXT, false);
        write_avail_param(body, "item", BCMD_ARG_RAWTEXT, false);
        write_avail_param(body, "count", BCMD_ARG_INT, true);
        return;
    }
    if nm == "time" {
        write_avail_cmd_header(body, sp, 2);
        // Overload 1: /time <query|set|add> [day|noon|night|midnight]
        body.push(0);
        codec::write_u32(body, 2);
        write_avail_param(body, "action", bcmd_enum(2), false);
        write_avail_param(body, "preset", bcmd_enum(3), true);
        // Overload 2: /time <query|set|add> <amount>
        body.push(0);
        codec::write_u32(body, 2);
        write_avail_param(body, "action", bcmd_enum(2), false);
        write_avail_param(body, "amount", BCMD_ARG_INT, false);
        return;
    }
    if nm == "weather" {
        write_avail_cmd_header(body, sp, 1);
        body.push(0);
        codec::write_u32(body, 2);
        write_avail_param(body, "type", bcmd_enum(1), false);
        write_avail_param(body, "duration", BCMD_ARG_INT, true);
        return;
    }
    if nm == "summon" {
        write_avail_cmd_header(body, sp, 1);
        body.push(0);
        codec::write_u32(body, 2);
        write_avail_param(body, "entity", BCMD_ARG_RAWTEXT, false);
        write_avail_param(body, "pos", BCMD_ARG_RAWTEXT, true);
        return;
    }
    if nm == "setblock" {
        write_avail_cmd_header(body, sp, 1);
        body.push(0);
        codec::write_u32(body, 5);
        write_avail_param(body, "x", BCMD_ARG_RAWTEXT, false);
        write_avail_param(body, "y", BCMD_ARG_RAWTEXT, false);
        write_avail_param(body, "z", BCMD_ARG_RAWTEXT, false);
        write_avail_param(body, "block", BCMD_ARG_RAWTEXT, false);
        write_avail_param(body, "mode", bcmd_enum(13), true);
        return;
    }
    if nm == "fill" {
        write_avail_cmd_header(body, sp, 1);
        body.push(0);
        codec::write_u32(body, 8);
        write_avail_param(body, "x1", BCMD_ARG_RAWTEXT, false);
        write_avail_param(body, "y1", BCMD_ARG_RAWTEXT, false);
        write_avail_param(body, "z1", BCMD_ARG_RAWTEXT, false);
        write_avail_param(body, "x2", BCMD_ARG_RAWTEXT, false);
        write_avail_param(body, "y2", BCMD_ARG_RAWTEXT, false);
        write_avail_param(body, "z2", BCMD_ARG_RAWTEXT, false);
        write_avail_param(body, "block", BCMD_ARG_RAWTEXT, false);
        write_avail_param(body, "mode", bcmd_enum(14), true);
        return;
    }
    if nm == "xp" {
        write_avail_cmd_header(body, sp, 1);
        body.push(0);
        codec::write_u32(body, 3);
        write_avail_param(body, "action", bcmd_enum(7), false);
        write_avail_param(body, "targets", BCMD_ARG_RAWTEXT, false);
        write_avail_param(body, "amount", BCMD_ARG_RAWTEXT, true);
        return;
    }
    if nm == "effect" {
        write_avail_cmd_header(body, sp, 1);
        body.push(0);
        codec::write_u32(body, 4);
        write_avail_param(body, "action", bcmd_enum(6), false);
        write_avail_param(body, "targets", BCMD_ARG_RAWTEXT, false);
        write_avail_param(body, "effect", BCMD_ARG_RAWTEXT, true);
        write_avail_param(body, "seconds", BCMD_ARG_INT, true);
        return;
    }
    if nm == "op" {
        write_avail_cmd_header(body, sp, 1);
        body.push(0);
        codec::write_u32(body, 2);
        write_avail_param(body, "player", BCMD_ARG_RAWTEXT, false);
        write_avail_param(body, "level", BCMD_ARG_INT, true);
        return;
    }
    if nm == "deop" || nm == "pardon" {
        write_avail_cmd_header(body, sp, 1);
        body.push(0);
        codec::write_u32(body, 1);
        write_avail_param(body, "player", BCMD_ARG_RAWTEXT, false);
        return;
    }
    if nm == "whitelist" {
        write_avail_cmd_header(body, sp, 1);
        body.push(0);
        codec::write_u32(body, 2);
        write_avail_param(body, "action", bcmd_enum(5), false);
        write_avail_param(body, "player", BCMD_ARG_RAWTEXT, true);
        return;
    }
    if nm == "kick" {
        write_avail_cmd_header(body, sp, 1);
        body.push(0);
        codec::write_u32(body, 2);
        write_avail_param(body, "targets", BCMD_ARG_RAWTEXT, false);
        write_avail_param(body, "reason", BCMD_ARG_RAWTEXT, true);
        return;
    }
    if nm == "ban" {
        write_avail_cmd_header(body, sp, 1);
        body.push(0);
        codec::write_u32(body, 2);
        write_avail_param(body, "player", BCMD_ARG_RAWTEXT, false);
        write_avail_param(body, "reason", BCMD_ARG_RAWTEXT, true);
        return;
    }
    if nm == "perm" {
        write_avail_cmd_header(body, sp, 1);
        body.push(0);
        codec::write_u32(body, 3);
        write_avail_param(body, "action", bcmd_enum(12), false);
        write_avail_param(body, "player", BCMD_ARG_RAWTEXT, false);
        write_avail_param(body, "value", BCMD_ARG_RAWTEXT, false);
        return;
    }
    if nm == "gamerule" {
        write_avail_cmd_header(body, sp, 1);
        body.push(0);
        codec::write_u32(body, 2);
        write_avail_param(body, "rule", BCMD_ARG_RAWTEXT, true);
        write_avail_param(body, "value", BCMD_ARG_RAWTEXT, true);
        return;
    }
    if nm == "kill" {
        write_avail_cmd_header(body, sp, 1);
        body.push(0);
        codec::write_u32(body, 1);
        write_avail_param(body, "targets", BCMD_ARG_RAWTEXT, true);
        return;
    }
    if nm == "difficulty" {
        write_avail_cmd_header(body, sp, 1);
        body.push(0);
        codec::write_u32(body, 1);
        write_avail_param(body, "difficulty", bcmd_enum(4), true);
        return;
    }
    if nm == "advancement" {
        write_avail_cmd_header(body, sp, 1);
        body.push(0);
        codec::write_u32(body, 4);
        write_avail_param(body, "action", bcmd_enum(8), false);
        write_avail_param(body, "targets", BCMD_ARG_RAWTEXT, false);
        write_avail_param(body, "mode", bcmd_enum(9), false);
        write_avail_param(body, "advancement", BCMD_ARG_RAWTEXT, true);
        return;
    }
    if nm == "recipe" {
        write_avail_cmd_header(body, sp, 1);
        body.push(0);
        codec::write_u32(body, 3);
        write_avail_param(body, "action", bcmd_enum(10), false);
        write_avail_param(body, "targets", BCMD_ARG_RAWTEXT, false);
        write_avail_param(body, "recipe", BCMD_ARG_RAWTEXT, false);
        return;
    }
    if nm == "tick" {
        write_avail_cmd_header(body, sp, 1);
        body.push(0);
        codec::write_u32(body, 2);
        write_avail_param(body, "action", bcmd_enum(11), false);
        write_avail_param(body, "value", BCMD_ARG_RAWTEXT, true);
        return;
    }
    write_avail_cmd_header(body, sp, 1);
    body.push(0);
    codec::write_u32(body, 1);
    write_avail_param(body, "args", BCMD_ARG_RAWTEXT, sp.optional_args);
}

// Protocol 2225 AvailableCommands (0x4C, bedrock-protocol-docs v1.26.66 / gophertunnel v1.63.0):
// advertises LivingWorld commands from command::registry filtered by OP level with enum & argument hints.
fn encode_available_commands_for_level(out: u8[>..]&, op_level: u8) {
    var body: u8[>..] = [];
    // 45 unique enum values (Protocol 2225 Cereal encodes each enum index as fixed u32le)
    let enum_vals: const u8[:][45] = [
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
    ];
    codec::write_u32(body, 45);
    for v in enum_vals {
        codec::write_string(body, v);
    }
    codec::write_u32(body, 0); // ChainedSubcommandValues
    codec::write_u32(body, 0); // Suffixes
    // 15 command parameter enums
    codec::write_u32(body, 15);
    let e0:  u8[4] = [0, 1, 2, 3];
    let e1:  u8[3] = [4, 5, 6];
    let e2:  u8[3] = [7, 8, 9];
    let e3:  u8[4] = [10, 11, 12, 13];
    let e4:  u8[4] = [14, 15, 16, 17];
    let e5:  u8[5] = [18, 19, 9, 20, 21];
    let e6:  u8[2] = [22, 4];
    let e7:  u8[3] = [9, 8, 7];
    let e8:  u8[2] = [23, 24];
    let e9:  u8[5] = [25, 26, 27, 28, 29];
    let e10: u8[2] = [22, 30];
    let e11: u8[6] = [7, 31, 32, 33, 34, 35];
    let e12: u8[7] = [36, 37, 8, 23, 24, 38, 39];
    let e13: u8[3] = [40, 41, 42];
    let e14: u8[5] = [40, 41, 42, 43, 44];
    write_avail_enum(body, "GameMode", e0);
    write_avail_enum(body, "WeatherType", e1);
    write_avail_enum(body, "TimeAction", e2);
    write_avail_enum(body, "TimePreset", e3);
    write_avail_enum(body, "Difficulty", e4);
    write_avail_enum(body, "WhitelistAction", e5);
    write_avail_enum(body, "EffectAction", e6);
    write_avail_enum(body, "XpAction", e7);
    write_avail_enum(body, "AdvancementAction", e8);
    write_avail_enum(body, "AdvancementMode", e9);
    write_avail_enum(body, "RecipeAction", e10);
    write_avail_enum(body, "TickAction", e11);
    write_avail_enum(body, "PermAction", e12);
    write_avail_enum(body, "BlockMode", e13);
    write_avail_enum(body, "FillMode", e14);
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

fn encode_set_player_game_type(out: u8[>..]&, gamemode: i32) {
    var body: u8[>..] = [];
    codec::write_zigzag32(body, gamemode);
    wrap_game_batch(out, PK_SET_PLAYER_GAME_TYPE, body);
}

fn encode_update_abilities(out: u8[>..]&, unique_id: i64, gamemode: i32, is_op: bool) {
    var body: u8[>..] = [];
    binary::write_i64le(body, unique_id);
    body.push(if is_op { 2 } else { 1 }); // PlayerPermissions
    body.push(if is_op { 1 } else { 0 }); // CommandPermissions
    codec::write_u32(body, 1); // 1 base layer
    binary::write_u16le(body, 1); // AbilityLayerTypeBase = 1
    let all_mask: u32 = 0xFFFFF;
    var vals: u32 = (1 << 0) | (1 << 1) | (1 << 2) | (1 << 3) | (1 << 4) | (1 << 5) | (1 << 13) | (1 << 14) | (1 << 19);
    if is_op {
        vals = vals | (1 << 6) | (1 << 7); // operatorCommands, teleport
    }
    if gamemode == 1 {
        vals = vals | (1 << 8) | (1 << 9) | (1 << 10) | (1 << 11); // invulnerable, flying, mayFly, instabuild
    }
    binary::write_u32le(body, all_mask);
    binary::write_u32le(body, vals);
    binary::write_f32le(body, 0.05); // FlySpeed
    binary::write_f32le(body, 1.0);  // VerticalFlySpeed
    binary::write_f32le(body, 0.1);  // WalkSpeed
    wrap_game_batch(out, PK_UPDATE_ABILITIES, body);
}

// SetActorData (0x27) updating Flags (OnFire=0, Sneaking=1, Sprinting=3, Breathing=35,
// HasCollision=48, HasGravity=49, Swimming=57), AirSupply, Scale=1.0, AirSupplyMax=300,
// Width=0.6, Height (1.8 standing, 1.5 sneaking, 0.6 swimming) in ascending key order.
// Protocol 2225 EntityMetadata entries encode: key(Varuint32) + type(Varuint32 cereal selector) + legacyType(u8) + value.
fn encode_set_actor_data_player(
    out:        u8[>..]&,
    runtime_id: u64,
    air_supply: i16,
    breathing:  bool,
    sneaking:   bool,
    sprinting:  bool,
    swimming:   bool,
    on_fire:    bool,
    tick:       u64,
) {
    var body: u8[>..] = [];
    codec::write_i64(body, runtime_id as! i64);
    codec::write_u32(body, 6); // 6 metadata entries (sorted by key)
    // Key 0: Flags (type 7 = Int64)
    codec::write_u32(body, 0);
    codec::write_u32(body, 7);
    body.push(7);
    let one: i64 = 1;
    var flags: i64 = (one << ENTITY_FLAG_HAS_COLLISION) | (one << ENTITY_FLAG_HAS_GRAVITY);
    if on_fire { flags = flags | (one << ENTITY_FLAG_ON_FIRE); }
    if sneaking { flags = flags | (one << ENTITY_FLAG_SNEAKING); }
    if sprinting { flags = flags | (one << ENTITY_FLAG_SPRINTING); }
    if breathing { flags = flags | (one << ENTITY_FLAG_BREATHING); }
    if swimming { flags = flags | (one << ENTITY_FLAG_SWIMMING); }
    codec::write_zigzag64(body, flags);
    // Key 7: AirSupply (type 1 = Int16)
    let clamped_air: i16 = if air_supply < 0 { 0 } else if air_supply > 300 { 300 } else { air_supply };
    codec::write_u32(body, 7);
    codec::write_u32(body, 1);
    body.push(1);
    binary::write_i16le(body, clamped_air);
    // Key 38: Scale (type 3 = Float32) = 1.0
    codec::write_u32(body, 38);
    codec::write_u32(body, 3);
    body.push(3);
    binary::write_f32le(body, 1.0);
    // Key 42: AirSupplyMax (type 1 = Int16) = 300
    codec::write_u32(body, 42);
    codec::write_u32(body, 1);
    body.push(1);
    binary::write_i16le(body, 300);
    // Key 53: Width (type 3 = Float32) = 0.6
    codec::write_u32(body, 53);
    codec::write_u32(body, 3);
    body.push(3);
    binary::write_f32le(body, 0.6);
    // Key 54: Height (type 3 = Float32) = 1.8 standing / 1.5 sneaking / 0.6 swimming
    let height: f32 = if swimming { 0.6 } else if sneaking { 1.5 } else { 1.8 };
    codec::write_u32(body, 54);
    codec::write_u32(body, 3);
    body.push(3);
    binary::write_f32le(body, height);
    // EntityProperties: 0 int, 0 float
    codec::write_u32(body, 0);
    codec::write_u32(body, 0);
    codec::write_i64(body, tick as! i64);
    wrap_game_batch(out, PK_SET_ACTOR_DATA, body);
}

fn encode_set_actor_data_state(
    out:        u8[>..]&,
    runtime_id: u64,
    air_supply: i16,
    breathing:  bool,
    swimming:   bool,
    on_fire:    bool,
    tick:       u64,
) {
    encode_set_actor_data_player(out, runtime_id, air_supply, breathing, false, false, swimming, on_fire, tick);
}

fn encode_set_actor_data_local(out: u8[>..]&, runtime_id: u64, tick: u64) {
    encode_set_actor_data_state(out, runtime_id, 300, true, false, false, tick);
}

// Protocol 2225 ItemInstance no longer short-circuits on NetworkID == 0:
// NetworkID(i16le) + Count(u16le) + Metadata(Varuint32) + HasStackNetID(bool) + BlockRuntimeID(Varuint32) + ExtraData(ByteSlice).
fn write_empty_item_instance(body: u8[>..]&) {
    binary::write_i16le(body, 0);
    binary::write_u16le(body, 0);
    codec::write_u32(body, 0);
    body.push(0);
    codec::write_u32(body, 0);
    codec::write_u32(body, 0);
}

// InventoryContent (0x31) with empty slots (required for windows 0:36, 120:4, 119:1, 124:54).
fn encode_inventory_content_empty(out: u8[>..]&, window_id: u32, slot_count: u32) {
    var body: u8[>..] = [];
    codec::write_u32(body, window_id);
    codec::write_u32(body, slot_count);
    for _ in slot_count {
        write_empty_item_instance(body);
    }
    // FullContainerName: ContainerID(u8) + DynamicContainerID Optional(0)
    body.push(0);
    body.push(0);
    // StorageItem: empty ItemInstance
    write_empty_item_instance(body);
    wrap_game_batch(out, PK_INVENTORY_CONTENT, body);
}
