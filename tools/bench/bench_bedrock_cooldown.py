"""Compare active cooldown traffic using one headless Bedrock client per run."""
import argparse
from dataclasses import asdict
import json
from pathlib import Path
import subprocess
import sys
import tempfile
import time

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / 'difftest'))
from bedrock_cooldown_fixture import (
    BOSS_PACK_NAME, BOSS_PACK_UUID, BOSS_PACK_VERSION, CaptureBot, offer, spawn,
    PACK_NAME, PACK_UUID, PK_BOSS_EVENT, PK_TEXT, SET_TITLE,
)
from bedrock_bot import decode_boss_event, decode_string, decode_zigzag32, encode_varuint32
from bench_mspt import EXECUTION_SLOTS, build_provenance, parse_tick, summarize_mspt


def format_markdown_summary(result: dict) -> str:
    lines = [
        "### Bedrock Cooldown Benchmark Summary",
        "",
        "| Metric | Value |",
        "|---|---|",
        f"| Ticks (warmup excluded) | {result['ticks']} (warmup={result['warmup_ticks']}) |",
        f"| MSPT mean / stdev / IQR (ms) | {result['mspt_mean']} / {result['mspt_stdev']} / {result['mspt_iqr']} (CV={result['mspt_cv']}) |",
        f"| MSPT min / p50 / p95 / p99 / max (ms) | {result['mspt_min']} / {result['mspt_p50']} / {result['mspt_p95']} / {result['mspt_p99']} / {result['mspt_max']} |",
        f"| Attacks (starts / clears / markers) | {result['starts']} / {result['clears']} / {result['marker_packets']} |",
    ]
    return "\n".join(lines)


