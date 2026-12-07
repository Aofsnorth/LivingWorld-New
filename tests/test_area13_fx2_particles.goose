// FX2: Java 26.3 Particle Registry IDs, Payloads & Range Culling Tests
import std;
import binary;
import lw from "../src";
import lw.core.net;
import lw.core.version;
import lw.gameplay.item;
import lw.gameplay.permission;
import lw.world.world;
import lw.entity.player;
import lw.entity.mob;
import lw.entity.sound;
import lw.command.command;
import lw.protocol.codec;
import lw.protocol.blockconv;
import lw.protocol.java_packets;
import lw.protocol.java_packets.damage_feedback;
import lw.protocol.java;

fn test_particle_26_3_ids() {
    assert(sound::PARTICLE_REGISTRY_COUNT == 128);
    assert(sound::PARTICLE_BLOCK == 1);
    assert(sound::PARTICLE_BLOCK_MARKER == 2);
    assert(sound::PARTICLE_BUBBLE == 3);
    assert(sound::PARTICLE_CRIT == 13);
    assert(sound::PARTICLE_DUST == 21);
    assert(sound::PARTICLE_DUST_COLOR_TRANSITION == 22);
    assert(sound::PARTICLE_ENCHANTED_HIT == 25);
    assert(sound::PARTICLE_ENTITY_EFFECT == 28);
    assert(sound::PARTICLE_EXPLOSION_EMITTER == 29);
    assert(sound::PARTICLE_EXPLOSION == 30);
    assert(sound::PARTICLE_FALLING_DUST == 36);
    assert(sound::PARTICLE_FLAME == 39);
    assert(sound::PARTICLE_SCULK_CHARGE == 48);
    assert(sound::PARTICLE_VILLAGER_HAPPY == 53);
    assert(sound::PARTICLE_HEART == 55);
    assert(sound::PARTICLE_ITEM == 57);
    assert(sound::PARTICLE_VIBRATION == 58);
    assert(sound::PARTICLE_TRAIL == 59);
    assert(sound::PARTICLE_PORTAL == 70);
    assert(sound::PARTICLE_SMOKE == 72);
    assert(sound::PARTICLE_SWEEP_ATTACK == 77);
    assert(sound::PARTICLE_CAMPFIRE_COSY_SMOKE == 87);
    assert(sound::PARTICLE_CAMPFIRE_SIGNAL_SMOKE == 88);
    assert(sound::PARTICLE_SHRIEK == 115);
    assert(sound::PARTICLE_DUST_PILLAR == 121);
    assert(sound::PARTICLE_BLOCK_CRUMBLE == 125);
}

fn test_particle_payload_descriptors() {
    assert(sound::particle_payload_kind(sound::PARTICLE_BLOCK) == sound::ParticlePayloadKind.BlockState);
    assert(sound::particle_payload_kind(sound::PARTICLE_BLOCK_CRUMBLE) == sound::ParticlePayloadKind.BlockState);
    assert(sound::particle_payload_kind(sound::PARTICLE_DUST) == sound::ParticlePayloadKind.Dust);
    assert(sound::particle_payload_kind(sound::PARTICLE_DUST_COLOR_TRANSITION) == sound::ParticlePayloadKind.DustColorTransition);
    assert(sound::particle_payload_kind(sound::PARTICLE_ENTITY_EFFECT) == sound::ParticlePayloadKind.EntityEffect);
    assert(sound::particle_payload_kind(sound::PARTICLE_ITEM) == sound::ParticlePayloadKind.ItemStack);
    assert(sound::particle_payload_kind(sound::PARTICLE_SCULK_CHARGE) == sound::ParticlePayloadKind.SculkCharge);
    assert(sound::particle_payload_kind(sound::PARTICLE_SHRIEK) == sound::ParticlePayloadKind.Shriek);
    assert(sound::particle_payload_kind(sound::PARTICLE_VIBRATION) == sound::ParticlePayloadKind.Vibration);
    assert(sound::particle_payload_kind(sound::PARTICLE_TRAIL) == sound::ParticlePayloadKind.Trail);
    assert(sound::particle_payload_kind(sound::PARTICLE_SWEEP_ATTACK) == sound::ParticlePayloadKind.None);
    assert(sound::particle_payload_kind(sound::PARTICLE_CRIT) == sound::ParticlePayloadKind.None);
}

fn test_particle_range_culling() {
    assert(sound::particle_in_range(0.0, 64.0, 0.0, 32.0, 64.0, 0.0, false));
    assert(!sound::particle_in_range(0.0, 64.0, 0.0, 32.1, 64.0, 0.0, false));
    assert(sound::particle_in_range(0.0, 64.0, 0.0, 512.0, 64.0, 0.0, true));
    assert(!sound::particle_in_range(0.0, 64.0, 0.0, 512.1, 64.0, 0.0, true));
}

fn assert_bytes_eq(a: const u8[:], b: const u8[:]) {
    assert(a.len == b.len);
    for i in a.len {
        assert(a[i] == b[i]);
    }
}

fn unwrap_particle_header(pkt: const u8[:], expected_type: i32) -> i64 {
    let plen, n0, ok0 = codec::read_i32(pkt, 0);
    assert(ok0 && plen > 0 && n0 + plen == pkt.len);
    let pid, n1, ok1 = codec::read_i32(pkt, n0);
    assert(ok1 && pid == java_packets::CB_PLAY_LEVEL_PARTICLES);
    let ptype, n2, ok2 = codec::read_i32(pkt, n0 + n1);
    assert(ok2 && ptype == expected_type);
    return n0 + n1 + n2;
}

fn assert_particle_tail(
    pkt:          const u8[:],
    start:        i64,
    override_lim: bool,
    always_show:  bool,
    x:            f64,
    y:            f64,
    z:            f64,
    ox:           f32,
    oy:           f32,
    oz:           f32,
    sx:           f32,
    sy:           f32,
    sz:           f32,
    count:        i32,
    rand_type:    i32,
) {
    var off: i64 = start;
    assert(off + 50 <= pkt.len);
    let exp_ov: u8 = if override_lim { 1 } else { 0 };
    let exp_as: u8 = if always_show { 1 } else { 0 };
    assert(pkt[off] == exp_ov);
    assert(pkt[off + 1] == exp_as);
    off += 2;
    let rx, ok_x = binary::read_f64be(pkt, off);
    let ry, ok_y = binary::read_f64be(pkt, off + 8);
    let rz, ok_z = binary::read_f64be(pkt, off + 16);
    assert(ok_x && ok_y && ok_z && rx == x && ry == y && rz == z);
    off += 24;
    let rox, ok_ox = binary::read_f32be(pkt, off);
    let roy, ok_oy = binary::read_f32be(pkt, off + 4);
    let roz, ok_oz = binary::read_f32be(pkt, off + 8);
    assert(ok_ox && ok_oy && ok_oz && rox == ox && roy == oy && roz == oz);
    off += 12;
    let rsx, ok_sx = binary::read_f32be(pkt, off);
    let rsy, ok_sy = binary::read_f32be(pkt, off + 4);
    let rsz, ok_sz = binary::read_f32be(pkt, off + 8);
    assert(ok_sx && ok_sy && ok_sz && rsx == sx && rsy == sy && rsz == sz);
    off += 12;
    let rcnt, n_cnt, ok_cnt = codec::read_i32(pkt, off);
    assert(ok_cnt && rcnt == count);
    off += n_cnt;
    let rrand, n_rand, ok_rand = codec::read_i32(pkt, off);
    assert(ok_rand && rrand == rand_type);
    off += n_rand;
    assert(off == pkt.len);
}

