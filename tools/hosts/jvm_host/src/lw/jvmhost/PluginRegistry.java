package lw.jvmhost;

import cn.nukkit.plugin.PluginDescription;
import cn.nukkit.plugin.PluginLogger;
import java.io.File;
import java.io.IOException;
import java.io.InputStream;
import java.lang.reflect.Constructor;
import java.lang.reflect.InvocationTargetException;
import java.net.URL;
import java.net.URLClassLoader;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.Path;
import java.util.ArrayList;
import java.util.Collections;
import java.util.Enumeration;
import java.util.LinkedHashMap;
import java.util.LinkedHashSet;
import java.util.List;
import java.util.Locale;
import java.util.Map;
import java.util.Set;
import java.util.jar.Attributes;
import java.util.jar.JarEntry;
import java.util.jar.JarFile;
import java.util.jar.Manifest;
import java.util.logging.Logger;
import net.fabricmc.api.DedicatedServerModInitializer;
import net.fabricmc.api.ModInitializer;
import org.bukkit.Server;
import org.bukkit.command.PluginCommand;
import org.bukkit.configuration.FileConfiguration;
import org.bukkit.plugin.PluginDescriptionFile;
import org.bukkit.plugin.java.JavaPlugin;

/**
 * Manages isolated per-JAR {@link URLClassLoader} instances and real bytecode lifecycle execution
 * for Bukkit/Spigot/Paper, Fabric/Quilt, Nukkit, and Forge/NeoForge artifacts.
 */
public final class PluginRegistry {
    private static final int MAX_DIAGNOSTIC_SCAN_CLASSES = 512;

    private final HostContext hostContext;
    private final Server bukkitServer;
    private final Path dataRoot;
    private final Map<String, LoadedPlugin> loaded = new LinkedHashMap<>();

    public PluginRegistry(HostContext hostContext, Server bukkitServer, Path dataRoot) {
        this.hostContext = hostContext;
        this.bukkitServer = bukkitServer;
        this.dataRoot = dataRoot;
    }

    public record LoadedPlugin(
            String id,
            String name,
            String version,
            String ecosystem,
            String mainClass,
            String jarPath,
            URLClassLoader classLoader,
            Object instance,
            List<String> commands,
            int listenerCount,
            boolean entrypointExecuted,
            List<Map<String, Object>> diagnostics) {}

