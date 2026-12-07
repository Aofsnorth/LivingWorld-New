#!/usr/bin/env python3
"""LivingWorld-New Persistent Bug-Hunter Database Validator & CLI.

Implements the machine-readable bug database schema, 9-state mandatory
bug-fixing pipeline (+ off-pipeline ``blocked`` quarantine), root-cause and
reproduction-signature deduplication, §16 continuous metrics, and §17 compact
Markdown round reporting defined in ``plan/Bug-Hunter.md`` and audited in
``docs/work/PLAN-AUDIT-BUG-HUNTER.md``.

Standard library only; UTF-8 safe on Windows ``cp1252`` consoles.

Usage:
    py -X utf8 tools/cli/bug_db.py validate docs/work/bugs.json
    py -X utf8 tools/cli/bug_db.py stats docs/work/bugs.json [--json]
    py -X utf8 tools/cli/bug_db.py dedup-check docs/work/bugs.json [--json]
    py -X utf8 tools/cli/bug_db.py add docs/work/bugs.json --bucket confirmed --record-json ...
    py -X utf8 tools/cli/bug_db.py transition docs/work/bugs.json BH-R1-001 --to fix_implemented --fix-commit abc1234
    py -X utf8 tools/cli/bug_db.py report docs/work/bugs.json [--out docs/work/ROUND_001.md]
"""

from __future__ import annotations

import argparse
from collections import Counter, defaultdict
from dataclasses import dataclass, field
from datetime import datetime, timezone
import json
import os
from pathlib import Path
import re
import sys
import tempfile
from typing import Any

SCHEMA_VERSION = "1.0.0"

BUCKETS: tuple[str, ...] = ("confirmed", "suspected", "hypotheses")
TOP_LEVEL_REQUIRED: tuple[str, ...] = ("schema_version", "campaign", *BUCKETS)
TOP_LEVEL_ALLOWED: frozenset[str] = frozenset(TOP_LEVEL_REQUIRED)

CAMPAIGN_REQUIRED: tuple[str, ...] = (
    "round",
    "last_updated_utc",
    "baseline_commit",
    "targets",
)

# Exact 15 mandatory fields from plan/Bug-Hunter.md §12.
MANDATORY_RECORD_FIELDS: tuple[str, ...] = (
    "bug_id",
    "discovery_agent",
    "discovery_round",
    "severity",
    "affected_module",
    "source_locations",
    "reproduction_steps",
    "expected_behavior",
    "observed_behavior",
    "root_cause",
    "fix_commit",
    "regression_test_location",
    "verification_agent",
    "verification_evidence",
    "status",
)

# Extra required signatures for deterministic deduplication (plan/Bug-Hunter.md §12).
DEDUP_SIGNATURE_FIELDS: tuple[str, ...] = (
    "repro_signature",
    "root_cause_signature",
)

REQUIRED_RECORD_FIELDS: tuple[str, ...] = (
    *MANDATORY_RECORD_FIELDS,
    *DEDUP_SIGNATURE_FIELDS,
)

ALLOWED_SEVERITIES: tuple[str, ...] = ("P0", "P1", "P2", "P3", "P4")
SEVERITY_RANK: dict[str, int] = {sev: i for i, sev in enumerate(ALLOWED_SEVERITIES)}

# Exact 9-state lifecycle from plan/Bug-Hunter.md §5 & PLAN-AUDIT-BUG-HUNTER.md §2:
# DISCOVERED -> TRIAGED -> REPRODUCED -> ROOT CAUSE IDENTIFIED -> FIX IMPLEMENTED
# -> REGRESSION TEST ADDED -> INDEPENDENTLY VERIFIED -> INTEGRATED -> CLOSED
PIPELINE_STATES: tuple[str, ...] = (
    "discovered",
    "triaged",
    "reproduced",
    "root_cause_identified",
    "fix_implemented",
    "regression_test_added",
    "independently_verified",
    "integrated",
    "closed",
)

# Off-pipeline quarantine state for external/environment blockers
# (maps to BLOCKED_EXTERNAL in PLAN-AUDIT-BUG-HUNTER.md §4 item 6).
QUARANTINE_STATES: tuple[str, ...] = ("blocked",)

ALLOWED_STATUSES: tuple[str, ...] = (*PIPELINE_STATES, *QUARANTINE_STATES)

BUCKET_ALLOWED_STATUSES: dict[str, frozenset[str]] = {
    "confirmed": frozenset(ALLOWED_STATUSES),
    "suspected": frozenset({"discovered", "triaged", "reproduced", "blocked"}),
    "hypotheses": frozenset({"discovered", "triaged", "blocked"}),
}

LEGAL_TRANSITIONS: dict[str, frozenset[str]] = {
    "discovered": frozenset({"triaged", "blocked"}),
    "triaged": frozenset({"reproduced", "blocked"}),
    "reproduced": frozenset({"root_cause_identified", "triaged", "blocked"}),
    "root_cause_identified": frozenset({"fix_implemented", "triaged", "blocked"}),
    "fix_implemented": frozenset(
        {"regression_test_added", "root_cause_identified", "blocked"}
    ),
    "regression_test_added": frozenset(
        {"independently_verified", "fix_implemented", "root_cause_identified", "blocked"}
    ),
    "independently_verified": frozenset(
        {"integrated", "fix_implemented", "root_cause_identified"}
    ),
    "integrated": frozenset({"closed", "triaged", "root_cause_identified"}),
    "closed": frozenset({"reproduced", "triaged"}),
    "blocked": frozenset(
        {"discovered", "triaged", "reproduced", "root_cause_identified"}
    ),
}

ROOT_CAUSE_REQUIRED_STATUSES: frozenset[str] = frozenset(
    {
        "root_cause_identified",
        "fix_implemented",
        "regression_test_added",
        "independently_verified",
        "integrated",
        "closed",
    }
)
FIX_COMMIT_REQUIRED_STATUSES: frozenset[str] = frozenset(
    {
        "fix_implemented",
        "regression_test_added",
        "independently_verified",
        "integrated",
        "closed",
    }
)
REGRESSION_TEST_REQUIRED_STATUSES: frozenset[str] = frozenset(
    {
        "regression_test_added",
        "independently_verified",
        "integrated",
        "closed",
    }
)
VERIFICATION_REQUIRED_STATUSES: frozenset[str] = frozenset(
    {
        "independently_verified",
        "integrated",
        "closed",
    }
)

REPRODUCED_OR_BEYOND: frozenset[str] = frozenset(
    {
        "reproduced",
        "root_cause_identified",
        "fix_implemented",
        "regression_test_added",
        "independently_verified",
        "integrated",
        "closed",
    }
)
FIXED_OR_BEYOND: frozenset[str] = FIX_COMMIT_REQUIRED_STATUSES
VERIFIED_OR_BEYOND: frozenset[str] = VERIFICATION_REQUIRED_STATUSES

