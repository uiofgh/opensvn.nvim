local xml = require "svn.xml"

local M = {}

function M.parse(text)
  local root = xml.parse(text)
  local revs = {}
  for _, entry in ipairs(xml.all(root, "logentry")) do
    local paths_node = xml.find(entry, "paths")
    local paths = {}
    for _, p in ipairs(xml.all(paths_node, "path")) do
      table.insert(paths, {
        path = vim.trim(xml.text(p)),
        action = xml.attr(p, "action"),
        kind = xml.attr(p, "kind"),
        copyfrom = xml.attr(p, "copyfrom-path"),
      })
    end
    table.insert(revs, {
      revision = tonumber(xml.attr(entry, "revision")),
      author = xml.text(xml.find(entry, "author")),
      date = xml.text(xml.find(entry, "date")),
      message = vim.trim(xml.text(xml.find(entry, "msg"))),
      paths = paths,
    })
  end
  return revs
end

return M
