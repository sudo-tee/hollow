# Legacy Python `hollow-cli`

New installations use the [standalone Zig CLI](standalone.md), sharing its
implementation with `hollow cli`. This page documents the retained Python
compatibility client at `scripts/hollow-cli` (released as `hollow-cli.py`).
Invoke it explicitly with Python when needed; it is no longer the guest agent's
default CLI.

A Python client that talks HTP over the active tty.
Useful for shell-built-in use cases where no host-side executable is
available (some WSL, SSH, and PowerShell flows).

For almost every script or automation use case, prefer the
[native `hollow cli …`](native.md) subcommand. Use this client only
when you cannot.

### WSL

Over the tty, this script needs a WSL pane running on the agent PTY
(the default for WSL domains; see [WSL → Agent PTY](../../platforms/wsl.md#agent-pty)).
ConPTY-fallback panes do not pass its OSC traffic through; there, use
WSL mirrored networking (`HOLLOW_COMMAND_ADDR` socket transport) or the
native `hollow.exe cli …` subcommand.
The script is faster than calling the `hollow.exe` host command,
since it does not have to start a Windows process.

## Install

The client ships in the repo at
[`scripts/hollow-cli`](../../../scripts/hollow-cli). It is a single
Python 3 script with no third-party dependencies. Put it on your
`PATH` and you have `hollow-cli`.

## Usage

```bash
hollow-cli <command> [...]
```

## Global options

| Flag          | Effect                                              |
| ------------- | --------------------------------------------------- |
| `--pretty`    | Pretty-print JSON output                            |
| `--quiet`     | Suppress success output                             |
| `--envelope`  | Print the full reply envelope, not just the payload |
| `--transport` | `auto` (default), `socket`, `file`, or `osc`        |
| `--timeout`   | Seconds to wait for a reply (default 1.5)           |

The default `auto` transport uses the command socket from
`HOLLOW_COMMAND_ADDR` when it can connect, then `HOLLOW_REQUEST_DIR` when
configured, and otherwise OSC over the tty. The socket attempt is the request
connection itself, not a separate probe. Socket transport is bidirectional and
does not access terminal input, so it works from Neovim jobs and agents.

Windows Hollow exposes its loopback command socket to WSL when WSL uses mirrored
networking. Under WSL's default NAT networking, the connection fails before any
request is sent and `auto` falls back to OSC. Use `--transport socket` or
`--transport osc` to force either path. OSC falls back from `/dev/tty` to
`/dev/fd/2` for event commands; OSC queries still require a readable tty.

### SSH

Without extra setup, SSH sessions use OSC. This preserves normal interactive
SSH behavior and needs no listening service on the remote host. To let Neovim
jobs and agents make bidirectional calls, reverse-forward a private remote Unix
socket to `HOLLOW_COMMAND_ADDR` when creating the SSH session:

```bash
remote_socket="/tmp/hollow-command-${USER}-$$.sock"
ssh \
  -o ExitOnForwardFailure=yes \
  -o StreamLocalBindUnlink=yes \
  -o StreamLocalBindMask=0177 \
  -R "${remote_socket}:${HOLLOW_COMMAND_ADDR}" \
  host \
  "exec env HOLLOW_COMMAND_ADDR=unix:${remote_socket} HOLLOW_PANE_ID=${HOLLOW_PANE_ID:-0} \"\$SHELL\" -l"
```

Install `hollow-cli` on the remote host. Remote descendants use the forwarded
socket automatically. If `HOLLOW_COMMAND_ADDR` is absent or its connection
fails before a request is sent, `auto` retains OSC fallback. Unix socket mode
requires an OpenSSH server that supports stream-local forwarding.

The example creates one socket for one manually launched SSH session. Hollow's
managed SSH domains should instead share one remote socket per Hollow instance
and remote host. The SSH ControlMaster owns that forwarding, and later panes
reuse it. Each pane still exports its own `HOLLOW_PANE_ID`; `hollow-cli` includes
that ID in every request, so a separate command socket per pane is unnecessary.

A managed socket name should include a random Hollow instance ID, for example:

```text
/tmp/hollow-$USER-<instance-id>.sock
```

The shared forwarding should be removed when the Hollow instance or SSH master
exits. If setup fails, panes omit the forwarded `HOLLOW_COMMAND_ADDR` and keep
using OSC. This managed-domain lifecycle is the intended integration model but
is not yet implemented by the SSH domain launcher.

## Command surface

### `get`

```bash
hollow-cli get pane [--id ID]
hollow-cli get pane-text [--id ID]
hollow-cli get current-pane
hollow-cli get tab [--id ID]
hollow-cli get current-tab
hollow-cli get tabs
hollow-cli get panes [--tag TAG]
hollow-cli get workspace [--id ID|--index N]
hollow-cli get current-workspace
hollow-cli get workspaces
hollow-cli get domain
hollow-cli get htp <channel> [params-json]
```

### `workspace`

```bash
hollow-cli workspace new [--cwd PATH] [--domain NAME] [--cmd CMD] [--name NAME]
hollow-cli workspace close [--id ID|--index N]
hollow-cli workspace next
hollow-cli workspace prev
hollow-cli workspace select <index>
hollow-cli workspace rename <name> [--id ID|--index N]
```

Rename targets the active workspace by default.
`--id` or `--index` targets any open workspace.

### `tab`

```bash
hollow-cli tab new [--cmd CMD] [--domain NAME] [--cwd DIR]
hollow-cli tab close [--id ID|--index N]
hollow-cli tab next
hollow-cli tab prev
hollow-cli tab select <index>
hollow-cli tab rename <name> [--id ID|--index N]
```

### `pane`

```bash
hollow-cli pane split vertical|horizontal [--cmd CMD] [--cwd PATH] [--domain NAME] [--ratio N]
hollow-cli pane popup <cmd> [--cwd PATH] [--domain NAME] [--x N] [--y N] [--width N] [--height N]
hollow-cli pane close [--id ID|--tag TAG]
hollow-cli pane zoom [--id ID|--tag TAG]
hollow-cli pane float [--id ID|--tag TAG]
hollow-cli pane tile [--id ID|--tag TAG]
hollow-cli pane hide [--id ID|--tag TAG]
hollow-cli pane show [--id ID|--tag TAG]
hollow-cli pane minimize [--id ID|--tag TAG]
hollow-cli pane unminimize --id ID|--tag TAG
hollow-cli pane toggle-minimized
hollow-cli pane dock <left|right|top|bottom> [--scope global|workspace] [--ratio N] [--id ID|--tag TAG]
hollow-cli pane undock [--id ID|--tag TAG]
hollow-cli pane move <left|right|up|down> [--id ID|--tag TAG] [--amount N]
hollow-cli pane resize <left|right|up|down> [--id ID|--tag TAG] [--amount N]
hollow-cli pane bell [--id ID|--tag TAG] [--level info|warn|error|success] [--color #RRGGBB]
hollow-cli pane send-text <text> [--id ID|--tag TAG]
hollow-cli pane set-tag <tag> [--id ID|--tag TAG]
hollow-cli pane remove-tag <tag> [--id ID|--tag TAG]
hollow-cli pane set-tags [tag ...] [--id ID|--tag TAG]
```

### `program-status`

```sh
hollow-cli program-status set working --app demo --progress 25
hollow-cli program-status set blocked --id build --kind permission --message "Allow deploy?"
hollow-cli program-status get --pretty
hollow-cli program-status clear --id build
hollow-cli program-status clear
```

Same arguments and behavior as [native `program-status`](native.md#program-status).
Use `--pane ID` for the target pane; `--id TASK` identifies a status record,
not a pane. Default target is the calling pane (active pane if no caller ID).
Socket, file and OSC query transports all use the same host handler.
Mutations are silent on success; `get` prints JSON. Use `--envelope` for a reply.
The running host must be rebuilt/restarted with program-status support.

To test visible feedback, run inside Hollow and open mux navigator during sleep:

```sh
{
  hollow-cli program-status set working --app demo --progress 25
  hollow-cli program-status get --pretty
  sleep 20
  hollow-cli program-status set blocked --app demo --kind permission
  sleep 20
  hollow-cli program-status clear
}
```

`get` confirms whether reports reached the host even if no badge is visible.
Braces prevent an intermediate primary prompt from clearing running status.

### Other

```bash
hollow-cli focus <left|right|up|down>
hollow-cli scroll <top|bottom|page-up|page-down>
hollow-cli config reload
hollow-cli config theme <name>
hollow-cli run <cmd> [--domain NAME]
hollow-cli send-keys <keys> [--id ID|--tag TAG]
hollow-cli emit <channel> [payload-json]
hollow-cli notify <message> [--level info|warn|error|success] [--ttl MS] [--title TEXT]
```

## Examples

```bash
hollow-cli get current-pane
hollow-cli get workspaces
hollow-cli workspace new --cwd /repo --name repo
hollow-cli tab rename editor --index 1
hollow-cli pane split vertical --cmd "npm run dev"
hollow-cli send-keys "{Up}{Enter}"
hollow-cli send-keys "{Down}{Enter}" --id 2   # works on Lua panes too
hollow-cli focus left
hollow-cli scroll page-down
hollow-cli config reload
hollow-cli get htp echo '{"value":42}'
hollow-cli emit custom-channel '{"key":"value"}'
hollow-cli notify "Task complete" --level success --ttl 3000
```

## How it differs from `hollow cli …`

|                                 | `hollow-cli`                | `hollow cli …`         |
| ------------------------------- | --------------------------- | ---------------------- |
| Transport                       | host socket or OSC over tty | host command socket    |
| Needs a tty                     | only for OSC                | no                     |
| Needs shell integration sourced | no                          | no                     |
| Briefly owns terminal I/O       | only for OSC queries        | no                     |
| Best for                        | portable Python automation  | native host automation |

## See also

- [CLI index](README.md)
- [Native `hollow cli …`](native.md)
- [Shell integration](../../shell-integration.md) — overview
- [Shell integration recipes](../../shell-integration-recipes.md) — bash/zsh/fish/PowerShell helpers
- [HTP protocol](../../htp-protocol.md) — wire format
