# LivingWorld-New Live Worldgen Parity Diff Report (Java 26.3 / Protocol 777)

- **Generated (UTC):** 2026-11-29T01:45:25Z
- **Protocol:** Java 26.3 (Protocol `777`, live `LevelChunkWithLight` CB `0x2E` wire capture)
- **Oracle Server:** Official Vanilla Java `26.3` (`.cache\mc-26.3\server.jar`, `level-type=minecraft:normal`)
- **Candidate Server:** `livingworld.exe` (`world.type=overworld`, `steel_bridge.dll`)
- **Grid:** `5` seeds × `25` chunks (`cx, cz in -2..2`) = `125` compared chunks
- **Elapsed:** `110.80s`

## Reproduction Command

```bash
python tools/difftest/worldgen_diff.py --seeds 12345 42 1337 1 20260326 --radius 2 --lw-port 25831 --vanilla-port 25832 --md-out docs/WORLDGEN_PARITY_REPORT.md --json-out tmp_worldgen_parity.json
```

## Aggregate Parity Summary

| Metric | Value |
| :--- | ---: |
| Compared Chunks (`Vanilla ∩ LivingWorld`) | `125` / `125` |
| Exact SHA-256 Block-State Chunk Matches | `17` / `125` (`13.6000%`) |
| Block-State Agreement (exact, all 98,304 blocks/chunk) | `12,250,374` / `12,288,000` (`99.6938%`) |
| Block-State Agreement (`cave_air`/`void_air` normalized) | `12,255,684` / `12,288,000` (`99.7370%`) |
| 3D Biome Agreement (1,536 cells/chunk) | `192,000` / `192,000` (`100.0000%`) |
| `WORLD_SURFACE` Heightmap Exact Match | `94.2688%` (MAE `0.2575` blocks) |
| `MOTION_BLOCKING` Heightmap Exact Match | `94.4281%` (MAE `0.2610` blocks) |
| Section `non_air` Header Count Match | `93.0000%` |
| Section `fluid_count` Header Match | `98.0333%` |
| Wire Packet Decode Errors (Vanilla / LW) | `0` / `0` |

## Per-Seed Breakdown

| Seed | Chunks (V / LW / Common) | Exact Hash | Block Match % | Non-Air Match % | 3D Biome Match % | `WORLD_SURFACE` Match % | `MOTION_BLOCKING` Match % |
| ---: | :---: | :---: | ---: | ---: | ---: | ---: | ---: |
| `12345` | `25` / `25` / `25` | `0/25` | `99.5601%` | `98.8684%` | `100.0000%` | `100.0000%` | `100.0000%` |
| `42` | `25` / `25` / `25` | `0/25` | `99.3511%` | `98.1551%` | `100.0000%` | `71.4688%` | `72.2656%` |
| `1337` | `25` / `25` / `25` | `2/25` | `99.7032%` | `99.0814%` | `100.0000%` | `99.8750%` | `99.8750%` |
| `1` | `25` / `25` / `25` | `7/25` | `99.9119%` | `99.9271%` | `100.0000%` | `100.0000%` | `100.0000%` |
| `20260326` | `25` / `25` / `25` | `8/25` | `99.9427%` | `99.8025%` | `100.0000%` | `100.0000%` | `100.0000%` |

## Block-State Diff Distribution by Y-Band

| Y-Band | Differing Blocks | Share of Diffs |
| :--- | ---: | ---: |
| `deep(-64..-1)` | `12,963` | `34.45%` |
| `underground(0..59)` | `14,054` | `37.35%` |
| `surface(60..127)` | `10,609` | `28.20%` |
| `sky(128..319)` | `0` | `0.00%` |

## Top Block-State Differences (Vanilla 26.3 vs LivingWorld)

| Count | Vanilla 26.3 State | LivingWorld State |
| ---: | :--- | :--- |
| `5,310` | `minecraft:cave_air` (`18650`) | `minecraft:air` (`0`) |
| `1,296` | `minecraft:moss_block` (`33712`) | `minecraft:deepslate[axis=y]` (`33774`) |
| `1,225` | `minecraft:deepslate[axis=y]` (`33774`) | `minecraft:moss_block` (`33712`) |
| `1,031` | `minecraft:clay` (`8616`) | `minecraft:deepslate[axis=y]` (`33774`) |
| `950` | `minecraft:deepslate[axis=y]` (`33774`) | `minecraft:clay` (`8616`) |
| `931` | `minecraft:air` (`0`) | `minecraft:dark_oak_log[axis=y]` (`158`) |
| `857` | `minecraft:air` (`0`) | `minecraft:dark_oak_leaves[distance=2,persistent=false,waterlogged=false]` (`442`) |
| `719` | `minecraft:air` (`0`) | `minecraft:dark_oak_leaves[distance=3,persistent=false,waterlogged=false]` (`446`) |
| `622` | `minecraft:air` (`0`) | `minecraft:dark_oak_leaves[distance=1,persistent=false,waterlogged=false]` (`438`) |
| `610` | `minecraft:short_grass` (`2363`) | `minecraft:air` (`0`) |
| `561` | `minecraft:air` (`0`) | `minecraft:short_grass` (`2363`) |
| `532` | `minecraft:dark_oak_log[axis=y]` (`158`) | `minecraft:air` (`0`) |
| `523` | `minecraft:diorite` (`4`) | `minecraft:granite` (`2`) |
| `509` | `minecraft:dark_oak_leaves[distance=3,persistent=false,waterlogged=false]` (`446`) | `minecraft:dark_oak_leaves[distance=2,persistent=false,waterlogged=false]` (`442`) |
| `487` | `minecraft:dark_oak_leaves[distance=3,persistent=false,waterlogged=false]` (`446`) | `minecraft:air` (`0`) |

## 3D Biome Differences

Zero 3D biome differences across all compared chunks.
