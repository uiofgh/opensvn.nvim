# Nested Working-Copy Changes Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Merge changes from ignored/unversioned/symlinked nested working copies into the workbench status sections and commit them per working copy.

**Architecture:** New `svn.world` maps status entries from the primary session plus refreshed extra sessions into display entries carrying `owner`, `local_path`, `abs_path` and a display `path`. The workbench renders and routes every operation through those entries; `commit.open_groups` commits one group per owning working copy with a shared message.

**Tech Stack:** Lua, Neovim 0.10 API, plenary test harness, real `svn`/`svnadmin` fixtures.

**Spec:** `docs/superpowers/specs/2026-12-08-opensvn-nested-wc-changes-design.md`

---

### Task 1: Failing tests

**Files:**
- Create: `tests/world_spec.lua`
- Create: `tests/nested_commit_spec.lua`
- Modify: `tests/workbench_spec.lua` (append)
- Modify: `tests/commit_spec.lua` (append)

- [ ] **Step 1: Create `tests/world_spec.lua`**

```lua
local world = require "svn.world"

describe("world.rebuild", function()
  it("maps primary and extra working-copy entries with owner metadata", function()
    local primary = { root = "/wc", entries = {
      { path = "a.txt", item = "modified", letter = "M" },
    } }
    local in_tree = { root = "/wc/nested", entries = {
      { path = "b.txt", item = "modified", letter = "M" },
    } }
    local outside = { root = "/other/wc", entries = {
      { path = "c.txt", item = "modified", letter = "M" },
    } }
    local ctx = { session = primary, extra_sessions = { in_tree, outside } }
    world.rebuild(ctx)
    local by_path = {}
    for _, e in ipairs(ctx.entries) do by_path[e.path] = e end
    assert.is_truthy(by_path["a.txt"])
    assert.are.equal(primary, by_path["a.txt"].owner)
    assert.are.equal("a.txt", by_path["a.txt"].local_path)
    assert.is_truthy(by_path["nested/b.txt"])
    assert.are.equal(in_tree, by_path["nested/b.txt"].owner)
    assert.are.equal("b.txt", by_path["nested/b.txt"].local_path)
    local outside_path = vim.fn.fnamemodify("/other/wc/c.txt", ":~")
    assert.is_truthy(by_path[outside_path])
    assert.are.equal(outside, by_path[outside_path].owner)
    assert.are.equal("c.txt", by_path[outside_path].local_path)
  end)
end)
```

- [ ] **Step 2: Append merge and preview-routing tests to `tests/workbench_spec.lua`**

```lua
describe("workbench nested world", function()
  after_each(function()
    if layout.valid "workbench" then layout.close_view "workbench" end
    vim.cmd "silent! tabonly"
    vim.cmd "silent! only"
  end)

  it("routes previews through the owning working copy", function()
    local actions = require "svn.actions"
    local render = require "svn.ui.render"
    local orig = actions.diff_path
    local captured
    actions.diff_path = function(session, path, cb)
      captured = { session = session, path = path }
      cb { code = 0, stdout = "" }
    end
    local buf = render.scratch("preview-routing", { readonly = true })
    local owner = { root = "/other" }
    local ok, err = pcall(workbench.preview, { diff_buf = buf, preview_gen = 0 }, {
      item = "modified",
      path = "~/other/f.lua",
      local_path = "f.lua",
      owner = owner,
    })
    actions.diff_path = orig
    assert.is_true(ok, tostring(err))
    assert.are.equal(owner, captured.session)
    assert.are.equal("f.lua", captured.path)
    vim.api.nvim_buf_delete(buf, { force = true })
  end)

  it("merges changes from ignored and symlinked working copies", function()
    if not helpers.has_svn() then
      pending "svn/svnadmin not available"
      return
    end
    local env = helpers.create_repo()
    local other = helpers.create_repo()
    local third = helpers.create_repo()
    for _, spec in ipairs { { env, "a.txt" }, { other, "b.txt" }, { third, "c.txt" } } do
      local e, name = spec[1], spec[2]
      vim.fn.writefile({ "base" }, e.wc .. "/" .. name)
      helpers.sh({ "svn", "add", name }, { cwd = e.wc })
      helpers.sh({ "svn", "commit", "-q", "-m", "init " .. name }, { cwd = e.wc })
      helpers.sh({ "svn", "update", "-q" }, { cwd = e.wc })
    end
    helpers.sh({ "svn", "checkout", "-q", other.url, env.wc .. "/nested" })
    helpers.sh({ "svn", "propset", "svn:ignore", "nested", "." }, { cwd = env.wc })
    vim.uv.fs_symlink(third.wc, env.wc .. "/link")
    vim.uv.fs_symlink(third.wc, env.wc .. "/link2")
    vim.fn.writefile({ "changed" }, env.wc .. "/a.txt")
    vim.fn.writefile({ "changed" }, env.wc .. "/nested/b.txt")
    vim.fn.writefile({ "changed" }, third.wc .. "/c.txt")

    local done, sess = false, nil
    session.open(env.wc, function(_, s)
      sess = s
      done = true
    end)
    assert.is_true(helpers.wait_for(function() return done end))
    workbench.open_session(sess)
    local view = layout.valid "workbench"
    assert.is_truthy(view)
    assert.is_true(helpers.wait_for(function()
      if not (view.ctx and view.ctx.entries) then return false end
      local seen = {}
      for _, e in ipairs(view.ctx.entries) do seen[e.path] = e end
      return seen["a.txt"] and seen["nested/b.txt"]
    end))

    local by_path, c_entries = {}, {}
    for _, e in ipairs(view.ctx.entries) do
      by_path[e.path] = e
      if e.local_path == "c.txt" then table.insert(c_entries, e) end
    end
    assert.are.equal(vim.uv.fs_realpath(env.wc), vim.uv.fs_realpath(by_path["a.txt"].owner.root))
    assert.are.equal(vim.uv.fs_realpath(env.wc .. "/nested"), vim.uv.fs_realpath(by_path["nested/b.txt"].owner.root))
    assert.are.equal(1, #c_entries)
    assert.are.equal(vim.uv.fs_realpath(third.wc), vim.uv.fs_realpath(c_entries[1].owner.root))
    local outside = vim.fn.fnamemodify(c_entries[1].owner.root .. "/c.txt", ":~")
    assert.are.equal(outside, c_entries[1].path)
  end)
end)
```

