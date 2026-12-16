local helpers = require "tests.helpers"
local session = require "svn.session"
local actions = require "svn.actions"
local layout = require "svn.ui.layout"
local config = require "svn.config"

local function open_session(path)
  local done, s = false, nil
  session.open(path, function(_, sess)
    s = sess
    done = true
  end)
  assert.is_true(helpers.wait_for(function() return done end))
  return s
end

local function with_select(choice, fn)
  local orig = vim.ui.select
  vim.ui.select = function(_, _, cb) cb(choice) end
  local ok, err = pcall(fn)
  vim.ui.select = orig
  if not ok then error(err) end
end

local function capture_notify(fn)
  local notes = {}
  local orig = vim.notify
  vim.notify = function(msg) table.insert(notes, msg) end
  local ok, err = pcall(fn)
  vim.notify = orig
  if not ok then error(err) end
  return notes
end

local function read_line(path)
  local lines = vim.fn.readfile(path)
  return lines[1]
end

local function seed_layout()
  local env = helpers.create_repo()
  vim.fn.mkdir(env.wc .. "/trunk", "p")
  vim.fn.writefile({ "trunk" }, env.wc .. "/trunk/a.txt")
  helpers.sh({ "svn", "add", "trunk" }, { cwd = env.wc })
  helpers.sh({ "svn", "commit", "-q", "-m", "r1 trunk" }, { cwd = env.wc })
  helpers.sh({ "svn", "mkdir", "-q", "-m", "dirs", env.url .. "/branches", env.url .. "/tags", env.url .. "/dev" }, { cwd = env.dir })
  for _, d in ipairs { "branches/alpha", "branches/feature", "tags/v1", "dev/wip" } do
    helpers.sh({ "svn", "copy", "-q", "-m", "copy " .. d, env.url .. "/trunk", env.url .. "/" .. d }, { cwd = env.dir })
  end
  helpers.sh({ "svn", "update", "-q" }, { cwd = env.wc })
  for _, d in ipairs { "branches/alpha", "branches/feature", "tags/v1", "dev/wip" } do
    vim.fn.writefile({ d }, env.wc .. "/" .. d .. "/a.txt")
  end
  vim.fn.writefile({ "root file" }, env.wc .. "/root.txt")
  helpers.sh({ "svn", "add", "root.txt" }, { cwd = env.wc })
  helpers.sh({ "svn", "commit", "-q", "-m", "layout" }, { cwd = env.wc })
  env.trunk_wc = env.dir .. "/wc_trunk"
  helpers.sh({ "svn", "checkout", "-q", env.url .. "/trunk", env.trunk_wc }, { cwd = env.dir })
  return env
end

local function find_map(buf, lhs)
  for _, m in ipairs(vim.api.nvim_buf_get_keymap(buf, "n")) do
    if m.lhs == lhs and m.callback then return m.callback end
  end
end

local function buffer_with_ft(ft)
  for _, buf in ipairs(vim.api.nvim_list_bufs()) do
    if vim.api.nvim_buf_is_valid(buf) and vim.bo[buf].filetype == ft then return buf end
  end
end

local function window_with_buf(buf)
  for _, win in ipairs(vim.api.nvim_list_wins()) do
    if vim.api.nvim_win_get_buf(win) == buf then return win end
  end
end

