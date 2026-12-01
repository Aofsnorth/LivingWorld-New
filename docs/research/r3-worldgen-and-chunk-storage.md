# Research Cluster R3: Worldgen, Chunk Storage & Starlight-Class Lighting Engines

> Date Opened: `2026-12-01`. Ideas and architectural principles only; zero code copied.

## Opened Primary Sources

1. **PaperMC Starlight — Technical Details of Fast Vanilla-Exact Light Propagation**
   - **URL**: [https://github.com/PaperMC/Starlight/blob/fabric/TECHNICAL_DETAILS.md](https://github.com/PaperMC/Starlight/blob/fabric/TECHNICAL_DETAILS.md)
   - **Date Opened**: `2026-12-01`
   - **License**: `LGPL-3.0` (concepts/algorithm analysis only; zero code copied)
   - **Key Findings**:
     - Starlight achieves 12x–44x fewer block-state reads and 1.7x–7.4x fewer light reads than legacy Vanilla by propagating light outward from a queued source (checking only the neighbor being pushed to, short-circuiting when `currentLevel >= lightValue - 1`, skipping the incoming face, and not queueing `lightValue <= 1`) using flat FIFO arrays instead of hash-set recalculation.
     - Light nibble arrays (`2048 B` per 16×16×16 section) are only initialized within a 1-section Chebyshev radius of non-empty sections; empty sky columns propagate without allocating intermediate arrays.
     - Vanilla 1.20+ adopted Starlight's core propagation principles, confirming exact vanilla light-level equivalence is achievable with flat array BFS.
   - **Decision Supported**: LivingWorld-New's lighting engine (`src/world/light/`) uses flat array-backed BFS queues on reusable Goose scratch buffers (`T[>..<]`), split 2 KiB sky/block light nibble sections, and per-section non-air counters to skip empty sections in O(1) while preserving exact vanilla light levels.

2. **Data Locality — Robert Nystrom (*Game Programming Patterns*)**
   - **URL**: [https://gameprogrammingpatterns.com/data-locality.html](https://gameprogrammingpatterns.com/data-locality.html)
   - **Date Opened**: `2026-12-01`
   - **Key Findings**:
     - Pointer chasing across heap-allocated objects causes CPU cache-line stalls (hundreds of cycles per miss), making contiguous flat arrays up to 50x faster than pointer-linked object graphs.
     - Hot/cold splitting and packed active arrays (swapping active elements to the front to avoid branch mispredictions and wasted cache fetches) dramatically improve tick-loop throughput.
   - **Decision Supported**: Justifies LivingWorld-New's contiguous `root struct` / `slot_pool<T>` storage, 3-tier paletted chunk sections (`4b/8b/16b`), CSR spatial hash grid (`src/entity/spatial.goose`), and hot/cold splitting of entity and chunk metadata.
