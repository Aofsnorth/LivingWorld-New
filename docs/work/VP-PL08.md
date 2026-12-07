# VP-PL08 — Admin Commands & Permission Engine Vanilla Java 26.3 Parity Audit

- **Work Package**: `VP-PL08` (Agent PL08)
- **Target**: Vanilla Java 26.3 (Protocol 777) & Bedrock 26.66 (Protocol 2225)
- **Owned Files Audited**:
  - `src/command/handlers/admin.goose`
  - `src/command/handlers/admin_bans.goose`
  - `src/gameplay/permission/types.goose`
  - `src/gameplay/permission/engine.goose`
  - `src/gameplay/permission/storage.goose`
- **Authoritative Oracle Source**: `.cache/mc-26.3/generated/reports/commands.json` + Vanilla Java 26.3 `DedicatedServer` / `PlayerList` / admin command semantics.

---

## 1. 5-Tier Parity Scorecard (T0–T4)

| Subsystem / Feature | Tier | Rationale |
|---|---|---|
| Op permission levels `0..4` (`OP_LEVEL_NONE`..`OP_LEVEL_OWNER`), clamping, privilege-escalation guard, JSON round-trip | **T4** | 1:1 match with Java 26.3 `all` (0), `moderators`/bypass (1), `gamemasters` (2), `admins` (3), `owners` (4); verified against `commands.json` and `storage.goose`. |
| Spawn protection bypass semantics (`engine.goose`) | **T3** | `can_bypass_spawn_protection` (`op_level >= 1`), `is_protected_spawn_block` (Chebyshev `max(|dx|,|dz|) <= radius`, disabled when `radius <= 0` or `!has_any_op`), and new `is_protected_spawn_block_in_dim` (Overworld `dim == 0` only) match Vanilla 1:1; **T3** overall because server/protocol callers are not yet wired to it (see ICR-PL08-03). |
| `/op`, `/deop`, `/stop`, `/save-all`, `/save-on`, `/save-off`, `/reload`, `/perf`, `/list` | **T3** | Permission levels, idempotency failures (`commands.op.failed`, `commands.deop.failed`, `alreadyOn`/`alreadyOff`), selector support, and strict Brigadier argument counts now match Vanilla 26.3; **T3** due to single-target `CommandResult` limit on multi-target selectors and unwired `g_autosave_enabled` (ICR-PL08-04, ICR-PL08-05). |
| `/whitelist` (`on\|off\|add\|remove\|list\|reload`) | **T3** | Level 3 (`admins`), `alreadyOn`/`alreadyOff`/`add.failed`/`remove.failed` idempotency, selector resolution, `arg_i32` counts, and file reload match Vanilla 26.3; **T3** because `whitelist reload` does not enforce-kick non-whitelisted online players (`enforce-whitelist`) and multi-target selectors apply to first match only. |
| `/kick`, `/ban`, `/pardon`, `/ban-ip`, `/pardon-ip`, `/banlist` | **T2** | Command-layer permissions (level 3), IPv4/IPv6 validation, duplicate-ban rejection (`commands.ban.failed`), and return counts match Vanilla 26.3; **T2** end-to-end because Java login handshake does not check `is_banned`/`is_ip_banned`, `tick_players.goose` has no `BanPlayer` kick arm, bans are in-memory only, and `/ban-ip` cannot resolve online player names to IPs (ICR-PL08-01, ICR-PL08-02, ICR-PL08-06). |
| `/say`, `/msg` (`/tell`, `/w`), `/me`, `/help` | **T2** | `/msg`, `/me`, `/help` match level 0 (`all`); `/say` now rejects empty `<message>`, but `/say` remains level 0 instead of Vanilla `gamemasters` (level 2) due to an existing non-owned test assertion (`tests/test_area11_commands.goose:517`, ICR-PL08-07). |

*(Rubric: **T0** missing, **T1** stub/broken, **T2** partial/core logic works with live-server parity gaps, **T3** high parity with minor/cross-file gaps, **T4** full 1:1 Vanilla 26.3 parity.)*

---

## 2. Targeted Fixes Applied (Owned Files Only)

1. **`src/gameplay/permission/engine.goose`**:
   - Avoided ~5 KiB `UserRecord` stack copy in `op_level_of` by reading `eng.users[idx].op_level` / `eng.users[idx].is_op` directly.
   - Added `is_protected_spawn_block_in_dim(..., dim: i32, ...)` enforcing Vanilla's Overworld-only (`dim == 0`) guard so Java and Bedrock block-interaction handlers can share a single SSoT.
2. **`src/command/handlers/admin.goose`**:
   - **`/list [uuids]`**: Rejected invalid or trailing arguments (`nargs > 1` or non-`uuids` token) per `commands.json`.
   - **`/stop`**: Rejected trailing arguments (`nargs > 0`) per `commands.json`.
   - **`/op` & `/deop`**: Added `@` selector resolution (`resolve_targets`) instead of treating `@s`/`@p` as literal usernames; enforced strict arity (`op`: `1..2` args preserving LivingWorld `[1..4]` level extension, `deop`: `1` arg); added Vanilla idempotency failures (`commands.op.failed` when target is already at the requested level; `commands.deop.failed` when target is not an operator).
   - **`/ban`**: Checked `ban_player(...)` return value and failed with `commands.ban.failed` (`"Nothing changed. The player is already banned"`) on duplicate bans; set `res.arg_i32 = 1` on success.
   - **`/pardon`**: Enforced `nargs == 1`, added `@` selector resolution, set `commands.pardon.failed` on miss and `res.arg_i32 = 1` on success.
