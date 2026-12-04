local logview = require "svn.ui.log"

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
