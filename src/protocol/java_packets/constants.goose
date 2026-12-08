// Java Edition 26.3 (Protocol 777) wire packet constants, registry IDs, and shared helpers.
//
// Invariants:
// - All packet IDs, entity metadata indices/types, entity type IDs, attribute registry IDs, and
//   Brigadier command argument parser IDs are pinned exclusively to Java 26.3 (Protocol 777).
// - Zero legacy multi-version constants; callers must reference these named constants rather than
//   hardcoding raw wire IDs.
namespace java_packets;

import std;

// Java 26.3 Entity Metadata Indices (Avatar class between LivingEntity & Player)
const META_INDEX_FLAGS:               u8 = 0;
const META_INDEX_AIR_SUPPLY:          u8 = 1;
const META_INDEX_POSE:                u8 = 6;
const META_INDEX_TICKS_FROZEN:        u8 = 7;
const META_INDEX_ITEM_ENTITY:         u8 = 8;
const META_INDEX_TNT_FUSE:            u8 = 8;
const META_INDEX_HEALTH:              u8 = 9;
const META_INDEX_EFFECT_PARTICLES:    u8 = 10;
const META_INDEX_MAIN_HAND:           u8 = 15;
const META_INDEX_SKIN_PARTS:          u8 = 16;
const META_INDEX_AGEABLE_BABY:        u8 = 16;
const META_INDEX_SLIME_SIZE:          u8 = 16;
const META_INDEX_CREEPER_SWELL_DIR:   u8 = 16;
const META_INDEX_ABSORPTION:          u8 = 17;
const META_INDEX_AGE_LOCKED:          u8 = 17; // Java 26.3 AgeableMob.AGE_LOCKED
const META_INDEX_HORSE_FLAGS:         u8 = 18;
const META_INDEX_SHEEP_WOOL:          u8 = 18;
const META_INDEX_TAMEABLE_FLAGS:      u8 = 18;
const META_INDEX_CREEPER_IGNITED:     u8 = 18;
const META_INDEX_WOLF_ANGER_END_TIME: u8 = 22;
const META_TERMINATOR:                u8 = 0xFF;

const META_TYPE_BYTE:          i32 = 0;
const META_TYPE_VARINT:        i32 = 1;
const META_TYPE_VARLONG:       i32 = 2;
const META_TYPE_FLOAT:         i32 = 3;
const META_TYPE_ITEM_STACK:    i32 = 7;
const META_TYPE_BOOL:          i32 = 8;
const META_TYPE_PARTICLE_LIST: i32 = 17;
const META_TYPE_POSE:          i32 = 20;
const META_TYPE_HUMANOID_ARM:  i32 = 42;

const ENTITY_FLAG_ON_FIRE:     u8 = 0x01;
const ENTITY_FLAG_SNEAKING:    u8 = 0x02;
const ENTITY_FLAG_SPRINTING:   u8 = 0x08;
const ENTITY_FLAG_SWIMMING:    u8 = 0x10;
const ENTITY_FLAG_INVISIBLE:   u8 = 0x20;
const ENTITY_FLAG_GLOWING:     u8 = 0x40;
const ENTITY_FLAG_FALL_FLYING: u8 = 0x80;

const HORSE_FLAG_TAMED:      u8 = 0x02;
const SHEEP_FLAG_SHEARED:    u8 = 0x10;
const TAMEABLE_FLAG_SITTING: u8 = 0x01;
const TAMEABLE_FLAG_TAMED:   u8 = 0x04;

const POSE_STANDING:    i32 = 0;
const POSE_FALL_FLYING: i32 = 1;
const POSE_SLEEPING:    i32 = 2;
const POSE_SWIMMING:    i32 = 3;
const POSE_CROUCHING:   i32 = 5;
const POSE_DYING:       i32 = 7;

// Observed Java 26.3 entity event statuses for death and drowning feedback.
const ENTITY_EVENT_DEATH:            u8 = 3;
const ENTITY_EVENT_DEATH_POOF:       u8 = 60;
const ENTITY_EVENT_DROWNING_BUBBLES: u8 = 67;

// Java 26.3 minecraft:entity_type IDs for non-mob entities
const ENTITY_TYPE_FALLING_BLOCK: i32 = 52;
const ENTITY_TYPE_ITEM:          i32 = 72;
const ENTITY_TYPE_TNT:           i32 = 136;
const ENTITY_TYPE_PLAYER:        i32 = 159;

