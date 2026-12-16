local cli = require "svn.cli"
local xml = require "svn.xml"
local log_model = require "svn.model.log"
local props_model = require "svn.model.props"
local list_model = require "svn.model.list"
local signs = require "svn.signs"

local M = {}

local function invalidate_files(session, paths)
  for _, p in ipairs(paths or {}) do
    signs.invalidate { path = session.root .. "/" .. p }
  end
end

local function invalidate_wc(session)
  signs.invalidate { root = session.root }
end

local function tempfile()
  return vim.fn.tempname()
end

local function write_targets(paths)
  for _, p in ipairs(paths) do
    if p:find "\n" then error("SVN paths containing newlines are not supported: " .. p) end
  end
  local file = tempfile()
  vim.fn.writefile(paths, file)
  return file
end

local function cleanup(file)
  pcall(vim.fn.delete, file)
end

function M.add(session, paths, cb)
  local targets = write_targets(paths)
  session:run_mutation({ "add", "--depth", "empty", "--targets", targets }, nil, function(res)
    cleanup(targets)
    if res.code == 0 then invalidate_files(session, paths) end
    if cb then cb(res) end
  end)
end

function M.add_recursive(session, path, cb)
  session:run_mutation({ "add", "--", path }, nil, function(res)
    if res.code == 0 then invalidate_wc(session) end
    if cb then cb(res) end
  end)
end

function M.remove(session, paths, cb)
  local targets = write_targets(paths)
  session:run_mutation({ "rm", "--targets", targets }, nil, function(res)
    cleanup(targets)
    if res.code == 0 then invalidate_files(session, paths) end
    if cb then cb(res) end
  end)
end

function M.revert(session, paths, cb)
  local targets = write_targets(paths)
  session:run_mutation({ "revert", "--depth", "empty", "--targets", targets }, nil, function(res)
    cleanup(targets)
    if res.code == 0 then invalidate_files(session, paths) end
    if cb then cb(res) end
  end)
end

function M.resolve(session, path, accept, cb)
  session:run_mutation({ "resolve", "--accept", accept, "--", path }, nil, function(res)
    if res.code == 0 then invalidate_files(session, { path }) end
    if cb then cb(res) end
  end)
end

function M.commit(session, paths, message, cb)
  local targets = write_targets(paths)
  local msgfile = tempfile()
  vim.fn.writefile(vim.split(message, "\n", { plain = true }), msgfile)
  session:run_mutation({
    "commit",
    "--depth",
    "empty",
    "--targets",
    targets,
    "-F",
    msgfile,
    "--encoding",
    "UTF-8",
  }, nil, function(res)
    cleanup(targets)
    cleanup(msgfile)
    if res.code ~= 0 then
      if cb then cb(res) end
      return
    end
    invalidate_files(session, paths)
    local existing
    for _, p in ipairs(paths) do
      if vim.uv.fs_stat(session.root .. "/" .. p) then
        existing = p
        break
      end
    end
    if not existing then
      if cb then cb(res) end
      return
    end
    cli.run({ "info", "--xml", "--", existing }, {
      cwd = session.root,
      on_exit = function(info_res)
        if info_res.code == 0 then
          local ok, root = pcall(xml.parse, info_res.stdout)
          if ok then
            local entry = xml.find(root, "entry")
            local commit_node = xml.find(entry, "commit")
            res.revision = commit_node and tonumber(xml.attr(commit_node, "revision")) or nil
          end
        end
        if cb then cb(res) end
      end,
    })
  end)
end

function M.update(session, opts, cb)
  opts = opts or {}
  local output = {}
  session:run_mutation({ "update", "--accept", opts.accept or "postpone" }, {
    stream_stdout = function(data)
      table.insert(output, data)
      if opts.on_output then opts.on_output(data, false) end
    end,
    stream_stderr = function(data)
      table.insert(output, data)
      if opts.on_output then opts.on_output(data, true) end
    end,
  }, function(res)
    res.output = table.concat(output)
    if res.code == 0 then
      session.remote_count = 0
      session.remote_checked_at = nil
      invalidate_wc(session)
    end
    if cb then cb(res) end
  end)
end

