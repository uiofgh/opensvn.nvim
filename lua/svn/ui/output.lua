local render = require "svn.ui.render"

local M = {}

function M.open(title)
  local buf = render.scratch("output", { readonly = true, filetype = "svnupdate" })
  local lines = { title }
  local highlights = {}
  render.set_buffer(buf, { lines = lines, highlights = highlights })
  vim.cmd "botright split"
  local win = vim.api.nvim_get_current_win()
  vim.api.nvim_win_set_buf(win, buf)
  vim.api.nvim_win_set_height(win, 10)
  render.set_win_opts(win)
  vim.keymap.set("n", "q", function()
    if vim.api.nvim_win_is_valid(win) then vim.api.nvim_win_close(win, true) end
  end, { buffer = buf })
  local closed = false
  local function close()
    closed = true
    if vim.api.nvim_win_is_valid(win) then vim.api.nvim_win_close(win, true) end
  end
  local function append(data, stderr)
    if closed or not vim.api.nvim_buf_is_valid(buf) then return end
    for _, l in ipairs(render.split_lines(data)) do
      if l ~= "" then table.insert(lines, l) end
    end
    highlights = {}
    for i, l in ipairs(lines) do
      if l:match "^%s*C%s" then
        table.insert(highlights, { line = i - 1, group = "SvnConflict" })
      elseif stderr then
        table.insert(highlights, { line = i - 1, group = "SvnMissing" })
      end
    end
    render.set_buffer(buf, { lines = lines, highlights = highlights })
    if vim.api.nvim_win_is_valid(win) then
      pcall(vim.api.nvim_win_set_cursor, win, { #lines, 0 })
    end
  end
  return { append = append, close = close, win = win, buf = buf }
end

return M
