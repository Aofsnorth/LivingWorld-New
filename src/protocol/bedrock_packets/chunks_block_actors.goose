// Bedrock Edition Protocol 2225 BlockActor NBT & UpdateBlock codecs.
namespace bedrock_packets;

import std;
import protocol.codec;
import protocol.blockconv;
import protocol.bedrock_packets.constants;
import protocol.bedrock_packets.raknet;

var g_ba_body: u8[>..] = [];

const BLOCK_ACTOR_MIN_STATE: u16 = 665;

// Map canonical 26.3 block state ID to Bedrock BlockActor NBT "id", or "" if none.
fn bedrock_block_actor_id(raw: u16) -> const u8[:] {
    if raw < BLOCK_ACTOR_MIN_STATE { return ""; }
    if (raw >= 5543 && raw <= 5566) || (raw >= 12974 && raw <= 12997) || (raw >= 32925 && raw <= 33116) { return "Chest"; }
    if raw >= 11317 && raw <= 11324 { return "EnderChest"; }
    if raw >= 6883 && raw <= 6890 { return "Furnace"; }
    if raw >= 24119 && raw <= 24126 { return "BlastFurnace"; }
    if raw >= 24111 && raw <= 24118 { return "Smoker"; }
    if raw >= 24099 && raw <= 24110 { return "Barrel"; }
    if raw >= 665 && raw <= 676 { return "Dispenser"; }
    if raw >= 13199 && raw <= 13210 { return "Dropper"; }
    if raw >= 13080 && raw <= 13089 { return "Hopper"; }
    if raw == 5444 { return "MobSpawner"; }
    if raw >= 2030 && raw <= 2301 { return "Bed"; }
    if raw >= 14774 && raw <= 15093 { return "Banner"; }
    if (raw >= 6891 && raw <= 7242) || (raw >= 7415 && raw <= 7502) || (raw >= 24999 && raw <= 25078) { return "Sign"; }
    if raw >= 7503 && raw <= 8438 { return "HangingSign"; }
    if raw >= 24234 && raw <= 24297 { return "Campfire"; }
    if raw >= 16845 && raw <= 16946 { return "ShulkerBox"; }
    if raw >= 12682 && raw <= 12961 { return "Skull"; }
    if raw >= 35443 && raw <= 35458 { return "DecoratedPot"; }
    if raw >= 11186 && raw <= 11193 { return "BrewingStand"; }
    if raw == 11185 { return "EnchantTable"; }
    if raw == 11722 { return "Beacon"; }
    if raw >= 24141 && raw <= 24156 { return "Lectern"; }
    if raw >= 24162 && raw <= 24193 { return "Bell"; }
    if raw >= 25125 && raw <= 25172 { return "Beehive"; }
    if raw == 18633 || raw == 18634 { return "Conduit"; }
    if raw == 11202 { return "EndPortal"; }
    if raw == 16797 { return "EndGateway"; }
    if raw >= 35507 && raw <= 35518 { return "TrialSpawner"; }
    if raw >= 35519 && raw <= 35550 { return "Vault"; }
    return "";
}

// Return Bedrock dye color (0..15) for canonical 26.3 bed states (2030..2301), or -1 if not a bed.
fn bedrock_bed_color(raw: u16) -> i32 {
    if raw < 2030 || raw > 2301 { return -1; }
    let idx = ((raw - 2030) / 16) as i32;
    if idx >= 16 { return 4; } // straw_bed -> yellow
    return idx;
}

// Write one Bedrock NetworkLittleEndian NBT BlockActor root compound (id, x, y, z, isMovable[, color]).
fn write_bedrock_block_actor_nbt(out: u8[>..]&, actor_id: const u8[:], wx: i32, wy: i32, wz: i32, bed_color: i32) {
    out.push(NBT_TAG_COMPOUND);
    out.push(0); // empty root name (VarUInt32 = 0)
    out.push(NBT_TAG_STRING);
    codec::write_string(out, "id");
    codec::write_string(out, actor_id);
    out.push(NBT_TAG_INT);
    codec::write_string(out, "x");
    codec::write_zigzag32(out, wx);
    out.push(NBT_TAG_INT);
    codec::write_string(out, "y");
    codec::write_zigzag32(out, wy);
    out.push(NBT_TAG_INT);
    codec::write_string(out, "z");
    codec::write_zigzag32(out, wz);
    out.push(NBT_TAG_BYTE);
    codec::write_string(out, "isMovable");
    out.push(1);
    if bed_color >= 0 {
        out.push(NBT_TAG_BYTE);
        codec::write_string(out, "color");
        out.push(bed_color as u8);
    }
    out.push(NBT_TAG_END);
}

// Encode Bedrock BlockActorData (0x38) for dynamic block-entity placement/updates.
fn encode_block_actor_data(out: u8[>..]&, x: i32, y: i32, z: i32, actor_id: const u8[:], bed_color: i32) {
    g_ba_body.clear();
    codec::write_zigzag32(g_ba_body, x);
    codec::write_zigzag32(g_ba_body, y);
    codec::write_zigzag32(g_ba_body, z);
    write_bedrock_block_actor_nbt(g_ba_body, actor_id, x, y, z, bed_color);
    wrap_game_batch(out, PK_BLOCK_ACTOR_DATA, g_ba_body);
}

