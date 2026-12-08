# opensvn: SVN property viewer/editor

Date: 2026-12-08
Status: approved
Project: /Users/cuijieming/work/opensvn.nvim

## Goal

Provide a dedicated SVN property viewer/editor and surface property
modifications in the workbench. Today props are only visible as a `P` badge
and a property diff; there is no way to list all properties of a path or to
set/delete them.

## Properties view (tab)

- Open with:
  - `:SvnProps [path]` (no argument: current file or cwd),
  - `p` on the current workbench entry,
  - `<CR>` on a row in the new workbench **Property changes** section.
- Layout: property list on top (name + first value line), read-only value
  panel below (full value, multi-line, wrapped). Header line shows the
  display path (`~`-abbreviated) and the WC root.
- Keys:
  - List: `<CR>`/`e` edit the selected value; `a` add property (name
    prompt); `x` delete property (confirm); `r` reload; `q` close;
    `Tab`/`<S-Tab>` cycle panes; `?` help.
  - Value panel (read-only): `e`/`<CR>` edit selected value; `q` close.
  - Editing: value buffer becomes modifiable; `<C-s>` applies
    (`svn propset -F`), `q`/`<Esc>` cancels (confirm when modified).
- Apply/delete refreshes the workbench, reloads the property list and
  returns the value panel to read-only.
- Values round-trip byte-exactly: write the value file without appending a
  trailing newline (`writefile(..., "b")`), because `svn propset -F` keeps
  file bytes as-is.
- Errors (unversioned target, svn failure) use the existing error UI.

## Workbench display

- New foldable section **Property changes (N)** listing every entry whose
  `props` status is `modified` (entries that also have content changes stay
  in Modified too; the duplication is intentional). Rows render as
  `P  path` and are informational (not selectable). `<CR>` opens the
  properties view.
- `p` opens the properties view for the current entry in any section.
- `za/zc/zo/zM/zR` include the new section.
- Nested-world entries route through `entry.owner` + `entry.local_path`.

## Command and internals

- `:SvnProps [path]` resolves the owning working copy like `:SvnLog`
  (`svn.session.open`), computes the WC-relative path and opens the view.
- `svn.actions` gains pure runtime helpers:
  - `prop_list(session, path, cb)` → `svn proplist -v --xml`,
  - `prop_set(session, path, name, value, cb)` → `svn propset -F`,
  - `prop_delete(session, path, name, cb)` → `svn propdel`.
- New pure parser `svn/model/props.lua` (properties/target/property with
  multiline values, sorted by name).
- Help tables (`properties` view + all-help), README and vimdoc updated.

## Testing

- `props.parse` model test (multiline and empty values, ordering).
- `prop_set`/`prop_list`/`prop_delete` integration test on a real WC,
  asserting exact multi-line value round-trip.
- Properties view integration: open, edit value with `<C-s>`, verify with
  `svn propget`; add (stubbed name prompt) and delete (stubbed confirm).
- `workbench.build_list` renders the Property changes section with `P` rows
  and `kind = "prop"` items.
- `:SvnProps` registered in commands tests.
