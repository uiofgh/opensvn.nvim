local xml = require "svn.xml"

local M = {}

local function join(base, name)
  if not base or base == "" then return name end
  return (base:gsub("/+$", "")) .. "/" .. name
end

function M.parse(text)
  local root = xml.parse(text)
  local list = root.name == "list" and root or xml.find(root, "list")
  if not list then error "list: missing list element" end
  local base = xml.attr(list, "path") or ""
  local entries = {}
  for _, e in ipairs(xml.all(list, "entry")) do
    local name = xml.text(xml.find(e, "name"))
    local commit = xml.find(e, "commit")
    local size = xml.text(xml.find(e, "size"))
    table.insert(entries, {
      name = name,
      kind = xml.attr(e, "kind") or "file",
      size = tonumber(size),
      revision = commit and tonumber(xml.attr(commit, "revision")) or nil,
      author = commit and xml.text(xml.find(commit, "author")) or nil,
      date = commit and xml.text(xml.find(commit, "date")) or nil,
      url = join(base, name),
    })
  end
  return { path = base, entries = entries }
end

function M.sort(entries)
  table.sort(entries, function(a, b)
    local ad, bd = a.kind == "dir", b.kind == "dir"
    if ad ~= bd then return ad end
    local an, bn = (a.name or ""):lower(), (b.name or ""):lower()
    if an == bn then return (a.name or "") < (b.name or "") end
    return an < bn
  end)
  return entries
end

return M
