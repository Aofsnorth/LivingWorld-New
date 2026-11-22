// Structured timestamped console logger.
namespace logging;

import std;
import os;

var debug_enabled: bool = false;

fn info(tag: const u8[:], msg: const u8[:]) {
    let ts = time_ns() / 1000000;
    print("[", ts, "] [INFO] [", tag, "] ", msg);
}

fn warn(tag: const u8[:], msg: const u8[:]) {
    let ts = time_ns() / 1000000;
    print("[", ts, "] [WARN] [", tag, "] ", msg);
}

fn err(tag: const u8[:], msg: const u8[:]) {
    let ts = time_ns() / 1000000;
    print("[", ts, "] [ERROR] [", tag, "] ", msg);
}

fn debug(tag: const u8[:], msg: const u8[:]) {
    if !debug_enabled { return; }
    let ts = time_ns() / 1000000;
    print("[", ts, "] [DEBUG] [", tag, "] ", msg);
}
