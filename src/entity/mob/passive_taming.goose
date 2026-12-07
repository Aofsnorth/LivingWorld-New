// MB5+MB6: Passive mobs, shearing, milking, taming & specialty mob mechanics
// (Wolf 26.3 40HP/armor, Cat, Parrot, Horse/Donkey/Mule, Llama, Fox, Axolotl,
// Allay, Frog, Armadillo, Sniffer, Camel).
namespace mob;

import std;
import math;

fn strip_mc_namespace(s: const u8[:]) -> const u8[:] {
    if s.len > 10 && s[0..10] == "minecraft:" { return s[10..]; }
    return s;
}

// --- Shearing & Milking ---
fn shear_sheep(sheared: bool&, r: rng&) -> i32 {
    if sheared { return 0; }
    sheared = true;
    return 1 + (r.rand_int(3) as i32); // 1..3 wool blocks
}

fn regrow_sheep_wool(sheared: bool&) -> bool {
    if !sheared { return false; }
    sheared = false;
    return true;
}

fn can_milk_species(species_id: u8, is_baby: bool) -> bool {
    if is_baby { return false; }
    return species_id == MOB_COW; // Goat & Mooshroom supported via can_milk_mob_name
}

// Vanilla Java 26.3 AbstractCow (cow, mooshroom) and Goat milking check.
fn can_milk_mob_name(mob_name: const u8[:], is_baby: bool) -> bool {
    if is_baby { return false; }
    let key = strip_mc_namespace(mob_name);
    return key == "cow" || key == "mooshroom" || key == "goat";
}

// --- Breeding & Baby Growth Helpers (reuses LOVE_DURATION_TICKS=600,
// BREEDING_COOLDOWN_TICKS=6000, BABY_GROWTH_TICKS=24000 from entity.mob.types) ---
const SNIFFER_BABY_GROWTH_TICKS: i32 = 48000; // Sniffer.SNIFFER_BABY_START_AGE = -48000

// Vanilla Java 26.3 AgeableMob.getSpeedUpSecondsWhenFeeding(remainingTicks) * 20:
// whole-second 10% reduction: ((remainingTicks / 20) / 10) * 20 ticks.
fn baby_feed_speedup_ticks(remaining_ticks: i32) -> i32 {
    if remaining_ticks <= 0 { return 0; }
    let secs = remaining_ticks / 20;
    let boost = (secs / 10) * 20;
    return if boost > remaining_ticks { remaining_ticks } else { boost };
}

// Vanilla Java 26.3 Golden Dandelion / AgeableMob age-locking (META_INDEX_AGE_LOCKED = 17).
const AGE_LOCK_COOLDOWN_TICKS: i32 = 40; // AgeableMob.ageLockParticleTimer

// Vanilla #minecraft:cannot_be_age_locked entity type tag.
fn can_mob_be_age_locked(species_name: const u8[:]) -> bool {
    let sp = strip_mc_namespace(species_name);
    return sp != "zombie_horse" && sp != "skeleton_horse" && sp != "villager";
}

// Vanilla AgeableMob.canUseGoldenDandelion(): baby, cooldown expired, eligible species.
fn can_use_golden_dandelion(species_name: const u8[:], item_name: const u8[:], is_baby: bool, cooldown_ticks: i32) -> bool {
    if !is_baby || cooldown_ticks > 0 { return false; }
    if strip_mc_namespace(item_name) != "golden_dandelion" { return false; }
    return can_mob_be_age_locked(species_name);
}

// Vanilla AgeableMob.setAgeLocked(): flips age_locked, resets age to baby start age
// (-48000 for sniffer, -24000 default), sets 40-tick particle cooldown, and persists when locked.
fn toggle_baby_age_lock(
    species_name:   const u8[:],
    age_locked:     bool&,
    age_ticks:      i32&,
    cooldown_ticks: i32&,
    persistent:     bool&,
) -> bool {
    if !can_mob_be_age_locked(species_name) { return false; }
    let sp = strip_mc_namespace(species_name);
    age_locked = !age_locked;
    age_ticks = if sp == "sniffer" { -SNIFFER_BABY_GROWTH_TICKS } else { -BABY_GROWTH_TICKS };
    cooldown_ticks = AGE_LOCK_COOLDOWN_TICKS;
    if age_locked { persistent = true; }
    return true;
}

