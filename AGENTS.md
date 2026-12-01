# AGENTS.md

Single-purpose Lua plugin for Hyprland's embedded Lua API (≥ v0.56.0). The
`README.md` is the authoritative user-facing spec — read it once before
changing semantics.

## What this repo is NOT

- **No tests, no build, no CI, no package manager, no rockspec.** Don't run
  `make`, `npm`, `cargo`, `busted`, `luarocks`, etc. — none of it exists or
  applies. Don't add any of it without an explicit request.
- **Not runnable standalone.** The code only executes inside Hyprland's
  embedded Lua state, where the `hl.*` global is injected by the
  compositor. `lua lua/hyprdeck.lua` will crash on the first `hl.on(...)`.

## Verification

- **Behaviour:** Use only the operator's currently running Hyprland session,
  subject to the safety rules below. Never download, build or install any
  version of Hyprland, or unpack a cached release for testing. Do not set up
  an isolated Hyprland environment or launch a second instance, even a nested
  or headless copy of the current version.
- **Other versions, including older releases:** Static code review is sufficient.
  Trace the changed plugin code and, if needed, compare it with locally available
  Hyprland source or API declarations for that version. Do not execute anything
  against that version, including probes, mocks or version-specific type checks.
  State why the code should work, or what the available source leaves uncertain.
- **Syntax / type check for the current API:** `lua-language-server --check .`
  uses `.luarc.json` and the installed API stubs at
  `/usr/share/hypr/stubs/hl.meta.lua`.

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
- **Never force a config reload (`hyprctl reload`).** Source changes refresh
  automatically; forcing a reload can disrupt the operator's working session.
- **Read Hyprland's live logs only with explicit operator permission.** This
  includes `hyprctl rollinglog`, instance log files under `/run/user/`, and
  Hyprland entries in the system journal. Stay within the approved scope.
  Without permission, analyse only excerpts supplied by the operator. Do not
  start log followers or captures.

## Layout & entry-point indirection

- `init.lua` (repo root) is a **shim** — it prepends `lua/?.lua` and
  `lua/?/init.lua` to `package.path` and then `dofile`s
  `lua/hyprdeck.lua`. It must not contain logic. Real module code lives
  under `lua/hyprdeck/`.
- The shim uses `dofile` (not `require`) on purpose; `require("hyprdeck")`
  would deadlock against Lua's in-progress sentinel. Don't "simplify" it.
- `lua/hyprdeck/utils.lua` is the **root of the dependency graph** —
  documented as such in its header. It must not `require` any other
  `hyprdeck.*` module; everything else may depend on it.

## Local planning document

- `roadmap.md` is a local working document and must remain untracked. Never
  reference its item IDs from source code or committed documentation; comments
  and docs must describe the actual invariant or rationale directly.

## Load-time side effects (important)

`require("hyprdeck")` is not pure. At first require it:

1. applies config defaults,
2. sets the log level,
3. subscribes production event handlers (`lua/hyprdeck/events.lua`) — **exactly once per Lua state**,
4. lazily subscribes diagnostic handlers (`lua/hyprdeck/diagnostics.lua`)
   only when log level ≥ `trace`, also **exactly once**.

`setup()` is optional, idempotent, and never re-subscribes production
handlers. If you add new event subscriptions, wire them through
`events.subscribe()` (or `diagnostics.subscribe()` if trace-only) — never
call `hl.on` from a module body.

## Coding conventions worth preserving

- 4-space indent, no tabs. Every file opens with a
  `-- hyprdeck.<module> — short description` header followed by a prose
  paragraph explaining the module's role / invariants.
- Public functions carry LuaCATS annotations (`---@param`, `---@return`,
  `---@class`). `HL.Window`, `HL.Workspace`, etc. come from the stub.
- All log output goes through `hyprdeck.log` (`error` / `warning` / `info`
  / `debug` / `trace`). `log.error` also pops a 10-second red Hyprland
  notification, so reserve it for user-actionable misconfiguration.
- Dispatcher constructors in `lua/hyprdeck/dispatchers.lua` must **always
  return a function** (use the module-local `NOOP` on validation failure).
  Returning `nil` crashes `hl.bind`.
