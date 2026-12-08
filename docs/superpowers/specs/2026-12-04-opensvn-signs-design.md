# opensvn.nvim — SVN 行标（signs）设计

日期：2026-12-04（修订：2026-12-04 晚——插件不在文件 buffer 安装任何键位；BASE 解码改用 buffer 的 `fileencoding` 以修复 GBK 文件还原后保存报 E513；hunk 操作使用当前窗口光标并在操作前 flush 待处理防抖；`make test` 的 plenary harness 超时放宽到 180s）
状态：已确认（用户指令「推进到完成」，不再逐段确认）
关联：`2026-12-03-opensvn-nvim-design.md`。本文档修订其非目标第 30 行「状态栏/行标 signs（vim-signify 已覆盖）」——行标改由本插件实现，vim-signify 移除。

## 背景

用户日常用 vim-signify 显示 SVN 工作副本的行级改动，功能停留在 sign 字形 + 保存后刷新。opensvn.nvim 已具备 `session`/`cli`/`diff`/`encoding`/`blame` 等基础设施，本设计把行标能力收进插件，体验对齐 gitsigns.nvim：实时刷新、hunk 导航、浮动预览、局部还原、分层开关。

## 目标 / 非目标

**目标**

1. 实时行标：add / change / delete / topdelete / changedelete 五种标记。
2. 颜色：sign 字形着色 + 可选 numhl（行号染色）+ linehl（整行背景），均由 colorscheme 语义色派生。
3. hunk 导航 `]c` / `[c`（支持 count、首尾环绕）。
4. 当前 hunk 浮动预览（unified diff，`filetype=diff`）。
5. hunk 还原 / buffer 还原到 BASE（buffer 编辑语义，可 `u` 撤销）。
6. 分层开关（signs / numhl / linehl）与手动刷新。
7. 零运行时依赖；全部 svn 调用异步；不阻塞 UI。

**非目标（YAGNI）**

- stage/unstage（SVN 无暂存区；对应能力映射为本地撤销）。
- word_diff 词级高亮。
- statusline / lualine 组件。
- numhl/linehl 逐标记类型独立配置（三层全局开关即可）。
- 未纳管文件显示全新增（直接跳过）。
- lock、冲突专用标记（工作台负责）。
- Windows 特化。

## 已确认决策

| 主题 | 决策 |
|---|---|
| 功能范围 | gitsigns 标准子集：signs + 实时刷新 + 导航 + 预览 + 还原 + 开关 |
| 颜色 | sign 着色 + 可选 numhl/linehl（默认关闭）；不做 word_diff |
| 刷新模型 | 实时：缓存 BASE + `vim.diff`，`on_lines` 防抖 150ms |
| 特殊文件 | 未纳管 / 二进制 / 不可解码 / 超限静默跳过 |
| vim-signify | 从用户配置移除；opensvn 负责 SVN 行标，gitsigns 继续负责 git |
| 文件 buffer 键位 | 插件不安装任何键位（blame 的 `gB` 同步移除）；只提供命令、`<Plug>` 与公开 API，TUI 视图内部的键保留；用户配置提供建议映射 |
| 技术路径 | `svn cat -r BASE -- <WC 路径>` 缓存基线（不读 pristine、不每次跑 `svn diff`） |

## 实证结论（已在本机验证）

- `vim.diff(a, b, { result_type = "indices" })` 的 `a`/`b` 是**整串文本**（`table.concat(lines, "\n")`，行列表非空时末尾加 `\n`），不是行列表。
- indices 的编号与 unified diff 头完全一致：`{ start_a, count_a, start_b, count_b }` 中 `start_x` 是该侧首个行号（1-based）；该侧 `count_x == 0` 时 `start_x` 为插入点前的行数（可为 0）。例：两行文件尾部新增 1 行 → `{2, 0, 3, 1}`；顶部删除 1 行 → `{1, 1, 0, 0}`。
- `result_type = "unified"` 返回字符串（含 `@@` 头，行号相对输入切片）。
- `svn cat -r BASE -- <WC 路径>` 会应用 `svn:keywords` / `svn:eol-style` 转换，输出与检出的工作文件一致（实测 `$Revision$` 展开、CRLF 均匹配），且始终取 BASE 内容而非工作内容——keyword/eol 文件不会产生假标记。
- CRLF：`svn cat` 输出含 `\r\n`；Neovim 对 `fileformat=dos` 的 buffer 行不带 `\r`。两侧比较前统一去 `\r`。

