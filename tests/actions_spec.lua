local helpers = require "tests.helpers"
local session = require "svn.session"
local actions = require "svn.actions"

local function open_session(path)
  local done, s = false, nil
  session.open(path, function(_, sess)
    s = sess
    done = true
  end)
  assert.is_true(helpers.wait_for(function() return done end))
  return s
end

describe("actions", function()
  if not helpers.has_svn() then
    pending "svn/svnadmin not available"
    return
  end

  it("commits only selected paths with depth empty", function()
    local env = helpers.create_repo()
    vim.fn.writefile({ "a" }, env.wc .. "/a.txt")
    vim.fn.writefile({ "b" }, env.wc .. "/b.txt")
    helpers.sh({ "svn", "add", "a.txt", "b.txt" }, { cwd = env.wc })
    helpers.sh({ "svn", "commit", "-q", "-m", "base" }, { cwd = env.wc })
    helpers.sh({ "svn", "update", "-q" }, { cwd = env.wc })
    vim.fn.writefile({ "a changed" }, env.wc .. "/a.txt")
    vim.fn.writefile({ "b changed" }, env.wc .. "/b.txt")
    local s = open_session(env.wc)
    local done, res = false, nil
    actions.commit(s, { "a.txt" }, "only a", function(r)
      res = r
      done = true
    end)
    assert.is_true(helpers.wait_for(function() return done end))
    assert.are.equal(0, res.code)
    local st = helpers.sh({ "svn", "status" }, { cwd = env.wc })
    local lines = vim.split(st.stdout, "\n", { plain = true })
    local found_b, found_a = false, false
    for _, l in ipairs(lines) do
      if l:match "^M%s+b%.txt$" then found_b = true end
      if l:match "^M%s+a%.txt$" then found_a = true end
    end
    assert.is_true(found_b)
    assert.is_false(found_a)
    assert.is_number(res.revision)
  end)

  it("adds and schedules deletion", function()
    local env = helpers.create_repo()
    vim.fn.writefile({ "a" }, env.wc .. "/a.txt")
    helpers.sh({ "svn", "add", "a.txt" }, { cwd = env.wc })
    helpers.sh({ "svn", "commit", "-q", "-m", "base" }, { cwd = env.wc })
    local s = open_session(env.wc)
    vim.fn.writefile({ "new" }, env.wc .. "/new.txt")
    local done = false
    actions.add(s, { "new.txt" }, function(res)
      assert.are.equal(0, res.code)
      done = true
    end)
    assert.is_true(helpers.wait_for(function() return done end))
    vim.fn.delete(env.wc .. "/a.txt")
    done = false
    actions.remove(s, { "a.txt" }, function(res)
      assert.are.equal(0, res.code)
      done = true
    end)
    assert.is_true(helpers.wait_for(function() return done end))
    local st = helpers.sh({ "svn", "status" }, { cwd = env.wc })
    assert.is_truthy(st.stdout:find "D%s+a%.txt")
    assert.is_truthy(st.stdout:find "A%s+new%.txt")
  end)

  it("reverse-merges a single file", function()
    local env = helpers.create_repo()
    vim.fn.writefile({ "v1" }, env.wc .. "/a.txt")
    vim.fn.writefile({ "other" }, env.wc .. "/b.txt")
    helpers.sh({ "svn", "add", "a.txt", "b.txt" }, { cwd = env.wc })
    helpers.sh({ "svn", "commit", "-q", "-m", "r1" }, { cwd = env.wc })
    helpers.sh({ "svn", "update", "-q" }, { cwd = env.wc })
    vim.fn.writefile({ "v2" }, env.wc .. "/a.txt")
    helpers.sh({ "svn", "commit", "-q", "-m", "r2" }, { cwd = env.wc })
    helpers.sh({ "svn", "update", "-q" }, { cwd = env.wc })
    local s = open_session(env.wc)
    local done, res = false, nil
    actions.merge_file(s, 2, "/a.txt", {}, function(r)
      res = r
      done = true
    end)
    assert.is_true(helpers.wait_for(function() return done end))
    assert.are.equal(0, res.code)
    local content = vim.fn.readfile(env.wc .. "/a.txt")[1]
    assert.are.equal("v1", content)
  end)

  it("updates, reports remote changes and resolves a text conflict", function()
    local env = helpers.create_repo()
    local wc2 = env.dir .. "/wc2"
    helpers.sh({ "svn", "checkout", "-q", env.url, wc2 })
    vim.fn.writefile({ "base" }, env.wc .. "/a.txt")
    helpers.sh({ "svn", "add", "a.txt" }, { cwd = env.wc })
    helpers.sh({ "svn", "commit", "-q", "-m", "r1" }, { cwd = env.wc })
    helpers.sh({ "svn", "update", "-q" }, { cwd = env.wc })
    helpers.sh({ "svn", "update", "-q" }, { cwd = wc2 })
    local s = open_session(env.wc)
    local done, count = false, nil
    s:check_remote(function(err, c)
      assert.is_nil(err)
      count = c
      done = true
    end)
    assert.is_true(helpers.wait_for(function() return done end))
    assert.are.equal(0, count)
    vim.fn.writefile({ "remote" }, wc2 .. "/a.txt")
    helpers.sh({ "svn", "commit", "-q", "-m", "r2" }, { cwd = wc2 })
    done = false
    s:check_remote(function(err, c)
      assert.is_nil(err)
      count = c
      done = true
    end)
    assert.is_true(helpers.wait_for(function() return done end))
    assert.are.equal(1, count)
    done = false
    local res
    actions.update(s, {}, function(r)
      res = r
      done = true
    end)
    assert.is_true(helpers.wait_for(function() return done end))
    assert.are.equal(0, res.code)
    assert.are.equal("remote", vim.fn.readfile(env.wc .. "/a.txt")[1])
    vim.fn.writefile({ "local edit" }, env.wc .. "/a.txt")
    vim.fn.writefile({ "remote edit" }, wc2 .. "/a.txt")
    helpers.sh({ "svn", "commit", "-q", "-m", "r3" }, { cwd = wc2 })
    helpers.sh({ "svn", "update", "--accept", "postpone" }, { cwd = env.wc, check = false })
    done = false
    s:refresh(function() done = true end)
    assert.is_true(helpers.wait_for(function() return done end))
    local conflicted = false
    for _, e in ipairs(s.entries) do
      if e.item == "conflicted" then conflicted = true end
    end
    assert.is_true(conflicted)
    done = false
    actions.resolve(s, "a.txt", "working", function(r)
      res = r
      done = true
    end)
    assert.is_true(helpers.wait_for(function() return done end))
    assert.are.equal(0, res.code)
    done = false
    s:refresh(function() done = true end)
    assert.is_true(helpers.wait_for(function() return done end))
    for _, e in ipairs(s.entries) do
      assert.are_not.equal("conflicted", e.item)
    end
  end)

  it("finds HEAD and searches log messages and paths", function()
    local env = helpers.create_repo()
    vim.fn.writefile({ "a" }, env.wc .. "/a.txt")
    vim.fn.writefile({ "d" }, env.wc .. "/docs.txt")
    helpers.sh({ "svn", "add", "a.txt", "docs.txt" }, { cwd = env.wc })
    helpers.sh({ "svn", "commit", "-q", "-m", "initial setup" }, { cwd = env.wc })
    helpers.sh({ "svn", "update", "-q" }, { cwd = env.wc })
    vim.fn.writefile({ "a2" }, env.wc .. "/a.txt")
    helpers.sh({ "svn", "commit", "-q", "-m", "fix parser bug" }, { cwd = env.wc })
    helpers.sh({ "svn", "update", "-q" }, { cwd = env.wc })
    vim.fn.writefile({ "d2" }, env.wc .. "/docs.txt")
    helpers.sh({ "svn", "commit", "-q", "-m", "docs update" }, { cwd = env.wc })
    local s = open_session(env.wc)

    local done, head = false, nil
    actions.head_revision(s, env.url, function(res)
      head = res.revision
      done = true
    end)
    assert.is_true(helpers.wait_for(function() return done end))
    assert.are.equal(3, head)

    done = false
    local revs
    actions.search_log(s, env.url, "parser", 3, 1, function(_, list)
      revs = list
      done = true
    end)
    assert.is_true(helpers.wait_for(function() return done end))
    assert.are.equal(1, #revs)
    assert.are.equal(2, revs[1].revision)
    assert.is_truthy(revs[1].message:find("parser", 1, true))

    done = false
    actions.search_log(s, env.url, "a.txt", 3, 1, function(_, list)
      revs = list
      done = true
    end)
    assert.is_true(helpers.wait_for(function() return done end))
    assert.are.equal(2, #revs)
    assert.are.equal(2, revs[1].revision)
    assert.are.equal(1, revs[2].revision)

    done = false
    actions.search_log(s, env.url, "parser", 2, 1, function(_, list)
      revs = list
      done = true
    end)
    assert.is_true(helpers.wait_for(function() return done end))
    assert.are.equal(1, #revs)
    assert.are.equal(2, revs[1].revision)
  end)

  it("invalidates signs after successful mutations", function()
    local env = helpers.create_repo()
    vim.fn.writefile({ "a" }, env.wc .. "/a.txt")
    helpers.sh({ "svn", "add", "a.txt" }, { cwd = env.wc })
    helpers.sh({ "svn", "commit", "-q", "-m", "base" }, { cwd = env.wc })
    helpers.sh({ "svn", "update", "-q" }, { cwd = env.wc })
    vim.fn.writefile({ "changed" }, env.wc .. "/a.txt")
    local s = open_session(env.wc)
    local signs = require "svn.signs"
    local orig = signs.invalidate
    local got = {}
    signs.invalidate = function(opts) table.insert(got, opts) end
    local done = false
    actions.revert(s, { "a.txt" }, function(res)
      assert.are.equal(0, res.code)
      done = true
    end)
    assert.is_true(helpers.wait_for(function() return done end))
    signs.invalidate = orig
    assert.is_true(#got > 0)
    assert.are.equal(vim.uv.fs_realpath(env.wc .. "/a.txt"), got[1].path)
  end)

  it("lists recent server log messages newest first", function()
    local env = helpers.create_repo()
    vim.fn.writefile({ "a" }, env.wc .. "/a.txt")
    helpers.sh({ "svn", "add", "a.txt" }, { cwd = env.wc })
    helpers.sh({ "svn", "commit", "-q", "-m", "first message" }, { cwd = env.wc })
    vim.fn.writefile({ "changed" }, env.wc .. "/a.txt")
    helpers.sh({ "svn", "commit", "-q", "-m", "second message" }, { cwd = env.wc })
    local s = open_session(env.wc)
    local done, res, revs = false, nil, nil
    actions.log_recent(s, 10, function(r, list)
      res, revs = r, list
      done = true
    end)
    assert.is_true(helpers.wait_for(function() return done end))
    assert.are.equal(0, res.code)
    assert.is_truthy(revs)
    assert.are.equal("second message", revs[1].message)
    assert.are.equal("first message", revs[2].message)
  end)

  it("resolves repo info, lists URL directories and reads URL files", function()
    local env = helpers.create_repo()
    vim.fn.writefile({ "hello" }, env.wc .. "/a.txt")
    helpers.sh({ "svn", "add", "a.txt" }, { cwd = env.wc })
    helpers.sh({ "svn", "commit", "-q", "-m", "r1" }, { cwd = env.wc })
    vim.fn.writefile({ "hello again" }, env.wc .. "/a.txt")
    helpers.sh({ "svn", "commit", "-q", "-m", "r2" }, { cwd = env.wc })

    local done, res, info = false, nil, nil
    actions.repo_info(env.dir, env.url, function(r, i)
      res, info, done = r, i, true
    end)
    assert.is_true(helpers.wait_for(function() return done end))
    assert.are.equal(0, res.code)
    assert.are.equal(env.url, info.repo_root)
    assert.are.equal(env.url, info.url)

    done, res, info = false, nil, nil
    actions.list_url(env.dir, env.url, nil, function(r, parsed)
      res, info, done = r, parsed, true
    end)
    assert.is_true(helpers.wait_for(function() return done end))
    assert.are.equal(0, res.code)
    assert.are.equal(1, #info.entries)
    assert.are.equal("a.txt", info.entries[1].name)
    assert.are.equal(env.url .. "/a.txt", info.entries[1].url)

    done, res = false, nil
    actions.cat_url(env.dir, env.url .. "/a.txt", 1, function(r)
      res, done = r, true
    end)
    assert.is_true(helpers.wait_for(function() return done end))
    assert.are.equal(0, res.code)
    assert.are.equal("hello\n", res.stdout)
  end)
end)
