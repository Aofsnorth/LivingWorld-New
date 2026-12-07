#!/usr/bin/env node
/**
 * LivingWorld Executable Node.js v26 Bedrock Script API Sidecar Host
 * (`lw.js_script_host`, ABI v1 — `src/native/lw_ext_bridge.h`).
 *
 * Wire framing (strict C99 ABI v1):
 *   - 4-byte unsigned little-endian length prefix (`writeUInt32LE`), range 1..16384 bytes
 *   - Compact UTF-8 JSON envelope with NO trailing `\n` inside length:
 *     {"abi":1,"type":"<msg_type>","seq":<int>,"provider":"lw.js_script_host","body":{...}}
 *
 * Transports:
 *   node js_host.mjs                      # default binary-framed stdio IPC
 *   node js_host.mjs --tcp 127.0.0.1:0    # binary-framed TCP IPC (0 = ephemeral port)
 */

import fs from "node:fs";
import net from "node:net";
import path from "node:path";
import { fileURLToPath, pathToFileURL } from "node:url";

import { installMinecraftModuleHooks, registerAddonRoot } from "./loader.mjs";
import {
  BlockPermutation,
  Entity,
  ItemStack,
  Player,
  ScriptEventSource,
  getOrCreateDimension,
  system,
  world,
} from "./minecraft_server_shim.mjs";
import {
  flushMicrotasks,
  getRuntime,
  normalizeVec3,
} from "./runtime_bridge.mjs";

export const ABI_VERSION = 1;
export const PROVIDER_ID = "lw.js_script_host";
export const HOST_VERSION = "1.0.0";
export const MIN_FRAME_BYTES = 1;
export const MAX_FRAME_BYTES = 16384;
export const FRAME_HEADER_BYTES = 4;
const MAX_TICK_STEPS_PER_RPC = 200;

const SUPPORTED_MESSAGES = Object.freeze([
  "hello",
  "ping",
  "load_addon",
  "list_addons",
  "dispatch_event",
  "tick",
  "get_state",
  "shutdown",
]);

const utf8Decoder = new TextDecoder("utf-8", { fatal: true });
const HOOK_MODE = installMinecraftModuleHooks();

// Redirect addon console output away from stdout so stdio binary frames are never corrupted.
let debugStderr = false;
function installConsoleIsolation() {
  const runtime = getRuntime();
  const bindLevel = (level) => (...args) => {
    runtime.recordLog(level, args);
    if (debugStderr) {
      const text = args.map((a) => (typeof a === "string" ? a : String(a))).join(" ");
      process.stderr.write(`[${PROVIDER_ID}:${level}] ${text}\n`);
    }
  };
  console.log = bindLevel("log");
  console.info = bindLevel("info");
  console.debug = bindLevel("debug");
  console.warn = bindLevel("warn");
  console.error = bindLevel("error");
}

// ---------------------------------------------------------------------------
// ABI v1 Wire Framing (`lw_ext_bridge.h`)
// ---------------------------------------------------------------------------

function serializeEnvelopeRaw(msgType, body, seq) {
  const envelope = {
    abi: ABI_VERSION,
    type: msgType,
    seq: Number.isInteger(seq) ? seq : 0,
    provider: PROVIDER_ID,
    body,
  };
  const json = JSON.stringify(envelope);
  const payload = Buffer.from(json, "utf8");
  if (payload.length > 0 && payload[payload.length - 1] === 0x0a) {
    throw new Error("Encoded envelope must not end with trailing newline");
  }
  return payload;
}

function truncateString(s, maxLen) {
  if (typeof s !== "string" || s.length <= maxLen) return s;
  return `${s.slice(0, maxLen)}…`;
}

function compactAction(action) {
  const copy = { ...action };
  if (typeof copy.body === "string") copy.body = truncateString(copy.body, 256);
  if (typeof copy.message === "string") copy.message = truncateString(copy.message, 256);
  if (typeof copy.title === "string") copy.title = truncateString(copy.title, 128);
  if (typeof copy.command === "string") copy.command = truncateString(copy.command, 256);
  if (Array.isArray(copy.buttons) && copy.buttons.length > 16) {
    copy.buttons_total = copy.buttons.length;
    copy.buttons = copy.buttons.slice(0, 16);
  }
  return copy;
}

/**
 * Encode an ABI v1 frame guaranteed to stay within `1..16384` payload bytes.
 * If an addon emits >16 KiB of actions/logs in a single RPC call, trims logs
 * first and then caps `actions` with explicit `actions_truncated` metadata.
 */
