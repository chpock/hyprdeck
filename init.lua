-- init.lua — path shim for `require("hyprdeck")` through `?/init.lua`.
--
-- Hyprland searches for `?/init.lua` next to its main Lua config. Prepend
-- this checkout's lua/ patterns so the main module and its submodules all
-- resolve from the same checkout.

local here = (debug.getinfo(1, "S").source:match("@(.*/)")) or "./"
local lua_files = here .. "lua/?.lua"

-- Check only the intended location. Otherwise a missing main module could
-- send the next require back to this shim or into another checkout. Omit the
-- Lua source prefix so Hyprland propagates a module-not-found error instead
-- of treating a broken checkout as a loaded module with an empty API table.
if not package.searchpath("hyprdeck", lua_files) then
    error("module 'hyprdeck' not found: expected lua/hyprdeck.lua in the same checkout", 0)
end

package.path = lua_files .. ";" .. here .. "lua/?/init.lua;" .. package.path

-- Lua 5.5 caches the result after the loader returns. The inner require sees
-- lua/hyprdeck.lua first, not this shim. Both calls cache the same API table
-- under the same name. Use require rather than dofile so Hyprland's Lua file
-- searcher registers the main module for automatic config reload.
return (require("hyprdeck"))
