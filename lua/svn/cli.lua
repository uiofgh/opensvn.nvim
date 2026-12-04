local config = require "svn.config"

local M = {}

---Deliver a stream chunk safely: vim.system callbacks run in a fast event
---context where most API calls are forbidden, so schedule them instead.
local function stream(fn, data)
  if not fn then return end
  if vim.in_fast_event() then
    vim.schedule(function() fn(data) end)
  else
    fn(data)
  end
end

---@param args string[]
---@param opts table
---@return table handle
function M.run(args, opts)
  opts = opts or {}
  local cfg = config.get().cli
  local cmd = { cfg.binary }
  if cfg.non_interactive then table.insert(cmd, "--non-interactive") end
  vim.list_extend(cmd, args)
  local stdout, stderr = {}, {}
  local handle = vim.system(cmd, {
    cwd = opts.cwd,
    text = false,
    stdout = function(_, data)
      if data then
        table.insert(stdout, data)
        stream(opts.stream_stdout, data)
      end
    end,
    stderr = function(_, data)
      if data then
        table.insert(stderr, data)
        stream(opts.stream_stderr, data)
      end
    end,
  }, function(result)
    vim.schedule(function()
      if opts.on_exit then
        opts.on_exit {
          code = result.code,
          signal = result.signal,
          stdout = table.concat(stdout),
          stderr = table.concat(stderr),
          cmd = cmd,
          cwd = opts.cwd,
        }
      end
    end)
  end)
  return {
    kill = function() pcall(handle.kill, handle, 15) end,
  }
end

return M
