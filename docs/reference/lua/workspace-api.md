# `hollow.workspace`

Workspace bootstrap specs: load JSON, open a workspace, and round-trip
the current state.

For the higher-level switcher (open workspaces + discovery + caching)
see [`hollow.ui.workspace`](workspace.md).

## Functions

```lua
hollow.workspace.bootstrap(spec, opts?)               -- open from a spec
hollow.workspace.load(path)                           -- load JSON from disk
hollow.workspace.load_host(host, path, opts?)          -- promise: bounded read-only host JSON
hollow.workspace.load_and_bootstrap(path, opts?)      -- load + bootstrap
hollow.workspace.export_current()                      -- current state as spec
hollow.workspace.export_to(path)                      -- write to disk
hollow.workspace.project_local_path(dir?)             -- path to .hollow/workspace.json
hollow.workspace.resolve_auto_bootstrap_path()        -- for the active cwd
hollow.workspace.auto_bootstrap()                      -- run auto-bootstrap
hollow.workspace.bootstrap_project(dir?, domain?)      -- load project-local layout
hollow.workspace.bootstrap_project_async(dir?, domain?) -- promise: host-native project/default layout
```

## Persistent-session discovery

```lua
hollow.workspace.session_kind(domain)
hollow.workspace.persist_domains()
hollow.workspace.sessions.remote_entries(domain)
hollow.workspace.sessions.recover(id, opts, expected_host?)
hollow.workspace.sessions.forget(domain, id)
hollow.workspace.sessions.clear_notice()
```

`session_kind` resolves the kind of host for a domain from configuration.
It returns a kind such as `"local"`, `"wsl"`, or `"ssh"`, or `nil` if the kind
cannot be resolved for persistent sessions.
It does not check whether the domain has persistence enabled or probe the host.
`persist_domains` lists the configured `persist = true` domains with a resolved
kind as `{ name, kind }` records sorted by name.