export function encodeBoundedFrame(msgType, body, seq = 0) {
  let payload = serializeEnvelopeRaw(msgType, body, seq);
  if (payload.length <= MAX_FRAME_BYTES) {
    const frame = Buffer.allocUnsafe(FRAME_HEADER_BYTES + payload.length);
    frame.writeUInt32LE(payload.length, 0);
    payload.copy(frame, FRAME_HEADER_BYTES);
    return frame;
  }

  const trimmed = { ...body };

  if (Array.isArray(trimmed.warnings) && trimmed.warnings.length > 0) {
    trimmed.warnings_total = trimmed.warnings.length;
    trimmed.warnings = trimmed.warnings.slice(0, 8).map((w) => ({
      level: w.level,
      message: truncateString(w.message, 160),
    }));
    payload = serializeEnvelopeRaw(msgType, trimmed, seq);
  }

  if (payload.length > MAX_FRAME_BYTES && Array.isArray(trimmed.errors) && trimmed.errors.length > 0) {
    trimmed.errors_total = trimmed.errors.length;
    trimmed.errors = trimmed.errors.slice(0, 8).map((e) => ({
      source: e.source,
      message: truncateString(e.message, 160),
    }));
    payload = serializeEnvelopeRaw(msgType, trimmed, seq);
  }

  if (payload.length > MAX_FRAME_BYTES && Array.isArray(trimmed.actions)) {
    const total = trimmed.actions.length + (Number(trimmed.actions_dropped) || 0);
    const compacted = trimmed.actions.map(compactAction);
    trimmed.actions_total = total;
    trimmed.actions_truncated = true;
    let keep = compacted.length;
    while (keep > 0) {
      trimmed.actions = compacted.slice(0, keep);
      trimmed.actions_dropped = total - keep;
      payload = serializeEnvelopeRaw(msgType, trimmed, seq);
      if (payload.length <= MAX_FRAME_BYTES) break;
      keep = Math.floor(keep * 0.6);
    }
    if (payload.length > MAX_FRAME_BYTES) {
      trimmed.actions = [];
      trimmed.actions_dropped = total;
      payload = serializeEnvelopeRaw(msgType, trimmed, seq);
    }
  }

  if (payload.length > MAX_FRAME_BYTES) {
    payload = serializeEnvelopeRaw("error", {
      ok: false,
      code: "RESPONSE_TOO_LARGE",
      message: `Response for ${msgType} exceeded ${MAX_FRAME_BYTES} bytes`,
    }, seq);
  }

  const frame = Buffer.allocUnsafe(FRAME_HEADER_BYTES + payload.length);
  frame.writeUInt32LE(payload.length, 0);
  payload.copy(frame, FRAME_HEADER_BYTES);
  return frame;
}

/**
 * Stateful streaming ABI v1 frame decoder.
 * Rejects `len==0`, `len>16384`, trailing `\n`, invalid UTF-8, malformed JSON,
 * and schema violations without throwing uncaught exceptions or buffering >16 KiB.
 */
class FrameStreamDecoder {
  constructor() {
    this._buf = Buffer.alloc(0);
    this.desynced = false;
  }

  /**
   * Append incoming bytes and extract all complete valid frames or protocol errors.
   * @returns {Array<{ ok: true, envelope: object } | { ok: false, fatal: boolean, code: string, message: string, seq: number }>}
   */
  push(chunk) {
    if (this.desynced || !chunk || chunk.length === 0) {
      return [];
    }
    this._buf = this._buf.length === 0 ? Buffer.from(chunk) : Buffer.concat([this._buf, chunk]);
    const events = [];

    while (this._buf.length >= FRAME_HEADER_BYTES) {
      const len = this._buf.readUInt32LE(0);

      if (len < MIN_FRAME_BYTES) {
        // Consume 4-byte zero-length header; stream stays synchronized.
        this._buf = this._buf.subarray(FRAME_HEADER_BYTES);
        events.push({
          ok: false,
          fatal: false,
          code: "INVALID_FRAME_LENGTH",
          message: `Invalid ABI v1 frame length ${len} (expected ${MIN_FRAME_BYTES}..${MAX_FRAME_BYTES})`,
          seq: 0,
        });
        continue;
      }

      if (len > MAX_FRAME_BYTES) {
        // Do NOT buffer oversized payloads; mark connection desynced cleanly.
        this._buf = Buffer.alloc(0);
        this.desynced = true;
        events.push({
          ok: false,
          fatal: true,
          code: "FRAME_TOO_LARGE",
          message: `Frame length ${len} exceeds ABI v1 max ${MAX_FRAME_BYTES} bytes`,
          seq: 0,
        });
        break;
      }

      const totalNeeded = FRAME_HEADER_BYTES + len;
      if (this._buf.length < totalNeeded) {
        break;
      }

      const payload = this._buf.subarray(FRAME_HEADER_BYTES, totalNeeded);
      this._buf = this._buf.subarray(totalNeeded);

      if (payload[payload.length - 1] === 0x0a) {
        events.push({
          ok: false,
          fatal: false,
          code: "TRAILING_NEWLINE",
          message: "Frame payload must not end with trailing newline inside length",
          seq: 0,
        });
        continue;
      }

      let text;
      try {
        text = utf8Decoder.decode(payload);
      } catch (err) {
        events.push({
          ok: false,
          fatal: false,
          code: "MALFORMED_UTF8",
          message: `Invalid UTF-8 payload: ${err.message}`,
          seq: 0,
        });
        continue;
      }

      let obj;
      try {
        obj = JSON.parse(text);
      } catch (err) {
        events.push({
          ok: false,
          fatal: false,
          code: "MALFORMED_JSON",
          message: `Malformed JSON payload: ${err.message}`,
          seq: 0,
        });
        continue;
      }

      if (!obj || typeof obj !== "object" || Array.isArray(obj)) {
        events.push({
          ok: false,
          fatal: false,
          code: "INVALID_ENVELOPE",
          message: "Envelope must be a JSON object",
          seq: 0,
        });
        continue;
      }

      const seq = Number.isInteger(obj.seq) ? obj.seq : 0;

      if (obj.abi !== ABI_VERSION) {
        events.push({
          ok: false,
          fatal: false,
          code: "INVALID_ENVELOPE",
          message: `Unsupported ABI version: ${JSON.stringify(obj.abi)} (expected ${ABI_VERSION})`,
          seq,
        });
        continue;
      }

      if (typeof obj.type !== "string" || obj.type.length === 0) {
        events.push({
          ok: false,
          fatal: false,
          code: "INVALID_ENVELOPE",
          message: "Envelope missing non-empty string 'type'",
          seq,
        });
        continue;
      }

      if (!Number.isInteger(obj.seq)) {
        events.push({
          ok: false,
          fatal: false,
          code: "INVALID_ENVELOPE",
          message: "Envelope missing integer 'seq'",
          seq: 0,
        });
        continue;
      }

      if (!obj.body || typeof obj.body !== "object" || Array.isArray(obj.body)) {
        events.push({
          ok: false,
          fatal: false,
          code: "INVALID_ENVELOPE",
          message: "Envelope missing object 'body'",
          seq,
        });
        continue;
      }

      events.push({ ok: true, envelope: obj });
    }

    return events;
  }