// Equipment slots & swing animation defaults
const EQUIP_SLOT_MAIN_HAND:   u8  = 0;
const EQUIP_SLOT_OFF_HAND:    u8  = 1;
const EQUIP_SLOT_FEET:        u8  = 2;
const EQUIP_SLOT_LEGS:        u8  = 3;
const EQUIP_SLOT_CHEST:       u8  = 4;
const EQUIP_SLOT_HEAD:        u8  = 5;
const EQUIP_SLOT_BODY:        u8  = 6;
const EQUIP_SLOT_SADDLE:      u8  = 7;
const SWING_TYPE_WHACK:       i32 = 1;
const SWING_DEFAULT_DURATION: i32 = 6;

// ClientboundPlayerInfoUpdatePacket action bitmasks
const PLAYER_INFO_ACTION_GAMEMODE: u8 = 0x04;
const PLAYER_INFO_ACTION_LISTED:   u8 = 0x08;
const PLAYER_INFO_ACTION_LATENCY:  u8 = 0x10;
const PLAYER_INFO_ACTION_ALL:      u8 = 0xFF;

// Registry IDs from the official Java 26.3 attribute report & effect feedback colors
const ATTRIBUTE_ARMOR:                    i32 = 1;
const ATTRIBUTE_ATTACK_DAMAGE:            i32 = 3;
const ATTRIBUTE_ATTACK_SPEED:             i32 = 5;
const ATTRIBUTE_BLOCK_INTERACTION_RANGE:  i32 = 8;
const ATTRIBUTE_ENTITY_INTERACTION_RANGE: i32 = 13;
const ATTRIBUTE_FLYING_SPEED:             i32 = 15;
const ATTRIBUTE_FOLLOW_RANGE:             i32 = 16;
const ATTRIBUTE_KNOCKBACK_RESISTANCE:     i32 = 20;
const ATTRIBUTE_MAX_HEALTH:               i32 = 23;
const ATTRIBUTE_MOVEMENT_SPEED:           i32 = 26;
const ATTRIBUTE_SCALE:                    i32 = 30;
const ATTRIBUTE_MOD_OP_ADD_VALUE:         u8  = 0;

const INSTANT_HEALTH_PARTICLE_COLOR:   u32 = 0xFFF82423;
const ABSORPTION_PARTICLE_COLOR:       u32 = 0xFF2552A5;
const COMMAND_EFFECT_FLAGS:            u8  = 0x0E;
const PARTICLE_TYPE_EXPLOSION_EMITTER: i32 = 29;

// LpVec3 scale and precision bounds (Java 26.3 codec)
const LP_VEC3_MAX: f64 = 17179869183.0;
const LP_VEC3_MIN: f64 = 1.0 / 32766.0;

// World clocks, border, abilities, and weather GameEvents
const WORLD_CLOCK_OVERWORLD:         i32 = 0;
const WORLD_CLOCK_THE_END:           i32 = 1;
const BORDER_MAX_COORD:              i32 = 29999984;
const BORDER_DEFAULT_WARNING_BLOCKS: i32 = 5;
const BORDER_DEFAULT_WARNING_TICKS:  i32 = 300;

const ABILITY_FLAGS_CREATIVE:  u8  = 0x0D; // invulnerable | allowFlying | instabuild
const ABILITY_FLAGS_SPECTATOR: u8  = 0x07; // invulnerable | flying | allowFlying
const DEFAULT_FLYING_SPEED:    f32 = 0.05;
const DEFAULT_WALKING_SPEED:   f32 = 0.1;

const GAME_EVENT_BEGIN_RAIN:        u8 = 1;
const GAME_EVENT_END_RAIN:          u8 = 2;
const GAME_EVENT_RAIN_LEVEL:        u8 = 7;
const GAME_EVENT_THUNDER_LEVEL:     u8 = 8;
const GAME_EVENT_IMMEDIATE_RESPAWN: u8 = 11;

// Containers, data components, recipe book, and advancement flags
const DATA_COMP_DAMAGE_ID:          i32 = 3;
const DATA_COMP_POTION_CONTENTS_ID: i32 = 53;

const JAVA_RBC_BUILDING_BLOCKS: i32 = 0;
const JAVA_RBC_REDSTONE:        i32 = 1;
const JAVA_RBC_EQUIPMENT:       i32 = 2;
const JAVA_RBC_MISC:            i32 = 3;

const JAVA_SLOT_DISPLAY_EMPTY:     i32 = 0;
const JAVA_SLOT_DISPLAY_ITEM:      i32 = 4;
const JAVA_SLOT_DISPLAY_COMPOSITE: i32 = 10;

