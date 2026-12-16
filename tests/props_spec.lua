local props_model = require "svn.model.props"
local actions = require "svn.actions"
local helpers = require "tests.helpers"
local session = require "svn.session"

describe("props.parse", function()
  it("parses names and multiline values, sorted by name", function()
    local props = props_model.parse [[
<?xml version="1.0"?>
<properties>
<target path="a.txt">
<property name="svn:ignore">a
b</property>
<property name="svn:mime-type"/>
</target>
</properties>]]
    assert.are.equal(2, #props)
    assert.are.equal("svn:ignore", props[1].name)
    assert.are.equal("a\nb", props[1].value)
    assert.are.equal("svn:mime-type", props[2].name)
    assert.are.equal("", props[2].value)
  end)
end)

describe("actions property operations", function()
  if not helpers.has_svn() then
    pending "svn/svnadmin not available"
    return
  end

  it("sets, lists and deletes properties with exact newlines", function()
    local env = helpers.create_repo()
    vim.fn.writefile({ "a" }, env.wc .. "/a.txt")
    helpers.sh({ "svn", "add", "a.txt" }, { cwd = env.wc })
    helpers.sh({ "svn", "commit", "-q", "-m", "r1" }, { cwd = env.wc })

    local done, sess = false, nil
    session.open(env.wc, function(_, s)
      sess = s
      done = true
    end)
    assert.is_true(helpers.wait_for(function() return done end))

    local set = false
    actions.prop_set(sess, "a.txt", "test:custom", "line1\nline2\n", function(res)
      assert.are.equal(0, res.code)
      set = true
    end)
    assert.is_true(helpers.wait_for(function() return set end))

    local listed
    actions.prop_list(sess, "a.txt", function(res, props)
      assert.are.equal(0, res.code)
      listed = props
    end)
    assert.is_true(helpers.wait_for(function() return listed ~= nil end))
    local found
    for _, p in ipairs(listed) do
      if p.name == "test:custom" then found = p.value end
    end
    assert.are.equal("line1\nline2\n", found)

    local deleted = false
    actions.prop_delete(sess, "a.txt", "test:custom", function(res)
      assert.are.equal(0, res.code)
      deleted = true
    end)
    assert.is_true(helpers.wait_for(function() return deleted end))
    local gone = helpers.sh({ "svn", "propget", "test:custom", "a.txt" }, { cwd = env.wc, check = false })
    assert.is_true(gone.code ~= 0)
  end)
end)
