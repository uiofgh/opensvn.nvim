# opensvn.nvim

A zero-dependency SVN TUI for Neovim: status workbench, commit flow, log browser with reverse-merge, repository browser, blame virtual text, gitsigns-style line signs, update, conflict resolution and local revert.

Requires Neovim ≥ 0.10 and the `svn` command-line client (≥ 1.8). No runtime plugin dependencies.

## Features

- **Workbench** (`:Svn`): sectioned status (conflicts, modified, added, deleted, missing, unversioned), multi-select, per-entry diff preview, target commit, add/remove/revert. `I` writes a chosen ignore pattern for the current unversioned entry to the parent directory (`svn:ignore` or `svn:global-ignores`). Nested working copies — `svn:externals` checkouts, ignored/unversioned checkouts and symlinks into foreign working copies — are listed at the bottom and opened with `<CR>`.
- **Commit tab**: read-only file manifest, multi-line message editor, recent-message history, targeted `svn commit` of the selected paths only.
- **Properties** (`:SvnProps` or `p` in the workbench): dedicated tab listing every property of the selected path (name + value, multi-line), with value editing (`<C-s>` runs `svn propset -F`), add (`a`) and delete (`x`). Property-modified paths also appear in a foldable **Property changes** workbench section.
- **Log browser** (`:SvnLog`): file, directory, working-copy or external-working-copy history with paged loading. Wide layout: revision list (50%) and commit details/changed files share the top row; the selected file diff spans the full width below. Reverse-merge a whole revision or a single file from a revision.
- **Repository browser** (`:SvnRepo [url]`, `B` in the workbench/log): read-only repository tree at HEAD or a chosen revision. Lazy per-directory listing, file content preview (syntax highlighted, binary/oversize placeholders), URL yank and URL-scoped log view. Works from a working copy or a bare repository URL.
- **Blame** (`:SvnBlame`): toggle current-line blame virtual text (`author · date · revision · log excerpt`); `gB` opens the blamed revision; `:SvnBlamePrev` traces the current line back to the previous version in a read-only annotated view.
- **Line signs**: gitsigns-style signs for versioned files (add/change/delete/topdelete/changedelete) updated live while typing from a cached BASE (`vim.diff`, no svn process per keystroke), optional `numhl`/`linehl`, `]c`/`[c` hunk navigation, floating hunk preview and undoable buffer-level reset. Unversioned, binary and oversized files are skipped.
- **Update** (`:SvnUpdate` or `u` in the workbench): streaming `svn update --accept postpone`, conflict surfacing, manual remote check.
- **Switch** (`:SvnSwitch [url]` or `W` in the workbench): switch the working copy to another URL with `svn switch --accept postpone`. Without a URL, a floating picker lists `/trunk`, `/branches/*`, `/tags/*` and `/dev/*`; `s` in the repository browser switches to the selected directory.
- **Conflicts**: native Neovim diff layout with LOCAL/BASE/REMOTE panes and an editable merged result; quick `mine-full` / `base` / `theirs-full` accepts; tree conflicts can be marked resolved.
- **Local revert**: revert selected status entries with a specific confirmation.

## Requirements

- Neovim 0.10+ (`vim.system`, extmarks, virtual text).
- `svn` ≥ 1.8 on `$PATH`.
- Optional: `iconv()` (built into Neovim) for GBK/GB18030 diff fallback.

The plugin intentionally does **not** override your locale (`LC_ALL`, `LANG`). Doing so would break non-ASCII working-copy paths. Parsing relies on `--xml` output and exit codes, so localized svn messages do not matter.

## Installation

With lazy.nvim from GitHub:

```lua
{
  "uiofgh/opensvn.nvim",
  config = function() require("svn").setup() end,
  cmd = { "Svn", "SvnLog", "SvnRepo", "SvnBlame", "SvnBlamePrev", "SvnUpdate", "SvnSwitch", "SvnRevert", "SvnResolve", "SvnCheckRemote" },
  keys = {
    { "<leader>gv", "<cmd>Svn<cr>", desc = "SVN workbench" },
    { "<leader>gl", "<cmd>SvnLog --repo<cr>", desc = "SVN log (WC/external root)" },
    { "<leader>gL", "<cmd>SvnLog<cr>", desc = "SVN log (file)" },
    { "<leader>gD", "<cmd>SvnLogDir<cr>", desc = "SVN log (current directory)" },
    { "<leader>gb", "<cmd>SvnBlame<cr>", desc = "SVN blame cycle" },
    { "<leader>gB", "<cmd>SvnBlamePrev<cr>", desc = "SVN blame previous version" },
    { "<leader>gu", "<cmd>SvnUpdate<cr>", desc = "SVN update" },
  },
}
```

