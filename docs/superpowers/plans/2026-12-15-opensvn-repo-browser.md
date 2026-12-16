# Repository Browser Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Add a read-only repository browser (`:SvnRepo [url]`, workbench/log `B`) with directory listing, file preview, revision switching, URL yank and URL-scoped log view.

**Architecture:** New model `svn.model.list` (parse `svn list --xml`), new actions `repo_info`/`list_url`/`cat_url`, new view `svn.ui.repo` (left list + right preview, lazy per-directory loading via `svn list --depth immediates` and `svn cat`). `svn.ui.log` gains a session-less URL scope so the browser can open path logs without a working copy.

**Tech Stack:** Lua, Neovim 0.10 API, `svn` CLI XML output, plenary test harness with real temporary repositories.

**Spec:** `docs/superpowers/specs/2026-12-15-opensvn-repo-browser-design.md`

---

### Task 1: List model

**Files:**
- Create: `lua/svn/model/list.lua`
- Create: `tests/repo_spec.lua`

- [ ] **Step 1: Create `tests/repo_spec.lua` with model unit tests**

```lua
local helpers = require "tests.helpers"
local list_model = require "svn.model.list"

describe("repo model.list", function()
  it("parses svn list XML into entries with URLs", function()
    local parsed = list_model.parse [[<?xml version="1.0" encoding="UTF-8"?>
<lists>
<list path="file:///repo/trunk">
<entry kind="dir">
<name>sub</name>
<commit revision="3"><author>alice</author><date>2026-12-08T10:00:00.000000Z</date></commit>
</entry>
<entry kind="file">
<name>a.txt</name>
<size>12</size>
<commit revision="2"><author>bob</author><date>2026-12-08T09:00:00.000000Z</date></commit>
</entry>
</list>
</lists>]]
    assert.are.equal("file:///repo/trunk", parsed.path)
    local by_name = {}
    for _, e in ipairs(parsed.entries) do by_name[e.name] = e end
    assert.are.equal("dir", by_name.sub.kind)
    assert.is_nil(by_name.sub.size)
    assert.are.equal("file:///repo/trunk/sub", by_name.sub.url)
    assert.are.equal(3, by_name.sub.revision)
    assert.are.equal("alice", by_name.sub.author)
    assert.are.equal(12, by_name["a.txt"].size)
    assert.are.equal("bob", by_name["a.txt"].author)
    assert.are.equal("file:///repo/trunk/a.txt", by_name["a.txt"].url)
  end)

  it("sorts directories first and then names case-insensitively", function()
    local entries = {
      { name = "zeta.txt", kind = "file" },
      { name = "Beta", kind = "dir" },
      { name = "alpha", kind = "dir" },
      { name = "Alpha.txt", kind = "file" },
    }
    list_model.sort(entries)
    assert.are.equal("alpha", entries[1].name)
    assert.are.equal("Beta", entries[2].name)
    assert.are.equal("Alpha.txt", entries[3].name)
    assert.are.equal("zeta.txt", entries[4].name)
  end)
end)
```

- [ ] **Step 2: Run the tests to verify they fail**

Run: `PLENARY_PATH=$HOME/.local/share/nvim/lazy/plenary.nvim nvim --headless --noplugin -i NONE -u tests/minimal_init.lua -c "lua require('plenary.busted').run('tests/repo_spec.lua')" -c "qa!"`
Expected: FAIL with "module 'svn.model.list' not found".

- [ ] **Step 3: Create `lua/svn/model/list.lua`**

```lua
local xml = require "svn.xml"

local M = {}

local function join(base, name)
  if not base or base == "" then return name end
  return (base:gsub("/+$", "")) .. "/" .. name
end

function M.parse(text)
  local root = xml.parse(text)
  local list = root.name == "list" and root or xml.find(root, "list")
  if not list then error "list: missing list element" end
  local base = xml.attr(list, "path") or ""
  local entries = {}
  for _, e in ipairs(xml.all(list, "entry")) do
    local name = xml.text(xml.find(e, "name"))
    local commit = xml.find(e, "commit")
    local size = xml.text(xml.find(e, "size"))
    table.insert(entries, {
      name = name,
      kind = xml.attr(e, "kind") or "file",
      size = tonumber(size),
      revision = commit and tonumber(xml.attr(commit, "revision")) or nil,
      author = commit and xml.text(xml.find(commit, "author")) or nil,
      date = commit and xml.text(xml.find(commit, "date")) or nil,
      url = join(base, name),
    })
  end
  return { path = base, entries = entries }
end

function M.sort(entries)
  table.sort(entries, function(a, b)
    local ad, bd = a.kind == "dir", b.kind == "dir"
    if ad ~= bd then return ad end
    local an, bn = (a.name or ""):lower(), (b.name or ""):lower()
    if an == bn then return (a.name or "") < (b.name or "") end
    return an < bn
  end)
  return entries
end

return M
```

- [ ] **Step 4: Run the tests to verify they pass**

Run the same command as Step 2. Expected: 2 successes.

- [ ] **Step 5: Commit**

```bash
git add lua/svn/model/list.lua tests/repo_spec.lua
git commit -m "feat(repo): svn list XML model"
```

---

### Task 2: URL actions

**Files:**
- Modify: `lua/svn/actions.lua`
- Test: `tests/actions_spec.lua`

- [ ] **Step 1: Add a failing test to `tests/actions_spec.lua`**

Append inside the existing `describe("actions", ...)` block, before its closing `end)`:

```lua
  it("resolves repo info, lists URL directories and reads URL files", function()
    local env = helpers.create_repo()
    vim.fn.writefile({ "hello" }, env.wc .. "/a.txt")
    helpers.sh({ "svn", "add", "a.txt" }, { cwd = env.wc })
    helpers.sh({ "svn", "commit", "-q", "-m", "r1" }, { cwd = env.wc })
    vim.fn.writefile({ "hello again" }, env.wc .. "/a.txt")
    helpers.sh({ "svn", "commit", "-q", "-m", "r2" }, { cwd = env.wc })

    local done, res, info = false, nil, nil
    actions.repo_info(env.dir, env.url, function(r, i)
      res, info, done = r, i, true
    end)
    assert.is_true(helpers.wait_for(function() return done end))
    assert.are.equal(0, res.code)
    assert.are.equal(env.url, info.repo_root)
    assert.are.equal(env.url, info.url)

    done, res, info = false, nil, nil
    actions.list_url(env.dir, env.url, nil, function(r, parsed)
      res, info, done = r, parsed, true
    end)
    assert.is_true(helpers.wait_for(function() return done end))
    assert.are.equal(0, res.code)
    assert.are.equal(1, #info.entries)
    assert.are.equal("a.txt", info.entries[1].name)
    assert.are.equal(env.url .. "/a.txt", info.entries[1].url)

    done, res = false, nil
    actions.cat_url(env.dir, env.url .. "/a.txt", 1, function(r)
      res, done = r, true
    end)
    assert.is_true(helpers.wait_for(function() return done end))
    assert.are.equal(0, res.code)
    assert.are.equal("hello\n", res.stdout)
  end)
```

- [ ] **Step 2: Run the actions spec to verify it fails**

Run: `PLENARY_PATH=$HOME/.local/share/nvim/lazy/plenary.nvim nvim --headless --noplugin -i NONE -u tests/minimal_init.lua -c "lua require('plenary.busted').run('tests/actions_spec.lua')" -c "qa!"`
Expected: FAIL with "attempt to call field 'repo_info' (a nil value)".

- [ ] **Step 3: Add actions to `lua/svn/actions.lua`**

At the top requires, add:

```lua
local list_model = require "svn.model.list"
```

At the end of the file before `return M`:

```lua
local function rev_arg(rev)
  if rev == nil then return "HEAD" end
  return tostring(rev)
end

function M.repo_info(cwd, url, cb)
  cli.run({ "info", "--xml", "--", url }, {
    cwd = cwd,
    on_exit = function(res)
      if res.code ~= 0 then
        if cb then cb(res, nil) end
        return
      end
      local ok, root = pcall(xml.parse, res.stdout)
      if not ok then
        if cb then cb({ code = -1, stderr = root, stdout = "" }, nil) end
        return
      end
      local entry = xml.find(root, "entry")
      local repo = entry and xml.find(entry, "repository")
      local repo_root = xml.text(xml.find(repo, "root"))
      local resolved_url = xml.text(xml.find(entry, "url"))
      if repo_root == "" or resolved_url == "" then
        if cb then
          cb({ code = -1, stderr = "Unable to resolve repository information for " .. url, stdout = "" }, nil)
        end
        return
      end
      if cb then cb(res, { url = resolved_url, repo_root = repo_root }) end
    end,
  })
end

function M.list_url(cwd, url, rev, cb)
  cli.run({ "list", "--xml", "--depth", "immediates", "-r", rev_arg(rev), "--", url }, {
    cwd = cwd,
    on_exit = function(res)
      if res.code ~= 0 then
        if cb then cb(res, nil) end
        return
      end
      local ok, parsed = pcall(list_model.parse, res.stdout)
      if not ok then
        if cb then cb({ code = -1, stderr = parsed, stdout = "" }, nil) end
        return
      end
      if cb then cb(res, parsed) end
    end,
  })
end

function M.cat_url(cwd, url, rev, cb)
  cli.run({ "cat", "-r", rev_arg(rev), "--", url }, {
    cwd = cwd,
    on_exit = function(res)
      if cb then cb(res) end
    end,
  })
end
```

- [ ] **Step 4: Run the actions spec to verify it passes**

Run the same command as Step 2. Expected: all actions tests pass.

- [ ] **Step 5: Commit**

```bash
git add lua/svn/actions.lua tests/actions_spec.lua
git commit -m "feat(actions): URL info, list and cat"
```

---

### Task 3: Log view URL scope

**Files:**
- Modify: `lua/svn/ui/log.lua`
- Test: `tests/log_view_spec.lua`

- [ ] **Step 1: Add failing tests to `tests/log_view_spec.lua`**

Append inside the existing `describe("log_view remote history", ...)` block before its closing `end)`:

```lua
  it("URL-scoped log works without a working copy", function()
    local env = helpers.create_repo()
    vim.fn.writefile({ "a" }, env.wc .. "/a.txt")
    helpers.sh({ "svn", "add", "a.txt" }, { cwd = env.wc })
    helpers.sh({ "svn", "commit", "-q", "-m", "r1" }, { cwd = env.wc })
    vim.fn.writefile({ "b" }, env.wc .. "/a.txt")
    helpers.sh({ "svn", "commit", "-q", "-m", "r2" }, { cwd = env.wc })
    logview.open(nil, { scope = "url", url = env.url .. "/a.txt", repo_root = env.url, cwd = env.dir, label = "/a.txt" })
    local view = layout.valid "log"
    assert.is_truthy(view)
    local ctx = view.ctx
    assert.are.equal("url", ctx.scope)
    assert.is_nil(ctx.session)
    assert.is_true(helpers.wait_for(function() return #ctx.revisions > 0 end))
    assert.are.equal(2, ctx.revisions[1].revision)
    local header = vim.api.nvim_buf_get_lines(ctx.list_buf, 0, 1, false)[1]
    assert.is_truthy(header:find("URL /a.txt", 1, true))
    assert.is_true(helpers.wait_for(function()
      local buf = ctx.combined and ctx.details_buf or ctx.diff_buf
      local ok, lines = pcall(vim.api.nvim_buf_get_lines, buf, 0, -1, false)
      return ok and table.concat(lines, "\n"):find("+b", 1, true) ~= nil
    end))

    local notes = {}
    local orig_notify = vim.notify
    vim.notify = function(msg) table.insert(notes, msg) end
    vim.api.nvim_set_current_win(ctx.list_win)
    vim.api.nvim_feedkeys("u", "x", false)
    vim.api.nvim_feedkeys("R", "x", false)
    vim.api.nvim_feedkeys("P", "x", false)
    vim.notify = orig_notify
    assert.is_true(#notes >= 3)
    for _, m in ipairs(notes) do
      assert.is_truthy(m:find("working copy", 1, true))
    end
  end)

  it("P in a URL-scoped log with a session switches to WC scope", function()
    local env = helpers.create_repo()
    vim.fn.writefile({ "a" }, env.wc .. "/a.txt")
    helpers.sh({ "svn", "add", "a.txt" }, { cwd = env.wc })
    helpers.sh({ "svn", "commit", "-q", "-m", "r1" }, { cwd = env.wc })
    helpers.sh({ "svn", "update", "-q" }, { cwd = env.wc })
    local done, sess = false, nil
    session.open(env.wc, function(_, s)
      sess = s
      done = true
    end)
    assert.is_true(helpers.wait_for(function() return done end))
    logview.open(sess, { scope = "url", url = env.url .. "/a.txt", repo_root = env.url, cwd = env.wc })
    local view = layout.valid "log"
    local ctx = view.ctx
    assert.is_true(helpers.wait_for(function() return #ctx.revisions > 0 end))
    assert.are.equal("url", ctx.scope)
    vim.api.nvim_set_current_win(ctx.list_win)
    vim.api.nvim_feedkeys("P", "x", false)
    assert.is_true(helpers.wait_for(function()
      return ctx.scope == "wc" and ctx.target_url == sess.url
    end))
  end)
```

- [ ] **Step 2: Run the log view spec to verify the new tests fail**

Run: `PLENARY_PATH=$HOME/.local/share/nvim/lazy/plenary.nvim nvim --headless --noplugin -i NONE -u tests/minimal_init.lua -c "lua require('plenary.busted').run('tests/log_view_spec.lua')" -c "qa!"`
Expected: FAIL with "attempt to index local 'session' (a nil value)".

- [ ] **Step 3: Modify `lua/svn/ui/log.lua`**

3a. In `M.scope_label(ctx)` add the URL branch after the `wc` branch:

```lua
  if ctx.scope == "url" then
    local label = ctx.label
    if not label and ctx.repo_root and ctx.target_url then
      if ctx.target_url == ctx.repo_root then
        label = "/"
      elseif ctx.target_url:sub(1, #ctx.repo_root + 1) == ctx.repo_root .. "/" then
        label = "/" .. ctx.target_url:sub(#ctx.repo_root + 2)
      else
        label = ctx.target_url
      end
    end
    return "URL " .. (label or ctx.target_url or "?")
  end
```

3b. Add a helper after `M.scope_label` and before `update_winbar`:

```lua
local function base_revision(ctx)
  if ctx.scope == "url" then return nil end
  return ctx.session and ctx.session.revision or nil
end
```

3c. In `update_winbar(ctx)` replace the busy/base lines with:

```lua
  local busy = (ctx.session and ctx.session.busy) and " · busy…" or ""
  local loading = ctx.loading and (ctx.search_query and " · searching…" or " · loading…") or ""
  local range = ""
  if not ctx.loading and ctx.revisions[1] then
    local top = ctx.revisions[1].revision
    local bottom = ctx.revisions[#ctx.revisions].revision
    range = top == bottom and (" · r" .. top) or (" · r" .. top .. ".." .. bottom)
  end
  local base_rev = base_revision(ctx)
  local base = base_rev and base_rev > 0 and (" · base r" .. base_rev) or ""
```

3d. In `render_list(ctx)` replace `M.build_rows(ctx.revisions, width, ctx.session.revision)` with:

```lua
  local body, body_marks, line_to_rev, rev_to_line = M.build_rows(ctx.revisions, width, base_revision(ctx))
```

3e. In `load_page(ctx, append)` replace `cwd = ctx.session.root,` with `cwd = ctx.cwd,`.

3f. In `fetch_diff(ctx, rev, repo_path)` replace `actions.diff_rev(ctx.session, rev, repo_path, function(res)` with `actions.diff_rev(ctx.origin, rev, repo_path, function(res)`.

3g. In `search_fetch(ctx, auto_continue)` replace `actions.search_log(ctx.session, ctx.target_url, ...` with `actions.search_log(ctx.origin, ctx.target_url, ...`.

3h. In `start_search(ctx, query)` replace `actions.head_revision(ctx.session, ctx.target_url, ...` with `actions.head_revision(ctx.origin, ctx.target_url, ...`.

3i. In `resolve_file_url(ctx, cb)` replace `actions.file_url(ctx.session, ctx.file_path, ...` with `actions.file_url(ctx.origin, ctx.file_path, ...`.

