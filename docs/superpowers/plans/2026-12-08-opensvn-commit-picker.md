# Commit Picker Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Replace the one-line `gh` history menu with a floating list+preview picker, merge server and local commit messages real-time, and make nested link rows switch on `<CR>` via the resolved WC root.

**Architecture:** New `svn.ui.picker` floating picker; `commit.merge_history` merges server revisions with the file-backed local message store; the workbench resolves nested-row targets through `nested.wcroot` realpath'd.

**Tech Stack:** Lua, Neovim floating windows, plenary test harness.

**Spec:** `docs/superpowers/specs/2026-12-08-opensvn-commit-picker-design.md`

---

### Task 1: Failing tests

**Files:**
- Create: `tests/picker_spec.lua`
- Modify: `tests/commit_spec.lua` (append)
- Modify: `tests/workbench_spec.lua` (extend the nested-world merge test)

- [ ] **Step 1: Create `tests/picker_spec.lua`**

```lua
local picker = require "svn.ui.picker"

describe("ui.picker", function()
  it("selects the highlighted item and returns the full message", function()
    local chosen
    picker.open({
      { label = "r1 alice · one", message = "one" },
      { label = "r2 bob · two", message = "two\nsecond line" },
    }, { title = "test" }, function(idx, item)
      chosen = { idx = idx, item = item }
    end)
    vim.api.nvim_feedkeys("j", "x", false)
    vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes("<CR>", true, false, true), "x", false)
    assert.is_truthy(chosen)
    assert.are.equal(2, chosen.idx)
    assert.are.equal("two\nsecond line", chosen.item.message)
  end)

  it("closes on q without choosing", function()
    local chosen = false
    picker.open({ { label = "r1 a · one", message = "one" } }, {}, function()
      chosen = true
    end)
    vim.api.nvim_feedkeys("q", "x", false)
    assert.is_false(chosen)
  end)
end)
```

- [ ] **Step 2: Append merge tests to `tests/commit_spec.lua`**

```lua
describe("commit.merge_history", function()
  it("merges server and local messages with the server first", function()
    local items = commit.merge_history({
      { revision = 12, author = "alice", message = "#100 first" },
      { revision = 11, author = "bob", message = "#99 second" },
    }, {
      "#99 second",
      "#101 local only",
    })
    assert.are.equal(3, #items)
    assert.are.equal("r12 alice · #100 first", items[1].label)
    assert.are.equal("r11 bob · #99 second", items[2].label)
    assert.is_truthy(items[3].label:find("local", 1, true))
    assert.are.equal("#101 local only", items[3].message)
  end)

  it("deduplicates on normalized whitespace", function()
    local items = commit.merge_history({
      { revision = 3, author = "a", message = "same message\n" },
    }, { "same message" })
    assert.are.equal(1, #items)
  end)
end)
```

- [ ] **Step 3: Extend the nested-world merge test in `tests/workbench_spec.lua`**

After the existing ownership assertions in `"merges changes from ignored and symlinked working copies"`, add:

```lua
    local link_row
    for i, it in ipairs(view.ctx.line_items) do
      if it.kind == "nested" and it.nested.path == "link" then
        link_row = i
        break
      end
    end
    assert.is_truthy(link_row)
    vim.api.nvim_set_current_win(view.ctx.list_win)
    vim.api.nvim_win_set_cursor(view.ctx.list_win, { link_row, 0 })
    vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes("<CR>", true, false, true), "x", false)
    assert.is_true(helpers.wait_for(function()
      local v = layout.valid "workbench"
      return v and v.ctx and v.ctx.session
        and vim.uv.fs_realpath(v.ctx.session.root) == vim.uv.fs_realpath(third.wc)
    end))
```

- [ ] **Step 4: Run the new specs and verify they fail**

```bash
cd /Users/cuijieming/work/opensvn.nvim && PLENARY_PATH=$HOME/.local/share/nvim/lazy/plenary.nvim nvim --headless --noplugin -i NONE -u tests/minimal_init.lua -c "lua require('plenary.busted').run('tests/picker_spec.lua')" -c "qa!"
```

Expected: FAIL — `module 'svn.ui.picker' not found`.