describe("svn switch", function()
  if not helpers.has_svn() then
    pending "svn/svnadmin not available"
    return
  end

  before_each(function()
    vim.cmd "runtime! plugin/opensvn.lua"
  end)

  after_each(function()
    for _, win in ipairs(vim.api.nvim_list_wins()) do
      if vim.api.nvim_win_is_valid(win) and vim.api.nvim_win_get_config(win).relative ~= "" then
        pcall(vim.api.nvim_win_close, win, true)
      end
    end
    for _, buf in ipairs(vim.api.nvim_list_bufs()) do
      if vim.api.nvim_buf_is_valid(buf) and vim.bo[buf].filetype == "svnpicker" then
        pcall(vim.api.nvim_buf_delete, buf, { force = true })
      end
    end
    for _, name in ipairs { "workbench", "log", "repo" } do
      if layout.valid(name) then layout.close_view(name) end
    end
    vim.cmd "silent! tabonly"
    vim.cmd "silent! only"
    config.setup {}
  end)

  it("actions.switch switches the working copy URL and streams output", function()
    local env = seed_layout()
    local sess = open_session(env.trunk_wc)
    local done, res, chunks = false, nil, {}
    actions.switch(sess, env.url .. "/branches/feature", {
      on_output = function(data) table.insert(chunks, data) end,
    }, function(r)
      res = r
      done = true
    end)
    assert.is_true(helpers.wait_for(function() return done end))
    assert.are.equal(0, res.code)
    assert.is_truthy(res.output ~= nil)
    assert.is_true(#chunks > 0)
    assert.are.equal("branches/feature", read_line(env.trunk_wc .. "/a.txt"))
  end)

  it("lists standard branches with current marker and supports dev/*", function()
    local env = seed_layout()
    local sess = open_session(env.trunk_wc)
    local switch_ui = require "svn.ui.switch"
    local done, branches = false, nil
    switch_ui.list_branches(sess, function(err, list)
      assert.is_nil(err)
      branches = list
      done = true
    end)
    assert.is_true(helpers.wait_for(function() return done end))
    local paths = {}
    for _, b in ipairs(branches) do table.insert(paths, b.path) end
    assert.are.same({ "/trunk", "/branches/alpha", "/branches/feature", "/tags/v1", "/dev/wip" }, paths)
    assert.is_truthy(branches[1].label:find("(current)", 1, true))
    assert.is_truthy(branches[2].url:find("/branches/alpha", 1, true))
  end)

  it("notifies when no branches exist", function()
    local env = helpers.create_repo()
    local sess = open_session(env.wc)
    local switch_ui = require "svn.ui.switch"
    local notes = {}
    local orig = vim.notify
    vim.notify = function(msg) table.insert(notes, msg) end
    switch_ui.prompt(sess)
    local ok = helpers.wait_for(function()
      return #notes > 0 and notes[1]:find("No branches found", 1, true) ~= nil
    end)
    vim.notify = orig
    assert.is_true(ok)
  end)

  it(":SvnSwitch <url> switches after confirmation and cancel does nothing", function()
    config.setup { update = { keep_output = true } }
    local env = seed_layout()
    vim.cmd("edit " .. vim.fn.fnameescape(env.trunk_wc .. "/a.txt"))
    local notes = {}
    local orig_notify = vim.notify
    vim.notify = function(msg, ...)
      table.insert(notes, msg)
      return orig_notify(msg, ...)
    end
    local orig_select = vim.ui.select
    vim.ui.select = function(_, _, cb) cb "Switch" end
    vim.cmd("SvnSwitch " .. env.url .. "/branches/feature")
    local ok = helpers.wait_for(function()
      for _, n in ipairs(notes) do
        if tostring(n):find("Switched to", 1, true) then return true end
      end
      return false
    end)
    vim.ui.select = orig_select
    vim.notify = orig_notify
    assert.is_true(ok)
    assert.are.equal("branches/feature", read_line(env.trunk_wc .. "/a.txt"))

    vim.cmd("edit " .. vim.fn.fnameescape(env.trunk_wc .. "/a.txt"))
    vim.ui.select = function(_, _, cb) cb "Cancel" end
    vim.cmd("SvnSwitch " .. env.url .. "/dev/wip")
    vim.wait(150)
    vim.ui.select = orig_select
    assert.are.equal("branches/feature", read_line(env.trunk_wc .. "/a.txt"))
  end)

  it("opens the branch picker with no argument and switches to the choice", function()
    config.setup { update = { keep_output = true } }
    local env = seed_layout()
    vim.cmd("edit " .. vim.fn.fnameescape(env.trunk_wc .. "/a.txt"))
    local notes = {}
    local orig_notify = vim.notify
    vim.notify = function(msg, ...)
      table.insert(notes, msg)
      return orig_notify(msg, ...)
    end
    local orig_select = vim.ui.select
    vim.ui.select = function(_, _, cb) cb "Switch" end
    vim.cmd "SvnSwitch"
    local picker_buf
    assert.is_true(helpers.wait_for(function()
      picker_buf = buffer_with_ft "svnpicker"
      return picker_buf ~= nil
    end))
    local lines = vim.api.nvim_buf_get_lines(picker_buf, 0, -1, false)
    local target
    for i, l in ipairs(lines) do
      if l:find("/branches/feature", 1, true) then target = i end
    end
    assert.is_truthy(target)
    local win = window_with_buf(picker_buf)
    vim.api.nvim_set_current_win(win)
    vim.api.nvim_win_set_cursor(win, { target, 0 })
    local confirm = find_map(picker_buf, "<CR>")
    assert.is_truthy(confirm)
    confirm()
    local ok = helpers.wait_for(function()
      for _, n in ipairs(notes) do
        if tostring(n):find("Switched to", 1, true) then return true end
      end
      return false
    end)
    vim.ui.select = orig_select
    vim.notify = orig_notify
    assert.is_true(ok)
    assert.are.equal("branches/feature", read_line(env.trunk_wc .. "/a.txt"))
  end)

  it("workbench W opens the branch picker", function()
    config.setup { update = { keep_output = true } }
    local env = seed_layout()
    local sess = open_session(env.trunk_wc)
    require("svn.ui.workbench").open_session(sess)
    local view = layout.valid "workbench"
    assert.is_truthy(view)
    local ctx = view.ctx
    assert.is_true(helpers.wait_for(function() return find_map(ctx.list_buf, "W") ~= nil end))
    local orig_notify = vim.notify
    vim.notify = function() end
    with_select("Switch", function()
      find_map(ctx.list_buf, "W")()
    end)
    local picker_buf
    local opened = helpers.wait_for(function()
      picker_buf = buffer_with_ft "svnpicker"
      return picker_buf ~= nil
    end)
    vim.notify = orig_notify
    assert.is_true(opened)
  end)

  it("repository browser s switches to the selected directory", function()
    config.setup { update = { keep_output = true } }
    local env = seed_layout()
    local sess = open_session(env.trunk_wc)
    local repo = require "svn.ui.repo"
    local orig_notify = vim.notify
    vim.notify = function() end
    repo.open { session = sess }
    local ctx = layout.valid("repo").ctx
    assert.is_true(helpers.wait_for(function() return ctx.selected_entry ~= nil end))
    -- root entries sorted: branches, dev, tags, trunk, root.txt
    assert.are.equal("branches", ctx.selected_entry.name)
    local enter = find_map(ctx.list_buf, "l")
    enter()
    assert.is_true(helpers.wait_for(function()
      return ctx.selected_entry and ctx.selected_entry.name == "alpha"
    end))
    -- move to feature
    vim.api.nvim_win_set_cursor(ctx.list_win, { 3, 0 })
    vim.api.nvim_exec_autocmds("CursorMoved", { buffer = ctx.list_buf })
    assert.is_true(helpers.wait_for(function()
      return ctx.selected_entry and ctx.selected_entry.name == "feature"
    end))
    local s = find_map(ctx.list_buf, "s")
    assert.is_truthy(s)
    with_select("Switch", function() s() end)
    local ok = helpers.wait_for(function()
      return read_line(env.trunk_wc .. "/a.txt") == "branches/feature"
    end)
    vim.notify = orig_notify
    assert.is_true(ok)
  end)

  it("repository browser s guards missing session and file selection", function()
    local env = seed_layout()
    local sess = open_session(env.trunk_wc)
    local repo = require "svn.ui.repo"
    repo.open { session = sess }
    local ctx = layout.valid("repo").ctx
    assert.is_true(helpers.wait_for(function() return ctx.selected_entry ~= nil end))
    -- root.txt is the last entry
    local total = #ctx.entries
    vim.api.nvim_win_set_cursor(ctx.list_win, { total + 1, 0 })
    vim.api.nvim_exec_autocmds("CursorMoved", { buffer = ctx.list_buf })
    assert.is_true(helpers.wait_for(function()
      return ctx.selected_entry and ctx.selected_entry.name == "root.txt"
    end))
    local s = find_map(ctx.list_buf, "s")
    local notes = capture_notify(function() s() end)
    assert.is_true(#notes > 0 and notes[1]:find("Select a directory", 1, true) ~= nil)

    repo.open { url = env.url .. "/trunk" }
    assert.is_true(helpers.wait_for(function()
      return layout.valid "repo" ~= nil and layout.valid("repo").ctx.selected_entry ~= nil
    end))
    local ctx2 = layout.valid("repo").ctx
    assert.is_true(helpers.wait_for(function() return ctx2.selected_entry ~= nil end))
    local s2 = find_map(ctx2.list_buf, "s")
    local notes2 = capture_notify(function() s2() end)
    assert.is_true(#notes2 > 0 and notes2[1]:find("needs a working copy", 1, true) ~= nil)
  end)
end)
