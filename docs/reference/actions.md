# Built-in keymap actions

The runtime ships a fixed set of action names you can pass as a string
to `hollow.keymap.set(chord, "name", ...)`.
They are defined in
[`src/lua/hollow/actions.lua`](../../src/lua/hollow/actions.lua).

The full list, grouped by intent:

## Panes

| Action | What it does |
| --- | --- |
| `split_vertical` | Split the active pane vertically |
| `split_horizontal` | Split the active pane horizontally |
| `split_vertical_in_domain` | Split the active pane vertically with a domain picker |
| `split_horizontal_in_domain` | Split the active pane horizontally with a domain picker |
| `create_floating_pane` | Create a new floating pane |
| `maximize_pane` | Toggle pane maximize (covers the tiled area) |
| `toggle_pane_minimized` | Minimize the active floating frame or restore the last minimized one |
| `toggle_pane_floating` | Toggle the active pane between floating and tiled |
| `float_pane` | Make the active pane floating |
| `tile_pane` | Return a floating pane to the tiled layout |
| `select_minimized_pane` | Select a minimized floating frame with the keyboard |
| `close_pane` | Close the active pane |
| `respawn_pane` | Restart the exited process of the active persistent pane, keeping its screen |

## Focus

| Action | What it does |
| --- | --- |
| `focus_pane_left` | Focus the pane to the left |
| `focus_pane_right` | Focus the pane to the right |
| `focus_pane_up` | Focus the pane above |
| `focus_pane_down` | Focus the pane below |

## Move

| Action | What it does |
| --- | --- |
| `move_pane_left` | Move the active pane left (or nudge a floating pane) |
| `move_pane_right` | Move the active pane right |
| `move_pane_up` | Move the active pane up |
| `move_pane_down` | Move the active pane down |

## Resize

| Action | What it does |
| --- | --- |
| `resize_pane_left` | Resize the active pane's left edge left |
| `resize_pane_right` | Resize the active pane's right edge right |
| `resize_pane_up` | Resize the active pane's top edge up |
| `resize_pane_down` | Resize the active pane's bottom edge down |

## Tabs

| Action | What it does |
| --- | --- |
| `new_tab` | Open a new tab |
| `new_tab_in_domain` | Open a new tab with a domain picker |
| `close_tab` | Close the active tab |
| `next_tab` | Focus the next tab |
| `prev_tab` | Focus the previous tab |
| `rename_tab` | Rename the active tab |

## Workspaces

| Action | What it does |
| --- | --- |
| `new_workspace` | Create a new workspace |
| `restore_sessions` | Reattach remembered persistent sessions, including SSH ones |
| `save_workspace` | Save the current workspace layout to the project directory |
| `workspace_switcher` | Open the workspace switcher picker, including persistent sessions not open in this window |
| `create_workspace` | Create a workspace via the input prompt |
| `rename_workspace` | Rename the active workspace |
| `close_workspace` | Close the active workspace |
| `next_workspace` | Switch to the next workspace |
| `prev_workspace` | Switch to the previous workspace in list order |
| `last_workspace` | Jump back to the last workspace you used with `<leader>b` |

Press **Ctrl+Space**, release, then press **b** to switch back. Repeat to
alternate between two projects. Hollow remembers the last 32 workspace IDs
in this window, skips closed workspaces and does nothing if there's nowhere
to go back to. Reloading the Lua runtime clears this history.

## Clipboard

| Action | What it does |
| --- | --- |
| `copy_selection` | Copy the current selection |
| `paste_clipboard` | Paste from the clipboard |
| `allow_clipboard_read` | Confirm one clipboard snapshot read for the focused pane; retry within 30 seconds |
| `revoke_clipboard_read` | Revoke the focused pane's pending clipboard read approval |
| `quick_select` | Open visible links or copy matched text by keyboard hint |
| `quick_select_copy` | Copy any visible quick-select match by keyboard hint |

## Scrollback

