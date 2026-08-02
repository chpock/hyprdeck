-- hyprdeck.dispatchers — build-time dispatcher constructors that return
-- closures suitable for `hl.bind(...)`.
--
-- All dispatcher constructors:
--   * Validate args at BUILD time (when hl.bind() is being assembled).
--   * On validation error: log.error + return a no-op function (never nil,
--     because hl.bind would crash on nil).
--   * On success: return a closure that performs the action at PRESS time.

local log = require("hyprdeck.log")
local utils = require("hyprdeck.utils")
local window = require("hyprdeck.window")
local workspace = require("hyprdeck.workspace")
local group = require("hyprdeck.group")
local regroup = require("hyprdeck.regroup")
local hyprsplit = require("hyprdeck.hyprsplit")

local M = { dsp = { window = {} } }

local NOOP = function() end

---Focus dispatcher.
---
---Two modes selected by args:
---  * direction-ONLY: `{ direction = "left"|"right"|"up"|"down" }` —
---    group-aware focus. For horizontal directions inside a multi-member
---    group, the focus moves to the prev/next group tab; otherwise it
---    delegates to Hyprland's spatial focus. Vertical always delegates.
---  * passthrough: any other shape. Delegates verbatim to `hl.dsp.focus(args)`
---    after running `args.workspace` through hyprsplit translation when
---    hyprsplit is loaded. This keeps existing focus-by-workspace,
---    focus-by-monitor, etc. bindings working unchanged.
---
---`direction` MUST be the only key in direction-mode — pairing it with
---workspace/monitor/etc. is an error.
---@param args table
---@return function
function M.dsp.focus(args)
    log.debug("dsp.focus: build with args=%s", utils.inspect(args))

    if type(args) ~= "table" then
        log.error("dsp.focus: expected table args, got %s", type(args))
        return NOOP
    end

    -- direction-only (group-aware) mode --------------------------------------
    if args.direction ~= nil then
        local direction = utils.normalize_direction(args.direction)
        if direction == nil then
            log.error("dsp.focus: invalid direction %q", tostring(args.direction))
            return NOOP
        end

        -- direction must be the ONLY key.
        for k in pairs(args) do
            if k ~= "direction" then
                log.error("dsp.focus: 'direction' must be the only argument, also got %q",
                    tostring(k))
                return NOOP
            end
        end

        return function()
            log.trace("dsp.focus[direction=%s]: trigger", direction)

            if direction == "up" or direction == "down" then
                log.debug("  vertical direction, delegating to spatial focus")
                hl.dispatch(hl.dsp.focus({ direction = direction }))
                return
            end

            local w = hl.get_active_window()
            if w == nil then
                log.debug("  no active window, delegating spatial")
                hl.dispatch(hl.dsp.focus({ direction = direction }))
                return
            end

            local pos, size = group.position_in_group(w)
            if pos == nil or size == nil or size <= 1 then
                log.debug("  not in group (or size<=1), delegating spatial")
                hl.dispatch(hl.dsp.focus({ direction = direction }))
                return
            end

            if direction == "left" then
                if pos > 1 then
                    log.debug("  prev tab in group")
                    hl.dispatch(hl.dsp.group.prev({ window = w }))
                else
                    log.debug("  at left edge of group, delegating spatial")
                    hl.dispatch(hl.dsp.focus({ direction = direction }))
                end
            else
                if pos < size then
                    log.debug("  next tab in group")
                    hl.dispatch(hl.dsp.group.next({ window = w }))
                else
                    log.debug("  at right edge of group, delegating spatial")
                    hl.dispatch(hl.dsp.focus({ direction = direction }))
                end
            end
        end
    end

    -- passthrough mode -------------------------------------------------------
    return function()
        log.trace("dsp.focus[passthrough]: trigger args=%s", utils.inspect(args))

        local effective = args
        if args.workspace ~= nil then
            local ws_arg = tostring(args.workspace)
            local resolved = hyprsplit.translate_workspace(ws_arg)
            if resolved ~= ws_arg then
                -- Shallow copy so we don't mutate the user's args table
                -- (the same args closure is captured on every keypress).
                effective = {}
                for k, v in pairs(args) do effective[k] = v end
                effective.workspace = resolved
                log.debug("  hyprsplit translated workspace %s -> %s", ws_arg, resolved)
            end
        end
        hl.dispatch(hl.dsp.focus(effective))
    end
end

