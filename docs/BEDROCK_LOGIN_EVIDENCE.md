# Bedrock 2225 NetherNet Login evidence

Verified 2026-11-30 (Asia/Jakarta). Read-only source/log inspection; no
new server execution, authentication attempt, download of executables,
build, or protocol implementation change.

## Release identity

- Mojang launcher manifest:
  https://piston-meta.mojang.com/mc/game/version_manifest_v2.json
  returned latest.release=26.3 and latest.snapshot=26.4-pre-2.
  Release time 2026-09-15T11:23:02Z; manifest entry updated
  2026-11-27T06:59:39Z. Version JSON:
  https://piston-meta.mojang.com/v1/packages/daeed026145a189ff7234dcd8ed5b916dc18fa9b/26.3.json
  declares the server SHA-1 33680f5f2ac32864d6d7cf5e56a705fdb3e05f4c;
  Get-FileHash on .cache/mc-26.3/server.jar matches.
  Official release article: https://www.minecraft.net/en-us/article/minecraft-java-edition-26-3
- Mojang stable Bedrock schema release:
  https://api.github.com/repos/Mojang/bedrock-protocol-docs/releases/latest
  returned v1.26.66, published 2026-11-18T21:46:45Z, protocol 2225.
  https://github.com/Mojang/bedrock-protocol-docs/releases/tag/v1.26.66
  The releases page lists the 1.26.70-preview.26 protocol 2259 as
  prerelease, not the stable target. Individual cached schema files
  can have older 1.26.60-beta.0 x-minecraft-version tags despite
  x-protocol-version=2225; use the enclosing release provenance.
- Official BDS download page:
  https://www.minecraft.net/en-us/download/server/bedrock
  Existing BDS logs establish actual local executable version 1.26.66.1,
  build 53696234, branch r/26_u6. This pass did not download a new archive
  or independently compare a fresh official archive hash.

## Saved observations, not hypotheses

- .cache/bds-nethernet-probe.json: 3 earlier attempts failed at SDP
  media-section matching. .cache/bds-nethernet-http-raw.json: 3 earlier
  attempts returned HTTP 200, body "37", not usable SDP.
- .cache/bds-nethernet-signed.json: 3 attempts reached connected
  PeerConnection, completed ICE and both channels open. Transport-only.
- .cache/bds-nethernet-placeholder.json and
  .cache/bds-nethernet-offline-claims.json: 3 attempts each; all six
  reached connected/completed/open/open and request NetworkSettings
  (193, body 4 bytes), received NetworkSettings (143, body 10 bytes,
  compression threshold 1, algorithm 0), sent Login (1; respectively
  32105 or 32044 body bytes), received PacketViolationWarning (156,
  64-byte body). Its text is "Connection Request invalid.\nreadNoHeader
  failed! packetId: 1". No PlayStatus, StartGame, chunks, spawn; close
  timeout. Prior .cache/bds-nethernet-gameplay.log shows same error.
  Last saved BDS server properties show NetherNet, online-mode=false.
  No proof that any local synthetic identity is accepted by BDS.
- docs/BLOCKERS.md records three prior strict RakNet attempts and actual
  BDS diagnostic that NetherNet is the only supported transport.
  Local RakNet success is not BDS parity.
- These reports retain outgoing Login body SIZE but not the actual
  complete encoded outgoing Login bytes. Error identifies packet 1 and
  connection request validation, not a specific failed field, signature,
  parser stage, or reason for rejecting credentials.

## Framing and independently verified source

Official 2225 schema in
.cache/bedrock-protocol-docs-1.26.66/json/LoginPacketPayload.json
defines BE int32 client network version and a connection-request string
with a runtime validity constraint. This is not a complete authentication
schema. The cached tag's additional_docs/NetherNetOnboardingGuide.md
and https://mojang.github.io/bedrock-protocol-docs/guides/nether-net-onboarding-guide/
describe the HTTP exchange, authenticated client identity, two data
channels, one-byte fragment countdown, and reliable-only fragmentation.
The online guide currently displays preview 2259; the cached stable-tag
copy is the version-specific reference. The guide requires service-issued
GameServerToken verification and proof of possession of its key; it does
not document BDS's internal Login validity check.