fn test_particle_all_22_parameterized_descriptors() {
    assert(sound::particle_payload_kind(sound::PARTICLE_BLOCK_MARKER) == sound::ParticlePayloadKind.BlockState);
    assert(sound::particle_payload_kind(sound::PARTICLE_FALLING_DUST) == sound::ParticlePayloadKind.BlockState);
    assert(sound::particle_payload_kind(sound::PARTICLE_DUST_PILLAR) == sound::ParticlePayloadKind.BlockState);
    assert(sound::particle_payload_kind(sound::PARTICLE_EFFECT) == sound::ParticlePayloadKind.Dust);
    assert(sound::particle_payload_kind(sound::PARTICLE_INSTANT_EFFECT) == sound::ParticlePayloadKind.Dust);
    assert(sound::particle_payload_kind(sound::PARTICLE_TINTED_LEAVES) == sound::ParticlePayloadKind.EntityEffect);
    assert(sound::particle_payload_kind(sound::PARTICLE_FLASH) == sound::ParticlePayloadKind.EntityEffect);
    assert(sound::particle_payload_kind(sound::PARTICLE_DRAGON_BREATH) == sound::ParticlePayloadKind.SculkCharge);
    assert(sound::particle_payload_kind(sound::PARTICLE_GEYSER) == sound::ParticlePayloadKind.Geyser);
    assert(sound::particle_payload_kind(sound::PARTICLE_GEYSER_PLUME) == sound::ParticlePayloadKind.Geyser);
    assert(sound::particle_payload_kind(sound::PARTICLE_GEYSER_BASE) == sound::ParticlePayloadKind.GeyserBase);
    assert(sound::particle_payload_kind(sound::PARTICLE_GEYSER_POOF) == sound::ParticlePayloadKind.GeyserBase);
}

fn test_particle_default_equivalence() {
    let types: i32[15] = [
        sound::PARTICLE_CRIT,
        sound::PARTICLE_BLOCK,
        sound::PARTICLE_DUST,
        sound::PARTICLE_EFFECT,
        sound::PARTICLE_INSTANT_EFFECT,
        sound::PARTICLE_DUST_COLOR_TRANSITION,
        sound::PARTICLE_ENTITY_EFFECT,
        sound::PARTICLE_ITEM,
        sound::PARTICLE_SCULK_CHARGE,
        sound::PARTICLE_DRAGON_BREATH,
        sound::PARTICLE_SHRIEK,
        sound::PARTICLE_VIBRATION,
        sound::PARTICLE_TRAIL,
        sound::PARTICLE_GEYSER,
        sound::PARTICLE_GEYSER_BASE,
    ];
    let def_opts = java_packets::default_particle_options();
    var a: u8[>..] = [];
    var b: u8[>..] = [];
    for i in types.len {
        let pt = types[i];
        a.clear();
        b.clear();
        java_packets::encode_level_particles_full(
            a, pt, true, false, 10.5, 64.0, -3.25, 0.25, 0.5, 0.75, 1.0, 0.5, 0.25, 5, java_packets::PARTICLE_RANDOM_ALTERNATIVE,
        );
        java_packets::encode_level_particles_with_options(
            b, pt, true, false, 10.5, 64.0, -3.25, 0.25, 0.5, 0.75, 1.0, 0.5, 0.25, 5, java_packets::PARTICLE_RANDOM_ALTERNATIVE, def_opts,
        );
        assert_bytes_eq(a, b);
    }

    // Spot-check exact default wire payload for Dust, DustColorTransition, EntityEffect,
    // ItemStack, SculkCharge, DragonBreath (Vanilla power=1.0), Vibration, Trail, GeyserBase.
    a.clear();
    java_packets::encode_level_particles_full(a, sound::PARTICLE_DUST, false, false, 1.0, 2.0, 3.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 1, 0);
    let off_d = unwrap_particle_header(a, sound::PARTICLE_DUST);
    let d_col, ok_dc = binary::read_i32be(a, off_d);
    let d_sc, ok_ds = binary::read_f32be(a, off_d + 4);
    assert(ok_dc && d_col == 16711680 && ok_ds && d_sc == 1.0);
    assert_particle_tail(a, off_d + 8, false, false, 1.0, 2.0, 3.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 1, 0);

    a.clear();
    java_packets::encode_level_particles_full(a, sound::PARTICLE_DRAGON_BREATH, false, false, 1.0, 2.0, 3.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 1, 0);
    let off_db = unwrap_particle_header(a, sound::PARTICLE_DRAGON_BREATH);
    let db_pow, ok_db = binary::read_f32be(a, off_db);
    assert(ok_db && db_pow == 1.0);
    assert_particle_tail(a, off_db + 4, false, false, 1.0, 2.0, 3.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 1, 0);

    a.clear();
    java_packets::encode_level_particles_full(a, sound::PARTICLE_SCULK_CHARGE, false, false, 1.0, 2.0, 3.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 1, 0);
    let off_sc = unwrap_particle_header(a, sound::PARTICLE_SCULK_CHARGE);
    let sc_roll, ok_sr = binary::read_f32be(a, off_sc);
    assert(ok_sr && sc_roll == 0.0);
    assert_particle_tail(a, off_sc + 4, false, false, 1.0, 2.0, 3.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 1, 0);

    a.clear();
    java_packets::encode_level_particles_full(a, sound::PARTICLE_VIBRATION, false, false, 12.0, 64.0, -7.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 1, 0);
    let off_v = unwrap_particle_header(a, sound::PARTICLE_VIBRATION);
    let vs, n_vs, ok_vs = codec::read_i32(a, off_v);
    let vpos, ok_vp = binary::read_u64be(a, off_v + n_vs);
    let varr, n_va, ok_va = codec::read_i32(a, off_v + n_vs + 8);
    assert(ok_vs && vs == java_packets::PARTICLE_POS_SOURCE_BLOCK);
    assert(ok_vp && vpos == codec::pack_pos(12, 64, -7));
    assert(ok_va && varr == 1);
    assert_particle_tail(a, off_v + n_vs + 8 + n_va, false, false, 12.0, 64.0, -7.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 1, 0);

    a.clear();
    java_packets::encode_level_particles_full(a, sound::PARTICLE_TRAIL, false, false, 4.5, 70.25, -9.5, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 1, 0);
    let off_t = unwrap_particle_header(a, sound::PARTICLE_TRAIL);
    let ttx, ok_ttx = binary::read_f64be(a, off_t);
    let tty, ok_tty = binary::read_f64be(a, off_t + 8);
    let ttz, ok_ttz = binary::read_f64be(a, off_t + 16);
    let tcol, ok_tc = binary::read_i32be(a, off_t + 24);
    let tdur, n_td, ok_td = codec::read_i32(a, off_t + 28);
    assert(ok_ttx && ttx == 4.5 && ok_tty && tty == 70.25 && ok_ttz && ttz == -9.5);
    assert(ok_tc && tcol == 16777215 && ok_td && tdur == 1);
    assert_particle_tail(a, off_t + 28 + n_td, false, false, 4.5, 70.25, -9.5, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 1, 0);

    a.clear();
    let expected_white: u32 = 0xFFFFFFFF;
    java_packets::encode_level_particles_full(a, sound::PARTICLE_ENTITY_EFFECT, false, false, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 1, 0);
    let off_ee = unwrap_particle_header(a, sound::PARTICLE_ENTITY_EFFECT);
    let ee_argb, ok_ee = binary::read_u32be(a, off_ee);
    assert(ok_ee && ee_argb == expected_white);
    assert_particle_tail(a, off_ee + 4, false, false, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 1, 0);
}

