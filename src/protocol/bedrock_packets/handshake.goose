// Bedrock Edition Protocol 2225 StartGame, ItemRegistry, abilities, and initial player state codecs.
namespace bedrock_packets;

import std;
import binary;
import protocol.codec;
import protocol.blockconv;
import protocol.resourcepack;
import protocol.bedrock_packets.constants;
import protocol.bedrock_packets.raknet;
import protocol.bedrock_packets.handshake_cmd_specs;
import protocol.bedrock_packets.handshake_commands;

const AIR_SUPPLY_MAX_TICKS:            i16 = 300;
const HANDSHAKE_INTERNAL_GM_SPECTATOR: i32 = 3;
const HANDSHAKE_BEDROCK_GM_SPECTATOR:  i32 = 6;

// Bedrock 26.66 (Protocol 2225) GeneratorType enum (GeneratorType.json, int32 ZigZag).
const BEDROCK_GEN_LEGACY:    i32 = 0;
const BEDROCK_GEN_OVERWORLD: i32 = 1;
const BEDROCK_GEN_FLAT:      i32 = 2;
const BEDROCK_GEN_NETHER:    i32 = 3;
const BEDROCK_GEN_END:       i32 = 4;
const BEDROCK_GEN_VOID:      i32 = 5;

// Bedrock 26.66 (Protocol 2225) Difficulty enum bounds (Difficulty.json, int32 ZigZag).
const BEDROCK_DIFFICULTY_MIN:    i32 = 0;
const BEDROCK_DIFFICULTY_NORMAL: i32 = 2;
const BEDROCK_DIFFICULTY_MAX:    i32 = 3;

// Maps internal Spectator (3) to Bedrock Protocol 2225 GameType Spectator (6).
// Idempotent when callers already pass wire value 6 (e.g. bedrock_proto::bedrock_wire_gamemode).
fn handshake_wire_gamemode(gm: i32) -> i32 {
    if gm == HANDSHAKE_INTERNAL_GM_SPECTATOR { return HANDSHAKE_BEDROCK_GM_SPECTATOR; }
    return gm;
}