Source versions checked via live GitHub API and raw file reads:

- https://api.github.com/repos/Sandertv/gophertunnel/tags?per_page=12
- https://api.github.com/repos/Sandertv/gophertunnel/branches?per_page=100
- https://raw.githubusercontent.com/Sandertv/gophertunnel/v1.62.0/minecraft/protocol/info.go
  actually declares **2193 / 1.26.50** (tag commit
  7a556a07335b663744b50d38062636ad8283f314).
- https://raw.githubusercontent.com/Sandertv/gophertunnel/v1.63.0/minecraft/protocol/info.go
  declares **2225 / 1.26.60** (tag commit
  8c30047d86617a56e1f1871e3a1d47ec4f670d99).
- https://raw.githubusercontent.com/Sandertv/gophertunnel/f2622b724db4e0da97553acd075182bfe2b0e158/minecraft/protocol/info.go
  also declares 2225 / 1.26.60. This is feature/26.60 as inspected,
  commit 2026-10-27T16:49:27Z:
  https://api.github.com/repos/Sandertv/gophertunnel/commits/f2622b724db4e0da97553acd075182bfe2b0e158

Exact compatible-revision sources consulted:

- https://raw.githubusercontent.com/Sandertv/gophertunnel/f2622b724db4e0da97553acd075182bfe2b0e158/minecraft/protocol/packet/login.go
- https://raw.githubusercontent.com/Sandertv/gophertunnel/f2622b724db4e0da97553acd075182bfe2b0e158/minecraft/protocol/writer.go
- https://raw.githubusercontent.com/Sandertv/gophertunnel/f2622b724db4e0da97553acd075182bfe2b0e158/minecraft/protocol/login/request.go
- https://raw.githubusercontent.com/Sandertv/gophertunnel/f2622b724db4e0da97553acd075182bfe2b0e158/minecraft/dial.go
- https://raw.githubusercontent.com/Sandertv/gophertunnel/f2622b724db4e0da97553acd075182bfe2b0e158/minecraft/nethernet.go
- https://raw.githubusercontent.com/Sandertv/gophertunnel/8c30047d86617a56e1f1871e3a1d47ec4f670d99/minecraft/protocol/packet/encoder.go
- https://raw.githubusercontent.com/Sandertv/gophertunnel/8c30047d86617a56e1f1871e3a1d47ec4f670d99/minecraft/protocol/packet/decoder.go
- https://raw.githubusercontent.com/Sandertv/gophertunnel/8c30047d86617a56e1f1871e3a1d47ec4f670d99/minecraft/protocol/packet/transport.go
- https://raw.githubusercontent.com/Sandertv/gophertunnel/8c30047d86617a56e1f1871e3a1d47ec4f670d99/minecraft/protocol/packet/compression.go

The compatible source confirms Login serializes BEInt32(2225) then
ByteSlice (VarUInt32 byte count and bytes). Inner connection request
is LE int32 JSON length, JSON bytes, LE int32 signed client-data token
length, token bytes. Authenticated request uses a serialized certificate
string and service token; authenticated Dialer obtains the actual service
token and passes it and the same connection key to NetherNet identity
dialing and Login encoding. This confirms the structural length framing
in tools/difftest/bedrock_nethernet_game.py:53-55, not the validity of its
synthetic authentication material. The encoder uses per-packet VarUInt32
lengths and negotiated compression, raw flate for algorithm 0, with a
transport-provided batch prefix rather than unconditionally using RakNet's
0xfe. The probe uses no 0xfe, countdown 0, and compression prefix 0 after
NetworkSettings; actual BDS response supports receipt of that packet
sequence, but the outgoing bytes were not retained to prove every field.
Source-compatible protocol 2225 is not a demonstrated successful session
against BDS 1.26.66.1. No claim that a self-signed client token or any
particular envelope mutation will work.

## Next experiment (not executed)

