# opensvn: two-state blame toggle

Date: 2026-12-09
Status: approved
Project: /Users/cuijieming/work/opensvn.nvim

## Goal

Remove the "whole file" blame mode. `:SvnBlame` / `leader gb` must toggle
only between current-line blame and off.

## Behavior

- `M.cycle` toggles `off ↔ current` globally across eligible file buffers:
  - off → current: notify `Blame: current line (all file buffers)` and apply
    to open file buffers.
  - current → off: disable all blame states and notify `Blame: off`.
- The previously fetched per-line blame data (`st.lines`) stays: current-line
  rendering still uses it, and `:SvnLineCommit` keeps working.
- No other public API changes (`svn.blame_cycle`, `<Plug>(svn-blame-cycle)`).

## Implementation

- `lua/svn/ui/blame.lua`:
  - delete `render_full`;
  - remove every `"full"` branch in `fetch_messages`, `fetch`, `line_commit`,
    `apply_buffer` and `cycle`;
  - `apply_buffer` always renders the current line (or fetches);
  - drop the now-unused `rendered_mode` bookkeeping.

## Docs

- `lua/svn/ui/help.lua` (blame view + all view), `README.md` and
  `doc/opensvn.nvim.txt`: describe a toggle between current-line blame and
  off; remove "whole file" wording.

## Testing

- `tests/blame_spec.lua`: drop the full-mode cleanup branch; failure handling
  still returns to off.
- `tests/ui_smoke_spec.lua`: after applying current-line blame to buffers,
  one more `:SvnBlame` cycle turns everything off (no full-mode assertions).
