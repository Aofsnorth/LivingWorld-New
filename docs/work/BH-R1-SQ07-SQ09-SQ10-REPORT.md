# Bug-Hunter Round 1 Adversarial Audit Report — Squads SQ07, SQ09 & SQ10 (Wave A)

- **Task**: Wave A — Read-Only Static & Adversarial Audit (Build-Free)
- **Squads**: SQ07 (Containers/Commands/Permissions), SQ09 (Performance/Memory), SQ10 (Crossplay/Extensions/CI)
- **Baseline Commit**: `3fee7e9` (dirty working tree containing un-committed W14/W15/W16 edits; audited against working-tree state)
- **Deduplication Baseline**: `docs/work/bugs.json` (`BH-R1-001`..`BH-R1-059`) + cross-squad signatures

## Executive Summary

| Squad | Raw Candidates | Confirmed (`root_cause_identified`) | Suspected (`triaged`) | P0 | P1 | P2 | P3 |
|---|---:|---:|---:|---:|---:|---:|---:|
| SQ07 — Containers, Workstations, Commands & Permissions | 44 | 44 | 0 | 1 | 16 | 24 | 3 |
| SQ09 — Performance, Memory & Tick Loop Efficiency | 18 | 18 | 0 | 0 | 6 | 10 | 2 |
| SQ10 — Crossplay, Extensions, Difftest Oracle & CI/Workflows | 37 | 37 | 0 | 0 | 7 | 20 | 10 |
| **Total** | 99 | 99 | 0 | 1 | 29 | 54 | 15 |

### Priority Highlights (P0 & Selected P1)

- **P0 (`BH-R1-CAND-SQ07CD-01` -> `BH-R1-204`)**: /perm group/grant/set/revoke/unset/bypass omit caller-rank, group-weight, and wildcard guards allowing OP-3 escalation to owner (`src/command/handlers/admin.goose:422`, `src/command/handlers/admin.goose:440`).
- **P1 (`BH-R1-CAND-SQ07AB-01` -> `BH-R1-182`)**: Java container click and drag omit reach and block-existence checks, and breaking containers never closes open windows (`src/protocol/java/play_actions_containers.goose:536`, `src/protocol/java/play_actions_slots.goose:185`).
- **P1 (`BH-R1-CAND-SQ07AB-02` -> `BH-R1-183`)**: Opening a Crafting Table or Enchanting Table wipes existing craft_grid or enchant_slots items without returning them (`src/protocol/java/play_world_interact.goose:190`, `src/protocol/java/play_world_interact.goose:198`).
- **P1 (`BH-R1-CAND-SQ07AB-03` -> `BH-R1-184`)**: Death drop omits c.enchant_slots[0..1] and respawn/dimension-change reset open_window_id without returning transient slots (`src/protocol/java/transport_damage.goose:103`, `src/protocol/java/transport_damage.goose:129`).
- **P1 (`BH-R1-CAND-SQ07AB-04` -> `BH-R1-185`)**: Enchanting Table consumes XP levels and lapis without applying any enchantment or converting book to enchanted_book (`src/protocol/java/play_actions_enchant.goose:154`, `src/protocol/java/play_actions_enchant.goose:188`).
- **P1 (`BH-R1-CAND-SQ07AB-05` -> `BH-R1-186`)**: Brewing Stand tick_brewing_stand is unwired and g_java_brewing_stands is never persisted or cleared on block break (`src/gameplay/container/workstation_brewing.goose:482`, `src/protocol/java/play_actions_brewing.goose:25`).
- **P1 (`BH-R1-CAND-SQ07AB-06` -> `BH-R1-187`)**: Java container click and drag silently drop all interactions for 11 opened workstation and container menus (`src/protocol/java/play_actions_containers.goose:538`, `src/protocol/java/play_actions_slots.goose:187`).
- **P1 (`BH-R1-CAND-SQ07AB-07` -> `BH-R1-188`)**: Bedrock STACK_ACT_CRAFT_RECIPE destroys container-remainder items (buckets, glass bottles, bowls) (`src/protocol/bedrock/play_inventory_requests.goose:155`, `src/protocol/bedrock/play_inventory_requests.goose:156`).
- **P1 (`BH-R1-CAND-SQ07CD-02` -> `BH-R1-205`)**: /function is a non-executing stub that counts lines and falsely reports success without running commands, macros, or tags (`src/command/handlers/parity_ops.goose:71`, `src/command/handlers/parity_ops.goose:91`).
- **P1 (`BH-R1-CAND-SQ07CD-03` -> `BH-R1-206`)**: /schedule and /transfer append to unbounded global queues with zero tick-loop or protocol consumers (`src/command/handlers/parity_ops.goose:193`, `src/command/handlers/parity_ops.goose:224`).
- **P1 (`BH-R1-CAND-SQ07CD-04` -> `BH-R1-207`)**: Dynamic 5x4x5 proximity structure-chest classification lets players transmute unopened natural chests into high-tier loot (`src/protocol/java/play_world_interact.goose:259`, `src/protocol/java/play_world_interact.goose:261`).
- **P1 (`BH-R1-CAND-SQ07CD-05` -> `BH-R1-208`)**: Villager trading subsystem (villager::execute_trade) is completely unwired with zero protocol or server callers (`src/entity/villager/trading.goose:142`, `src/entity/villager/trading.goose:148`).
- **P1 (`BH-R1-CAND-SQ07CD-06` -> `BH-R1-209`)**: Multi-target selectors silently drop all targets after indices[0] for network action sync (/kick, /msg, /gamemode, /tp, /give, /item) and Java XpChange syncs sender (`src/command/handlers/admin.goose:255`, `src/command/handlers/admin.goose:257`).
- **P1 (`BH-R1-CAND-SQ07CD-07` -> `BH-R1-210`)**: /loot is a complete no-op stub that always reports 'Dropped 0 item(s)' without evaluating loot tables (`src/command/handlers/world.goose:613`, `src/command/handlers/world.goose:628`).
- **P1 (`BH-R1-CAND-SQ07CD-08` -> `BH-R1-211`)**: /enchant mutates persistent player-level EPF on any held item without storing enchantments on ItemStack (`src/command/handlers/player_inv.goose:556`, `src/command/handlers/player_inv.goose:583`).
- **P1 (`BH-R1-CAND-SQ07CD-09` -> `BH-R1-212`)**: dispatch_coexistence_route intercepts commands prior to all permission checks without passing sender or perms (`src/command/engine/dispatch_exec_cond.goose:331`, `src/command/engine/dispatch_exec_cond.goose:338`).
- **P1 (`BH-R1-CAND-SQ07CD-10` -> `BH-R1-213`)**: /ban-ip <player> uses case-sensitive username lookup and lacks online peer IP binding on Bedrock and console (`src/command/handlers/admin_bans.goose:104`, `src/command/handlers/admin_bans.goose:405`).
- **P1 (`BH-R1-CAND-SQ09-01` -> `BH-R1-226`)**: O(N^4) locator-bar waypoint sync with unconditional atan2(), per-receiver re-encoding, and never-shrinking link table (`src/protocol/java/waypoints.goose:56`, `src/protocol/java/waypoints.goose:159`).
- **P1 (`BH-R1-CAND-SQ09-02` -> `BH-R1-227`)**: Java movement batch prematurely flushed mid-poll() by footstep sounds and broadcast globally without dimension or tracking-range culling (`src/protocol/java/play_world_move.goose:110`, `src/protocol/java/play_world_move.goose:126`).
- **P1 (`BH-R1-CAND-SQ09-03` -> `BH-R1-060`)**: Bedrock flush_peer_ack_batch advances offset by merged record count instead of consumed sequence count, causing O(K^2) UDP ACK amplification (`src/protocol/bedrock/poll.goose:36`, `src/protocol/bedrock/poll.goose:92`).
- **P1 (`BH-R1-CAND-SQ09-04` -> `BH-R1-228`)**: Bedrock session.goose double-compresses all Flate-wrapped game packets in [256..16383] bytes (`src/protocol/bedrock/session.goose:27`, `src/protocol/bedrock/session.goose:144`).
- **P1 (`BH-R1-CAND-SQ09-05` -> `BH-R1-229`)**: Over-176 KiB JavaConn struct literals materialized on the call stack in java_proto::poll() accept path (`src/protocol/java/poll.goose:248`, `src/protocol/java/poll.goose:256`).
- **P1 (`BH-R1-CAND-SQ09-06` -> `BH-R1-230`)**: Permanent high-water-mark memory retention in RakNet (>=106.5 MiB) and NetherNet (>=14.5 MiB) peer buffers with pinned static zero templates (`src/protocol/bedrock/types.goose:48`, `src/protocol/bedrock/types.goose:58`).
- **P1 (`BH-R1-CAND-SQ10-01` -> `BH-R1-243`)**: pl9_encode_java_particle drops /particle force flag on the wire and zeros sy/sz speed components (`src/protocol/crossplay/chat_pl9.goose:323`, `src/protocol/crossplay/chat_pl9.goose:336`).
- **P1 (`BH-R1-CAND-SQ10-02` -> `BH-R1-244`)**: discover_local_packs drops final directory entry without trailing newline and fails to strip Windows CR (`src/protocol/resourcepack_auto.goose:160`, `src/protocol/resourcepack_auto.goose:167`).
- **P1 (`BH-R1-CAND-SQ10-03` -> `BH-R1-245`)**: ext_sidecar_build_cmd executes arbitrary unallowlisted ipc.runtime binaries and allows backslash/single-quote chars (`src/server/extension_host.goose:281`, `src/server/extension_host.goose:328`).
- **P1 (`BH-R1-CAND-SQ10-04` -> `BH-R1-246`)**: ext_host_discover_and_load auto-grants untrusted disk manifest capabilityMask without policy intersection (`src/server/extension_host.goose:553`, `src/server/extension_host.goose:590`).
- **P1 (`BH-R1-CAND-SQ10-05` -> `BH-R1-247`)**: Java263Bot never decodes chat packets, leaving chat_messages empty and masking Java parity diffs (`tools/difftest/difftest.py:257`, `tools/difftest/difftest.py:503`).
- **P1 (`BH-R1-CAND-SQ10-06` -> `BH-R1-248`)**: diff_snapshots omits player pos and xp_progress, and ContainerSetContent compares only slot count (`tools/difftest/difftest.py:675`, `tools/difftest/difftest.py:684`).
- **P1 (`BH-R1-CAND-SQ10-07` -> `BH-R1-249`)**: --edition crossplay executes Java then Bedrock sequentially on mutated world without cleanup, expectations, or CLI flags (`tools/difftest/difftest.py:2501`, `tools/difftest/difftest.py:2502`).

## SQ07 — Containers, Workstations, Commands & Permissions

### `BH-R1-CAND-SQ07AB-01` (`BH-R1-182`) — Java container click and drag omit reach and block-existence checks, and breaking containers never closes open windows
- **Severity**: `P1` | **Status**: `root_cause_identified` | **Module**: `protocol.java.play_actions_containers`
- **Locations**: `src/protocol/java/play_actions_containers.goose:536`, `src/protocol/java/play_actions_slots.goose:185`, `src/protocol/java/play_actions_container_workstations.goose:185`, `src/protocol/java/play_actions_slots.goose:212`, `src/protocol/java/play_world_break.goose:149`, `src/protocol/java/play_world_break.goose:178`
- **Signatures**: `protocol:java:container:missing_reach_and_block_still_valid` | `src/protocol/java/play_actions_containers.goose:handle_container_click:no_reach_or_block_check`
- **Expected**: Vanilla Java 26.3 AbstractContainerMenu.stillValid() enforces reach distance and verifies the block entity still exists, force-closing open menus when out of range or broken.
- **Observed**: has_open_win only verifies open_window_id and dimension equality; Player A can operate containers from arbitrary distance, and after break-triggered remove_chest_dim/remove_furnace_dim, clicking calls ensure_chest_dim/ensure_furnace_dim and recreates a ghost container at empty air coordinates, trapping inserted items.
- **Root Cause**: play_actions_containers.goose:536 and play_actions_slots.goose:185 omit distance and world block checks, play_world_break.goose never closes viewers' open_window_id or sends CB_PLAY_CLOSE_CONTAINER, and click/drag handlers call ensure_* instead of find_*.
- **Reproduction**: Open a chest, shulker box, furnace, or brewing stand as Player A on Java 26.3. -> Have Player A walk far outside container reach (or have Player B break the container block while Player A keeps the window open). -> Send SB_PLAY_CONTAINER_CLICK or QUICK_CRAFT drag packets from Player A to insert or withdraw items.
- **Notes**: bucket=confirmed; category=container.security_and_loss; proposed_fix=Validate squared reach distance and expected block type on tick and click/drag, switch click/drag to find_*_dim, and send CB_PLAY_CLOSE_CONTAINER + handle_container_close to all viewers when a container block is broken.

### `BH-R1-CAND-SQ07AB-02` (`BH-R1-183`) — Opening a Crafting Table or Enchanting Table wipes existing craft_grid or enchant_slots items without returning them
- **Severity**: `P1` | **Status**: `root_cause_identified` | **Module**: `protocol.java.play_world_interact`
- **Locations**: `src/protocol/java/play_world_interact.goose:190`, `src/protocol/java/play_world_interact.goose:198`, `src/protocol/java/play_world_interact.goose:344`, `src/protocol/java/play_world_interact.goose:352`
- **Signatures**: `protocol:java:container:reopen_wipes_craft_and_enchant_slots` | `src/protocol/java/play_world_interact.goose:open_screen:unrefunded_transient_slot_wipe`
- **Expected**: Server closes any prior container menu via handle_container_close, returning cursor/crafting/enchanting items to inventory or dropping leftovers into the world before clearing slots.
- **Observed**: play_world_interact.goose:198 overwrites all 9 c.craft_grid slots with empty_stack() and line 352 overwrites c.enchant_slots[0..1] with empty_stack() without refunding or dropping prior items, silently deleting them.
- **Root Cause**: Container-open branches in play_world_interact.goose call close_open_barrel_for_conn and overwrite c.open_window_id directly instead of calling handle_container_close (or flushing transient slots).
- **Reproduction**: Place items into the 2x2 inventory crafting grid (or a Crafting Table 3x3 grid / Enchanting Table slots 0..1). -> Without first sending ContainerClose, send UseItemOn targeting a crafting_table (or enchanting_table). -> Observe player inventory, ground drops, and opened screen contents.
- **Notes**: bucket=confirmed; category=container.item_loss; proposed_fix=Return/drop existing c.craft_grid and c.enchant_slots items before overwriting c.open_window_id or clearing those arrays on container open.

### `BH-R1-CAND-SQ07AB-03` (`BH-R1-184`) — Death drop omits c.enchant_slots[0..1] and respawn/dimension-change reset open_window_id without returning transient slots
- **Severity**: `P1` | **Status**: `root_cause_identified` | **Module**: `protocol.java.transport_damage`
- **Locations**: `src/protocol/java/transport_damage.goose:103`, `src/protocol/java/transport_damage.goose:129`, `src/protocol/java/poll.goose:339`, `src/protocol/java/respawn.goose:75`, `src/protocol/java/play_actions_chat.goose:504`
- **Signatures**: `protocol:java:enchant:death_and_dimchange_skip_enchant_slots` | `src/protocol/java/transport_damage.goose:drop_conn_transient_items:missing_enchant_slots`
- **Expected**: On death with keepInventory=false, all transient menu slots (cursor, craft_grid, enchant_slots) drop at the death location and clear; on dimension change or respawn with keepInventory=true, transient items return to inventory or drop.
- **Observed**: drop_conn_transient_items drops c.cursor and c.craft_grid but skips c.enchant_slots[0..1]. Respawn and dimension teleport clear open_window_id = 0 without flushing transient slots, letting players smuggle gear/lapis past keepInventory=false or silently losing them on next table open.
- **Root Cause**: transport_damage.goose:103 lacks the c.enchant_slots loop present in handle_container_close and disconnect_java_conn; respawn.goose:75 and play_actions_chat.goose:504 zero open_window_id without calling handle_container_close.
- **Reproduction**: With gamerule keepInventory=false, open an Enchanting Table and place a tool in slot 0 and 64 lapis in slot 1. -> Die without closing the Enchanting Table and respawn (or change dimensions via /tp while a Crafting/Enchanting Table is open). -> Disconnect and reconnect to receive the smuggled items back via poll.goose disconnect refund, or open another Enchanting Table to lose them.
- **Notes**: bucket=confirmed; category=container.item_loss_and_smuggle; proposed_fix=Drop/clear c.enchant_slots[0..1] in drop_conn_transient_items (and close open barrels/windows on death, respawn, and cross-dimension teleport via handle_container_close).

### `BH-R1-CAND-SQ07AB-04` (`BH-R1-185`) — Enchanting Table consumes XP levels and lapis without applying any enchantment or converting book to enchanted_book
- **Severity**: `P1` | **Status**: `root_cause_identified` | **Module**: `protocol.java.play_actions_enchant`
- **Locations**: `src/protocol/java/play_actions_enchant.goose:154`, `src/protocol/java/play_actions_enchant.goose:188`, `src/protocol/java/play_actions_enchant.goose:193`, `src/gameplay/item/registry.goose:77`
- **Signatures**: `protocol:java:enchant:consumes_xp_lapis_without_enchanting` | `src/protocol/java/play_actions_enchant.goose:handle_container_btn_click:noop_item_mutation`
- **Expected**: Enchanting deducts (btn_id + 1) XP levels and lapis, attaches the rolled EnchantSet to the item, converts minecraft:book into minecraft:enchanted_book, preserves durability metadata, and clears offers because the item is now enchanted.
- **Observed**: handle_container_btn_click deducts XP levels and lapis, rerolls the enchantment seed, resends unchanged c.enchant_slots[0] using encode_set_container_slot (which also omits durability), and refreshes 3 new offers on the still-unenchanted item, allowing repeated XP/lapis burn with zero enchantment applied.
- **Root Cause**: ItemStack (src/gameplay/item/registry.goose:77) has no enchantment storage field, and handle_container_btn_click (play_actions_enchant.goose:154..196) never mutates c.enchant_slots[0] or converts book -> enchanted_book before rerolling and resending.
- **Reproduction**: Open an Enchanting Table with >= 30 XP levels, place an unenchanted tool or minecraft:book in slot 0 and lapis lazuli in slot 1. -> Click enchantment button 0, 1, or 2 (SB_PLAY_CONTAINER_BUTTON_CLICK). -> Inspect slot 0, XP level, lapis count, and refreshed enchantment offers.
- **Notes**: bucket=confirmed; category=enchanting.loss; proposed_fix=Attach enchantments to ItemStack (or side-table keyed by slot/id), apply select_enchantments_java output, convert minecraft:book to minecraft:enchanted_book, and send encode_set_container_slot_stack; distinct from BH-R1-001 (open SetContent).

### `BH-R1-CAND-SQ07AB-05` (`BH-R1-186`) — Brewing Stand tick_brewing_stand is unwired and g_java_brewing_stands is never persisted or cleared on block break
- **Severity**: `P1` | **Status**: `root_cause_identified` | **Module**: `gameplay.container.workstation_brewing`
- **Locations**: `src/gameplay/container/workstation_brewing.goose:482`, `src/protocol/java/play_actions_brewing.goose:25`, `src/protocol/java/play_world_break.goose:139`, `src/gameplay/container/codec_v3.goose:74`
- **Signatures**: `gameplay:container:brewing:unwired_tick_persistence_and_break` | `src/gameplay/container/workstation_brewing.goose:tick_brewing_stand:zero_callers_and_unpersisted_global`
- **Expected**: Brewing advances each tick via tick_brewing_stand (completing in 400 ticks), persists across restarts, drops all 5 slots when broken, and initializes empty when a new stand is placed.
- **Observed**: tick_brewing_stand has zero callers across src/ so brewing never starts; breaking the stand drops none of its bottles/ingredient/fuel and leaves the entry active in g_java_brewing_stands (resurrecting old items if another stand is placed there); server restart wipes all brewing stand items.
- **Root Cause**: Brewing stand state lives in module-local g_java_brewing_stands (play_actions_brewing.goose:25) outside container::Store, disconnected from the server tick loop, codec_v3.goose persistence, and play_world_break.goose drop/remove handling.
- **Reproduction**: Place a Brewing Stand on Java 26.3, insert water bottles, nether wart, and blaze powder, and wait > 400 ticks. -> Break the Brewing Stand (or restart the server with persistence enabled). -> Re-place a Brewing Stand at the exact same coordinates and open it.
- **Notes**: bucket=confirmed; category=brewing.lifecycle_and_loss; proposed_fix=Move brewing stands into container::Store, serialize in codec_v3, tick via tick_brewing_stand and sync brew_ticks/fuel_uses/slots to open viewers, and drop+remove on block break; distinct from BH-R1-041 (comparator readout).

### `BH-R1-CAND-SQ07AB-06` (`BH-R1-187`) — Java container click and drag silently drop all interactions for 11 opened workstation and container menus
- **Severity**: `P1` | **Status**: `root_cause_identified` | **Module**: `protocol.java.play_actions_containers`
- **Locations**: `src/protocol/java/play_actions_containers.goose:538`, `src/protocol/java/play_actions_slots.goose:187`, `src/protocol/java/play_world_interact.goose:425`, `src/world/interact/functional_types.goose:104`, `src/gameplay/container/workstation_anvil.goose:105`, `src/gameplay/container/workstations.goose:244`, `src/gameplay/container/workstations.goose:1017`
- **Signatures**: `protocol:java:container:unhandled_workstation_menu_clicks` | `src/protocol/java/play_actions_containers.goose:handle_container_click:missing_workstation_dispatch`
- **Expected**: Server processes clicks and drags for every opened menu type, wiring Anvil/Smithing/Grindstone/Stonecutter/Beacon engines and Hopper/Dispenser/Dropper/Crafter block entity inventories.
- **Observed**: handle_container_click and handle_quick_craft_drag only dispatch crafting, generic_9x3/shulker_box, furnace/blast_furnace/smoker, enchanting (click only, no drag), and brewing_stand. Every click in the other 11 menus increments state_id and silently returns with zero slot update or resync, leaving client UI permanently desynced. anvil_process, smithing_process, and stonecutter_process have zero callers across src/.
- **Root Cause**: play_world_interact.goose:425 opens menus returned by workstation_menu_info (functional_types.goose:104), but play_actions_containers.goose and play_actions_slots.goose have no dispatch branches for menu types 6, 7, 8, 9, 15, 16, 18, 21, 23, 24 (nor generic_9x6 double chests).
- **Reproduction**: On Java 26.3, right-click an Anvil, Smithing Table, Grindstone, Stonecutter, Loom, Cartography Table, Beacon, Hopper, Dispenser, Dropper, or Crafter. -> After OpenScreen succeeds, click or drag any item in the container or player inventory slots.
- **Notes**: bucket=confirmed; category=container.workstations; proposed_fix=Implement click/drag/button/rename handlers for Hopper, Dispenser/Dropper, Crafter, Anvil, Smithing, Grindstone, Stonecutter, Loom, Cartography, and Beacon (and resync client slots on unsupported menus); distinct from BH-R1-002 (open SetContent).

### `BH-R1-CAND-SQ07AB-07` (`BH-R1-188`) — Bedrock STACK_ACT_CRAFT_RECIPE destroys container-remainder items (buckets, glass bottles, bowls)
- **Severity**: `P1` | **Status**: `root_cause_identified` | **Module**: `protocol.bedrock.play_inventory_requests`
- **Locations**: `src/protocol/bedrock/play_inventory_requests.goose:155`, `src/protocol/bedrock/play_inventory_requests.goose:156`, `src/gameplay/crafting/helpers.goose:310`
- **Signatures**: `protocol:bedrock:crafting:missing_container_remainders` | `src/protocol/bedrock/play_inventory_requests.goose:craft_recipe:no_remaining_item_refund`
- **Expected**: Empty container remainders (minecraft:bucket for milk/water/lava/powder_snow buckets, minecraft:glass_bottle for honey_bottle/dragon_breath, minecraft:bowl for stews) remain in emptied grid slots or return to player inventory/world drops.
- **Observed**: The Bedrock crafting branch decrements/clears craft_grid[i] directly without calling crafting::craft_once_with_remainders or crafting_remaining_item, permanently deleting all bucket/bottle/bowl remainders.
- **Root Cause**: play_inventory_requests.goose:155..220 consumes craft_grid slots in a raw loop using only crafting::preview_stacks instead of delegating to crafting::craft_once_with_remainders.
- **Reproduction**: On Bedrock 26.66, craft Cake (3 milk_bucket + 2 sugar + egg + 3 wheat), Honey Block (4 honey_bottle), or Sugar from honey_bottle via ItemStackRequest CraftRecipe / CraftRecipeAuto. -> Inspect the crafting grid and player inventory after crafting.
- **Notes**: bucket=confirmed; category=crafting.item_loss; proposed_fix=Use crafting::craft_once_with_remainders in STACK_ACT_CRAFT_RECIPE/AUTO and return extra remainders for stacked ingredients to player inventory or drops.

### `BH-R1-CAND-SQ07AB-08` (`BH-R1-189`) — Unchecked else fallthrough treats THROW, SWAP, and CLONE clicks as PICKUP across container handlers
- **Severity**: `P2` | **Status**: `root_cause_identified` | **Module**: `protocol.java.play_actions_container_workstations`
- **Locations**: `src/protocol/java/play_actions_containers.goose:157`, `src/protocol/java/play_actions_containers.goose:205`, `src/protocol/java/play_actions_container_workstations.goose:155`, `src/protocol/java/play_actions_container_workstations.goose:292`, `src/protocol/java/play_actions_container_workstations.goose:349`, `src/protocol/java/play_actions_container_workstations.goose:387`, `src/protocol/java/play_actions_container_workstations.goose:406`, `src/protocol/java/play_actions_container_workstations.goose:425`, `src/protocol/java/play_actions_container_workstations.goose:476`, `src/protocol/java/play_actions_container_workstations.goose:485`, `src/protocol/java/play_actions_container_workstations.goose:569`, `src/protocol/java/play_actions_container_workstations.goose:586`, `src/protocol/java/play_actions_brewing.goose:132`, `src/protocol/java/play_actions_brewing.goose:162`, `src/protocol/java/play_actions_brewing.goose:178`, `src/protocol/java/play_actions_brewing.goose:240`
- **Signatures**: `protocol:java:container:unchecked_else_click_mode_fallthrough` | `src/protocol/java/play_actions_container_workstations.goose:click_dispatch:bare_else_pickup_fallthrough`
- **Expected**: Each ClickType mode executes its Vanilla semantics (THROW drops 1/stack, SWAP exchanges with hotbar 0..8 or offhand 40, CLONE copies full stack in Creative only), and unknown modes/buttons are rejected with slot resync.
- **Observed**: Bare else branches execute apply_slot_click(..., button) (or craft/take output to cursor): pressing hotbar key 2 (mode=2, button=1) splits stacks as a right-click, pressing Q (mode=4) moves items to cursor instead of dropping, and pressing F (mode=2, button=40) or CLONE (mode=3) on furnace/crafting output grabs output onto cursor instead of swapping/cloning.
- **Root Cause**: Container slot handlers guard only CLICK_MODE_QUICK_MOVE (and selectively THROW/SWAP) before falling through to an unguarded else branch instead of explicitly checking mode == CLICK_MODE_PICKUP.
- **Reproduction**: Open a Furnace, Enchanting Table, Brewing Stand, or Crafting Table on Java 26.3. -> Hover over a grid/input/fuel/ingredient/player slot and press Q (CLICK_MODE_THROW), 1..9 or F (CLICK_MODE_SWAP), or middle-click (CLICK_MODE_CLONE). -> Hover over Crafting output slot 0 or Furnace output slot 2 and press F (SWAP button 40) or middle-click (CLONE).
- **Notes**: bucket=confirmed; category=container.click_mode_desync; proposed_fix=Guard PICKUP branches with mode == CLICK_MODE_PICKUP && (button == 0 || button == 1), implement THROW/SWAP (incl. offhand 40)/CLONE (Creative) uniformly across container handlers, and resync on invalid modes.