  hasPartialBytes() {
    return this._buf.length > 0;
  }
}

// ---------------------------------------------------------------------------
// Entity / Event Object Helpers
// ---------------------------------------------------------------------------

function resolvePlayer(spec) {
  const runtime = getRuntime();
  if (!spec || typeof spec !== "object") {
    const id = typeof spec === "string" && spec ? spec : "player_1";
    let existing = runtime.players.get(id);
    if (!existing) {
      existing = new Player({ id, name: id });
      runtime.players.set(id, existing);
    }
    return existing;
  }

  const id = String(spec.id ?? spec.name ?? "player_1");
  let player = runtime.players.get(id);
  if (!player) {
    player = new Player({
      id,
      name: spec.name ?? id,
      dimension: spec.dimension ?? "minecraft:overworld",
      location: spec.location ?? { x: 0, y: 64, z: 0 },
      rotation: spec.rotation,
      gameMode: spec.gameMode,
      isOp: spec.isOp,
      tags: spec.tags,
      health: spec.health,
      maxHealth: spec.maxHealth,
      dynamicProperties: spec.dynamicProperties,
      selectedSlotIndex: spec.selectedSlotIndex,
      level: spec.level,
    });
    runtime.players.set(id, player);
  } else {
    if (spec.name !== undefined) {
      player.name = String(spec.name);
      player.nameTag = player.name;
    }
    if (spec.dimension !== undefined) {
      player.dimension = getOrCreateDimension(spec.dimension);
    }
    if (spec.location !== undefined) {
      player.location = normalizeVec3(spec.location, player.location);
    }
    if (spec.rotation !== undefined) {
      player.setRotation(spec.rotation);
    }
    if (spec.gameMode !== undefined) {
      player.setGameMode(spec.gameMode);
    }
    if (spec.isOp !== undefined) {
      player.setOp(spec.isOp);
    }
    if (Array.isArray(spec.tags)) {
      for (const t of spec.tags) player.addTag(t);
    }
    player.isValid = true;
  }

  if (spec.mainhand) {
    const item = resolveItemStack(spec.mainhand);
    player.getComponent("minecraft:equippable").setEquipment("Mainhand", item);
    player.getComponent("minecraft:inventory").container.setItem(player.selectedSlotIndex, item);
  }

  return player;
}

function resolveEntity(spec) {
  const runtime = getRuntime();
  if (!spec) return undefined;
  if (typeof spec === "string") {
    return runtime.players.get(spec) ?? runtime.entities.get(spec) ?? new Entity({ id: spec, typeId: "minecraft:entity" });
  }
  const typeId = String(spec.typeId ?? (spec.name && !spec.type ? "minecraft:player" : (spec.type ?? "minecraft:entity")));
  if (typeId === "minecraft:player" || typeId === "player") {
    return resolvePlayer(spec);
  }
  const id = spec.id !== undefined ? String(spec.id) : undefined;
  if (id && runtime.entities.has(id)) {
    const existing = runtime.entities.get(id);
    if (spec.location) existing.location = normalizeVec3(spec.location, existing.location);
    if (spec.dimension) existing.dimension = getOrCreateDimension(spec.dimension);
    return existing;
  }
  const ent = new Entity({
    id,
    typeId,
    nameTag: spec.nameTag ?? spec.name ?? "",
    dimension: spec.dimension ?? "minecraft:overworld",
    location: spec.location ?? { x: 0, y: 64, z: 0 },
    tags: spec.tags,
    families: spec.families,
    health: spec.health,
    maxHealth: spec.maxHealth,
  });
  runtime.entities.set(ent.id, ent);
  return ent;
}

function resolveItemStack(spec) {
  if (!spec) return undefined;
  if (typeof spec === "string") return new ItemStack(spec, 1);
  if (typeof spec === "object") {
    const item = new ItemStack(spec.typeId ?? spec.id ?? "minecraft:stone", spec.amount ?? 1);
    if (spec.nameTag !== undefined) item.nameTag = String(spec.nameTag);
    if (Array.isArray(spec.lore)) item.setLore(spec.lore);
    return item;
  }
  return undefined;
}

function resolveBlock(spec, fallbackDim) {
  const dim = getOrCreateDimension(spec?.dimension ?? fallbackDim?.id ?? "minecraft:overworld");
  const loc = spec?.location ?? { x: spec?.x ?? 0, y: spec?.y ?? 64, z: spec?.z ?? 0 };
  if (spec?.typeId || spec?.id) {
    const perm = BlockPermutation.resolve(spec.typeId ?? spec.id, spec.states ?? {});
    dim._storeBlock(loc, perm);
  }
  return dim.getBlock(loc);
}

// ---------------------------------------------------------------------------
// Addon Discovery & Loading
// ---------------------------------------------------------------------------

