# opensvn: repository browser

Date: 2026-12-15
Status: approved
Project: /Users/cuijieming/work/opensvn.nvim

## Goal

Add a read-only repository browser (`:SvnRepo [url]`) that browses the remote
repository tree at HEAD or a chosen revision, shows a selected file's content
preview, opens the path's log view (URL scope) and yanks entry URLs. No
working-copy mutation and no remote write operations.

Out of scope (YAGNI): remote mkdir/copy/delete/move, checkout/export,
properties of URLs, recursive tree prefetch, file diff against a previous
revision, search/filter in the list.

## Entry points

- Command `:SvnRepo [url]` and `<Plug>(svn-repo)`.
  - No argument: resolve a working copy from the current file (or cwd) through
    `svn.session.open` and start at its `repo_root` (repository root).
  - URL argument (`^%a[%w+.-]*://`): works without a working copy. Run
    `svn info --xml -- <url>` to resolve `repository/root` and the normalized
    `<url>`; cwd for svn calls is `vim.uv.cwd()`.
  - Local path argument: resolve its working copy with `svn.session.open` and
    start at that working copy's `repo_root`.
- Workbench `B` and log view `B`: open the browser from the current session,
  starting at `session.repo_root` (a session-less URL-scope log opens at its
  target URL instead).
- When the repository root is not readable (path-based authz, `svn list`
  fails), the initial listing automatically falls back to `session.url` (the
  working-copy URL) and informs the user; a failed directory navigation keeps
  the previous directory/listing and notifies instead of clearing the view.
- A failed URL resolution shows the existing error view and opens no tab.

## Context and data flow

`lua/svn/ui/repo.lua` owns the view; it does not fake a working-copy session.
Context fields: `repo_root`, `url` (current directory URL), `path` (current
directory relative to `repo_root`, `/` for the root), `revision` (`nil` =
HEAD), `cwd`, `session` (may be `nil`), caches and generation counters.

All svn calls are async through `svn.cli.run`; stale responses are dropped by
generation counters.

- Directory listing: `svn list --xml --depth immediates -r <REV> -- <dir URL>`
  via `actions.list_url`. New model `lua/svn/model/list.lua` parses
  `name`, `kind`, `size`, last-change `revision/author/date` and computes each
  entry's absolute `url` from the `<list path="…">` attribute. The UI sorts
  directories first, then by name (case-insensitive). Each directory is
  lazily fetched on first entry; listings are cached per `rev|url`.
- File preview: `svn cat -r <REV> -- <file URL>` via `actions.cat_url`.
  - Binary content (contains NUL) shows `[binary file · <size>]`.
  - Decoding uses `svn.encoding.display_line` with `encoding.fallback`, so
    GBK/GB18030 text renders.
  - Files larger than `repo.preview_max_bytes` (default 524288) show
    `File too large to preview (<size> > <limit>)` and are not downloaded
    when the listing already reports the size; `cat` output over the limit
    is also replaced by the placeholder.
  - Filetype is inferred with `vim.filetype.match { filename = <name> }` so
    the preview gets syntax highlighting.
  - Directory selection shows a summary (relative path, last changed
    revision/author/date, "Press l or <CR> to enter").
  - Previews are cached per `rev|url`.
- `r` clears the current directory cache and preview cache and refetches the
  current directory.
- `h` / `-` goes up one directory; at `repo_root` it notifies and stays.
  `l` / `<CR>` enters the selected directory (files: `<CR>` focuses the
  preview pane).

## Revision

- `ctx.revision` applies to both listing and preview. Default is HEAD.
- `@` prompts (`vim.ui.input`, default current value or `HEAD`): empty or
  `HEAD` (case-insensitive) resets to HEAD, digits > 0 pin that revision,
  anything else notifies `Invalid revision: <input>` and changes nothing.
- Changing the revision clears caches and selection, re-fetches the current
  directory at the new revision and selects its first entry.
- The list header and winbar show `@HEAD` or `@r<N>`.

## Layout and keys

Wide layout (reuse `layout.log_split_mode()`): directory list left, preview
right, list width `ui.repo_list_ratio` (default 0.5, min 20 columns). Narrow
layout: list on top, preview below. Focus starts in the list; `<Tab>` /
`<S-Tab>` cycle panes. `?` opens `:SvnHelp repo`; `q` closes the view.

List rows:

```
Repo /trunk @HEAD
▸ branches/                     r12  alice      2026-12-08 10:00
▸ trunk/                        r15  bob        2026-12-09 09:30
  main.lua            1.2K      r14  bob        2026-12-09 09:00
```

`▸` marks directories; file rows show a human-readable size; columns are
truncated with `render.truncate_middle`. Directory rows use a new
`SvnDirectory` highlight linked to `Directory`; the header uses `SvnHeader`.
Empty directory: `Empty directory · h up · @ revision · ? help`. Listing
failure: `Failed to load directory · r retry · @ revision`, plus the error
view.

Keys (list pane, buffer-local when `keymaps.repo` is true):

| Key | Action |
|---|---|
| `j` / `k` | Move selection (normal buffer movement); preview follows after debounce |
| `l` / `<Right>` / `<CR>` | Enter the selected directory; on a file focus the preview |
| `h` / `<Left>` / `-` | Parent directory (stops at `repo_root`) |
| `@` | Choose revision (empty = HEAD) |
| `r` | Reload current directory |
| `y` | Yank selected entry URL (`url@<rev>` when a revision is pinned) |
| `L` | Open the log view for the selected entry in URL scope |
| `<Tab>` / `<S-Tab>` | Cycle panes |
| `?` | Help |
| `q` | Close |