- [ ] **Step 3: Append commit grouping tests to `tests/commit_spec.lua`**

```lua
describe("commit.group_manifest_lines", function()
  it("groups files by working copy", function()
    local lines = commit.group_manifest_lines {
      { session = { root = "/proj" }, paths = { "a.c" }, entries = { { path = "a.c", letter = "M" } } },
      { session = { root = "/other" }, paths = { "b.c" }, entries = { { path = "/other/b.c", letter = "M" } } },
    }
    local text = table.concat(lines, "\n")
    assert.is_truthy(text:find("Commit 2 file", 1, true))
    assert.is_truthy(text:find("2 working copies", 1, true))
    assert.is_truthy(text:find("/proj", 1, true))
    assert.is_truthy(text:find("/other", 1, true))
    assert.is_truthy(text:find("M  a.c", 1, true))
  end)
end)
```

- [ ] **Step 4: Create `tests/nested_commit_spec.lua`**

```lua
local helpers = require "tests.helpers"
local session = require "svn.session"
local workbench = require "svn.ui.workbench"
local layout = require "svn.ui.layout"

describe("workbench multi working-copy commit", function()
  if not helpers.has_svn() then
    pending "svn/svnadmin not available"
    return
  end

  after_each(function()
    if layout.valid "commit" then layout.close_view "commit" end
    if layout.valid "workbench" then layout.close_view "workbench" end
    vim.cmd "silent! tabonly"
    vim.cmd "silent! only"
  end)

  it("commits changes from the primary and an ignored nested working copy", function()
    local env = helpers.create_repo()
    local other = helpers.create_repo()
    vim.fn.writefile({ "a" }, env.wc .. "/a.txt")
    helpers.sh({ "svn", "add", "a.txt" }, { cwd = env.wc })
    helpers.sh({ "svn", "commit", "-q", "-m", "r1" }, { cwd = env.wc })
    vim.fn.writefile({ "b" }, other.wc .. "/b.txt")
    helpers.sh({ "svn", "add", "b.txt" }, { cwd = other.wc })
    helpers.sh({ "svn", "commit", "-q", "-m", "b1" }, { cwd = other.wc })
    helpers.sh({ "svn", "checkout", "-q", other.url, env.wc .. "/nested" })
    helpers.sh({ "svn", "propset", "svn:ignore", "nested", "." }, { cwd = env.wc })
    vim.fn.writefile({ "a2" }, env.wc .. "/a.txt")
    vim.fn.writefile({ "b2" }, env.wc .. "/nested/b.txt")

    local done, sess = false, nil
    session.open(env.wc, function(_, s)
      sess = s
      done = true
    end)
    assert.is_true(helpers.wait_for(function() return done end))
    workbench.open_session(sess)
    local view = layout.valid "workbench"
    assert.is_truthy(view)
    assert.is_true(helpers.wait_for(function()
      if not (view.ctx and view.ctx.entries) then return false end
      local seen = {}
      for _, e in ipairs(view.ctx.entries) do seen[e.path] = e end
      return seen["a.txt"] and seen["nested/b.txt"]
    end))

    vim.api.nvim_set_current_win(view.ctx.list_win)
    vim.api.nvim_feedkeys("A", "x", false)
    vim.api.nvim_feedkeys("c", "x", false)

    local commit_view = layout.valid "commit"
    assert.is_truthy(commit_view)
    vim.api.nvim_buf_set_lines(commit_view.msg_buf, 0, -1, false, { "multi wc commit" })
    local msg_win = vim.fn.bufwinid(commit_view.msg_buf)
    assert.is_true(msg_win > 0)
    vim.api.nvim_set_current_win(msg_win)
    vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes("<C-s>", true, false, true), "x", false)

    assert.is_true(helpers.wait_for(function() return layout.valid "commit" == nil end, 20000))

    assert.are.equal("", vim.trim(helpers.sh({ "svn", "status", "-q", "." }, { cwd = env.wc }).stdout))
    assert.are.equal("", vim.trim(helpers.sh({ "svn", "status", "-q", "." }, { cwd = other.wc }).stdout))
    assert.is_truthy(helpers.sh({ "svn", "log", "-l", "1", "." }, { cwd = env.wc }).stdout:find("multi wc commit", 1, true))
    assert.is_truthy(helpers.sh({ "svn", "log", "-l", "1", "." }, { cwd = other.wc }).stdout:find("multi wc commit", 1, true))
  end)
end)
```

- [ ] **Step 5: Run the new specs and verify they fail**

```bash
cd /Users/cuijieming/work/opensvn.nvim && PLENARY_PATH=$HOME/.local/share/nvim/lazy/plenary.nvim nvim --headless --noplugin -i NONE -u tests/minimal_init.lua \
  -c "lua require('plenary.busted').run('tests/world_spec.lua')" -c "qa!"
```

Expected: FAIL — `module 'svn.world' not found`.

