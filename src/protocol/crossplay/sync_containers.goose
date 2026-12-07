// XT3: Cross-Edition Inventory & UI Translation (Java 26.3/777 <-> Bedrock 26.66/2225)
// plus live shared container slot, furnace state, and force-close broadcasts.
//
// Invariants:
// - `java_menu_to_bedrock_container_type` returns `-9` (NONE) for unknown Java menu IDs and
//   `bedrock_container_type_to_java_menu` returns `-2` for unsupported Bedrock container types.
// - Furnace property IDs translate bijectively for burn_ticks/burn_max/cook_ticks (`-1` otherwise).
namespace crossplay;

import protocol.codec;
import protocol.java;
import protocol.java_packets;
import protocol.bedrock;
import protocol.bedrock_packets;
import protocol.crossplay.sync_world;
import gameplay.item;
import gameplay.container;

// Official Bedrock 26.66 (Protocol 2225) ContainerEnumName IDs (ContainerEnumName.json).
const BR_ENUM_ANVIL_INPUT:         u8 = 0;
const BR_ENUM_ANVIL_MATERIAL:      u8 = 1;
const BR_ENUM_SMITHING_INPUT:      u8 = 3;
const BR_ENUM_SMITHING_MATERIAL:   u8 = 4;
const BR_ENUM_ARMOR:               u8 = 6;
const BR_ENUM_LEVEL_ENTITY:        u8 = 7;
const BR_ENUM_BEACON_PAYMENT:      u8 = 8;
const BR_ENUM_BREWING_INPUT:       u8 = 9;
const BR_ENUM_BREWING_RESULT:      u8 = 10;
const BR_ENUM_BREWING_FUEL:        u8 = 11;
const BR_ENUM_CRAFTING_INPUT:      u8 = 13;
const BR_ENUM_ENCHANTING_INPUT:    u8 = 21;
const BR_ENUM_ENCHANTING_MATERIAL: u8 = 22;
const BR_ENUM_FURNACE_FUEL:        u8 = 24;
const BR_ENUM_FURNACE_INGREDIENT:  u8 = 25;
const BR_ENUM_FURNACE_RESULT:      u8 = 26;
const BR_ENUM_HOTBAR:              u8 = 28;
const BR_ENUM_INVENTORY:           u8 = 29;
const BR_ENUM_SHULKER_BOX:         u8 = 30;
const BR_ENUM_OFFHAND:             u8 = 34;
const BR_ENUM_LOOM_INPUT:          u8 = 40;
const BR_ENUM_LOOM_DYE:            u8 = 41;
const BR_ENUM_LOOM_MATERIAL:       u8 = 42;
const BR_ENUM_BLAST_FURNACE_INPUT: u8 = 45;
const BR_ENUM_SMOKER_INPUT:        u8 = 46;
const BR_ENUM_GRINDSTONE_INPUT:    u8 = 50;
const BR_ENUM_GRINDSTONE_ADD:      u8 = 51;
const BR_ENUM_STONECUTTER_INPUT:   u8 = 53;
const BR_ENUM_CARTOGRAPHY_INPUT:   u8 = 55;
const BR_ENUM_CARTOGRAPHY_ADD:     u8 = 56;
const BR_ENUM_BARREL:              u8 = 58;
const BR_ENUM_CURSOR:              u8 = 59;
const BR_ENUM_CREATED_OUTPUT:      u8 = 60;
const BR_ENUM_SMITHING_TEMPLATE:   u8 = 61;
const BR_ENUM_CRAFTER:             u8 = 62;

const JAVA_CB_PLAY_CONTAINER_CLOSE: i32 = 17;
const CHEST_SLOT_COUNT:             i32 = 27;
const DOUBLE_CHEST_SLOT_COUNT:      i32 = 54;
const BEDROCK_WIN_CHEST:            u8  = 1;
const BEDROCK_WIN_FURNACE:          u8  = 2;

