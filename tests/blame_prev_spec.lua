local blame_prev = require "svn.ui.blame_prev"

describe("blame_prev.map_line", function()
  it("maps unchanged rows with delta shifts", function()
    assert.are.equal(2, blame_prev.map_line({ "alpha" }, { "zero", "alpha" }, 1))
    assert.are.equal(3, blame_prev.map_line({ "a", "b", "c" }, { "x", "a", "b", "c" }, 2))
  end)

  it("maps rows inside a replacement block to the block start", function()
    assert.are.equal(2, blame_prev.map_line({ "a", "b", "c" }, { "a", "B", "c" }, 2))
    assert.are.equal(2, blame_prev.map_line({ "a", "b1", "b2", "c" }, { "a", "B", "c" }, 3))
  end)

  it("maps rows inside a deleted block to the surrounding line", function()
    assert.are.equal(1, blame_prev.map_line({ "a", "b", "c" }, { "a", "c" }, 2))
    assert.are.equal(2, blame_prev.map_line({ "a", "b", "c" }, { "a", "c" }, 3))
  end)

  it("clamps out-of-range rows and empty sides", function()
    assert.are.equal(1, blame_prev.map_line({}, { "a" }, 1))
    assert.are.equal(1, blame_prev.map_line({ "a" }, {}, 1))
    assert.are.equal(1, blame_prev.map_line({ "a", "b" }, { "x" }, 99))
  end)
end)
