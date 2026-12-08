local helpers = require "tests.helpers"
local session = require "svn.session"
local layout = require "svn.ui.layout"

describe("svn externals", function()
  if not helpers.has_svn() then
    pending "svn/svnadmin not available"
    return
  end

  after_each(function()
    if layout.valid "log" then layout.close_view "log" end
    vim.cmd "silent! tabonly"
    vim.cmd "silent! only"
  end)

  it("uses the external working copy root and its history", function()
    local env = helpers.create_repo()
    vim.fn.mkdir(env.wc .. "/trunk", "p")
    vim.fn.mkdir(env.wc .. "/libs/common", "p")
    vim.fn.writefile({ "a" }, env.wc .. "/trunk/a.txt")
    vim.fn.writefile({ "c" }, env.wc .. "/libs/common/c.txt")
    helpers.sh({ "svn", "add", "trunk", "libs" }, { cwd = env.wc })
    helpers.sh({ "svn", "commit", "-q", "-m", "base layout" }, { cwd = env.wc })
    helpers.sh({ "svn", "update", "-q" }, { cwd = env.wc })
    helpers.sh({ "svn", "propset", "svn:externals", "^/libs/common common", "." }, { cwd = env.wc .. "/trunk" })
    helpers.sh({ "svn", "commit", "-q", "-m", "add external" }, { cwd = env.wc })
    helpers.sh({ "svn", "update", "-q" }, { cwd = env.wc })
    helpers.sh({ "svn", "update", "-q" }, { cwd = env.wc .. "/trunk" })
    local external_dir = env.wc .. "/trunk/common"
    assert.is_true(vim.fn.isdirectory(external_dir) == 1, "external directory was not materialized")

    vim.fn.writefile({ "c2" }, env.wc .. "/libs/common/c.txt")
    helpers.sh({ "svn", "commit", "-q", "-m", "external history change" }, { cwd = env.wc })
    helpers.sh({ "svn", "update", "-q" }, { cwd = external_dir })

    local external_file = external_dir .. "/c.txt"
    assert.is_true(vim.fn.filereadable(external_file) == 1)

    local done, s = false, nil
    session.open(external_file, function(err, sess)
      assert.is_nil(err)
      s = sess
      done = true
    end)
    assert.is_true(helpers.wait_for(function() return done end))
    assert.are.equal(vim.uv.fs_realpath(external_dir), vim.uv.fs_realpath(s.root))
    assert.is_truthy(s.url:find("/libs/common$", 1, false))

    require("svn.ui.log").open(s, { scope = "file", file_path = external_dir })
    local view = layout.valid "log"
    assert.is_truthy(view)
    local ctx = view.ctx
    assert.is_true(helpers.wait_for(function() return #ctx.revisions > 0 end))
    assert.are.equal("dir", ctx.path_kind)
    assert.are.equal("dir " .. vim.fn.fnamemodify(external_dir, ":~"), require("svn.ui.log").scope_label(ctx))
    local found = false
    for _, rev in ipairs(ctx.revisions) do
      if (rev.message or ""):find("external history change", 1, true) then found = true end
    end
    assert.is_true(found)
  end)
end)
