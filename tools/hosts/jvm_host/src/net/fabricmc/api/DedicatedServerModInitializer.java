package net.fabricmc.api;

/** Fabric / Quilt compatible dedicated-server mod initializer contract. */
@FunctionalInterface
public interface DedicatedServerModInitializer {
    void onInitializeServer();
}
