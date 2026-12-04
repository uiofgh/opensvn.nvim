local helpers = require "tests.helpers"
local session = require "svn.session"

describe("session", function()
  if not helpers.has_svn() then
    pending "svn/svnadmin not available"
    return
  end

  it("discovers the working copy root from a subdirectory and refreshes status", function()
    local env = helpers.create_repo()
    vim.fn.writefile({ "base" }, env.wc .. "/a.txt")
    helpers.sh({ "svn", "add", "a.txt" }, { cwd = env.wc })
    helpers.sh({ "svn", "commit", "-q", "-m", "base" }, { cwd = env.wc })
    vim.fn.mkdir(env.wc .. "/sub", "p")
    local done, err, s = false, nil, nil
    session.open(env.wc .. "/sub", function(e, sess)
      err, s = e, sess
      done = true
    end)
    assert.is_true(helpers.wait_for(function() return done end))
    assert.is_nil(err)
    assert.are.equal(vim.uv.fs_realpath(env.wc), vim.uv.fs_realpath(s.root))
    local refreshed, rerr = false, nil
    s:refresh(function(e)
      rerr = e
      refreshed = true
    end)
    assert.is_true(helpers.wait_for(function() return refreshed end))
    assert.is_nil(rerr)
    assert.is_true(#s.entries >= 1)
    assert.is_number(s.revision)
  end)

  it("uses the working copy root URL from a deeply nested file", function()
    local env = helpers.create_repo()
    vim.fn.mkdir(env.wc .. "/sub/deep", "p")
    local file = env.wc .. "/sub/deep/a.txt"
    vim.fn.writefile({ "base" }, file)
    helpers.sh({ "svn", "add", "sub" }, { cwd = env.wc })
    helpers.sh({ "svn", "commit", "-q", "-m", "base" }, { cwd = env.wc })
    local done, s = false, nil
    session.open(file, function(_, sess)
      s = sess
      done = true
    end)
    assert.is_true(helpers.wait_for(function() return done end))
    assert.are.equal(env.url, s.url)
    assert.are.equal("/", s.relative_url)
  end)

  it("runs mutations serially and reports busy", function()
    local env = helpers.create_repo()
    vim.fn.writefile({ "base" }, env.wc .. "/a.txt")
    helpers.sh({ "svn", "add", "a.txt" }, { cwd = env.wc })
    helpers.sh({ "svn", "commit", "-q", "-m", "base" }, { cwd = env.wc })
    local done, s = false, nil
    session.open(env.wc, function(_, sess)
      s = sess
      done = true
    end)
    assert.is_true(helpers.wait_for(function() return done end))
    local first_done, second_err = false, nil
    s:run_mutation({ "info", "--xml", "." }, {}, function() first_done = true end)
    s:run_mutation({ "info", "--xml", "." }, {}, function(err) second_err = err end)
    assert.is_true(helpers.wait_for(function() return first_done end))
    assert.is_not_nil(second_err)
    assert.is_false(s.busy)
  end)
end)
