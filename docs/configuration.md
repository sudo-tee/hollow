# Configuration

Hollow is configured in Lua.
The runtime loads a base config, then an override config on top, then
calls any `hollow.plugins.setup(...)` declarations.
You normally only need a small personal `init.lua` that overrides what you
care about.

This page describes the model and the most common knobs.
For per-key exhaustive reference, see
[`hollow.config`](reference/lua/config.md) and [Themes](themes.md).

## Config layers

Hollow resolves two files in this order:

1. **Base config** — `conf/init.lua` next to the executable, if present;
   otherwise the project copy at `./conf/init.lua`; otherwise the embedded
   fallback compiled into the binary.
2. **Override config** — `--config path` if passed or '$HOLLOW_CONFIG_PATH' env variable; otherwise the default
   personal location:
   - Windows: `%APPDATA%\hollow\init.lua`
   - Non-Windows: `$XDG_CONFIG_HOME/hollow/init.lua` or
     `$HOME/.config/hollow/init.lua`

The base is loaded first; the override merges on top with the same semantics
as `hollow.config.set(opts)`. Last writer wins for scalars; tables merge
key by key.

That is the key rule: do not copy the whole shipped config into your
personal config. Start with a few lines and override only what you change.

## Minimal override

```lua
local hollow = require("hollow")

hollow.config.set({
  fonts = { size = 16, family = "Cascadia Mono" },
  scrollback = 128_000_000,
})
```

Reload at runtime with `<leader>uu` (binds `hollow.config.reload()`).

## Common knobs

### Window

Hollow hides the OS title bar by default and shows Minimize, Maximize/Restore, and Close in its top bar.
To restore the OS title bar and hide Hollow's window buttons:

```lua
hollow.config.set({
  window_title = "hollow",
  window_width = 1600,
  window_height = 1000,
  window_titlebar_show = true,
  padding = 5,
})

hollow.ui.topbar.configure({ minimize = false, maximize = false, close = false })
```

### Fonts

```lua
hollow.config.set({
  fonts = {
    family = "Cascadia Mono",
    size = 14,
    line_height = 0.95,
    smoothing = "grayscale",   -- or "subpixel"
    hinting = "light",        -- or "none", "normal"
    ligatures = true,
    embolden = 0.33,          -- global default
    italic_embolden = 0.5,
    fallbacks = { "Segoe UI Symbol", "Noto Sans Symbols 2" },
  },
})
```

Per-face embolden values override the global `embolden` for one face only:
`regular_embolden`, `bold_embolden`, `italic_embolden`, `bold_italic_embolden`.

#### Dedicated UI font

UI chrome (bars, sidebars, menus, overlays, tooltips, and dock headers) inherits the terminal font by default.
Set `fonts.ui` to use a separate (including proportional) font for UI text while keeping terminal panes, the Lua REPL, and the command line monospaced.

```lua
-- Family shorthand (tracks fonts.size across terminal zoom):
hollow.config.set({
  fonts = {
    ui = "Segoe UI",
  },
})

-- Full table (explicit size stays fixed when zooming the terminal):
hollow.config.set({
  fonts = {
    ui = {
      family = "Inter",
      size = 13,
      line_height = 1.1,
      fallbacks = { "Segoe UI Symbol", "Noto Sans Symbols 2" },
    },
  },
})
```

Set `fonts.ui = false` to revert UI chrome to the terminal font.
Supported table fields are `family`, `size`, `line_height`, `regular`, `bold`, `fallbacks`, `embolden`, `regular_embolden`, and `bold_embolden`.
When a distinct UI family or face path is configured and `line_height` is omitted, UI text defaults to a `1.0` line height instead of inheriting the terminal's `line_height`.

List installed families:

```bash
./hollow.exe --list-fonts
./hollow.exe --match-font mono
./hollow.exe --list-fonts --json
```

From Lua:

```lua
local preferred = hollow.fonts.pick({
  "Cascadia Mono",
  "Consolas",
  "DejaVu Sans Mono",
})

if preferred then
  hollow.config.set({ fonts = { family = preferred } })
end
```

### Top bar, scrollbar, hyperlinks

```lua
hollow.config.set({
  top_bar_mode = "always",     -- or "tabs"
  top_bar_height = 24,
  scrollbar = { enabled = false, width = 12, min_thumb_size = 24 },
  hyperlinks = {
    enabled = true,
    shift_click_only = true,
    match_www = true,
    prefixes = "https:// http:// file:// ftp:// mailto:",
  },
})
```

### Performance and debugging

```lua
hollow.config.set({
  max_fps = 120,
  idle_max_fps = 15,
  vsync = false,
  synchronized_output = true,
  alternate_screen_resize_nudge = true,
  backend = "sokol",           -- primary renderer backend
  command_timing = false,
  debug_overlay = false,
  debug_terminal_trace = false,
})
```

