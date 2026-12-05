# LivingWorld-New Engineering Standards — Protocol Engineering, Bedrock/NetherNet, Resource Packs, Security & Extension Compatibility

> Part of the [LivingWorld-New Engineering Constitution](../../AGENTS.md) (V2). Sections 21–24: Java 26.3 (`777`) & Bedrock 26.66 (`2225`) protocol engineering, Bedrock/NetherNet/auth, resource packs & presentation, security-by-design & cryptography, and extension ecosystem compatibility honesty.
>
> **Enforcement Status Legend** (canonical 5-level taxonomy per [01-governance-and-agent-contract.md §1.2](./01-governance-and-agent-contract.md#12-normative-terminology-and-enforcement-status-taxonomy)): `[Automatically Enforced]` = verified mechanically by CI, compiler, dependency checker, or test/fuzz gate ([`tools/cli/run_ci.py`](../../tools/cli/run_ci.py), [`tools/cli/check_deps.py`](../../tools/cli/check_deps.py), [`tests/run_tests.goose`](../../tests/run_tests.goose)); `[Manually Verified]` = mandatory requirement enforced through code review, oracle inspection, diff audit, or documented evidence; `[Recommended]` = justified engineering default (`SHOULD` / `SHOULD NOT`); `[Optional]` = selective technique (`MAY`); `[Future Proposal]` = planned improvement not yet active or binding.

---

## 21. Protocol Engineering

### 21.1 Exclusive target wire discipline `[Manually Verified]` `[Automatically Enforced]`

All wire codecs MUST target exclusively the canonical versions defined in [`src/core/version.goose`](../../src/core/version.goose):

- **Java Edition**: Minecraft `26.3` (*Wilderness Bound*), **Protocol `777`**, DataVersion `5023`, Data Pack `121.0`, Resource Pack `97.1`.
- **Bedrock Edition**: Minecraft `26.66` (`1.26.66`), **Protocol `2225`**, official BDS reference `1.26.66.1`.

Verify exact target-specific:

- Packet identifiers (referenced through canonical named constants, never duplicated magic literals).
- Field order and field types.
- Signedness, endianness, and integer widths.
- VarInt and VarLong encoding, bounds, and termination behavior.
- Optional fields, enumerations, and bit masks.
- Length prefixes and registry references.
- Compression and encryption framing.
- Connection-state restrictions.

You MUST NOT infer exact packet layouts from a different Minecraft release, invent unsupported protocol behavior, or add legacy multi-version branches.

### 21.2 Packet lifecycle `[Manually Verified]`

A correct packet is not merely a correctly encoded byte sequence. Verify:

- Trigger and sending tick.
- Relative packet order and recipient selection.
- Connection state, entity visibility, and chunk visibility.
- Tracker state and duplicate suppression.
- Appropriate absence when no state transition occurred.

### 21.3 Packet absence `[Manually Verified]`

An unexpected packet can be as incorrect as a missing packet.

- You MUST NOT send redundant synchronization messages merely to conceal state-management defects.
- You MUST NOT remove expected packets from differential comparisons to mask mismatches.

### 21.4 Recipient correctness `[Manually Verified]`

Verify observable wire behavior from:

- The acting player's perspective.
- The affected player's perspective.
- Relevant observing clients (both same-edition and cross-edition observers).

Do not assume correct self-feedback implies correct observer synchronization.

### 21.5 Protocol state machines `[Automatically Enforced]`

Connection transitions MUST be explicit, bounded, and testable. Verify:

- Initial connection, handshake, and authentication.
- Configuration and resource-pack negotiation.
- Login, play, disconnect, and reconnect.
- Invalid or out-of-order transitions.

Handlers MUST reject packets inappropriate for the current connection state without panicking or leaking partial session state.

### 21.6 Registry negotiation `[Manually Verified]` `[Automatically Enforced]`

Verify exact registry contents, ordering, and identifiers where required by Protocol `777` and Protocol `2225`. Do not assume matching registry entry counts imply matching data or IDs.

### 21.7 Encoding and decoding symmetry `[Automatically Enforced]`

Test round-trip encode/decode behavior where appropriate. However, an encoder and decoder can share the same incorrect assumption; therefore, round-trip tests MUST be supplemented by independent target-version reference fixtures (official server/BDS captures or extracted registries) for critical wire formats.

### 21.8 Numeric wire behavior `[Manually Verified]` `[Automatically Enforced]`

Verify quantization, narrowing, fixed-point representation, and boundary edge cases.

- Do not introduce arbitrary tolerances for motion or position data.
- Where the target protocol uses a specific quantization algorithm, reproduce that exact algorithm and test boundary values.

---

## 22. Bedrock, NetherNet, and Authentication

### 22.1 Official BDS reference `[Manually Verified]`

Use official BDS `1.26.66.1` (Protocol `2225`) and [ADR-0004](../adr/ADR-0004-bedrock-nethernet-transport.md) as the target behavioral reference.

- The documented target reference uses **NetherNet-only** transport.
- You MUST NOT represent a RakNet login as verified authenticated BDS transport parity.

### 22.2 Existing RakNet paths `[Manually Verified]`

Inspect the actual responsibilities of existing RakNet functionality before modifying or removing it. Distinguish explicitly between:

- Existing supported product behavior.
- Diagnostic tooling and LAN-specific behavior.
- Obsolete compatibility.
- Verified official BDS behavior.

You MUST NOT expand unsupported multi-version functionality, and MUST NOT silently remove working authorized functionality without verification.

### 22.3 NetherNet signaling `[Manually Verified]`

Preserve or revalidate the target-observed SDP identity requirement:

```text
a=identity idp.domain=self
```

Inspect the actual signaling implementation and current reference evidence before changing behavior.

### 22.4 Transport boundaries `[Manually Verified]` `[Automatically Enforced]`

Verify applicable transport layers and invariants:

- Signaling, STUN, DTLS, and SCTP.
- Fragmentation, reassembly, reliability, and ordering.
- Connection lifecycle, error handling, and resource limits.

### 22.5 Authentication `[Manually Verified]`

- You MUST NOT bypass authentication or certificate validation merely to achieve login.
- Respect applicable identity and authorization requirements.
- You MUST NOT fabricate authenticated sessions.

### 22.6 Existing BDS blocker `[Manually Verified]`

Consult the authoritative Bedrock evidence records before making claims about authenticated BDS parity:

- [`docs/BEDROCK_LOGIN_EVIDENCE.md`](../BEDROCK_LOGIN_EVIDENCE.md)
- [`docs/BLOCKERS.md`](../BLOCKERS.md)
- [`docs/BEDROCK_E2E_REPORT.md`](../BEDROCK_E2E_REPORT.md)

Determine current authenticated BDS oracle status from actual evidence. A previous unauthenticated login failure remains a blocker until new evidence establishes otherwise. A retail-client spawn is not equivalent to authenticated reference-server comparison.

### 22.7 ResourcePackStack `[Manually Verified]`

Preserve the verified target behavior for `BaseGameVersion`:

```text
*
```

You MUST NOT inject the synthetic `d34cfa4b` resource-pack entry. Any change requires new authoritative target-version evidence.

### 22.8 Mushroom mappings `[Automatically Enforced]`

Generate authoritative `huge_mushroom_bits` mappings for applicable mushroom blocks and stems using the established registry generation pipeline. You MUST NOT manually patch generated native tables.

### 22.9 Bedrock statistical verification `[Manually Verified]`

When exact fixed-seed reproducibility is genuinely unavailable on Bedrock, apply the statistical-verification policy:

- Require at least **1,000** applicable trials.
- Document justified experimental design, equivalence criteria, recorded uncertainty, explicit limitations, and reproducible data summaries.
- Do not treat failure to reject a difference as proof of equivalence.
- Statistical agreement MUST NOT be labeled bit-exact equality.

---

## 23. Resource Packs and Client Presentation

### 23.1 Canonical resource-pack metadata `[Manually Verified]`

Maintain one authoritative source for pack version, pack UUID, module UUID, manifest, hashes, archive identity, and runtime negotiation metadata. Do not duplicate resource-pack version strings across unrelated documents.

### 23.2 BossEvent cooldown pack `[Manually Verified]`

- Established generator: `tools/codegen/gen_bedrock_cooldown_pack.py`
- BossEvent artifact: `livingworld_bedrock_boss_cooldown.mcpack`

Verify the generator, generated archive, runtime metadata, manifest, UUIDs, hashes, and negotiation together.

### 23.3 Version discrepancy prevention `[Manually Verified]`

A historical repository audit identified a discrepancy between a `v2.3.0` documentation reference and a generator declaring `v2.5.0`. Treat this as a permanent warning:

- Do not permanently hardcode historical pack versions into unrelated documentation.
- Determine the active pack identity from current generation and runtime evidence.
- A generator version alone does not prove which pack is active at runtime.

### 23.4 Quarantined packs `[Manually Verified]`

The historical `v1.0.4` and `v1.0.5` HUD archives associated with `livingworld_bedrock_cooldown.mcpack` remain quarantined.

- `src/protocol/resourcepack_cooldown.goose` MUST NOT acquire an unauthorized production activation path for these archives.
- Do not install, distribute, or enable quarantined packs.

### 23.5 Optional pack directory `[Manually Verified]` `[Optional]`

Keep optional pack storage empty by default. Do not require users to install an experimental resource pack merely to conceal server-side correctness defects.

### 23.6 Visual parity `[Manually Verified]`

Verify actual client presentation where packet traces are insufficient, including attack cooldown presentation, crosshair feedback, first- and third-person animations, hurt animation, sounds, particles, inventory display, resource-pack UI, and entity presentation. A similar-looking approximation is not exact visual parity.

### 23.7 Asset licensing `[Manually Verified]`

You MUST NOT commit unauthorized official Minecraft assets. Track only lawful generation tools, metadata, provenance, and reproduction instructions; keep restricted downloaded assets strictly local.

---

## 24. Security Engineering, Cryptography, Trust Boundaries & Extension Honesty

### 24.1 Security-by-design (NIST SSDF, OWASP, CWE) `[Manually Verified]`

Integrate applicable practices from **NIST SSDF**, **OWASP**, **CWE** guidance, and systems-security engineering throughout the development lifecycle:

- Perform lightweight threat modeling for significant protocol, authentication, persistence, native C/FFI, or extension changes.
- Do not defer known critical vulnerabilities until release.
- Vanilla compatibility MUST NEVER justify introducing exploitable vulnerabilities.
- Do not rely exclusively on vulnerability scanners; a clean scanner run is not proof that software is secure.

### 24.2 Untrusted inputs `[Manually Verified]`

Treat all of the following as hostile, untrusted input until validated:

- Network packets, commands, and chat messages.
- NBT payloads and imported worlds.
- Resource packs, behavior packs, and archive contents.
- Configuration files, plugin/extension inputs, and external registry data.
- External network responses, file paths, and authentication claims.

### 24.3 Boundary validation `[Manually Verified]` `[Automatically Enforced]`

Validate length, range, type, encoding, structure, nesting depth, connection state, identity, authorization, and resource requirements at authoritative server boundaries. Do not rely solely on the client or an upstream subsystem to validate input.

### 24.4 Parser safety & bounds discipline `[Automatically Enforced]`

Validate every externally influenced:

- VarInt length and VarLong length (preventing overlong/unterminated encodings).
- String length, array/list count, and buffer offset.
- Packet length, compressed size, and decompressed size.
- NBT nesting depth.
- Fragment count and reassembly size.

All length/offset arithmetic MUST be overflow-safe. Malformed input MUST NOT cause a server-wide uncontrolled panic, out-of-bounds read/write, or process abort.

### 24.5 Server authority `[Manually Verified]`

Clients MUST NOT directly determine authoritative health, inventory, item creation, experience, permissions, world mutation, combat outcomes, entity lifecycle, or movement eligibility. Validate every client action at authoritative boundaries.

### 24.6 Anti-cheat `[Manually Verified]`

Anti-cheat mechanisms MUST have a documented policy and verified behavior. Do not introduce unjustified movement restrictions or false positives that break legitimate vanilla mechanics; distinguish deliberate security policy from exact vanilla behavior.

### 24.7 Resource exhaustion `[Manually Verified]` `[Automatically Enforced]`

Protect against oversized packets, unbounded queues, unbounded connections, decompression bombs, recursive parser exhaustion, malicious fragmentation, excessive entity creation, excessive chunk requests, expensive commands, malicious inventory operations, and unbounded retry loops using explicit limits, backpressure, timeouts, and cleanup.

### 24.8 Authentication and authorization `[Manually Verified]`

Keep authentication (establishing identity) strictly distinct from authorization (determining permitted actions). Check permissions at authoritative execution boundaries and never trust client-supplied privilege assertions.

### 24.9 Least privilege `[Manually Verified]`

Apply minimum required permissions across runtime processes, external services, CI workflows, developer tooling, plugins/extensions, file access, and credentials.

### 24.10 Cryptography & constant-time discipline `[Automatically Enforced]` `[Manually Verified]`

- You MUST NOT design custom cryptographic primitives or introduce custom insecure algorithms.
- Prefer established, audited cryptographic implementations and verified protocol primitives.
- Verify identity, certificate validation, signatures, key exchange, nonces, cryptographic randomness, replay resistance, session lifecycle, and key ownership.
- **Constant-time native helpers**: Secret-dependent comparisons, masking, and timing-sensitive operations in native C (`src/native/lw_crypto.c`, `src/native/lw_crypto_asym.c`, `src/native/lw_dtls_crypto.c`) MUST use the constant-time primitives in [`src/native/lw_crypto_ct.h`](../../src/native/lw_crypto_ct.h) rather than data-dependent branches or `memcmp`.
- **Known Answer Tests (KAT)**: Changes to native cryptographic code MUST pass the KAT suite ([`tests/c/test_lw_crypto_kat.c`](../../tests/c/test_lw_crypto_kat.c)) and test malformed, expired, invalid, truncated, and adversarial authentication inputs.
- You MUST NOT disable signature/certificate verification, weaken validation, reuse nonces incorrectly, or hardcode secrets as a compatibility workaround.
- Document any protocol-required legacy cryptographic behavior and its exact security boundary.

### 24.11 File safety `[Manually Verified]`

Prevent path traversal, unsafe archive extraction (Zip Slip), arbitrary overwrite, unexpected symbolic-link traversal, unauthorized deletion, unbounded file reads, and corrupted persistence imports. Canonicalize and validate destructive-operation targets before writing or deleting.

### 24.12 Secrets `[Manually Verified]`

Never commit or expose private keys, authentication tokens, passwords, session credentials, sensitive account data, or private diagnostic dumps. If a secret is discovered:

1. Do not reproduce the secret value in logs, issues, or reports.
2. Report the exposure immediately.
3. Recommend revocation or rotation.
4. Follow authorized remediation.

### 24.13 Security logging `[Manually Verified]`

Security diagnostics SHOULD provide actionable context (peer state, error category, rejection reason) without leaking secrets, tokens, or unrestricted sensitive packet payloads.

### 24.14 Vulnerability handling `[Manually Verified]`

Document security findings with affected subsystem, preconditions, impact, reproduction evidence, mitigation, verification, and remaining exposure while preserving responsible disclosure boundaries.

### 24.15 Security & fuzz verification `[Automatically Enforced]`

Security-relevant and protocol-parser changes MUST include applicable verification:

- Malformed-input, boundary, and invalid connection-state tests.
- Authorization and privilege-boundary tests.
- Parser and framing fuzzing — including the mandatory CI IPC framing fuzz suite [`tools/difftest/test_ipc_framing_fuzz.py`](../../tools/difftest/test_ipc_framing_fuzz.py) (enforced via `py_ipc_framing_fuzz` in [`tools/cli/run_ci.py`](../../tools/cli/run_ci.py)).
- NBT fuzzing and resource-exhaustion / compression-bomb tests.
- Native memory-safety and crypto KAT verification ([`tests/c/test_lw_crypto_kat.c`](../../tests/c/test_lw_crypto_kat.c)).

### 24.16 Extension Ecosystem Trust Boundaries & 9-Level Compatibility Taxonomy `[Manually Verified]` `[Automatically Enforced]`

Plugin, mod, and add-on ecosystems potentially relevant to LivingWorld-New include:

- **Java ecosystems**: Bukkit, Spigot, Paper, Folia, Sponge, Fabric, Forge, NeoForge.
- **Bedrock ecosystems**: Official Bedrock add-ons, Behavior packs, Resource packs, Script API, PocketMine-MP, Nukkit and compatible forks, Dragonfly, Endstone.

Listing an ecosystem here does **not** mean it is implemented or officially supported. All compatibility claims MUST be reported honestly in [`docs/COMPATIBILITY_MATRIX.md`](../COMPATIBILITY_MATRIX.md) (anchored to [`docs/SECURITY_EXTENSION_MODEL.md`](../SECURITY_EXTENSION_MODEL.md) and [ADR-extension-architecture](../adr/ADR-extension-architecture.md)) using the **9-Level Extension Ecosystem Compatibility Taxonomy**:

| Level | Classification | What It Proves (and What It Does NOT Prove) |
|---|---|---|
| **1** | **Ecosystem discovery** | Recognizes directory layout, archive format, or ecosystem marker only. |
| **2** | **Configuration recognition** | Parses ecosystem-specific config files/keys without executing code. |
| **3** | **Metadata compatibility** | Parses descriptors/manifests (e.g., `plugin.yml`, `manifest.json`) and dependency graphs. A descriptor parser is **not** a plugin runtime. |
| **4** | **API compatibility** | Exposes matching surface types/events/commands for a documented subset of APIs. |
| **5** | **Source compatibility** | Allows recompiling or transpiling source against LivingWorld-New SDK/adapters. |
| **6** | **Binary compatibility** | Loads unmodified compiled artifacts via an authorized compatible runtime/bridge. |
| **7** | **Runtime compatibility** | Executes lifecycle hooks, scheduling, IPC, and error isolation reliably under load. |
| **8** | **Behavioral compatibility** | Matches upstream ecosystem semantics, event ordering, and side effects under test. |
| **9** | **Cross-edition adaptation** | Safely bridges extension behavior across Java and Bedrock clients without splitting authoritative simulation. |

**Mandatory Extension Honesty & Isolation Rules**:

- **No overclaiming**: You MUST NOT claim binary, runtime, or universal cross-edition plugin compatibility without verified end-to-end evidence at that level. An extension-loader or manifest-parser test proves at most Level 3 (or partial Level 4), never Level 6–9.
- **Foreign runtime realism**: A native Goose server cannot transparently execute unmodified JVM (`.jar`), PHP (`.phar`), Go, C++, or JS bytecode without an explicitly authorized, isolated runtime or IPC adapter.
- **Preserve the native core**: Extensions MUST NOT bypass authoritative simulation invariants, dependency DAG rules, or security trust boundaries (`docs/SECURITY_EXTENSION_MODEL.md`).
- **Scope discipline**: Governance documentation does not authorize implementing missing third-party ecosystems; isolated compatibility adapters or optional runtimes MAY be added only when explicitly authorized and architecturally justified.
