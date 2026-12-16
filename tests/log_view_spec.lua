local logview = require "svn.ui.log"
local helpers = require "tests.helpers"
local session = require "svn.session"
local layout = require "svn.ui.layout"

describe("log_view remote history", function()
  if not helpers.has_svn() then
    pending "svn/svnadmin not available"
    return
  end

  after_each(function()
    if layout.valid "log" then layout.close_view "log" end
    vim.cmd "silent! tabonly"
    vim.cmd "silent! only"
  end)

  it("shows commits newer than the working copy base in WC and file scopes", function()
    local env = helpers.create_repo()
    vim.fn.writefile({ "a" }, env.wc .. "/a.txt")
    helpers.sh({ "svn", "add", "a.txt" }, { cwd = env.wc })
    helpers.sh({ "svn", "commit", "-q", "-m", "r1" }, { cwd = env.wc })
    helpers.sh({ "svn", "update", "-q" }, { cwd = env.wc })

    local wc2 = env.dir .. "/wc2"
    helpers.sh({ "svn", "checkout", "-q", env.url, wc2 })
    vim.fn.writefile({ "remote" }, wc2 .. "/a.txt")
    helpers.sh({ "svn", "commit", "-q", "-m", "r2 remote" }, { cwd = wc2 })

    local done, sess = false, nil
    session.open(env.wc, function(err, s)
      assert.is_nil(err)
      sess = s
      done = true
    end)
    assert.is_true(helpers.wait_for(function() return done end))
    assert.are.equal(1, sess.revision)

    logview.open(sess, { scope = "wc" })
    local view = layout.valid "log"
    assert.is_truthy(view)
    assert.is_true(helpers.wait_for(function() return view.ctx and #view.ctx.revisions > 0 end))
    assert.are.equal(2, view.ctx.revisions[1].revision)

    layout.close_view "log"
    logview.open(sess, { scope = "file", file_path = env.wc .. "/a.txt" })
    view = layout.valid "log"
    assert.is_truthy(view)
    assert.is_true(helpers.wait_for(function() return view.ctx and #view.ctx.revisions > 0 end))
    assert.are.equal(2, view.ctx.revisions[1].revision)
  end)

  it("P switches a file log to the working-copy scope", function()
    local env = helpers.create_repo()
    vim.fn.writefile({ "a" }, env.wc .. "/a.txt")
    helpers.sh({ "svn", "add", "a.txt" }, { cwd = env.wc })
    helpers.sh({ "svn", "commit", "-q", "-m", "r1" }, { cwd = env.wc })
    helpers.sh({ "svn", "update", "-q" }, { cwd = env.wc })
    local done, sess = false, nil
    session.open(env.wc .. "/a.txt", function(_, s)
      sess = s
      done = true
    end)
    assert.is_true(helpers.wait_for(function() return done end))
    logview.open(sess, { scope = "file", file_path = env.wc .. "/a.txt" })
    local view = layout.valid "log"
    assert.is_truthy(view and view.ctx)
    assert.is_true(helpers.wait_for(function() return #view.ctx.revisions > 0 end))
    assert.are.equal("file", view.ctx.scope)
    vim.api.nvim_set_current_win(view.ctx.list_win)
    vim.api.nvim_feedkeys("P", "x", false)
    assert.is_true(helpers.wait_for(function()
      return view.ctx.scope == "wc" and view.ctx.target_url == sess.url and #view.ctx.revisions > 0
    end))
  end)

  it("P from the WC scope opens the parent working copy", function()
    local env = helpers.create_repo()
    vim.fn.writefile({ "a" }, env.wc .. "/a.txt")
    helpers.sh({ "svn", "add", "a.txt" }, { cwd = env.wc })
    helpers.sh({ "svn", "commit", "-q", "-m", "r1" }, { cwd = env.wc })
    helpers.sh({ "svn", "update", "-q" }, { cwd = env.wc })
    vim.fn.mkdir(env.wc .. "/project", "p")
    local nested = env.wc .. "/project/script"
    helpers.sh({ "svn", "checkout", "-q", env.url, nested })
    local done, inner = false, nil
    session.open(nested, function(_, s)
      inner = s
      done = true
    end)
    assert.is_true(helpers.wait_for(function() return done end))
    logview.open(inner, { scope = "wc" })
    local view = layout.valid "log"
    assert.is_truthy(view and view.ctx)
    assert.is_true(helpers.wait_for(function() return #view.ctx.revisions > 0 end))
    vim.api.nvim_set_current_win(view.ctx.list_win)
    vim.api.nvim_feedkeys("P", "x", false)
    assert.is_true(helpers.wait_for(function()
      local v = layout.valid "log"
      return v
        and v.ctx
        and v.ctx.session
        and v.ctx.scope == "wc"
        and vim.uv.fs_realpath(v.ctx.session.root) == vim.uv.fs_realpath(env.wc)
    end))
  end)

  it("u updates the working copy and reloads the log", function()
    local env = helpers.create_repo()
    vim.fn.writefile({ "a" }, env.wc .. "/a.txt")
    helpers.sh({ "svn", "add", "a.txt" }, { cwd = env.wc })
    helpers.sh({ "svn", "commit", "-q", "-m", "r1" }, { cwd = env.wc })
    helpers.sh({ "svn", "update", "-q" }, { cwd = env.wc })
    local wc2 = env.dir .. "/wc2"
    helpers.sh({ "svn", "checkout", "-q", env.url, wc2 })
    vim.fn.writefile({ "remote" }, wc2 .. "/a.txt")
    helpers.sh({ "svn", "commit", "-q", "-m", "r2 remote" }, { cwd = wc2 })
    local done, sess = false, nil
    session.open(env.wc, function(_, s)
      sess = s
      done = true
    end)
    assert.is_true(helpers.wait_for(function() return done end))
    assert.are.equal(1, sess.revision)
    logview.open(sess, { scope = "wc" })
    local view = layout.valid "log"
    assert.is_truthy(view and view.ctx)
    assert.is_true(helpers.wait_for(function()
      return view.ctx.revisions[1] and view.ctx.revisions[1].revision == 2
    end))
    vim.api.nvim_set_current_win(view.ctx.list_win)
    vim.api.nvim_feedkeys("u", "x", false)
    assert.is_true(helpers.wait_for(function() return sess.revision == 2 end, 15000))
    assert.is_true(helpers.wait_for(function()
      local v = layout.valid "log"
      return v
        and v.ctx
        and v.ctx.session.revision == 2
        and v.ctx.revisions[1]
        and v.ctx.revisions[1].revision == 2
    end, 15000))
  end)

  it("URL-scoped log works without a working copy", function()
    local env = helpers.create_repo()
    vim.fn.writefile({ "a" }, env.wc .. "/a.txt")
    helpers.sh({ "svn", "add", "a.txt" }, { cwd = env.wc })
    helpers.sh({ "svn", "commit", "-q", "-m", "r1" }, { cwd = env.wc })
    vim.fn.writefile({ "b" }, env.wc .. "/a.txt")
    helpers.sh({ "svn", "commit", "-q", "-m", "r2" }, { cwd = env.wc })
    logview.open(nil, { scope = "url", url = env.url .. "/a.txt", repo_root = env.url, cwd = env.dir, label = "/a.txt" })
    local view = layout.valid "log"
    assert.is_truthy(view)
    local ctx = view.ctx
    assert.are.equal("url", ctx.scope)
    assert.is_nil(ctx.session)
    assert.is_true(helpers.wait_for(function() return #ctx.revisions > 0 end))
    assert.are.equal(2, ctx.revisions[1].revision)
    local header = vim.api.nvim_buf_get_lines(ctx.list_buf, 0, 1, false)[1]
    assert.is_truthy(header:find("URL /a.txt", 1, true))
    assert.is_true(helpers.wait_for(function()
      local buf = ctx.combined and ctx.details_buf or ctx.diff_buf
      local ok, lines = pcall(vim.api.nvim_buf_get_lines, buf, 0, -1, false)
      return ok and table.concat(lines, "\n"):find("+b", 1, true) ~= nil
    end))

    local notes = {}
    local orig_notify = vim.notify
    vim.notify = function(msg) table.insert(notes, msg) end
    vim.api.nvim_set_current_win(ctx.list_win)
    vim.api.nvim_feedkeys("u", "x", false)
    vim.api.nvim_feedkeys("R", "x", false)
    vim.api.nvim_feedkeys("P", "x", false)
    vim.notify = orig_notify
    assert.is_true(#notes >= 3)
    for _, m in ipairs(notes) do
      assert.is_truthy(m:find("working copy", 1, true))
    end
  end)

  it("P in a URL-scoped log with a session switches to WC scope", function()
    local env = helpers.create_repo()
    vim.fn.writefile({ "a" }, env.wc .. "/a.txt")
    helpers.sh({ "svn", "add", "a.txt" }, { cwd = env.wc })
    helpers.sh({ "svn", "commit", "-q", "-m", "r1" }, { cwd = env.wc })
    helpers.sh({ "svn", "update", "-q" }, { cwd = env.wc })
    local done, sess = false, nil
    session.open(env.wc, function(_, s)
      sess = s
      done = true
    end)
    assert.is_true(helpers.wait_for(function() return done end))
    logview.open(sess, { scope = "url", url = env.url .. "/a.txt", repo_root = env.url, cwd = env.wc })
    local view = layout.valid "log"
    local ctx = view.ctx
    assert.is_true(helpers.wait_for(function() return #ctx.revisions > 0 end))
    assert.are.equal("url", ctx.scope)
    vim.api.nvim_set_current_win(ctx.list_win)
    vim.api.nvim_feedkeys("P", "x", false)
    assert.is_true(helpers.wait_for(function()
      return ctx.scope == "wc" and ctx.target_url == sess.url
    end))
  end)
end)

describe("log_view", function()
  it("formats revision rows with truncation", function()
    local rows = logview.build_rows({
      { revision = 12, author = "u", date = "2026-12-01T10:20:00Z", message = "fix: a very long message that should be truncated somewhere" },
    }, 90)
    assert.is_truthy(rows[1]:find("r12", 1, true))
    assert.is_truthy(rows[1]:find("u", 1, true))
    assert.is_truthy(rows[1]:find("2026-12-01", 1, true))
  end)

  it("does not duplicate wide-character content when truncating rows", function()
    local rows = logview.build_rows({
      {
        revision = 901582,
        author = "yanzhigang@CORP.NETEASE.COM",
        date = "2026-12-04T02:35:12.715542Z",
        message = "#124367\n【常规服】修复锁屏时候crm退出问题以及客户端请求所带的总帧数与实际动作的总帧数不一致的问题",
      },
    }, 120, 901600)
    assert.is_true(vim.fn.strdisplaywidth(rows[1]) <= 120)
    assert.are.equal(1, select(2, rows[1]:gsub("#124367", "")))
  end)

  it("color-marks the base revision and newer remote rows", function()
    local rows, marks, line_to_rev, rev_to_line = logview.build_rows({
      { revision = 3, author = "a", date = "2026-12-01T00:00:00Z", message = "r3" },
      { revision = 2, author = "a", date = "2026-12-01T00:00:00Z", message = "r2" },
      { revision = 1, author = "a", date = "2026-12-01T00:00:00Z", message = "r1" },
    }, 80, 2)
    assert.are.equal(3, #rows)
    assert.are.same({
      { line = 1, group = "SvnLogRemote" },
      { line = 2, group = "SvnLogBase" },
    }, marks)
    assert.are.equal(1, line_to_rev[1])
    assert.are.equal(2, line_to_rev[2])
    assert.are.equal(3, rev_to_line[3])
  end)

  it("marks the newest loaded revision at or below the base", function()
    local rows, marks, line_to_rev, rev_to_line = logview.build_rows({
      { revision = 5, author = "a", date = "2026-12-01T00:00:00Z", message = "r5" },
      { revision = 4, author = "a", date = "2026-12-01T00:00:00Z", message = "r4" },
      { revision = 2, author = "a", date = "2026-12-01T00:00:00Z", message = "r2" },
      { revision = 1, author = "a", date = "2026-12-01T00:00:00Z", message = "r1" },
    }, 80, 3)
    assert.are.equal(4, #rows)
    assert.are.same({
      { line = 1, group = "SvnLogRemote" },
      { line = 2, group = "SvnLogRemote" },
      { line = 3, group = "SvnLogBase" },
    }, marks)
    assert.are.equal("↑", vim.fn.strcharpart(rows[1], 0, 1))
    assert.are.equal("●", vim.fn.strcharpart(rows[3], 0, 1))
    assert.are.equal(3, line_to_rev[3])
    assert.are.equal(3, rev_to_line[3])
  end)

  it("marks the newest row when the base is newer than all loaded revisions", function()
    local rows, marks = logview.build_rows({
      { revision = 5, author = "a", date = "2026-12-01T00:00:00Z", message = "r5" },
      { revision = 4, author = "a", date = "2026-12-01T00:00:00Z", message = "r4" },
    }, 80, 6)
    assert.are.equal(2, #rows)
    assert.are.same({ { line = 1, group = "SvnLogBase" } }, marks)
    assert.are.equal("●", vim.fn.strcharpart(rows[1], 0, 1))
  end)

  it("builds detail lines with message and paths", function()
    local lines = logview.detail_lines {
      revision = 12,
      author = "u",
      date = "2026-12-01T00:00:00Z",
      message = "hello\nworld",
      paths = { { path = "/trunk/a.c", action = "M" } },
    }
    local text = table.concat(lines, "\n")
    assert.is_truthy(text:find("r12", 1, true))
    assert.is_truthy(text:find("hello", 1, true))
    assert.is_truthy(text:find("M /trunk/a.c", 1, true))
  end)

  it("maps repo paths to working copy paths", function()
    assert.are.equal("src/a.c", logview.local_path("/trunk/proj", "/trunk/proj/src/a.c"))
    assert.is_nil(logview.local_path("/trunk/proj", "/trunk/other/a.c"))
    assert.are.equal("a.c", logview.local_path("/", "/a.c"))
  end)
end)

describe("log_view.glob_to_vim", function()
  it("translates svn glob syntax into a case-insensitive vim pattern", function()
    assert.are.equal("\\cparser", logview.glob_to_vim "parser")
    assert.are.equal("\\cpar.*", logview.glob_to_vim "par*")
    assert.are.equal("\\ca.c", logview.glob_to_vim "a?c")
    assert.are.equal("\\c[ab]x", logview.glob_to_vim "[ab]x")
    assert.are.equal("\\ca\\.b", logview.glob_to_vim "a.b")
    assert.is_nil(logview.glob_to_vim "")
  end)
end)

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
