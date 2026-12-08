# Workbench 左侧列表宽度自适应 — 实现计划

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** workbench 左侧列表在分隔窗口宽度变化时按新宽度重新截断路径；左侧默认宽度改为终端宽度的 40%（可通过 `ui.sidebar_ratio` 配置）。

**Architecture:** `render_list` 渲染时记录 `ctx.list_width`；新增 `WinResized` autocmd 在宽度变化时重渲染（现有 `VimResized` 保留）。打开时 horizontal 布局用 `max(20, floor(columns × ui.sidebar_ratio))` 设置左侧宽度，`ui.sidebar_width` 被 `ui.sidebar_ratio = 0.4` 取代。

**Tech Stack:** Lua / Neovim API / plenary busted 测试（headless 下用 `nvim_exec_autocmds` 驱动 WinResized 回调）/ 真实 svn 临时仓库。

**Spec:** `docs/superpowers/specs/2026-12-07-opensvn-workbench-list-width-design.md`

---

## 文件结构

| 文件 | 变更 |
|---|---|
| `lua/svn/config.lua` | `ui.sidebar_width = 36` → `ui.sidebar_ratio = 0.4` |
| `lua/svn/ui/workbench.lua` | `render_list` 记录 `ctx.list_width`；新增 `WinResized` autocmd；打开时按比例设置宽度 |
| `tests/workbench_spec.lua` | 配置默认值断言、`build_list` 宽度敏感性、打开宽度与 WinResized 重渲染集成测试 |
| `README.md` | 配置示例 `sidebar_width` → `sidebar_ratio` |
| `doc/opensvn.nvim.txt` | 同上 |

**单 spec 运行命令（全计划统一使用）:**

```bash
PLENARY_PATH=$HOME/.local/share/nvim/lazy/plenary.nvim nvim --headless --noplugin -i NONE \
  -u tests/minimal_init.lua \
  -c "lua require('plenary.busted').run('tests/workbench_spec.lua')" -c "qa!"
```

**全量测试:** `make test`（改动前基线：38 通过）

---

### Task 1: 配置 `ui.sidebar_ratio`

**Files:**
- Modify: `lua/svn/config.lua:5`
- Test: `tests/workbench_spec.lua`（在文件末尾追加 describe）

- [ ] **Step 1: 写失败测试**

在 `tests/workbench_spec.lua` 末尾追加：

```lua
describe("workbench sidebar config", function()
  it("defaults to a 0.4 sidebar ratio", function()
    local cfg = require("svn.config").get()
    assert.are.equal(0.4, cfg.ui.sidebar_ratio)
    assert.is_nil(cfg.ui.sidebar_width)
  end)
end)
```

- [ ] **Step 2: 运行测试确认失败**

```bash
PLENARY_PATH=$HOME/.local/share/nvim/lazy/plenary.nvim nvim --headless --noplugin -i NONE \
  -u tests/minimal_init.lua \
  -c "lua require('plenary.busted').run('tests/workbench_spec.lua')" -c "qa!"
```

Expected: FAIL —— `sidebar_ratio` 为 nil。

- [ ] **Step 3: 修改默认配置**

`lua/svn/config.lua` 第 5 行：

```lua
  ui = { sidebar_width = 36, log_list_ratio = 0.5, min_split_width = 100, min_log_split_width = 120 },
```

改为：

```lua
  ui = { sidebar_ratio = 0.4, log_list_ratio = 0.5, min_split_width = 100, min_log_split_width = 120 },
```

- [ ] **Step 4: 运行测试确认通过**

同 Step 2 命令。Expected: 全部 Success，`Failed: 0`，`Errors: 0`。

- [ ] **Step 5: 提交**

```bash
git add lua/svn/config.lua tests/workbench_spec.lua
git commit -m "feat(ui): sidebar ratio config replaces fixed sidebar width"
```

---

### Task 2: `build_list` 宽度敏感性回归测试

`build_list` 已按传入宽度截断，本任务只补测试防止回归。

**Files:**
- Test: `tests/workbench_spec.lua`（在 `describe("workbench.build_list")` 内追加一个 `it`）

- [ ] **Step 1: 写测试**

在 `describe("workbench.build_list", function()` 内、该 describe 结束的 `end)` 之前追加：

```lua
  it("truncates paths to the current list width", function()
    local long = "dir/subdir/deeper/file_with_long_name.lua"
    local entries = { { path = long, item = "modified", letter = "M", props = "none" } }
    local state = { selected = {}, collapsed = {} }
    local sess = { root = "/wc", revision = 1 }
    local wide = workbench.build_list(sess, entries, state, 80)
    assert.is_truthy(table.concat(wide.lines, "\n"):find(long, 1, true))
    local narrow = workbench.build_list(sess, entries, state, 40)
    local text = table.concat(narrow.lines, "\n")
    assert.is_nil(text:find(long, 1, true))
    assert.is_truthy(text:find("…", 1, true))
    for _, line in ipairs(narrow.lines) do
      assert.is_true(vim.fn.strdisplaywidth(line) <= 40)
    end
  end)
```

