// Vanilla Random Tick Engine Facade (grass, leaves, snow/ice, farmland, fire, crops, saplings).
//
// Public invariants:
// - World-layer facade: zero imports from `src/protocol/*`; re-exports `helpers`, `grass`, `growth`, and `tick`.
namespace randomticks;

import world.randomticks.helpers;
import world.randomticks.grass;
import world.randomticks.growth;
import world.randomticks.tick;
