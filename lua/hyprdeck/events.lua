-- hyprdeck.events — production event ingestion.
--
-- M.subscribe() is called ONCE from hyprdeck setup. Its handlers only capture
-- primitive state and queue work:
--     window.open       — queue bootstrap/regroup for the next timer tick
--     window.update_state — queue regroup when a standalone window returns to tiling
--     workspace.active  — queue a regroup on workspace activation
--     config.reloaded   — reset caches/state + arm the reload latch
--     config.props_refreshed — queue reconcile after property refresh finishes
--     window.fullscreen — record possible inheritance + queue settlement
--     window.close      — snapshot grouped fullscreen source before removal
--
-- These callbacks deliberately never mutate groups or fullscreen state. Most
-- execute inside Hyprland's C++ transactions, so dispatching from them can
-- change what the still-running transaction sees. coordinator.lua performs all
-- effects from a later timer tick after resolving fresh objects.
--
-- Purely observational handlers (window.active, window.open_early,
-- window.move_to_workspace, window.update_rules, window.pin) live in
-- hyprdeck.diagnostics and are subscribed separately when trace logging is on.

local log = require("hyprdeck.log")
local utils = require("hyprdeck.utils")
local window = require("hyprdeck.window")
local workspace = require("hyprdeck.workspace")
local fullscreen = require("hyprdeck.fullscreen")
local hyprsplit = require("hyprdeck.hyprsplit")
local coordinator = require("hyprdeck.coordinator")

local M = {}

---Runtime property refreshes are common and must not all trigger a global
---regroup. This latch associates only the refresh scheduled by config reload
---with the one full-workspace reconciliation that reload requires.
local reload_pending = false

