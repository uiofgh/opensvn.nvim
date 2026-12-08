# opensvn.nvim SVN Signs Implementation Plan

> **Post-implementation revisions (2026-12-04):** the plugin no longer installs keymaps in user file buffers (signs `]c`/`[c`/`<leader>g*` and blame `gB` moved to the user config; TUI view keys stay). BASE decoding now uses the buffer's `fileencoding` instead of blind GB18030/GBK fallback, fixing E513 on save after a hunk reset in GBK files.

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Add gitsigns-style SVN line signs to opensvn.nvim: live sign rendering from a cached BASE via `vim.diff`, optional numhl/linehl, hunk navigation, floating preview, and undoable hunk/buffer reset — replacing vim-signify for SVN.

**Architecture:** `lua/svn/signs.lua` caches `svn cat -r BASE` per buffer, recomputes hunks with `vim.diff` on debounced `on_lines`, and renders extmark signs. Pure functions (decode, hunk→sign mapping, reset edits, preview text) are separated for unit tests. `lua/svn/ui/signs_preview.lua` renders the float; `lua/svn/buffer.lua` shares buffer eligibility with blame; `actions.lua` invalidates caches after successful write operations.

**Tech Stack:** Neovim ≥ 0.10 Lua (vim.system via existing `svn.cli`, `vim.diff`, extmarks, uv timers), plenary busted tests, svnadmin temp repositories.

**Spec:** `/Users/cuijieming/.config/nvim/docs/superpowers/specs/2026-12-04-opensvn-signs-design.md`

