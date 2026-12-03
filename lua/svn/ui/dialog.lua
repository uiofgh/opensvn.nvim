local M = {}

function M.confirm(title, details, confirm_label, cb)
  local prompt = title
  if details and details ~= "" then prompt = prompt .. " — " .. details end
  vim.ui.select({ confirm_label, "Cancel" }, { prompt = prompt }, function(choice)
    cb(choice == confirm_label)
  end)
end

function M.select(items, prompt, cb)
  vim.ui.select(items, { prompt = prompt }, cb)
end

return M