## 用户可见行为

### 标记模型

| 类型 | 触发条件 | 默认字形 | 高亮（default link） |
|---|---|---|---|
| add | 纯新增块 `count_a == 0` | `│` | `SvnSignAdd → Added` |
| change | 替换块，两边都有行且 `count_a <= count_b` | `│` | `SvnSignChange → Changed` |
| delete | 纯删除块 `count_b == 0`，标在删除位置之后的一行 | `~` | `SvnSignDelete → Removed` |
| topdelete | 纯删除块且 `start_b == 0`（文件头部删除） | `~` | `SvnSignTopDelete → Removed` |
| changedelete | 替换块且 `count_a > count_b`（删多于增） | `~` | `SvnSignChangeDelete → Removed` |

放置规则（B 侧为当前 buffer，行号 1-based）：

- add：`start_b .. start_b + count_b - 1` 的每一行。
- change / changedelete：同样的新行区间，每一行。
- delete：`line = min(start_b + 1, line_count)`（删除块后一行；EOF 删除落到最后一行）。
- topdelete：第 1 行。
- 同一行只保留一个标记（hunk 互不重叠，天然满足）。
- 实现：extmark（`sign_text` + `sign_hl_group` + `priority`），namespace `svn-signs`；不注册全局 sign 定义。

### 颜色层

- sign：`SvnSignAdd/Change/Delete/TopDelete/ChangeDelete`，链接见上表。
- numhl（行号）：`SvnSignAddNr / SvnSignChangeNr / SvnSignDeleteNr`，extmark `number_hl_group`，默认链接与 sign 同源。
- linehl（整行背景）：`SvnSignAddLn / SvnSignChangeLn / SvnSignDeleteLn`，extmark `line_hl_group`，分别链接 `DiffAdd / DiffChange / DiffDelete`。
- 补充别名组：`SvnSignTopDeleteNr/Ln`、`SvnSignChangeDeleteNr/Ln` 与对应 delete 组同链接。
- 三层各自独立开关，`signs.numhl` / `signs.linehl` 默认 `false`；`signs` 默认 `true`。
- 全部组可被 `setup({ highlights = {...} })` 覆盖；`ColorScheme` 事件时重新挂 default link。

### 刷新时机

- attach 后：异步取 BASE → 计算 → 渲染。
- 打字：`nvim_buf_attach` `on_lines` → 防抖 `signs.delay_ms`（150ms）→ 用缓存 BASE 重算（零子进程）。
- BASE 重取：
  - `FocusGained`：仅对有显示窗口的已 attach buffer，防抖 300ms。
  - 插件写操作成功后：`actions.lua` 在 add / rm / revert / commit / update / merge / resolve 成功路径调用 `signs.invalidate(...)`；目标 buffer 可见则立即重取，否则置 stale、下次 `BufEnter` 重取。
  - `:SvnSignsRefresh` 手动。
- `BufWritePost`：只重算标记，不重取 BASE（BASE 不因保存而变）。
- `on_reload`（`:e` 等）：重取 BASE。
- 跳过（静默）：`svn cat` 失败（未纳管/非版本化）、含 NUL（二进制）、按 buffer `fileencoding` 解码失败、行数 > `signs.max_file_length`（默认 40000，base 或 buffer 任一超限）。

### 键位与命令（插件不安装文件 buffer 键位）

插件**不在用户文件 buffer 安装任何键位**（TUI 视图自己的 buffer-local 键保留）。以下仅为**建议映射**，由用户配置实现：

