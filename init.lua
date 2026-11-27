-- Pop: watches for a monster to spawn with Wide Scan, says the moment it appears, and keeps an eye on it until it
-- dies. A port of the Windower addon pop (github.com/delphyne/pop) to vana-client.
--
-- The command words, the target matching, the Wide Scan packets, the claim reach and the timer's text live in lib/
-- (plain Lua, tested under test/); this file is the glue to the client: actions.scan / track / untrack for Wide
-- Scan, packet hooks for its results, game.entity for the found mob, actions.target and actions.cast / ability to
-- target and claim it, a HUD text for the timer, audio for the chime, settings for the options, chat for the output.
local query = require("lib.query")
local scan = require("lib.scan")
local claim = require("lib.claim")
local clock = require("lib.clock")

local PREFIX = "[pop] "
-- The chat modes whose colours the lines take: the Windower logger's log and error colours.
local COLOUR, ERROR = 207, 167

local function say(line)
  chat.add(PREFIX .. line, { colour = COLOUR })
end

local function warn(line)
  chat.add(PREFIX .. line, { colour = ERROR })
end

local function get(key)
  return settings.get(key)
end

-- The Target setting as the addon's words: "off", "exact" (the entity: what the addon's packet mode did) or "command".
local function target_mode()
  return tostring(get("target")):lower()
end

--------------------------------------------------------------------------------------------------------------------
-- The on-screen timer: a HUD text, dragged to move it (the place is kept in storage.account).
--------------------------------------------------------------------------------------------------------------------

local TIMER = "timer"
-- Seconds the frozen time stays on screen after a find.
local FOUND_SECONDS = 5

local t = {
  started = nil,  -- os.time() when the search started; nil while the timer is hidden
  running = false, -- counting; false once frozen at the find
  shown = nil,    -- the last whole second drawn
  expected = nil, -- the seconds until the pop is expected, or nil
  colour = nil,   -- the colour drawn
  serial = 0,     -- bumped on every start and freeze, so a stale hide does nothing
  x = nil, y = nil,
}

local function timer_place()
  local pos = storage.account.timer
  if type(pos) == "table" and tonumber(pos.x) and tonumber(pos.y) then
    t.x, t.y = pos.x, pos.y
  else
    local s = hud.screen()
    t.x, t.y = math.floor(s.width / 2), math.floor(s.height / 3)
  end
  hud.set(TIMER, { x = t.x, y = t.y })
end

local function timer_colour(colour)
  if colour ~= t.colour then
    t.colour = colour
    hud.set(TIMER, { colour = colour })
  end
end

local function timer_draw(seconds)
  t.shown = seconds
  hud.set(TIMER, { text = clock.text(seconds, t.expected) })
end

local function timer_show(on)
  hud.set(TIMER, { visible = on and get("timer") and t.started ~= nil or false })
end

local function timer_start(expected)
  t.serial = t.serial + 1
  t.started, t.expected, t.running = os.time(), expected, true
  timer_draw(0)
  timer_colour(clock.COLOURS[clock.phase(expected, get("countdown_warn"), get("countdown_alert"))])
  timer_place()
  timer_show(true)
end

local function timer_hide()
  t.running, t.started = false, nil
  timer_show(false)
end

-- Stop counting, turn blue, and hide after FOUND_SECONDS.
local function timer_freeze()
  if t.started then
    timer_draw(os.time() - t.started)
  end
  t.running = false
  timer_colour(clock.COLOURS.found)
  t.serial = t.serial + 1
  local serial = t.serial
  timer.after(FOUND_SECONDS, function()
    if serial == t.serial then
      hud.set(TIMER, { visible = false })
    end
  end)
end

local function play(file)
  local ok, err = pcall(audio.play, file)
  if not ok then
    log.warn("pop: " .. tostring(err))
  end
end

events.on("frame", function()
  if not t.running then
    return
  end
  local seconds = os.time() - t.started
  if seconds == t.shown then
    return
  end
  timer_draw(seconds)
  if t.expected then
    local remaining = t.expected - seconds
    local alert = get("countdown_alert")
    timer_colour(clock.COLOURS[clock.phase(remaining, get("countdown_warn"), alert)])
    if get("countdown") and clock.beep(remaining, alert) then
      play("sounds/countdown.wav")
    end
  end
end)

