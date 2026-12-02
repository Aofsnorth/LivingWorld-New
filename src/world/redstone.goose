// Vanilla 26.3 Redstone engine facade: wire signal propagation (0..15) & directional connections,
// strong vs weak power through opaque blocks, dust redirection, redstone torch inversion &
// burnout (8 toggles / 60 ticks), repeaters (2/4/6/8 tick delays & locking), comparators
// (compare/subtract & container fullness 0..15), observers (2-tick pulse), pistons & sticky
// pistons (12-block push limit & immovable blocks), pressure plates, buttons, levers, doors,
// trapdoors, fence gates, redstone lamps, and TNT ignition.
//
// Public invariants:
// - World-layer facade: zero imports from `src/protocol/*`; all signal levels are bounded to `[0..15]`.
namespace redstone;

import world.redstone.types;
import world.redstone.power;
import world.redstone.components;
import world.redstone.pistons;
import world.redstone.propagate;
import world.redstone.ticks;
import world.redstone.interact;
