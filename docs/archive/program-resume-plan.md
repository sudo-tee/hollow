# Program resume (OSC 7577) plan

Status: implementation history. See [Program resume](../program-resume.md) for the current behavior and setup.

## Goal

When a persistent session's owner dies, bring back the programs that were running in its panes, such as Neovim with its session file or a coding agent with its conversation.
Programs ask for this themselves through the [Program Resume Protocol](https://www.superlogical.com/rex/docs/build/program-resume.md) (OSC 7577).
Hollow decides whether to honour each request with Lua trust rules, modelled on [Rex resume rules](https://www.superlogical.com/rex/docs/customize/resume-rules.md).

Supporting the same protocol as Rex means existing integrations such as `nvim-osc7577` and `opencode-osc7577` work in Hollow without changes.

## Before implementation

- Persistent sessions keep processes alive only while the owner lives.
  An owner crash, a host reboot, or `wsl --shutdown` loses every process, which is exactly the case resume covers.
- The owner writes `<state>/hollow/sessions/<id>.json` (`id`, `revision`, `layout`, and panes `{id, spawn, title, cwd, exit}`) atomically with mode 0600 on every change (`saveState` in `src/agent/session_posix.zig`).
- Nothing reads that file back.
  [Persistent sessions](../persistent-sessions.md#crash-and-reboot) promises dead-pane placeholders after a crash or reboot, but that path is not implemented.
- `drainSignals` handles SIGTERM by calling `endSession` for every session, and `endSession` unlinks the state file.
  A clean system shutdown therefore deletes the very state a reboot restore needs.
- Each owner pane feeds its output through a headless ghostty terminal (`src/agent/session_vt.zig`).
  Ghostty does not recognize OSC 7577, so it can be caught with the `unknown_sequence` callback and `unknown_max_bytes`, with no ghostty patch.
  The callback sets `truncated` when a sequence overflows the buffer.
- The owner already tracks the foreground process (`tcgetpgrp` in `src/agent/pty.zig`) and prompt and command events (`src/agent/session_command.zig`).
- Shell integration (`shell-integration/*.sh|zsh|fish`) runs prompt hooks in persistent panes.

## Scope

v1 covers persistent sessions whose owner runs on POSIX hosts: Linux, WSL, and SSH domains.

Out of scope for v1:

- Native Windows owners (ConPTY), which have no process tree or tty checks to match.
- Non-persistent workspaces.
  Their processes end with the GUI, so there is nothing to resume.
- Detecting programs that never report, such as `ssh` or `htop` (Rex's `detect` rules).
  That is a follow-up that reuses the same trust rules and restore path.
- Restoring scrollback, terminal modes, shell variables, or stopped jobs.
  The protocol restores only the reported command.

## Flow

1. The owner spawns each pane's shell with a fresh `OSC7577_TOKEN`.
2. A program sends `OSC 7577 ; pid=…:time=…:argv=…:mac=… ST`.
   The owner's VT callback hands the body to a validator.
   Accepted reports update the pane's records, which `saveState` writes at once.
3. The owner dies.
   The state file survives with the layout, the per-pane metadata, and the records.
4. On the next launch, Hollow lists the host's sessions.
   A new owner reports sessions it found on disk but does not run as `recoverable`.
5. `session_restore.lua` asks the owner to recover each remembered session.
   For each pane with a record, Lua trust rules decide whether to resume it and which argv to run.
6. The owner rebuilds the layout.
   Panes with an approved record start a shell that runs the command at its first prompt.
   The other panes show dead-pane placeholders.

## Phase 0: crash and reboot recovery

Resume is useless until a session can come back at all, so this phase lands first and on its own.

- Keep state files when the owner ends for any reason other than an explicit kill.
  SIGTERM, SIGINT, and the host shutting down keep the file.
  Only `kill`, `kill-server`, closing the last pane, and the session's own deliberate end unlink it.
  Audit every path that calls `endSession`.
- Treat panes that die during shutdown as interrupted, not exited.
  A pane killed by SIGHUP or SIGTERM within a short window of the owner ending keeps its last good metadata instead of an exit code.
- When an owner starts, scan the state directory for session files that no live owner holds.
  Report them in `list` as `state = "recoverable"`, an additive field, so older clients ignore them.
  Bound the scan: 64 files, 1 MiB per file, strict JSON with known keys only.
  Discard and log files that fail to parse.
- Add a `recover` request that rebuilds a recoverable session from its file and returns the new live session.
  Recover at most once per file.
  The file is replaced by the live session's own file on success, and kept on failure so a later client can retry.
- `session_restore.lua` recovers remembered sessions that come back as `recoverable` and remaps its `sessions.json` entry when the ID changes.
  `domains.X.restore = false` also opts out of recovery.
- Recovered panes are dead-pane placeholders (`src/session/dead_pane.zig`) whose text says the host restarted.
  Enter respawns the pane's original `spawn` in its saved `cwd`.
- Expire recoverable files that nobody recovers after 30 days.

Exit criteria: kill the owner with SIGKILL and relaunch, and the layout returns with placeholders.
Then do the same after a WSL shutdown and a clean `systemctl reboot`.

## Phase 1: tokens and report parsing

### Token

- Generate the token in `spawnPane` from 32 bytes of `getrandom`, encoded as unpadded base64url, which gives 43 characters.
- Set `OSC7577_TOKEN` only in the pane's first process.
  Unset any inherited `OSC7577_TOKEN` along with the `HOLLOW_*` variables the owner already strips.
- Keep the token only in owner memory and in the upgrade handoff state, which already carries secrets such as PTY masters.
  Never write it to the session JSON, logs, traces, `get pane` output, or diagnostics.
- Generate a new token every time a pane's process starts, including dead-pane respawns and recovered panes.
- Do not set a token when the owner runs with euid 0, unless the domain opts in with `resume.allow_root = true`.

### Parser and validator

Add `src/agent/program_resume.zig`, a pure module with no I/O, mirroring the bounded design of `src/term/program_status.zig`.

- Enable `unknown_sequence` in `Vt.create` and `Vt.adopt`, with `unknown_max_bytes` set to 4096.
  The spec minimum is 2048 bytes for the whole sequence.
- The callback copies the OSC body into a bounded queue on `Vt` (8 reports, 4 KiB each), the same way the reply buffer works.
  Overflow drops new reports and counts them for diagnostics.
- Ignore truncated sequences and anything other than OSC 7577.
  Ignore the reserved `?` body.
- Validate in this order:
  1. The body ends with `:mac=` followed by 64 lowercase hex characters.
  2. `mac` equals SHA-256 of `<body before :mac=>:<token>`, compared in constant time.
  3. `time` is within 60 seconds of the clock and not earlier than the last accepted report for that pid.
  Reports that fail any of these checks are **ignored**: no record changes.
- Then parse strictly.
  Keys are unique, values match their character sets, base64 decodes with correct padding, decoded text is valid UTF-8 without control characters, and `argv` has 1 to 64 non-empty elements.
  Unknown keys are skipped unless `need` lists them.
  Hollow implements `pid`, `time`, `argv`, `cwd`, `clear`, `need`, and `mac`.
  A report that fails these checks is **rejected**, which removes every record for its pid.
- Reject an `argv[0]` that contains `=`, because the restore path runs the command through `env`.
- Record per-pid last accepted times in a bounded map (64 per pane) so replays are caught.

Tests cover the spec's valid and invalid examples, ignore versus reject, replays, clock skew, truncation, limits, `need`, and `clear`.

## Phase 2: records

### Validation against the process

On Linux, read `/proc/<pid>/stat` and `/proc/<pid>/status`.
Reject the report unless the pid:

- is alive and has the owner's uid,
- has the pane's PTY as its controlling terminal, and
- is the pane's first process or one of its descendants (walk `ppid`, at most 64 steps).

Store the pid's start time (`/proc/<pid>/stat` field 22) with the record.
A pid with a different start time is a different process.

### Store

Each pane keeps up to 8 records, keyed by pid:

- `pid`, `start_time`, `argv`, `cwd`, and `time`,
- `ancestors`: the pids and start times between the pane's first process and the owner, which drive record choice,
- `exited_at`, which is null while the process runs.

An accepted report replaces that pid's record.
`clear=1` removes it.
If the pane is full, drop the record whose process exited first, then the oldest.

Fill `cwd` from the report, else from `/proc/<pid>/cwd` read when the report is accepted.
Never use OSC 7 in v1.

### Lifetime

- Poll the pids of a pane's records about once a second, and only while the pane has records.
  Mark `exited_at` when a pid is gone or its start time changed.
- Remove a record 2 seconds after `exited_at` while the owner is still alive.
  If the owner dies inside that window, the record survives and counts as still running.
- Closing a pane deliberately, or killing the session, discards its records.
  Quitting the GUI, detaching, owner crashes, and host shutdown keep them.
- RIS, DECSTR, the alternate screen, erasing the display, and OSC 133 never touch records.

### Persistence

- `saveState` writes the records with each pane, and saves on every record change, still atomic and 0600.
- Bound the records to 64 KiB per session file.
- The upgrade handoff carries records, last-time maps, and tokens, so an in-place owner upgrade changes nothing.

## Phase 3: running the command on restore

### Record choice

- Drop records whose process had exited for more than 2 seconds when the owner last saved.
- Drop records owned by a different uid than the recovering owner.
- Drop records whose `cwd` came from the report and no longer exists.
- Prefer an ancestor's record over its descendants' records.
  Among unrelated records, take the one that was in the foreground when last observed, then the newest.
- Resume at most one record per pane.

### Execution

The command runs as the foreground job of the user's interactive shell, after startup files, at the first prompt.

- The owner writes argv as NUL-separated bytes to `<state>/hollow/resume/<random>.argv`, 0600, and passes the path as `HOLLOW_RESUME_FILE`.
- The owner starts the pane's normal shell in the record's `cwd`.
- Shell integration unsets `HOLLOW_RESUME_FILE` as soon as it loads, so child processes never see it.
  At the first prompt it reads the file into an array, deletes the file, and runs `env -- "${argv[@]}"`.
  `env` makes the program found on `PATH` run, never a function, alias, or builtin, and the arguments are never parsed by the shell.
  Bash and zsh read the file with `read -d ''`, and fish with `string split0`.
- If the file is still there when the owner sees the shell's second prompt, or after 15 seconds, the owner deletes it and shows a notice that the pane needs shell integration to resume.
- Mark the record `attempted` and save before starting the shell.
  A record that was already attempted is never run again, so a command that crashes the host does not loop.
- After the resume, the record belongs to the new process until it reports, sends `clear`, or the shell gets the foreground back.

## Phase 4: trust rules, Lua API, and events

Workspace policy stays in Lua, so the owner only reports records and runs what Lua approves.

### Config

```lua
hollow.config.set({
  resume = {
    enabled = true, -- default; persistent sessions only
    defaults = true, -- built-in rules
    trust = {
      nvim = {
        command = { "nvim", "-S", hollow.resume.match.under("~/.local/state/nvim") },
      },
      claude = {
        command = { "claude", "--resume", hollow.resume.match.uuid },
        flags = { ["--model"] = { "keep", values = 1 }, ["--continue"] = "drop" },
        dir = "~/code",
      },
    },
  },
})
```

- `command` matches the start of argv word for word.
  The matchers are `uuid`, `id`, `name`, `under(dir)`, and `any`.
- `flags` sets each flag to `"keep"`, `"drop"`, or `"refuse"` (or `false`).
  A flag the rule does not list refuses the record.
  Without `flags`, the rule trusts its command and nothing after it.
- `dir` limits the directories the program may resume in.
- The record must pass the program check: `argv[0]` must be the program the process ran, comparing basenames and allowing `node <script>` style launchers.
- Built-in rules for v1 cover `nvim -S`, `opencode`, `claude --resume`, and `codex resume`.
- Per-domain overrides go under `domains.X.resume`, including `enabled` and `allow_root`.

### Decision

- `session_restore.lua` gets each pane's chosen record (program, argv, cwd) with the recoverable session.
  It returns an approved argv or nothing for each pane.
- The owner accepts an approved argv only if it is a subsequence of the record's argv, so rules can drop flags but never add words.
- Records that no rule trusts appear in the dead-pane placeholder as an escaped, truncated preview, with a key that resumes them once.
  The default is not to run them.

### API and events

- `hollow.resume.match` for the matchers, with typings in `types/hollow.lua`.
- `HollowPane.resume`: a read-only snapshot `{program, cwd, time}` with no argv, because argv can hold secrets.
- `hollow cli get pane --resume` prints the full record for debugging.
- An event `term:resume_record` fires on accept, clear, and reject, and `workspace:resumed` fires after recovery with per-pane outcomes.
- Session diagnostics trace ignored and rejected reports with a reason, never the body.

## Phase 5: docs and ecosystem

- A guide, `docs/program-resume.md`, linked from `docs/README.md`: what resumes, trust rules, the shell integration requirement, and debugging.
- Rewrite the "Crash and reboot" sections of `docs/persistent-sessions.md` and `docs/persistent-sessions-guide.md` to match what ships.
- A `docs/reference/lua/` entry for `hollow.resume` and the config keys.
- Check `nvim-osc7577` and `opencode-osc7577` against Hollow end to end.

## Security

The protocol's threat model applies unchanged.
Displayed text and remote programs cannot create records, because they do not know the token.
Programs running as the same user are trusted, because they can already read the token.

Hollow adds these rules:

- No token for elevated owners unless the user opts in, and no records resumed as a different user.
- Trust rules gate every resume, and Lua can only remove words from a record's argv.
- Records, resume files, and session files are 0600 in a 0700 directory.
- The token never leaves owner memory and the handoff channel, and is never forwarded to the GUI.
  `OSC7577_TOKEN` is stripped from inherited environments, including SSH domains' login environment.
- The resume file is read once and deleted, and its path variable is unset before startup files can pass it on.
- The command is never built as shell text.
- A failed resume is not retried.

## Tests

- `program_resume.zig` unit tests: parser, mac, time window, replay, limits, and ignore versus reject.
- Owner tests in `src/agent/session_test.zig` (they need `HOLLOW_TEST_AGENT`): token is set and unique per spawn, inherited tokens are stripped, a valid report creates a record, a report from a foreign pid is rejected, the exit grace window, `clear`, and handoff keeps records.
- Recovery tests: SIGKILL the owner, start a new one, and check `list` reports `recoverable`, `recover` rebuilds the layout, `attempted` stops a second run, and SIGTERM no longer deletes state.
- Shell tests for bash, zsh, and fish: arguments such as `$(reboot)`, `a; b`, empty-looking words, and spaces arrive unchanged, and a function named like the program does not run.
- Lua tests in `src/lua/tests/test_resume.lua`: matchers, flag filtering, `dir`, built-in rules, and the subsequence rule.

## Decisions

1. Resume is on by default, with the built-in rules, for persistent sessions only.
   Non-persistent workspaces never get tokens or records.
2. Recoverable files expire after 30 days.
3. Resume requires shell integration.
   Hollow does not fall back to running the command as the pane's first process, because that duplicates the restore path for little gain.
   A pane without shell integration shows the notice from Phase 3 and keeps its shell.
4. `wsl --shutdown` delivers SIGTERM to the owner, so keeping state files on SIGTERM (Phase 0) covers it.
   Writing state on every change still covers owners that die without a signal.

## Open questions

1. When a program reported a command but no trust rule allows it, should the dead-pane placeholder offer a key that runs it once, or should the record only show up in diagnostics?
   A key is convenient, but it lets any same-user program put a command one keypress away.
