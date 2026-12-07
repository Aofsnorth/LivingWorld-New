// Bedrock Edition 26.66 (Protocol 2225) RakNet Reliability Layer & GamePacket Constants.
// Covers RakNet Connected Ping/Pong, ConnectionRequest/Accepted, FrameSet (0x80..0x8F),
// ACK/NACK (0xC0/0xA0), GamePacket batching (0xFE), and Protocol 2225 packet IDs & wire enums.
//
// Invariants:
// - Pinned exclusively to Bedrock 26.66 (`BEDROCK_WIRE_GAME_VERSION = "1.26.66"`,
//   `BEDROCK_PROTOCOL_VERSION = 2225`); zero legacy protocol version branches.
namespace bedrock_packets;

// RakNet connected packet IDs
const RAK_CONNECTED_PING:        u8 = 0x00;
const RAK_CONNECTED_PONG:        u8 = 0x03;
const RAK_CONN_REQUEST:          u8 = 0x09;
const RAK_CONN_REQUEST_ACCEPTED: u8 = 0x10;
const RAK_NEW_INCOMING_CONN:     u8 = 0x13;
const RAK_DISCONNECT:            u8 = 0x15;
const RAK_INCOMPATIBLE_PROTO:    u8 = 0x19;
const RAK_FRAME_SET_MIN:         u8 = 0x80;
const RAK_NACK:                  u8 = 0xA0;
const RAK_ACK:                   u8 = 0xC0;
const RAK_GAME_BATCH:            u8 = 0xFE;

// RakNet reliability modes
const REL_UNRELIABLE:       u8 = 0;
const REL_RELIABLE:         u8 = 2;
const REL_RELIABLE_ORDERED: u8 = 3;

