#!/usr/bin/env python3
"""End-to-end tests for the PHP 8.4 PocketMine-MP v5 sidecar host (ABI v1).

All test plugins (folder plugins and .phar archives) are created inside
tempfile.TemporaryDirectory() and cleaned up after the PHP process exits.
"""

from __future__ import annotations

import json
import os
import pathlib
import socket
import struct
import subprocess
import sys
import tempfile
import textwrap
import unittest

HOST_DIR = pathlib.Path(__file__).resolve().parent
HOST_SCRIPT = HOST_DIR / "pmmp_host.php"
SHIMS_SCRIPT = HOST_DIR / "shims.php"
MAX_FRAME_BYTES = 16384


def encode_frame(
    msg_type: str,
    body: dict | None = None,
    seq: int = 1,
    abi: int = 1,
    provider: str = "lw.test",
) -> bytes:
    env = {
        "abi": abi,
        "type": msg_type,
        "seq": seq,
        "provider": provider,
        "body": {} if body is None else body,
    }
    payload = json.dumps(env, separators=(",", ":"), ensure_ascii=False).encode("utf-8")
    return struct.pack("<I", len(payload)) + payload


def read_exact_stream(stream, n: int) -> bytes:
    buf = bytearray()
    while len(buf) < n:
        chunk = stream.read(n - len(buf))
        if not chunk:
            raise EOFError(f"EOF after {len(buf)}/{n} bytes")
        buf.extend(chunk)
    return bytes(buf)


def read_frame_stream(stream) -> tuple[bytes, dict]:
    hdr = read_exact_stream(stream, 4)
    (length,) = struct.unpack("<I", hdr)
    if length < 1 or length > MAX_FRAME_BYTES:
        raise ValueError(f"Invalid response frame length: {length}")
    payload = read_exact_stream(stream, length)
    if payload.endswith(b"\n"):
        raise AssertionError("Response frame contained trailing newline inside length")
    return payload, json.loads(payload.decode("utf-8"))


def read_exact_sock(sock: socket.socket, n: int) -> bytes:
    buf = bytearray()
    while len(buf) < n:
        chunk = sock.recv(n - len(buf))
        if not chunk:
            raise EOFError(f"Socket EOF after {len(buf)}/{n} bytes")
        buf.extend(chunk)
    return bytes(buf)


def read_frame_sock(sock: socket.socket) -> tuple[bytes, dict]:
    hdr = read_exact_sock(sock, 4)
    (length,) = struct.unpack("<I", hdr)
    payload = read_exact_sock(sock, length)
    if payload.endswith(b"\n"):
        raise AssertionError("TCP response frame contained trailing newline inside length")
    return payload, json.loads(payload.decode("utf-8"))


class StdioHostClient:
    """Manages a spawned PHP pmmp_host.php process over binary framed stdio."""

    def __init__(self, extra_args: list[str] | None = None) -> None:
        cmd = ["php", str(HOST_SCRIPT)]
        if extra_args:
            cmd.extend(extra_args)
        self.proc = subprocess.Popen(
            cmd,
            stdin=subprocess.PIPE,
            stdout=subprocess.PIPE,
            stderr=subprocess.PIPE,
            bufsize=0,
        )
        self._seq = 0
        self.stderr_text = ""

    def next_seq(self) -> int:
        self._seq += 1
        return self._seq

    def send_raw(self, raw: bytes) -> None:
        assert self.proc.stdin is not None
        self.proc.stdin.write(raw)
        self.proc.stdin.flush()

    def recv(self) -> tuple[bytes, dict]:
        assert self.proc.stdout is not None
        return read_frame_stream(self.proc.stdout)

    def call(
        self,
        msg_type: str,
        body: dict | None = None,
        *,
        abi: int = 1,
        seq: int | None = None,
    ) -> dict:
        if seq is None:
            seq = self.next_seq()
        self.send_raw(encode_frame(msg_type, body, seq=seq, abi=abi))
        _, env = self.recv()
        return env

    def close(self, timeout: float = 10.0) -> int:
        if self.proc.stdin and not self.proc.stdin.closed:
            try:
                self.proc.stdin.close()
            except OSError:
                pass
        if self.proc.stdout and not self.proc.stdout.closed:
            try:
                self.proc.stdout.close()
            except OSError:
                pass
        stderr_bytes = b""
        if self.proc.stderr and not self.proc.stderr.closed:
            try:
                stderr_bytes = self.proc.stderr.read()
                self.proc.stderr.close()
            except OSError:
                pass
        self.stderr_text = stderr_bytes.decode("utf-8", errors="replace")
        try:
            return self.proc.wait(timeout=timeout)
        except subprocess.TimeoutExpired:
            self.proc.kill()
            return self.proc.wait(timeout=5.0)


