-- hyprdeck.fullscreen — fullscreen freeze and close-cascade reducer.
--
-- Hyprland v0.56 exposes stable window ids, complete group membership, and
-- FullscreenController-backed state on both workspaces and windows. That lets this
-- module keep only primitive causal records instead of mirroring compositor
-- fullscreen state or retaining HL userdata. A close record captures the group
-- before Hyprland removes its source; a later matching fullscreen event can then
-- be identified as native next-in-group inheritance and explicitly unset after
-- the whole event batch settles.

local log = require("hyprdeck.log")
local group = require("hyprdeck.group")
local window = require("hyprdeck.window")
local workspace = require("hyprdeck.workspace")

local M = {}

---@class hyprdeck.CloseRecord
---@field source_id hyprdeck.StableWindowId
---@field mode integer
---@field handler "default"|"scrolling"
---@field expected_candidate_id hyprdeck.StableWindowId
---@field source_exited boolean
---@field candidate_id hyprdeck.StableWindowId|nil
---@field ambiguous boolean

---Close records are keyed by workspace and source stable id. A single global
---pending workspace cannot represent independent closes on multiple monitors.
---@type table<hyprdeck.WorkspaceKey, table<hyprdeck.StableWindowId, hyprdeck.CloseRecord>>
local close_records = {}

---An unsettled workspace remains frozen even when native fullscreen is already
---zero, because that zero can be an intermediate state inside unmapWindow().
---@type table<hyprdeck.WorkspaceKey, true>
local unsettled_workspaces = {}

---Map Hyprland's public handler name to the dispatcher routing flag. Unknown
---handlers deliberately return nil instead of falling back to false: treating a
---future layout handler as `default` could migrate or clear the wrong state.
---@param handler string|nil
---@return boolean|nil
local function handler_layout_aware(handler)
    if handler == "default" then return false end
    if handler == "scrolling" then return true end
    return nil
end

---Mark a workspace as unsafe for synchronous regrouping.
---@param key hyprdeck.WorkspaceKey
function M.mark_unsettled(key)
    unsettled_workspaces[key] = true
end

---Clear the event-batch freeze only after the coordinator observed no reentrant
---events for this workspace.
---@param key hyprdeck.WorkspaceKey
function M.mark_settled(key)
    unsettled_workspaces[key] = nil
end

---Return whether regrouping must leave this workspace untouched.
---The unsettled bit covers a temporary zero inside a native transaction;
---once settled, use the compositor's live fullscreen state.
---@param ws HL.Workspace|nil
---@return boolean
function M.workspace_is_frozen(ws)
    if ws == nil then return false end
    if ws.has_fullscreen then return true end
    local key = workspace.key(ws)
    if key == nil then return false end
    if unsettled_workspaces[key] then return true end

    -- has_fullscreen only counts windows covering the viewport. On scrolling,
    -- moving a column out of view does not clear its window's internal mode.
    -- Check all mapped windows: tiled candidates can include a groupmate but
    -- omit the current tab whose mode Group:add can pass to a new member.
    if ws.tiled_layout == "scrolling" then
        for _, w in ipairs(hl.get_workspace_windows(ws)) do
            local mode = w.fullscreen
            if mode == 1 or mode == 2 then return true end
        end
    end
    return false
end

---Capture a grouped fullscreen source at window.close time. Hyprland computes
---nextInGroup only after Lua returns, so this pre-removal membership snapshot is
---the evidence needed to distinguish its later inheritance from unrelated
---fullscreen activity on the same workspace.
---@param w HL.Window
---@param key hyprdeck.WorkspaceKey Ordinary workspace at event ingress.
function M.note_close(w, key)
    local mode = w.fullscreen
    local handler = w.fullscreen_handler
    local source_id = w.stable_id
    if source_id == nil
        or mode == nil
        or mode == 0
        or w.group == nil
        or not w.active
    then
        -- v0.56 performs successor focus/fullscreen retention only in its
        -- `wasLastWindow` branch. Recording an inactive source would create a
        -- causal sequence for a transfer that native code cannot perform.
        return
    end

    if handler_layout_aware(handler) == nil then
        -- Native transfer preserves the source handler. Without a known mapping
        -- hyprdeck cannot later route unset through the same owner, so recording
        -- this close would create a repair that cannot be performed safely.
        log.debug("fullscreen.note_close: ws=%s source_stable_id=%s unsupported_handler=%s",
            tostring(key), tostring(source_id), tostring(handler))
        return
    end

    local expected_candidate_id = group.next_in_group_id(w)
    if expected_candidate_id == nil then
        -- A singleton has no next group member, so Hyprland cannot take the
        -- candidate==nextInGroup branch that this reducer is meant to repair.
        return
    end

    local workspace_records = close_records[key]
    if workspace_records == nil then
        workspace_records = {}
        close_records[key] = workspace_records
    end

    workspace_records[source_id] = {
        source_id = source_id,
        mode = mode,
        handler = handler,
        expected_candidate_id = expected_candidate_id,
        source_exited = false,
        candidate_id = nil,
        ambiguous = false,
    }
    log.debug("fullscreen.note_close: ws=%s source_stable_id=%s expected_stable_id=%s mode=%s handler=%s",
        tostring(key), tostring(source_id), tostring(expected_candidate_id),
        tostring(mode), tostring(handler))
