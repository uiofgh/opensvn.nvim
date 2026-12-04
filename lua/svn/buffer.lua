local M = {}

function M.in_svn_wc(path)
  local dir = vim.fs.dirname(path)
  while dir and dir ~= "" do
    local stat = vim.uv.fs_stat(dir .. "/.svn")
    if stat and stat.type == "directory" then return true end
    local parent = vim.fs.dirname(dir)
    if parent == dir then break end
    dir = parent
  end
  return false
end

function M.eligible(buf)
  if not buf or not vim.api.nvim_buf_is_valid(buf) then return false end
  local name = vim.api.nvim_buf_get_name(buf)
  if name == "" then return false end
  if vim.bo[buf].buftype ~= "" then return false end
  local stat = vim.uv.fs_stat(name)
  if not stat or stat.type ~= "file" then return false end
  return M.in_svn_wc(name)
end

return M