`y`, `L`, `@`, `r`, `?`, `q` and pane cycling are also bound in the preview
buffer. Preview keeps normal-mode movement.

Cursor movement on the list debounces selection (`repo.debounce_ms`, default
120 ms, generation-guarded) and calls `select_entry`, which renders a
directory summary or fetches the file preview. `loading…` appears in the header/winbar while listing; the
preview shows `Loading <name>…` while fetching.

## Log view URL scope

`svn.ui.log.open(session, opts)` accepts `opts.url` to open a URL-scoped log
and `session` may be `nil`:

- `scope = "url"`, `target_url = opts.url`; a new `ctx.cwd`, `ctx.repo_root`
  and `ctx.origin = session or { root = cwd, repo_root = repo_root }` keep the
  URL-based actions (`log`, `diff`, `search`, `head_revision`, `file_url`)
  working without a working copy.
- `scope_label` shows `URL <repo-relative path>` when derivable from
  `repo_root`, otherwise the URL. No base-revision row markers (`↑`, `●`) in
  URL scope.
- Diff preview, search and HEAD lookup use `ctx.origin` instead of
  `ctx.session` (`actions.diff_rev`, `actions.search_log`,
  `actions.head_revision`, `actions.file_url`).
- Session-dependent keys notify instead of erroring when `session` is `nil`:
  `u` update, `R` reverse-merge revision, `gf` reverse-merge file
  ("… needs a working copy"). With a session present they keep existing
  behavior (merge into that working copy).
- `P` in URL scope: with a session switches to the session's WC scope; without
  one notifies to use `S`.
- `S` (prompt for a path) keeps working; opening a path log resolves a new
  session as before.
- Session subscription and `busy`/base winbar text are `nil`-guarded.
- `B` in the log view opens the repository browser: with a session start at
  `session.repo_root`; without a session open at `ctx.target_url`.

## Actions and config

`lua/svn/actions.lua` adds:

- `list_url(cwd, url, rev, cb)` — `svn list --xml --depth immediates`,
  parsed with `svn.model.list`; `rev == nil` means HEAD.
- `cat_url(cwd, url, rev, cb)` — `svn cat`.
- `repo_info(cwd, url, cb)` — `svn info --xml -- <url>` returning
  `{ url, repo_root }`.

Config additions:

```lua
ui = { repo_list_ratio = 0.5 },
repo = { preview_max_bytes = 524288, debounce_ms = 120 },
keymaps = { repo = true },
```

Highlights: `SvnDirectory = "Directory"` (overridable via `highlights`).

## Error handling

- URL resolution failure: error view; no repository tab.
- Listing failure: error view + list failure row (view stays open, `r`
  retries, `@` changes revision).
- Preview failure: preview pane shows `Preview failed` plus stderr lines
  (no popup).
- Invalid revision input, going above `repo_root`, missing selection:
  `vim.notify` warnings/info.
- Binary and oversized previews show placeholders instead of content.

## Docs

- `lua/svn/ui/help.lua`: new `repo` help view; add `B` to workbench and log
  help; add `:SvnRepo`, workbench/log `B` and the repository browser section
  to the `all` help.
- `README.md`: features, commands table, `<Plug>(svn-repo)`, workbench and
  log key tables, repository browser section, config snippet, and remove
  branch/tag browsing from the limitations list.
- `doc/opensvn.nvim.txt`: commands, views, configuration entries.

## Testing

New `tests/repo_spec.lua` (real temporary SVN repositories via
`tests.helpers`, like other integration specs):

- `model.list.parse` fields and URL joining; directory-first sorting.
- Open from a working-copy session: root listing shows directories first;
  entering a directory with `l`/`<CR>` and returning with `h`; `h` at the
  repository root notifies.
- File preview content and filetype inference (`lua`); directory summary.
- Revision prompt switch (`1` shows old content and old entries; empty clears
  back to HEAD); invalid revision notifies without changing state.
- `y` yanks the entry URL, with `@<rev>` when pinned.
- Open with `url` and no working copy: listing works (`ctx.session == nil`);
  `L` opens a log view in URL scope and revisions load; session-only keys
  notify instead of erroring; `P` notifies without a session.
- Binary and oversized preview placeholders (with
  `repo.preview_max_bytes` lowered in the test).
- Workbench `B` and log `B` open the repository browser.

Update `tests/log_view_spec.lua` / `tests/actions_spec.lua` for URL scope
without a session, `P` in URL scope with a session switching back to WC
scope, and `list_url`/`cat_url`/`repo_info`.

## Files

- New: `lua/svn/model/list.lua`, `lua/svn/ui/repo.lua`, `tests/repo_spec.lua`.
- Modified: `lua/svn/actions.lua`, `lua/svn/ui/log.lua`,
  `lua/svn/ui/workbench.lua`, `lua/svn/ui/help.lua`,
  `lua/svn/ui/highlights.lua`, `lua/svn/config.lua`, `plugin/opensvn.lua`,
  `README.md`, `doc/opensvn.nvim.txt`.
