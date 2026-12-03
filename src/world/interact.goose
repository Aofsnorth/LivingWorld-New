// Edition-agnostic World Block Interactions Facade:
// Big Dripleaf tilt state machine + comprehensive functional block right-click handlers.
//
// Public invariants:
// - World-layer facade: zero imports from `src/protocol/*`; re-exports `dripleaf` and `functional` interaction handlers.
namespace interact;

import world.interact.dripleaf;
import world.interact.functional;
