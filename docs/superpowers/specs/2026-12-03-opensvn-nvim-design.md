# opensvn.nvim — Neovim SVN TUI 客户端设计

日期：2026-12-03
状态：已确认（用户授权不再逐段确认；仓库名 opensvn.nvim，模块名 svn）

## 背景

用户日常在 SVN 工作副本里写 C/C++/Lua 代码，已有：

- `lua/config/autocmds.lua` 的 FileWatcher（保存后 rsync，svn 批量操作期间抑制同步）；
- vim-signify 提供 svn 行合并标记；
- `plugin/svn.lua` 里遗留的 `:SvnSetup` 入口（指向已被删除的旧 `lua/svn` 模块）；
- `~/work/opensvn`（Rust + Tauri GUI 客户端）里成熟的 SVN 语义与 SmartSVN UX 经验。

本插件是旧 `lua/svn` 脚手架的重设计：独立仓库、可发布、零运行时依赖，作为日常 SVN 主力 TUI。

## 目标 / 非目标

**目标（六个功能面）**

1. 工作台：变更列表 + 每项 diff 预览 + 勾选提交（含未纳管 add、缺失 rm、局部 revert）。
2. Blame：当前行 / 全文件 virtual text（时间、revision、作者、日志摘要），可跳转该次提交。
3. 日志：当前文件 / 工作副本的提交历史，左侧列表 + 右侧详情（变更文件 + diff），按 revision 或其中单文件反向合并回退。
4. 更新：流式 `svn update`，更新后刷新并暴露新冲突。
5. 冲突：文本冲突用 Neovim 自带 diff（nvimdiff）解决；树冲突最小支持（列出 + 标记解决）。
6. 本地回退：选中变更项 `svn revert`，带具体确认。

**非目标（YAGNI）**

lock/unlock、switch/relocate、cleanup、分支/标签/仓库浏览、revision graph、图片 diff、属性冲突解决、更新到指定 revision、文件级 update、externals 分组展示、lualine 组件、提交作者覆盖、Windows 特化（保持可移植但不做专项验证）。行标 signs 已由 `2026-12-04-opensvn-signs-design.md` 纳入实现，取代 vim-signify。

## 已确认的交互决策

| 主题 | 决策 |
|---|---|
| 存在形态 | 独立仓库 `opensvn.nvim`，模块 `require("svn")`，lazy.nvim dev 挂载，按可发布标准做 |
| 栈 | 零运行时依赖（nvim ≥0.10 + svn CLI；测试用 plenary 仅作 dev 依赖） |
| 主入口 | 统一工作台（neogit/SmartSVN 式），日志与 blame 为独立视图/就地模式，可互相跳转 |
| 工作台布局 | 左右分栏：左列表、右 diff 预览；窄终端自动上下分栏 |
| 日志布局 | 上排：revision 列表（默认 50% 宽） \| 提交详情 + 变更文件；下排：全宽 diff；窄终端退化为「列表 + 合并详情」上下布局 |
| Blame | 默认当前行注解；`:SvnBlame` 循环 关闭 → 当前行 → 全文件；注解行可打开提交详情 |
| 日志回退语义 | 反向合并（`svn merge -c -REV`），结果留在工作区待审查，不自动提交 |
| 冲突范围 | 文本冲突 + 树冲突；解决用 Neovim 原生 diff 布局，不做自绘合并器；属性冲突不做 |
| 更新 | 手动联网：`u` 全工作副本更新到 HEAD（`--accept postpone`）；`U` 手动检查远端计数 |
| 非 UTF-8 | 需要处理：diff 内容 UTF-8 优先，失败回退 GB18030/GBK；无法解码则按二进制提示 |
| 插件命名 | 仓库 `opensvn.nvim`；模块/命令沿用 `svn` |

## UX 原则（ui-ux-pro-max 检索结果在 TUI 的适配）

1. **键盘优先与焦点可见**：所有视图可纯键盘操作；`Tab` 在面板间循环、焦点窗用 winbar 高亮（`WinBar`/`WinBarNC`）；弹窗打开时焦点进入、`Esc` 关闭、关闭后焦点回到原面板；列表启用 `cursorline`。
2. **加载反馈**：网络/写操作立即在 winbar 或输出区显示进行中；超过 ~150ms 才显示加载态，避免闪烁；操作期间设置 busy 锁，重复触发给出通知而不是静默或双执行（提交/更新不可重入）。
3. **破坏性操作确认**：revert、反向合并、放弃未提交 message 使用**具体**确认（列出目标文件/修订号，按钮用动作名，不用笼统的 “Are you sure?”）；可逆动作（add、schedule delete）不弹确认，改为成功通知 + 提示可用 `R` 撤销。
4. **成功反馈**：提交成功提示 revision 与文件数；更新成功提示新 revision；冲突解决提示剩余冲突数。
5. **错误可恢复**：错误永不在定时 toast 中自动消失。短错误 `vim.notify(ERROR)` + 可关闭的错误 buffer（含命令、退出码、stderr、下一步建议）；对混合版本、out-of-date、认证、网络、二进制等常见错误给出明确恢复动作。
6. **空状态有指引**：工作副本干净、无日志、无 diff、无冲突时显示说明与下一步快捷键。
7. **批量操作**：`<Space>` 多选、`S` 全选/`gS` 清空；操作栏显示选中计数；提交、还原都支持批量。
8. **不依赖颜色/字形**：状态同时用字母（M/A/D/R/C/?/!/~）和颜色表达；不使用 emoji；图形符号仅用常见几何字形（▸/▾），可配置为 ASCII。
9. **主题一致性**：高亮默认链接标准组（`Added/Changed/Removed/DiagnosticError/Comment/Title/DiffAdd…`），禁止硬编码十六进制色；明暗主题由用户 colorscheme 决定。
10. **响应式**：列表路径中段截断；日志摘要截断、详情完整；宽度阈值下切换上下/合并布局；不出现水平溢出的列表。
11. **一致性**：各视图统一 `q` 关闭、`Tab` 换焦点、`?` 帮助、`r` 刷新（日志为重新拉取当前页）；`R` 在各视图均为“撤销/回退”语义；winbar 右侧固定显示 `? help`。
12. **性能即体验**：所有 svn 调用异步；光标移动触发的 blame/diff 预览防抖 150–250ms；过期请求用代次号丢弃；日志分页。