def run(binary, archive_path, version, out, port, ticks, boss=False,
        warmup_ticks=40, execution_slot='exclusive'):
    out.mkdir(parents=True, exist_ok=True)
    archive = archive_path.read_bytes() if archive_path is not None else b''
    log_path = out / 'server.log'
    with tempfile.TemporaryDirectory(dir=out, prefix='server-') as temp:
        work = Path(temp)
        (work / 'config').mkdir()
        (work / 'packs').mkdir()
        if archive:
            pack_name = BOSS_PACK_NAME if boss else PACK_NAME
            (work / 'packs' / pack_name).write_bytes(archive)
        (work / 'config/config.yml').write_text(
            'world:\n  type: superflat\n  seed: 12345\n  persistence: false\n'
            f'java:\n  bind: 127.0.0.1\n  port: {port+1}\n  skinSource: none\n  onlineMode: false\n'
            f'bedrock:\n  bind: 127.0.0.1\n  port: {port}\n  authDisabled: true\n', encoding='utf-8')
        with log_path.open('wb') as log:
            proc = subprocess.Popen([str(binary.resolve()), '--no-tui', '--bench-metrics', '--ticks', str(ticks + warmup_ticks + 400)],
                                    cwd=work, stdout=log, stderr=subprocess.STDOUT)
            bot = CaptureBot(port, 'HUDBench')
            try:
                time.sleep(0.6)
                expected_uuid = BOSS_PACK_UUID if boss else PACK_UUID
                offer(bot, archive, version, expected_uuid=expected_uuid)
                spawn(bot, bool(archive), version, expected_uuid=expected_uuid)
                bot.pump(2)
                def samples():
                    return [s for line in log_path.read_text(encoding='utf-8', errors='replace').splitlines()
                            if (s := parse_tick(line)) is not None]
                spawn_tick = samples()[-1].tick
                warmup_target = spawn_tick + max(0, warmup_ticks)
                warmup_deadline = time.monotonic() + max(5.0, warmup_ticks * 0.1 + 2.0)
                while samples()[-1].tick < warmup_target and time.monotonic() < warmup_deadline:
                    assert proc.poll() is None
                    bot.pump(0.01)
                bot.capture.clear()
                initial = samples()[-1]
                assert initial.online == 1
                sent = []
                for offset in range(0, ticks, 10):
                    target = initial.tick + offset
                    deadline = time.monotonic() + 2
                    while samples()[-1].tick < target and time.monotonic() < deadline:
                        bot.pump(0.005)
                    assert samples()[-1].tick == target, ('late dispatch', target)
                    if boss:
                        bot.send_game_packet(0x2C, b'\x01' + encode_varuint32(1) + b'\x00\x00')
                    else:
                        bot.attack_entity(100000)
                    sent.append(offset)
                while samples()[-1].tick < initial.tick + ticks:
                    assert proc.poll() is None
                    bot.pump(0.005)
                bot.pump(0.4)
                measured = [s for s in samples() if initial.tick < s.tick <= initial.tick+ticks]
                if not archive:
                    markers = []
                    starts = 0
                    clears = 0
                elif boss:
                    events = [decode_boss_event(body) for body in bot.capture.get(PK_BOSS_EVENT, [])]
                    markers = [f"{e['event_type']}:{e['title']}" for e in events]
                    starts = sum(1 for e in events if e['event_type'] == 0)
                    clears = sum(1 for e in events if e['event_type'] == 2)
                    assert starts == clears == len(sent), (starts, clears, len(sent))
                elif version == '1.0.4':
                    markers = []
                    for body in bot.capture.get(SET_TITLE, []):
                        kind, pos = decode_zigzag32(body, 0)
                        if kind == 4:
                            markers.append(decode_string(body, pos)[0])
                    starts = markers.count(chr(0xe000))
                    clears = markers.count('')
                    assert starts == clears == len(sent), (starts, clears, len(sent))
                else:
                    markers = [decode_string(body, 3)[0] for body in bot.capture.get(PK_TEXT, [])
                               if body[:3] == b'\x00\x00\x05']
                    starts = markers.count('LWCD:00')
                    clears = markers.count('LWCD:off')
                    assert starts == clears == len(sent), (starts, clears, len(sent))
                result = dict(summarize_mspt(measured, initial, ticks, 1),
                              provenance=build_provenance('livingworld', binary=str(binary), execution_slot=execution_slot),
                              warmup_ticks=warmup_ticks,
                              offered_attack_offsets=sent, starts=starts, clears=clears,
                              marker_packets=len(markers), samples=[asdict(s) for s in measured])
            finally:
                bot.close()
                if proc.poll() is None:
                    proc.terminate()
                proc.wait(timeout=10)
    (out / 'summary.json').write_text(json.dumps(result, indent=2), encoding='utf-8')
    return {k: v for k, v in result.items() if k not in ('samples', 'offered_attack_offsets')}


def main():
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument('--binary', type=Path, required=True)
    p.add_argument('--pack', type=Path, default=None)
    p.add_argument('--version', default=BOSS_PACK_VERSION)
    p.add_argument('--out', type=Path, required=True)
    p.add_argument('--port', type=int, default=39680)
    p.add_argument('--ticks', type=int, default=200)
    p.add_argument('--warmup-ticks', type=int, default=40)
    p.add_argument('--execution-slot', choices=EXECUTION_SLOTS, default='exclusive')
    p.add_argument('--markdown', action='store_true')
    p.add_argument('--boss', action='store_true')
    p.add_argument('--no-pack', action='store_true')
    a = p.parse_args()
    assert a.ticks >= 200 and a.ticks % 10 == 0 and a.warmup_ticks >= 0
    if a.no_pack:
        pack_path = None
    elif a.pack is not None:
        pack_path = a.pack
    elif a.boss:
        pack_path = Path('.cache/bedrock-cooldown-boss') / BOSS_PACK_NAME
    else:
        raise SystemExit('--pack or --boss or --no-pack is required')
    res = run(a.binary, pack_path, a.version, a.out, a.port, a.ticks, boss=a.boss,
              warmup_ticks=a.warmup_ticks, execution_slot=a.execution_slot)
    if a.markdown:
        print(format_markdown_summary(res))
    else:
        print(json.dumps(res, indent=2))


if __name__ == '__main__':
    main()
