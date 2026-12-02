#!/usr/bin/env python3
"""Unit tests for tools/difftest/sctp_loss_harness.py (W13-BS05)."""
from __future__ import annotations

import contextlib
import io
import json
import sys
import tempfile
import unittest
from pathlib import Path

DIFF_DIR = Path(__file__).resolve().parent
if str(DIFF_DIR) not in sys.path:
    sys.path.insert(0, str(DIFF_DIR))

import sctp_loss_harness as h


class TestSctpWireCodec(unittest.TestCase):
    def test_crc32c_known_vector_and_packet_validation(self) -> None:
        # RFC 4960 / Castagnoli CRC-32C check value for ASCII "123456789"
        self.assertEqual(h.sctp_crc32c(b"123456789"), 0xE3069283)

        pkt = h.build_sctp_packet(
            5000,
            5000,
            0xAABBCCDD,
            [h.encode_simple_chunk(h.SCTP_CHUNK_COOKIE_ACK)],
        )
        self.assertTrue(h.verify_sctp_crc32c(pkt))

        corrupted = bytearray(pkt)
        corrupted[-1] ^= 0x01
        self.assertFalse(h.verify_sctp_crc32c(bytes(corrupted)))
        self.assertFalse(h.verify_sctp_crc32c(pkt[:8]))

    def test_tsn_serial_arithmetic_wraparound(self) -> None:
        self.assertEqual(h.tsn_inc(0xFFFFFFFF, 1), 0)
        self.assertTrue(h.tsn_after(0, 0xFFFFFFFF))
        self.assertFalse(h.tsn_after(0xFFFFFFFF, 0))
        self.assertFalse(h.tsn_after(42, 42))
        self.assertEqual(h.tsn_diff(1, 0xFFFFFFFF), 2)
        self.assertEqual(h.tsn_diff(0xFFFFFFFF, 1), -2)

    def test_data_sack_heartbeat_init_forward_tsn_roundtrip(self) -> None:
        data_raw = h.encode_nethernet_data_chunk(
            tsn=100,
            stream_id=0,
            ssn=7,
            segments_remaining=2,
            segment=b"hello-bedrock",
            flags=h.SCTP_DATA_FLAG_BE,
        )
        sack_raw = h.encode_sack_chunk(
            cum_tsn_ack=99,
            a_rwnd=h.SCTP_A_RWND,
            gap_ack_blocks=[(2, 4), (7, 7)],
            dup_tsns=[98, 99],
        )
        hb_raw = h.encode_heartbeat_chunk(b"hb-ping-1234", is_ack=False)
        init_ack_raw = h.encode_init_chunk(
            initiate_tag=0x12345678,
            initial_tsn=0x0000ABCD,
            is_ack=True,
            params=[
                (h.SCTP_PARAM_STATE_COOKIE, b"\xDE\xAD\xBE\xEF"),
                (h.SCTP_PARAM_FORWARD_TSN_SUPPORT, b""),
            ],
        )
        ftsn_raw = h.encode_forward_tsn_chunk(105, streams=[(0, 9), (1, 3)])

        pkt_bytes = h.build_sctp_packet(
            5000,
            5001,
            0xCAFEBABE,
            [data_raw, sack_raw, hb_raw, init_ack_raw, ftsn_raw],
        )
        parsed = h.parse_sctp_packet(pkt_bytes)
        self.assertTrue(parsed.crc_valid)
        self.assertFalse(parsed.truncated)
        self.assertEqual(parsed.src_port, 5000)
        self.assertEqual(parsed.dst_port, 5001)
        self.assertEqual(parsed.vtag, 0xCAFEBABE)
        self.assertEqual(len(parsed.chunks), 5)

        d = h.decode_data_chunk(parsed.chunks[0])
        self.assertEqual(d.tsn, 100)
        self.assertEqual(d.stream_id, 0)
        self.assertEqual(d.ssn, 7)
        self.assertEqual(d.ppid, h.SCTP_PPID_BINARY)
        self.assertEqual(d.nethernet_segments_remaining, 2)
        self.assertEqual(d.payload[1:], b"hello-bedrock")
        self.assertTrue(d.is_begin and d.is_end and not d.is_unordered)

        s = h.decode_sack_chunk(parsed.chunks[1])
        self.assertEqual(s.cum_tsn_ack, 99)
        self.assertEqual(s.gap_ack_blocks, ((2, 4), (7, 7)))
        self.assertEqual(s.dup_tsns, (98, 99))
        self.assertEqual(s.acked_tsns_from_gaps(), [101, 102, 103, 106])

        hb = h.decode_heartbeat_chunk(parsed.chunks[2])
        self.assertFalse(hb.is_ack)
        self.assertEqual(hb.info, b"hb-ping-1234")

        ini = h.decode_init_chunk(parsed.chunks[3])
        self.assertTrue(ini.is_ack)
        self.assertEqual(ini.initiate_tag, 0x12345678)
        self.assertEqual(ini.initial_tsn, 0x0000ABCD)
        self.assertEqual(
            [pt for pt, _ in ini.params],
            [h.SCTP_PARAM_STATE_COOKIE, h.SCTP_PARAM_FORWARD_TSN_SUPPORT],
        )

        ft = h.decode_forward_tsn_chunk(parsed.chunks[4])
        self.assertEqual(ft.new_cum_tsn, 105)
        self.assertEqual(ft.streams, ((0, 9), (1, 3)))

        view = h.inspect_packet(pkt_bytes)
        self.assertTrue(view["crc_valid"])
        self.assertEqual(
            [c["name"] for c in view["chunks"]],
            ["DATA", "SACK", "HEARTBEAT", "INIT-ACK", "FORWARD-TSN"],
        )

    def test_gap_ack_block_computation_including_wraparound(self) -> None:
        self.assertEqual(h.compute_gap_ack_blocks(10, set()), ())
        self.assertEqual(
            h.compute_gap_ack_blocks(10, {12, 13, 14, 17, 18}),
            ((2, 4), (7, 8)),
        )
        # Wraparound across 0xFFFFFFFF -> 0
        self.assertEqual(
            h.compute_gap_ack_blocks(0xFFFFFFFE, {0, 1, 3}),
            ((2, 3), (5, 5)),
        )