### `BH-R1-CAND-SQ07AB-09` (`BH-R1-190`) — Java container click and drag allow win_id == 0 player-inventory actions while a container window is open
- **Severity**: `P2` | **Status**: `root_cause_identified` | **Module**: `protocol.java.play_actions_containers`
- **Locations**: `src/protocol/java/play_actions_containers.goose:536`, `src/protocol/java/play_actions_containers.goose:542`, `src/protocol/java/play_actions_slots.goose:185`, `src/protocol/java/play_actions_slots.goose:190`
- **Signatures**: `protocol:java:container:win_id_zero_accepted_while_window_open` | `src/protocol/java/play_actions_containers.goose:handle_container_click:unguarded_is_player_win`
- **Expected**: Vanilla ServerGamePacketListenerImpl.handleContainerClick rejects any packet whose containerId != player.containerMenu.containerId when a non-zero container menu is open.
- **Observed**: is_player_win = (win_id == 0) is true regardless of c.open_window_id, allowing armor/offhand manipulation while a chest is open and mutating c.craft_grid[0..3] as a 2x2 grid concurrently with an open 3x3 Crafting Table sharing c.craft_grid[0..8].
- **Root Cause**: play_actions_containers.goose:542 and play_actions_slots.goose:190 omit && c.open_window_id == 0 on is_player_win.
- **Reproduction**: Open a Crafting Table (or Chest/Furnace) so c.open_window_id > 0. -> Without closing it, send SB_PLAY_CONTAINER_CLICK or QUICK_CRAFT drag with container_id = 0 targeting slots 1..4 (2x2 crafting grid), 5..8 (armor), or 45 (offhand).
- **Notes**: bucket=confirmed; category=container.click_mode_desync; proposed_fix=Change is_player_win to win_id == 0 && c.open_window_id == 0 in both handle_container_click and handle_quick_craft_drag.

### `BH-R1-CAND-SQ07AB-10` (`BH-R1-191`) — Helmet armor slot accepts stacks of 64 carved pumpkins or mob heads on PICKUP and SWAP clicks
- **Severity**: `P2` | **Status**: `root_cause_identified` | **Module**: `protocol.java.play_actions_containers`
- **Locations**: `src/protocol/java/play_actions_containers.goose:307`, `src/protocol/java/play_actions_containers.goose:321`, `src/protocol/java/play_actions_quickmove.goose:84`
- **Signatures**: `protocol:java:inventory:overstacked_helmet_armor_slot` | `src/protocol/java/play_actions_containers.goose:handle_player_or_crafting_click:missing_armor_max_stack_1`
- **Expected**: Vanilla ArmorSlot.getMaxStackSize() == 1 limits equipped stack size to 1: left-click deposits 1 item into an empty helmet slot (rejecting stack swap when count > 1), and hotbar swap rejects incoming stacks with count > 1.
- **Observed**: Both CLICK_MODE_SWAP (line 307) and PICKUP (line 321) only check can_place_in_armor_slot(inv_idx, item_id) with no count == 1 guard, placing all 64 pumpkins/heads into player.inventory[SLOT_HELMET].
- **Root Cause**: armor_slot_for_item (play_actions_quickmove.goose:84) permits stackable items (carved_pumpkin, *_skull, *_head) into SLOT_HELMET, while play_actions_containers.goose delegates directly to swap / apply_slot_click without enforcing slot max stack size 1.
- **Reproduction**: Hold a stack of 64 minecraft:carved_pumpkin (or skeleton_skull / player_head) on the cursor or in hotbar slot 0. -> Left-click helmet slot 5 in window 0, or press hotbar key 1 (CLICK_MODE_SWAP) while hovering over helmet slot 5.
- **Notes**: bucket=confirmed; category=inventory.stack_limit; proposed_fix=Enforce max stack 1 for armor slots 36..39 on both CLICK_MODE_SWAP (incoming.count <= 1) and PICKUP (place 1 when empty, swap only when cursor.count == 1).

### `BH-R1-CAND-SQ07AB-11` (`BH-R1-192`) — Furnace drag-painting bypasses fuel-slot validation and allows non-fuel items or stacked empty buckets
- **Severity**: `P2` | **Status**: `root_cause_identified` | **Module**: `protocol.java.play_actions_slots`
- **Locations**: `src/protocol/java/play_actions_slots.goose:240`, `src/protocol/java/play_actions_container_workstations.goose:424`
- **Signatures**: `protocol:java:furnace:drag_bypasses_fuel_validation` | `src/protocol/java/play_actions_slots.goose:handle_quick_craft_drag:unguarded_furnace_fuel_slot`
- **Expected**: Furnace fuel slot 1 rejects non-fuel items during drag-painting and caps minecraft:bucket at count 1 (matching handle_furnace_container_click).
- **Observed**: handle_quick_craft_drag calls apply_drag_add(containers.furnaces[fidx].fuel, c.cursor, per_slot) with zero fuel/bucket validation, storing arbitrary non-fuel items or > 1 empty buckets in slot 1 (breaking wet-sponge drying bucket fill).
- **Root Cause**: play_actions_slots.goose:240 omits the fuel_burn_ticks(c.cursor.item_id) > 0 and single-bucket checks enforced in play_actions_container_workstations.goose:408..427.
- **Reproduction**: Open a Furnace, Blast Furnace, or Smoker on Java 26.3. -> Pick up cobblestone or 16 empty minecraft:bucket on the cursor and drag-paint (CLICK_MODE_QUICK_CRAFT) across fuel slot 1.
- **Notes**: bucket=confirmed; category=furnace.slot_validation; proposed_fix=Guard sl == 1 in handle_quick_craft_drag with fuel_burn_ticks > 0 or (empty bucket && fuel empty with slot_add = 1).

### `BH-R1-CAND-SQ07AB-12` (`BH-R1-193`) — Furnace stored_xp is omitted from LWC3-LWC7 container persistence and lost on server restart
- **Severity**: `P2` | **Status**: `root_cause_identified` | **Module**: `gameplay.container.codec_v3`
- **Locations**: `src/gameplay/container/codec_v3.goose:96`, `src/gameplay/container/codec_v3.goose:319`
- **Signatures**: `gameplay:container:furnace:stored_xp_not_persisted` | `src/gameplay/container/codec_v3.goose:furnace_codec:missing_stored_xp_field`
- **Expected**: Accumulated smelting XP (stored_xp) persists across restarts (matching Vanilla AbstractFurnaceBlockEntity RecipesUsed NBT).
- **Observed**: stored_xp resets to 0.0 on reload, losing all accumulated furnace XP.
- **Root Cause**: codec_v3.goose:96 encodes input, fuel, output, burn_ticks, burn_max, cook_ticks, and dim for each FurnaceData, omitting stored_xp on both encode and decode (line 319).
- **Reproduction**: Smelt ore or food in a furnace (or siphon outputs with a hopper so stored_xp accumulates in FurnaceData). -> Save containers via codec_v3, restart the server, and reload. -> Extract a smelted item or break the furnace.
- **Notes**: bucket=confirmed; category=furnace.persistence; proposed_fix=Bump container codec version (or append f32 stored_xp bits to FurnaceData record) on encode and restore in decode.

### `BH-R1-CAND-SQ07AB-13` (`BH-R1-194`) — Shulker Box storage split-brain: stored in containers.chests while comparator reads unwired containers.shulker_boxes, plus loose drops and barrel/shulker chest-lid blocking
- **Severity**: `P2` | **Status**: `root_cause_identified` | **Module**: `gameplay.container.block_entities`
- **Locations**: `src/protocol/java/play_world_interact.goose:206`, `src/protocol/java/play_world_interact.goose:260`, `src/protocol/java/play_actions_container_workstations.goose:185`, `src/protocol/java/play_world_break.goose:139`, `src/world/redstone/components.goose:189`, `src/gameplay/container/block_entities.goose:489`, `src/gameplay/container/types.goose:236`
- **Signatures**: `gameplay:container:shulker:chests_split_brain_and_lid_block` | `src/protocol/java/play_world_interact.goose:ensure_chest_dim:shulker_and_barrel_aliasing`
- **Expected**: Shulker Boxes use containers.shulker_boxes so comparators output signal 1..15, breaking a Shulker Box preserves contents inside the dropped item instead of spilling them, and only matching chest halves block an adjacent chest's lid.
- **Observed**: ensure_shulker_box_dim (block_entities.goose:489) has zero callers; Shulker Boxes are stored in containers.chests so comparators always read signal 0, breaking a Shulker Box spills all 27 slots loose onto the ground, and find_adjacent_chest_dim (types.goose:236) matches adjacent Barrels/Shulker Boxes so a solid block above them falsely blocks opening a Chest.
- **Root Cause**: Java/Bedrock handlers reuse ensure_chest_dim for chests, trapped chests, barrels, and shulker boxes without block-type discrimination, leaving containers.shulker_boxes perpetually empty.
- **Reproduction**: Place a Shulker Box, insert items via Java or Bedrock UI, and place a redstone comparator reading out of it. -> Break the Shulker Box and inspect dropped entities. -> Place a normal Chest horizontally adjacent to a Barrel or Shulker Box that has a solid block directly above it, then attempt to open the Chest.
- **Notes**: bucket=confirmed; category=container.shulker_and_chest; proposed_fix=Route Shulker Boxes to containers.shulker_boxes (or unify comparator/break checks) and filter find_adjacent_chest_dim callers by matching chest block type (chest vs trapped_chest).

### `BH-R1-CAND-SQ07AB-14` (`BH-R1-195`) — Enchanting clues call legacy roll_enchant instead of select_enchantments_java and send 1-based enum IDs on the wire
- **Severity**: `P2` | **Status**: `root_cause_identified` | **Module**: `protocol.java.play_actions_enchant`
- **Locations**: `src/protocol/java/play_actions_enchant.goose:94`, `src/protocol/java/play_actions_enchant.goose:127`, `src/protocol/java/play_actions_enchant.goose:133`, `src/gameplay/enchant/table.goose:518`, `src/gameplay/enchant/types.goose:40`
- **Signatures**: `protocol:java:enchant:legacy_roll_and_1based_clue_ids` | `src/protocol/java/play_actions_enchant.goose:encode_refresh_enchant_offers:raw_enum_id_and_legacy_rng`
- **Expected**: Clues are rolled using Vanilla enchant::select_enchantments_java(seed, slot, cost, item_id) (respecting item enchantability and cost brackets) and transmitted as 0-based Java protocol minecraft:enchantment registry ordinals (or -1 for none).
- **Observed**: encode_refresh_enchant_offers calls legacy enchant::roll_enchant with an ad-hoc seed + (t+1)*31 (select_enchantments_java has zero callers across src/) and sends raw 1-based internal enum IDs (1..43, e.g. ENCH_SHARPNESS=1) verbatim as clue IDs, causing Java clients to display wrong enchantment tooltips or out-of-range clue IDs.
- **Root Cause**: play_actions_enchant.goose:127..135 predates select_enchantments_java (table.goose:518) and omits mapping internal ENCH_* IDs to the Java 26.3 enchantment registry order.
- **Reproduction**: Open an Enchanting Table on Java 26.3 and place an enchantable item in slot 0. -> Capture CB_PLAY_SET_CONTAINER_DATA packets for properties 4..6 (ENCHANT_PROP_CLUE_ID_BASE) and 7..9 (ENCHANT_PROP_CLUE_LVL_BASE).
- **Notes**: bucket=confirmed; category=enchanting.protocol_parity; proposed_fix=Switch encode_refresh_enchant_offers to enchant::select_enchantments_java and translate internal ENCH_* IDs to canonical Java 26.3 registry ordinals.

### `BH-R1-CAND-SQ07AB-15` (`BH-R1-196`) — Brewing engine drops dragon_breath glass_bottle remainder when stacked, cross-converts strong/long potions, and maps glass_bottle to Water
- **Severity**: `P2` | **Status**: `root_cause_identified` | **Module**: `gameplay.container.workstation_brewing`
- **Locations**: `src/gameplay/container/workstation_brewing.goose:367`, `src/gameplay/container/workstation_brewing.goose:387`, `src/gameplay/container/workstation_brewing.goose:510`, `src/protocol/java/play_actions_quickmove.goose:338`, `src/gameplay/container/hopper.goose:551`
- **Signatures**: `gameplay:container:brewing:remainder_loss_and_modifier_cross_convert` | `src/gameplay/container/workstation_brewing.goose:brew_potion_slot:stacked_remainder_and_modifier_guards`
- **Expected**: Stacked dragon_breath ejects a glass_bottle remainder drop when count > 1 (Vanilla BrewingStandBlockEntity.doBrew); redstone cannot modify amplified potions and glowstone cannot modify extended potions (Vanilla 1.9+ PotionBrewing.addVanillaMixes); empty glass_bottle stays unbrewable instead of becoming PotionKind.Water (while hoppers allow side-inserting glass_bottle).
- **Observed**: tick_brewing_stand only produces minecraft:glass_bottle when b.ingredient.count <= 1 (silently deleting remainders for count > 1); brew_potion_slot omits !slot.amplified on redstone (line 367) and !slot.extended on glowstone (line 387); potion_slot_from_item maps glass_bottle to PotionKind.Water (line 338), while hopper_stack_to_potion_slot rejects glass_bottle (line 551).
- **Root Cause**: Missing remainder drop output on tick_brewing_stand, missing cross-modifier guards in brew_potion_slot, and absence of a PotionKind.GlassBottle variant.
- **Reproduction**: Brew lingering potions using a stack of dragon_breath with count >= 2 in tick_brewing_stand. -> Apply minecraft:redstone to an amplified (II) potion or minecraft:glowstone_dust to an extended (+) potion in brew_potion_slot. -> Place an empty minecraft:glass_bottle into a Java brewing stand bottle slot and inspect potion_slot_from_item.
- **Notes**: bucket=confirmed; category=brewing.parity_and_loss; proposed_fix=Return/emit a remainder drop when dragon_breath count > 1, add !slot.amplified / !slot.extended checks, and add PotionKind.GlassBottle so empty bottles occupy mask bits without turning into water.

### `BH-R1-CAND-SQ07AB-16` (`BH-R1-197`) — anvil_process allows renaming with an unused/incompatible right item and leaks +1 incompatibility penalties into rename cost
- **Severity**: `P2` | **Status**: `root_cause_identified` | **Module**: `gameplay.container.workstation_anvil`
- **Locations**: `src/gameplay/container/workstation_anvil.goose:105`, `src/gameplay/container/workstation_anvil.goose:184`, `src/gameplay/container/workstation_anvil.goose:217`, `src/gameplay/container/workstation_anvil.goose:218`, `src/gameplay/container/workstation_anvil.goose:235`
- **Signatures**: `gameplay:container:anvil:rename_succeeds_with_incompatible_right_item` | `src/gameplay/container/workstation_anvil.goose:anvil_process:missing_unused_right_reject`
- **Expected**: In Vanilla Java 26.3 AnvilMenu.createResult(), when the right slot is non-empty and contributes neither repair nor any compatible enchantment, the anvil produces no output (res.ok = false) even if renaming.
- **Observed**: anvil_process returns res.ok = true with material_consumed = 0 (used_right = false), sets pure_rename = true, and retains the work_cost += 1 incompatible-enchantment penalties accrued at line 184 inside total_cost.
- **Root Cause**: workstation_anvil.goose does not return early when !item::is_empty(right) && !used_right before applying if rename_requested (line 217).
- **Reproduction**: Call anvil_process with an undamaged Sharpness V sword on the left, an incompatible Smite V enchanted_book (or undamaged unenchanted sword) on the right, and rename_requested = true. -> Inspect res.ok, res.material_consumed, and res.level_cost.
- **Notes**: bucket=confirmed; category=anvil.cost_and_validation; proposed_fix=Return empty AnvilResult before line 217 whenever !item::is_empty(right) && !used_right.

### `BH-R1-CAND-SQ07AB-17` (`BH-R1-198`) — Creative middle-drag drains cursor, drag stage 1 records invalid/output slots skewing split math, and SetCreativeModeSlot skips item ID upper bound
- **Severity**: `P2` | **Status**: `root_cause_identified` | **Module**: `protocol.java.play_actions_slots`
- **Locations**: `src/protocol/java/play_actions_slots.goose:152`, `src/protocol/java/play_actions_slots.goose:166`, `src/protocol/java/play_actions_slots.goose:194`, `src/protocol/java/play_actions_slots.goose:390`
- **Signatures**: `protocol:java:slots:drag_split_and_creative_bounds` | `src/protocol/java/play_actions_slots.goose:handle_quick_craft_drag:unfiltered_slots_and_cursor_drain`
- **Expected**: Creative middle-drag clones a full max_stack into every dragged slot; drag stage 1 filters to valid draggable/compatible slots before dividing cursor count (and rejects dmode != c.drag_mode); SetCreativeModeSlot validates iid < item::count().
- **Observed**: Middle-drag calls apply_drag_add which consumes c.cursor and breaks on empty; stage 1 appends any slot >= 0 to c.drag_slots; handle_set_creative_slot accepts any iid <= 65535 without checking item::count() (1658), writing invalid item IDs into inventory or world drops.
- **Root Cause**: handle_quick_craft_drag shares apply_drag_add for dmode == 2 and defers slot validity checks past nslots division; handle_set_creative_slot hardcodes 65535 instead of item::count().
- **Reproduction**: In Creative mode, hold a stack on cursor and middle-drag (dmode == 2, buttons 8/9/10) across 3 empty slots; observe only slot 1 fills because c.cursor empties. -> In Survival mode, left-drag 2 items across 2 empty grid slots plus crafting output slot 0 (or slot 999); observe c.cursor.count / 3 == 0 places nothing. -> In Creative mode, send SetCreativeModeSlot with item_id = 50000 and count = 1.
- **Notes**: bucket=confirmed; category=inventory.drag_and_creative; proposed_fix=Clone max_stack without draining c.cursor for creative dmode==2 (reject dmode==2 in non-Creative), filter valid compatible slots before computing nslots, and guard iid < item::count() in handle_set_creative_slot.

### `BH-R1-CAND-SQ07AB-18` (`BH-R1-199`) — Crafter insertion and ejection drop potion_id metadata and merge mismatched potion stacks
- **Severity**: `P2` | **Status**: `root_cause_identified` | **Module**: `gameplay.crafting.crafter`
- **Locations**: `src/gameplay/crafting/crafter.goose:46`, `src/gameplay/crafting/crafter.goose:150`, `src/gameplay/crafting/crafter.goose:158`, `src/gameplay/crafting/crafter.goose:182`
- **Signatures**: `gameplay:crafting:crafter:drops_potion_id_metadata` | `src/gameplay/crafting/crafter.goose:crafter_insert_into_slots:missing_potion_id_check_and_copy`
- **Expected**: Stack merges require matching (item_id, durability, potion_id), and empty-slot placement / leftover drops preserve potion_id verbatim.
- **Observed**: Pass 1 checks only item_id and durability (merging e.g. Poison and Healing tipped arrows into one stack), and Pass 2 / crafter_eject_stack construct ItemStack literals without potion_id (resetting it to -1). crafter_insert_one also omits both durability and potion_id.
- **Root Cause**: crafter.goose predates the potion_id field on item::ItemStack and manually constructs ItemStack literals without copying potion_id.
- **Reproduction**: Call crafter_insert_into_slots or crafter_eject_stack with a tipped_arrow or potion stack having a non-default potion_id >= 0. -> Inspect the inserted destination slot and any returned leftover drop stack (or merge with a tipped_arrow of a different potion_id).
- **Notes**: bucket=confirmed; category=crafting.metadata_loss; proposed_fix=Add dst[i].potion_id == stack.potion_id in Pass 1 and copy potion_id in Pass 2 and crafter_eject_stack; add full-stack variant for crafter_insert_one.

### `BH-R1-CAND-SQ07AB-19` (`BH-R1-200`) — Chest slot relay g_java_pending_chest_slots only fires on plain PICKUP clicks, desyncing concurrent viewers on other modes
- **Severity**: `P2` | **Status**: `root_cause_identified` | **Module**: `protocol.java.play_actions_container_workstations`
- **Locations**: `src/protocol/java/play_actions_container_workstations.goose:299`, `src/protocol/java/play_actions_container_workstations.goose:300`, `src/protocol/java/types.goose:104`, `src/protocol/crossplay/sync.goose:566`
- **Signatures**: `protocol:java:chest:missing_slot_relay_non_pickup_modes` | `src/protocol/java/play_actions_container_workstations.goose:handle_chest_container_click:partial_relay_coverage`
- **Expected**: Every mutation to shared chest slots relays updated slot contents to all concurrent viewers.
- **Observed**: g_java_pending_chest_slots.push only executes inside the plain PICKUP else branch at line 299 (and is capped at 32 entries), so QUICK_MOVE, SWAP, THROW, PICKUP_ALL, and QUICK_CRAFT edits leave other viewers displaying stale ghost items until reopen.
- **Root Cause**: Missing chest-slot relay helper calls in the QUICK_MOVE, SWAP, THROW, PICKUP_ALL, and handle_quick_craft_drag chest mutation paths.
- **Reproduction**: Open the same Chest concurrently with a Java player and a second viewer (Bedrock or Java). -> Have the Java player shift-click (QUICK_MOVE), hotbar-swap (SWAP), drop (THROW), double-click (PICKUP_ALL), or drag-paint (QUICK_CRAFT) items into/out of the chest.
- **Notes**: bucket=confirmed; category=container.multi_viewer_desync; proposed_fix=Emit relay updates (and broadcast to other Java viewers of the same chest coords) from every chest mutation branch, not only bare PICKUP.

### `BH-R1-CAND-SQ07AB-20` (`BH-R1-201`) — Furnace shift-click rejects empty minecraft:bucket for fuel slot and blocks dual smelt+fuel items when input is full
- **Severity**: `P3` | **Status**: `root_cause_identified` | **Module**: `protocol.java.play_actions_container_workstations`
- **Locations**: `src/protocol/java/play_actions_container_workstations.goose:506`, `src/protocol/java/play_actions_container_workstations.goose:512`
- **Signatures**: `protocol:java:furnace:quick_move_fuel_bucket_and_dual_item` | `src/protocol/java/play_actions_container_workstations.goose:handle_furnace_container_click:exclusive_else_if_fuel`
- **Expected**: In Vanilla AbstractFurnaceMenu.quickMoveStack, if a smeltable item fails to move into slot 0 and is also fuel it can route to fuel (or bucket routes 1 unit to empty fuel slot 1 for wet sponge drying).
- **Observed**: An exclusive else if at line 512 prevents dual smelt+fuel items from falling through to slot 1 when slot 0 rejects them, and empty minecraft:bucket is omitted from the fuel check.
- **Root Cause**: play_actions_container_workstations.goose:506..518 uses else if without checking !moved and omits the minecraft:bucket case.
- **Reproduction**: Open a Furnace with raw iron in input slot 0 and an empty fuel slot 1. -> Shift-click oak_log (smeltable to charcoal AND valid fuel) from player inventory: observe it moves between main/hotbar instead of fuel slot 1. -> With empty fuel slot 1, shift-click minecraft:bucket from player inventory: observe it does not move into fuel slot 1.
- **Notes**: bucket=confirmed; category=furnace.quick_move; proposed_fix=Allow single minecraft:bucket quick-move into empty fuel slot 1 and verify dual smelt+fuel fallback when !moved.

### `BH-R1-CAND-SQ07AB-21` (`BH-R1-202`) — Shapeless Pumpkin Pie recipe rejects blue_egg and brown_egg variants from Java 26.3 #minecraft:eggs tag
- **Severity**: `P3` | **Status**: `root_cause_identified` | **Module**: `gameplay.crafting.matcher_shapeless`
- **Locations**: `src/gameplay/crafting/matcher_shapeless.goose:156`
- **Signatures**: `gameplay:crafting:pumpkin_pie_rejects_egg_variants` | `src/gameplay/crafting/matcher_shapeless.goose:match_shapeless:hardcoded_minecraft_egg`
- **Expected**: Vanilla Java 26.3 pumpkin_pie recipe accepts #minecraft:eggs (egg, blue_egg, brown_egg).
- **Observed**: No output is produced because line 156 only checks is_named(it, "minecraft:egg").
- **Root Cause**: matcher_shapeless.goose:156 hardcodes minecraft:egg instead of using the is_any_egg helper.
- **Reproduction**: Place minecraft:pumpkin, minecraft:sugar, and minecraft:blue_egg (or minecraft:brown_egg) into a crafting grid. -> Inspect crafting output slot 0.
- **Notes**: bucket=confirmed; category=crafting.recipe_parity; proposed_fix=Replace is_named(it, "minecraft:egg") with is_any_egg(it).

### `BH-R1-CAND-SQ07AB-22` (`BH-R1-203`) — enchant/table.goose omits minecraft:recovery_compass for ENCH_VANISHING_CURSE, disagreeing with enchant/rules.goose
- **Severity**: `P3` | **Status**: `root_cause_identified` | **Module**: `gameplay.enchant.table`
- **Locations**: `src/gameplay/enchant/table.goose:162`, `src/gameplay/enchant/rules.goose:110`, `src/gameplay/enchant/rules.goose:113`
- **Signatures**: `gameplay:enchant:recovery_compass_missing_vanishing_curse` | `src/gameplay/enchant/table.goose:is_enchant_eligible:missing_recovery_compass`
- **Expected**: Both rules.goose and table.goose match Vanilla Java 26.3 #minecraft:enchantable/vanishing, which includes minecraft:recovery_compass.
- **Observed**: table.goose:162 only matches name == "minecraft:compass" and returns false for minecraft:recovery_compass, contradicting rules.goose:113.
- **Root Cause**: Duplicate eligibility branch in table.goose omitted name == "minecraft:recovery_compass".
- **Reproduction**: Query anvil enchantment eligibility in table.goose for minecraft:recovery_compass + ENCH_VANISHING_CURSE. -> Compare against enchant::is_applicable_to_item in rules.goose:113.
- **Notes**: bucket=confirmed; category=enchanting.eligibility_parity; proposed_fix=Add || name == "minecraft:recovery_compass" alongside name == "minecraft:compass" at table.goose:161.