function M.switch(session, url, opts, cb)
  opts = opts or {}
  local output = {}
  session:run_mutation({ "switch", "--accept", opts.accept or "postpone", "--", url }, {
    stream_stdout = function(data)
      table.insert(output, data)
      if opts.on_output then opts.on_output(data, false) end
    end,
    stream_stderr = function(data)
      table.insert(output, data)
      if opts.on_output then opts.on_output(data, true) end
    end,
  }, function(res)
    res.output = table.concat(output)
    if res.code == 0 then
      session.remote_count = 0
      session.remote_checked_at = nil
      invalidate_wc(session)
    end
    if cb then cb(res) end
  end)
end

function M.merge_rev(session, rev, opts, cb)
  opts = opts or {}
  local source = session.url .. "@" .. rev
  local output = {}
  session:run_mutation({ "merge", "-c", "-" .. rev, "--accept", "postpone", source, "." }, {
    stream_stdout = function(data)
      table.insert(output, data)
      if opts.on_output then opts.on_output(data, false) end
    end,
    stream_stderr = function(data)
      table.insert(output, data)
      if opts.on_output then opts.on_output(data, true) end
    end,
  }, function(res)
    res.output = table.concat(output)
    if res.code == 0 then invalidate_wc(session) end
    if cb then cb(res) end
  end)
end