def write_folder_plugin(base_dir: pathlib.Path, *, api: str = "5.0.0") -> pathlib.Path:
    """Creates a real PMMP v5 folder plugin using src-namespace-prefix."""
    plugin_dir = base_dir / "DemoFolderPlugin"
    src_dir = plugin_dir / "src"
    src_dir.mkdir(parents=True, exist_ok=True)

    (plugin_dir / "plugin.yml").write_text(
        textwrap.dedent(f"""\
            name: DemoFolderPlugin
            version: 1.2.3
            main: Demo\\Folder\\Main
            api: {api}
            src-namespace-prefix: Demo\\Folder
            author: LivingWorld
            commands:
              greet:
                description: Greet a target
                usage: /greet <name>
                permission: demo.greet
                aliases: [hi, hello]
        """),
        encoding="utf-8",
    )

    (src_dir / "DelayedHelloTask.php").write_text(
        textwrap.dedent("""\
            <?php
            declare(strict_types=1);
            namespace Demo\\Folder;

            use pocketmine\\scheduler\\Task;

            final class DelayedHelloTask extends Task
            {
                public function __construct(private Main $plugin, private string $tag) {}

                public function onRun(): void
                {
                    $this->plugin->getLogger()->info("delayed-task-fired:" . $this->tag);
                    $this->plugin->getServer()->broadcastMessage("TICK_HELLO:" . $this->tag);
                }
            }
        """),
        encoding="utf-8",
    )

    (src_dir / "PulseTask.php").write_text(
        textwrap.dedent("""\
            <?php
            declare(strict_types=1);
            namespace Demo\\Folder;

            use pocketmine\\scheduler\\CancelTaskException;
            use pocketmine\\scheduler\\Task;

            final class PulseTask extends Task
            {
                private int $count = 0;

                public function __construct(private Main $plugin) {}

                public function onRun(): void
                {
                    $this->count++;
                    $this->plugin->getLogger()->info("pulse:" . $this->count);
                    if ($this->count >= 2) {
                        throw new CancelTaskException();
                    }
                }
            }
        """),
        encoding="utf-8",
    )

    (src_dir / "Main.php").write_text(
        textwrap.dedent("""\
            <?php
            declare(strict_types=1);
            namespace Demo\\Folder;

            use pocketmine\\command\\Command;
            use pocketmine\\command\\CommandSender;
            use pocketmine\\event\\Listener;
            use pocketmine\\event\\block\\BlockBreakEvent;
            use pocketmine\\event\\player\\PlayerChatEvent;
            use pocketmine\\event\\player\\PlayerJoinEvent;
            use pocketmine\\plugin\\PluginBase;

            final class Main extends PluginBase implements Listener
            {
                protected function onLoad(): void
                {
                    $this->getLogger()->info("folder-onLoad:" . $this->getName());
                }

                protected function onEnable(): void
                {
                    echo "STRAY_ECHO_FROM_PLUGIN";
                    $dataDir = $this->getDataFolder();
                    if (!is_dir($dataDir)) {
                        mkdir($dataDir, 0777, true);
                    }
                    file_put_contents($dataDir . DIRECTORY_SEPARATOR . "enabled.txt", "ok");
                    $this->getServer()->getPluginManager()->registerEvents($this, $this);
                    $this->getScheduler()->scheduleDelayedTask(new DelayedHelloTask($this, "T2"), 2);
                    $this->getScheduler()->scheduleRepeatingTask(new PulseTask($this), 1);
                    $this->getLogger()->info("folder-onEnable:" . $this->getDescription()->getVersion());
                }

                protected function onDisable(): void
                {
                    $this->getLogger()->info("folder-onDisable");
                }

                public function onJoin(PlayerJoinEvent $event): void
                {
                    $player = $event->getPlayer();
                    $player->sendMessage("Welcome " . $player->getName() . "!");
                    $event->setJoinMessage("[+] " . $player->getName());
                }

                public function onChat(PlayerChatEvent $event): void
                {
                    $msg = $event->getMessage();
                    if (str_contains(strtolower($msg), "badword")) {
                        $event->cancel();
                        $event->getPlayer()->sendMessage("Blocked message");
                        return;
                    }
                    $event->setMessage("[chat] " . $msg);
                }

                public function onBlockBreak(BlockBreakEvent $event): void
                {
                    if ($event->getBlock()->getName() === "minecraft:bedrock") {
                        $event->cancel();
                        $event->getPlayer()->sendMessage("Cannot break bedrock");
                        return;
                    }
                    $event->setDrops(["minecraft:diamond"]);
                    $event->setXpDropAmount(7);
                }

                public function onCommand(CommandSender $sender, Command $command, string $label, array $args): bool
                {
                    if (strtolower($command->getName()) !== "greet") {
                        return false;
                    }
                    $target = $args[0] ?? $sender->getName();
                    $sender->sendMessage("Hello, " . $target . " via /" . $label);
                    return true;
                }
            }
        """),
        encoding="utf-8",
    )
    return plugin_dir


