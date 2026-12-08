# Workbench Open-Path Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Add an `S` key to the SVN workbench that prompts for a path and switches the workbench to the working copy that owns it, and move select-all to a toggling `A` key.

**Architecture:** A workbench-local `prompt_open` modelled on the log view's `prompt_scope` resolves the path, finds its working copy via `svn.session.open`, and either notifies (same WC) or closes and rebuilds the workbench view (different WC). `M.open_session` gains same-root reuse vs different-root close-and-rebuild behavior. Docs live in three places: the in-plugin help tables, README, and the vimdoc.

**Tech Stack:** Lua, Neovim 0.10 API (`vim.ui.input`, `vim.uv.fs_stat`/`fs_realpath`), plenary test harness, real `svn`/`svnadmin` fixtures.

**Spec:** `docs/superpowers/specs/2026-12-08-opensvn-workbench-open-path-design.md`

---

### Task 1: Failing tests for open-path and toggle-all

**Files:**
- Modify: `tests/workbench_spec.lua` (append at end of file)

- [ ] **Step 1: Append the new test block**

```lua
describe("workbench open path", function()
  if not helpers.has_svn() then
    pending "svn/svnadmin not available"
    return
  end

  local orig_input, orig_notify

  before_each(function()
    orig_input = vim.ui.input
    orig_notify = vim.notify
  end)

  after_each(function()
    if orig_input then vim.ui.input = orig_input end
    if orig_notify then vim.notify = orig_notify end
    if layout.valid "workbench" then layout.close_view "workbench" end
    vim.cmd "silent! tabonly"
    vim.cmd "silent! only"
  end)

  local function open_workbench_at(path)
    local done, sess = false, nil
    session.open(path, function(_, s)
      sess = s
      done = true
    end)
    assert.is_true(helpers.wait_for(function() return done end))
    workbench.open_session(sess)
    local view = layout.valid "workbench"
    assert.is_truthy(view)
    assert.is_true(helpers.wait_for(function() return view.ctx and #view.ctx.line_items > 0 end))
    return view
  end

  local function make_repo()
    local env = helpers.create_repo()
    vim.fn.writefile({ "a" }, env.wc .. "/a.txt")
    helpers.sh({ "svn", "add", "a.txt" }, { cwd = env.wc })
    helpers.sh({ "svn", "commit", "-q", "-m", "r1" }, { cwd = env.wc })
    helpers.sh({ "svn", "update", "-q" }, { cwd = env.wc })
    return env
  end

  it("switches to the working copy of the entered path", function()
    local env = make_repo()
    vim.fn.mkdir(env.wc .. "/project", "p")
    local nested = env.wc .. "/project/script"
    helpers.sh({ "svn", "checkout", "-q", env.url, nested })

    local view = open_workbench_at(env.wc)
    vim.ui.input = function(_, cb) cb(nested .. "/a.txt") end
    vim.api.nvim_set_current_win(view.ctx.list_win)
    vim.api.nvim_feedkeys("S", "x", false)

    assert.is_true(helpers.wait_for(function()
      local v = layout.valid "workbench"
      return v and v.ctx and v.ctx.session
        and vim.uv.fs_realpath(v.ctx.session.root) == vim.uv.fs_realpath(nested)
    end))
  end)

  it("keeps the current view when the path belongs to the same working copy", function()
    local env = make_repo()
    local view = open_workbench_at(env.wc)

    local messages = {}
    vim.notify = function(msg) table.insert(messages, msg) end
    vim.ui.input = function(_, cb) cb(env.wc .. "/a.txt") end
    vim.api.nvim_set_current_win(view.ctx.list_win)
    vim.api.nvim_feedkeys("S", "x", false)

    assert.is_true(helpers.wait_for(function()
      for _, m in ipairs(messages) do
        if m:find("Already viewing this working copy", 1, true) then return true end
      end
      return false
    end))
    local v = layout.valid "workbench"
    assert.are.equal(vim.uv.fs_realpath(env.wc), vim.uv.fs_realpath(v.ctx.session.root))
  end)

  it("A toggles select all and clear", function()
    local env = make_repo()
    vim.fn.writefile({ "changed" }, env.wc .. "/a.txt")
    local view = open_workbench_at(env.wc)

    vim.api.nvim_set_current_win(view.ctx.list_win)
    vim.api.nvim_feedkeys("A", "x", false)
    assert.is_true(helpers.wait_for(function() return next(view.ctx.state.selected) ~= nil end))

    vim.api.nvim_feedkeys("A", "x", false)
    assert.is_true(helpers.wait_for(function() return next(view.ctx.state.selected) == nil end))
  end)
end)
```

