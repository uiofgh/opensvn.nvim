local helpers = require "tests.helpers"
local list_model = require "svn.model.list"

describe("repo model.list", function()
  it("parses svn list XML into entries with URLs", function()
    local parsed = list_model.parse [[<?xml version="1.0" encoding="UTF-8"?>
<lists>
<list path="file:///repo/trunk">
<entry kind="dir">
<name>sub</name>
<commit revision="3"><author>alice</author><date>2026-12-08T10:00:00.000000Z</date></commit>
</entry>
<entry kind="file">
<name>a.txt</name>
<size>12</size>
<commit revision="2"><author>bob</author><date>2026-12-08T09:00:00.000000Z</date></commit>
</entry>
</list>
</lists>]]
    assert.are.equal("file:///repo/trunk", parsed.path)
    local by_name = {}
    for _, e in ipairs(parsed.entries) do by_name[e.name] = e end
    assert.are.equal("dir", by_name.sub.kind)
    assert.is_nil(by_name.sub.size)
    assert.are.equal("file:///repo/trunk/sub", by_name.sub.url)
    assert.are.equal(3, by_name.sub.revision)
    assert.are.equal("alice", by_name.sub.author)
    assert.are.equal(12, by_name["a.txt"].size)
    assert.are.equal("bob", by_name["a.txt"].author)
    assert.are.equal("file:///repo/trunk/a.txt", by_name["a.txt"].url)
  end)

  it("sorts directories first and then names case-insensitively", function()
    local entries = {
      { name = "zeta.txt", kind = "file" },
      { name = "Beta", kind = "dir" },
      { name = "alpha", kind = "dir" },
      { name = "Alpha.txt", kind = "file" },
    }
    list_model.sort(entries)
    assert.are.equal("alpha", entries[1].name)
    assert.are.equal("Beta", entries[2].name)
    assert.are.equal("Alpha.txt", entries[3].name)
    assert.are.equal("zeta.txt", entries[4].name)
  end)
end)

local session = require "svn.session"
local layout = require "svn.ui.layout"
local repo = require "svn.ui.repo"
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

local function buf_text(buf)
  return table.concat(vim.api.nvim_buf_get_lines(buf, 0, -1, false), "\n")
end

local function press(win, lhs)
  vim.api.nvim_set_current_win(win)
  vim.api.nvim_feedkeys(lhs, "x", false)
end

local function move(ctx, lhs)
  vim.api.nvim_set_current_win(ctx.list_win)
  vim.api.nvim_feedkeys(lhs, "x", false)
  vim.api.nvim_exec_autocmds("CursorMoved", { buffer = ctx.list_buf })
end

local function seed_repo()
  local env = helpers.create_repo()
  vim.fn.mkdir(env.wc .. "/trunk/sub", "p")
  vim.fn.mkdir(env.wc .. "/branches", "p")
  vim.fn.mkdir(env.wc .. "/empty", "p")
  vim.fn.writefile({ "hello v1" }, env.wc .. "/a.txt")
  vim.fn.writefile({ "lib" }, env.wc .. "/trunk/sub/lib.txt")
  vim.fn.writefile({ "return 1" }, env.wc .. "/trunk/main.lua")
  helpers.sh({ "svn", "add", "trunk", "branches", "empty", "a.txt" }, { cwd = env.wc })
  helpers.sh({ "svn", "commit", "-q", "-m", "r1 layout" }, { cwd = env.wc })
  helpers.sh({ "svn", "update", "-q" }, { cwd = env.wc })
  vim.fn.writefile({ "hello v2" }, env.wc .. "/a.txt")
  helpers.sh({ "svn", "commit", "-q", "-m", "r2 update" }, { cwd = env.wc })
  helpers.sh({ "svn", "update", "-q" }, { cwd = env.wc })
  return env
end

