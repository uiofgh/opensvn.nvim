local session_mod = require "svn.session"
local nested = require "svn.nested"

local M = {}

local function copy_entry(entry)
  local copy = {}
  for k, v in pairs(entry) do copy[k] = v end
  return copy
end

local function real(path)
  return vim.uv.fs_realpath(path) or path
end

---Map a session's status entries into world entries for the primary view.
---@param session table
---@param primary_root string
---@return table[]
function M.map_entries(session, primary_root)
  local out = {}
  local root = real(primary_root)
  local wc = real(session.root)
  local prefix
  if wc ~= root and wc:sub(1, #root + 1) == root .. "/" then
    prefix = wc:sub(#root + 2)
  end
  for _, entry in ipairs(session.entries) do
    local m = copy_entry(entry)
    m.owner = session
    m.local_path = entry.path
    m.abs_path = session.root .. "/" .. entry.path
    if prefix then
      m.path = prefix .. "/" .. entry.path
    elseif wc ~= root then
      m.path = vim.fn.fnamemodify(m.abs_path, ":~")
    end
    table.insert(out, m)
  end
  return out
end

---Rebuild ctx.entries from the primary session and the extra sessions.
---@param ctx table
function M.rebuild(ctx)
  local list = M.map_entries(ctx.session, ctx.session.root)
  for _, session in ipairs(ctx.extra_sessions or {}) do
    vim.list_extend(list, M.map_entries(session, ctx.session.root))
  end
  table.sort(list, function(a, b) return a.path < b.path end)
  ctx.entries = list
end

---Discover nested working copies and refresh the ones whose changes must be
---merged: ignored, unversioned and symlinked WCs. Externals are skipped
---because the primary status already includes their contents.
---@param session table
---@param cb fun(nested_list: table[], sessions: table[])
function M.collect(session, cb)
  nested.collect(session, function(nested_list)
    local primary = real(session.root)
    local roots, seen = {}, {}
    for _, n in ipairs(nested_list) do
      if n.kind ~= "external" and n.wcroot then
        local key = real(n.wcroot)
        if key ~= primary and not seen[key] then
          seen[key] = true
          table.insert(roots, n.wcroot)
        end
      end
    end
    table.sort(roots)
    if #roots == 0 then
      cb(nested_list, {})
      return
    end
    local sessions = {}
    local pending = #roots
    local function finish()
      table.sort(sessions, function(a, b) return a.root < b.root end)
      cb(nested_list, sessions)
    end
    for _, root in ipairs(roots) do
      session_mod.open(root, function(err, sess)
        if err or not sess then
          pending = pending - 1
          if pending == 0 then finish() end
          return
        end
        sess:refresh(function(refresh_err)
          if not refresh_err then table.insert(sessions, sess) end
          pending = pending - 1
          if pending == 0 then finish() end
        end)
      end)
    end
  end)
end

return M
