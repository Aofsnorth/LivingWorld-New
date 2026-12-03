// Edition-agnostic Minecraft Crafting & Crafter Engine Facade.
//
// Public invariants:
// - Gameplay-layer facade: zero imports from `src/protocol/*`; re-exports crafting helpers,
//   shapeless/shaped recipe matchers, and the automated 3x3 Crafter engine.
namespace crafting;

import gameplay.crafting.helpers;
import gameplay.crafting.matcher_shapeless;
import gameplay.crafting.matcher;
import gameplay.crafting.crafter;