const ADV_FLAG_HAS_BACKGROUND: i32 = 0x01;
const ADV_FLAG_SHOW_TOAST:     i32 = 0x02;
const ADV_FLAG_HIDDEN:         i32 = 0x04;

// Exact Java 26.3 (Protocol 777) minecraft:command_argument_type registry IDs.
const JCMD_PARSER_BOOL:                i32 = 0;  // brigadier:bool
const JCMD_PARSER_FLOAT:               i32 = 1;  // brigadier:float
const JCMD_PARSER_INT:                 i32 = 3;  // brigadier:integer
const JCMD_PARSER_STRING:              i32 = 5;  // brigadier:string
const JCMD_PARSER_ENTITY:              i32 = 6;  // minecraft:entity
const JCMD_PARSER_GAME_PROFILE:        i32 = 7;  // minecraft:game_profile
const JCMD_PARSER_BLOCK_POS:           i32 = 8;  // minecraft:block_pos
const JCMD_PARSER_VEC3:                i32 = 10; // minecraft:vec3
const JCMD_PARSER_BLOCK_STATE:         i32 = 12; // minecraft:block_state
const JCMD_PARSER_ITEM_STACK:          i32 = 14; // minecraft:item_stack
const JCMD_PARSER_ITEM_PREDICATE:      i32 = 15; // minecraft:item_predicate
const JCMD_PARSER_MESSAGE:             i32 = 20; // minecraft:message
const JCMD_PARSER_PARTICLE:            i32 = 27; // minecraft:particle
const JCMD_PARSER_RESOURCE_LOCATION:   i32 = 36; // minecraft:resource_location
const JCMD_PARSER_GAMEMODE:            i32 = 42; // minecraft:gamemode
const JCMD_PARSER_RESOURCE_OR_TAG_KEY: i32 = 45; // minecraft:resource_or_tag_key
const JCMD_PARSER_RESOURCE:            i32 = 46; // minecraft:resource
const JCMD_PARSER_RESOURCE_KEY:        i32 = 47; // minecraft:resource_key

// Handshake, Status & Login Packet IDs and Intents (exact 26.3 / Protocol 777)
const SB_HS_INTENTION:    i32 = 0;
const HS_INTENT_STATUS:   i32 = 1;
const HS_INTENT_LOGIN:    i32 = 2;
const HS_INTENT_TRANSFER: i32 = 3;

const SB_STATUS_REQUEST:  i32 = 0;
const SB_STATUS_PING:     i32 = 1;
const CB_STATUS_RESPONSE: i32 = 0;
const CB_STATUS_PONG:     i32 = 1;

const CB_LOGIN_DISCONNECT:  i32 = 0;
const CB_LOGIN_HELLO:       i32 = 1;
const CB_LOGIN_FINISHED:    i32 = 2;
const CB_LOGIN_COMPRESSION: i32 = 3;

const SB_LOGIN_HELLO: i32 = 0;
const SB_LOGIN_KEY:   i32 = 1;
const SB_LOGIN_ACK:   i32 = 3;

// Clientbound Configuration Packet IDs (exact 26.3 / Protocol 777)
const CB_CFG_COOKIE_REQUEST:          i32 = 0;
const CB_CFG_CUSTOM_PAYLOAD:          i32 = 1;
const CB_CFG_DISCONNECT:              i32 = 2;
const CB_CFG_FINISH:                  i32 = 3;
const CB_CFG_KEEP_ALIVE:              i32 = 4;
const CB_CFG_PING:                    i32 = 5;
const CB_CFG_REGISTRY_DATA:           i32 = 7;
const CB_CFG_RESOURCE_PACK_POP:       i32 = 8;
const CB_CFG_RESOURCE_PACK_PUSH:      i32 = 9;
const CB_CFG_UPDATE_ENABLED_FEATURES: i32 = 13;
const CB_CFG_UPDATE_TAGS:             i32 = 14;
const CB_CFG_KNOWN_PACKS:             i32 = 15;

// Serverbound Configuration Packet IDs (exact 26.3 / Protocol 777)
const SB_CFG_CLIENT_INFO:    i32 = 0;
const SB_CFG_CUSTOM_PAYLOAD: i32 = 2;
const SB_CFG_FINISH:         i32 = 3;
const SB_CFG_KEEP_ALIVE:     i32 = 4;
const SB_CFG_PONG:           i32 = 5;
const SB_CFG_RESOURCE_PACK:  i32 = 6;
const SB_CFG_KNOWN_PACKS:    i32 = 7;

