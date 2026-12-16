# Workbench Ignore Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Add an `I` shortcut in the workbench that offers exact / recursive / extension / custom ignore patterns and writes them to the parent directory's `svn:ignore` or `svn:global-ignores`.

**Architecture:** Extend `svn.ui.picker` with a list-only mode; add `svn.ui.ignore` (option list + `append_pattern` + prop read/append/write); map `I` in the workbench and refresh on success.

**Tech Stack:** Lua, Neovim 0.10 API, plenary test harness, real `svn` fixtures.

**Spec:** `docs/superpowers/specs/2026-12-08-opensvn-ignore-design.md`

---

### Task 1: Failing tests

**Files:**
- Create: `tests/ignore_spec.lua`
- Modify: `tests/picker_spec.lua` (append)

- [ ] **Step 1: Create `tests/ignore_spec.lua`**

```lua
local helpers = require "tests.helpers"
local session = require "svn.session"
local workbench = require "svn.ui.workbench"
local layout = require "svn.ui.layout"
local ignore = require "svn.ui.ignore"
local picker = require "svn.ui.picker"

describe("ignore.append_pattern", function()
  it("appends while preserving the newline style", function()
    assert.are.equal("a", ignore.append_pattern("", "a"))
    assert.are.equal("a\nb\n", ignore.append_pattern("a\n", "b"))
    assert.are.equal("a\nb", ignore.append_pattern("a", "b"))
  end)

  it("does not duplicate existing patterns", function()
    assert.are.equal("a\n", ignore.append_pattern("a\n", "a"))
    assert.are.equal("a\nb", ignore.append_pattern("a\nb", "a"))
  end)
end)

local function open_workbench(env)
  local done, sess = false, nil
  session.open(env.wc, function(_, s)
    sess = s
    done = true
  end)
  assert.is_true(helpers.wait_for(function() return done end))
  workbench.open_session(sess)
  local view = layout.valid "workbench"
  assert.is_truthy(view)
  assert.is_true(helpers.wait_for(function() return view.ctx and #view.ctx.line_items > 0 end))
  return view
end

local function select_entry(view, path)
  for i, it in ipairs(view.ctx.line_items) do
    if it.kind == "entry" and it.entry.path == path then
      vim.api.nvim_set_current_win(view.ctx.list_win)
      vim.api.nvim_win_set_cursor(view.ctx.list_win, { i, 0 })
      return true
    end
  end
  return false
end

local function picker_open()
  for _, b in ipairs(vim.api.nvim_list_bufs()) do
    if vim.api.nvim_buf_get_name(b):find("picker%-list") then return true end
  end
  return false
end

local function prop_value(env, prop)
  local res = helpers.sh({ "svn", "propget", prop, "." }, { cwd = env.wc, check = false })
  return res.code == 0 and vim.trim(res.stdout) or nil
end

describe("workbench ignore", function()
  if not helpers.has_svn() then
    pending "svn/svnadmin not available"
    return
  end

  after_each(function()
    if layout.valid "workbench" then layout.close_view "workbench" end
    vim.cmd "silent! tabonly"
    vim.cmd "silent! only"
  end)

  local function repo_with_unversioned(name)
    local env = helpers.create_repo()
    vim.fn.writefile({ "base" }, env.wc .. "/base.txt")
    helpers.sh({ "svn", "add", "base.txt" }, { cwd = env.wc })
    helpers.sh({ "svn", "commit", "-q", "-m", "r1" }, { cwd = env.wc })
    vim.fn.writefile({ "junk" }, env.wc .. "/" .. name)
    return env
  end

  it("adds the exact name to svn:ignore", function()
    local env = repo_with_unversioned "foo.log"
    local view = open_workbench(env)
    assert.is_true(select_entry(view, "foo.log"))
    vim.api.nvim_feedkeys("I", "x", false)
    assert.is_true(helpers.wait_for(function() return picker_open() end))
    vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes("<CR>", true, false, true), "x", false)
    assert.is_true(helpers.wait_for(function() return prop_value(env, "svn:ignore") == "foo.log" end))
  end)

  it("adds the exact name to svn:global-ignores", function()
    local env = repo_with_unversioned "bar.tmp"
    local view = open_workbench(env)
    assert.is_true(select_entry(view, "bar.tmp"))
    vim.api.nvim_feedkeys("I", "x", false)
    assert.is_true(helpers.wait_for(function() return picker_open() end))
    vim.api.nvim_feedkeys("j", "x", false)
    vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes("<CR>", true, false, true), "x", false)
    assert.is_true(helpers.wait_for(function() return prop_value(env, "svn:global-ignores") == "bar.tmp" end))
  end)

  it("adds an extension pattern", function()
    local env = repo_with_unversioned "baz.log"
    local view = open_workbench(env)
    assert.is_true(select_entry(view, "baz.log"))
    vim.api.nvim_feedkeys("I", "x", false)
    assert.is_true(helpers.wait_for(function() return picker_open() end))
    vim.api.nvim_feedkeys("jj", "x", false)
    vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes("<CR>", true, false, true), "x", false)
    assert.is_true(helpers.wait_for(function() return prop_value(env, "svn:ignore") == "*.log" end))
  end)

  it("writes a custom pattern", function()
    local env = repo_with_unversioned "qux.tmp"
    local view = open_workbench(env)
    assert.is_true(select_entry(view, "qux.tmp"))
    local orig = vim.ui.input
    vim.ui.input = function(_, cb) cb("*.tmp") end
    vim.api.nvim_feedkeys("I", "x", false)
    assert.is_true(helpers.wait_for(function() return picker_open() end))
    vim.api.nvim_feedkeys("jjj", "x", false)
    vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes("<CR>", true, false, true), "x", false)
    vim.ui.input = orig
    assert.is_true(helpers.wait_for(function() return prop_value(env, "svn:ignore") == "*.tmp" end))
  end)

  it("rejects versioned entries", function()
    local env = helpers.create_repo()
    vim.fn.writefile({ "a" }, env.wc .. "/a.txt")
    helpers.sh({ "svn", "add", "a.txt" }, { cwd = env.wc })
    helpers.sh({ "svn", "commit", "-q", "-m", "r1" }, { cwd = env.wc })
    vim.fn.writefile({ "changed" }, env.wc .. "/a.txt")
    local view = open_workbench(env)
    assert.is_true(select_entry(view, "a.txt"))
    local notes = {}
    local orig = vim.notify
    vim.notify = function(msg) table.insert(notes, tostring(msg)) end
    vim.api.nvim_feedkeys("I", "x", false)
    vim.notify = orig
    local found = false
    for _, n in ipairs(notes) do
      if n:find("Ignore applies to unversioned entries", 1, true) then found = true end
    end
    assert.is_true(found)
    assert.is_false(picker_open())
  end)
end)
```

