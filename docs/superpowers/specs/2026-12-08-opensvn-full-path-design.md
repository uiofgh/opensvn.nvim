# opensvn: full paths in the workbench and log views

Date: 2026-12-08
Status: approved
Project: /Users/cuijieming/work/opensvn.nvim

## Goal

The workbench header shows only the working-copy basename (`WC project  rN`)
and the log scope label shows only a basename (`file foo.lua`, `dir common`,
`WC`). When several checkouts share names (dh3/dh25/project, nested
`script`, externals), the view does not say which path is being shown. Show
the current full path, with the home directory abbreviated as `~`.

## Behavior

- Workbench list header line: `WC ~/work/dh3/project  r901656` (the `↑N`
  remote marker stays at the end).
- Log scope label (`scope_label`, used by both the `Log · …` list header and
  the `SVN log · …` winbar):
  - WC scope: `WC ~/work/dh3/project`
  - file scope: `file ~/work/dh3/project/script/foo.lua`
  - dir scope: `dir ~/work/dh3/project/script`
- Paths use `vim.fn.fnamemodify(path, ":~")`; paths outside the home
  directory render absolute, unchanged.
- Long workbench headers are truncated with `render.truncate_middle` to the
  list width so the revision at the end stays visible. The log list header
  already truncates its whole line; the log winbar is clipped by Neovim.
- No other winbars or pane titles change.

## Code changes

1. `lua/svn/ui/workbench.lua` (`M.build_list` header line): replace
   `fnamemodify(session.root, ":t")` with `fnamemodify(session.root, ":~")`
   and wrap the formatted header in `render.truncate_middle(header, width)`.
2. `lua/svn/ui/log.lua` (`M.scope_label`): return
   `"WC " .. fnamemodify(ctx.session.root, ":~")` for WC scope, and
   `kind .. " " .. fnamemodify(ctx.file_path or "?", ":~")` for file/dir.

## Testing

- `tests/log_view_spec.lua`: update the three `scope_label` expectations to
  full paths and add a home-abbreviation case (`~/wc`, `~/wc/a.c`).
- `tests/external_spec.lua`: the external directory scope now expects
  `"dir " .. fnamemodify(external_dir, ":~")`.
- `tests/workbench_spec.lua`: assert the header contains `WC /wc  r10`; add
  a narrow-width test asserting the header is truncated with `…` while the
  revision stays visible and the display width stays within the list width.

No help, README or vimdoc changes: this is display-only, with no key or
command changes.
