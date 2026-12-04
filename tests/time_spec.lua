local time = require "svn.time"

describe("svn.time.format", function()
  it("renders UTC timestamps in local time", function()
    local iso = "2026-12-04T02:35:12.715542Z"
    local out = time.format(iso)
    assert.is_truthy(out:match "^%d%d%d%d%-%d%d%-%d%d %d%d:%d%d$")
    -- The same instant rendered with the '!' (UTC) flag reproduces the input.
    assert.are.equal("2026-12-04T02:35:12", time.format(iso, "!%Y-%m-%dT%H:%M:%S"))
  end)

  it("falls back for missing or malformed timestamps", function()
    assert.are.equal("", time.format(nil))
    assert.are.equal("", time.format "")
    assert.are.equal("not-a-date", time.format "not-a-date")
  end)
end)
