local M = {}

local function decode_entities(s)
  s = s:gsub("&#x([%x]+);", function(hex) return vim.fn.nr2char(tonumber(hex, 16)) end)
  s = s:gsub("&#(%d+);", function(dec) return vim.fn.nr2char(tonumber(dec, 10)) end)
  local map = { amp = "&", lt = "<", gt = ">", quot = '"', apos = "'" }
  return (s:gsub("&(%a+);", function(name) return map[name] or ("&" .. name .. ";") end))
end

local function parse_tag(s, i)
  local j = s:find("[%s/>]", i, false)
  if not j then error "unterminated tag name" end
  local name = s:sub(i, j - 1)
  local attrs = {}
  i = j
  while i <= #s do
    local c = s:sub(i, i)
    if c == ">" then return name, attrs, i + 1, false end
    if c == "/" and s:sub(i + 1, i + 1) == ">" then return name, attrs, i + 2, true end
    if c == "/" then
      i = i + 1
    elseif c:match "%s" then
      i = i + 1
    else
      local k = s:find("[%s=/>]", i, false)
      if not k then error "unterminated attribute" end
      local key = s:sub(i, k - 1)
      i = k
      while s:sub(i, i):match "%s" do i = i + 1 end
      if s:sub(i, i) == "=" then
        i = i + 1
        while s:sub(i, i):match "%s" do i = i + 1 end
        local quote = s:sub(i, i)
        if quote ~= '"' and quote ~= "'" then error("expected quoted value for attribute " .. key) end
        local vstart = i + 1
        local vend = s:find(quote, vstart, true)
        if not vend then error("unterminated attribute value for " .. key) end
        attrs[key] = decode_entities(s:sub(vstart, vend - 1))
        i = vend + 1
      else
        attrs[key] = key
      end
    end
  end
  error "unterminated tag"
end

function M.parse(s)
  if type(s) ~= "string" then error "xml.parse expects a string" end
  local stack, root = {}, nil
  local i = 1
  while i <= #s do
    local lt = s:find("<", i, true)
    if not lt then
      if #stack > 0 then
        local node = stack[#stack]
        node.text = node.text .. decode_entities(s:sub(i))
      end
      break
    end
    if lt > i and #stack > 0 then
      local node = stack[#stack]
      node.text = node.text .. decode_entities(s:sub(i, lt - 1))
    end
    if s:sub(lt, lt + 3) == "<!--" then
      local close = s:find("-->", lt + 4, true)
      if not close then error "unterminated comment" end
      i = close + 3
    elseif s:sub(lt, lt + 8) == "<![CDATA[" then
      local close = s:find("]]>", lt + 9, true)
      if not close then error "unterminated CDATA" end
      if #stack > 0 then
        local node = stack[#stack]
        node.text = node.text .. s:sub(lt + 9, close - 1)
      end
      i = close + 3
    elseif s:sub(lt, lt + 1) == "<?" then
      local close = s:find("?>", lt + 2, true)
      if not close then error "unterminated processing instruction" end
      i = close + 2
    elseif s:sub(lt, lt + 1) == "</" then
      local close = s:find(">", lt + 2, true)
      if not close then error "unterminated closing tag" end
      local name = s:sub(lt + 2, close - 1):match "^%s*([%w_:.-]+)"
      local node = table.remove(stack)
      if not node or node.name ~= name then error("mismatched closing tag: " .. tostring(name)) end
      i = close + 1
    else
      local name, attrs, ni, self_closing = parse_tag(s, lt + 1)
      local node = { name = name, attrs = attrs, children = {}, text = "" }
      if #stack == 0 then
        if root then error "multiple root elements" end
        root = node
      else
        table.insert(stack[#stack].children, node)
      end
      if not self_closing then table.insert(stack, node) end
      i = ni
    end
  end
  if #stack > 0 then error("unclosed tag: " .. stack[#stack].name) end
  if not root then error "no root element" end
  return root
end

function M.attr(node, name) return node and node.attrs and node.attrs[name] end

function M.find(node, name)
  if not node then return nil end
  for _, child in ipairs(node.children) do
    if child.name == name then return child end
  end
  return nil
end

function M.all(node, name)
  local out = {}
  if not node then return out end
  for _, child in ipairs(node.children) do
    if child.name == name then table.insert(out, child) end
  end
  return out
end

function M.text(node)
  if not node then return "" end
  local parts = { node.text }
  for _, child in ipairs(node.children) do table.insert(parts, M.text(child)) end
  return table.concat(parts)
end

return M
