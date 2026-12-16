local render = require "svn.ui.render"
local layout = require "svn.ui.layout"
local dialog = require "svn.ui.dialog"
local help = require "svn.ui.help"
local error_ui = require "svn.ui.error"
local output_ui = require "svn.ui.output"
local actions = require "svn.actions"
local session_mod = require "svn.session"
local diff = require "svn.diff"
local encoding = require "svn.encoding"
local config = require "svn.config"
local world = require "svn.world"

local M = {}

local VIEW = "workbench"

local SECTIONS = {
  { key = "conflicted", title = "Conflicts" },
  { key = "modified", title = "Modified" },
  { key = "added", title = "Added" },
  { key = "deleted", title = "Deleted" },
  { key = "replaced", title = "Replaced" },
  { key = "missing", title = "Missing" },
  { key = "unversioned", title = "Unversioned" },
  { key = "properties", title = "Property changes" },
  { key = "nested", title = "Nested working copies" },
}

local function section_of(entry)
  if entry.item == "conflicted" or entry.tree_conflicted then return "conflicted" end
  if entry.item == "modified" or entry.props_modified then return "modified" end
  if entry.item == "added" then return "added" end
  if entry.item == "deleted" then return "deleted" end
  if entry.item == "replaced" then return "replaced" end
  if entry.item == "missing" then return "missing" end
  if entry.item == "unversioned" then return "unversioned" end
  return nil
end

local letter_hl = {
  M = "SvnModified",
  A = "SvnAdded",
  D = "SvnDeleted",
  R = "SvnReplaced",
  C = "SvnConflict",
  ["?"] = "SvnUnversioned",
  ["!"] = "SvnMissing",
  ["~"] = "SvnMissing",
}