// Translate Java 26.3 minecraft:menu protocol ID (0..24, or -1 for player inventory)
// to Bedrock 26.66 ContainerType int8 value (ContainerType.json, Protocol 2225).
fn java_menu_to_bedrock_container_type(java_menu: i32) -> i32 {
    if java_menu == -1 { return -1; } // INVENTORY
    if java_menu >= 0 && java_menu <= 5 { return 0; } // generic_9x1..9x6 -> CONTAINER
    if java_menu == 6 { return 6; }   // generic_3x3 -> DISPENSER
    if java_menu == 7 { return 36; }  // crafter_3x3 -> CRAFTER
    if java_menu == 8 { return 5; }   // anvil -> ANVIL
    if java_menu == 9 { return 13; }  // beacon -> BEACON
    if java_menu == 10 { return 27; } // blast_furnace -> BLAST_FURNACE
    if java_menu == 11 { return 4; }  // brewing_stand -> BREWING_STAND
    if java_menu == 12 { return 1; }  // crafting -> WORKBENCH
    if java_menu == 13 { return 3; }  // enchantment -> ENCHANTMENT
    if java_menu == 14 { return 2; }  // furnace -> FURNACE
    if java_menu == 15 { return 26; } // grindstone -> GRINDSTONE
    if java_menu == 16 { return 8; }  // hopper -> HOPPER
    if java_menu == 17 { return 25; } // lectern -> LECTERN
    if java_menu == 18 { return 24; } // loom -> LOOM
    if java_menu == 19 { return 15; } // merchant -> TRADE
    if java_menu == 20 { return 0; }  // shulker_box -> CONTAINER
    if java_menu == 21 { return 33; } // smithing -> SMITHING_TABLE
    if java_menu == 22 { return 28; } // smoker -> SMOKER
    if java_menu == 23 { return 30; } // cartography_table -> CARTOGRAPHY
    if java_menu == 24 { return 29; } // stonecutter -> STONECUTTER
    return -9; // NONE
}

// Translate Bedrock 26.66 ContainerType int8 value to Java 26.3 minecraft:menu protocol ID.
fn bedrock_container_type_to_java_menu(br_type: i32) -> i32 {
    if br_type == -1 { return -1; } // INVENTORY
    if br_type == 0 { return 2; }   // CONTAINER -> generic_9x3
    if br_type == 1 { return 12; }  // WORKBENCH -> crafting
    if br_type == 2 { return 14; }  // FURNACE -> furnace
    if br_type == 3 { return 13; }  // ENCHANTMENT -> enchantment
    if br_type == 4 { return 11; }  // BREWING_STAND -> brewing_stand
    if br_type == 5 { return 8; }   // ANVIL -> anvil
    if br_type == 6 || br_type == 7 { return 6; } // DISPENSER / DROPPER -> generic_3x3
    if br_type == 8 { return 16; }  // HOPPER -> hopper
    if br_type == 13 { return 9; }  // BEACON -> beacon
    if br_type == 15 { return 19; } // TRADE -> merchant
    if br_type == 24 { return 18; } // LOOM -> loom
    if br_type == 25 { return 17; } // LECTERN -> lectern
    if br_type == 26 { return 15; } // GRINDSTONE -> grindstone
    if br_type == 27 { return 10; } // BLAST_FURNACE -> blast_furnace
    if br_type == 28 { return 22; } // SMOKER -> smoker
    if br_type == 29 { return 24; } // STONECUTTER -> stonecutter
    if br_type == 30 { return 23; } // CARTOGRAPHY -> cartography_table
    if br_type == 33 { return 21; } // SMITHING_TABLE -> smithing
    if br_type == 36 { return 7; }  // CRAFTER -> crafter_3x3
    return -2; // unsupported
}

// Translate Furnace ContainerSetData property IDs between Java 26.3 and Bedrock 26.66:
// Java:    0=burn_ticks, 1=burn_max, 2=cook_ticks, 3=cook_total
// Bedrock: 0=cook_ticks, 1=burn_ticks, 2=burn_max
fn java_furnace_prop_to_bedrock(java_prop: i32) -> i32 {
    if java_prop == 0 { return 1; }
    if java_prop == 1 { return 2; }
    if java_prop == 2 { return 0; }
    return -1;
}

fn bedrock_furnace_prop_to_java(br_prop: i32) -> i32 {
    if br_prop == 0 { return 2; }
    if br_prop == 1 { return 0; }
    if br_prop == 2 { return 1; }
    return -1;
}

fn map_java_player_tail_to_bedrock(java_slot: i32, inv_start: i32) -> u8, u8, bool {
    let rel = java_slot - inv_start;
    if rel >= 0 && rel < 27 {
        return BR_ENUM_INVENTORY, (9 + rel) as u8, true;
    }
    if rel >= 27 && rel < 36 {
        return BR_ENUM_HOTBAR, (rel - 27) as u8, true;
    }
    return 0, 0, false;
}

