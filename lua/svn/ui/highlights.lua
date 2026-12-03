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
}

function M.setup(user_highlights)
  for name, target in pairs(links) do
    local override = user_highlights and user_highlights[name]
    if override then
      vim.api.nvim_set_hl(0, name, override)
    else
      vim.api.nvim_set_hl(0, name, { link = target, default = true })
    end
  end
end

return M
