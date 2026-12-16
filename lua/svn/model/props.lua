local xml = require "svn.xml"

local M = {}

function M.parse(text)
  local root = xml.parse(text)
  local out = {}
  for _, target in ipairs(xml.all(root, "target")) do
    for _, property in ipairs(xml.all(target, "property")) do
      local name = xml.attr(property, "name")
      if name then
        table.insert(out, { name = name, value = xml.text(property) })
      end
    end
  end
  table.sort(out, function(a, b) return a.name < b.name end)
  return out
end

return M
