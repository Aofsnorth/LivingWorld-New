// Shared cross-edition viewer-presence predicates used across crossplay submodules.
namespace crossplay;

import protocol.java;
import protocol.bedrock;

fn has_active_java(jsrv: java_proto::Server&) -> bool {
    for i in jsrv.conns.len {
        if jsrv.conns[i].fd >= 0 && jsrv.conns[i].state == java_proto::ConnState.Play { return true; }
    }
    return false;
}

fn has_active_bedrock(bsrv: bedrock_proto::Server&) -> bool {
    for i in bsrv.peers.len {
        if bsrv.peers[i].active && !bsrv.peers[i].pending_disconnect && bsrv.peers[i].spawned { return true; }
    }
    return false;
}

fn has_bedrock_spawned(bsrv: bedrock_proto::Server&) -> bool {
    if bsrv.udp_fd < 0 { return false; }
    for i in bsrv.peers.len {
        if bsrv.peers[i].active && !bsrv.peers[i].pending_disconnect && bsrv.peers[i].spawned && bsrv.peers[i].port > 0 { return true; }
    }
    return false;
}
