local render = require "svn.ui.render"
local layout = require "svn.ui.layout"
local dialog = require "svn.ui.dialog"
local help = require "svn.ui.help"
local error_ui = require "svn.ui.error"
local actions = require "svn.actions"
local messages = require "svn.messages"
local config = require "svn.config"

local M = {}

local VIEW = "commit"

function M.manifest_lines(entries)
  local ordered = vim.deepcopy(entries)
  table.sort(ordered, function(a, b) return a.path < b.path end)
  local lines = { ("Commit %d file(s)"):format(#ordered), "" }
  for _, e in ipairs(ordered) do
    table.insert(lines, ("%s  %s"):format(e.letter or "M", e.path))
  end
  return lines
end

function M.group_manifest_lines(groups)
  local total = 0
  for _, g in ipairs(groups) do total = total + #g.paths end
  local lines = { ("Commit %d file(s) · %d working copy(ies)"):format(total, #groups), "" }
  for _, g in ipairs(groups) do
    table.insert(lines, vim.fn.fnamemodify(g.session.root, ":~"))
    local entries = vim.deepcopy(g.entries)
    table.sort(entries, function(a, b) return a.path < b.path end)
    for _, e in ipairs(entries) do
      table.insert(lines, ("  %s  %s"):format(e.letter or "M", e.path))
    end
    table.insert(lines, "")
  end
  return lines
end

function M.normalize_message(lines)
  local out = {}
  for _, l in ipairs(lines) do
    table.insert(out, (l:gsub("%s+$", "")))
  end
  while #out > 0 and out[#out] == "" do table.remove(out) end
  return table.concat(out, "\n")
end

local LABEL_WIDTH = 80

function M.history_items(revs)
  local seen = {}
  local out = {}
  for _, rev in ipairs(revs) do
    local message = rev.message
    if message and message ~= "" and not seen[message] then
      seen[message] = true
      local author = rev.author ~= "" and rev.author or "?"
      local first = vim.split(message, "\n", { plain = true })[1] or message
      local prefix = ("r%d %s · "):format(tonumber(rev.revision) or 0, author)
      local width = math.max(1, LABEL_WIDTH - vim.fn.strdisplaywidth(prefix))
      table.insert(out, { label = prefix .. render.truncate_middle(first, width), message = message })
    end
  end
  return out
end

local function message_key(message)
  return M.normalize_message(vim.split(message or "", "\n", { plain = true }))
end

function M.merge_history(revs, local_messages)
  local items = M.history_items(revs or {})
  local seen = {}
  for _, item in ipairs(items) do seen[message_key(item.message)] = true end
  for _, message in ipairs(local_messages or {}) do
    local key = message_key(message)
    if key ~= "" and not seen[key] then
      seen[key] = true
      local first = vim.split(message, "\n", { plain = true })[1] or message
      local prefix = "local · "
      local width = math.max(1, LABEL_WIDTH - vim.fn.strdisplaywidth(prefix))
      table.insert(items, { label = prefix .. render.truncate_middle(first, width), message = message })
    end
  end
  return items
end

local function message_lines(buf)
  return vim.api.nvim_buf_get_lines(buf, 0, -1, false)
end

local function ensure_entries(session, paths, entries)
  if entries and #entries > 0 then return entries end
  local map = {}
  for _, e in ipairs(session.entries) do map[e.path] = e end
  local out = {}
  for _, p in ipairs(paths) do
    table.insert(out, map[p] or { path = p, letter = "M" })
  end
  return out
end

function M.open(session, paths, entries, on_done)
  M.open_groups({ { session = session, paths = paths, entries = entries } }, on_done)
end

function M.open_groups(groups, on_done)
  if layout.valid(VIEW) then
    vim.api.nvim_set_current_tabpage(layout.valid(VIEW).tab)
    vim.notify("A commit is already open", vim.log.levels.WARN, { title = "opensvn" })
    return
  end
  local active = {}
  local total = 0
  for _, g in ipairs(groups) do
    if g.paths and #g.paths > 0 then
      g.entries = ensure_entries(g.session, g.paths, g.entries)
      table.insert(active, g)
      total = total + #g.paths
    end
  end
  if #active == 0 then return end
  local manifest_lines = M.group_manifest_lines(active)
  layout.open_tab(VIEW, function(v)
    local manifest_buf = render.scratch("commit-manifest", { readonly = true, filetype = "svncommitmanifest" })
    render.set_buffer(manifest_buf, render.build_lines(manifest_lines))
    local manifest_win = vim.api.nvim_get_current_win()
    vim.api.nvim_win_set_buf(manifest_win, manifest_buf)
    render.set_win_opts(manifest_win)
    vim.cmd "belowright split"
    local msg_win = vim.api.nvim_get_current_win()
    local msg_buf = render.scratch("commit-message", { filetype = "svncommit" })
    vim.api.nvim_win_set_buf(msg_win, msg_buf)
    render.set_win_opts(msg_win)
    vim.api.nvim_win_set_height(manifest_win, math.min(#manifest_lines, 12))
    vim.api.nvim_set_current_win(msg_win)
    vim.api.nvim_set_option_value("wrap", true, { win = msg_win })
    vim.api.nvim_set_option_value("cursorline", false, { win = msg_win })
    v.winbar = "SVN commit · <C-s> submit · q cancel · gh history · ? help"
    render.winbar(msg_win, v.winbar)

    local placeholder_ns = vim.api.nvim_create_namespace("svn-commit-placeholder-" .. msg_buf)
    local function refresh_placeholder()
      vim.api.nvim_buf_clear_namespace(msg_buf, placeholder_ns, 0, -1)
      local lines = message_lines(msg_buf)
      if #lines == 1 and lines[1] == "" then
        vim.api.nvim_buf_set_extmark(msg_buf, placeholder_ns, 0, 0, {
          virt_text = { { "Write commit message · <C-s> commit · q cancel · gh history", "Comment" } },
          virt_text_pos = "eol",
        })
      end
    end
    refresh_placeholder()
    vim.api.nvim_create_autocmd({ "TextChanged", "TextChangedI" }, {
      buffer = msg_buf,
      callback = refresh_placeholder,
    })

    local submitting = false
    local committed = 0
    local revisions = {}
    local function warn(msg)
      vim.notify(msg, vim.log.levels.WARN, { title = "opensvn" })
    end
    local function cancel()
      local msg = M.normalize_message(message_lines(msg_buf))
      if msg == "" then
        layout.close_view(VIEW)
        return
      end
      dialog.confirm("Discard this commit message?", "The working copy will not be committed.", "Discard & close", function(ok)
        if ok then layout.close_view(VIEW) end
      end)
    end
    local function submit()
      if submitting then
        warn "Commit already in progress"
        return
      end
      local msg = M.normalize_message(message_lines(msg_buf))
      if msg == "" then
        warn "Commit message is required"
        vim.api.nvim_set_current_win(msg_win)
        return
      end
      submitting = true
      local function step()
        local g = active[committed + 1]
        if not g then
          submitting = false
          messages.add(msg)
          local revs = table.concat(revisions, ", ")
          vim.notify(("Committed %d file(s)%s"):format(total, revs ~= "" and (" · " .. revs) or ""), vim.log.levels.INFO, { title = "opensvn" })
          layout.close_view(VIEW)
          if on_done then on_done() end
          return
        end
        render.winbar(msg_win, ("SVN commit · committing %d/%d…"):format(committed + 1, #active))
        actions.commit(g.session, g.paths, msg, function(res)
          if res.code ~= 0 then
            submitting = false
            render.winbar(msg_win, v.winbar .. " · failed")
            local err = (res.stderr or "") .. (res.stdout or "")
            local hint = "Commit failed. See details; retry after fixing the cause."
            if err:find("E155011", 1, true) or err:find("E160028", 1, true) or err:find("out of date", 1, true) then
              hint = "Working copy is out of date. Update (u), then retry this commit."
            elseif err:find("E170001", 1, true) or err:find("authorization", 1, true) or err:find("认证", 1, true) then
              hint = "Authentication failed. Run an svn command in a terminal once to cache credentials."
            end
            error_ui.show(res, hint)
            return
          end
          committed = committed + 1
          if res.revision then table.insert(revisions, "r" .. res.revision) end
          step()
        end)
      end
      step()
    end
    local fetching = false
    local function run_insert(found)
      local apply = function()
        vim.api.nvim_buf_set_lines(msg_buf, 0, -1, false, vim.split(found, "\n", { plain = true }))
      end
      if M.normalize_message(message_lines(msg_buf)) == "" then
        apply()
      else
        dialog.confirm("Replace the current commit message?", "The existing text will be overwritten.", "Replace message", function(ok)
          if ok and vim.api.nvim_buf_is_valid(msg_buf) then apply() end
        end)
      end
    end
    local function show_picker(items, title)
      if #items == 0 then
        warn "No recent messages"
        return
      end
      require("svn.ui.picker").open(items, { title = title }, function(_, item)
        if not vim.api.nvim_buf_is_valid(msg_buf) then return end
        local found = item and item.message
        if found then run_insert(found) end
      end)
    end
    local function on_log(res, revs)
      fetching = false
      if not vim.api.nvim_buf_is_valid(msg_buf) then return end
      if submitting then return end
      render.winbar(msg_win, v.winbar)
      local server_ok = res.code == 0 and revs ~= nil
      if not server_ok then
        vim.notify("Server log unavailable; showing local history", vim.log.levels.WARN, { title = "opensvn" })
      end
      local items = M.merge_history(server_ok and revs or {}, messages.list())
      show_picker(items, server_ok and "Recent commit messages" or "Recent commit messages (local)")
    end
    local function insert_history()
      if fetching then return end
      fetching = true
      render.winbar(msg_win, "SVN commit · loading recent messages…")
      local ok = pcall(actions.log_recent, active[1].session, config.get().commit.message_history_size, on_log)
      if not ok then on_log({ code = -1 }, nil) end
    end
    for _, b in ipairs { manifest_buf, msg_buf } do
      vim.keymap.set("n", "<C-s>", submit, { buffer = b, silent = true })
      vim.keymap.set("n", "q", cancel, { buffer = b, silent = true })
      vim.keymap.set("n", "gh", insert_history, { buffer = b, silent = true })
      vim.keymap.set("n", "?", function() help.open "commit" end, { buffer = b, silent = true })
    end
    vim.keymap.set("i", "<C-s>", submit, { buffer = msg_buf, silent = true })
    vim.cmd "startinsert"
    v.manifest_buf, v.msg_buf = manifest_buf, msg_buf
  end)
end

return M