```bash
cd /Users/cuijieming/work/opensvn.nvim && PLENARY_PATH=$HOME/.local/share/nvim/lazy/plenary.nvim nvim --headless --noplugin -i NONE -u tests/minimal_init.lua -c "lua require('plenary.busted').run('tests/commit_spec.lua')" -c "qa!"
```

Expected: the two `merge_history` tests FAIL.

```bash
cd /Users/cuijieming/work/opensvn.nvim && PLENARY_PATH=$HOME/.local/share/nvim/lazy/plenary.nvim nvim --headless --noplugin -i NONE -u tests/minimal_init.lua -c "lua require('plenary.busted').run('tests/workbench_spec.lua')" -c "qa!"
```

Expected: PASS (link-row switch already works headless; this step is regression coverage).

---

### Task 2: Implement the picker, merged history and link-row fix

**Files:**
- Create: `lua/svn/ui/picker.lua`
- Modify: `lua/svn/ui/commit.lua`
- Modify: `lua/svn/ui/workbench.lua`

- [ ] **Step 1: Create `lua/svn/ui/picker.lua`**

```lua
local render = require "svn.ui.render"

local M = {}

---Open a floating list with a live message preview.
---@param items table[] { label = string, message = string }
---@param opts table|nil { title = string }
---@param on_choice fun(idx: integer, item: table)|nil
function M.open(items, opts, on_choice)
  opts = opts or {}
  if not items or #items == 0 then
    vim.notify("No recent messages", vim.log.levels.WARN, { title = "opensvn" })
    return
  end

  local labels, max_label = {}, 0
  for i, item in ipairs(items) do
    labels[i] = item.label or item.message or ""
    max_label = math.max(max_label, vim.fn.strdisplaywidth(labels[i]))
  end

  local columns, lines = vim.o.columns, vim.o.lines
  local side = columns >= 100
  local list_width = math.min(math.max(max_label + 4, 40), columns - 8)
  local preview_width = side and math.min(70, math.max(30, columns - list_width - 8)) or list_width
  local height = math.min(#items + 2, math.max(6, math.floor(lines * 0.5)), lines - 6)
  local list_height = side and height or math.max(4, math.floor(height * 0.6))
  local preview_height = side and height or math.max(4, height - list_height)
  local total_width = side and (list_width + 2 + preview_width) or list_width
  local total_height = side and list_height or (list_height + 2 + preview_height)
  local row = math.max(0, math.min(math.floor((lines - total_height) / 2) - 1, lines - total_height - 4))
  local col = math.max(0, math.floor((columns - total_width) / 2))

  local list_buf = render.scratch("picker-list", { filetype = "svnpicker" })
  render.set_buffer(list_buf, render.build_lines(labels))
  local preview_buf = render.scratch("picker-preview", { readonly = true, filetype = "svnpicker" })

  local st = { list_buf = list_buf, preview_buf = preview_buf }

  local function close()
    if st.closed then return end
    st.closed = true
    for _, win in ipairs { st.list_win, st.preview_win } do
      if win and vim.api.nvim_win_is_valid(win) then pcall(vim.api.nvim_win_close, win, true) end
    end
    for _, buf in ipairs { list_buf, preview_buf } do
      if buf and vim.api.nvim_buf_is_valid(buf) then pcall(vim.api.nvim_buf_delete, buf, { force = true }) end
    end
  end

  local function current_item()
    if not st.list_win or not vim.api.nvim_win_is_valid(st.list_win) then return nil, nil end
    local idx = vim.api.nvim_win_get_cursor(st.list_win)[1]
    return idx, items[idx]
  end

  local function update_preview()
    if not (st.preview_win and vim.api.nvim_win_is_valid(st.preview_win)) then return end
    local _, item = current_item()
    if not item then return end
    local preview = vim.split(item.message or "", "\n", { plain = true })
    if #preview == 0 then preview = { "" } end
    render.set_buffer(preview_buf, { lines = preview })
    pcall(vim.api.nvim_win_set_cursor, st.preview_win, { 1, 0 })
  end

  st.list_win = vim.api.nvim_open_win(list_buf, true, {
    relative = "editor",
    width = list_width,
    height = list_height,
    row = row,
    col = col,
    style = "minimal",
    border = "rounded",
    title = (" %s · %d · j/k · <CR> insert · q close "):format(opts.title or "Recent commit messages", #items),
  })
  vim.api.nvim_set_option_value("cursorline", true, { win = st.list_win })
  vim.api.nvim_set_option_value("wrap", false, { win = st.list_win })

  st.preview_win = vim.api.nvim_open_win(preview_buf, false, {
    relative = "editor",
    width = preview_width,
    height = preview_height,
    row = side and row or (row + list_height + 2),
    col = side and (col + list_width + 2) or col,
    style = "minimal",
    border = "rounded",
    title = " message ",
  })
  vim.api.nvim_set_option_value("wrap", true, { win = st.preview_win })

  pcall(vim.api.nvim_win_set_cursor, st.list_win, { 1, 0 })
  update_preview()

  local group = vim.api.nvim_create_augroup("svn-picker-" .. list_buf, { clear = true })
  vim.api.nvim_create_autocmd("CursorMoved", {
    group = group,
    buffer = list_buf,
    callback = update_preview,
  })
  vim.api.nvim_create_autocmd("BufWipeout", {
    group = group,
    buffer = list_buf,
    callback = function()
      pcall(vim.api.nvim_del_augroup_by_id, group)
      close()
    end,
  })

  local function confirm()
    local idx, item = current_item()
    close()
    if on_choice and item then on_choice(idx, item) end
  end
  local function cancel()
    close()
  end
  for _, buf in ipairs { list_buf, preview_buf } do
    vim.keymap.set("n", "<CR>", confirm, { buffer = buf, silent = true, nowait = true })
    vim.keymap.set("n", "q", cancel, { buffer = buf, silent = true })
    vim.keymap.set("n", "<Esc>", cancel, { buffer = buf, silent = true })
  end
  vim.api.nvim_set_current_win(st.list_win)
end

return M
```