    public Map<String, Object> loadPlugin(String jarPathStr, String ecosystemHint) {
        Map<String, Object> result = new LinkedHashMap<>();
        List<Map<String, Object>> diagnostics = new ArrayList<>();

        if (jarPathStr == null || jarPathStr.isBlank()) {
            return fail("invalid_argument", "load_plugin requires a non-empty 'path' to a .jar file", diagnostics);
        }

        Path jarPath = Path.of(jarPathStr).toAbsolutePath().normalize();
        if (!Files.exists(jarPath) || !Files.isRegularFile(jarPath)) {
            return fail("jar_not_found", "JAR file does not exist: " + jarPath, diagnostics);
        }

        JarInspection inspection;
        try {
            inspection = inspectJar(jarPath, diagnostics);
        } catch (IOException ex) {
            return fail("invalid_jar", "failed to open JAR archive: " + ex.getMessage(), diagnostics);
        }

        String ecosystem = detectEcosystem(inspection, ecosystemHint);
        if (ecosystem == null) {
            return fail(
                    "unknown_ecosystem",
                    "no recognized descriptor (plugin.yml, paper-plugin.yml, fabric.mod.json, "
                            + "quilt.mod.json, META-INF/mods.toml, META-INF/neoforge.mods.toml) in " + jarPath.getFileName(),
                    diagnostics);
        }

        URLClassLoader cl = null;
        boolean committed = false;
        try {
            URL jarUrl = jarPath.toUri().toURL();
            cl = new URLClassLoader(
                    "lw-plugin:" + jarPath.getFileName(),
                    new URL[] {jarUrl},
                    PluginRegistry.class.getClassLoader());

            LoadedPlugin plugin = switch (ecosystem) {
                case "bukkit", "spigot", "paper" -> loadBukkit(jarPath, cl, inspection, ecosystem, diagnostics);
                case "nukkit" -> loadNukkit(jarPath, cl, inspection, diagnostics);
                case "fabric", "quilt" -> loadFabricOrQuilt(jarPath, cl, inspection, ecosystem, diagnostics);
                case "forge", "neoforge" -> loadForgeOrNeoForge(jarPath, cl, inspection, ecosystem, diagnostics);
                default -> throw new IllegalStateException("Unsupported ecosystem: " + ecosystem);
            };

            String key = plugin.id().toLowerCase(Locale.ROOT);
            if (loaded.containsKey(key)) {
                teardownPluginInstance(plugin);
                return fail("already_loaded", "plugin already loaded: " + plugin.id(), diagnostics);
            }

            loaded.put(key, plugin);
            committed = true;

            HostContext.Snapshot snap = hostContext.drain();
            result.put("ok", true);
            result.put("id", plugin.id());
            result.put("name", plugin.name());
            result.put("version", plugin.version());
            result.put("ecosystem", plugin.ecosystem());
            result.put("main", plugin.mainClass());
            result.put("path", plugin.jarPath());
            result.put("enabled", plugin.entrypointExecuted());
            result.put("entrypoint_executed", plugin.entrypointExecuted());
            result.put("commands", plugin.commands());
            result.put("listeners", plugin.listenerCount());
            result.put("diagnostics", plugin.diagnostics());
            result.put("logs", snap.logs());
            result.put("messages", snap.messages());
            result.put("actions", snap.actions());
            return result;
        } catch (PluginLoadException ex) {
            return fail(ex.code, ex.getMessage(), diagnostics);
        } catch (LinkageError err) {
            diagnostics.add(diag(
                    "error",
                    "unsupported_bytecode_dependency",
                    err.getClass().getSimpleName(),
                    "Missing or incompatible class dependency while executing bytecode: " + err.getMessage()));
            return fail("linkage_error", err.getClass().getSimpleName() + ": " + err.getMessage(), diagnostics);
        } catch (Throwable t) {
            diagnostics.add(diag("error", "load_exception", t.getClass().getName(), String.valueOf(t.getMessage())));
            return fail("load_failed", t.getClass().getSimpleName() + ": " + t.getMessage(), diagnostics);
        } finally {
            if (!committed && cl != null) {
                closeQuietly(cl);
            }
        }
    }

    public Map<String, Object> unloadPlugin(String idOrName) {
        if (idOrName == null || idOrName.isBlank()) {
            return fail("invalid_argument", "unload_plugin requires 'id'", Collections.emptyList());
        }
        String key = idOrName.toLowerCase(Locale.ROOT);
        LoadedPlugin plugin = loaded.remove(key);
        if (plugin == null) {
            for (Map.Entry<String, LoadedPlugin> e : loaded.entrySet()) {
                if (e.getValue().name().equalsIgnoreCase(idOrName)) {
                    plugin = loaded.remove(e.getKey());
                    break;
                }
            }
        }
        if (plugin == null) {
            return fail("plugin_not_found", "no loaded plugin matches id: " + idOrName, Collections.emptyList());
        }

        teardownPluginInstance(plugin);
        boolean closed = closeQuietly(plugin.classLoader());
        HostContext.Snapshot snap = hostContext.drain();

        Map<String, Object> out = new LinkedHashMap<>();
        out.put("ok", true);
        out.put("id", plugin.id());
        out.put("name", plugin.name());
        out.put("ecosystem", plugin.ecosystem());
        out.put("unloaded", true);
        out.put("classloader_closed", closed);
        out.put("logs", snap.logs());
        out.put("messages", snap.messages());
        out.put("actions", snap.actions());
        return out;
    }

    public List<Map<String, Object>> listPlugins() {
        List<Map<String, Object>> out = new ArrayList<>();
        for (LoadedPlugin p : loaded.values()) {
            Map<String, Object> item = new LinkedHashMap<>();
            item.put("id", p.id());
            item.put("name", p.name());
            item.put("version", p.version());
            item.put("ecosystem", p.ecosystem());
            item.put("main", p.mainClass());
            item.put("path", p.jarPath());
            item.put("enabled", p.entrypointExecuted());
            item.put("commands", p.commands());
            item.put("listeners", p.listenerCount());
            item.put("diagnostics_count", p.diagnostics().size());
            out.add(item);
        }
        return out;
    }

