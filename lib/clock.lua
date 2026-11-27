-- The on-screen timer's text and colour. Pure Lua (no client API), so test/ runs it outside the client.
local M = {}

M.COLOURS = {
  normal = { 255, 255, 255 },
  warn = { 255, 220, 0 },
  alert = { 255, 140, 0 },
  late = { 255, 60, 60 },
  found = { 80, 160, 255 },
}

-- "mm:ss", or "h:mm:ss" from an hour.
function M.format(seconds)
  local h = seconds // 3600
  local m = seconds % 3600 // 60
  local s = seconds % 60
  if h > 0 then
    return ("%d:%02d:%02d"):format(h, m, s)
  end
  return ("%02d:%02d"):format(m, s)
end

-- The text: elapsed, or elapsed against the expected time.
function M.text(seconds, expected)
  if expected then
    return ("%s / %s"):format(M.format(seconds), M.format(expected))
  end
  return M.format(seconds)
end

-- The phase of a countdown with `remaining` seconds left (nil: no expected time): "normal", then "warn" within
-- `warn` seconds, "alert" within `alert`, and "late" from the expected time on.
function M.phase(remaining, warn, alert)
  if not remaining or remaining > warn then
    return "normal"
  elseif remaining > alert then
    return "warn"
  elseif remaining > 0 then
    return "alert"
  end
  return "late"
end

-- Whether to beep at this second: through the alert window, not once the pop is late.
function M.beep(remaining, alert)
  return remaining ~= nil and remaining > 0 and remaining <= alert
end

return M
