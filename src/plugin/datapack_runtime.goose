// Milestone 4 Java Data Pack runtime: bounded .mcfunction execution queue,
// #minecraft:load / #minecraft:tick tag scheduler, recipe & loot-table index,
// and deterministic execution statistics.
//
// Public invariants:
// - Hard DAG rule: leaf `plugin` package only (`std`, `plugin.types`, `plugin.datapack_loader`);
//   zero cross-layer `src/` imports.
// - Zero heap allocation: all queues, stacks, tag lists, and lookup tables use fixed capacity.
// - Execution depth is strictly bounded at `DP_MAX_CALL_DEPTH` (16) using an iterative call stack.
// - Per-tick command scheduling is strictly bounded at `DP_MAX_CMDS_PER_TICK` (256).
namespace plugin;

import std;
import os;
import plugin.types;
import plugin.datapack_loader;

const DP_MAX_CALL_DEPTH:    i32 = 16;
const DP_MAX_CMDS_PER_TICK: i32 = 256;
const DP_MAX_FUNCTIONS:     i64 = 32;
const DP_MAX_TAG_ENTRIES:   i64 = 32;
const DP_MAX_EXEC_QUEUE:    i64 = 256;
const DP_MAX_RECIPES:       i64 = 64;
const DP_MAX_LOOT_TABLES:   i64 = 64;
const DP_MAX_ID_LEN:        i64 = 64;

const DP_TAG_LOAD: u8 = 0;
const DP_TAG_TICK: u8 = 1;

struct DatapackExecStats {
    ticks_run:             u64 = 0,
    loads_run:             u64 = 0,
    functions_invoked:     u64 = 0,
    commands_queued:       u64 = 0,
    commands_executed:     u64 = 0,
    depth_limit_hits:      u32 = 0,
    tick_budget_hits:      u32 = 0,
    missing_function_hits: u32 = 0,
    last_tick_commands:    u16 = 0,
}

struct DatapackFunctionEntry {
    id:     u8[..64]         = "",
    script: McFunctionScript = McFunctionScript {},
}

struct DatapackExecItem {
    command:         u8[..128] = "",
    depth:           u8        = 0,
    source_func_idx: i16       = -1,
}

struct DatapackExecFrame {
    func_idx:  i16 = -1,
    next_line: i16 = 0,
    depth:     u8  = 0,
}

struct DatapackRecipeEntry {
    id:           u8[..64] = "",
    recipe_type:  u8[..48] = "",
    result_item:  u8[..64] = "",
    result_count: u16      = 1,
    pack_id:      u8[..64] = "",
}

struct DatapackLootEntry {
    id:         u8[..64] = "",
    loot_type:  u8[..48] = "",
    pool_count: u16      = 0,
    pack_id:    u8[..64] = "",
}

struct DatapackRuntime {
    functions:   DatapackFunctionEntry[..32] = [],
    load_tag:    u8[..64][..32]              = [],
    tick_tag:    u8[..64][..32]              = [],
    exec_queue:  DatapackExecItem[..256]     = [],
    exec_head:   i64                         = 0,
    recipes:     DatapackRecipeEntry[..64]   = [],
    loot_tables: DatapackLootEntry[..64]     = [],
    stats:       DatapackExecStats           = DatapackExecStats {},
}

// ==================== Internal Helpers ====================

fn dpr_eq(a: const u8[:], b: const u8[:]) -> bool {
    if a.len != b.len { return false; }
    for i in a.len {
        if a[i] != b[i] { return false; }
    }
    return true;
}

fn dpr_copy_48(dst: u8[..48]&, src: const u8[:]) {
    dst.clear();
    let n = if src.len < 48 { src.len } else { 48 };
    for i in n { dst.push(src[i]); }
}

