local messages = require "svn.messages"

describe("messages", function()
  it("stores and lists recent messages newest first without duplicates", function()
    local file = vim.fn.tempname() .. ".json"
    messages.configure { path = file, limit = 3 }
    messages.add "one"
    messages.add "two"
    messages.add "one"
    messages.add "three"
    messages.add "four"
    local list = messages.list()
    assert.are.same({ "four", "three", "one" }, list)
    vim.fn.delete(file)
  end)
end)
