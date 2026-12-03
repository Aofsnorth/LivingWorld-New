# ADR-0005: Oracle-First Differential Verification & Strict Normalization Whitelist

- **Status:** Accepted & Active (`tools/difftest/`, `W15-P01`, `W15-P02`, `W15-P03`)
- **Date:** `2026-12-03`

## Context & Problem
Unit tests and successful client logins frequently mask subtle vanilla packet ordering, tick timing, metadata, or block-state divergences. Ad-hoc normalization can accidentally hide real parity bugs.

## Options Considered
1. **Unit-test-only parity claims with permissive packet filtering**: Fast, but produces false confidence and fails against real Vanilla `26.3` / `1.26.66` clients.
2. **Oracle-first differential testing with strict 5-field normalization whitelist and automatic delta-debugging shrinking (Selected)**: Run identical scripted/fuzzed bot sequences against both official Java `26.3` `server.jar` and LivingWorld-New, normalizing only session-specific fields (UUIDs, timestamps, keep-alive IDs, player names, server brand), and automatically shrinking divergences into permanent regression fixtures.

## Decision & Justification
Require live oracle captures (recording server binary SHA-256, trace hash, scenario ID, commit hash, and exact diff count) for all parity claims (`docs/PARITY.md`, `docs/work/W15-P01..P03.md`). Never commit Mojang binaries or raw traces; commit scenario definitions, trace hashes, and comparison reports.

## Consequences & Verification Status
- **Verified**: Live Java `26.3` `server.jar` (SHA-256 `d052f14d...`) differential runs actively surface real deterministic divergences (e.g., `/effect clear @s` missing `SetHealth`, fixed in `2d33fde`; `W15-P03` `UseItemOn`/world-reset clusters).
- **Operational Constraint**: On the 15.7 GB RAM host, JVM oracle runs are serialized 1-at-a-time and separated from exclusive performance benchmarks.