3. **`src/command/handlers/admin_bans.goose`**:
   - **`/whitelist`**: Enforced strict subcommand arity, Vanilla idempotency failures (`commands.whitelist.alreadyOn`, `alreadyOff`, `add.failed`, `remove.failed`), `@` selector resolution for `add`/`remove`, and `res.arg_i32` return counts (`sorted.len as i32` for `list`, `1` for mutating subcommands).
   - **`/ban-ip` & `/pardon-ip`**: Set `res.arg_i32 = 1` on success; enforced `nargs == 1` on `/pardon-ip`.
   - **`/banlist`, `/save-all`, `/save-on`, `/save-off`, `/reload`, `/perf`**: Enforced strict Brigadier arity (rejecting unexpected trailing tokens per `commands.json`).
   - **`/say`**: Required `nargs >= 1` (`"Usage: /say <message>"`) per `commands.json` (`say` root literal is not executable without `<message>`).

---

## 3. Remaining Gaps & Cross-File ICRs (Outside Owned Paths)

- **ICR-PL08-01 (High — Java Ban Enforcement)**: `src/protocol/bedrock/handshake.goose:164,275` checks `command::is_ip_banned` and `command::is_banned`, but `src/protocol/java/handshake.goose` only checks `access::g_whitelist` and never checks `is_banned` or `is_ip_banned`. Wire both checks into Java login handshake with Vanilla disconnect translation keys (`multiplayer.disconnect.banned` / `multiplayer.disconnect.banned_ip`).
- **ICR-PL08-02 (High — Online Kick on `/ban` & `/ban-ip`)**: `src/server/tick_players.goose:55-155` (and Java/Bedrock chat command routers) handles `CommandActionKind.KickPlayer` but has no `BanPlayer =>` arm, so banning an online player or IP does not disconnect them immediately.
- **ICR-PL08-03 (Medium — Unified Spawn Protection SSoT)**: `src/protocol/java/play_world_place.goose:220` re-implements `is_java_spawn_protected` against `access::g_ops` (ignoring `permission::Engine` op levels and `is_protected_spawn_block_in_dim`), and Bedrock block break/place does not enforce spawn protection at all. Route both Java and Bedrock block edits through `permission::is_protected_spawn_block_in_dim`.
- **ICR-PL08-04 (Medium — Multi-Target Command Actions)**: `CommandResult` (`src/command/parser/types.goose`) carries a single `target_name: u8[..32]`, so multi-target selectors (`@a`) in `/kick`, `/ban`, `/pardon`, `/op`, `/deop`, `/whitelist add|remove`, and `/msg` can only apply side-effects/actions to `targets.indices[0]`.
- **ICR-PL08-05 (Medium — Autosave Flag Wiring)**: `command::g_autosave_enabled` (`/save-off` / `/save-on`) is not consulted by the periodic autosave loop in `src/server/`.
- **ICR-PL08-06 (Medium — Ban Persistence & `/ban-ip <player>`)**: `g_bans` and `g_ip_bans` are in-memory only (not persisted to `banned-players.json` / `banned-ips.json` on disk), and `entity::player::Player` does not store remote IP so `/ban-ip <playername>` cannot resolve an online player's IP.
- **ICR-PL08-07 (Low — `/say` Permission Level)**: Vanilla Java 26.3 `commands.json` requires `gamemasters` (level 2) for `/say`, whereas `src/command/handlers/admin_bans.goose:434`, `src/command/state/registry.goose:76`, and `tests/test_area11_commands.goose:517` currently expect level 0. Update all three together in a cross-file change.

---

## 4. Verification

- **Ran**:
  - `python tools/cli/check_deps.py` — **PASS** (`439 .goose files`, `2360 internal import edges`, `0 violations`, `0 cycles`).
  - `goose format --check src/command/handlers/admin.goose src/command/handlers/admin_bans.goose src/gameplay/permission/engine.goose src/gameplay/permission/storage.goose src/gameplay/permission/types.goose` — **PASS**.
  - `goose check livingworld.goose` — **PASS** (0 errors, 0 warnings).
- **Deferred (per mission constraints — no `goose build`/`run`/`test`/`server.jar`/`run_ci.py`)**:
  - Run `goose run tests/test_area11_commands.goose`, `goose run tests/test_gameplay.goose`, and `goose run tests/test_vanilla_parity.goose`.
  - Add unit tests covering `/op`/`/deop`/`/ban`/`/whitelist` idempotency failures, `@s` selector resolution, strict trailing-arg rejection, and `permission::is_protected_spawn_block_in_dim`.