- Event handlers touching an `HL.Window` should start with
  `window.is_alive(w)` — reading any field of an expired window emits an
  unavoidable "Tried to access an expired object" warning per access; the
  guard keeps it to one.
- When adding or changing code needed only for compatibility with particular
  Hyprland versions, mark each such site with an adjacent Lua comment:
  `-- COMPAT(Hyprland <version or range>): <API difference>; <when to remove it>.`
  If the code also serves current versions, identify just the legacy behavior
  that can go. When dropping a version, search `rg -nF 'COMPAT(Hyprland ' -g '*.lua'`
  and remove or narrow each workaround no longer needed by supported versions.
- Before editing code, read the comments that explain the affected behavior.
  Preserve explanations that still apply and move them with the code. If only
  part of an explanation is outdated, revise just that part. If a proposed
  change conflicts with a documented requirement, get the operator's approval
  for the behavior change before revising the code or its comment.
- Document new or changed non-obvious logic in a comment next to the code.
  Explain what the block does and why it works this way. For orchestration and
  native side effects, explain why the ordering and guards matter. If a simpler
  alternative looks valid, explain what it would break. A README entry or task
  report does not replace the code comment. Do not compress rationale merely
  to keep comments short.

## Behaviour gotchas an agent will otherwise re-discover

- `hyd.dsp.focus` is a **full drop-in** replacement for `hl.dsp.focus`.
  `hyd.dsp.window.move` is **not** — it handles only `direction` /
  `workspace` / `monitor` and rejects everything else. Don't expand its
  surface without intent; the README documents the contract.
- In `hyd.dsp.focus({ direction = ... })`, `direction` must be the **only**
  key. The constructor logs an error and returns NOOP otherwise.
- `regroup_workspace` adds standalone windows directly through
  `HL.Group:add`, so hidden and visible workspaces use the same path. It picks
  the leftmost group whose exposed local policy is neither locked nor denied.
  Never pass an already-grouped window unless whole-group merging is explicitly
  intended: Hyprland would move every source-group member. `HL.Group:add`
  returns no `ActionResult`, so keep its exception and post-state checks. Lua
  cannot observe global `lockgroups`; an unclassified add rejection must not be
  converted into a singleton that would bypass that lock.
- Multiple existing groups are valid and are never merged automatically. A
  directional move reorders inside a group until it crosses an edge. With a
  same-workspace neighbor, native `into_or_create_group` transfers only that
  member; rejection leaves source membership unchanged, although native target
  resolution may first wrap a standalone target in a singleton. Without a
  neighbor, `group.eject_to_singleton` preserves the explicit split as a focused
  one-member group so later regrouping cannot mistake it for an accidental
  orphan. A locally locked source is always a no-op even when
  `binds.ignore_group_lock` is enabled.
- Workspaces containing a fullscreen window are **frozen**:
  `regroup`/`ensure` early-return via `fullscreen.workspace_is_frozen`.
  This is "Strategy D" — see comments in `fullscreen.lua` and the
  `window.fullscreen` / `window.close` handlers in `events.lua` for the
  cascade-suppression state machine.
- Workspace/monitor moves call `group.detach_for_move`, which uses direct
  `HL.Group:remove`, deliberately bypasses group locks, and emits no native
  `moveoutofgroup` IPC event. It must verify `w.group == nil`; the caller must
  abort on failure because moving a still-grouped member makes Hyprland move the
  entire group through `Group:updateWorkspace`. This is not an atomic guarantee
  against unrelated Lua listeners: resolving a new destination can synchronously
  emit `workspace.created` inside the later move action, after the check. The API
  exposes no combined detach-and-move primitive. Do not add a focus dispatch: the
  following workspace action owns final `follow`/focus/cursor behavior.
- Keep `group.detach_for_move` separate from `group.eject_to_singleton`.
  Directional splitting needs native `out_of_group = direction`, source-lock
  policy, and a durable singleton; direct `Group:remove` exposes no direction.
  `group.focus_removed_window = false` remains required for the clean
  intermediate focus behavior of that directional path.
