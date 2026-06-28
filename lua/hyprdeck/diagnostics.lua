-- hyprdeck.diagnostics — purely observational event subscriptions.
--
-- M.subscribe() wires a set of trace-only handlers that log Hyprland events
-- without mutating state or dispatching anything. The handlers exist solely
-- to make event ordering and window state visible when diagnosing problems.
--
-- The caller (hyprdeck.setup) is responsible for only invoking subscribe()
-- when the active log level is "trace" — this module does NOT re-check the
-- level itself, so its handlers run unconditionally once subscribed.
--
-- Each handler starts with a window.is_alive guard. Touching one field on an
-- expired HL.Window emits ONE "Tried to access an expired object" warning
-- into the Hyprland log instead of one warning per field accessed afterwards.

local log = require("hyprdeck.log")
local utils = require("hyprdeck.utils")
local window = require("hyprdeck.window")

local M = {}

---Subscribe all diagnostic event handlers. Call ONCE from hyprdeck.setup()
---when trace logging is desired. Subscribing twice would register duplicate
---handlers and produce duplicate log lines.
function M.subscribe()
    log.trace("subscribing diagnostic event handlers")

    hl.on("window.active", function(w)
        if not window.is_alive(w) then
            log.trace("EVENT window.active: <nil or expired>")
            return
        end
        log.trace("EVENT window.active: %s", utils.describe_window(w))
        log.trace("  state: ws=%s grouped=%s fullscreen=%s floating=%s",
            tostring(w.workspace and w.workspace.id),
            tostring(window.is_grouped(w)),
            tostring(w.fullscreen),
            tostring(w.floating))
    end)

    hl.on("window.open_early", function(w)
        if not window.is_alive(w) then
            log.trace("EVENT window.open_early: <nil or expired>")
            return
        end
        log.trace("EVENT window.open_early: %s", utils.describe_window(w))
        log.trace("  state: ws=%s floating=%s fullscreen=%s mapped=%s grouped=%s",
            tostring(w.workspace and w.workspace.id),
            tostring(w.floating),
            tostring(w.fullscreen),
            tostring(w.mapped),
            tostring(window.is_grouped(w)))
    end)

    hl.on("window.move_to_workspace", function(w)
        if not window.is_alive(w) then
            log.trace("EVENT window.move_to_workspace: <nil or expired>")
            return
        end
        log.trace("EVENT window.move_to_workspace: %s", utils.describe_window(w))
        log.trace("  state: ws=%s grouped=%s fullscreen=%s floating=%s",
            tostring(w.workspace and w.workspace.id),
            tostring(window.is_grouped(w)),
            tostring(w.fullscreen),
            tostring(w.floating))
    end)

    hl.on("window.update_rules", function(w)
        if not window.is_alive(w) then
            log.trace("EVENT window.update_rules: <nil or expired>")
            return
        end
        log.trace("EVENT window.update_rules: %s", utils.describe_window(w))
        log.trace("  state: ws=%s grouped=%s fullscreen=%s floating=%s",
            tostring(w.workspace and w.workspace.id),
            tostring(window.is_grouped(w)),
            tostring(w.fullscreen),
            tostring(w.floating))
    end)

    hl.on("window.pin", function(w)
        if not window.is_alive(w) then
            log.trace("EVENT window.pin: <nil or expired>")
            return
        end
        log.trace("EVENT window.pin: %s", utils.describe_window(w))
        log.trace("  state: ws=%s grouped=%s fullscreen=%s floating=%s pinned=%s",
            tostring(w.workspace and w.workspace.id),
            tostring(window.is_grouped(w)),
            tostring(w.fullscreen),
            tostring(w.floating),
            tostring(w.pinned))
    end)
end

return M
