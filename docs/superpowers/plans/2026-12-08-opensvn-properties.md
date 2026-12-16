# SVN Properties Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Add a dedicated SVN property viewer/editor view, property actions, a workbench Property changes section, and the `:SvnProps` command.

**Architecture:** Pure parser `svn.model.props`; `svn.actions` prop_list/prop_set/prop_delete; new `svn.ui.properties` tab (list + value panel); workbench renders props-modified entries and routes `p`/`<CR>`; plugin command resolves the owning WC.

**Tech Stack:** Lua, Neovim 0.10 API, plenary test harness, real `svn` fixtures.

**Spec:** `docs/superpowers/specs/2026-12-08-opensvn-properties-design.md`

---

### Task 1: Failing tests

**Files:**
- Create: `tests/props_spec.lua`
- Create: `tests/properties_view_spec.lua`
- Modify: `tests/workbench_spec.lua` (append)
- Modify: `tests/commands_spec.lua` (append)

- [ ] **Step 1: Create `tests/props_spec.lua`**

```lua
local props_model = require "svn.model.props"
local actions = require "svn.actions"
local helpers = require "tests.helpers"
local session = require "svn.session"

describe("props.parse", function()
  it("parses names and multiline values, sorted by name", function()
    local props = props_model.parse [[
<?xml version="1.0"?>
<properties>
<target path="a.txt">
<property name="svn:ignore">a
b</property>
<property name="svn:mime-type"/>
</target>
</properties>]]
    assert.are.equal(2, #props)
    assert.are.equal("svn:ignore", props[1].name)
    assert.are.equal("a\nb", props[1].value)
    assert.are.equal("svn:mime-type", props[2].name)
    assert.are.equal("", props[2].value)
  end)
end)

describe("actions property operations", function()
  if not helpers.has_svn() then
    pending "svn/svnadmin not available"
    return
  end

  it("sets, lists and deletes properties with exact newlines", function()
    local env = helpers.create_repo()
    vim.fn.writefile({ "a" }, env.wc .. "/a.txt")
    helpers.sh({ "svn", "add", "a.txt" }, { cwd = env.wc })
    helpers.sh({ "svn", "commit", "-q", "-m", "r1" }, { cwd = env.wc })

    local done, sess = false, nil
    session.open(env.wc, function(_, s)
      sess = s
      done = true
    end)
    assert.is_true(helpers.wait_for(function() return done end))

    local set = false
    actions.prop_set(sess, "a.txt", "svn:ignore", "line1\nline2\n", function(res)
      assert.are.equal(0, res.code)
      set = true
    end)
    assert.is_true(helpers.wait_for(function() return set end))

    local listed
    actions.prop_list(sess, "a.txt", function(res, props)
      assert.are.equal(0, res.code)
      listed = props
    end)
    assert.is_true(helpers.wait_for(function() return listed ~= nil end))
    local found
    for _, p in ipairs(listed) do
      if p.name == "svn:ignore" then found = p.value end
    end
    assert.are.equal("line1\nline2\n", found)

    local deleted = false
    actions.prop_delete(sess, "a.txt", "svn:ignore", function(res)
      assert.are.equal(0, res.code)
      deleted = true
    end)
    assert.is_true(helpers.wait_for(function() return deleted end))
    local gone = helpers.sh({ "svn", "propget", "svn:ignore", "a.txt" }, { cwd = env.wc, check = false })
    assert.is_true(gone.code ~= 0)
  end)
end)
```

- [ ] **Step 2: Create `tests/properties_view_spec.lua`**