def build_phar_plugin(base_dir: pathlib.Path) -> pathlib.Path:
    """Builds a real PMMP v5 .phar plugin archive using php -d phar.readonly=0."""
    staging = base_dir / "_phar_src"
    ns_dir = staging / "src" / "Demo" / "PharMod"
    ns_dir.mkdir(parents=True, exist_ok=True)

    (staging / "plugin.yml").write_text(
        textwrap.dedent("""\
            name: DemoPharPlugin
            version: 0.9.0
            main: Demo\\PharMod\\PharMain
            api: [5.0.0, 5.12.0]
            commands:
              pharping:
                description: Respond from inside phar
                usage: /pharping [msg]
        """),
        encoding="utf-8",
    )

    (ns_dir / "PharMain.php").write_text(
        textwrap.dedent("""\
            <?php
            declare(strict_types=1);
            namespace Demo\\PharMod;

            use pocketmine\\command\\Command;
            use pocketmine\\command\\CommandSender;
            use pocketmine\\event\\Listener;
            use pocketmine\\event\\player\\PlayerJoinEvent;
            use pocketmine\\plugin\\PluginBase;

            final class PharMain extends PluginBase implements Listener
            {
                protected function onEnable(): void
                {
                    $this->getServer()->getPluginManager()->registerEvents($this, $this);
                    $this->getLogger()->info("phar-enabled");
                }

                protected function onDisable(): void
                {
                    $this->getLogger()->info("phar-disabled");
                }

                public function onJoin(PlayerJoinEvent $event): void
                {
                    $event->getPlayer()->sendMessage("Phar greets " . $event->getPlayer()->getName());
                }

                public function onCommand(CommandSender $sender, Command $command, string $label, array $args): bool
                {
                    $suffix = $args[0] ?? "pong";
                    $sender->sendMessage("phar:" . $suffix);
                    return true;
                }
            }
        """),
        encoding="utf-8",
    )

    phar_path = base_dir / "DemoPharPlugin.phar"
    builder = base_dir / "_build_phar.php"
    builder.write_text(
        textwrap.dedent("""\
            <?php
            declare(strict_types=1);
            $src = $argv[1];
            $out = $argv[2];
            if (file_exists($out)) {
                unlink($out);
            }
            $phar = new Phar($out, 0, basename($out));
            $phar->startBuffering();
            $phar->buildFromDirectory($src);
            $phar->setStub('<?php __HALT_COMPILER();');
            $phar->stopBuffering();
        """),
        encoding="utf-8",
    )
    res = subprocess.run(
        ["php", "-d", "phar.readonly=0", str(builder), str(staging), str(phar_path)],
        capture_output=True,
        text=True,
        check=True,
    )
    if res.returncode != 0 or not phar_path.is_file():
        raise RuntimeError(f"Failed to build phar: {res.stderr}")
    return phar_path


