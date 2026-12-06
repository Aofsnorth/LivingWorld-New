// Bedrock Edition 26.66 (Protocol 2225) Scoreboard Packet Codecs.
// Implements v1.26.66 Cereal wire encoders for RemoveObjective (0x6A),
// SetDisplayObjective (0x6B), SetScore (0x6C), and SetScoreboardIdentity (0x70).
namespace bedrock_packets;

import binary;
import protocol.codec;
import protocol.bedrock_packets.constants;
import protocol.bedrock_packets.raknet;

// SetScore (0x6C) Cereal oneOf discriminator & ScorePacketEntryAction values (v1.26.66)
const SCORE_ACTION_REMOVE:             u8 = 0;
const SCORE_ACTION_CHANGE_PLAYER:      u8 = 1;
const SCORE_ACTION_CHANGE_ENTITY:      u8 = 2;
const SCORE_ACTION_CHANGE_FAKE_PLAYER: u8 = 3;

// SetDisplayObjective (0x6B) sort order values
const SCORE_SORT_ASCENDING:  i32 = 0;
const SCORE_SORT_DESCENDING: i32 = 1;

// SetScoreboardIdentity (0x70) packet types
const SCOREBOARD_IDENTITY_UPDATE: u8 = 0;
const SCOREBOARD_IDENTITY_REMOVE: u8 = 1;

struct ScoreEntry {
    action:           u8       = SCORE_ACTION_CHANGE_FAKE_PLAYER,
    scoreboard_id:    i64      = 0,
    objective_name:   u8[..64] = "",
    score:            i32      = 0,
    entity_unique_id: i64      = 0,
    fake_player_name: u8[..64] = "",
}

struct ScoreboardIdentityEntry {
    scoreboard_id:        i64  = 0,
    has_player_unique_id: bool = false,
    player_unique_id:     i64  = 0,
}

var g_bsb_body: u8[>..] = [];

// Encode RemoveObjective (0x6A / 106, v1.26.66 RemoveObjectivePacketPayload):
//   #0 Objective Name (string)
fn encode_remove_objective(out: u8[>..]&, objective_name: const u8[:]) {
    g_bsb_body.clear();
    codec::write_string(g_bsb_body, objective_name);
    wrap_game_batch(out, PK_REMOVE_OBJECTIVE, g_bsb_body);
}

// Encode SetDisplayObjective (0x6B / 107, v1.26.66 SetDisplayObjectivePacketPayload):
//   #0 DisplaySlotName (string), #1 ObjectiveName (string), #2 ObjectiveDisplayName (string),
//   #3 CriteriaName (string), #4 SortOrder (ZigZag32)
fn encode_set_display_objective(
    out:            u8[>..]&,
    display_slot:   const u8[:],
    objective_name: const u8[:],
    display_name:   const u8[:],
    criteria_name:  const u8[:],
    sort_order:     i32,
) {
    g_bsb_body.clear();
    codec::write_string(g_bsb_body, display_slot);
    codec::write_string(g_bsb_body, objective_name);
    codec::write_string(g_bsb_body, display_name);
    codec::write_string(g_bsb_body, criteria_name);
    codec::write_zigzag32(g_bsb_body, sort_order);
    wrap_game_batch(out, PK_SET_DISPLAY_OBJECTIVE, g_bsb_body);
}

// Write one RemoveScore variant (oneOf index 0):
//   variant(VarUInt32=0), Action(u8=0), ScoreboardId(ZigZag64), Optional[ObjectiveName]
fn write_score_entry_remove(body: u8[>..]&, scoreboard_id: i64, objective_name: const u8[:]) {
    codec::write_u32(body, 0);
    body.push(SCORE_ACTION_REMOVE);
    codec::write_zigzag64(body, scoreboard_id);
    if objective_name.len > 0 {
        body.push(1);
        codec::write_string(body, objective_name);
    } else {
        body.push(0);
    }
}

// Write one ChangePlayerScore variant (oneOf index 1):
//   variant(VarUInt32=1), Action(u8=1), ScoreboardId(ZigZag64), ObjectiveName(string),
//   ScoreValue(i32le), PlayerUniqueId(ZigZag64)
fn write_score_entry_player(
    body:             u8[>..]&,
    scoreboard_id:    i64,
    objective_name:   const u8[:],
    score:            i32,
    player_unique_id: i64,
) {
    codec::write_u32(body, 1);
    body.push(SCORE_ACTION_CHANGE_PLAYER);
    codec::write_zigzag64(body, scoreboard_id);
    codec::write_string(body, objective_name);
    binary::write_i32le(body, score);
    codec::write_zigzag64(body, player_unique_id);
}

// Write one ChangeEntityScore variant (oneOf index 2):
//   variant(VarUInt32=2), Action(u8=2), ScoreboardId(ZigZag64), ObjectiveName(string),
//   ScoreValue(i32le), ActorUniqueId(ZigZag64)
fn write_score_entry_entity(
    body:            u8[>..]&,
    scoreboard_id:   i64,
    objective_name:  const u8[:],
    score:           i32,
    actor_unique_id: i64,
) {
    codec::write_u32(body, 2);
    body.push(SCORE_ACTION_CHANGE_ENTITY);
    codec::write_zigzag64(body, scoreboard_id);
    codec::write_string(body, objective_name);
    binary::write_i32le(body, score);
    codec::write_zigzag64(body, actor_unique_id);
}

