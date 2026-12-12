# Getting started

In five minutes you'll have an editor pane, a second shell for tests and
a shortcut of your own. You can use Hollow without a config file.

## Install a release

Download the archive for your platform from [GitHub Releases](https://github.com/sudo-tee/hollow/releases)
and extract the whole archive.

- **Windows** — Run `hollow.exe`. Keep `hollow-native.exe`, `lua.dll` and
  `agents/` together with the launcher. The default shell is `pwsh.exe`.
  If you use Windows PowerShell instead, see [Windows setup](platforms/windows.md).
- **WSL** — Start the Windows app. Hollow discovers installed distributions
  and sets up its agent automatically. You don't need a second GUI in Linux.
  See [WSL setup](platforms/wsl.md) if a distribution is missing.
- **Linux** — Run `./hollow` from the extracted directory under X11 or
  XWayland. [Linux support](platforms/linux.md) is basic. Native Wayland
  and [macOS](platforms/macos.md) are planned.

Prefer to compile it yourself? Follow the [build instructions](development.md).

## Open your first workspace

A **domain** tells Hollow where to run a shell. A **workspace** groups
the tabs for one project. A **tab** holds one or more **panes**.

Use the shell that opened with Hollow, or press `Ctrl+Shift+P` to choose
a different environment. To start fresh, highlight a domain such as
`UbuntuWSL`, press `Ctrl+N` and give the workspace a name.
The [workspace picker](workspace-picker.md) also lists open workspaces.

## Run two things side by side

1. In the first pane, open your editor or run `git status` in a repository.
2. Press `Ctrl+\` to split vertically. In the new pane, change to your
   project directory and run your usual test command.
3. Press `Ctrl+Shift+M` to fill the tab with the test output. Press it
   again to see both panes. Use `Ctrl+Shift` with an arrow to change focus.
4. Press `Ctrl+Shift+T` for a separate tab. Use `Ctrl+Tab` to cycle back.

Prefer the mouse? [Drag panes between tabs](pane-drag-and-drop.md) or
use the [pane controls](pane-controls.md) to float or maximize them.

## Find your way around

Press **Ctrl+Space**, release both keys and pause. Hollow shows the next
keys you can press. This is the **leader** used throughout the docs.
Press `Esc` to cancel.

<!-- Screenshot: Capture the default leader preview over the two-pane layout.
![Available shortcuts after pressing Ctrl+Space](../assets/leader-preview.png)
-->

| After the leader, press… | To… |
| --- | --- |
| `p` | Browse actions in the command palette |
| `n` | Navigate the tree of workspaces, tabs and panes |
| `f` | [Find text](find.md) in the current pane |
| `q` | [Open a visible URL or copy a path](quick-select.md) |
| `r` | Rename the current tab |
| `u` then `u` | Reload your configuration |

## Write a personal config

Create the parent directory if needed and open the file for the machine
running the GUI. For WSL panes in the Windows app, use the Windows path.

| GUI | Personal config |
| --- | --- |
| Windows | `%APPDATA%\hollow\init.lua` |
| Linux | `$XDG_CONFIG_HOME/hollow/init.lua` or `~/.config/hollow/init.lua` |

Hollow loads [the defaults](../conf/init.lua) first. Add only your changes
to this file. You can also select another file with `--config path/to/init.lua`.

```lua
local hollow = require("hollow")

hollow.config.set({
  theme = "kanagawa-wave",
  fonts = { size = 16 },
})

hollow.keymap.set("<leader>e", "split_vertical", { desc = "Extra shell" })
```

Save, press `Ctrl+Space`, release, then type `u` twice. Press `Ctrl+Space`
again and look for **Extra shell**. Press `e` to open it. To undo the change,
remove the snippet and reload. If the shortcut is missing, check the
[config path and logs](troubleshooting.md).

## Next steps

- [Try project layouts, custom UI and persistent sessions](workflows.md).
- [Change the default shell or appearance](configuration.md).
- [Explore all shortcuts](keybindings.md) or [browse the guides](README.md).