---Wire all event handlers. Call ONCE from hyprdeck setup; duplicate handlers
---would ingest each causal event twice and make close matching ambiguous.
function M.subscribe()
    hl.on("window.open", function(w)
        -- window.open normally carries a live object, but guarding first keeps
        -- one API anomaly from turning every following field read into an
        -- expired-object warning cascade.
        if not window.is_alive(w) then
            log.debug("EVENT window.open: <nil or expired>")
            return
        end

        local ws = w.workspace
        log.debug("EVENT window.open: %s", utils.describe_window(w))
        log.debug("  state: ws=%s floating=%s fullscreen=%s mapped=%s grouped=%s",
            workspace.label(ws),
            tostring(w.floating),
            tostring(w.fullscreen),
            tostring(w.mapped),
            tostring(window.is_grouped(w)))

        local key = workspace.key(ws)
        if key ~= nil then
            -- In 0.56.0 this Lua event fires before Hyprland handles initial
            -- focus and requested fullscreen. Since 0.56.1 it fires from
            -- openLate, after those steps but still inside mapWindow(). In
            -- 0.57 the workspace's ready() call follows openLate.
            -- Even a non-fullscreen open can emit nested events via group.auto_group.
            -- Queue only the workspace key so the coordinator reads live group
            -- and fullscreen state after mapWindow() returns.
            coordinator.request(key, "window.open")
        end
    end)

    -- COMPAT(Hyprland 0.56.x): window.update_state is not registered by Hyprland.
    -- Unknown hl.on names record a config error even inside pcall. Remove the
    -- version check when 0.56 support ends.
    if utils.hyprland_version.at_least(0, 57, 0) then
        hl.on("window.update_state", function(w, changes)
            -- Hyprland reports net changes. An absent float field (such as on
            -- pin-only updates) is not a return to tiling.
            if changes.float ~= false or not window.is_alive(w) then return end
            ---@cast w -nil

            -- Another listener can change the window after the native snapshot.
            -- A group can also report a float change for each of its tabs;
            -- retiled tabs that already have a group do not need reconciliation.
            if not w.mapped or w.floating or window.is_grouped(w) then return end

            -- Even though this event is deferred by Hyprland, the coordinator
            -- must settle any pending fullscreen repair before grouping. Pass
            -- only the ordinary workspace key, then let it recheck live state.
            local key = workspace.key(w.workspace)
            if key ~= nil then coordinator.request(key, "window.update_state") end
        end)
    end

    hl.on("workspace.active", function(ws)
        if ws == nil then ws = hl.get_active_workspace() end
        log.debug("EVENT workspace.active: ws=%s", workspace.label(ws))
        local key = workspace.key(ws)
        if key == nil then return end

        -- Workspace activation can occur inside a focus dispatcher. Deferring
        -- prevents the activation transaction from observing our group edits.
        -- In 0.57, monitor:set_workspace() can show an existing workspace on
        -- an unfocused monitor without emitting workspace.active. If nothing
        -- is queued there, a loose tile waits for another subscribed event.
        coordinator.request(key, "workspace.active")
    end)

    hl.on("config.reloaded", function()
        log.info("Config reload detected, waiting for native property refresh")
        -- On a successful reload, config.reloaded reaches the new handlers.
        -- If the main file fails its initial syntax check, the old handlers
        -- receive it instead. In that retained state a workspace binding may
        -- use its untranslated selector after this reset: Hyprland has already
        -- removed hyprsplit from package.loaded. Discard pending work in
        -- either case.
        hyprsplit.reset_cache()
        coordinator.reset_state()

        -- Hyprland schedules REFRESH_ALL before emitting config.reloaded.
        -- Wait for config.props_refreshed before queueing a regroup: rules,
        -- layouts and decorations may not have been refreshed yet.
        reload_pending = true
    end)

    hl.on("config.props_refreshed", function(executed_as_scheduled)
        log.debug("EVENT config.props_refreshed: scheduled=%s reload_pending=%s",
            tostring(executed_as_scheduled), tostring(reload_pending))
        if not reload_pending then
            -- Runtime hl.config() calls emit this event too. They are unrelated
            -- to module reload and must not cause a repository-wide regroup.
            return
        end

        reload_pending = false
        log.info("Property refresh completed, queueing tab-group reconciliation")

        -- The callback still runs inside PropRefresher, so it only queues keys;
        -- coordinator performs all group mutations on the following timer tick.
        coordinator.request_all("config.props_refreshed")
    end)

    hl.on("window.fullscreen", function(w)
        if not window.is_alive(w) then
            log.debug("EVENT window.fullscreen: <nil or expired>")
            return
        end

        local ws = w.workspace
        log.debug("EVENT window.fullscreen: %s, fullscreen now = %s",
            utils.describe_window(w), tostring(w.fullscreen))
        log.debug("  state: ws=%s grouped=%s floating=%s client=%s handler=%s",
            workspace.label(ws),
            tostring(window.is_grouped(w)),
            tostring(w.floating),
            tostring(w.fullscreen_client),
            tostring(w.fullscreen_handler))

        local key = workspace.key(ws)
        if key == nil then
            -- Event diagnostics may observe a scratchpad, but production reducers
            -- and the coordinator own no automatic effects there. Explicit
            -- hyd.dsp.* calls remain user-operated and are deliberately unaffected.
            return
        end

        -- The reducer only records causal evidence here. Performing the unset
        -- synchronously would be another mutation inside FullscreenController.
        fullscreen.note_fullscreen(w, key)
        coordinator.request(key, "window.fullscreen")
    end)

    hl.on("window.close", function(w)
        if not window.is_alive(w) then
            log.debug("EVENT window.close: <nil or expired>")
            return
        end

        local ws = w.workspace
        log.debug("EVENT window.close: %s", utils.describe_window(w))
        log.debug("  state at close: ws=%s floating=%s fullscreen=%s grouped=%s client=%s handler=%s",
            workspace.label(ws),
            tostring(w.floating),
            tostring(w.fullscreen),
            tostring(window.is_grouped(w)),
            tostring(w.fullscreen_client),
            tostring(w.fullscreen_handler))

        local key = workspace.key(ws)
        if key ~= nil then
            -- Hyprland emits close before clearing fullscreen and before asking
            -- for nextInGroup. Snapshotting now preserves the only reliable
            -- causal link, while deferring all effects prevents creating a new
            -- group successor for an originally standalone closing window.
            fullscreen.note_close(w, key)
            coordinator.request(key, "window.close")
        end
    end)

    -- There is intentionally no window.destroy production handler. Hyprland's
    -- destroy event exposes an already-expired object, so it cannot add identity
    -- information beyond the earlier close event and only causes warning spam.
end

return M
