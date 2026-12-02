# AGENTS.md

hyprdeck is a Lua plugin for Hyprland's embedded API (v0.56.0 or newer).
Read [README.md](README.md) before changing behavior; it is the user-facing spec.

## Verification

- Run `lua-language-server --check .` for the current API. `.luarc.json` uses
  the installed stubs at `/usr/share/hypr/stubs/hl.meta.lua`.
- Do not run the plugin with a standalone Lua interpreter: only Hyprland supplies
  `hl`. There is no test suite, build, CI, package manager or rockspec. Do not
  run test, build or packaging commands. Add such infrastructure only on explicit request.
- Check behavior only in the operator's **currently running Hyprland session**,
  under the safety rules below. Never download, build or install Hyprland, unpack
  a cached release for testing, set up an isolated environment, or launch a
  second instance (including nested or headless instances of the current version).
- For **any other version**, review the changed code statically. Consult local
  Hyprland source or API declarations if needed. State why it should work or
  what remains uncertain. Do not execute anything against that version, including
  probes, mocks or type checks.

## Live compositor safety

- Except for logs, read-only `hyprctl` queries need no confirmation. Examples
  include `version`, `getoption`, `clients`, `activewindow`, `workspaces`,
  `monitors`, `devices`, and `systeminfo`.
- **Keep the operator's desktop undisturbed throughout setup, the check and
  cleanup.** Leave all pre-existing windows untouched, including indirectly
  through group or workspace operations. If a check needs to act on a window,
  use only disposable windows created for that check on a test-only workspace.
  Do not steal focus, move the operator's cursor, switch their visible workspace
  or rearrange their layout, even temporarily. Skip a destructive or disruptive
  check rather than performing it and restoring the desktop afterwards.
- **Even a non-disruptive state change requires explicit operator confirmation,**
  regardless of tool. Propose the exact commands, targets and expected effects,
  including setup and cleanup. One confirmation covers that sequence; a direct
  request for those exact actions also counts. Ask again if an action or target
  changes. Confirmation does not waive the safety limits above.
- **Never force a config reload (`hyprctl reload`).** Editing a watched file
  can itself trigger a reload when automatic config reload is enabled.
- **Read Hyprland's live logs only with explicit operator permission.** This
  includes `hyprctl rollinglog`, instance log files under `/run/user/`, and
  Hyprland entries in the system journal. Stay within the approved scope.
  Without permission, analyse only excerpts supplied by the operator. Do not
  start log followers or captures.

## Editing the plugin

- Keep `init.lua` a path shim. Load the main module through Hyprland's Lua
  file searcher so auto-reload can watch it. Read `init.lua` before changing
  module loading. Put implementation modules under `lua/hyprdeck/` and keep
  `utils.lua` independent of all other `hyprdeck.*` modules.
- Register production handlers through `events.subscribe()` once per Lua state
  at first `require`. Call `diagnostics.subscribe()` only the first time the log
  level reaches `trace` in that state. Keep `setup()` optional and idempotent.
  Never call `hl.on` from a module body.
- Guard event handlers that inspect an `HL.Window` with `window.is_alive(w)`
  before reading its fields. In production callbacks, record state and queue
  work; leave group and fullscreen changes to `coordinator.lua` after the native
  call returns. For fullscreen on close, read `events.lua` and `fullscreen.lua`
  together.
- For automatic grouping, check [What it does](README.md#what-it-does) and the
  guards in `regroup.lua`. Keep special workspaces outside automatic handling
  without disabling explicit dispatchers there.
- For dispatcher changes, use the [dispatcher reference](README.md#dispatcher-reference).
  Preserve the distinct `focus` and `window.move` contracts. Every constructor
  must return a function: use the module-local `NOOP` on invalid input, never `nil`.
- For workspace/monitor moves, read `group.detach_for_move` with its caller in
  `dispatchers.lua`. Abort if detachment cannot be verified; do not assume the
  detach and move are atomic or add an intermediate focus action. Keep directional
  splits on the separate `group.eject_to_singleton` path.
- Keep hyprsplit optional and independent of load order. For changes to detection
  or cache invalidation, check `hyprsplit.lua` and the reload handler in `events.lua`.

## Lua style and comments

- Use four spaces, no tabs. Start every Lua file with `-- <name> — short description`
  and a paragraph explaining its role or invariants. Use the full module name
  (`hyprdeck` or `hyprdeck.<module>`), or the filename for a non-module such as
  the `init.lua` shim. Annotate public functions with LuaCATS and use the installed
  `HL.*` types.
- Route all logging through `hyprdeck.log`. Reserve `log.error` for misconfiguration
  the user can act on; it shows a desktop notification.
- Read the comments explaining the affected behavior before editing. Preserve
  valid rationale and move it with the code; revise only what is outdated. If a
  change conflicts with a documented requirement, get operator approval before
  changing either the code or its comment.
- Explain new or changed non-obvious logic next to the code: what it does and
  why. If a simpler alternative looks valid, explain what it would break. For
  orchestration and native side effects, explain why the ordering and guards
  matter. A README entry or task report is not a substitute. Do not cut useful
  rationale for brevity.
- Mark each version-specific workaround at its site:
  `-- COMPAT(Hyprland <version or range>): <API difference>; <when to remove it>.`
  If the code also serves current versions, identify only the legacy behavior
  that can go. When dropping a version, run `rg -nF 'COMPAT(Hyprland ' -g '*.lua'`
  and remove or narrow each obsolete workaround.

## Documentation and local files

- Update `README.md` in the same change as any observable behavior: public API,
  grouping rules, required settings, hyprsplit integration, or installation. If
  the shim or module paths change, verify the documented clone-and-require steps.
- For a user-visible change, update `Unreleased` in `CHANGELOG.md` in the same
  change. Describe the effect on users and any migration steps. Leave purely
  internal changes in Git history; they need no README update.
- Keep `roadmap.md` untracked. Never use its item IDs in source or committed
  documentation; describe the requirement or rationale directly.

## Releases and commits

- Version hyprdeck independently of Hyprland. During `0.x`, bump the patch for
  compatible fixes. For a feature or breaking change, bump the minor and reset
  the patch to zero. `1.0.0` requires an explicit decision to stabilize the API.
- At release, move notes under `## X.Y.Z - YYYY-MM-DD` using the release date.
  Keep `Unreleased` first, then the newest release. Put an **annotated** `vX.Y.Z`
  tag on the commit containing that dated entry. Never move a published tag;
  issue a new version for a correction.
- Commit, tag, push or publish only when explicitly authorized. Preparing notes
  authorizes none of these actions.
- Use [Conventional Commits](https://www.conventionalcommits.org/). The usual
  types here are `feat`, `fix`, `docs`, `refactor`, `perf`, `style`, `chore` and
  `revert`. With no test suite, build or CI, `test`, `build` and `ci` are rarely used.
- A scope is optional but encouraged. For a module, use its name without
  `hyprdeck.`. Use `readme` for docs-only commits and omit the scope for changes
  spanning most of the repo.
- Start the summary with a lowercase imperative, use at most 72 characters and
  omit the trailing period. When needed, explain why and any non-obvious
  consequences in the body, wrapped at about 72 columns.
- Treat any change to the public API surface documented in the README as breaking.
  Use **both** `!` after the type or scope and a `BREAKING CHANGE:` footer stating
  what broke and how to migrate.
