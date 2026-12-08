# Workbench Nested Working Copies Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** List nested independent SVN paths (externals, ignored/unversioned checkouts, symlinks into foreign working copies) in the workbench and switch to one with `<CR>`.

**Architecture:** `Session:refresh` gains `--no-ignore` so one recursive status call yields all candidates. A new `svn.nested` module verifies candidates (`fs_stat`/`fs_scandir` plus `svn info` for symlinks). The workbench renders a foldable section from `ctx.nested`, rescans asynchronously after each refresh, and routes `<CR>` on nested rows through the existing session-switch path.

**Tech Stack:** Lua, Neovim 0.10 API (`vim.uv` fs calls), plenary test harness, real `svn`/`svnadmin` fixtures.

**Spec:** `docs/superpowers/specs/2026-12-08-opensvn-workbench-nested-wcs-design.md`

---

### Task 1: Failing tests

**Files:**
- Create: `tests/nested_spec.lua`
- Modify: `tests/workbench_spec.lua` (append at end)

- [ ] **Step 1: Create `tests/nested_spec.lua`**

```lua
local nested = require "svn.nested"
local helpers = require "tests.helpers"
local session = require "svn.session"

describe("svn.nested.collect", function()
  if not helpers.has_svn() then
    pending "svn/svnadmin not available"
    return
  end

  it("finds externals, ignored/unversioned checkouts and symlinked working copies", function()
    local env = helpers.create_repo()
    local other = helpers.create_repo()
    vim.fn.writefile({ "a" }, env.wc .. "/a.txt")
    helpers.sh({ "svn", "add", "a.txt" }, { cwd = env.wc })
    helpers.sh({ "svn", "commit", "-q", "-m", "r1" }, { cwd = env.wc })
    helpers.sh({ "svn", "update", "-q" }, { cwd = env.wc })

    helpers.sh({ "svn", "propset", "svn:externals", ("file://%s ext"):format(other.repo), "." }, { cwd = env.wc })
    helpers.sh({ "svn", "commit", "-q", "-m", "r2" }, { cwd = env.wc })
    helpers.sh({ "svn", "update", "-q" }, { cwd = env.wc })

    helpers.sh({ "svn", "checkout", "-q", other.url, env.wc .. "/nested" })
    helpers.sh({ "svn", "propset", "svn:ignore", "nested", "." }, { cwd = env.wc })
    helpers.sh({ "svn", "checkout", "-q", other.url, env.wc .. "/unv" })
    vim.fn.mkdir(env.wc .. "/docs", "p")
    vim.uv.fs_symlink(other.wc, env.wc .. "/docs/superpowers")

    local done, sess = false, nil
    session.open(env.wc, function(_, s)
      sess = s
      done = true
    end)
    assert.is_true(helpers.wait_for(function() return done end))
    local refreshed = false
    sess:refresh(function() refreshed = true end)
    assert.is_true(helpers.wait_for(function() return refreshed end))

    local got
    nested.collect(sess, function(list) got = list end)
    assert.is_true(helpers.wait_for(function() return got ~= nil end))

    local by_path = {}
    for _, n in ipairs(got) do by_path[n.path] = n end
    assert.are.equal("external", by_path.ext and by_path.ext.kind)
    assert.are.equal("ignored", by_path.nested and by_path.nested.kind)
    assert.are.equal("unversioned", by_path.unv and by_path.unv.kind)
    assert.is_truthy(by_path["docs/superpowers"])
    assert.are.equal("link", by_path["docs/superpowers"] and by_path["docs/superpowers"].kind)
    assert.are.equal(vim.uv.fs_realpath(other.wc), vim.uv.fs_realpath(by_path["docs/superpowers"].wcroot))
  end)
end)
```

- [ ] **Step 2: Append tests to `tests/workbench_spec.lua`**