`synchronized_output` holds the last presented terminal frame while an
application uses DEC synchronized output mode (`CSI ? 2026 h/l`). Set it to
`false` to disable that visual hold; Hollow still parses and tracks mode 2026.

`alternate_screen_resize_nudge` sends a delayed one-row resize cycle after
entering alternate screen. Set it to `false` to disable that compatibility
nudge when measuring alternate-screen throughput.

### Default keymaps

```lua
hollow.config.set({
  load_default_keymaps = false, -- disable all shipped keymaps
})
```

When `false`, the shipped keymaps from `conf/init.lua` are not registered.
Define your own from scratch with `hollow.keymap.set(...)`.
Defaults to `true`.

### Domains and shells

A _domain_ is a named shell that Hollow knows how to spawn.
The shipped base config defines `pwsh`, `powershell`, `cmd`, and `wsl` on
Windows, and a `unix` domain that uses `hollow.platform.default_shell` on
non-Windows hosts.

```lua
hollow.config.set({
  default_domain = "UbuntuWSL",      -- default for new tabs/panes
  domains = {
    pwsh = { shell = "pwsh.exe" },
    wsl  = { shell = "C:\\Windows\\System32\\wsl.exe" },
    cmd  = { shell = "cmd.exe" },
  },
})
```

Each domain entry is either a string (the shell) or a table with
`shell`, `default_cwd`, `wsl_distro`, an `ssh` sub-table, or a `host`
descriptor.
SSH-backed domains are described in [domains](reference/lua/config.md#domains).
`host` runs the domain's panes through `hollow-agent` on a WSL, SSH, Podman
or Docker host; see [agent hosts](reference/lua/config.md#agent-hosts).

`hollow.config.populate_wsl_domains()` (called by the shipped base config
on Windows) lists your installed WSL distros and adds a domain for each
one in the form `{distro}WSL`.

#### Experimental shared agent connections

Agent-backed domains use a dedicated connection per pane by default. To let
matching live panes share one agent connector, add `pty` to an existing domain:

```lua
hollow.config.set({
  domains = {
    UbuntuWSL = { pty = { mode = "mux" } },
  },
})
```

This example assumes the base config populated `UbuntuWSL`; use your domain's
name. Mux uses four persistent reader threads by default. Each pane keeps its
own shell and terminal state, but connection failure can affect sibling panes.
Filesystem/exec traffic remains separate. This option does not enable agent
support for native domains such as PowerShell or domains with `host = false`.

Reload and open new panes to apply the change. To roll back, set
`pty = { mode = "dedicated" }` and reload; existing panes are not migrated.
Mux remains experimental. Current Windows/WSL comparisons support it as a
practical option with fewer helpers and similar performance, not a guaranteed
speedup. It does not provide session persistence or detach/reattach.
See the [current performance report](windows-mux-cpu.md).
See [shared terminal connection settings](reference/lua/config.md#experimental-shared-terminal-connections)
for reader tuning, compatibility options, limits, and tradeoffs.

### Bell

```lua
hollow.config.set({
  bell = {
    visual = true,
    visual_duration_ms = 150,
    visual_color = "#ffcc88",
    visual_alpha = 80,        -- peak opacity 0..255
  },
})
```

`pane.has_bell` is exposed on every pane snapshot, so the shipped top bar
can render an attention marker. The flag clears on focus.

### Workspace bootstrap

```lua
hollow.config.set({
  workspace = {
    auto_bootstrap = "always",     -- or "never"
    default_layout = "default",    -- ~/.config/hollow/layouts/default.json
  },
})
```

When `auto_bootstrap = "always"`, Hollow checks for a project-local
`.hollow/workspace.json` rooted at the active pane cwd first, then falls
back to `workspace.default_layout`. See
[`hollow.workspace`](reference/lua/workspace-api.md).

## Reloading

The shipped config binds `<leader>uu` to `hollow.config.reload()`.
Programmatic reload:

```lua
hollow.config.reload()
```

Reload is queued. Before replacing the active Lua session, Hollow checks
the base and override files on disk for read and syntax errors. If a check
fails, Hollow shows the error and keeps your current settings and bindings.
Fix the file, save it, and reload again.

After the checks pass, Hollow loads the base and override again as it does
at startup. Runtime errors, errors in imported modules, and files changed
between checking and loading can still cause a partial reload.

## Source of truth

The default keys and values shown above come from
[`conf/init.lua`](../conf/init.lua).
The exhaustive schema is in
[`hollow.config`](reference/lua/config.md) and
[`types/hollow.lua`](../types/hollow.lua).
