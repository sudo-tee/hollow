# Command history

Find a command you ran in another pane, see its exit status and duration,
then copy it or jump back to its shell.

## Turn it on

Add this to your [personal config](configuration.md) and reload.
The shortcut is optional.

```lua
local hollow = require("hollow")
require("hollow.command_history").setup()
hollow.keymap.set("<leader>H", "command_history", { desc = "Command history" })
```

Run a few commands in a pane with [shell integration](shell-integration.md).
Press **Ctrl+Space**, release, then **Shift+H** or run `command_history`
from the palette. Lowercase **h** still opens notification history.

- Type part of the command, domain or exit status to filter.
- Press **Enter** to focus the original pane, including a hidden one.
- Press **Ctrl+Y** to copy the command. You can still copy from closed panes.
- Press **Esc** to leave. Neither action executes a command.

The picker keeps its selection stable while background work finishes.
Reopen it to see new entries. Run `clear_command_history` from the palette
to forget this window's list.

## Choose what to keep

History starts when you call `setup` and includes completed commands from all
panes in this window. It keeps 100 entries by default. You can choose a limit
from 1 to 500. Calling `setup` again clears the list and replaces the settings.

**Commands can contain secrets.** This feature writes no history file. Its
list lives in memory until you clear it, reload Lua or close the window.
Your shell's own history and the system clipboard are separate. To keep only
specific commands, replace the setup call with an allowlist.

```lua
require("hollow.command_history").setup({
  limit = 50,
  filter = function(command, pane)
    return pane.domain == "UbuntuWSL"
      and (command == "zig build test" or command == "make dev")
  end,
})
```

A filter must return `true` to keep the entry. Errors discard it. Empty
commands, commands over 4096 bytes and those containing control characters
or starting with whitespace are skipped. Shell integration can normalize
whitespace before Hollow receives a command, so avoid relying on a leading
space to protect a secret.
