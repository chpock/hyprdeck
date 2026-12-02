-- hyprdeck.utils — shared helpers for the rest of the codebase.
-- Must not import any other hyprdeck.* module (root of the dependency graph).
-- Requiring this module does not call into Hyprland.

local M = {}

---@class hyprdeck.HyprlandVersion
---@field cached_version? { major: number, minor: number, patch: number }|false
M.hyprland_version = {}

---Return the cached release triplet, or false if the version is unrecognized.
---@return { major: number, minor: number, patch: number }|false
function M.hyprland_version.get_version()
    if M.hyprland_version.cached_version == nil then
        local a, b, c = hl.version():match("^(%d+)%.(%d+)%.(%d+)$")
        -- The running version cannot change. Cache even an unrecognized string
        -- and treat optional APIs as unavailable rather than retrying the parse.
        M.hyprland_version.cached_version = a and {
            major = tonumber(a), minor = tonumber(b), patch = tonumber(c),
        } or false
    end
    return M.hyprland_version.cached_version
end

---Check the running Hyprland release against a numeric version triplet.
---@param major integer
---@param minor integer
---@param patch integer
---@return boolean
function M.hyprland_version.at_least(major, minor, patch)
    local version = M.hyprland_version.get_version()
    if not version then return false end
    if version.major ~= major then return version.major > major end
    if version.minor ~= minor then return version.minor > minor end
    return version.patch >= patch
end

---Recursively merge `user` over `defaults`. Returns a NEW table; does not
---mutate the inputs.
---  * Where both sides have a table, recurse.
---  * Where the user supplies a non-table value, it overrides the default.
---  * Keys present only in `user` are also copied through.
---@param defaults table
---@param user table
---@return table
function M.deep_extend(defaults, user)
    local result = {}
    for k, v in pairs(defaults) do
        if type(v) == "table" and type(user[k]) == "table" then
            result[k] = M.deep_extend(v, user[k])
        elseif user[k] ~= nil then
            -- user override wins for non-table values (or when user
            -- supplies a non-table where default was a table).
            result[k] = user[k]
        else
            result[k] = v
        end
    end
    for k, v in pairs(user) do
        if result[k] == nil then
            if type(v) == "table" then
                -- copy nested tables so user can't mutate them via result.
                result[k] = M.deep_extend({}, v)
            else
                result[k] = v
            end
        end
    end
    return result
end

---Render a value as a human-readable string for log lines.
---Tables render as `{key1=val1, key2=val2}` with sorted keys (deterministic
---output). Non-table values use `tostring`.
---@param value any
---@return string
function M.inspect(value)
    if type(value) ~= "table" then
        return tostring(value)
    end
    local parts = {}
    for k, v in pairs(value) do
        table.insert(parts, string.format("%s=%s", tostring(k), tostring(v)))
    end
    table.sort(parts)
    return "{" .. table.concat(parts, ", ") .. "}"
end

---Format a human-readable identifier for a window for log lines.
---Shape: `<class> [<address>] "<title>"` with title truncated to 40 chars.
---Returns the literal string `"<nil>"` when window is nil.
---@param window HL.Window|nil
---@return string
function M.describe_window(window)
    if window == nil then
        return "<nil>"
    end

    local title = tostring(window.title or "")
    if #title > 40 then
        title = title:sub(1, 37) .. "..."
    end

    local class = tostring(window.class or "?")
    local address = tostring(window.address or "?")

    return string.format("%s [%s] \"%s\"", class, address, title)
end

---Normalize a direction shorthand into the canonical long form.
---Hyprland's own focus dispatcher accepts both ("l"/"left" etc.); we mirror that.
---@param dir string|nil
---@return "left"|"right"|"up"|"down"|nil
function M.normalize_direction(dir)
    if dir == "l" or dir == "left" then return "left" end
    if dir == "r" or dir == "right" then return "right" end
    if dir == "u" or dir == "up" then return "up" end
    if dir == "d" or dir == "down" then return "down" end
    return nil
end

return M