fn can_baby_age_up(is_baby: bool, age_locked: bool) -> bool {
    return is_baby && !age_locked;
}

// --- Wolf (Java 1.20.5+ / 26.3: 40 HP when tamed, 64-durability wolf armor) ---
const WOLF_WILD_HP:           f32 = 8.0;
const WOLF_TAMED_HP:          f32 = 40.0;
const WOLF_TAME_CHANCE_DENOM: i32 = 3;  // Wolf.tryToTame(): random.nextInt(3) == 0
const WOLF_ARMOR_MAX_DUR:     i32 = 64; // ArmorMaterials.ARMADILLO_SCUTE (4) * ArmorType.BODY (16)
const WOLF_ARMOR_REPAIR_AMT:  i32 = 8;  // Armadillo scute restores (int)(64 * 0.125f) = 8 durability

struct TamedWolf {
    tamed:            bool = false,
    owner_id:         i64  = 0,
    sitting:          bool = false,
    health:           f32  = WOLF_WILD_HP,
    max_health:       f32  = WOLF_WILD_HP,
    armor_durability: i32  = 0,
    variant:          u8   = 0, // 0..8 (9 biome variants)
}

// Vanilla Java 26.3 #minecraft:wolf_food (11 #minecraft:meat + 7 fish/rabbit_stew = 18 items)
// with Wolf.mobInteract() heal = 2.0f * FoodProperties.nutrition(). Returns 0.0 if not wolf food.
fn wolf_food_heal_amount(item_name: const u8[:]) -> f32 {
    let key = strip_mc_namespace(item_name);
    if key == "tropical_fish" || key == "pufferfish" { return 2.0; }
    if key == "chicken" || key == "mutton" || key == "cod" || key == "salmon" { return 4.0; }
    if key == "beef" || key == "porkchop" || key == "rabbit" { return 6.0; }
    if key == "rotten_flesh" { return 8.0; }
    if key == "cooked_rabbit" || key == "cooked_cod" { return 10.0; }
    if key == "cooked_chicken" || key == "cooked_mutton" || key == "cooked_salmon" { return 12.0; }
    if key == "cooked_beef" || key == "cooked_porkchop" { return 16.0; }
    if key == "rabbit_stew" { return 20.0; }
    return 0.0;
}

fn is_wolf_food(item_name: const u8[:]) -> bool {
    return wolf_food_heal_amount(item_name) > 0.0;
}

// Vanilla 1/3 chance per bone to tame a wolf; upgrades max HP to 40.0 on tame and orders sit.
fn try_tame_wolf(w: TamedWolf&, player_id: i64, r: rng&) -> bool {
    if w.tamed || player_id <= 0 { return false; }
    if r.rand_int(WOLF_TAME_CHANCE_DENOM) == 0 {
        w.tamed = true;
        w.owner_id = player_id;
        w.max_health = WOLF_TAMED_HP;
        w.health = WOLF_TAMED_HP;
        w.sitting = true;
        return true;
    }
    return false;
}

// Vanilla Java 26.3 Wolf.mobInteract(): any player can heal an injured tamed wolf with #minecraft:wolf_food
// by 2.0f * nutrition (no isOwnedBy gate on wolf healing).
fn heal_tamed_wolf(w: TamedWolf&, item_name: const u8[:]) -> bool {
    if !w.tamed || !is_finite(w.health) || w.health <= 0.0 || w.health >= w.max_health {
        return false;
    }
    let heal = wolf_food_heal_amount(item_name);
    if heal <= 0.0 { return false; }
    w.health += heal;
    if w.health > w.max_health { w.health = w.max_health; }
    return true;
}

// Owner-only sit toggle matching Wolf.mobInteract() isOwnedBy(player).
fn toggle_wolf_sitting(w: TamedWolf&, player_id: i64) -> bool {
    if !w.tamed || player_id <= 0 || w.owner_id != player_id { return false; }
    w.sitting = !w.sitting;
    return true;
}

