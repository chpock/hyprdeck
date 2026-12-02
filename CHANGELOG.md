# Changelog

This file follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/).
Release numbers follow [Semantic Versioning](https://semver.org/spec/v2.0.0.html)
and refer to hyprdeck, not Hyprland.

## Unreleased

### Fixed

- On Hyprland 0.57.0, hyprdeck now groups standalone tiles on ordinary named
  workspaces. A config reload no longer skips the remaining workspaces when it
  encounters a named or special workspace.
- If another callback moves the target group during automatic grouping, the
  remaining tiles stay on their workspace and hyprdeck does not switch tabs in
  the moved group.
- Workspace and monitor moves now abort if another callback moves the tab to a
  different unnumbered workspace while hyprdeck is detaching it.
- On Hyprland 0.57.0, hyprdeck now finds the surviving tab by its hexadecimal
  window ID when clearing fullscreen inherited from a closing tab in the same group.
- On the `scrolling` layout, hyprdeck no longer resumes automatic grouping when
  a maximized or fullscreen column scrolls out of view. Previously, Hyprland
  could transfer the mode from the group's current tab to a window hyprdeck
  added to that group.
- On Hyprland 0.57 and later, returning a standalone floating window to tiling
  triggers automatic grouping on its ordinary workspace. No configuration or
  keybinding changes are needed. Behavior on Hyprland 0.56 is unchanged.
- With automatic config reload enabled, Hyprland now watches `lua/hyprdeck.lua`
  when hyprdeck is loaded through the repository's `init.lua`. Existing
  installations need no changes.
- Monitor moves no longer detach a tab when the monitor has no available
  workspace or the tab is already on its active workspace. This includes
  next/previous-monitor bindings on a single active monitor when the tab is
  already on its ordinary workspace. No binding changes are needed.

## 0.1.0 - 2026-12-01

This first versioned snapshot records the plugin's existing behavior. Versioning
it does not require any changes to keybindings or configuration.

- On regular workspaces, hyprdeck groups standalone tiled windows without
  merging existing tab groups. It skips automatic grouping on special
  workspaces and while a workspace has a fullscreen window.
- `hyd.dsp.focus` moves between tabs with left/right and uses spatial focus at
  the group edge. `hyd.dsp.window.move` can reorder tabs or send one window to
  another workspace or monitor without taking the rest of its group.

### Known issues on Hyprland 0.57.0

- On a named workspace without a numeric ID, hyprdeck cannot queue standalone
  tiles for grouping. A config reload that encounters such a workspace or a
  special workspace can also skip grouping on the remaining workspaces.
- A tab that inherits fullscreen when another tab closes can stay fullscreen.
  Hyprland supplies the surviving tab's stable ID as hexadecimal text, but
  hyprdeck expects a number when looking up the tab to clear that state.
