// Standalone Area 14 crossplay & version migration tests:
// Verifies Java 26.3 (777) + Bedrock 26.66 (2225) version matrix, Bedrock 2225 FFI LUTs,
// core runtime ID constants, wire asset payloads, and skinbridge normalization.
import std;
import lw from "../src";
import lw.core.version;
import lw.gameplay.blocks;
import lw.gameplay.item;
import lw.protocol.blockconv;
import lw.protocol.skinbridge;
import lw.protocol.crossplay;

fn test_version_matrix_26_3_and_26_66() {
    version::reset_versions();
    let cur = version::current();
    assert(cur.label == "26.3/26.66");
    assert(cur.java_protocol == 777);
    assert(cur.java_builds == "26.3");
    assert(cur.bedrock_protocol == 2225);
    assert(cur.bedrock_builds == "26.66");
    assert(cur.changelog_url == "https://github.com/Aofsnorth/LivingWorld-New/releases/tag/v26.3-26.66");

    let jv, jok = version::resolve(version::Edition.Java, 777);
    assert(jok && jv.label == "26.3/26.66");
    let _, jold_ok = version::resolve(version::Edition.Java, 776);
    assert(!jold_ok);

    let bv, bok = version::resolve(version::Edition.Bedrock, 2225);
    assert(bok && bv.label == "26.3/26.66");
    let _, bold_ok = version::resolve(version::Edition.Bedrock, 2193);
    assert(!bold_ok);

    var jbuilds: u8[..32][>..] = [];
    version::sorted_builds(version::Edition.Java, jbuilds);
    assert(jbuilds.len == 1 && jbuilds[0] == "26.3");

    var bbuilds: u8[..32][>..] = [];
    version::sorted_builds(version::Edition.Bedrock, bbuilds);
    assert(bbuilds.len == 1 && bbuilds[0] == "26.66");
}

fn test_blockconv_2225_rids_and_assets() {
    assert(blockconv::air_rid() == blockconv::BR_AIR);
    assert(blockconv::BR_AIR == 18894);
    assert(blockconv::still_water_rid() == blockconv::BR_WATER);
    assert(blockconv::BR_WATER == 14122);
    assert(blockconv::bedrock_rid_count() > 20000);

    // Verify core canonical -> Bedrock 2225 runtime IDs match exact FNV-sorted values.
    assert(blockconv::canonical_to_bedrock(blocks::AIR) == blockconv::BR_AIR);
    assert(blockconv::canonical_to_bedrock(blocks::STONE) == blockconv::BR_STONE);
    assert(blockconv::canonical_to_bedrock(blocks::GRASS_BLOCK) == blockconv::BR_GRASS_BLOCK);
    assert(blockconv::canonical_to_bedrock(blocks::DIRT) == blockconv::BR_DIRT);
    assert(blockconv::canonical_to_bedrock(blocks::COBBLESTONE) == blockconv::BR_COBBLESTONE);
    assert(blockconv::canonical_to_bedrock(blocks::BEDROCK) == blockconv::BR_BEDROCK);
    assert(blockconv::canonical_to_bedrock(blocks::OBSIDIAN) == blockconv::BR_OBSIDIAN);
    assert(blockconv::canonical_to_bedrock(blocks::DEEPSLATE) == blockconv::BR_DEEPSLATE);
    assert(blockconv::canonical_to_bedrock(blocks::TNT) == blockconv::BR_TNT);

    // Reverse lookup Bedrock 2225 -> Canonical Java 26.3.
    assert(blockconv::bedrock_to_canonical(blockconv::BR_AIR) == blocks::AIR);
    assert(blockconv::bedrock_to_canonical(blockconv::BR_STONE) == blocks::STONE);
    assert(blockconv::bedrock_to_canonical(blockconv::BR_DIRT) == blocks::DIRT);
    assert(blockconv::bedrock_to_canonical(blockconv::BR_BEDROCK) == blocks::BEDROCK);
    assert(blockconv::bedrock_blocks_light(blockconv::BR_STONE));
    assert(!blockconv::bedrock_blocks_light(blockconv::BR_AIR));

    // Pre-encoded Protocol 2225 wire assets.
    var cb: u8[>..] = [];
    blockconv::append_custom_blocks(cb);
    assert(cb.len == blockconv::custom_blocks_len() && cb.len > 0);

    var ir: u8[>..] = [];
    blockconv::append_item_registry(ir);
    assert(ir.len == blockconv::item_registry_len() && ir.len > 0);

    var sg: u8[>..] = [];
    blockconv::append_skin_geometry(sg);
    assert(sg.len == blockconv::skin_geometry_len() && sg.len > 0);

    var srp: u8[>..] = [];
    blockconv::append_skin_resource_patch(srp);
    assert(srp.len == blockconv::skin_resource_patch_len() && srp.len > 0);

    // Item mapping roundtrip.
    let stone_br = blockconv::java_item_to_bedrock(item::ITEM_STONE);
    assert(stone_br != 0);
    assert(blockconv::bedrock_item_to_java(stone_br) == item::ITEM_STONE);
}

