#!/usr/bin/env python3
"""Unit and CLI integration tests for tools/cli/bug_db.py."""

from __future__ import annotations

import copy
import json
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

CLI_DIR = Path(__file__).resolve().parent
REPO_ROOT = CLI_DIR.parent.parent
BUG_DB_SCRIPT = CLI_DIR / "bug_db.py"
REAL_DB_PATH = REPO_ROOT / "docs" / "work" / "bugs.json"

if str(CLI_DIR) not in sys.path:
    sys.path.insert(0, str(CLI_DIR))

import bug_db  # noqa: E402


def _make_record(
    bug_id: str = "BH-R1-901",
    *,
    severity: str = "P2",
    status: str = "discovered",
    repro_sig: str | None = None,
    root_sig: str | None = None,
    **overrides: object,
) -> dict:
    rec: dict = {
        "bug_id": bug_id,
        "title": f"Sample issue {bug_id}",
        "squad": "SQ01",
        "source_ref": "TEST-REF-01",
        "discovery_agent": "SQ01-001",
        "discovery_round": 1,
        "severity": severity,
        "affected_module": "protocol.java.handshake",
        "source_locations": ["src/protocol/java/handshake.goose:10"],
        "reproduction_steps": ["Connect test client", "Observe packet"],
        "expected_behavior": "Expected deterministic packet",
        "observed_behavior": "Observed missing packet",
        "root_cause": None,
        "fix_commit": None,
        "regression_test_location": None,
        "verification_agent": None,
        "verification_evidence": None,
        "status": status,
        "repro_signature": repro_sig or f"repro::{bug_id.lower()}",
        "root_cause_signature": root_sig or f"rc::{bug_id.lower()}",
    }
    rec.update(overrides)
    return rec


def _make_db(
    *,
    confirmed: list[dict] | None = None,
    suspected: list[dict] | None = None,
    hypotheses: list[dict] | None = None,
    round_num: int = 1,
) -> dict:
    return {
        "schema_version": bug_db.SCHEMA_VERSION,
        "campaign": {
            "round": round_num,
            "last_updated_utc": "2026-12-07T00:00:00Z",
            "baseline_commit": "3fee7e9",
            "targets": {
                "java": "26.3 (Protocol 777)",
                "bedrock": "1.26.66 (Protocol 2225)",
            },
        },
        "confirmed": confirmed if confirmed is not None else [],
        "suspected": suspected if suspected is not None else [],
        "hypotheses": hypotheses if hypotheses is not None else [],
    }


def _run_cli(*args: str) -> subprocess.CompletedProcess[str]:
    return subprocess.run(
        [sys.executable, "-X", "utf8", str(BUG_DB_SCRIPT), *args],
        capture_output=True,
        text=True,
        encoding="utf-8",
        check=False,
    )


