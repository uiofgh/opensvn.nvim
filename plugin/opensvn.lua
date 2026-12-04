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
  local known = { workbench = true, log = true, commit = true, blame = true, conflict = true }
  require("svn.ui.help").open(known[kind] and kind or "all")
end

local commands = {
  { "Svn", open_workbench, {} },
  { "SvnStatus", open_workbench, {} },
  { "SvnLog", open_log, { nargs = "*", complete = "file" } },
  { "SvnLogDir", open_log_dir, { nargs = "?", complete = "file" } },
  { "SvnBlame", blame_cycle, {} },
  { "SvnLineCommit", line_commit, {} },
  { "SvnUpdate", update, {} },
  { "SvnRevert", revert, { nargs = "*", complete = "file" } },
  { "SvnAdd", add, { nargs = "*", complete = "file" } },
  { "SvnRemove", remove, { nargs = "*", complete = "file" } },
  { "SvnResolve", resolve, { nargs = "*", complete = "file" } },
  { "SvnCheckRemote", check_remote, {} },
  {
    "SvnHelp",
    help,
    {
      nargs = "?",
      complete = function() return { "workbench", "log", "commit", "blame", "conflict" } end,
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
vim.keymap.set("n", "<Plug>(svn-blame-cycle)", function() vim.cmd "SvnBlame" end, { desc = "opensvn blame cycle" })
vim.keymap.set("n", "<Plug>(svn-line-commit)", function() vim.cmd "SvnLineCommit" end, { desc = "opensvn commit of current line" })
vim.keymap.set("n", "<Plug>(svn-update)", function() vim.cmd "SvnUpdate" end, { desc = "opensvn update" })
vim.keymap.set("n", "<Plug>(svn-revert)", function() vim.cmd "SvnRevert" end, { desc = "opensvn revert" })
vim.keymap.set("n", "<Plug>(svn-resolve)", function() vim.cmd "SvnResolve" end, { desc = "opensvn resolve" })
vim.keymap.set("n", "<Plug>(svn-check-remote)", function() vim.cmd "SvnCheckRemote" end, { desc = "opensvn check remote" })
vim.keymap.set("n", "<Plug>(svn-help)", function() vim.cmd "SvnHelp" end, { desc = "opensvn key reference" })
