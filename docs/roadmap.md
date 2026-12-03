# Roadmap

This document tracks where Hollow is today and what is prioritized next.
Hollow is developed in the open without artificial release dates; work is grouped by priority into **Now**, **Next**, and **Later**, with concrete exit criteria for major milestones.

Code and guides in [`docs/`](README.md) describe what ships today.
This page describes what is planned.

## Shipped foundation

Hollow already ships a native GPU terminal multiplexer built in Zig with Ghostty's VT core and an embedded LuaJIT runtime:

- **Terminal core:** `libghostty-vt` emulation, Sokol GPU rendering, FreeType/HarfBuzz shaping, ligatures, emoji, Nerd Fonts, custom shaders, background images, and basic Kitty graphics and Sixel support.
- **Multiplexer:** Workspaces, tabs, tiled splits, floating panes, maximized panes, hidden panes, workspace/global edge docks, pane drag-and-drop, and tab reordering.
- **Windows + WSL first:** Auto-detected WSL distro domains and a bundled static Linux `hollow-agent` that runs WSL, SSH, Docker, and Podman panes without ConPTY (with automatic ConPTY fallback for WSL).
- **Programmable Lua + native UI:** Hot-reloadable `init.lua`, Clay-rendered native UI panes/overlays/bars/docks, typed actions with `hollow.shape`, git-based plugin loader, Lua REPL, and LuaLS typings (`types/hollow.lua`).
- **Automation and observability:** Native `hollow cli` and standalone `hollow-cli` with a self-describing command API, HTP channels, scoped NDJSON event subscriptions, completion waits, background jobs, shell integration, and the Activity Center.
- **Persistent sessions (experimental):** Per-host session owners across Windows, Linux, WSL, and SSH, snapshot-and-stream reattachment, takeover/reclaim UX, layout persistence, and Linux/WSL in-place `memfd` upgrade handoffs.

## Now

Current focus areas aimed at refining everyday UX, strengthening Hollow's extension model, and improving first-run onboarding.

### 1. UI and desktop polish

Refine everyday visual and interaction details across Hollow's native chrome:

- Support dedicated GUI fonts separate from the terminal monospace font.
- Expand context menus (tab and workspace right-click menus, plus hover-to-open submenus).
- Add OS app/taskbar badges and optional audio cues for bells and Activity Center events.

### 2. Bundled default plugins

Move higher-level UI features out of core boot and into bundled default plugins that users can configure, disable, or replace:

- Extend `hollow.plugins` with a first-class bundled plugin source, per-plugin `enabled` toggles, option overrides, and `hollow.plugins.list()`.
- Decouple **Activity Center** onto public events and hooks, then move it to a bundled default plugin.
- Decouple **Workspace Switcher** (domain-grouped picker, git branch display, project/session sources, top-bar button helper) from core state and move it to a bundled default plugin.
- Preserve backward compatibility for existing `init.lua` configs while ensuring Hollow boots cleanly with any bundled plugin disabled.

### 3. First-party plugins and authoring template

Publish standalone plugin repositories on GitHub that solve daily workflows and serve as canonical examples:

- **Plugin template repository:** Ready-to-use GitHub template with LuaLS typings wiring, Busted test harness, and CI.
- **Neovim integration:** Graduate `examples/plugins/smart-splits` into a standalone repository.
- **Coding-agent monitor:** Curated Activity Center rules, live status indicators, and quick-jump navigation for coding agents (Claude Code, OpenCode, Codex, and similar CLIs).
- **Git worktree workspaces:** Create, switch, and clean up git worktrees as Hollow workspaces across local, WSL, and SSH hosts.

### 4. Onboarding and documentation polish

- Keep `README.md` focused on a fast first-run path with runnable configuration, plugin, and CLI examples.
- Add updated visual demonstrations of tiling, edge docks, Activity Center, and Lua-driven UI.

## Next

The next major product milestone is **Persistent by Default**.

### 5. Graduate persistent sessions from experimental to default

Make persistent workspaces the default experience for local (`pwsh`, `powershell`, `cmd`, `unix`) and WSL domains while keeping SSH and container domains explicit opt-in.

Exit criteria before flipping the default:

- **Safe degradation on Windows:** Handle restrictive launchers that block detached job-object breakaway cleanly for implicit default persistence (graceful fallback with a clear notice), while keeping explicit `persist = true` fail-visible.
- **WSL lifecycle qualification:** Verify Windows-owner WSL keepalives prevent premature idle distro shutdown in real spare-distro tests.
- **Capacity and scrollback parity:** Review and tune Windows owner pane/session/scrollback limits for everyday multi-workspace use.
- **Live WSL repaint throughput:** Finish diagnosing the remaining live Windows-to-WSL persistent-session repaint gap with `HOLLOW_SESSION_PERF=1` and close any transport or dispatch bottleneck.
- **Clean escape hatches:** Support per-domain `persist = false`, a global default toggle, and a `--ephemeral` / `--no-persist` CLI flag for disposable windows.
- **Upgrade reliability:** End-to-end verification of `handoff` (Linux/WSL) and `retire_empty` (Windows) across packaged releases.

### 6. Distribution and setup convenience

- Package-manager installs for Windows (`winget` and `scoop`).
- Streamlined setup helpers for shell integration and editor LuaLS typings.

## Later

Longer-term investments once the bundled plugin model and default-on persistence are solid.

### 7. `v1.0` Lua API stability and plugin ecosystem

- Stabilize the public `hollow.*` namespace contract and document breaking-change policies.
- Add plugin version pinning (tags/branches/commits) and dependency declarations.
- Maintain a curated directory of community plugins.

### 8. Terminal protocol and rendering completeness

- Expand Kitty graphics and Sixel support beyond basic rendering.
- Continue tightening IME, complex script, and high-throughput rendering performance.
- Evaluate moving additional optional UI features (such as copy mode, mux navigator, or Lua REPL) into bundled plugins where it improves modularity.

### 9. Broader platform support

See the [Platform matrix](platforms/README.md) for current build status.

- **Linux:** Native Wayland backend (currently X11/GLX and XWayland) and broader compositor validation.
- **macOS:** Metal renderer backend via Sokol, POSIX PTY and clipboard/font/hyperlink integration, and packaged releases.

## Feedback

Feature requests, bug reports, and platform reports are welcome on [GitHub Issues](https://github.com/sudo-tee/hollow/issues).