// Bedrock Game Packet IDs (Bedrock 26.66 / Protocol 2225)
const BEDROCK_PROTOCOL_VERSION: i32 = 2225;
const BEDROCK_WIRE_GAME_VERSION = "1.26.66";
const PK_LOGIN:                       i32 = 0x01;
const PK_PLAY_STATUS:                 i32 = 0x02;
const PK_SERVER_TO_CLIENT_HANDSHAKE:  i32 = 0x03;
const PK_CLIENT_TO_SERVER_HANDSHAKE:  i32 = 0x04;
const PK_DISCONNECT:                  i32 = 0x05;
const PK_RESOURCE_PACKS_INFO:         i32 = 0x06;
const PK_RESOURCE_PACK_STACK:         i32 = 0x07;
const PK_RESOURCE_PACK_CLIENT_RESP:   i32 = 0x08;
const PK_TEXT:                        i32 = 0x09;
const PK_SET_TIME:                    i32 = 0x0A;
const PK_START_GAME:                  i32 = 0x0B;
const PK_ADD_PLAYER:                  i32 = 0x0C;
const PK_ADD_ACTOR:                   i32 = 0x0D;
const PK_REMOVE_ACTOR:                i32 = 0x0E;
const PK_ADD_ITEM_ACTOR:              i32 = 0x0F;
const PK_TAKE_ITEM_ACTOR:             i32 = 0x11;
const PK_MOVE_ACTOR_ABS:              i32 = 0x12;
const PK_MOVE_PLAYER:                 i32 = 0x13;
const PK_UPDATE_BLOCK:                i32 = 0x15;
const PK_LEVEL_EVENT:                 i32 = 0x19;
const PK_BLOCK_EVENT:                 i32 = 0x1A;
const BLOCK_EVENT_BELL_RING:          i32 = 1;
const PK_ACTOR_EVENT:                 i32 = 0x1B;
const PK_MOB_EFFECT:                  i32 = 0x1C;
const PK_UPDATE_ATTRIBUTES:           i32 = 0x1D;
const PK_INVENTORY_TRANSACTION:       i32 = 0x1E;
const PK_MOB_EQUIPMENT:               i32 = 0x1F;
const PK_MOB_ARMOUR_EQUIPMENT:        i32 = 0x20;
const PK_INTERACT:                    i32 = 0x21;
const PK_BLOCK_PICK_REQUEST:          i32 = 0x22;
const PK_PLAYER_ACTION:               i32 = 0x24;
const PK_SET_ACTOR_LINK:              i32 = 0x29;
const INTERACT_LEAVE_VEHICLE:         u8  = 3;
const PK_SET_ACTOR_DATA:              i32 = 0x27;
const PK_SET_ACTOR_MOTION:            i32 = 0x28;
const PK_ANIMATE:                     i32 = 0x2C;
const PK_RESPAWN:                     i32 = 0x2D;
const PK_CONTAINER_OPEN:              i32 = 0x2E;
const PK_CONTAINER_CLOSE:             i32 = 0x2F;
const PK_INVENTORY_CONTENT:           i32 = 0x31;
const PK_INVENTORY_SLOT:              i32 = 0x32;
const PK_CONTAINER_SET_DATA:          i32 = 0x33;
const PK_CRAFTING_DATA:               i32 = 0x34;
const PK_BLOCK_ACTOR_DATA:            i32 = 0x38;
const PK_LEVEL_CHUNK:                 i32 = 0x3A;
const PK_SET_COMMANDS_ENABLED:        i32 = 0x3B;
const PK_CHANGE_DIMENSION:            i32 = 0x3D;
const PK_SET_PLAYER_GAME_TYPE:        i32 = 0x3E;
const PK_PLAYER_LIST:                 i32 = 0x3F;
const PK_REQUEST_CHUNK_RADIUS:        i32 = 0x45;
const PK_CHUNK_RADIUS_UPDATED:        i32 = 0x46;
const PK_BOSS_EVENT:                  i32 = 0x4A;
const BOSS_EVENT_ADD:                 u8  = 0;
const BOSS_EVENT_REMOVE:              u8  = 2;
const BOSS_EVENT_UPDATE_PERCENT:      u8  = 4;
const BOSS_EVENT_UPDATE_NAME:         u8  = 5;
const PK_AVAILABLE_COMMANDS:          i32 = 0x4C;
const PK_COMMAND_REQUEST:             i32 = 0x4D;
const PK_RESOURCE_PACK_DATA_INFO:     i32 = 0x52;
const PK_RESOURCE_PACK_CHUNK_DATA:    i32 = 0x53;
const PK_RESOURCE_PACK_CHUNK_REQUEST: i32 = 0x54;
const PK_TRANSFER:                    i32 = 0x55;
const PK_PLAY_SOUND:                  i32 = 0x56;
const PK_STOP_SOUND:                  i32 = 0x57;
const PK_SET_TITLE:                   i32 = 0x58;
const PK_PLAYER_SKIN:                 i32 = 0x5D;
const PK_MODAL_FORM_REQUEST:          i32 = 0x64; // 100 (ModalFormRequestPacket)
const PK_MODAL_FORM_RESPONSE:         i32 = 0x65; // 101 (ModalFormResponsePacket)
const PK_SET_DEFAULT_GAME_TYPE:       i32 = 0x69;
const PK_REMOVE_OBJECTIVE:            i32 = 0x6A;
const PK_SET_DISPLAY_OBJECTIVE:       i32 = 0x6B;
const PK_SET_SCORE:                   i32 = 0x6C;
const PK_MOVE_ACTOR_DELTA:            i32 = 0x6F;
const PK_SET_SCOREBOARD_IDENTITY:     i32 = 0x70;
const PK_SET_LOCAL_PLAYER_INIT:       i32 = 0x71;
const PK_SPAWN_PARTICLE_EFFECT:       i32 = 0x76;
const PK_NET_CHUNK_PUBLISHER_UPDATE:  i32 = 0x79;
const PK_LEVEL_SOUND_EVENT:           i32 = 0x7B;
const PK_CLIENT_CACHE_STATUS:         i32 = 0x81;
const PK_NETWORK_SETTINGS:            i32 = 0x8F;
const PK_PLAYER_AUTH_INPUT:           i32 = 0x90;
const PK_CREATIVE_CONTENT:            i32 = 0x91;
const PK_ITEM_STACK_REQUEST:          i32 = 0x93;
const PK_ITEM_STACK_RESPONSE:         i32 = 0x94;
const PK_PACKET_VIOLATION_WARNING:    i32 = 0x9C;
const PK_CAMERA_SHAKE:                i32 = 0x9F; // 159 (CameraShakePacket)
const PK_PLAYER_FOG:                  i32 = 0xA0; // 160 (PlayerFogPacket)
const PK_ITEM_REGISTRY:               i32 = 0xA2;
const PK_SYNC_ACTOR_PROPERTY:         i32 = 0xA5;
const PK_SUB_CHUNK:                   i32 = 0xAE;
const PK_SUB_CHUNK_REQUEST:           i32 = 0xAF;
const PK_REQUEST_ABILITY:             i32 = 0xB8;
const PK_REQUEST_PERMISSIONS:         i32 = 0xB9;
const PK_TOAST_REQUEST:               i32 = 0xBA;
const PK_UPDATE_ABILITIES:            i32 = 0xBB;
const PK_UPDATE_ADVENTURE_SETTINGS:   i32 = 0xBC;
const PK_DEATH_INFO:                  i32 = 0xBD;
const PK_REQUEST_NETWORK_SETTINGS:    i32 = 0xC1;
const PK_CAMERA_INSTRUCTION:          i32 = 300; // 0x12C (CameraInstructionPacket)
const PK_SET_HUD:                     i32 = 308; // 0x134 (SetHudPacket)
const PK_SERVERBOUND_LOADING_SCREEN:  i32 = 312;
const PK_JIGSAW_STRUCTURE_DATA:       i32 = 313;
const PK_VOXEL_SHAPES:                i32 = 337;
// Optional Bedrock 26.66 (Protocol 2225) packet IDs (353..360)
const PK_MATCHMAKING_STATE:         i32 = 353;
const PK_SB_STONECUTTER_SET_RECIPE: i32 = 354;
const PK_CB_STONECUTTER_SET_RECIPE: i32 = 355;
const PK_MATCHMAKING_CANCEL:        i32 = 356;
const PK_SET_PASSENGER_OF_BLOCK:    i32 = 357;
const PK_SB_CURSOR_ITEM_DRAG:       i32 = 358;
const PK_CB_PLAY_AUDIO_CONTENT:     i32 = 359;
const PK_SB_REGISTER_AUDIO_CONTENT: i32 = 360;

