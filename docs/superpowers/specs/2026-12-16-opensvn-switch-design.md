# opensvn: svn switch

Date: 2026-12-16
Status: approved
Project: /Users/cuijieming/work/opensvn.nvim

## Goal

Add working-copy URL switching (`svn switch`) with an interactive branch
picker. A user can switch the current working copy to another branch/tag
URL from the command line, the workbench, or the repository browser.

Out of scope: `svn relocate`, subdirectory-only switching (switch applies to
the working-copy root), peg revisions, `--ignore-ancestry`, and custom
repository layouts outside the standard `trunk`/`branches`/`tags`/`dev`
locations.

## Entry points

- `:SvnSwitch [url]` and `<Plug>(svn-switch)`.
  - With a URL argument: switch the current working-copy root to that URL.
  - Without an argument: open the branch picker and switch to the chosen
    branch.
  - Resolves the working copy from the current file buffer (or cwd) via
    `svn.session.open`, like `:SvnUpdate`.
- Workbench `W` (list buffer): open the branch picker for `ctx.session`.
- Repository browser `s` (list/preview buffers): switch the working copy to
  the selected directory URL. Notifies when the browser has no working copy
  session or the selected entry is not a directory.

## Actions

`lua/svn/actions.lua` adds:

```lua
actions.switch(session, url, opts, cb)
```

- Runs `svn switch --accept postpone -- <url>` with cwd `session.root` via
  `session:run_mutation`.
- Streams stdout/stderr to `opts.on_output(data, stderr)` and collects
  `res.output`.
- On success invalidates the working-copy BASE cache (`signs.invalidate`)
  and resets `session.remote_count` / `remote_checked_at`.
- Caller refreshes the session after success.

## Branch selection

New module `lua/svn/ui/switch.lua` owns branch discovery, picker, confirmation
and the switch operation.

Branch discovery (`M.list_branches(session, cb)`):

1. List the repository root (`actions.list_url(session.root, session.repo_root, nil)`).
2. Candidate `/trunk` when `trunk` is a root directory.
3. For each of `branches`, `tags`, `dev` present as root directories, list
   that directory's immediate children and add every child directory as
   `/branches/<name>`, `/tags/<name>`, `/dev/<name>`.
4. Order: `trunk` first, then `branches/*`, `tags/*`, `dev/*`; names within a
   group sorted case-insensitively. Listing failure of a special directory
   is skipped; root listing failure reports an error via the error view.
5. Each candidate has `path` (e.g. `/branches/foo`), `url`, `label` (path
   with `  (current)` appended when `url == session.url`).

Picker uses `svn.ui.picker.open(items, { title = "Switch working copy", preview = false })`.
Selecting the current branch notifies instead of switching. Empty candidate
list notifies `No branches found`.

Confirmation: `dialog.confirm("Switch working copy?", "<current URL> → <target URL>", "Switch", cb)`
before running the switch for every entry point. Cancel does nothing.

Execution:

- Open the output window via `output_ui.open "svn switch"` and stream output.
- On failure: `error_ui.show(res, "Switch failed...")`; output stays for
  inspection.
- On success: refresh the session; report conflicts with the same wording as
  update (`Switch produced N conflict(s)...`) or notify
  `Switched to <url> · rN`; run `vim.cmd "checktime"`; refresh an open
  workbench (`workbench.refresh_if_open`); auto-close output after 1500 ms
  unless `update.keep_output` is true.

## UI and docs

- `plugin/opensvn.lua`: register `:SvnSwitch` (`nargs = "?"`) and
  `<Plug>(svn-switch)`.
- `lua/svn/ui/workbench.lua`: key `W` -> open branch picker (notifies when no
  branches are available).
- `lua/svn/ui/repo.lua`: key `s` -> switch to selected directory; notify
  `Switch needs a working copy` or `Select a directory to switch to`.
- `lua/svn/ui/help.lua`: add workbench `W`, repo `s`, command and Plug entries.
- `README.md` / `doc/opensvn.nvim.txt`: document command, entry points, keys,
  Plug mapping; remove switch from the limitations list (relocate remains).

## Testing

New `tests/switch_spec.lua` using temporary real SVN repositories:

- `actions.switch` switches the working copy URL and updates files.
- Branch discovery lists `/trunk`, `/branches/*`, `/tags/*`, `/dev/*` with
  current branch marked; empty repo/no candidates notifies.
- `:SvnSwitch <url>` after confirmation switches and refreshes session URL;
  cancelling confirmation leaves the working copy unchanged.
- Workbench `W` opens the picker and switches to the chosen branch.
- Repository browser `s` switches to the selected directory; notifies with
  no session and on a file selection.
