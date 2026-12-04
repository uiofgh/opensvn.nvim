local config = require "svn.config"
local highlights = require "svn.ui.highlights"

describe("signs config", function()
  it("provides sign defaults", function()
    config.setup()
    local s = config.get().signs
    assert.is_true(s.enable)
    assert.are.equal(150, s.delay_ms)
    assert.are.equal(40000, s.max_file_length)
    assert.are.equal(6, s.priority)
    assert.is_false(s.numhl)
    assert.is_false(s.linehl)
    assert.are.equal("│", s.glyphs.add)
    assert.are.equal("│", s.glyphs.change)
    assert.are.equal("~", s.glyphs.delete)
    assert.are.equal("~", s.glyphs.topdelete)
    assert.are.equal("~", s.glyphs.changedelete)
  end)
end)

describe("signs highlights", function()
  it("defines sign, numhl and linehl groups and relinks on ColorScheme", function()
    highlights.setup()
    for _, name in ipairs {
      "SvnSignAdd",
      "SvnSignChange",
      "SvnSignDelete",
      "SvnSignTopDelete",
      "SvnSignChangeDelete",
      "SvnSignAddNr",
      "SvnSignDeleteNr",
      "SvnSignAddLn",
      "SvnSignDeleteLn",
    } do
      assert.are.equal(1, vim.fn.hlexists(name), name .. " should exist")
    end
    assert.are.equal("Added", vim.api.nvim_get_hl(0, { name = "SvnSignAdd" }).link)
    assert.are.equal("DiffAdd", vim.api.nvim_get_hl(0, { name = "SvnSignAddLn" }).link)

    vim.api.nvim_set_hl(0, "SvnSignAdd", { fg = 0x112233 })
    vim.api.nvim_exec_autocmds("ColorScheme", {})
    assert.are.equal("Added", vim.api.nvim_get_hl(0, { name = "SvnSignAdd" }).link)
  end)
end)

local signs = require "svn.signs"

describe("svn.signs.join_lines", function()
  it("preserves line counts", function()
    assert.are.equal("", signs.join_lines {})
    assert.are.equal("\n", signs.join_lines { "" })
    assert.are.equal("a\nb\n", signs.join_lines { "a", "b" })
    assert.are.equal("a\n\n", signs.join_lines { "a", "" })
  end)
end)

describe("svn.signs.decode_base", function()
  it("decodes utf-8 and strips CRLF/BOM", function()
    assert.are.same({ "a", "b" }, signs.decode_base("a\nb\n", "utf-8"))
    assert.are.same({ "a", "b" }, signs.decode_base("a\r\nb\r\n", "utf-8"))
    assert.are.same({ "x" }, signs.decode_base("\239\187\191x\n", "utf-8"))
    assert.are.same({}, signs.decode_base("", "utf-8"))
    assert.are.same({ "" }, signs.decode_base("\n", "utf-8"))
    assert.are.same({ "a", "" }, signs.decode_base("a\n\n", "utf-8"))
  end)

  it("decodes GBK bytes with the buffer fileencoding", function()
    local gbk = vim.fn.iconv("测试修改", "utf-8", "gbk")
    assert.are.same({ "测试修改" }, signs.decode_base(gbk .. "\n", "cp936"))
    assert.are.same({ "测试修改" }, signs.decode_base(gbk .. "\n", "gbk"))
  end)

  it("keeps raw bytes when fileencoding is empty", function()
    local gbk = vim.fn.iconv("测试修改", "utf-8", "gbk")
    assert.are.same({ gbk }, signs.decode_base(gbk .. "\n", ""))
  end)

  it("rejects invalid utf-8 when fileencoding is utf-8", function()
    local lines, reason = signs.decode_base("a\255b\n", "utf-8")
    assert.is_nil(lines)
    assert.are.equal("undecodable", reason)
  end)

  it("rejects binary content", function()
    local lines, reason = signs.decode_base("a\0b", "utf-8")
    assert.is_nil(lines)
    assert.are.equal("binary", reason)
  end)
end)

