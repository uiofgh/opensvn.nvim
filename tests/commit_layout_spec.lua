local commit = require "svn.ui.commit"
local layout = require "svn.ui.layout"

describe("commit layout", function()
  after_each(function()
    if layout.valid "commit" then layout.close_view "commit" end
    vim.cmd "silent! tabonly"
    vim.cmd "silent! only"
  end)

  it("gives the message window the remaining height", function()
    local entries = {
      { path = "a.txt", letter = "M" },
      { path = "b.txt", letter = "M" },
      { path = "c.txt", letter = "M" },
    }
    commit.open({ root = "/wc", entries = entries }, { "a.txt", "b.txt", "c.txt" }, entries, function() end)
    local view = layout.valid "commit"
    assert.is_truthy(view)
    local manifest_win = vim.fn.bufwinid(view.manifest_buf)
    local msg_win = vim.fn.bufwinid(view.msg_buf)
    assert.is_true(manifest_win > 0)
    assert.is_true(msg_win > 0)
    local manifest_h = vim.api.nvim_win_get_height(manifest_win)
    local msg_h = vim.api.nvim_win_get_height(msg_win)
    assert.are.equal(7, manifest_h)
    assert.is_true(msg_h > manifest_h)
    assert.is_true(msg_h >= vim.o.lines - manifest_h - 5)
  end)
end)
