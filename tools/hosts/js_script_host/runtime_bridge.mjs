/**
 * Shared singleton runtime state & action collector for the LivingWorld
 * Node.js Bedrock Script API 2.0.0 sidecar host (`lw.js_script_host`).
 *
 * Stored on a global Symbol so Windows drive-letter casing differences in
 * `file://` ESM URLs never split host state from shimmed `@minecraft/*` modules.
 */

const RUNTIME_SYMBOL = Symbol.for("lw.js_script_host.runtime.v1");

const MAX_BUFFERED_ACTIONS = 512;
const MAX_BUFFERED_LOGS = 256;
const MAX_BUFFERED_ERRORS = 128;
const MAX_JOB_STEPS_PER_TICK = 64;

/** Normalize a Bedrock dimension identifier (e.g. "overworld" -> "minecraft:overworld"). */
export function normalizeDimensionId(dimId) {
  if (dimId && typeof dimId === "object" && typeof dimId.id === "string") {
    dimId = dimId.id;
  }
  const raw = String(dimId ?? "minecraft:overworld").trim();
  if (!raw || raw === "overworld" || raw === "minecraft:overworld") {
    return "minecraft:overworld";
  }
  if (raw === "nether" || raw === "the_nether" || raw === "minecraft:nether" || raw === "minecraft:the_nether") {
    return "minecraft:nether";
  }
  if (raw === "end" || raw === "the_end" || raw === "minecraft:end" || raw === "minecraft:the_end") {
    return "minecraft:the_end";
  }
  return raw.includes(":") ? raw : `minecraft:${raw}`;
}

/** Normalize a 3D vector to plain finite numbers. */
export function normalizeVec3(loc, fallback = { x: 0, y: 64, z: 0 }) {
  if (!loc || typeof loc !== "object") {
    return { x: fallback.x, y: fallback.y, z: fallback.z };
  }
  const x = Number(loc.x);
  const y = Number(loc.y);
  const z = Number(loc.z);
  return {
    x: Number.isFinite(x) ? x : fallback.x,
    y: Number.isFinite(y) ? y : fallback.y,
    z: Number.isFinite(z) ? z : fallback.z,
  };
}

/** Floor a 3D vector into integer block coordinates. */
export function floorVec3(loc) {
  const v = normalizeVec3(loc, { x: 0, y: 0, z: 0 });
  return {
    x: Math.floor(v.x),
    y: Math.floor(v.y),
    z: Math.floor(v.z),
  };
}

/** Convert a Bedrock string or RawMessage into a plain string for wire actions. */
export function serializeMessageText(value) {
  if (value === null || value === undefined) return "";
  if (typeof value === "string") return value;
  if (typeof value === "number" || typeof value === "boolean") return String(value);
  if (Array.isArray(value)) {
    return value.map(serializeMessageText).join("");
  }
  if (typeof value === "object") {
    if (typeof value.text === "string") return value.text;
    if (Array.isArray(value.rawtext)) return value.rawtext.map(serializeMessageText).join("");
    if (typeof value.translate === "string") {
      if (Array.isArray(value.with)) {
        return `${value.translate}(${value.with.map(serializeMessageText).join(", ")})`;
      }
      if (value.with && typeof value.with === "object") {
        return `${value.translate}(${serializeMessageText(value.with)})`;
      }
      return value.translate;
    }
    try {
      return JSON.stringify(value);
    } catch {
      return String(value);
    }
  }
  return String(value);
}

/** Clone a dynamic property value (string | number | boolean | Vector3 | undefined). */
export function cloneDynamicProperty(value) {
  if (value === undefined || value === null) return undefined;
  if (typeof value === "string" || typeof value === "number" || typeof value === "boolean") {
    return value;
  }
  if (typeof value === "object" && "x" in value && "y" in value && "z" in value) {
    return normalizeVec3(value, { x: 0, y: 0, z: 0 });
  }
  return String(value);
}

/** Estimate UTF-8 byte count of a dynamic property map. */
export function estimateDynamicPropertyBytes(map) {
  let total = 0;
  for (const [k, v] of map.entries()) {
    total += Buffer.byteLength(String(k), "utf8");
    if (typeof v === "string") {
      total += Buffer.byteLength(v, "utf8");
    } else if (typeof v === "number") {
      total += 8;
    } else if (typeof v === "boolean") {
      total += 1;
    } else if (v && typeof v === "object") {
      total += 24;
    }
  }
  return total;
}

/** Build a fresh EventSignal supporting subscribe/unsubscribe and optional options. */
export class EventSignal {
  constructor(name) {
    this.name = name;
    /** @type {Array<{ fn: Function, options: object | undefined }>} */
    this._listeners = [];
  }

