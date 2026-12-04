local M = {}

local buf_counter = 0

function M.escape_winbar(s)
  return (s:gsub("%%", "%%%%"))
end

function M.truncate_middle(s, width)
  if width <= 0 then return "" end
  if vim.fn.strdisplaywidth(s) <= width then return s end
  local ell = "…"
  local keep = width - vim.fn.strdisplaywidth(ell)
  if keep <= 0 then return ell end
  local left = math.floor(keep / 2)
  local right = keep - left
  local chars = vim.fn.strchars(s)
  local first = vim.fn.strcharpart(s, 0, left)
  local last = vim.fn.strcharpart(s, chars - right, right)
  return first .. ell .. last
end

function M.build_lines(specs)
  local lines, highlights = {}, {}
  for i, spec in ipairs(specs) do
    if type(spec) == "string" then
      lines[i] = spec
    else
      lines[i] = spec.text
      if spec.hl then table.insert(highlights, { line = i - 1, group = spec.hl }) end
    end
  end
  return { lines = lines, highlights = highlights }
end

function M.scratch(name, opts)
  opts = opts or {}
  buf_counter = buf_counter + 1
  local buf = vim.api.nvim_create_buf(false, true)
  vim.api.nvim_buf_set_name(buf, ("opensvn://%s-%d"):format(name, buf_counter))
  vim.bo[buf].buftype = "nofile"
  vim.bo[buf].bufhidden = "wipe"
  vim.bo[buf].swapfile = false
  vim.bo[buf].modifiable = true
  vim.bo[buf].filetype = opts.filetype or ""
  if opts.syntax then vim.bo[buf].syntax = opts.syntax end
  if opts.readonly then
    vim.bo[buf].readonly = true
  end
  return buf
end

function M.set_buffer(buf, built)
  if not vim.api.nvim_buf_is_valid(buf) then return end
  local was_readonly = vim.bo[buf].readonly
  if was_readonly then vim.bo[buf].readonly = false end
  vim.bo[buf].modifiable = true
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, built.lines or {})
  vim.bo[buf].modifiable = false
  vim.bo[buf].readonly = was_readonly
  local ns = vim.api.nvim_create_namespace("svn-ui-" .. buf)
  vim.api.nvim_buf_clear_namespace(buf, ns, 0, -1)
  for _, hl in ipairs(built.highlights or {}) do
    vim.api.nvim_buf_set_extmark(buf, ns, hl.line, 0, { line_hl_group = hl.group })
  end
  return ns
end

function M.set_extmark_highlights(buf, namespace, highlights)
  if not vim.api.nvim_buf_is_valid(buf) then return end
  vim.api.nvim_buf_clear_namespace(buf, namespace, 0, -1)
  for _, hl in ipairs(highlights or {}) do
    vim.api.nvim_buf_set_extmark(buf, namespace, hl.line, 0, { line_hl_group = hl.group })
  end
end

function M.winbar(win, text)
  if not vim.api.nvim_win_is_valid(win) then return end
  pcall(vim.api.nvim_set_option_value, "winbar", M.escape_winbar(text), { win = win })
end

function M.set_win_opts(win)
  local opts = {
    number = false,
    relativenumber = false,
    signcolumn = "no",
    foldcolumn = "0",
    wrap = false,
    spell = false,
    cursorline = true,
    list = false,
  }
  for k, v in pairs(opts) do pcall(vim.api.nvim_set_option_value, k, v, { win = win }) end
end

function M.split_lines(data)
  local lines = vim.split(data, "\n", { plain = true })
  for i, l in ipairs(lines) do lines[i] = l:gsub("\r$", "") end
  if #lines > 0 and lines[#lines] == "" then table.remove(lines) end
  return lines
end

return M