fn dpr_extract_subfunction(cmd: const u8[:], out_id: u8[..64]&) -> bool {
    out_id.clear();
    var pos: i64 = 0;
    while pos < cmd.len && (cmd[pos] == 32 || cmd[pos] == 9) { pos++; }
    if pos < cmd.len && cmd[pos] == 47 { pos++; }
    let prefix = "function ";
    if cmd.len - pos < prefix.len { return false; }
    for i in prefix.len {
        if cmd[pos + i] != prefix[i] { return false; }
    }
    pos += prefix.len;
    while pos < cmd.len && (cmd[pos] == 32 || cmd[pos] == 9) { pos++; }
    if pos >= cmd.len { return false; }
    while pos < cmd.len {
        let ch = cmd[pos];
        if ch == 32 || ch == 9 || ch == 10 || ch == 13 { break; }
        if out_id.len >= DP_MAX_ID_LEN {
            out_id.clear();
            return false;
        }
        out_id.push(ch);
        pos++;
    }
    return out_id.len > 0;
}

// ==================== Function & Tag Registration ====================

fn datapack_runtime_reset(rt: DatapackRuntime&) {
    rt = DatapackRuntime {};
}

fn datapack_find_function(rt: DatapackRuntime&, func_id: const u8[:]) -> i64 {
    for i in rt.functions.len {
        if dpr_eq(rt.functions[i].id, func_id) { return i; }
    }
    return -1;
}

fn datapack_register_function(rt: DatapackRuntime&, func_id: const u8[:], script: McFunctionScript&) -> bool {
    if func_id.len == 0 || func_id.len > DP_MAX_ID_LEN { return false; }
    let existing = datapack_find_function(rt, func_id);
    if existing >= 0 {
        rt.functions[existing].script = script;
        return true;
    }
    if rt.functions.len >= DP_MAX_FUNCTIONS { return false; }
    var entry = DatapackFunctionEntry {};
    copy_ext_64(entry.id, func_id);
    entry.script = script;
    rt.functions.push(entry);
    return true;
}

fn datapack_add_tag_entry(rt: DatapackRuntime&, tag_kind: u8, func_id: const u8[:]) -> bool {
    if func_id.len == 0 || func_id.len > DP_MAX_ID_LEN { return false; }
    var id_buf: u8[..64] = "";
    copy_ext_64(id_buf, func_id);
    if tag_kind == DP_TAG_LOAD {
        for i in rt.load_tag.len {
            if dpr_eq(rt.load_tag[i], id_buf) { return true; }
        }
        if rt.load_tag.len >= DP_MAX_TAG_ENTRIES { return false; }
        rt.load_tag.push(id_buf);
        return true;
    }
    if tag_kind == DP_TAG_TICK {
        for i in rt.tick_tag.len {
            if dpr_eq(rt.tick_tag[i], id_buf) { return true; }
        }
        if rt.tick_tag.len >= DP_MAX_TAG_ENTRIES { return false; }
        rt.tick_tag.push(id_buf);
        return true;
    }
    return false;
}

// ==================== Bounded .mcfunction Execution Queue ====================

fn dpr_compact_exec_queue(rt: DatapackRuntime&) {
    if rt.exec_head <= 0 { return; }
    if rt.exec_head >= rt.exec_queue.len {
        rt.exec_queue.clear();
        rt.exec_head = 0;
        return;
    }
    let rem = rt.exec_queue.len - rt.exec_head;
    for i in rem {
        rt.exec_queue[i] = rt.exec_queue[rt.exec_head + i];
    }
    while rt.exec_queue.len > rem {
        rt.exec_queue.pop();
    }
    rt.exec_head = 0;
}

