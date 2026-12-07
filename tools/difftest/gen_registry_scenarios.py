#!/usr/bin/env python3
"""
Generate thematic difftest scenarios covering 100% of MC 26.3 block and item registries.

Reads `.cache/mc-26.3/generated/reports/registries.json` directly (zero hand-typed
entry tables) and emits `tools/difftest/scenarios/registry_blocks_items.json` in a
format compatible with `tools/difftest/difftest.py` and `tools/difftest/coverage_report.py`.

Usage:
  python tools/difftest/gen_registry_scenarios.py
  python tools/difftest/gen_registry_scenarios.py --dry-run
  python tools/difftest/gen_registry_scenarios.py --out tools/difftest/scenarios/registry_blocks_items.json --batch-size 64
"""
from __future__ import annotations

import argparse
import json
import os
import sys
from collections import defaultdict
from typing import Any


DEFAULT_REPORTS_DIR = os.path.join(".cache", "mc-26.3", "generated", "reports")
DEFAULT_OUT_PATH = os.path.join("tools", "difftest", "scenarios", "registry_blocks_items.json")
DEFAULT_BATCH_SIZE = 64
DEFAULT_SEED = 12345

# Programmatic keyword-based thematic classification rules (ordered by specificity).
BLOCK_THEME_RULES: list[tuple[str, tuple[str, ...]]] = [
    (
        "redstone_and_mechanisms",
        (
            "redstone",
            "piston",
            "repeater",
            "comparator",
            "observer",
            "dispenser",
            "dropper",
            "hopper",
            "lever",
            "button",
            "pressure_plate",
            "rail",
            "tnt",
            "tripwire",
            "sculk",
            "target",
            "daylight_detector",
            "lectern",
            "note_block",
            "jukebox",
            "crafter",
            "bell",
            "lightning_rod",
            "calibrated",
            "copper_bulb",
        ),
    ),
    (
        "containers_and_workstations",
        (
            "chest",
            "barrel",
            "shulker_box",
            "furnace",
            "smoker",
            "anvil",
            "crafting_table",
            "enchanting_table",
            "brewing_stand",
            "cauldron",
            "loom",
            "cartography_table",
            "fletching_table",
            "smithing_table",
            "stonecutter",
            "grindstone",
            "composter",
            "beehive",
            "bee_nest",
            "bookshelf",
            "decorated_pot",
            "beacon",
            "conduit",
            "lodestone",
            "respawn_anchor",
            "shelf",
            "vault",
        ),
    ),
    (
        "colors_wool_concrete_glass",
        (
            "wool",
            "carpet",
            "concrete",
            "terracotta",
            "glass",
            "candle",
            "banner",
            "bed",
            "cushion",
        ),
    ),
    (
        "woods_foliage_and_plants",
        (
            "oak",
            "spruce",
            "birch",
            "jungle",
            "acacia",
            "mangrove",
            "cherry",
            "bamboo",
            "crimson",
            "warped",
            "poplar",
            "leaves",
            "sapling",
            "log",
            "planks",
            "wood",
            "stem",
            "hyphae",
            "sign",
            "door",
            "trapdoor",
            "fence",
            "azalea",
            "moss",
            "vine",
            "lily",
            "dripleaf",
            "roots",
            "bush",
            "flower",
            "tulip",
            "orchid",
            "dandelion",
            "poppy",
            "allium",
            "bluet",
            "daisy",
            "cornflower",
            "rose",
            "peony",
            "lilac",
            "sunflower",
            "fern",
            "grass",
            "cactus",
            "sugar_cane",
            "kelp",
            "seagrass",
            "coral",
            "mushroom",
            "fungus",
            "sprouts",
            "petals",
            "eyeblossom",
            "leaf_litter",
            "resin",
            "wheat",
            "carrots",
            "potatoes",
            "beetroots",
            "melon",
            "pumpkin",
            "cocoa",
            "berry",
            "pitcher",
            "chorus",
        ),
    ),
    (
        "stones_ores_and_minerals",
        (
            "stone",
            "granite",
            "diorite",
            "andesite",
            "deepslate",
            "tuff",
            "calcite",
            "dripstone",
            "basalt",
            "blackstone",
            "netherrack",
            "nether_brick",
            "purpur",
            "prismarine",
            "sandstone",
            "mud",
            "brick",
            "ore",
            "coal",
            "iron",
            "gold",
            "diamond",
            "emerald",
            "lapis",
            "copper",
            "quartz",
            "amethyst",
            "ancient_debris",
            "netherite",
            "raw_",
            "obsidian",
            "bedrock",
            "gravel",
            "sand",
            "clay",
            "dirt",
            "podzol",
            "mycelium",
            "farmland",
            "snow",
            "ice",
            "magma",
            "soul_",
            "glowstone",
            "sea_lantern",
            "sponge",
            "bone_block",
            "slime_block",
            "honey_block",
            "hay_block",
        ),
    ),
]

