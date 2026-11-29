// Vanilla 26.3 deterministic 5-tier trade offer tables for all 13 villager professions.
namespace villager;

import std;
import entity.villager.types;

// Populates deterministic vanilla 26.3 offers for a given profession and tier (1..5).
fn unlock_tier_offers(v: Villager&, tier: u8) {
    let p = v.profession;
    if !is_job_profession(p) { return; }
    match p {
        Armorer => {
            if tier == 1 {
                push_offer(v, 1, "coal", 15, "", 0, "emerald", 1, 16, 2, 0.05, ExplorerMapTarget.None);
                push_offer(v, 1, "emerald", 5, "", 0, "iron_helmet", 1, 12, 1, 0.2, ExplorerMapTarget.None);
            } else if tier == 2 {
                push_offer(v, 2, "iron_ingot", 4, "", 0, "emerald", 1, 12, 10, 0.05, ExplorerMapTarget.None);
                push_offer(v, 2, "emerald", 36, "", 0, "bell", 1, 12, 5, 0.2, ExplorerMapTarget.None);
            } else if tier == 3 {
                push_offer(v, 3, "lava_bucket", 1, "", 0, "emerald", 1, 12, 20, 0.05, ExplorerMapTarget.None);
                push_offer(v, 3, "emerald", 5, "", 0, "shield", 1, 12, 10, 0.2, ExplorerMapTarget.None);
            } else if tier == 4 {
                push_offer(v, 4, "emerald", 14, "", 0, "diamond_leggings", 1, 3, 15, 0.2, ExplorerMapTarget.None);
                push_offer(v, 4, "emerald", 8, "", 0, "diamond_boots", 1, 3, 15, 0.2, ExplorerMapTarget.None);
            } else if tier == 5 {
                push_offer(v, 5, "emerald", 16, "", 0, "diamond_chestplate", 1, 3, 30, 0.2, ExplorerMapTarget.None);
                push_offer(v, 5, "emerald", 11, "", 0, "diamond_helmet", 1, 3, 30, 0.2, ExplorerMapTarget.None);
            }
        },
        Butcher => {
            if tier == 1 {
                push_offer(v, 1, "chicken", 14, "", 0, "emerald", 1, 16, 2, 0.05, ExplorerMapTarget.None);
                push_offer(v, 1, "emerald", 1, "", 0, "rabbit_stew", 1, 12, 1, 0.05, ExplorerMapTarget.None);
            } else if tier == 2 {
                push_offer(v, 2, "coal", 15, "", 0, "emerald", 1, 16, 2, 0.05, ExplorerMapTarget.None);
                push_offer(v, 2, "emerald", 1, "", 0, "cooked_porkchop", 5, 16, 5, 0.05, ExplorerMapTarget.None);
            } else if tier == 3 {
                push_offer(v, 3, "mutton", 7, "", 0, "emerald", 1, 16, 20, 0.05, ExplorerMapTarget.None);
                push_offer(v, 3, "beef", 10, "", 0, "emerald", 1, 16, 20, 0.05, ExplorerMapTarget.None);
            } else if tier == 4 {
                push_offer(v, 4, "dried_kelp_block", 10, "", 0, "emerald", 1, 12, 30, 0.05, ExplorerMapTarget.None);
                push_offer(v, 4, "emerald", 1, "", 0, "cooked_chicken", 8, 16, 15, 0.05, ExplorerMapTarget.None);
            } else if tier == 5 {
                push_offer(v, 5, "sweet_berries", 10, "", 0, "emerald", 1, 12, 30, 0.05, ExplorerMapTarget.None);
                push_offer(v, 5, "emerald", 1, "", 0, "cooked_beef", 5, 16, 30, 0.05, ExplorerMapTarget.None);
            }
        },
        Cartographer => {
            if tier == 1 {
                push_offer(v, 1, "paper", 24, "", 0, "emerald", 1, 16, 2, 0.05, ExplorerMapTarget.None);
                push_offer(v, 1, "emerald", 7, "", 0, "map", 1, 12, 1, 0.05, ExplorerMapTarget.None);
            } else if tier == 2 {
                push_offer(v, 2, "glass_pane", 11, "", 0, "emerald", 1, 16, 10, 0.05, ExplorerMapTarget.None);
                // Java 26.3 Wilderness Bound: Abandoned Camp Explorer Map
                push_offer(v, 2, "emerald", 12, "compass", 1, "filled_map", 1, 12, 5, 0.2, ExplorerMapTarget.AbandonedCamp);
            } else if tier == 3 {
                push_offer(v, 3, "compass", 1, "", 0, "emerald", 1, 12, 20, 0.05, ExplorerMapTarget.None);
                push_offer(v, 3, "emerald", 13, "compass", 1, "filled_map", 1, 12, 10, 0.2, ExplorerMapTarget.OceanMonument);
            } else if tier == 4 {
                push_offer(v, 4, "emerald", 7, "", 0, "item_frame", 1, 12, 15, 0.05, ExplorerMapTarget.None);
                push_offer(v, 4, "emerald", 14, "compass", 1, "filled_map", 1, 12, 15, 0.2, ExplorerMapTarget.WoodlandMansion);
            } else if tier == 5 {
                push_offer(v, 5, "emerald", 12, "compass", 1, "filled_map", 1, 12, 30, 0.2, ExplorerMapTarget.TrialChambers);
                push_offer(v, 5, "emerald", 8, "", 0, "globe_banner_pattern", 1, 12, 30, 0.05, ExplorerMapTarget.None);
            }
        },
        Cleric => {
            if tier == 1 {
                push_offer(v, 1, "rotten_flesh", 32, "", 0, "emerald", 1, 16, 2, 0.05, ExplorerMapTarget.None);
                push_offer(v, 1, "emerald", 1, "", 0, "redstone", 2, 12, 1, 0.05, ExplorerMapTarget.None);
            } else if tier == 2 {
                push_offer(v, 2, "gold_ingot", 3, "", 0, "emerald", 1, 12, 10, 0.05, ExplorerMapTarget.None);
                push_offer(v, 2, "emerald", 1, "", 0, "lapis_lazuli", 1, 12, 5, 0.05, ExplorerMapTarget.None);
            } else if tier == 3 {
                push_offer(v, 3, "rabbit_foot", 2, "", 0, "emerald", 1, 12, 20, 0.05, ExplorerMapTarget.None);
                push_offer(v, 3, "emerald", 4, "", 0, "glowstone", 1, 12, 10, 0.05, ExplorerMapTarget.None);
            } else if tier == 4 {
                push_offer(v, 4, "glass_bottle", 9, "", 0, "emerald", 1, 12, 30, 0.05, ExplorerMapTarget.None);
                push_offer(v, 4, "emerald", 5, "", 0, "ender_pearl", 1, 12, 15, 0.05, ExplorerMapTarget.None);
            } else if tier == 5 {
                push_offer(v, 5, "nether_wart", 22, "", 0, "emerald", 1, 12, 30, 0.05, ExplorerMapTarget.None);
                push_offer(v, 5, "emerald", 3, "", 0, "experience_bottle", 1, 12, 30, 0.05, ExplorerMapTarget.None);
            }
        },
        Farmer => {
            if tier == 1 {
                push_offer(v, 1, "wheat", 20, "", 0, "emerald", 1, 16, 2, 0.05, ExplorerMapTarget.None);
                push_offer(v, 1, "emerald", 1, "", 0, "bread", 6, 16, 1, 0.05, ExplorerMapTarget.None);
            } else if tier == 2 {
                push_offer(v, 2, "pumpkin", 6, "", 0, "emerald", 1, 12, 10, 0.05, ExplorerMapTarget.None);
                push_offer(v, 2, "emerald", 1, "", 0, "pumpkin_pie", 4, 12, 5, 0.05, ExplorerMapTarget.None);
            } else if tier == 3 {
                push_offer(v, 3, "melon", 4, "", 0, "emerald", 1, 12, 20, 0.05, ExplorerMapTarget.None);
                push_offer(v, 3, "emerald", 3, "", 0, "cookie", 18, 12, 10, 0.05, ExplorerMapTarget.None);
            } else if tier == 4 {
                push_offer(v, 4, "emerald", 1, "", 0, "cake", 1, 12, 15, 0.05, ExplorerMapTarget.None);
                push_offer(v, 4, "emerald", 1, "", 0, "suspicious_stew", 1, 12, 15, 0.05, ExplorerMapTarget.None);
            } else if tier == 5 {
                push_offer(v, 5, "emerald", 3, "", 0, "golden_carrot", 3, 12, 30, 0.05, ExplorerMapTarget.None);
                push_offer(v, 5, "emerald", 4, "", 0, "glistering_melon_slice", 3, 12, 30, 0.05, ExplorerMapTarget.None);
            }
        },
        Fisherman => {
            if tier == 1 {
                push_offer(v, 1, "string", 20, "", 0, "emerald", 1, 16, 2, 0.05, ExplorerMapTarget.None);
                push_offer(v, 1, "emerald", 3, "", 0, "cod_bucket", 1, 16, 1, 0.05, ExplorerMapTarget.None);
            } else if tier == 2 {
                push_offer(v, 2, "cod", 15, "", 0, "emerald", 1, 16, 10, 0.05, ExplorerMapTarget.None);
                push_offer(v, 2, "emerald", 2, "", 0, "campfire", 1, 12, 5, 0.05, ExplorerMapTarget.None);
            } else if tier == 3 {
                push_offer(v, 3, "salmon", 13, "", 0, "emerald", 1, 16, 20, 0.05, ExplorerMapTarget.None);
                push_offer(v, 3, "emerald", 8, "", 0, "fishing_rod", 1, 3, 10, 0.2, ExplorerMapTarget.None);
            } else if tier == 4 {
                push_offer(v, 4, "tropical_fish", 6, "", 0, "emerald", 1, 12, 30, 0.05, ExplorerMapTarget.None);
                push_offer(v, 4, "emerald", 1, "", 0, "cooked_salmon", 6, 16, 15, 0.05, ExplorerMapTarget.None);
            } else if tier == 5 {
                push_offer(v, 5, "pufferfish", 4, "", 0, "emerald", 1, 12, 30, 0.05, ExplorerMapTarget.None);
                push_offer(v, 5, "oak_boat", 1, "", 0, "emerald", 1, 12, 30, 0.05, ExplorerMapTarget.None);
            }
        },
        Fletcher => {
            if tier == 1 {
                push_offer(v, 1, "stick", 32, "", 0, "emerald", 1, 16, 2, 0.05, ExplorerMapTarget.None);
                push_offer(v, 1, "emerald", 1, "", 0, "arrow", 16, 12, 1, 0.05, ExplorerMapTarget.None);
            } else if tier == 2 {
                push_offer(v, 2, "flint", 26, "", 0, "emerald", 1, 12, 10, 0.05, ExplorerMapTarget.None);
                push_offer(v, 2, "emerald", 2, "", 0, "bow", 1, 12, 5, 0.05, ExplorerMapTarget.None);
            } else if tier == 3 {
                push_offer(v, 3, "string", 14, "", 0, "emerald", 1, 16, 20, 0.05, ExplorerMapTarget.None);
                push_offer(v, 3, "emerald", 3, "", 0, "crossbow", 1, 12, 10, 0.05, ExplorerMapTarget.None);
            } else if tier == 4 {
                push_offer(v, 4, "feather", 24, "", 0, "emerald", 1, 16, 30, 0.05, ExplorerMapTarget.None);
                push_offer(v, 4, "emerald", 7, "", 0, "bow", 1, 3, 15, 0.2, ExplorerMapTarget.None);
            } else if tier == 5 {
                push_offer(v, 5, "tripwire_hook", 8, "", 0, "emerald", 1, 12, 30, 0.05, ExplorerMapTarget.None);
                push_offer(v, 5, "emerald", 2, "arrow", 5, "tipped_arrow", 5, 12, 30, 0.05, ExplorerMapTarget.None);
            }
        },
        Leatherworker => {
            if tier == 1 {
                push_offer(v, 1, "leather", 6, "", 0, "emerald", 1, 16, 2, 0.05, ExplorerMapTarget.None);
                push_offer(v, 1, "emerald", 7, "", 0, "leather_chestplate", 1, 12, 1, 0.2, ExplorerMapTarget.None);
            } else if tier == 2 {
                push_offer(v, 2, "flint", 26, "", 0, "emerald", 1, 12, 10, 0.05, ExplorerMapTarget.None);
                push_offer(v, 2, "emerald", 5, "", 0, "leather_helmet", 1, 12, 5, 0.2, ExplorerMapTarget.None);
            } else if tier == 3 {
                push_offer(v, 3, "rabbit_hide", 9, "", 0, "emerald", 1, 12, 20, 0.05, ExplorerMapTarget.None);
                push_offer(v, 3, "emerald", 7, "", 0, "leather_chestplate", 1, 12, 10, 0.2, ExplorerMapTarget.None);
            } else if tier == 4 {
                push_offer(v, 4, "turtle_scute", 4, "", 0, "emerald", 1, 12, 30, 0.05, ExplorerMapTarget.None);
                push_offer(v, 4, "emerald", 6, "", 0, "leather_horse_armor", 1, 12, 15, 0.2, ExplorerMapTarget.None);
            } else if tier == 5 {
                push_offer(v, 5, "emerald", 6, "", 0, "saddle", 1, 12, 30, 0.2, ExplorerMapTarget.None);
                push_offer(v, 5, "emerald", 5, "", 0, "leather_helmet", 1, 12, 30, 0.2, ExplorerMapTarget.None);
            }
        },
        Librarian => {
            if tier == 1 {
                push_offer(v, 1, "paper", 24, "", 0, "emerald", 1, 16, 2, 0.05, ExplorerMapTarget.None);
                push_offer(v, 1, "emerald", 9, "", 0, "bookshelf", 1, 12, 1, 0.05, ExplorerMapTarget.None);
            } else if tier == 2 {
                push_offer(v, 2, "book", 4, "", 0, "emerald", 1, 12, 10, 0.05, ExplorerMapTarget.None);
                push_offer(v, 2, "emerald", 1, "", 0, "lantern", 1, 12, 5, 0.05, ExplorerMapTarget.None);
            } else if tier == 3 {
                push_offer(v, 3, "ink_sac", 5, "", 0, "emerald", 1, 12, 20, 0.05, ExplorerMapTarget.None);
                push_offer(v, 3, "emerald", 1, "", 0, "glass", 4, 12, 10, 0.05, ExplorerMapTarget.None);
            } else if tier == 4 {
                push_offer(v, 4, "writable_book", 2, "", 0, "emerald", 1, 12, 30, 0.05, ExplorerMapTarget.None);
                push_offer(v, 4, "emerald", 5, "", 0, "clock", 1, 12, 15, 0.05, ExplorerMapTarget.None);
            } else if tier == 5 {
                push_offer(v, 5, "emerald", 20, "", 0, "name_tag", 1, 12, 30, 0.05, ExplorerMapTarget.None);
                push_offer(v, 5, "emerald", 16, "book", 1, "enchanted_book", 1, 12, 30, 0.2, ExplorerMapTarget.None);
            }
        },
        Mason => {
            if tier == 1 {
                push_offer(v, 1, "clay_ball", 10, "", 0, "emerald", 1, 16, 2, 0.05, ExplorerMapTarget.None);
                push_offer(v, 1, "emerald", 1, "", 0, "brick", 10, 16, 1, 0.05, ExplorerMapTarget.None);
            } else if tier == 2 {
                push_offer(v, 2, "stone", 20, "", 0, "emerald", 1, 16, 10, 0.05, ExplorerMapTarget.None);
                push_offer(v, 2, "emerald", 1, "", 0, "chiseled_stone_bricks", 4, 16, 5, 0.05, ExplorerMapTarget.None);
            } else if tier == 3 {
                push_offer(v, 3, "granite", 16, "", 0, "emerald", 1, 16, 20, 0.05, ExplorerMapTarget.None);
                push_offer(v, 3, "emerald", 1, "", 0, "dripstone_block", 4, 16, 10, 0.05, ExplorerMapTarget.None);
            } else if tier == 4 {
                push_offer(v, 4, "quartz", 12, "", 0, "emerald", 1, 12, 30, 0.05, ExplorerMapTarget.None);
                push_offer(v, 4, "emerald", 1, "", 0, "terracotta", 1, 12, 15, 0.05, ExplorerMapTarget.None);
            } else if tier == 5 {
                push_offer(v, 5, "emerald", 1, "", 0, "quartz_pillar", 1, 12, 30, 0.05, ExplorerMapTarget.None);
                push_offer(v, 5, "emerald", 1, "", 0, "quartz_block", 1, 12, 30, 0.05, ExplorerMapTarget.None);
            }
        },
        Shepherd => {
            if tier == 1 {
                push_offer(v, 1, "white_wool", 18, "", 0, "emerald", 1, 16, 2, 0.05, ExplorerMapTarget.None);
                push_offer(v, 1, "emerald", 2, "", 0, "shears", 1, 12, 1, 0.05, ExplorerMapTarget.None);
            } else if tier == 2 {
                push_offer(v, 2, "white_dye", 12, "", 0, "emerald", 1, 16, 10, 0.05, ExplorerMapTarget.None);
                push_offer(v, 2, "emerald", 1, "", 0, "white_wool", 1, 16, 5, 0.05, ExplorerMapTarget.None);
            } else if tier == 3 {
                push_offer(v, 3, "yellow_dye", 12, "", 0, "emerald", 1, 16, 20, 0.05, ExplorerMapTarget.None);
                push_offer(v, 3, "emerald", 3, "", 0, "white_bed", 1, 12, 10, 0.05, ExplorerMapTarget.None);
            } else if tier == 4 {
                push_offer(v, 4, "red_dye", 12, "", 0, "emerald", 1, 16, 30, 0.05, ExplorerMapTarget.None);
                push_offer(v, 4, "emerald", 3, "", 0, "white_banner", 1, 12, 15, 0.05, ExplorerMapTarget.None);
            } else if tier == 5 {
                push_offer(v, 5, "emerald", 2, "", 0, "painting", 3, 12, 30, 0.05, ExplorerMapTarget.None);
                push_offer(v, 5, "emerald", 1, "", 0, "white_carpet", 4, 16, 30, 0.05, ExplorerMapTarget.None);
            }
        },
        Toolsmith => {
            if tier == 1 {
                push_offer(v, 1, "coal", 15, "", 0, "emerald", 1, 16, 2, 0.05, ExplorerMapTarget.None);
                push_offer(v, 1, "emerald", 1, "", 0, "stone_pickaxe", 1, 12, 1, 0.2, ExplorerMapTarget.None);
            } else if tier == 2 {
                push_offer(v, 2, "iron_ingot", 4, "", 0, "emerald", 1, 12, 10, 0.05, ExplorerMapTarget.None);
                push_offer(v, 2, "emerald", 36, "", 0, "bell", 1, 12, 5, 0.2, ExplorerMapTarget.None);
            } else if tier == 3 {
                push_offer(v, 3, "flint", 30, "", 0, "emerald", 1, 12, 20, 0.05, ExplorerMapTarget.None);
                push_offer(v, 3, "emerald", 4, "", 0, "diamond_hoe", 1, 3, 10, 0.2, ExplorerMapTarget.None);
            } else if tier == 4 {
                push_offer(v, 4, "diamond", 1, "", 0, "emerald", 1, 12, 30, 0.05, ExplorerMapTarget.None);
                push_offer(v, 4, "emerald", 12, "", 0, "diamond_axe", 1, 3, 15, 0.2, ExplorerMapTarget.None);
            } else if tier == 5 {
                push_offer(v, 5, "emerald", 13, "", 0, "diamond_pickaxe", 1, 3, 30, 0.2, ExplorerMapTarget.None);
                push_offer(v, 5, "emerald", 11, "", 0, "diamond_shovel", 1, 3, 30, 0.2, ExplorerMapTarget.None);
            }
        },
        Weaponsmith => {
            if tier == 1 {
                push_offer(v, 1, "coal", 15, "", 0, "emerald", 1, 16, 2, 0.05, ExplorerMapTarget.None);
                push_offer(v, 1, "emerald", 3, "", 0, "iron_axe", 1, 12, 1, 0.2, ExplorerMapTarget.None);
            } else if tier == 2 {
                push_offer(v, 2, "iron_ingot", 4, "", 0, "emerald", 1, 12, 10, 0.05, ExplorerMapTarget.None);
                push_offer(v, 2, "emerald", 36, "", 0, "bell", 1, 12, 5, 0.2, ExplorerMapTarget.None);
            } else if tier == 3 {
                push_offer(v, 3, "flint", 24, "", 0, "emerald", 1, 12, 20, 0.05, ExplorerMapTarget.None);
                push_offer(v, 3, "emerald", 7, "", 0, "iron_sword", 1, 3, 10, 0.2, ExplorerMapTarget.None);
            } else if tier == 4 {
                push_offer(v, 4, "diamond", 1, "", 0, "emerald", 1, 12, 30, 0.05, ExplorerMapTarget.None);
                push_offer(v, 4, "emerald", 12, "", 0, "diamond_axe", 1, 3, 15, 0.2, ExplorerMapTarget.None);
            } else if tier == 5 {
                push_offer(v, 5, "emerald", 13, "", 0, "diamond_sword", 1, 3, 30, 0.2, ExplorerMapTarget.None);
                push_offer(v, 5, "emerald", 17, "", 0, "diamond_axe", 1, 3, 30, 0.2, ExplorerMapTarget.None);
            }
        },
        _ => {},
    }
}