function resolveManifestPath(rawPath) {
  if (typeof rawPath !== "string" || rawPath.trim().length === 0) {
    return { ok: false, code: "INVALID_ARG", message: "load_addon requires non-empty 'path' or 'manifest_path'" };
  }
  const resolved = path.resolve(rawPath);
  if (!fs.existsSync(resolved)) {
    return { ok: false, code: "NOT_FOUND", message: `Addon path does not exist: ${rawPath}` };
  }
  const stat = fs.statSync(resolved);
  if (stat.isFile()) {
    return { ok: true, manifestPath: resolved, packDir: path.dirname(resolved) };
  }
  const direct = path.join(resolved, "manifest.json");
  if (fs.existsSync(direct) && fs.statSync(direct).isFile()) {
    return { ok: true, manifestPath: direct, packDir: resolved };
  }
  const nestedBp = path.join(resolved, "behavior_pack", "manifest.json");
  if (fs.existsSync(nestedBp) && fs.statSync(nestedBp).isFile()) {
    return { ok: true, manifestPath: nestedBp, packDir: path.dirname(nestedBp) };
  }
  return { ok: false, code: "MANIFEST_NOT_FOUND", message: `No manifest.json found under ${rawPath}` };
}

function isPathInsideDir(targetPath, rootDir) {
  const rel = path.relative(path.resolve(rootDir), path.resolve(targetPath));
  return rel !== "" && !rel.startsWith("..") && !path.isAbsolute(rel);
}

function measureScriptTree(scriptsDir) {
  let files = 0;
  let bytes = 0;
  if (!fs.existsSync(scriptsDir)) return { files, bytes };
  const stack = [scriptsDir];
  while (stack.length > 0) {
    const dir = stack.pop();
    for (const entry of fs.readdirSync(dir, { withFileTypes: true })) {
      const full = path.join(dir, entry.name);
      if (entry.isDirectory()) {
        stack.push(full);
      } else if (entry.isFile() && /\.(?:m?js)$/.test(entry.name)) {
        files += 1;
        bytes += fs.statSync(full).size;
      }
    }
  }
  return { files, bytes };
}

function extractMissingSymbol(err) {
  const msg = String(err?.message ?? err ?? "");
  const named = msg.match(/does not provide an export named ['"]([^'"]+)['"]/);
  if (named) return { kind: "missing_export", symbol: named[1], detail: msg };
  const mod = msg.match(/Cannot find (?:package|module) ['"]([^'"]+)['"]/);
  if (mod) return { kind: "missing_module", symbol: mod[1], detail: msg };
  return null;
}

let reloadCounter = 0;

// ---------------------------------------------------------------------------
// RPC Message Handlers
// ---------------------------------------------------------------------------

async function handleLoadAddon(body) {
  const runtime = getRuntime();
  const inputPath = body.manifest_path ?? body.path ?? body.dir;
  const located = resolveManifestPath(inputPath);
  if (!located.ok) {
    return ["load_addon_result", { ok: false, code: located.code, message: located.message, actions: [], errors: [], warnings: [] }];
  }

  let manifest;
  try {
    manifest = JSON.parse(fs.readFileSync(located.manifestPath, "utf8"));
  } catch (err) {
    return ["load_addon_result", {
      ok: false,
      code: "INVALID_MANIFEST",
      message: `Failed to parse manifest.json: ${err.message}`,
      actions: [],
      errors: [],
      warnings: [],
    }];
  }

  const modules = Array.isArray(manifest.modules) ? manifest.modules : [];
  const scriptMod = modules.find((m) => m && m.type === "script" && typeof m.entry === "string" && m.entry.trim().length > 0);
  if (!scriptMod) {
    return ["load_addon_result", {
      ok: false,
      code: "NO_SCRIPT_MODULE",
      message: "manifest.json contains no module with type='script' and entry",
      actions: [],
      errors: [],
      warnings: [],
    }];
  }

  const entryAbs = path.resolve(located.packDir, scriptMod.entry);
  if (!isPathInsideDir(entryAbs, located.packDir)) {
    return ["load_addon_result", {
      ok: false,
      code: "PATH_TRAVERSAL",
      message: `Script entry escapes pack root: ${scriptMod.entry}`,
      actions: [],
      errors: [],
      warnings: [],
    }];
  }
  if (!fs.existsSync(entryAbs) || !fs.statSync(entryAbs).isFile()) {
    return ["load_addon_result", {
      ok: false,
      code: "ENTRY_NOT_FOUND",
      message: `Script entry file not found: ${scriptMod.entry}`,
      actions: [],
      errors: [],
      warnings: [],
    }];
  }

  const forceReload = Boolean(body.reload);
  const existing = runtime.loadedAddons.find((a) => a.entry_abs === entryAbs);
  if (existing && !forceReload) {
    return ["load_addon_result", {
      ok: true,
      already_loaded: true,
      addon: existing,
      actions: [],
      errors: [],
      warnings: [],
    }];
  }

  // Register pack root so loader.mjs guarantees ESM semantics for `.js` files.
  registerAddonRoot(located.packDir);
  const blockBefore = runtime.blockComponents.size;
  const itemBefore = runtime.itemComponents.size;
  const missingBefore = runtime.missingModules.length;

  let entryUrl = pathToFileURL(entryAbs).href;
  if (forceReload) {
    reloadCounter += 1;
    entryUrl = `${entryUrl}?reload=${reloadCounter}`;
  }

  try {
    await import(entryUrl);
  } catch (err) {
    const { actions, dropped } = runtime.drainActions();
    const { errors, warnings } = runtime.drainDiagnostics();
    const missing = extractMissingSymbol(err);
    return ["load_addon_result", {
      ok: false,
      code: "IMPORT_ERROR",
      message: err instanceof Error ? err.message : String(err),
      missing_symbol: missing,
      missing_modules: runtime.missingModules.slice(missingBefore),
      actions,
      actions_dropped: dropped,
      errors,
      warnings,
    }];
  }

  // Fire Bedrock 2.0.0 startup / legacy worldInitialize and worldLoad hooks.
  const fireStartup = body.fire_startup !== false;
  const fireWorldLoad = body.fire_world_load !== false;
  if (fireStartup) {
    const initEvent = runtime.createInitEvent();
    if (system.beforeEvents.startup.listenerCount() > 0) {
      system.beforeEvents.startup.fire(initEvent, runtime);
    } else if (world.beforeEvents.worldInitialize.listenerCount() > 0) {
      world.beforeEvents.worldInitialize.fire(initEvent, runtime);
    }
  }
  if (fireWorldLoad && world.afterEvents.worldLoad.listenerCount() > 0) {
    world.afterEvents.worldLoad.fire({}, runtime);
  }

  await flushMicrotasks();

  const header = manifest.header ?? {};
  const deps = Array.isArray(manifest.dependencies)
    ? manifest.dependencies
        .filter((d) => d && typeof d.module_name === "string")
        .map((d) => ({ module_name: d.module_name, version: d.version }))
    : [];
  const tree = measureScriptTree(path.dirname(entryAbs));
  const addonRecord = {
    name: String(header.name ?? path.basename(located.packDir)),
    uuid: String(header.uuid ?? ""),
    version: Array.isArray(header.version) ? header.version.join(".") : String(header.version ?? "0.0.0"),
    entry: scriptMod.entry,
    entry_abs: entryAbs,
    manifest_path: located.manifestPath,
    pack_dir: located.packDir,
    script_files: tree.files,
    script_bytes: tree.bytes,
    dependencies: deps,
    loaded_at_tick: runtime.currentTick,
    block_components_registered: runtime.blockComponents.size - blockBefore,
    item_components_registered: runtime.itemComponents.size - itemBefore,
  };
  if (existing) {
    const idx = runtime.loadedAddons.indexOf(existing);
    runtime.loadedAddons[idx] = addonRecord;
  } else {
    runtime.loadedAddons.push(addonRecord);
  }

  const { actions, dropped } = runtime.drainActions();
  const { errors, warnings } = runtime.drainDiagnostics();
  return ["load_addon_result", {
    ok: true,
    addon: addonRecord,
    missing_modules: runtime.missingModules.slice(missingBefore),
    actions,
    actions_dropped: dropped,
    errors,
    warnings,
  }];
}