## 信息架构与交互

### 通用约定

- 主视图各自在独立 tab 打开，复用已有 tab，不破坏用户当前布局；`q` 关闭 tab 并把焦点还给进入前的 tab。
- 每个窗口设置 winbar：左侧标题（视图名 · 作用域 · 状态/revision），右侧 `? help`；操作中显示 `loading…`。winbar 自动用 `WinBar`/`WinBarNC` 区分焦点。
- `?` 打开当前视图帮助浮窗（键位表 + 术语），`q`/`Esc` 关闭。
- 全局命令与 `<Plug>` 映射；**不在用户文件 buffer 内置任何键位**（TUI 视图自身的键除外），README 给出建议映射。

### 1. 工作台（`:Svn` / `:SvnStatus`）

布局（宽 ≥ 100 列）：左列表（默认 36 列，可配置），右 diff 预览。窄终端：上下分栏（列表上、diff 下）。聚焦左列表。

列表内容：

- 头部状态行位于列表顶部（buffer 首行）：`WC <name>  r<base>  ↑<remote>`（`↑N` 仅手动检查远端后显示，含检查时间）。
- 分区（有内容才显示，固定顺序）：`Conflicts`、`Modified`、`Added`、`Deleted`、`Replaced`、`Missing`、`Unversioned`。分区标题支持折叠（`za`/`zc`/`zo`/`zM`/`zR`），折叠状态在刷新后保持；`<Tab>` 仅用于面板焦点切换。
- 每行：`[x] M  path/to/file  badges`；`[x]/[ ]` 为提交选择；conflicted/tree 行显示 `[-]`（不可选，按 `<Space>` 提示先解决冲突）。badges 显示 `P`（属性变更）、`tree`（树冲突）、`L`（锁定）等。
- 状态字母：`M` modified、`A` added、`D` deleted、`R` replaced、`C` conflicted、`?` unversioned、`!` missing、`~` obstructed。
- 冲突产物过滤：对每个 conflicted 文件，过滤对应的 `path.mine`、`path.r<digits>`、`path.prej` 未纳管条目。

按键（buffer-local）：

| 键 | 动作 |
|---|---|
| `<Space>` | 切换选中并下移（冲突行提示先解决） |
| `S` / `gS` | 全选 / 清空 |
| `<CR>` | 打开文件（冲突行打开合并 tab；目录切换展开） |
| `d` / `Tab` | 跳转/切换 diff 预览（窄布局上下切换焦点） |
| `r` | 刷新本地状态（异步，保留选择与折叠） |
| `U` | 检查远端（`svn status -u --xml`），头部显示 `↑N` + 时间 |
| `u` | 更新（见 §5） |
| `c` | 提交选中项（见 §2） |
| `a` | `svn add` 选中未纳管项（目录递归 add 需确认） |
| `x` | 对选中缺失项执行 `svn rm`（可逆，通知提示可用 `R` 撤销） |
| `R` | 还原选中项（或当前项）的本地改动，具体确认 |
| `L` | 打开日志视图（工作副本作用域） |
| `?` | 帮助 |
| `q` | 关闭 |

diff 预览：

- 版本化条目：`svn diff --depth empty -- <abs path>`（在 WC root 执行）。
- 未纳管文件：本地读取内容，合成 `--- /dev/null` / `+++ path` / 全 `+` 的 unified diff；编码按 §编码处理。
- 缺失文件：显示空状态「文件已在本地删除；`R` 还原、`x` 调度删除」。
- 冲突文件：显示当前工作文件带冲突标记的 diff/内容。
- diff buffer 设 `filetype=diff`，复用 colorscheme 的 diff 语法高亮；只读；光标移动/选中变化时防抖刷新，代次号丢弃过期结果；加载中 winbar 显示 `loading…`，保留上一份内容。

刷新与联动：

