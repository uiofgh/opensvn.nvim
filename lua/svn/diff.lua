local encoding = require "svn.encoding"

local M = {}

local function split_lines(s)
  local lines = vim.split(s, "\n", { plain = true })
  for i, l in ipairs(lines) do lines[i] = l:gsub("\r$", "") end
  if #lines > 0 and lines[#lines] == "" then table.remove(lines) end
  return lines
end

function M.parse(text)
  local files, cur_file, cur_hunk = {}, nil, nil
  for _, raw in ipairs(split_lines(text)) do
    local path = raw:match "^Index: (.+)$"
    if path then
      cur_file = { path = path, hunks = {}, header = { raw } }
      table.insert(files, cur_file)
      cur_hunk = nil
    elseif cur_file then
      local hunk_header = raw:match "^@@ [^@]+ @@"
      if hunk_header then
        cur_hunk = { header = raw, lines = {} }
        table.insert(cur_file.hunks, cur_hunk)
      elseif cur_hunk then
        local first = raw:sub(1, 1)
        local kind = "ctx"
        if first == "+" then
          kind = "add"
        elseif first == "-" then
          kind = "del"
        elseif first == "\\" then
          kind = "meta"
        end
        table.insert(cur_hunk.lines, { kind = kind, text = raw })
      else
        table.insert(cur_file.header, raw)
      end
    end
  end
  return files
end

function M.render(text, fallbacks)
  local files = M.parse(text)
  local lines, highlights = {}, {}
  local function push(line, hl)
    table.insert(lines, encoding.display_line(line, fallbacks))
    if hl then table.insert(highlights, { line = #lines - 1, group = hl }) end
  end
  for _, file in ipairs(files) do
    for _, h in ipairs(file.header) do
      if h:match "^Index:" then
        push(h, "SvnHeader")
      elseif h:match "^%+%+%+" then
        push(h, "SvnDiffAdd")
      elseif h:match "^%-%-%-" then
        push(h, "SvnDiffDelete")
      else
        push(h)
      end
    end
    for _, hunk in ipairs(file.hunks) do
      push(hunk.header, "SvnDiffHunk")
      for _, l in ipairs(hunk.lines) do
        local group = l.kind == "add" and "SvnDiffAdd" or (l.kind == "del" and "SvnDiffDelete" or nil)
        push(l.text, group)
      end
    end
  end
  return { lines = lines, highlights = highlights, files = files }
end

local function synthesize_header(path)
  return {
    "Index: " .. path,
    string.rep("=", 67),
    "--- " .. path .. "\t(revision 0)",
    "+++ " .. path .. "\t(working copy)",
  }
end

function M.new_file_lines(path, content_lines)
  local lines = synthesize_header(path)
  table.insert(lines, ("@@ -0,0 +1,%d @@"):format(#content_lines))
  for _, l in ipairs(content_lines) do table.insert(lines, "+" .. l) end
  return lines
end

function M.deleted_file_lines(path, content_lines)
  local lines = {
    "Index: " .. path,
    string.rep("=", 67),
    "--- " .. path .. "\t(base)",
    "+++ " .. path .. "\t(nonexistent)",
    ("@@ -1,%d +0,0 @@"):format(#content_lines),
  }
  for _, l in ipairs(content_lines) do table.insert(lines, "-" .. l) end
  return lines
end

return M