hud.text(TIMER, {
  text = "", size = 1.25, align = "center", font = "bold", colour = clock.COLOURS.normal,
  bg = { 0, 0, 0, 128 }, visible = false, tip = "Drag to move; //pop timer reset puts it back.",
})

local drag_from
hud.on(TIMER, function(_, e)
  if e.button ~= "left" then
    return
  elseif e.kind == "drag_start" then
    drag_from = { t.x or 0, t.y or 0 }
  elseif (e.kind == "drag" or e.kind == "drag_end") and drag_from then
    t.x, t.y = drag_from[1] + e.dx, drag_from[2] + e.dy
    hud.set(TIMER, { x = t.x, y = t.y })
    if e.kind == "drag_end" then
      storage.account.timer = { x = t.x, y = t.y }
      storage.save()
      drag_from = nil
    end
  end
end)

--------------------------------------------------------------------------------------------------------------------
-- Wide Scan: the results and the tracked entity, from the server's packets (hooks run inline and only record).
--------------------------------------------------------------------------------------------------------------------

-- The current scan list (NPCs and monsters), and how many lists have ended: a scan is answered when that changes.
local list, ended = {}, 0
-- The mob being tracked: its index, its position from the server's tracking packet (sent at any range), whether
-- the server has confirmed the track, and whether it has dropped it since.
local track = { index = nil, pos = nil, confirmed = false, lost = false }

local function track_reset(index)
  track.index, track.pos, track.confirmed, track.lost = index, nil, false, false
end