```bash
cd /Users/cuijieming/work/opensvn.nvim && PLENARY_PATH=$HOME/.local/share/nvim/lazy/plenary.nvim nvim --headless --noplugin -i NONE -u tests/minimal_init.lua \
  -c "lua require('plenary.busted').run('tests/workbench_spec.lua')" -c "qa!"
```

Expected: the two new tests FAIL; existing tests pass.

```bash
cd /Users/cuijieming/work/opensvn.nvim && PLENARY_PATH=$HOME/.local/share/nvim/lazy/plenary.nvim nvim --headless --noplugin -i NONE -u tests/minimal_init.lua \
  -c "lua require('plenary.busted').run('tests/commit_spec.lua')" -c "qa!" && PLENARY_PATH=$HOME/.local/share/nvim/lazy/plenary.nvim nvim --headless --noplugin -i NONE -u tests/minimal_init.lua \
  -c "lua require('plenary.busted').run('tests/nested_commit_spec.lua')" -c "qa!"
```

Expected: `group_manifest_lines` FAILS; the multi-WC commit test FAILS.

---

### Task 2: Implement `svn.world` and workbench routing

**Files:**
- Create: `lua/svn/world.lua`
- Modify: `lua/svn/ui/workbench.lua`

- [ ] **Step 1: Create `lua/svn/world.lua`**

```lua
local session_mod = require "svn.session"
local nested = require "svn.nested"

local M = {}

local function copy_entry(entry)
  local copy = {}
  for k, v in pairs(entry) do copy[k] = v end
  return copy
end

local function real(path)
  return vim.uv.fs_realpath(path) or path
end

---Map a session's status entries into world entries for the primary view.
---@param session table
---@param primary_root string
---@return table[]
function M.map_entries(session, primary_root)
  local out = {}
  local root = real(primary_root)
  local wc = real(session.root)
  local prefix
  if wc ~= root and wc:sub(1, #root + 1) == root .. "/" then
    prefix = wc:sub(#root + 2)
  end
  for _, entry in ipairs(session.entries) do
    local m = copy_entry(entry)
    m.owner = session
    m.local_path = entry.path
    m.abs_path = session.root .. "/" .. entry.path
    if prefix then
      m.path = prefix .. "/" .. entry.path
    elseif wc ~= root then
      m.path = vim.fn.fnamemodify(m.abs_path, ":~")
    end
    table.insert(out, m)
  end
  return out
end

---Rebuild ctx.entries from the primary session and the extra sessions.
---@param ctx table
function M.rebuild(ctx)
  local list = M.map_entries(ctx.session, ctx.session.root)
  for _, session in ipairs(ctx.extra_sessions or {}) do
    vim.list_extend(list, M.map_entries(session, ctx.session.root))
  end
  table.sort(list, function(a, b) return a.path < b.path end)
  ctx.entries = list
end

---Discover nested working copies and refresh the ones whose changes must be
---merged: ignored, unversioned and symlinked WCs. Externals are skipped
---because the primary status already includes their contents.
---@param session table
---@param cb fun(nested_list: table[], sessions: table[])
function M.collect(session, cb)
  nested.collect(session, function(nested_list)
    local primary = real(session.root)
    local roots, seen = {}, {}
    for _, n in ipairs(nested_list) do
      if n.kind ~= "external" and n.wcroot then
        local key = real(n.wcroot)
        if key ~= primary and not seen[key] then
          seen[key] = true
          table.insert(roots, n.wcroot)
        end
      end
    end
    table.sort(roots)
    if #roots == 0 then
      cb(nested_list, {})
      return
    end
    local sessions = {}
    local pending = #roots
    local function finish()
      table.sort(sessions, function(a, b) return a.root < b.root end)
      cb(nested_list, sessions)
    end
    for _, root in ipairs(roots) do
      session_mod.open(root, function(err, sess)
        if err or not sess then
          pending = pending - 1
          if pending == 0 then finish() end
          return
        end
        sess:refresh(function(refresh_err)
          if not refresh_err then table.insert(sessions, sess) end
          pending = pending - 1
          if pending == 0 then finish() end
        end)
      end)
    end
  end)
end

return M
```

- [ ] **Step 2: Require the module and render merged entries**

At the top of `lua/svn/ui/workbench.lua`, after `local config = require "svn.config"`, add:

```lua
local world = require "svn.world"
```

Change `render_list` to render `ctx.entries`:

```lua
  local built = M.build_list(ctx.session, ctx.entries, ctx.state, width, ctx.nested)
```

Change `entry_by_path` to search `ctx.entries`:

```lua
local function entry_by_path(ctx, path)
  for _, e in ipairs(ctx.entries) do
    if e.path == path then return e end
  end
  return nil
end
```

- [ ] **Step 3: Replace `scan_nested`/`refresh` with the world scan**

Replace the existing `scan_nested` function with:

```lua
local function scan_world(ctx)
  ctx.world_gen = (ctx.world_gen or 0) + 1
  local gen = ctx.world_gen
  world.collect(ctx.session, function(nested_list, sessions)
    if gen ~= ctx.world_gen then return end
    ctx.nested = nested_list
    ctx.extra_sessions = sessions
    world.rebuild(ctx)
    if layout.valid(VIEW) then render_list(ctx) end
  end)
end
```

Replace the body of `refresh` with:

```lua
local function refresh(ctx)
  ctx.session:refresh(function(err)
    if err then
      error_ui.show(err, "Refresh failed. Check :checkhealth svn.")
      return
    end
    world.rebuild(ctx)
    render_list(ctx)
    local item = current_item(ctx)
    if item and item.kind == "entry" then
      require("svn.ui.workbench").preview(ctx, item.entry)
    end
    scan_world(ctx)
  end)
end
```

- [ ] **Step 4: Route previews through the owning session**

Replace `M.preview` with:

```lua
function M.preview(ctx, entry)
  if not entry then return end
  ctx.preview_gen = (ctx.preview_gen or 0) + 1
  local gen = ctx.preview_gen
  local function stale() return gen ~= ctx.preview_gen or not vim.api.nvim_buf_is_valid(ctx.diff_buf) end
  local fallback = config.get().encoding.fallback
  local owner = entry.owner or ctx.session
  local local_path = entry.local_path or entry.path
  local abs = entry.abs_path or (owner.root .. "/" .. local_path)
  if entry.item == "unversioned" then
    local stat = vim.uv.fs_stat(abs)
    if not stat or stat.type ~= "file" then
      set_diff(ctx, { "Unversioned directory.", "", "a add recursively   <CR> open" })
      return
    end
    local ok, data = pcall(vim.fn.readfile, abs)
    if not ok then
      set_diff(ctx, { "Unable to read file: " .. entry.path })
      return
    end
    set_diff(ctx, diff.new_file_lines(entry.path, encoding.decode_lines(data, fallback)))
    return
  end
  if entry.item == "missing" then
    actions.cat_base(owner, local_path, function(res)
      if stale() then return end
      if res.code ~= 0 then
        set_diff(ctx, { "File is missing locally.", "", "R revert   x schedule delete" })
        return
      end
      local content = render.split_lines(res.stdout)
      set_diff(ctx, diff.deleted_file_lines(entry.path, encoding.decode_lines(content, fallback)))
    end)
    return
  end
  actions.diff_path(owner, local_path, function(res)
    if stale() then return end
    if res.code ~= 0 then
      local lines = { "Diff failed" }
      vim.list_extend(lines, render.split_lines(vim.trim(res.stderr or "")))
      set_diff(ctx, lines)
      return
    end
    if res.stdout == "" then
      set_diff(ctx, { "No diff (property-only change or empty file)." })
      return
    end
    local built = diff.render(res.stdout, fallback)
    set_diff(ctx, built.lines, built.highlights)
  end)
end
```

- [ ] **Step 5: Rewrite selection, add, remove and revert routing**

Change `toggle_all` to iterate `ctx.entries`:

```lua
    for _, e in ipairs(ctx.entries) do
```

Rewrite `open_commit`:

```lua
local function open_commit(ctx)
  local paths = selected_paths(ctx)
  if #paths == 0 then
    vim.notify("Select files to commit (Space)", vim.log.levels.WARN, { title = "opensvn" })
    return
  end
  local entries, unversioned, unversioned_dirs = {}, {}, {}
  for _, p in ipairs(paths) do
    local e = entry_by_path(ctx, p)
    if e then
      if e.item == "conflicted" or e.tree_conflicted then
        vim.notify("Resolve conflicts before committing: " .. p, vim.log.levels.WARN, { title = "opensvn" })
        return
      end
      if e.item == "missing" then
        vim.notify("Schedule missing files for deletion first (x): " .. p, vim.log.levels.WARN, { title = "opensvn" })
        return
      end
      if e.item == "unversioned" then
        local owner = e.owner or ctx.session
        local stat = vim.uv.fs_stat(e.abs_path or (owner.root .. "/" .. (e.local_path or e.path)))
        if stat and stat.type == "directory" then
          table.insert(unversioned_dirs, p)
        else
          table.insert(unversioned, e)
          table.insert(entries, e)
        end
      else
        table.insert(entries, e)
      end
    end
  end
  if #unversioned_dirs > 0 then
    vim.notify("Add unversioned directories first (a): " .. table.concat(unversioned_dirs, ", "), vim.log.levels.WARN, { title = "opensvn" })
    return
  end
  local function owner_groups(list)
    local order, map = {}, {}
    for _, e in ipairs(list) do
      local owner = e.owner or ctx.session
      local g = map[owner]
      if not g then
        g = { session = owner, paths = {}, entries = {} }
        map[owner] = g
        table.insert(order, g)
      end
      table.insert(g.paths, e.local_path or e.path)
      table.insert(g.entries, e)
    end
    table.sort(order, function(a, b)
      local ap = a.session == ctx.session
      local bp = b.session == ctx.session
      if ap ~= bp then return ap end
      return a.session.root < b.session.root
    end)
    return order
  end
  local function proceed()
    require("svn.ui.commit").open_groups(owner_groups(entries), function()
      ctx.state.selected = {}
      refresh(ctx)
    end)
  end
  if #unversioned > 0 then
    local labels = {}
    for _, e in ipairs(unversioned) do table.insert(labels, e.path) end
    local preview = table.concat(vim.list_slice(labels, 1, 3), ", ")
    if #labels > 3 then preview = preview .. (" … (+%d)"):format(#labels - 3) end
    dialog.confirm(("Add %d unversioned file(s) and commit?"):format(#unversioned), preview, "Add & Continue", function(ok)
      if not ok then return end
      local groups = owner_groups(unversioned)
      local function add_next(idx)
        local g = groups[idx]
        if not g then
          for _, e in ipairs(unversioned) do
            e.item = "added"
            e.letter = "A"
          end
          proceed()
          return
        end
        actions.add(g.session, g.paths, function(res)
          if res.code ~= 0 then
            error_ui.show(res, "svn add failed")
            return
          end
          add_next(idx + 1)
        end)
      end
      add_next(1)
    end)
  else
    proceed()
  end
end
```

Rewrite `do_revert`:

```lua
local function do_revert(ctx)
  local paths = selected_paths(ctx)
  if #paths == 0 then
    local item = current_item(ctx)
    if item and item.kind == "entry" then paths = { item.entry.path } end
  end
  local order, map = {}, {}
  local labels, total, added = {}, 0, 0
  for _, p in ipairs(paths) do
    local e = entry_by_path(ctx, p)
    if e and e.item ~= "unversioned" and e.item ~= "external" and e.item ~= "ignored" then
      local owner = e.owner or ctx.session
      local g = map[owner]
      if not g then
        g = { session = owner, paths = {} }
        map[owner] = g
        table.insert(order, g)
      end
      table.insert(g.paths, e.local_path or e.path)
      table.insert(labels, e.path)
      total = total + 1
      if e.item == "added" then added = added + 1 end
    end
  end
  if total == 0 then
    vim.notify("No revertable selection", vim.log.levels.WARN, { title = "opensvn" })
    return
  end
  local preview = table.concat(vim.list_slice(labels, 1, 3), ", ")
  if #labels > 3 then preview = preview .. (" … (+%d)"):format(#labels - 3) end
  dialog.confirm(("Revert %d file(s)?"):format(total), preview, ("Revert " .. total .. " file(s)"), function(ok)
    if not ok then return end
    local function revert_next(idx)
      local g = order[idx]
      if not g then
        ctx.state.selected = {}
        local msg = ("Reverted %d file(s)"):format(total)
        if added > 0 then msg = msg .. " · added files kept as unversioned" end
        vim.notify(msg, vim.log.levels.INFO, { title = "opensvn" })
        refresh(ctx)
        return
      end
      actions.revert(g.session, g.paths, function(res)
        if res.code ~= 0 then
          error_ui.show(res, "Revert failed")
          return
        end
        revert_next(idx + 1)
      end)
    end
    revert_next(1)
  end)
end
```

Rewrite `do_add`:

```lua
local function do_add(ctx)
  local selected = selected_paths(ctx)
  local order, map = {}, {}
  local total = 0
  for _, p in ipairs(selected) do
    local e = entry_by_path(ctx, p)
    if e and e.item == "unversioned" then
      local owner = e.owner or ctx.session
      local abs = e.abs_path or (owner.root .. "/" .. (e.local_path or e.path))
      local stat = vim.uv.fs_stat(abs)
      local g = map[owner]
      if not g then
        g = { session = owner, files = {}, dirs = {} }
        map[owner] = g
        table.insert(order, g)
      end
      if stat and stat.type == "directory" then
        table.insert(g.dirs, e.local_path or e.path)
      else
        table.insert(g.files, e.local_path or e.path)
      end
      total = total + 1
    end
  end
  if total == 0 then
    vim.notify("Select unversioned entries first (Space)", vim.log.levels.WARN, { title = "opensvn" })
    return
  end
  local function finish()
    ctx.state.selected = {}
    vim.notify(("Added %d path(s)"):format(total), vim.log.levels.INFO, { title = "opensvn" })
    refresh(ctx)
  end
  local function add_files(next_fn)
    local idx = 1
    local function step()
      local g = order[idx]
      idx = idx + 1
      if not g then return next_fn() end
      if #g.files == 0 then return step() end
      actions.add(g.session, g.files, function(res)
        if res.code ~= 0 then
          error_ui.show(res, "svn add failed")
          return
        end
        step()
      end)
    end
    step()
  end
  local dir_count = 0
  for _, g in ipairs(order) do dir_count = dir_count + #g.dirs end
  if dir_count > 0 then
    local labels = {}
    for _, g in ipairs(order) do
      for _, d in ipairs(g.dirs) do table.insert(labels, d) end
    end
    dialog.confirm(("Add %d directory tree(s) recursively?"):format(dir_count), table.concat(labels, ", "), "Add directories", function(ok)
      if not ok then return end
      local gi, di = 1, 0
      local function step()
        local g = order[gi]
        if not g then return add_files(finish) end
        di = di + 1
        local d = g.dirs[di]
        if not d then
          gi = gi + 1
          di = 0
          return step()
        end
        actions.add_recursive(g.session, d, function(res)
          if res.code ~= 0 then
            error_ui.show(res, "svn add directory failed")
            return
          end
          step()
        end)
      end
      step()
    end)
  else
    add_files(finish)
  end
end
```

Rewrite `do_remove`:

```lua
local function do_remove(ctx)
  local selected = selected_paths(ctx)
  if #selected == 0 then
    local item = current_item(ctx)
    if item and item.kind == "entry" and item.entry.item == "missing" then selected = { item.entry.path } end
  end
  local order, map = {}, {}
  local total = 0
  for _, p in ipairs(selected) do
    local e = entry_by_path(ctx, p)
    if e and e.item == "missing" then
      local owner = e.owner or ctx.session
      local g = map[owner]
      if not g then
        g = { session = owner, paths = {} }
        map[owner] = g
        table.insert(order, g)
      end
      table.insert(g.paths, e.local_path or e.path)
      total = total + 1
    end
  end
  if total == 0 then
    vim.notify("Select missing (!) entries to schedule deletion", vim.log.levels.WARN, { title = "opensvn" })
    return
  end
  local function remove_next(idx)
    local g = order[idx]
    if not g then
      vim.notify(("Scheduled delete for %d file(s) · R reverts"):format(total), vim.log.levels.INFO, { title = "opensvn" })
      refresh(ctx)
      return
    end
    actions.remove(g.session, g.paths, function(res)
      if res.code ~= 0 then
        error_ui.show(res, "svn rm failed")
        return
      end
      remove_next(idx + 1)
    end)
  end
  remove_next(1)
end
```

- [ ] **Step 6: Update `do_update` and the `<CR>`/resolve mappings**

In `do_update`'s refresh callback, replace:

```lua
    ctx.session:refresh(function()
      render_list(ctx)
      scan_nested(ctx)
```

with:

```lua
    ctx.session:refresh(function()
      world.rebuild(ctx)
      render_list(ctx)
      scan_world(ctx)
```