// PlayStatus codes
const PLAY_STATUS_LOGIN_SUCCESS: i32 = 0;
const PLAY_STATUS_PLAYER_SPAWN:  i32 = 3;

// Respawn 3-way handshake states
const RESPAWN_SEARCHING:    u8 = 0;
const RESPAWN_READY:        u8 = 1;
const RESPAWN_CLIENT_READY: u8 = 2;

// Interact & Animate action constants
const INTERACT_OPEN_INVENTORY: u8 = 6;
const ANIMATE_SWING_ARM:       u8 = 1;

// SetTitle (0x58) action types (Protocol 2225 / v1.26.66)
const TITLE_CLEAR:         i32 = 0;
const TITLE_RESET:         i32 = 1;
const TITLE_SET_TITLE:     i32 = 2;
const TITLE_SET_SUBTITLE:  i32 = 3;
const TITLE_ACTIONBAR:     i32 = 4;
const TITLE_SET_DURATIONS: i32 = 5;

// Mojang 2225 Text categories and variants (tip is distinct from systemMessage)
const TEXT_MESSAGE_ONLY:      u8 = 0;
const TEXT_CAT_AUTHORED:      u8 = 1;
const TEXT_CAT_PARAM:         u8 = 2;
const TEXT_TYPE_CHAT:         u8 = 1;
const TEXT_TYPE_TRANSLATION:  u8 = 2;
const TEXT_TIP:               u8 = 5;
const TEXT_TYPE_SYSTEM:       u8 = 6;
const TEXT_TYPE_WHISPER:      u8 = 7;
const TEXT_TYPE_ANNOUNCEMENT: u8 = 8;

