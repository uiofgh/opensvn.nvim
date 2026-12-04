local M = {}

function M.setup(opts)
  local config = require "svn.config"
  config.setup(opts)
  require("svn.ui.highlights").setup(config.get().highlights)
  require("svn.messages").configure { limit = config.get().commit.message_history_size }
  require("svn.ui.blame").install()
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

return M