3j. Replace `set_target(ctx, cb)` with:

```lua
local function set_target(ctx, cb)
  if ctx.scope == "file" then
    resolve_file_url(ctx, function(url)
      if not url then return end
      ctx.target_url = url
      if cb then cb() end
    end)
  elseif ctx.scope == "url" then
    ctx.target_url = ctx.url
    if cb then cb() end
  else
    ctx.target_url = ctx.session.url
    if cb then cb() end
  end
end
```

3k. Replace `log_up(ctx)` with:

```lua
local function log_up(ctx)
  if ctx.scope == "wc" then
    ascend_wc(ctx)
  elseif ctx.scope == "url" then
    if ctx.session then
      switch_to_wc(ctx)
    else
      vim.notify("URL scope has no working copy; press S to open a path", vim.log.levels.WARN, { title = "opensvn" })
    end
  else
    switch_to_wc(ctx)
  end
end
```

3l. In `do_update(ctx)` add a guard as the first statement:

```lua
  if not ctx.session then
    vim.notify("Update needs a working copy; press S to open a log from a working copy", vim.log.levels.WARN, { title = "opensvn" })
    return
  end
```

3m. In `merge_rev(ctx)` add a guard as the first statement:

```lua
  if not ctx.session then
    vim.notify("Reverse-merge needs a working copy; press S to open a log from a working copy", vim.log.levels.WARN, { title = "opensvn" })
    return
  end
```

3n. In `merge_file(ctx)` add the same guard as `merge_rev` as the first statement.

3o. In `prompt_scope(ctx)` replace the `base` line with:

```lua
  local base = ctx.file_path or (ctx.session and ctx.session.root) or ctx.cwd
```

3p. In `setup_keymaps(ctx)` inside `common(buf)` add:

```lua
    map(buf, "B", function()
      require("svn.ui.repo").open { session = ctx.session, url = ctx.target_url, cwd = ctx.cwd }
    end, "Repository browser")
```

3q. In `create_view(ctx)` wrap the subscription:

```lua
  if ctx.session then
    ctx.unsubscribe = ctx.session:subscribe(function(event)
      if not layout.valid(VIEW) then return end
      if event == "busy" then update_winbar(ctx) end
    end)
  end
```

3r. Replace the ctx construction in `M.open(session, opts)` with:

```lua
  local cwd = (session and session.root) or opts.cwd or vim.uv.cwd()
  local repo_root = (session and session.repo_root) or opts.repo_root
  local ctx = {
    session = session,
    origin = session or { root = cwd, repo_root = repo_root },
    cwd = cwd,
    repo_root = repo_root,
    url = opts.url,
    label = opts.label,
    scope = opts.scope or (opts.file_path and "file") or (opts.url and "url") or "wc",
    file_path = opts.file_path,
    path_kind = path_kind,
    pinned_rev = opts.revision,
    revisions = {},
    diff_cache = {},
    search_highlights = {},
    gen = 0,
    diff_gen = 0,
    sel_gen = 0,
  }
```

- [ ] **Step 4: Run the log view spec to verify it passes**

Run the same command as Step 2. Expected: all tests pass (new tests + pre-existing log view tests).

- [ ] **Step 5: Commit**

```bash
git add lua/svn/ui/log.lua tests/log_view_spec.lua
git commit -m "feat(log): URL scope and session-less logs"
```

---

### Task 4: Repo view core — listing, navigation, preview

**Files:**
- Modify: `lua/svn/config.lua`
- Modify: `lua/svn/ui/highlights.lua`
- Create: `lua/svn/ui/repo.lua`
- Test: `tests/repo_spec.lua`

- [ ] **Step 1: Add failing integration tests to `tests/repo_spec.lua`**

Append to `tests/repo_spec.lua`:

```lua
local session = require "svn.session"
local layout = require "svn.ui.layout"
local repo = require "svn.ui.repo"
local config = require "svn.config"

local function open_session(path)
  local done, s = false, nil
  session.open(path, function(_, sess)
    s = sess
    done = true
  end)
  assert.is_true(helpers.wait_for(function() return done end))
  return s
end

local function buf_text(buf)
  return table.concat(vim.api.nvim_buf_get_lines(buf, 0, -1, false), "\n")
end

local function press(win, lhs)
  vim.api.nvim_set_current_win(win)
  vim.api.nvim_feedkeys(lhs, "x", false)
end

local function seed_repo()
  local env = helpers.create_repo()
  vim.fn.mkdir(env.wc .. "/trunk/sub", "p")
  vim.fn.mkdir(env.wc .. "/branches", "p")
  vim.fn.mkdir(env.wc .. "/empty", "p")
  vim.fn.writefile({ "hello v1" }, env.wc .. "/a.txt")
  vim.fn.writefile({ "lib" }, env.wc .. "/trunk/sub/lib.txt")
  vim.fn.writefile({ "return 1" }, env.wc .. "/trunk/main.lua")
  helpers.sh({ "svn", "add", "trunk", "branches", "empty", "a.txt" }, { cwd = env.wc })
  helpers.sh({ "svn", "commit", "-q", "-m", "r1 layout" }, { cwd = env.wc })
  helpers.sh({ "svn", "update", "-q" }, { cwd = env.wc })
  vim.fn.writefile({ "hello v2" }, env.wc .. "/a.txt")
  helpers.sh({ "svn", "commit", "-q", "-m", "r2 update" }, { cwd = env.wc })
  helpers.sh({ "svn", "update", "-q" }, { cwd = env.wc })
  return env
end

describe("repository browser", function()
  if not helpers.has_svn() then
    pending "svn/svnadmin not available"
    return
  end

  after_each(function()
    for _, name in ipairs { "repo", "log", "workbench" } do
      if layout.valid(name) then layout.close_view(name) end
    end
    vim.cmd "silent! tabonly"
    vim.cmd "silent! only"
    config.setup {}
  end)

  it("lists root directories first and previews files with filetype", function()
    local env = seed_repo()
    local sess = open_session(env.wc)
    repo.open { session = sess }
    local view = layout.valid "repo"
    assert.is_truthy(view)
    local ctx = view.ctx
    assert.are.equal("svnrepo", vim.bo[ctx.list_buf].filetype)
    assert.is_true(helpers.wait_for(function() return #ctx.entries == 4 end))
    assert.are.equal("/", ctx.path)
    assert.are.equal("branches", ctx.entries[1].name)
    assert.are.equal("empty", ctx.entries[2].name)
    assert.are.equal("trunk", ctx.entries[3].name)
    assert.are.equal("a.txt", ctx.entries[4].name)
    assert.are.equal("dir", ctx.entries[1].kind)
    assert.are.equal("file", ctx.entries[4].kind)
    local header = vim.api.nvim_buf_get_lines(ctx.list_buf, 0, 1, false)[1]
    assert.is_truthy(header:find("Repo / @HEAD", 1, true))
    assert.is_truthy(buf_text(ctx.list_buf):find("▸ trunk/", 1, true))

    press(ctx.list_win, "G")
    assert.is_true(helpers.wait_for(function()
      return ctx.selected_entry and ctx.selected_entry.name == "a.txt"
    end))
    assert.is_true(helpers.wait_for(function()
      return buf_text(ctx.preview_buf):find("hello v2", 1, true) ~= nil
    end))

    press(ctx.list_win, "3k")
    assert.is_true(helpers.wait_for(function() return ctx.selected_entry and ctx.selected_entry.name == "branches" end))
    assert.is_true(helpers.wait_for(function()
      return buf_text(ctx.preview_buf):find("Directory /branches", 1, true) ~= nil
    end))
  end)

  it("enters directories, climbs back and shows lua filetype", function()
    local env = seed_repo()
    local sess = open_session(env.wc)
    repo.open { session = sess }
    local ctx = layout.valid("repo").ctx
    assert.is_true(helpers.wait_for(function() return #ctx.entries == 4 end))
    press(ctx.list_win, "j")
    press(ctx.list_win, "j")
    assert.is_true(helpers.wait_for(function()
      return ctx.selected_entry and ctx.selected_entry.name == "trunk"
    end))
    press(ctx.list_win, "l")
    assert.is_true(helpers.wait_for(function() return ctx.path == "/trunk" and #ctx.entries == 2 end))
    assert.are.equal("sub", ctx.entries[1].name)
    assert.are.equal("main.lua", ctx.entries[2].name)
    press(ctx.list_win, "j")
    assert.is_true(helpers.wait_for(function()
      return ctx.selected_entry and ctx.selected_entry.name == "main.lua"
    end))
    assert.is_true(helpers.wait_for(function()
      return buf_text(ctx.preview_buf):find("return 1", 1, true) ~= nil
    end))
    assert.are.equal("lua", vim.bo[ctx.preview_buf].filetype)
    press(ctx.list_win, "h")
    assert.is_true(helpers.wait_for(function()
      return ctx.path == "/" and ctx.entries[1] and ctx.entries[1].name == "branches"
    end))
    local notes = {}
    local orig_notify = vim.notify
    vim.notify = function(msg) table.insert(notes, msg) end
    press(ctx.list_win, "h")
    vim.notify = orig_notify
    assert.are.equal("/", ctx.path)
    assert.is_true(#notes > 0 and notes[1]:find("repository root", 1, true) ~= nil)
  end)

  it("shows empty directories and binary/oversize placeholders", function()
    local env = helpers.create_repo()
    vim.fn.writefile({ "x" }, env.wc .. "/small.txt")
    local big = {}
    for i = 1, 40 do table.insert(big, "line " .. i) end
    vim.fn.writefile(big, env.wc .. "/big.txt")
    local fd = vim.uv.fs_open(env.wc .. "/bin.dat", "w", 420)
    vim.uv.fs_write(fd, "ab\0cd", 0)
    vim.uv.fs_close(fd)
    vim.fn.mkdir(env.wc .. "/emptydir", "p")
    helpers.sh({ "svn", "add", "small.txt", "big.txt", "bin.dat", "emptydir" }, { cwd = env.wc })
    helpers.sh({ "svn", "commit", "-q", "-m", "r1" }, { cwd = env.wc })
    helpers.sh({ "svn", "update", "-q" }, { cwd = env.wc })

    config.setup { repo = { preview_max_bytes = 64 } }
    local sess = open_session(env.wc)
    repo.open { session = sess }
    local ctx = layout.valid("repo").ctx
    assert.is_true(helpers.wait_for(function() return #ctx.entries == 4 end))
    -- sorted: emptydir/, big.txt, bin.dat, small.txt
    assert.are.equal("emptydir", ctx.entries[1].name)
    assert.are.equal("big.txt", ctx.entries[2].name)
    assert.are.equal("bin.dat", ctx.entries[3].name)
    assert.are.equal("small.txt", ctx.entries[4].name)
    press(ctx.list_win, "j")
    assert.is_true(helpers.wait_for(function()
      return ctx.selected_entry and ctx.selected_entry.name == "big.txt"
    end))
    assert.is_true(helpers.wait_for(function()
      return buf_text(ctx.preview_buf):find("File too large to preview", 1, true) ~= nil
    end))
    press(ctx.list_win, "j")
    assert.is_true(helpers.wait_for(function()
      return ctx.selected_entry and ctx.selected_entry.name == "bin.dat"
    end))
    assert.is_true(helpers.wait_for(function()
      return buf_text(ctx.preview_buf):find("[binary file", 1, true) ~= nil
    end))
    press(ctx.list_win, "2k")
    assert.is_true(helpers.wait_for(function()
      return ctx.selected_entry and ctx.selected_entry.name == "emptydir"
    end))
    press(ctx.list_win, "l")
    assert.is_true(helpers.wait_for(function() return ctx.path == "/emptydir" end))
    assert.is_true(helpers.wait_for(function()
      return buf_text(ctx.list_buf):find("Empty directory", 1, true) ~= nil
    end))
  end)
end)
```

