// O(N log N) Binary Min-Heap A* Pathfinder with dictionary open/closed indexing,
// species navigation profiles (walk/avoid-water/can-open-doors/swim/climb/hop/fly),
// and collinear + line-of-sight path smoothing.
// Mirrors LivingWorld internal/mobs/path.go and internal/mobs/ai/navigation/navigation.go.
//
// Invariants:
// - `AStarScratch` owns all reusable search buffers (`nodes`, `open`, `rev`, `raw`, `los`,
//   `smoothed`, `index`) so repeated queries perform zero per-tick allocations.
// - Expansion count is strictly bounded by `max_nodes` (default `MAX_EXPAND = 1024`); impassable
//   terrain returns `MALUS_BLOCKED` (1e6).
namespace pathfind;

import std;
import math;
import dictionary;

const MAX_EXPAND:    i32 = 1024;
const MAX_STEP_UP:   i32 = 1;
const MAX_STEP_DOWN: i32 = 3;
const MALUS_BLOCKED: f32 = 1000000.0;

struct Waypoint {
    x: i32,
    y: i32,
    z: i32,
}

struct PosKey {
    x: i32,
    y: i32,
    z: i32,
}

fn hash(k: PosKey) -> u64 {
    let hx = ((k.x as! u32) as u64) * 73856093;
    let hy = ((k.y as! u32) as u64) * 19349663;
    let hz = ((k.z as! u32) as u64) * 83492791;
    var h = hx ^ hy ^ hz;
    h = (h ^ (h >> 30)) * 0xBF58476D1CE4E5B9;
    h = (h ^ (h >> 27)) * 0x94D049BB133111EB;
    return h ^ (h >> 31);
}

enum PathNodeType {
    Blocked,
    Open,
    Walkable,
    DoorOpen,
    DoorWoodClosed,
    DoorIronClosed,
    Fence,
    Water,
    Lava,
    DamageFire,
    DamageOther,
    Climbable,
}

enum NavType {
    Walk,
    AvoidWater,
    CanOpenDoors,
    Swim,
    Climb,
    Hop,
    Fly,
}

struct NavProfile {
    nav_type:           NavType = NavType.Walk,
    avoid_water:        bool    = false,
    can_open_doors:     bool    = false,
    can_swim:           bool    = false,
    can_climb:          bool    = false,
    can_fly:            bool    = false,
    water_malus:        f32     = 8.0,
    lava_malus:         f32     = MALUS_BLOCKED,
    fire_malus:         f32     = 16.0,
    danger_fire_malus:  f32     = 8.0,
    cactus_malus:       f32     = MALUS_BLOCKED,
    danger_other_malus: f32     = 8.0,
    door_closed_malus:  f32     = 2.0,
    climb_malus:        f32     = 1.0,
    max_step_up:        i32     = MAX_STEP_UP,
    max_step_down:      i32     = MAX_STEP_DOWN,
}

struct PathResult {
    found:      bool          = false,
    expansions: i32           = 0,
    budget_hit: bool          = false,
    nodes:      Waypoint[>..] = [],
}

struct AStarNode {
    x:        i32,
    y:        i32,
    z:        i32,
    g_cost:   f32,
    f_cost:   f32,
    parent:   i32,
    open:     bool = false,
    closed:   bool = false,
    heap_idx: i32  = -1,
}

root struct AStarScratch {
    nodes:    AStarNode[>..<]         = [],
    open:     i32[>..<]               = [],
    rev:      Waypoint[>..<]          = [],
    raw:      Waypoint[>..<]          = [],
    los:      Waypoint[>..<]          = [],
    smoothed: Waypoint[>..<]          = [],
    index:    dictionary<PosKey, i32> = dictionary<PosKey, i32> {},
}

fn default_land_profile() -> NavProfile {
    return NavProfile {
        nav_type:          NavType.Walk,
        avoid_water:       false,
        can_open_doors:    false,
        can_swim:          false,
        can_climb:         false,
        can_fly:           false,
        water_malus:       8.0,
        lava_malus:        MALUS_BLOCKED,
        fire_malus:        16.0,
        cactus_malus:      MALUS_BLOCKED,
        door_closed_malus: 2.0,
        climb_malus:       1.0,
        max_step_up:       MAX_STEP_UP,
        max_step_down:     MAX_STEP_DOWN,
    };
}

