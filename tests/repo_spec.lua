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
