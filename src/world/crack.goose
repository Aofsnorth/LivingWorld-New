// Block Cracking & Support-Cascade Facade.
//
// Public invariants:
// - World-layer facade: zero imports from `src/protocol/*`; re-exports mining speed/crack stages (`crack_mining`)
//   and BFS support-cascade rules (`crack_support`).
namespace crack;

import world.crack_mining;
import world.crack_support;
