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

describe("commit.history_items", function()
  it("keeps newest-first order, dedupes messages and formats labels", function()
    local items = commit.history_items {
      { revision = 12, author = "alice", message = "#100 first" },
      { revision = 11, author = "bob", message = "#99 second" },
      { revision = 10, author = "malory", message = "#100 first" },
      { revision = 9, author = "alice", message = "" },
    }
    assert.are.equal(2, #items)
    assert.are.equal("r12 alice · #100 first", items[1].label)
    assert.are.equal("#100 first", items[1].message)
    assert.are.equal("r11 bob · #99 second", items[2].label)
    assert.are.equal("#99 second", items[2].message)
  end)

  it("uses ? for a missing author and keeps multiline messages whole", function()
    local items = commit.history_items {
      { revision = 3, author = "", message = "subject\n\nbody line" },
    }
    assert.are.equal(1, #items)
    assert.are.equal("r3 ? · subject", items[1].label)
    assert.are.equal("subject\n\nbody line", items[1].message)
  end)

  it("truncates labels to 80 display cells", function()
    local long = "很长很长很长很长很长很长很长很长很长很长很长很长很长很长很长很长很长很长很长很长"
    local items = commit.history_items {
      { revision = 7, author = "someone", message = long },
    }
    assert.are.equal(1, #items)
    assert.is_true(vim.fn.strdisplaywidth(items[1].label) <= 80)
    assert.are.equal(long, items[1].message)
  end)
end)

describe("commit.group_manifest_lines", function()
  it("groups files by working copy", function()
    local lines = commit.group_manifest_lines {
      { session = { root = "/proj" }, paths = { "a.c" }, entries = { { path = "a.c", letter = "M" } } },
      { session = { root = "/other" }, paths = { "b.c" }, entries = { { path = "/other/b.c", letter = "M" } } },
    }
    local text = table.concat(lines, "\n")
    assert.is_truthy(text:find("Commit 2 file", 1, true))
    assert.is_truthy(text:find("2 working copy(ies)", 1, true))
    assert.is_truthy(text:find("/proj", 1, true))
    assert.is_truthy(text:find("/other", 1, true))
    assert.is_truthy(text:find("M  a.c", 1, true))
  end)
end)

describe("commit.merge_history", function()
  it("merges server and local messages with the server first", function()
    local items = commit.merge_history({
      { revision = 12, author = "alice", message = "#100 first" },
      { revision = 11, author = "bob", message = "#99 second" },
    }, {
      "#99 second",
      "#101 local only",
    })
    assert.are.equal(3, #items)
    assert.are.equal("r12 alice · #100 first", items[1].label)
    assert.are.equal("r11 bob · #99 second", items[2].label)
    assert.is_truthy(items[3].label:find("local", 1, true))
    assert.are.equal("#101 local only", items[3].message)
  end)

  it("deduplicates on normalized whitespace", function()
    local items = commit.merge_history({
      { revision = 3, author = "a", message = "same message\n" },
    }, { "same message" })
    assert.are.equal(1, #items)
  end)
end)
