// LivingWorld YAML Configuration & Environment Override Loader Facade.
//
// Public invariants:
// - Core-layer facade: zero imports from `src/protocol/*` or higher domain layers.
// - Re-exports config structs (`types`), YAML-subset parser (`parser`), and file/env loader (`env`).
namespace config;

import core.config.types;
import core.config.parser;
import core.config.env;