function M.build_list(session, entries, state, width, nested)
  local c = config.get()
  local lines, highlights, items = {}, {}, {}
  local remote = session.remote_count and session.remote_count > 0 and ("  ↑" .. session.remote_count) or ""
  local root = vim.fn.fnamemodify(session.root, ":~")
  table.insert(lines, render.truncate_middle(("WC %s  r%d%s"):format(root, session.revision or 0, remote), width))
  table.insert(highlights, { line = 0, group = "SvnHeader" })
  table.insert(items, { kind = "header" })

  local grouped = {}
  for _, section in ipairs(SECTIONS) do grouped[section.key] = {} end
  for _, entry in ipairs(entries) do
    local key = section_of(entry)
    if key and (key ~= "unversioned" or c.status.show_unversioned) then
      table.insert(grouped[key], entry)
    end
  end

  local any = false
  local path_width = math.max(16, width - 14)
  for _, section in ipairs(SECTIONS) do
    local list = grouped[section.key]
    if #list > 0 then
      any = true
      local collapsed = state.collapsed[section.key]
      table.insert(lines, ("%s %s (%d)"):format(collapsed and "▸" or "▾", section.title, #list))
      table.insert(highlights, { line = #lines - 1, group = "SvnHeader" })
      table.insert(items, { kind = "section", section = section.key })
      if not collapsed then
        for _, entry in ipairs(list) do
          local selectable = entry.item ~= "conflicted" and not entry.tree_conflicted
          local mark
          if selectable then
            mark = state.selected[entry.path] and "[x]" or "[ ]"
          else
            mark = "[-]"
          end
          local badges = {}
          if entry.props_modified or entry.props == "modified" then table.insert(badges, "P") end
          if entry.tree_conflicted then table.insert(badges, "tree") end
          local line = ("%s %s  %s"):format(mark, entry.letter or "?", render.truncate_middle(entry.path, path_width))
          if #badges > 0 then line = line .. "  " .. table.concat(badges, ",") end
          table.insert(lines, line)
          table.insert(highlights, { line = #lines - 1, group = letter_hl[entry.letter] or "Comment" })
          table.insert(items, { kind = "entry", entry = entry, section = section.key })
        end
      end
    end
  end
  if not any then
    table.insert(lines, "")
    table.insert(lines, ("Working copy clean · r%d"):format(session.revision or 0))
    table.insert(lines, "u update · L log · ? help")
    table.insert(items, { kind = "empty" })
  end
  local prop_entries = {}
  for _, e in ipairs(entries) do
    if e.props_modified or e.props == "modified" then table.insert(prop_entries, e) end
  end
  if #prop_entries > 0 then
    local collapsed = state.collapsed.properties
    table.insert(lines, ("%s %s (%d)"):format(collapsed and "▸" or "▾", "Property changes", #prop_entries))
    table.insert(highlights, { line = #lines - 1, group = "SvnHeader" })
    table.insert(items, { kind = "section", section = "properties" })
    if not collapsed then
      for _, e in ipairs(prop_entries) do
        table.insert(lines, ("P  %s"):format(render.truncate_middle(e.path, path_width)))
        table.insert(highlights, { line = #lines - 1, group = "SvnModified" })
        table.insert(items, { kind = "prop", entry = e, section = "properties" })
      end
    end
  end
  if nested and #nested > 0 then
    local collapsed = state.collapsed.nested
    table.insert(lines, ("%s %s (%d)"):format(collapsed and "▸" or "▾", "Nested working copies", #nested))
    table.insert(highlights, { line = #lines - 1, group = "SvnHeader" })
    table.insert(items, { kind = "section", section = "nested" })
    if not collapsed then
      for _, n in ipairs(nested) do
        local letter, group
        if n.kind == "external" then
          letter, group = "X", "SvnExternal"
        elseif n.kind == "link" then
          letter, group = "→", "SvnExternal"
        elseif n.kind == "ignored" then
          letter, group = "I", "SvnUnversioned"
        else
          letter, group = "?", "SvnUnversioned"
        end
        local line = ("%s  %s"):format(letter, render.truncate_middle(n.path, path_width))
        if n.kind == "link" and n.wcroot then
          local target = vim.fn.fnamemodify(n.wcroot, ":~")
          local room = width - vim.fn.strdisplaywidth(line) - 5
          if room >= 8 then
            line = line .. "  → " .. render.truncate_middle(target, room)
          end
        end
        table.insert(lines, line)
        table.insert(highlights, { line = #lines - 1, group = group })
        table.insert(items, { kind = "nested", nested = n, section = "nested" })
      end
    end
  end
  return { lines = lines, highlights = highlights, items = items }
end

local function selected_paths(ctx)
  local paths = {}
  for path in pairs(ctx.state.selected) do table.insert(paths, path) end
  table.sort(paths)
  return paths
end

local function entry_by_path(ctx, path)
  for _, e in ipairs(ctx.entries) do
    if e.path == path then return e end
  end
  return nil
end

local function update_winbar(ctx)
  local status = ctx.session.busy and " · busy…" or ""
  local remote = ctx.session.remote_count and ctx.session.remote_count > 0 and ("  ↑" .. ctx.session.remote_count) or ""
  render.winbar(ctx.list_win, ("SVN workbench · r%d%s%s · ? help"):format(ctx.session.revision or 0, remote, status))
  render.winbar(ctx.diff_win, "diff · Tab pane · ? help")
end

local function render_list(ctx)
  if not vim.api.nvim_buf_is_valid(ctx.list_buf) then return end
  local width = vim.api.nvim_win_get_width(ctx.list_win)
  ctx.list_width = width
  local built = M.build_list(ctx.session, ctx.entries, ctx.state, width, ctx.nested)
  ctx.line_items = built.items
  render.set_buffer(ctx.list_buf, built)
  update_winbar(ctx)
  local cursor = vim.api.nvim_win_get_cursor(ctx.list_win)
  if cursor[1] > #built.lines then
    pcall(vim.api.nvim_win_set_cursor, ctx.list_win, { math.max(1, #built.lines), 0 })
  end
end

local function current_item(ctx)
  if not vim.api.nvim_win_is_valid(ctx.list_win) then return nil end
  local row = vim.api.nvim_win_get_cursor(ctx.list_win)[1]
  return ctx.line_items[row]
end

local function scan_world(ctx)
  ctx.world_gen = (ctx.world_gen or 0) + 1
  local gen = ctx.world_gen
  world.collect(ctx.session, function(nested_list, sessions)
    if gen ~= ctx.world_gen then return end
    ctx.nested = nested_list
    ctx.extra_sessions = sessions
    world.rebuild(ctx)
    if layout.valid(VIEW) then render_list(ctx) end
  end)
end

local function refresh(ctx)
  ctx.session:refresh(function(err)
    if err then
      error_ui.show(err, "Refresh failed. Check :checkhealth svn.")
      return
    end
    world.rebuild(ctx)
    render_list(ctx)
    local item = current_item(ctx)
    if item and item.kind == "entry" then
      require("svn.ui.workbench").preview(ctx, item.entry)
    end
    scan_world(ctx)
  end)
end

local function set_diff(ctx, lines, highlights)
  -- svn can report multi-line stderr; never pass a line containing "\n" to
  -- nvim_buf_set_lines.
  local flat = {}
  for _, l in ipairs(lines) do
    for _, part in ipairs(vim.split(l or "", "\n", { plain = true })) do
      table.insert(flat, part)
    end
  end
  render.set_buffer(ctx.diff_buf, { lines = flat, highlights = highlights or {} })
end

function M.preview(ctx, entry)
  if not entry then return end
  ctx.preview_gen = (ctx.preview_gen or 0) + 1
  local gen = ctx.preview_gen
  local function stale() return gen ~= ctx.preview_gen or not vim.api.nvim_buf_is_valid(ctx.diff_buf) end
  local fallback = config.get().encoding.fallback
  local owner = entry.owner or ctx.session
  local local_path = entry.local_path or entry.path
  if entry.item == "unversioned" then
    local abs = entry.abs_path or ((owner and owner.root or "") .. "/" .. local_path)
    local stat = vim.uv.fs_stat(abs)
    if not stat or stat.type ~= "file" then
      set_diff(ctx, { "Unversioned directory.", "", "a add recursively   <CR> open" })
      return
    end
    local ok, data = pcall(vim.fn.readfile, abs)
    if not ok then
      set_diff(ctx, { "Unable to read file: " .. entry.path })
      return
    end
    set_diff(ctx, diff.new_file_lines(entry.path, encoding.decode_lines(data, fallback)))
    return
  end
  if entry.item == "missing" then
    actions.cat_base(owner, local_path, function(res)
      if stale() then return end
      if res.code ~= 0 then
        set_diff(ctx, { "File is missing locally.", "", "R revert   x schedule delete" })
        return
      end
      local content = render.split_lines(res.stdout)
      set_diff(ctx, diff.deleted_file_lines(entry.path, encoding.decode_lines(content, fallback)))
    end)
    return
  end
  actions.diff_path(owner, local_path, function(res)
    if stale() then return end
    if res.code ~= 0 then
      local lines = { "Diff failed" }
      vim.list_extend(lines, render.split_lines(vim.trim(res.stderr or "")))
      set_diff(ctx, lines)
      return
    end
    if res.stdout == "" then
      set_diff(ctx, { "No diff (property-only change or empty file)." })
      return
    end
    local built = diff.render(res.stdout, fallback)
    set_diff(ctx, built.lines, built.highlights)
  end)
end

local function preview_current(ctx)
  local item = current_item(ctx)
  if item and item.kind == "entry" then
    ctx.preview_gen = (ctx.preview_gen or 0) + 1
    local gen = ctx.preview_gen
    vim.defer_fn(function()
      if gen ~= ctx.preview_gen then return end
      if not layout.valid(VIEW) then return end
      M.preview(ctx, item.entry)
    end, 120)
  end
end

local function toggle_selection(ctx)
  local item = current_item(ctx)
  if not item or item.kind ~= "entry" then return end
  local e = item.entry
  if e.item == "conflicted" or e.tree_conflicted then
    vim.notify("Resolve the conflict first (<CR>)", vim.log.levels.WARN, { title = "opensvn" })
    return
  end
  ctx.state.selected[e.path] = not ctx.state.selected[e.path] or nil
  render_list(ctx)
  local row = vim.api.nvim_win_get_cursor(ctx.list_win)[1]
  local total = #ctx.line_items
  if row < total then pcall(vim.api.nvim_win_set_cursor, ctx.list_win, { row + 1, 0 }) end
end

local function open_commit(ctx)
  local paths = selected_paths(ctx)
  if #paths == 0 then
    vim.notify("Select files to commit (Space)", vim.log.levels.WARN, { title = "opensvn" })
    return
  end
  local entries, unversioned, unversioned_dirs = {}, {}, {}
  for _, p in ipairs(paths) do
    local e = entry_by_path(ctx, p)
    if e then
      if e.item == "conflicted" or e.tree_conflicted then
        vim.notify("Resolve conflicts before committing: " .. p, vim.log.levels.WARN, { title = "opensvn" })
        return
      end
      if e.item == "missing" then
        vim.notify("Schedule missing files for deletion first (x): " .. p, vim.log.levels.WARN, { title = "opensvn" })
        return
      end
      if e.item == "unversioned" then
        local owner = e.owner or ctx.session
        local stat = vim.uv.fs_stat(e.abs_path or (owner.root .. "/" .. (e.local_path or e.path)))
        if stat and stat.type == "directory" then
          table.insert(unversioned_dirs, p)
        else
          table.insert(unversioned, e)
          table.insert(entries, e)
        end
      else
        table.insert(entries, e)
      end
    end
  end
  if #unversioned_dirs > 0 then
    vim.notify("Add unversioned directories first (a): " .. table.concat(unversioned_dirs, ", "), vim.log.levels.WARN, { title = "opensvn" })
    return
  end
  local function owner_groups(list)
    local order, map = {}, {}
    for _, e in ipairs(list) do
      local owner = e.owner or ctx.session
      local g = map[owner]
      if not g then
        g = { session = owner, paths = {}, entries = {} }
        map[owner] = g
        table.insert(order, g)
      end
      table.insert(g.paths, e.local_path or e.path)
      table.insert(g.entries, e)
    end
    table.sort(order, function(a, b)
      local ap = a.session == ctx.session
      local bp = b.session == ctx.session
      if ap ~= bp then return ap end
      return a.session.root < b.session.root
    end)
    return order
  end
  local function proceed()
    require("svn.ui.commit").open_groups(owner_groups(entries), function()
      ctx.state.selected = {}
      refresh(ctx)
    end)
  end
  if #unversioned > 0 then
    local labels = {}
    for _, e in ipairs(unversioned) do table.insert(labels, e.path) end
    local preview = table.concat(vim.list_slice(labels, 1, 3), ", ")
    if #labels > 3 then preview = preview .. (" … (+%d)"):format(#labels - 3) end
    dialog.confirm(("Add %d unversioned file(s) and commit?"):format(#unversioned), preview, "Add & Continue", function(ok)
      if not ok then return end
      local groups = owner_groups(unversioned)
      local function add_next(idx)
        local g = groups[idx]
        if not g then
          for _, e in ipairs(unversioned) do
            e.item = "added"
            e.letter = "A"
          end
          proceed()
          return
        end
        actions.add(g.session, g.paths, function(res)
          if res.code ~= 0 then
            error_ui.show(res, "svn add failed")
            return
          end
          add_next(idx + 1)
        end)
      end
      add_next(1)
    end)
  else
    proceed()
  end
end

local function do_revert(ctx)
  local paths = selected_paths(ctx)
  if #paths == 0 then
    local item = current_item(ctx)
    if item and item.kind == "entry" then paths = { item.entry.path } end
  end
  local order, map = {}, {}
  local labels, total, added = {}, 0, 0
  for _, p in ipairs(paths) do
    local e = entry_by_path(ctx, p)
    if e and e.item ~= "unversioned" and e.item ~= "external" and e.item ~= "ignored" then
      local owner = e.owner or ctx.session
      local g = map[owner]
      if not g then
        g = { session = owner, paths = {} }
        map[owner] = g
        table.insert(order, g)
      end
      table.insert(g.paths, e.local_path or e.path)
      table.insert(labels, e.path)
      total = total + 1
      if e.item == "added" then added = added + 1 end
    end
  end
  if total == 0 then
    vim.notify("No revertable selection", vim.log.levels.WARN, { title = "opensvn" })
    return
  end
  local preview = table.concat(vim.list_slice(labels, 1, 3), ", ")
  if #labels > 3 then preview = preview .. (" … (+%d)"):format(#labels - 3) end
  dialog.confirm(("Revert %d file(s)?"):format(total), preview, ("Revert " .. total .. " file(s)"), function(ok)
    if not ok then return end
    local function revert_next(idx)
      local g = order[idx]
      if not g then
        ctx.state.selected = {}
        local msg = ("Reverted %d file(s)"):format(total)
        if added > 0 then msg = msg .. " · added files kept as unversioned" end
        vim.notify(msg, vim.log.levels.INFO, { title = "opensvn" })
        refresh(ctx)
        return
      end
      actions.revert(g.session, g.paths, function(res)
        if res.code ~= 0 then
          error_ui.show(res, "Revert failed")
          return
        end
        revert_next(idx + 1)
      end)
    end
    revert_next(1)
  end)
end

local function do_update(ctx)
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
      world.rebuild(ctx)
      render_list(ctx)
      scan_world(ctx)
      local conflicts = {}
      for _, e in ipairs(ctx.session.entries) do
        if e.item == "conflicted" or e.tree_conflicted then table.insert(conflicts, e) end
      end
      if #conflicts > 0 then
        ctx.state.collapsed.conflicted = false
        render_list(ctx)
        for i, it in ipairs(ctx.line_items) do
          if it.kind == "entry" and (it.entry.item == "conflicted" or it.entry.tree_conflicted) then
            pcall(vim.api.nvim_win_set_cursor, ctx.list_win, { i, 0 })
            break
          end
        end
        vim.notify(("Update produced %d conflict(s). Resolve them in Conflicts."):format(#conflicts), vim.log.levels.WARN, { title = "opensvn" })
      else
        vim.notify(("Updated · r%d"):format(ctx.session.revision or 0), vim.log.levels.INFO, { title = "opensvn" })
        if not config.get().update.keep_output then
          vim.defer_fn(function() output.close() end, 1500)
        end
      end
      vim.cmd "checktime"
    end)
  end)
end

local function do_add(ctx)
  local selected = selected_paths(ctx)
  local order, map = {}, {}
  local total = 0
  for _, p in ipairs(selected) do
    local e = entry_by_path(ctx, p)
    if e and e.item == "unversioned" then
      local owner = e.owner or ctx.session
      local abs = e.abs_path or (owner.root .. "/" .. (e.local_path or e.path))
      local stat = vim.uv.fs_stat(abs)
      local g = map[owner]
      if not g then
        g = { session = owner, files = {}, dirs = {} }
        map[owner] = g
        table.insert(order, g)
      end
      if stat and stat.type == "directory" then
        table.insert(g.dirs, e.local_path or e.path)
      else
        table.insert(g.files, e.local_path or e.path)
      end
      total = total + 1
    end
  end
  if total == 0 then
    vim.notify("Select unversioned entries first (Space)", vim.log.levels.WARN, { title = "opensvn" })
    return
  end
  local function finish()
    ctx.state.selected = {}
    vim.notify(("Added %d path(s)"):format(total), vim.log.levels.INFO, { title = "opensvn" })
    refresh(ctx)
  end
  local function add_files(next_fn)
    local idx = 1
    local function step()
      local g = order[idx]
      idx = idx + 1
      if not g then return next_fn() end
      if #g.files == 0 then return step() end
      actions.add(g.session, g.files, function(res)
        if res.code ~= 0 then
          error_ui.show(res, "svn add failed")
          return
        end
        step()
      end)
    end
    step()
  end
  local dir_count = 0
  for _, g in ipairs(order) do dir_count = dir_count + #g.dirs end
  if dir_count > 0 then
    local labels = {}
    for _, g in ipairs(order) do
      for _, d in ipairs(g.dirs) do table.insert(labels, d) end
    end
    dialog.confirm(("Add %d directory tree(s) recursively?"):format(dir_count), table.concat(labels, ", "), "Add directories", function(ok)
      if not ok then return end
      local gi, di = 1, 0
      local function step()
        local g = order[gi]
        if not g then return add_files(finish) end
        di = di + 1
        local d = g.dirs[di]
        if not d then
          gi = gi + 1
          di = 0
          return step()
        end
        actions.add_recursive(g.session, d, function(res)
          if res.code ~= 0 then
            error_ui.show(res, "svn add directory failed")
            return
          end
          step()
        end)
      end
      step()
    end)
  else
    add_files(finish)
  end
end

local function do_remove(ctx)
  local selected = selected_paths(ctx)
  if #selected == 0 then
    local item = current_item(ctx)
    if item and item.kind == "entry" and item.entry.item == "missing" then selected = { item.entry.path } end
  end
  local order, map = {}, {}
  local total = 0
  for _, p in ipairs(selected) do
    local e = entry_by_path(ctx, p)
    if e and e.item == "missing" then
      local owner = e.owner or ctx.session
      local g = map[owner]
      if not g then
        g = { session = owner, paths = {} }
        map[owner] = g
        table.insert(order, g)
      end
      table.insert(g.paths, e.local_path or e.path)
      total = total + 1
    end
  end
  if total == 0 then
    vim.notify("Select missing (!) entries to schedule deletion", vim.log.levels.WARN, { title = "opensvn" })
    return
  end
  local function remove_next(idx)
    local g = order[idx]
    if not g then
      vim.notify(("Scheduled delete for %d file(s) · R reverts"):format(total), vim.log.levels.INFO, { title = "opensvn" })
      refresh(ctx)
      return
    end
    actions.remove(g.session, g.paths, function(res)
      if res.code ~= 0 then
        error_ui.show(res, "svn rm failed")
        return
      end
      remove_next(idx + 1)
    end)
  end
  remove_next(1)
end

local function toggle_fold(ctx, mode)
  local item = current_item(ctx)
  if not item then return end
  local sec = item.section
  if not sec then return end
  if mode == "toggle" then
    ctx.state.collapsed[sec] = not ctx.state.collapsed[sec] or nil
  elseif mode == "close" then
    ctx.state.collapsed[sec] = true
  elseif mode == "open" then
    ctx.state.collapsed[sec] = nil
  end
  render_list(ctx)
end

local function close_workbench(ctx)
  if ctx.augroup then pcall(vim.api.nvim_del_augroup_by_id, ctx.augroup) end
  if ctx.unsubscribe then ctx.unsubscribe() end
  layout.close_view(VIEW)
end

local function ascend_wc(ctx)
  local root = ctx.session.root
  local parent = vim.fs.dirname(root)
  if not parent or parent == root then
    vim.notify("Already at the filesystem root", vim.log.levels.WARN, { title = "opensvn" })
    return
  end
  session_mod.open(parent, function(err, sess)
    if err or not sess then
      vim.notify("No SVN working copy at parent: " .. parent, vim.log.levels.WARN, { title = "opensvn" })
      return
    end
    if vim.uv.fs_realpath(sess.root) == vim.uv.fs_realpath(root) then
      vim.notify("Already at the working copy root: " .. root, vim.log.levels.INFO, { title = "opensvn" })
      return
    end
    close_workbench(ctx)
    M.open_session(sess)
    vim.notify("Working copy: " .. sess.root, vim.log.levels.INFO, { title = "opensvn" })
  end)
end

local function toggle_all(ctx)
  if next(ctx.state.selected) ~= nil then
    ctx.state.selected = {}
  else
    for _, e in ipairs(ctx.entries) do
      if
        e.item ~= "conflicted"
        and not e.tree_conflicted
        and e.item ~= "missing"
        and e.item ~= "ignored"
        and e.item ~= "external"
      then
        ctx.state.selected[e.path] = true
      end
    end
  end
  render_list(ctx)
end

local function switch_to_path(ctx, path)
  session_mod.open(path, function(err, sess)
    if err or not sess then
      vim.notify("Not an SVN working copy: " .. path, vim.log.levels.ERROR, { title = "opensvn" })
      return
    end
    local current = ctx.session and vim.uv.fs_realpath(ctx.session.root)
    local target = vim.uv.fs_realpath(sess.root)
    if current == target then
      vim.notify("Already viewing this working copy: " .. sess.root, vim.log.levels.INFO, { title = "opensvn" })
      return
    end
    M.open_session(sess)
    vim.notify("Working copy: " .. sess.root, vim.log.levels.INFO, { title = "opensvn" })
  end)
end

local function open_properties(ctx, e)
  local owner = e.owner or ctx.session
  local local_path = e.local_path or e.path
  require("svn.ui.properties").open(owner, local_path, e.path)
end

local function prompt_open(ctx)
  vim.ui.input({ prompt = "Open workbench for path: ", default = ctx.session.root }, function(input)
    if input == nil then return end
    input = vim.trim(input)
    if input == "" then return end
    local path = vim.fn.fnamemodify(input, ":p")
    if path ~= "/" then path = path:gsub("/+$", "") end
    if not vim.uv.fs_stat(path) then
      vim.notify("Path not found: " .. path, vim.log.levels.WARN, { title = "opensvn" })
      return
    end
    switch_to_path(ctx, path)
  end)
end

local function setup_keymaps(ctx)
  local function map(lhs, fn, desc)
    vim.keymap.set("n", lhs, fn, { buffer = ctx.list_buf, silent = true, nowait = true, desc = desc })
  end
  map("<Space>", function() toggle_selection(ctx) end, "Toggle selection")
  map("S", function() prompt_open(ctx) end, "Open path (switch working copy)")
  map("A", function() toggle_all(ctx) end, "Toggle select all / clear")
  map("p", function()
    local item = current_item(ctx)
    if item and item.entry then open_properties(ctx, item.entry) end
  end, "Properties")
  map("I", function()
    local item = current_item(ctx)
    if item and item.entry then
      require("svn.ui.ignore").open(item.entry, function() refresh(ctx) end)
    end
  end, "Ignore entry")
  map("gS", function()
    ctx.state.selected = {}
    render_list(ctx)
  end, "Clear selection")
  map("d", function() vim.api.nvim_set_current_win(ctx.diff_win) end, "Focus diff")
  map("<Tab>", function() layout.focus_cycle({ ctx.list_win, ctx.diff_win }) end, "Cycle panes")
  map("<S-Tab>", function() layout.focus_reverse_cycle({ ctx.list_win, ctx.diff_win }) end, "Cycle panes")
  local function map_diff(lhs, fn, desc)
    vim.keymap.set("n", lhs, fn, { buffer = ctx.diff_buf, silent = true, nowait = true, desc = desc })
  end
  map_diff("<Tab>", function() layout.focus_cycle({ ctx.list_win, ctx.diff_win }) end, "Cycle panes")
  map_diff("<S-Tab>", function() layout.focus_reverse_cycle({ ctx.list_win, ctx.diff_win }) end, "Cycle panes")
  map_diff("q", function() close_workbench(ctx) end, "Close")
  map_diff("?", function() help.open "workbench" end, "Help")
  map("r", function() refresh(ctx) end, "Refresh")
  map("u", function() do_update(ctx) end, "Update")
  map("U", function()
    update_winbar(ctx)
    ctx.session:check_remote(function(err, count)
      if err then
        error_ui.show(err, "Remote check failed")
        update_winbar(ctx)
        return
      end
      if count == 0 then
        vim.notify("Up to date", vim.log.levels.INFO, { title = "opensvn" })
      else
        vim.notify(("%d remote change(s)%s"):format(count, ctx.session.remote_against and (" · r" .. ctx.session.remote_against) or ""), vim.log.levels.INFO, { title = "opensvn" })
      end
      render_list(ctx)
    end)
  end, "Check remote")
  map("c", function() open_commit(ctx) end, "Commit selection")
  map("a", function() do_add(ctx) end, "svn add")
  map("x", function() do_remove(ctx) end, "svn rm missing")
  map("R", function() do_revert(ctx) end, "Revert")
  map("s", function()
    local item = current_item(ctx)
    if not item or item.kind ~= "entry" or not (item.entry.item == "conflicted" or item.entry.tree_conflicted) then
      vim.notify("Select a conflict entry to resolve", vim.log.levels.WARN, { title = "opensvn" })
      return
    end
    local e = item.entry
    local owner = e.owner or ctx.session
    local local_path = e.local_path or e.path
    dialog.confirm(("Mark %s resolved?"):format(e.path), "Keeps the current working file (accept working).", "Mark resolved (accept working)", function(ok)
      if not ok then return end
      actions.resolve(owner, local_path, "working", function(res)
        if res.code ~= 0 then
          error_ui.show(res, "Resolve failed")
          return
        end
        vim.notify("Resolved " .. e.path, vim.log.levels.INFO, { title = "opensvn" })
        refresh(ctx)
      end)
    end)
  end, "Mark conflict resolved")
  map("L", function()
    require("svn.ui.log").open(ctx.session, { scope = "wc" })
  end, "Log")
  map("B", function() require("svn.ui.repo").open { session = ctx.session } end, "Repository browser")
  map("P", function() ascend_wc(ctx) end, "Parent working copy")
  map("W", function() require("svn.ui.switch").prompt(ctx.session) end, "Switch branch (svn switch)")
  map("?", function() help.open "workbench" end, "Help")
  map("q", function() close_workbench(ctx) end, "Close")
  map("<CR>", function()
    local item = current_item(ctx)
    if not item then return end
    if item.kind == "nested" then
      local target = item.nested.wcroot or (ctx.session.root .. "/" .. item.nested.path)
      target = vim.uv.fs_realpath(target) or target
      local stat = vim.uv.fs_stat(target)
      if stat and stat.type == "directory" then
        switch_to_path(ctx, target)
      else
        layout.open_in_previous_tab(target)
      end
      return
    end
    if item.kind == "prop" then
      open_properties(ctx, item.entry)
      return
    end
    if item.kind ~= "entry" then return end
    local e = item.entry
    if e.item == "conflicted" or e.tree_conflicted then
      local owner = e.owner or ctx.session
      local local_entry = vim.tbl_extend("force", e, { path = e.local_path or e.path })
      require("svn.ui.conflict").open(owner, local_entry, function() refresh(ctx) end)
      return
    end
    layout.open_in_previous_tab(e.abs_path or ((e.owner or ctx.session).root .. "/" .. (e.local_path or e.path)))
  end, "Open file / switch working copy")
  map("za", function() toggle_fold(ctx, "toggle") end, "Toggle fold")
  map("zc", function() toggle_fold(ctx, "close") end, "Fold section")
  map("zo", function() toggle_fold(ctx, "open") end, "Unfold section")
  map("zM", function()
    for _, s in ipairs(SECTIONS) do ctx.state.collapsed[s.key] = true end
    render_list(ctx)
  end, "Fold all")
  map("zR", function()
    ctx.state.collapsed = {}
    render_list(ctx)
  end, "Unfold all")
end

local function setup_autocmds(ctx)
  ctx.augroup = vim.api.nvim_create_augroup("svn-workbench-" .. ctx.list_buf, { clear = true })
  vim.api.nvim_create_autocmd("BufWritePost", {
    group = ctx.augroup,
    callback = function(args)
      if not config.get().status.refresh_on_write then return end
      local name = vim.api.nvim_buf_get_name(args.buf)
      if name:sub(1, #ctx.session.root) ~= ctx.session.root then return end
      if ctx.refresh_timer then
        pcall(vim.uv.timer_stop, ctx.refresh_timer)
      end
      ctx.refresh_timer = vim.defer_fn(function()
        if layout.valid(VIEW) then refresh(ctx) end
      end, config.get().status.debounce_ms)
    end,
  })
  vim.api.nvim_create_autocmd("VimResized", {
    group = ctx.augroup,
    callback = function()
      if layout.valid(VIEW) then render_list(ctx) end
    end,
  })
  vim.api.nvim_create_autocmd("WinResized", {
    group = ctx.augroup,
    callback = function()
      if not layout.valid(VIEW) then return end
      if not vim.api.nvim_win_is_valid(ctx.list_win) then return end
      if vim.api.nvim_win_get_width(ctx.list_win) ~= ctx.list_width then render_list(ctx) end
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

function M.open()
  require("svn").ensure_setup()
  local path = vim.uv.cwd()
  local name = vim.api.nvim_buf_get_name(0)
  if name ~= "" and not name:match "^opensvn://" and vim.fn.filereadable(name) == 1 then
    path = name
  end
  session_mod.open(path, function(err, sess)
    if err then
      error_ui.show(err, "Not an svn working copy")
      return
    end
    M.open_session(sess)
  end)
end

function M.open_session(sess)
  local view = layout.valid(VIEW)
  if view and view.ctx then
    local current = view.ctx.session and vim.uv.fs_realpath(view.ctx.session.root)
    local target = vim.uv.fs_realpath(sess.root)
    if current == target then
      vim.api.nvim_set_current_tabpage(view.tab)
      refresh(view.ctx)
      return
    end
    close_workbench(view.ctx)
  end
  local created_view
  created_view = layout.open_tab(VIEW, function(v)
    local list_buf = render.scratch("workbench-list", { filetype = "svnworkbench" })
    local diff_buf = render.scratch("workbench-diff", { readonly = true, filetype = "svndiff", syntax = "diff" })
    local list_win = vim.api.nvim_get_current_win()
    vim.api.nvim_win_set_buf(list_win, list_buf)
    render.set_win_opts(list_win)
    local mode = layout.split_mode()
    if mode == "horizontal" then
      vim.cmd "vsplit"
    else
      vim.cmd "split"
    end
    local diff_win = vim.api.nvim_get_current_win()
    vim.api.nvim_win_set_buf(diff_win, diff_buf)
    render.set_win_opts(diff_win)
    if mode == "horizontal" then
      local width = math.max(20, math.floor(vim.o.columns * config.get().ui.sidebar_ratio))
      vim.api.nvim_win_set_width(list_win, width)
    else
      vim.api.nvim_win_set_height(list_win, math.max(8, math.floor(vim.o.lines / 2)))
    end
    vim.api.nvim_set_current_win(list_win)
    local ctx = {
      session = sess,
      list_buf = list_buf,
      diff_buf = diff_buf,
      list_win = list_win,
      diff_win = diff_win,
      state = { selected = {}, collapsed = {} },
      line_items = {},
      entries = {},
      extra_sessions = {},
      nested = {},
    }
    v.ctx = ctx
    if config.get().keymaps.workbench then setup_keymaps(ctx) end
    setup_autocmds(ctx)
    ctx.unsubscribe = sess:subscribe(function(event)
      if not layout.valid(VIEW) then return end
      if event == "busy" or event == "remote" then update_winbar(ctx) end
    end)
    vim.api.nvim_create_autocmd({ "CursorMoved", "CursorMovedI" }, {
      group = ctx.augroup,
      buffer = list_buf,
      callback = function() preview_current(ctx) end,
    })
    update_winbar(ctx)
  end)
  refresh(created_view.ctx)
end

function M.refresh_if_open()
  local view = layout.valid(VIEW)
  if view and view.ctx then refresh(view.ctx) end
end

return M
