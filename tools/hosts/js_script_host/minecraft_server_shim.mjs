/**
 * LivingWorld Bedrock Script API `@minecraft/server` 2.0.0 ESM Shim.
 *
 * Zero external dependencies. Captures every world/player/entity mutation into
 * the ABI v1 host action queue inside `runtime_bridge.mjs` while keeping
 * consistent in-memory state across events and scheduler ticks.
 */

import {
  EventSignal,
  cloneDynamicProperty,
  estimateDynamicPropertyBytes,
  floorVec3,
  getRuntime,
  normalizeDimensionId,
  normalizeVec3,
  serializeMessageText,
} from "./runtime_bridge.mjs";

// ---------------------------------------------------------------------------
// Constants & Enums (@minecraft/server 2.0.0)
// ---------------------------------------------------------------------------

export const TicksPerSecond = 20;

export const GameMode = Object.freeze({
  Survival: "Survival",
  Creative: "Creative",
  Adventure: "Adventure",
  Spectator: "Spectator",
  survival: "Survival",
  creative: "Creative",
  adventure: "Adventure",
  spectator: "Spectator",
});

export const EntityDamageCause = Object.freeze({
  anvil: "anvil",
  blockExplosion: "blockExplosion",
  campfire: "campfire",
  charging: "charging",
  contact: "contact",
  drowning: "drowning",
  entityAttack: "entityAttack",
  entityExplosion: "entityExplosion",
  fall: "fall",
  fallingBlock: "fallingBlock",
  fire: "fire",
  fireTick: "fireTick",
  fireworks: "fireworks",
  flyIntoWall: "flyIntoWall",
  freezing: "freezing",
  lava: "lava",
  lightning: "lightning",
  maceSmash: "maceSmash",
  magic: "magic",
  magma: "magma",
  none: "none",
  override: "override",
  piston: "piston",
  projectile: "projectile",
  ramAttack: "ramAttack",
  selfDestruct: "selfDestruct",
  sonicBoom: "sonicBoom",
  soulCampfire: "soulCampfire",
  stalactite: "stalactite",
  stalagmite: "stalagmite",
  starve: "starve",
  suffocation: "suffocation",
  temperature: "temperature",
  thorns: "thorns",
  void: "void",
  wither: "wither",
});

export const EntityComponentTypes = Object.freeze({
  Breathable: "minecraft:breathable",
  Equippable: "minecraft:equippable",
  FlyingSpeed: "minecraft:flying_speed",
  Health: "minecraft:health",
  Hunger: "minecraft:player.hunger",
  Inventory: "minecraft:inventory",
  IsBaby: "minecraft:is_baby",
  IsTamed: "minecraft:is_tamed",
  Item: "minecraft:item",
  LavaMovement: "minecraft:lava_movement",
  MarkVariant: "minecraft:mark_variant",
  Movement: "minecraft:movement",
  OnFire: "minecraft:onfire",
  Rideable: "minecraft:rideable",
  Saturation: "minecraft:player.saturation",
  Scale: "minecraft:scale",
  Tameable: "minecraft:tameable",
  TypeFamily: "minecraft:type_family",
  UnderwaterMovement: "minecraft:underwater_movement",
  Variant: "minecraft:variant",
});

export const ItemComponentTypes = Object.freeze({
  Compostable: "minecraft:compostable",
  Cooldown: "minecraft:cooldown",
  Durability: "minecraft:durability",
  Dyeable: "minecraft:dyeable",
  Enchantable: "minecraft:enchantable",
  Food: "minecraft:food",
  Potion: "minecraft:potion",
});

export const BlockComponentTypes = Object.freeze({
  FluidContainer: "minecraft:fluid_container",
  Inventory: "minecraft:inventory",
  Piston: "minecraft:piston",
  RedstoneProducer: "minecraft:redstone_producer",
  Sign: "minecraft:sign",
});

export const DisplaySlotId = Object.freeze({
  BelowName: "BelowName",
  List: "List",
  Sidebar: "Sidebar",
});

export const EquipmentSlot = Object.freeze({
  Mainhand: "Mainhand",
  Offhand: "Offhand",
  Head: "Head",
  Chest: "Chest",
  Legs: "Legs",
  Feet: "Feet",
  Body: "Body",
});

export const EasingType = Object.freeze({
  Linear: "Linear",
  Spring: "Spring",
  InQuad: "InQuad",
  OutQuad: "OutQuad",
  InOutQuad: "InOutQuad",
  InCubic: "InCubic",
  OutCubic: "OutCubic",
  InOutCubic: "InOutCubic",
  InQuart: "InQuart",
  OutQuart: "OutQuart",
  InOutQuart: "InOutQuart",
  InQuint: "InQuint",
  OutQuint: "OutQuint",
  InOutQuint: "InOutQuint",
  InSine: "InSine",
  OutSine: "OutSine",
  InOutSine: "InOutSine",
  InExpo: "InExpo",
  OutExpo: "OutExpo",
  InOutExpo: "InOutExpo",
  InCirc: "InCirc",
  OutCirc: "OutCirc",
  InOutCirc: "InOutCirc",
  InBounce: "InBounce",
  OutBounce: "OutBounce",
  InOutBounce: "InOutBounce",
  InBack: "InBack",
  OutBack: "OutBack",
  InOutBack: "InOutBack",
  InElastic: "InElastic",
  OutElastic: "OutElastic",
  InOutElastic: "InOutElastic",
});

export const HudElement = Object.freeze({
  AirBubbles: "AirBubbles",
  Armor: "Armor",
  Crosshair: "Crosshair",
  Health: "Health",
  HorseHealth: "HorseHealth",
  Hotbar: "Hotbar",
  Hunger: "Hunger",
  ItemText: "ItemText",
  PaperDoll: "PaperDoll",
  ProgressBar: "ProgressBar",
  StatusEffects: "StatusEffects",
  ToolTips: "ToolTips",
  TouchControls: "TouchControls",
});

export const HudVisibility = Object.freeze({
  Hide: 0,
  Reset: 1,
});

export const InputPermissionCategory = Object.freeze({
  Camera: 0,
  Movement: 1,
  LateralMovement: 2,
  Sneak: 3,
  Jump: 4,
  Mount: 5,
  Dismount: 6,
  MoveForward: 7,
  MoveBackward: 8,
  MoveLeft: 9,
  MoveRight: 10,
});

export const WatchdogTerminateReason = Object.freeze({
  Hang: "Hang",
  StackOverflow: "StackOverflow",
});

export const ScriptEventSource = Object.freeze({
  Block: "Block",
  Entity: "Entity",
  NPCDialogue: "NPCDialogue",
  Server: "Server",
});

export const TimeOfDay = Object.freeze({
  Day: 1000,
  Noon: 6000,
  Sunset: 12000,
  Night: 13000,
  Midnight: 18000,
  Sunrise: 23000,
});

export const WeatherType = Object.freeze({
  Clear: "Clear",
  Rain: "Rain",
  Thunder: "Thunder",
});

export const Direction = Object.freeze({
  Down: "Down",
  Up: "Up",
  North: "North",
  South: "South",
  West: "West",
  East: "East",
});

export const StructureRotation = Object.freeze({
  None: "None",
  Rotate90: "Rotate90",
  Rotate180: "Rotate180",
  Rotate270: "Rotate270",
});

export const StructureMirrorAxis = Object.freeze({
  None: "None",
  X: "X",
  Z: "Z",
  XZ: "XZ",
});

export const ItemLockMode = Object.freeze({
  none: "none",
  inventory: "inventory",
  slot: "slot",
});

export const EntityInitializationCause = Object.freeze({
  Born: "Born",
  Event: "Event",
  Loaded: "Loaded",
  Spawned: "Spawned",
  Transformed: "Transformed",
});