- [ ] **Step 2: Append the list-only picker test**

In `tests/picker_spec.lua`, add:

```lua
  it("opens a single list without a preview pane", function()
    local chosen
    picker.open({ { label = "one" }, { label = "two" } }, { preview = false }, function(idx, item)
      chosen = { idx = idx, item = item }
    end)
    local found = {}
    for _, w in ipairs(vim.api.nvim_list_wins()) do
      local name = vim.api.nvim_buf_get_name(vim.api.nvim_win_get_buf(w))
      if name:find("picker%-list") then table.insert(found, name) end
    end
    assert.are.equal(1, #found)
    vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes("<CR>", true, false, true), "x", false)
    assert.is_truthy(chosen)
    assert.are.equal(1, chosen.idx)
  end)
```

- [ ] **Step 3: Run the new specs and verify they fail**

```bash
cd /Users/cuijieming/work/opensvn.nvim && PLENARY_PATH=$HOME/.local/share/nvim/lazy/plenary.nvim nvim --headless --noplugin -i NONE -u tests/minimal_init.lua -c "lua require('plenary.busted').run('tests/ignore_spec.lua')" -c "qa!"
```

Expected: FAIL — `module 'svn.ui.ignore' not found`.

```bash
cd /Users/cuijieming/work/opensvn.nvim && PLENARY_PATH=$HOME/.local/share/nvim/lazy/plenary.nvim nvim --headless --noplugin -i NONE -u tests/minimal_init.lua -c "lua require('plenary.busted').run('tests/picker_spec.lua')" -c "qa!"
```

Expected: the list-only picker test FAILS (preview opens a second window).

---

### Task 2: Picker list-only mode

**Files:**
- Modify: `lua/svn/ui/picker.lua`

- [ ] **Step 1: Branch layout on `opts.preview`**

Replace the sizing block with:

```lua
  local preview_enabled = opts.preview ~= false
  local columns, lines = vim.o.columns, vim.o.lines
  local side = preview_enabled and columns >= 100
  local list_width = math.min(math.max(max_label + 4, 40), columns - 8)
  local list_height, preview_width, preview_height, total_width, total_height
  if preview_enabled then
    preview_width = side and math.min(70, math.max(30, columns - list_width - 8)) or list_width
    local height = math.min(#items + 2, math.max(6, math.floor(lines * 0.5)), lines - 6)
    list_height = side and height or math.max(4, math.floor(height * 0.6))
    total_height = side and list_height or math.min(lines - 6, list_height + 4)
    preview_height = side and height or math.max(2, total_height - list_height - 2)
    total_width = side and (list_width + 2 + preview_width) or list_width
  else
    list_height = math.min(#items, math.max(6, math.floor(lines * 0.7)), lines - 6)
    total_width = list_width
    total_height = list_height
  end
  local row = math.max(0, math.min(math.floor((lines - total_height) / 2) - 1, lines - total_height - 4))
  local col = math.max(0, math.floor((columns - total_width) / 2))
```

Create the preview buffer only when enabled:

```lua
  local list_buf = render.scratch("picker-list", { filetype = "svnpicker" })
  render.set_buffer(list_buf, render.build_lines(labels))
  local preview_buf
  if preview_enabled then
    preview_buf = render.scratch("picker-preview", { readonly = true, filetype = "svnpicker" })
  end
```

`update_preview` returns early without a preview window:

```lua
  local function update_preview()
    if not (st.preview_win and vim.api.nvim_win_is_valid(st.preview_win)) then return end
    ...
```

Create the preview window inside `if preview_enabled then ... end`. Keymaps loop:

```lua
  local buffers = preview_enabled and { list_buf, preview_buf } or { list_buf }
  for _, buf in ipairs(buffers) do
    ...
```

- [ ] **Step 2: Run the picker spec**

```bash
cd /Users/cuijieming/work/opensvn.nvim && PLENARY_PATH=$HOME/.local/share/nvim/lazy/plenary.nvim nvim --headless --noplugin -i NONE -u tests/minimal_init.lua -c "lua require('plenary.busted').run('tests/picker_spec.lua')" -c "qa!"
```

Expected: PASS.

---

### Task 3: Ignore module and workbench key

**Files:**
- Create: `lua/svn/ui/ignore.lua`
- Modify: `lua/svn/ui/workbench.lua`

- [ ] **Step 1: Create `lua/svn/ui/ignore.lua`**

```lua
local picker = require "svn.ui.picker"
local actions = require "svn.actions"
local error_ui = require "svn.ui.error"

local M = {}

---Append a glob pattern to an svn ignore property value.
---@param existing string|nil
---@param pattern string
---@return string
function M.append_pattern(existing, pattern)
  local value = existing or ""
  if pattern == nil or pattern == "" then return value end
  if value == "" then return pattern end
  for _, line in ipairs(vim.split(value, "\n", { plain = true })) do
    if vim.trim(line) == pattern then return value end
  end
  if value:sub(-1) == "\n" then
    return value .. pattern .. "\n"
  end
  return value .. "\n" .. pattern
end

local function parent_of(entry)
  local local_path = entry.local_path or entry.path
  local parent = vim.fs.dirname(local_path)
  if parent == nil or parent == "" then parent = "." end
  return parent
end

local function apply(entry, parent, prop, pattern, on_done)
  local owner = entry.owner
  actions.prop_list(owner, parent, function(res, props)
    if res.code ~= 0 or not props then
      error_ui.show(res, "Unable to read properties")
      return
    end
    local existing = ""
    for _, p in ipairs(props) do
      if p.name == prop then existing = p.value end
    end
    local value = M.append_pattern(existing, pattern)
    if value == existing then
      vim.notify(("Pattern already ignored: %s (%s)"):format(pattern, prop), vim.log.levels.INFO, { title = "opensvn" })
      return
    end
    actions.prop_set(owner, parent, prop, value, function(setres)
      if setres.code ~= 0 then
        error_ui.show(setres, "svn propset failed")
        return
      end
      vim.notify(('Added "%s" to %s on %s'):format(pattern, prop, parent), vim.log.levels.INFO, { title = "opensvn" })
      if on_done then on_done() end
    end)
  end)
end

---Open the ignore quick list for an unversioned workbench entry.
---@param entry table world entry (owner/local_path required)
---@param on_done fun()|nil
function M.open(entry, on_done)
  if not entry or entry.item ~= "unversioned" then
    vim.notify("Ignore applies to unversioned entries", vim.log.levels.WARN, { title = "opensvn" })
    return
  end
  if not entry.owner then
    vim.notify("Ignore needs the owning working copy", vim.log.levels.ERROR, { title = "opensvn" })
    return
  end
  local parent = parent_of(entry)
  local name = vim.fs.basename(entry.local_path or entry.path)
  local ext = name:match("%.([^%.%s]+)$")
  local items = {
    { label = ("svn:ignore          %s   (this directory)"):format(name), prop = "svn:ignore", pattern = name },
    { label = ("svn:global-ignores  %s   (recursive)"):format(name), prop = "svn:global-ignores", pattern = name },
  }
  if ext then
    table.insert(items, { label = ("svn:ignore          *.%s   (extension)"):format(ext), prop = "svn:ignore", pattern = "*." .. ext })
  end
  table.insert(items, { label = "Custom pattern…", custom = true })
  picker.open(items, { title = ("Ignore %s"):format(name), preview = false }, function(_, item)
    if not item then return end
    if item.custom then
      vim.ui.input({ prompt = ("Ignore pattern for %s: "):format(parent) }, function(input)
        if input == nil then return end
        local pattern = vim.trim(input)
        if pattern == "" then return end
        apply(entry, parent, "svn:ignore", pattern, on_done)
      end)
      return
    end
    apply(entry, parent, item.prop, item.pattern, on_done)
  end)
end

return M
```