// Vanilla 26.3 Wolf.actuallyHurt(): Wolf Armor absorbs 100% of non-bypassing damage
// (including the breaking blow) and loses Mth.ceil(amount) durability.
// Returns HP damage passed through to the wolf.
fn damage_tamed_wolf(w: TamedWolf&, amount: f32, bypasses_armor: bool) -> f32 {
    if !is_finite(amount) || amount <= 0.0 { return 0.0; }
    if !bypasses_armor && w.armor_durability > 0 {
        if amount >= 2147483520.0 || amount >= w.armor_durability {
            w.armor_durability = 0;
            return 0.0;
        }
        let dur_loss = ceil(amount) as i32;
        let loss = if dur_loss < 1 { 1 } else { dur_loss };
        w.armor_durability -= loss;
        if w.armor_durability < 0 { w.armor_durability = 0; }
        return 0.0;
    }
    if !is_finite(w.health) || w.health <= 0.0 {
        w.health = 0.0;
        return 0.0;
    }
    let applied = if amount > w.health { w.health } else { amount };
    w.health -= applied;
    return applied;
}

// Vanilla 26.3 Wolf.mobInteract(): Wolf Armor repair with Armadillo Scute (+8 durability up to 64)
// requires the tamed wolf to be in sitting pose (isInSittingPose()).
fn repair_wolf_armor(w: TamedWolf&, item_name: const u8[:]) -> bool {
    if !w.tamed || !w.sitting || w.armor_durability <= 0 || w.armor_durability >= WOLF_ARMOR_MAX_DUR {
        return false;
    }
    if strip_mc_namespace(item_name) != "armadillo_scute" {
        return false;
    }
    w.armor_durability += WOLF_ARMOR_REPAIR_AMT;
    if w.armor_durability > WOLF_ARMOR_MAX_DUR {
        w.armor_durability = WOLF_ARMOR_MAX_DUR;
    }
    return true;
}

// Owner-gated Wolf Armor repair matching Wolf.mobInteract() isOwnedBy(player).
fn repair_wolf_armor_by_owner(w: TamedWolf&, player_id: i64, item_name: const u8[:]) -> bool {
    if player_id <= 0 || w.owner_id != player_id { return false; }
    return repair_wolf_armor(w, item_name);
}

// --- Cat (Java 26.3: 10 HP, 1/3 tame chance with raw cod/salmon, 11 variants) ---
const CAT_MAX_HP:            f32 = 10.0;
const CAT_TAME_CHANCE_DENOM: i32 = 3;  // Cat.tryToTame(): random.nextInt(3) == 0
const CAT_VARIANT_COUNT:     u8  = 11; // data/minecraft/cat_variant/*.json

struct TamedCat {
    tamed:      bool = false,
    owner_id:   i64  = 0,
    sitting:    bool = false,
    health:     f32  = CAT_MAX_HP,
    max_health: f32  = CAT_MAX_HP,
    variant:    u8   = 0, // 0..10 (11 variants)
}

// Vanilla Java 26.3 #minecraft:cat_food (cod, salmon); Cat.mobInteract() heal = 1.0f * nutrition = 2.0.
fn cat_food_heal_amount(item_name: const u8[:]) -> f32 {
    let key = strip_mc_namespace(item_name);
    if key == "cod" || key == "salmon" { return 2.0; }
    return 0.0;
}

fn is_cat_food(item_name: const u8[:]) -> bool {
    return cat_food_heal_amount(item_name) > 0.0;
}

// Vanilla 1/3 chance per raw cod/salmon to tame a cat; orders sit (max HP stays 10.0).
fn try_tame_cat(c: TamedCat&, player_id: i64, item_name: const u8[:], r: rng&) -> bool {
    if c.tamed || player_id <= 0 || !is_cat_food(item_name) { return false; }
    if r.rand_int(CAT_TAME_CHANCE_DENOM) == 0 {
        c.tamed = true;
        c.owner_id = player_id;
        c.sitting = true;
        return true;
    }
    return false;
}

