# Pane controls

Hover along the top edge of a terminal pane to show its controls on the right.
The buttons appear in this order:

- **Split Right**
- **Split Down**
- **Float / Unfloat**
- **Zoom / Restore**
- **Minimize** (floating frames)
- **Close Pane**

Drag the grip on the left of the strip to split, swap, tile, or dock the pane.
Narrow panes show fewer buttons.
Tiled and floating panes can only be dragged into a new layout when the grip is visible.
Pause over a button to see its name and any current keyboard shortcut.
Drag the divider outside the strip to resize the pane.
Right-click opens the full pane menu.
Use Shift+right-click if the terminal application handles mouse input.
Docked panes have their own header controls.

Hold Shift to see and interact with the terminal underneath the buttons.
Hold a button for half a second to hide the strip without running its action.
The strip stays hidden until the pointer leaves the pane.

The inward arrows on a zoomed tab restore its pane layout when clicked.

## Customize the buttons

Set `pane_controls` in `init.lua` to replace the list of buttons.
Use `false` or an empty list to hide the strip, and `true` to restore defaults.
The defaults come from `require("hollow.ui.pane_controls").defaults()`.
They use the same `hollow.ui.icons` glyphs as the right-click menu and tab bar.
The right-click menu has its own settings.

Start from the defaults to add a button without restating the others:

```lua
local controls = require("hollow.ui.pane_controls").defaults()
table.insert(controls, 1, "hide")
hollow.config.set({ pane_controls = controls })
```

```lua
hollow.config.set({
  pane_controls = {
    "split_right",
    { action = "zoom", label = "Expand Pane", alternate_label = "Restore Pane" },
    {
      icon = "◎",
      label = "Focus Pane",
      action = function(pane)
        hollow.term.focus_pane_by_id(pane.id)
      end,
    },
    "close",
  },
})
```

Built-in IDs are `split_right`, `split_down`, `float`, `zoom`, `close`,
`copy`, `paste`, and `hide`.
Omit an ID to remove it, or use a table to override its icon or tooltip.
Set `alternate_icon` and `alternate_label` for the active Float or Zoom state.
Zoom shows inward arrows while the pane is zoomed.
Custom callbacks receive the clicked pane and require an `icon` and `label`.
Set `shortcut_action` to show the current shortcut for a named action.
Use an empty `shortcut_action` to hide a built-in shortcut hint.
The list supports up to 16 buttons and each text field up to 64 UTF-8 bytes.
