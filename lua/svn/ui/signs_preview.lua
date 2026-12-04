local M = {}

---Open a floating unified-diff window.
---@param lines string[]
---@return integer win
function M.open(lines)
  local buf = vim.api.nvim_create_buf(false, true)
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
  vim.bo[buf].filetype = "diff"
  vim.bo[buf].bufhidden = "wipe"
  vim.bo[buf].swapfile = false
  vim.bo[buf].modifiable = false

  local widest = 0
  for _, l in ipairs(lines) do widest = math.max(widest, vim.fn.strdisplaywidth(l)) end
  local width = math.min(
    math.max(widest + 2, 40),
    math.max(20, math.floor(vim.o.columns * 0.8))
  )
  local height = math.min(
    math.max(#lines, 1),
    math.max(3, math.floor(vim.o.lines * 0.6))
  )
  local row = math.max(math.floor((vim.o.lines - height) / 2) - 1, 0)
  local col = math.max(math.floor((vim.o.columns - width) / 2), 0)
  local win = vim.api.nvim_open_win(buf, true, {
    relative = "editor",
    width = width,
    height = height,
    row = row,
    col = col,
    style = "minimal",
    border = "rounded",
    title = " SVN hunk · BASE ↔ working · q close ",
  })
  local function close() pcall(vim.api.nvim_win_close, win, true) end
  vim.keymap.set("n", "q", close, { buffer = buf, silent = true })
  vim.keymap.set("n", "<Esc>", close, { buffer = buf, silent = true })
  return win
end

return M