// ---------------------------------------------------------------------------
// Utility Data Classes
// ---------------------------------------------------------------------------

export class MolangVariableMap {
  constructor() {
    this._vars = new Map();
  }
  setFloat(name, value) { this._vars.set(name, Number(value)); return this; }
  setColorRGB(name, color) { this._vars.set(name, { ...color }); return this; }
  setColorRGBA(name, color) { this._vars.set(name, { ...color }); return this; }
  setSpeedAndDirection(name, speed, direction) {
    this._vars.set(name, { speed: Number(speed), direction: normalizeVec3(direction) });
    return this;
  }
  setVector3(name, vec) { this._vars.set(name, normalizeVec3(vec)); return this; }
  toJSON() { return Object.fromEntries(this._vars.entries()); }
}

export class ItemStack {
  constructor(typeId, amount = 1) {
    this.typeId = typeof typeId === "string"
      ? (typeId.includes(":") ? typeId : `minecraft:${typeId}`)
      : String(typeId?.id ?? "minecraft:air");
    this.amount = Math.max(1, Math.min(255, Math.floor(Number(amount) || 1)));
    this.maxAmount = 64;
    this.nameTag = undefined;
    this.keepOnDeath = false;
    this.lockMode = "none";
    this._lore = [];
    this._tags = new Set();
    this._dynamicProperties = new Map();
    this._durability = { typeId: "minecraft:durability", damage: 0, maxDurability: 250, getDamageChance: () => 100 };
    this._enchantments = [];
  }

  get type() {
    return { id: this.typeId };
  }

  get isStackable() {
    return this.maxAmount > 1;
  }

  getLore() {
    return this._lore.slice();
  }

  setLore(loreList) {
    this._lore = Array.isArray(loreList) ? loreList.map((line) => serializeMessageText(line)) : [];
  }

  getTags() {
    return Array.from(this._tags);
  }

  hasTag(tag) {
    return this._tags.has(String(tag));
  }

  getDynamicProperty(id) {
    return cloneDynamicProperty(this._dynamicProperties.get(String(id)));
  }

  setDynamicProperty(id, value) {
    const key = String(id);
    if (value === undefined) {
      this._dynamicProperties.delete(key);
    } else {
      this._dynamicProperties.set(key, cloneDynamicProperty(value));
    }
  }

  getDynamicPropertyIds() {
    return Array.from(this._dynamicProperties.keys());
  }

  getDynamicPropertyTotalByteCount() {
    return estimateDynamicPropertyBytes(this._dynamicProperties);
  }

  clearDynamicProperties() {
    this._dynamicProperties.clear();
  }

  getComponent(componentId) {
    const id = String(componentId ?? "");
    if (id === "minecraft:durability" || id === "durability") {
      return this._durability;
    }
    if (id === "minecraft:enchantable" || id === "enchantable") {
      const list = this._enchantments;
      return {
        typeId: "minecraft:enchantable",
        slots: [],
        getEnchantments: () => list.map((e) => ({ ...e })),
        getEnchantment: (t) => {
          const tid = typeof t === "string" ? t : t?.id;
          return list.find((e) => (typeof e.type === "string" ? e.type : e.type?.id) === tid);
        },
        hasEnchantment: (t) => {
          const tid = typeof t === "string" ? t : t?.id;
          return list.some((e) => (typeof e.type === "string" ? e.type : e.type?.id) === tid);
        },
        canAddEnchantment: () => true,
        addEnchantment: (ench) => { list.push({ ...ench }); },
        addEnchantments: (enchs) => { for (const e of enchs ?? []) list.push({ ...e }); },
        removeEnchantment: (t) => {
          const tid = typeof t === "string" ? t : t?.id;
          const idx = list.findIndex((e) => (typeof e.type === "string" ? e.type : e.type?.id) === tid);
          if (idx >= 0) list.splice(idx, 1);
        },
        removeAllEnchantments: () => { list.length = 0; },
      };
    }
    return undefined;
  }

  hasComponent(componentId) {
    return this.getComponent(componentId) !== undefined;
  }

  getComponents() {
    return [this.getComponent("minecraft:durability"), this.getComponent("minecraft:enchantable")];
  }

  isStackableWith(other) {
    return Boolean(other && other.typeId === this.typeId && other.nameTag === this.nameTag);
  }

  matches(typeId) {
    const norm = typeId.includes(":") ? typeId : `minecraft:${typeId}`;
    return this.typeId === norm;
  }

  clone() {
    const copy = new ItemStack(this.typeId, this.amount);
    copy.maxAmount = this.maxAmount;
    copy.nameTag = this.nameTag;
    copy.keepOnDeath = this.keepOnDeath;
    copy.lockMode = this.lockMode;
    copy._lore = this._lore.slice();
    copy._tags = new Set(this._tags);
    copy._dynamicProperties = new Map(this._dynamicProperties);
    copy._durability = { ...this._durability };
    copy._enchantments = this._enchantments.map((e) => ({ ...e }));
    return copy;
  }
}

export class BlockPermutation {
  constructor(blockName, states = {}) {
    const id = String(blockName ?? "minecraft:air");
    this._id = id.includes(":") ? id : `minecraft:${id}`;
    this._states = states && typeof states === "object" ? { ...states } : {};
    this._tags = new Set();
  }

  static resolve(blockName, states = {}) {
    return new BlockPermutation(blockName, states);
  }

  get type() {
    return { id: this._id };
  }

  getState(stateName) {
    return this._states[String(stateName)];
  }

  getAllStates() {
    return { ...this._states };
  }

  withState(stateName, value) {
    return new BlockPermutation(this._id, { ...this._states, [String(stateName)]: value });
  }

  matches(blockName, states) {
    const norm = String(blockName).includes(":") ? String(blockName) : `minecraft:${blockName}`;
    if (this._id !== norm) return false;
    if (states && typeof states === "object") {
      for (const [k, v] of Object.entries(states)) {
        if (this._states[k] !== v) return false;
      }
    }
    return true;
  }

  getTags() {
    return Array.from(this._tags);
  }

  hasTag(tag) {
    return this._tags.has(String(tag));
  }

  getItemStack(amount = 1) {
    return new ItemStack(this._id, amount);
  }
}

export class BlockVolume {
  constructor(from, to) {
    this.from = floorVec3(from);
    this.to = floorVec3(to);
  }

  getMin() {
    return {
      x: Math.min(this.from.x, this.to.x),
      y: Math.min(this.from.y, this.to.y),
      z: Math.min(this.from.z, this.to.z),
    };
  }

  getMax() {
    return {
      x: Math.max(this.from.x, this.to.x),
      y: Math.max(this.from.y, this.to.y),
      z: Math.max(this.from.z, this.to.z),
    };
  }

  getSpan() {
    const mn = this.getMin();
    const mx = this.getMax();
    return { x: mx.x - mn.x + 1, y: mx.y - mn.y + 1, z: mx.z - mn.z + 1 };
  }

  getCapacity() {
    const s = this.getSpan();
    return s.x * s.y * s.z;
  }

  isInside(loc) {
    const p = floorVec3(loc);
    const mn = this.getMin();
    const mx = this.getMax();
    return p.x >= mn.x && p.x <= mx.x && p.y >= mn.y && p.y <= mx.y && p.z >= mn.z && p.z <= mx.z;
  }

  *getBlockLocationIterator() {
    const mn = this.getMin();
    const mx = this.getMax();
    for (let x = mn.x; x <= mx.x; x += 1) {
      for (let y = mn.y; y <= mx.y; y += 1) {
        for (let z = mn.z; z <= mx.z; z += 1) {
          yield { x, y, z };
        }
      }
    }
  }
}

