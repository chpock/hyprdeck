-- hyprdeck.coordinator — settled event-batch reconciliation.
--
-- Hyprland invokes Lua event callbacks from inside compositor transactions.
-- Mutating groups from those callbacks can therefore change what the still-
-- running C++ transaction observes. This module postpones every production
-- reconciliation to the next event-loop turn, after the synchronous event's C++
-- call stack has returned, then re-queries live state before it allows regrouping.
-- This is not a general animation-completion barrier; it specifically prevents
-- Lua from mutating the still-running transaction that emitted the event.
-- Only primitive workspace keys and reason strings cross that boundary;
-- retaining HL userdata would make the timer dereference expired C++ objects.

local log = require("hyprdeck.log")
local workspace = require("hyprdeck.workspace")
local fullscreen = require("hyprdeck.fullscreen")
local regroup = require("hyprdeck.regroup")

local M = {}

---@class hyprdeck.PendingWorkspace
---@field reasons table<string, true>

---@type table<hyprdeck.WorkspaceKey, hyprdeck.PendingWorkspace>
local pending = {}

---@type HL.Timer|nil
local timer = nil
local flushing = false

local flush

---Create the sole reusable timer lazily, so requiring the module does not arm
---an otherwise idle callback. A oneshot timer cannot be reused: Hyprland drops
---its callback reference after it fires, while event bursts need the same timer
---for every future settlement.
---@return HL.Timer
local function get_timer()
    if timer ~= nil then
        return timer
    end

    timer = hl.timer(function()
        flush()
    end, {
        timeout = 1,
        type = "repeat",
    })

    -- Repeat timers re-arm before invoking Lua. Keep this one dormant until a
    -- workspace is queued instead of waking the compositor every millisecond.
    timer:set_enabled(false)
    return timer
end

---Return sorted reasons only for deterministic trace output; ordering has no
---behavioural meaning and must not leak Lua table iteration order into logs.
---@param entry hyprdeck.PendingWorkspace
---@return string
local function describe_reasons(entry)
    local reasons = {}
    for reason in pairs(entry.reasons) do
        table.insert(reasons, reason)
    end
    table.sort(reasons)
    return table.concat(reasons, ",")
end

---Queue one ordinary workspace for settled reconciliation.
---@param key hyprdeck.WorkspaceKey
---@param reason string
function M.request(key, reason)
    local entry = pending[key]
    if entry == nil then
        entry = { reasons = {} }
        pending[key] = entry
    end
    entry.reasons[reason] = true

    -- The workspace must remain frozen even if an intermediate fullscreen=0
    -- event has already changed native state. Clearing the freeze here would
    -- recreate the close-time regroup race before the timer gets to run.
    fullscreen.mark_unsettled(key)
    get_timer():set_enabled(true)
end

---Queue every current ordinary workspace without retaining any userdata.
---@param reason string
function M.request_all(reason)
    for _, ws in ipairs(hl.get_workspaces()) do
        local key = workspace.key(ws)
        if key ~= nil then M.request(key, reason) end
    end
end

---Drop pending work and reducer state after a config reload. Replaying stale
---causal records would let events from the old configuration alter new state.
function M.reset_state()
    pending = {}
    fullscreen.reset_state()
    if timer ~= nil then
        timer:set_enabled(false)
    end
end

flush = function()
    local active_timer = get_timer()

    -- Hyprland re-arms repeat timers before entering Lua. Disable it first so
    -- only events observed during this flush can request another tick.
    active_timer:set_enabled(false)

    if flushing then
        -- A timer callback should not nest, but refusing a nested flush is safer
        -- than reconciling the same workspace against two partial snapshots.
        log.warning("coordinator.flush: nested flush ignored")
        if next(pending) ~= nil then
            -- Do not strand work after the defensive return. Re-arming preserves
            -- the next-turn boundary without attempting recursive processing.
            active_timer:set_enabled(true)
        end
        return
    end

    -- Detach the current batch before doing any dispatch. A correction can emit
    -- Lua events synchronously; those events then accumulate in `pending` and
    -- are deliberately processed on the next tick, never in this stale batch.
    local current = pending
    pending = {}
    flushing = true

    local keys = {}
    for key in pairs(current) do
        table.insert(keys, key)
    end
    table.sort(keys, workspace.key_less)

    for _, key in ipairs(keys) do
        local entry = current[key]
        log.debug("coordinator.flush: ws=%s reasons=%s",
            tostring(key), describe_reasons(entry))

        local ok, err = xpcall(function()
            -- Repair consumes the old close records and checks the live workspace
            -- before each unset. An unset can synchronously enqueue another event.
            fullscreen.repair_close_cascades(key)

            if pending[key] ~= nil then
                -- A correction or another compositor action changed this
                -- workspace while it was being processed. Keep it frozen until
                -- that new batch is observed instead of using a stale snapshot.
                log.debug("coordinator.flush: ws=%s changed during flush, deferring regroup",
                    tostring(key))
            else
                fullscreen.mark_settled(key)

                -- Resolve again after any dispatch. Do not regroup a special or
                -- redirect a disappeared workspace's work to the active one.
                local ws = workspace.resolve(key)
                if ws == nil then
                    log.trace("coordinator.flush: dropping unmanaged workspace key=%s", tostring(key))
                else
                    -- regroup_workspace checks the freeze at entry. Repeating it
                    -- here would scan scrolling windows twice without guarding
                    -- against callbacks that run later inside Group:add.
                    regroup.regroup_workspace(ws)
                end
            end
        end, function(message)
            return tostring(message)
        end)

        if not ok then
            -- One malformed workspace must not leave `flushing` true or block
            -- every future batch. A reentrant request retains its freeze; with
            -- no request, native fullscreen remains the safe regrouping guard.
            if pending[key] == nil then
                fullscreen.mark_settled(key)
            end
            log.warning("coordinator.flush: ws=%s failed: %s",
                tostring(key), err)
        end
    end

    flushing = false

    if next(pending) ~= nil then
        -- Reentrant events form a distinct next batch. A separate tick gives
        -- their originating C++ transaction time to finish before we inspect it.
        active_timer:set_enabled(true)
    end
end

return M