// PlayerAction action type constants (Protocol 2225 / v1.26.66)
const PLAYER_ACTION_START_BREAK:          i32 = 0;
const PLAYER_ACTION_ABORT_BREAK:          i32 = 1;
const PLAYER_ACTION_STOP_BREAK:           i32 = 2;
const PLAYER_ACTION_RESPAWN:              i32 = 7;
const PLAYER_ACTION_JUMP:                 i32 = 8;
const PLAYER_ACTION_START_SPRINT:         i32 = 9;
const PLAYER_ACTION_STOP_SPRINT:          i32 = 10;
const PLAYER_ACTION_START_SNEAK:          i32 = 11;
const PLAYER_ACTION_STOP_SNEAK:           i32 = 12;
const PLAYER_ACTION_CREATIVE_DESTROY:     i32 = 13;
const PLAYER_ACTION_CHANGE_DIMENSION_ACK: i32 = 14;
const PLAYER_ACTION_CRACK_BREAK:          i32 = 18;
const PLAYER_ACTION_START_SWIM:           i32 = 21;
const PLAYER_ACTION_STOP_SWIM:            i32 = 22;
const PLAYER_ACTION_PREDICT_DESTROY:      i32 = 26;
const PLAYER_ACTION_CONTINUE_DESTROY:     i32 = 27;
const PLAYER_ACTION_MISSED_SWING:         i32 = 31;
const PLAYER_ACTION_START_FLYING:         i32 = 34;
const PLAYER_ACTION_STOP_FLYING:          i32 = 35;

// Bedrock 26.66 (Protocol 2225) dimension wire IDs (ChangeDimension 0x3D)
const BEDROCK_DIM_OVERWORLD: i32 = 0;
const BEDROCK_DIM_NETHER:    i32 = 1;
const BEDROCK_DIM_END:       i32 = 2;

// ServerboundLoadingScreenPacket (312) packet type constants
const LOADING_SCREEN_TYPE_UNKNOWN: i32 = 0;
const LOADING_SCREEN_TYPE_START:   i32 = 1;
const LOADING_SCREEN_TYPE_END:     i32 = 2;

// LevelEvent IDs for block breaking, anvil impacts, weather, and cracking
const LEVEL_EVENT_SOUND_ANVIL_BROKEN:  i32 = 1020;
const LEVEL_EVENT_SOUND_ANVIL_LAND:    i32 = 1022;
const LEVEL_EVENT_DESTROY_BLOCK:       i32 = 2001;
const LEVEL_EVENT_START_RAIN:          i32 = 3001;
const LEVEL_EVENT_START_THUNDER:       i32 = 3002;
const LEVEL_EVENT_STOP_RAIN:           i32 = 3003;
const LEVEL_EVENT_STOP_THUNDER:        i32 = 3004;
const LEVEL_EVENT_WEATHER_SMOOTH_DATA: i32 = 10000;
const LEVEL_EVENT_WEATHER_MAX_DATA:    i32 = 65535;
const LEVEL_EVENT_START_CRACK:         i32 = 3600;
const LEVEL_EVENT_STOP_CRACK:          i32 = 3601;
const LEVEL_EVENT_UPDATE_CRACK:        i32 = 3602;

// Protocol 2225 Container IDs for ItemStackRequest/Response (v1.26.66)
const CONTAINER_ARMOR:                    u8 = 6;
const CONTAINER_LEVEL_ENTITY:             u8 = 7;
const CONTAINER_COMBINED:                 u8 = 12;
const CONTAINER_CRAFTING_INPUT:           u8 = 13;
const CONTAINER_FURNACE_FUEL:             u8 = 24;
const CONTAINER_FURNACE_INGREDIENT:       u8 = 25;
const CONTAINER_FURNACE_RESULT:           u8 = 26;
const CONTAINER_HORSE_EQUIP:              u8 = 27;
const CONTAINER_HOTBAR_AND_INVENTORY:     u8 = CONTAINER_COMBINED; // CombinedHotbarAndInventoryContainer = 12 (27 is HorseEquipContainer)
const CONTAINER_HOTBAR:                   u8 = 28;
const CONTAINER_INVENTORY:                u8 = 29;
const CONTAINER_SHULKER_BOX:              u8 = 30;
const CONTAINER_OFFHAND:                  u8 = 34;
const CONTAINER_BLAST_FURNACE_INGREDIENT: u8 = 45;
const CONTAINER_SMOKER_INGREDIENT:        u8 = 46;
const CONTAINER_BARREL:                   u8 = 58;
const CONTAINER_CURSOR:                   u8 = 59;
const CONTAINER_CREATED_OUTPUT:           u8 = 60;