    public int count() {
        return loaded.size();
    }

    public List<String> unloadAll() {
        List<String> keys = new ArrayList<>(loaded.keySet());
        Collections.reverse(keys);
        List<String> unloadedIds = new ArrayList<>();
        for (String key : keys) {
            LoadedPlugin p = loaded.remove(key);
            if (p != null) {
                teardownPluginInstance(p);
                closeQuietly(p.classLoader());
                unloadedIds.add(p.id());
            }
        }
        return unloadedIds;
    }

    private void teardownPluginInstance(LoadedPlugin plugin) {
        Object inst = plugin.instance();
        if (inst instanceof JavaPlugin jp) {
            try {
                if (jp.isEnabled()) {
                    jp.onDisable();
                }
            } catch (Throwable t) {
                hostContext.recordLog(plugin.name(), "SEVERE", "Exception in onDisable(): " + t);
            } finally {
                jp.lwSetEnabled(false);
                bukkitServer.getScheduler().cancelTasks(jp);
                bukkitServer.getPluginManager().unregisterPlugin(jp);
                bukkitServer.unregisterCommands(jp);
            }
        } else if (inst instanceof cn.nukkit.plugin.PluginBase np) {
            try {
                if (np.isEnabled()) {
                    np.onDisable();
                }
            } catch (Throwable t) {
                hostContext.recordLog(plugin.name(), "ERROR", "Exception in Nukkit onDisable(): " + t);
            } finally {
                np.lwSetEnabled(false);
            }
        }
    }

    @SuppressWarnings("unchecked")
    private LoadedPlugin loadBukkit(
            Path jarPath,
            URLClassLoader cl,
            JarInspection insp,
            String ecosystem,
            List<Map<String, Object>> diagnostics) throws Exception {
        String rawYml = insp.paperPluginYml != null ? insp.paperPluginYml : insp.pluginYml;
        Map<String, Object> yml = ManifestParsers.parseSimpleYaml(rawYml);
        String name = str(yml.get("name"));
        String main = str(yml.get("main"));
        String version = strOr(yml.get("version"), "0.0.0");
        String apiVersion = str(yml.get("api-version"));
        String description = strOr(yml.get("description"), "");

        if (name == null || name.isBlank() || main == null || main.isBlank()) {
            throw new PluginLoadException("invalid_manifest", "plugin.yml requires 'name' and 'main'");
        }
        if (loaded.containsKey(name.toLowerCase(Locale.ROOT))) {
            throw new PluginLoadException("already_loaded", "plugin already loaded: " + name);
        }

        List<String> authors = new ArrayList<>();
        if (yml.get("author") instanceof String a && !a.isBlank()) {
            authors.add(a);
        }
        if (yml.get("authors") instanceof List<?> list) {
            for (Object o : list) {
                authors.add(String.valueOf(o));
            }
        }

        Map<String, Map<String, Object>> cmdDefs = new LinkedHashMap<>();
        if (yml.get("commands") instanceof Map<?, ?> rawCmds) {
            for (Map.Entry<?, ?> entry : rawCmds.entrySet()) {
                String cmdName = String.valueOf(entry.getKey());
                Map<String, Object> cmdMeta = new LinkedHashMap<>();
                if (entry.getValue() instanceof Map<?, ?> m) {
                    for (Map.Entry<?, ?> me : m.entrySet()) {
                        cmdMeta.put(String.valueOf(me.getKey()), me.getValue());
                    }
                }
                cmdDefs.put(cmdName, cmdMeta);
            }
        }

        PluginDescriptionFile desc = new PluginDescriptionFile(
                name, version, main, apiVersion, description, authors, cmdDefs);
        Class<?> rawClass = Class.forName(main, true, cl);
        if (!JavaPlugin.class.isAssignableFrom(rawClass)) {
            throw new PluginLoadException(
                    "invalid_entrypoint",
                    "Bukkit main class does not extend org.bukkit.plugin.java.JavaPlugin: " + main);
        }
        JavaPlugin instance = (JavaPlugin) instantiateNoArg(rawClass);

        FileConfiguration cfg = new FileConfiguration();
        if (insp.configYml != null) {
            cfg.loadFromMap(ManifestParsers.parseSimpleYaml(insp.configYml));
        }

        Map<String, PluginCommand> registeredCmds = new LinkedHashMap<>();
        List<String> cmdNames = new ArrayList<>();
        for (Map.Entry<String, Map<String, Object>> entry : cmdDefs.entrySet()) {
            String cmdName = entry.getKey();
            Map<String, Object> meta = entry.getValue();
            List<String> aliases = new ArrayList<>();
            if (meta.get("aliases") instanceof List<?> al) {
                for (Object o : al) {
                    aliases.add(String.valueOf(o));
                }
            } else if (meta.get("aliases") instanceof String as && !as.isBlank()) {
                aliases.add(as);
            }
            PluginCommand pc = new PluginCommand(
                    cmdName,
                    instance,
                    strOr(meta.get("description"), ""),
                    strOr(meta.get("usage"), "/" + cmdName),
                    aliases);
            String perm = str(meta.get("permission"));
            if (perm != null) {
                pc.setPermission(perm);
            }
            registeredCmds.put(cmdName, pc);
            cmdNames.add(cmdName);
        }

        File dataFolder = dataRoot.resolve(name).toFile();
        Logger pluginLogger = hostContext.createLogger(name);
        instance.lwInit(bukkitServer, desc, dataFolder, pluginLogger, cfg, registeredCmds);
        bukkitServer.getPluginManager().registerPlugin(instance);
        for (PluginCommand pc : registeredCmds.values()) {
            bukkitServer.registerCommand(pc);
        }

        boolean enabled = false;
        try {
            instance.onLoad();
            instance.lwSetEnabled(true);
            instance.onEnable();
            enabled = true;
        } catch (Throwable t) {
            instance.lwSetEnabled(false);
            bukkitServer.getScheduler().cancelTasks(instance);
            bukkitServer.getPluginManager().unregisterPlugin(instance);
            bukkitServer.unregisterCommands(instance);
            throw t;
        }

        int listenerCount = bukkitServer.getPluginManager().countHandlersFor(instance);
        return new LoadedPlugin(
                name, name, version, ecosystem, main, jarPath.toString(),
                cl, instance, cmdNames, listenerCount, enabled, diagnostics);
    }

