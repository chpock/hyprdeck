# Hyprdeck Roadmap

This document tracks candidate improvements made possible by Hyprland v0.56.2.
Each item is an independent decision gate: it must be discussed and accepted
before implementation. Inclusion here does not imply approval.

The comparison is based on the exact upstream tags:

- Hyprland v0.55.0: `af923e30`
- Hyprland v0.56.2: `efb50993`

Changes present only on Hyprland `main` are explicitly excluded from v0.56.2
capabilities.

## Decision Roadmap

### HD-01: Preserve the Fullscreen Handler During Cascade Repair

**Status:** Completed

Store the source window's `fullscreen_handler` in each close record, require the
candidate to use the same handler, and pass the corresponding `layout_aware`
value to the explicit fullscreen `unset` operation:

- `default` maps to `layout_aware = false`.
- `scrolling` maps to `layout_aware = true`.
- `unknown` cancels automatic repair because the correct handler cannot be
  established.

Hyprland's native close transfer preserves whether fullscreen was layout-managed.
Before HD-01, hyprdeck omitted `layout_aware`, whose default is `true`; in a
scrolling layout this could migrate fullscreen state between handlers before
unsetting it.

**Acceptance gate:** replay default fullscreen, maximized, scrolling-managed
fullscreen, default-managed fullscreen on a scrolling workspace, and a
`syncfullscreen` window rule.

### HD-02: Reconcile Reloads After Property Refresh

**Status:** Completed

On `config.reloaded`, reset coordinator, fullscreen, and hyprsplit state, but do
not immediately queue every workspace. Set a reload-pending latch and queue the
full reconciliation only after the matching `config.props_refreshed` event.

Hyprland v0.56.2 schedules `REFRESH_ALL`, emits `config.reloaded`, performs the
deferred property refresh, and only then emits `config.props_refreshed`. Waiting
for that event prevents hyprdeck reconciliation from racing the rule, decoration,
layout, and workspace updates performed directly by `PropRefresher`. Monitor-rule
application can continue later at render pre-check and is not covered by this
event.

The latch is required because `config.props_refreshed` also fires for unrelated
runtime property changes.

**Acceptance gate:** one reconciliation for the final coalesced reload state,
after property refresh, including syntax-error and repeated-reload cases.

### HD-03: Replace Directional Orphan Merge with `HL.Group:add`

**Status:** Proposed, high priority

Select a known destination group and add standalone tiled windows directly with
`target_group:add(window)` instead of dispatching
`window.move({ into_or_create_group = "l" })`.

Expected benefits:

- no spatial neighbor lookup;
- no dependency on the arbitrary left direction;
- reconciliation works on hidden workspaces;
- the hidden-workspace merge skip can be removed;
- post-state can be checked against the exact destination group.

Important constraints:

- `HL.Group:add` returns no `ActionResult`;
- invalid operations are reported as Lua configuration errors;
- adding a window changes the group's current member;
- adding a grouped window merges its entire source group;
- group mutation must still run from a settled coordinator batch.

**Acceptance gate:** visible and hidden workspaces, focus/current preservation,
fullscreen freeze, denied groups, and failed-operation post-state checks.

### HD-04: Decide Whether Multiple Existing Groups Must Converge

**Status:** Proposed, policy decision required

Current reconciliation skips every already-grouped window, so two existing
groups remain separate even though the documented model describes one deck per
workspace. `HL.Group:add` can merge an entire source group into a selected target
while preserving source order.

Possible policies:

- always merge every tiled group into one deck;
- merge only standalone windows and leave multiple groups untouched;
- merge only groups known to have been created by hyprdeck.

**Dependency:** HD-03.

**Acceptance gate:** an explicit user-facing policy and tests for order, current
member, locked/denied groups, and pre-existing manually created groups.

### HD-05: Make Hyprdeck the Sole Owner of Automatic Grouping

**Status:** Proposed, architectural change

Change the required Hyprland setting to `group.auto_group = false`. Hyprdeck
would create the first singleton group and explicitly add later tiled windows
after settlement.

Expected benefits:

- native `auto_group` can no longer transfer fullscreen to a newly mapped
  window before hyprdeck can intervene;
- one component owns group-membership policy;
- hidden-workspace grouping uses the same path as visible workspaces;
- barred first-map rules are no longer needed to prevent native auto-grouping.