- `BufWritePost`（工作副本内文件）→ 防抖 300ms 自动刷新状态与当前 diff（可配置 `status.refresh_on_write`）。
- 工作台打开时若发生 update/merge/commit/revert/resolve，操作完成后刷新。

空状态：`Working copy clean · r<base>`，提示 `u 更新 / L 日志 / ? 帮助`。

### 2. 提交流程

触发：工作台 `c`。

1. 计算选中项：
   - 无选中 → 通知 `Select files to commit (Space)`。
   - 含 conflicted/tree → 阻止并提示先解决冲突。
   - 含 missing → 阻止并提示用 `x` 调度删除。
   - 含 unversioned 文件 → 弹确认：`Add N unversioned files and commit?`（选项：`Add & Continue` / `Cancel`；列表前 3 个文件名）。确认后先 `svn add --depth empty`，刷新 entry 状态；目录类未纳管不自动 add（提示先 `a`）。
2. 打开提交 tab（复用）：上方只读 manifest（待提交文件 + 状态 + 计数），下方可编辑 message（`filetype=svncommit`，`spell` 关闭、`wrap` 开启、`linebreak`）。message 为空时显示 placeholder 虚拟文本：`Write commit message · <C-s> commit · q cancel · gh history`。
3. 按键（两个 pane 均可用）：`<C-s>` 提交；`q` 取消（message 非空时具体确认「放弃提交信息并关闭」）；`gh` 选择最近成功提交信息（本机缓存，`stdpath("state")/opensvn.nvim/messages.json`，最多 50 条，去重）；`?` 帮助。
4. 提交执行：`svn commit --depth empty --targets <tmpfile> -F <msgfile> --encoding UTF-8 --non-interactive`（cwd=WC root；路径逐行写入 targets 临时文件）。busy 锁 + winbar `committing…`；防重复提交。message 为空 → 通知 `Commit message is required`，焦点回到 message。
5. 成功：通过 `svn info --xml -- <任一仍存在的已提交路径>` 取新 revision（失败则省略 revision）；写入 message 历史；通知 `Committed r<N> (M files)`；关闭提交 tab，回到工作台刷新。失败：保留提交 tab 与 message，打开错误 buffer；已知错误给出动作提示（out-of-date → `u` 后重试；认证失败 → 终端登录一次；hook 拒绝 → 展示 hook 输出）。
6. 取消/关闭提交流程不产生任何 svn 写操作。

### 3. 日志与回退（`:SvnLog`）

入口：工作台 `L`（当前工作副本/外链根作用域）；文件 buffer 中 `:SvnLog`（当前文件作用域）；`:SvnLogDir` / `:SvnLog --dir`（当前文件所在目录或显式目录作用域）；`:SvnLog --repo`（工作副本/外链根作用域）；blame 注解行跳转（单修订定位模式）。外链（svn:externals）目录在 SVN 中是独立工作副本（`svn info` 的 `wcroot-abspath` 即外链目录），从外链内打开即使用外链自己的 URL 与历史。

数据：

- 作用域切换：`t`（path ↔ WC）。path 作用域 target 为所选文件/目录的 URL（目录可位于外链工作副本内）；WC 作用域 target 为当前会话的 WC root URL（外链内即外链根）。**始终用 URL 查询**，避免混合版本工作副本下基于 WC 路径的 log 为空。
- 目录升降与跨工作副本切换：`u` 打开当前 path（文件则取其目录）或 WC root 的父目录日志；若父目录仍在同一 session root 内则原地换 target，若父目录属于另一个工作副本（如 `project/script` 嵌套 checkout），`svn info` 向上发现新 WC 并切换到其目录日志；无父 WC 时提示。`S` 用 `vim.ui.input` 输入任意路径（文件/目录），发现对应 WC 后打开其日志，用于返回子 checkout 或跳到任意目录。
- 首屏 `svn log --xml -v -l <page_size> -- <URL>`；加载更早：`svn log --xml -v -l <page_size> -r <last_rev-1>:1 -- <URL>`。默认 `page_size=100`。列表滚到底自动加载（可配置 `log.auto_load=true`），也可 `l` 手动加载；重复请求防护；到底显示「已到最早」。
- 单修订模式（blame 跳转）：`-r REV:1 -l page_size`，光标定位 REV，仍可加载更早。
- 搜索（`/`）：服务端 `svn log --xml -v --search <glob> -r <top>:<bottom> -- <URL>`，从 HEAD（或 pinned revision）按 revision 窗口搜索；窗口大小 `log.search_page_size`（默认 500），**不用 `-l`**（`-l` 与 `--search` 组合时限制的是被搜索的修订数，而不是结果数，会跳过匹配）。SVN 搜索匹配作者、日期、日志全文与变更路径，glob 语法（`? * [abc]`）、大小写不敏感。首个窗口无结果时自动继续最多 `log.search_max_windows` 个窗口（默认 5）；`l` 继续向更早历史搜索；`c` 清除搜索并恢复普通分页；`r` 保留查询重新搜索；切换作用域保留查询。列表/详情/diff 使用 `Search` 高亮查询（glob 转 Vim pattern）；winbar 显示 `search:<q> · N matches`；无结果时显示已搜索范围与 `l / c` 提示。

