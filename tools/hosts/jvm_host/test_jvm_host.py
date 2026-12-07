#!/usr/bin/env python3
"""Real OpenJDK compilation & end-to-end execution test suite for LivingWorld JVM Sidecar Host.

All `.class` and `.jar` build outputs live strictly inside `tempfile.TemporaryDirectory()` so
zero binary artifacts are ever left in the repository.
"""

from __future__ import annotations

import json
import os
import shutil
import socket
import struct
import subprocess
import sys
import tempfile
import time
import unittest
import zipfile
from pathlib import Path
from typing import Any

HOST_ROOT = Path(__file__).resolve().parent
SRC_ROOT = HOST_ROOT / "src"
MAX_FRAME_BYTES = 16384
ABI_VERSION = 1
PROVIDER_ID = "lw.jvm_host"
FORBIDDEN_EXTS = frozenset({".class", ".jar", ".exe", ".dll", ".bin"})


def pack_frame(payload: bytes) -> bytes:
    return struct.pack("<I", len(payload)) + payload


def pack_envelope(msg_type: str, body: dict[str, Any], seq: int) -> bytes:
    raw = json.dumps(
        {"abi": ABI_VERSION, "type": msg_type, "seq": seq, "provider": "lw.core", "body": body},
        separators=(",", ":"),
        ensure_ascii=False,
    ).encode("utf-8")
    assert not raw.endswith(b"\n"), "ABI v1 forbids trailing newline inside frame"
    assert 1 <= len(raw) <= MAX_FRAME_BYTES
    return pack_frame(raw)


def read_exact(stream: Any, n: int) -> bytes:
    chunks: list[bytes] = []
    remaining = n
    while remaining > 0:
        chunk = stream.read(remaining)
        if not chunk:
            raise EOFError(f"expected {n} bytes, got {n - remaining}")
        chunks.append(chunk)
        remaining -= len(chunk)
    return b"".join(chunks)


def read_envelope(stream: Any) -> dict[str, Any]:
    hdr = read_exact(stream, 4)
    (length,) = struct.unpack("<I", hdr)
    if length == 0 or length > MAX_FRAME_BYTES:
        raise AssertionError(f"host emitted illegal frame length: {length}")
    payload = read_exact(stream, length)
    if payload.endswith(b"\n") or payload.endswith(b"\r"):
        raise AssertionError("host emitted illegal trailing newline inside ABI v1 frame")
    env = json.loads(payload.decode("utf-8"))
    if env.get("abi") != ABI_VERSION:
        raise AssertionError(f"unexpected abi in host reply: {env}")
    if env.get("provider") != PROVIDER_ID:
        raise AssertionError(f"unexpected provider in host reply: {env}")
    return env


def recv_exact_sock(sock: socket.socket, n: int) -> bytes:
    buf = bytearray()
    while len(buf) < n:
        part = sock.recv(n - len(buf))
        if not part:
            raise EOFError(f"socket closed after {len(buf)}/{n} bytes")
        buf.extend(part)
    return bytes(buf)


def read_envelope_sock(sock: socket.socket) -> dict[str, Any]:
    (length,) = struct.unpack("<I", recv_exact_sock(sock, 4))
    assert 1 <= length <= MAX_FRAME_BYTES
    payload = recv_exact_sock(sock, length)
    assert not payload.endswith((b"\n", b"\r"))
    return json.loads(payload.decode("utf-8"))


def build_jar(
    javac: str,
    host_classes: Path,
    work_dir: Path,
    jar_name: str,
    sources: dict[str, str],
    resources: dict[str, str],
) -> Path:
    src_dir = work_dir / f"{jar_name}_src"
    cls_dir = work_dir / f"{jar_name}_cls"
    src_dir.mkdir(parents=True, exist_ok=True)
    cls_dir.mkdir(parents=True, exist_ok=True)

    java_files: list[str] = []
    for rel, code in sources.items():
        fp = src_dir / rel
        fp.parent.mkdir(parents=True, exist_ok=True)
        fp.write_text(code, encoding="utf-8")
        java_files.append(str(fp))

    proc = subprocess.run(
        [javac, "-encoding", "UTF-8", "-cp", str(host_classes), "-d", str(cls_dir), *java_files],
        capture_output=True,
        text=True,
        timeout=60,
    )
    if proc.returncode != 0:
        raise RuntimeError(f"javac failed for {jar_name}:\nSTDOUT:\n{proc.stdout}\nSTDERR:\n{proc.stderr}")

    jar_path = work_dir / jar_name
    with zipfile.ZipFile(jar_path, "w", compression=zipfile.ZIP_DEFLATED) as zf:
        for cf in sorted(cls_dir.rglob("*.class")):
            zf.write(cf, cf.relative_to(cls_dir).as_posix())
        for rel, content in resources.items():
            zf.writestr(rel, content.encode("utf-8"))
    return jar_path