// Vanilla Java 26.3 Cat.mobInteract(): owner-only heal by 1.0f * nutrition (2.0 HP).
fn heal_tamed_cat(c: TamedCat&, player_id: i64, item_name: const u8[:]) -> bool {
    if !c.tamed || player_id <= 0 || c.owner_id != player_id { return false; }
    if !is_finite(c.health) || c.health <= 0.0 || c.health >= c.max_health { return false; }
    let heal = cat_food_heal_amount(item_name);
    if heal <= 0.0 { return false; }
    c.health += heal;
    if c.health > c.max_health { c.health = c.max_health; }
    return true;
}

fn toggle_cat_sitting(c: TamedCat&, player_id: i64) -> bool {
    if !c.tamed || player_id <= 0 || c.owner_id != player_id { return false; }
    c.sitting = !c.sitting;
    return true;
}

// --- Parrot (Java 26.3: 6 HP, 1/10 tame chance, does NOT sit on tame, cookie instant-kills) ---
const PARROT_MAX_HP:              f32 = 6.0;
const PARROT_TAME_CHANCE_DENOM:   i32 = 10;  // Parrot.mobInteract(): random.nextInt(10) == 0
const PARROT_COOKIE_POISON_TICKS: i32 = 900; // 45s Poison + Float.MAX_VALUE instant damage

struct TamedParrot {
    tamed:      bool = false,
    owner_id:   i64  = 0,
    sitting:    bool = false,
    flying:     bool = false,
    health:     f32  = PARROT_MAX_HP,
    max_health: f32  = PARROT_MAX_HP,
    variant:    u8   = 0, // 0..4 (red_blue, blue, green, yellow_blue, gray)
}

// Vanilla Java 26.3 #minecraft:parrot_food (6 seed items).
fn is_parrot_food(item_name: const u8[:]) -> bool {
    let key = strip_mc_namespace(item_name);
    return key == "wheat_seeds"
        || key == "melon_seeds"
        || key == "pumpkin_seeds"
        || key == "beetroot_seeds"
        || key == "torchflower_seeds"
        || key == "pitcher_pod";
}

// Vanilla Java 26.3 #minecraft:parrot_poisonous_food (cookie).
fn is_parrot_poisonous_food(item_name: const u8[:]) -> bool {
    return strip_mc_namespace(item_name) == "cookie";
}

// Vanilla 1/10 chance per seed to tame a parrot; does NOT order sit on tame.
fn try_tame_parrot(p: TamedParrot&, player_id: i64, item_name: const u8[:], r: rng&) -> bool {
    if p.tamed || player_id <= 0 || !is_parrot_food(item_name) { return false; }
    if r.rand_int(PARROT_TAME_CHANCE_DENOM) == 0 {
        p.tamed = true;
        p.owner_id = player_id;
        return true;
    }
    return false;
}

// Vanilla Java 26.3 Parrot.mobInteract(): owner-only sit toggle, rejected while flying.
fn toggle_parrot_sitting(p: TamedParrot&, player_id: i64) -> bool {
    if !p.tamed || p.flying || player_id <= 0 || p.owner_id != player_id { return false; }
    p.sitting = !p.sitting;
    return true;
}

// --- Horse / Donkey / Mule / Llama Temper & Taming ---
const HORSE_MAX_TEMPER:        i32 = 100; // AbstractHorse.getMaxTemper()
const HORSE_MOUNT_TEMPER_STEP: i32 = 5;   // RunAroundLikeCrazyGoal.tick(): modifyTemper(5)
const LLAMA_MAX_TEMPER:        i32 = 30;  // Llama.getMaxTemper()

struct HorseTameState {
    tamed:     bool = false,
    owner_id:  i64  = 0,
    temper:    i32  = 0, // 0..100 (0..30 for Llama)
    saddled:   bool = false,
    has_chest: bool = false,
}

struct HorseFoodStats {
    valid:        bool = false,
    heal:         f32  = 0.0,
    age_up_ticks: i32  = 0,
    temper_add:   i32  = 0,
    can_breed:    bool = false,
}