async function handleDispatchEvent(body) {
  const runtime = getRuntime();
  const eventName = String(body.event ?? "").trim();
  if (!eventName) {
    return ["dispatch_event_result", {
      ok: false,
      code: "INVALID_ARG",
      message: "dispatch_event requires non-empty string 'event'",
      actions: [],
      errors: [],
      warnings: [],
    }];
  }

  runtime.enqueueFormResponses(body.form_responses);
  const p = body.payload && typeof body.payload === "object" ? body.payload : {};
  const phase = String(body.phase ?? "both");
  const runBefore = phase === "both" || phase === "before";
  const runAfter = phase === "both" || phase === "after";

  let cancelled = false;
  let invoked = 0;

  switch (eventName) {
    case "playerSpawn": {
      const player = resolvePlayer(p.player ?? { id: p.playerId, name: p.playerName, location: p.location, dimension: p.dimension });
      const ev = { player, initialSpawn: p.initialSpawn !== false };
      if (runAfter) invoked += world.afterEvents.playerSpawn.fire(ev, runtime);
      break;
    }
    case "playerJoin": {
      const player = resolvePlayer(p.player ?? { id: p.playerId, name: p.playerName });
      const ev = { playerId: player.id, playerName: player.name };
      if (runAfter) invoked += world.afterEvents.playerJoin.fire(ev, runtime);
      break;
    }
    case "playerLeave": {
      const playerId = String(p.playerId ?? p.player?.id ?? "player_1");
      const existing = runtime.players.get(playerId);
      const playerName = String(p.playerName ?? existing?.name ?? playerId);
      if (runBefore && existing) {
        invoked += world.beforeEvents.playerLeave.fire({ player: existing }, runtime);
      }
      if (existing) {
        existing.isValid = false;
        runtime.players.delete(playerId);
      }
      if (runAfter) {
        invoked += world.afterEvents.playerLeave.fire({ playerId, playerName }, runtime);
      }
      break;
    }
    case "chatSend": {
      const sender = resolvePlayer(p.sender ?? p.player ?? { id: p.playerId, name: p.playerName });
      const message = String(p.message ?? "");
      const targets = Array.isArray(p.targets) ? p.targets.map(resolvePlayer) : undefined;
      const beforeEv = {
        sender,
        message,
        targets,
        sendToTargets: Boolean(targets),
        cancel: false,
      };
      if (runBefore) {
        invoked += world.beforeEvents.chatSend.fire(beforeEv, runtime);
        cancelled = Boolean(beforeEv.cancel);
      }
      if (runAfter && !cancelled) {
        const afterEv = {
          sender,
          message: beforeEv.message,
          targets: beforeEv.targets,
          sendToTargets: beforeEv.sendToTargets,
        };
        invoked += world.afterEvents.chatSend.fire(afterEv, runtime);
      }
      break;
    }
    case "playerBreakBlock": {
      const player = resolvePlayer(p.player ?? { id: p.playerId, name: p.playerName });
      const block = resolveBlock(p.block, player.dimension);
      const brokenSpec = p.brokenBlockPermutation;
      const brokenPerm = typeof brokenSpec === "string"
        ? BlockPermutation.resolve(brokenSpec)
        : brokenSpec && typeof brokenSpec === "object"
          ? BlockPermutation.resolve(brokenSpec.typeId ?? brokenSpec.id ?? block.typeId, brokenSpec.states ?? {})
          : block.permutation;
      const itemStack = resolveItemStack(p.itemStack ?? p.itemStackBeforeBreak);
      const beforeEv = { player, block, dimension: block.dimension, itemStack, cancel: false };
      if (runBefore) {
        invoked += world.beforeEvents.playerBreakBlock.fire(beforeEv, runtime);
        cancelled = Boolean(beforeEv.cancel);
      }
      if (runAfter && !cancelled) {
        const afterEv = {
          player,
          block,
          dimension: block.dimension,
          brokenBlockPermutation: brokenPerm,
          itemStackBeforeBreak: itemStack,
          itemStackAfterBreak: resolveItemStack(p.itemStackAfterBreak) ?? itemStack,
        };
        invoked += world.afterEvents.playerBreakBlock.fire(afterEv, runtime);
      }
      break;
    }
    case "itemUse": {
      const source = resolvePlayer(p.source ?? p.player ?? { id: p.playerId, name: p.playerName });
      const itemStack = resolveItemStack(p.itemStack ?? p.item ?? "minecraft:stick");
      const beforeEv = { source, itemStack, cancel: false };
      if (runBefore) {
        invoked += world.beforeEvents.itemUse.fire(beforeEv, runtime);
        cancelled = Boolean(beforeEv.cancel);
      }
      if (runAfter && !cancelled) {
        invoked += world.afterEvents.itemUse.fire({ source, itemStack }, runtime);
      }
      break;
    }
    case "itemCompleteUse": {
      const source = resolvePlayer(p.source ?? p.player);
      const itemStack = resolveItemStack(p.itemStack ?? p.item ?? "minecraft:apple");
      const ev = { source, itemStack, useDuration: Number(p.useDuration) || 0 };
      if (runAfter) invoked += world.afterEvents.itemCompleteUse.fire(ev, runtime);
      break;
    }
    case "entityHitEntity": {
      const damagingEntity = resolveEntity(p.damagingEntity ?? p.attacker ?? { typeId: "minecraft:player", id: "player_1" });
      const hitEntity = resolveEntity(p.hitEntity ?? p.target ?? { typeId: "minecraft:zombie" });
      if (runAfter) {
        invoked += world.afterEvents.entityHitEntity.fire({ damagingEntity, hitEntity }, runtime);
      }
      break;
    }
    case "entityHurt": {
      const hurtEntity = resolveEntity(p.hurtEntity ?? p.entity);
      const damageSource = {
        cause: p.damageSource?.cause ?? p.cause ?? "entityAttack",
        damagingEntity: p.damageSource?.damagingEntity ? resolveEntity(p.damageSource.damagingEntity) : undefined,
        damagingProjectile: p.damageSource?.damagingProjectile ? resolveEntity(p.damageSource.damagingProjectile) : undefined,
      };
      if (runAfter) {
        invoked += world.afterEvents.entityHurt.fire({
          hurtEntity,
          damage: Number(p.damage) || 1,
          damageSource,
        }, runtime);
      }
      break;
    }
    case "entityDie": {
      const deadEntity = resolveEntity(p.deadEntity ?? p.entity);
      const damageSource = {
        cause: p.damageSource?.cause ?? p.cause ?? "entityAttack",
        damagingEntity: p.damageSource?.damagingEntity ? resolveEntity(p.damageSource.damagingEntity) : undefined,
      };
      if (runAfter) {
        invoked += world.afterEvents.entityDie.fire({ deadEntity, damageSource }, runtime);
      }
      break;
    }
    case "entitySpawn": {
      const entity = resolveEntity(p.entity ?? { typeId: p.typeId ?? "minecraft:pig" });
      if (runAfter) {
        invoked += world.afterEvents.entitySpawn.fire({ entity, cause: p.cause ?? "Spawned" }, runtime);
      }
      break;
    }
    case "playerInteractWithEntity": {
      const player = resolvePlayer(p.player);
      const target = resolveEntity(p.target ?? { typeId: "minecraft:villager" });
      const itemStack = resolveItemStack(p.itemStack);
      const beforeEv = { player, target, itemStack, cancel: false };
      if (runBefore) {
        invoked += world.beforeEvents.playerInteractWithEntity.fire(beforeEv, runtime);
        cancelled = Boolean(beforeEv.cancel);
      }
      if (runAfter && !cancelled) {
        invoked += world.afterEvents.playerInteractWithEntity.fire({
          player,
          target,
          beforeItemStack: itemStack,
          itemStack,
        }, runtime);
      }
      break;
    }
    case "scriptEvent":
    case "scriptEventReceive": {
      const sourceEntity = p.sourceEntity ? resolveEntity(p.sourceEntity) : undefined;
      const ev = {
        id: String(p.id ?? ""),
        message: String(p.message ?? ""),
        sourceType: p.sourceType ?? (sourceEntity ? ScriptEventSource.Entity : ScriptEventSource.Server),
        sourceEntity,
        sourceBlock: p.sourceBlock ? resolveBlock(p.sourceBlock) : undefined,
        initiator: p.initiator ? resolveEntity(p.initiator) : sourceEntity,
      };
      if (runAfter) {
        invoked += system.afterEvents.scriptEventReceive.fire(ev, runtime);
      }
      break;
    }
    default: {
      if (runBefore && world.beforeEvents[eventName]) {
        const beforeEv = { ...p, cancel: false };
        invoked += world.beforeEvents[eventName].fire(beforeEv, runtime);
        cancelled = Boolean(beforeEv.cancel);
      }
      if (runAfter && !cancelled && world.afterEvents[eventName]) {
        invoked += world.afterEvents[eventName].fire({ ...p }, runtime);
      }
      break;
    }
  }

  await flushMicrotasks();

  const { actions, dropped } = runtime.drainActions();
  const { errors, warnings } = runtime.drainDiagnostics();
  return ["dispatch_event_result", {
    ok: true,
    event: eventName,
    cancelled,
    listeners_invoked: invoked,
    actions,
    actions_dropped: dropped,
    errors,
    warnings,
  }];
}