```lua
local helpers = require "tests.helpers"
local session = require "svn.session"
local layout = require "svn.ui.layout"
local properties = require "svn.ui.properties"

describe("properties view", function()
  if not helpers.has_svn() then
    pending "svn/svnadmin not available"
    return
  end

  after_each(function()
    if layout.valid "properties" then layout.close_view "properties" end
    vim.cmd "silent! tabonly"
    vim.cmd "silent! only"
  end)

  it("edits, adds and deletes properties", function()
    local env = helpers.create_repo()
    vim.fn.writefile({ "a" }, env.wc .. "/a.txt")
    helpers.sh({ "svn", "add", "a.txt" }, { cwd = env.wc })
    helpers.sh({ "svn", "commit", "-q", "-m", "r1" }, { cwd = env.wc })
    helpers.sh({ "svn", "propset", "svn:ignore", "old", "a.txt" }, { cwd = env.wc })

    local done, sess = false, nil
    session.open(env.wc, function(_, s)
      sess = s
      done = true
    end)
    assert.is_true(helpers.wait_for(function() return done end))

    properties.open(sess, "a.txt", "a.txt")
    local view = layout.valid "properties"
    assert.is_truthy(view)
    assert.is_true(helpers.wait_for(function()
      if not view.ctx then return false end
      local text = table.concat(vim.api.nvim_buf_get_lines(view.ctx.list_buf, 0, -1, false), "\n")
      return text:find("svn:ignore", 1, true) ~= nil
    end))

    vim.api.nvim_set_current_win(view.ctx.list_win)
    vim.api.nvim_feedkeys("e", "x", false)
    vim.api.nvim_buf_set_lines(view.ctx.value_buf, 0, -1, false, { "line1", "line2" })
    vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes("<C-s>", true, false, true), "x", false)
    assert.is_true(helpers.wait_for(function()
      local res = helpers.sh({ "svn", "propget", "svn:ignore", "a.txt" }, { cwd = env.wc, check = false })
      return (res.stdout or "") == "line1\nline2\n"
    end))

    local orig_input = vim.ui.input
    vim.ui.input = function(_, cb) cb("test:newprop") end
    vim.api.nvim_set_current_win(view.ctx.list_win)
    vim.api.nvim_feedkeys("a", "x", false)
    vim.ui.input = orig_input
    vim.api.nvim_buf_set_lines(view.ctx.value_buf, 0, -1, false, { "newvalue" })
    vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes("<C-s>", true, false, true), "x", false)
    assert.is_true(helpers.wait_for(function()
      local res = helpers.sh({ "svn", "propget", "test:newprop", "a.txt" }, { cwd = env.wc, check = false })
      return res.code == 0 and (res.stdout or "") == "newvalue\n"
    end))

    local orig_select = vim.ui.select
    vim.ui.select = function(items, _, cb) cb(items[1]) end
    vim.api.nvim_set_current_win(view.ctx.list_win)
    local rows = vim.api.nvim_buf_get_lines(view.ctx.list_buf, 0, -1, false)
    for i, line in ipairs(rows) do
      if line:find("test:newprop", 1, true) then
        vim.api.nvim_win_set_cursor(view.ctx.list_win, { i, 0 })
        break
      end
    end
    vim.api.nvim_feedkeys("x", "x", false)
    vim.ui.select = orig_select
    assert.is_true(helpers.wait_for(function()
      local res = helpers.sh({ "svn", "propget", "test:newprop", "a.txt" }, { cwd = env.wc, check = false })
      return res.code ~= 0
    end))
  end)
end)
```

- [ ] **Step 3: Append the workbench section test**

In `tests/workbench_spec.lua`, append:

```lua
describe("workbench property changes section", function()
  it("renders props-modified entries as a P section", function()
    local sess = { root = "/wc", revision = 3 }
    local entries = {
      { path = "a.txt", item = "normal", props = "modified", props_modified = true, letter = "M" },
    }
    local built = workbench.build_list(sess, entries, { selected = {}, collapsed = {} }, 80)
    local text = table.concat(built.lines, "\n")
    assert.is_truthy(text:find("Property changes (1)", 1, true))
    assert.is_truthy(text:find("P  a.txt", 1, true))
    local found = false
    for _, it in ipairs(built.items) do
      if it.kind == "prop" and it.entry.path == "a.txt" then found = true end
    end
    assert.is_true(found)
  end)
end)
```

- [ ] **Step 4: Append the command test**

In `tests/commands_spec.lua`, add inside the command-existence test (or a new it):

```lua
  it("registers SvnProps", function()
    assert.are.equal(2, vim.fn.exists ":SvnProps")
  end)
```

- [ ] **Step 5: Run the new specs and verify they fail**