    private LoadedPlugin loadNukkit(
            Path jarPath,
            URLClassLoader cl,
            JarInspection insp,
            List<Map<String, Object>> diagnostics) throws Exception {
        Map<String, Object> yml = ManifestParsers.parseSimpleYaml(insp.pluginYml);
        String name = str(yml.get("name"));
        String main = str(yml.get("main"));
        String version = strOr(yml.get("version"), "0.0.0");
        String description = strOr(yml.get("description"), "");

        if (name == null || name.isBlank() || main == null || main.isBlank()) {
            throw new PluginLoadException("invalid_manifest", "Nukkit plugin.yml requires 'name' and 'main'");
        }
        if (loaded.containsKey(name.toLowerCase(Locale.ROOT))) {
            throw new PluginLoadException("already_loaded", "plugin already loaded: " + name);
        }

        List<String> apis = new ArrayList<>();
        Object apiObj = yml.get("api");
        if (apiObj instanceof List<?> list) {
            for (Object o : list) {
                apis.add(String.valueOf(o));
            }
        } else if (apiObj instanceof String s && !s.isBlank()) {
            apis.add(s);
        }

        PluginDescription desc = new PluginDescription(name, version, main, apis, description);
        Class<?> rawClass = Class.forName(main, true, cl);
        if (!cn.nukkit.plugin.PluginBase.class.isAssignableFrom(rawClass)) {
            throw new PluginLoadException(
                    "invalid_entrypoint",
                    "Nukkit main class does not extend cn.nukkit.plugin.PluginBase: " + main);
        }
        cn.nukkit.plugin.PluginBase instance = (cn.nukkit.plugin.PluginBase) instantiateNoArg(rawClass);
        PluginLogger logger = new PluginLogger(name, hostContext);
        File dataFolder = dataRoot.resolve(name).toFile();
        instance.lwInit(desc, logger, dataFolder);

        instance.onLoad();
        instance.lwSetEnabled(true);
        instance.onEnable();

        return new LoadedPlugin(
                name, name, version, "nukkit", main, jarPath.toString(),
                cl, instance, Collections.emptyList(), 0, true, diagnostics);
    }

