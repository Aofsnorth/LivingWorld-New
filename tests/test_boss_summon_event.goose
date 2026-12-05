// Regression test: player `/summon minecraft:wither` & `ender_dragon` enqueue into
// `entity.boss.pending_summon`, drain in `server::tick_command_instant_health`, and emit
// Java 26.3 `minecraft:boss_event` (CB_PLAY_BOSS_EVENT = 9).
import std;
import lw from "../src";
import lw.core.net;
import lw.core.config;
import lw.core.version;
import lw.gameplay.permission;
import lw.world.world;
import lw.entity.player;
import lw.entity.mob;
import lw.entity.boss;
import lw.protocol.codec;
import lw.protocol.java;
import lw.protocol.bedrock;
import lw.protocol.crossplay;
import lw.server.server;
import lw.server.tick_state;
import lw.server.tick_boss_raid;
import lw.server.tick_players;

fn run_all() {
    test_player_summon_wither_and_dragon_emits_boss_event();
    test_bossbar_dedup_unchanged_and_dirty_updates();
    print("[PASS] test_boss_summon_event");
}

fn test_player_summon_wither_and_dragon_emits_boss_event() {
    var rt = server::Runtime {};
    rt.cfg = config::default_config();
    var w = world::World {};
    world::init(w, rt.cfg.world, 2603);
    var pmgr = player::Manager {};
    let pidx = player::spawn_player(pmgr, "WitherCaster", version::Edition.Java, 4.5, 64.0, 4.5, 0);
    var perms = permission::Engine {};
    permission::init_defaults(perms);
    permission::set_op(perms, "WitherCaster", true);
    var mobs = mob::Store {};

    var jsrv = java_proto::Server {};
    let lfd = net::tcp_listen("127.0.0.1", 26694);
    assert(lfd >= 0);
    let cfd = net::tcp_connect("127.0.0.1", 26694);
    assert(cfd >= 0);
    var sfd: i64 = -1;
    for _ in 50 {
        let afd = net::tcp_accept(lfd);
        if afd >= 0 { sfd = afd; break; }
        sleep_ms(1);
    }
    assert(sfd >= 0);
    jsrv.conns.push(java_proto::JavaConn {
        fd:         sfd,
        state:      java_proto::ConnState.Play,
        username:   "WitherCaster",
        player_idx: pidx,
        entity_id:  pmgr.players[pidx].entity_id,
    });

    // Reset global boss state & drain any stray summons.
    server::g_boss_raid = server::BossRaidState {};
    var scratch: boss::PendingBossSummon[>..] = [];
    boss::drain_pending_boss_summons(scratch);

    // 1. Player runs `/summon minecraft:wither 10 66 10` via Java play chat command handler.
    var cmd_payload: u8[>..] = [];
    codec::write_string(cmd_payload, "summon minecraft:wither 10 66 10");
    java_proto::handle_java_chat_cmd(jsrv, jsrv.conns[0], cmd_payload, w, pmgr, perms, mobs);
    assert(boss::has_pending_boss_summons());
    assert(mobs.mobs.len == 1 && mobs.mobs[0].alive);
    assert(mobs.mobs[0].x == 10.5 && mobs.mobs[0].y == 66.0 && mobs.mobs[0].z == 10.5);

    // 2. Server tick drains pending boss summon queue -> starts Wither -> syncs boss bar.
    server::tick_command_instant_health(jsrv, pmgr, true);
    assert(!boss::has_pending_boss_summons());
    assert(server::g_boss_raid.has_wither && server::g_boss_raid.wither.alive);

    server::tick_boss_raid_and_spawners(server::g_boss_raid, rt, w, pmgr, mobs, jsrv, true);
    java_proto::flush_all_tx(jsrv);
    assert(server::g_boss_raid.wither_bar_added && server::g_boss_raid.boss_bar_events >= 1);

    // 3. Verify wire output contains Java 26.3 CB_PLAY_BOSS_EVENT (ID 9).
    var rx: u8[>..] = [];
    var idle = 0;
    for _ in 100 {
        let got = net::tcp_recv(cfd, rx, 4096);
        if got > 0 { idle = 0; }
        else {
            if rx.len > 0 { idle++; if idle >= 10 { break; } }
            sleep_ms(1);
        }
    }
    assert(rx.len > 0);
    var saw_boss_event = false;
    var off: i64 = 0;
    while off < rx.len {
        let flen, nl, okl = codec::read_i32(rx, off);
        assert(okl && flen > 0 && off + nl + flen <= rx.len);
        let pid, _, okp = codec::read_i32(rx, off + nl);
        assert(okp);
        if pid == 9 { saw_boss_event = true; } // Java 26.3 minecraft:boss_event (0x09)
        off += nl + flen;
    }
    assert(saw_boss_event);

    // 4. Player runs `/summon minecraft:ender_dragon 0 80 0` -> drains and starts Ender Dragon.
    var drag_payload: u8[>..] = [];
    codec::write_string(drag_payload, "summon minecraft:ender_dragon 0 80 0");
    java_proto::handle_java_chat_cmd(jsrv, jsrv.conns[0], drag_payload, w, pmgr, perms, mobs);
    assert(boss::has_pending_boss_summons());
    assert(mobs.mobs.len >= 2 && mobs.mobs[mobs.mobs.len - 1].alive);
    assert(mobs.mobs[mobs.mobs.len - 1].x == 0.5 && mobs.mobs[mobs.mobs.len - 1].y == 80.0 && mobs.mobs[mobs.mobs.len - 1].z == 0.5);
    server::tick_command_instant_health(jsrv, pmgr, true);
    assert(!boss::has_pending_boss_summons());
    assert(server::g_boss_raid.has_dragon && server::g_boss_raid.dragon.alive);

    net::close(cfd);
    net::close(sfd);
    net::close(lfd);
}