Local development checkout:

```lua
{
  dir = vim.fn.expand "~/work/opensvn.nvim",
  name = "opensvn.nvim",
  config = function() require("svn").setup() end,
}
```

No keymaps are installed in your file buffers. Only opensvn's own TUI views (workbench, log, commit, conflict, help) define buffer-local keys. Map the `<Plug>` mappings or call the public API from your config — see [Suggested mappings](#suggested-mappings).

## Configuration

Defaults (all optional):

```lua
require("svn").setup {
  cli = { binary = "svn", non_interactive = true },
  ui = { sidebar_ratio = 0.4, log_list_ratio = 0.5, repo_list_ratio = 0.5, min_split_width = 100, min_log_split_width = 120 },
  status = { show_unversioned = true, show_ignored = false, refresh_on_write = true, debounce_ms = 300 },
  log = { page_size = 100, search_page_size = 500, search_max_windows = 5, auto_load = true },
  repo = { preview_max_bytes = 524288, debounce_ms = 120 },
  blame = { delay_ms = 150, max_width = 60, date_format = "%Y-%m-%d", excerpt_chars = 48 },
  signs = {
    enable = true,
    delay_ms = 150,
    max_file_length = 40000,
    priority = 6,
    numhl = false,
    linehl = false,
    glyphs = { add = "│", change = "│", delete = "~", topdelete = "~", changedelete = "~" },
  },
  encoding = { fallback = { "gb18030", "gbk" }, binary = "placeholder" },
  commit = { message_history_size = 50 }, -- also the `svn log -l` count used by `gh`
  update = { accept = "postpone", keep_output = false },
  keymaps = { workbench = true, log = true, commit = true, repo = true, blame_prev = true },
  highlights = {},
}
```

Highlight groups (`SvnModified`, `SvnAdded`, `SvnConflict`, `SvnBlame`, `SvnDiffAdd`, …) are linked to standard groups by default and can be overridden through `highlights`.

## Commands

