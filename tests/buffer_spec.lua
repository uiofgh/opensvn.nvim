local buffer = require "svn.buffer"

describe("svn.buffer", function()
  it("detects working copies and eligible file buffers", function()
    local dir = vim.fn.tempname()
    vim.fn.mkdir(dir .. "/.svn", "p")
    local file = dir .. "/a.txt"
    vim.fn.writefile({ "x" }, file)
    local buf = vim.fn.bufadd(file)
    vim.fn.bufload(buf)
    assert.is_true(buffer.in_svn_wc(file))
    assert.is_true(buffer.eligible(buf))

    local outdir = vim.fn.tempname()
    vim.fn.mkdir(outdir, "p")
    local outfile = outdir .. "/b.txt"
    vim.fn.writefile({ "x" }, outfile)
    local obuf = vim.fn.bufadd(outfile)
    vim.fn.bufload(obuf)
    assert.is_false(buffer.in_svn_wc(outfile))
    assert.is_false(buffer.eligible(obuf))

    local scratch = vim.api.nvim_create_buf(false, true)
    assert.is_false(buffer.eligible(scratch))
    assert.is_false(buffer.eligible(999999))
  end)
end)