class TestBugDbSchemaValidation(unittest.TestCase):
    def test_valid_minimal_db_passes(self) -> None:
        db = _make_db(
            confirmed=[_make_record("BH-R1-901", status="reproduced")],
            suspected=[_make_record("BH-R1-902", status="triaged")],
            hypotheses=[_make_record("BH-R1-903", status="discovered")],
        )
        res = bug_db.validate_db(db, check_dedup=True)
        self.assertTrue(res.ok, msg=[str(e) for e in res.errors])
        self.assertEqual(res.total_records, 3)

    def test_missing_each_required_record_field_fails(self) -> None:
        self.assertEqual(len(bug_db.MANDATORY_RECORD_FIELDS), 15)
        self.assertEqual(len(bug_db.DEDUP_SIGNATURE_FIELDS), 2)
        self.assertEqual(len(bug_db.REQUIRED_RECORD_FIELDS), 17)
        base = _make_record("BH-R1-910", status="discovered")
        for field_name in bug_db.REQUIRED_RECORD_FIELDS:
            with self.subTest(missing_field=field_name):
                broken = copy.deepcopy(base)
                del broken[field_name]
                res = bug_db.validate_db(_make_db(confirmed=[broken]))
                self.assertFalse(res.ok)
                self.assertTrue(
                    any(field_name in str(e) for e in res.errors),
                    msg=f"Expected error mentioning {field_name}, got {res.errors}",
                )

    def test_missing_top_level_and_campaign_keys_fail(self) -> None:
        for key in ("schema_version", "campaign", "confirmed", "suspected", "hypotheses"):
            with self.subTest(top_key=key):
                db = _make_db()
                del db[key]
                self.assertFalse(bug_db.validate_db(db).ok)
        for key in ("round", "last_updated_utc", "baseline_commit", "targets"):
            with self.subTest(campaign_key=key):
                db = _make_db()
                del db["campaign"][key]
                self.assertFalse(bug_db.validate_db(db).ok)

    def test_unknown_keys_rejected(self) -> None:
        db = _make_db()
        db["unexpected_bucket"] = []
        self.assertFalse(bug_db.validate_db(db).ok)

        rec = _make_record("BH-R1-911")
        rec["bogus_field"] = "nope"
        self.assertFalse(bug_db.validate_db(_make_db(confirmed=[rec])).ok)

    def test_invalid_severity_and_status_fail(self) -> None:
        bad_sev = _make_record("BH-R1-912", severity="P9")
        self.assertFalse(bug_db.validate_db(_make_db(confirmed=[bad_sev])).ok)

        bad_status = _make_record("BH-R1-913", status="wontfix")
        self.assertFalse(bug_db.validate_db(_make_db(confirmed=[bad_status])).ok)

    def test_bucket_status_constraints(self) -> None:
        bad_hyp = _make_record("BH-R1-914", status="reproduced")
        self.assertFalse(bug_db.validate_db(_make_db(hypotheses=[bad_hyp])).ok)

        bad_susp = _make_record(
            "BH-R1-915",
            status="root_cause_identified",
            root_cause="Missing handler",
        )
        self.assertFalse(bug_db.validate_db(_make_db(suspected=[bad_susp])).ok)

    def test_blocked_requires_blocked_reason(self) -> None:
        rec = _make_record("BH-R1-916", status="blocked")
        self.assertFalse(bug_db.validate_db(_make_db(confirmed=[rec])).ok)

        rec["blocked_reason"] = "Requires external BDS auth token"
        self.assertTrue(bug_db.validate_db(_make_db(confirmed=[rec])).ok)

    def test_independent_verifier_cannot_equal_fix_agent(self) -> None:
        rec = _make_record(
            "BH-R1-917",
            status="independently_verified",
            root_cause="Missing packet encode",
            fix_commit="abc1234",
            fix_agent="SQ07-068",
            regression_test_location="tools/difftest/test_enchant.py",
            verification_agent="SQ07-068",
            verification_evidence="diff=0",
        )
        self.assertFalse(bug_db.validate_db(_make_db(confirmed=[rec])).ok)

        rec["verification_agent"] = "SQ10-091"
        self.assertTrue(bug_db.validate_db(_make_db(confirmed=[rec])).ok)

    def test_discovery_round_exceeding_campaign_round_fails(self) -> None:
        rec = _make_record("BH-R1-918", discovery_round=2)
        self.assertFalse(bug_db.validate_db(_make_db(confirmed=[rec], round_num=1)).ok)


class TestBugDbDedup(unittest.TestCase):
    def test_signature_collisions_case_and_whitespace_insensitive(self) -> None:
        r1 = _make_record(
            "BH-R1-921",
            repro_sig="java::enchant::38_slots",
            root_sig="rc::unique_a",
        )
        r2 = _make_record(
            "BH-R1-922",
            repro_sig="  JAVA::ENCHANT::38_SLOTS  ",
            root_sig="rc::unique_b",
        )
        r3 = _make_record(
            "BH-R1-923",
            repro_sig="repro::unique_c",
            root_sig="RC::UNIQUE_A",
        )
        db = _make_db(confirmed=[r1, r2], suspected=[r3])
        collisions = bug_db.find_dedup_collisions(db)
        kinds = sorted(c.kind for c in collisions)
        self.assertEqual(kinds, ["repro_signature", "root_cause_signature"])
        self.assertFalse(bug_db.validate_db(db, check_dedup=True).ok)

    def test_add_record_rejects_dup_unless_allowed(self) -> None:
        db = _make_db(confirmed=[_make_record("BH-R1-924", repro_sig="dup::sig")])
        dup = _make_record("BH-R1-925", repro_sig="DUP::SIG")
        with self.assertRaises(ValueError):
            bug_db.add_record(db, "confirmed", dup, allow_dup=False)
        bug_db.add_record(db, "confirmed", dup, allow_dup=True)
        self.assertEqual(len(db["confirmed"]), 2)