// StackRequestAction IDs and Response statuses (Protocol 2225 / v1.26.66)
const STACK_ACT_TAKE:                         u8 = 0;
const STACK_ACT_PLACE:                        u8 = 1;
const STACK_ACT_SWAP:                         u8 = 2;
const STACK_ACT_DROP:                         u8 = 3;
const STACK_ACT_DESTROY:                      u8 = 4;
const STACK_ACT_CONSUME:                      u8 = 5;
const STACK_ACT_CREATE:                       u8 = 6;
const STACK_ACT_LAB_TABLE_COMBINE:            u8 = 9;
const STACK_ACT_BEACON_PAYMENT:               u8 = 10;
const STACK_ACT_MINE_BLOCK:                   u8 = 11;
const STACK_ACT_CRAFT_RECIPE:                 u8 = 12;
const STACK_ACT_CRAFT_RECIPE_AUTO:            u8 = 13;
const STACK_ACT_CRAFT_CREATIVE:               u8 = 14;
const STACK_ACT_CRAFT_RECIPE_OPTIONAL:        u8 = 15;
const STACK_ACT_CRAFT_GRINDSTONE:             u8 = 16;
const STACK_ACT_CRAFT_LOOM:                   u8 = 17;
const STACK_ACT_CRAFT_RESERVED:               u8 = 18;
const STACK_ACT_CRAFT_RESULTS_DEPRECATED_ALT: u8 = 19; // CraftNonImplementedDeprecated (0 bytes)
const STACK_ACT_CRAFT_RESULTS_DEPRECATED:     u8 = 20;
const STACK_RESP_STATUS_OK:                   u8 = 0;
const STACK_RESP_STATUS_ERROR:                u8 = 1;

// InventoryTransaction types
const INV_TX_NORMAL:            i32 = 0;
const INV_TX_MISMATCH:          i32 = 1;
const INV_TX_USE_ITEM:          i32 = 2;
const INV_TX_USE_ITEM_ON_ACTOR: i32 = 3;
const INV_TX_RELEASE_ITEM:      i32 = 4;

// Protocol 2225 ActorEvent (0x1B) event type constants
const ACTOR_EVENT_HURT:  u8 = 2;
const ACTOR_EVENT_DEATH: u8 = 3;

// Protocol 2225 EntityMetadata flag bit indices (v1.26.66)
const ENTITY_FLAG_ON_FIRE:       i64 = 0;
const ENTITY_FLAG_SNEAKING:      i64 = 1;
const ENTITY_FLAG_SPRINTING:     i64 = 3;
const ENTITY_FLAG_IGNITED:       i64 = 10;
const ENTITY_FLAG_BABY:          i64 = 11;
const ENTITY_FLAG_CAN_CLIMB:     i64 = 19;
const ENTITY_FLAG_ANGRY:         i64 = 25;
const ENTITY_FLAG_BREATHING:     i64 = 35;
const ENTITY_FLAG_HAS_COLLISION: i64 = 48;
const ENTITY_FLAG_HAS_GRAVITY:   i64 = 49;
const ENTITY_FLAG_SPIN_ATTACK:   i64 = 56; // EntityDataFlagDamageNearbyMobs (Riptide spin)
const ENTITY_FLAG_SWIMMING:      i64 = 57; // EntityDataFlagSwimming

// Protocol 2225 EntityMetadata data keys and wire types
const ENTITY_DATA_FLAGS:            u32 = 0;
const ENTITY_DATA_VARIANT:          u32 = 2;
const ENTITY_DATA_NAME:             u32 = 4;
const ENTITY_DATA_AIR_SUPPLY:       u32 = 7;
const ENTITY_DATA_SCALE:            u32 = 38;
const ENTITY_DATA_AIR_SUPPLY_MAX:   u32 = 42;
const ENTITY_DATA_BB_WIDTH:         u32 = 53;
const ENTITY_DATA_BB_HEIGHT:        u32 = 54;
const ENTITY_DATA_FUSE_TIME:        u32 = 55;
const ENTITY_DATA_ALWAYS_SHOW_NAME: u32 = 81;

