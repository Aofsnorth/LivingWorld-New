// Registry verification suite for canonical 26.3 / Bedrock 2225 registries & SteelMC bridge.
namespace test_registries;

import std;
import lw.gameplay.blocks;
import lw.gameplay.item;
import lw.gameplay.loot;
import lw.protocol.blockconv;
import lw.protocol.codec;
import lw.protocol.java_packets;
import lw.protocol.java_registries;

fn run_all() {
    test_block_registry_35723();
    test_item_registry_1658();
    test_java_26_3_synced_registries_and_tags();
    test_loot_tables_and_mobs();
    test_bedrock_2225_assets_and_luts();
    test_steelmc_native_bridge();
    print("[PASS] test_registries (all canonical 26.3 / Bedrock 2225 / SteelMC checks passed)");
}

fn test_block_registry_35723() {
    assert(blocks::state_count() == 35723);
    assert(blocks::name_count() == 1286);

    // Air, cave_air, void_air
    assert(blocks::AIR == 0);
    assert(blocks::cave_air_id() == blocks::CAVE_AIR && blocks::CAVE_AIR == 18650);
    assert(blocks::void_air_id() == blocks::VOID_AIR && blocks::VOID_AIR == 18649);
    assert(blocks::is_air_like(blocks::AIR));
    assert(blocks::is_air_like(blocks::CAVE_AIR));
    assert(blocks::is_air_like(blocks::VOID_AIR));
    assert(blocks::light_opacity(blocks::CAVE_AIR) == 0 && !blocks::is_solid(blocks::CAVE_AIR));
    assert(blocks::light_opacity(blocks::VOID_AIR) == 0 && !blocks::is_solid(blocks::VOID_AIR));

    // Core terrain, fluids, seagrass, torch, flowers
    assert(blocks::is_solid(blocks::STONE) && blocks::light_opacity(blocks::STONE) == 15);
    assert(blocks::is_solid(blocks::GRASS_BLOCK) && blocks::light_opacity(blocks::GRASS_BLOCK) == 15);
    assert(blocks::is_fluid(blocks::WATER) && blocks::is_water(blocks::WATER) && blocks::is_liquid(blocks::WATER));
    assert(!blocks::is_waterlogged(blocks::WATER) && blocks::is_replaceable(blocks::WATER) && blocks::is_fall_reset(blocks::WATER));
    assert(blocks::is_fluid(blocks::SEAGRASS) && blocks::is_water(blocks::SEAGRASS) && blocks::is_waterlogged(blocks::SEAGRASS));
    assert(!blocks::is_liquid(blocks::SEAGRASS) && blocks::light_opacity(blocks::SEAGRASS) == 1 && !blocks::is_solid(blocks::SEAGRASS));
    assert(blocks::light_emission(blocks::TORCH) == 14 && blocks::light_opacity(blocks::TORCH) == 0 && !blocks::is_solid(blocks::TORCH));

    let dandelion = blocks::id_by_name("minecraft:dandelion");
    assert(dandelion > 0 && blocks::light_opacity(dandelion) == 0 && !blocks::is_solid(dandelion) && blocks::hardness(dandelion) == 0.0);
    let poppy = blocks::id_by_name("poppy");
    assert(poppy > 0 && blocks::light_opacity(poppy) == 0 && !blocks::is_solid(poppy));
    let ladder = blocks::id_by_name("ladder");
    assert(ladder > 0 && blocks::is_climbable(ladder) && blocks::is_fall_reset(ladder) && !blocks::is_solid(ladder));
    assert(blocks::is_leaves(blocks::OAK_LEAVES) && blocks::light_opacity(blocks::OAK_LEAVES) == 1);

    // ICR-S3-BP8-01: moving_piston (12 states: 3801..3812) and piston_head (24 states: 2385..2408)
    // must be light-transparent (opacity == 0) and non-redstone-conducting.
    let moving_piston = blocks::id_by_name("minecraft:moving_piston");
    let piston_head = blocks::id_by_name("minecraft:piston_head");
    assert(moving_piston >= 3801 && moving_piston <= 3812 && blocks::light_opacity(moving_piston) == 0 && !blocks::is_redstone_solid(moving_piston));
    assert(piston_head >= 2385 && piston_head <= 2408 && blocks::light_opacity(piston_head) == 0 && !blocks::is_redstone_solid(piston_head));
    var mp_name: u8[>..] = [];
    for sid in 3801..3813 {
        mp_name.clear();
        blocks::append_name(sid as u16, mp_name);
        assert(mp_name == "minecraft:moving_piston");
        assert(blocks::light_opacity(sid as u16) == 0);
        assert(!blocks::is_redstone_solid(sid as u16));
    }
    var ph_name: u8[>..] = [];
    for sid in 2385..2409 {
        ph_name.clear();
        blocks::append_name(sid as u16, ph_name);
        assert(ph_name == "minecraft:piston_head");
        assert(blocks::light_opacity(sid as u16) == 0);
        assert(!blocks::is_redstone_solid(sid as u16));
    }

    // Fixed swapped FURNACE / FURNACE_LIT & default REDSTONE_WIRE
    assert(blocks::FURNACE == 6884 && blocks::FURNACE_LIT == 6883);
    assert(blocks::id_by_name("minecraft:furnace") == blocks::FURNACE);
    assert(blocks::light_emission(blocks::FURNACE) == 0);
    assert(blocks::light_emission(blocks::FURNACE_LIT) == 13);
    assert(blocks::with_lit(blocks::FURNACE, true) == blocks::FURNACE_LIT);
    assert(blocks::with_lit(blocks::FURNACE_LIT, false) == blocks::FURNACE);
    assert(blocks::REDSTONE_WIRE == 6727 && blocks::id_by_name("redstone_wire") == blocks::REDSTONE_WIRE);
    var rw_state: u8[>..] = [];
    blocks::append_canonical_state(blocks::REDSTONE_WIRE, rw_state);
    assert(rw_state == "minecraft:redstone_wire[east=none,north=none,power=0,south=none,west=none]");

    // Placement state resolution (wall torch, rotated log, top/bottom slabs, double slab merge, directional furnace)
    let wt = blocks::resolve_placement_state("minecraft:torch", 0.0, 0.0, 2, 0.5, 0.5, 0.5);
    var wt_name: u8[>..] = [];
    blocks::append_name(wt, wt_name);
    assert(wt_name == "minecraft:wall_torch" && blocks::light_emission(wt) == 14);

    let log_x = blocks::resolve_placement_state("oak_log", 0.0, 0.0, 4, 0.5, 0.5, 0.5);
    var log_cs: u8[>..] = [];
    blocks::append_canonical_state(log_x, log_cs);
    assert(log_cs == "minecraft:oak_log[axis=x]");

    let slab_bot = blocks::resolve_placement_state("oak_slab", 0.0, 0.0, 1, 0.5, 0.2, 0.5);
    let slab_top = blocks::resolve_placement_state("oak_slab", 0.0, 0.0, 0, 0.5, 0.8, 0.5);
    assert(slab_bot != slab_top && blocks::light_opacity(slab_bot) == 2);
    let merged = blocks::try_merge_double_slab(slab_bot, "oak_slab", 1, 0.5);
    assert(merged > 0 && blocks::light_opacity(merged as u16) == 15);

    let furn_south = blocks::resolve_placement_state("furnace", 180.0, 0.0, 1, 0.5, 0.5, 0.5);
    var furn_cs: u8[>..] = [];
    blocks::append_canonical_state(furn_south, furn_cs);
    assert(furn_cs == "minecraft:furnace[facing=south,lit=false]");

    // Default-state correctness across representative multi-state blocks
    var gs_cs: u8[>..] = [];
    blocks::append_canonical_state(blocks::id_by_name("minecraft:grass_block"), gs_cs);
    assert(gs_cs == "minecraft:grass_block[snowy=false]");
    var ol_cs: u8[>..] = [];
    blocks::append_canonical_state(blocks::id_by_name("minecraft:oak_log"), ol_cs);
    assert(ol_cs == "minecraft:oak_log[axis=y]");
    var os_cs: u8[>..] = [];
    blocks::append_canonical_state(blocks::id_by_name("minecraft:oak_slab"), os_cs);
    assert(os_cs == "minecraft:oak_slab[type=bottom,waterlogged=false]");
    var fd_cs: u8[>..] = [];
    blocks::append_canonical_state(blocks::id_by_name("minecraft:furnace"), fd_cs);
    assert(fd_cs == "minecraft:furnace[facing=north,lit=false]");
    var ch_cs: u8[>..] = [];
    blocks::append_canonical_state(blocks::id_by_name("minecraft:chest"), ch_cs);
    assert(ch_cs == "minecraft:chest[facing=north,type=single,waterlogged=false]");
    var wt_cs: u8[>..] = [];
    blocks::append_canonical_state(blocks::id_by_name("minecraft:water"), wt_cs);
    assert(wt_cs == "minecraft:water[level=0]");
    var lv_cs: u8[>..] = [];
    blocks::append_canonical_state(blocks::id_by_name("minecraft:oak_leaves"), lv_cs);
    assert(lv_cs == "minecraft:oak_leaves[distance=7,persistent=false,waterlogged=false]");

    // Exhaustive 35,723-state name check
    var st_name: u8[>..] = [];
    for sid in 35723 {
        st_name.clear();
        blocks::append_name(sid as u16, st_name);
        assert(st_name.len > 10);
    }

    // Java 26.3 ("Wilderness Bound") block additions
    assert(blocks::id_by_name("minecraft:poplar_log") > 0);
    assert(blocks::id_by_name("minecraft:cinnabar") > 0);
    assert(blocks::id_by_name("minecraft:sulfur") > 0);
    assert(blocks::id_by_name("minecraft:sulfur_spike") > 0);
    assert(blocks::id_by_name("minecraft:straw_bed") > 0);
    assert(blocks::id_by_name("minecraft:golden_dandelion") > 0);
    assert(blocks::id_by_name("minecraft:orange_poplar_leaves") > 0);
    assert(blocks::id_by_name("minecraft:red_poplar_leaves") > 0);
    assert(blocks::id_by_name("minecraft:yellow_poplar_leaves") > 0);

    // Biomes (all 67, including 26.3 dappled_forest at index 8 and sulfur_caves at index 54)
    for bid in 67 {
        var bn: u8[>..] = [];
        blocks::append_biome_name(bid as u8, bn);
        assert(bn.len > 10);
        assert(blocks::biome_id_by_name(bn) == bid);
    }
    assert(blocks::biome_id_by_name("minecraft:badlands") == 0);
    assert(blocks::biome_id_by_name("minecraft:dappled_forest") == 8);
    assert(blocks::biome_id_by_name("minecraft:plains") == 41);
    assert(blocks::biome_id_by_name("minecraft:sulfur_caves") == 54);
    assert(blocks::biome_id_by_name("wooded_badlands") == 66);
    var bname: u8[>..] = [];
    blocks::append_biome_name(41, bname);
    assert(bname == "minecraft:plains");
}

