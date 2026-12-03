local xml = require "svn.xml"

describe("xml", function()
  it("parses elements, attributes, text and entities", function()
    local root = xml.parse [[
<?xml version="1.0" encoding="UTF-8"?>
<log>
  <logentry revision="42">
    <author>a &amp; b</author>
    <msg>line1 &lt;tag&gt; &#26085;&#x672c;</msg>
  </logentry>
</log>]]
    assert.are.equal("log", root.name)
    local entry = xml.find(root, "logentry")
    assert.are.equal("42", xml.attr(entry, "revision"))
    assert.are.equal("a & b", xml.text(xml.find(entry, "author")))
    assert.are.equal("line1 <tag> 日本", xml.text(xml.find(entry, "msg")))
  end)

  it("handles self closing tags and empty elements", function()
    local root = xml.parse '<status><target path="."><entry path="a"><wc-status item="unversioned" props="none"/></entry></target></status>'
    local target = xml.find(root, "target")
    assert.are.equal(".", xml.attr(target, "path"))
    local status = xml.find(xml.find(target, "entry"), "wc-status")
    assert.are.equal("unversioned", xml.attr(status, "item"))
    assert.are.equal(0, #status.children)
  end)

  it("finds all children with a name", function()
    local root = xml.parse "<r><a>1</a><a>2</a><b>3</b></r>"
    local list = xml.all(root, "a")
    assert.are.equal(2, #list)
    assert.are.equal("2", xml.text(list[2]))
  end)
end)