---Window-move dispatcher.
---
---Three modes selected by args (mutually exclusive, EXACTLY ONE required):
---  * `{ direction = ... }`: group-aware reorder + cross-group merge.
---      Within group: hl.dsp.group.move_window (forward/backward by 1).
---      Across groups: hl.dsp.window.move with into_or_create_group. With no
---      local candidate, or when an attempted merge leaves a grouped window's
---      membership unchanged, eject that edge member into a standalone tile
---      (unless it is the sole member of its group — eject has no meaningful
---      effect on a singleton). This is intentional edge-move behavior, not
---      error recovery.
---  * `{ workspace = sel, follow? = bool }`: eject from group first, then
---      hl.dsp.window.move with workspace selector. The selector is run
---      through hyprsplit translation when hyprsplit is loaded so that
---      e.g. `workspace = "3"` resolves to the per-monitor local workspace.
---  * `{ monitor = sel, follow? = bool }`: eject from group first, then
---      hl.dsp.window.move with monitor selector. No translation needed.
---
---`follow` (workspace/monitor modes only) controls whether focus follows
---the moved window.
---@param args table
---@return function
function M.dsp.window.move(args)
    log.debug("dsp.window.move: build with args=%s", utils.inspect(args))

    if type(args) ~= "table" then
        log.error("dsp.window.move: expected table args, got %s", type(args))
        return NOOP
    end

    local mode_count = 0
    if args.direction ~= nil then mode_count = mode_count + 1 end
    if args.workspace ~= nil then mode_count = mode_count + 1 end
    if args.monitor   ~= nil then mode_count = mode_count + 1 end

    if mode_count ~= 1 then
        log.error("dsp.window.move: exactly one of direction|workspace|monitor required, got %d",
            mode_count)
        return NOOP
    end

    local direction = nil
    if args.direction ~= nil then
        direction = utils.normalize_direction(args.direction)
        if direction == nil then
            log.error("dsp.window.move: invalid direction %q", tostring(args.direction))
            return NOOP
        end
    end

    local target_workspace = args.workspace
    local target_monitor = args.monitor
    local follow = args.follow

    return function()
        log.trace("dsp.window.move: trigger")

        local w = hl.get_active_window()
        if w == nil then
            log.debug("  no active window, bailing")
            return
        end

        -- Workspace / monitor mode -----------------------------------------
        if target_workspace ~= nil or target_monitor ~= nil then
            if window.is_grouped(w) then
                log.debug("  ejecting from group before cross-target move: %s",
                    utils.describe_window(w))
                group.eject(w)
            end

            local dispatch_args = { window = w }
            if follow ~= nil then dispatch_args.follow = follow end

            if target_workspace ~= nil then
                local ws_arg = tostring(target_workspace)
                local resolved = hyprsplit.translate_workspace(ws_arg)
                dispatch_args.workspace = resolved
                if resolved ~= ws_arg then
                    log.info("dsp.window.move: workspace %s -> %s (hyprsplit, follow=%s): %s",
                        ws_arg, resolved, tostring(follow), utils.describe_window(w))
                else
                    log.info("dsp.window.move: workspace %s (follow=%s): %s",
                        ws_arg, tostring(follow), utils.describe_window(w))
                end
            else
                dispatch_args.monitor = target_monitor
                log.info("dsp.window.move: monitor %s (follow=%s): %s",
                    tostring(target_monitor), tostring(follow), utils.describe_window(w))
            end

            -- Capture the source before moving so a successful no-op does not
            -- bootstrap a new group on the source workspace.
            local source_workspace = w.workspace

            -- `hl.dispatch` calls the Lua dispatcher synchronously. When it
            -- returns, Hyprland has completed moveToWorkspace, including the
            -- window's workspace/monitor updates and layout-target placement.
            -- Reading `w.workspace` below therefore yields the destination,
            -- rather than a queued or stale source workspace.
            local result = hl.dispatch(hl.dsp.window.move(dispatch_args))

            if result and result.ok then
                local destination_workspace = w.workspace
                if destination_workspace ~= nil and destination_workspace ~= source_workspace then
                    -- `group_on_movetoworkspace` remains necessary for the
                    -- normal case: it joins the moved window to an existing
                    -- destination group. It deliberately cannot bootstrap an
                    -- empty workspace, though: Hyprland requires exactly one
                    -- pre-existing visible window which is already grouped.
                    -- Create that first, one-member group explicitly here.
                    regroup.ensure_first_window_is_group(w)
                end
            else
                log.debug("dsp.window.move: native %s dispatch failed for %s",
                    target_workspace and "workspace" or "monitor",
                    utils.describe_window(w))
            end
            return
        end

        -- Direction mode ---------------------------------------------------
        local pos, size = group.position_in_group(w)

        -- In-group reorder.
        if pos ~= nil and size ~= nil then
            if direction == "left" and pos > 1 then
                log.debug("  in-group reorder backward: %s", utils.describe_window(w))
                hl.dispatch(hl.dsp.group.move_window({ forward = false, window = w }))
                return
            end
            if direction == "right" and pos < size then
                log.debug("  in-group reorder forward: %s", utils.describe_window(w))
                hl.dispatch(hl.dsp.group.move_window({ forward = true, window = w }))
                return
            end
        end

        -- Cross-group merge or eject.
        local has_neighbor = workspace.has_neighbor_in_direction(w, direction)
        if has_neighbor then
            log.debug("  has neighbor in %s, attempting into_or_create_group", direction)
            local before_sig = group.membership_signature(w)
            hl.dispatch(hl.dsp.window.move({
                into_or_create_group = direction,
                window = w,
            }))
            local after_sig = group.membership_signature(w)
            if before_sig ~= nil and before_sig == after_sig then
                -- A directional edge move that cannot produce a new group
                -- intentionally detaches the active edge member. Treating
                -- this as a standalone-tile move keeps the binding useful at
                -- a group boundary; it is not a recovery from an error.
                log.debug("  into_or_create_group no-op detected, ejecting instead")
                group.eject(w)
            end
        else
            -- At a group edge with no directional candidate, detach the
            -- active member into its own tile (multi-member groups only;
            -- eject on a singleton is a no-op). This gives the directional
            -- binding a useful edge action instead of silently doing nothing.
            if size ~= nil and size > 1 then
                log.debug("  no neighbor in %s, ejecting edge member", direction)
                group.eject(w)
            else
                log.debug("  no neighbor in %s, singleton or ungrouped; leaving untouched", direction)
            end
        end
    end
end

return M