fn test_item_registry_1658() {
    assert(item::count() == 1658);
    assert(item::ITEM_AIR == 0);
    assert(item::ITEM_STONE == 1);
    assert(item::ITEM_GRASS_BLOCK == 54);
    assert(item::ITEM_DIRT == 55);
    assert(item::ITEM_COBBLESTONE == 62);
    assert(item::ITEM_DIAMOND_SWORD == 1050);
    assert(item::ITEM_IRON_INGOT == 1018);
    assert(item::ITEM_GOLD_INGOT == 1022);
    assert(item::ITEM_COOKED_BEEF == 1261);

    assert(item::id_by_name("minecraft:diamond_sword") == 1050);
    assert(item::id_by_name("diamond_sword") == 1050);
    assert(item::id_by_name("grass_block") == 54);
    assert(item::id_by_name("iron_ingot") == 1018);

    let ns = item::id_by_name("netherite_sword");
    assert(ns > 0);
    let nsp = item::props(ns);
    assert(nsp.attack_damage == 8.0 && nsp.max_stack == 1 && nsp.tool_tier == 5);

    let nc = item::id_by_name("netherite_chestplate");
    let ncp = item::props(nc);
    assert(ncp.armor_points == 8.0 && ncp.armor_toughness == 3.0 && item::armor_slot(nc) == 2);

    // 40-food metadata check
    let gc = item::id_by_name("golden_carrot");
    assert(item::is_food(gc) && !item::always_edible(gc) && item::food_points(gc) == 6);
    let ga = item::id_by_name("golden_apple");
    assert(item::is_food(ga) && item::always_edible(ga) && item::food_points(ga) == 4);
    let cf = item::id_by_name("chorus_fruit");
    assert(item::is_food(cf) && item::always_edible(cf));

    // Java 26.3 ("Wilderness Bound") item additions
    assert(item::id_by_name("minecraft:abandoned_camp_map") > 0);
    assert(item::id_by_name("minecraft:poplar_boat") > 0);
    assert(item::id_by_name("minecraft:poplar_log") > 0);
    assert(item::id_by_name("minecraft:cinnabar") > 0);
    assert(item::id_by_name("minecraft:sulfur") > 0);
    assert(item::id_by_name("minecraft:straw_bed") > 0);
    assert(item::id_by_name("minecraft:golden_dandelion") > 0);

    // Block placement linkage
    assert(item::places_block(item::ITEM_STONE) == blocks::STONE);
    assert(item::places_block(item::ITEM_FURNACE) == blocks::FURNACE);
    assert(item::places_block(item::ITEM_REDSTONE) == blocks::REDSTONE_WIRE);
    assert(item::places_block(item::ITEM_DIAMOND_SWORD) == blocks::AIR);
}

