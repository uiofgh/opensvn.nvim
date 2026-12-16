if vim.g.loaded_opensvn_nvim then return end
vim.g.loaded_opensvn_nvim = 1

local function ensure()
  require("svn").ensure_setup()
end

local function notify(msg, level)
  vim.notify(msg, level or vim.log.levels.INFO, { title = "opensvn" })
end

local function current_file()
  local name = vim.api.nvim_buf_get_name(0)
  if name ~= "" and vim.fn.filereadable(name) == 1 then return name end
  return nil
end

local function current_path()
  return current_file() or vim.uv.cwd()
end

local function open_session(path, cb)
  ensure()
  require("svn.session").open(path or current_path(), function(err, sess)
    if err then
      notify("Not an svn working copy: " .. vim.trim(err.stderr or ""), vim.log.levels.ERROR)
      return
    end
    cb(sess)
  end)
end

local function rel_path(sess, p)
  local abs = vim.fn.fnamemodify(p, ":p")
  local prefix = sess.root .. "/"
  if abs:sub(1, #prefix) == prefix then return abs:sub(#prefix + 1) end
  return nil
end

local function refresh_workbench()
  pcall(function() require("svn.ui.workbench").refresh_if_open() end)
end

local function open_workbench()
  require("svn.ui.workbench").open()
end

local function resolve_log_path(raw, want_dir)
  local path = raw and vim.fn.fnamemodify(raw, ":p") or nil
  if path then
    local stat = vim.uv.fs_stat(path)
    if stat and stat.type == "directory" then return path, true end
    if want_dir then return vim.fs.dirname(path), true end
    return path, false
  end
  local file = current_file()
  if want_dir then
    return file and vim.fs.dirname(file) or vim.uv.cwd(), true
  end
  return file, false
end

local function open_log(args)
  ensure()
  local raw, repo, dir = nil, false, false
  for _, a in ipairs(args.fargs) do
    if a == "--repo" then
      repo = true
    elseif a == "--dir" then
      dir = true
    elseif a ~= "" then
      raw = a
    end
  end
  local path = resolve_log_path(raw, dir)
  if repo then
    open_session(path or vim.uv.cwd(), function(sess)
      require("svn.ui.log").open(sess, { scope = "wc" })
    end)
    return
  end
  if not path then
    open_session(vim.uv.cwd(), function(sess)
      require("svn.ui.log").open(sess, { scope = "wc" })
    end)
    return
  end
  open_session(path, function(sess)
    require("svn.ui.log").open(sess, { scope = "file", file_path = path })
  end)
end

local function open_log_dir(args)
  ensure()
  local path = resolve_log_path(args.args ~= "" and args.args or nil, true)
  path = path or vim.uv.cwd()
  open_session(path, function(sess)
    require("svn.ui.log").open(sess, { scope = "file", file_path = path })
  end)
end

local function repo(args)
  ensure()
  local arg = args and args.args and vim.trim(args.args) or ""
  if arg == "" then
    open_session(current_path(), function(sess)
      require("svn.ui.repo").open { session = sess }
    end)
    return
  end
  if arg:match "^%a[%w+.-]*://" then
    require("svn.ui.repo").open { url = arg }
    return
  end
  open_session(vim.fn.fnamemodify(arg, ":p"), function(sess)
    require("svn.ui.repo").open { session = sess }
  end)
end

local function relative_to(root, abs)
  local r = vim.uv.fs_realpath(root) or root
  local a = vim.uv.fs_realpath(abs) or abs
  if a == r then return "." end
  if a:sub(1, #r + 1) == r .. "/" then return a:sub(#r + 2) end
  return nil
end

local function properties(args)
  ensure()
  local raw = args.args ~= "" and vim.trim(args.args) or nil
  local path = raw and vim.fn.fnamemodify(raw, ":p") or current_path()
  require("svn.session").open(path, function(err, sess)
    if err then
      notify("Not an svn working copy: " .. vim.trim(err.stderr or ""), vim.log.levels.ERROR)
      return
    end
    local abs = vim.fn.fnamemodify(path, ":p")
    if abs ~= "/" then abs = abs:gsub("/+$", "") end
    local rel = relative_to(sess.root, abs)
    if not rel then
      notify("Path is outside the working copy: " .. abs, vim.log.levels.ERROR)
      return
    end
    require("svn.ui.properties").open(sess, rel, vim.fn.fnamemodify(abs, ":~"))
  end)
end

local function blame_cycle()
  local buf = vim.api.nvim_get_current_buf()
  local name = vim.api.nvim_buf_get_name(buf)
  if name == "" or name:match "^opensvn://" then
    notify("Blame needs a file buffer", vim.log.levels.WARN)
    return
  end
  require("svn.ui.blame").cycle(buf)
end

local function line_commit()
  require("svn.ui.blame").line_commit(0)
end

local function blame_prev()
  require("svn.ui.blame_prev").prev(vim.api.nvim_get_current_buf())
end

local function switch_command(args)
  local url = args and args.args and vim.trim(args.args) or ""
  open_session(current_path(), function(sess)
    local switch_ui = require "svn.ui.switch"
    if url == "" then
      switch_ui.prompt(sess)
    else
      switch_ui.request(sess, url)
    end
  end)
end

local function update()
  open_session(current_path(), function(sess)
    local config = require("svn.config")
    local output = require("svn.ui.output").open "svn update"
    require("svn.actions").update(sess, {
      accept = config.get().update.accept,
      on_output = function(data, stderr) output.append(data, stderr) end,
    }, function(res)
      if res.code ~= 0 then
        require("svn.ui.error").show(res, "Update failed. Check network/repository access or run svn update in a terminal.")
        return
      end
      sess:refresh(function()
        local conflicts = 0
        for _, e in ipairs(sess.entries) do
          if e.item == "conflicted" or e.tree_conflicted then conflicts = conflicts + 1 end
        end
        if conflicts > 0 then
          notify(("Update produced %d conflict(s). Open :Svn to resolve."):format(conflicts), vim.log.levels.WARN)
        else
          notify(("Updated · r%d"):format(sess.revision or 0))
          if not config.get().update.keep_output then
            vim.defer_fn(function() output.close() end, 1500)
          end
        end
        vim.cmd "checktime"
        refresh_workbench()
      end)
    end)
  end)
end

local function revert(args)
  local targets = args.fargs
  if #targets == 0 then
    local file = current_file()
    if not file then
      notify(":SvnRevert needs a file path or a file buffer", vim.log.levels.WARN)
      return
    end
    targets = { file }
  end
  open_session(targets[1], function(sess)
    local paths = {}
    for _, t in ipairs(targets) do
      local rel = rel_path(sess, t)
      if not rel then
        notify("Path is outside the working copy: " .. t, vim.log.levels.ERROR)
        return
      end
      table.insert(paths, rel)
    end
    local preview = table.concat(vim.list_slice(paths, 1, 3), ", ")
    if #paths > 3 then preview = preview .. (" … (+%d)"):format(#paths - 3) end
    require("svn.ui.dialog").confirm(("Revert %d file(s)?"):format(#paths), preview, ("Revert " .. #paths .. " file(s)"), function(ok)
      if not ok then return end
      require("svn.actions").revert(sess, paths, function(res)
        if res.code ~= 0 then
          require("svn.ui.error").show(res, "Revert failed")
          return
        end
        notify(("Reverted %d file(s)"):format(#paths))
        refresh_workbench()
      end)
    end)
  end)
end

local function add(args)
  local targets = args.fargs
  if #targets == 0 then
    local file = current_file()
    if not file then
      notify(":SvnAdd needs a file path or a file buffer", vim.log.levels.WARN)
      return
    end
    targets = { file }
  end
  open_session(targets[1], function(sess)
    local files, dirs = {}, {}
    for _, t in ipairs(targets) do
      local rel = rel_path(sess, t)
      if not rel then
        notify("Path is outside the working copy: " .. t, vim.log.levels.ERROR)
        return
      end
      local stat = vim.uv.fs_stat(sess.root .. "/" .. rel)
      if stat and stat.type == "directory" then
        table.insert(dirs, rel)
      else
        table.insert(files, rel)
      end
    end
    local function done()
      notify(("Added %d path(s)"):format(#files + #dirs))
      refresh_workbench()
    end
    local function do_dirs()
      if #dirs == 0 then return done() end
      local remaining = #dirs
      for _, d in ipairs(dirs) do
        require("svn.actions").add_recursive(sess, d, function(res)
          if res.code ~= 0 then
            require("svn.ui.error").show(res, "svn add failed")
            return
          end
          remaining = remaining - 1
          if remaining == 0 then done() end
        end)
      end
    end
    if #files > 0 then
      require("svn.actions").add(sess, files, function(res)
        if res.code ~= 0 then
          require("svn.ui.error").show(res, "svn add failed")
          return
        end
        do_dirs()
      end)
    else
      do_dirs()
    end
  end)
end

local function remove(args)
  local targets = args.fargs
  if #targets == 0 then
    local file = current_file()
    if not file then
      notify(":SvnRemove needs a file path or a file buffer", vim.log.levels.WARN)
      return
    end
    targets = { file }
  end
  open_session(targets[1], function(sess)
    local paths = {}
    for _, t in ipairs(targets) do
      local rel = rel_path(sess, t)
      if not rel then
        notify("Path is outside the working copy: " .. t, vim.log.levels.ERROR)
        return
      end
      table.insert(paths, rel)
    end
    require("svn.actions").remove(sess, paths, function(res)
      if res.code ~= 0 then
        require("svn.ui.error").show(res, "svn rm failed")
        return
      end
      notify(("Scheduled delete for %d file(s) · revert with :SvnRevert"):format(#paths))
      refresh_workbench()
    end)
  end)
end

local function resolve(args)
  local accept = "working"
  local path
  for _, a in ipairs(args.fargs) do
    if a:match "^%-%-accept=" then
      accept = a:match "^%-%-accept=(.+)$"
    elseif a ~= "" then
      path = a
    end
  end
  local valid = { base = true, working = true, ["mine-conflict"] = true, ["theirs-conflict"] = true, ["mine-full"] = true, ["theirs-full"] = true }
  if not valid[accept] then
    notify("Invalid --accept value: " .. tostring(accept), vim.log.levels.ERROR)
    return
  end
  path = path or current_file()
  if not path then
    notify(":SvnResolve needs a conflicted file", vim.log.levels.WARN)
    return
  end
  open_session(path, function(sess)
    local rel = rel_path(sess, path)
    if not rel then
      notify("Path is outside the working copy: " .. path, vim.log.levels.ERROR)
      return
    end
    require("svn.actions").resolve(sess, rel, accept, function(res)
      if res.code ~= 0 then
        require("svn.ui.error").show(res, "Resolve failed")
        return
      end
      notify("Resolved " .. rel)
      refresh_workbench()
    end)
  end)
end

local function check_remote()
  open_session(current_path(), function(sess)
    notify "Checking remote…"
    sess:check_remote(function(err, count, against)
      if err then
        require("svn.ui.error").show(err, "Remote check failed")
        return
      end
      if count == 0 then
        notify "Up to date"
      else
        notify(("%d remote change(s)%s"):format(count, against and (" · r" .. against) or ""))
      end
    end)
  end)
end

local function help(args)
  local kind = (args and args.args ~= "" and vim.trim(args.args)) or "all"
  local known = { workbench = true, log = true, repo = true, commit = true, blame = true, conflict = true, signs = true }
  require("svn.ui.help").open(known[kind] and kind or "all")
end

local function signs_command(args)
  local signs = require "svn.signs"
  local layer = "signs"
  local value
  local first, second = args.fargs[1], args.fargs[2]
  if first == "numhl" or first == "linehl" then
    layer = first
    if second == "on" then
      value = true
    elseif second == "off" then
      value = false
    end
  elseif first == "on" or first == "off" or first == "toggle" then
    if first == "on" then
      value = true
    elseif first == "off" then
      value = false
    end
  elseif first ~= nil then
    notify("Usage: :SvnSigns [signs|numhl|linehl] [on|off|toggle]", vim.log.levels.ERROR)
    return
  end
  local on = signs.set_layer(vim.api.nvim_get_current_buf(), layer, value)
  if on == nil then return end
  notify(("SVN %s %s"):format(layer, on and "on" or "off"))
end

local function signs_refresh()
  require("svn.signs").refresh(vim.api.nvim_get_current_buf(), function(reason)
    if reason == "ready" then return end
    local text = {
      unavailable = "file is not versioned",
      binary = "binary file",
      undecodable = "undecodable content",
      too_large = "file exceeds signs.max_file_length",
      disabled = "SVN signs are disabled",
      not_in_working_copy = "not inside an SVN working copy",
    }
    notify("SVN signs unavailable: " .. (text[reason] or tostring(reason)), vim.log.levels.WARN)
  end)
end

local commands = {
  { "Svn", open_workbench, {} },
  { "SvnStatus", open_workbench, {} },
  { "SvnLog", open_log, { nargs = "*", complete = "file" } },
  { "SvnLogDir", open_log_dir, { nargs = "?", complete = "file" } },
  { "SvnProps", properties, { nargs = "?", complete = "file" } },
  { "SvnRepo", repo, { nargs = "?" } },
  { "SvnBlame", blame_cycle, {} },
  { "SvnLineCommit", line_commit, {} },
  { "SvnBlamePrev", blame_prev, {} },
  { "SvnSwitch", switch_command, { nargs = "?" } },
  { "SvnUpdate", update, {} },
  { "SvnRevert", revert, { nargs = "*", complete = "file" } },
  { "SvnAdd", add, { nargs = "*", complete = "file" } },
  { "SvnRemove", remove, { nargs = "*", complete = "file" } },
  { "SvnResolve", resolve, { nargs = "*", complete = "file" } },
  { "SvnCheckRemote", check_remote, {} },
  {
    "SvnSigns",
    signs_command,
    { nargs = "*", complete = function() return { "on", "off", "toggle", "numhl", "linehl" } end },
  },
  { "SvnSignsRefresh", signs_refresh, {} },
  {
    "SvnHelp",
    help,
    {
      nargs = "?",
      complete = function() return { "workbench", "log", "repo", "commit", "blame", "conflict", "signs" } end,
    },
  },
}

for _, def in ipairs(commands) do
  vim.api.nvim_create_user_command(def[1], function(args)
    ensure()
    def[2](args)
  end, vim.tbl_extend("force", { desc = "opensvn.nvim: " .. def[1] }, def[3] or {}))
end

vim.keymap.set("n", "<Plug>(svn-workbench)", function() vim.cmd "Svn" end, { desc = "opensvn workbench" })
vim.keymap.set("n", "<Plug>(svn-log)", function() vim.cmd "SvnLog" end, { desc = "opensvn log" })
vim.keymap.set("n", "<Plug>(svn-log-repo)", function() vim.cmd "SvnLog --repo" end, { desc = "opensvn WC/external log" })
vim.keymap.set("n", "<Plug>(svn-log-dir)", function() vim.cmd "SvnLogDir" end, { desc = "opensvn directory log" })
vim.keymap.set("n", "<Plug>(svn-repo)", function() vim.cmd "SvnRepo" end, { desc = "opensvn repository browser" })
vim.keymap.set("n", "<Plug>(svn-blame-cycle)", function() vim.cmd "SvnBlame" end, { desc = "opensvn blame cycle" })
vim.keymap.set("n", "<Plug>(svn-line-commit)", function() vim.cmd "SvnLineCommit" end, { desc = "opensvn commit of current line" })
vim.keymap.set("n", "<Plug>(svn-blame-prev)", function() vim.cmd "SvnBlamePrev" end, { desc = "opensvn blame previous version" })
vim.keymap.set("n", "<Plug>(svn-switch)", function() vim.cmd "SvnSwitch" end, { desc = "opensvn switch branch" })
vim.keymap.set("n", "<Plug>(svn-update)", function() vim.cmd "SvnUpdate" end, { desc = "opensvn update" })
vim.keymap.set("n", "<Plug>(svn-revert)", function() vim.cmd "SvnRevert" end, { desc = "opensvn revert" })
vim.keymap.set("n", "<Plug>(svn-resolve)", function() vim.cmd "SvnResolve" end, { desc = "opensvn resolve" })
vim.keymap.set("n", "<Plug>(svn-check-remote)", function() vim.cmd "SvnCheckRemote" end, { desc = "opensvn check remote" })
vim.keymap.set("n", "<Plug>(svn-help)", function() vim.cmd "SvnHelp" end, { desc = "opensvn key reference" })
vim.keymap.set("n", "<Plug>(svn-hunk-next)", function() ensure(); require("svn.signs").nav_hunk(0, 1, vim.v.count1) end, { desc = "opensvn next hunk" })
vim.keymap.set("n", "<Plug>(svn-hunk-prev)", function() ensure(); require("svn.signs").nav_hunk(0, -1, vim.v.count1) end, { desc = "opensvn previous hunk" })
vim.keymap.set("n", "<Plug>(svn-hunk-preview)", function() ensure(); require("svn.signs").preview_hunk(0) end, { desc = "opensvn preview hunk" })
vim.keymap.set("n", "<Plug>(svn-hunk-reset)", function() ensure(); require("svn.signs").reset_hunk(0) end, { desc = "opensvn reset hunk" })
vim.keymap.set("n", "<Plug>(svn-buffer-reset)", function() ensure(); require("svn.signs").reset_buffer(0) end, { desc = "opensvn reset buffer to BASE" })
vim.keymap.set("n", "<Plug>(svn-signs-toggle)", function() ensure(); require("svn.signs").set_layer(0, "signs") end, { desc = "opensvn toggle signs" })
