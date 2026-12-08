# opensvn.nvim workbench 左侧列表：宽度自适应截断与 40% 默认宽度

日期：2026-12-07
状态：已确认

## 背景

svn workbench 左侧列表里的路径文本按渲染时窗口宽度截断（`workbench.lua` 的 `build_list`：`path_width = max(16, width - 14)`，`render_list` 用 `nvim_win_get_width` 取宽度）。但重渲染只挂在 `VimResized`（终端整体尺寸变化）上：拖拽分隔条、`:vertical resize`、打开/关闭同 tab 的其它分屏导致左侧窗口宽度变化时（`WinResized`）不会重新渲染，路径看起来仍是旧的固定截断。另外左侧默认宽度是硬编码的 `ui.sidebar_width = 36` 列。

## 目标

- 左侧窗口宽度变化时，路径文本按新宽度重新截断。
- 左侧默认宽度改为终端宽度的 40%（最小 20 列），可通过配置调整。

## 非目标

- 终端整体 resize 后不强制把左侧拉回 40%（只在首次打开时按比例取宽），避免覆盖用户手动调整。
- 不改动 log 视图与 commit 窗口。
- 不改动 workbench 预览/选择等其它行为。

## 设计

### 配置

`lua/svn/config.lua` 默认值：

```lua
ui = { sidebar_ratio = 0.4, log_list_ratio = 0.5, min_split_width = 100, min_log_split_width = 120 },
```

移除 `ui.sidebar_width`（项目新，未有使用者配置它）。README 与 `doc/opensvn.nvim.txt` 的配置示例同步。

### 打开时宽度

`workbench.lua` `M.open_session` horizontal 分支：

```lua
local width = math.max(20, math.floor(vim.o.columns * config.get().ui.sidebar_ratio))
vim.api.nvim_win_set_width(list_win, width)
```

vertical（堆叠）分支保持现有行为（高度取半屏）。

### 动态重截断

- `render_list(ctx)` 渲染后记录 `ctx.list_width = vim.api.nvim_win_get_width(ctx.list_win)`。
- `setup_autocmds(ctx)` 新增 `WinResized` autocmd：
  - `layout.valid(VIEW)` 且 `nvim_win_is_valid(ctx.list_win)` 时，若 `nvim_win_get_width(ctx.list_win) ~= ctx.list_width`，调用 `render_list(ctx)`。
  - 保留现有 `VimResized` 处理（终端整体缩放也会改变窗口宽度；`render_list` 更新 `ctx.list_width` 后重复事件不会重复渲染）。
- 光标位置沿用 `render_list` 现有保护（行数不足时 clamp），不新增滚动恢复逻辑。

## 边界情况

- 宽度小于 16+14 时 `path_width` 已有下限 16，路径仍会被截断到 `…`，行为不变。
- 打开的窗口宽度恰好等于上次渲染宽度：不重渲染（避免无意义刷新）。
- workbench 视图未打开时 `WinResized` 回调直接返回。

## 测试

- `tests/workbench_spec.lua`：`build_list` 宽度敏感性——同一长路径在 width=80 时完整出现在行内；width=40 时被截断且每行显示宽度不超过 40。
- `tests/workbench_spec.lua`（或配置相关 spec）：`require("svn.config").get().ui.sidebar_ratio == 0.4`。
- 手测：打开 workbench，拖拽分隔条/`:vertical resize 60` 后路径文本随宽度变化。

## 兼容性

- 移除 `ui.sidebar_width`：破坏性配置变更，但项目上线不久且该默认值未被外部配置覆盖。
- 无其它 API 变更。
