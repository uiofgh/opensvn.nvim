local helpers = require "tests.helpers"
local session = require "svn.session"
local workbench = require "svn.ui.workbench"
local layout = require "svn.ui.layout"

describe("workbench multi working-copy commit", function()
  if not helpers.has_svn() then
    pending "svn/svnadmin not available"
    return
  end

  after_each(function()
    if layout.valid "commit" then layout.close_view "commit" end
    if layout.valid "workbench" then layout.close_view "workbench" end
    vim.cmd "silent! tabonly"
    vim.cmd "silent! only"
  end)

  it("commits changes from the primary and an ignored nested working copy", function()
    local env = helpers.create_repo()
    local other = helpers.create_repo()
    vim.fn.writefile({ "a" }, env.wc .. "/a.txt")
    helpers.sh({ "svn", "add", "a.txt" }, { cwd = env.wc })
    helpers.sh({ "svn", "commit", "-q", "-m", "r1" }, { cwd = env.wc })
    helpers.sh({ "svn", "update", "-q" }, { cwd = env.wc })
    vim.fn.writefile({ "b" }, other.wc .. "/b.txt")
    helpers.sh({ "svn", "add", "b.txt" }, { cwd = other.wc })
    helpers.sh({ "svn", "commit", "-q", "-m", "b1" }, { cwd = other.wc })
    helpers.sh({ "svn", "checkout", "-q", other.url, env.wc .. "/nested" })
    helpers.sh({ "svn", "propset", "svn:ignore", "nested", "." }, { cwd = env.wc })
    vim.fn.writefile({ "a2" }, env.wc .. "/a.txt")
    vim.fn.writefile({ "b2" }, env.wc .. "/nested/b.txt")

    local done, sess = false, nil
    session.open(env.wc, function(_, s)
      sess = s
      done = true
    end)
    assert.is_true(helpers.wait_for(function() return done end))
    workbench.open_session(sess)
    local view = layout.valid "workbench"
    assert.is_truthy(view)
    assert.is_true(helpers.wait_for(function()
      if not (view.ctx and view.ctx.entries) then return false end
      local seen = {}
      for _, e in ipairs(view.ctx.entries) do seen[e.path] = e end
      return seen["a.txt"] and seen["nested/b.txt"]
    end))

    vim.api.nvim_set_current_win(view.ctx.list_win)
    vim.api.nvim_feedkeys("A", "x", false)
    vim.api.nvim_feedkeys("c", "x", false)

    local commit_view = layout.valid "commit"
    assert.is_truthy(commit_view)
    vim.api.nvim_buf_set_lines(commit_view.msg_buf, 0, -1, false, { "multi wc commit" })
    local msg_win = vim.fn.bufwinid(commit_view.msg_buf)
    assert.is_true(msg_win > 0)
    vim.api.nvim_set_current_win(msg_win)
    vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes("<C-s>", true, false, true), "x", false)

    assert.is_true(helpers.wait_for(function() return layout.valid "commit" == nil end, 20000))

    assert.are.equal("", vim.trim(helpers.sh({ "svn", "status", "-q", "." }, { cwd = env.wc }).stdout))
    assert.are.equal("", vim.trim(helpers.sh({ "svn", "status", "-q", "." }, { cwd = env.wc .. "/nested" }).stdout))
    assert.are.equal("", vim.trim(helpers.sh({ "svn", "status", "-q", "." }, { cwd = other.wc }).stdout))
    assert.is_truthy(helpers.sh({ "svn", "log", "-r", "HEAD", "-l", "1", "." }, { cwd = env.wc }).stdout:find("multi wc commit", 1, true))
    assert.is_truthy(helpers.sh({ "svn", "log", "-r", "HEAD", "-l", "1", "." }, { cwd = other.wc }).stdout:find("multi wc commit", 1, true))
  end)
end)