布局（宽 ≥ 120）：上排为 revision 列表（宽度比例 `ui.log_list_ratio`，默认 0.5）与提交详情/变更文件（message 完整 + 作者/日期 + 变更文件列表）左右并排；下排为全宽 diff（列表与详情的下方）。窄终端（<120 列）：列表在上，下方为「合并详情」（message、文件列表、diff 拼接为单 buffer）。`Tab` 在列表/详情/文件列表/diff 间循环。

列表行：`r<rev>  <author>  <date>  <message 首行截断>`；选中行高亮；winbar 显示作用域与已加载范围。

diff：`svn diff -c <REV> -- <changed-file-URL>@<REV>`（URL 由 `<repository><root>` + 变更路径拼接；对添加/删除文件同样有效）。首次选中提交时默认选中第一个变更文件；diff 结果缓存（rev+path），代次号防串。

按键：

| 键 | 动作 |
|---|---|
| `j/k` | 在当前面板内导航；列表移动时右侧详情/文件列表/diff 防抖联动 |
| `t` | 切换 path ↔ WC 作用域（文件或目录路径；重新拉取，保留搜索） |
| `u` | 打开父目录日志；父目录属于另一个工作副本时（嵌套 checkout）自动发现并切换 |
| `S` | 输入文件/目录路径，打开该路径的日志（可跨工作副本） |
| `/` | 搜索历史（glob；匹配作者/日期/日志全文/变更路径） |
| `c` | 清除搜索并恢复普通分页 |
| `l` | 搜索更早历史 / 加载更早 |
| `R` | 将**整个 revision** 反向合并到工作副本（确认：`Reverse-merge r<rev> (<n> files) by <author>?`） |
| `gf` | 将**该 revision 内选中文件**的改动反向合并到本地文件（确认含文件名） |
| `y` | 复制 revision 号 |
| `?` / `q` | 帮助 / 关闭 |

反向合并执行：

- 整修订：`svn merge -c -<REV> --accept postpone <WC-root URL>@<REV> <WC root>`。
- 单文件：`svn merge -c -<REV> --accept postpone <file URL>@<REV> <local file>`。
- 输出复用操作输出视图（流式）。成功通知 `Reverse-merged r<REV> into working copy · review with :Svn`；若产生冲突，通知冲突数并打开/刷新工作台冲突区；工作台若已打开则后台刷新。
- 失败处理：`E195020`（mixed-revision）→ `Working copy is mixed-revision. Run update (u) first.`；网络/认证 → 错误 buffer + 恢复建议；不自动重试。
- 语义：只产生本地修改，不自动提交；随后可用工作台 diff 审查、提交或 `R` 还原。

### 4. Blame（`:SvnBlame`）

- `:SvnBlame` 在当前 buffer 循环：off → current-line → full-file → off；通知 `Blame: current line / whole file / off`。另外提供 `<Plug>(svn-blame-cycle)`。
- **行提交跳转**：`:SvnLineCommit`（映射 `<Plug>(svn-line-commit)`）在任意 SVN 文件 buffer（工作副本内、普通文件）中可用，即使 blame 注解关闭：按需执行该文件的 `svn blame --xml` 取当前行 revision 并打开日志单修订视图；注解开启时使用缓存。插件不安装 `gB` 等文件 buffer 键位，由用户配置映射。
- **全局模式**：blame 模式是全局的；启用后进入任意位于 SVN 工作副本中的文件 buffer（`buftype` 为空、磁盘文件、向上能找到 `.svn`）会自动应用当前模式（当前行或全文件）；非工作副本/特殊 buffer 静默跳过。自动应用失败（如文件未纳管）不打扰用户，显式触发时给出错误。
- 数据：对当前文件执行一次 `svn blame --xml -- <file>`（cwd=WC root），整文件结果缓存；当前行/全文件共用缓存。缓存失效：`BufWritePost`、外部 update/merge/revert/resolve 后；缓存键为 buffer + base revision/mtime。
- 注解格式（可配置字段顺序，默认）：`author · YYYY-MM-DD · r<rev> · <log 摘要>`。日志摘要需补取：收集注解中唯一 revision，`svn log --xml -r <r1> -r <r2> ... -- <file URL>` 批量获取（多 `-r` 已实测可行，结果按 revision 去重）；摘要取 message 首行、去空白、截断（`blame.excerpt_chars=48`）；日志尚未到达时先显示前三段，摘要异步补齐。
- 未提交行（blame XML 中 `<entry>` 无 `<commit>`）：显示 `Uncommitted · local change`，样式 `SvnBlameLocal`（链接 `DiagnosticInfo`/`Comment`）；行提交跳转提示 `No revision for uncommitted line`。
- 渲染：`virt_text_pos=eol`，总宽度 ≤ `blame.max_width`（默认 60，窄窗按可用宽度收缩）；当前行模式只对光标行设 extmark，`CursorMoved/InsertLeave` 防抖 150ms；全文件模式每行一个 extmark（大文件异步渲染，先显示当前行状态再补齐）。加载超过 150ms 才显示 `blame loading…`。
- 跳转：`:SvnLineCommit` 在注解读取成功行打开日志视图（文件作用域、单修订定位），焦点进入日志；未提交行给出通知。

