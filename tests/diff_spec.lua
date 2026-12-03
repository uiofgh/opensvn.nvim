local diff = require "svn.diff"

local sample = table.concat({
  "Index: a.txt",
  "===================================================================",
  "--- a.txt\t(revision 1)",
  "+++ a.txt\t(working copy)",
  "@@ -1,3 +1,3 @@",
  " alpha",
  "-beta",
  "+BETA",
  " gamma",
}, "\n") .. "\n"

describe("diff", function()
  it("parses files, hunks and line kinds", function()
    local files = diff.parse(sample)
    assert.are.equal(1, #files)
    assert.are.equal("a.txt", files[1].path)
    assert.are.equal(1, #files[1].hunks)
    local kinds = {}
    for _, l in ipairs(files[1].hunks[1].lines) do table.insert(kinds, l.kind) end
    assert.are.same({ "ctx", "del", "add", "ctx" }, kinds)
  end)

  it("renders with line highlights", function()
    local rendered = diff.render(sample)
    assert.are.equal("Index: a.txt", rendered.lines[1])
    assert.is_true(#rendered.highlights > 0)
  end)

  it("synthesizes a new-file diff", function()
    local lines = diff.new_file_lines("new.txt", { "one", "two" })
    assert.are.equal("Index: new.txt", lines[1])
    assert.are.equal("@@ -0,0 +1,2 @@", lines[5])
    assert.are.equal("+one", lines[6])
    assert.are.equal("+two", lines[7])
  end)

  it("synthesizes a deletion diff", function()
    local lines = diff.deleted_file_lines("gone.txt", { "one" })
    assert.are.equal("@@ -1,1 +0,0 @@", lines[5])
    assert.are.equal("-one", lines[6])
  end)
end)
