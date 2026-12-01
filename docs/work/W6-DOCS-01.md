# W6-DOCS-01 Work Log — Manual Smoke-Test Checklist & Relative Doc Link Audit

- **Work Package:** `W6-DOCS-01`
- **Branch:** `wp/w6-docs-01`
- **Baseline:** `main @ c0cff80`
- **Owned Paths:**
  - `docs/MANUAL_SMOKE_TEST.md`
  - `docs/work/W6-DOCS-01.md`

---

## 1. Accuracy Verification Against `c0cff80`

Cross-checked `docs/MANUAL_SMOKE_TEST.md` against `livingworld.goose`, `config/config.yml`, `tools/codegen/gen_bedrock_cooldown_pack.py`, `README.md`, `docs/PARITY.md`, `docs/BEDROCK_E2E_REPORT.md`, `tools/README.md`, and commits `01daa74` and `c0cff80`:

- **Target Versions & Protocols:**
  - Java Edition: `26.3` ("Wilderness Bound"), Protocol `777`, Data Version `5023`, Data Pack `121.0`, Resource Pack `97.1`, TCP port `25565`.
  - Bedrock Edition: `26.66` (`1.26.66`), Protocol `2225`, NetherNet LAN/HTTP signaling (`/v1/join`, `/v1/join/{networkId}`) + RakNet v11, UDP/TCP port `19132` (retail `1.26.65`+ / `26.66` clients).
- **Build & CLI Flags (`livingworld.goose`):**
  - `goose build -o livingworld.exe livingworld.goose` (Windows) / `-o livingworld` (Linux/macOS).
  - Verified flags: `--version` / `-v`, `--config <path>` (default `config/config.yml`), `--no-tui`, `--debug-chunks`, `--ticks <n>`, `--trace-damage`, `--bench-metrics`, `--bench-profile`.
  - Noted default `world.difficulty: peaceful` and `maxPlayers: 2` in `config/config.yml` and documented `LW_DIFFICULTY=normal` override for combat/mobs/drowning checks.
- **Vines & Ladders Climbing (`01daa74`, `c0cff80`):**
  - Added dedicated Section 5 validating Bedrock `CAN_CLIMB` (`01daa74`) on ladders and vines plus directional vine placement state (`resolve_placement_state` in `src/gameplay/blocks.goose`, `c0cff80`, preventing invisible Java state `10123` on Bedrock) across all 4 wall faces and ceiling underside.
- **BossEvent Cooldown HUD (`v2.3.0`, `livingworld_bedrock_boss_cooldown.mcpack`):**
  - Documented exact generation and check commands (`python -X utf8 tools/codegen/gen_bedrock_cooldown_pack.py --boss --download` and `--boss --check`), output path (`.cache/bedrock-cooldown-boss/livingworld_bedrock_boss_cooldown.mcpack`), UUID (`8f3c5a1b-4d2e-49a7-9c12-6e8b3f4a0d51`), `Crosshair` / `Hotbar` subpacks, edition isolation (zero Java pack offers), quarantine warning for `v1.0.4`/`v1.0.5` (`7c2f4b8e-91d4-4e6a-b5c3-2a8f0d1e9b47`), and post-test `packs/` cleanup.

---

## 2. Checklist Coverage in `docs/MANUAL_SMOKE_TEST.md`

All required retail Java `26.3` + Bedrock `26.66` smoke areas are covered with step-by-step instructions, expected observable behaviors, pass/fail checkboxes, troubleshooting notes, and a run sign-off table:

| Section | Coverage |
| :--- | :--- |
| **0. Build, Config & Server Startup** | Native build, `--version`, TUI (`01daa74` history) & `--no-tui` boot, ports `25565`/`19132`, `LW_DIFFICULTY=normal` override |
| **1. Login (Java 26.3 & Bedrock 26.66)** | Java SLP/Login/Configuration/KnownPacks/tab list; Bedrock LAN/NetherNet `Rabbit / InitialConnection-58` regression, `StartGame`, `viewDistance` streaming note |
| **2. Movement & Physics** | Walk/sprint/jump/sneak/swim on both editions, `BUG-DROWN-SOUND-01` 20-tick drowning feedback, localized commands (`01daa74`) |
| **3. Block Break & Place** | Tool vs hand breaking, drops, placement orientation, support/gravity blocks, redstone/fire, Bedrock `huge_mushroom_bits` (`49d7972`) |
| **4. Chest, Furnace & Workstations** | Chest, Barrel, Furnace smelting, 3×3 Crafting Table on both editions; Anvil, Brewing Stand, Enchanting Table on Java |
| **5. Vines & Ladders Climbing** | Ladder & directional vine placement (4 wall faces + overhang, `c0cff80`) and climbing/sneak-hold (`01daa74` `CAN_CLIMB`) on both editions |
| **6. BossEvent Cooldown HUD (`v2.3.0`)** | `--boss --download` / `--boss --check`, `livingworld_bedrock_boss_cooldown.mcpack` opt-in, edition isolation, crosshair/hotbar rendering, quarantine warning, cleanup |
| **7. Crossplay (Java + Bedrock Together)** | Simultaneous join, mutual visibility/climbing poses, bidirectional block/vine edits, cross-edition Chest/Furnace, combat, chat/weather/time |
| **8. Persistence & Clean Shutdown** | Chest contents, placed ladders/vines, XP level `19` (`550` XP), `stop` / Ctrl+C clean save and reload |
| **9. Troubleshooting Notes** | Port conflicts, Windows UWP/GDK loopback exemption, `Rabbit / InitialConnection-58`, `viewDistance` stalls, `peaceful` default, `maxPlayers`, HUD & vine troubleshooting |
| **10. Manual Test Run Sign-Off** | Tester/date/SHA pass/fail sign-off table |

---

## 3. Python Relative Markdown Link Check Results

Ran a custom Python link checker (in isolated scratch dir `.cache/tmp/lw/W6-DOCS-01/check_links.py`) skipping fenced/inline code blocks and verifying both relative file targets and GFM heading anchors across `README.md`, `docs/*.md` (top-level), and `docs/**/*.md` (full docs tree, including `docs/MANUAL_SMOKE_TEST.md` and `docs/work/W6-DOCS-01.md`):

| Scope | Files Scanned | Total Links | External Links | Relative File Links | Intra-File Anchors | Broken Links |
| :--- | ---: | ---: | ---: | ---: | ---: | ---: |
| `README.md` + `docs/*.md` | `25` | `58` | `25` | `22` | `11` | **`0`** |
| `README.md` + `docs/**/*.md` | `195` | `163` | `130` | `22` | `11` | **`0`** |

- **Broken links inside owned paths:** `0`
- **Broken links outside owned paths:** `0`
- **Non-owned path note:** No broken links were found anywhere in `README.md` or `docs/**/*.md`.

---

## 4. Blockers & Interface Change Requests

- **Blockers:** None.
- **Interface Change Requests (ICRs):** None.
