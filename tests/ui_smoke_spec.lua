local helpers = require "tests.helpers"
local session = require "svn.session"
local layout = require "svn.ui.layout"

describe("ui smoke", function()
  if not helpers.has_svn() then
    pending "svn/svnadmin not available"
    return
  end

  local env, sess

  before_each(function()
    env = helpers.create_repo()
    vim.fn.writefile({ "base" }, env.wc .. "/a.txt")
    vim.fn.writefile({ "other" }, env.wc .. "/b.txt")
    helpers.sh({ "svn", "add", "a.txt", "b.txt" }, { cwd = env.wc })
    helpers.sh({ "svn", "commit", "-q", "-m", "r1" }, { cwd = env.wc })
    helpers.sh({ "svn", "update", "-q" }, { cwd = env.wc })
    local done = false
    session.open(env.wc, function(err, s)
      assert.is_nil(err)
      sess = s
      done = true
    end)
    assert.is_true(helpers.wait_for(function() return done end))
  end)

  after_each(function()
    vim.cmd "silent! stopinsert"
    for _, name in ipairs { "workbench", "log", "commit", "conflict" } do
      if layout.valid(name) then layout.close_view(name) end
    end
    vim.cmd "silent! tabonly"
    vim.cmd "silent! only"
  end)

  it("opens the workbench", function()
    require("svn.ui.workbench").open_session(sess)
    local ok = helpers.wait_for(function()
      local v = layout.valid "workbench"
      return v and v.ctx and #v.ctx.line_items > 0
    end)
    assert.is_true(ok)
  end)

  it("opens the log view and loads revisions", function()
    require("svn.ui.log").open(sess, { scope = "wc" })
    local ok = helpers.wait_for(function()
      local v = layout.valid "log"
      return v and v.ctx and #v.ctx.revisions > 0
    end)
    assert.is_true(ok)
  end)

  it("toggles blame and loads lines", function()
    vim.cmd("edit " .. vim.fn.fnameescape(env.wc .. "/a.txt"))
    local buf = vim.api.nvim_get_current_buf()
    require("svn.ui.blame").cycle(buf)
    local ok = helpers.wait_for(function()
      local st = require("svn.ui.blame").state(buf)
      return st and st.lines and #st.lines > 0
    end)
    assert.is_true(ok)
    local messages_ok = helpers.wait_for(function()
      local st = require("svn.ui.blame").state(buf)
      return st and st.messages and next(st.messages) ~= nil
    end)
    assert.is_true(messages_ok)
    require("svn.ui.blame").cycle(buf)
    require("svn.ui.blame").cycle(buf)
  end)

  it("opens the commit view", function()
    vim.fn.writefile({ "changed" }, env.wc .. "/a.txt")
    local done = false
    sess:refresh(function() done = true end)
    assert.is_true(helpers.wait_for(function() return done end))
    local entries = {}
    for _, e in ipairs(sess.entries) do
      if e.path == "a.txt" then entries = { e } end
    end
    require("svn.ui.commit").open(sess, { "a.txt" }, entries, function() end)
    assert.is_truthy(layout.valid "commit")
    vim.cmd "stopinsert"
  end)

  it("opens the conflict merge view", function()
    local dir = helpers.tempdir()
    local repo = dir .. "/repo"
    helpers.sh({ "svnadmin", "create", repo })
    local url = "file://" .. repo
    local wc1 = dir .. "/wc1"
    local wc2 = dir .. "/wc2"
    helpers.sh({ "svn", "checkout", "-q", url, wc1 })
    helpers.sh({ "svn", "checkout", "-q", url, wc2 })
    vim.fn.writefile({ "base" }, wc1 .. "/a.txt")
    helpers.sh({ "svn", "add", "a.txt" }, { cwd = wc1 })
    helpers.sh({ "svn", "commit", "-q", "-m", "r1" }, { cwd = wc1 })
    helpers.sh({ "svn", "update", "-q" }, { cwd = wc1 })
    helpers.sh({ "svn", "update", "-q" }, { cwd = wc2 })
    vim.fn.writefile({ "theirs" }, wc2 .. "/a.txt")
    helpers.sh({ "svn", "commit", "-q", "-m", "r2" }, { cwd = wc2 })
    vim.fn.writefile({ "mine" }, wc1 .. "/a.txt")
    helpers.sh({ "svn", "update", "--accept", "postpone" }, { cwd = wc1, check = false })
    local done, conflict_session = false, nil
    session.open(wc1, function(err, s)
      assert.is_nil(err)
      conflict_session = s
      done = true
    end)
    assert.is_true(helpers.wait_for(function() return done end))
    done = false
    conflict_session:refresh(function() done = true end)
    assert.is_true(helpers.wait_for(function() return done end))
    local entry
    for _, e in ipairs(conflict_session.entries) do
      if e.item == "conflicted" then entry = e end
    end
    assert.is_not_nil(entry)
    require("svn.ui.conflict").open(conflict_session, entry, function() end)
    local view = layout.valid "conflict"
    assert.is_truthy(view)
    assert.is_true(vim.api.nvim_buf_is_valid(view.ctx.merged_buf))
  end)
end)
