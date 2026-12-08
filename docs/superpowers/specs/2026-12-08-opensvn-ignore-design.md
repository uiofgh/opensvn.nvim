# opensvn: workbench ignore shortcut

Date: 2026-12-08
Status: approved
Project: /Users/cuijieming/work/opensvn.nvim

## Goal

Add an `I` shortcut in the workbench that opens a quick list of ignore
methods for the unversioned file/directory under the cursor, and writes the
chosen pattern to the parent directory's properties.

## Behavior

- `I` on a workbench entry:
  - Only `unversioned` entries are accepted; anything else notifies
    "Ignore applies to unversioned entries".
  - Eventual target is the **parent directory** of the entry inside its
    owning session (nested working copies route through `entry.owner` +
    local paths).
- The quick list is the existing `svn.ui.picker` in a new single-list mode
  (`opts.preview = false`): no preview pane, `j`/`k` + `<CR>` choose,
  `q`/`<Esc>` close. Options:
  1. `svn:ignore <name>` — current directory.
  2. `svn:global-ignores <name>` — recursive (SVN 1.8+).
  3. `svn:ignore *.<ext>` — only for files with an extension.
  4. `Custom pattern…` — `vim.ui.input`, writes to `svn:ignore`.
- Apply:
  - Read the parent's current property value (`prop_list`).
  - If the pattern already exists (trimmed line comparison) notify and do
    nothing.
  - Otherwise append preserving the existing newline style via pure
    `append_pattern(existing, pattern)`:
    - empty value → the pattern;
    - trailing newline preserved → append `pattern .. "\n"`;
    - no trailing newline → append `"\n" .. pattern`.
  - Write with `prop_set`, then notify
    `Added "<pattern>" to <prop> on <parent>` and refresh the workbench
    (the ignored entry disappears from Unversioned).
- Errors use the existing error UI.

## Implementation

- `lua/svn/ui/picker.lua`: add `opts.preview = false` support (list-only
  float; no preview buffer/window; same keys).
- New `lua/svn/ui/ignore.lua`:
  - exported `append_pattern(existing, pattern)`;
  - `M.open(entry, on_done)` builds the option list, prompts for custom
    patterns, reads/appends/writes the property and calls `on_done`.
- `lua/svn/ui/workbench.lua`: map `I` to `ignore.open(current entry, refresh)`.
- Reuse `actions.prop_list` / `prop_set`; no new svn actions.

## Testing

- `append_pattern` unit tests (empty, trailing newline, no trailing
  newline, duplicate).
- Picker list-only mode: exactly one picker window; `<CR>` chooses.
- Workbench integration (real WC): create `foo.log` unversioned, press `I`,
  choose the first/second/third/custom option and assert
  `svn:ignore` / `svn:global-ignores` values; versioned entries notify and
  do not open the list.
- Docs: help workbench view, README keys, vimdoc.