fn assert_expected_registry_slot(idx: i32, rname: const u8[:], ecnt: i32) {
    if idx == 0 { assert(rname == "minecraft:worldgen/biome" && ecnt == 67); }
    else if idx == 1 { assert(rname == "minecraft:chat_type" && ecnt == 7); }
    else if idx == 2 { assert(rname == "minecraft:trim_pattern" && ecnt == 18); }
    else if idx == 3 { assert(rname == "minecraft:trim_material" && ecnt == 11); }
    else if idx == 4 { assert(rname == "minecraft:wolf_variant" && ecnt == 9); }
    else if idx == 5 { assert(rname == "minecraft:wolf_sound_variant" && ecnt == 7); }
    else if idx == 6 { assert(rname == "minecraft:pig_variant" && ecnt == 3); }
    else if idx == 7 { assert(rname == "minecraft:pig_sound_variant" && ecnt == 3); }
    else if idx == 8 { assert(rname == "minecraft:frog_variant" && ecnt == 3); }
    else if idx == 9 { assert(rname == "minecraft:cat_variant" && ecnt == 11); }
    else if idx == 10 { assert(rname == "minecraft:cat_sound_variant" && ecnt == 2); }
    else if idx == 11 { assert(rname == "minecraft:cow_sound_variant" && ecnt == 2); }
    else if idx == 12 { assert(rname == "minecraft:cow_variant" && ecnt == 3); }
    else if idx == 13 { assert(rname == "minecraft:chicken_sound_variant" && ecnt == 2); }
    else if idx == 14 { assert(rname == "minecraft:chicken_variant" && ecnt == 3); }
    else if idx == 15 { assert(rname == "minecraft:zombie_nautilus_variant" && ecnt == 2); }
    else if idx == 16 { assert(rname == "minecraft:painting_variant" && ecnt == 51); }
    else if idx == 17 { assert(rname == "minecraft:sulfur_cube_archetype" && ecnt == 12); }
    else if idx == 18 { assert(rname == "minecraft:dimension_type" && ecnt == 4); }
    else if idx == 19 { assert(rname == "minecraft:damage_type" && ecnt == 51); }
    else if idx == 20 { assert(rname == "minecraft:banner_pattern" && ecnt == 43); }
    else if idx == 21 { assert(rname == "minecraft:enchantment" && ecnt == 43); }
    else if idx == 22 { assert(rname == "minecraft:jukebox_song" && ecnt == 22); }
    else if idx == 23 { assert(rname == "minecraft:instrument" && ecnt == 8); }
    else if idx == 24 { assert(rname == "minecraft:test_environment" && ecnt == 1); }
    else if idx == 25 { assert(rname == "minecraft:test_instance" && ecnt == 1); }
    else if idx == 26 { assert(rname == "minecraft:dialog" && ecnt == 3); }
    else if idx == 27 { assert(rname == "minecraft:world_clock" && ecnt == 2); }
    else if idx == 28 { assert(rname == "minecraft:timeline" && ecnt == 4); }
    else if idx == 29 { assert(rname == "minecraft:decorated_pot_pattern" && ecnt == 23); }
    else if idx == 30 { assert(rname == "minecraft:block_transformer" && ecnt == 3); }
    else if idx == 31 { assert(rname == "minecraft:worldgen/block_state_provider" && ecnt == 8); }
    else { assert(false); }
}