```bash
cd /Users/cuijieming/work/opensvn.nvim && PLENARY_PATH=$HOME/.local/share/nvim/lazy/plenary.nvim nvim --headless --noplugin -i NONE -u tests/minimal_init.lua -c "lua require('plenary.busted').run('tests/props_spec.lua')" -c "qa!"
```

Expected: FAIL — `module 'svn.model.props' not found`.

```bash
cd /Users/cuijieming/work/opensvn.nvim && PLENARY_PATH=$HOME/.local/share/nvim/lazy/plenary.nvim nvim --headless --noplugin -i NONE -u tests/minimal_init.lua -c "lua require('plenary.busted').run('tests/properties_view_spec.lua')" -c "qa!"
```

Expected: FAIL — `module 'svn.ui.properties' not found`.

```bash
cd /Users/cuijieming/work/opensvn.nvim && PLENARY_PATH=$HOME/.local/share/nvim/lazy/plenary.nvim nvim --headless --noplugin -i NONE -u tests/minimal_init.lua -c "lua require('plenary.busted').run('tests/workbench_spec.lua')" -c "qa!" && PLENARY_PATH=$HOME/.local/share/nvim/lazy/plenary.nvim nvim --headless --noplugin -i NONE -u tests/minimal_init.lua -c "lua require('plenary.busted').run('tests/commands_spec.lua')" -c "qa!"
```

Expected: property-section and command tests FAIL.

---

### Task 2: Parser and actions

**Files:**
- Create: `lua/svn/model/props.lua`
- Modify: `lua/svn/actions.lua`

- [ ] **Step 1: Create `lua/svn/model/props.lua`**

```lua
local xml = require "svn.xml"

local M = {}

function M.parse(text)
  local root = xml.parse(text)
  local out = {}
  for _, target in ipairs(xml.all(root, "target")) do
    for _, property in ipairs(xml.all(target, "property")) do
      local name = xml.attr(property, "name")
      if name then
        table.insert(out, { name = name, value = xml.text(property) })
      end
    end
  end
  table.sort(out, function(a, b) return a.name < b.name end)
  return out
end

return M
```

- [ ] **Step 2: Add prop actions to `lua/svn/actions.lua`**

At the top add the require next to the other model requires:

```lua
local props_model = require "svn.model.props"
```

Add before `return M`:

```lua
function M.prop_list(session, path, cb)
  cli.run({ "proplist", "-v", "--xml", "--", path }, {
    cwd = session.root,
    on_exit = function(res)
      if res.code ~= 0 then
        if cb then cb(res, nil) end
        return
      end
      local ok, props = pcall(props_model.parse, res.stdout)
      if not ok then
        if cb then cb({ code = -1, stderr = props, stdout = "" }, nil) end
        return
      end
      if cb then cb(res, props) end
    end,
  })
end

function M.prop_set(session, path, name, value, cb)
  local file = tempfile()
  vim.fn.writefile(vim.split(value or "", "\n", { plain = true }), file, "b")
  session:run_mutation({ "propset", "-F", file, "--", name, path }, nil, function(res)
    cleanup(file)
    if cb then cb(res) end
  end)
end

function M.prop_delete(session, path, name, cb)
  session:run_mutation({ "propdel", "--", name, path }, nil, function(res)
    if cb then cb(res) end
  end)
end
```

- [ ] **Step 3: Run the props spec**

```bash
cd /Users/cuijieming/work/opensvn.nvim && PLENARY_PATH=$HOME/.local/share/nvim/lazy/plenary.nvim nvim --headless --noplugin -i NONE -u tests/minimal_init.lua -c "lua require('plenary.busted').run('tests/props_spec.lua')" -c "qa!"
```

Expected: PASS.

---

### Task 3: Properties view

**Files:**
- Create: `lua/svn/ui/properties.lua`

- [ ] **Step 1: Create the view**

