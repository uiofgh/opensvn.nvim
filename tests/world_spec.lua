local world = require "svn.world"

describe("world.rebuild", function()
  it("maps primary and extra working-copy entries with owner metadata", function()
    local primary = { root = "/wc", entries = {
      { path = "a.txt", item = "modified", letter = "M" },
    } }
    local in_tree = { root = "/wc/nested", entries = {
      { path = "b.txt", item = "modified", letter = "M" },
    } }
    local outside = { root = "/other/wc", entries = {
      { path = "c.txt", item = "modified", letter = "M" },
    } }
    local ctx = { session = primary, extra_sessions = { in_tree, outside } }
    world.rebuild(ctx)
    local by_path = {}
    for _, e in ipairs(ctx.entries) do by_path[e.path] = e end
    assert.is_truthy(by_path["a.txt"])
    assert.are.equal(primary, by_path["a.txt"].owner)
    assert.are.equal("a.txt", by_path["a.txt"].local_path)
    assert.is_truthy(by_path["nested/b.txt"])
    assert.are.equal(in_tree, by_path["nested/b.txt"].owner)
    assert.are.equal("b.txt", by_path["nested/b.txt"].local_path)
    local outside_path = vim.fn.fnamemodify("/other/wc/c.txt", ":~")
    assert.is_truthy(by_path[outside_path])
    assert.are.equal(outside, by_path[outside_path].owner)
    assert.are.equal("c.txt", by_path[outside_path].local_path)
  end)
end)
