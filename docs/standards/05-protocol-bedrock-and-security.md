# LivingWorld-New Engineering Standards — Protocol Engineering, Bedrock/NetherNet, Resource Packs & Security

> Part of the [LivingWorld-New Engineering Constitution](../../AGENTS.md). Sections 21–24: Java/Bedrock protocol engineering, Bedrock/NetherNet/auth, resource packs & presentation, and security/trust boundaries.

---

## 21. Protocol Engineering

### 21.1 Wire correctness

Verify exact target-specific:

- Packet identifiers.
- Field order.
- Field types.
- Signedness.
- Endianness.
- Integer widths.
- VarInt and VarLong behavior.
- Optional fields.
- Enumerations.
- Bit masks.
- Length prefixes.
- Registry references.
- Compression.
- Encryption.
- Connection-state restrictions.

Do not infer exact packet layouts from a different release.

### 21.2 Packet lifecycle

A correct packet is not merely a correctly encoded byte sequence.

Verify:

- Trigger.
- Sending tick.
- Relative order.
- Recipient selection.
- Connection state.
- Entity visibility.
- Chunk visibility.
- Tracker state.
- Duplicate suppression.
- Appropriate absence.

### 21.3 Packet absence

An unexpected packet can be as incorrect as a missing packet.

Do not send redundant synchronization messages merely to conceal state-management defects.

Do not remove expected packets from comparisons.

### 21.4 Recipient correctness

Verify behavior from:

- The acting player's perspective.
- The affected player's perspective.
- Relevant observing clients.

Do not assume correct self-feedback implies correct observer synchronization.

### 21.5 Protocol state machines

Connection transitions MUST be explicit and testable.

Verify:

- Initial connection.
- Handshake.
- Authentication.
- Configuration.
- Resource-pack negotiation.
- Login.
- Play.
- Disconnect.
- Reconnect.
- Invalid transitions.

Reject packets inappropriate for the current state.

### 21.6 Registry negotiation

Verify exact registry contents, ordering, and identifiers where required.

Do not assume matching registry counts imply matching data.

### 21.7 Encoding and decoding symmetry

Test round-trip behavior where appropriate.

However, an encoder and decoder can share the same incorrect assumption.

Round-trip tests MUST be supplemented by independent reference fixtures for critical wire formats.

### 21.8 Numeric wire behavior

Verify quantization, narrowing, fixed-point representation, and edge cases.

Do not introduce arbitrary tolerances for motion or position data.

Where the target uses a specific quantization algorithm, reproduce that algorithm and test boundary values.

---

## 22. Bedrock, NetherNet, and Authentication

### 22.1 Official BDS reference

Use official BDS `1.26.66.1` as the target behavioral reference.

The documented reference uses NetherNet-only transport.

Do not represent a RakNet login as verified authenticated BDS transport parity.

### 22.2 Existing RakNet paths

Inspect the actual responsibilities of existing RakNet functionality before modifying or removing it.

Distinguish:

- Existing supported product behavior.
- Diagnostic tooling.
- LAN-specific behavior.
- Obsolete compatibility.
- Verified official BDS behavior.

Do not expand unsupported multi-version functionality.

Do not remove working authorized functionality without verification.

### 22.3 NetherNet signaling

Preserve or revalidate the target-observed SDP identity requirement:

```text
a=identity idp.domain=self
```

Inspect the actual signaling implementation and current reference evidence before changing behavior.

### 22.4 Transport boundaries

Verify applicable:

- Signaling.
- STUN.
- DTLS.
- SCTP.
- Fragmentation.
- Reassembly.
- Reliability.
- Ordering.
- Connection lifecycle.
- Error handling.
- Resource limits.

### 22.5 Authentication

Do not bypass authentication or certificate validation merely to achieve login.

Respect applicable identity and authorization requirements.

Do not fabricate authenticated sessions.

### 22.6 Existing BDS blocker

Consult:

- `docs/BEDROCK_LOGIN_EVIDENCE.md`
- `docs/BLOCKERS.md`
- `docs/BEDROCK_E2E_REPORT.md`

Determine current authenticated BDS oracle status from actual evidence.

A previous unauthenticated login failure remains a blocker until new evidence establishes otherwise.

A retail-client spawn is not equivalent to authenticated reference-server comparison.

### 22.7 ResourcePackStack

Preserve the verified target behavior for `BaseGameVersion`:

```text
*
```

Do not inject the synthetic `d34cfa4b` resource-pack entry.

Any change requires new authoritative evidence.

### 22.8 Mushroom mappings

Generate authoritative `huge_mushroom_bits` mappings for applicable mushroom blocks and stems.

Use the established registry generation pipeline.

Do not manually patch generated native tables.

### 22.9 Bedrock statistical verification

When exact fixed-seed reproducibility is genuinely unavailable, use the project's existing statistical-verification policy.

Require:

- At least 1,000 applicable trials.
- Justified experimental design.
- Appropriate equivalence criteria.
- Recorded uncertainty.
- Explicit limitations.
- Reproducible data summaries.

Do not treat failure to reject a difference as proof of equivalence.

Statistical agreement MUST NOT be labeled bit-exact equality.

---

## 23. Resource Packs and Client Presentation

### 23.1 Canonical resource-pack metadata

Maintain a clearly defined canonical source for:

- Version.
- Pack UUID.
- Module UUID.
- Manifest.
- Hashes.
- Archive identity.
- Runtime negotiation metadata.

Do not duplicate resource-pack version strings throughout unrelated documents.

### 23.2 BossEvent cooldown pack

The established generator is:

`tools/codegen/gen_bedrock_cooldown_pack.py`

The BossEvent artifact is:

`livingworld_bedrock_boss_cooldown.mcpack`

