-- hyprdeck.group — operations on Hyprland tab groups.
--
-- Anything that introspects or mutates window.group belongs here. Structural
-- helpers use the v0.56 Group API when membership is the whole operation; native
-- dispatchers remain where direction, focus, cursor, or compositor action policy
-- is part of the requested result.

local log = require("hyprdeck.log")
local utils = require("hyprdeck.utils")
local window = require("hyprdeck.window")

local M = {}

---Return the stable id Hyprland v0.56 will choose as `nextInGroup` for `w`.
---unmapWindow() scans global focus history from newest to oldest and picks the
---first mapped member other than the source. `focus_history_id` exposes that
---same order to Lua (zero is newest), so selecting the smallest non-negative id
---reproduces the C++ choice without retaining history or window userdata.
---There is intentionally no legacy `window.grouped` fallback because hyprdeck
---now requires the authoritative v0.56 HL.Group API.
---@param w HL.Window
---@return integer|nil
function M.next_in_group_id(w)
    if w.group == nil then
        return nil
    end

    local members = w.group.members
    if type(members) ~= "table" or #members < 2 then
        -- A singleton cannot take Hyprland's candidate==nextInGroup branch;
        -- validating the API shape here also keeps close ingestion non-throwing.
        return nil
    end

    local candidate_id = nil
    local candidate_history_id = nil
    for _, member in ipairs(members) do
        if member ~= nil
            and member.stable_id ~= w.stable_id
            and member.mapped
            and member.focus_history_id ~= nil
            and member.focus_history_id >= 0
            and (candidate_history_id == nil or member.focus_history_id < candidate_history_id)
        then
            candidate_id = member.stable_id
            candidate_history_id = member.focus_history_id
        end
    end

    return candidate_id
end

