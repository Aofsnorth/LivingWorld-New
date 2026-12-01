# S8-1: ICR-NET-01 Wire Codec Optimization (`src/protocol/codec.goose`)

- **Subagent**: S8-1 (`S8-1 Codec Optimizer`), Squad 8 (Java/Bedrock Wire & Crossplay)
- **Branch / Worktree**: `wp/s8-1-codec` at `.cache/worktrees/s8_1_codec` (from `main` @ `ae2416e`)
- **Scratch / `GOOSE_HOME`**: `D:\LivingWorld-New\.cache\tmp\S8_1\goose_home`
- **Owned Paths**: `src/protocol/codec.goose`, `docs/work/S8_ICR_NET_01.md`
- **Reference**: `docs/work/PERF-NET.md` (ICR-NET-01 & ICR-NET-02)

---

## 1. Changes Applied (`src/protocol/codec.goose`)

1. **Pure VarInt length helper (`varint_len_u32`)**:
   - Added `fn varint_len_u32(v: u32) -> i64` returning `1..5` without touching any buffer or data stack.
2. **Fast-path VarInt writer (`write_u32`)**:
   - Single `out.push(value as u8)` fast path for `value < 128`.
   - Stack-allocated `var tmp: u8[5] = [0; 5]` with a single `out.append(tmp[..n])` for multi-byte values.
   - Structured the loop as `while n < 5` with an explicit `if n >= 0 && n <= 5` slice guard so Goose's BCE pass elides all 6 index/slice checks in `write_u32` (0 kept).
3. **Zero-kept-BCE VarInt & String readers (`read_i32`, `read_i64`, `read_string`)**:
   - Added explicit `if at < 0 || at >= data.len { return 0, 0, false; }` guards and a single induction variable `idx` in `read_i32` and `read_i64`.
   - Added explicit `start < 0 || end < start || end > data.len` guard in `read_string`.
4. **Zero-data-stack Java packet framing (`frame_java_packet`)**:
   - Replaced the per-call local `var id_buf: u8[>..] = []` data stack with `varint_len_u32(packet_id as! u32)`, writing `[VarInt(id_len + body.len)][VarInt(packet_id)][body]` directly into `out`.
5. **Additive in-place small-packet framing (`begin_java_packet_small`, `end_java_packet_small`)**:
   - Added `begin_java_packet_small(out: u8[>..]&, packet_id: i32) -> i64` and `end_java_packet_small(out: u8[>..]&, mark: i64)` for O(1) zero-copy framing of `< 128 B` packets, with canonical VarInt right-shift fallback for larger payloads. Verified clean and warning-free under `goose check`.

---

## 2. Empirical `--bce-lines` Verification

Command:
```cmd
set "GOOSE_HOME=D:\LivingWorld-New\.cache\tmp\S8_1\goose_home"
goose --bce-lines -o D:\LivingWorld-New\.cache\tmp\S8_1\lw_bce.c livingworld.goose
```

| File | Before (`main` @ `ae2416e`) | After (`wp/s8-1-codec`) | Delta |
| --- | ---: | ---: | --- |
| `src/protocol/codec.goose` | **4 elided, 5 kept** | **15 elided, 0 kept** | **-5 kept (100% BCE elimination)** |
| `src/protocol/nbt.goose` | 0 elided, 0 kept | 0 elided, 0 kept | Unchanged (not owned by S8-1) |

Line-by-line `--bce-lines` output for `src/protocol/codec.goose` after ICR-NET-01:
- `L27` (`write_u32` final byte): `2 elided, 0 kept`
- `L31` (`write_u32` continuation byte): `2 elided, 0 kept`
- `L36` (`write_u32` slice `tmp[..n]`): `2 elided, 0 kept`
- `L51` (`read_i32` `data[idx]`): `2 elided, 0 kept`
- `L109` (`read_i64` `data[idx]`): `1 elided, 0 kept`
- `L127` (`read_string` `data[..0]`): `2 elided, 0 kept`
- `L130` (`read_string` `data[..0]`): `2 elided, 0 kept`
- `L131` (`read_string` `data[start..end]`): `2 elided, 0 kept`

---

## 3. Status of `src/protocol/nbt.goose` (ICR-NET-02)

`src/protocol/nbt.goose` was **not edited** because it is outside S8-1's explicit owned path list.
- Empirical `--bce-lines` confirms `src/protocol/nbt.goose` has **0 elided, 0 kept** in `livingworld.goose` (`read_string_payload` is DCE'd in the server binary).
- ICR-NET-02 optimizations (`write_tag_header` 3-byte header coalescing, `write_translate_component` static prefix tables `NBT_TRANSLATE_PREFIX` / `NBT_WITH_TEXT_PREFIX`, and `at < 0` guard in `read_string_payload`) remain ready for a dedicated NBT WP when `src/protocol/nbt.goose` is assigned.

---

## 4. Mandatory 5-Command Gate Results

- `goose format --check src tests tools livingworld.goose`: **PASS** (0 errors, 0 warnings)
- `goose check livingworld.goose`: **PASS** (0 errors, 0 warnings)
- `goose check tests/run_tests.goose`: **PASS** (0 errors, 0 warnings)
- `goose run tests/run_tests.goose`: **PASS** (all suites green)
- `goose build -o livingworld.exe livingworld.goose`: **PASS** (binary built cleanly and removed before commit)