- [ ] **Step 2: Map `I` in the workbench**

Next to the `p` keymap in `lua/svn/ui/workbench.lua`:

```lua
  map("I", function()
    local item = current_item(ctx)
    if item and item.entry then
      require("svn.ui.ignore").open(item.entry, function() refresh(ctx) end)
    end
  end, "Ignore entry")
```

- [ ] **Step 3: Run the ignore spec**

```bash
cd /Users/cuijieming/work/opensvn.nvim && PLENARY_PATH=$HOME/.local/share/nvim/lazy/plenary.nvim nvim --headless --noplugin -i NONE -u tests/minimal_init.lua -c "lua require('plenary.busted').run('tests/ignore_spec.lua')" -c "qa!"
```

Expected: PASS.

- [ ] **Step 4: Commit**

```bash
cd /Users/cuijieming/work/opensvn.nvim
git add lua/svn/ui/picker.lua lua/svn/ui/ignore.lua lua/svn/ui/workbench.lua tests/ignore_spec.lua tests/picker_spec.lua
git commit -m "feat(workbench): ignore entries with I (exact/recursive/extension/custom)"
```

---

### Task 4: Docs and full verification

**Files:**
- Modify: `lua/svn/ui/help.lua`
- Modify: `README.md`
- Modify: `doc/opensvn.nvim.txt`

- [ ] **Step 1: Help tables**

In the workbench help table, add after the `p`/`S` lines:

```lua
    "I        ignore entry (exact / recursive / extension / custom)",
```

In the all-help Workbench block add:

```lua
    "  I        ignore entry (exact/recursive/extension/custom)",
```

- [ ] **Step 2: README**

Workbench keys table:

```markdown
| `I` | Ignore the current unversioned entry (exact name, recursive, extension or custom pattern) |
```

Features Workbench bullet: append "`I` writes a chosen ignore pattern to the parent directory (`svn:ignore` or `svn:global-ignores`)."

- [ ] **Step 3: vimdoc**

Workbench key list after the `p` line:

```text
  I          ignore the current unversioned entry (exact / recursive /
             extension / custom pattern)
```

- [ ] **Step 4: Full suite**

```bash
cd /Users/cuijieming/work/opensvn.nvim && make test > /tmp/opensvn-test.log 2>&1; echo "exit=$?"; grep -E "Failed :|Errors :" /tmp/opensvn-test.log | sed 's/\x1b\[[0-9;]*m//g' | sort | uniq -c
```

Expected: `exit=0`, all counts `0`.

- [ ] **Step 5: Commit docs**

```bash
cd /Users/cuijieming/work/opensvn.nvim
git add lua/svn/ui/help.lua README.md doc/opensvn.nvim.txt
git commit -m "docs: workbench ignore shortcut"
```
