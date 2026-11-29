// NetherNet shared state, peer pool, HTTP signaling connection buffer, and dynamic version helper.
namespace bedrock_proto;

import std;
import core.version;

const NN_MAX_HTTP_CONNS: i64 = 16;
const NN_HTTP_RX_CAP:    i64 = 16384;
const NN_MAX_PEERS:      i64 = 16;

struct NetherNetHttpConn {
    fd:         i64         = -1,
    rx_buf:     u8[..16384] = [],
    tx_buf:     u8[..8192]  = [],
    tx_off:     i64         = 0,
    closing:    bool        = false,
    idle_ticks: i32         = 0,
}

struct NetherNetPeer {
    active:             bool     = false,
    host:               u8[..64] = "",
    port:               i32      = 0,
    network_id:         u8[..64] = "",
    remote_ufrag:       u8[..32] = "",
    remote_pwd:         u8[..64] = "",
    local_ufrag:        u8[..16] = "",
    local_pwd:          u8[..32] = "",
    dtls_state:         u8       = 0,
    sctp_ready:         bool     = false,
    peer_idx:           i64      = -1,
    dtls_reset_pending: bool     = false,
    stun_logged:        bool     = false,
}

struct NetherNetState {
    tcp_fd:        i64                   = -1,
    initialized:   bool                  = false,
    op_priv:       u8[..64]              = [],
    op_pub:        u8[..128]             = [],
    cert_der:      u8[..1024]            = [],
    dtls_fp_hex:   u8[..128]             = "",
    ice_ufrag:     u8[..16]              = "lwgo",
    ice_pwd:       u8[..32]              = "livingworldnethernetpwd26",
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

fn nn_find_or_alloc_peer(net_id: const u8[:]) -> i64 {
    for i in NN_MAX_PEERS {
        if g_nn.peers[i].active && g_nn.peers[i].network_id == net_id {
            return i;
        }
    }
    for i in NN_MAX_PEERS {
        if !g_nn.peers[i].active {
            g_nn.peers[i] = NetherNetPeer { active: true };
            nn_copy_u8_64(g_nn.peers[i].network_id, net_id);
            return i;
        }
    }
    return -1;
}

fn nn_find_peer_by_ufrag(remote_ufrag: const u8[:]) -> i64 {
    if remote_ufrag.len == 0 { return -1; }
    for i in NN_MAX_PEERS {
        if g_nn.peers[i].active && g_nn.peers[i].remote_ufrag == remote_ufrag {
            return i;
        }
    }
    return -1;
}

fn nn_find_peer_by_addr(host: const u8[:], port: i32) -> i64 {
    for i in NN_MAX_PEERS {
        if g_nn.peers[i].active && g_nn.peers[i].port == port && g_nn.peers[i].host == host {
            return i;
        }
    }
    return -1;
}

fn nn_find_or_alloc_peer_by_addr(host: const u8[:], port: i32) -> i64 {
    let existing = nn_find_peer_by_addr(host, port);
    if existing >= 0 { return existing; }
    for i in NN_MAX_PEERS {
        if g_nn.peers[i].active && g_nn.peers[i].port == 0 {
            nn_copy_u8_64(g_nn.peers[i].host, host);
            g_nn.peers[i].port = port;
            return i;
        }
    }
    for i in NN_MAX_PEERS {
        if !g_nn.peers[i].active {
            g_nn.peers[i] = NetherNetPeer { active: true, port: port };
            nn_copy_u8_64(g_nn.peers[i].host, host);
            return i;
        }
    }
    return -1;
}
