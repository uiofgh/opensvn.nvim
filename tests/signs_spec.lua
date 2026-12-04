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
    assert.is_true(config.get().keymaps.signs)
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
  local fallbacks = { "gb18030", "gbk" }

  it("decodes utf-8 and strips CRLF/BOM", function()
    assert.are.same({ "a", "b" }, signs.decode_base("a\nb\n", fallbacks))
    assert.are.same({ "a", "b" }, signs.decode_base("a\r\nb\r\n", fallbacks))
    assert.are.same({ "x" }, signs.decode_base("\239\187\191x\n", fallbacks))
    assert.are.same({}, signs.decode_base("", fallbacks))
    assert.are.same({ "" }, signs.decode_base("\n", fallbacks))
    assert.are.same({ "a", "" }, signs.decode_base("a\n\n", fallbacks))
  end)

  it("decodes GBK bytes", function()
    local gbk = vim.fn.iconv("测试修改", "utf-8", "gbk")
    assert.are.same({ "测试修改" }, signs.decode_base(gbk .. "\n", fallbacks))
  end)

  it("rejects binary content", function()
    local lines, reason = signs.decode_base("a\0b", fallbacks)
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
