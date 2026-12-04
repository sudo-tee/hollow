# Custom UI

Hollow exposes a small widget runtime.
The same widget model powers the top bar, the bottom bar, sidebars, and
overlays (modals, prompts, pickers, notifications), and Lua pane content.

For the API see [`hollow.ui`](reference/lua/ui.md).
For recipes see [UI recipes](examples/ui-recipes.md).

## Translucent overlay panels

Give the command palette, pickers, and dialogs an acrylic-style backdrop.
Set `widget_backdrop` in your `init.lua`:

```lua
hollow.config.set({
  widget_backdrop = { opacity = 0.78, blur = true },
})
```

`opacity` scales the tint from `0` (no tint) to `1` (the default tint).
`blur = true` softens the scene inside the rounded panel if `opacity < 1`.
Set `blur = false` (the default) for transparency alone.
Panel text, borders, and controls keep their own styling.
Bars, sidebars, and toasts are unaffected.
An opaque window works without a [Windows system backdrop](background.md).

## Mental model

A widget is a table:

```lua
{
  render = function(ctx) ... end,   -- required
  on_event = function(name, e) ... end, -- optional
  on_key   = function(key, mods) ... end, -- overlays only
  on_mount = function() ... end,    -- optional
  on_unmount = function() ... end,  -- optional
  height = 24,                      -- bars
  width  = 200,                     -- sidebars / overlays
  side   = "left",                  -- sidebars
  align  = "top_right",             -- overlays
  backdrop = true,                  -- overlays
  chrome = { bg = "#1f1f28", border = "#3a3a52" },  -- overlays
}
```

Sidebar `render(ctx)` functions use inline `hollow.ui.row`/`hollow.ui.column`
nodes. Overlays and Lua panes return a Clay tree from `hollow.ui.components`.
Bars return their specialized item lists. These surfaces share styling helpers,
but not context or lifecycle signatures; see their API sections below.

`ctx` provides:

- `ctx.term.tab`, `ctx.term.pane`, `ctx.term.tabs`
- `ctx.term.workspace`, `ctx.term.workspaces`
- `ctx.size` (window size in pixels)
- `ctx.time.epoch_ms` and `ctx.time.iso`

## Node primitives

Four primitive nodes cover almost everything:

```lua
hollow.ui.span(text, style?)     -- a styled run of text
hollow.ui.spacer()               -- a flex spacer (pushes siblings apart)
hollow.ui.icon(name, style?)     -- a font icon by name
hollow.ui.group(children, style?) -- nested children
```

A shorthand for inline colored text is `hollow.ui.text(value, style?)`.
`hollow.ui.row(children, opts?)` lays out inline nodes and
`hollow.ui.column(rows)` lays out rows vertically.

A span style is a table:

```lua
{ fg = "#dcd7ba", bg = "#1f1f28", bold = true, italic = true, underline = true,
  strikethrough = true, dim = true, id = "my-id", on_click = function() end }
```

`id` plus `on_click` makes a node clickable. The runtime delivers the
event as `on_event("click", { id = "my-id", ... })`.

## Shared component styling

Use semantic button variants instead of deriving paint in each render:

```lua
hollow.ui.components.button({
  id = "save", text = "Save", variant = "primary", size = "sm",
  disabled = saving, on_click = save,
})
```