describe("svn.signs.signs_from_hunks", function()
  it("maps add hunks", function()
    assert.are.same({ [2] = "add" }, signs.signs_from_hunks({ { 1, 0, 2, 1 } }, 3))
    assert.are.same({ [3] = "add" }, signs.signs_from_hunks({ { 2, 0, 3, 1 } }, 3))
    assert.are.same({ [1] = "add" }, signs.signs_from_hunks({ { 0, 0, 1, 1 } }, 3))
  end)

  it("maps change and changedelete hunks", function()
    assert.are.same({ [2] = "change" }, signs.signs_from_hunks({ { 2, 1, 2, 1 } }, 3))
    assert.are.same({ [2] = "changedelete" }, signs.signs_from_hunks({ { 2, 2, 2, 1 } }, 3))
  end)

  it("maps delete hunks, clamping at EOF", function()
    assert.are.same({ [2] = "delete" }, signs.signs_from_hunks({ { 2, 1, 1, 0 } }, 3))
    assert.are.same({ [1] = "delete" }, signs.signs_from_hunks({ { 2, 1, 1, 0 } }, 1))
    assert.are.same({ [1] = "topdelete" }, signs.signs_from_hunks({ { 1, 1, 0, 0 } }, 2))
    assert.are.same({ [1] = "topdelete" }, signs.signs_from_hunks({ { 1, 2, 0, 0 } }, 1))
  end)

  it("handles multiple hunks and empty input", function()
    assert.are.same({ [1] = "change", [5] = "add" }, signs.signs_from_hunks({ { 1, 1, 1, 1 }, { 4, 0, 5, 1 } }, 5))
    assert.are.same({}, signs.signs_from_hunks({}, 5))
  end)
end)

describe("svn.signs.hunk_edit", function()
  it("deletes added lines", function()
    assert.are.same(
      { start = 1, end_ = 2, replacement = {} },
      signs.hunk_edit({ 1, 0, 2, 1 }, { "a", "c" })
    )
  end)

  it("inserts deleted base lines", function()
    assert.are.same(
      { start = 1, end_ = 1, replacement = { "b" } },
      signs.hunk_edit({ 2, 1, 1, 0 }, { "a", "b", "c" })
    )
    assert.are.same(
      { start = 0, end_ = 0, replacement = { "a" } },
      signs.hunk_edit({ 1, 1, 0, 0 }, { "a", "b" })
    )
  end)

  it("replaces changed lines with base lines", function()
    assert.are.same(
      { start = 1, end_ = 2, replacement = { "b" } },
      signs.hunk_edit({ 2, 1, 2, 1 }, { "a", "b", "c" })
    )
    assert.are.same(
      { start = 1, end_ = 2, replacement = { "b", "c" } },
      signs.hunk_edit({ 2, 2, 2, 1 }, { "a", "b", "c" })
    )
  end)
end)

describe("svn.signs.preview_text", function()
  it("renders a change hunk with real line numbers", function()
    local lines = signs.preview_text(
      { "a", "b", "c" },
      { "a", "x", "c" },
      { 2, 1, 2, 1 },
      "f.txt"
    )
    assert.are.same({
      "Index: f.txt",
      "--- f.txt\tBASE",
      "+++ f.txt\tworking",
      "@@ -2,1 +2,1 @@",
      "-b",
      "+x",
    }, lines)
  end)

  it("renders an add hunk", function()
    local lines = signs.preview_text(
      { "a", "c" },
      { "a", "b", "c" },
      { 1, 0, 2, 1 },
      "f.txt"
    )
    assert.are.equal("@@ -1,0 +2,1 @@", lines[4])
    assert.are.equal("+b", lines[5])
  end)

  it("renders a delete hunk", function()
    local lines = signs.preview_text(
      { "a", "b", "c" },
      { "a", "c" },
      { 2, 1, 1, 0 },
      "f.txt"
    )
    assert.are.equal("@@ -2,1 +1,0 @@", lines[4])
    assert.are.equal("-b", lines[5])
  end)
end)