fn map_bedrock_player_tail_to_java(br_cid: u8, br_slot: u8, inv_start: i32) -> i32, bool {
    if br_cid == BR_ENUM_INVENTORY && br_slot >= 9 && br_slot < 36 {
        return inv_start + ((br_slot as i32) - 9), true;
    }
    if br_cid == BR_ENUM_HOTBAR && br_slot < 9 {
        return inv_start + 27 + br_slot, true;
    }
    return -1, false;
}

// Translate a Java 26.3 menu slot index into Bedrock 26.66 (ContainerEnumName, slot, ok).
// Covers Player (-1), Chest/Barrel (2), Double Chest (5), Shulker (20), Crafting 3x3 (12),
// Furnace/BlastFurnace/Smoker (14/10/22), Enchanting (13), Anvil (8),
// Grindstone (15), Smithing (21), Stonecutter (24), Loom (18), Cartography (23),
// Brewing Stand (11), Beacon (9), Hopper (16), Dispenser/Dropper (6), Crafter (7).
fn java_slot_to_bedrock(java_menu: i32, java_slot: i32) -> u8, u8, bool {
    if java_slot < 0 { return 0, 0, false; }
    if java_menu == -1 {
        if java_slot == 0 { return BR_ENUM_CREATED_OUTPUT, 50, true; }
        if java_slot >= 1 && java_slot <= 4 { return BR_ENUM_CRAFTING_INPUT, (28 + (java_slot - 1)) as u8, true; }
        if java_slot >= 5 && java_slot <= 8 { return BR_ENUM_ARMOR, (java_slot - 5) as u8, true; }
        if java_slot >= 9 && java_slot <= 35 { return BR_ENUM_INVENTORY, java_slot as u8, true; }
        if java_slot >= 36 && java_slot <= 44 { return BR_ENUM_HOTBAR, (java_slot - 36) as u8, true; }
        if java_slot == 45 { return BR_ENUM_OFFHAND, 0, true; }
        return 0, 0, false;
    }
    if java_menu == 2 || java_menu == 20 {
        if java_slot < CHEST_SLOT_COUNT {
            let cid: u8 = if java_menu == 20 { BR_ENUM_SHULKER_BOX } else { BR_ENUM_LEVEL_ENTITY };
            return cid, java_slot as u8, true;
        }
        return map_java_player_tail_to_bedrock(java_slot, CHEST_SLOT_COUNT);
    }
    if java_menu == 5 {
        if java_slot < DOUBLE_CHEST_SLOT_COUNT {
            return BR_ENUM_LEVEL_ENTITY, java_slot as u8, true;
        }
        return map_java_player_tail_to_bedrock(java_slot, DOUBLE_CHEST_SLOT_COUNT);
    }
    if java_menu == 12 {
        if java_slot == 0 { return BR_ENUM_CREATED_OUTPUT, 50, true; }
        if java_slot >= 1 && java_slot <= 9 { return BR_ENUM_CRAFTING_INPUT, (32 + (java_slot - 1)) as u8, true; }
        return map_java_player_tail_to_bedrock(java_slot, 10);
    }
    if java_menu == 14 || java_menu == 10 || java_menu == 22 {
        if java_slot == 0 {
            let cid: u8 = if java_menu == 10 {
                BR_ENUM_BLAST_FURNACE_INPUT
            } else if java_menu == 22 {
                BR_ENUM_SMOKER_INPUT
            } else {
                BR_ENUM_FURNACE_INGREDIENT
            };
            return cid, 0, true;
        }
        if java_slot == 1 { return BR_ENUM_FURNACE_FUEL, 1, true; }
        if java_slot == 2 { return BR_ENUM_FURNACE_RESULT, 2, true; }
        return map_java_player_tail_to_bedrock(java_slot, 3);
    }
    if java_menu == 13 {
        if java_slot == 0 { return BR_ENUM_ENCHANTING_INPUT, 14, true; }
        if java_slot == 1 { return BR_ENUM_ENCHANTING_MATERIAL, 15, true; }
        return map_java_player_tail_to_bedrock(java_slot, 2);
    }
    if java_menu == 8 {
        if java_slot == 0 { return BR_ENUM_ANVIL_INPUT, 1, true; }
        if java_slot == 1 { return BR_ENUM_ANVIL_MATERIAL, 2, true; }
        if java_slot == 2 { return BR_ENUM_CREATED_OUTPUT, 50, true; }
        return map_java_player_tail_to_bedrock(java_slot, 3);
    }
    if java_menu == 15 {
        if java_slot == 0 { return BR_ENUM_GRINDSTONE_INPUT, 16, true; }
        if java_slot == 1 { return BR_ENUM_GRINDSTONE_ADD, 17, true; }
        if java_slot == 2 { return BR_ENUM_CREATED_OUTPUT, 50, true; }
        return map_java_player_tail_to_bedrock(java_slot, 3);
    }
    if java_menu == 21 {
        if java_slot == 0 { return BR_ENUM_SMITHING_TEMPLATE, 53, true; }
        if java_slot == 1 { return BR_ENUM_SMITHING_INPUT, 51, true; }
        if java_slot == 2 { return BR_ENUM_SMITHING_MATERIAL, 52, true; }
        if java_slot == 3 { return BR_ENUM_CREATED_OUTPUT, 50, true; }
        return map_java_player_tail_to_bedrock(java_slot, 4);
    }
    if java_menu == 24 {
        if java_slot == 0 { return BR_ENUM_STONECUTTER_INPUT, 3, true; }
        if java_slot == 1 { return BR_ENUM_CREATED_OUTPUT, 50, true; }
        return map_java_player_tail_to_bedrock(java_slot, 2);
    }
    if java_menu == 18 {
        if java_slot == 0 { return BR_ENUM_LOOM_INPUT, 9, true; }
        if java_slot == 1 { return BR_ENUM_LOOM_DYE, 10, true; }
        if java_slot == 2 { return BR_ENUM_LOOM_MATERIAL, 11, true; }
        if java_slot == 3 { return BR_ENUM_CREATED_OUTPUT, 50, true; }
        return map_java_player_tail_to_bedrock(java_slot, 4);
    }
    if java_menu == 23 {
        if java_slot == 0 { return BR_ENUM_CARTOGRAPHY_INPUT, 12, true; }
        if java_slot == 1 { return BR_ENUM_CARTOGRAPHY_ADD, 13, true; }
        if java_slot == 2 { return BR_ENUM_CREATED_OUTPUT, 50, true; }
        return map_java_player_tail_to_bedrock(java_slot, 3);
    }
    if java_menu == 11 {
        if java_slot >= 0 && java_slot <= 2 { return BR_ENUM_BREWING_RESULT, (1 + java_slot) as u8, true; }
        if java_slot == 3 { return BR_ENUM_BREWING_INPUT, 0, true; }
        if java_slot == 4 { return BR_ENUM_BREWING_FUEL, 4, true; }
        return map_java_player_tail_to_bedrock(java_slot, 5);
    }
    if java_menu == 9 {
        if java_slot == 0 { return BR_ENUM_BEACON_PAYMENT, 27, true; }
        return map_java_player_tail_to_bedrock(java_slot, 1);
    }
    if java_menu == 16 {
        if java_slot < 5 { return BR_ENUM_LEVEL_ENTITY, java_slot as u8, true; }
        return map_java_player_tail_to_bedrock(java_slot, 5);
    }
    if java_menu == 6 || java_menu == 7 {
        if java_slot < 9 {
            let cid: u8 = if java_menu == 7 { BR_ENUM_CRAFTER } else { BR_ENUM_LEVEL_ENTITY };
            return cid, java_slot as u8, true;
        }
        return map_java_player_tail_to_bedrock(java_slot, 9);
    }
    return 0, 0, false;
}