```lua
describe("workbench nested working copies", function()
  after_each(function()
    if layout.valid "workbench" then layout.close_view "workbench" end
    vim.cmd "silent! tabonly"
    vim.cmd "silent! only"
  end)

  it("renders a nested working copies section", function()
    local sess = { root = "/wc", revision = 3 }
    local built = workbench.build_list(sess, {}, { selected = {}, collapsed = {} }, 100, {
      { path = "script", kind = "external" },
      { path = "script/openspec", kind = "ignored" },
      { path = "docs/superpowers", kind = "link", wcroot = "/other/wc" },
    })
    local text = table.concat(built.lines, "\n")
    assert.is_truthy(text:find("Nested working copies (3)", 1, true))
    assert.is_truthy(text:find("X  script", 1, true))
    assert.is_truthy(text:find("I  script/openspec", 1, true))
    assert.is_truthy(text:find("→  docs/superpowers", 1, true))
  end)

  it("switches to a nested checkout on <CR>", function()
    if not helpers.has_svn() then
      pending "svn/svnadmin not available"
      return
    end
    local env = helpers.create_repo()
    local other = helpers.create_repo()
    vim.fn.writefile({ "a" }, env.wc .. "/a.txt")
    helpers.sh({ "svn", "add", "a.txt" }, { cwd = env.wc })
    helpers.sh({ "svn", "commit", "-q", "-m", "r1" }, { cwd = env.wc })
    helpers.sh({ "svn", "update", "-q" }, { cwd = env.wc })
    helpers.sh({ "svn", "checkout", "-q", other.url, env.wc .. "/nested" })

    local done, sess = false, nil
    session.open(env.wc, function(_, s)
      sess = s
      done = true
    end)
    assert.is_true(helpers.wait_for(function() return done end))
    workbench.open_session(sess)
    local view = layout.valid "workbench"
    assert.is_truthy(view)
    assert.is_true(helpers.wait_for(function() return view.ctx and view.ctx.nested and #view.ctx.nested > 0 end))

    local row
    for i, it in ipairs(view.ctx.line_items) do
      if it.kind == "nested" and it.nested.path == "nested" then
        row = i
        break
      end
    end
    assert.is_truthy(row)
    vim.api.nvim_set_current_win(view.ctx.list_win)
    vim.api.nvim_win_set_cursor(view.ctx.list_win, { row, 0 })
    vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes("<CR>", true, false, true), "x", false)
    assert.is_true(helpers.wait_for(function()
      local v = layout.valid "workbench"
      return v and v.ctx and v.ctx.session
        and vim.uv.fs_realpath(v.ctx.session.root) == vim.uv.fs_realpath(env.wc .. "/nested")
    end))
  end)

  it("A does not select ignored entries", function()
    if not helpers.has_svn() then
      pending "svn/svnadmin not available"
      return
    end
    local env = helpers.create_repo()
    vim.fn.writefile({ "a" }, env.wc .. "/a.txt")
    helpers.sh({ "svn", "add", "a.txt" }, { cwd = env.wc })
    helpers.sh({ "svn", "commit", "-q", "-m", "r1" }, { cwd = env.wc })
    vim.fn.writefile({ "changed" }, env.wc .. "/a.txt")
    vim.fn.writefile({ "junk" }, env.wc .. "/junk.txt")
    helpers.sh({ "svn", "propset", "svn:ignore", "junk.txt", "." }, { cwd = env.wc })

    local done, sess = false, nil
    session.open(env.wc, function(_, s)
      sess = s
      done = true
    end)
    assert.is_true(helpers.wait_for(function() return done end))
    workbench.open_session(sess)
    local view = layout.valid "workbench"
    assert.is_true(helpers.wait_for(function() return view.ctx and #view.ctx.line_items > 0 end))

    vim.api.nvim_set_current_win(view.ctx.list_win)
    vim.api.nvim_feedkeys("A", "x", false)
    assert.is_true(helpers.wait_for(function() return view.ctx.state.selected["a.txt"] ~= nil end))
    assert.is_nil(view.ctx.state.selected["junk.txt"])
  end)
end)
```

- [ ] **Step 3: Run the new specs and verify they fail**

```bash
cd /Users/cuijieming/work/opensvn.nvim && PLENARY_PATH=$HOME/.local/share/nvim/lazy/plenary.nvim nvim --headless --noplugin -i NONE -u tests/minimal_init.lua \
  -c "lua require('plenary.busted').run('tests/nested_spec.lua')" -c "qa!"
```

Expected: FAIL — `module 'svn.nested' not found`.

```bash
cd /Users/cuijieming/work/opensvn.nvim && PLENARY_PATH=$HOME/.local/share/nvim/lazy/plenary.nvim nvim --headless --noplugin -i NONE -u tests/minimal_init.lua \
  -c "lua require('plenary.busted').run('tests/workbench_spec.lua')" -c "qa!"
```

Expected: the two new tests FAIL (no nested section; `ctx.nested` never set); pre-existing tests pass.

---

### Task 2: Implement detection, rendering and switching

**Files:**
- Create: `lua/svn/nested.lua`
- Modify: `lua/svn/session.lua`
- Modify: `lua/svn/ui/workbench.lua`
- Modify: `lua/svn/ui/highlights.lua`

- [ ] **Step 1: Create `lua/svn/nested.lua`**