  subscribe(callback, options) {
    if (typeof callback !== "function") {
      throw new TypeError(`EventSignal(${this.name}).subscribe requires a function callback`);
    }
    this._listeners.push({ fn: callback, options });
    return callback;
  }

  unsubscribe(callback) {
    const idx = this._listeners.findIndex((entry) => entry.fn === callback);
    if (idx >= 0) {
      this._listeners.splice(idx, 1);
    }
  }

  listenerCount() {
    return this._listeners.length;
  }

  /**
   * Dispatch `event` to all subscribed listeners.
   * Honors `{ namespaces: [...] }` filtering for `scriptEventReceive`.
   */
  fire(event, runtime = getRuntime()) {
    const snapshot = this._listeners.slice();
    let invoked = 0;
    for (const entry of snapshot) {
      const opts = entry.options;
      if (opts && Array.isArray(opts.namespaces) && opts.namespaces.length > 0 && event && typeof event.id === "string") {
        const colon = event.id.indexOf(":");
        const ns = colon >= 0 ? event.id.slice(0, colon) : "";
        if (!opts.namespaces.includes(ns)) {
          continue;
        }
      }
      invoked += 1;
      try {
        const res = entry.fn(event);
        if (res && typeof res.then === "function") {
          res.catch((err) => {
            runtime.recordError(`event:${this.name}:async`, err);
          });
        }
      } catch (err) {
        runtime.recordError(`event:${this.name}`, err);
      }
    }
    return invoked;
  }
}

