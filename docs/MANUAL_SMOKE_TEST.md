# LivingWorld-New Manual Smoke-Test Checklist (Java 26.3 & Bedrock 26.66)

> **Targets**: Minecraft Java Edition **`26.3`** (Protocol `777`, Data Version `5023`) and Minecraft Bedrock Edition **`26.66`** (`1.26.66`, Protocol `2225`, NetherNet LAN/HTTP signaling).
> **Note**: Desktop GUI automation is not used in CI; execute this checklist manually with retail Java `26.3` and Bedrock `26.66` clients against a fresh build (`goose build livingworld.goose -o livingworld.exe`).

## 0. Build & Server Boot
- [ ] Run `goose build livingworld.goose -o livingworld.exe` (0 errors, 0 warnings).
- [ ] Start `.\livingworld.exe` and verify logs show:
  - Java TCP listening on `25565` (reporting `26.3` / protocol `777`).
  - Bedrock UDP/RakNet + NetherNet HTTP signaling on `19132` (`/v1/join`, reporting `1.26.66` / protocol `2225`).
  - No legacy version strings (`1.21.*`, `1.26.40`) in MOTD or server status ping.

## 1. Retail Java Edition `26.3` Client Smoke
- [ ] **Server List Ping & Join**: Server appears as `26.3` (green checkmark), client joins cleanly without disconnect or registry/KnownPacks error, chunks render around spawn, tab list shows player name/ping.
- [ ] **Movement & Physics**: Walk, sprint, jump, sneak, swim in water, climb ladder/vines, check smooth movement with zero snapback.
- [ ] **Drowning Sound (`BUG-DROWN-SOUND-01`)**: Submerge in Survival until air bubbles deplete; confirm drowning hurt sound & animation play on **every** 20-tick drowning damage hit (not only once).
- [ ] **Block Break, Place & Support**: Break dirt/stone/wood with matching tools vs hand; verify drop pickup, block placement, torches/carpets breaking when support block is removed, sand/gravel/anvil falling (and falling anvil damaging survival player).
- [ ] **Redstone & Fire**: Toggle lever/stone button next to a Redstone Lamp (lamp turns off after 4 ticks), test repeater/comparator/piston/observer, ignite planks with flint & steel and confirm fire ticks/spreads.
- [ ] **Containers, Crafting & Enchanting**:
  - Open Crafting Table (3×3 craft), Chest, Barrel, Furnace (smelt raw iron with coal), Anvil (rename/repair), Brewing Stand, and Enchanting Table (verify 3 enchantment tier costs & lapis slot populate cleanly).
- [ ] **Commands & Gamerules**: Run `/gamemode survival`, `/gamemode creative`, `/tp`, `/give @s diamond_sword`, `/enchant @s sharpness 5`, `/enchant @s lunge 3`, `/time set 1000`, `/weather rain`, `/weather clear`, `/gamerule fall_damage false`, `/gamerule random_tick_speed 3`, `/title @s title "Hello"`, `/worldborder set 200`.
- [ ] **Combat & Mobs**: Summon/engage a hostile mob (zombie/skeleton), verify melee cooldown, crit particles/sound, knockback, shield blocking, and loot/XP drops.

## 2. Retail Bedrock Edition `26.66` Client Smoke (NetherNet)
- [ ] **LAN Discovery & NetherNet Handshake (`Rabbit / InitialConnection-58` Regression Check)**:
  - Launch retail Bedrock (`1.26.66` Windows GDK / mobile / console) on LAN.
  - Connect to `LivingWorld` via NetherNet (`Transport: NetherNet:2225`).
  - Confirm `GET /v1/join` + `POST /v1/join/{id}` SDP (with `x5u` P-384 SPKI & media-level fingerprint), STUN/ICE, DTLS 1.2, and SCTP complete cleanly with **no `Rabbit` / `InitialConnection-58` error**.
- [ ] **Resource Pack & Spawn**: Accept optional/required Bedrock pack (`livingworld_bedrock_boss_cooldown.mcpack` if present), complete `StartGame`, receive chunks, and spawn cleanly on solid ground.
- [ ] **Bedrock Core Gameplay**: Move, break/place blocks, open Chest/Furnace/Crafting Table, take drowning damage underwater (verify hurt sound/flash repeats every 20 ticks), and verify Java-style attack cooldown HUD (if cooldown pack enabled) renders cleanly without controller-glyph artifacts.

## 3. Java + Bedrock Crossplay Verification
- [ ] **Mutual Visibility**: Join simultaneously with 1 Java `26.3` client and 1 Bedrock `26.66` client; confirm both players see each other's position, head rotation, arm swing, held item, and armor.
- [ ] **Cross-Edition World & Containers**: Place/break blocks on one edition and confirm immediate update on the other; put items into a Chest on Java and withdraw them on Bedrock (and vice versa).
- [ ] **Chat, Titles & Weather**: Send chat from both editions, run `/weather rain` and `/time set 13000`, and confirm both clients stay synchronized.

## 4. Persistence & Clean Shutdown
- [ ] Place a Chest with items, gain XP (`/xp add @s 550`), and disconnect both clients.
- [ ] Stop server cleanly (`stop` / Ctrl+C), restart `.\livingworld.exe`, and reconnect: confirm world edits, Chest contents, player position, and exact XP level (`19`, `550` total XP) are preserved.