```lua
local render = require "svn.ui.render"
local layout = require "svn.ui.layout"
local dialog = require "svn.ui.dialog"
local help = require "svn.ui.help"
local error_ui = require "svn.ui.error"
local actions = require "svn.actions"

local M = {}

local VIEW = "properties"

local function refresh_workbench()
  pcall(function() require("svn.ui.workbench").refresh_if_open() end)
end

local function split_value(value)
  local lines = vim.split(value or "", "\n", { plain = true })
  if #lines == 0 then lines = { "" } end
  return lines
end

local function set_value_lines(ctx, lines)
  vim.bo[ctx.value_buf].readonly = false
  vim.bo[ctx.value_buf].modifiable = true
  vim.api.nvim_buf_set_lines(ctx.value_buf, 0, -1, false, lines)
  vim.bo[ctx.value_buf].modified = false
end

local function make_readonly(ctx)
  vim.bo[ctx.value_buf].modifiable = false
  vim.bo[ctx.value_buf].readonly = true
end

local function make_editable(ctx)
  vim.bo[ctx.value_buf].readonly = false
  vim.bo[ctx.value_buf].modifiable = true
end

local function prop_by_name(ctx, name)
  for _, p in ipairs(ctx.props) do
    if p.name == name then return p end
  end
  return nil
end

local function current_prop(ctx)
  if not vim.api.nvim_win_is_valid(ctx.list_win) then return nil end
  local row = vim.api.nvim_win_get_cursor(ctx.list_win)[1]
  local item = ctx.line_items[row]
  return item and item.prop or nil
end

local function show_selected(ctx)
  local p = current_prop(ctx)
  ctx.selected = p and p.name or nil
  if p then
    set_value_lines(ctx, split_value(p.value))
    make_readonly(ctx)
    render.winbar(ctx.value_win, ("value · %s · e edit · ? help"):format(p.name))
  else
    set_value_lines(ctx, { "No properties. Press a to add one." })
    make_readonly(ctx)
    render.winbar(ctx.value_win, "value · ? help")
  end
end

local function render_view(ctx)
  if not vim.api.nvim_buf_is_valid(ctx.list_buf) then return end
  local width = vim.api.nvim_win_get_width(ctx.list_win)
  local root = vim.fn.fnamemodify(ctx.session.root, ":~")
  local lines, items = {}, {}
  table.insert(lines, render.truncate_middle(("Properties · %s  ·  %s"):format(ctx.display or ctx.path, root), width))
  if #ctx.props == 0 then
    table.insert(lines, "(no properties · a to add)")
  else
    for _, p in ipairs(ctx.props) do
      local first = vim.split(p.value or "", "\n", { plain = true })[1] or ""
      table.insert(lines, render.truncate_middle(("%s  %s"):format(p.name, first), width))
      items[#lines] = { prop = p }
    end
  end
  ctx.line_items = items
  render.set_buffer(ctx.list_buf, { lines = lines })
  local height = math.max(4, math.min(#lines + 1, 12))
  pcall(vim.api.nvim_win_set_height, ctx.list_win, height)
  local target
  for i, item in pairs(items) do
    if item.prop.name == ctx.selected then
      target = i
      break
    end
  end
  if not target then
    for i = 1, #lines do
      if items[i] then
        target = i
        break
      end
    end
  end
  if target then pcall(vim.api.nvim_win_set_cursor, ctx.list_win, { target, 0 }) end
  show_selected(ctx)
end

local function reload(ctx, keep, cb)
  actions.prop_list(ctx.session, ctx.path, function(res, props)
    if res.code ~= 0 or not props then
      error_ui.show(res, "Unable to read properties")
      if cb then cb(false) end
      return
    end
    ctx.props = props
    if keep and not prop_by_name(ctx, keep) then keep = nil end
    ctx.selected = keep
    render_view(ctx)
    if cb then cb(true) end
  end)
end

local function finish_edit_mode(ctx)
  ctx.editing = false
  ctx.edit_name = nil
  ctx.edit_new = false
  make_readonly(ctx)
  show_selected(ctx)
end

local function start_edit(ctx, name, is_new)
  if ctx.editing then
    vim.notify("Finish (C-s) or cancel (q) the current edit first", vim.log.levels.WARN, { title = "opensvn" })
    return
  end
  local p = prop_by_name(ctx, name)
  if not is_new and not p then return end
  ctx.editing = true
  ctx.edit_name = name
  ctx.edit_new = is_new
  make_editable(ctx)
  set_value_lines(ctx, split_value(is_new and "" or p.value))
  render.winbar(ctx.value_win, ("editing %s · <C-s> apply · q cancel"):format(name))
  vim.api.nvim_set_current_win(ctx.value_win)
end

local function apply_edit(ctx)
  if not ctx.editing then return end
  local name = ctx.edit_name
  local value = table.concat(vim.api.nvim_buf_get_lines(ctx.value_buf, 0, -1, false), "\n")
  actions.prop_set(ctx.session, ctx.path, name, value, function(res)
    if res.code ~= 0 then
      error_ui.show(res, "svn propset failed")
      return
    end
    finish_edit_mode(ctx)
    reload(ctx, name)
    refresh_workbench()
    vim.notify(("Property set: %s"):format(name), vim.log.levels.INFO, { title = "opensvn" })
  end)
end

local function cancel_edit(ctx)
  if not ctx.editing then return end
  local function done()
    finish_edit_mode(ctx)
  end
  if vim.bo[ctx.value_buf].modified then
    dialog.confirm(("Discard changes to %s?"):format(ctx.edit_name), "The property keeps its previous value.", "Discard", function(ok)
      if ok then done() end
    end)
  else
    done()
  end
end

local function delete_current(ctx)
  if ctx.editing then
    vim.notify("Cancel the current edit first (q)", vim.log.levels.WARN, { title = "opensvn" })
    return
  end
  local p = current_prop(ctx)
  if not p then return end
  dialog.confirm(("Delete property %s?"):format(p.name), ctx.display or ctx.path, "Delete", function(ok)
    if not ok then return end
    actions.prop_delete(ctx.session, ctx.path, p.name, function(res)
      if res.code ~= 0 then
        error_ui.show(res, "svn propdel failed")
        return
      end
      reload(ctx, nil)
      refresh_workbench()
      vim.notify(("Property deleted: %s"):format(p.name), vim.log.levels.INFO, { title = "opensvn" })
    end)
  end)
end

local function add_property(ctx)
  if ctx.editing then
    vim.notify("Cancel the current edit first (q)", vim.log.levels.WARN, { title = "opensvn" })
    return
  end
  vim.ui.input({ prompt = "Add property name: " }, function(input)
    if input == nil then return end
    local name = vim.trim(input)
    if name == "" then return end
    if prop_by_name(ctx, name) then
      vim.notify("Property exists; edit it instead: " .. name, vim.log.levels.WARN, { title = "opensvn" })
      return
    end
    start_edit(ctx, name, true)
  end)
end

local function close_view(ctx)
  if ctx.editing and vim.bo[ctx.value_buf].modified then
    dialog.confirm("Discard the property edit?", "The property keeps its previous value.", "Discard & close", function(ok)
      if ok then layout.close_view(VIEW) end
    end)
    return
  end
  layout.close_view(VIEW)
end

local function setup_keymaps(ctx)
  local function map(buf, lhs, fn, desc)
    vim.keymap.set("n", lhs, fn, { buffer = buf, silent = true, nowait = true, desc = desc })
  end
  map(ctx.list_buf, "<CR>", function()
    local p = current_prop(ctx)
    if p then start_edit(ctx, p.name, false) end
  end, "Edit property")
  map(ctx.list_buf, "e", function()
    local p = current_prop(ctx)
    if p then start_edit(ctx, p.name, false) end
  end, "Edit property")
  map(ctx.list_buf, "a", function() add_property(ctx) end, "Add property")
  map(ctx.list_buf, "x", function() delete_current(ctx) end, "Delete property")
  map(ctx.list_buf, "r", function() reload(ctx, ctx.selected) end, "Reload")
  map(ctx.list_buf, "q", function() close_view(ctx) end, "Close")
  map(ctx.list_buf, "?", function() help.open "properties" end, "Help")
  map(ctx.list_buf, "<Tab>", function() layout.focus_cycle({ ctx.list_win, ctx.value_win }) end, "Cycle panes")
  map(ctx.list_buf, "<S-Tab>", function() layout.focus_reverse_cycle({ ctx.list_win, ctx.value_win }) end, "Cycle panes")
  map(ctx.value_buf, "<C-s>", function() apply_edit(ctx) end, "Apply property")
  map(ctx.value_buf, "q", function()
    if ctx.editing then
      cancel_edit(ctx)
    else
      close_view(ctx)
    end
  end, "Cancel / close")
  map(ctx.value_buf, "<Esc>", function()
    if ctx.editing then cancel_edit(ctx) end
  end, "Cancel edit")
  map(ctx.value_buf, "e", function()
    local p = current_prop(ctx)
    if p and not ctx.editing then start_edit(ctx, p.name, false) end
  end, "Edit property")
  map(ctx.value_buf, "?", function() help.open "properties" end, "Help")
  map(ctx.value_buf, "<Tab>", function() layout.focus_cycle({ ctx.list_win, ctx.value_win }) end, "Cycle panes")
  map(ctx.value_buf, "<S-Tab>", function() layout.focus_reverse_cycle({ ctx.list_win, ctx.value_win }) end, "Cycle panes")
end

local function setup_autocmds(ctx)
  ctx.augroup = vim.api.nvim_create_augroup("svn-properties-" .. ctx.list_buf, { clear = true })
  vim.api.nvim_create_autocmd("CursorMoved", {
    group = ctx.augroup,
    buffer = ctx.list_buf,
    callback = function()
      if not ctx.editing then show_selected(ctx) end
    end,
  })
  vim.api.nvim_create_autocmd("BufWipeout", {
    group = ctx.augroup,
    buffer = ctx.list_buf,
    callback = function()
      pcall(vim.api.nvim_del_augroup_by_id, ctx.augroup)
    end,
  })
end

---Open the property view for a path relative to the owning session.
---@param session table
---@param path string WC-relative path ("." for the root)
---@param display string|nil path to show in the header
function M.open(session, path, display)
  require("svn").ensure_setup()
  if layout.valid(VIEW) then layout.close_view(VIEW) end
  local ctx = {
    session = session,
    path = path,
    display = display or path,
    props = {},
    line_items = {},
  }
  layout.open_tab(VIEW, function(v)
    local list_buf = render.scratch("props-list", { filetype = "svnprops" })
    local list_win = vim.api.nvim_get_current_win()
    vim.api.nvim_win_set_buf(list_win, list_buf)
    render.set_win_opts(list_win)
    vim.cmd "belowright split"
    local value_win = vim.api.nvim_get_current_win()
    local value_buf = render.scratch("props-value", { readonly = true, filetype = "svnpropsvalue" })
    vim.api.nvim_win_set_buf(value_win, value_buf)
    render.set_win_opts(value_win)
    vim.api.nvim_set_option_value("wrap", true, { win = value_win })
    vim.api.nvim_set_option_value("cursorline", false, { win = value_win })
    ctx.list_buf, ctx.list_win = list_buf, list_win
    ctx.value_buf, ctx.value_win = value_buf, value_win
    setup_keymaps(ctx)
    setup_autocmds(ctx)
    render.winbar(list_win, "SVN properties · ? help")
    vim.api.nvim_set_current_win(list_win)
    v.ctx = ctx
  end)
  local view = layout.valid(VIEW)
  if view and view.ctx then reload(view.ctx, nil) end
end

return M
```

