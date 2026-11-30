# WS4 — Java 26.3 Chunk Tickets & Anvil Persistence (`wp/ws4-java-save`)

## Scope & Oracle Targets
- **Java `26.3` (Protocol `777`, Data Version `5023`)**.
- Audited `src/world/persistence/{meta,chunks}.goose` and `src/world/convert.goose`.

## Implementation (Owned Paths)
- **`src/world/persistence/tickets.goose`** (re-exported via `src/world/persistence.goose`):
  - Implemented Java `26.3` Chunk Ticket & Load-Level Engine: `TicketKind` (`Start`, `Dragon`, `Player`, `Forced`, `Light`, `Portal`, `Unknown`), `ChunkLoadStatus` (`EntityTicking <= 31`, `BlockTicking == 32`, `Border == 33`, `Inaccessible >= 34`), Chebyshev distance level propagation (`base_level + max(|dx|, |dz|)`), `player_ticket_level(sim_distance)`, and allocation-free TTL expiry (`Portal = 300` ticks, `Unknown = 1` tick).
- **`tests/test_area12_ws4_java_save.goose`**:
  - Verified ticket level propagation (`31/32/33/34`), portal TTL expiration, player ticket formula, LWR2 v6 paletted round-trip, Anvil `.mca` `DataVersion = 5023` round-trip, and fail-closed rejection of future `DataVersion = 5024`.

## Interface Change Requests (Non-Owned Paths)
1. **`src/world/world/chunks.goose` & `src/server/server_loop.goose`**: Wire `persistence::TicketManager` into chunk loading/unloading and tick-phase gating (`EntityTicking` vs `BlockTicking`).
2. **Squad 10 ICR-3 Follow-up (`src/world/persistence/chunks.goose`)**: Batched `save_region_batch` and 4-region LRU load cache remain tracked for Wave 4 PERF-OPT.
3. **`tests/run_tests.goose`**: Register `tests/test_area12_ws4_java_save.goose`.