Coordinate an isolated BDS 1.26.66.1 session using a legitimate
authenticated, licensed test account. Prefer retail 26.66 as a control,
then the pinned protocol-2225 gophertunnel client with standard
authentication and NetherNet endpoint, without changing auth validation.
Confirm actual client version and negotiated protocol. Capture successful
Login/PlayStatus, StartGame and spawn before treating this as an oracle.
For the open-source client, instrument pre-compression packet boundary
and outgoing batch length/fragments plus server response sequence.
Record lengths, packet IDs, envelope field names/types, auth mode,
key-binding verification result and redacted structural shape only;
do not log credentials, JWTs, keys, real account IDs, or reusable
assertions. Compare with the saved failure shape after positive control.
If the supported authenticated client fails, preserve error and stop;
do not blindly retry, forge claims, disable verification, or infer an
internal BDS validation branch. Retail control without observable
plaintext Login confirms admission, not exact framing.

## Obsolete-version audit

Commands (read-only):

    rg -n '2193|26\.52|26\.50|26_50|lw_br2193|v26-B' src tools tests config packs --glob '!*.c' --glob '!*.json' --glob '!*.csv'
    rg -n 'v1\.62\.0' src tools tests docs
    rg -n 'legacy|fallback|compatib' src/protocol/bedrock/handshake.goose src/protocol/bedrock_packets/handshake_login.goose src/core/auth/bedrock.goose src/protocol/bedrock/raknet.goose

- Live advertised target is correct: src/core/version.goose:62-63 and
  tools/difftest/bedrock_bot.py:31-32 target 2225/26.66. No old target
  literals found in the searched live non-generated runtime paths.
  Numeric IDs in registry tables are not version identifiers.
- Legitimate rejection/history: tests/test_area02_bedrock_protocol.goose
  (44,99,174,176-187), tests/test_area13_sounds_hud.goose:212-214,
  tests/test_core.goose:425-433, tests/test_area14_crossplay.goose:29
  and docs/DECISIONS.md, docs/VERSION_MIGRATION.md, docs/PARITY.md.
  Keep negative assertions and historical migration evidence.
- Incorrect source provenance: nine source files cite gophertunnel
  v1.62.0 as if it were 2225: bedrock_packets/{constants,creative,
  entities_items,entities_motion,entities_world,entities,handshake_login,
  handshake}.goose and bedrock/session.goose. Prioritize StartGame,
  ResourcePacksInfo/Stack, ItemInstance, ItemStackRequest/Response,
  AvailableCommands and session ordering against the official 2225
  schemas and pinned compatible source before claiming parity. This
  proves a citation/version error, not that every referenced layout is
  wrong. Do not merely replace the citation or mechanically change fields.
- Live compatibility branch worth separate review:
  src/protocol/bedrock_packets/handshake_login.goose:173-205 explicitly
  falls back to legacy pre-Cereal u16le count for ResourcePackClientResponse.
  Check official 2225 Cereal schema and negative tests before retaining
  or removing it under the exclusive-target requirement. No edit made.
- docs/BEDROCK_E2E_REPORT.md:60 describes an earlier retail 1.26.6501.0
  observation; this is historical, not a current 26.66 admission proof.

All local evidence files and existing source remained unchanged during that initial read-only audit.

## Subsequent Cereal migration (2026-11-30)

Reviewed the official v1.26.66 `ResourcePackClientResponsePacketPayload.json` and `Resource_Pack_Client_Response_-_Downloading.json`, the protocol 2168 Cereal migration changelog and gophertunnel v1.63.0 pinned at `8c30047d86617a56e1f1871e3a1d47ec4f670d99`. The old compatibility branch above is now removed. Four selector/name pairs are accepted with canonical bounded lengths and exact EOF; only the downloading variant carries a list. Atomic decode and negative legacy/truncation/trailing/overflow vectors are in the master crossplay suite. Existing local bounds (32 IDs, 64 bytes per ID) are not BDS-derived. Session 69821 passed all five mandatory Goose gates on an isolated combined snapshot; local smoke logs show StartGame and PlayerSpawn after the canonical finished variant. This does not change the six historical official BDS Login rejections or establish full resource-pack negotiation.