`remote_entries` returns remembered sessions for one remote domain that
participates in restore.
It reads the local restore record without contacting the host.
Use [`hollow.term.restore_sessions`](term.md#remembered-sessions) to reconnect.
`recover` attaches one recoverable session using the configured program resume
policy.
When `expected_host` is supplied, only candidates from that owner are eligible
for program resume.
`forget` removes a restore record without ending the session or closing a pane.
Passing `nil` for `domain` removes the matching ID from every domain.
`clear_notice` dismisses the notification about remembered remote sessions.

## Discovery operations for plugins

`hollow.workspace.discovery.descriptors` normalizes discovery sources, adapts
legacy paths and items, and emits deduplicated warnings for invalid sources.
`discovery.hosts.prepare(sources)` resolves eager connections for a source
snapshot; clients control when to request remote discovery.
`discovery.hosts.acquire(spec)` returns a host promise and a release callback.
Call release when finished, including on failure.
`discovery.hosts.retry(spec?)` clears failed connection state for explicit
retry.
`discovery.hosts.identity` makes a stable key for descriptor data, and
`discovery.hosts.revision` reports host-pool changes within the Lua runtime.
`discovery.git.read(host, dir)` reads the project's `.git/HEAD` through the host.

`hollow.workspace.prompts` provides create and rename prompts and closes an
open workspace without involving discovery.
`hollow.workspace.project_on_complete(cwd, domain)` returns a completion
callback that loads a project layout after successful workspace admission.
`hollow.workspace.set_color_resolver(fn)` installs the workspace color hook.

## Bootstrap spec

`load_host` uses the same `hollow.host` filesystem API for local or remote reads,
preserves path bytes and returns a cancellable promise. `opts.max_bytes` defaults
to 1 MiB (maximum 1 MiB); oversized/invalid documents reject rather than truncate.
It never probes local paths, runs commands or creates panes. Remote pane/domain
policy must be chosen separately before calling `bootstrap`; loading a spec does
not authorize its commands. Existing synchronous local loading is unchanged.
See [host API](host.md#read-only-workspace-loading).

```json
{
  "name": "my-project",
  "tabs": [
    {
      "name": "editor",
      "panes": [
        { "cwd": ".", "command": "nvim", "main": true }
      ]
    },
    {
      "name": "backend",
      "layout": "vertical",
      "panes": [
        { "cwd": "server", "command": "npm run dev" },
        { "cwd": "server", "command": "npm test --watch", "size": 0.25 }
      ]
    }
  ]
}
```

Shape:

```lua
HollowWorkspaceBootstrapSpec = {
  name = string | nil,
  tabs = HollowWorkspaceBootstrapTab[],
}

HollowWorkspaceBootstrapTab = {
  name = string | nil,
  layout = "horizontal" | "vertical" | nil,
  panes = HollowWorkspaceBootstrapPane[],
}

HollowWorkspaceBootstrapPane = {
  lua = string | nil,         -- registered GUI Lua factory instead of a terminal
  args = table | nil,         -- copied JSON factory args
  title = string | nil,       -- Lua pane title override
  tags = string[] | nil,
  cwd = string | nil,
  domain = string | nil,
  command = string | nil,
  command_mode = "send" | "spawn" | nil,
  close_on_exit = boolean | nil,
  floating = boolean | nil,
  minimized = boolean | nil, -- implies floating; start as a pill
  split_from = integer | nil, -- index of an earlier floating pane in this tab
  fullscreen = boolean | nil,
  hidden = boolean | nil,     -- created, then hidden after the tab is built
  x = number | nil, y = number | nil,
  width = number | nil, height = number | nil,
  size = number | nil,        -- ratio of additional panes
  direction = "horizontal" | "vertical" | nil,
  edge = "left" | "right" | "top" | "bottom" | nil, -- terminal panes only
  main = boolean | nil,       -- or `default`
  default = boolean | nil,
}
```

### Lua pane leaves

Register a factory in the GUI config with
[`hollow.ui.pane.register`](ui.md#factories-and-persistence), then reference it
in the same layout as terminal leaves:

```json
{
  "name": "Tools",
  "tabs": [{
    "name": "Tasks",
    "panes": [
      { "lua": "tasks", "args": { "title": "Build" }, "main": true },
      { "lua": "tasks", "args": { "title": "Tests" }, "size": 0.4 }
    ]
  }]
}
```

Lua leaves use `direction`, `size`, `main`, `tags`, floating bounds and
`fullscreen`, but do not launch terminal commands. Lua-first tabs/workspaces
are created directly without temporary PTYs. With no `replace_current`, a
Lua-first bootstrap adds a tab and preserves the existing tab. The
`kind = "lua", module = "tasks"` spelling is also accepted.

`load`/`load_host` only read JSON; they do not invoke factories. Bootstrap
requires registered factories and valid bounded JSON args; unknown factories
raise an error rather than launching a terminal. Treat bootstrap as executable
configuration: factories may have effects, just as terminal leaves may run
commands. Loading an untrusted layout does not authorize bootstrapping it.

Export includes named Lua leaves with creation args, titles, tags, focus, split
ratios, floating geometry, minimized state, edge placement and hidden state. A pane is exported
with `edge` only while it is still docked to the window edge it was created on;
bootstrap creates edge panes after the ordinary tiled panes, in order, so
each wraps the tiled layout again. Hidden panes (terminal or Lua) are
still created and run; bootstrap hides them only after every pane in the tab
exists, so split order and ratios match the export. A hidden pane cannot take
focus, so `hidden` wins over `main`. It omits anonymous Lua panes and tabs left empty
by their omission. Neither functions nor live Lua state are serialized. File
bootstrap creates new IDs; config reload instead keeps IDs/layout and rebuilds
owners. Tiled workspace layouts remain linear.
See [example layout](../../examples/lua-pane-workspace.json).

### Floating and minimized panes

Set `"floating": true` on a terminal or named Lua pane to give it its own floating frame.
Use `x`, `y`, `width`, and `height` for normalized bounds within the tab.
Set `"minimized": true` to start the pane as a pill; it implies `floating`.
Minimized panes are created normally and collapsed after the workspace is built.
If a pane is both hidden and minimized, it starts hidden.
Export preserves floating bounds and minimized state for both pane kinds.
Export also preserves shared floating frames and their internal split directions and ratios.
An exported `split_from` refers to the one-based index of an earlier pane to split inside its floating frame.
The child pane's `direction` and `size` describe the new split.

```json
{
  "tabs": [{
    "panes": [
      { "cwd": ".", "main": true },
      { "cwd": ".", "command": "htop", "minimized": true, "width": 0.5, "height": 0.5 },
      { "cwd": ".", "split_from": 2, "direction": "vertical", "size": 0.35 }
    ]
  }]
}
```

## Behaviour in v1

- File format is JSON.
- Project-local files live at `.hollow/workspace.json`.
- Global named layouts resolve under the user config dir at
  `layouts/<name>.json`.
- Relative `cwd` values resolve against the project root for
  `.hollow/workspace.json`.
- `size` maps to split `ratio` for additional panes in a tab.
- Exported additional panes preserve their current split `direction` and `size` ratio.
- One pane may set `main: true` (or `default: true`) to receive
  focus after bootstrap.
- Tiled panes use linear splits; shared floating frames can use nested splits.

## Examples

Load and bootstrap manually:

```lua
local spec = hollow.workspace.load("/path/to/.hollow/workspace.json")
hollow.workspace.bootstrap(spec, { base_dir = "/path/to" })
```

Bootstrap from a known name:

```lua
hollow.workspace.bootstrap({
  name = "scratch",
  tabs = { { panes = { { cwd = "/tmp" } } } },
})
```

Export the current workspace:

```lua
hollow.workspace.export_to("/tmp/workspace.json")
```

Load a project-local layout into a newly created workspace:

```lua
hollow.workspace.bootstrap_project("/path/to/project")
```

Auto-bootstrap (called by Hollow at startup when
`config.workspace.auto_bootstrap = "always"`):

```lua
hollow.workspace.auto_bootstrap()
```

The lookup order is the project-local `.hollow/workspace.json` rooted
at the active pane cwd, then `config.workspace.default_layout`.

Workspace-switcher opens use `bootstrap_project_async`: project layouts are read
through the terminal domain's configured host using guest-native paths, without
WSL UNC conversion. The domain defaults to the active pane's domain. Connections
are shared with workspace discovery when descriptors match. Global default layouts
are read through the client-local filesystem worker only after the project layout
is absent; host connection failures do not fall back to local project paths.
The promise resolves `true` after starting bootstrap, or `false` if
neither layout exists or the active workspace/pane changed before loading finished.
Invalid layouts and I/O errors reject. WSL opens still wait for shell cwd resolution
where configured. The older synchronous `bootstrap_project` and startup/export
helpers remain unchanged; use the asynchronous API for host-backed project loading.

## See also

- [Configuration](../../configuration.md#workspace-bootstrap)
- [`hollow.ui.workspace`](workspace.md) — switcher and discovery
- [Plugin authoring](../../examples/plugin-authoring.md)
