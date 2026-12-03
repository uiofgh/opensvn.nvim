describe("scaffold", function()
  it("loads the svn module", function()
    local svn = require "svn"
    assert.is_table(svn)
    assert.is_function(svn.setup)
  end)
end)