fn datapack_queue_function(rt: DatapackRuntime&, func_id: const u8[:], budget_used: i32&) -> i32 {
    if budget_used < 0 { budget_used = 0; }
    if budget_used >= DP_MAX_CMDS_PER_TICK {
        rt.stats.tick_budget_hits += 1;
        return 0;
    }
    let root_idx = datapack_find_function(rt, func_id);
    if root_idx < 0 {
        rt.stats.missing_function_hits += 1;
        return 0;
    }
    var stack: DatapackExecFrame[..16] = [];
    stack.push(DatapackExecFrame {
        func_idx:  root_idx as i16,
        next_line: 0,
        depth:     0,
    });
    rt.stats.functions_invoked += 1;

    var queued_now: i32      = 0;
    var sub_id:     u8[..64] = "";
    while stack.len > 0 {
        let top = stack.len - 1;
        let f_idx:    i64 = stack[top].func_idx;
        let line_idx: i64 = stack[top].next_line;
        let cur_depth = stack[top].depth;

        if f_idx < 0 || f_idx >= rt.functions.len || line_idx < 0 || line_idx >= rt.functions[f_idx].script.lines.len {
            stack.pop();
            continue;
        }
        stack[top].next_line = (line_idx + 1) as i16;

        let line_text = rt.functions[f_idx].script.lines[line_idx].text;
        if line_text.len == 0 { continue; }

        if dpr_extract_subfunction(line_text, sub_id) {
            if budget_used >= DP_MAX_CMDS_PER_TICK {
                rt.stats.tick_budget_hits += 1;
                break;
            }
            budget_used += 1;
            let cur_depth_i32: i32 = cur_depth;
            if cur_depth_i32 + 1 >= DP_MAX_CALL_DEPTH {
                rt.stats.depth_limit_hits += 1;
                continue;
            }
            let target_idx = datapack_find_function(rt, sub_id);
            if target_idx < 0 {
                rt.stats.missing_function_hits += 1;
                continue;
            }
            if stack.len < DP_MAX_CALL_DEPTH {
                stack.push(DatapackExecFrame {
                    func_idx:  target_idx as i16,
                    next_line: 0,
                    depth:     cur_depth + 1,
                });
                rt.stats.functions_invoked += 1;
            } else {
                rt.stats.depth_limit_hits += 1;
            }
            continue;
        }

        if rt.exec_head > 0 {
            dpr_compact_exec_queue(rt);
        }
        if budget_used >= DP_MAX_CMDS_PER_TICK || rt.exec_queue.len >= DP_MAX_EXEC_QUEUE {
            rt.stats.tick_budget_hits += 1;
            break;
        }
        var item = DatapackExecItem {};
        copy_ext_128(item.command, line_text);
        item.depth = cur_depth;
        item.source_func_idx = f_idx as i16;
        rt.exec_queue.push(item);
        rt.stats.commands_queued += 1;
        budget_used += 1;
        queued_now += 1;
    }
    return queued_now;
}

fn datapack_run_load_tag(rt: DatapackRuntime&) -> i32 {
    rt.stats.loads_run += 1;
    var budget_used: i32 = 0;
    var total:       i32 = 0;
    for i in rt.load_tag.len {
        if budget_used >= DP_MAX_CMDS_PER_TICK {
            rt.stats.tick_budget_hits += 1;
            break;
        }
        total += datapack_queue_function(rt, rt.load_tag[i], budget_used);
    }
    return total;
}

fn datapack_run_tick_tag(rt: DatapackRuntime&) -> i32 {
    rt.stats.ticks_run += 1;
    var budget_used: i32 = 0;
    var total:       i32 = 0;
    for i in rt.tick_tag.len {
        if budget_used >= DP_MAX_CMDS_PER_TICK {
            rt.stats.tick_budget_hits += 1;
            break;
        }
        total += datapack_queue_function(rt, rt.tick_tag[i], budget_used);
    }
    rt.stats.last_tick_commands = total as u16;
    return total;
}

fn datapack_pending_commands(rt: DatapackRuntime&) -> i64 {
    if rt.exec_head < 0 { return rt.exec_queue.len; }
    if rt.exec_head >= rt.exec_queue.len { return 0; }
    return rt.exec_queue.len - rt.exec_head;
}

fn datapack_pop_exec_command(rt: DatapackRuntime&, out_cmd: DatapackExecItem&) -> bool {
    if rt.exec_head < 0 { rt.exec_head = 0; }
    if rt.exec_head >= rt.exec_queue.len {
        rt.exec_queue.clear();
        rt.exec_head = 0;
        return false;
    }
    out_cmd = rt.exec_queue[rt.exec_head];
    rt.exec_head += 1;
    rt.stats.commands_executed += 1;
    if rt.exec_head >= rt.exec_queue.len {
        rt.exec_queue.clear();
        rt.exec_head = 0;
    } else if rt.exec_head >= DP_MAX_EXEC_QUEUE / 2 {
        dpr_compact_exec_queue(rt);
    }
    return true;
}

// ==================== Recipe & Loot-Table Lookup Index ====================

