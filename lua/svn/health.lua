local M = {}

function M.check()
  vim.health.start "svn"

  if vim.fn.executable "svn" == 1 then
    local version = vim.trim(vim.fn.system "svn --version --quiet")
    vim.health.ok("svn found: " .. version)
    local major, minor = version:match "^(%d+)%.(%d+)"
    if tonumber(major) == 1 and tonumber(minor) and tonumber(minor) < 8 then
      vim.health.warn "svn >= 1.8 is required for tree conflicts and multiple -r ranges"
    end
  else
    vim.health.error "svn executable not found"
  end

  if vim.fn.has "nvim-0.10" == 1 then
    vim.health.ok "Neovim >= 0.10"
  else
    vim.health.error "Neovim >= 0.10 is required (vim.system)"
  end

  local info = vim.trim(vim.fn.system { "svn", "info", "--show-item", "wc-root", "." })
  if vim.v.shell_error == 0 and info ~= "" then
    vim.health.ok("current buffer directory is inside a working copy: " .. info)
  else
    vim.health.info "current buffer directory is not inside an svn working copy"
  end

  if vim.fn.exists "*iconv" == 1 then
    vim.health.ok "iconv() available for GBK/GB18030 fallback"
  else
    vim.health.warn "iconv() unavailable; non-UTF-8 diff content will show placeholders"
  end
end

return M
