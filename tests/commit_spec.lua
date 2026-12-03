local commit = require "svn.ui.commit"

describe("commit.manifest_lines", function()
  it("lists files with statuses and count", function()
    local lines = commit.manifest_lines {
      { path = "a.c", letter = "M" },
      { path = "b.c", letter = "A" },
    }
    assert.is_truthy(lines[1]:find("Commit 2 file", 1, true))
    assert.is_truthy(table.concat(lines, "\n"):find("M  a.c", 1, true))
  end)
end)

describe("commit.normalize_message", function()
  it("trims trailing whitespace and empty lines", function()
    assert.are.equal("hello\nworld", commit.normalize_message { "hello", "world", "", "  " })
  end)
end)