| 建议键 | 动作 | `<Plug>` |
|---|---|---|
| `]c` / `[c` | 下一个 / 上一个 hunk，支持 count、首尾环绕；无 hunk 时通知 `No hunks` | `<Plug>(svn-hunk-next)` / `<Plug>(svn-hunk-prev)` |
| `<leader>gp` | 浮动预览当前 hunk；光标不在 hunk 上通知 `No hunk at cursor` | `<Plug>(svn-hunk-preview)` |
| `<leader>gr` | 还原当前 hunk（buffer 编辑，单 undo 步） | `<Plug>(svn-hunk-reset)` |
| `<leader>gR` | 整个 buffer 回到 BASE（buffer 编辑，单 undo 步） | `<Plug>(svn-buffer-reset)` |

公开 API：`require("svn").nav_hunk(dir, count)`、`preview_hunk(buf)`、`reset_hunk(buf)`、`reset_buffer(buf)`、`toggle_signs(buf)`；`signs.lua` 的 `nav_hunk/preview_hunk/reset_hunk/reset_buffer/set_layer` 也可直接调用。

命令：

| 命令 | 动作 |
|---|---|
| `:SvnSigns [on\|off\|toggle]` | signs 层开关（默认 toggle） |
| `:SvnSigns numhl [on\|off]` / `:SvnSigns linehl [on\|off]` | 对应层开关（默认 toggle） |
| `:SvnSignsRefresh` | 强制重取 BASE 并重绘当前 buffer |

`<Plug>(svn-signs-toggle)` 供映射 signs 开关。

`<leader>h` 已被 Telescope oldfiles 占用，故建议映射不用 gitsigns 默认的 `hp/hr/hR`；`<leader>gp/gr/gR` 当前空闲。

### 还原语义（SVN 无暂存区）

- reset hunk / reset buffer 只编辑 buffer，不跑 `svn revert`、不碰 `.svn` 元数据；一次 `nvim_buf_set_lines` 调用 = 单 undo 步；保存后工作区才真正还原。
- 成功通知：`Hunk reset · u to undo` / `Buffer reset to BASE · save to persist, u to undo`。
- buffer 不可修改 → `vim.notify(WARN)` `Buffer is not modifiable`。
- 真正的「丢弃工作区改动」仍走工作台 `R`（带确认的 `svn revert`），职责不混淆。

### 预览浮窗

- unified diff 文本：`Index:` / `--- BASE` / `+++ working` / `@@ -a,ca +b,cb @@` + hunk 正文。
- hunk 正文用 `vim.diff(base_slice, cur_slice, { result_type = "unified", ctxlen = 0 })` 生成，再把相对行号头替换为真实 `@@` 头。
- `nvim_open_win`：圆角边框（`rounded`）、标题 `SVN hunk · BASE ↔ working`、宽 ≤ 80% 列、高 ≤ 60% 行（均至少 1）。
- scratch buffer：`buftype=nofile`、`filetype=diff`、只读、`bufhidden=wipe`；`q` / `<Esc>` 关闭。

### 配置增量

```lua
require("svn").setup({
  -- 既有键略
  signs = {
    enable = true,
    delay_ms = 150,
    max_file_length = 40000,
    priority = 6,
    numhl = false,
    linehl = false,
    glyphs = {
      add = "│",
      change = "│",
      delete = "~",
      topdelete = "~",
      changedelete = "~",
    },
  },
  keymaps = { ..., workbench = true, log = true, commit = true },
})
```

## 架构

仓库：`~/work/opensvn.nvim`。新增/修改文件：

```
lua/svn/
├── buffer.lua            -- 新增：in_svn_wc()/eligible()（从 blame.lua 提取共用）
├── signs.lua             -- 核心引擎：base 缓存、diff、标记渲染、导航/预览/还原/开关
├── config.lua            -- signs 默认配置
├── init.lua              -- setup 中 install；公开 API
├── actions.lua           -- 写操作成功后 invalidate 钩子
└── ui/
    ├── signs_preview.lua -- hunk 浮动预览窗
    ├── highlights.lua    -- SvnSign* / *Nr / *Ln 组
    └── blame.lua         -- 改用 buffer.lua 的 eligible
plugin/opensvn.lua        -- :SvnSigns / :SvnSignsRefresh / <Plug>
tests/signs_spec.lua      -- 单测 + 临时仓库集成测试
README.md / doc/opensvn.nvim.txt -- Signs 章节、命令/Plug/配置/限制
```

