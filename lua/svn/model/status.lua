local xml = require "svn.xml"

local M = {}

local letters = {
  modified = "M",
  added = "A",
  deleted = "D",
  replaced = "R",
  conflicted = "C",
  unversioned = "?",
  missing = "!",
  obstructed = "~",
  ignored = "I",
  external = "E",
  incomplete = "!",
}

local function parse_entry(entry)
  local wc = xml.find(entry, "wc-status")
  if not wc then return nil end
  local item = xml.attr(wc, "item") or "none"
  local props = xml.attr(wc, "props") or "none"
  local tree = xml.attr(wc, "tree-conflicted") == "true"
  local letter = letters[item]
  if item == "normal" and props == "modified" then letter = "M" end
  if item == "normal" and props ~= "modified" then letter = nil end
  if tree then letter = "C" end
  local commit = xml.find(wc, "commit")
  local repos = xml.find(entry, "repos-status")
  return {
    path = xml.attr(entry, "path"),
    item = item,
    props = props,
    props_modified = props == "modified",
    revision = tonumber(xml.attr(wc, "revision")),
    tree_conflicted = tree,
    copied = xml.attr(wc, "copied") == "true",
    letter = letter,
    commit = commit and {
      revision = tonumber(xml.attr(commit, "revision")),
      author = xml.text(xml.find(commit, "author")),
      date = xml.text(xml.find(commit, "date")),
    } or nil,
    remote = repos and xml.attr(repos, "item") or nil,
  }
end

function M.parse(text)
  local root = xml.parse(text)
  local entries = {}
  for _, target in ipairs(xml.all(root, "target")) do
    for _, entry in ipairs(xml.all(target, "entry")) do
      local e = parse_entry(entry)
      if e then table.insert(entries, e) end
    end
  end
  if #entries == 0 then
    for _, entry in ipairs(xml.all(root, "entry")) do
      local e = parse_entry(entry)
      if e then table.insert(entries, e) end
    end
  end
  local against = xml.find(root, "against")
  return { entries = entries, against = tonumber(against and xml.attr(against, "revision")) }
end

function M.remote_count(entries)
  local n = 0
  for _, e in ipairs(entries) do
    if e.remote and e.remote ~= "none" then n = n + 1 end
  end
  return n
end

function M.filter_artifacts(entries)
  local conflicted = {}
  for _, e in ipairs(entries) do
    if e.item == "conflicted" then conflicted[e.path] = true end
  end
  local out = {}
  for _, e in ipairs(entries) do
    local artifact = false
    if e.item == "unversioned" then
      for base in pairs(conflicted) do
        if e.path == base .. ".mine" or e.path == base .. ".prej" then
          artifact = true
          break
        end
        if e.path:match("^" .. vim.pesc(base) .. "%.r%d+$") then
          artifact = true
          break
        end
      end
    end
    if not artifact then table.insert(out, e) end
  end
  return out
end

return M
