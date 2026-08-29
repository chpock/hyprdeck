-- hyprdeck.regroup — high-level regrouping logic.
-- Composes window/workspace/group/fullscreen helpers into the user-visible
-- "every workspace has a single tab group" invariant.

local log = require("hyprdeck.log")
local utils = require("hyprdeck.utils")
local window = require("hyprdeck.window")
local workspace = require("hyprdeck.workspace")
local fullscreen = require("hyprdeck.fullscreen")

local M = {}

---Bootstrap a tab group from the FIRST tiled window opened on a workspace.
---
---When a new window is opened this turns it into a (one-member) group iff
---it is tiled, not already grouped, has a workspace, the workspace isn't
---frozen by fullscreen or an unsettled event batch, AND it is the only tiled
---window on that workspace. Subsequent windows then auto-merge into the group via
---Hyprland's `group.auto_group` combined with regroup_workspace called
---from the window.open handler.
---@param w HL.Window|nil
function M.ensure_first_window_is_group(w)
    log.debug("regroup.ensure_first_window_is_group: %s", utils.describe_window(w))

    if w == nil then
        log.debug("  no window, skipping")
        return
    end

    if not window.is_tiled(w) then
        log.debug("  not a tile candidate, skipping")
        return
    end

    if window.is_grouped(w) then
        log.debug("  already grouped, skipping")
        return
    end

    local ws = w.workspace
    if ws == nil then
        log.info("Window has no workspace: %s", utils.describe_window(w))
        return
    end

    if ws.special then
        log.debug("  ws %s is special, skipping", tostring(ws.id))
        return
    end

    if fullscreen.workspace_is_frozen(ws) then
        -- A pending event batch is as unsafe as native fullscreen: either can
        -- still change before Hyprland returns from the originating operation.
        log.debug("  ws %s is fullscreen or unsettled, skipping (workspace frozen)",
            tostring(ws.id))
        return
    end

    local windows = workspace.tiled_windows(ws)

    if #windows ~= 1 then
        log.debug("  not the only tiled window on ws %s (count=%d), skipping",
            tostring(ws.id), #windows)
        return
    end

    log.info("Created initial group for workspace %s: %s",
        tostring(ws.id), utils.describe_window(w))
    hl.dispatch(hl.dsp.group.toggle({ window = w }))
end

---Reconcile a workspace so every tiled window is folded into a single
---tab group anchored at the leftmost.
---
---Two-phase:
---  * BOOTSTRAP — if no window on the workspace is grouped yet, toggle
---    the leftmost into a group via `hl.dsp.group.toggle`. Works regardless
---    of workspace visibility (no geometry lookup involved).
---  * MERGE — fold every remaining orphan into the leftward group via
---    `hl.dsp.window.move({ into_or_create_group = "l" })`. SKIPPED when
---    the workspace is not currently visible (Hyprland's directional
---    dispatcher filters out non-visible workspaces and would silently
---    no-op). Hidden workspaces self-heal lazily via workspace.active.
---
---No-op when workspace == nil, the workspace has no tiled windows, or the
---workspace is frozen by fullscreen or an unsettled event batch.
---@param ws HL.Workspace|nil
function M.regroup_workspace(ws)
    if ws == nil then
        log.debug("regroup.regroup_workspace: called with nil workspace")
        return
    end

    if ws.special then
        log.debug("regroup.regroup_workspace: ws=%s is special, skipping", tostring(ws.id))
        return
    end

    log.debug("regroup.regroup_workspace: ws=%s special=%s visible=%s active=%s",
        tostring(ws.id),
        tostring(ws.special),
        tostring(ws.visible),
        tostring(ws.active))

    if fullscreen.workspace_is_frozen(ws) then
        -- Never merge against a transient window list. In particular, an
        -- unmapping fullscreen window is still reported as tiled for part of
        -- CWindow::unmapWindow(), which created the original regression.
        log.debug("regroup.regroup_workspace: ws=%s is fullscreen or unsettled, skipping (workspace frozen)",
            tostring(ws.id))
        return
    end

    local windows = workspace.tiled_windows(ws)
    if #windows == 0 then
        log.debug("regroup.regroup_workspace: ws=%s has no tiled windows, skipping",
            tostring(ws.id))
        return
    end

    -- Sort left-to-right so "the leftmost" is well defined.
    table.sort(windows, function(a, b)
        local ax = (type(a.at) == "table" and a.at.x) or 0
        local bx = (type(b.at) == "table" and b.at.x) or 0
        return ax < bx
    end)

    log.info("Processing workspace %s with %d tiled window(s)", tostring(ws.id), #windows)

    -- Does any window on this workspace already belong to a group?
    local has_group = false
    for _, w in ipairs(windows) do
        if window.is_grouped(w) then
            has_group = true
            break
        end
    end
    log.debug("regroup.regroup_workspace: ws=%s has_existing_group=%s",
        tostring(ws.id), tostring(has_group))

    -- BOOTSTRAP PHASE.
    -- `group.toggle` flips window.m_group directly with no geometry lookup,
    -- so it works regardless of workspace visibility.
    if not has_group then
        log.info("  bootstrapping leftmost as new group: %s",
            utils.describe_window(windows[1]))
        hl.dispatch(hl.dsp.group.toggle({ window = windows[1] }))
    end

    -- MERGE PHASE.
    -- The directional dispatcher (into_or_create_group) resolves the target
    -- group via Compositor::getWindowInDirection, which filters out windows
    -- on non-visible workspaces. Merging therefore only works when this
    -- workspace is currently displayed on a monitor. Hidden workspaces are
    -- retried lazily via the workspace.active handler.
    if not ws.visible then
        log.info("  skipping merge phase (workspace not visible, will retry on activation)")
        return
    end

    for _, w in ipairs(windows) do
        if window.is_grouped(w) then
            log.info("  already grouped: %s", utils.describe_window(w))
        else
            log.info("  merging into leftward group: %s", utils.describe_window(w))
            hl.dispatch(hl.dsp.window.move({
                into_or_create_group = "l",
                window = w,
            }))
        end
    end
end

---Run M.regroup_workspace on every non-special workspace.
---Special workspaces (scratchpads, overview, etc.) are skipped because
---they behave differently and forcibly grouping them would be surprising.
function M.regroup_all_workspaces()
    local all = hl.get_workspaces()
    log.debug("regroup.regroup_all_workspaces: scanning %d workspaces", #all)
    for _, ws in ipairs(all) do
        if ws.special then
            log.debug("regroup.regroup_all_workspaces: skipping special ws %s",
                tostring(ws.id))
        else
            M.regroup_workspace(ws)
        end
    end
end

return M