/** Create or retrieve the process-wide runtime singleton. */
export function getRuntime() {
  if (globalThis[RUNTIME_SYMBOL]) {
    return globalThis[RUNTIME_SYMBOL];
  }

  const runtime = {
    currentTick: 0,
    absoluteTime: 0,
    timeOfDay: 1000,
    defaultSpawnLocation: { x: 0, y: 64, z: 0 },
    difficulty: "Normal",
    moonPhase: 0,

    nextEntitySeq: 1,
    nextFormId: 1,
    nextRunId: 1,
    nextJobId: 1,

    /** @type {Map<string, any>} */
    dimensions: new Map(),
    /** @type {Map<string, any>} */
    players: new Map(),
    /** @type {Map<string, any>} */
    entities: new Map(),
    /** @type {Map<string, any>} */
    worldDynamicProperties: new Map(),
    /** @type {Map<string, any>} */
    blockComponents: new Map(),
    /** @type {Map<string, any>} */
    itemComponents: new Map(),
    /** @type {Map<string, any>} */
    customCommands: new Map(),
    /** @type {Map<string, any>} */
    scoreboardObjectives: new Map(),
    /** @type {Map<string, { objectiveId: string, sortOrder: number }>} */
    scoreboardDisplaySlots: new Map(),
    /** @type {Array<any>} */
    loadedAddons: [],
    /** @type {Set<string>} */
    addonScriptRoots: new Set(),

    /** @type {Map<number, { id: number, kind: string, fn: Function, dueTick: number, interval: number }>} */
    scheduledTasks: new Map(),
    /** @type {Map<number, { id: number, iterator: Generator }>} */
    scheduledJobs: new Map(),

    /** @type {Array<any>} */
    queuedFormResponses: [],

    /** @type {Array<{ type: string, [key: string]: any }>} */
    actionQueue: [],
    droppedActions: 0,

    /** @type {Array<{ source: string, message: string }>} */
    errorQueue: [],
    /** @type {Array<{ level: string, message: string }>} */
    warningQueue: [],

    /** @type {Array<string>} */
    missingModules: [],

    emitAction(actionType, data = {}) {
      if (this.actionQueue.length >= MAX_BUFFERED_ACTIONS) {
        this.droppedActions += 1;
        return;
      }
      this.actionQueue.push({ type: actionType, ...data });
    },

    drainActions() {
      const actions = this.actionQueue;
      const dropped = this.droppedActions;
      this.actionQueue = [];
      this.droppedActions = 0;
      return { actions, dropped };
    },

    recordError(source, err) {
      const msg = err instanceof Error ? err.message : String(err);
      if (this.errorQueue.length < MAX_BUFFERED_ERRORS) {
        this.errorQueue.push({ source, message: msg });
      }
    },

    recordLog(level, args) {
      const msg = args
        .map((a) => {
          if (typeof a === "string") return a;
          if (a instanceof Error) return a.message;
          try {
            return JSON.stringify(a);
          } catch {
            return String(a);
          }
        })
        .join(" ");
      if (this.warningQueue.length < MAX_BUFFERED_LOGS) {
        this.warningQueue.push({ level, message: msg });
      }
    },

    drainDiagnostics() {
      const errors = this.errorQueue;
      const warnings = this.warningQueue;
      this.errorQueue = [];
      this.warningQueue = [];
      return { errors, warnings };
    },

    enqueueFormResponses(responses) {
      if (!Array.isArray(responses)) return;
      for (const item of responses) {
        if (item && typeof item === "object") {
          this.queuedFormResponses.push(item);
        }
      }
    },

    consumeFormResponse(formType) {
      if (this.queuedFormResponses.length > 0) {
        return this.queuedFormResponses.shift();
      }
      if (formType === "modal") {
        return {
          canceled: true,
          cancelationReason: "UserClosed",
          formValues: undefined,
        };
      }
      return {
        canceled: true,
        cancelationReason: "UserClosed",
        selection: undefined,
      };
    },

    scheduleTask(kind, fn, delayTicks, intervalTicks = 0) {
      if (typeof fn !== "function") {
        throw new TypeError(`system.${kind} requires a function callback`);
      }
      const id = this.nextRunId++;
      const delay = Math.max(1, Math.floor(Number.isFinite(Number(delayTicks)) ? Number(delayTicks) : 1));
      const interval = intervalTicks > 0 ? Math.max(1, Math.floor(Number(intervalTicks))) : 0;
      this.scheduledTasks.set(id, {
        id,
        kind,
        fn,
        dueTick: this.currentTick + delay,
        interval,
      });
      return id;
    },

    clearTask(runId) {
      this.scheduledTasks.delete(runId);
    },

    scheduleJob(generator) {
      if (!generator || typeof generator.next !== "function") {
        throw new TypeError("system.runJob requires a Generator/Iterator");
      }
      const id = this.nextJobId++;
      this.scheduledJobs.set(id, { id, iterator: generator });
      return id;
    },

    clearJob(jobId) {
      this.scheduledJobs.delete(jobId);
    },

    stepTick() {
      this.currentTick += 1;
      this.absoluteTime += 1;
      this.timeOfDay = (this.timeOfDay + 1) % 24000;

      const due = [];
      for (const task of this.scheduledTasks.values()) {
        if (task.dueTick <= this.currentTick) {
          due.push(task);
        }
      }
      due.sort((a, b) => (a.dueTick - b.dueTick) || (a.id - b.id));

      let tasksExecuted = 0;
      for (const task of due) {
        if (!this.scheduledTasks.has(task.id)) {
          continue; // Cleared by an earlier task in this tick
        }
        if (task.interval > 0) {
          task.dueTick = this.currentTick + task.interval;
        } else {
          this.scheduledTasks.delete(task.id);
        }
        tasksExecuted += 1;
        try {
          const res = task.fn();
          if (res && typeof res.then === "function") {
            res.catch((err) => {
              this.recordError(`scheduler:${task.kind}#${task.id}:async`, err);
            });
          }
        } catch (err) {
          this.recordError(`scheduler:${task.kind}#${task.id}`, err);
        }
      }

      let jobsStepped = 0;
      const jobSnapshot = Array.from(this.scheduledJobs.values());
      for (const job of jobSnapshot) {
        if (!this.scheduledJobs.has(job.id)) continue;
        for (let step = 0; step < MAX_JOB_STEPS_PER_TICK; step += 1) {
          try {
            const next = job.iterator.next();
            jobsStepped += 1;
            if (next.done) {
              this.scheduledJobs.delete(job.id);
              break;
            }
          } catch (err) {
            this.recordError(`scheduler:job#${job.id}`, err);
            this.scheduledJobs.delete(job.id);
            break;
          }
        }
      }

      return { tasksExecuted, jobsStepped };
    },

    countActiveIntervals() {
      let count = 0;
      for (const task of this.scheduledTasks.values()) {
        if (task.interval > 0) count += 1;
      }
      return count;
    },

    /** Create startup / worldInitialize component registration payload. */
    createInitEvent() {
      const self = this;
      return {
        blockComponentRegistry: {
          registerCustomComponent(componentId, handlers) {
            self.blockComponents.set(String(componentId), handlers ?? {});
          },
        },
        itemComponentRegistry: {
          registerCustomComponent(componentId, handlers) {
            self.itemComponents.set(String(componentId), handlers ?? {});
          },
        },
        customCommandRegistry: {
          registerCommand(definition, callback) {
            const name = definition?.name ? String(definition.name) : `cmd_${self.customCommands.size}`;
            self.customCommands.set(name, { definition, callback });
          },
          registerEnum(_name, _values) {},
        },
      };
    },
  };

  globalThis[RUNTIME_SYMBOL] = runtime;
  return runtime;
}

/** Flush queued Promise microtasks for a bounded number of turns. */
export async function flushMicrotasks(turns = 8) {
  for (let i = 0; i < turns; i += 1) {
    await Promise.resolve();
  }
}
