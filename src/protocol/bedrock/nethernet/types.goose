// NetherNet shared state, peer pool, HTTP signaling connection buffer, and dynamic version helper.
namespace bedrock_proto;

import std;
import os;
import core.version;

const NN_MAX_HTTP_CONNS:       i64 = 16;
const NN_HTTP_RX_CAP:          i64 = 16384;
const NN_HTTP_IDLE_TIMEOUT_NS: i64 = 10000000000;
const NN_MAX_PEERS:            i64 = 16;

struct NetherNetHttpConn {
    fd:             i64         = -1,
    rx_buf:         u8[..16384] = [],
    tx_buf:         u8[..8192]  = [],
    tx_off:         i64         = 0,
    closing:        bool        = false,
    last_active_ns: i64         = 0,
}

struct NetherNetPeer {
    active:              bool        = false,
    host:                u8[..64]    = "",
    port:                i32         = 0,
    nominated:           bool        = false,
    last_active_ns:      i64         = 0,
    seen_hosts:          u8[..64][4] = ["", "", "", ""],
    seen_ports:          i32[4]      = [0, 0, 0, 0],
    seen_count:          i64         = 0,
    network_id:          u8[..64]    = "",
    remote_ufrag:        u8[..32]    = "",
    remote_pwd:          u8[..64]    = "",
    local_ufrag:         u8[..16]    = "",
    local_pwd:           u8[..32]    = "",
    ice_srv_check_acked: bool        = false,
    ice_srv_tx_id:       u8[12]      = [0; 12],
    dtls_state:          u8          = 0,
    sctp_ready:          bool        = false,
    peer_idx:            i64         = -1,
    dtls_reset_pending:  bool        = false,
    stun_logged:         bool        = false,
}

struct NetherNetState {
    tcp_fd:        i64                   = -1,
    initialized:   bool                  = false,
    op_priv:       u8[..64]              = [],
    op_pub:        u8[..128]             = [],
    cert_der:      u8[..1024]            = [],
    dtls_fp_hex:   u8[..128]             = "",
    ice_ufrag:     u8[..16]              = "",
    ice_pwd:       u8[..32]              = "",
    advertise_ip:  u8[..64]              = "",
    nonce:         u8[..24]              = "",
    nonce_created: i64                   = 0,
    conns:         NetherNetHttpConn[16] = [NetherNetHttpConn {}; 16],
    peers:         NetherNetPeer[16]     = [NetherNetPeer {}; 16],
}

var g_nn = NetherNetState {};

// Derives the 3-part Bedrock wire version string (e.g. "1.26.66") dynamically
// from version::current().bedrock_builds without hardcoding any version literal.
fn bedrock_version_string(out: u8[>..]&) {
    let cur = version::current();
    let raw: const u8[:] = cur.bedrock_builds;
    var end: i64 = raw.len;
    for i in raw.len {
        if raw[i] == ',' {
            end = i;
            break;
        }
    }
    let build = raw[..end];
    if !(build.len >= 2 && build[0] == '1' && build[1] == '.') {
        out.append("1.");
    }
    out.append(build);
}

fn nn_copy_u8_16(dst: u8[..16]&, src: const u8[:]) {
    dst.clear();
    let n = if src.len < 16 { src.len } else { 16 };
    for i in n { dst.push(src[i]); }
}

fn nn_copy_u8_32(dst: u8[..32]&, src: const u8[:]) {
    dst.clear();
    let n = if src.len < 32 { src.len } else { 32 };
    for i in n { dst.push(src[i]); }
}

fn nn_prefix_64(s: const u8[:]) -> const u8[:] {
    if s.len <= 64 { return s; }
    return s[..64];
}

fn nn_copy_u8_64(dst: u8[..64]&, src: const u8[:]) {
    dst.clear();
    let n = if src.len < 64 { src.len } else { 64 };
    for i in n { dst.push(src[i]); }
}

fn nn_reset_peers() {
    for i in NN_MAX_PEERS {
        g_nn.peers[i] = NetherNetPeer {};
    }
}

fn nn_record_seen_addr(slot: i64, host: const u8[:], port: i32) {
    if slot < 0 || slot >= NN_MAX_PEERS || port <= 0 || port > 65535 { return; }
    let hkey = nn_prefix_64(host);
    for k in g_nn.peers[slot].seen_count {
        if g_nn.peers[slot].seen_ports[k] == port && g_nn.peers[slot].seen_hosts[k] == hkey {
            return;
        }
    }
    let idx = if g_nn.peers[slot].seen_count < 4 {
        let cur = g_nn.peers[slot].seen_count;
        g_nn.peers[slot].seen_count++;
        cur
    } else {
        3
    };
    nn_copy_u8_64(g_nn.peers[slot].seen_hosts[idx], host);
    g_nn.peers[slot].seen_ports[idx] = port;
}

