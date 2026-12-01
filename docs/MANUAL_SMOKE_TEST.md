# LivingWorld-New Manual Smoke-Test Checklist (Java 26.3 & Bedrock 26.66)

> **Baseline:** `main @ c0cff80`  
> **Exclusive Targets:**
> - **Minecraft: Java Edition `26.3`** ("Wilderness Bound" — Protocol `777`, Data Version `5023`, Data Pack `121.0`, Resource Pack `97.1`)
> - **Minecraft: Bedrock Edition `26.66`** (`1.26.66` — Protocol `2225`, NetherNet LAN/HTTP signaling + RakNet v11; retail `1.26.65`+ / `26.66` clients)
> - **Opt-In Bedrock Cooldown HUD Pack:** BossEvent HUD **`v2.3.0`** (`livingworld_bedrock_boss_cooldown.mcpack`, UUID `8f3c5a1b-4d2e-49a7-9c12-6e8b3f4a0d51`)
>
> **Note:** Desktop GUI automation is not used in CI. Run this checklist manually with retail Java `26.3` and Bedrock `26.66` clients against a fresh native build. See [README.md](../README.md), [PARITY.md](PARITY.md), [BEDROCK_E2E_REPORT.md](BEDROCK_E2E_REPORT.md), [BLOCKERS.md](BLOCKERS.md), and [tools/README.md](../tools/README.md) for automated verification context.

---

## 0. Build, Config & Server Startup

### Build & Version Check

**Windows (PowerShell):**
```powershell
goose build -o livingworld.exe livingworld.goose
.\livingworld.exe --version
```

**Linux / macOS:**
```bash
goose build -o livingworld livingworld.goose
./livingworld --version
```

### Startup Commands

- **Interactive TUI (default):** `.\livingworld.exe --config config/config.yml`
- **Plain console logs (no TUI):** `.\livingworld.exe --no-tui --config config/config.yml`
- **Verbose chunk diagnostics:** `.\livingworld.exe --no-tui --debug-chunks --config config/config.yml`
- **Survival combat/drowning/mobs override:** Default [`config/config.yml`](../config/config.yml) sets `world.difficulty: peaceful`. Override at launch without editing tracked config:
  - PowerShell: `$env:LW_DIFFICULTY="normal"; .\livingworld.exe --config config/config.yml`
  - Bash: `LW_DIFFICULTY=normal ./livingworld --config config/config.yml`

### Checklist

- [ ] `goose build -o livingworld.exe livingworld.goose` (or `-o livingworld`) succeeds with **0 errors and 0 warnings**.
- [ ] `.\livingworld.exe --version` prints the `26.3/26.66` `LWVersion` matrix (Java `26.3` / Protocol `777`, Bedrock `1.26.66` / Protocol `2225`) and exits cleanly without binding sockets.
- [ ] Server starts cleanly and logs show:
  - Java TCP listening on `0.0.0.0:25565` (advertising `26.3` / protocol `777`).
  - Bedrock UDP/RakNet + NetherNet HTTP signaling on `0.0.0.0:19132` (`/v1/join`, advertising `1.26.66` / protocol `2225`).
  - Zero legacy pre-`26.3` / pre-`26.66` version strings in MOTD, startup logs, or status ping.
- [ ] If using the interactive TUI, verify command prompt input and Up/Down command history (`01daa74`) work cleanly (e.g., run `list` and `lwversion`).

---

## 1. Login (Java 26.3 & Bedrock 26.66)

### 1A. Retail Java Edition `26.3` Login
- [ ] **Server List Ping:** Add `localhost:25565` in Multiplayer; server appears online as `26.3` with a green compatibility checkmark and configured MOTD.
- [ ] **Join & Configuration:** Connect via Direct Connection (`localhost:25565`). Client completes Login + Configuration (`KnownPacks`, 32 synced registries, 15 tag registries) with no disconnect or registry mismatch error.
- [ ] **Spawn & Tab List:** World chunks render around spawn on solid ground, player appears in Tab list with name and ping, and initial inventory/hotbar is responsive.

### 1B. Retail Bedrock Edition `26.66` Login (NetherNet)
- [ ] **LAN Discovery / Direct Connect:** Launch retail Bedrock (`1.26.65`+ / `26.66` Windows GDK/UWP, mobile, or console) and connect to `LivingWorld` on LAN or via `127.0.0.1:19132`.
- [ ] **NetherNet Handshake (`Rabbit / InitialConnection-58` Regression Check):** Confirm `GET /v1/join` + `POST /v1/join/{networkId}` SDP (`a=identity idp.domain=self`, `x5u` P-384 SPKI, media-level fingerprint), STUN/ICE, DTLS 1.2, and SCTP complete with **no `Rabbit` / `InitialConnection-58` error** (`ResourcePackStack` sends wildcard `"*"` `BaseGameVersion` and omits any synthetic `d34cfa4b` pack).
- [ ] **StartGame & Chunk Streaming:** Client completes `StartGame`, streams initial SubChunks without stalling or timing out, and spawns cleanly on solid ground.
  - *Chunk-streaming latency note:* Higher `bedrock.viewDistance` values (default `10` in [`config/config.yml`](../config/config.yml)) increase initial SubChunk burst latency during synchronous SteelMC (`steel_bridge.dll`) Overworld generation. If testing slow hardware, start at `viewDistance: 6`–`8` first, then re-test at `10`.