fn assert_expected_tag_section(idx: i32, rname: const u8[:], tcnt: i32) {
    if idx == 0 { assert(rname == "minecraft:banner_pattern" && tcnt == 11); }
    else if idx == 1 { assert(rname == "minecraft:block" && tcnt == 300); }
    else if idx == 2 { assert(rname == "minecraft:damage_type" && tcnt == 36); }
    else if idx == 3 { assert(rname == "minecraft:dialog" && tcnt == 2); }
    else if idx == 4 { assert(rname == "minecraft:enchantment" && tcnt == 22); }
    else if idx == 5 { assert(rname == "minecraft:entity_type" && tcnt == 49); }
    else if idx == 6 { assert(rname == "minecraft:fluid" && tcnt == 10); }
    else if idx == 7 { assert(rname == "minecraft:game_event" && tcnt == 5); }
    else if idx == 8 { assert(rname == "minecraft:instrument" && tcnt == 3); }
    else if idx == 9 { assert(rname == "minecraft:item" && tcnt == 236); }
    else if idx == 10 { assert(rname == "minecraft:painting_variant" && tcnt == 1); }
    else if idx == 11 { assert(rname == "minecraft:point_of_interest_type" && tcnt == 3); }
    else if idx == 12 { assert(rname == "minecraft:potion" && tcnt == 5); }
    else if idx == 13 { assert(rname == "minecraft:timeline" && tcnt == 4); }
    else if idx == 14 { assert(rname == "minecraft:worldgen/biome" && tcnt == 86); }
    else { assert(false); }
}