async function handleTick(body) {
  const runtime = getRuntime();
  runtime.enqueueFormResponses(body.form_responses);
  const requested = Number(body.steps ?? body.count ?? 1);
  if (!Number.isFinite(requested) || requested < 1 || requested > MAX_TICK_STEPS_PER_RPC) {
    return ["tick_result", {
      ok: false,
      code: "INVALID_ARG",
      message: `tick steps must be between 1 and ${MAX_TICK_STEPS_PER_RPC}`,
      actions: [],
      errors: [],
      warnings: [],
    }];
  }
  const steps = Math.floor(requested);
  let totalTasks = 0;
  let totalJobs = 0;
  for (let i = 0; i < steps; i += 1) {
    const res = runtime.stepTick();
    totalTasks += res.tasksExecuted;
    totalJobs += res.jobsStepped;
    await flushMicrotasks(4);
  }
  const { actions, dropped } = runtime.drainActions();
  const { errors, warnings } = runtime.drainDiagnostics();
  return ["tick_result", {
    ok: true,
    steps,
    current_tick: runtime.currentTick,
    time_of_day: runtime.timeOfDay,
    tasks_executed: totalTasks,
    jobs_stepped: totalJobs,
    pending_tasks: runtime.scheduledTasks.size,
    active_intervals: runtime.countActiveIntervals(),
    active_jobs: runtime.scheduledJobs.size,
    actions,
    actions_dropped: dropped,
    errors,
    warnings,
  }];
}

