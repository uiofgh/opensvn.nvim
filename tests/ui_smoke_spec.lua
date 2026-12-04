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

  it("opens a directory-scoped log", function()
    require("svn.ui.log").open(sess, { scope = "file", file_path = env.wc })
    local view = layout.valid "log"
    assert.is_truthy(view)
    local ctx = view.ctx
    assert.is_true(helpers.wait_for(function() return #ctx.revisions > 0 end))
    assert.are.equal("dir", ctx.path_kind)
    local header = vim.api.nvim_buf_get_lines(ctx.list_buf, 0, 1, false)[1]
    assert.is_truthy(header:find("dir ", 1, true))
  end)

  it("searches the log and clears the filter", function()
    vim.fn.writefile({ "parser fix" }, env.wc .. "/a.txt")
    helpers.sh({ "svn", "commit", "-q", "-m", "fix parser bug" }, { cwd = env.wc })
    require("svn.ui.log").open(sess, { scope = "wc" })
    local view = layout.valid "log"
    assert.is_truthy(view)
    local ctx = view.ctx
    assert.is_true(helpers.wait_for(function() return #ctx.revisions > 0 end))

    local function invoke(lhs)
      for _, m in ipairs(vim.api.nvim_buf_get_keymap(ctx.list_buf, "n")) do
        if m.lhs == lhs and m.callback then
          m.callback()
          return true
        end
      end
      return false
    end

    local orig_input = vim.ui.input
    vim.ui.input = function(_, cb) cb "parser" end
    local ok = pcall(invoke, "/")
    vim.ui.input = orig_input
    assert.is_true(ok)

    local searched = helpers.wait_for(function()
      return ctx.search_query == "parser" and #ctx.revisions > 0
    end)
    assert.is_true(searched)
    local found = false
    for _, r in ipairs(ctx.revisions) do
      if (r.message or ""):find("parser", 1, true) then found = true end
    end
    assert.is_true(found)

    local cleared = false
    for _, m in ipairs(vim.api.nvim_buf_get_keymap(ctx.list_buf, "n")) do
      if m.lhs == "c" and m.callback then
        m.callback()
        cleared = true
        break
      end
    end
    assert.is_true(cleared)
    local cleared_ok = helpers.wait_for(function()
      return ctx.search_query == nil and #ctx.revisions > 0
    end)
    assert.is_true(cleared_ok)
  end)

  it("uses a 50% list and full-width diff in the wide log layout", function()
    local config = require "svn.config"
    config.get()
    local old_min = config.options.ui.min_log_split_width
    config.options.ui.min_log_split_width = 0
    local ok, err = pcall(function()
      require("svn.ui.log").open(sess, { scope = "wc" })
      local view = layout.valid "log"
      assert.is_truthy(view)
      local ctx = view.ctx
      assert.is_false(ctx.combined)
      assert.is_true(helpers.wait_for(function() return #ctx.revisions > 0 end))
      local cols = vim.o.columns
      local lw = vim.api.nvim_win_get_width(ctx.list_win)
      local dw = vim.api.nvim_win_get_width(ctx.details_win)
      local fw = vim.api.nvim_win_get_width(ctx.diff_win)
      assert.is_true(lw >= math.floor(cols * 0.4), ("list width %d of %d"):format(lw, cols))
      assert.is_true(lw <= math.ceil(cols * 0.6), ("list width %d of %d"):format(lw, cols))
      assert.is_true(dw > 0)
      assert.is_true(fw >= cols - 2, ("diff width %d of %d"):format(fw, cols))
    end)
    config.options.ui.min_log_split_width = old_min
    if not ok then error(err) end
  end)

  it("ascends from a directory log to its parent directory", function()
    vim.fn.mkdir(env.wc .. "/sub", "p")
    vim.fn.writefile({ "s" }, env.wc .. "/sub/s.txt")
    helpers.sh({ "svn", "add", "sub" }, { cwd = env.wc })
    helpers.sh({ "svn", "commit", "-q", "-m", "add sub" }, { cwd = env.wc })
    require("svn.ui.log").open(sess, { scope = "file", file_path = env.wc .. "/sub" })
    local view = layout.valid "log"
    assert.is_truthy(view)
    local ctx = view.ctx
    assert.is_true(helpers.wait_for(function() return #ctx.revisions > 0 end))
    local invoked = false
    for _, m in ipairs(vim.api.nvim_buf_get_keymap(ctx.list_buf, "n")) do
      if m.lhs == "u" and m.callback then
        m.callback()
        invoked = true
        break
      end
    end
    assert.is_true(invoked)
    local ascended = helpers.wait_for(function()
      local v = layout.valid "log"
      return v
        and v.ctx
        and v.ctx.file_path
        and v.ctx.path_kind == "dir"
        and vim.uv.fs_realpath(v.ctx.file_path) == vim.uv.fs_realpath(env.wc)
    end)
    assert.is_true(ascended)
    local new_ctx = layout.valid("log").ctx
    assert.is_true(helpers.wait_for(function() return #new_ctx.revisions > 0 end))
  end)

  it("applies blame globally across file buffers", function()
    local blame = require "svn.ui.blame"
    vim.cmd("edit " .. vim.fn.fnameescape(env.wc .. "/a.txt"))
    local buf_a = vim.api.nvim_get_current_buf()
    blame.cycle(buf_a)
    local ok = helpers.wait_for(function()
      local st = blame.state(buf_a)
      return st and st.lines and #st.lines > 0
    end)
    assert.is_true(ok)
    local messages_ok = helpers.wait_for(function()
      local st = blame.state(buf_a)
      return st and st.messages and next(st.messages) ~= nil
    end)
    assert.is_true(messages_ok)
    vim.cmd("edit " .. vim.fn.fnameescape(env.wc .. "/b.txt"))
    local buf_b = vim.api.nvim_get_current_buf()
    local applied = helpers.wait_for(function()
      local st = blame.state(buf_b)
      return st and st.mode == "current" and st.lines and #st.lines > 0
    end)
    assert.is_true(applied)
    vim.cmd("edit " .. vim.fn.fnameescape(env.wc .. "/a.txt"))
    blame.cycle()
    assert.are.equal("full", blame.global_mode)
    vim.cmd("edit " .. vim.fn.fnameescape(env.wc .. "/b.txt"))
    local full = helpers.wait_for(function()
      local st = blame.state(buf_b)
      return st and st.mode == "full" and st.rendered_mode == "full"
    end)
    assert.is_true(full)
    blame.cycle()
    assert.are.equal("off", blame.global_mode)
    local off = helpers.wait_for(function()
      local st = blame.state(buf_b)
      return st and st.mode == "off"
    end)
    assert.is_true(off)
  end)

  it("opens the current line's commit with gB without blame annotations", function()
    require("svn").ensure_setup()
    vim.cmd("edit " .. vim.fn.fnameescape(env.wc .. "/a.txt"))
    vim.api.nvim_win_set_cursor(0, { 1, 0 })
    local buf = vim.api.nvim_get_current_buf()
    local blame = require "svn.ui.blame"
    assert.are.equal("off", blame.global_mode)
    require("svn.ui.blame").install()
    local invoked = false
    for _, m in ipairs(vim.api.nvim_buf_get_keymap(buf, "n")) do
      if m.lhs == "gB" and m.callback then
        m.callback()
        invoked = true
        break
      end
    end
    assert.is_true(invoked)
    local opened = helpers.wait_for(function()
      local v = layout.valid "log"
      return v and v.ctx and v.ctx.pinned_rev == 1
    end)
    assert.is_true(opened)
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

  it("opens the all-keys help", function()
    local win = require("svn.ui.help").open "all"
    assert.is_true(vim.api.nvim_win_is_valid(win))
    local buf = vim.api.nvim_win_get_buf(win)
    local text = table.concat(vim.api.nvim_buf_get_lines(buf, 0, -1, false), "\n")
    assert.is_truthy(text:find("Workbench", 1, true))
    assert.is_truthy(text:find(":SvnHelp", 1, true))
    vim.api.nvim_win_close(win, true)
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
