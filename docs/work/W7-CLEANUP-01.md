# W7-CLEANUP-01 — Worktree Inventory, Safe-to-Prune Plan & Repository Hygiene Audit

- **Work Package**: `W7-CLEANUP-01` (slot 79, ports `27900-27999`)
- **Branch**: `wp/w7-cleanup-01` (from `main @ da7fa18`)
- **Mode**: **READ-ONLY AUDIT** — zero files, worktrees, or branches deleted by this WP.

---

## 1. Stale Worktree Inventory (`.cache/worktrees/`, `.cache/wt_active/`, `.cache/wt_w7/`)

| Directory | Entries Found | Status |
| :--- | :---: | :--- |
| `D:\LivingWorld-New\.cache\worktrees\` | `0` | Already empty / removed |
| `D:\LivingWorld-New\.cache\wt_active\` | `0` | Already empty / removed |
| `D:\LivingWorld-New\.cache\wt_w7\` | `32` | Active Wave 7 worktrees (10 Tab 2 + 22 other Wave 7 WPs) |

### Local Branch Inventory (`main @ da7fa18`)
- **Merged into `main` (excluding `main` itself)**: **256** branches:
  - **196** pre-Wave-7 `wp/*` branches (e.g., `wp/W5-*`, `wp/w6-*`, `wp/ws*`) — **SAFE TO PRUNE NOW**.
  - **37** legacy `area/*`, `squad1/*`, `squad4/*`, `wg/*` branches — **SAFE TO PRUNE NOW**.
  - **23** Wave 7 `wp/w7-*` branches currently attached to active `.cache/wt_w7/*` worktrees (still at `da7fa18` prior to commits) — **DO NOT PRUNE** until Wave 7 merges complete.
- **Unmerged branches**: **10** (active Wave 7 branches with new commits awaiting merge queue).

---

## 2. Exact Safe-to-Prune Command List (For Orchestrator Post-Wave-7)

### A. Safe to Execute Immediately (Pre-Wave-7 Merged Branches Only; 233 branches)
```powershell
# Remove merged pre-Wave-7 wp/* branches (excludes wp/w7-*) and legacy area/squad/wg branches
git branch --merged main | ForEach-Object { $_.Trim() } | Where-Object {
    $_ -and $_ -ne "main" -and $_ -notlike "* *" -and $_ -notlike "wp/w7-*"
} | ForEach-Object { git branch -d $_ }
```

### B. Safe to Execute ONLY AFTER All Wave 7 Merges Complete
```powershell
# 1. Remove all Wave 7 worktrees under .cache/wt_w7/
Get-ChildItem -Directory .cache\wt_w7 | ForEach-Object {
    git worktree remove --force $_.FullName
}
git worktree prune

# 2. Delete all merged wp/w7-* branches
git branch --merged main | ForEach-Object { $_.Trim() } | Where-Object {
    $_ -like "wp/w7-*"
} | ForEach-Object { git branch -d $_ }
```

*(Note: `.cache/worktrees/` and `.cache/wt_active/` already contain `0` entries; no removal commands are needed for those paths.)*

---

## 3. `docs/OWNERSHIP.md` & `git ls-files` Hygiene Audit

| Check | Result | Details |
| :--- | :---: | :--- |
| Total tracked files (`git ls-files`) | **830** | Clean |
| Forbidden tracked binaries/assets (`.exe`, `.o`, `.obj`, `.dll`, `.bin`, `.pem`, `.key`, `.jar`, `.zip`, `.mcpack`, `.cache/`, `worlds/`) | **0** | **PASS** — zero forbidden artifacts tracked |
| Loose `.py`/`.goose` files at `tools/` root | **0** | **PASS** — all scripts cleanly under `tools/{cli,codegen,bench,oracle,difftest}/` |
| `docs/OWNERSHIP.md` existence | **ABSENT** | `docs/OWNERSHIP.md` does not exist in `main @ da7fa18`; squad/WP ownership is currently tracked in `docs/ORCHESTRATOR_SQUADS.md` and `docs/SUBAGENT_RULES.md`. |

### Recommendation
- If CI or Orchestrator expects `docs/OWNERSHIP.md`, create a pointer or canonical ownership table in a post-Wave-7 docs commit (or update references to point to `docs/ORCHESTRATOR_SQUADS.md`).
