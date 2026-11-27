-- The //pop command's words, and the targets they name. Pure Lua (no client API), so test/ runs it outside the client.
--
-- A target ("query") is { index = <number> } or { name = <lower-case wildcard pattern> }. Once the other half of the
-- mob is known (an index's name, a name's index) it is kept in query.known = { Index, Name } and every message shows
-- both; matching always uses what was typed, and a name query loses `known` again if it fits more than one mob.
local M = {}

-- The settings the Windower addon set from the command line. Settings are read-only from Lua (the player sets them
-- on the Extras page or with /lua set), so each word shows its value and says where it is set.
M.SHOWN = {
  scan_delay = true, status_delay = true, timeout = true, track = true, target = true, claim = true,
  claim_range = true, claim_delay = true, loop = true, alert = true, countdown = true, timer = true,
}

-- The words of a line, as the client splits them at spaces, joined again and split as Windower's command line did:
-- at spaces, with double quotes holding a name with spaces together ("Valkurm Emperor").
function M.tokens(words)
  local line = table.concat(words, " ")
  local out, i = {}, 1
  while i <= #line do
    local c = line:sub(i, i)
    if c:match("%s") then
      i = i + 1
    elseif c == '"' then
      local close = line:find('"', i + 1, true) or (#line + 1)
      out[#out + 1] = line:sub(i + 1, close - 1)
      i = close + 1
    else
      local stop = line:find('[%s"]', i) or (#line + 1)
      out[#out + 1] = line:sub(i, stop - 1)
      i = stop
    end
  end
  return out
end

-- An index needs the 0x prefix, so names that look like hex ("beef") stay names.
function M.parse_index(word)
  local hex = word and word:lower():match("^0x(%x+)$")
  local index = hex and tonumber(hex, 16)
  if not index or index <= 0 or index > 0xFFFF then
    return nil
  end
  return index
end

-- The command as a request:
--   { kind = "help" } | { kind = "stop" } | { kind = "show", what = <setting word> } | { kind = "timer_reset" }
--   | { kind = "search", queries = { {index=} | {name=}, ..., expected = <seconds>? } }
--   | { kind = "error", message = <text> }
function M.parse(words)
  local args = M.tokens(words or {})
  local first = args[1] and args[1]:lower()
  if not first or first == "help" then
    return { kind = "help" }
  elseif first == "stop" or first == "end" then
    return { kind = "stop" }
  elseif first == "timer" and args[2] and args[2]:lower() == "reset" then
    return { kind = "timer_reset" }
  elseif M.SHOWN[first] then
    return { kind = "show", what = first }
  end
  -- A trailing whole number is the seconds until the pop is expected (never a name).
  local expected
  if #args > 1 and args[#args]:match("^%d+$") then
    expected = tonumber(table.remove(args))
    if expected <= 0 then
      return { kind = "error", message = "Expected pop time must be a positive number of seconds." }
    end
  end
  local queries = { expected = expected }
  for i, word in ipairs(args) do
    local index = M.parse_index(word)
    queries[i] = index and { index = index } or { name = word:lower() }
  end
  return { kind = "search", queries = queries }
end

-- A wildcard pattern (* any run of characters, ? one character) as an anchored Lua pattern.
function M.pattern(wildcard)
  local out = wildcard:gsub("[%^%$%(%)%%%.%[%]%+%-]", "%%%0"):gsub("%*", ".*"):gsub("%?", ".")
  return "^" .. out .. "$"
end

-- Whether a scan entry ({ Index }, with its name) is what the query asks for.
function M.matches(query, index, name)
  if query.index then
    return index == query.index
  end
  query.pattern = query.pattern or M.pattern(query.name)
  return name:lower():match(query.pattern) ~= nil
end

-- "Name [0x00F8]" for a table with Name and Index.
function M.label(mob)
  return ("%s [0x%04X]"):format(mob.Name, mob.Index)
end

function M.describe(query)
  if query.known then
    return M.label(query.known)
  elseif query.index then
    return ("0x%04X"):format(query.index)
  end
  return query.name
end

function M.learn(query, index, name)
  if not query.known and name and name ~= "" and name ~= "?" then
    query.known = { Index = index, Name = name }
  end
end

function M.describe_all(queries)
  local parts = {}
  for i, query in ipairs(queries) do
    parts[i] = M.describe(query)
  end
  return table.concat(parts, ", ")
end

-- The queries as an English list: "A", "A or B", "A, B, or C".
function M.describe_list(queries, conjunction)
  local parts = {}
  for i, query in ipairs(queries) do
    parts[i] = M.describe(query)
  end
  if #parts <= 1 then
    return parts[1] or ""
  elseif #parts == 2 then
    return ("%s %s %s"):format(parts[1], conjunction, parts[2])
  end
  return ("%s, %s %s"):format(table.concat(parts, ", ", 1, #parts - 1), conjunction, parts[#parts])
end

return M