Verify the generator, generated archive, runtime metadata, manifest, UUIDs, hashes, and negotiation together.

### 23.3 Version discrepancy prevention

The audited repository contained a documentation discrepancy between a v2.3.0 reference and a generator declaring v2.5.0.

Treat this as an example of why metadata must remain synchronized.

Do not permanently hardcode either historical value into unrelated documentation.

Determine the actual active pack identity from current generation and runtime evidence.

A generator version alone does not prove which pack is active.

### 23.4 Quarantined packs

The historical v1.0.4 and v1.0.5 HUD archives associated with:

`livingworld_bedrock_cooldown.mcpack`

remain quarantined.

`src/protocol/resourcepack_cooldown.goose` MUST NOT acquire an unauthorized production activation path for these archives.

Do not install, distribute, or enable quarantined packs.

### 23.5 Optional pack directory

Keep optional pack storage empty by default.

Do not require users to install an experimental resource pack merely to conceal server-side correctness defects.

### 23.6 Visual parity

Verify actual client presentation where packet traces are insufficient.

Relevant features include:

- Attack cooldown presentation.
- Crosshair feedback.
- First-person animation.
- Third-person animation.
- Hurt animation.
- Sounds.
- Particles.
- Inventory display.
- Resource-pack UI.
- Entity presentation.

A similar-looking approximation is not exact visual parity.

### 23.7 Asset licensing

Do not commit unauthorized official assets.

Track lawful generation tools, metadata, provenance, and appropriate instructions.

Keep restricted downloaded assets local.

---

## 24. Security Engineering and Trust Boundaries

### 24.1 Secure development

Apply appropriate secure-development principles from NIST SSDF and relevant systems-security guidance.

Security belongs throughout the development lifecycle.

Do not defer known critical vulnerabilities until release.

### 24.2 Untrusted inputs

Treat the following as untrusted:

- Network packets.
- Commands.
- Chat.
- NBT.
- Imported worlds.
- Resource packs.
- Configuration files.
- Plugin input.
- Network responses.
- External registry data.
- Archive contents.
- File paths.
- Authentication claims.

### 24.3 Validation

Validate applicable:

- Length.
- Range.
- Type.
- Encoding.
- Structure.
- Nesting.
- State.
- Identity.
- Authorization.
- Resource requirements.

Do not rely solely on the client or another subsystem to validate input.

### 24.4 Parser safety

Validate every externally influenced:

- VarInt length.
- VarLong length.
- String length.
- Array count.
- Buffer offset.
- Packet length.
- NBT nesting depth.
- Compressed size.
- Decompressed size.
- Fragment count.
- Reassembly size.

Malformed input MUST NOT cause a server-wide uncontrolled panic or abort.

### 24.5 Server authority

Clients MUST NOT directly determine authoritative:

- Health.
- Inventory.
- Item creation.
- Experience.
- Permissions.
- World mutation.
- Combat outcomes.
- Entity lifecycle.
- Movement eligibility.

Validate client actions at authoritative boundaries.

### 24.6 Anti-cheat

Anti-cheat mechanisms MUST have a documented policy and verified behavior.

Do not introduce unjustified movement restrictions or false positives that break legitimate vanilla behavior.

Distinguish deliberate security policy from exact vanilla behavior.

### 24.7 Resource exhaustion

Protect against:

- Oversized packets.
- Unbounded queues.
- Unbounded connections.
- Decompression bombs.
- Recursive parser exhaustion.
- Malicious fragmentation.
- Excessive entity creation.
- Excessive chunk requests.
- Expensive commands.
- Malicious inventory operations.
- Unbounded repeated retries.

Use suitable limits, backpressure, timeouts, and cleanup.

### 24.8 Authentication and authorization

Keep authentication distinct from authorization.

Authentication establishes identity.

Authorization determines permitted actions.

Check permissions at authoritative execution boundaries.

Do not trust client-supplied privilege assertions.

### 24.9 Least privilege

Use the minimum required permissions for:

- Runtime processes.
- External services.
- CI workflows.
- Developer tooling.
- Plugins.
- File access.
- Credentials.

### 24.10 Cryptography

Do not design custom cryptographic primitives.

Use appropriate established implementations.

Verify:

- Identity.
- Certificate validation.
- Signatures.
- Key exchange.
- Nonces.
- Randomness.
- Replay resistance.
- Session lifecycle.
- Key ownership.

Do not disable security checks as a compatibility workaround.

### 24.11 File safety

Prevent applicable:

- Path traversal.
- Unsafe archive extraction.
- Arbitrary overwrite.
- Unexpected symbolic-link traversal.
- Unauthorized deletion.
- Unbounded file reads.
- Corrupted persistence imports.

Resolve and validate destructive-operation targets.

### 24.12 Secrets

Never commit or expose:

- Private keys.
- Authentication tokens.
- Passwords.
- Session credentials.
- Sensitive account information.
- Private diagnostic data.

If a secret is discovered:

- Do not reproduce the value.
- Report the exposure.
- Recommend revocation or rotation.
- Follow authorized remediation.

### 24.13 Security logging

Security diagnostics SHOULD provide actionable context without leaking secrets or unnecessary personal information.

Do not log unrestricted sensitive packet contents.

### 24.14 Vulnerability handling

Document relevant findings with:

- Affected subsystem.
- Preconditions.
- Impact.
- Reproduction evidence.
- Mitigation.
- Verification.
- Remaining exposure.

Preserve responsible disclosure boundaries.

### 24.15 Security verification

Relevant changes require appropriate:

- Malformed-input tests.
- Boundary tests.
- Authorization tests.
- Parser fuzzing.
- NBT fuzzing.
- Resource-exhaustion tests.
- Native memory-safety checks.
- Invalid connection-state tests.