### 5. 更新与远端检查

- `u`（工作台）：busy 锁；底部操作输出 split（高 10，`filetype=svnupdate`）流式展示 `svn update --accept postpone --non-interactive` 输出；winbar `updating…`。完成：
  - 无冲突：通知 `Updated r<N>`（从输出/revision 获取；获取不到则 `Update finished`）；`update.keep_output=false` 时延迟 1.5s 自动关闭输出 split（用户可先按 `q` 关闭）；刷新工作台；`vim.cmd("checktime")`。
  - 有冲突/C：保留输出 split，高亮冲突行，通知 `Update produced N conflicts · resolve in the workbench`，工作台冲突区展开并把光标移到第一条冲突。
  - 失败：保留输出，错误 buffer；`E195020`、网络、认证给出恢复建议。
- `U`（工作台）：`svn status -u --xml`；头部显示 `↑N` 与检查时间；通知 `N remote changes (r<against>)` 或 `Up to date`；失败时通知错误并可看错误 buffer。
- 不提供更新到指定 revision、文件级更新（非目标）。

### 6. 冲突解决

- 检测：status XML `wc-status item="conflicted"`（文本冲突）或 `tree-conflicted="true"`（树冲突；item 可能是 added/copied 等）。冲突产物 `path.mine`、`path.r<digits>` 从 Unversioned 列表中过滤。
- 冲突区行：`C path (text)` / `C path (tree)`；`[-]` 不可提交。
- 文本冲突 `<CR>`：打开合并 tab：
  - 顶部三栏：`.mine`（LOCAL）| `.rOLD`（BASE）| `.rNEW`（REMOTE），三窗 `diffthis`（Neovim 原生三方 diff，滚动联动）。
  - 底部通栏：工作副本文件（含冲突标记，可编辑）；高亮 `<<<<<<<`/`=======`/`>>>>>>>` 标记行；提供 `[x`/`]x` 跳到上一/下一冲突标记。
  - 按键：`<C-s>` 保存（不解决）；`s` 保存并 `svn resolve --accept=working <file>`，关闭合并 tab、刷新工作台并通知剩余冲突数；`1`/`2`/`3` 快速接受 mine-full / base / theirs-full（具体确认，直接 resolve 并关闭）；`q` 关闭（有未保存修改时确认）。
  - 若产物文件缺失（二进制冲突/仅树冲突）：不开合并 tab，通知并提供 `s`（accept working）与打开文件。
- 树冲突 `<CR>`：打开文件（若存在）或展示说明；`s` 具体确认后 `svn resolve --accept=working <path>`；不提供自动 merge。
- 属性冲突不在范围（若 svn 报属性冲突，错误提示用命令行处理）。
- 解决后工作台刷新；全部解决时通知 `All conflicts resolved`。

### 7. 本地还原 / add / 删除

- `R` 还原：目标为选中项（无选中则当前项），过滤不可还原项（unversioned 无本地版本化改动可 revert；目录仅按条目 depth empty 处理）；具体确认列出文件（≤5 全列，否则数量 + 前 3）。执行 `svn revert --depth empty -- <paths...>`（或多路径 `--targets`）。成功通知 `Reverted N files`；刷新并清空被还原项的选择；added 文件被 revert 后变为 unversioned 的行为在通知中说明（`kept on disk as unversioned`）。
- `a` add：选中 unversioned 文件执行 `svn add --depth empty`；目录递归 add 前确认（`svn add <dir>`）；成功通知。可逆，不弹常规确认（目录除外）。
- `x` 删除：选中 missing 项执行 `svn rm -- <path>`；成功通知 `Scheduled delete`（可 `R` 撤销）。
- 所有写操作遵守 busy 锁；失败进错误 buffer。

## 架构

仓库：`~/work/opensvn.nvim`（GitHub: opensvn.nvim）。零运行时依赖，Neovim ≥ 0.10，svn CLI ≥ 1.8（`--xml`、tree conflict、多次 `-r`、`--accept`）。

