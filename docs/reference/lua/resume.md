# `hollow.resume`

Use `hollow.config.set({ resume = ... })` to configure [program resume](../../program-resume.md).
Set the same options under `domains.<name>.resume` to override global values and individual trust rules.

| Field | Default | Meaning |
| --- | --- | --- |
| `enabled` | `true` | Collect and resume reports in persistent POSIX sessions. |
| `defaults` | `true` | Use built-in rules for programs that do not have a configured rule. |
| `allow_root` | `false` | Allow reports and resume for an owner running as root. |
| `trust` | `{}` | Rules keyed by the observed program's basename; `false` refuses a program. |

```lua
local match = hollow.resume.match
hollow.config.set({
  resume = {
    defaults = false,
    trust = {
      claude = {
        command = { "claude", "--resume", match.uuid },
        dir = "~/code",
        flags = { ["--model"] = { "keep", values = 1 }, ["--continue"] = "drop" },
      },
    },
  },
})
```

`command` matches the start of the reported argv word for word, including the executable as written.
Each word can be a literal, a list of alternatives, or a matcher; the first word must be a literal or list of literals.
`dir` restricts the working directory to a directory or list of directories on the session owner, with `~` expanded on that host.

Without `flags`, extra arguments refuse the report.
Each flag can be `"keep"`, `"drop"`, `"refuse"`, or `false` (equivalent to `"refuse"`).
`{ "keep", values = 1 }` or `{ "drop", values = 1 }` consumes a fixed number of values with the flag.
For `--flag=value`, the inline value counts as the first value.
Unknown flags, positional arguments after the command prefix, and the `--` separator refuse the report.

## Matchers

| Matcher | Accepts |
| --- | --- |
| `match.uuid` | A hyphenated hexadecimal UUID. |
| `match.id` | Letters, ASCII digits, and underscores, up to 128 bytes. |
| `match.name` | Letters, ASCII digits, underscores, dots, slashes, and hyphens, up to 128 bytes; no leading hyphen. |
| `match.any` | A nonempty word that does not start with a hyphen. |
| `match.under(dir)` | An existing canonical absolute path strictly below `dir` on the owner. |

Rules may remove words but cannot add or reorder them.
An unmatched or refused record is not executed.

## Recovery event

`workspace:resumed` reports `workspace_id`, `session_id`, and a `panes` array with `{ owner_pane_id, outcome }` for each pane.
The outcome is `shell_queued` for an automatically restarted shell, `placeholder` for a pane left waiting for Enter, `launch_queued` when the owner started a shell and handed it the approved command, or `launch_failed` when the owner could not prepare the approved launch.
Older owners that do not report outcomes produce `unknown`.
`launch_queued` does not mean the program started successfully; shell integration still needs to run it at the first prompt.
The event does not include command arguments.

`term:resume_record` reports live OSC 7577 decisions as `{ pane_id, action, reason? }` while the pane is attached.
`pane_id` is the GUI pane ID, and `action` is `accept`, `clear`, or `reject`.
Acceptance means the owner stored the report, not that the command passed Lua trust checks.
Ignored reports, including unauthenticated ones, do not emit this event.
The event never includes arguments, tokens, or the raw report.

`HollowPane.resume` is a read-only snapshot of the latest unattempted report still saved for that pane.
It contains `program`, `cwd`, and `time` (Unix seconds), and is `nil` when no record is available.
It describes the saved report, which may still be refused by recovery trust rules.
