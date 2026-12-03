local xml = require "svn.xml"

local M = {}

function M.parse(text)
  local root = xml.parse(text)
  local target = xml.find(root, "target") or root
  local lines = {}
  for _, entry in ipairs(xml.all(target, "entry")) do
    local commit = xml.find(entry, "commit")
    local line = {
      lineno = tonumber(xml.attr(entry, "line-number")),
      revision = commit and tonumber(xml.attr(commit, "revision")) or nil,
      author = commit and xml.text(xml.find(commit, "author")) or nil,
      date = commit and xml.text(xml.find(commit, "date")) or nil,
    }
    line.is_local = line.revision == nil
    lines[line.lineno] = line
  end
  return lines
end

return M