OPTIONAL_RECORD_FIELDS: frozenset[str] = frozenset(
    {
        "title",
        "squad",
        "source_ref",
        "fix_agent",
        "blocked_kind",
        "blocked_reason",
        "notes",
        "reopened_count",
        "history",
    }
)
ALLOWED_RECORD_FIELDS: frozenset[str] = frozenset(
    (*REQUIRED_RECORD_FIELDS, *OPTIONAL_RECORD_FIELDS)
)

BUG_ID_RE = re.compile(r"^[A-Z][A-Z0-9_-]{1,31}$")
COMMIT_SHA_RE = re.compile(r"^[0-9a-fA-F]{7,40}$")
ISO_UTC_RE = re.compile(r"^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}(?:\.\d+)?Z$")
WHITESPACE_RE = re.compile(r"\s+")

# 16 continuous metrics tracked per plan/Bug-Hunter.md §16.
CONTINUOUS_METRIC_NAMES: tuple[str, ...] = (
    "confirmed_bugs_discovered",
    "bugs_reproduced",
    "bugs_fixed",
    "bugs_independently_verified",
    "bugs_reopened",
    "outstanding_p0_p4",
    "regression_tests_added",
    "coverage_improvements",
    "fuzzing_executions",
    "distinct_failure_signatures",
    "memory_consumption",
    "tick_latency_percentiles",
    "cpu_usage",
    "crash_frequency",
    "agent_utilization",
    "blocked_tasks",
)


@dataclass(frozen=True)
class ValidationErrorItem:
    path: str
    message: str

    def format(self) -> str:
        return f"{self.path}: {self.message}"


@dataclass(frozen=True)
class DedupCollision:
    kind: str  # "bug_id" | "repro_signature" | "root_cause_signature"
    signature: str
    entries: tuple[str, ...]

    def format(self) -> str:
        return f"{self.kind} collision '{self.signature}' across {', '.join(self.entries)}"


@dataclass
class ValidationResult:
    errors: list[ValidationErrorItem] = field(default_factory=list)
    total_records: int = 0

    @property
    def ok(self) -> bool:
        return not self.errors


def _configure_utf8_stdio() -> None:
    """Prevent UnicodeEncodeError on Windows cp1252 consoles."""
    for stream in (sys.stdout, sys.stderr):
        reconfigure = getattr(stream, "reconfigure", None)
        if callable(reconfigure):
            try:
                reconfigure(encoding="utf-8", errors="replace")
            except (OSError, ValueError):
                pass