// Translate a Bedrock 26.66 (ContainerEnumName, slot) into a Java 26.3 menu slot index.
fn bedrock_slot_to_java(java_menu: i32, br_cid: u8, br_slot: u8) -> i32, bool {
    if java_menu == -1 {
        if br_cid == BR_ENUM_CREATED_OUTPUT && br_slot == 50 { return 0, true; }
        if br_cid == BR_ENUM_CRAFTING_INPUT && br_slot >= 28 && br_slot <= 31 { return 1 + ((br_slot as i32) - 28), true; }
        if br_cid == BR_ENUM_ARMOR && br_slot < 4 { return 5 + (br_slot as i32), true; }
        if br_cid == BR_ENUM_INVENTORY && br_slot >= 9 && br_slot <= 35 { return br_slot, true; }
        if br_cid == BR_ENUM_HOTBAR && br_slot < 9 { return 36 + (br_slot as i32), true; }
        if br_cid == BR_ENUM_OFFHAND && br_slot == 0 { return 45, true; }
        return -1, false;
    }
    if java_menu == 2 || java_menu == 20 {
        if (br_cid == BR_ENUM_LEVEL_ENTITY || br_cid == BR_ENUM_BARREL || br_cid == BR_ENUM_SHULKER_BOX) && br_slot < CHEST_SLOT_COUNT as u8 {
            return br_slot, true;
        }
        return map_bedrock_player_tail_to_java(br_cid, br_slot, CHEST_SLOT_COUNT);
    }
    if java_menu == 5 {
        if br_cid == BR_ENUM_LEVEL_ENTITY && br_slot < DOUBLE_CHEST_SLOT_COUNT as u8 {
            return br_slot, true;
        }
        return map_bedrock_player_tail_to_java(br_cid, br_slot, DOUBLE_CHEST_SLOT_COUNT);
    }
    if java_menu == 12 {
        if br_cid == BR_ENUM_CREATED_OUTPUT && br_slot == 50 { return 0, true; }
        if br_cid == BR_ENUM_CRAFTING_INPUT && br_slot >= 32 && br_slot <= 40 { return 1 + ((br_slot as i32) - 32), true; }
        return map_bedrock_player_tail_to_java(br_cid, br_slot, 10);
    }
    if java_menu == 14 || java_menu == 10 || java_menu == 22 {
        if (br_cid == BR_ENUM_FURNACE_INGREDIENT || br_cid == BR_ENUM_BLAST_FURNACE_INPUT || br_cid == BR_ENUM_SMOKER_INPUT) && br_slot == 0 {
            return 0, true;
        }
        if br_cid == BR_ENUM_FURNACE_FUEL && br_slot == 1 { return 1, true; }
        if br_cid == BR_ENUM_FURNACE_RESULT && br_slot == 2 { return 2, true; }
        return map_bedrock_player_tail_to_java(br_cid, br_slot, 3);
    }
    if java_menu == 13 {
        if br_cid == BR_ENUM_ENCHANTING_INPUT && br_slot == 14 { return 0, true; }
        if br_cid == BR_ENUM_ENCHANTING_MATERIAL && br_slot == 15 { return 1, true; }
        return map_bedrock_player_tail_to_java(br_cid, br_slot, 2);
    }
    if java_menu == 8 {
        if br_cid == BR_ENUM_ANVIL_INPUT && br_slot == 1 { return 0, true; }
        if br_cid == BR_ENUM_ANVIL_MATERIAL && br_slot == 2 { return 1, true; }
        if br_cid == BR_ENUM_CREATED_OUTPUT && br_slot == 50 { return 2, true; }
        return map_bedrock_player_tail_to_java(br_cid, br_slot, 3);
    }
    if java_menu == 15 {
        if br_cid == BR_ENUM_GRINDSTONE_INPUT && br_slot == 16 { return 0, true; }
        if br_cid == BR_ENUM_GRINDSTONE_ADD && br_slot == 17 { return 1, true; }
        if br_cid == BR_ENUM_CREATED_OUTPUT && br_slot == 50 { return 2, true; }
        return map_bedrock_player_tail_to_java(br_cid, br_slot, 3);
    }
    if java_menu == 21 {
        if br_cid == BR_ENUM_SMITHING_TEMPLATE && br_slot == 53 { return 0, true; }
        if br_cid == BR_ENUM_SMITHING_INPUT && br_slot == 51 { return 1, true; }
        if br_cid == BR_ENUM_SMITHING_MATERIAL && br_slot == 52 { return 2, true; }
        if br_cid == BR_ENUM_CREATED_OUTPUT && br_slot == 50 { return 3, true; }
        return map_bedrock_player_tail_to_java(br_cid, br_slot, 4);
    }
    if java_menu == 24 {
        if br_cid == BR_ENUM_STONECUTTER_INPUT && br_slot == 3 { return 0, true; }
        if br_cid == BR_ENUM_CREATED_OUTPUT && br_slot == 50 { return 1, true; }
        return map_bedrock_player_tail_to_java(br_cid, br_slot, 2);
    }
    if java_menu == 18 {
        if br_cid == BR_ENUM_LOOM_INPUT && br_slot == 9 { return 0, true; }
        if br_cid == BR_ENUM_LOOM_DYE && br_slot == 10 { return 1, true; }
        if br_cid == BR_ENUM_LOOM_MATERIAL && br_slot == 11 { return 2, true; }
        if br_cid == BR_ENUM_CREATED_OUTPUT && br_slot == 50 { return 3, true; }
        return map_bedrock_player_tail_to_java(br_cid, br_slot, 4);
    }
    if java_menu == 23 {
        if br_cid == BR_ENUM_CARTOGRAPHY_INPUT && br_slot == 12 { return 0, true; }
        if br_cid == BR_ENUM_CARTOGRAPHY_ADD && br_slot == 13 { return 1, true; }
        if br_cid == BR_ENUM_CREATED_OUTPUT && br_slot == 50 { return 2, true; }
        return map_bedrock_player_tail_to_java(br_cid, br_slot, 3);
    }
    if java_menu == 11 {
        if br_cid == BR_ENUM_BREWING_RESULT && br_slot >= 1 && br_slot <= 3 { return (br_slot as i32) - 1, true; }
        if br_cid == BR_ENUM_BREWING_INPUT && br_slot == 0 { return 3, true; }
        if br_cid == BR_ENUM_BREWING_FUEL && br_slot == 4 { return 4, true; }
        return map_bedrock_player_tail_to_java(br_cid, br_slot, 5);
    }
    if java_menu == 9 {
        if br_cid == BR_ENUM_BEACON_PAYMENT && br_slot == 27 { return 0, true; }
        return map_bedrock_player_tail_to_java(br_cid, br_slot, 1);
    }
    if java_menu == 16 {
        if br_cid == BR_ENUM_LEVEL_ENTITY && br_slot < 5 { return br_slot, true; }
        return map_bedrock_player_tail_to_java(br_cid, br_slot, 5);
    }
    if java_menu == 6 || java_menu == 7 {
        if (br_cid == BR_ENUM_LEVEL_ENTITY || br_cid == BR_ENUM_CRAFTER) && br_slot < 9 { return br_slot, true; }
        return map_bedrock_player_tail_to_java(br_cid, br_slot, 9);
    }
    return -1, false;
}

