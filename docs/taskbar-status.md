# Windows taskbar status badges

The Hollow taskbar icon shows the highest-priority [Program Status] report.
It includes reports from every pane in the window, even in background workspaces.

[Program Status]: reference/lua/term.md#program-status-osc-7501

| Priority | Status | Badge |
| --- | --- | --- |
| 1 | Error | Red cross |
| 2 | Blocked | Amber exclamation mark |
| 3 | Working | Three white dots on blue |
| 4 | Done | Green check mark |

Idle reports do not show a badge.
Clearing the top report or closing its pane reveals the next badge, if any.
Windows displays these overlays when the taskbar is configured to show them.

To see the badge from a shell in Hollow, report `blocked`, then clear it:

```sh
{
  hollow cli program-status set blocked --app demo
  sleep 10
  hollow cli program-status clear
}
```

Run the block as a single command to avoid a shell prompt clearing the status.

## Sounds

Windows sound cues are off by default.
In `init.lua`, enable either or both:

```lua
hollow.config.set({ bell = { audible = true } })
hollow.activity.setup({ audible = true })
```

The bell plays a soft tap on terminal BEL (`printf '\a'`).
Activity Center cues play for new notifications and program status that reach
the inbox:

| Cue | Event | Bundled sound |
| --- | --- | --- |
| `notification` | New notification | Two-note chime |
| `done` | Program reports success | Rising three-note chime |
| `error` | Program reports an error | Soft descending pair |
| `question` | Program is blocked on a question | Two spaced, rising tones |
| `blocked` | Program is blocked for any other reason | One low, soft tone |

Add `audible` to your existing `hollow.activity.setup` call if you use task rules.
Progress updates, repeated reports, and activity restored on reload stay silent.
Hollow rate-limits playback across panes.

Set `sound_path` to the Windows path of a WAV file for the terminal bell.
For Activity Center, set `sound_paths` to customize individual cues:

```lua
hollow.config.set({
  bell = { audible = true, sound_path = "C:/Sounds/bell.wav" },
})
hollow.activity.setup({
  audible = true,
  sound_paths = {
    done = "C:/Sounds/done.wav",
    error = "C:/Sounds/error.wav",
    question = "C:/Sounds/question.wav",
  },
})
```

If a configured file cannot be played, the cue is silent.
Set `bell.sound_path = false` in `hollow.config.set` to restore the bundled bell.
Activity Center uses a cue's bundled sound when no override is set.
Set `sound_path` in `hollow.activity.setup` to use one fallback WAV for all cues.
Existing `sound` settings still work as a fallback for `sound_path`.
