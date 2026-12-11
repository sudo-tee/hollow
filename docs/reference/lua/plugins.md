# `hollow.plugins`

Declare, autoload, and update plugins.

For the conceptual model see [Plugins](../../plugins.md).
For a working example see
[`examples/plugins/hollow-spirit`](../../../examples/plugins/hollow-spirit).

## Functions

```lua
hollow.plugins.setup(config?)   -- install + autoload + call setup()
hollow.plugins.sync()           -- git pull --ff-only for external git plugins
hollow.plugins.list()           -- plugin status records
```

## `setup`

```lua
hollow.plugins.setup({
  bundled = {
    activity_center = { enabled = false },
    workspace_switcher = { opts = { cache_ttl_ms = 5000 } },
  },
  plugins = {
    "user/repo",                                                -- github short form
    { "user/repo", opts = { ... } },                            -- with opts
    "https://gitlab.com/user/repo",                             -- any git URL
    "~/my-local-plugin",                                        -- local path (~)
    { "/absolute/path/to/plugin", opts = { ... } },             -- local absolute
  },
})
```

The `bundled` table is keyed by bundled plugin ID. Each value accepts
`enabled` (default `true`) and `opts` (passed to that plugin's required
`setup(opts)` entrypoint).
Disable `activity_center` to remove the Activity Center UI and its default keys
while keeping the [core activity API](activity.md).
Disable `workspace_switcher` to use the basic open-workspace picker.
See [Workspace Switcher](workspace.md) for its options and fallback.

External `plugins` specs retain their existing behavior and load immediately
when `setup` is called. Bundled configuration takes effect at boot and on
configuration reload: enabled bundled entrypoints load after user config and
before default keymaps.

A call with only `bundled` keeps the most recent external plugin list.
A call with only `plugins` keeps the most recent bundled settings.

For each external entry, the loader:

1. Normalizes the spec (path, source, opts, url).
2. For git specs: clones into `data_dir()/plugins/<repo>` if missing.
3. Prepends the plugin's `lua/` to `package.path`.
4. Sources every `hollow_plugin/*.lua` file.
5. Calls `M.setup(opts)` on the module named by the last path
   component, if it exists.

## `list`

`hollow.plugins.list()` returns an array of records.
Bundled entries are listed once Hollow has processed them during startup.

| Field | Type | Meaning |
| --- | --- | --- |
| `id` | `string` | Plugin identifier. |
| `source` | `"bundled"`, `"git"`, or `"local"` | Where the plugin comes from. |
| `enabled` | `boolean` | Whether the plugin is configured as enabled. |
| `status` | `loaded`, `disabled`, `error`, or `missing` | Load state. |
| `error` | `string?` | Error information when loading failed. |

`missing` indicates a missing local plugin directory.
`error` indicates a failed install or an error during loading or setup.

## `sync`

```lua
hollow.plugins.sync()
```

For each external git plugin with a `.git` directory, runs
`git pull --ff-only --recurse-submodules` and logs the result.
Bundled plugins are embedded with Hollow and are skipped.
Restart Hollow to pick up new code.

## Plugin layout

```text
my-plugin/
  lua/                       -- added to package.path
    my-plugin/
      init.lua               -- exposes M.setup(opts) if configurable
  hollow_plugin/             -- autoloaded
    my-plugin.lua            -- or hollow_plugin/my-plugin/init.lua
```

- `lua/` is for on-demand `require()`.
- `hollow_plugin/` is for keymaps, event listeners, command
  registration. Sourced unconditionally in alphabetical order.
- `setup()` is optional.

Bundled plugins live under `plugins/<id>/` in the Hollow source tree.
Their `lua/<id>/init.lua` entrypoint must return a module with `setup(opts)`.
`zig build test-lua` runs `test_*.lua` files under each plugin's `tests/`.
In a source checkout, config reload picks up edits to existing plugin modules.
Adding or removing a module requires a rebuild, which `./dev.sh` detects.

## Errors and recovery

| Situation | Behaviour |
| --- | --- |
| Git clone fails | Logged, plugin skipped, others continue |
| External `hollow_plugin/*.lua` errors | Logged, next file still loads |
| Bundled `hollow_plugin/*.lua` errors | Logged, other plugins still load |
| External entrypoint module is absent | Skipped (plugin may be autoload-only) |
| Entrypoint load or `setup()` throws | Logged, other plugins still load |
| Local path missing | Logged, plugin skipped |

## Out of scope (v1)

- Package manager UI
- Plugin-to-plugin dependency declarations
- Lazy loading
- Version pinning (`tag`, `commit`)
- Lockfiles

## See also

- [Plugins](../../plugins.md) — guide
- [Plugin authoring](../../examples/plugin-authoring.md) — a complete walkthrough
- [`hollow.fs`](fs.md) — `data_dir`, `glob`, `mkdir_p`
