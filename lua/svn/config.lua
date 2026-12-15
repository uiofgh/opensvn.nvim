local M = {}

M.defaults = {
  cli = { binary = "svn", non_interactive = true },
  ui = { sidebar_ratio = 0.4, log_list_ratio = 0.5, repo_list_ratio = 0.5, min_split_width = 100, min_log_split_width = 120 },
  repo = { preview_max_bytes = 524288, debounce_ms = 120 },
  status = { show_unversioned = true, show_ignored = false, refresh_on_write = true, debounce_ms = 300 },
  log = { page_size = 100, search_page_size = 500, search_max_windows = 5, auto_load = true },
  blame = { delay_ms = 150, max_width = 60, date_format = "%Y-%m-%d", excerpt_chars = 48 },
  signs = {
    enable = true,
    delay_ms = 150,
    max_file_length = 40000,
    priority = 6,
    numhl = false,
    linehl = false,
    glyphs = { add = "│", change = "│", delete = "~", topdelete = "~", changedelete = "~" },
  },
  encoding = { fallback = { "gb18030", "gbk" }, binary = "placeholder" },
  commit = { message_history_size = 50 },
  update = { accept = "postpone", keep_output = false },
  keymaps = { workbench = true, log = true, commit = true, repo = true, blame_prev = true },
  highlights = {},
}

M.options = nil

function M.setup(user)
  M.options = vim.tbl_deep_extend("force", {}, M.defaults, user or {})
  return M.options
end

function M.get()
  if not M.options then M.setup() end
  return M.options
end

return M
