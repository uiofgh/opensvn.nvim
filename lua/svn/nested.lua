local cli = require "svn.cli"
local info_model = require "svn.model.info"

local M = {}

local function is_dir(path)
  local stat = vim.uv.fs_stat(path)
  return stat ~= nil and stat.type == "directory"
end

local function same_path(a, b)
  local ra = vim.uv.fs_realpath(a) or a
  local rb = vim.uv.fs_realpath(b) or b
  return ra == rb
end

local function resolve_link(session, abs, path, out, done)
  cli.run({ "info", "--xml", "--", abs }, {
    cwd = session.root,
    on_exit = function(res)
      if res.code == 0 then
        local ok, info = pcall(info_model.parse, res.stdout)
        if ok and info.wcroot ~= "" and not same_path(info.wcroot, session.root) then
          table.insert(out, { path = path, kind = "link", wcroot = info.wcroot })
        end
      end
      done()
    end,
  })
end

---Collect nested independent working copies under the session root.
---@param session table
---@param cb fun(list: table[])
function M.collect(session, cb)
  local out = {}
  local seen = {}
  local tasks = {}

  local function add(path, kind, wcroot)
    if seen[path] then return end
    seen[path] = true
    table.insert(out, { path = path, kind = kind, wcroot = wcroot })
  end

  local function scan_children(abs, rel, kind)
    local scan = vim.uv.fs_scandir(abs)
    if not scan then return end
    while true do
      local name, typ = vim.uv.fs_scandir_next(scan)
      if not name then break end
      local child_abs = abs .. "/" .. name
      local child_rel = rel .. "/" .. name
      if not typ then
        local lstat = vim.uv.fs_lstat(child_abs)
        typ = lstat and lstat.type or nil
      end
      if typ == "link" then
        table.insert(tasks, { abs = child_abs, path = child_rel })
      elseif typ == "directory" and is_dir(child_abs .. "/.svn") then
        add(child_rel, kind, child_abs)
      end
    end
  end

  local function scan_candidate(entry)
    local abs = session.root .. "/" .. entry.path
    local stat = vim.uv.fs_stat(abs)
    if not stat or stat.type ~= "directory" then return end
    if entry.item == "external" then
      if is_dir(abs .. "/.svn") then add(entry.path, "external", abs) end
      return
    end
    if is_dir(abs .. "/.svn") then
      add(entry.path, entry.item, abs)
      return
    end
    local lstat = vim.uv.fs_lstat(abs)
    if lstat and lstat.type == "link" then
      table.insert(tasks, { abs = abs, path = entry.path })
      return
    end
    scan_children(abs, entry.path, entry.item)
  end

  for _, entry in ipairs(session.entries) do
    if entry.item == "external" or entry.item == "ignored" or entry.item == "unversioned" then
      scan_candidate(entry)
    end
  end

  local function finish()
    table.sort(out, function(a, b) return a.path < b.path end)
    cb(out)
  end

  if #tasks == 0 then
    finish()
    return
  end
  local pending = #tasks
  for _, task in ipairs(tasks) do
    resolve_link(session, task.abs, task.path, out, function()
      pending = pending - 1
      if pending == 0 then finish() end
    end)
  end
end

return M
