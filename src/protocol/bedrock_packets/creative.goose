// Bedrock Edition Protocol 2225 CreativeContent (0x91) encoder and creative item network ID lookup.
namespace bedrock_packets;

import std;
import binary;
import gameplay.blocks;
import gameplay.item;
import protocol.codec;
import protocol.blockconv;
import protocol.bedrock_packets.constants;
import protocol.bedrock_packets.raknet;

// Creative Output container alias.
const CONTAINER_CREATIVE_OUTPUT: u8 = CONTAINER_CREATED_OUTPUT;

// Vanilla Bedrock CreativeCategory IDs (Protocol 2225 / v1.26.66 CreativeContentPacketPayload).
const CREATIVE_CAT_CONSTRUCTION: i32 = 1;
const CREATIVE_CAT_NATURE:       i32 = 2;
const CREATIVE_CAT_EQUIPMENT:    i32 = 3;
const CREATIVE_CAT_ITEMS:        i32 = 4;

var g_creative_inited: bool     = false;
var g_creative_items:  u16[>..] = []; // index (creative_net_id - 1) -> canonical Java item_id
var g_creative_pkt:    u8[>..]  = []; // cached wrapped PK_CREATIVE_CONTENT game batch
var g_creative_name:   u8[>..]  = []; // hoisted scratch buffer for item name classification
var g_creative_body:   u8[>..]  = []; // hoisted scratch buffer for CreativeContent body encoding

fn creative_name_contains(hay: const u8[:], needle: const u8[:]) -> bool {
    if needle.len == 0 || hay.len < needle.len { return false; }
    let limit = hay.len - needle.len + 1;
    for i in limit {
        var matched = true;
        for j in needle.len {
            if hay[i + j] != needle[j] {
                matched = false;
                break;
            }
        }
        if matched { return true; }
    }
    return false;
}

// Classify a canonical item into one of the 4 vanilla Bedrock creative groups:
// 0 = Construction, 1 = Nature, 2 = Equipment, 3 = Items.
fn creative_group_for_item(jid: u16) -> u32 {
    if item::armor_slot(jid) > 0 || item::is_hoe(jid) {
        return 2;
    }
    let ip = item::props(jid);
    match ip.tool_kind {
        None => {},
        _ => { return 2; },
    }
    if ip.attack_damage > 1.0 {
        return 2;
    }

    g_creative_name.clear();
    item::append_name(jid, g_creative_name);

    if creative_name_contains(g_creative_name, "_sword")
        || creative_name_contains(g_creative_name, "_spear")
        || creative_name_contains(g_creative_name, "_axe")
        || creative_name_contains(g_creative_name, "_pickaxe")
        || creative_name_contains(g_creative_name, "_shovel")
        || creative_name_contains(g_creative_name, "_hoe")
        || creative_name_contains(g_creative_name, "_helmet")
        || creative_name_contains(g_creative_name, "_chestplate")
        || creative_name_contains(g_creative_name, "_leggings")
        || creative_name_contains(g_creative_name, "_boots")
        || creative_name_contains(g_creative_name, "_armor")
        || creative_name_contains(g_creative_name, "bow")
        || creative_name_contains(g_creative_name, "arrow")
        || creative_name_contains(g_creative_name, "shield")
        || creative_name_contains(g_creative_name, "trident")
        || creative_name_contains(g_creative_name, "mace")
        || creative_name_contains(g_creative_name, "elytra")
        || creative_name_contains(g_creative_name, "flint_and_steel")
        || creative_name_contains(g_creative_name, "shears")
        || creative_name_contains(g_creative_name, "fishing_rod")
        || creative_name_contains(g_creative_name, "spyglass")
        || creative_name_contains(g_creative_name, "brush")
        || creative_name_contains(g_creative_name, "totem_of_undying")
        || creative_name_contains(g_creative_name, "potion")
        || creative_name_contains(g_creative_name, "enchanted_book") {
        return 2;
    }

    if item::is_food(jid)
        || creative_name_contains(g_creative_name, "_sapling")
        || creative_name_contains(g_creative_name, "_leaves")
        || creative_name_contains(g_creative_name, "_log")
        || creative_name_contains(g_creative_name, "_wood")
        || creative_name_contains(g_creative_name, "_stem")
        || creative_name_contains(g_creative_name, "_hyphae")
        || creative_name_contains(g_creative_name, "_ore")
        || creative_name_contains(g_creative_name, "_seeds")
        || creative_name_contains(g_creative_name, "_egg")
        || creative_name_contains(g_creative_name, "grass")
        || creative_name_contains(g_creative_name, "dirt")
        || creative_name_contains(g_creative_name, "podzol")
        || creative_name_contains(g_creative_name, "mycelium")
        || creative_name_contains(g_creative_name, "mud")
        || creative_name_contains(g_creative_name, "sand")
        || creative_name_contains(g_creative_name, "gravel")
        || creative_name_contains(g_creative_name, "clay")
        || creative_name_contains(g_creative_name, "snow")
        || creative_name_contains(g_creative_name, "ice")
        || creative_name_contains(g_creative_name, "moss")
        || creative_name_contains(g_creative_name, "vine")
        || creative_name_contains(g_creative_name, "fern")
        || creative_name_contains(g_creative_name, "flower")
        || creative_name_contains(g_creative_name, "tulip")
        || creative_name_contains(g_creative_name, "orchid")
        || creative_name_contains(g_creative_name, "poppy")
        || creative_name_contains(g_creative_name, "dandelion")
        || creative_name_contains(g_creative_name, "mushroom")
        || creative_name_contains(g_creative_name, "fungus")
        || creative_name_contains(g_creative_name, "cactus")
        || creative_name_contains(g_creative_name, "sugar_cane")
        || creative_name_contains(g_creative_name, "bamboo")
        || creative_name_contains(g_creative_name, "kelp")
        || creative_name_contains(g_creative_name, "coral")
        || creative_name_contains(g_creative_name, "sponge")
        || creative_name_contains(g_creative_name, "pumpkin")
        || creative_name_contains(g_creative_name, "melon")
        || creative_name_contains(g_creative_name, "sculk")
        || creative_name_contains(g_creative_name, "amethyst")
        || creative_name_contains(g_creative_name, "dripstone")
        || creative_name_contains(g_creative_name, "azalea")
        || creative_name_contains(g_creative_name, "dripleaf")
        || creative_name_contains(g_creative_name, "netherrack")
        || creative_name_contains(g_creative_name, "basalt")
        || creative_name_contains(g_creative_name, "blackstone")
        || creative_name_contains(g_creative_name, "end_stone")
        || creative_name_contains(g_creative_name, "obsidian")
        || creative_name_contains(g_creative_name, "bedrock")
        || creative_name_contains(g_creative_name, "deepslate") {
        return 1;
    }

    if item::places_block(jid) != blocks::AIR {
        return 0;
    }
    return 3;
}

