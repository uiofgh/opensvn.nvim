local M = {}

local state = {
  previous_tab = nil,
  views = {},
}

function M.open_tab(name, opener)
  local existing = state.views[name]
  if existing and vim.api.nvim_tabpage_is_valid(existing.tab) then
    vim.api.nvim_set_current_tabpage(existing.tab)
    return existing, false
  end
  state.previous_tab = vim.api.nvim_get_current_tabpage()
  vim.cmd "tabnew"
  local tab = vim.api.nvim_get_current_tabpage()
  local view = { tab = tab }
  state.views[name] = view
  opener(view)
  return view, true
end

function M.close_view(name)
  local view = state.views[name]
  if not view or not vim.api.nvim_tabpage_is_valid(view.tab) then
    state.views[name] = nil
    return
  end
  local prev = state.previous_tab
  state.views[name] = nil
  local wins = vim.api.nvim_tabpage_list_wins(view.tab)
  if #wins > 0 then
    vim.api.nvim_set_current_tabpage(view.tab)
    vim.cmd "tabclose"
  end
  if prev and vim.api.nvim_tabpage_is_valid(prev) then
    vim.api.nvim_set_current_tabpage(prev)
  end
end

function M.valid(name)
  local view = state.views[name]
  if view and vim.api.nvim_tabpage_is_valid(view.tab) then return view end
  return nil
end

function M.previous_tab()
  return state.previous_tab
end

function M.split_mode()
  local cfg = require("svn.config").get()
  return vim.o.columns >= cfg.ui.min_split_width and "horizontal" or "vertical"
end

function M.log_split_mode()
  local cfg = require("svn.config").get()
  return vim.o.columns >= cfg.ui.min_log_split_width and "wide" or "narrow"
end

function M.focus_cycle(wins)
  local valid = {}
  for _, w in ipairs(wins) do
    if vim.api.nvim_win_is_valid(w) then table.insert(valid, w) end
  end
  if #valid == 0 then return end
  local cur = vim.api.nvim_get_current_win()
  local idx = 0
  for i, w in ipairs(valid) do
    if w == cur then idx = i end
  end
  local nxt = (idx % #valid) + 1
  vim.api.nvim_set_current_win(valid[nxt])
end

function M.focus_reverse_cycle(wins)
  local valid = {}
  for _, w in ipairs(wins) do
    if vim.api.nvim_win_is_valid(w) then table.insert(valid, w) end
  end
  if #valid == 0 then return end
  local cur = vim.api.nvim_get_current_win()
  local idx = 1
  for i, w in ipairs(valid) do
    if w == cur then idx = i end
  end
  local prv = idx - 1
  if prv < 1 then prv = #valid end
  vim.api.nvim_set_current_win(valid[prv])
end

function M.open_in_previous_tab(path)
  local prev = state.previous_tab
  if prev and vim.api.nvim_tabpage_is_valid(prev) then
    vim.api.nvim_set_current_tabpage(prev)
  else
    vim.cmd "tabnew"
  end
  vim.cmd.edit(vim.fn.fnameescape(path))
end

return M
