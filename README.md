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

**Hollow is a GPU-accelerated terminal and multiplexer for Windows, WSL and Linux.**
Start with a shell. Split it to run tests alongside your editor. When you find
a layout you like, save it with the project and open it again from the workspace picker.

[Download Hollow](https://github.com/sudo-tee/hollow/releases) ·
[First five minutes](docs/getting-started.md) ·
[Try a setup](docs/workflows.md) ·
[All documentation](docs/README.md)

## Try it without writing any Lua

Extract the complete [release](https://github.com/sudo-tee/hollow/releases)
and run `hollow.exe` on Windows. Keep the `agents/` folder beside it.
Hollow discovers your installed WSL distributions and deploys its Linux helper
when you connect. [Linux support](docs/platforms/linux.md) is basic and
requires X11 or XWayland. [macOS](docs/platforms/macos.md) is planned.

| I want to… | Try this |
| --- | --- |
| See what I can do | Press `Ctrl+Space`, release it and pause for hints |
| Open a project or switch shells | `Ctrl+Shift+P` opens the [workspace picker](docs/workspace-picker.md) |
| Run tests next to my editor | `Ctrl+\` splits the pane vertically |
| Give one pane the whole tab | Press `Ctrl+Shift+M` again to return to the split |
| Find an error in the output | `Ctrl+Space` then `f` opens [Find](docs/find.md) |
| Jump to a pane in another tab | `Ctrl+Space` then `n` opens the navigator |

## One terminal, different ways to work

### Give each project its own layout

Keep an editor and a test watcher in one tab and a server in another.
[Drag a pane](docs/pane-drag-and-drop.md) to rearrange the split, or press
`Ctrl+Shift+F` to float a shell over the editor. Save the starting layout in
[`.hollow/workspace.json`](docs/workflows.md#open-a-project-with-its-tools-ready)
so the next person who opens the project can use it too.

<!-- Screenshot: Show the editor and test watcher with a floating Git shell. Uncomment after adding the file.
![An editor, test watcher and floating shell in one tab](assets/project-layout.png)
-->

### Move between Windows, WSL and a remote machine

Open PowerShell for a Windows build, Ubuntu for development and an SSH
workspace for logs. Hollow calls each shell or connection a **domain**.
The [picker](docs/workspace-picker.md) groups projects and sessions by domain.
You can also [work inside Docker or Podman](docs/reference/lua/host.md).

<!-- Screenshot: Expand a WSL domain alongside an SSH host with an open workspace above them.
![Workspace picker with local and remote projects](assets/workspace-picker.png)
-->

### Make the interface yours

Change the [theme](docs/themes.md), add a [shader](docs/custom-shaders.md)
or replace the entire top bar. Lua can also draw a pane alongside your
shells, add a sidebar or open an interactive picker. Start with a
[small custom bar](docs/workflows.md#build-a-smaller-top-bar) or explore
[UI recipes](docs/examples/ui-recipes.md) and [plugins](docs/plugins.md).

<!-- Screenshot: Use the same project as above, with a custom bar and Lua sidebar.
![The same project with a custom top bar and sidebar](assets/custom-ui.png)
-->

### Keep an eye on builds and agents

Check the Activity Center for running tasks and notifications while you
work in another pane. From a script, run `hollow cli get activities --view running`
or [wait for a command to finish](docs/reference/cli/events.md).
[Coding agents](docs/agent-integrations.md) can use the same CLI to inspect
output and target a specific pane.

<!-- Screenshot: Capture a running build and a completed task in Activity Center.
![Activity Center showing build progress and recent results](assets/activity-center.png)
-->

## We have rex at home

Want to close the window, come back later and find the same shell still running?
Both [Rex](https://www.superlogical.com/rex/docs/what-is-rex) and Hollow can do
that. The difference starts with where you choose to run the session.

| When you… | Rex | Hollow |
| --- | --- | --- |
| Start a shell | A local or remote Rex server runs the session. | Ordinary workspaces are temporary. Enable `persist = true` on the domains you want to keep. |
| Come back later | Connect to the same server from a Rex client, including another device. | Reattach from the picker on the same host domain. Taking over a live session disconnects its previous view. |
| Lose the process after a restart | Rex restores layouts and can relaunch programs that support restore. | [Program resume](docs/program-resume.md) can relaunch approved programs in recovered Linux or WSL sessions. |

Hollow uses its own session host. It doesn't connect to a Rex server.
[Try a persistent WSL shell](docs/workflows.md#keep-a-wsl-shell-running)
alongside your usual temporary shells. Persistence is **experimental**.

## Under the hood

Hollow is written in Zig and uses Ghostty’s VT core, Sokol and LuaJIT.
The [default configuration](conf/init.lua) is a working example of the
[Lua API](docs/reference/lua/README.md). See the [LuaLS types](types/hollow.lua)
for editor completion.

[Build and test](docs/development.md) · [Roadmap](docs/roadmap.md) ·
[Troubleshooting](docs/troubleshooting.md) · [MIT license](LICENSE)