### `BH-R1-CAND-SQ07CD-01` (`BH-R1-204`) — /perm group/grant/set/revoke/unset/bypass omit caller-rank, group-weight, and wildcard guards allowing OP-3 escalation to owner
- **Severity**: `P0` | **Status**: `root_cause_identified` | **Module**: `command.handlers.admin`
- **Locations**: `src/command/handlers/admin.goose:422`, `src/command/handlers/admin.goose:440`, `src/command/handlers/admin.goose:447`, `src/command/handlers/admin.goose:452`, `src/command/handlers/admin.goose:457`, `src/command/handlers/admin.goose:469`, `src/command/handlers/admin.goose:484`, `src/command/handlers/admin.goose:502`, `src/command/handlers/admin.goose:513`, `src/gameplay/permission/engine.goose:36`, `src/gameplay/permission/engine.goose:38`, `src/gameplay/permission/engine.goose:377`, `src/gameplay/permission/engine.goose:403`
- **Signatures**: `command:admin:perm:op3_wildcard_and_group_escalation` | `src/command/handlers/admin.goose:dispatch_admin:perm_missing_rank_weight_wildcard_guards`
- **Expected**: Non-owner callers cannot assign groups with higher weight or wildcard grants, cannot grant/set permissions they do not already possess (including wildcards or level-4 nodes), and cannot revoke, unset, or alter bypass flags on higher-ranked operators.
- **Observed**: Only the oplevel subcommand enforces caller_level >= new_level (line 470) and caller_level >= target_level (line 484). group, grant, revoke, unset, bypass, and set mutate any user or group unchecked; allowed_with_level honors direct user grants or the default admin group wildcard rule even when op_level is below 4, unlocking level-4 commands.
- **Root Cause**: admin.goose gates /perm at OP_LEVEL_ADMIN (line 422) while calling add_user_group, set_user_permission, unset_user_permission, and set_bypasses_player_limit directly at lines 441, 448, 453, 458, 508, and 527 with zero authorization hierarchy or wildcard validation.
- **Reproduction**: Assign a test account OP level 3 (OP_LEVEL_ADMIN) or grant the delegated perm command node. -> Invoke the perm management subcommand for group assignment (targeting the default admin group), direct node grant/set (targeting wildcard or level-4 command nodes), revoke/unset against a higher-ranked operator, or player-limit bypass. -> Observe that check_perm_level permits the call at OP_LEVEL_ADMIN and updates permissions without checking caller OP level, target rank, group weight, or wildcard authority.
- **Notes**: bucket=confirmed; category=security.permission_escalation; proposed_fix=Gate wildcard/admin-group mutation and /perm modifications strictly at OP_LEVEL_OWNER or enforce target_op_level <= caller_level, target_group.weight <= caller_max_group_weight, and forbid granting/revoking nodes the caller does not hold (never allowing non-console/non-owner to grant '*').

### `BH-R1-CAND-SQ07CD-02` (`BH-R1-205`) — /function is a non-executing stub that counts lines and falsely reports success without running commands, macros, or tags
- **Severity**: `P1` | **Status**: `root_cause_identified` | **Module**: `command.handlers.parity_ops`
- **Locations**: `src/command/handlers/parity_ops.goose:71`, `src/command/handlers/parity_ops.goose:91`, `src/command/handlers/parity_ops.goose:100`, `src/command/handlers/parity_ops.goose:113`, `src/command/handlers/parity_ops.goose:127`, `src/command/handlers/parity_ops.goose:131`, `src/command/handlers/parity_ops.goose:141`, `src/command/handlers/parity_ops.goose:151`
- **Signatures**: `command:parity_ops:function:stub_counts_without_dispatch` | `src/command/handlers/parity_ops.goose:dispatch_parity_ops:function_line_counter_stub`
- **Expected**: Vanilla 26.3 /function validates 'with' source arguments, resolves #function tags, substitutes macro parameters, executes each function line with recursion/maxCommandChainLength guards, and returns the actual executed command count.
- **Observed**: The loop at lines 131-143 only scans g_parity_store.functions for non-comment lines up to MAX_FUNCTION_CMDS and increments matched without dispatching f.command_line, substituting macros, or expanding #tag references. Lines 113 and 127 also truncate identifiers to 64 bytes via copy_p64, creating silent collision risk for longer valid resource locations.
- **Root Cause**: parity_ops.goose implements /function as a syntactic line-counter stub rather than invoking the command dispatcher, omits validation on 'with' block coords, entity selectors, and storage IDs (lines 91-102), and stores lookup keys in fixed 64-byte buffers.
- **Reproduction**: Register a function in g_parity_store.functions containing one or more executable command lines. -> Invoke /function for that identifier (optionally with invalid 'with block/entity/storage' arguments or a resource location exceeding 64 bytes). -> Observe that no command line is dispatched, 'with' source coordinates/selectors/storage paths are never validated, and the response reports 'Executed N command(s)'.
- **Notes**: bucket=confirmed; category=commands.functions; proposed_fix=Wire /function execution through dispatch_inner with bounded recursion depth and maxCommandChainLength accounting, validate 'with' source arguments, support macro expansion and #tag resolution, and widen fn_key/alt_key to match resource-location length limits.

