local render = require "svn.ui.render"

local M = {}

local help = {
  workbench = {
    "opensvn workbench · ? close · :SvnHelp shows all keys",
    "",
    "<Space>  select / deselect        A / gS  toggle all / clear",
    "<CR>     open file / merge conflict",
    "d / Tab  focus diff pane         r       refresh",
    "u        update                   U       check remote",
    "c        commit selection         a       svn add selected",
    "x        svn rm selected missing  R       revert selected",
    "s        mark conflict resolved",
    "L        log view                 P       parent WC",
    "S        open path (switch WC)",
    "p        properties               I       ignore entry",
    "za/zc/zo/zM/zR  folds             ?       help",
    "q        close",
    "",
    "Nested rows: X external · I ignored · ? unversioned · → symlink",
    "Changes in ignored/unversioned/symlinked nested WCs are merged into",
    "the sections above; c commits once per working copy.",
    "<CR> on a nested row switches to that working copy",
  },
  log = {
    "opensvn log · ? close · :SvnHelp shows all keys",
    "",
    "j/k      navigate revisions       Tab     cycle panes",
    "<CR>     focus details            P       file→WC / parent WC",
    "u        update working copy      S       open log for a path",
    "/        search history           c       clear search",
    "l        search/load older        r       reload",
    "R        reverse-merge revision   gf      reverse-merge selected file",
    "y        yank revision            ?       help",
    "q        close",
    "Rows: ↑ newer than base · ● inferred base row; both color-coded.",
    "Search uses svn glob syntax (? * [abc]) over author/date/message/path.",
  },
  commit = {
    "opensvn commit · ? close",
    "",
    "<C-s>    submit commit            q       cancel",
    "gh       recent messages (server + local)",
    "         j/k move · <CR> insert · q close",
  },
  properties = {
    "opensvn properties · ? close",
    "",
    "<CR>/e   edit selected value      a       add property",
    "x        delete property          r       reload",
    "Tab      cycle panes              q       close",
    "<C-s> in value: apply propset    q       cancel edit",
  },
  blame = {
    "opensvn blame · ? close",
    "",
    ":SvnBlame       cycle off → current line → whole file (global)",
    ":SvnLineCommit  open the commit for the current line",
    "                (works without enabling annotations)",
    "No file-buffer keys are installed; map <Plug>(svn-line-commit) yourself.",
  },
  signs = {
    "opensvn signs · ? close",
    "",
    "No default mappings. Suggested (map the <Plug>s yourself):",
    "]c / [c      next / previous hunk (count, wraps)",
    "<leader>gp   preview the hunk under the cursor",
    "<leader>gr   reset the hunk (buffer edit, u to undo)",
    "<leader>gR   reset the buffer to BASE (buffer edit)",
    ":SvnSigns [signs|numhl|linehl] [on|off|toggle]",
    ":SvnSignsRefresh    re-fetch BASE and redraw",
    "",
    "Skipped: unversioned, binary and files over signs.max_file_length.",
  },
  conflict = {
    "opensvn conflict merge · ? close",
    "",
    "<C-s>    save merged file         s       save & resolve (accept working)",
    "1/2/3    accept mine/base/theirs  [x/]x   previous/next marker",
    "q        close (confirm if unsaved)",
  },
  all = {
    "opensvn.nvim — key reference",
    "",
    "Commands",
    "  :Svn / :SvnStatus       status workbench",
    "  :SvnLog [path]          log for a file/path; WC scope in a non-file buffer",
    "  :SvnLog --repo          WC or external working-copy root history",
    "  :SvnLog --dir [path]    directory-scoped history (default: current file's dir)",
    "  :SvnLogDir [path]       alias for :SvnLog --dir",
    "  :SvnBlame               cycle blame: off → current line → whole file",
    "  :SvnLineCommit          open the commit for the current line (no blame needed)",
    "  :SvnUpdate              streaming update to HEAD",
    "  :SvnRevert [paths…]     revert local changes (confirmation)",
    "  :SvnAdd [paths…]        svn add (directories recursively)",
    "  :SvnRemove [paths…]     schedule deletion (svn rm)",
    "  :SvnResolve [--accept=ARG] [path]",
    "  :SvnCheckRemote         remote change count",
    "  :SvnSigns [layer] [on|off|toggle]   toggle signs / numhl / linehl",
    "  :SvnSignsRefresh        re-fetch BASE and redraw signs",
    "  :SvnHelp [view]         this help (view: workbench/log/commit/blame/signs/conflict)",
    "",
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
    "  p        properties (property changes section rows too)",
    "  I        ignore entry (exact/recursive/extension/custom)",
    "  za/zc/zo/zM/zR  folds           ?        help",
    "  q        close",
    "  Nested working copies (X external · I ignored · ? unversioned · → link)",
    "  are listed below status; <CR> on one switches to that working copy.",
    "  Changes inside ignored/unversioned/symlinked nested WCs are merged into",
    "  the status sections; c commits once per working copy.",
    "",
    "Log",
    "  j/k      navigate revisions      Tab      cycle panes",
    "  <CR>     focus details           P        file→WC scope / parent WC",
    "  u        update working copy     S        open log for a path",
    "  /        search history          c        clear search",
    "  l        search/load older       r        reload",
    "  R        reverse-merge revision  gf       reverse-merge selected file",
    "  y        yank revision           ?        help",
    "  q        close",
    "  Rows: ↑ newer than base · ● inferred base row; both color-coded.",
    "  Search: svn glob syntax (? * [abc]), case-insensitive; matches author,",
    "  date, message text and changed paths; searches older windows on demand.",
    "",
    "Commit",
    "  <C-s>    submit                 q        cancel",
    "  gh       recent messages (server + local); j/k · <CR> · q",
    "",
    "Properties view (:SvnProps, p, or Property changes <CR>)",
    "  <CR>/e   edit value              a       add property",
    "  x        delete property          r       reload",
    "  <C-s>    apply propset (in value) q       cancel edit / close",
    "",
    "Blame / line commit (global across file buffers in SVN working copies)",
    "  :SvnBlame  off → current line → whole file annotations",
    "  :SvnLineCommit  open the commit for the current line (works even with blame off)",
    "  No file-buffer keys are installed; map <Plug>(svn-line-commit) yourself.",
    "",
    "Signs (versioned files in SVN working copies; no default file-buffer keys)",
    "  Suggested: ]c / [c next/prev hunk    <leader>gp preview hunk",
    "  <leader>gr reset hunk                <leader>gR reset buffer to BASE",
    "  <Plug>(svn-hunk-next/-prev/-preview/-reset), <Plug>(svn-buffer-reset)",
    "  :SvnSigns [signs|numhl|linehl] [on|off|toggle]",
    "  :SvnSignsRefresh   re-fetch BASE and redraw",
    "",
    "Conflict merge",
    "  <C-s>    save merged file       s        save & resolve (accept working)",
    "  1/2/3    accept mine/base/theirs  [x/]x   previous/next marker",
    "  q        close (confirm if unsaved)",
    "",
    "Suggested example mappings (not set by default)",
    "  <leader>gv workbench   <leader>gl file log",
    "  <leader>gL WC/external root log   <leader>gD directory log",
    "  <leader>gb blame       <leader>gu update",
    "",
    "q / ? / <Esc> close this help",
  },
}

function M.open(kind)
  kind = kind or "all"
  local lines = help[kind] or help.all
  local buf = render.scratch("help", { readonly = true, filetype = "svnhelp" })
  render.set_buffer(buf, render.build_lines(lines))

  local max_width = math.max(20, vim.o.columns - 4)
  local width = 0
  for _, l in ipairs(lines) do width = math.max(width, vim.fn.strdisplaywidth(l)) end
  width = math.min(math.max(width + 2, 40), max_width)
  local height = math.min(#lines, math.max(3, vim.o.lines - 4))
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
    title = " opensvn help · q close ",
  })
  vim.api.nvim_set_option_value("wrap", true, { win = win })
  local function close() vim.api.nvim_win_close(win, true) end
  for _, lhs in ipairs { "q", "?", "<Esc>" } do
    vim.keymap.set("n", lhs, close, { buffer = buf, silent = true })
  end
  return win
end

return M
