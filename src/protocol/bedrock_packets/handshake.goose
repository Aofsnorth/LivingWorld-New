// Bedrock Edition Protocol 2193 handshake, resource packs, StartGame, and ItemRegistry codecs.
namespace bedrock_packets;

import std;
import binary;
import protocol.codec;
import protocol.blockconv;
import protocol.bedrock_packets.constants;
import protocol.bedrock_packets.raknet;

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

// Protocol 2193 Disconnect (0x05): Reason(VarInt) + HideDisconnectionScreen(bool) + Message(string) + FilteredMessage(string)
fn encode_disconnect(out: u8[>..]&, message: const u8[:]) {
    var body: u8[>..] = [];
    codec::write_zigzag32(body, 0);
    body.push(0); // HideDisconnectionScreen = false
    codec::write_string(body, message);
    codec::write_string(body, message);
    wrap_game_batch(out, PK_DISCONNECT, body);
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

// Exact gophertunnel v1.62.0 (Protocol 2193 / 26.52) ResourcePacksInfo wire format.
fn encode_resource_packs_info(out: u8[>..]&) {
    var body: u8[>..] = [];
    body.push(0); // TexturePackRequired
    body.push(0); // HasAddons
    body.push(0); // HasScripts
    body.push(0); // ForceDisableVibrantVisuals
    for _ in 16 { body.push(0); } // WorldTemplateUUID (16 bytes)
    codec::write_string(body, ""); // WorldTemplateVersion
    codec::write_u32(body, 0); // TexturePacks slice (VarUInt count = 0)
    wrap_game_batch(out, PK_RESOURCE_PACKS_INFO, body);
}

// Exact gophertunnel v1.62.0 (Protocol 2193 / 26.52) ResourcePackStack wire format.
fn encode_resource_pack_stack(out: u8[>..]&) {
    var body: u8[>..] = [];
    body.push(0); // TexturePackRequired
    // 5 vanilla exempted resource packs
    codec::write_u32(body, 5);
    codec::write_string(body, "d34cfa4b-2ad1-453d-a0db-668b429a3ea0");
    codec::write_string(body, "1.26.40");
    codec::write_string(body, "");
    codec::write_string(body, "b41c2785-c512-4a49-af56-3a87afd47c57");
    codec::write_string(body, "1.21.30");
    codec::write_string(body, "");
    codec::write_string(body, "a4df0cb3-17be-4163-88d7-fcf7002b935d");
    codec::write_string(body, "1.21.20");
    codec::write_string(body, "");
    codec::write_string(body, "d19adffe-a2e1-4b02-8436-ca4583368c89");
    codec::write_string(body, "1.21.10");
    codec::write_string(body, "");
    codec::write_string(body, "85d5603d-2824-4b21-8044-34f441f4fce1");
    codec::write_string(body, "1.21.0");
    codec::write_string(body, "");
    codec::write_string(body, "1.26.50"); // BaseGameVersion (3-part wire SemVersion for Protocol 2193 / 26.52)
    binary::write_u32le(body, 1); // Experiments count = 1 ("cameras": true)
    codec::write_string(body, "cameras");
    body.push(1);
    body.push(1); // ExperimentsPreviouslyToggled = true
    body.push(0); // IncludeEditorPacks = false
    wrap_game_batch(out, PK_RESOURCE_PACK_STACK, body);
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

// Empty VoxelShapes (ID 337) required before StartGame in 26.52.
fn encode_voxel_shapes(out: u8[>..]&) {
    var body: u8[>..] = [];
    codec::write_u32(body, 0); // Shapes
    codec::write_u32(body, 0); // NameMap
    binary::write_u16le(body, 0); // CustomShapeCount
    wrap_game_batch(out, PK_VOXEL_SHAPES, body);
}

// Baked 26.52 ItemRegistry (ID 162, 2,076 vanilla items) required right after StartGame.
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

// Exact gophertunnel v1.62.0 (Protocol 2193 / 26.52) StartGame packet wire layout.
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
    codec::write_string(body, "1.26.50");         // BaseGameVersion (3-part wire SemVersion for Protocol 2193 / 26.52)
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
    blockconv::append_custom_blocks(body);        // Baked 98 data-driven blocks (Protocol 2193)
    codec::write_string(body, "00000000-0000-0000-0000-000000000000"); // MultiPlayerCorrelationID
    body.push(1);                                 // ServerAuthoritativeInventory = true
    codec::write_string(body, "1.26.50");         // GameVersion (3-part wire SemVersion for Protocol 2193 / 26.52)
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

// Exact Protocol 2193 Text (0x09) wire layout:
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

// Protocol 2193 AvailableCommands (0x4C, gophertunnel v1.62.0):
// advertises all 23 built-in LivingWorld commands for Bedrock autocomplete.
fn encode_available_commands(out: u8[>..]&) {
    var body: u8[>..] = [];
    codec::write_u32(body, 0); // EnumValues
    codec::write_u32(body, 0); // ChainedSubcommandValues
    codec::write_u32(body, 0); // Suffixes
    codec::write_u32(body, 0); // Enums
    codec::write_u32(body, 0); // ChainedSubcommands
    codec::write_u32(body, 23); // Commands count
    write_avail_cmd(body, "help", "List commands", false, true);
    write_avail_cmd(body, "list", "List online players", false, true);
    write_avail_cmd(body, "lwversion", "Show LivingWorld version", false, true);
    write_avail_cmd(body, "msg", "Private message", false, false);
    write_avail_cmd(body, "me", "Emote in chat", false, false);
    write_avail_cmd(body, "say", "Broadcast message", false, false);
    write_avail_cmd(body, "gamemode", "Change gamemode", true, false);
    write_avail_cmd(body, "tp", "Teleport", true, false);
    write_avail_cmd(body, "give", "Give an item", true, false);
    write_avail_cmd(body, "time", "Set or query time", true, false);
    write_avail_cmd(body, "weather", "Set weather", true, false);
    write_avail_cmd(body, "summon", "Spawn a mob", true, false);
    write_avail_cmd(body, "setblock", "Set a block", true, false);
    write_avail_cmd(body, "fill", "Fill a region with a block", true, false);
    write_avail_cmd(body, "xp", "Manage experience", true, false);
    write_avail_cmd(body, "effect", "Apply or clear status effect", true, false);
    write_avail_cmd(body, "op", "Grant operator status", true, false);
    write_avail_cmd(body, "deop", "Revoke operator status", true, false);
    write_avail_cmd(body, "ops", "List operators", true, true);
    write_avail_cmd(body, "whitelist", "Manage server whitelist", true, false);
    write_avail_cmd(body, "kick", "Kick a player", true, false);
    write_avail_cmd(body, "perm", "Manage RBAC permissions", true, false);
    write_avail_cmd(body, "stop", "Stop the server", true, true);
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
// HasCollision=48, HasGravity=49, Swimming=56), AirSupply, Scale=1.0, AirSupplyMax=300,
// Width=0.6, Height (1.8 standing, 1.5 sneaking, 0.6 swimming) in ascending key order.
// Protocol 2193 EntityMetadata entries encode: key(Varuint32) + type(Varuint32 cereal selector) + legacyType(u8) + value.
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
    var flags: i64 = (one << 48) | (one << 49); // HasCollision | HasGravity
    if on_fire { flags = flags | (one << 0); }
    if sneaking { flags = flags | (one << 1); }
    if sprinting { flags = flags | (one << 3); }
    if breathing { flags = flags | (one << 35); }
    if swimming { flags = flags | (one << 56); }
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

// Protocol 2193 ItemInstance no longer short-circuits on NetworkID == 0:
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

// Decode Protocol 2193 ResourcePackClientResponse (0x08):
// Varuint32(response) + String(name). Returns 0..3 (2=downloadingfinished, 3=resourcepackstackfinished).
// Also accepts legacy 1-byte status (3 -> 2, 4 -> 3) for unit-test compatibility.
fn decode_resource_pack_client_response(body: const u8[:]) -> i32, bool {
    if body.len == 0 { return 0, false; }
    if body.len == 1 {
        let s = body[0] as i32;
        if s == 3 { return 2, true; }
        if s == 4 { return 3, true; }
        return s, true;
    }
    let resp, n1, ok1 = codec::read_i32(body, 0);
    if ok1 && resp >= 0 && resp <= 3 {
        let _, _, ok2 = codec::read_string(body, n1, 64);
        if ok2 { return resp, true; }
    }
    let s = body[0] as i32;
    if s == 3 { return 2, true; }
    if s == 4 { return 3, true; }
    return s, true;
}

// Decode SubChunkRequest (0xAF): Dimension(zz32) + Offsets(u32 cnt, [i8, i8, i8]...) + Position(3x zz32).
