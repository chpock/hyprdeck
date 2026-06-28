-- init.lua — entry point that lets `require("hyprdeck")` resolve when the
-- repository is cloned into a directory on Hyprland's Lua package path
-- (typically ~/.config/hypr/hyprdeck).
--
-- Hyprland's default `package.path` includes the `?/init.lua` pattern under
-- ~/.config/hypr, so a clone at ~/.config/hypr/hyprdeck makes THIS file the
-- resolution target for `require("hyprdeck")`. The real module code lives
-- under ./lua/ to keep the repo root uncluttered; we prepend that directory
-- to `package.path` so the internal sub-requires (hyprdeck.config,
-- hyprdeck.events, ...) resolve from the same checkout.

local here = (debug.getinfo(1, "S").source:match("@(.*/)")) or "./"
package.path = here .. "lua/?.lua;" .. here .. "lua/?/init.lua;" .. package.path

-- `return require("hyprdeck")` would deadlock: Lua marks "hyprdeck" as
-- in-progress in `package.loaded` before running this file, so a recursive
-- require would either get back the in-progress sentinel (Lua 5.1) or raise
-- "loop or previous error loading module" (Lua 5.2+). Loading the real entry
-- directly bypasses the guard; the returned value is then cached by require
-- itself when we return it from this file.
return dofile(here .. "lua/hyprdeck.lua")