- [ ] **Step 2: Run the repo spec to verify the new tests fail**

Run: `PLENARY_PATH=$HOME/.local/share/nvim/lazy/plenary.nvim nvim --headless --noplugin -i NONE -u tests/minimal_init.lua -c "lua require('plenary.busted').run('tests/repo_spec.lua')" -c "qa!"`
Expected: FAIL with "module 'svn.ui.repo' not found".

- [ ] **Step 3: Update config and highlights**

In `lua/svn/config.lua`:

```lua
  ui = { sidebar_ratio = 0.4, log_list_ratio = 0.5, repo_list_ratio = 0.5, min_split_width = 100, min_log_split_width = 120 },
  repo = { preview_max_bytes = 524288, debounce_ms = 120 },
  keymaps = { workbench = true, log = true, commit = true, repo = true },
```

In `lua/svn/ui/highlights.lua` add to `links`:

```lua
  SvnDirectory = "Directory",
```

- [ ] **Step 4: Create `lua/svn/ui/repo.lua`**

```lua
local render = require "svn.ui.render"
local layout = require "svn.ui.layout"
local help = require "svn.ui.help"
local error_ui = require "svn.ui.error"
local actions = require "svn.actions"
local list_model = require "svn.model.list"
local encoding = require "svn.encoding"
local config = require "svn.config"
local time = require "svn.time"

local M = {}

local VIEW = "repo"

local function trim_slash(url)
  return (url or ""):gsub("/+$", "")
end

local function rev_label(ctx)
  return ctx.revision and ("r" .. ctx.revision) or "HEAD"
end

local function fmt_date(iso)
  return time.format(iso, "%Y-%m-%d %H:%M")
end

function M.fmt_size(n)
  if not n then return "-" end
  if n < 1024 then return tostring(n) end
  local units = { "K", "M", "G", "T" }
  local value = n
  local unit = "K"
  for _, u in ipairs(units) do
    value = value / 1024
    unit = u
    if value < 1024 then break end
  end
  if value >= 100 then return ("%d%s"):format(math.floor(value + 0.5), unit) end
  return ("%.1f%s"):format(value, unit)
end

function M.relative_path(repo_root, url)
  repo_root = trim_slash(repo_root)
  url = trim_slash(url)
  if url == repo_root then return "/" end
  local prefix = repo_root .. "/"
  if url:sub(1, #prefix) == prefix then return "/" .. url:sub(#prefix + 1) end
  return url
end

local function parent_url(url)
  return url:match "^(.*)/[^/]+$"
end

function M.build_row(entry, width)
  local prefix = entry.kind == "dir" and "▸" or " "
  local name = entry.kind == "dir" and (entry.name .. "/") or entry.name
  local size = entry.kind == "file" and M.fmt_size(entry.size) or "-"
  local row = ("%s %s  %s  r%-5d %-10s %s"):format(
    prefix,
    name,
    size,
    entry.revision or 0,
    (entry.author or "?"):sub(1, 10),
    fmt_date(entry.date)
  )
  return render.truncate_middle(row, width)
end

local function update_winbar(ctx)
  if vim.api.nvim_win_is_valid(ctx.list_win) then
    local busy = (ctx.session and ctx.session.busy) and " · busy…" or ""
    local loading = ctx.loading_list and " · loading…" or ""
    render.winbar(ctx.list_win, ("SVN repo · %s @%s%s%s · ? help"):format(ctx.path, rev_label(ctx), loading, busy))
  end
  if vim.api.nvim_win_is_valid(ctx.preview_win) then
    local entry = ctx.selected_entry
    local title = entry and ("preview · %s @%s"):format(entry.name, rev_label(ctx)) or "preview"
    render.winbar(ctx.preview_win, title .. " · ? help")
  end
end

local function render_list(ctx)
  if not vim.api.nvim_buf_is_valid(ctx.list_buf) then return end
  local width = vim.api.nvim_win_get_width(ctx.list_win)
  local header = ("Repo %s @%s%s"):format(ctx.path, rev_label(ctx), ctx.loading_list and " · loading…" or "")
  local lines = { render.truncate_middle(header, width) }
  local highlights = { { line = 0, group = "SvnHeader" } }
  ctx.line_to_entry = {}
  if ctx.loading_list then
    table.insert(lines, "Loading directory…")
  elseif ctx.list_error then
    table.insert(lines, "Failed to load directory · r retry · @ revision")
  elseif #ctx.entries == 0 then
    table.insert(lines, "Empty directory · h up · @ revision · ? help")
  else
    for i, entry in ipairs(ctx.entries) do
      table.insert(lines, M.build_row(entry, width))
      if entry.kind == "dir" then
        table.insert(highlights, { line = #lines - 1, group = "SvnDirectory" })
      end
      ctx.line_to_entry[#lines] = i
    end
  end
  render.set_buffer(ctx.list_buf, { lines = lines, highlights = highlights })
  if vim.api.nvim_win_is_valid(ctx.list_win) then
    local cur = vim.api.nvim_win_get_cursor(ctx.list_win)[1]
    if cur > #lines then pcall(vim.api.nvim_win_set_cursor, ctx.list_win, { #lines, 0 }) end
  end
  update_winbar(ctx)
end

local function render_preview(ctx, built)
  if not vim.api.nvim_buf_is_valid(ctx.preview_buf) then return end
  local ft = built.filetype or ""
  if vim.bo[ctx.preview_buf].filetype ~= ft then
    vim.bo[ctx.preview_buf].filetype = ft
  end
  render.set_buffer(ctx.preview_buf, { lines = built.lines or {}, highlights = built.highlights })
end

local function filetype_for(name)
  local ok, ft = pcall(vim.filetype.match, { filename = name })
  if ok and ft then return ft end
  return ""
end

local function placeholder(text)
  return { lines = { text }, filetype = "" }
end

local function binary_placeholder(entry, data)
  local size = entry.size or (data and #data) or nil
  return placeholder(("[binary file · %s]"):format(size and M.fmt_size(size) or "size unknown"))
end

local function decode_content(entry, data, max)
  if max and max > 0 and #data > max then
    return placeholder(("File too large to preview (%s > %s)"):format(M.fmt_size(#data), M.fmt_size(max)))
  end
  if data:find("\0", 1, true) then return binary_placeholder(entry, data) end
  local lines = render.split_lines(data)
  if #lines == 0 then return placeholder "(empty file)" end
  local fallbacks = config.get().encoding.fallback
  for i, l in ipairs(lines) do
    local text, enc = encoding.decode_line(l, fallbacks)
    if text then
      lines[i] = text
    elseif enc == "binary" then
      return binary_placeholder(entry, data)
    else
      lines[i] = encoding.display_line(l, fallbacks)
    end
  end
  return { lines = lines, filetype = filetype_for(entry.name) }
end

local function dir_summary(ctx, entry)
  local lines = {
    ("Directory %s"):format(M.relative_path(ctx.repo_root, entry.url)),
    "",
    ("Last changed r%d · %s · %s"):format(entry.revision or 0, entry.author or "?", fmt_date(entry.date)),
    "",
    "Press l or <CR> to enter",
  }
  return { lines = lines, highlights = { { line = 0, group = "SvnHeader" } } }
end

local function fetch_preview(ctx, entry)
  local key = rev_label(ctx) .. "|" .. entry.url
  ctx.preview_gen = (ctx.preview_gen or 0) + 1
  local gen = ctx.preview_gen
  local cached = ctx.preview_cache[key]
  if cached then
    render_preview(ctx, cached)
    update_winbar(ctx)
    return
  end
  local max = config.get().repo.preview_max_bytes
  if entry.kind == "file" and entry.size and max and max > 0 and entry.size > max then
    local built = placeholder(("File too large to preview (%s > %s)"):format(M.fmt_size(entry.size), M.fmt_size(max)))
    ctx.preview_cache[key] = built
    render_preview(ctx, built)
    update_winbar(ctx)
    return
  end
  render_preview(ctx, { lines = { "Loading " .. entry.name .. "…" } })
  actions.cat_url(ctx.cwd, entry.url, ctx.revision, function(res)
    if gen ~= ctx.preview_gen then return end
    if not layout.valid(VIEW) then return end
    if ctx.selected_url ~= entry.url then return end
    local built
    if res.code ~= 0 then
      local lines = { "Preview failed" }
      vim.list_extend(lines, render.split_lines(vim.trim(res.stderr or "")))
      built = { lines = lines, filetype = "" }
    elseif res.stdout == "" then
      built = placeholder "(empty file)"
    else
      built = decode_content(entry, res.stdout, max)
    end
    ctx.preview_cache[key] = built
    render_preview(ctx, built)
  end)
end

local function select_entry(ctx, idx)
  local entry = ctx.entries[idx]
  if not entry then return end
  if ctx.selected_url == entry.url then return end
  ctx.selected_entry = entry
  ctx.selected_url = entry.url
  update_winbar(ctx)
  if entry.kind == "dir" then
    ctx.preview_gen = (ctx.preview_gen or 0) + 1
    render_preview(ctx, dir_summary(ctx, entry))
    return
  end
  fetch_preview(ctx, entry)
end

local function select_first(ctx)
  if ctx.entries[1] then
    pcall(vim.api.nvim_win_set_cursor, ctx.list_win, { 2, 0 })
    select_entry(ctx, 1)
  else
    render_preview(ctx, { lines = { "Empty directory" } })
  end
end

local function load_dir(ctx)
  local key = rev_label(ctx) .. "|" .. ctx.url
  ctx.list_gen = (ctx.list_gen or 0) + 1
  local gen = ctx.list_gen
  ctx.selected_entry, ctx.selected_url = nil, nil
  ctx.preview_gen = (ctx.preview_gen or 0) + 1
  local cached = ctx.list_cache[key]
  if cached then
    ctx.entries = cached
    ctx.list_error = false
    ctx.loading_list = false
    render_list(ctx)
    select_first(ctx)
    return
  end
  ctx.entries = {}
  ctx.list_error = false
  ctx.loading_list = true
  render_list(ctx)
  render_preview(ctx, { lines = { "Loading directory…" } })
  actions.list_url(ctx.cwd, ctx.url, ctx.revision, function(res, parsed)
    if gen ~= ctx.list_gen then return end
    if not layout.valid(VIEW) then return end
    ctx.loading_list = false
    if not parsed then
      ctx.list_error = true
      ctx.entries = {}
      render_list(ctx)
      render_preview(ctx, { lines = { "Listing failed" } })
      error_ui.show(res, "Repository listing failed. Check network/repository access.")
      return
    end
    local entries = list_model.sort(parsed.entries or {})
    ctx.list_cache[key] = entries
    ctx.entries = entries
    ctx.list_error = false
    render_list(ctx)
    select_first(ctx)
  end)
end

local function cursor_entry(ctx)
  if not vim.api.nvim_win_is_valid(ctx.list_win) then return nil end
  local line = vim.api.nvim_win_get_cursor(ctx.list_win)[1]
  local idx = ctx.line_to_entry and ctx.line_to_entry[line]
  return idx and ctx.entries[idx] or nil
end

local function enter_dir(ctx, url)
  url = trim_slash(url)
  if url == ctx.url then return end
  ctx.url = url
  ctx.path = M.relative_path(ctx.repo_root, ctx.url)
  load_dir(ctx)
end

local function go_up(ctx)
  if ctx.url == ctx.repo_root then
    vim.notify("Already at the repository root", vim.log.levels.INFO, { title = "opensvn" })
    return
  end
  local parent = parent_url(ctx.url)
  if not parent or #parent < #ctx.repo_root then parent = ctx.repo_root end
  enter_dir(ctx, parent)
end

local function setup_keymaps(ctx)
  local function map(buf, lhs, fn, desc)
    vim.keymap.set("n", lhs, fn, { buffer = buf, silent = true, nowait = true, desc = desc })
  end
  local panes = { ctx.list_win, ctx.preview_win }
  local function close()
    if ctx.augroup then pcall(vim.api.nvim_del_augroup_by_id, ctx.augroup) end
    layout.close_view(VIEW)
  end
  local function common(buf)
    map(buf, "?", function() help.open "repo" end, "Help")
    map(buf, "q", close, "Close")
    map(buf, "<Tab>", function() layout.focus_cycle(panes) end, "Cycle panes")
    map(buf, "<S-Tab>", function() layout.focus_reverse_cycle(panes) end, "Cycle panes")
  end
  common(ctx.list_buf)
  local function enter()
    local entry = cursor_entry(ctx)
    if not entry then return end
    if entry.kind == "dir" then
      enter_dir(ctx, entry.url)
    else
      vim.api.nvim_set_current_win(ctx.preview_win)
    end
  end
  map(ctx.list_buf, "<CR>", enter, "Enter directory / focus preview")
  map(ctx.list_buf, "l", enter, "Enter directory / focus preview")
  map(ctx.list_buf, "<Right>", enter, "Enter directory / focus preview")
  for _, lhs in ipairs { "h", "<Left>", "-" } do
    map(ctx.list_buf, lhs, function() go_up(ctx) end, "Parent directory")
  end
  common(ctx.preview_buf)
end

local function setup_autocmds(ctx)
  ctx.augroup = vim.api.nvim_create_augroup("svn-repo-" .. ctx.list_buf, { clear = true })
  vim.api.nvim_create_autocmd({ "CursorMoved", "CursorMovedI" }, {
    group = ctx.augroup,
    buffer = ctx.list_buf,
    callback = function()
      local entry = cursor_entry(ctx)
      if not entry then return end
      ctx.sel_gen = (ctx.sel_gen or 0) + 1
      local gen = ctx.sel_gen
      local url = entry.url
      vim.defer_fn(function()
        if gen ~= ctx.sel_gen then return end
        if not layout.valid(VIEW) then return end
        local now = cursor_entry(ctx)
        if not now or now.url ~= url then return end
        local idx = ctx.line_to_entry[vim.api.nvim_win_get_cursor(ctx.list_win)[1]]
        if idx then select_entry(ctx, idx) end
      end, config.get().repo.debounce_ms or 120)
    end,
  })
  vim.api.nvim_create_autocmd("VimResized", {
    group = ctx.augroup,
    callback = function()
      if layout.valid(VIEW) then render_list(ctx) end
    end,
  })
  vim.api.nvim_create_autocmd("BufWipeout", {
    group = ctx.augroup,
    buffer = ctx.list_buf,
    callback = function()
      if ctx.unsubscribe then ctx.unsubscribe() end
      pcall(vim.api.nvim_del_augroup_by_id, ctx.augroup)
    end,
  })
end

local function create_view(ctx)
  ctx.list_buf = render.scratch("repo-list", { filetype = "svnrepo" })
  ctx.preview_buf = render.scratch("repo-preview", { readonly = true })
  if layout.log_split_mode() == "wide" then
    ctx.preview_win = vim.api.nvim_get_current_win()
    vim.api.nvim_win_set_buf(ctx.preview_win, ctx.preview_buf)
    render.set_win_opts(ctx.preview_win)
    vim.cmd "topleft vsplit"
    ctx.list_win = vim.api.nvim_get_current_win()
    vim.api.nvim_win_set_buf(ctx.list_win, ctx.list_buf)
    render.set_win_opts(ctx.list_win)
    local ratio = config.get().ui.repo_list_ratio or 0.5
    vim.api.nvim_win_set_width(ctx.list_win, math.max(20, math.floor(vim.o.columns * ratio)))
  else
    ctx.list_win = vim.api.nvim_get_current_win()
    vim.api.nvim_win_set_buf(ctx.list_win, ctx.list_buf)
    render.set_win_opts(ctx.list_win)
    vim.cmd "botright split"
    ctx.preview_win = vim.api.nvim_get_current_win()
    vim.api.nvim_win_set_buf(ctx.preview_win, ctx.preview_buf)
    render.set_win_opts(ctx.preview_win)
    vim.api.nvim_win_set_height(ctx.list_win, math.max(8, math.floor(vim.o.lines * 0.4)))
  end
  vim.api.nvim_set_current_win(ctx.list_win)
  if config.get().keymaps.repo then setup_keymaps(ctx) end
  setup_autocmds(ctx)
  if ctx.session then
    ctx.unsubscribe = ctx.session:subscribe(function(event)
      if not layout.valid(VIEW) then return end
      if event == "busy" then update_winbar(ctx) end
    end)
  end
  update_winbar(ctx)
end

local function new_ctx(fields)
  fields.entries = {}
  fields.list_cache = {}
  fields.preview_cache = {}
  fields.list_gen = 0
  fields.preview_gen = 0
  fields.sel_gen = 0
  return fields
end

local function start(ctx)
  ctx.path = M.relative_path(ctx.repo_root, ctx.url)
  layout.open_tab(VIEW, function(v)
    create_view(ctx)
    v.ctx = ctx
  end)
  load_dir(ctx)
end

function M.open(opts)
  require("svn").ensure_setup()
  opts = opts or {}
  if layout.valid(VIEW) then layout.close_view(VIEW) end
  local session = opts.session
  if not session then
    vim.notify("SvnRepo needs a working copy or a repository URL", vim.log.levels.ERROR, { title = "opensvn" })
    return
  end
  start(new_ctx {
    session = session,
    repo_root = trim_slash(session.repo_root),
    url = trim_slash(session.repo_root),
    revision = opts.revision,
    cwd = session.root,
  })
end

return M
```

