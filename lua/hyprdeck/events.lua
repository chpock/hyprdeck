-- hyprdeck.events — production event subscriptions.
--
-- M.subscribe() is called ONCE from hyprdeck.setup(). It wires only the
-- handlers that mutate state or talk back to Hyprland:
--     window.open       — bootstrap + regroup
--     workspace.active  — lazy regroup of newly visible workspaces
--     config.reloaded   — reset caches + full reconcile
--     window.fullscreen — Strategy D: freeze ws + suppress unwanted cascade
--     window.close      — Strategy D: arm cascade_pending on fs+grouped
--     window.destroy    — clear fullscreen tracking + cascade_pending
--
-- Purely observational handlers (window.active, window.open_early,
-- window.move_to_workspace, window.update_rules, window.pin) live in
-- hyprdeck.diagnostics and are subscribed separately from hyprdeck.setup()
-- when the active log level is "trace".

local log = require("hyprdeck.log")
local utils = require("hyprdeck.utils")
local window = require("hyprdeck.window")
local fullscreen = require("hyprdeck.fullscreen")
local hyprsplit = require("hyprdeck.hyprsplit")
local regroup = require("hyprdeck.regroup")

local M = {}

---Wire all event handlers. Call ONCE from hyprdeck.setup().
function M.subscribe()
    ----------------------------------------------------------------------
    -- Production handlers
    ----------------------------------------------------------------------

    hl.on("window.open", function(w)
        log.debug("EVENT window.open: %s", utils.describe_window(w))
        if w ~= nil then
            log.debug("  state: ws=%s floating=%s fullscreen=%s mapped=%s grouped=%s",
                tostring(w.workspace and w.workspace.id),
                tostring(w.floating),
                tostring(w.fullscreen),
                tostring(w.mapped),
                tostring(window.is_grouped(w)))
        end

        regroup.ensure_first_window_is_group(w)
        if w ~= nil and w.workspace ~= nil then
            regroup.regroup_workspace(w.workspace)
        end
    end)

    hl.on("workspace.active", function(ws)
        log.debug("EVENT workspace.active: ws=%s", tostring(ws and ws.id))
        if ws == nil then ws = hl.get_active_workspace() end
        if ws == nil then return end
        regroup.regroup_workspace(ws)
    end)

    hl.on("config.reloaded", function()
        log.info("Config reload detected, reconciling tab groups on visible workspaces")
        hyprsplit.reset_cache()
        fullscreen.reset_state()
        regroup.regroup_all_workspaces()
    end)

    hl.on("window.fullscreen", function(w)
        log.debug("EVENT window.fullscreen: %s, fullscreen now = %s",
            utils.describe_window(w), tostring(w and w.fullscreen))
        if w ~= nil then
            log.debug("  state: ws=%s grouped=%s floating=%s",
                tostring(w.workspace and w.workspace.id),
                tostring(window.is_grouped(w)),
                tostring(w.floating))
        end

        if w == nil or w.workspace == nil then return end

        local fs = w.fullscreen
        local ws_id = w.workspace.id

        if fs ~= nil and fs ~= 0 then
            -- Entered fullscreen.
            -- Suppress unwanted cascade after a fullscreen close;
            -- otherwise note the new fullscreen window so its workspace
            -- gets frozen (regroup/ensure skip it).
            if fullscreen.cascade_pending_workspace == ws_id then
                log.info("Suppressing fullscreen cascade on %s", utils.describe_window(w))
                fullscreen.cascade_pending_workspace = nil
                hl.dispatch(hl.dsp.window.fullscreen({ window = w }))
                return
            end
            fullscreen.note(w)
        else
            -- Exited fullscreen.
            fullscreen.clear(w)
            if not fullscreen.workspace_has_fullscreen(w.workspace)
                and fullscreen.cascade_pending_workspace ~= ws_id
            then
                -- Workspace fully thawed and no close-cascade is pending,
                -- so reconciliation can resume immediately.
                regroup.regroup_workspace(w.workspace)
            end
        end
    end)

    hl.on("window.close", function(w)
        log.debug("EVENT window.close: %s", utils.describe_window(w))
        if w ~= nil then
            log.debug("  state at close: ws=%s floating=%s fullscreen=%s grouped=%s",
                tostring(w.workspace and w.workspace.id),
                tostring(w.floating),
                tostring(w.fullscreen),
                tostring(window.is_grouped(w)))
        end

        if w ~= nil
            and window.is_grouped(w)
            and w.fullscreen
            and w.fullscreen ~= 0
            and w.workspace
        then
            fullscreen.cascade_pending_workspace = w.workspace.id
            log.debug("cascade_pending: workspace %s expected to cascade fullscreen",
                tostring(fullscreen.cascade_pending_workspace))
        end
    end)

    hl.on("window.destroy", function(w)
        log.debug("EVENT window.destroy: %s", utils.describe_window(w))

        fullscreen.clear(w)

        if w ~= nil
            and w.workspace
            and fullscreen.cascade_pending_workspace == w.workspace.id
        then
            log.debug("cascade_pending cleared on destroy (no cascade fired)")
            fullscreen.cascade_pending_workspace = nil
        end
    end)
end

return M
