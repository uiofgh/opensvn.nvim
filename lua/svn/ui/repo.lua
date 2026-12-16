local render = require "svn.ui.render"
local layout = require "svn.ui.layout"
local help = require "svn.ui.help"
local error_ui = require "svn.ui.error"
local actions = require "svn.actions"
local list_model = require "svn.model.list"
local encoding = require "svn.encoding"
local config = require "svn.config"
local time = require "svn.time"

local M = {}

local VIEW = "repo"

local function trim_slash(url)
  return (url or ""):gsub("/+$", "")
end

local function rev_label(ctx)
  return ctx.revision and ("r" .. ctx.revision) or "HEAD"
end

local function fmt_date(iso)
  return time.format(iso, "%Y-%m-%d %H:%M")
end

function M.fmt_size(n)
  if not n then return "-" end
  if n < 1024 then return tostring(n) end
  local units = { "K", "M", "G", "T" }
  local value = n
  local unit = "K"
  for _, u in ipairs(units) do
    value = value / 1024
    unit = u
    if value < 1024 then break end
  end
  if value >= 100 then return ("%d%s"):format(math.floor(value + 0.5), unit) end
  return ("%.1f%s"):format(value, unit)
end

function M.relative_path(repo_root, url)
  repo_root = trim_slash(repo_root)
  url = trim_slash(url)
  if url == repo_root then return "/" end
  local prefix = repo_root .. "/"
  if url:sub(1, #prefix) == prefix then return "/" .. url:sub(#prefix + 1) end
  return url
end

local function parent_url(url)
  return url:match "^(.*)/[^/]+$"
end

function M.build_row(entry, width)
  local prefix = entry.kind == "dir" and "▸" or " "
  local name = entry.kind == "dir" and (entry.name .. "/") or entry.name
  local size = entry.kind == "file" and M.fmt_size(entry.size) or "-"
  local row = ("%s %s  %s  r%-5d %-10s %s"):format(
    prefix,
    name,
    size,
    entry.revision or 0,
    (entry.author or "?"):sub(1, 10),
    fmt_date(entry.date)
  )
  return render.truncate_middle(row, width)
end

local function update_winbar(ctx)
  if vim.api.nvim_win_is_valid(ctx.list_win) then
    local busy = (ctx.session and ctx.session.busy) and " · busy…" or ""
    local loading = ctx.loading_list and " · loading…" or ""
    render.winbar(ctx.list_win, ("SVN repo · %s @%s%s%s · ? help"):format(ctx.path, rev_label(ctx), loading, busy))
  end
  if vim.api.nvim_win_is_valid(ctx.preview_win) then
    local entry = ctx.selected_entry
    local title = entry and ("preview · %s @%s"):format(entry.name, rev_label(ctx)) or "preview"
    render.winbar(ctx.preview_win, title .. " · ? help")
  end
end

local function render_list(ctx)
  if not vim.api.nvim_buf_is_valid(ctx.list_buf) then return end
  local width = vim.api.nvim_win_get_width(ctx.list_win)
  local header = ("Repo %s @%s%s"):format(ctx.path, rev_label(ctx), ctx.loading_list and " · loading…" or "")
  local lines = { render.truncate_middle(header, width) }
  local highlights = { { line = 0, group = "SvnHeader" } }
  ctx.line_to_entry = {}
  if ctx.loading_list then
    table.insert(lines, "Loading directory…")
  elseif ctx.list_error then
    table.insert(lines, "Failed to load directory · r retry · @ revision")
  elseif #ctx.entries == 0 then
    table.insert(lines, "Empty directory · h up · @ revision · ? help")
  else
    for i, entry in ipairs(ctx.entries) do
      table.insert(lines, M.build_row(entry, width))
      if entry.kind == "dir" then
        table.insert(highlights, { line = #lines - 1, group = "SvnDirectory" })
      end
      ctx.line_to_entry[#lines] = i
    end
  end
  render.set_buffer(ctx.list_buf, { lines = lines, highlights = highlights })
  if vim.api.nvim_win_is_valid(ctx.list_win) then
    local cur = vim.api.nvim_win_get_cursor(ctx.list_win)[1]
    if cur > #lines then pcall(vim.api.nvim_win_set_cursor, ctx.list_win, { #lines, 0 }) end
  end
  update_winbar(ctx)
end

local function render_preview(ctx, built)
  if not vim.api.nvim_buf_is_valid(ctx.preview_buf) then return end
  local ft = built.filetype or ""
  if vim.bo[ctx.preview_buf].filetype ~= ft then
    vim.bo[ctx.preview_buf].filetype = ft
  end
  render.set_buffer(ctx.preview_buf, { lines = built.lines or {}, highlights = built.highlights })
end

local function filetype_for(name)
  local ok, ft = pcall(vim.filetype.match, { filename = name })
  if ok and ft then return ft end
  return ""
end

local function placeholder(text)
  return { lines = { text }, filetype = "" }
end

local function binary_placeholder(entry, data)
  local size = entry.size or (data and #data) or nil
  return placeholder(("[binary file · %s]"):format(size and M.fmt_size(size) or "size unknown"))
end

local function decode_content(entry, data, max)
  if max and max > 0 and #data > max then
    return placeholder(("File too large to preview (%s > %s)"):format(M.fmt_size(#data), M.fmt_size(max)))
  end
  if data:find("\0", 1, true) then return binary_placeholder(entry, data) end
  local lines = render.split_lines(data)
  if #lines == 0 then return placeholder "(empty file)" end
  local fallbacks = config.get().encoding.fallback
  for i, l in ipairs(lines) do
    local text, enc = encoding.decode_line(l, fallbacks)
    if text then
      lines[i] = text
    elseif enc == "binary" then
      return binary_placeholder(entry, data)
    else
      lines[i] = encoding.display_line(l, fallbacks)
    end
  end
  return { lines = lines, filetype = filetype_for(entry.name) }
end

local function dir_summary(ctx, entry)
  local lines = {
    ("Directory %s"):format(M.relative_path(ctx.repo_root, entry.url)),
    "",
    ("Last changed r%d · %s · %s"):format(entry.revision or 0, entry.author or "?", fmt_date(entry.date)),
    "",
    "Press l or <CR> to enter",
  }
  return { lines = lines, highlights = { { line = 0, group = "SvnHeader" } } }
end

local function fetch_preview(ctx, entry)
  local key = rev_label(ctx) .. "|" .. entry.url
  ctx.preview_gen = (ctx.preview_gen or 0) + 1
  local gen = ctx.preview_gen
  local cached = ctx.preview_cache[key]
  if cached then
    render_preview(ctx, cached)
    update_winbar(ctx)
    return
  end
  local max = config.get().repo.preview_max_bytes
  if entry.kind == "file" and entry.size and max and max > 0 and entry.size > max then
    local built = placeholder(("File too large to preview (%s > %s)"):format(M.fmt_size(entry.size), M.fmt_size(max)))
    ctx.preview_cache[key] = built
    render_preview(ctx, built)
    update_winbar(ctx)
    return
  end
  render_preview(ctx, { lines = { "Loading " .. entry.name .. "…" } })
  actions.cat_url(ctx.cwd, entry.url, ctx.revision, function(res)
    if gen ~= ctx.preview_gen then return end
    if not layout.valid(VIEW) then return end
    if ctx.selected_url ~= entry.url then return end
    local built
    if res.code ~= 0 then
      local lines = { "Preview failed" }
      vim.list_extend(lines, render.split_lines(vim.trim(res.stderr or "")))
      built = { lines = lines, filetype = "" }
    elseif res.stdout == "" then
      built = placeholder "(empty file)"
    else
      built = decode_content(entry, res.stdout, max)
    end
    ctx.preview_cache[key] = built
    render_preview(ctx, built)
  end)
end

local function select_entry(ctx, idx)
  local entry = ctx.entries[idx]
  if not entry then return end
  if ctx.selected_url == entry.url then return end
  ctx.selected_entry = entry
  ctx.selected_url = entry.url
  update_winbar(ctx)
  if entry.kind == "dir" then
    ctx.preview_gen = (ctx.preview_gen or 0) + 1
    render_preview(ctx, dir_summary(ctx, entry))
    return
  end
  fetch_preview(ctx, entry)
end

local function select_first(ctx)
  if ctx.entries[1] then
    pcall(vim.api.nvim_win_set_cursor, ctx.list_win, { 2, 0 })
    select_entry(ctx, 1)
  else
    render_preview(ctx, { lines = { "Empty directory" } })
  end
end

local function error_line(res)
  local text = vim.trim((res and res.stderr) or "")
  return text:match "[^\n]+" or "request failed"
end

local function current_origin(ctx)
  return {
    url = ctx.url,
    path = ctx.path,
    entries = ctx.entries,
    selected_entry = ctx.selected_entry,
    selected_url = ctx.selected_url,
    cursor_line = vim.api.nvim_win_is_valid(ctx.list_win) and vim.api.nvim_win_get_cursor(ctx.list_win)[1] or nil,
  }
end

local function load_dir(ctx, origin)
  local target_url = ctx.url
  local key = rev_label(ctx) .. "|" .. target_url
  ctx.list_gen = (ctx.list_gen or 0) + 1
  local gen = ctx.list_gen
  ctx.preview_gen = (ctx.preview_gen or 0) + 1
  if not origin then
    ctx.selected_entry, ctx.selected_url = nil, nil
  end
  local cached = ctx.list_cache[key]
  if cached then
    ctx.url = target_url
    ctx.path = M.relative_path(ctx.repo_root, ctx.url)
    if not origin or origin.url ~= target_url then
      ctx.selected_entry, ctx.selected_url = nil, nil
    end
    ctx.entries = cached
    ctx.list_error = false
    ctx.loading_list = false
    ctx.fallback_url = nil
    render_list(ctx)
    select_first(ctx)
    return
  end
  ctx.list_error = false
  ctx.loading_list = true
  if origin then
    -- Keep the previous directory visible while the target loads.
    ctx.url = origin.url
    ctx.path = origin.path
    ctx.entries = origin.entries
  else
    ctx.entries = {}
  end
  render_list(ctx)
  if not origin then render_preview(ctx, { lines = { "Loading directory…" } }) end
  actions.list_url(ctx.cwd, target_url, ctx.revision, function(res, parsed)
    if gen ~= ctx.list_gen then return end
    if not layout.valid(VIEW) then return end
    ctx.loading_list = false
    if not parsed then
      if ctx.fallback_url and target_url == ctx.repo_root then
        local fallback = ctx.fallback_url
        ctx.fallback_url = nil
        ctx.url = fallback
        ctx.path = M.relative_path(ctx.repo_root, ctx.url)
        vim.notify("Repository root is not accessible; opened " .. ctx.path, vim.log.levels.INFO, { title = "opensvn" })
        load_dir(ctx, origin)
        return
      end
      if origin then
        ctx.url = origin.url
        ctx.path = origin.path
        ctx.entries = origin.entries
        ctx.selected_entry = origin.selected_entry
        ctx.selected_url = origin.selected_url
        ctx.list_error = false
        render_list(ctx)
        if origin.cursor_line and vim.api.nvim_win_is_valid(ctx.list_win) then
          pcall(vim.api.nvim_win_set_cursor, ctx.list_win, { origin.cursor_line, 0 })
        end
        vim.notify(
          ("Cannot open %s: %s"):format(M.relative_path(ctx.repo_root, target_url), error_line(res)),
          vim.log.levels.WARN,
          { title = "opensvn" }
        )
        return
      end
      ctx.list_error = true
      ctx.entries = {}
      render_list(ctx)
      render_preview(ctx, { lines = { "Listing failed" } })
      error_ui.show(res, "Repository listing failed. Check network/repository access.")
      return
    end
    ctx.fallback_url = nil
    ctx.url = target_url
    ctx.path = M.relative_path(ctx.repo_root, ctx.url)
    if not origin or origin.url ~= target_url then
      ctx.selected_entry, ctx.selected_url = nil, nil
    end
    local entries = list_model.sort(parsed.entries or {})
    ctx.list_cache[key] = entries
    ctx.entries = entries
    ctx.list_error = false
    render_list(ctx)
    select_first(ctx)
  end)
end

local function cursor_entry(ctx)
  if not vim.api.nvim_win_is_valid(ctx.list_win) then return nil end
  local line = vim.api.nvim_win_get_cursor(ctx.list_win)[1]
  local idx = ctx.line_to_entry and ctx.line_to_entry[line]
  return idx and ctx.entries[idx] or nil
end

local function enter_dir(ctx, url)
  url = trim_slash(url)
  if url == ctx.url then return end
  local origin = current_origin(ctx)
  ctx.url = url
  ctx.path = M.relative_path(ctx.repo_root, ctx.url)
  load_dir(ctx, origin)
end

local function go_up(ctx)
  if ctx.url == ctx.repo_root then
    vim.notify("Already at the repository root", vim.log.levels.INFO, { title = "opensvn" })
    return
  end
  local parent = parent_url(ctx.url)
  if not parent or #parent < #ctx.repo_root then parent = ctx.repo_root end
  enter_dir(ctx, parent)
end

local function reload(ctx)
  local key = rev_label(ctx) .. "|" .. ctx.url
  ctx.list_cache[key] = nil
  ctx.preview_cache = {}
  load_dir(ctx, current_origin(ctx))
end

local function prompt_revision(ctx)
  vim.ui.input({
    prompt = "Repository revision (empty or HEAD = latest): ",
    default = ctx.revision and tostring(ctx.revision) or "HEAD",
  }, function(input)
    if input == nil then return end
    input = vim.trim(input)
    local rev
    if input == "" or input:upper() == "HEAD" then
      rev = nil
    elseif input:match "^%d+$" and tonumber(input) > 0 then
      rev = tonumber(input)
    else
      vim.notify("Invalid revision: " .. input, vim.log.levels.WARN, { title = "opensvn" })
      return
    end
    if rev == ctx.revision then return end
    ctx.revision = rev
    ctx.list_cache = {}
    ctx.preview_cache = {}
    load_dir(ctx)
  end)
end

local function yank_url(ctx)
  local entry = ctx.selected_entry
  if not entry then
    vim.notify("Select an entry first", vim.log.levels.WARN, { title = "opensvn" })
    return
  end
  local url = entry.url
  if ctx.revision then url = url .. "@" .. ctx.revision end
  vim.fn.setreg("+", url)
  vim.notify("Yanked " .. url, vim.log.levels.INFO, { title = "opensvn" })
end

local function open_log(ctx)
  local entry = ctx.selected_entry
  if not entry then
    vim.notify("Select an entry first", vim.log.levels.WARN, { title = "opensvn" })
    return
  end
  require("svn.ui.log").open(ctx.session, {
    scope = "url",
    url = entry.url,
    repo_root = ctx.repo_root,
    cwd = ctx.cwd,
    label = M.relative_path(ctx.repo_root, entry.url),
  })
end

local function setup_keymaps(ctx)
  local function map(buf, lhs, fn, desc)
    vim.keymap.set("n", lhs, fn, { buffer = buf, silent = true, nowait = true, desc = desc })
  end
  local panes = { ctx.list_win, ctx.preview_win }
  local function close()
    if ctx.augroup then pcall(vim.api.nvim_del_augroup_by_id, ctx.augroup) end
    layout.close_view(VIEW)
  end
  local function switch_here()
    if not ctx.session then
      vim.notify("Switch needs a working copy", vim.log.levels.WARN, { title = "opensvn" })
      return
    end
    local entry = ctx.selected_entry
    if not entry or entry.kind ~= "dir" then
      vim.notify("Select a directory to switch to", vim.log.levels.WARN, { title = "opensvn" })
      return
    end
    require("svn.ui.switch").request(ctx.session, entry.url)
  end
  local function common(buf)
    map(buf, "?", function() help.open "repo" end, "Help")
    map(buf, "@", function() prompt_revision(ctx) end, "Choose revision")
    map(buf, "r", function() reload(ctx) end, "Reload directory")
    map(buf, "y", function() yank_url(ctx) end, "Yank URL")
    map(buf, "L", function() open_log(ctx) end, "Open path log")
    map(buf, "s", switch_here, "Switch working copy to directory")
    map(buf, "q", close, "Close")
    map(buf, "<Tab>", function() layout.focus_cycle(panes) end, "Cycle panes")
    map(buf, "<S-Tab>", function() layout.focus_reverse_cycle(panes) end, "Cycle panes")
  end
  common(ctx.list_buf)
  local function enter()
    local entry = cursor_entry(ctx)
    if not entry then return end
    if entry.kind == "dir" then
      enter_dir(ctx, entry.url)
    else
      vim.api.nvim_set_current_win(ctx.preview_win)
    end
  end
  map(ctx.list_buf, "<CR>", enter, "Enter directory / focus preview")
  map(ctx.list_buf, "l", enter, "Enter directory / focus preview")
  map(ctx.list_buf, "<Right>", enter, "Enter directory / focus preview")
  for _, lhs in ipairs { "h", "<Left>", "-" } do
    map(ctx.list_buf, lhs, function() go_up(ctx) end, "Parent directory")
  end
  common(ctx.preview_buf)
end

local function setup_autocmds(ctx)
  ctx.augroup = vim.api.nvim_create_augroup("svn-repo-" .. ctx.list_buf, { clear = true })
  vim.api.nvim_create_autocmd({ "CursorMoved", "CursorMovedI" }, {
    group = ctx.augroup,
    buffer = ctx.list_buf,
    callback = function()
      local entry = cursor_entry(ctx)
      if not entry then return end
      ctx.sel_gen = (ctx.sel_gen or 0) + 1
      local gen = ctx.sel_gen
      local url = entry.url
      vim.defer_fn(function()
        if gen ~= ctx.sel_gen then return end
        if not layout.valid(VIEW) then return end
        local now = cursor_entry(ctx)
        if not now or now.url ~= url then return end
        local idx = ctx.line_to_entry[vim.api.nvim_win_get_cursor(ctx.list_win)[1]]
        if idx then select_entry(ctx, idx) end
      end, config.get().repo.debounce_ms or 120)
    end,
  })
  vim.api.nvim_create_autocmd("VimResized", {
    group = ctx.augroup,
    callback = function()
      if layout.valid(VIEW) then render_list(ctx) end
    end,
  })
  vim.api.nvim_create_autocmd("BufWipeout", {
    group = ctx.augroup,
    buffer = ctx.list_buf,
    callback = function()
      if ctx.unsubscribe then ctx.unsubscribe() end
      pcall(vim.api.nvim_del_augroup_by_id, ctx.augroup)
    end,
  })
end

local function create_view(ctx)
  ctx.list_buf = render.scratch("repo-list", { filetype = "svnrepo" })
  ctx.preview_buf = render.scratch("repo-preview", { readonly = true })
  if layout.log_split_mode() == "wide" then
    ctx.preview_win = vim.api.nvim_get_current_win()
    vim.api.nvim_win_set_buf(ctx.preview_win, ctx.preview_buf)
    render.set_win_opts(ctx.preview_win)
    vim.cmd "topleft vsplit"
    ctx.list_win = vim.api.nvim_get_current_win()
    vim.api.nvim_win_set_buf(ctx.list_win, ctx.list_buf)
    render.set_win_opts(ctx.list_win)
    local ratio = config.get().ui.repo_list_ratio or 0.5
    vim.api.nvim_win_set_width(ctx.list_win, math.max(20, math.floor(vim.o.columns * ratio)))
  else
    ctx.list_win = vim.api.nvim_get_current_win()
    vim.api.nvim_win_set_buf(ctx.list_win, ctx.list_buf)
    render.set_win_opts(ctx.list_win)
    vim.cmd "botright split"
    ctx.preview_win = vim.api.nvim_get_current_win()
    vim.api.nvim_win_set_buf(ctx.preview_win, ctx.preview_buf)
    render.set_win_opts(ctx.preview_win)
    vim.api.nvim_win_set_height(ctx.list_win, math.max(8, math.floor(vim.o.lines * 0.4)))
  end
  vim.api.nvim_set_current_win(ctx.list_win)
  if config.get().keymaps.repo then setup_keymaps(ctx) end
  setup_autocmds(ctx)
  if ctx.session then
    ctx.unsubscribe = ctx.session:subscribe(function(event)
      if not layout.valid(VIEW) then return end
      if event == "busy" then update_winbar(ctx) end
    end)
  end
  update_winbar(ctx)
end

local function new_ctx(fields)
  fields.entries = {}
  fields.list_cache = {}
  fields.preview_cache = {}
  fields.list_gen = 0
  fields.preview_gen = 0
  fields.sel_gen = 0
  return fields
end

local function start(ctx)
  ctx.path = M.relative_path(ctx.repo_root, ctx.url)
  layout.open_tab(VIEW, function(v)
    create_view(ctx)
    v.ctx = ctx
  end)
  load_dir(ctx)
end

function M.open(opts)
  require("svn").ensure_setup()
  opts = opts or {}
  if layout.valid(VIEW) then layout.close_view(VIEW) end
  local session = opts.session
  if session then
    local repo_root = trim_slash(session.repo_root)
    local wc_url = trim_slash(session.url)
    local ctx = new_ctx {
      session = session,
      repo_root = repo_root,
      url = repo_root,
      revision = opts.revision,
      cwd = session.root,
    }
    if wc_url ~= "" and wc_url ~= repo_root then ctx.fallback_url = wc_url end
    start(ctx)
    return
  end
  if not opts.url then
    vim.notify("SvnRepo needs a working copy or a repository URL", vim.log.levels.ERROR, { title = "opensvn" })
    return
  end
  local cwd = opts.cwd or vim.uv.cwd()
  actions.repo_info(cwd, opts.url, function(res, info)
    if not info then
      error_ui.show(res, "Unable to open repository URL. Check the URL and network access.")
      return
    end
    start(new_ctx {
      repo_root = trim_slash(info.repo_root),
      url = trim_slash(info.url),
      revision = opts.revision,
      cwd = cwd,
    })
  end)
end

return M