fn broadcast_shared_chest_slot_inner(
    jsrv:       java_proto::Server&,
    bsrv:       bedrock_proto::Server&,
    filter_dim: bool,
    dim:        i32,
    bx:         i32,
    by:         i32,
    bz:         i32,
    slot_idx:   i32,
    stack:      item::ItemStack,
) -> i32 {
    if slot_idx < 0 || slot_idx >= DOUBLE_CHEST_SLOT_COUNT { return 0; }
    var synced: i32 = 0;
    for &c in jsrv.conns {
        let is_double_win = c.open_window_type == 5;
        let is_chest_win = c.open_window_type == 2 || c.open_window_type == 20 || is_double_win;
        let max_slots = if is_double_win { DOUBLE_CHEST_SLOT_COUNT } else { CHEST_SLOT_COUNT };
        if c.fd >= 0 && c.state == java_proto::ConnState.Play && c.open_window_id > 0 && is_chest_win
            && slot_idx < max_slots
            && (!filter_dim || c.open_dim == dim)
            && c.open_bx == bx && c.open_by == by && c.open_bz == bz {
            c.state_id++;
            g_sync_jpkt.clear();
            java_packets::encode_set_container_slot_stack(g_sync_jpkt, c.open_window_id, c.state_id, slot_idx as i16, stack);
            java_proto::send_conn(c, g_sync_jpkt);
            synced++;
        }
    }
    for i in bsrv.peers.len {
        let max_slots = if bsrv.peers[i].open_has_partner { DOUBLE_CHEST_SLOT_COUNT } else { CHEST_SLOT_COUNT };
        if bsrv.peers[i].active && !bsrv.peers[i].pending_disconnect && bsrv.peers[i].spawned
            && bsrv.peers[i].open_window_id == BEDROCK_WIN_CHEST && !bsrv.peers[i].open_is_ender_chest
            && slot_idx < max_slots
            && (!filter_dim || bedrock_proto::peer_open_dim(bsrv, i) == dim)
            && bsrv.peers[i].open_bx == bx && bsrv.peers[i].open_by == by && bsrv.peers[i].open_bz == bz {
            g_sync_bpkt.clear();
            let dmg: i32 = if stack.durability > 0 { stack.durability } else { 0 };
            bedrock_packets::encode_inventory_slot_full(g_sync_bpkt, BEDROCK_WIN_CHEST, slot_idx as u32, stack.item_id, stack.count, 0, dmg, stack.potion_id);
            bedrock_proto::send_reliable(bsrv, i, g_sync_bpkt);
            synced++;
        }
    }
    return synced;
}

