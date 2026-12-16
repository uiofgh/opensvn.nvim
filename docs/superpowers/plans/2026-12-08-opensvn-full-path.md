# Full-Path Labels Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Show the current `~`-abbreviated full path in the workbench header and the log scope label (list header and winbar).

**Architecture:** Two label builders change in place: the workbench `build_list` header line and log's `scope_label`. Both use `vim.fn.fnamemodify(path, ":~")`; the workbench header is truncated with the existing `render.truncate_middle` so the trailing revision survives.

**Tech Stack:** Lua, Neovim 0.10 API, plenary test harness.

**Spec:** `docs/superpowers/specs/2026-12-08-opensvn-full-path-design.md`

---

### Task 1: Failing tests

**Files:**
- Modify: `tests/log_view_spec.lua:245-251`
- Modify: `tests/external_spec.lua:56`
- Modify: `tests/workbench_spec.lua` (inside `describe("workbench.build_list", ...)`)

- [ ] **Step 1: Update `tests/log_view_spec.lua`**

Replace the whole `log_view.scope_label` describe block with:

```lua
describe("log_view.scope_label", function()
  it("labels file, directory and working-copy scopes", function()
    assert.are.equal("WC /x/wc", logview.scope_label { scope = "wc", session = { root = "/x/wc" } })
    assert.are.equal("file /x/a.c", logview.scope_label { scope = "file", path_kind = "file", file_path = "/x/a.c" })
    assert.are.equal("dir /x/trunk/common", logview.scope_label { scope = "file", path_kind = "dir", file_path = "/x/trunk/common" })
  end)

  it("abbreviates the home directory", function()
    local home = vim.fn.expand "~"
    assert.are.equal("WC ~/wc", logview.scope_label { scope = "wc", session = { root = home .. "/wc" } })
    assert.are.equal("file ~/wc/a.c", logview.scope_label { scope = "file", path_kind = "file", file_path = home .. "/wc/a.c" })
  end)
end)
```

- [ ] **Step 2: Update `tests/external_spec.lua`**

Replace:

```lua
    assert.are.equal("dir common", require("svn.ui.log").scope_label(ctx))
```

with:

```lua
    assert.are.equal("dir " .. vim.fn.fnamemodify(external_dir, ":~"), require("svn.ui.log").scope_label(ctx))
```

- [ ] **Step 3: Update `tests/workbench_spec.lua`**

In the first `build_list` test, after `assert.are.equal("WC ", built.lines[1]:sub(1, 3))`, add:

```lua
    assert.is_truthy(built.lines[1]:find("WC /wc  r10", 1, true))
```

Then add this new test immediately after the existing `it("truncates paths to the current list width", ...)` block:

```lua
  it("keeps the revision when the header is truncated", function()
    local sess = { root = "/very/long/working/copy/path/that/exceeds/the/list/width/project", revision = 42 }
    local built = workbench.build_list(sess, {}, { selected = {}, collapsed = {} }, 40)
    local header = built.lines[1]
    assert.is_truthy(header:find("r42", 1, true))
    assert.is_truthy(header:find("…", 1, true))
    assert.is_true(vim.fn.strdisplaywidth(header) <= 40)
  end)
```

- [ ] **Step 4: Run the specs and verify they fail**

```bash
cd /Users/cuijieming/work/opensvn.nvim && PLENARY_PATH=$HOME/.local/share/nvim/lazy/plenary.nvim nvim --headless --noplugin -i NONE -u tests/minimal_init.lua \
  -c "lua require('plenary.busted').run('tests/log_view_spec.lua')" -c "qa!"
```

Expected: FAIL — labels still return basenames / `WC`.

```bash
cd /Users/cuijieming/work/opensvn.nvim && PLENARY_PATH=$HOME/.local/share/nvim/lazy/plenary.nvim nvim --headless --noplugin -i NONE -u tests/minimal_init.lua \
  -c "lua require('plenary.busted').run('tests/workbench_spec.lua')" -c "qa!"
```

Expected: the new header test and the added assertion FAIL; other tests pass.

---

### Task 2: Implement the labels

**Files:**
- Modify: `lua/svn/ui/workbench.lua:53-54`
- Modify: `lua/svn/ui/log.lua:135-139`

- [ ] **Step 1: Update the workbench header**

Replace:

```lua
  local remote = session.remote_count and session.remote_count > 0 and ("  ↑" .. session.remote_count) or ""
  table.insert(lines, ("WC %s  r%d%s"):format(vim.fn.fnamemodify(session.root, ":t"), session.revision or 0, remote))
```

with:

```lua
  local remote = session.remote_count and session.remote_count > 0 and ("  ↑" .. session.remote_count) or ""
  local root = vim.fn.fnamemodify(session.root, ":~")
  table.insert(lines, render.truncate_middle(("WC %s  r%d%s"):format(root, session.revision or 0, remote), width))
```

- [ ] **Step 2: Update the log scope label**

Replace `M.scope_label`:

```lua
function M.scope_label(ctx)
  if ctx.scope == "wc" then return "WC" end
  local kind = ctx.path_kind == "dir" and "dir" or "file"
  return kind .. " " .. vim.fn.fnamemodify(ctx.file_path or "?", ":t")
end
```

with:

```lua
function M.scope_label(ctx)
  if ctx.scope == "wc" then
    return "WC " .. vim.fn.fnamemodify(ctx.session.root, ":~")
  end
  local kind = ctx.path_kind == "dir" and "dir" or "file"
  return kind .. " " .. vim.fn.fnamemodify(ctx.file_path or "?", ":~")
end
```

- [ ] **Step 3: Run the affected specs and verify they pass**

```bash
cd /Users/cuijieming/work/opensvn.nvim && PLENARY_PATH=$HOME/.local/share/nvim/lazy/plenary.nvim nvim --headless --noplugin -i NONE -u tests/minimal_init.lua \
  -c "lua require('plenary.busted').run('tests/log_view_spec.lua')" -c "qa!"
```

Expected: PASS.

```bash
cd /Users/cuijieming/work/opensvn.nvim && PLENARY_PATH=$HOME/.local/share/nvim/lazy/plenary.nvim nvim --headless --noplugin -i NONE -u tests/minimal_init.lua \
  -c "lua require('plenary.busted').run('tests/workbench_spec.lua')" -c "qa!"
```

Expected: PASS (15 tests).

- [ ] **Step 4: Commit**

```bash
cd /Users/cuijieming/work/opensvn.nvim
git add lua/svn/ui/workbench.lua lua/svn/ui/log.lua tests/log_view_spec.lua tests/external_spec.lua tests/workbench_spec.lua
git commit -m "feat(ui): show tilde-abbreviated full paths in workbench and log"
```

---

### Task 3: Full verification

**Files:**
- No changes (verification only)

- [ ] **Step 1: Run the full test suite**

```bash
cd /Users/cuijieming/work/opensvn.nvim && make test > /tmp/opensvn-test.log 2>&1; echo "exit=$?"; grep -E "Failed :|Errors :" /tmp/opensvn-test.log | sed 's/\x1b\[[0-9;]*m//g' | sort | uniq -c
```

Expected: `exit=0` and every failure/error count line is `0`.

- [ ] **Step 2: Confirm the tree is clean**

```bash
cd /Users/cuijieming/work/opensvn.nvim
git status --short
git log --oneline -2
```

Expected: clean tree; the feature commit on top (the spec and this plan live in `~/.config/nvim`).
