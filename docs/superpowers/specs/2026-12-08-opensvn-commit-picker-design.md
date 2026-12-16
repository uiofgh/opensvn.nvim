# opensvn: commit-message picker and link-row navigation fix

Date: 2026-12-08
Status: approved
Project: /Users/cuijieming/work/opensvn.nvim

## Problems

1. `gh` (insert recent commit message) uses `vim.ui.select`, whose default
   implementation is a one-line terminal menu: only one label is visible at a
   time and the list "scrolls" as you move, making long histories hard to
   browse. Users also want locally recorded messages merged in, so commits
   made from nested working copies or another Neovim instance are selectable.
2. Pressing `<CR>` on a nested **link** row (`→ script/docs/superpowers`)
   produced no reaction in the user's interactive session. Reproduction in
   headless runs (including with the user's full Neovim config) switches
   correctly, so the root cause could not be observed directly. The link rows
   differ from working external rows in one way: `session.open` is called with
   the symlink mount path and must re-resolve the WC through the link.
   Fix: use the WC root already resolved by the nested scan (`wcroot`,
   realpath'd) for switching instead of re-resolving the symlink path.

## Commit-message picker

- New `lua/svn/ui/picker.lua`: floating picker with a scrollable label list
  plus a live preview of the full selected message.
  - List: one row per message; `j`/`k` and cursor keys move; the preview
    updates on cursor movement.
  - Layout: side-by-side when the editor is at least 100 columns, otherwise
    list above preview. Titles show the source and item count.
  - Keys: `<CR>` chooses, `q`/`<Esc>` closes without choosing. Normal-mode
    navigation (`j`/`k`/`gg`/`G`) works because the list is an ordinary
    buffer.
- `svn.ui.commit` replaces its `vim.ui.select` history picker with this
  picker; `dialog.select` is no longer used by the commit view.

## Merged history (server + local)

- `commit.merge_history(revs, local_messages)`:
  - Server items keep their `r<rev> <author> · <first line>` labels, newest
    first.
  - Local messages (the file-backed `svn.messages` store, newest first) are
    appended only when their normalized text (trailing whitespace/blank lines
    removed) is not already present from the server, labelled `local · <first
    line>`.
  - `gh` reads `messages.list()` fresh every time, so a commit made by
    another already-running Neovim instance (which writes the same
    `messages.json`) can be picked immediately afterwards; no restart or
    reload is needed.
- If the server log fails, the same picker opens with local-only messages and
  a single warning notification.
- The message is inserted through the existing replace-confirmation flow when
  the editor already has text.

## Nested link-row `<CR>`

- The workbench `<CR>` handler for `kind == "nested"` uses
  `vim.uv.fs_realpath(item.nested.wcroot or mount path)` and switches to that
  directory. This bypasses symlink-path re-resolution for link rows and keeps
  external/ignored/unversioned rows unchanged.
- Regression test: pressing `<CR>` on a symlinked nested row switches the
  workbench to the target working copy.

## Testing

- `tests/picker_spec.lua`: j + `<CR>` selects the highlighted item and
  returns the full message; `q` closes without a callback.
- `tests/commit_spec.lua`: `merge_history` ordering, local-only entries and
  whitespace-normalised deduplication.
- `tests/workbench_spec.lua`: link-row `<CR>` switches to the target WC.
- Update `help.lua`, `README.md` and `doc/opensvn.nvim.txt` for the new `gh`
  behavior and picker keys.
