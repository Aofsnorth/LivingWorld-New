// FX3: Animations, Entity Metadata Indices & Poses Parity Tests (Java 26.3 / Bedrock 26.66)
import std;
import lw from "../src";
import lw.entity.sound;
import lw.protocol.java_packets;

fn test_entity_animations_mapping() {
    assert(sound::ANIM_SWING_MAIN_HAND == 0);
    assert(sound::ANIM_WAKE_UP == 2);
    assert(sound::ANIM_SWING_OFF_HAND == 3);
    assert(sound::ANIM_CRITICAL_HIT == 4);
    assert(sound::ANIM_MAGIC_CRITICAL_HIT == 5);
    assert(sound::java_to_bedrock_anim(sound::ANIM_SWING_MAIN_HAND) == sound::BEDROCK_ANIM_SWING_ARM);
    assert(sound::java_to_bedrock_anim(sound::ANIM_SWING_OFF_HAND) == sound::BEDROCK_ANIM_SWING_ARM);
    assert(sound::java_to_bedrock_anim(sound::ANIM_WAKE_UP) == sound::BEDROCK_ANIM_WAKE_UP);
    assert(sound::java_to_bedrock_anim(sound::ANIM_CRITICAL_HIT) == sound::BEDROCK_ANIM_CRITICAL_HIT);
    assert(sound::java_to_bedrock_anim(sound::ANIM_MAGIC_CRITICAL_HIT) == sound::BEDROCK_ANIM_MAGIC_CRITICAL_HIT);

    // Java 26.3 swing uses packet 123 (ClientboundGameSwingAnimation); crit uses packet 2 (Animate)
    var buf: u8[>..] = [];
    java_packets::encode_entity_animation(buf, 7, 0);
    assert(buf.len > 0);
    buf.clear();
    java_packets::encode_entity_animation(buf, 7, 4);
    assert(buf.len > 0);
}

fn test_poses_and_player_hitboxes() {
    assert(sound::POSE_COUNT == 18);
    assert(sound::ENTITY_POSE_STANDING == 0);
    assert(sound::ENTITY_POSE_FALL_FLYING == 1);
    assert(sound::ENTITY_POSE_SLEEPING == 2);
    assert(sound::ENTITY_POSE_SWIMMING == 3);
    assert(sound::ENTITY_POSE_SPIN_ATTACK == 4);
    assert(sound::ENTITY_POSE_CROUCHING == 5);
    assert(sound::ENTITY_POSE_DYING == 7);

    let st = sound::player_pose_dimensions(sound::ENTITY_POSE_STANDING);
    assert(st.width == 0.6 && st.height == 1.8 && st.eye_height == 1.62);

    let cr = sound::player_pose_dimensions(sound::ENTITY_POSE_CROUCHING);
    assert(cr.width == 0.6 && cr.height == 1.5 && cr.eye_height == 1.27);

    let sw = sound::player_pose_dimensions(sound::ENTITY_POSE_SWIMMING);
    assert(sw.width == 0.6 && sw.height == 0.6 && sw.eye_height == 0.4);

    let sl = sound::player_pose_dimensions(sound::ENTITY_POSE_SLEEPING);
    assert(sl.width == 0.2 && sl.height == 0.2 && sl.eye_height == 0.2);

    let ff = sound::player_pose_dimensions(sound::ENTITY_POSE_FALL_FLYING);
    assert(ff.height == 0.6 && ff.eye_height == 0.4);

    let sp = sound::player_pose_dimensions(sound::ENTITY_POSE_SPIN_ATTACK);
    assert(sp.height == 0.6 && sp.eye_height == 0.4);

    let dy = sound::player_pose_dimensions(sound::ENTITY_POSE_DYING);
    assert(dy.width == 0.2 && dy.height == 0.2);

    assert(sound::pose_name(sound::ENTITY_POSE_CROAKING) == "croaking");
    assert(sound::pose_name(sound::ENTITY_POSE_USING_TONGUE) == "using_tongue");
    assert(sound::pose_name(sound::ENTITY_POSE_SITTING) == "sitting");
    assert(sound::pose_name(sound::ENTITY_POSE_ROARING) == "roaring");
    assert(sound::pose_name(sound::ENTITY_POSE_SNIFFING) == "sniffing");
    assert(sound::pose_name(sound::ENTITY_POSE_EMERGING) == "emerging");
    assert(sound::pose_name(sound::ENTITY_POSE_DIGGING) == "digging");
    assert(sound::pose_name(sound::ENTITY_POSE_SLIDING) == "sliding");
    assert(sound::pose_name(sound::ENTITY_POSE_SHOOTING) == "shooting");
    assert(sound::pose_name(sound::ENTITY_POSE_INHALING) == "inhaling");
}

fn test_java_26_3_synched_data_indices() {
    assert(java_packets::META_INDEX_FLAGS == 0);
    assert(java_packets::META_INDEX_AIR_SUPPLY == 1);
    assert(java_packets::META_INDEX_POSE == 6);
    assert(java_packets::META_INDEX_HEALTH == 9);
    assert(java_packets::META_INDEX_MAIN_HAND == 15);
    assert(java_packets::META_INDEX_SKIN_PARTS == 16);
    assert(java_packets::META_TYPE_BYTE == 0);
    assert(java_packets::META_TYPE_VARINT == 1);
    assert(java_packets::META_TYPE_FLOAT == 3);
    assert(java_packets::META_TYPE_POSE == 20);
    assert(java_packets::META_TYPE_HUMANOID_ARM == 42);
    assert(sound::SHARED_FLAG_INVISIBLE == 0x20);
    assert(sound::SHARED_FLAG_GLOWING == 0x40);
    assert(sound::SHARED_FLAG_FALL_FLYING == 0x80);
}

fn main() {
    test_entity_animations_mapping();
    test_poses_and_player_hitboxes();
    test_java_26_3_synched_data_indices();
    print("[PASS] test_area13_fx3_anim_meta (3 suites)\n");
}