class TestBugDbLifecycleTransitions(unittest.TestCase):
    def test_canonical_nine_states_plus_reopen(self) -> None:
        self.assertEqual(
            bug_db.PIPELINE_STATES,
            (
                "discovered",
                "triaged",
                "reproduced",
                "root_cause_identified",
                "fix_implemented",
                "regression_test_added",
                "independently_verified",
                "integrated",
                "closed",
            ),
        )
        db = _make_db(confirmed=[_make_record("BH-R1-931", status="discovered")])
        bug_db.transition_record(db, "BH-R1-931", "triaged")
        bug_db.transition_record(db, "BH-R1-931", "reproduced")
        bug_db.transition_record(
            db, "BH-R1-931", "root_cause_identified", root_cause="Missing sync packet"
        )
        bug_db.transition_record(
            db,
            "BH-R1-931",
            "fix_implemented",
            fix_commit="1a2b3c4",
            fix_agent="SQ01-002",
        )
        bug_db.transition_record(
            db,
            "BH-R1-931",
            "regression_test_added",
            regression_test="tools/difftest/test_fix.py",
        )
        bug_db.transition_record(
            db,
            "BH-R1-931",
            "independently_verified",
            verification_agent="SQ10-095",
            verification_evidence="lockstep diff=0",
        )
        bug_db.transition_record(db, "BH-R1-931", "integrated")
        bug_db.transition_record(db, "BH-R1-931", "closed")
        rec = bug_db.find_record(db, "BH-R1-931")[2]  # type: ignore[index]
        self.assertEqual(rec["status"], "closed")
        self.assertTrue(bug_db.validate_db(db).ok)

        reopened = bug_db.transition_record(
            db, "BH-R1-931", "reproduced", reason="Regression observed"
        )
        stored = bug_db.find_record(db, "BH-R1-931")[2]  # type: ignore[index]
        self.assertEqual(reopened["status"], "reproduced")
        self.assertEqual(stored["status"], "reproduced")
        self.assertEqual(stored["reopened_count"], 1)

    def test_illegal_skip_and_invalid_commit_sha_rejected(self) -> None:
        db = _make_db(confirmed=[_make_record("BH-R1-932", status="discovered")])
        with self.assertRaises(ValueError):
            bug_db.transition_record(db, "BH-R1-932", "closed")

        bug_db.transition_record(db, "BH-R1-932", "triaged")
        bug_db.transition_record(db, "BH-R1-932", "reproduced")
        bug_db.transition_record(
            db, "BH-R1-932", "root_cause_identified", root_cause="Root cause text"
        )
        with self.assertRaises(ValueError):
            bug_db.transition_record(
                db, "BH-R1-932", "fix_implemented", fix_commit="not-a-sha!"
            )

    def test_promote_suspected_to_confirmed(self) -> None:
        db = _make_db(suspected=[_make_record("BH-R1-933", status="reproduced")])
        bug_db.transition_record(
            db,
            "BH-R1-933",
            "root_cause_identified",
            root_cause="Confirmed deterministic cause",
            promote_to="confirmed",
        )
        found = bug_db.find_record(db, "BH-R1-933")
        self.assertIsNotNone(found)
        self.assertEqual(found[0], "confirmed")  # type: ignore[index]
        self.assertTrue(bug_db.validate_db(db).ok)