| Action | What it does |
| --- | --- |
| `scrollback_line_up` | Scroll the active pane up one line |
| `scrollback_line_down` | Scroll the active pane down one line |
| `find_panes` | [Search pane screens across workspaces](../find.md#find-a-pane-across-workspaces) with `<leader>F` |
| `scrollback_page_up` | Scroll the active pane up one page |
| `scrollback_page_down` | Scroll the active pane down one page |
| `scrollback_top` | Scroll the active pane to the top |
| `scrollback_bottom` | Scroll the active pane to the bottom |
| `prompt_jump_prev` | Jump to the previous prompt in scrollback |
| `prompt_jump_next` | Jump to the next prompt in scrollback |

## Copy mode

The `find` action opens an independent live literal [Find bar](../find.md);
it does not enter copy mode or change copy-mode search semantics.

Bind these with `{ mode = "copy_mode" }`. See [Copy mode](../copy-mode.md).

| Action | What it does |
| --- | --- |
| `copy_mode` | Enter copy mode |
| `copy_mode_search` | Open the search prompt in copy mode |
| `copy_mode_exit` | Exit copy mode |
| `copy_mode_move_left` | Move cursor one cell left |
| `copy_mode_move_right` | Move cursor one cell right |
| `copy_mode_move_up` | Move cursor one line up |
| `copy_mode_move_down` | Move cursor one line down |
| `copy_mode_line_start` | Move to line start |
| `copy_mode_line_end` | Move to line end |
| `copy_mode_page_up` | Move up one page |
| `copy_mode_page_down` | Move down one page |
| `copy_mode_top` | Jump to the top |
| `copy_mode_bottom` | Jump to the bottom |
| `copy_mode_begin_selection` | Begin a normal selection |
| `copy_mode_begin_block_selection` | Begin a block selection |
| `copy_mode_clear_selection` | Clear the current selection |
| `copy_mode_copy_selection` | Copy selection and exit copy mode |
| `copy_mode_search_next` | Jump to the next search match |
| `copy_mode_search_prev` | Jump to the previous search match |

## Misc

| Action | What it does |
| --- | --- |
| `command_palette` | Open the command palette |
| `command_line` | Run an action or `=Lua` in a compact bottom prompt (default `<leader>c`); see [Command line](../command-line.md) |
| `activity_center` | Open the inbox (`<leader>a`, `<C-S-.>`) |
| `command_history` | [Browse completed shell commands](../command-history.md) after opting in |
| `clear_command_history` | Clear this window’s optional command history |
| `notification_history` | Open session activity history (`<leader>h`) |
| `mux_navigator` | Navigate workspaces, tabs, and panes (`<leader>n`) |
| `attention_navigator` | Open the existing pane-attention filter |
| `reload_config` | Reload configuration |
| `font_size_increase` | Increase font size by 0.5 |
| `font_size_decrease` | Decrease font size by 0.5 |
| `font_size_reset` | Reset font size to the default |

The [Activity Center plugin](lua/activity.md) provides `activity_center` and
`notification_history` when enabled.

## Recent actions

Press **Ctrl+Space**, release, then press **p**. With the search box empty,
the palette puts up to five recently used actions at the top. Choosing one
again moves it to the front. Each appears once. Start typing to search the
usual categories, or clear the query to see Recent again.

Only successful palette invocations count. An action that reports failure
or returns `false` stays out of the list. Asynchronous work can still fail
after an action returns. Custom pickers and keyboard shortcuts leave the
order alone. The palette saves only action names and restores the list across
restarts and configuration reloads.

## Debug actions

| Action | Description |
| --- | --- |
| `toggle_layout_inspector` | Toggle Clay's inspector for the active layout surface (`ui.layout.debug`) |
| `lua_repl` | Open the Clay Lua console in the live runtime (default `<leader>l`); see [Lua REPL](../lua-repl.md) |
| `lua_repl_dock` | Toggle the Lua REPL docked in a split [Lua pane](lua/ui.md#lua-panes) |
| `toggle_grid_inspector` | Toggle Clay's inspector for bars, sidebar and panes (`ui.layout.debug_grid`) |
| `inspector_wider` | Widen the inspector panel by 100 px (`ui.layout.debug_width`) |
| `inspector_narrower` | Narrow the inspector panel by 100 px |

## Custom actions

There are two ways to define custom actions.

### Register a named action

Use `hollow.action.register()` to add a named action that appears in
the command palette and can be bound to a key chord:

```lua
hollow.action.register("project_status", {
  run = function() hollow.ui.notify.info("Project ready") end,
  desc = "Show project status",
  category = "user",
  available = function(ctx) return ctx.pane ~= nil end,
  keys = { "<leader>p" },
})
```

The spec accepts these fields:

| Field | Type | Default | Description |
| --- | --- | --- | --- |
| `run` | `fun()` | required | Function to call when the action is triggered |
| `desc` | `string?` | `""` | Human-readable description shown in the command palette |
| `category` | `string?` | `"general"` | One of `"tab"`, `"pane"`, `"workspace"`, `"window"`, `"scroll"`, `"copy_mode"`, `"general"`, `"user"` |
| `workspace_targetable` | `boolean?` | `false` | If `true`, the command palette prompts for a target workspace before running |
| `available` | `fun(ctx: HollowActionContext): boolean` | always available | Fast, synchronous context check; unavailable actions are hidden from the palette |
| `keys` | `string[]?` | `{}` | Default chords for this action; explicit user bindings take precedence |
| `arguments` | `HollowShapeSchema?` | none | Opt-in schema for named arguments; see below |

### Typed arguments and invocation results

Actions can opt into a named argument table without changing their callback
signature or registration namespace:

```lua
local z = hollow.shape

hollow.action.register("project_message", {
  desc = "Show project message",
  category = "user",
  arguments = z.strict_object({
    text = z.string():default("Project ready"),
    count = z.integer():min(1):default(1),
  }),
  run = function(args)
    local ctx = hollow.action.context()
    hollow.ui.notify.info(args.text)
    return { origin = ctx.origin, count = args.count }
  end,
})

hollow.keymap.set("<leader>p", "project_message", {
  args = { text = "Build ready", count = 2 },
})

local result = hollow.action.invoke("project_message", { text = "Ready" }, {
  origin = "lua",
  caller = { pane_id = 101 },
})
-- result.success == true; result.status == "ok"
-- result.value == { origin = "lua", count = 1 }
```

[`hollow.shape`](lua/shape.md) provides composable schemas: primitives, nested
objects, arrays, enums, unions, constraints, optional fields, defaults, and
transforms. Fields are required unless marked `:optional()` or given a
`:default(value)`. Use `strict_object` to reject unknown fields; `object` allows
them. `z.strict_object({})` rejects all fields.

Validation and transforms run once per invocation, before overrides or callbacks.
Input is copied first so transforms and callbacks cannot mutate the caller's
argument table. Validation errors include the failing field path. Registered
schemas retain their identity, metatables, and parser closures; `action.list()`
returns the same schema reference, not a serialized or deep-copied contract.
Treat schemas and their captured specification tables as immutable after
registration.

Typed actions receive exactly one parsed value (normally an argument table).
Omitted arguments are parsed as `{}`. A schema can transform that table into
another value. Named key bindings support `args` in either their
options or `{ action = "name", args = { ... } }` form, including sequences and
leader bindings. The palette invokes actions with defaults; required arguments
without defaults currently produce a validation notification rather than an
argument prompt.

`hollow.action.invoke(name, args?, ctx?)` catches errors and returns:

- `{ success = true, status = "ok", value = ... }` with the first callback return
  value (possibly nil).
- `{ success = false, status = ..., error = "..." }` with `unknown_action`,
  `invalid_arguments`, `invalid_context`, or `action_failed`.

Success means the synchronous callback returned, **not** that a process or
promise completed. Values are Lua values, not guaranteed JSON-serializable.
Overrides retain their existing truthy-means-handled behavior; a handled action
returns success without a callback value.

`hollow.action.context()` returns an independent snapshot during callbacks and
overrides, or nil outside invocation. It contains `name`, positional `args`,
current `pane`/`tab`/`workspace` snapshots, `origin` (`lua`, `key`, or `palette` for
built-in callers), and optional `caller` metadata. Nested invocations have their
own context; the previous context is restored even after errors. Callback
signatures are unchanged. Caller metadata does not select targets, switch focus,
or grant authorization. Existing palette availability checks also receive
`origin = "palette"`.

Actions without a contract keep their existing positional arguments and return
values through `hollow.action[name](...)`; direct calls still raise errors.
Direct calls to typed actions validate too. The structured invocation API accepts
one optional table, not positional varargs. CLI discovery/invocation of registered
Lua actions is not exposed yet; it will need explicit exposure controls.

`available(ctx)` runs while building the palette entries, not on each render. It
receives `name`, `args` (empty for this check), and current `pane`, `tab`, and
`workspace` snapshots. Keep it cheap and nonblocking. Errors or any result other
than `true` hide the action. The predicate only affects palette visibility; it
does not prevent direct calls to `hollow.action[name](...)`.

`keys` are registered through `hollow.keymap.default()`. User bindings at the
same chord take precedence, and `load_default_keymaps = false` disables them.

### Bind a Lua function directly

A string action name is just shorthand for a Lua callback.
You can also pass a function directly to `hollow.keymap.set`:

```lua
hollow.keymap.set("<leader>ww", function()
  hollow.term.new_workspace({ name = "scratch" })
  hollow.ui.notify.info("Workspace ready", { ttl = 1200 })
end, { desc = "new scratch workspace" })
```

This style does not register the action in the command palette.

## Action overrides

`hollow.action.override(name, handler)` intercepts a registered action without
replacing its metadata or key bindings:

```lua
local remove = hollow.action.override("new_tab", function(ctx)
  hollow.ui.notify.info("Opening a tab")
  hollow.action.new_tab(ctx.args[1]) -- calls the original action, without overrides
  return true
end)

-- Later, if needed:
remove()
```

- Handlers run in registration order. The first truthy return skips the remaining
  handlers and the original action; `nil` or `false` falls through.
- A failing handler reports an error notification and falls through.
- While an override handler runs, **all** nested action calls bypass overrides,
  including calls to other actions. Deferred callbacks run after this guard ends.
- `ctx` contains `name`, `args` (original positional arguments, with `args.n`
  recording their count), and current `pane`, `tab`, and `workspace` snapshots.
  These snapshots may be nil when no corresponding object exists.
- The returned unsubscribe function is safe to call repeatedly. Removing a handler
  during dispatch skips it; adding one takes effect on the next invocation.
- Unknown action names and non-function handlers raise errors. Custom registered
  actions can also be overridden. `register`, `list`, and `override` are reserved
  API names, not action names.

Overrides cover named keymaps, palette entries, topbar action buttons, and direct
`hollow.action[name](...)` calls. They do **not** intercept low-level
`hollow.term.*` operations, native CLI operations such as `new-tab`, workspace
restoration, or keymap callbacks that call those operations directly. Overrides
belong to the current Lua runtime and must be registered again on config reload.

The tab close button invokes `close_tab({ tab_id = id })`, including for inactive
tabs. Read `ctx.args[1].tab_id` to identify that target; `ctx.tab` still describes
the currently focused tab. Calling `close_tab()` without options closes the active tab.

### API reference

```lua
--- Register a named action (appears in the command palette).
---@param name string
---@param spec HollowActionSpec
hollow.action.register(name, spec)

--- Return all registered actions, sorted by category then name.
---@return HollowPaletteEntry[]
hollow.action.list()

---@param name string
---@param handler fun(ctx: HollowActionContext): any
---@return fun() unsubscribe
hollow.action.override(name, handler)

--- Call a named action directly.
hollow.action[name]()
```

The `HollowActionSpec` and `HollowPaletteEntry` types are defined in
[`types/hollow.lua`](../../types/hollow.lua).

See [Keybindings](../keybindings.md) for the chord syntax and the
modal binding model, and
[`hollow.keymap`](lua/keymap.md) for the keymap API.
