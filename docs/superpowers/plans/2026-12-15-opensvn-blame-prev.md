# Blame Previous Version Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** `:SvnBlamePrev` opens a read-only view of the file at revision rN-1 for the cursor line's blame revision rN, with current-line blame annotations, a history stack to keep walking back, and `<BS>` to return to newer versions.

**Architecture:** New `lua/svn/ui/blame_prev.lua` owns a singleton "blame-prev" tab (scratch buffer, rendering, history, async svn calls). `lua/svn/ui/blame.lua` exports two shared helpers (`fetch_messages`, `annotation_width`) and lets `line_commit` work inside the view. Commands and Plug mappings live in `plugin/opensvn.lua` and `lua/svn/init.lua`; docs in `help.lua`, `README.md`, `doc/opensvn.nvim.txt`.

**Tech Stack:** Lua, Neovim 0.10+ API, `vim.diff`, plenary test harness, real `svn`/`svnadmin` fixtures.

**Spec:** `docs/superpowers/specs/2026-12-15-opensvn-blame-prev-design.md`

**Note:** `stylua` is not installed in this environment — match the surrounding style (2-space indent, `call_parentheses = "None"`, `collapse_simple_statement = "Always"`). Do not run `make fmt`.

---

### Task 1: Line mapping (`blame_prev.map_line`) with unit tests

**Files:**
- Create: `tests/blame_prev_spec.lua`
- Create: `lua/svn/ui/blame_prev.lua`

- [ ] **Step 1: Write the failing unit tests**

Create `tests/blame_prev_spec.lua`:

```lua
local blame_prev = require "svn.ui.blame_prev"

describe("blame_prev.map_line", function()
  it("maps unchanged rows with delta shifts", function()
    assert.are.equal(2, blame_prev.map_line({ "alpha" }, { "zero", "alpha" }, 1))
    assert.are.equal(3, blame_prev.map_line({ "a", "b", "c" }, { "x", "a", "b", "c" }, 2))
  end)

  it("maps rows inside a replacement block to the block start", function()
    assert.are.equal(2, blame_prev.map_line({ "a", "b", "c" }, { "a", "B", "c" }, 2))
    assert.are.equal(2, blame_prev.map_line({ "a", "b1", "b2", "c" }, { "a", "B", "c" }, 3))
  end)

  it("maps rows inside a deleted block to the surrounding line", function()
    assert.are.equal(1, blame_prev.map_line({ "a", "b", "c" }, { "a", "c" }, 2))
    assert.are.equal(2, blame_prev.map_line({ "a", "b", "c" }, { "a", "c" }, 3))
  end)

  it("clamps out-of-range rows and empty sides", function()
    assert.are.equal(1, blame_prev.map_line({}, { "a" }, 1))
    assert.are.equal(1, blame_prev.map_line({ "a" }, {}, 1))
    assert.are.equal(1, blame_prev.map_line({ "a", "b" }, { "x" }, 99))
  end)
end)
```

- [ ] **Step 2: Run the spec to verify it fails**

```bash
cd /Users/cuijieming/work/opensvn.nvim && PLENARY_PATH=$HOME/.local/share/nvim/lazy/plenary.nvim nvim --headless --noplugin -i NONE -u tests/minimal_init.lua -c "lua require('plenary.busted').run('tests/blame_prev_spec.lua')" -c "qa!"
```

Expected: FAIL — module `svn.ui.blame_prev` not found.

- [ ] **Step 3: Create the module with `map_line`**

Create `lua/svn/ui/blame_prev.lua`:

```lua
local M = {}

---Map a 1-based line in `from_lines` to the corresponding line in `to_lines`.
---@param from_lines string[]
---@param to_lines string[]
---@param row integer
---@return integer
function M.map_line(from_lines, to_lines, row)
  local n_from, n_to = #from_lines, #to_lines
  if n_from == 0 or n_to == 0 then return 1 end
  row = math.max(1, math.min(row or 1, n_from))
  local hunks = vim.diff(table.concat(from_lines, "\n"), table.concat(to_lines, "\n"), { result_type = "indices" })
  local delta = 0
  for _, h in ipairs(hunks) do
    local start_a, count_a, start_b, count_b = h[1], h[2], h[3], h[4]
    if row < start_a then break end
    if count_a > 0 and row < start_a + count_a then
      return math.max(1, math.min(start_b, n_to))
    end
    delta = delta + (count_b - count_a)
  end
  return math.max(1, math.min(row + delta, n_to))
end

return M
```

- [ ] **Step 4: Run the spec to verify it passes**

```bash
cd /Users/cuijieming/work/opensvn.nvim && PLENARY_PATH=$HOME/.local/share/nvim/lazy/plenary.nvim nvim --headless --noplugin -i NONE -u tests/minimal_init.lua -c "lua require('plenary.busted').run('tests/blame_prev_spec.lua')" -c "qa!"
```

Expected: PASS — 4 passing.

- [ ] **Step 5: Commit**

```bash
cd /Users/cuijieming/work/opensvn.nvim
git add lua/svn/ui/blame_prev.lua tests/blame_prev_spec.lua
git commit -m "feat(blame): map lines between revisions"
```

---

### Task 2: Shared helpers in `svn.ui.blame`

**Files:**
- Modify: `lua/svn/ui/blame.lua`

- [ ] **Step 1: Export `M.annotation_width` and reuse it in `available_width`**

Replace:

```lua
local function available_width(st)
  local width = st.opts.max_width or 60
  local win = vim.fn.bufwinid(st.buf)
  if win ~= -1 then
    width = math.min(width, math.max(20, vim.api.nvim_win_get_width(win) - 8))
  end
  return width
end
```

with:

```lua
function M.annotation_width(buf, opts)
  opts = opts or config.get().blame
  local width = opts.max_width or 60
  local win = vim.fn.bufwinid(buf)
  if win ~= -1 then
    width = math.min(width, math.max(20, vim.api.nvim_win_get_width(win) - 8))
  end
  return width
end

local function available_width(st)
  return M.annotation_width(st.buf, st.opts)
end
```

- [ ] **Step 2: Export `M.fetch_messages` and rewrite the local wrapper**

Replace the whole local `fetch_messages(st)` function:

```lua
local function fetch_messages(st)
  local seen, list = {}, {}
  for _, line in pairs(st.lines or {}) do
    if line.revision and not seen[line.revision] then
      seen[line.revision] = true
      table.insert(list, line.revision)
    end
  end
  if #list == 0 then return end
  table.sort(list)
  local file = vim.api.nvim_buf_get_name(st.buf)
  local args = { "log", "--xml" }
  for _, rev in ipairs(list) do
    table.insert(args, "-r")
    table.insert(args, tostring(rev))
  end
  table.insert(args, "--")
  table.insert(args, file)
  local gen = st.gen
  cli.run(args, {
    cwd = vim.fs.dirname(file),
    on_exit = function(res)
      if gen ~= st.gen then return end
      if res.code ~= 0 then return end
      local ok, entries = pcall(log_model.parse, res.stdout)
      if not ok then return end
      for _, entry in ipairs(entries) do
        st.messages[entry.revision] = entry.message
      end
      if st.mode == "current" then render_current(st) end
    end,
  })
end
```

with:

```lua
function M.fetch_messages(file, revisions, cb)
  local unique = {}
  for _, rev in ipairs(revisions or {}) do
    if rev then unique[rev] = true end
  end
  local list = {}
  for rev in pairs(unique) do
    table.insert(list, rev)
  end
  table.sort(list)
  if #list == 0 then
    if cb then cb {} end
    return
  end
  local args = { "log", "--xml" }
  for _, rev in ipairs(list) do
    table.insert(args, "-r")
    table.insert(args, tostring(rev))
  end
  table.insert(args, "--")
  table.insert(args, file)
  cli.run(args, {
    cwd = vim.fs.dirname(file),
    on_exit = function(res)
      if res.code ~= 0 then return end
      local ok, entries = pcall(log_model.parse, res.stdout)
      if not ok then return end
      local messages = {}
      for _, entry in ipairs(entries) do
        messages[entry.revision] = entry.message
      end
      if cb then cb(messages) end
    end,
  })
end

local function fetch_messages(st)
  local list = {}
  for _, line in pairs(st.lines or {}) do
    if line.revision then table.insert(list, line.revision) end
  end
  if #list == 0 then return end
  local file = vim.api.nvim_buf_get_name(st.buf)
  local gen = st.gen
  M.fetch_messages(file, list, function(messages)
    if gen ~= st.gen then return end
    for rev, msg in pairs(messages) do
      st.messages[rev] = msg
    end
    if st.mode == "current" then render_current(st) end
  end)
end
```

- [ ] **Step 3: Run the existing blame and smoke specs**

```bash
cd /Users/cuijieming/work/opensvn.nvim && PLENARY_PATH=$HOME/.local/share/nvim/lazy/plenary.nvim nvim --headless --noplugin -i NONE -u tests/minimal_init.lua -c "lua require('plenary.busted').run('tests/blame_spec.lua')" -c "qa!" && PLENARY_PATH=$HOME/.local/share/nvim/lazy/plenary.nvim nvim --headless --noplugin -i NONE -u tests/minimal_init.lua -c "lua require('plenary.busted').run('tests/ui_smoke_spec.lua')" -c "qa!"
```

Expected: PASS.

- [ ] **Step 4: Commit**

```bash
cd /Users/cuijieming/work/opensvn.nvim
git add lua/svn/ui/blame.lua
git commit -m "refactor(blame): share message fetch and annotation width helpers"
```

---

### Task 3: Previous-version view, rendering, guards, history

**Files:**
- Modify: `lua/svn/ui/blame_prev.lua`
- Modify: `lua/svn/config.lua`
- Modify: `tests/blame_prev_spec.lua`

- [ ] **Step 1: Append the integration tests**

Update the requires at the top of `tests/blame_prev_spec.lua` to:

```lua
local blame_prev = require "svn.ui.blame_prev"
local helpers = require "tests.helpers"
local layout = require "svn.ui.layout"
```

and append after the `map_line` describe block:

```lua
describe("blame_prev view", function()
  if not helpers.has_svn() then
    pending "svn/svnadmin not available"
    return
  end

  local env

  before_each(function()
    env = helpers.create_repo()
    vim.fn.writefile({ "alpha", "beta", "gamma" }, env.wc .. "/a.txt")
    helpers.sh({ "svn", "add", "a.txt" }, { cwd = env.wc })
    helpers.sh({ "svn", "commit", "-q", "-m", "r1 add a" }, { cwd = env.wc })
    vim.fn.writefile({ "alpha", "beta v2", "gamma" }, env.wc .. "/a.txt")
    helpers.sh({ "svn", "commit", "-q", "-m", "r2 change beta" }, { cwd = env.wc })
    vim.fn.writefile({ "top", "alpha", "beta v2", "gamma v3" }, env.wc .. "/a.txt")
    helpers.sh({ "svn", "commit", "-q", "-m", "r3 insert top and change gamma" }, { cwd = env.wc })
  end)

  after_each(function()
    for _, name in ipairs { "blame-prev", "log", "workbench", "commit", "conflict" } do
      if layout.valid(name) then layout.close_view(name) end
    end
    vim.cmd "silent! tabonly"
    vim.cmd "silent! only"
  end)

  local function failed_popup(notes, text)
    for _, n in ipairs(notes) do
      if n:find(text, 1, true) then return true end
    end
    return false
  end

  it("opens the previous version and maps the line", function()
    vim.cmd("edit " .. vim.fn.fnameescape(env.wc .. "/a.txt"))
    local buf = vim.api.nvim_get_current_buf()
    vim.api.nvim_win_set_cursor(0, { 4, 0 })
    blame_prev.prev(buf)
    local opened = helpers.wait_for(function()
      local v = layout.valid "blame-prev"
      return v and v.ctx and v.ctx.idx == 1 and v.ctx.entries[1] ~= nil
    end)
    assert.is_true(opened)
    local st = layout.valid("blame-prev").ctx
    assert.are.equal(2, st.entries[1].rev)
    assert.are.same({ "alpha", "beta v2", "gamma" }, vim.api.nvim_buf_get_lines(st.buf, 0, -1, false))
    assert.are.equal(3, vim.api.nvim_win_get_cursor(st.win)[1])
    assert.are.equal(1, st.entries[1].blame[3].revision)
    local keys = {}
    for _, m in ipairs(vim.api.nvim_buf_get_keymap(st.buf, "n")) do keys[m.lhs] = true end
    assert.is_true(keys["q"] and keys["<BS>"] and keys["?"])
    local messages = helpers.wait_for(function()
      return st.messages[1] ~= nil and st.messages[2] ~= nil
    end)
    assert.is_true(messages)
    assert.is_truthy(st.messages[2]:find("r2", 1, true))
    local marks = vim.api.nvim_buf_get_extmarks(st.buf, st.ns, 0, -1, { details = true })
    assert.is_true(#marks >= 1)
    assert.are.equal(2, marks[1][2])
    assert.is_truthy(marks[1][4].virt_text[1][1]:find("r1", 1, true))
  end)

  it("continues tracing and goes back through history", function()
    vim.cmd("edit " .. vim.fn.fnameescape(env.wc .. "/a.txt"))
    local buf = vim.api.nvim_get_current_buf()
    vim.api.nvim_win_set_cursor(0, { 4, 0 })
    blame_prev.prev(buf)
    assert.is_true(helpers.wait_for(function()
      local v = layout.valid "blame-prev"
      return v and v.ctx and v.ctx.idx == 1 and v.ctx.entries[1] ~= nil
    end))
    local st = layout.valid("blame-prev").ctx
    vim.api.nvim_win_set_cursor(st.win, { 2, 0 })
    blame_prev.prev(st.buf)
    assert.is_true(helpers.wait_for(function() return st.idx == 2 end))
    assert.are.equal(1, st.entries[2].rev)
    assert.are.same({ "alpha", "beta", "gamma" }, vim.api.nvim_buf_get_lines(st.buf, 0, -1, false))
    assert.are.equal(2, vim.api.nvim_win_get_cursor(st.win)[1])
    blame_prev.back()
    assert.are.equal(1, st.idx)
    assert.are.same({ "alpha", "beta v2", "gamma" }, vim.api.nvim_buf_get_lines(st.buf, 0, -1, false))
    assert.are.equal(2, vim.api.nvim_win_get_cursor(st.win)[1])
    blame_prev.back()
    assert.are.equal(1, st.idx)
    blame_prev.prev(st.buf)
    assert.is_true(helpers.wait_for(function() return st.idx == 2 and st.entries[2].rev == 1 end))
    assert.are.equal(2, #st.entries)
  end)

  it("follows rename history when tracing back", function()
    vim.fn.writefile({ "x", "y" }, env.wc .. "/old.txt")
    helpers.sh({ "svn", "add", "old.txt" }, { cwd = env.wc })
    helpers.sh({ "svn", "commit", "-q", "-m", "r4 add old" }, { cwd = env.wc })
    vim.fn.writefile({ "x v5", "y" }, env.wc .. "/old.txt")
    helpers.sh({ "svn", "commit", "-q", "-m", "r5 change old" }, { cwd = env.wc })
    helpers.sh({ "svn", "mv", "old.txt", "new.txt" }, { cwd = env.wc })
    helpers.sh({ "svn", "commit", "-q", "-m", "r6 rename" }, { cwd = env.wc })
    vim.fn.writefile({ "x v7", "y" }, env.wc .. "/new.txt")
    helpers.sh({ "svn", "commit", "-q", "-m", "r7 change new" }, { cwd = env.wc })
    vim.cmd("edit " .. vim.fn.fnameescape(env.wc .. "/new.txt"))
    local buf = vim.api.nvim_get_current_buf()
    vim.api.nvim_win_set_cursor(0, { 1, 0 })
    blame_prev.prev(buf)
    assert.is_true(helpers.wait_for(function()
      local v = layout.valid "blame-prev"
      return v and v.ctx and v.ctx.idx == 1 and v.ctx.entries[1] ~= nil
    end))
    local st = layout.valid("blame-prev").ctx
    assert.are.equal(6, st.entries[1].rev)
    assert.are.same({ "x v5", "y" }, vim.api.nvim_buf_get_lines(st.buf, 0, -1, false))
    assert.are.equal(1, vim.api.nvim_win_get_cursor(st.win)[1])
    vim.api.nvim_win_set_cursor(st.win, { 1, 0 })
    blame_prev.prev(st.buf)
    assert.is_true(helpers.wait_for(function() return st.idx == 2 end))
    assert.are.equal(4, st.entries[2].rev)
    assert.are.same({ "x", "y" }, vim.api.nvim_buf_get_lines(st.buf, 0, -1, false))
    assert.are.equal(1, vim.api.nvim_win_get_cursor(st.win)[1])
  end)

  it("ignores uncommitted lines", function()
    vim.fn.writefile({ "alpha", "beta v2", "gamma v3", "local only" }, env.wc .. "/a.txt")
    vim.cmd("edit! " .. vim.fn.fnameescape(env.wc .. "/a.txt"))
    local buf = vim.api.nvim_get_current_buf()
    vim.api.nvim_win_set_cursor(0, { 4, 0 })
    local notes = {}
    local orig = vim.notify
    vim.notify = function(msg) table.insert(notes, tostring(msg)) end
    blame_prev.prev(buf)
    local noted = helpers.wait_for(function() return failed_popup(notes, "Uncommitted line has no revision") end)
    vim.notify = orig
    assert.is_true(noted)
    assert.is_nil(layout.valid "blame-prev")
  end)

  it("reports when the line has no previous version", function()
    vim.cmd("edit " .. vim.fn.fnameescape(env.wc .. "/a.txt"))
    local buf = vim.api.nvim_get_current_buf()
    vim.api.nvim_win_set_cursor(0, { 2, 0 })
    local notes = {}
    local orig = vim.notify
    vim.notify = function(msg) table.insert(notes, tostring(msg)) end
    blame_prev.prev(buf)
    local noted = helpers.wait_for(function() return failed_popup(notes, "No previous version before r1") end)
    vim.notify = orig
    assert.is_true(noted)
    assert.is_nil(layout.valid "blame-prev")
  end)

  it("reports when the file does not exist before the line's revision", function()
    vim.fn.writefile({ "brand new" }, env.wc .. "/new.txt")
    helpers.sh({ "svn", "add", "new.txt" }, { cwd = env.wc })
    helpers.sh({ "svn", "commit", "-q", "-m", "r4 add new" }, { cwd = env.wc })
    vim.cmd("edit " .. vim.fn.fnameescape(env.wc .. "/new.txt"))
    local buf = vim.api.nvim_get_current_buf()
    vim.api.nvim_win_set_cursor(0, { 1, 0 })
    local notes = {}
    local orig = vim.notify
    vim.notify = function(msg) table.insert(notes, tostring(msg)) end
    blame_prev.prev(buf)
    local noted = helpers.wait_for(function() return failed_popup(notes, "No previous version before r4") end)
    vim.notify = orig
    assert.is_true(noted)
    assert.is_nil(layout.valid "blame-prev")
  end)

  it("resets state when the view closes", function()
    vim.cmd("edit " .. vim.fn.fnameescape(env.wc .. "/a.txt"))
    local buf = vim.api.nvim_get_current_buf()
    vim.api.nvim_win_set_cursor(0, { 4, 0 })
    blame_prev.prev(buf)
    assert.is_true(helpers.wait_for(function()
      local v = layout.valid "blame-prev"
      return v and v.ctx and v.ctx.idx == 1 and v.ctx.entries[1] ~= nil
    end))
    local st = layout.valid("blame-prev").ctx
    layout.close_view "blame-prev"
    assert.is_nil(layout.valid "blame-prev")
    assert.is_true(helpers.wait_for(function() return st.buf == nil and st.idx == 0 end))
    assert.are.same({}, st.entries)
  end)
end)
```

