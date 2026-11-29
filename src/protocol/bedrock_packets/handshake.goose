// Bedrock Edition Protocol 2225 handshake, resource packs, StartGame, and ItemRegistry codecs.
namespace bedrock_packets;

import std;
import binary;
import protocol.codec;
import protocol.blockconv;
import protocol.resourcepack;
import protocol.bedrock_packets.constants;
import protocol.bedrock_packets.raknet;
import command.registry;

fn encode_server_to_client_handshake(out: u8[>..]&, jwt: const u8[:]) {
    var body: u8[>..] = [];
    codec::write_string(body, jwt);
    wrap_game_batch(out, PK_SERVER_TO_CLIENT_HANDSHAKE, body);
}

fn encode_play_status(out: u8[>..]&, status: i32) {
    var body: u8[>..] = [];
    binary::write_i32be(body, status);
    wrap_game_batch(out, PK_PLAY_STATUS, body);
}

// Protocol 2225 Disconnect (0x05): Reason(VarInt) + HideDisconnectionScreen(bool) + Message(string) + FilteredMessage(string)
fn encode_disconnect(out: u8[>..]&, message: const u8[:]) {
    var body: u8[>..] = [];
    codec::write_zigzag32(body, 0);
    body.push(0); // HideDisconnectionScreen = false
    codec::write_string(body, message);
    codec::write_string(body, message);
    wrap_game_batch(out, PK_DISCONNECT, body);
}

// Pre-compression Disconnect (0x05) sent before NetworkSettings negotiates compression.
fn encode_disconnect_raw(out: u8[>..]&, message: const u8[:]) {
    var body: u8[>..] = [];
    codec::write_zigzag32(body, 0);
    body.push(0); // HideDisconnectionScreen = false
    codec::write_string(body, message);
    codec::write_string(body, message);
    wrap_game_batch_raw(out, PK_DISCONNECT, body);
}

fn encode_network_settings(out: u8[>..]&, threshold: u16, algorithm: u16) {
    var body: u8[>..] = [];
    binary::write_u16le(body, threshold);
    binary::write_u16le(body, algorithm);
    body.push(0);
    body.push(0);
    binary::write_f32le(body, 0.0);
    // NetworkSettings is sent BEFORE compression is negotiated (no 0xFF algorithm prefix).
    wrap_game_batch_raw(out, PK_NETWORK_SETTINGS, body);
}

// Exact gophertunnel v1.62.0 (Protocol 2225 / 26.66) ResourcePacksInfo wire format.
fn encode_resource_packs_info(out: u8[>..]&) {
    var body: u8[>..] = [];
    var any_mandatory = false;
    for pi in resourcepack::g_packs.packs.len {
        if resourcepack::g_packs.packs[pi].mandatory { any_mandatory = true; }
    }
    body.push(if any_mandatory { 1 } else { 0 }); // TexturePackRequired
    body.push(0); // HasAddons
    body.push(0); // HasScripts
    body.push(0); // ForceDisableVibrantVisuals
    for _ in 16 { body.push(0); } // WorldTemplateUUID (16 bytes)
    codec::write_string(body, ""); // WorldTemplateVersion
    codec::write_u32(body, resourcepack::g_packs.packs.len as u32); // TexturePacks slice
    for pi in resourcepack::g_packs.packs.len {
        let pk = resourcepack::g_packs.packs[pi];
        for k in 16 { body.push(pk.uuid_bytes[k]); } // PackUUID (16 bytes)
        codec::write_string(body, pk.version); // PackVersion
        binary::write_u64le(body, pk.size as u64); // PackSize
        codec::write_string(body, ""); // ContentKey
        codec::write_string(body, ""); // SubpackName
        codec::write_string(body, ""); // ContentIdentity
        body.push(0); // HasScripts
        body.push(0); // IsAddonPack
        body.push(0); // IsRayTracingCapable
        codec::write_string(body, pk.url); // CDNURL
    }
    wrap_game_batch(out, PK_RESOURCE_PACKS_INFO, body);
}