def _utc_now_iso() -> str:
    return datetime.now(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")


def _is_positive_int(value: Any) -> bool:
    return isinstance(value, int) and not isinstance(value, bool) and value >= 1


def _is_non_negative_int(value: Any) -> bool:
    return isinstance(value, int) and not isinstance(value, bool) and value >= 0


def _is_non_empty_str(value: Any) -> bool:
    return isinstance(value, str) and bool(value.strip())


def _is_optional_str(value: Any) -> bool:
    return value is None or isinstance(value, str)


def _is_non_empty_str_list(value: Any) -> bool:
    return (
        isinstance(value, list)
        and len(value) > 0
        and all(_is_non_empty_str(item) for item in value)
    )


def normalize_signature(sig: str) -> str:
    """Normalize a dedup signature for case/whitespace-insensitive matching."""
    return WHITESPACE_RE.sub(" ", sig.strip()).lower()


def load_db(db_path: Path) -> dict[str, Any]:
    """Load a bug database JSON file strictly as UTF-8."""
    raw = db_path.read_text(encoding="utf-8")
    data = json.loads(raw)
    if not isinstance(data, dict):
        raise ValueError("Top-level JSON value must be an object")
    return data


def save_db_atomic(db_path: Path, data: dict[str, Any]) -> None:
    """Write bug database JSON atomically with stable UTF-8 LF formatting."""
    db_path.parent.mkdir(parents=True, exist_ok=True)
    payload = json.dumps(data, indent=2, ensure_ascii=False) + "\n"
    fd, tmp_name = tempfile.mkstemp(
        prefix=f".{db_path.name}.", suffix=".tmp", dir=str(db_path.parent)
    )
    try:
        with os.fdopen(fd, "w", encoding="utf-8", newline="\n") as handle:
            handle.write(payload)
        os.replace(tmp_name, db_path)
    except Exception:
        try:
            os.unlink(tmp_name)
        except OSError:
            pass
        raise


def iter_records(data: dict[str, Any]) -> list[tuple[str, int, dict[str, Any]]]:
    """Return ``(bucket, index, record)`` tuples for every record dict."""
    items: list[tuple[str, int, dict[str, Any]]] = []
    for bucket in BUCKETS:
        arr = data.get(bucket)
        if isinstance(arr, list):
            for idx, rec in enumerate(arr):
                if isinstance(rec, dict):
                    items.append((bucket, idx, rec))
    return items


def validate_record(
    rec: Any,
    bucket: str,
    idx: int,
    *,
    campaign_round: int | None = None,
) -> list[ValidationErrorItem]:
    """Validate a single record against §12 fields and §5/§10 lifecycle gates."""
    prefix = f"{bucket}[{idx}]"
    errors: list[ValidationErrorItem] = []

    if not isinstance(rec, dict):
        return [ValidationErrorItem(prefix, "record must be a JSON object")]

    for req in REQUIRED_RECORD_FIELDS:
        if req not in rec:
            errors.append(ValidationErrorItem(prefix, f"missing required field '{req}'"))

    for key in sorted(set(rec.keys()) - ALLOWED_RECORD_FIELDS):
        errors.append(ValidationErrorItem(prefix, f"unknown record field '{key}'"))

    bug_id = rec.get("bug_id")
    if "bug_id" in rec:
        if not _is_non_empty_str(bug_id) or not BUG_ID_RE.match(bug_id):
            errors.append(
                ValidationErrorItem(
                    f"{prefix}.bug_id",
                    "must match ^[A-Z][A-Z0-9_-]{1,31}$ (e.g. 'BH-R1-001')",
                )
            )
        else:
            prefix = f"{bucket}[{idx}]({bug_id})"

    if "discovery_agent" in rec and not _is_non_empty_str(rec["discovery_agent"]):
        errors.append(
            ValidationErrorItem(f"{prefix}.discovery_agent", "must be a non-empty string")
        )

    if "discovery_round" in rec:
        dround = rec["discovery_round"]
        if not _is_positive_int(dround):
            errors.append(
                ValidationErrorItem(f"{prefix}.discovery_round", "must be an integer >= 1")
            )
        elif campaign_round is not None and dround > campaign_round:
            errors.append(
                ValidationErrorItem(
                    f"{prefix}.discovery_round",
                    f"round {dround} exceeds campaign.round ({campaign_round})",
                )
            )

    if "severity" in rec and rec["severity"] not in ALLOWED_SEVERITIES:
        errors.append(
            ValidationErrorItem(
                f"{prefix}.severity",
                f"invalid severity {rec['severity']!r}; allowed: {', '.join(ALLOWED_SEVERITIES)}",
            )
        )

    if "affected_module" in rec and not _is_non_empty_str(rec["affected_module"]):
        errors.append(
            ValidationErrorItem(f"{prefix}.affected_module", "must be a non-empty string")
        )

    if "source_locations" in rec and not _is_non_empty_str_list(rec["source_locations"]):
        errors.append(
            ValidationErrorItem(
                f"{prefix}.source_locations",
                "must be a non-empty list of non-empty path[:line] strings",
            )
        )

    if "reproduction_steps" in rec and not _is_non_empty_str_list(rec["reproduction_steps"]):
        errors.append(
            ValidationErrorItem(
                f"{prefix}.reproduction_steps",
                "must be a non-empty list of non-empty step strings",
            )
        )

    for str_field in (
        "expected_behavior",
        "observed_behavior",
        "repro_signature",
        "root_cause_signature",
    ):
        if str_field in rec and not _is_non_empty_str(rec[str_field]):
            errors.append(
                ValidationErrorItem(f"{prefix}.{str_field}", "must be a non-empty string")
            )

    for nullable_field in (
        "root_cause",
        "fix_commit",
        "regression_test_location",
        "verification_agent",
        "verification_evidence",
        "fix_agent",
        "blocked_kind",
        "blocked_reason",
    ):
        if nullable_field in rec and not _is_optional_str(rec[nullable_field]):
            errors.append(
                ValidationErrorItem(f"{prefix}.{nullable_field}", "must be a string or null")
            )

    for opt_str in ("title", "squad", "source_ref", "notes"):
        if opt_str in rec and not isinstance(rec[opt_str], str):
            errors.append(ValidationErrorItem(f"{prefix}.{opt_str}", "must be a string"))

    if "reopened_count" in rec and not _is_non_negative_int(rec["reopened_count"]):
        errors.append(
            ValidationErrorItem(f"{prefix}.reopened_count", "must be an integer >= 0")
        )

    if "history" in rec:
        hist = rec["history"]
        if not isinstance(hist, list) or not all(isinstance(h, dict) for h in hist):
            errors.append(
                ValidationErrorItem(
                    f"{prefix}.history", "must be a list of transition objects"
                )
            )

    status = rec.get("status")
    if "status" in rec:
        if status not in ALLOWED_STATUSES:
            errors.append(
                ValidationErrorItem(
                    f"{prefix}.status",
                    f"invalid status {status!r}; allowed: {', '.join(ALLOWED_STATUSES)}",
                )
            )
        else:
            allowed_for_bucket = BUCKET_ALLOWED_STATUSES.get(bucket, frozenset())
            if status not in allowed_for_bucket:
                errors.append(
                    ValidationErrorItem(
                        f"{prefix}.status",
                        f"status {status!r} is not allowed in bucket '{bucket}' "
                        f"(allowed: {', '.join(sorted(allowed_for_bucket))})",
                    )
                )

            if status in ROOT_CAUSE_REQUIRED_STATUSES and not _is_non_empty_str(
                rec.get("root_cause")
            ):
                errors.append(
                    ValidationErrorItem(
                        f"{prefix}.root_cause",
                        f"required non-empty when status is '{status}'",
                    )
                )

            if status in FIX_COMMIT_REQUIRED_STATUSES:
                fc = rec.get("fix_commit")
                if not _is_non_empty_str(fc) or not COMMIT_SHA_RE.match(fc):
                    errors.append(
                        ValidationErrorItem(
                            f"{prefix}.fix_commit",
                            f"must be a valid 7-40 char hex git SHA when status is '{status}'",
                        )
                    )

            if status in REGRESSION_TEST_REQUIRED_STATUSES and not _is_non_empty_str(
                rec.get("regression_test_location")
            ):
                errors.append(
                    ValidationErrorItem(
                        f"{prefix}.regression_test_location",
                        f"required non-empty when status is '{status}'",
                    )
                )

            if status in VERIFICATION_REQUIRED_STATUSES:
                v_agent = rec.get("verification_agent")
                v_evidence = rec.get("verification_evidence")
                if not _is_non_empty_str(v_agent):
                    errors.append(
                        ValidationErrorItem(
                            f"{prefix}.verification_agent",
                            f"required non-empty when status is '{status}'",
                        )
                    )
                if not _is_non_empty_str(v_evidence):
                    errors.append(
                        ValidationErrorItem(
                            f"{prefix}.verification_evidence",
                            f"required non-empty when status is '{status}'",
                        )
                    )
                fix_agent = rec.get("fix_agent")
                if (
                    _is_non_empty_str(fix_agent)
                    and _is_non_empty_str(v_agent)
                    and fix_agent.strip().lower() == v_agent.strip().lower()
                ):
                    errors.append(
                        ValidationErrorItem(
                            f"{prefix}.verification_agent",
                            "independent verifier violation (§10): verification_agent "
                            f"must differ from fix_agent ({fix_agent!r})",
                        )
                    )

            if status == "blocked" and not _is_non_empty_str(rec.get("blocked_reason")):
                errors.append(
                    ValidationErrorItem(
                        f"{prefix}.blocked_reason",
                        "required non-empty when status is 'blocked'",
                    )
                )

    return errors


def validate_db(data: Any, *, check_dedup: bool = False) -> ValidationResult:
    """Validate an entire bug database document."""
    result = ValidationResult()
    if not isinstance(data, dict):
        result.errors.append(ValidationErrorItem("$", "database root must be a JSON object"))
        return result

    for req in TOP_LEVEL_REQUIRED:
        if req not in data:
            result.errors.append(
                ValidationErrorItem("$", f"missing required top-level key '{req}'")
            )

    for key in sorted(set(data.keys()) - TOP_LEVEL_ALLOWED):
        result.errors.append(ValidationErrorItem("$", f"unknown top-level key '{key}'"))

    if "schema_version" in data and not _is_non_empty_str(data["schema_version"]):
        result.errors.append(
            ValidationErrorItem("$.schema_version", "must be a non-empty string")
        )

    campaign_round: int | None = None
    campaign = data.get("campaign")
    if "campaign" in data:
        if not isinstance(campaign, dict):
            result.errors.append(ValidationErrorItem("$.campaign", "must be a JSON object"))
        else:
            for creq in CAMPAIGN_REQUIRED:
                if creq not in campaign:
                    result.errors.append(
                        ValidationErrorItem("$.campaign", f"missing required field '{creq}'")
                    )
            if "round" in campaign:
                if _is_positive_int(campaign["round"]):
                    campaign_round = campaign["round"]
                else:
                    result.errors.append(
                        ValidationErrorItem("$.campaign.round", "must be an integer >= 1")
                    )
            if "last_updated_utc" in campaign:
                ts = campaign["last_updated_utc"]
                if not _is_non_empty_str(ts) or not ISO_UTC_RE.match(ts):
                    result.errors.append(
                        ValidationErrorItem(
                            "$.campaign.last_updated_utc",
                            "must be an ISO-8601 UTC timestamp (YYYY-MM-DDTHH:MM:SSZ)",
                        )
                    )
            if "baseline_commit" in campaign:
                sha = campaign["baseline_commit"]
                if not _is_non_empty_str(sha) or not COMMIT_SHA_RE.match(sha):
                    result.errors.append(
                        ValidationErrorItem(
                            "$.campaign.baseline_commit",
                            "must be a 7-40 character hex git commit SHA",
                        )
                    )
            if "targets" in campaign:
                targets = campaign["targets"]
                valid_dict = (
                    isinstance(targets, dict)
                    and len(targets) > 0
                    and all(
                        _is_non_empty_str(k) and _is_non_empty_str(v)
                        for k, v in targets.items()
                    )
                )
                valid_list = _is_non_empty_str_list(targets)
                if not (valid_dict or valid_list):
                    result.errors.append(
                        ValidationErrorItem(
                            "$.campaign.targets",
                            "must be a non-empty object of strings or non-empty list of strings",
                        )
                    )

    seen_ids: dict[str, str] = {}
    for bucket in BUCKETS:
        if bucket not in data:
            continue
        arr = data[bucket]
        if not isinstance(arr, list):
            result.errors.append(ValidationErrorItem(f"$.{bucket}", "must be a JSON array"))
            continue
        for idx, rec in enumerate(arr):
            result.total_records += 1
            result.errors.extend(
                validate_record(rec, bucket, idx, campaign_round=campaign_round)
            )
            if isinstance(rec, dict) and _is_non_empty_str(rec.get("bug_id")):
                bid = rec["bug_id"]
                loc = f"{bucket}[{idx}]"
                if bid in seen_ids:
                    result.errors.append(
                        ValidationErrorItem(
                            f"{loc}.bug_id",
                            f"duplicate bug_id '{bid}' (already defined at {seen_ids[bid]})",
                        )
                    )
                else:
                    seen_ids[bid] = loc

    if check_dedup:
        for col in find_dedup_collisions(data):
            if col.kind != "bug_id":
                result.errors.append(ValidationErrorItem("$.dedup", col.format()))

    return result


def find_dedup_collisions(data: dict[str, Any]) -> list[DedupCollision]:
    """Detect duplicate ``bug_id``, ``repro_signature``, and ``root_cause_signature``."""
    id_map: dict[str, list[str]] = defaultdict(list)
    repro_map: dict[str, list[str]] = defaultdict(list)
    rc_map: dict[str, list[str]] = defaultdict(list)

    for bucket, idx, rec in iter_records(data):
        bid = rec.get("bug_id")
        label = f"{bucket}:{bid}" if _is_non_empty_str(bid) else f"{bucket}[{idx}]"
        if _is_non_empty_str(bid):
            id_map[bid.strip()].append(label)
        repro = rec.get("repro_signature")
        if _is_non_empty_str(repro):
            repro_map[normalize_signature(repro)].append(label)
        rc = rec.get("root_cause_signature")
        if _is_non_empty_str(rc):
            rc_map[normalize_signature(rc)].append(label)

    collisions: list[DedupCollision] = []
    for kind, mapping in (
        ("bug_id", id_map),
        ("repro_signature", repro_map),
        ("root_cause_signature", rc_map),
    ):
        for sig in sorted(mapping):
            entries = mapping[sig]
            if len(entries) > 1:
                collisions.append(
                    DedupCollision(kind=kind, signature=sig, entries=tuple(entries))
                )
    return collisions


def find_record(
    data: dict[str, Any], bug_id: str
) -> tuple[str, int, dict[str, Any]] | None:
    """Locate a record by exact ``bug_id`` across all buckets."""
    for bucket, idx, rec in iter_records(data):
        if rec.get("bug_id") == bug_id:
            return bucket, idx, rec
    return None


def transition_record(
    data: dict[str, Any],
    bug_id: str,
    target_status: str,
    *,
    fix_commit: str | None = None,
    fix_agent: str | None = None,
    regression_test: str | None = None,
    verification_agent: str | None = None,
    verification_evidence: str | None = None,
    root_cause: str | None = None,
    reason: str | None = None,
    promote_to: str | None = None,
    timestamp_utc: str | None = None,
) -> dict[str, Any]:
    """Apply a validated lifecycle transition to ``bug_id`` in ``data`` (in-place)."""
    if target_status not in ALLOWED_STATUSES:
        raise ValueError(
            f"invalid target status {target_status!r}; allowed: {', '.join(ALLOWED_STATUSES)}"
        )

    found = find_record(data, bug_id)
    if found is None:
        raise KeyError(f"bug_id {bug_id!r} not found")
    cur_bucket, cur_idx, rec = found
    cur_status = rec.get("status")

    if cur_status == target_status:
        raise ValueError(f"{bug_id} is already in status '{target_status}'")

    allowed_next = LEGAL_TRANSITIONS.get(str(cur_status), frozenset())
    if target_status not in allowed_next:
        raise ValueError(
            f"illegal transition for {bug_id}: '{cur_status}' -> '{target_status}' "
            f"(legal next: {', '.join(sorted(allowed_next))})"
        )

    dest_bucket = promote_to if promote_to is not None else cur_bucket
    if dest_bucket not in BUCKETS:
        raise ValueError(f"invalid target bucket {dest_bucket!r}; allowed: {', '.join(BUCKETS)}")
    if target_status not in BUCKET_ALLOWED_STATUSES[dest_bucket]:
        raise ValueError(
            f"status '{target_status}' is not allowed in bucket '{dest_bucket}'; "
            "use --promote-to confirmed first"
        )

    updated = json.loads(json.dumps(rec))
    updated["status"] = target_status
    if root_cause is not None:
        updated["root_cause"] = root_cause
    if fix_commit is not None:
        updated["fix_commit"] = fix_commit
    if fix_agent is not None:
        updated["fix_agent"] = fix_agent
    if regression_test is not None:
        updated["regression_test_location"] = regression_test
    if verification_agent is not None:
        updated["verification_agent"] = verification_agent
    if verification_evidence is not None:
        updated["verification_evidence"] = verification_evidence
    if target_status == "blocked" and reason is not None:
        updated["blocked_reason"] = reason
    elif cur_status == "blocked" and target_status != "blocked" and reason is not None:
        updated["blocked_reason"] = None

    if cur_status == "closed":
        updated["reopened_count"] = int(updated.get("reopened_count", 0)) + 1

    ts = timestamp_utc or _utc_now_iso()
    hist = list(updated.get("history", []))
    entry: dict[str, Any] = {"at_utc": ts, "from": cur_status, "to": target_status}
    if dest_bucket != cur_bucket:
        entry["bucket_from"] = cur_bucket
        entry["bucket_to"] = dest_bucket
    if reason:
        entry["reason"] = reason
    hist.append(entry)
    updated["history"] = hist

    campaign_round = (
        data["campaign"].get("round")
        if isinstance(data.get("campaign"), dict)
        and _is_positive_int(data["campaign"].get("round"))
        else None
    )
    rec_errors = validate_record(updated, dest_bucket, cur_idx, campaign_round=campaign_round)
    if rec_errors:
        raise ValueError(
            "transition gate check failed: " + "; ".join(e.format() for e in rec_errors)
        )

    if dest_bucket != cur_bucket:
        data[cur_bucket].pop(cur_idx)
        data[dest_bucket].append(updated)
    else:
        data[cur_bucket][cur_idx] = updated

    if isinstance(data.get("campaign"), dict):
        data["campaign"]["last_updated_utc"] = ts
    return updated


def add_record(
    data: dict[str, Any],
    bucket: str,
    record: dict[str, Any],
    *,
    allow_dup: bool = False,
    timestamp_utc: str | None = None,
) -> dict[str, Any]:
    """Validate and insert ``record`` into ``bucket`` in ``data`` (in-place)."""
    if bucket not in BUCKETS:
        raise ValueError(f"invalid bucket {bucket!r}; allowed: {', '.join(BUCKETS)}")
    if not isinstance(record, dict):
        raise ValueError("record must be a JSON object")

    campaign_round = (
        data["campaign"].get("round")
        if isinstance(data.get("campaign"), dict)
        and _is_positive_int(data["campaign"].get("round"))
        else None
    )
    errs = validate_record(
        record, bucket, len(data.get(bucket, [])), campaign_round=campaign_round
    )
    if errs:
        raise ValueError("record validation failed: " + "; ".join(e.format() for e in errs))

    bid = record["bug_id"]
    if find_record(data, bid) is not None:
        raise ValueError(f"duplicate bug_id '{bid}'")

    if not allow_dup:
        new_repro = normalize_signature(record["repro_signature"])
        new_rc = normalize_signature(record["root_cause_signature"])
        for existing_bucket, _, existing in iter_records(data):
            if normalize_signature(existing.get("repro_signature", "")) == new_repro:
                raise ValueError(
                    f"duplicate repro_signature '{new_repro}' matches "
                    f"{existing_bucket}:{existing.get('bug_id')}"
                )
            if normalize_signature(existing.get("root_cause_signature", "")) == new_rc:
                raise ValueError(
                    f"duplicate root_cause_signature '{new_rc}' matches "
                    f"{existing_bucket}:{existing.get('bug_id')}"
                )

    ts = timestamp_utc or _utc_now_iso()
    data[bucket].append(record)
    if isinstance(data.get("campaign"), dict):
        data["campaign"]["last_updated_utc"] = ts
    return record


def compute_stats(data: dict[str, Any]) -> dict[str, Any]:
    """Compute summary counts and §16 continuous metrics from ``data``."""
    by_bucket: dict[str, int] = {b: len(data.get(b, [])) for b in BUCKETS}
    by_severity: Counter[str] = Counter()
    by_status: Counter[str] = Counter()
    by_module: Counter[str] = Counter()
    by_squad: Counter[str] = Counter()
    outstanding_by_sev: Counter[str] = Counter()

    repro_sigs: set[str] = set()
    rc_sigs: set[str] = set()
    confirmed_reproduced = 0
    confirmed_fixed = 0
    confirmed_verified = 0
    regression_tests_added = 0
    reopened_total = 0
    blocked_total = 0

    for bucket, _, rec in iter_records(data):
        sev = str(rec.get("severity", "UNKNOWN"))
        status = str(rec.get("status", "UNKNOWN"))
        mod = str(rec.get("affected_module", "unknown"))
        squad = str(rec.get("squad") or str(rec.get("discovery_agent", ""))[:4] or "UNASSIGNED")

        by_severity[sev] += 1
        by_status[status] += 1
        by_module[mod] += 1
        by_squad[squad] += 1

        if status != "closed":
            outstanding_by_sev[sev] += 1
        if status == "blocked":
            blocked_total += 1
        if _is_non_empty_str(rec.get("repro_signature")):
            repro_sigs.add(normalize_signature(rec["repro_signature"]))
        if _is_non_empty_str(rec.get("root_cause_signature")):
            rc_sigs.add(normalize_signature(rec["root_cause_signature"]))
        if _is_non_empty_str(rec.get("regression_test_location")):
            regression_tests_added += 1
        reopened_total += int(rec.get("reopened_count", 0))

        if bucket == "confirmed":
            if status in REPRODUCED_OR_BEYOND:
                confirmed_reproduced += 1
            if status in FIXED_OR_BEYOND:
                confirmed_fixed += 1
            if status in VERIFIED_OR_BEYOND:
                confirmed_verified += 1

    campaign = data.get("campaign", {})
    pm = (
        campaign.get("metrics", {})
        if isinstance(campaign, dict) and isinstance(campaign.get("metrics"), dict)
        else {}
    )

    metrics_s16: dict[str, Any] = {
        "confirmed_bugs_discovered": by_bucket["confirmed"],
        "bugs_reproduced": sum(
            1 for _, _, r in iter_records(data) if r.get("status") in REPRODUCED_OR_BEYOND
        ),
        "bugs_fixed": confirmed_fixed,
        "bugs_independently_verified": confirmed_verified,
        "bugs_reopened": reopened_total,
        "outstanding_p0_p4": {
            sev: outstanding_by_sev.get(sev, 0) for sev in ALLOWED_SEVERITIES
        },
        "regression_tests_added": regression_tests_added,
        "coverage_improvements": pm.get("coverage_improvements", "not_measured"),
        "fuzzing_executions": pm.get("fuzzing_executions", 0),
        "distinct_failure_signatures": len(repro_sigs),
        "distinct_root_cause_signatures": len(rc_sigs),
        "memory_consumption": pm.get("memory_consumption", "not_measured"),
        "tick_latency_percentiles": pm.get("tick_latency_percentiles", "not_measured"),
        "cpu_usage": pm.get("cpu_usage", "not_measured"),
        "crash_frequency": pm.get("crash_frequency", "not_measured"),
        "agent_utilization": pm.get("agent_utilization", "not_measured"),
        "blocked_tasks": blocked_total,
    }

    return {
        "schema_version": data.get("schema_version"),
        "round": campaign.get("round") if isinstance(campaign, dict) else None,
        "baseline_commit": campaign.get("baseline_commit") if isinstance(campaign, dict) else None,
        "last_updated_utc": campaign.get("last_updated_utc") if isinstance(campaign, dict) else None,
        "total_records": sum(by_bucket.values()),
        "by_bucket": by_bucket,
        "by_severity": {sev: by_severity.get(sev, 0) for sev in ALLOWED_SEVERITIES},
        "by_status": {st: by_status.get(st, 0) for st in ALLOWED_STATUSES if by_status.get(st, 0) > 0},
        "by_module": dict(sorted(by_module.items())),
        "by_squad": dict(sorted(by_squad.items())),
        "confirmed_reproduced": confirmed_reproduced,
        "metrics_s16": metrics_s16,
    }


def _short_summary(rec: dict[str, Any], limit: int = 96) -> str:
    text = str(rec.get("title") or rec.get("observed_behavior") or "").strip()
    text = WHITESPACE_RE.sub(" ", text).replace("|", "/")
    return text if len(text) <= limit else text[: limit - 3].rstrip() + "..."


def _sort_records(records: list[dict[str, Any]]) -> list[dict[str, Any]]:
    return sorted(
        records,
        key=lambda r: (
            SEVERITY_RANK.get(str(r.get("severity")), 99),
            str(r.get("bug_id", "")),
        ),
    )


def render_report(data: dict[str, Any]) -> str:
    """Render a compact Markdown round report per ``plan/Bug-Hunter.md`` §17."""
    st = compute_stats(data)
    campaign = data.get("campaign", {}) if isinstance(data.get("campaign"), dict) else {}
    round_num = campaign.get("round", "?")
    baseline = campaign.get("baseline_commit", "unknown")
    updated = campaign.get("last_updated_utc", "unknown")
    targets = campaign.get("targets", {})
    status_note = campaign.get("status_note", "")
    agents_assigned = campaign.get("agents_assigned", 100)
    agents_executed = campaign.get("agents_executed", 0)
    reg_summary = campaign.get("regression_results", "Pending exclusive orchestrator gate.")
    perf_summary = campaign.get("performance_measurements", "Pending exclusive benchmark slot.")
    priorities = campaign.get("next_round_priorities", [])

    confirmed = _sort_records(list(data.get("confirmed", [])))
    suspected = _sort_records(list(data.get("suspected", [])))
    hypotheses = _sort_records(list(data.get("hypotheses", [])))

    active_confirmed = [r for r in confirmed if r.get("status") != "blocked"]
    blocked_items = _sort_records(
        [r for _, _, r in iter_records(data) if r.get("status") == "blocked"]
    )
    verified_fixes = [r for r in confirmed if r.get("status") in VERIFIED_OR_BEYOND]
    open_critical = [
        r
        for r in active_confirmed
        if r.get("severity") in ("P0", "P1") and r.get("status") != "closed"
    ]

    lines: list[str] = [
        f"# Bug-Hunter Campaign Round {round_num} Summary",
        "",
        f"- **Round Identifier**: `R{round_num}` (schema `{st['schema_version']}`)",
        f"- **Baseline Commit**: `{baseline}`",
        f"- **Last Updated (UTC)**: `{updated}`",
        f"- **Agents Assigned / Executed**: `{agents_assigned}` logical assignments / `{agents_executed}` executed",
    ]
    if isinstance(targets, dict):
        lines.append(
            "- **Targets**: " + "; ".join(f"{k}: `{v}`" for k, v in targets.items())
        )
    elif isinstance(targets, list):
        lines.append("- **Targets**: " + ", ".join(f"`{t}`" for t in targets))
    if status_note:
        lines.append(f"- **Campaign Status**: {status_note}")

    lines.extend(
        [
            "",
            "## Bucket & Severity Overview",
            "",
            "| Bucket | Count |",
            "|---|---:|",
            f"| `confirmed` (active) | {len(active_confirmed)} |",
            f"| `confirmed` (`blocked`) | {sum(1 for r in confirmed if r.get('status') == 'blocked')} |",
            f"| `suspected` | {len(suspected)} |",
            f"| `hypotheses` | {len(hypotheses)} |",
            f"| **Total** | **{st['total_records']}** |",
            "",
            "| Severity | Total | Outstanding (Non-Closed) |",
            "|---|---:|---:|",
        ]
    )
    out_sev = st["metrics_s16"]["outstanding_p0_p4"]
    for sev in ALLOWED_SEVERITIES:
        lines.append(f"| `{sev}` | {st['by_severity'][sev]} | {out_sev[sev]} |")

    lines.extend(["", "## Confirmed Defects (Active)", ""])
    if active_confirmed:
        lines.extend(
            [
                "| Bug ID | Sev | Status | Module | Ref | Summary |",
                "|---|---|---|---|---|---|",
            ]
        )
        for rec in active_confirmed:
            ref = f"`{rec['source_ref']}`" if rec.get("source_ref") else "-"
            lines.append(
                f"| `{rec['bug_id']}` | `{rec['severity']}` | `{rec['status']}` "
                f"| `{rec['affected_module']}` | {ref} | {_short_summary(rec)} |"
            )
    else:
        lines.append("_None._")

    lines.extend(["", "## Open Critical Issues (P0 / P1 Active)", ""])
    if open_critical:
        for rec in open_critical:
            loc = rec["source_locations"][0] if rec.get("source_locations") else "-"
            lines.append(
                f"- **`{rec['bug_id']}` (`{rec['severity']}`, `{rec['status']}`)**: "
                f"{_short_summary(rec, 120)} (`{loc}`)"
            )
    else:
        lines.append("_None._")

    lines.extend(["", "## Suspected Defects", ""])
    if suspected:
        lines.extend(
            [
                "| Bug ID | Sev | Status | Module | Summary |",
                "|---|---|---|---|---|",
            ]
        )
        for rec in suspected:
            lines.append(
                f"| `{rec['bug_id']}` | `{rec['severity']}` | `{rec['status']}` "
                f"| `{rec['affected_module']}` | {_short_summary(rec)} |"
            )
    else:
        lines.append("_None._")

    lines.extend(["", "## Unverified Hypotheses", ""])
    if hypotheses:
        for rec in hypotheses:
            lines.append(
                f"- `{rec['bug_id']}` (`{rec['severity']}`, `{rec['status']}`): {_short_summary(rec, 120)}"
            )
    else:
        lines.append("_None recorded (zero speculative entries seeded)._")

    lines.extend(["", "## Verified Fixes", ""])
    if verified_fixes:
        for rec in verified_fixes:
            lines.append(
                f"- `{rec['bug_id']}` (`{rec['status']}`): commit `{rec.get('fix_commit')}`, "
                f"verified by `{rec.get('verification_agent')}`"
            )
    else:
        lines.append("_0 fixes verified in this baseline snapshot._")

    lines.extend(["", "## Blocked Tasks", ""])
    if blocked_items:
        lines.extend(
            [
                "| Bug ID | Sev | Ref | Module | Blocker Reason |",
                "|---|---|---|---|---|",
            ]
        )
        for rec in blocked_items:
            ref = f"`{rec['source_ref']}`" if rec.get("source_ref") else "-"
            reason = WHITESPACE_RE.sub(
                " ", str(rec.get("blocked_reason") or "-")
            ).replace("|", "/")
            lines.append(
                f"| `{rec['bug_id']}` | `{rec['severity']}` | {ref} "
                f"| `{rec['affected_module']}` | {reason} |"
            )
    else:
        lines.append("_None._")

    lines.extend(
        [
            "",
            "## Regression Results",
            "",
            str(reg_summary),
            "",
            "## Performance Measurements",
            "",
            str(perf_summary),
            "",
            "## Continuous Metrics (§16)",
            "",
            "| Metric | Value |",
            "|---|---|",
        ]
    )
    m = st["metrics_s16"]
    for key in CONTINUOUS_METRIC_NAMES:
        val = m[key]
        fmt_val = (
            ", ".join(f"{k}:{v}" for k, v in val.items())
            if isinstance(val, dict)
            else str(val).replace("|", "/")
        )
        lines.append(f"| `{key}` | {fmt_val} |")

    lines.extend(["", "## Next-Round Investigation Priorities", ""])
    if isinstance(priorities, list) and priorities:
        for idx, item in enumerate(priorities, 1):
            lines.append(f"{idx}. {item}")
    else:
        lines.append("_Not specified._")

    lines.append("")
    return "\n".join(lines)


def _cmd_validate(args: argparse.Namespace) -> int:
    db_path = Path(args.db_path)
    try:
        data = load_db(db_path)
    except (OSError, ValueError, json.JSONDecodeError) as exc:
        if args.json:
            print(json.dumps({"ok": False, "error": str(exc)}, indent=2))
        else:
            print(f"FAIL: could not load {db_path}: {exc}", file=sys.stderr)
        return 1

    res = validate_db(data, check_dedup=args.strict_dedup)
    if args.json:
        print(
            json.dumps(
                {
                    "ok": res.ok,
                    "db_path": db_path.as_posix(),
                    "total_records": res.total_records,
                    "error_count": len(res.errors),
                    "errors": [{"path": e.path, "message": e.message} for e in res.errors],
                },
                indent=2,
            )
        )
    elif res.ok:
        counts = ", ".join(f"{b}={len(data[b])}" for b in BUCKETS)
        print(
            f"PASS: {db_path.as_posix()} valid "
            f"(schema={data['schema_version']}, round={data['campaign']['round']}, "
            f"total={res.total_records}: {counts})"
        )
    else:
        print(
            f"FAIL: {db_path.as_posix()} has {len(res.errors)} validation error(s):",
            file=sys.stderr,
        )
        for err in res.errors:
            print(f"  - {err.format()}", file=sys.stderr)
    return 0 if res.ok else 1


def _cmd_stats(args: argparse.Namespace) -> int:
    db_path = Path(args.db_path)
    try:
        data = load_db(db_path)
    except (OSError, ValueError, json.JSONDecodeError) as exc:
        print(f"FAIL: could not load {db_path}: {exc}", file=sys.stderr)
        return 1

    st = compute_stats(data)
    if args.json:
        print(json.dumps(st, indent=2, ensure_ascii=False))
        return 0

    print(
        f"Bug-Hunter DB Stats: {db_path.as_posix()} "
        f"(round={st['round']}, baseline={st['baseline_commit']}, total={st['total_records']})"
    )
    print("  Buckets : " + ", ".join(f"{k}={v}" for k, v in st["by_bucket"].items()))
    print("  Severity: " + ", ".join(f"{k}={v}" for k, v in st["by_severity"].items()))
    print(
        "  Status  : "
        + (", ".join(f"{k}={v}" for k, v in st["by_status"].items()) or "none")
    )
    print(
        "  Squads  : "
        + (", ".join(f"{k}={v}" for k, v in st["by_squad"].items()) or "none")
    )
    print(
        f"  Signatures: {st['metrics_s16']['distinct_failure_signatures']} repro, "
        f"{st['metrics_s16']['distinct_root_cause_signatures']} root-cause"
    )
    return 0


def _cmd_dedup_check(args: argparse.Namespace) -> int:
    db_path = Path(args.db_path)
    try:
        data = load_db(db_path)
    except (OSError, ValueError, json.JSONDecodeError) as exc:
        print(f"FAIL: could not load {db_path}: {exc}", file=sys.stderr)
        return 1

    collisions = find_dedup_collisions(data)
    total = len(iter_records(data))
    if args.json:
        print(
            json.dumps(
                {
                    "ok": not collisions,
                    "total_records": total,
                    "collision_count": len(collisions),
                    "collisions": [
                        {"kind": c.kind, "signature": c.signature, "entries": list(c.entries)}
                        for c in collisions
                    ],
                },
                indent=2,
                ensure_ascii=False,
            )
        )
    elif not collisions:
        print(f"PASS: 0 deduplication collisions across {total} record(s) in {db_path.as_posix()}")
    else:
        print(
            f"FAIL: {len(collisions)} deduplication collision(s) in {db_path.as_posix()}:",
            file=sys.stderr,
        )
        for col in collisions:
            print(f"  - {col.format()}", file=sys.stderr)
    return 0 if not collisions else 1


def _load_record_arg(raw: str) -> dict[str, Any]:
    text = Path(raw[1:]).read_text(encoding="utf-8") if raw.startswith("@") else raw
    parsed = json.loads(text)
    if not isinstance(parsed, dict):
        raise ValueError("record JSON must be an object")
    return parsed


def _cmd_add(args: argparse.Namespace) -> int:
    db_path = Path(args.db_path)
    try:
        data = load_db(db_path)
        if args.record_json:
            record = _load_record_arg(args.record_json)
        else:
            record = {
                "bug_id": args.bug_id,
                "discovery_agent": args.discovery_agent,
                "discovery_round": args.discovery_round,
                "severity": args.severity,
                "affected_module": args.affected_module,
                "source_locations": args.source_location or [],
                "reproduction_steps": args.repro_step or [],
                "expected_behavior": args.expected_behavior,
                "observed_behavior": args.observed_behavior,
                "root_cause": args.root_cause,
                "fix_commit": args.fix_commit,
                "regression_test_location": args.regression_test,
                "verification_agent": args.verification_agent,
                "verification_evidence": args.verification_evidence,
                "status": args.status,
                "repro_signature": args.repro_signature,
                "root_cause_signature": args.root_cause_signature,
            }
            if args.title:
                record["title"] = args.title
            if args.squad:
                record["squad"] = args.squad
            if args.source_ref:
                record["source_ref"] = args.source_ref
            if args.blocked_reason:
                record["blocked_reason"] = args.blocked_reason
        add_record(data, args.bucket, record, allow_dup=args.allow_dup)
        save_db_atomic(db_path, data)
    except (OSError, ValueError, json.JSONDecodeError) as exc:
        print(f"FAIL: {exc}", file=sys.stderr)
        return 1

    print(f"ADDED: {record['bug_id']} ({record['severity']}, {record['status']}) -> {args.bucket}")
    return 0


def _cmd_transition(args: argparse.Namespace) -> int:
    db_path = Path(args.db_path)
    try:
        data = load_db(db_path)
        updated = transition_record(
            data,
            args.bug_id,
            args.to,
            fix_commit=args.fix_commit,
            fix_agent=args.fix_agent,
            regression_test=args.regression_test,
            verification_agent=args.verification_agent,
            verification_evidence=args.verification_evidence,
            root_cause=args.root_cause,
            reason=args.reason,
            promote_to=args.promote_to,
        )
        save_db_atomic(db_path, data)
    except (OSError, KeyError, ValueError, json.JSONDecodeError) as exc:
        print(f"FAIL: {exc}", file=sys.stderr)
        return 1

    print(f"TRANSITIONED: {updated['bug_id']} -> {updated['status']}")
    return 0


def _cmd_report(args: argparse.Namespace) -> int:
    db_path = Path(args.db_path)
    try:
        data = load_db(db_path)
    except (OSError, ValueError, json.JSONDecodeError) as exc:
        print(f"FAIL: could not load {db_path}: {exc}", file=sys.stderr)
        return 1

    md = render_report(data)
    if args.out:
        out_path = Path(args.out)
        out_path.parent.mkdir(parents=True, exist_ok=True)
        out_path.write_text(md, encoding="utf-8", newline="\n")
        print(f"WROTE: {out_path.as_posix()} ({len(md.splitlines())} lines)")
    else:
        print(md, end="")
    return 0


def build_parser() -> argparse.ArgumentParser:
    parser = argparse.ArgumentParser(
        prog="bug_db.py",
        description="LivingWorld-New Persistent Bug-Hunter DB validator & CLI.",
    )
    sub = parser.add_subparsers(dest="command", required=True)

    p_val = sub.add_parser("validate", help="Validate bugs.json schema & lifecycle gates.")
    p_val.add_argument("db_path", help="Path to bugs.json")
    p_val.add_argument("--json", action="store_true", help="Emit JSON result")
    p_val.add_argument(
        "--strict-dedup",
        action="store_true",
        help="Also fail on duplicate repro_signature or root_cause_signature",
    )
    p_val.set_defaults(func=_cmd_validate)

    p_stats = sub.add_parser("stats", help="Show bucket, severity, status, and §16 metrics.")
    p_stats.add_argument("db_path", help="Path to bugs.json")
    p_stats.add_argument("--json", action="store_true", help="Emit JSON stats")
    p_stats.set_defaults(func=_cmd_stats)

    p_dedup = sub.add_parser(
        "dedup-check",
        help="Check for duplicate bug_id, repro_signature, or root_cause_signature.",
    )
    p_dedup.add_argument("db_path", help="Path to bugs.json")
    p_dedup.add_argument("--json", action="store_true", help="Emit JSON result")
    p_dedup.set_defaults(func=_cmd_dedup_check)

    p_add = sub.add_parser("add", help="Add a validated bug record to a bucket.")
    p_add.add_argument("db_path", help="Path to bugs.json")
    p_add.add_argument("--bucket", required=True, choices=BUCKETS)
    p_add.add_argument("--record-json", help="Inline JSON object or @path/to/record.json")
    p_add.add_argument("--bug-id")
    p_add.add_argument("--title")
    p_add.add_argument("--squad")
    p_add.add_argument("--source-ref")
    p_add.add_argument("--discovery-agent")
    p_add.add_argument("--discovery-round", type=int, default=1)
    p_add.add_argument("--severity", choices=ALLOWED_SEVERITIES)
    p_add.add_argument("--affected-module")
    p_add.add_argument("--source-location", action="append")
    p_add.add_argument("--repro-step", action="append")
    p_add.add_argument("--expected-behavior")
    p_add.add_argument("--observed-behavior")
    p_add.add_argument("--root-cause", default=None)
    p_add.add_argument("--fix-commit", default=None)
    p_add.add_argument("--regression-test", default=None)
    p_add.add_argument("--verification-agent", default=None)
    p_add.add_argument("--verification-evidence", default=None)
    p_add.add_argument("--status", default="discovered", choices=ALLOWED_STATUSES)
    p_add.add_argument("--repro-signature")
    p_add.add_argument("--root-cause-signature")
    p_add.add_argument("--blocked-reason", default=None)
    p_add.add_argument("--allow-dup", action="store_true")
    p_add.set_defaults(func=_cmd_add)

    p_tr = sub.add_parser(
        "transition", help="Transition a bug record along the 9-state lifecycle."
    )
    p_tr.add_argument("db_path", help="Path to bugs.json")
    p_tr.add_argument("bug_id", help="Exact bug_id to transition")
    p_tr.add_argument("--to", required=True, choices=ALLOWED_STATUSES)
    p_tr.add_argument("--root-cause", default=None)
    p_tr.add_argument("--fix-commit", default=None)
    p_tr.add_argument("--fix-agent", default=None)
    p_tr.add_argument("--regression-test", default=None)
    p_tr.add_argument("--verification-agent", default=None)
    p_tr.add_argument("--verification-evidence", default=None)
    p_tr.add_argument("--reason", default=None)
    p_tr.add_argument("--promote-to", choices=BUCKETS, default=None)
    p_tr.set_defaults(func=_cmd_transition)

    p_rep = sub.add_parser("report", help="Render a compact Markdown round report per §17.")
    p_rep.add_argument("db_path", help="Path to bugs.json")
    p_rep.add_argument("--out", default=None, help="Optional output Markdown path")
    p_rep.set_defaults(func=_cmd_report)

    return parser


def main(argv: list[str] | None = None) -> int:
    _configure_utf8_stdio()
    parser = build_parser()
    args = parser.parse_args(argv)
    return int(args.func(args))


if __name__ == "__main__":
    raise SystemExit(main())
