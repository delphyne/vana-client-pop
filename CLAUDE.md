# Working in this repo

- The repo root is the mod folder (`mod.toml`, `init.lua`, `sounds/`). `make install` links it into the client's
  mods folder (`~/.local/share/vana-client/mods/pop` on Linux), so an edit is live after `/lua reload pop` in game;
  tell the user when one is needed.
- `make check` before handing over: Lua syntax and stray globals on every Lua file, `tools/check.py` on `mod.toml`
  (setting `values` / `options` lengths, at most 201 values in an `int` / `number` row, no command named `lua` or
  `mods`), then the tests. The host's Lua may be 5.5; the client runs 5.4: avoid 5.5-only syntax.
- Keep logic that does not need the client in `lib/` (Lua's own names only; check-globals enforces it) with tests in
  `test/test_*.lua`; `init.lua` is the glue to the client's API, and `test/test_init.lua` runs it against stand-ins
  that keep the client's timing (actions answered in a later frame, sleep / wait_until on a frame clock).
- The API is vana-client's: `../vana-client/docs/modding/reference/` (our fork, delphyne/vana-client; upstream
  lenonk/vana-client). The Wide Scan packet offsets are the client's own: `crates/vana-client/src/client/net.rs`
  (0x0F4 to 0x0F6) and `client/widescan.rs`. Settings are read-only from Lua (`settings.get`).
- `lib/ability_ranges.lua` is generated: `tools/make-ranges.py [job_abilities.lua]` reads Windower's resources
  (default: the Lumoria prefix's `Windower4/res`). Rerun it instead of editing the table.
- The Windower addon `../pop` is the model for behaviour and its messages; the README lists where the port differs.
  The sibling ports `../vana-client-randommount` and `../vana-client-ahbuddy` share this layout: keep the Makefile,
  `tools/` and `test/run.lua` in step.
- The client logs to `~/.local/share/vana-client/vana-client.log` (Lua errors included).
