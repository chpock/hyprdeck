-- hyprdeck.workspace — workspace-level queries built on top of
-- hyprdeck.window predicates.

local log = require("hyprdeck.log")
local utils = require("hyprdeck.utils")
local window = require("hyprdeck.window")

local M = {}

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
        tostring(workspace.id), #all, #result)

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
