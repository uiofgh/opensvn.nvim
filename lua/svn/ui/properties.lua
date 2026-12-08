local render = require "svn.ui.render"
local layout = require "svn.ui.layout"
local dialog = require "svn.ui.dialog"
local help = require "svn.ui.help"
local error_ui = require "svn.ui.error"
local actions = require "svn.actions"

local M = {}

local VIEW = "properties"

local function refresh_workbench()
  pcall(function() require("svn.ui.workbench").refresh_if_open() end)
end

local function split_value(value)
  local lines = vim.split(value or "", "\n", { plain = true })
  if #lines == 0 then lines = { "" } end
  return lines
end

local function set_value_lines(ctx, lines)
  vim.bo[ctx.value_buf].readonly = false
  vim.bo[ctx.value_buf].modifiable = true
  vim.api.nvim_buf_set_lines(ctx.value_buf, 0, -1, false, lines)
  vim.bo[ctx.value_buf].modified = false
end

local function make_readonly(ctx)
  vim.bo[ctx.value_buf].modifiable = false
  vim.bo[ctx.value_buf].readonly = true
end

local function make_editable(ctx)
  vim.bo[ctx.value_buf].readonly = false
  vim.bo[ctx.value_buf].modifiable = true
end

local function prop_by_name(ctx, name)
  for _, p in ipairs(ctx.props) do
    if p.name == name then return p end
  end
  return nil
end

local function current_prop(ctx)
  if not vim.api.nvim_win_is_valid(ctx.list_win) then return nil end
  local row = vim.api.nvim_win_get_cursor(ctx.list_win)[1]
  local item = ctx.line_items[row]
  return item and item.prop or nil
end

local function show_selected(ctx)
  local p = current_prop(ctx)
  ctx.selected = p and p.name or nil
  if p then
    set_value_lines(ctx, split_value(p.value))
    make_readonly(ctx)
    render.winbar(ctx.value_win, ("value · %s · e edit · ? help"):format(p.name))
  else
    set_value_lines(ctx, { "No properties. Press a to add one." })
    make_readonly(ctx)
    render.winbar(ctx.value_win, "value · ? help")
  end
end

