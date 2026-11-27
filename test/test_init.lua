-- init.lua run against stand-ins for the client's API (in its own environment, so nothing leaks into the other
-- tests). The stand-ins keep the client's timing: actions are answered by the fake server in a later frame, timers
-- and commands run as coroutines, and sleep / wait_until / sleep_frames wait on a clock the test moves on, a quarter
-- second a frame.
local T = require("test.t")
local P = require("test.packets")

local SPELLS = { [23] = { name = "Dia", range = 12 } }
-- Provoke has a range code in lib/ability_ranges.lua; "Stand Still" (made up) has none.
local ABILITIES = { [547] = { name = "Provoke", kind = 1 }, [548] = { name = "Stand Still", kind = 1 } }
local DEFAULTS = {
  scan_delay = 5, status_delay = 1, timeout = 5, track = true, target = "Off", claim = "", claim_range = -1,
  claim_delay = 5, loop = true, alert = true, countdown = true, countdown_warn = 15, countdown_alert = 5, timer = true,
}
-- Server ids of the zone's NPCs and monsters: the index in the low 12 bits.
local ZONE = 0x01000000 + (100 << 12)
local ME = 0x00123456
local FRAME = 0.25

local function client(opts)
  opts = opts or {}
  local c = { lines = {}, did = {}, sounds = {}, now = 1000, settings = {}, mobs = {}, account = {}, hud = {},
    respond = true, target = nil, warnings = {} }
  for k, v in pairs(DEFAULTS) do c.settings[k] = v end
  for k, v in pairs(opts.settings or {}) do c.settings[k] = v end

  local tasks, queued, hooks, handlers, registered, hud_on = {}, {}, {}, {}, {}, {}

  local function task(fn, ready)
    local entry = { co = coroutine.create(fn), ready = ready or function() return true end }
    tasks[#tasks + 1] = entry
    return entry
  end
  local function wait(ready)
    coroutine.yield(ready)
  end

  local function deliver(data)
    local id = string.unpack("<I2", data) & 0x1FF
    for _, fn in ipairs(hooks[id] or {}) do
      fn({ id = id, data = data, original = data, injected = false, blocked = false, outgoing = false })
    end
  end
  c.deliver = deliver

  local function entity(m, index)
    if not m or not m.loaded then return nil end
    return { id = ZONE + index, index = index, name = m.name, kind = "mob", hpp = m.hpp, status = m.status or 0,
      claim = m.claim or 0, targetable = m.targetable ~= false, distance = m.distance or 10, hitbox = m.hitbox or 1 }
  end

  local function act(what)
    c.did[#c.did + 1] = what
  end

  local env = setmetatable({
    os = setmetatable({ time = function() return math.floor(c.now) end }, { __index = os }),
    chat = { add = function(text) c.lines[#c.lines + 1] = text end },
    log = { warn = function(text) c.warnings[#c.warnings + 1] = text end },
    commands = {
      register = function(name, fn) registered[name] = fn end,
      usage = function(name) return { "//" .. name .. " <target>", "//" .. name .. " stop" } end,
      run = function(line) act("run " .. line) end,
    },
    settings = { get = function(key)
      assert(DEFAULTS[key] ~= nil, "no setting " .. key)
      return c.settings[key]
    end },
    storage = { account = c.account, save = function() c.saved = (c.saved or 0) + 1 end },
    events = { on = function(name, fn)
      handlers[name] = handlers[name] or {}
      table.insert(handlers[name], fn)
    end },
    timer = { after = function(seconds, fn)
      local due = c.now + seconds
      task(fn, function() return c.now >= due end)
    end },
    sleep = function(seconds)
      local due = c.now + (seconds or 0)
      wait(function() return c.now >= due end)
    end,
    sleep_frames = function() wait(function() return true end) end,
    wait_until = function(test, timeout)
      local due = timeout and c.now + timeout
      wait(function() return test() or (due and c.now >= due) end)
    end,
    packets = { on_in = function(id, fn)
      if opts.no_packets then error("this needs the packets.read permission: list it in mod.toml, then /lua grant <mod> packets.read") end
      hooks[id] = hooks[id] or {}
      table.insert(hooks[id], fn)
    end },
    hud = {
      text = function(id, spec)
        local copy = {}
        for k, v in pairs(spec) do copy[k] = v end
        c.hud[id] = copy
      end,
      set = function(id, fields)
        local el = assert(c.hud[id], "hud.set on an unknown element " .. id)
        for k, v in pairs(fields) do el[k] = v end
      end,
      on = function(id, fn) hud_on[id] = fn end,
      screen = function() return { width = 1000, height = 600, ui_scale = 1 } end,
    },
    audio = { play = function(file) c.sounds[#c.sounds + 1] = file end },
    res = {
      spell = function(id) return SPELLS[id] end,
      ability = function(id) return ABILITIES[id] end,
    },
    game = {
      player = function() return { id = ME, pos = { x = 0, y = 0, z = 0 }, target = c.target } end,
      entity = function(key)
        if key >= ZONE then return entity(c.mobs[key - ZONE], key - ZONE) end
        return entity(c.mobs[key], key)
      end,
      entity_by_tag = function() return { id = ME, hitbox = 0.5 } end,
      npc_names = function()
        local names = {}
        for index, m in pairs(c.mobs) do names[ZONE + index] = m.name end
        return names
      end,
    },
    actions = {
      scan = function()
        act("scan")
        queued[#queued + 1] = function()
          if not c.respond then return end
          deliver(P.state(1))
          local indexes = {}
          for index, m in pairs(c.mobs) do
            if m.in_scan ~= false then indexes[#indexes + 1] = index end
          end
          table.sort(indexes)
          for _, index in ipairs(indexes) do deliver(P.entry(index, c.mobs[index].name, 2)) end
          deliver(P.state(2))
        end
      end,
      track = function(index)
        act(("track 0x%X"):format(index))
        queued[#queued + 1] = function()
          local m = c.mobs[index]
          if m then deliver(P.position(index, 1, m.pos or { x = m.distance or 10, y = 0, z = 0 })) end
        end
      end,
      untrack = function() act("untrack") end,
      target = function(id)
        act(("target 0x%X"):format(id))
        c.target = id
      end,
      cast = function(id, target) act(("cast %d on 0x%X"):format(id, target)) end,
      ability = function(id, target) act(("ability %d on 0x%X"):format(id, target)) end,
    },
  }, { __index = _G })
  assert(loadfile("init.lua", "t", env))()

  -- One frame: the server's answers, then the commands, timers and waits that are due, then the frame handlers.
  function c.frame()
    c.now = c.now + FRAME
    local now_queued = queued
    queued = {}
    for _, fn in ipairs(now_queued) do fn() end
    local due = tasks
    tasks = {}
    for _, entry in ipairs(due) do
      if entry.ready() then
        local ok, ready = coroutine.resume(entry.co)
        if not ok then error(ready, 0) end
        if coroutine.status(entry.co) ~= "dead" then
          entry.ready = ready
          tasks[#tasks + 1] = entry
        end
      else
        tasks[#tasks + 1] = entry
      end
    end
    for _, fn in ipairs(handlers.frame or {}) do fn(FRAME) end
  end

  function c.seconds(s)
    for _ = 1, math.floor(s / FRAME + 0.5) do c.frame() end
  end

  -- The lines said since the last take.
  function c.take()
    local lines = c.lines
    c.lines = {}
    return lines
  end

  function c.actions()
    local did = c.did
    c.did = {}
    return did
  end

  -- //pop with these words, run as the client runs a command (a coroutine, in the next frame).
  function c.run(...)
    local words = { ... }
    task(function() registered.pop(table.unpack(words)) end)
    c.frame()
  end

  function c.emit(name, ...)
    for _, fn in ipairs(handlers[name] or {}) do fn(...) end
  end

  c.registered, c.hud_on = registered, hud_on
  return c
end

local function emperor(c, fields)
  local m = { name = "Valkurm Emperor", hpp = 100, distance = 30, loaded = true }
  for k, v in pairs(fields or {}) do m[k] = v end
  c.mobs[0xF8] = m
  return m
end

local function has(list, value)
  for _, v in ipairs(list) do
    if v == value then return true end
  end
  return false
end

return {
  ["the command is registered"] = function()
    assert(client().registered.pop)
  end,
  ["an index: found, tracked, reported, dead, looped"] = function()
    local c = client()
    local m = emperor(c)
    c.run("0x00f8")
    c.seconds(1)
    T.equal(c.take(), {
      "[pop] Searching for Valkurm Emperor [0x00F8]...",
      "[pop] Tracking: Valkurm Emperor [0x00F8]",
      "[pop] Valkurm Emperor [0x00F8]: 30 yalms | HP 100% | Unclaimed",
    })
    T.equal(c.actions(), { "scan", "track 0xF8" })
    T.equal(c.sounds, { "sounds/found.wav" })
    -- The timer froze, blue, at the find.
    T.equal({ c.hud.timer.text, c.hud.timer.colour, c.hud.timer.visible }, { "00:00", { 80, 160, 255 }, true })

    m.hpp, m.status, m.claim = 40, 1, ME
    c.seconds(1)
    T.equal(c.take(), { "[pop] Valkurm Emperor [0x00F8]: 30 yalms | HP 40% | Claimed by you" })

    m.hpp, m.status = 0, 3
    c.seconds(1)
    T.equal(c.take(), {
      "[pop] Valkurm Emperor [0x00F8]: 30 yalms | HP 0% (dead)",
      "[pop] Valkurm Emperor [0x00F8] has died; tracking stopped.",
    })
    T.equal(c.actions(), { "untrack" })

    -- The corpse stays in the list a while; the search starts again once it is gone.
    c.seconds(3)
    T.equal(c.take(), {})
    m.in_scan = false
    c.seconds(2)
    T.equal(c.take(), {
      "[pop] Looping: searching for Valkurm Emperor [0x00F8] again.",
      "[pop] Valkurm Emperor [0x00F8] not found, rescanning every 5s. //pop stop to cancel.",
    })
    T.equal(c.hud.timer.colour, { 255, 255, 255 })

    c.run("stop")
    T.equal(c.take(), { "[pop] Stopped." })
    T.equal(c.hud.timer.visible, false)
    c.actions()
    c.seconds(10)
    T.equal(c.actions(), {})
  end,
  ["a lost track ends tracking"] = function()
    local c = client({ settings = { loop = false } })
    emperor(c)
    c.run("0x00f8")
    c.seconds(1)
    c.take()
    c.deliver(P.position(0xF8, 2))
    c.seconds(1)
    T.equal(c.take(), { "[pop] Lost track of Valkurm Emperor [0x00F8] (dead, despawned or out of range)." })
  end,
  ["the tracking position gives the distance out of entity range"] = function()
    local c = client()
    emperor(c, { loaded = false, pos = { x = 300, y = 0, z = 400 } })
    c.run("0x00f8")
    c.seconds(2)
    -- The first report comes before the server's first tracking packet; the next has the distance.
    T.equal(c.take()[4], "[pop] Valkurm Emperor [0x00F8]: 500 yalms | out of range")
  end,
  ["a wildcard name, several targets in order, quotes, track off"] = function()
    local c = client({ settings = { track = false, loop = false } })
    c.run("*hare", '"Valkurm', 'Emperor"')
    c.seconds(1)
    T.equal(c.take(), {
      "[pop] Searching for *hare, valkurm emperor...",
      "[pop] None of *hare or valkurm emperor found, rescanning every 5s. //pop stop to cancel.",
    })
    local m = emperor(c)
    c.seconds(5)
    T.equal(c.take(), {
      "[pop] Found: Valkurm Emperor [0x00F8]",
      "[pop] Waiting for Valkurm Emperor [0x00F8] to die or despawn.",
    })
    m.in_scan = false
    c.seconds(2)
    T.equal(c.take(), { "[pop] Valkurm Emperor [0x00F8] is gone (dead or despawned)." })
    c.seconds(10)
    T.equal(c.take(), {})
  end,
  ["a name fitting several mobs lists them and stops"] = function()
    local c = client()
    c.mobs[0x20] = { name = "Forest Hare", hpp = 100, loaded = true }
    c.mobs[0x10] = { name = "Field Hare", hpp = 100, loaded = true }
    c.run("*hare")
    c.seconds(1)
    T.equal(c.take(), {
      "[pop] Searching for *hare...",
      "[pop] Multiple matches found for *hare; begin again using one of the following indices",
      "[pop] - Field Hare       [0x0010]",
      "[pop] - Forest Hare      [0x0020]",
    })
    T.equal(c.hud.timer.visible, false)
  end,
  ["no answer to a scan times out"] = function()
    local c = client()
    c.respond = false
    c.run("0x00f8")
    c.seconds(6)
    T.equal(c.take(), { "[pop] Searching for 0x00F8...", "[pop] Scan timed out after 5 seconds." })
    T.equal(c.hud.timer.visible, false)
  end,
  ["zoning stops the search"] = function()
    local c = client()
    c.run("0x00f8")
    c.seconds(1)
    c.take()
    c.emit("zone_change", 101, 100)
    T.equal(c.take(), { "[pop] Zoned; stopped." })
    c.actions()
    c.seconds(10)
    T.equal(c.actions(), {})
  end,
  ["a new search replaces the one running"] = function()
    local c = client()
    c.run("0x00f8")
    c.seconds(1)
    c.take()
    c.run("0x0010")
    c.seconds(1)
    T.equal(c.take(), {
      "[pop] Replacing the search in progress.",
      "[pop] Searching for 0x0010...",
      "[pop] 0x0010 not found, rescanning every 5s. //pop stop to cancel.",
    })
  end,
  ["target and claim once in reach"] = function()
    local c = client({ settings = { target = "Exact", claim = "Dia", loop = false } })
    emperor(c, { distance = 15 })
    c.run("0x00f8")
    c.seconds(6)
    local did = c.actions()
    assert(has(did, ("target 0x%X"):format(ZONE + 0xF8)), T.show(did))
    assert(has(did, ("cast 23 on 0x%X"):format(ZONE + 0xF8)), T.show(did))
    assert(has(c.take(), "[pop] Attempting to claim Valkurm Emperor with Dia."))
  end,
  ["no claim beyond reach, or once claimed"] = function()
    local c = client({ settings = { target = "Command", claim = "dia", loop = false } })
    local m = emperor(c, { distance = 40 })
    c.run("0x00f8")
    -- The claim action is looked up first, a slice of the game's tables a frame.
    c.seconds(5)
    -- Command mode types /target; the stand-in does not move the cursor, so point it at the mob.
    assert(has(c.actions(), "run /target Valkurm Emperor"))
    c.target = ZONE + 0xF8
    c.seconds(3)
    m.distance, m.claim = 10, 0x999
    c.seconds(3)
    for _, a in ipairs(c.actions()) do
      assert(not a:find("^cast"), "cast while out of reach or claimed: " .. a)
    end
  end,
  ["a claim that cannot work says why when the search starts"] = function()
    local c = client({ settings = { target = "Exact", claim = "Stand Still" } })
    c.run("0x00f8")
    c.seconds(5)
    assert(has(c.take(), "[pop] Stand Still has no known range and claim_range is -1; claiming disabled."))
  end,
  ["the addon's setting words show the setting"] = function()
    local c = client()
    c.run("scan_delay", "9")
    T.equal(c.take(), {
      "[pop] Delay between widescans: 5s",
      "[pop] Change it on the mod's Extras page (/lua settings pop), or /lua set pop scan_delay <value>.",
    })
    c.settings.target, c.settings.claim = "Exact", "dia"
    c.run("claim")
    c.seconds(5)
    T.equal(c.take()[1], "[pop] Claiming with: Dia (/ma), reach 20.0 yalms plus model sizes (ability's own range), "
      .. "retrying every 5s.")
  end,
  ["an expected pop counts down in colour, with beeps"] = function()
    local c = client()
    c.run("0x00f8", "20")
    T.equal(c.hud.timer.text, "00:00 / 00:20")
    c.seconds(6)
    T.equal(c.hud.timer.colour, { 255, 220, 0 })
    T.equal(c.sounds, {})
    c.seconds(10)
    T.equal(c.hud.timer.colour, { 255, 140, 0 })
    c.seconds(6)
    T.equal(c.hud.timer.colour, { 255, 60, 60 })
    local beeps = 0
    for _, s in ipairs(c.sounds) do
      if s == "sounds/countdown.wav" then beeps = beeps + 1 end
    end
    T.equal(beeps, 5)
  end,
  ["the timer is dragged, kept, and reset"] = function()
    local c = client()
    c.run("0x00f8")
    T.equal({ c.hud.timer.x, c.hud.timer.y }, { 500, 200 })
    local drag = c.hud_on.timer
    drag("timer", { kind = "drag_start", button = "left", dx = 0, dy = 0 })
    drag("timer", { kind = "drag", button = "left", dx = 30, dy = -50 })
    drag("timer", { kind = "drag_end", button = "left", dx = 40, dy = -60 })
    T.equal(c.account.timer, { x = 540, y = 140 })
    c.seconds(1)
    c.take()
    c.run("timer", "reset")
    T.equal(c.take(), { "[pop] Timer position reset." })
    T.equal({ c.account.timer, c.hud.timer.x, c.hud.timer.y }, { nil, 500, 200 })
  end,
  ["the timer setting off keeps it hidden"] = function()
    local c = client({ settings = { timer = false } })
    c.run("0x00f8")
    T.equal(c.hud.timer.visible, false)
  end,
  ["without packets.read the mod loads, and a search says what to grant"] = function()
    local c = client({ no_packets = true })
    c.run("0x00f8")
    T.equal(c.take(), { "[pop] Pop reads Wide Scan from the server's packets: grant it packets.read (the mod's "
      .. "Permissions tab, or /lua grant pop packets.read), then /lua reload pop." })
    T.equal(c.actions(), {})
  end,
  ["help lists the forms and the settings"] = function()
    local c = client()
    c.run()
    T.equal(#c.take(), 3)
  end,
}
