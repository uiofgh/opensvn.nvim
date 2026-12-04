local render = require "svn.ui.render"

local M = {}

local help = {
  workbench = {
    "opensvn workbench",
    "",
    "<Space>  select / deselect        S / gS  select all / clear",
    "<CR>     open file / merge conflict",
    "d / Tab  focus diff pane         r       refresh",
    "u        update                   U       check remote",
    "c        commit selection         a       svn add selected",
    "x        svn rm selected missing  R       revert selected",
    "L        log view                 za/zc/zo/zM/zR  folds",
    "?        help                     q       close",
  },
  log = {
    "opensvn log",
    "",
    "j/k      navigate revisions       Tab     cycle panes",
    "t        toggle file/WC scope     l       load older revisions",
    "R        reverse-merge revision   gf      reverse-merge selected file",
    "y        yank revision            ?       help",
    "q        close",
  },
  commit = {
    "opensvn commit",
    "",
    "<C-s>    submit commit            q       cancel",
    "gh       insert recent message    ?       help",
  },
  blame = {
    "opensvn blame",
    "",
    ":SvnBlame  cycle off → current line → whole file",
    "           (applies to all file buffers in an SVN working copy)",
    "gB         open commit of the annotated line (configurable)",
  },
  conflict = {
    "opensvn conflict merge",
    "",
    "<C-s>    save merged file         s       save & resolve (accept working)",
    "1/2/3    accept mine/base/theirs  [x/]x   previous/next marker",
    "q        close (confirm if unsaved)",
  },
}

function M.open(kind)
  local lines = help[kind] or { "opensvn help", "", "See :help opensvn.nvim" }
  local buf = render.scratch("help", { readonly = true })
  render.set_buffer(buf, render.build_lines(lines))
  local width = 0
  for _, l in ipairs(lines) do width = math.max(width, vim.fn.strdisplaywidth(l)) end
  width = math.min(math.max(width + 2, 40), vim.o.columns - 4)
  local row = math.max(math.floor((vim.o.lines - #lines) / 2) - 1, 0)
  local col = math.max(math.floor((vim.o.columns - width) / 2), 0)
  local win = vim.api.nvim_open_win(buf, true, {
    relative = "editor",
    width = width,
    height = #lines,
    row = row,
    col = col,
    style = "minimal",
    border = "rounded",
    title = " opensvn help ",
  })
  vim.keymap.set("n", "q", function() vim.api.nvim_win_close(win, true) end, { buffer = buf })
  vim.keymap.set("n", "<Esc>", function() vim.api.nvim_win_close(win, true) end, { buffer = buf })
  return win
end

return M