// NetworkLittleEndian NBT compound for JigsawStructureData (ID 313) with 4 required empty lists.
fn encode_jigsaw_structure_data(out: u8[>..]&) {
    var body: u8[>..] = [];
    body.push(NBT_TAG_COMPOUND);
    body.push(0); // empty root name (VarUInt 0)
    let keys: const u8[:][4] = ["processors", "template_pools", "jigsaws", "structure_sets"];
    for k in keys {
        body.push(NBT_TAG_LIST);
        codec::write_string(body, k);
        body.push(NBT_TAG_COMPOUND);
        codec::write_zigzag32(body, 0); // list length = 0
    }
    body.push(NBT_TAG_END);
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

// Convert floating-point spawn coordinate to block coordinate via floor with NaN/Inf guard.
fn handshake_spawn_block_coord(v: f32) -> i32 {
    if !is_finite(v) { return 0; }
    let d: f64 = v;
    let fv = floor(d);
    if !is_finite(fv) { return 0; }
    if fv >= 2147483647.0 { return 2147483647; }
    if fv <= -2147483648.0 { return -2147483647 - 1; }
    return fv as i32;
}

// Clamp world difficulty to Bedrock 26.66 wire Difficulty range [0..3] (Peaceful..Hard).
fn clamp_bedrock_difficulty(difficulty: i32) -> i32 {
    if difficulty < BEDROCK_DIFFICULTY_MIN { return BEDROCK_DIFFICULTY_MIN; }
    if difficulty > BEDROCK_DIFFICULTY_MAX { return BEDROCK_DIFFICULTY_MAX; }
    return difficulty;
}

// Validate Bedrock 26.66 GeneratorType wire value [0..5]; fallback to Overworld (1).
fn sanitize_bedrock_generator(generator: i32) -> i32 {
    if generator >= BEDROCK_GEN_LEGACY && generator <= BEDROCK_GEN_VOID {
        return generator;
    }
    return BEDROCK_GEN_OVERWORLD;
}

// Exact Protocol 2225 (v1.26.66) StartGame packet wire layout with explicit permission level,
// world difficulty (clamped to 0..3), and generator type (0=Legacy..5=Void; 1=Overworld, 2=Flat).
fn encode_start_game_full(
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
    bedrock_dim:     i32,
    is_op:           bool,
    difficulty:      i32,
    generator:       i32,
) {
    var body: u8[>..] = [];
    let wire_gm = handshake_wire_gamemode(gamemode);
    codec::write_zigzag64(body, entity_id);                             // EntityUniqueID (Varint64)
    codec::write_i64(body, entity_id);                                  // EntityRuntimeID (Varuint64)
    codec::write_zigzag32(body, wire_gm);                               // PlayerGameMode
    binary::write_f32le(body, x);                                       // PlayerPosition.X
    binary::write_f32le(body, y);                                       // PlayerPosition.Y
    binary::write_f32le(body, z);                                       // PlayerPosition.Z
    binary::write_f32le(body, 0.0);                                     // Pitch
    binary::write_f32le(body, 0.0);                                     // Yaw
    binary::write_i64le(body, seed);                                    // WorldSeed (int64 LE)
    binary::write_i16le(body, 0);                                       // SpawnBiomeType
    codec::write_string(body, "plains");                                // UserDefinedBiomeName
    codec::write_zigzag32(body, bedrock_dim);                           // Dimension (0=Overworld, 1=Nether, 2=End)
    codec::write_zigzag32(body, sanitize_bedrock_generator(generator)); // Generator (0=Legacy, 1=Overworld, 2=Flat, 3=Nether, 4=End, 5=Void)
    codec::write_zigzag32(body, wire_gm);                               // WorldGameMode
    body.push(0);                                                       // Hardcore = false
    codec::write_zigzag32(body, clamp_bedrock_difficulty(difficulty));  // Difficulty (0=Peaceful, 1=Easy, 2=Normal, 3=Hard)
    // WorldSpawn BlockPos (3x Varint32)
    codec::write_zigzag32(body, handshake_spawn_block_coord(x));
    codec::write_zigzag32(body, handshake_spawn_block_coord(y));
    codec::write_zigzag32(body, handshake_spawn_block_coord(z));
    body.push(1);                                 // AchievementsDisabled = true
    codec::write_zigzag32(body, 0);               // EditorWorldType = 0
    body.push(0);                                 // CreatedInEditor = false
    body.push(0);                                 // ExportedFromEditor = false
    codec::write_zigzag32(body, 0);               // EditorLevelMigrationVersion = 0 (Legacy, int8 Compression, Protocol 2225)
    codec::write_zigzag32(body, -1);              // DayCycleLockTime = -1 (unlocked daylight cycle)
    codec::write_u32(body, 0);                    // EducationEditionOffer = 0
    body.push(1);                                 // EducationFeaturesEnabled = true
    codec::write_string(body, "");                // EducationProductID
    binary::write_f32le(body, rain_level);        // RainLevel
    binary::write_f32le(body, lightning_level);   // LightningLevel
    body.push(0);                                 // ConfirmedPlatformLockedContent
    body.push(1);                                 // MultiPlayerGame = true
    body.push(1);                                 // LANBroadcastEnabled = true
    codec::write_zigzag32(body, 0);               // XBLBroadcastMode = None
    codec::write_zigzag32(body, 0);               // PlatformBroadcastMode = None
    body.push(1);                                 // CommandsEnabled = true
    let _, texture_pack_required = resourcepack::bedrock_stack_info(resourcepack::g_packs);
    body.push(if texture_pack_required { 1 } else { 0 }); // TexturePackRequired
    codec::write_u32(body, 0);                    // GameRules count = 0
    binary::write_u32le(body, 0);                 // Experiments (uint32 count = 0)
    body.push(0);                                 // ExperimentsPreviouslyToggled
    body.push(0);                                 // BonusChestEnabled
    body.push(0);                                 // StartWithMapEnabled
    // PlayerPermissions (int8 Compression per LevelSettings.json: 1=Member -> 0x02, 2=Operator -> 0x04)
    if is_op {
        codec::write_zigzag32(body, PLAYER_PERM_OPERATOR);
    } else {
        codec::write_zigzag32(body, PLAYER_PERM_MEMBER);
    }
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
    codec::write_string(body, BEDROCK_WIRE_GAME_VERSION); // BaseGameVersion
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
    codec::write_string(body, BEDROCK_WIRE_GAME_VERSION); // GameVersion
    // PropertyData: empty NetworkLittleEndian NBT compound
    body.push(NBT_TAG_COMPOUND);
    body.push(0);
    body.push(NBT_TAG_END);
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

fn encode_start_game_with_weather_dim(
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
    bedrock_dim:     i32,
) {
    encode_start_game_full(
        out,
        entity_id,
        gamemode,
        x,
        y,
        z,
        seed,
        level_name,
        rain_level,
        lightning_level,
        bedrock_dim,
        false,
        BEDROCK_DIFFICULTY_NORMAL,
        BEDROCK_GEN_OVERWORLD,
    );
}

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
    encode_start_game_with_weather_dim(out, entity_id, gamemode, x, y, z, seed, level_name, rain_level, lightning_level, 0);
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

fn encode_set_commands_enabled(out: u8[>..]&, enabled: bool) {
    var body: u8[>..] = [];
    body.push(if enabled { 1 } else { 0 });
    wrap_game_batch(out, PK_SET_COMMANDS_ENABLED, body);
}

fn encode_set_player_game_type(out: u8[>..]&, gamemode: i32) {
    var body: u8[>..] = [];
    codec::write_zigzag32(body, handshake_wire_gamemode(gamemode));
    wrap_game_batch(out, PK_SET_PLAYER_GAME_TYPE, body);
}

fn encode_update_abilities(out: u8[>..]&, unique_id: i64, gamemode: i32, is_op: bool) {
    var body: u8[>..] = [];
    binary::write_i64le(body, unique_id);
    body.push(if is_op { PLAYER_PERM_OPERATOR } else { PLAYER_PERM_MEMBER });
    body.push(if is_op { CMD_PERM_OPERATOR } else { CMD_PERM_NORMAL });
    codec::write_u32(body, 1); // 1 base layer
    binary::write_u16le(body, ABILITY_LAYER_BASE);
    var vals: u32 = (1 << 0) | (1 << 1) | (1 << 2) | (1 << 3) | (1 << 4) | (1 << 5) | (1 << 13) | (1 << 14) | (1 << 19);
    if is_op {
        vals = vals | (1 << 6) | (1 << 7); // operatorCommands, teleport
    }
    if gamemode == 1 {
        vals = vals | (1 << 8) | (1 << 10) | (1 << 11); // invulnerable, mayFly, instabuild (do NOT auto-fly)
    } else if gamemode == 3 {
        vals = vals | (1 << 8) | (1 << 9) | (1 << 10) | (1 << 16); // invulnerable, flying, mayFly, noClip
    }
    binary::write_u32le(body, ABILITY_ALL_MASK);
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
    codec::write_u32(body, ENTITY_DATA_FLAGS);
    codec::write_u32(body, ENTITY_DATA_TYPE_INT64);
    body.push(ENTITY_DATA_TYPE_INT64 as u8);
    let one: i64 = 1;
    var flags: i64 = (one << ENTITY_FLAG_CAN_CLIMB) | (one << ENTITY_FLAG_HAS_COLLISION) | (one << ENTITY_FLAG_HAS_GRAVITY);
    if on_fire { flags = flags | (one << ENTITY_FLAG_ON_FIRE); }
    if sneaking { flags = flags | (one << ENTITY_FLAG_SNEAKING); }
    if sprinting { flags = flags | (one << ENTITY_FLAG_SPRINTING); }
    if breathing { flags = flags | (one << ENTITY_FLAG_BREATHING); }
    if swimming { flags = flags | (one << ENTITY_FLAG_SWIMMING); }
    codec::write_zigzag64(body, flags);
    // Key 7: AirSupply (type 1 = Int16)
    let clamped_air: i16 = if air_supply < 0 { 0 } else if air_supply > AIR_SUPPLY_MAX_TICKS { AIR_SUPPLY_MAX_TICKS } else { air_supply };
    codec::write_u32(body, ENTITY_DATA_AIR_SUPPLY);
    codec::write_u32(body, ENTITY_DATA_TYPE_INT16);
    body.push(ENTITY_DATA_TYPE_INT16 as u8);
    binary::write_i16le(body, clamped_air);
    // Key 38: Scale (type 3 = Float32) = 1.0
    codec::write_u32(body, ENTITY_DATA_SCALE);
    codec::write_u32(body, ENTITY_DATA_TYPE_FLOAT);
    body.push(ENTITY_DATA_TYPE_FLOAT as u8);
    binary::write_f32le(body, 1.0);
    // Key 42: AirSupplyMax (type 1 = Int16) = 300
    codec::write_u32(body, ENTITY_DATA_AIR_SUPPLY_MAX);
    codec::write_u32(body, ENTITY_DATA_TYPE_INT16);
    body.push(ENTITY_DATA_TYPE_INT16 as u8);
    binary::write_i16le(body, AIR_SUPPLY_MAX_TICKS);
    // Key 53: Width (type 3 = Float32) = 0.6
    codec::write_u32(body, ENTITY_DATA_BB_WIDTH);
    codec::write_u32(body, ENTITY_DATA_TYPE_FLOAT);
    body.push(ENTITY_DATA_TYPE_FLOAT as u8);
    binary::write_f32le(body, 0.6);
    // Key 54: Height (type 3 = Float32) = 1.8 standing / 1.5 sneaking / 0.6 swimming
    let height: f32 = if swimming { 0.6 } else if sneaking { 1.5 } else { 1.8 };
    codec::write_u32(body, ENTITY_DATA_BB_HEIGHT);
    codec::write_u32(body, ENTITY_DATA_TYPE_FLOAT);
    body.push(ENTITY_DATA_TYPE_FLOAT as u8);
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
    encode_set_actor_data_state(out, runtime_id, AIR_SUPPLY_MAX_TICKS, true, false, false, tick);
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
