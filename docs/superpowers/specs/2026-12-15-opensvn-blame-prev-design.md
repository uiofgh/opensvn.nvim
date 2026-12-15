# opensvn: blame previous version

Date: 2026-12-15
Status: approved
Project: /Users/cuijieming/work/opensvn.nvim

## Goal

For a blamed line whose last change is revision rN, open a read-only view of the
file at revision rN-1 (the version before that change) with blame annotations,
so the line's history can be traced backwards one version at a time. A single
view keeps a history stack: further `:SvnBlamePrev` calls walk to older versions
and `<BS>` returns to newer ones.

Out of scope (YAGNI): replacing the current-file blame mode (no whole-file
blame), attributing uncommitted lines to BASE, forward ("next version") blame,
arbitrary revision prompts, one tab per step, blame previous from the
repository browser or log view, session persistence.

## Entry points

- Command `:SvnBlamePrev`, `<Plug>(svn-blame-prev)`, and public wrapper
  `require("svn").blame_prev(buf)`.
- Like `:SvnLineCommit`, no file-buffer keymaps are installed. README's
  suggested mappings gain an example line
  `<leader>gB` → `<Plug>(svn-blame-prev)`.
- Called from a file buffer (inside an SVN working copy) or from the
  previous-version view buffer.
  - File buffer: use `svn.ui.blame`'s cached `st.lines` when present;
    otherwise run `svn blame --xml -- <file>` on demand (same pattern as
    `:SvnLineCommit`). The cursor row of the buffer's window is the source line.
  - View buffer: use the view entry's blame data for the cursor line.

## Behavior

- Current line `is_local` (uncommitted) → notify
  `Uncommitted line has no revision`; no other action.
- Current line revision rN; target revision `R = rN - 1`.
  - rN ≤ 1, or the file does not exist at R (svn failure) → notify
    `No previous version before r<N>`; the view is unchanged (not opened).
    SVN failures whose stderr contains `E195012`, `W160013` or `E200009` map to
    this message; other failures notify `Blame previous failed: <stderr>`.
  - Otherwise fetch asynchronously, all with `cwd = dirname(file)` via
    `svn.cli.run`:
    - `svn cat -r R -- <file>` — content at R;
    - `svn blame --xml -r 1:R -- <file>` — blame as of R (parsed with
      `svn.model.blame.parse`);
    - `svn cat -r rN -- <file>` — content at rN, used for line mapping.
    SVN follows copy/rename history for `-r` targets, so a rename or copy
    before rN resolves to the historical path automatically.
  - First open from a file buffer notifies `Loading previous version…` before
    the request. A failed fetch or parse notifies and leaves the view
    unchanged (the tab is not opened when the first fetch fails).
  - On success, push an entry, open/update the view and place the cursor on
    the line mapped from the source line (see Line mapping).

## Previous-version view

- Singleton tab via `layout.open_tab("blame-prev", …)` with one read-only
  scratch buffer (`render.scratch("blame-prev", { readonly = true })`,
  `bufhidden = "wipe"`). Filetype is inferred from the source file name
  (`vim.filetype.match { filename = basename }`) for syntax highlighting.
- Content: the file at the entry's revision, split with `render.split_lines`
  and decoded with `encoding.display_line` using `encoding.fallback`. Binary
  content (contains NUL) shows a single `[binary file · cannot annotate]`
  placeholder line and no annotations.
- Current-line virtual text matches current-file blame: `blame.format`,
  `SvnBlame` highlight group, `config.blame.*` (width truncation, date
  format, excerpt length), only on the cursor line, debounced by
  `blame.delay_ms`. Log excerpts are fetched asynchronously per entry
  (`svn log --xml -r <revs> -- <file>`) through the shared helper; the line
  re-renders when they arrive.
- Winbar: `blame previous · <path> @r<R> · <BS> back · ? help`, where
  `<path>` is `vim.fn.fnamemodify(file, ":~:.")`.
- Buffer-local keys, gated by `config.keymaps.blame_prev` (default `true`):
  - `q` → close the view tab (`layout.close_view("blame-prev")`);
  - `<BS>` → go back to the newer entry in history, restoring its cached
    content and saved cursor row. With no newer entry notify
    `No newer version in history`;
  - `?` → `SvnHelp blame` (help text updated with the view keys).
