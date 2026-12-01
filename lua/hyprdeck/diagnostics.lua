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
local workspace = require("hyprdeck.workspace")

local M = {}

---Log one complete, consistently ordered state snapshot for a live window.
---
---Every caller performs window.is_alive immediately before this helper and does
---not dispatch between the guard and the snapshot. Keeping the guard at the event
---boundary makes an expired callback produce one controlled event line instead of
---one native warning for every field read below. The helper intentionally does
---not mutate or derive policy from these fields: pin/fullscreen visibility state
---is evidence for diagnosis, not an input to regrouping or cascade correction.
---
---Stable identity is logged alongside the human-readable address because native
---addresses can be reused after destruction, while fullscreen reducer records and
---deferred stableid selectors use the immutable ID. Internal/client modes and the
---handler are kept on the same line so syncfullscreen and handler migration are
---visible without correlating different log formats.
---@param w HL.Window
local function trace_window_state(w)
    local ws = w.workspace
    log.trace(
        "  state: stable_id=%s ws=%s grouped=%s floating=%s mapped=%s "
            .. "fullscreen=%s client=%s handler=%s pinned=%s "
            .. "pin_fullscreened=%s allowed_over_fullscreen=%s",
        tostring(w.stable_id),
        workspace.label(ws),
        tostring(window.is_grouped(w)),
        tostring(w.floating),
        tostring(w.mapped),
        tostring(w.fullscreen),
        tostring(w.fullscreen_client),
        tostring(w.fullscreen_handler),
        tostring(w.pinned),
        tostring(w.pin_fullscreened),
        tostring(w.allowed_over_fullscreen)
    )
end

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
        trace_window_state(w)
    end)

    hl.on("window.open_early", function(w)
        if not window.is_alive(w) then
            log.trace("EVENT window.open_early: <nil or expired>")
            return
        end
        log.trace("EVENT window.open_early: %s", utils.describe_window(w))
        trace_window_state(w)
    end)

    hl.on("window.move_to_workspace", function(w)
        if not window.is_alive(w) then
            log.trace("EVENT window.move_to_workspace: <nil or expired>")
            return
        end
        log.trace("EVENT window.move_to_workspace: %s", utils.describe_window(w))
        trace_window_state(w)
    end)

    hl.on("window.update_rules", function(w)
        if not window.is_alive(w) then
            log.trace("EVENT window.update_rules: <nil or expired>")
            return
        end
        log.trace("EVENT window.update_rules: %s", utils.describe_window(w))
        trace_window_state(w)
    end)

    hl.on("window.pin", function(w)
        if not window.is_alive(w) then
            log.trace("EVENT window.pin: <nil or expired>")
            return
        end
        log.trace("EVENT window.pin: %s", utils.describe_window(w))
        trace_window_state(w)
    end)
end

return M