ECHO_GUARD_JAVA = """\
package com.example.echoguard;

import java.util.Locale;
import org.bukkit.command.Command;
import org.bukkit.command.CommandExecutor;
import org.bukkit.command.CommandSender;
import org.bukkit.command.PluginCommand;
import org.bukkit.event.EventHandler;
import org.bukkit.event.EventPriority;
import org.bukkit.event.Listener;
import org.bukkit.event.block.BlockBreakEvent;
import org.bukkit.event.player.AsyncPlayerChatEvent;
import org.bukkit.event.player.PlayerJoinEvent;
import org.bukkit.plugin.java.JavaPlugin;

public final class EchoGuardPlugin extends JavaPlugin implements Listener, CommandExecutor {
    private int helloCount = 0;
    private int delayedRuns = 0;
    private int timerRuns = 0;
    private String welcomePrefix = "[EchoGuard]";

    @Override
    public void onLoad() {
        getLogger().info("EchoGuard onLoad executed (dataFolder=" + getDataFolder().getName() + ")");
    }

    @Override
    public void onEnable() {
        welcomePrefix = getConfig().getString("welcome-prefix", "[EchoGuard]");
        getServer().getPluginManager().registerEvents(this, this);
        PluginCommand helloCmd = getCommand("hello");
        if (helloCmd != null) {
            helloCmd.setExecutor(this);
        }
        getServer().getScheduler().runTaskLater(this, () -> {
            delayedRuns++;
            getLogger().info("Delayed 2-tick task fired! runs=" + delayedRuns);
            getServer().broadcastMessage(welcomePrefix + " Delayed check complete (#" + delayedRuns + ")");
        }, 2L);
        getLogger().info("EchoGuard enabled v" + getDescription().getVersion() + " prefix=" + welcomePrefix);
    }

    @Override
    public void onDisable() {
        getLogger().info("EchoGuard disabled cleanly (helloCount=" + helloCount + ", delayedRuns=" + delayedRuns + ")");
    }

    @EventHandler(priority = EventPriority.NORMAL)
    public void onPlayerJoin(PlayerJoinEvent event) {
        String name = event.getPlayer().getName();
        event.setJoinMessage(welcomePrefix + " Welcome, " + name + "!");
        event.getPlayer().sendMessage("Greetings " + name + " from real Bukkit bytecode");
    }

    @EventHandler(priority = EventPriority.HIGH)
    public void onPlayerChat(AsyncPlayerChatEvent event) {
        String msg = event.getMessage();
        if (msg.toLowerCase(Locale.ROOT).contains("forbidden")) {
            event.setCancelled(true);
            event.getPlayer().sendMessage(welcomePrefix + " Blocked forbidden message!");
            getLogger().warning("Cancelled chat from " + event.getPlayer().getName());
        } else {
            event.setMessage(msg + " [verified]");
        }
    }

    @EventHandler(priority = EventPriority.NORMAL)
    public void onBlockBreak(BlockBreakEvent event) {
        if ("minecraft:bedrock".equals(event.getBlockType())) {
            event.setCancelled(true);
            event.getPlayer().sendMessage(welcomePrefix + " Cannot break bedrock!");
        } else {
            event.setExpToDrop(3);
        }
    }

    @Override
    public boolean onCommand(CommandSender sender, Command command, String label, String[] args) {
        helloCount++;
        if (args.length > 0 && "timer".equals(args[0])) {
            getServer().getScheduler().runTaskTimer(this, () -> {
                timerRuns++;
                getLogger().info("Repeating task tick #" + timerRuns);
            }, 1L, 2L);
            sender.sendMessage("Timer scheduled");
            return true;
        }
        String target = args.length > 0 ? args[0] : sender.getName();
        sender.sendMessage("Hello, " + target + "! count=" + helloCount + " by=" + sender.getName());
        return true;
    }
}
"""