Replace the `<CR>` entry branch:

```lua
    if item.kind ~= "entry" then return end
    local e = item.entry
    if e.item == "conflicted" or e.tree_conflicted then
      local owner = e.owner or ctx.session
      local local_entry = vim.tbl_extend("force", e, { path = e.local_path or e.path })
      require("svn.ui.conflict").open(owner, local_entry, function() refresh(ctx) end)
      return
    end
    layout.open_in_previous_tab(e.abs_path or ((e.owner or ctx.session).root .. "/" .. (e.local_path or e.path)))
```

Replace the `s` resolve mapping body:

```lua
  map("s", function()
    local item = current_item(ctx)
    if not item or item.kind ~= "entry" or not (item.entry.item == "conflicted" or item.entry.tree_conflicted) then
      vim.notify("Select a conflict entry to resolve", vim.log.levels.WARN, { title = "opensvn" })
      return
    end
    local e = item.entry
    local owner = e.owner or ctx.session
    local local_path = e.local_path or e.path
    dialog.confirm(("Mark %s resolved?"):format(e.path), "Keeps the current working file (accept working).", "Mark resolved (accept working)", function(ok)
      if not ok then return end
      actions.resolve(owner, local_path, "working", function(res)
        if res.code ~= 0 then
          error_ui.show(res, "Resolve failed")
          return
        end
        vim.notify("Resolved " .. e.path, vim.log.levels.INFO, { title = "opensvn" })
        refresh(ctx)
      end)
    end)
  end, "Mark conflict resolved")
```

- [ ] **Step 7: Initialize the new context fields**

In `M.open_session`, extend the `ctx` table:

```lua
      state = { selected = {}, collapsed = {} },
      line_items = {},
      entries = {},
      extra_sessions = {},
      nested = {},
```

- [ ] **Step 8: Run the world and workbench specs**

```bash
cd /Users/cuijieming/work/opensvn.nvim && PLENARY_PATH=$HOME/.local/share/nvim/lazy/plenary.nvim nvim --headless --noplugin -i NONE -u tests/minimal_init.lua \
  -c "lua require('plenary.busted').run('tests/world_spec.lua')" -c "qa!"
```

Expected: PASS.

```bash
cd /Users/cuijieming/work/opensvn.nvim && PLENARY_PATH=$HOME/.local/share/nvim/lazy/plenary.nvim nvim --headless --noplugin -i NONE -u tests/minimal_init.lua \
  -c "lua require('plenary.busted').run('tests/workbench_spec.lua')" -c "qa!"
```

Expected: PASS (all tests).

- [ ] **Step 9: Commit**

```bash
cd /Users/cuijieming/work/opensvn.nvim
git add lua/svn/world.lua lua/svn/ui/workbench.lua tests/world_spec.lua tests/workbench_spec.lua
git commit -m "feat(workbench): merge nested working-copy changes and route operations"
```

---

### Task 3: Grouped commits

**Files:**
- Modify: `lua/svn/ui/commit.lua`
- Test: `tests/commit_spec.lua`, `tests/nested_commit_spec.lua` (already written)

- [ ] **Step 1: Add group manifest rendering**

In `lua/svn/ui/commit.lua`, after `M.manifest_lines`, add:

```lua
function M.group_manifest_lines(groups)
  local total = 0
  for _, g in ipairs(groups) do total = total + #g.paths end
  local lines = { ("Commit %d file(s) · %d working copy(ies)"):format(total, #groups), "" }
  for _, g in ipairs(groups) do
    table.insert(lines, vim.fn.fnamemodify(g.session.root, ":~"))
    local entries = vim.deepcopy(g.entries)
    table.sort(entries, function(a, b) return a.path < b.path end)
    for _, e in ipairs(entries) do
      table.insert(lines, ("  %s  %s"):format(e.letter or "M", e.path))
    end
    table.insert(lines, "")
  end
  return lines
end
```

- [ ] **Step 2: Replace `M.open` with a grouped implementation**

Replace the whole existing `function M.open(session, paths, entries, on_done) ... end` with:

```lua
local function ensure_entries(session, paths, entries)
  if entries and #entries > 0 then return entries end
  local map = {}
  for _, e in ipairs(session.entries) do map[e.path] = e end
  local out = {}
  for _, p in ipairs(paths) do
    table.insert(out, map[p] or { path = p, letter = "M" })
  end
  return out
end

function M.open(session, paths, entries, on_done)
  M.open_groups({ { session = session, paths = paths, entries = entries } }, on_done)
end

function M.open_groups(groups, on_done)
  if layout.valid(VIEW) then
    vim.api.nvim_set_current_tabpage(layout.valid(VIEW).tab)
    vim.notify("A commit is already open", vim.log.levels.WARN, { title = "opensvn" })
    return
  end
  local active = {}
  local total = 0
  for _, g in ipairs(groups) do
    if g.paths and #g.paths > 0 then
      g.entries = ensure_entries(g.session, g.paths, g.entries)
      table.insert(active, g)
      total = total + #g.paths
    end
  end
  if #active == 0 then return end
  local manifest_lines = M.group_manifest_lines(active)
  layout.open_tab(VIEW, function(v)
    local manifest_buf = render.scratch("commit-manifest", { readonly = true, filetype = "svncommitmanifest" })
    render.set_buffer(manifest_buf, render.build_lines(manifest_lines))
    local manifest_win = vim.api.nvim_get_current_win()
    vim.api.nvim_win_set_buf(manifest_win, manifest_buf)
    render.set_win_opts(manifest_win)
    vim.api.nvim_win_set_height(manifest_win, math.min(#manifest_lines, 12))
    vim.cmd "belowright split"
    local msg_win = vim.api.nvim_get_current_win()
    local msg_buf = render.scratch("commit-message", { filetype = "svncommit" })
    vim.api.nvim_win_set_buf(msg_win, msg_buf)
    vim.api.nvim_set_current_win(msg_win)
    render.set_win_opts(msg_win)
    vim.api.nvim_set_option_value("wrap", true, { win = msg_win })
    vim.api.nvim_set_option_value("cursorline", false, { win = msg_win })
    v.winbar = "SVN commit · <C-s> submit · q cancel · gh history · ? help"
    render.winbar(msg_win, v.winbar)

    local placeholder_ns = vim.api.nvim_create_namespace("svn-commit-placeholder-" .. msg_buf)
    local function refresh_placeholder()
      vim.api.nvim_buf_clear_namespace(msg_buf, placeholder_ns, 0, -1)
      local lines = message_lines(msg_buf)
      if #lines == 1 and lines[1] == "" then
        vim.api.nvim_buf_set_extmark(msg_buf, placeholder_ns, 0, 0, {
          virt_text = { { "Write commit message · <C-s> commit · q cancel · gh history", "Comment" } },
          virt_text_pos = "eol",
        })
      end
    end
    refresh_placeholder()
    vim.api.nvim_create_autocmd({ "TextChanged", "TextChangedI" }, {
      buffer = msg_buf,
      callback = refresh_placeholder,
    })

    local submitting = false
    local committed = 0
    local revisions = {}
    local function warn(msg)
      vim.notify(msg, vim.log.levels.WARN, { title = "opensvn" })
    end
    local function cancel()
      local msg = M.normalize_message(message_lines(msg_buf))
      if msg == "" then
        layout.close_view(VIEW)
        return
      end
      dialog.confirm("Discard this commit message?", "The working copy will not be committed.", "Discard & close", function(ok)
        if ok then layout.close_view(VIEW) end
      end)
    end
    local function submit()
      if submitting then
        warn "Commit already in progress"
        return
      end
      local msg = M.normalize_message(message_lines(msg_buf))
      if msg == "" then
        warn "Commit message is required"
        vim.api.nvim_set_current_win(msg_win)
        return
      end
      submitting = true
      local function step()
        local g = active[committed + 1]
        if not g then
          submitting = false
          messages.add(msg)
          local revs = table.concat(revisions, ", ")
          vim.notify(("Committed %d file(s)%s"):format(total, revs ~= "" and (" · " .. revs) or ""), vim.log.levels.INFO, { title = "opensvn" })
          layout.close_view(VIEW)
          if on_done then on_done() end
          return
        end
        render.winbar(msg_win, ("SVN commit · committing %d/%d…"):format(committed + 1, #active))
        actions.commit(g.session, g.paths, msg, function(res)
          if res.code ~= 0 then
            submitting = false
            render.winbar(msg_win, v.winbar .. " · failed")
            local err = (res.stderr or "") .. (res.stdout or "")
            local hint = "Commit failed. See details; retry after fixing the cause."
            if err:find("E155011", 1, true) or err:find("E160028", 1, true) or err:find("out of date", 1, true) then
              hint = "Working copy is out of date. Update (u), then retry this commit."
            elseif err:find("E170001", 1, true) or err:find("authorization", 1, true) or err:find("认证", 1, true) then
              hint = "Authentication failed. Run an svn command in a terminal once to cache credentials."
            end
            error_ui.show(res, hint)
            return
          end
          committed = committed + 1
          if res.revision then table.insert(revisions, "r" .. res.revision) end
          step()
        end)
      end
      step()
    end
    local fetching = false
    local function run_insert(found)
      local apply = function()
        vim.api.nvim_buf_set_lines(msg_buf, 0, -1, false, vim.split(found, "\n", { plain = true }))
      end
      if M.normalize_message(message_lines(msg_buf)) == "" then
        apply()
      else
        dialog.confirm("Replace the current commit message?", "The existing text will be overwritten.", "Replace message", function(ok)
          if ok and vim.api.nvim_buf_is_valid(msg_buf) then apply() end
        end)
      end
    end
    local function show_picker(items, title)
      if #items == 0 then
        warn "No recent messages"
        return
      end
      local labels, by_label = {}, {}
      for _, item in ipairs(items) do
        table.insert(labels, item.label)
        by_label[item.label] = item.message
      end
      dialog.select(labels, title, function(choice, idx)
        if not choice then return end
        if not vim.api.nvim_buf_is_valid(msg_buf) then return end
        local found = idx and items[idx] and items[idx].message or by_label[choice]
        if found then run_insert(found) end
      end)
    end
    local function local_history()
      local items = {}
      for _, msg in ipairs(messages.list()) do
        local first = vim.split(msg, "\n", { plain = true })[1] or msg
        table.insert(items, { label = render.truncate_middle(first, LABEL_WIDTH), message = msg })
      end
      show_picker(items, "Recent commit messages (local)")
    end
    local function on_log(res, revs)
      fetching = false
      if not vim.api.nvim_buf_is_valid(msg_buf) then return end
      if submitting then return end
      render.winbar(msg_win, v.winbar)
      if res.code == 0 and revs then
        show_picker(M.history_items(revs), "Recent server messages")
      else
        vim.notify("Server log unavailable; showing local history", vim.log.levels.WARN, { title = "opensvn" })
        local_history()
      end
    end
    local function insert_history()
      if fetching then return end
      fetching = true
      render.winbar(msg_win, "SVN commit · loading recent messages…")
      local ok = pcall(actions.log_recent, active[1].session, config.get().commit.message_history_size, on_log)
      if not ok then on_log({ code = -1 }, nil) end
    end
    for _, b in ipairs { manifest_buf, msg_buf } do
      vim.keymap.set("n", "<C-s>", submit, { buffer = b, silent = true })
      vim.keymap.set("n", "q", cancel, { buffer = b, silent = true })
      vim.keymap.set("n", "gh", insert_history, { buffer = b, silent = true })
      vim.keymap.set("n", "?", function() help.open "commit" end, { buffer = b, silent = true })
    end
    vim.keymap.set("i", "<C-s>", submit, { buffer = msg_buf, silent = true })
    vim.cmd "startinsert"
    v.manifest_buf, v.msg_buf = manifest_buf, msg_buf
  end)
end
```

