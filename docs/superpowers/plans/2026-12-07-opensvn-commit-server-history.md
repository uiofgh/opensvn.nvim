# 提交窗口 `gh` 改为服务端最近日志 — 实现计划

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** 提交窗口的 `gh` 从本地 `messages.json` 改为展示当前工作副本根 URL 的最近服务端提交日志（`r<rev> <author> · 首行`），选中插入完整 message；拉取失败降级本地历史。

**Architecture:** 取数放在 `svn.actions.log_recent`（复用 `cli.run` 异步执行 + `log_model.parse`）；列表构建为纯函数 `svn.ui.commit.history_items`；`commit.lua` 的 `insert_history` 负责防抖、loading winbar、选择器与降级。`gh` 拉取条数复用 `commit.message_history_size`。

**Tech Stack:** Lua / Neovim API / vim.system（经 `svn.cli`）/ plenary busted 测试 / 真实 svn 临时仓库集成测试。

**Spec:** `docs/superpowers/specs/2026-12-07-opensvn-commit-server-history-design.md`

---

## 文件结构

| 文件 | 变更 |
|---|---|
| `lua/svn/actions.lua` | 新增 `M.log_recent(session, limit, cb)` |
| `lua/svn/ui/commit.lua` | 新增 `M.history_items(revs)`；重写 `insert_history`；顶部 require `svn.config` |
| `lua/svn/ui/help.lua` | commit 帮助文案更新 |
| `README.md` | 提交流程说明与配置注释 |
| `doc/opensvn.nvim.txt` | commit 章节按键说明与配置示例注释 |
| `tests/actions_spec.lua` | `log_recent` 集成测试 |
| `tests/commit_spec.lua` | `history_items` 单测 |

**单测运行命令（全计划统一使用）:**

```bash
PLENARY_PATH=$HOME/.local/share/nvim/lazy/plenary.nvim nvim --headless --noplugin -i NONE \
  -u tests/minimal_init.lua \
  -c "lua require('plenary.busted').run('tests/<spec>.lua')" -c "qa!"
```

期望输出形如：

```
Success:  <N>
Failed :  0
Errors :  0
```

**全量测试:** `make test`

---

### Task 1: `actions.log_recent` 拉取服务端最近日志

**Files:**
- Modify: `lua/svn/actions.lua`（在文件末尾 `return M` 之前追加）
- Test: `tests/actions_spec.lua`（在最后一个 `end)` 之前插入）

- [ ] **Step 1: 写失败测试**

在 `tests/actions_spec.lua` 中，紧挨文件末尾的 `end)`（describe 的收尾）之前插入：

```lua
  it("lists recent server log messages newest first", function()
    local env = helpers.create_repo()
    vim.fn.writefile({ "a" }, env.wc .. "/a.txt")
    helpers.sh({ "svn", "add", "a.txt" }, { cwd = env.wc })
    helpers.sh({ "svn", "commit", "-q", "-m", "first message" }, { cwd = env.wc })
    vim.fn.writefile({ "changed" }, env.wc .. "/a.txt")
    helpers.sh({ "svn", "commit", "-q", "-m", "second message" }, { cwd = env.wc })
    local s = open_session(env.wc)
    local done, res, revs = false, nil, nil
    actions.log_recent(s, 10, function(r, list)
      res, revs = r, list
      done = true
    end)
    assert.is_true(helpers.wait_for(function() return done end))
    assert.are.equal(0, res.code)
    assert.is_truthy(revs)
    assert.are.equal("second message", revs[1].message)
    assert.are.equal("first message", revs[2].message)
  end)
```

- [ ] **Step 2: 运行测试确认失败**

Run:

```bash
PLENARY_PATH=$HOME/.local/share/nvim/lazy/plenary.nvim nvim --headless --noplugin -i NONE \
  -u tests/minimal_init.lua \
  -c "lua require('plenary.busted').run('tests/actions_spec.lua')" -c "qa!"
```

Expected: FAIL —— `attempt to call field 'log_recent' (a nil value)`，Failed/Errors 计数非 0。