fn datapack_find_recipe(rt: DatapackRuntime&, recipe_id: const u8[:]) -> i64 {
    for i in rt.recipes.len {
        if dpr_eq(rt.recipes[i].id, recipe_id) { return i; }
    }
    return -1;
}

fn datapack_register_recipe(
    rt:           DatapackRuntime&,
    recipe_id:    const u8[:],
    recipe_type:  const u8[:],
    result_item:  const u8[:],
    result_count: u16,
    pack_id:      const u8[:],
) -> bool {
    if recipe_id.len == 0 || recipe_id.len > DP_MAX_ID_LEN || result_item.len == 0 { return false; }
    var entry = DatapackRecipeEntry {};
    copy_ext_64(entry.id, recipe_id);
    dpr_copy_48(entry.recipe_type, recipe_type);
    copy_ext_64(entry.result_item, result_item);
    entry.result_count = if result_count == 0 { 1 } else { result_count };
    copy_ext_64(entry.pack_id, pack_id);

    let existing = datapack_find_recipe(rt, recipe_id);
    if existing >= 0 {
        rt.recipes[existing] = entry;
        return true;
    }
    if rt.recipes.len >= DP_MAX_RECIPES { return false; }
    rt.recipes.push(entry);
    return true;
}

fn datapack_find_loot_table(rt: DatapackRuntime&, loot_id: const u8[:]) -> i64 {
    for i in rt.loot_tables.len {
        if dpr_eq(rt.loot_tables[i].id, loot_id) { return i; }
    }
    return -1;
}

fn datapack_register_loot_table(
    rt:         DatapackRuntime&,
    loot_id:    const u8[:],
    loot_type:  const u8[:],
    pool_count: u16,
    pack_id:    const u8[:],
) -> bool {
    if loot_id.len == 0 || loot_id.len > DP_MAX_ID_LEN { return false; }
    var entry = DatapackLootEntry {};
    copy_ext_64(entry.id, loot_id);
    dpr_copy_48(entry.loot_type, loot_type);
    entry.pool_count = pool_count;
    copy_ext_64(entry.pack_id, pack_id);

    let existing = datapack_find_loot_table(rt, loot_id);
    if existing >= 0 {
        rt.loot_tables[existing] = entry;
        return true;
    }
    if rt.loot_tables.len >= DP_MAX_LOOT_TABLES { return false; }
    rt.loot_tables.push(entry);
    return true;
}

// ==================== Disk .mcfunction & Function-Tag Loader (EXT-03) ====================

const DP_MAX_MCFUNC_FILE_BYTES: i64 = 65536;
const DP_MAX_SCAN_DEPTH:        i32 = 4;

struct DpWalkFrame {
    dir:    u8[..192] = "",
    prefix: u8[..64]  = "",
    depth:  i32       = 0,
}

fn dpr_copy_64(dst: u8[..64]&, src: const u8[:]) {
    dst.clear();
    let n = if src.len < 64 { src.len } else { 64 };
    for i in n { dst.push(src[i]); }
}

fn dpr_copy_192(dst: u8[..192]&, src: const u8[:]) {
    dst.clear();
    let n = if src.len < 192 { src.len } else { 192 };
    for i in n { dst.push(src[i]); }
}

