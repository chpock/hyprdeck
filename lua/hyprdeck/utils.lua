-- hyprdeck.utils — pure helpers shared across the rest of the codebase.
-- Must not import any other hyprdeck.* module (root of the dependency graph).

local M = {}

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