function M.merge_file(session, rev, repo_path, opts, cb)
  opts = opts or {}
  local local_path
  if repo_path == session.relative_url then
    local_path = "."
  else
    local prefix = session.relative_url == "/" and "/" or (session.relative_url .. "/")
    if repo_path:sub(1, #prefix) ~= prefix then
      if cb then cb { code = -1, stderr = "Path is outside this working copy: " .. repo_path, stdout = "" } end
      return
    end
    local_path = repo_path:sub(#prefix + 1)
  end
  local source = session.repo_root .. repo_path .. "@" .. rev
  local output = {}
  session:run_mutation({ "merge", "-c", "-" .. rev, "--accept", "postpone", source, local_path }, {
    stream_stdout = function(data)
      table.insert(output, data)
      if opts.on_output then opts.on_output(data, false) end
    end,
    stream_stderr = function(data)
      table.insert(output, data)
      if opts.on_output then opts.on_output(data, true) end
    end,
  }, function(res)
    res.output = table.concat(output)
    if res.code == 0 then invalidate_wc(session) end
    if cb then cb(res) end
  end)
end

function M.check_remote(session, cb)
  session:check_remote(cb)
end

function M.diff_path(session, path, cb)
  cli.run({ "diff", "--depth", "empty", "--", path }, {
    cwd = session.root,
    on_exit = function(res)
      if cb then cb(res) end
    end,
  })
end

function M.diff_rev(session, rev, repo_path, cb)
  local url = session.repo_root .. repo_path .. "@" .. rev
  cli.run({ "diff", "-c", tostring(rev), "--", url }, {
    cwd = session.root,
    on_exit = function(res)
      if cb then cb(res) end
    end,
  })
end

function M.cat_base(session, path, cb)
  cli.run({ "cat", "--", path }, {
    cwd = session.root,
    on_exit = function(res)
      if cb then cb(res) end
    end,
  })
end

function M.file_url(session, abs_path, cb)
  cli.run({ "info", "--xml", "--", abs_path }, {
    cwd = session.root,
    on_exit = function(res)
      if res.code ~= 0 then
        if cb then cb(res) end
        return
      end
      local ok, root = pcall(xml.parse, res.stdout)
      if not ok then
        if cb then cb { code = -1, stderr = root, stdout = "" } end
        return
      end
      local entry = xml.find(root, "entry")
      res.url = xml.text(xml.find(entry, "url"))
      if cb then cb(res) end
    end,
  })
end

function M.head_revision(session, url, cb)
  cli.run({ "info", "--xml", "--", url }, {
    cwd = session.root,
    on_exit = function(res)
      if res.code ~= 0 then
        if cb then cb(res) end
        return
      end
      local ok, root = pcall(xml.parse, res.stdout)
      if not ok then
        if cb then cb { code = -1, stderr = root, stdout = "" } end
        return
      end
      local entry = xml.find(root, "entry")
      res.revision = entry and tonumber(xml.attr(entry, "revision")) or nil
      if not res.revision then
        res.code = -1
        res.stderr = "Unable to determine HEAD revision for " .. url
      end
      if cb then cb(res) end
    end,
  })
end

function M.search_log(session, target, query, top, bottom, cb)
  cli.run({ "log", "--xml", "-v", "--search", query, "-r", top .. ":" .. bottom, "--", target }, {
    cwd = session.root,
    on_exit = function(res)
      if res.code ~= 0 then
        if cb then cb(res, nil) end
        return
      end
      local ok, revs = pcall(log_model.parse, res.stdout)
      if not ok then
        if cb then cb({ code = -1, stderr = revs, stdout = "" }, nil) end
        return
      end
      if cb then cb(res, revs) end
    end,
  })
end

function M.log_recent(session, limit, cb)
  cli.run({ "log", "--xml", "-l", tostring(limit), "--", session.url }, {
    cwd = session.root,
    on_exit = function(res)
      if res.code ~= 0 then
        if cb then cb(res, nil) end
        return
      end
      local ok, revs = pcall(log_model.parse, res.stdout)
      if not ok then
        if cb then cb({ code = -1, stderr = revs, stdout = "" }, nil) end
        return
      end
      if cb then cb(res, revs) end
    end,
  })
end

function M.prop_list(session, path, cb)
  cli.run({ "proplist", "-v", "--xml", "--", path }, {
    cwd = session.root,
    on_exit = function(res)
      if res.code ~= 0 then
        if cb then cb(res, nil) end
        return
      end
      local ok, props = pcall(props_model.parse, res.stdout)
      if not ok then
        if cb then cb({ code = -1, stderr = props, stdout = "" }, nil) end
        return
      end
      if cb then cb(res, props) end
    end,
  })
end

function M.prop_set(session, path, name, value, cb)
  local file = tempfile()
  vim.fn.writefile(vim.split(value or "", "\n", { plain = true }), file, "b")
  session:run_mutation({ "propset", "-F", file, "--", name, path }, nil, function(res)
    cleanup(file)
    if cb then cb(res) end
  end)
end

function M.prop_delete(session, path, name, cb)
  session:run_mutation({ "propdel", "--", name, path }, nil, function(res)
    if cb then cb(res) end
  end)
end

local function rev_arg(rev)
  if rev == nil then return "HEAD" end
  return tostring(rev)
end

function M.repo_info(cwd, url, cb)
  cli.run({ "info", "--xml", "--", url }, {
    cwd = cwd,
    on_exit = function(res)
      if res.code ~= 0 then
        if cb then cb(res, nil) end
        return
      end
      local ok, root = pcall(xml.parse, res.stdout)
      if not ok then
        if cb then cb({ code = -1, stderr = root, stdout = "" }, nil) end
        return
      end
      local entry = xml.find(root, "entry")
      local repo = entry and xml.find(entry, "repository")
      local repo_root = xml.text(xml.find(repo, "root"))
      local resolved_url = xml.text(xml.find(entry, "url"))
      if repo_root == "" or resolved_url == "" then
        if cb then
          cb({ code = -1, stderr = "Unable to resolve repository information for " .. url, stdout = "" }, nil)
        end
        return
      end
      if cb then cb(res, { url = resolved_url, repo_root = repo_root }) end
    end,
  })
end

function M.list_url(cwd, url, rev, cb)
  cli.run({ "list", "--xml", "--depth", "immediates", "-r", rev_arg(rev), "--", url }, {
    cwd = cwd,
    on_exit = function(res)
      if res.code ~= 0 then
        if cb then cb(res, nil) end
        return
      end
      local ok, parsed = pcall(list_model.parse, res.stdout)
      if not ok then
        if cb then cb({ code = -1, stderr = parsed, stdout = "" }, nil) end
        return
      end
      if cb then cb(res, parsed) end
    end,
  })
end

function M.cat_url(cwd, url, rev, cb)
  cli.run({ "cat", "-r", rev_arg(rev), "--", url }, {
    cwd = cwd,
    on_exit = function(res)
      if cb then cb(res) end
    end,
  })
end

return M
