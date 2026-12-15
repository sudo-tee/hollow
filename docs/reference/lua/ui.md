# `hollow.ui`

The widget runtime.
The same widget model powers the top bar, the bottom bar, sidebars,
overlays (modals, prompts, pickers, notifications), and Lua pane content.

The [Activity Center](activity.md) combines an inbox, session history, and running
programs.
When its bundled plugin is enabled, use `hollow.ui.activity.open` to open it
with `view = "inbox"` or `view = "history"`.

The [Find bar](../../find.md) searches the current terminal pane independently
of copy mode: `hollow.ui.find.open({ query = "error.log", width = 60 })`.
Queries are literal and ASCII-case-insensitive; edits search live, Enter visits
older matches, Shift+Enter visits newer ones, and Escape closes it.
`hollow.ui.find.close()` clears highlights without restoring the viewport.
`open()` returns a modal handle, or `nil` for Lua panes, copy mode, or an
unfinished exclusive dialog. `theme` overrides the input palette.

The [command line](../../command-line.md) runs one action or `=Lua` chunk:
`hollow.ui.command_line.open({ text = "split_vertical", width = 80 })`.
`hollow.ui.command_line.close()` closes only that prompt. Opening returns a modal
handle, or `nil` while an exclusive dialog is active. `theme` overrides the input
theme. For persistent exploration, use `hollow.ui.lua_repl.open({ text = "1 + 2" })`;
`text` replaces its draft, including when the REPL is already open.

For the conceptual model see [Custom UI](../../custom-ui.md).

