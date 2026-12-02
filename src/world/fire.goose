// Fire Simulation Facade (flammability tables + fire/soul-fire tick engine).
//
// Public invariants:
// - World-layer facade: zero imports from `src/protocol/*`; re-exports Java 26.3 flammability tables and fire tick engine.
namespace fire;

import world.fire_flammability;
import world.fire_tick;
