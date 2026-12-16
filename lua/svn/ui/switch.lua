local actions = require "svn.actions"
local dialog = require "svn.ui.dialog"
local error_ui = require "svn.ui.error"
local output_ui = require "svn.ui.output"
local picker = require "svn.ui.picker"
local config = require "svn.config"
local list_model = require "svn.model.list"

local M = {}

local function trim_slash(url)
  return (url or ""):gsub("/+$", "")
end

local function same_url(a, b)
  return trim_slash(a) == trim_slash(b)
end

local function notify(msg, level)
  vim.notify(msg, level or vim.log.levels.INFO, { title = "opensvn" })
end

local function dir_children(entries)
  local out = {}
  for _, e in ipairs(list_model.sort(entries or {})) do
    if e.kind == "dir" then table.insert(out, e) end
  end
  return out
end

---@param session table
---@param cb fun(err: table|nil, branches: table[]|nil)
function M.list_branches(session, cb)
  local root = trim_slash(session.repo_root)
  actions.list_url(session.root, root, nil, function(res, parsed)
    if not parsed then
      cb(res or { code = -1, stderr = "Unable to list repository root", stdout = "" }, nil)
      return
    end
    local root_dirs = {}
    for _, e in ipairs(parsed.entries or {}) do
      if e.kind == "dir" then root_dirs[e.name] = e end
    end
    local groups = { branches = {}, tags = {}, dev = {} }
    local pending = 0
    local finished = false
    local assemble = function()
      if finished or pending > 0 then return end
      finished = true
      local candidates = {}
      if root_dirs.trunk then
        table.insert(candidates, { path = "/trunk", url = root_dirs.trunk.url })
      end
      for _, name in ipairs { "branches", "tags", "dev" } do
        for _, child in ipairs(groups[name]) do
          table.insert(candidates, { path = "/" .. name .. "/" .. child.name, url = child.url })
        end
      end
      for _, c in ipairs(candidates) do
        c.label = c.path .. (same_url(c.url, session.url) and "  (current)" or "")
      end
      cb(nil, candidates)
    end
    for _, name in ipairs { "branches", "tags", "dev" } do
      local dir = root_dirs[name]
      if dir then
        pending = pending + 1
        actions.list_url(session.root, dir.url, nil, function(_, child_parsed)
          if child_parsed then groups[name] = dir_children(child_parsed.entries) end
          pending = pending - 1
          if pending == 0 then assemble() end
        end)
      end
    end
    if pending == 0 then assemble() end
  end)
end

function M.pick(session, cb)
  M.list_branches(session, function(err, branches)
    if err then
      error_ui.show(err, "Branch listing failed. Check repository access.")
      return
    end
    if not branches or #branches == 0 then
      notify("No branches found", vim.log.levels.WARN)
      return
    end
    local items = {}
    for _, b in ipairs(branches) do
      table.insert(items, { label = b.label, path = b.path, url = b.url })
    end
    picker.open(items, { title = "Switch working copy", preview = false }, function(_, item)
      if not item then return end
      if same_url(item.url, session.url) then
        notify("Already on " .. item.path)
        return
      end
      if cb then cb(item) end
    end)
  end)
end

function M.run(session, url)
  if session.busy then
    notify("Another SVN operation is in progress", vim.log.levels.WARN)
    return
  end
  local output = output_ui.open "svn switch"
  actions.switch(session, url, {
    accept = "postpone",
    on_output = function(data, stderr) output.append(data, stderr) end,
  }, function(res)
    if res.code ~= 0 then
      output.append("\nswitch failed\n", true)
      error_ui.show(res, "Switch failed. Check the output or run svn switch in a terminal.")
      return
    end
    session:refresh(function(err)
      if err then
        error_ui.show(err, "Switch succeeded but session refresh failed.")
        return
      end
      local conflicts = 0
      for _, e in ipairs(session.entries) do
        if e.item == "conflicted" or e.tree_conflicted then conflicts = conflicts + 1 end
      end
      if conflicts > 0 then
        notify(("Switch produced %d conflict(s). Open :Svn to resolve."):format(conflicts), vim.log.levels.WARN)
      else
        notify(("Switched to %s · r%d"):format(session.url, session.revision or 0))
        if not config.get().update.keep_output then
          vim.defer_fn(function() output.close() end, 1500)
        end
      end
      vim.cmd "checktime"
      pcall(function() require("svn.ui.workbench").refresh_if_open() end)
    end)
  end)
end

function M.request(session, url)
  url = vim.trim(url or "")
  if url == "" then
    notify("Missing switch URL", vim.log.levels.WARN)
    return
  end
  if same_url(url, session.url) then
    notify("Already on this URL: " .. url)
    return
  end
  dialog.confirm("Switch working copy?", session.url .. " → " .. url, "Switch", function(ok)
    if not ok then return end
    M.run(session, url)
  end)
end

function M.prompt(session)
  M.pick(session, function(item) M.request(session, item.url) end)
end

return M
