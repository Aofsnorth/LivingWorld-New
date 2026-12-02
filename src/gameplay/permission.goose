// Edition-agnostic RBAC Permission Engine Facade.
//
// Public invariants:
// - Gameplay-layer facade: zero imports from `src/protocol/*`; re-exports RBAC types, evaluation engine, and JSON persistence.
namespace permission;

import gameplay.permission.types;
import gameplay.permission.engine;
import gameplay.permission.storage;