-- Without packets.read the hooks cannot be added; the mod still loads, and a search says what to grant.
local hooked, hook_error = pcall(function()
  packets.on_in(scan.ENTRY, function(p)
    if p.injected then return end
    local e = scan.entry(p.data)
    if e and e.kind ~= scan.PC then
      list[#list + 1] = e
    end
  end)

  packets.on_in(scan.STATE, function(p)
    if p.injected then return end
    local state = scan.state(p.data)
    if state == scan.LIST_START then
      list = {}
    elseif state == scan.LIST_END then
      ended = ended + 1
    end
  end)

  -- As the client keeps its own track: state 1 for our index updates it; any other state for it, or index 0, ends it.
  packets.on_in(scan.POSITION, function(p)
    if p.injected or not track.index then return end
    local u = scan.position(p.data)
    if not u then return end
    if u.index ~= 0 and u.index == track.index and u.state == scan.TRACKED then
      track.pos, track.confirmed = u.pos, true
    elseif (u.index == 0 or u.index == track.index) and track.confirmed then
      track.lost = true
    end
  end)
end)

-- The zone's names by index (the Wide Scan names, also of mobs not spawned or out of range): game.npc_names is by
-- server id, whose low 12 bits are the index.
local function names_by_index()
  local out = {}
  for id, name in pairs(game.npc_names()) do
    out[id & 0xFFF] = name
  end
  return out
end

--------------------------------------------------------------------------------------------------------------------
-- Claiming: the action named by the Claim setting, looked up in the game's spells and job abilities.
--------------------------------------------------------------------------------------------------------------------

local action_index
local function actions_by_name()
  if not action_index or next(action_index) == nil then
    action_index = claim.index(res.spell, res.ability, sleep_frames)
  end
  return action_index
end

-- The claim action, or nil (with a message when the settings cannot be used as they stand).
local function claim_action()
  local name = get("claim")
  if not name or name == "" or name:lower() == "off" then
    return nil
  end
  return claim.resolve(actions_by_name(), name, target_mode(), get("claim_range"))
end

--------------------------------------------------------------------------------------------------------------------
-- The search and the tracking: one coroutine (a timer handler) per search; sleep and wait_until are its waits.
-- `gen` changes on every start and stop, and a search that sees it changed ends at its next wait.
--------------------------------------------------------------------------------------------------------------------

local CANCELLED = setmetatable({}, { __tostring = function() return "cancelled" end })
local gen = 0
local active = false
-- The claim action of the running search, and when it last tried.
local claiming, last_claim = nil, 0

local function check(g)
  if g ~= gen then
    error(CANCELLED, 0)
  end
end

local function pause(g, seconds)
  sleep(seconds)
  check(g)
end

-- A fresh Wide Scan. Returns true once the list has ended, false when it did not within the Timeout setting.
local function do_scan(g)
  if track.index then
    actions.untrack()
    track_reset(nil)
  end
  local before = ended
  actions.scan()
  wait_until(function() return g ~= gen or ended ~= before end, get("timeout"))
  check(g)
  return ended ~= before
end

local function timed_out()
  warn(("Scan timed out after %g seconds."):format(get("timeout")))
end

local function in_scan(index)
  for _, e in ipairs(list) do
    if e.Index == index then
      return true
    end
  end
  return false
end

local function resolve_indices(queries)
  local names
  for _, q in ipairs(queries) do
    if q.index and not q.known then
      names = names or names_by_index()
      query.learn(q, q.index, names[q.index])
    end
  end
end

local function find_matches(q)
  local names = names_by_index()
  local found = {}
  for _, e in ipairs(list) do
    local name = names[e.Index] or (e.Name ~= "" and e.Name) or "?"
    if query.matches(q, e.Index, name) then
      found[#found + 1] = { Index = e.Index, Name = name }
    end
  end
  return found
end

-- Each query, in order, against the scan list. Returns the mob found, or nil and true when the search is over
-- anyway (a name fitting several mobs).
local function track_first_match(queries)
  for _, q in ipairs(queries) do
    local found = find_matches(q)
    if #found == 1 then
      local mob = found[1]
      query.learn(q, mob.Index, mob.Name)
      if get("track") then
        say("Tracking: " .. query.label(mob))
        track_reset(mob.Index)
        actions.track(mob.Index)
      else
        say("Found: " .. query.label(mob))
      end
      timer_freeze()
      if get("alert") then
        play("sounds/found.wav")
      end
      last_claim = 0
      return mob
    elseif #found > 1 then
      -- A name that fits several mobs is not one mob: an index it learned from one match no longer names it.
      q.known = nil
      say(("Multiple matches found for %s; begin again using one of the following indices"):format(query.describe(q)))
      table.sort(found, function(a, b) return a.Index < b.Index end)
      for _, mob in ipairs(found) do
        say(("- %-16s [0x%04X]"):format(mob.Name, mob.Index))
      end
      timer_hide()
      return nil, true
    end
  end
  return nil, false
end

-- Whether an entity is loaded and can be targeted (Windower's valid_target).
local function loaded(e)
  return e ~= nil and e.targetable
end

-- Whether the entity reads as dead. The reading is trusted while it is loaded, or once it was seen alive.
local function is_dead(e, seen_alive)
  local dead = e.hpp == 0 or e.status == 2 or e.status == 3
  return dead and (loaded(e) or seen_alive) or false
end

-- Yalms to the tracked mob: from the server's tracking position (any range), else from its entity.
local function distance_to(e)
  local me = game.player()
  if me and track.pos then
    local dx, dy, dz = track.pos.x - me.pos.x, track.pos.y - me.pos.y, track.pos.z - me.pos.z
    return math.sqrt(dx * dx + dy * dy + dz * dz)
  end
  if loaded(e) then
    return e.distance
  end
  return nil
end

local function claim_text(e)
  if e.claim == 0 then
    return "Unclaimed"
  elseif e.claim == game.player().id then
    return "Claimed by you"
  end
  local who = game.entity(e.claim)
  return "Claimed by " .. (who and who.name or ("ID %d"):format(e.claim))
end

local function status_line(mob, seen_alive)
  local e = game.entity(mob.Index)
  local distance = distance_to(e)
  local parts = { distance and ("%d yalms"):format(math.floor(distance + 0.5)) or "distance unknown" }
  if e and is_dead(e, seen_alive) then
    parts[#parts + 1] = "HP 0% (dead)"
  elseif loaded(e) then
    parts[#parts + 1] = ("HP %d%%"):format(e.hpp)
    parts[#parts + 1] = claim_text(e)
  else
    parts[#parts + 1] = "out of range"
  end
  return ("%s: %s"):format(query.label(mob), table.concat(parts, " | "))
end

-- Put the cursor on the mob, per the Target setting. Only while it is loaded. True once it is the current target.
local function target_mob(index)
  local mode = target_mode()
  if mode == "off" then
    return false
  end
  local e = game.entity(index)
  if not loaded(e) or is_dead(e) then
    return false
  end
  if game.player().target == e.id then
    return true
  end
  if mode == "command" then
    commands.run("/target " .. e.name)
  else
    actions.target(e.id)
  end
  return false
end

-- Use the claim action on the targeted mob while it is alive, unclaimed and within reach, at most once per Claim
-- Delay.
local function claim_mob(index)
  if not claiming then
    return
  end
  local e = game.entity(index)
  if not loaded(e) or is_dead(e) or e.claim ~= 0 then
    return
  end
  local reach = claim.reach(get("claim_range"), claiming)
  if not reach then
    return
  end
  local me = game.entity_by_tag("me")
  reach = reach + (me and me.hitbox or 0) + (e.hitbox or 0)
  if e.distance > reach or os.time() - last_claim < get("claim_delay") then
    return
  end
  last_claim = os.time()
  say(("Attempting to claim %s with %s."):format(e.name, claiming.name))
  if claiming.kind == "spell" then
    actions.cast(claiming.id, e.id)
  else
    actions.ability(claiming.id, e.id)
  end
end

local function target_and_claim(index)
  if target_mob(index) then
    claim_mob(index)
  end
end

local function end_tracking(reason)
  say(reason)
  track_reset(nil)
  actions.untrack()
end

-- After a find with tracking on: report changes every Status Delay until the mob dies or the server drops the track.
local function monitor(g, mob)
  local last_line
  local seen_alive = false
  while true do
    local e = game.entity(mob.Index)
    if loaded(e) and e.hpp > 0 then
      seen_alive = true
    end
    local line = status_line(mob, seen_alive)
    if line ~= last_line then
      say(line)
      last_line = line
    end
    if e and is_dead(e, seen_alive) then
      end_tracking(("%s has died; tracking stopped."):format(query.label(mob)))
      return
    end
    if track.lost then
      end_tracking(("Lost track of %s (dead, despawned or out of range)."):format(query.label(mob)))
      return
    end
    target_and_claim(mob.Index)
    pause(g, get("status_delay"))
  end
end

-- Rescan every Status Delay until the mob has left the list (dead or despawned). False when a scan timed out.
-- `quiet` says nothing (waiting out a corpse the monitor already reported).
local function watch(g, mob, quiet)
  if not quiet then
    say(("Waiting for %s to die or despawn."):format(query.label(mob)))
  end
  while true do
    pause(g, get("status_delay"))
    if not do_scan(g) then
      timed_out()
      return false
    end
    if not in_scan(mob.Index) then
      if not quiet then
        say(("%s is gone (dead or despawned)."):format(query.label(mob)))
      end
      return true
    end
    target_and_claim(mob.Index)
  end
end

local function search(g, queries)
  local problem
  claiming, problem = claim_action()
  check(g)
  if problem then
    warn(problem)
  end
  resolve_indices(queries)
  say(("Searching for %s..."):format(query.describe_all(queries)))
  local announced = false
  -- The first scan of a search, and of each looped restart, goes at once.
  local scan_now = true
  while true do
    if not scan_now then
      pause(g, get("scan_delay"))
    end
    scan_now = false
    if not do_scan(g) then
      timed_out()
      timer_hide()
      return
    end
    -- The zone's names may have come in since the last try.
    resolve_indices(queries)
    local mob, done = track_first_match(queries)
    if mob then
      local gone
      if get("track") then
        monitor(g, mob)
        -- A corpse stays in the list until it despawns: wait for that, or the next search would find it again.
        gone = not get("loop") or watch(g, mob, true)
      else
        gone = watch(g, mob)
      end
      if not gone then
        timer_hide()
        return
      elseif not get("loop") then
        return
      end
      say(("Looping: searching for %s again."):format(query.describe_all(queries)))
      timer_start(queries.expected)
      announced = false
      scan_now = true
    elseif done then
      return
    elseif not announced then
      local what = #queries == 1 and (query.describe(queries[1]) .. " not found")
        or ("None of " .. query.describe_list(queries, "or") .. " found")
      say(("%s, rescanning every %gs. //pop stop to cancel."):format(what, get("scan_delay")))
      announced = true
    end
  end
end

local function start(queries)
  if not hooked then
    warn("Pop reads Wide Scan from the server's packets: grant it packets.read (the mod's Permissions tab, or "
      .. "/lua grant pop packets.read), then /lua reload pop.")
    log.warn("pop: " .. tostring(hook_error))
    return
  end
  if active then
    say("Replacing the search in progress.")
  end
  gen = gen + 1
  local g = gen
  active = true
  track_reset(nil)
  timer_start(queries.expected)
  timer.after(0, function()
    local ok, err = pcall(search, g, queries)
    if g == gen then
      active = false
    end
    if not ok and err ~= CANCELLED then
      warn("Search stopped: " .. tostring(err))
      if g == gen then
        timer_hide()
      end
    end
  end)
end

-- Stop the search. `untrack`: also end Wide Scan tracking (not on a zone change, which loses it anyway).
local function stop(untrack)
  gen = gen + 1
  active = false
  timer_hide()
  if untrack and track.index then
    actions.untrack()
  end
  track_reset(nil)
end

events.on("zone_change", function()
  list = {}
  if active then
    stop(false)
    say("Zoned; stopped.")
  end
end)

--------------------------------------------------------------------------------------------------------------------
-- The commands
--------------------------------------------------------------------------------------------------------------------

local HINT = "Change it on the mod's Extras page (/lua settings pop), or /lua set pop %s <value>."

local function onoff(v)
  return v and "on" or "off"
end

local SHOW = {
  scan_delay = function() return ("Delay between widescans: %gs"):format(get("scan_delay")) end,
  status_delay = function() return ("Delay between status checks: %gs"):format(get("status_delay")) end,
  timeout = function() return ("Scan timeout: %gs"):format(get("timeout")) end,
  claim_delay = function() return ("Delay between claim attempts: %gs"):format(get("claim_delay")) end,
  track = function() return "Tracking after a find: " .. onoff(get("track")) end,
  loop = function() return "Resume after death or despawn: " .. onoff(get("loop")) end,
  alert = function() return "Sound on a find: " .. onoff(get("alert")) end,
  countdown = function() return "Countdown beeps before an expected pop: " .. onoff(get("countdown")) end,
  timer = function() return "Timer: " .. onoff(get("timer")) end,
  target = function() return "Targeting after a find: " .. target_mode() end,
  claim_range = function()
    local action = claim_action()
    return "Claim range: " .. claim.reach_text(get("claim_range"), action)
  end,
  claim = function()
    local action, problem = claim_action()
    if problem then
      return "Claiming: off (" .. problem .. ")"
    elseif not action then
      return "Claiming: off"
    end
    return ("Claiming with: %s (%s), reach %s, retrying every %gs."):format(action.name,
      action.kind == "spell" and "/ma" or "/ja", claim.reach_text(get("claim_range"), action), get("claim_delay"))
  end,
}

local function usage()
  for _, line in ipairs(commands.usage("pop")) do
    say(line)
  end
  say("Settings (delays, tracking, targeting, claiming, looping, sounds, timer): /lua settings pop")
end

commands.register("pop", function(...)
  local req = query.parse({ ... })
  if req.kind == "help" then
    usage()
  elseif req.kind == "stop" then
    stop(true)
    say("Stopped.")
  elseif req.kind == "show" then
    say(SHOW[req.what]())
    say(HINT:format(req.what))
  elseif req.kind == "timer_reset" then
    storage.account.timer = nil
    storage.save()
    timer_place()
    say("Timer position reset.")
  elseif req.kind == "error" then
    warn(req.message)
  else
    start(req.queries)
  end
end)

events.on("settings_changed", function(key)
  if key == "timer" then
    timer_show(true)
  elseif key == "claim" or key == "target" or key == "claim_range" then
    -- Said now, as the addon did on load, so a setting that cannot work is known before a search needs it.
    timer.after(0, function()
      local _, problem = claim_action()
      if problem then
        warn(problem)
      end
      if active then
        claiming = claim_action()
      end
    end)
  end
end)