- [ ] **Step 2: Add the properties help table**

In `lua/svn/ui/help.lua`, add after the `commit` table:

```lua
  properties = {
    "opensvn properties · ? close",
    "",
    "<CR>/e   edit selected value      a       add property",
    "x        delete property          r       reload",
    "Tab      cycle panes              q       close",
    "<C-s> in value: apply propset    q       cancel edit",
  },
```

- [ ] **Step 3: Run the properties view and workbench tests**

```bash
cd /Users/cuijieming/work/opensvn.nvim && PLENARY_PATH=$HOME/.local/share/nvim/lazy/plenary.nvim nvim --headless --noplugin -i NONE -u tests/minimal_init.lua -c "lua require('plenary.busted').run('tests/properties_view_spec.lua')" -c "qa!"
```

Expected: PASS.

---

### Task 4: Workbench section, `p` key, command

**Files:**
- Modify: `lua/svn/ui/workbench.lua`
- Modify: `plugin/opensvn.lua`

- [ ] **Step 1: Register the section**

In `lua/svn/ui/workbench.lua`, add to `SECTIONS`:

```lua
  { key = "properties", title = "Property changes" },
```

- [ ] **Step 2: Render the section in `M.build_list`**

After the `if not any then ... end` block and before the nested section, insert:

```lua
  local prop_entries = {}
  for _, e in ipairs(entries) do
    if e.props_modified or e.props == "modified" then table.insert(prop_entries, e) end
  end
  if #prop_entries > 0 then
    local collapsed = state.collapsed.properties
    table.insert(lines, ("%s %s (%d)"):format(collapsed and "▸" or "▾", "Property changes", #prop_entries))
    table.insert(highlights, { line = #lines - 1, group = "SvnHeader" })
    table.insert(items, { kind = "section", section = "properties" })
    if not collapsed then
      for _, e in ipairs(prop_entries) do
        table.insert(lines, ("P  %s"):format(render.truncate_middle(e.path, path_width)))
        table.insert(highlights, { line = #lines - 1, group = "SvnModified" })
        table.insert(items, { kind = "prop", entry = e, section = "properties" })
      end
    end
  end
```