// Write a Protocol 2225 NetworkItemInstanceDescriptor / ItemStack (no HasStackNetworkID):
// Id(ZigZag32), StackSize(u16le), AuxValue(Varuint32), BlockRuntimeID(ZigZag32), UserData(ByteSlice).
fn write_creative_item_stack(out: u8[>..]&, java_item_id: u16, count: u16, shield_jid: u16) {
    let net_id: i32 = if java_item_id == 0 || count == 0 { 0 } else { blockconv::java_item_to_bedrock(java_item_id) };
    if net_id == 0 || count == 0 {
        codec::write_zigzag32(out, 0); // Id = 0 (invalid/empty item)
        binary::write_u16le(out, 0);   // Stack size = 0
        codec::write_u32(out, 0);      // Aux value = 0
        codec::write_zigzag32(out, 0); // BlockRuntimeID = 0
        codec::write_u32(out, 0);      // UserDataBuffer len = 0
        return;
    }
    codec::write_zigzag32(out, net_id);
    binary::write_u16le(out, count);
    codec::write_u32(out, 0); // Aux value
    let placed_state = item::places_block(java_item_id);
    let block_rid: i32 = if placed_state != blocks::AIR { blockconv::canonical_to_bedrock(placed_state) as! i32 } else { 0 };
    codec::write_zigzag32(out, block_rid);
    // itemUserData: [len=10 (18 for shield)][nbt_len=0 (i16le)][canBePlacedOn=0 (u32le)][canBreak=0 (u32le)][blockingTick=0 (i64le if shield)]
    let is_shield = shield_jid != 0 && java_item_id == shield_jid;
    codec::write_u32(out, if is_shield { 18 } else { 10 });
    binary::write_i16le(out, 0);
    binary::write_u32le(out, 0);
    binary::write_u32le(out, 0);
    if is_shield {
        binary::write_i64le(out, 0);
    }
}

fn ensure_creative_cache() {
    if g_creative_inited { return; }
    g_creative_items.clear();
    g_creative_pkt.clear();

    let shield_jid = item::id_by_name("minecraft:shield");
    g_creative_body.clear();

    // 4 anonymous vanilla creative groups (Construction, Nature, Equipment, Items).
    let cats: u8[4] = [
        CREATIVE_CAT_CONSTRUCTION as u8,
        CREATIVE_CAT_NATURE as u8,
        CREATIVE_CAT_EQUIPMENT as u8,
        CREATIVE_CAT_ITEMS as u8,
    ];
    codec::write_u32(g_creative_body, 4);
    for cat in cats {
        g_creative_body.push(cat);                // CreativeCategory (uint8, Protocol 2225)
        codec::write_string(g_creative_body, ""); // anonymous group (ungrouped directly inside tab)
        write_creative_item_stack(g_creative_body, 0, 0, shield_jid);
    }

    // Collect all canonical items that map to a valid Bedrock 26.66 item runtime ID.
    let total_items = item::count();
    var jid: i32 = 1;
    while jid < total_items {
        let u_jid = jid as u16;
        if blockconv::java_item_to_bedrock(u_jid) != 0 {
            g_creative_items.push(u_jid);
        }
        jid++;
    }

    codec::write_u32(g_creative_body, g_creative_items.len as u32);
    for i in g_creative_items.len {
        let u_jid = g_creative_items[i];
        let creative_net_id: u32 = (i + 1) as u32;
        let group_idx:       u32 = creative_group_for_item(u_jid);
        codec::write_u32(g_creative_body, creative_net_id);
        write_creative_item_stack(g_creative_body, u_jid, 1, shield_jid);
        codec::write_u32(g_creative_body, group_idx);
    }

    wrap_game_batch(g_creative_pkt, PK_CREATIVE_CONTENT, g_creative_body);
    g_creative_inited = true;
}

// Encode Protocol 2225 CreativeContent (0x91) with all vanilla creative groups and mapped items.
fn encode_creative_content(out: u8[>..]&) {
    ensure_creative_cache();
    out.append(g_creative_pkt);
}

// Resolve a 1-indexed CreativeItemNetworkID back to its canonical Java item ID (0 if unknown).
fn creative_item_id_by_net_id(net_id: u32) -> u16 {
    ensure_creative_cache();
    if net_id == 0 { return 0; }
    let idx = (net_id - 1) as i64;
    if idx < 0 || idx >= g_creative_items.len { return 0; }
    return g_creative_items[idx];
}

// Return the number of items encoded in CreativeContent.
fn creative_item_count() -> i64 {
    ensure_creative_cache();
    return g_creative_items.len;
}