// Exact gophertunnel v1.62.0 (Protocol 2225 / 26.66) ResourcePackStack wire format.
fn encode_resource_pack_stack(out: u8[>..]&) {
    var body: u8[>..] = [];
    var any_mandatory = false;
    for pi in resourcepack::g_packs.packs.len {
        if resourcepack::g_packs.packs[pi].mandatory { any_mandatory = true; }
    }
    body.push(if any_mandatory { 1 } else { 0 }); // TexturePackRequired
    // Custom packs from g_packs + 5 vanilla exempted resource packs
    codec::write_u32(body, (resourcepack::g_packs.packs.len + 1) as u32);
    for pi in resourcepack::g_packs.packs.len {
        let pk = resourcepack::g_packs.packs[pi];
        codec::write_string(body, pk.uuid);
        codec::write_string(body, pk.version);
        codec::write_string(body, "");
    }
    codec::write_string(body, "d34cfa4b-2ad1-453d-a0db-668b429a3ea0");
    codec::write_string(body, "1.26.66");
    codec::write_string(body, "");
    codec::write_string(body, "1.26.66"); // BaseGameVersion (3-part wire SemVersion for Protocol 2225 / 26.66)
    binary::write_u32le(body, 1); // Experiments count = 1 ("cameras": true)
    codec::write_string(body, "cameras");
    body.push(1);
    body.push(1); // ExperimentsPreviouslyToggled = true
    body.push(0); // IncludeEditorPacks = false
    wrap_game_batch(out, PK_RESOURCE_PACK_STACK, body);
}

// Protocol 2225 ResourcePackDataInfo (0x52): ResourceName + ChunkSize(u32le) + ChunkCount(u32le)
// + FileSize(u64le) + FileHash(bytes) + IsPremium(bool) + PackType(u8=6 Resources).
fn encode_resource_pack_data_info(
    out:         u8[>..]&,
    pack_id:     const u8[:],
    chunk_size:  u32,
    chunk_count: u32,
    file_size:   u64,
    sha256_raw:  u8[32],
) {
    var body: u8[>..] = [];
    codec::write_string(body, pack_id);
    binary::write_u32le(body, chunk_size);
    binary::write_u32le(body, chunk_count);
    binary::write_u64le(body, file_size);
    codec::write_u32(body, 32);
    for i in 32 { body.push(sha256_raw[i]); }
    body.push(0); // IsPremiumPack = false
    body.push(6); // PackType = Resources (6)
    wrap_game_batch(out, PK_RESOURCE_PACK_DATA_INFO, body);
}

// Protocol 2225 ResourcePackChunkData (0x53): ResourceName + ChunkID(u32le) + ByteOffset(u64le) + ChunkData(bytes).
fn encode_resource_pack_chunk_data(
    out:        u8[>..]&,
    pack_id:    const u8[:],
    chunk_id:   u32,
    byte_off:   u64,
    chunk_data: const u8[:],
) {
    var body: u8[>..] = [];
    codec::write_string(body, pack_id);
    binary::write_u32le(body, chunk_id);
    binary::write_u64le(body, byte_off);
    codec::write_u32(body, chunk_data.len as u32);
    body.append(chunk_data);
    wrap_game_batch(out, PK_RESOURCE_PACK_CHUNK_DATA, body);
}

// Decode Protocol 2225 ResourcePackChunkRequest (0x54): ResourceName(string) + Chunk(i32le).
fn decode_resource_pack_chunk_request(body: const u8[:], pack_id_out: u8[>..]&) -> u32, bool {
    let name, n1, ok1 = codec::read_string(body, 0, 128);
    if !ok1 || name.len == 0 || n1 + 4 > body.len { return 0, false; }
    let chunk_i, ok2 = binary::read_i32le(body, n1);
    if !ok2 || chunk_i < 0 { return 0, false; }
    pack_id_out.append(name);
    return chunk_i as u32, true;
}

