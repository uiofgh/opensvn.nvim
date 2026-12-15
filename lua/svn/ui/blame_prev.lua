local M = {}

---Map a 1-based line in `from_lines` to the corresponding line in `to_lines`.
---@param from_lines string[]
---@param to_lines string[]
---@param row integer
---@return integer
function M.map_line(from_lines, to_lines, row)
  local n_from, n_to = #from_lines, #to_lines
  if n_from == 0 or n_to == 0 then return 1 end
  row = math.max(1, math.min(row or 1, n_from))
  local hunks = vim.diff(table.concat(from_lines, "\n"), table.concat(to_lines, "\n"), { result_type = "indices" })
  local delta = 0
  for _, h in ipairs(hunks) do
    local start_a, count_a, start_b, count_b = h[1], h[2], h[3], h[4]
    if row < start_a then break end
    if count_a > 0 and row < start_a + count_a then
      return math.max(1, math.min(start_b, n_to))
    end
    delta = delta + (count_b - count_a)
  end
  return math.max(1, math.min(row + delta, n_to))
end

return M