export class Block {
  constructor(dimension, location, permutation) {
    this.dimension = dimension;
    const p = floorVec3(location);
    this.location = p;
    this.x = p.x;
    this.y = p.y;
    this.z = p.z;
    this._permutation = permutation instanceof BlockPermutation
      ? permutation
      : BlockPermutation.resolve(typeof permutation === "string" ? permutation : "minecraft:air");
    this.isValid = true;
  }

  get permutation() {
    return this._permutation;
  }

  get typeId() {
    return this._permutation.type.id;
  }

  get type() {
    return this._permutation.type;
  }

  get isAir() {
    return this.typeId === "minecraft:air" || this.typeId === "minecraft:cave_air";
  }

  get isLiquid() {
    return this.typeId.includes("water") || this.typeId.includes("lava");
  }

  get isSolid() {
    return !this.isAir && !this.isLiquid;
  }

  getTags() {
    return this._permutation.getTags();
  }

  hasTag(tag) {
    return this._permutation.hasTag(tag);
  }

  matches(blockName, states) {
    return this._permutation.matches(blockName, states);
  }

  setType(blockType) {
    const id = typeof blockType === "string" ? blockType : String(blockType?.id ?? "minecraft:air");
    this.setPermutation(BlockPermutation.resolve(id));
  }

  setPermutation(permutation) {
    this._permutation = permutation instanceof BlockPermutation
      ? permutation
      : BlockPermutation.resolve(String(permutation ?? "minecraft:air"));
    this.dimension._storeBlock(this.location, this._permutation);
    getRuntime().emitAction("set_block", {
      dimension: this.dimension.id,
      location: { ...this.location },
      block_id: this._permutation.type.id,
      states: this._permutation.getAllStates(),
    });
  }

  getComponent(componentId) {
    if (String(componentId) === "minecraft:inventory") {
      if (!this._container) this._container = new Container(27);
      return { typeId: "minecraft:inventory", container: this._container };
    }
    return undefined;
  }

  offset(delta) {
    const d = floorVec3(delta);
    return this.dimension.getBlock({ x: this.x + d.x, y: this.y + d.y, z: this.z + d.z });
  }
  above(steps = 1) { return this.offset({ x: 0, y: steps, z: 0 }); }
  below(steps = 1) { return this.offset({ x: 0, y: -steps, z: 0 }); }
  north(steps = 1) { return this.offset({ x: 0, y: 0, z: -steps }); }
  south(steps = 1) { return this.offset({ x: 0, y: 0, z: steps }); }
  east(steps = 1) { return this.offset({ x: steps, y: 0, z: 0 }); }
  west(steps = 1) { return this.offset({ x: -steps, y: 0, z: 0 }); }
  center() { return { x: this.x + 0.5, y: this.y + 0.5, z: this.z + 0.5 }; }
  bottomCenter() { return { x: this.x + 0.5, y: this.y, z: this.z + 0.5 }; }
  getItemStack(amount = 1) { return this._permutation.getItemStack(amount); }
}

export class Container {
  constructor(size = 36) {
    this.size = size;
    this._slots = new Array(size).fill(undefined);
  }

  get emptySlotsCount() {
    let count = 0;
    for (let i = 0; i < this._slots.length; i += 1) {
      if (!this._slots[i]) count += 1;
    }
    return count;
  }

  getItem(slot) {
    if (slot < 0 || slot >= this.size) return undefined;
    return this._slots[slot];
  }

  setItem(slot, itemStack) {
    if (slot < 0 || slot >= this.size) return;
    this._slots[slot] = itemStack ?? undefined;
  }

  addItem(itemStack) {
    if (!itemStack) return undefined;
    for (let i = 0; i < this.size; i += 1) {
      if (!this._slots[i]) {
        this._slots[i] = itemStack.clone ? itemStack.clone() : itemStack;
        return undefined;
      }
    }
    return itemStack;
  }

  swapItems(slot, otherSlot, otherContainer) {
    const target = otherContainer ?? this;
    const tmp = this.getItem(slot);
    this.setItem(slot, target.getItem(otherSlot));
    target.setItem(otherSlot, tmp);
  }

  moveItem(fromSlot, toSlot, toContainer) {
    const target = toContainer ?? this;
    target.setItem(toSlot, this.getItem(fromSlot));
    this.setItem(fromSlot, undefined);
  }

  transferItem(fromSlot, toContainer) {
    const item = this.getItem(fromSlot);
    if (!item) return undefined;
    const leftover = toContainer.addItem(item);
    this.setItem(fromSlot, leftover);
    return leftover;
  }

  clearAll() {
    this._slots.fill(undefined);
  }
}

// ---------------------------------------------------------------------------
// Entity & Player
// ---------------------------------------------------------------------------

export class Entity {
  constructor(opts = {}) {
    const runtime = getRuntime();
    this.id = String(opts.id ?? `ent_${runtime.nextEntitySeq++}`);
    const rawType = String(opts.typeId ?? "minecraft:entity");
    this.typeId = rawType.includes(":") ? rawType : `minecraft:${rawType}`;
    this.nameTag = String(opts.nameTag ?? "");
    this.dimension = opts.dimension instanceof Dimension
      ? opts.dimension
      : getOrCreateDimension(opts.dimension ?? "minecraft:overworld");
    this.location = normalizeVec3(opts.location, { x: 0, y: 64, z: 0 });
    this._rotation = {
      x: Number(opts.rotation?.x) || 0,
      y: Number(opts.rotation?.y) || 0,
    };
    this._velocity = normalizeVec3(opts.velocity, { x: 0, y: 0, z: 0 });
    this.isValid = opts.isValid !== false;
    this.isSneaking = Boolean(opts.isSneaking);
    this.isSprinting = Boolean(opts.isSprinting);
    this.isClimbing = false;
    this.isFalling = false;
    this.isInWater = false;
    this.isOnGround = true;
    this.isSleeping = false;
    this.isSwimming = false;
    this.fallDistance = 0;
    this.lifetimeState = "Loaded";
    this.target = undefined;
    this.scoreboardIdentity = { id: this.id, displayName: this.nameTag || this.id, type: "Entity" };

    this._tags = new Set(Array.isArray(opts.tags) ? opts.tags.map(String) : []);
    this._families = new Set(Array.isArray(opts.families) ? opts.families.map(String) : []);
    this._effects = new Map();
    this._dynamicProperties = new Map();
    if (opts.dynamicProperties && typeof opts.dynamicProperties === "object") {
      for (const [k, v] of Object.entries(opts.dynamicProperties)) {
        this._dynamicProperties.set(k, cloneDynamicProperty(v));
      }
    }
    this._properties = new Map();
    this._health = {
      typeId: "minecraft:health",
      defaultValue: Number(opts.maxHealth) || 20,
      effectiveMax: Number(opts.maxHealth) || 20,
      effectiveMin: 0,
      currentValue: Number(opts.health ?? opts.maxHealth ?? 20),
      setCurrentValue(val) {
        this.currentValue = Math.max(this.effectiveMin, Math.min(this.effectiveMax, Number(val) || 0));
      },
      resetToDefaultValue() { this.currentValue = this.defaultValue; },
      resetToMaxValue() { this.currentValue = this.effectiveMax; },
      resetToMinValue() { this.currentValue = this.effectiveMin; },
    };
    this._hunger = {
      typeId: "minecraft:player.hunger",
      defaultValue: 20,
      effectiveMax: 20,
      effectiveMin: 0,
      currentValue: 20,
      setCurrentValue(val) { this.currentValue = Math.max(0, Math.min(20, Number(val) || 0)); },
      resetToDefaultValue() { this.currentValue = 20; },
      resetToMaxValue() { this.currentValue = 20; },
      resetToMinValue() { this.currentValue = 0; },
    };
    this._saturation = {
      typeId: "minecraft:player.saturation",
      defaultValue: 5,
      effectiveMax: 20,
      effectiveMin: 0,
      currentValue: 5,
      setCurrentValue(val) { this.currentValue = Math.max(0, Math.min(20, Number(val) || 0)); },
      resetToDefaultValue() { this.currentValue = 5; },
      resetToMaxValue() { this.currentValue = 20; },
      resetToMinValue() { this.currentValue = 0; },
    };
    this._movement = {
      typeId: "minecraft:movement",
      defaultValue: 0.1,
      effectiveMax: 10,
      effectiveMin: 0,
      currentValue: 0.1,
      setCurrentValue(val) { this.currentValue = Number(val) || 0.1; },
      resetToDefaultValue() { this.currentValue = this.defaultValue; },
    };
    this._container = new Container(opts.inventorySize ?? 36);
    this._equipment = new Map();
    this._itemStack = opts.itemStack instanceof ItemStack ? opts.itemStack : undefined;
    this._variant = Number(opts.variant) || 0;
    this._markVariant = Number(opts.markVariant) || 0;
  }

