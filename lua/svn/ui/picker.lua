local render = require "svn.ui.render"

local M = {}

---Open a floating list with a live message preview.
---@param items table[] { label = string, message = string }
---@param opts table|nil { title = string }
---@param on_choice fun(idx: integer, item: table)|nil
function M.open(items, opts, on_choice)
  opts = opts or {}
  if not items or #items == 0 then
    vim.notify("No recent messages", vim.log.levels.WARN, { title = "opensvn" })
    return
  end

  local labels, max_label = {}, 0
  for i, item in ipairs(items) do
    labels[i] = item.label or item.message or ""
    max_label = math.max(max_label, vim.fn.strdisplaywidth(labels[i]))
  end

  local preview_enabled = opts.preview ~= false
  local columns, lines = vim.o.columns, vim.o.lines
  local side = preview_enabled and columns >= 100
  local list_width = math.min(math.max(max_label + 4, 40), columns - 8)
  local list_height, preview_width, preview_height, total_width, total_height
  if preview_enabled then
    preview_width = side and math.min(70, math.max(30, columns - list_width - 8)) or list_width
    local height = math.min(#items + 2, math.max(6, math.floor(lines * 0.5)), lines - 6)
    list_height = side and height or math.max(4, math.floor(height * 0.6))
    total_height = side and list_height or math.min(lines - 6, list_height + 4)
    preview_height = side and height or math.max(2, total_height - list_height - 2)
    total_width = side and (list_width + 2 + preview_width) or list_width
  else
    list_height = math.min(#items, math.max(6, math.floor(lines * 0.7)), lines - 6)
    total_width = list_width
    total_height = list_height
  end
  local row = math.max(0, math.min(math.floor((lines - total_height) / 2) - 1, lines - total_height - 4))
  local col = math.max(0, math.floor((columns - total_width) / 2))

  local list_buf = render.scratch("picker-list", { filetype = "svnpicker" })
  render.set_buffer(list_buf, render.build_lines(labels))
  local preview_buf
  if preview_enabled then
    preview_buf = render.scratch("picker-preview", { readonly = true, filetype = "svnpicker" })
  end

  local st = { list_buf = list_buf, preview_buf = preview_buf }

  local function close()
    if st.closed then return end
    st.closed = true
    for _, win in ipairs { st.list_win, st.preview_win } do
      if win and vim.api.nvim_win_is_valid(win) then pcall(vim.api.nvim_win_close, win, true) end
    end
    for _, buf in ipairs { list_buf, preview_buf } do
      if buf and vim.api.nvim_buf_is_valid(buf) then pcall(vim.api.nvim_buf_delete, buf, { force = true }) end
    end
  end

  local function current_item()
    if not st.list_win or not vim.api.nvim_win_is_valid(st.list_win) then return nil, nil end
    local idx = vim.api.nvim_win_get_cursor(st.list_win)[1]
    return idx, items[idx]
  end

  local function update_preview()
    if not (st.preview_win and vim.api.nvim_win_is_valid(st.preview_win)) then return end
    local _, item = current_item()
    if not item then return end
    local preview = vim.split(item.message or "", "\n", { plain = true })
    if #preview == 0 then preview = { "" } end
    render.set_buffer(preview_buf, { lines = preview })
    pcall(vim.api.nvim_win_set_cursor, st.preview_win, { 1, 0 })
  end

  st.list_win = vim.api.nvim_open_win(list_buf, true, {
    relative = "editor",
    width = list_width,
    height = list_height,
    row = row,
    col = col,
    style = "minimal",
    border = "rounded",
    title = (" %s · %d · j/k · <CR> select · q close "):format(opts.title or "Recent commit messages", #items),
  })
  vim.api.nvim_set_option_value("cursorline", true, { win = st.list_win })
  vim.api.nvim_set_option_value("wrap", false, { win = st.list_win })

  if preview_enabled then
    st.preview_win = vim.api.nvim_open_win(preview_buf, false, {
      relative = "editor",
      width = preview_width,
      height = preview_height,
      row = side and row or (row + list_height + 2),
      col = side and (col + list_width + 2) or col,
      style = "minimal",
      border = "rounded",
      title = " message ",
    })
    vim.api.nvim_set_option_value("wrap", true, { win = st.preview_win })
  end

  pcall(vim.api.nvim_win_set_cursor, st.list_win, { 1, 0 })
  update_preview()

  local group = vim.api.nvim_create_augroup("svn-picker-" .. list_buf, { clear = true })
  vim.api.nvim_create_autocmd("CursorMoved", {
    group = group,
    buffer = list_buf,
    callback = update_preview,
  })
  vim.api.nvim_create_autocmd("BufWipeout", {
    group = group,
    buffer = list_buf,
    callback = function()
      pcall(vim.api.nvim_del_augroup_by_id, group)
      close()
    end,
  })

  local function confirm()
    local idx, item = current_item()
    close()
    if on_choice and item then on_choice(idx, item) end
  end
  local function cancel()
    close()
  end
  local buffers = preview_enabled and { list_buf, preview_buf } or { list_buf }
  for _, buf in ipairs(buffers) do
    vim.keymap.set("n", "<CR>", confirm, { buffer = buf, silent = true, nowait = true })
    vim.keymap.set("n", "q", cancel, { buffer = buf, silent = true })
    vim.keymap.set("n", "<Esc>", cancel, { buffer = buf, silent = true })
  end
  vim.api.nvim_set_current_win(st.list_win)
end

return M