function handleGetState() {
  const runtime = getRuntime();
  const players = Array.from(runtime.players.values()).map((pl) => ({
    id: pl.id,
    name: pl.name,
    dimension: pl.dimension.id,
    location: { ...pl.location },
    gameMode: pl.getGameMode(),
    tags: pl.getTags(),
    dynamicProperties: Object.fromEntries(pl._dynamicProperties.entries()),
  }));
  return ["get_state_result", {
    ok: true,
    current_tick: runtime.currentTick,
    time_of_day: runtime.timeOfDay,
    world_dynamic_properties: Object.fromEntries(runtime.worldDynamicProperties.entries()),
    players,
    entity_count: runtime.entities.size,
    block_components: Array.from(runtime.blockComponents.keys()),
    item_components: Array.from(runtime.itemComponents.keys()),
  }];
}

async function dispatchEnvelope(envelope, requestShutdown) {
  const runtime = getRuntime();
  const { type, body } = envelope;

  switch (type) {
    case "hello":
      return ["hello_ack", {
        ok: true,
        provider: PROVIDER_ID,
        version: HOST_VERSION,
        abi: ABI_VERSION,
        protocol: "lw_ext_bridge.h",
        runtime: "node-esm",
        node_version: process.version,
        hook_mode: HOOK_MODE,
        max_frame_bytes: MAX_FRAME_BYTES,
        modules: {
          "@minecraft/server": "2.0.0",
          "@minecraft/server-ui": "2.0.0",
        },
        supported_messages: SUPPORTED_MESSAGES,
        client: typeof body.client === "string" ? body.client : "unknown",
        addons_loaded: runtime.loadedAddons.length,
      }];

    case "ping":
      return ["pong", {
        ok: true,
        nonce: body.nonce ?? null,
        current_tick: runtime.currentTick,
        addons_loaded: runtime.loadedAddons.length,
        players: runtime.players.size,
      }];

    case "load_addon":
      return handleLoadAddon(body);

    case "list_addons":
      return ["list_addons_result", {
        ok: true,
        count: runtime.loadedAddons.length,
        addons: runtime.loadedAddons,
      }];

    case "dispatch_event":
      return handleDispatchEvent(body);

    case "tick":
      return handleTick(body);

    case "get_state":
      return handleGetState();

    case "shutdown":
      requestShutdown();
      return ["shutdown_ack", {
        ok: true,
        current_tick: runtime.currentTick,
        addons_loaded: runtime.loadedAddons.length,
        message: "shutting down cleanly",
      }];

    default:
      return ["error", {
        ok: false,
        code: "UNKNOWN_MESSAGE_TYPE",
        message: `Unsupported ABI v1 message type: ${type}`,
      }];
  }
}

// ---------------------------------------------------------------------------
// Stream & TCP Transports
// ---------------------------------------------------------------------------

function writeFrameAsync(writable, frame) {
  return new Promise((resolve) => {
    if (writable.destroyed || writable.writableEnded) {
      resolve();
      return;
    }
    const ok = writable.write(frame, () => resolve());
    if (!ok && !writable.destroyed) {
      writable.once("drain", resolve);
    }
  });
}

let globalRpcQueue = Promise.resolve();
function serializeRpc(fn) {
  const next = globalRpcQueue.then(fn, fn);
  globalRpcQueue = next.catch(() => {});
  return next;
}

function attachFramedConnection(readable, writable, { onShutdown, onFatalFrame, onEnd }) {
  const decoder = new FrameStreamDecoder();
  let closed = false;

  const finish = (cb) => {
    if (closed) return;
    closed = true;
    cb?.();
  };

  readable.on("data", (chunk) => {
    if (closed) return;
    const events = decoder.push(chunk);
    for (const ev of events) {
      serializeRpc(async () => {
        if (closed) return;
        if (!ev.ok) {
          const errFrame = encodeBoundedFrame("error", {
            ok: false,
            code: ev.code,
            message: ev.message,
          }, ev.seq);
          await writeFrameAsync(writable, errFrame);
          if (ev.fatal) {
            finish(onFatalFrame);
          }
          return;
        }

        let shutdownRequested = false;
        let respType = "error";
        let respBody = { ok: false, code: "INTERNAL_ERROR", message: "Unhandled error" };
        try {
          [respType, respBody] = await dispatchEnvelope(ev.envelope, () => {
            shutdownRequested = true;
          });
        } catch (err) {
          respType = "error";
          respBody = {
            ok: false,
            code: "INTERNAL_ERROR",
            message: err instanceof Error ? err.message : String(err),
          };
        }
        const outFrame = encodeBoundedFrame(respType, respBody, ev.envelope.seq);
        await writeFrameAsync(writable, outFrame);
        if (shutdownRequested) {
          finish(onShutdown);
        }
      });
    }
  });

  readable.on("end", () => {
    serializeRpc(async () => {
      if (decoder.hasPartialBytes() && !closed && !decoder.desynced) {
        const errFrame = encodeBoundedFrame("error", {
          ok: false,
          code: "TRUNCATED_FRAME",
          message: "Stream ended with truncated ABI v1 frame bytes",
        }, 0);
        await writeFrameAsync(writable, errFrame);
      }
      finish(onEnd);
    });
  });

  readable.on("error", () => {
    finish(onEnd);
  });
}