- [ ] **Step 5: Run the repo spec to verify it passes**

Run the same command as Step 2. Note: the preview buffer assertion for `lua` filetype checks `vim.bo[ctx.preview_buf].filetype == "lua"`. Expected: 5 successes.

- [ ] **Step 6: Commit**

```bash
git add lua/svn/config.lua lua/svn/ui/highlights.lua lua/svn/ui/repo.lua tests/repo_spec.lua
git commit -m "feat(repo): repository browser view with list and preview"
```

---

### Task 5: Revision switching, reload and yank

**Files:**
- Modify: `lua/svn/ui/repo.lua`
- Test: `tests/repo_spec.lua`

- [ ] **Step 1: Add failing tests to `tests/repo_spec.lua`**

Append a new `it` inside `describe("repository browser", ...)`, before its closing `end)`:

```lua
  it("switches revisions, validates input and yanks URLs", function()
    local env = seed_repo()
    local sess = open_session(env.wc)
    repo.open { session = sess }
    local ctx = layout.valid("repo").ctx
    assert.is_true(helpers.wait_for(function() return #ctx.entries == 4 end))
    press(ctx.list_win, "G")
    assert.is_true(helpers.wait_for(function()
      return ctx.selected_entry and ctx.selected_entry.name == "a.txt"
    end))
    assert.is_true(helpers.wait_for(function()
      return buf_text(ctx.preview_buf):find("hello v2", 1, true) ~= nil
    end))

    local orig_input = vim.ui.input
    vim.ui.input = function(_, cb) cb("1") end
    press(ctx.list_win, "@")
    vim.ui.input = orig_input
    assert.is_true(helpers.wait_for(function() return ctx.revision == 1 end))
    assert.is_true(helpers.wait_for(function()
      local h = vim.api.nvim_buf_get_lines(ctx.list_buf, 0, 1, false)[1]
      return ctx.entries[1] ~= nil and h:find("@r1", 1, true) ~= nil
    end))
    press(ctx.list_win, "G")
    assert.is_true(helpers.wait_for(function()
      return ctx.selected_entry and ctx.selected_entry.name == "a.txt"
    end))
    assert.is_true(helpers.wait_for(function()
      local text = buf_text(ctx.preview_buf)
      return text:find("hello v1", 1, true) ~= nil and text:find("hello v2", 1, true) == nil
    end))

    local notes = {}
    local orig_notify = vim.notify
    vim.notify = function(msg) table.insert(notes, msg) end
    vim.ui.input = function(_, cb) cb("not-a-rev") end
    press(ctx.list_win, "@")
    vim.ui.input = orig_input
    vim.notify = orig_notify
    assert.are.equal(1, ctx.revision)
    assert.is_true(#notes > 0 and notes[1]:find("Invalid revision", 1, true) ~= nil)

    vim.ui.input = function(_, cb) cb("") end
    press(ctx.list_win, "@")
    vim.ui.input = orig_input
    assert.is_true(helpers.wait_for(function() return ctx.revision == nil end))
    assert.is_true(helpers.wait_for(function() return #ctx.entries == 4 end))

    vim.fn.setreg("+", "")
    press(ctx.list_win, "G")
    assert.is_true(helpers.wait_for(function()
      return ctx.selected_entry and ctx.selected_entry.name == "a.txt"
    end))
    press(ctx.list_win, "y")
    assert.are.equal(env.url .. "/a.txt", vim.fn.getreg "+")
    vim.ui.input = function(_, cb) cb("1") end
    press(ctx.list_win, "@")
    vim.ui.input = orig_input
    assert.is_true(helpers.wait_for(function() return ctx.revision == 1 end))
    press(ctx.list_win, "G")
    assert.is_true(helpers.wait_for(function()
      return ctx.selected_entry and ctx.selected_entry.name == "a.txt"
    end))
    press(ctx.list_win, "y")
    assert.are.equal(env.url .. "/a.txt@1", vim.fn.getreg "+")
  end)
```

