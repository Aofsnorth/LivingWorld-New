// Edition-agnostic vanilla combat math facade: weapons, shields, sweep attacks,
// armor/toughness, resistance, critical hits, knockback, i-frames, and fall damage.
//
// Public invariants:
// - Gameplay-layer facade: zero imports from `src/protocol/*`; supports Java (default) and Bedrock modes via `g_bedrock_mechanics`.
namespace combat;

import gameplay.combat.types;
import gameplay.combat.weapons;
import gameplay.combat.damage;
