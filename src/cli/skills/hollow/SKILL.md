---
name: hollow
description: Drive the Hollow terminal multiplexer: inspect workspaces, tabs and panes, open terminals, run commands, and read or wait for results.
---

<!-- Managed by hollow-cli integrations -->

# Hollow

Use the installed `hollow-cli` (or `hollow cli` from the host) and prefer its JSON output.
Start with `hollow-cli capabilities` or use `hollow-cli api describe <name>` to check the installed version's command contract.

## Identify the target

- In a persistent Linux/WSL pane, use `hollow-cli --transport osc get pane` to identify the pane issuing the request. Run the CLI with access to its controlling terminal.
- `hollow-cli get current-pane` is the GUI's focused pane; it may belong to another workspace or user activity.
- When you have an explicit pane ID, use `hollow-cli get pane --id ID` and pass that ID to commands that accept it. On ordinary panes, use `HOLLOW_PANE_ID` if set and confirm it with `get pane --id`.
- Use `hollow-cli get workspaces`, `get tabs`, and `get panes` to find named targets. If there are multiple matches, ask which one the user meant.

## Common operations

```sh
hollow-cli workspace new --name Logs --cwd /path/to/project
hollow-cli tab new --cwd /path/to/project --cmd 'git status --short'
hollow-cli pane split vertical
hollow-cli get pane-text --id ID
hollow-cli pane send-text 'git status --short' --id ID
hollow-cli send-keys '{Enter}' --id ID
```

Tab creation and splitting use the current tab or workspace; confirm focus when the requested destination matters.
Text and Enter are separate operations. Check the pane is accepting the intended input before sending it.
Use `--cwd` and `--domain` deliberately; paths are interpreted on the target domain.

For bounded background command execution over the socket, use `hollow-cli --transport socket job spawn --wait -- ARGV...` and the `job` subcommands.
For an existing terminal, subscribe with `hollow-cli events subscribe` before starting the command, then use the returned cursor with `hollow-cli wait command --after CURSOR --pane ID`.
Blocking waits require the socket transport; they are not available through the pane's OSC bridge.
If a mutation times out, inspect the destination before retrying: the first request may already have succeeded.
