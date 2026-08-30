-- hyprdeck.log — leveled logging.
--
-- Severity ordering (ascending):
--   error    1    notify_error + 10-second Hyprland notification (always printed)
--   warning  2    yellow warning text (alias: "warn")
--   info     3    user-facing milestones
--   debug    4    verbose trace ("[hyprdeck debug] ...")
--   trace    5    breadcrumbs ("[hyprdeck trace] ...") AND trace-only event hooks
--
-- The set_level()/get_level() functions accept and return the names above.
-- level_at_least("trace") drives whether events.subscribe registers the
-- diagnostic-only handlers (window.active, window.open_early, etc.).

local M = {}

---Severity name -> numeric threshold mapping.
---@type table<string, integer>
M.LEVELS = {
    error = 1,
    warning = 2,
    warn = 2,  -- alias
    info = 3,
    debug = 4,
    trace = 5,
}

---Current threshold; messages with a higher numeric severity are dropped.
---Starts at "info" so logging works sensibly before setup() runs.
M._current = M.LEVELS.info

---Set the active log level by name. Returns true on success, false (and
---prints an error) on an unknown level.
---@param level string
---@return boolean
function M.set_level(level)
    local n = M.LEVELS[tostring(level):lower()]
    if n == nil then
        print(string.format("[hyprdeck] error: unknown log_level %q", tostring(level)))
        return false
    end
    M._current = n
    return true
end

---Get the active log level as its canonical name.
---@return string
function M.get_level()
    for name, n in pairs(M.LEVELS) do
        if n == M._current and name ~= "warn" then
            return name
        end
    end
    return "unknown"
end

---Return true if `level` is enabled at the current threshold (`level_at_least`
---is inclusive: passing "info" returns true when current >= info).
---@param level string
---@return boolean
function M.level_at_least(level)
    local n = M.LEVELS[tostring(level):lower()]
    if n == nil then return false end
    return M._current >= n
end

---Log an error AND surface it as a long-lived red Hyprland notification.
---ALWAYS printed regardless of log_level (error is the floor).
---@param fmt string  string.format format string
---@param ... any  arguments substituted into fmt
function M.error(fmt, ...)
    local msg = string.format("[hyprdeck] error: " .. fmt, ...)
    print(msg)
    -- pcall guard so a missing hl.notification (e.g. during early bootstrap)
    -- never crashes the calling code.
    pcall(function()
        hl.notification.create({
            text = msg,
            -- `timeout` is the canonical v0.56 field. The runtime also accepts
            -- legacy aliases, but a numeric value keeps the call aligned with
            -- HL.NotificationOptions without changing the 10-second behavior.
            timeout = 10000,
            icon = 3,
            color = "rgb(ff0000)",
        })
    end)
end

---Log a warning. Printed when current >= warning.
---@param fmt string
---@param ... any
function M.warning(fmt, ...)
    if M._current < M.LEVELS.warning then return end
    print(string.format("[hyprdeck] warning: " .. fmt, ...))
end

---Log an info-level user-facing milestone. Printed when current >= info.
---@param fmt string
---@param ... any
function M.info(fmt, ...)
    if M._current < M.LEVELS.info then return end
    print(string.format("[hyprdeck] " .. fmt, ...))
end

---Log a verbose debug trace. Printed when current >= debug.
---@param fmt string
---@param ... any
function M.debug(fmt, ...)
    if M._current < M.LEVELS.debug then return end
    print(string.format("[hyprdeck debug] " .. fmt, ...))
end

---Log a trace-level breadcrumb. Printed when current >= trace.
---@param fmt string
---@param ... any
function M.trace(fmt, ...)
    if M._current < M.LEVELS.trace then return end
    print(string.format("[hyprdeck trace] " .. fmt, ...))
end

return M
