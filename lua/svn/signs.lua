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

---Decode raw BASE bytes into the same text representation as the buffer.
---When `fenc` is set, Neovim already converted the file to UTF-8 internally,
---so BASE must be converted from the same encoding; when it is empty the
---buffer holds raw bytes and BASE is compared raw.  Never guess an encoding:
---text decoded with a different encoding than the buffer's `fenc` can make
---the file unwritable (E513 conversion failed) after a hunk reset.
---@param raw string
---@param fenc string buffer's 'fileencoding' ("" = raw bytes)
---@return string[]|nil lines
---@return string|nil reason "binary" | "undecodable"
function M.decode_base(raw, fenc)
  if raw:find("\0", 1, true) then return nil, "binary" end
  local raw_bytes = fenc == nil or fenc == ""
  if fenc == "utf-8" or fenc == "utf8" then
    -- Neovim strips a UTF-8 BOM from the buffer text; BASE must match.
    raw = raw:gsub("^\239\187\191", "")
  end
  raw = raw:gsub("\r\n", "\n")
  local parts = vim.split(raw, "\n", { plain = true })
  if #parts > 0 and parts[#parts] == "" then table.remove(parts) end
  local out = {}
  for i, line in ipairs(parts) do
    line = line:gsub("\r$", "")
    if raw_bytes then
      out[i] = line
    elseif fenc == "utf-8" or fenc == "utf8" then
      if not encoding.is_valid_utf8(line) then return nil, "undecodable" end
      out[i] = line
    else
      local ok, converted = pcall(vim.fn.iconv, line, fenc, "utf-8")
      if not ok or type(converted) ~= "string" or not encoding.is_valid_utf8(converted) then
        return nil, "undecodable"
      end
      out[i] = converted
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

local KIND_SUFFIX = {
  add = "Add",
  change = "Change",
  delete = "Delete",
  topdelete = "TopDelete",
  changedelete = "ChangeDelete",
}

local function resolve_buf(buf)
  if not buf or buf == 0 then return vim.api.nvim_get_current_buf() end
  return buf
end

local function buffer_lines(buf)
  local lines = vim.api.nvim_buf_get_lines(buf, 0, -1, false)
  for i, l in ipairs(lines) do lines[i] = (l:gsub("\r$", "")) end
  return lines
end

local function state_for(buf)
  local st = states[buf]
  if not st then
    local cfg = config.get().signs
    st = {
      buf = buf,
      generation = 0,
      base = nil,
      base_state = "idle",
      hunks = {},
      marks = {},
      mark_lines = {},
      cur = nil,
      show = cfg.enable,
      numhl = cfg.numhl,
      linehl = cfg.linehl,
      stale = true,
    }
    states[buf] = st
  end
  return st
end

function M.state(buf)
  return states[resolve_buf(buf)]
end

local function render(st)
  if not vim.api.nvim_buf_is_valid(st.buf) then return end
  vim.api.nvim_buf_clear_namespace(st.buf, ns, 0, -1)
  st.mark_lines = {}
  if not st.show or st.base_state ~= "ready" or not st.cur then return end
  local cfg = config.get().signs
  local line_count = vim.api.nvim_buf_line_count(st.buf)
  for line, kind in pairs(st.marks) do
    local suffix = KIND_SUFFIX[kind]
    local hl = "SvnSign" .. suffix
    local opts = {
      sign_text = cfg.glyphs[kind],
      sign_hl_group = hl,
      priority = cfg.priority,
    }
    if st.numhl then opts.number_hl_group = hl .. "Nr" end
    if st.linehl then opts.line_hl_group = hl .. "Ln" end
    local target = math.max(1, math.min(line, line_count))
    pcall(vim.api.nvim_buf_set_extmark, st.buf, ns, target - 1, 0, opts)
    table.insert(st.mark_lines, target)
  end
  table.sort(st.mark_lines)
end