fn test_skinbridge_normalization() {
    assert(skinbridge::is_base_layer_uv(10, 4));
    var src: u8[>..] = [];
    for _ in 64 * 64 {
        src.push(100);
        src.push(150);
        src.push(200);
        src.push(0);
    }
    var out: u8[>..] = [];
    assert(skinbridge::compress_bedrock_skin_rgba(src, 64, 64, out));
    assert(out.len == skinbridge::JAVA_SKIN_BYTES);
    // Head base pixel (10, 4) must be sanitized to opaque alpha 255.
    let head_idx = ((4 as i64) * 64 + 10) * 4 + 3;
    assert(out[head_idx] == 255);
}

fn test_xt3_inventory_ui_translation() {
    // 1. Window type translation: Java 26.3 (minecraft:menu) <-> Bedrock 26.66 (ContainerType.json)
    assert(crossplay::java_menu_to_bedrock_container_type(2) == 0);   // generic_9x3 -> CONTAINER
    assert(crossplay::java_menu_to_bedrock_container_type(20) == 0);  // shulker_box -> CONTAINER
    assert(crossplay::java_menu_to_bedrock_container_type(12) == 1);  // crafting -> WORKBENCH
    assert(crossplay::java_menu_to_bedrock_container_type(14) == 2);  // furnace -> FURNACE
    assert(crossplay::java_menu_to_bedrock_container_type(13) == 3);  // enchantment -> ENCHANTMENT
    assert(crossplay::java_menu_to_bedrock_container_type(11) == 4);  // brewing_stand -> BREWING_STAND
    assert(crossplay::java_menu_to_bedrock_container_type(8) == 5);   // anvil -> ANVIL
    assert(crossplay::java_menu_to_bedrock_container_type(16) == 8);  // hopper -> HOPPER
    assert(crossplay::java_menu_to_bedrock_container_type(9) == 13);  // beacon -> BEACON
    assert(crossplay::java_menu_to_bedrock_container_type(19) == 15); // merchant -> TRADE
    assert(crossplay::java_menu_to_bedrock_container_type(18) == 24); // loom -> LOOM
    assert(crossplay::java_menu_to_bedrock_container_type(17) == 25); // lectern -> LECTERN
    assert(crossplay::java_menu_to_bedrock_container_type(15) == 26); // grindstone -> GRINDSTONE
    assert(crossplay::java_menu_to_bedrock_container_type(10) == 27); // blast_furnace -> BLAST_FURNACE
    assert(crossplay::java_menu_to_bedrock_container_type(22) == 28); // smoker -> SMOKER
    assert(crossplay::java_menu_to_bedrock_container_type(24) == 29); // stonecutter -> STONECUTTER
    assert(crossplay::java_menu_to_bedrock_container_type(23) == 30); // cartography_table -> CARTOGRAPHY (30, not 25)
    assert(crossplay::java_menu_to_bedrock_container_type(21) == 33); // smithing -> SMITHING_TABLE
    assert(crossplay::java_menu_to_bedrock_container_type(7) == 36);  // crafter_3x3 -> CRAFTER
    assert(crossplay::bedrock_container_type_to_java_menu(30) == 23); // CARTOGRAPHY -> cartography_table
    assert(crossplay::bedrock_container_type_to_java_menu(25) == 17); // LECTERN -> lectern
    assert(crossplay::bedrock_container_type_to_java_menu(5) == 8);   // ANVIL -> anvil

    // 2. Furnace ContainerSetData property ID translation (Java 0/1/2/3 <-> Bedrock 1/2/0)
    assert(crossplay::java_furnace_prop_to_bedrock(0) == 1); // burn_ticks -> LitTime
    assert(crossplay::java_furnace_prop_to_bedrock(1) == 2); // burn_max -> LitDuration
    assert(crossplay::java_furnace_prop_to_bedrock(2) == 0); // cook_ticks -> TickCount
    assert(crossplay::java_furnace_prop_to_bedrock(3) == -1);
    assert(crossplay::bedrock_furnace_prop_to_java(0) == 2);
    assert(crossplay::bedrock_furnace_prop_to_java(1) == 0);
    assert(crossplay::bedrock_furnace_prop_to_java(2) == 1);

    // 3. Slot translation across Player, Chest, Crafting 3x3, Furnace, Enchanting, and Anvil UIs
    // Player inventory (menu -1): armor reversed, hotbar 36..44 -> 0..8, offhand 45 -> 0, 2x2 craft 1..4 -> 28..31
    let bc0, bs0, ok0 = crossplay::java_slot_to_bedrock(-1, 36);
    assert(ok0 && bc0 == 28 && bs0 == 0); // HotbarContainer(28), slot 0
    let bc1, bs1, ok1 = crossplay::java_slot_to_bedrock(-1, 5);
    assert(ok1 && bc1 == 6 && bs1 == 0);  // ArmorContainer(6), helmet slot 0
    let bc2, bs2, ok2 = crossplay::java_slot_to_bedrock(-1, 45);
    assert(ok2 && bc2 == 34 && bs2 == 0); // OffhandContainer(34), slot 0
    let bc3, bs3, ok3 = crossplay::java_slot_to_bedrock(-1, 1);
    assert(ok3 && bc3 == 13 && bs3 == 28); // CraftingInput(13), 2x2 slot 28

    // Crafting 3x3 (menu 12): output 0 -> CreatedOutput(60)/50, grid 1..9 -> CraftingInput(13)/32..40
    let cc0, cs0, cok0 = crossplay::java_slot_to_bedrock(12, 0);
    assert(cok0 && cc0 == 60 && cs0 == 50);
    let cc1, cs1, cok1 = crossplay::java_slot_to_bedrock(12, 9);
    assert(cok1 && cc1 == 13 && cs1 == 40);
    let jcs1, jok1 = crossplay::bedrock_slot_to_java(12, 13, 40);
    assert(jok1 && jcs1 == 9);

    // Enchanting Table (menu 13): slot 0 -> EnchantingInput(21)/14, slot 1 -> EnchantingMaterial(22)/15
    let ec0, es0, eok0 = crossplay::java_slot_to_bedrock(13, 0);
    assert(eok0 && ec0 == 21 && es0 == 14);
    let ec1, es1, eok1 = crossplay::java_slot_to_bedrock(13, 1);
    assert(eok1 && ec1 == 22 && es1 == 15);
    let jec1, jeok1 = crossplay::bedrock_slot_to_java(13, 22, 15);
    assert(jeok1 && jec1 == 1);

    // Anvil (menu 8): slot 0 -> AnvilInput(0)/1, slot 1 -> AnvilMaterial(1)/2, slot 2 -> CreatedOutput(60)/50
    let ac0, as0, aok0 = crossplay::java_slot_to_bedrock(8, 0);
    assert(aok0 && ac0 == 0 && as0 == 1);
    let ac1, as1, aok1 = crossplay::java_slot_to_bedrock(8, 1);
    assert(aok1 && ac1 == 1 && as1 == 2);
    let ac2, as2, aok2 = crossplay::java_slot_to_bedrock(8, 2);
    assert(aok2 && ac2 == 60 && as2 == 50);
    let jac1, jaok1 = crossplay::bedrock_slot_to_java(8, 1, 2);
    assert(jaok1 && jac1 == 1);

    // Furnace / Blast Furnace / Smoker (menus 14 / 10 / 22)
    let fc0, fs0, fok0 = crossplay::java_slot_to_bedrock(14, 0);
    assert(fok0 && fc0 == 25 && fs0 == 0); // FurnaceIngredient(25)
    let fc1, fs1, fok1 = crossplay::java_slot_to_bedrock(10, 0);
    assert(fok1 && fc1 == 45 && fs1 == 0); // BlastFurnaceIngredient(45)
    let fc2, fs2, fok2 = crossplay::java_slot_to_bedrock(22, 0);
    assert(fok2 && fc2 == 46 && fs2 == 0); // SmokerIngredient(46)
    let fc3, fs3, fok3 = crossplay::java_slot_to_bedrock(14, 1);
    assert(fok3 && fc3 == 24 && fs3 == 1); // FurnaceFuel(24)
    let fc4, fs4, fok4 = crossplay::java_slot_to_bedrock(14, 2);
    assert(fok4 && fc4 == 26 && fs4 == 2); // FurnaceResult(26)

    // Shulker Box (menu 20) -> ShulkerBoxContainer(30) per official v1.26.66 ContainerEnumName.json
    let sc0, ss0, sok0 = crossplay::java_slot_to_bedrock(20, 13);
    assert(sok0 && sc0 == 30 && ss0 == 13);
    let jsc0, jsok0 = crossplay::bedrock_slot_to_java(20, 30, 13);
    assert(jsok0 && jsc0 == 13);
}

fn main() {
    test_version_matrix_26_3_and_26_66();
    test_blockconv_2225_rids_and_assets();
    test_skinbridge_normalization();
    test_xt3_inventory_ui_translation();
    print("[PASS] test_area14_crossplay");
}
