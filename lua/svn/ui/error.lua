local render = require "svn.ui.render"

local M = {}

function M.show(res, hint)
  local lines = {
    "opensvn: operation failed",
    "",
    "command: " .. table.concat(res.cmd or {}, " "),
    "cwd:     " .. (res.cwd or vim.uv.cwd()),
    "exit:    " .. tostring(res.code),
  }
  if hint then table.insert(lines, "hint:    " .. hint) end
  table.insert(lines, "")
  if res.stderr and res.stderr ~= "" then
    table.insert(lines, "stderr:")
    for _, l in ipairs(render.split_lines(res.stderr)) do table.insert(lines, l) end
  end
  if res.stdout and res.stdout ~= "" then
    table.insert(lines, "")
    table.insert(lines, "stdout:")
    for _, l in ipairs(render.split_lines(res.stdout)) do table.insert(lines, l) end
  end
  local buf = render.scratch("error", { readonly = true, filetype = "svnerror" })
  render.set_buffer(buf, render.build_lines(lines))
  vim.cmd "botright split"
  local win = vim.api.nvim_get_current_win()
  vim.api.nvim_win_set_buf(win, buf)
  vim.api.nvim_win_set_height(win, math.min(12, math.max(6, #lines)))
  render.set_win_opts(win)
  vim.keymap.set("n", "q", function()
    if vim.api.nvim_win_is_valid(win) then vim.api.nvim_win_close(win, true) end
  end, { buffer = buf })
  vim.notify("opensvn: see error details", vim.log.levels.ERROR, { title = "opensvn" })
end

return M
