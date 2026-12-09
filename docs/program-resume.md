# Program resume

When a Linux or WSL owner loses its processes, Hollow can recover the layout of a persistent workspace from disk.
For each recovered pane, Hollow can restart one program if it left an authenticated OSC 7577 resume report and its command matches a trust rule.
This is a fresh process, not a snapshot of the old one.
Reattaching to a live workspace does not restart anything.
Native Windows owners and non-persistent workspaces do not use program resume.

Hollow's recovery checks cover owner crashes, `SIGTERM`, and `wsl --terminate` on a disposable WSL 2 distro.
A manual `wsl --shutdown` test restored layouts and shell prompts after relaunching Hollow.
With Hollow's Claude Code hook installed, a subsequent test also restored the Claude conversation.
An open Hollow window does not automatically reconnect after transport loss.
Windows reboot recovery has not been verified.

## Set up program resume

1. Use a [persistent workspace](persistent-sessions-guide.md) owned by a Linux or WSL agent.
2. Install [shell integration](shell-integration.md) in the owner-side Bash, Zsh, or Fish startup files.
3. Enable an OSC 7577 integration in the program you want to resume.

When Hollow restores the workspace at startup or you select it in the workspace picker, each approved program starts as a foreground job after the shell's startup files.
If there is no approved report, an interactive shell pane opens a fresh shell in its saved working directory.
Panes launched directly with a command and panes that had already exited remain placeholders.
Pressing Enter in a placeholder starts the pane's original shell or command without running an unapproved report.
A resume attempt is not retried, even if it fails.

## Choose what to trust

The default rules accept these exact command forms:

| Program | Accepted command |
| --- | --- |
| Neovim | `nvim -S <absolute-path>` under `~/.local/state/nvim/sessions` on the owner |
| OpenCode | `opencode --session <id>` |
| Native OpenCode | `opencode-native --session <id>` with optional `--standalone` |
| Claude Code | `claude --resume <uuid>` |
| Codex | `codex resume <uuid>` with optional `--no-daemon` |
| Pi | `pi --session <uuid>` |

Additional arguments are refused unless a custom rule explicitly handles them.
Direct Node launchers qualify when Hollow can match the reported command to the running process's absolute script argument.
Node options before the script and relative script paths do not qualify as launcher identities.
Only trust paths where you control the contents; a Neovim session file, for example, can execute code.
Use [`hollow.resume`](reference/lua/resume.md) to restrict working directories, replace rules, or disable built-ins.

```lua
hollow.config.set({
  resume = {
    trust = { codex = false },
  },
  domains = {
    disposable = { resume = { enabled = false } },
  },
})
```

Root owners do not issue report tokens by default.
Changing collection settings affects newly spawned persistent panes; the current trust settings apply when Hollow recovers a workspace.

### Neovim plugin

[`nvim-osc7577`](https://github.com/jeffrom/nvim-osc7577) saves files in its own `nvim/osc7577` state directory.
Point the Neovim rule at that directory on the session owner:

```lua
local match = hollow.resume.match
hollow.config.set({
  resume = {
    trust = {
      nvim = {
        command = { "nvim", "-S", match.under("~/.local/state/nvim/osc7577") },
        flags = { ["-S"] = { "drop", values = 1 } },
      },
    },
  },
})
```

Use the owner's actual state path if you set `XDG_STATE_HOME`, `NVIM_APPNAME`, or the plugin's `dir` option.

### OpenCode

Use [native OpenCode's reporter](agent-integrations.md#reopen-native-opencode-sessions) when it is available.
Hollow also accepts reports from older integrations that emit `opencode --session <id>`.
For those integrations, explicitly keep `--standalone` if their reports include it:

```lua
local match = hollow.resume.match
hollow.config.set({
  resume = {
    trust = {
      opencode = {
        command = { "opencode", "--session", match.id },
        flags = { ["--standalone"] = "keep" },
      },
    },
  },
})
```

### Claude Code hook

Use Hollow's [agent integrations installer](agent-integrations.md#reopen-claude-code-conversations) inside the Linux or WSL environment where Claude runs.

### Codex and Pi

Use the [Codex hook installer](agent-integrations.md#reopen-codex-sessions) and approve its hooks in Codex.
[Pi reports natively](agent-integrations.md#reopen-pi-sessions) and needs no installer for its plain UUID command.

## If a program did not restart

- If the pane is still a placeholder, check whether the program reported, whether the saved command matches a rule, and whether the shell is supported.
- If the pane opened a shell and Hollow says shell integration is required, check that the integration loads in that shell's startup files.
- If you use a directory rule, the owner must be able to resolve the reported path as written; relative paths, symlinks, and missing paths do not qualify.
- For recovery failures, see [session diagnostics](session-diagnostics.md).
  Ordinary session listings omit resume argv because it can contain secrets.
- From the machine running the Hollow GUI, run `hollow cli get pane --resume` to inspect the focused pane's saved report, or pass `--id ID` to inspect another pane.
  This socket-only command prints the report, including argv, or `null` if the pane has no saved report.