- [ ] **Step 2: Run the commit specs**

```bash
cd /Users/cuijieming/work/opensvn.nvim && PLENARY_PATH=$HOME/.local/share/nvim/lazy/plenary.nvim nvim --headless --noplugin -i NONE -u tests/minimal_init.lua \
  -c "lua require('plenary.busted').run('tests/commit_spec.lua')" -c "qa!"
```

Expected: PASS.

```bash
cd /Users/cuijieming/work/opensvn.nvim && PLENARY_PATH=$HOME/.local/share/nvim/lazy/plenary.nvim nvim --headless --noplugin -i NONE -u tests/minimal_init.lua \
  -c "lua require('plenary.busted').run('tests/nested_commit_spec.lua')" -c "qa!"
```

Expected: PASS.

- [ ] **Step 3: Commit**

```bash
cd /Users/cuijieming/work/opensvn.nvim
git add lua/svn/ui/commit.lua tests/commit_spec.lua tests/nested_commit_spec.lua
git commit -m "feat(commit): commit selected changes once per working copy"
```

---

### Task 4: Docs

**Files:**
- Modify: `lua/svn/ui/help.lua`
- Modify: `README.md`
- Modify: `doc/opensvn.nvim.txt`

- [ ] **Step 1: Update the workbench help table**

Replace the nested note lines added earlier:

```lua
    "Nested rows: X external · I ignored · ? unversioned · → symlink",
    "<CR> on a nested row switches to that working copy",
```

with:

```lua
    "Nested rows: X external · I ignored · ? unversioned · → symlink",
    "Changes in ignored/unversioned/symlinked nested WCs are merged into",
    "the sections above; c commits once per working copy.",
    "<CR> on a nested row switches to that working copy",
```

- [ ] **Step 2: Update the `all` help table's Workbench section**

Replace:

```lua
    "  Nested working copies (X external · I ignored · ? unversioned · → link)",
    "  are listed below status; <CR> on one switches to that working copy.",
```

with:

```lua
    "  Nested working copies (X external · I ignored · ? unversioned · → link)",
    "  are listed below status; <CR> on one switches to that working copy.",
    "  Changes inside ignored/unversioned/symlinked nested WCs are merged into",
    "  the status sections; c commits once per working copy.",
```

- [ ] **Step 3: Update the README nested paragraph**

Replace the existing nested-working-copies paragraph with:

```markdown
Below the status sections the workbench also lists **nested working copies** found anywhere in the checkout: `svn:externals` checkouts (`X`), ignored (`I`) and unversioned (`?`) directories that are their own working copies, and symlinks (`→`) into other working copies (for example `script/docs/superpowers` pointing into a separate `ai_tools` checkout). Local changes inside ignored, unversioned and symlinked nested working copies are merged into the normal status sections (externals already report through the parent), so they can be selected, diffed, reverted and committed like primary changes. Committing a selection that spans working copies submits one commit per working copy with the same message. `<CR>` on a nested row switches the workbench to that working copy.
```

- [ ] **Step 4: Update the vimdoc**

Replace:

```text
The workbench also lists nested working copies below the status sections:
svn:externals checkouts (X), ignored (I) or unversioned (?) directories
that are their own working copies, and symlinks (->) into other working
copies. The list folds like any other section and refreshes with the status;
<CR> on one switches the workbench to that working copy.
```

with:

```text
The workbench also lists nested working copies below the status sections:
svn:externals checkouts (X), ignored (I) or unversioned (?) directories
that are their own working copies, and symlinks (->) into other working
copies. The list folds like any other section and refreshes with the status;
<CR> on one switches the workbench to that working copy. Changes inside
ignored, unversioned and symlinked nested working copies are merged into the
status sections; committing a selection that spans working copies submits one
commit per working copy with the same message.
```

- [ ] **Step 5: Commit**

```bash
cd /Users/cuijieming/work/opensvn.nvim
git add lua/svn/ui/help.lua README.md doc/opensvn.nvim.txt
git commit -m "docs: nested working-copy changes"
```

---

### Task 5: Full verification

**Files:**
- No changes (verification only)

- [ ] **Step 1: Format changed Lua files**

```bash
cd /Users/cuijieming/work/opensvn.nvim
stylua lua/svn/world.lua lua/svn/ui/workbench.lua lua/svn/ui/commit.lua lua/svn/ui/help.lua tests/world_spec.lua tests/workbench_spec.lua tests/commit_spec.lua tests/nested_commit_spec.lua
```

Expected: no errors. If stylua is not installed, note it and continue.

- [ ] **Step 2: Run the full suite**

```bash
cd /Users/cuijieming/work/opensvn.nvim && make test > /tmp/opensvn-test.log 2>&1; echo "exit=$?"; grep -E "Failed :|Errors :" /tmp/opensvn-test.log | sed 's/\x1b\[[0-9;]*m//g' | sort | uniq -c
```

Expected: `exit=0` and every failure/error count line is `0`.

- [ ] **Step 3: Confirm commits and clean tree**

```bash
cd /Users/cuijieming/work/opensvn.nvim
git status --short
git log --oneline -4
```

Expected: clean tree; feature commits on top (the spec and this plan live in `~/.config/nvim`).