    @SuppressWarnings("unchecked")
    private LoadedPlugin loadFabricOrQuilt(
            Path jarPath,
            URLClassLoader cl,
            JarInspection insp,
            String ecosystem,
            List<Map<String, Object>> diagnostics) throws Exception {
        String id;
        String name;
        String version;
        List<String> mainEntrypoints = new ArrayList<>();
        List<String> serverEntrypoints = new ArrayList<>();

        if ("quilt".equals(ecosystem) && insp.quiltModJson != null) {
            Map<String, Object> root = MiniJson.parseObject(insp.quiltModJson);
            Map<String, Object> loader = root.get("quilt_loader") instanceof Map<?, ?> m
                    ? (Map<String, Object>) m : Collections.emptyMap();
            id = str(loader.get("id"));
            version = strOr(loader.get("version"), "0.0.0");
            Map<String, Object> meta = loader.get("metadata") instanceof Map<?, ?> m
                    ? (Map<String, Object>) m : Collections.emptyMap();
            name = strOr(meta.get("name"), id != null ? id : "unknown");
            if (loader.get("entrypoints") instanceof Map<?, ?> epMap) {
                extractFabricEntrypoints(epMap.get("init"), mainEntrypoints);
                extractFabricEntrypoints(epMap.get("server_init"), serverEntrypoints);
            }
            if (root.get("mixin") != null) {
                diagnostics.add(diag(
                        "warning",
                        "unsupported_mixin",
                        String.valueOf(root.get("mixin")),
                        "Quilt Mixin configs are declared; Mixin bytecode rewriting of vanilla Minecraft internals is not supported by this host."));
            }
        } else {
            Map<String, Object> root = MiniJson.parseObject(insp.fabricModJson);
            id = str(root.get("id"));
            name = strOr(root.get("name"), id != null ? id : "unknown");
            version = strOr(root.get("version"), "0.0.0");
            if (root.get("entrypoints") instanceof Map<?, ?> epMap) {
                extractFabricEntrypoints(epMap.get("main"), mainEntrypoints);
                extractFabricEntrypoints(epMap.get("server"), serverEntrypoints);
            }
            if (root.get("mixins") instanceof List<?> mixins && !mixins.isEmpty()) {
                diagnostics.add(diag(
                        "warning",
                        "unsupported_mixin",
                        mixins.toString(),
                        "Fabric declares Mixin config(s); vanilla Minecraft Mixin transformation is not executed by this sidecar shim."));
            }
            if (root.get("accessWidener") instanceof String aw && !aw.isBlank()) {
                diagnostics.add(diag(
                        "warning",
                        "unsupported_access_widener",
                        aw,
                        "Fabric declares an accessWidener; bytecode access widening is not executed by this sidecar shim."));
            }
        }

        if (id == null || id.isBlank()) {
            throw new PluginLoadException("invalid_manifest", ecosystem + " mod descriptor requires 'id'");
        }
        if (loaded.containsKey(id.toLowerCase(Locale.ROOT))) {
            throw new PluginLoadException("already_loaded", "mod already loaded: " + id);
        }
        if (mainEntrypoints.isEmpty() && serverEntrypoints.isEmpty()) {
            throw new PluginLoadException(
                    "missing_entrypoint", ecosystem + " descriptor declares no entrypoints.main or entrypoints.server");
        }

        List<Object> instances = new ArrayList<>();
        String primaryClass = !mainEntrypoints.isEmpty() ? mainEntrypoints.get(0) : serverEntrypoints.get(0);

        for (String clsName : mainEntrypoints) {
            Class<?> cls = Class.forName(clsName, true, cl);
            if (!ModInitializer.class.isAssignableFrom(cls)) {
                throw new PluginLoadException(
                        "invalid_entrypoint",
                        "Fabric entrypoint does not implement net.fabricmc.api.ModInitializer: " + clsName);
            }
            ModInitializer mod = (ModInitializer) instantiateNoArg(cls);
            mod.onInitialize();
            instances.add(mod);
        }

        for (String clsName : serverEntrypoints) {
            Class<?> cls = Class.forName(clsName, true, cl);
            if (!DedicatedServerModInitializer.class.isAssignableFrom(cls)) {
                throw new PluginLoadException(
                        "invalid_entrypoint",
                        "Fabric server entrypoint does not implement DedicatedServerModInitializer: " + clsName);
            }
            DedicatedServerModInitializer mod = (DedicatedServerModInitializer) instantiateNoArg(cls);
            mod.onInitializeServer();
            instances.add(mod);
        }

        return new LoadedPlugin(
                id, name, version, ecosystem, primaryClass, jarPath.toString(),
                cl, instances, Collections.emptyList(), 0, true, diagnostics);
    }

