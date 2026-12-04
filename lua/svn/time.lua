local M = {}

---Format an SVN XML timestamp (UTC ISO-8601) in local time.
---@param iso string|nil e.g. "2026-12-04T02:35:12.715542Z"
---@param fmt string|nil os.date format (default "%Y-%m-%d %H:%M")
---@return string
function M.format(iso, fmt)
  if not iso or iso == "" then return "" end
  local y, mo, d, h, mi, s = iso:match "^(%d+)-(%d+)-(%d+)T(%d+):(%d+):(%d+)"
  if not y then return iso:sub(1, 16) end
  local utc_as_local = os.time {
    year = tonumber(y),
    month = tonumber(mo),
    day = tonumber(d),
    hour = tonumber(h),
    min = tonumber(mi),
    sec = tonumber(s),
    isdst = false,
  }
  if not utc_as_local then return iso:sub(1, 16) end
  -- os.time() read the UTC fields as local wall-clock time; shift by the local
  -- UTC offset to recover the real instant, then render it in local time.
  local offset = os.difftime(utc_as_local, os.time(os.date("!*t", utc_as_local)))
  return os.date(fmt or "%Y-%m-%d %H:%M", utc_as_local + offset)
end

return M
