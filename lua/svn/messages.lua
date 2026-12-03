local M = {}

M.opts = {
  path = vim.fn.stdpath "state" .. "/opensvn.nvim/messages.json",
  limit = 50,
}

function M.configure(opts)
  M.opts = vim.tbl_extend("force", M.opts, opts or {})
end

local function read_all()
  local f = io.open(M.opts.path, "r")
  if not f then return {} end
  local data = f:read "*a"
  f:close()
  local ok, decoded = pcall(vim.json.decode, data)
  if not ok or type(decoded) ~= "table" then return {} end
  return decoded
end

local function write_all(list)
  vim.fn.mkdir(vim.fs.dirname(M.opts.path), "p")
  local f = io.open(M.opts.path, "w")
  if not f then return end
  f:write(vim.json.encode(list))
  f:close()
end

function M.list()
  return read_all()
end

function M.add(message)
  if not message or message == "" then return end
  local list = read_all()
  local out = { message }
  for _, item in ipairs(list) do
    if item ~= message and #out < M.opts.limit then table.insert(out, item) end
  end
  write_all(out)
end

return M