// Parses a Vanilla function tag JSON (`{"values": ["ns:fn", ...]}`) into `rt.load_tag` or `rt.tick_tag`.
fn parse_function_tag_json(json_text: const u8[:], tag_kind: u8, rt: DatapackRuntime&) -> i32 {
    var added: i32 = 0;
    var i:     i64 = dp_skip_ws(json_text, 0);
    if i >= json_text.len || json_text[i] != 123 { return 0; }
    i += 1;
    var key: u8[..128] = "";
    var val: u8[..128] = "";
    while i < json_text.len {
        i = dp_skip_ws(json_text, i);
        if i >= json_text.len || json_text[i] == 125 { break; }
        var next_i: i64 = i;
        if !dp_parse_json_str(json_text, i, key, next_i) { break; }
        i = dp_skip_ws(json_text, next_i);
        if i >= json_text.len || json_text[i] != 58 { break; }
        i = dp_skip_ws(json_text, i + 1);
        if dpr_eq(key, "values") && i < json_text.len && json_text[i] == 91 {
            i += 1;
            while i < json_text.len {
                i = dp_skip_ws(json_text, i);
                if i >= json_text.len || json_text[i] == 93 {
                    if i < json_text.len { i += 1; }
                    break;
                }
                if json_text[i] == 34 {
                    var vn: i64 = i;
                    if !dp_parse_json_str(json_text, i, val, vn) { break; }
                    i = vn;
                    if val.len > 0 && val.len <= DP_MAX_ID_LEN && !dp_has_traversal(val) {
                        var fid: u8[..64] = "";
                        // '#' prefix marks a vanilla TagEntry tag reference, not a
                        // function id; stripping it would run an unrelated function.
                        if val[0] != 35 {
                            dpr_copy_64(fid, val);
                        }
                        if fid.len > 0 && datapack_add_tag_entry(rt, tag_kind, fid) {
                            added += 1;
                        }
                    }
                } else if json_text[i] == 123 {
                    // Vanilla TagEntry object form: {"id": "ns:fn", "required": false}
                    var oj:      i64       = i + 1;
                    var oid:     u8[..128] = "";
                    var have_id: bool      = false;
                    var obj_bad: bool      = false;
                    while oj < json_text.len {
                        oj = dp_skip_ws(json_text, oj);
                        if oj >= json_text.len || json_text[oj] == 125 { break; }
                        var on2: i64 = oj;
                        if !dp_parse_json_str(json_text, oj, key, on2) { obj_bad = true; break; }
                        oj = dp_skip_ws(json_text, on2);
                        if oj >= json_text.len || json_text[oj] != 58 { obj_bad = true; break; }
                        oj = dp_skip_ws(json_text, oj + 1);
                        if dpr_eq(key, "id") && oj < json_text.len && json_text[oj] == 34 {
                            var on3: i64 = oj;
                            if !dp_parse_json_str(json_text, oj, oid, on3) { obj_bad = true; break; }
                            have_id = true;
                            oj = on3;
                        } else {
                            var osn: i64 = oj;
                            if !dp_skip_json_val_checked(json_text, oj, osn) { obj_bad = true; break; }
                            oj = osn;
                        }
                        oj = dp_skip_ws(json_text, oj);
                        if oj < json_text.len && json_text[oj] == 44 { oj += 1; }
                    }
                    if obj_bad || oj >= json_text.len || json_text[oj] != 125 { break; }
                    i = oj + 1;
                    if have_id && oid.len > 0 && oid.len <= DP_MAX_ID_LEN && !dp_has_traversal(oid) && oid[0] != 35 {
                        var fid: u8[..64] = "";
                        dpr_copy_64(fid, oid);
                        if fid.len > 0 && datapack_add_tag_entry(rt, tag_kind, fid) {
                            added += 1;
                        }
                    }
                } else {
                    var sn: i64 = i;
                    if !dp_skip_json_val_checked(json_text, i, sn) { break; }
                    i = sn;
                }
                i = dp_skip_ws(json_text, i);
                if i < json_text.len && json_text[i] == 44 { i += 1; }
            }
        } else {
            var sn: i64 = i;
            if !dp_skip_json_val_checked(json_text, i, sn) { break; }
            i = sn;
        }
        i = dp_skip_ws(json_text, i);
        if i < json_text.len && json_text[i] == 44 { i += 1; }
    }
    return added;
}