local helpers = require "tests.helpers"

local function base_repo_file(lines)
  local env = helpers.create_repo()
  vim.fn.writefile(lines, env.wc .. "/f.txt")
  helpers.sh({ "svn", "add", "f.txt" }, { cwd = env.wc })
  helpers.sh({ "svn", "commit", "-q", "-m", "base" }, { cwd = env.wc })
  helpers.sh({ "svn", "update", "-q" }, { cwd = env.wc })
  return env
end

local function attach_file(path)
  local buf = vim.fn.bufadd(path)
  vim.fn.bufload(buf)
  signs.attach(buf)
  assert.is_true(helpers.wait_for(function()
    local st = signs.state(buf)
    return st and st.base_state ~= "loading" and st.base_state ~= "idle"
  end))
  return buf
end

local function ns_marks(buf)
  return vim.api.nvim_buf_get_extmarks(buf, vim.api.nvim_create_namespace "svn-signs", 0, -1, { details = true })
end

describe("svn.signs engine", function()
  if not helpers.has_svn() then
    pending "svn/svnadmin not available"
    return
  end

  local bufs = {}

  after_each(function()
    for _, b in ipairs(bufs) do
      if vim.api.nvim_buf_is_valid(b) then vim.api.nvim_buf_delete(b, { force = true }) end
    end
    bufs = {}
  end)

  it("attaches, loads BASE, and shows no signs for unchanged files", function()
    local env = base_repo_file { "a", "b", "c" }
    local buf = attach_file(env.wc .. "/f.txt")
    table.insert(bufs, buf)
    local st = signs.state(buf)
    assert.are.equal("ready", st.base_state)
    assert.are.same({ "a", "b", "c" }, st.base)
    assert.are.same({}, st.marks)
    assert.are.equal(0, #ns_marks(buf))
  end)

  it("updates signs live after buffer edits", function()
    local env = base_repo_file { "a", "b", "c" }
    local buf = attach_file(env.wc .. "/f.txt")
    table.insert(bufs, buf)

    vim.api.nvim_buf_set_lines(buf, 1, 2, false, { "B" })
    assert.is_true(helpers.wait_for(function()
      local st = signs.state(buf)
      return st and st.marks[2] == "change"
    end))

    local marks = ns_marks(buf)
    assert.are.equal(1, #marks)
    assert.are.equal("│", vim.trim(marks[1][4].sign_text))
    assert.are.equal("SvnSignChange", marks[1][4].sign_hl_group)
  end)

  it("maps added and deleted lines", function()
    local env = base_repo_file { "a", "b", "c" }
    local buf = attach_file(env.wc .. "/f.txt")
    table.insert(bufs, buf)

    vim.api.nvim_buf_set_lines(buf, 3, 3, false, { "d" })
    assert.is_true(helpers.wait_for(function()
      local st = signs.state(buf)
      return st and st.marks[4] == "add"
    end))

    vim.api.nvim_buf_set_lines(buf, 1, 2, false, {})
    assert.is_true(helpers.wait_for(function()
      local st = signs.state(buf)
      return st and st.marks[2] == "delete"
    end))
  end)

  it("skips unversioned files", function()
    local env = helpers.create_repo()
    vim.fn.writefile({ "x" }, env.wc .. "/u.txt")
    local buf = attach_file(env.wc .. "/u.txt")
    table.insert(bufs, buf)
    assert.are.equal("unavailable", signs.state(buf).base_state)
    assert.are.equal(0, #ns_marks(buf))
  end)

  it("skips binary files", function()
    local env = helpers.create_repo()
    helpers.sh({ "sh", "-c", "printf 'a\\0b' > bin.dat" }, { cwd = env.wc })
    helpers.sh({ "svn", "add", "bin.dat" }, { cwd = env.wc })
    helpers.sh({ "svn", "commit", "-q", "-m", "bin" }, { cwd = env.wc })
    local buf = attach_file(env.wc .. "/bin.dat")
    table.insert(bufs, buf)
    assert.are.equal("binary", signs.state(buf).base_state)
    assert.are.equal(0, #ns_marks(buf))
  end)

  it("does not flag keyword/eol-style files that are unchanged", function()
    local env = helpers.create_repo()
    local path = env.wc .. "/k.txt"
    helpers.sh({ "sh", "-c", "printf 'top\\n$Revision$\\nmid\\n' > k.txt" }, { cwd = env.wc })
    helpers.sh({ "svn", "add", "k.txt" }, { cwd = env.wc })
    helpers.sh({ "svn", "propset", "-q", "svn:keywords", "Revision", "k.txt" }, { cwd = env.wc })
    helpers.sh({ "svn", "propset", "-q", "svn:eol-style", "CRLF", "k.txt" }, { cwd = env.wc })
    helpers.sh({ "svn", "commit", "-q", "-m", "keywords" }, { cwd = env.wc })
    vim.fn.delete(path)
    helpers.sh({ "svn", "update", "-q" }, { cwd = env.wc })
    local buf = attach_file(path)
    table.insert(bufs, buf)
    assert.are.equal("ready", signs.state(buf).base_state)
    assert.are.same({}, signs.state(buf).marks)
    assert.are.equal(0, #ns_marks(buf))
  end)

  it("keeps GBK buffers writable after resetting a hunk", function()
    local old_fencs = vim.o.fencs
    vim.o.fencs = "utf-8,gbk"
    local env = helpers.create_repo()
    local path = env.wc .. "/g.txt"
    local gbk = vim.fn.iconv("第一行\n第二行\n第三行\n", "utf-8", "gbk")
    vim.fn.writefile(vim.split(gbk:gsub("\n$", ""), "\n", { plain = true }), path)
    helpers.sh({ "svn", "add", "g.txt" }, { cwd = env.wc })
    helpers.sh({ "svn", "commit", "-q", "-m", "gbk" }, { cwd = env.wc })
    helpers.sh({ "svn", "update", "-q" }, { cwd = env.wc })
    local buf = attach_file(path)
    table.insert(bufs, buf)
    vim.o.fencs = old_fencs
    local fenc = vim.bo[buf].fileencoding
    assert.is_truthy(fenc ~= "" and fenc ~= "utf-8")
    vim.api.nvim_set_current_buf(buf)
    vim.api.nvim_buf_set_lines(buf, 1, 2, false, { "第二行修改" })
    assert.is_true(helpers.wait_for(function()
      local st = signs.state(buf)
      return st and st.marks[2] == "change"
    end))
    vim.api.nvim_win_set_cursor(0, { 2, 0 })
    signs.reset_hunk(buf)
    local ok, err = pcall(vim.cmd, "write")
    assert.is_true(ok, tostring(err))
    local written = table.concat(vim.fn.readfile(path), "\n")
    assert.are.equal("第一行\n第二行\n第三行", vim.fn.iconv(written, fenc, "utf-8"))
    vim.api.nvim_buf_delete(buf, { force = true })
  end)

  it("toggles numhl/linehl and the signs layer", function()
    local env = base_repo_file { "a", "b", "c" }
    local buf = attach_file(env.wc .. "/f.txt")
    table.insert(bufs, buf)
    vim.api.nvim_buf_set_lines(buf, 1, 2, false, { "B" })
    assert.is_true(helpers.wait_for(function()
      local st = signs.state(buf)
      return st and st.marks[2] == "change"
    end))

    signs.set_layer(buf, "numhl", true)
    local marks = ns_marks(buf)
    assert.are.equal("SvnSignChangeNr", marks[1][4].number_hl_group)

    signs.set_layer(buf, "linehl", true)
    marks = ns_marks(buf)
    assert.are.equal("SvnSignChangeLn", marks[1][4].line_hl_group)

    assert.is_false(signs.set_layer(buf, "signs", false))
    assert.are.equal(0, #ns_marks(buf))
    assert.is_true(signs.set_layer(buf, "signs", true))
    assert.is_true(helpers.wait_for(function() return #ns_marks(buf) == 1 end))
  end)
end)

describe("svn.signs lifecycle", function()
  if not helpers.has_svn() then
    pending "svn/svnadmin not available"
    return
  end

  it("refresh() reports why a file cannot show signs", function()
    local env = helpers.create_repo()
    vim.fn.writefile({ "x" }, env.wc .. "/u.txt")
    local buf = vim.fn.bufadd(env.wc .. "/u.txt")
    vim.fn.bufload(buf)
    local reason
    signs.refresh(buf, function(r) reason = r end)
    assert.is_true(helpers.wait_for(function() return reason ~= nil end))
    assert.are.equal("unavailable", reason)
    vim.api.nvim_buf_delete(buf, { force = true })
  end)

  it("invalidate() refetches BASE for matching buffers", function()
    local env = base_repo_file { "a", "b", "c" }
    local buf = attach_file(env.wc .. "/f.txt")
    vim.api.nvim_set_current_buf(buf)
    local before = signs.state(buf).generation
    signs.invalidate { path = env.wc .. "/f.txt" }
    assert.is_true(helpers.wait_for(function()
      local st = signs.state(buf)
      return st and st.generation > before and st.base_state == "ready"
    end))
    vim.api.nvim_buf_delete(buf, { force = true })
  end)

  it("install() attaches eligible buffers and reacts to writes", function()
    local env = base_repo_file { "a", "b", "c" }
    local buf = vim.fn.bufadd(env.wc .. "/f.txt")
    vim.fn.bufload(buf)
    vim.api.nvim_set_current_buf(buf)
    signs.install()
    signs.attach(buf)
    assert.is_true(helpers.wait_for(function()
      local st = signs.state(buf)
      return st and st.base_state == "ready"
    end))
    vim.api.nvim_buf_set_lines(buf, 0, 1, false, { "A" })
    vim.cmd "silent write"
    assert.is_true(helpers.wait_for(function()
      local st = signs.state(buf)
      return st and st.marks[1] == "change"
    end))
    vim.api.nvim_buf_delete(buf, { force = true })
  end)
end)

describe("svn.signs navigation", function()
  if not helpers.has_svn() then
    pending "svn/svnadmin not available"
    return
  end

  it("jumps to the next/previous hunk with wrap-around", function()
    local env = base_repo_file { "1", "2", "3", "4", "5", "6", "7", "8", "9", "10" }
    local buf = attach_file(env.wc .. "/f.txt")
    vim.api.nvim_set_current_buf(buf)
    vim.api.nvim_buf_set_lines(buf, 1, 2, false, { "two" })
    vim.api.nvim_buf_set_lines(buf, 7, 8, false, { "eight" })
    assert.is_true(helpers.wait_for(function()
      local st = signs.state(buf)
      return st and #st.hunks == 2
    end))
    local lines = signs.state(buf).mark_lines
    assert.are.equal(2, #lines)
    vim.api.nvim_win_set_cursor(0, { 1, 0 })
    signs.nav_hunk(buf, 1, 1)
    assert.are.equal(lines[1], vim.api.nvim_win_get_cursor(0)[1])
    signs.nav_hunk(buf, 1, 1)
    assert.are.equal(lines[2], vim.api.nvim_win_get_cursor(0)[1])
    signs.nav_hunk(buf, 1, 1) -- wraps
    assert.are.equal(lines[1], vim.api.nvim_win_get_cursor(0)[1])
    signs.nav_hunk(buf, -1, 1) -- wraps backwards
    assert.are.equal(lines[2], vim.api.nvim_win_get_cursor(0)[1])
    vim.api.nvim_buf_delete(buf, { force = true })
  end)
end)

describe("svn.signs preview and reset", function()
  if not helpers.has_svn() then
    pending "svn/svnadmin not available"
    return
  end

  it("opens a floating unified diff for the hunk under the cursor", function()
    local env = base_repo_file { "a", "b", "c" }
    local buf = attach_file(env.wc .. "/f.txt")
    vim.api.nvim_set_current_buf(buf)
    vim.api.nvim_buf_set_lines(buf, 1, 2, false, { "x" })
    assert.is_true(helpers.wait_for(function()
      local st = signs.state(buf)
      return st and st.marks[2] == "change"
    end))
    vim.api.nvim_win_set_cursor(0, { 2, 0 })
    signs.preview_hunk(buf)
    local win = vim.api.nvim_get_current_win()
    local cfg = vim.api.nvim_win_get_config(win)
    assert.are.equal("editor", cfg.relative)
    local pbuf = vim.api.nvim_win_get_buf(win)
    assert.are.equal("diff", vim.bo[pbuf].filetype)
    local content = table.concat(vim.api.nvim_buf_get_lines(pbuf, 0, -1, false), "\n")
    assert.is_truthy(content:find("@@ -2,1 +2,1 @@", 1, true))
    assert.is_truthy(content:find("-b", 1, true))
    assert.is_truthy(content:find("+x", 1, true))
    vim.api.nvim_win_close(win, true)
    vim.api.nvim_buf_delete(buf, { force = true })
  end)

  it("notifies when the cursor is not on a hunk", function()
    local env = base_repo_file { "a", "b", "c" }
    local buf = attach_file(env.wc .. "/f.txt")
    vim.api.nvim_set_current_buf(buf)
    local notes = {}
    local orig = vim.notify
    vim.notify = function(msg) table.insert(notes, msg) end
    vim.api.nvim_win_set_cursor(0, { 3, 0 })
    signs.preview_hunk(buf)
    vim.notify = orig
    assert.is_true(#notes > 0)
    assert.is_truthy(notes[1]:find("No hunk at cursor", 1, true))
    assert.is_truthy(notes[1]:find("line 3", 1, true))
    vim.api.nvim_buf_delete(buf, { force = true })
  end)

  it("uses the cursor of the window showing the buffer", function()
    local env = base_repo_file { "a", "b", "c" }
    local buf = attach_file(env.wc .. "/f.txt")
    vim.api.nvim_set_current_buf(buf)
    vim.api.nvim_buf_set_lines(buf, 1, 2, false, { "x" })
    assert.is_true(helpers.wait_for(function()
      local st = signs.state(buf)
      return st and st.marks[2] == "change"
    end))
    vim.cmd "split"
    local top = vim.api.nvim_get_current_win()
    vim.api.nvim_win_set_cursor(top, { 1, 0 })
    vim.cmd "wincmd j"
    local bottom = vim.api.nvim_get_current_win()
    assert.are_not.equal(top, bottom)
    vim.api.nvim_win_set_cursor(bottom, { 2, 0 })
    signs.preview_hunk(buf)
    local cfg = vim.api.nvim_win_get_config(0)
    assert.are.equal("editor", cfg.relative)
    vim.api.nvim_win_close(0, true)
    vim.cmd "only"
    vim.api.nvim_buf_delete(buf, { force = true })
  end)

  it("resets the hunk under the cursor and can be undone", function()
    local env = base_repo_file { "a", "b", "c" }
    local buf = attach_file(env.wc .. "/f.txt")
    vim.api.nvim_set_current_buf(buf)
    vim.api.nvim_buf_set_lines(buf, 1, 2, false, { "x" })
    assert.is_true(helpers.wait_for(function()
      local st = signs.state(buf)
      return st and st.marks[2] == "change"
    end))
    vim.api.nvim_win_set_cursor(0, { 2, 0 })
    signs.reset_hunk(buf)
    assert.are.same({ "a", "b", "c" }, vim.api.nvim_buf_get_lines(buf, 0, -1, false))
    vim.cmd "undo"
    assert.are.same({ "a", "x", "c" }, vim.api.nvim_buf_get_lines(buf, 0, -1, false))
    vim.api.nvim_buf_delete(buf, { force = true })
  end)

  it("reinserts deleted lines when resetting a delete hunk", function()
    local env = base_repo_file { "a", "b", "c" }
    local buf = attach_file(env.wc .. "/f.txt")
    vim.api.nvim_set_current_buf(buf)
    vim.api.nvim_buf_set_lines(buf, 1, 2, false, {})
    assert.is_true(helpers.wait_for(function()
      local st = signs.state(buf)
      return st and st.marks[2] == "delete"
    end))
    vim.api.nvim_win_set_cursor(0, { 2, 0 })
    signs.reset_hunk(buf)
    assert.are.same({ "a", "b", "c" }, vim.api.nvim_buf_get_lines(buf, 0, -1, false))
    vim.api.nvim_buf_delete(buf, { force = true })
  end)

  it("flushes pending edits before resetting", function()
    local env = base_repo_file { "a", "b", "c" }
    local buf = attach_file(env.wc .. "/f.txt")
    vim.api.nvim_set_current_buf(buf)
    vim.api.nvim_buf_set_lines(buf, 1, 2, false, { "x" })
    vim.api.nvim_win_set_cursor(0, { 2, 0 })
    -- Intentionally no wait: reset must flush the pending debounce first.
    signs.reset_hunk(buf)
    assert.are.same({ "a", "b", "c" }, vim.api.nvim_buf_get_lines(buf, 0, -1, false))
    vim.api.nvim_buf_delete(buf, { force = true })
  end)

  it("resets the whole buffer to BASE", function()
    local env = base_repo_file { "a", "b", "c" }
    local buf = attach_file(env.wc .. "/f.txt")
    vim.api.nvim_set_current_buf(buf)
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, { "x", "y" })
    vim.api.nvim_buf_set_lines(buf, 2, 2, false, { "z" })
    signs.reset_buffer(buf)
    assert.are.same({ "a", "b", "c" }, vim.api.nvim_buf_get_lines(buf, 0, -1, false))
    vim.cmd "undo"
    assert.are.same({ "x", "y", "z" }, vim.api.nvim_buf_get_lines(buf, 0, -1, false))
    vim.api.nvim_buf_delete(buf, { force = true })
  end)

  it("refuses to reset a read-only buffer", function()
    local env = base_repo_file { "a", "b", "c" }
    local buf = attach_file(env.wc .. "/f.txt")
    vim.api.nvim_set_current_buf(buf)
    vim.api.nvim_buf_set_lines(buf, 1, 2, false, { "x" })
    assert.is_true(helpers.wait_for(function()
      local st = signs.state(buf)
      return st and st.marks[2] == "change"
    end))
    vim.api.nvim_win_set_cursor(0, { 2, 0 })
    vim.bo[buf].modifiable = false
    local notes = {}
    local orig = vim.notify
    vim.notify = function(msg) table.insert(notes, msg) end
    signs.reset_hunk(buf)
    vim.notify = orig
    vim.bo[buf].modifiable = true
    assert.are.same({ "a", "x", "c" }, vim.api.nvim_buf_get_lines(buf, 0, -1, false))
    assert.is_true(#notes > 0)
    assert.is_truthy(notes[1]:find("not modifiable", 1, true))
    vim.api.nvim_buf_delete(buf, { force = true })
  end)
end)
