local cli = require "svn.cli"

describe("cli", function()
  it("runs svn and returns code/stdout/stderr", function()
    local done = false
    local result
    cli.run({ "info", "--xml", "--", "." }, {
      cwd = vim.fn.getcwd(),
      on_exit = function(res)
        result = res
        done = true
      end,
    })
    vim.wait(3000, function() return done end)
    assert.is_table(result)
    assert.is_string(result.stdout)
    assert.is_number(result.code)
  end)

  it("streams stdout chunks", function()
    local chunks, done = {}, false
    cli.run({ "info", "--xml", "--", "." }, {
      cwd = vim.fn.getcwd(),
      stream_stdout = function(data) table.insert(chunks, data) end,
      on_exit = function() done = true end,
    })
    vim.wait(3000, function() return done end)
    assert.is_true(#chunks > 0)
  end)

  it("delivers stream callbacks outside the fast event context", function()
    local safe, done = false, false
    cli.run({ "help", "log" }, {
      cwd = vim.fn.getcwd(),
      stream_stdout = function()
        -- Buffer APIs are forbidden in fast events; this errors before the fix.
        vim.api.nvim_buf_is_valid(0)
        safe = true
      end,
      on_exit = function() done = true end,
    })
    vim.wait(3000, function() return done end)
    assert.is_true(safe)
  end)
end)