### 模块边界

- `buffer.lua`：纯查询——`M.in_svn_wc(path)`、`M.eligible(buf)`（buftype 为空、磁盘文件、WC 内）。`blame.lua` 删除本地实现改为引用。
- `signs.lua`：唯一持有行标状态（每 buffer 状态表：base、base_state、hunks、marks、开关、timer、代次）。对外 API：
  - `install()` — 安装全局 autocmd（仅 `signs.enable` 为真时）
  - `attach(buf)` / `detach(buf)`
  - `refresh(buf)` — 强制重取 BASE；不可标记时返回原因供命令通知
  - `set_layer(buf, layer, value)` — layer ∈ `signs|numhl|linehl`
  - `nav_hunk(buf, dir, count)`
  - `preview_hunk(buf)` / `reset_hunk(buf)` / `reset_buffer(buf)`
  - `invalidate({ root = path } | { path = abspath })`
  - 纯函数（单测入口）：`decode_base(raw, fenc)`、`signs_from_hunks(hunks, line_count)`、`hunk_edit(hunk, base_lines)`、`preview_text(base_lines, cur_lines, hunk, path)`
- `ui/signs_preview.lua`：只负责浮窗渲染与关闭键，不碰 svn/缓存。
- `ui/highlights.lua`：新增组；`ColorScheme` 重新挂链。
- `actions.lua`：每个成功写操作末尾调用 `signs.invalidate`（root 或 path）。
- `init.lua`：`setup()` 调 `require("svn.signs").install()`；公开 `toggle_signs/preview_hunk/reset_hunk/reset_buffer/nav_hunk` 代理，便于用户自定义映射。
- `plugin/opensvn.lua`：注册 `:SvnSigns`、`:SvnSignsRefresh` 与 6 个 `<Plug>`。

### 每 buffer 状态与并发

```lua
st = {
  buf, generation,          -- 代次号，丢弃过期 svn cat 结果
  base = nil,               -- string[] | nil
  base_state,               -- "idle|loading|ready|unavailable|binary|undecodable|too_large"
  hunks = {}, marks = {},   -- vim.diff indices；行号 → 类型
  show = true, numhl, linehl,
  timer, base_timer,        -- uv 定时器，detach 时 close
  attach_handle,            -- nvim_buf_attach handle
}
```

- 全部异步回调先校验 buffer 有效、代次未过期。
- `BufDelete`/`BufWipeout`/`on_detach`：清 namespace、关定时器、删状态。
- 视图 scratch buffer（`buftype ≠ ""`）不 attach。

### 数据流

```
attach(BufReadPost/BufEnter/BufWinEnter，eligible)
  → svn cat -r BASE -- <abs>（cwd=文件目录，--non-interactive，二进制 stdout）
  → decode_base(raw, fenc)：fenc 非空时按 buffer 的 fileencoding 转 UTF-8；fenc 为空时按原始字节（均去 BOM/CRLF、丢一个尾部空串）
  → 缓存 base
  → vim.diff(join(base), join(buf), { result_type = "indices" })
  → signs_from_hunks → extmark 渲染（sign / number_hl / line_hl）
```

- **BASE 必须与 buffer 的内部表示一致**：Neovim 在 `fileencoding` 非空时已把文件转成 UTF-8，BASE 必须从同一编码转换；`fileencoding` 为空时 buffer 持有原始字节，直接按原始字节比较。**不得用 gb18030/gbk 盲猜**——用与 buffer 不同的编码解码会产生 fenc 无法再编码的字符，还原 hunk 后保存报 `E513: conversion failed`。
- 行列表 join：`table.concat(lines, "\n") .. (#lines > 0 and "\n" or "")`，保证空行/行数不丢。
- buffer 行同样去 `\r` 后参与比较。
- 行尾换行差异（EOF newline）不在标记语义内（行级 diff，与 gitsigns/signify 一致）。

### 纯函数规则

