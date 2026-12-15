local cli = require "svn.cli"
local blame_model = require "svn.model.blame"
local log_model = require "svn.model.log"
local config = require "svn.config"
local buffer_util = require "svn.buffer"
local time = require "svn.time"

local M = {}

function M.eligible(buf)
  return buffer_util.eligible(buf)
end

M.global_mode = "off"

local states = {}
local entry_augroup = nil

local function notify(msg, level)
  vim.notify(msg, level or vim.log.levels.INFO, { title = "opensvn" })
end

local function truncate_end(s, width)
  if vim.fn.strdisplaywidth(s) <= width then return s end
  local ell = "…"
  local out = ""
  local chars = vim.fn.strchars(s)
  for i = 0, chars - 1 do
    local ch = vim.fn.strcharpart(s, i, 1)
    if vim.fn.strdisplaywidth(out .. ch .. ell) > width then break end
    out = out .. ch
  end
  return out .. ell
end

function M.format_date(iso, fmt)
  return time.format(iso, fmt or "%Y-%m-%d")
end

function M.format(line, opts, message)
  opts = opts or {}
  if not line or line.is_local then return "Uncommitted · local change" end
  local excerpt = message or line.message or ""
  excerpt = excerpt:gsub("%s+", " ")
  excerpt = excerpt:gsub("^%s*(.-)%s*$", "%1")
  if opts.excerpt_chars and vim.fn.strchars(excerpt) > opts.excerpt_chars then
    excerpt = vim.fn.strcharpart(excerpt, 0, opts.excerpt_chars) .. "…"
  end
  local parts = { line.author or "?", M.format_date(line.date, opts.date_format) }
  if line.revision then table.insert(parts, "r" .. line.revision) end
  if excerpt ~= "" then table.insert(parts, excerpt) end
  local text = table.concat(parts, " · ")
  if opts.max_width then text = truncate_end(text, opts.max_width) end
  return text
end

function M.annotation_width(buf, opts)
  opts = opts or config.get().blame
  local width = opts.max_width or 60
  local win = vim.fn.bufwinid(buf)
  if win ~= -1 then
    width = math.min(width, math.max(20, vim.api.nvim_win_get_width(win) - 8))
  end
  return width
end

local function available_width(st)
  return M.annotation_width(st.buf, st.opts)
end

local function clear_marks(st)
  if vim.api.nvim_buf_is_valid(st.buf) then
    vim.api.nvim_buf_clear_namespace(st.buf, st.ns, 0, -1)
  end
end

local function cursor_row(st)
  local win = vim.fn.bufwinid(st.buf)
  if win == -1 then return nil end
  return vim.api.nvim_win_get_cursor(win)[1]
end

local function set_mark(st, row, text, hl)
  if not vim.api.nvim_buf_is_valid(st.buf) then return end
  local line_count = vim.api.nvim_buf_line_count(st.buf)
  row = math.max(1, math.min(row, line_count))
  pcall(vim.api.nvim_buf_set_extmark, st.buf, st.ns, row - 1, 0, {
    virt_text = { { text, hl } },
    virt_text_pos = "eol",
  })
end

local function render_current(st)
  if st.mode ~= "current" then return end
  clear_marks(st)
  local row = cursor_row(st)
  if not row then return end
  local line = st.lines and st.lines[row]
  if line then
    local msg = line.revision and st.messages[line.revision] or nil
    local text = M.format(line, vim.tbl_extend("force", {}, st.opts, { max_width = available_width(st) }), msg)
    set_mark(st, row, text, line.is_local and "SvnBlameLocal" or "SvnBlame")
  elseif st.loading then
    set_mark(st, row, "blame loading…", "Comment")
  end
end

function M.fetch_messages(file, revisions, cb)
  local unique = {}
  for _, rev in ipairs(revisions or {}) do
    if rev then unique[rev] = true end
  end
  local list = {}
  for rev in pairs(unique) do
    table.insert(list, rev)
  end
  table.sort(list)
  if #list == 0 then
    if cb then cb {} end
    return
  end
  local args = { "log", "--xml" }
  for _, rev in ipairs(list) do
    table.insert(args, "-r")
    table.insert(args, tostring(rev))
  end
  table.insert(args, "--")
  table.insert(args, file)
  cli.run(args, {
    cwd = vim.fs.dirname(file),
    on_exit = function(res)
      if res.code ~= 0 then return end
      local ok, entries = pcall(log_model.parse, res.stdout)
      if not ok then return end
      local messages = {}
      for _, entry in ipairs(entries) do
        messages[entry.revision] = entry.message
      end
      if cb then cb(messages) end
    end,
  })
