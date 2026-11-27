# vana-client-pop

Pop for [vana-client](https://github.com/lenonk/vana-client): watches for a monster to spawn using Wide Scan, tells
you the moment it appears, and keeps an eye on it until it dies. It is a port of the Windower addon
[pop](https://github.com/delphyne/pop).

It is built for camping Notorious Monsters: give it the name or index of the mob you are waiting on, go do something
else, and let the chime tell you when it pops.

## What it does

- **Scans on a timer.** Pop asks for a Wide Scan every few seconds and checks the list for the mobs you asked for, so
  you do not have to keep opening the Wide Scan menu yourself.
- **Matches by name or index.** A target is a full name, a wildcard pattern such as `valkurm*`, or a hex index such as
  `0x00f8`. Several targets can be given at once; each scan is checked against them in order, and the first match
  wins.
- **Alerts you.** When a target is found, Pop plays a short chime and says the mob's name and index in the chat log.
- **Shows how long you have waited.** An on-screen timer counts up from the start of each search. When the mob is
  found it stops, turns blue, and stays on screen for five seconds. It starts centred a third of the way down the
  screen and can be dragged anywhere; the place is remembered.
- **Counts down to an expected pop.** Add a number of seconds after the targets, such as `//pop 0x00f8 300`, and the
  timer shows elapsed against expected time. It turns yellow with 15 seconds to go, orange with 5 while beeping once
  a second, and red once the expected time has passed.
- **Tracks it.** The found mob is Wide Scan tracked, and its distance, HP and claim are reported whenever any of them
  change. The distance comes from the tracking position the server sends, so it works across the whole zone; HP and
  claim come once the mob is within normal entity range.
- **Optionally targets it.** Once the mob is in range, Pop can put your cursor on it: on that exact entity, or by
  typing `/target <name>`.
- **Optionally claims it.** With targeting on, Pop can use a spell or job ability of your choice on the mob while it
  is unclaimed and within reach, such as `Dia` or `Provoke`, and stops as soon as anyone claims it.
- **Knows when it is over.** Tracking ends when the mob dies in front of you, when the server drops the Wide Scan
  track, or (with tracking off) when the mob leaves the scan list. With Loop on, the search then starts over for the
  same targets, ready for the next spawn window.
- **Stops cleanly.** `//pop stop` or zoning cancels everything.

Wide Scan has to be available to your character. Beastmaster and Ranger get the full range; other jobs can use it with
a much shorter reach.

## Commands

`/pop` works as well as `//pop`.

| Command | What it does |
| --- | --- |
| `//pop <target> [<target> ...]` | Starts searching. Each target is a `0x`-prefixed hex index, a full name, or a wildcard name (`*` any run of letters, `?` one). Quote names that contain spaces. With several targets, each scan is checked against them in the order given. |
| `//pop <target> [...] <seconds>` | The same, with the pop expected in that many seconds: the timer counts down to it with colours and beeps. |
| `//pop stop` | Stops searching, tracking, targeting and the timer. Zoning does the same. |
| `//pop timer reset` | Puts the timer back, centred a third of the way down the screen. |
| `//pop <setting>` | Shows a setting (`scan_delay`, `status_delay`, `timeout`, `track`, `target`, `claim`, `claim_range`, `claim_delay`, `loop`, `alert`, `countdown`, `timer`). `claim` and `claim_range` also show the reach in use. |
| `//pop help` | Lists the commands. |

```
//pop 0x00f8                               Track the mob with index 0x00F8
//pop "Valkurm Emperor"                    Track a mob by full name
//pop valkurm*                             Wildcards work anywhere in the name
//pop "Valkurm Emperor" 0x00f8 *hare       Several targets, checked in this order each scan
//pop 0x00f8 300                           The same, with the pop expected in 300 seconds
```

An index must carry the `0x` prefix, so names that look like hex, such as `beef`, are not read as numbers. A bare
trailing number is always the expected pop time, never a name.

Whatever form you give, Pop fills in the other half as soon as it can: an index is named from the zone's name list at
the start of the search, and a name gets its index when the mob is first found. From then on every message about
that target shows it as `Mob Name [0x00F8]`. This is only for display: a name is always searched as a name, and if it
ever fits more than one mob, the remembered index is dropped.

When a name fits more than one mob in a scan, Pop lists them with their indexes and stops, so you can run it again
with the one you want.

## Settings

On the mod's Extras page (`/lua settings pop`), or with `/lua set pop <key> <value>`. The Windower addon set these
from its own commands (`//pop scan_delay 3`); a vana-client mod cannot change its own settings, so `//pop <setting>`
shows the value and says where to change it.

| Setting | Key | Default | What it does |
| --- | --- | --- | --- |
| Scan Delay | `scan_delay` | 5 | Seconds between Wide Scans while searching, and before a looped search starts again. |
| Status Delay | `status_delay` | 1 | Seconds between checks of a found mob: its report and targeting while tracked, and the rescans that wait for it to die or despawn. |
| Scan Timeout | `timeout` | 5 | How long to wait for the server to finish a Wide Scan list before the search ends with an error. |
| Track | `track` | on | Track the found mob and report its distance, HP and claim. Off: only announce the find, then rescan until it is gone. |
| Target | `target` | Off | `Off`, `Exact` (that entity, as the addon's `packet` mode did) or `Command` (types `/target <name>`). |
| Claim | `claim` | empty | A spell or job ability to use on the targeted mob while it is unclaimed. Empty or `off` for none. A text setting: the classic Extras page does not show it, so use `/lua set pop claim Dia`. |
| Claim Range | `claim_range` | -1 | Yalms (before model sizes) to try the claim from. `-1` uses the spell's own range. |
| Claim Delay | `claim_delay` | 5 | Seconds after a claim attempt before trying again. |
| Loop | `loop` | on | Search again for the same targets once the found mob dies or despawns. |
| Chime on a Find | `alert` | on | Play the chime on a find. |
| Countdown Beeps | `countdown` | on | Beep once a second in the last seconds before an expected pop. |
| Warn At | `countdown_warn` | 15 | Seconds before an expected pop at which the timer turns yellow. |
| Alert At | `countdown_alert` | 5 | Seconds before an expected pop at which the timer turns orange and starts beeping. |
| Timer | `timer` | on | Show the on-screen timer. |

Claiming needs Target on, and a reach: with Claim Range at `-1` the reach is the action's range code, converted to
yalms with the multipliers the DistancePlus addon measured, plus your model size and the mob's (most spells come to
about 20 yalms, Provoke about 16). A spell's code comes from the client's `res.spell`. The client's `res.ability` has
no range, so a job ability's code comes from `lib/ability_ranges.lua`, a table taken from Windower's resources (the
ones the addon read). A job ability not in it needs Claim Range set. A setting that cannot work is said in the chat
log when it is changed and when a search starts, and claiming stays off.

The timer's colours, font and sounds are fixed (the addon's defaults); replace the WAVs in `sounds/` (16-bit PCM) for
other noises.

## How tracking ends

| Situation | Track on | Track off |
| --- | --- | --- |
| The mob dies within entity range | Seen from its HP and status; said as a death | Seen on the next scan, when it is missing |
| It dies or despawns far away | Seen when the server drops the Wide Scan track | Seen on the next scan, when it is missing |
| You zone | Everything stops | Everything stops |
| `//pop stop` | Everything stops | Everything stops |

## Permissions

Grant both on the mod's Permissions tab, or with `/lua grant pop <permission>`:

- `packets.read`: the Wide Scan list and the tracked mob's position come only in the server's packets (0x0F4, 0x0F5,
  0x0F6). Pop only reads them; it changes and sends no packets itself. Without it the mod loads, and a search says
  what to grant.
- `automation`: the scans, the tracking, the targeting and the claim run on timers, not on your input. They go
  through the client's own actions (`actions.scan`, `track`, `target`, `cast`, `ability`), with the same checks and
  requests as the game's menus.

## Install

```sh
make install
```

`make install` runs `make check` (below), then links this folder into vana-client's mods folder as `pop`:
`~/.local/share/vana-client/mods` on Linux (`$XDG_DATA_HOME` if set), `~/Library/Application Support/vana-client/mods`
on macOS (`MODS_DIR=...` overrides). It is a link, so `/lua reload pop` loads an edit. Then in the client: Config →
Settings → Mods, switch on **Pop**, grant it `packets.read` and `automation`, and `/lua load pop`.

## Differences from the Windower addon

- Settings live on the Extras page; `//pop <setting> <value>` shows the setting instead of changing it.
- Targeting's `packet` mode (a lock-on packet fed to the client) is `Exact`: `actions.target` on the entity, with no
  packet injected.
- A claim goes at the mob's server id rather than `<t>`, and through `actions.cast` / `actions.ability`.
- Job ability ranges come from a table copied from Windower's resources (`lib/ability_ranges.lua`), because the
  client does not read them from the game's files.
- The timer's look is fixed rather than set in a settings file.

## Development

| Target | What it does |
| --- | --- |
| `make check` | `luac -p` on every Lua file, `tools/check-globals.sh` (no stray globals; `lib/` may use Lua's own names only), `tools/check.py` on `mod.toml`, then the tests. |
| `make test` | `lua test/run.lua`: every `test/test_*.lua`. `lua test/run.lua lib` runs one. |
| `make stubs` | LuaLS stubs of the client's API (`vana-client lua-stubs`) into `stubs/`, and a `.luarc.json` for the editor. |
| `make uninstall` | Removes the link. |

| File | What it holds |
| --- | --- |
| `lib/query.lua` | The command's words (quotes regrouped), the targets, wildcard matching and how targets are described. |
| `lib/scan.lua` | The Wide Scan packets 0x0F4 to 0x0F6, decoded at vana-client's offsets. |
| `lib/claim.lua` | The range multipliers, the reach, the spell and job ability names, and the claim settings' check. |
| `lib/ability_ranges.lua` | Job abilities' range codes, generated by `tools/make-ranges.py` from Windower's `res/job_abilities.lua`. |
| `lib/clock.lua` | The timer's text, colours, countdown phases and beeps. |
| `init.lua` | The glue to the client: the search coroutine, packet hooks, `actions`, `game`, the HUD timer, `audio`, `settings`, `chat`. |
| `test/test_lib.lua` | The `lib/` modules alone. |
| `test/test_init.lua` | `init.lua` against stand-ins for the client's API, with a fake Wide Scan server and a frame clock. |
| `test/packets.lua` | Wide Scan packets as the server sends them, for the tests. |

Needs `make`, Python 3.11 or newer (standard library only), and Lua 5.4 (`lua`, `luac`; 5.5 works too, but the client
runs 5.4, so keep to 5.4 syntax).
