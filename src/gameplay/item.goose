// Edition-agnostic vanilla Minecraft 26.3 item registry, durability, and properties facade.
//
// Public invariants:
// - Gameplay-layer facade: zero imports from `src/protocol/*`; re-exports item registry, durability, and predicates.
namespace item;

import gameplay.item.registry;
import gameplay.item.durability;
import gameplay.item.properties;