end

local function fetch_messages(st)
  local list = {}
  for _, line in pairs(st.lines or {}) do
    if line.revision then table.insert(list, line.revision) end
  end
  if #list == 0 then return end
  local file = vim.api.nvim_buf_get_name(st.buf)
  local gen = st.gen
  M.fetch_messages(file, list, function(messages)
    if gen ~= st.gen then return end
    for rev, msg in pairs(messages) do
      st.messages[rev] = msg
    end
    if st.mode == "current" then render_current(st) end
  end)
end

local function fetch(st)
  if st.loading then return end
  local file = vim.api.nvim_buf_get_name(st.buf)
  if file == "" then
    notify("Blame needs a file on disk", vim.log.levels.ERROR)
    return
  end
  st.gen = (st.gen or 0) + 1
  local gen = st.gen
  st.loading = true
  st.messages = st.messages or {}
  if st.mode == "current" then render_current(st) end
  cli.run({ "blame", "--xml", "--", file }, {
    cwd = vim.fs.dirname(file),
    on_exit = function(res)
      if gen ~= st.gen then return end
      st.loading = false
      if res.code ~= 0 then
        st.failed = true
        if st.manual then
          notify("Blame failed: " .. vim.trim(res.stderr or ""), vim.log.levels.ERROR)
          st.manual = false
        end
        st.mode = "off"
        clear_marks(st)
        return
      end
      local ok, lines = pcall(blame_model.parse, res.stdout)
      if not ok then
        st.failed = true
        if st.manual then
          notify("Failed to parse svn blame output", vim.log.levels.ERROR)
          st.manual = false
        end
        return
      end
      st.failed = false
      st.manual = false
      st.lines = lines
      st.messages = {}
      if st.mode == "current" then render_current(st) end
      fetch_messages(st)
    end,
  })
end

local function open_line_revision(file, line)
  if not line then
    notify "No blame information for this line"
    return
  end
  if line.is_local then
    notify "Uncommitted line has no revision"
    return
  end
  require("svn.session").open(file, function(err, sess)
    if err then
      notify("Not an svn working copy", vim.log.levels.ERROR)
      return
    end
    require("svn.ui.log").open(sess, { scope = "file", file_path = file, revision = line.revision })
  end)
end

local function setup_autocmds(st)
  if st.autocmds then return end
  st.autocmds = vim.api.nvim_create_augroup("svn-blame-" .. st.buf, { clear = true })
  vim.api.nvim_create_autocmd({ "CursorMoved", "CursorMovedI" }, {
    group = st.autocmds,
    buffer = st.buf,
    callback = function()
      if st.mode ~= "current" then return end
      if st.timer then pcall(vim.uv.timer_stop, st.timer) end
      st.timer = vim.defer_fn(function()
        if st.mode == "current" then render_current(st) end
      end, st.opts.delay_ms or 150)
    end,
  })
  vim.api.nvim_create_autocmd("BufWritePost", {
    group = st.autocmds,
    buffer = st.buf,
    callback = function()
      st.lines = nil
      st.messages = {}
      st.failed = false
      if M.global_mode ~= "off" then
        st.mode = M.global_mode
        fetch(st)
      end
    end,
  })
  vim.api.nvim_create_autocmd({ "BufDelete", "BufWipeout" }, {
    group = st.autocmds,
    buffer = st.buf,
    callback = function()
      states[st.buf] = nil
    end,
  })
end

function M.disable(st)
  st.mode = "off"
  st.loading = false
  st.gen = (st.gen or 0) + 1
  clear_marks(st)
end

local function state_for(buf)
  local st = states[buf]
  if not st then
    st = {
      buf = buf,
      mode = "off",
      ns = vim.api.nvim_create_namespace("svn-blame-" .. buf),
      opts = config.get().blame,
      messages = {},
    }
    states[buf] = st
    setup_autocmds(st)
  end
  return st
end

