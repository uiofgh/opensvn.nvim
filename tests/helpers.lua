local M = {}

function M.sh(args, opts)
  opts = opts or {}
  local res = vim.system(args, { cwd = opts.cwd, text = true }):wait()
  if opts.check ~= false and res.code ~= 0 then
    error(("command failed (%d): %s\n%s"):format(res.code, table.concat(args, " "), res.stderr or ""))
  end
  return res
end

function M.tempdir()
  local dir = vim.fn.tempname()
  vim.fn.mkdir(dir, "p")
  return dir
end

function M.create_repo()
  local dir = M.tempdir()
  local repo = dir .. "/repo"
  M.sh { "svnadmin", "create", repo }
  local url = "file://" .. repo
  local wc = dir .. "/wc"
  M.sh { "svn", "checkout", "-q", url, wc }
  return { dir = dir, repo = repo, url = url, wc = wc }
end

function M.has_svn()
  return vim.fn.executable "svn" == 1 and vim.fn.executable "svnadmin" == 1
end

function M.wait_for(pred, timeout)
  return vim.wait(timeout or 8000, pred, 20)
end

return M
