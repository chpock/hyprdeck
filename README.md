# hyprdeck

A small Lua library for [Hyprland](https://github.com/hyprwm/hyprland) that
folds standalone tiled windows into a workspace **tab group**: one tile is
visible, the rest sit behind it as tabs. Think monocle layout, but with the
tab strip on top and keybinds to flip between cards, reorder them, and throw
them at other workspaces or monitors.

It is built on Hyprland's Lua group/fullscreen API from `v0.56.0` and is
loaded from your `hyprland.lua` like any other Lua plugin.

## What it does

When loaded, hyprdeck keeps one invariant on every non-special workspace:

> Every standalone tiled window joins the workspace's primary tab group,
> anchored on the leftmost existing group or tile.

Pre-existing secondary groups are left intact rather than merged implicitly.

That happens automatically — you do not need to call anything. New windows
get merged into the group on open. Hidden workspaces are reconciled directly;
they do not have to become visible before standalone tiles can join their
existing group. Floating and fullscreen windows are left alone, and a workspace that contains a
fullscreen window is "frozen" — hyprdeck won't touch its groups until the
window leaves fullscreen. A grouped window keeps its membership and tab
position while fullscreen; a standalone fullscreen window is considered for
grouping only after it returns to tiled state.

Production events are reconciled after their compositor transaction settles,
not from inside the event callback. This matters when a fullscreen window is
closing: it prevents an already-closing standalone window from being inserted
into a group and becoming an artificial `nextInGroup` fullscreen successor.

On top of that, hyprdeck ships replacements for Hyprland's `focus` and
`window.move` dispatchers. They behave like the originals everywhere
except in three cases that are otherwise painful to script:

- **Group-aware horizontal focus.** Inside a multi-tab group, `left`/`right`
  cycle through tabs; at the edge they fall through to spatial focus
  (so you cross over to the neighbouring monitor as usual).
- **Group-aware horizontal move.** Inside a group, `left`/`right` reorder
  the current tab. At the edge they attempt a native directional merge when
  a tiled neighbour exists on the same workspace. If no such neighbour
  exists, or the group membership remains unchanged, the active member is
  ejected from a multi-member group; a sole member stays unchanged.
- **Eject-before-move.** Moving a window to another workspace or monitor
  first removes it from its group, so the receiving workspace doesn't end
  up with a foreign tab welded to its deck.

## Requirements

- Hyprland `>= v0.56.0` (stable window selectors and group/fullscreen API).

## Installation

Clone the repo somewhere your Lua loader can see it. The simplest spot is
your Hyprland config directory:

```sh
git clone https://github.com/chpock/hyprdeck ~/.config/hypr/hyprdeck
```

Then in `~/.config/hypr/hyprland.lua`, require it once:

```lua
local hyd = require("hyprdeck")
```

That's the whole installation. `require` runs the module's initialisation,
which seeds defaults, subscribes the event handlers, and returns the
public API table. There is no separate "enable" step.

### Installing to a custom location (advanced)

The default install above works because Hyprland's Lua loader looks for
modules under `~/.config/hypr/` — so a clone at `~/.config/hypr/hyprdeck`
is found by `require("hyprdeck")` automatically. If you'd rather keep the
checkout somewhere else (a shared `~/src`, a Nix store path, etc.), you
have two equivalent options.

**Option 1: symlink.** Make the custom location reachable from the
default place. Nothing in `hyprland.lua` has to change:

```sh
git clone https://github.com/chpock/hyprdeck /path/to/hyprdeck
ln -s /path/to/hyprdeck ~/.config/hypr/hyprdeck
```

**Option 2: extend `package.path`.** Tell Lua where to look, then require
as usual. The line must come **before** the `require("hyprdeck")` call.
Two patterns work:

```lua
-- Point at the PARENT directory of the checkout. `?` is substituted with
-- the module name ("hyprdeck"), so Lua resolves it to
-- /path/to/hyprdeck/init.lua.
package.path = "/path/to/?/init.lua;" .. package.path

-- Or point straight at the lua/ subdirectory inside the checkout. This
-- skips the top-level init.lua shim and loads lua/hyprdeck.lua directly.
package.path = "/path/to/hyprdeck/lua/?.lua;" .. package.path

local hyd = require("hyprdeck")
```

A common pitfall: writing `"/path/to/hyprdeck/?/init.lua"` instead of
`"/path/to/?/init.lua"`. The `?` expands to `hyprdeck`, so the first
form looks for `/path/to/hyprdeck/hyprdeck/init.lua` and fails with
`module 'hyprdeck' not found`.

## Configuration

### hyprdeck options

hyprdeck has sensible defaults; calling `setup` is only needed if you want
to override them. It is idempotent, safe to call multiple times, and never
produces duplicate event handlers:

```lua
local hyd = require("hyprdeck").setup({
  log_level = "info",  -- "error" | "warning" | "info" | "debug" | "trace"
})
```

| Option      | Type   | Default  | Description                                    |
| ----------- | ------ | -------- | ---------------------------------------------- |
| `log_level` | string | `"info"` | Verbosity of Hyprland-log output (see below).  |

`error`s also surface as a sticky red Hyprland notification, so a
misconfigured binding is hard to miss. Setting `log_level = "trace"`
additionally subscribes a set of read-only event handlers that log
window/workspace transitions — useful when reporting a bug, noisy
otherwise.

### Debugging

hyprdeck writes through Hyprland's Lua logger. Follow Lua log messages in
real time with:

```sh
script -qfec 'hyprctl rollinglog -f' /dev/null | grep --line-buffered -iF '[Lua]'
```

### Hyprland settings

hyprdeck only works well when a couple of Hyprland options are set the
way it expects. The `group.auto_group` setting in particular is effectively
required — without it, every new window would have to be merged by
hyprdeck after the fact, and you'd see a visible flicker.

The following block is the recommended baseline. Drop it into your
`hl.config({ ... })`:

```lua
hl.config({
  general = {
    -- Tab groups work in any tiled layout, but `master` puts the focused
    -- window in a fixed primary slot, which pairs naturally with
    -- hyprdeck's "one visible card + tab strip" model.
    layout = "master",
  },

  group = {
    -- REQUIRED. New tiled windows automatically merge into the existing
    -- group. Without this, hyprdeck would have to merge every window
    -- after window.open and you'd see a flicker as the layout settles.
    auto_group = true,

    -- REQUIRED. When a window is removed from a group, leave focus on
    -- the group. hyprdeck's eject helper assumes this default and
    -- explicitly re-focuses the moved window itself.
    focus_removed_window = false,

    -- Recommended. New tabs land right after the currently focused one
    -- instead of at the end of the strip.
    insert_after_current = true,

    -- Recommended. When a window is sent to another workspace it merges
    -- into that workspace's group instead of arriving as a loose tile.
    group_on_movetoworkspace = true,

    -- The tab strip is the surface you're actually looking at, so it's
    -- worth styling. The block below is the author's setup — feel free
    -- to swap colours and sizes; hyprdeck doesn't require any of it.
    groupbar = {
      enabled            = true,
      render_titles      = true,
      scrolling          = true,
      middle_click_close = true,

      height       = 22,
      font_size    = 12,
      font_family  = "Sans",
      text_padding = 0,

      -- Render full per-tab backgrounds instead of just a thin line.
      gradients        = true,
      indicator_height = 0,

      col = {
        active   = "rgba(33ccff30)",
        inactive = "rgba(2a2a2a55)",
      },

      text_color          = "rgba(ffffffdd)",
      text_color_inactive = "rgba(b0b0b0ff)",

      -- Round each tab individually rather than only the outer edges
      -- of the whole bar.
      gradient_rounding         = 8,
      gradient_round_only_edges = false,

      -- Visual separator between tabs (substitutes for a per-tab border).
      gaps_in        = 8,
      gaps_out       = 5,
      keep_upper_gap = false,
    },
  },

  misc = {
    -- Recommended. This prevents native fullscreen retention for ordinary
    -- standalone successors. Hyprland still transfers fullscreen to a
    -- grouped nextInGroup regardless of this option; after the close event
    -- settles, hyprdeck identifies that grouped inheritance and explicitly
    -- unsets it without removing or re-inserting any group member.
    exit_window_retains_fullscreen = false,
  },
})
```

## Keybinding examples

The dispatcher constructors return closures that you hand straight to
`hl.bind`:

```lua
local hyd = require("hyprdeck")
local mod = "SUPER"

-- Group-aware focus. Horizontal cycles tabs inside a group, then falls
-- through to spatial focus. Vertical is always spatial.
hl.bind(mod .. " + left",  hyd.dsp.focus({ direction = "left"  }))
hl.bind(mod .. " + right", hyd.dsp.focus({ direction = "right" }))
hl.bind(mod .. " + up",    hyd.dsp.focus({ direction = "up"    }))
hl.bind(mod .. " + down",  hyd.dsp.focus({ direction = "down"  }))

-- Group-aware move. Reorders inside the group; at the edge merges with
-- the neighbour group or ejects.
hl.bind(mod .. " + SHIFT + left",  hyd.dsp.window.move({ direction = "left"  }))
hl.bind(mod .. " + SHIFT + right", hyd.dsp.window.move({ direction = "right" }))
hl.bind(mod .. " + SHIFT + up",    hyd.dsp.window.move({ direction = "up"    }))
hl.bind(mod .. " + SHIFT + down",  hyd.dsp.window.move({ direction = "down"  }))

-- Switch workspaces, and send the current window to another workspace.
-- The move variant ejects from the current group first.
for i = 1, 10 do
  local key = i % 10 -- 10 maps to key 0
  hl.bind(mod .. " + " .. key,         hyd.dsp.focus({ workspace = i }))
  hl.bind(mod .. " + SHIFT + " .. key, hyd.dsp.window.move({ workspace = i, follow = true }))
end

-- Send the current window to the next/previous monitor. Ejects first.
hl.bind(mod .. " + CONTROL + up",   hyd.dsp.window.move({ monitor = "+1" }))
hl.bind(mod .. " + CONTROL + down", hyd.dsp.window.move({ monitor = "-1" }))
```

## Dispatcher reference

All dispatchers live under `hyd.dsp`. They validate their arguments at
bind time; an invalid argument is logged as an error and replaced with a
no-op so Hyprland's `bind` call doesn't crash.

### `hyd.dsp.focus(args)`

**Drop-in replacement for `hl.dsp.focus(args)`.** Use it everywhere you
would use `hl.dsp.focus` — including bindings that have nothing to do
with groups — so that the group-aware behaviour kicks in whenever it
applies and you don't have to remember which dispatcher goes where.

Two shapes:

- `{ direction = "left" | "right" | "up" | "down" }` — group-aware focus.
  `direction` must be the only key. Inside a multi-member group,
  horizontal moves to the previous/next tab; at the edge of the group
  (or in vertical) it delegates to Hyprland's spatial focus.
- Anything else — passthrough to `hl.dsp.focus(args)`. If `args.workspace`
  is set and hyprsplit is loaded, the workspace selector is translated
  through hyprsplit before dispatch. This means `{ workspace = 3 }`
  resolves to the third workspace on the current monitor, not workspace
  id 3 globally.

### `hyd.dsp.window.move(args)`

Unlike `hyd.dsp.focus`, this is **not** a full replacement for
`hl.dsp.window.move`. It implements three specific shapes — and only
these three — chosen for moving windows in and out of tab groups. For
any other move dispatch (e.g. `active`, `cursor`, `tag = ...`) keep
using `hl.dsp.window.move` directly.

Exactly one of `direction` / `workspace` / `monitor` is required.

- `{ direction = "left" | "right" | "up" | "down" }` — group-aware move.
  Within the group, reorders by one slot. At the edge, attempts a native
  directional merge when a tiled neighbour exists on the same workspace.
  With no such neighbour, or if group membership remains unchanged, the
  active member is ejected from a multi-member group; a sole member stays
  unchanged.
- `{ workspace = sel, follow? = bool }` — eject from the current group,
  then `hl.dsp.window.move` to `sel`. `sel` is run through hyprsplit
  translation when hyprsplit is loaded.
- `{ monitor = sel, follow? = bool }` — eject from the current group,
  then `hl.dsp.window.move` to `sel`.

`follow` controls whether focus follows the moved window. When omitted,
Hyprland's default applies.

## hyprsplit compatibility

hyprdeck transparently cooperates with
[hyprsplit](https://github.com/shezdy/hyprsplit) (per-monitor workspace
sets). When hyprsplit is loaded, any workspace selector passed to
`hyd.dsp.focus` or `hyd.dsp.window.move` is run through
`hs.get_workspace_string` first, so the same `{ workspace = 3 }` binding
means "the third workspace on this monitor" instead of "workspace id 3".

Detection is automatic and survives module-name renames (the lookup is
duck-typed against `package.loaded`). If hyprsplit is not loaded the
selectors are passed through unchanged, so you do not need to gate
anything in your config.

There is no required load order — `require("hyprsplit")` and
`require("hyprdeck")` may appear in either order.

## Related / alternative projects

- [hy3](https://github.com/outfoxxed/hy3) — i3/sway-style tree tiling for
  Hyprland. Different model: explicit horizontal/vertical splits and
  tabbed/stacked containers as first-class layouts, implemented as a
  native C++ plugin.
- [hyprland-go monocle script](https://gist.github.com/Atrate/b08c5b67172abafa5e7286f4a952ca4d) —
  external Go program that keeps one window visible at a time by
  manipulating Hyprland over IPC.
- [hyprland-go](https://github.com/thiagokokada/hyprland-go) — Go
  bindings for Hyprland's IPC, useful if you'd rather script this
  behaviour from outside the compositor.

## Source, bugs, feature requests

The project lives at <https://github.com/chpock/hyprdeck>.

- Source code: [github.com/chpock/hyprdeck](https://github.com/chpock/hyprdeck)
- Bug reports and feature requests:
  [github.com/chpock/hyprdeck/issues](https://github.com/chpock/hyprdeck/issues)

When filing a bug, please attach the Hyprland log captured with
`log_level = "trace"` — it makes event ordering visible and is usually
the difference between a reproducible report and guesswork.

## License

BSD 3-Clause. See [LICENSE](./LICENSE).
