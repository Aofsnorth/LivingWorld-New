// Bedrock Edition Protocol 2225 StartGame, ItemRegistry, commands, abilities, and initial player state codecs.
namespace bedrock_packets;

import std;
import binary;
import protocol.codec;
import protocol.blockconv;
import protocol.resourcepack;
import protocol.bedrock_packets.constants;
import protocol.bedrock_packets.raknet;
import gameplay.blocks;
import gameplay.item;
import command.registry;
import command.gamerule;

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

// VoxelShapes (ID 337) required before StartGame in 26.66.
// Registers the single vanilla "minecraft:empty" shape (handle 0) so the client
// shape registry does not emit an invalid-handle warning.
fn encode_voxel_shapes(out: u8[>..]&) {
    var body: u8[>..] = [];
    codec::write_u32(body, 1); // Shapes count = 1
    // Cells: 1x1x1 empty storage ([0])
    body.push(1);
    body.push(1);
    body.push(1);
    codec::write_u32(body, 1);
    body.push(0);
    // X, Y, Z Coordinates: [0.0, 1.0] each
    for _ in 3 {
        codec::write_u32(body, 2);
        binary::write_f32le(body, 0.0);
        binary::write_f32le(body, 1.0);
    }
    codec::write_u32(body, 1); // NameMap count = 1
    codec::write_string(body, "minecraft:empty");
    binary::write_u16le(body, 0); // RegistryHandle = 0
    binary::write_u16le(body, 0); // CustomShapeCount = 0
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

// Exact gophertunnel v1.62.0 (Protocol 2225 / 26.66) StartGame packet wire layout.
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
    body.push(0);                                 // EditorLevelMigrationVersion = 0 (Legacy, int8, Protocol 2225)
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
    let _, texture_pack_required = resourcepack::bedrock_stack_info(resourcepack::g_packs);
    body.push(if texture_pack_required { 1 } else { 0 }); // TexturePackRequired
    codec::write_u32(body, 0);                    // GameRules count = 0
    binary::write_u32le(body, 0);                 // Experiments (uint32 count = 0)
    body.push(0);                                 // ExperimentsPreviouslyToggled
    body.push(0);                                 // BonusChestEnabled
    body.push(0);                                 // StartWithMapEnabled
    body.push(2);                                 // PlayerPermissions = Operator (2)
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

// Exact Protocol 2225 (gophertunnel v1.62.0) CommandArgType symbols.
const BCMD_ARG_INT:      u32 = 0x100001; // CommandArgValid | CommandArgTypeInt (1)
const BCMD_ARG_FLOAT:    u32 = 0x100003; // CommandArgValid | CommandArgTypeFloat (3)
const BCMD_ARG_TARGET:   u32 = 0x100008; // CommandArgValid | CommandArgTypeTarget (8)
const BCMD_ARG_STRING:   u32 = 0x100038; // CommandArgValid | CommandArgTypeString (56)
const BCMD_ARG_BLOCKPOS: u32 = 0x100040; // CommandArgValid | CommandArgTypeBlockPosition (64)
const BCMD_ARG_POS:      u32 = 0x100041; // CommandArgValid | CommandArgTypePosition (65)
const BCMD_ARG_MESSAGE:  u32 = 0x100043; // CommandArgValid | CommandArgTypeMessage (67)
const BCMD_ARG_RAWTEXT:  u32 = 0x100046; // CommandArgValid | CommandArgTypeRawText (70)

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
    return 0x300000 | idx; // CommandArgValid | CommandArgEnum | enum_index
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
        // Protocol 880+ / 2225 Cereal AvailableCommandsPacketEnumData.Values encodes each index as fixed u32le.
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
        write_avail_param(body, "command", BCMD_ARG_STRING, true);
        return;
    }
    if nm == "msg" {
        write_avail_cmd_header(body, sp, 1);
        body.push(0);
        codec::write_u32(body, 2);
        write_avail_param(body, "target", BCMD_ARG_TARGET, false);
        write_avail_param(body, "message", BCMD_ARG_MESSAGE, false);
        return;
    }
    if nm == "me" {
        write_avail_cmd_header(body, sp, 1);
        body.push(0);
        codec::write_u32(body, 1);
        write_avail_param(body, "message", BCMD_ARG_MESSAGE, false);
        return;
    }
    if nm == "say" {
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
    if nm == "tp" {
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
    if nm == "xp" {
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
    write_avail_cmd_header(body, sp, 1);
    body.push(0);
    codec::write_u32(body, 1);
    write_avail_param(body, "args", BCMD_ARG_RAWTEXT, sp.optional_args);
}

// Protocol 2225 AvailableCommands (0x4C, gophertunnel v1.62.0):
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
        vals = vals | (1 << 8) | (1 << 10) | (1 << 11); // invulnerable, mayFly, instabuild (do NOT auto-fly)
    } else if gamemode == 3 {
        vals = vals | (1 << 8) | (1 << 9) | (1 << 10) | (1 << 16); // invulnerable, flying, mayFly, noClip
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
