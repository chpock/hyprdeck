-- hyprdeck.config — defaults and merged user config.
--
-- The current config is a plain table accessed via M.get(key). On require()
-- it's seeded with defaults so modules can read it safely before setup() is
-- called (e.g. log.lua reading a default log_level during early init).

local utils = require("hyprdeck.utils")

local M = {}

---@alias hyprdeck.LogLevel "error"|"warning"|"info"|"debug"|"trace"

---User-supplied overrides. Every field is optional because omitted values are
---filled from M.defaults on each apply rather than inherited from prior calls.
---@class hyprdeck.Config
---@field log_level? hyprdeck.LogLevel

---The complete internal config after defaults and user overrides are merged.
---@class hyprdeck.ResolvedConfig
---@field log_level hyprdeck.LogLevel

---Default values for every config key.
---@type hyprdeck.ResolvedConfig
M.defaults = {
    log_level = "info",
}

---Currently active config (defaults merged with user input).
---@type hyprdeck.ResolvedConfig
M.current = utils.deep_extend(M.defaults, {})

---Merge `user_config` over the defaults into M.current. Idempotent: each
---call REPLACES M.current rather than accumulating, so a later setup()
---can change the active config without leftover state.
---@param user_config hyprdeck.Config?
function M.apply(user_config)
    M.current = utils.deep_extend(M.defaults, user_config or {})
end

---Read the current value of a config key.
---@param key string
---@return any
function M.get(key)
    return M.current[key]
end

return M
