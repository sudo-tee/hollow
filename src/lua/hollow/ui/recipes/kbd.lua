local sheet = require("hollow.ui.style.sheet")

return sheet.define("kbd", {
  root = { fg = "kbd_fg|fg", bg = "hover_bg", radius = 3, padding = { x = 4 } },
})