fn nn_find_peer_by_seen_addr(host: const u8[:], port: i32) -> i64 {
    if port <= 0 || port > 65535 { return -1; }
    let hkey = nn_prefix_64(host);
    for i in NN_MAX_PEERS {
        if !g_nn.peers[i].active { continue; }
        if g_nn.peers[i].port == port && g_nn.peers[i].host == hkey {
            return i;
        }
        for k in g_nn.peers[i].seen_count {
            if g_nn.peers[i].seen_ports[k] == port && g_nn.peers[i].seen_hosts[k] == hkey {
                return i;
            }
        }
    }
    return -1;
}

fn nn_find_or_alloc_peer(net_id: const u8[:]) -> i64 {
    if net_id.len == 0 { return -1; }
    let nid = nn_prefix_64(net_id);
    for i in NN_MAX_PEERS {
        if g_nn.peers[i].active && g_nn.peers[i].network_id == nid {
            return i;
        }
    }
    let now_ns = time_ns();
    for i in NN_MAX_PEERS {
        if !g_nn.peers[i].active {
            g_nn.peers[i] = NetherNetPeer { active: true, last_active_ns: now_ns };
            nn_copy_u8_64(g_nn.peers[i].network_id, nid);
            return i;
        }
    }
    // Evict oldest unlinked (pre-SCTP) slot so repeated failed joins cannot permanently exhaust NN_MAX_PEERS.
    var evict:     i64 = -1;
    var oldest_ns: i64 = 0;
    for i in NN_MAX_PEERS {
        if g_nn.peers[i].peer_idx < 0 {
            if evict < 0 || g_nn.peers[i].last_active_ns < oldest_ns {
                evict = i;
                oldest_ns = g_nn.peers[i].last_active_ns;
            }
        }
    }
    if evict >= 0 {
        g_nn.peers[evict] = NetherNetPeer { active: true, last_active_ns: now_ns, dtls_reset_pending: true };
        nn_copy_u8_64(g_nn.peers[evict].network_id, nid);
        return evict;
    }
    return -1;
}

fn nn_find_peer_by_ufrag(remote_ufrag: const u8[:]) -> i64 {
    if remote_ufrag.len == 0 { return -1; }
    let ukey: const u8[:] = if remote_ufrag.len <= 32 { remote_ufrag } else { remote_ufrag[..32] };
    for i in NN_MAX_PEERS {
        if g_nn.peers[i].active && g_nn.peers[i].remote_ufrag == ukey {
            return i;
        }
    }
    return -1;
}

fn nn_find_peer_by_addr(host: const u8[:], port: i32) -> i64 {
    if port <= 0 || port > 65535 { return -1; }
    let hkey = nn_prefix_64(host);
    for i in NN_MAX_PEERS {
        if g_nn.peers[i].active && g_nn.peers[i].port == port && g_nn.peers[i].host == hkey {
            return i;
        }
    }
    return -1;
}

fn nn_find_or_alloc_peer_by_addr(host: const u8[:], port: i32) -> i64 {
    if port <= 0 || port > 65535 { return -1; }
    let hkey = nn_prefix_64(host);
    let existing = nn_find_peer_by_addr(hkey, port);
    if existing >= 0 { return existing; }
    let now_ns = time_ns();
    for i in NN_MAX_PEERS {
        if g_nn.peers[i].active && g_nn.peers[i].port == 0 {
            nn_copy_u8_64(g_nn.peers[i].host, hkey);
            g_nn.peers[i].port = port;
            g_nn.peers[i].last_active_ns = now_ns;
            return i;
        }
    }
    for i in NN_MAX_PEERS {
        if !g_nn.peers[i].active {
            g_nn.peers[i] = NetherNetPeer { active: true, port: port, last_active_ns: now_ns };
            nn_copy_u8_64(g_nn.peers[i].host, hkey);
            return i;
        }
    }
    return -1;
}

// Returns true when any NetherNet HTTP signaling connection is open or a NetherNet peer
// was active within the last 30s (so STUN/DTLS/SCTP handshakes poll at 2ms instead of 200ms).
fn has_active_nethernet_activity() -> bool {
    for i in NN_MAX_HTTP_CONNS {
        if g_nn.conns[i].fd >= 0 { return true; }
    }
    let now_ns = time_ns();
    for i in NN_MAX_PEERS {
        if g_nn.peers[i].active && (g_nn.peers[i].last_active_ns == 0 || (now_ns - g_nn.peers[i].last_active_ns) < 30000000000) {
            return true;
        }
    }
    return false;
}