fn profile_for_nav(nt: NavType) -> NavProfile {
    return match nt {
        Walk => default_land_profile(),
        AvoidWater => NavProfile {
            nav_type:     NavType.AvoidWater,
            avoid_water:  true,
            water_malus:  MALUS_BLOCKED,
            lava_malus:   MALUS_BLOCKED,
            fire_malus:   16.0,
            cactus_malus: MALUS_BLOCKED,
        },
        CanOpenDoors => NavProfile {
            nav_type:          NavType.CanOpenDoors,
            can_open_doors:    true,
            water_malus:       8.0,
            lava_malus:        MALUS_BLOCKED,
            fire_malus:        16.0,
            cactus_malus:      MALUS_BLOCKED,
            door_closed_malus: 2.0,
        },
        Swim => NavProfile {
            nav_type:     NavType.Swim,
            can_swim:     true,
            water_malus:  0.0,
            lava_malus:   MALUS_BLOCKED,
            fire_malus:   16.0,
            cactus_malus: MALUS_BLOCKED,
        },
        Climb => NavProfile {
            nav_type:     NavType.Climb,
            can_climb:    true,
            water_malus:  8.0,
            lava_malus:   MALUS_BLOCKED,
            fire_malus:   16.0,
            cactus_malus: MALUS_BLOCKED,
            climb_malus:  0.5,
            max_step_up:  2,
        },
        Hop => NavProfile {
            nav_type:     NavType.Hop,
            water_malus:  8.0,
            lava_malus:   MALUS_BLOCKED,
            fire_malus:   16.0,
            cactus_malus: MALUS_BLOCKED,
        },
        Fly => NavProfile {
            nav_type:           NavType.Fly,
            can_fly:            true,
            avoid_water:        true,
            water_malus:        MALUS_BLOCKED,
            lava_malus:         8.0,
            fire_malus:         0.0,
            danger_fire_malus:  0.0,
            cactus_malus:       0.0,
            danger_other_malus: 0.0,
        },
    };
}

// Mirrors internal/mobs/ai/navigation/navigation.go NavProfileFor(mobType, movement).
fn nav_profile_for_species(mob_type: const u8[:]) -> NavProfile {
    if mob_type == "minecraft:zombie"
        || mob_type == "minecraft:husk"
        || mob_type == "minecraft:zombie_villager"
        || mob_type == "minecraft:villager"
        || mob_type == "minecraft:piglin" {
        return profile_for_nav(NavType.CanOpenDoors);
    }
    if mob_type == "minecraft:drowned" {
        var p = profile_for_nav(NavType.Swim);
        p.can_open_doors = true;
        return p;
    }
    if mob_type == "minecraft:enderman" {
        return profile_for_nav(NavType.AvoidWater);
    }
    if mob_type == "minecraft:spider" || mob_type == "minecraft:cave_spider" {
        return profile_for_nav(NavType.Climb);
    }
    if mob_type == "minecraft:slime" {
        return profile_for_nav(NavType.Hop);
    }
    if mob_type == "minecraft:magma_cube" {
        var p = profile_for_nav(NavType.Hop);
        p.lava_malus = 8.0;
        p.fire_malus = 0.0;
        p.danger_fire_malus = 0.0;
        p.water_malus = 8.0;
        return p;
    }
    if mob_type == "minecraft:wither_skeleton" || mob_type == "minecraft:zombified_piglin" {
        var p = default_land_profile();
        p.lava_malus = 8.0;
        p.fire_malus = 0.0;
        p.danger_fire_malus = 0.0;
        p.water_malus = 8.0;
        return p;
    }
    if mob_type == "minecraft:iron_golem" {
        var p = default_land_profile();
        p.water_malus = 0.0;
        return p;
    }
    if mob_type == "minecraft:blaze" || mob_type == "minecraft:ghast" {
        return profile_for_nav(NavType.Fly);
    }
    if mob_type == "minecraft:phantom" {
        return NavProfile {
            nav_type:           NavType.Fly,
            can_fly:            true,
            avoid_water:        false,
            water_malus:        8.0,
            lava_malus:         MALUS_BLOCKED,
            fire_malus:         16.0,
            danger_fire_malus:  8.0,
            cactus_malus:       MALUS_BLOCKED,
            danger_other_malus: 8.0,
        };
    }
    if mob_type == "minecraft:bee" {
        return NavProfile {
            nav_type:           NavType.Fly,
            can_fly:            true,
            avoid_water:        true,
            water_malus:        MALUS_BLOCKED,
            lava_malus:         MALUS_BLOCKED,
            fire_malus:         16.0,
            danger_fire_malus:  MALUS_BLOCKED,
            cactus_malus:       MALUS_BLOCKED,
            danger_other_malus: 8.0,
        };
    }
    return default_land_profile();
}

// Identifies wooden door blocks by name suffix (future-proof for full 35k state registry).
