-- hyprdeck.workspace — workspace addressing and tiled-window queries.
-- Deferred work uses absolute addresses. Within one synchronous operation,
-- compare live HL.Workspace objects instead: an address can be reused.

local log = require("hyprdeck.log")
local utils = require("hyprdeck.utils")
local window = require("hyprdeck.window")

local M = {}

---@alias hyprdeck.WorkspaceKey integer|string Native ID or absolute name: selector.

---Return the deferred key for an ordinary workspace, or nil if unmanaged.
---@param ws HL.Workspace|nil
---@return hyprdeck.WorkspaceKey|nil
function M.key(ws)
    if ws == nil or ws.special ~= false then return nil end

    local id = ws.id
    if id ~= nil then return id end

    -- COMPAT(Hyprland 0.56.x): named workspaces return their negative ID
    -- above; the 0.56 stubs lack this 0.57 field. Drop the cast when 0.56
    -- support ends, but keep the numeric path for numbered workspaces.
    ---@cast ws { addressable_name: string }
    return "name:" .. ws.addressable_name
end

---Use the queue address in ordinary-workspace logs: this preserves full-width
---numbers and distinguishes name:special:term from the actual special workspace.
---Unmanaged workspaces have no queue address; show their native description.
---@param ws HL.Workspace|nil
---@return string
function M.label(ws)
    return tostring(M.key(ws) or ws)
end

---Keep numeric processing order; named workspaces follow in address order.
---@param a hyprdeck.WorkspaceKey
---@param b hyprdeck.WorkspaceKey
---@return boolean
function M.key_less(a, b)
    if type(a) ~= type(b) then return type(a) == "number" end
    return a < b
end

---Resolve the current ordinary occupant without creating a workspace or
---falling back to the active one. A missing address means the work is stale.
---@param key hyprdeck.WorkspaceKey
---@return HL.Workspace|nil
function M.resolve(key)
    -- COMPAT(Hyprland 0.57.0): change_id accepts IDs above INT32_MAX, but
    -- get_workspace rejects their decimal selectors. Remove the scan when
    -- every supported resolver can look up the full range of assignable IDs.
    if type(key) == "number" and key > 0x7fffffff then
        for _, ws in ipairs(hl.get_workspaces()) do
            if ws.id == key and not ws.special then return ws end
        end
    else
        local ws = hl.get_workspace(key)
        if ws ~= nil and not ws.special then return ws end
    end
    return nil
end

---Return all tiled windows on `workspace` in Hyprland's native order (as
---produced by `hl.get_workspace_windows`). Floating clients and other
---non-tile windows are filtered out via window.is_tiled.
---Returns an empty table when workspace == nil.
---@param workspace HL.Workspace|nil
---@return HL.Window[]
function M.tiled_windows(workspace)
    local result = {}

    if workspace == nil then
        log.debug("workspace.tiled_windows: called with nil workspace")
        return result
    end

    local all = hl.get_workspace_windows(workspace)
    for _, w in ipairs(all) do
        if window.is_tiled(w) then
            table.insert(result, w)
        end
    end

    log.debug("workspace.tiled_windows: ws=%s total=%d tiled=%d",
        M.label(workspace), #all, #result)

    return result
end

---Check whether the workspace contains any tiled window positioned in
---`direction` relative to `w` (excluding `w` itself).
---
---Used by dispatchers.dsp.window.move to decide whether a cross-group transfer
---has a candidate on the SAME workspace. When none exists, an edge member is
---split into a singleton group instead of letting Hyprland's
---`binds.window_direction_monitor_fallback` pull it into a group on another
---monitor. When a candidate exists but native policy rejects it, the dispatcher
---leaves source membership unchanged rather than treating rejection as absence.
---@param w HL.Window|nil
---@param direction "left"|"right"|"up"|"down"
---@return boolean
function M.has_neighbor_in_direction(w, direction)
    if w == nil or w.workspace == nil then
        log.debug("workspace.has_neighbor_in_direction: window or workspace is nil")
        return false
    end

    local wx = (type(w.at) == "table" and w.at.x) or 0
    local wy = (type(w.at) == "table" and w.at.y) or 0

    local windows = M.tiled_windows(w.workspace)

    for _, other in ipairs(windows) do
        if other ~= nil and other.address ~= w.address then
            local ox = (type(other.at) == "table" and other.at.x) or 0
            local oy = (type(other.at) == "table" and other.at.y) or 0

            local found =
                (direction == "left"  and ox < wx) or
                (direction == "right" and ox > wx) or
                (direction == "up"    and oy < wy) or
                (direction == "down"  and oy > wy)

            if found then
                log.debug("workspace.has_neighbor_in_direction[%s]: %s found %s at (%s,%s) vs self (%s,%s)",
                    direction, utils.describe_window(w), utils.describe_window(other),
                    tostring(ox), tostring(oy), tostring(wx), tostring(wy))
                return true
            end
        end
    end

    log.debug("workspace.has_neighbor_in_direction[%s]: %s has no neighbor (scanned %d windows)",
        direction, utils.describe_window(w), #windows)
    return false
end

return M
