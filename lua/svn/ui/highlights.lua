local M = {}

local links = {
  SvnModified = "Changed",
  SvnAdded = "Added",
  SvnDeleted = "Removed",
  SvnReplaced = "Changed",
  SvnConflict = "DiagnosticError",
  SvnUnversioned = "Comment",
  SvnMissing = "DiagnosticWarn",
  SvnHeader = "Title",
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
  SvnLogBase = "Special",
  SvnLogRemote = "DiagnosticInfo",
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

return M
