local helpers = require "tests.helpers"
local session = require "svn.session"
local workbench = require "svn.ui.workbench"
local layout = require "svn.ui.layout"
local ignore = require "svn.ui.ignore"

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