- [ ] **Step 3: Add the open helper, `<CR>` branch and `p` key**

Next to `switch_to_path`, add:

```lua
local function open_properties(ctx, e)
  local owner = e.owner or ctx.session
  local local_path = e.local_path or e.path
  require("svn.ui.properties").open(owner, local_path, e.path)
end
```

In the `<CR>` mapping, after the nested branch and before the entry branch:

```lua
    if item.kind == "prop" then
      open_properties(ctx, item.entry)
      return
    end
```

Add the keymap next to `S`/`A`:

```lua
  map("p", function()
    local item = current_item(ctx)
    if item and item.entry then open_properties(ctx, item.entry) end
  end, "Properties")
```

- [ ] **Step 4: Register `:SvnProps`**

In `plugin/opensvn.lua`, after `open_log_dir`, add:

```lua
local function relative_to(root, abs)
  local r = vim.uv.fs_realpath(root) or root
  local a = vim.uv.fs_realpath(abs) or abs
  if a == r then return "." end
  if a:sub(1, #r + 1) == r .. "/" then return a:sub(#r + 2) end
  return nil
end

local function properties(args)
  ensure()
  local raw = args.args ~= "" and vim.trim(args.args) or nil
  local path = raw and vim.fn.fnamemodify(raw, ":p") or current_path()
  require("svn.session").open(path, function(err, sess)
    if err then
      notify("Not an svn working copy: " .. vim.trim(err.stderr or ""), vim.log.levels.ERROR)
      return
    end
    local abs = vim.fn.fnamemodify(path, ":p")
    if abs ~= "/" then abs = abs:gsub("/+$", "") end
    local rel = relative_to(sess.root, abs)
    if not rel then
      notify("Path is outside the working copy: " .. abs, vim.log.levels.ERROR)
      return
    end
    require("svn.ui.properties").open(sess, rel, vim.fn.fnamemodify(abs, ":~"))
  end)
end
```