// Write one ChangeFakePlayerScore variant (oneOf index 3):
//   variant(VarUInt32=3), Action(u8=3), ScoreboardId(ZigZag64), ObjectiveName(string),
//   ScoreValue(i32le), FakePlayerName(string)
fn write_score_entry_fake_player(
    body:             u8[>..]&,
    scoreboard_id:    i64,
    objective_name:   const u8[:],
    score:            i32,
    fake_player_name: const u8[:],
) {
    codec::write_u32(body, 3);
    body.push(SCORE_ACTION_CHANGE_FAKE_PLAYER);
    codec::write_zigzag64(body, scoreboard_id);
    codec::write_string(body, objective_name);
    binary::write_i32le(body, score);
    codec::write_string(body, fake_player_name);
}

// Encode SetScore (0x6C / 108) with a single RemoveScore entry.
fn encode_set_score_remove(out: u8[>..]&, scoreboard_id: i64, objective_name: const u8[:]) {
    g_bsb_body.clear();
    codec::write_u32(g_bsb_body, 1);
    write_score_entry_remove(g_bsb_body, scoreboard_id, objective_name);
    wrap_game_batch(out, PK_SET_SCORE, g_bsb_body);
}

// Encode SetScore (0x6C / 108) with a single ChangePlayerScore entry.
fn encode_set_score_player(
    out:              u8[>..]&,
    scoreboard_id:    i64,
    objective_name:   const u8[:],
    score:            i32,
    player_unique_id: i64,
) {
    g_bsb_body.clear();
    codec::write_u32(g_bsb_body, 1);
    write_score_entry_player(g_bsb_body, scoreboard_id, objective_name, score, player_unique_id);
    wrap_game_batch(out, PK_SET_SCORE, g_bsb_body);
}

// Encode SetScore (0x6C / 108) with a single ChangeEntityScore entry.
fn encode_set_score_entity(
    out:             u8[>..]&,
    scoreboard_id:   i64,
    objective_name:  const u8[:],
    score:           i32,
    actor_unique_id: i64,
) {
    g_bsb_body.clear();
    codec::write_u32(g_bsb_body, 1);
    write_score_entry_entity(g_bsb_body, scoreboard_id, objective_name, score, actor_unique_id);
    wrap_game_batch(out, PK_SET_SCORE, g_bsb_body);
}

// Encode SetScore (0x6C / 108) with a single ChangeFakePlayerScore entry.
fn encode_set_score_fake_player(
    out:              u8[>..]&,
    scoreboard_id:    i64,
    objective_name:   const u8[:],
    score:            i32,
    fake_player_name: const u8[:],
) {
    g_bsb_body.clear();
    codec::write_u32(g_bsb_body, 1);
    write_score_entry_fake_player(g_bsb_body, scoreboard_id, objective_name, score, fake_player_name);
    wrap_game_batch(out, PK_SET_SCORE, g_bsb_body);
}

// Encode SetScore (0x6C / 108) with a batch of heterogeneous ScoreEntry items.
fn encode_set_score_entries(out: u8[>..]&, entries: const ScoreEntry[:]) {
    var valid_count: u32 = 0;
    for i in entries.len {
        let act = entries[i].action;
        if act == SCORE_ACTION_REMOVE || act == SCORE_ACTION_CHANGE_PLAYER || act == SCORE_ACTION_CHANGE_ENTITY || act == SCORE_ACTION_CHANGE_FAKE_PLAYER {
            valid_count++;
        }
    }
    if valid_count == 0 && entries.len > 0 { return; }
    g_bsb_body.clear();
    codec::write_u32(g_bsb_body, valid_count);
    for i in entries.len {
        let e = entries[i];
        if e.action == SCORE_ACTION_REMOVE {
            write_score_entry_remove(g_bsb_body, e.scoreboard_id, e.objective_name);
        } else if e.action == SCORE_ACTION_CHANGE_PLAYER {
            write_score_entry_player(g_bsb_body, e.scoreboard_id, e.objective_name, e.score, e.entity_unique_id);
        } else if e.action == SCORE_ACTION_CHANGE_ENTITY {
            write_score_entry_entity(g_bsb_body, e.scoreboard_id, e.objective_name, e.score, e.entity_unique_id);
        } else if e.action == SCORE_ACTION_CHANGE_FAKE_PLAYER {
            write_score_entry_fake_player(g_bsb_body, e.scoreboard_id, e.objective_name, e.score, e.fake_player_name);
        }
    }
    wrap_game_batch(out, PK_SET_SCORE, g_bsb_body);
}

// Encode SetScoreboardIdentity (0x70 / 112, v1.26.66 SetScoreboardIdentityPacketPayload):
//   #0 PacketType (u8: 0=Update, 1=Remove)
//   #1 Entries (VarUInt32 len + {ScoreboardId ZigZag64, Optional[PlayerUniqueId ZigZag64]})
fn encode_set_scoreboard_identity(
    out:         u8[>..]&,
    packet_type: u8,
    entries:     const ScoreboardIdentityEntry[:],
) {
    if packet_type != SCOREBOARD_IDENTITY_UPDATE && packet_type != SCOREBOARD_IDENTITY_REMOVE {
        return;
    }
    let ptype: u8 = packet_type;
    g_bsb_body.clear();
    g_bsb_body.push(ptype);
    codec::write_u32(g_bsb_body, entries.len as u32);
    for i in entries.len {
        let e = entries[i];
        codec::write_zigzag64(g_bsb_body, e.scoreboard_id);
        if ptype == SCOREBOARD_IDENTITY_UPDATE && e.has_player_unique_id {
            g_bsb_body.push(1);
            codec::write_zigzag64(g_bsb_body, e.player_unique_id);
        } else {
            g_bsb_body.push(0);
        }
    }
    wrap_game_batch(out, PK_SET_SCOREBOARD_IDENTITY, g_bsb_body);
}
