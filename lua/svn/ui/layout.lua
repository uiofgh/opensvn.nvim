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

local function is_view_buffer(buf)
  return vim.api.nvim_buf_get_name(buf):match "^opensvn://" ~= nil
end

---Close opensvn view tabs/windows restored from a Neovim session.
---sessions (mksession) have no per-window exclusion, so drop the scratch
---views after the session loads instead of restoring stale workbench panes.
function M.clear_restored_views()
  for _, tab in ipairs(vim.api.nvim_list_tabpages()) do
    if vim.api.nvim_tabpage_is_valid(tab) then
      local wins = vim.api.nvim_tabpage_list_wins(tab)
      local scratch = {}
      for _, win in ipairs(wins) do
        if is_view_buffer(vim.api.nvim_win_get_buf(win)) then table.insert(scratch, win) end
      end
      if #scratch > 0 then
        if #scratch == #wins then
          if #vim.api.nvim_list_tabpages() > 1 then
            if tab == vim.api.nvim_get_current_tabpage() then vim.cmd "tabnext" end
            pcall(vim.api.nvim_tabpage_close, tab, true)
          else
            local keep = scratch[1]
            vim.api.nvim_win_set_buf(keep, vim.api.nvim_create_buf(true, false))
            for i = 2, #scratch do pcall(vim.api.nvim_win_close, scratch[i], true) end
          end
        else
          for _, win in ipairs(scratch) do
            if #wins > 1 then pcall(vim.api.nvim_win_close, win, true) end
          end
        end
      end
    end
  end
  for _, buf in ipairs(vim.api.nvim_list_bufs()) do
    if vim.api.nvim_buf_is_valid(buf) and is_view_buffer(buf) then
      pcall(vim.api.nvim_buf_delete, buf, { force = true })
    end
  end
end

function M.install_session_cleanup()
  local group = vim.api.nvim_create_augroup("svn-session-cleanup", { clear = true })
  vim.api.nvim_create_autocmd("SessionLoadPost", {
    group = group,
    callback = function() M.clear_restored_views() end,
  })
end

return M
