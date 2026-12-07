#!/usr/bin/env python3
"""Integration & protocol test suite for the Node.js v26 Bedrock Script API Host.

Runs the real `node tools/hosts/js_script_host/js_host.mjs` subprocess over both
stdio binary-framed IPC and `--tcp` sockets, verifying:
  1. Exact ABI v1 `lw_ext_bridge.h` 4-byte LE framing (`1..16384` B, no trailing `\\n`).
  2. Real synthetic Bedrock 2.0.0 ESM addon execution (`@minecraft/server` &
     `@minecraft/server-ui`, playerSpawn, chatSend cancellation, system.runInterval,
     ActionFormData/MessageFormData/ModalFormData, camera.fade, dynamic properties,
     entityHitEntity, playerBreakBlock, scriptEvent namespace filtering, runJob).
  3. Clean rejection of malformed/oversized frames (`len==0`, `len>16384`, trailing
     `\\n`, malformed JSON, bad ABI, unknown message type, path traversal).
  4. Real TCP mode round-trip with client isolation after oversized frame.
  5. Read-only loading & ticking of the real ~1.3 MB `oldalpha_bedrock_addon` ESM
     entry when present on disk at `D:/Lost-In-Craft-Experimental/extensions/`.
"""

from __future__ import annotations

import json
import re
import socket
import struct
import subprocess
import tempfile
import unittest
from pathlib import Path
from typing import Any, BinaryIO

HOST_DIR = Path(__file__).resolve().parent
HOST_SCRIPT = HOST_DIR / "js_host.mjs"
ABI_VERSION = 1
PROVIDER_ID = "lw.js_script_host"
MAX_FRAME_BYTES = 16384

OLDALPHA_CANDIDATES = (
    Path("D:/Lost-In-Craft-Experimental/extensions/oldalpha_bedrock_addon/manifest.json"),
    Path("D:/Lost-In-Craft-Experimental/extensions/oldalpha_bedrock_addon/behavior_pack/manifest.json"),
)


def encode_envelope(msg_type: str, body: dict[str, Any], seq: int, abi: int = ABI_VERSION) -> bytes:
    payload = json.dumps(
        {"abi": abi, "type": msg_type, "seq": seq, "provider": "test.client", "body": body},
        ensure_ascii=False,
        separators=(",", ":"),
    ).encode("utf-8")
    assert not payload.endswith(b"\n")
    return struct.pack("<I", len(payload)) + payload


def read_exact(stream: BinaryIO, n: int) -> bytes:
    buf = bytearray()
    while len(buf) < n:
        chunk = stream.read(n - len(buf))
        if not chunk:
            break
        buf.extend(chunk)
    return bytes(buf)


def read_frame_stream(stream: BinaryIO) -> tuple[int, dict[str, Any]]:
    hdr = read_exact(stream, 4)
    if len(hdr) != 4:
        raise EOFError(f"Expected 4-byte frame header, got {len(hdr)} bytes")
    (length,) = struct.unpack("<I", hdr)
    if length < 1 or length > MAX_FRAME_BYTES:
        raise ValueError(f"Host emitted invalid frame length: {length}")
    payload = read_exact(stream, length)
    if len(payload) != length:
        raise EOFError(f"Expected {length}-byte payload, got {len(payload)} bytes")
    if payload.endswith(b"\n"):
        raise ValueError("Host emitted forbidden trailing newline inside frame")
    env = json.loads(payload.decode("utf-8"))
    return length, env


def recv_exact_sock(sock: socket.socket, n: int) -> bytes:
    buf = bytearray()
    while len(buf) < n:
        chunk = sock.recv(n - len(buf))
        if not chunk:
            break
        buf.extend(chunk)
    return bytes(buf)


def read_frame_sock(sock: socket.socket) -> tuple[int, dict[str, Any]]:
    hdr = recv_exact_sock(sock, 4)
    if len(hdr) != 4:
        raise EOFError(f"Expected 4-byte TCP frame header, got {len(hdr)} bytes")
    (length,) = struct.unpack("<I", hdr)
    assert 1 <= length <= MAX_FRAME_BYTES, f"invalid TCP frame length {length}"
    payload = recv_exact_sock(sock, length)
    assert len(payload) == length
    assert not payload.endswith(b"\n")
    return length, json.loads(payload.decode("utf-8"))


