local workbench = require "svn.ui.workbench"
local helpers = require "tests.helpers"
local session = require "svn.session"
local layout = require "svn.ui.layout"

describe("workbench.build_list", function()
  it("renders sections, selection marks and conflict rows", function()
    local session = { root = "/wc", url = "x", repo_root = "y", relative_url = "/", revision = 10, remote_count = 2 }
    local entries = {
      { path = "a.c", item = "modified", letter = "M", props = "none" },
      { path = "c.c", item = "conflicted", letter = "C", props = "none", tree_conflicted = false },
      { path = "n.c", item = "unversioned", letter = "?", props = "none" },
    }
    local state = { selected = { ["a.c"] = true }, collapsed = {} }
    local built = workbench.build_list(session, entries, state, 80)
    assert.are.equal("WC ", built.lines[1]:sub(1, 3))
    local text = table.concat(built.lines, "\n")
    assert.is_truthy(text:find("[x] M  a.c", 1, true))
    assert.is_truthy(text:find("Conflicts", 1, true))
    assert.is_truthy(text:find("[-] C  c.c", 1, true))
    assert.is_truthy(text:find("[ ] ?  n.c", 1, true))
  end)

  it("shows an empty state when the working copy is clean", function()
    local session = { root = "/wc", url = "x", repo_root = "y", relative_url = "/", revision = 3 }
    local built = workbench.build_list(session, {}, { selected = {}, collapsed = {} }, 80)
    assert.is_truthy(table.concat(built.lines, "\n"):find("Working copy clean", 1, true))
  end)
end)

describe("workbench parent working copy", function()
  if not helpers.has_svn() then
    pending "svn/svnadmin not available"
    return
  end

  after_each(function()
    if layout.valid "workbench" then layout.close_view "workbench" end
    vim.cmd "silent! tabonly"
    vim.cmd "silent! only"
  end)

  it("ascends from a nested checkout to the outer working copy", function()
    local env = helpers.create_repo()
    vim.fn.writefile({ "a" }, env.wc .. "/a.txt")
    helpers.sh({ "svn", "add", "a.txt" }, { cwd = env.wc })
    helpers.sh({ "svn", "commit", "-q", "-m", "r1" }, { cwd = env.wc })
    helpers.sh({ "svn", "update", "-q" }, { cwd = env.wc })

    vim.fn.mkdir(env.wc .. "/project", "p")
    local nested = env.wc .. "/project/script"
    helpers.sh({ "svn", "checkout", "-q", env.url, nested })

    local done, inner = false, nil
    session.open(nested .. "/a.txt", function(_, s)
      inner = s
      done = true
    end)
    assert.is_true(helpers.wait_for(function() return done end))
    assert.are.equal(vim.uv.fs_realpath(nested), vim.uv.fs_realpath(inner.root))

    workbench.open_session(inner)
    local view = layout.valid "workbench"
    assert.is_truthy(view)
    assert.is_true(helpers.wait_for(function() return view.ctx and #view.ctx.line_items > 0 end))
    vim.api.nvim_set_current_win(view.ctx.list_win)
    vim.api.nvim_feedkeys("P", "x", false)

    local ascended = helpers.wait_for(function()
      local v = layout.valid "workbench"
      return v and v.ctx and v.ctx.session
        and vim.uv.fs_realpath(v.ctx.session.root) == vim.uv.fs_realpath(env.wc)
    end)
    assert.is_true(ascended)
  end)
end)