Add to the command list:

```lua
  { "SvnProps", properties, { nargs = "?", complete = "file" } },
```

- [ ] **Step 5: Run the workbench, commands and properties specs**

```bash
cd /Users/cuijieming/work/opensvn.nvim && PLENARY_PATH=$HOME/.local/share/nvim/lazy/plenary.nvim nvim --headless --noplugin -i NONE -u tests/minimal_init.lua -c "lua require('plenary.busted').run('tests/workbench_spec.lua')" -c "qa!" && PLENARY_PATH=$HOME/.local/share/nvim/lazy/plenary.nvim nvim --headless --noplugin -i NONE -u tests/minimal_init.lua -c "lua require('plenary.busted').run('tests/commands_spec.lua')" -c "qa!" && PLENARY_PATH=$HOME/.local/share/nvim/lazy/plenary.nvim nvim --headless --noplugin -i NONE -u tests/minimal_init.lua -c "lua require('plenary.busted').run('tests/properties_view_spec.lua')" -c "qa!"
```

Expected: PASS.

- [ ] **Step 6: Commit**

```bash
cd /Users/cuijieming/work/opensvn.nvim
git add lua/svn/model/props.lua lua/svn/actions.lua lua/svn/ui/properties.lua lua/svn/ui/workbench.lua lua/svn/ui/help.lua plugin/opensvn.lua tests/props_spec.lua tests/properties_view_spec.lua tests/workbench_spec.lua tests/commands_spec.lua
git commit -m "feat(properties): view and edit svn properties"
```