---

## 2. Movement & Physics (Java & Bedrock)

Run on **both** Java `26.3` and Bedrock `26.66` (with `LW_DIFFICULTY=normal` for drowning):

- [ ] **Java — Locomotion:** Walk, sprint, jump, sneak/crouch, and swim in water; movement is smooth with zero rubber-banding or snapback.
- [ ] **Bedrock — Locomotion:** Walk, sprint, jump, sneak/crouch, and swim in water; movement is smooth with zero rubber-banding or snapback.
- [ ] **Drowning Feedback (`BUG-DROWN-SOUND-01`):** Submerge in Survival until air bubbles deplete on both Java and Bedrock; confirm drowning hurt sound, red flash, and damage animation repeat on **every** 20-tick drowning hit (not only the first hit).
- [ ] **Commands & Gamerules (Java / Bedrock Op):** Verify `/gamemode survival`, `/gamemode creative`, `/tp`, `/give @s diamond_sword`, `/enchant @s sharpness 5`, `/time set 1000`, `/weather rain`, `/weather clear`, `/gamerule fall_damage false`, `/gamerule random_tick_speed 3`, and `/title @s title "Hello"` execute cleanly with localized output (`01daa74`).

---

## 3. Block Break & Place (Java & Bedrock)

Run on **both** Java `26.3` and Bedrock `26.66`:

- [ ] **Break & Drop Pickup (Java & Bedrock):** Break dirt, stone, and oak logs with matching tools vs bare hand; confirm expected break speed, item drops spawning smoothly, and clean pickup into inventory.
- [ ] **Place & Orientation (Java & Bedrock):** Place solid blocks, stairs/logs, and torches on top and side faces; verify blocks stay placed with correct facing and zero ghost-block desync.
- [ ] **Support & Gravity Blocks:** Remove the block beneath a torch or carpet (verify it pops off as an item); drop sand/gravel/anvil and confirm gravity fall (and falling anvil deals damage in Survival).
- [ ] **Redstone & Fire (Java):** Toggle a lever or stone button beside a Redstone Lamp (lamp turns off after 4 ticks), test repeater/comparator/piston/observer, and ignite oak planks with flint & steel to confirm fire ticks/spreads.
- [ ] **Giant Mushroom Cap & Stem Visuals on Bedrock (`huge_mushroom_bits`, `49d7972`):** Locate or place `brown_mushroom_block`, `red_mushroom_block`, and `mushroom_stem` with varied face states; inspect from above, sides, and underneath on Bedrock to confirm exterior cap textures on outer faces, cream pore textures on interior/underside faces, and proper stem bark/pore faces (no uniform all-pore or corrupted faces).

---

## 4. Chest, Furnace & Workstations (Java & Bedrock)

Run on **both** Java `26.3` and Bedrock `26.66`:

- [ ] **Chest & Barrel (Java & Bedrock):** Place a Chest (and Barrel), open it, move items in and out (both click-drag and quick-move/shift-click), close, and reopen to verify slot contents remain intact.
- [ ] **Furnace Smelting (Java & Bedrock):** Place a Furnace, insert `raw_iron` (top input) and `coal` (bottom fuel), confirm lit state/flame icon updates, progress completes, and `iron_ingot` can be withdrawn cleanly.
- [ ] **Crafting Table (Java & Bedrock):** Open a Crafting Table and perform a 3×3 recipe craft (e.g., wooden planks → crafting table or iron ingots → iron block) without slot desync.
- [ ] **Extended Workstations (Java):** Verify Anvil (rename/repair), Brewing Stand, and Enchanting Table (3 enchantment tier costs & lapis slot populate cleanly).

---

## 5. Vines & Ladders Climbing (Java & Bedrock — `01daa74`, `c0cff80`)

This section specifically validates Bedrock climbing (`CAN_CLIMB` actor flag in `01daa74`) and directional vine placement (`resolve_placement_state` in `c0cff80`, preventing invisible Java state `10123` on Bedrock).