```
opensvn.nvim/
├── plugin/opensvn.lua          -- 命令注册（懒加载 require）
├── lua/svn/
│   ├── init.lua                -- setup()/公开 API
│   ├── config.lua              -- 默认配置 + 合并/校验
│   ├── health.lua              -- :checkhealth svn
│   ├── cli.lua                 -- vim.system 异步封装（二进制输出、流式、busy、取消）
│   ├── xml.lua                 -- 极简 XML DOM 解析（元素/属性/文本/实体）
│   ├── encoding.lua            -- UTF-8 校验、GB18030/GBK 回退、二进制检测
│   ├── diff.lua                -- unified diff 解析（文件/块/行）+ 渲染
│   ├── session.lua             -- WC 发现、状态缓存、代次、操作锁、刷新编排
│   ├── actions.lua             -- add/rm/revert/commit/update/merge_rev/merge_file/resolve
│   ├── messages.lua            -- 提交信息历史
│   ├── model/
│   │   ├── info.lua            -- svn info XML → WC/URL/root/revision
│   │   ├── status.lua          -- status XML → entries + remote
│   │   ├── log.lua             -- log XML → revisions/paths
│   │   └── blame.lua           -- blame XML → per-line commit/local
│   └── ui/
│       ├── layout.lua          -- tab/pane 管理、宽窄布局、焦点循环
│       ├── render.lua          -- buffer 渲染原语（只读缓冲、extmark、winbar）
│       ├── highlights.lua      -- 高亮组（全部 default link）
│       ├── dialog.lua          -- 确认/选择（vim.ui.select 包装 + 具体 label）
│       ├── help.lua            -- 视图帮助浮窗
│       ├── output.lua          -- 流式操作输出 split（update/merge）
│       ├── workbench.lua       -- 工作台 + 选择/预览/操作
│       ├── commit.lua          -- 提交 tab（manifest + message）
│       ├── log.lua             -- 日志视图（列表/详情/文件/diff）
│       ├── revision.lua        -- 单修订详情（blame 跳转复用 log 视图）
│       ├── blame.lua           -- 当前行/全文件注解
│       ├── conflict.lua        -- 冲突列表 + nvimdiff 合并 tab
│       └── error.lua           -- 持久错误 buffer
├── ftplugin/svncommit.lua      -- wrap/spell 等
├── syntax/svncommit.vim        -- 简单语法（可选）
├── doc/opensvn.nvim.txt        -- vimdoc
├── README.md
├── LICENSE (MIT)
├── Makefile                    -- test/lint
├── stylua.toml                 -- Tabs、双引号（与用户 config 一致）
├── tests/
│   ├── minimal_init.lua
│   ├── *_spec.lua              -- 纯函数单测
│   ├── fixtures/*.xml
│   └── integration_spec.lua    -- svnadmin 临时仓库 E2E
└── .github/workflows/test.yml
```

### 数据流

`命令/按键 → session（busy 检查） → cli.async（svn --non-interactive，cwd=WC root，二进制输出） → 解析（xml/model 纯函数） → 更新 session 缓存 → 触发视图渲染`。异步结果携带代次号；视图销毁/新一代请求后丢弃旧的。所有写操作经 `session.run_mutation()` 串行并设置 busy。

### 关键数据模型

- `WCInfo`: `root, url, repo_root, revision, wcroot_abspath`。
- `StatusEntry`: `path(rel), abspath, item, props, tree_conflicted, copied, lock, remote, commit{rev,author,date}`；派生 `letter, selectable, is_conflict, is_artifact`。
- `LogEntry`: `revision, author, date, message, paths[{action, kind, path(repo-rel), copyfrom}]`。
- `BlameLine`: `lineno, revision?, author?, date?, local`。
- `DiffFile`: `path, header_lines, hunks[{header, lines[{kind="ctx|add|del", text}]}]`。

### CLI 契约（重要实证结论）

- **不覆盖 locale**：`LC_ALL=C` 会破坏非 ASCII 路径（实测 `E000022 Can't convert string`）；`LC_MESSAGES=C` 在 macOS 上也不能保证英文输出。因此继承用户环境，只依赖 **XML 结构、退出码** 解析；面向用户的 svn 输出原样展示，插件补充英文恢复建议。
- 所有命令加 `--non-interactive`（避免凭据交互挂死；认证失败给恢复建议）。
- `cwd` 恒为 WC root；路径用 UTF-8 参数数组；多路径写操作用 `--targets` 临时文件。
- `svn log`/`svn diff -c` 一律针对 **URL**（`<repository><root>` + 日志中的仓库相对路径）并加 `@REV`；WC 路径在混合版本工作副本下会得到空日志（实测）。
- 提交：`svn commit --depth empty --targets <tmp> -F <msgfile> --encoding UTF-8`（`-m` 在 C locale 下会破坏中文 message；`-F` + UTF-8 已实测可用）。提交后 revision 通过 `svn info --xml -- <已提交且仍存在的路径>` 的 `<commit revision>` 获取。
- 反向合并：`svn merge -c -<REV> --accept postpone <URL>@<REV> <target>`；整修订 target 为 WC root，单文件为本地文件。混合版本工作副本报 `E195020`，提示先 `u`。
- 冲突解决：`svn resolve --accept=working|mine-full|theirs-full|base -- <path>`（`--accept` 模式默认 depth empty）。
- 远端检查：`svn status -u --xml`；`<entry>` 下出现 `<repos-status item="...">` 即计入远端变更，`<against revision>` 为对比版本。
- 冲突产物：status XML 将 `.mine` / `.r<N>` 列为 unversioned，需按冲突路径过滤。

### 状态与并发

- `Session` 按 WC root 单例；`busy` 互斥（update/commit/merge/revert/resolve/add/rm）；read 请求可并发但带代次。
- `refresh` 合并多次触发（防抖）；操作完成后强制刷新。
- 视图注册表按 `tab` 保存窗口/buffer；关闭时清理并取消未完成回调的渲染。

### 高亮

默认链接（不硬编码颜色）：

