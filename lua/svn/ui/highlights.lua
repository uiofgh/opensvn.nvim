local M = {}

local links = {
  SvnModified = "Changed",
  SvnAdded = "Added",
  SvnDeleted = "Removed",
  SvnReplaced = "Changed",
  SvnConflict = "DiagnosticError",
  SvnUnversioned = "Comment",
  SvnExternal = "Number",
  SvnMissing = "DiagnosticWarn",
  SvnHeader = "Title",
  SvnDirectory = "Directory",
  SvnRevision = "Number",
  SvnAuthor = "Identifier",
  SvnDate = "Comment",
  SvnSelected = "CursorLine",
  SvnBlame = "Comment",
  SvnBlameLocal = "DiagnosticInfo",
  SvnDiffAdd = "DiffAdd",
  SvnDiffDelete = "DiffDelete",
  SvnDiffHunk = "DiffText",
  SvnWinBarActive = "WinBar",
  SvnWinBarInactive = "WinBarNC",
  SvnConflictMarker = "DiagnosticError",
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
}

-- Log rows use high-contrast derived colors: a bright foreground + bold from
-- the colorscheme's Added/Changed groups on top of the tinted diff background,
-- instead of relying on the (often muted) Visual/DiffAdd backgrounds alone.
local derived = {
  SvnLogBase = { bg_from = "DiffChange", fg_from = "Changed" },
  SvnLogRemote = { bg_from = "DiffAdd", fg_from = "Added" },
}

local function apply_derived(user_highlights)
  for name, spec in pairs(derived) do
    local override = user_highlights and user_highlights[name]
    if override then
      vim.api.nvim_set_hl(0, name, override)
    else
      local bg = vim.api.nvim_get_hl(0, { name = spec.bg_from, link = false })
      local fg = vim.api.nvim_get_hl(0, { name = spec.fg_from, link = false })
      vim.api.nvim_set_hl(0, name, {
        bg = bg.bg,
        ctermbg = bg.ctermbg,
        fg = fg.fg or bg.fg,
        ctermfg = fg.ctermfg or bg.ctermfg,
        bold = true,
      })
    end
  end
end

local function apply(user_highlights)
  for name, target in pairs(links) do
    local override = user_highlights and user_highlights[name]
    if override then
      vim.api.nvim_set_hl(0, name, override)
    else
      vim.api.nvim_set_hl(0, name, { link = target })
    end
  end
  apply_derived(user_highlights)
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

return M
