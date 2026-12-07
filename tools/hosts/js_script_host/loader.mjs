/**
 * Custom Node.js v26 ESM module resolver (`module.registerHooks` with
 * standard `resolve`/`load` exports compatible with `module.register`).
 *
 * Maps Bedrock Script API bare specifiers directly to our local zero-dep shims:
 *   - `@minecraft/server`    -> `./minecraft_server_shim.mjs`
 *   - `@minecraft/server-ui` -> `./minecraft_server_ui_shim.mjs`
 *
 * Also ensures `.js` files inside registered Bedrock addon `scripts/` directories
 * are loaded as ES modules even when the behavior pack has no `package.json`.
 */

import fs from "node:fs";
import module from "node:module";
import path from "node:path";
import { fileURLToPath, pathToFileURL } from "node:url";
import { getRuntime } from "./runtime_bridge.mjs";

const THIS_DIR = path.dirname(fileURLToPath(import.meta.url));
const SERVER_SHIM_URL = pathToFileURL(path.join(THIS_DIR, "minecraft_server_shim.mjs")).href;
const SERVER_UI_SHIM_URL = pathToFileURL(path.join(THIS_DIR, "minecraft_server_ui_shim.mjs")).href;

export const SHIM_MAP = Object.freeze({
  "@minecraft/server": SERVER_SHIM_URL,
  "@minecraft/server-ui": SERVER_UI_SHIM_URL,
});

function normalizePathForPrefix(filePath) {
  const resolved = path.resolve(filePath);
  return process.platform === "win32" ? resolved.toLowerCase() : resolved;
}

function isInsideRegisteredAddonRoot(fileUrl) {
  if (!fileUrl.startsWith("file://")) return false;
  let fsPath;
  try {
    fsPath = fileURLToPath(fileUrl);
  } catch {
    return false;
  }
  const norm = normalizePathForPrefix(fsPath);
  const runtime = getRuntime();
  for (const root of runtime.addonScriptRoots) {
    const normRoot = normalizePathForPrefix(root);
    const sep = path.sep;
    if (norm === normRoot || norm.startsWith(normRoot.endsWith(sep) ? normRoot : normRoot + sep)) {
      return true;
    }
  }
  return false;
}

/** Register an addon pack root so its `.js` files always execute as ESM. */
export function registerAddonRoot(packDir) {
  const runtime = getRuntime();
  runtime.addonScriptRoots.add(path.resolve(packDir));
}

/** Synchronous ESM `resolve` hook (compatible with both `registerHooks` and `register`). */
export function resolve(specifier, context, nextResolve) {
  if (Object.prototype.hasOwnProperty.call(SHIM_MAP, specifier)) {
    return {
      url: SHIM_MAP[specifier],
      format: "module",
      shortCircuit: true,
    };
  }
  if (specifier.startsWith("@minecraft/")) {
    const runtime = getRuntime();
    if (!runtime.missingModules.includes(specifier)) {
      runtime.missingModules.push(specifier);
    }
  }
  // Support extensionless relative imports inside Bedrock addons (e.g. `./utils` -> `./utils.js`).
  if ((specifier.startsWith("./") || specifier.startsWith("../")) && context.parentURL && !path.extname(specifier)) {
    try {
      const parentPath = fileURLToPath(context.parentURL);
      const candidate = path.resolve(path.dirname(parentPath), `${specifier}.js`);
      if (fs.existsSync(candidate)) {
        return {
          url: pathToFileURL(candidate).href,
          format: "module",
          shortCircuit: true,
        };
      }
    } catch {
      // Fall through to default Node resolver
    }
  }
  return nextResolve(specifier, context);
}

/** Synchronous ESM `load` hook forcing `module` format for Bedrock addon `.js` files. */
export function load(url, context, nextLoad) {
  const cleanUrl = url.split("?")[0].split("#")[0];
  if (cleanUrl.endsWith(".js") && isInsideRegisteredAddonRoot(cleanUrl)) {
    const source = fs.readFileSync(fileURLToPath(cleanUrl), "utf8");
    return {
      format: "module",
      source,
      shortCircuit: true,
    };
  }
  return nextLoad(url, context);
}

let hooksInstalled = false;

/** Install the synchronous ESM hooks once in the current Node.js process. */
export function installMinecraftModuleHooks() {
  if (hooksInstalled) return "already_installed";
  hooksInstalled = true;
  if (typeof module.registerHooks === "function") {
    module.registerHooks({ resolve, load });
    return "registerHooks";
  }
  if (typeof module.register === "function") {
    module.register(import.meta.url);
    return "register";
  }
  throw new Error(`Node.js ${process.version} lacks module.registerHooks and module.register`);
}