local function apply_buffer(buf, mode, manual)
  if not M.eligible(buf) then return end
  local st = state_for(buf)
  if manual then st.failed = false end
  if st.failed then return end
  st.opts = config.get().blame
  st.mode = mode
  st.manual = manual or false
  if st.lines then
    render_current(st)
  else
    fetch(st)
  end
end

local function apply_open_windows(mode, current_buf, manual)
  local seen = {}
  for _, win in ipairs(vim.api.nvim_tabpage_list_wins(0)) do
    if vim.api.nvim_win_is_valid(win) then
      local buf = vim.api.nvim_win_get_buf(win)
      if not seen[buf] then
        seen[buf] = true
        apply_buffer(buf, mode, manual and buf == current_buf)
      end
    end
  end
  if current_buf and not seen[current_buf] then
    apply_buffer(current_buf, mode, manual)
  end
end

local function ensure_entry_autocmd()
  if entry_augroup then return end
  entry_augroup = vim.api.nvim_create_augroup("svn-blame-global", { clear = true })
  vim.api.nvim_create_autocmd({ "BufEnter", "BufWinEnter", "WinEnter" }, {
    group = entry_augroup,
    callback = function()
      local buf = vim.api.nvim_get_current_buf()
      if not M.eligible(buf) then return end
      if M.global_mode ~= "off" then
        apply_buffer(buf, M.global_mode, false)
      end
    end,
  })
end

function M.install()
  ensure_entry_autocmd()
  if M.global_mode ~= "off" then
    for _, buf in ipairs(vim.api.nvim_list_bufs()) do
      if vim.api.nvim_buf_is_loaded(buf) and M.eligible(buf) then
        apply_buffer(buf, M.global_mode, false)
      end
    end
  end
end

function M.state(buf)
  return states[buf]
end

function M.cycle(buf)
  if not buf or buf == 0 then buf = vim.api.nvim_get_current_buf() end
  require("svn").ensure_setup()
  if M.global_mode == "off" then
    if not M.eligible(buf) then
      notify("Blame needs a file inside an SVN working copy", vim.log.levels.WARN)
      return
    end
    M.global_mode = "current"
    ensure_entry_autocmd()
    notify "Blame: current line (all file buffers)"
    apply_open_windows("current", buf, true)
  else
    M.global_mode = "off"
    for _, st in pairs(states) do
      st.failed = false
      M.disable(st)
    end
    notify "Blame: off"
  end
end

function M.line_commit(buf)
  if not buf or buf == 0 then buf = vim.api.nvim_get_current_buf() end
  require("svn").ensure_setup()
  local prev = require "svn.ui.blame_prev"
  local prev_file, prev_line = prev.view_line(buf)
  if prev_file then
    open_line_revision(prev_file, prev_line)
    return
  end
  local name = vim.api.nvim_buf_get_name(buf)
  if name == "" or vim.bo[buf].buftype ~= "" then
    notify("Line commit needs a file buffer", vim.log.levels.WARN)
    return
  end
  local win = vim.api.nvim_get_current_win()
  if vim.api.nvim_win_get_buf(win) ~= buf then win = vim.fn.bufwinid(buf) end
  if win == -1 then
    notify("Buffer is not visible in a window", vim.log.levels.WARN)
    return
  end
  local row = vim.api.nvim_win_get_cursor(win)[1]
  local st = state_for(buf)
  st.opts = config.get().blame
  if st.lines then
    open_line_revision(name, st.lines[row])
    return
  end
  if st.loading then
    notify "Blame is still loading for this buffer"
    return
  end
  notify "Loading line commit…"
  local gen = (st.gen or 0) + 1
  st.gen = gen
  st.loading = true
  cli.run({ "blame", "--xml", "--", name }, {
    cwd = vim.fs.dirname(name),
    on_exit = function(res)
      if gen ~= st.gen then return end
      st.loading = false
      if res.code ~= 0 then
        notify("Blame failed: " .. vim.trim(res.stderr or ""), vim.log.levels.ERROR)
        return
      end
      local ok, lines = pcall(blame_model.parse, res.stdout)
      if not ok then
        notify("Failed to parse svn blame output", vim.log.levels.ERROR)
        return
      end
      st.lines = lines
      st.messages = st.messages or {}
      if st.mode == "current" then render_current(st) end
      open_line_revision(name, lines[row])
    end,
  })
end

return M