Leader-key hints use a passive overlay by default.
`hollow.ui.leader_preview.configure({ delay_ms = 200, align = "bottom_right", width = 48, max_height = 20 })`
customizes it; `{ mode = "bottombar" }` restores inline hints, and `false`
disables hints without changing keybindings. Options merge; `{ enabled = true }`
re-enables them. `theme` overrides the `leader_preview` widget palette.
The leader bottom bar appears only in `bottombar` mode; overlay and disabled
modes reserve no terminal space. Copy-mode and quick-select bars are unchanged.
See [Leader discovery](../../keybindings.md#discovering-bindings).
For recipes see [UI recipes](../../examples/ui-recipes.md).
For the LuaLS schema see
[`types/hollow.lua`](../../../types/hollow.lua) (`HollowWidget`,
`HollowUiSpanNode`, `HollowUiGroupNode`, ...).

## Node primitives

```lua
hollow.ui.span(text, style?)       -- styled run of text
hollow.ui.spacer()                 -- flex spacer
hollow.ui.icon(name, style?)       -- font icon by name
hollow.ui.group(children, style?)  -- nested children

hollow.ui.text(value, style?)      -- inline shorthand
hollow.ui.row(children, opts?)     -- explicit row node
hollow.ui.column(rows)             -- explicit vertical layout
hollow.ui.divider(color?)          -- divider row
hollow.ui.button(opts)             -- clickable span
hollow.ui.is_focused()             -- whether Hollow's window has OS focus
hollow.ui.request_redraw()          -- request a frame without invalidating layout
hollow.ui.when(cond, then_, else_)  -- choose/evaluate one child branch
hollow.ui.each(list, fn)            -- map dense list to child fragment
hollow.ui.join(items, sep)          -- join truthy children
hollow.ui.style(...)                -- merge style layers
hollow.ui.styled(theme, ...)  -- merge and resolve tokens now
```

Inline widget `render` functions return exactly one `row` or `column`. Rows
contain inline children and own row-level presentation and interaction:

```lua
return hollow.ui.column({
  hollow.ui.row({
    hollow.ui.text("Status", { bold = true }),
    hollow.ui.spacer(),
    hollow.ui.text("ready", { fg = "#98bb6c" }),
  }, { id = "status", fill_bg = "#1f1f28" }),
  hollow.ui.divider("#3a3a52"),
})
```

Containers are strict: `ui.row` takes inline children; `ui.column` takes rows.
Nested columns and fragments of rows are flattened by `ui.column`; nested arrays
flatten at any depth. Wrong-kind nodes error instead of being coerced. Bare
strings and numbers are inline text, but a bare string is not a row. Widget
`render` must return exactly one explicit `ui.row(...)` or `ui.column(...)`.

`nil`, booleans (`false` and `true`), and `false` branches are skipped. Lua
array literals containing `nil` have holes, but collection scans through the
highest indexed child, so later children survive. A text shorthand table such
as `{ "text", fg = "muted" }` is one inline leaf, not a child list.

### Conditional and list rendering

| Child | Inline containers (`group`, `row`) | `column` |
| --- | --- | --- |
| `nil`, `false`, `true` | Skip | Skip |
| String or number | Convert to text | Error |
| Span, icon, spacer, group | Keep | Error |
| Text shorthand | Convert to styled span | Error |
| Row | Error | Keep |
| Column | Error | Splice its rows |
| Array fragment | Flatten recursively | Flatten recursively |
| Function or other value | Error | Error |

Pass a list to `ui.row`, not a bare span or shorthand. For one string, use
`ui.row({ ui.text("text") })`; `ui.row({ "text" })` is ambiguous shorthand
and is rejected. Widget `render` does not accept anonymous lists of rows.

`ui.when` evaluates only the selected function branch; non-functions are used
as-is. Use it for optional child fragments:

```lua
ui.when(show_status, function()
  return ui.row({ ui.text("ready", ui.style(ui.styles.muted)) })
end)
```

Use `condition and node` for simple gating; use `ui.when` with a function when
constructing a branch must be lazy. Like Lua's `and/or` idiom, a false/nil
`then_` value falls through to `else_`; a selected function returning nil/false
renders nothing.

`ui.each` maps a dense `ipairs` list, returning a fragment and preserving
indices for skipped results. It accepts ordinary lists or a `hollow.tbl`
wrapper (unwrapped with `:get()`). Pass wrappers to `ui.each`, not directly to
containers.
`ui.join` drops falsy items before inserting separators. A separator function
receives the 1-based separator number:

```lua
ui.each(items, function(item, i)
  return ui.row({ ui.text(item.name), ui.when(item.active, "  active") })
end)

ui.join({ "one", false, "three" }, function(i)
  return ui.text(i == 1 and " · " or " / ", ui.style(ui.styles.muted))
end)
```

For layout and interactive overlays, use `hollow.ui.components.button` and
`hollow.ui.components.tabs`; they are keyboard-focusable and share stylesheets.
The inline `ui.button` remains useful for compact native bar content.

```lua
local c = hollow.ui.components
c.button({ id = "example:copy", text = "Copy", on_click = copy })
```

Use `hollow.ui.components.tabs` for tabs, including badges and keyboard-focusable
click targets. Inline tab constructors have been removed.

```lua
local c = hollow.ui.components
c.tabs({
  active = "inbox",
  tabs = {
    { id = "inbox", label = "Inbox", badge = { text = "3", color = theme.title } },
    { id = "history", label = "History" },
  },
  on_select = function(id)
    if id == "inbox" then open_inbox() else open_history() end
  end,
})
```

### Read-only text view

`ui.text_view` is a composable behavior, not another modal. It wraps plain text,
preserves paragraph breaks, and supports arrows, `j`/`k`, Home/End, page keys,
mouse-wheel scrolling, and a draggable scrollbar.

```lua
local view = hollow.ui.text_view({
  text = "Long message...", width = 80, row_budget = 16, id = "message",
})
-- In an existing modal render callback, use the visible text and
-- scrollbar metadata to construct native Clay components:
local viewport = view.visible()
local c = hollow.ui.components
local body = c.each(viewport.lines, function(line)
  return c.text(line, { fg = theme.fg }, { wrap = "none" })
end)
-- Use viewport.scrollbar as the id/ratio/size source for c.scroll.
-- keys: view.keys(key, mods)
-- on_event: view.on_event(name, payload)
view.set("Replacement text") -- resets scrolling
```

Width is measured in terminal display cells, so wide characters such as CJK
and emoji count as two; grapheme clusters are never split. Whitespace within each paragraph is normalized.

### Span style

A span style is a table with any of:

```lua
{ fg = "#dcd7ba", bg = "#1f1f28", bold = true, italic = true,
  underline = true, strikethrough = true, dim = true,
  id = "my-id",                          -- click target
  on_click = function(e) ... end,
  on_mouse_enter = function(e) ... end,
  on_mouse_leave = function(e) ... end,
  hover = { fg = "#a0bfee" } }
```

A bare color string is accepted in shorthand: `hollow.ui.span("x", "#7e9cd8")`.

Overlay spans also support pixel padding, e.g.
`{ bg = "#1f1f28", radius = 4, padding = { x = 8, y = 3 } }`.
Numeric padding applies to all edges; tables accept `top`, `right`, `bottom`,
`left`, or `x`/`y` shorthands. Padding contributes to row size, right alignment,
and click targets, so padded pills do not overlap adjacent rows.

## Bar items

```lua
hollow.ui.bar.tabs(opts?)
hollow.ui.bar.workspace(opts?)
hollow.ui.bar.time(fmt, opts?)
hollow.ui.bar.key_legend(opts?)
hollow.ui.bar.custom({ id?, render, on_click?, on_mouse_enter?, on_mouse_leave? })
```

Bar items are reusable by all bar surfaces. See
[Top bar](#top-bar) and [Bottom bar](#bottom-bar).

## Styles

Style color fields `fg`, `bg`, and `border` accept hex colors or theme tokens.
The same applies recursively to those fields inside `hover`; non-color fields are
never interpreted as tokens. Dotted paths work, for example
`notify_levels.warn`. Unknown tokens error and include a closest-token hint.
Lazy token lookup uses the widget kind's palette, or `"all"` when no specific kind
is available. Overrides from `theme.ui.widgets.all` and that widget kind apply;
bar items additionally receive bar tokens. Bar tab part fields `close_fg`,
`close_bg`, `close_hover_fg`, and `close_hover_bg` also accept those tokens. If a render holds a custom theme,
use `ui.styled(theme, ...)` so it takes precedence over lazy lookup.

Default widget tokens available from `theme.resolve_widget(...)`:

`panel_bg`, `panel_border`, `divider`, `title`, `fg`, `muted`, `input_bg`,
`input_fg`, `cursor_bg`, `cursor_fg`, `selected_bg`, `selected_detail_bg`,
`selected_fg`, `selection_bg`, `selection_fg`, `button_emphasis_bg`, `hover_bg`, `hover_fg`, `primary_bg`, `primary_fg`,
`destructive_bg`, `destructive_fg`, `selected_muted`, `detail`, `notify_fg`,
`counter`, `empty`, `scrollbar_track`, `scrollbar_thumb`, and
`notify_levels.info`, `notify_levels.warn`, `notify_levels.error`,
`notify_levels.success`. `backdrop` is a structured backdrop value, not a color
token. `subtle` is not a default widget token; it exists only in the custom
mux-navigator palette.

Bar palette adds `bar_bg` from `theme.ui.top_bar.background`, `bar_fg` from
`theme.ui.status.fg`, `status_bg`/`status_fg` from `theme.ui.status`,
`tab_bar_bg` from `theme.ui.tab_bar.background`, `tab_active_fg`/`tab_active_bg`
from `active_tab`, `tab_inactive_fg`/`tab_inactive_bg` from `inactive_tab`,
`tab_hover_fg`/`tab_hover_bg` from `hover_tab`, and `accent`/`warm` from
`theme.ui`.

`ui.style(...)` merges left to right into a fresh table; `nil` and `false`
layers are skipped. `padding` and `margin` merge by normalized edge, including
sparse overrides; nested `hover` styles merge recursively. Keep shared styles
as constants and combine conditional layers with `and`:

```lua
local BASE = { fg = "muted", padding = { x = 8, y = 3 } }
local ACTIVE = { fg = "selected_fg", bg = "selected_bg" }
local style = ui.style(BASE, active and ACTIVE)
```

`ui.styled(theme, ...)` applies the same merge and eagerly resolves
tokens against supplied theme. With `theme == nil`, it behaves like `ui.style`
and leaves tokens for normal rendering-time resolution. `style.hover` is
applied by overlay rendering when an identified node is hovered. Give overlay
spans a non-empty `style.id`, or use `ui.button({ id = ..., ... })`. Bars may
assign automatic ids. Row-level hover remains controlled separately through
row options/state.

```lua
ui.button({
  id = "example:run",
  text = "Run",
  style = ui.style({ fg = "fg", hover = { fg = "hover_fg", bg = "hover_bg" } }),
  on_click = run,
})
```

### Component styling

`ui.styled(theme, ...)` remains the public style helper. Recipes are internal;
plugins customize instances with normal style tables. These helpers, button
variants/sizes, row selection and documented palette parts are the customization
surface; `hollow.ui.shared` and computed-style/host records are private.
See the [runnable example](../../../examples/ui-styling.lua) for a complete
modal using buttons, tabs, selectable rows and theme-owned panel chrome.

```lua
ui.button({
  id = "build", text = "Build", variant = "primary", size = "sm",
  disabled = building, on_click = build,
  style = { padding = { right = 10 } },
})

ui.row({ ui.text("Build results") }, {
  id = "result-row", variant = "selectable", selected = selected,
  style = { radius = 6, hover = { bg = "hover_bg" } },
})
```

Button variants are `default`, `primary`, `destructive`, and `ghost`. Sizes
are `sm` (6×2 pixel padding) and `md` (8×3). Specifying a variant or size opts a
raw `ui.button` into the select-palette recipe; otherwise its original raw style
behavior is preserved. `opts.theme` can supply a partial palette.
Disabled inline buttons suppress click/hover callbacks and hover paint.
For keyboard focus and spatial layout, use `c.button`.

Selectable overlay row recipes resolve model selection above pointer hover;
explicit instance styles remain final overrides. Row
styles accept `fg`, `bg`, `bold`, `radius`, and `hover`. Only `fg`/`bold` inherit
into text. Legacy `fill_bg` and `fill_radius` take precedence over `style`;
`accent_bar` stays a separate part; explicit `false` suppresses it. Unsupported row geometry fields error;
continue using segment padding for row content spacing. Sidebar rows share these text rules and the same background/radius/accent/divider
paint. Their original positioning and segment-array representation are retained.

Overlay widget `style` can supply surface paint and spacing. Explicit `chrome`
fields win; their boxes replace the entire corresponding style box. Both accept
color tokens using the widget palette. Bar pixel boxes share the same
normalization rules; span padding continues to support fractional pixels.

The internal state resolver orders hover, selection, pressed, focus-visible,
disabled, then explicit instance overrides. Pressed and focus-visible remain
internal until actual event owners supply those states. No public selector,
recipe-registration or general variants API is introduced.

### Surface and native part paint

Bars and overlay chrome share surface color and integer-pixel normalization.
Sidebar surfaces accept `fg`, `bg`, `border` and background `alpha` through
`sidebar.new({ style = ... })`; sidebar width, reserve and side are independent.
Unsupported sidebar surface geometry fields error.

`theme.ui.widgets.all.parts` and per-widget `parts` overrides own default paint
for sidebar surfaces, raw tab active/inactive colors and their selection stripe,
scrollbars and selected-row accents. Defaults preserve previous colors. For
example, bind sidebar colors to the current widget palette:

```lua
hollow.config.set({ theme = { ui = { widgets = { all = { parts = {
  sidebar = { bg = "panel_bg", fg = "fg", border = "panel_border" },
} } } } } })
```

Tab part `active`/`inactive` support `fg` and `bg`, plus a top-level
`selection_accent` color. Bar `style.selection_accent` overrides the unrounded
active-tab stripe when that stripe would already be drawn. Fallback colors never
supply layout or suppress explicit instance paint. Scrollbar `track`/`thumb`
parts remain separate from text; explicit scrollbar color options win.
Built-in Clay lists keep their semantic scrollbar tokens. Row-paint metadata
continues to serve sidebar rows, not overlay geometry.
`parts.list_row.accent` supplies selectable-row accents and built-in selection
indicator colors; it accepts a literal color, token, or `false`. Per-row
`accent_bar` wins, including `false` to suppress the accent.
See [the internal presentation contract](../../ui-computed-style.md) for
compatibility record mappings and remaining native safety fallbacks.

### Compatibility precedence

These are the existing rules preserved during styling unification:

- `ui.style` uses the last supplied value for ordinary fields, merges box
  edges and nested `hover`, skips `nil`/`false` layers, and preserves explicit
  `false` field values. A `nil` field is absent, not a request to clear an
  earlier layer.
- Hover on an identified span overrides its base style only while that span
  is hovered in bar/sidebar adapters. Clay overlays publish native `hover_bg`
  paint instead of reserializing spans on hover. List rows use a separate state policy: selected paint
  wins over hovered paint, followed by the default row background.
- `ui.button` copies styles before assigning `opts.id` and event callbacks;
  those explicit options win over event fields in the supplied style.

These rules describe today's API, not a new recipe or state API. The baseline
fixtures in `src/lua/tests/test_ui_style_baseline.lua` lock row paint and action
segment geometry/paint across normal, hovered and selected states. They run
through Clay snapshots and bar serialization; native drawing still needs visual QA.

Built-in presets are plain style tables: `ui.styles.muted`, `.title`, `.pill`,
`.badge`, `.kbd`. Treat them as constants; derive modified styles with
`ui.style(ui.styles.badge, { bg = color })` or `ui.styled(...)` rather
than mutating a preset. Pass a fresh copy to spans, for example
`ui.text("ready", ui.style(ui.styles.muted))`: bar registration may write ids
into private node styles. Automatic IDs no longer mutate the source style table.

| Preset | Recipe |
| --- | --- |
| `muted` | `fg = "muted"` |
| `title` | `fg = "title"`, bold |
| `pill` | Radius 4, horizontal padding 4 |
| `badge` | `fg = "panel_bg"`, bold, radius 4, padding x=5/y=1 |
| `kbd` | `fg = "kbd_fg|fg"`, `bg = "hover_bg"`, radius 3, horizontal padding 4 |

### Compatibility notes

- `nil`/boolean children are skipped; nested arrays flatten; wrong-kind
  children in strict containers now error.
- `ui.column` accepts nested columns and row fragments; inline anonymous
  arrays are not themselves rendered as a row.
- Non-hex strings in `fg`/`bg`/`border` now mean tokens; unknown names error.
- Internal `normalize_inline_nodes(nil | false)` now returns an empty list.
- Overlay span `style.hover` is now honored.

## Top bar

```lua
hollow.ui.topbar.configure(opts?)  -- tweak the shipped bar
hollow.ui.topbar.new(opts)          -- build a fresh widget
hollow.ui.topbar.mount(widget)      -- take over the surface
hollow.ui.topbar.unmount()          -- restore defaults
hollow.ui.topbar.invalidate()       -- redraw
```

`configure` is for partial tweaks; the shipped top bar stays put.
`mount` is for a complete replacement.

The shipped configuration enables `split_right`, `split_down`, `minimize`, `maximize`, and `close`.
The `maximize` button toggles between maximized and restored window sizes and switches its icon automatically.
Set an option to `true` to show its button, `false` to hide it, or pass `{ id?, text?, restore_text?, style? }` to show and customize it (`restore_text` applies to `maximize` while maximized).
On Windows with `window_titlebar_show = false`, the maximize button participates in native Windows 11 Snap Layouts on hover and suppresses its default Hollow tooltip unless `tooltip` is explicitly configured; custom top-bar widgets can opt into this with `hollow.ui.bar.custom({ window_action = "maximize", ... })`.
These buttons and `new_tab` show their built-in labels on hover by default.
Set `tooltip = false` to disable a button’s tooltip or `tooltip = "Custom label"` to customize it.
Tooltips show the current shortcut when available unless `tooltip_shortcut = false`.
See [Custom UI](../../custom-ui.md#top-bar) for an example.

### Plugin contributions

Plugins can add a button to the shipped bar without replacing the widget:

```lua
local hollow = require("hollow")
local ui = hollow.ui

ui.topbar.register("right", "example.new_tab", function(ctx)
  if not ctx.term.pane then
    return
  end
  return ui.button({
    id = "example.new_tab",
    text = "New tab",
    on_click = function() hollow.action.new_tab() end,
  })
end)
```

The `"right"` callback receives [`HollowWidgetCtx`](#widget-context).
The `"workspace_menu"` callback receives the active workspace and an optional
custom switch callback, and returns an array of [menu items](#menus).
Either callback can return `nil` or `false` to contribute nothing.

Contributions run in registration order within each slot.
Registering the same ID in a slot replaces its callback in place.
`ui.topbar.unregister(slot, id)` returns whether it found and removed the ID.
Fully custom bars control their own rendering.

## Bottom bar

```lua
hollow.ui.bottombar.new(opts)
hollow.ui.bottombar.mount(widget)
hollow.ui.bottombar.unmount()
hollow.ui.bottombar.invalidate()
```

## Sidebar

```lua
hollow.ui.sidebar.new(opts)
hollow.ui.sidebar.mount(widget)
hollow.ui.sidebar.unmount()
hollow.ui.sidebar.toggle()
hollow.ui.sidebar.invalidate()
hollow.ui.sidebar.dock(opts)   -- toggle overlay <-> split pane
hollow.ui.sidebar.is_docked()
```

The mounted sidebar is a window-edge overlay by default. `dock()` moves the same
widget into a [Lua pane](#lua-panes) spanning the window edge given by `side`
(focus stays on the previous pane unless `focus = true`) and returns it; calling
`dock()` again undocks back to the overlay and returns `nil`. Options: `edge`
(default: the sidebar `side`) and `ratio` (default: `width` columns as a
fraction of the window, clamped to `0.1–0.5`). Closing the pane any other way also undocks; `toggle()`
and `unmount()` close it and leave the sidebar hidden. The docked pane survives
config reload, renders the widget rows as Clay nodes, and is retained rather
than repainted every frame: it refreshes on hover, clicks, the bar invalidation
events and `invalidate()`. Span hover styles, clicks and `on_mouse_enter`/
`on_mouse_leave` work in both modes; the `sidebar:*` events are emitted only by
the overlay.

Sidebar options:

```lua
{
  side = "left" | "right",
  width = 32,           -- in terminal columns
  reserve = false,      -- if true, shrinks the tiled layout
  hidden = false,
  render = function(ctx) ... end,
}
```

Sidebar spans take the same `id`, `on_click`, `on_mouse_enter`,
`on_mouse_leave` and `hover` fields as bar spans. They emit `sidebar:hover`,
`sidebar:leave` and `sidebar:click`.

## Lua panes

`hollow.ui.pane` creates GUI-only panes whose content is a
[`hollow.ui.components`](components.md) Clay tree, not a terminal or an overlay.
They participate in normal split, float, maximize, focus, move and close actions,
but own no PTY and are never automatically reaped for child exit. Terminal-only
send/query operations are not supported; Lua send helpers return `false` and
terminal-only CLI verbs report `NotATerminal`.

```lua
local pane = hollow.ui.pane.split(opts) -- HollowUiPane or nil
local floating = hollow.ui.pane.float(opts)
hollow.ui.pane.get(id)                 -- current Lua owner or nil
hollow.ui.pane.register(name, factory) -- factory(args) -> options
if pane then
  pane:invalidate()
  pane:set_title("Tasks")
  pane:close()                         -- boolean: close was queued
end
```

Creation reserves `.id` immediately and queues native insertion. `nil` means
creation could not be queued (for example before GUI initialization).
`on_complete(result)` reports later insertion success with
`{ success = boolean, pane_id = id_or_nil }`; it does not run for an immediate
`nil` return. `get(id)` returns only the current runtime's Lua owner, not a pane
snapshot. Use `hollow.term.pane_by_id(id)` for a snapshot.

### Options and context

| Option | Meaning |
| --- | --- |
| `render(ctx)` | Required unless supplied by `module`; returns one Clay component tree, not inline `ui.row`/`ui.column` |
| `module`, `args` | Optional registered factory name and creation-time JSON table; `args` defaults to `{}` |
| `state` | Mutable instance table, available as `ctx.state`; defaults to `{}` |
| `theme` | Explicit token palette; otherwise the current `select` widget palette |
| `title` | Optional pane title; an explicit title is restored on config reload |
| `direction`, `ratio` | `"vertical"` (default) or `"horizontal"`; new pane fraction in `(0, 1)`, default `0.5` |
| `edge` | `"left"`, `"right"`, `"top"` or `"bottom"`: split the whole tiled layout and span that window edge instead of splitting the active pane; overrides `direction` |
| `x`, `y`, `width`, `height` | Floating bounds as normalized fractions `0–1`, not pixels |
| `fullscreen` | Maximize after insertion |
| `on_mount(ctx)` | Once, on first snapshot with valid geometry |
| `on_unmount(ctx)` | Once for mounted owners on close, teardown or config reload |
| `on_resize(ctx)` | Subsequent pixel/grid size changes |
| `on_focus(ctx, focused)` | Initial focus after mount, subsequent transitions, and blur before unmount |
| `on_key(key, mods, ctx)` | Key-down/repeat; only `true` consumes the event |
| `on_text(text, ctx)` | Text typed by a key that `on_key` declined, using the active keyboard layout (including AltGr and dead keys); only `true` consumes |
| `capture_keys` | `true` routes modified keys to the pane before global bindings; the leader still escapes |
| `on_pointer(event, ctx)` | Clicks (any button) and wheel: `{ kind = "click"\|"scroll", id, button, delta }`; `true` consumes |
| `on_complete(result)` | Queued native insertion result |

Closing before first paint invokes neither mount nor unmount. Allocate independent
state in each factory invocation rather than sharing one table between instances.

Pane callbacks receive their own context, not the bar/widget context below:

```lua
-- ctx.pane_id, ctx.cols, ctx.rows
-- ctx.width, ctx.height       -- pane content pixels
-- ctx.cell_w, ctx.cell_h      -- renderer cell pixels
-- ctx.focused                -- active pane AND OS window focus
-- ctx.hovered_id             -- local node ID or nil
-- ctx.state, ctx.theme
```

Snapshots are retained until invalidated: there is no per-frame `render` call
while idle. Resize, focus, theme and hover transitions invalidate automatically,
as do handled keys and clicks. After asynchronous state changes call
`pane:invalidate()`. Render/serialization failures replace stale content with an
error row, as do errors from `on_mount`, `on_resize` and `on_focus`; fix state
and invalidate to retry. Unknown style tokens remain errors.

### Input

Focusable components share pane-local Tab/Shift-Tab navigation and activation.
Entering a pane through keyboard navigation automatically focuses its first
enabled control and shows its outline, including when revisiting a pane.
Mouse entry does not automatically select the first control.
Unmodified arrow keys move focus spatially using rendered positions, preferring
aligned controls. Arrows start at the first control (Down/Right) or last
(Up/Left), and stop at pane edges without wrapping. Focused controls with
`on_key` retain their arrows, even when their handler declines a key; use Tab
to leave an input. Pane `on_key` can override default navigation.
Keyboard interaction shows the focus outline; clicks, scrolling, or pointer
movement of at least four pixels hide it without clearing focus. Clicked inputs
still accept typing. Keyboard-focused offscreen controls scroll into view.
Clicks focus the pane and dispatch its component `on_click`; IDs are namespaced
per instance, while callback `event.id` and `ctx.hovered_id` remain local IDs.
Hover transitions update pane-local hover. Same-node movement rebuilds the
snapshot only when it switches from keyboard to pointer modality.
Lua presses never initiate terminal selection or leak releases into terminals.
Only left clicks dispatch component `on_click`; `on_pointer` also sees right and
middle clicks with `event.button`. Wheel input reaches `on_pointer` as
`kind = "scroll"` with `delta` in notches (positive scrolls toward earlier
content) and the local ID of the scroll container under the pointer; if it is not
consumed, native `scroll = true` containers scroll.

Keyboard priority is: overlays/modal capture and pending global sequences;
explicit-modifier global bindings (after the leader, for `capture_keys` panes);
pane-local focused components, `on_key`, then Tab/spatial navigation; finally unmodified
global bindings when the pane declines.
Existing copy-mode priority is unchanged. Keys are normalized (for example
`"f6"`, `"enter"`, `"arrow_left"`); modifier strings are canonical (`""`,
`"<C>"`, `"<S>"`, etc.). Key names identify physical keys by their US
position, whatever the keyboard layout: use `on_text` (or an `input` component)
for typed text rather than deriving it from `key`. Key-handler errors log and
fall through. Key-up, IME composition, drag widgets, selection and copy mode
inside Lua panes are outside v1.

For automation, `hollow-cli send-keys --id`, `pane send-text`, and
`hollow.term.send_text(text, pane_id)` deliver terminal input bytes to a Lua
pane as key events, whether or not it has focus. Arrows, Home/End, F1-F12,
Page Up/Down, Insert/Delete, Shift-Tab, xterm modifier sequences, Ctrl letters,
and Alt (an Esc prefix) are decoded; unknown escape sequences are dropped.
This input goes straight to the pane's components, `on_key`, and Tab/arrow
navigation, skipping global bindings.

### Factories and persistence

Register factories at config load time, **not inside `gui:ready`**. Each factory
must return options with a `render` function. Creation calls the factory when
`module` is set and `render` is omitted; explicit creation options override its
options. Supplying both `module` and `render` bypasses the factory on creation,
but restore still uses that named factory.

```lua
local h = require("hollow")
local c = h.ui.components
h.ui.pane.register("tasks", function(args)
  return {
    title = args.title or "Tasks",
    state = { count = 0 },
    render = function(ctx)
      return c.column({ c.text(ctx.state.count) }, {
        width = "grow", height = "grow", padding = 16,
      })
    end,
  }
end)
h.events.on("gui:ready", function()
  h.ui.pane.split({ module = "tasks", args = { title = "Build" }, ratio = 0.4 })
end)
```

Args are copied plain JSON data: strings, booleans, finite numbers, dense arrays
or string-keyed objects. No functions, metatables, cycles or sparse/mixed arrays.
Limits are depth 32, 4096 table entries and a 64 KiB descriptor. Empty tables use
the existing JSON bridge's representation; JSON null is not a distinct Lua value.
The factory gets a separate copy, so factory mutation cannot alter saved args.

Snapshots/CLI listings expose `kind = "terminal" | "lua"`; named Lua panes also
expose `module` and creation `args`. Config reload preserves native IDs/layout,
unmounts old owners, then builds fresh owners before `config:reloaded`. Live
state/functions are not saved. A missing/broken factory logs a warning and leaves
a blank, closable node that a later reload can retry. Anonymous panes also remain
blank after config reload and are omitted from workspace export.

[Workspace layouts](workspace-api.md#lua-pane-leaves) use
`{ "lua": "tasks", "args": { "title": "Build" } }`. File import creates new
IDs, unlike config reload. Lua panes live only in the GUI process, not in remote
agents; register their factories in the GUI config. See runnable
[`examples/lua-pane.lua`](../../../examples/lua-pane.lua) and
[`lua-pane-workspace.json`](../../examples/lua-pane-workspace.json).

## Overlays

```lua
hollow.ui.overlay.new(opts)
hollow.ui.overlay.push(widget)
hollow.ui.overlay.pop()
hollow.ui.overlay.clear()
hollow.ui.overlay.depth()    -- integer
```

Overlay options:

```lua
{
  render = function(ctx) ... end,
  on_key = function(key, mods) return true end, -- return true to swallow
  on_mount = function() end,
  on_unmount = function() end,
  align = "center",       -- or any HollowOverlayAlign
  backdrop = true | "#000000" | { color = "#000000", alpha = 72 },
  width = 60,           -- terminal columns
  height = 20,          -- terminal rows
  max_height = 30,
  chrome = { bg = "#1f1f28", border = "#3a3a52", radius = 6 },
  theme = { ... },        -- widget theme overrides
}
```

Overlays stack. The topmost overlay receives `on_key` first and can
return `true` to swallow the key. The notify, input, and select
helpers are all overlays internally.

Notifications, modals, and direct overlays use independent positioning stacks:
showing or dismissing a notification does not move a picker or dialog.

## Menus

```lua
local menu = hollow.ui.menu({
  anchor = { x = 120, y = 80 }, -- window pixels; add width/height for bounds
  items = {
    { label = "Copy", icon = "", action = copy },
    { separator = true },
    { label = "Dock", submenu = {
      { label = "Left", action = dock_left },
      { label = "Right", action = dock_right, disabled = true },
    } },
  },
  valid = function() return still_valid end, -- optional
  on_close = function(reason) end,           -- optional
})
menu.close()
```

`hollow.ui.menu(opts)` opens a menu and returns a handle, or `nil` when an exclusive modal is open or no items are given.
Only one menu is open at a time; opening another closes the first.
The menu flips and clamps to stay inside the content area.

Items take `label`, an optional `icon`, and either an `action` or a `submenu`.
Set `disabled = true` to show an item without allowing it to be chosen.
An item with `separator = true` draws a divider.
Submenus are one level deep; nested `submenu` lists inside a submenu are ignored.
Long labels are truncated with an ellipsis.

Rows activate when the mouse button is released over them, so press-drag-release works.
The menu closes before the chosen `action` runs.
`valid` is rechecked before interaction and rendering; once it returns `false`, the menu closes.

`on_close` receives the close reason:

| Reason          | When                                                                      |
| --------------- | ------------------------------------------------------------------------- |
| `"selection"`   | An item was chosen                                                        |
| `"escape"`      | Escape in the root menu                                                   |
| `"outside"`     | Left or middle click outside the menu                                     |
| `"invalidated"` | Right-click outside, `valid` failed, focus moved, or another modal opened |

Notifications and other passive overlays appear below an open menu and do not close it.
See [Context menus](../../context-menus.md) for the built-in terminal and top-bar menus.

## Composition helpers

Stateful composition helpers live beside the render primitives on
`hollow.ui`. Built-in dialogs use the same API.

### `hollow.ui.modal(spec)`

Creates and pushes an overlay, returns a handle with `.close()` and
`.invalidate()`. Handles hover/click dispatch automatically. Only one modal is
mounted at a time: while one is open, new modal requests are ignored and return
`nil`. The current modal keeps its input and selection. This also applies to
built-in pickers and dialogs; notifications and direct overlays remain independent.

```lua
local m = hollow.ui.modal({
  theme  = theme,              -- resolved theme table or widget name
  render = function(theme, state, ctx)
    return hollow.ui.components.column({
      hollow.ui.components.text("Custom dialog", { fg = theme.fg }),
      hollow.ui.components.button({ id = "save", text = "Save", on_click = save }),
    }, { width = "grow", gap = 8 })
  end,
  width   = 50,
  height  = nil,
  chrome  = ...,
  align   = "center",
  backdrop = true,
  keys    = hollow.ui.keys(...), -- optional key handler
  on_event = function(name, payload) end,  -- optional raw events
})
if m then m.close() end
```

`state` tracks hover state: `state.hovered_id` is the id of the
currently hovered node or `nil`.
Set `semantic_hover = true` when render output depends on this state. Native
background hover needs no Lua snapshot rebuild. `render` returns a Clay tree;
optional second result is preferred content height in pixels. Existing width,
height and max-height options use cells/rows. No backend or layout selector exists.

### Behaviors

Behaviors encapsulate state and key handlers.  Each exposes a
`.handlers` table consumed by `hollow.ui.keys(...)`.

**`hollow.ui.list_nav(n)`** — Cyclical list navigation.

```lua
local nav = hollow.ui.list_nav(3)
nav.index                    -- current selection (1-based)
nav.next()                   -- wraps at end
nav.prev()                   -- wraps at start
nav.move(2)                  -- relative jump
nav.first() / nav.last()
nav.resize(5)                -- change item count
nav.handlers                 -- { ["tab|arrow_right"] = fn, ["shift_tab|arrow_left"] = fn }
```

**`hollow.ui.scroll_nav(n, opts?)`** — Scrolled list navigation with
page-up/down, home, end, and visible-range calculation.

```lua
local nav = hollow.ui.scroll_nav(0, { row_budget = 16 })
nav.index
local s, e, show_bar, thumb = nav:visible_range(items, budget)
nav.page_up() / nav.page_down()
nav.handlers  -- page_down, page_up, home, ["end"]
```

**`hollow.ui.text_input(opts?)`** — Single-line text input with cursor.

```lua
local input = hollow.ui.text_input({ initial = "", on_change = function(val) end })
input.value            -- current text
input.cursor           -- 0-based byte offset
input.render(theme)    -- returns { before, cursor, after } nodes
input.set("text", #"text")
input.handlers         -- arrow_left, arrow_right, backspace, _else
```

### Components

`hollow.ui.components` is the default way to build overlays: every built-in
overlay (select, palette, workspace switcher, mux navigator, activity, REPL,
dialogs, notifications) is composed from it. It covers layout (`row`, `column`,
`stack`, `scroll`), atoms (`text`, `label`, `badge`, `kbd`, `progress`),
controls (`button`, `input`, `tabs`, `hints`), containers (`panel`, `header`,
`rich`, `list_item`, `list`, `picker`) and composites (`dialog`, `toast`), with
keyboard focus built in. `hollow.ui.layout` is the surface engine (`new`,
`show`, `hide`, `debug`). Inline `ui.row`/`ui.column` payloads remain for bars,
sidebars and rich list labels, not direct overlay render roots. See
[components](components.md) and [Clay layout](../../clay-layout.md).

### Key composition

**`hollow.ui.keys(...)`** merges behaviors and raw handler tables into a
single `function(key, mods)` suitable for overlay `on_key`.

```lua
hollow.ui.keys(nav, input, {
  enter = function()
    m.close()
    hollow.ui.fire(opts.on_confirm, input.value)
  end,
  escape = function()
    m.close()
    hollow.ui.fire(opts.on_cancel)
  end,
})
```

Each arg is either a behavior (its `.handlers` are extracted) or a raw
`{ key = fn }` table.  Later entries win on conflict.
Supports pipe-separated aliases (`"tab|arrow_right"`),
`<C-r>` / `<C-S-enter>` syntax, and `_else` catch-all.

### `hollow.ui.fire(fn, value)`

Calls `fn(value)` if `fn` is a function, otherwise no-ops.

## Built-in overlay helpers

### `hollow.ui.notify`

```lua
hollow.ui.notify.show(message, opts?)
hollow.ui.notify.info(message, opts?)
hollow.ui.notify.warn(message, opts?)
hollow.ui.notify.error(message, opts?)
hollow.ui.notify.clear(notification_id?)
```

Options:

```lua
{
  level = "info" | "warn" | "error" | "success",
  title = "Saved",                      -- bold heading above the message
  icon = "notify_warn",                 -- icon name or glyph; false hides it
  ttl = 1500,                            -- ms; auto-dismiss
  id = "build",                         -- replace or clear matching toast
  actions = {                           -- buttons on their own row
    { label = "Undo", fn = function() end },
    { label = "Details", kind = "default", fn = function() end },
  },
  action = { label = "Undo", fn = function() end }, -- shorthand for one action
  align = "top_right",
  backdrop = true | "#000000" | { color = "#000000", alpha = 72 },
  chrome = { ... },
  theme = { ... },
}
```

Each toast shows a level icon, the optional title, and the message.
Action buttons sit on a separate row below the message.
The first action defaults to the `primary` button variant.
Set `kind` to `"default"` or `"destructive"` to override it.
Clicking a button runs its `fn` and dismisses the toast.
Clicking elsewhere on the toast only dismisses it.

Calling `hollow.ui.notify.clear()` clears all toasts.
Pass an ID to clear only toast with matching `id`.

### `hollow.ui.input`

```lua
hollow.ui.input.open({
  prompt = "Rename workspace",
  default = "main",
  placeholder = "Workspace name",
  confirm_label = "Rename",
  width = 48, height = 8,
  backdrop = ...,
  chrome = ...,
  theme = ...,
  align = "center",
  on_confirm = function(value) end,
  on_cancel = function() end,
})
hollow.ui.input.close()
```

`Enter` confirms, `Escape` cancels, `Backspace` deletes, printable
keys append. A visible caret is rendered.

Set `placeholder` to show a hint in an empty field.
Set `confirm_label` to show Cancel and a primary button with that label.
The new-workspace name prompt and both rename prompts use this dialog.

### `hollow.ui.confirm`

```lua
hollow.ui.confirm.open({
  prompt = "Are you sure?",
  title = "Delete file",
  buttons = {
    { text = "Save", style = "primary", value = "save", on_confirm = function(value) end },
    { text = "Cancel", value = "cancel", on_confirm = function() end },
  },
  on_confirm = function(value) end,
  on_cancel = function() end,
  width = 50,
  backdrop = ...,
  chrome = ...,
  theme = ...,
  align = "center",
})
hollow.ui.confirm.close()
```

A modal confirmation dialog with configurable buttons.  `Tab`/arrow
keys cycle focus, `Enter` confirms the focused button, `Escape`
triggers the cancel handler.

Options:

```lua
{
  prompt  = "Are you sure?",                 -- required
  title   = "Delete file",                   -- optional header
  buttons = {                                -- default: Yes (primary), No
    { text = "Yes", style = "primary", value = true },
    { text = "No",  value = false },
  },
  on_confirm = function(value) end,          -- global, always called first
  on_cancel   = function() end,
  width      = 50,
  height     = nil,
  backdrop   = ...,
  chrome     = ...,
  theme      = ...,
  align      = "center",
}
```

The global `on_confirm` fires before the button-local `on_confirm`.
Default buttons have no per-button handler; only the global callback
runs.  Each button's `style` can be `"default"`, `"primary"`, or
`"destructive"`.

### `hollow.ui.select`

The picker supports grouped results, callable live sources, and actions for the
currently selected row. For example:

```lua
local items = {
  { id = "api", name = "API", team = "Backend" },
  { id = "web", name = "Web", team = "Frontend" },
}

hollow.ui.select.open({
  prompt = "Projects",
  items = function() return items end,
  label = function(item) return item.name end,
  group_by = function(item) return item.team end,
  group_label = function(team) return team end,
  group_item = function(team) return { id = "team:" .. team, team = team } end,
  actions = {
    { name = "choose", desc = "Choose", fn = function(item) hollow.log(item.id) end },
    {
      name = "inspect",
      desc = "Inspect project",
      scope = "row",
      when = function(item) return item and item.name ~= nil end,
      key = "<C-i>",
      fn = function(item) hollow.log(item.name, item.team) end,
    },
  },
})
```

`items` can be a list or a function returning a list. Callable sources are
re-read on each render and make the modal layout live by default; `layout_live`
can explicitly enable or disable that behavior. With live layout disabled, use
`layout_events` or `layout_refresh_after` to refresh the native snapshot when
needed. Keep providers fast and nonblocking. Stable `id` values let grouped live
lists preserve selection when headings appear or collapse.

```lua
hollow.ui.select.open({
  items = { ... },
  label = function(item) return item.name end,
  search_text = function(item) return item.name end,
  detail = function(item) return item.desc end,
  prompt = "Workspaces",
  on_selection_changed = function(item) end, -- preview; nil when no matches
  query = "",
  fuzzy = true,
  width = 60, height = 20, max_height = 30,
  backdrop = ...,
  chrome = ...,
  theme = ...,
  actions = {
    {
      name = "open",
      desc = function(item) return item.is_open and "switch" or "open" end,
      fn = function(item) end,
      key = "<Enter>",
    },
    {
      name = "rename",
      desc = "rename",
      scope = "row",
      when = function(item) return item.is_open end,
      fn = function(item) end,
      key = "<C-r>",
    },
  },
  on_cancel = function() end,
})
hollow.ui.select.close()
```

`on_selection_changed(item)` fires on mount and when the selected item changes.
Changes include navigation, clicks, filtering, and live updates.
It receives `nil` when there is no selection.
It does not run for unchanged redraws.
Live table items are compared by `id` when present, otherwise by table reference.
Grouped headings pass their `group_item` payload, or `nil` if none is configured.
The callback runs before an action on a newly selected row.
It is picker-local, not a global event, and does not confirm or close the picker.
Keep it fast; debounce expensive previews in your plugin.
Use `on_cancel` to restore a cancelled preview.
Use `on_unmount` for cleanup on every close, including programmatic close.

Labels and details can be plain strings, span nodes, or shorthand
`{ "text", fg = "...", bold = true }` tables. `search_text` controls
which string the filter matches against; if omitted, the rendered
`label` is used.

`items` may also be a function returning a list. Live providers and their labels
are refreshed on each render, preserving the filter and selected row index.
Keep providers nonblocking and return a stable order; do not scan files or run
processes from them.

The first action is the primary action bound to `Enter` (or whatever
key you put in `actions[1].key`).
`when(item)` hides unsupported action hints and disables those keys.
`desc(item)` may return a row-specific footer label.
Set `scope = "row"` on actions that act on the selected row.
Their hints lead the footer with brighter labels, and global hints stay pinned to the right.

Optional `group_by(item)` returns a category key, ordered lexically; filtering remains global and ranks matches within each category.
`group_label(key)` supplies its heading, and `group_item(key)` supplies the payload passed to actions when that heading is focused.
Headings use shared `c.category` disclosure rows and participate in keyboard navigation.
Primary activation toggles collapse; secondary actions still receive the `group_item` payload.
Search exposes matching children without changing saved collapse choices.
When every match falls in one category, search hides that heading and shows a flat list.
Select headings are flat titles without a section fill.
`group_colors(key)` supplies the category title color (`fg`), and `item_indent` sets child indentation in cells (default 2).
`group_meta(key)` returns optional muted status text shown at the end of a heading.
`c.category({ label, collapsed, colors, flat, on_activate, ... })` accepts optional trailing controls independent of disclosure activation; `flat = true` drops the section fill.
`c.category.height(theme, ctx, title_style?)` measures its padded title height for list navigation.
Search initially selects the first matching child rather than its heading.
For domain-style groups, `group_create(key)` adds a trailing **+** button when the heading payload has a `domain` field; clicking it does not activate the parent row.
Grouped live providers preserve selection by item `id` when available.

## Workspace switcher

See [`hollow.ui.workspace`](workspace.md).

## Plugin UI kit

`hollow.ui.kit` is a small set of pre-1.0 helpers for plugin UI.
These helpers are subject to change before 1.0.

| Helper | Use |
| --- | --- |
| `kit.theme(kind, overrides?, decorate?)` | Resolve a live widget palette. |
| `kit.overlay_chrome(theme, border?, border_size?)` | Derive overlay chrome. |
| `kit.bar_palette()` | Read the current bar palette. |
| `kit.workspace_color(name)` | Same as `hollow.ui.workspace_color(name)`. |
| `kit.icons` | Read named icon glyphs. |
| `kit.cell_size(ctx?)` | Read UI cell `{ width, height }` in pixels. |
| `kit.rich_height(children, ctx?)` | Measure a rich text row in pixels. |
| `kit.program_status.badge(...)` | Read the label, state, and deadline. |
| `kit.program_status.color(state?)` | Read the state color. |
| `kit.program_status.attention_style(level?)` | Style an attention label. |
| `kit.stylesheet.define(name, slots)` | Define a callable stylesheet. |
| `kit.stylesheet.merge(...)` | Merge style layers into a new table. |
| `kit.stylesheet.common`, `kit.stylesheet.list_row` | Read shared presets. |
| `kit.hover(style, hovered_id?)` | Apply the hover layer for a matching ID. |
| `kit.highlight(nodes, query, match_style)` | Style matching text in nodes. |
| `kit.match(query, searchable, fuzzy?)` | Return a match boolean and score. |
| `kit.match_style(theme)` | Resolve the picker’s match highlight style. |
| `kit.printable_char(key, mods?)` | Get the text produced by a key, if any. |
| `kit.tooltip(node, options, label, action?)` | Add a tooltip to a clickable bar node. |
| `kit.workspace_menu(event, switch?)` | Open the workspace context menu. |
| `kit.notify_warn(message, ttl_ms)` | Show a warning for a set duration. |
| `kit.mux_layout_events(...)` | Copy the mux refresh events and add names. |

Treat shared palettes, icons, and presets as read-only.
`kit.program_status.badge(panes?, now_ms?)` reads badge state from pane snapshots.
The deadline is the next time to advance the working animation, when applicable.
`workspace_badge`, `workspace_needs_attention`, and `workspace_attention_level`
take a workspace snapshot with tabs and panes instead.
When `hovered_id` is omitted, `kit.hover` uses the current top-bar hover target.
Use the public namespaces on `require("hollow")` when writing plugins.
`hollow.ui.workspace_color(name)` returns a color pair for that name under the
current theme, with an accent when available.
Existing `hollow.ui.workspace.configure({ workspace_color_fn = ... })` calls
still customize these colors.

Plugins can add Lua REPL hints for their exported functions with
`hollow.ui.lua_repl.register_signature(fn, "fun(...)")`.
Hints follow the function even when it is referenced by an alias.

## Widget context

`render(ctx)` receives:

```lua
ctx = {
  term = {
    tab        = HollowTab | nil,
    pane       = HollowPane | nil,
    tabs       = HollowTab[],
    workspace  = HollowWorkspace | nil,
    workspaces = HollowWorkspace[],
  },
  size = { rows = integer, cols = integer, width = integer, height = integer },
  time = { epoch_ms = integer, iso = string },
}
```

## Widget lifecycle

```lua
widget = {
  render    = function(ctx) ... end,        -- required
  on_event  = function(name, e) ... end,    -- clicks, lifecycle
  on_key    = function(key, mods) ... end,  -- overlays only
  on_mount  = function() end,
  on_unmount = function() end,
}
```

`on_event` is called for click events on nodes with `id` set, and for
lifecycle events (`mount`, `unmount`).

## See also

- [Custom UI](../../custom-ui.md) — widget patterns
- [UI recipes](../../examples/ui-recipes.md)
- [Themes](../../themes.md) — widget theme tokens