  getHeadLocation() {
    return { x: this.location.x, y: this.location.y + 1.62, z: this.location.z };
  }

  getRotation() {
    return { x: this._rotation.x, y: this._rotation.y };
  }

  setRotation(rotation) {
    if (rotation && typeof rotation === "object") {
      this._rotation.x = Number(rotation.x) || 0;
      this._rotation.y = Number(rotation.y) || 0;
    }
  }

  getViewDirection() {
    const pitch = (this._rotation.x * Math.PI) / 180;
    const yaw = (this._rotation.y * Math.PI) / 180;
    return {
      x: -Math.sin(yaw) * Math.cos(pitch),
      y: -Math.sin(pitch),
      z: Math.cos(yaw) * Math.cos(pitch),
    };
  }

  getVelocity() {
    return { ...this._velocity };
  }

  clearVelocity() {
    this._velocity = { x: 0, y: 0, z: 0 };
  }

  applyImpulse(vec) {
    const v = normalizeVec3(vec, { x: 0, y: 0, z: 0 });
    this._velocity.x += v.x;
    this._velocity.y += v.y;
    this._velocity.z += v.z;
  }

  applyKnockback(horizOrX, vertOrZ, horizStrength, vertStrength) {
    if (horizOrX && typeof horizOrX === "object") {
      this._velocity.x += Number(horizOrX.x) || 0;
      this._velocity.z += Number(horizOrX.z) || 0;
      this._velocity.y += Number(vertOrZ) || 0;
    } else {
      const hs = Number(horizStrength) || 0;
      this._velocity.x += (Number(horizOrX) || 0) * hs;
      this._velocity.z += (Number(vertOrZ) || 0) * hs;
      this._velocity.y += Number(vertStrength) || 0;
    }
  }

  applyDamage(amount, options = {}) {
    const dmg = Math.max(0, Number(amount) || 0);
    this._health.setCurrentValue(this._health.currentValue - dmg);
    getRuntime().emitAction("apply_damage", {
      entity_id: this.id,
      entity_type: this.typeId,
      amount: dmg,
      cause: options?.cause ?? EntityDamageCause.none,
    });
    return true;
  }

  kill() {
    this._health.currentValue = 0;
    if (this.typeId !== "minecraft:player") {
      this.isValid = false;
      getRuntime().entities.delete(this.id);
    }
    getRuntime().emitAction("kill_entity", {
      entity_id: this.id,
      entity_type: this.typeId,
    });
    return true;
  }

  remove() {
    this.isValid = false;
    getRuntime().entities.delete(this.id);
  }

  triggerEvent(eventName) {
    getRuntime().emitAction("trigger_event", {
      entity_id: this.id,
      entity_type: this.typeId,
      event: String(eventName),
    });
  }

  addEffect(effectType, duration, options = {}) {
    const id = typeof effectType === "string" ? effectType : String(effectType?.getName?.() ?? effectType?.id ?? effectType);
    const amp = Math.max(0, Math.floor(Number(options?.amplifier) || 0));
    const dur = Math.max(0, Math.floor(Number(duration) || 0));
    const showParticles = options?.showParticles !== false;
    const effect = { typeId: id, displayName: id, amplifier: amp, duration: dur, isValid: true };
    this._effects.set(id, effect);
    getRuntime().emitAction("add_effect", {
      target_id: this.id,
      target_type: this.typeId,
      effect: id,
      duration: dur,
      amplifier: amp,
      show_particles: showParticles,
    });
    return effect;
  }

  removeEffect(effectType) {
    const id = typeof effectType === "string" ? effectType : String(effectType?.id ?? effectType);
    const existed = this._effects.delete(id);
    getRuntime().emitAction("remove_effect", {
      target_id: this.id,
      target_type: this.typeId,
      effect: id,
    });
    return existed;
  }

  getEffect(effectType) {
    const id = typeof effectType === "string" ? effectType : String(effectType?.id ?? effectType);
    return this._effects.get(id);
  }

  getEffects() {
    return Array.from(this._effects.values());
  }

  addTag(tag) {
    const s = String(tag);
    if (this._tags.has(s)) return false;
    this._tags.add(s);
    return true;
  }

  removeTag(tag) {
    return this._tags.delete(String(tag));
  }

  hasTag(tag) {
    return this._tags.has(String(tag));
  }

  getTags() {
    return Array.from(this._tags);
  }

  getDynamicProperty(id) {
    return cloneDynamicProperty(this._dynamicProperties.get(String(id)));
  }

  setDynamicProperty(id, value) {
    const key = String(id);
    const cloned = cloneDynamicProperty(value);
    if (cloned === undefined) {
      this._dynamicProperties.delete(key);
    } else {
      this._dynamicProperties.set(key, cloned);
    }
    getRuntime().emitAction("dynamic_property", {
      scope: this.typeId === "minecraft:player" ? "player" : "entity",
      target_id: this.id,
      key,
      value: cloned === undefined ? null : cloned,
      removed: cloned === undefined,
    });
  }

  getDynamicPropertyIds() {
    return Array.from(this._dynamicProperties.keys());
  }

  getDynamicPropertyTotalByteCount() {
    return estimateDynamicPropertyBytes(this._dynamicProperties);
  }

  clearDynamicProperties() {
    this._dynamicProperties.clear();
  }

  getProperty(id) { return this._properties.get(String(id)); }
  setProperty(id, value) { this._properties.set(String(id), value); }
  resetProperty(id) { this._properties.delete(String(id)); }
  setOnFire(_seconds, _useEffects) { return true; }
  extinguishFire(_useEffects) { return true; }
  playAnimation(_name, _options) {}