ITEM_THEME_RULES: list[tuple[str, tuple[str, ...]]] = [
    (
        "spawn_eggs_and_buckets",
        (
            "_spawn_egg",
            "_bucket",
            "bucket",
        ),
    ),
    (
        "tools_weapons_and_armor",
        (
            "_sword",
            "_pickaxe",
            "_axe",
            "_shovel",
            "_hoe",
            "_spear",
            "bow",
            "trident",
            "mace",
            "shield",
            "_helmet",
            "_chestplate",
            "_leggings",
            "_boots",
            "elytra",
            "_armor",
            "_harness",
            "fishing_rod",
            "flint_and_steel",
            "shears",
            "brush",
            "spyglass",
            "compass",
            "clock",
            "bundle",
            "goat_horn",
            "arrow",
            "firework",
            "totem_of_undying",
        ),
    ),
    (
        "food_potions_and_consumables",
        (
            "apple",
            "bread",
            "beef",
            "porkchop",
            "mutton",
            "chicken",
            "rabbit",
            "cod",
            "salmon",
            "tropical_fish",
            "pufferfish",
            "potato",
            "carrot",
            "beetroot",
            "melon_slice",
            "berries",
            "chorus_fruit",
            "cookie",
            "cake",
            "pie",
            "stew",
            "soup",
            "honey_bottle",
            "dried_kelp",
            "rotten_flesh",
            "spider_eye",
            "potion",
            "ominous_bottle",
            "experience_bottle",
            "egg",
        ),
    ),
    (
        "dyes_records_sherds_and_trims",
        (
            "_dye",
            "music_disc_",
            "pottery_sherd",
            "smithing_template",
            "banner_pattern",
            "book",
            "map",
            "paper",
            "painting",
            "item_frame",
            "armor_stand",
            "_boat",
            "_raft",
            "minecart",
            "saddle",
            "lead",
            "name_tag",
        ),
    ),
    (
        "materials_and_ingredients",
        (
            "_ingot",
            "_nugget",
            "_shard",
            "diamond",
            "emerald",
            "coal",
            "charcoal",
            "quartz",
            "lapis",
            "prismarine",
            "glowstone_dust",
            "gunpowder",
            "sugar",
            "blaze_",
            "breeze_",
            "slime_ball",
            "magma_cream",
            "ender_pearl",
            "ender_eye",
            "ghast_tear",
            "phantom_membrane",
            "shulker_shell",
            "disc_fragment",
            "heart_of_the_sea",
            "nautilus_shell",
            "nether_star",
            "dragon_breath",
            "feather",
            "leather",
            "scute",
            "honeycomb",
            "string",
            "stick",
            "bone",
            "flint",
            "clay_ball",
            "snowball",
            "wind_charge",
            "fire_charge",
            "resin_clump",
            "resin_brick",
            "seeds",
        ),
    ),
]


def classify_entry(entry_id: str, rules: list[tuple[str, tuple[str, ...]]], fallback: str) -> str:
    short = entry_id.split(":", 1)[-1]
    for theme, keywords in rules:
        if any(kw in short for kw in keywords):
            return theme
    return fallback


def chunk_list(items: list[str], batch_size: int) -> list[list[str]]:
    if batch_size <= 0:
        return [items] if items else []
    return [items[i : i + batch_size] for i in range(0, len(items), batch_size)]


def load_registry_entries(reports_dir: str) -> tuple[list[str], list[str]]:
    reg_path = os.path.join(reports_dir, "registries.json")
    with open(reg_path, "r", encoding="utf-8") as f:
        reg_json = json.load(f)
    blocks = sorted(reg_json.get("minecraft:block", {}).get("entries", {}).keys())
    items = sorted(reg_json.get("minecraft:item", {}).get("entries", {}).keys())
    return blocks, items