// Java 26.3 Serverbound ResourcePackResponse status codes
const RP_STATUS_SUCCESSFULLY_LOADED: i32 = 0;
const RP_STATUS_DECLINED:            i32 = 1;
const RP_STATUS_FAILED_DOWNLOAD:     i32 = 2;
const RP_STATUS_ACCEPTED:            i32 = 3;
const RP_STATUS_DOWNLOADED:          i32 = 4;
const RP_STATUS_INVALID_URL:         i32 = 5;
const RP_STATUS_FAILED_RELOAD:       i32 = 6;
const RP_STATUS_DISCARDED:           i32 = 7;

// Clientbound Play Packet IDs (exact 26.3 / Protocol 777)
const CB_PLAY_BUNDLE_DELIMITER:        i32 = 0;
const CB_PLAY_SPAWN_ENTITY:            i32 = 1;
const CB_PLAY_ANIMATE:                 i32 = 2;
const CB_PLAY_BLOCK_CHANGED_ACK:       i32 = 4;
const CB_PLAY_BLOCK_DESTRUCTION:       i32 = 5;
const CB_PLAY_BLOCK_EVENT:             i32 = 7;
const CB_PLAY_BLOCK_UPDATE:            i32 = 8;
const JAVA_BLOCK_ID_BELL:              i32 = 938;
const CB_PLAY_CHANGE_DIFFICULTY:       i32 = 10;
const CB_PLAY_CHUNK_BATCH_FIN:         i32 = 11;
const CB_PLAY_CHUNK_BATCH_START:       i32 = 12;
const CB_PLAY_CLEAR_TITLES:            i32 = 14;
const CB_PLAY_COMMANDS:                i32 = 16;
const CB_PLAY_CONTAINER_CLOSE:         i32 = 17;
const CB_PLAY_SET_CONTENT:             i32 = 18;
const CB_PLAY_SET_DATA:                i32 = 19;
const CB_PLAY_SET_SLOT:                i32 = 20;
const CB_PLAY_DAMAGE_EVENT:            i32 = 25;
const CB_PLAY_ENTITY_EVENT:            i32 = 34;
const CB_PLAY_ENTITY_POS_SYNC:         i32 = 35;
const CB_PLAY_EXPLODE:                 i32 = 36;
const CB_PLAY_FORGET_CHUNK:            i32 = 38;
const CB_PLAY_GAME_EVENT:              i32 = 39;
const CB_PLAY_HURT_ANIM:               i32 = 43;
const CB_PLAY_INITIALIZE_BORDER:       i32 = 44;
const CB_PLAY_KEEP_ALIVE:              i32 = 45;
const CB_PLAY_CHUNK_DATA:              i32 = 46;
const CB_PLAY_LEVEL_EVENT:             i32 = 47;
const LEVEL_EVENT_SOUND_ANVIL_BROKEN:  i32 = 1029;
const LEVEL_EVENT_SOUND_ANVIL_LAND:    i32 = 1031;
const CB_PLAY_LEVEL_PARTICLES:         i32 = 48;
const CB_PLAY_LOGIN:                   i32 = 50;
const CB_PLAY_MOVE_ENTITY_POS:         i32 = 54;
const CB_PLAY_MOVE_ENTITY_POS_ROT:     i32 = 55;
const CB_PLAY_MOVE_ENTITY_ROT:         i32 = 57;
const CB_PLAY_OPEN_SCREEN:             i32 = 60;
const CB_PLAY_PLAYER_ABILITIES:        i32 = 65;
const CB_PLAY_PLAYER_COMBAT_KILL:      i32 = 69;
const CB_PLAY_PLAYER_INFO_REM:         i32 = 70;
const CB_PLAY_PLAYER_INFO_ADD:         i32 = 71;
const CB_PLAY_SYNC_POS:                i32 = 73;
const CB_PLAY_RECIPE_BOOK_ADD:         i32 = 75;
const CB_PLAY_RECIPE_BOOK_SETTINGS:    i32 = 77;
const CB_PLAY_REMOVE_ENTITIES:         i32 = 78;
const CB_PLAY_REMOVE_MOB_EFFECT:       i32 = 79;
const CB_PLAY_POST_EFFECTS:            i32 = 83;
const CB_PLAY_RESPAWN:                 i32 = 84;
const CB_PLAY_ROTATE_HEAD:             i32 = 85;
const CB_PLAY_SELECT_ADVANCEMENTS_TAB: i32 = 87;
const CB_PLAY_SET_BORDER_SIZE:         i32 = 92;
const CB_PLAY_SET_CHUNK_CENTER:        i32 = 96;
const CB_PLAY_SET_CHUNK_RADIUS:        i32 = 97;
const CB_PLAY_SET_CURSOR_ITEM:         i32 = 98;
const CB_PLAY_SET_DEFAULT_SPAWN:       i32 = 99;
const CB_PLAY_ENTITY_META:             i32 = 101;
const CB_PLAY_SET_ENTITY_MOTION:       i32 = 103;
const CB_PLAY_SET_EQUIPMENT:           i32 = 104;
const CB_PLAY_SET_EXPERIENCE:          i32 = 105;
const CB_PLAY_SET_HEALTH:              i32 = 106;
const CB_PLAY_SET_HELD_SLOT:           i32 = 107;
const CB_PLAY_SET_PASSENGERS:          i32 = 109;
const CB_PLAY_SET_SIM_DIST:            i32 = 113;
const CB_PLAY_UPDATE_TIME:             i32 = 115;
const CB_PLAY_SOUND_ENTITY:            i32 = 118;
const CB_PLAY_SOUND:                   i32 = 119;
const CB_PLAY_STOP_SOUND:              i32 = 121;
const CB_PLAY_SWING_ANIMATION:         i32 = 123;
const CB_PLAY_SYSTEM_CHAT:             i32 = 124;
const CB_PLAY_TAKE_ITEM_ENTITY:        i32 = 127;
const CB_PLAY_ENTITY_TELEPORT:         i32 = 128;
const CB_PLAY_TICKING_STATE:           i32 = 130;
const CB_PLAY_TICKING_STEP:            i32 = 131;
const CB_PLAY_UPDATE_ADVANCEMENTS:     i32 = 133;
const CB_PLAY_UPDATE_ATTRIBUTES:       i32 = 134;
const CB_PLAY_UPDATE_MOB_EFFECT:       i32 = 135;
const CB_PLAY_UPDATE_RECIPES:          i32 = 136;
const CB_PLAY_WAYPOINT:                i32 = 141;