- `signs_from_hunks(hunks, line_count)`：按上文「放置规则」生成 `{ [line] = kind }`；EOF delete clamp；topdelete 特判。
- `hunk_edit(hunk, base_lines)` → `{ start, end, replacement }`（`nvim_buf_set_lines` 的 0-based 参数）：
  - add（`count_a == 0`）：`start = start_b - 1`，`end = start_b - 1 + count_b`，`replacement = {}`。
  - delete（`count_b == 0`）：`start = start_b`，`end = start_b`，`replacement = base[start_a .. start_a + count_a - 1]`。
  - change / changedelete：`start = start_b - 1`，`end = start_b - 1 + count_b`，`replacement = base[start_a .. start_a + count_a - 1]`。
- `preview_text(base, cur, hunk, path)`：拼接头部 + 修正 `@@` 行号头的 unified diff 行列表。
- 光标命中 hunk：add/change/changedelete 用新行区间；delete/topdelete 用标记行，返回首个命中。

### 导航

- 每次渲染缓存排序去重的 `marks` 行号。
- `nav_hunk(dir, count)`：从光标行严格前后找，找不到则环绕到首/尾；执行 `count` 次；无任何 hunk → `vim.notify(INFO) "No hunks"`。
- 光标跳转用 `nvim_win_set_cursor`，并 `normal! zz` 居中。

## 错误处理矩阵

| 场景 | 表现 | 恢复 |
|---|---|---|
| `svn cat` 失败（未纳管/非 WC 文件） | 静默无标记 | 手动 `:SvnSignsRefresh` 时通知原因 |
| 二进制（含 NUL）/ 解码失败 | 静默无标记 | 同上 |
| 超过 `max_file_length` | 静默无标记 | 同上 |
| BASE 加载中 | 暂不画标记，完成后自动补画 | — |
| buffer 销毁 / 代次过期 | 丢弃结果 | — |
| reset 时 buffer 不可修改 | `vim.notify(WARN)` | — |
| 光标不在 hunk | `vim.notify(INFO) No hunk at cursor` | — |
| `signs.enable = false` 时执行 `:SvnSigns` / `:SvnSignsRefresh` | `vim.notify(INFO) SVN signs are disabled` | 打开配置 |

错误不写入错误 buffer：行标是低风险装饰性功能，静默跳过 + 手动刷新可诊断即可。

## 性能

- 每个文件每次刷新 1 次 `svn cat`（attach / 焦点 / 插件写操作 / 手动）；打字与保存零子进程。
- `vim.diff` 为 C 实现；`max_file_length` 护栏；只对可见 buffer 响应 `FocusGained`。
- 每个 attach 的 buffer 只缓存一份 base 行，`BufWipeout` 释放。
- 防抖：`on_lines` 150ms、焦点重取 300ms；同一 buffer 同时最多一个 in-flight `svn cat`（代次丢弃）。

## 测试

**单元（`tests/signs_spec.lua`，纯函数）**

- `signs_from_hunks`：top/middle/EOF 的 add、delete、topdelete；change；changedelete（删多于增）；空 buffer ↔ 非空 base；非空 buffer ↔ 空 base；多 hunk；EOF clamp。
- `hunk_edit`：三种形态的 `{start, end, replacement}` 与 0-based 边界（文件头、EOF、整文件删除、整文件新增）。
- `preview_text`：`@@` 行号头正确；新增/删除/替换正文符号正确；空切片。
- `decode_base(raw, fenc)`：UTF-8、UTF-8 BOM、CRLF、`fenc=cp936/gbk` 的 GBK 字节、`fenc=""` 原始字节、含 NUL、fenc=utf-8 但内容非法 UTF-8、空文件、仅换行。
- join/切分往返：`{""}`、`{"a",""}`、`{"",""}` 等空行边界不丢行。

**集成（临时 svnadmin 仓库，沿用现有 helpers 模式）**