local function recompute(st)
  if not vim.api.nvim_buf_is_valid(st.buf) then return end
  local cfg = config.get().signs
  st.hunks, st.marks, st.cur = {}, {}, nil
  if st.base_state ~= "ready" or not st.base then
    render(st)
    return
  end
  local cur = buffer_lines(st.buf)
  if #cur > cfg.max_file_length or #st.base > cfg.max_file_length then
    render(st)
    return
  end
  local ok, hunks = pcall(vim.diff, M.join_lines(st.base), M.join_lines(cur), { result_type = "indices" })
  st.hunks = ok and hunks or {}
  st.cur = cur
  st.marks = M.signs_from_hunks(st.hunks, #cur)
  render(st)
end

local function debounce(st, field, delay, fn)
  if st[field] then st[field]:stop() end
  if not st[field] then st[field] = vim.uv.new_timer() end
  st[field]:start(delay, 0, vim.schedule_wrap(function()
    if not vim.api.nvim_buf_is_valid(st.buf) then return end
    fn()
  end))
end

---Apply a pending debounced recompute immediately, so actions taken right
---after typing see the current hunks instead of the previous frame's.
local function flush_pending(st)
  if not st.text_timer then return end
  st.text_timer:stop()
  recompute(st)
end

local function load_base(st, cb)
  if not vim.api.nvim_buf_is_valid(st.buf) then return end
  local cfg = config.get()
  local function finish(base_state)
    st.base_state = base_state
    st.stale = false
    st.hunks, st.marks = {}, {}
    if base_state ~= "ready" then st.cur = nil end
    render(st)
    if cb then cb(base_state) end
  end
  if vim.api.nvim_buf_line_count(st.buf) > cfg.signs.max_file_length then
    st.base = nil
    finish "too_large"
    return
  end
  local name = vim.api.nvim_buf_get_name(st.buf)
  st.generation = st.generation + 1
  local gen = st.generation
  st.base_state = "loading"
  cli.run({ "cat", "-r", "BASE", "--", name }, {
    cwd = vim.fs.dirname(name),
    on_exit = function(res)
      if gen ~= st.generation or not vim.api.nvim_buf_is_valid(st.buf) then return end
      if res.code ~= 0 then
        st.base = nil
        finish "unavailable"
        return
      end
      local lines, reason = M.decode_base(res.stdout, vim.bo[st.buf].fileencoding)
      if not lines then
        st.base = nil
        finish(reason or "undecodable")
        return
      end
      st.base = lines
      st.base_state = "ready"
      st.stale = false
      recompute(st)
      if cb then cb "ready" end
    end,
  })
end

function M.attach(buf)
  buf = resolve_buf(buf)
  if not config.get().signs.enable then return end
  if not buffer_util.eligible(buf) then return end
  local st = states[buf]
  if st and st.attach_handle then
    if st.stale then load_base(st) end
    return
  end
  st = state_for(buf)
  st.attach_handle = vim.api.nvim_buf_attach(buf, false, {
    on_lines = function()
      if not st.show or st.base_state ~= "ready" then return end
      debounce(st, "text_timer", config.get().signs.delay_ms, function() recompute(st) end)
    end,
    on_reload = function() load_base(st) end,
    on_detach = function() M.detach(buf) end,
  })
  load_base(st)
end

function M.detach(buf)
  buf = resolve_buf(buf)
  local st = states[buf]
  if not st then return end
  for _, field in ipairs { "text_timer", "base_timer" } do
    if st[field] then
      st[field]:stop()
      st[field]:close()
      st[field] = nil
    end
  end
  st.attach_handle = nil
  if vim.api.nvim_buf_is_valid(buf) then
    vim.api.nvim_buf_clear_namespace(buf, ns, 0, -1)
  end
  states[buf] = nil
end

function M.set_layer(buf, layer, value)
  buf = resolve_buf(buf)
  if not config.get().signs.enable then
    notify("SVN signs are disabled", vim.log.levels.INFO)
    return nil
  end
  local st = states[buf]
  if not st then
    notify("SVN signs are not active in this buffer", vim.log.levels.INFO)
    return nil
  end
  if layer == "signs" then
    st.show = (value == nil) and not st.show or value
    if st.show then
      if st.base_state == "ready" then
        recompute(st)
      else
        render(st)
      end
    else
      render(st)
    end
    return st.show
  end
  if layer ~= "numhl" and layer ~= "linehl" then return nil end
  st[layer] = (value == nil) and not st[layer] or value
  render(st)
  return st[layer]
end

function M.refresh(buf, cb)
  buf = resolve_buf(buf)
  if not config.get().signs.enable then
    notify("SVN signs are disabled", vim.log.levels.INFO)
    if cb then cb "disabled" end
    return
  end
  if not buffer_util.eligible(buf) then
    notify("SVN signs need a file inside a working copy", vim.log.levels.WARN)
    if cb then cb "not_in_working_copy" end
    return
  end
  local st = states[buf]
  if not st or not st.attach_handle then
    M.attach(buf)
    st = states[buf]
  end
  if not st then return end
  load_base(st, cb)
end

local function canonical(path)
  if not path or path == "" then return path end
  return vim.uv.fs_realpath(path) or vim.fn.fnamemodify(path, ":p"):gsub("/+$", "")
end

function M.invalidate(opts)
  opts = opts or {}
  local target_path = opts.path and canonical(opts.path)
  local root_prefix
  if opts.root then root_prefix = canonical(opts.root):gsub("/+$", "") .. "/" end
  for buf, st in pairs(states) do
    if st.attach_handle then
      local name = canonical(vim.api.nvim_buf_get_name(buf))
      local hit = (target_path and name == target_path) or (root_prefix and name:sub(1, #root_prefix) == root_prefix)
      if hit then
        st.stale = true
        if vim.fn.bufwinid(buf) ~= -1 then load_base(st) end
      end
    end
  end
end

function M.install()
  if installed or not config.get().signs.enable then return end
  installed = true
  local group = vim.api.nvim_create_augroup("svn-signs", { clear = true })
  vim.api.nvim_create_autocmd({ "BufReadPost", "BufEnter", "BufWinEnter" }, {
    group = group,
    callback = function(args) M.attach(args.buf) end,
  })
  vim.api.nvim_create_autocmd("BufWritePost", {
    group = group,
    callback = function(args)
      local st = states[args.buf]
      if st and st.base_state == "ready" then recompute(st) end
    end,
  })
  vim.api.nvim_create_autocmd("FocusGained", {
    group = group,
    callback = function()
      for buf, st in pairs(states) do
        if st.attach_handle and vim.fn.bufwinid(buf) ~= -1 then
          debounce(st, "base_timer", FOCUS_REFRESH_MS, function() load_base(st) end)
        end
      end
    end,
  })
  vim.api.nvim_create_autocmd({ "BufDelete", "BufWipeout" }, {
    group = group,
    callback = function(args) M.detach(args.buf) end,
  })
  for _, buf in ipairs(vim.api.nvim_list_bufs()) do
    if vim.api.nvim_buf_is_loaded(buf) then M.attach(buf) end
  end
end

local function window_for(buf)
  local win = vim.api.nvim_get_current_win()
  if vim.api.nvim_win_get_buf(win) == buf then return win end
  return vim.fn.bufwinid(buf)
end

function M.nav_hunk(buf, dir, count)
  buf = resolve_buf(buf)
  local st = states[buf]
  if not st then
    notify("No hunks", vim.log.levels.INFO)
    return
  end
  flush_pending(st)
  if #st.mark_lines == 0 then
    notify("No hunks", vim.log.levels.INFO)
    return
  end
  local win = window_for(buf)
  if win == -1 then return end
  local cursor = vim.api.nvim_win_get_cursor(win)[1]
  local steps = math.max(1, count or 1)
  for _ = 1, steps do
    local target
    if dir > 0 then
      for _, l in ipairs(st.mark_lines) do
        if l > cursor then
          target = l
          break
        end
      end
      target = target or st.mark_lines[1]
    else
      for i = #st.mark_lines, 1, -1 do
        if st.mark_lines[i] < cursor then
          target = st.mark_lines[i]
          break
        end
      end
      target = target or st.mark_lines[#st.mark_lines]
    end
    cursor = target
  end
  pcall(vim.api.nvim_win_set_cursor, win, { cursor, 0 })
  vim.api.nvim_win_call(win, function() vim.cmd "normal! zz" end)
end

local function cursor_line(buf)
  local win = window_for(buf)
  if win == -1 then return 1 end
  return vim.api.nvim_win_get_cursor(win)[1]
end

local function no_hunk_notice(st, line)
  local nearest
  for _, l in ipairs(st.mark_lines) do
    if not nearest or math.abs(l - line) < math.abs(nearest - line) then nearest = l end
  end
  local msg = ("No hunk at cursor · line %d"):format(line)
  if nearest then msg = msg .. (", nearest sign line %d"):format(nearest) end
  notify(msg, vim.log.levels.INFO)
end

local function hunk_at(st, line)
  local line_count = vim.api.nvim_buf_line_count(st.buf)
  for _, h in ipairs(st.hunks) do
    local start_a, count_a, start_b, count_b = h[1], h[2], h[3], h[4]
    if count_b == 0 then
      local sign_line = start_b == 0 and 1 or math.max(1, math.min(start_b + 1, line_count))
      if line == sign_line then return h end
    elseif line >= start_b and line <= start_b + count_b - 1 then
      return h
    end
  end
end

function M.preview_hunk(buf)
  buf = resolve_buf(buf)
  local st = states[buf]
  if not st then
    notify("Hunk preview is unavailable for this buffer", vim.log.levels.INFO)
    return
  end
  if st.base_state == "ready" then flush_pending(st) end
  if st.base_state ~= "ready" or not st.cur then
    notify("Hunk preview is unavailable for this buffer", vim.log.levels.INFO)
    return
  end
  local line = cursor_line(buf)
  local h = hunk_at(st, line)
  if not h then
    no_hunk_notice(st, line)
    return
  end
  local name = vim.api.nvim_buf_get_name(buf)
  local rel = vim.fn.fnamemodify(name, ":~:.")
  require("svn.ui.signs_preview").open(M.preview_text(st.base, st.cur, h, rel))
end

local function new_undo_block(buf)
  vim.api.nvim_buf_call(buf, function() vim.cmd "let &undolevels = &undolevels" end)
end

local function reset_ready(st)
  if st.base_state ~= "ready" or not st.base or not st.cur then
    notify("BASE is not available for this buffer", vim.log.levels.WARN)
    return false
  end
  if not vim.bo[st.buf].modifiable then
    notify("Buffer is not modifiable", vim.log.levels.WARN)
    return false
  end
  return true
end

function M.reset_hunk(buf)
  buf = resolve_buf(buf)
  local st = states[buf]
  if not st then return end
  flush_pending(st)
  if not reset_ready(st) then return end
  local line = cursor_line(buf)
  local h = hunk_at(st, line)
  if not h then
    no_hunk_notice(st, line)
    return
  end
  local edit = M.hunk_edit(h, st.base)
  new_undo_block(buf)
  vim.api.nvim_buf_set_lines(buf, edit.start, edit.end_, false, edit.replacement)
  recompute(st)
  notify("Hunk reset · u to undo", vim.log.levels.INFO)
end

function M.reset_buffer(buf)
  buf = resolve_buf(buf)
  local st = states[buf]
  if not st then return end
  flush_pending(st)
  if not reset_ready(st) then return end
  new_undo_block(buf)
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, st.base)
  recompute(st)
  notify("Buffer reset to BASE · save to persist, u to undo", vim.log.levels.INFO)
end

return M