describe("repository browser", function()
  if not helpers.has_svn() then
    pending "svn/svnadmin not available"
    return
  end

  after_each(function()
    for _, name in ipairs { "repo", "log", "workbench" } do
      if layout.valid(name) then layout.close_view(name) end
    end
    vim.cmd "silent! tabonly"
    vim.cmd "silent! only"
    config.setup {}
  end)

  it("lists root directories first and previews files with filetype", function()
    local env = seed_repo()
    local sess = open_session(env.wc)
    repo.open { session = sess }
    local view = layout.valid "repo"
    assert.is_truthy(view)
    local ctx = view.ctx
    assert.are.equal("svnrepo", vim.bo[ctx.list_buf].filetype)
    assert.is_true(helpers.wait_for(function() return #ctx.entries == 4 end))
    assert.are.equal("/", ctx.path)
    assert.are.equal("branches", ctx.entries[1].name)
    assert.are.equal("empty", ctx.entries[2].name)
    assert.are.equal("trunk", ctx.entries[3].name)
    assert.are.equal("a.txt", ctx.entries[4].name)
    assert.are.equal("dir", ctx.entries[1].kind)
    assert.are.equal("file", ctx.entries[4].kind)
    local header = vim.api.nvim_buf_get_lines(ctx.list_buf, 0, 1, false)[1]
    assert.is_truthy(header:find("Repo / @HEAD", 1, true))
    assert.is_truthy(buf_text(ctx.list_buf):find("▸ trunk/", 1, true))

    move(ctx, "G")
    assert.is_true(helpers.wait_for(function()
      return ctx.selected_entry and ctx.selected_entry.name == "a.txt"
    end))
    assert.is_true(helpers.wait_for(function()
      return buf_text(ctx.preview_buf):find("hello v2", 1, true) ~= nil
    end))

    move(ctx, "3k")
    assert.is_true(helpers.wait_for(function() return ctx.selected_entry and ctx.selected_entry.name == "branches" end))
    assert.is_true(helpers.wait_for(function()
      return buf_text(ctx.preview_buf):find("Directory /branches", 1, true) ~= nil
    end))
  end)

  it("enters directories, climbs back and shows lua filetype", function()
    local env = seed_repo()
    local sess = open_session(env.wc)
    repo.open { session = sess }
    local ctx = layout.valid("repo").ctx
    assert.is_true(helpers.wait_for(function() return #ctx.entries == 4 end))
    move(ctx, "j")
    move(ctx, "j")
    assert.is_true(helpers.wait_for(function()
      return ctx.selected_entry and ctx.selected_entry.name == "trunk"
    end))
    press(ctx.list_win, "l")
    assert.is_true(helpers.wait_for(function() return ctx.path == "/trunk" and #ctx.entries == 2 end))
    assert.are.equal("sub", ctx.entries[1].name)
    assert.are.equal("main.lua", ctx.entries[2].name)
    move(ctx, "j")
    assert.is_true(helpers.wait_for(function()
      return ctx.selected_entry and ctx.selected_entry.name == "main.lua"
    end))
    assert.is_true(helpers.wait_for(function()
      return buf_text(ctx.preview_buf):find("return 1", 1, true) ~= nil
    end))
    assert.are.equal("lua", vim.bo[ctx.preview_buf].filetype)
    press(ctx.list_win, "h")
    assert.is_true(helpers.wait_for(function()
      return ctx.path == "/" and ctx.entries[1] and ctx.entries[1].name == "branches"
    end))
    local notes = {}
    local orig_notify = vim.notify
    vim.notify = function(msg) table.insert(notes, msg) end
    press(ctx.list_win, "h")
    vim.notify = orig_notify
    assert.are.equal("/", ctx.path)
    assert.is_true(#notes > 0 and notes[1]:find("repository root", 1, true) ~= nil)
  end)

  it("shows empty directories and binary/oversize placeholders", function()
    local env = helpers.create_repo()
    vim.fn.writefile({ "x" }, env.wc .. "/small.txt")
    local big = {}
    for i = 1, 40 do table.insert(big, "line " .. i) end
    vim.fn.writefile(big, env.wc .. "/big.txt")
    local fd = vim.uv.fs_open(env.wc .. "/bin.dat", "w", 420)
    vim.uv.fs_write(fd, "ab\0cd", 0)
    vim.uv.fs_close(fd)
    vim.fn.mkdir(env.wc .. "/emptydir", "p")
    helpers.sh({ "svn", "add", "small.txt", "big.txt", "bin.dat", "emptydir" }, { cwd = env.wc })
    helpers.sh({ "svn", "commit", "-q", "-m", "r1" }, { cwd = env.wc })
    helpers.sh({ "svn", "update", "-q" }, { cwd = env.wc })

    config.setup { repo = { preview_max_bytes = 64 } }
    local sess = open_session(env.wc)
    repo.open { session = sess }
    local ctx = layout.valid("repo").ctx
    assert.is_true(helpers.wait_for(function() return #ctx.entries == 4 end))
    -- sorted: emptydir/, big.txt, bin.dat, small.txt
    assert.are.equal("emptydir", ctx.entries[1].name)
    assert.are.equal("big.txt", ctx.entries[2].name)
    assert.are.equal("bin.dat", ctx.entries[3].name)
    assert.are.equal("small.txt", ctx.entries[4].name)
    move(ctx, "j")
    assert.is_true(helpers.wait_for(function()
      return ctx.selected_entry and ctx.selected_entry.name == "big.txt"
    end))
    assert.is_true(helpers.wait_for(function()
      return buf_text(ctx.preview_buf):find("File too large to preview", 1, true) ~= nil
    end))
    move(ctx, "j")
    assert.is_true(helpers.wait_for(function()
      return ctx.selected_entry and ctx.selected_entry.name == "bin.dat"
    end))
    assert.is_true(helpers.wait_for(function()
      return buf_text(ctx.preview_buf):find("[binary file", 1, true) ~= nil
    end))
    move(ctx, "2k")
    assert.is_true(helpers.wait_for(function()
      return ctx.selected_entry and ctx.selected_entry.name == "emptydir"
    end))
    press(ctx.list_win, "l")
    assert.is_true(helpers.wait_for(function() return ctx.path == "/emptydir" end))
    assert.is_true(helpers.wait_for(function()
      return buf_text(ctx.list_buf):find("Empty directory", 1, true) ~= nil
    end))
  end)

  it("switches revisions, validates input and yanks URLs", function()
    local env = seed_repo()
    local sess = open_session(env.wc)
    repo.open { session = sess }
    local ctx = layout.valid("repo").ctx
    assert.is_true(helpers.wait_for(function() return #ctx.entries == 4 end))
    move(ctx, "G")
    assert.is_true(helpers.wait_for(function()
      return ctx.selected_entry and ctx.selected_entry.name == "a.txt"
    end))
    assert.is_true(helpers.wait_for(function()
      return buf_text(ctx.preview_buf):find("hello v2", 1, true) ~= nil
    end))

    local orig_input = vim.ui.input
    vim.ui.input = function(_, cb) cb("1") end
    press(ctx.list_win, "@")
    vim.ui.input = orig_input
    assert.is_true(helpers.wait_for(function() return ctx.revision == 1 end))
    assert.is_true(helpers.wait_for(function()
      local h = vim.api.nvim_buf_get_lines(ctx.list_buf, 0, 1, false)[1]
      return ctx.entries[1] ~= nil and h:find("@r1", 1, true) ~= nil
    end))
    move(ctx, "G")
    assert.is_true(helpers.wait_for(function()
      return ctx.selected_entry and ctx.selected_entry.name == "a.txt"
    end))
    assert.is_true(helpers.wait_for(function()
      local text = buf_text(ctx.preview_buf)
      return text:find("hello v1", 1, true) ~= nil and text:find("hello v2", 1, true) == nil
    end))

    local notes = {}
    local orig_notify = vim.notify
    vim.notify = function(msg) table.insert(notes, msg) end
    vim.ui.input = function(_, cb) cb("not-a-rev") end
    press(ctx.list_win, "@")
    vim.ui.input = orig_input
    vim.notify = orig_notify
    assert.are.equal(1, ctx.revision)
    assert.is_true(#notes > 0 and notes[1]:find("Invalid revision", 1, true) ~= nil)

    vim.ui.input = function(_, cb) cb("") end
    press(ctx.list_win, "@")
    vim.ui.input = orig_input
    assert.is_true(helpers.wait_for(function() return ctx.revision == nil end))
    assert.is_true(helpers.wait_for(function() return #ctx.entries == 4 end))

    vim.fn.setreg("+", "")
    move(ctx, "G")
    assert.is_true(helpers.wait_for(function()
      return ctx.selected_entry and ctx.selected_entry.name == "a.txt"
    end))
    press(ctx.list_win, "y")
    assert.are.equal(env.url .. "/a.txt", vim.fn.getreg "+")
    vim.ui.input = function(_, cb) cb("1") end
    press(ctx.list_win, "@")
    vim.ui.input = orig_input
    assert.is_true(helpers.wait_for(function() return ctx.revision == 1 end))
    assert.is_true(helpers.wait_for(function() return ctx.entries[1] ~= nil end))
    move(ctx, "G")
    assert.is_true(helpers.wait_for(function()
      return ctx.selected_entry and ctx.selected_entry.name == "a.txt"
    end))
    press(ctx.list_win, "y")
    assert.are.equal(env.url .. "/a.txt@1", vim.fn.getreg "+")
  end)

  it("opens a URL-scoped log from the selected entry with L", function()
    local env = seed_repo()
    local sess = open_session(env.wc)
    repo.open { session = sess }
    local ctx = layout.valid("repo").ctx
    assert.is_true(helpers.wait_for(function() return #ctx.entries == 4 end))
    move(ctx, "G")
    assert.is_true(helpers.wait_for(function()
      return ctx.selected_entry and ctx.selected_entry.name == "a.txt"
    end))
    press(ctx.list_win, "L")
    local log_view = layout.valid "log"
    assert.is_truthy(log_view)
    local lctx = log_view.ctx
    assert.are.equal("url", lctx.scope)
    assert.are.equal(env.url .. "/a.txt", lctx.target_url)
    assert.are.equal(sess, lctx.session)
    assert.is_true(helpers.wait_for(function() return #lctx.revisions > 0 end))
    assert.are.equal(2, lctx.revisions[1].revision)
    vim.api.nvim_set_current_win(lctx.list_win)
    vim.api.nvim_feedkeys("P", "x", false)
    assert.is_true(helpers.wait_for(function()
      return lctx.scope == "wc" and lctx.target_url == sess.url
    end))
  end)

  it("browses from a URL without a working copy", function()
    local env = seed_repo()
    repo.open { url = env.url, cwd = env.dir }
    assert.is_true(helpers.wait_for(function() return layout.valid "repo" ~= nil end))
    local view = layout.valid "repo"
    local ctx = view.ctx
    assert.is_nil(ctx.session)
    assert.is_true(helpers.wait_for(function() return #ctx.entries == 4 end))
    assert.are.equal("/", ctx.path)
    move(ctx, "G")
    assert.is_true(helpers.wait_for(function()
      return ctx.selected_entry and ctx.selected_entry.name == "a.txt"
    end))
    press(ctx.list_win, "L")
    local log_view = layout.valid "log"
    assert.is_truthy(log_view)
    local lctx = log_view.ctx
    assert.is_nil(lctx.session)
    assert.are.equal("url", lctx.scope)
    assert.is_true(helpers.wait_for(function() return #lctx.revisions > 0 end))
    assert.are.equal(2, lctx.revisions[1].revision)
  end)

  it("opens the browser from the workbench and log view with B", function()
    local env = seed_repo()
    local sess = open_session(env.wc)
    require("svn.ui.workbench").open_session(sess)
    local wb = layout.valid "workbench"
    assert.is_truthy(wb and wb.ctx)
    assert.is_true(helpers.wait_for(function() return wb.ctx.list_buf ~= nil end))
    press(wb.ctx.list_win, "B")
    local view = layout.valid "repo"
    assert.is_truthy(view)
    assert.are.equal(sess, view.ctx.session)
    assert.is_true(helpers.wait_for(function() return #view.ctx.entries == 4 end))
    layout.close_view "repo"
    require("svn.ui.log").open(sess, { scope = "wc" })
    local lv = layout.valid "log"
    assert.is_truthy(lv and lv.ctx)
    assert.is_true(helpers.wait_for(function() return #lv.ctx.revisions > 0 end))
    press(lv.ctx.list_win, "B")
    local view2 = layout.valid "repo"
    assert.is_truthy(view2)
    assert.are.equal(sess, view2.ctx.session)
    assert.are.equal("/", view2.ctx.path)
  end)

  it("falls back to the working copy URL when the repository root is not readable", function()
    local env = helpers.create_repo()
    vim.fn.mkdir(env.wc .. "/trunk/sub", "p")
    vim.fn.writefile({ "hello" }, env.wc .. "/trunk/a.txt")
    helpers.sh({ "svn", "add", "trunk" }, { cwd = env.wc })
    helpers.sh({ "svn", "commit", "-q", "-m", "r1" }, { cwd = env.wc })
    local wc2 = env.dir .. "/wc-trunk"
    helpers.sh({ "svn", "checkout", "-q", env.url .. "/trunk", wc2 })
    local sess = open_session(wc2)
    assert.are.equal(env.url, sess.repo_root)
    assert.are.equal(env.url .. "/trunk", sess.url)

    local actions = require "svn.actions"
    local orig = actions.list_url
    actions.list_url = function(cwd, url, rev, cb)
      if url == sess.repo_root then
        cb({ code = 1, stderr = "svn: E175013: Access to '/repo/!svn/rvr/2' forbidden\n", stdout = "" }, nil)
        return
      end
      return orig(cwd, url, rev, cb)
    end
    local notes = {}
    local orig_notify = vim.notify
    vim.notify = function(msg) table.insert(notes, msg) end
    local ok, err = pcall(function()
      repo.open { session = sess }
      local view = layout.valid "repo"
      assert.is_truthy(view)
      local ctx = view.ctx
      assert.is_true(helpers.wait_for(function() return #ctx.entries == 2 end))
      assert.are.equal("/trunk", ctx.path)
      assert.are.equal(sess.url, ctx.url)
      assert.are.equal("sub", ctx.entries[1].name)
      assert.are.equal("a.txt", ctx.entries[2].name)
    end)
    actions.list_url = orig
    vim.notify = orig_notify
    assert.is_true(ok, tostring(err))
    local found = false
    for _, m in ipairs(notes) do
      if m:find("Repository root", 1, true) then found = true end
    end
    assert.is_true(found)
  end)

  it("keeps the current directory when navigating to an inaccessible directory fails", function()
    local env = seed_repo()
    local sess = open_session(env.wc)
    repo.open { session = sess }
    local ctx = layout.valid("repo").ctx
    assert.is_true(helpers.wait_for(function() return #ctx.entries == 4 end))
    move(ctx, "j")
    move(ctx, "j")
    assert.is_true(helpers.wait_for(function()
      return ctx.selected_entry and ctx.selected_entry.name == "trunk"
    end))
    press(ctx.list_win, "l")
    assert.is_true(helpers.wait_for(function() return ctx.path == "/trunk" and #ctx.entries == 2 end))

    local actions = require "svn.actions"
    local orig = actions.list_url
    actions.list_url = function(cwd, url, rev, cb)
      if url == sess.repo_root .. "/trunk/sub" then
        cb({ code = 1, stderr = "svn: E175013: Access forbidden\nmore detail", stdout = "" }, nil)
        return
      end
      return orig(cwd, url, rev, cb)
    end
    local notes = {}
    local orig_notify = vim.notify
    vim.notify = function(msg) table.insert(notes, msg) end
    press(ctx.list_win, "l")
    local ok, err = pcall(function()
      assert.is_true(helpers.wait_for(function()
        for _, m in ipairs(notes) do
          if m:find("Cannot open /trunk/sub", 1, true) then return true end
        end
        return false
      end))
      assert.are.equal("/trunk", ctx.path)
      assert.are.equal(sess.repo_root .. "/trunk", ctx.url)
      assert.are.equal(2, #ctx.entries)
      assert.are.equal("sub", ctx.entries[1].name)
      assert.are.equal(2, vim.api.nvim_win_get_cursor(ctx.list_win)[1])
    end)
    actions.list_url = orig
    vim.notify = orig_notify
    assert.is_true(ok, tostring(err))
  end)
end)