Raw styles and `ui.styled(theme, ...)` remain supported. Selectable overlay rows
can use `variant = "selectable"`, explicit `selected`, and per-instance `style`.
See [component styling](reference/lua/ui.md#component-styling) for supported
fields, disabled behavior, theme overrides and compatibility precedence.

### Customization contract

| Customize | Use |
| --- | --- |
| Shared colors | `theme.ui.widgets.all` |
| One widget kind | `theme.ui.widgets.select`, `.notify`, etc. |
| Component-part paint | Palette `parts.sidebar`, `.tab`, `.scrollbar`, `.list_row` |
| One instance | `style`, row aliases, or overlay `chrome` |
| Reusable local styles | Plain tables composed with `ui.style` / `ui.styled` |

Recipes and computed-style adapters are private. Plugins should not require
`hollow.ui.shared`, register recipes, or depend on serialized host records.
Only supported button variants/sizes and explicit row selection are public;
pressed/focus-visible states are not an authoring API.

For a complete buttons/tabs/list/panel example, load
[`examples/ui-styling.lua`](../examples/ui-styling.lua) with
`dofile("/path/to/hollow/examples/ui-styling.lua")()` from your config.
It opens an example modal without replacing any bars or sidebars. Click tabs or
choices, then Done (or Escape) to close. It uses public APIs only and refreshes
while open when the theme changes.

## Surfaces

### Top bar

The top bar is the always-on status strip above the panes.
The shipped base config configures it; you can either tweak via
`hollow.ui.topbar.configure({...})` or replace it entirely with
`hollow.ui.topbar.mount(widget)`.

```lua
hollow.ui.topbar.configure({
  workspace = true,    -- or a { format, style } table
  tabs      = true,
  cwd       = true,
  key_legend = false,
  time      = { format = "%H:%M:%S" },
  height    = 24,
})

-- or full replacement:
hollow.ui.topbar.mount(hollow.ui.topbar.new({
  render = function(ctx)
    return {
      hollow.ui.workspace.topbar_button({ text = " workspaces " }),
      hollow.ui.spacer(),
      hollow.ui.bar.time("%H:%M"),
    }
  end,
}))
```

The shipped configuration shows Split Right and Split Down by default.
Minimize, Maximize/Restore, and Close remain hidden unless enabled.
Each button can be configured independently:

```lua
hollow.ui.topbar.configure({
  split_right = false,
  split_down = false,
  minimize = true,
  maximize = true,
  close = true,
})
```

Split buttons act on the active pane.
Minimize, Maximize/Restore, and Close act on the Hollow window, not the current tab or pane.
Maximize switches between maximize and restore icons automatically; customize them with `maximize = { text = "...", restore_text = "..." }`.
On Windows with `window_titlebar_show = false`, hovering Maximize triggers the native Windows 11 Snap Layouts flyout, and empty top-bar space supports dragging, double-clicking to maximize or restore, and right-clicking for the window menu.
Top-bar buttons and single-icon `hollow.ui.components.button` labels are horizontally centered using the visible glyph.
Hollow's clickable buttons get a brief tint on pointer press, including in bars, dialogs, the sidebar, and Lua panes.
This is visual feedback only: it does not move the button or change when its action runs.
Use equal left and right padding instead of compensating for a particular icon font.
Use `false` to hide a button again, or pass a table such as `close = { text = "Close" }` to customize it.

New Tab, Split Right, Split Down, Minimize, Maximize/Restore, and Close show their built-in labels on hover by default.
The Activity Center bell and workspace switcher also show tooltips, and the workspace switcher highlights on hover.
Set `tooltip = false` to disable a button’s tooltip or use a string to customize its label.
The tooltip appears after 500 ms and shows the action’s current shortcut when one is bound.
Set `tooltip_shortcut = false` to show only the label.

```lua
hollow.ui.topbar.configure({
  split_right = true,
  split_down = { tooltip = "Split down" },
  close = { tooltip = false },
})
```

Bar-level primitives live under `hollow.ui.bar` and can be reused by
other bars:

```lua
hollow.ui.bar.tabs()
hollow.ui.bar.workspace()
hollow.ui.bar.time("%H:%M")
hollow.ui.bar.key_legend()
hollow.ui.bar.custom({ id = "weather", render = function(ctx) ... end })
```

### Bottom bar

A second status strip at the bottom of the window. Same widget model as
the top bar.

```lua
hollow.ui.bottombar.mount(hollow.ui.bottombar.new({
  height = 22,
  render = function() return { hollow.ui.bar.time("%H:%M") } end,
}))
```

### Sidebar

A side panel. Can be left or right, fixed width, and optionally reserves
terminal space (shrinks the tiled layout) instead of drawing over it.

```lua
local ui = hollow.ui
local MUTED = ui.styles.muted

hollow.ui.sidebar.mount(ui.sidebar.new({
  side   = "right",
  width  = 32,         -- in terminal columns
  reserve = false,     -- true: shrinks the tiled layout
  hidden = false,
  render = function(ctx)
    local pane = ctx.term.pane
    return ui.column({
      ui.row({ ui.text("title", ui.style(ui.styles.title)) }),
      ui.when(pane and pane.cwd, function()
        return ui.row({ ui.text(pane.cwd, ui.style(MUTED)) })
      end),
      ui.each(pane and pane.tags or {}, function(tag)
        return ui.row({ ui.text(tag, ui.style(ui.styles.pill)) })
      end),
    })
  end,
}))
```

### Overlays

A modal stack. Overlays receive `on_key(key, mods)` before normal
keymaps, so they can swallow keys.

Clicking an overlay's backdrop closes that overlay without passing the click to the pane below.
Set `backdrop = { dismiss_on_click = false }` on the overlay or in its widget theme to keep the backdrop without closing on click.
Use `backdrop = false` to remove the backdrop entirely.

```lua
hollow.ui.overlay.push(hollow.ui.overlay.new({
  align = "center",
  backdrop = { color = "#000000", alpha = 96 },
  chrome = { bg = "#1f1f28", border = "#3a3a52", radius = 6 },
  width = 60,
  render = function(ctx)
    return hollow.ui.components.column({ hollow.ui.components.text("Custom overlay") })
  end,
  on_key = function(key, mods)
    if key == "<Esc>" then
      hollow.ui.overlay.pop()
      return true
    end
  end,
}))
```

Overlays with buttons, text input, or list navigation use composition
helpers from the same `hollow.ui` namespace:

```lua
local m
m = hollow.ui.modal({
  render = function(theme)
    return hollow.ui.components.column({
      hollow.ui.components.text("Pick one", { fg = theme.title, bold = true }),
      hollow.ui.components.text("Choose an option:", { fg = theme.fg }),
      hollow.ui.components.button({ id = "choose", text = "Choose", variant = "primary", on_click = function()
          choose(items[nav.index]); m.close()
        end }),
    }, { width = "grow", gap = 8 })
  end,
  keys = hollow.ui.keys(nav, {
    escape = function() m.close() end,
    enter = function() confirm(selected); m.close() end,
  }),
  width = 50,
})
```

`ui.modal` is exclusive by default: while open, it rejects new composed overlays
with `nil`, preserving unfinished input and confirmation callbacks. Use
`exclusive = false` for stackable tools, such as the REPL and Activity. New
overlays suspend these tools without unmounting them; closing the top overlay
resumes the previous one with its state intact. An existing exclusive dialog
still blocks stackable tools. Notifications and direct overlays are independent.

Behaviors (`hollow.ui.list_nav`, `hollow.ui.scroll_nav`,
`hollow.ui.text_input`) encapsulate state and key handlers, while
`hollow.ui.layout` composes hierarchical Clay trees. See
[`hollow.ui`](reference/lua/ui.md) for the full reference.

Built on top of overlays and the composition helpers:

- `hollow.ui.notify.show / .info / .warn / .error / .clear`
- `hollow.ui.input.open / .close`
- `hollow.ui.confirm.open / .close`
- `hollow.ui.select.open / .close`
- `hollow.ui.command_palette.open / .close`

These accept `align`, `backdrop`, `chrome`, `theme`, `width`, and
`height` options. The notify family auto-dismisses after `ttl`
milliseconds.

### Lua panes

Use a Lua pane when UI should occupy a normal split or floating pane rather than
cover the workspace as a modal. It has a native pane ID and participates in mux
focus, movement, maximize and close, but spawns no terminal/PTY. Keep render
nonblocking and return `hollow.ui.components` nodes, just as for Clay overlays.

```lua
local h = require("hollow")
local c = h.ui.components

-- Config-load registration is required for reload and workspace restore.
h.ui.pane.register("counter", function(args)
  local pane_id
  return {
    title = args.title or "Counter",
    state = { count = 0 },
    on_mount = function(ctx) pane_id = ctx.pane_id end,
    render = function(ctx)
      return c.column({
        c.text("Count: " .. ctx.state.count),
        c.button({
          id = "increment", text = "Increment",
          on_click = function()
            ctx.state.count = ctx.state.count + 1
            local pane = h.ui.pane.get(pane_id)
            if pane then pane:invalidate() end
          end,
        }),
      }, { width = "grow", height = "grow", padding = 16, gap = 8 })
    end,
  }
end)

h.events.on("gui:ready", function()
  h.ui.pane.split({ module = "counter", args = { title = "Build counter" } })
end)
```

Each factory call creates independent state and callback namespaces, so two
instances can both use `id = "increment"`. Pane contexts provide pixel/grid
geometry, focus, theme and your `state`, not the bar's `ctx.term` object.
Snapshots render only when dirty; call `pane:invalidate()` after external state
changes. Clicks and handled keys invalidate automatically. Use `pane:close()`
for teardown and `on_unmount(ctx)` to release resources acquired at mount.

Only factory names and creation args persist. Config reload keeps native IDs and
geometry but constructs fresh Lua state. Workspace export writes named leaves
such as `{ "lua": "counter", "args": { "title": "Build counter" } }`;
import constructs new IDs. Anonymous render-only panes are temporary: they are
omitted from workspace export and go blank on config reload. Register factories
before `gui:ready` so reload can find them.

See [Lua pane reference](reference/lua/ui.md#lua-panes) for lifecycle, keyboard
priority, bounded JSON args and v1 limitations; [workspace leaves](reference/lua/workspace-api.md#lua-pane-leaves)
for loading layouts.

[`examples/lua-pane.lua`](../examples/lua-pane.lua) is a complete, runnable
task runner: Run/Cancel buttons, an input for adding commands, arrow-key
navigation, cleanup in `on_unmount`, and a `<leader>T` toggle that survives
config reload. Each task runs on a domain: `local` ones use
`hollow.process.spawn`, and domains with a host (WSL, SSH, containers) run
through the agent with [`hollow.host.for_domain`](reference/lua/host.md#domain-hosts).
Pick the domain with the `@` button or by typing `@` into the empty input, or
type `@name command`.

![Tasks Lua pane docked on the right edge: header with task count, Run buttons, command output, status pills, and an input with an Add button](examples/lua-pane-tasks.png)

Keyboard entry focuses the first control; arrows then move by on-screen
position:

![Tasks pane with the focus ring on the second Run button after pressing Down](examples/lua-pane-tasks-focus.png)

For a smaller toggleable pane, see the
[git status recipe](examples/ui-recipes.md#git-status-in-a-toggleable-lua-pane).

## Widget theming

Widgets read colors from the active theme.
`theme.ui.widgets.all` is the shared palette for all built-in widgets; each
widget can also override per-kind (e.g. `theme.ui.widgets.select`).

```lua
hollow.ui.select.open({
  items = { "pwsh", "wsl" },
  theme = {
    panel_bg = "#1f1f28",
    selected_bg = "#2d4f67",
    fg = "#dcd7ba",
  },
  chrome = { bg = "#1f1f28", border = "#3a3a52", radius = 6 },
  -- ...
})
```

Use token names in style `fg`, `bg`, and `border` fields, including nested
`hover` styles; dotted paths such as `notify_levels.warn` work. Non-color
style fields are not tokens. Unknown token names error with a suggestion.
See the [full widget and bar token list](reference/lua/ui.md#styles) for
available defaults and their theme sources. `ui.styles` presets are plain
constants; use `ui.style` or `ui.styled` to derive styles rather than
changing preset tables.

Raw token styles resolve at serialization against their surface palette. Button
and tab primitives default to the `select` palette; when composing a modal,
pass its render callback's `theme` into these primitives so they match the panel.
Resolve concrete colors inside render, not once at module load, to follow runtime
theme changes. `ui.modal({ theme = "select", render = ... })` maintains a live
palette. A table passed as a modal theme or primitive `opts.theme` is authoritative,
not implicitly merged; include every token used by your explicit styles. Built-in
picker `opts.theme` overrides, by contrast, merge with that picker's palette.

## Workspace switcher

The workspace switcher is a high-level widget built on
`hollow.ui.select` and `hollow.workspace`.

```lua
hollow.ui.workspace.configure({
  prompt = "Workspaces",
  sources = {
    { roots = { "C:/code" } },
    { host = { type = "wsl", distro = "Ubuntu" }, domain = "UbuntuWSL", roots = { "/home/me/projects" } },
    { host = { type = "ssh", destination = "tower" }, domain = "tower", roots = { "/home/me/projects" } },
  },
  format_item = function(item)
    return {
      hollow.ui.span(item.is_active and "* " or "  "),
      hollow.ui.span(item.name, { bold = item.is_active }),
      hollow.ui.span(item.cwd and ("  " .. item.cwd) or "", { fg = "#727169" }),
    }
  end,
})

hollow.ui.workspace.open_switcher()
hollow.ui.workspace.create({ on_confirm = function(name) ... end })
hollow.ui.workspace.rename()
hollow.ui.workspace.close()
```

Discovery always uses `host.fs.list/stat`. Equivalent host descriptors reuse a
persistent connection; omitted hosts use native-local operations. Guest roots are
guest-native paths, not UNC paths. The agent deploys automatically from Hollow's
installed bundle. Legacy resolvers/UNC settings are converted in memory with a
migration warning; see [migration details](reference/lua/workspace.md#migrating-legacy-configuration).

## See also

- [`hollow.ui`](reference/lua/ui.md) — full API
- [UI recipes](examples/ui-recipes.md) — drop-in widgets and patterns
- [Themes](themes.md) — palette and widget theme tokens
- [Workspace switcher](reference/lua/workspace.md) — picker details
