local M = {}

function M.setup(opts)
  local config = require "svn.config"
  config.setup(opts)
  require("svn.ui.highlights").setup(config.get().highlights)
  require("svn.messages").configure { limit = config.get().commit.message_history_size }
  require("svn.ui.blame").install()
  require("svn.ui.layout").install_session_cleanup()
  require("svn.signs").install()
  return M
end

function M.ensure_setup()
  local config = require "svn.config"
  if not config.options then M.setup() end
end

function M.open()
  M.ensure_setup()
  require("svn.ui.workbench").open()
end

function M.blame_cycle(buf)
  M.ensure_setup()
  require("svn.ui.blame").cycle(buf or 0)
end

function M.blame_prev(buf)
  M.ensure_setup()
  require("svn.ui.blame_prev").prev(buf or 0)
end

function M.toggle_signs(buf)
  M.ensure_setup()
  return require("svn.signs").set_layer(buf or 0, "signs")
end

function M.nav_hunk(dir, count)
  M.ensure_setup()
  require("svn.signs").nav_hunk(0, dir, count or vim.v.count1)
end

function M.preview_hunk(buf)
  M.ensure_setup()
  require("svn.signs").preview_hunk(buf or 0)
end

function M.reset_hunk(buf)
  M.ensure_setup()
  require("svn.signs").reset_hunk(buf or 0)
end

function M.reset_buffer(buf)
  M.ensure_setup()
  require("svn.signs").reset_buffer(buf or 0)
end

return M