fn test_particle_custom_block_dust_color_item() {
    var pkt: u8[>..] = [];

    // BlockState: custom state ID + negative clamped to 0 + explicit 0 (air)
    var b_opts = java_packets::default_particle_options();
    b_opts.block_state_id = 314;
    java_packets::encode_level_particles_with_options(pkt, sound::PARTICLE_BLOCK, true, true, 1.0, 64.0, 2.0, 0.25, 0.5, 0.25, 0.5, 0.5, 0.5, 8, 0, b_opts);
    let off_b = unwrap_particle_header(pkt, sound::PARTICLE_BLOCK);
    let sid, n_sid, ok_sid = codec::read_i32(pkt, off_b);
    assert(ok_sid && sid == 314);
    assert_particle_tail(pkt, off_b + n_sid, true, true, 1.0, 64.0, 2.0, 0.25, 0.5, 0.25, 0.5, 0.5, 0.5, 8, 0);

    pkt.clear();
    b_opts.block_state_id = -7;
    java_packets::encode_level_particles_with_options(pkt, sound::PARTICLE_FALLING_DUST, false, false, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 1, 0, b_opts);
    let off_bn = unwrap_particle_header(pkt, sound::PARTICLE_FALLING_DUST);
    let sid_n, n_sidn, ok_sidn = codec::read_i32(pkt, off_bn);
    assert(ok_sidn && sid_n == 0);
    assert_particle_tail(pkt, off_bn + n_sidn, false, false, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 1, 0);

    // Dust: custom RGB + scale
    pkt.clear();
    var d_opts = java_packets::default_particle_options();
    d_opts.color_rgb = 0x123456;
    d_opts.scale = 2.5;
    java_packets::encode_level_particles_with_options(pkt, sound::PARTICLE_DUST, false, true, 2.0, 65.0, -4.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 3, 1, d_opts);
    let off_d = unwrap_particle_header(pkt, sound::PARTICLE_DUST);
    let drgb, ok_dr = binary::read_i32be(pkt, off_d);
    let dsc, ok_ds = binary::read_f32be(pkt, off_d + 4);
    assert(ok_dr && drgb == 0x123456 && ok_ds && dsc == 2.5);
    assert_particle_tail(pkt, off_d + 8, false, true, 2.0, 65.0, -4.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 3, 1);

    // SpellParticleOption (effect & instant_effect): power is NOT clamped to [0.01, 4.0]
    pkt.clear();
    var sp_opts = java_packets::default_particle_options();
    sp_opts.color_rgb = 0x33CC66;
    sp_opts.power = 6.5;
    java_packets::encode_level_particles_with_options(pkt, sound::PARTICLE_EFFECT, false, false, 0.0, 10.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 2, 0, sp_opts);
    let off_sp = unwrap_particle_header(pkt, sound::PARTICLE_EFFECT);
    let sp_col, ok_spc = binary::read_i32be(pkt, off_sp);
    let sp_pow, ok_spp = binary::read_f32be(pkt, off_sp + 4);
    assert(ok_spc && sp_col == 0x33CC66 && ok_spp && sp_pow == 6.5);
    assert_particle_tail(pkt, off_sp + 8, false, false, 0.0, 10.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 2, 0);

    pkt.clear();
    sp_opts.color_rgb = 0x9933FF;
    sp_opts.power = 0.25;
    java_packets::encode_level_particles_with_options(pkt, sound::PARTICLE_INSTANT_EFFECT, false, false, 0.0, 10.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 2, 0, sp_opts);
    let off_ie = unwrap_particle_header(pkt, sound::PARTICLE_INSTANT_EFFECT);
    let ie_col, ok_iec = binary::read_i32be(pkt, off_ie);
    let ie_pow, ok_iep = binary::read_f32be(pkt, off_ie + 4);
    assert(ok_iec && ie_col == 0x9933FF && ok_iep && ie_pow == 0.25);
    assert_particle_tail(pkt, off_ie + 8, false, false, 0.0, 10.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 2, 0);

    // DustColorTransition: from_rgb, to_rgb, scale
    pkt.clear();
    var dt_opts = java_packets::default_particle_options();
    dt_opts.color_rgb = 0x39D6E0;
    dt_opts.to_color_rgb = 0xFF0044;
    dt_opts.scale = 1.75;
    java_packets::encode_level_particles_with_options(pkt, sound::PARTICLE_DUST_COLOR_TRANSITION, false, false, 5.0, 6.0, 7.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 4, 0, dt_opts);
    let off_dt = unwrap_particle_header(pkt, sound::PARTICLE_DUST_COLOR_TRANSITION);
    let dt_from, ok_dtf = binary::read_i32be(pkt, off_dt);
    let dt_to, ok_dtt = binary::read_i32be(pkt, off_dt + 4);
    let dt_sc, ok_dts = binary::read_f32be(pkt, off_dt + 8);
    assert(ok_dtf && dt_from == 0x39D6E0 && ok_dtt && dt_to == 0xFF0044 && ok_dts && dt_sc == 1.75);
    assert_particle_tail(pkt, off_dt + 12, false, false, 5.0, 6.0, 7.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 4, 0);

    // ColorParticleOption (entity_effect, tinted_leaves, flash): u32be ARGB
    pkt.clear();
    let custom_argb: u32 = 0x80112233;
    var c_opts = java_packets::default_particle_options();
    c_opts.color_argb = custom_argb;
    java_packets::encode_level_particles_with_options(pkt, sound::PARTICLE_TINTED_LEAVES, false, false, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 1, 0, c_opts);
    let off_c = unwrap_particle_header(pkt, sound::PARTICLE_TINTED_LEAVES);
    let r_argb, ok_ca = binary::read_u32be(pkt, off_c);
    assert(ok_ca && r_argb == custom_argb);
    assert_particle_tail(pkt, off_c + 4, false, false, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 1, 0);

    // ItemParticleOption (ItemStackTemplate: item_id first, then count, then added=0, removed=0)
    pkt.clear();
    var it_opts = java_packets::default_particle_options();
    it_opts.item_id = 842;
    it_opts.item_count = 3;
    java_packets::encode_level_particles_with_options(pkt, sound::PARTICLE_ITEM, false, false, 1.0, 2.0, 3.0, 0.0, 0.0, 0.0, 0.25, 0.25, 0.25, 6, 0, it_opts);
    var off_it = unwrap_particle_header(pkt, sound::PARTICLE_ITEM);
    let iid, n_iid, ok_iid = codec::read_i32(pkt, off_it);
    off_it += n_iid;
    let icnt, n_icnt, ok_icnt = codec::read_i32(pkt, off_it);
    off_it += n_icnt;
    let iadd, n_iadd, ok_iadd = codec::read_i32(pkt, off_it);
    off_it += n_iadd;
    let irem, n_irem, ok_irem = codec::read_i32(pkt, off_it);
    off_it += n_irem;
    assert(ok_iid && iid == 842 && ok_icnt && icnt == 3 && ok_iadd && iadd == 0 && ok_irem && irem == 0);
    assert_particle_tail(pkt, off_it, false, false, 1.0, 2.0, 3.0, 0.0, 0.0, 0.0, 0.25, 0.25, 0.25, 6, 0);

    // ItemStackTemplate non-empty guard: air (0) and count <= 0 sanitize to (1, 1)
    pkt.clear();
    it_opts.item_id = 0;
    it_opts.item_count = -2;
    java_packets::encode_level_particles_with_options(pkt, sound::PARTICLE_ITEM, false, false, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 1, 0, it_opts);
    var off_it2 = unwrap_particle_header(pkt, sound::PARTICLE_ITEM);
    let iid2, n_iid2, ok_iid2 = codec::read_i32(pkt, off_it2);
    off_it2 += n_iid2;
    let icnt2, n_icnt2, ok_icnt2 = codec::read_i32(pkt, off_it2);
    off_it2 += n_icnt2;
    let iadd2, n_iadd2, ok_iadd2 = codec::read_i32(pkt, off_it2);
    off_it2 += n_iadd2;
    let irem2, n_irem2, ok_irem2 = codec::read_i32(pkt, off_it2);
    off_it2 += n_irem2;
    assert(ok_iid2 && iid2 == 1 && ok_icnt2 && icnt2 == 1 && ok_iadd2 && iadd2 == 0 && ok_irem2 && irem2 == 0);
    assert_particle_tail(pkt, off_it2, false, false, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 1, 0);
}

