# opensvn.nvim 提交窗口：`gh` 历史改为服务端最近日志

日期：2026-12-07
状态：已确认（方案 A）

## 背景

提交窗口按 `gh` 打开「Recent commit messages」选择器，当前实现（`lua/svn/ui/commit.lua` 的 `insert_history`）只读本地 `~/.local/state/nvim/opensvn.nvim/messages.json`——它只包含用户在本插件里提交成功过的消息。换机器或刚开始使用插件时列表只有一两条甚至为空，用户实际想要的是**服务端最近的提交日志**（当前分支上所有作者的最近提交），从中挑选消息复用。

## 目标

- `gh` 显示当前工作副本根 URL 的服务端最近提交日志，格式 `r<rev> <author> · <message 首行>`。
- 选中后插入完整提交消息（多行原样保留）。
- 拉取失败（离线/认证/超时）时降级显示本地历史，并明确提示。

## 非目标

- 不做分页、搜索或增量加载（只取最近 N 条）。
- 不做会话级缓存（后续需要再加）。
- 不改变提交本身的行为；本地 `messages.json` 记录保留，仅作为降级来源。

## 设计

### 取数：`svn.actions.log_recent(session, limit, cb)`

在 `lua/svn/actions.lua` 新增：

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

- 作用域固定为 `session.url`（工作副本根 URL），不限路径，包含所有作者。
- 不加 `-v`（不需要变更路径，输出更轻）。
- `log_model.parse` 已处理 XML 解析、trim message、missing author（`xml.text` 返回 `""`）。

### 列表构建：`svn.ui.commit.history_items(revs)`（纯函数，便于单测）

输入 `log_model.parse` 的 revs（svn log 默认新→旧）：

- 跳过空 message。
- 相同 message 去重，保留最新一条（首次出现）。
- 每条输出 `{ label = ..., message = ... }`：
  - `first` = `vim.split(message, "\n", { plain = true })[1]`（message 已被 `log_model.parse` trim，首行非空）。
  - `author` 为空时显示 `?`。
  - `prefix` = `("r%d %s · "):format(rev.revision, author)`。
  - `label` = `prefix .. render.truncate_middle(first, math.max(1, 80 - strdisplaywidth(prefix)))`，整体按 80 显示宽度截断。
  - `message` 为完整原始 message（多行保留）。

### 交互：`commit.lua` 的 `insert_history`

1. 防抖：`fetching` 标记；拉取期间再按 `gh` 直接忽略。
2. winbar 临时显示 `SVN commit · loading recent messages…`，完成/失败后恢复 `v.winbar`。
3. 调 `actions.log_recent(session, config.commit.message_history_size, ...)`；`limit` 复用现有配置（默认 50），不新增配置项。
4. 成功且 `history_items` 非空：
   - `dialog.select(labels, "Recent server messages", ...)`。
   - 用回调第二个参数（`vim.ui.select` 的 `idx`）定位所选 message；若 picker 未提供 idx，回退按 label 相等查找。
   - 插入沿用现有流程：消息 buffer 为空直接覆盖，否则 `dialog.confirm` 确认后替换。
5. 成功但过滤后为空：`vim.notify "No recent messages"`。
6. 失败：`vim.notify(..., WARN)` 提示降级，用现有本地逻辑构建列表（首行+truncate），标题 `Recent commit messages (local)`。
7. 拉取期间提交窗口已关闭（`nvim_buf_is_valid(msg_buf)` 为 false）→ 丢弃结果，不弹选择器。

### 文案

- `lua/svn/ui/help.lua` commit 段：`gh` 描述改为「insert recent server log message（失败时降级本地）」。
- `README.md` 提交流程一节补充：`gh` 展示工作副本根 URL 的最近服务端日志，离线时降级本地历史；`commit.message_history_size` 同时控制拉取条数。

## 边界情况

- 空仓库 / 无任何提交：revs 为空 → `No recent messages`。
- 提交消息全空：去重过滤后为空 → 同上。
- 认证失败 / 离线 / svn 不存在：降级本地历史 + 警告通知。
- 快速连按 `gh`：防抖忽略重入。
- 拉取过程中窗口被关闭（`q` / tab 关闭）：丢弃回调结果。

## 测试

- `tests/commit_spec.lua`：`history_items` 单测——保持新→旧顺序、相同消息去重保留最新、跳过空消息、`r<rev> <author> · 首行` 标签格式、多行 message 完整保留、author 为空显示 `?`。
- `tests/actions_spec.lua`：`log_recent` 集成测试——`svnadmin` 临时仓库两次提交，断言 `res.code == 0`、revs 新→旧、message 正确。

## 兼容性

- 无破坏性 API 变更；`dialog.select` 继续透传 `vim.ui.select` 的 `(choice, idx)`。
- 本地消息记录机制保持不变，仅角色从「唯一来源」变为「降级来源」。
