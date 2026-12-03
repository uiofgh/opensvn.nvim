local layout = require "svn.ui.layout"
local render = require "svn.ui.render"
local dialog = require "svn.ui.dialog"
local help = require "svn.ui.help"
local error_ui = require "svn.ui.error"
local actions = require "svn.actions"

local M = {}

local VIEW = "conflict"

function M.find_artifacts(path)
  local art = { revisions = {} }
  if vim.uv.fs_stat(path .. ".mine") then art.mine = path .. ".mine" end
  local revs = {}
  for _, f in ipairs(vim.fn.glob(path .. ".r*", false, true)) do
    local n = tonumber(f:match "%.r(%d+)$")
    if n then table.insert(revs, { rev = n, path = f }) end
  end
  table.sort(revs, function(a, b) return a.rev < b.rev end)
  art.revisions = revs
  if #revs >= 1 then art.base = revs[1].path end
  if #revs >= 2 then art.theirs = revs[#revs].path end
  return art
end

local function notify(msg, level)
  vim.notify(msg, level or vim.log.levels.INFO, { title = "opensvn" })
end

local function load_ref_buffer(file)
  if not file then return nil end
  local buf = vim.fn.bufadd(file)
  vim.fn.bufload(buf)
  vim.bo[buf].swapfile = false
  vim.bo[buf].modifiable = false
  vim.bo[buf].readonly = true
  return buf
end

local function open_merge(session, entry, art, on_done)
  local path = session.root .. "/" .. entry.path
  local refs = {}
  layout.open_tab(VIEW, function(v)
    vim.cmd.edit(vim.fn.fnameescape(path))
    local merged_buf = vim.api.nvim_get_current_buf()
    local merged_win = vim.api.nvim_get_current_win()
    vim.cmd "topleft split"
    local top_win = vim.api.nvim_get_current_win()
    local wins = {}
    local function load_ref(win, file, label)
      local buf = load_ref_buffer(file)
      if buf then vim.api.nvim_win_set_buf(win, buf) end
      render.set_win_opts(win)
      render.winbar(win, label)
      vim.api.nvim_win_call(win, function() vim.cmd "diffthis" end)
      if buf then table.insert(refs, buf) end
      table.insert(wins, win)
    end
    local mine_label = "LOCAL · .mine"
    local base_label = art.base and ("BASE · " .. vim.fn.fnamemodify(art.base, ":t")) or "BASE"
    local theirs_label = art.theirs and ("REMOTE · " .. vim.fn.fnamemodify(art.theirs, ":t")) or "REMOTE"
    load_ref(top_win, art.mine, mine_label)
    vim.cmd "vsplit"
    local base_win = vim.api.nvim_get_current_win()
    load_ref(base_win, art.base, base_label)
    vim.cmd "vsplit"
    local theirs_win = vim.api.nvim_get_current_win()
    load_ref(theirs_win, art.theirs, theirs_label)
    vim.api.nvim_win_set_height(top_win, math.max(8, math.floor(vim.o.lines * 0.4)))
    render.set_win_opts(merged_win)
    vim.api.nvim_set_option_value("number", true, { win = merged_win })
    vim.api.nvim_set_option_value("wrap", true, { win = merged_win })
    render.winbar(merged_win, "MERGED · " .. entry.path .. " · <C-s> save · s resolve · 1/2/3 accept · ? help")
    vim.api.nvim_win_call(merged_win, function()
      vim.fn.matchadd("SvnConflictMarker", [[\v^[<>=]{7}.*]])
      vim.fn.search("^<<<<<<<", "W")
    end)
    vim.api.nvim_set_current_win(merged_win)

    local closing = false
    local function finish(resolved, reload)
      if closing then return end
      closing = true
      if reload and vim.api.nvim_buf_is_valid(merged_buf) then
        pcall(vim.api.nvim_buf_call, merged_buf, function() vim.cmd "edit!" end)
      end
      layout.close_view(VIEW)
      for _, b in ipairs(refs) do
        if vim.api.nvim_buf_is_valid(b) then pcall(vim.api.nvim_buf_delete, b, { force = true }) end
      end
      if resolved and on_done then on_done() end
    end

    local function close_prompt()
      if vim.bo[merged_buf].modified then
        dialog.confirm("Discard unsaved merge edits?", entry.path, "Discard & close", function(ok)
          if ok then finish(false, false) end
        end)
      else
        finish(false, false)
      end
    end

    local function save()
      local ok, err = pcall(vim.api.nvim_buf_call, merged_buf, function() vim.cmd "noautocmd write" end)
      if not ok then
        notify("Save failed: " .. tostring(err), vim.log.levels.ERROR)
        return false
      end
      notify "Merged file saved"
      return true
    end

    local function resolve(accept, label, need_save)
      dialog.confirm(("Resolve %s with %s?"):format(entry.path, label), "Conflict artifacts will be removed.", ("Resolve with " .. label), function(ok)
        if not ok then return end
        if need_save and vim.bo[merged_buf].modified then
          if not save() then return end
        end
        actions.resolve(session, entry.path, accept, function(res)
          if res.code ~= 0 then
            error_ui.show(res, "Resolve failed")
            return
          end
          notify("Resolved " .. entry.path)
          finish(true, accept ~= "working")
        end)
      end)
    end

    local function map(buf, lhs, fn, desc)
      vim.keymap.set("n", lhs, fn, { buffer = buf, silent = true, nowait = true, desc = desc })
    end
    for _, b in ipairs(refs) do
      map(b, "q", close_prompt, "Close merge view")
      map(b, "?", function() help.open "conflict" end, "Help")
    end
    map(merged_buf, "<C-s>", save, "Save merged file")
    map(merged_buf, "s", function() resolve("working", "working copy", true) end, "Save & resolve (accept working)")
    map(merged_buf, "1", function() resolve("mine-full", "mine-full (LOCAL)", false) end, "Accept mine-full")
    map(merged_buf, "2", function() resolve("base", "base (BASE)", false) end, "Accept base")
    map(merged_buf, "3", function() resolve("theirs-full", "theirs-full (REMOTE)", false) end, "Accept theirs-full")
    map(merged_buf, "]x", function() vim.fn.search("^<<<<<<<\\|^>>>>>>>", "W") end, "Next conflict marker")
    map(merged_buf, "[x", function() vim.fn.search("^<<<<<<<\\|^>>>>>>>", "b") end, "Previous conflict marker")
    map(merged_buf, "q", close_prompt, "Close merge view")
    map(merged_buf, "?", function() help.open "conflict" end, "Help")
    v.ctx = { merged_buf = merged_buf, merged_win = merged_win }
  end)
end

function M.open(session, entry, on_done)
  local path = session.root .. "/" .. entry.path
  local art = M.find_artifacts(path)
  if not art.mine and #art.revisions == 0 then
    if entry.tree_conflicted then
      if vim.uv.fs_stat(path) then
        layout.open_in_previous_tab(path)
        notify(("Tree conflict · %s · resolve manually, then press s in the workbench"):format(entry.path), vim.log.levels.WARN)
      else
        notify(("Tree conflict · %s · press s in the workbench to mark resolved (accept working)"):format(entry.path), vim.log.levels.WARN)
      end
    else
      notify(("No conflict artifacts found for %s (binary conflict?). Use :SvnResolve or resolve in a terminal."):format(entry.path), vim.log.levels.WARN)
    end
    return
  end
  open_merge(session, entry, art, on_done)
end

return M
