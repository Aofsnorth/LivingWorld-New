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
import lw.server.server;
import lw.server.tick_state;
import lw.server.tick_boss_raid;
import lw.server.tick_players;

fn run_all() {
    test_player_summon_wither_and_dragon_emits_boss_event();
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
    server::tick_command_instant_health(jsrv, pmgr, true);
    assert(!boss::has_pending_boss_summons());
    assert(server::g_boss_raid.has_dragon && server::g_boss_raid.dragon.alive);

    net::close(cfd);
    net::close(sfd);
    net::close(lfd);
}

fn main() {
    run_all();
}