- [ ] **Step 2: Run the spec to verify it fails**

```bash
cd /Users/cuijieming/work/opensvn.nvim && PLENARY_PATH=$HOME/.local/share/nvim/lazy/plenary.nvim nvim --headless --noplugin -i NONE -u tests/minimal_init.lua -c "lua require('plenary.busted').run('tests/blame_prev_spec.lua')" -c "qa!"
```

Expected: FAIL — `blame_prev.prev` is nil (attempt to call a nil value).

- [ ] **Step 3: Replace `lua/svn/ui/blame_prev.lua` with the full module**

```lua
local cli = require "svn.cli"
local blame_model = require "svn.model.blame"
local config = require "svn.config"
local render = require "svn.ui.render"
local layout = require "svn.ui.layout"
local blame = require "svn.ui.blame"
local encoding = require "svn.encoding"

local M = {}

local VIEW = "blame-prev"

local state = {
  tab = nil,
  buf = nil,
  win = nil,
  ns = nil,
  file = nil,
  filetype = "",
  entries = {},
  idx = 0,
  messages = {},
  gen = 0,
  augroup = nil,
  timer = nil,
}

local function notify(msg, level)
  vim.notify(msg, level or vim.log.levels.INFO, { title = "opensvn" })
end

---Map a 1-based line in `from_lines` to the corresponding line in `to_lines`.
---@param from_lines string[]
---@param to_lines string[]
---@param row integer
---@return integer
function M.map_line(from_lines, to_lines, row)
  local n_from, n_to = #from_lines, #to_lines
  if n_from == 0 or n_to == 0 then return 1 end
  row = math.max(1, math.min(row or 1, n_from))
  local hunks = vim.diff(table.concat(from_lines, "\n"), table.concat(to_lines, "\n"), { result_type = "indices" })
  local delta = 0
  for _, h in ipairs(hunks) do
    local start_a, count_a, start_b, count_b = h[1], h[2], h[3], h[4]
    if row < start_a then break end
    if count_a > 0 and row < start_a + count_a then
      return math.max(1, math.min(start_b, n_to))
    end
    delta = delta + (count_b - count_a)
  end
  return math.max(1, math.min(row + delta, n_to))
end

local function reset()
  if state.augroup then pcall(vim.api.nvim_del_augroup_by_id, state.augroup) end
  if state.timer then pcall(vim.uv.timer_stop, state.timer) end
  state.tab = nil
  state.buf = nil
  state.win = nil
  state.ns = nil
  state.file = nil
  state.filetype = ""
  state.entries = {}
  state.idx = 0
  state.messages = {}
  state.gen = (state.gen or 0) + 1
  state.augroup = nil
  state.timer = nil
end

local function view_win()
  if state.win and vim.api.nvim_win_is_valid(state.win) then return state.win end
  if state.buf and vim.api.nvim_buf_is_valid(state.buf) then
    local win = vim.fn.bufwinid(state.buf)
    if win ~= -1 then
      state.win = win
      return win
    end
  end
  return nil
end

local function render_current()
  if not state.buf or not vim.api.nvim_buf_is_valid(state.buf) or not state.ns then return end
  vim.api.nvim_buf_clear_namespace(state.buf, state.ns, 0, -1)
  local entry = state.entries[state.idx]
  if not entry then return end
  local win = view_win()
  if not win then return end
  local row = vim.api.nvim_win_get_cursor(win)[1]
  local line = entry.blame and entry.blame[row]
  if not line then return end
  local count = vim.api.nvim_buf_line_count(state.buf)
  if count == 0 then return end
  row = math.max(1, math.min(row, count))
  local opts = config.get().blame
  local format_opts = vim.tbl_extend("force", {}, opts, { max_width = blame.annotation_width(state.buf, opts) })
  local msg = line.revision and state.messages[line.revision] or nil
  local text = blame.format(line, format_opts, msg)
  pcall(vim.api.nvim_buf_set_extmark, state.buf, state.ns, row - 1, 0, {
    virt_text = { { text, "SvnBlame" } },
    virt_text_pos = "eol",
  })
end

local function update_winbar(entry)
  local win = view_win()
  if not win or not entry then return end
  local path = state.file and vim.fn.fnamemodify(state.file, ":~:.") or ""
  render.winbar(win, ("blame previous · %s @r%d · <BS> back · ? help"):format(path, entry.rev))
end

local function filetype_for(file)
  local ok, ft = pcall(vim.filetype.match, { filename = vim.fs.basename(file) })
  if ok and ft then return ft end
  return ""
end

local function content_lines(data)
  local lines = render.split_lines(data)
  local fallbacks = config.get().encoding.fallback
  for i, l in ipairs(lines) do lines[i] = encoding.display_line(l, fallbacks) end
  return lines
end

local function decode_content(data)
  if data:find("\0", 1, true) then
    return { lines = { "[binary file · cannot annotate]" }, binary = true }
  end
  return { lines = content_lines(data), binary = false }
end

local function show_entry(entry, cursor_row)
  local buf = state.buf
  if not buf or not vim.api.nvim_buf_is_valid(buf) then return end
  vim.bo[buf].filetype = state.filetype or ""
  render.set_buffer(buf, { lines = entry.content or {} })
  update_winbar(entry)
  local win = view_win()
  if win and cursor_row then
    local count = math.max(1, vim.api.nvim_buf_line_count(buf))
    vim.api.nvim_win_set_cursor(win, { math.max(1, math.min(cursor_row, count)), 0 })
  end
  render_current()
end

local function fetch_entry_messages(entry)
  if not entry or entry.binary or not entry.blame then return end
  local revs = {}
  for _, line in pairs(entry.blame) do
    if line.revision and not state.messages[line.revision] then
      table.insert(revs, line.revision)
    end
  end
  if #revs == 0 then return end
  local file = state.file
  blame.fetch_messages(file, revs, function(messages)
    if file ~= state.file then return end
    if not state.buf or not vim.api.nvim_buf_is_valid(state.buf) then return end
    for rev, msg in pairs(messages) do state.messages[rev] = msg end
    render_current()
  end)
end

local function setup_autocmds(buf)
  state.augroup = vim.api.nvim_create_augroup("svn-blame-prev-" .. buf, { clear = true })
  vim.api.nvim_create_autocmd({ "CursorMoved", "CursorMovedI" }, {
    group = state.augroup,
    buffer = buf,
    callback = function()
      if state.timer then pcall(vim.uv.timer_stop, state.timer) end
      state.timer = vim.defer_fn(function()
        render_current()
      end, config.get().blame.delay_ms or 150)
    end,
  })
  vim.api.nvim_create_autocmd("BufWipeout", {
    group = state.augroup,
    buffer = buf,
    callback = function() reset() end,
  })
end

local function setup_keymaps(buf)
  local function map(lhs, rhs, desc)
    vim.keymap.set("n", lhs, rhs, { buffer = buf, silent = true, nowait = true, desc = desc })
  end
  map("q", function() layout.close_view(VIEW) end, "opensvn: close blame previous")
  map("<BS>", function() M.back() end, "opensvn: newer version in history")
  map("?", function() require("svn.ui.help").open "blame" end, "opensvn: help")
end

local function ensure_view()
  if state.buf and (not vim.api.nvim_buf_is_valid(state.buf) or not layout.valid(VIEW)) then
    reset()
  end
  layout.open_tab(VIEW, function(v)
    local buf = render.scratch("blame-prev", { readonly = true })
    local win = vim.api.nvim_get_current_win()
    vim.api.nvim_win_set_buf(win, buf)
    render.set_win_opts(win)
    state.tab = v.tab
    state.buf = buf
    state.win = win
    state.ns = vim.api.nvim_create_namespace("svn-blame-prev")
    v.ctx = state
    if config.get().keymaps.blame_prev then setup_keymaps(buf) end
    setup_autocmds(buf)
  end)
  local win = view_win()
  if win then vim.api.nvim_set_current_win(win) end
end

local function apply_entry(file, revision, from, from_view, results)
  local target = revision - 1
  local decoded = decode_content(results.prev_content or "")
  local blame_lines = {}
  if not decoded.binary then
    local ok, parsed = pcall(blame_model.parse, results.blame or "")
    if not ok then
      notify("Failed to parse svn blame output", vim.log.levels.ERROR)
      return
    end
    blame_lines = parsed
  end
  local entry = { rev = target, line = 1, content = decoded.lines, blame = blame_lines, binary = decoded.binary }
  if not decoded.binary then
    local at_rev = content_lines(results.rev_content or "")
    local l1 = M.map_line(from.lines, at_rev, from.row)
    entry.line = M.map_line(at_rev, decoded.lines, l1)
  end
  if from_view then
    local cur = state.entries[state.idx]
    local win = view_win()
    if cur and win then cur.cursor = vim.api.nvim_win_get_cursor(win)[1] end
    for i = #state.entries, state.idx + 1, -1 do state.entries[i] = nil end
    table.insert(state.entries, entry)
    state.idx = #state.entries
  else
    if state.file ~= file then state.messages = {} end
    state.file = file
    state.filetype = filetype_for(file)
    state.entries = { entry }
    state.idx = 1
  end
  ensure_view()
  show_entry(entry, entry.line)
  fetch_entry_messages(entry)
end

local function is_missing_error(stderr)
  return stderr:find("E195012", 1, true) ~= nil
    or stderr:find("W160013", 1, true) ~= nil
    or stderr:find("E200009", 1, true) ~= nil
end

local function open_previous(file, line, from, from_view)
  if not line then
    notify "No blame information for this line"
    return
  end
  if line.is_local then
    notify "Uncommitted line has no revision"
    return
  end
  local revision = line.revision
  if not revision or revision <= 1 then
    notify(("No previous version before r%d"):format(revision or 0), vim.log.levels.WARN)
    return
  end
  local target = revision - 1
  if not from_view then notify "Loading previous version…" end
  local gen = state.gen + 1
  state.gen = gen
  local cwd = vim.fs.dirname(file)
  local results = {}
  local pending = 3
  local failed = nil
  local function on_result(res, key)
    pending = pending - 1
    if failed == nil and res.code ~= 0 then failed = res end
    results[key] = res.stdout or ""
    if pending > 0 then return end
    if gen ~= state.gen then return end
    if failed then
      local err = vim.trim(failed.stderr or "")
      if is_missing_error(err) then
        notify(("No previous version before r%d"):format(revision), vim.log.levels.WARN)
      else
        notify("Blame previous failed: " .. err, vim.log.levels.ERROR)
      end
      return
    end
    apply_entry(file, revision, from, from_view, results)
  end
  cli.run({ "cat", "-r", tostring(target), "--", file }, {
    cwd = cwd,
    on_exit = function(res) on_result(res, "prev_content") end,
  })
  cli.run({ "blame", "--xml", "-r", "1:" .. tostring(target), "--", file }, {
    cwd = cwd,
    on_exit = function(res) on_result(res, "blame") end,
  })
  cli.run({ "cat", "-r", tostring(revision), "--", file }, {
    cwd = cwd,
    on_exit = function(res) on_result(res, "rev_content") end,
  })
end

---If `buf` is the previous-version view, return the traced file path and the
---blame entry for `row` (defaults to the cursor row).
---@param buf integer
---@param row integer|nil
---@return string|nil file, table|nil line
function M.view_line(buf, row)
  if not buf or buf == 0 then buf = vim.api.nvim_get_current_buf() end
  if not state.buf or buf ~= state.buf or not vim.api.nvim_buf_is_valid(buf) then return nil end
  local entry = state.entries[state.idx]
  if not entry then return state.file, nil end
  if not row then
    local win = view_win()
    if not win then return state.file, nil end
    row = vim.api.nvim_win_get_cursor(win)[1]
  end
  return state.file, entry.blame and entry.blame[row] or nil
end

function M.prev(buf)
  if not buf or buf == 0 then buf = vim.api.nvim_get_current_buf() end
  require("svn").ensure_setup()
  if state.buf and buf == state.buf and vim.api.nvim_buf_is_valid(buf) then
    local file, line = M.view_line(buf)
    local entry = state.entries[state.idx]
    local win = view_win()
    if not file or not entry or not win then return end
    local row = vim.api.nvim_win_get_cursor(win)[1]
    open_previous(file, line, { lines = entry.content or {}, row = row }, true)
    return
  end
  local name = vim.api.nvim_buf_get_name(buf)
  if name == "" or vim.bo[buf].buftype ~= "" then
    notify("Blame previous needs a file buffer", vim.log.levels.WARN)
    return
  end
  local win = vim.api.nvim_get_current_win()
  if vim.api.nvim_win_get_buf(win) ~= buf then win = vim.fn.bufwinid(buf) end
  if win == -1 then
    notify("Buffer is not visible in a window", vim.log.levels.WARN)
    return
  end
  local row = vim.api.nvim_win_get_cursor(win)[1]
  local from = { lines = vim.api.nvim_buf_get_lines(buf, 0, -1, false), row = row }
  local st = blame.state(buf)
  if st and st.lines then
    open_previous(name, st.lines[row], from, false)
    return
  end
  notify "Loading previous version…"
  local gen = state.gen + 1
  state.gen = gen
  cli.run({ "blame", "--xml", "--", name }, {
    cwd = vim.fs.dirname(name),
    on_exit = function(res)
      if gen ~= state.gen then return end
      if res.code ~= 0 then
        notify("Blame failed: " .. vim.trim(res.stderr or ""), vim.log.levels.ERROR)
        return
      end
      local ok, lines = pcall(blame_model.parse, res.stdout)
      if not ok then
        notify("Failed to parse svn blame output", vim.log.levels.ERROR)
        return
      end
      open_previous(name, lines[row], from, false)
    end,
  })
end

function M.back(buf)
  if not state.buf or not vim.api.nvim_buf_is_valid(state.buf) then return end
  if buf and buf ~= 0 and buf ~= state.buf then return end
  if state.idx <= 1 then
    notify "No newer version in history"
    return
  end
  local cur = state.entries[state.idx]
  local win = view_win()
  if cur and win then cur.cursor = vim.api.nvim_win_get_cursor(win)[1] end
  state.gen = state.gen + 1
  state.idx = state.idx - 1
  local entry = state.entries[state.idx]
  show_entry(entry, entry.cursor or entry.line)
  fetch_entry_messages(entry)
end

return M
```