- [ ] **Step 2: Add `commit.merge_history`**

In `lua/svn/ui/commit.lua`, after `M.history_items`, add:

```lua
local function message_key(message)
  return M.normalize_message(vim.split(message or "", "\n", { plain = true }))
end

function M.merge_history(revs, local_messages)
  local items = M.history_items(revs or {})
  local seen = {}
  for _, item in ipairs(items) do seen[message_key(item.message)] = true end
  for _, message in ipairs(local_messages or {}) do
    local key = message_key(message)
    if key ~= "" and not seen[key] then
      seen[key] = true
      local first = vim.split(message, "\n", { plain = true })[1] or message
      local prefix = "local · "
      local width = math.max(1, LABEL_WIDTH - vim.fn.strdisplaywidth(prefix))
      table.insert(items, { label = prefix .. render.truncate_middle(first, width), message = message })
    end
  end
  return items
end
```

- [ ] **Step 3: Replace the commit history picker flow**

In `lua/svn/ui/commit.lua`, replace the `show_picker` / `local_history` / `on_log` functions with:

```lua
    local function show_picker(items, title)
      if #items == 0 then
        warn "No recent messages"
        return
      end
      require("svn.ui.picker").open(items, { title = title }, function(_, item)
        if not vim.api.nvim_buf_is_valid(msg_buf) then return end
        local found = item and item.message
        if found then run_insert(found) end
      end)
    end
    local function on_log(res, revs)
      fetching = false
      if not vim.api.nvim_buf_is_valid(msg_buf) then return end
      if submitting then return end
      render.winbar(msg_win, v.winbar)
      local server_ok = res.code == 0 and revs ~= nil
      if not server_ok then
        vim.notify("Server log unavailable; showing local history", vim.log.levels.WARN, { title = "opensvn" })
      end
      local items = M.merge_history(server_ok and revs or {}, messages.list())
      show_picker(items, server_ok and "Recent commit messages" or "Recent commit messages (local)")
    end
```

- [ ] **Step 4: Fix nested link-row `<CR>`**

In `lua/svn/ui/workbench.lua`, replace the nested branch of the `<CR>` mapping:

```lua
    if item.kind == "nested" then
      local target = item.nested.wcroot or (ctx.session.root .. "/" .. item.nested.path)
      target = vim.uv.fs_realpath(target) or target
      local stat = vim.uv.fs_stat(target)
      if stat and stat.type == "directory" then
        switch_to_path(ctx, target)
      else
        layout.open_in_previous_tab(target)
      end
      return
    end
```

