local workbench = require "svn.ui.workbench"
local helpers = require "tests.helpers"
local session = require "svn.session"
local layout = require "svn.ui.layout"

describe("workbench.build_list", function()
  it("renders sections, selection marks and conflict rows", function()
    local session = { root = "/wc", url = "x", repo_root = "y", relative_url = "/", revision = 10, remote_count = 2 }
    local entries = {
      { path = "a.c", item = "modified", letter = "M", props = "none" },
      { path = "c.c", item = "conflicted", letter = "C", props = "none", tree_conflicted = false },
      { path = "n.c", item = "unversioned", letter = "?", props = "none" },
    }
    local state = { selected = { ["a.c"] = true }, collapsed = {} }
    local built = workbench.build_list(session, entries, state, 80)
    assert.are.equal("WC ", built.lines[1]:sub(1, 3))
    assert.is_truthy(built.lines[1]:find("WC /wc  r10", 1, true))
    local text = table.concat(built.lines, "\n")
    assert.is_truthy(text:find("[x] M  a.c", 1, true))
    assert.is_truthy(text:find("Conflicts", 1, true))
    assert.is_truthy(text:find("[-] C  c.c", 1, true))
    assert.is_truthy(text:find("[ ] ?  n.c", 1, true))
  end)

  it("shows an empty state when the working copy is clean", function()
    local session = { root = "/wc", url = "x", repo_root = "y", relative_url = "/", revision = 3 }
    local built = workbench.build_list(session, {}, { selected = {}, collapsed = {} }, 80)
    assert.is_truthy(table.concat(built.lines, "\n"):find("Working copy clean", 1, true))
  end)

  it("truncates paths to the current list width", function()
    local long = "dir/subdir/deeper/file_with_long_name.lua"
    local entries = { { path = long, item = "modified", letter = "M", props = "none" } }
    local state = { selected = {}, collapsed = {} }
    local sess = { root = "/wc", revision = 1 }
    local wide = workbench.build_list(sess, entries, state, 80)
    assert.is_truthy(table.concat(wide.lines, "\n"):find(long, 1, true))
    local narrow = workbench.build_list(sess, entries, state, 40)
    local text = table.concat(narrow.lines, "\n")
    assert.is_nil(text:find(long, 1, true))
    assert.is_truthy(text:find("…", 1, true))
    for _, line in ipairs(narrow.lines) do
      assert.is_true(vim.fn.strdisplaywidth(line) <= 40)
    end
  end)

  it("keeps the revision when the header is truncated", function()
    local sess = { root = "/very/long/working/copy/path/that/exceeds/the/list/width/project", revision = 42 }
    local built = workbench.build_list(sess, {}, { selected = {}, collapsed = {} }, 40)
    local header = built.lines[1]
    assert.is_truthy(header:find("r42", 1, true))
    assert.is_truthy(header:find("…", 1, true))
    assert.is_true(vim.fn.strdisplaywidth(header) <= 40)
  end)
end)

describe("workbench preview errors", function()
  it("splits multi-line svn errors into separate buffer lines", function()
    local render = require "svn.ui.render"
    local actions = require "svn.actions"
    local orig = actions.diff_path
    actions.diff_path = function(_, _, cb)
      cb { code = 1, stderr = "first line\nsecond line", stdout = "" }
    end
    local buf = render.scratch("preview-error", { readonly = true })
    local ctx = { diff_buf = buf, preview_gen = 0 }
    local ok, err = pcall(workbench.preview, ctx, { path = "a.c", item = "modified" })
    actions.diff_path = orig
    assert.is_true(ok, tostring(err))
    local lines = vim.api.nvim_buf_get_lines(buf, 0, -1, false)
    for _, l in ipairs(lines) do assert.is_nil(l:find("\n", 1, true)) end
    local text = table.concat(lines, "\n")
    assert.is_truthy(text:find("first line", 1, true))
    assert.is_truthy(text:find("second line", 1, true))
    vim.api.nvim_buf_delete(buf, { force = true })
  end)
end)

