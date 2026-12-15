local cli = require "svn.cli"
local blame_model = require "svn.model.blame"
local config = require "svn.config"
local render = require "svn.ui.render"
local layout = require "svn.ui.layout"
local blame = require "svn.ui.blame"
local encoding = require "svn.encoding"

local M = {}

local VIEW = "blame-prev"

local state = {
  tab = nil,
  buf = nil,
  win = nil,
  ns = nil,
  file = nil,
  filetype = "",
  entries = {},
  idx = 0,
  messages = {},
  gen = 0,
  augroup = nil,
  timer = nil,
}

local function notify(msg, level)
  vim.notify(msg, level or vim.log.levels.INFO, { title = "opensvn" })
end

---Map a 1-based line in `from_lines` to the corresponding line in `to_lines`.
---@param from_lines string[]
---@param to_lines string[]
---@param row integer
---@return integer
function M.map_line(from_lines, to_lines, row)
  local n_from, n_to = #from_lines, #to_lines
  if n_from == 0 or n_to == 0 then return 1 end
  row = math.max(1, math.min(row or 1, n_from))
  local hunks = vim.diff(table.concat(from_lines, "\n"), table.concat(to_lines, "\n"), { result_type = "indices" })
  local delta = 0
  for _, h in ipairs(hunks) do
    local start_a, count_a, start_b, count_b = h[1], h[2], h[3], h[4]
    if row < start_a then break end
    if count_a > 0 and row < start_a + count_a then
      return math.max(1, math.min(start_b, n_to))
    end
    delta = delta + (count_b - count_a)
  end
  return math.max(1, math.min(row + delta, n_to))
end

local function reset()
  if state.augroup then pcall(vim.api.nvim_del_augroup_by_id, state.augroup) end
  if state.timer then pcall(vim.uv.timer_stop, state.timer) end
  state.tab = nil
  state.buf = nil
  state.win = nil
  state.ns = nil
  state.file = nil
  state.filetype = ""
  state.entries = {}
  state.idx = 0
  state.messages = {}
  state.gen = (state.gen or 0) + 1
  state.augroup = nil
  state.timer = nil
end

local function view_win()
  if state.win and vim.api.nvim_win_is_valid(state.win) then return state.win end
  if state.buf and vim.api.nvim_buf_is_valid(state.buf) then
    local win = vim.fn.bufwinid(state.buf)
    if win ~= -1 then
      state.win = win
      return win
    end
  end
  return nil
end

local function render_current()
  if not state.buf or not vim.api.nvim_buf_is_valid(state.buf) or not state.ns then return end
  vim.api.nvim_buf_clear_namespace(state.buf, state.ns, 0, -1)
  local entry = state.entries[state.idx]
  if not entry then return end
  local win = view_win()
  if not win then return end
  local row = vim.api.nvim_win_get_cursor(win)[1]
  local line = entry.blame and entry.blame[row]
  if not line then return end
  local count = vim.api.nvim_buf_line_count(state.buf)
  if count == 0 then return end
  row = math.max(1, math.min(row, count))
  local opts = config.get().blame
  local format_opts = vim.tbl_extend("force", {}, opts, { max_width = blame.annotation_width(state.buf, opts) })
  local msg = line.revision and state.messages[line.revision] or nil
  local text = blame.format(line, format_opts, msg)
  pcall(vim.api.nvim_buf_set_extmark, state.buf, state.ns, row - 1, 0, {
    virt_text = { { text, "SvnBlame" } },
    virt_text_pos = "eol",
  })
end

local function update_winbar(entry)
  local win = view_win()
  if not win or not entry then return end
  local path = state.file and vim.fn.fnamemodify(state.file, ":~:.") or ""
  render.winbar(win, ("blame previous · %s @r%d · <BS> back · ? help"):format(path, entry.rev))
end

local function filetype_for(file)
  local ok, ft = pcall(vim.filetype.match, { filename = vim.fs.basename(file) })
  if ok and ft then return ft end
  return ""
end

local function content_lines(data)
  local lines = render.split_lines(data)
  local fallbacks = config.get().encoding.fallback
  for i, l in ipairs(lines) do lines[i] = encoding.display_line(l, fallbacks) end
  return lines
end

local function decode_content(data)
  if data:find("\0", 1, true) then
    return { lines = { "[binary file · cannot annotate]" }, binary = true }
  end
  return { lines = content_lines(data), binary = false }
end

local function show_entry(entry, cursor_row)
  local buf = state.buf
  if not buf or not vim.api.nvim_buf_is_valid(buf) then return end
  vim.bo[buf].filetype = state.filetype or ""
  render.set_buffer(buf, { lines = entry.content or {} })
  update_winbar(entry)
  local win = view_win()
  if win and cursor_row then
    local count = math.max(1, vim.api.nvim_buf_line_count(buf))
    vim.api.nvim_win_set_cursor(win, { math.max(1, math.min(cursor_row, count)), 0 })
  end
  render_current()
