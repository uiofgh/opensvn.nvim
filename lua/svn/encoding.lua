local M = {}

local function is_valid_utf8(s)
  local i, n = 1, #s
  while i <= n do
    local b = s:byte(i)
    if b < 0x80 then
      i = i + 1
    elseif b >= 0xC2 and b <= 0xDF then
      local b2 = s:byte(i + 1)
      if not b2 or b2 < 0x80 or b2 > 0xBF then return false end
      i = i + 2
    elseif b >= 0xE0 and b <= 0xEF then
      local b2, b3 = s:byte(i + 1), s:byte(i + 2)
      if not b2 or not b3 or b2 < 0x80 or b2 > 0xBF or b3 < 0x80 or b3 > 0xBF then return false end
      if b == 0xE0 and b2 < 0xA0 then return false end
      if b == 0xED and b2 > 0x9F then return false end
      i = i + 3
    elseif b >= 0xF0 and b <= 0xF4 then
      local b2, b3, b4 = s:byte(i + 1), s:byte(i + 2), s:byte(i + 3)
      if not b2 or not b3 or not b4 then return false end
      if b2 < 0x80 or b2 > 0xBF or b3 < 0x80 or b3 > 0xBF or b4 < 0x80 or b4 > 0xBF then return false end
      if b == 0xF0 and b2 < 0x90 then return false end
      if b == 0xF4 and b2 > 0x8F then return false end
      i = i + 4
    else
      return false
    end
  end
  return true
end

M.is_valid_utf8 = is_valid_utf8

function M.decode_line(line, fallbacks)
  if is_valid_utf8(line) then return line, "utf-8" end
  if line:find("\0", 1, true) then return nil, "binary" end
  for _, encname in ipairs(fallbacks or { "gb18030", "gbk" }) do
    local ok, converted = pcall(vim.fn.iconv, line, encname, "utf-8")
    if ok and type(converted) == "string" and converted ~= "" and is_valid_utf8(converted) then
      return converted, encname
    end
  end
  return nil, "undecodable"
end

function M.display_line(line, fallbacks)
  local decoded = M.decode_line(line, fallbacks)
  if decoded then return decoded end
  return "[binary/undecodable content]"
end

function M.decode_lines(lines, fallbacks)
  local out = {}
  for i, line in ipairs(lines) do out[i] = M.display_line(line, fallbacks) end
  return out
end

return M