class TestBugDbStatsReportAndCli(unittest.TestCase):
    def test_stats_and_report_sections(self) -> None:
        db = _make_db(
            confirmed=[
                _make_record("BH-R1-941", severity="P1", status="reproduced"),
                _make_record(
                    "BH-R1-942",
                    severity="P2",
                    status="blocked",
                    blocked_reason="External gate",
                ),
            ],
            suspected=[_make_record("BH-R1-943", severity="P3", status="triaged")],
        )
        stats = bug_db.compute_stats(db)
        self.assertEqual(stats["total_records"], 3)
        self.assertEqual(stats["by_bucket"], {"confirmed": 2, "suspected": 1, "hypotheses": 0})
        self.assertEqual(stats["by_severity"]["P1"], 1)
        self.assertEqual(stats["by_status"]["blocked"], 1)

        report = bug_db.render_report(db)
        for heading in (
            "# Bug-Hunter Campaign Round 1 Summary",
            "## Bucket & Severity Overview",
            "## Confirmed Defects (Active)",
            "## Suspected Defects",
            "## Blocked Tasks",
            "## Continuous Metrics (§16)",
        ):
            self.assertIn(heading, report)
        self.assertIn("BH-R1-941", report)
        self.assertIn("BH-R1-942", report)
        self.assertIn("BH-R1-943", report)

    def test_cli_round_trip(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            db_file = Path(tmp) / "bugs.json"
            out_md = Path(tmp) / "report.md"
            rec_file = Path(tmp) / "rec.json"
            db_file.write_text(json.dumps(_make_db()), encoding="utf-8")
            rec_file.write_text(
                json.dumps(_make_record("BH-R1-950", severity="P1", status="discovered")),
                encoding="utf-8",
            )

            add_proc = _run_cli(
                "add", str(db_file), "--bucket", "confirmed", "--record-json", f"@{rec_file}"
            )
            self.assertEqual(add_proc.returncode, 0, msg=add_proc.stderr + add_proc.stdout)

            tr_proc = _run_cli("transition", str(db_file), "BH-R1-950", "--to", "triaged")
            self.assertEqual(tr_proc.returncode, 0, msg=tr_proc.stderr + tr_proc.stdout)

            val_proc = _run_cli("validate", str(db_file), "--strict-dedup", "--json")
            self.assertEqual(val_proc.returncode, 0, msg=val_proc.stderr + val_proc.stdout)
            val_payload = json.loads(val_proc.stdout)
            self.assertTrue(val_payload["ok"])
            self.assertEqual(val_payload["total_records"], 1)

            stats_proc = _run_cli("stats", str(db_file), "--json")
            self.assertEqual(stats_proc.returncode, 0, msg=stats_proc.stderr + stats_proc.stdout)
            self.assertEqual(json.loads(stats_proc.stdout)["by_status"]["triaged"], 1)

            rep_proc = _run_cli("report", str(db_file), "--out", str(out_md))
            self.assertEqual(rep_proc.returncode, 0, msg=rep_proc.stderr + rep_proc.stdout)
            self.assertTrue(out_md.exists())
            self.assertIn("BH-R1-950", out_md.read_text(encoding="utf-8"))


class TestRealBugsDatabase(unittest.TestCase):
    def test_real_bugs_json_valid_and_dedup_clean(self) -> None:
        self.assertTrue(REAL_DB_PATH.exists(), msg=f"Missing {REAL_DB_PATH}")
        data = bug_db.load_db(REAL_DB_PATH)
        res = bug_db.validate_db(data, check_dedup=True)
        self.assertTrue(res.ok, msg=[str(e) for e in res.errors])
        self.assertEqual(bug_db.find_dedup_collisions(data), [])
        self.assertEqual(data["campaign"]["round"], 1)

        ids = {rec["bug_id"] for _, _, rec in bug_db.iter_records(data)}
        for expected_id in (
            "BH-R1-001",
            "BH-R1-002",
            "BH-R1-003",
            "BH-R1-004",
            "BH-R1-014",
            "BH-R1-015",
            "BH-R1-016",
        ):
            self.assertIn(expected_id, ids)

        blocked_refs = {
            rec.get("source_ref")
            for rec in data["confirmed"]
            if rec["status"] == "blocked"
        }
        self.assertTrue({"RSK-01", "RSK-02", "RSK-04"}.issubset(blocked_refs))


if __name__ == "__main__":
    unittest.main()