- [ ] **Step 4: Add the `keymaps.blame_prev` default to config**

In `lua/svn/config.lua`, replace:

```lua
  keymaps = { workbench = true, log = true, commit = true, repo = true },
```

with:

```lua
  keymaps = { workbench = true, log = true, commit = true, repo = true, blame_prev = true },
```

- [ ] **Step 5: Run the spec to verify it passes**

```bash
cd /Users/cuijieming/work/opensvn.nvim && PLENARY_PATH=$HOME/.local/share/nvim/lazy/plenary.nvim nvim --headless --noplugin -i NONE -u tests/minimal_init.lua -c "lua require('plenary.busted').run('tests/blame_prev_spec.lua')" -c "qa!"
```

Expected: PASS — 4 map_line + 7 view tests passing.

- [ ] **Step 6: Commit**

```bash
cd /Users/cuijieming/work/opensvn.nvim
git add lua/svn/ui/blame_prev.lua lua/svn/config.lua tests/blame_prev_spec.lua
git commit -m "feat(blame): previous-version blame view"
```

---

### Task 4: `:SvnLineCommit` inside the previous-version view

**Files:**
- Modify: `lua/svn/ui/blame.lua`
- Modify: `tests/blame_prev_spec.lua`

- [ ] **Step 1: Add the failing test**

