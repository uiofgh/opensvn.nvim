local cli = require "svn.cli"
local config = require "svn.config"
local encoding = require "svn.encoding"
local buffer_util = require "svn.buffer"

local M = {}

local ns = vim.api.nvim_create_namespace "svn-signs"
local states = {}
local installed = false
local FOCUS_REFRESH_MS = 300

local function notify(msg, level)
  vim.notify(msg, level or vim.log.levels.INFO, { title = "opensvn" })
end

---Join normalized lines into the string form expected by vim.diff().
---@param lines string[]
---@return string
function M.join_lines(lines)
  if #lines == 0 then return "" end
  return table.concat(lines, "\n") .. "\n"
end

---Decode raw BASE bytes into UTF-8 lines.
---@param raw string
---@param fallbacks string[]
---@return string[]|nil lines
---@return string|nil reason "binary" | "undecodable"
function M.decode_base(raw, fallbacks)
  if raw:find("\0", 1, true) then return nil, "binary" end
  raw = raw:gsub("^\239\187\191", "") -- UTF-8 BOM
  raw = raw:gsub("\r\n", "\n")
  local parts = vim.split(raw, "\n", { plain = true })
  if #parts > 0 and parts[#parts] == "" then table.remove(parts) end
  local out = {}
  for i, line in ipairs(parts) do
    line = line:gsub("\r$", "")
    if encoding.is_valid_utf8(line) then
      out[i] = line
    else
      local decoded, encname = encoding.decode_line(line, fallbacks)
      if not decoded then return nil, encname == "binary" and "binary" or "undecodable" end
      out[i] = decoded
    end
  end
  return out
end

---Map vim.diff indices hunks onto 1-based buffer lines.
---@param hunks integer[][]
---@param line_count integer
---@return table<integer, string>
function M.signs_from_hunks(hunks, line_count)
  local marks = {}
  for _, h in ipairs(hunks) do
    local start_a, count_a, start_b, count_b = h[1], h[2], h[3], h[4]
    if count_a == 0 then
      for i = 0, count_b - 1 do marks[start_b + i] = "add" end
    elseif count_b == 0 then
      if start_b == 0 then
        marks[1] = "topdelete"
      else
        marks[math.max(1, math.min(start_b + 1, line_count))] = "delete"
      end
    else
      local kind = count_a > count_b and "changedelete" or "change"
      for i = 0, count_b - 1 do marks[start_b + i] = kind end
    end
  end
  return marks
end

---Compute the nvim_buf_set_lines arguments that restore a hunk to BASE.
---@param h integer[]
---@param base_lines string[]
---@return { start: integer, end_: integer, replacement: string[] }
function M.hunk_edit(h, base_lines)
  local start_a, count_a, start_b, count_b = h[1], h[2], h[3], h[4]
  local replacement = {}
  for i = 0, count_a - 1 do replacement[#replacement + 1] = base_lines[start_a + i] end
  if count_a == 0 then
    return { start = start_b - 1, end_ = start_b - 1 + count_b, replacement = {} }
  end
  if count_b == 0 then
    return { start = start_b, end_ = start_b, replacement = replacement }
  end
  return { start = start_b - 1, end_ = start_b - 1 + count_b, replacement = replacement }
end

local function take(lines, start, count)
  local out = {}
  for i = 0, count - 1 do out[#out + 1] = lines[start + i] end
  return out
end

---Render a single hunk as unified-diff lines with real line numbers.
---@param base_lines string[]
---@param cur_lines string[]
---@param h integer[]
---@param path string
---@return string[]
function M.preview_text(base_lines, cur_lines, h, path)
  local start_a, count_a, start_b, count_b = h[1], h[2], h[3], h[4]
  local a = take(base_lines, start_a, count_a)
  local b = take(cur_lines, count_b > 0 and start_b or 1, count_b)
  local body = vim.diff(M.join_lines(a), M.join_lines(b), { result_type = "unified" })
  local lines = vim.split(body, "\n", { plain = true })
  if #lines > 0 and lines[#lines] == "" then table.remove(lines) end
  local header = ("@@ -%d,%d +%d,%d @@"):format(start_a, count_a, start_b, count_b)
  if #lines > 0 and lines[1]:sub(1, 2) == "@@" then
    lines[1] = header
  else
    table.insert(lines, 1, header)
  end
  local out = { "Index: " .. path, "--- " .. path .. "\tBASE", "+++ " .. path .. "\tworking" }
  vim.list_extend(out, lines)
  return out
end

return M
