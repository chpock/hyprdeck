-- hyprdeck.regroup — high-level regrouping logic.
--
-- This module owns the policy that standalone tiled windows join one explicit
-- primary group on each ordinary workspace. It deliberately does not merge
-- pre-existing secondary groups: passing one of their members to HL.Group:add
-- would merge the entire source group, which is a separate user-visible policy.
-- Automatic reconciliation runs from settled coordinator batches, never inside
-- the originating Hyprland event callback. The first-window helper is also used
-- synchronously by a user-invoked dispatcher, but only after that dispatcher's
-- primary native move has returned.

local log = require("hyprdeck.log")
local utils = require("hyprdeck.utils")
local window = require("hyprdeck.window")
local workspace = require("hyprdeck.workspace")
local fullscreen = require("hyprdeck.fullscreen")
local group = require("hyprdeck.group")

local M = {}

---Bootstrap a tab group after a user dispatcher moves the first tile to a workspace.
---
---Hyprland's group_on_movetoworkspace behavior can join a moved window to an
---existing destination group, but it cannot create a group on an otherwise
---empty destination. hyd.dsp.window.move calls this helper after its native
---workspace/monitor move has returned so that lone destination tile becomes the
---one-member seed which future tiles can join.
---
---The fast path is restricted to the first and only tile. If more tiles exist,
---the moved window is not necessarily the intended primary target; the full
---regroup pipeline, when separately requested, must choose from the complete
---settled workspace and preserve current/focus state around additions. This
---helper does not itself queue that later reconciliation.
---
---The helper also refuses to bootstrap while the workspace is fullscreen or an
---event batch emitted by the move remains unsettled. The primary dispatch has
---returned, but its synchronous events can still require deferred fullscreen or
---group reconciliation before another membership mutation is safe.
---@param w HL.Window|nil
function M.ensure_first_window_is_group(w)
    log.debug("regroup.ensure_first_window_is_group: %s", utils.describe_window(w))

    if w == nil then
        log.debug("  no window, skipping")
        return
    end

    if not window.is_tiled(w) then
        log.debug("  not a tile candidate, skipping")
        return
    end

    if window.is_grouped(w) then
        log.debug("  already grouped, skipping")
        return
    end

    local ws = w.workspace
    if ws == nil then
        log.info("Window has no workspace: %s", utils.describe_window(w))
        return
    end

    if ws.special then
        log.debug("  ws %s is special, skipping", workspace.label(ws))
        return
    end

    if fullscreen.workspace_is_frozen(ws) then
        -- Native fullscreen and the reducer's unsettled state are both reasons
        -- to leave this destination for the coordinator's later live-state pass.
        log.debug("  ws %s is fullscreen or unsettled, skipping (workspace frozen)",
            workspace.label(ws))
        return
    end

    local windows = workspace.tiled_windows(ws)

    if #windows ~= 1 then
        -- Once more than one tile exists, the moved window is not necessarily
        -- the leftmost or intended primary target. This empty-destination helper
        -- must not make that larger policy decision from one dispatcher window.
        log.debug("  not the only tiled window on ws %s (count=%d), skipping",
            workspace.label(ws), #windows)
        return
    end

    -- The shared helper verifies both ActionResult and one-member post-state.
    -- Calling group.toggle directly here would leave this synchronous dispatcher
    -- path weaker than the settled automatic bootstrap path.
    if not group.ensure_singleton(w) then
        log.warning("Failed to create initial group on workspace %s", workspace.label(ws))
    end
end

---@class hyprdeck.RegroupRestoreState
---@field original_current_id hyprdeck.StableWindowId|nil Stable identity of target.current before additions.
---@field active_id hyprdeck.StableWindowId|nil Stable identity of the active tile when it can join the target.

---Find the leftmost existing group whose exposed local policy accepts additions.
---
---The input list is ordered by horizontal position. Returning the first eligible
---group keeps fallback deterministic without asking Hyprland to resolve a
---directional neighbor. Directional lookup cannot see hidden workspaces and
---expresses a user move, not the weaker policy "choose the likely primary deck".
---When windows share the same x coordinate, their choice remains unspecified;
---stable-ID ordering would invent creation-order policy with no spatial meaning.
---
---Locally locked and denied groups are skipped rather than causing reconciliation
---to stop at the first groupbar. These fields cannot predict global `lockgroups`
---or every source-window rule; final acceptance still comes from Group:add and
---its post-state check. The first standalone tile is returned separately as a
---possible bootstrap anchor when no exposed eligible group exists.
---The caller performs that mutation so target discovery remains a pure snapshot
---operation and all group creation goes through group.ensure_singleton.
---@param windows HL.Window[]
---@param ws HL.Workspace
---@return HL.Group|nil target_group
---@return HL.Window|nil bootstrap_anchor
local function find_target_group(windows, ws)
    local seen_groups = {}
    local bootstrap_anchor = nil

    for _, w in ipairs(windows) do
        if window.is_alive(w) then
            local existing = w.group
            if existing == nil then
                -- The list is spatially sorted, so the first orphan is also the
                -- deterministic anchor if every existing group rejects additions.
                if bootstrap_anchor == nil then bootstrap_anchor = w end
            elseif not seen_groups[existing] then
                -- All members of one group share a layout target and can appear
                -- consecutively in the window list. Evaluate each native group
                -- only once so logs and policy checks describe groups, not tabs.
                seen_groups[existing] = true
                if not existing.denied and not existing.locked then
                    log.debug("regroup: ws=%s selected leftmost eligible target group",
                        workspace.label(ws))
                    return existing, bootstrap_anchor
                end
                log.debug("regroup: ws=%s skipping target group (denied=%s locked=%s)",
                    workspace.label(ws), tostring(existing.denied), tostring(existing.locked))
            end
        end
    end

    return nil, bootstrap_anchor
end

---Capture the UI state that direct group additions are about to disturb.
---
---CGroup::add always makes the inserted window current. Its visibility update
---input-blocks the previous current member and can clear global keyboard focus
---when that member was active. We therefore remember both the target's original
---current member and the active tile before the first mutation.
---
---Only immutable stable IDs are retained. Group member indices may shift after
---an insertion, and assuming target.current still names the same window would
---restore the wrong tab. The active window is recorded only
---when it is a tiled member of this target or a standalone tile that may join it;
---focus on another group or workspace must remain outside this operation.
---@param target_group HL.Group
---@param ws HL.Workspace
---@return hyprdeck.RegroupRestoreState
local function capture_restore_state(target_group, ws)
    local state = {
        original_current_id = nil,
        active_id = nil,
    }

    local current = target_group.current
    if window.is_alive(current) then
        ---@cast current HL.Window
        state.original_current_id = current.stable_id
    end

    local active = hl.get_active_window()
    if not window.is_alive(active) then
        return state
    end
    ---@cast active HL.Window

    local active_group = active.group
    -- A standalone active tile is allowed here because it can become a target
    -- member later. restore_group_state will prefer it only after membership is
    -- proven; if Group:add rejects it, the original current remains the fallback.
    if active.workspace == ws
        and (active_group == nil or active_group == target_group)
        and window.is_tiled(active)
    then
        state.active_id = active.stable_id
    end

    return state
end

---A group has no workspace field of its own; its current member lives on the
---group's workspace. Read it just before an add or tab switch: an earlier native
---add can emit window.update_rules, and a listener can move the whole target.
---@param target_group HL.Group
---@param ws HL.Workspace
---@return HL.Window|nil
local function current_on_workspace(target_group, ws)
    local current = target_group.current
    if current ~= nil and current.workspace == ws then return current end
    log.debug("  target group has no current member on this workspace, skipping operation")
    return nil
end

---Add one live standalone tile to the exact selected target group.
---
---The candidate is revalidated immediately before mutation because the window
---list was collected earlier in the settled batch. Expired, moved, floating,
---fullscreen, or already-grouped windows are not valid orphans anymore.
---
---The grouped-window guard is a hard safety boundary: HL.Group:add treats a
---grouped source as a request to merge every source-group member. Reconciliation
---must never trigger that larger operation implicitly.
---
---HL.Group:add exposes no ActionResult. `pcall` contains unexpected binding or
---userdata failures, while `w.group == target_group` is the authoritative success
---test for expected policy rejection paths that return normally.
---@param target_group HL.Group
---@param w HL.Window
---@param ws HL.Workspace
---@return boolean added
local function add_orphan_to_group(target_group, w, ws)
    if not window.is_alive(w) then
        log.debug("  expired window in settled list, skipping")
        return false
    end

    if w.group ~= nil then
        -- This is not merely an idempotence check: passing this value onward
        -- would merge its entire source group into target_group.
        log.info("  already grouped: %s", utils.describe_window(w))
        return false
    end

    -- Group:add adopts the target's workspace. Both ends must still be local:
    -- checking only the orphan would pull it after a target moved by a callback.
    if w.workspace ~= ws or not window.is_tiled(w) then
        log.debug("  orphan no longer belongs to this tiled workspace: %s",
            utils.describe_window(w))
        return false
    end
    if current_on_workspace(target_group, ws) == nil then return false end

    local stable_id = w.stable_id
    log.info("  adding orphan to target group: %s", utils.describe_window(w))
    local ok, err = pcall(function()
        target_group:add(w)
    end)

    -- A Lua exception and a normal-return binding rejection are different
    -- failure channels, hence pcall plus explicit membership verification.
    if not ok then
        log.warning("  direct group add failed for stable_id=%s: %s",
            tostring(stable_id), tostring(err))
        return false
    end
    if not window.is_alive(w) or w.group ~= target_group then
        log.warning("  direct group add was rejected for stable_id=%s", tostring(stable_id))
        return false
    end

    return true
end

---Create a singleton when target discovery/bootstrap cannot produce a usable deck.
---
---The normal fallback is to add every orphan to one leftmost eligible group.
---A singleton is the last resort when no existing or newly bootstrapped group can
---be used as a common target. This keeps the user-visible invariant that every
---ordinary tile has a groupbar without mutating a locked/denied existing group.
---
---Live state is revalidated because earlier bootstrap or policy checks can emit
---synchronous callbacks. A window that moved, floated, entered fullscreen, or
---joined another group must not be toggled from stale batch input.
---@param w HL.Window
---@param ws HL.Workspace
---@return boolean created
local function ensure_orphan_has_group(w, ws)
    if not window.is_alive(w) or w.group ~= nil then
        return false
    end

    if w.workspace ~= ws or not window.is_tiled(w) then
        return false
    end

    return group.ensure_singleton(w)
end

---Resolve a fresh member userdata and its one-based index from stable identity.
---
---An insertion can change member indices and always changes target.current, so
---pre-mutation indices cannot be reused. Looking through post-state also proves
---that a previously standalone active window really joined before it is chosen
---as the preferred tab.
---@param target_group HL.Group
---@param stable_id hyprdeck.StableWindowId|nil
---@return HL.Window|nil member
---@return integer|nil index
local function find_group_member(target_group, stable_id)
    if stable_id == nil then return nil, nil end

    local members = target_group.members
    if type(members) ~= "table" then return nil, nil end

    for index, member in ipairs(members) do
        if window.is_alive(member) and member.stable_id == stable_id then
            return member, index
        end
    end

    return nil, nil
end

---Make one resolved member current, then verify the complete native post-state.
---
---`group.active` is used instead of manipulating group internals because v0.56
---does not expose a direct current setter. The dispatcher uses one-based indices
---and may synchronously emit more events, so success is accepted only when the
---same stable window is current, still belongs to the selected group, and still
---resides on the workspace being reconciled.
---@param target_group HL.Group
---@param member HL.Window
---@param index integer
---@param stable_id hyprdeck.StableWindowId
---@param ws HL.Workspace
---@return boolean
local function activate_group_member(target_group, member, index, stable_id, ws)
    -- A post-dispatch check alone is too late: it would detect the move only
    -- after switching tabs on another workspace, possibly even a scratchpad.
    local current = current_on_workspace(target_group, ws)
    if current == nil then return false end

    if current.stable_id ~= stable_id then
        -- Avoid an unnecessary dispatcher call: changing to the already-current
        -- member would only create redundant visibility and event churn.
        local result = hl.dispatch(hl.dsp.group.active({
            window = member,
            index = index,
        }))
        if result == nil or result.ok ~= true then
            log.warning("  failed to restore preferred group member stable_id=%s",
                tostring(stable_id))
            return false
        end
    end

    local restored = target_group.current
    if not window.is_alive(restored) then
        log.warning("  preferred group member was not restored stable_id=%s",
            tostring(stable_id))
        return false
    end
    ---@cast restored HL.Window

    if restored.stable_id ~= stable_id
        or restored.group ~= target_group
        or restored.workspace ~= ws
    then
        log.warning("  preferred group member was not restored stable_id=%s",
            tostring(stable_id))
        return false
    end

    return true
end

---Restore keyboard focus when Group:add cleared it while hiding the old current.
---
---Current group member and globally focused window are separate Hyprland states.
---Restoring only group.current can leave the compositor with no focused window.
---Conversely, blindly focusing the preferred member would steal focus if a
---synchronous external callback already selected another window. This function
---therefore refuses to override another active window and refuses to focus onto
---a workspace that is no longer displayed. `ws.active` does not identify the
---globally focused monitor, and the API exposes no event origin, so an empty
---window focus does not prove which synchronous operation cleared it.
---
---Hyprland v0.56 exposes no raw no-warp focus API. The focus dispatcher can warp
---the cursor, matching the old move-into-group dispatcher; it is invoked only
---when no live focused window exists after current restoration.
---@param ws HL.Workspace
---@param member HL.Window
---@param stable_id hyprdeck.StableWindowId
local function restore_member_focus(ws, member, stable_id)
    local active = hl.get_active_window()
    if window.is_alive(active) then
        ---@cast active HL.Window
        if active.stable_id ~= stable_id then
            log.debug("  focus changed during merge, leaving external focus intact")
        end
        return
    end

    if not ws.active then
        -- A hidden workspace is definitely not a valid focus-restoration target.
        -- This guard cannot identify which monitor is globally focused.
        log.debug("  workspace is no longer active, skipping focus restoration")
        return
    end

    -- No window is active, although a layer or another non-window surface may
    -- still own raw keyboard focus. The public focus dispatcher is the only
    -- available v0.56 mechanism for restoring the captured window member.
    local result = hl.dispatch(hl.dsp.focus({ window = member }))
    if result == nil or result.ok ~= true then
        log.warning("  failed to restore focus to stable_id=%s", tostring(stable_id))
        return
    end

    local focused = hl.get_active_window()
    if not window.is_alive(focused) then
        log.warning("  focus was not restored to stable_id=%s", tostring(stable_id))
        return
    end
    ---@cast focused HL.Window
    if focused.stable_id ~= stable_id then
        log.warning("  focus was not restored to stable_id=%s", tostring(stable_id))
    end
end

---Choose and restore the preferred current member after all additions finish.
---
---A successfully joined active tile wins because changing the visible group tab
---away from the user's active window would immediately hide the focused client.
---If the active orphan was rejected, it is absent from target_group.members and
---the original target current is restored instead. This post-state choice is why
---the active ID cannot simply replace original_current_id before additions.
---
---When the captured active tile became a target member, the function checks
---whether another live window gained focus before calling group.active.
---group.active transfers focus when the old current owns it, so aborting that
---path avoids overriding a synchronous decision represented by another active
---window. An empty active-window result remains ambiguous. The fallback path
---restores only the target's old current and never calls the focus dispatcher.
---@param target_group HL.Group
---@param ws HL.Workspace
---@param state hyprdeck.RegroupRestoreState
local function restore_group_state(target_group, ws, state)
    local active_member, active_index = find_group_member(target_group, state.active_id)
    local old_member, old_index = find_group_member(target_group, state.original_current_id)
    -- Prefer active only when find_group_member proved it belongs to this target.
    -- A rejected active orphan therefore falls back to the original current.
    local preferred_member = active_member or old_member
    local preferred_index = active_index or old_index
    local preferred_id = active_member and state.active_id or state.original_current_id

    if preferred_member == nil or preferred_index == nil or preferred_id == nil then
        log.warning("  neither active nor original current remains in target group")
        return
    end

    local restore_focus = active_member ~= nil
    if restore_focus then
        local active = hl.get_active_window()
        if window.is_alive(active) then
            ---@cast active HL.Window
            if active.stable_id ~= state.active_id then
                -- group.active transfers focus when the old current owns it.
                log.debug("  focus changed during merge, skipping current restoration")
                return
            end
        end
    end

    if not activate_group_member(
        target_group,
        preferred_member,
        preferred_index,
        preferred_id,
        ws
    ) then
        return
    end

    if restore_focus then
        restore_member_focus(ws, preferred_member, preferred_id)
    end
end

---Reconcile every standalone tile into one explicit primary workspace group.
---
---This is intentionally a short orchestration pipeline. Target selection,
---individual native mutation, and UI-state restoration are separate helpers so
---their failure handling cannot become interleaved in one large control-flow
---block. Existing secondary groups remain untouched.
---
---The workspace must not be fullscreen or unsettled. Automatic coordinator work
---normally runs after CWindow::unmapWindow has returned and re-queries live
---state, but this guard makes the invariant independent of caller timing. It also
---covers direct/reentrant callers and pending fullscreen correction batches,
---where the workspace is not yet safe to mutate.
---@param ws HL.Workspace|nil
function M.regroup_workspace(ws)
    if ws == nil then
        log.debug("regroup.regroup_workspace: called with nil workspace")
        return
    end
    if ws.special then
        -- Scratchpads and other special workspaces have different visibility
        -- and lifecycle rules; normal workspace grouping policy does not apply.
        log.debug("regroup.regroup_workspace: ws=%s is special, skipping", workspace.label(ws))
        return
    end
    if fullscreen.workspace_is_frozen(ws) then
        -- Never trust or mutate the tiled list while fullscreen settlement is
        -- pending, even if native workspace.has_fullscreen is already false.
        log.debug("regroup.regroup_workspace: ws=%s is fullscreen or unsettled, skipping",
            workspace.label(ws))
        return
    end

    local windows = workspace.tiled_windows(ws)
    if #windows == 0 then
        log.debug("regroup.regroup_workspace: ws=%s has no tiled windows, skipping",
            workspace.label(ws))
        return
    end

    -- Horizontal sorting chooses the leftmost coordinate bucket and gives most
    -- windows a spatial insertion order. table.sort is intentionally not given a
    -- stable-ID tie-break for equal x: creation order would not express a useful
    -- tab policy, so no ordering policy is imposed on those ties. Direct
    -- Group:add itself performs no spatial lookup.
    table.sort(windows, function(a, b)
        local ax = (type(a.at) == "table" and a.at.x) or 0
        local bx = (type(b.at) == "table" and b.at.x) or 0
        return ax < bx
    end)
    log.info("Processing workspace %s with %d tiled window(s)",
        workspace.label(ws), #windows)

    local target_group, bootstrap_anchor = find_target_group(windows, ws)
    if target_group == nil and bootstrap_anchor ~= nil then
        -- No existing group can accept additions. Create a new leftmost deck
        -- from an orphan instead of violating locked/denied group policy or
        -- leaving every orphan permanently standalone.
        log.info("  bootstrapping leftmost orphan as a new target group: %s",
            utils.describe_window(bootstrap_anchor))
        if group.ensure_singleton(bootstrap_anchor) and window.is_alive(bootstrap_anchor) then
            target_group = bootstrap_anchor.group
        end
    end

    if target_group == nil then
        -- Bootstrap can fail because its selector or window state changed. Give
        -- every still-valid orphan an independent native group rather than
        -- guessing another mutation from stale state.
        for _, w in ipairs(windows) do
            ensure_orphan_has_group(w, ws)
        end
        return
    end

    -- A freshly bootstrapped group can inherit deny policy from its anchor even
    -- though existing denied groups were skipped during discovery. In that rare
    -- case, preserve every remaining orphan as a singleton; repeatedly probing
    -- the known-rejecting target would only emit native policy errors.
    if target_group.denied or target_group.locked then
        log.info("  bootstrapped target rejects additions (denied=%s locked=%s), using singletons",
            tostring(target_group.denied), tostring(target_group.locked))
        for _, w in ipairs(windows) do
            ensure_orphan_has_group(w, ws)
        end
        return
    end

    -- Capture before the first add because CGroup::add changes current and can
    -- clear focus synchronously as part of its visibility update.
    local restore_state = capture_restore_state(target_group, ws)
    local added = 0
    for _, w in ipairs(windows) do
        if add_orphan_to_group(target_group, w, ws) then
            added = added + 1
        end
    end

    -- Do not turn a failed add into a singleton here. Lua exposes local group
    -- flags but not Hyprland's global `lockgroups` state, so rejection cannot be
    -- classified safely. Leaving the orphan untouched honors an unknown lock and
    -- allows a later settled batch to retry after the user changes that state.

    -- Restoration is gated on confirmed post-state membership. If an external
    -- synchronous callback adds and then removes the orphan before verification,
    -- this boolean result cannot distinguish that transient mutation from a
    -- normal rejection; repairing such third-party reentrancy is out of scope.
    if added > 0 then
        restore_group_state(target_group, ws, restore_state)
    end
end

---Reconcile all ordinary workspaces using the same per-workspace policy.
---
---Special workspaces are filtered here as well as inside regroup_workspace. The
---outer guard avoids needless work during full scans; the inner guard remains
---necessary because callers may request one workspace directly.
function M.regroup_all_workspaces()
    local all = hl.get_workspaces()
    log.debug("regroup.regroup_all_workspaces: scanning %d workspaces", #all)
    for _, ws in ipairs(all) do
        if ws.special then
            log.debug("regroup.regroup_all_workspaces: skipping special ws %s",
                workspace.label(ws))
        else
            M.regroup_workspace(ws)
        end
    end
end

return M