Update the requires at the top of `tests/blame_prev_spec.lua` to:

```lua
local blame_prev = require "svn.ui.blame_prev"
local blame = require "svn.ui.blame"
local helpers = require "tests.helpers"
local layout = require "svn.ui.layout"
```

Inside the `describe("blame_prev view", ...)` block in `tests/blame_prev_spec.lua`, append:

```lua
  it("opens the line commit from the previous-version view", function()
    vim.cmd("edit " .. vim.fn.fnameescape(env.wc .. "/a.txt"))
    local buf = vim.api.nvim_get_current_buf()
    vim.api.nvim_win_set_cursor(0, { 4, 0 })
    blame_prev.prev(buf)
    assert.is_true(helpers.wait_for(function()
      local v = layout.valid "blame-prev"
      return v and v.ctx and v.ctx.idx == 1 and v.ctx.entries[1] ~= nil
    end))
    local st = layout.valid("blame-prev").ctx
    vim.api.nvim_win_set_cursor(st.win, { 2, 0 })
    blame.line_commit(st.buf)
    local opened = helpers.wait_for(function()
      local v = layout.valid "log"
      return v and v.ctx and v.ctx.pinned_rev == 2
    end)
    assert.is_true(opened)
  end)
```

- [ ] **Step 2: Run the spec to verify it fails**

```bash
cd /Users/cuijieming/work/opensvn.nvim && PLENARY_PATH=$HOME/.local/share/nvim/lazy/plenary.nvim nvim --headless --noplugin -i NONE -u tests/minimal_init.lua -c "lua require('plenary.busted').run('tests/blame_prev_spec.lua')" -c "qa!"
```

Expected: FAIL — the view buffer has `buftype = "nofile"`, so `line_commit` notifies `Line commit needs a file buffer` and no log view opens.

- [ ] **Step 3: Refactor `open_line_revision` to take a file path**

In `lua/svn/ui/blame.lua`, replace:

```lua
local function open_line_revision(buf, line)
  if not line then
    notify "No blame information for this line"
    return
  end
  if line.is_local then
    notify "Uncommitted line has no revision"
    return
  end
  local file = vim.api.nvim_buf_get_name(buf)
  require("svn.session").open(file, function(err, sess)
    if err then
      notify("Not an svn working copy", vim.log.levels.ERROR)
      return
    end
    require("svn.ui.log").open(sess, { scope = "file", file_path = file, revision = line.revision })
  end)
end
```

with:

```lua
local function open_line_revision(file, line)
  if not line then
    notify "No blame information for this line"
    return
  end
  if line.is_local then
    notify "Uncommitted line has no revision"
    return
  end
  require("svn.session").open(file, function(err, sess)
    if err then
      notify("Not an svn working copy", vim.log.levels.ERROR)
      return
    end
    require("svn.ui.log").open(sess, { scope = "file", file_path = file, revision = line.revision })
  end)
end
```

- [ ] **Step 4: Update `line_commit` call sites and add the view branch**

In `line_commit(buf)` (in `lua/svn/ui/blame.lua`), after:

```lua
function M.line_commit(buf)
  if not buf or buf == 0 then buf = vim.api.nvim_get_current_buf() end
  require("svn").ensure_setup()
```

insert:

```lua
  local prev = require "svn.ui.blame_prev"
  local prev_file, prev_line = prev.view_line(buf)
  if prev_file then
    open_line_revision(prev_file, prev_line)
    return
  end
```

Then replace the two call sites:

```lua
  if st.lines then
    open_line_revision(buf, st.lines[row])
    return
  end
```

with:

```lua
  if st.lines then
    open_line_revision(name, st.lines[row])
    return
  end
```

and:

```lua
      open_line_revision(buf, lines[row])
```

with:

```lua
      open_line_revision(name, lines[row])
```

- [ ] **Step 5: Run the spec to verify it passes**

```bash
cd /Users/cuijieming/work/opensvn.nvim && PLENARY_PATH=$HOME/.local/share/nvim/lazy/plenary.nvim nvim --headless --noplugin -i NONE -u tests/minimal_init.lua -c "lua require('plenary.busted').run('tests/blame_prev_spec.lua')" -c "qa!"
```

Expected: PASS.

- [ ] **Step 6: Commit**

```bash
cd /Users/cuijieming/work/opensvn.nvim
git add lua/svn/ui/blame.lua tests/blame_prev_spec.lua
git commit -m "feat(blame): line commit from blame previous view"
```

---

### Task 5: Command, Plug mapping, public API

**Files:**
- Modify: `tests/commands_spec.lua`
- Modify: `plugin/opensvn.lua`
- Modify: `lua/svn/init.lua`

- [ ] **Step 1: Add failing command assertions**

In `tests/commands_spec.lua`, in the "registers user commands and plug mappings" test, after:

```lua
    assert.are.equal(2, vim.fn.exists ":SvnLineCommit")
```

add:

```lua
    assert.are.equal(2, vim.fn.exists ":SvnBlamePrev")
```

and after:

```lua
    assert.is_truthy(vim.fn.maparg("<Plug>(svn-line-commit)", "n") ~= "")
```

add:

```lua
    assert.is_truthy(vim.fn.maparg("<Plug>(svn-blame-prev)", "n") ~= "")
```

- [ ] **Step 2: Run the commands spec to verify it fails**

```bash
cd /Users/cuijieming/work/opensvn.nvim && PLENARY_PATH=$HOME/.local/share/nvim/lazy/plenary.nvim nvim --headless --noplugin -i NONE -u tests/minimal_init.lua -c "lua require('plenary.busted').run('tests/commands_spec.lua')" -c "qa!"
```

Expected: FAIL — `:SvnBlamePrev` does not exist.

- [ ] **Step 3: Register the command and Plug mapping**

In `plugin/opensvn.lua`, after the `line_commit` local function:

```lua
local function line_commit()
  require("svn.ui.blame").line_commit(0)
end
```

add:

```lua
local function blame_prev()
  require("svn.ui.blame_prev").prev(vim.api.nvim_get_current_buf())
end
```

In the `commands` table, after:

```lua
  { "SvnLineCommit", line_commit, {} },
```

add:

```lua
  { "SvnBlamePrev", blame_prev, {} },
```

After:

```lua
vim.keymap.set("n", "<Plug>(svn-line-commit)", function() vim.cmd "SvnLineCommit" end, { desc = "opensvn commit of current line" })
```

add:

```lua
vim.keymap.set("n", "<Plug>(svn-blame-prev)", function() vim.cmd "SvnBlamePrev" end, { desc = "opensvn blame previous version" })
```

- [ ] **Step 4: Add the public API wrapper**

In `lua/svn/init.lua`, after `M.blame_cycle`:

```lua
function M.blame_cycle(buf)
  M.ensure_setup()
  require("svn.ui.blame").cycle(buf or 0)
end
```

add:

```lua
function M.blame_prev(buf)
  M.ensure_setup()
  require("svn.ui.blame_prev").prev(buf or 0)
end
```

- [ ] **Step 5: Run the commands spec to verify it passes**

```bash
cd /Users/cuijieming/work/opensvn.nvim && PLENARY_PATH=$HOME/.local/share/nvim/lazy/plenary.nvim nvim --headless --noplugin -i NONE -u tests/minimal_init.lua -c "lua require('plenary.busted').run('tests/commands_spec.lua')" -c "qa!"
```

Expected: PASS.

- [ ] **Step 6: Commit**

```bash
cd /Users/cuijieming/work/opensvn.nvim
git add plugin/opensvn.lua lua/svn/init.lua tests/commands_spec.lua
git commit -m "feat(blame): SvnBlamePrev command and plug mapping"
```

---

### Task 6: Documentation and full verification

**Files:**
- Modify: `lua/svn/ui/help.lua`
- Modify: `README.md`
- Modify: `doc/opensvn.nvim.txt`

- [ ] **Step 1: Update `lua/svn/ui/help.lua`**

Replace the `blame` block:

```lua
  blame = {
    "opensvn blame · ? close",
    "",
    ":SvnBlame       toggle current-line blame off/on (global)",
    ":SvnLineCommit  open the commit for the current line",
    "                (works without enabling annotations)",
    "No file-buffer keys are installed; map <Plug>(svn-line-commit) yourself.",
  },
```

with:

```lua
  blame = {
    "opensvn blame · ? close",
    "",
    ":SvnBlame       toggle current-line blame off/on (global)",
    ":SvnLineCommit  open the commit for the current line",
    "                (works without enabling annotations)",
    ":SvnBlamePrev   open the previous version (rN-1) of the current",
    "                line's revision rN in a read-only view",
    "In the blame-prev view:",
    "  <BS>  back to the newer version in history",
    "  q     close view          ?  this help",
    "No file-buffer keys are installed; map <Plug>(svn-line-commit) and",
    "<Plug>(svn-blame-prev) yourself.",
  },
```

In the `all` block, replace the command line:

```lua
    "  :SvnLineCommit          open the commit for the current line (no blame needed)",
```

with:

```lua
    "  :SvnLineCommit          open the commit for the current line (no blame needed)",
    "  :SvnBlamePrev           open the previous version of the current line's revision",
```

Replace the Blame section:

```lua
    "Blame / line commit (global across file buffers in SVN working copies)",
    "  :SvnBlame  toggle current-line blame off/on",
    "  :SvnLineCommit  open the commit for the current line (works even with blame off)",
    "  No file-buffer keys are installed; map <Plug>(svn-line-commit) yourself.",
```

with:

```lua
    "Blame / line commit (global across file buffers in SVN working copies)",
    "  :SvnBlame  toggle current-line blame off/on",
    "  :SvnLineCommit  open the commit for the current line (works even with blame off)",
    "  :SvnBlamePrev   open the previous version (rN-1) of the current line",
    "                  in a read-only view; <BS> back · q close · ? help",
    "  No file-buffer keys are installed; map <Plug>(svn-line-commit) and",
    "  <Plug>(svn-blame-prev) yourself.",
```

Replace the suggested-mappings lines:

```lua
    "Suggested example mappings (not set by default)",
    "  <leader>gv workbench   <leader>gl file log",
    "  <leader>gL WC/external root log   <leader>gD directory log",
    "  <leader>gb blame       <leader>gu update",
```

with:

```lua
    "Suggested example mappings (not set by default)",
    "  <leader>gv workbench   <leader>gl file log",
    "  <leader>gL WC/external root log   <leader>gD directory log",
    "  <leader>gb blame       <leader>gu update",
    "  <leader>gB blame previous   gB line commit",
```

- [ ] **Step 2: Update `README.md`**

Replace the Blame feature bullet:

```markdown
- **Blame** (`:SvnBlame`): toggle current-line blame virtual text (`author · date · revision · log excerpt`); `gB` opens the blamed revision.
```

with:

```markdown
- **Blame** (`:SvnBlame`): toggle current-line blame virtual text (`author · date · revision · log excerpt`); `gB` opens the blamed revision; `:SvnBlamePrev` traces the current line back to the previous version in a read-only annotated view.
```

In the lazy.nvim snippet, replace:

```lua
  cmd = { "Svn", "SvnLog", "SvnRepo", "SvnBlame", "SvnUpdate", "SvnRevert", "SvnResolve", "SvnCheckRemote" },
```

with:

```lua
  cmd = { "Svn", "SvnLog", "SvnRepo", "SvnBlame", "SvnBlamePrev", "SvnUpdate", "SvnRevert", "SvnResolve", "SvnCheckRemote" },
```

and after:

```lua
    { "<leader>gb", "<cmd>SvnBlame<cr>", desc = "SVN blame cycle" },
```

add:

```lua
    { "<leader>gB", "<cmd>SvnBlamePrev<cr>", desc = "SVN blame previous version" },
```

In the config snippet, replace:

```lua
  keymaps = { workbench = true, log = true, commit = true, repo = true },
```

with:

```lua
  keymaps = { workbench = true, log = true, commit = true, repo = true, blame_prev = true },
```

In the Commands table, after:

```markdown
| `:SvnLineCommit` | Open the commit record of the line under the cursor (works without enabling blame) |
```

add:

```markdown
| `:SvnBlamePrev` | Open the previous version (rN-1) of the file for the cursor line's blame revision rN in a read-only annotated view |
```

In the `<Plug>` mappings paragraph, replace:

```markdown
`<Plug>(svn-blame-cycle)`, `<Plug>(svn-line-commit)`,
```

with:

```markdown
`<Plug>(svn-blame-cycle)`, `<Plug>(svn-line-commit)`, `<Plug>(svn-blame-prev)`,
```

In the Blame section, after the `:SvnLineCommit` bullet, add:

```markdown
- **Blame previous version**: `:SvnBlamePrev` (or map `<Plug>(svn-blame-prev)`) opens the file at revision rN-1 for the cursor line's blame revision rN in a read-only view tab with current-line blame annotations. Running it again inside the view walks further back; `<BS>` returns to the newer version in history, `q` closes the view and `?` opens help. Uncommitted lines and lines with no earlier version notify instead. Works without enabling blame.
```

In the Suggested mappings code block, after:

```lua
vim.keymap.set("n", "gB", "<Plug>(svn-line-commit)", { desc = "SVN commit for current line" })
```

add:

```lua
vim.keymap.set("n", "<leader>gB", "<Plug>(svn-blame-prev)", { desc = "SVN blame previous version" })
```

- [ ] **Step 3: Update `doc/opensvn.nvim.txt`**

In the command list, after:

```text
                                                           *:SvnLineCommit*
:SvnLineCommit          Open the commit record of the line under the cursor.
                        Works without enabling blame: the line's blame is
                        fetched on demand. Map <Plug>(svn-line-commit) if you
                        want a key; no keymap is installed automatically.
```

add:

```text
                                                              *:SvnBlamePrev*
:SvnBlamePrev           Open the previous version (rN-1) of the file for the
                        line under the cursor whose blame revision is rN, in
                        a read-only view with current-line blame annotations.
                        Works without enabling blame. Inside the view <BS>
                        goes back to the newer version in history, q closes
                        and ? opens help.
```

In the Plug mappings block, replace:

```text
  <Plug>(svn-log-dir)     <Plug>(svn-repo)      <Plug>(svn-blame-cycle)
  <Plug>(svn-line-commit) <Plug>(svn-update)    <Plug>(svn-revert)
```

with:

```text
  <Plug>(svn-log-dir)     <Plug>(svn-repo)      <Plug>(svn-blame-cycle)
  <Plug>(svn-line-commit) <Plug>(svn-blame-prev) <Plug>(svn-update) <Plug>(svn-revert)
```

In the BLAME section, after the `:SvnLineCommit` paragraph, add:

```text
For the previous version of the line's revision rN, run `:SvnBlamePrev` (or
map <Plug>(svn-blame-prev)). It opens the file at revision rN-1 in a read-only
view tab with current-line blame annotations. Running it again inside the
view walks further back; <BS> returns to the newer version in history, q
closes the view and ? opens help. Uncommitted lines and lines without an
earlier version notify instead.
```

In the configuration snippet, replace:

```lua
    keymaps = { workbench = true, log = true, commit = true, repo = true },
```

with:

```lua
    keymaps = { workbench = true, log = true, commit = true, repo = true, blame_prev = true },
```

- [ ] **Step 4: Run the full test suite**

```bash
cd /Users/cuijieming/work/opensvn.nvim && make test > /tmp/opensvn-test.log 2>&1; echo "exit=$?"; grep -E "Failed :|Errors :" /tmp/opensvn-test.log | sed 's/\x1b\[[0-9;]*m//g' | sort | uniq -c
```

Expected: `exit=0`, all spec files show `Success` with zero `Failed` / `Errors`.

- [ ] **Step 5: Commit**

```bash
cd /Users/cuijieming/work/opensvn.nvim
git add lua/svn/ui/help.lua README.md doc/opensvn.nvim.txt
git commit -m "docs: blame previous version"
```