- Special workspaces (`ws.special == true`) are outside automatic ownership:
  production event reducers, the coordinator, and global regrouping must not
  reconcile groups or repair fullscreen state there. This exclusion does not
  apply to explicit `hyd.dsp.*` invocations; those remain the user's single
  focus/move hotkey surface and must work with special sources and destinations
  according to their normal dispatcher contracts. Native `group.auto_group` is
  also global and may group special-workspace windows independently.
- hyprsplit integration is duck-typed against `package.loaded` and cached;
  reset via `hyprsplit.reset_cache()` (already wired into
  `config.reloaded`). There's no required load order between hyprdeck and
  hyprsplit.

## Distribution

Users install by cloning into `~/.config/hypr/hyprdeck` and calling
`require("hyprdeck")` from `hyprland.lua`. No other distribution channel
exists. Keep the install path documented in README in sync with any
changes to the `init.lua` shim or the `lua/?.lua` directory layout.

## README is the spec — keep it in sync

`README.md` is the user-facing contract. Any change that touches observable
behaviour MUST be checked against the README and updated in the same
change. This includes:

- new public functions, dispatchers, or config keys
- changes to the shape, arguments, or accepted values of an existing
  dispatcher / `setup()` option
- changes to the implicit invariants (e.g. how regrouping decides what to
  touch, fullscreen freezing rules, hyprsplit interop, required Hyprland
  settings like `group.auto_group` / `focus_removed_window`)
- changes to the install path, `package.path` layout, or entry-point shim

If you change behaviour and leave README unchanged, the README is now
wrong — that's a regression, not a separate task. Pure refactors,
internal helpers, log-line tweaks, and comments do not need a README
update.

## Changelog and releases

- For a user-visible change, update `Unreleased` in `CHANGELOG.md` in the same
  change. Describe the effect on users and any migration steps. Leave purely
  internal changes in Git history.
- Version hyprdeck independently of Hyprland. During `0.x`, increment the patch
  for compatible fixes. For a new feature or a breaking change, increment the
  minor and reset the patch to zero. Keep the breaking-commit markings below;
  `1.0.0` requires an explicit decision to stabilize the public contract.
- At release time, move the notes under `## X.Y.Z - YYYY-MM-DD`, using the
  release date. Keep `Unreleased` at the top and the newest release below it.
  Place an annotated `vX.Y.Z` Git tag on the commit containing that dated entry.
  Never move a published tag; issue a new version for a correction.
- Preparing notes does not authorize a commit, tag, push, or publication.

## Commit messages — Conventional Commits

Use [Conventional Commits](https://www.conventionalcommits.org/) for
every commit. Format:

```
<type>(<scope>)?: <imperative summary>

<optional body explaining WHY, wrapped at ~72 cols>

<optional footer(s): BREAKING CHANGE: ..., Refs: #N>
```

Conventions used in this repo:

- **Types**: `feat`, `fix`, `docs`, `refactor`, `perf`, `style`, `chore`,
  `revert`. There are no tests or CI, so `test` / `build` / `ci` are
  effectively unused.
- **Scope** (optional but encouraged) is the module name without the
  `hyprdeck.` prefix: `config`, `events`, `diagnostics`, `dispatchers`,
  `regroup`, `group`, `window`, `workspace`, `fullscreen`, `hyprsplit`,
  `log`, `utils`. Use `readme` for documentation-only commits, and omit
  the scope when a change spans most of the repo.
- **Summary**: imperative mood ("add", not "added"/"adds"), lowercase
  start, no trailing period, ≤ 72 characters.
- **Breaking changes**: append `!` after the type/scope (`feat(dsp)!:`)
  AND add a `BREAKING CHANGE: <what broke and how to migrate>` footer.
  Any change to the public API surface documented in README is a breaking
  change.
- **Body**: explain the *why* and any non-obvious consequence. Skip it
  for trivial commits where the summary is self-evident.

Examples:

```
feat(dispatchers): add follow option to window.move workspace mode
fix(regroup): skip merge phase on hidden workspaces
docs(readme): document group.focus_removed_window requirement
refactor(events): split fullscreen cascade handling into its own module
```