fn dpr_load_mcfunction_tree(
    base_dir: const u8[:],
    ns:       const u8[:],
    rt:       DatapackRuntime&,
) -> i32 {
    if !is_dir(base_dir) { return 0; }
    var loaded: i32               = 0;
    var stack:  DpWalkFrame[..32] = [];
    var root_fr = DpWalkFrame { depth: 0 };
    dpr_copy_192(root_fr.dir, base_dir);
    stack.push(root_fr);

    var listing:  u8[>..]          = [];
    var full_buf: u8[>..]          = [];
    var file_buf: u8[>..]          = [];
    var id_buf:   u8[>..]          = [];
    var sub_buf:  u8[>..]          = [];
    var names:    DpScanName[..64] = [];

    while stack.len > 0 {
        let cur = stack[stack.len - 1];
        let _ = stack.pop();

        // 1. Load *.mcfunction files in `cur.dir`.
        dp_collect_dir_names(cur.dir, false, ".mcfunction", false, listing, full_buf, names);
        for fi in names.len {
            let fname = names[fi].text;
            if fname.len <= 11 { continue; }
            let stem = fname[..fname.len - 11];
            full_buf.clear();
            format(full_buf, cur.dir, "/", fname);
            file_buf.clear();
            let nread = read_file(full_buf, 0, DP_MAX_MCFUNC_FILE_BYTES, file_buf);
            if nread < 0 { continue; }
            var script = McFunctionScript {};
            let _ = parse_mcfunction(file_buf, script);
            id_buf.clear();
            if cur.prefix.len > 0 {
                format(id_buf, ns, ":", cur.prefix, "/", stem);
            } else {
                format(id_buf, ns, ":", stem);
            }
            if id_buf.len > 0 && id_buf.len <= DP_MAX_ID_LEN && !dp_has_traversal(id_buf) {
                if datapack_register_function(rt, id_buf, script) {
                    loaded += 1;
                }
            }
        }

        // 2. Recurse into subdirectories up to DP_MAX_SCAN_DEPTH.
        if cur.depth < DP_MAX_SCAN_DEPTH {
            dp_collect_dir_names(cur.dir, true, "", false, listing, full_buf, names);
            for di in names.len {
                if stack.len >= 32 { break; }
                let dname = names[di].text;
                full_buf.clear();
                format(full_buf, cur.dir, "/", dname);
                sub_buf.clear();
                if cur.prefix.len > 0 {
                    format(sub_buf, cur.prefix, "/", dname);
                } else {
                    sub_buf.append(dname);
                }
                if full_buf.len <= 192 && sub_buf.len <= 64 {
                    var nf = DpWalkFrame { depth: cur.depth + 1 };
                    dpr_copy_192(nf.dir, full_buf);
                    dpr_copy_64(nf.prefix, sub_buf);
                    stack.push(nf);
                }
            }
        }
    }
    return loaded;
}

// Loads `data/<ns>/function(s)/**/*.mcfunction` and `#minecraft:load` / `#minecraft:tick`
// function tags from an unpacked Java datapack directory into `rt`.
fn load_datapack_functions_dir(pack_root: const u8[:], rt: DatapackRuntime&) -> i32 {
    if pack_root.len == 0 || dp_has_traversal(pack_root) { return 0; }
    var data_dir: u8[>..] = [];
    format(data_dir, pack_root, "/data");
    if !is_dir(data_dir) { return 0; }

    var listing:  u8[>..]          = [];
    var full_buf: u8[>..]          = [];
    var ns_names: DpScanName[..64] = [];
    dp_collect_dir_names(data_dir, true, "", true, listing, full_buf, ns_names);

    var loaded: i32     = 0;
    var fn_dir: u8[>..] = [];
    for i in ns_names.len {
        let ns = ns_names[i].text;
        fn_dir.clear();
        format(fn_dir, data_dir, "/", ns, "/function");
        loaded += dpr_load_mcfunction_tree(fn_dir, ns, rt);
        fn_dir.clear();
        format(fn_dir, data_dir, "/", ns, "/functions");
        loaded += dpr_load_mcfunction_tree(fn_dir, ns, rt);
    }

    // Load #minecraft:load and #minecraft:tick function tags (1.21+ `function/` and legacy `functions/`).
    var tag_path: u8[>..] = [];
    var tag_buf:  u8[>..] = [];
    let tag_paths: const u8[:][4] = [
        "/minecraft/tags/function/load.json",
        "/minecraft/tags/functions/load.json",
        "/minecraft/tags/function/tick.json",
        "/minecraft/tags/functions/tick.json",
    ];
    for ti in 4 {
        tag_path.clear();
        format(tag_path, data_dir, tag_paths[ti]);
        if !file_exists(tag_path) { continue; }
        tag_buf.clear();
        let nread = read_file(tag_path, 0, DP_MAX_MCFUNC_FILE_BYTES, tag_buf);
        if nread <= 0 { continue; }
        let kind: u8 = if ti < 2 { DP_TAG_LOAD } else { DP_TAG_TICK };
        let _ = parse_function_tag_json(tag_buf, kind, rt);
    }
    return loaded;
}