end

---Observe fullscreen transitions and attach a successor only after the source
---itself exited fullscreen. That exit-before-successor order is emitted by
---v0.56 unmapWindow(); requiring it prevents another close callback from making
---the expected tab fullscreen and being mistaken for native inheritance. Client
---mode is deliberately not used: the `syncfullscreen` rule makes native
---inheritance update it too, so it cannot reliably identify event origin.
---@param w HL.Window
---@param key hyprdeck.WorkspaceKey Ordinary workspace at event ingress.
function M.note_fullscreen(w, key)
    local mode = w.fullscreen
    local handler = w.fullscreen_handler
    local candidate_id = w.stable_id
    if candidate_id == nil or mode == nil then
        return
    end

    local workspace_records = close_records[key]
    if workspace_records == nil then
        return
    end

    if mode == 0 then
        for _, record in pairs(workspace_records) do
            if record.candidate_id == candidate_id then
                -- A later transition means the candidate's current state is no
                -- longer the one inherited from this close. Never unset a newer
                -- user/client decision merely because it returned to the mode.
                record.ambiguous = true
            end
        end

        local source_record = workspace_records[candidate_id]
        if source_record ~= nil then
            -- This is the mandatory middle edge in the causal sequence:
            -- source close -> source exit -> expected successor enter.
            source_record.source_exited = true
            log.debug("fullscreen.note_fullscreen: ws=%s source_stable_id=%s exited",
                tostring(key), tostring(candidate_id))
        end
        return
    end

    for _, record in pairs(workspace_records) do
        if record.candidate_id == candidate_id then
            -- The first matching enter is the native transfer. Any later enter
            -- for that candidate invalidates the record, even when mode repeats.
            record.ambiguous = true
        end
    end

    local matches = {}
    for _, record in pairs(workspace_records) do
        if record.source_exited
            and record.mode == mode
            and record.expected_candidate_id == candidate_id
        then
            if record.handler == handler then
                -- Native unmap transfers both mode and handler. Requiring both
                -- makes the causal match stricter and ensures the later unset is
                -- routed through the same fullscreen subsystem.
                table.insert(matches, record)
            else
                -- A same-mode transition through another handler is not the
                -- transfer represented by this record. Mark it unusable so a
                -- later event in the batch cannot accidentally revive it.
                record.ambiguous = true
                log.debug("fullscreen.note_fullscreen: ws=%s candidate_stable_id=%s handler_mismatch source=%s candidate=%s",
                    tostring(key), tostring(candidate_id),
                    tostring(record.handler), tostring(handler))
            end
        end
    end

    if #matches ~= 1 then
        -- With more than one plausible source there is no origin field in the
        -- event API. Refusing to guess is safer than disabling intentional FS.
        for _, record in ipairs(matches) do
            record.ambiguous = true
        end
        if #matches > 1 then
            log.debug("fullscreen.note_fullscreen: ws=%s candidate_stable_id=%s ambiguous_sources=%d",
                tostring(key), tostring(candidate_id), #matches)
        end
        return
    end

    local record = matches[1]
    if record.candidate_id ~= nil and record.candidate_id ~= candidate_id then
        -- Two different successors in one batch cannot both be the deterministic
        -- nextInGroup transfer for one source, so the record is no longer safe.
        record.ambiguous = true
        return
    end

    record.candidate_id = candidate_id
    log.debug("fullscreen.note_fullscreen: ws=%s source_stable_id=%s candidate_stable_id=%s mode=%s handler=%s",
        tostring(key), tostring(record.source_id), tostring(candidate_id),
        tostring(mode), tostring(handler))
end

---Convert the integer API mode to the explicit dispatcher selector. Using an
---explicit mode plus action=unset is required: toggle could change maximized
---into fullscreen instead of clearing the inherited state.
---@param mode integer
---@return "maximized"|"fullscreen"|nil
local function dispatcher_mode(mode)
    if mode == 1 then return "maximized" end
    if mode == 2 then return "fullscreen" end
    return nil
end

---Repair every unambiguous close-induced transfer for one settled batch.
---Records are removed before dispatch because hl.dispatch is reentrant and its
---fullscreen event must not match the causal record a second time.
---@param key hyprdeck.WorkspaceKey
function M.repair_close_cascades(key)
    local workspace_records = close_records[key]
    close_records[key] = nil
    if workspace_records == nil then
        return
    end

    for _, record in pairs(workspace_records) do
        local mode = dispatcher_mode(record.mode)
        local layout_aware = handler_layout_aware(record.handler)
        if not record.ambiguous
            and record.candidate_id ~= nil
            and mode ~= nil
            and layout_aware ~= nil
        then
            -- An earlier unset in this loop can run Lua synchronously and change
            -- the occupant of the address. Resolve a live ordinary workspace for
            -- this effect, then compare the candidate's actual workspace object.
            local settled_workspace = workspace.resolve(key)
            if settled_workspace == nil then return end

            -- stableid: is available in Hyprland v0.56 and avoids both address
            -- reuse and retaining a candidate userdata across the timer boundary.
            -- Only the lookup needs a selector; keep the ID in its native form
            -- so the live identity check below compares it with the event snapshot.
            local candidate = window.from_stable_id(record.candidate_id)
            local candidate_alive = window.is_alive(candidate)
            local candidate_workspace = nil
            local candidate_grouped = nil
            local candidate_mode = nil
            local candidate_client_mode = nil
            local candidate_handler = nil
            local candidate_stable_id = nil
            local candidate_pin_fullscreened = nil
            local candidate_allowed_over_fullscreen = nil

            if candidate_alive then
                ---@cast candidate HL.Window
                candidate_workspace = candidate.workspace
                candidate_grouped = candidate.group ~= nil
                candidate_mode = candidate.fullscreen
                candidate_client_mode = candidate.fullscreen_client
                candidate_handler = candidate.fullscreen_handler
                candidate_stable_id = candidate.stable_id
                candidate_pin_fullscreened = candidate.pin_fullscreened
                candidate_allowed_over_fullscreen = candidate.allowed_over_fullscreen
            end

            -- Build validity from the exact snapshot logged on rejection. Keeping
            -- one field list for both purposes prevents a future condition change
            -- from leaving diagnostics that omit or contradict the checked value.
            local valid = candidate_alive
                and candidate_workspace == settled_workspace
                and candidate_grouped == true
                and candidate_mode == record.mode
                and candidate_handler == record.handler
                and record.source_exited
                and candidate_stable_id == record.expected_candidate_id

            if valid then
                ---@cast candidate HL.Window
                log.info("Suppressing fullscreen cascade on %s (handler=%s layout_aware=%s)",
                    tostring(candidate), tostring(record.handler), tostring(layout_aware))
                local result = hl.dispatch(hl.dsp.window.fullscreen({
                    window = candidate,
                    mode = mode,
                    action = "unset",
                    -- Native unmap preserves the source's handler. Passing the
                    -- matching routing flag avoids FullscreenController moving
                    -- the state between default and scrolling before clearing it.
                    layout_aware = layout_aware,
                }))
                if result == nil or result.ok ~= true then
                    -- A failed correction leaves native state untouched; the
                    -- following freeze check prevents regrouping over it.
                    log.warning("Failed to suppress fullscreen cascade on stable_id=%s",
                        tostring(record.candidate_id))
                end
            else
                -- Keep non-causal fields in diagnostics only. Client mode,
                -- pin_fullscreened, and allowed_over_fullscreen explain surprising
                -- native transitions but are not reliable evidence of origin and
                -- therefore must never become correction match conditions.
                log.debug(
                    "fullscreen.repair_close_cascades: candidate rejected "
                        .. "alive=%s actual_id=%s expected_id=%s actual_ws=%s expected_ws=%s "
                        .. "grouped=%s actual_mode=%s expected_mode=%s client=%s "
                        .. "actual_handler=%s expected_handler=%s source_exited=%s "
                        .. "pin_fullscreened=%s allowed_over_fullscreen=%s",
                    tostring(candidate_alive),
                    tostring(candidate_stable_id),
                    tostring(record.expected_candidate_id),
                    workspace.label(candidate_workspace),
                    workspace.label(settled_workspace),
                    tostring(candidate_grouped),
                    tostring(candidate_mode),
                    tostring(record.mode),
                    tostring(candidate_client_mode),
                    tostring(candidate_handler),
                    tostring(record.handler),
                    tostring(record.source_exited),
                    tostring(candidate_pin_fullscreened),
                    tostring(candidate_allowed_over_fullscreen)
                )
            end
        end
    end
end

---Reset all primitive state so stale causal records cannot survive reload.
function M.reset_state()
    close_records = {}
    unsettled_workspaces = {}
end

return M
