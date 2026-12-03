// Deterministic Vanilla 26.3 Overworld, Superflat, Nether, and End Terrain Generator Facade.
//
// Public invariants:
// - World-layer facade: zero imports from `src/protocol/*`; deterministic chunk generation given `(seed, cx, cz)`.
namespace terrain;

import world.terrain.biomes;
import world.terrain.noise;
import world.terrain.overworld;
import world.terrain.async_gen;
import world.terrain.structures_overworld;
import world.terrain.dimensions;