class TestImpairedChannel(unittest.TestCase):
    def test_validation_rejects_invalid_params(self) -> None:
        with self.assertRaises(ValueError):
            h.ImpairedChannel(h.ChannelConfig(loss_rate=-0.1))
        with self.assertRaises(ValueError):
            h.ImpairedChannel(h.ChannelConfig(reorder_rate=1.5))
        with self.assertRaises(ValueError):
            h.ImpairedChannel(h.ChannelConfig(mtu_bytes=-1))

    def test_mtu_truncation_breaks_crc_and_flags_truncated(self) -> None:
        chan = h.ImpairedChannel(h.ChannelConfig(seed=1, mtu_bytes=20))
        pkt = h.build_sctp_packet(
            5000,
            5000,
            0x1234,
            [h.encode_nethernet_data_chunk(1, 0, 0, 0, b"A" * 64)],
        )
        self.assertGreater(len(pkt), 20)
        self.assertTrue(chan.send(0, "c2s", pkt))
        self.assertEqual(chan.truncated, 1)
        ready = chan.pop_ready(100)
        self.assertEqual(len(ready), 1)
        _, wire = ready[0]
        self.assertEqual(len(wire), 20)
        parsed = h.parse_sctp_packet(wire)
        self.assertFalse(parsed.crc_valid)
        self.assertTrue(parsed.truncated)

    def test_gilbert_elliott_burst_loss_is_deterministic(self) -> None:
        cfg = h.ChannelConfig(seed=99, burst_prob=0.25, ge_p_bad_to_good=0.25, ge_loss_bad=0.95)
        c1 = h.ImpairedChannel(cfg)
        c2 = h.ImpairedChannel(cfg)
        pkt = h.build_sctp_packet(5000, 5000, 1, [h.encode_simple_chunk(h.SCTP_CHUNK_COOKIE_ACK)])
        seq1 = [c1.send(i, "c2s", pkt) for i in range(80)]
        seq2 = [c2.send(i, "c2s", pkt) for i in range(80)]
        self.assertEqual(seq1, seq2)
        self.assertGreater(c1.dropped_burst, 0)
        self.assertEqual(c1.dropped_independent, 0)