- [ ] **Step 2: 运行测试**

同单 spec 命令。Expected: 全部 Success（`build_list` 已宽度敏感，此测试应直接通过；若失败说明现有截断逻辑与规格不符，先停下排查）。

- [ ] **Step 3: 提交**

```bash
git add tests/workbench_spec.lua
git commit -m "test(ui): workbench list truncates paths to the list width"
```

---

### Task 3: 按比例打开 + WinResized 动态重渲染

**Files:**
- Modify: `lua/svn/ui/workbench.lua`（`render_list`、`setup_autocmds`、`M.open_session`）
- Test: `tests/workbench_spec.lua`（追加集成测试）

- [ ] **Step 1: 写失败测试**

在 `tests/workbench_spec.lua` 末尾追加：

```lua
describe("workbench sidebar width", function()
  if not helpers.has_svn() then
    pending "svn/svnadmin not available"
    return
  end

  local saved_columns

  before_each(function()
    saved_columns = vim.o.columns
    vim.o.columns = 160
  end)

  after_each(function()
    vim.o.columns = saved_columns
    if layout.valid "workbench" then layout.close_view "workbench" end
    vim.cmd "silent! tabonly"
    vim.cmd "silent! only"
  end)

  local function open_wc_with_long_modified_path()
    local env = helpers.create_repo()
    local rel = "dir/subdir/deeper/file_with_long_name.lua"
    vim.fn.mkdir(env.wc .. "/dir/subdir/deeper", "p")
    vim.fn.writefile({ "a" }, env.wc .. "/" .. rel)
    helpers.sh({ "svn", "add", "--parents", rel }, { cwd = env.wc })
    helpers.sh({ "svn", "commit", "-q", "-m", "r1" }, { cwd = env.wc })
    vim.fn.writefile({ "changed" }, env.wc .. "/" .. rel)
    local done, s = false, nil
    session.open(env.wc, function(_, sess)
      s = sess
      done = true
    end)
    assert.is_true(helpers.wait_for(function() return done end))
    workbench.open_session(s)
    local view = layout.valid "workbench"
    assert.is_truthy(view)
    assert.is_true(helpers.wait_for(function() return view.ctx and #view.ctx.line_items > 0 end))
    return view, rel
  end

  it("opens the list at 40% of the editor width", function()
    local view = open_wc_with_long_modified_path()
    assert.are.equal(math.max(20, math.floor(160 * 0.4)), vim.api.nvim_win_get_width(view.ctx.list_win))
  end)

  it("re-truncates the list when the list window width changes", function()
    local view, rel = open_wc_with_long_modified_path()
    local list_win = view.ctx.list_win
    assert.is_truthy(table.concat(vim.api.nvim_buf_get_lines(view.ctx.list_buf, 0, -1, false), "\n"):find(rel, 1, true))
    vim.api.nvim_win_set_width(list_win, 40)
    vim.api.nvim_exec_autocmds("WinResized", {})
    local lines = vim.api.nvim_buf_get_lines(view.ctx.list_buf, 0, -1, false)
    local text = table.concat(lines, "\n")
    assert.is_nil(text:find(rel, 1, true))
    assert.is_truthy(text:find("…", 1, true))
    for _, line in ipairs(lines) do
      assert.is_true(vim.fn.strdisplaywidth(line) <= 40)
    end
  end)
end)
```

注意：`WinResized` 在 headless 下不会由窗口操作自动触发，测试用 `nvim_exec_autocmds("WinResized", {})` 手动驱动已注册的回调。

- [ ] **Step 2: 运行测试确认失败**

同单 spec 命令。Expected: FAIL —— 宽度不是 64（仍是 36）、重截断测试失败（路径仍完整）。

- [ ] **Step 3: `render_list` 记录宽度**

`lua/svn/ui/workbench.lua` 的 `render_list`：

```lua
local function render_list(ctx)
  if not vim.api.nvim_buf_is_valid(ctx.list_buf) then return end
  local width = vim.api.nvim_win_get_width(ctx.list_win)
  local built = M.build_list(ctx.session, ctx.session.entries, ctx.state, width)
```

改为（在取到 width 后记录）：

```lua
local function render_list(ctx)
  if not vim.api.nvim_buf_is_valid(ctx.list_buf) then return end
  local width = vim.api.nvim_win_get_width(ctx.list_win)
  ctx.list_width = width
  local built = M.build_list(ctx.session, ctx.session.entries, ctx.state, width)
```

