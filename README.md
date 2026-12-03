# Hollow

<div align="center">

![Zig](https://img.shields.io/badge/Zig-%23F7A41D.svg?&style=for-the-badge&logo=zig&logoColor=black)
[![GitHub stars](https://img.shields.io/github/stars/sudo-tee/hollow?style=for-the-badge)](https://github.com/sudo-tee/hollow/stargazers)
![Last Commit](https://img.shields.io/github/last-commit/sudo-tee/hollow?style=for-the-badge)
[![License: MIT](https://img.shields.io/badge/License-MIT-blue.svg?style=for-the-badge)](LICENSE)

<a href="https://www.buymeacoffee.com/sudo.tee"><img src="https://www.buymeacoffee.com/assets/img/custom_images/orange_img.png" alt="Buy Me A Coffee" height="20px"></a>

</div>

<div align="center">
    <img src="assets/banner.png" alt="Hollow logo" width="200"/>
</div>

<div align="center">
    <img src="assets/hollow.png" alt="Hollow split panes and workspace UI" width="400"/>
    <img src="assets/hollow2.png" alt="Hollow overlays and customization" width="400"/>
</div>

## What Hollow Is

**Hollow** is a GPU-accelerated terminal emulator and multiplexer written in
**Zig**, powered by **Ghostty's VT core** and an embedded **LuaJIT** runtime.

Think WezTerm's Lua-as-config philosophy meets Neovim's extensibility — with a
native Clay UI layer for custom panes, docks, and overlays, a bundled Linux
agent for first-class Windows + WSL/SSH/container workflows, and a built-in
automation CLI.

If you are new to the repo, start with [Getting started](docs/getting-started.md)
or browse the [documentation index](docs/README.md).

## Why Hollow?

- **Windows + WSL without ConPTY compromises:** Hollow auto-discovers every
  installed WSL distro (`UbuntuWSL`, `DebianWSL`, etc.) and deploys a bundled
  static Linux `hollow-agent` for native PTY fidelity across WSL, SSH, Docker,
  and Podman panes (falling back to ConPTY automatically if needed).
- **Real programmable UI, not just config flags:** Write hot-reloadable Lua
  configs and git-based plugins that register custom keymaps, HTP channels,
  overlays, edge docks, and natively rendered Lua panes alongside your shells.
- **Multiplexing and session persistence built in:** Workspaces, tabs, tiled
  splits, floating panes, maximized panes, hidden panes, workspace/global edge
  docks, and experimental host-owned persistent sessions with Linux/WSL
  in-place `memfd` upgrade handoffs.
- **Scriptable from outside or inside any pane:** Drive Hollow with the native
  `hollow cli` / standalone `hollow-cli` self-describing command API, scoped
  NDJSON event streams, completion waits, and the Activity Center for live
  tasks, bells, and notifications.

## Platform Status

| Platform | Status | Notes |
| --- | --- | --- |
| **Windows 10/11 (x86_64)** | Primary | Full GUI, native CLI, auto-deployed Linux agent |
| **WSL (Ubuntu, Debian, etc.)** | First-class domain | Auto-detected distros via bundled `hollow-agent` |
| **Linux (X11 / XWayland)** | Basic | Native build & release artifacts; Wayland planned |
| **macOS** | Planned | Not yet built; see [macOS notes](docs/platforms/macos.md) |

See the full [Platform matrix](docs/platforms/README.md) for details.

## Quick Start

### 1. Install

Download the latest release from
[GitHub Releases](https://github.com/sudo-tee/hollow/releases) and extract it
keeping the `agents/` directory next to `hollow.exe`.
Hollow deploys `hollow-agent` into WSL distros automatically — nothing needs to
be installed inside WSL.

> Linux builds require an X11 session or XWayland; see
> [Linux](docs/platforms/linux.md).

### 2. Explore on first launch

Hollow ships with a sensible default layout and a discoverable leader key
(`<C-Space>`, 5s per-step idle timeout — pause 200 ms after pressing it to see
available bindings):

| Shortcut | Action |
| --- | --- |
| `<C-Space>` (pause) | Discoverable leader key preview |
| `<C-S-p>` | Domain-grouped workspace switcher |
| `<C-\>` / `<C-S-\>` | Split pane vertically / horizontally |
| `<C-S-t>` / `<C-S-w>` | New tab / close pane |
| `<C-S-f>` / `<C-S-m>` | Toggle floating / maximized pane |
| `<leader>a` or `<C-S-.>` | Open Activity Center (inbox, history, running tasks) |
| `<leader>n` | Open mux navigator (tree of workspaces, tabs, panes) |
| `<leader>p` / `<leader>c` | Command palette / command line |
| `<leader>l` | Interactive Lua REPL |
| `<leader>q` / `<leader>f` | Quick select links & paths / live find |
| `<C-S-X>` | Vim-style copy mode |
| `<leader>uu` | Hot-reload `init.lua` without restarting |

See [`conf/init.lua`](conf/init.lua) and [Keybindings](docs/keybindings.md) for
the complete default keymap.

### 3. Customize your `init.lua`

Create your personal override file (it layers on top of `conf/init.lua` — never
copy the whole base file):

- **Windows:** `%APPDATA%\hollow\init.lua`
- **Linux / other:** `~/.config/hollow/init.lua` (respects `$XDG_CONFIG_HOME`)

Agent-backed Bash, Zsh, and Fish panes receive shell integration automatically,
and the Windows PowerShell launcher auto-sources its hook.
For custom shells or manual setup, see
[Shell integration](docs/shell-integration.md).

## Examples

### Minimal `init.lua`

Configure theme, fonts, an opt-in persistent WSL domain, and Activity Center
task classification rules:

```lua
local hollow = require("hollow")

hollow.config.set({
  theme = "kanagawa-wave", -- catppuccin-mocha, tokyonight, dracula, gruvbox-dark, ...
  default_domain = "UbuntuWSL",
  fonts = {
    family = hollow.fonts.pick({ "JetBrains Mono", "Cascadia Mono", "Consolas" }),
    size = 14,
  },
  domains = {
    ubuntu_persist = {
      persist = true, -- experimental host-owned persistent workspace
      host = { type = "wsl", distro = "Ubuntu" },
    },
  },
})

-- Promote long-running builds/tests into Activity Center Tasks
hollow.activity.setup({
  tasks = { "^zig build", "^cargo ", "^pnpm test", "^pytest" },
  ignore = { "^ls%s*", "^git status" },
})
```

### Custom keymaps and leader groups

```lua
hollow.keymap.group("<leader>w", "Window")

hollow.keymap.set("<leader>r", function()
  local tab = hollow.term.current_tab()
  if not tab then
    return
  end

  hollow.ui.input.open({
    prompt = "Rename tab",
    default = tab.title,
    on_confirm = function(title)
      hollow.term.set_title(title, tab.id)
    end,
  })
end, { desc = "rename tab" })
```

### Installing plugins

Hollow includes a git-based plugin loader modeled after lazy.nvim.
Drop plugins into `hollow.plugins.setup` and update them with
`hollow.plugins.sync()`:

```lua
hollow.plugins.setup({
  plugins = {
    -- GitHub shorthand, full git URL, or local directory
    "user/my-hollow-plugin",
    { "~/code/hollow-spirit", opts = { greeting = "hello" } },
  },
})
```

See [Plugins](docs/plugins.md) and [`examples/plugins/`](examples/plugins) for
authoring custom panes, overlays, and Neovim `smart-splits` integration.

### Driving Hollow from scripts and agents

Use `hollow cli` (or standalone `hollow-cli`) to inspect state, split panes,
subscribe to events, or query running tasks:

```bash
hollow cli get current-pane --pretty
hollow cli workspace new --cwd /repo --name repo
hollow cli pane split vertical --cmd "zig build test"
hollow cli get activities --view running --pretty
hollow cli api list
```

See [Native CLI](docs/reference/cli/native.md) and
[External events and waits](docs/reference/cli/events.md) for the full command
surface.

## Features

- **Core engine:** Zig + `libghostty-vt` + Sokol GPU renderer with FreeType and
  HarfBuzz shaping, ligatures, Nerd Fonts, emoji, custom GLSL shaders,
  background images, cell opacity, and basic Kitty graphics and Sixel support
- **Layout & multiplexing:** Workspaces, tabs, split panes, floating panes,
  maximized panes, hidden panes, workspace/global edge docks, drag-and-drop
  pane splitting/swapping, and tab reordering
- **Remote & guest domains:** Auto-populated `*WSL` domains on Windows plus
  `hollow-agent` support for WSL, SSH, Docker, and Podman panes and workspace
  discovery
- **Persistent sessions (experimental):** Host-owned panes and scrollback that
  survive GUI disconnects across Windows, Linux, WSL, and SSH, with takeover
  prompts and Linux/WSL in-place `memfd` upgrade handoffs
- **Navigation & search:** Domain-grouped workspace picker with git branches,
  mux navigator, vim-style copy mode, live find, quick select for URLs/paths/IPs,
  context menus, and command palette
- **Activity & safety:** Activity Center (Inbox, History, live tasks,
  configurable rules), severity-colored bells and toasts, and mode-aware paste
  protection with a confirmation prompt (configurable via `paste_protection`)
- **Extensibility:** Full LuaJIT API (`hollow.config`, `hollow.term`,
  `hollow.events`, `hollow.keymap`, `hollow.ui`, `hollow.htp`, `hollow.host`,
  `hollow.shape`, `hollow.plugins`), interactive Lua REPL, and LuaLS typings
  ([`types/hollow.lua`](types/hollow.lua))

## Build from Source

**Zig version:** `0.17.0` only.
If you use `asdf` or `mise`, run `asdf install` or `mise install` from the repo
root — `.tool-versions` is already pinned.

```bash
make setup                # fetch and patch dependencies
make dev                  # incremental Windows cross-build from WSL + run
make run                  # native non-Windows build + run
```

Run `make help` for build, test, and benchmark commands.
Pass options with `ARGS`, for example `make dev ARGS="--build-only"` or
`make bench scroll ARGS="100"`.
Lua-only edits under `src/lua/` load from disk without rebuilding.

Full build and testing instructions live in [Development](docs/development.md).

## Documentation

The full guide set lives in [`docs/`](docs/README.md):

| Section | Start here |
| --- | --- |
| **Guides** | [Getting started](docs/getting-started.md), [Configuration](docs/configuration.md), [Keybindings](docs/keybindings.md), [Panes/tabs/workspaces](docs/panes-tabs-workspaces.md), [Persistent sessions](docs/persistent-sessions-guide.md) |
| **Platforms** | [Platform matrix](docs/platforms/README.md), [Windows](docs/platforms/windows.md), [WSL](docs/platforms/wsl.md), [Linux](docs/platforms/linux.md), [macOS](docs/platforms/macos.md) |
| **Reference** | [Lua API](docs/reference/lua/README.md), [CLI](docs/reference/cli/native.md), [Keymap actions](docs/reference/actions.md) |
| **Examples** | [Config snippets](docs/examples/config-snippets.md), [UI recipes](docs/examples/ui-recipes.md), [Plugin authoring](docs/examples/plugin-authoring.md) |
| **Roadmap** | [Roadmap](docs/roadmap.md) |

Companion files: [`conf/init.lua`](conf/init.lua) (default config),
[`types/hollow.lua`](types/hollow.lua) (LuaLS typings).

## Roadmap

Hollow is actively developed and the Lua API surface is still evolving toward a
`v1.0` stability milestone.
Current priorities (see [`docs/roadmap.md`](docs/roadmap.md) for exit criteria
and details):

- **Now:** Refine UI and desktop polish (GUI fonts, context menus, app badges,
  bell/activity sounds); extract Workspace Switcher and Activity Center into
  configurable, overridable bundled default plugins; publish standalone
  first-party plugins and a plugin template repository on GitHub; polish
  onboarding and demos.
- **Next:** Graduate persistent sessions from experimental to default-on for
  local and WSL domains (safe fallback on restrictive Windows launchers, WSL
  keepalive qualification, live repaint throughput parity, and `--ephemeral`
  opt-out); add `winget` / `scoop` packaging.
- **Later:** `v1.0` Lua API stability contract and plugin version pinning,
  Kitty graphics & Sixel polish, native Linux Wayland support, and a macOS
  (Metal) port.

## License

MIT — see [`LICENSE`](LICENSE).
