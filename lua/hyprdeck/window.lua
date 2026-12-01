-- hyprdeck.window — predicates and small helpers operating on a single
-- HL.Window. Group-level operations belong to hyprdeck.group; workspace-level
-- aggregations belong to hyprdeck.workspace.

local log = require("hyprdeck.log")
local utils = require("hyprdeck.utils")

local M = {}

-- COMPAT(Hyprland 0.56.x): stable_id is an integer; narrow the alias to string
-- when 0.56 support ends.
---@alias hyprdeck.StableWindowId string|integer

---Find a window by its captured HL.Window.stable_id. Hyprland matches the
---selector suffix against lowercase hexadecimal text without a 0x prefix.
---Since 0.57 the ID is already that text: %x reads all-digit strings as
---decimal and can reject IDs containing hex letters.
---@param id hyprdeck.StableWindowId
---@return HL.Window|nil
function M.from_stable_id(id)
    -- COMPAT(Hyprland 0.56.x): format the integer as hex, not decimal tostring;
    -- remove this conversion when 0.56 support ends.
    if type(id) == "number" then
        id = string.format("%x", id)
    end
    return hl.get_window("stableid:" .. id)
end

---Return true if `w` is a tile candidate — exists and is neither floating
---nor fullscreen.
---
---Floating windows (dialogs, popups, scratchpads, pinned overlays) live
---outside the tiling layout, so they must not be grouped. Use the window's
---internal mode (0 = none, 1 = maximized, 2 = fullscreen), not its geometry:
---a scrolling column can move out of view without leaving that mode.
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
---Hyprland v0.56 exposes group membership through one authoritative HL.Group
---object. Using only that object avoids maintaining ambiguous legacy shapes.
---@param w HL.Window|nil
---@return boolean
function M.is_grouped(w)
    if w == nil then
        return false
    end

    return w.group ~= nil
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