  getComponent(componentId) {
    const id = String(componentId ?? "");
    switch (id) {
      case "minecraft:health":
      case "health":
        return this._health;
      case "minecraft:inventory":
      case "inventory":
        return {
          typeId: "minecraft:inventory",
          container: this._container,
          inventorySize: this._container.size,
          additionalSlotsPerStrength: 0,
          canBeSiphonedFrom: false,
          containerType: "inventory",
          private: false,
          restrictToOwner: false,
        };
      case "minecraft:equippable":
      case "equippable": {
        const self = this;
        return {
          typeId: "minecraft:equippable",
          getEquipment(slot) {
            return self._equipment.get(String(slot));
          },
          setEquipment(slot, itemStack) {
            const key = String(slot);
            if (!itemStack) {
              self._equipment.delete(key);
            } else {
              self._equipment.set(key, itemStack);
            }
            return true;
          },
          getEquipmentSlot(slot) {
            const key = String(slot);
            return {
              getItem: () => self._equipment.get(key),
              setItem: (item) => {
                if (!item) self._equipment.delete(key);
                else self._equipment.set(key, item);
              },
              get typeId() { return self._equipment.get(key)?.typeId; },
              get amount() { return self._equipment.get(key)?.amount ?? 0; },
              hasItem: () => self._equipment.has(key),
            };
          },
        };
      }
      case "minecraft:item":
        return this._itemStack ? { typeId: "minecraft:item", itemStack: this._itemStack } : undefined;
      case "minecraft:movement":
        return this._movement;
      case "minecraft:player.hunger":
        return this._hunger;
      case "minecraft:player.saturation":
        return this._saturation;
      case "minecraft:variant":
        return { typeId: "minecraft:variant", value: this._variant };
      case "minecraft:mark_variant":
        return { typeId: "minecraft:mark_variant", value: this._markVariant };
      case "minecraft:type_family":
        return {
          typeId: "minecraft:type_family",
          getTypeFamilies: () => Array.from(this._families),
          hasTypeFamily: (fam) => this._families.has(String(fam)),
        };
      default:
        return undefined;
    }
  }

  hasComponent(componentId) {
    return this.getComponent(componentId) !== undefined;
  }

  getComponents() {
    return [
      this.getComponent("minecraft:health"),
      this.getComponent("minecraft:inventory"),
      this.getComponent("minecraft:equippable"),
    ];
  }

  teleport(location, options = {}) {
    const dest = normalizeVec3(location, this.location);
    if (options?.dimension) {
      this.dimension = options.dimension instanceof Dimension
        ? options.dimension
        : getOrCreateDimension(options.dimension);
    }
    this.location = dest;
    if (options?.rotation) {
      this.setRotation(options.rotation);
    }
    getRuntime().emitAction("teleport", {
      target_id: this.id,
      target_type: this.typeId,
      dimension: this.dimension.id,
      location: { ...dest },
      rotation: options?.rotation ? { x: Number(options.rotation.x) || 0, y: Number(options.rotation.y) || 0 } : undefined,
      keep_velocity: Boolean(options?.keepVelocity),
    });
  }

  tryTeleport(location, options = {}) {
    this.teleport(location, options);
    return true;
  }

  runCommand(commandString) {
    const cmd = String(commandString ?? "");
    getRuntime().emitAction("run_command", {
      source: this.typeId === "minecraft:player" ? "player" : "entity",
      source_id: this.id,
      dimension: this.dimension.id,
      command: cmd,
    });
    return { successCount: 1 };
  }

  async runCommandAsync(commandString) {
    return this.runCommand(commandString);
  }

  getBlockFromViewDirection(options = {}) {
    return this.dimension.getBlockFromRay(this.getHeadLocation(), this.getViewDirection(), options);
  }

  getEntitiesFromViewDirection(options = {}) {
    return this.dimension.getEntitiesFromRay(this.getHeadLocation(), this.getViewDirection(), options);
  }

  matches(options = {}) {
    return matchesEntityFilter(this, options);
  }
}

export class Player extends Entity {
  constructor(opts = {}) {
    super({ ...opts, typeId: "minecraft:player" });
    this.name = String(opts.name ?? opts.nameTag ?? this.id);
    this.nameTag = this.name;
    this._gameMode = opts.gameMode ?? GameMode.Survival;
    this._isOp = opts.isOp !== undefined ? Boolean(opts.isOp) : true;
    this.selectedSlotIndex = Math.max(0, Math.min(8, Math.floor(Number(opts.selectedSlotIndex) || 0)));
    this.level = Math.max(0, Math.floor(Number(opts.level) || 0));
    this.xpEarnedAtCurrentLevel = 0;
    this.totalXpNeededForNextLevel = 7;
    this.isEmoting = false;
    this.isFlying = false;
    this.isGliding = false;
    this.isJumping = false;
    this._spawnPoint = undefined;
    this._cooldowns = new Map();
    this._hiddenHud = new Set();
    this.clientSystemInfo = { platformType: "Desktop", memoryTier: 4, maxRenderDistance: 16 };
    this.inputInfo = { lastInputModeUsed: "KeyboardAndMouse", touchOnlyAffectsHotbar: false };
    this.inputPermissions = {
      isPermissionCategoryEnabled: () => true,
      setPermissionCategory: () => {},
    };
    this.scoreboardIdentity = { id: this.id, displayName: this.name, type: "Player" };

    const self = this;
    this.onScreenDisplay = {
      setTitle(title, options = {}) {
        const text = serializeMessageText(title);
        const subtitle = options?.subtitle !== undefined ? serializeMessageText(options.subtitle) : undefined;
        getRuntime().emitAction("set_title", {
          player_id: self.id,
          player_name: self.name,
          title: text,
          subtitle,
          fade_in: options?.fadeInDuration ?? 10,
          stay: options?.stayDuration ?? 70,
          fade_out: options?.fadeOutDuration ?? 20,
        });
      },
      updateSubtitle(subtitle) {
        getRuntime().emitAction("set_title", {
          player_id: self.id,
          player_name: self.name,
          subtitle: serializeMessageText(subtitle),
          subtitle_only: true,
        });
      },
      setActionBar(text) {
        getRuntime().emitAction("set_actionbar", {
          player_id: self.id,
          player_name: self.name,
          text: serializeMessageText(text),
        });
      },
      setHudVisibility(visible, hudElements) {
        const list = Array.isArray(hudElements) ? hudElements : Object.values(HudElement);
        for (const el of list) {
          if (visible === HudVisibility.Hide) self._hiddenHud.add(el);
          else self._hiddenHud.delete(el);
        }
      },
      isForcedHidden(hudElement) { return self._hiddenHud.has(hudElement); },
      getHiddenHudElements() { return Array.from(self._hiddenHud); },
      hideAllExcept(hudElements = []) {
        const keep = new Set(hudElements);
        self._hiddenHud = new Set(Object.values(HudElement).filter((el) => !keep.has(el)));
      },
      resetHudElements() { self._hiddenHud.clear(); },
    };

    this.camera = {
      fade(fadeOptions = {}) {
        getRuntime().emitAction("camera_fade", {
          player_id: self.id,
          player_name: self.name,
          fade_color: fadeOptions?.fadeColor ?? { red: 0, green: 0, blue: 0 },
          fade_time: fadeOptions?.fadeTime ?? { fadeInTime: 0.5, holdTime: 0.5, fadeOutTime: 0.5 },
        });
      },
      setCamera(cameraPreset, setOptions = {}) {
        getRuntime().emitAction("camera_set", {
          player_id: self.id,
          player_name: self.name,
          preset: String(cameraPreset),
          options: setOptions && typeof setOptions === "object" ? { ...setOptions } : {},
        });
      },
      clear() {
        getRuntime().emitAction("camera_clear", {
          player_id: self.id,
          player_name: self.name,
        });
      },
    };
  }

  sendMessage(message) {
    getRuntime().emitAction("send_message", {
      target: "player",
      player_id: this.id,
      player_name: this.name,
      message: serializeMessageText(message),
    });
  }

  playSound(soundId, options = {}) {
    getRuntime().emitAction("play_sound", {
      target: "player",
      player_id: this.id,
      player_name: this.name,
      dimension: this.dimension.id,
      sound: String(soundId),
      location: options?.location ? normalizeVec3(options.location) : { ...this.location },
      volume: options?.volume ?? 1.0,
      pitch: options?.pitch ?? 1.0,
    });
  }

