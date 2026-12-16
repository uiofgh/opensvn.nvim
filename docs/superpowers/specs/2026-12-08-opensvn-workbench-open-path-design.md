# opensvn workbench: open a path (`S`)

Date: 2026-12-08
Status: approved
Project: /Users/cuijieming/work/opensvn.nvim

## Goal

The status workbench can only show the working copy it was opened in. `P`
climbs to the parent working copy but there is no way to jump to an arbitrary
path — in particular back down into a nested child checkout. The log view
already solves this with `S` ("open log for a path"); the workbench gets the
same interaction so both views behave consistently.

## Behavior

In the workbench list buffer, `S` opens a path prompt:

- `vim.ui.input` with prompt `Open workbench for path: ` and default value =
  the current working-copy root.
- Input handling mirrors `prompt_scope` in `lua/svn/ui/log.lua`: trim, expand
  with `vim.fn.fnamemodify(input, ":p")`, strip trailing slashes. Cancelled or
  empty input returns silently.
- `vim.uv.fs_stat` validates the path; missing → notify
  `Path not found: <path>`.
- `require("svn.session").open(path, cb)` locates the working copy that owns
  the path (files resolve through their directory; the search walks up to the
  WC root). Failure → notify `Not an SVN working copy: <path>`.
- If the new WC root equals the current root (compared with
  `vim.uv.fs_realpath`), notify `Already viewing this working copy: <root>`
  and leave the view untouched.
- Otherwise close the current workbench view and reopen it for the new
  session; notify `Working copy: <root>`. Selection and fold state from the
  previous view are discarded.

### Key changes in the workbench

| Key | Before | After |
|---|---|---|
| `S` | select all | prompt for a path and switch to that working copy |
| `A` | (unmapped) | toggle: if any selectable entry is selected, clear the selection; otherwise select every selectable entry |
| `gS` | clear selection | unchanged |

"A selectable entry" follows the existing select-all rule: not `conflicted`,
not tree-conflicted, not `missing`.

## Code changes

1. `lua/svn/ui/workbench.lua`
   - New local `prompt_open(ctx)` modelled on log's `prompt_scope`, opening
     the workbench instead of the log.
   - `M.open_session(sess)`: when a view is already open, compare session
     roots. Same root → focus the existing tab and refresh (current
     behavior). Different root → `close_workbench(view.ctx)` and rebuild the
     view for the new session. This fixes the current latent issue where an
     open view ignores a newly passed session.
   - Keymaps: bind `S` to `prompt_open`; bind `A` to the toggle described
     above; keep `gS` as clear.
2. `lua/svn/ui/help.lua`: update the `workbench` and `all` tables (`S` open
   path, `A` toggle select all, `gS` clear).
3. `README.md`: update the Workbench keys table and the nested-checkouts
   paragraph (`S` switches to any working copy, including back down to a
   child checkout, complementing `P`).

## Error handling and edge cases

- Cancel / empty input: silent return.
- Path does not exist: notify, keep the view.
- Path not inside any working copy: notify, keep the view.
- Same working copy: notify, keep the view (no reopen).
- Switching working copies closes the old view first so no stale session,
  listeners, or buffers survive.
- Relative input resolves against Neovim's cwd, matching the log view.

## Testing

Extend `tests/workbench_spec.lua` with svn-backed tests (follow the existing
`P` test patterns, skip when svn is unavailable):

1. Switching working copies: create a nested checkout, open the workbench for
   the outer WC, stub `vim.ui.input` to return a file path inside the nested
   checkout, `feedkeys("S")`, wait until `ctx.session.root` is the nested
   root.
2. Same working copy: stub `vim.ui.input` with a path inside the current WC
   and stub `vim.notify`; assert the root is unchanged and the notification
   says the working copy is already shown.
3. `A` toggle: with a modified file present, `feedkeys("A")` selects all
   selectable entries; `feedkeys("A")` again clears the selection.