class StdioHostClient:
    """Context manager wrapping a real Node.js `js_host.mjs` stdio process."""

    def __init__(self) -> None:
        self.proc: subprocess.Popen[bytes] | None = None
        self.seq = 0

    def __enter__(self) -> "StdioHostClient":
        self.proc = subprocess.Popen(
            ["node", str(HOST_SCRIPT)],
            stdin=subprocess.PIPE,
            stdout=subprocess.PIPE,
            stderr=subprocess.PIPE,
        )
        return self

    def send_raw(self, data: bytes) -> None:
        assert self.proc and self.proc.stdin
        self.proc.stdin.write(data)
        self.proc.stdin.flush()

    def recv(self) -> tuple[int, dict[str, Any]]:
        assert self.proc and self.proc.stdout
        return read_frame_stream(self.proc.stdout)

    def rpc(self, msg_type: str, body: dict[str, Any] | None = None) -> dict[str, Any]:
        self.seq += 1
        frame = encode_envelope(msg_type, body or {}, self.seq)
        self.send_raw(frame)
        length, env = self.recv()
        assert 1 <= length <= MAX_FRAME_BYTES
        assert env["abi"] == ABI_VERSION
        assert env["provider"] == PROVIDER_ID
        assert env["seq"] == self.seq
        return env

    def close(self, timeout: float = 10.0) -> tuple[int, bytes]:
        assert self.proc
        if self.proc.stdin and not self.proc.stdin.closed:
            try:
                self.proc.stdin.close()
            except OSError:
                pass
        rc = self.proc.wait(timeout=timeout)
        stderr = self.proc.stderr.read() if self.proc.stderr else b""
        if self.proc.stdout and not self.proc.stdout.closed:
            self.proc.stdout.close()
        if self.proc.stderr and not self.proc.stderr.closed:
            self.proc.stderr.close()
        return rc, stderr

    def __exit__(self, exc_type: Any, exc: Any, tb: Any) -> None:
        if self.proc and self.proc.poll() is None:
            try:
                self.close(timeout=5.0)
            except subprocess.TimeoutExpired:
                self.proc.kill()
                self.proc.wait(timeout=5.0)


