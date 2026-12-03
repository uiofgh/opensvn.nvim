local workbench = require "svn.ui.workbench"

describe("workbench.build_list", function()
  it("renders sections, selection marks and conflict rows", function()
    local session = { root = "/wc", url = "x", repo_root = "y", relative_url = "/", revision = 10, remote_count = 2 }
    local entries = {
      { path = "a.c", item = "modified", letter = "M", props = "none" },
      { path = "c.c", item = "conflicted", letter = "C", props = "none", tree_conflicted = false },
      { path = "n.c", item = "unversioned", letter = "?", props = "none" },
    }
    local state = { selected = { ["a.c"] = true }, collapsed = {} }
    local built = workbench.build_list(session, entries, state, 80)
    assert.are.equal("WC ", built.lines[1]:sub(1, 3))
    local text = table.concat(built.lines, "\n")
    assert.is_truthy(text:find("[x] M  a.c", 1, true))
    assert.is_truthy(text:find("Conflicts", 1, true))
    assert.is_truthy(text:find("[-] C  c.c", 1, true))
    assert.is_truthy(text:find("[ ] ?  n.c", 1, true))
  end)

  it("shows an empty state when the working copy is clean", function()
    local session = { root = "/wc", url = "x", repo_root = "y", relative_url = "/", revision = 3 }
    local built = workbench.build_list(session, {}, { selected = {}, collapsed = {} }, 80)
    assert.is_truthy(table.concat(built.lines, "\n"):find("Working copy clean", 1, true))
  end)
end)
