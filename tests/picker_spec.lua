local picker = require "svn.ui.picker"

describe("ui.picker", function()
  it("selects the highlighted item and returns the full message", function()
    local chosen
    picker.open({
      { label = "r1 alice · one", message = "one" },
      { label = "r2 bob · two", message = "two\nsecond line" },
    }, { title = "test" }, function(idx, item)
      chosen = { idx = idx, item = item }
    end)
    vim.api.nvim_feedkeys("j", "x", false)
    vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes("<CR>", true, false, true), "x", false)
    assert.is_truthy(chosen)
    assert.are.equal(2, chosen.idx)
    assert.are.equal("two\nsecond line", chosen.item.message)
  end)

  it("closes on q without choosing", function()
    local chosen = false
    picker.open({ { label = "r1 a · one", message = "one" } }, {}, function()
      chosen = true
    end)
    vim.api.nvim_feedkeys("q", "x", false)
    assert.is_false(chosen)
  end)

  it("opens a single list without a preview pane", function()
    local chosen
    picker.open({ { label = "one" }, { label = "two" } }, { preview = false }, function(idx, item)
      chosen = { idx = idx, item = item }
    end)
    local found = {}
    for _, w in ipairs(vim.api.nvim_list_wins()) do
      local name = vim.api.nvim_buf_get_name(vim.api.nvim_win_get_buf(w))
      if name:find("picker%-") then table.insert(found, name) end
    end
    assert.are.equal(1, #found)
    vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes("<CR>", true, false, true), "x", false)
    assert.is_truthy(chosen)
    assert.are.equal(1, chosen.idx)
  end)
end)
