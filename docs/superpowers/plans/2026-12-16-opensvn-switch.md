# opensvn switch Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Add `svn switch` with branch picker, workbench/repository-browser entry points.

**Architecture:** `actions.switch` wraps `svn switch`; a new `svn.ui.switch` module discovers standard branches (`trunk`, `branches/*`, `tags/*`, `dev/*`), shows a picker/confirmation and streams the switch result; command, workbench `W` and repo browser `s` share it.

**Tech Stack:** Lua, Neovim 0.10+, `svn` CLI, plenary busted tests.

---

### Task 1: `actions.switch`

**Files:**
- Modify: `lua/svn/actions.lua`
- Test: `tests/switch_spec.lua` (create)

- [ ] Add `actions.switch(session, url, opts, cb)` running `svn switch --accept postpone -- <url>` with `session:run_mutation`, streaming output via `opts.on_output`, setting `res.output`, invalidating WC on success and resetting remote state.
- [ ] Test with a temporary repository checked out from `trunk`, switching to `branches/feature` and asserting the working-copy URL changes and file content matches the branch.

### Task 2: `svn.ui.switch`

**Files:**
- Create: `lua/svn/ui/switch.lua`

- [ ] `M.list_branches(session, cb)` lists `session.repo_root`, finds `/trunk`, lists `branches`, `tags`, `dev` directories and returns ordered candidates `{ path, url, label }` with `  (current)` for `session.url`.
- [ ] `M.pick(session, cb)` opens `svn.ui.picker` (`preview = false`, title `Switch working copy`); ignores current branch; notifies `No branches found` on empty.
- [ ] `M.request(session, url)` confirms with `dialog.confirm` (`Switch working copy?`, `<current> → <target>`, `Switch`) then calls `M.run`.
- [ ] `M.run(session, url)` streams `svn switch` output in `output_ui.open "svn switch"`, handles failures with `error_ui.show`, on success calls `session:refresh`, reports conflicts/`Switched to <url> · rN`, runs `checktime`, refreshes open workbench, and auto-closes output unless `update.keep_output`.
- [ ] `M.prompt(session)` = `M.pick(session, function(item) M.request(session, item.url) end)`.

### Task 3: Entry points

**Files:**
- Modify: `plugin/opensvn.lua` (`:SvnSwitch [url]`, `<Plug>(svn-switch)`)
- Modify: `lua/svn/ui/workbench.lua` (key `W` -> `switch.prompt(ctx.session)`)
- Modify: `lua/svn/ui/repo.lua` (key `s` -> selected dir via `switch.request(ctx.session, entry.url)`, guard no session/file)
- Modify: `lua/svn/ui/help.lua`

- [ ] Add command: resolve session from current path; empty arg -> `prompt`, URL arg -> `request`.
- [ ] Add workbench/repo keymaps and help text.
- [ ] Integration tests in `tests/switch_spec.lua`: workbench `W`, repo browser `s`, no-session and file-selection notifications, confirmation cancel.

### Task 4: Docs and verification

**Files:**
- Modify: `README.md`, `doc/opensvn.nvim.txt`

- [ ] Document `:SvnSwitch`, `<Plug>(svn-switch)`, workbench `W`, repo `s`, branch list sources; remove switch from limitations.
- [ ] Run `make test`; ensure all tests pass.
