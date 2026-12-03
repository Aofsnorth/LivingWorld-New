# ADR-0003: Paletted Chunk Sections, Lighting Budget Caps & Non-Loading Hot-Path Reads

- **Status:** Accepted & Benchmarked (`W13B-12`, `e0b2bc8`, `ca6951b`)
- **Date:** `2026-12-03`

## Context & Problem
High-player-count and sprinting chunk-generation workloads previously suffered from two bottlenecks:
1. Dense uncompressed chunk block arrays inflated RSS and cache misses.
2. Synchronous chunk generation triggered on movement/vitals block queries (`world::get_block`) and unbounded per-tick lighting relight broadcasts caused `305–343 ms` tick stalls in `chunkgen`.

## Options Considered
1. **Unbounded synchronous generation & lighting**: Simple, but breaks the `50 ms` tick budget (`>300 ms` spikes) whenever sprinting players cross unloaded chunk borders.
2. **Paletted bit-packed chunk sections + async SteelMC prefetch + 4 ms lighting budget + non-loading `world::get_block_or_air` (Selected)**: Mirrors Vanilla's `Level.getBlockStateIfLoaded()` on hot movement/vitals paths while bounding per-tick lighting work (`4 ms` edits, `2` relit chunk broadcasts/tick) and offloading Overworld chunk generation to typed worker queues.

## Decision & Justification
Adopt paletted bit-packed chunk storage (`src/world/chunk_sections.goose`, adaptive Bedrock v9 encoding `W13-BL02`), non-blocking async chunk prefetch (`W15-PF02`), `4 ms` per-tick lighting edit cap + `2`-chunk relit broadcast cap (`e0b2bc8`), and non-loading `world::get_block_or_air` on movement/vitals/collision hot paths (`ca6951b`).

## Consequences & Performance Implications
- **Measured Result (`chunkgen`, 200 ticks, 2 sprinting bots, `vd=4`, `ca6951b`)**: mean **`1.4278 ms`**, p50 **`0.3999 ms`**, p95 **`4.5344 ms`**, p99 **`5.4343 ms`**, max **`5.9320 ms`**, TPS **`19.9983`**, **`0` ticks `>50 ms`** (eliminating `305–343 ms` stalls).
- **Memory Result (`bench/RESULTS.md`)**: `bots20` peak RSS `16.21 MiB` (`66.9×` lower than Vanilla Java `26.3`), `bots300` peak RSS `73.40 MiB` (`21.47 ms` mean, `0` ticks `>50 ms`).

## Verification Status
- **Verified**: Exclusive-slot benchmarks PASS (`idle`, `bots20`, `bots100`, `bots300`, `world_io`, `chunkgen`); `tests/run_tests.goose` `19/19` PASS; `test_bedrock_subchunk_enc` PASS.