// Encode Bedrock BlockActorData (0x38) for a ringing Bell (Ringing=1, Ticks=0, Direction=dir).
fn encode_bell_block_actor_data(out: u8[>..]&, x: i32, y: i32, z: i32, direction: i32) {
    g_ba_body.clear();
    codec::write_zigzag32(g_ba_body, x);
    codec::write_zigzag32(g_ba_body, y);
    codec::write_zigzag32(g_ba_body, z);
    g_ba_body.push(NBT_TAG_COMPOUND);
    g_ba_body.push(0); // empty root name
    g_ba_body.push(NBT_TAG_STRING);
    codec::write_string(g_ba_body, "id");
    codec::write_string(g_ba_body, "Bell");
    g_ba_body.push(NBT_TAG_INT);
    codec::write_string(g_ba_body, "x");
    codec::write_zigzag32(g_ba_body, x);
    g_ba_body.push(NBT_TAG_INT);
    codec::write_string(g_ba_body, "y");
    codec::write_zigzag32(g_ba_body, y);
    g_ba_body.push(NBT_TAG_INT);
    codec::write_string(g_ba_body, "z");
    codec::write_zigzag32(g_ba_body, z);
    g_ba_body.push(NBT_TAG_BYTE);
    codec::write_string(g_ba_body, "isMovable");
    g_ba_body.push(1);
    g_ba_body.push(NBT_TAG_BYTE);
    codec::write_string(g_ba_body, "Ringing");
    g_ba_body.push(1);
    g_ba_body.push(NBT_TAG_INT);
    codec::write_string(g_ba_body, "Ticks");
    codec::write_zigzag32(g_ba_body, 0);
    g_ba_body.push(NBT_TAG_INT);
    codec::write_string(g_ba_body, "Direction");
    codec::write_zigzag32(g_ba_body, direction);
    g_ba_body.push(NBT_TAG_END);
    wrap_game_batch(out, PK_BLOCK_ACTOR_DATA, g_ba_body);
}

// Encode Bedrock BlockActorData (0x38) for a paired double Chest (pairlead, pairx, pairz).
fn encode_chest_pair_block_actor_data(out: u8[>..]&, x: i32, y: i32, z: i32, pair_x: i32, pair_z: i32, is_lead: bool) {
    g_ba_body.clear();
    codec::write_zigzag32(g_ba_body, x);
    codec::write_zigzag32(g_ba_body, y);
    codec::write_zigzag32(g_ba_body, z);
    g_ba_body.push(NBT_TAG_COMPOUND);
    g_ba_body.push(0); // empty root name
    g_ba_body.push(NBT_TAG_STRING);
    codec::write_string(g_ba_body, "id");
    codec::write_string(g_ba_body, "Chest");
    g_ba_body.push(NBT_TAG_INT);
    codec::write_string(g_ba_body, "x");
    codec::write_zigzag32(g_ba_body, x);
    g_ba_body.push(NBT_TAG_INT);
    codec::write_string(g_ba_body, "y");
    codec::write_zigzag32(g_ba_body, y);
    g_ba_body.push(NBT_TAG_INT);
    codec::write_string(g_ba_body, "z");
    codec::write_zigzag32(g_ba_body, z);
    g_ba_body.push(NBT_TAG_BYTE);
    codec::write_string(g_ba_body, "isMovable");
    g_ba_body.push(1);
    g_ba_body.push(NBT_TAG_BYTE);
    codec::write_string(g_ba_body, "pairlead");
    if is_lead {
        g_ba_body.push(1);
    } else {
        g_ba_body.push(0);
    }
    g_ba_body.push(NBT_TAG_INT);
    codec::write_string(g_ba_body, "pairx");
    codec::write_zigzag32(g_ba_body, pair_x);
    g_ba_body.push(NBT_TAG_INT);
    codec::write_string(g_ba_body, "pairz");
    codec::write_zigzag32(g_ba_body, pair_z);
    g_ba_body.push(NBT_TAG_END);
    wrap_game_batch(out, PK_BLOCK_ACTOR_DATA, g_ba_body);
}

fn encode_update_block(out: u8[>..]&, x: i32, y: i32, z: i32, canonical_state: u16) {
    g_ba_body.clear();
    codec::write_zigzag32(g_ba_body, x);
    codec::write_zigzag32(g_ba_body, y);
    codec::write_zigzag32(g_ba_body, z);
    codec::write_u32(g_ba_body, blockconv::canonical_to_bedrock(canonical_state));
    codec::write_u32(g_ba_body, UPDATE_BLOCK_FLAGS_NEIGHBORS_NET);
    codec::write_u32(g_ba_body, 0);
    wrap_game_batch(out, PK_UPDATE_BLOCK, g_ba_body);
}

// Encode Bedrock UpdateBlock (0x15) on storage layer 1 (liquid/waterlogging layer).
// Emits still water RID when `canonical_state` is waterlogged, or air RID otherwise.
fn encode_update_block_layer1(out: u8[>..]&, x: i32, y: i32, z: i32, canonical_state: u16) {
    let layer1_rid = if blockconv::bedrock_is_waterlogged(canonical_state) {
        blockconv::still_water_rid()
    } else {
        blockconv::air_rid()
    };
    g_ba_body.clear();
    codec::write_zigzag32(g_ba_body, x);
    codec::write_zigzag32(g_ba_body, y);
    codec::write_zigzag32(g_ba_body, z);
    codec::write_u32(g_ba_body, layer1_rid);
    codec::write_u32(g_ba_body, UPDATE_BLOCK_FLAGS_NEIGHBORS_NET);
    codec::write_u32(g_ba_body, 1);
    wrap_game_batch(out, PK_UPDATE_BLOCK, g_ba_body);
}