    @SuppressWarnings("unchecked")
    private LoadedPlugin loadForgeOrNeoForge(
            Path jarPath,
            URLClassLoader cl,
            JarInspection insp,
            String ecosystem,
            List<Map<String, Object>> diagnostics) throws Exception {
        String rawToml = "neoforge".equals(ecosystem) && insp.neoforgeModsToml != null
                ? insp.neoforgeModsToml : insp.forgeModsToml;
        Map<String, Object> toml = ManifestParsers.parseSimpleToml(rawToml);

        List<Map<String, Object>> mods = toml.get("mods") instanceof List<?> l
                ? (List<Map<String, Object>>) l : Collections.emptyList();
        if (mods.isEmpty()) {
            throw new PluginLoadException("invalid_manifest", ecosystem + " mods.toml requires at least one [[mods]] entry");
        }
        Map<String, Object> firstMod = mods.get(0);
        String modId = str(firstMod.get("modId"));
        String version = strOr(firstMod.get("version"), "0.0.0");
        String displayName = strOr(firstMod.get("displayName"), modId != null ? modId : "unknown");
        String explicitMain = str(firstMod.get("mainClass"));
        if (explicitMain == null) {
            explicitMain = str(firstMod.get("entrypoint"));
        }
        if (explicitMain == null && insp.manifestMainClass != null) {
            explicitMain = insp.manifestMainClass;
        }

        if (modId == null || modId.isBlank()) {
            throw new PluginLoadException("invalid_manifest", "[[mods]] entry is missing required 'modId'");
        }
        if (loaded.containsKey(modId.toLowerCase(Locale.ROOT))) {
            throw new PluginLoadException("already_loaded", "mod already loaded: " + modId);
        }

        if (toml.get("mixins") instanceof List<?> mixins && !mixins.isEmpty()) {
            diagnostics.add(diag(
                    "warning",
                    "unsupported_mixin",
                    mixins.toString(),
                    ecosystem + " declares [[mixins]] config(s); Mixin bytecode rewriting is not supported by this host."));
        }
        if (insp.manifestMixinConfigs != null && !insp.manifestMixinConfigs.isBlank()) {
            diagnostics.add(diag(
                    "warning",
                    "unsupported_mixin",
                    insp.manifestMixinConfigs,
                    "JAR MANIFEST.MF declares MixinConfigs; Mixin bytecode rewriting is not supported by this host."));
        }

        String foundClass = explicitMain;
        Object instance = null;
        boolean executed = false;

        if (foundClass == null) {
            for (String candidate : insp.classNames) {
                if (candidate.contains("$") || candidate.equals("module-info")) {
                    continue;
                }
                try {
                    Class<?> cls = Class.forName(candidate, false, cl);
                    net.minecraftforge.fml.common.Mod forgeAnn =
                            cls.getAnnotation(net.minecraftforge.fml.common.Mod.class);
                    net.neoforged.fml.common.Mod neoAnn =
                            cls.getAnnotation(net.neoforged.fml.common.Mod.class);
                    if ((forgeAnn != null && modId.equals(forgeAnn.value()))
                            || (neoAnn != null && modId.equals(neoAnn.value()))) {
                        foundClass = candidate;
                        break;
                    }
                } catch (LinkageError err) {
                    diagnostics.add(diag(
                            "warning",
                            "unsupported_bytecode_dependency",
                            candidate,
                            "Skipped scanning class due to missing dependency: " + err.getMessage()));
                }
            }
        }

        if (foundClass == null) {
            diagnostics.add(diag(
                    "warning",
                    "entrypoint_not_found",
                    modId,
                    "No @Mod(\"" + modId + "\") class or explicit mainClass found; metadata loaded without executing entrypoint."));
            return new LoadedPlugin(
                    modId, displayName, version, ecosystem, "", jarPath.toString(),
                    cl, null, Collections.emptyList(), 0, false, diagnostics);
        }

        try {
            Class<?> entryCls = Class.forName(foundClass, true, cl);
            instance = instantiateNoArg(entryCls);
            executed = true;
        } catch (NoSuchMethodException ex) {
            diagnostics.add(diag(
                    "warning",
                    "unsupported_constructor_signature",
                    foundClass,
                    "Mod entrypoint requires constructor injection (e.g. IEventBus / ModContainer) not yet provided by this shim."));
        } catch (LinkageError err) {
            diagnostics.add(diag(
                    "warning",
                    "unsupported_bytecode_dependency",
                    foundClass,
                    "Mod entrypoint references missing Forge/NMS classes: " + err.getMessage()));
        }

        return new LoadedPlugin(
                modId, displayName, version, ecosystem, foundClass, jarPath.toString(),
                cl, instance, Collections.emptyList(), 0, executed, diagnostics);
    }