fn test_java_26_3_synced_registries_and_tags() {
    assert(java_registries::REGISTRY_COUNT == 32);
    assert(java_registries::TAG_SECTION_COUNT == 15);

    // Decode all 32 RegistryData (0x07) frames from pre-encoded Java 26.3 wire blob
    var reg_wire: u8[>..] = [];
    java_registries::encode_all_registries(reg_wire);
    assert(reg_wire.len == 10023);

    var pos:           i64 = 0;
    var reg_count:     i32 = 0;
    var total_entries: i32 = 0;
    while pos < reg_wire.len {
        let flen, fn0, fok0 = codec::read_i32(reg_wire, pos);
        assert(fok0 && flen > 0 && pos + fn0 + flen <= reg_wire.len);
        let body = reg_wire[(pos + fn0)..(pos + fn0 + flen)];
        pos += fn0 + flen;

        let pid, fn1, fok1 = codec::read_i32(body, 0);
        assert(fok1 && pid == java_packets::CB_CFG_REGISTRY_DATA);

        let rname, rn, rok = codec::read_string(body, fn1, 32767);
        assert(rok);
        let ecnt, en, eok = codec::read_i32(body, fn1 + rn);
        assert(eok && ecnt > 0);
        assert_expected_registry_slot(reg_count, rname, ecnt);

        var epos = fn1 + rn + en;
        for ei in ecnt {
            let ename, elen, esok = codec::read_string(body, epos, 32767);
            assert(esok && ename.len > 10);
            epos += elen;
            assert(epos < body.len && body[epos] == 0);
            epos += 1;

            // Spot-check key Java 26.3 registry entries
            if reg_count == 0 {
                if ei == 0 { assert(ename == "minecraft:badlands"); }
                else if ei == 8 { assert(ename == "minecraft:dappled_forest"); }
                else if ei == 41 { assert(ename == "minecraft:plains"); }
                else if ei == 54 { assert(ename == "minecraft:sulfur_caves"); }
                else if ei == 66 { assert(ename == "minecraft:wooded_badlands"); }
            } else if reg_count == 17 {
                if ei == 0 { assert(ename == "minecraft:bouncy"); }
                else if ei == 11 { assert(ename == "minecraft:sticky"); }
            } else if reg_count == 18 {
                if ei == 0 { assert(ename == "minecraft:overworld"); }
                else if ei == 3 { assert(ename == "minecraft:the_nether"); }
            }
        }
        assert(epos == body.len);
        total_entries += ecnt;
        reg_count++;
    }
    assert(pos == reg_wire.len);
    assert(reg_count == java_registries::REGISTRY_COUNT);
    assert(total_entries == 432);

    // Decode UpdateTags (0x0e) packet from pre-encoded Java 26.3 wire blob
    var tag_wire: u8[>..] = [];
    java_registries::encode_update_tags(tag_wire);
    assert(tag_wire.len == 58758);

    let tlen, tn0, tok0 = codec::read_i32(tag_wire, 0);
    assert(tok0 && tn0 + tlen == tag_wire.len);
    let tbody = tag_wire[tn0..(tn0 + tlen)];

    let tpid, tn1, tok1 = codec::read_i32(tbody, 0);
    assert(tok1 && tpid == java_packets::CB_CFG_UPDATE_TAGS);

    let scnt, sn0, sok0 = codec::read_i32(tbody, tn1);
    assert(sok0 && scnt == java_registries::TAG_SECTION_COUNT);

    var tpos = tn1 + sn0;
    var total_tags: i32 = 0;
    for si in scnt {
        let sname, slen, ssok = codec::read_string(tbody, tpos, 32767);
        assert(ssok);
        tpos += slen;

        let tcnt, tcn, tcok = codec::read_i32(tbody, tpos);
        assert(tcok && tcnt > 0);
        tpos += tcn;
        assert_expected_tag_section(si, sname, tcnt);

        for _ in tcnt {
            let tag_name, tag_nlen, tag_ok = codec::read_string(tbody, tpos, 32767);
            assert(tag_ok && tag_name.len > 10);
            tpos += tag_nlen;

            let id_cnt, id_cn, id_cok = codec::read_i32(tbody, tpos);
            assert(id_cok && id_cnt >= 0);
            tpos += id_cn;

            for _ in id_cnt {
                let tid, tid_n, tid_ok = codec::read_i32(tbody, tpos);
                assert(tid_ok && tid >= 0);
                tpos += tid_n;
            }
        }
        total_tags += tcnt;
    }
    assert(tpos == tbody.len);
    assert(total_tags == 773);
}