ECHO_GUARD_YML = """\
name: EchoGuard
version: 1.0.0
main: com.example.echoguard.EchoGuardPlugin
api-version: "1.21"
description: Real bytecode Bukkit verification plugin
authors:
  - LivingWorld
commands:
  hello:
    description: Greets the named player
    usage: /hello <name>
    aliases: [hi]
"""

ECHO_GUARD_CONFIG_YML = """\
welcome-prefix: "[EchoGuard]"
"""

FABRIC_MOD_JAVA = """\
package com.example.fabric;

import net.fabricmc.api.ModInitializer;

public final class SampleFabricMod implements ModInitializer {
    @Override
    public void onInitialize() {
        int checksum = 0;
        for (int i = 1; i <= 10; i++) {
            checksum += i * i;
        }
        // Prints to System.out to verify JVM host captures stdout without corrupting binary frames!
        System.out.println("SampleFabricMod initialized! checksum=" + checksum);
    }
}
"""

FABRIC_MOD_JSON = json.dumps(
    {
        "schemaVersion": 1,
        "id": "sample_fabric_mod",
        "version": "1.2.3",
        "name": "Sample Fabric Mod",
        "entrypoints": {"main": ["com.example.fabric.SampleFabricMod"]},
    },
    indent=2,
)

NUKKIT_PLUGIN_JAVA = """\
package com.example.nukkit;

import cn.nukkit.plugin.PluginBase;

public final class SampleNukkitPlugin extends PluginBase {
    private int enableCounter = 0;

    @Override
    public void onLoad() {
        getLogger().info("SampleNukkit onLoad apis=" + getDescription().getCompatibleApis());
    }

    @Override
    public void onEnable() {
        enableCounter++;
        getLogger().info("SampleNukkit onEnable executed! count=" + enableCounter);
    }

    @Override
    public void onDisable() {
        getLogger().info("SampleNukkit onDisable executed! count=" + enableCounter);
    }
}
"""

NUKKIT_YML = """\
name: SampleNukkit
version: 0.9.0
api: ["1.0.0", "1.0.14"]
main: com.example.nukkit.SampleNukkitPlugin
description: Real bytecode Nukkit verification plugin
"""

NEOFORGE_MOD_JAVA = """\
package com.example.neoforge;

import net.neoforged.fml.common.Mod;

@Mod("sample_neoforge")
public final class SampleNeoForgeMod {
    public SampleNeoForgeMod() {
        System.out.println("SampleNeoForgeMod constructor executed! value=" + (6 * 7));
    }
}
"""

NEOFORGE_TOML = """\
modLoader="javafml"
loaderVersion="[4,)"
license="MIT"

[[mixins]]
config="sample_neoforge.mixins.json"

[[mods]]
modId="sample_neoforge"
version="2.0.0"
displayName="Sample NeoForge Mod"
"""


