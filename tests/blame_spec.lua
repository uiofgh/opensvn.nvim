local blame = require "svn.ui.blame"

describe("blame.eligible", function()
  it("requires a normal file inside an svn working copy", function()
    local dir = vim.fn.tempname()
    vim.fn.mkdir(dir .. "/.svn", "p")
    local file = dir .. "/a.txt"
    vim.fn.writefile({ "x" }, file)
    local buf = vim.fn.bufadd(file)
    vim.fn.bufload(buf)
    assert.is_true(blame.eligible(buf))

    local outdir = vim.fn.tempname()
    vim.fn.mkdir(outdir, "p")
    local outfile = outdir .. "/b.txt"
    vim.fn.writefile({ "x" }, outfile)
    local obuf = vim.fn.bufadd(outfile)
    vim.fn.bufload(obuf)
    assert.is_false(blame.eligible(obuf))

    local scratch = vim.api.nvim_create_buf(false, true)
    assert.is_false(blame.eligible(scratch))
  end)
end)

describe("blame.format", function()
  it("formats author, date, rev and excerpt", function()
    local text = blame.format({
      revision = 12,
      author = "alice",
      date = "2026-12-01T10:00:00Z",
      message = "fix parser\nsecond line",
    }, { date_format = "%Y-%m-%d", excerpt_chars = 12, max_width = 80 })
    assert.is_truthy(text:find("alice", 1, true))
    assert.is_truthy(text:find("r12", 1, true))
    assert.is_truthy(text:find("2026-12-01", 1, true))
    assert.is_truthy(text:find("fix parser", 1, true))
  end)

  it("formats uncommitted lines", function()
    assert.are.equal("Uncommitted · local change", blame.format({ is_local = true }, {}))
  end)

  it("omits the excerpt when the log is unavailable", function()
    local text = blame.format({ revision = 3, author = "u", date = "2026-01-02T00:00:00Z" }, {})
    assert.are.equal("u · 2026-01-02 · r3", text)
  end)
end)