  stopSound(_soundId) {}
  stopAllSounds() {}
  playMusic(_trackId, _options) {}
  queueMusic(_trackId, _options) {}
  stopMusic() {}

  getGameMode() { return this._gameMode; }
  setGameMode(gameMode) { this._gameMode = GameMode[gameMode] ?? String(gameMode ?? GameMode.Survival); }
  isOp() { return this._isOp; }
  setOp(isOp) { this._isOp = Boolean(isOp); }

  addLevels(amount) {
    this.level = Math.max(0, this.level + Math.floor(Number(amount) || 0));
    return this.level;
  }

  addExperience(amount) {
    this.xpEarnedAtCurrentLevel = Math.max(0, this.xpEarnedAtCurrentLevel + Math.floor(Number(amount) || 0));
    return this.xpEarnedAtCurrentLevel;
  }

  resetLevel() {
    this.level = 0;
    this.xpEarnedAtCurrentLevel = 0;
  }

  getTotalXp() {
    return this.level * 7 + this.xpEarnedAtCurrentLevel;
  }

  getSpawnPoint() { return this._spawnPoint; }
  setSpawnPoint(spawnPoint) { this._spawnPoint = spawnPoint ? { ...spawnPoint } : undefined; }
  startItemCooldown(category, durationTicks) { this._cooldowns.set(String(category), Number(durationTicks) || 0); }
  getItemCooldown(category) { return this._cooldowns.get(String(category)) ?? 0; }
  eatItem(_itemStack) {}
}

// ---------------------------------------------------------------------------
// Entity Query Filtering & Dimension
// ---------------------------------------------------------------------------

function matchesEntityFilter(entity, options) {
  if (!entity || entity.isValid === false) return false;
  if (!options || typeof options !== "object") return true;

  if (options.type) {
    const want = String(options.type).includes(":") ? String(options.type) : `minecraft:${options.type}`;
    if (entity.typeId !== want) return false;
  }
  if (Array.isArray(options.excludeTypes) && options.excludeTypes.length > 0) {
    const excluded = options.excludeTypes.map((t) => (String(t).includes(":") ? String(t) : `minecraft:${t}`));
    if (excluded.includes(entity.typeId)) return false;
  }
  if (options.name !== undefined && entity.name !== options.name && entity.nameTag !== options.name) {
    return false;
  }
  if (Array.isArray(options.tags)) {
    for (const tag of options.tags) {
      if (!entity.hasTag(tag)) return false;
    }
  }
  if (Array.isArray(options.excludeTags)) {
    for (const tag of options.excludeTags) {
      if (entity.hasTag(tag)) return false;
    }
  }
  if (Array.isArray(options.families)) {
    for (const fam of options.families) {
      if (!entity._families?.has(String(fam))) return false;
    }
  }
  if (options.gameMode !== undefined && typeof entity.getGameMode === "function") {
    const wantMode = GameMode[options.gameMode] ?? options.gameMode;
    if (entity.getGameMode() !== wantMode) return false;
  }
  if (options.location && (options.maxDistance !== undefined || options.minDistance !== undefined)) {
    const ref = normalizeVec3(options.location);
    const dx = entity.location.x - ref.x;
    const dy = entity.location.y - ref.y;
    const dz = entity.location.z - ref.z;
    const dist = Math.hypot(dx, dy, dz);
    if (options.maxDistance !== undefined && dist > Number(options.maxDistance)) return false;
    if (options.minDistance !== undefined && dist < Number(options.minDistance)) return false;
  }
  return true;
}

function applyDistanceLimit(entities, options) {
  if (!options || !options.location) return entities;
  const ref = normalizeVec3(options.location);
  const distSq = (e) => (e.location.x - ref.x) ** 2 + (e.location.y - ref.y) ** 2 + (e.location.z - ref.z) ** 2;
  if (options.closest !== undefined) {
    return entities.sort((a, b) => distSq(a) - distSq(b)).slice(0, Math.max(0, Number(options.closest) || 0));
  }
  if (options.farthest !== undefined) {
    return entities.sort((a, b) => distSq(b) - distSq(a)).slice(0, Math.max(0, Number(options.farthest) || 0));
  }
  return entities;
}

export class Dimension {
  constructor(id) {
    this.id = normalizeDimensionId(id);
    this._blocks = new Map();
    if (this.id === "minecraft:nether") {
      this.heightRange = Object.freeze({ min: 0, max: 128 });
    } else if (this.id === "minecraft:the_end") {
      this.heightRange = Object.freeze({ min: 0, max: 256 });
    } else {
      this.heightRange = Object.freeze({ min: -64, max: 320 });
    }
  }

  _blockKey(loc) {
    const p = floorVec3(loc);
    return `${p.x},${p.y},${p.z}`;
  }

  _storeBlock(loc, permutation) {
    this._blocks.set(this._blockKey(loc), permutation);
  }

  getBlock(location) {
    const p = floorVec3(location);
    const existing = this._blocks.get(`${p.x},${p.y},${p.z}`);
    const defaultId = p.y <= 63 ? "minecraft:stone" : "minecraft:air";
    return new Block(this, p, existing ?? BlockPermutation.resolve(defaultId));
  }

  setBlockType(location, blockType) {
    this.getBlock(location).setType(blockType);
  }

  setBlockPermutation(location, permutation) {
    this.getBlock(location).setPermutation(permutation);
  }

  fillBlocks(volume, block, _options = {}) {
    const perm = block instanceof BlockPermutation
      ? block
      : BlockPermutation.resolve(typeof block === "string" ? block : String(block?.id ?? "minecraft:air"));
    const vol = volume instanceof BlockVolume ? volume : new BlockVolume(volume?.from, volume?.to);
    const cap = vol.getCapacity();
    if (cap <= 4096) {
      for (const loc of vol.getBlockLocationIterator()) {
        this._storeBlock(loc, perm);
      }
    }
    return vol;
  }

  getTopmostBlock(locationXZ, minHeight = 64) {
    const x = Math.floor(Number(locationXZ?.x) || 0);
    const z = Math.floor(Number(locationXZ?.z) || 0);
    const y = Math.floor(Number(minHeight) || 64);
    return this.getBlock({ x, y, z });
  }

  getBlockFromRay(_location, _direction, _options = {}) {
    return undefined;
  }

  getEntitiesFromRay(_location, _direction, _options = {}) {
    return [];
  }

  runCommand(commandString) {
    const cmd = String(commandString ?? "");
    getRuntime().emitAction("run_command", {
      source: "dimension",
      dimension: this.id,
      command: cmd,
    });
    return { successCount: 1 };
  }

  async runCommandAsync(commandString) {
    return this.runCommand(commandString);
  }

  spawnEntity(identifier, location, options = {}) {
    const runtime = getRuntime();
    const loc = normalizeVec3(location);
    const ent = new Entity({
      typeId: String(identifier),
      dimension: this,
      location: loc,
      rotation: options?.initialRotation !== undefined ? { x: 0, y: Number(options.initialRotation) || 0 } : undefined,
    });
    runtime.entities.set(ent.id, ent);
    runtime.emitAction("spawn_entity", {
      entity_id: ent.id,
      type_id: ent.typeId,
      dimension: this.id,
      location: { ...loc },
      spawn_event: options?.spawnEvent,
    });
    return ent;
  }

  spawnItem(itemStack, location) {
    const runtime = getRuntime();
    const loc = normalizeVec3(location);
    const ent = new Entity({
      typeId: "minecraft:item",
      dimension: this,
      location: loc,
      itemStack: itemStack instanceof ItemStack ? itemStack : new ItemStack("minecraft:stone", 1),
    });
    runtime.entities.set(ent.id, ent);
    runtime.emitAction("spawn_entity", {
      entity_id: ent.id,
      type_id: "minecraft:item",
      dimension: this.id,
      location: { ...loc },
      item: { type_id: ent._itemStack.typeId, amount: ent._itemStack.amount },
    });
    return ent;
  }