- [ ] **Step 3: 实现 `log_recent`**

在 `lua/svn/actions.lua` 的 `M.search_log` 之后、`return M` 之前追加：

```lua
function M.log_recent(session, limit, cb)
  cli.run({ "log", "--xml", "-l", tostring(limit), "--", session.url }, {
    cwd = session.root,
    on_exit = function(res)
      if res.code ~= 0 then
        if cb then cb(res, nil) end
        return
      end
      local ok, revs = pcall(log_model.parse, res.stdout)
      if not ok then
        if cb then cb({ code = -1, stderr = revs, stdout = "" }, nil) end
        return
      end
      if cb then cb(res, revs) end
    end,
  })
end
```

- [ ] **Step 4: 运行测试确认通过**

同 Step 2 命令。Expected: 全部 Success，`Failed: 0`，`Errors: 0`。

- [ ] **Step 5: 提交**

```bash
git add lua/svn/actions.lua tests/actions_spec.lua
git commit -m "feat(actions): fetch recent server log messages"
```

---

### Task 2: `commit.history_items` 构建选择器条目

**Files:**
- Modify: `lua/svn/ui/commit.lua`（在 `M.normalize_message` 之后插入）
- Test: `tests/commit_spec.lua`（文件末尾追加 describe）

- [ ] **Step 1: 写失败测试**

在 `tests/commit_spec.lua` 末尾追加：

```lua
describe("commit.history_items", function()
  it("keeps newest-first order, dedupes messages and formats labels", function()
    local items = commit.history_items {
      { revision = 12, author = "alice", message = "#100 first" },
      { revision = 11, author = "bob", message = "#99 second" },
      { revision = 10, author = "malory", message = "#100 first" },
      { revision = 9, author = "alice", message = "" },
    }
    assert.are.equal(2, #items)
    assert.are.equal("r12 alice · #100 first", items[1].label)
    assert.are.equal("#100 first", items[1].message)
    assert.are.equal("r11 bob · #99 second", items[2].label)
    assert.are.equal("#99 second", items[2].message)
  end)

  it("uses ? for a missing author and keeps multiline messages whole", function()
    local items = commit.history_items {
      { revision = 3, author = "", message = "subject\n\nbody line" },
    }
    assert.are.equal(1, #items)
    assert.are.equal("r3 ? · subject", items[1].label)
    assert.are.equal("subject\n\nbody line", items[1].message)
  end)

  it("truncates labels to 80 display cells", function()
    local long = "很长很长很长很长很长很长很长很长很长很长很长很长很长很长很长很长很长很长很长很长很长"
    local items = commit.history_items {
      { revision = 7, author = "someone", message = long },
    }
    assert.are.equal(1, #items)
    assert.is_true(vim.fn.strdisplaywidth(items[1].label) <= 80)
    assert.are.equal(long, items[1].message)
  end)
end)
```

- [ ] **Step 2: 运行测试确认失败**

```bash
PLENARY_PATH=$HOME/.local/share/nvim/lazy/plenary.nvim nvim --headless --noplugin -i NONE \
  -u tests/minimal_init.lua \
  -c "lua require('plenary.busted').run('tests/commit_spec.lua')" -c "qa!"
```

Expected: FAIL —— `attempt to call field 'history_items' (a nil value)`。

- [ ] **Step 3: 实现 `history_items`**

在 `lua/svn/ui/commit.lua` 的 `M.normalize_message` 之后、`local function message_lines` 之前插入：

```lua
local LABEL_WIDTH = 80

function M.history_items(revs)
  local seen = {}
  local out = {}
  for _, rev in ipairs(revs) do
    local message = rev.message
    if message and message ~= "" and not seen[message] then
      seen[message] = true
      local author = rev.author ~= "" and rev.author or "?"
      local first = vim.split(message, "\n", { plain = true })[1] or message
      local prefix = ("r%d %s · "):format(tonumber(rev.revision) or 0, author)
      local width = math.max(1, LABEL_WIDTH - vim.fn.strdisplaywidth(prefix))
      table.insert(out, { label = prefix .. render.truncate_middle(first, width), message = message })
    end
  end
  return out
end
```

