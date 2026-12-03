local render = require "svn.ui.render"

describe("ui.render", function()
  it("escapes percent signs in winbar strings", function()
    assert.are.equal("100%% done", render.escape_winbar "100% done")
  end)

  it("truncates paths in the middle", function()
    local out = render.truncate_middle("src/very/deep/path/to/file.c", 20)
    assert.is_true(vim.fn.strdisplaywidth(out) <= 20)
    assert.is_truthy(out:find("file.c", 1, true))
  end)

  it("builds lines and extmark highlights", function()
    local built = render.build_lines {
      { text = "hello", hl = "SvnHeader" },
      "plain",
    }
    assert.are.same({ "hello", "plain" }, built.lines)
    assert.are.equal("SvnHeader", built.highlights[1].group)
  end)

  it("splits CRLF output without trailing empty line", function()
    assert.are.same({ "a", "b" }, render.split_lines "a\r\nb\r\n")
  end)
end)
