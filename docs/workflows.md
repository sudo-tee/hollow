# Set up Hollow for the way you work

Each recipe stands on its own. Put Lua snippets in your
[personal config](getting-started.md#write-a-personal-config) and press
`Ctrl+Space`, then `u` twice to reload.

## Open a project with its tools ready

Use a layout when you want a **fresh start** each time. This example opens
a Neovim tab and a second tab with a development server and a spare shell.
It assumes you have Neovim and a project with an `npm run dev` script.
Replace those commands with your own, or omit `command` for a plain shell.

1. Save this as `.hollow/workspace.json` inside the project.

   ```json
   {
     "name": "web",
     "tabs": [
       {
         "name": "editor",
         "panes": [{ "cwd": ".", "command": "nvim", "main": true }]
       },
       {
         "name": "dev",
         "layout": "vertical",
         "panes": [
           { "cwd": ".", "command": "npm run dev" },
           { "cwd": ".", "size": 0.35 }
         ]
       }
     ]
   }
   ```

2. Tell the picker where to find your projects. For a Windows checkout
   at `C:/code/web`, use the parent directory as the root.

   ```lua
   local hollow = require("hollow")

   hollow.ui.workspace.configure({
     sources = {
       { domain = "pwsh", roots = { "C:/code" } },
     },
   })
   ```

3. Reload and press `Ctrl+Shift+P`.
   Search for the project and open its project entry.
   Press `Ctrl+Tab` to switch to the second tab and run tests in the spare shell.

For a checkout inside WSL, replace the `pwsh` source with the following
entry. Adjust the distribution, domain and Linux path to match your setup.

```lua
{ domain = "UbuntuWSL", host = { type = "wsl", distro = "Ubuntu" },
  roots = { "/home/me/projects" } },
```

**Review project layouts before opening them.** Commands run in your shell.
Keep machine-specific paths in your personal config and use relative paths
in the shared layout. See [project discovery](reference/lua/workspace.md)
and the [layout format](reference/lua/workspace-api.md).

## Keep a WSL shell running

Use persistence when you want the **same running process** back.
This experimental example adds a separate domain so your usual shells keep
their existing behavior. Check the distribution name with `wsl.exe -l -q`
in PowerShell and replace `Ubuntu` if needed.

```lua
local hollow = require("hollow")

hollow.config.set({
  domains = {
    long_jobs = {
      persist = true,
      host = { type = "wsl", distro = "Ubuntu" },
    },
  },
})
```

1. Reload, open `Ctrl+Shift+P`, highlight **long_jobs** and press `Ctrl+N`.
   Name the workspace `builds`.
2. In Bash, run `export HOLLOW_CHECK=still_here`.
3. Save any work in temporary shells first. **Close the GUI window** to
   detach. Closing a pane, tab or workspace ends the corresponding processes.
4. Reopen Hollow.
   If **builds** hasn't reopened, select it under **long_jobs** in the picker.
   Run `echo "$HOLLOW_CHECK"`.
   Seeing `still_here` confirms you got the same shell back.

![The detached builds workspace listed under long_jobs in the picker](../assets/reattach.png)

The WSL distribution and session host must stay alive for this to work.
[Program resume](program-resume.md) can start supported programs again
after a host failure. It cannot recover arbitrary shell variables.
See [persistent sessions](persistent-sessions-guide.md) for Windows,
Linux and SSH examples, limits and cleanup.

## Build a smaller top bar

Want more room for terminal output? Replace the default bar with a workspace
button and a clock. The navigator (`Ctrl+Space` then `n`) still gives you
access to every tab and pane.

```lua
local hollow = require("hollow")
local ui = hollow.ui

ui.topbar.mount(ui.topbar.new({
  height = 24,
  render = function()
    return {
      ui.workspace.topbar_button({ text = " Projects " }),
      ui.spacer(),
      ui.bar.time("%H:%M"),
    }
  end,
}))
```

Remove this block and reload to restore the default bar. For a more detailed
view, [show the current directory and process](examples/ui-recipes.md#top-bar-that-shows-cwd-and-foreground-process)
or [add a sidebar](custom-ui.md).

## Check on a build from another pane

In a host shell with `hollow` on your path, list running activities while
a build runs elsewhere. In an agent-backed Linux shell, use `hollow-cli`
in place of `hollow cli`.

```sh
hollow cli get activities --view running --pretty
hollow cli get activities --view history --pretty
```

If a command is missing, check [shell integration](shell-integration.md).
For automation, [wait for a completion event](reference/cli/events.md)
or [give a coding agent access to the CLI](agent-integrations.md).
