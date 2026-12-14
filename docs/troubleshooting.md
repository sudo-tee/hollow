# Troubleshooting

This page is the in-between for "I read the docs and it still does not
work." Each section lists the symptom, the most likely cause, and the
fix.

For deeper platform-specific notes see
[Windows](platforms/windows.md#troubleshooting) and
[WSL](platforms/wsl.md#troubleshooting).

## Check the installation

Run `hollow doctor` from a shell. It prints the installation directory,
log location and personal config path without starting a window, running
Lua or connecting to a guest. Check paths for private details before sharing.

- A missing personal config is normal. To check a specific file, use
  `hollow doctor --config path/to/init.lua`. This takes precedence over
  `HOLLOW_CONFIG_PATH`.
- On Windows, the check also looks for the GUI, Lua runtime, standalone
  CLI and session helpers next to the launcher. Extract the complete
  release archive if required files are missing.
- Exit code 0 allows warnings about optional helpers. Code 1 means a required
  file or explicitly selected config failed the check. Code 2 means invalid
  arguments.

This checks local files only. It does not validate Lua syntax, helper
versions, checksums or connectivity.

## Build

### `zig version` is not `0.17.0`

Zig `0.16.x` is no longer compatible with the pinned Ghostty dependency.
The `scripts/check-zig-version.sh` script will refuse to build with
any other version.

```bash
zig version
# 0.17.0
```

Use `asdf install` or `mise install` to pick up the pinned toolchain
from `.tool-versions`.

### `zig build run` fails on Linux

The Linux build is currently broken and not a validated target. See
[Linux](platforms/linux.md).

### Submodule drift after a pull

Run `./scripts/setup.sh` again.
It fetches missing Zig packages and reapplies project patches in `patches/` to pinned submodule and package sources.

## Runtime

### Slow startup or a frozen first window

Run `hollow --profile-startup` and look for `startup.profile` in the
[GUI log](#logs). On Windows, run this in PowerShell after launching Hollow.

```powershell
Get-Content "$env:APPDATA\hollow\hollow.log" -Tail 500 | Select-String 'startup.profile'
```

Group lines by process ID. Each line names a completed phase. `elapsed_us`
measures that phase and `total_us` counts from entry into the GUI process,
both in microseconds. A long `lua_config` interval includes configuration,
plugin setup and any synchronous WSL discovery. `initial_mux` includes
ordinary shell creation. Persistent connections may still be loading after
`session_startup`.

The last sample, `first_commit`, ends at the first graphics submission.
The launcher, time before GUI entry, actual display and shell readiness
are outside this measurement. Profiling adds log I/O. Compare multiple
launches with the same settings.

### Window opens but renders garbage

Try the safe-render path:

```bash
./launch.sh --safe-render
```

That sets `--renderer-safe-mode`, which disables swapchain glyphs and
the multi-pane cache. If the safe path renders correctly, file an
issue with the renderer flags your machine exposes.

### Config changes are ignored

`hollow.config.set(...)` writes to the in-memory config, but the
change persists only if it lives in a file Hollow reads. The runtime
loads `conf/init.lua` (base) and `%APPDATA%\hollow\init.lua` (override)
on startup and on `<leader>uu` reload.

Verify the file Hollow is reading:

- Personal override: `%APPDATA%\hollow\init.lua`
- Explicit override: pass `--config path` to the executable

Then trigger a reload with `<leader>uu`.

### Packaged build starts without my settings

The shipped base config (or the embedded fallback if you did not ship
`conf/init.lua`) is loaded first. Put your overrides in
`%APPDATA%\hollow\init.lua` or pass `--config path` on the command
line.

### Missing glyphs

Set `fonts.family` to a font installed on the host. List the
inventory:

```bash
./hollow.exe --list-fonts
./hollow.exe --match-font mono
```

Or from Lua:

```lua
local preferred = hollow.fonts.pick({
  "Cascadia Mono", "Consolas", "DejaVu Sans Mono",
})
if preferred then
  hollow.config.set({ fonts = { family = preferred } })
end
```

Use `fonts.fallbacks` for symbols:

```lua
hollow.config.set({
  fonts = {
    family = "Cascadia Mono",
    fallbacks = { "Segoe UI Symbol", "Noto Sans Symbols 2" },
  },
})
```

### Hyperlinks do not open

`hollow.hyperlinks.shift_click_only` defaults to `true`; hold
`Shift` while clicking. To open on plain click, set it to `false`.

The prefixes and delimiters also matter; see
[`hollow.config` → hyperlinks](reference/lua/config.md#hyperlinks).

### Dragging sends mouse input instead of selecting terminal text

Hold `Shift` before starting a left-button drag to select text even when the terminal program captures the mouse.
`Ctrl` (or `Command` on macOS) also overrides mouse capture.
Shift-clicking an active hyperlink still opens it, so start the selection outside the link.

### Copy mode keybindings do not work

Copy-mode bindings are mode-scoped. A binding set without
`{ mode = "copy_mode" }` only applies in normal mode:

```lua
hollow.keymap.set("j", "copy_mode_move_down", { mode = "copy_mode" })
```

The shipped `conf/init.lua` ships the default vim-ish bindings; if
your override is missing them, you have to add them back.

## WSL

### `wsl.exe not found`

Install WSL with `wsl --install` from elevated PowerShell and restart.

### Agent PTY does not activate

WSL panes use the bundled `hollow-agent` automatically; no manual install
is needed. When bootstrap fails, the pane silently falls back to ConPTY.

Check that the `agents/` bundle exists alongside the Hollow exe:

```bash
ls -la "$(dirname "$(which hollow-native.exe)")/agents"
```

During development, `zig build` produces it in `zig-out/agents/`;
`launch.sh --install` copies it beside the exe.

Look in `hollow.log` for `agent pty: ...` warnings for the failure reason.
See [WSL → Agent PTY](platforms/wsl.md#agent-pty) for distro requirements.

### Pane shows a red `[hollow]` banner and exits

The domain sets an explicit `host` and the agent could not be bootstrapped
or connected. Explicit hosts never fall back. Fix the message shown
(connector missing, distro/container unavailable, SSH auth) or remove
`host` from the domain. See
[`hollow.host` → Pane PTYs](reference/lua/host.md#pane-ptys).

### Wrong WSL distro launches

The default `wsl` domain follows `wsl.exe`'s default distro.
Use the `{distro}WSL` domains populated by
`hollow.config.populate_wsl_domains()` to address a specific one:

```lua
hollow.term.new_tab({ domain = "UbuntuWSL" })
```

Or set `wsl_distro` on the domain:

```lua
hollow.config.set({
  domains = {
    wsl = { shell = "wsl.exe -d Ubuntu" },
  },
})
```

### `cwd` shows a Windows path inside WSL

Use a workspace source with `host = { type = "wsl", distro = "Ubuntu" }`
and Linux-native roots, or pass a Linux `cwd` directly to `new_tab` / `split_pane`. See
[WSL → WSL workflow patterns](platforms/wsl.md#wsl-workflow-patterns).

## Plugins

### `hollow.plugins.setup(...)` is a no-op

The setup function clones git plugins into `hollow.fs.data_dir() .. "/plugins"`.
If the clone fails (network, auth, wrong URL), the plugin is skipped
and the loader continues. Check `hollow.log` for the git error.

Local plugins are read from the path you give them; check that path
exists and that `lua/` and `hollow_plugin/` are at the expected
locations.

### Plugin loads but `M.setup` does not run

`M.setup` runs only if `require("module-name")` returns a table with a
`setup` function. The module name is the last path component of the
plugin path. So a plugin at `~/code/hollow-hello` must provide
`lua/hollow-hello/init.lua` (note the directory name matches the
require name).

## Logs

- Windows: `%APPDATA%\hollow\hollow.log` receives every panic and
  `std.log.*` line.
- Linux: `$XDG_DATA_HOME/hollow/hollow.log` or
  `$HOME/.local/share/hollow/hollow.log`.
- macOS: `hollow.log` is written next to the executable.
- Logs append across startups and concurrent GUI processes.
- For crash reports, send the log; symbolication requires a
  build with matching PDBs as described in
  [Packaging → Crash reports](packaging.md#crash-reports).

## See also

- [Platforms](platforms/README.md) — per-OS build notes
- [Development](development.md) — build flags
- [WSL](platforms/wsl.md#troubleshooting) — WSL-specific issues
- [Packaging](packaging.md#crash-reports) — crash reporting workflow