local function render_view(ctx)
  if not vim.api.nvim_buf_is_valid(ctx.list_buf) then return end
  local width = vim.api.nvim_win_get_width(ctx.list_win)
  local root = vim.fn.fnamemodify(ctx.session.root, ":~")
  local lines, items = {}, {}
  table.insert(lines, render.truncate_middle(("Properties · %s  ·  %s"):format(ctx.display or ctx.path, root), width))
  if #ctx.props == 0 then
    table.insert(lines, "(no properties · a to add)")
  else
    for _, p in ipairs(ctx.props) do
      local first = vim.split(p.value or "", "\n", { plain = true })[1] or ""
      table.insert(lines, render.truncate_middle(("%s  %s"):format(p.name, first), width))
      items[#lines] = { prop = p }
    end
  end
  ctx.line_items = items
  render.set_buffer(ctx.list_buf, { lines = lines })
  local height = math.max(4, math.min(#lines + 1, 12))
  pcall(vim.api.nvim_win_set_height, ctx.list_win, height)
  local target
  for i, item in pairs(items) do
    if item.prop.name == ctx.selected then
      target = i
      break
    end
  end
  if not target then
    for i = 1, #lines do
      if items[i] then
        target = i
        break
      end
    end
  end
  if target then pcall(vim.api.nvim_win_set_cursor, ctx.list_win, { target, 0 }) end
  show_selected(ctx)
end

local function reload(ctx, keep, cb)
  actions.prop_list(ctx.session, ctx.path, function(res, props)
    if res.code ~= 0 or not props then
      error_ui.show(res, "Unable to read properties")
      if cb then cb(false) end
      return
    end
    ctx.props = props
    if keep and not prop_by_name(ctx, keep) then keep = nil end
    ctx.selected = keep
    render_view(ctx)
    if cb then cb(true) end
  end)
end

local function finish_edit_mode(ctx)
  ctx.editing = false
  ctx.edit_name = nil
  ctx.edit_new = false
  make_readonly(ctx)
  show_selected(ctx)
end

local function start_edit(ctx, name, is_new)
  if ctx.editing then
    vim.notify("Finish (C-s) or cancel (q) the current edit first", vim.log.levels.WARN, { title = "opensvn" })
    return
  end
  local p = prop_by_name(ctx, name)
  if not is_new and not p then return end
  ctx.editing = true
  ctx.edit_name = name
  ctx.edit_new = is_new
  make_editable(ctx)
  set_value_lines(ctx, split_value(is_new and "" or p.value))
  render.winbar(ctx.value_win, ("editing %s · <C-s> apply · q cancel"):format(name))
  vim.api.nvim_set_current_win(ctx.value_win)
end

local function apply_edit(ctx)
  if not ctx.editing then return end
  local name = ctx.edit_name
  local value = table.concat(vim.api.nvim_buf_get_lines(ctx.value_buf, 0, -1, false), "\n")
  actions.prop_set(ctx.session, ctx.path, name, value, function(res)
    if res.code ~= 0 then
      error_ui.show(res, "svn propset failed")
      return
    end
    finish_edit_mode(ctx)
    reload(ctx, name)
    refresh_workbench()
    vim.notify(("Property set: %s"):format(name), vim.log.levels.INFO, { title = "opensvn" })
  end)
end

local function cancel_edit(ctx)
  if not ctx.editing then return end
  local function done()
    finish_edit_mode(ctx)
  end
  if vim.bo[ctx.value_buf].modified then
    dialog.confirm(("Discard changes to %s?"):format(ctx.edit_name), "The property keeps its previous value.", "Discard", function(ok)
      if ok then done() end
    end)
  else
    done()
  end
end

local function delete_current(ctx)
  if ctx.editing then
    vim.notify("Cancel the current edit first (q)", vim.log.levels.WARN, { title = "opensvn" })
    return
  end
  local p = current_prop(ctx)
  if not p then return end
  dialog.confirm(("Delete property %s?"):format(p.name), ctx.display or ctx.path, "Delete", function(ok)
    if not ok then return end
    actions.prop_delete(ctx.session, ctx.path, p.name, function(res)
      if res.code ~= 0 then
        error_ui.show(res, "svn propdel failed")
        return
      end
      reload(ctx, nil)
      refresh_workbench()
      vim.notify(("Property deleted: %s"):format(p.name), vim.log.levels.INFO, { title = "opensvn" })
    end)
  end)
end

local function add_property(ctx)
  if ctx.editing then
    vim.notify("Cancel the current edit first (q)", vim.log.levels.WARN, { title = "opensvn" })
    return
  end
  vim.ui.input({ prompt = "Add property name: " }, function(input)
    if input == nil then return end
    local name = vim.trim(input)
    if name == "" then return end
    if prop_by_name(ctx, name) then
      vim.notify("Property exists; edit it instead: " .. name, vim.log.levels.WARN, { title = "opensvn" })
      return
    end
    start_edit(ctx, name, true)
  end)
end

local function close_view(ctx)
  if ctx.editing and vim.bo[ctx.value_buf].modified then
    dialog.confirm("Discard the property edit?", "The property keeps its previous value.", "Discard & close", function(ok)
      if ok then layout.close_view(VIEW) end
    end)
    return
  end
  layout.close_view(VIEW)
end

local function setup_keymaps(ctx)
  local function map(buf, lhs, fn, desc)
    vim.keymap.set("n", lhs, fn, { buffer = buf, silent = true, nowait = true, desc = desc })
  end
  map(ctx.list_buf, "<CR>", function()
    local p = current_prop(ctx)
    if p then start_edit(ctx, p.name, false) end
  end, "Edit property")
  map(ctx.list_buf, "e", function()
    local p = current_prop(ctx)
    if p then start_edit(ctx, p.name, false) end
  end, "Edit property")
  map(ctx.list_buf, "a", function() add_property(ctx) end, "Add property")
  map(ctx.list_buf, "x", function() delete_current(ctx) end, "Delete property")
  map(ctx.list_buf, "r", function() reload(ctx, ctx.selected) end, "Reload")
  map(ctx.list_buf, "q", function() close_view(ctx) end, "Close")
  map(ctx.list_buf, "?", function() help.open "properties" end, "Help")
  map(ctx.list_buf, "<Tab>", function() layout.focus_cycle({ ctx.list_win, ctx.value_win }) end, "Cycle panes")
  map(ctx.list_buf, "<S-Tab>", function() layout.focus_reverse_cycle({ ctx.list_win, ctx.value_win }) end, "Cycle panes")
  map(ctx.value_buf, "<C-s>", function() apply_edit(ctx) end, "Apply property")
  map(ctx.value_buf, "q", function()
    if ctx.editing then
      cancel_edit(ctx)
    else
      close_view(ctx)
    end
  end, "Cancel / close")
  map(ctx.value_buf, "<Esc>", function()
    if ctx.editing then cancel_edit(ctx) end
  end, "Cancel edit")
  map(ctx.value_buf, "e", function()
    local p = current_prop(ctx)
    if p and not ctx.editing then start_edit(ctx, p.name, false) end
  end, "Edit property")
  map(ctx.value_buf, "?", function() help.open "properties" end, "Help")
  map(ctx.value_buf, "<Tab>", function() layout.focus_cycle({ ctx.list_win, ctx.value_win }) end, "Cycle panes")
  map(ctx.value_buf, "<S-Tab>", function() layout.focus_reverse_cycle({ ctx.list_win, ctx.value_win }) end, "Cycle panes")
end

local function setup_autocmds(ctx)
  ctx.augroup = vim.api.nvim_create_augroup("svn-properties-" .. ctx.list_buf, { clear = true })
  vim.api.nvim_create_autocmd("CursorMoved", {
    group = ctx.augroup,
    buffer = ctx.list_buf,
    callback = function()
      if not ctx.editing then show_selected(ctx) end
    end,
  })
  vim.api.nvim_create_autocmd("BufWipeout", {
    group = ctx.augroup,
    buffer = ctx.list_buf,
    callback = function()
      pcall(vim.api.nvim_del_augroup_by_id, ctx.augroup)
    end,
  })
end

---Open the property view for a path relative to the owning session.
---@param session table
---@param path string WC-relative path ("." for the root)
---@param display string|nil path to show in the header
function M.open(session, path, display)
  require("svn").ensure_setup()
  if layout.valid(VIEW) then layout.close_view(VIEW) end
  local ctx = {
    session = session,
    path = path,
    display = display or path,
    props = {},
    line_items = {},
  }
  layout.open_tab(VIEW, function(v)
    local list_buf = render.scratch("props-list", { filetype = "svnprops" })
    local list_win = vim.api.nvim_get_current_win()
    vim.api.nvim_win_set_buf(list_win, list_buf)
    render.set_win_opts(list_win)
    vim.cmd "belowright split"
    local value_win = vim.api.nvim_get_current_win()
    local value_buf = render.scratch("props-value", { readonly = true, filetype = "svnpropsvalue" })
    vim.api.nvim_win_set_buf(value_win, value_buf)
    render.set_win_opts(value_win)
    vim.api.nvim_set_option_value("wrap", true, { win = value_win })
    vim.api.nvim_set_option_value("cursorline", false, { win = value_win })
    ctx.list_buf, ctx.list_win = list_buf, list_win
    ctx.value_buf, ctx.value_win = value_buf, value_win
    setup_keymaps(ctx)
    setup_autocmds(ctx)
    render.winbar(list_win, "SVN properties · ? help")
    vim.api.nvim_set_current_win(list_win)
    v.ctx = ctx
  end)
  local view = layout.valid(VIEW)
  if view and view.ctx then reload(view.ctx, nil) end
end

return M
