local cli = require "svn.cli"
local info_model = require "svn.model.info"
local status_model = require "svn.model.status"

local M = {}
local sessions = {}

local Session = {}
Session.__index = Session

function Session.new(info)
  return setmetatable({
    root = info.wcroot,
    url = info.url,
    repo_root = info.repo_root,
    relative_url = info.relative_url,
    revision = info.revision,
    entries = {},
    against = nil,
    remote_count = 0,
    remote_against = nil,
    remote_checked_at = nil,
    busy = false,
    generation = 0,
    listeners = {},
  }, Session)
end

function Session:subscribe(fn)
  table.insert(self.listeners, fn)
  return function()
    for i, f in ipairs(self.listeners) do
      if f == fn then
        table.remove(self.listeners, i)
        break
      end
    end
  end
end

function Session:emit(event)
  for _, fn in ipairs(vim.deepcopy(self.listeners)) do fn(event, self) end
end

function Session:set_busy(busy)
  self.busy = busy
  self:emit "busy"
end

function Session:refresh(cb)
  self.generation = self.generation + 1
  local gen = self.generation
  local pending = 2
  local first_err = nil
  local function done()
    pending = pending - 1
    if pending > 0 then return end
    if first_err then
      if cb then cb(first_err) end
      return
    end
    self:emit "status"
    if cb then cb(nil, self) end
  end
  cli.run({ "info", "--xml", "." }, {
    cwd = self.root,
    on_exit = function(res)
      if gen ~= self.generation then return end
      if res.code ~= 0 then
        first_err = res
        done()
        return
      end
      local ok, info = pcall(info_model.parse, res.stdout)
      if not ok then
        first_err = { code = -1, stderr = info, stdout = "" }
        done()
        return
      end
      self.url, self.repo_root, self.relative_url, self.revision = info.url, info.repo_root, info.relative_url, info.revision
      done()
    end,
  })
  cli.run({ "status", "--xml", "--no-ignore" }, {
    cwd = self.root,
    on_exit = function(res)
      if gen ~= self.generation then return end
      if res.code ~= 0 then
        first_err = res
        done()
        return
      end
      local ok, parsed = pcall(status_model.parse, res.stdout)
      if not ok then
        first_err = { code = -1, stderr = parsed, stdout = "" }
        done()
        return
      end
      self.entries = status_model.filter_artifacts(parsed.entries)
      self.against = parsed.against
      done()
    end,
  })
end

function Session:run_mutation(args, opts, cb)
  if self.busy then
    if cb then cb { code = -1, stderr = "Another SVN operation is in progress", stdout = "" } end
    return
  end
  self:set_busy(true)
  opts = opts or {}
  cli.run(args, {
    cwd = self.root,
    stream_stdout = opts.stream_stdout,
    stream_stderr = opts.stream_stderr,
    on_exit = function(res)
      self:set_busy(false)
      if cb then cb(res) end
    end,
  })
end

function Session:check_remote(cb)
  cli.run({ "status", "-u", "--xml" }, {
    cwd = self.root,
    on_exit = function(res)
      if res.code ~= 0 then
        if cb then cb(res) end
        return
      end
      local ok, parsed = pcall(status_model.parse, res.stdout)
      if not ok then
        if cb then cb { code = -1, stderr = parsed, stdout = "" } end
        return
      end
      self.remote_count = status_model.remote_count(parsed.entries)
      self.remote_against = parsed.against
      self.remote_checked_at = os.date "%H:%M"
      self:emit "remote"
      if cb then cb(nil, self.remote_count, self.remote_against) end
    end,
  })
end

---@param path string
---@param cb fun(err: table|nil, session: table|nil)
function M.open(path, cb)
  path = vim.fn.fnamemodify(path, ":p")
  local stat = vim.uv.fs_stat(path)
  local cwd = (stat and stat.type == "file") and vim.fs.dirname(path) or path
  cwd = cwd:gsub("/+$", "")
  if cwd == "" then cwd = "/" end
  local attempts = 0
  local function attempt(dir)
    attempts = attempts + 1
    cli.run({ "info", "--xml", "." }, {
      cwd = dir,
      on_exit = function(res)
        if res.code ~= 0 then
          local parent = vim.fs.dirname(dir)
          if attempts < 32 and parent and parent ~= dir then
            attempt(parent)
            return
          end
          cb(res, nil)
          return
        end
        local ok, info = pcall(info_model.parse, res.stdout)
        if not ok then
          cb({ code = -1, stderr = info, stdout = "" }, nil)
          return
        end
        local function finish(inf)
          local s = sessions[inf.wcroot]
          if not s then
            s = Session.new(inf)
            sessions[inf.wcroot] = s
          else
            s.url, s.repo_root, s.relative_url, s.revision = inf.url, inf.repo_root, inf.relative_url, inf.revision
          end
          cb(nil, s)
        end
        if vim.uv.fs_realpath(dir) == vim.uv.fs_realpath(info.wcroot) or dir == info.wcroot then
          finish(info)
          return
        end
        -- Describe the working copy root, not the directory we entered from:
        -- URL-based operations (log, merge) must cover the whole checkout.
        cli.run({ "info", "--xml", "--", info.wcroot }, {
          cwd = dir,
          on_exit = function(root_res)
            if root_res.code == 0 then
              local rok, root_info = pcall(info_model.parse, root_res.stdout)
              if rok then
                finish(root_info)
                return
              end
            end
            finish(info)
          end,
        })
      end,
    })
  end
  attempt(cwd)
end

function M.open_from_buffer(buf, cb)
  local name = vim.api.nvim_buf_get_name(buf)
  if name == "" then name = vim.uv.cwd() end
  M.open(name, cb)
end

return M
