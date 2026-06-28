-- hyprdeck.group — operations on Hyprland tab groups.
-- Anything that introspects window.group or dispatches a group-* action
-- belongs here.

local log = require("hyprdeck.log")
local utils = require("hyprdeck.utils")

local M = {}

---Locate `w` inside its group's member list. Identity is matched by
---`.address` (string, stable and unique).
---@param w HL.Window|nil
---@return integer|nil position 1-based index of w in group.members
---@return integer|nil group_size total number of members
function M.position_in_group(w)
    if w == nil or w.group == nil then
        return nil, nil
    end

    local members = w.group.members
    if type(members) ~= "table" then
        log.debug("group.position_in_group: %s has group but members is %s",
            utils.describe_window(w), type(members))
        return nil, nil
    end

    for i, member in ipairs(members) do
        if member ~= nil and member.address == w.address then
            log.debug("group.position_in_group: %s -> %d/%d",
                utils.describe_window(w), i, #members)
            return i, #members
        end
    end

    log.debug("group.position_in_group: %s NOT FOUND in own group (size=%d)",
        utils.describe_window(w), #members)
    return nil, nil
end

---Build a stable comparable signature of `w`'s group membership.
---Returns a sorted comma-joined string of member addresses, or nil when
---`w` has no group. Two calls return equal strings iff the set of members
---is identical — useful for detecting that a directional dispatcher
---silently no-opped.
---@param w HL.Window|nil
---@return string|nil
function M.membership_signature(w)
    if w == nil or w.group == nil then
        return nil
    end

    local members = w.group.members
    if type(members) ~= "table" then
        return nil
    end

    local addrs = {}
    for _, member in ipairs(members) do
        if member ~= nil and member.address ~= nil then
            table.insert(addrs, tostring(member.address))
        end
    end

    table.sort(addrs)
    local sig = table.concat(addrs, ",")
    log.debug("group.membership_signature: %s -> [%d members]",
        utils.describe_window(w), #addrs)
    return sig
end

---Force `w` out of its current group and explicitly re-focus it.
---
---Hyprland's default with `group.focus_removed_window = false` keeps focus
---on the remaining group after ejection. This helper makes focus follow
---the moved window so the user's "move my window out" intent matches the
---resulting focus.
---@param w HL.Window
function M.eject(w)
    log.debug("group.eject: %s leaving group + re-focusing", utils.describe_window(w))
    hl.dispatch(hl.dsp.window.move({
        out_of_group = true,
        window = w,
    }))
    hl.dispatch(hl.dsp.focus({ window = w }))
end

return M