- 版本化文件 buffer attach → 等到 base ready → 修改 buffer → 防抖后出现 add/change 标记。
- 未纳管文件：无标记、`refresh()` 返回原因。
- reset hunk：buffer 内容恢复为 BASE、标记消失、可 undo。
- 插件写操作（revert）成功后 invalidate → BASE 重取、标记清空。
- 带 `svn:eol-style=CRLF` 与 `svn:keywords` 的文件检出后不改动 → 无标记。
- GBK 文件（`fileencodings` 含 gbk）：修改后还原 hunk，`write` 成功且磁盘字节与 BASE 一致（防 E513 回归）。

**手动清单（README 记录）**

- 实时打字、GBK 文件（还原后可保存）、CRLF 文件、超限跳过；signs/numhl/linehl 三层开关；用户配置的 `]c`/`[c` 环绕与 count；预览浮窗；还原可撤销；终端 `svn up` 后聚焦刷新；插件内 update/commit 后刷新；git 仓库中 gitsigns 不受影响。

**运行**

- `make test`（headless，plenary busted）；CI 不变；stylua 检查。

## 文档与集成变更

- **opensvn.nvim**：README 新增 Signs 章节（特性、键位、命令、`<Plug>`、配置、高亮组、限制）；Commands 表补两条；Integration notes 删除「vim-signify 可继续使用」改为「opensvn 负责 SVN 行标，gitsigns 负责 git 仓库」；Limitations 补「无暂存区，reset 是 buffer 编辑」。`doc/opensvn.nvim.txt` 同步；`:SvnHelp` 增加 signs 键位小节。
- **用户配置**（`~/.config/nvim`）：`lua/plugins/vcs.lua` 删除 vim-signify 条目；gitsigns 条目不动；在 opensvn 的 lazy `keys` 中自行映射 `]c`/`[c`/`<leader>gp`/`<leader>gr`/`<leader>gR`（用 `svn.buffer.eligible` 守卫，仅 SVN 文件生效），`gB` 继续映射 `:SvnLineCommit`。插件本身不安装文件 buffer 键位。lazy-lock 不手工编辑（Lazy 同步时自然清理）。

## 验收标准

1. SVN 工作副本内打开已版本化文件：1s 内出现正确标记；打字后约 150ms 内标记跟随更新，过程中无 svn 子进程。
2. 五种标记形态（add/change/delete/topdelete/changedelete）在构造用例下正确、位置正确（含文件头/EOF）。
3. `:SvnSigns numhl/linehl` 开关生效；`ColorScheme` 切换后颜色跟随 colorscheme；插件不在文件 buffer 安装任何键位（可通过用户映射的 `]c`/`[c`/<leader>g* 使用）。
4. 建议映射 `]c`/`[c` 支持 count 与环绕；无 hunk 有通知。
5. `<Plug>(svn-hunk-preview)` 浮窗内容为正确的 unified diff，`q`/`Esc` 关闭。
6. `<Plug>(svn-hunk-reset)` / `<Plug>(svn-buffer-reset)` 还原后标记消失、`u` 可完整撤销、不产生 svn 写操作；GBK 文件还原后可直接保存（无 E513）。
7. 未纳管、二进制、不可解码、超限文件静默无标记；`:SvnSignsRefresh` 能给出原因。
8. 插件内 update/commit/revert 后标记刷新；终端 `svn up` 后切回窗口（FocusGained）刷新。
9. GBK / CRLF / `svn:keywords` / `svn:eol-style` 文件不产生假标记。
10. `make test` 通过；README/vimdoc 完整；git 仓库中 gitsigns 行为不变。

## 风险与缓解

- **`vim.diff` 边界语义**：index 编号为 unified diff 头语义（已实测）；空行/EOF 用 join 末尾补 `\n` 保证行数；单测覆盖空行边界。
- **大文件**：`max_file_length` 跳过；base 内存随打开文件数线性增长，`BufWipeout` 释放。
- **焦点刷新频率**：仅可见 buffer + 300ms 防抖；同一 buffer 代次丢弃并发结果。
- **signcolumn 冲突**：extmark sign priority 6（与 signify 一致），诊断等高优先级 sign 可覆盖；不主动改 `signcolumn`。
- **git+svn 混合仓库**：gitsigns 与 opensvn 各自 buffer-local 映射，后 attach 者生效；README 说明。
