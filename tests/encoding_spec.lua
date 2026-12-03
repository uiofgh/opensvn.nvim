local enc = require "svn.encoding"

describe("encoding", function()
  it("passes valid utf-8 through", function()
    local out, used = enc.decode_line("中文 abc")
    assert.are.equal("中文 abc", out)
    assert.are.equal("utf-8", used)
  end)

  it("decodes gbk bytes", function()
    local gbk = vim.fn.iconv("测试修改", "utf-8", "gbk")
    local out, used = enc.decode_line(gbk, { "gb18030", "gbk" })
    assert.are.equal("测试修改", out)
    assert.are.equal("gb18030", used)
  end)

  it("marks undecodable content", function()
    local out, used = enc.decode_line("\xff\xfe\x00", { "gb18030", "gbk" })
    assert.is_nil(out)
    assert.are.equal("binary", used)
  end)

  it("formats undecodable content into a placeholder", function()
    assert.are.equal("[binary/undecodable content]", enc.display_line "\xff\xfe\x00")
    assert.are.equal("ok", enc.display_line "ok")
  end)
end)