- History:
  - Entering from a file buffer resets history to a single entry; cached log
    messages are kept only while the file stays the same.
  - `:SvnBlamePrev` in the view pushes a new entry from the cursor line's
    blame revision. Forward entries after the current position are dropped
    first (browser-style). The previous entry's cursor row is saved before
    switching.
  - Entries cache decoded content and blame data, so `<BS>` never refetches.
  - Stale async results are dropped with a generation counter.
  - Closing the view tab (buffer wipe) clears state and autocmds; the next
    open starts fresh.
- The view is not part of the global `:SvnBlame` mode: it is a scratch buffer
  (`blame.eligible` is false), not stored in `svn.ui.blame` states, and does
  not change source-file annotations.
- `:SvnLineCommit` works inside the view: `line_commit` resolves the cursor
  line through `blame_prev.view_line` and opens the line's revision in the
  log view.

## Line mapping

`blame_prev.map_line(from_lines, to_lines, row)` maps a 1-based row using
`vim.diff(table.concat(from, "\n"), table.concat(to, "\n"),
{ result_type = "indices" })`:

- Walk hunks `{start_a, count_a, start_b, count_b}` in order.
- If `row` falls inside a hunk with `count_a > 0`: return `start_b` clamped to
  `[1, #to]` (start of the replacement block; for a pure deletion this is the
  line before the deletion point).
- Otherwise shift `row` by `count_b - count_a` for every hunk that ends at or
  before `row`.
- Clamp the result to `[1, #to]`; empty source or target returns 1.

Opening a previous version applies the mapping twice: source content → rN
content → R content. The source line is unchanged since rN, so the first step
is a pure delta shift; the second step lands on the old block replaced or
deleted by rN (a line added at rN lands on the surrounding old line).

## Architecture

- New `lua/svn/ui/blame_prev.lua` owns the view: module-level state (view
  tab/buffer/window, namespace, file path, filetype, entries, history index,
  log-message cache, generation, augroup, debounce timer), `M.prev(buf)`,
  `M.back()`, `M.view_line(buf, row)`, `M.map_line(...)`. The layout view's
  `.ctx` points at this state.
- `lua/svn/ui/blame.lua`:
  - export `M.fetch_messages(file, revisions, cb)` (one `svn log --xml` call,
    returns `revision → message`) and `M.annotation_width(buf)`; the existing
    blame renderer and `fetch_messages(st)` use them;
  - refactor `open_line_revision` to take the file path instead of a buffer;
  - `line_commit(buf)` checks `blame_prev.view_line(buf)` before its
    file-buffer validation and opens the line revision from the view.
- `plugin/opensvn.lua`: register `:SvnBlamePrev` and
  `<Plug>(svn-blame-prev>`. The command passes the current buffer directly to
  `blame_prev.prev` so the view buffer is accepted.
- `lua/svn/init.lua`: add `M.blame_prev(buf)`.
- `lua/svn/config.lua`: add `keymaps.blame_prev = true`; no other options — the
  view reuses `blame.*` and `SvnBlame`.

## Documentation

- `lua/svn/ui/help.lua`: blame block and all-view block describe
  `:SvnBlamePrev`, the view and its keys; commands list and suggested
  mappings updated.
- `README.md`: Features, Commands table, `<Plug>` list, config snippet
  (`keymaps`), Suggested mappings and the Blame section.
- `doc/opensvn.nvim.txt`: same user-facing additions.

## Testing

- New `tests/blame_prev_spec.lua`:
  - `map_line` unit tests: delta shifts, replacement blocks, insertion at
    top/middle, pure deletion clamping, empty sides, out-of-range rows.
  - Integration with temporary real SVN repositories (like
    `ui_smoke_spec`):
    - opening the previous version of a committed line creates the view
      (`layout.valid("blame-prev")`), buffer content equals the file at rN-1,
      the cursor lands on the mapped line, and blame data is at revision R;
    - log excerpts load into the message cache;
    - `:SvnBlamePrev` in the view pushes an older revision; `<BS>` returns to
      the newer entry with restored content and cursor and does not refetch;
      `<BS>` at the history start notifies and stays; tracing again after
      going back drops forward entries;
    - uncommitted lines and r1 lines notify and do not open/modify the view;
    - `blame.line_commit` in the view opens the log pinned to the line's
      revision;
    - closing the view tab resets state so the next open starts fresh.
  - rename/copy history: a line changed after `svn mv`/`svn cp` resolves the
    previous version through the historical path.
- `tests/commands_spec.lua`: assert `:SvnBlamePrev` and
  `<Plug>(svn-blame-prev)` are registered.
- `make test` stays green.
