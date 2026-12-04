local render = require "svn.ui.render"
local layout = require "svn.ui.layout"

describe("ui.render", function()
  it("escapes percent signs in winbar strings", function()
    assert.are.equal("100%% done", render.escape_winbar "100% done")
  end)

  it("truncates paths in the middle", function()
    local out = render.truncate_middle("src/very/deep/path/to/file.c", 20)
    assert.is_true(vim.fn.strdisplaywidth(out) <= 20)
    assert.is_truthy(out:find("file.c", 1, true))
  end)

  it("truncates wide characters by display width without duplicating", function()
    local s = "#124367 【常规服】修复锁屏时候crm退出问题以及客户端请求所带的总帧数与实际动作的总帧数不一致的问题"
    local out = render.truncate_middle(s, 40)
    assert.is_true(vim.fn.strdisplaywidth(out) <= 40)
    assert.are.equal(1, select(2, out:gsub("#124367", "")))
    assert.is_truthy(out:find("…", 1, true))
  end)

  it("builds lines and extmark highlights", function()
    local built = render.build_lines {
      { text = "hello", hl = "SvnHeader" },
      "plain",
    }
    assert.are.same({ "hello", "plain" }, built.lines)
    assert.are.equal("SvnHeader", built.highlights[1].group)
  end)

  it("splits CRLF output without trailing empty line", function()
    assert.are.same({ "a", "b" }, render.split_lines "a\r\nb\r\n")
  end)
end)

describe("layout session cleanup", function()
  it("closes restored opensvn view tabs", function()
    layout.install_session_cleanup()
    local normal = vim.api.nvim_create_buf(true, false)
    vim.api.nvim_set_current_buf(normal)
    vim.cmd "tabnew"
    local list = vim.api.nvim_create_buf(false, true)
    vim.api.nvim_buf_set_name(list, "opensvn://session-test-list")
    vim.api.nvim_win_set_buf(0, list)
    vim.cmd "split"
    local diff = vim.api.nvim_create_buf(false, true)
    vim.api.nvim_buf_set_name(diff, "opensvn://session-test-diff")
    vim.api.nvim_win_set_buf(0, diff)

    vim.api.nvim_exec_autocmds("SessionLoadPost", {})

    assert.are.equal(1, #vim.api.nvim_list_tabpages())
    for _, b in ipairs(vim.api.nvim_list_bufs()) do
      assert.is_nil(vim.api.nvim_buf_get_name(b):match "^opensvn://")
    end
    vim.api.nvim_buf_delete(normal, { force = true })
  end)
end)
