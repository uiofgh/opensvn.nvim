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