fn drain_boss_event_count(cfd: i64, expect_data: bool) -> i32 {
    var rx: u8[>..] = [];
    var idle = 0;
    let max_iters = if expect_data { 80 } else { 15 };
    for _ in max_iters {
        let got = net::tcp_recv(cfd, rx, 4096);
        if got > 0 { idle = 0; }
        else {
            if rx.len > 0 { idle++; if idle >= 8 { break; } }
            sleep_ms(1);
        }
    }
    var count: i32 = 0;
    var off:   i64 = 0;
    while off < rx.len {
        let flen, nl, okl = codec::read_i32(rx, off);
        assert(okl && flen > 0 && off + nl + flen <= rx.len);
        let pid, _, okp = codec::read_i32(rx, off + nl);
        assert(okp);
        if pid == 9 { count++; }
        off += nl + flen;
    }
    return count;
}

fn test_bossbar_dedup_unchanged_and_dirty_updates() {
    var jsrv = java_proto::Server {};
    var bsrv = bedrock_proto::Server {};
    let lfd = net::tcp_listen("127.0.0.1", 26695);
    assert(lfd >= 0);
    let cfd = net::tcp_connect("127.0.0.1", 26695);
    assert(cfd >= 0);
    var sfd: i64 = -1;
    for _ in 50 {
        let afd = net::tcp_accept(lfd);
        if afd >= 0 { sfd = afd; break; }
        sleep_ms(1);
    }
    assert(sfd >= 0);
    jsrv.conns.push(java_proto::JavaConn {
        fd:         sfd,
        state:      java_proto::ConnState.Play,
        username:   "BossDedupBot",
        player_idx: 0,
        entity_id:  42,
    });

    crossplay::reset_bossbar_sync_cache();
    let buuid:    u8[16] = [0x4C, 0x57, 0x42, 0x09, 0, 0, 0x40, 0, 0x80, 0, 0, 0, 0, 0, 0, 0x09];
    let actor_id: i64    = 90099;

    // 1. Initial sync emits ADD (1 packet).
    let n_add = crossplay::broadcast_bossbar_sync(jsrv, bsrv, buuid, actor_id, "Wither", 1.0, 5, 0, 1);
    java_proto::flush_all_tx(jsrv);
    assert(n_add == 1);
    assert(drain_boss_event_count(cfd, true) == 1);

    // 2. Unchanged ticks emit 0 redundant updates (both sync & direct update_health).
    for _ in 10 {
        let n_noop = crossplay::broadcast_bossbar_sync(jsrv, bsrv, buuid, actor_id, "Wither", 1.0, 5, 0, 1);
        assert(n_noop == 0);
        crossplay::broadcast_bossbar_update_health(jsrv, bsrv, buuid, actor_id, "Wither", 1.0, 5, 0);
    }
    java_proto::flush_all_tx(jsrv);
    assert(drain_boss_event_count(cfd, false) == 0);

    // 3. Health change emits exactly 1 UPDATE_HEALTH packet.
    let n_hp = crossplay::broadcast_bossbar_sync(jsrv, bsrv, buuid, actor_id, "Wither", 0.5, 5, 0, 1);
    java_proto::flush_all_tx(jsrv);
    assert(n_hp == 1);
    assert(drain_boss_event_count(cfd, true) == 1);

    // 4. Title change emits exactly 1 UPDATE_TITLE packet.
    let n_title = crossplay::broadcast_bossbar_sync(jsrv, bsrv, buuid, actor_id, "Wither Phase 2", 0.5, 5, 0, 1);
    java_proto::flush_all_tx(jsrv);
    assert(n_title == 1);
    assert(drain_boss_event_count(cfd, true) == 1);

    // 5. Style change emits exactly 1 UPDATE_STYLE packet; flags change emits 1 UPDATE_PROPERTIES.
    let n_style = crossplay::broadcast_bossbar_sync(jsrv, bsrv, buuid, actor_id, "Wither Phase 2", 0.5, 2, 1, 1);
    java_proto::flush_all_tx(jsrv);
    assert(n_style == 1);
    assert(drain_boss_event_count(cfd, true) == 1);

    let n_flags = crossplay::broadcast_bossbar_sync(jsrv, bsrv, buuid, actor_id, "Wither Phase 2", 0.5, 2, 1, 3);
    java_proto::flush_all_tx(jsrv);
    assert(n_flags == 1);
    assert(drain_boss_event_count(cfd, true) == 1);

    // 6. REMOVE clears cache so subsequent sync re-emits ADD (1 packet each).
    crossplay::broadcast_bossbar_remove(jsrv, bsrv, buuid, actor_id);
    java_proto::flush_all_tx(jsrv);
    assert(drain_boss_event_count(cfd, true) == 1);

    let n_readd = crossplay::broadcast_bossbar_sync(jsrv, bsrv, buuid, actor_id, "Wither Phase 2", 0.5, 2, 1, 3);
    java_proto::flush_all_tx(jsrv);
    assert(n_readd == 1);
    assert(drain_boss_event_count(cfd, true) == 1);

    net::close(cfd);
    net::close(sfd);
    net::close(lfd);
}

fn main() {
    run_all();
}