def create_synthetic_addon(root: Path) -> Path:
    """Create a real Bedrock 2.0.0 ESM behavior pack (no package.json)."""
    scripts_dir = root / "scripts"
    scripts_dir.mkdir(parents=True, exist_ok=True)

    manifest = {
        "format_version": 2,
        "header": {
            "name": "Synthetic Script API 2.0 Test Pack",
            "description": "Verifies full @minecraft/server + @minecraft/server-ui shim surface",
            "uuid": "11111111-2222-4333-8444-555555555555",
            "version": [1, 2, 3],
            "min_engine_version": [1, 21, 50],
        },
        "modules": [
            {
                "type": "script",
                "language": "javascript",
                "uuid": "11111111-2222-4333-8444-666666666666",
                "version": [1, 2, 3],
                "entry": "scripts/main.js",
            }
        ],
        "dependencies": [
            {"module_name": "@minecraft/server", "version": "2.0.0"},
            {"module_name": "@minecraft/server-ui", "version": "2.0.0"},
        ],
    }
    manifest_path = root / "manifest.json"
    manifest_path.write_text(json.dumps(manifest, indent=2), encoding="utf-8")

    (scripts_dir / "helper.js").write_text(
        'export function formatGreeting(name) { return `Welcome, ${name}!`; }\n',
        encoding="utf-8",
    )

    main_js = """
import {
  world,
  system,
  Dimension,
  Player,
  Entity,
  ItemStack,
  BlockPermutation,
  BlockVolume,
  GameMode,
  EntityDamageCause,
  DisplaySlotId,
  EquipmentSlot,
  EasingType,
  HudElement,
  HudVisibility,
} from "@minecraft/server";
import { ActionFormData, MessageFormData, ModalFormData } from "@minecraft/server-ui";
import { formatGreeting } from "./helper.js";

// Ensure addon console.log never corrupts stdio binary framing.
console.log("synthetic-addon-loading");

const enumSnapshot = [
  GameMode.Survival,
  EntityDamageCause.entityAttack,
  DisplaySlotId.Sidebar,
  EquipmentSlot.Mainhand,
  EasingType.InOutSine,
  HudElement.Health,
  HudVisibility.Hide,
  typeof Dimension,
  typeof Player,
  typeof Entity,
].join("|");

system.beforeEvents.startup.subscribe((ev) => {
  ev.blockComponentRegistry.registerCustomComponent("demo:altar", { onPlayerInteract() {} });
  ev.itemComponentRegistry.registerCustomComponent("demo:relic", { onUse() {} });
});

world.afterEvents.worldLoad.subscribe(() => {
  world.setDynamicProperty("demo:boot_enums", enumSnapshot);
  world.setTimeOfDay(18000);
  world.sendMessage("World loaded");
});

system.run(() => {
  world.setDynamicProperty("demo:deferred_ran", true);
});

system.runTimeout(() => {
  world.setDynamicProperty("demo:timeout_tick", system.currentTick);
}, 2);

let intervalHits = 0;
const intervalId = system.runInterval(() => {
  intervalHits += 1;
  world.setDynamicProperty("demo:interval_hits", intervalHits);
  world.sendMessage(`tick-pulse:${intervalHits}@${system.currentTick}`);
  if (intervalHits >= 3) {
    system.clearRun(intervalId);
  }
}, 2);

system.runJob(function* () {
  yield;
  yield;
  world.setDynamicProperty("demo:job_done", 42);
}());

world.afterEvents.playerSpawn.subscribe((ev) => {
  const p = ev.player;
  p.sendMessage(formatGreeting(p.name));
  p.onScreenDisplay.setTitle("Alpha Realm", { subtitle: "Chapter I", fadeInDuration: 5, stayDuration: 40, fadeOutDuration: 10 });
  p.onScreenDisplay.updateSubtitle("Chapter I - Revised");
  p.onScreenDisplay.setActionBar("Sanity: 100%");
  p.camera.fade({
    fadeColor: { red: 0.1, green: 0.0, blue: 0.0 },
    fadeTime: { fadeInTime: 0.5, holdTime: 1.0, fadeOutTime: 0.5 },
  });
  p.playSound("ambient.cave", { volume: 0.8, pitch: 0.9 });
  p.addEffect("darkness", 60, { amplifier: 1 });
  p.setDynamicProperty("demo:visits", (p.getDynamicProperty("demo:visits") ?? 0) + 1);
  p.teleport({ x: 10, y: 70, z: -5 }, { dimension: world.getDimension("overworld") });
  p.runCommand("fog @s push oldalpha:fog alpha");

  const sword = new ItemStack("minecraft:diamond_sword", 1);
  sword.nameTag = "Old Blade";
  p.getComponent("minecraft:equippable").setEquipment(EquipmentSlot.Mainhand, sword);
});

world.beforeEvents.chatSend.subscribe((ev) => {
  if (ev.message === "!menu") {
    ev.cancel = true;
    const form = new ActionFormData()
      .title("Codex Menu")
      .body("Choose an archive")
      .button("Journal")
      .button("Bestiary", "textures/ui/book");
    form.show(ev.sender).then((res) => {
      if (!res.canceled) {
        ev.sender.sendMessage(`selected:${res.selection}`);
      }
    });
  }
});

world.afterEvents.chatSend.subscribe((ev) => {
  world.sendMessage(`echo:${ev.sender.name}:${ev.message}`);
});

world.afterEvents.playerBreakBlock.subscribe((ev) => {
  const perm = BlockPermutation.resolve("minecraft:cobblestone");
  const vol = new BlockVolume({ x: 0, y: 60, z: 0 }, { x: 1, y: 60, z: 1 });
  ev.player.dimension.spawnParticle("minecraft:basic_smoke_particle", ev.block.location);
  ev.player.sendMessage(`broke:${ev.brokenBlockPermutation.type.id}->${perm.type.id}:${vol.getCapacity()}`);
});

world.afterEvents.itemUse.subscribe((ev) => {
  if (ev.itemStack?.typeId === "demo:confirm") {
    new MessageFormData()
      .title("Confirm")
      .body("Enter rift?")
      .button1("Yes")
      .button2("No")
      .show(ev.source);
  } else if (ev.itemStack?.typeId === "demo:settings") {
    new ModalFormData()
      .title("Settings")
      .textField("Label", "Enter label", "Alpha")
      .toggle("Fog", true)
      .slider("Intensity", 0, 10, 1, 5)
      .dropdown("Mode", ["Classic", "Hard"], 1)
      .show(ev.source);
  }
});

world.afterEvents.entityHitEntity.subscribe((ev) => {
  const dim = ev.damagingEntity.dimension;
  dim.spawnEntity("minecraft:lightning_bolt", ev.hitEntity.location);
  dim.runCommand("playsound ambient.weather.thunder @a");
});

system.afterEvents.scriptEventReceive.subscribe((ev) => {
  world.sendMessage(`se:${ev.id}=${ev.message}`);
}, { namespaces: ["demo"] });
"""
    (scripts_dir / "main.js").write_text(main_js.strip() + "\n", encoding="utf-8")
    return manifest_path


