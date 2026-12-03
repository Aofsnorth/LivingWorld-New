// Online-mode authentication & crypto primitives for Java (Mojang) & Bedrock (Xbox Live / OIDC JWT) Facade.
//
// Public invariants:
// - Core-layer facade: zero imports from `src/protocol/*` or higher domain layers.
// - Re-exports crypto, skin fetch cache, DTLS/SCTP crypto FFI, Bedrock identity types, and JWT parsers.
namespace auth;

import core.auth.crypto;
import core.auth.skin_fetch;
import core.auth.dtls_crypto;
import core.auth.types;
import core.auth.bedrock;
