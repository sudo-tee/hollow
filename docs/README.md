# Documentation

The is the main entry point for Hollow's documentation.

| Section                          | What lives there                 | Start with                                     |
| -------------------------------- | -------------------------------- | ---------------------------------------------- |
| [Overview](getting-started.md)   | Install, first run, mental model | [Getting started](getting-started.md)          |
| [Roadmap](roadmap.md)            | Now, Next, and Later priorities  | [Roadmap](roadmap.md)                          |
| [Guides](#guides)                | Concept-focused how-tos          | [Configuration](configuration.md)              |
| [Platforms](#platforms)          | Per-OS notes and troubleshooting | [Windows + WSL](platforms/windows.md)          |
| [Reference](#reference)          | API and command surface          | [Lua API](reference/lua/README.md)             |
| [Examples](./examples/README.md) | Runnable recipes and snippets    | [Config snippets](examples/config-snippets.md) |

## Guides

- [Getting started](getting-started.md) — install, first run, mental model
- [Configuration](configuration.md) — config model, defaults, overrides
- [Window size and position](window-placement.md) — restore Windows window placement on reopen
- [Taskbar badges and sounds](taskbar-status.md) — Windows status cues
- [Keybindings](keybindings.md) — default keymaps, modal bindings, the leader key
- [Panes, tabs, workspaces](panes-tabs-workspaces.md) — the three layout primitives
- [Pane controls](pane-controls.md) — split, float, zoom, and close from the mouse
- [Drag panes and tabs](pane-drag-and-drop.md) — preview splits and swaps, move panes between tabs, and reorder tabs
- [Context menus](context-menus.md) — pane, tab, workspace, and domain menus
- [Workspace picker](workspace-picker.md) — domain categories, SSH project/session loading, and creation actions
- [Persistent sessions](persistent-sessions-guide.md) — experimental host-owned terminals and explicit reattachment
- [Program resume](program-resume.md) — restart trusted programs after a persistent session loses its owner
- [Agent integrations](agent-integrations.md) — let coding agents drive Hollow and resume Claude Code conversations
- [Session diagnostics](session-diagnostics.md) — ownership tracing
- [Themes](themes.md) — built-in themes, custom themes, palette overrides
- [Background](background.md) — transparency, shaders and Powerline separators
- [Custom shaders](custom-shaders.md) — shader validation, cursor trails and effects
- [Custom UI](custom-ui.md) — bars, sidebars, overlays, and Lua panes
- [Translucent overlay panels](custom-ui.md#translucent-overlay-panels)
- [Lua REPL](lua-repl.md) — run Lua interactively in the live Hollow environment
- [Command line](command-line.md) — run one Hollow action or Lua chunk and return to work
- [Copy mode](copy-mode.md) — vim-like scrollback navigation and search
- [Find](find.md) — live literal terminal search without entering copy mode
- [Plugins](plugins.md) — installing, authoring, and updating plugins
- [Shell integration](shell-integration.md) — what HTP does and how to enable it
- [HTP protocol](htp-protocol.md) — wire-level protocol reference
- [Shell integration recipes](shell-integration-recipes.md) — bash, zsh, fish, PowerShell helpers
- [Development](development.md) — build from source, project layout, running tests
- [Renderer benchmark history](renderer-bench-history.md) — record snapshots and compare regressions
- [Packaging](packaging.md) — release artifacts, runtime layout, Linux agents and Zig CLI
- [Troubleshooting](troubleshooting.md) — common failure modes and fixes
- [FAQ](faq.md) — short, opinionated answers to recurring questions

## Platforms

Per-OS notes for the targets Hollow actually supports or works on today.

- [Platform matrix](platforms/README.md)
- [Windows](platforms/windows.md)
- [WSL](platforms/wsl.md)
- [Linux](platforms/linux.md)
- [macOS](platforms/macos.md)

## Reference

- [Reference index](reference/README.md)
- **Lua API** — split per namespace under [`reference/lua/`](reference/lua/README.md)
  - [Overview and conventions](reference/lua/overview.md)
  - [`hollow.config`](reference/lua/config.md)
  - [`hollow.term`](reference/lua/term.md)
  - [`hollow.resume`](reference/lua/resume.md)
  - [`hollow.events`](reference/lua/events.md)
  - [`hollow.keymap`](reference/lua/keymap.md)
  - [`hollow.ui`](reference/lua/ui.md)
  - [`hollow.ui.workspace`](reference/lua/workspace.md)
  - [`hollow.theme`](reference/lua/theme.md)
  - [`hollow.htp`](reference/lua/htp.md)
  - [`hollow.fonts`](reference/lua/fonts.md)
  - [`hollow.json`](reference/lua/json.md)
  - [`hollow.workspace`](reference/lua/workspace-api.md)
  - [`hollow.async`](reference/lua/async.md)
  - [`hollow.process`](reference/lua/process.md)
  - [`hollow.fs`](reference/lua/fs.md)
  - [`hollow.plugins`](reference/lua/plugins.md)
  - [`hollow.util`](reference/lua/util.md)
  - [`hollow.platform`](reference/lua/platform.md)
- **CLI**
  - [CLI index](reference/cli/README.md)
  - [Native `hollow cli …`](reference/cli/native.md)
  - [Standalone Zig `hollow-cli`](reference/cli/standalone.md)
  - [Legacy Python client](reference/cli/hollow-cli.md)
- [Built-in keymap actions](reference/actions.md)

## Examples

Runnable recipes and small, complete snippets.

- [Config snippets](examples/config-snippets.md)
- [UI recipes](examples/ui-recipes.md)
- [Plugin authoring](examples/plugin-authoring.md)