class TestJsScriptHost(unittest.TestCase):
    def test_stdio_hello_ping_list_shutdown(self) -> None:
        with StdioHostClient() as client:
            hello = client.rpc("hello", {"client": "unittest"})
            self.assertEqual(hello["type"], "hello_ack")
            self.assertTrue(hello["body"]["ok"])
            self.assertEqual(hello["body"]["abi"], 1)
            self.assertEqual(hello["body"]["max_frame_bytes"], MAX_FRAME_BYTES)
            self.assertTrue(hello["body"]["node_version"].startswith("v26."))
            self.assertEqual(hello["body"]["modules"]["@minecraft/server"], "2.0.0")
            self.assertEqual(hello["body"]["modules"]["@minecraft/server-ui"], "2.0.0")

            pong = client.rpc("ping", {"nonce": "abc-123"})
            self.assertEqual(pong["type"], "pong")
            self.assertEqual(pong["body"]["nonce"], "abc-123")
            self.assertEqual(pong["body"]["current_tick"], 0)

            listed = client.rpc("list_addons", {})
            self.assertEqual(listed["type"], "list_addons_result")
            self.assertEqual(listed["body"]["count"], 0)

            bye = client.rpc("shutdown", {})
            self.assertEqual(bye["type"], "shutdown_ack")
            self.assertTrue(bye["body"]["ok"])

            rc, stderr = client.close()
            self.assertEqual(rc, 0, f"unexpected stderr: {stderr!r}")

    def test_synthetic_bedrock_addon_full_lifecycle(self) -> None:
        with tempfile.TemporaryDirectory(prefix="lw_js_addon_") as tmp:
            manifest_path = create_synthetic_addon(Path(tmp))
            with StdioHostClient() as client:
                loaded = client.rpc("load_addon", {"path": str(manifest_path)})
                self.assertEqual(loaded["type"], "load_addon_result")
                self.assertTrue(loaded["body"]["ok"], loaded["body"])
                self.assertEqual(loaded["body"]["errors"], [])
                addon = loaded["body"]["addon"]
                self.assertEqual(addon["name"], "Synthetic Script API 2.0 Test Pack")
                self.assertEqual(addon["version"], "1.2.3")
                self.assertEqual(addon["block_components_registered"], 1)
                self.assertEqual(addon["item_components_registered"], 1)

                # Confirm console.log was captured (not leaked to stdout)
                warnings = loaded["body"]["warnings"]
                self.assertTrue(any("synthetic-addon-loading" in w["message"] for w in warnings))

                load_types = [a["type"] for a in loaded["body"]["actions"]]
                self.assertIn("dynamic_property", load_types)
                self.assertIn("send_message", load_types)

                # list_addons reflects the loaded pack
                listed = client.rpc("list_addons")
                self.assertEqual(listed["body"]["count"], 1)

                # playerSpawn emits title, subtitle, actionbar, camera_fade, sound, teleport, dynamic_property, run_command
                spawn = client.rpc("dispatch_event", {
                    "event": "playerSpawn",
                    "payload": {
                        "player": {"id": "p1", "name": "Steve", "location": {"x": 1, "y": 64, "z": 2}},
                        "initialSpawn": True,
                    },
                })
                self.assertTrue(spawn["body"]["ok"])
                self.assertEqual(spawn["body"]["errors"], [])
                spawn_actions = spawn["body"]["actions"]
                spawn_types = {a["type"] for a in spawn_actions}
                for expected in (
                    "send_message",
                    "set_title",
                    "set_actionbar",
                    "camera_fade",
                    "play_sound",
                    "teleport",
                    "dynamic_property",
                    "run_command",
                ):
                    self.assertIn(expected, spawn_types, f"missing {expected} in {spawn_types}")
                fade = next(a for a in spawn_actions if a["type"] == "camera_fade")
                self.assertAlmostEqual(fade["fade_color"]["red"], 0.1)
                self.assertAlmostEqual(fade["fade_time"]["holdTime"], 1.0)

                # chatSend cancellation + ActionFormData.show -> modal_form_request + selection callback
                chat_cancel = client.rpc("dispatch_event", {
                    "event": "chatSend",
                    "payload": {"sender": {"id": "p1", "name": "Steve"}, "message": "!menu"},
                    "form_responses": [{"canceled": False, "selection": 1}],
                })
                self.assertTrue(chat_cancel["body"]["cancelled"])
                modal_reqs = [a for a in chat_cancel["body"]["actions"] if a["type"] == "modal_form_request"]
                self.assertEqual(len(modal_reqs), 1)
                self.assertEqual(modal_reqs[0]["form_type"], "action")
                self.assertEqual(modal_reqs[0]["title"], "Codex Menu")
                self.assertEqual(len(modal_reqs[0]["buttons"]), 2)
                msgs = [a["message"] for a in chat_cancel["body"]["actions"] if a["type"] == "send_message"]
                self.assertIn("selected:1", msgs)
                self.assertFalse(any(m.startswith("echo:") for m in msgs))

                # Non-cancelled chatSend triggers afterEvents.chatSend
                chat_ok = client.rpc("dispatch_event", {
                    "event": "chatSend",
                    "payload": {"sender": {"id": "p1", "name": "Steve"}, "message": "hello"},
                })
                self.assertFalse(chat_ok["body"]["cancelled"])
                self.assertIn(
                    "echo:Steve:hello",
                    [a["message"] for a in chat_ok["body"]["actions"] if a["type"] == "send_message"],
                )

                # itemUse -> MessageFormData & ModalFormData
                use_msg = client.rpc("dispatch_event", {
                    "event": "itemUse",
                    "payload": {"source": {"id": "p1"}, "itemStack": {"typeId": "demo:confirm", "amount": 1}},
                })
                self.assertEqual(use_msg["body"]["actions"][0]["form_type"], "message")
                use_modal = client.rpc("dispatch_event", {
                    "event": "itemUse",
                    "payload": {"source": {"id": "p1"}, "itemStack": {"typeId": "demo:settings", "amount": 1}},
                })
                self.assertEqual(use_modal["body"]["actions"][0]["form_type"], "modal")
                self.assertEqual(len(use_modal["body"]["actions"][0]["controls"]), 4)

                # playerBreakBlock
                brk = client.rpc("dispatch_event", {
                    "event": "playerBreakBlock",
                    "payload": {
                        "player": {"id": "p1"},
                        "block": {"location": {"x": 3, "y": 64, "z": 4}, "typeId": "minecraft:stone"},
                        "brokenBlockPermutation": "minecraft:diamond_ore",
                    },
                })
                self.assertTrue(any(
                    a["type"] == "send_message" and a["message"] == "broke:minecraft:diamond_ore->minecraft:cobblestone:4"
                    for a in brk["body"]["actions"]
                ))

                # entityHitEntity -> spawn_entity + run_command
                hit = client.rpc("dispatch_event", {
                    "event": "entityHitEntity",
                    "payload": {
                        "damagingEntity": {"typeId": "minecraft:player", "id": "p1"},
                        "hitEntity": {"typeId": "minecraft:zombie", "id": "z1", "location": {"x": 5, "y": 64, "z": 5}},
                    },
                })
                hit_types = {a["type"] for a in hit["body"]["actions"]}
                self.assertIn("spawn_entity", hit_types)
                self.assertIn("run_command", hit_types)

                # scriptEvent namespace filter (`demo` passes, `other` filtered out)
                se_match = client.rpc("dispatch_event", {
                    "event": "scriptEvent",
                    "payload": {"id": "demo:ping", "message": "ok"},
                })
                self.assertEqual(se_match["body"]["listeners_invoked"], 1)
                self.assertIn("se:demo:ping=ok", [a["message"] for a in se_match["body"]["actions"]])
                se_skip = client.rpc("dispatch_event", {
                    "event": "scriptEvent",
                    "payload": {"id": "other:ping", "message": "skip"},
                })
                self.assertEqual(se_skip["body"]["listeners_invoked"], 0)

                # Scheduler ticks: run (t=1), runTimeout (t=2), runInterval every 2 ticks (t=2,4,6 -> cleared), runJob
                tick_res = client.rpc("tick", {"steps": 8})
                self.assertTrue(tick_res["body"]["ok"])
                self.assertEqual(tick_res["body"]["current_tick"], 8)
                self.assertEqual(tick_res["body"]["active_intervals"], 0)
                pulses = [a["message"] for a in tick_res["body"]["actions"] if a["type"] == "send_message"]
                self.assertEqual(pulses, ["tick-pulse:1@2", "tick-pulse:2@4", "tick-pulse:3@6"])

                # Verify persisted dynamic properties via get_state
                state = client.rpc("get_state")
                wdp = state["body"]["world_dynamic_properties"]
                self.assertTrue(wdp["demo:deferred_ran"])
                self.assertEqual(wdp["demo:timeout_tick"], 2)
                self.assertEqual(wdp["demo:interval_hits"], 3)
                self.assertEqual(wdp["demo:job_done"], 42)
                p1_state = next(pl for pl in state["body"]["players"] if pl["id"] == "p1")
                self.assertEqual(p1_state["dynamicProperties"]["demo:visits"], 1)
                self.assertEqual(p1_state["location"], {"x": 10, "y": 70, "z": -5})

                client.rpc("shutdown")
                rc, _ = client.close()
                self.assertEqual(rc, 0)

    def test_malformed_and_oversized_frame_rejection(self) -> None:
        with StdioHostClient() as client:
            # 1. len == 0 -> error frame, stream stays alive
            client.send_raw(struct.pack("<I", 0))
            _, err0 = client.recv()
            self.assertEqual(err0["type"], "error")
            self.assertEqual(err0["body"]["code"], "INVALID_FRAME_LENGTH")

            # 2. trailing \n inside frame length -> error frame, stream stays alive
            bad_nl = b'{"abi":1,"type":"ping","seq":1,"body":{}}\n'
            client.send_raw(struct.pack("<I", len(bad_nl)) + bad_nl)
            _, err_nl = client.recv()
            self.assertEqual(err_nl["type"], "error")
            self.assertEqual(err_nl["body"]["code"], "TRAILING_NEWLINE")

            # 3. malformed JSON -> error frame, stream stays alive
            bad_json = b"{not-valid-json"
            client.send_raw(struct.pack("<I", len(bad_json)) + bad_json)
            _, err_json = client.recv()
            self.assertEqual(err_json["type"], "error")
            self.assertEqual(err_json["body"]["code"], "MALFORMED_JSON")

            # 4. wrong ABI version -> error frame, stream stays alive
            client.send_raw(encode_envelope("ping", {}, seq=77, abi=99))
            _, err_abi = client.recv()
            self.assertEqual(err_abi["type"], "error")
            self.assertEqual(err_abi["body"]["code"], "INVALID_ENVELOPE")
            self.assertEqual(err_abi["seq"], 77)

            # 5. unknown message type -> error frame, stream stays alive
            unknown = client.rpc("nonexistent_rpc", {})
            self.assertEqual(unknown["type"], "error")
            self.assertEqual(unknown["body"]["code"], "UNKNOWN_MESSAGE_TYPE")

            # 6. Verify host still responds normally to valid ping
            pong = client.rpc("ping", {"nonce": "still-alive"})
            self.assertEqual(pong["type"], "pong")
            self.assertEqual(pong["body"]["nonce"], "still-alive")

            # 7. Path traversal rejected on load_addon
            with tempfile.TemporaryDirectory(prefix="lw_js_trav_") as tmp:
                bad_manifest = Path(tmp) / "manifest.json"
                bad_manifest.write_text(json.dumps({
                    "format_version": 2,
                    "header": {"name": "Bad", "uuid": "0000", "version": [1, 0, 0]},
                    "modules": [{"type": "script", "entry": "../../escape.js", "uuid": "0001", "version": [1, 0, 0]}],
                }), encoding="utf-8")
                trav = client.rpc("load_addon", {"path": str(bad_manifest)})
                self.assertFalse(trav["body"]["ok"])
                self.assertEqual(trav["body"]["code"], "PATH_TRAVERSAL")

            # 8. len > 16384 -> FRAME_TOO_LARGE error frame & clean exit without crash
            client.send_raw(struct.pack("<I", MAX_FRAME_BYTES + 1))
            _, err_big = client.recv()
            self.assertEqual(err_big["type"], "error")
            self.assertEqual(err_big["body"]["code"], "FRAME_TOO_LARGE")

            rc, stderr = client.close()
            self.assertEqual(rc, 0, f"host should exit cleanly on oversized frame: {stderr!r}")

    def test_tcp_mode_roundtrip(self) -> None:
        proc = subprocess.Popen(
            ["node", str(HOST_SCRIPT), "--tcp", "127.0.0.1:0"],
            stdin=subprocess.DEVNULL,
            stdout=subprocess.PIPE,
            stderr=subprocess.PIPE,
        )
        try:
            assert proc.stderr is not None
            line = proc.stderr.readline().decode("utf-8", errors="replace").strip()
            m = re.match(r"^LISTENING\s+([^:\s]+):(\d+)$", line)
            self.assertIsNotNone(m, f"expected LISTENING banner on stderr, got {line!r}")
            host, port = m.group(1), int(m.group(2))

            # Client 1: hello, ping, len==0, valid ping, then oversized frame (drops socket, keeps server alive)
            with socket.create_connection((host, port), timeout=5.0) as s1:
                s1.sendall(encode_envelope("hello", {"client": "tcp-1"}, seq=1))
                _, env = read_frame_sock(s1)
                self.assertEqual(env["type"], "hello_ack")

                s1.sendall(struct.pack("<I", 0))
                _, err0 = read_frame_sock(s1)
                self.assertEqual(err0["body"]["code"], "INVALID_FRAME_LENGTH")

                s1.sendall(encode_envelope("ping", {"nonce": "tcp-ok"}, seq=2))
                _, pong = read_frame_sock(s1)
                self.assertEqual(pong["body"]["nonce"], "tcp-ok")

                s1.sendall(struct.pack("<I", 25000))
                _, big = read_frame_sock(s1)
                self.assertEqual(big["body"]["code"], "FRAME_TOO_LARGE")

            # Client 2: server is still healthy and handles shutdown cleanly
            with socket.create_connection((host, port), timeout=5.0) as s2:
                s2.sendall(encode_envelope("ping", {"nonce": "client-2"}, seq=10))
                _, pong2 = read_frame_sock(s2)
                self.assertEqual(pong2["body"]["nonce"], "client-2")

                s2.sendall(encode_envelope("shutdown", {}, seq=11))
                _, bye = read_frame_sock(s2)
                self.assertEqual(bye["type"], "shutdown_ack")

            rc = proc.wait(timeout=5.0)
            self.assertEqual(rc, 0)
        finally:
            if proc.poll() is None:
                proc.kill()
                proc.wait(timeout=5.0)
            if proc.stdout:
                proc.stdout.close()
            if proc.stderr:
                proc.stderr.close()

    def test_outbound_frame_bounded_to_16384(self) -> None:
        with tempfile.TemporaryDirectory(prefix="lw_js_big_") as tmp:
            root = Path(tmp)
            scripts = root / "scripts"
            scripts.mkdir()
            (root / "manifest.json").write_text(json.dumps({
                "format_version": 2,
                "header": {"name": "Flood Pack", "uuid": "22222222-2222-4222-8222-222222222222", "version": [1, 0, 0]},
                "modules": [{"type": "script", "language": "javascript", "uuid": "22222222-2222-4222-8222-333333333333", "version": [1, 0, 0], "entry": "scripts/main.js"}],
                "dependencies": [{"module_name": "@minecraft/server", "version": "2.0.0"}],
            }), encoding="utf-8")
            (scripts / "main.js").write_text(
                'import { system, world } from "@minecraft/server";\n'
                'system.afterEvents.scriptEventReceive.subscribe(() => {\n'
                '  const big = "X".repeat(400);\n'
                '  for (let i = 0; i < 80; i++) world.sendMessage(`${i}:${big}`);\n'
                '});\n',
                encoding="utf-8",
            )
            with StdioHostClient() as client:
                loaded = client.rpc("load_addon", {"path": str(root)})
                self.assertTrue(loaded["body"]["ok"])
                res = client.rpc("dispatch_event", {"event": "scriptEvent", "payload": {"id": "flood:go", "message": ""}})
                self.assertTrue(res["body"]["ok"])
                self.assertTrue(res["body"].get("actions_truncated"))
                self.assertEqual(res["body"].get("actions_total"), 80)
                self.assertGreater(res["body"].get("actions_dropped", 0), 0)
                client.rpc("shutdown")
                rc, _ = client.close()
                self.assertEqual(rc, 0)

    def test_real_oldalpha_bedrock_addon_if_present(self) -> None:
        manifest_path = next((p for p in OLDALPHA_CANDIDATES if p.is_file()), None)
        if manifest_path is None:
            self.skipTest("oldalpha_bedrock_addon manifest.json not present locally")

        with StdioHostClient() as client:
            loaded = client.rpc("load_addon", {"path": str(manifest_path)})
            body = loaded["body"]
            if not body.get("ok"):
                print(f"\n[oldalpha] LOAD FAILED: {body.get('code')} - {body.get('message')} missing={body.get('missing_symbol')}")
            self.assertTrue(body.get("ok"), f"oldalpha load failed: {body}")

            addon = body["addon"]
            load_errors = body.get("errors", [])
            missing_mods = body.get("missing_modules", [])
            print(
                f"\n[oldalpha] Loaded '{addon['name']}' v{addon['version']} "
                f"({addon['script_files']} files, {addon['script_bytes']} bytes) "
                f"block_components={addon['block_components_registered']} "
                f"item_components={addon['item_components_registered']} "
                f"load_errors={len(load_errors)} missing_modules={missing_mods}"
            )
            self.assertEqual(missing_mods, [])
            self.assertEqual(load_errors, [], f"unexpected load errors: {load_errors}")

            # Spawn a player and run 25 real ticks of the 1.3 MB addon
            spawn = client.rpc("dispatch_event", {
                "event": "playerSpawn",
                "payload": {
                    "player": {"id": "p_alpha", "name": "Tester", "location": {"x": 0, "y": 64, "z": 0}},
                    "initialSpawn": True,
                },
            })
            self.assertTrue(spawn["body"]["ok"])

            tick_res = client.rpc("tick", {"steps": 25})
            self.assertTrue(tick_res["body"]["ok"])
            self.assertEqual(tick_res["body"]["current_tick"], 25)
            tick_errors = tick_res["body"]["errors"]
            tick_warnings = tick_res["body"]["warnings"]
            print(
                f"[oldalpha] Ticked 25 steps: tasks_executed={tick_res['body']['tasks_executed']} "
                f"active_intervals={tick_res['body']['active_intervals']} "
                f"actions={len(tick_res['body']['actions'])} "
                f"truncated={tick_res['body'].get('actions_truncated', False)} "
                f"errors={len(tick_errors)} warnings={len(tick_warnings)}"
            )
            if tick_warnings:
                for w in tick_warnings[:5]:
                    print(f"  [oldalpha warn/{w['level']}] {w['message'][:160]}")
            self.assertEqual(tick_errors, [], f"unexpected tick errors: {tick_errors}")
            self.assertEqual(tick_warnings, [], f"unexpected tick warnings: {tick_warnings}")

            # Dispatch `!oldalpha help` via chatSend beforeEvent and verify cancellation + queued command
            chat = client.rpc("dispatch_event", {
                "event": "chatSend",
                "payload": {"sender": {"id": "p_alpha", "name": "Tester"}, "message": "!oldalpha help"},
            })
            self.assertTrue(chat["body"]["ok"])
            self.assertTrue(chat["body"]["cancelled"], "!oldalpha help should be cancelled by addon chatSend handler")

            tick_after_cmd = client.rpc("tick", {"steps": 1})
            self.assertTrue(tick_after_cmd["body"]["ok"])
            cmd_msgs = [a["message"] for a in tick_after_cmd["body"]["actions"] if a["type"] == "send_message"]
            print(f"[oldalpha] !oldalpha help emitted {len(cmd_msgs)} send_message action(s), errors={len(tick_after_cmd['body']['errors'])}")
            self.assertGreater(len(cmd_msgs), 0, "expected !oldalpha help to emit at least one message")
            self.assertEqual(tick_after_cmd["body"]["errors"], [])

            # Dispatch `scriptEvent` `oldalpha:codex` and verify ActionFormData -> modal_form_request
            codex = client.rpc("dispatch_event", {
                "event": "scriptEvent",
                "payload": {
                    "id": "oldalpha:codex",
                    "message": "",
                    "sourceEntity": {"typeId": "minecraft:player", "id": "p_alpha", "name": "Tester"},
                },
            })
            self.assertTrue(codex["body"]["ok"])
            self.assertEqual(codex["body"]["listeners_invoked"], 1)
            self.assertEqual(codex["body"]["errors"], [])
            forms = [a for a in codex["body"]["actions"] if a["type"] == "modal_form_request"]
            self.assertEqual(len(forms), 1)
            self.assertIn("Codex", forms[0]["title"])
            print(f"[oldalpha] scriptEvent oldalpha:codex emitted modal_form_request title={forms[0]['title']!r}")

            bye = client.rpc("shutdown")
            self.assertEqual(bye["type"], "shutdown_ack")
            rc, _ = client.close()
            self.assertEqual(rc, 0)


if __name__ == "__main__":
    unittest.main(verbosity=2)
