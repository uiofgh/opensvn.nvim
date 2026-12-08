# opensvn: changes inside nested working copies (merged and committable)

Date: 2026-12-08
Status: approved
Project: /Users/cuijieming/work/opensvn.nvim

## Problem

The workbench lists status for the primary working copy. `svn status` recurses
into `svn:externals`, so external changes appear, but it never enters ignored,
unversioned or symlinked nested working copies. Their changes are invisible
(e.g. `~/work/dh3/ai_tools`, reached through `script/docs/superpowers`, has
modified files the workbench never shows). `svn.nested` only lists the nested
roots; it never reads their status.

Verified constraints:

- One `svn commit` cannot span working copies, even in the same repository
  (`E200007`); commits must be grouped per owning working copy.
- Path-based `svn diff/add/revert` from the primary root do resolve into
  nested working copies, but opensvn will route through the owning session to
  stay deterministic.

## Design

### Aggregate entries

- `workbench.refresh` refreshes the primary session, renders, then runs
  `world.collect`: `svn.nested.collect` discovery followed by a refresh of
  every unique nested working copy of kind `ignored`, `unversioned` or `link`
  (externals are skipped — the primary status already covers them; duplicate
  symlink mounts are deduplicated by realpath'd WC root).
- New `lua/svn/world.lua`:
  - `M.map_entries(session, primary_root)` copies a session's status entries
    and adds `owner` (the Session), `local_path` (owner-relative),
    `abs_path`, and `path` (display path):
    - primary entries keep their relative path;
    - in-tree nested WCs display mount-relative (`script/openspec/...`);
    - out-of-tree WCs display `~`-abbreviated absolute paths
      (`~/work/dh3/ai_tools/...`).
  - `M.rebuild(ctx)` merges primary + `ctx.extra_sessions` entries, sorted by
    display path, into `ctx.entries`.
  - `M.collect(session, cb)` returns `(nested_list, sessions)`.
- The workbench renders `ctx.entries` instead of `session.entries`; selection
  keys and `entry_by_path` use the display path. A generation counter
  (`ctx.world_gen`) discards stale scans.

### Routing

- Preview/diff, missing-file BASE, unversioned file reads, `<CR>`, conflict
  merge and `s` resolve use `entry.owner` + `entry.local_path` (opening files
  uses `entry.abs_path`).
- `a` add, `x` remove and `R` revert group selected entries by owner and run
  one `actions.*` call per owner, sequentially, aggregating counts.
- `u` update, `U` check remote and `L` log stay primary-only. Nested WCs
  deeper than one level inside an extra WC are not scanned.

### Commit

- `svn.ui.commit` gains `M.open_groups(groups, on_done)` where each group is
  `{ session, paths (owner-relative), entries (display metadata) }`.
  - One commit tab, one message, manifest grouped by `~` working-copy root.
  - Submit commits groups sequentially, each `svn commit` against its own WC;
    revisions are collected and reported.
  - On failure the tab stays open and retry resumes at the first uncommitted
    group; already-committed WCs are never re-committed.
  - `gh` history uses the first (primary) group's session.
  - `M.open(session, paths, entries, on_done)` is kept as a single-group
    wrapper (existing tests and callers unchanged).
- Workbench `c` with unversioned files adds them per owner group first, then
  opens the grouped commit.

## Testing

- `tests/world_spec.lua`: display-path mapping for primary, in-tree and
  out-of-tree nested sessions, owner metadata.
- `tests/workbench_spec.lua`: merge test with a modified primary file, a
  modified ignored checkout, and a modified symlinked WC plus a duplicate
  symlink (one entry, correct owner); preview-routing unit test.
- `tests/commit_spec.lua`: `group_manifest_lines` grouping.
- `tests/nested_commit_spec.lua`: select all in a workbench spanning the
  primary WC and an ignored nested checkout, commit once, verify both
  repositories received the commit and both WCs are clean.
- Update `help.lua`, `README.md`, `doc/opensvn.nvim.txt`.
