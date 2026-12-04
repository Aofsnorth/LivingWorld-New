// World Chunk Facade (section pools + block/light accessors).
//
// Public invariants:
// - World-layer facade: zero imports from `src/protocol/*`; re-exports section pools (`chunk_sections`) and accessors (`chunk_access`).
namespace chunk;

import world.chunk_sections;
import world.chunk_compact;
import world.chunk_access;