fn test_loot_tables_and_mobs() {
    assert(loot::block_table_count() == 1089);
    assert(loot::mob_table_count() >= 24);

    var r = rng { 2026 };
    // Block loot + Silk Touch + Fortune + Shears
    let d_stone = loot::eval_block_loot(blocks::STONE, false, 0, r);
    assert(d_stone.stack.item_id == item::ITEM_COBBLESTONE && d_stone.stack.count == 1);
    let d_stone_silk = loot::eval_block_loot(blocks::STONE, true, 0, r);
    assert(d_stone_silk.stack.item_id == item::ITEM_STONE && d_stone_silk.stack.count == 1);

    let d_glass = loot::eval_block_loot(blocks::GLASS, false, 0, r);
    assert(item::is_empty(d_glass.stack));
    let d_glass_silk = loot::eval_block_loot(blocks::GLASS, true, 0, r);
    assert(d_glass_silk.stack.item_id == item::ITEM_GLASS);

    let d_dia = loot::eval_block_loot(blocks::DIAMOND_ORE, false, 3, r);
    assert(d_dia.stack.item_id == item::ITEM_DIAMOND && d_dia.stack.count >= 1 && d_dia.xp >= 3);

    var shear_out: item::ItemStack[>..] = [];
    let _ = loot::eval_block_loot_with_tool(blocks::OAK_LEAVES, true, false, 0, r, shear_out);
    assert(shear_out.len == 1 && shear_out[0].item_id == item::id_by_name("oak_leaves"));

    let bookshelf = blocks::id_by_name("bookshelf");
    let d_bs = loot::eval_block_loot(bookshelf, false, 0, r);
    assert(d_bs.stack.item_id == item::id_by_name("book") && d_bs.stack.count == 3);

    // Accurate vanilla mob drops (Cow=beef, Pig=porkchop, Sheep=mutton+wool, Chicken=chicken, Zombie=rotten_flesh, Skeleton=bone/arrow, Creeper=gunpowder, Enderman=ender_pearl)
    let beef_id = item::id_by_name("beef");
    let pork_id = item::id_by_name("porkchop");
    let mutton_id = item::id_by_name("mutton");
    let wool_id = item::id_by_name("white_wool");
    let chicken_id = item::id_by_name("chicken");
    let flesh_id = item::id_by_name("rotten_flesh");
    let bone_id = item::id_by_name("bone");
    let gunp_id = item::id_by_name("gunpowder");
    let pearl_id = item::id_by_name("ender_pearl");

    var cow_drops: item::ItemStack[>..] = [];
    assert(loot::eval_mob_loot_by_name("minecraft:cow", r, cow_drops) == 2);
    assert(cow_drops.len >= 1 && cow_drops[0].item_id == beef_id);

    var pig_drops: item::ItemStack[>..] = [];
    assert(loot::eval_mob_loot_by_name("pig", r, pig_drops) == 2);
    assert(pig_drops.len == 1 && pig_drops[0].item_id == pork_id);

    var sheep_drops: item::ItemStack[>..] = [];
    assert(loot::eval_mob_loot_by_name("sheep", r, sheep_drops) == 2);
    assert(sheep_drops.len == 2 && sheep_drops[0].item_id == mutton_id && sheep_drops[1].item_id == wool_id);

    var chk_drops: item::ItemStack[>..] = [];
    assert(loot::eval_mob_loot_by_name("chicken", r, chk_drops) == 2);
    assert(chk_drops.len >= 1 && chk_drops[0].item_id == chicken_id);

    var got_flesh = false;
    var got_bone = false;
    var got_gunp = false;
    var got_pearl = false;
    for _ in 40 {
        var md: item::ItemStack[>..] = [];
        let _ = loot::eval_mob_loot_by_name("zombie", r, md);
        for st in md { if st.item_id == flesh_id { got_flesh = true; } }
        md.clear();
        let _ = loot::eval_mob_loot_by_name("skeleton", r, md);
        for st in md { if st.item_id == bone_id { got_bone = true; } }
        md.clear();
        let _ = loot::eval_mob_loot_by_name("creeper", r, md);
        for st in md { if st.item_id == gunp_id { got_gunp = true; } }
        md.clear();
        let _ = loot::eval_mob_loot_by_name("enderman", r, md);
        for st in md { if st.item_id == pearl_id { got_pearl = true; } }
    }
    assert(got_flesh && got_bone && got_gunp && got_pearl);

    // Extra Go mob species (husk, drowned, wither_skeleton, witch, phantom)
    assert(loot::mob_kind_from_name("husk") >= 18);
    assert(loot::mob_kind_from_name("wither_skeleton") >= 18);
    assert(loot::mob_kind_from_name("witch") >= 18);
    assert(loot::mob_kind_from_name("phantom") >= 18);
}

