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
---  * `{ direction = ... }`: reorder, transfer one tab, or split it into a new group.
---      Within group: hl.dsp.group.move_window (forward/backward by 1).
---      Across groups: hl.dsp.window.move with into_or_create_group. A rejected
---      directional target leaves source membership unchanged and is treated as a
---      no-op. With no local candidate, eject the edge member and immediately
---      create a focused singleton group, preserving the user's explicit split
---      across later automatic reconciliation. A sole member stays unchanged.
---  * `{ workspace = sel, follow? = bool }`: structurally detach one member with
---      HL.Group:remove, then hl.dsp.window.move with workspace selector. The
---      selector is run
---      through hyprsplit translation when hyprsplit is loaded so that
---      e.g. `workspace = "3"` resolves to the per-monitor local workspace.
---  * `{ monitor = sel, follow? = bool }`: leave grouped members in place unless
---      the monitor resolves to a different active workspace; then use the same
---      direct detach and hl.dsp.window.move with the monitor selector.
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
        ---@cast w HL.Window

        -- Workspace / monitor mode -----------------------------------------
        if target_workspace ~= nil or target_monitor ~= nil then
            if window.is_grouped(w) then
                if target_monitor ~= nil then
                    -- Resolve at keypress: the monitor can be absent, or a
                    -- relative selector can resolve to the current workspace.
                    -- Checking after detach would leave a loose tile even when
                    -- the native move fails or returns success without moving.
                    local monitor = hl.get_monitor(target_monitor)
                    if monitor ~= nil and type(target_monitor) == "userdata" then
                        -- The lookup accepts a live object directly, but the move
                        -- resolves that object's name as a monitor selector.
                        monitor = hl.get_monitor(monitor.name)
                    end
                    local destination = monitor and monitor.active_workspace
                    if destination == nil then
                        log.warning("dsp.window.move: no destination workspace for monitor %s",
                            tostring(target_monitor))
                        return
                    end
                    -- Compare workspaces, not monitors: a special workspace
                    -- can move to the same monitor's ordinary active workspace.
                    if destination == w.workspace then
                        return
                    end
                    -- The native dispatch resolves the original selector again
                    -- after detach. This check does not make the move atomic.
                end
                local moving_stable_id = w.stable_id
                log.debug("  detaching one group member before cross-target move: %s",
                    utils.describe_window(w))
                if not group.detach_for_move(w) then
                    -- Never continue with grouped post-state. Hyprland treats a
                    -- workspace change on one grouped member as a group workspace
                    -- update and moves every member, violating this dispatcher's
                    -- contract to move only the active window.
                    -- The helper may have observed that `w` expired. Logging only
                    -- the primitive snapshot avoids reading multiple properties
                    -- from known-expired userdata and producing one native warning
                    -- per access.
                    log.warning("dsp.window.move: refusing cross-target move after failed detach, stable_id=%s",
                        tostring(moving_stable_id))
                    return
                end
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

            -- The Lua API has no single action to detach a tab and move it to a
            -- workspace or monitor. Adding `out_of_group` to the move arguments
            -- would not detach it: `hl.dsp.window.move` selects the workspace
            -- or monitor action first.
            --
            -- A workspace selector can create its destination after the detach
            -- check but before the native move. A `workspace.created` listener
            -- (0.56.x) or a `workspace.created_early` listener (0.57) can then
            -- put `w` back in a group, causing Hyprland to move the whole group.
            -- On this path 0.57 calls ready() after the move; if it emits
            -- `workspace.created`, its listeners still run before dispatch
            -- returns. A monitor selector uses the monitor's existing active
            -- workspace instead of creating one.
            --
            -- `hl.dispatch` calls the Lua dispatcher synchronously. When it
            -- returns, Hyprland has completed moveToWorkspace, including the
            -- window's workspace/monitor updates and layout-target placement.
            -- Read `w.workspace` for the window's actual workspace at return.
            -- It can differ from the requested destination if a synchronous
            -- listener has already moved the window again.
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
        ---@cast direction "left"|"right"|"up"|"down"

        -- A locally locked source is an explicit request not to repartition or
        -- reorder that deck. Neither native group.move_window nor out_of_group
        -- enforces this local flag, so preflight it before every directional
        -- branch. This remains stricter than binds.ignore_group_lock by design.
        if w.group ~= nil and w.group.locked then
            log.debug("  source group is locked; leaving membership and order unchanged")
            return
        end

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

        -- Skip the native search when no tiled window lies in this direction on
        -- the source workspace: Hyprland could otherwise fall back to another
        -- monitor instead of splitting the tab. A local candidate only enables
        -- the search; Hyprland receives a direction, not the candidate window.
        local has_neighbor = workspace.has_neighbor_in_direction(w, direction)
        if has_neighbor then
            log.debug("  has neighbor in %s, attempting into_or_create_group", direction)
            local before_sig = group.membership_signature(w)
            -- On a successful transfer, `into_or_create_group` removes `w` from
            -- its group (if any) before adding it to the target. Calling the
            -- target's `Group:add` with a still-grouped `w` would move every
            -- source tab instead.
            local result = hl.dispatch(hl.dsp.window.move({
                into_or_create_group = direction,
                window = w,
            }))
            local after_sig = group.membership_signature(w)

            if result == nil or result.ok ~= true then
                log.warning("  directional group transfer failed: %s", utils.describe_window(w))
            elseif before_sig == after_sig then
                -- A spatial target existed but native policy rejected the
                -- transfer (for example, a locked/denied target or global lock).
                -- Ejecting here would turn "move into that group" into the
                -- unrelated command "create another group", so preserve the
                -- source membership and treat rejection as a deliberate no-op.
                -- Hyprland can first wrap a standalone target in a singleton
                -- before discovering its deny rule, so this check guarantees the
                -- source remains unchanged, not that every target-side callback
                -- was side-effect free.
                log.debug("  directional group transfer was rejected; leaving source membership unchanged")
            end
        else
            -- No target means crossing the groupbar edge is an explicit request
            -- to split this member into a new deck. A bare standalone would be
            -- indistinguishable from an accidental orphan and later regrouping
            -- would fold it back into the leftmost group, so preserve intent as
            -- a native singleton group immediately.
            if size ~= nil and size > 1 then
                log.debug("  no neighbor in %s, creating singleton from edge member", direction)
                group.eject_to_singleton(w, direction)
            else
                log.debug("  no neighbor in %s, singleton or ungrouped; leaving untouched", direction)
            end
        end
    end
end

return M
