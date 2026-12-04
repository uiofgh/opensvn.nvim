local helpers = require "tests.helpers"
local session = require "svn.session"
local layout = require "svn.ui.layout"

describe("nested working copies", function()
  if not helpers.has_svn() then
    pending "svn/svnadmin not available"
    return
  end

  after_each(function()
    if layout.valid "log" then layout.close_view "log" end
    vim.cmd "silent! tabonly"
    vim.cmd "silent! only"
  end)

  it("opens the parent working copy log with P", function()
    local env = helpers.create_repo()
    vim.fn.mkdir(env.wc .. "/project", "p")
    vim.fn.mkdir(env.wc .. "/script", "p")
    vim.fn.writefile({ "a" }, env.wc .. "/project/a.txt")
    vim.fn.writefile({ "s" }, env.wc .. "/script/s.txt")
    helpers.sh({ "svn", "add", "project", "script" }, { cwd = env.wc })
    helpers.sh({ "svn", "commit", "-q", "-m", "base layout" }, { cwd = env.wc })

    local project_wc = env.dir .. "/project_wc"
    helpers.sh({ "svn", "checkout", "-q", env.url .. "/project", project_wc })
    local script_wc = project_wc .. "/script"
    helpers.sh({ "svn", "checkout", "-q", env.url .. "/script", script_wc })

    local done, s = false, nil
    session.open(script_wc .. "/s.txt", function(err, sess)
      assert.is_nil(err)
      s = sess
      done = true
    end)
    assert.is_true(helpers.wait_for(function() return done end))
    assert.are.equal(vim.uv.fs_realpath(script_wc), vim.uv.fs_realpath(s.root))

    require("svn.ui.log").open(s, { scope = "wc" })
    local view = layout.valid "log"
    assert.is_truthy(view)
    local ctx = view.ctx
    assert.is_true(helpers.wait_for(function() return #ctx.revisions > 0 end))

    local invoked = false
    for _, m in ipairs(vim.api.nvim_buf_get_keymap(ctx.list_buf, "n")) do
      if m.lhs == "P" and m.callback then
        m.callback()
        invoked = true
        break
      end
    end
    assert.is_true(invoked)

    local ascended = helpers.wait_for(function()
      local v = layout.valid "log"
      return v
        and v.ctx
        and v.ctx.session
        and v.ctx.scope == "wc"
        and vim.uv.fs_realpath(v.ctx.session.root) == vim.uv.fs_realpath(project_wc)
    end)
    assert.is_true(ascended)
    local new_ctx = layout.valid("log").ctx
    assert.is_true(helpers.wait_for(function() return #new_ctx.revisions > 0 end))
  end)
end)
