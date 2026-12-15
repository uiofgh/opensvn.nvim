local blame_prev = require "svn.ui.blame_prev"
local blame = require "svn.ui.blame"
local helpers = require "tests.helpers"
local layout = require "svn.ui.layout"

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
end)
