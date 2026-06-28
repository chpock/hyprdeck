-- hyprdeck.window — predicates and small helpers operating on a single
-- HL.Window. Group-level operations belong to hyprdeck.group; workspace-level
-- aggregations belong to hyprdeck.workspace.

local log = require("hyprdeck.log")
local utils = require("hyprdeck.utils")

local M = {}

---Return true if `w` is a tile candidate — exists and is neither floating
---nor fullscreen.
---
---Floating windows (dialogs, popups, scratchpads, pinned overlays) live
---outside the tiling layout, so they must not be grouped. Fullscreen
---windows occupy the entire monitor and ignore the tiling tree.
---`fullscreen` is an integer enum: 0 = none, >0 = some fullscreen mode.
---@param w HL.Window|nil
---@return boolean
function M.is_tiled(w)
    if w == nil then
        return false
    end

    if w.floating then
        log.debug("window.is_tiled: %s rejected (floating)", utils.describe_window(w))
        return false
    end

    if w.fullscreen and w.fullscreen ~= 0 then
        log.debug("window.is_tiled: %s rejected (fullscreen=%s)",
            utils.describe_window(w), tostring(w.fullscreen))
        return false
    end

    return true
end

---Return true if `w` already belongs to a tab group.
---
---Detection is intentionally defensive against minor API drift: it accepts
---either the modern `window.group` userdata or the older `window.grouped`
---array shape.
---@param w HL.Window|nil
---@return boolean
function M.is_grouped(w)
    if w == nil then
        return false
    end

    if w.group ~= nil then
        return true
    end

    if type(w.grouped) == "table" and #w.grouped > 0 then
        return true
    end

    return false
end

---Return true if the window pointer is still valid (not an expired stale
---C++ ref).
---
---Hyprland exposes no API to check expiry — the only way is to touch a
---single field and look for nil. Reading any field on an expired object
---emits exactly one "Tried to access an expired object" warning into the
---Hyprland log, which is unavoidable but contained: calling this helper
---once at the top of a handler keeps subsequent code from cascading more
---of the same warning (one per field access).
---@param w HL.Window|nil
---@return boolean
function M.is_alive(w)
    if w == nil then return false end
    return w.address ~= nil
end

return M