fn test_bedrock_2225_assets_and_luts() {
    // Baked wire blobs
    assert(blockconv::custom_blocks_len() > 0);
    assert(blockconv::item_registry_len() > 100000);
    assert(blockconv::skin_geometry_len() == 10691);
    assert(blockconv::skin_resource_patch_len() == 71);

    var cb: u8[>..] = [];
    blockconv::append_custom_blocks(cb);
    assert(cb.len == blockconv::custom_blocks_len());

    var ir: u8[>..] = [];
    blockconv::append_item_registry(ir);
    assert(ir.len == blockconv::item_registry_len());

    var sg: u8[>..] = [];
    blockconv::append_skin_geometry(sg);
    assert(sg.len == 10691 && sg[0] == '{');

    var sp: u8[>..] = [];
    blockconv::append_skin_resource_patch(sp);
    assert(sp.len == 71 && sp[0] == '{');

    // Full 35,723-entry blockconv LUT & reverse LUT for Bedrock 26.66 (Protocol 2225)
    let max_rid = blockconv::bedrock_rid_count() as u32;
    assert(max_rid == 23960);
    assert(blockconv::BR_AIR == 18894);
    assert(blockconv::canonical_to_bedrock(blocks::AIR) == blockconv::BR_AIR);
    assert(blockconv::canonical_to_bedrock(blocks::STONE) == blockconv::BR_STONE && blockconv::BR_STONE != blockconv::BR_AIR);
    assert(blockconv::canonical_to_bedrock(blocks::WATER) != blockconv::BR_AIR);

    let br_furn = blockconv::canonical_to_bedrock(blocks::FURNACE);
    let br_furn_lit = blockconv::canonical_to_bedrock(blocks::FURNACE_LIT);
    assert(br_furn != blockconv::BR_AIR && br_furn_lit != blockconv::BR_AIR && br_furn != br_furn_lit);
    assert(blockconv::bedrock_to_canonical(br_furn) == blocks::FURNACE);
    assert(blockconv::bedrock_to_canonical(br_furn_lit) == blocks::FURNACE_LIT);

    // Bedrock 1.26.60+ redstone_wire directional state expansion mapping
    let br_rw = blockconv::canonical_to_bedrock(blocks::REDSTONE_WIRE);
    assert(br_rw != blockconv::BR_AIR && br_rw < max_rid);
    assert(blockconv::bedrock_to_canonical(br_rw) == blocks::REDSTONE_WIRE);

    for sid in 35723 {
        let rid = blockconv::canonical_to_bedrock(sid as u16);
        assert(rid < max_rid);
    }

    // Waterlogged & light-blocker bitsets
    assert(blockconv::bedrock_is_waterlogged(blocks::SEAGRASS));
    assert(!blockconv::bedrock_is_waterlogged(blocks::WATER));
    assert(!blockconv::bedrock_is_waterlogged(blocks::STONE));
    assert(!blockconv::bedrock_blocks_light(blockconv::BR_AIR));
    assert(blockconv::bedrock_blocks_light(blockconv::BR_STONE));
    assert(blockconv::bedrock_blocks_light(blockconv::BR_OAK_LEAVES));

    // Biome LUT (0..66)
    assert(blockconv::java_biome_to_bedrock(41) == 1); // plains
    assert(blockconv::java_biome_to_bedrock(15) == 2); // desert

    // Item LUT round-trip (0..1657)
    let br_sword = blockconv::java_item_to_bedrock(item::ITEM_DIAMOND_SWORD);
    assert(br_sword != 0 && blockconv::bedrock_item_to_java(br_sword) == item::ITEM_DIAMOND_SWORD);
    let br_ingot = blockconv::java_item_to_bedrock(item::ITEM_IRON_INGOT);
    assert(br_ingot != 0 && blockconv::bedrock_item_to_java(br_ingot) == item::ITEM_IRON_INGOT);
    let br_stone = blockconv::java_item_to_bedrock(item::ITEM_STONE);
    assert(br_stone != 0 && blockconv::bedrock_item_to_java(br_stone) == item::ITEM_STONE);
    let br_red = blockconv::java_item_to_bedrock(item::ITEM_REDSTONE);
    assert(br_red != 0 && blockconv::bedrock_item_to_java(br_red) == item::ITEM_REDSTONE);
    let br_beef = blockconv::java_item_to_bedrock(item::ITEM_COOKED_BEEF);
    assert(br_beef != 0 && blockconv::bedrock_item_to_java(br_beef) == item::ITEM_COOKED_BEEF);

    var mapped_items:    i32 = 0;
    var roundtrip_items: i32 = 0;
    for iid in 1..1658 {
        let br_id = blockconv::java_item_to_bedrock(iid as u16);
        if br_id != 0 {
            mapped_items++;
            let rev = blockconv::bedrock_item_to_java(br_id);
            assert(rev > 0 && rev < 1658);
            if rev == (iid as u16) {
                roundtrip_items++;
            }
        }
    }
    assert(mapped_items > 1000 && roundtrip_items > 1000);
}