  spawnParticle(effectName, location, molangVariables) {
    const loc = normalizeVec3(location);
    getRuntime().emitAction("spawn_particle", {
      dimension: this.id,
      effect: String(effectName),
      location: { ...loc },
      variables: molangVariables?.toJSON ? molangVariables.toJSON() : undefined,
    });
  }

  playSound(soundId, location, options = {}) {
    const loc = normalizeVec3(location);
    getRuntime().emitAction("play_sound", {
      target: "dimension",
      dimension: this.id,
      sound: String(soundId),
      location: { ...loc },
      volume: options?.volume ?? 1.0,
      pitch: options?.pitch ?? 1.0,
    });
  }

  getEntities(options = {}) {
    const runtime = getRuntime();
    const results = [];
    for (const player of runtime.players.values()) {
      if (player.dimension.id === this.id && matchesEntityFilter(player, options)) {
        results.push(player);
      }
    }
    for (const ent of runtime.entities.values()) {
      if (ent.dimension.id === this.id && matchesEntityFilter(ent, options)) {
        results.push(ent);
      }
    }
    return applyDistanceLimit(results, options);
  }

  getPlayers(options = {}) {
    const runtime = getRuntime();
    const results = [];
    for (const player of runtime.players.values()) {
      if (player.dimension.id === this.id && matchesEntityFilter(player, options)) {
        results.push(player);
      }
    }
    return applyDistanceLimit(results, options);
  }

  getEntitiesAtBlockLocation(location) {
    const target = floorVec3(location);
    return this.getEntities().filter((e) => {
      const p = floorVec3(e.location);
      return p.x === target.x && p.y === target.y && p.z === target.z;
    });
  }

  createExplosion(location, radius, options = {}) {
    getRuntime().emitAction("run_command", {
      source: "dimension",
      dimension: this.id,
      command: `explosion ${location?.x ?? 0} ${location?.y ?? 0} ${location?.z ?? 0} ${radius ?? 3}`,
      breaks_blocks: options?.breaksBlocks !== false,
    });
    return true;
  }

  containsBlock() { return false; }
  setWeather() {}
  isChunkLoaded() { return true; }
}

export function getOrCreateDimension(dimId) {
  const runtime = getRuntime();
  const norm = normalizeDimensionId(dimId);
  let dim = runtime.dimensions.get(norm);
  if (!dim) {
    dim = new Dimension(norm);
    runtime.dimensions.set(norm, dim);
  }
  return dim;
}

// ---------------------------------------------------------------------------
// Event Signal Containers (explicit Bedrock 2.0.0 signals + Proxy fallback)
// ---------------------------------------------------------------------------

function createEventContainer(prefix, knownNames) {
  const signals = Object.create(null);
  for (const name of knownNames) {
    signals[name] = new EventSignal(`${prefix}.${name}`);
  }
  return new Proxy(signals, {
    get(target, prop) {
      if (typeof prop !== "string") return target[prop];
      if (prop in target) return target[prop];
      if (prop === "toJSON" || prop === "then" || prop === "valueOf") return undefined;
      const sig = new EventSignal(`${prefix}.${prop}`);
      target[prop] = sig;
      return sig;
    },
  });
}

const worldAfterEvents = createEventContainer("world.afterEvents", [
  "playerSpawn",
  "playerJoin",
  "playerLeave",
  "chatSend",
  "playerBreakBlock",
  "playerPlaceBlock",
  "playerInteractWithBlock",
  "playerInteractWithEntity",
  "playerDimensionChange",
  "playerGameModeChange",
  "playerEmote",
  "itemUse",
  "itemStartUse",
  "itemStopUse",
  "itemReleaseUse",
  "itemCompleteUse",
  "entitySpawn",
  "entityLoad",
  "entityRemove",
  "entityHitEntity",
  "entityHitBlock",
  "entityHurt",
  "entityDie",
  "entityHealthChanged",
  "effectAdd",
  "worldLoad",
  "weatherChange",
  "gameRuleChange",
  "explosion",
  "blockExplode",
  "buttonPush",
  "leverAction",
  "pressurePlatePush",
  "pressurePlatePop",
  "tripWireTrip",
  "projectileHitEntity",
  "projectileHitBlock",
  "dataDrivenEntityTrigger",
  "pistonActivate",
  "targetBlockHit",
]);

const worldBeforeEvents = createEventContainer("world.beforeEvents", [
  "chatSend",
  "playerBreakBlock",
  "playerPlaceBlock",
  "playerInteractWithBlock",
  "playerInteractWithEntity",
  "playerLeave",
  "playerGameModeChange",
  "itemUse",
  "itemUseOn",
  "entityRemove",
  "explosion",
  "effectAdd",
  "weatherChange",
  "worldInitialize",
]);

const systemAfterEvents = createEventContainer("system.afterEvents", [
  "scriptEventReceive",
]);

const systemBeforeEvents = createEventContainer("system.beforeEvents", [
  "startup",
  "watchdogTerminate",
]);

// ---------------------------------------------------------------------------
// World & Scoreboard Singletons
// ---------------------------------------------------------------------------

const defaultGameRules = {
  commandBlockOutput: true,
  commandBlocksEnabled: true,
  doDaylightCycle: true,
  doEntityDrops: true,
  doFireTick: true,
  doImmediateRespawn: false,
  doInsomnia: true,
  doLimitedCrafting: false,
  doMobLoot: true,
  doMobSpawning: true,
  doTileDrops: true,
  doWeatherCycle: true,
  drowningDamage: true,
  fallDamage: true,
  fireDamage: true,
  freezeDamage: true,
  functionCommandLimit: 10000,
  keepInventory: false,
  locatorBar: true,
  maxCommandChainLength: 65536,
  mobGriefing: true,
  naturalRegeneration: true,
  playersSleepingPercentage: 100,
  projectilesCanBreakBlocks: true,
  pvp: true,
  randomTickSpeed: 1,
  recipesUnlock: true,
  respawnBlocksExplode: true,
  sendCommandFeedback: true,
  showBorderEffect: true,
  showCoordinates: false,
  showDaysPlayed: false,
  showDeathMessages: true,
  showRecipeMessages: true,
  showTags: true,
  spawnRadius: 5,
  tntExplodes: true,
  tntExplosionDropDecay: false,
};

class ScoreboardObjective {
  constructor(id, displayName) {
    this.id = id;
    this.displayName = displayName ?? id;
    this._scores = new Map();
  }
  isValid() { return true; }
  _key(participant) {
    if (typeof participant === "string") return participant;
    return String(participant?.id ?? participant?.displayName ?? participant);
  }
  getScore(participant) { return this._scores.get(this._key(participant)); }
  hasParticipant(participant) { return this._scores.has(this._key(participant)); }
  setScore(participant, score) { this._scores.set(this._key(participant), Math.floor(Number(score) || 0)); }
  addScore(participant, delta) {
    const next = (this.getScore(participant) ?? 0) + Math.floor(Number(delta) || 0);
    this.setScore(participant, next);
    return next;
  }
  removeParticipant(participant) { return this._scores.delete(this._key(participant)); }
  getParticipants() { return Array.from(this._scores.keys()).map((id) => ({ id, displayName: id })); }
  getScores() {
    return Array.from(this._scores.entries()).map(([id, score]) => ({
      participant: { id, displayName: id },
      score,
    }));
  }
}

