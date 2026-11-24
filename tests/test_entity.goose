// Entity tests: player inventory/combat/fall/respawn, A* pathfinding, spatial hash grid, mob AI.
namespace test_entity;

import std;
import lw.core.version;
import lw.core.config;
import lw.gameplay.blocks;
import lw.gameplay.item;
import lw.world.world;
import lw.entity.player;
import lw.entity.pathfind;
import lw.entity.spatial;
import lw.entity.mob;

fn run_all() {
    test_player_lifecycle();
    test_status_effects();
    test_astar_pathfinding();
    test_spatial_grid_and_mobs();
    print("[PASS] test_entity");
}

fn test_player_lifecycle() {
    var pmgr = player::Manager {};
    let idx = player::spawn_player(pmgr, "Aofsnorth", version::Edition.Java, 0.0, 64.0, 0.0, 0);
    assert(player::online_count(pmgr) == 1);
    assert(player::find_by_name(pmgr, "Aofsnorth") == idx);

    // Inventory & armor
    assert(player::give_item(pmgr.players[idx], item::ItemStack { item_id: item::ITEM_COBBLESTONE, count: 32 }));
    assert(pmgr.players[idx].inventory[0].count == 32);
    pmgr.players[idx].inventory[37] = item::ItemStack { item_id: item::ITEM_DIAMOND_CHESTPLATE, count: 1 };
    let pts, tough = player::armor_totals(pmgr.players[idx]);
    assert(pts == 8.0 && tough == 2.0);

    // Fall damage (fall 8 blocks -> 5 damage)
    let _ = player::update_movement(pmgr.players[idx], 0.0, 56.0, 0.0, false);
    let fdmg = player::update_movement(pmgr.players[idx], 0.0, 56.0, 0.0, true);
    assert(fdmg == 5.0 && pmgr.players[idx].health == 15.0);

    // Invulnerability frame blocks immediate second hit
    let blocked = player::apply_damage(pmgr.players[idx], 5.0, false, true);
    assert(blocked == 0.0);

    // Respawn restores health
    pmgr.players[idx].alive = false;
    player::respawn(pmgr.players[idx], 0.0, 64.0, 0.0);
    assert(pmgr.players[idx].alive && pmgr.players[idx].health == 20.0);
}

fn test_status_effects() {
    var pmgr = player::Manager {};
    let idx = player::spawn_player(pmgr, "EffectTester", version::Edition.Java, 0.0, 64.0, 0.0, 0);
    // Keep hunger neutral so only status effects modify health
    pmgr.players[idx].hunger_state.food = 10;
    pmgr.players[idx].hunger_state.saturation = 0.0;
    pmgr.players[idx].health = 10.0;

    // Regeneration heals +1 HP every 50 ticks (amp 0)
    assert(player::apply_effect(pmgr.players[idx], player::EFFECT_REGEN, 0, 100));
    for _ in 100 { player::tick_all(pmgr, 2); }
    assert(pmgr.players[idx].health == 12.0);

    // Poison damages down to 1.0 HP floor and never kills
    pmgr.players[idx].health = 3.0;
    assert(player::apply_effect(pmgr.players[idx], player::EFFECT_POISON, 1, 100));
    for _ in 100 { player::tick_all(pmgr, 2); }
    assert(pmgr.players[idx].alive && pmgr.players[idx].health == 1.0);

    // Clear effects empties active list
    assert(player::apply_effect(pmgr.players[idx], player::EFFECT_SPEED, 1, 200));
    player::clear_effects(pmgr.players[idx]);
    assert(pmgr.players[idx].effects.len == 0);
}

fn test_astar_pathfinding() {
    var w = world::World {};
    let cfg = config::WorldConfig { world_type: "superflat", persistence: false };
    world::init(w, cfg, 99);
    // Superflat surface is grass at y=-61, walkable feet at y=-60.
    // Put a 3-block wall at x=2, z=-1..1
    world::set_block(w, 2, -60, -1, blocks::STONE);
    world::set_block(w, 2, -59, -1, blocks::STONE);
    world::set_block(w, 2, -60, 0, blocks::STONE);
    world::set_block(w, 2, -59, 0, blocks::STONE);
    world::set_block(w, 2, -60, 1, blocks::STONE);
    world::set_block(w, 2, -59, 1, blocks::STONE);

    let path = pathfind::find_path(w, 0, -60, 0, 4, -60, 0, 256);
    assert(path.len >= 5);
    assert(path[0].x == 0 && path[0].z == 0);
    assert(path[path.len - 1].x == 4 && path[path.len - 1].z == 0);
}

fn test_spatial_grid_and_mobs() {
    var bodies: spatial::Body[2] = [
        spatial::Body { id: 1, x: 0.0, y: 64.0, z: 0.0, radius: 0.4 },
        spatial::Body { id: 2, x: 0.2, y: 64.0, z: 0.0, radius: 0.4 },
    ];
    spatial::resolve_pushes(bodies);
    assert(bodies[0].push_x < 0.0 && bodies[1].push_x > 0.0);

    var w = world::World {};
    world::init(w, config::WorldConfig { world_type: "superflat", difficulty: "normal" }, 12);
    var pmgr = player::Manager {};
    let _ = player::spawn_player(pmgr, "Steve", version::Edition.Bedrock, 5.0, -60.0, 0.0, 0);
    var mstore = mob::Store {};
    let _ = mob::spawn(mstore, mob::MobKind.Zombie, 0.0, -60.0, 0.0);
    let _ = mob::spawn(mstore, mob::MobKind.Cow, 10.0, -60.0, 10.0);
    assert(mob::alive_count(mstore) == 2);

    var r = rng { 5 };
    let start_x = mstore.mobs[0].x;
    for _ in 5 { mob::tick_all(mstore, w, pmgr, r); }
    // Zombie should move toward player at x=5.0
    assert(mstore.mobs[0].x > start_x);

    // Passive panic on damage
    let _ = mob::damage_mob(mstore, 1, 2.0);
    assert(mstore.mobs[1].panic_ticks == 60);

    // Neutral Wolf provokes when hit; Slime splits into 2 children on death
    let _ = mob::spawn_by_id(mstore, mob::MOB_WOLF, 20.0, -60.0, 20.0);
    let _ = mob::damage_mob(mstore, 2, 1.0);
    assert(mstore.mobs[2].provoked);

    let _ = mob::spawn_by_id(mstore, mob::MOB_SLIME, 30.0, -60.0, 30.0);
    let before = mob::alive_count(mstore);
    let xp = mob::damage_mob(mstore, 3, 50.0);
    assert(xp == 4 && mob::alive_count(mstore) == before + 1); // 1 died, 2 smaller slimes spawned

    // Daylight burning for undead (daytime=1000 < 12000)
    let zhp = mstore.mobs[0].health;
    for _ in 20 { mob::tick_all(mstore, w, pmgr, r); }
    assert(mstore.mobs[0].health < zhp);
}