end

local function fetch_entry_messages(entry)
  if not entry or entry.binary or not entry.blame then return end
  local revs = {}
  for _, line in pairs(entry.blame) do
    if line.revision and not state.messages[line.revision] then
      table.insert(revs, line.revision)
    end
  end
  if #revs == 0 then return end
  local file = state.file
  blame.fetch_messages(file, revs, function(messages)
    if file ~= state.file then return end
    if not state.buf or not vim.api.nvim_buf_is_valid(state.buf) then return end
    for rev, msg in pairs(messages) do state.messages[rev] = msg end
    render_current()
  end)
end

local function setup_autocmds(buf)
  state.augroup = vim.api.nvim_create_augroup("svn-blame-prev-" .. buf, { clear = true })
  vim.api.nvim_create_autocmd({ "CursorMoved", "CursorMovedI" }, {
    group = state.augroup,
    buffer = buf,
    callback = function()
      if state.timer then pcall(vim.uv.timer_stop, state.timer) end
      state.timer = vim.defer_fn(function()
        render_current()
      end, config.get().blame.delay_ms or 150)
    end,
  })
  vim.api.nvim_create_autocmd("BufWipeout", {
    group = state.augroup,
    buffer = buf,
    callback = function() reset() end,
  })
end

local function setup_keymaps(buf)
  local function map(lhs, rhs, desc)
    vim.keymap.set("n", lhs, rhs, { buffer = buf, silent = true, nowait = true, desc = desc })
  end
  map("q", function() layout.close_view(VIEW) end, "opensvn: close blame previous")
  map("<BS>", function() M.back() end, "opensvn: newer version in history")
  map("?", function() require("svn.ui.help").open "blame" end, "opensvn: help")
end

local function ensure_view()
  if state.buf and (not vim.api.nvim_buf_is_valid(state.buf) or not layout.valid(VIEW)) then
    reset()
  end
  layout.open_tab(VIEW, function(v)
    local buf = render.scratch("blame-prev", { readonly = true })
    local win = vim.api.nvim_get_current_win()
    vim.api.nvim_win_set_buf(win, buf)
    render.set_win_opts(win)
    state.tab = v.tab
    state.buf = buf
    state.win = win
    state.ns = vim.api.nvim_create_namespace("svn-blame-prev")
    v.ctx = state
    if config.get().keymaps.blame_prev then setup_keymaps(buf) end
    setup_autocmds(buf)
  end)
  local win = view_win()
  if win then vim.api.nvim_set_current_win(win) end
end

local function apply_entry(file, revision, from, from_view, results)
  local target = revision - 1
  local decoded = decode_content(results.prev_content or "")
  local blame_lines = {}
  if not decoded.binary then
    local ok, parsed = pcall(blame_model.parse, results.blame or "")
    if not ok then
      notify("Failed to parse svn blame output", vim.log.levels.ERROR)
      return
    end
    blame_lines = parsed
  end
  local entry = { rev = target, line = 1, content = decoded.lines, blame = blame_lines, binary = decoded.binary }
  if not decoded.binary then
    local at_rev = content_lines(results.rev_content or "")
    local l1 = M.map_line(from.lines, at_rev, from.row)
    entry.line = M.map_line(at_rev, decoded.lines, l1)
  end
  if from_view then
    local cur = state.entries[state.idx]
    local win = view_win()
    if cur and win then cur.cursor = vim.api.nvim_win_get_cursor(win)[1] end
    for i = #state.entries, state.idx + 1, -1 do state.entries[i] = nil end
    table.insert(state.entries, entry)
    state.idx = #state.entries
  else
    if state.file ~= file then state.messages = {} end
    state.file = file
    state.filetype = filetype_for(file)
    state.entries = { entry }
    state.idx = 1
  end
  ensure_view()
  show_entry(entry, entry.line)
  fetch_entry_messages(entry)
end

local function is_missing_error(stderr)
  return stderr:find("E195012", 1, true) ~= nil
    or stderr:find("W160013", 1, true) ~= nil
    or stderr:find("E200009", 1, true) ~= nil
end