function serveStdio() {
  const exitClean = () => {
    process.stdin.pause();
    process.stdout.end(() => {
      process.exit(0);
    });
    // Fallback timer in case stdout does not emit finish on pipe close.
    setTimeout(() => process.exit(0), 50).unref();
  };

  attachFramedConnection(process.stdin, process.stdout, {
    onShutdown: exitClean,
    onFatalFrame: exitClean,
    onEnd: exitClean,
  });
  process.stdin.resume();
}

function parseTcpAddr(addr) {
  const idx = addr.lastIndexOf(":");
  if (idx <= 0 || idx === addr.length - 1) {
    throw new Error(`Invalid --tcp address '${addr}' (expected host:port)`);
  }
  const host = addr.slice(0, idx).replace(/^\[|\]$/g, "");
  const port = Number(addr.slice(idx + 1));
  if (!Number.isInteger(port) || port < 0 || port > 65535) {
    throw new Error(`Invalid --tcp port in '${addr}'`);
  }
  return { host, port };
}

function serveTcp(addr) {
  const { host, port } = parseTcpAddr(addr);
  const sockets = new Set();
  let shuttingDown = false;

  const server = net.createServer((socket) => {
    socket.setNoDelay(true);
    sockets.add(socket);
    const dropSocket = () => {
      sockets.delete(socket);
      if (!socket.destroyed) socket.end();
    };
    socket.on("close", () => sockets.delete(socket));

    attachFramedConnection(socket, socket, {
      onShutdown: () => {
        if (shuttingDown) return;
        shuttingDown = true;
        dropSocket();
        server.close(() => process.exit(0));
        for (const s of sockets) s.destroy();
        setTimeout(() => process.exit(0), 100).unref();
      },
      onFatalFrame: dropSocket,
      onEnd: dropSocket,
    });
  });

  server.on("error", (err) => {
    process.stderr.write(`[${PROVIDER_ID}] TCP server error: ${err.message}\n`);
    process.exit(1);
  });

  server.listen(port, host, () => {
    const bound = server.address();
    const boundHost = typeof bound === "object" && bound ? bound.address : host;
    const boundPort = typeof bound === "object" && bound ? bound.port : port;
    process.stderr.write(`LISTENING ${boundHost}:${boundPort}\n`);
  });

  const handleSignal = () => {
    if (shuttingDown) return;
    shuttingDown = true;
    server.close(() => process.exit(0));
    for (const s of sockets) s.destroy();
    setTimeout(() => process.exit(0), 100).unref();
  };
  process.on("SIGINT", handleSignal);
  process.on("SIGTERM", handleSignal);
}

// ---------------------------------------------------------------------------
// CLI Entry Point
// ---------------------------------------------------------------------------

function main() {
  const args = process.argv.slice(2);
  let tcpAddr = null;

  for (let i = 0; i < args.length; i += 1) {
    const arg = args[i];
    if (arg === "--tcp") {
      if (i + 1 >= args.length) {
        process.stderr.write("Missing argument for --tcp <host:port>\n");
        process.exit(2);
      }
      tcpAddr = args[++i];
    } else if (arg.startsWith("--tcp=")) {
      tcpAddr = arg.slice("--tcp=".length);
    } else if (arg === "--debug") {
      debugStderr = true;
    } else if (arg === "--version") {
      process.stdout.write(`${PROVIDER_ID} ${HOST_VERSION} (abi=${ABI_VERSION}, node=${process.version})\n`);
      process.exit(0);
    } else if (arg === "--help" || arg === "-h") {
      process.stdout.write(
        `Usage: node js_host.mjs [--tcp host:port] [--debug] [--version]\n` +
        `ABI v1 (lw_ext_bridge.h) Bedrock Script API 2.0.0 Node.js ESM Sidecar Host.\n`,
      );
      process.exit(0);
    } else {
      process.stderr.write(`Unknown argument: ${arg}\n`);
      process.exit(2);
    }
  }

  installConsoleIsolation();

  process.on("uncaughtException", (err) => {
    getRuntime().recordError("uncaughtException", err);
    if (debugStderr) {
      process.stderr.write(`[${PROVIDER_ID}] uncaughtException: ${err.message}\n`);
    }
  });
  process.on("unhandledRejection", (reason) => {
    getRuntime().recordError("unhandledRejection", reason);
    if (debugStderr) {
      process.stderr.write(`[${PROVIDER_ID}] unhandledRejection: ${String(reason)}\n`);
    }
  });

  if (tcpAddr !== null) {
    serveTcp(tcpAddr);
  } else {
    serveStdio();
  }
}

const isEntry = Boolean(process.argv[1]) && path.resolve(process.argv[1]) === path.resolve(fileURLToPath(import.meta.url));
if (isEntry) {
  main();
}
