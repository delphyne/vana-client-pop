-- Claiming: how far an action reaches, and the names of the spells and job abilities. Pure Lua (no client API), so
-- test/ runs it outside the client; init.lua hands in res.spell and res.ability.
local M = {}

-- Job abilities' range codes by lower-case name, from Windower's resources (tools/make-ranges.py): the game's
-- ability records as vana-client reads them carry no range.
M.ABILITY_RANGES = require("lib.ability_ranges")

-- Yalms per unit of a spell's range code, as measured in game for the DistancePlus addon (the Windower addon's
-- table). An action reaches code * multiplier yalms plus both model sizes. Code 12 is the usual spell range, about
-- 20 yalms; 2 to 4 are melee-ish. Self-targeted actions carry 0 and are not in the table.
M.RANGE_MULTIPLIER = {
  [2] = 1.55, [3] = 1.490909, [4] = 1.44, [5] = 1.377778, [6] = 1.30,
  [7] = 1.15, [8] = 1.25, [9] = 1.377778, [10] = 1.45, [11] = 1.454545,
  [12] = 1.666667,
}

-- Where to look in the game's tables: spells by id, and job abilities, which start at 512 (0x200).
M.SPELLS = { 1, 1023 }
M.ABILITIES = { 512, 1023 }
-- res.ability's kind for a job ability.
M.JOB_ABILITY = 1

-- An action's own reach in yalms before model sizes, or nil when its range code is missing or not in the table.
function M.action_reach(action)
  local code = action and action.range
  local multiplier = code and M.RANGE_MULTIPLIER[code]
  return multiplier and code * multiplier or nil
end

-- The reach to claim from, before model sizes: `range` (the Claim Range setting) unless it is -1, else the action's
-- own. Returns the reach (nil when neither is known) and where it came from: "claim_range" or "ability".
function M.reach(range, action)
  if range >= 0 then
    return range, "claim_range"
  end
  local reach = M.action_reach(action)
  return reach, reach and "ability" or nil
end

function M.reach_text(range, action)
  local reach, source = M.reach(range, action)
  if reach then
    return ("%.1f yalms plus model sizes (%s)"):format(reach, source == "ability" and "ability's own range" or "claim_range")
  elseif action then
    return "unknown; set claim_range"
  end
  return "ability's own range"
end

-- An index of the spells and job abilities by lower-case name: { [name] = { kind = "spell" | "ability", id, name,
-- range } }. `spell(id)` and `ability(id)` are res.spell and res.ability; `pause()` is called every `every` ids so
-- a long read is spread over frames. Empty while the game's tables are still loading.
function M.index(spell, ability, pause, every)
  every = every or 128
  local out, n = {}, 0
  local function step()
    n = n + 1
    if pause and n % every == 0 then pause() end
  end
  for id = M.SPELLS[1], M.SPELLS[2] do
    local s = spell(id)
    if s and s.name and s.name ~= "" then
      out[s.name:lower()] = out[s.name:lower()] or { kind = "spell", id = id, name = s.name, range = s.range }
    end
    step()
  end
  for id = M.ABILITIES[1], M.ABILITIES[2] do
    local a = ability(id)
    if a and a.kind == M.JOB_ABILITY and a.name and a.name ~= "" then
      out[a.name:lower()] = out[a.name:lower()] or
        { kind = "ability", id = id, name = a.name, range = M.ABILITY_RANGES[a.name:lower()] }
    end
    step()
  end
  return out
end

-- Whether the claim settings can be used: the action (or nil when claiming is off) and, when they cannot, why.
--   name   the Claim setting ("" or "off" for none)
--   target the Target setting ("off", "exact", "command")
--   range  the Claim Range setting
function M.resolve(index, name, target, range)
  if not name or name == "" or name:lower() == "off" then
    return nil
  end
  if target == "off" then
    return nil, ("claim is set to %s but target is off; claiming disabled."):format(name)
  end
  local action = index[name:lower()]
  if not action then
    return nil, ('No spell or job ability called "%s"; claiming disabled.'):format(name)
  end
  if range < 0 and not M.action_reach(action) then
    return nil, ("%s has no known range and claim_range is -1; claiming disabled."):format(action.name)
  end
  return action
end

return M