local function open_previous(file, line, from, from_view)
  if not line then
    notify "No blame information for this line"
    return
  end
  if line.is_local then
    notify "Uncommitted line has no revision"
    return
  end
  local revision = line.revision
  if not revision or revision <= 1 then
    notify(("No previous version before r%d"):format(revision or 0), vim.log.levels.WARN)
    return
  end
  local target = revision - 1
  if not from_view then notify "Loading previous version…" end
  local gen = state.gen + 1
  state.gen = gen
  local cwd = vim.fs.dirname(file)
  local results = {}
  local pending = 3
  local failed = nil
  local function on_result(res, key)
    pending = pending - 1
    if failed == nil and res.code ~= 0 then failed = res end
    results[key] = res.stdout or ""
    if pending > 0 then return end
    if gen ~= state.gen then return end
    if failed then
      local err = vim.trim(failed.stderr or "")
      if is_missing_error(err) then
        notify(("No previous version before r%d"):format(revision), vim.log.levels.WARN)
      else
        notify("Blame previous failed: " .. err, vim.log.levels.ERROR)
      end
      return
    end
    apply_entry(file, revision, from, from_view, results)
  end
  cli.run({ "cat", "-r", tostring(target), "--", file }, {
    cwd = cwd,
    on_exit = function(res) on_result(res, "prev_content") end,
  })
  cli.run({ "blame", "--xml", "-r", "1:" .. tostring(target), "--", file }, {
    cwd = cwd,
    on_exit = function(res) on_result(res, "blame") end,
  })
  cli.run({ "cat", "-r", tostring(revision), "--", file }, {
    cwd = cwd,
    on_exit = function(res) on_result(res, "rev_content") end,
  })
end

---If `buf` is the previous-version view, return the traced file path and the
---blame entry for `row` (defaults to the cursor row).
---@param buf integer
---@param row integer|nil
---@return string|nil file, table|nil line
function M.view_line(buf, row)
  if not buf or buf == 0 then buf = vim.api.nvim_get_current_buf() end
  if not state.buf or buf ~= state.buf or not vim.api.nvim_buf_is_valid(buf) then return nil end
  local entry = state.entries[state.idx]
  if not entry then return state.file, nil end
  if not row then
    local win = view_win()
    if not win then return state.file, nil end
    row = vim.api.nvim_win_get_cursor(win)[1]
  end
  return state.file, entry.blame and entry.blame[row] or nil
end

function M.prev(buf)
  if not buf or buf == 0 then buf = vim.api.nvim_get_current_buf() end
  require("svn").ensure_setup()
  if state.buf and buf == state.buf and vim.api.nvim_buf_is_valid(buf) then
    local file, line = M.view_line(buf)
    local entry = state.entries[state.idx]
    local win = view_win()
    if not file or not entry or not win then return end
    local row = vim.api.nvim_win_get_cursor(win)[1]
    open_previous(file, line, { lines = entry.content or {}, row = row }, true)
    return
  end
  local name = vim.api.nvim_buf_get_name(buf)
  if name == "" or vim.bo[buf].buftype ~= "" then
    notify("Blame previous needs a file buffer", vim.log.levels.WARN)
    return
  end
  local win = vim.api.nvim_get_current_win()
  if vim.api.nvim_win_get_buf(win) ~= buf then win = vim.fn.bufwinid(buf) end
  if win == -1 then
    notify("Buffer is not visible in a window", vim.log.levels.WARN)
    return
  end
  local row = vim.api.nvim_win_get_cursor(win)[1]
  local from = { lines = vim.api.nvim_buf_get_lines(buf, 0, -1, false), row = row }
  local st = blame.state(buf)
  if st and st.lines then
    open_previous(name, st.lines[row], from, false)
    return
  end
  notify "Loading previous version…"
  local gen = state.gen + 1
  state.gen = gen
  cli.run({ "blame", "--xml", "--", name }, {
    cwd = vim.fs.dirname(name),
    on_exit = function(res)
      if gen ~= state.gen then return end
      if res.code ~= 0 then
        notify("Blame failed: " .. vim.trim(res.stderr or ""), vim.log.levels.ERROR)
        return
      end
      local ok, lines = pcall(blame_model.parse, res.stdout)
      if not ok then
        notify("Failed to parse svn blame output", vim.log.levels.ERROR)
        return
      end
      open_previous(name, lines[row], from, false)
    end,
  })
end

function M.back(buf)
  if not state.buf or not vim.api.nvim_buf_is_valid(state.buf) then return end
  if buf and buf ~= 0 and buf ~= state.buf then return end
  if state.idx <= 1 then
    notify "No newer version in history"
    return
  end
  local cur = state.entries[state.idx]
  local win = view_win()
  if cur and win then cur.cursor = vim.api.nvim_win_get_cursor(win)[1] end
  state.gen = state.gen + 1
  state.idx = state.idx - 1
  local entry = state.entries[state.idx]
  show_entry(entry, entry.cursor or entry.line)
  fetch_entry_messages(entry)
end

return M
