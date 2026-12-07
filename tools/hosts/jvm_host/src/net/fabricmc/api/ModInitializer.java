package net.fabricmc.api;

/** Fabric / Quilt compatible common mod initializer contract. */
@FunctionalInterface
public interface ModInitializer {
    void onInitialize();
}