- [ ] **Step 4: 运行测试确认通过**

同 Step 2 命令。Expected: 全部 Success，`Failed: 0`，`Errors: 0`。

- [ ] **Step 5: 提交**

```bash
git add lua/svn/ui/commit.lua tests/commit_spec.lua
git commit -m "feat(commit): build history items from server log"
```

---

### Task 3: `insert_history` 改用服务端日志（含本地降级）

**Files:**
- Modify: `lua/svn/ui/commit.lua`（顶部 require；替换现有 `insert_history`）
- Verify: 临时 svn 仓库 + tmux 手工冒烟

- [ ] **Step 1: 顶部增加 config require**

在 `lua/svn/ui/commit.lua` 顶部 require 区（`local messages = require "svn.messages"` 之后）加：

```lua
local config = require "svn.config"
```

- [ ] **Step 2: 替换 `insert_history`**

将现有 `local function insert_history() ... end` 整块（从 `local function insert_history()` 开始，到其内部 `dialog.select(...)` 调用之后的收尾 `end` 为止，原实现不含 `fetching` 防抖与降级逻辑）替换为：

```lua
    local fetching = false
    local function insert_history()
      if fetching then return end
      fetching = true
      render.winbar(msg_win, "SVN commit · loading recent messages…")
      actions.log_recent(session, config.get().commit.message_history_size, function(res, revs)
        fetching = false
        if not vim.api.nvim_buf_is_valid(msg_buf) then return end
        render.winbar(msg_win, v.winbar)
        local items, title
        if res.code == 0 and revs then
          items = M.history_items(revs)
          title = "Recent server messages"
        else
          vim.notify("Server log unavailable; showing local history", vim.log.levels.WARN, { title = "opensvn" })
          items = {}
          for _, msg in ipairs(messages.list()) do
            local first = vim.split(msg, "\n", { plain = true })[1] or msg
            table.insert(items, { label = render.truncate_middle(first, LABEL_WIDTH), message = msg })
          end
          title = "Recent commit messages (local)"
        end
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
          local found = idx and items[idx] and items[idx].message or by_label[choice]
          if not found then return end
          local apply = function()
            vim.api.nvim_buf_set_lines(msg_buf, 0, -1, false, vim.split(found, "\n", { plain = true }))
          end
          if M.normalize_message(message_lines(msg_buf)) == "" then
            apply()
          else
            dialog.confirm("Replace the current commit message?", "The existing text will be overwritten.", "Replace message", function(ok)
              if ok then apply() end
            end)
          end
        end)
      end)
    end
```

- [ ] **Step 3: 全量测试**

Run: `make test`
Expected: 全部通过（与改动前基线一致，无新增失败）。

- [ ] **Step 4: 构造临时仓库做 UI 冒烟验证**

```bash
TMP=$(mktemp -d)
svnadmin create "$TMP/repo"
svn checkout -q "file://$TMP/repo" "$TMP/wc"
echo a > "$TMP/wc/a.txt"
svn add -q "$TMP/wc/a.txt"
svn commit -q -m "smoke message one" "$TMP/wc"
echo b >> "$TMP/wc/a.txt"
svn commit -q -m "smoke message two" "$TMP/wc"
echo c >> "$TMP/wc/a.txt"          # 留一个本地修改，保证 commit tab 可用
mkdir -p "$TMP/state/opensvn.nvim"
printf '["local fallback message"]' > "$TMP/state/opensvn.nvim/messages.json"
cat > "$TMP/init.lua" <<EOF
vim.opt.rtp:prepend "/Users/cuijieming/work/opensvn.nvim"
require("svn").setup()
EOF
echo "TMP=$TMP"
```

启动 tmux 中的 nvim（命令中的 `$TMP` 用上一步输出的实际路径替换）：

```bash
XDG_STATE_HOME=$TMP/state tmux new-session -d -s svnsmoke -x 160 -y 45 \
  "nvim -u $TMP/init.lua $TMP/wc/a.txt"
```