fn test_steelmc_native_bridge() {
    if !blocks::steel_available() {
        print("[SKIP] test_steelmc_native_bridge (optional SteelMC shared library not installed in this environment)");
        return;
    }
    assert(blocks::steel_init(12345, 2, 64, true));

    var blocks1: u16[98304] = [0; 98304];
    var biomes1: u8[1536]   = [41; 1536];
    assert(blocks::steel_generate_chunk(0, 0, blocks1, biomes1));

    // Verify bedrock floor at y=-64 (section 0, ly=0)
    assert(blocks1[0] == blocks::BEDROCK);

    // Count non-air blocks & distinct vanilla block states + distinct biomes
    var non_air:         i32       = 0;
    var distinct_states: i32       = 0;
    var seen_sample:     u16[..64] = [];
    for i in 98304 {
        let s = blocks1[i];
        assert(s < 35723);
        if !blocks::is_air_like(s) {
            non_air++;
            if seen_sample.len < 64 {
                var found = false;
                for j in seen_sample.len {
                    if seen_sample[j] == s { found = true; break; }
                }
                if !found {
                    seen_sample.push(s);
                    distinct_states++;
                }
            }
        }
    }
    assert(non_air > 20000);
    assert(distinct_states >= 8);

    for i in 1536 {
        assert(biomes1[i] < 67);
    }

    // Determinism check: regenerating (0,0) with same seed yields identical blocks & biomes
    var blocks2: u16[98304] = [0; 98304];
    var biomes2: u8[1536]   = [41; 1536];
    assert(blocks::steel_generate_chunk(0, 0, blocks2, biomes2));
    for i in 98304 { assert(blocks1[i] == blocks2[i]); }
    for i in 1536 { assert(biomes1[i] == biomes2[i]); }

    blocks::steel_shutdown();
}