```lua
local cli = require "svn.cli"
local info_model = require "svn.model.info"

local M = {}

local function is_dir(path)
  local stat = vim.uv.fs_stat(path)
  return stat ~= nil and stat.type == "directory"
end

local function same_path(a, b)
  local ra = vim.uv.fs_realpath(a) or a
  local rb = vim.uv.fs_realpath(b) or b
  return ra == rb
end

local function resolve_link(session, abs, path, out, done)
  cli.run({ "info", "--xml", "--", abs }, {
    cwd = session.root,
    on_exit = function(res)
      if res.code == 0 then
        local ok, info = pcall(info_model.parse, res.stdout)
        if ok and info.wcroot ~= "" and not same_path(info.wcroot, session.root) then
          table.insert(out, { path = path, kind = "link", wcroot = info.wcroot })
        end
      end
      done()
    end,
  })
end

---Collect nested independent working copies under the session root.
---@param session table
---@param cb fun(list: table[])
function M.collect(session, cb)
  local out = {}
  local seen = {}
  local tasks = {}

  local function add(path, kind, wcroot)
    if seen[path] then return end
    seen[path] = true
    table.insert(out, { path = path, kind = kind, wcroot = wcroot })
  end

  local function scan_children(abs, rel, kind)
    local scan = vim.uv.fs_scandir(abs)
    if not scan then return end
    while true do
      local name, typ = vim.uv.fs_scandir_next(scan)
      if not name then break end
      local child_abs = abs .. "/" .. name
      local child_rel = rel .. "/" .. name
      if not typ then
        local lstat = vim.uv.fs_lstat(child_abs)
        typ = lstat and lstat.type or nil
      end
      if typ == "link" then
        table.insert(tasks, { abs = child_abs, path = child_rel })
      elseif typ == "directory" and is_dir(child_abs .. "/.svn") then
        add(child_rel, kind, child_abs)
      end
    end
  end

  local function scan_candidate(entry)
    local abs = session.root .. "/" .. entry.path
    local stat = vim.uv.fs_stat(abs)
    if not stat or stat.type ~= "directory" then return end
    if entry.item == "external" then
      if is_dir(abs .. "/.svn") then add(entry.path, "external", abs) end
      return
    end
    if is_dir(abs .. "/.svn") then
      add(entry.path, entry.item, abs)
      return
    end
    local lstat = vim.uv.fs_lstat(abs)
    if lstat and lstat.type == "link" then
      table.insert(tasks, { abs = abs, path = entry.path })
      return
    end
    scan_children(abs, entry.path, entry.item)
  end

  for _, entry in ipairs(session.entries) do
    if entry.item == "external" or entry.item == "ignored" or entry.item == "unversioned" then
      scan_candidate(entry)
    end
  end

  local function finish()
    table.sort(out, function(a, b) return a.path < b.path end)
    cb(out)
  end

  if #tasks == 0 then
    finish()
    return
  end
  local pending = #tasks
  for _, task in ipairs(tasks) do
    resolve_link(session, task.abs, task.path, out, function()
      pending = pending - 1
      if pending == 0 then finish() end
    end)
  end
end

return M
```

- [ ] **Step 2: Include ignored entries in the status refresh**

In `lua/svn/session.lua`, change line 84 (inside `Session:refresh`):

```lua
  cli.run({ "status", "--xml", "--no-ignore" }, {
```

- [ ] **Step 3: Add the `SvnExternal` highlight**

In `lua/svn/ui/highlights.lua`, add to the `links` table after `SvnUnversioned`:

```lua
  SvnExternal = "Number",
```

- [ ] **Step 4: Keep ignored entries out of `A` select-all**

In `lua/svn/ui/workbench.lua`, inside `toggle_all`, extend the selectable filter so the now-visible ignored entries (and externals) never become hidden commit selections:

```lua
      if
        e.item ~= "conflicted"
        and not e.tree_conflicted
        and e.item ~= "missing"
        and e.item ~= "ignored"
        and e.item ~= "external"
      then
        ctx.state.selected[e.path] = true
      end
```

- [ ] **Step 5: Register the foldable section and render it**

In `lua/svn/ui/workbench.lua`, add the section entry at the end of `SECTIONS`:

```lua
  { key = "unversioned", title = "Unversioned" },
  { key = "nested", title = "Nested working copies" },
}
```

Change the `M.build_list` signature:

```lua
function M.build_list(session, entries, state, width, nested)
```

Then, immediately before `return { lines = lines, highlights = highlights, items = items }` at the end of `M.build_list`, insert:

```lua
  if nested and #nested > 0 then
    local collapsed = state.collapsed.nested
    table.insert(lines, ("%s %s (%d)"):format(collapsed and "▸" or "▾", "Nested working copies", #nested))
    table.insert(highlights, { line = #lines - 1, group = "SvnHeader" })
    table.insert(items, { kind = "section", section = "nested" })
    if not collapsed then
      for _, n in ipairs(nested) do
        local letter, group
        if n.kind == "external" then
          letter, group = "X", "SvnExternal"
        elseif n.kind == "link" then
          letter, group = "→", "SvnExternal"
        elseif n.kind == "ignored" then
          letter, group = "I", "SvnUnversioned"
        else
          letter, group = "?", "SvnUnversioned"
        end
        local line = ("%s  %s"):format(letter, render.truncate_middle(n.path, path_width))
        if n.kind == "link" and n.wcroot then
          local target = vim.fn.fnamemodify(n.wcroot, ":~")
          local room = width - vim.fn.strdisplaywidth(line) - 5
          if room >= 8 then
            line = line .. "  → " .. render.truncate_middle(target, room)
          end
        end
        table.insert(lines, line)
        table.insert(highlights, { line = #lines - 1, group = group })
        table.insert(items, { kind = "nested", nested = n, section = "nested" })
      end
    end
  end
```

- [ ] **Step 6: Pass nested data to the renderer and rescan after refresh**

In `lua/svn/ui/workbench.lua`, change `render_list`:

```lua
  local built = M.build_list(ctx.session, ctx.session.entries, ctx.state, width, ctx.nested)
```

Add `scan_nested` next to `refresh` (after `current_item`, before `refresh`):

```lua
local function scan_nested(ctx)
  ctx.nested_gen = (ctx.nested_gen or 0) + 1
  local gen = ctx.nested_gen
  require("svn.nested").collect(ctx.session, function(list)
    if gen ~= ctx.nested_gen then return end
    ctx.nested = list
    if layout.valid(VIEW) then render_list(ctx) end
  end)
end
```

Call it at the end of the `refresh` callback:

```lua
    render_list(ctx)
    local item = current_item(ctx)
    if item and item.kind == "entry" then
      require("svn.ui.workbench").preview(ctx, item.entry)
    end
    scan_nested(ctx)
  end)
```

Call it in `do_update` right after its `render_list(ctx)`:

```lua
    ctx.session:refresh(function()
      render_list(ctx)
      scan_nested(ctx)
      local conflicts = {}
```

Initialize the context field in `M.open_session`:

```lua
      state = { selected = {}, collapsed = {} },
      line_items = {},
      nested = {},
```

- [ ] **Step 7: Factor the session switch and wire `<CR>` on nested rows**

In `lua/svn/ui/workbench.lua`, add `switch_to_path` after `ascend_wc`:

```lua
local function switch_to_path(ctx, path)
  session_mod.open(path, function(err, sess)
    if err or not sess then
      vim.notify("Not an SVN working copy: " .. path, vim.log.levels.ERROR, { title = "opensvn" })
      return
    end
    local current = ctx.session and vim.uv.fs_realpath(ctx.session.root)
    local target = vim.uv.fs_realpath(sess.root)
    if current == target then
      vim.notify("Already viewing this working copy: " .. sess.root, vim.log.levels.INFO, { title = "opensvn" })
      return
    end
    M.open_session(sess)
    vim.notify("Working copy: " .. sess.root, vim.log.levels.INFO, { title = "opensvn" })
  end)
end
```

Replace the whole `session_mod.open(...)` block inside `prompt_open` with:

```lua
    switch_to_path(ctx, path)
```

Replace the `<CR>` mapping body:

```lua
  map("<CR>", function()
    local item = current_item(ctx)
    if not item then return end
    if item.kind == "nested" then
      local abs = ctx.session.root .. "/" .. item.nested.path
      local stat = vim.uv.fs_stat(abs)
      if stat and stat.type == "directory" then
        switch_to_path(ctx, abs)
      else
        layout.open_in_previous_tab(abs)
      end
      return
    end
    if item.kind ~= "entry" then return end
    local e = item.entry
    if e.item == "conflicted" or e.tree_conflicted then
      require("svn.ui.conflict").open(ctx.session, e, function() refresh(ctx) end)
      return
    end
    layout.open_in_previous_tab(ctx.session.root .. "/" .. e.path)
  end, "Open file / switch working copy")
```

- [ ] **Step 8: Run the new specs and verify they pass**

```bash
cd /Users/cuijieming/work/opensvn.nvim && PLENARY_PATH=$HOME/.local/share/nvim/lazy/plenary.nvim nvim --headless --noplugin -i NONE -u tests/minimal_init.lua \
  -c "lua require('plenary.busted').run('tests/nested_spec.lua')" -c "qa!"
```

