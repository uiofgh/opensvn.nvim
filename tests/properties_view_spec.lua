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
    helpers.sh({ "svn", "propset", "test:old", "old", "a.txt" }, { cwd = env.wc })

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
      return text:find("test:old", 1, true) ~= nil
    end))

    vim.api.nvim_set_current_win(view.ctx.list_win)
    vim.api.nvim_feedkeys("e", "x", false)
    vim.api.nvim_buf_set_lines(view.ctx.value_buf, 0, -1, false, { "line1", "line2" })
    vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes("<C-s>", true, false, true), "x", false)
    assert.is_true(helpers.wait_for(function()
      local res = helpers.sh({ "svn", "propget", "test:old", "a.txt" }, { cwd = env.wc, check = false })
      return (res.stdout or "") == "line1\nline2\n"
    end))
    assert.is_true(helpers.wait_for(function() return view.ctx and view.ctx.editing == false end))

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
    assert.is_true(helpers.wait_for(function() return view.ctx and view.ctx.editing == false end))
    assert.is_true(helpers.wait_for(function()
      local text = table.concat(vim.api.nvim_buf_get_lines(view.ctx.list_buf, 0, -1, false), "\n")
      return text:find("test:newprop", 1, true) ~= nil
    end))

    local orig_select = vim.ui.select
    vim.ui.select = function(items, _, cb) cb(items[1]) end
    vim.api.nvim_set_current_win(view.ctx.list_win)
    local rows = vim.api.nvim_buf_get_lines(view.ctx.list_buf, 0, -1, false)
    local found_row = false
    for i, line in ipairs(rows) do
      if line:find("test:newprop", 1, true) then
        vim.api.nvim_win_set_cursor(view.ctx.list_win, { i, 0 })
        found_row = true
        break
      end
    end
    assert.is_true(found_row)
    vim.api.nvim_feedkeys("x", "x", false)
    vim.ui.select = orig_select
    assert.is_true(helpers.wait_for(function()
      local res = helpers.sh({ "svn", "propget", "test:newprop", "a.txt" }, { cwd = env.wc, check = false })
      return res.code ~= 0
    end))
  end)
end)
