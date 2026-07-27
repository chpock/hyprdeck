-- hyprdeck.fullscreen — Strategy D state tracking.
--
-- Two pieces of state:
--
--   per_workspace : ws_id -> set of fullscreen window addresses on that ws
--                   (used by regroup.* to FREEZE a workspace — skip
--                    bootstrap/merge while it contains a fullscreen window)
--
--   cascade_pending_workspace : ws_id awaiting an unwanted fullscreen
--                   cascade after a fullscreen+grouped window was closed
--                   (the events handler suppresses the next window.fullscreen
--                    in that workspace by toggling fullscreen back off)
--
-- Both are module-level state for simplicity. reset_state() clears them on
-- config.reloaded.

local log = require("hyprdeck.log")

local M = {}

---Workspace id currently expected to receive an unwanted fullscreen
---cascade from the next group member after a fullscreen+grouped window
---was closed. Set in the window.close handler; cleared either by the
---suppression branch in window.fullscreen or by window.destroy (meaning
---the cascade never fired).
---@type integer|nil
M.cascade_pending_workspace = nil

---Per-workspace set of window addresses currently in fullscreen.
---Used to FREEZE a workspace (skip regroup/ensure) while it contains at
---least one fullscreen window. Keyed by HL.Workspace.id; each entry is a
---set of HL.Window.address strings.
---@type table<integer, table<string, true>>
M.per_workspace = {}

---Return true if `workspace` currently has at least one fullscreen window,
---detected via either the native `workspace.has_fullscreen` property OR
---the plugin's per_workspace tracker. Using both sources covers both
---fresh-start detection (native) and in-flight tracking (per_workspace),
---preventing a stale Lua state from missing fullscreen windows.
---@param workspace HL.Workspace|nil
---@return boolean
function M.workspace_has_fullscreen(workspace)
    if workspace == nil then return false end
    if workspace.has_fullscreen == true then return true end
    local set = M.per_workspace[workspace.id]
    if set == nil then return false end
    for _ in pairs(set) do return true end
    return false
end

---Record that `w` is currently fullscreen on its workspace.
---No-op when w, w.workspace, or w.address is missing.
---@param w HL.Window|nil
function M.note(w)
    if w == nil or w.workspace == nil or w.address == nil then
        return
    end
    local ws_id = w.workspace.id
    local addr = tostring(w.address)
    local set = M.per_workspace[ws_id]
    if set == nil then
        set = {}
        M.per_workspace[ws_id] = set
    end
    set[addr] = true
    log.debug("fullscreen.note: ws=%s addr=%s", tostring(ws_id), addr)
end

---Clear `w` from every per-workspace fullscreen set. We scan all
---workspaces (rather than only w.workspace) because a window may have
---moved across workspaces while fullscreen.
---No-op when w or w.address is missing.
---@param w HL.Window|nil
function M.clear(w)
    if w == nil or w.address == nil then return end
    local addr = tostring(w.address)
    for ws_id, set in pairs(M.per_workspace) do
        if set[addr] then
            set[addr] = nil
            log.debug("fullscreen.clear: ws=%s addr=%s", tostring(ws_id), addr)
        end
    end
end

---Reset all tracking state. Intended for config.reloaded so a stale Lua
---state can't leave a workspace permanently frozen across reloads.
function M.reset_state()
    M.per_workspace = {}
    M.cascade_pending_workspace = nil
end

return M