Costs and risks:

- a new window remains standalone until the next coordinator tick;
- a short layout or groupbar transition may be visible;
- hyprdeck must preserve focus, current member, and tab order itself;
- closing an already-grouped fullscreen member still needs cascade repair.

**Dependency:** HD-03.

**Acceptance gate:** real replay for ordinary opens, fullscreen opens and exits,
hidden workspaces, multi-monitor moves, application startup bursts, and visible
transition artifacts.

### HD-06: Replace Dispatcher Ejection with `HL.Group:remove`

**Status:** Proposed, medium priority

Use `group:remove(window)` for explicit ejection, followed by the existing focus
restoration. This removes one dispatcher construction but does not remove the
need for post-state validation because the method returns no result.

**Acceptance gate:** singleton groups, current and inactive members, edge-move
semantics, tiled target reinsertion, fullscreen groups, focus restoration, and
failed removal.

This item should be rejected if the final implementation is not materially
simpler than the dispatcher path.

### HD-07: Define a Deterministic Tab Insertion Policy

**Status:** Proposed, feature policy required

Use the optional one-based index accepted by `HL.Group:add(window, index)` to
place newly reconciled tabs deterministically.

Candidate policies are after-current, first, last, spatial order, or focus
history order. Exactly one documented default is required; otherwise the new API
only moves existing ambiguity into hyprdeck.

**Dependency:** HD-03.

### HD-08: Add Explicit Tab-Reordering Dispatchers

**Status:** Proposed, optional feature

Potential public forms include moving the current tab to the first, last, an
absolute one-based index, or a relative offset. The API must define behavior for
singleton, locked, denied, inactive, and fullscreen groups and must preserve the
focused window unless explicitly documented otherwise.

**Dependency:** HD-07.

### HD-09: Document Touchpad Gesture Integration

**Status:** Proposed, documentation-first feature

Hyprland v0.56 accepts a Lua function as a gesture action. Users can invoke
existing hyprdeck focus dispatchers from left and right swipe gestures without a
new hyprdeck gesture subsystem.

The documentation must warn that a registered gesture can conflict with an
existing user gesture using the same finger count, direction, and modifiers.

### HD-10: Expand Fullscreen Diagnostics

**Status:** Proposed, low-risk diagnostics

Include `stable_id`, `fullscreen_handler`, `pin_fullscreened`,
`allowed_over_fullscreen`, source/candidate handler matching, and the selected
`layout_aware` value in trace output. This changes no behavior but makes future
fullscreen investigations observable without reconstructing hidden state.

### HD-11: Decide Whether to Support Special Workspaces

**Status:** Proposed, low priority

Hyprland v0.56 exposes `workspace.special_active`, but hyprdeck intentionally
excludes special workspaces today. Supporting them requires an explicit policy
for hidden reconciliation, empty scratchpads, hyprsplit interaction, and whether
singleton groups should persist between special-workspace activations.

## Explicit Non-Goals

- Do not remove the settlement coordinator: v0.56.2 has no transaction-complete
  Lua event.
- Do not remove the fullscreen causal reducer: fullscreen events still carry no
  origin information.
- Do not replace hyprsplit duck typing with `hl.get_loaded_plugins()`; plugin
  metadata does not expose the required Lua module API.
- Do not eject and reinsert group members merely to refresh groupbar geometry;
  that can change tab order, focus, and fullscreen state.
- Do not move production handling to `window.open_early`; v0.56.2 maps the normal
  `window.open` event to the later and more complete `openLate` phase.

## Group And Groupbar Changes Useful To Users

These changes do not alter hyprdeck's core grouping contract, but they affect
the experience of users who display or interact with groupbars.

### GB-01: Hide Groupbar for a Singleton Deck

Hyprland v0.56 adds:

```lua
group = {
    groupbar = {
        disable_when_only = true,
    },
}
```

This is directly useful with hyprdeck because the first tiled window is
deliberately turned into a one-member group. With this option, the window keeps
the full tiled content area until a second tab exists. The bar appears when the
group grows and disappears when it returns to one member. Upstream tests verify
the corresponding window geometry changes.

### GB-02: Runtime Refresh for Groupbar Visibility