Expected: PASS.

```bash
cd /Users/cuijieming/work/opensvn.nvim && PLENARY_PATH=$HOME/.local/share/nvim/lazy/plenary.nvim nvim --headless --noplugin -i NONE -u tests/minimal_init.lua \
  -c "lua require('plenary.busted').run('tests/workbench_spec.lua')" -c "qa!"
```

Expected: PASS (14 tests).

- [ ] **Step 9: Commit**

```bash
cd /Users/cuijieming/work/opensvn.nvim
git add lua/svn/nested.lua lua/svn/session.lua lua/svn/ui/workbench.lua lua/svn/ui/highlights.lua tests/nested_spec.lua tests/workbench_spec.lua
git commit -m "feat(workbench): list nested working copies and switch with <CR>"
```

---

### Task 3: Help, README and vimdoc

**Files:**
- Modify: `lua/svn/ui/help.lua`
- Modify: `README.md`
- Modify: `doc/opensvn.nvim.txt`

- [ ] **Step 1: Update the `workbench` help table**

After the `"q        close",` line in the `workbench` table, add:

```lua
    "",
    "Nested rows: X external · I ignored · ? unversioned · → symlink",
    "<CR> on a nested row switches to that working copy",
```

- [ ] **Step 2: Update the `all` help table's Workbench section**

After `"  q        close",` in the Workbench block of the `all` table, add:

```lua
    "  Nested working copies (X external · I ignored · ? unversioned · → link)",
    "  are listed below status; <CR> on one switches to that working copy.",
```

- [ ] **Step 3: Update README features**

Change the Workbench feature bullet:

```markdown
- **Workbench** (`:Svn`): sectioned status (conflicts, modified, added, deleted, missing, unversioned), multi-select, per-entry diff preview, target commit, add/remove/revert. Nested working copies — `svn:externals` checkouts, ignored/unversioned checkouts and symlinks into foreign working copies — are listed at the bottom and opened with `<CR>`.
```

- [ ] **Step 4: Update the README nested-checkouts paragraph**

After the existing nested-checkouts paragraph (`P` / `S`), add:

```markdown
Below the status sections the workbench also lists **nested working copies** found anywhere in the checkout: `svn:externals` checkouts (`X`), ignored (`I`) and unversioned (`?`) directories that are their own working copies, and symlinks (`→`) into other working copies (for example `script/docs/superpowers` pointing into a separate `ai_tools` checkout). The list refreshes together with the status and folds like any other section; `<CR>` on a row switches the workbench to that working copy.
```

- [ ] **Step 5: Update the vimdoc workbench section**

In `doc/opensvn.nvim.txt`, after the `P` key line (line with `P          open the parent working copy`), add:

```text
  Nested rows below status: X external, I ignored, ? unversioned, -> symlink
  <CR> on a nested row switches to that working copy
```

After the `P` paragraph, add:

```text
The workbench also lists nested working copies below the status sections:
svn:externals checkouts (X), ignored (I) or unversioned (?) directories
that are their own working copies, and symlinks (->) into other working
copies. The list folds like any other section and refreshes with the status;
<CR> on one switches the workbench to that working copy.
```

- [ ] **Step 6: Commit**

```bash
cd /Users/cuijieming/work/opensvn.nvim
git add lua/svn/ui/help.lua README.md doc/opensvn.nvim.txt
git commit -m "docs: workbench nested working copies"
```

---

### Task 4: Full verification

**Files:**
- No changes (verification only)

- [ ] **Step 1: Format changed Lua files**

```bash
cd /Users/cuijieming/work/opensvn.nvim
stylua lua/svn/nested.lua lua/svn/session.lua lua/svn/ui/workbench.lua lua/svn/ui/highlights.lua lua/svn/ui/help.lua tests/nested_spec.lua tests/workbench_spec.lua
```

Expected: no errors. If stylua is not installed, skip and note it.

- [ ] **Step 2: Run the full test suite**

```bash
cd /Users/cuijieming/work/opensvn.nvim && make test > /tmp/opensvn-test.log 2>&1; echo "exit=$?"; grep -E "Failed :|Errors :" /tmp/opensvn-test.log | sed 's/\x1b\[[0-9;]*m//g' | sort | uniq -c
```

Expected: `exit=0` and every failure/error count line is `0`.

- [ ] **Step 3: Confirm commits and clean tree**

```bash
cd /Users/cuijieming/work/opensvn.nvim
git status --short
git log --oneline -3
```

Expected: clean tree; feature commit plus docs commit (the spec and this plan live in `~/.config/nvim`, not the plugin repo).