// Vanilla Java 26.3 AbstractHorse.handleEating() & #minecraft:horse_food values.
fn horse_food_stats(item_name: const u8[:]) -> HorseFoodStats {
    let key = strip_mc_namespace(item_name);
    if key == "sugar" {
        return HorseFoodStats { valid: true, heal: 1.0, age_up_ticks: 600, temper_add: 3, can_breed: false };
    }
    if key == "wheat" {
        return HorseFoodStats { valid: true, heal: 2.0, age_up_ticks: 400, temper_add: 3, can_breed: false };
    }
    if key == "apple" || key == "carrot" {
        return HorseFoodStats { valid: true, heal: 3.0, age_up_ticks: 1200, temper_add: 3, can_breed: false };
    }
    if key == "golden_carrot" {
        return HorseFoodStats { valid: true, heal: 4.0, age_up_ticks: 1200, temper_add: 5, can_breed: true };
    }
    if key == "golden_apple" || key == "enchanted_golden_apple" {
        return HorseFoodStats { valid: true, heal: 10.0, age_up_ticks: 4800, temper_add: 10, can_breed: true };
    }
    if key == "hay_block" {
        return HorseFoodStats { valid: true, heal: 20.0, age_up_ticks: 3600, temper_add: 0, can_breed: false };
    }
    return HorseFoodStats {};
}

fn try_tame_horse_mount(h: HorseTameState&, player_id: i64, r: rng&) -> bool {
    if h.tamed || player_id <= 0 { return false; }
    if (r.rand_int(HORSE_MAX_TEMPER) as i32) < h.temper {
        h.tamed = true;
        h.owner_id = player_id;
        return true;
    }
    h.temper += HORSE_MOUNT_TEMPER_STEP;
    if h.temper > HORSE_MAX_TEMPER { h.temper = HORSE_MAX_TEMPER; }
    return false;
}

fn try_tame_llama_mount(h: HorseTameState&, player_id: i64, r: rng&) -> bool {
    if h.tamed || player_id <= 0 { return false; }
    if (r.rand_int(LLAMA_MAX_TEMPER) as i32) < h.temper {
        h.tamed = true;
        h.owner_id = player_id;
        return true;
    }
    h.temper += HORSE_MOUNT_TEMPER_STEP;
    if h.temper > LLAMA_MAX_TEMPER { h.temper = LLAMA_MAX_TEMPER; }
    return false;
}

// Vanilla Java 26.3 breeding food lookup backed by data/minecraft/tags/item/*_food.json.
fn is_vanilla_breed_food(species_name: const u8[:], item_name: const u8[:]) -> bool {
    let sp = strip_mc_namespace(species_name);
    let it = strip_mc_namespace(item_name);
    if sp == "cow" || sp == "mooshroom" || sp == "sheep" || sp == "goat" {
        return it == "wheat";
    }
    if sp == "pig" {
        return it == "carrot" || it == "potato" || it == "beetroot";
    }
    if sp == "chicken" {
        return is_parrot_food(it); // Same 6 seed items as #minecraft:chicken_food in 26.3
    }
    if sp == "wolf" {
        return is_wolf_food(it);
    }
    if sp == "cat" || sp == "ocelot" {
        return is_cat_food(it);
    }
    if sp == "horse" || sp == "donkey" {
        return it == "golden_carrot" || it == "golden_apple" || it == "enchanted_golden_apple";
    }
    if sp == "llama" || sp == "trader_llama" {
        return it == "hay_block";
    }
    if sp == "rabbit" {
        return it == "carrot" || it == "golden_carrot" || it == "dandelion";
    }
    if sp == "fox" {
        return it == "sweet_berries" || it == "glow_berries";
    }
    if sp == "axolotl" {
        return it == "tropical_fish_bucket";
    }
    if sp == "frog" {
        return it == "slime_ball";
    }
    if sp == "armadillo" {
        return it == "spider_eye";
    }
    if sp == "sniffer" {
        return it == "torchflower_seeds";
    }
    if sp == "camel" {
        return it == "cactus";
    }
    if sp == "turtle" {
        return it == "seagrass";
    }
    if sp == "panda" {
        return it == "bamboo";
    }
    if sp == "strider" {
        return it == "warped_fungus";
    }
    if sp == "hoglin" {
        return it == "crimson_fungus";
    }
    if sp == "nautilus" {
        // #minecraft:nautilus_food = #minecraft:fishes + #minecraft:nautilus_bucket_food
        return it == "cod" || it == "cooked_cod" || it == "salmon" || it == "cooked_salmon"
            || it == "pufferfish" || it == "tropical_fish"
            || it == "pufferfish_bucket" || it == "cod_bucket"
            || it == "salmon_bucket" || it == "tropical_fish_bucket";
    }
    if sp == "bee" {
        return it == "dandelion" || it == "open_eyeblossom" || it == "poppy"
            || it == "blue_orchid" || it == "allium" || it == "azure_bluet"
            || it == "red_tulip" || it == "orange_tulip" || it == "white_tulip"
            || it == "pink_tulip" || it == "oxeye_daisy" || it == "cornflower"
            || it == "lily_of_the_valley" || it == "wither_rose" || it == "torchflower"
            || it == "sunflower" || it == "lilac" || it == "peony" || it == "rose_bush"
            || it == "pitcher_plant" || it == "flowering_azalea_leaves"
            || it == "flowering_azalea" || it == "mangrove_propagule"
            || it == "cherry_leaves" || it == "pink_petals" || it == "wildflowers"
            || it == "chorus_flower" || it == "spore_blossom" || it == "cactus_flower";
    }
    return false;
}

