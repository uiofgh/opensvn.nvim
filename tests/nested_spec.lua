local nested = require "svn.nested"
local helpers = require "tests.helpers"
local session = require "svn.session"

describe("svn.nested.collect", function()
  if not helpers.has_svn() then
    pending "svn/svnadmin not available"
    return
  end

  it("finds externals, ignored/unversioned checkouts and symlinked working copies", function()
    local env = helpers.create_repo()
    local other = helpers.create_repo()
    vim.fn.writefile({ "a" }, env.wc .. "/a.txt")
    helpers.sh({ "svn", "add", "a.txt" }, { cwd = env.wc })
    helpers.sh({ "svn", "commit", "-q", "-m", "r1" }, { cwd = env.wc })
    helpers.sh({ "svn", "update", "-q" }, { cwd = env.wc })

    helpers.sh({ "svn", "propset", "svn:externals", ("file://%s ext"):format(other.repo), "." }, { cwd = env.wc })
    helpers.sh({ "svn", "commit", "-q", "-m", "r2" }, { cwd = env.wc })
    helpers.sh({ "svn", "update", "-q" }, { cwd = env.wc })

    helpers.sh({ "svn", "checkout", "-q", other.url, env.wc .. "/nested" })
    helpers.sh({ "svn", "propset", "svn:ignore", "nested", "." }, { cwd = env.wc })
    helpers.sh({ "svn", "checkout", "-q", other.url, env.wc .. "/unv" })
    vim.fn.mkdir(env.wc .. "/docs", "p")
    vim.uv.fs_symlink(other.wc, env.wc .. "/docs/superpowers")

    local done, sess = false, nil
    session.open(env.wc, function(_, s)
      sess = s
      done = true
    end)
    assert.is_true(helpers.wait_for(function() return done end))
    local refreshed = false
    sess:refresh(function() refreshed = true end)
    assert.is_true(helpers.wait_for(function() return refreshed end))

    local got
    nested.collect(sess, function(list) got = list end)
    assert.is_true(helpers.wait_for(function() return got ~= nil end))

    local by_path = {}
    for _, n in ipairs(got) do by_path[n.path] = n end
    assert.are.equal("external", by_path.ext and by_path.ext.kind)
    assert.are.equal("ignored", by_path.nested and by_path.nested.kind)
    assert.are.equal("unversioned", by_path.unv and by_path.unv.kind)
    assert.is_truthy(by_path["docs/superpowers"])
    assert.are.equal("link", by_path["docs/superpowers"] and by_path["docs/superpowers"].kind)
    assert.are.equal(vim.uv.fs_realpath(other.wc), vim.uv.fs_realpath(by_path["docs/superpowers"].wcroot))
  end)
end)