// Live cross-edition shared chest/double-chest/barrel/shulker slot broadcast to open Java & Bedrock viewers
// in `dim` (`JavaConn.open_dim` on Java, `bedrock_proto::peer_open_dim` on Bedrock).
fn broadcast_shared_chest_slot_dim(
    jsrv:     java_proto::Server&,
    bsrv:     bedrock_proto::Server&,
    dim:      i32,
    bx:       i32,
    by:       i32,
    bz:       i32,
    slot_idx: i32,
    stack:    item::ItemStack,
) -> i32 {
    return broadcast_shared_chest_slot_inner(jsrv, bsrv, true, dim, bx, by, bz, slot_idx, stack);
}

// Legacy unfiltered wrapper retained for callers/tests and relay structs pending Wave 98 `.dim`.
fn broadcast_shared_chest_slot(
    jsrv:     java_proto::Server&,
    bsrv:     bedrock_proto::Server&,
    bx:       i32,
    by:       i32,
    bz:       i32,
    slot_idx: i32,
    stack:    item::ItemStack,
) -> i32 {
    return broadcast_shared_chest_slot_inner(jsrv, bsrv, false, 0, bx, by, bz, slot_idx, stack);
}

// Live cross-edition shared furnace/blast_furnace/smoker progress + slot broadcast to open viewers in `f.dim`.
fn broadcast_shared_furnace_state(
    jsrv: java_proto::Server&,
    bsrv: bedrock_proto::Server&,
    f:    container::FurnaceData&,
) -> i32 {
    var synced: i32 = 0;
    let cook_total = container::cook_time_for(f.kind);
    for &c in jsrv.conns {
        let is_furn_win = c.open_window_type == 14 || c.open_window_type == 10 || c.open_window_type == 22;
        if c.fd >= 0 && c.state == java_proto::ConnState.Play && c.open_window_id > 0 && is_furn_win
            && c.open_dim == f.dim && c.open_bx == f.x && c.open_by == f.y && c.open_bz == f.z {
            let wid = c.open_window_id;
            c.state_id++;
            g_sync_jpkt.clear();
            java_packets::encode_set_container_data(g_sync_jpkt, wid, 0, f.burn_ticks as i16);
            java_packets::encode_set_container_data(g_sync_jpkt, wid, 1, f.burn_max as i16);
            java_packets::encode_set_container_data(g_sync_jpkt, wid, 2, f.cook_ticks as i16);
            java_packets::encode_set_container_data(g_sync_jpkt, wid, 3, cook_total as i16);
            java_packets::encode_set_container_slot_stack(g_sync_jpkt, wid, c.state_id, 0, f.input);
            java_packets::encode_set_container_slot_stack(g_sync_jpkt, wid, c.state_id, 1, f.fuel);
            java_packets::encode_set_container_slot_stack(g_sync_jpkt, wid, c.state_id, 2, f.output);
            java_proto::send_conn(c, g_sync_jpkt);
            synced++;
        }
    }
    for i in bsrv.peers.len {
        if bsrv.peers[i].active && !bsrv.peers[i].pending_disconnect && bsrv.peers[i].spawned && bsrv.peers[i].open_window_id == BEDROCK_WIN_FURNACE
            && bedrock_proto::peer_open_dim(bsrv, i) == f.dim && bsrv.peers[i].open_bx == f.x && bsrv.peers[i].open_by == f.y && bsrv.peers[i].open_bz == f.z {
            g_sync_bpkt.clear();
            bedrock_packets::encode_container_set_data(g_sync_bpkt, BEDROCK_WIN_FURNACE, java_furnace_prop_to_bedrock(2), f.cook_ticks);
            bedrock_proto::send_reliable(bsrv, i, g_sync_bpkt);
            g_sync_bpkt.clear();
            bedrock_packets::encode_container_set_data(g_sync_bpkt, BEDROCK_WIN_FURNACE, java_furnace_prop_to_bedrock(0), f.burn_ticks);
            bedrock_proto::send_reliable(bsrv, i, g_sync_bpkt);
            g_sync_bpkt.clear();
            bedrock_packets::encode_container_set_data(g_sync_bpkt, BEDROCK_WIN_FURNACE, java_furnace_prop_to_bedrock(1), f.burn_max);
            bedrock_proto::send_reliable(bsrv, i, g_sync_bpkt);
            g_sync_bpkt.clear();
            let in_dmg: i32 = if f.input.durability > 0 { f.input.durability } else { 0 };
            bedrock_packets::encode_inventory_slot_full(g_sync_bpkt, BEDROCK_WIN_FURNACE, 0, f.input.item_id, f.input.count, 0, in_dmg, f.input.potion_id);
            bedrock_proto::send_reliable(bsrv, i, g_sync_bpkt);
            g_sync_bpkt.clear();
            let fuel_dmg: i32 = if f.fuel.durability > 0 { f.fuel.durability } else { 0 };
            bedrock_packets::encode_inventory_slot_full(g_sync_bpkt, BEDROCK_WIN_FURNACE, 1, f.fuel.item_id, f.fuel.count, 0, fuel_dmg, f.fuel.potion_id);
            bedrock_proto::send_reliable(bsrv, i, g_sync_bpkt);
            g_sync_bpkt.clear();
            let out_dmg: i32 = if f.output.durability > 0 { f.output.durability } else { 0 };
            bedrock_packets::encode_inventory_slot_full(g_sync_bpkt, BEDROCK_WIN_FURNACE, 2, f.output.item_id, f.output.count, 0, out_dmg, f.output.potion_id);
            bedrock_proto::send_reliable(bsrv, i, g_sync_bpkt);
            synced++;
        }
    }
    return synced;
}