class JvmSidecarHostTest(unittest.TestCase):
    _tmpdir: tempfile.TemporaryDirectory[str]
    work: Path
    host_classes: Path
    java_bin: str
    javac_bin: str
    bukkit_jar: Path
    fabric_jar: Path
    nukkit_jar: Path
    neoforge_jar: Path

    @classmethod
    def setUpClass(cls) -> None:
        javac = shutil.which("javac")
        java = shutil.which("java")
        if not javac or not java:
            raise RuntimeError("OpenJDK javac and java must be installed on PATH")
        cls.javac_bin = javac
        cls.java_bin = java
        cls._tmpdir = tempfile.TemporaryDirectory(prefix="lw_jvm_host_test_")
        cls.work = Path(cls._tmpdir.name)
        cls.host_classes = cls.work / "host_classes"
        cls.host_classes.mkdir(parents=True, exist_ok=True)

        host_sources = sorted(str(p) for p in SRC_ROOT.rglob("*.java"))
        if not host_sources:
            raise RuntimeError(f"No .java source files found under {SRC_ROOT}")
        comp = subprocess.run(
            [javac, "-encoding", "UTF-8", "-Xlint:unchecked", "-d", str(cls.host_classes), *host_sources],
            capture_output=True,
            text=True,
            timeout=90,
        )
        if comp.returncode != 0:
            raise RuntimeError(
                f"Failed to compile LivingWorldJvmHost:\nSTDOUT:\n{comp.stdout}\nSTDERR:\n{comp.stderr}"
            )

        cls.bukkit_jar = build_jar(
            javac,
            cls.host_classes,
            cls.work,
            "EchoGuardPlugin.jar",
            {"com/example/echoguard/EchoGuardPlugin.java": ECHO_GUARD_JAVA},
            {"plugin.yml": ECHO_GUARD_YML, "config.yml": ECHO_GUARD_CONFIG_YML},
        )
        cls.fabric_jar = build_jar(
            javac,
            cls.host_classes,
            cls.work,
            "SampleFabricMod.jar",
            {"com/example/fabric/SampleFabricMod.java": FABRIC_MOD_JAVA},
            {"fabric.mod.json": FABRIC_MOD_JSON},
        )
        cls.nukkit_jar = build_jar(
            javac,
            cls.host_classes,
            cls.work,
            "SampleNukkitPlugin.jar",
            {"com/example/nukkit/SampleNukkitPlugin.java": NUKKIT_PLUGIN_JAVA},
            {"plugin.yml": NUKKIT_YML},
        )
        cls.neoforge_jar = build_jar(
            javac,
            cls.host_classes,
            cls.work,
            "SampleNeoForgeMod.jar",
            {"com/example/neoforge/SampleNeoForgeMod.java": NEOFORGE_MOD_JAVA},
            {"META-INF/neoforge.mods.toml": NEOFORGE_TOML},
        )

    @classmethod
    def tearDownClass(cls) -> None:
        cls._tmpdir.cleanup()

    def _spawn_stdio(self) -> subprocess.Popen[bytes]:
        data_dir = self.work / "plugin_data"
        return subprocess.Popen(
            [
                self.java_bin,
                "-cp",
                str(self.host_classes),
                "lw.jvmhost.LivingWorldJvmHost",
                "--data-dir",
                str(data_dir),
            ],
            stdin=subprocess.PIPE,
            stdout=subprocess.PIPE,
            stderr=subprocess.PIPE,
        )

    def _rpc(self, proc: subprocess.Popen[bytes], msg_type: str, body: dict[str, Any], seq: int) -> dict[str, Any]:
        assert proc.stdin is not None and proc.stdout is not None
        proc.stdin.write(pack_envelope(msg_type, body, seq))
        proc.stdin.flush()
        reply = read_envelope(proc.stdout)
        self.assertEqual(reply["seq"], seq)
        return reply

    def _terminate_safely(self, proc: subprocess.Popen[bytes]) -> None:
        try:
            if proc.poll() is None:
                proc.terminate()
                proc.wait(timeout=5)
        except subprocess.TimeoutExpired:
            proc.kill()
            proc.wait(timeout=5)
        finally:
            for stream in (proc.stdin, proc.stdout, proc.stderr):
                if stream is not None:
                    try:
                        stream.close()
                    except OSError:
                        pass

    def test_01_full_lifecycle_real_bytecode_all_ecosystems(self) -> None:
        proc = self._spawn_stdio()
        try:
            # 1. hello / handshake & ping
            hello = self._rpc(proc, "hello", {"client": "unittest"}, seq=1)
            self.assertEqual(hello["type"], "hello")
            self.assertTrue(hello["body"]["ok"])
            self.assertEqual(hello["body"]["max_frame_bytes"], MAX_FRAME_BYTES)
            self.assertIn("bukkit", hello["body"]["ecosystems"])
            self.assertIn("fabric", hello["body"]["ecosystems"])
            self.assertIn("nukkit", hello["body"]["ecosystems"])
            self.assertIn("neoforge", hello["body"]["ecosystems"])

            hs = self._rpc(proc, "handshake", {}, seq=2)
            self.assertEqual(hs["type"], "handshake")
            self.assertTrue(hs["body"]["ok"])

            pong = self._rpc(proc, "ping", {}, seq=3)
            self.assertEqual(pong["type"], "pong")
            self.assertEqual(pong["body"]["loaded_plugins"], 0)

            # 2. Load Bukkit EchoGuardPlugin.jar
            bk = self._rpc(proc, "load_plugin", {"path": str(self.bukkit_jar)}, seq=4)
            self.assertEqual(bk["type"], "load_plugin_result")
            bk_body = bk["body"]
            self.assertTrue(bk_body["ok"], msg=bk_body)
            self.assertEqual(bk_body["id"], "EchoGuard")
            self.assertEqual(bk_body["ecosystem"], "bukkit")
            self.assertEqual(bk_body["commands"], ["hello"])
            self.assertEqual(bk_body["listeners"], 3)
            self.assertTrue(any("EchoGuard onLoad executed" in ln for ln in bk_body["logs"]))
            self.assertTrue(any("EchoGuard enabled v1.0.0" in ln for ln in bk_body["logs"]))

            # 3. Load Fabric SampleFabricMod.jar (also proves System.out capture!)
            fb = self._rpc(proc, "load_plugin", {"path": str(self.fabric_jar)}, seq=5)
            fb_body = fb["body"]
            self.assertTrue(fb_body["ok"], msg=fb_body)
            self.assertEqual(fb_body["id"], "sample_fabric_mod")
            self.assertEqual(fb_body["ecosystem"], "fabric")
            # sum(i^2 for i=1..10) == 385 computed by real JVM bytecode
            self.assertTrue(any("checksum=385" in ln for ln in fb_body["logs"]), msg=fb_body["logs"])

            # 4. Load Nukkit SampleNukkitPlugin.jar
            nk = self._rpc(proc, "load_plugin", {"path": str(self.nukkit_jar)}, seq=6)
            nk_body = nk["body"]
            self.assertTrue(nk_body["ok"], msg=nk_body)
            self.assertEqual(nk_body["id"], "SampleNukkit")
            self.assertEqual(nk_body["ecosystem"], "nukkit")
            self.assertTrue(any("SampleNukkit onLoad" in ln for ln in nk_body["logs"]))
            self.assertTrue(any("SampleNukkit onEnable executed! count=1" in ln for ln in nk_body["logs"]))

            # 5. Load NeoForge SampleNeoForgeMod.jar (real @Mod scan + honest Mixin diagnostic)
            nf = self._rpc(proc, "load_plugin", {"path": str(self.neoforge_jar)}, seq=7)
            nf_body = nf["body"]
            self.assertTrue(nf_body["ok"], msg=nf_body)
            self.assertEqual(nf_body["ecosystem"], "neoforge")
            self.assertTrue(nf_body["entrypoint_executed"])
            self.assertTrue(any("value=42" in ln for ln in nf_body["logs"]), msg=nf_body["logs"])
            diag_codes = {d["code"] for d in nf_body["diagnostics"]}
            self.assertIn("unsupported_mixin", diag_codes)

            # 6. list_plugins
            lp = self._rpc(proc, "list_plugins", {}, seq=8)
            self.assertEqual(lp["body"]["count"], 4)

            # 7. dispatch_event: player_join
            ev_join = self._rpc(proc, "dispatch_event", {"event": "player_join", "player": "Steve"}, seq=9)
            self.assertEqual(ev_join["type"], "event_result")
            self.assertFalse(ev_join["body"]["cancelled"])
            self.assertEqual(ev_join["body"]["join_message"], "[EchoGuard] Welcome, Steve!")
            self.assertIn("Greetings Steve from real Bukkit bytecode", ev_join["body"]["messages"])
            self.assertEqual(ev_join["body"]["handlers_invoked"], 1)

            # 8. dispatch_event: player_chat (allowed + mutated)
            ev_ok = self._rpc(
                proc,
                "dispatch_event",
                {"event": "player_chat", "player": "Steve", "message": "hello world"},
                seq=10,
            )
            self.assertFalse(ev_ok["body"]["cancelled"])
            self.assertEqual(ev_ok["body"]["message"], "hello world [verified]")

            # 9. dispatch_event: player_chat (forbidden -> cancelled!)
            ev_bad = self._rpc(
                proc,
                "dispatch_event",
                {"event": "player_chat", "player": "Steve", "message": "this is FORBIDDEN text"},
                seq=11,
            )
            self.assertTrue(ev_bad["body"]["cancelled"])
            self.assertIn("[EchoGuard] Blocked forbidden message!", ev_bad["body"]["messages"])
            self.assertTrue(
                any(a.get("kind") == "send_message" and a.get("target") == "Steve" for a in ev_bad["body"]["actions"])
            )

            # 10. dispatch_event: block_break (bedrock cancelled, stone allowed with exp=3)
            bb_bed = self._rpc(
                proc,
                "dispatch_event",
                {"event": "block_break", "player": "Steve", "x": 1, "y": 0, "z": 2, "block_type": "minecraft:bedrock"},
                seq=12,
            )
            self.assertTrue(bb_bed["body"]["cancelled"])
            bb_stone = self._rpc(
                proc,
                "dispatch_event",
                {"event": "block_break", "player": "Steve", "x": 1, "y": 64, "z": 2, "block_type": "minecraft:stone"},
                seq=13,
            )
            self.assertFalse(bb_stone["body"]["cancelled"])
            self.assertEqual(bb_stone["body"]["exp_to_drop"], 3)

            # 11. dispatch_command: /hello Alex (real CommandExecutor + alias /hi + unknown)
            cmd = self._rpc(proc, "dispatch_command", {"sender": "Steve", "command": "/hello Alex"}, seq=14)
            self.assertEqual(cmd["type"], "command_result")
            self.assertTrue(cmd["body"]["handled"])
            self.assertEqual(cmd["body"]["messages"], ["Hello, Alex! count=1 by=Steve"])

            cmd_alias = self._rpc(proc, "dispatch_command", {"sender": "CONSOLE", "command": "hi Notch"}, seq=15)
            self.assertTrue(cmd_alias["body"]["handled"])
            self.assertEqual(cmd_alias["body"]["messages"], ["Hello, Notch! count=2 by=CONSOLE"])

            cmd_unk = self._rpc(proc, "dispatch_command", {"sender": "Steve", "command": "/doesnotexist"}, seq=16)
            self.assertFalse(cmd_unk["body"]["handled"])

            # 12. tick: 2-tick delayed task must NOT fire on tick 1, MUST fire on tick 2!
            t1 = self._rpc(proc, "tick", {"steps": 1}, seq=17)
            self.assertEqual(t1["body"]["tick"], 1)
            self.assertEqual(t1["body"]["tasks_executed"], 0)
            self.assertEqual(t1["body"]["pending_tasks"], 1)

            t2 = self._rpc(proc, "tick", {"steps": 1}, seq=18)
            self.assertEqual(t2["body"]["tick"], 2)
            self.assertEqual(t2["body"]["tasks_executed"], 1)
            self.assertEqual(t2["body"]["pending_tasks"], 0)
            self.assertTrue(any("Delayed 2-tick task fired! runs=1" in ln for ln in t2["body"]["logs"]))
            self.assertTrue(
                any(a.get("kind") == "broadcast" and "Delayed check complete (#1)" in a.get("message", "")
                    for a in t2["body"]["actions"])
            )

            # 13. Repeating task via /hello timer (first delay 1, period 2 -> fires on ticks 3 and 5)
            self._rpc(proc, "dispatch_command", {"sender": "Steve", "command": "/hello timer"}, seq=19)
            t_multi = self._rpc(proc, "tick", {"steps": 4}, seq=20)
            self.assertEqual(t_multi["body"]["tick"], 6)
            self.assertEqual(t_multi["body"]["tasks_executed"], 2)

            # 14. unload_plugin: EchoGuard onDisable + classloader closed + listeners/commands removed
            ul = self._rpc(proc, "unload_plugin", {"id": "EchoGuard"}, seq=21)
            self.assertTrue(ul["body"]["ok"])
            self.assertTrue(ul["body"]["unloaded"])
            self.assertTrue(ul["body"]["classloader_closed"])
            self.assertTrue(any("EchoGuard disabled cleanly" in ln for ln in ul["body"]["logs"]))

            cmd_after = self._rpc(proc, "dispatch_command", {"sender": "Steve", "command": "/hello Alex"}, seq=22)
            self.assertFalse(cmd_after["body"]["handled"])

            # 15. Clean shutdown unloads remaining plugins and exits 0
            sd = self._rpc(proc, "shutdown", {}, seq=23)
            self.assertEqual(sd["type"], "shutdown_ack")
            self.assertTrue(sd["body"]["ok"])
            self.assertIn("SampleNukkit", sd["body"]["unloaded_plugins"])
            self.assertTrue(any("SampleNukkit onDisable executed!" in ln for ln in sd["body"]["logs"]))

            rc = proc.wait(timeout=5)
            self.assertEqual(rc, 0)
        finally:
            self._terminate_safely(proc)

    def test_02_isolated_classloader_release_and_reload(self) -> None:
        ephemeral_jar = self.work / "EphemeralEchoGuard.jar"
        shutil.copy2(self.bukkit_jar, ephemeral_jar)
        proc = self._spawn_stdio()
        try:
            r1 = self._rpc(proc, "load_plugin", {"path": str(ephemeral_jar)}, seq=1)
            self.assertTrue(r1["body"]["ok"])
            dup = self._rpc(proc, "load_plugin", {"path": str(ephemeral_jar)}, seq=2)
            self.assertFalse(dup["body"]["ok"])
            self.assertEqual(dup["body"]["code"], "already_loaded")

            ul = self._rpc(proc, "unload_plugin", {"id": "EchoGuard"}, seq=3)
            self.assertTrue(ul["body"]["classloader_closed"])

            # On Windows, an unclosed URLClassLoader throws PermissionError on unlink.
            ephemeral_jar.unlink()
            self.assertFalse(ephemeral_jar.exists())

            # Reload from canonical JAR succeeds cleanly
            r2 = self._rpc(proc, "load_plugin", {"path": str(self.bukkit_jar)}, seq=4)
            self.assertTrue(r2["body"]["ok"])

            self._rpc(proc, "shutdown", {}, seq=5)
            self.assertEqual(proc.wait(timeout=5), 0)
        finally:
            self._terminate_safely(proc)
            if ephemeral_jar.exists():
                ephemeral_jar.unlink()

    def test_03_rejects_zero_trailing_newline_malformed_and_bad_abi(self) -> None:
        proc = self._spawn_stdio()
        try:
            assert proc.stdin is not None and proc.stdout is not None
            # len == 0
            proc.stdin.write(struct.pack("<I", 0))
            proc.stdin.flush()
            e0 = read_envelope(proc.stdout)
            self.assertEqual(e0["type"], "error")
            self.assertEqual(e0["body"]["code"], "invalid_frame_length")

            # Trailing \n inside payload
            bad_nl = b'{"abi":1,"type":"ping","seq":1,"body":{}}\n'
            proc.stdin.write(pack_frame(bad_nl))
            proc.stdin.flush()
            e1 = read_envelope(proc.stdout)
            self.assertEqual(e1["type"], "error")
            self.assertEqual(e1["body"]["code"], "trailing_newline")

            # Malformed JSON
            proc.stdin.write(pack_frame(b"{broken json"))
            proc.stdin.flush()
            e2 = read_envelope(proc.stdout)
            self.assertEqual(e2["type"], "error")
            self.assertEqual(e2["body"]["code"], "malformed_json")

            # Wrong ABI version
            proc.stdin.write(pack_frame(b'{"abi":99,"type":"ping","seq":2,"body":{}}'))
            proc.stdin.flush()
            e3 = read_envelope(proc.stdout)
            self.assertEqual(e3["type"], "error")
            self.assertEqual(e3["body"]["code"], "invalid_envelope")

            # Stream remains healthy after recoverable errors!
            pong = self._rpc(proc, "ping", {}, seq=10)
            self.assertEqual(pong["type"], "pong")
            self.assertTrue(pong["body"]["ok"])

            self._rpc(proc, "shutdown", {}, seq=11)
            self.assertEqual(proc.wait(timeout=5), 0)
        finally:
            self._terminate_safely(proc)

    def test_04_rejects_oversized_and_unsigned_max_frame(self) -> None:
        for bad_len in (MAX_FRAME_BYTES + 1, 0xFFFFFFFF):
            with self.subTest(bad_len=bad_len):
                proc = self._spawn_stdio()
                try:
                    assert proc.stdin is not None and proc.stdout is not None
                    proc.stdin.write(struct.pack("<I", bad_len))
                    proc.stdin.flush()
                    err = read_envelope(proc.stdout)
                    self.assertEqual(err["type"], "error")
                    self.assertEqual(err["body"]["code"], "frame_too_large")
                    self.assertEqual(proc.wait(timeout=5), 0)
                finally:
                    self._terminate_safely(proc)

    def test_05_rejects_truncated_header_and_body(self) -> None:
        cases = [
            ("truncated_frame_header", b"\x05\x00"),
            ("truncated_frame_body", struct.pack("<I", 64) + b'{"abi":1'),
        ]
        for expected_code, raw_bytes in cases:
            with self.subTest(expected_code=expected_code):
                proc = self._spawn_stdio()
                try:
                    assert proc.stdin is not None and proc.stdout is not None
                    proc.stdin.write(raw_bytes)
                    proc.stdin.flush()
                    proc.stdin.close()
                    err = read_envelope(proc.stdout)
                    self.assertEqual(err["type"], "error")
                    self.assertEqual(err["body"]["code"], expected_code)
                    self.assertEqual(proc.wait(timeout=5), 0)
                finally:
                    self._terminate_safely(proc)

    def test_06_tcp_mode_framed_rpc(self) -> None:
        proc = subprocess.Popen(
            [
                self.java_bin,
                "-cp",
                str(self.host_classes),
                "lw.jvmhost.LivingWorldJvmHost",
                "--tcp",
                "127.0.0.1:0",
                "--data-dir",
                str(self.work / "tcp_data"),
            ],
            stdin=subprocess.DEVNULL,
            stdout=subprocess.PIPE,
            stderr=subprocess.PIPE,
        )
        try:
            assert proc.stderr is not None
            deadline = time.monotonic() + 10.0
            bound_port = 0
            while time.monotonic() < deadline:
                line = proc.stderr.readline().decode("utf-8", errors="replace").strip()
                if line.startswith("LW_JVM_HOST_LISTENING "):
                    _, addr = line.split(" ", 1)
                    bound_port = int(addr.rsplit(":", 1)[1])
                    break
                if proc.poll() is not None:
                    break
            self.assertGreater(bound_port, 0, "TCP host failed to emit listening port on stderr")

            with socket.create_connection(("127.0.0.1", bound_port), timeout=5.0) as sock:
                sock.sendall(pack_envelope("hello", {"transport": "tcp"}, seq=101))
                hello = read_envelope_sock(sock)
                self.assertEqual(hello["type"], "hello")
                self.assertEqual(hello["seq"], 101)
                self.assertTrue(hello["body"]["ok"])

                sock.sendall(pack_envelope("shutdown", {}, seq=102))
                sd = read_envelope_sock(sock)
                self.assertEqual(sd["type"], "shutdown_ack")
                self.assertTrue(sd["body"]["ok"])

            self.assertEqual(proc.wait(timeout=5), 0)
        finally:
            self._terminate_safely(proc)

    def test_07_no_binary_artifacts_in_repo_tree(self) -> None:
        offenders = [
            str(p.relative_to(HOST_ROOT))
            for p in HOST_ROOT.rglob("*")
            if p.is_file() and p.suffix.lower() in FORBIDDEN_EXTS
        ]
        self.assertEqual(offenders, [], f"Forbidden compiled/binary files found in repo: {offenders}")


if __name__ == "__main__":
    os.environ.setdefault("PYTHONUTF8", "1")
    suite = unittest.defaultTestLoader.loadTestsFromTestCase(JvmSidecarHostTest)
    runner = unittest.TextTestRunner(verbosity=2)
    result = runner.run(suite)
    sys.exit(0 if result.wasSuccessful() else 1)