const scoreboard = {
  getObjective(objectiveId) {
    return getRuntime().scoreboardObjectives.get(String(objectiveId));
  },
  getObjectives() {
    return Array.from(getRuntime().scoreboardObjectives.values());
  },
  addObjective(objectiveId, displayName) {
    const id = String(objectiveId);
    const obj = new ScoreboardObjective(id, displayName);
    getRuntime().scoreboardObjectives.set(id, obj);
    return obj;
  },
  removeObjective(objectiveId) {
    const id = typeof objectiveId === "string" ? objectiveId : String(objectiveId?.id ?? "");
    return getRuntime().scoreboardObjectives.delete(id);
  },
  getObjectiveAtDisplaySlot(slotId) {
    const entry = getRuntime().scoreboardDisplaySlots.get(String(slotId));
    if (!entry) return undefined;
    const objective = getRuntime().scoreboardObjectives.get(entry.objectiveId);
    return objective ? { objective, sortOrder: entry.sortOrder } : undefined;
  },
  setObjectiveAtDisplaySlot(slotId, settings) {
    const obj = settings?.objective;
    if (!obj) return undefined;
    getRuntime().scoreboardDisplaySlots.set(String(slotId), {
      objectiveId: obj.id,
      sortOrder: settings.sortOrder ?? 0,
    });
    return obj;
  },
  clearObjectiveAtDisplaySlot(slotId) {
    const prev = this.getObjectiveAtDisplaySlot(slotId);
    getRuntime().scoreboardDisplaySlots.delete(String(slotId));
    return prev?.objective;
  },
};

export const world = {
  afterEvents: worldAfterEvents,
  beforeEvents: worldBeforeEvents,
  gameRules: defaultGameRules,
  scoreboard,

  sendMessage(message) {
    getRuntime().emitAction("send_message", {
      target: "all",
      message: serializeMessageText(message),
    });
  },

  getAllPlayers() {
    return Array.from(getRuntime().players.values()).filter((p) => p.isValid !== false);
  },

  getPlayers(options = {}) {
    const players = this.getAllPlayers().filter((p) => matchesEntityFilter(p, options));
    return applyDistanceLimit(players, options);
  },

  getDimension(dimensionId) {
    return getOrCreateDimension(dimensionId);
  },

  getEntity(entityId) {
    const runtime = getRuntime();
    const id = String(entityId);
    return runtime.players.get(id) ?? runtime.entities.get(id);
  },

  getDynamicProperty(identifier) {
    return cloneDynamicProperty(getRuntime().worldDynamicProperties.get(String(identifier)));
  },

  setDynamicProperty(identifier, value) {
    const runtime = getRuntime();
    const key = String(identifier);
    const cloned = cloneDynamicProperty(value);
    if (cloned === undefined) {
      runtime.worldDynamicProperties.delete(key);
    } else {
      runtime.worldDynamicProperties.set(key, cloned);
    }
    runtime.emitAction("dynamic_property", {
      scope: "world",
      key,
      value: cloned === undefined ? null : cloned,
      removed: cloned === undefined,
    });
  },

  getDynamicPropertyIds() {
    return Array.from(getRuntime().worldDynamicProperties.keys());
  },

  getDynamicPropertyTotalByteCount() {
    return estimateDynamicPropertyBytes(getRuntime().worldDynamicProperties);
  },

  clearDynamicProperties() {
    getRuntime().worldDynamicProperties.clear();
  },

  getTimeOfDay() {
    return getRuntime().timeOfDay;
  },

  setTimeOfDay(timeOfDay) {
    const t = ((Math.floor(Number(timeOfDay) || 0) % 24000) + 24000) % 24000;
    getRuntime().timeOfDay = t;
    getRuntime().emitAction("set_time", { time_of_day: t });
  },

  getAbsoluteTime() {
    return getRuntime().absoluteTime;
  },

  setAbsoluteTime(absoluteTime) {
    const t = Math.max(0, Math.floor(Number(absoluteTime) || 0));
    getRuntime().absoluteTime = t;
    getRuntime().timeOfDay = t % 24000;
  },

  getDay() {
    return Math.floor(getRuntime().absoluteTime / 24000);
  },

  getDefaultSpawnLocation() {
    return { ...getRuntime().defaultSpawnLocation };
  },

  setDefaultSpawnLocation(location) {
    getRuntime().defaultSpawnLocation = normalizeVec3(location, { x: 0, y: 64, z: 0 });
  },

  playSound(soundId, location, options = {}) {
    const loc = normalizeVec3(location, { x: 0, y: 64, z: 0 });
    getRuntime().emitAction("play_sound", {
      target: "world",
      sound: String(soundId),
      location: { ...loc },
      volume: options?.volume ?? 1.0,
      pitch: options?.pitch ?? 1.0,
    });
  },

  playMusic() {},
  queueMusic() {},
  stopMusic() {},
  getDifficulty() { return getRuntime().difficulty; },
  setDifficulty(d) { getRuntime().difficulty = String(d ?? "Normal"); },
  getMoonPhase() { return getRuntime().moonPhase; },
  structureManager: {
    get: () => undefined,
    getWorldStructureIds: () => [],
    place: () => {},
    delete: () => false,
  },
};

// ---------------------------------------------------------------------------
// System Singleton
// ---------------------------------------------------------------------------

export const system = {
  afterEvents: systemAfterEvents,
  beforeEvents: systemBeforeEvents,

  get currentTick() {
    return getRuntime().currentTick;
  },

  run(callback) {
    return getRuntime().scheduleTask("run", callback, 1, 0);
  },

  runTimeout(callback, tickDelay = 1) {
    return getRuntime().scheduleTask("runTimeout", callback, tickDelay, 0);
  },

  runInterval(callback, tickInterval = 1) {
    const interval = Math.max(1, Math.floor(Number.isFinite(Number(tickInterval)) ? Number(tickInterval) : 1));
    return getRuntime().scheduleTask("runInterval", callback, interval, interval);
  },

  clearRun(runId) {
    getRuntime().clearTask(runId);
  },

  runJob(generator) {
    return getRuntime().scheduleJob(generator);
  },

  clearJob(jobId) {
    getRuntime().clearJob(jobId);
  },

  waitTicks(ticks = 1) {
    return new Promise((resolve) => {
      getRuntime().scheduleTask("waitTicks", () => resolve(undefined), ticks, 0);
    });
  },

  sendScriptEvent(messageId, message = "") {
    const ev = {
      id: String(messageId),
      message: String(message),
      sourceType: ScriptEventSource.Server,
      sourceEntity: undefined,
      sourceBlock: undefined,
      initiator: undefined,
    };
    getRuntime().emitAction("script_event", { id: ev.id, message: ev.message });
    systemAfterEvents.scriptEventReceive.fire(ev);
  },
};

// Pre-seed the 3 vanilla Bedrock dimensions.
getOrCreateDimension("minecraft:overworld");
getOrCreateDimension("minecraft:nether");
getOrCreateDimension("minecraft:the_end");

export default {
  world,
  system,
  Dimension,
  Player,
  Entity,
  ItemStack,
  Block,
  BlockPermutation,
  BlockVolume,
  Container,
  MolangVariableMap,
  GameMode,
  EntityDamageCause,
  EntityComponentTypes,
  ItemComponentTypes,
  BlockComponentTypes,
  DisplaySlotId,
  EquipmentSlot,
  EasingType,
  HudElement,
  HudVisibility,
  InputPermissionCategory,
  WatchdogTerminateReason,
  ScriptEventSource,
  TimeOfDay,
  WeatherType,
  Direction,
  StructureRotation,
  StructureMirrorAxis,
  ItemLockMode,
  EntityInitializationCause,
  TicksPerSecond,
};
