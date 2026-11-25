// Java Edition progressive nearest-first chunk streaming, batch pacing, and unload.
namespace java_proto;

import std;
import os;
import world.world;
import protocol.java_packets;
import protocol.java.types;
import protocol.java.transport;

fn pack_chunk_key(cx: i32, cz: i32) -> i64 {
    return ((cx as i64) << 32) | ((cz as i64) & 0xFFFFFFFF);
}

fn has_loaded_chunk(c: JavaConn&, key: i64) -> bool {
    for k in c.loaded_chunks {
        if k == key { return true; }
    }
    return false;
}

fn remove_loaded_chunk(c: JavaConn&, key: i64) {
    for i in c.loaded_chunks.len {
        if c.loaded_chunks[i] == key {
            let last = c.loaded_chunks.len - 1;
            c.loaded_chunks[i] = c.loaded_chunks[last];
            c.loaded_chunks.pop();
            return;
        }
    }
}

fn effective_view_dist(s: Server&, c: JavaConn&) -> i32 {
    var r = s.view_dist;
    if c.client_view_dist > 0 && c.client_view_dist < r {
        r = c.client_view_dist;
    }
    if r < 1 { r = 1; }
    if r > 12 { r = 12; }
    return r;
}

// Re-queue chunks in radius sorted nearest-first and unload chunks outside radius.
fn update_chunk_window(s: Server&, c: JavaConn&, center_cx: i32, center_cz: i32) {
    let r = effective_view_dist(s, c);
    var hdr: u8[>..] = [];
    java_packets::encode_set_chunk_cache_center(hdr, center_cx, center_cz);
    // Unload out-of-range chunks via ForgetLevelChunk
    var i: i64 = 0;
    while i < c.loaded_chunks.len {
        let key = c.loaded_chunks[i];
        let kcx = (key >> 32) as i32;
        let kcz = (key & 0xFFFFFFFF) as i32;
        let dx = if kcx > center_cx { kcx - center_cx } else { center_cx - kcx };
        let dz = if kcz > center_cz { kcz - center_cz } else { center_cz - kcz };
        if dx > r + 1 || dz > r + 1 {
            java_packets::encode_forget_chunk(hdr, kcx, kcz);
            let last = c.loaded_chunks.len - 1;
            c.loaded_chunks[i] = c.loaded_chunks[last];
            c.loaded_chunks.pop();
            continue;
        }
        i++;
    }
    send_conn(c, hdr);

    // Queue missing chunks in rings (Chebyshev distance 0..r) for nearest-first streaming
    c.chunk_queue.clear();
    var ring: i32 = 0;
    while ring <= r {
        var dz = -ring;
        while dz <= ring {
            var dx = -ring;
            while dx <= ring {
                let adx = if dx < 0 { -dx } else { dx };
                let adz = if dz < 0 { -dz } else { dz };
                if adx == ring || adz == ring {
                    let cx = center_cx + dx;
                    let cz = center_cz + dz;
                    let key = pack_chunk_key(cx, cz);
                    if !has_loaded_chunk(c, key) && c.chunk_queue.len < 1024 {
                        c.chunk_queue.push(key);
                    }
                }
                dx++;
            }
            dz++;
        }
        ring++;
    }
}

fn pump_chunk_queue(c: JavaConn&, w: world::World&, max_per_batch: i32) {
    if c.chunk_queue.len == 0 || c.fd < 0 { return; }
    let t_start = clock_ns();
    let budget_ns: i64 = 15000000; // 15ms max per tick so Bedrock UDP pings never starve
    var count: i32     = 0;
    var batch: u8[>..] = [];
    java_packets::encode_chunk_batch_start(batch);
    var idx: i64 = 0;
    while idx < c.chunk_queue.len && count < max_per_batch {
        if count > 0 && (clock_ns() - t_start) >= budget_ns { break; }
        let key = c.chunk_queue[idx];
        let cx = (key >> 32) as i32;
        let cz = (key & 0xFFFFFFFF) as i32;
        let cidx = world::ensure_chunk(w, cx, cz);
        java_packets::encode_chunk_data_with_light(batch, w.chunks[cidx]);
        if c.loaded_chunks.len < 1024 { c.loaded_chunks.push(key); }
        count++;
        idx++;
    }
    if count > 0 {
        java_packets::encode_chunk_batch_finished(batch, count);
        send_conn(c, batch);
        if idx >= c.chunk_queue.len {
            c.chunk_queue.clear();
        } else {
            var rem: i64[..1024] = [];
            var j = idx;
            while j < c.chunk_queue.len {
                rem.push(c.chunk_queue[j]);
                j++;
            }
            c.chunk_queue = rem;
        }
    }
}

fn broadcast_chunk_update(s: Server&, w: world::World&, cx: i32, cz: i32) {
    let key = pack_chunk_key(cx, cz);
    let cidx = world::find_chunk(w, cx, cz);
    if cidx < 0 { return; }
    var pkt: u8[>..] = [];
    java_packets::encode_chunk_data_with_light(pkt, w.chunks[cidx]);
    for &c in s.conns {
        if c.fd >= 0 && has_loaded_chunk(c, key) {
            match c.state {
                Play => { send_conn(c, pkt); },
                _ => {},
            }
        }
    }
}
