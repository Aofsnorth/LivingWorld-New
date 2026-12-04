// Java Edition Packet Dispatch Router (delegates to handshake, play_world, play_actions).
//
// Invariants:
// - Dispatches Play packets strictly when `c.state == ConnState.Play` and `c.player_idx` is in
//   bounds for `pmgr.players`; `Closed` connections ignore all payloads.
// - Non-Play, non-Closed states (`Handshake`, `Status`, `Login`, `Configuration`) route exclusively
//   to `handle_pre_play`, preventing Play handlers from running before Login/Configuration completes.
namespace java_proto;

import entity.drops;
import gameplay.permission;
import gameplay.container;
import world.world;
import entity.player;
import entity.mob;
import protocol.java_packets;
import protocol.java.types;
import protocol.java.handshake;
import protocol.java.play_world;
import protocol.java.play_actions;

// Hot-path no-op Play packet IDs (26.3: 0x0D minecraft:client_tick_end).
const SB_PLAY_CLIENT_TICK_END_ID: i32 = 13;

fn handle_packet(
    s:          Server&,
    c:          JavaConn&,
    pid:        i32,
    payload:    const u8[:],
    w:          world::World&,
    pmgr:       player::Manager&,
    perms:      permission::Engine&,
    drop_store: drops::Store&,
    mobs:       mob::Store&,
    containers: container::Store&,
) {
    match c.state {
        Play => {
            if pid == SB_PLAY_CLIENT_TICK_END_ID { return; }
            if c.player_idx < 0 || c.player_idx >= pmgr.players.len { return; }
            if handle_play_world(s, c, pid, payload, w, pmgr, drop_store, mobs, containers) {
                return;
            }
            if pid == java_packets::SB_PLAY_SEEN_ADVANCEMENTS {
                var adv_tab: u8[>..] = [];
                let _, _ = java_packets::decode_seen_advancements(payload, adv_tab);
                return;
            }
            if pid == java_packets::SB_PLAY_PICK_ITEM_FROM_BLOCK {
                handle_java_pick_block(s, c, payload, w, pmgr);
                return;
            }
            handle_play_actions(s, c, pid, payload, w, pmgr, perms, drop_store, mobs, containers);
        },
        Closed => {},
        _ => {
            handle_pre_play(s, c, pid, payload, w, pmgr, drop_store, mobs);
        },
    }
}