- [ ] **Step 2: Run the repo spec to verify the new test fails**

Run: `PLENARY_PATH=$HOME/.local/share/nvim/lazy/plenary.nvim nvim --headless --noplugin -i NONE -u tests/minimal_init.lua -c "lua require('plenary.busted').run('tests/repo_spec.lua')" -c "qa!"`
Expected: FAIL because pressing `@` does nothing (ctx.revision stays nil).

- [ ] **Step 3: Add revision, reload and yank to `lua/svn/ui/repo.lua`**

Add these functions before `setup_keymaps`:

```lua
local function reload(ctx)
  local key = rev_label(ctx) .. "|" .. ctx.url
  ctx.list_cache[key] = nil
  ctx.preview_cache = {}
  load_dir(ctx)
end

local function prompt_revision(ctx)
  vim.ui.input({
    prompt = "Repository revision (empty or HEAD = latest): ",
    default = ctx.revision and tostring(ctx.revision) or "HEAD",
  }, function(input)
    if input == nil then return end
    input = vim.trim(input)
    local rev
    if input == "" or input:upper() == "HEAD" then
      rev = nil
    elseif input:match "^%d+$" and tonumber(input) > 0 then
      rev = tonumber(input)
    else
      vim.notify("Invalid revision: " .. input, vim.log.levels.WARN, { title = "opensvn" })
      return
    end
    if rev == ctx.revision then return end
    ctx.revision = rev
    ctx.list_cache = {}
    ctx.preview_cache = {}
    load_dir(ctx)
  end)
end

local function yank_url(ctx)
  local entry = ctx.selected_entry
  if not entry then
    vim.notify("Select an entry first", vim.log.levels.WARN, { title = "opensvn" })
    return
  end
  local url = entry.url
  if ctx.revision then url = url .. "@" .. ctx.revision end
  vim.fn.setreg("+", url)
  vim.notify("Yanked " .. url, vim.log.levels.INFO, { title = "opensvn" })
end
```

