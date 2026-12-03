local conflict = require "svn.ui.conflict"

describe("conflict.find_artifacts", function()
  it("finds mine and rOLD/rNEW revisions", function()
    local env = vim.fn.tempname()
    vim.fn.mkdir(env, "p")
    for _, f in ipairs { "a.txt.mine", "a.txt.r3", "a.txt.r5" } do
      vim.fn.writefile({ "x" }, env .. "/" .. f)
    end
    local art = conflict.find_artifacts(env .. "/a.txt")
    assert.are.equal(env .. "/a.txt.mine", art.mine)
    assert.are.equal(env .. "/a.txt.r3", art.base)
    assert.are.equal(env .. "/a.txt.r5", art.theirs)
    assert.are.equal(2, #art.revisions)
  end)

  it("returns only mine when no revision files exist", function()
    local env = vim.fn.tempname()
    vim.fn.mkdir(env, "p")
    vim.fn.writefile({ "x" }, env .. "/b.txt.mine")
    local art = conflict.find_artifacts(env .. "/b.txt")
    assert.are.equal(env .. "/b.txt.mine", art.mine)
    assert.is_nil(art.base)
    assert.is_nil(art.theirs)
  end)
end)