### `BH-R1-CAND-SQ07CD-03` (`BH-R1-206`) — /schedule and /transfer append to unbounded global queues with zero tick-loop or protocol consumers
- **Severity**: `P1` | **Status**: `root_cause_identified` | **Module**: `command.handlers.parity_ops`
- **Locations**: `src/command/handlers/parity_ops.goose:193`, `src/command/handlers/parity_ops.goose:224`, `src/command/handlers/parity_ops.goose:376`, `src/command/state/parity_store.goose:166`, `src/command/state/parity_store.goose:175`
- **Signatures**: `command:parity_ops:schedule_transfer:unbounded_unconsumed_queues` | `src/command/handlers/parity_ops.goose:dispatch_parity_ops:missing_queue_consumers_and_caps`
- **Expected**: Scheduled functions fire at exec_tick (with #tag support and replace/append semantics), /transfer dispatches ClientboundTransferPacket (Java) / TransferPacket (Bedrock) and drains events, and both queues enforce upper bounds.
- **Observed**: Lines 224 and 376 push entries unconditionally into g_parity_store.schedules and g_parity_store.transfer_events with no size cap. Global search confirms only parity_store.goose:166,175 clears them on full reset. Additionally, /schedule rejects #tag function identifiers at line 193 via parse_resource_location.
- **Root Cause**: Command handlers populate g_parity_store queues without enforcing capacity limits and without corresponding server-tick execution or protocol packet-drain hooks.
- **Reproduction**: Execute /schedule function <id> <time> append and /transfer <host> [port] [players] repeatedly. -> Advance server ticks past exec_tick and inspect network output and queue lengths. -> Observe that neither g_parity_store.schedules nor g_parity_store.transfer_events is ever drained, executed, or transmitted.
- **Notes**: bucket=confirmed; category=commands.memory_leak; proposed_fix=Add a tick-loop consumer for g_parity_store.schedules (supporting #tag IDs) and a protocol packet emitter/drain for g_parity_store.transfer_events, and enforce hard maximum entry limits on both queues.

### `BH-R1-CAND-SQ07CD-04` (`BH-R1-207`) — Dynamic 5x4x5 proximity structure-chest classification lets players transmute unopened natural chests into high-tier loot
- **Severity**: `P1` | **Status**: `root_cause_identified` | **Module**: `gameplay.container.structure_loot`
- **Locations**: `src/protocol/java/play_world_interact.goose:259`, `src/protocol/java/play_world_interact.goose:261`, `src/protocol/java/play_world_interact.goose:278`, `src/protocol/java/play_world_interact.goose:279`, `src/protocol/bedrock/play_blocks_interact.goose:156`, `src/protocol/bedrock/play_blocks_interact.goose:158`, `src/protocol/bedrock/play_blocks_interact.goose:175`, `src/protocol/bedrock/play_blocks_interact.goose:176`, `src/gameplay/container/structure_loot.goose:232`, `src/gameplay/container/structure_loot.goose:236`, `src/gameplay/container/structure_loot.goose:238`, `src/gameplay/container/structure_loot.goose:252`, `src/gameplay/container/structure_loot.goose:253`, `src/gameplay/container/structure_loot.goose:255`, `src/gameplay/container/structure_loot.goose:595`, `src/gameplay/container/structure_loot.goose:606`
- **Signatures**: `gameplay:container:structure_loot:proximity_marker_loot_transmutation` | `src/gameplay/container/structure_loot.goose:classify_structure_chest_kind:first_open_neighbor_heuristic`
- **Expected**: Structure chests bind their immutable LootTable resource location and LootTableSeed at chunk/structure generation time (matching Vanilla 26.3 RandomizableContainerBlockEntity); nearby player-placed blocks cannot alter loot tables, and command-placed chests stay empty unless a LootTable NBT component is explicitly supplied.
- **Observed**: On first open (!existed && !is_shulker), both Java and Bedrock interact handlers scan nearby blocks and invoke classify_structure_chest_kind. Priority checks at lines 252-255 elevate any chest near tuff_bricks to STRUCT_CHEST_TRIAL_CHAMBER (trial/ominous keys, breeze rods, wind charges, diamonds, emeralds), near sculk to ANCIENT_CITY (enchanted golden apple, echo shards, diamonds), or near blackstone to BASTION.
- **Root Cause**: Loot table identity is inferred heuristically at first-open time from mutable surrounding blocks instead of being persisted as immutable container metadata during structure generation.
- **Reproduction**: Locate an unopened naturally generated chest or barrel (e.g., a common village chest not yet registered via ensure_chest_dim), or place a chest via world-edit commands (/setblock, /fill, /clone). -> Before first interaction, place a marker block such as craftable tuff_bricks, sculk, or blackstone within the surrounding 5x4x5 volume (dx/dz -2..2, dy -2..1). -> Open the chest for the first time and inspect generated items.
- **Notes**: bucket=confirmed; category=loot.integrity; proposed_fix=Assign explicit loot_table_id and loot_seed to chests during structure generation, persist them in container state, remove dynamic neighbor-block classification on open, and leave command-placed chests unseeded unless LootTable is specified.

### `BH-R1-CAND-SQ07CD-05` (`BH-R1-208`) — Villager trading subsystem (villager::execute_trade) is completely unwired with zero protocol or server callers
- **Severity**: `P1` | **Status**: `root_cause_identified` | **Module**: `entity.villager.trading`
- **Locations**: `src/entity/villager/trading.goose:142`, `src/entity/villager/trading.goose:148`
- **Signatures**: `entity:villager:trading:unwired_execute_trade` | `src/entity/villager/trading.goose:execute_trade:zero_protocol_callers`
- **Expected**: Interacting with a job-assigned villager opens MENU_TYPE_MERCHANT with populated offers, handles trade selection packets, deducts input stacks, awards result items, updates uses/XP/reputation, and calls villager::execute_trade.
- **Observed**: villager::execute_trade at src/entity/villager/trading.goose:142 has zero callers across the entire 461-file src/ tree; merchant trading cannot be performed through either protocol.
- **Root Cause**: The entity.villager offer/trading module was implemented standalone without wiring entity interact handlers, merchant offer packets, or container trade-slot transactions.
- **Reproduction**: Interact with a villager in-game on either Java 26.3 or Bedrock 26.66 and attempt to open the merchant UI, select a trade, or complete a trade transaction. -> Search src/ for any callers of villager::execute_trade or merchant offer sync.
- **Notes**: bucket=confirmed; category=villager.trading; proposed_fix=Wire Java and Bedrock villager interact, ClientboundMerchantOffersPacket, ServerboundSelectTradePacket, and merchant output-slot click handlers to villager::execute_trade with atomic inventory deduction and rollback on overflow.

### `BH-R1-CAND-SQ07CD-06` (`BH-R1-209`) — Multi-target selectors silently drop all targets after indices[0] for network action sync (/kick, /msg, /gamemode, /tp, /give, /item) and Java XpChange syncs sender
- **Severity**: `P1` | **Status**: `root_cause_identified` | **Module**: `command.handlers.admin`
- **Locations**: `src/command/handlers/admin.goose:255`, `src/command/handlers/admin.goose:257`, `src/command/handlers/admin.goose:264`, `src/command/handlers/admin.goose:387`, `src/command/handlers/admin.goose:391`, `src/command/handlers/player_inv.goose:544`, `src/command/handlers/player_inv.goose:545`, `src/protocol/java/play_actions_chat.goose:783`, `src/protocol/java/play_actions_chat.goose:784`, `src/protocol/java/play_actions_chat.goose:789`, `src/protocol/bedrock/play_commands.goose:381`, `src/server/tick_players.goose:68`, `src/server/tick_players.goose:71`, `src/server/tick_players.goose:78`, `src/server/tick_players.goose:81`, `src/server/tick_players.goose:84`
- **Signatures**: `command:action_sync:single_target_name_drops_multi_selector` | `src/command/handlers/admin.goose:CommandResult:single_target_name_truncation`
- **Expected**: Every matched player receives the disconnect packet (/kick), private message (/msg), or state synchronization packet (/gamemode, /tp, /give, /item, /xp).
- **Observed**: /kick reports 'Kicked N player(s)' (line 264) while storing only targets.indices[0] in res.target_name (line 257), so Java (line 790), Bedrock (line 382), and console (line 72) disconnect only the first player. /msg (lines 387-391) and /item (line 545) follow the same single-target pattern, and console sync (tick_players.goose:68-86) syncs only res.target_name. In Java play_actions_chat.goose:783-787, XpChange syncs c.player_idx (the command sender) instead of res.target_name.
- **Root Cause**: CommandResult exposes only a single target_name buffer (u8[..32]) instead of a list of affected target indices/names, and protocol/console dispatchers act solely on res.target_name (or c.player_idx for Java XpChange).
- **Reproduction**: Connect two or more players to the server. -> Run /kick @a <reason> or /msg @a <text>, or run console /gamemode, /tp, /give, or /item targeting @a. -> Also run /xp add <other_player> 10 from a Java operator client. -> Observe network disconnects, private messages, and client sync packets.
- **Notes**: bucket=confirmed; category=commands.selectors; proposed_fix=Replace scalar res.target_name with a bounded target list (or dirty-sync flags per player) and iterate all affected players in Java, Bedrock, and console action handlers; fix Java XpChange to sync target player(s) instead of c.player_idx. Note: /ban already loops all banned connections via kick_banned_players.

### `BH-R1-CAND-SQ07CD-07` (`BH-R1-210`) — /loot is a complete no-op stub that always reports 'Dropped 0 item(s)' without evaluating loot tables
- **Severity**: `P1` | **Status**: `root_cause_identified` | **Module**: `command.handlers.world`
- **Locations**: `src/command/handlers/world.goose:613`, `src/command/handlers/world.goose:628`, `src/command/handlers/world.goose:647`, `src/command/handlers/world.goose:659`, `src/command/handlers/world.goose:661`
- **Signatures**: `command:world:loot:noop_dropped_zero_stub` | `src/command/handlers/world.goose:dispatch_world:loot_command_stub`
- **Expected**: Vanilla 26.3 /loot supports loot, fish, kill, and mine sources, evaluates the target loot table with tool/luck context, delivers generated stacks via give/spawn/insert/replace, and returns the dropped item count.
- **Observed**: world.goose parses only 'loot' and 'fish' source keywords (line 630), ignores all targets after targets.indices[0] on give (line 654), skips loot evaluation entirely, never modifies inventories or spawns items, and returns ok=true with 'Dropped 0 item(s) from <table_id>' (line 659).
- **Root Cause**: dispatch_world implements /loot as an argument-validation placeholder with no call into gameplay.loot or container/structure loot evaluators.
- **Reproduction**: Invoke /loot give @s loot minecraft:chests/simple_dungeon (or spawn/insert/replace variants). -> Inspect the player inventory or world item entities and the command response.
- **Notes**: bucket=confirmed; category=loot.commands; proposed_fix=Support kill and mine sources in addition to loot/fish, evaluate resolved loot tables via gameplay.loot, deliver generated ItemStacks to all resolved targets or target blocks/entities, and set res.arg_i32 to the actual stack/item count.

### `BH-R1-CAND-SQ07CD-08` (`BH-R1-211`) — /enchant mutates persistent player-level EPF on any held item without storing enchantments on ItemStack
- **Severity**: `P1` | **Status**: `root_cause_identified` | **Module**: `command.handlers.player_inv`
- **Locations**: `src/command/handlers/player_inv.goose:556`, `src/command/handlers/player_inv.goose:583`, `src/command/handlers/player_inv.goose:585`, `src/command/handlers/player_inv.goose:588`, `src/command/handlers/player_inv.goose:591`, `src/command/handlers/player_inv.goose:595`, `src/command/handlers/player_inv.goose:598`, `src/command/handlers/player_inv.goose:600`
- **Signatures**: `command:player_inv:enchant:player_epf_accumulation_and_noop_enchants` | `src/command/handlers/player_inv.goose:dispatch_player_inv:enchant_mutates_player_epf_not_itemstack`
- **Expected**: /enchant validates item-enchantment compatibility and conflicting enchantments, writes the enchantment component directly onto the held ItemStack, and derives EPF dynamically from equipped armor slots.
- **Observed**: Line 583 checks only that the held slot is non-air. Protection, blast_protection, and projectile_protection accumulate directly onto persistent player struct fields (protection_epf, blast_protection_epf, projectile_protection_epf capped at 20, feather_falling_level at 4) that remain even after dropping the item and wearing no armor. All other enchantments increment applied (line 600) and report success as silent no-ops.
- **Root Cause**: ItemStack lacks enchantment component storage in /enchant, so the handler bypasses item compatibility rules and accumulates four armor-damage modifiers directly on the Player entity.
- **Reproduction**: Have a player hold any non-air item (e.g., dirt or a stick). -> Run /enchant repeatedly with protection, blast_protection, projectile_protection, or feather_falling, then drop the held item. -> Alternatively run /enchant with sharpness, fortune, or looting on a valid tool/weapon.
- **Notes**: bucket=confirmed; category=items.enchantments; proposed_fix=Store enchantments on ItemStack data components, enforce Vanilla compatibility/exclusivity checks in /enchant, remove cumulative player-level EPF mutation, and recompute EPF strictly from currently equipped armor items.

### `BH-R1-CAND-SQ07CD-09` (`BH-R1-212`) — dispatch_coexistence_route intercepts commands prior to all permission checks without passing sender or perms
- **Severity**: `P1` | **Status**: `root_cause_identified` | **Module**: `command.engine.dispatch_exec_cond`
- **Locations**: `src/command/engine/dispatch_exec_cond.goose:331`, `src/command/engine/dispatch_exec_cond.goose:338`, `src/command/engine/dispatch_exec_cond.goose:345`, `src/command/engine/dispatch_exec_cond.goose:353`, `src/command/engine/dispatch_exec_cond.goose:376`
- **Signatures**: `command:engine:coexistence:unauthenticated_pre_permission_routing` | `src/command/engine/dispatch_exec_cond.goose:dispatch_coexistence_route:missing_perm_check`
- **Expected**: Plugin coexistence routes enforce the route's required permission node and/or OP level (and default-deny unprivileged callers for admin-shadowed commands) before accepting and routing execution.
- **Observed**: dispatch_inner calls dispatch_coexistence_route(cmd, args, res) at line 376 before dispatch_admin/world/player/damage. Its signature at line 331 omits sender, is_console, and perms altogether, unconditionally setting res.ok = true at line 353 for any registered route match.
- **Root Cause**: Coexistence routing hook lacks authorization parameters and executes prior to all RBAC and OP-level checks in dispatch_inner.
- **Reproduction**: Register a plugin coexistence command route in g_cmd_coexistence (including an override shadowing a privileged command). -> Invoke the routed command as an unprivileged player (OP level 0, default group). -> Observe dispatch_inner returns res.ok = true from dispatch_coexistence_route before any handler permission check runs.
- **Notes**: bucket=confirmed; category=security.permissions; proposed_fix=Pass sender, is_console, and perms into dispatch_coexistence_route, require route metadata to declare a permission node/min OP level (defaulting to denying non-OP callers when unspecified or shadowing built-in privileged commands), and verify via check_perm_level before returning true.

### `BH-R1-CAND-SQ07CD-10` (`BH-R1-213`) — /ban-ip <player> uses case-sensitive username lookup and lacks online peer IP binding on Bedrock and console
- **Severity**: `P1` | **Status**: `root_cause_identified` | **Module**: `command.handlers.admin_bans`
- **Locations**: `src/command/handlers/admin_bans.goose:104`, `src/command/handlers/admin_bans.goose:405`, `src/command/handlers/admin_bans.goose:407`, `src/command/handlers/admin_bans.goose:412`, `src/protocol/java/play_actions_chat.goose:323`, `src/protocol/java/play_actions_chat.goose:325`
- **Signatures**: `command:admin_bans:ban_ip_case_sensitive_and_missing_bedrock_console_binding` | `src/command/handlers/admin_bans.goose:dispatch_ban_ip:case_sensitive_and_java_only_ip_table`
- **Expected**: /ban-ip <player> resolves online usernames case-insensitively across both Java and Bedrock sessions and works identically from Java, Bedrock, and console callers.
- **Observed**: admin_bans.goose:405 calls case-sensitive player::find_by_name instead of find_player_ci, failing even after bind_temp_java_ban_ip (play_actions_chat.goose:323,325) matched case-insensitively via eq_ci. Moreover, set_online_peer_ip (admin_bans.goose:104) is only called in Java play_actions_chat.goose—never in Bedrock play_commands.goose or server console tick_players.goose—so /ban-ip <username> always fails from Bedrock/console or against Bedrock targets.
- **Root Cause**: Mismatched case-sensitive lookup in admin_bans.goose:405 and missing set_online_peer_ip registration during player join/disconnect (or in Bedrock and console command paths). Distinct from BH-R1-026 (IPv6 canonicalization/empty peer_ip) and BH-R1-004 (Java login handshake enforcement).
- **Reproduction**: Run /ban-ip <username> with different letter casing than an online Java player's exact username (e.g., lowercase instead of mixed case). -> Separately, run /ban-ip <username> from the server console or a Bedrock operator, or target an online Bedrock player.
- **Notes**: bucket=confirmed; category=commands.moderation; proposed_fix=Switch admin_bans.goose:405 to find_player_ci, populate g_online_peer_ips on both Java and Bedrock session login, and remove entries on disconnect so Java, Bedrock, and console callers resolve all online targets consistently.

### `BH-R1-CAND-SQ07CD-11` (`BH-R1-214`) — /execute if|unless blocks permits 64-context x 32,768-block synchronous scans (~2.1M+ lookups) per command on the main tick thread
- **Severity**: `P2` | **Status**: `root_cause_identified` | **Module**: `command.engine.dispatch_exec_cond`
- **Locations**: `src/command/engine/dispatch_exec_cond.goose:245`, `src/command/engine/dispatch_exec_cond.goose:269`, `src/command/engine/dispatch_exec_cond.goose:273`, `src/command/engine/dispatch_exec_cond.goose:584`, `src/command/engine/dispatch_exec_cond.goose:590`, `src/command/engine/dispatch_exec_cond.goose:597`, `src/command/parser/types.goose:17`
- **Signatures**: `command:execute:if_blocks:forked_synchronous_scan_amplification` | `src/command/engine/dispatch_exec_cond.goose:eval_blocks_match_checked:per_context_only_volume_cap`
- **Expected**: A cumulative per-command block-read budget bounds total synchronous block comparisons across all forked contexts and chained 'if blocks' clauses to prevent tick stalls.
- **Observed**: eval_blocks_match_checked enforces MAX_FILL_VOLUME (32,768) independently per context and per clause (lines 269, 273) inside the for-each-context loop (lines 590-609). A single /execute with 64 contexts performs up to 64 * 32,768 = 2,097,152 block-pair (4,194,304 world::get_block_dim) lookups per chained clause.
- **Root Cause**: Missing aggregate block-inspection counter across forked ExecuteContexts and repeated conditional subcommands within a single /execute evaluation.
- **Reproduction**: Fork an /execute context up to the 64-context cap (via chained as/at modifiers over entities). -> Chain one or more 'if blocks' / 'unless blocks' clauses spanning the full MAX_FILL_VOLUME (32,768 blocks) per clause. -> Measure synchronous main-thread execution time for the single command invocation.
- **Notes**: bucket=confirmed; category=performance.dos; proposed_fix=Track a cumulative block-inspection budget across the entire /execute command invocation (all forked contexts and chained clauses) and fail cleanly once exceeded.

### `BH-R1-CAND-SQ07CD-12` (`BH-R1-215`) — /execute if|unless block unconditionally fails block tags (#tag) and ignores block state and NBT predicates
- **Severity**: `P2` | **Status**: `root_cause_identified` | **Module**: `command.engine.dispatch_exec_cond`
- **Locations**: `src/command/engine/dispatch_exec_cond.goose:562`, `src/command/engine/dispatch_exec_cond.goose:564`, `src/command/engine/dispatch_exec_cond.goose:571`, `src/command/engine/dispatch_exec_cond.goose:572`
- **Signatures**: `command:execute:if_block:tag_always_false_ignores_state_nbt` | `src/command/engine/dispatch_exec_cond.goose:eval_exec_cond:block_tag_forced_false`
- **Expected**: Block tags match member blocks in the registry tag, and state/NBT predicates compare block state properties and block-entity data.
- **Observed**: Line 571 hardcodes `let matched = !bp.is_tag && actual == bp.block_id;`, so every #tag evaluates to false for 'if block' and true for 'unless block' without returning an error, and state/NBT predicates are ignored.
- **Root Cause**: parse_block_predicate output is reduced to a raw block_id equality check that explicitly forces matched=false whenever bp.is_tag is true.
- **Reproduction**: Run /execute if block <x> <y> <z> #minecraft:logs against a log block. -> Run /execute unless block <x> <y> <z> #minecraft:logs against the same log block. -> Also test a block predicate specifying state properties (e.g., [facing=north]) or block-entity NBT.
- **Notes**: bucket=confirmed; category=commands.execute_parity; proposed_fix=Resolve block tags against the block tag registry when bp.is_tag is true (failing explicitly on unknown tags) and evaluate parsed block-state properties and block-entity NBT predicates.

### `BH-R1-CAND-SQ07CD-13` (`BH-R1-216`) — /execute forked 'run' drops CommandResult.action for every context except the last successful one
- **Severity**: `P2` | **Status**: `root_cause_identified` | **Module**: `command.engine.dispatch_execute`
- **Locations**: `src/command/engine/dispatch_execute.goose:664`, `src/command/engine/dispatch_execute.goose:666`, `src/command/engine/dispatch_execute.goose:668`, `src/command/engine/dispatch_execute.goose:671`
- **Signatures**: `command:execute:forked_run_drops_prior_actions` | `src/command/engine/dispatch_execute.goose:dispatch_execute:last_ok_res_overwrite`
- **Expected**: Every forked execution context in /execute ... run propagates its side-effect action/packet to protocol callers.
- **Observed**: Lines 664-671 overwrite last_ok_res on each succeeding iteration and assign res = last_ok_res once after the loop, silently discarding all earlier contexts' CommandResult.action payloads.
- **Root Cause**: dispatch_execute collapses N forked subcommand results into a single CommandResult struct rather than emitting into a queued action batch.
- **Reproduction**: Connect two or more players. -> Execute /execute as @a run <action_command> where the subcommand emits a network CommandActionKind (e.g., KickPlayer, PrivateMessage, Teleport, GiveItem, SetGamemode). -> Inspect which players receive the network packet.
- **Notes**: bucket=confirmed; category=commands.execute_parity; proposed_fix=Accumulate CommandAction entries into a bounded action queue inside CommandResult (or dispatch context-scoped side-effect callbacks per iteration) so all forked actions are delivered.

### `BH-R1-CAND-SQ07CD-14` (`BH-R1-217`) — /execute 'as' skips non-player mobs (unlike 'at') and chained 'store' clauses overwrite earlier store targets
- **Severity**: `P2` | **Status**: `root_cause_identified` | **Module**: `command.engine.dispatch_execute`
- **Locations**: `src/command/engine/dispatch_execute.goose:175`, `src/command/engine/dispatch_execute.goose:180`, `src/command/engine/dispatch_execute.goose:188`, `src/command/engine/dispatch_execute.goose:220`, `src/command/engine/dispatch_execute.goose:501`, `src/command/engine/dispatch_execute.goose:515`, `src/command/engine/dispatch_execute.goose:534`
- **Signatures**: `command:execute:as_skips_mobs_and_store_overwrites` | `src/command/engine/dispatch_execute.goose:ExecuteContext:player_only_as_and_scalar_store`
- **Expected**: /execute as binds non-player entities (mobs) as the executing entity (@s) and multiple chained 'store' modifiers all record their configured result/success values.
- **Observed**: The 'as' branch (lines 175-198) only invokes resolve_targets_at_dim (players) and never calls resolve_mob_targets_at_dim (whereas 'at' does at lines 220-235), yielding zero contexts for mob-only selectors. Additionally, 'store' (lines 501-544) writes scalar fields (c.store_mode, c.store_tgt, c.store_obj, c.store_boss_id), silently overwriting any preceding 'store' clause in the chain.
- **Root Cause**: ExecuteContext represents the executor solely by a player username string (u8[..32]) with no entity/mob ID field, and stores only one result consumer slot instead of a list of store callbacks.
- **Reproduction**: Spawn a mob and run /execute as @e[type=!player] run say hi; compare against /execute at @e[type=!player] ... -> Run /execute store result score a obj store success score b obj run <cmd> and check both objectives.
- **Notes**: bucket=confirmed; category=commands.execute_parity; proposed_fix=Add an optional mob/entity executor handle to ExecuteContext and support resolve_mob_targets_at_dim in 'as'; replace scalar store_* fields with a small fixed-capacity array of StoreTarget entries applied in order.

### `BH-R1-CAND-SQ07CD-15` (`BH-R1-218`) — Dual scoreboard store desync causes /execute if score to return stale cached values after /scoreboard edits or resets
- **Severity**: `P2` | **Status**: `root_cause_identified` | **Module**: `command.engine.dispatch_exec_cond`
- **Locations**: `src/command/engine/dispatch_exec_cond.goose:50`, `src/command/engine/dispatch_exec_cond.goose:83`, `src/command/engine/dispatch_exec_cond.goose:86`, `src/command/engine/dispatch_exec_cond.goose:92`, `src/command/engine/dispatch_exec_cond.goose:97`, `src/command/handlers/player_meta_score.goose:599`, `src/command/handlers/player_meta_score.goose:738`, `src/command/handlers/player_meta_score.goose:810`, `src/command/handlers/player_meta_score.goose:861`
- **Signatures**: `command:scoreboard:dual_store_stale_get_score` | `src/command/engine/dispatch_exec_cond.goose:get_score:shadow_g_scores_priority`
- **Expected**: /execute and /scoreboard share a single authoritative scoreboard store so all reads immediately reflect updates, resets, and removed objectives.
- **Observed**: player_meta_score.goose mutates and deletes entries solely in g_pl9_store.scores (zero references to g_scores). Because dispatch_exec_cond.goose:get_score checks g_scores.entries (line 92) before g_pl9_store.scores (line 97), any holder/objective ever written by /execute store returns stale values indefinitely and cannot be cleared by /scoreboard reset or objective removal.
- **Root Cause**: Duplicate shadow store g_scores.entries synced one-way (from set_score into g_pl9_store.scores) while prioritized first on read in get_score.
- **Reproduction**: Write a score via /execute store result score p obj run <cmd> (populating both g_pl9_store.scores and g_scores.entries). -> Modify, operate on, reset, or remove the objective via /scoreboard players set/add/operation/reset or /scoreboard objectives remove. -> Evaluate /execute if score p obj matches <new_value>.
- **Notes**: bucket=confirmed; category=commands.scoreboard; proposed_fix=Remove the shadow g_scores store completely and read/write g_pl9_store.scores directly in set_score and get_score.

### `BH-R1-CAND-SQ07CD-16` (`BH-R1-219`) — permission::decode_json omits MAX_PERMISSION_GROUPS (128) and MAX_PERMISSION_USERS (4096) caps, silently truncating BFS DAG evaluation
- **Severity**: `P2` | **Status**: `root_cause_identified` | **Module**: `gameplay.permission.storage`
- **Locations**: `src/gameplay/permission/storage.goose:140`, `src/gameplay/permission/storage.goose:205`, `src/gameplay/permission/engine.goose:12`, `src/gameplay/permission/engine.goose:13`, `src/gameplay/permission/engine.goose:325`, `src/gameplay/permission/engine.goose:326`, `src/gameplay/permission/engine.goose:387`, `src/gameplay/permission/engine.goose:388`
- **Signatures**: `gameplay:permission:storage:unbounded_json_groups_users` | `src/gameplay/permission/storage.goose:decode_json:missing_max_groups_users_check`
- **Expected**: decode_json enforces MAX_PERMISSION_GROUPS (128) and MAX_PERMISSION_USERS (4096) matching runtime mutators, rejecting or warning on oversized configurations so negation/deny rules in inherited groups are never silently skipped.
- **Observed**: storage.goose:140 (`parsed.groups.push(g)`) and storage.goose:205 (`parsed.users.push(u)`) push unconditionally without checking MAX_PERMISSION_GROUPS or MAX_PERMISSION_USERS. At evaluation time, bfs_enqueue_unique silently drops any group once queue.len >= 128 or visited.len >= 128 (engine.goose:326), potentially skipping high-weight deny rules.
- **Root Cause**: Per-group permission arrays are capped at MAX_GROUP_PERMS (storage.goose:126), but top-level groups and users vectors have no cap check during JSON deserialization.
- **Reproduction**: Load a permissions JSON document containing more than 128 groups or more than 4096 users. -> Evaluate allowed_with_level on a user whose inheritance DAG traverses more than 128 groups (or whose negation rule resides beyond the 128th visited group).
- **Notes**: bucket=confirmed; category=security.permissions; proposed_fix=Enforce parsed.groups.len < MAX_PERMISSION_GROUPS and parsed.users.len < MAX_PERMISSION_USERS in decode_json (or fail-closed with a parse error when exceeded).

### `BH-R1-CAND-SQ07CD-17` (`BH-R1-220`) — /op and /deop drop all targets after indices[0] on multi-target selectors; /pardon and /ops check mismatched RBAC nodes
- **Severity**: `P2` | **Status**: `root_cause_identified` | **Module**: `command.handlers.admin`
- **Locations**: `src/command/handlers/admin.goose:130`, `src/command/handlers/admin.goose:140`, `src/command/handlers/admin.goose:144`, `src/command/handlers/admin.goose:218`, `src/command/handlers/admin.goose:219`, `src/command/handlers/admin.goose:327`, `src/command/handlers/admin.goose:328`
- **Signatures**: `command:admin:op_deop_single_target_and_pardon_ops_perm_mismatch` | `src/command/handlers/admin.goose:dispatch_admin:op_indices_zero_and_wrong_perm_nodes`
- **Expected**: Vanilla 26.3 /op and /deop apply to every player resolved by the target selector (matching /pardon at line 341), and /pardon and /ops check their own distinct RBAC permission nodes ('pardon' and 'ops').
- **Observed**: /op and /deop resolve the selector at line 140 but copy only targets.indices[0] at line 144, silently ignoring all remaining players. /ops checks 'op' (line 219) and /pardon checks 'ban' (line 328), conflating least-privilege delegation of unban/list-ops with ban/op mutation.
- **Root Cause**: Single target_name buffer in /op and /deop handler, and copy-pasted node literals ('op', 'ban') in check_perm_level calls for /ops and /pardon.
- **Reproduction**: Connect two or more players and run /op @a or /deop @a. -> Grant a moderator only the 'pardon' or 'ops' permission node (without 'ban' or 'op') and invoke /pardon or /ops; conversely grant 'ban' without 'pardon' and invoke /pardon.
- **Notes**: bucket=confirmed; category=commands.permissions; proposed_fix=Iterate all targets.indices in /op and /deop with per-target rank checks; update check_perm_level and deny calls to use 'ops' (line 219) and 'pardon' (line 328).

### `BH-R1-CAND-SQ07CD-18` (`BH-R1-221`) — Item data components are silently stripped/unvalidated across /give, /clear, and /item, and /item drops potion_contents
- **Severity**: `P2` | **Status**: `root_cause_identified` | **Module**: `command.handlers.player_inv`
- **Locations**: `src/command/handlers/player_inv.goose:79`, `src/command/handlers/player_inv.goose:81`, `src/command/handlers/player_inv.goose:128`, `src/command/handlers/player_inv.goose:247`, `src/command/handlers/player_inv.goose:253`, `src/command/handlers/player_inv.goose:454`, `src/command/handlers/player_inv.goose:517`, `src/command/handlers/player_inv.goose:541`
- **Signatures**: `command:player_inv:components_silently_stripped_unvalidated` | `src/command/handlers/player_inv.goose:strip_item_components:unvalidated_bracket_truncation`
- **Expected**: Malformed or unknown 1.20.5+/26.3 item data components fail with a syntax/validation error; /clear matches component predicates instead of clearing all items sharing base item_id; /item preserves potion_contents and other supported components.
- **Observed**: strip_item_components (lines 79-84) truncates everything from the first '[' without validating syntax or component keys. /give only extracts potion_contents via substring scan (lines 128-198) and ignores all other components; /clear strips components at line 454 and removes every item matching base item_id (destroying unrelated potions/custom items); /item strips components at line 517 and constructs ItemStack without potion_id at line 541.
- **Root Cause**: Ad-hoc prefix truncation (strip_item_components) substitutes for a structured item-component parser/validator across all inventory commands.
- **Reproduction**: Invoke /give @s diamond[invalid_component=123] or unclosed bracket diamond[foo. -> Invoke /clear @s potion[potion_contents={potion:"minecraft:healing"}] while carrying a different potion type. -> Invoke /item replace entity @s hotbar.0 with potion[potion_contents={potion:"minecraft:swiftness"}].
- **Notes**: bucket=confirmed; category=items.components; proposed_fix=Validate bracket closure and known 26.3 component keys/values, apply component predicate matching in /clear (at minimum potion_id), and parse/assign potion_id and supported components in /item.

### `BH-R1-CAND-SQ07CD-19` (`BH-R1-222`) — /give runs up to 2,304 stack iterations per target for unstackable items and silently deletes overflow drops past 256
- **Severity**: `P2` | **Status**: `root_cause_identified` | **Module**: `command.handlers.player_inv`
- **Locations**: `src/command/handlers/player_inv.goose:24`, `src/command/handlers/player_inv.goose:276`, `src/command/handlers/player_inv.goose:279`, `src/command/handlers/player_inv.goose:281`, `src/command/handlers/player_inv.goose:288`, `src/command/handlers/player_inv.goose:295`
- **Signatures**: `command:player_inv:give:flat_2304_loop_and_drop_queue_starvation` | `src/command/handlers/player_inv.goose:dispatch_player_inv:unscaled_give_cap_and_fake_drop_sharing`
- **Expected**: Vanilla 26.3 caps /give count to 100 * max_stack (100 for stack-1 items) or rejects oversized counts instead of silently dropping overflow items or looping 2,304 times per target.
- **Observed**: Line 276 clamps cnt to a flat 2,304 regardless of item::max_stack, causing up to 64 * 2,304 = 147,456 inner loop iterations (lines 279-308). Moreover, every iteration—including fake pickup drops where leftover == 0 (line 293)—consumes g_pending_give_drops slots capped at MAX_PENDING_GIVE_DROPS (256, lines 24 and 288), silently deleting all subsequent real overflow item drops across the server tick.
- **Root Cause**: Flat 2,304 count clamp ignores item max_stack, and fake cosmetic pickup drops share the same 256-entry cap as real overflow item drops without prioritization or rejection.
- **Reproduction**: Run /give @a diamond_sword 2304 (max_stack = 1) with multiple players online (up to 64). -> Inspect inventory slots filled, dropped item entities spawned, and tick duration.
- **Notes**: bucket=confirmed; category=items.inventory; proposed_fix=Cap /give count at min(100 * max_stack, max_allowed) matching Vanilla GiveCommand, separate real leftover drops from fake pickup animations, and prevent silent item deletion.

### `BH-R1-CAND-SQ07CD-20` (`BH-R1-223`) — Target selector @r / sort=random deterministically pins selection to sender hash and fails to shuffle limit > 1
- **Severity**: `P2` | **Status**: `root_cause_identified` | **Module**: `command.selector.selector`
- **Locations**: `src/command/selector/selector.goose:252`, `src/command/selector/selector.goose:253`, `src/command/selector/selector.goose:255`, `src/command/selector/selector.goose:258`, `src/command/selector/selector.goose:263`
- **Signatures**: `command:selector:random_deterministic_sender_pin_no_shuffle` | `src/command/selector/selector.goose:resolve_targets:deterministic_pick_index_slot0_only`
- **Expected**: Each evaluation of @r or sort=random draws from a live PRNG and applies a Fisher-Yates shuffle across all matched candidates before applying limit.
- **Observed**: Line 253 calls deterministic_pick_index(sender, total_matches), returning the exact same player on every invocation for the same sender and match count. Lines 254-268 only swap or overwrite cand_idx[0], leaving indices 1..len-1 completely unshuffled for limit > 1.
- **Root Cause**: Selector sorting uses a stateless hash of sender username and total_matches instead of server RNG, and swaps only slot 0.
- **Reproduction**: Connect 3+ players and invoke @r repeatedly from the same sender with an unchanged online player list. -> Invoke @a[sort=random,limit=3] repeatedly and inspect the returned order.
- **Notes**: bucket=confirmed; category=commands.selectors; proposed_fix=Seed/advance a server PRNG (or tick/counter-mixed rng) for SELECTOR_SORT_RANDOM and perform a Fisher-Yates shuffle (partial shuffle up to limit) over all matched candidates.

### `BH-R1-CAND-SQ07CD-21` (`BH-R1-224`) — Mob Looting double-dips chance and count on 14 mid-chance drops (3300/5000 bps), and block/mob drops cap output to one max_stack
- **Severity**: `P2` | **Status**: `root_cause_identified` | **Module**: `gameplay.loot`
- **Locations**: `src/gameplay/loot.goose:354`, `src/gameplay/loot.goose:356`, `src/gameplay/loot.goose:394`, `src/gameplay/loot.goose:396`, `src/gameplay/loot.goose:448`, `src/gameplay/loot.goose:449`, `src/gameplay/loot.goose:461`, `src/gameplay/loot.goose:462`, `src/gameplay/loot.goose:464`, `src/gameplay/loot.goose:465`, `src/gameplay/enchant/formulas.goose:142`, `src/gameplay/enchant/formulas.goose:149`, `src/native/data/lw_block_table_26_3.c:36244`, `src/native/data/lw_block_table_26_3.c:36245`, `src/native/data/lw_block_table_26_3.c:36246`, `src/native/data/lw_block_table_26_3.c:36250`, `src/native/data/lw_block_table_26_3.c:36251`, `src/native/data/lw_block_table_26_3.c:36252`
- **Signatures**: `gameplay:loot:looting_double_dip_and_single_stack_clamp` | `src/gameplay/loot.goose:eval_mob_loot_all_with_looting:overlapping_chance_threshold`
- **Expected**: In Vanilla 26.3 loot tables, chance-based rare drops and enchanted_count_increase common drops are mutually explicit per pool entry (not both applied simultaneously via an overlapping threshold), and rolled quantities exceeding max_stack split into multiple ItemStacks instead of truncating.
- **Observed**: Lines 448-452 boost drop probability via looting_rare_chance_bps (+100 bps/level) for all chance_bps < 10000, AND lines 461-463 ALSO add looting_bonus_count ([0, level]) for all chance_bps >= 3300, causing all 14 entries in [3300, 9999] to double-dip both bonuses. Additionally, lines 354-356, 394-396, and 464-465 clamp qty to a single max_stack instead of emitting multiple stacks.
- **Root Cause**: Overlapping numeric chance_bps predicates (< 10000 vs >= 3300) replace explicit per-entry looting mode flags, and stack emission omits a splitting loop.
- **Reproduction**: Evaluate eval_mob_loot_all_with_looting with Looting III for any of the 14 k_mloot_rows entries carrying chance_bps of 3300 or 5000 (lines 36244-36252). -> Evaluate block or mob loot with high Fortune/Looting level where rolled qty exceeds item::max_stack (e.g., stack-16 or stack-64 items).
- **Notes**: bucket=confirmed; category=loot.parity; proposed_fix=Add explicit per-entry looting flags (rare_chance_step vs count_bonus vs exempt) in lw_loot_row_t instead of overlapping chance_bps heuristics, and emit multiple stacks when qty > max_stack.

### `BH-R1-CAND-SQ07CD-22` (`BH-R1-225`) — Villager pricing clamps buy_a cost to 64 instead of item max_stack (soft-locking lava_bucket) and offer tables diverge from 26.3 counts
- **Severity**: `P2` | **Status**: `root_cause_identified` | **Module**: `entity.villager.offers`
- **Locations**: `src/entity/villager/trading.goose:113`, `src/entity/villager/trading.goose:138`, `src/entity/villager/offers.goose:45`, `src/entity/villager/offers.goose:49`, `src/entity/villager/offers.goose:265`, `src/entity/villager/offers.goose:415`, `src/entity/villager/offers.goose:418`, `src/entity/villager/offers.goose:486`, `src/entity/villager/offers.goose:489`
- **Signatures**: `entity:villager:cost_clamp_64_and_26_3_offer_table_mismatch` | `src/entity/villager/trading.goose:effective_buy_a_cost:hardcoded_64_clamp`
- **Expected**: effective_buy_a_cost clamps total to item::max_stack(offer.buy_a_item) (1 for lava_bucket, matching Vanilla MerchantOffer.getCostA), Librarian tier 5 populates 3 offers consistent with trade_set_amount_26_3, and Weaponsmith does not duplicate diamond_axe across tiers 4 and 5.
- **Observed**: trading.goose:138 clamps total to a hardcoded 64, allowing lava_bucket cost to exceed 1 and permanently soft-lock the trade in a single merchant input slot. offers.goose:49-50 returns 3 for Librarian tier 5 while lines 415-418 only push 2 offers (name_tag, enchanted_book). Weaponsmith pushes unenchanted diamond_axe in both tier 4 (line 486, 12 emeralds) and tier 5 (line 489, 17 emeralds).
- **Root Cause**: Hardcoded upper bound of 64 in effective_buy_a_cost and incomplete/duplicated static trade entries in offers.goose.
- **Reproduction**: Call effective_buy_a_cost on Armorer tier 3 lava_bucket offer (offers.goose:265, buy_a_count=1, price_multiplier=0.05) with negative reputation (e.g., -20) or high demand (>= 20). -> Compare trade_set_amount_26_3(Profession.Librarian, 5) against the number of offers pushed in the Librarian tier 5 branch. -> Inspect Weaponsmith tier 4 and tier 5 generated offers.
- **Notes**: bucket=confirmed; category=villager.parity; proposed_fix=Clamp effective_buy_a_cost to item::max_stack(offer.buy_a_item), add the missing 3rd Java 26.3 Master Librarian offer, and remove the duplicate tier-5 Weaponsmith diamond_axe entry.


## SQ09 — Performance, Memory & Tick Loop Efficiency

### `BH-R1-CAND-SQ09-01` (`BH-R1-226`) — O(N^4) locator-bar waypoint sync with unconditional atan2(), per-receiver re-encoding, and never-shrinking link table
- **Severity**: `P1` | **Status**: `root_cause_identified` | **Module**: `protocol.java.waypoints`
- **Locations**: `src/protocol/java/waypoints.goose:56`, `src/protocol/java/waypoints.goose:159`, `src/protocol/java/waypoints.goose:177`, `src/protocol/java/waypoints.goose:234`, `src/protocol/java/waypoints.goose:260`, `src/protocol/java/waypoints.goose:330`, `src/protocol/java/waypoints.goose:451`, `src/protocol/crossplay/sync_player_state.goose:439`, `src/server/server_loop.goose:332`, `src/server/server_loop.goose:335`
- **Signatures**: `protocol:java:waypoints:o_n4_sync_tail_spike` | `src/protocol/java/waypoints.goose:find_waypoint_link:linear_scan_in_n2_sync`
- **Expected**: Waypoint sync runs in O(N^2) or better using direct/indexed (recv, tgt) lookup, computes atan2() only for azimuth-mode distances, encodes target payloads once per shared representation, and bounds/shrinks link storage.
- **Observed**: sync_player_waypoints loops N players calling publish_player_waypoint (each calling O(N) ensure_waypoint_slots and looping N connections), which calls find_waypoint_link scanning g_waypoint_links (size N*(N-1)) linearly for O(N^4) total comparisons per sync (at N=20: 380 links, ~72,200 avg comparisons; at N=100: ~49M avg comparisons), plus unconditional atan2(dz, dx) and per-receiver encode_waypoint_payload calls. g_waypoint_links never shrinks.
- **Root Cause**: Flat unsorted g_waypoint_links vector (waypoints.goose:56) searched linearly via find_waypoint_link (waypoints.goose:159) inside the N x N loop of sync_player_waypoints -> publish_player_waypoint -> sync_receiver_target_link, combined with per-target ensure_waypoint_slots (waypoints.goose:177) and unconditional atan2(dz, dx) (waypoints.goose:260).
- **Reproduction**: Enable locator_bar with N >= 20 Java players online (e.g. bots20 workload). -> Wait for each 20-tick TIME_SYNC_PERIOD_TICKS boundary (server_loop.goose:332-335). -> Observe tail-phase MSPT jump (mean 0.078612 ms vs p95 0.21278 ms in .cache/tmp/excl_w16/bots20.json).
- **Notes**: bucket=confirmed; category=perf.scaling; proposed_fix=Hoist ensure_waypoint_slots once per sync_player_waypoints call, index links by dense (recv_idx * stride + tgt_idx) or hash map, guard atan2 behind azimuth mode, and cache encoded vec3i/chunk packets per target.

### `BH-R1-CAND-SQ09-02` (`BH-R1-227`) — Java movement batch prematurely flushed mid-poll() by footstep sounds and broadcast globally without dimension or tracking-range culling
- **Severity**: `P1` | **Status**: `root_cause_identified` | **Module**: `protocol.java.transport_io`
- **Locations**: `src/protocol/java/play_world_move.goose:110`, `src/protocol/java/play_world_move.goose:126`, `src/protocol/java/play_world_move.goose:207`, `src/protocol/java/play_world_move.goose:219`, `src/protocol/java/play_world_move.goose:582`, `src/protocol/java/play_world_move.goose:651`, `src/protocol/java/play_world_move.goose:664`, `src/protocol/java/play_world_move.goose:692`, `src/protocol/java/transport_io.goose:157`, `src/protocol/java/transport_io.goose:455`, `src/protocol/java/transport_io.goose:535`, `src/protocol/java/transport_io.goose:537`
- **Signatures**: `protocol:java:move_batch:premature_step_sound_flush_and_cross_dim_broadcast` | `src/protocol/java/play_world_move.goose:finish_java_move:step_sound_flushes_move_batch`
- **Expected**: Movement packets remain coalesced across the entire poll() tick slice, footstep sounds (volume 0.15) are radius-culled via broadcast_play_nearby without breaking the movement batch, and movement updates are filtered by player dimension and entity tracking range.
- **Observed**: Each footstep sound calls broadcast_play_except_dim (whole dimension), which unconditionally flushes g_move_batch_wire (transport_io.goose:537), causing repeated strides across >=176 KiB JavaConn structs inside input phase (mean 0.4723812 ms, 66.0% of 0.716198 ms total MSPT in bots20.json). Additionally, broadcast_move_pos_sync_fast/rot_fast linearly scan g_move_batch_fds (O(N^2)), and flush_move_batch writes every moving player's frame to all Play connections ignoring dim and tracking range.
- **Root Cause**: play_world_move.goose:664 uses dimension-wide broadcast_play_except_dim instead of deferred/radius-culled broadcast_play_nearby; broadcast_play_except* flushes g_move_batch_wire unconditionally (transport_io.goose:455,537); flush_move_batch (transport_io.goose:157) lacks per-dimension buckets and entity tracking-range filtering.
- **Reproduction**: Connect 20 moving Java clients (e.g. bots20 workload sending 1 move/bot/tick) and let players walk on solid blocks. -> Observe advance_step_distance triggers broadcast_play_except_dim (play_world_move.goose:664), flushing g_move_batch_wire mid-poll() repeatedly. -> Place a second player in Nether or End and observe flush_move_batch still appends Overworld movement frames to their tx_buf.
- **Notes**: bucket=confirmed; category=perf.tick_latency; proposed_fix=Queue footstep sounds until after end_move_batch and send via 16-block broadcast_play_nearby; partition g_move_batch_wire by dimension and add entity tracking-range culling plus bitset/table lookup instead of scanning g_move_batch_fds.

### `BH-R1-CAND-SQ09-03` *(duplicate of `BH-R1-060`)* — Bedrock flush_peer_ack_batch advances offset by merged record count instead of consumed sequence count, causing O(K^2) UDP ACK amplification
- **Severity**: `P1` | **Status**: `root_cause_identified` | **Module**: `protocol.bedrock.poll`
- **Locations**: `src/protocol/bedrock/poll.goose:36`, `src/protocol/bedrock/poll.goose:92`, `src/protocol/bedrock/poll.goose:108`, `src/protocol/bedrock/raknet.goose:269`, `src/protocol/bedrock/raknet.goose:328`
- **Signatures**: `protocol:bedrock:ack_batch:offset_uses_merged_record_count` | `src/protocol/bedrock/poll.goose:flush_peer_ack_batch:off_plus_eq_rec_cnt`
- **Expected**: flush_peer_ack_batch transmits 1 merged RakNet ACK datagram covering all K contiguous sequence numbers and exits the loop.
- **Observed**: encode_ack_nack_merged merges all K contiguous sequences into 1 record and returns rec_cnt=1 (raknet.goose:328); flush_peer_ack_batch increments off by 1 instead of K, transmitting K overlapping UDP ACK datagrams ([0..K-1], [1..K-1], ..., [K-1..K-1]) and running K insertion sorts (O(K^2) UDP amplification, up to O(K^3) sort work worst case).
- **Root Cause**: Return-value unit mismatch between encode_ack_nack_merged (returns merged record count rec_cnt at raknet.goose:328) and flush_peer_ack_batch (treats return value as consumed input sequence count at poll.goose:108).
- **Reproduction**: Send K contiguous RakNet data datagrams (e.g. K=128 = POLL_ACK_BATCH_CAP) from a Bedrock client within one poll cycle. -> Invoke flush_peer_ack_batch(s, peer_idx) (poll.goose:92). -> Inspect encode_ack_nack_merged return value (rec_cnt = 1 merged range record) and loop progression off += encoded (poll.goose:108).
- **Notes**: bucket=confirmed; category=perf.network; proposed_fix=Have encode_ack_nack_merged also return the number of input sequence numbers consumed (e.g. sort once across seqs[0..cnt] and return next index k) and advance off by consumed count.

### `BH-R1-CAND-SQ09-04` (`BH-R1-228`) — Bedrock session.goose double-compresses all Flate-wrapped game packets in [256..16383] bytes
- **Severity**: `P1` | **Status**: `root_cause_identified` | **Module**: `protocol.bedrock.session`
- **Locations**: `src/protocol/bedrock/session.goose:27`, `src/protocol/bedrock/session.goose:144`, `src/protocol/bedrock/session.goose:199`, `src/protocol/bedrock/session.goose:243`, `src/protocol/bedrock/session.goose:258`, `src/protocol/bedrock/session.goose:268`, `src/protocol/bedrock/session.goose:284`, `src/protocol/bedrock/session.goose:298`, `src/protocol/bedrock/session.goose:308`, `src/protocol/bedrock/session.goose:323`, `src/protocol/bedrock/session.goose:346`, `src/protocol/bedrock/session.goose:356`, `src/protocol/bedrock/session.goose:550`, `src/protocol/bedrock/session.goose:578`, `src/protocol/bedrock/session.goose:642`, `src/protocol/bedrock/session.goose:748`, `src/protocol/bedrock/session.goose:777`, `src/protocol/bedrock/session.goose:1082`, `src/protocol/bedrock_packets/raknet.goose:264`
- **Signatures**: `protocol:bedrock:session:double_compression_256_to_16383` | `src/protocol/bedrock/session.goose:sess_batch_push_peer:decompress_then_recompress`
- **Expected**: Callers pass raw framed sub-packets directly to sess_batch_push_raw_peer / sess_batch_push_raw_broadcast_dim so each outbound coalesced 0xFE batch is compressed at most once.
- **Observed**: Although sess_batch_push_raw_* helpers exist (session.goose:199,210,221), hot callers still pass pre-wrapped compressed 0xFE packets (compressed at >= 256 bytes by wrap_game_batch) into sess_batch_push_peer / sess_batch_push_broadcast_dim. Because passthrough only fires when wrapped_pkt.len >= BEDROCK_TX_COALESCE_MAX_BYTES (16384), every compressed packet in [256..16383] bytes is compressed, immediately decompressed via decompress_game_batch, and re-compressed via wrap_game_batch_framed on flush.
- **Root Cause**: Incomplete migration from sess_batch_push_* to sess_batch_push_raw_* in session.goose callers (lines 550, 578, 642, 655, 748-757, 777-799, 1082-1109), coupled with a 16384-byte passthrough threshold on already-compressed packets (lines 258, 298, 346).
- **Reproduction**: Connect a Bedrock 26.66 client and trigger chunk pumping (pump_peer_chunks), full inventory sync (sync_player_inventory), furnace sync (sync_open_furnaces), or vitals/redstone packets whose payload is >= 256 bytes and < 16384 bytes compressed. -> Trace encode_* -> wrap_game_batch (Flate 0x00) -> sess_batch_push_peer/sess_batch_push_broadcast_dim -> decompress_game_batch -> wrap_game_batch_framed.
- **Notes**: bucket=confirmed; category=perf.compression; proposed_fix=Add raw-subpacket encoder variants (or skip wrap_game_batch) for chunk, inventory, vitals, furnace, and redstone packets and push them via sess_batch_push_raw_*; lower passthrough threshold for already-compressed standalone LevelChunk packets.

### `BH-R1-CAND-SQ09-05` (`BH-R1-229`) — Over-176 KiB JavaConn struct literals materialized on the call stack in java_proto::poll() accept path
- **Severity**: `P1` | **Status**: `root_cause_identified` | **Module**: `protocol.java.poll`
- **Locations**: `src/protocol/java/poll.goose:248`, `src/protocol/java/poll.goose:256`, `src/protocol/java/types.goose:32`, `src/protocol/java/types.goose:77`, `src/protocol/java/types.goose:78`, `src/protocol/java/types.goose:81`, `src/protocol/java/types.goose:83`
- **Signatures**: `protocol:java:poll:javaconn_stack_literal_over_176kib` | `src/protocol/java/poll.goose:accept:inline_javaconn_struct_literal`
- **Expected**: java_proto::poll() resets reused JavaConn slots in place and initializes new slots from a static zero template or in-place initializer without putting >64 KiB temporaries on the tick-thread stack (matching VP-PF03).
- **Observed**: Both poll.goose:248 and poll.goose:256 construct full >=180,224-byte (176.0 KiB+ minimum) JavaConn struct literals directly on the stack frame of poll(), risking stack overflow on 1 MiB default Windows/worker stacks and causing >=176 KiB zero-fill/copy stalls on every accepted socket (including reused closed slots).
- **Root Cause**: Missing reset_java_conn_in_place() helper and static template for JavaConn in src/protocol/java/poll.goose (distinct from BH-R1-022, which tracks the missing pre-auth connection count cap and s.conns vector shrinking).
- **Reproduction**: Inspect struct JavaConn inline fixed-cap arrays in src/protocol/java/types.goose:77-83 (loaded_chunks 8192 B + chunk_queue 8192 B + rx_buf 32768 B + tx_buf 131072 B = 180224 B minimum plus item/scalar fields). -> Inspect the accept loop in src/protocol/java/poll.goose:248 (slot reuse) and :256 (new push), both constructing inline JavaConn { ... } literals inside poll().
- **Notes**: bucket=confirmed; category=perf.stack_frame; proposed_fix=Reset reused slots in place (clearing vector lengths without zeroing 160 KiB unused array tails) and replace JavaConn {} literal at lines 248 and 256 with a static zero template or heap-backed rx/tx buffers.

### `BH-R1-CAND-SQ09-06` (`BH-R1-230`) — Permanent high-water-mark memory retention in RakNet (>=106.5 MiB) and NetherNet (>=14.5 MiB) peer buffers with pinned static zero templates
- **Severity**: `P1` | **Status**: `root_cause_identified` | **Module**: `protocol.bedrock.types`
- **Locations**: `src/protocol/bedrock/types.goose:48`, `src/protocol/bedrock/types.goose:58`, `src/protocol/bedrock/types.goose:62`, `src/protocol/bedrock/types.goose:72`, `src/protocol/bedrock/types.goose:76`, `src/protocol/bedrock/types.goose:209`, `src/protocol/bedrock/types.goose:210`, `src/protocol/bedrock/types.goose:214`, `src/protocol/bedrock/types.goose:215`, `src/protocol/bedrock/types.goose:218`, `src/protocol/bedrock/types.goose:221`, `src/protocol/bedrock/types.goose:224`, `src/protocol/bedrock/types.goose:268`, `src/protocol/bedrock/raknet.goose:33`, `src/protocol/bedrock/nethernet/types.goose:11`, `src/protocol/bedrock/nethernet/dtls.goose:76`, `src/protocol/bedrock/nethernet/dtls.goose:95`, `src/protocol/bedrock/nethernet/dtls.goose:96`, `src/protocol/bedrock/nethernet/dtls.goose:107`, `src/protocol/bedrock/nethernet/dtls.goose:119`, `src/protocol/bedrock/nethernet/dtls.goose:124`, `src/protocol/bedrock/nethernet/dtls.goose:128`, `src/protocol/bedrock/nethernet/dtls.goose:129`, `src/protocol/bedrock/nethernet/dtls.goose:150`, `src/protocol/bedrock/nethernet/dtls.goose:153`, `src/protocol/bedrock/nethernet/sctp.goose:47`, `src/protocol/bedrock/nethernet/sctp_chunks.goose:16`, `src/protocol/bedrock/nethernet/sctp_chunks.goose:74`
- **Signatures**: `protocol:bedrock:memory:unbounded_high_water_retx_reasm_dtls_retention` | `src/protocol/bedrock/types.goose:ensure_peer_buffers:never_shrunk_oversized_inline_rings`
- **Expected**: Retransmit rings are sized proportionally to the active window soft cap, disconnected/stopped peer buffers release memory when trailing slots are idle, and idle Java-only servers do not pin multi-MiB static zero templates.
- **Observed**: RakNet allocates PeerRetx (2048 * RetxEntry with data: u8[1500] >= 3,104,768 B; RETX_SLOTS=2048 is 8x soft cap 256) + PeerReasm (2 * SplitReassembly with part_bufs: u8[192000] >= 384,574 B) = >=3,489,342 B (~3.33 MiB) per peer (>=106.5 MiB at 32 peers), never shrunk on disconnect or stop(). NetherNet allocates DtlsSession (inline buffers >=282,624 B, ~277.3 KiB total via embedded SctpAssoc.frag_buf[..262144]) + SctpRetxRing (512 * SctpRetxEntry with data: u8[1280] >= 665,088 B) = >=947,712 B (~925.5 KiB) per peer (>=14.5 MiB at NN_MAX_PEERS=16), also never shrunk. Static g_zero_retx/g_zero_reasm (>=3.33 MiB) and g_dtls_zero/g_sctp_retx_zero (~925.5 KiB) stay permanently pinned even with 0 Bedrock peers, and .push(g_zero_*) copies multi-MiB structs by value.
- **Root Cause**: Over-provisioned inline fixed arrays in PeerRetx/PeerReasm/DtlsSession/SctpRetxRing combined with append-only global vectors that only toggle valid/active booleans on disconnect or stop() (types.goose:268-275).
- **Reproduction**: Connect up to 32 RakNet peers (and/or 16 NetherNet peers), then disconnect all peers and call stop(). -> Inspect g_retx, g_reasm, g_dtls, and g_sctp_retx lengths and RETX_SLOTS (2048) vs RAKNET_RETX_WINDOW_SOFT_CAP (256).
- **Notes**: bucket=confirmed; category=perf.memory_leak; proposed_fix=Right-size RETX_SLOTS from 2048 to 512 (4x savings, still 2x soft cap 256), shrink/reclaim trailing idle peer slots on disconnect and stop(), and avoid passing multi-MiB zero templates by value.

### `BH-R1-CAND-SQ09-07` (`BH-R1-231`) — tick_random_ticks_phase hardcodes DEFAULT_SIM_DISTANCE (8) instead of configured simulation_distance and double-deduplicates centers
- **Severity**: `P2` | **Status**: `root_cause_identified` | **Module**: `server.tick_world`
- **Locations**: `src/server/tick_world.goose:282`, `src/server/tick_world.goose:359`, `src/world/randomticks/tick_helpers.goose:23`, `src/world/randomticks/tick.goose:216`, `src/world/randomticks/tick.goose:228`, `src/core/config/types.goose:55`, `src/core/config/parser.goose:302`
- **Signatures**: `server:random_ticks:ignores_configured_simulation_distance` | `src/server/tick_world.goose:tick_random_ticks_phase:hardcoded_default_sim_distance`
- **Expected**: Random ticking respects configured simulation_distance (9x9 = 81 chunks at sim_dist=4) and avoids redundant O(U^2) center deduplication inside tick_world_near_players_collect_drops.
- **Observed**: cfg.java.simulation_distance is only sent to clients during handshake (handshake.goose:424) and is ignored by tick_random_ticks_phase, which hardcodes DEFAULT_SIM_DISTANCE = 8 (17x17 = 289 chunks, up to 3.57x excess chunk area vs sim_dist=4). In addition, tick_world_near_players_collect_drops re-deduplicates already-deduplicated g_rt_centers with an O(U^2) loop (random phase is 0.1030276 ms mean, 14.4% of bots20 MSPT).
- **Root Cause**: tick_random_ticks_phase signature lacks simulation_distance from Runtime.cfg and passes constant randomticks::DEFAULT_SIM_DISTANCE (tick_world.goose:359).
- **Reproduction**: Configure simulationDistance = 4 (e.g. bots20 profile) with viewDistance >= 8 or moving players leaving loaded chunks within radius 8. -> Observe tick_random_ticks_phase passes randomticks::DEFAULT_SIM_DISTANCE (8) at tick_world.goose:359 instead of cfg.java.simulation_distance.
- **Notes**: bucket=confirmed; category=perf.tick_latency; proposed_fix=Pass rt.cfg.java.simulation_distance into tick_random_ticks_phase and skip duplicate O(U^2) dedup in tick_world_near_players_collect_drops when caller provides unique centers.

### `BH-R1-CAND-SQ09-08` (`BH-R1-232`) — Online-mode tx_append runs O(N) linear tx_find_cipher(c.fd) scan per call, creating O(N^2) lookups per broadcast
- **Severity**: `P2` | **Status**: `root_cause_identified` | **Module**: `protocol.java.transport_io`
- **Locations**: `src/protocol/java/transport_io.goose:50`, `src/protocol/java/transport_io.goose:184`, `src/protocol/java/transport_io.goose:187`, `src/protocol/java/transport_io.goose:359`, `src/protocol/java/transport_io.goose:393`
- **Signatures**: `protocol:java:transport_io:linear_cipher_lookup_per_tx_append` | `src/protocol/java/transport_io.goose:tx_append:calls_linear_tx_find_cipher`
- **Expected**: Cipher state lookup is O(1) via a cipher_slot index stored on JavaConn, with single encryption pass per contiguous framed slice.
- **Observed**: Every tx_append call invokes tx_find_cipher(c.fd) (linear scan over g_tx_ciphers), producing O(N^2) scans across every broadcast and double scans/encryptions per split frame (header + payload in send_conn, prefix + suffix in flush_move_batch).
- **Root Cause**: Cipher table g_tx_ciphers is keyed solely by fd and probed linearly inside tx_append (transport_io.goose:50,359) instead of indexing directly from JavaConn.
- **Reproduction**: Enable online_mode with N encrypted Java connections so g_tx_ciphers.len == N. -> Flush a movement batch (2 tx_append calls per moving connection at transport_io.goose:184,187) or call send_conn with compression enabled (2 tx_append calls per packet for header + body).
- **Notes**: bucket=confirmed; category=perf.scaling; proposed_fix=Cache cipher_idx: i32 = -1 directly on JavaConn (updated on cipher register/swap-remove) or embed the 32-byte key+iv on JavaConn.

### `BH-R1-CAND-SQ09-09` (`BH-R1-233`) — send_observers_then_owner_dim double-scans s.conns, re-frames/re-compresses for owner, and issues immediate flush_tx
- **Severity**: `P2` | **Status**: `root_cause_identified` | **Module**: `protocol.java.transport_io`
- **Locations**: `src/protocol/java/transport_io.goose:393`, `src/protocol/java/transport_io.goose:535`, `src/protocol/java/transport_io.goose:657`, `src/protocol/java/transport_io.goose:659`
- **Signatures**: `protocol:java:transport_io:send_observers_then_owner_dim_double_scan_recompress` | `src/protocol/java/transport_io.goose:send_observers_then_owner_dim:unshared_owner_send_conn`
- **Expected**: send_observers_then_owner_dim mirrors send_observers_then_owner by scanning s.conns once and reusing the pre-framed/compressed g_bcast_framed buffer for the owner without redundant compression or mid-tick flush_tx.
- **Observed**: send_observers_then_owner_dim scans s.conns up to twice across >=176 KiB JavaConn slots, calls broadcast_play_except_dim to frame/compress for observers, then calls send_conn(s.conns[owner_idx], pkt) which re-frames/re-compresses the identical packet and performs an immediate tcp_send syscall inside flush_tx.
- **Root Cause**: send_observers_then_owner_dim (transport_io.goose:657) delegates separately to broadcast_play_except_dim and send_conn instead of sharing g_bcast_framed in a single pass.
- **Reproduction**: With >= 2 Java players in the same dimension, trigger any metadata/vitals update routed through send_observers_then_owner_dim. -> Trace the initial s.conns loop finding owner_idx/owner_fd, followed by broadcast_play_except_dim (second scan + compression), followed by send_conn (re-compression + flush_tx syscall).
- **Notes**: bucket=confirmed; category=perf.compression; proposed_fix=Unify observer+owner framing via shared g_bcast_framed in one loop (deferring owner append until loop end) and rely on end-of-tick flush_all_tx.

### `BH-R1-CAND-SQ09-10` (`BH-R1-234`) — Unbudgeted synchronous disk I/O on the 20 Hz tick thread during player disconnects, container autosave, and chunk eviction
- **Severity**: `P2` | **Status**: `root_cause_identified` | **Module**: `server.tick_players`
- **Locations**: `src/protocol/java/poll.goose:91`, `src/protocol/java/poll.goose:157`, `src/protocol/bedrock/poll.goose:191`, `src/protocol/bedrock/poll.goose:323`, `src/server/tick_players.goose:559`, `src/server/tick_players.goose:622`, `src/server/tick_players.goose:675`, `src/world/world/chunks.goose:396`, `src/world/world/chunks.goose:403`, `src/world/world/chunks.goose:491`
- **Signatures**: `server:io:unbudgeted_sync_disk_writes_on_tick_thread` | `src/server/tick_players.goose:tick_maintenance_phase:sync_unbudgeted_saves`
- **Expected**: Disk writes on the 20 Hz tick thread are either offloaded or bounded by per-tick budgets and region-batched so disconnect bursts and container saves cannot stall ticks past 50 ms.
- **Observed**: disconnect_java_conn (java/poll.goose:157) and Bedrock disconnect teardown (bedrock/poll.goose:323) synchronously execute player_persistence::save_player_by_uuid per disconnecting player with zero budget. tick_maintenance_phase (tick_players.goose:675) synchronously writes the entire containers file via container::save_file with no budget. unload_chunk_dim (world/chunks.goose:403) and chunk eviction (world/chunks.goose:491) invoke persistence::save_chunk_file per individual chunk instead of region-batched writes.
- **Root Cause**: Synchronous file write calls invoked directly inside disconnect handlers, tick_maintenance_phase, and per-chunk eviction paths without a budgeted save queue or region batching.
- **Reproduction**: Enable world persistence with active players and dirty containers. -> Disconnect multiple Java/Bedrock players in the same tick, or wait for the autosave tick when containers.dirty is true, or evict dirty chunks across multiple regions.
- **Notes**: bucket=confirmed; category=perf.blocking_io; proposed_fix=Queue disconnect player snapshots into a budgeted save queue (flushed fully on shutdown), budget/chunk container serialization, and batch evicted dirty chunks per region via flush_dirty_indices_batched.

### `BH-R1-CAND-SQ09-11` (`BH-R1-235`) — mob::tick_all repeats O(M*P) player scans 3x per tick and mobspawn::spawn_tick recomputes O(C*P) spawnable chunks inside per-chunk loop
- **Severity**: `P2` | **Status**: `root_cause_identified` | **Module**: `entity.mob.brain`
- **Locations**: `src/entity/mob/brain.goose:33`, `src/entity/mob/brain.goose:112`, `src/entity/mob/brain.goose:424`, `src/entity/mob/brain.goose:485`, `src/entity/mob/brain.goose:537`, `src/entity/mob/brain_goals.goose:240`, `src/entity/mobspawn.goose:615`, `src/entity/mobspawn.goose:634`, `src/entity/mobspawn.goose:672`, `src/entity/mobspawn.goose:679`
- **Signatures**: `entity:mob:triple_player_scan_and_unhoisted_spawn_cap_count` | `src/entity/mobspawn.goose:spawn_tick:unhoisted_count_spawnable_chunks_dim`
- **Expected**: mob::tick_all computes player proximity and sim-distance membership once per mob (skipping player->mob collision when nearest player is far), and mobspawn::spawn_tick computes per-dimension mob category counts and spawnable chunk counts once per dimension.
- **Observed**: mob::tick_all scans pmgr.players 3 separate times per living mob: in tick_single_mob_with_scratch (brain.goose:112), player->mob soft collision (brain.goose:485, without distance gate), and is_within_sim_dist_dim during mob<->mob push gather (brain.goose:537). Meanwhile mobspawn::spawn_tick invokes count_by_category_dim (O(M), mobspawn.goose:672) and count_spawnable_chunks_dim (O(C*P), mobspawn.goose:679) on every unique player chunk iteration for O(U*(M + C*P)) work.
- **Root Cause**: Unshared per-mob proximity flags across brain.goose phases and unhoisted dimension-invariant cap queries inside the player-chunk loop of mobspawn.goose:634.
- **Reproduction**: Spawn M living mobs with P online players spread across U unique chunks in a world with C loaded chunks. -> Profile mob::tick_all (20 Hz) and mobspawn::spawn_tick (4 Hz).
- **Notes**: bucket=confirmed; category=perf.scaling; proposed_fix=Cache nearest_player_dist_sq and in_sim_dist flags on Mob during step 1 (gate step 2 on dist_sq <= push_rad_sq, reuse flag in step 3); hoist count_by_category_dim and count_spawnable_chunks_dim into a 3-dimension cache in spawn_tick.

### `BH-R1-CAND-SQ09-12` (`BH-R1-236`) — crossplay::tick_player_push uses O(B*N) brute-force scan over pmgr.players instead of reusing CSR spatial hash
- **Severity**: `P2` | **Status**: `root_cause_identified` | **Module**: `protocol.crossplay.sync_player_state`
- **Locations**: `src/protocol/crossplay/sync_player_state.goose:140`, `src/protocol/crossplay/sync_player_state.goose:165`, `src/protocol/crossplay/sync_player_state.goose:230`, `src/protocol/crossplay/sync_player_state.goose:240`, `src/entity/spatial_push.goose:433`
- **Signatures**: `protocol:crossplay:player_push:brute_force_o_bn_scan` | `src/protocol/crossplay/sync_player_state.goose:compute_player_push_motion:linear_player_scan`
- **Expected**: Bedrock player separation resolves neighbors via the existing zero-allocation CSR spatial hash grid (spatial::resolve_player_pushes_with_scratch) in near-O(N) time.
- **Observed**: Every Bedrock player triggers a full linear pass over all large inline Player structs in pmgr.players (O(B*N) cache-unfriendly strides).
- **Root Cause**: compute_player_push_motion (sync_player_state.goose:140) performs a nested loop over pmgr.players instead of calling spatial::resolve_player_pushes_with_scratch (spatial_push.goose:433).
- **Reproduction**: Connect B Bedrock players alongside N total online players. -> Observe tick_player_push (sync_player_state.goose:230) iterates all players (line 240) and calls compute_player_push_motion (line 140), which scans all N pmgr.players entries linearly (line 165).
- **Notes**: bucket=confirmed; category=perf.scaling; proposed_fix=Reuse spatial::resolve_player_pushes_with_scratch with persistent module scratch buffers when online player count exceeds a small threshold (e.g. > 8).

### `BH-R1-CAND-SQ09-13` (`BH-R1-237`) — Scalar byte-by-byte compact_tx_buf/compact_rx_buf shifts and bit-by-bit SCTP CRC-32C loop on hot transport paths
- **Severity**: `P2` | **Status**: `root_cause_identified` | **Module**: `protocol.java.transport_io`
- **Locations**: `src/protocol/java/transport_io.goose:20`, `src/protocol/java/transport_io.goose:208`, `src/protocol/java/transport_io.goose:299`, `src/protocol/java/poll.goose:190`, `src/protocol/java/poll.goose:378`, `src/protocol/java/poll.goose:504`, `src/protocol/bedrock/nethernet/sctp_chunks.goose:80`
- **Signatures**: `protocol:transport:scalar_compaction_and_bitwise_sctp_crc32c` | `src/protocol/bedrock/nethernet/sctp_chunks.goose:sctp_crc32c_step:bitwise_8iter_loop`
- **Expected**: Socket buffers use ring-buffer indexing or native memmove compaction, and SCTP CRC-32C uses at least a 256-entry lookup table (or hardware CRC32C intrinsic).
- **Observed**: compact_tx_buf (transport_io.goose:208) and compact_rx_buf (java/poll.goose:190) shift up to 64 KiB / 32 KiB one byte per Goose loop iteration with an inner bounds check. sctp_crc32c_step (sctp_chunks.goose:80) executes 8 conditional bit-shift iterations per byte on every inbound and outbound NetherNet SCTP packet.
- **Root Cause**: Missing bulk slice copy / ring buffer on JavaConn rx/tx buffers and unaccelerated bitwise CRC-32C implementation in sctp_chunks.goose:80.
- **Reproduction**: Cause partial TCP send/recv under backpressure so tx_head >= TX_COMPACT_THRESHOLD (65536) or rx_head triggers compact_rx_buf. -> Transfer large resource packs or chunk streams over Bedrock NetherNet SCTP and profile sctp_crc32c_step.
- **Notes**: bucket=confirmed; category=perf.cpu_hotspot; proposed_fix=Replace bitwise sctp_crc32c_step with a static 256-entry Castagnoli lookup table (or runtime intrinsic) and convert compact_tx_buf/compact_rx_buf to bulk memmove or circular ring indices.

### `BH-R1-CAND-SQ09-14` (`BH-R1-238`) — world::scheduler performs dictionary lookups/inserts inside every heap compare/swap and O(D^2) linear dedup on dirty_light/relit_chunks
- **Severity**: `P2` | **Status**: `root_cause_identified` | **Module**: `world.world.scheduler`
- **Locations**: `src/world/world/scheduler.goose:60`, `src/world/world/scheduler.goose:67`, `src/world/world/scheduler.goose:79`, `src/world/world/scheduler.goose:204`, `src/world/world/scheduler.goose:211`, `src/world/world/scheduler.goose:218`, `src/world/world/scheduler.goose:224`, `src/world/world/scheduler.goose:232`, `src/world/world/scheduler.goose:233`
- **Signatures**: `world:scheduler:dict_probe_in_heap_and_o_d2_dirty_light` | `src/world/world/scheduler.goose:sched_swap:dict_insert_per_heap_swap`
- **Expected**: Heap comparisons read inline sequence numbers without hash probes, heap swaps update indices directly with minimal hash traffic, dirty light queues deduplicate in O(1), and drain_relit_chunks_budgeted avoids O(D) front-shift + repeated pops.
- **Observed**: sched_heap_less (scheduler.goose:218) calls dict_probe(g_sched_index, ...) (line 211) on tie-breaks, and sched_swap (line 224) performs two full insert(g_sched_index, ...) operations (lines 232-233) on every sift step; g_sched_index (line 204) also never shrinks after bursts. queue_dirty_light (line 60) and push_relit_unique (line 67) scan vectors linearly (O(D^2)), and drain_relit_chunks_budgeted (line 79) shifts remaining items forward and calls pop() n times.
- **Root Cause**: Sequence tie-break stored out-of-line in g_sched_index instead of inside ScheduledTick, and unindexed linear vectors used for w.dirty_light / w.relit_chunks.
- **Reproduction**: Trigger a large chain of redstone/fluid scheduled ticks sharing identical due_tick values (invoking tie-breaks in sched_heap_less and swaps in sched_swap). -> Trigger mass block edits or explosions queuing D dirty lighting chunks into w.dirty_light and w.relit_chunks.
- **Notes**: bucket=confirmed; category=perf.data_structures; proposed_fix=Store seq inline in ScheduledTick, update slot indices in place or defer final write in sift_up/sift_down, add a per-chunk dirty/relit flag or hash set for O(1) dedup, and use a ring cursor for relit_chunks.

### `BH-R1-CAND-SQ09-15` (`BH-R1-239`) — Missing dedup on pending_air_metadata and never-shrinking high-water-mark scratch arrays (g_tnt_expls, g_effect_sync_entries)
- **Severity**: `P2` | **Status**: `root_cause_identified` | **Module**: `protocol.java.transport_queue`
- **Locations**: `src/protocol/java/transport_queue.goose:132`, `src/server/tick_state.goose:60`, `src/entity/combat_sim/types.goose:199`, `src/protocol/crossplay/sync_player_state.goose:35`, `src/protocol/crossplay/sync_player_state.goose:58`, `src/protocol/crossplay/sync_player_state.goose:59`, `src/protocol/crossplay/sync_player_state.goose:63`, `src/protocol/crossplay/sync_player_state.goose:67`
- **Signatures**: `server:queues:missing_air_meta_dedup_and_never_shrinking_arrays` | `src/protocol/java/transport_queue.goose:queue_player_air_metadata:missing_entity_dedup`
- **Expected**: queue_player_air_metadata coalesces/deduplicates entries per entity_id within a tick (matching other tracker queues), and transient burst buffers reclaim excess backing capacity after peak spikes.
- **Observed**: queue_player_air_metadata (transport_queue.goose:132) pushes duplicate entries unconditionally for the same entity_id. g_tnt_expls (tick_state.goose:60, storing ExplosionResult defined at combat_sim/types.goose:199) and g_effect_sync_players / g_effect_sync_entries (sync_player_state.goose:58-59, 64 entries per ever-allocated player index) retain peak allocation capacity for the lifetime of the server process.
- **Root Cause**: Missing entity_id coalescing check in queue_player_air_metadata and lack of capacity-cap/shrink policy on burst-allocated global dynamic arrays.
- **Reproduction**: Call queue_player_air_metadata multiple times for the same entity_id within one tick and inspect s.pending_air_metadata length. -> Detonate a large chain of primed TNT in one tick (growing g_tnt_expls of large ExplosionResult structs with blocks: BlockHit[..512]) or churn high player slot indices (growing g_effect_sync_entries by 64 entries per slot).
- **Notes**: bucket=confirmed; category=perf.memory_leak; proposed_fix=Update existing entry in pending_air_metadata when entity_id matches (OR-ing include_health), and reset/reallocate g_tnt_expls and idle trailing g_effect_sync_* backing buffers above a steady-state cap.

### `BH-R1-CAND-SQ09-16` (`BH-R1-240`) — poll_nethernet_http runs unconditionally with 0 Bedrock peers, calling tcp_accept, time_ns(), and full player::online_count(pmgr) scan every tick and sub-tick
- **Severity**: `P2` | **Status**: `root_cause_identified` | **Module**: `protocol.bedrock.nethernet.signaling_http`
- **Locations**: `src/server/server_loop.goose:181`, `src/server/server.goose:417`, `src/protocol/bedrock/poll.goose:494`, `src/protocol/bedrock/nethernet/signaling_http.goose:457`, `src/protocol/bedrock/nethernet/signaling_http.goose:463`, `src/protocol/bedrock/nethernet/signaling_http.goose:485`, `src/protocol/bedrock/nethernet/signaling_http.goose:486`
- **Signatures**: `protocol:bedrock:nethernet:unconditional_http_poll_online_count_scan` | `src/protocol/bedrock/nethernet/signaling_http.goose:nethernet_poll_http:missing_active_conn_guard`
- **Expected**: nethernet_poll_http skips time_ns(), player::online_count(pmgr), and the NN_MAX_HTTP_CONNS loop when zero HTTP signaling sockets are active (or passes precomputed online_cnt lazily only when answering a request).
- **Observed**: On every 20 Hz tick and 2 ms sub-tick poll slice when peers.len == 0, nethernet_poll_http calls net::tcp_accept (line 463), time_ns() (line 485), and player::online_count(pmgr) (line 486, scanning all pmgr.players structs) plus scans all 16 HTTP slots even when 0 HTTP connections are open.
- **Root Cause**: Missing active_http_conn_count fast-path guard after tcp_accept returns < 0 in nethernet_poll_http (signaling_http.goose:457-486).
- **Reproduction**: Run a server with Bedrock enabled and 20 Java-only bots connected (0 Bedrock peers, 0 NetherNet HTTP connections, e.g. bots20). -> Observe server_loop.goose:181 (20 Hz) and server.goose:417 (2 ms sub-tick loop) unconditionally call bedrock_proto::poll_nethernet_http.
- **Notes**: bucket=confirmed; category=perf.tick_latency; proposed_fix=Track g_nn.active_conns and return immediately after tcp_accept < 0 when active_conns == 0; compute player::online_count lazily only when formatting an HTTP response.

### `BH-R1-CAND-SQ09-17` (`BH-R1-241`) — pack_idxs_into_sec4 and pack_idxs_into_sec8 pass 4,608 bytes of fixed arrays (u8[4096] + u16[256]) by value
- **Severity**: `P3` | **Status**: `root_cause_identified` | **Module**: `world.chunk_sections`
- **Locations**: `src/world/chunk_sections.goose:542`, `src/world/chunk_sections.goose:557`
- **Signatures**: `world:chunk_sections:pack_idxs_pass_by_value_4608b` | `src/world/chunk_sections.goose:pack_idxs_into_sec4:value_array_params`
- **Expected**: Palette and block index arrays are passed by const reference/slice (const u16[:], const u8[:]) with zero 4.5 KiB stack copies.
- **Observed**: Both functions accept pal: u16[256] (512 B) and idxs: u8[4096] (4,096 B) by value, copying 4,608 bytes onto the call stack on every section pack.
- **Root Cause**: Missing reference/slice qualifier on array parameters in pack_idxs_into_sec4 and pack_idxs_into_sec8.
- **Reproduction**: Inspect function signatures of pack_idxs_into_sec4 (chunk_sections.goose:542) and pack_idxs_into_sec8 (chunk_sections.goose:557). -> Trigger chunk section repacking/loading across many sections.
- **Notes**: bucket=confirmed; category=perf.stack_frame; proposed_fix=Change parameters to const u16[256]& / const u8[4096]& (or slices const u16[:], const u8[:]).

### `BH-R1-CAND-SQ09-18` (`BH-R1-242`) — tick_world scans containers.hoppers 3x per tick across all dimensions regardless of per-dimension hopper counts
- **Severity**: `P3` | **Status**: `root_cause_identified` | **Module**: `server.tick_world`
- **Locations**: `src/server/tick_world.goose:273`, `src/server/tick_world.goose:274`, `src/server/tick_world.goose:275`
- **Signatures**: `server:tick_world:triple_hopper_scan_across_empty_dims` | `src/server/tick_world.goose:hoppers:unconditional_3dim_calls`
- **Expected**: Hoppers are ticked in a single pass or gated by per-dimension active hopper counts.
- **Observed**: Whenever containers.hoppers.len > 0, the server calls tick_all_hoppers_with_redstone_dim three times per tick (once per dimension), performing 2 redundant full-vector passes in single-dimension worlds.
- **Root Cause**: Single total-length guard (if containers.hoppers.len > 0) guarding 3 separate dimension-filtered calls at tick_world.goose:273-275.
- **Reproduction**: Place 1+ hoppers solely in the Overworld (none in Nether or End). -> Inspect tick_world.goose:273-275: tick_all_hoppers_with_redstone_dim is invoked unconditionally for DIM_OVERWORLD, DIM_NETHER, and DIM_END every tick.
- **Notes**: bucket=confirmed; category=perf.tick_latency; proposed_fix=Maintain per-dimension hopper counts on container::Store or dispatch by each hopper's own dim in a single pass.


## SQ10 — Crossplay, Extensions, Difftest Oracle & CI/Workflows

### `BH-R1-CAND-SQ10-01` (`BH-R1-243`) — pl9_encode_java_particle drops /particle force flag on the wire and zeros sy/sz speed components
- **Severity**: `P1` | **Status**: `root_cause_identified` | **Module**: `protocol.crossplay.chat_pl9`
- **Locations**: `src/protocol/crossplay/chat_pl9.goose:323`, `src/protocol/crossplay/chat_pl9.goose:336`, `src/protocol/crossplay/chat_pl9.goose:734`, `src/protocol/crossplay/chat_pl9.goose:812`, `src/protocol/java_packets/damage_feedback.goose:83`, `src/protocol/java_packets/damage_feedback.goose:420`, `src/protocol/java_packets/damage_feedback.goose:434`
- **Signatures**: `protocol:crossplay:particle:java_force_flag_and_sy_sz_dropped` | `src/protocol/crossplay/chat_pl9.goose:pl9_encode_java_particle:hardcoded_no_override_zero_sy_sz`
- **Expected**: Vanilla Java 26.3 sets `override_limiter` and `always_show` per `force` so forced particles render up to 512 blocks and under Minimal particle settings, and applies `speed` uniformly across `(sx, sy, sz)`.
- **Observed**: `pl9_encode_java_particle` always calls `encode_level_particles_simple(..., speed as f32, 0.0, 0.0, count)` which hardcodes `override_limiter=false, always_show=false` and zeros `sy`/`sz`, so Java clients drop distant/Minimal forced particles and collapse Y/Z velocity.
- **Root Cause**: `pl9_encode_java_particle` (`chat_pl9.goose:323-350`) lacks a `force: bool` parameter, delegates to `encode_level_particles_simple` (`damage_feedback.goose:420-435`) instead of `encode_level_particles_with_override`, and passes `0.0, 0.0` for `sy, sz` (which `finish_level_particles` writes as distinct `f32be` fields). Distinct from BH-R1-010 (default parameterized particle option payloads).
- **Reproduction**: Execute `/particle minecraft:flame 0 64 40 1 1 1 0.5 10 force` with a Java 26.3 client positioned >32 blocks away or using Minimal particles. -> Observe `sync_pl9_domain_store_dim` calls `pl9_encode_java_particle` without passing `ev.force`. -> Inspect the emitted Java 26.3 ClientboundLevelParticlesPacket (CB 0x30): `override_limiter=0`, `always_show=0`, and `(sx, sy, sz)=(0.5, 0.0, 0.0)`.
- **Notes**: bucket=confirmed; category=crossplay.particles; proposed_fix=Pass ev.force through pl9_encode_java_particle to encode_level_particles_with_override and pass (speed, speed, speed) for (sx, sy, sz) matching Vanilla CB 0x30.

### `BH-R1-CAND-SQ10-02` (`BH-R1-244`) — discover_local_packs drops final directory entry without trailing newline and fails to strip Windows CR
- **Severity**: `P1` | **Status**: `root_cause_identified` | **Module**: `protocol.resourcepack_auto`
- **Locations**: `src/protocol/resourcepack_auto.goose:160`, `src/protocol/resourcepack_auto.goose:167`, `src/protocol/resourcepack_auto.goose:168`, `src/protocol/resourcepack_auto.goose:169`
- **Signatures**: `protocol:resourcepack:auto_discover:drops_last_entry_and_crlf` | `src/protocol/resourcepack_auto.goose:discover_local_packs:missing_eof_flush_and_cr_trim`
- **Expected**: Every entry returned by `list_dir` is processed regardless of trailing newline presence, and trailing `\r` is stripped before filename/extension comparison.
- **Observed**: `for end in listing.len { if listing[end] != '\n' { continue; } let name = listing[start..end]; ... }` silently ignores any trailing segment after the last `\n` and keeps `\r` inside `name`.
- **Root Cause**: Loop only slices on literal `'\n'` inside `0..listing.len` instead of iterating to `end == listing.len` and trimming `'\r'` (unlike `src/plugin/datapack_loader.goose` and `src/plugin/discovery.goose`).
- **Reproduction**: Enable `resource_packs.auto_discover = true` with a pack directory whose `list_dir` output omits a trailing `\n` (e.g. a single pack `custom.zip`) or uses `\r\n` line endings on Windows. -> Call `discover_local_packs(reg, settings, java_base_url, excluded_path)`. -> Observe the final (or sole) entry is skipped without trailing `\n`, and CRLF entries retain `\r`, failing `.zip`/`.mcpack`, `COOLDOWN_PACK_NAME`, and `is_dir` checks.
- **Notes**: bucket=confirmed; category=resourcepack.discovery; proposed_fix=Iterate while start < listing.len scanning to next '\n' or listing.len and strip trailing '\r' before matching.

### `BH-R1-CAND-SQ10-03` (`BH-R1-245`) — ext_sidecar_build_cmd executes arbitrary unallowlisted ipc.runtime binaries and allows backslash/single-quote chars
- **Severity**: `P1` | **Status**: `root_cause_identified` | **Module**: `server.extension_host`
- **Locations**: `src/server/extension_host.goose:281`, `src/server/extension_host.goose:328`, `src/server/extension_host.goose:332`, `src/server/extension_host.goose:354`, `src/plugin/discovery.goose:489`, `src/plugin/discovery.goose:532`, `src/plugin/discovery.goose:705`
- **Signatures**: `server:extension_host:sidecar:arbitrary_runtime_exec_and_quoting` | `src/server/extension_host.goose:ext_sidecar_build_cmd:unallowlisted_runtime_fallback`
- **Expected**: Sidecar spawning must reject any `ipc.runtime` outside an explicit policy-approved interpreter allowlist, gate native/direct executables behind explicit policy opt-in, and reject or escape quoting metacharacters (`\`, `'`) across POSIX `lw_ext_parse_argv` and Windows `CreateProcessA`.
- **Observed**: Any unrecognized `desc.runtime` string from disk manifests is executed verbatim via `execvp`/`CreateProcessA`, and `ext_sidecar_safe_arg` only blocks bytes `< 32`, `127`, and `"` (`34`), allowing `\` and `'` that alter argv parsing and trailing-backslash quoting.
- **Root Cause**: `ext_sidecar_build_cmd` (`extension_host.goose:354`) has an open `else { ext_sidecar_append_arg(out_cmd, desc.runtime); }` fallback with no runtime allowlist or `allow_native_ffi` check, and `ext_sidecar_safe_arg` (`extension_host.goose:281-284`) omits `'` and unsafe `\` escaping. Distinct from BH-R1-013 and BH-R1-029..035.
- **Reproduction**: Place an `extension.yml` or `livingworld.ext.json` under `extensions/` specifying an arbitrary `ipc.runtime` (e.g. `powershell`, `/bin/sh`, or an absolute binary path) or an `entry` path containing single quotes or a trailing backslash before whitespace. -> Start the server with `LIVINGWORLD_EXT_AUTO_SPAWN` enabled so `ext_host_spawn_all_sidecars` calls `ext_sidecar_build_cmd`. -> Observe line 354 falls through to `ext_sidecar_append_arg(out_cmd, desc.runtime)` without checking an allowlist or `rt.policy.allow_native_ffi`.
- **Notes**: bucket=confirmed; category=security.extension_host; proposed_fix=Fail closed on unknown desc.runtime, gate direct/native executables on policy allow_native_ffi, and properly escape or disallow single quotes and backslashes for both POSIX and Windows argv parsers.

### `BH-R1-CAND-SQ10-04` (`BH-R1-246`) — ext_host_discover_and_load auto-grants untrusted disk manifest capabilityMask without policy intersection
- **Severity**: `P1` | **Status**: `root_cause_identified` | **Module**: `server.extension_host`
- **Locations**: `src/server/extension_host.goose:553`, `src/server/extension_host.goose:590`, `src/plugin/discovery.goose:523`, `src/plugin/discovery.goose:694`
- **Signatures**: `server:extension_host:security:unrestricted_manifest_capability_grant` | `src/server/extension_host.goose:ext_host_discover_and_load:unbounded_cap_all_mask_grant`
- **Expected**: Requested capabilities from untrusted disk manifests must be intersected with an operator-configured policy allowlist (or `rt.policy.default_caps` unless explicitly approved), preventing self-escalation to `CAP_FILESYSTEM`, `CAP_PACKETS`, `CAP_WORLD_WRITE`, etc.
- **Observed**: Any manifest that specifies `capabilityMask` is granted every bit in `CAP_ALL_MASK` (only `CAP_NETWORK` is later checked by `policy_allows_cap`), allowing self-elevation to filesystem, raw packets, world write, entities, inventory, and custom content.
- **Root Cause**: `extension_host.goose:553` replaces `rt.policy.default_caps` with raw `item.capability_mask`, and line `590` masks only against `plugin::CAP_ALL_MASK` rather than policy-permitted capabilities.
- **Reproduction**: Drop an extension manifest (`extension.yml` or `livingworld.ext.json`) setting `capabilityMask: 4294967295` into an auto-discovered directory. -> Run `ext_host_discover_and_load(rt, cfg)` with restrictive `rt.policy.default_caps`. -> Observe `ext_host_discover_and_load` copies `item.capability_mask` into `m.capabilities` at line 553 and grants `m.capabilities & plugin::CAP_ALL_MASK` verbatim at line 590.
- **Notes**: bucket=confirmed; category=security.extension_host; proposed_fix=Intersect requested manifest.capabilities with rt.policy.default_caps (or an explicit per-extension config allowlist) before calling grant_capabilities.

### `BH-R1-CAND-SQ10-05` (`BH-R1-247`) — Java263Bot never decodes chat packets, leaving chat_messages empty and masking Java parity diffs
- **Severity**: `P1` | **Status**: `root_cause_identified` | **Module**: `tools.difftest`
- **Locations**: `tools/difftest/difftest.py:257`, `tools/difftest/difftest.py:503`, `tools/difftest/difftest.py:768`, `tools/difftest/difftest.py:1218`
- **Signatures**: `tools:difftest:java_bot:chat_messages_never_populated` | `tools/difftest/difftest.py:Java263Bot._handle_play_packet:missing_chat_handlers`
- **Expected**: `Java263Bot._handle_play_packet` decodes Java 26.3 `system_chat`, `player_chat`, and `disguised_chat` packets into `self.chat_messages` (normalized text) so both Java and crossplay diffs compare real messages.
- **Observed**: `self.chat_messages` is initialized to `[]` at line 257, exported at line 768, and diffed at line 1218, but never appended to anywhere in `Java263Bot`.
- **Root Cause**: Missing clientbound chat packet branches in `Java263Bot._handle_play_packet` (`tools/difftest/difftest.py:503`).
- **Reproduction**: Run `tools/difftest/difftest.py --edition java --mode both` on any scenario whose command/chat output diverges between Vanilla 26.3 and LivingWorld. -> Inspect `Java263Bot._handle_play_packet` (lines 503+): no handler exists for `system_chat`, `player_chat`, or `disguised_chat`. -> Observe `snapshot()["chat_messages"]` is always `[]` on Java (silently false-passing Java vs Vanilla), while `--edition crossplay` compares `[]` against `bedrock_bot.py`'s populated `chat_messages`, causing spurious diffs.
- **Notes**: bucket=confirmed; category=difftest.comparator; proposed_fix=Decode Protocol 777 system_chat, player_chat, and disguised_chat packets into plain text in Java263Bot.chat_messages and normalize Bedrock PK_TEXT entries for cross-edition comparison.

### `BH-R1-CAND-SQ10-06` (`BH-R1-248`) — diff_snapshots omits player pos and xp_progress, and ContainerSetContent compares only slot count
- **Severity**: `P1` | **Status**: `root_cause_identified` | **Module**: `tools.difftest`
- **Locations**: `tools/difftest/difftest.py:675`, `tools/difftest/difftest.py:684`, `tools/difftest/difftest.py:748`, `tools/difftest/difftest.py:1106`, `tools/difftest/difftest.py:1156`
- **Signatures**: `tools:difftest:comparator:omits_pos_xp_progress_and_slot_items` | `tools/difftest/difftest.py:diff_snapshots:missing_pos_xp_progress_slot_contents`
- **Expected**: `diff_snapshots` should compare player `pos` (with float tolerance), `xp_progress`, and per-slot container item contents (including incremental `ContainerSetSlot` updates).
- **Observed**: `pos` is captured in `snapshot()` but never compared in `diff_snapshots`; `xp_progress` is parsed in `SetExperience` (0x69) but omitted from both `snapshot()` and `diff_snapshots`; `ContainerSetContent` (0x12) stores only `count` (`self.containers[str(wid)] = count`) and `ContainerSetSlot` is completely unhandled.
- **Root Cause**: Incomplete snapshot schema and comparator fields in `difftest.py:675-684, 748-770, 1156-1222`.
- **Reproduction**: Run a difftest scenario where teleport/knockback position, `xp_progress` bar fill, or actual items inside a chest/inventory differ between Vanilla and LivingWorld while the container slot count remains identical. -> Inspect `snapshot()` (line 748), `diff_snapshots()` (lines 1106, 1156), and `ContainerSetContent` handler (lines 675-684). -> Observe zero diffs reported.
- **Notes**: bucket=confirmed; category=difftest.comparator; proposed_fix=Export xp_progress in snapshot(), compare pos and xp_progress with float tolerance in diff_snapshots(), and decode/diff slot item IDs, counts, and ContainerSetSlot updates.

### `BH-R1-CAND-SQ10-07` (`BH-R1-249`) — --edition crossplay executes Java then Bedrock sequentially on mutated world without cleanup, expectations, or CLI flags
- **Severity**: `P1` | **Status**: `root_cause_identified` | **Module**: `tools.difftest`
- **Locations**: `tools/difftest/difftest.py:2501`, `tools/difftest/difftest.py:2502`, `tools/difftest/difftest.py:2503`, `tools/difftest/difftest.py:2504`
- **Signatures**: `tools:difftest:crossplay:no_cleanup_expectations_or_cli_flags` | `tools/difftest/difftest.py:main:crossplay_branch_missing_isolation`
- **Expected**: In `--edition crossplay`, Java and Bedrock runs must each start from an equivalent clean world state (via cleanup or fresh server reset), enforce `check_expectations`, and honor CLI pacing/retry/lockstep options.
- **Observed**: Crossplay runs leak state from Java into Bedrock and across scenarios, ignore all `expect` blocks, and ignore CLI timeout/pacing/retry/lockstep flags on the Java call.
- **Root Cause**: The `else: # crossplay` branch in `main()` (`tools/difftest/difftest.py:2501-2510`) omits teardown/isolation calls, `check_expectations`, and CLI keyword arguments passed by the `java` branch.
- **Reproduction**: Run `tools/difftest/difftest.py --edition crossplay` on any scenario that places/breaks blocks, spawns entities, or alters player state, or defines `expect` assertions. -> Inspect lines 2501-2510: `run_scenario_on_port(args.lw_port, sc, host=args.host)` runs first, immediately followed by `run_bedrock_scenario(args.host, args.bedrock_port, sc)` against the exact same server instance. -> Observe Bedrock sees the world already mutated by the Java run, inter-scenario cleanup is never executed, `check_expectations` is never called, and CLI pacing/retry/lockstep arguments are dropped from `run_scenario_on_port`.
- **Notes**: bucket=confirmed; category=difftest.isolation; proposed_fix=Run scenario cleanup between Java and Bedrock passes and between sequential scenarios in crossplay/bedrock modes, invoke check_expectations, and forward CLI pacing/retry/lockstep flags.

### `BH-R1-CAND-SQ10-08` (`BH-R1-250`) — pl9_encode_bedrock_particle forwards raw Java particle ID verbatim and drops offset, speed, and count
- **Severity**: `P2` | **Status**: `root_cause_identified` | **Module**: `protocol.crossplay.chat_pl9`
- **Locations**: `src/protocol/crossplay/chat_pl9.goose:352`, `src/protocol/crossplay/chat_pl9.goose:361`, `src/protocol/crossplay/chat_pl9.goose:368`
- **Signatures**: `protocol:crossplay:particle:bedrock_raw_java_id_and_dropped_params` | `src/protocol/crossplay/chat_pl9.goose:pl9_encode_bedrock_particle:untranslated_java_particle_id`
- **Expected**: Java particle identifiers are translated to valid Bedrock 26.66 particle effect names (where a mapping exists) and multi-particle count/spread are approximated instead of silently ignored.
- **Observed**: Bedrock clients receive unknown Java particle names and render nothing for unmapped effects, while count/spread/speed parameters are silently dropped.
- **Root Cause**: `pl9_encode_bedrock_particle` (`chat_pl9.goose:352-370`) takes only `(world_dim, x, y, z, name)` and passes `name` verbatim to `bedrock_packets::encode_spawn_particle_effect` without a Java->Bedrock mapping table.
- **Reproduction**: Run `/particle minecraft:flame 0 64 0 2 1 2 0.2 20` with a Bedrock 26.66 client connected. -> Observe `pl9_encode_bedrock_particle` emits a single `SpawnParticleEffect` (0x76) packet containing the Java identifier `minecraft:flame` with no Bedrock mapping (Bedrock expects e.g. `minecraft:basic_flame_particle`). -> Observe `dx, dy, dz, speed, count` are never passed to `pl9_encode_bedrock_particle`.
- **Notes**: bucket=confirmed; category=crossplay.particles; proposed_fix=Add a Java-to-Bedrock particle name mapper and pass spread/count (bounded fan-out or Molang variables) when emitting SpawnParticleEffect.

### `BH-R1-CAND-SQ10-09` (`BH-R1-251`) — pl9_sync_titles ignores TitleEvent.target and broadcast_title clobbers prior /title times
- **Severity**: `P2` | **Status**: `root_cause_identified` | **Module**: `protocol.crossplay.chat_pl9`
- **Locations**: `src/protocol/crossplay/chat_pl9.goose:246`, `src/protocol/crossplay/chat_pl9.goose:251`, `src/protocol/crossplay/chat_pl9.goose:255`, `src/protocol/crossplay/chat_pl9.goose:258`, `src/protocol/crossplay/chat_ui.goose:166`, `src/protocol/crossplay/chat_ui.goose:180`, `src/protocol/crossplay/chat_ui.goose:193`, `src/command/state/player_meta_store.goose:29`
- **Signatures**: `protocol:crossplay:title:ignores_target_and_clobbers_times` | `src/protocol/crossplay/chat_pl9.goose:pl9_sync_titles:global_broadcast_and_timing_reset`
- **Expected**: `/title <target>` must deliver packets only to matching target player(s), and `/title <target> title|subtitle` must send only the title/subtitle text packet without overwriting previously configured `/title times`.
- **Observed**: All `/title` and `/actionbar` events (including `clear`/`reset`) are broadcast server-wide to every connected Java and Bedrock player, and `title`/`subtitle` events reset fade/stay timings via `broadcast_title`.
- **Root Cause**: `pl9_sync_titles` ignores `TitleEvent.target` (`player_meta_store.goose:29-30`) and delegates `title`/`subtitle` to `broadcast_title` (`chat_ui.goose:166-204`), which always prepends `SET_TITLES_ANIMATION` / `TITLE_SET_DURATIONS`.
- **Reproduction**: Connect two players (Alice and Bob) and run `/title Alice times 40 200 40` followed by `/title Alice title "Hello"`. -> Observe `pl9_sync_titles` (`chat_pl9.goose:246-277`) never inspects `ev.target`, broadcasting both commands to Bob as well as Alice. -> Observe the second call invokes `broadcast_title(..., ev.fade_in, ev.stay, ev.fade_out)` with default `(10, 70, 20)`, unconditionally emitting `SET_TITLES_ANIMATION` (Java) and `TITLE_SET_DURATIONS` (Bedrock) and overwriting Alice's `40/200/40` timing.
- **Notes**: bucket=confirmed; category=crossplay.hud; proposed_fix=Filter recipients using ev.target (defaulting to broadcast only for empty/@a) and emit animation/duration packets exclusively for ev.kind == "times".

### `BH-R1-CAND-SQ10-10` (`BH-R1-252`) — sync_pl9_domain_store_dim ignores SoundCmdEvent.target and min_volume and sends raw Java sound names to Bedrock
- **Severity**: `P2` | **Status**: `root_cause_identified` | **Module**: `protocol.crossplay.chat_pl9`
- **Locations**: `src/protocol/crossplay/chat_pl9.goose:281`, `src/protocol/crossplay/chat_pl9.goose:721`, `src/protocol/crossplay/chat_pl9.goose:723`, `src/protocol/crossplay/chat_pl9.goose:799`, `src/command/state/player_meta_store.goose:80`
- **Signatures**: `protocol:crossplay:sound:ignores_target_min_volume_and_bedrock_id` | `src/protocol/crossplay/chat_pl9.goose:sync_pl9_domain_store_dim:unfiltered_sound_broadcast`
- **Expected**: `/playsound` and `/stopsound` deliver only to players matched by `ev.target`, apply `ev.min_volume` distance fallback for out-of-range targeted listeners, and translate Java sound names to Bedrock sound event names.
- **Observed**: Every player in `ev.dim` (or globally on Java in `sync_pl9_domain_store`) hears/stops targeted sounds, `min_volume` is unused, and Bedrock receives untranslated Java sound identifiers.
- **Root Cause**: `SoundCmdEvent` (`player_meta_store.goose:80-92`) carries `target` and `min_volume`, but both PL9 sync functions broadcast unconditionally without reading either field or mapping sound names for Bedrock.
- **Reproduction**: Connect Alice and Bob in the same dimension and run `/playsound minecraft:entity.experience_orb.pickup master Alice 0 64 0 1 1 0.5` or `/stopsound Alice`. -> Observe `sync_pl9_domain_store_dim` (`chat_pl9.goose:721-728`) and `sync_pl9_domain_store` (`chat_pl9.goose:799-805`) ignore `ev.target` and `ev.min_volume`, broadcasting the sound packet to both Alice and Bob. -> Observe `pl9_encode_sound_packets` (`chat_pl9.goose:281-319`) passes raw Java `sound` identifier verbatim to `bedrock_packets::encode_play_sound` / `encode_stop_sound`.
- **Notes**: bucket=confirmed; category=crossplay.sound; proposed_fix=Filter sound packet recipients by ev.target, implement Vanilla min_volume fallback positioning, and translate Java sound IDs to Bedrock equivalents.

### `BH-R1-CAND-SQ10-11` (`BH-R1-253`) — encode_boat_event_to_java sends only a single passenger on EV_MOUNT, visually ejecting the first rider
- **Severity**: `P2` | **Status**: `root_cause_identified` | **Module**: `protocol.crossplay.sync`
- **Locations**: `src/protocol/crossplay/sync.goose:154`, `src/protocol/crossplay/sync.goose:161`, `src/protocol/crossplay/sync.goose:162`
- **Signatures**: `protocol:crossplay:boat:mount_overwrites_first_passenger_java` | `src/protocol/crossplay/sync.goose:encode_boat_event_to_java:single_passenger_ev_mount`
- **Expected**: Clientbound `SetPassengers` must include the complete active passenger array `[passenger_id, second_passenger_id]` because the Java client replaces the vehicle's entire passenger list on each packet.
- **Observed**: When the second rider mounts, the first rider is wiped from the boat's passenger list on all observing Java clients (even though `EV_DISMOUNT` at lines 163-175 explicitly looks up both `passenger_id` and `second_passenger_id`).
- **Root Cause**: `encode_boat_event_to_java` (`sync.goose:161-162`) calls single-passenger `encode_set_passengers(g_sync_jpkt, ev.entity_id, ev.passenger_id)` without querying `boat::g_boats[bidx]` for the co-passenger.
- **Reproduction**: Seat Player/Mob A in a 2-seat boat. -> Seat Player/Mob B into the second seat of the same boat while a Java 26.3 client observes. -> Observe `encode_boat_event_to_java` emits `SetPassengers(boat_eid, [ev.passenger_id])` with only B's entity ID.
- **Notes**: bucket=confirmed; category=crossplay.vehicles; proposed_fix=Add multi-passenger encode_set_passengers_pair (or slice helper) and emit both active boat seats on EV_MOUNT.

### `BH-R1-CAND-SQ10-12` (`BH-R1-254`) — Shared chest and furnace slot broadcasts drop durability, enchantments, and NBT for Bedrock viewers
- **Severity**: `P2` | **Status**: `root_cause_identified` | **Module**: `protocol.crossplay.sync_containers`
- **Locations**: `src/protocol/crossplay/sync_containers.goose:401`, `src/protocol/crossplay/sync_containers.goose:438`, `src/protocol/crossplay/sync_containers.goose:476`, `src/protocol/crossplay/sync_containers.goose:479`, `src/protocol/crossplay/sync_containers.goose:482`
- **Signatures**: `protocol:crossplay:containers:bedrock_slot_sync_drops_metadata` | `src/protocol/crossplay/sync_containers.goose:broadcast_shared_chest_slot_inner:id_count_only_inventory_slot`
- **Expected**: Live cross-edition container updates to Bedrock viewers preserve item damage/durability, enchantments, custom names, and NBT components.
- **Observed**: Bedrock viewers see pristine unenchanted default items with lost durability bars and glint whenever a shared chest or furnace slot updates live.
- **Root Cause**: `broadcast_shared_chest_slot_inner` (`sync_containers.goose:401`) and `broadcast_shared_furnace_state` (`sync_containers.goose:476,479,482`) pass only `item_id` and `count` to `bedrock_packets::encode_inventory_slot` instead of encoding full `ItemStack` metadata.
- **Reproduction**: Have a Java player and a Bedrock player open the same chest or furnace simultaneously. -> Move a damaged, enchanted, or renamed tool/item into a container slot. -> Observe Java viewers receive full `ItemStack` via `encode_set_container_slot_stack`, whereas Bedrock viewers receive `encode_inventory_slot(..., item_id, count)` only.
- **Notes**: bucket=confirmed; category=crossplay.containers; proposed_fix=Encode full ItemStack metadata (damage, enchantments, custom name/NBT) for Bedrock InventorySlot packets in shared chest and furnace broadcasts.

### `BH-R1-CAND-SQ10-13` (`BH-R1-255`) — discover_local_packs builds unnormalized paths that bypass excluded_path and is_explicit_pack_path checks
- **Severity**: `P2` | **Status**: `root_cause_identified` | **Module**: `protocol.resourcepack_auto`
- **Locations**: `src/protocol/resourcepack_auto.goose:153`, `src/protocol/resourcepack_auto.goose:173`, `src/protocol/resourcepack_auto.goose:174`
- **Signatures**: `protocol:resourcepack:auto_discover:trailing_slash_bypasses_exclude` | `src/protocol/resourcepack_auto.goose:discover_local_packs:unnormalized_path_join`
- **Expected**: Directory joining strips trailing `/` or `\` separators, and path comparison normalizes separators so excluded or explicitly configured packs are never loaded twice or re-enabled when disabled.
- **Observed**: Double-slash or mixed-slash paths bypass `path == excluded_path` and `is_explicit_pack_path(path, settings.entries)`, causing duplicate processing or loading a pack configured as disabled/excluded.
- **Root Cause**: `discover_local_packs` (`resourcepack_auto.goose:173`) concatenates `"/"` unconditionally and `is_explicit_pack_path` (`resourcepack_auto.goose:153-158`) compares raw byte slices without normalization.
- **Reproduction**: Configure `resource_packs.directory = "resourcepacks/"` (or `"resourcepacks\\"` on Windows) alongside an explicit entry `resourcepacks/foo.zip` or `excluded_path = "resourcepacks/foo.zip"`. -> Run `discover_local_packs`. -> Observe `format(path, settings.directory, "/", name)` produces `resourcepacks//foo.zip`, which fails exact equality checks against `excluded_path` and `entry.path`.
- **Notes**: bucket=confirmed; category=resourcepack.discovery; proposed_fix=Trim trailing '/' and '\\' from settings.directory before joining and compare normalized paths in is_explicit_pack_path and excluded_path check.

### `BH-R1-CAND-SQ10-14` (`BH-R1-256`) — register_hosted_java_zip does not trim trailing slash from base_url, yielding 404 //resourcepacks URLs
- **Severity**: `P2` | **Status**: `root_cause_identified` | **Module**: `protocol.resourcepack_auto`
- **Locations**: `src/protocol/resourcepack_auto.goose:75`, `src/protocol/resourcepack/loader.goose:215`, `src/protocol/resourcepack_http.goose:100`
- **Signatures**: `protocol:resourcepack:java_http_url:trailing_slash_causes_404` | `src/protocol/resourcepack_auto.goose:register_hosted_java_zip:untrimmed_base_url`
- **Expected**: `register_hosted_java_zip` trims trailing `/` characters from `base_url` (matching `build_bedrock_http_url` at `src/protocol/resourcepack/loader.goose:215-221`) before appending `/resourcepacks/<uuid>.zip`.
- **Observed**: Bedrock URLs work with trailing slashes via `build_bedrock_http_url`, while Java clients fail to download hosted packs due to the double slash `//resourcepacks/`.
- **Root Cause**: `register_hosted_java_zip` (`resourcepack_auto.goose:75`) directly calls `format(url, base_url, "/resourcepacks/", uuid, ".zip")` without stripping trailing slashes.
- **Reproduction**: Configure the resource pack HTTP `base_url` with a trailing slash (e.g. `http://example.com:8080/`). -> Host a local Java pack via `register_hosted_java_zip`. -> Observe the advertised URL is `http://example.com:8080//resourcepacks/<uuid>.zip`, whose request path `//resourcepacks/<uuid>.zip` fails `is_valid_http_pack_path` (`resourcepack_http.goose:100`) with HTTP 404.
- **Notes**: bucket=confirmed; category=resourcepack.http; proposed_fix=Strip trailing '/' characters from base_url (or share a common build_http_pack_url helper with build_bedrock_http_url).

### `BH-R1-CAND-SQ10-15` (`BH-R1-257`) — load_bedrock_pack_zip reads entire archive into memory before enforcing MAX_PACK_ARCHIVE_BYTES
- **Severity**: `P2` | **Status**: `root_cause_identified` | **Module**: `protocol.resourcepack.loader`
- **Locations**: `src/protocol/resourcepack/loader.goose:131`, `src/protocol/resourcepack/loader.goose:134`, `src/protocol/resourcepack/loader.goose:135`
- **Signatures**: `protocol:resourcepack:loader:unbounded_read_before_size_check` | `src/protocol/resourcepack/loader.goose:load_bedrock_pack_zip:read_file_before_limit_check`
- **Expected**: File size is checked (or read via a bounded reader up to `MAX_PACK_ARCHIVE_BYTES + 1`) before allocating memory for the entire archive.
- **Observed**: The full file is allocated and read into `zip_bytes` prior to rejection, risking memory exhaustion on oversized archives.
- **Root Cause**: `load_bedrock_pack_zip` (`loader.goose:134-135`) uses unbounded `read_file` instead of a pre-stat or bounded file read like `read_pack_archive_bounded`.
- **Reproduction**: Point `load_bedrock_pack` / `load_bedrock_pack_zip` at a very large `.zip` or `.mcpack` file exceeding `MAX_PACK_ARCHIVE_BYTES`. -> Observe line 134 calls unbounded `read_file(file_path, zip_bytes)` before line 135 checks `zip_bytes.len > MAX_PACK_ARCHIVE_BYTES`.
- **Notes**: bucket=confirmed; category=resourcepack.memory_safety; proposed_fix=Reuse bounded file reading (stat/limit MAX_PACK_ARCHIVE_BYTES) prior to loading archive bytes into memory.

### `BH-R1-CAND-SQ10-16` (`BH-R1-258`) — convert_dir emits static hardcoded UUIDs for converted Bedrock packs, causing collisions across 2+ packs
- **Severity**: `P2` | **Status**: `root_cause_identified` | **Module**: `protocol.resourcepack.convert`
- **Locations**: `src/protocol/resourcepack/convert.goose:329`, `src/protocol/resourcepack/convert.goose:341`, `src/protocol/resourcepack/convert.goose:344`, `src/protocol/resourcepack/convert.goose:345`
- **Signatures**: `protocol:resourcepack:convert:static_bedrock_uuid_collision` | `src/protocol/resourcepack/convert.goose:convert_dir:hardcoded_converted_pack_uuids`
- **Expected**: Each distinct converted pack directory receives deterministic content-derived header and module UUIDs (e.g. via `content_pack_uuid`).
- **Observed**: Every Java->Bedrock pack produced by `convert_dir` shares the exact same hardcoded header and module UUIDs, colliding in both the LivingWorld registry and Bedrock client cache.
- **Root Cause**: `convert_dir` (`convert.goose:341-346`) passes constants `CONVERTED_PACK_HEADER_UUID` and `CONVERTED_PACK_MODULE_UUID` instead of hashing pack contents or path.
- **Reproduction**: Convert two distinct Java resource pack directories to Bedrock format via `convert_dir` (e.g. `packconvert`). -> Inspect both generated `manifest.json` files: both contain identical `CONVERTED_PACK_HEADER_UUID` and `CONVERTED_PACK_MODULE_UUID`. -> Load both packs on the server: `find_by_uuid` deduplicates the second pack and silently drops it.
- **Notes**: bucket=confirmed; category=resourcepack.conversion; proposed_fix=Derive deterministic header and module UUIDs from converted archive/file contents using content_pack_uuid with distinct domain tags.

### `BH-R1-CAND-SQ10-17` (`BH-R1-259`) — ext_host_unload_owner leaks scheduler tasks, registry entries, and rt.enabled_count on disable/unload
- **Severity**: `P2` | **Status**: `root_cause_identified` | **Module**: `server.extension_host`
- **Locations**: `src/server/extension_host.goose:716`, `src/server/extension_host.goose:718`, `src/server/extension_host.goose:725`
- **Signatures**: `server:extension_host:lifecycle:unload_leaks_tasks_registry_count` | `src/server/extension_host.goose:ext_host_unload_owner:missing_cleanup_calls`
- **Expected**: Unloading an owner cancels its scheduled tasks (`plugin::cancel_by_owner`), removes its registry entries (`plugin::unregister_by_owner`), and decrements `rt.enabled_count` if it was previously `EXT_STATE_ENABLED` (per `src/plugin/AGENTS.md` §4).
- **Observed**: Repeated load/unload cycles leak fixed-capacity scheduler and registry slots and leave `rt.enabled_count` inflated.
- **Root Cause**: `ext_host_unload_owner` (`extension_host.goose:716-729`) omits calls to `cancel_by_owner`, `unregister_by_owner`, and decrementing `rt.enabled_count`.
- **Reproduction**: Enable an extension that schedules tasks in `rt.scheduler` and registers custom items/entries in `rt.registry`. -> Call `ext_host_unload_owner(rt, owner_idx)`. -> Observe `rt.coexistence` subs/routes are removed and sidecars stopped, but scheduled tasks remain active in `rt.scheduler`, registry entries remain in `rt.registry`, and `rt.enabled_count` is unchanged.
- **Notes**: bucket=confirmed; category=plugin.lifecycle; proposed_fix=Call plugin::cancel_by_owner(rt.scheduler, owner_idx), plugin::unregister_by_owner(rt.registry, owner_idx), and decrement rt.enabled_count when transitioning out of EXT_STATE_ENABLED.

### `BH-R1-CAND-SQ10-18` (`BH-R1-260`) — ext_runtime_tick drops already-polled one-shot tasks on budget break, dispatches no callbacks, and polls sidecars outside budget
- **Severity**: `P2` | **Status**: `root_cause_identified` | **Module**: `server.extension_host`
- **Locations**: `src/server/extension_host.goose:858`, `src/server/extension_host.goose:868`, `src/server/extension_host.goose:879`, `src/server/extension_host.goose:885`, `src/server/extension_host.goose:901`, `src/plugin/scheduler.goose:131`, `src/plugin/scheduler.goose:169`
- **Signatures**: `server:extension_host:scheduler:drops_polled_oneshot_tasks_on_budget` | `src/server/extension_host.goose:ext_runtime_tick:destructive_poll_before_budget_check`
- **Expected**: Tasks that cannot execute within the current tick budget remain scheduled for the next tick; serviced tasks invoke registered callback/IPC dispatch; sidecar polling is accounted inside the 2 ms tick budget.
- **Observed**: Deferred one-shot tasks are silently dropped after `poll_due_tasks`; the servicing loop (`lines 899-904`) only increments counters without dispatching work; `ext_host_poll_sidecars` (`line 868`) executes before `start_ns = clock_ns()` (`line 872`).
- **Root Cause**: Destructive batch-polling (`scheduler.goose:169`) combined with early `break` (`extension_host.goose:885-894`), missing task dispatch call, and `start_ns` placed after `ext_host_poll_sidecars`.
- **Reproduction**: Queue multiple due one-shot tasks (`period_ticks == 0`) exceeding `rt.tick_budget_ns` or the per-tick action budget. -> Invoke `ext_runtime_tick(rt, current_tick)`. -> Observe `poll_due_tasks` marks every returned one-shot task `active = false` (`scheduler.goose:169`), and when `ext_runtime_tick` hits `break` at line 888 or 893, unserviced tasks in `rt.due_tags` are permanently lost.
- **Notes**: bucket=confirmed; category=plugin.scheduler; proposed_fix=Start clock_ns() before sidecar polling, pop one task per iteration inside the budget loop (or requeue unserviced tasks), and wire task callback/IPC dispatch.

### `BH-R1-CAND-SQ10-19` (`BH-R1-261`) — ext_runtime_shutdown and ext_host_kv_flush discard all extension KV data without writing to disk
- **Severity**: `P2` | **Status**: `root_cause_identified` | **Module**: `server.extension_host`
- **Locations**: `src/server/extension_host.goose:825`, `src/server/extension_host.goose:842`, `src/server/extension_host.goose:843`, `src/server/extension_host.goose:945`, `src/plugin/persistence.goose:203`
- **Signatures**: `server:extension_host:persistence:kv_wiped_without_disk_flush` | `src/server/extension_host.goose:ext_runtime_shutdown:mark_flushed_without_write`
- **Expected**: `ext_host_kv_flush` and `ext_runtime_shutdown` serialize dirty KV state via `kv_encode_binary` and write atomically to durable storage before calling `kv_mark_flushed`.
- **Observed**: All extension KV state is silently lost on shutdown while reporting flushed counts.
- **Root Cause**: `ext_runtime_shutdown` (`extension_host.goose:842-843`) and `ext_host_kv_flush` (`extension_host.goose:945-948`) call `kv_mark_flushed` without encoding or writing to disk.
- **Reproduction**: Write key/value entries via `ext_host_kv_put`. -> Call `ext_host_kv_flush(rt)` or `ext_runtime_shutdown(rt)`. -> Observe `plugin::kv_mark_flushed(rt.kv)` only clears in-memory dirty flags (`persistence.goose:203-216`), and line 843 immediately resets `rt.kv` via `kv_store_init` with zero serialization or file write.
- **Notes**: bucket=confirmed; category=plugin.persistence; proposed_fix=Encode rt.kv with kv_encode_binary, atomically write to the extension persistence path (and reload on init), and call kv_mark_flushed only after write succeeds.

### `BH-R1-CAND-SQ10-20` (`BH-R1-262`) — ext_host_kv_* passes manifest.id (allowing dots and len 63) to kv_valid_ns (rejecting dots and len > 32)
- **Severity**: `P2` | **Status**: `root_cause_identified` | **Module**: `server.extension_host`
- **Locations**: `src/server/extension_host.goose:920`, `src/server/extension_host.goose:925`, `src/server/extension_host.goose:933`, `src/server/extension_host.goose:941`, `src/plugin/persistence.goose:50`
- **Signatures**: `server:extension_host:persistence:kv_ns_rejects_valid_ext_ids` | `src/plugin/persistence.goose:kv_valid_ns:dot_and_length_mismatch_with_ext_id`
- **Expected**: Every valid extension ID accepted by the lifecycle validator can read and write its own KV namespace.
- **Observed**: All KV operations silently fail with `false` for any dotted or 33–63-character extension ID.
- **Root Cause**: Schema mismatch between `is_valid_ext_id` (allows `.`, max 63 bytes) and `kv_valid_ns` (`persistence.goose:50-58`, `[a-z0-9_-]`, max 32 bytes) when `ext_host_kv_*` passes `manifest.id` directly as `ns`.
- **Reproduction**: Load a valid extension whose normalized `manifest.id` contains a dot (e.g. `com.example.shop`, valid under `is_valid_ext_id` and `bukkit_compat`/`pmmp_compat`/`bedrock_hosts_compat`) or has length 33..63. -> Call `ext_host_kv_put`, `ext_host_kv_get`, or `ext_host_kv_delete`. -> Observe `kv_valid_ns` (`persistence.goose:50-58`) rejects `.` and length > `MAX_PERSIST_NS_LEN` (32), returning `false` on every call.
- **Notes**: bucket=confirmed; category=plugin.persistence; proposed_fix=Align MAX_PERSIST_NS_LEN with MAX_EXT_ID_LEN and allow non-consecutive dots (rejecting '..') in kv_valid_ns, or map manifest.id consistently.

### `BH-R1-CAND-SQ10-21` (`BH-R1-263`) — ext_host_try_recover_breakers restores ENABLED state without re-registering deleted listeners or command routes
- **Severity**: `P2` | **Status**: `root_cause_identified` | **Module**: `server.extension_host`
- **Locations**: `src/server/extension_host.goose:647`, `src/server/extension_host.goose:648`, `src/server/extension_host.goose:655`, `src/server/extension_host.goose:672`, `src/server/extension_host.goose:673`
- **Signatures**: `server:extension_host:breaker:recovery_leaves_zombie_extension` | `src/server/extension_host.goose:ext_host_try_recover_breakers:missing_resubscribe_after_trip`
- **Expected**: Circuit-breaker suspension should mute/skip the owner during cooldown (or invoke a re-registration/re-enable hook upon recovery) so recovered extensions actually resume handling events and commands.
- **Observed**: Recovered extensions report `EXT_STATE_ENABLED` and recovered telemetry while silently acting as zombies with zero listeners or commands.
- **Root Cause**: `ext_host_record_fault` (`extension_host.goose:647-648`) destructively removes coexistence registrations instead of relying on `ext_is_breaker_tripped` gating (already checked in `ext_host_plan_event`), and `ext_host_try_recover_breakers` (`lines 672-673`) has no re-subscribe path.
- **Reproduction**: Register event subscriptions and command routes for an enabled extension. -> Trip its circuit breaker via `ext_host_record_fault`: lines 647-648 permanently call `unsubscribe_owner` and `unregister_cmd_routes_for_owner`. -> Advance ticks past `EXT_BREAKER_COOLDOWN_TICKS` so `ext_host_try_recover_breakers` runs. -> Observe `state` is restored to `EXT_STATE_ENABLED` and `granted_caps` restored, yet all subscriptions and command routes remain permanently gone.
- **Notes**: bucket=confirmed; category=plugin.resilience; proposed_fix=Suspend tripped owners via active/muted flags (or breaker check) instead of deleting coexistence registrations, or invoke an extension re-registration hook on recovery.

### `BH-R1-CAND-SQ10-22` (`BH-R1-264`) — ext_host_discover_and_load enables in discovery order instead of topological order and wipes sidecars on re-discovery
- **Severity**: `P2` | **Status**: `root_cause_identified` | **Module**: `server.extension_host`
- **Locations**: `src/server/extension_host.goose:484`, `src/server/extension_host.goose:488`, `src/server/extension_host.goose:569`, `src/server/extension_host.goose:589`
- **Signatures**: `server:extension_host:discovery:wrong_enable_order_and_rediscovery_wipe` | `src/server/extension_host.goose:ext_host_discover_and_load:discovery_order_loop`
- **Expected**: Extensions load and enable in resolved topological `rt.manager.load_order.order`, and re-discovery preserves or cleanly reloads existing sidecar registrations.
- **Observed**: Dependents are enabled before their dependencies whenever directory order disagrees, and calling `ext_host_discover_and_load` twice destroys all sidecar handles while leaving manager records untouched.
- **Root Cause**: `ext_host_discover_and_load` iterates `reg_rec_idxs` (discovery order) at line 569 rather than `rt.manager.load_order.order`, and clears `rt.sidecars` at line 488 without resetting or reconciling `rt.manager`.
- **Reproduction**: Case A: Place extension `app` (depending on `core`) earlier in directory scan order than `core`; observe line 569 loops `for k in reg_rec_idxs.len` instead of `rt.manager.load_order.order`, enabling `app` before `core`. -> Case B: Call `ext_host_discover_and_load` a second time (reload/re-discovery); line 488 stops and clears `rt.sidecars` without resetting `rt.manager`, so `register_discovered` rejects all existing IDs as duplicates and wipes every sidecar entry.
- **Notes**: bucket=confirmed; category=plugin.lifecycle; proposed_fix=Iterate rt.manager.load_order.order when resolved_ok is true, and either reset rt.manager on re-discovery or reconcile sidecars only for newly registered/unloaded records.

### `BH-R1-CAND-SQ10-23` (`BH-R1-265`) — register_cmd_route keys uniqueness on provider:cmd instead of ext_id:cmd, breaking same-provider command fallback
- **Severity**: `P2` | **Status**: `root_cause_identified` | **Module**: `plugin.coexistence`
- **Locations**: `src/plugin/coexistence.goose:260`, `src/plugin/coexistence.goose:275`, `src/plugin/coexistence.goose:284`
- **Signatures**: `plugin:coexistence:commands:same_provider_collision_rejected` | `src/plugin/coexistence.goose:register_cmd_route:provider_only_namespace_key`
- **Expected**: Two distinct plugins from the same provider registering the same command should both succeed, with the second assigned a unique `<ext_id>:<cmd>` fallback alias (returning `CMD_ROUTE_OK_FALLBACK`).
- **Observed**: Any two plugins sharing a provider cannot register overlapping command names; the second registration fails completely with `CMD_ROUTE_ERR_DUPLICATE`.
- **Root Cause**: `register_cmd_route` (`coexistence.goose:275,284`) namespaces solely by `provider` rather than extension ID or `(owner_idx, provider)`.
- **Reproduction**: Load two separate Bukkit plugins (e.g. `essentials` and `cmi`, both `PROVIDER_BUKKIT`) that each register `/home`. -> Call `register_cmd_route` for the first plugin (gets primary `/home` and `bukkit:home`). -> Call `register_cmd_route` for the second plugin: `coex_build_namespaced` builds `bukkit:home` again, hitting line 284 and returning `CMD_ROUTE_ERR_DUPLICATE (-3)`.
- **Notes**: bucket=confirmed; category=plugin.coexistence; proposed_fix=Key fallback command routes by <ext_id>:<cmd> (or owner-disambiguated namespace when ext_id is unavailable) while keeping provider:<cmd> only for unique routes.

### `BH-R1-CAND-SQ10-24` (`BH-R1-266`) — resolve_load_order inspects FAILED/UNLOADED records, aborting resolve_all for healthy dependent extensions
- **Severity**: `P2` | **Status**: `root_cause_identified` | **Module**: `plugin.resolver`
- **Locations**: `src/plugin/resolver.goose:63`, `src/plugin/resolver.goose:91`, `src/plugin/resolver.goose:101`, `src/plugin/lifecycle.goose:120`, `src/plugin/lifecycle.goose:142`, `src/server/extension_host.goose:579`
- **Signatures**: `plugin:resolver:failed_record_blocks_healthy_dependents` | `src/plugin/resolver.goose:resolve_load_order:no_skip_failed_or_unloaded`
- **Expected**: `resolve_load_order` ignores `EXT_STATE_FAILED` and `EXT_STATE_UNLOADED` records (matching the conflict loop in `lifecycle.goose:123`) so one broken/unloaded extension does not block all healthy extensions with satisfied dependencies.
- **Observed**: A single failed or unloaded extension with an unsatisfied dependency or cycle aborts global dependency resolution, preventing all healthy dependent extensions from enabling.
- **Root Cause**: `resolve_load_order` (`resolver.goose:91-110`) iterates all `0..n` records without skipping `EXT_STATE_FAILED` or `EXT_STATE_UNLOADED`.
- **Reproduction**: Register healthy extensions `core` and `app` (where `app` depends on `core`), plus an already-`EXT_STATE_FAILED` or `EXT_STATE_UNLOADED` extension `broken` with a missing hard dependency. -> Call `plugin::resolve_all(rt.manager)`. -> Observe `resolve_load_order` fails immediately on `broken`, returning `false` without producing a load order for `core` and `app`. `extension_host.goose:579` only recovers zero-dep extensions (`core`), leaving healthy `app` permanently stuck un-enabled.
- **Notes**: bucket=confirmed; category=plugin.resolver; proposed_fix=Skip EXT_STATE_FAILED and EXT_STATE_UNLOADED records during graph construction and isolate individual missing-dep failures rather than aborting the entire graph.

### `BH-R1-CAND-SQ10-25` (`BH-R1-267`) — RemoveEntities leaves despawned IDs in Java263Bot.entities, masking despawn diffs and mis-targeting attack
- **Severity**: `P2` | **Status**: `root_cause_identified` | **Module**: `tools.difftest`
- **Locations**: `tools/difftest/difftest.py:602`, `tools/difftest/difftest.py:612`, `tools/difftest/difftest.py:932`
- **Signatures**: `tools:difftest:java_bot:remove_entities_stale_dict_and_attack` | `tools/difftest/difftest.py:Java263Bot._handle_play_packet:remove_entities_keeps_entities_entry`
- **Expected**: `RemoveEntities` removes `str(eid)` from `self.entities` (or tracks removed entities explicitly in snapshots), and auto-target `attack` chooses from `bot.live_entity_ids`.
- **Observed**: Despawned entities remain in `self.entities` forever, masking entity-removal parity bugs and breaking `attack` auto-targeting after any entity dies.
- **Root Cause**: `Java263Bot._handle_play_packet` (`difftest.py:611-612`) only updates `live_entity_ids`, while `snapshot()` and `attack` (`difftest.py:932`) read `self.entities`.
- **Reproduction**: Run a Java difftest scenario that kills, despawns, or picks up an entity, emitting `RemoveEntities` (CB 0x4E / 78). -> Observe line 612 calls `self.live_entity_ids.discard(eid)` without `self.entities.pop(str(eid), None)`. -> Observe (a) `diff_snapshots` diffs `self.entities`, so missing despawns on LivingWorld never fail; (b) a subsequent `attack` step with `entity_id: 0` (line 932) selects `next(iter(bot.entities.keys()))`, attacking an already-removed entity.
- **Notes**: bucket=confirmed; category=difftest.comparator; proposed_fix=Pop str(eid) from self.entities on RemoveEntities (optionally recording removed_entities separately) and select auto-attack target from sorted(bot.live_entity_ids).

### `BH-R1-CAND-SQ10-26` (`BH-R1-268`) — _build_prev_scenario_block_cleanup_commands ignores place/dig/interact steps and clears falling columns to y=-60
- **Severity**: `P2` | **Status**: `root_cause_identified` | **Module**: `tools.difftest`
- **Locations**: `tools/difftest/difftest.py:1304`, `tools/difftest/difftest.py:1335`, `tools/difftest/difftest.py:1405`
- **Signatures**: `tools:difftest:cleanup:ignores_bot_steps_and_floor_y_minus_60` | `tools/difftest/difftest.py:_build_prev_scenario_block_cleanup_commands:missing_step_xyz_and_y60`
- **Expected**: Inter-scenario cleanup includes coordinates from `place`/`dig`/`interact` bot steps (or adjacent placed block face), and preserves the superflat floor when clearing landing columns.
- **Observed**: Blocks placed by bot actions leak into subsequent scenarios, and falling-block column cleanup mismatches `main_box` (`-60` vs `-59`) by wiping `y=-60`.
- **Root Cause**: `_build_prev_scenario_block_cleanup_commands` (`difftest.py:1335-1367`) only inspects `step.get("cmd")` and line `1405` uses `-60` whereas line `1379` uses `-59` (the first air layer above the superflat surface).
- **Reproduction**: Run a scenario containing `place`, `dig`, or `interact` step dicts (`{"action": "place", "x": 5, "y": -60, "z": 5}`) with no `setblock`/`fill`/`clone` commands, followed by another scenario at the same coordinates. -> Observe `_build_prev_scenario_block_cleanup_commands` only parses `step["cmd"]` text, returning `[]` and leaving placed blocks behind. -> Also run a falling-block scenario on a superflat world: line 1405 clamps `y_lo = max(-60, ...)` instead of `-59` (compare `min_y = max(-59, ...)` at line 1379), allowing `/fill ... minecraft:air` to replace the `y=-60` surface block with air.
- **Notes**: bucket=confirmed; category=difftest.isolation; proposed_fix=Include place/dig/interact step coordinates in xs/ys/zs cleanup bounds and align falling-column floor clamp or restore grass_block at y=-60 when cleared.

### `BH-R1-CAND-SQ10-27` (`BH-R1-269`) — Java263Bot PlayerPosition (0x49) ignores relative-flag bitmask, storing and echoing relative offsets as absolute
- **Severity**: `P2` | **Status**: `root_cause_identified` | **Module**: `tools.difftest`
- **Locations**: `tools/difftest/difftest.py:527`, `tools/difftest/difftest.py:535`, `tools/difftest/difftest.py:539`, `tools/difftest/difftest.py:541`
- **Signatures**: `tools:difftest:java_bot:player_position_ignores_relative_flags` | `tools/difftest/difftest.py:Java263Bot._handle_play_packet:ignored_rel_bitmask`
- **Expected**: Apply `PositionMoveRotation` relative flag bits (`0x01`=X, `0x02`=Y, `0x04`=Z, `0x08`=yRot, `0x10`=xRot) against current bot position/rotation before updating `self.pos` and sending `AcceptTeleportation`.
- **Observed**: Relative teleports corrupt `self.pos` to the delta value and cause `AcceptTeleportation` to fail server-side proximity validation on Protocol 777 (`play_world.goose:125`).
- **Root Cause**: `Java263Bot._handle_play_packet` (`difftest.py:535-541`) unpacks `_rel` and never checks its bits.
- **Reproduction**: Trigger a relative `ClientboundPlayerPositionPacket` (CB 0x49) where `_rel` has X/Y/Z/yaw/pitch relative bits set (e.g. `/tp @s ~5 ~ ~`). -> Observe line 535 discards `_rel`, sets `self.pos = [x, y, z]` verbatim, and echoes raw `(x, y, z, yrot, xrot)` in `AcceptTeleportation` (SB 0x00, line 541).
- **Notes**: bucket=confirmed; category=difftest.protocol; proposed_fix=Track bot yaw/pitch and add incoming x/y/z/yrot/xrot to current values when the corresponding _rel bit is set before echoing AcceptTeleportation.

### `BH-R1-CAND-SQ10-28` (`BH-R1-270`) — broadcast_sound and broadcast_sound_dim hardcode BEDROCK_LEVEL_SOUND_CLICK on Bedrock (latent public helper)
- **Severity**: `P3` | **Status**: `root_cause_identified` | **Module**: `protocol.crossplay.sync_world`
- **Locations**: `src/protocol/crossplay/sync_world.goose:250`, `src/protocol/crossplay/sync_world.goose:274`, `src/protocol/crossplay/sync_world.goose:280`, `src/protocol/crossplay/sync_world.goose:306`
- **Signatures**: `protocol:crossplay:sound:broadcast_sound_hardcodes_bedrock_click` | `src/protocol/crossplay/sync_world.goose:broadcast_sound:hardcoded_level_sound_click`
- **Expected**: Bedrock branch should emit `PlaySound` using a mapped sound identifier with `safe_vol` and `safe_pitch` (or delegate to `broadcast_named_sound`).
- **Observed**: Every sound sent through `broadcast_sound` / `broadcast_sound_dim` plays as a generic UI click on Bedrock.
- **Root Cause**: Stub `encode_level_event(..., BEDROCK_LEVEL_SOUND_CLICK, ...)` calls at `sync_world.goose:274` and `306`.
- **Reproduction**: Call `crossplay::broadcast_sound` or `crossplay::broadcast_sound_dim` with any sound name, volume, and pitch. -> Observe Bedrock clients always receive `LevelEvent(BEDROCK_LEVEL_SOUND_CLICK)` at volume/pitch defaults, ignoring `sound_name`, `safe_vol`, and `safe_pitch` (currently 0 active non-test callers in `src/`).
- **Notes**: bucket=confirmed; category=crossplay.sound; proposed_fix=Replace BEDROCK_LEVEL_SOUND_CLICK stub with mapped encode_play_sound using safe_vol and safe_pitch, or deprecate in favor of broadcast_named_sound.

### `BH-R1-CAND-SQ10-29` (`BH-R1-271`) — Filtered Bedrock particle helpers deliver targeted particles to unassigned peers (pidx < 0)
- **Severity**: `P3` | **Status**: `root_cause_identified` | **Module**: `protocol.crossplay.chat_pl9`
- **Locations**: `src/protocol/crossplay/chat_pl9.goose:655`, `src/protocol/crossplay/chat_pl9.goose:694`
- **Signatures**: `protocol:crossplay:particle:unassigned_bedrock_peer_receives_filtered` | `src/protocol/crossplay/chat_pl9.goose:pl9_send_bedrock_particle_filtered_dim:fail_open_neg_pidx`
- **Expected**: Peers without a valid `player_idx` fail closed (`allow = false`) for targeted/range-filtered particle broadcasts, matching the Java loop (`c.player_idx >= 0`).
- **Observed**: Unassigned Bedrock peers receive particles restricted to other viewers regardless of target mask or range.
- **Root Cause**: Fallback branches at `chat_pl9.goose:655` (`else if pidx < 0 && viewer_mask != 0`) and `694` (`viewer_mask != 0`) default open instead of failing closed.
- **Reproduction**: Have a spawned Bedrock peer slot with `player_idx < 0` in the same dimension as a filtered `/particle` command targeted only at a specific player (`viewer_mask != 0`). -> Call `pl9_send_bedrock_particle_filtered_dim` or `pl9_send_bedrock_particle_filtered`. -> Observe lines 655 and 694 set `allow = true` simply because `viewer_mask != 0`.
- **Notes**: bucket=confirmed; category=crossplay.particles; proposed_fix=Return allow = false when pidx < 0 in both filtered Bedrock particle helpers (unless explicitly matching a test-only broadcast).

### `BH-R1-CAND-SQ10-30` (`BH-R1-272`) — crossplay::sync_player_xp has an empty Bedrock arm (currently worked around inline in tick_players.goose)
- **Severity**: `P3` | **Status**: `root_cause_identified` | **Module**: `protocol.crossplay.chat_commands`
- **Locations**: `src/protocol/crossplay/chat_commands.goose:307`, `src/protocol/crossplay/chat_commands.goose:327`, `src/server/tick_players.goose:88`
- **Signatures**: `protocol:crossplay:xp:sync_player_xp_noop_bedrock` | `src/protocol/crossplay/chat_commands.goose:sync_player_xp:empty_bedrock_match_arm`
- **Expected**: `sync_player_xp` accepts `bsrv: bedrock_proto::Server&` and `world_tick: u64` and dispatches `encode_update_xp_attributes` for Bedrock alongside Java `encode_set_experience`.
- **Observed**: Public crossplay helper silently no-ops for Bedrock players, creating a trap for any future caller outside `tick_players.goose`.
- **Root Cause**: `sync_player_xp` (`chat_commands.goose:307-328`) omits the Bedrock server parameter and leaves `Bedrock => {}` empty.
- **Reproduction**: Call `crossplay::sync_player_xp(jsrv, pmgr, username)` for an online Bedrock player. -> Observe line 327 matches `Bedrock => {},` and sends nothing; `src/server/tick_players.goose:89-102` duplicates Bedrock XP syncing inline as a workaround.
- **Notes**: bucket=confirmed; category=crossplay.api_consistency; proposed_fix=Consolidate the inline Bedrock XP sync from tick_players.goose:89-102 into crossplay::sync_player_xp.

### `BH-R1-CAND-SQ10-31` (`BH-R1-273`) — index_pack_zip early error returns omit members.clear(), leaving partial stale entries
- **Severity**: `P3` | **Status**: `root_cause_identified` | **Module**: `protocol.resourcepack_archive`
- **Locations**: `src/protocol/resourcepack_archive.goose:50`, `src/protocol/resourcepack_archive.goose:52`, `src/protocol/resourcepack_archive.goose:66`, `src/protocol/resourcepack_archive.goose:69`
- **Signatures**: `protocol:resourcepack:archive:partial_members_on_error` | `src/protocol/resourcepack_archive.goose:index_pack_zip:missing_members_clear`
- **Expected**: All failure paths inside `index_pack_zip` clear `members` before returning `false` so callers never observe partial output.
- **Observed**: Four early error returns inside the central-directory loop skip `members.clear()`.
- **Root Cause**: Inconsistent cleanup across early-return guards at `resourcepack_archive.goose:50,52,66,69`.
- **Reproduction**: Pass a malformed ZIP archive whose first central-directory entry succeeds and whose second entry triggers an error at lines 50, 52, 66, or 69. -> Observe `index_pack_zip` returns `false` while leaving the first entry populated in `members` (unlike lines 76, 81, 87, 99 which call `members.clear()`).
- **Notes**: bucket=confirmed; category=resourcepack.parser; proposed_fix=Call members.clear() before returning false at lines 50, 52, 66, and 69.

### `BH-R1-CAND-SQ10-32` (`BH-R1-274`) — discovery_detect_provider matches endstone/levilamina substrings before exact and extension checks
- **Severity**: `P3` | **Status**: `root_cause_identified` | **Module**: `plugin.discovery`
- **Locations**: `src/plugin/discovery.goose:177`, `src/plugin/discovery.goose:198`, `src/plugin/discovery.goose:199`
- **Signatures**: `plugin:discovery:provider_substring_shadows_extensions` | `src/plugin/discovery.goose:discovery_detect_provider:early_substring_match`
- **Expected**: Exact manifest filenames and known archive extensions take precedence, and Endstone/LeviLamina detection restricts to valid manifest/package filenames rather than arbitrary substring matches.
- **Observed**: Substrings `endstone` and `levilamina` shadow `.phar`, `dragonfly.toml`, and `extension.yml`, and misclassify non-extension files.
- **Root Cause**: `disc_contains_ci` checks at `discovery.goose:198-199` execute above exact filename/extension checks at lines 200-209.
- **Reproduction**: Call `discovery_detect_provider("endstone-bridge.phar")` or `discovery_detect_provider("endstone_readme.txt")`. -> Observe line 198 returns `PROVIDER_ENDSTONE` before `.phar` (`PROVIDER_POCKETMINE`) is checked at line 200, and classifies unrelated text files containing `endstone` or `levilamina` as extensions.
- **Notes**: bucket=confirmed; category=plugin.discovery; proposed_fix=Move exact filename and archive extension checks before Endstone/LeviLamina matching and tighten Endstone/LeviLamina to expected manifest/wheel extensions.

### `BH-R1-CAND-SQ10-33` (`BH-R1-275`) — rp_catalog_register lacks aggregate total_bytes cap/overflow check and rp_catalog_set_active never subtracts deactivated bytes
- **Severity**: `P3` | **Status**: `root_cause_identified` | **Module**: `plugin.resource_pack_host`
- **Locations**: `src/plugin/resource_pack_host.goose:150`, `src/plugin/resource_pack_host.goose:182`, `src/plugin/resource_pack_host.goose:186`, `src/plugin/resource_pack_host.goose:189`
- **Signatures**: `plugin:resource_pack_host:total_bytes_drift_and_overflow` | `src/plugin/resource_pack_host.goose:rp_catalog_set_active:stale_total_bytes`
- **Expected**: `total_bytes` checks against overflow (and any aggregate quota) on registration and adjusts accurately when packs transition between active and inactive.
- **Observed**: `total_bytes` monotonically grows even when packs are deactivated and performs unchecked `u64` addition.
- **Root Cause**: `rp_catalog_register` (`resource_pack_host.goose:182`) performs unchecked addition and `rp_catalog_set_active` (`lines 186-190`) toggles `active` without adjusting `total_bytes`.
- **Reproduction**: Register a pack via `rp_catalog_register` (adds `size_bytes` to `cat.total_bytes` at line 182 with no saturating/overflow guard). -> Deactivate the pack via `rp_catalog_set_active(cat, pack_id, false)`. -> Observe `cat.total_bytes` still includes the deactivated pack's size.
- **Notes**: bucket=confirmed; category=plugin.resource_packs; proposed_fix=Guard addition against u64 overflow in rp_catalog_register and add/subtract size_bytes when active changes in rp_catalog_set_active.

### `BH-R1-CAND-SQ10-34` (`BH-R1-276`) — parse_mods_toml attaches [[dependencies.<other>]] blocks to the primary mod without matching target modId
- **Severity**: `P3` | **Status**: `root_cause_identified` | **Module**: `plugin.forge_neoforge_compat`
- **Locations**: `src/plugin/forge_neoforge_compat.goose:115`, `src/plugin/forge_neoforge_compat.goose:223`
- **Signatures**: `plugin:forge_compat:deps_header_ignores_target_modid` | `src/plugin/forge_neoforge_compat.goose:parse_mods_toml:unmatched_dependencies_target`
- **Expected**: Only `[[dependencies.<target>]]` sections whose `<target>` matches the parsed primary `out.mod_id` are added to `out.depends`.
- **Observed**: Mandatory dependencies of secondary mods in a multi-mod JAR are falsely attributed as hard dependencies of the primary mod.
- **Root Cause**: `fg_is_valid_deps_header` (`forge_neoforge_compat.goose:115,223`) validates token characters without checking equality with `out.mod_id`.
- **Reproduction**: Parse a multi-mod Forge/NeoForge `mods.toml` containing `[[mods]] modId="primary"`, `[[mods]] modId="secondary"`, and `[[dependencies.secondary]] modId="only_for_secondary" mandatory=true`. -> Observe `fg_is_valid_deps_header` checks syntax only and never compares the target segment against `out.mod_id`. -> Observe `only_for_secondary` is pushed into `out.depends` for `primary`.
- **Notes**: bucket=confirmed; category=plugin.compat; proposed_fix=Extract the target modId from [[dependencies.<target>]] and only collect dependencies when out.mod_id matches (or defer if header precedes [[mods]]).

### `BH-R1-CAND-SQ10-35` (`BH-R1-277`) — ci.yml workflow-security-check validates permissions and timeout-minutes via file-wide substring match instead of per-job
- **Severity**: `P3` | **Status**: `root_cause_identified` | **Module**: `ci.github_workflows`
- **Locations**: `.github/workflows/ci.yml:57`, `.github/workflows/ci.yml:59`
- **Signatures**: `ci:github_workflows:security_check_file_wide_substring` | `.github/workflows/ci.yml:workflow-security-check:non_per_job_key_check`
- **Expected**: The security hygiene gate checks every job block for an explicit `timeout-minutes:` and verifies either top-level `permissions:` or per-job `permissions:` on every job.
- **Observed**: Unbounded or over-privileged jobs (and even comment occurrences) pass the check silently as long as one job defines the keys.
- **Root Cause**: Flat string checks `"permissions:" not in text` and `"timeout-minutes:" not in text` at `.github/workflows/ci.yml:57,59` instead of per-job YAML/indentation inspection.
- **Reproduction**: Add a new job to `.github/workflows/ci.yml` or `release.yml` omitting both `permissions:` and `timeout-minutes:` (while another job or comment in the same file contains those substrings). -> Run the `workflow-security-check` inline Python script. -> Observe lines 57 and 59 pass because `"permissions:" in text` and `"timeout-minutes:" in text` match anywhere in the file.
- **Notes**: bucket=confirmed; category=ci.security; proposed_fix=Parse jobs in workflow-security-check and assert timeout-minutes and permissions on each job (or top-level permissions plus per-job timeout-minutes).

### `BH-R1-CAND-SQ10-36` (`BH-R1-278`) — Windows Goose toolchain installer uses Invoke-WebRequest without retry logic in ci.yml and release.yml
- **Severity**: `P3` | **Status**: `root_cause_identified` | **Module**: `ci.github_workflows`
- **Locations**: `.github/workflows/ci.yml:395`, `.github/workflows/release.yml:100`
- **Signatures**: `ci:github_workflows:windows_goose_download_no_retry` | `.github/workflows/ci.yml:install-goose-windows:invoke_webrequest_no_retry`
- **Expected**: Windows toolchain downloads retry transient HTTP/network failures consistently with Linux/macOS (e.g. `curl.exe --retry 3` or `-MaximumRetryCount 3 -RetryIntervalSec 5` in PowerShell 7).
- **Observed**: Any single transient network blip on `windows-latest` fails the entire CI matrix or release build immediately.
- **Root Cause**: Missing `-MaximumRetryCount` / retry loop on `Invoke-WebRequest` in `.github/workflows/ci.yml:395` and `.github/workflows/release.yml:100`.
- **Reproduction**: Trigger `ci.yml` or `release.yml` on `windows-latest` with a cache miss during a transient GitHub Releases HTTP 502/503 or connection reset. -> Observe Linux and macOS steps use `curl -fsSL --retry 3 --retry-all-errors`, whereas Windows steps execute a single unretried `Invoke-WebRequest -Uri $url -OutFile "goose.zip"`.
- **Notes**: bucket=confirmed; category=ci.reliability; proposed_fix=Add -MaximumRetryCount 3 -RetryIntervalSec 5 (pwsh 7) or a 3-attempt backoff loop around Invoke-WebRequest in both ci.yml and release.yml.

### `BH-R1-CAND-SQ10-37` (`BH-R1-279`) — release.yml changelog fails on workflow_dispatch with unpushed tag and outputs false First Release message
- **Severity**: `P3` | **Status**: `root_cause_identified` | **Module**: `ci.github_workflows`
- **Locations**: `.github/workflows/release.yml:201`
- **Signatures**: `ci:release_workflow:changelog_fails_unpushed_dispatch_tag` | `.github/workflows/release.yml:generate-changelog:unverified_tag_caret_describe`
- **Expected**: When `${TAG}` does not yet exist locally, fall back to `git describe --tags --abbrev=0 HEAD` and log `${PREV_TAG}..HEAD` so real prior release diffs are generated.
- **Observed**: Manual `workflow_dispatch` releases produce misleading "First Goose Edition release" notes even when prior tags exist in the repository.
- **Root Cause**: Line 201 assumes `${TAG}` is already an existing git ref instead of falling back to `HEAD` when `git rev-parse -q --verify "refs/tags/${TAG}"` fails.
- **Reproduction**: Trigger `.github/workflows/release.yml` manually via `workflow_dispatch` with a new `tag_name` that has not yet been pushed as a git tag. -> Observe line 201 runs `git describe --tags --abbrev=0 "${TAG}^" 2>/dev/null || echo ""`. -> Because `${TAG}` does not resolve in git yet, `PREV_TAG` becomes empty and the changelog prints `First Goose Edition release — no previous tag found.` plus `git log -20`.
- **Notes**: bucket=confirmed; category=ci.release; proposed_fix=Resolve TARGET_REF to ${TAG} if refs/tags/${TAG} exists, else HEAD; compute PREV_TAG against ${TARGET_REF}^ (or HEAD) and git log ${PREV_TAG}..${TARGET_REF}.