**Repos:**
- Plugin: `/Users/cuijieming/work/opensvn.nvim` (all Tasks 1–12 except Task 11's user-config half)
- User config: `/Users/cuijieming/.config/nvim` (Task 11: remove vim-signify; update old spec)

---

## File structure

| File | Responsibility |
|---|---|
| `lua/svn/buffer.lua` (new) | `in_svn_wc(path)`, `eligible(buf)` — shared by signs and blame |
| `lua/svn/signs.lua` (new) | Pure helpers + per-buffer engine (cache, diff, render, nav, preview wiring, reset, toggles, autocmds) |
| `lua/svn/ui/signs_preview.lua` (new) | Floating window for a unified hunk diff |
| `lua/svn/config.lua` (modify) | `signs.*` defaults, `keymaps.signs` |
| `lua/svn/ui/highlights.lua` (modify) | `SvnSign*`, `*Nr`, `*Ln` groups + ColorScheme relink |
| `lua/svn/ui/blame.lua` (modify) | Use `svn.buffer` eligibility |
| `lua/svn/init.lua` (modify) | `signs.install()` in setup; public API proxies |
| `lua/svn/actions.lua` (modify) | `signs.invalidate` after successful mutations |
| `plugin/opensvn.lua` (modify) | `:SvnSigns`, `:SvnSignsRefresh`, 6 `<Plug>` maps |
| `tests/buffer_spec.lua` (new) | Eligibility unit tests |
| `tests/signs_spec.lua` (new) | Pure function + integration tests |
| `README.md`, `doc/opensvn.nvim.txt`, `lua/svn/ui/help.lua` (modify) | User docs |

---

### Task 1: Shared buffer eligibility module

**Files:**
- Create: `lua/svn/buffer.lua`
- Modify: `lua/svn/ui/blame.lua` (remove local `in_svn_wc` / `eligible` bodies, around lines 66–93)
- Test: `tests/buffer_spec.lua`

- [ ] **Step 1: Write the failing test**

Create `tests/buffer_spec.lua`:

```lua
local buffer = require "svn.buffer"

describe("svn.buffer", function()
  it("detects working copies and eligible file buffers", function()
    local dir = vim.fn.tempname()
    vim.fn.mkdir(dir .. "/.svn", "p")
    local file = dir .. "/a.txt"
    vim.fn.writefile({ "x" }, file)
    local buf = vim.fn.bufadd(file)
    vim.fn.bufload(buf)
    assert.is_true(buffer.in_svn_wc(file))
    assert.is_true(buffer.eligible(buf))

    local outdir = vim.fn.tempname()
    vim.fn.mkdir(outdir, "p")
    local outfile = outdir .. "/b.txt"
    vim.fn.writefile({ "x" }, outfile)
    local obuf = vim.fn.bufadd(outfile)
    vim.fn.bufload(obuf)
    assert.is_false(buffer.in_svn_wc(outfile))
    assert.is_false(buffer.eligible(obuf))

    local scratch = vim.api.nvim_create_buf(false, true)
    assert.is_false(buffer.eligible(scratch))
    assert.is_false(buffer.eligible(999999))
  end)
end)
```

- [ ] **Step 2: Run test to verify it fails**

```bash
cd ~/work/opensvn.nvim
nvim --headless --noplugin -i NONE -u tests/minimal_init.lua \
  -c "lua require('plenary.busted').run('tests/buffer_spec.lua')" -c "qa!"
```

Expected: failure mentioning `module 'svn.buffer' not found`.

- [ ] **Step 3: Implement `lua/svn/buffer.lua`**

```lua
local M = {}

function M.in_svn_wc(path)
  local dir = vim.fs.dirname(path)
  while dir and dir ~= "" do
    local stat = vim.uv.fs_stat(dir .. "/.svn")
    if stat and stat.type == "directory" then return true end
    local parent = vim.fs.dirname(dir)
    if parent == dir then break end
    dir = parent
  end
  return false
end

function M.eligible(buf)
  if not buf or not vim.api.nvim_buf_is_valid(buf) then return false end
  local name = vim.api.nvim_buf_get_name(buf)
  if name == "" then return false end
  if vim.bo[buf].buftype ~= "" then return false end
  local stat = vim.uv.fs_stat(name)
  if not stat or stat.type ~= "file" then return false end
  return M.in_svn_wc(name)
end

return M
```

- [ ] **Step 4: Point blame at the shared module**

In `lua/svn/ui/blame.lua`, delete the local `in_svn_wc` function and replace the local `eligible` definition with:

```lua
local buffer_util = require "svn.buffer"

function M.eligible(buf)
  return buffer_util.eligible(buf)
end
```

(Add the `require` at the top with the other requires; keep `M.eligible` exported because `tests/blame_spec.lua` calls it.)

- [ ] **Step 5: Run tests to verify they pass**

```bash
cd ~/work/opensvn.nvim
nvim --headless --noplugin -i NONE -u tests/minimal_init.lua \
  -c "lua require('plenary.busted').run('tests/buffer_spec.lua')" -c "qa!"
nvim --headless --noplugin -i NONE -u tests/minimal_init.lua \
  -c "lua require('plenary.busted').run('tests/blame_spec.lua')" -c "qa!"
```

Expected: both files report success.

- [ ] **Step 6: Commit**

```bash
cd ~/work/opensvn.nvim
git add lua/svn/buffer.lua lua/svn/ui/blame.lua tests/buffer_spec.lua
git commit -m "refactor: extract buffer eligibility into svn.buffer"
```

---

### Task 2: Config defaults and highlight groups

**Files:**
- Modify: `lua/svn/config.lua`
- Modify: `lua/svn/ui/highlights.lua`
- Test: `tests/signs_spec.lua` (create file with these two describes)

- [ ] **Step 1: Write the failing tests**

Create `tests/signs_spec.lua` with:

```lua
local config = require "svn.config"
local highlights = require "svn.ui.highlights"

describe("signs config", function()
  it("provides sign defaults", function()
    config.setup()
    local s = config.get().signs
    assert.is_true(s.enable)
    assert.are.equal(150, s.delay_ms)
    assert.are.equal(40000, s.max_file_length)
    assert.are.equal(6, s.priority)
    assert.is_false(s.numhl)
    assert.is_false(s.linehl)
    assert.are.equal("│", s.glyphs.add)
    assert.are.equal("│", s.glyphs.change)
    assert.are.equal("~", s.glyphs.delete)
    assert.are.equal("~", s.glyphs.topdelete)
    assert.are.equal("~", s.glyphs.changedelete)
    assert.is_true(config.get().keymaps.signs)
  end)
end)

describe("signs highlights", function()
  it("defines sign, numhl and linehl groups and relinks on ColorScheme", function()
    highlights.setup()
    for _, name in ipairs {
      "SvnSignAdd",
      "SvnSignChange",
      "SvnSignDelete",
      "SvnSignTopDelete",
      "SvnSignChangeDelete",
      "SvnSignAddNr",
      "SvnSignDeleteNr",
      "SvnSignAddLn",
      "SvnSignDeleteLn",
    } do
      assert.are.equal(1, vim.fn.hlexists(name), name .. " should exist")
    end
    assert.are.equal("Added", vim.api.nvim_get_hl(0, { name = "SvnSignAdd" }).link)
    assert.are.equal("DiffAdd", vim.api.nvim_get_hl(0, { name = "SvnSignAddLn" }).link)

    vim.api.nvim_set_hl(0, "SvnSignAdd", { fg = 0x112233 })
    vim.api.nvim_exec_autocmds("ColorScheme", {})
    assert.are.equal("Added", vim.api.nvim_get_hl(0, { name = "SvnSignAdd" }).link)
  end)
end)
```

- [ ] **Step 2: Run test to verify it fails**

```bash
cd ~/work/opensvn.nvim
nvim --headless --noplugin -i NONE -u tests/minimal_init.lua \
  -c "lua require('plenary.busted').run('tests/signs_spec.lua')" -c "qa!"
```

Expected: failure — `config.get().signs` is nil (indexing error) and `SvnSignAdd` does not exist.

- [ ] **Step 3: Add defaults in `lua/svn/config.lua`**

Inside `M.defaults`, add after the `blame = {...}` line:

```lua
  signs = {
    enable = true,
    delay_ms = 150,
    max_file_length = 40000,
    priority = 6,
    numhl = false,
    linehl = false,
    glyphs = { add = "│", change = "│", delete = "~", topdelete = "~", changedelete = "~" },
  },
```

Change the `keymaps` default line to:

```lua
  keymaps = { workbench = true, log = true, blame = true, commit = true, signs = true },
```

- [ ] **Step 4: Add highlight groups with ColorScheme relink**

In `lua/svn/ui/highlights.lua`, add to the `links` table (after `SvnConflictMarker`):

```lua
  SvnSignAdd = "Added",
  SvnSignChange = "Changed",
  SvnSignDelete = "Removed",
  SvnSignTopDelete = "Removed",
  SvnSignChangeDelete = "Removed",
  SvnSignAddNr = "Added",
  SvnSignChangeNr = "Changed",
  SvnSignDeleteNr = "Removed",
  SvnSignTopDeleteNr = "Removed",
  SvnSignChangeDeleteNr = "Removed",
  SvnSignAddLn = "DiffAdd",
  SvnSignChangeLn = "DiffChange",
  SvnSignDeleteLn = "DiffDelete",
  SvnSignTopDeleteLn = "DiffDelete",
  SvnSignChangeDeleteLn = "DiffDelete",
```

Replace `M.setup` with:

```lua
local function apply(user_highlights)
  for name, target in pairs(links) do
    local override = user_highlights and user_highlights[name]
    if override then
      vim.api.nvim_set_hl(0, name, override)
    else
      vim.api.nvim_set_hl(0, name, { link = target })
    end
  end
end

local augroup = nil

function M.setup(user_highlights)
  apply(user_highlights)
  if augroup then return end
  augroup = vim.api.nvim_create_augroup("svn-highlights", { clear = true })
  vim.api.nvim_create_autocmd("ColorScheme", {
    group = augroup,
    callback = function() apply(user_highlights) end,
  })
end
```

(No `default = true`: the plugin owns these groups, so a ColorScheme or explicit re-apply must be able to restore the links. User overrides go through the `override` branch.)

- [ ] **Step 5: Run test to verify it passes**

```bash
cd ~/work/opensvn.nvim
nvim --headless --noplugin -i NONE -u tests/minimal_init.lua \
  -c "lua require('plenary.busted').run('tests/signs_spec.lua')" -c "qa!"
```

Expected: success.

- [ ] **Step 6: Commit**

```bash
cd ~/work/opensvn.nvim
git add lua/svn/config.lua lua/svn/ui/highlights.lua tests/signs_spec.lua
git commit -m "feat(signs): config defaults and highlight groups"
```

---

### Task 3: Pure core functions (decode, join, hunk mapping, reset edit, preview text)

**Files:**
- Create: `lua/svn/signs.lua`
- Test: `tests/signs_spec.lua` (append)

- [ ] **Step 1: Write the failing tests**

Append to `tests/signs_spec.lua`:

```lua
local signs = require "svn.signs"

describe("svn.signs.join_lines", function()
  it("preserves line counts", function()
    assert.are.equal("", signs.join_lines {})
    assert.are.equal("\n", signs.join_lines { "" })
    assert.are.equal("a\nb\n", signs.join_lines { "a", "b" })
    assert.are.equal("a\n\n", signs.join_lines { "a", "" })
  end)
end)

describe("svn.signs.decode_base", function()
  local fallbacks = { "gb18030", "gbk" }

  it("decodes utf-8 and strips CRLF/BOM", function()
    assert.are.same({ "a", "b" }, signs.decode_base("a\nb\n", fallbacks))
    assert.are.same({ "a", "b" }, signs.decode_base("a\r\nb\r\n", fallbacks))
    assert.are.same({ "x" }, signs.decode_base("\239\187\191x\n", fallbacks))
    assert.are.same({}, signs.decode_base("", fallbacks))
    assert.are.same({ "" }, signs.decode_base("\n", fallbacks))
    assert.are.same({ "a", "" }, signs.decode_base("a\n\n", fallbacks))
  end)

  it("decodes GBK bytes", function()
    local gbk = vim.fn.iconv("测试修改", "utf-8", "gbk")
    assert.are.same({ "测试修改" }, signs.decode_base(gbk .. "\n", fallbacks))
  end)

  it("rejects binary content", function()
    local lines, reason = signs.decode_base("a\0b", fallbacks)
    assert.is_nil(lines)
    assert.are.equal("binary", reason)
  end)
end)

describe("svn.signs.signs_from_hunks", function()
  it("maps add hunks", function()
    assert.are.same({ [2] = "add" }, signs.signs_from_hunks({ { 1, 0, 2, 1 } }, 3))
    assert.are.same({ [3] = "add" }, signs.signs_from_hunks({ { 2, 0, 3, 1 } }, 3))
    assert.are.same({ [1] = "add" }, signs.signs_from_hunks({ { 0, 0, 1, 1 } }, 3))
  end)

  it("maps change and changedelete hunks", function()
    assert.are.same({ [2] = "change" }, signs.signs_from_hunks({ { 2, 1, 2, 1 } }, 3))
    assert.are.same({ [2] = "changedelete" }, signs.signs_from_hunks({ { 2, 2, 2, 1 } }, 3))
  end)

  it("maps delete hunks, clamping at EOF", function()
    assert.are.same({ [2] = "delete" }, signs.signs_from_hunks({ { 2, 1, 1, 0 } }, 3))
    assert.are.same({ [1] = "delete" }, signs.signs_from_hunks({ { 2, 1, 1, 0 } }, 1))
    assert.are.same({ [1] = "topdelete" }, signs.signs_from_hunks({ { 1, 1, 0, 0 } }, 2))
    assert.are.same({ [1] = "topdelete" }, signs.signs_from_hunks({ { 1, 2, 0, 0 } }, 1))
  end)

  it("handles multiple hunks and empty input", function()
    assert.are.same({ [1] = "change", [5] = "add" }, signs.signs_from_hunks({ { 1, 1, 1, 1 }, { 4, 0, 5, 1 } }, 5))
    assert.are.same({}, signs.signs_from_hunks({}, 5))
  end)
end)

describe("svn.signs.hunk_edit", function()
  it("deletes added lines", function()
    assert.are.same(
      { start = 1, end_ = 2, replacement = {} },
      signs.hunk_edit({ 1, 0, 2, 1 }, { "a", "c" })
    )
  end)

  it("inserts deleted base lines", function()
    assert.are.same(
      { start = 1, end_ = 1, replacement = { "b" } },
      signs.hunk_edit({ 2, 1, 1, 0 }, { "a", "b", "c" })
    )
    assert.are.same(
      { start = 0, end_ = 0, replacement = { "a" } },
      signs.hunk_edit({ 1, 1, 0, 0 }, { "a", "b" })
    )
  end)

  it("replaces changed lines with base lines", function()
    assert.are.same(
      { start = 1, end_ = 2, replacement = { "b" } },
      signs.hunk_edit({ 2, 1, 2, 1 }, { "a", "b", "c" })
    )
    assert.are.same(
      { start = 1, end_ = 2, replacement = { "b", "c" } },
      signs.hunk_edit({ 2, 2, 2, 1 }, { "a", "b", "c" })
    )
  end)
end)

describe("svn.signs.preview_text", function()
  it("renders a change hunk with real line numbers", function()
    local lines = signs.preview_text(
      { "a", "b", "c" },
      { "a", "x", "c" },
      { 2, 1, 2, 1 },
      "f.txt"
    )
    assert.are.same({
      "Index: f.txt",
      "--- f.txt\tBASE",
      "+++ f.txt\tworking",
      "@@ -2,1 +2,1 @@",
      "-b",
      "+x",
    }, lines)
  end)

  it("renders an add hunk", function()
    local lines = signs.preview_text(
      { "a", "c" },
      { "a", "b", "c" },
      { 1, 0, 2, 1 },
      "f.txt"
    )
    assert.are.equal("@@ -1,0 +2,1 @@", lines[4])
    assert.are.equal("+b", lines[5])
  end)

  it("renders a delete hunk", function()
    local lines = signs.preview_text(
      { "a", "b", "c" },
      { "a", "c" },
      { 2, 1, 1, 0 },
      "f.txt"
    )
    assert.are.equal("@@ -2,1 +1,0 @@", lines[4])
    assert.are.equal("-b", lines[5])
  end)
end)
```

- [ ] **Step 2: Run test to verify it fails**

```bash
cd ~/work/opensvn.nvim
nvim --headless --noplugin -i NONE -u tests/minimal_init.lua \
  -c "lua require('plenary.busted').run('tests/signs_spec.lua')" -c "qa!"
```

Expected: failure mentioning `module 'svn.signs' not found`.

- [ ] **Step 3: Create `lua/svn/signs.lua` with the pure functions**

```lua
local cli = require "svn.cli"
local config = require "svn.config"
local encoding = require "svn.encoding"
local buffer_util = require "svn.buffer"

local M = {}

local ns = vim.api.nvim_create_namespace "svn-signs"
local states = {}
local installed = false
local FOCUS_REFRESH_MS = 300

local function notify(msg, level)
  vim.notify(msg, level or vim.log.levels.INFO, { title = "opensvn" })
end

---Join normalized lines into the string form expected by vim.diff().
---@param lines string[]
---@return string
function M.join_lines(lines)
  if #lines == 0 then return "" end
  return table.concat(lines, "\n") .. "\n"
end

---Decode raw BASE bytes into UTF-8 lines.
---@param raw string
---@param fallbacks string[]
---@return string[]|nil lines
---@return string|nil reason "binary" | "undecodable"
function M.decode_base(raw, fallbacks)
  if raw:find("\0", 1, true) then return nil, "binary" end
  raw = raw:gsub("^\239\187\191", "") -- UTF-8 BOM
  raw = raw:gsub("\r\n", "\n")
  local parts = vim.split(raw, "\n", { plain = true })
  if #parts > 0 and parts[#parts] == "" then table.remove(parts) end
  local out = {}
  for i, line in ipairs(parts) do
    line = line:gsub("\r$", "")
    if encoding.is_valid_utf8(line) then
      out[i] = line
    else
      local decoded, encname = encoding.decode_line(line, fallbacks)
      if not decoded then return nil, encname == "binary" and "binary" or "undecodable" end
      out[i] = decoded
    end
  end
  return out
end

---Map vim.diff indices hunks onto 1-based buffer lines.
---@param hunks integer[][]
---@param line_count integer
---@return table<integer,string>
function M.signs_from_hunks(hunks, line_count)
  local marks = {}
  for _, h in ipairs(hunks) do
    local start_a, count_a, start_b, count_b = h[1], h[2], h[3], h[4]
    if count_a == 0 then
      for i = 0, count_b - 1 do marks[start_b + i] = "add" end
    elseif count_b == 0 then
      if start_b == 0 then
        marks[1] = "topdelete"
      else
        marks[math.max(1, math.min(start_b + 1, line_count))] = "delete"
      end
    else
      local kind = count_a > count_b and "changedelete" or "change"
      for i = 0, count_b - 1 do marks[start_b + i] = kind end
    end
  end
  return marks
end

---Compute the nvim_buf_set_lines arguments that restore a hunk to BASE.
---@param h integer[]
---@param base_lines string[]
---@return { start: integer, end_: integer, replacement: string[] }
function M.hunk_edit(h, base_lines)
  local start_a, count_a, start_b, count_b = h[1], h[2], h[3], h[4]
  local replacement = {}
  for i = 0, count_a - 1 do replacement[#replacement + 1] = base_lines[start_a + i] end
  if count_a == 0 then
    return { start = start_b - 1, end_ = start_b - 1 + count_b, replacement = {} }
  end
  if count_b == 0 then
    return { start = start_b, end_ = start_b, replacement = replacement }
  end
  return { start = start_b - 1, end_ = start_b - 1 + count_b, replacement = replacement }
end

local function take(lines, start, count)
  local out = {}
  for i = 0, count - 1 do out[#out + 1] = lines[start + i] end
  return out
end

---Render a single hunk as unified-diff lines with real line numbers.
---@param base_lines string[]
---@param cur_lines string[]
---@param h integer[]
---@param path string
---@return string[]
function M.preview_text(base_lines, cur_lines, h, path)
  local start_a, count_a, start_b, count_b = h[1], h[2], h[3], h[4]
  local a = take(base_lines, start_a, count_a)
  local b = take(cur_lines, count_b > 0 and start_b or 1, count_b)
  local body = vim.diff(M.join_lines(a), M.join_lines(b), { result_type = "unified" })
  local lines = vim.split(body, "\n", { plain = true })
  if #lines > 0 and lines[#lines] == "" then table.remove(lines) end
  local header = ("@@ -%d,%d +%d,%d @@"):format(start_a, count_a, start_b, count_b)
  if #lines > 0 and lines[1]:sub(1, 2) == "@@" then
    lines[1] = header
  else
    table.insert(lines, 1, header)
  end
  local out = { "Index: " .. path, "--- " .. path .. "\tBASE", "+++ " .. path .. "\tworking" }
  vim.list_extend(out, lines)
  return out
end

return M
```

Note: in `signs_from_hunks`, `marks[start_b + i]` is correct because `vim.diff` indices use unified-diff header numbering: for a non-empty B side `start_b` is already the 1-based first line; for count 0 there are no iterations.

- [ ] **Step 4: Run test to verify it passes**

```bash
cd ~/work/opensvn.nvim
nvim --headless --noplugin -i NONE -u tests/minimal_init.lua \
  -c "lua require('plenary.busted').run('tests/signs_spec.lua')" -c "qa!"
```

Expected: success.

- [ ] **Step 5: Commit**

```bash
cd ~/work/opensvn.nvim
git add lua/svn/signs.lua tests/signs_spec.lua
git commit -m "feat(signs): pure BASE decoding, hunk mapping, reset and preview text"
```

---

### Task 4: Per-buffer engine (attach, BASE cache, live signs, toggles)

**Files:**
- Modify: `lua/svn/signs.lua` (replace the final `return M` with the engine below, then re-add `return M`)
- Test: `tests/signs_spec.lua` (append integration describes)

- [ ] **Step 1: Write the failing integration tests**

Append to `tests/signs_spec.lua`:

```lua
local helpers = require "tests.helpers"

local function base_repo_file(lines)
  local env = helpers.create_repo()
  vim.fn.writefile(lines, env.wc .. "/f.txt")
  helpers.sh({ "svn", "add", "f.txt" }, { cwd = env.wc })
  helpers.sh({ "svn", "commit", "-q", "-m", "base" }, { cwd = env.wc })
  helpers.sh({ "svn", "update", "-q" }, { cwd = env.wc })
  return env
end

local function attach_file(path)
  local buf = vim.fn.bufadd(path)
  vim.fn.bufload(buf)
  signs.attach(buf)
  assert.is_true(helpers.wait_for(function()
    local st = signs.state(buf)
    return st and st.base_state ~= "loading" and st.base_state ~= "idle"
  end))
  return buf
end

local function ns_marks(buf)
  return vim.api.nvim_buf_get_extmarks(buf, vim.api.nvim_create_namespace "svn-signs", 0, -1, { details = true })
end

describe("svn.signs engine", function()
  if not helpers.has_svn() then
    pending "svn/svnadmin not available"
    return
  end

  local bufs = {}

  after_each(function()
    for _, b in ipairs(bufs) do
      if vim.api.nvim_buf_is_valid(b) then vim.api.nvim_buf_delete(b, { force = true }) end
    end
    bufs = {}
  end)

  it("attaches, loads BASE, and shows no signs for unchanged files", function()
    local env = base_repo_file { "a", "b", "c" }
    local buf = attach_file(env.wc .. "/f.txt")
    table.insert(bufs, buf)
    local st = signs.state(buf)
    assert.are.equal("ready", st.base_state)
    assert.are.same({ "a", "b", "c" }, st.base)
    assert.are.same({}, st.marks)
    assert.are.equal(0, #ns_marks(buf))
  end)

  it("updates signs live after buffer edits", function()
    local env = base_repo_file { "a", "b", "c" }
    local buf = attach_file(env.wc .. "/f.txt")
    table.insert(bufs, buf)

    vim.api.nvim_buf_set_lines(buf, 1, 2, false, { "B" })
    assert.is_true(helpers.wait_for(function()
      local st = signs.state(buf)
      return st and st.marks[2] == "change"
    end))

    local marks = ns_marks(buf)
    assert.are.equal(1, #marks)
    assert.are.equal("│", vim.trim(marks[1][4].sign_text))
    assert.are.equal("SvnSignChange", marks[1][4].sign_hl_group)
  end)

  it("maps added and deleted lines", function()
    local env = base_repo_file { "a", "b", "c" }
    local buf = attach_file(env.wc .. "/f.txt")
    table.insert(bufs, buf)

    vim.api.nvim_buf_set_lines(buf, 3, 3, false, { "d" })
    assert.is_true(helpers.wait_for(function()
      local st = signs.state(buf)
      return st and st.marks[4] == "add"
    end))

    vim.api.nvim_buf_set_lines(buf, 1, 2, false, {})
    assert.is_true(helpers.wait_for(function()
      local st = signs.state(buf)
      return st and st.marks[2] == "delete"
    end))
  end)

  it("skips unversioned files", function()
    local env = helpers.create_repo()
    vim.fn.writefile({ "x" }, env.wc .. "/u.txt")
    local buf = attach_file(env.wc .. "/u.txt")
    table.insert(bufs, buf)
    assert.are.equal("unavailable", signs.state(buf).base_state)
    assert.are.equal(0, #ns_marks(buf))
  end)

  it("skips binary files", function()
    local env = helpers.create_repo()
    vim.fn.writefile({}, env.wc .. "/bin.dat")
    helpers.sh({ "sh", "-c", "printf 'a\\0b' > bin.dat" }, { cwd = env.wc })
    helpers.sh({ "svn", "add", "bin.dat" }, { cwd = env.wc })
    helpers.sh({ "svn", "commit", "-q", "-m", "bin" }, { cwd = env.wc })
    local buf = attach_file(env.wc .. "/bin.dat")
    table.insert(bufs, buf)
    assert.are.equal("binary", signs.state(buf).base_state)
    assert.are.equal(0, #ns_marks(buf))
  end)

  it("does not flag keyword/eol-style files that are unchanged", function()
    local env = helpers.create_repo()
    local path = env.wc .. "/k.txt"
    helpers.sh({ "sh", "-c", "printf 'top\\n$Revision$\\nmid\\n' > k.txt" }, { cwd = env.wc })
    helpers.sh({ "svn", "add", "k.txt" }, { cwd = env.wc })
    helpers.sh({ "svn", "propset", "-q", "svn:keywords", "Revision", "k.txt" }, { cwd = env.wc })
    helpers.sh({ "svn", "propset", "-q", "svn:eol-style", "CRLF", "k.txt" }, { cwd = env.wc })
    helpers.sh({ "svn", "commit", "-q", "-m", "keywords" }, { cwd = env.wc })
    vim.fn.delete(path)
    helpers.sh({ "svn", "update", "-q" }, { cwd = env.wc })
    local buf = attach_file(path)
    table.insert(bufs, buf)
    assert.are.equal("ready", signs.state(buf).base_state)
    assert.are.same({}, signs.state(buf).marks)
    assert.are.equal(0, #ns_marks(buf))
  end)

  it("toggles numhl/linehl and the signs layer", function()
    local env = base_repo_file { "a", "b", "c" }
    local buf = attach_file(env.wc .. "/f.txt")
    table.insert(bufs, buf)
    vim.api.nvim_buf_set_lines(buf, 1, 2, false, { "B" })
    assert.is_true(helpers.wait_for(function()
      local st = signs.state(buf)
      return st and st.marks[2] == "change"
    end))

    signs.set_layer(buf, "numhl", true)
    local marks = ns_marks(buf)
    assert.are.equal("SvnSignChangeNr", marks[1][4].number_hl_group)

    signs.set_layer(buf, "linehl", true)
    marks = ns_marks(buf)
    assert.are.equal("SvnSignChangeLn", marks[1][4].line_hl_group)

    assert.is_false(signs.set_layer(buf, "signs", false))
    assert.are.equal(0, #ns_marks(buf))
    assert.is_true(signs.set_layer(buf, "signs", true))
    assert.is_true(helpers.wait_for(function() return #ns_marks(buf) == 1 end))
  end)
end)
```

- [ ] **Step 2: Run test to verify it fails**

```bash
cd ~/work/opensvn.nvim
nvim --headless --noplugin -i NONE -u tests/minimal_init.lua \
  -c "lua require('plenary.busted').run('tests/signs_spec.lua')" -c "qa!"
```

Expected: failure — `signs.attach` is nil.

- [ ] **Step 3: Implement the engine in `lua/svn/signs.lua`**

Replace the file's trailing `return M` with the following engine code, and end the file with a new `return M`: 

```lua
local KIND_SUFFIX = {
  add = "Add",
  change = "Change",
  delete = "Delete",
  topdelete = "TopDelete",
  changedelete = "ChangeDelete",
}

local function resolve_buf(buf)
  if not buf or buf == 0 then return vim.api.nvim_get_current_buf() end
  return buf
end

local function buffer_lines(buf)
  local lines = vim.api.nvim_buf_get_lines(buf, 0, -1, false)
  for i, l in ipairs(lines) do lines[i] = (l:gsub("\r$", "")) end
  return lines
end

local function state_for(buf)
  local st = states[buf]
  if not st then
    local cfg = config.get().signs
    st = {
      buf = buf,
      generation = 0,
      base = nil,
      base_state = "idle",
      hunks = {},
      marks = {},
      mark_lines = {},
      cur = nil,
      show = cfg.enable,
      numhl = cfg.numhl,
      linehl = cfg.linehl,
      stale = true,
    }
    states[buf] = st
  end
  return st
end

function M.state(buf)
  return states[resolve_buf(buf)]
end

local function render(st)
  if not vim.api.nvim_buf_is_valid(st.buf) then return end
  vim.api.nvim_buf_clear_namespace(st.buf, ns, 0, -1)
  st.mark_lines = {}
  if not st.show or st.base_state ~= "ready" or not st.cur then return end
  local cfg = config.get().signs
  local line_count = vim.api.nvim_buf_line_count(st.buf)
  for line, kind in pairs(st.marks) do
    local suffix = KIND_SUFFIX[kind]
    local hl = "SvnSign" .. suffix
    local opts = {
      sign_text = cfg.glyphs[kind],
      sign_hl_group = hl,
      priority = cfg.priority,
    }
    if st.numhl then opts.number_hl_group = hl .. "Nr" end
    if st.linehl then opts.line_hl_group = hl .. "Ln" end
    local target = math.max(1, math.min(line, line_count))
    pcall(vim.api.nvim_buf_set_extmark, st.buf, ns, target - 1, 0, opts)
    table.insert(st.mark_lines, target)
  end
  table.sort(st.mark_lines)
end

local function recompute(st)
  if not vim.api.nvim_buf_is_valid(st.buf) then return end
  local cfg = config.get().signs
  st.hunks, st.marks, st.cur = {}, {}, nil
  if st.base_state ~= "ready" or not st.base then
    render(st)
    return
  end
  local cur = buffer_lines(st.buf)
  if #cur > cfg.max_file_length or #st.base > cfg.max_file_length then
    render(st)
    return
  end
  local ok, hunks = pcall(vim.diff, M.join_lines(st.base), M.join_lines(cur), { result_type = "indices" })
  st.hunks = ok and hunks or {}
  st.cur = cur
  st.marks = M.signs_from_hunks(st.hunks, #cur)
  render(st)
end

local function debounce(st, field, delay, fn)
  if st[field] then st[field]:stop() end
  if not st[field] then st[field] = vim.uv.new_timer() end
  st[field]:start(delay, 0, vim.schedule_wrap(function()
    if not vim.api.nvim_buf_is_valid(st.buf) then return end
    fn()
  end))
end

local function load_base(st, cb)
  if not vim.api.nvim_buf_is_valid(st.buf) then return end
  local cfg = config.get()
  local function finish(base_state)
    st.base_state = base_state
    st.stale = false
    st.hunks, st.marks = {}, {}
    if base_state ~= "ready" then st.cur = nil end
    render(st)
    if cb then cb(base_state) end
  end
  if vim.api.nvim_buf_line_count(st.buf) > cfg.signs.max_file_length then
    st.base = nil
    finish "too_large"
    return
  end
  local name = vim.api.nvim_buf_get_name(st.buf)
  st.generation = st.generation + 1
  local gen = st.generation
  st.base_state = "loading"
  cli.run({ "cat", "-r", "BASE", "--", name }, {
    cwd = vim.fs.dirname(name),
    on_exit = function(res)
      if gen ~= st.generation or not vim.api.nvim_buf_is_valid(st.buf) then return end
      if res.code ~= 0 then
        st.base = nil
        finish "unavailable"
        return
      end
      local lines, reason = M.decode_base(res.stdout, cfg.encoding.fallback)
      if not lines then
        st.base = nil
        finish(reason or "undecodable")
        return
      end
      st.base = lines
      st.base_state = "ready"
      st.stale = false
      recompute(st)
      if cb then cb "ready" end
    end,
  })
end

function M.attach(buf)
  buf = resolve_buf(buf)
  if not config.get().signs.enable then return end
  if not buffer_util.eligible(buf) then return end
  local st = states[buf]
  if st and st.attach_handle then
    if st.stale then load_base(st) end
    return
  end
  st = state_for(buf)
  st.attach_handle = vim.api.nvim_buf_attach(buf, false, {
    on_lines = function()
      if not st.show or st.base_state ~= "ready" then return end
      debounce(st, "text_timer", config.get().signs.delay_ms, function() recompute(st) end)
    end,
    on_reload = function() load_base(st) end,
    on_detach = function() M.detach(buf) end,
  })
  load_base(st)
end

function M.detach(buf)
  buf = resolve_buf(buf)
  local st = states[buf]
  if not st then return end
  for _, field in ipairs { "text_timer", "base_timer" } do
    if st[field] then
      st[field]:stop()
      st[field]:close()
      st[field] = nil
    end
  end
  st.attach_handle = nil
  if vim.api.nvim_buf_is_valid(buf) then
    vim.api.nvim_buf_clear_namespace(buf, ns, 0, -1)
  end
  states[buf] = nil
end

function M.set_layer(buf, layer, value)
  buf = resolve_buf(buf)
  if not config.get().signs.enable then
    notify("SVN signs are disabled", vim.log.levels.INFO)
    return nil
  end
  local st = states[buf]
  if not st then
    notify("SVN signs are not active in this buffer", vim.log.levels.INFO)
    return nil
  end
  if layer == "signs" then
    st.show = (value == nil) and not st.show or value
    if st.show then
      if st.base_state == "ready" then recompute(st) else render(st) end
    else
      render(st)
    end
    return st.show
  end
  if layer ~= "numhl" and layer ~= "linehl" then return nil end
  st[layer] = (value == nil) and not st[layer] or value
  render(st)
  return st[layer]
end

return M
```

- [ ] **Step 4: Run test to verify it passes**

```bash
cd ~/work/opensvn.nvim
nvim --headless --noplugin -i NONE -u tests/minimal_init.lua \
  -c "lua require('plenary.busted').run('tests/signs_spec.lua')" -c "qa!"
```

Expected: success.

- [ ] **Step 5: Commit**

```bash
cd ~/work/opensvn.nvim
git add lua/svn/signs.lua tests/signs_spec.lua
git commit -m "feat(signs): per-buffer BASE cache, live vim.diff signs and layer toggles"
```

---

### Task 5: Autocmds, refresh, invalidate, FocusGained

**Files:**
- Modify: `lua/svn/signs.lua`
- Test: `tests/signs_spec.lua` (append)

- [ ] **Step 1: Write the failing tests**

Append to `tests/signs_spec.lua`:

```lua
describe("svn.signs lifecycle", function()
  if not helpers.has_svn() then
    pending "svn/svnadmin not available"
    return
  end

  it("refresh() reports why a file cannot show signs", function()
    local env = helpers.create_repo()
    vim.fn.writefile({ "x" }, env.wc .. "/u.txt")
    local buf = vim.fn.bufadd(env.wc .. "/u.txt")
    vim.fn.bufload(buf)
    local reason
    signs.refresh(buf, function(r) reason = r end)
    assert.is_true(helpers.wait_for(function() return reason ~= nil end))
    assert.are.equal("unavailable", reason)
    vim.api.nvim_buf_delete(buf, { force = true })
  end)

  it("invalidate() refetches BASE for matching buffers", function()
    local env = base_repo_file { "a", "b", "c" }
    local buf = attach_file(env.wc .. "/f.txt")
    vim.api.nvim_set_current_buf(buf)
    local before = signs.state(buf).generation
    signs.invalidate { path = env.wc .. "/f.txt" }
    assert.is_true(helpers.wait_for(function()
      local st = signs.state(buf)
      return st and st.generation > before and st.base_state == "ready"
    end))
    vim.api.nvim_buf_delete(buf, { force = true })
  end)

  it("install() attaches eligible buffers and reacts to writes", function()
    local env = base_repo_file { "a", "b", "c" }
    local buf = vim.fn.bufadd(env.wc .. "/f.txt")
    vim.fn.bufload(buf)
    vim.api.nvim_set_current_buf(buf)
    signs.install()
    signs.attach(buf)
    assert.is_true(helpers.wait_for(function()
      local st = signs.state(buf)
      return st and st.base_state == "ready"
    end))
    vim.api.nvim_buf_set_lines(buf, 0, 1, false, { "A" })
    vim.cmd "silent write"
    assert.is_true(helpers.wait_for(function()
      local st = signs.state(buf)
      return st and st.marks[1] == "change"
    end))
    vim.api.nvim_buf_delete(buf, { force = true })
  end)
end)
```

- [ ] **Step 2: Run test to verify it fails**

```bash
cd ~/work/opensvn.nvim
nvim --headless --noplugin -i NONE -u tests/minimal_init.lua \
  -c "lua require('plenary.busted').run('tests/signs_spec.lua')" -c "qa!"
```

Expected: failure — `signs.refresh`/`signs.invalidate`/`signs.install` are nil.

- [ ] **Step 3: Implement `install`, `refresh`, `invalidate`**

Insert before the final `return M` in `lua/svn/signs.lua`:

```lua
function M.refresh(buf, cb)
  buf = resolve_buf(buf)
  if not config.get().signs.enable then
    notify("SVN signs are disabled", vim.log.levels.INFO)
    if cb then cb "disabled" end
    return
  end
  if not buffer_util.eligible(buf) then
    notify("SVN signs need a file inside a working copy", vim.log.levels.WARN)
    if cb then cb "not_in_working_copy" end
    return
  end
  local st = states[buf]
  if not st or not st.attach_handle then
    M.attach(buf)
    st = states[buf]
  end
  if not st then return end
  load_base(st, cb)
end

local function canonical(path)
  if not path or path == "" then return path end
  return vim.uv.fs_realpath(path) or vim.fn.fnamemodify(path, ":p"):gsub("/+$", "")
end

function M.invalidate(opts)
  opts = opts or {}
  local target_path = opts.path and canonical(opts.path)
  local root_prefix
  if opts.root then root_prefix = canonical(opts.root):gsub("/+$", "") .. "/" end
  for buf, st in pairs(states) do
    if st.attach_handle then
      local name = canonical(vim.api.nvim_buf_get_name(buf))
      local hit = (target_path and name == target_path) or (root_prefix and name:sub(1, #root_prefix) == root_prefix)
      if hit then
        st.stale = true
        if vim.fn.bufwinid(buf) ~= -1 then load_base(st) end
      end
    end
  end
end

function M.install()
  if installed or not config.get().signs.enable then return end
  installed = true
  local group = vim.api.nvim_create_augroup("svn-signs", { clear = true })
  vim.api.nvim_create_autocmd({ "BufReadPost", "BufEnter", "BufWinEnter" }, {
    group = group,
    callback = function(args) M.attach(args.buf) end,
  })
  vim.api.nvim_create_autocmd("BufWritePost", {
    group = group,
    callback = function(args)
      local st = states[args.buf]
      if st and st.base_state == "ready" then recompute(st) end
    end,
  })
  vim.api.nvim_create_autocmd("FocusGained", {
    group = group,
    callback = function()
      for buf, st in pairs(states) do
        if st.attach_handle and vim.fn.bufwinid(buf) ~= -1 then
          debounce(st, "base_timer", FOCUS_REFRESH_MS, function() load_base(st) end)
        end
      end
    end,
  })
  vim.api.nvim_create_autocmd({ "BufDelete", "BufWipeout" }, {
    group = group,
    callback = function(args) M.detach(args.buf) end,
  })
  for _, buf in ipairs(vim.api.nvim_list_bufs()) do
    if vim.api.nvim_buf_is_loaded(buf) then M.attach(buf) end
  end
end
```

- [ ] **Step 4: Run test to verify it passes**

```bash
cd ~/work/opensvn.nvim
nvim --headless --noplugin -i NONE -u tests/minimal_init.lua \
  -c "lua require('plenary.busted').run('tests/signs_spec.lua')" -c "qa!"
```

Expected: success.

- [ ] **Step 5: Commit**

```bash
cd ~/work/opensvn.nvim
git add lua/svn/signs.lua tests/signs_spec.lua
git commit -m "feat(signs): autocmd lifecycle, manual refresh and BASE invalidation"
```

---

### Task 6: Hunk navigation and buffer-local keymaps

**Files:**
- Modify: `lua/svn/signs.lua`
- Test: `tests/signs_spec.lua` (append)

- [ ] **Step 1: Write the failing tests**

Append to `tests/signs_spec.lua`:

```lua
describe("svn.signs navigation", function()
  if not helpers.has_svn() then
    pending "svn/svnadmin not available"
    return
  end

  it("jumps to the next/previous hunk with wrap-around", function()
    local env = base_repo_file { "1", "2", "3", "4", "5", "6", "7", "8", "9", "10" }
    local buf = attach_file(env.wc .. "/f.txt")
    vim.api.nvim_set_current_buf(buf)
    vim.api.nvim_buf_set_lines(buf, 1, 2, false, { "two" })
    vim.api.nvim_buf_set_lines(buf, 7, 8, false, { "eight" })
    assert.is_true(helpers.wait_for(function()
      local st = signs.state(buf)
      return st and #st.hunks == 2
    end))
    local lines = signs.state(buf).mark_lines
    assert.are.equal(2, #lines)
    vim.api.nvim_win_set_cursor(0, { 1, 0 })
    signs.nav_hunk(buf, 1, 1)
    assert.are.equal(lines[1], vim.api.nvim_win_get_cursor(0)[1])
    signs.nav_hunk(buf, 1, 1)
    assert.are.equal(lines[2], vim.api.nvim_win_get_cursor(0)[1])
    signs.nav_hunk(buf, 1, 1) -- wraps
    assert.are.equal(lines[1], vim.api.nvim_win_get_cursor(0)[1])
    signs.nav_hunk(buf, -1, 1) -- wraps backwards
    assert.are.equal(lines[2], vim.api.nvim_win_get_cursor(0)[1])
    vim.api.nvim_buf_delete(buf, { force = true })
  end)

  it("installs buffer-local navigation keymaps", function()
    local env = base_repo_file { "a", "b", "c" }
    local buf = attach_file(env.wc .. "/f.txt")
    vim.api.nvim_set_current_buf(buf)
    assert.are.equal("]c", vim.fn.maparg("]c", "n"))
    local other = vim.api.nvim_create_buf(false, true)
    vim.api.nvim_set_current_buf(other)
    assert.are.equal("", vim.fn.maparg("]c", "n"))
    vim.api.nvim_buf_delete(other, { force = true })
    vim.api.nvim_buf_delete(buf, { force = true })
  end)
end)
```

- [ ] **Step 2: Run test to verify it fails**

```bash
cd ~/work/opensvn.nvim
nvim --headless --noplugin -i NONE -u tests/minimal_init.lua \
  -c "lua require('plenary.busted').run('tests/signs_spec.lua')" -c "qa!"
```

Expected: failure — `signs.nav_hunk` is nil / no `]c` mapping.

- [ ] **Step 3: Implement navigation and keymaps**

First add a forward declaration so `M.attach` (defined above) can call it — Lua locals declared later in the chunk are invisible to earlier functions. Right after the `KIND_SUFFIX` table, add:

```lua
local install_keymaps
```

Insert before the final `return M` in `lua/svn/signs.lua`:

```lua
function M.nav_hunk(buf, dir, count)
  buf = resolve_buf(buf)
  local st = states[buf]
  if not st or #st.mark_lines == 0 then
    notify("No hunks", vim.log.levels.INFO)
    return
  end
  local win = vim.fn.bufwinid(buf)
  if win == -1 then return end
  local cursor = vim.api.nvim_win_get_cursor(win)[1]
  local steps = math.max(1, count or 1)
  for _ = 1, steps do
    local target
    if dir > 0 then
      for _, l in ipairs(st.mark_lines) do
        if l > cursor then
          target = l
          break
        end
      end
      target = target or st.mark_lines[1]
    else
      for i = #st.mark_lines, 1, -1 do
        if st.mark_lines[i] < cursor then
          target = st.mark_lines[i]
          break
        end
      end
      target = target or st.mark_lines[#st.mark_lines]
    end
    cursor = target
  end
  pcall(vim.api.nvim_win_set_cursor, win, { cursor, 0 })
  vim.api.nvim_win_call(win, function() vim.cmd "normal! zz" end)
end

function install_keymaps(st)
  local buf = st.buf
  local function opts(desc) return { buffer = buf, silent = true, desc = desc } end
  vim.keymap.set("n", "]c", function() M.nav_hunk(buf, 1, vim.v.count1) end, opts "opensvn: next SVN hunk")
  vim.keymap.set("n", "[c", function() M.nav_hunk(buf, -1, vim.v.count1) end, opts "opensvn: previous SVN hunk")
end
```

Then inside `M.attach`, immediately after `st.attach_handle = vim.api.nvim_buf_attach(...)` block, add:

```lua
  if config.get().keymaps.signs then install_keymaps(st) end
```

(`preview`/`reset` keymaps are added in Tasks 7 and 8.)

- [ ] **Step 4: Run test to verify it passes**

```bash
cd ~/work/opensvn.nvim
nvim --headless --noplugin -i NONE -u tests/minimal_init.lua \
  -c "lua require('plenary.busted').run('tests/signs_spec.lua')" -c "qa!"
```

Expected: success.

- [ ] **Step 5: Commit**

```bash
cd ~/work/opensvn.nvim
git add lua/svn/signs.lua tests/signs_spec.lua
git commit -m "feat(signs): hunk navigation with wrap-around and ]c/[c keymaps"
```

---

### Task 7: Floating hunk preview

**Files:**
- Create: `lua/svn/ui/signs_preview.lua`
- Modify: `lua/svn/signs.lua`
- Test: `tests/signs_spec.lua` (append)

- [ ] **Step 1: Write the failing tests**

Append to `tests/signs_spec.lua`:

```lua
describe("svn.signs preview and reset", function()
  if not helpers.has_svn() then
    pending "svn/svnadmin not available"
    return
  end

  it("opens a floating unified diff for the hunk under the cursor", function()
    local env = base_repo_file { "a", "b", "c" }
    local buf = attach_file(env.wc .. "/f.txt")
    vim.api.nvim_set_current_buf(buf)
    vim.api.nvim_buf_set_lines(buf, 1, 2, false, { "x" })
    assert.is_true(helpers.wait_for(function()
      local st = signs.state(buf)
      return st and st.marks[2] == "change"
    end))
    vim.api.nvim_win_set_cursor(0, { 2, 0 })
    signs.preview_hunk(buf)
    local win = vim.api.nvim_get_current_win()
    local cfg = vim.api.nvim_win_get_config(win)
    assert.are.equal("editor", cfg.relative)
    local pbuf = vim.api.nvim_win_get_buf(win)
    assert.are.equal("diff", vim.bo[pbuf].filetype)
    local content = table.concat(vim.api.nvim_buf_get_lines(pbuf, 0, -1, false), "\n")
    assert.is_truthy(content:find("@@ -2,1 +2,1 @@", 1, true))
    assert.is_truthy(content:find("-b", 1, true))
    assert.is_truthy(content:find("+x", 1, true))
    vim.api.nvim_win_close(win, true)
    vim.api.nvim_buf_delete(buf, { force = true })
  end)

  it("notifies when the cursor is not on a hunk", function()
    local env = base_repo_file { "a", "b", "c" }
    local buf = attach_file(env.wc .. "/f.txt")
    vim.api.nvim_set_current_buf(buf)
    local notes = {}
    local orig = vim.notify
    vim.notify = function(msg) table.insert(notes, msg) end
    vim.api.nvim_win_set_cursor(0, { 3, 0 })
    signs.preview_hunk(buf)
    vim.notify = orig
    assert.is_true(#notes > 0)
    assert.is_truthy(notes[1]:find("No hunk at cursor", 1, true))
    vim.api.nvim_buf_delete(buf, { force = true })
  end)
end)
```

- [ ] **Step 2: Run test to verify it fails**

```bash
cd ~/work/opensvn.nvim
nvim --headless --noplugin -i NONE -u tests/minimal_init.lua \
  -c "lua require('plenary.busted').run('tests/signs_spec.lua')" -c "qa!"
```

Expected: failure — `signs.preview_hunk` is nil.

- [ ] **Step 3: Create `lua/svn/ui/signs_preview.lua`**

```lua
local M = {}

---Open a floating unified-diff window.
---@param lines string[]
---@return integer win
function M.open(lines)
  local buf = vim.api.nvim_create_buf(false, true)
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
  vim.bo[buf].filetype = "diff"
  vim.bo[buf].bufhidden = "wipe"
  vim.bo[buf].swapfile = false
  vim.bo[buf].modifiable = false

  local widest = 0
  for _, l in ipairs(lines) do widest = math.max(widest, vim.fn.strdisplaywidth(l)) end
  local width = math.min(
    math.max(widest + 2, 40),
    math.max(20, math.floor(vim.o.columns * 0.8))
  )
  local height = math.min(
    math.max(#lines, 1),
    math.max(3, math.floor(vim.o.lines * 0.6))
  )
  local row = math.max(math.floor((vim.o.lines - height) / 2) - 1, 0)
  local col = math.max(math.floor((vim.o.columns - width) / 2), 0)
  local win = vim.api.nvim_open_win(buf, true, {
    relative = "editor",
    width = width,
    height = height,
    row = row,
    col = col,
    style = "minimal",
    border = "rounded",
    title = " SVN hunk · BASE ↔ working · q close ",
  })
  local function close() pcall(vim.api.nvim_win_close, win, true) end
  vim.keymap.set("n", "q", close, { buffer = buf, silent = true })
  vim.keymap.set("n", "<Esc>", close, { buffer = buf, silent = true })
  return win
end

return M
```

- [ ] **Step 4: Implement preview in `lua/svn/signs.lua`**

Insert before the final `return M`:

```lua
local function cursor_line(buf)
  local win = vim.fn.bufwinid(buf)
  if win == -1 then win = vim.api.nvim_get_current_win() end
  return vim.api.nvim_win_get_cursor(win)[1]
end

local function hunk_at(st, line)
  local line_count = vim.api.nvim_buf_line_count(st.buf)
  for _, h in ipairs(st.hunks) do
    local start_a, count_a, start_b, count_b = h[1], h[2], h[3], h[4]
    if count_b == 0 then
      local sign_line = start_b == 0 and 1 or math.max(1, math.min(start_b + 1, line_count))
      if line == sign_line then return h end
    elseif line >= start_b and line <= start_b + count_b - 1 then
      return h
    end
  end
end

function M.preview_hunk(buf)
  buf = resolve_buf(buf)
  local st = states[buf]
  if not st or st.base_state ~= "ready" or not st.cur then
    notify("Hunk preview is unavailable for this buffer", vim.log.levels.INFO)
    return
  end
  local h = hunk_at(st, cursor_line(buf))
  if not h then
    notify("No hunk at cursor", vim.log.levels.INFO)
    return
  end
  local name = vim.api.nvim_buf_get_name(buf)
  local rel = vim.fn.fnamemodify(name, ":~:.")
  require("svn.ui.signs_preview").open(M.preview_text(st.base, st.cur, h, rel))
end
```

Then add the preview keymap inside `install_keymaps`:

```lua
  vim.keymap.set("n", "<leader>gp", function() M.preview_hunk(buf) end, opts "opensvn: preview SVN hunk")
```

- [ ] **Step 5: Run test to verify it passes**

```bash
cd ~/work/opensvn.nvim
nvim --headless --noplugin -i NONE -u tests/minimal_init.lua \
  -c "lua require('plenary.busted').run('tests/signs_spec.lua')" -c "qa!"
```

Expected: success.

- [ ] **Step 6: Commit**

```bash
cd ~/work/opensvn.nvim
git add lua/svn/ui/signs_preview.lua lua/svn/signs.lua tests/signs_spec.lua
git commit -m "feat(signs): floating hunk preview"
```

---

### Task 8: Reset hunk and reset buffer

**Files:**
- Modify: `lua/svn/signs.lua`
- Test: `tests/signs_spec.lua` (append)

- [ ] **Step 1: Write the failing tests**

Append to `tests/signs_spec.lua` inside the existing `describe("svn.signs preview and reset", ...)` block, before its `end)`. Append these `it` blocks:

```lua
  it("resets the hunk under the cursor and can be undone", function()
    local env = base_repo_file { "a", "b", "c" }
    local buf = attach_file(env.wc .. "/f.txt")
    vim.api.nvim_set_current_buf(buf)
    vim.api.nvim_buf_set_lines(buf, 1, 2, false, { "x" })
    assert.is_true(helpers.wait_for(function()
      local st = signs.state(buf)
      return st and st.marks[2] == "change"
    end))
    vim.api.nvim_win_set_cursor(0, { 2, 0 })
    signs.reset_hunk(buf)
    assert.are.same({ "a", "b", "c" }, vim.api.nvim_buf_get_lines(buf, 0, -1, false))
    vim.cmd "undo"
    assert.are.same({ "a", "x", "c" }, vim.api.nvim_buf_get_lines(buf, 0, -1, false))
    vim.api.nvim_buf_delete(buf, { force = true })
  end)

  it("reinserts deleted lines when resetting a delete hunk", function()
    local env = base_repo_file { "a", "b", "c" }
    local buf = attach_file(env.wc .. "/f.txt")
    vim.api.nvim_set_current_buf(buf)
    vim.api.nvim_buf_set_lines(buf, 1, 2, false, {})
    assert.is_true(helpers.wait_for(function()
      local st = signs.state(buf)
      return st and st.marks[2] == "delete"
    end))
    vim.api.nvim_win_set_cursor(0, { 2, 0 })
    signs.reset_hunk(buf)
    assert.are.same({ "a", "b", "c" }, vim.api.nvim_buf_get_lines(buf, 0, -1, false))
    vim.api.nvim_buf_delete(buf, { force = true })
  end)

  it("resets the whole buffer to BASE", function()
    local env = base_repo_file { "a", "b", "c" }
    local buf = attach_file(env.wc .. "/f.txt")
    vim.api.nvim_set_current_buf(buf)
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, { "x", "y" })
    vim.api.nvim_buf_set_lines(buf, 2, 2, false, { "z" })
    signs.reset_buffer(buf)
    assert.are.same({ "a", "b", "c" }, vim.api.nvim_buf_get_lines(buf, 0, -1, false))
    vim.cmd "undo"
    assert.are.same({ "x", "y", "z" }, vim.api.nvim_buf_get_lines(buf, 0, -1, false))
    vim.api.nvim_buf_delete(buf, { force = true })
  end)

  it("refuses to reset a read-only buffer", function()
    local env = base_repo_file { "a", "b", "c" }
    local buf = attach_file(env.wc .. "/f.txt")
    vim.api.nvim_set_current_buf(buf)
    vim.api.nvim_buf_set_lines(buf, 1, 2, false, { "x" })
    assert.is_true(helpers.wait_for(function()
      local st = signs.state(buf)
      return st and st.marks[2] == "change"
    end))
    vim.api.nvim_win_set_cursor(0, { 2, 0 })
    vim.bo[buf].modifiable = false
    local notes = {}
    local orig = vim.notify
    vim.notify = function(msg) table.insert(notes, msg) end
    signs.reset_hunk(buf)
    vim.notify = orig
    vim.bo[buf].modifiable = true
    assert.are.same({ "a", "x", "c" }, vim.api.nvim_buf_get_lines(buf, 0, -1, false))
    assert.is_true(#notes > 0)
    assert.is_truthy(notes[1]:find("not modifiable", 1, true))
    vim.api.nvim_buf_delete(buf, { force = true })
  end)
```

- [ ] **Step 2: Run test to verify it fails**

```bash
cd ~/work/opensvn.nvim
nvim --headless --noplugin -i NONE -u tests/minimal_init.lua \
  -c "lua require('plenary.busted').run('tests/signs_spec.lua')" -c "qa!"
```

Expected: failure — `signs.reset_hunk` is nil.

- [ ] **Step 3: Implement reset functions**

Insert before the final `return M` in `lua/svn/signs.lua`:

```lua
local function new_undo_block(buf)
  vim.api.nvim_buf_call(buf, function() vim.cmd "let &undolevels = &undolevels" end)
end

local function reset_ready(st)
  if st.base_state ~= "ready" or not st.base or not st.cur then
    notify("BASE is not available for this buffer", vim.log.levels.WARN)
    return false
  end
  if not vim.bo[st.buf].modifiable then
    notify("Buffer is not modifiable", vim.log.levels.WARN)
    return false
  end
  return true
end

function M.reset_hunk(buf)
  buf = resolve_buf(buf)
  local st = states[buf]
  if not st or not reset_ready(st) then return end
  local h = hunk_at(st, cursor_line(buf))
  if not h then
    notify("No hunk at cursor", vim.log.levels.INFO)
    return
  end
  local edit = M.hunk_edit(h, st.base)
  new_undo_block(buf)
  vim.api.nvim_buf_set_lines(buf, edit.start, edit.end_, false, edit.replacement)
  recompute(st)
  notify("Hunk reset · u to undo", vim.log.levels.INFO)
end

function M.reset_buffer(buf)
  buf = resolve_buf(buf)
  local st = states[buf]
  if not st or not reset_ready(st) then return end
  new_undo_block(buf)
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, st.base)
  recompute(st)
  notify("Buffer reset to BASE · save to persist, u to undo", vim.log.levels.INFO)
end
```

`new_undo_block` resets `&undolevels` so the reset becomes its own undo step; without it, consecutive API buffer changes merge into one undo block.

Then add reset keymaps inside `install_keymaps`:

```lua
  vim.keymap.set("n", "<leader>gr", function() M.reset_hunk(buf) end, opts "opensvn: reset SVN hunk")
  vim.keymap.set("n", "<leader>gR", function() M.reset_buffer(buf) end, opts "opensvn: reset buffer to BASE")
```

Note: `hunk_at` is defined in Task 7 above `reset_hunk`; `cursor_line` likewise.

- [ ] **Step 4: Run test to verify it passes**

```bash
cd ~/work/opensvn.nvim
nvim --headless --noplugin -i NONE -u tests/minimal_init.lua \
  -c "lua require('plenary.busted').run('tests/signs_spec.lua')" -c "qa!"
```

Expected: success.

- [ ] **Step 5: Commit**

```bash
cd ~/work/opensvn.nvim
git add lua/svn/signs.lua tests/signs_spec.lua
git commit -m "feat(signs): undoable hunk and buffer reset to BASE"
```

---

### Task 9: Commands, `<Plug>` mappings, public API

**Files:**
- Modify: `plugin/opensvn.lua`
- Modify: `lua/svn/init.lua`
- Test: `tests/commands_spec.lua`

- [ ] **Step 1: Extend the failing test**

In `tests/commands_spec.lua`, add inside the existing `it` block, before `end)`:

```lua
    assert.are.equal(2, vim.fn.exists ":SvnSigns")
    assert.are.equal(2, vim.fn.exists ":SvnSignsRefresh")
    assert.is_truthy(vim.fn.maparg("<Plug>(svn-hunk-next)", "n") ~= "")
    assert.is_truthy(vim.fn.maparg("<Plug>(svn-hunk-prev)", "n") ~= "")
    assert.is_truthy(vim.fn.maparg("<Plug>(svn-hunk-preview)", "n") ~= "")
    assert.is_truthy(vim.fn.maparg("<Plug>(svn-hunk-reset)", "n") ~= "")
    assert.is_truthy(vim.fn.maparg("<Plug>(svn-buffer-reset)", "n") ~= "")
    assert.is_truthy(vim.fn.maparg("<Plug>(svn-signs-toggle)", "n") ~= "")
```

- [ ] **Step 2: Run test to verify it fails**

```bash
cd ~/work/opensvn.nvim
nvim --headless --noplugin -i NONE -u tests/minimal_init.lua \
  -c "lua require('plenary.busted').run('tests/commands_spec.lua')" -c "qa!"
```

Expected: failure — `:SvnSigns` does not exist.

- [ ] **Step 3: Update `lua/svn/init.lua`**

In `M.setup`, after `require("svn.ui.blame").install()`, add:

```lua
  require("svn.signs").install()
```

Append before `return M`:

```lua
function M.toggle_signs(buf)
  M.ensure_setup()
  return require("svn.signs").set_layer(buf or 0, "signs")
end

function M.nav_hunk(dir, count)
  M.ensure_setup()
  require("svn.signs").nav_hunk(0, dir, count or vim.v.count1)
end

function M.preview_hunk(buf)
  M.ensure_setup()
  require("svn.signs").preview_hunk(buf or 0)
end

function M.reset_hunk(buf)
  M.ensure_setup()
  require("svn.signs").reset_hunk(buf or 0)
end

function M.reset_buffer(buf)
  M.ensure_setup()
  require("svn.signs").reset_buffer(buf or 0)
end
```

- [ ] **Step 4: Add commands in `plugin/opensvn.lua`**

Insert these functions before the `local commands = {` table:

```lua
local function signs_command(args)
  local signs = require "svn.signs"
  local layer = "signs"
  local value
  local first, second = args.fargs[1], args.fargs[2]
  if first == "numhl" or first == "linehl" then
    layer = first
    if second == "on" then
      value = true
    elseif second == "off" then
      value = false
    end
  elseif first == "on" or first == "off" or first == "toggle" then
    if first == "on" then
      value = true
    elseif first == "off" then
      value = false
    end
  elseif first ~= nil then
    notify("Usage: :SvnSigns [signs|numhl|linehl] [on|off|toggle]", vim.log.levels.ERROR)
    return
  end
  local on = signs.set_layer(vim.api.nvim_get_current_buf(), layer, value)
  if on == nil then return end
  notify(("SVN %s %s"):format(layer, on and "on" or "off"))
end

local function signs_refresh()
  require("svn.signs").refresh(vim.api.nvim_get_current_buf(), function(reason)
    if reason == "ready" then return end
    local text = {
      unavailable = "file is not versioned",
      binary = "binary file",
      undecodable = "undecodable content",
      too_large = "file exceeds signs.max_file_length",
      disabled = "SVN signs are disabled",
      not_in_working_copy = "not inside an SVN working copy",
    }
    notify("SVN signs unavailable: " .. (text[reason] or tostring(reason)), vim.log.levels.WARN)
  end)
end
```

Add to the `commands` table after `SvnCheckRemote`:

```lua
  {
    "SvnSigns",
    signs_command,
    { nargs = "*", complete = function() return { "on", "off", "toggle", "numhl", "linehl" } end },
  },
  { "SvnSignsRefresh", signs_refresh, {} },
```

Add `<Plug>` maps at the bottom next to the existing ones:

```lua
vim.keymap.set("n", "<Plug>(svn-hunk-next)", function() ensure(); require("svn.signs").nav_hunk(0, 1, vim.v.count1) end, { desc = "opensvn next hunk" })
vim.keymap.set("n", "<Plug>(svn-hunk-prev)", function() ensure(); require("svn.signs").nav_hunk(0, -1, vim.v.count1) end, { desc = "opensvn previous hunk" })
vim.keymap.set("n", "<Plug>(svn-hunk-preview)", function() ensure(); require("svn.signs").preview_hunk(0) end, { desc = "opensvn preview hunk" })
vim.keymap.set("n", "<Plug>(svn-hunk-reset)", function() ensure(); require("svn.signs").reset_hunk(0) end, { desc = "opensvn reset hunk" })
vim.keymap.set("n", "<Plug>(svn-buffer-reset)", function() ensure(); require("svn.signs").reset_buffer(0) end, { desc = "opensvn reset buffer to BASE" })
vim.keymap.set("n", "<Plug>(svn-signs-toggle)", function() ensure(); require("svn.signs").set_layer(0, "signs") end, { desc = "opensvn toggle signs" })
```

- [ ] **Step 5: Run test to verify it passes**

```bash
cd ~/work/opensvn.nvim
nvim --headless --noplugin -i NONE -u tests/minimal_init.lua \
  -c "lua require('plenary.busted').run('tests/commands_spec.lua')" -c "qa!"
```

Expected: success.

- [ ] **Step 6: Commit**

```bash
cd ~/work/opensvn.nvim
git add plugin/opensvn.lua lua/svn/init.lua tests/commands_spec.lua
git commit -m "feat(signs): commands, Plug mappings and public API"
```

---

### Task 10: Invalidate signs after plugin mutations

**Files:**
- Modify: `lua/svn/actions.lua`
- Test: `tests/signs_spec.lua` (append) or `tests/actions_spec.lua`

- [ ] **Step 1: Write the failing test**

Append to `tests/actions_spec.lua` inside the `describe("actions", ...)` block before its final `end)`:

```lua
  it("invalidates signs after successful mutations", function()
    local env = helpers.create_repo()
    vim.fn.writefile({ "a" }, env.wc .. "/a.txt")
    helpers.sh({ "svn", "add", "a.txt" }, { cwd = env.wc })
    helpers.sh({ "svn", "commit", "-q", "-m", "base" }, { cwd = env.wc })
    helpers.sh({ "svn", "update", "-q" }, { cwd = env.wc })
    vim.fn.writefile({ "changed" }, env.wc .. "/a.txt")
    local s = open_session(env.wc)
    local signs = require "svn.signs"
    local orig = signs.invalidate
    local got = {}
    signs.invalidate = function(opts) table.insert(got, opts) end
    local done = false
    actions.revert(s, { "a.txt" }, function(res)
      assert.are.equal(0, res.code)
      done = true
    end)
    assert.is_true(helpers.wait_for(function() return done end))
    signs.invalidate = orig
    assert.is_true(#got > 0)
    assert.are.equal(env.wc .. "/a.txt", got[1].path)
  end)
```

- [ ] **Step 2: Run test to verify it fails**

```bash
cd ~/work/opensvn.nvim
nvim --headless --noplugin -i NONE -u tests/minimal_init.lua \
  -c "lua require('plenary.busted').run('tests/actions_spec.lua')" -c "qa!"
```

Expected: failure — `got` is empty.

- [ ] **Step 3: Add invalidation hooks in `lua/svn/actions.lua`**

Add after the requires at the top:

```lua
local signs = require "svn.signs"

local function invalidate_files(session, paths)
  for _, p in ipairs(paths or {}) do
    signs.invalidate { path = session.root .. "/" .. p }
  end
end

local function invalidate_wc(session)
  signs.invalidate { root = session.root }
end
```

Update each success path:

In `M.add`, after `cleanup(targets)`:

```lua
    if res.code == 0 then invalidate_files(session, paths) end
```

In `M.add_recursive`, in the callback before `if cb`:

```lua
    if res.code == 0 then invalidate_wc(session) end
```

In `M.remove`, after `cleanup(targets)`:

```lua
    if res.code == 0 then invalidate_files(session, paths) end
```

In `M.revert`, after `cleanup(targets)`:

```lua
    if res.code == 0 then invalidate_files(session, paths) end
```

In `M.resolve`, in the callback before `if cb`:

```lua
    if res.code == 0 then invalidate_files(session, { path }) end
```

In `M.commit`, after the `if res.code ~= 0 then ... return end` block:

```lua
    invalidate_files(session, paths)
```

In `M.update`, inside the callback where `res.output` is set:

```lua
    if res.code == 0 then
      session.remote_count = 0
      session.remote_checked_at = nil
      invalidate_wc(session)
    end
```

In `M.merge_rev` and `M.merge_file`, inside their callbacks where `res.output` is set:

```lua
    if res.code == 0 then invalidate_wc(session) end
```

- [ ] **Step 4: Run test to verify it passes**

```bash
cd ~/work/opensvn.nvim
nvim --headless --noplugin -i NONE -u tests/minimal_init.lua \
  -c "lua require('plenary.busted').run('tests/actions_spec.lua')" -c "qa!"
```

Expected: success.

- [ ] **Step 5: Commit**

```bash
cd ~/work/opensvn.nvim
git add lua/svn/actions.lua tests/actions_spec.lua
git commit -m "feat(signs): invalidate BASE cache after svn mutations"
```

---

### Task 11: Documentation and user-config integration

**Files:**
- Modify (plugin repo): `README.md`, `doc/opensvn.nvim.txt`, `lua/svn/ui/help.lua`
- Modify (user config repo): `/Users/cuijieming/.config/nvim/lua/plugins/vcs.lua`, `/Users/cuijieming/.config/nvim/docs/superpowers/specs/2026-12-03-opensvn-nvim-design.md`

- [ ] **Step 1: Update the README**

Add a Features bullet after **Local revert**:

```markdown
- **Line signs**: gitsigns-style signs for versioned files (add/change/delete/topdelete/changedelete) updated live while typing from a cached BASE (`vim.diff`, no svn process per keystroke), optional `numhl`/`linehl`, `]c`/`[c` hunk navigation, floating hunk preview and undoable buffer-level reset. Unversioned, binary and oversized files are skipped.
```

Add `signs` to the configuration example after `blame` and update `keymaps`:

```lua
  signs = {
    enable = true,
    delay_ms = 150,
    max_file_length = 40000,
    priority = 6,
    numhl = false,
    linehl = false,
    glyphs = { add = "│", change = "│", delete = "~", topdelete = "~", changedelete = "~" },
  },
```

```lua
  keymaps = { workbench = true, log = true, blame = true, commit = true, signs = true },
```

Add command rows to the Commands table:

```markdown
| `:SvnSigns [layer] [on\|off\|toggle]` | Toggle sign layers for the current buffer (`signs`, `numhl`, `linehl`) |
| `:SvnSignsRefresh` | Re-fetch BASE and redraw signs; reports why a buffer is skipped |
```

Add a `## Signs` section after `## Blame`:

```markdown
## Signs

Versioned files inside a working copy get gitsigns-style line signs:

| Kind | Default glyph | Shown on |
|---|---|---|
| add | `│` | every added line |
| change | `│` | every changed line |
| delete | `~` | the line after a deleted block |
| topdelete | `~` | line 1 for a deletion at the top |
| changedelete | `~` | changed lines of a deletion-heavy hunk |

BASE content is fetched once with `svn cat -r BASE` and cached; typing recomputes hunks locally with `vim.diff`. BASE is re-fetched on focus, after plugin mutations (update/commit/revert/merge/resolve/add/rm) and via `:SvnSignsRefresh`.

| Key (buffer-local) | Action |
|---|---|
| `]c` / `[c` | next / previous hunk (count supported, wraps) |
| `<leader>gp` | preview the hunk under the cursor |
| `<leader>gr` | reset the hunk under the cursor |
| `<leader>gR` | reset the whole buffer to BASE |

`<leader>gr` / `<leader>gR` reset is a buffer edit: save to apply, `u` to undo. SVN has no staging area, so there is no stage/unstage equivalent; use the workbench `R` for a real `svn revert`.

`numhl` / `linehl` are off by default: `:SvnSigns numhl on`, `:SvnSigns linehl on`.

Unversioned files, binary content and buffers over `signs.max_file_length` never show signs; `:SvnSignsRefresh` notifies the reason. For GBK files configure `fileencodings` to include `gbk` so the buffer and BASE compare as UTF-8.
```

Extend the `<Plug>` mapping list line in Commands with:

```markdown
`<Plug>(svn-hunk-next)`, `<Plug>(svn-hunk-prev)`, `<Plug>(svn-hunk-preview)`, `<Plug>(svn-hunk-reset)`, `<Plug>(svn-buffer-reset)`, `<Plug>(svn-signs-toggle)`.
```

Replace the vim-signify integration note with:

```markdown
- SVN line signs are built in. Git repositories are left to gitsigns.nvim; the two providers attach to different working-copy types.
```

Add to Limitations:

```markdown
- No staging area: hunk/buffer reset edits the buffer (undo with `u`); it is not `svn revert`.
```

- [ ] **Step 2: Update `lua/svn/ui/help.lua`**

Add a `signs` entry to the `help` table after `blame`:

```lua
  signs = {
    "opensvn signs · ? close",
    "",
    "]c / [c      next / previous hunk (count, wraps)",
    "<leader>gp   preview the hunk under the cursor",
    "<leader>gr   reset the hunk (buffer edit, u to undo)",
    "<leader>gR   reset the buffer to BASE (buffer edit)",
    ":SvnSigns [signs|numhl|linehl] [on|off|toggle]",
    ":SvnSignsRefresh    re-fetch BASE and redraw",
    "",
    "Skipped: unversioned, binary and files over signs.max_file_length.",
  },
```

Add a Signs block to the `all` section after the Blame block:

```lua
    "Signs (versioned files in SVN working copies)",
    "  ]c / [c      next / previous hunk        <leader>gp  preview hunk",
    "  <leader>gr   reset hunk                  <leader>gR  reset buffer to BASE",
    "  :SvnSigns [signs|numhl|linehl] [on|off|toggle]",
    "  :SvnSignsRefresh   re-fetch BASE and redraw",
    "",
```

Update the `:SvnHelp` command line and the command completion list in `plugin/opensvn.lua`:

```lua
  local known = { workbench = true, log = true, commit = true, blame = true, conflict = true, signs = true }
```

```lua
      complete = function() return { "workbench", "log", "commit", "blame", "conflict", "signs" } end,
```

- [ ] **Step 3: Update `doc/opensvn.nvim.txt`**

- Add a CONTENTS entry `  9. Signs ...............................................|opensvn-signs|` above the Conflicts entry, then renumber the following CONTENTS lines: Conflicts becomes ` 10.`, Configuration becomes ` 11.`, Notes becomes ` 12.` (keep the dotted leaders aligned to column 60).
- In the heading lines, change `9. CONFLICTS` to `10. CONFLICTS`, `10. CONFIGURATION` to `11. CONFIGURATION`, and `11. NOTES` to `12. NOTES` (keep each tag like `*opensvn-conflict*`).
- Add to the intro bullet list: `- gitsigns-style line signs with hunk navigation, preview and reset;`.
- In the Commands section, after the `:SvnCheckRemote` entry, add:

```text
                                                               *:SvnSigns*
:SvnSigns [signs|numhl|linehl] [on|off|toggle]
                        Toggle sign layers in the current buffer. Without a
                        layer, operates on the sign column itself.

                                                         *:SvnSignsRefresh*
:SvnSignsRefresh        Re-fetch BASE for the current buffer and redraw the
                        signs; notifies why a buffer is skipped (unversioned,
                        binary, undecodable, too large).
```

- Add the section before the Conflicts heading:

```text
==============================================================================
9. SIGNS                                                      *opensvn-signs*

Versioned files inside a working copy show line signs: add, change, delete,
topdelete and changedelete. BASE is fetched once with `svn cat -r BASE` and
cached; edits are diffed locally with vim.diff (no svn process per keystroke).
BASE is re-fetched on FocusGained, after plugin mutations and via
:SvnSignsRefresh.

  ]c / [c        next / previous hunk (supports count, wraps around)
  <leader>gp     preview the current hunk in a floating diff window
  <leader>gr     reset the current hunk (buffer edit, undo with u)
  <leader>gR     reset the whole buffer to BASE (buffer edit)

  :SvnSigns [signs|numhl|linehl] [on|off|toggle]   layer toggles
  :SvnSignsRefresh                                  re-fetch BASE and redraw

signs.numhl and signs.linehl default to false. No staging area exists in
SVN: reset edits the buffer only; use the workbench R for svn revert.
Unversioned, binary and buffers over signs.max_file_length are skipped.
```

- [ ] **Step 4: Remove vim-signify and update the old spec (user config repo)**

In `/Users/cuijieming/.config/nvim/lua/plugins/vcs.lua`, delete the whole vim-signify spec block:

```lua
	-- svn line status
	{
		"mhinz/vim-signify",
		cond = not vim.g.vscode,
		config = function()
			vim.cmd [[
				let g:signify_skip = { 'vcs': { 'allow': ['svn'] } }
				let g:signify_sign_add = '│'
				let g:signify_sign_change = '│'
				let g:signify_sign_change_delete = '~'
				let g:signify_priority = 6
			]]
		end,
		enabled = not vim.g.vscode,
	},
```

In `docs/superpowers/specs/2026-12-03-opensvn-nvim-design.md`, replace:

```markdown
lock/unlock、switch/relocate、cleanup、分支/标签/仓库浏览、revision graph、图片 diff、属性冲突解决、更新到指定 revision、文件级 update、hunk 级本地回退、externals 分组展示、状态栏/行标 signs（vim-signify 已覆盖）、lualine 组件、提交作者覆盖、Windows 特化（保持可移植但不做专项验证）。
```

with:

```markdown
lock/unlock、switch/relocate、cleanup、分支/标签/仓库浏览、revision graph、图片 diff、属性冲突解决、更新到指定 revision、文件级 update、externals 分组展示、lualine 组件、提交作者覆盖、Windows 特化（保持可移植但不做专项验证）。行标 signs 已由 `2026-12-04-opensvn-signs-design.md` 纳入实现，取代 vim-signify。
```

And replace:

```markdown
- vim-signify 继续负责行标；插件不注册 signs，避免重复。
```

with:

```markdown
- 行标 signs 由插件自身实现（见 `2026-12-04-opensvn-signs-design.md`）；用户配置移除 vim-signify；gitsigns.nvim 继续负责 git 仓库。
```

- [ ] **Step 5: Verify docs by opening help headlessly**

```bash
cd ~/work/opensvn.nvim
nvim --headless --noplugin -i NONE -u tests/minimal_init.lua \
  -c "lua require('svn.ui.help').open('signs')" -c "qa!"
```

Expected: exit code 0, no errors.

- [ ] **Step 6: Commit both repos**

```bash
cd ~/work/opensvn.nvim
git add README.md doc/opensvn.nvim.txt lua/svn/ui/help.lua plugin/opensvn.lua
git commit -m "docs: signs feature, keys, config and help"

cd ~/.config/nvim
git add lua/plugins/vcs.lua docs/superpowers/specs/2026-12-03-opensvn-nvim-design.md
git commit -m "chore: drop vim-signify, opensvn owns SVN signs"
```

---

### Task 12: Full verification

**Files:** none (verification only)

- [ ] **Step 1: Format and run the full suite**

```bash
cd ~/work/opensvn.nvim
make fmt
make test
```

Expected: stylua makes no diffs (or only formatting diffs), all specs pass, exit code 0.

- [ ] **Step 2: Inspect for leftover references**

```bash
cd ~/work/opensvn.nvim
grep -rn "vim-signify" README.md doc/ lua/ | grep -v "git repositories are left"
grep -rn "signify" README.md doc/opensvn.nvim.txt
```

Expected: no stale claims that vim-signify provides SVN signs.

- [ ] **Step 3: Manual smoke checklist (record results in the final report)**

- Open a versioned file in a real working copy → signs appear within ~1s.
- Type on a changed line → signs follow within ~150ms; confirm no `svn` child process is spawned per keystroke (watch `ps` or your OS process viewer while typing).
- `]c` / `[c` with `3]c`, wrapping at both ends.
- `<leader>gp` float content; `q` closes.
- `<leader>gr`, `<leader>gR` followed by `u` restores.
- `:SvnSigns numhl on|off`, `:SvnSigns linehl on|off`, `:SvnSigns off|on`.
- `svn update` from a terminal, refocus Neovim → signs refresh (FocusGained).
- `:SvnUpdate` / commit / revert from the plugin → signs refresh.
- GBK file (with `fileencodings+=gbk`) and CRLF/`svn:eol-style` file → no false signs.
- Unversioned file → no signs; `:SvnSignsRefresh` reports `file is not versioned`.
- Git repository file → gitsigns still works; no SVN signs.

- [ ] **Step 4: Commit any formatting/doc fallout**

```bash
cd ~/work/opensvn.nvim
git status --short
# If make fmt changed files:
git add -u
git commit -m "style: apply stylua to signs changes"
```

---

## Self-review notes

- Spec coverage: sign kinds/glyph/highlight mapping (Tasks 2–4), live refresh + BASE invalidation (Tasks 4–5, 10), nav/preview/reset/toggles (Tasks 4, 6–8), commands/Plug/API (Task 9), config/highlights/ColorScheme (Task 2), buffer eligibility refactor (Task 1), docs/integration (Task 11), verification (Task 12).
- `vim.diff` argument/format assumptions were verified against the local Neovim: string inputs, unified-diff-header index numbering, `result_type="unified"` returning a string. Extmark details return `sign_text` padded to 2 display cells (trim before comparing in tests), and `maparg(..., dict=true)` returns `vim.empty_dict()` when unmapped (use the string form in tests).
- `svn cat -r BASE` keyword/eol translation was verified; CRLF handling strips `\r` on both sides.