| Command | Description |
|---|---|
| `:Svn`, `:SvnStatus` | Open the status workbench for the current working copy |
| `:SvnLog [path]` | Open the log view. From a file buffer the file scope is used; a directory path uses directory scope; otherwise the working-copy scope. `--dir` forces directory scope, `--repo` forces the working-copy root |
| `:SvnLogDir [path]` | Directory-scoped log (defaults to the current file's directory, or the cwd) |
| `:SvnRepo [url]` | Read-only repository browser. From a working copy starts at the repository root (falls back to the working-copy URL when the root is not readable); a URL argument works without a working copy; a local path argument resolves its working copy |
| `:SvnProps [path]` | Open the property viewer/editor for a file or directory |
| `:SvnBlame` | Toggle current-line blame off/on |
| `:SvnLineCommit` | Open the commit record of the line under the cursor (works without enabling blame) |
| `:SvnBlamePrev` | Open the previous version (rN-1) of the file for the cursor line's blame revision rN in a read-only annotated view |
| `:SvnUpdate` | Update the working copy to HEAD (`--accept postpone`) with streaming output |
| `:SvnSwitch [url]` | Switch the working copy to `url` (with confirmation and streaming output); without an argument open the branch picker |
| `:SvnRevert [paths…]` | Revert local changes (current file when no paths) with confirmation |
| `:SvnAdd [paths…]` | `svn add` paths (directories are added recursively) |
| `:SvnRemove [paths…]` | Schedule deletion (`svn rm`) for paths |
| `:SvnResolve [--accept=ARG] [path]` | Resolve a conflict (default `working`) |
| `:SvnCheckRemote` | `svn status -u`; reports the remote change count |
| `:SvnSigns [layer] [on\|off\|toggle]` | Toggle sign layers for the current buffer (`signs`, `numhl`, `linehl`) |
| `:SvnSignsRefresh` | Re-fetch BASE and redraw signs; reports why a buffer is skipped |
| `:SvnHelp [view]` | Open the key-reference window (view: workbench/log/repo/commit/blame/signs/conflict) |

Inside any TUI view, `?` opens that view's key help. `:SvnHelp` (no argument) opens the full reference, including commands, all view keymaps and blame.

`<Plug>` mappings: `<Plug>(svn-workbench)`, `<Plug>(svn-log)`, `<Plug>(svn-log-repo)`, `<Plug>(svn-log-dir)`, `<Plug>(svn-repo)`, `<Plug>(svn-blame-cycle)`, `<Plug>(svn-line-commit)`, `<Plug>(svn-blame-prev)`, `<Plug>(svn-update)`, `<Plug>(svn-switch)`, `<Plug>(svn-revert)`, `<Plug>(svn-resolve)`, `<Plug>(svn-check-remote)`, `<Plug>(svn-help)`, `<Plug>(svn-hunk-next)`, `<Plug>(svn-hunk-prev)`, `<Plug>(svn-hunk-preview)`, `<Plug>(svn-hunk-reset)`, `<Plug>(svn-buffer-reset)`, `<Plug>(svn-signs-toggle)`.

## Workbench keys

| Key | Action |
|---|---|
| `<Space>` | Toggle selection and move down |
| `A` / `gS` | Toggle select all / clear selection |
| `S` | Prompt for a path and switch to that working copy (file or directory, any working copy) |
| `<CR>` | Open file; on a conflict, open the merge view; on a nested working copy, switch to it |
| `d` / `<Tab>` | Focus diff pane / cycle panes |
| `r` | Refresh status |
| `u` | Update (streaming) |
| `U` | Check remote |
| `c` | Commit selected files |
| `a` | `svn add` selected unversioned entries |
| `x` | `svn rm` selected missing entries |
| `R` | Revert selected (or current) local changes |
| `s` | Mark the selected conflict resolved (`accept working`) |
| `L` | Open the log view (working-copy scope) |
| `B` | Open the repository browser (repository root) |
| `P` | Open the parent working copy (e.g. nested `script` → outer `project`); repeats climb further |
| `W` | Switch branch/URL (`svn switch`); opens the branch picker |
| `p` | Open the property viewer/editor for the current entry |
| `I` | Ignore the current unversioned entry (exact name, recursive, extension or custom pattern) |
| `za` / `zc` / `zo` / `zM` / `zR` | Fold controls |
| `?` / `q` | Help / close |

Nested checkouts: `P` leaves the current working-copy root and opens the working copy that contains it. When the parent directory is not inside another working copy, the workbench notifies instead of switching. `S` complements `P`: it prompts for any path and switches to the working copy that owns it, including back down into a child checkout.

Below the status sections the workbench also lists **nested working copies** found anywhere in the checkout: `svn:externals` checkouts (`X`), ignored (`I`) and unversioned (`?`) directories that are their own working copies, and symlinks (`→`) into other working copies (for example `script/docs/superpowers` pointing into a separate `ai_tools` checkout). Local changes inside ignored, unversioned and symlinked nested working copies are merged into the normal status sections (externals already report through the parent), so they can be selected, diffed, reverted and committed like primary changes. Committing a selection that spans working copies submits one commit per working copy with the same message. `<CR>` on a nested row switches the workbench to that working copy.

## Log keys

Wide layout: the revision list (default 50% width) and the commit details/changed-files pane share the top row; the diff window is a separate full-width pane below. Narrow terminals use a revision list above a combined detail pane.

Log scopes:

- `:SvnLog` from a file buffer → history of that file.
- `:SvnLogDir` / `:SvnLog --dir` → history of the current file's directory (or a given directory).
- `:SvnLog --repo` (or `L` in the workbench) → the working-copy root history.
- Opened inside an `svn:externals` checkout, the working copy is the **external directory itself** (SVN reports it as its own WC root), so `--repo` gives that external's history and directory scope works within it.
- `P` climbs scope: in a file/directory log it first switches to the current working-copy scope, then each further press opens the containing (parent) working copy — common with nested checkouts such as `project/script`. When no outer working copy exists it notifies. `S` prompts for an arbitrary path to switch scopes, including back down to a child checkout.

| Key | Action |
|---|---|
| `j` / `k` | Navigate revisions; details and diff follow |
| `Tab` / `<S-Tab>` | Cycle panes |
| `P` | File/dir scope → working-copy scope; working-copy scope → parent working copy |
| `u` | Update the working copy (streaming), then reload the log |
| `S` | Prompt for a path and open its log (file or directory, any working copy) |
| `/` | Search the history (glob syntax; matches author, date, message and changed paths) |
| `c` | Clear the search and reload |
| `l` | Search older history / load older revisions |
| `R` | Reverse-merge the selected revision into the working copy |
| `gf` | Reverse-merge the selected changed file from that revision |
| `y` | Yank the revision |
| `B` | Open the repository browser |
| `r` | Reload (keeps an active search) |
| `?` / `q` | Help / close |

Rows are marked so the distinction is visible even on muted colorschemes: `↑` prefixes revisions newer than the working copy base (`SvnLogRemote`), `●` marks the inferred base row (`SvnLogBase`) — the exact base revision when loaded, otherwise the newest loaded revision at or below it. Both groups are derived from the colorscheme's diff colors with a bright bold foreground; override them through `highlights` if you prefer other colors. The winbar shows the loaded range plus `base r<N>`.

Search runs server-side with `svn log --search`, so it can find commits that are not loaded yet. It starts at HEAD and queries configurable revision windows (`log.search_page_size`, default 500); when nothing matches it automatically continues up to `log.search_max_windows` windows (default 5), and `l` searches further. Patterns use SVN glob syntax (`?`, `*`, `[abc]`), are case-insensitive, and match the author, date, commit message and changed paths. Matches are highlighted in the list, details and diff.

History is queried from the repository URL from HEAD: the first page includes commits newer than your working copy's base revision (recall `u` updates, `r` only reloads). File/directory scopes only list revisions that touched that path; use `P` to reach the working-copy scope, or `L` in the workbench. SVN stores timestamps in UTC; log rows and blame annotations are converted to local time.

Reverse merges leave local modifications for review; they are not committed automatically. On a mixed-revision working copy svn refuses to merge (`E195020`): update first.

## Repository browser

`:SvnRepo [url]` (or `B` in the workbench/log) opens a read-only repository browser at the repository root (or at the given URL, which works without a working copy). When the repository root is not readable (path-based authz), it falls back to the working-copy URL and notifies. Wide terminals show the directory list on the left and the file preview on the right; narrow terminals stack them. Each directory is fetched lazily with `svn list --xml --depth immediates`, so large repositories stay fast. The list header and winbar show the current path and `@HEAD` or `@r<N>`. Failed directory navigation (for example climbing into a forbidden parent) keeps the previous listing and notifies instead of leaving an empty error view.

| Key | Action |
|---|---|
| `j` / `k` | Move selection; the preview follows |
| `l` / `<Right>` / `<CR>` | Enter the selected directory; on a file focus the preview |
| `h` / `<Left>` / `-` | Parent directory (stops at the repository root) |
| `@` | Choose revision (empty or `HEAD` = latest) |
| `r` | Reload the current directory |
| `y` | Yank the selected entry URL (`url@<rev>` when a revision is pinned) |
| `L` | Open the selected path's log view in URL scope |
| `s` | Switch the working copy to the selected directory URL (requires a working copy) |
| `Tab` / `<S-Tab>` | Cycle panes |
| `?` / `q` | Help / close |

Rows show `▸` for directories, a human-readable size for files, and the last-changed revision/author/date. Selecting a file previews it with `svn cat` at the browsed revision, with filetype-based syntax highlighting; binary files show a placeholder and files over `repo.preview_max_bytes` show `File too large to preview`. Directory rows show a summary instead. Files are decoded with the `encoding.fallback` chain like diffs.

`L` opens the path's history in the log view using a URL scope: it works without a working copy, and session keys there (`u`, `R`, `gf`) notify when no working copy is available. With a working copy present they keep acting on it, and `P` switches back to the working-copy scope.

## Switch (branch)

`:SvnSwitch [url]` (or `<Plug>(svn-switch)`) switches the working-copy root to another URL with `svn switch --accept postpone`. With a URL argument it switches to that URL directly. Without an argument (or `W` in the workbench) it opens a floating branch picker listing `/trunk`, `/branches/*`, `/tags/*` and `/dev/*` discovered via `svn list`; the current branch is marked `(current)`. Every switch asks for confirmation and streams output in the existing output split; on success the session refreshes, open buffers run `checktime`, conflicts are reported and an open workbench refreshes. In the repository browser, `s` switches the working copy to the selected directory.

## Commit flow

`c` in the workbench opens a commit tab:

- The top pane lists the exact paths to be committed (read-only).
- The bottom pane is the message editor (`<C-s>` submit, `q` cancel). `gh` opens a floating picker (list plus full-message preview; `j`/`k` move, `<CR>` inserts, `q` closes) combining the recent **server-side** log of the working-copy root (`r<rev> <author> · first line`, all authors) with locally recorded messages from every Neovim instance (`local · …`, deduplicated). The local store is read fresh each time, so commits made by another running instance are immediately selectable; when `svn log` fails only the local messages are shown.
- Selected unversioned files are added first after a confirmation.
- Only selected paths are passed to `svn commit --depth empty --targets <tmp> -F <msg> --encoding UTF-8`.
- Failed commits keep the message and show a persistent error buffer with a recovery hint.

## Blame

- `:SvnBlame` toggles current-line blame **globally**: once enabled, entering any file buffer inside an SVN working copy applies the active mode automatically. Buffers outside a working copy are skipped silently.
- **Open the commit of a specific line**: `:SvnLineCommit` (or map `<Plug>(svn-line-commit)`) works even when blame annotations are off — the plugin fetches that line's blame on demand and opens the revision in the log view. When annotations are enabled, the cached blame data is used.
- **Blame previous version**: `:SvnBlamePrev` (or map `<Plug>(svn-blame-prev)`) opens the file at revision rN-1 for the cursor line's blame revision rN in a read-only view tab with current-line blame annotations. Running it again inside the view walks further back; `<BS>` returns to the newer version in history, `q` closes the view and `?` opens help. Uncommitted lines and lines with no earlier version notify instead. Works without enabling blame.
- Annotations show `author · date · revision · log excerpt`.
- Uncommitted lines show `Uncommitted · local change`.
- No keymap is installed for this; wire `<Plug>(svn-line-commit)` in your config (see Suggested mappings).

## Signs

Versioned files inside a working copy get gitsigns-style line signs:

| Kind | Default glyph | Shown on |
|---|---|---|
| add | `│` | every added line |
| change | `│` | every changed line |
| delete | `~` | the line after a deleted block |
| topdelete | `~` | line 1 for a deletion at the top |
| changedelete | `~` | changed lines of a deletion-heavy hunk |

BASE content is fetched once with `svn cat -r BASE` (keywords/eol-style translated, matching the checkout) and cached; typing recomputes hunks locally with `vim.diff`. BASE is re-fetched on focus, after plugin mutations (update/commit/revert/merge/resolve/add/rm) and via `:SvnSignsRefresh`.

| Mapping (suggested, not set) | Action |
|---|---|
| `]c` / `[c` | next / previous hunk (count supported, wraps) |
| `<leader>gp` | preview the hunk under the cursor |
| `<leader>gr` | reset the hunk under the cursor |
| `<leader>gR` | reset the whole buffer to BASE |

The plugin does not install these; map the `<Plug>`s below or call `require("svn").nav_hunk/preview_hunk/reset_hunk/reset_buffer` from your own buffer-local mappings.

`<leader>gr` / `<leader>gR` reset is a buffer edit: save to apply, `u` to undo. SVN has no staging area, so there is no stage/unstage equivalent; use the workbench `R` for a real `svn revert`.

`numhl` / `linehl` are off by default: `:SvnSigns numhl on`, `:SvnSigns linehl on`.

Unversioned files, binary content and buffers over `signs.max_file_length` never show signs; `:SvnSignsRefresh` notifies the reason. BASE is decoded with the buffer's `fileencoding` (raw bytes when unset), so GBK/CRLF/keyword files round-trip safely.

## Suggested mappings

```lua
vim.keymap.set("n", "gB", "<Plug>(svn-line-commit)", { desc = "SVN commit for current line" })
vim.keymap.set("n", "<leader>gB", "<Plug>(svn-blame-prev)", { desc = "SVN blame previous version" })
-- Only act in SVN working copies; do nothing elsewhere (gitsigns keeps ]c/[c in git repos).
local function svn(buf, fn)
  local ok, b = pcall(require, "svn.buffer")
  if ok and b.eligible(buf) then fn(require "svn.signs", buf) end
end
vim.keymap.set("n", "]c", function() svn(0, function(s, b) s.nav_hunk(b, 1, vim.v.count1) end) end, { desc = "SVN next hunk" })
vim.keymap.set("n", "[c", function() svn(0, function(s, b) s.nav_hunk(b, -1, vim.v.count1) end) end, { desc = "SVN previous hunk" })
vim.keymap.set("n", "<leader>gp", function() svn(0, function(s, b) s.preview_hunk(b) end) end, { desc = "SVN preview hunk" })
vim.keymap.set("n", "<leader>gr", function() svn(0, function(s, b) s.reset_hunk(b) end) end, { desc = "SVN reset hunk" })
vim.keymap.set("n", "<leader>gR", function() svn(0, function(s, b) s.reset_buffer(b) end) end, { desc = "SVN reset buffer to BASE" })
```

## Conflicts

Text conflicts open a merge tab:

- Top: three-way native diff of `.mine` (LOCAL), `.r<OLD>` (BASE), `.r<NEW>` (REMOTE).
- Bottom: the editable working file with conflict markers highlighted.
- `<C-s>` saves, `s` saves and resolves (`accept working`), `1`/`2`/`3` accept mine-full/base/theirs-full, `[x`/`]x` jump between markers.
- Tree conflicts (no artifact files) open the affected path and can be marked resolved in the workbench with `s`.

## Encoding

`svn diff` output is processed line by line: valid UTF-8 is kept; otherwise `gb18030` and `gbk` are attempted; undecodable/binary lines show a placeholder. Commit messages are written as UTF-8 and passed with `--encoding UTF-8`.

## Integration notes

- SVN line signs are built in. Git repositories are left to gitsigns.nvim; the two providers attach to different working-copy types.
- opensvn.nvim never maps keys in your file buffers; only its own TUI views are mapped. Wire `<Plug>`s or the public API in your configuration.
- opensvn view tabs are not meant to survive sessions: on `SessionLoadPost` any restored `opensvn://…` windows/tabs are closed automatically, so session managers that use `:mksession` (e.g. sessions.nvim) end up with a clean layout on the next save.
- If you use **lualine's winbar**, add the opensvn view filetypes to `disabled_filetypes.winbar` so the plugin's own winbar (search state, loading, key hints) stays visible:
  `svnworkbench`, `svnrepo`, `svnlog`, `svnlogdetail`, `svndiff`, `svncommit`, `svncommitmanifest`, `svnupdate`, `svnerror`, `svnhelp`.
  Log search state is also shown in the list header, so search remains usable even if your winbar overrides the plugin's.
- Operations that write `.svn/wc.db` (update, merge, revert, commit) are automatically covered by the FileWatcher suppression in `~/.config/nvim/lua/config/autocmds.lua`.
- Status refreshes automatically after buffer writes inside the working copy (configurable).

## Development

```bash
make test
```

Tests use plenary.nvim as a test-only dependency (`PLENARY_PATH`, default `~/.local/share/nvim/lazy/plenary.nvim`) and create temporary real SVN repositories with `svnadmin` for integration coverage. Set `PLENARY_PATH` if your checkout lives elsewhere.

## Limitations

- No lock/unlock, relocate, cleanup, revision graph, image diffs, property-conflict UI, or externals grouping.
- Reverse merge requires network access and a non-mixed working copy.
- Whole-file blame on very large files is cached but the first run may take a moment.
- No staging area: hunk/buffer reset edits the buffer (undo with `u`); it is not `svn revert`.
- Windows is not explicitly tested.

## License

MIT