fn test_particle_custom_sculk_vibration_trail_geyser() {
    var pkt: u8[>..] = [];

    // SculkCharge (roll: f32be)
    var sc_opts = java_packets::default_particle_options();
    sc_opts.roll = -1.25;
    java_packets::encode_level_particles_with_options(pkt, sound::PARTICLE_SCULK_CHARGE, false, false, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 1, 0, sc_opts);
    let off_sc = unwrap_particle_header(pkt, sound::PARTICLE_SCULK_CHARGE);
    let roll, ok_r = binary::read_f32be(pkt, off_sc);
    assert(ok_r && roll == -1.25);
    assert_particle_tail(pkt, off_sc + 4, false, false, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 1, 0);

    // PowerParticleOption (dragon_breath: power: f32be)
    pkt.clear();
    var pw_opts = java_packets::default_particle_options();
    pw_opts.power = 2.75;
    java_packets::encode_level_particles_with_options(pkt, sound::PARTICLE_DRAGON_BREATH, false, false, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 1, 0, pw_opts);
    let off_pw = unwrap_particle_header(pkt, sound::PARTICLE_DRAGON_BREATH);
    let pow, ok_pw = binary::read_f32be(pkt, off_pw);
    assert(ok_pw && pow == 2.75);
    assert_particle_tail(pkt, off_pw + 4, false, false, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 1, 0);

    // Shriek (delay: VarInt >= 0)
    pkt.clear();
    var sh_opts = java_packets::default_particle_options();
    sh_opts.delay_ticks = 15;
    java_packets::encode_level_particles_with_options(pkt, sound::PARTICLE_SHRIEK, false, false, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 1, 0, sh_opts);
    let off_sh = unwrap_particle_header(pkt, sound::PARTICLE_SHRIEK);
    let dly, n_dly, ok_dly = codec::read_i32(pkt, off_sh);
    assert(ok_dly && dly == 15);
    assert_particle_tail(pkt, off_sh + n_dly, false, false, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 1, 0);

    pkt.clear();
    sh_opts.delay_ticks = -5;
    java_packets::encode_level_particles_with_options(pkt, sound::PARTICLE_SHRIEK, false, false, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 1, 0, sh_opts);
    let off_shn = unwrap_particle_header(pkt, sound::PARTICLE_SHRIEK);
    let dly_n, n_dlyn, ok_dlyn = codec::read_i32(pkt, off_shn);
    assert(ok_dlyn && dly_n == 0);
    assert_particle_tail(pkt, off_shn + n_dlyn, false, false, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 1, 0);

    // Vibration: BlockPositionSource with non-zero custom target
    pkt.clear();
    var vb_opts = java_packets::default_particle_options();
    vb_opts.target_x = 12.0;
    vb_opts.target_y = 71.0;
    vb_opts.target_z = -9.0;
    vb_opts.arrival_ticks = 20;
    java_packets::encode_level_particles_with_options(pkt, sound::PARTICLE_VIBRATION, false, false, 1.0, 64.0, 1.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 1, 0, vb_opts);
    var off_vb = unwrap_particle_header(pkt, sound::PARTICLE_VIBRATION);
    let vtype, n_vt, ok_vt = codec::read_i32(pkt, off_vb);
    off_vb += n_vt;
    let vpos, ok_vp = binary::read_u64be(pkt, off_vb);
    off_vb += 8;
    let varr, n_va, ok_va = codec::read_i32(pkt, off_vb);
    off_vb += n_va;
    assert(ok_vt && vtype == java_packets::PARTICLE_POS_SOURCE_BLOCK);
    assert(ok_vp && vpos == codec::pack_pos(12, 71, -9));
    assert(ok_va && varr == 20);
    assert_particle_tail(pkt, off_vb, false, false, 1.0, 64.0, 1.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 1, 0);

    // Vibration: BlockPositionSource explicit origin (0, 0, 0) via has_target = true + invalid type fallback
    pkt.clear();
    var vo_opts = java_packets::default_particle_options();
    vo_opts.position_source_type = 99;
    vo_opts.has_target = true;
    vo_opts.arrival_ticks = -9;
    java_packets::encode_level_particles_with_options(pkt, sound::PARTICLE_VIBRATION, false, false, 100.0, 64.0, -50.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 1, 0, vo_opts);
    var off_vo = unwrap_particle_header(pkt, sound::PARTICLE_VIBRATION);
    let vot, n_vot, ok_vot = codec::read_i32(pkt, off_vo);
    off_vo += n_vot;
    let vop, ok_vop = binary::read_u64be(pkt, off_vo);
    off_vo += 8;
    let voa, n_voa, ok_voa = codec::read_i32(pkt, off_vo);
    off_vo += n_voa;
    assert(ok_vot && vot == java_packets::PARTICLE_POS_SOURCE_BLOCK);
    assert(ok_vop && vop == codec::pack_pos(0, 0, 0));
    assert(ok_voa && voa == 0);
    assert_particle_tail(pkt, off_vo, false, false, 100.0, 64.0, -50.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 1, 0);

    // Vibration: EntityPositionSource (type=1, entityId: VarInt >= 0, yOffset: f32be, arrival: VarInt)
    pkt.clear();
    let expected_eye: f32 = 1.62;
    var ve_opts = java_packets::default_particle_options();
    ve_opts.position_source_type = java_packets::PARTICLE_POS_SOURCE_ENTITY;
    ve_opts.entity_id = 321;
    ve_opts.entity_eye_height = expected_eye;
    ve_opts.arrival_ticks = 12;
    java_packets::encode_level_particles_with_options(pkt, sound::PARTICLE_VIBRATION, false, false, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 1, 0, ve_opts);
    var off_ve = unwrap_particle_header(pkt, sound::PARTICLE_VIBRATION);
    let vet, n_vet, ok_vet = codec::read_i32(pkt, off_ve);
    off_ve += n_vet;
    let veid, n_veid, ok_veid = codec::read_i32(pkt, off_ve);
    off_ve += n_veid;
    let veye, ok_veye = binary::read_f32be(pkt, off_ve);
    off_ve += 4;
    let vea, n_vea, ok_vea = codec::read_i32(pkt, off_ve);
    off_ve += n_vea;
    assert(ok_vet && vet == java_packets::PARTICLE_POS_SOURCE_ENTITY);
    assert(ok_veid && veid == 321 && ok_veye && veye == expected_eye && ok_vea && vea == 12);
    assert_particle_tail(pkt, off_ve, false, false, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 1, 0);

    // Trail: custom target Vec3, color RGB, duration (>= 1)
    pkt.clear();
    var tr_opts = java_packets::default_particle_options();
    tr_opts.target_x = -14.5;
    tr_opts.target_y = 80.25;
    tr_opts.target_z = 33.75;
    tr_opts.trail_color_rgb = 0xFC7812;
    tr_opts.duration_ticks = 25;
    java_packets::encode_level_particles_with_options(pkt, sound::PARTICLE_TRAIL, false, false, 0.0, 64.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 1, 0, tr_opts);
    let off_tr = unwrap_particle_header(pkt, sound::PARTICLE_TRAIL);
    let trx, ok_trx = binary::read_f64be(pkt, off_tr);
    let try_, ok_try = binary::read_f64be(pkt, off_tr + 8);
    let trz, ok_trz = binary::read_f64be(pkt, off_tr + 16);
    let trc, ok_trc = binary::read_i32be(pkt, off_tr + 24);
    let trd, n_trd, ok_trd = codec::read_i32(pkt, off_tr + 28);
    assert(ok_trx && trx == -14.5 && ok_try && try_ == 80.25 && ok_trz && trz == 33.75);
    assert(ok_trc && trc == 0xFC7812 && ok_trd && trd == 25);
    assert_particle_tail(pkt, off_tr + 28 + n_trd, false, false, 0.0, 64.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 1, 0);

    // Trail: explicit origin (0, 0, 0) + non-positive duration clamped to 1
    pkt.clear();
    var tr0_opts = java_packets::default_particle_options();
    tr0_opts.has_target = true;
    tr0_opts.duration_ticks = 0;
    java_packets::encode_level_particles_with_options(pkt, sound::PARTICLE_TRAIL, false, false, 9.0, 64.0, -9.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 1, 0, tr0_opts);
    let off_tr0 = unwrap_particle_header(pkt, sound::PARTICLE_TRAIL);
    let tr0x, ok_tr0x = binary::read_f64be(pkt, off_tr0);
    let tr0y, ok_tr0y = binary::read_f64be(pkt, off_tr0 + 8);
    let tr0z, ok_tr0z = binary::read_f64be(pkt, off_tr0 + 16);
    let tr0d, n_tr0d, ok_tr0d = codec::read_i32(pkt, off_tr0 + 28);
    assert(ok_tr0x && tr0x == 0.0 && ok_tr0y && tr0y == 0.0 && ok_tr0z && tr0z == 0.0);
    assert(ok_tr0d && tr0d == 1);
    assert_particle_tail(pkt, off_tr0 + 28 + n_tr0d, false, false, 9.0, 64.0, -9.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 1, 0);

    // Geyser & GeyserBase (water_blocks: i32be >= 1, burst_impulse_base: f32be)
    pkt.clear();
    var g_opts = java_packets::default_particle_options();
    g_opts.water_blocks = 6;
    java_packets::encode_level_particles_with_options(pkt, sound::PARTICLE_GEYSER, false, false, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 1, 0, g_opts);
    let off_g = unwrap_particle_header(pkt, sound::PARTICLE_GEYSER);
    let gwb, ok_gwb = binary::read_i32be(pkt, off_g);
    assert(ok_gwb && gwb == 6);
    assert_particle_tail(pkt, off_g + 4, false, false, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 1, 0);

    pkt.clear();
    g_opts.water_blocks = 0;
    java_packets::encode_level_particles_with_options(pkt, sound::PARTICLE_GEYSER_PLUME, false, false, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 1, 0, g_opts);
    let off_gp = unwrap_particle_header(pkt, sound::PARTICLE_GEYSER_PLUME);
    let gpwb, ok_gpwb = binary::read_i32be(pkt, off_gp);
    assert(ok_gpwb && gpwb == 1);
    assert_particle_tail(pkt, off_gp + 4, false, false, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 1, 0);

    pkt.clear();
    var gb_opts = java_packets::default_particle_options();
    gb_opts.water_blocks = 4;
    gb_opts.burst_impulse_base = 2.25;
    java_packets::encode_level_particles_with_options(pkt, sound::PARTICLE_GEYSER_BASE, false, false, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 1, 0, gb_opts);
    let off_gb = unwrap_particle_header(pkt, sound::PARTICLE_GEYSER_BASE);
    let gbwb, ok_gbwb = binary::read_i32be(pkt, off_gb);
    let gbimp, ok_gbimp = binary::read_f32be(pkt, off_gb + 4);
    assert(ok_gbwb && gbwb == 4 && ok_gbimp && gbimp == 2.25);
    assert_particle_tail(pkt, off_gb + 8, false, false, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 1, 0);

    // None (SimpleParticleType): 0 option bytes + randomization_type preserved & clamped
    pkt.clear();
    java_packets::encode_level_particles_with_options(
        pkt, sound::PARTICLE_CRIT, false, false, 3.0, 4.0, 5.0, 0.0, 0.0, 0.0, 0.5, 0.5, 0.5, 7, java_packets::PARTICLE_RANDOM_ALTERNATIVE_WITH_SPEED, gb_opts,
    );
    let off_none = unwrap_particle_header(pkt, sound::PARTICLE_CRIT);
    assert_particle_tail(pkt, off_none, false, false, 3.0, 4.0, 5.0, 0.0, 0.0, 0.0, 0.5, 0.5, 0.5, 7, java_packets::PARTICLE_RANDOM_ALTERNATIVE_WITH_SPEED);

    pkt.clear();
    java_packets::encode_level_particles_with_options(
        pkt, sound::PARTICLE_CRIT, false, false, 3.0, 4.0, 5.0, 0.0, 0.0, 0.0, 0.5, 0.5, 0.5, 7, 9, gb_opts,
    );
    let off_none2 = unwrap_particle_header(pkt, sound::PARTICLE_CRIT);
    assert_particle_tail(pkt, off_none2, false, false, 3.0, 4.0, 5.0, 0.0, 0.0, 0.0, 0.5, 0.5, 0.5, 7, java_packets::PARTICLE_RANDOM_DEFAULT);
}

