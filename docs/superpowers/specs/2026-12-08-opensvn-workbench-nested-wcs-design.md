# opensvn workbench: nested working copies

Date: 2026-12-08
Status: approved
Project: /Users/cuijieming/work/opensvn.nvim

## Goal

The workbench only shows the status of a single working copy. Big real-world
checkouts contain nested independent SVN paths: `svn:externals` checkouts,
ignored directories that are their own working copies, unversioned checkouts,
and symlinks into foreign working copies (for example
`script/docs/superpowers -> ~/work/dh3/ai_tools/client/superpowers`, where the
real WC root is `~/work/dh3/ai_tools`). The workbench should list these
recursively under the current working-copy root, refresh with the normal
status refresh, and let `<CR>` switch to one.

## Detection

- `Session:refresh` runs `svn status --xml --no-ignore` (was `--xml`). Measured
  on a 37 GB / 33k-directory game checkout: 3.2s vs 2.8s, and the existing
  refresh already pays a status run. One recursive status call yields every
  external checkout (`item="external"`), ignored entry (`item="ignored"`) and
  unversioned entry (`item="unversioned"`) in the tree; status already
  recurses into externals.
- New module `lua/svn/nested.lua` exposes `M.collect(session, cb)`. It builds
  candidates from `session.entries` and verifies them:
  - `external` whose directory contains `.svn` → include, kind `external`.
  - `ignored` / `unversioned` directory candidates (checked through
    `vim.uv.fs_stat`, which follows symlinks):
    - directory itself contains `.svn` → include, kind keeps the status item
      (`ignored` or `unversioned`);
    - candidate is a symlink → resolve with `svn info --xml`; include with
      kind `link` when the reported WC root differs from the current root;
    - otherwise scan the directory's direct children once:
      - child symlink → resolve with `svn info --xml`, include with kind
        `link` when its WC root differs (covers `docs/superpowers`);
      - child directory containing `.svn` → include the child with the
        parent's kind (one-level nested checkout).
  - No full filesystem walk. `svn info` is only run for symlink candidates
    (about five in the reference checkout).
  - Results are deduplicated by path, sorted, and returned as
    `{ path = <relative>, kind = "external"|"ignored"|"unversioned"|"link",
    wcroot = <absolute, links only> }`.
- Failed `fs_stat`/`svn info`/broken symlinks are skipped silently; WC roots
  are compared with `vim.uv.fs_realpath`.

## UI

- The workbench list gains a foldable section at the bottom:
  `▾ Nested working copies (N)`, rendered after the status sections (and
  after the clean working-copy hint when applicable). Rows carry no `[ ]`
  selection mark and cannot be selected or committed:
  ```
  X  resource/res
  I  script/openspec
  ?  foo/checkout
  →  script/docs/superpowers  → ~/work/dh3/ai_tools
  ```
- Letters: `X` external, `I` ignored WC, `?` unversioned WC, `→` symlink.
  Paths use `render.truncate_middle`; link targets show the realpath'd WC
  root abbreviated with `:~` when width allows.
- The section participates in folds (`za`/`zc`/`zo` on its header,
  `zM`/`zR` include it) via `state.collapsed.nested`; the fold key list is
  registered in `SECTIONS` but the section renders from a separate list.
- New highlight group `SvnExternal` (linked to `Number`) for `X`/`→`; `I`/`?`
  use `SvnUnversioned`.

## Interaction

- `<CR>` on a nested row:
  - path is a directory → `svn.session.open` + `open_session` switch, exactly
    like the existing `S` flow (notify when already viewing that WC);
  - path is a file (defensive; detection only emits directories and
    symlinks) → open it in the previous tab like normal entry `<CR>`.
- `S` continues to prompt for arbitrary paths.
- All other keys are unchanged; nested rows are inert for `<Space>`, `A`,
  `gS`, commit, add/remove/revert.

## Refresh and performance

- `workbench.refresh` renders the status list first, then runs
  `nested.collect` asynchronously and re-renders when it finishes, so the
  scan never blocks the status view. A generation counter discards stale
  scan results after a working-copy switch.
- `do_update` rescans after its refresh (externals may appear).
- `ctx.nested` starts empty on view creation.

## Error handling

- Scan failures leave the previous/hidden section rather than surfacing
  errors.
- Switching uses the existing `Not an SVN working copy` / `Already viewing
  this working copy` notifications.

## Testing

New `tests/nested_spec.lua` with real `svn`/`svnadmin` fixtures:

1. `nested.collect` finds an external checkout (second repo wired via a
   committed `svn:externals` property), an ignored checkout, an unversioned
   checkout, and a symlink inside an unversioned directory pointing at a
   second working copy (kind `link` with the resolved WC root).
2. `workbench.build_list` renders the `Nested working copies` section with
   `X` / `I` / `→` rows and a non-selectable item kind.
3. `<CR>` on a nested row switches the workbench to that working copy
   (mirrors the existing `P` / `S` integration tests).

Update `help.lua` (workbench and all views), `README.md` (features,
workbench keys) and `doc/opensvn.nvim.txt` with the new section and `<CR>`
behavior.