---

### Task 5: Docs

**Files:**
- Modify: `lua/svn/ui/help.lua` (all view)
- Modify: `README.md`
- Modify: `doc/opensvn.nvim.txt`

- [ ] **Step 1: Add the all-help section**

In the `all` help table, add before `Blame / line commit`:

```lua
    "Properties view",
    "  <CR>/e   edit value              a       add property",
    "  x        delete property          r       reload",
    "  <C-s>    apply propset (in value) q       cancel edit / close",
    "",
```

And in the Workbench block add:

```lua
    "  p        properties               (Property changes section on <CR>)",
```

- [ ] **Step 2: Update README**

Add a features bullet:

```markdown
- **Properties** (`:SvnProps` or `p` in the workbench): dedicated tab listing every property of the selected path (name + value, multi-line), with value editing (`<C-s>` runs `svn propset -F`), add (`a`) and delete (`x`). Property-modified paths also appear in a foldable **Property changes** workbench section.
```

Add to the commands table:

```markdown
| `:SvnProps [path]` | Open the property viewer/editor for a file or directory |
```

Add to the Workbench keys table:

```markdown
| `p` | Open the property viewer/editor for the current entry |
```

- [ ] **Step 3: Update the vimdoc**

In `doc/opensvn.nvim.txt`, add the command after `:SvnLogDir`:

```text
  :SvnProps [path]        view/edit svn properties of a file or directory
```

Add a new section before the BLAME section:

```text
==============================================================================
8. PROPERTIES                                                *opensvn-properties*

`:SvnProps [path]`, `p` in the workbench, or <CR> on a row in the
workbench's Property changes section opens a property tab: a property list
above a read-only value panel.

  <CR>/e      edit the selected property value
  a           add a property (name prompt)
  x           delete the selected property (confirmation)
  r           reload the property list
  <C-s>       (in the value panel) apply with svn propset -F
  q           cancel the edit / close the view
  Tab         cycle panes
  ?           help

Property changes are also listed in the workbench's "Property changes"
section (P rows, informational). Nested working-copy entries are handled
through their owning working copy.
```

- [ ] **Step 4: Commit**

```bash
cd /Users/cuijieming/work/opensvn.nvim
git add lua/svn/ui/help.lua README.md doc/opensvn.nvim.txt
git commit -m "docs: svn properties"
```

---

### Task 6: Full verification

- [ ] **Step 1: Format changed Lua files**

```bash
cd /Users/cuijieming/work/opensvn.nvim
stylua lua/svn/model/props.lua lua/svn/actions.lua lua/svn/ui/properties.lua lua/svn/ui/workbench.lua lua/svn/ui/help.lua plugin/opensvn.lua tests/props_spec.lua tests/properties_view_spec.lua tests/workbench_spec.lua tests/commands_spec.lua
```

If stylua is missing, note it.

- [ ] **Step 2: Run the full suite**

```bash
cd /Users/cuijieming/work/opensvn.nvim && make test > /tmp/opensvn-test.log 2>&1; echo "exit=$?"; grep -E "Failed :|Errors :" /tmp/opensvn-test.log | sed 's/\x1b\[[0-9;]*m//g' | sort | uniq -c
```

Expected: `exit=0`, all counts `0`.

- [ ] **Step 3: Confirm the tree is clean**

```bash
cd /Users/cuijieming/work/opensvn.nvim
git status --short
git log --oneline -3
```