fn test_particle_scale_clamping_and_non_finite() {
    var nan32_b:  u8[>..] = [0x7F, 0xC0, 0x00, 0x00];
    var pinf32_b: u8[>..] = [0x7F, 0x80, 0x00, 0x00];
    var ninf32_b: u8[>..] = [0xFF, 0x80, 0x00, 0x00];
    var nan64_b:  u8[>..] = [0x7F, 0xF8, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00];
    var pinf64_b: u8[>..] = [0x7F, 0xF0, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00];
    let nan32, ok_n32 = binary::read_f32be(nan32_b, 0);
    let pinf32, ok_p32 = binary::read_f32be(pinf32_b, 0);
    let ninf32, ok_m32 = binary::read_f32be(ninf32_b, 0);
    let nan64, ok_n64 = binary::read_f64be(nan64_b, 0);
    let pinf64, ok_p64 = binary::read_f64be(pinf64_b, 0);
    assert(ok_n32 && ok_p32 && ok_m32 && ok_n64 && ok_p64);

    // Dust & DustColorTransition scale clamped to Vanilla [0.01f, 4.0f], non-finite -> 1.0f
    assert(java_packets::clamp_particle_scale(-2.0) == java_packets::PARTICLE_SCALE_MIN);
    assert(java_packets::clamp_particle_scale(0.0) == java_packets::PARTICLE_SCALE_MIN);
    assert(java_packets::clamp_particle_scale(0.005) == java_packets::PARTICLE_SCALE_MIN);
    assert(java_packets::clamp_particle_scale(java_packets::PARTICLE_SCALE_MIN) == java_packets::PARTICLE_SCALE_MIN);
    assert(java_packets::clamp_particle_scale(2.5) == 2.5);
    assert(java_packets::clamp_particle_scale(java_packets::PARTICLE_SCALE_MAX) == java_packets::PARTICLE_SCALE_MAX);
    assert(java_packets::clamp_particle_scale(9.5) == java_packets::PARTICLE_SCALE_MAX);
    assert(java_packets::clamp_particle_scale(nan32) == 1.0);
    assert(java_packets::clamp_particle_scale(pinf32) == 1.0);
    assert(java_packets::clamp_particle_scale(ninf32) == 1.0);

    var pkt: u8[>..] = [];
    var opts = java_packets::default_particle_options();
    opts.scale = 0.001;
    java_packets::encode_level_particles_with_options(pkt, sound::PARTICLE_DUST, false, false, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 1, 0, opts);
    let sc_lo, ok_slo = binary::read_f32be(pkt, unwrap_particle_header(pkt, sound::PARTICLE_DUST) + 4);
    assert(ok_slo && sc_lo == java_packets::PARTICLE_SCALE_MIN);

    pkt.clear();
    opts.scale = 12.0;
    java_packets::encode_level_particles_with_options(pkt, sound::PARTICLE_DUST_COLOR_TRANSITION, false, false, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 1, 0, opts);
    let sc_hi, ok_shi = binary::read_f32be(pkt, unwrap_particle_header(pkt, sound::PARTICLE_DUST_COLOR_TRANSITION) + 8);
    assert(ok_shi && sc_hi == java_packets::PARTICLE_SCALE_MAX);

    pkt.clear();
    opts.scale = nan32;
    java_packets::encode_level_particles_with_options(pkt, sound::PARTICLE_DUST, false, false, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 1, 0, opts);
    let sc_nan, ok_snan = binary::read_f32be(pkt, unwrap_particle_header(pkt, sound::PARTICLE_DUST) + 4);
    assert(ok_snan && sc_nan == 1.0);

    // Non-finite sanitization across Spell, DragonBreath, SculkCharge, Vibration entity, Trail, GeyserBase
    pkt.clear();
    var nf = java_packets::default_particle_options();
    nf.power = nan32;
    java_packets::encode_level_particles_with_options(pkt, sound::PARTICLE_EFFECT, false, false, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 1, 0, nf);
    let ef_p, ok_efp = binary::read_f32be(pkt, unwrap_particle_header(pkt, sound::PARTICLE_EFFECT) + 4);
    assert(ok_efp && ef_p == 1.0);

    pkt.clear();
    nf.power = pinf32;
    java_packets::encode_level_particles_with_options(pkt, sound::PARTICLE_DRAGON_BREATH, false, false, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 1, 0, nf);
    let db_p, ok_dbp = binary::read_f32be(pkt, unwrap_particle_header(pkt, sound::PARTICLE_DRAGON_BREATH));
    assert(ok_dbp && db_p == 1.0);

    pkt.clear();
    nf.roll = ninf32;
    java_packets::encode_level_particles_with_options(pkt, sound::PARTICLE_SCULK_CHARGE, false, false, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 1, 0, nf);
    let sc_r, ok_scr = binary::read_f32be(pkt, unwrap_particle_header(pkt, sound::PARTICLE_SCULK_CHARGE));
    assert(ok_scr && sc_r == 0.0);

    pkt.clear();
    nf.position_source_type = java_packets::PARTICLE_POS_SOURCE_ENTITY;
    nf.entity_id = -4;
    nf.entity_eye_height = nan32;
    java_packets::encode_level_particles_with_options(pkt, sound::PARTICLE_VIBRATION, false, false, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 1, 0, nf);
    var off_v = unwrap_particle_header(pkt, sound::PARTICLE_VIBRATION);
    let vt, n_vt, ok_vt = codec::read_i32(pkt, off_v);
    assert(ok_vt && vt == java_packets::PARTICLE_POS_SOURCE_ENTITY);
    off_v += n_vt;
    let veid, n_veid, ok_veid = codec::read_i32(pkt, off_v);
    off_v += n_veid;
    let veye, ok_veye = binary::read_f32be(pkt, off_v);
    assert(ok_veid && veid == 0 && ok_veye && veye == 0.0);

    pkt.clear();
    var tr_nf = java_packets::default_particle_options();
    tr_nf.target_x = nan64;
    tr_nf.target_y = pinf64;
    tr_nf.target_z = 33.75;
    java_packets::encode_level_particles_with_options(pkt, sound::PARTICLE_TRAIL, false, false, 10.0, 64.0, -5.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 1, 0, tr_nf);
    let off_t = unwrap_particle_header(pkt, sound::PARTICLE_TRAIL);
    let tx, ok_tx = binary::read_f64be(pkt, off_t);
    let ty, ok_ty = binary::read_f64be(pkt, off_t + 8);
    let tz, ok_tz = binary::read_f64be(pkt, off_t + 16);
    assert(ok_tx && tx == 10.0 && ok_ty && ty == 64.0 && ok_tz && tz == 33.75);

    pkt.clear();
    var gb_nf = java_packets::default_particle_options();
    gb_nf.water_blocks = -2;
    gb_nf.burst_impulse_base = nan32;
    java_packets::encode_level_particles_with_options(pkt, sound::PARTICLE_GEYSER_POOF, false, false, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 1, 0, gb_nf);
    let off_gb = unwrap_particle_header(pkt, sound::PARTICLE_GEYSER_POOF);
    let wb, ok_wb = binary::read_i32be(pkt, off_gb);
    let imp, ok_imp = binary::read_f32be(pkt, off_gb + 4);
    assert(ok_wb && wb == 1 && ok_imp && imp == 1.0);
}