In `setup_keymaps`, add to `common(buf)` after the `?` mapping:

```lua
    map(buf, "@", function() prompt_revision(ctx) end, "Choose revision")
    map(buf, "r", function() reload(ctx) end, "Reload directory")
    map(buf, "y", function() yank_url(ctx) end, "Yank URL")
```

- [ ] **Step 4: Run the repo spec to verify it passes**

Run the same command as Step 2. Expected: all repository browser tests pass.

- [ ] **Step 5: Commit**

```bash
git add lua/svn/ui/repo.lua tests/repo_spec.lua
git commit -m "feat(repo): revision switching, reload and URL yank"
```

---

### Task 6: Open path log and URL-mode entry without a working copy

**Files:**
- Modify: `lua/svn/ui/repo.lua`
- Test: `tests/repo_spec.lua`

- [ ] **Step 1: Add failing tests to `tests/repo_spec.lua`**

Append two `it` blocks inside `describe("repository browser", ...)`:

```lua
  it("opens a URL-scoped log from the selected entry with L", function()
    local env = seed_repo()
    local sess = open_session(env.wc)
    repo.open { session = sess }
    local ctx = layout.valid("repo").ctx
    assert.is_true(helpers.wait_for(function() return #ctx.entries == 4 end))
    press(ctx.list_win, "G")
    assert.is_true(helpers.wait_for(function()
      return ctx.selected_entry and ctx.selected_entry.name == "a.txt"
    end))
    press(ctx.list_win, "L")
    local log_view = layout.valid "log"
    assert.is_truthy(log_view)
    local lctx = log_view.ctx
    assert.are.equal("url", lctx.scope)
    assert.are.equal(env.url .. "/a.txt", lctx.target_url)
    assert.are.equal(sess, lctx.session)
    assert.is_true(helpers.wait_for(function() return #lctx.revisions > 0 end))
    assert.are.equal(2, lctx.revisions[1].revision)
    vim.api.nvim_set_current_win(lctx.list_win)
    vim.api.nvim_feedkeys("P", "x", false)
    assert.is_true(helpers.wait_for(function()
      return lctx.scope == "wc" and lctx.target_url == sess.url
    end))
  end)

  it("browses from a URL without a working copy", function()
    local env = seed_repo()
    repo.open { url = env.url, cwd = env.dir }
    assert.is_true(helpers.wait_for(function() return layout.valid "repo" ~= nil end))
    local view = layout.valid "repo"
    local ctx = view.ctx
    assert.is_nil(ctx.session)
    assert.is_true(helpers.wait_for(function() return #ctx.entries == 4 end))
    assert.are.equal("/", ctx.path)
    press(ctx.list_win, "G")
    assert.is_true(helpers.wait_for(function()
      return ctx.selected_entry and ctx.selected_entry.name == "a.txt"
    end))
    press(ctx.list_win, "L")
    local log_view = layout.valid "log"
    assert.is_truthy(log_view)
    local lctx = log_view.ctx
    assert.is_nil(lctx.session)
    assert.are.equal("url", lctx.scope)
    assert.is_true(helpers.wait_for(function() return #lctx.revisions > 0 end))
    assert.are.equal(2, lctx.revisions[1].revision)
  end)
```

- [ ] **Step 2: Run the repo spec to verify the new tests fail**

Run: `PLENARY_PATH=$HOME/.local/share/nvim/lazy/plenary.nvim nvim --headless --noplugin -i NONE -u tests/minimal_init.lua -c "lua require('plenary.busted').run('tests/repo_spec.lua')" -c "qa!"`
Expected: FAIL because `M.open { url = ... }` notifies "SvnRepo needs a working copy or a repository URL" and no tab opens.

- [ ] **Step 3: Add `open_log` to `lua/svn/ui/repo.lua` and the URL branch to `M.open`**

Add before `setup_keymaps`:

```lua
local function open_log(ctx)
  local entry = ctx.selected_entry
  if not entry then
    vim.notify("Select an entry first", vim.log.levels.WARN, { title = "opensvn" })
    return
  end
  require("svn.ui.log").open(ctx.session, {
    scope = "url",
    url = entry.url,
    repo_root = ctx.repo_root,
    cwd = ctx.cwd,
    label = M.relative_path(ctx.repo_root, entry.url),
  })
end
```

In `setup_keymaps` `common(buf)` add:

```lua
    map(buf, "L", function() open_log(ctx) end, "Open path log")
```

Replace `M.open` with:

```lua
function M.open(opts)
  require("svn").ensure_setup()
  opts = opts or {}
  if layout.valid(VIEW) then layout.close_view(VIEW) end
  local session = opts.session
  if session then
    start(new_ctx {
      session = session,
      repo_root = trim_slash(session.repo_root),
      url = trim_slash(session.repo_root),
      revision = opts.revision,
      cwd = session.root,
    })
    return
  end
  if not opts.url then
    vim.notify("SvnRepo needs a working copy or a repository URL", vim.log.levels.ERROR, { title = "opensvn" })
    return
  end
  local cwd = opts.cwd or vim.uv.cwd()
  actions.repo_info(cwd, opts.url, function(res, info)
    if not info then
      error_ui.show(res, "Unable to open repository URL. Check the URL and network access.")
      return
    end
    start(new_ctx {
      repo_root = trim_slash(info.repo_root),
      url = trim_slash(info.url),
      revision = opts.revision,
      cwd = cwd,
    })
  end)
end
```

- [ ] **Step 4: Run the repo spec to verify it passes**

Run the same command as Step 2. Expected: all repository browser tests pass.

- [ ] **Step 5: Commit**

```bash
git add lua/svn/ui/repo.lua tests/repo_spec.lua
git commit -m "feat(repo): open path logs and URL-mode browsing"
```

---

### Task 7: Entry points — `:SvnRepo`, `<Plug>`, workbench/log `B`

**Files:**
- Modify: `plugin/opensvn.lua`
- Modify: `lua/svn/ui/workbench.lua`
- Modify: `lua/svn/ui/help.lua`
- Test: `tests/commands_spec.lua`
- Test: `tests/repo_spec.lua`

