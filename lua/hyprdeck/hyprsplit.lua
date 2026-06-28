-- hyprdeck.hyprsplit — detect the hyprsplit plugin and translate workspace
-- selectors through it when present.
--
-- Detection is duck-typed (scans `package.loaded` for any module with the
-- fingerprint `get_workspace_string` + `MonitorRange` + `_config.num_workspaces`)
-- so it survives module-name renames. Result is cached; reset via reset_cache()
-- on config.reloaded in case the Lua state survived the reload and the
-- plugin set changed.

local log = require("hyprdeck.log")

local M = {}

-- Sentinel distinguishing "lookup not yet attempted" from "lookup attempted
-- and returned nil". Unique table identity means `== UNRESOLVED` is reliable.
local UNRESOLVED = {}

---Cached lookup result. UNRESOLVED until first M.find() call.
---@type table|nil
M._cache = UNRESOLVED

---Locate the hyprsplit module via duck-typing scan of `package.loaded`.
---On first call walks every loaded module and stores either the matching
---module or nil. Subsequent calls return the cached value directly.
---@return table|nil
function M.find()
    if M._cache == UNRESOLVED then
        local found = nil
        for _, mod in pairs(package.loaded) do
            if type(mod) == "table"
                and type(mod.get_workspace_string) == "function"
                and type(mod.MonitorRange) == "table"
                and type(mod._config) == "table"
                and mod._config.num_workspaces ~= nil
            then
                found = mod
                break
            end
        end
        M._cache = found
        if found ~= nil then
            log.debug("hyprsplit.find: detected and cached (num_workspaces=%s)",
                tostring(found._config.num_workspaces))
        else
            log.debug("hyprsplit.find: NOT found in package.loaded; ws translation disabled")
        end
    end
    return M._cache
end

---Clear the cache so the next M.find() call re-scans package.loaded.
---Intended for config.reloaded handlers.
function M.reset_cache()
    M._cache = UNRESOLVED
end

---Translate a workspace selector through hyprsplit when loaded.
---Returns the input unchanged when hyprsplit is not loaded — this keeps
---all dispatcher call sites uniform without an explicit nil check.
---@param workspace_arg string
---@return string
function M.translate_workspace(workspace_arg)
    local hs = M.find()
    if hs == nil then
        return workspace_arg
    end
    return hs.get_workspace_string(workspace_arg)
end

return M