// --- Specialty Passive Mobs (Axolotl, Allay, Frog, Armadillo, Sniffer, Camel) ---
const AXOLOTL_PLAY_DEAD_TICKS:  i32 = 200;   // 10s Regeneration I (Axolotl.TOTAL_PLAYDEAD_TIME)
const ALLAY_DELIVERY_COOLDOWN:  i32 = 60;    // 3s pickup cooldown (AllayAi.ITEM_PICKUP_COOLDOWN_DURATION)
const ALLAY_DUPLICATE_COOLDOWN: i32 = 6000;  // 5m (Allay.DUPLICATION_COOLDOWN_TICKS)
const ARMADILLO_SCUTE_MIN:      i32 = 6000;  // 5m (Armadillo.pickNextScuteDropTime: 6000 + nextInt(6000))
const ARMADILLO_SCUTE_MAX:      i32 = 11999; // 5m..10m-1t inclusive ([6000, 11999])
const SNIFFER_DIG_COOLDOWN:     i32 = 9600;  // 8m (SnifferAi.SNIFFING_COOLDOWN_TICKS)
const CAMEL_MAX_HP:             f32 = 32.0;  // Camel.createAttributes()
const CAMEL_DASH_COOLDOWN:      i32 = 55;    // Camel.DASH_COOLDOWN_TICKS
const CAMEL_MAX_RIDERS:         u8  = 2;

enum FrogVariant {
    Temperate,
    Warm,
    Cold,
}

fn frog_variant_for_temp(temp: f32) -> FrogVariant {
    if temp >= 0.85 { return FrogVariant.Warm; }
    if temp <= 0.15 { return FrogVariant.Cold; }
    return FrogVariant.Temperate;
}

struct ArmadilloState {
    rolled_up:        bool = false,
    is_baby:          bool = false,
    scute_shed_timer: i32  = ARMADILLO_SCUTE_MIN,
}

// Vanilla Java 26.3 Armadillo.brushOffScute(): fails on babies; works whether rolled up or not.
fn brush_armadillo(a: ArmadilloState&) -> bool {
    if a.is_baby { return false; }
    let _ = a.rolled_up;
    return true;
}

// Vanilla Java 26.3 Armadillo.customServerAiStep(): scuteTime decrements whenever alive
// (including while rolled up), and drops a scute when <= 0 only for adults (!is_baby).
fn tick_armadillo_scute(a: ArmadilloState&, r: rng&) -> bool {
    a.scute_shed_timer--;
    if a.scute_shed_timer <= 0 && !a.is_baby {
        a.scute_shed_timer = ARMADILLO_SCUTE_MIN + (r.rand_int(ARMADILLO_SCUTE_MAX - ARMADILLO_SCUTE_MIN + 1) as i32);
        return true;
    }
    return false;
}
