local picker = require "svn.ui.picker"
local actions = require "svn.actions"
local error_ui = require "svn.ui.error"

local M = {}

---Append a glob pattern to an svn ignore property value.
---@param existing string|nil
---@param pattern string
---@return string
function M.append_pattern(existing, pattern)
  local value = existing or ""
  if pattern == nil or pattern == "" then return value end
  if value == "" then return pattern end
  for _, line in ipairs(vim.split(value, "\n", { plain = true })) do
    if vim.trim(line) == pattern then return value end
  end
  if value:sub(-1) == "\n" then
    return value .. pattern .. "\n"
  end
  return value .. "\n" .. pattern
end

local function parent_of(entry)
  local local_path = entry.local_path or entry.path
  local parent = vim.fs.dirname(local_path)
  if parent == nil or parent == "" then parent = "." end
  return parent
end

local function apply(entry, parent, prop, pattern, on_done)
  local owner = entry.owner
  actions.prop_list(owner, parent, function(res, props)
    if res.code ~= 0 or not props then
      error_ui.show(res, "Unable to read properties")
      return
    end
    local existing = ""
    for _, p in ipairs(props) do
      if p.name == prop then existing = p.value end
    end
    local value = M.append_pattern(existing, pattern)
    if value == existing then
      vim.notify(("Pattern already ignored: %s (%s)"):format(pattern, prop), vim.log.levels.INFO, { title = "opensvn" })
      return
    end
    actions.prop_set(owner, parent, prop, value, function(setres)
      if setres.code ~= 0 then
        error_ui.show(setres, "svn propset failed")
        return
      end
      vim.notify(('Added "%s" to %s on %s'):format(pattern, prop, parent), vim.log.levels.INFO, { title = "opensvn" })
      if on_done then on_done() end
    end)
  end)
end

---Open the ignore quick list for an unversioned workbench entry.
---@param entry table world entry (owner/local_path required)
---@param on_done fun()|nil
function M.open(entry, on_done)
  if not entry or entry.item ~= "unversioned" then
    vim.notify("Ignore applies to unversioned entries", vim.log.levels.WARN, { title = "opensvn" })
    return
  end
  if not entry.owner then
    vim.notify("Ignore needs the owning working copy", vim.log.levels.ERROR, { title = "opensvn" })
    return
  end
  local parent = parent_of(entry)
  local name = vim.fs.basename(entry.local_path or entry.path)
  local ext = name:match("%.([^%.%s]+)$")
  local items = {
    { label = ("svn:ignore          %s   (this directory)"):format(name), prop = "svn:ignore", pattern = name },
    { label = ("svn:global-ignores  %s   (recursive)"):format(name), prop = "svn:global-ignores", pattern = name },
  }
  if ext then
    table.insert(items, { label = ("svn:ignore          *.%s   (extension)"):format(ext), prop = "svn:ignore", pattern = "*." .. ext })
  end
  table.insert(items, { label = "Custom pattern…", custom = true })
  picker.open(items, { title = ("Ignore %s"):format(name), preview = false }, function(_, item)
    if not item then return end
    if item.custom then
      vim.ui.input({ prompt = ("Ignore pattern for %s: "):format(parent) }, function(input)
        if input == nil then return end
        local pattern = vim.trim(input)
        if pattern == "" then return end
        apply(entry, parent, "svn:ignore", pattern, on_done)
      end)
      return
    end
    apply(entry, parent, item.prop, item.pattern, on_done)
  end)
end

return M