- [ ] **Step 1: Add failing tests**

In `tests/commands_spec.lua` add before the closing of the `it`:

```lua
    assert.are.equal(2, vim.fn.exists ":SvnRepo")
    assert.is_truthy(vim.fn.maparg("<Plug>(svn-repo)", "n") ~= "")
```

In `tests/repo_spec.lua`, add an `it` block inside `describe("repository browser", ...)`:

```lua
  it("opens the browser from the workbench and log view with B", function()
    local env = seed_repo()
    local sess = open_session(env.wc)
    require("svn.ui.workbench").open_session(sess)
    local wb = layout.valid "workbench"
    assert.is_truthy(wb and wb.ctx)
    assert.is_true(helpers.wait_for(function() return wb.ctx.list_buf ~= nil end))
    press(wb.ctx.list_win, "B")
    local view = layout.valid "repo"
    assert.is_truthy(view)
    assert.are.equal(sess, view.ctx.session)
    assert.is_true(helpers.wait_for(function() return #view.ctx.entries == 4 end))
    layout.close_view "repo"
    require("svn.ui.log").open(sess, { scope = "wc" })
    local lv = layout.valid "log"
    assert.is_truthy(lv and lv.ctx)
    assert.is_true(helpers.wait_for(function() return #lv.ctx.revisions > 0 end))
    press(lv.ctx.list_win, "B")
    local view2 = layout.valid "repo"
    assert.is_truthy(view2)
    assert.are.equal(sess, view2.ctx.session)
    assert.are.equal("/", view2.ctx.path)
  end)
```

- [ ] **Step 2: Run the tests to verify they fail**

Run the commands spec and repo spec as above. Expected: `:SvnRepo` does not exist; pressing `B` in workbench has no mapping.

- [ ] **Step 3: Update `plugin/opensvn.lua`**

Add a `repo` handler after `open_log_dir`:

```lua
local function repo(args)
  ensure()
  local arg = args and args.args and vim.trim(args.args) or ""
  if arg == "" then
    open_session(current_path(), function(sess)
      require("svn.ui.repo").open { session = sess }
    end)
    return
  end
  if arg:match "^%a[%w+.-]*://" then
    require("svn.ui.repo").open { url = arg }
    return
  end
  open_session(vim.fn.fnamemodify(arg, ":p"), function(sess)
    require("svn.ui.repo").open { session = sess }
  end)
end
```

Add to `commands` (after `SvnProps`):

```lua
  { "SvnRepo", repo, { nargs = "?" } },
```

In `help(args)` update `known` and the `SvnHelp` completion list to include `repo`:

```lua
  local known = { workbench = true, log = true, repo = true, commit = true, blame = true, conflict = true, signs = true }
```

```lua
      complete = function() return { "workbench", "log", "repo", "commit", "blame", "conflict", "signs" } end,
```

Add the `<Plug>` mapping after `<Plug>(svn-log-dir)`:

```lua
vim.keymap.set("n", "<Plug>(svn-repo)", function() vim.cmd "SvnRepo" end, { desc = "opensvn repository browser" })
```

- [ ] **Step 4: Add workbench `B` key in `lua/svn/ui/workbench.lua`**

In `setup_keymaps(ctx)`, after the `L` mapping:

```lua
  map("B", function() require("svn.ui.repo").open { session = ctx.session } end, "Repository browser")
```

- [ ] **Step 5: Update `lua/svn/ui/help.lua`**

Add a `repo` table to `help` after the `log` table:

```lua
  repo = {
    "opensvn repository browser · ? close · :SvnHelp shows all keys",
    "",
    "j/k      move selection        l/→/<CR>  enter directory / focus preview",
    "h/←/-    parent directory      @         choose revision (empty = HEAD)",
    "r        reload directory      y         yank entry URL (@rev when pinned)",
    "L        open path log         Tab       cycle panes",
    "?        help                  q         close",
    "Rows: ▸ directory · last-changed revision/author/date · size for files",
    "Preview: svn cat at the browsed revision; binary/oversize files are skipped.",
  },
```

In the `log` help table, add a line after `q        close`:

```lua
    "B        repository browser",
```

In the `workbench` help table, change the `L` line to include `B`:

```lua
    "L        log view               B       repository browser",
```

(replacing the existing `"L        log view                 P       parent WC",` line and adding `P` info elsewhere is fine:

```lua
    "L        log view               B       repository browser",
    "P        parent WC              S       open path (switch WC)",
```

). In the `all` help table add:

- to the Commands block after `:SvnLogDir [path]`:
  `"  :SvnRepo [url]          repository browser (WC root or URL)",`
- to the Workbench block after the `L        log view` line:
  `"  B        repository browser",`
- to the Log block after the `y        yank revision` line:
  `"  B        repository browser",`
- a new section before Commit:

```lua
    "Repository browser (:SvnRepo, B in workbench/log)",
    "  j/k      move selection        l/→/<CR>  enter / focus preview",
    "  h/←/-    parent directory      @         choose revision (empty = HEAD)",
    "  r        reload directory      y         yank entry URL (@rev when pinned)",
    "  L        open path log         Tab       cycle panes",
    "  ?        help                  q         close",
    "",
```

- [ ] **Step 6: Run the specs to verify they pass**

Run the commands spec and repo spec. Expected: all pass.

- [ ] **Step 7: Commit**

```bash
git add plugin/opensvn.lua lua/svn/ui/workbench.lua lua/svn/ui/help.lua tests/commands_spec.lua tests/repo_spec.lua
git commit -m "feat(repo): SvnRepo command, plug mapping and B keys"
```

---

### Task 8: Documentation

**Files:**
- Modify: `README.md`
- Modify: `doc/opensvn.nvim.txt`

- [ ] **Step 1: Update `README.md`**

- Features list: add a bullet:

  `- **Repository browser** (`:SvnRepo [url]`, `B` in the workbench/log): read-only repository tree at HEAD or a chosen revision. Lazy per-directory listing, file content preview (syntax highlighted, binary/oversize placeholders), URL yank and URL-scoped log view. Works from a working copy or a bare repository URL.`

- lazy.nvim `cmd` list: add `"SvnRepo"`.
- Commands table: add `| \`:SvnRepo [url]\` | Read-only repository browser. From a working copy starts at the repository root; a URL argument works without a working copy; a local path argument resolves its working copy. |`
- `<Plug>` mappings sentence: add `<Plug>(svn-repo)`.
- Workbench keys table: add `| \`B\` | Open the repository browser (repository root) |`.
- Log keys table: add `| \`B\` | Open the repository browser |`.
- Add a `## Repository browser` section before `## Commit flow` with layout, keys table, rows, preview/revision/log/yank behavior matching the spec.
- Configuration snippet: add `repo = { preview_max_bytes = 524288, debounce_ms = 120 },` and `ui.repo_list_ratio`.
- lualine winbar filetypes: add `svnrepo`.
- Limitations: replace "branch/tag browsing" with nothing (remove from list; keep the rest). Wording: remove "branch/tag browsing, " from the limitations bullet.

- [ ] **Step 2: Update `doc/opensvn.nvim.txt`**

- Contents: add `6. Repository browser` and renumber following sections if necessary, or add at the end as section 13 before Notes (simplest: append `6. Repository browser` after `6. Log view` and shift numbering). Keep changes consistent: add `*opensvn-repo*` section with command and keys, add `:SvnRepo [url]` to Commands, add `repo` config to Configuration, mention `B` in workbench and log key lists.
- Run `:helptags doc`? not necessary; check tag formatting consistent.

- [ ] **Step 3: Run `make fmt`**

Run: `make fmt`
Expected: stylua formats files with no errors (if stylua is installed; otherwise skip and note).

- [ ] **Step 4: Commit**

```bash
git add README.md doc/opensvn.nvim.txt
git commit -m "docs: repository browser"
```

---

### Task 9: Full verification

- [ ] **Step 1: Run the whole test suite**

Run: `make test`
Expected: all specs pass, 0 failures.

- [ ] **Step 2: Review git status and diff**

Run: `git status` and `git log --oneline -8`
Expected: clean working tree, commits from Tasks 1–8 present.
