# ADR-0004: Bedrock 1.26.66 NetherNet-First Transport Architecture

- **Status:** Accepted (Live Authenticated BDS Login Externally Blocked — see `docs/BEDROCK_LOGIN_EVIDENCE.md`)
- **Date:** `2026-12-03`

## Context & Problem
Historical Bedrock server assumptions relied solely on RakNet v11. However, official BDS `1.26.66.1` startup logs explicitly report: `NetherNet is the only supported transport type`. Treating RakNet as the sole transport would misalign with the pinned Bedrock `26.66` / `1.26.66` (Protocol `2225`) target.

## Options Considered
1. **RakNet-only transport**: Incompatible with official BDS `1.26.66.1` NetherNet-only transport posture.
2. **NetherNet transport stack (`src/protocol/bedrock/nethernet/`) with isolated protocol/palette encoders against `Mojang/bedrock-protocol-docs` tag `v1.26.66` (Selected)**: Implement NetherNet signaling/SCTP framing alongside verified Bedrock `1.26.66` packet & adaptive subchunk v9 encoders, keeping legacy RakNet framing isolated where required for local LAN test tooling.

## Decision & Justification
Adopt NetherNet as the primary target Bedrock `1.26.66` transport (`src/protocol/bedrock/nethernet/`), grounded in official BDS `1.26.66.1` startup evidence and `Mojang/bedrock-protocol-docs` (`v1.26.66`).

## Consequences & Known Limitations
- **Verified**: `W15-P04` `7/7` Bedrock/Crossplay E2E suites PASS (`nethernet_smoke`, `bedrock_version` `5/5`, `bedrock_pack_lifecycle` `5/5`, `bedrock_stats` `1,100/1,100`, `bedrock_cooldown`, `bedrock_hud_quarantine`, `crossplay_e2e`).
- **External Blocker (`RSK-01`)**: Official BDS `1.26.66.1` rejects unauthenticated/synthetic offline `Login` (`readNoHeader failed! packetId: 1`). Automated live BDS gameplay diffs require a licensed Xbox Live / PlayFab `GameServerToken`.