fn assert_particle_cmd_matches(
    pid:      i32,
    ev_name:  const u8[:],
    raw_tok:  const u8[:],
    expected: java_packets::ParticleOptions,
) {
    var ev = command::ParticleCmdEvent {
        particle_id: pid,
        x:           12.5,
        y:           68.0,
        z:           -7.25,
        dx:          0.25,
        dy:          0.5,
        dz:          0.75,
        speed:       0.5,
        count:       4,
        force:       true,
    };
    let n = if ev_name.len < 64 { ev_name.len } else { 64 };
    for i in n { ev.name.push(ev_name[i]); }
    var got: u8[>..] = [];
    var exp: u8[>..] = [];
    java_proto::encode_particle_cmd_event(got, pid, ev, raw_tok);
    java_packets::encode_level_particles_with_options(
        exp, pid, true, false, 12.5, 68.0, -7.25,
        0.25, 0.5, 0.75, 0.5, 0.5, 0.5, 4,
        java_packets::PARTICLE_RANDOM_DEFAULT, expected,
    );
    assert_bytes_eq(got, exp);
}

fn test_particle_cmd_speed_vector_and_options() {
    // find_cmd_first_arg extracts particle token directly, with namespace/slash, and after execute ... run.
    assert(java_proto::find_cmd_first_arg("particle minecraft:dust{color:[1.0,0.0,0.0],scale:2.0} 0 64 0", "particle", "minecraft:particle") == "minecraft:dust{color:[1.0,0.0,0.0],scale:2.0}");
    assert(java_proto::find_cmd_first_arg("/minecraft:particle flame 0 64 0", "particle", "minecraft:particle") == "flame");
    assert(java_proto::find_cmd_first_arg("execute as @a at @s run particle dust{color:65280,scale:1.5} ~ ~ ~", "particle", "minecraft:particle") == "dust{color:65280,scale:1.5}");
    assert(java_proto::find_cmd_first_arg("execute run say run particle dust{color:255}", "particle", "minecraft:particle") == "");

    // Speed vector propagates (spd, spd, spd) instead of legacy (spd, 0.0, 0.0).
    var ev_flame = command::ParticleCmdEvent {
        name:        "flame",
        particle_id: sound::PARTICLE_FLAME,
        x:           1.5,
        y:           65.25,
        z:           -3.5,
        dx:          0.25,
        dy:          0.5,
        dz:          0.75,
        speed:       0.5,
        count:       7,
        force:       true,
    };
    var pkt: u8[>..] = [];
    java_proto::encode_particle_cmd_event(pkt, sound::PARTICLE_FLAME, ev_flame, "");
    let off_f = unwrap_particle_header(pkt, sound::PARTICLE_FLAME);
    assert_particle_tail(pkt, off_f, true, false, 1.5, 65.25, -3.5, 0.25, 0.5, 0.75, 0.5, 0.5, 0.5, 7, java_packets::PARTICLE_RANDOM_DEFAULT);

    // Dust float RGB list + scale.
    var o_dust = java_packets::default_particle_options();
    o_dust.color_rgb = 16711808; // 0xFF0080 (0.5 * 255 + 0.5 -> 128)
    o_dust.scale = 2.5;
    assert_particle_cmd_matches(sound::PARTICLE_DUST, "dust", "dust{color:[1.0,0.0,0.5],scale:2.5}", o_dust);

    // Mismatched raw_tok falls back to ev.name options.
    var o_fb = java_packets::default_particle_options();
    o_fb.color_rgb = 65280;
    o_fb.scale = 1.5;
    assert_particle_cmd_matches(sound::PARTICLE_DUST, "dust{color:65280,scale:1.5}", "flame{color:[0.0,0.0,1.0]}", o_fb);

    // Spell effect / instant_effect use unclamped power.
    var o_eff = java_packets::default_particle_options();
    o_eff.color_rgb = 1122867;
    o_eff.power = 3.25;
    assert_particle_cmd_matches(sound::PARTICLE_EFFECT, "effect", "minecraft:effect{color:1122867,power:3.25}", o_eff);

    // Dust color transition.
    var o_dct = java_packets::default_particle_options();
    o_dct.color_rgb = 65280;
    o_dct.to_color_rgb = 16711935;
    o_dct.scale = 1.25;
    assert_particle_cmd_matches(sound::PARTICLE_DUST_COLOR_TRANSITION, "dust_color_transition", "dust_color_transition{from_color:65280,to_color:16711935,scale:1.25}", o_dct);

    // EntityEffect float RGBA list and signed int ARGB (tinted_leaves).
    var o_ee = java_packets::default_particle_options();
    o_ee.color_argb = 0x80FF0000;
    assert_particle_cmd_matches(sound::PARTICLE_ENTITY_EFFECT, "entity_effect", "entity_effect{color:[1.0,0.0,0.0,0.5]}", o_ee);

    var o_tl = java_packets::default_particle_options();
    o_tl.color_argb = 0xFF00FF00;
    assert_particle_cmd_matches(sound::PARTICLE_TINTED_LEAVES, "tinted_leaves", "tinted_leaves{color:-16711936}", o_tl);

    // BlockState string and compound {Name:...}.
    let gold_cid, ok_gold = command::resolve_block_state("minecraft:gold_block");
    assert(ok_gold);
    let gold_java = blockconv::canonical_to_java(gold_cid);
    assert(gold_java != 1);
    var o_blk = java_packets::default_particle_options();
    o_blk.block_state_id = gold_java;
    assert_particle_cmd_matches(sound::PARTICLE_BLOCK, "block", "block{block_state:\"minecraft:gold_block\"}", o_blk);
    assert_particle_cmd_matches(sound::PARTICLE_FALLING_DUST, "falling_dust", "falling_dust{block_state:{Name:\"minecraft:gold_block\"}}", o_blk);

    // ItemStack compound {id, count}.
    let dia_id = item::id_by_name("minecraft:diamond");
    assert(dia_id > 1);
    var o_item = java_packets::default_particle_options();
    o_item.item_id = dia_id;
    o_item.item_count = 3;
    assert_particle_cmd_matches(sound::PARTICLE_ITEM, "item", "item{item:{id:\"minecraft:diamond\",count:3}}", o_item);

    // SculkCharge, DragonBreath, Shriek.
    var o_sc = java_packets::default_particle_options();
    o_sc.roll = 1.5;
    assert_particle_cmd_matches(sound::PARTICLE_SCULK_CHARGE, "sculk_charge", "sculk_charge{roll:1.5}", o_sc);

    var o_db = java_packets::default_particle_options();
    o_db.power = 2.25;
    assert_particle_cmd_matches(sound::PARTICLE_DRAGON_BREATH, "dragon_breath", "dragon_breath{power:2.25}", o_db);

    var o_sh = java_packets::default_particle_options();
    o_sh.delay_ticks = 12;
    assert_particle_cmd_matches(sound::PARTICLE_SHRIEK, "shriek", "shriek{delay:12}", o_sh);

    // Vibration (block int array & entity source).
    var o_vb = java_packets::default_particle_options();
    o_vb.arrival_ticks = 20;
    o_vb.has_target = true;
    o_vb.target_x = 10.0;
    o_vb.target_y = 64.0;
    o_vb.target_z = -5.0;
    assert_particle_cmd_matches(sound::PARTICLE_VIBRATION, "vibration", "vibration{destination:{type:\"minecraft:block\",pos:[I;10,64,-5]},arrival_in_ticks:20}", o_vb);

    var o_ve = java_packets::default_particle_options();
    o_ve.position_source_type = java_packets::PARTICLE_POS_SOURCE_ENTITY;
    o_ve.entity_id = 42;
    o_ve.entity_eye_height = 1.5;
    o_ve.arrival_ticks = 8;
    assert_particle_cmd_matches(sound::PARTICLE_VIBRATION, "vibration", "vibration{destination:{type:\"minecraft:entity\",source:42,y_offset:1.5},arrival_in_ticks:8}", o_ve);

    // Trail, Geyser, GeyserBase.
    var o_tr = java_packets::default_particle_options();
    o_tr.has_target = true;
    o_tr.target_x = 4.5;
    o_tr.target_y = 70.0;
    o_tr.target_z = -2.5;
    o_tr.trail_color_rgb = 43775;
    o_tr.duration_ticks = 15;
    assert_particle_cmd_matches(sound::PARTICLE_TRAIL, "trail", "trail{target:[4.5,70.0,-2.5],color:43775,duration:15}", o_tr);

    var o_gy = java_packets::default_particle_options();
    o_gy.water_blocks = 6;
    assert_particle_cmd_matches(sound::PARTICLE_GEYSER, "geyser", "geyser{water_blocks:6}", o_gy);

    var o_gb = java_packets::default_particle_options();
    o_gb.water_blocks = 4;
    o_gb.burst_impulse_base = 2.5;
    assert_particle_cmd_matches(sound::PARTICLE_GEYSER_BASE, "geyser_base", "geyser_base{water_blocks:4,burst_impulse_base:2.5}", o_gb);
}