---Locate `w` inside its group's member list. Identity is matched by
---`.address` (string, stable and unique).
---@param w HL.Window|nil
---@return integer|nil position 1-based index of w in group.members
---@return integer|nil group_size total number of members
function M.position_in_group(w)
    if w == nil or w.group == nil then
        return nil, nil
    end

    local members = w.group.members
    if type(members) ~= "table" then
        log.debug("group.position_in_group: %s has group but members is %s",
            utils.describe_window(w), type(members))
        return nil, nil
    end

    for i, member in ipairs(members) do
        if member ~= nil and member.address == w.address then
            log.debug("group.position_in_group: %s -> %d/%d",
                utils.describe_window(w), i, #members)
            return i, #members
        end
    end

    log.debug("group.position_in_group: %s NOT FOUND in own group (size=%d)",
        utils.describe_window(w), #members)
    return nil, nil
end

---Build a stable comparable signature of `w`'s group membership.
---Returns a sorted comma-joined string of member addresses, or nil when
---`w` has no group. Two calls return equal strings iff the set of members
---is identical — useful for detecting that a directional dispatcher
---silently no-opped.
---@param w HL.Window|nil
---@return string|nil
function M.membership_signature(w)
    if w == nil or w.group == nil then
        return nil
    end

    local members = w.group.members
    if type(members) ~= "table" then
        return nil
    end

    local addrs = {}
    for _, member in ipairs(members) do
        if member ~= nil and member.address ~= nil then
            table.insert(addrs, tostring(member.address))
        end
    end

    table.sort(addrs)
    local sig = table.concat(addrs, ",")
    log.debug("group.membership_signature: %s -> [%d members]",
        utils.describe_window(w), #addrs)
    return sig
end

---Turn one live standalone tile into a real one-member native group.
---
---A singleton group is how hyprdeck records an intentional independent deck
---without maintaining plugin-owned provenance. Automatic regrouping skips every
---window with `w.group ~= nil`, so this native state survives later workspace,
---reload, and window-open reconciliation. A bare standalone tile would instead
---be treated as an accidental orphan and folded into the leftmost eligible group.
---
---The caller must establish why this tile deserves an independent group. This
---helper only performs and verifies the native transition; it must not be used as
---a generic fallback for grouped windows because group.toggle would dissolve
---their existing group membership rather than create a singleton.
---
---`hl.dsp.group.toggle` returns an ActionResult, but successful dispatch alone
---does not prove that the selected live object acquired the expected one-member
---group. The complete post-state is checked because a selector can invalidate
---between construction and dispatch, and native callbacks are synchronous.
---@param w HL.Window|nil
---@return boolean created
function M.ensure_singleton(w)
    if not window.is_alive(w) then
        log.warning("group.ensure_singleton: window is nil or expired")
        return false
    end
    ---@cast w HL.Window

    if w.group ~= nil then
        -- Returning success for an existing singleton would hide a caller bug:
        -- this operation is specifically the standalone-to-group transition.
        log.warning("group.ensure_singleton: refusing already-grouped window: %s",
            utils.describe_window(w))
        return false
    end
    if w.workspace == nil or not window.is_tiled(w) then
        -- Floating/fullscreen windows are intentionally outside automatic group
        -- topology. Creating a native group around either would bypass the same
        -- policy enforced by settled regrouping.
        log.warning("group.ensure_singleton: window is not a tiled workspace member: %s",
            utils.describe_window(w))
        return false
    end

    local stable_id = w.stable_id
    local result = hl.dispatch(hl.dsp.group.toggle({ window = w }))
    if result == nil or result.ok ~= true then
        log.warning("group.ensure_singleton: group.toggle failed for stable_id=%s",
            tostring(stable_id))
        return false
    end

    if not window.is_alive(w) or w.group == nil then
        log.warning("group.ensure_singleton: toggle produced no group for stable_id=%s",
            tostring(stable_id))
        return false
    end

    ---@type HL.Group
    local singleton = w.group
    local members = singleton.members
    local current = singleton.current
    if type(members) ~= "table" or #members ~= 1 then
        -- Do not attempt rollback. Toggling again could dissolve a valid group
        -- assembled by a reentrant callback and would destroy newer native state.
        log.warning("group.ensure_singleton: unexpected post-state for stable_id=%s",
            tostring(stable_id))
        return false
    end

    local only_member = members[1]
    if not window.is_alive(only_member) or not window.is_alive(current) then
        log.warning("group.ensure_singleton: singleton member expired for stable_id=%s",
            tostring(stable_id))
        return false
    end
    ---@cast only_member HL.Window
    ---@cast current HL.Window
    if only_member.stable_id ~= stable_id or current.stable_id ~= stable_id then
        log.warning("group.ensure_singleton: wrong singleton member for stable_id=%s",
            tostring(stable_id))
        return false
    end

    log.info("Created singleton group: %s", utils.describe_window(w))
    return true
end

---Eject an edge member in `direction` and preserve the split as a singleton group.
---
---Hyprland's out-of-group action leaves the moved window standalone. That is
---sufficient for an immediate second move into a neighboring tile, but it is not
---durable: the next automatic reconciliation sees an orphan and folds it into the
---leftmost group. Wrapping the ejected window in a singleton makes the user's
---explicit split part of native group topology, with no persistent ownership map.
---
---The direction is passed as `out_of_group = direction`, not discarded as the
---boolean form used by ordinary workspace/monitor ejection. Hyprland uses that
---direction to supply a requested-side focal point to the layout. Layouts that
---consume focal points can honor the side; master/monocle/scrolling may choose
---their own placement, so direction is a hint rather than a geometry guarantee.
---
---Explicit focus restoration runs only after the singleton exists. Focusing the
---intermediate standalone from Lua would add another visibility/configure cycle
---and let synchronous observers see the wrong final topology.
---@param w HL.Window|nil
---@param direction "left"|"right"|"up"|"down"
---@return boolean created
function M.eject_to_singleton(w, direction)
    if not window.is_alive(w) then
        log.warning("group.eject_to_singleton: expected a live window")
        return false
    end
    ---@cast w HL.Window
    if w.group == nil or w.workspace == nil then
        log.warning("group.eject_to_singleton: expected a grouped workspace window")
        return false
    end
    if not window.is_tiled(w) then
        -- Validate before the irreversible out_of_group call. Checking only
        -- afterward would leave a floating/fullscreen member detached and then
        -- return without either the promised singleton or restored focus.
        log.debug("group.eject_to_singleton: refusing non-tiled member: %s",
            utils.describe_window(w))
        return false
    end

    local stable_id = w.stable_id
    local workspace_id = w.workspace.id
    log.debug("group.eject_to_singleton[%s]: ejecting %s",
        direction, utils.describe_window(w))

    local eject_result = hl.dispatch(hl.dsp.window.move({
        out_of_group = direction,
        window = w,
    }))
    if eject_result == nil or eject_result.ok ~= true then
        log.warning("group.eject_to_singleton: native eject failed for stable_id=%s",
            tostring(stable_id))
        return false
    end

    if not window.is_alive(w) or w.group ~= nil then
        -- An invalidated selector or synchronous callback can leave the window
        -- grouped (or reattach it) despite a successful ActionResult. A source
        -- group's local `locked` flag does not block native out_of_group, but the
        -- dispatcher preflights it before calling this helper. Never toggle here:
        -- doing so would dissolve the source group rather than preserve a split.
        log.warning("group.eject_to_singleton: window remained grouped, stable_id=%s",
            tostring(stable_id))
        return false
    end

    local current_workspace = w.workspace
    if current_workspace == nil
        or current_workspace.id ~= workspace_id
        or not window.is_tiled(w)
    then
        -- The synchronous eject can emit callbacks. Revalidate before toggle so
        -- a moved, floating, or fullscreen object is not grouped from stale input.
        log.warning("group.eject_to_singleton: window changed state after eject, stable_id=%s",
            tostring(stable_id))
        return false
    end

    if not M.ensure_singleton(w) then
        return false
    end

    local focus_result = hl.dispatch(hl.dsp.focus({ window = w }))
    if focus_result == nil or focus_result.ok ~= true then
        log.warning("group.eject_to_singleton: failed to restore focus, stable_id=%s",
            tostring(stable_id))
        return false
    end

    local active = hl.get_active_window()
    if not window.is_alive(active) then
        log.warning("group.eject_to_singleton: focus post-state is empty, stable_id=%s",
            tostring(stable_id))
        return false
    end
    ---@cast active HL.Window
    if active.stable_id ~= stable_id then
        log.warning("group.eject_to_singleton: focus post-state mismatch, stable_id=%s",
            tostring(stable_id))
        return false
    end

    return true
end

---Detach one member before an explicit workspace or monitor move.
---
---This helper deliberately uses the structural `HL.Group:remove` API instead of
---the user-facing `out_of_group` dispatcher. The next operation is already a
---workspace/monitor move, which owns the final focus, cursor, and follow policy;
---running the native eject action first would add an intermediate focus change,
---cursor warp, and `moveoutofgroup` IPC event that are not part of the requested
---final state.
---
---Direct removal also deliberately bypasses local and global group locks. An
---explicit cross-target move is treated as stronger intent to move exactly this
---window, whereas directional movement continues to respect local source locks.
---Keeping this distinction here avoids pretending Lua can reproduce native
---`lockgroups`: that runtime state is not exposed by the v0.56 API.
---
---`HL.Group:remove` returns no ActionResult, so successful return is not evidence
---that the member was detached. The protected call handles a Lua/native exception;
---a normal binding rejection is reported through Hyprland's config-error channel
---and is detected only by the live post-state check. That check prevents the
---caller from continuing when removal itself left the window grouped, which would
---make Hyprland move every source-group member when it updates the group's
---workspace.
---
---No focus dispatch belongs here. `CGroup::remove` does not change focus, and this
---helper is called for the active window. The immediately following workspace
---action either follows `w` to the destination or selects a replacement on the
---source workspace when `follow = false`.
---@param w HL.Window|nil
---@return boolean detached Whether a following cross-target move is safe.
function M.detach_for_move(w)
    if not window.is_alive(w) then
        log.warning("group.detach_for_move: expected a live window")
        return false
    end
    ---@cast w HL.Window

    local source_group = w.group
    if source_group == nil then
        -- The operation is idempotent for callers that revalidate membership
        -- immediately before dispatching. There is no whole-group move risk once
        -- the window is already standalone.
        return true
    end

    local stable_id = w.stable_id
    local source_workspace_id = w.workspace and w.workspace.id or nil
    log.debug("group.detach_for_move: removing stable_id=%s from source group",
        tostring(stable_id))

    local ok, err = pcall(source_group.remove, source_group, w)
    if not ok then
        log.warning("group.detach_for_move: Group:remove failed for stable_id=%s: %s",
            tostring(stable_id), tostring(err))
        return false
    end

    if not window.is_alive(w) then
        -- The requested destination move must not retain or dispatch through an
        -- object destroyed by a synchronous native callback.
        log.warning("group.detach_for_move: window expired during removal, stable_id=%s",
            tostring(stable_id))
        return false
    end
    ---@cast w HL.Window

    if w.group ~= nil then
        -- A no-result binding can reject membership or a synchronous callback can
        -- reattach the member before control returns. Continuing here is unsafe:
        -- moveToWorkspace calls Group:updateWorkspace for grouped windows, which
        -- moves the whole group rather than the selected member.
        log.warning("group.detach_for_move: window remained grouped, stable_id=%s",
            tostring(stable_id))
        return false
    end

    local current_workspace = w.workspace
    if source_workspace_id ~= nil
        and (current_workspace == nil or current_workspace.id ~= source_workspace_id)
    then
        -- Group:remove itself does not change workspace. A difference therefore
        -- means reentrant code already moved the window; applying the stale user
        -- destination afterward would overwrite newer compositor state.
        log.warning("group.detach_for_move: workspace changed during removal, stable_id=%s",
            tostring(stable_id))
        return false
    end

    log.debug("group.detach_for_move: detached stable_id=%s", tostring(stable_id))
    return true
end

return M
