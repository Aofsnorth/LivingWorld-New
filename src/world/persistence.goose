// World persistence facade: level metadata & LWR2 region chunk storage.
//
// Public invariants:
// - World-layer facade: zero imports from `src/protocol/*`; re-exports level metadata (`meta`),
//   LWR2 chunk/region codecs (`chunks`), and Java 26.3 chunk tickets (`tickets`).
namespace persistence;

import world.persistence.meta;
import world.persistence.chunks;
import world.persistence.tickets;
