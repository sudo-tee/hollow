# Agent integrations

Run `hollow-cli integrations` commands inside the Linux or WSL environment where the coding harness runs.
The guest CLI ships with Hollow's agent; a new agent-backed shell exposes it on `PATH`.
Setup is opt-in and uses no external package manager.

## Let agents drive Hollow

```sh
hollow-cli integrations install skill
hollow-cli integrations status skill
```

This installs the same `hollow` skill in Claude's `skills` directory and in `~/.agents/skills/hollow/` for Codex, OpenCode, Pi, and other compatible harnesses.
The skill covers discovery, explicit pane targeting, layouts, input, output, and completion waits through the [native CLI](reference/cli/native.md).
It distinguishes the pane issuing an OSC request from the GUI's focused pane.
Use `hollow-cli integrations uninstall skill` to remove Hollow's copies.

## Reopen Claude Code conversations

```sh
hollow-cli integrations install claude
hollow-cli integrations status claude
```

The command adds Hollow's hooks to Claude's settings without replacing existing hooks.
It respects `CLAUDE_CONFIG_DIR`, which defaults to `~/.claude`.
Start Claude Code normally in a [persistent workspace](persistent-sessions-guide.md) with shell integration enabled.
The hooks report the conversation ID after startup or a prompt, and clear the saved report on a deliberate quit.
They only report in panes configured for Hollow's OSC transport with program resume enabled.
Hollow's [program resume rules](program-resume.md) decide whether to run the reported `claude --resume <id>` command.
The bundled hook does not carry over command-line flags; use a plain interactive `claude` launch for the supported setup.

Before testing shutdown, use `hollow cli get pane --resume` from the GUI host to confirm the pane has a saved report.
After recovering the workspace, verify that the conversation reopens rather than just seeing a shell prompt.
Use `hollow-cli integrations uninstall claude` to remove Hollow's Claude hooks and helper.
Installing the control skill is independent of the Claude resume integration.

For OpenCode and Neovim resume plugins, see [Program resume](program-resume.md).
The installer does not yet register resume integrations for Codex, OpenCode, or Pi.