fn broadcast_shared_container_close_inner(
    jsrv:       java_proto::Server&,
    bsrv:       bedrock_proto::Server&,
    filter_dim: bool,
    dim:        i32,
    bx:         i32,
    by:         i32,
    bz:         i32,
) -> i32 {
    var closed: i32 = 0;
    for &c in jsrv.conns {
        if c.fd >= 0 && c.state == java_proto::ConnState.Play && c.open_window_id > 0
            && (!filter_dim || c.open_dim == dim)
            && c.open_bx == bx && c.open_by == by && c.open_bz == bz {
            g_sync_jpkt.clear();
            var cbody: u8[>..] = [];
            codec::write_i32(cbody, c.open_window_id);
            codec::frame_java_packet(g_sync_jpkt, JAVA_CB_PLAY_CONTAINER_CLOSE, cbody);
            java_proto::send_conn(c, g_sync_jpkt);
            c.open_window_id = 0;
            c.open_window_type = 0;
            closed++;
        }
    }
    for i in bsrv.peers.len {
        if bsrv.peers[i].active && !bsrv.peers[i].pending_disconnect && bsrv.peers[i].spawned && bsrv.peers[i].open_window_id > 0
            && (!filter_dim || bedrock_proto::peer_open_dim(bsrv, i) == dim)
            && bsrv.peers[i].open_bx == bx && bsrv.peers[i].open_by == by && bsrv.peers[i].open_bz == bz {
            let wid = bsrv.peers[i].open_window_id;
            let ctype = bsrv.peers[i].open_container_type;
            g_sync_bpkt.clear();
            bedrock_packets::encode_container_close(g_sync_bpkt, wid, ctype, true);
            bedrock_proto::send_reliable(bsrv, i, g_sync_bpkt);
            bsrv.peers[i].open_window_id = 0;
            bsrv.peers[i].open_container_type = 0;
            bsrv.peers[i].open_has_partner = false;
            bedrock_proto::clear_peer_open_dim(i);
            closed++;
        }
    }
    return closed;
}

// Force-close shared container UI on open Java & Bedrock viewers in `dim` when a container block is broken.
fn broadcast_shared_container_close_dim(
    jsrv: java_proto::Server&,
    bsrv: bedrock_proto::Server&,
    dim:  i32,
    bx:   i32,
    by:   i32,
    bz:   i32,
) -> i32 {
    return broadcast_shared_container_close_inner(jsrv, bsrv, true, dim, bx, by, bz);
}

// Legacy unfiltered wrapper retained for callers/tests without dimension context.
fn broadcast_shared_container_close(
    jsrv: java_proto::Server&,
    bsrv: bedrock_proto::Server&,
    bx:   i32,
    by:   i32,
    bz:   i32,
) -> i32 {
    return broadcast_shared_container_close_inner(jsrv, bsrv, false, 0, bx, by, bz);
}
