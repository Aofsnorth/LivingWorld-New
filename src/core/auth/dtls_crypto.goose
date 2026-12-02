// Native DTLS 1.2 (TLS_ECDHE_ECDSA_WITH_AES_128_GCM_SHA256) and SCTP crypto primitives.
//
// Public invariants:
// - Thin FFI wrappers over `lw_dtls_crypto.c`; all `out` buffers receive appended bytes.
// - Exact key/nonce/signature lengths are required by the C shims: AES-128-GCM takes 16-byte key
//   and 12-byte nonce; P-384 takes 48-byte private key, 96-byte uncompressed public key, and 96-byte raw sig.
namespace auth;

extern fn random_bytes(n: i64, out: u8[>..]&) = "lw_random_bytes";
extern fn crc32c(data: const u8[:]) -> u32 = "lw_crc32c";
extern fn crc32c_sctp_packet(pkt: const u8[:]) -> u32 = "lw_crc32c_sctp_packet";
extern fn hmac_sha256(key: const u8[:], data: const u8[:], out: u8[>..]&) = "lw_hmac_sha256";
extern fn tls12_prf_sha256(secret: const u8[:], label: const u8[:], seed: const u8[:], out_len: i64, out: u8[>..]&) = "lw_tls12_prf_sha256";
extern fn aes128_gcm_encrypt(key16: const u8[:], nonce12: const u8[:], aad: const u8[:], plain: const u8[:], out: u8[>..]&) -> bool = "lw_aes128_gcm_encrypt";
extern fn aes128_gcm_decrypt(key16: const u8[:], nonce12: const u8[:], aad: const u8[:], cipher_and_tag: const u8[:], out: u8[>..]&) -> bool = "lw_aes128_gcm_decrypt";
extern fn dtls12_record_encrypt(key16: const u8[:], iv4: const u8[:], ct: u8, epoch: u16, seq: u64, plain: const u8[:], out: u8[>..]&) -> bool = "lw_dtls12_record_encrypt";
extern fn dtls12_record_decrypt(key16: const u8[:], iv4: const u8[:], ct: u8, ver_maj: u8, ver_min: u8, epoch: u16, seq: u64, frag: const u8[:], plain_out: u8[>..]&) -> bool = "lw_dtls12_record_decrypt";
extern fn p384_raw_to_der_sig(raw96: const u8[:], out: u8[>..]&) -> bool = "lw_p384_raw_to_der_sig";
extern fn p384_self_signed_cert_der(priv48: const u8[:], pub96: const u8[:], out: u8[>..]&) -> bool = "lw_p384_self_signed_cert_der";
