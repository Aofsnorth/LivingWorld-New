// Edition-agnostic Anti-Cheat Engine Facade.
//
// Public invariants:
// - Gameplay-layer facade: zero imports from `src/protocol/*` or higher layers.
// - Re-exports anti-cheat types/constants (`types`), pure check inspectors (`checks`), and violation engine (`engine`).
namespace anticheat;

import gameplay.anticheat.types;
import gameplay.anticheat.checks;
import gameplay.anticheat.engine;
