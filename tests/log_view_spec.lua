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
end)

describe("log_view", function()
  it("formats revision rows with truncation", function()
    local rows = logview.build_rows({
      { revision = 12, author = "u", date = "2026-12-01T10:20:00Z", message = "fix: a very long message that should be truncated somewhere" },
    }, 60)
    assert.is_truthy(rows[1]:find("r12", 1, true))
    assert.is_truthy(rows[1]:find("u", 1, true))
    assert.is_truthy(rows[1]:find("2026-12-01", 1, true))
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
    assert.are.equal("WC", logview.scope_label { scope = "wc" })
    assert.are.equal("file a.c", logview.scope_label { scope = "file", path_kind = "file", file_path = "/x/a.c" })
    assert.are.equal("dir common", logview.scope_label { scope = "file", path_kind = "dir", file_path = "/x/trunk/common" })
  end)
end)
