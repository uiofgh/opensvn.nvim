local info = require "svn.model.info"
local status = require "svn.model.status"
local log = require "svn.model.log"
local blame = require "svn.model.blame"

describe("model.info", function()
  it("parses url, repo root, wc root and revision", function()
    local xml = [[<info><entry kind="dir" path="." revision="7">
<url>svn://host/repo/trunk/proj</url>
<relative-url>^/trunk/proj</relative-url>
<repository><root>svn://host/repo</root><uuid>x</uuid></repository>
<wc-info><wcroot-abspath>/work/proj</wcroot-abspath></wc-info>
</entry></info>]]
    local i = info.parse(xml)
    assert.are.equal("svn://host/repo/trunk/proj", i.url)
    assert.are.equal("svn://host/repo", i.repo_root)
    assert.are.equal("/work/proj", i.wcroot)
    assert.are.equal(7, i.revision)
    assert.are.equal("/trunk/proj", i.relative_url)
  end)
end)

describe("model.status", function()
  it("maps items and detects tree conflicts and remote status", function()
    local xml = [[<status><target path=".">
<entry path="a.c"><wc-status item="modified" props="none" revision="3"/></entry>
<entry path="new.c"><wc-status item="unversioned" props="none"/></entry>
<entry path="t.c"><wc-status item="added" props="none" copied="true" tree-conflicted="true"/></entry>
<entry path="b.c"><wc-status item="normal" props="none" revision="2"/><repos-status item="modified" props="none"/></entry>
</target><against revision="9"/></status>]]
    local st = status.parse(xml)
    assert.are.equal("M", st.entries[1].letter)
    assert.are.equal("?", st.entries[2].letter)
    assert.are.equal("C", st.entries[3].letter)
    assert.is_true(st.entries[3].tree_conflicted)
    assert.are.equal("modified", st.entries[4].remote)
    assert.are.equal(9, st.against)
    assert.are.equal(1, status.remote_count(st.entries))
  end)

  it("filters conflict artifacts", function()
    local entries = {
      { path = "a.c", item = "conflicted" },
      { path = "a.c.mine", item = "unversioned" },
      { path = "a.c.r1", item = "unversioned" },
      { path = "a.c.r2", item = "unversioned" },
      { path = "other.txt", item = "unversioned" },
    }
    local filtered = status.filter_artifacts(entries)
    assert.are.equal(2, #filtered)
  end)
end)

describe("model.log", function()
  it("parses entries with paths and optional copyfrom", function()
    local xml = [[<log><logentry revision="5">
<author>u</author><date>2026-12-01T00:00:00Z</date>
<paths><path action="M" kind="file" copyfrom-path="/old">/new/file.c</path></paths>
<msg>fix thing</msg>
</logentry></log>]]
    local revs = log.parse(xml)
    assert.are.equal(5, revs[1].revision)
    assert.are.equal("u", revs[1].author)
    assert.are.equal("/new/file.c", revs[1].paths[1].path)
    assert.are.equal("/old", revs[1].paths[1].copyfrom)
  end)
end)

describe("model.blame", function()
  it("marks lines without commit as local", function()
    local xml = [[<blame><target path="a.c">
<entry line-number="1"><commit revision="4"><author>u</author><date>2026-12-01T00:00:00Z</date></commit></entry>
<entry line-number="2"></entry>
</target></blame>]]
    local lines = blame.parse(xml)
    assert.are.equal(4, lines[1].revision)
    assert.is_true(lines[2].is_local)
  end)
end)