class TestSimulationRunnerAndCli(unittest.TestCase):
    def test_clean_channel_delivers_all_without_retransmits(self) -> None:
        metrics = h.run_simulation(
            h.SimulationConfig(
                packets=40,
                payload_bytes=64,
                heartbeat_interval_ms=200,
                channel=h.ChannelConfig(seed=10),
            )
        )
        self.assertTrue(metrics.handshake_completed)
        self.assertEqual(metrics.packets_delivered, 40)
        self.assertEqual(metrics.delivery_rate, 1.0)
        self.assertEqual(metrics.retransmissions, 0)
        self.assertEqual(metrics.sack_gap_reports, 0)
        self.assertEqual(metrics.max_reorder_depth, 0)
        self.assertEqual(metrics.crc_failures, 0)
        self.assertGreaterEqual(metrics.heartbeats_sent, 1)
        self.assertEqual(metrics.heartbeat_acks_received, metrics.heartbeats_sent)

    def test_seeded_determinism_under_combined_impairments(self) -> None:
        cfg = h.SimulationConfig(
            packets=60,
            payload_bytes=96,
            channel=h.ChannelConfig(
                seed=2026,
                loss_rate=0.08,
                burst_prob=0.06,
                reorder_rate=0.25,
                dup_rate=0.10,
            ),
        )
        m1 = h.run_simulation(cfg)
        m2 = h.run_simulation(cfg)
        self.assertEqual(m1.to_dict(), m2.to_dict())
        self.assertTrue(m1.handshake_completed)
        self.assertEqual(m1.packets_delivered, 60)
        self.assertGreater(m1.retransmissions, 0)
        self.assertGreater(m1.channel_dropped_independent, 0)
        self.assertGreater(m1.channel_dropped_burst, 0)
        self.assertGreater(m1.channel_reordered, 0)
        self.assertGreater(m1.channel_duplicated, 0)

    def test_reorder_triggers_ooo_and_sack_gaps(self) -> None:
        metrics = h.run_simulation(
            h.SimulationConfig(
                packets=50,
                channel=h.ChannelConfig(seed=77, reorder_rate=0.6, max_jitter_ms=80),
            )
        )
        self.assertEqual(metrics.packets_delivered, 50)
        self.assertGreater(metrics.out_of_order_arrivals, 0)
        self.assertGreaterEqual(metrics.max_reorder_depth, 1)
        self.assertGreater(metrics.sack_gap_reports, 0)
        self.assertGreaterEqual(metrics.max_sack_gap_blocks, 1)

    def test_duplication_counted_without_inflating_delivery(self) -> None:
        metrics = h.run_simulation(
            h.SimulationConfig(
                packets=30,
                channel=h.ChannelConfig(seed=55, dup_rate=0.4),
            )
        )
        self.assertEqual(metrics.packets_delivered, 30)
        self.assertGreater(metrics.channel_duplicated, 0)
        self.assertGreater(metrics.duplicate_tsns_received, 0)

    def test_mtu_truncation_causes_crc_failures_for_oversized_data(self) -> None:
        # INIT/COOKIE-ECHO/COOKIE-ACK are <= 44 bytes; 128-byte DATA packets are 157+ bytes.
        metrics = h.run_simulation(
            h.SimulationConfig(
                packets=5,
                payload_bytes=128,
                max_sim_ms=1500,
                channel=h.ChannelConfig(seed=13, mtu_bytes=64),
            )
        )
        self.assertTrue(metrics.handshake_completed)
        self.assertGreater(metrics.channel_truncated, 0)
        self.assertGreater(metrics.crc_failures, 0)
        self.assertEqual(metrics.packets_delivered, 0)

    def test_cli_json_and_out_file(self) -> None:
        buf = io.StringIO()
        with tempfile.TemporaryDirectory(prefix="lw_sctp_harness_") as td:
            out_path = Path(td) / "report.json"
            with contextlib.redirect_stdout(buf):
                rc = h.main(
                    [
                        "--seed",
                        "42",
                        "--loss",
                        "0.05",
                        "--reorder",
                        "0.15",
                        "--burst",
                        "0.03",
                        "--packets",
                        "35",
                        "--json",
                        "--out",
                        str(out_path),
                    ]
                )
            self.assertEqual(rc, 0)
            stdout_data = json.loads(buf.getvalue())
            file_data = json.loads(out_path.read_text(encoding="utf-8"))
            self.assertEqual(stdout_data, file_data)
            self.assertEqual(stdout_data["seed"], 42)
            self.assertEqual(stdout_data["packets_requested"], 35)
            self.assertEqual(stdout_data["packets_delivered"], 35)
            self.assertEqual(stdout_data["delivery_rate"], 1.0)


if __name__ == "__main__":
    unittest.main()