// Decode Downloading pack IDs from Protocol 2225 ResourcePackClientResponse (status == 1 / "downloading"):
// VarUInt32(1) + String("downloading") + u16le count + strings.
fn decode_resource_pack_downloading_ids(body: const u8[:], ids_out: u8[..64][>..]&) -> bool {
    let resp, n1, ok1 = codec::read_i32(body, 0);
    if !ok1 || resp != 1 { return false; }
    let name, n2, ok2 = codec::read_string(body, n1, 64);
    if !ok2 || name != "downloading" { return false; }
    var off: i64 = n1 + n2;
    if off + 2 > body.len { return false; }
    let cnt, ok_c = binary::read_u16le(body, off);
    if !ok_c || cnt > 32 { return false; }
    off += 2;
    for _ in cnt {
        let pid_s, np, okp = codec::read_string(body, off, 64);
        if !okp { break; }
        off += np;
        var entry: u8[..64] = "";
        for k in pid_s.len { entry.push(pid_s[k]); }
        ids_out.push(entry);
    }
    return ids_out.len > 0;
}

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

// Exact gophertunnel v1.62.0 (Protocol 2225 / 26.66) StartGame packet wire layout.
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
    binary::write_f32le(body, 0.0);               // RainLevel
    binary::write_f32le(body, 0.0);               // LightningLevel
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

// Exact Protocol 2225 Text (0x09) wire layout:
// NeedsTranslation(bool) + CategoryType(u8) + TextType(u8) + [Source] + Message + XUID + PlatformChatID + Optional[FilteredMessage]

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

fn write_avail_cmd(body: u8[>..]&, name: const u8[:], desc: const u8[:], op_only: bool, optional_args: bool) {
    codec::write_string(body, name);
    codec::write_string(body, desc);
    binary::write_u16le(body, 0); // Flags
    codec::write_string(body, if op_only { "gamedirectors" } else { "any" });
    binary::write_u32le(body, 0xFFFFFFFF); // AliasesOffset = none
    codec::write_u32(body, 0); // ChainedSubcommandOffsets count = 0
    codec::write_u32(body, 1); // Overloads count = 1
    body.push(0); // Chaining = false
    codec::write_u32(body, 1); // Parameters count = 1
    codec::write_string(body, "args");
    binary::write_u32le(body, 0x100046); // CommandArgValid | CommandArgTypeRawText (70)
    body.push(if optional_args { 1 } else { 0 });
    body.push(0); // Options = 0
}

// Protocol 2225 AvailableCommands (0x4C, gophertunnel v1.62.0):
// advertises all built-in LivingWorld commands from command::registry for Bedrock autocomplete.
fn encode_available_commands(out: u8[>..]&) {
    var body: u8[>..] = [];
    codec::write_u32(body, 0); // EnumValues
    codec::write_u32(body, 0); // ChainedSubcommandValues
    codec::write_u32(body, 0); // Suffixes
    codec::write_u32(body, 0); // Enums
    codec::write_u32(body, 0); // ChainedSubcommands
    let n_cmds = command::spec_count();
    codec::write_u32(body, n_cmds as u32);
    for i in n_cmds {
        let sp = command::spec_at(i);
        write_avail_cmd(body, sp.name, sp.description, !sp.default_allowed, sp.optional_args);
    }
    codec::write_u32(body, 0); // DynamicEnums
    codec::write_u32(body, 0); // Constraints
    wrap_game_batch(out, PK_AVAILABLE_COMMANDS, body);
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
    var vals: u32 = (1 << 0) | (1 << 1) | (1 << 2) | (1 << 3) | (1 << 4) | (1 << 5) | (1 << 6) | (1 << 7) | (1 << 13) | (1 << 14) | (1 << 19);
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

// Decode Protocol 2225 ResourcePackClientResponse (0x08):
// Varuint32(response) + String(name). Returns 0..3 (0=cancel, 1=downloading, 2=downloadingfinished, 3=resourcepackstackfinished).
fn decode_resource_pack_client_response(body: const u8[:]) -> i32, bool {
    if body.len == 0 { return 0, false; }
    let resp, n1, ok1 = codec::read_i32(body, 0);
    if ok1 && resp >= 0 && resp <= 3 {
        let name, _, ok2 = codec::read_string(body, n1, 64);
        if ok2 && (name == "cancel" || name == "downloading" || name == "downloadingfinished" || name == "resourcepackstackfinished") {
            return resp, true;
        }
    }
    return 0, false;
}

// Decode SubChunkRequest (0xAF): Dimension(zz32) + Offsets(u32 cnt, [i8, i8, i8]...) + Position(3x zz32).
