# Bundled default plugins

## Goal

Move higher-level UI features out of core boot and into plugins that ship with Hollow, load by default, and can be configured, disabled, or replaced.
The first two are the Activity Center and the Workspace Switcher.
Existing `init.lua` configs keep working, and Hollow boots cleanly with any bundled plugin disabled.

## Findings

Neither feature can move as-is: each is a core data model with UI layered on top, and generic code reaches back into the UI.

- **Activity Center:** the `hollow.activity` store is called by name from Zig (reload export/restore, `get_activities`, sound playback), from `ui.notify`, and from `program_status` badges.
  The store stays in core; only the modal, bell button, actions, and keymaps can move.
- **Workspace Switcher:** about 3,100 lines across nine modules.
  `workspace/hosts.lua` writes `state.ui.workspace_switcher` and calls `ui.workspace.compat.warn_invalid`.
  `session_restore` assumes the switcher's "not connected" rows exist.
  The Activity Center reads `workspace_color_fn` from the switcher config.
- **Embedding:** every file under `src/lua/hollow/` is embedded by `build.zig`, so bundled code works offline without registration.
- **Boot order:** `core.lua`, then `conf/init.lua`, then the user override config, then `hollow.keymap.apply_defaults()` (`src/app.zig` `tryInitLua`).
- **Reload:** `reloadConfig` tears down and recreates the Lua runtime, so plugins are set up again on every reload.
- **Actions:** `hollow.action.register(name, { keys = ... })` is already public, so plugins can register actions under their existing names.

Order of work: loader, public seams, Activity Center, Workspace Switcher.

## Phase 0: bundled plugin loader

### Location

Bundled plugins live in a top-level `plugins/<id>/` directory with the same layout as external plugins (`lua/<module>/init.lua`, optional `hollow_plugin/`).
`build.zig` embeds them alongside `src/lua/hollow/`.
Dev builds load them from disk, like `src/lua/`.
Matching the external layout keeps bundled plugins honest about the public API and lets either one graduate to its own repository later.

### Configuration

`hollow.plugins.setup` gains a `bundled` table keyed by plugin ID:

```lua
hollow.plugins.setup({
  bundled = {
    activity_center = { enabled = false },
    workspace_switcher = { opts = { cache_ttl_ms = 5000 } },
  },
  plugins = { "user/repo", "~/code/my-plugin" },
})
```

- Omitted bundled plugins are enabled with default options.
- Legacy calls with only `plugins` keep their current behavior.
- Existing config entry points (such as `hollow.ui.workspace.configure`) keep working through compatibility shims.

### Activation

- Replace the `apply_defaults()` call in `tryInitLua` with `hollow.plugins._finalize()`.
- `_finalize()` activates enabled bundled plugins, then applies default keymaps.
- Bundled plugins register keys as defaults, so user keymaps still win.
- One plugin failing logs the error, records its status, and does not stop the others.

### Introspection and sync

- `hollow.plugins.list()` returns `{ id, source, enabled, status, error? }` per plugin.
- `source` is `"bundled"`, `"git"`, or `"local"`.
- `status` is `"loaded"`, `"disabled"`, `"error"`, or `"missing"`.
- `hollow.plugins.sync()` skips bundled plugins.

### Replacement

Users disable a bundled plugin and load their own.
The replacement registers the same action names (`activity_center`, `workspace_switcher`, and so on), so CLI calls and keymaps keep working.

## Phase 1: public seams

Both features need these before they can move:

1. A public clock and defer (`hollow.time.now_ms()`, `hollow.defer()`), replacing `host_api` access through `hollow.state`.
2. A top-bar slot API so plugins can contribute buttons and menus.
   The bell is hard-wired in `bars/topbar.lua`, and the workspace context menu calls `ui.workspace.*` directly.
3. A core `hollow.ui.workspace_color(name)`, so the Activity Center stops reading switcher config.
4. A small public UI kit, `hollow.ui.kit` (see below).
5. Documented `ui.select` grouping, live layout, and row actions.
6. Typed `activity:changed`, `activity:dismissed`, and `workspace:items_changed` in `HollowEventPayloadMap`.

### UI kit

Plugins can already use `hollow.ui.components`, `hollow.ui.style`, `hollow.ui.resolve_theme`, `hollow.ui.select`, `hollow.ui.modal`, and the behavior helpers.
`hollow.ui.kit` exposes the private helpers both features still depend on, typed and documented, marked pre-1.0 and subject to change:

| Kit entry | Replaces |
| --- | --- |
| `kit.theme()`, `kit.overlay_chrome()`, `kit.bar_palette()` | `shared.widget_theme`, `shared.theme_overlay_chrome`, `shared.bar_palette`, `shared.palette` |
| `kit.workspace_color(name)` | `shared.workspace_colors`, switcher `workspace_color_fn` |
| `kit.icons` | `hollow.ui.icons` |
| `kit.cell_size()` | `components.props.cell_w` / `cell_h` |
| `kit.stylesheet()` | `style.sheet.define` / `merge`, `recipes.common`, `recipes.list_row.slots` |
| `kit.hover()`, `kit.highlight()` | `shared.apply_hover`, `shared.highlight_inline_nodes` |
| `kit.match()` | `shared.select_item_matches`, `recipes.select.match` |
| `kit.printable_char(key)` | `shared.printable_char_for_key` |
| `kit.tooltip()` | `topbar.with_tooltip` |

Kit entries are mostly re-exports with clearer names; the rest of `ui.shared` and `ui.recipes` stays private.
Full stabilization moves to the v1.0 Lua API work.

A regression test fails if any file under `plugins/` requires `hollow.state`, `hollow.ui.shared`, `hollow.ui.recipes.*`, `hollow.ui.style.*`, `hollow.ui.widgets.*`, or another internal module.

## Phase 2: Activity Center plugin

### Stays in core

- `hollow.activity` store, rules, and sound policy.
- `_export` and `_restore` for config reload.
- `get_activities` command API and CLI.
- The toast bridge with `ui.notify`.
- `_shell_task`, promoted to a public `hollow.activity.classify()`.

### Moves to `plugins/activity_center`

- `ui/widgets/activity.lua`, `ui/recipes/activity.lua`, and `ui/widgets/attention.lua` (bell button).
- The `activity_center` and `notification_history` actions and their three default keymaps.
- `ui.activity` REPL signatures.
- UI tests and snapshot fixtures.

### Disabled Activity Center

Toasts, `hollow-cli get activities`, sounds, and badges keep working.
There is no bell button and no modal.

## Phase 3: Workspace Switcher plugin

### 3a. Core refactor, no behavior change

- `workspace/hosts.lua` emits an event instead of writing `state.ui.workspace_switcher`.
- The descriptor validator moves from `ui/workspace/compat.lua` into `hollow.workspace`.
- Public APIs replace `session_restore.remote_entries`, `forget`, and `clear_notice`.
- A public persist-domain query replaces `hollow.host.pty.session_kind`.
- `workspace/project.lua` and `ui/workspace/git.lua` stay in core.

### 3b. Move to `plugins/workspace_switcher`

- `ui/widgets/workspace.lua`, `ui/recipes/workspace.lua`, and `ui/workspace/actions.lua`.
- `ui/workspace/source.lua`, `projects.lua`, and `sessions.lua` (discovery and row building).
- The `workspace_switcher`, `create_workspace`, `rename_workspace`, and `close_workspace` actions and the `<C-S-p>` keymap.

### Compatibility

`hollow.ui.workspace.*` stays as a thin shim that forwards to the plugin, because configs copied from `conf/init.lua` call `topbar_button`.
When the plugin is disabled, the shim warns once and returns nothing.

### Disabled switcher fallback

Core registers a fallback `workspace_switcher` action that opens `hollow.ui.select` over open workspaces and switches to the chosen one.
The plugin overrides it when enabled.
`create_workspace`, `rename_workspace`, and `close_workspace` stay available through the same fallback path.

Discovery (`source.lua`, `projects.lua`, `sessions.lua`) moves with the plugin for now.
It can be promoted to a core API later if another plugin, such as git worktree workspaces, needs it.

## Testing

- One boot regression per bundled plugin with that plugin disabled: no load errors, other actions and keymaps still work.
- `hollow.plugins.list()` statuses, option overrides, and legacy `setup` calls.
- `test_embedded_modules` covers the new embed path.
- Plugin tests live with each plugin and run under `zig build test-lua`.
- Existing Activity Center and Workspace Switcher suites pass unchanged after each move.

## Documentation

- A "Bundled plugins" section in `docs/plugins.md`.
- `docs/reference/lua/plugins.md` covers `bundled`, `list()`, and statuses.
- `types/hollow.lua` ships with each API change.
- `docs/roadmap.md` links this plan.

## Decisions

1. **Location:** top-level `plugins/<id>/`, embedded by `build.zig`.
2. **Disabled switcher:** `workspace_switcher` falls back to `hollow.ui.select` over open workspaces.
3. **Discovery:** moves with the switcher plugin for now.
4. **UI kit scope:** a small public `hollow.ui.kit` covering only what the bundled plugins need; full stabilization waits for v1.0.
