-- hyprdeck — group-aware tab/group manager for Hyprland's Lua API.
--
-- Layout:
--   lua/hyprdeck.lua             — this file: entry point, public API, auto-init
--   lua/hyprdeck/config.lua      — defaults and merged user config
--   lua/hyprdeck/utils.lua       — pure helpers (deep_extend, inspect, ...)
--   lua/hyprdeck/log.lua         — leveled logging (error/warning/info/debug/trace)
--   lua/hyprdeck/window.lua      — window predicates (is_tiled, is_grouped, ...)
--   lua/hyprdeck/workspace.lua   — workspace queries (tiled_windows, has_neighbor)
--   lua/hyprdeck/group.lua       — group operations (eject, position_in_group, ...)
--   lua/hyprdeck/hyprsplit.lua   — hyprsplit detection + ws translation
--   lua/hyprdeck/fullscreen.lua  — fullscreen freeze + close-cascade reducer
--   lua/hyprdeck/coordinator.lua — settled event-batch reconciliation
--   lua/hyprdeck/regroup.lua     — ensure/regroup/regroup_all_workspaces (internal)
--   lua/hyprdeck/dispatchers.lua — dsp.focus, dsp.window.move
--   lua/hyprdeck/events.lua      — production event subscriptions
--   lua/hyprdeck/diagnostics.lua — trace-only observational handlers
--
-- Usage:
--
--   -- Minimal: defaults are fine, no setup() needed.
--   local hyd = require("hyprdeck")
--   hl.bind(mainMod .. ", left", hyd.dsp.focus({ direction = "left" }))
--
--   -- With configuration. setup() is optional, idempotent, and returns M
--   -- for chaining. Calling it after require() is also fine.
--   local hyd = require("hyprdeck").setup({ log_level = "trace" })
--
-- Initialization order (at first `require("hyprdeck")`):
--   1. defaults applied to config
--   2. log level set from config
--   3. production event handlers subscribed
--   4. if log_level == "trace", diagnostics handlers subscribed
--
-- Calling setup() later updates config and the log level, and lazily
-- subscribes diagnostics handlers if the level reached "trace" for the
-- first time. Production handlers are never re-subscribed (they were
-- attached at module-load), so setup() never produces duplicates.

local M = {}

local config = require("hyprdeck.config")
local log = require("hyprdeck.log")

-- Apply built-in defaults so the module is fully functional even if the
-- caller never invokes setup(). config.apply(nil) is treated as "user
-- supplied no overrides".
config.apply(nil)
log.set_level(config.get("log_level"))

-- Register production handlers at module load, not in setup(). A second
-- require("hyprdeck") normally returns the table cached in package.loaded.
-- On reload, Hyprland 0.56 and 0.57.0 clear user entries from that cache
-- before checking the main file's syntax. If the check fails, the old
-- handlers stay active. A fresh require("hyprdeck") then registers a second
-- set alongside them. Hyprland removes the old handlers when it replaces
-- the Lua state; unsubscribing on 0.57's config.unload would be too early
-- because it fires before the check.
require("hyprdeck.events").subscribe()

-- Diagnostics are heavy and only useful at trace level. We subscribe them
-- lazily and at most once. Tracking it here (rather than inside
-- diagnostics.lua) lets setup() re-attempt subscription when the level
-- is raised to trace after module-load.
local diagnostics_subscribed = false
local function maybe_subscribe_diagnostics()
    if diagnostics_subscribed then
        return
    end
    if not log.level_at_least("trace") then
        return
    end
    require("hyprdeck.diagnostics").subscribe()
    diagnostics_subscribed = true
end

maybe_subscribe_diagnostics()

-- Dispatchers are pure constructors — they capture args into closures
-- usable by hl.bind(). They have no side effects on require, so it's
-- safe to expose them at module-load time.
M.dsp = require("hyprdeck.dispatchers").dsp

---Reconfigure hyprdeck. OPTIONAL — the module is already initialized
---with safe defaults at `require()` time, so calling setup() is only
---needed when you want to override configuration.
---
---Idempotent: safe to call multiple times. Production event handlers
---are never re-subscribed (they were attached at module-load), so this
---never produces duplicates. Diagnostics handlers are subscribed the
---first time the effective log level reaches "trace"; lowering the
---level afterwards is honored by the loggers but the subscriptions
---themselves remain (their bodies become no-ops via log.trace).
---@param user_config hyprdeck.Config?
---@return table The hyprdeck module itself, so the call can be chained:
---  `local hyd = require("hyprdeck").setup({ log_level = "info" })`
function M.setup(user_config)
    if user_config ~= nil and type(user_config) ~= "table" then
        log.warning("hyprdeck.setup: expected table, got %s", type(user_config))
        return M
    end

    config.apply(user_config)
    log.set_level(config.get("log_level"))
    log.info("hyprdeck configured (log_level=%s)", log.get_level())

    maybe_subscribe_diagnostics()

    return M
end

---Alias for `M.setup`. Mirrors Hyprland's own `hl.config({...})` style so
---bindings can read uniformly:
---  `local hyd = require("hyprdeck").config({ log_level = "info" })`
M.config = M.setup

return M
