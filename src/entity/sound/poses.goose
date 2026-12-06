// Java 26.3 Entity Pose enum (18 values, verified vs net.minecraft.world.entity.Pose),
// player pose dimensions/eye heights, and synched entity data index constants.
namespace sound;

import std;

const POSE_COUNT: i32 = 18;

const ENTITY_POSE_STANDING:     i32 = 0;
const ENTITY_POSE_FALL_FLYING:  i32 = 1;
const ENTITY_POSE_SLEEPING:     i32 = 2;
const ENTITY_POSE_SWIMMING:     i32 = 3;
const ENTITY_POSE_SPIN_ATTACK:  i32 = 4;
const ENTITY_POSE_CROUCHING:    i32 = 5;
const ENTITY_POSE_LONG_JUMPING: i32 = 6;
const ENTITY_POSE_DYING:        i32 = 7;
const ENTITY_POSE_CROAKING:     i32 = 8;
const ENTITY_POSE_USING_TONGUE: i32 = 9;
const ENTITY_POSE_SITTING:      i32 = 10;
const ENTITY_POSE_ROARING:      i32 = 11;
const ENTITY_POSE_SNIFFING:     i32 = 12;
const ENTITY_POSE_EMERGING:     i32 = 13;
const ENTITY_POSE_DIGGING:      i32 = 14;
const ENTITY_POSE_SLIDING:      i32 = 15;
const ENTITY_POSE_SHOOTING:     i32 = 16;
const ENTITY_POSE_INHALING:     i32 = 17;

// Java 26.3 shared Entity flags bitmask (index 0)
const SHARED_FLAG_ON_FIRE:     u8 = 0x01;
const SHARED_FLAG_CROUCHING:   u8 = 0x02;
const SHARED_FLAG_SPRINTING:   u8 = 0x08;
const SHARED_FLAG_SWIMMING:    u8 = 0x10;
const SHARED_FLAG_INVISIBLE:   u8 = 0x20;
const SHARED_FLAG_GLOWING:     u8 = 0x40;
const SHARED_FLAG_FALL_FLYING: u8 = 0x80;

struct PoseDimensions {
    width:      f32,
    height:     f32,
    eye_height: f32,
}

// Vanilla Java 26.3 Player.POSES table (standing, crouching, swimming, sleeping, fall_flying, spin_attack, dying).
fn player_pose_dimensions(pose_id: i32) -> PoseDimensions {
    if pose_id == ENTITY_POSE_CROUCHING {
        return PoseDimensions { width: 0.6, height: 1.5, eye_height: 1.27 };
    }
    if pose_id == ENTITY_POSE_SWIMMING || pose_id == ENTITY_POSE_FALL_FLYING || pose_id == ENTITY_POSE_SPIN_ATTACK {
        return PoseDimensions { width: 0.6, height: 0.6, eye_height: 0.4 };
    }
    if pose_id == ENTITY_POSE_SLEEPING {
        return PoseDimensions { width: 0.2, height: 0.2, eye_height: 0.2 };
    }
    if pose_id == ENTITY_POSE_DYING {
        return PoseDimensions { width: 0.2, height: 0.2, eye_height: 1.62 };
    }
    return PoseDimensions { width: 0.6, height: 1.8, eye_height: 1.62 };
}

fn pose_name(pose_id: i32) -> const u8[:] {
    if pose_id == ENTITY_POSE_STANDING { return "standing"; }
    if pose_id == ENTITY_POSE_FALL_FLYING { return "fall_flying"; }
    if pose_id == ENTITY_POSE_SLEEPING { return "sleeping"; }
    if pose_id == ENTITY_POSE_SWIMMING { return "swimming"; }
    if pose_id == ENTITY_POSE_SPIN_ATTACK { return "spin_attack"; }
    if pose_id == ENTITY_POSE_CROUCHING { return "crouching"; }
    if pose_id == ENTITY_POSE_LONG_JUMPING { return "long_jumping"; }
    if pose_id == ENTITY_POSE_DYING { return "dying"; }
    if pose_id == ENTITY_POSE_CROAKING { return "croaking"; }
    if pose_id == ENTITY_POSE_USING_TONGUE { return "using_tongue"; }
    if pose_id == ENTITY_POSE_SITTING { return "sitting"; }
    if pose_id == ENTITY_POSE_ROARING { return "roaring"; }
    if pose_id == ENTITY_POSE_SNIFFING { return "sniffing"; }
    if pose_id == ENTITY_POSE_EMERGING { return "emerging"; }
    if pose_id == ENTITY_POSE_DIGGING { return "digging"; }
    if pose_id == ENTITY_POSE_SLIDING { return "sliding"; }
    if pose_id == ENTITY_POSE_SHOOTING { return "shooting"; }
    if pose_id == ENTITY_POSE_INHALING { return "inhaling"; }
    return "other";
}
