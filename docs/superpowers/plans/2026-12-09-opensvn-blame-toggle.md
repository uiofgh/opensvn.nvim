# Two-State Blame Toggle Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Remove the whole-file blame mode so `:SvnBlame` toggles only between current-line blame and off.

**Architecture:** Strip the `"full"` mode and `render_full` from `svn.ui.blame`; `cycle` becomes off ↔ current. Docs and tests updated.

**Tech Stack:** Lua, plenary test harness.

**Spec:** `docs/superpowers/specs/2026-12-09-opensvn-blame-toggle-design.md`

---

### Task 1: Update tests to the two-state behavior

**Files:**
- Modify: `tests/blame_spec.lua`
- Modify: `tests/ui_smoke_spec.lua`

- [ ] **Step 1: Update `tests/blame_spec.lua`**

Replace:

```lua
    if blame.global_mode == "current" then
      blame.cycle(buf)
    end
    if blame.global_mode == "full" then
      blame.cycle(buf)
    end
    assert.are.equal("off", blame.global_mode)
```

with:

```lua
    if blame.global_mode == "current" then
      blame.cycle(buf)
    end
    assert.are.equal("off", blame.global_mode)
```

- [ ] **Step 2: Update `tests/ui_smoke_spec.lua`**

Replace the full-mode section:

```lua
    vim.cmd("edit " .. vim.fn.fnameescape(env.wc .. "/a.txt"))
    blame.cycle()
    assert.are.equal("full", blame.global_mode)
    vim.cmd("edit " .. vim.fn.fnameescape(env.wc .. "/b.txt"))
    local full = helpers.wait_for(function()
      local st = blame.state(buf_b)
      return st and st.mode == "full" and st.rendered_mode == "full"
    end)
    assert.is_true(full)
    blame.cycle()
    assert.are.equal("off", blame.global_mode)
```

with:

```lua
    vim.cmd("edit " .. vim.fn.fnameescape(env.wc .. "/a.txt"))
    blame.cycle()
    assert.are.equal("off", blame.global_mode)
```

- [ ] **Step 3: Run the specs to verify they fail**

```bash
cd /Users/cuijieming/work/opensvn.nvim && PLENARY_PATH=$HOME/.local/share/nvim/lazy/plenary.nvim nvim --headless --noplugin -i NONE -u tests/minimal_init.lua -c "lua require('plenary.busted').run('tests/ui_smoke_spec.lua')" -c "qa!"
```

Expected: FAIL — the second cycle still produces `full` instead of `off`.

---

### Task 2: Implement the toggle

**Files:**
- Modify: `lua/svn/ui/blame.lua`

- [ ] **Step 1: Delete `render_full`**

Remove the whole `local function render_full(st) ... end` block (from
`local function render_full(st)` to its closing `end`).

- [ ] **Step 2: Remove full branches**

- In `clear_marks`, delete `st.rendered_mode = nil`.
- In `render_current`, delete `st.rendered_mode = "current"` at the end.
- In `fetch_messages`'s `on_exit`, replace:

```lua
      if st.mode == "current" then
        render_current(st)
      elseif st.mode == "full" then
        render_full(st)
      end
```

with:

```lua
      if st.mode == "current" then render_current(st) end
```

- In `fetch`, delete the `if st.mode == "full" then render_full(st) end`
  line and replace the success branch with:

```lua
      st.failed = false
      st.manual = false
      st.lines = lines
      st.messages = {}
      if st.mode == "current" then render_current(st) end
      fetch_messages(st)
```

- In `state_for`'s `BufWritePost` callback (in `setup_autocmds`), delete
  `st.rendered_mode = nil`.
- In `apply_buffer`, replace the rendering block with:

```lua
  if st.lines then
    render_current(st)
  else
    fetch(st)
  end
```

- In `line_commit`, replace:

```lua
      if st.mode == "current" then
        render_current(st)
      elseif st.mode == "full" then
        render_full(st)
      end
```

with:

```lua
      if st.mode == "current" then render_current(st) end
```

- [ ] **Step 3: Make `cycle` a two-state toggle**

Replace:

```lua
  elseif M.global_mode == "current" then
    M.global_mode = "full"
    notify "Blame: whole file (all file buffers)"
    apply_open_windows("full", buf, false)
  else
```

with:

```lua
  else
```

(the existing `else` branch already sets off and disables every state).

- [ ] **Step 4: Run the blame and smoke specs**

```bash
cd /Users/cuijieming/work/opensvn.nvim && PLENARY_PATH=$HOME/.local/share/nvim/lazy/plenary.nvim nvim --headless --noplugin -i NONE -u tests/minimal_init.lua -c "lua require('plenary.busted').run('tests/blame_spec.lua')" -c "qa!" && PLENARY_PATH=$HOME/.local/share/nvim/lazy/plenary.nvim nvim --headless --noplugin -i NONE -u tests/minimal_init.lua -c "lua require('plenary.busted').run('tests/ui_smoke_spec.lua')" -c "qa!"
```

Expected: PASS.

- [ ] **Step 5: Commit**

```bash
cd /Users/cuijieming/work/opensvn.nvim
git add lua/svn/ui/blame.lua tests/blame_spec.lua tests/ui_smoke_spec.lua
git commit -m "feat(blame): toggle current-line blame off/on only"
```

---

### Task 3: Docs and full verification

**Files:**
- Modify: `lua/svn/ui/help.lua`
- Modify: `README.md`
- Modify: `doc/opensvn.nvim.txt`

- [ ] **Step 1: Help tables**

Replace:

```lua
    ":SvnBlame       cycle off → current line → whole file (global)",
```

with:

```lua
    ":SvnBlame       toggle current-line blame off/on (global)",
```

Replace:

```lua
    "  :SvnBlame               cycle blame: off → current line → whole file",
```

with:

```lua
    "  :SvnBlame               toggle blame: off ↔ current line",
```

Replace:

```lua
    "  :SvnBlame  off → current line → whole file annotations",
```

with:

```lua
    "  :SvnBlame  toggle current-line blame off/on",
```

- [ ] **Step 2: README**

Replace the feature bullet:

```markdown
- **Blame** (`:SvnBlame`): toggle current-line blame virtual text (`author · date · revision · log excerpt`); `gB` opens the blamed revision.
```

Replace the command table row:

```markdown
| `:SvnBlame` | Toggle current-line blame off/on |
```

Replace the paragraph:

```markdown
- `:SvnBlame` toggles current-line blame **globally**: once enabled, entering any file buffer inside an SVN working copy applies the active mode automatically. Buffers outside a working copy are skipped silently.
```

- [ ] **Step 3: vimdoc**

Replace:

```text
:SvnBlame               Cycle blame mode: off -> current line -> whole file.
```

with:

```text
:SvnBlame               Toggle current-line blame off/on.
```

Replace:

```text
`:SvnBlame` cycles off -> current line -> whole file. The mode is global:
```

with:

```text
`:SvnBlame` toggles current-line blame off/on. The mode is global:
```

- [ ] **Step 4: Full suite and commit**

```bash
cd /Users/cuijieming/work/opensvn.nvim && make test > /tmp/opensvn-test.log 2>&1; echo "exit=$?"; grep -E "Failed :|Errors :" /tmp/opensvn-test.log | sed 's/\x1b\[[0-9;]*m//g' | sort | uniq -c
git add lua/svn/ui/help.lua README.md doc/opensvn.nvim.txt
git commit -m "docs: two-state blame toggle"
```