- [ ] **Step 2: Run the workbench tests to verify they fail**

Run:

```bash
cd /Users/cuijieming/work/opensvn.nvim && PLENARY_PATH=$HOME/.local/share/nvim/lazy/plenary.nvim nvim --headless --noplugin -i NONE -u tests/minimal_init.lua \
  -c "lua require('plenary.busted').run('tests/workbench_spec.lua')" -c "qa!"
```

Expected: the two new `S` tests FAIL (feeding `S` currently selects all instead of switching; no "Already viewing" notification) and the `A` test FAILS (no mapping). All pre-existing tests still pass.

---

### Task 2: Implement `prompt_open`, `toggle_all`, and session switching

**Files:**
- Modify: `lua/svn/ui/workbench.lua`

- [ ] **Step 1: Add `toggle_all` and `prompt_open` after `ascend_wc` (before `setup_keymaps`)**

```lua
local function toggle_all(ctx)
  if next(ctx.state.selected) ~= nil then
    ctx.state.selected = {}
  else
    for _, e in ipairs(ctx.session.entries) do
      if e.item ~= "conflicted" and not e.tree_conflicted and e.item ~= "missing" then
        ctx.state.selected[e.path] = true
      end
    end
  end
  render_list(ctx)
end

local function prompt_open(ctx)
  vim.ui.input({ prompt = "Open workbench for path: ", default = ctx.session.root }, function(input)
    if input == nil then return end
    input = vim.trim(input)
    if input == "" then return end
    local path = vim.fn.fnamemodify(input, ":p")
    if path ~= "/" then path = path:gsub("/+$", "") end
    if not vim.uv.fs_stat(path) then
      vim.notify("Path not found: " .. path, vim.log.levels.WARN, { title = "opensvn" })
      return
    end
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
  end)
end
```

- [ ] **Step 2: Rebind the keys in `setup_keymaps`**

Replace the existing `S` mapping (currently "Select all") with these three mappings; keep the existing `gS` mapping as "Clear selection":

```lua
  map("S", function() prompt_open(ctx) end, "Open path (switch working copy)")
  map("A", function() toggle_all(ctx) end, "Toggle select all / clear")
```

- [ ] **Step 3: Teach `M.open_session` to switch sessions**

Replace the opening of `M.open_session`:

```lua
function M.open_session(sess)
  local view = layout.valid(VIEW)
  if view and view.ctx then
    local current = view.ctx.session and vim.uv.fs_realpath(view.ctx.session.root)
    local target = vim.uv.fs_realpath(sess.root)
    if current == target then
      vim.api.nvim_set_current_tabpage(view.tab)
      refresh(view.ctx)
      return
    end
    close_workbench(view.ctx)
  end
```

The rest of the function (creating the view) stays unchanged.

- [ ] **Step 4: Run the workbench tests to verify they pass**

```bash
cd /Users/cuijieming/work/opensvn.nvim && PLENARY_PATH=$HOME/.local/share/nvim/lazy/plenary.nvim nvim --headless --noplugin -i NONE -u tests/minimal_init.lua \
  -c "lua require('plenary.busted').run('tests/workbench_spec.lua')" -c "qa!"
```

Expected: all tests PASS, including the pre-existing `P` parent-working-copy test.

- [ ] **Step 5: Commit**

```bash
cd /Users/cuijieming/work/opensvn.nvim
git add lua/svn/ui/workbench.lua tests/workbench_spec.lua
git commit -m "feat(workbench): open a path with S and toggle selection with A"
```

---