def build_scenarios(
    blocks: list[str],
    items: list[str],
    batch_size: int = DEFAULT_BATCH_SIZE,
    seed: int = DEFAULT_SEED,
) -> tuple[list[dict[str, Any]], dict[str, Any]]:
    scenarios: list[dict[str, Any]] = []
    block_buckets: dict[str, list[str]] = defaultdict(list)
    item_buckets: dict[str, list[str]] = defaultdict(list)

    for bid in blocks:
        theme = classify_entry(bid, BLOCK_THEME_RULES, "fluids_utility_and_misc")
        block_buckets[theme].append(bid)

    for iid in items:
        theme = classify_entry(iid, ITEM_THEME_RULES, "block_items_and_misc")
        item_buckets[theme].append(iid)

    block_scenario_count = 0
    for theme in sorted(block_buckets.keys()):
        batches = chunk_list(block_buckets[theme], batch_size)
        for batch_idx, batch in enumerate(batches, start=1):
            name = (
                f"registry_blocks_{theme}"
                if len(batches) == 1
                else f"registry_blocks_{theme}_{batch_idx:02d}"
            )
            steps: list[dict[str, Any]] = []
            max_y = 64
            for idx, bid in enumerate(batch):
                x = 10 + (idx % 16)
                y = 64 + (idx // 16)
                if y > max_y:
                    max_y = y
                z = 10
                steps.append({"action": "command", "cmd": f"setblock {x} {y} {z} {bid}"})
            steps.append({"action": "wait", "seconds": 0.1})
            # Teardown: clear placed blocks, gravity-fallen blocks, and floor spills (matches commit 6ef2964).
            teardown_top_y = max(72, max_y + 5)
            steps.append({"action": "command", "cmd": f"fill 9 64 9 26 {teardown_top_y} 11 minecraft:air"})
            steps.append({"action": "command", "cmd": "fill 9 -59 9 26 63 11 minecraft:air"})
            steps.append({"action": "command", "cmd": "fill 2 -60 2 33 -60 18 minecraft:air"})
            scenarios.append(
                {
                    "name": name,
                    "area": "15_registries_blocks",
                    "seed": seed,
                    "steps": steps,
                    "expect": {"logged_in": True},
                }
            )
            block_scenario_count += 1

    item_scenario_count = 0
    for theme in sorted(item_buckets.keys()):
        batches = chunk_list(item_buckets[theme], batch_size)
        for batch_idx, batch in enumerate(batches, start=1):
            name = (
                f"registry_items_{theme}"
                if len(batches) == 1
                else f"registry_items_{theme}_{batch_idx:02d}"
            )
            steps = [{"action": "command", "cmd": f"give @s {iid} 1"} for iid in batch]
            steps.append({"action": "wait", "seconds": 0.1})
            scenarios.append(
                {
                    "name": name,
                    "area": "15_registries_items",
                    "seed": seed,
                    "steps": steps,
                    "expect": {"logged_in": True},
                }
            )
            item_scenario_count += 1

    stats = {
        "blocks_total": len(blocks),
        "items_total": len(items),
        "block_scenarios": block_scenario_count,
        "item_scenarios": item_scenario_count,
        "total_scenarios": len(scenarios),
        "block_themes": {k: len(v) for k, v in sorted(block_buckets.items())},
        "item_themes": {k: len(v) for k, v in sorted(item_buckets.items())},
    }
    return scenarios, stats


def main(argv: list[str] | None = None) -> int:
    ap = argparse.ArgumentParser(
        description="Generate 100% MC 26.3 block & item registry difftest scenarios."
    )
    ap.add_argument(
        "--reports-dir",
        default=DEFAULT_REPORTS_DIR,
        help="Path to MC 26.3 generated/reports directory",
    )
    ap.add_argument(
        "--out",
        default=DEFAULT_OUT_PATH,
        help="Output JSON scenario file path",
    )
    ap.add_argument(
        "--batch-size",
        type=int,
        default=DEFAULT_BATCH_SIZE,
        help="Maximum registry entries per thematic scenario batch",
    )
    ap.add_argument(
        "--seed",
        type=int,
        default=DEFAULT_SEED,
        help="World seed recorded in generated scenarios",
    )
    ap.add_argument(
        "--dry-run",
        action="store_true",
        help="Compute scenarios and print summary without writing to disk",
    )
    ap.add_argument(
        "--check",
        action="store_true",
        help="Verify existing output file matches generated scenarios (exit 1 on drift)",
    )
    args = ap.parse_args(argv)

    blocks, items = load_registry_entries(args.reports_dir)
    scenarios, stats = build_scenarios(
        blocks=blocks,
        items=items,
        batch_size=args.batch_size,
        seed=args.seed,
    )

    if args.check:
        if not os.path.exists(args.out):
            print(f"DRIFT: {args.out} does not exist.", file=sys.stderr)
            return 1
        with open(args.out, "r", encoding="utf-8") as f:
            existing = json.load(f)
        if existing != scenarios:
            print(
                f"DRIFT: {args.out} differs from generated scenarios "
                f"(existing={len(existing)}, generated={len(scenarios)}).",
                file=sys.stderr,
            )
            return 1
        print(
            f"IN SYNC: {args.out} matches {stats['total_scenarios']} scenarios "
            f"({stats['blocks_total']} blocks, {stats['items_total']} items)."
        )
        return 0

    if not args.dry_run:
        os.makedirs(os.path.dirname(os.path.abspath(args.out)), exist_ok=True)
        with open(args.out, "w", encoding="utf-8", newline="\n") as f:
            json.dump(scenarios, f, indent=2)
            f.write("\n")

    mode = "DRY RUN" if args.dry_run else f"Wrote {args.out}"
    print(
        f"{mode}: {stats['total_scenarios']} scenarios "
        f"({stats['block_scenarios']} block batches covering {stats['blocks_total']} blocks, "
        f"{stats['item_scenarios']} item batches covering {stats['items_total']} items)."
    )
    return 0


if __name__ == "__main__":
    sys.exit(main())
