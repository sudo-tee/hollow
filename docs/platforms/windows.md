# Windows

Hollow is a Windows-native terminal emulator.
This page covers install, layout, default domains, and the renderer
flags the wrapper exposes for Windows debugging.

For the build walkthrough see [Development](../development.md).
For the Windows-side WSL setup see [WSL](wsl.md).
For the shipped executable layout see [Packaging](../packaging.md).

## Install a release

Download the latest release from
[GitHub Releases](https://github.com/sudo-tee/hollow/releases).
A release zip contains:

| File                    | Role                                       |
| ----------------------- | ------------------------------------------ |
| `hollow.exe`            | CLI launcher and `hollow cli …` host       |
| `hollow-native.exe`     | Actual GUI process                         |
| `lua.dll`               | Bundled LuaJIT runtime shared library      |
| `hollow-cli`            | Python HTP client (optional, OSC over tty) |
| `agents/`               | Linux guest agents plus the native session owner |

Debug symbols (`.pdb` files) are not bundled in releases.
For crash symbolication, see
[Packaging → Crash reports](../packaging.md#crash-reports).

## Persistent native workspaces

Windows x86_64 local domains support experimental opt-in persistent workspaces with `persist = true` and `host = { type = "local" }`.
The bundled `agents/windows-x86_64/hollow-agent.exe` owns ConPTY processes and terminal state independently of the GUI.
Managed owners run from an immutable per-user cache, so replacing the installed GUI bundle does not overwrite a running owner image.
Missing helpers, invalid hosts, or denied job breakaway fail visibly rather than falling back to nonpersistent panes.
Persistence remains off by default, and `wsl.exe` shells must use a WSL host instead of a native-local owner.
See [Persistent sessions](../persistent-sessions-guide.md) for configuration, limits, and explicit recovery.

## Runtime layout

`hollow.exe` is a thin console launcher; it parses flags, then spawns
`hollow-native.exe` (the GUI) as a sibling. The GUI appends to
`%APPDATA%\hollow\hollow.log`.
The console returns immediately so the terminal you launched from is
not blocked.

```text
hollow.exe
  └─ hollow-native.exe  (D3D11 + Sokol renderer)
```

For a console-less shortcut, point directly to `hollow-native.exe`. The former
`hollow-gui.exe` shim performed the same launch as `hollow.exe` and is no longer built.

## Config paths

| What                | Path                                   |
| ------------------- | -------------------------------------- |
| Bundled base config | `conf/init.lua` next to the executable |
| Personal override   | `%APPDATA%\hollow\init.lua`            |
| Explicit override   | `--config path\to\init.lua`            |
| Log file            | `%APPDATA%\hollow\hollow.log`         |
| Data dir (plugins)  | `%APPDATA%\hollow`                     |

The base config is loaded first, the override is merged on top.
See [Configuration](../configuration.md) for the full model.

## Default domains

The shipped base config defines these on Windows:

| Domain       | Shell                         | Notes                                 |
| ------------ | ----------------------------- | ------------------------------------- |
| `pwsh`       | `pwsh.exe`                    | Default                               |
| `powershell` | `powershell.exe`              | Windows PowerShell 5.x                |
| `cmd`        | `cmd.exe`                     | Command Prompt                        |
| `wsl`        | `C:\Windows\System32\wsl.exe` | See [WSL](wsl.md)                     |
| `*WSL`       | one per installed distro      | Populated by `populate_wsl_domains()` |

Switch the default:

```lua
hollow.config.set({ default_domain = "UbuntuWSL" })
```

Customize the WSL domain:

```lua
hollow.config.set({
  domains = {
    wsl = { shell = "C:\\Windows\\System32\\wsl.exe" },
  },
})
```

## CLI flags

`hollow.exe` accepts the flags listed in [Development](../development.md#cli-flags).
The most useful Windows-specific flags:

| Flag                                           | Effect                                            |
| ---------------------------------------------- | ------------------------------------------------- |
| `--config path`                                | Use `path` as the override config                 |
| `--renderer-safe-mode`                         | Disable swapchain glyphs and the multi-pane cache |
| `--renderer-disable-swapchain-glyphs`          | Only disable the swapchain glyph path             |
| `--renderer-disable-multi-pane-cache`          | Only disable the multi-pane cache                 |
| `--list-fonts`, `--match-font query`, `--json` | Dump the font inventory                           |
| `--startup-command text`                       | Send `text` to the first pane after startup       |
| `--snapshot-dump path`                         | Dump a frame snapshot for headless debugging      |
| `--help`                                       | Print the usage line                              |

`launch.sh` exposes `--safe-render`, `--no-swapchain-glyphs`,
`--no-multi-pane-cache` as the dev-loop equivalents. See
[Development → Wrapper flags](../development.md#wrapper-flags).

## Debugging

- `%APPDATA%\hollow\hollow.log` receives every panic and log line.
- The shipped base config sets `debug_overlay = false` and
  `command_timing = false`. Flip them on in your personal config to
  get the on-screen overlay.
- For crash reports, send `%APPDATA%\hollow\hollow.log`; symbolication requires a
  build with matching PDBs as described in
  [Packaging → Crash reports](../packaging.md#crash-reports).

## See also

- [WSL](wsl.md) — Windows-side WSL setup and the agent PTY
- [Development](../development.md) — build from source
- [Packaging](../packaging.md) — release artifacts, runtime layout, crash reports
- [Troubleshooting](../troubleshooting.md) — common Windows issues
