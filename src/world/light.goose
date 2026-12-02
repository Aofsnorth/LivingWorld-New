// Starlight-style 3D Skylight & Blocklight Propagation Engine Facade.
//
// Public invariants:
// - World-layer facade: zero imports from `src/protocol/*`; re-exports reusable BFS queues (`core`),
//   single-chunk (`single`), full 3x3 (`recompute_3x3`), and incremental relighting (`incremental`).
namespace light;

import world.light.core;
import world.light.single;
import world.light.recompute_3x3;
import world.light.incremental;
