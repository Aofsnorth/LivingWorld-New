// Edition-agnostic Chest, Furnace, Workstation & Hopper Container Store Facade.
//
// Public invariants:
// - Gameplay-layer facade: zero imports from `src/protocol/*`; re-exports container store, codecs,
//   furnaces, hoppers, workstations, and misc block-entity helpers.
namespace container;

import gameplay.container.types;
import gameplay.container.structure_loot;
import gameplay.container.furnace;
import gameplay.container.codec_v3;
import gameplay.container.codec;
import gameplay.container.workstations;
import gameplay.container.workstation_anvil;
import gameplay.container.workstation_brewing;
import gameplay.container.hopper;
import gameplay.container.block_entities;