- [ ] **Step 4: 注册 `WinResized` autocmd**

在 `setup_autocmds` 中现有 `VimResized` autocmd 之后插入：

```lua
  vim.api.nvim_create_autocmd("WinResized", {
    group = ctx.augroup,
    callback = function()
      if not layout.valid(VIEW) then return end
      if not vim.api.nvim_win_is_valid(ctx.list_win) then return end
      if vim.api.nvim_win_get_width(ctx.list_win) ~= ctx.list_width then render_list(ctx) end
    end,
  })
```

- [ ] **Step 5: 打开时按比例设置宽度**

`M.open_session` 的 horizontal 分支：

```lua
    if mode == "horizontal" then
      vim.api.nvim_win_set_width(list_win, config.get().ui.sidebar_width)
    else
```

改为：

```lua
    if mode == "horizontal" then
      local width = math.max(20, math.floor(vim.o.columns * config.get().ui.sidebar_ratio))
      vim.api.nvim_win_set_width(list_win, width)
    else
```

- [ ] **Step 6: 运行测试确认通过**

同单 spec 命令。Expected: 全部 Success，`Failed: 0`，`Errors: 0`。

- [ ] **Step 7: 真实 TUI 手测**

```bash
TMP=$(mktemp -d)
svnadmin create "$TMP/repo"
svn checkout -q "file://$TMP/repo" "$TMP/wc"
mkdir -p "$TMP/wc/dir/subdir/deeper"
echo a > "$TMP/wc/dir/subdir/deeper/file_with_long_name.lua"
svn add -q --parents "$TMP/wc/dir/subdir/deeper/file_with_long_name.lua"
svn commit -q -m r1 "$TMP/wc"
echo b >> "$TMP/wc/dir/subdir/deeper/file_with_long_name.lua"
cat > "$TMP/init.lua" <<EOF
vim.opt.rtp:prepend "/Users/cuijieming/work/opensvn.nvim"
require("svn").setup()
EOF
tmux new-session -d -s wbsmoke -x 160 -y 45 "nvim -u $TMP/init.lua $TMP/wc/dir/subdir/deeper/file_with_long_name.lua"
sleep 2
tmux send-keys -t wbsmoke ':Svn' Enter; sleep 2
tmux capture-pane -p -t wbsmoke | tail -15
```

Expected: 左侧窗口宽度约为 64（160 的 40%）。然后：

```bash
tmux send-keys -t wbsmoke ':vertical resize 40' Enter; sleep 1
tmux capture-pane -p -t wbsmoke | tail -15
```

Expected: 左侧列表中的路径文本重新截断（出现 `…`），不再是 resize 前的完整/旧截断文本。

清理：`tmux kill-session -t wbsmoke; rm -rf "$TMP"`

- [ ] **Step 8: 提交**

```bash
git add lua/svn/ui/workbench.lua tests/workbench_spec.lua
git commit -m "feat(ui): open workbench list at 40% width and re-truncate on resize"
```

---

### Task 4: 文档同步

**Files:**
- Modify: `README.md:65`
- Modify: `doc/opensvn.nvim.txt:334`

- [ ] **Step 1: 更新 README**

将：

```lua
  ui = { sidebar_width = 36, log_list_ratio = 0.5, min_split_width = 100, min_log_split_width = 120 },
```

改为：

```lua
  ui = { sidebar_ratio = 0.4, log_list_ratio = 0.5, min_split_width = 100, min_log_split_width = 120 },
```

- [ ] **Step 2: 更新 vim help**

`doc/opensvn.nvim.txt` 中同样一行：

```
    ui = { sidebar_width = 36, log_list_ratio = 0.5, min_split_width = 100, min_log_split_width = 120 },
```

改为：

```
    ui = { sidebar_ratio = 0.4, log_list_ratio = 0.5, min_split_width = 100, min_log_split_width = 120 },
```

- [ ] **Step 3: 确认没有残留引用**

```bash
grep -rn "sidebar_width" lua tests README.md doc
```

Expected: 无输出。

- [ ] **Step 4: 提交**

```bash
git add README.md doc/opensvn.nvim.txt
git commit -m "docs: sidebar_ratio replaces sidebar_width"
```

---

### Task 5: 格式与最终验证

- [ ] **Step 1: stylua**

Run: `make fmt`
Expected: 无报错；若有格式变更则单独提交：

```bash
git add -A
git commit -m "style: stylua"
```

- [ ] **Step 2: 全量测试**

Run: `make test`
Expected: 全部通过（基线 38 + 新增用例），`Failed: 0`，`Errors: 0`。

- [ ] **Step 3: 工作区检查**

Run: `git status --short`
Expected: 无输出（或仅与本计划无关的既有改动，需说明）。
