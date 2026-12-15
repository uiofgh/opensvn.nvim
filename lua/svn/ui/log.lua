local render = require "svn.ui.render"
local layout = require "svn.ui.layout"
local dialog = require "svn.ui.dialog"
local help = require "svn.ui.help"
local error_ui = require "svn.ui.error"
local output_ui = require "svn.ui.output"
local actions = require "svn.actions"
local cli = require "svn.cli"
local diff = require "svn.diff"
local log_model = require "svn.model.log"
local config = require "svn.config"
local time = require "svn.time"

local M = {}

local VIEW = "log"

local action_hl = {
  A = "SvnAdded",
  M = "SvnModified",
  D = "SvnDeleted",
  R = "SvnReplaced",
}

local function fmt_date(iso)
  return time.format(iso, "%Y-%m-%d %H:%M")
end

---Build revision rows, highlight marks and cursor line mappings.
---The row representing the working copy base is inferred from revisions:
---the exact base revision when loaded, otherwise the newest loaded revision
---at or below it (the latest change already contained in the working copy).
---@return string[] rows
---@return table[] marks 1-based body line -> highlight group
---@return table<integer, integer> line_to_rev body line -> revision index
---@return table<integer, integer> rev_to_line revision index -> body line
function M.build_rows(revisions, width, base_rev)
  local rows, marks = {}, {}
  local line_to_rev, rev_to_line = {}, {}
  local base_ok = base_rev and base_rev > 0
  local base_line = nil
  if base_ok then
    for i, r in ipairs(revisions) do
      if r.revision == base_rev then
        base_line = i
        break
      end
    end
    if not base_line then
      for i, r in ipairs(revisions) do
        if r.revision < base_rev then
          base_line = i
          break
        end
      end
    end
  end
  for i, r in ipairs(revisions) do
    local hl, prefix = nil, " "
    if base_ok then
      if i == base_line then
        hl, prefix = "SvnLogBase", "●"
      elseif r.revision > base_rev then
        hl, prefix = "SvnLogRemote", "↑"
      end
    end
    local msg = (r.message or ""):gsub("%s+", " ")
    local row = ("%s r%-6d %-10s %s  %s"):format(prefix, r.revision, (r.author or "?"):sub(1, 10), fmt_date(r.date), msg)
    rows[i] = render.truncate_middle(row, width)
    line_to_rev[i] = i
    rev_to_line[i] = i
    if hl then marks[#marks + 1] = { line = i, group = hl } end
  end
  return rows, marks, line_to_rev, rev_to_line
end

function M.detail(rev)
  local lines, highlights, file_map = {}, {}, {}
  local function push(text, hl)
    table.insert(lines, text)
    if hl then table.insert(highlights, { line = #lines - 1, group = hl }) end
  end
  push(("r%d · %s · %s"):format(rev.revision, rev.author or "?", fmt_date(rev.date)), "SvnHeader")
  push ""
  for _, l in ipairs(vim.split(rev.message or "", "\n", { plain = true })) do push(l) end
  push ""
  push(("Changed files (%d)"):format(#rev.paths), "SvnHeader")
  for _, p in ipairs(rev.paths) do
    push(("%s %s"):format(p.action or "?", p.path), action_hl[p.action] or "Comment")
    file_map[#lines] = p.path
  end
  return { lines = lines, highlights = highlights, file_map = file_map }
end

function M.detail_lines(rev)
  return M.detail(rev).lines
end

function M.local_path(relative_url, repo_path)
  if relative_url == "/" then
    if repo_path:sub(1, 1) == "/" then return repo_path:sub(2) end
    return nil
  end
  local prefix = relative_url .. "/"
  if repo_path:sub(1, #prefix) == prefix then return repo_path:sub(#prefix + 1) end
  return nil
end

function M.glob_to_vim(glob)
  if not glob or glob == "" then return nil end
  local out = {}
  local i = 1
  while i <= #glob do
    local c = glob:sub(i, i)
    if c == "*" then
      out[#out + 1] = ".*"
    elseif c == "?" then
      out[#out + 1] = "."
    elseif c == "[" then
      local j = glob:find("]", i + 1, true)
      if j then
        out[#out + 1] = glob:sub(i, j)
        i = j
      else
        out[#out + 1] = "\\["
      end
    else
      out[#out + 1] = (c:gsub("[%.%^%$%~%*%[%]\\]", "\\%0"))
    end
    i = i + 1
  end
  return "\\c" .. table.concat(out)
end

function M.scope_label(ctx)
  if ctx.scope == "wc" then
    return "WC " .. vim.fn.fnamemodify(ctx.session.root, ":~")
  end
  if ctx.scope == "url" then
    local label = ctx.label
    if not label and ctx.repo_root and ctx.target_url then
      if ctx.target_url == ctx.repo_root then
        label = "/"
      elseif ctx.target_url:sub(1, #ctx.repo_root + 1) == ctx.repo_root .. "/" then
        label = "/" .. ctx.target_url:sub(#ctx.repo_root + 2)
      else
        label = ctx.target_url
      end
    end
    return "URL " .. (label or ctx.target_url or "?")
  end
  local kind = ctx.path_kind == "dir" and "dir" or "file"
  return kind .. " " .. vim.fn.fnamemodify(ctx.file_path or "?", ":~")
end

local function base_revision(ctx)
  if ctx.scope == "url" then return nil end
  return ctx.session and ctx.session.revision or nil
end

local function update_winbar(ctx)
  if not vim.api.nvim_win_is_valid(ctx.list_win) then return end
  local scope = M.scope_label(ctx)
  local search = ""
  if ctx.search_query then
    search = (" · search:%s · %d matches"):format(render.truncate_middle(ctx.search_query, 30), #ctx.revisions)
  end
  local busy = (ctx.session and ctx.session.busy) and " · busy…" or ""
  local loading = ctx.loading and (ctx.search_query and " · searching…" or " · loading…") or ""
  local range = ""
  if not ctx.loading and ctx.revisions[1] then
    local top = ctx.revisions[1].revision
    local bottom = ctx.revisions[#ctx.revisions].revision
    range = top == bottom and (" · r" .. top) or (" · r" .. top .. ".." .. bottom)
  end
  local base_rev = base_revision(ctx)
  local base = base_rev and base_rev > 0 and (" · base r" .. base_rev) or ""
  render.winbar(ctx.list_win, ("SVN log · %s%s%s%s%s%s · ? help"):format(scope, range, base, search, loading, busy))
  if ctx.details_win and vim.api.nvim_win_is_valid(ctx.details_win) then
    render.winbar(ctx.details_win, "commit details · ? help")
  end
  if ctx.diff_win and vim.api.nvim_win_is_valid(ctx.diff_win) then
    render.winbar(ctx.diff_win, "diff · ? help")
  end
end

local function clear_search_highlights(ctx)
  for _, h in ipairs(ctx.search_highlights or {}) do
    if vim.api.nvim_win_is_valid(h.win) then
      vim.api.nvim_win_call(h.win, function() pcall(vim.fn.matchdelete, h.id) end)
    end
  end
  ctx.search_highlights = {}
end

local function apply_search_highlights(ctx)
  clear_search_highlights(ctx)
  if not ctx.search_query or ctx.search_query == "" then return end
  local pattern = M.glob_to_vim(ctx.search_query)
  if not pattern then return end
  for _, win in ipairs { ctx.list_win, ctx.details_win, ctx.diff_win } do
    if win and vim.api.nvim_win_is_valid(win) then
      local id = vim.api.nvim_win_call(win, function()
        local ok, res = pcall(vim.fn.matchadd, "Search", pattern)
        return ok and res or 0
      end)
      if id and id > 0 then table.insert(ctx.search_highlights, { win = win, id = id }) end
    end
  end
end

local function list_header(ctx)
  local scope = M.scope_label(ctx)
  local search = ""
  if ctx.search_query then
    search = (" · /%s · %d matches"):format(ctx.search_query, #ctx.revisions)
  end
  local loading = ctx.loading and (ctx.search_query and " · searching…" or " · loading…") or ""
  local width = vim.api.nvim_win_get_width(ctx.list_win)
  return render.truncate_middle(("Log · %s%s%s"):format(scope, search, loading), width)
end

local function render_list(ctx)
  if not vim.api.nvim_buf_is_valid(ctx.list_buf) then return end
  local width = vim.api.nvim_win_get_width(ctx.list_win)
  local body, body_marks, line_to_rev, rev_to_line = M.build_rows(ctx.revisions, width, base_revision(ctx))
  if #body == 0 then
    if ctx.search_query then
      if ctx.loading then
        body = { "Searching…" }
      elseif ctx.search_range then
        body = {
          ("No matches in r%d..r%d"):format(ctx.search_range.top, ctx.search_range.bottom),
          "l search older · / change query · c clear",
        }
      else
        body = { "No matches · / change query · c clear" }
      end
    else
      body = { ctx.loading and "Loading revisions…" or "No log entries" }
    end
    body_marks, line_to_rev, rev_to_line = {}, {}, {}
  end
  local lines = { list_header(ctx) }
  for _, l in ipairs(body) do table.insert(lines, l) end
  ctx.line_to_rev, ctx.rev_to_line = {}, {}
  for body_line, idx in pairs(line_to_rev) do
    ctx.line_to_rev[body_line + 1] = idx
    ctx.rev_to_line[idx] = body_line + 1
  end
  local highlights = { { line = 0, group = "SvnHeader" } }
  for _, h in ipairs(body_marks) do table.insert(highlights, h) end
  render.set_buffer(ctx.list_buf, {
    lines = lines,
    highlights = highlights,
  })
  update_winbar(ctx)
  if #lines > 0 then
    local cur = vim.api.nvim_win_get_cursor(ctx.list_win)
    if cur[1] > #lines then pcall(vim.api.nvim_win_set_cursor, ctx.list_win, { #lines, 0 }) end
  end
end

local function render_diff(ctx, built)
  if ctx.combined then
    local detail = ctx.current_rev and M.detail(ctx.current_rev) or { lines = {}, highlights = {}, file_map = {} }
    local lines, highlights = {}, {}
    for _, l in ipairs(detail.lines) do table.insert(lines, l) end
    for _, h in ipairs(detail.highlights) do table.insert(highlights, { line = h.line, group = h.group }) end
    table.insert(lines, "")
    table.insert(lines, "Diff · " .. (ctx.selected_path or ""))
    local offset = #lines
    for _, l in ipairs(built.lines or {}) do table.insert(lines, l) end
    for _, hl in ipairs(built.highlights or {}) do
      table.insert(highlights, { line = hl.line + offset, group = hl.group })
    end
    render.set_buffer(ctx.details_buf, { lines = lines, highlights = highlights })
  else
    render.set_buffer(ctx.diff_buf, built)
  end
end

local function fetch_diff(ctx, rev, repo_path)
  local key = rev .. "|" .. repo_path
  ctx.diff_gen = (ctx.diff_gen or 0) + 1
  local gen = ctx.diff_gen
  local cached = ctx.diff_cache[key]
  if cached then
    render_diff(ctx, cached)
    return
  end
  if not ctx.combined then
    render.set_buffer(ctx.diff_buf, { lines = { "Loading diff…" } })
  else
    render_diff(ctx, { lines = { "Loading diff…" } })
  end
  actions.diff_rev(ctx.origin, rev, repo_path, function(res)
    if gen ~= ctx.diff_gen then return end
    if not ctx.current_rev or ctx.current_rev.revision ~= rev or ctx.selected_path ~= repo_path then return end
    local built
    if res.code ~= 0 then
      local lines = { "Diff failed" }
      vim.list_extend(lines, render.split_lines(vim.trim(res.stderr or "")))
      built = { lines = lines }
    elseif res.stdout == "" then
      built = { lines = { "No diff (property-only change or binary)." } }
    else
      built = diff.render(res.stdout, config.get().encoding.fallback)
    end
    ctx.diff_cache[key] = built
    render_diff(ctx, built)
  end)
end

local function select_file(ctx, repo_path)
  if not repo_path or ctx.selected_path == repo_path then return end
  ctx.selected_path = repo_path
  if ctx.current_rev then fetch_diff(ctx, ctx.current_rev.revision, repo_path) end
end

local function select_revision(ctx, idx)
  if idx < 1 or idx > #ctx.revisions then return end
  local rev = ctx.revisions[idx]
  ctx.selected_rev_idx = idx
  ctx.current_rev = rev
  ctx.selected_path = nil
  local detail = M.detail(rev)
  ctx.detail_file_map = detail.file_map
  if not ctx.combined then
    render.set_buffer(ctx.details_buf, { lines = detail.lines, highlights = detail.highlights })
  end
  if rev.paths[1] then
    select_file(ctx, rev.paths[1].path)
  else
    ctx.selected_path = nil
    if ctx.combined then render_diff(ctx, { lines = { "No changed files" } }) end
    if not ctx.combined and vim.api.nvim_buf_is_valid(ctx.diff_buf) then
      render.set_buffer(ctx.diff_buf, { lines = { "No changed files" } })
    end
  end
end

local function load_page(ctx, append)
  if ctx.loading or (append and ctx.done) then return end
  local page_size = config.get().log.page_size
  if append then
    local last = ctx.revisions[#ctx.revisions] and ctx.revisions[#ctx.revisions].revision
    if not last or last <= 1 then
      ctx.done = true
      return
    end
  end
  ctx.loading = true
  update_winbar(ctx)
  render_list(ctx)
  local args = { "log", "--xml", "-v", "-l", tostring(page_size) }
  if append then
    table.insert(args, "-r")
    table.insert(args, (ctx.revisions[#ctx.revisions].revision - 1) .. ":1")
  elseif ctx.pinned_rev then
    table.insert(args, "-r")
    table.insert(args, ctx.pinned_rev .. ":1")
  else
    -- Query the repository HEAD explicitly so a stale working copy never
    -- limits the history: svn log on a WC path stops at BASE, on a URL it
    -- walks from HEAD; make the latter unambiguous.
    table.insert(args, "-r")
    table.insert(args, "HEAD:1")
  end
  table.insert(args, "--")
  table.insert(args, ctx.target_url)
  local gen = ctx.gen
  cli.run(args, {
    cwd = ctx.cwd,
    on_exit = function(res)
      if gen ~= ctx.gen then return end
      ctx.loading = false
      if res.code ~= 0 then
        update_winbar(ctx)
        error_ui.show(res, "Log query failed. Check network/repository access.")
        return
      end
      local ok, revs = pcall(log_model.parse, res.stdout)
      if not ok then
        update_winbar(ctx)
        error_ui.show({ code = -1, stderr = revs, stdout = "" }, "Failed to parse svn log XML.")
        return
      end
      local seen = {}
      for _, r in ipairs(ctx.revisions) do seen[r.revision] = true end
      for _, r in ipairs(revs) do
        if r.revision and not seen[r.revision] then
          seen[r.revision] = true
          table.insert(ctx.revisions, r)
        end
      end
      ctx.done = #revs < page_size
      render_list(ctx)
      if not ctx.selected_rev_idx and #ctx.revisions > 0 then
        local first_line = (ctx.rev_to_line and ctx.rev_to_line[1]) or 2
        pcall(vim.api.nvim_win_set_cursor, ctx.list_win, { first_line, 0 })
        select_revision(ctx, 1)
      end
    end,
  })
end

local function reset_results(ctx)
  ctx.gen = (ctx.gen or 0) + 1
  ctx.revisions = {}
  ctx.done = false
  ctx.loading = false
  ctx.selected_rev_idx = nil
  ctx.current_rev = nil
  ctx.selected_path = nil
  ctx.detail_file_map = nil
  ctx.diff_cache = {}
  ctx.diff_gen = (ctx.diff_gen or 0) + 1
  ctx.search_next_bottom = nil
  ctx.search_range = nil
  ctx.search_windows = 0
end

local function search_fetch(ctx, auto_continue)
  if ctx.loading or ctx.done then return end
  local cfg = config.get().log
  local top = ctx.search_next_bottom
  if not top or top < 1 then
    ctx.done = true
    return
  end
  local bottom = math.max(1, top - (cfg.search_page_size or 500) + 1)
  ctx.loading = true
  ctx.search_range = { top = top, bottom = bottom }
  ctx.search_windows = (ctx.search_windows or 0) + 1
  update_winbar(ctx)
  render_list(ctx)
  local gen = ctx.gen
  actions.search_log(ctx.origin, ctx.target_url, ctx.search_query, top, bottom, function(res, revs)
    if gen ~= ctx.gen then return end
    ctx.loading = false
    if not revs then
      update_winbar(ctx)
      error_ui.show(res, "Log search failed. Ensure svn supports --search (1.8+).")
      return
    end
    local seen = {}
    for _, r in ipairs(ctx.revisions) do seen[r.revision] = true end
    for _, r in ipairs(revs) do
      if r.revision and not seen[r.revision] then
        seen[r.revision] = true
        table.insert(ctx.revisions, r)
      end
    end
    ctx.search_next_bottom = bottom - 1
    ctx.done = bottom <= 1
    render_list(ctx)
    if #ctx.revisions > 0 and not ctx.selected_rev_idx then
      pcall(vim.api.nvim_win_set_cursor, ctx.list_win, { 1, 0 })
      select_revision(ctx, 1)
    end
    if auto_continue and #ctx.revisions == 0 and not ctx.done and (ctx.search_windows or 0) < (cfg.search_max_windows or 5) then
      search_fetch(ctx, true)
    end
  end)
end

local function start_search(ctx, query)
  reset_results(ctx)
  ctx.search_query = query
  apply_search_highlights(ctx)
  if ctx.pinned_rev then
    ctx.search_next_bottom = ctx.pinned_rev
    search_fetch(ctx, true)
    return
  end
  local gen = ctx.gen
  ctx.loading = true
  render_list(ctx)
  update_winbar(ctx)
  actions.head_revision(ctx.origin, ctx.target_url, function(res)
    if gen ~= ctx.gen then return end
    ctx.loading = false
    if res.code ~= 0 or not res.revision then
      update_winbar(ctx)
      error_ui.show(res, "Unable to start search: HEAD revision lookup failed.")
      ctx.search_query = nil
      clear_search_highlights(ctx)
      load_page(ctx, false)
      return
    end
    ctx.search_next_bottom = res.revision
    search_fetch(ctx, true)
  end)
end

local function clear_search(ctx)
  if not ctx.search_query then return end
  ctx.search_query = nil
  clear_search_highlights(ctx)
  reset_results(ctx)
  load_page(ctx, false)
end

local function prompt_search(ctx)
  vim.ui.input({
    prompt = "Search log (glob: ? * [abc]; matches author/date/message/changed path): ",
    default = ctx.search_query or "",
  }, function(input)
    if input == nil then return end
    input = vim.trim(input)
    if input == "" then
      clear_search(ctx)
    else
      start_search(ctx, input)
    end
  end)
end

local function load_more(ctx)
  if ctx.search_query then
    search_fetch(ctx, false)
  else
    load_page(ctx, true)
  end
end

local function reload(ctx)
  local query = ctx.search_query
  reset_results(ctx)
  if query then
    start_search(ctx, query)
  else
    ctx.search_query = nil
    load_page(ctx, false)
  end
end

local function resolve_file_url(ctx, cb)
  if ctx.file_url then
    cb(ctx.file_url)
    return
  end
  if not ctx.file_path then
    cb(nil)
    return
  end
  actions.file_url(ctx.origin, ctx.file_path, function(res)
    if res.code ~= 0 or not res.url or res.url == "" then
      vim.notify("Not a versioned path: " .. ctx.file_path, vim.log.levels.ERROR, { title = "opensvn" })
      cb(nil)
      return
    end
    ctx.file_url = res.url
    cb(res.url)
  end)
end

local function set_target(ctx, cb)
  if ctx.scope == "file" then
    resolve_file_url(ctx, function(url)
      if not url then return end
      ctx.target_url = url
      if cb then cb() end
    end)
  elseif ctx.scope == "url" then
    ctx.target_url = ctx.url
    if cb then cb() end
  else
    ctx.target_url = ctx.session.url
    if cb then cb() end
  end
end

local function switch_to_wc(ctx)
  ctx.scope = "wc"
  vim.notify("Log scope: WC", vim.log.levels.INFO, { title = "opensvn" })
  set_target(ctx, function() reload(ctx) end)
end

local function open_path_log(session, path)
  M.open(session, { scope = "file", file_path = path })
end

local function ascend_wc(ctx)
  local root = ctx.session.root
  local parent = vim.fs.dirname(root)
  if not parent or parent == root then
    vim.notify("Already at the filesystem root", vim.log.levels.WARN, { title = "opensvn" })
    return
  end
  require("svn.session").open(parent, function(err, sess)
    if err or not sess then
      vim.notify("No SVN working copy at parent: " .. parent, vim.log.levels.WARN, { title = "opensvn" })
      return
    end
    if vim.uv.fs_realpath(sess.root) == vim.uv.fs_realpath(root) then
      vim.notify("Already at the working copy root: " .. root, vim.log.levels.INFO, { title = "opensvn" })
      return
    end
    M.open(sess, { scope = "wc" })
    vim.notify("Working copy: " .. sess.root, vim.log.levels.INFO, { title = "opensvn" })
  end)
end

local function log_up(ctx)
  if ctx.scope == "wc" then
    ascend_wc(ctx)
  elseif ctx.scope == "url" then
    if ctx.session then
      switch_to_wc(ctx)
    else
      vim.notify("URL scope has no working copy; press S to open a path", vim.log.levels.WARN, { title = "opensvn" })
    end
  else
    switch_to_wc(ctx)
  end
end

local function do_update(ctx)
  if not ctx.session then
    vim.notify("Update needs a working copy; press S to open a log from a working copy", vim.log.levels.WARN, { title = "opensvn" })
    return
  end
  if ctx.session.busy then
    vim.notify("Another SVN operation is in progress", vim.log.levels.WARN, { title = "opensvn" })
    return
  end
  local output = output_ui.open "svn update"
  actions.update(ctx.session, {
    accept = config.get().update.accept,
    on_output = function(data, stderr) output.append(data, stderr) end,
  }, function(res)
    if res.code ~= 0 then
      output.append("\nupdate failed\n", true)
      local hint = "Update failed. Check the output or run svn update in a terminal."
      if (res.stderr or ""):find("E195020", 1, true) then
        hint = "Mixed-revision working copy or merge in progress. Update from the root and retry."
      end
      error_ui.show(res, hint)
      return
    end
    ctx.session:refresh(function()
      reload(ctx)
      require("svn.ui.workbench").refresh_if_open()
      local conflicts = 0
      for _, e in ipairs(ctx.session.entries) do
        if e.item == "conflicted" or e.tree_conflicted then conflicts = conflicts + 1 end
      end
      if conflicts > 0 then
        vim.notify(("Update produced %d conflict(s) · resolve in the workbench"):format(conflicts), vim.log.levels.WARN, { title = "opensvn" })
      else
        vim.notify(("Updated · r%d"):format(ctx.session.revision or 0), vim.log.levels.INFO, { title = "opensvn" })
      end
      if not config.get().update.keep_output then
        vim.defer_fn(function() output.close() end, 1500)
      end
    end)
  end)
end

local function prompt_scope(ctx)
  local base = ctx.file_path or (ctx.session and ctx.session.root) or ctx.cwd
  vim.ui.input({ prompt = "Open log for path: ", default = base }, function(input)
    if input == nil then return end
    input = vim.trim(input)
    if input == "" then return end
    local path = vim.fn.fnamemodify(input, ":p")
    if path ~= "/" then path = path:gsub("/+$", "") end
    local stat = vim.uv.fs_stat(path)
    if not stat then
      vim.notify("Path not found: " .. path, vim.log.levels.WARN, { title = "opensvn" })
      return
    end
    local session_path = stat.type == "file" and vim.fs.dirname(path) or path
    require("svn.session").open(session_path, function(err, sess)
      if err then
        vim.notify("Not an SVN working copy: " .. path, vim.log.levels.ERROR, { title = "opensvn" })
        return
      end
      open_path_log(sess, path)
    end)
  end)
end

local function handle_merge_result(ctx, res, out, label)
  if res.code ~= 0 then
    local hint = "Merge failed. Review the output; update the working copy if it is mixed-revision."
    if (res.stderr or ""):find("E195020", 1, true) then
      hint = "Working copy is mixed-revision. Run update (u) in the log or workbench, then retry."
    elseif (res.stderr or ""):find("E155007", 1, true) then
      hint = "The working copy root changed. Restart the log view from :Svn."
    end
    error_ui.show(res, hint)
    return
  end
  ctx.session:refresh(function()
    local conflicts = 0
    for _, e in ipairs(ctx.session.entries) do
      if e.item == "conflicted" or e.tree_conflicted then conflicts = conflicts + 1 end
    end
    pcall(function() require("svn.ui.workbench").refresh_if_open() end)
    if conflicts > 0 then
      vim.notify(("%s reverse-merged · %d conflict(s) · resolve in the workbench"):format(label, conflicts), vim.log.levels.WARN, { title = "opensvn" })
    else
      vim.notify(("%s reverse-merged into the working copy · review with :Svn"):format(label), vim.log.levels.INFO, { title = "opensvn" })
      vim.defer_fn(function()
        out.close()
      end, 1500)
    end
  end)
end

local function merge_rev(ctx)
  if not ctx.session then
    vim.notify("Reverse-merge needs a working copy; press S to open a log from a working copy", vim.log.levels.WARN, { title = "opensvn" })
    return
  end
  local rev = ctx.current_rev
  if not rev then return end
  local label = "Reverse-merge r" .. rev.revision
  dialog.confirm(("Reverse-merge r%d into the working copy?"):format(rev.revision), ("%d file(s) · %s"):format(#rev.paths, rev.author or "?"), label, function(ok)
    if not ok then return end
    local out = output_ui.open("svn merge -c -" .. rev.revision)
    actions.merge_rev(ctx.session, rev.revision, {
      on_output = function(data, stderr) out.append(data, stderr) end,
    }, function(res)
      handle_merge_result(ctx, res, out, label)
    end)
  end)
end

local function merge_file(ctx)
  if not ctx.session then
    vim.notify("Reverse-merge needs a working copy; press S to open a log from a working copy", vim.log.levels.WARN, { title = "opensvn" })
    return
  end
  local rev = ctx.current_rev
  local path = ctx.selected_path
  if not rev or not path then
    vim.notify("Select a changed file first", vim.log.levels.WARN, { title = "opensvn" })
    return
  end
  local local_rel = M.local_path(ctx.session.relative_url, path)
  if not local_rel then
    vim.notify("Path is outside this working copy: " .. path, vim.log.levels.WARN, { title = "opensvn" })
    return
  end
  local label = ("Reverse-merge %s from r%d"):format(path, rev.revision)
  dialog.confirm(("Reverse-merge changes to %s from r%d?"):format(path, rev.revision), "Only this file is affected; the result stays as local modifications.", label, function(ok)
    if not ok then return end
    local out = output_ui.open("svn merge -c -" .. rev.revision)
    actions.merge_file(ctx.session, rev.revision, path, {
      on_output = function(data, stderr) out.append(data, stderr) end,
    }, function(res)
      handle_merge_result(ctx, res, out, label)
    end)
  end)
end

local function setup_keymaps(ctx)
  local function map(buf, lhs, fn, desc)
    vim.keymap.set("n", lhs, fn, { buffer = buf, silent = true, nowait = true, desc = desc })
  end
  local panes = ctx.combined and { ctx.list_win, ctx.details_win } or { ctx.list_win, ctx.details_win, ctx.diff_win }
  local function cycle_back() layout.focus_reverse_cycle(panes) end
  local function close()
    clear_search_highlights(ctx)
    if ctx.augroup then pcall(vim.api.nvim_del_augroup_by_id, ctx.augroup) end
    if ctx.unsubscribe then ctx.unsubscribe() end
    layout.close_view(VIEW)
  end
  local function common(buf)
    map(buf, "?", function() help.open "log" end, "Help")
    map(buf, "/", function() prompt_search(ctx) end, "Search log")
    map(buf, "c", function() clear_search(ctx) end, "Clear search")
    map(buf, "u", function() do_update(ctx) end, "Update working copy")
    map(buf, "P", function() log_up(ctx) end, "WC scope / parent working copy")
    map(buf, "B", function()
      require("svn.ui.repo").open { session = ctx.session, url = ctx.target_url, cwd = ctx.cwd }
    end, "Repository browser")
    map(buf, "S", function() prompt_scope(ctx) end, "Open log for path")
    map(buf, "q", close, "Close")
    map(buf, "R", function() merge_rev(ctx) end, "Reverse-merge revision")
    map(buf, "gf", function() merge_file(ctx) end, "Reverse-merge file")
    map(buf, "y", function()
      if ctx.current_rev then
        vim.fn.setreg("+", "r" .. ctx.current_rev.revision)
        vim.notify("Yanked r" .. ctx.current_rev.revision, vim.log.levels.INFO, { title = "opensvn" })
      end
    end, "Yank revision")
  end
  common(ctx.list_buf)
  map(ctx.list_buf, "<CR>", function() vim.api.nvim_set_current_win(ctx.details_win) end, "Focus details")
  map(ctx.list_buf, "l", function() load_more(ctx) end, "Load older revisions")
  map(ctx.list_buf, "r", function() reload(ctx) end, "Reload")
  map(ctx.list_buf, "<Tab>", function() layout.focus_cycle(panes) end, "Cycle panes")
  map(ctx.list_buf, "<S-Tab>", cycle_back, "Cycle panes")
  common(ctx.details_buf)
  map(ctx.details_buf, "<Tab>", function() layout.focus_cycle(panes) end, "Cycle panes")
  map(ctx.details_buf, "<S-Tab>", cycle_back, "Cycle panes")
  if not ctx.combined then
    map(ctx.details_buf, "<CR>", function()
      if ctx.selected_path then vim.api.nvim_set_current_win(ctx.diff_win) end
    end, "Focus diff")
    common(ctx.diff_buf)
    map(ctx.diff_buf, "<Tab>", function() layout.focus_cycle(panes) end, "Cycle panes")
    map(ctx.diff_buf, "<S-Tab>", cycle_back, "Cycle panes")
  end
end

local function setup_autocmds(ctx)
  ctx.augroup = vim.api.nvim_create_augroup("svn-log-" .. ctx.list_buf, { clear = true })
  vim.api.nvim_create_autocmd({ "CursorMoved", "CursorMovedI" }, {
    group = ctx.augroup,
    buffer = ctx.list_buf,
    callback = function()
      local line = vim.api.nvim_win_get_cursor(ctx.list_win)[1]
      local idx = ctx.line_to_rev and ctx.line_to_rev[line]
      ctx.sel_gen = (ctx.sel_gen or 0) + 1
      local gen = ctx.sel_gen
      vim.defer_fn(function()
        if gen ~= ctx.sel_gen then return end
        if not layout.valid(VIEW) then return end
        if idx then select_revision(ctx, idx) end
      end, 100)
      if config.get().log.auto_load and idx and ctx.revisions[idx] and idx >= #ctx.revisions - 1 then
        load_more(ctx)
      end
    end,
  })
  if not ctx.combined then
    vim.api.nvim_create_autocmd({ "CursorMoved", "CursorMovedI" }, {
      group = ctx.augroup,
      buffer = ctx.details_buf,
      callback = function()
        local row = vim.api.nvim_win_get_cursor(ctx.details_win)[1]
        local path = ctx.detail_file_map and ctx.detail_file_map[row]
        if path then select_file(ctx, path) end
      end,
    })
  end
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
  ctx.list_buf = render.scratch("log-list", { filetype = "svnlog" })
  local mode = layout.log_split_mode()
  ctx.combined = mode == "narrow"
  if ctx.combined then
    ctx.details_buf = render.scratch("log-combined", { filetype = "svnlogdetail" })
    ctx.list_win = vim.api.nvim_get_current_win()
    vim.api.nvim_win_set_buf(ctx.list_win, ctx.list_buf)
    render.set_win_opts(ctx.list_win)
    vim.cmd "split"
    ctx.details_win = vim.api.nvim_get_current_win()
    vim.api.nvim_win_set_buf(ctx.details_win, ctx.details_buf)
    render.set_win_opts(ctx.details_win)
    vim.api.nvim_set_option_value("wrap", true, { win = ctx.details_win })
    vim.api.nvim_win_set_height(ctx.list_win, math.max(8, math.floor(vim.o.lines / 2)))
  else
    -- Bottom: full-width diff.
    ctx.diff_win = vim.api.nvim_get_current_win()
    ctx.diff_buf = render.scratch("log-diff", { readonly = true, filetype = "svndiff", syntax = "diff" })
    vim.api.nvim_win_set_buf(ctx.diff_win, ctx.diff_buf)
    render.set_win_opts(ctx.diff_win)
    -- Top row: revision list (left) | commit details + changed files (right).
    vim.cmd "topleft split"
    ctx.list_win = vim.api.nvim_get_current_win()
    vim.api.nvim_win_set_buf(ctx.list_win, ctx.list_buf)
    render.set_win_opts(ctx.list_win)
    vim.cmd "vsplit"
    ctx.details_win = vim.api.nvim_get_current_win()
    ctx.details_buf = render.scratch("log-details", { filetype = "svnlogdetail" })
    vim.api.nvim_win_set_buf(ctx.details_win, ctx.details_buf)
    render.set_win_opts(ctx.details_win)
    vim.api.nvim_set_option_value("wrap", true, { win = ctx.details_win })
    local ratio = config.get().ui.log_list_ratio or 0.5
    local width = math.max(20, math.floor(vim.o.columns * ratio))
    vim.api.nvim_win_set_width(ctx.list_win, width)
    vim.api.nvim_win_set_height(ctx.list_win, math.max(8, math.floor(vim.o.lines * 0.4)))
  end
  vim.api.nvim_set_current_win(ctx.list_win)
  if config.get().keymaps.log then setup_keymaps(ctx) end
  setup_autocmds(ctx)
  if ctx.session then
    ctx.unsubscribe = ctx.session:subscribe(function(event)
      if not layout.valid(VIEW) then return end
      if event == "busy" then update_winbar(ctx) end
    end)
  end
  update_winbar(ctx)
end

function M.open(session, opts)
  require("svn").ensure_setup()
  opts = opts or {}
  if layout.valid(VIEW) then layout.close_view(VIEW) end
  local stat = opts.file_path and vim.uv.fs_stat(opts.file_path)
  local path_kind = (stat and stat.type == "directory") and "dir" or "file"
  local cwd = (session and session.root) or opts.cwd or vim.uv.cwd()
  local repo_root = (session and session.repo_root) or opts.repo_root
  local ctx = {
    session = session,
    origin = session or { root = cwd, repo_root = repo_root },
    cwd = cwd,
    repo_root = repo_root,
    url = opts.url,
    label = opts.label,
    scope = opts.scope or (opts.file_path and "file") or (opts.url and "url") or "wc",
    file_path = opts.file_path,
    path_kind = path_kind,
    pinned_rev = opts.revision,
    revisions = {},
    diff_cache = {},
    search_highlights = {},
    gen = 0,
    diff_gen = 0,
    sel_gen = 0,
  }
  layout.open_tab(VIEW, function(v)
    create_view(ctx)
    v.ctx = ctx
  end)
  set_target(ctx, function() load_page(ctx, false) end)
end

return M