### Task 3: Update in-plugin help

**Files:**
- Modify: `lua/svn/ui/help.lua`

- [ ] **Step 1: Update the `workbench` table**

Change the selection line to use `A`, and add `S`:

```lua
    "<Space>  select / deselect        A / gS  toggle all / clear",
    "<CR>     open file / merge conflict",
    "d / Tab  focus diff pane         r       refresh",
    "u        update                   U       check remote",
    "c        commit selection         a       svn add selected",
    "x        svn rm selected missing  R       revert selected",
    "s        mark conflict resolved",
    "L        log view                 P       parent WC",
    "S        open path (switch WC)",
    "za/zc/zo/zM/zR  folds             ?       help",
    "q        close",
```

- [ ] **Step 2: Update the `all` table's Workbench section**

```lua
    "Workbench",
    "  <Space>  select / deselect       A / gS   toggle all / clear",
    "  <CR>     open file / merge conflict",
    "  d / Tab  focus diff / cycle panes",
    "  r        refresh                 u        update",
    "  U        check remote            c        commit selection",
    "  a        svn add                 x        svn rm missing",
    "  R        revert selected         s        mark conflict resolved",
    "  L        log view                P        parent working copy",
    "  S        open path (switch working copy)",
    "  za/zc/zo/zM/zR  folds           ?        help",
    "  q        close",
```

- [ ] **Step 3: Commit**

```bash
cd /Users/cuijieming/work/opensvn.nvim
git add lua/svn/ui/help.lua
git commit -m "docs(help): workbench S opens a path, A toggles selection"
```

---

### Task 4: Update README and vimdoc

**Files:**
- Modify: `README.md`
- Modify: `doc/opensvn.nvim.txt`

- [ ] **Step 1: Update the README Workbench keys table**

```markdown
| `<Space>` | Toggle selection and move down |
| `A` / `gS` | Toggle select all / clear selection |
| `S` | Prompt for a path and switch to that working copy (file or directory, any working copy) |
```

- [ ] **Step 2: Extend the README nested-checkouts paragraph**

```markdown
Nested checkouts: `P` leaves the current working-copy root and opens the working copy that contains it. When the parent directory is not inside another working copy, the workbench notifies instead of switching. `S` complements `P`: it prompts for any path and switches to the working copy that owns it, including back down into a child checkout.
```

- [ ] **Step 3: Update the vimdoc workbench key list and paragraph**

In `doc/opensvn.nvim.txt` replace:

```text
  S / gS     select all / clear selection
```

with:

```text
  A / gS     toggle select all / clear selection
  S          prompt for a path and switch to that working copy
```

and replace the paragraph after the key list with:

```text
`P` leaves the current working-copy root and opens the working copy that
contains it (for example a nested `script` checkout inside an outer
`project`). When the parent directory is not inside another working copy,
the workbench notifies instead of switching. `S` complements `P`: it prompts
for any path and switches to the working copy that owns it, including back
down into a child checkout.
```

- [ ] **Step 4: Commit**

```bash
cd /Users/cuijieming/work/opensvn.nvim
git add README.md doc/opensvn.nvim.txt
git commit -m "docs: workbench S open-path key"
```

---

### Task 5: Full verification

**Files:**
- No changes (verification only)

- [ ] **Step 1: Format changed Lua files**

```bash
cd /Users/cuijieming/work/opensvn.nvim
stylua lua/svn/ui/workbench.lua lua/svn/ui/help.lua tests/workbench_spec.lua
```

Expected: no errors. If stylua is not installed, skip and note it.

- [ ] **Step 2: Run the full test suite**

```bash
cd /Users/cuijieming/work/opensvn.nvim && make test
```

Expected: all specs pass (includes workbench, log, ui smoke, commands).

- [ ] **Step 3: Confirm the docs diff mentions the new keys**

```bash
cd /Users/cuijieming/work/opensvn.nvim
git log --oneline -4
git show --stat HEAD~1 HEAD
```

Expected: three new commits in this repository (feature + tests, help, README/vimdoc). The spec and this plan live in `~/.config/nvim`, not in the plugin repo.