打开提交窗口（绕过 workbench 导航，直接调用 commit UI）：

```bash
tmux send-keys -t svnsmoke \
  ':lua local S=require("svn.session"); S.open("'$TMP'/wc", function(_, s) vim.schedule(function() require("svn.ui.commit").open(s, {"a.txt"}) end) end)' Enter
sleep 2
tmux send-keys -t svnsmoke Escape
tmux send-keys -t svnsmoke 'gh'
sleep 1
tmux capture-pane -p -t svnsmoke | tail -20
```

Expected: 出现选择器，标题 `Recent server messages`，至少两行形如
`1: r2 <本机用户名> · smoke message two`、`2: r1 <本机用户名> · smoke message one`。

- [ ] **Step 5: 验证失败降级**

```bash
tmux send-keys -t svnsmoke Escape
mv "$TMP/repo" "$TMP/repo.hidden"   # 让 svn log 失败
tmux send-keys -t svnsmoke 'gh'
sleep 1
tmux capture-pane -p -t svnsmoke | tail -20
```

Expected: 出现警告通知 `Server log unavailable; showing local history`，选择器标题 `Recent commit messages (local)`，包含 `local fallback message`。

清理：`tmux kill-session -t svnsmoke; rm -rf "$TMP"`

- [ ] **Step 6: 提交**

```bash
git add lua/svn/ui/commit.lua
git commit -m "feat(commit): pick recent messages from server log with local fallback"
```

---

### Task 4: 同步帮助与文档

**Files:**
- Modify: `lua/svn/ui/help.lua`（commit 段）
- Modify: `README.md`（Commit flow 节；配置示例注释）
- Modify: `doc/opensvn.nvim.txt`（COMMIT 章节按键表；配置示例）

- [ ] **Step 1: 更新 `lua/svn/ui/help.lua`**

将 commit 段的两行键位：

```lua
    "<C-s>    submit commit            q       cancel",
    "gh       insert recent message    ?       help",
```

改为：

```lua
    "<C-s>    submit commit            q       cancel",
    "gh       insert server log msg    ?       help",
    "         (falls back to local history)",
```

- [ ] **Step 2: 更新 `README.md`**

将 Commit flow 中的这一条：

```markdown
- The bottom pane is the message editor (`<C-s>` submit, `q` cancel, `gh` recent messages).
```

改为：

```markdown
- The bottom pane is the message editor (`<C-s>` submit, `q` cancel). `gh` picks from the recent **server-side** log messages of the working-copy root (`r<rev> <author> · first line`, all authors); when `svn log` fails it falls back to locally recorded messages.
```

并将配置示例行：

```lua
  commit = { message_history_size = 50 },
```

改为：

```lua
  commit = { message_history_size = 50 }, -- also the `svn log -l` count used by `gh`
```

- [ ] **Step 3: 更新 `doc/opensvn.nvim.txt`**

将 COMMIT 章节按键表中：

```
  gh          insert a recent message
```

改为：

```
  gh          insert a recent server log message
              (falls back to local history when svn log fails)
```

并将配置示例行同步为：

```
    commit = { message_history_size = 50 }, -- also the `svn log -l` count used by `gh`
```

- [ ] **Step 4: 全量测试**

Run: `make test`
Expected: 全部通过。

- [ ] **Step 5: 提交**

```bash
git add lua/svn/ui/help.lua README.md doc/opensvn.nvim.txt
git commit -m "docs: describe server log message history"
```

---

### Task 5: 格式与最终验证

- [ ] **Step 1: 运行 stylua**

Run: `make fmt`
Expected: 无报错；若产生格式变更则**单独提交**：

```bash
git add -A
git commit -m "style: stylua"
```

- [ ] **Step 2: 全量测试**

Run: `make test`
Expected: 全部通过，`Failed: 0`，`Errors: 0`。

- [ ] **Step 3: 确认工作区干净**

Run: `git status --short`
Expected: 无输出（或仅剩与本次无关的既有改动；如有需说明）。
