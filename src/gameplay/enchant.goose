// Edition-agnostic vanilla enchanting formulas, item enchantment attachment sets,
// compatibility rules, anvil combining, table level costs, and enchantment rolling.
//
// Public invariants:
// - Gameplay-layer facade: zero imports from `src/protocol/*`; re-exports enchantment IDs/types,
//   compatibility/applicability rules, formulas, and Java 26.3 LCG table rolling.
namespace enchant;

import gameplay.enchant.types;
import gameplay.enchant.rules;
import gameplay.enchant.formulas;
import gameplay.enchant.table;