fn fx2_accept_loopback_pair(lfd: i64, port: i32) -> i64, i64 {
    let cfd = net::tcp_connect("127.0.0.1", port);
    assert(cfd >= 0);
    var sfd: i64 = -1;
    for _ in 50 {
        let afd = net::tcp_accept(lfd);
        if afd >= 0 {
            sfd = afd;
            break;
        }
        sleep_ms(1);
    }
    assert(sfd >= 0);
    return cfd, sfd;
}

fn test_ban_ip_online_resolution_and_java_kick() {
    command::reset_bans();
    command::reset_ip_bans();
    command::reset_online_peer_ips();

    // Online peer-IP registry CRUD + validation.
    command::set_online_peer_ip("Alice", "198.51.100.7");
    let got_ip, ok_ip = command::find_online_peer_ip("alice");
    assert(ok_ip && got_ip == "198.51.100.7");
    command::set_online_peer_ip("BadHost", "not-an-ip");
    let _, ok_bad = command::find_online_peer_ip("BadHost");
    assert(!ok_bad);
    command::clear_online_peer_ip("ALICE");
    let _, ok_cleared = command::find_online_peer_ip("alice");
    assert(!ok_cleared);

    var w = world::World {};
    var pmgr = player::Manager {};
    var perms = permission::Engine {};
    var mobs = mob::Store {};
    permission::set_op_level(perms, "AdminOp", permission::OP_LEVEL_ADMIN);

    let idx_admin = player::spawn_player(pmgr, "AdminOp", version::Edition.Java, 0.0, 64.0, 0.0, 1);
    let idx_a = player::spawn_player(pmgr, "TargetOne", version::Edition.Java, 1.0, 64.0, 0.0, 0);
    let idx_b = player::spawn_player(pmgr, "TargetAlt", version::Edition.Java, 2.0, 64.0, 0.0, 0);
    let idx_safe = player::spawn_player(pmgr, "SafeUser", version::Edition.Java, 3.0, 64.0, 0.0, 0);

    // Non-OP denied before resolving username; offline & unknown targets return commands.banip.invalid.
    command::set_online_peer_ip("TargetOne", "198.51.100.42");
    assert(!command::dispatch("SafeUser", false, "/ban-ip TargetOne", w, pmgr, perms).ok);
    assert(!command::is_ip_banned("198.51.100.42"));

    pmgr.players[idx_a].online = false;
    let r_off = command::dispatch("AdminOp", false, "/ban-ip TargetOne", w, pmgr, perms);
    assert(!r_off.ok && r_off.i18n_key == "commands.banip.invalid");
    pmgr.players[idx_a].online = true;

    let r_unk = command::dispatch("AdminOp", false, "/ban-ip GhostPlayer", w, pmgr, perms);
    assert(!r_unk.ok && r_unk.i18n_key == "commands.banip.invalid");

    // Case-insensitive username -> IP resolution + duplicate rejection.
    let r_ok = command::dispatch("AdminOp", false, "/ban-ip targetone raid", w, pmgr, perms);
    assert(r_ok.ok && r_ok.action == command::CommandActionKind.BanPlayer);
    assert(r_ok.target_name == "198.51.100.42" && command::is_ip_banned("198.51.100.42"));
    let r_dup = command::dispatch("AdminOp", false, "/ban-ip 198.51.100.42 dup", w, pmgr, perms);
    assert(!r_dup.ok && r_dup.i18n_key == "commands.banip.failed");

    // Uncompressed IPv6 (>32 chars) truncated target_name matching.
    let full_v6: const u8[:] = "2001:0db8:85a3:0000:0000:8a2e:0370:7334";
    assert(command::dispatch("AdminOp", false, "/ban-ip 2001:0db8:85a3:0000:0000:8a2e:0370:7334 v6test", w, pmgr, perms).ok);
    assert(java_proto::is_java_ban_ip_match(full_v6, full_v6[..32]));
    assert(!java_proto::is_java_ban_ip_match("2001:0db8:85a3:0000:0000:8a2e:0370:9999", full_v6[..32]));

    // Java handle_java_chat_cmd temp-binds peer_ip, bans TargetOne's IP, kicks all matching peers, and clears binding.
    command::reset_ip_bans();
    command::reset_online_peer_ips();
    let lfd = net::tcp_listen("127.0.0.1", 27651);
    assert(lfd >= 0);
    let c_adm, s_adm = fx2_accept_loopback_pair(lfd, 27651);
    let c_a, s_a = fx2_accept_loopback_pair(lfd, 27651);
    let c_b, s_b = fx2_accept_loopback_pair(lfd, 27651);
    let c_sf, s_sf = fx2_accept_loopback_pair(lfd, 27651);

    var srv = java_proto::Server {};
    srv.conns.push(java_proto::JavaConn { fd: s_adm, peer_ip: "203.0.113.1", state: java_proto::ConnState.Play, username: "AdminOp", player_idx: idx_admin, entity_id: pmgr.players[idx_admin].entity_id });
    srv.conns.push(java_proto::JavaConn { fd: s_a, peer_ip: "203.0.113.9", state: java_proto::ConnState.Play, username: "TargetOne", player_idx: idx_a, entity_id: pmgr.players[idx_a].entity_id });
    srv.conns.push(java_proto::JavaConn { fd: s_b, peer_ip: "203.0.113.9", state: java_proto::ConnState.Play, username: "TargetAlt", player_idx: idx_b, entity_id: pmgr.players[idx_b].entity_id });
    srv.conns.push(java_proto::JavaConn { fd: s_sf, peer_ip: "203.0.113.2", state: java_proto::ConnState.Play, username: "SafeUser", player_idx: idx_safe, entity_id: pmgr.players[idx_safe].entity_id });

    var jcmd: u8[>..] = [];
    codec::write_string(jcmd, "ban-ip TargetOne flood");
    java_proto::handle_java_chat_cmd(srv, srv.conns[0], jcmd, w, pmgr, perms, mobs);

    assert(command::is_ip_banned("203.0.113.9"));
    assert(srv.conns[1].state == java_proto::ConnState.Closed && srv.conns[1].tx_error);
    assert(srv.conns[2].state == java_proto::ConnState.Closed && srv.conns[2].tx_error);
    assert(srv.conns[0].state == java_proto::ConnState.Play && !srv.conns[0].tx_error);
    assert(srv.conns[3].state == java_proto::ConnState.Play && !srv.conns[3].tx_error);
    let _, still_bound = command::find_online_peer_ip("TargetOne");
    assert(!still_bound);

    // Verify CB_PLAY_DISCONNECT (packet ID 32) was flushed to kicked client.
    var rx: u8[>..] = [];
    for _ in 20 {
        let got = net::tcp_recv(c_a, rx, 512);
        if rx.len >= 4 || got < 0 { break; }
        sleep_ms(1);
    }
    let plen, n0, ok0 = codec::read_i32(rx, 0);
    let dpid, _, ok1 = codec::read_i32(rx, n0);
    assert(ok0 && plen > 0 && ok1 && dpid == 32);

    net::close(c_adm);
    net::close(s_adm);
    net::close(c_a);
    net::close(s_a);
    net::close(c_b);
    net::close(s_b);
    net::close(c_sf);
    net::close(s_sf);
    net::close(lfd);
    command::reset_bans();
    command::reset_ip_bans();
    command::reset_online_peer_ips();
}

fn main() {
    test_particle_26_3_ids();
    test_particle_payload_descriptors();
    test_particle_range_culling();
    test_particle_all_22_parameterized_descriptors();
    test_particle_default_equivalence();
    test_particle_custom_block_dust_color_item();
    test_particle_custom_sculk_vibration_trail_geyser();
    test_particle_scale_clamping_and_non_finite();
    test_particle_cmd_speed_vector_and_options();
    test_ban_ip_online_resolution_and_java_kick();
    print("[PASS] test_area13_fx2_particles (10 suites)\n");
}