In v0.56.2, both `group.groupbar.enabled` and
`group.groupbar.disable_when_only` carry `REFRESH_WINDOW_STATES`. Changing either
value at runtime causes Hyprland to update rules, uncache window decorations,
update workspace and window data, recalculate decoration geometry, damage
monitors, and schedule frames.

Lua configurations must use `eval`, not the legacy `keyword` command:

```sh
hyprctl eval 'hl.config({ group = { groupbar = { enabled = false } } })'
hyprctl eval 'hl.config({ group = { groupbar = { enabled = true } } })'
```

### GB-03: Correct Initial Visibility Positioning

The v0.55 decoration assumed the previous visibility was `true` and did not
update that cached value after requesting a reposition. v0.56.2 stores an
initially unknown visibility state, forces positioning on first draw, and records
each subsequent state transition. This is especially important for
`disable_when_only` and runtime enable/disable changes.

### GB-04: Correct Locked-Group Border Colors

v0.56.2 applies locked-group border colors when groups are locked globally by a
keybind as well as when the individual group is locked. This affects the window
border rather than the groupbar gradient, but gives groupbar users consistent
visual lock feedback.

### GB-05: Safer Group Dissolution

Hyprland fixes a crash in group destruction by retaining a valid owner while
members are removed and by handling an empty member vector safely. This is
relevant when users close the final tabs, middle-click tabs, eject members, or
merge complete groups.

### GB-06: Workspace And Monitor Synchronization On Group Add

Adding a window to a group now synchronizes the window's workspace and monitor
with the destination group. This improves cross-monitor and cross-workspace
group operations and prevents a member from retaining state associated with its
old workspace after joining a visible groupbar.

### GB-07: Fullscreen-Controller-Aware Groupbar Interaction

Groupbar click handling now queries the central `FullscreenController` instead
of legacy window-local fullscreen state. Clicking or dragging a groupbar while
the group is fullscreen is therefore gated on the same authoritative state used
by layouts and focus handling.

### GB-08: Correct Groupbar Gradient Configuration Access

v0.56.2 corrects swapped local names for the `enabled` and `gradients` config
handles and uses boolean config values where appropriate. The old conjunction
was commutative, so this is mainly correctness and maintainability rather than a
new visual feature, but it removes a fragile implementation error in groupbar
gradient initialization and refresh.

### GB-09: Group Lifecycle IPC Events Restored

The `togglegroup` socket event is emitted again for group creation and
destruction. This does not provide a new `hl.on` Lua event for hyprdeck, but it is
useful to external status bars, scripts, and debugging tools that want to react
to groupbar lifecycle without polling every window.

### GB-10: Better Native Fullscreen And Focus Behavior Around Groups

The v0.56 fullscreen refactor preserves whether fullscreen is handled by the
default or scrolling handler when the current group member changes or a member
is added. Several fullscreen focus and rendering fixes in v0.56.2 therefore
benefit users who switch groupbar tabs in fullscreen or use groups on a scrolling
layout, even though hyprdeck does not call a new groupbar API.

### GB-11: Known Runtime Geometry Limitation

The following groupbar dimensions do not carry `REFRESH_WINDOW_STATES` in
v0.56.2:

- `height`
- `gaps_out`
- `gaps_in`
- `keep_upper_gap`
- `stacked`
- `indicator_height`
- `indicator_gap`

Their runtime changes depend on draw-time repositioning. In addition,
`CWindow::updateWindowDecos()` asks the decoration positioner for extents before
`CHyprGroupBarDecoration::updateWindow()` refreshes its local member list, and a
group-current change fully updates only the selected member. This supports a
real stale per-member extent hazard, although it does not by itself prove every
reported first-member geometry symptom.

The correct fix belongs upstream: refresh groupbar member and visibility state
before position calculation, or invalidate and recalculate every member after a
membership or metric change.

### GB-12: Features Not Present In v0.56.2

The following related changes exist only in later Hyprland development and must
not be assumed when targeting v0.56.2:

- positional insertion based on the drop location in a groupbar;
- bounds/null protection for a groupbar click that resolves to no member;
- later grouped-fullscreen geometry synchronization fixes;
- later view and decoration-positioner refactors;
- a public Lua API for groupbar geometry, hit testing, or forced repositioning.