- `SvnModified→Changed`, `SvnAdded→Added`, `SvnDeleted→Removed`, `SvnReplaced→Changed`, `SvnConflict→DiagnosticError`, `SvnUnversioned→Comment`, `SvnMissing→DiagnosticWarn`, `SvnHeader→Title`, `SvnRevision→Number`, `SvnAuthor→Identifier`, `SvnDate→Comment`, `SvnSelected→CursorLine`（或粗体路径文本）, `SvnBlame→Comment`, `SvnBlameLocal→DiagnosticInfo`, `SvnDiffAdd→DiffAdd`, `SvnDiffDelete→DiffDelete`, `SvnDiffHunk→DiffText`, `SvnWinBarActive→WinBar`, `SvnWinBarInactive→WinBarNC`。允许 `setup({ highlights = {...} })` 覆盖。状态字母始终与颜色并存。

### 窄终端

- 工作台：`columns < ui.min_split_width(100)` → 上下分栏（列表上 50%，diff 下 50%）；`Tab` 切焦点。
- 日志：`columns < ui.min_log_split_width(120)` → 列表上（40%）+ 合并详情下（60%）：message、文件列表、diff 顺序拼接于一个只读 buffer；`Tab` 在列表与详情间切换。
- 路径/摘要截断按面板宽度动态计算；详情/日志 message 始终可在完整详情中查看。

## 配置默认值

```lua
require("svn").setup({
  cli = { binary = "svn", non_interactive = true },
  ui = { sidebar_width = 36, log_list_ratio = 0.5, min_split_width = 100, min_log_split_width = 120 },
  status = { show_unversioned = true, show_ignored = false, refresh_on_write = true, debounce_ms = 300 },
  log = { page_size = 100, search_page_size = 500, search_max_windows = 5, auto_load = true },
  blame = { delay_ms = 150, max_width = 60, date_format = "%Y-%m-%d", excerpt_chars = 48 },
  encoding = { fallback = { "gb18030", "gbk" }, binary = "placeholder" },
  commit = { message_history_size = 50 },
  update = { accept = "postpone", keep_output = false },
  keymaps = { workbench = true, log = true, commit = true },
  highlights = {},
})
```

## 错误处理矩阵

| 场景 | 表现 | 恢复动作提示 |
|---|---|---|
| 非工作副本 | 通知 + 错误 buffer | `:Svn` 只在 svn 工作副本内可用；从 WC 子目录也可（自动找 root） |
| mixed-revision（E195020 等） | 错误 buffer | 先 `u` 更新后重试 |
| commit out-of-date（E155011/E160028 等） | 提交 tab 保留，错误 buffer | `u` 更新后重试；信息已在缓存，可 `gh` 找回 |
| 冲突未解决 | 工作台阻止提交 | 打开冲突区解决 |
| 认证/网络失败 | 错误 buffer + stderr | 在终端执行一次 svn 登录；检查网络/VPN |
| 文件被锁 | 错误 buffer | 提示 lock 信息与命令行处理 |
| 二进制/编码不可识别 | diff 显示占位 | 终端查看或按二进制处理 |
| svn 进程缺失 | `:checkhealth svn` 提示 | 安装 svn CLI |
| 视图关闭时请求完成 | 静默丢弃 | — |

错误 buffer：`opensvn://error` 风格 scratch（底部 split，高 10），含命令、cwd、退出码、stderr、建议；不自动关闭；`q` 关闭；成功的常规操作不产生错误 buffer。

## 编码策略

- `svn diff` 输出是混合编码：文件头/hunk 头为 UTF-8（可能含本地化文字），内容行可能是 GBK/GB18030。
- 逐行处理：若行是合法 UTF-8 → 原样；否则依次尝试 `iconv(line, enc, "utf-8")`（`gb18030`、`gbk` 可配置）并校验；仍失败或含 NUL → 显示 `[binary or undecodable content]` 占位并通知一次。
- 路径与 XML 文本均为 UTF-8；提交信息以 UTF-8 临时文件 + `--encoding UTF-8` 写入。
- 不设置 `LC_ALL/LANG`（避免破坏非 ASCII 路径）；所有解析以 XML/退出码为准。
- Blame 只需要行号映射与 XML 元数据，不转码文件内容。

## 性能

- 所有 svn 调用异步，UI 永不阻塞；流式输出用于 update/merge。
- 日志分页 + diff (rev,path) 缓存；blame 整文件缓存 + 日志摘要批量获取；diff 预览/光标 blame 防抖；过期请求代次丢弃。
- 状态刷新合并（防抖）；大库只做 `status`（不带 `-u`），远端检查手动。
- 全文件 blame 先渲染当前行，再异步铺满；超宽注解按窗口宽度截断。
- 视图 buffer 复用，避免反复创建/销毁。

## 测试

