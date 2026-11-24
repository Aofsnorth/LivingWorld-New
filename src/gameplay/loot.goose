// Vanilla block & mob loot table evaluator (Silk Touch, Fortune, Looting).
namespace loot;

import std;
import gameplay.blocks;
import gameplay.item;

struct LootDrop {
    stack: item::ItemStack,
    xp:    i32 = 0,
}

fn eval_block_loot(block_id: u16, silk_touch: bool, fortune_level: i32, r: rng&) -> LootDrop {
    if block_id == blocks::AIR || block_id == blocks::BEDROCK {
        return LootDrop { stack: item::empty_stack(), xp: 0 };
    }
    let bonus: u8 = if fortune_level > 0 {
        let roll = r.rand_int(fortune_level + 2) as i32 - 1;
        if roll > 0 { roll as u8 } else { 0 }
    } else { 0 };

    return match block_id {
        blocks::STONE => LootDrop {
            stack: item::ItemStack { item_id: if silk_touch { item::ITEM_STONE } else { item::ITEM_COBBLESTONE }, count: 1 },
            xp:    0,
        },
        blocks::GRASS_BLOCK => LootDrop {
            stack: item::ItemStack { item_id: if silk_touch { item::ITEM_GRASS_BLOCK } else { item::ITEM_DIRT }, count: 1 },
            xp:    0,
        },
        blocks::DIRT => LootDrop { stack: item::ItemStack { item_id: item::ITEM_DIRT, count: 1 }, xp: 0 },
        blocks::COBBLESTONE => LootDrop { stack: item::ItemStack { item_id: item::ITEM_COBBLESTONE, count: 1 }, xp: 0 },
        blocks::OAK_PLANKS => LootDrop { stack: item::ItemStack { item_id: item::ITEM_OAK_PLANKS, count: 1 }, xp: 0 },
        blocks::SAND => LootDrop { stack: item::ItemStack { item_id: item::ITEM_SAND, count: 1 }, xp: 0 },
        blocks::GRAVEL => LootDrop { stack: item::ItemStack { item_id: item::ITEM_GRAVEL, count: 1 }, xp: 0 },
        blocks::OAK_LOG => LootDrop { stack: item::ItemStack { item_id: item::ITEM_OAK_LOG, count: 1 }, xp: 0 },
        blocks::GLASS => LootDrop {
            stack: if silk_touch { item::ItemStack { item_id: item::ITEM_GLASS, count: 1 } } else { item::empty_stack() },
            xp:    0,
        },
        blocks::COAL_ORE => LootDrop {
            stack: item::ItemStack { item_id: item::ITEM_COAL, count: 1 + bonus },
            xp:    if silk_touch { 0 } else { r.rand_int(3) as i32 },
        },
        blocks::IRON_ORE => LootDrop {
            stack: item::ItemStack { item_id: item::ITEM_RAW_IRON, count: 1 + bonus },
            xp:    0,
        },
        blocks::GOLD_ORE => LootDrop {
            stack: item::ItemStack { item_id: item::ITEM_RAW_GOLD, count: 1 + bonus },
            xp:    0,
        },
        blocks::DIAMOND_ORE => LootDrop {
            stack: item::ItemStack { item_id: item::ITEM_DIAMOND, count: 1 + bonus },
            xp:    if silk_touch { 0 } else { 3 + r.rand_int(5) as i32 },
        },
        blocks::TORCH => LootDrop { stack: item::ItemStack { item_id: item::ITEM_TORCH, count: 1 }, xp: 0 },
        _ => LootDrop { stack: item::empty_stack(), xp: 0 },
    };
}

// Mob death loot table indexed by mob::kind_to_id (0=Cow..17=Piglin).
fn eval_mob_loot(kind_id: u8, r: rng&) -> LootDrop {
    return match kind_id {
        0 => LootDrop { stack: item::ItemStack { item_id: item::ITEM_COOKED_BEEF, count: (1 + r.rand_int(3)) as u8 }, xp: 2 },
        1 => LootDrop { stack: item::ItemStack { item_id: item::ITEM_COOKED_BEEF, count: (1 + r.rand_int(2)) as u8 }, xp: 2 },
        2 => LootDrop { stack: item::ItemStack { item_id: item::ITEM_COOKED_BEEF, count: 1 }, xp: 2 },
        6 => LootDrop { stack: item::ItemStack { item_id: item::ITEM_APPLE, count: 1 }, xp: 2 },
        3 => LootDrop { stack: item::ItemStack { item_id: item::ITEM_COAL, count: (1 + r.rand_int(2)) as u8 }, xp: 5 },
        4 => LootDrop { stack: item::ItemStack { item_id: item::ITEM_COAL, count: 1 }, xp: 5 },
        5 => LootDrop { stack: item::ItemStack { item_id: item::ITEM_COAL, count: (1 + r.rand_int(2)) as u8 }, xp: 5 },
        9 => LootDrop { stack: item::ItemStack { item_id: item::ITEM_RAW_IRON, count: (3 + r.rand_int(3)) as u8 }, xp: 0 },
        13 => LootDrop { stack: item::ItemStack { item_id: item::ITEM_DIAMOND, count: 1 }, xp: 5 },
        15 => LootDrop { stack: item::ItemStack { item_id: item::ITEM_RAW_GOLD, count: 1 }, xp: 10 },
        17 => LootDrop { stack: item::ItemStack { item_id: item::ITEM_RAW_GOLD, count: 1 }, xp: 5 },
        _ => LootDrop { stack: item::empty_stack(), xp: 2 },
    };
}