class PmmpHostTests(unittest.TestCase):
    def test_php_lint_clean(self) -> None:
        for script in (SHIMS_SCRIPT, HOST_SCRIPT):
            res = subprocess.run(["php", "-l", str(script)], capture_output=True, text=True)
            self.assertEqual(res.returncode, 0, msg=res.stdout + res.stderr)

    def test_hello_ping_and_binary_framing_safety(self) -> None:
        client = StdioHostClient()
        try:
            hello = client.call("hello", {"client": "unittest"})
            self.assertEqual(hello["abi"], 1)
            self.assertEqual(hello["type"], "hello")
            self.assertEqual(hello["provider"], "lw.pmmp_host")
            body = hello["body"]
            self.assertTrue(body["ok"])
            self.assertEqual(body["runtime"], "php")
            self.assertTrue(body["php_version"].startswith("8.4."), body["php_version"])
            self.assertTrue(body["phar_supported"])
            self.assertEqual(body["max_frame_bytes"], MAX_FRAME_BYTES)

            # Construct a ping payload whose byte length has low byte 0x0a (266 bytes)
            # and includes CR/LF + UTF-8 characters to verify Windows binary-mode safety.
            pad_len = 1
            while True:
                nonce = "halo-🌍\r\n" + ("x" * pad_len)
                raw = encode_frame("ping", {"nonce": nonce}, seq=42)
                if (len(raw) - 4) % 256 == 0x0A:
                    break
                pad_len += 1
            self.assertEqual(raw[0], 0x0A)
            client.send_raw(raw)
            _, pong = client.recv()
            self.assertEqual(pong["type"], "pong")
            self.assertEqual(pong["seq"], 42)
            self.assertEqual(pong["body"]["nonce"], nonce)

            shut = client.call("shutdown", {})
            self.assertEqual(shut["type"], "shutdown_result")
            self.assertTrue(shut["body"]["shutting_down"])
        finally:
            rc = client.close()
        self.assertEqual(rc, 0, msg=client.stderr_text)

    def test_folder_and_phar_plugins_full_lifecycle(self) -> None:
        with tempfile.TemporaryDirectory(prefix="lw_pmmp_test_") as tmp:
            tmp_path = pathlib.Path(tmp)
            folder_dir = write_folder_plugin(tmp_path)
            phar_path = build_phar_plugin(tmp_path)

            client = StdioHostClient()
            try:
                # Load folder plugin
                r_load = client.call("load_plugin", {"path": str(folder_dir)})
                self.assertEqual(r_load["type"], "load_plugin_result", r_load)
                info = r_load["body"]["plugin"]
                self.assertEqual(info["name"], "DemoFolderPlugin")
                self.assertEqual(info["version"], "1.2.3")
                log_msgs = [x["message"] for x in r_load["body"]["logs"]]
                self.assertIn("folder-onLoad:DemoFolderPlugin", log_msgs)
                self.assertIn("folder-onEnable:1.2.3", log_msgs)
                self.assertTrue((pathlib.Path(info["data_folder"]) / "enabled.txt").is_file())

                # Load .phar plugin alongside folder plugin
                r_phar = client.call("load_plugin", {"path": str(phar_path)})
                self.assertEqual(r_phar["type"], "load_plugin_result", r_phar)
                self.assertEqual(r_phar["body"]["plugin"]["name"], "DemoPharPlugin")
                self.assertIn("phar-enabled", [x["message"] for x in r_phar["body"]["logs"]])

                # list_plugins
                r_list = client.call("list_plugins", {})
                self.assertEqual(r_list["type"], "list_plugins_result")
                self.assertEqual(r_list["body"]["count"], 2)
                names = {p["name"] for p in r_list["body"]["plugins"]}
                self.assertEqual(names, {"DemoFolderPlugin", "DemoPharPlugin"})

                # PlayerJoinEvent hits both folder and phar listeners
                r_join = client.call("dispatch_event", {"event": "player_join", "player": "Steve"})
                self.assertEqual(r_join["type"], "dispatch_event_result")
                self.assertFalse(r_join["body"]["cancelled"])
                self.assertEqual(r_join["body"]["join_message"], "[+] Steve")
                sent = [m["message"] for m in r_join["body"]["messages"]]
                self.assertIn("Welcome Steve!", sent)
                self.assertIn("Phar greets Steve", sent)

                # PlayerChatEvent normal + cancelled
                r_ok_chat = client.call(
                    "dispatch_event",
                    {"event": "player_chat", "data": {"player": "Steve", "message": "hi all"}},
                )
                self.assertFalse(r_ok_chat["body"]["cancelled"])
                self.assertEqual(r_ok_chat["body"]["message"], "[chat] hi all")

                r_bad_chat = client.call(
                    "dispatch_event",
                    {"event": "player_chat", "player": "Steve", "message": "this has BADWORD!"},
                )
                self.assertTrue(r_bad_chat["body"]["cancelled"])
                self.assertIn("Blocked message", [m["message"] for m in r_bad_chat["body"]["messages"]])

                # BlockBreakEvent normal + cancelled
                r_brk_ok = client.call(
                    "dispatch_event",
                    {"event": "block_break", "player": "Steve", "block": "minecraft:stone", "x": 1, "y": 64, "z": -2},
                )
                self.assertFalse(r_brk_ok["body"]["cancelled"])
                self.assertEqual(r_brk_ok["body"]["drops"], ["minecraft:diamond"])
                self.assertEqual(r_brk_ok["body"]["xp_drops"], 7)

                r_brk_bad = client.call(
                    "dispatch_event",
                    {"event": "block_break", "player": "Steve", "block": "minecraft:bedrock"},
                )
                self.assertTrue(r_brk_bad["body"]["cancelled"])

                # Commands: granted, alias, missing permission, explicit deny over op, phar command
                r_cmd = client.call(
                    "dispatch_command",
                    {"command": "/greet Alex", "sender": "Steve", "permissions": ["demo.greet"]},
                )
                self.assertEqual(r_cmd["type"], "dispatch_command_result")
                self.assertTrue(r_cmd["body"]["handled"])
                self.assertEqual(r_cmd["body"]["messages"][0]["message"], "Hello, Alex via /greet")

                r_alias = client.call(
                    "dispatch_command",
                    {"command": "hi", "args": ["World"], "sender": "CONSOLE"},
                )
                self.assertEqual(r_alias["body"]["messages"][0]["message"], "Hello, World via /hi")

                r_denied = client.call(
                    "dispatch_command",
                    {"command": "greet Alex", "sender": "Guest", "permissions": []},
                )
                self.assertEqual(r_denied["type"], "error")
                self.assertEqual(r_denied["body"]["code"], "permission_denied")

                r_op_deny = client.call(
                    "dispatch_command",
                    {"command": "greet Alex", "sender": "Admin", "is_op": True, "permissions": ["-demo.greet"]},
                )
                self.assertEqual(r_op_deny["type"], "error")
                self.assertEqual(r_op_deny["body"]["code"], "permission_denied")

                r_pcmd = client.call(
                    "dispatch_command",
                    {"command": "/pharping ok42", "sender": "Steve"},
                )
                self.assertEqual(r_pcmd["type"], "dispatch_command_result")
                self.assertEqual(r_pcmd["body"]["messages"][0]["message"], "phar:ok42")

                # Scheduler: 2-tick delayed task must NOT fire on tick 1, MUST fire on tick 2.
                # Repeating PulseTask fires on ticks 1 and 2, then self-cancels via CancelTaskException.
                t1 = client.call("tick", {"steps": 1})
                self.assertEqual(t1["body"]["tick"], 1)
                t1_logs = [x["message"] for x in t1["body"]["logs"]]
                self.assertNotIn("delayed-task-fired:T2", t1_logs)
                self.assertIn("pulse:1", t1_logs)
                self.assertEqual(t1["body"]["broadcasts"], [])

                t2 = client.call("tick", {"steps": 1})
                self.assertEqual(t2["body"]["tick"], 2)
                t2_logs = [x["message"] for x in t2["body"]["logs"]]
                self.assertIn("delayed-task-fired:T2", t2_logs)
                self.assertIn("pulse:2", t2_logs)
                self.assertIn("TICK_HELLO:T2", t2["body"]["broadcasts"])

                t3 = client.call("tick", {"steps": 1})
                self.assertEqual(t3["body"]["tasks_run_count"], 0)
                self.assertEqual(t3["body"]["pending_tasks"], 0)

                # Unload folder plugin; verify listener/command removed
                r_un = client.call("unload_plugin", {"name": "DemoFolderPlugin"})
                self.assertEqual(r_un["type"], "unload_plugin_result")
                self.assertTrue(r_un["body"]["unloaded"])
                self.assertIn("folder-onDisable", [x["message"] for x in r_un["body"]["logs"]])

                r_gone = client.call("dispatch_command", {"command": "greet Alex", "sender": "CONSOLE"})
                self.assertEqual(r_gone["type"], "error")
                self.assertEqual(r_gone["body"]["code"], "unknown_command")

                # Shutdown unloads remaining DemoPharPlugin cleanly
                r_shut = client.call("shutdown", {})
                self.assertEqual(r_shut["type"], "shutdown_result")
                self.assertIn("phar-disabled", [x["message"] for x in r_shut["body"]["logs"]])
            finally:
                rc = client.close()

            self.assertEqual(rc, 0, msg=client.stderr_text)
            self.assertIn("STRAY_ECHO_FROM_PLUGIN", client.stderr_text)

    def test_plugin_validation_errors(self) -> None:
        with tempfile.TemporaryDirectory(prefix="lw_pmmp_err_") as tmp:
            bad_api_dir = write_folder_plugin(pathlib.Path(tmp), api="4.0.0")
            client = StdioHostClient()
            try:
                r1 = client.call("load_plugin", {"path": str(bad_api_dir)})
                self.assertEqual(r1["type"], "error")
                self.assertEqual(r1["body"]["code"], "plugin_error")

                r2 = client.call("load_plugin", {"path": str(pathlib.Path(tmp) / "does_not_exist")})
                self.assertEqual(r2["type"], "error")
                self.assertEqual(r2["body"]["code"], "plugin_error")

                client.call("shutdown", {})
            finally:
                rc = client.close()
            self.assertEqual(rc, 0)

    def test_frame_error_handling(self) -> None:
        # Recoverable frame errors keep stream alive
        client = StdioHostClient()
        try:
            # len == 0
            client.send_raw(struct.pack("<I", 0))
            _, e0 = client.recv()
            self.assertEqual(e0["type"], "error")
            self.assertEqual(e0["body"]["code"], "invalid_frame_length")
            self.assertFalse(e0["body"]["fatal"])

            # trailing newline inside length prefix
            nl_payload = b'{"abi":1,"type":"ping","seq":2,"body":{}}\n'
            client.send_raw(struct.pack("<I", len(nl_payload)) + nl_payload)
            _, enl = client.recv()
            self.assertEqual(enl["type"], "error")
            self.assertEqual(enl["body"]["code"], "trailing_newline")

            # malformed JSON
            bad_json = b"{not-json"
            client.send_raw(struct.pack("<I", len(bad_json)) + bad_json)
            _, ej = client.recv()
            self.assertEqual(ej["type"], "error")
            self.assertEqual(ej["body"]["code"], "malformed_json")

            # wrong ABI
            e_abi = client.call("ping", {}, abi=2, seq=77)
            self.assertEqual(e_abi["type"], "error")
            self.assertEqual(e_abi["body"]["code"], "invalid_abi")
            self.assertEqual(e_abi["seq"], 77)

            # unknown message type
            e_unk = client.call("no_such_rpc", {}, seq=78)
            self.assertEqual(e_unk["type"], "error")
            self.assertEqual(e_unk["body"]["code"], "unknown_message_type")

            # stream still healthy
            pong = client.call("ping", {"nonce": "alive"}, seq=79)
            self.assertEqual(pong["type"], "pong")
            self.assertEqual(pong["body"]["nonce"], "alive")

            client.call("shutdown", {})
        finally:
            rc = client.close()
        self.assertEqual(rc, 0)

        # Fatal: len > 16384
        c_big = StdioHostClient()
        try:
            c_big.send_raw(struct.pack("<I", MAX_FRAME_BYTES + 1))
            _, e_big = c_big.recv()
            self.assertEqual(e_big["type"], "error")
            self.assertEqual(e_big["body"]["code"], "frame_too_large")
            self.assertTrue(e_big["body"]["fatal"])
        finally:
            rc_big = c_big.close()
        self.assertEqual(rc_big, 1)

        # Fatal: truncated body
        c_trunc = StdioHostClient()
        try:
            c_trunc.send_raw(struct.pack("<I", 50) + b'{"abi":1}')
            assert c_trunc.proc.stdin is not None
            c_trunc.proc.stdin.close()
            _, e_trunc = c_trunc.recv()
            self.assertEqual(e_trunc["type"], "error")
            self.assertEqual(e_trunc["body"]["code"], "truncated_frame")
            self.assertTrue(e_trunc["body"]["fatal"])
        finally:
            rc_trunc = c_trunc.close()
        self.assertEqual(rc_trunc, 1)

    def test_tcp_mode_once(self) -> None:
        proc = subprocess.Popen(
            ["php", str(HOST_SCRIPT), "--tcp", "127.0.0.1:0", "--once"],
            stdin=subprocess.DEVNULL,
            stdout=subprocess.PIPE,
            stderr=subprocess.PIPE,
            text=True,
        )
        try:
            assert proc.stderr is not None
            line = proc.stderr.readline().strip()
            self.assertTrue(line.startswith("LISTENING "), f"Unexpected stderr line: {line!r}")
            host_port = line.split(" ", 1)[1]
            host, port_s = host_port.rsplit(":", 1)
            with socket.create_connection((host, int(port_s)), timeout=5.0) as sock:
                sock.settimeout(5.0)
                sock.sendall(encode_frame("hello", {"client": "tcp-test"}, seq=1))
                _, h = read_frame_sock(sock)
                self.assertEqual(h["type"], "hello")
                self.assertEqual(h["provider"], "lw.pmmp_host")

                sock.sendall(encode_frame("ping", {"nonce": 99}, seq=2))
                _, p = read_frame_sock(sock)
                self.assertEqual(p["type"], "pong")
                self.assertEqual(p["body"]["nonce"], 99)

                sock.sendall(encode_frame("shutdown", {}, seq=3))
                _, s = read_frame_sock(sock)
                self.assertEqual(s["type"], "shutdown_result")
            rc = proc.wait(timeout=10.0)
            self.assertEqual(rc, 0)
        finally:
            if proc.poll() is None:
                proc.kill()
                proc.wait(timeout=5.0)
            for stream in (proc.stdout, proc.stderr):
                if stream and not stream.closed:
                    stream.close()

    def test_no_binary_artifacts_in_host_dir(self) -> None:
        forbidden = {".phar", ".exe", ".dll", ".bin"}
        found = [
            p.name
            for p in HOST_DIR.rglob("*")
            if p.is_file() and p.suffix.lower() in forbidden
        ]
        self.assertEqual(found, [], f"Forbidden binary artifacts in {HOST_DIR}: {found}")


if __name__ == "__main__":
    unittest.main()
