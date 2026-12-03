local xml = require "svn.xml"

local M = {}

function M.parse(text)
  local root = xml.parse(text)
  local entry = xml.find(root, "entry")
  assert(entry, "info: missing entry")
  local repo = xml.find(entry, "repository")
  local wc = xml.find(entry, "wc-info")
  local relative = xml.text(xml.find(entry, "relative-url"))
  return {
    url = xml.text(xml.find(entry, "url")),
    repo_root = xml.text(xml.find(repo, "root")),
    wcroot = xml.text(xml.find(wc, "wcroot-abspath")),
    revision = tonumber(xml.attr(entry, "revision")) or 0,
    relative_url = relative:gsub("^%^", ""),
  }
end

return M