const ENTITY_DATA_TYPE_BYTE:   u32 = 0;
const ENTITY_DATA_TYPE_INT16:  u32 = 1;
const ENTITY_DATA_TYPE_INT32:  u32 = 2;
const ENTITY_DATA_TYPE_FLOAT:  u32 = 3;
const ENTITY_DATA_TYPE_STRING: u32 = 4;
const ENTITY_DATA_TYPE_INT64:  u32 = 7;

// NBT wire tag IDs (NetworkLittleEndian & LittleEndian)
const NBT_TAG_END:      u8 = 0;
const NBT_TAG_BYTE:     u8 = 1;
const NBT_TAG_INT:      u8 = 3;
const NBT_TAG_STRING:   u8 = 8;
const NBT_TAG_LIST:     u8 = 9;
const NBT_TAG_COMPOUND: u8 = 10;

// SubChunk storage & heightmap wire constants
const SUBCHUNK_STORAGE_V8:              u8  = 8;
const SUBCHUNK_STORAGE_V9:              u8  = 9;
const HEIGHTMAP_NO_DATA:                u8  = 0;
const HEIGHTMAP_HAS_DATA:               u8  = 1;
const HEIGHTMAP_TOO_HIGH:               u8  = 2;
const HEIGHTMAP_TOO_LOW:                u8  = 3;
const UPDATE_BLOCK_FLAGS_NEIGHBORS_NET: u32 = 3;

// Ability layer & permission constants
const PLAYER_PERM_MEMBER:   u8  = 1;
const PLAYER_PERM_OPERATOR: u8  = 2;
const CMD_PERM_NORMAL:      u8  = 0;
const CMD_PERM_OPERATOR:    u8  = 1;
const ABILITY_LAYER_BASE:   u16 = 1;
const ABILITY_ALL_MASK:     u32 = 0xFFFFF;

// ModalFormResponse (0x65 / 101) cancel reasons (Protocol 2225 ModalFormCancelReason)
const MODAL_FORM_CANCEL_USER_CLOSED: u8 = 0;
const MODAL_FORM_CANCEL_USER_BUSY:   u8 = 1;

// CameraShake (0x9F / 159) type and action enums (Protocol 2225 CameraShakeType / CameraShakeAction)
const CAMERA_SHAKE_TYPE_POSITIONAL: u8 = 0;
const CAMERA_SHAKE_TYPE_ROTATIONAL: u8 = 1;
const CAMERA_SHAKE_ACTION_ADD:      u8 = 0;
const CAMERA_SHAKE_ACTION_STOP:     u8 = 1;

// SetHud (308 / 0x134) element and visibility enums (Protocol 2225 HudElement / HudVisibility)
const HUD_ELEM_PAPER_DOLL:     i32 = 0;
const HUD_ELEM_ARMOR:          i32 = 1;
const HUD_ELEM_TOOL_TIPS:      i32 = 2;
const HUD_ELEM_TOUCH_CONTROLS: i32 = 3;
const HUD_ELEM_CROSSHAIR:      i32 = 4;
const HUD_ELEM_HOT_BAR:        i32 = 5;
const HUD_ELEM_HEALTH:         i32 = 6;
const HUD_ELEM_PROGRESS_BAR:   i32 = 7;
const HUD_ELEM_HUNGER:         i32 = 8;
const HUD_ELEM_AIR_BUBBLES:    i32 = 9;
const HUD_ELEM_HORSE_HEALTH:   i32 = 10;
const HUD_ELEM_STATUS_EFFECTS: i32 = 11;
const HUD_ELEM_ITEM_TEXT:      i32 = 12;
const HUD_VISIBILITY_HIDE:     i32 = 0;
const HUD_VISIBILITY_RESET:    i32 = 1;
