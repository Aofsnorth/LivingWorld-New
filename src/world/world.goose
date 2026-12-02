// Edition-agnostic World Manager Facade: chunk store, scheduler, 3x3 lighting,
// block mutations, safe spawn caching, and LWR2 region persistence.
//
// Public invariants:
// - World-layer facade: zero imports from `src/protocol/*`; re-exports `types`, `scheduler`, `lighting`,
//   `chunks`, `blocks`, and `tick`.
namespace world;

import world.world.types;
import world.world.scheduler;
import world.world.lighting;
import world.world.chunks;
import world.world.blocks;
import world.world.tick;