- [ ] **Step 5: Run the affected specs**

```bash
cd /Users/cuijieming/work/opensvn.nvim && PLENARY_PATH=$HOME/.local/share/nvim/lazy/plenary.nvim nvim --headless --noplugin -i NONE -u tests/minimal_init.lua -c "lua require('plenary.busted').run('tests/picker_spec.lua')" -c "qa!" && PLENARY_PATH=$HOME/.local/share/nvim/lazy/plenary.nvim nvim --headless --noplugin -i NONE -u tests/minimal_init.lua -c "lua require('plenary.busted').run('tests/commit_spec.lua')" -c "qa!" && PLENARY_PATH=$HOME/.local/share/nvim/lazy/plenary.nvim nvim --headless --noplugin -i NONE -u tests/minimal_init.lua -c "lua require('plenary.busted').run('tests/workbench_spec.lua')" -c "qa!"
```

Expected: PASS for all three.

- [ ] **Step 6: Commit**

```bash
cd /Users/cuijieming/work/opensvn.nvim
git add lua/svn/ui/picker.lua lua/svn/ui/commit.lua lua/svn/ui/workbench.lua tests/picker_spec.lua tests/commit_spec.lua tests/workbench_spec.lua
git commit -m "feat(commit): floating message picker with live merged history"
```

---

### Task 3: Docs

**Files:**
- Modify: `lua/svn/ui/help.lua`
- Modify: `README.md`
- Modify: `doc/opensvn.nvim.txt`

- [ ] **Step 1: Update the commit help table (`lua/svn/ui/help.lua`)**

Replace the commit table's `gh` lines with:

```lua
    "gh       recent messages (server + local)",
    "         j/k move · <CR> insert · q close",
```

- [ ] **Step 2: Update the `all` help table's Commit section**

```lua
    "Commit",
    "  <C-s>    submit                 q        cancel",
    "  gh       recent messages (server + local); j/k · <CR> · q",
```

- [ ] **Step 3: Update README**

Replace the commit-tab gh sentence:

```markdown
- The bottom pane is the message editor (`<C-s>` submit, `q` cancel). `gh` opens a floating picker (list plus full-message preview; `j`/`k` move, `<CR>` inserts, `q` closes) combining the recent **server-side** log of the working-copy root (`r<rev> <author> · first line`, all authors) with locally recorded messages from every Neovim instance (`local · …`, deduplicated). The local store is read fresh each time, so commits made by another running instance are immediately selectable; when `svn log` fails only the local messages are shown.
```

- [ ] **Step 4: Update the vimdoc commit keys**

In `doc/opensvn.nvim.txt` find the commit section and set:

```text
  gh          pick from recent commit messages: server log plus local
              messages from all Neovim instances, deduplicated
              (j/k move, <CR> insert, q close)
```

- [ ] **Step 5: Commit**

```bash
cd /Users/cuijieming/work/opensvn.nvim
git add lua/svn/ui/help.lua README.md doc/opensvn.nvim.txt
git commit -m "docs: commit message picker"
```

---

### Task 4: Full verification

**Files:**
- No changes (verification only)

- [ ] **Step 1: Format changed Lua files**

```bash
cd /Users/cuijieming/work/opensvn.nvim
stylua lua/svn/ui/picker.lua lua/svn/ui/commit.lua lua/svn/ui/workbench.lua lua/svn/ui/help.lua tests/picker_spec.lua tests/commit_spec.lua tests/workbench_spec.lua
```

Expected: no errors; if stylua is missing, note it.

- [ ] **Step 2: Run the full suite**

```bash
cd /Users/cuijieming/work/opensvn.nvim && make test > /tmp/opensvn-test.log 2>&1; echo "exit=$?"; grep -E "Failed :|Errors :" /tmp/opensvn-test.log | sed 's/\x1b\[[0-9;]*m//g' | sort | uniq -c
```

Expected: `exit=0` and every failure/error count line is `0`.

- [ ] **Step 3: Confirm the tree is clean**

```bash
cd /Users/cuijieming/work/opensvn.nvim
git status --short
git log --oneline -3
```
