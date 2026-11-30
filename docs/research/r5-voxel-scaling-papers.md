# Research Cluster R5: Voxel-World Storage, Chunk Streaming, Light Propagation & Scaling Papers

> Date Opened: `2026-12-01`. Ideas only; zero code copied.

## Opened Primary Sources

1. **Hybrid Voxel Formats for Efficient Ray Tracing** — Russel Arbore, Jeffrey Liu, Aidan Wefel, Steven Gao, Eric Shaffer (UIUC, Oct 2024)
   - **URL**: [https://arxiv.org/html/2410.14128v1](https://arxiv.org/html/2410.14128v1)
   - **Date Opened**: `2026-12-01`
   - **License**: `CC BY 4.0`
   - **Key Findings & Decision Supported**:
     - Uncompressed dense voxel grids scale cubically in memory and waste traversal time in empty regions, while hierarchical hybrid formats (dense upper grids `R(...)` over sparse/deduplicated lower levels) achieve Pareto-optimal memory vs. access-speed trade-offs.
     - Supports LivingWorld-New's **paletted/bit-packed 16×16×16 chunk section layout** with per-section non-air counters and homogeneous single-value palettes (empty/air sections skipped in O(1) during lighting, random ticks, serialization, and network streaming), plus Morton/spatial locality ordering for persistence and chunk streaming.

## Inaccessible / Not Opened (Explicitly Noted)
- Proprietary ACM/IEEE paywalled papers on chunk streaming and voxel light propagation were not opened; lighting and Minecraft-specific chunk streaming design decisions are grounded in opened primary sources in `docs/research/r3-minecraft-servers.md` (PaperMC Starlight, CaffeineMC Lithium, C2ME) and `docs/research/r2-multiplayer-networking.md`.