    private static void extractFabricEntrypoints(Object raw, List<String> target) {
        if (raw instanceof String s && !s.isBlank()) {
            target.add(s);
        } else if (raw instanceof List<?> list) {
            for (Object item : list) {
                if (item instanceof String s && !s.isBlank()) {
                    target.add(s);
                } else if (item instanceof Map<?, ?> map && map.get("value") instanceof String v && !v.isBlank()) {
                    target.add(v);
                }
            }
        }
    }

    private static Object instantiateNoArg(Class<?> cls) throws Exception {
        Constructor<?> ctor = cls.getDeclaredConstructor();
        ctor.setAccessible(true);
        try {
            return ctor.newInstance();
        } catch (InvocationTargetException ex) {
            Throwable cause = ex.getCause();
            if (cause instanceof Exception e) {
                throw e;
            }
            if (cause instanceof Error err) {
                throw err;
            }
            throw ex;
        }
    }

    private static String detectEcosystem(JarInspection insp, String hint) {
        if (hint != null && !hint.isBlank()) {
            String h = hint.toLowerCase(Locale.ROOT).trim();
            if (Set.of("bukkit", "spigot", "paper", "fabric", "quilt", "nukkit", "forge", "neoforge").contains(h)) {
                return h;
            }
        }
        if (insp.fabricModJson != null) {
            return "fabric";
        }
        if (insp.quiltModJson != null) {
            return "quilt";
        }
        if (insp.neoforgeModsToml != null) {
            return "neoforge";
        }
        if (insp.forgeModsToml != null) {
            return "forge";
        }
        if (insp.paperPluginYml != null) {
            return "paper";
        }
        if (insp.pluginYml != null) {
            Map<String, Object> yml = ManifestParsers.parseSimpleYaml(insp.pluginYml);
            if (yml.containsKey("api") && !yml.containsKey("api-version")) {
                return "nukkit";
            }
            return "bukkit";
        }
        return null;
    }

