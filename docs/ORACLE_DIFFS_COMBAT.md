# Vanilla Java 26.3 (Protocol 777) vs. LivingWorld Differential Test Report — Combat & Mobs

## Reproduction Command

```bash
python tools/difftest/difftest.py --use-oracle --oracle-step 5 --lw-bin ./livingworld_wave9.exe --lw-port 25691 --vanilla-port 25692 --oracle-rcon-port 25791 --scenario tools/difftest/scenarios/combat_mobs.json --out tmp_w9_combat.json
```

### Run Configuration & Status (Wave 9)
- **Oracle Server**: Official Minecraft Java `26.3` (Protocol `777`) via `D:\LivingWorld-New\.cache\mc-26.3\server.jar` (`level-type=minecraft:flat`, `seed=12345`, `port=25692`, `rcon-port=25791`, `boot_seconds=1.569`, `frozen=true`, `step_ticks=5`).
- **Candidate Server**: `./livingworld_wave9.exe` (`port=25691`, Protocol `777`) launched in an isolated temporary directory (`world.type: superflat`, `seed=12345`).
- **Scenario Suite**: `tools/difftest/scenarios/combat_mobs.json` (`1` scenario).
- **Socket Stability**: `1/1` scenario completed with `ok=true`, `logged_in=true`, `disconnected_reason=null`, `chunks_received_gt0=true`, `expect_failures=[]` on **both** Vanilla 26.3 and LivingWorld.
- **Total Diffs**: **`0` total diffs** across `1` scenario (exit code `0`; resolved from `1` diff in Wave 7).

---

## Per-Scenario Summary (`combat_mobs.json`)

| # | Scenario | Area | Vanilla 26.3 Snapshot | LivingWorld Wave 9 Snapshot | Diff Count | Diff Fields |
| :-: | :--- | :--- | :--- | :--- | :-: | :--- |
| 1 | `zombie_vs_player_melee` | `10_combat_mobs` | `pos=[-2.5, -60.0, -6.5]`, `health=20.0`, `food=20`, `xp=0/0`, `wins=[]`, `cont={0:46}`, `blocks=0`, `entities=34` (all `type=120` at `y=-60.0`) | `pos=[0.5, 4.0, 0.5]`, `health=20.0`, `food=20`, `xp=0/0`, `wins=[]`, `cont={0:46}`, `blocks=0`, `entities=1` (`10000`: `type=154` at `[2.5, 64.0, 0.5]`) | **0** | None |

### Matched Fields
Both Vanilla 26.3 and LivingWorld matched on all scored fields:
- `logged_in: true` (`disconnected_reason: null`)
- `health: 20.0`
- `food: 20`
- `xp_level: 0`, `xp_total: 0`
- `chunks_received_gt0: true`
- `block_updates: {}`
- `open_windows: []`
- `containers: {"0": 46}`
- `expect_failures: []`

---

## Exact Behavioral Diffs

None (`diffs: []`).

### Resolved Since Wave 7
- **`zombie_vs_player_melee` — Player Health Divergence (`health`: Vanilla `20.0` vs. LivingWorld `18.0` in Wave 7)**: Resolved in Wave 9 (`./livingworld_wave9.exe`). Both Vanilla 26.3 and LivingWorld now end the scenario with `health: 20.0` (no spurious survival damage while the summoned zombie at `[2.5, 64.0, 0.5]` is out of melee range of the player at `[0.5, 4.0, 0.5]`).

---

## Notes & Unscored Environmental Observations
- **Superflat ground elevation & entity visibility**: Vanilla 26.3 flat worlds place the floor at `y=-60.0` (with `34` ambient `type=120` superflat slimes, IDs `2`–`49`, at `y=-60.0`), whereas LivingWorld places the superflat floor at `y=4.0` (with `spawnMobs: false` and `1` summoned zombie entity `10000` of `type=154` at `[2.5, 64.0, 0.5]`). Because `combat_mobs.json` summons the zombie at fixed `y=64` without teleporting the player to `y=64`, neither server places the player adjacent to the summoned zombie, and both now keep the player at full health (`20.0`).