describe("workbench parent working copy", function()
  if not helpers.has_svn() then
    pending "svn/svnadmin not available"
    return
  end

  after_each(function()
    if layout.valid "workbench" then layout.close_view "workbench" end
    vim.cmd "silent! tabonly"
    vim.cmd "silent! only"
  end)

  it("ascends from a nested checkout to the outer working copy", function()
    local env = helpers.create_repo()
    vim.fn.writefile({ "a" }, env.wc .. "/a.txt")
    helpers.sh({ "svn", "add", "a.txt" }, { cwd = env.wc })
    helpers.sh({ "svn", "commit", "-q", "-m", "r1" }, { cwd = env.wc })
    helpers.sh({ "svn", "update", "-q" }, { cwd = env.wc })

    vim.fn.mkdir(env.wc .. "/project", "p")
    local nested = env.wc .. "/project/script"
    helpers.sh({ "svn", "checkout", "-q", env.url, nested })

    local done, inner = false, nil
    session.open(nested .. "/a.txt", function(_, s)
      inner = s
      done = true
    end)
    assert.is_true(helpers.wait_for(function() return done end))
    assert.are.equal(vim.uv.fs_realpath(nested), vim.uv.fs_realpath(inner.root))

    workbench.open_session(inner)
    local view = layout.valid "workbench"
    assert.is_truthy(view)
    assert.is_true(helpers.wait_for(function() return view.ctx and #view.ctx.line_items > 0 end))
    vim.api.nvim_set_current_win(view.ctx.list_win)
    vim.api.nvim_feedkeys("P", "x", false)

    local ascended = helpers.wait_for(function()
      local v = layout.valid "workbench"
      return v and v.ctx and v.ctx.session
        and vim.uv.fs_realpath(v.ctx.session.root) == vim.uv.fs_realpath(env.wc)
    end)
    assert.is_true(ascended)
  end)
end)

describe("workbench sidebar config", function()
  it("defaults to a 0.4 sidebar ratio", function()
    local cfg = require("svn.config").get()
    assert.are.equal(0.4, cfg.ui.sidebar_ratio)
    assert.is_nil(cfg.ui.sidebar_width)
  end)
end)

describe("workbench sidebar width", function()
  if not helpers.has_svn() then
    pending "svn/svnadmin not available"
    return
  end

  local saved_columns

  before_each(function()
    saved_columns = vim.o.columns
    vim.o.columns = 160
  end)

  after_each(function()
    vim.o.columns = saved_columns
    if layout.valid "workbench" then layout.close_view "workbench" end
    vim.cmd "silent! tabonly"
    vim.cmd "silent! only"
  end)

  local function open_wc_with_long_modified_path()
    local env = helpers.create_repo()
    local rel = "dir/subdir/deeper/file_with_long_name.lua"
    vim.fn.mkdir(env.wc .. "/dir/subdir/deeper", "p")
    vim.fn.writefile({ "a" }, env.wc .. "/" .. rel)
    helpers.sh({ "svn", "add", "--parents", rel }, { cwd = env.wc })
    helpers.sh({ "svn", "commit", "-q", "-m", "r1" }, { cwd = env.wc })
    vim.fn.writefile({ "changed" }, env.wc .. "/" .. rel)
    local done, s = false, nil
    session.open(env.wc, function(_, sess)
      s = sess
      done = true
    end)
    assert.is_true(helpers.wait_for(function() return done end))
    workbench.open_session(s)
    local view = layout.valid "workbench"
    assert.is_truthy(view)
    assert.is_true(helpers.wait_for(function() return view.ctx and #view.ctx.line_items > 0 end))
    return view, rel
  end

  it("opens the list at 40% of the editor width", function()
    local view = open_wc_with_long_modified_path()
    assert.are.equal(math.max(20, math.floor(160 * 0.4)), vim.api.nvim_win_get_width(view.ctx.list_win))
  end)

  it("re-truncates the list when the list window width changes", function()
    local view, rel = open_wc_with_long_modified_path()
    local list_win = view.ctx.list_win
    assert.is_truthy(table.concat(vim.api.nvim_buf_get_lines(view.ctx.list_buf, 0, -1, false), "\n"):find(rel, 1, true))
    vim.api.nvim_win_set_width(list_win, 40)
    vim.api.nvim_exec_autocmds("WinResized", {})
    local lines = vim.api.nvim_buf_get_lines(view.ctx.list_buf, 0, -1, false)
    local text = table.concat(lines, "\n")
    assert.is_nil(text:find(rel, 1, true))
    assert.is_truthy(text:find("…", 1, true))
    for _, line in ipairs(lines) do
      assert.is_true(vim.fn.strdisplaywidth(line) <= 40)
    end
  end)
end)

describe("workbench open path", function()
  if not helpers.has_svn() then
    pending "svn/svnadmin not available"
    return
  end

  local orig_input, orig_notify

  before_each(function()
    orig_input = vim.ui.input
    orig_notify = vim.notify
  end)

  after_each(function()
    if orig_input then vim.ui.input = orig_input end
    if orig_notify then vim.notify = orig_notify end
    if layout.valid "workbench" then layout.close_view "workbench" end
    vim.cmd "silent! tabonly"
    vim.cmd "silent! only"
  end)

  local function open_workbench_at(path)
    local done, sess = false, nil
    session.open(path, function(_, s)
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

  local function make_repo()
    local env = helpers.create_repo()
    vim.fn.writefile({ "a" }, env.wc .. "/a.txt")
    helpers.sh({ "svn", "add", "a.txt" }, { cwd = env.wc })
    helpers.sh({ "svn", "commit", "-q", "-m", "r1" }, { cwd = env.wc })
    helpers.sh({ "svn", "update", "-q" }, { cwd = env.wc })
    return env
  end

  it("switches to the working copy of the entered path", function()
    local env = make_repo()
    vim.fn.mkdir(env.wc .. "/project", "p")
    local nested = env.wc .. "/project/script"
    helpers.sh({ "svn", "checkout", "-q", env.url, nested })

    local view = open_workbench_at(env.wc)
    vim.ui.input = function(_, cb) cb(nested .. "/a.txt") end
    vim.api.nvim_set_current_win(view.ctx.list_win)
    vim.api.nvim_feedkeys("S", "x", false)

    assert.is_true(helpers.wait_for(function()
      local v = layout.valid "workbench"
      return v and v.ctx and v.ctx.session
        and vim.uv.fs_realpath(v.ctx.session.root) == vim.uv.fs_realpath(nested)
    end))
  end)

  it("keeps the current view when the path belongs to the same working copy", function()
    local env = make_repo()
    local view = open_workbench_at(env.wc)

    local messages = {}
    vim.notify = function(msg) table.insert(messages, msg) end
    vim.ui.input = function(_, cb) cb(env.wc .. "/a.txt") end
    vim.api.nvim_set_current_win(view.ctx.list_win)
    vim.api.nvim_feedkeys("S", "x", false)

    assert.is_true(helpers.wait_for(function()
      for _, m in ipairs(messages) do
        if m:find("Already viewing this working copy", 1, true) then return true end
      end
      return false
    end))
    local v = layout.valid "workbench"
    assert.are.equal(vim.uv.fs_realpath(env.wc), vim.uv.fs_realpath(v.ctx.session.root))
  end)

  it("A toggles select all and clear", function()
    local env = make_repo()
    vim.fn.writefile({ "changed" }, env.wc .. "/a.txt")
    local view = open_workbench_at(env.wc)

    vim.api.nvim_set_current_win(view.ctx.list_win)
    vim.api.nvim_feedkeys("A", "x", false)
    assert.is_true(helpers.wait_for(function() return next(view.ctx.state.selected) ~= nil end))

    vim.api.nvim_feedkeys("A", "x", false)
    assert.is_true(helpers.wait_for(function() return next(view.ctx.state.selected) == nil end))
  end)
end)

describe("workbench nested working copies", function()
  after_each(function()
    if layout.valid "workbench" then layout.close_view "workbench" end
    vim.cmd "silent! tabonly"
    vim.cmd "silent! only"
  end)

  it("renders a nested working copies section", function()
    local sess = { root = "/wc", revision = 3 }
    local built = workbench.build_list(sess, {}, { selected = {}, collapsed = {} }, 100, {
      { path = "script", kind = "external" },
      { path = "script/openspec", kind = "ignored" },
      { path = "docs/superpowers", kind = "link", wcroot = "/other/wc" },
    })
    local text = table.concat(built.lines, "\n")
    assert.is_truthy(text:find("Nested working copies (3)", 1, true))
    assert.is_truthy(text:find("X  script", 1, true))
    assert.is_truthy(text:find("I  script/openspec", 1, true))
    assert.is_truthy(text:find("→  docs/superpowers", 1, true))
  end)

  it("switches to a nested checkout on <CR>", function()
    if not helpers.has_svn() then
      pending "svn/svnadmin not available"
      return
    end
    local env = helpers.create_repo()
    local other = helpers.create_repo()
    vim.fn.writefile({ "a" }, env.wc .. "/a.txt")
    helpers.sh({ "svn", "add", "a.txt" }, { cwd = env.wc })
    helpers.sh({ "svn", "commit", "-q", "-m", "r1" }, { cwd = env.wc })
    helpers.sh({ "svn", "update", "-q" }, { cwd = env.wc })
    helpers.sh({ "svn", "checkout", "-q", other.url, env.wc .. "/nested" })

    local done, sess = false, nil
    session.open(env.wc, function(_, s)
      sess = s
      done = true
    end)
    assert.is_true(helpers.wait_for(function() return done end))
    workbench.open_session(sess)
    local view = layout.valid "workbench"
    assert.is_truthy(view)
    assert.is_true(helpers.wait_for(function() return view.ctx and view.ctx.nested and #view.ctx.nested > 0 end))

    local row
    for i, it in ipairs(view.ctx.line_items) do
      if it.kind == "nested" and it.nested.path == "nested" then
        row = i
        break
      end
    end
    assert.is_truthy(row)
    vim.api.nvim_set_current_win(view.ctx.list_win)
    vim.api.nvim_win_set_cursor(view.ctx.list_win, { row, 0 })
    vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes("<CR>", true, false, true), "x", false)
    assert.is_true(helpers.wait_for(function()
      local v = layout.valid "workbench"
      return v and v.ctx and v.ctx.session
        and vim.uv.fs_realpath(v.ctx.session.root) == vim.uv.fs_realpath(env.wc .. "/nested")
    end))
  end)

  it("A does not select ignored entries", function()
    if not helpers.has_svn() then
      pending "svn/svnadmin not available"
      return
    end
    local env = helpers.create_repo()
    vim.fn.writefile({ "a" }, env.wc .. "/a.txt")
    helpers.sh({ "svn", "add", "a.txt" }, { cwd = env.wc })
    helpers.sh({ "svn", "commit", "-q", "-m", "r1" }, { cwd = env.wc })
    vim.fn.writefile({ "changed" }, env.wc .. "/a.txt")
    vim.fn.writefile({ "junk" }, env.wc .. "/junk.txt")
    helpers.sh({ "svn", "propset", "svn:ignore", "junk.txt", "." }, { cwd = env.wc })

    local done, sess = false, nil
    session.open(env.wc, function(_, s)
      sess = s
      done = true
    end)
    assert.is_true(helpers.wait_for(function() return done end))
    workbench.open_session(sess)
    local view = layout.valid "workbench"
    assert.is_true(helpers.wait_for(function() return view.ctx and #view.ctx.line_items > 0 end))

    vim.api.nvim_set_current_win(view.ctx.list_win)
    vim.api.nvim_feedkeys("A", "x", false)
    assert.is_true(helpers.wait_for(function() return view.ctx.state.selected["a.txt"] ~= nil end))
    assert.is_nil(view.ctx.state.selected["junk.txt"])
  end)
end)

describe("workbench nested world", function()
  after_each(function()
    if layout.valid "workbench" then layout.close_view "workbench" end
    vim.cmd "silent! tabonly"
    vim.cmd "silent! only"
  end)

  it("routes previews through the owning working copy", function()
    local actions = require "svn.actions"
    local render = require "svn.ui.render"
    local orig = actions.diff_path
    local captured
    actions.diff_path = function(session, path, cb)
      captured = { session = session, path = path }
      cb { code = 0, stdout = "" }
    end
    local buf = render.scratch("preview-routing", { readonly = true })
    local owner = { root = "/other" }
    local ok, err = pcall(workbench.preview, { diff_buf = buf, preview_gen = 0 }, {
      item = "modified",
      path = "~/other/f.lua",
      local_path = "f.lua",
      owner = owner,
    })
    actions.diff_path = orig
    assert.is_true(ok, tostring(err))
    assert.are.equal(owner, captured.session)
    assert.are.equal("f.lua", captured.path)
    vim.api.nvim_buf_delete(buf, { force = true })
  end)

  it("merges changes from ignored and symlinked working copies", function()
    if not helpers.has_svn() then
      pending "svn/svnadmin not available"
      return
    end
    local env = helpers.create_repo()
    local other = helpers.create_repo()
    local third = helpers.create_repo()
    for _, spec in ipairs { { env, "a.txt" }, { other, "b.txt" }, { third, "c.txt" } } do
      local e, name = spec[1], spec[2]
      vim.fn.writefile({ "base" }, e.wc .. "/" .. name)
      helpers.sh({ "svn", "add", name }, { cwd = e.wc })
      helpers.sh({ "svn", "commit", "-q", "-m", "init " .. name }, { cwd = e.wc })
      helpers.sh({ "svn", "update", "-q" }, { cwd = e.wc })
    end
    helpers.sh({ "svn", "checkout", "-q", other.url, env.wc .. "/nested" })
    helpers.sh({ "svn", "propset", "svn:ignore", "nested", "." }, { cwd = env.wc })
    vim.uv.fs_symlink(third.wc, env.wc .. "/link")
    vim.uv.fs_symlink(third.wc, env.wc .. "/link2")
    vim.fn.writefile({ "changed" }, env.wc .. "/a.txt")
    vim.fn.writefile({ "changed" }, env.wc .. "/nested/b.txt")
    vim.fn.writefile({ "changed" }, third.wc .. "/c.txt")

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

    local by_path, c_entries = {}, {}
    for _, e in ipairs(view.ctx.entries) do
      by_path[e.path] = e
      if e.local_path == "c.txt" then table.insert(c_entries, e) end
    end
    assert.are.equal(vim.uv.fs_realpath(env.wc), vim.uv.fs_realpath(by_path["a.txt"].owner.root))
    assert.are.equal(vim.uv.fs_realpath(env.wc .. "/nested"), vim.uv.fs_realpath(by_path["nested/b.txt"].owner.root))
    assert.are.equal(1, #c_entries)
    assert.are.equal(vim.uv.fs_realpath(third.wc), vim.uv.fs_realpath(c_entries[1].owner.root))
    local outside = vim.fn.fnamemodify(c_entries[1].owner.root .. "/c.txt", ":~")
    assert.are.equal(outside, c_entries[1].path)

    local link_row
    for i, it in ipairs(view.ctx.line_items) do
      if it.kind == "nested" and it.nested.path == "link" then
        link_row = i
        break
      end
    end
    assert.is_truthy(link_row)
    vim.api.nvim_set_current_win(view.ctx.list_win)
    vim.api.nvim_win_set_cursor(view.ctx.list_win, { link_row, 0 })
    vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes("<CR>", true, false, true), "x", false)
    assert.is_true(helpers.wait_for(function()
      local v = layout.valid "workbench"
      return v and v.ctx and v.ctx.session
        and vim.uv.fs_realpath(v.ctx.session.root) == vim.uv.fs_realpath(third.wc)
    end))
  end)
end)

describe("workbench diff pane keys", function()
  if not helpers.has_svn() then
    pending "svn/svnadmin not available"
    return
  end

  after_each(function()
    if layout.valid "workbench" then layout.close_view "workbench" end
    vim.cmd "silent! tabonly"
    vim.cmd "silent! only"
  end)

  it("maps help and close keys on the diff buffer", function()
    local env = helpers.create_repo()
    vim.fn.writefile({ "a" }, env.wc .. "/a.txt")
    helpers.sh({ "svn", "add", "a.txt" }, { cwd = env.wc })
    helpers.sh({ "svn", "commit", "-q", "-m", "r1" }, { cwd = env.wc })
    vim.fn.writefile({ "changed" }, env.wc .. "/a.txt")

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

    local maps = {}
    for _, m in ipairs(vim.api.nvim_buf_get_keymap(view.ctx.diff_buf, "n")) do
      maps[m.lhs] = true
    end
    assert.is_truthy(maps["q"])
    assert.is_truthy(maps["?"])
    assert.is_truthy(maps["<Tab>"])

    vim.api.nvim_set_current_win(view.ctx.diff_win)
    vim.api.nvim_feedkeys("q", "x", false)
    assert.is_true(helpers.wait_for(function() return layout.valid "workbench" == nil end))
  end)
end)

describe("workbench property changes section", function()
  it("renders props-modified entries as a P section", function()
    local sess = { root = "/wc", revision = 3 }
    local entries = {
      { path = "a.txt", item = "normal", props = "modified", props_modified = true, letter = "M" },
    }
    local built = workbench.build_list(sess, entries, { selected = {}, collapsed = {} }, 80)
    local text = table.concat(built.lines, "\n")
    assert.is_truthy(text:find("Property changes (1)", 1, true))
    assert.is_truthy(text:find("P  a.txt", 1, true))
    local found = false
    for _, it in ipairs(built.items) do
      if it.kind == "prop" and it.entry.path == "a.txt" then found = true end
    end
    assert.is_true(found)
  end)
end)
