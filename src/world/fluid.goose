// Fluid Simulation Facade (water/lava state, waterlogging, bubble columns + flow/BFS).
//
// Public invariants:
// - World-layer facade: zero imports from `src/protocol/*`; re-exports fluid state predicates (`fluid_state`) and flow simulation (`fluid_flow`).
namespace fluid;

import world.fluid_state;
import world.fluid_flow;