    private static JarInspection inspectJar(Path jarPath, List<Map<String, Object>> diagnostics) throws IOException {
        JarInspection insp = new JarInspection();
        Set<String> mixinSamples = new LinkedHashSet<>();
        Set<String> nmsSamples = new LinkedHashSet<>();
        Set<String> cbSamples = new LinkedHashSet<>();
        int scanned = 0;

        try (JarFile jar = new JarFile(jarPath.toFile())) {
            Manifest mf = jar.getManifest();
            if (mf != null) {
                Attributes attrs = mf.getMainAttributes();
                insp.manifestMainClass = attrs.getValue("Main-Class");
                insp.manifestMixinConfigs = attrs.getValue("MixinConfigs");
            }
            Enumeration<JarEntry> entries = jar.entries();
            while (entries.hasMoreElements()) {
                JarEntry entry = entries.nextElement();
                if (entry.isDirectory()) {
                    continue;
                }
                String name = entry.getName();
                switch (name) {
                    case "plugin.yml" -> insp.pluginYml = readEntryUtf8(jar, entry);
                    case "paper-plugin.yml" -> insp.paperPluginYml = readEntryUtf8(jar, entry);
                    case "config.yml" -> insp.configYml = readEntryUtf8(jar, entry);
                    case "fabric.mod.json" -> insp.fabricModJson = readEntryUtf8(jar, entry);
                    case "quilt.mod.json" -> insp.quiltModJson = readEntryUtf8(jar, entry);
                    case "META-INF/mods.toml" -> insp.forgeModsToml = readEntryUtf8(jar, entry);
                    case "META-INF/neoforge.mods.toml" -> insp.neoforgeModsToml = readEntryUtf8(jar, entry);
                    default -> {
                        if (name.endsWith(".class") && !name.startsWith("META-INF/")) {
                            insp.classNames.add(name.substring(0, name.length() - 6).replace('/', '.'));
                            if (scanned < MAX_DIAGNOSTIC_SCAN_CLASSES) {
                                scanned++;
                                byte[] bytes = readEntryBytes(jar, entry, 262144);
                                ClassFileInspector.ScanResult sr = ClassFileInspector.scanClassBytes(bytes);
                                if (sr.referencesMixin()) {
                                    mixinSamples.addAll(sr.sampleTargets());
                                }
                                if (sr.referencesNms()) {
                                    nmsSamples.addAll(sr.sampleTargets());
                                }
                                if (sr.referencesCraftBukkit()) {
                                    cbSamples.addAll(sr.sampleTargets());
                                }
                            }
                        }
                    }
                }
            }
        }

        if (!mixinSamples.isEmpty()) {
            diagnostics.add(diag(
                    "warning",
                    "unsupported_mixin_bytecode",
                    String.join(", ", mixinSamples),
                    "JAR bytecode references SpongePowered Mixin classes not executed by this host."));
        }
        if (!nmsSamples.isEmpty()) {
            diagnostics.add(diag(
                    "warning",
                    "unsupported_nms_bytecode",
                    String.join(", ", nmsSamples),
                    "JAR bytecode references net.minecraft.* internals absent from LivingWorld's native Goose core."));
        }
        if (!cbSamples.isEmpty()) {
            diagnostics.add(diag(
                    "warning",
                    "unsupported_craftbukkit_bytecode",
                    String.join(", ", cbSamples),
                    "JAR bytecode references org.bukkit.craftbukkit.* internals not exposed by this shim."));
        }
        return insp;
    }

    private static String readEntryUtf8(JarFile jar, JarEntry entry) throws IOException {
        return new String(readEntryBytes(jar, entry, 1048576), StandardCharsets.UTF_8);
    }

    private static byte[] readEntryBytes(JarFile jar, JarEntry entry, int maxBytes) throws IOException {
        try (InputStream in = jar.getInputStream(entry)) {
            return in.readNBytes(maxBytes);
        }
    }

    private static boolean closeQuietly(URLClassLoader cl) {
        try {
            cl.close();
            return true;
        } catch (IOException ignored) {
            return false;
        }
    }

    private Map<String, Object> fail(String code, String message, List<Map<String, Object>> diagnostics) {
        HostContext.Snapshot snap = hostContext.drain();
        Map<String, Object> out = new LinkedHashMap<>();
        out.put("ok", false);
        out.put("code", code);
        out.put("message", message);
        out.put("diagnostics", diagnostics);
        out.put("logs", snap.logs());
        out.put("messages", snap.messages());
        out.put("actions", snap.actions());
        return out;
    }

    private static Map<String, Object> diag(String severity, String code, String target, String message) {
        Map<String, Object> d = new LinkedHashMap<>();
        d.put("severity", severity);
        d.put("code", code);
        d.put("target", target);
        d.put("message", message);
        return d;
    }

    private static String str(Object o) {
        return o != null ? String.valueOf(o) : null;
    }

    private static String strOr(Object o, String fallback) {
        return o != null ? String.valueOf(o) : fallback;
    }

    private static final class JarInspection {
        String pluginYml;
        String paperPluginYml;
        String configYml;
        String fabricModJson;
        String quiltModJson;
        String forgeModsToml;
        String neoforgeModsToml;
        String manifestMainClass;
        String manifestMixinConfigs;
        final List<String> classNames = new ArrayList<>();
    }

    private static final class PluginLoadException extends Exception {
        final String code;

        PluginLoadException(String code, String message) {
            super(message);
            this.code = code;
        }
    }
}
