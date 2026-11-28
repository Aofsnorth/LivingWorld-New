# LivingWorld-New Engineering Decisions

## 2026-11-28 — Phase 0 / Phase 1 Decisions

### 1. Save Format & Old World Upgrade Policy
- **Decision**: Add `dataVersion: 5023`, `minecraftVersion: "26.3"`, and `versionHistory: ["26.3"]` to `level.json` (and `DataVersion: 5023` to Anvil `.mca` chunk NBT metadata). When loading an existing LivingWorld save without `dataVersion` (legacy pre-5023 LWR2 v5 save, which already uses Java 26.3 block state IDs), perform a one-way metadata upgrade to `dataVersion: 5023` and record the upgrade in `versionHistory`. Reject any save claiming an incompatible `dataVersion > 5023` or unknown chunk format version with a clear error message rather than silently corrupting chunks.
- **Rationale**: Existing LWR2 v5 chunks already store canonical 35,723-state Java 26.3 IDs, so upgrading metadata in-place is lossless and safe, while refusing incompatible versions prevents silent corruption.

### 2. Version Label & Clean Replacement Policy
- **Decision**: Replace `LWVersion` in `src/core/version.goose` in-place to target **Java `26.3` (protocol `777`)** and **Bedrock `26.66` (protocol `2225`)** exclusively (`label: "26.3 / 26.66"` or `"26 (C)"`, `java_builds: "26.3"`, `bedrock_builds: "26.66"`). Delete `src/native/data/lw_bedrock_26_50_data.c` and all `2193`/`26.52`/`26.50` constants, FFI symbols (`lw_br2193_*` -> `lw_br2225_*`), and branches. Retain negative protocol-rejection unit tests (asserting old protocols `776` and `2193` are rejected).
- **Rationale**: Matches the strict single-target replacement requirement with zero multi-version compatibility branches.

### 3. Pre-Existing Local Working Tree Changes
- **Decision**: Commit the clean, pre-existing local gameplay/physics feature changes (`src/entity/falling.goose`, `src/world/fluid.goose`, bucket handling, placement collision guard, dt-scaled anticheat, smooth Bedrock entity interpolation, Windows 1ms tick timer, and 682 lines of passing tests) as a baseline commit before branching Phase 1 worktrees, while leaving `config/config.yml` unstaged per `AGENTS.md` §5.
- **Rationale**: All 7 test suites pass with these changes, and git worktrees branch from `HEAD`; committing them prevents losing or conflicting with existing work.