- [ ] **Ladder Placement & Climbing (Java & Bedrock):**
  - Build a 5-block-tall vertical stone/wood pillar and place `ladder` blocks up one side on both Java and Bedrock.
  - Climb up to the top, climb back down, and hold **Sneak / Crouch** mid-ladder to pause in place.
  - Expected: Smooth ascent, descent, and sneak-hold on **both** Java `26.3` and Bedrock `26.66` with zero snapback, no falling off while holding forward/up, and no rubber-banding.
- [ ] **Vine Placement Direction State (`c0cff80` Regression Check):**
  - Give vines (`/give @s vine 16`) and place vines on all **4 horizontal wall faces** (North, South, East, West) plus the **underside of an overhang** (`face=0`).
  - Expected: Every placed vine is immediately **visible** and attached to the exact clicked face on both Java and Bedrock (never invisible or detached).
- [ ] **Vine Climbing (Java & Bedrock — `01daa74` Regression Check):**
  - Stack 4+ wall-attached vines vertically against a solid wall.
  - Climb up, descend, and hold **Sneak / Crouch** mid-vine on both Java `26.3` and Bedrock `26.66`.
  - Expected: Both clients climb vines smoothly and pause when sneaking without slipping or snapping back.

---

## 6. BossEvent Cooldown HUD (`v2.3.0`, `livingworld_bedrock_boss_cooldown.mcpack`)

> **Quarantine Warning:** Only test the **opt-in BossEvent `v2.3.0`** pack (`livingworld_bedrock_boss_cooldown.mcpack`, UUID `8f3c5a1b-4d2e-49a7-9c12-6e8b3f4a0d51`). **Never** place historical quarantined `v1.0.4` / `v1.0.5` packs (`livingworld_bedrock_cooldown.mcpack`, UUID `7c2f4b8e-91d4-4e6a-b5c3-2a8f0d1e9b47`) in `packs/` — the server unconditionally rejects them. Keep `packs/` empty when committing.

### Pack Generation & Opt-In Setup

1. Generate the BossEvent `v2.3.0` pack locally from the SHA-1-verified official Java `26.3` client sprites via [`tools/codegen/gen_bedrock_cooldown_pack.py`](../tools/codegen/gen_bedrock_cooldown_pack.py):
   ```powershell
   python -X utf8 tools/codegen/gen_bedrock_cooldown_pack.py --boss --download
   python -X utf8 tools/codegen/gen_bedrock_cooldown_pack.py --boss --check
   ```
   Output path: `.cache/bedrock-cooldown-boss/livingworld_bedrock_boss_cooldown.mcpack`
2. Enable it for manual testing by copying it into `packs/livingworld_bedrock_boss_cooldown.mcpack` (or referencing it under `resourcePacks.entries` in a local config copy with `editions: bedrock` and optional `subpack: Crosshair` or `subpack: Hotbar`).
3. Ensure `mechanics.mode` is `java` (the default) and restart `livingworld.exe`.

### Checklist

- [ ] **Pack Generation & Check:** `--boss --download` and `--boss --check` exit `0` and output `.cache/bedrock-cooldown-boss/livingworld_bedrock_boss_cooldown.mcpack`.
- [ ] **Edition Isolation:** Join with Bedrock `26.66` and Java `26.3`:
  - Bedrock client is offered and downloads `livingworld_bedrock_boss_cooldown.mcpack` cleanly during handshake (and reconnects cleanly with the pack cached).
  - Java client receives **zero** resource pack push prompts for this Bedrock-only pack.
- [ ] **Crosshair Cooldown Rendering (`subpack: Crosshair`, default):** Equip a sword or axe (`/give @s diamond_sword` or `diamond_axe`) and swing at a mob or into the air:
  - Centered `16×4` attack-cooldown bar renders below the `+` crosshair using the Java-blended alpha palette (soft translucent unfilled silhouette, silver-grey blade / warm brown-grey handle).
  - Bar animates smoothly through recharge steps and displays the ready indicator when fully charged.
  - Zero controller-glyph artifacts, zero stray boss-bar title text, and zero native tip-channel interference.
- [ ] **Hotbar Subpack (Optional):** If testing `subpack: Hotbar`, confirm the `18×18` hotbar attack indicator fills bottom-up cleanly.
- [ ] **Post-Test Cleanup:** Delete `packs/livingworld_bedrock_boss_cooldown.mcpack` (keep `packs/` empty and never commit `.mcpack` or `.cache/`).

---

## 7. Crossplay (Java 26.3 + Bedrock 26.66 Together)

Join simultaneously with **1 Java `26.3` client** and **1 Bedrock `26.66` client**:

- [ ] **Mutual Visibility & Motion:** Both players see each other's position, head pitch/yaw, sneaking/swimming/climbing poses (including on ladders and vines), arm swings, held items, and equipped armor.
- [ ] **Bidirectional Block Edits:** Place and break solid blocks, torches, ladders, and wall-attached vines on Java and verify immediate visible updates on Bedrock; repeat from Bedrock to Java.
- [ ] **Cross-Edition Containers:** Put items into a Chest on Java and withdraw them on Bedrock; smelt `raw_iron` in a Furnace on Bedrock and withdraw `iron_ingot` on Java.
- [ ] **Cross-Edition Combat (with `LW_DIFFICULTY=normal`):** Engage a hostile mob (e.g., `/summon zombie`) or PvP swing; confirm hurt flash, knockback, and loot/XP drops sync cleanly across both clients.
- [ ] **Chat, Weather & Time Sync:** Send chat messages from both editions, run `/weather rain`, `/weather clear`, and `/time set 13000`, and confirm both clients stay synchronized.

---

## 8. Persistence & Clean Shutdown

- [ ] Place a Chest containing items, place a ladder + vine pillar, and grant XP (`/xp add @s 550`).
- [ ] Disconnect both Java and Bedrock clients cleanly.
- [ ] Stop the server cleanly via console `stop` (or `Ctrl+C`) and wait for shutdown save confirmation.
- [ ] Restart `.\livingworld.exe --config config/config.yml` and reconnect both clients:
  - Placed blocks (including ladder and directional vines) and Chest contents are preserved.
  - Player positions and exact XP level (`19`, `550` total XP) are preserved.

---

## 9. Troubleshooting Notes

| Symptom | Likely Cause | Fix / Workaround |
| :--- | :--- | :--- |
| **Port already in use (`25565`, `19132`, or `25567`)** | Stale `livingworld.exe` or another Minecraft server is bound to the port. | On Windows: `Get-NetTCPConnection -LocalPort 25565,25567` and `Get-NetUDPEndpoint -LocalPort 19132`; stop the conflicting process or change ports in a local config copy. |
| **Bedrock on Windows cannot reach `127.0.0.1:19132`** | Windows UWP/GDK loopback isolation blocks local connections. | Run `CheckNetIsolation LoopbackExempt -a -n="Microsoft.MinecraftUWP_8wekyb3d8bbwe"` in an elevated PowerShell (or connect via the host LAN IPv4 address). |
| **Bedrock `Rabbit` / `InitialConnection-58` error** | Outdated binary or corrupted/legacy resource pack in `packs/`. | Rebuild from `c0cff80` (`goose build -o livingworld.exe livingworld.goose`), confirm `packs/` has no quarantined `v1.0.4`/`v1.0.5` `.mcpack`, and retry. |
| **Bedrock chunk loading stalls at spawn** | High `bedrock.viewDistance` (`10`) during synchronous SteelMC (`steel_bridge.dll`) Overworld generation. | Lower `bedrock.viewDistance` to `6`–`8` in a local config copy, or test `world.type: superflat` first to isolate transport vs worldgen latency. |
| **No hostile mobs / no drowning damage** | Default [`config/config.yml`](../config/config.yml) sets `world.difficulty: peaceful`. | Launch with `LW_DIFFICULTY=normal` (PowerShell: `$env:LW_DIFFICULTY="normal"`). |
| **3rd player rejected ("Server is full")** | Default [`config/config.yml`](../config/config.yml) sets `java.maxPlayers: 2` and `bedrock.maxPlayers: 2`. | Increase `maxPlayers` in a local config copy (do not commit local overrides). |
| **BossEvent cooldown HUD does not appear on Bedrock** | Pack not placed in `packs/` / `resourcePacks.entries`, server not restarted, or `mechanics.mode` set to `bedrock`. | Verify `packs/livingworld_bedrock_boss_cooldown.mcpack` exists, `mechanics.mode` is `java`, and restart `livingworld.exe`. Confirm the pack is `v2.3.0` (`--boss --check`), not quarantined `v1.0.5`. |
| **Vines invisible on Bedrock or player cannot climb** | Running a binary built before `01daa74` / `c0cff80`. | Rebuild from `c0cff80` or later (`git log -1 --oneline` should include `c0cff80`). |

---

## 10. Manual Test Run Sign-Off

| Field | Value |
| :--- | :--- |
| **Date / Tester** | *(fill in)* |
| **Git Commit SHA** | `c0cff80` *(or tested SHA)* |
| **Java Retail Client** | `26.3` (Protocol `777`) — `[ ] PASS` / `[ ] FAIL` |
| **Bedrock Retail Client** | `26.66` / `1.26.65`+ (Protocol `2225`) — `[ ] PASS` / `[ ] FAIL` |
| **BossEvent Cooldown HUD `v2.3.0`** | `[ ] PASS` / `[ ] FAIL` / `[ ] SKIPPED` |
| **Crossplay & Persistence** | `[ ] PASS` / `[ ] FAIL` |
| **Notes / Issues Filed** | *(fill in)* |