// Serverbound Play Packet IDs (exact 26.3 / Protocol 777)
const SB_PLAY_ACCEPT_TELEPORT:      i32 = 0;
const SB_PLAY_ATTACK:               i32 = 1;
const SB_PLAY_CHAT_CMD:             i32 = 7;
const SB_PLAY_CHAT_CMD_SIGNED:      i32 = 8;
const SB_PLAY_CHAT_MSG:             i32 = 9;
const SB_PLAY_CLIENT_CMD:           i32 = 12;
const SB_PLAY_CLIENT_INFO:          i32 = 14;
const SB_PLAY_CONTAINER_BTN_CLICK:  i32 = 17;
const SB_PLAY_CONTAINER_CLICK:      i32 = 18;
const SB_PLAY_CONTAINER_CLOSE:      i32 = 19;
const SB_PLAY_INTERACT:             i32 = 26;
const SB_PLAY_KEEP_ALIVE:           i32 = 28;
const SB_PLAY_MOVE_POS:             i32 = 30;
const SB_PLAY_MOVE_POS_ROT:         i32 = 31;
const SB_PLAY_MOVE_ROT:             i32 = 32;
const SB_PLAY_MOVE_STATUS:          i32 = 33;
const SB_PLAY_MOVE_VEHICLE:         i32 = 34;
const SB_PLAY_PICK_ITEM_FROM_BLOCK: i32 = 36;
const SB_PLAY_PLAYER_ABILITIES:     i32 = 40;
const SB_PLAY_PLAYER_ACTION:        i32 = 41;
const SB_PLAY_PLAYER_COMMAND:       i32 = 42;
const SB_PLAY_PLAYER_INPUT:         i32 = 43;
const SB_PLAY_PUNCH:                i32 = 46;
const SB_PLAY_SEEN_ADVANCEMENTS:    i32 = 51;
const SB_PLAY_SET_HELD:             i32 = 54;
const SB_PLAY_SET_CREATIVE_SLOT:    i32 = 57;
const SB_PLAY_USE_ITEM_ON:          i32 = 66;
const SB_PLAY_USE_ITEM:             i32 = 67;

fn deg_to_angle(deg: f32) -> u8 {
    if !is_finite(deg) { return 0; }
    let d: f64 = deg;
    var norm = d % 360.0;
    if norm < 0.0 {
        norm += 360.0;
        if norm >= 360.0 { return 255; }
    }
    let v = ((norm * 256.0) / 360.0) as i32;
    return (v & 0xFF) as u8;
}
