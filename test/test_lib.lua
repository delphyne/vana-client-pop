-- lib/query.lua, lib/scan.lua, lib/claim.lua and lib/clock.lua on their own.
local T = require("test.t")
local P = require("test.packets")
local query = require("lib.query")
local scan = require("lib.scan")
local claim = require("lib.claim")
local clock = require("lib.clock")

return {
  ["tokens: quotes hold a name with spaces together"] = function()
    -- The client splits at spaces, quotes and all.
    T.equal(query.tokens({ '"Valkurm', 'Emperor"', "0x00f8", "*hare" }), { "Valkurm Emperor", "0x00f8", "*hare" })
    T.equal(query.tokens({ '"Leaping', 'Lizzy' }), { "Leaping Lizzy" })
  end,
  ["parse: a search, with an expected time"] = function()
    T.equal(query.parse({ '"Valkurm', 'Emperor"', "0x00F8", "300" }), { kind = "search", queries = {
      { name = "valkurm emperor" }, { index = 0xF8 }, expected = 300,
    } })
    -- A lone number is a name; hex needs its 0x.
    T.equal(query.parse({ "300" }).queries, { { name = "300" } })
    T.equal(query.parse({ "beef" }).queries, { { name = "beef" } })
  end,
  ["parse: the other words"] = function()
    T.equal(query.parse({}), { kind = "help" })
    T.equal(query.parse({ "STOP" }), { kind = "stop" })
    T.equal(query.parse({ "end" }), { kind = "stop" })
    T.equal(query.parse({ "timer", "reset" }), { kind = "timer_reset" })
    T.equal(query.parse({ "timer", "off" }), { kind = "show", what = "timer" })
    T.equal(query.parse({ "claim", "dia" }), { kind = "show", what = "claim" })
    T.equal(query.parse({ "x", "0" }), { kind = "error", message = "Expected pop time must be a positive number of seconds." })
  end,
  ["parse_index: 0x and in range only"] = function()
    T.equal({ query.parse_index("0x00f8"), query.parse_index("0X1A"), query.parse_index("f8"),
      query.parse_index("0x0"), query.parse_index("0x10000") }, { 0xF8, 0x1A })
  end,
  ["matches: wildcards anywhere, any case, magic characters plain"] = function()
    T.equal(query.matches({ name = "valkurm*" }, 1, "Valkurm Emperor"), true)
    T.equal(query.matches({ name = "*emp*" }, 1, "Valkurm Emperor"), true)
    T.equal(query.matches({ name = "valkurm" }, 1, "Valkurm Emperor"), false)
    T.equal(query.matches({ name = "b?ss" }, 1, "Boss"), true)
    T.equal(query.matches({ name = "mr. (x)" }, 1, "Mr. (X)"), true)
    T.equal(query.matches({ name = "mr. (x)" }, 1, "Mrs (X)"), false)
    T.equal(query.matches({ index = 0xF8 }, 0xF8, "?"), true)
  end,
  ["describe: what is known, else what was typed"] = function()
    local q = { index = 0xF8 }
    T.equal(query.describe(q), "0x00F8")
    query.learn(q, 0xF8, "Valkurm Emperor")
    T.equal(query.describe(q), "Valkurm Emperor [0x00F8]")
    local qs = { { name = "a" }, { name = "b" }, { name = "c" } }
    T.equal(query.describe_list(qs, "or"), "a, b, or c")
    T.equal(query.describe_list({ qs[1], qs[2] }, "or"), "a or b")
    T.equal(query.describe_all(qs), "a, b, c")
  end,
  ["scan: the three packets decode"] = function()
    T.equal(scan.entry(P.entry(0xF8, "Valkurm Emperor", 2, 30)),
      { Index = 0xF8, level = 30, kind = 2, Name = "Valkurm Emperor" })
    T.equal(scan.entry(P.entry(0x10, "SixteenLettersXX", 1)).Name, "SixteenLettersXX")
    T.equal(scan.position(P.position(0xF8, 1, { x = 1.5, y = -2, z = 3 }, 30)),
      { index = 0xF8, level = 30, state = 1, pos = { x = 1.5, y = -2.0, z = 3.0 } })
    T.equal({ scan.state(P.state(1)), scan.state(P.state(2)) }, { 1, 2 })
    T.equal(scan.entry("\0\0\0\0"), nil)
  end,
  ["claim: reach from the setting, else the spell's range code"] = function()
    local dia = { kind = "spell", id = 23, name = "Dia", range = 12 }
    T.equal({ claim.reach(-1, dia) }, { 12 * 1.666667, "ability" })
    T.equal({ claim.reach(4, dia) }, { 4, "claim_range" })
    T.equal(claim.reach(-1, { kind = "ability", name = "Stand Still" }), nil)
    T.equal(claim.reach_text(-1, dia), "20.0 yalms plus model sizes (ability's own range)")
    T.equal(claim.reach_text(-1, { name = "Stand Still" }), "unknown; set claim_range")
  end,
  ["claim: the ability ranges are the game's codes"] = function()
    T.equal({ claim.ABILITY_RANGES.provoke, claim.ABILITY_RANGES["box step"], claim.ABILITY_RANGES.jump }, { 11, 2, 7 })
    for name, code in pairs(claim.ABILITY_RANGES) do
      assert(claim.RANGE_MULTIPLIER[code], name .. " has range code " .. code .. ", which has no multiplier")
    end
  end,
  ["claim: the index and the settings check"] = function()
    local spells = { [23] = { name = "Dia", range = 12 } }
    local abilities = { [547] = { name = "Provoke", kind = 1 }, [548] = { name = "Stand Still", kind = 1 },
      [600] = { name = "Ready", kind = 9 } }
    local paused = 0
    local index = claim.index(function(id) return spells[id] end, function(id) return abilities[id] end,
      function() paused = paused + 1 end, 100)
    T.equal(index, {
      dia = { kind = "spell", id = 23, name = "Dia", range = 12 },
      provoke = { kind = "ability", id = 547, name = "Provoke", range = 11 },
      ["stand still"] = { kind = "ability", id = 548, name = "Stand Still" },
    })
    T.equal(claim.reach_text(-1, index.provoke), "16.0 yalms plus model sizes (ability's own range)")
    assert(paused > 0, "the read was not spread over frames")
    T.equal({ claim.resolve(index, "", "exact", -1) }, {})
    T.equal({ claim.resolve(index, "DIA", "exact", -1) }, { index.dia })
    T.equal({ claim.resolve(index, "dia", "off", -1) }, { nil, "claim is set to dia but target is off; claiming disabled." })
    T.equal({ claim.resolve(index, "cure", "exact", -1) }, { nil, 'No spell or job ability called "cure"; claiming disabled.' })
    T.equal({ claim.resolve(index, "provoke", "exact", -1) }, { index.provoke })
    T.equal({ claim.resolve(index, "stand still", "exact", -1) },
      { nil, "Stand Still has no known range and claim_range is -1; claiming disabled." })
    T.equal({ claim.resolve(index, "stand still", "exact", 4) }, { index["stand still"] })
  end,
  ["clock: text, phases and beeps"] = function()
    T.equal({ clock.format(0), clock.format(75), clock.format(3725) }, { "00:00", "01:15", "1:02:05" })
    T.equal(clock.text(5, 300), "00:05 / 05:00")
    T.equal({ clock.phase(nil, 15, 5), clock.phase(16, 15, 5), clock.phase(15, 15, 5), clock.phase(5, 15, 5),
      clock.phase(0, 15, 5) }, { "normal", "normal", "warn", "alert", "late" })
    T.equal({ clock.beep(6, 5), clock.beep(5, 5), clock.beep(1, 5), clock.beep(0, 5), clock.beep(nil, 5) },
      { false, true, true, false, false })
  end,
}