- **单元（纯函数）**：XML 解析（fixtures：status 各种 item、tree conflict、repos-status；log 含 copyfrom/非 ASCII；blame 含本地行；info），status/log/blame 模型映射，diff 解析，编码回退（UTF-8/GBK/GB18030/二进制），提交 message 历史读写。
- **集成（svnadmin 临时仓库）**：检查 `svnadmin` 可用否则 skip；场景：status 各状态、定向 commit（`--depth empty --targets`）、update、文本冲突生成/解决、树冲突生成/resolve working、反向合并整修订/单文件（含 E195020 前置 update）、GBK 文件 diff 转码、远端计数、中文路径/提交信息往返。
- **UI 手动清单**：三个布局在宽/窄终端；加载/空/错误态；焦点循环与返回；提交双触发防护；冲突三栏 diff 联动；blame 当前行/全文件/未提交行跳转；破坏性确认文案；色彩无关状态可读；theme 明暗下高亮可读。
- 运行：`make test`（headless，plenary busted 仅 dev 依赖）；CI ubuntu-latest 安装 subversion 后执行；stylua 检查。

## 发布与文档

- README：特性、要求、安装（lazy spec + `dir` dev 模式）、命令/键位表、配置、编码与 locale 说明、已知限制。
- `doc/opensvn.nvim.txt` vimdoc + `:checkhealth svn`。
- MIT License；semver；首版 v0.1.0。
- 代码风格：Tabs、双引号、LuaLS 注解；提交按逻辑拆分。

## 与现有 nvim 配置集成

- 仓库放置在 `~/work/opensvn.nvim`，在 `lua/plugins/vcs.lua` 增加：
  ```lua
  {
    dir = vim.fn.expand("~/work/opensvn.nvim"),
    name = "opensvn.nvim",
    config = function() require("svn").setup({}) end,
    keys = {
      { "<leader>sv", "<cmd>Svn<cr>", desc = "SVN workbench" },
      { "<leader>gv", "<cmd>Svn<cr>", desc = "SVN workbench" },
      { "<leader>gl", "<cmd>SvnLog<cr>", desc = "SVN log (file)" },
      { "<leader>gL", "<cmd>SvnLog --repo<cr>", desc = "SVN log (WC/external root)" },
      { "<leader>gD", "<cmd>SvnLogDir<cr>", desc = "SVN log (current directory)" },
      { "<leader>sb", "<cmd>SvnBlame<cr>", desc = "SVN blame cycle" },
      { "<leader>su", "<cmd>SvnUpdate<cr>", desc = "SVN update" },
    },
  }
  ```
  （`<leader>gs` 已被 neogit 占用；`<leader>s` 前缀当前空闲。）
- 删除遗留 `plugin/svn.lua`（其 `:SvnSetup` 被插件自身命令取代）。
- FileWatcher：插件所有 svn 写操作会写 `wc.db`，既有 mtime 抑制逻辑自动生效，无需改动。
- 行标 signs 由插件自身实现（见 `2026-12-04-opensvn-signs-design.md`）；用户配置移除 vim-signify；gitsigns.nvim 继续负责 git 仓库。
- lualine：各视图 scratch buffer 有独立 filetype（`svnworkbench/svnlog/svnlogdetail/svndiff/svncommit/svncommitmanifest/svnupdate/svnerror/svnhelp`）；用户的 lualine 配置将这些 filetype 加入 `disabled_filetypes.winbar`，避免 lualine 覆盖插件 winbar。日志列表首行 header 独立显示搜索/加载状态，不依赖 winbar。

## 验收标准

1. `:Svn` 在工作副本任意子目录打开工作台，正确分区与计数；选中项 diff 正确；空格多选；`c` 打开提交 tab 并只提交选中项（定向 commit 实测通过）。
2. blame 当前行/全文件切换、作者/日期/rev/摘要展示、未提交行处理、`:SvnLineCommit` 跳转单修订详情。
3. 日志 file/WC 切换、分页、详情+文件列表+diff、整修订/单文件反向合并产生正确本地修改（冲突时可见），E195020 有恢复提示。
4. `u` 流式更新、冲突后工作台可见并解决；`U` 远端计数。
5. 文本冲突 nvimdiff 三栏对照 + 可编辑合并结果 + resolve；树冲突列出并可标记解决；冲突产物不污染未纳管列表。
6. `R` 还原选中本地改动，具体确认；`a` add、`x` schedule delete；操作后状态一致。
7. diff 中 GBK 内容正确显示；非 UTF-8 路径与中文提交信息往返正常（不覆盖 locale）。
8. 无运行时依赖；`:checkhealth svn` 通过；单测 + 集成测试在本地与 CI 通过；README/vimdoc 完整。

## 风险与缓解

- **nvim 三方 diff 在四窗布局下的联动**：顶部三窗 diffthis，底部合并结果独立编辑；实测确认后再交付（若三方联动异常，退回两两 diff 标签页方案，保留原生 diff）。
- **本地化输出差异**：不解析人类可读输出；用 XML、退出码、`svn info`。通知中的 svn 原文允许中文。
- **混合版本工作副本**：日志用 URL；合并/更新前给出 update 提示。
- **大文件全量 blame**：缓存 + 异步 + 截断；文档标注超大文件首次较慢。
- **提交路径含换行**：`--targets` 无法表达，检测到换行路径时报错并提示命令行处理（极罕见）。
- **树冲突自动解决有限**：只提供 accept working，符合范围。
