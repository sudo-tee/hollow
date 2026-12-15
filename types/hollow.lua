---@meta
---@module 'hollow'

---@alias HollowColor string

---@alias HollowFontWeight "thin"|"extralight"|"light"|"regular"|"medium"|"semibold"|"bold"|"extrabold"|"black"

---@alias HollowFontStyle "normal"|"italic"|"oblique"
---@alias HollowCursorStyle "block"|"bar"|"underline"|"block_hollow"
---@alias HollowTopBarMode "always"|"tabs"
---@alias HollowSidebarSide "left"|"right"
---@alias HollowOverlayAlign "center"|"top_left"|"top_center"|"top_right"|"left_center"|"right_center"|"bottom_left"|"bottom_center"|"bottom_right"|"left"|"right"|"top"|"bottom"
---@class HollowUiThemeBackdrop
---@field color? HollowColor
---@field alpha? integer
---@field dismiss_on_click? boolean Close the overlay on a backdrop click. Defaults to true.

---@class HollowPalette
---@field foreground HollowColor
---@field background HollowColor
---@field cursor_bg HollowColor
---@field cursor_fg HollowColor
---@field selection_bg HollowColor
---@field selection_fg HollowColor
---@field black HollowColor
---@field red HollowColor
---@field green HollowColor
---@field yellow HollowColor
---@field blue HollowColor
---@field magenta HollowColor
---@field cyan HollowColor
---@field white HollowColor
---@field bright_black HollowColor
---@field bright_red HollowColor
---@field bright_green HollowColor
---@field bright_yellow HollowColor
---@field bright_blue HollowColor
---@field bright_magenta HollowColor
---@field bright_cyan HollowColor
---@field bright_white HollowColor

---@class HollowResolvedTheme
---@field terminal HollowTerminalTheme
---@field ui HollowAppTheme
---@field palette HollowPalette

---@class HollowTerminalTheme
---@field foreground HollowColor
---@field background HollowColor
---@field cursor_bg HollowColor
---@field cursor_fg HollowColor
---@field selection_bg HollowColor
---@field selection_fg HollowColor
---@field ansi HollowColor[]
---@field brights HollowColor[]

---@class HollowAppTheme
---@field widgets table
---@field top_bar { height: integer, background: HollowColor }
---@field tab_bar table
---@field scrollbar HollowScrollbarConfig
---@field split_active HollowColor
---@field split_inactive HollowColor
---@field floating_active HollowColor
---@field floating_inactive HollowColor
---@field dock_active HollowColor Focused workspace dock: seam, tint, and title strip accent.
---@field dock_inactive HollowColor Unfocused workspace docks.
---@field dock_global_active HollowColor Focused global dock: seam, tint, and title strip accent.
---@field dock_global_inactive HollowColor Unfocused global docks.
---@field dock_tint integer Alpha (0-255) of the dock-colored tint over docks; 0 disables it.
---@field accent HollowColor
---@field warm HollowColor
---@field status { bg: HollowColor, fg: HollowColor }

---@class HollowThemeTerminalSpec
---@field foreground? HollowColor
---@field background? HollowColor
---@field cursor_bg? HollowColor
---@field cursor_fg? HollowColor
---@field selection_bg? HollowColor
---@field selection_fg? HollowColor
---@field ansi? HollowColor[]
---@field brights? HollowColor[]

---@class HollowThemeUiSpec
---@field widgets? table<string, HollowUiTheme> Shared `all` defaults followed by widget-kind overrides.
---@field top_bar? { height?: integer, background?: HollowColor }
---@field tab_bar? table
---@field scrollbar? HollowScrollbarConfig
---@field split_active? HollowColor
---@field split_inactive? HollowColor
---@field floating_active? HollowColor
---@field floating_inactive? HollowColor
---@field dock_active? HollowColor Focused workspace dock: seam, tint, and title strip accent.
---@field dock_inactive? HollowColor Unfocused workspace docks.
---@field dock_global_active? HollowColor Focused global dock: seam, tint, and title strip accent.
---@field dock_global_inactive? HollowColor Unfocused global docks.
---@field dock_tint? integer Alpha (0-255) of the dock-colored tint over docks; 0 disables it.
---@field accent? HollowColor
---@field warm? HollowColor
---@field status? { bg?: HollowColor, fg?: HollowColor }

---@class HollowThemeSpec
---@field terminal? HollowThemeTerminalSpec
---@field ui? HollowThemeUiSpec
---@field palette? HollowPalette|table

---@class HollowUiBox
---@field top? number
---@field right? number
---@field bottom? number
---@field left? number
---@field x? number
---@field y? number
---@field horizontal? number
---@field vertical? number

---@alias HollowUiBoxValue number|HollowUiBox|number[]|false Pixel shorthand, CSS-order array, sparse box, or false to reset spacing.
---@alias HollowOverlayBackdropValue boolean|HollowColor|HollowUiThemeBackdrop
---@class HollowUiPaintParts
---@field sidebar? {fg?: HollowColor|HollowStyleToken, bg?: HollowColor|HollowStyleToken, border?: HollowColor|HollowStyleToken, alpha?: number}
---@field tab? {active?: {fg?: HollowColor|HollowStyleToken, bg?: HollowColor|HollowStyleToken}, inactive?: {fg?: HollowColor|HollowStyleToken, bg?: HollowColor|HollowStyleToken}, selection_accent?: HollowColor|HollowStyleToken}
---@field scrollbar? {track?: HollowColor|HollowStyleToken, thumb?: HollowColor|HollowStyleToken}
---@field list_row? {accent?: HollowColor|HollowStyleToken|false} Selected row accent and built-in selection indicator; false suppresses accent.
---@alias HollowUiThemeStyles table<string, table<string, HollowUiNodeStyle|table>> Built-in stylesheet slot overrides by sheet then slot; layers may nest `variants`, `sizes` and state tables.

---@class HollowUiTheme
---@field parts? HollowUiPaintParts Native component paint defaults, separate from geometry.
---@field styles? HollowUiThemeStyles Built-in component slot overrides, e.g. `{ select = { label = { fg = "title" } } }`.
---@field button_emphasis_bg? HollowColor Default dialog-button emphasis, derived after widget overrides.
---@field kbd_fg? HollowColor Default keycap foreground, blended toward the chip background.
---@field panel_bg? HollowColor
---@field panel_border? HollowColor
---@field divider? HollowColor
---@field title? HollowColor
---@field fg? HollowColor
---@field muted? HollowColor
---@field input_bg? HollowColor
---@field input_fg? HollowColor
---@field cursor_bg? HollowColor
---@field cursor_fg? HollowColor
---@field selected_bg? HollowColor
---@field selected_detail_bg? HollowColor
---@field selected_fg? HollowColor
---@field selection_bg? HollowColor
---@field selection_fg? HollowColor
---@field hover_bg? HollowColor
---@field hover_fg? HollowColor
---@field primary_bg? HollowColor
---@field primary_fg? HollowColor
---@field destructive_bg? HollowColor
---@field destructive_fg? HollowColor
---@field selected_muted? HollowColor
---@field detail? HollowColor
---@field subtle? HollowColor
---@field notify_fg? HollowColor
---@field counter? HollowColor
---@field empty? HollowColor
---@field scrollbar_track? HollowColor
---@field scrollbar_thumb? HollowColor
---@field radius? integer
---@field padding? HollowUiBoxValue
---@field margin? HollowUiBoxValue
---@field backdrop? HollowOverlayBackdropValue
---@field notify_levels? { info?: HollowColor, warn?: HollowColor, error?: HollowColor, success?: HollowColor }

--- Theme resolution fills these defaults; explicit partial overrides use HollowUiTheme.
---@class HollowUiResolvedTheme: HollowUiTheme
---@field fg HollowColor
---@field muted HollowColor
---@field panel_bg HollowColor
---@field panel_border HollowColor
---@field title HollowColor
---@field divider HollowColor
---@field notify_levels {info: HollowColor, warn: HollowColor, error: HollowColor, success: HollowColor}
---@alias HollowNotifyLevel "info"|"warn"|"error"|"success"
---@alias HollowKeyMode "normal"|"copy_mode"|(string & {})

---@alias HollowKeyChord string
---@alias HollowKeyMods string
---@alias HollowHexColor HollowColor
---@alias HollowUiKeyMods HollowKeyMods

---@alias HollowEventName
---| "config:reloaded"
---| "workspace:new"
---| "workspace:changed"
---| "workspace:closed"
---| "workspace:resumed"
---| "workspace:items_changed"
---| "activity:changed"
---| "activity:dismissed"
---| "session:handoff"
---| "session:notice"
---| "session:takeover"
---| "term:title_changed"
---| "term:resume_record"
---| "term:tab_activated"
---| "term:tab_reordered"
---| "term:tab_closed"
---| "term:pane_focused"
---| "term:pane_created"
---| "term:pane_exited"
---| "term:pane_respawned"
---| "term:pane_closed"
---| "term:pane_layout_changed"
---| "term:cwd_changed"
---| "term:foreground_process_changed"
---| "term:command_started"
---| "term:command_finished"
---| "term:program_status_changed"
---| "term:bell"
---| "term:notification"
---| "term:clipboard_read_requested"
---| "term:paste_blocked"
---| "key:unhandled"
---| "window:resized"
---| "window:files_dropped"
---| "window:focused"
---| "window:blurred"
---| "copy_mode:changed"
---| "copy_mode:search_requested"
---| "terminal_find:changed"
---| "quick_select:changed"
---| "quick_select:no_matches"
---| "quick_select:action_executed"
---| "topbar:hover"
---| "topbar:leave"
---| "topbar:click"
---| "bottombar:hover"
---| "bottombar:leave"
---| "bottombar:click"
---| "sidebar:hover"
---| "sidebar:leave"
---| "sidebar:click"
---| "overlay:hover"
---| "overlay:leave"
---| "overlay:click"
---| "overlay:scroll"
---| "overlay:scrollbar"
---| "selection:begin"
---| "selection:cleared"
---| "window:focused"
---| "window:blurred"
---| string

---@class HollowEventPayloadMap
---@field ["config:reloaded"] {}
---@field ["workspace:new"] { workspace: HollowWorkspace, index: integer }
---@field ["workspace:changed"] { workspace: HollowWorkspace, index: integer }
---@field ["workspace:closed"] { name?: string, session_id?: string, session_host?: string, session_ended?: boolean } `session_ended` is true only when the owner ended the session, false when just this client's views closed
---@field ["workspace:resumed"] { workspace_id: integer, session_id: string, panes: HollowResumePaneOutcome[] }
---@field ["workspace:items_changed"] { revision?: integer, source?: "hosts" } Discoverable workspace or session rows changed.
---@field ["activity:changed"] {} The activity store or live tasks changed.
---@field ["activity:dismissed"] { id: integer } One retained activity was acknowledged.
---@field ["session:handoff"] { from: string, to: string, ok: boolean } The persistent-session owner replaced its runtime in place (`ok`), or the attempt failed and `from` kept serving; builds are 12-digit IDs
---@field ["session:notice"] { id: integer, close?: boolean, connecting?: boolean, level?: HollowNotifyLevel, title?: string, message?: string } A persistent-session connect or failure notice changed; `close` events carry only `id`. Call `host_api.activate_session_notice(id)` to cancel a connect or dismiss a failure
---@field ["session:takeover"] { workspace_id: integer, phase: "none"|"idle"|"confirming"|"connecting"|"failed", reason?: string } The active workspace's session moved to another window (`phase` other than `"none"`) and its reclaim progressed; `reason` names a failure
---@field ["term:title_changed"] { pane: HollowPane, old_title: string, new_title: string }
---@field ["term:resume_record"] { pane_id: integer, action: "accept"|"clear"|"reject", reason?: string }
---@field ["term:tab_activated"] { tab: HollowTab }
---@field ["term:tab_reordered"] { tab: HollowTab }
---@field ["term:tab_closed"] { tab_id: integer }
---@field ["term:pane_focused"] { pane: HollowPane }
---@field ["term:pane_created"] { pane: HollowPane }
---@field ["term:pane_exited"] { pane: HollowPane, status: integer|nil }
---@field ["term:pane_respawned"] { pane: HollowPane } A persistent pane's exited process was restarted in place
---@field ["term:pane_closed"] { pane: HollowPane }
---@field ["term:pane_layout_changed"] { pane: HollowPane }
---@field ["term:cwd_changed"] { pane: HollowPane, old_cwd: string, new_cwd: string }
---@field ["term:foreground_process_changed"] { pane: HollowPane, old_process: string, new_process: string }
---@field ["term:command_started"] { pane: HollowPane, command: string, cwd: string }
---@field ["term:command_finished"] { pane: HollowPane, command?: string, status?: integer, took_ms?: integer }
---@field ["term:program_status_changed"] { pane: HollowPane }
---@field ["term:bell"] { pane: HollowPane }
---@field ["term:notification"] { pane: HollowPane, title: string, message: string, level: HollowNotifyLevel, id: string|nil, ttl_ms: integer|nil, close: boolean }
---@field ["term:clipboard_read_requested"] { pane_id: integer, generation: integer } Already-denied read; default UI asks to approve one retry.
---@field ["term:paste_blocked"] { pane_id: integer, generation: integer, bytes: integer, lines: integer, reason: "newline"|"terminator" } Unsafe paste held natively; default UI asks "Paste anyway?".
---@field ["key:unhandled"] { key: string, mods: string }
---@field ["window:resized"] { size: HollowSize }
---@field ["window:files_dropped"] HollowFileDropEvent
---@field ["window:focused"] {}
---@field ["window:blurred"] {}
---@field ["copy_mode:changed"] { active: boolean, query: string, match_count: integer, match_index: integer|nil, selecting: boolean, block: boolean }
---@field ["copy_mode:search_requested"] {}
---@field ["terminal_find:changed"] { pane_id: integer, session: integer, active: boolean, query: string, match_count: integer, match_index: integer|nil, complete: boolean }
---@field ["quick_select:changed"] { active: boolean, action: "open"|"copy" }
---@field ["quick_select:no_matches"] {}
---@field ["quick_select:action_executed"] { text: string, kind: HollowQuickSelectKind, action: "open"|"copy"|"callback"|"command"|"route", pattern_index: integer|nil }
---@field ["topbar:hover"] { id: string, mods: HollowKeyMods, shifted: boolean }
---@field ["topbar:leave"] {}
---@field ["topbar:click"] { id: string, mods: HollowKeyMods, shifted: boolean }
---@field ["bottombar:hover"] { id: string, mods: HollowKeyMods, shifted: boolean }
---@field ["bottombar:leave"] {}
---@field ["bottombar:click"] { id: string, mods: HollowKeyMods, shifted: boolean }
---@field ["sidebar:hover"] { id: string, mods: HollowKeyMods, shifted: boolean }
---@field ["sidebar:leave"] {}
---@field ["sidebar:click"] { id: string, mods: HollowKeyMods, shifted: boolean }
---@field ["overlay:hover"] { id: string, index: integer|nil }
---@field ["overlay:leave"] {}
---@field ["overlay:click"] { id: string, index: integer|nil }
---@field ["overlay:scroll"] { id: string, delta: number, index: integer }
---@field ["overlay:scrollbar"] { id: string, ratio: number, index: integer }
---@field ["selection:begin"] {}
---@field ["selection:cleared"] {}

---@alias HollowHtpValue nil|boolean|number|string|table
---@alias HollowEventHandle integer

--- Built-in token completions; custom palette keys and dotted paths remain valid.
---@alias HollowStyleToken
---| "fg"|"muted"|"detail"|"subtle"|"title"|"panel_bg"|"panel_border"|"divider"
---| "input_bg"|"input_fg"|"cursor_bg"|"cursor_fg"
---| "selected_bg"|"selected_fg"|"selected_detail_bg"|"selected_muted"
---| "selection_bg"|"selection_fg"|"hover_bg"|"hover_fg"
---| "primary_bg"|"primary_fg"|"destructive_bg"|"destructive_fg"|"button_emphasis_bg"|"kbd_fg"
---| "notify_fg"|"notify_levels.info"|"notify_levels.warn"|"notify_levels.error"|"notify_levels.success"
---| "counter"|"empty"|"scrollbar_track"|"scrollbar_thumb"
---| "bar_bg"|"bar_fg"|"status_bg"|"status_fg"|"tab_bar_bg"
---| "tab_active_bg"|"tab_active_fg"|"tab_inactive_bg"|"tab_inactive_fg"|"tab_hover_bg"|"tab_hover_fg"
---| "accent"|"warm"
---| (string & {})
---@alias HollowStyleColor HollowColor|HollowStyleToken|false False suppresses an earlier color layer.
---@alias HollowStyleLayer HollowStyle|false|nil Conditional layer; true is not a style.

---@class (exact) HollowUiColorPair
---@field fg? HollowStyleColor
---@field bg? HollowStyleColor

---@class HollowStyle
---@field padding? HollowUiBoxValue Overlay span padding in pixels; included in row sizing and click targets.
---@field margin? HollowUiBoxValue
---@field fg? HollowStyleColor
---@field bg? HollowStyleColor
---@field bold? boolean
---@field italic? boolean
---@field underline? boolean
---@field strikethrough? boolean
---@field dim? boolean
---@field id? string
---@field radius? number Rounded corner radius for bg/border rect
---@field border? HollowStyleColor Border color for bg rect outline
---@field border_size? number Border thickness in pixels
---@field background_extend? number
---@field close_fg? HollowStyleColor Bar tab close-button part.
---@field close_bg? HollowStyleColor Bar tab close-button part.
---@field close_hover_fg? HollowStyleColor Bar tab close-button part.
---@field close_hover_bg? HollowStyleColor Bar tab close-button part.
---@field close_radius? number Bar tab close-button part.
---@field selection_accent? HollowStyleColor Unrounded active tab selection stripe.
---@field hover? HollowStyle|false Overrides applied to hovered spans; false removes an earlier hover layer.
---@field on_click? fun(e: { id: string, mods?: HollowKeyMods })
---@field on_mouse_enter? fun(e: { id: string, mods?: HollowKeyMods })
---@field on_mouse_leave? fun(e: { id: string, mods?: HollowKeyMods })

---@alias HollowStyleValue HollowStyle|HollowColor
--- Internal flat visual snapshot. Identity and callbacks remain on nodes.
--- Surface adapters retain their existing pixel/unit rules.
---@class HollowUiComputedStyle
---@field fg? HollowColor
---@field bold boolean
---@field bg? HollowColor
---@field border? HollowColor
---@field border_size? number
---@field radius? number
---@field background_extend? number
---@field padding? { top: number, right: number, bottom: number, left: number }
---@field margin? { top: number, right: number, bottom: number, left: number }

---@alias HollowUiNodeStyle HollowStyle

---@class HollowUiStyleWrapper
---@field style HollowUiNodeStyle

---@alias HollowUiNodeEventPayload table<string, any>

---@class HollowUiChrome
---@field bg? HollowStyleColor
---@field border? HollowStyleColor
---@field border_size? integer
---@field alpha? integer
---@field radius? integer
---@field padding? HollowUiBoxValue
---@field margin? HollowUiBoxValue

---@class HollowSize
---@field rows integer
---@field cols integer
---@field width integer
---@field height integer

---@alias HollowFontSmoothing "grayscale"|"subpixel"
---@alias HollowFontHinting "none"|"light"|"normal"

---@class HollowFontInfo
---@field family string
---@field styles string[]

---@class HollowFontsNamespace
---@field list fun(): HollowFontInfo[]
---@field find fun(query: string): HollowFontInfo[]
---@field has fun(family: string, style?: string): boolean
---@field pick fun(candidates: string[], style?: string): string|nil

---@class HollowUiFontConfig
---@field size? number Dedicated UI font size in points (stays fixed across terminal zoom; omitted tracks `fonts.size`).
---@field line_height? number UI line height multiplier (defaults to `1.0` when a distinct UI font is set).
---@field embolden? number Synthetic weight boost for UI glyphs.
---@field regular_embolden? number
---@field bold_embolden? number
---@field family? string Installed font family name for UI chrome.
---@field regular? string Path or family name for the regular UI face.
---@field bold? string Path or family name for the bold UI face.
---@field fallbacks? string[] Extra fallback font paths or family names for UI text.

---@class HollowFontsConfig
---@field size number
---@field line_height? number
---@field padding_x? number
---@field padding_y? number
---@field smoothing? HollowFontSmoothing
---@field hinting? HollowFontHinting
---@field ligatures? boolean
---@field embolden? number
---@field regular_embolden? number
---@field bold_embolden? number
---@field italic_embolden? number
---@field bold_italic_embolden? number
---@field family? string
---@field regular? string
---@field bold? string
---@field italic? string
---@field bold_italic? string
---@field fallbacks? string[]
---@field ui? HollowUiFontConfig|string|false Dedicated GUI font configuration (family string, table, or `false` to inherit the terminal font).

---@class HollowCursorTrailConfig
---@field decay? integer
---@field min_distance? number
---@field color? string|false

---@class HollowCursorConfig
---@field style? HollowCursorStyle
---@field blink? boolean
---@field blink_rate? integer
---@field blink_timeout? integer
---@field bar_thickness? integer|false
---@field underline_thickness? integer
---@field hollow_thickness? integer
---@field trail? HollowCursorTrailConfig|false
---@field busy? HollowCursorStyle|false
---@field unfocused? HollowCursorStyle|false
---@field rounded? boolean

---@class HollowUnfocusedPaneConfig
---@field cursor? HollowCursorStyle|false Legacy alias for `cursor.unfocused`.
---@field dim? boolean|number
---@field dim_opacity? number

---@alias HollowDockHeaderItem "hide"|"undock"|"title"|"scope"|"edge"

---@class HollowFloatingPaneConfig
---@field border_radius? number Corner radius in pixels (0–64, default 8; 0 makes square corners)
---@field shadow_size? number Shadow spread in pixels (0–64, default 16; 0 hides the shadow)
---@field shadow_opacity? number Shadow opacity (0–1, default 0.45; 0 hides the shadow)
---@field pills? HollowFloatingPillConfig Automatic placement for minimized frames.

---@class HollowFloatingPillConfig
---@field anchor? "bottom_right"|"bottom_left"|"top_right"|"top_left" Default: "bottom_right".
---@field flow? "horizontal"|"vertical" Default: "horizontal".
---@field gap? number Gap between pills and inset from the tab edges (0–64, default 10).

---@class HollowDockHeaderConfig
---@field enabled? boolean Reserve a title strip above docked panes (default true)
---@field left? HollowDockHeaderItem[] Items from the left edge (default hide, undock; mirrored on left docks)
---@field center? HollowDockHeaderItem[] Centered items; titles shrink to fit (default title)
---@field right? HollowDockHeaderItem[] Items from the right edge (default scope; mirrored on left docks)

---@alias HollowBackgroundImageFit "cover"|"contain"|"stretch"|"tile"|"center"

---@class HollowBackgroundImageConfig
---@field path string PNG or JPEG file
---@field fit? HollowBackgroundImageFit Defaults to "cover"
---@field opacity? number 0..1, defaults to 1

---@class HollowBackgroundConfig
---@field backdrop? "none"|"acrylic"|"mica"|"mica_alt" Windows 11 22H2+ system material; default "none". Requires startup opacity below 1 to show through; ignored elsewhere
---@field opacity? number Default terminal background opacity, 0..1. Below 1 shows the desktop when the window was created transparent (decided at startup).
---@field image? string|HollowBackgroundImageConfig|false Image drawn behind the panes; false removes it
---@field shader? string|HollowBackgroundShaderConfig|false Ghostty-compatible GLSL shader drawn under the image; false removes it
---@field overlay? HollowBackgroundOverlayConfig|false Solid color over the shader and image; false removes it
---@field cell_opacity? number 0..1, default 1. Opacity of explicit cell backgrounds over the shader, image or overlay; selection, search and the block cursor stay opaque
---@field powerline_opacity? boolean Fade Powerline separators with cell_opacity, preserving normal text; default false
---@field powerline_glyphs? string[] Additional single-column Unicode characters; extends U+E0B0..U+E0BF, maximum 128 entries. Empty table clears extensions.

---@class HollowBackgroundOverlayConfig
---@field color? HollowHexColor Solid overlay color
---@field opacity? number 0..1, default 1

---@class HollowBackgroundShaderConfig
---@field path? string Shader file path
---@field opacity? number 0..1, default 1. Mix with the background colour; the shader's alpha is ignored and window transparency still applies
---@field brightness? number 0..1, default 1. Multiply shader RGB toward black independently of opacity
---@field animate? boolean Request redraws to animate the background (default true); false renders a static cached layer
---@field max_fps? integer Background shader refresh cap, 1..240 (default 60); 0 imposes no cap
---@field render_scale? number Background shader resolution per axis, clamped to 0.25..1 (default 1)
---@field unfocused_max_fps? integer Refresh cap while the window is unfocused, 0..240; 0 pauses the animation. Unset keeps `max_fps`; never raises it

---@alias HollowShaderAnimation "cursor"|"always"|"off"

---@class HollowScrollbarConfig
---@field enabled? boolean
---@field width? integer
---@field min_thumb_size? integer
---@field margin? integer
---@field jump_to_click? boolean
---@field track? HollowColor
---@field thumb? HollowColor
---@field thumb_hover? HollowColor
---@field thumb_active? HollowColor
---@field border? HollowColor

---@class HollowHyperlinksConfig
---@field enabled? boolean
---@field shift_click_only? boolean
---@field match_www? boolean
---@field prefixes? string
---@field delimiters? string
---@field trim_leading? string
---@field trim_trailing? string

---@alias HollowQuickSelectKind "url"|"ip"|"quote"|"filename"|"custom"

---@alias HollowLinkRouteSource "click"|"quick_select"

---@class HollowLinkRouteRequest
---@field url string Effective open target; can be URL or quick-select path
---@field text string Original matched text; OSC 8 links use their embedded URI
---@field pane HollowPane|nil Origin pane snapshot
---@field pane_id integer Origin pane ID
---@field mods HollowKeyMods Modifier chord, e.g. "<S>"; empty when unmodified
---@field source HollowLinkRouteSource
---@field kind HollowQuickSelectKind
---@field pattern_index integer|nil Custom quick-select pattern index

---@alias HollowLinkRouteResult { handled: true }|{ url: string }

---@class HollowRouteNamespace
---@field link fun(handler:fun(request:HollowLinkRouteRequest):HollowLinkRouteResult|false|nil):fun():boolean Register link handler; return unsubscribe function

---@class HollowQuickSelectActionContext
---@field kind HollowQuickSelectKind
---@field pattern_index integer|nil

---@class HollowQuickSelectCommandAction
---@field command string[] Command arguments; `{match}` is replaced with matched text

---@alias HollowQuickSelectAction "open"|"copy"|HollowQuickSelectCommandAction|fun(text:string, context:HollowQuickSelectActionContext)

---@class HollowQuickSelectPattern
---@field pattern string Lua string pattern
---@field action? HollowQuickSelectAction
---@field enabled? boolean

---@class HollowQuickSelectConfig
---@field actions? { url?: HollowQuickSelectAction, ip?: HollowQuickSelectAction, quote?: HollowQuickSelectAction, filename?: HollowQuickSelectAction }
---@field patterns? (string|HollowQuickSelectPattern)[] Additional Lua patterns; strings default to copy

---@class HollowWidgetBackdropConfig
---@field opacity? number Tint opacity multiplier (0–1, defaults to 1).
---@field blur? boolean Blur the scene behind translucent overlay panels (defaults to false).

---@class HollowConfig
---@field debug_overlay? boolean
---@field debug_terminal_trace? boolean
---@field backend? string
---@field vsync? boolean
---@field synchronized_output? boolean Hold terminal content during DEC synchronized output
---@field paste_protection? boolean Ask before pastes that could run commands, e.g. multiline text without bracketed paste (default true)
---@field terminal_menu? boolean Enable terminal context menus (default true)
---@field terminal_menu_items? (HollowTerminalMenuID|HollowTerminalMenuCallback)[] Replace the default terminal menu
---@field pane_controls? boolean|(HollowPaneControlID|HollowPaneControlButton)[] Enable defaults, disable, or replace the top-edge pane buttons
---@field hide_mouse_cursor_when_typing? boolean
---@field max_fps? integer
---@field command_timing? boolean
---@field load_default_keymaps? boolean
---@field padding? integer
---@field alternate_screen_padding? integer
---@field alternate_screen_resize_nudge? boolean Send a delayed resize cycle after entering alternate screen (default true)
---@field alternate_padding_x? integer
---@field alternate_padding_y? integer
---@field alternate_padding_left? integer
---@field alternate_padding_right? integer
---@field alternate_padding_top? integer
---@field alternate_padding_bottom? integer
---@field theme? string|HollowThemeSpec
---@field fonts? HollowFontsConfig
---@field scrollback? integer
---@field cols? integer
---@field rows? integer
---@field window_title? string
---@field window_width? integer
---@field window_height? integer
---@field restore_window_placement? boolean Windows: restore and save window placement (default true).
---@field window_titlebar_show? boolean
---@field top_bar_mode? HollowTopBarMode
---@field top_bar_height? integer
---@field top_bar_bg? HollowColor
---@field bottom_bar_show? boolean
---@field bottom_bar_height? integer
---@field bottom_bar_bg? HollowColor
---@field bottom_bar_draw_status? boolean
---@field scrollbar? HollowScrollbarConfig
---@field hyperlinks? HollowHyperlinksConfig
---@field quick_select? HollowQuickSelectConfig
---@field cursor? HollowCursorConfig
---@field unfocused_pane? HollowUnfocusedPaneConfig
---@field floating_pane? HollowFloatingPaneConfig
---@field dock_header? HollowDockHeaderConfig|boolean Dock title strip; false hides it
---@field bell? HollowBellConfig
---@field background? HollowBackgroundConfig
---@field widget_backdrop? HollowWidgetBackdropConfig
---@field custom_shader? string|string[]|false Ghostty-compatible post-process GLSL shaders, applied in order (max 8)
---@field shader_animation? HollowShaderAnimation|boolean "cursor" (default) animates briefly after cursor or focus changes; "always" every frame; false/"off" never
---@field shell? string|string[]
---@field default_domain? string
---@field domains? table<string, string|HollowDomainConfig>
---@field resume? HollowResumeConfig Program resume policy for persistent POSIX sessions
---@field env? table<string, string>
---@field workspace? HollowWorkspaceConfig
---@field watch_dirs? string[]

---@class HollowWorkspaceConfig
---@field auto_bootstrap? "always"|"never"
---@field default_layout? string

---@class HollowBellConfig
---@field visual? boolean
---@field audible? boolean Play a sound on Windows for terminal BEL; defaults to false.
---@field sound_path? string|false WAV path on Windows; false restores the bundled sound.
---@field visual_duration_ms? integer
---@field visual_color? string
---@field visual_alpha? integer

---@class HollowDomainPtyConfig
---@field mode? "dedicated"|"mux" Dedicated by default; mux shares a connector across matching live panes
---@field read_workers? integer Persistent mux reader threads 0–4 (default 4); 0 uses inline reads, not dedicated mode
---@field batch_jobs? 1|2 Compatibility setting (default 2); no effect with persistent mux readers

---@class HollowDomainConfig
---@field persist? boolean Experimental host-owned persistent workspaces; default false, Linux owner only
---@field restore? boolean Remember this domain's persistent sessions and reattach them at startup; default true when `persist` is set
---@field resume? HollowResumeConfig Override program resume policy for this domain
---@field upgrade? "handoff"|"retire_empty"|"never" How a Linux/WSL session owner from an older Hollow is replaced; `handoff` (default) execs the new agent in place and keeps live panes, `retire_empty` waits until it has no sessions, `never` leaves it running
---@field pty? HollowDomainPtyConfig Experimental agent terminal transport; applies only to agent-backed domains
---@field shell? string
---@field ssh? HollowSshDomainConfig
---@field wsl_distro? string
---@field default_cwd? string
---@field env? table<string, string>
---@field host? false|HollowWorkspaceHostDescriptor|{ path_style?: "posix"|"wsl" } Agent terminal host (dedicated by default). On Windows, WSL domains use it implicitly (falling back to wsl.exe); `false` opts out

---@class HollowDomain: HollowDomainConfig
---@field name string
---@field is_active boolean
---@field is_default boolean

---@alias HollowSshBackend "native"|"wsl"
---@alias HollowSshReuse "none"|"auto"
---@class HollowSshDomainConfig
---@field host? string
---@field user? string
---@field alias? string
---@field backend? HollowSshBackend
---@field reuse? HollowSshReuse

---@class HollowProgramStatus
---@field id string Hierarchical record id; empty string denotes root.
---@field state "idle"|"working"|"done"|"blocked"|"error"
---@field kind "none"|"permission"|"question"|"auth"
---@field progress? integer Percentage, when reported (0–100).
---@field app string Effective application name, inherited from nearest ancestor.
---@field title string Untrusted plain-text label, never markup.
---@field message string Untrusted plain-text description, never markup.
---@field attention boolean Unread blocked/error report received while pane inactive; focus acknowledges without deleting status.

---@class HollowPane
---@field id integer
---@field kind "terminal"|"lua" Content kind; terminal-only operations reject Lua panes.
---@field module? string Registered Lua factory name, absent on anonymous Lua panes.
---@field args? HollowUiPaneArgs Creation-time JSON args, not live Lua state.
---@field floating_bounds? HollowFloatingPaneBounds Current normalized bounds for floating panes.
---@field pid integer
---@field domain? string
---@field direction? "horizontal"|"vertical"
---@field split_ratio? number
---@field active_screen '"primary"|"alternate"'
---@field cwd string
---@field title string
---@field is_focused boolean
---@field is_floating boolean
---@field is_hidden boolean True when excluded from layout and focus; PTY continues running.
---@field is_minimized boolean True when the floating frame is shown as a pill.
---@field edge? "left"|"right"|"top"|"bottom" Window edge the pane is still docked to, when created with `split_pane({ edge = ... })`.
---@field dock? HollowPaneDock Window dock holding the pane; docked panes are in no tab.
---@field is_maximized boolean
---@field has_bell boolean
---@field busy boolean True while shell integration reports a running command.
---@field at_prompt boolean True after a shell readiness hook, until the next command or run submission.
---@field running? { command: string, ms: integer } Current shell command and elapsed time.
---@field last? { command?: string, status?: integer, took_ms?: integer } Most recently finished shell command.
---@field frame { x: integer, y: integer, width: integer, height: integer }
---@field foreground_process string
---@field program_status HollowProgramStatus[] OSC 7501 records, oldest updated first.
---@field resume? { program: string, cwd: string, time: integer } Latest saved OSC 7577 report in a persistent pane; time is Unix seconds.
---@field tags string[]
---@field size HollowSize

---@class HollowFileDropEvent
---@field paths string[] Original UTF-8 paths reported by the operating system
---@field pane HollowPane|nil Pane under drop position
---@field pane_id integer
---@field x number Window x coordinate
---@field y number Window y coordinate
---@field text string Default shell input text
---@alias HollowFileDropResult nil|boolean|string
---@alias HollowFileDropHandler fun(event: HollowFileDropEvent): HollowFileDropResult

---@class HollowTab
---@field id integer
---@field title string
---@field index integer
---@field is_active boolean
---@field panes HollowPane[]
---@field pane HollowPane

---@class HollowWorkspace
---@field id integer
---@field index integer
---@field name string
---@field domain? string
---@field session_id? string Host-owned persistent session ID; absent for ordinary workspaces
---@field session_host? string Stable owner host ID of a persistent workspace; absent from older owners
---@field session_state? "attached"|"taken"|"disconnected" Local attachment status; a taken view is frozen
---@field is_active boolean

---@class HollowMuxWorkspace: HollowWorkspace
---@field tabs HollowTab[]
---@field docks HollowPane[] This workspace's docks; global docks come from `term.docks()`.

---@alias HollowPaneSnapshot HollowPane
---@alias HollowTabSnapshot HollowTab
---@alias HollowWorkspaceSnapshot HollowWorkspace
---@alias HollowDomainSnapshot HollowDomain
---@alias HollowPaneSizeSnapshot HollowSize
---@alias HollowWindowSizeSnapshot HollowSize

---@class HollowNewTabOpts
---@field cmd? string|string[]
---@field cwd? string
---@field env? table<string, string>
---@field title? string
---@field domain? string
---@field command? string
---@field insert_at_end? boolean
---@field on_complete? fun(result: { success: boolean, tab_id?: integer })

---@class HollowPaneDock
---@field edge "left"|"right"|"top"|"bottom"
---@field scope "global"|"workspace" Global docks show in every workspace; workspace docks only in their own.
---@field workspace_id? integer Owning workspace for workspace docks.
---@field ratio number The dock's share of the window content.

---@class HollowDockPaneOpts
---@field edge "left"|"right"|"top"|"bottom"
---@field scope? "global"|"workspace" Default "global".
---@field ratio? number Share of the window content, strictly between 0 and 1; default 0.3.

---@class HollowSplitPaneOpts
---@field edge? "left"|"right"|"top"|"bottom" Dock a terminal pane along the full edge of the tiled layout (not floating).
---@field dock? "global"|"workspace" With `edge`, create the pane in a window dock that survives tab switches.
---@field direction? "horizontal"|"vertical"
---@field tag? string
---@field tags? string[]
---@field ratio? number
---@field domain? string
---@field cwd? string
---@field command? string
---@field command_mode? "send"|"spawn"
---@field close_on_exit? boolean
---@field floating? boolean
---@field fullscreen? boolean
---@field x? number
---@field y? number
---@field width? number
---@field height? number
---@field on_complete? fun(result: { success: boolean, pane_id?: integer })

---@class HollowWorkspaceOpenResult
---@field success boolean
---@field workspace_index? integer 1-based index of the published workspace
---@field status? "session_not_found"|"session_open_failed" Persistent open failure code
---@field error? string Persistent open failure reason
---@field outcome? "not_sent"|"uncertain"|"rejected" Whether the owner may have acted; never retried
---@field remote? string Owner error text, e.g. "SessionNotFound"
---@field session_id? string Reserved session ID for explicit recovery of an uncertain create; list/attach in original domain, never replay create

---@class HollowNewWorkspaceOpts
---@field cwd? string
---@field domain? string
---@field command? string
---@field name? string
---@field on_complete? fun(result: HollowWorkspaceOpenResult)

---@class HollowPromise<T>
---@field status fun(self: HollowPromise<T>): "pending"|"fulfilled"|"rejected"
---@field value fun(self: HollowPromise<T>): T|nil
---@field error fun(self: HollowPromise<T>): any
---@field next fun(self: HollowPromise<T>, on_resolve?: fun(value: T): any, on_reject?: fun(err: any): any): HollowPromise<any>
---@field catch fun(self: HollowPromise<T>, on_reject: fun(err: any): any): HollowPromise<any>
---@field await fun(self: HollowPromise<T>): T

---@class HollowAsyncNamespace
---@field run fun(fn: function): thread
---@field await fun(register: fun(resolve: fun(value: any), reject?: fun(err: any))): any
---@field promise fun(register: fun(resolve: fun(value: any), reject: fun(err: any))): HollowPromise<any>

---@class HollowWorkspaceBootstrapPane
---@field lua? string Registered GUI Lua pane factory; no PTY is spawned for this leaf.
---@field args? HollowUiPaneArgs Creation-time factory args.
---@field kind? "terminal"|"lua" Snapshot-style alternative to `lua` when used with `module`.
---@field module? string Factory name for snapshot-style Lua leaves.
---@field title? string Lua pane title override.
---@field tags? string[]
---@field cwd? string
---@field domain? string
---@field command? string
---@field command_mode? "send"|"spawn"
---@field close_on_exit? boolean
---@field floating? boolean
---@field minimized? boolean Start as a minimized floating pane; implies `floating`.
---@field split_from? integer One-based index of an earlier floating pane in the same tab to split within its frame.
---@field fullscreen? boolean
---@field hidden? boolean Created normally, then hidden once the tab is built (PTY keeps running).
---@field x? number
---@field y? number
---@field width? number
---@field height? number
---@field size? number
---@field direction? "horizontal"|"vertical"
---@field edge? "left"|"right"|"top"|"bottom" Dock a terminal split to the window edge; created after non-edge panes.
---@field main? boolean
---@field default? boolean

---@class HollowWorkspaceBootstrapTab
---@field name? string
---@field layout? "horizontal"|"vertical"
---@field panes HollowWorkspaceBootstrapPane[]

---@class HollowWorkspaceBootstrapSpec
---@field name? string
---@field tabs HollowWorkspaceBootstrapTab[]
---@field docks? HollowWorkspaceBootstrapPane[] Workspace docks; each needs `edge`, `size` is the dock ratio.
---@field global_docks? HollowWorkspaceBootstrapPane[] Window docks; skipped when the edge is already docked.

---@class HollowPaneMaximizeOpts
---@field show_background? boolean

---@class HollowFloatingPaneBounds
---@field x? number
---@field y? number
---@field width? number
---@field height? number

---@class HollowMovePaneOpts
---@field pane_id? integer
---@field id? integer
---@field direction "left"|"right"|"up"|"down"
---@field amount? number

---@class HollowUiSpanNode
---@field _type "span"
---@field text string
---@field style? HollowUiNodeStyle|HollowHexColor

---@class HollowUiSpacerNode
---@field _type "spacer"

---@class HollowUiIconNode
---@field _type "icon"
---@field name string
---@field style? HollowUiNodeStyle|HollowHexColor

---@class HollowUiGroupNode
---@field _type "group"
---@field children HollowUiRenderableNode[]
---@field style? HollowUiNodeStyle|HollowHexColor

---@alias HollowUiFormattedNode HollowUiSpanNode|HollowUiGroupNode
---@alias HollowUiFormattedValue string|HollowUiFormattedNode|HollowUiFormattedNode[]

---@class HollowUiTextShorthand: HollowStyle
---@field [1] string

---@alias HollowUiButtonVariant "default"|"primary"|"destructive"|"ghost"
---@alias HollowUiControlSize "sm"|"md"

---@class HollowUiButtonOptions
---@field variant? HollowUiButtonVariant Opts into the themed button recipe; raw buttons otherwise retain their style.
---@field size? HollowUiControlSize Opts into recipe spacing.
---@field disabled? boolean Suppresses click/hover callbacks and hover paint.
---@field theme? HollowUiTheme Select palette by default for recipe buttons; explicit partial palettes are authoritative.
---@field id string
---@field text? string
---@field wrap? 'words'|'newlines'|'none' Label wrapping when the button is shrunk (default `none`).
---@field text_align? 'left'|'center'|'right'
---@field style? HollowUiNodeStyle
---@field on_click? fun(e: { id: string })
---@field on_mouse_enter? fun(e: { id: string })
---@field on_mouse_leave? fun(e: { id: string })

---@alias HollowUiRenderableNode HollowUiSpanNode|HollowUiSpacerNode|HollowUiIconNode|HollowUiGroupNode
---@alias HollowUiInlineNode string|HollowUiRenderableNode|HollowUiTextShorthand
---@alias HollowUiChild HollowUiInlineNode|number|boolean|nil|HollowUiChild[]
---@alias HollowUiRowChild HollowUiRowNode|HollowUiColumnNode|boolean|nil|HollowUiRowChild[]

---@class HollowUiFormatColumnSpec
---@field text? string
---@field style? HollowUiNodeStyle|HollowHexColor
---@field width? number
---@field align? "left"|"right"

---@class HollowUiRowStyle
---@field fg? HollowStyleColor
---@field bg? HollowStyleColor
---@field bold? boolean
---@field radius? number
---@field hover? HollowUiRowStyle|false

---@class HollowUiRowOptions
---@field style? HollowUiRowStyle Row paint; only fg/bold inherit into children.
---@field variant? "selectable"
---@field selected? boolean Explicit model selection, independent of pointer hover.
---@field theme? HollowUiTheme Optional partial palette for this row.
---@field id? string
---@field hoverable? boolean
---@field fill_bg? HollowColor|HollowStyleToken|false
---@field fill_radius? number
---@field accent_bar? HollowColor|HollowStyleToken|false
---@field divider? HollowColor|HollowStyleToken
---@field scrollbar_track? boolean
---@field scrollbar_thumb? boolean
---@field scrollbar_id? string
---@field scrollbar_thumb_ratio? number
---@field scrollbar_thumb_size? number
---@field scrollbar_track_color? HollowStyleColor
---@field scrollbar_thumb_color? HollowStyleColor

---@class HollowUiRowNode
---@field style? HollowUiRowStyle Row paint; only fg/bold inherit into children.
---@field variant? "selectable"
---@field selected? boolean Explicit model selection, independent of pointer hover.
---@field theme? HollowUiTheme Optional partial palette for this row.
---@field _type "row"
---@field children HollowUiRenderableNode[]
---@field id? string
---@field hoverable boolean
---@field fill_bg? HollowColor|HollowStyleToken|false
---@field fill_radius? number
---@field accent_bar? HollowColor|HollowStyleToken|false
---@field divider? HollowColor|HollowStyleToken
---@field scrollbar_track boolean
---@field scrollbar_thumb boolean
---@field scrollbar_id? string
---@field scrollbar_thumb_ratio? number
---@field scrollbar_thumb_size? number
---@field scrollbar_track_color? HollowStyleColor
---@field scrollbar_thumb_color? HollowStyleColor

---@class HollowUiColumnNode
---@field _type "column"
---@field children HollowUiRowNode[]

---@alias HollowUiRow HollowUiRowNode
---@alias HollowUiRows HollowUiRowNode[]

---@class HollowUiTabState
---@field id integer|nil
---@field title string
---@field index integer
---@field is_active boolean
---@field is_hovered boolean
---@field is_hover_close boolean
---@field pane HollowPane|nil
---@field panes HollowPane[]

---@class HollowUiWorkspaceState
---@field index integer
---@field name string
---@field is_active boolean
---@field active_index integer
---@field count integer

---@class HollowUiBarNodeOptionsBase
---@field _type? string
---@field style? HollowUiNodeStyle|HollowHexColor|fun(state:any, ctx?:HollowWidgetCtx): HollowUiNodeStyle|HollowHexColor|nil
---@field fit? "content"|"fill"

---@class HollowUiBarNodeBase: HollowUiBarNodeOptionsBase
---@field _type string

---@class HollowUiBarNodePayload
---@field id string
---@field mods HollowKeyMods
---@field shifted boolean
---@field bounds? HollowUiMenuAnchor Rendered bounds in window pixels, when available

---@alias HollowTerminalMenuID "copy"|"paste"|"split_right"|"split_down"|"float"|"minimize"|"hide"|"zoom"|"dock"|"move"|"close"|"separator"

---@class HollowTerminalMenuCallback
---@field label string
---@field icon? string Optional leading glyph
---@field action fun(pane: HollowPane)

---@alias HollowPaneControlID "split_right"|"split_down"|"float"|"minimize"|"zoom"|"close"|"copy"|"paste"|"hide"

---@class HollowPaneControlButton
---@field action HollowPaneControlID|fun(pane: HollowPane)
---@field label? string Tooltip label (required for callbacks)
---@field icon? string Button glyph (required for callbacks)
---@field alternate_label? string Tooltip label when a Float or Zoom button is active
---@field alternate_icon? string Button glyph when a Float or Zoom button is active
---@field shortcut_action? string Action whose current shortcut appears in the tooltip; empty hides the hint

---@class HollowUiMenuAnchor
---@field x number
---@field y number
---@field width? number
---@field height? number

---@class HollowUiMenuItem
---@field label? string
---@field icon? string Optional leading glyph
---@field action? fun()
---@field submenu? HollowUiMenuItem[] Show a single level of child items instead of running an action
---@field disabled? boolean
---@field separator? boolean

---@alias HollowUiMenuCloseReason "escape"|"outside"|"selection"|"invalidated"

---@class HollowUiMenuOptions
---@field anchor HollowUiMenuAnchor Pointer position or bounds in window pixels
---@field items HollowUiMenuItem[]
---@field valid? fun(): boolean Rechecked before interaction and rendering
---@field on_close? fun(reason: HollowUiMenuCloseReason)

---@class HollowUiMenu
---@field close fun(reason?: HollowUiMenuCloseReason)

---@class HollowUiBarTabsOptions: HollowUiBarNodeOptionsBase
---@field fit? "fill"|"content"
---@field max_width? number
---@field format? fun(tab: HollowUiTabState, ctx?:HollowWidgetCtx): HollowUiFormattedValue
---@field style? HollowUiNodeStyle|HollowHexColor|fun(tab: HollowUiTabState, ctx?:HollowWidgetCtx): HollowUiNodeStyle|HollowHexColor|nil

---@class HollowUiBarTabsNode: HollowUiBarTabsOptions
---@field _type "bar_tabs"

---@class HollowUiBarWorkspaceOptions: HollowUiBarNodeOptionsBase
---@field format? fun(workspace: HollowUiWorkspaceState, ctx?:HollowWidgetCtx): HollowUiFormattedValue
---@field style? HollowUiNodeStyle|HollowHexColor|fun(workspace: HollowUiWorkspaceState, ctx?:HollowWidgetCtx): HollowUiNodeStyle|HollowHexColor|nil

---@class HollowUiBarWorkspaceNode: HollowUiBarWorkspaceOptions
---@field _type "bar_workspace"

---@class HollowUiBarTimeOptions: HollowUiBarNodeOptionsBase
---@field style? HollowUiNodeStyle|HollowHexColor

---@class HollowUiBarTimeNode: HollowUiBarTimeOptions
---@field _type "bar_time"
---@field format string

---@class HollowUiBarKeyLegendOptions: HollowUiBarNodeOptionsBase
---@field style? HollowUiNodeStyle|HollowHexColor

---@class HollowUiBarKeyLegendNode: HollowUiBarKeyLegendOptions
---@field _type "bar_key_legend"

---@class HollowUiBarCustomNode
---@field _type "bar_custom"
---@field id? string
---@field style? HollowUiNodeStyle
---@field window_action? "maximize"
---@field render fun(ctx: HollowWidgetCtx): HollowUiFormattedValue
---@field on_click? fun(e: { id: string, mods: HollowKeyMods, shifted: boolean })
---@field on_mouse_enter? fun(e: { id: string, mods: HollowKeyMods, shifted: boolean })
---@field on_mouse_leave? fun(e: { id: string, mods?: HollowKeyMods })
---@class HollowUiBarCustomOptions
---@field id? string
---@field style? HollowUiNodeStyle
---@field window_action? "maximize" Mark a top-bar button as the native window maximize control (enables Windows 11 Snap Layouts when `window_titlebar_show = false`).
---@field render fun(ctx:HollowWidgetCtx):HollowUiFormattedValue|HollowUiSegment|HollowUiNodeStyle|nil
---@field on_click? fun(payload:HollowUiNodeEventPayload)
---@field on_mouse_enter? fun(payload:HollowUiNodeEventPayload)
---@field on_mouse_leave? fun(payload:HollowUiNodeEventPayload)

---@class HollowWidgetCtxTerm
---@field tab HollowTab|nil
---@field pane HollowPane|nil
---@field tabs HollowTab[]
---@field workspace HollowWorkspace|nil
---@field workspaces HollowWorkspace[]

---@class HollowWidgetCtxTime
---@field epoch_ms integer
---@field iso string

---@class HollowWidgetCtx
---@field term HollowWidgetCtxTerm
---@field size HollowSize
---@field time HollowWidgetCtxTime

---@class HollowUiFlatNode
---@field text string
---@field spacer? boolean
---@field style? HollowStyle

---@class HollowUiSegment
---@field fallback_style? {fg?: HollowColor, bg?: HollowColor, selection_accent?: HollowColor} Optional native-tab paint defaults, independent of layout.
---@field padding? {top:number,right:number,bottom:number,left:number} Normalized overlay span padding in pixels.
---@field text string
---@field fg? HollowColor
---@field bg? HollowColor
---@field bold? boolean
---@field id? string
---@field spacer? boolean When true, pushes subsequent segments to the right edge of the row
---@field segments? HollowUiSegment[]
---@field kind? string
---@field radius? number Rounded corner radius for bg/border rect
---@field border? HollowColor Border color for bg rect outline
---@field border_size? number Border thickness in pixels

---@class HollowUiTabsLayout
---@field kind "tabs"
---@field fit "content"|"fill"
---@field max_width? number
---@field tabs HollowUiSegment[]

---@class HollowUiRowPaint
---@field hover_bg? HollowColor Lua-owned hover paint, with native compatibility fallback.
---@field fill_bg? HollowColor
---@field fill_radius? number
---@field accent_bar? HollowColor|false
---@field divider? HollowColor
---@field scrollbar_track boolean
---@field scrollbar_thumb boolean
---@field scrollbar_id? string
---@field scrollbar_thumb_ratio? number
---@field scrollbar_thumb_size? number
---@field scrollbar_track_color? HollowColor
---@field scrollbar_thumb_color? HollowColor

---@class HollowUiSidebarState
---@field style? {fg?: HollowColor, bg?: HollowColor, border?: HollowColor, alpha?: number}
---@field row_styles? HollowUiRowPaint[] Optional row-paint metadata; rows retain their legacy segment-array shape.
---@field side "left"|"right"
---@field width integer
---@field reserve boolean
---@field rows HollowUiSegment[][]

---@alias HollowWidgetRenderResult HollowUiColumnNode|HollowUiRowNode|nil

---@class HollowWidget
---@field style? HollowStyle|HollowUiChrome Surface paint; explicit overlay chrome fields win.
---@field layout? { padding?: HollowUiBoxValue, margin?: HollowUiBoxValue }
---@field _kind? string
---@field _palette? table Internal resolved palette, including instance overrides.
---@field _theme_backdrop? boolean Internal marker for a theme-owned default backdrop.
---@field render fun(ctx: HollowWidgetCtx): HollowWidgetRenderResult
---@field on_event? fun(name: string, e: any)
---@field on_key? fun(key: string, mods: HollowKeyMods): boolean
---@field on_mount? fun()
---@field on_unmount? fun()
---@field height? number
---@field max_height? number
---@field width? number
---@field side? HollowSidebarSide
---@field align? HollowOverlayAlign|string
---@field backdrop? HollowOverlayBackdropValue
---@field chrome? HollowUiChrome|boolean
---@field hidden? boolean
---@field reserve? boolean
---@field _notify? boolean
---@field _modal? boolean
---@field _expires_at? integer

---@alias HollowUiWidget HollowWidget
---@alias HollowUiWidgetOptions HollowWidget

---@class HollowUiTopbarOptions: HollowWidget
---@field height? integer

---@class HollowUiTopbarCwdOptions
---@field style? HollowUiNodeStyle|HollowHexColor
---@field format? fun(pane: HollowPane|nil, ctx?: HollowWidgetCtx): HollowUiFormattedValue|nil

---@class HollowUiTopbarSeparatorOptions
---@field text? HollowUiFormattedValue
---@field value? HollowUiFormattedValue
---@field style? HollowUiNodeStyle|HollowHexColor

---@class HollowUiTopbarTimeOptions
---@field format? string
---@field style? HollowUiNodeStyle|HollowHexColor

---@class HollowUiTopbarButtonOptions
---@field id? string
---@field text? string
---@field style? HollowUiNodeStyle
---@field tooltip? boolean|string Shows the built-in label by default. Use `false` to hide it or a string to replace it.
---@field tooltip_shortcut? boolean Set to false to hide the action’s shortcut.

---@class HollowUiTopbarNewTabOptions: HollowUiTopbarButtonOptions
---@field shifted_text? string

---@class HollowUiTopbarMaximizeOptions: HollowUiTopbarButtonOptions
---@field restore_text? string Replacement icon or text shown while the window is maximized.

---@class HollowUiTopbarConfigureOptions
---@field height? integer
---@field style? HollowUiNodeStyle|HollowHexColor
---@field layout? { padding?: HollowUiBoxValue, margin?: HollowUiBoxValue }
---@field workspace? false|HollowUiBarWorkspaceOptions
---@field tabs? false|HollowUiBarTabsOptions
---@field separator? false|string|HollowUiTopbarSeparatorOptions
---@field new_tab? false|HollowUiTopbarNewTabOptions
---@field split_right? boolean|HollowUiTopbarButtonOptions Split the active pane side by side. Enabled in the shipped config.
---@field split_down? boolean|HollowUiTopbarButtonOptions Split the active pane top to bottom. Enabled in the shipped config.
---@field minimize? boolean|HollowUiTopbarButtonOptions Minimize the window. Off by default.
---@field maximize? boolean|HollowUiTopbarMaximizeOptions Toggle window maximization. Off by default.
---@field close? boolean|HollowUiTopbarButtonOptions Close the window. Off by default.
---@field cwd? false|HollowUiTopbarCwdOptions
---@field key_legend? false|HollowUiBarKeyLegendOptions
---@field time? false|string|HollowUiTopbarTimeOptions
---@field hidden_panes? false Hide the badge counting the active tab's hidden panes (shown by default).

---@class HollowUiBottombarOptions: HollowWidget
---@field height? integer

---@class HollowUiSidebarOptions: HollowWidget
---@field style? {fg?: HollowColor|HollowStyleToken, bg?: HollowColor|HollowStyleToken, border?: HollowColor|HollowStyleToken, alpha?: number} Sidebar surface paint, independent of layout.
---@field side? HollowSidebarSide
---@field width? integer
---@field reserve? boolean

---@class HollowUiOverlayOptions
---@field style? HollowUiChrome Surface paint below explicit chrome fields.
---@field render fun(ctx: HollowWidgetCtx): HollowWidgetRenderResult
---@field on_key? fun(key: string, mods: HollowKeyMods): boolean
---@field on_mount? fun()
---@field on_unmount? fun()
---@field align? HollowOverlayAlign
---@field backdrop? HollowOverlayBackdropValue
---@field width? integer
---@field height? integer
---@field chrome? HollowUiChrome

---@class HollowUiNotifyAction
---@field label string
---@field fn fun() Runs on click; the toast is dismissed afterwards.
---@field kind? "primary"|"default"|"destructive" Button variant; the first action defaults to `"primary"`.

---@class HollowUiNotifyOptions
---@field pane_id? integer Originating pane for activity history and background detection.
---@field level? HollowNotifyLevel
---@field title? string Bold heading above the message.
---@field icon? string|false Icon name from `hollow.ui.icons` or a raw glyph; defaults to the level icon, `false` hides it.
---@field ttl? number
---@field action? HollowUiNotifyAction Shorthand for a single-entry `actions`.
---@field actions? HollowUiNotifyAction[] Buttons on their own row below the message.
---@field id? string
---@field align? HollowOverlayAlign
---@field backdrop? HollowOverlayBackdropValue
---@field chrome? HollowUiChrome|boolean
---@field theme? HollowUiTheme

---@class HollowUiInputOptions
---@field prompt? string
---@field default? string
---@field placeholder? string Hint shown when the input is empty.
---@field confirm_label? string Show Cancel and a primary button with this label.
---@field backdrop? HollowOverlayBackdropValue
---@field width? integer
---@field height? integer
---@field chrome? HollowUiChrome|boolean
---@field theme? HollowUiTheme
---@field align? HollowOverlayAlign
---@field on_confirm fun(value: string)
---@field on_cancel? fun()

---@class HollowUiInputState
---@field prompt string
---@field value string

---@class HollowUiSelectAction
---@field name string
---@field fn fun(item: any)
---@field key? string
---@field desc? string|fun(item: any|nil): string
---@field when? fun(item: any|nil): boolean Show and enable this action only when the selected item matches.
---@field scope? "row" Marks an action that targets the selected row; its hint renders apart from global hints.

---@class HollowUiConfirmButton
---@field text string
---@field value? any
---@field style? "default"|"primary"|"secondary"|"destructive"
---@field on_confirm? fun()

---@class (exact) HollowUiDialogButton
---@field _button true
---@field id string
---@field text string
---@field kind "default"|"primary"|"destructive"
---@field on_click? fun(e: { id: string })

---@class HollowUiConfirmOptions
---@field prompt string
---@field title? string
---@field buttons? HollowUiConfirmButton[]
---@field backdrop? HollowOverlayBackdropValue
---@field width? integer
---@field height? integer
---@field chrome? HollowUiChrome|boolean
---@field theme? HollowUiTheme
---@field align? HollowOverlayAlign
---@field on_confirm? fun(value: any)
---@field on_cancel? fun()

---@class HollowUiModalHandle
---@field widget table
---@field close fun()
---@field invalidate fun()
---@field schedule_refresh fun(delay_ms: number) Request a future refresh while mounted; callbacks become inert after close.

---@class HollowUiDialogButtonOptions
---@field id? string
---@field text string
---@field kind? "default"|"primary"|"destructive"
---@field on_click? fun(e: { id: string })

---@class (exact) HollowUiListNav
---@field index integer
---@field count integer
---@field resize fun(new_n: integer)
---@field set fun(i: integer)
---@field next fun()
---@field prev fun()
---@field move fun(delta: integer)
---@field first fun()
---@field last fun()
---@field handlers table<string, function>

---@class (exact) HollowUiScrollNav
---@field index integer
---@field count integer
---@field resize fun(new_n: integer)
---@field visible_range fun(items: any[], budget: integer): integer, integer, boolean, integer, number, number
---@field scroll_to_ratio fun(items: any[], ratio: number, budget: integer)
---@field page_down fun()
---@field page_up fun()
---@field handlers table<string, function>

---@class (exact) HollowUiTextInput
---@field value string
---@field cursor integer
---@field on_change? fun(value: string)
---@field set fun(value: string, cursor?: integer)
---@field render fun(theme: table): any[]
---@field handlers table<string, function>

---@class (exact) HollowUiDialogOptions
---@field title? string
---@field body? table[]
---@field footer? (HollowUiDialogButton|{ text: string, kind?: string, id?: string, on_click?: fun(e: { id: string }) })[]
---@field selected? integer
---@field hovered? integer

---@class HollowUiModalSpec
---@field exclusive? boolean Defaults to true: blocks new composed overlays while open. False allows stacking without unmounting this surface; existing exclusive dialogs still block opening.
---@field theme? HollowUiTheme|string Widget-kind name for a live palette, or an authoritative explicit palette table.
---@field render fun(theme: HollowUiTheme, state: table, ctx: HollowUiLayoutContext): HollowUiLayoutNode, number? Clay tree and optional preferred content height in pixels.
---@field keys? function
---@field width? integer|fun(): integer? Columns; a function is re-read after each render
---@field height? integer
---@field max_height? integer
---@field chrome? table|boolean
---@field align? string
---@field center_content? boolean Balance vertical panel padding around modal content.
---@field backdrop? any
---@field pass_unhandled_keys? boolean With a backdrop, return keys `keys` did not consume to the keymap instead of swallowing them.
---@field on_event? function
---@field layout_live? boolean Rebuild on every preparation; use only for providers without explicit invalidation.
---@field semantic_hover? boolean Invalidate the render snapshot when hover state changes; native background hover needs no rebuild.
---@field layout_events? string[] Event names that invalidate the native snapshot while mounted.
---@field layout_refresh_after? fun(): number|nil Delay in milliseconds until the next time-dependent update; nil schedules none.
---@field on_mount? fun()
---@field on_unmount? fun()

---@class HollowUiSelectState
---@field index integer
---@field query string
---@field scroll_top integer

---@class HollowUiSelectEntry
---@field item any
---@field label_nodes HollowUiRenderableNode[]
---@field label_text string
---@field detail_nodes HollowUiRenderableNode[]|nil
---@field detail_text string|nil
---@field source_index integer
---@field score number

---@class HollowUiSelectOptions
---@field on_selection_changed? fun(item: any|nil) Initial selection and changes; nil when empty. Live table items should have stable id values or references.
---@field layout_live? boolean Callable sources default to live rebuilding; false requires explicit layout events or invalidation.
---@field layout_events? string[] Native snapshot invalidation events while mounted.
---@field layout_refresh_after? fun(): number|nil Native snapshot refresh delay in milliseconds.
---@field on_mount? fun()
---@field on_unmount? fun()
---@field layout_label? fun(item: any, ctx: HollowUiLayoutContext, view: { id: string, query: string, selected: boolean, hovered: boolean, theme: HollowUiTheme, width?: integer }): HollowUiLayoutNode|nil Optional Clay label tree; `width` is the resolved dialog width in columns; nil uses the normal label, which still supplies search/semantics.
---@field items any[]|fun(): any[] Live providers are evaluated on each render; avoid blocking work.
---@field label? fun(item: any): HollowUiInlineNode|HollowUiInlineNode[]
---@field search_text? fun(item: any): string|nil
---@field group_by? fun(item: any): string Optional lexically ordered category key; search ranks within categories
---@field group_label? fun(group: string): string Category heading text (defaults to key)
---@field group_item? fun(group: string): any Action payload for keyboard-focusable category headings
---@field group_create? fun(group: string) Adds a trailing + button to headings whose payload has a domain
---@field group_colors? fun(group: string): HollowUiColorPair|nil Category title/row paint; geometry is unaffected
---@field group_meta? fun(group: string): string|nil Muted status text at the end of a heading
---@field item_indent? number Item content indent in cells; defaults to 2
---@field detail? fun(item: any): HollowUiInlineNode|HollowUiInlineNode[]
---@field prompt? string
---@field fuzzy? boolean
---@field query? string
---@field backdrop? HollowOverlayBackdropValue
---@field width? integer|fun(): integer? Columns; a function is re-read after each render
---@field height? integer
---@field max_height? integer
---@field chrome? HollowUiChrome|boolean
---@field theme? HollowUiTheme
---@field actions HollowUiSelectAction[]
---@field on_cancel? fun()

---@alias HollowActionCategory "tab"|"pane"|"workspace"|"window"|"scroll"|"copy_mode"|"general"|"user"|string

---@alias HollowShapeRule string|(fun(value: any): boolean)|table|HollowShapeSchema<any>
---@alias HollowShapeParser fun(value: any, path: string): boolean, any
---@alias HollowShapeRuleParser fun(value: any, rule: HollowShapeRule, path: string): boolean, any

---@class HollowShapeObjectOptions
---@field strict? boolean

---@class HollowShapeSchema<T>
---@field __index HollowShapeSchema<any>
---@field _parse HollowShapeParser
---@field parse fun(self: HollowShapeSchema<T>, value: any, message?: string): T
---@field safe_parse fun(self: HollowShapeSchema<T>, value: any): HollowShapeResult<T>
---@field check fun(self: HollowShapeSchema<T>, value: any): boolean
---@field is fun(self: HollowShapeSchema<T>, value: any): boolean
---@field optional fun(self: HollowShapeSchema<T>): HollowShapeSchema<T|nil>
---@field nullable fun(self: HollowShapeSchema<T>): HollowShapeSchema<T|nil>
---@field default fun(self: HollowShapeSchema<T>, value: T): HollowShapeSchema<T>
---@field array fun(self: HollowShapeSchema<T>): HollowShapeSchema<T[]>
---@field constraint fun(self: HollowShapeSchema<T>, fn: (fun(value: T): boolean), message?: string): HollowShapeSchema<T>
---@field min fun(self: HollowShapeSchema<T>, value: number): HollowShapeSchema<T>
---@field max fun(self: HollowShapeSchema<T>, value: number): HollowShapeSchema<T>
---@field transform fun(self: HollowShapeSchema<T>, fn: fun(value: T): any): HollowShapeSchema<any>
---@field convert fun(self: HollowShapeSchema<T>, fn: fun(value: T): any): HollowShapeSchema<any>
---@field or_ fun(self: HollowShapeSchema<T>, other: HollowShapeRule): HollowShapeSchema<T>

---@class HollowShapeResult<T>
---@field success boolean
---@field data? T
---@field error? string

---@class HollowShapeNamespace
---@field validate fun(value: any, spec: HollowShapeRule, message?: string): any
---@field parse fun(value: any, spec: HollowShapeRule, message?: string): any
---@field safe_parse fun(value: any, spec: HollowShapeRule, message?: string): HollowShapeResult<any>
---@field check fun(value: any, spec: HollowShapeRule): boolean
---@field is fun(value: any, spec: HollowShapeRule): boolean
---@field is_schema fun(value: any): boolean
---@field expect fun(condition: boolean, message: string): boolean
---@field assert fun(condition: boolean, message: string): boolean
---@field object fun(spec: table<any, HollowShapeRule>, options?: HollowShapeObjectOptions): HollowShapeSchema<table>
---@field strict_object fun(spec: table<any, HollowShapeRule>): HollowShapeSchema<table>
---@field array fun(item?: HollowShapeRule): HollowShapeSchema<table>
---@field enum fun(values: any[]): HollowShapeSchema<any>
---@field one_of fun(values: any[]): HollowShapeSchema<any>
---@field literal fun(value: any): HollowShapeSchema<any>
---@field union fun(first: HollowShapeRule|HollowShapeRule[], ...: HollowShapeRule): HollowShapeSchema<any>
---@field optional fun(rule: HollowShapeRule): HollowShapeSchema<any>
---@field nullable fun(rule: HollowShapeRule): HollowShapeSchema<any>
---@field custom fun(predicate: fun(value: any): boolean, description?: string): HollowShapeSchema<any>
---@field constraint fun(rule: HollowShapeRule, predicate: fun(value: any): boolean, description?: string): HollowShapeSchema<any>
---@field transform fun(rule: HollowShapeRule, transformer: fun(value: any): any): HollowShapeSchema<any>
---@field convert fun(rule: HollowShapeRule, converter: fun(value: any): any): HollowShapeSchema<any>
---@field any fun(): HollowShapeSchema<any>
---@field unknown fun(): HollowShapeSchema<any>
---@field string fun(): HollowShapeSchema<string>
---@field number fun(): HollowShapeSchema<number>
---@field integer fun(): HollowShapeSchema<integer>
---@field boolean fun(): HollowShapeSchema<boolean>
---@field function fun(): HollowShapeSchema<function>
---@field thread fun(): HollowShapeSchema<thread>
---@field userdata fun(): HollowShapeSchema<userdata>
---@field table fun(): HollowShapeSchema<table>

---@class HollowActionSpec
---@field run fun(...: any): any
---@field desc? string
---@field category? HollowActionCategory
---@field workspace_targetable? boolean
---@field available? fun(ctx: HollowActionContext): boolean Fast, synchronous check; only true shows action in palette
---@field keys? string[] Default chords registered with this action
---@field arguments? HollowShapeSchema<any> Opt-in schema for named arguments; use strict_object to reject unknown fields

---@class HollowActionResult
---@field success boolean
---@field status "ok"|"unknown_action"|"invalid_context"|"invalid_arguments"|"action_failed"
---@field value? any First callback return value; not an asynchronous completion signal
---@field error? string

---@class HollowActionContext
---@field name string Action being invoked or checked
---@field args table Original positional arguments, with n recording their count (including nils)
---@field origin string Invocation source: lua, key, palette, or caller-supplied metadata
---@field caller? table Caller metadata only; never targeting or authorization
---@field pane? HollowPane Current pane snapshot
---@field tab? HollowTab Current tab snapshot
---@field workspace? HollowWorkspace Current workspace snapshot

---@class HollowPaletteEntry
---@field name string
---@field desc string
---@field category HollowActionCategory
---@field chords string[]
---@field run fun()
---@field available? fun(ctx: HollowActionContext): boolean Registry predicate used by the command palette
---@field workspace_targetable? boolean
---@field arguments? HollowShapeSchema<any>

---@class HollowUiCommandPaletteOptions
---@field prompt? string
---@field query? string
---@field backdrop? HollowOverlayBackdropValue
---@field width? integer
---@field height? integer
---@field chrome? HollowUiChrome|boolean
---@field theme? HollowUiTheme
---@field on_confirm? fun(entry: HollowPaletteEntry)
---@field on_cancel? fun()

---@class HollowEventListener
---@field name string
---@field handler fun(payload:any)
---@field once boolean
---@field filter? boolean

---@alias HollowEventHandleMap table<integer, HollowEventListener>
---@alias HollowEventListenerMap table<string, integer[]>

---@class HollowEventState
---@field builtin_names table<string, boolean>
---@field handles HollowEventHandleMap
---@field listeners HollowEventListenerMap
---@field next_handle integer

---@class HollowConfigState
---@field values table<string, any>

---@class HollowKeymapBinding
---@field action any
---@field desc string|nil

---@class HollowKeymapModeState
---@field bindings HollowKeymapBindingStore
---@field sequence_bindings HollowKeymapSequenceNode
---@field leader_bindings HollowKeymapSequenceNode

---@alias HollowKeymapBindingStore table<string, table<integer, HollowKeymapBinding>>
---@alias HollowKeymapSequenceChildren table<string, table<integer, HollowKeymapSequenceNode>>

---@class HollowKeymapSequenceNode
---@field action any
---@field desc string|nil
---@field group_desc? string
---@field children HollowKeymapSequenceChildren

---@class HollowKeymapLeader
---@field key string
---@field mods integer

---@class HollowKeymapState
---@field modes table<HollowKeyMode, HollowKeymapModeState>
---@field leader HollowKeymapLeader|nil
---@field sequence_timeout_ms integer
---@field leader_timeout_ms integer
---@field sequence_started_at_ms integer|nil
---@field sequence_pending_until integer|nil
---@field sequence_active_node HollowKeymapSequenceNode|nil
---@field sequence_steps string[]
---@field sequence_prefix string|nil
---@field active_mode HollowKeyMode

---@class HollowUiState
---@field mounted_topbar HollowUiWidget|nil
---@field configured_topbar HollowUiTopbarConfigureOptions|nil
---@field topbar_hovered_id string|nil
---@field topbar_hovered_shifted boolean
---@field mounted_bottombar HollowUiWidget|nil
---@field bottombar_hovered_id string|nil
---@field bottombar_hovered_shifted boolean
---@field mounted_sidebar HollowUiWidget|nil
---@field sidebar_visible boolean
---@field sidebar_docked boolean
---@field overlay_stack HollowUiWidget[]
---@field notifications HollowUiWidget[]

---@class HollowCopyModeState
---@field active boolean
---@field query string
---@field hud HollowUiWidget|nil
---@field selecting boolean
---@field block boolean
---@field pending_g boolean
---@field match_count integer
---@field match_index integer|nil
---@field prompt_depth integer|nil

---@class HollowState
---@field host_api HollowHostBridge
---@field config HollowConfigState
---@field events HollowEventState
---@field keymap HollowKeymapState
---@field ui HollowUiState
---@field copy_mode HollowCopyModeState|nil
---@field quick_select { active: boolean, action: "open"|"copy" }|nil

---@class HtpQueryContext
---@field pane HollowPane
---@field params table<string, any>

---@class HtpEmitContext
---@field pane HollowPane
---@field payload any

---@class HollowProcess
---@field status fun(self: HollowProcess): "running"|"finished"
---@field result fun(self: HollowProcess): HollowProcessRunResult|nil
---@field cancel fun(self: HollowProcess)
---@field kill fun(self: HollowProcess) Alias for cancel
---@field wait fun(self: HollowProcess): HollowProcessRunResult Coroutine only
---@field next fun(self: HollowProcess, callback: fun(result: HollowProcessRunResult)): HollowPromise

---@class HollowProcessRunResult
---@field code integer
---@field stdout string
---@field stderr string
---@field error? string Spawn, timeout, cancellation, or output limit failure
---@field canceled? boolean

---@class HollowProcessOpts
---@field cmd string|string[] Executable or argv; no implicit shell parsing
---@field cwd? string
---@field env? table<string, string> Overrides inherited environment
---@field timeout_ms? integer Default 30000; maximum 86400000
---@field output_limit? integer Per stream bytes; default 1 MiB, maximum 16 MiB
---@field on_complete? fun(result: HollowProcessRunResult)

---@class HollowProcessRunOpts
---@field hide_window? boolean Defaults to true on the host bridge

---@class HollowActionNamespace
---@field register fun(name: string, spec: HollowActionSpec)
---@field list fun(): HollowPaletteEntry[] All registered actions
---@field override fun(name: string, handler: fun(ctx: HollowActionContext): any): fun() Register an override; returns an unsubscribe function
---@field invoke fun(name: string, args?: table, ctx?: table): HollowActionResult Protected invocation with named arguments and separate caller metadata
---@field context fun(): HollowActionContext? Snapshot of current invocation; nil outside an action
---@field move_pane_to_tab fun(pane_id?: integer) Open the destination tab picker for a pane in the active tab.
---@field move_pane_to_workspace fun(pane_id?: integer) Move the active pane or open the workspace picker for an explicit pane in the active tab.
---@field [string] fun(opts?: table)

---@class HollowConfigNamespace
local config = {}

---@param opts HollowConfig
function config.set(opts) end

---@param key string
---@return any
function config.get(key) end

---@return HollowConfig
function config.snapshot() end

function config.reload() end

---@alias HollowShaderValidationCode "ok"|"invalid_argument"|"read_failed"|"resource_exhausted"|"shader_invalid"|"translation_failed"|"out_of_memory"

---@class HollowShaderValidationResult
---@field valid boolean Compiler validation succeeded; not a GPU or visual correctness guarantee
---@field code HollowShaderValidationCode
---@field message string Compiler diagnostic or file error; empty on success, at most 4096 bytes
---@field target "glsl"|"hlsl" Native backend: HLSL on Windows, GLSL elsewhere

---@class HollowShaderNamespace
local shader = {}

---Synchronously validate one shader file without applying it or allocating GPU resources.
---@param path string Native-host path, absolute or relative to Hollow's working directory
---@return HollowShaderValidationResult
function shader.validate(path) end

---@class HollowThemeNamespace
local theme = {}

---@param spec? HollowThemeSpec
---@return HollowResolvedTheme
function theme.create(spec) end

---@param name string
---@return HollowResolvedTheme
function theme.get(name) end

---@return HollowResolvedTheme
function theme.current() end

---@param kind string
---@param resolved? HollowResolvedTheme
---@return HollowUiResolvedTheme
function theme.resolve_widget(kind, resolved) end

---@class HollowJsonNamespace
local json = {}

---@param value any
---@return string
function json.encode(value) end

---@param text string
---@return any
function json.decode(text) end

---@class HollowWorkspaceSessionsNamespace
---@field recover fun(session_id: string, opts: { domain?: string, name?: string, trace_intent?: "recover", on_complete?: fun(result: HollowWorkspaceOpenResult) }, expected_host?: string)
---@field remote_entries fun(domain: string): HollowRememberedSession[]
---@field forget fun(domain: string|nil, id: string)
---@field clear_notice fun()

---@class HollowWorkspaceDiscoveryDescriptors
---@field source fun(raw: HollowUiWorkspaceSource): HollowUiWorkspaceSource|nil, string|nil
---@field item fun(source: HollowUiWorkspaceSource, raw: HollowUiWorkspaceItem): HollowUiWorkspaceItem
---@field warn_invalid fun(source: HollowUiWorkspaceSource, reason: string)
---@field project_roots fun(roots: string[]): HollowUiWorkspaceSource

---@class HollowWorkspaceDiscoveryHosts
---@field prepare fun(sources: HollowUiWorkspaceSource[]): HollowUiWorkspaceSource[]
---@field acquire fun(spec?: HollowWorkspaceHostDescriptor|HollowAgentHost): HollowPromise<HollowAgentHost>, fun()
---@field retry fun(spec?: HollowWorkspaceHostDescriptor)
---@field revision fun(): integer
---@field identity fun(descriptor: table): string

---@class HollowWorkspaceDiscoveryGit
---@field parse_head fun(bytes: string): string|nil
---@field supported fun(host: HollowAgentHost): boolean
---@field head_path fun(dir: string): string
---@field read fun(host: HollowAgentHost, dir: string): HollowPromise<{ bytes: string }>|nil
---@field from_page fun(page: { bytes: string }): string|nil

---@class HollowWorkspaceDiscovery
---@field descriptors HollowWorkspaceDiscoveryDescriptors
---@field hosts HollowWorkspaceDiscoveryHosts
---@field git HollowWorkspaceDiscoveryGit

---@class HollowWorkspacePrompts
---@field open_create_input fun(opts?: table, open?: fun(item: HollowUiWorkspaceItem))
---@field open_rename_input fun(workspace?: HollowWorkspaceSnapshot|HollowUiWorkspaceItem, opts?: table, renamed?: fun(name: string, requested: HollowWorkspaceSnapshot|HollowUiWorkspaceItem, live: HollowWorkspaceSnapshot))
---@field close_workspace fun(workspace?: HollowWorkspaceSnapshot|HollowUiWorkspaceItem)

---@class HollowWorkspaceNamespace
---@field sessions HollowWorkspaceSessionsNamespace
---@field discovery HollowWorkspaceDiscovery
---@field prompts HollowWorkspacePrompts
local workspace_api = {}

---@param cwd string
---@param domain? string
---@return (fun(result: HollowWorkspaceOpenResult))|nil
function workspace_api.project_on_complete(cwd, domain) end

---@param resolver? fun(name: string): HollowUiColorPair
function workspace_api.set_color_resolver(resolver) end

---@param domain string
---@return string|nil
function workspace_api.session_kind(domain) end

---@return { name: string, kind: string }[]
function workspace_api.persist_domains() end

---@class HollowAsyncNamespace
local async = {}

---@param fn function
---@return thread
function async.run(fn) end

---@param register fun(resolve: fun(value: any), reject?: fun(err: any))
---@return any
function async.await(register) end

function async.next_tick() end

---@param register fun(resolve: fun(value: any), reject: fun(err: any))
---@return HollowPromise<any>
function async.promise(register) end

---@param spec HollowWorkspaceBootstrapSpec
---@param opts? { base_dir?: string, name?: string, replace_current?: boolean }
---@return HollowWorkspaceSnapshot|nil
function workspace_api.bootstrap(spec, opts) end

---@param path string
---@return HollowWorkspaceBootstrapSpec
function workspace_api.load(path) end

---@param path string
---@param opts? { base_dir?: string, name?: string, replace_current?: boolean }
---@return HollowWorkspaceSnapshot|nil
function workspace_api.load_and_bootstrap(path, opts) end

---@return HollowWorkspaceBootstrapSpec
function workspace_api.export_current() end

---@param path string
---@return string
function workspace_api.export_to(path) end

---@param dir? string
---@return string|nil
function workspace_api.project_local_path(dir) end

---@return string|nil
function workspace_api.resolve_auto_bootstrap_path() end

---@return boolean
function workspace_api.auto_bootstrap() end

---@param dir? string
---@return boolean
function workspace_api.bootstrap_project(dir) end

---Load project/default layout off the UI thread; skip if the active pane changes.
---@param dir? string
---@param domain? string Terminal domain; defaults to the active pane's domain.
---@return HollowPromise<boolean>
function workspace_api.bootstrap_project_async(dir, domain) end

---@class HollowTermNamespace
---@field jobs HollowTermJobs
local term = {}

---@class HollowTermJobOptions
---@field argv? string[] Literal arguments; exactly one of argv or cmd is required.
---@field cmd? string Explicit shell command.
---@field cwd? string
---@field domain? string
---@field user_shell? boolean Load target shell's interactive startup configuration.

---@class HollowTermJobHandle
---@field pane_id integer
---@field tab_id integer
---@field workspace_id integer
---@field token string Ownership token; not socket authentication.
---@field cursor integer Pre-launch event cursor.

---@class HollowTermJobState
---@field pane_id integer
---@field state "running"|"exited"
---@field status? integer Process exit status; nil means unknown.
---@field cursor integer
---@field output_bytes integer
---@field output_truncated boolean
---@field output_incomplete boolean

---@class HollowTermJobResult: HollowTermJobState
---@field tab_id integer
---@field workspace_id integer
---@field token string
---@field closed? boolean True only after successful auto cleanup.

---@class HollowTermJobOutput
---@field encoding "base64"
---@field data string Bounded raw PTY tail, base64 encoded; not viewport text.
---@field truncated boolean
---@field incomplete boolean
---@field capacity_bytes integer

---@class HollowTermJobError
---@field code string
---@field message string
---@field handle? HollowTermJobHandle Included on wait timeout; job is not canceled.

---@class HollowTermJobWaitOptions
---@field timeout_ms? integer Nonnegative timeout; omitted means no deadline. Does not cancel job.
---@field auto_close? boolean Close after observed exit, including failure; discards retained output.

---@class HollowTermJob
local term_job = {}
---@return HollowPromise<HollowTermJobHandle>
function term_job:ready() end
---@return HollowTermJobHandle|nil Snapshot once creation completes.
function term_job:handle() end
---@return HollowPromise<HollowTermJobState>
function term_job:get() end
---@return HollowPromise<HollowTermJobOutput>
function term_job:output() end
---@param opts? HollowTermJobWaitOptions
---@return HollowPromise<HollowTermJobResult> Nonzero workload status fulfills; infrastructure errors reject.
function term_job:wait(opts) end
---@return HollowPromise<boolean> Rejects running jobs or mismatched ownership.
function term_job:cleanup() end

---@class HollowTermJobs
local term_jobs = {}
---Create a retained background pane without focus. Methods queue until creation completes.
---@param opts HollowTermJobOptions
---@return HollowTermJob
function term_jobs.spawn(opts) end

---@return HollowTabSnapshot|nil
function term.current_tab() end

---@return HollowPaneSnapshot|nil
function term.current_pane() end

---@param id integer
---@return HollowPaneSnapshot|nil
function term.pane_by_id(id) end

---@return HollowTabSnapshot[]
function term.tabs() end

---@return HollowWorkspaceSnapshot[]
function term.workspaces() end

---@return HollowMuxWorkspace[]
function term.mux_tree() end

---@return HollowWorkspaceSnapshot|nil
function term.current_workspace() end

---@param id integer
---@return HollowWorkspaceSnapshot|nil
function term.workspace_by_id(id) end

---@return HollowDomainSnapshot|nil
function term.current_domain() end

---@param id integer
---@return HollowTabSnapshot|nil
function term.tab_by_id(id) end

---@param opts? HollowNewTabOpts
function term.new_tab(opts) end

---@param args string[]
---@param domain? string
---@param opts? HollowProcessRunOpts
---@return boolean, string, string
function term.run_domain_process(args, domain, opts) end

---@param direction? "horizontal"|"vertical"|HollowSplitPaneOpts
---@param opts? HollowSplitPaneOpts
function term.split_pane(direction, opts) end

---@class HollowMovePaneToTabOpts
---@field direction? "vertical"|"horizontal" Defaults to vertical (side by side).
---@field ratio? number New pane's share of the destination tab, in (0, 1); default 0.5.

---Queue a move to another tab in the same workspace, preserving the pane and its process.
---Focuses the destination; removes the source tab if empty.
---Returns queue acceptance, not completion; invalid or stale destinations leave layouts unchanged.
---@param pane_id integer
---@param tab_id integer
---@param opts? HollowMovePaneToTabOpts
---@return boolean queued
function term.move_pane_to_tab(pane_id, tab_id, opts) end

---@param id integer
function term.focus_tab(id) end

---@param id integer
function term.close_tab(id) end

function term.next_tab() end

function term.prev_tab() end

---@param title string
---@param tab_id? integer
function term.set_title(title, tab_id) end

---@param combo string  e.g. "<C-h>", "<C-A-Left>", "home"
---@param pane_id? integer
function term.send_key(combo, pane_id) end

---@param text string
---@param pane_id? integer
function term.send_text(text, pane_id) end

---@class HollowTermRunOpts
---@field pane_id? integer Defaults to the focused pane, captured at submission.
---@field timeout_ms? integer Positive timeout in milliseconds; default 30000. Does not cancel the command.

---@class HollowTermRunResult
---@field pane_id integer
---@field command string Submitted command, before shell expansion.
---@field status? integer Shell exit status; nonzero exits still fulfill the promise.
---@field took_ms? integer Command duration measured by shell integration.

---Submit a single-line command and await completion and the following shell prompt.
---Requires updated Bash, Zsh, or Fish shell integration and an exclusively driven pane.
---@param command string Non-empty single-line shell command without control characters; Enter is appended.
---@param opts? HollowTermRunOpts
---@return HollowPromise<HollowTermRunResult>
function term.run(command, opts) end

---@param pane_id? integer
function term.bell(pane_id) end

---@param pane_id? integer
---@return string
function term.get_pane_text(pane_id) end

---@param pane_id? integer
---@return string[]
function term.get_pane_tags(pane_id) end

---@param tags? string[]
---@param pane_id? integer
function term.set_pane_tags(tags, pane_id) end

---@param tag string
---@param pane_id? integer
function term.add_pane_tag(tag, pane_id) end

---@param tag string
---@param pane_id? integer
function term.remove_pane_tag(tag, pane_id) end

---@param pane_id integer|nil
---@param process string|nil
function term.set_pane_foreground_process(pane_id, process) end

---@param pane_id? integer|HollowPaneMaximizeOpts
---@param opts? HollowPaneMaximizeOpts
function term.toggle_pane_maximized(pane_id, opts) end

---@param pane_id integer|{ pane_id?: integer, id?: integer, floating?: boolean }
---@param floating? boolean
function term.set_pane_floating(pane_id, floating) end

---Hide/show a pane without destroying its terminal session. Cannot hide the last visible pane.
---@param pane_id integer
---@param visible boolean
function term.set_pane_visible(pane_id, visible) end

---Minimize a floating pane's frame to a pill, or restore it.
---@param pane_id integer
---@param minimized boolean
function term.set_pane_minimized(pane_id, minimized) end

---Move a pane into a window-edge dock that stays visible across tab switches.
---A tab's last pane and occupied dock slots are refused; docked panes may be re-docked.
---@param pane_id integer
---@param opts HollowDockPaneOpts
function term.dock_pane(pane_id, opts) end

---Return a docked pane to the active tab as an edge split of the same size.
---@param pane_id integer
function term.undock_pane(pane_id) end

---Snapshots of every docked pane, global docks first.
---@return HollowPane[]
function term.docks() end

---@param pane_id integer
---@param opts HollowFloatingPaneBounds
function term.set_floating_pane_bounds(pane_id, opts) end

---@param direction_or_opts "left"|"right"|"up"|"down"|HollowMovePaneOpts
---@param opts? HollowMovePaneOpts
function term.move_pane(direction_or_opts, opts) end

---@param pane_id? integer
function term.close_pane(pane_id) end

--- Restarts the exited process of a persistent pane from its original spawn,
--- keeping the screen. Asynchronous: `term:pane_respawned` fires once the
--- owner accepted it. Returns false and a reason, e.g. "PaneAlive",
--- "NotSessionPane", "Unsupported" (older owner), "Detached".
---@param pane_id? integer Defaults to the active pane
---@return boolean queued
---@return string? reason
function term.respawn_pane(pane_id) end

---@param direction string
function term.focus_pane(direction) end

---@param pane_id integer
function term.focus_pane_by_id(pane_id) end

---@param axis_or_direction string
---@param delta number
function term.resize_pane(axis_or_direction, delta) end

---@param name string
---@param workspace_id? integer Stable ID of an open workspace; defaults to the active workspace.
function term.set_workspace_name(name, workspace_id) end

---@param cwd string
function term.set_workspace_default_cwd(cwd) end

---@param opts? { cwd?: string, domain?: string, command?: string, name?: string }
function term.new_workspace(opts) end

---Attach an existing host-owned session explicitly; completion runs asynchronously.
---@param session_id string Non-empty, at most 128 bytes, without NUL
---@param opts? { domain?: string, name?: string, trace_intent?: 'open'|'restore'|'recover', on_complete?: fun(result: HollowWorkspaceOpenResult), resume_approvals?: HollowResumeApproval[] }
function term.attach_session(session_id, opts) end

---@class HollowResumeApproval
---@field pane integer Owner pane ID
---@field record string Owner-provided record fingerprint
---@field argv string[] Approved subsequence of the original argv (internal recovery use)

---@class HollowResumePaneOutcome
---@field owner_pane_id integer Owner pane ID, not the GUI pane ID
---@field outcome "placeholder"|"launch_queued"|"launch_failed"|"shell_queued"|"unknown"

---@class HollowSessionPaneInfo
---@field id integer Owner pane id
---@field title string
---@field cwd string
---@field cols integer
---@field rows integer
---@field exited boolean
---@field exit_status? integer Encoded exit status once the process exited

---@class HollowSessionInfo
---@field id string
---@field state? 'recoverable' Saved POSIX session with no live processes
---@field attached boolean Some client (this GUI or another) is attached
---@field open boolean A workspace in this GUI views the session
---@field revision integer
---@field name? string Saved workspace name, when the layout records one
---@field panes HollowSessionPaneInfo[]

---@class HollowSessionQueryResult
---@field success boolean
---@field domain? string Resolved domain
---@field host? string Owner host ID on success, when the owner reports one
---@field sessions? HollowSessionInfo[] `list_sessions` success
---@field session? string `kill_session` target
---@field status? string Failure code, e.g. "session_query_failed", "invalid_domain", "resource_exhausted"
---@field error? string Failure reason
---@field outcome? "not_sent"|"uncertain"|"rejected" Whether the owner may have acted; never retried
---@field remote? string Owner's rejection text

---List persistent sessions on a domain's host (default: active pane's domain).
---Returns true when queued, else nil and an error; on_complete then never runs.
---@param opts { domain?: string, on_complete: fun(result: HollowSessionQueryResult) }
---@return boolean?, string?
function term.list_sessions(opts) end

---Kill one persistent session. A lost reply is reported as outcome "uncertain".
---A successful kill also forgets the session for startup restore.
---@param session_id string Non-empty, at most 128 bytes, without NUL
---@param opts? { domain?: string, on_complete?: fun(result: HollowSessionQueryResult) }
---@return boolean?, string?
function term.kill_session(session_id, opts) end

---@class HollowRememberedSession
---@field domain string
---@field id string
---@field host? string Owner host ID when the session was recorded
---@field name? string Workspace name when the session was recorded

---Reattach remembered persistent sessions on every restorable domain, SSH
---included. Never creates a fresh session. Returns the number of domains
---queried; results arrive asynchronously as new workspaces.
---@param opts? { domain?: string }
---@return integer
function term.restore_sessions(opts) end

---Sessions remembered for startup restore, oldest first (at most 64).
---@return HollowRememberedSession[]
function term.remembered_sessions() end

---@param id? integer
function term.close_workspace(id) end

function term.next_workspace() end

function term.prev_workspace() end

---@param index integer
function term.switch_workspace(index) end

function term.reload_config() end

---@param where string
function term.scroll(where) end

---@param name string
function term.set_theme(name) end

---@class HollowEventsNamespace
local events = {}

---@param name HollowEventName
---@param handler fun(e: HollowEventPayloadMap[name])
---@return HollowEventHandle
function events.on(name, handler) end

---@param handle HollowEventHandle
function events.off(handle) end

---@param name HollowEventName
---@param handler fun(e: HollowEventPayloadMap[name])
function events.once(name, handler) end

---@param name string
---@param payload? any
function events.emit(name, payload) end

---@class HollowSpawnSpec
---@field shell string Read-only configured shell command string (not argv).
---@field domain? string Read-only domain name.
---@field cwd? string Local launch directory; nil inherits the host directory.
---@field env table<string, string> Environment overrides, not the full inherited environment.

---Register an ordered synchronous transformation. Remove with events.off(handle).
---Does not intercept notifications; the producer must call apply_filters.
---@overload fun(name: "term:spawn", handler: fun(spec: HollowSpawnSpec): HollowSpawnSpec|nil): HollowEventHandle
---@param name string
---@param handler fun(payload: table): table|nil
---@return HollowEventHandle
function events.filter(name, handler) end

---Apply custom filters. nil/error/invalid returns preserve the previous payload.
---@generic T: table
---@param name string
---@param payload T
---@return T
function events.apply_filters(name, payload) end

---@alias HollowKeyAction string|fun()

---@class HollowKeymapOpts
---@field desc? string
---@field args? table Named arguments passed to a registered action
---@field mode? HollowKeyMode

---@class HollowLeaderOpts
---@field timeout_ms? integer Idle timeout per leader step (default 5000); ordinary sequences stay at 1000 ms

---@class HollowLeaderNextKey
---@field key string
---@field desc? string
---@field complete boolean
---@field has_children boolean

---@class HollowKeymapValue
---@field action HollowKeyAction
---@field desc? string
---@field args? table Named arguments passed to a registered action

---@class HollowLeaderState
---@field active boolean
---@field mode HollowKeyMode
---@field prefix string
---@field sequence string[]
---@field display string
---@field next HollowLeaderNextKey[]
---@field started_at_ms integer
---@field next_display string[]
---@field desc? string
---@field remaining_ms integer
---@field timeout_ms integer
---@field complete boolean

---@class HollowKeymapBindingInfo
---@field action any
---@field chord string
---@field desc string|nil
---@field mode HollowKeyMode

---@class HollowKeymapNamespace
local keymap = {}

---@param chord HollowKeyChord
---@param rhs HollowKeyAction
---@param opts? HollowKeymapOpts
function keymap.set(chord, rhs, opts) end

---@param chord HollowKeyChord
---@param rhs HollowKeyAction
---@param opts? HollowKeymapOpts
function keymap.default(chord, rhs, opts) end

function keymap.apply_defaults() end

---@param chord HollowKeyChord
---@param opts? HollowKeymapOpts
---@return boolean
function keymap.del(chord, opts) end

---@param chord HollowKeyChord
---@param opts? HollowKeymapOpts
---@return HollowKeyAction|nil
function keymap.get(chord, opts) end

---@param chord? HollowKeyChord
---@param opts? HollowLeaderOpts
function keymap.set_leader(chord, opts) end

function keymap.clear_leader() end

---Cancel any in-flight key sequence and its preview.
function keymap.cancel() end

---Label a leader prefix without replacing its action or child bindings.
---@param chord HollowKeyChord
---@param desc string
---@param opts? HollowKeymapOpts
function keymap.group(chord, desc, opts) end

---@return boolean
function keymap.is_leader_active() end

---@return HollowLeaderState|nil
function keymap.get_leader_state() end

---@param mode? HollowKeyMode
---@return HollowKeymapBindingInfo[]
function keymap.list_bindings(mode) end

---@param action_name string
---@param mode? HollowKeyMode
---@return string[]
function keymap.find_by_action(action_name, mode) end

---@param mods integer
---@return string
function keymap.format_mods(mods) end

---@param key string
---@param mods integer
---@return string
function keymap.format_chord(key, mods) end

---@param chord string
---@return string, integer
function keymap.parse_chord(chord) end

---@class HollowUiBarNamespace
local bar = {}

---@param opts? HollowUiBarTabsOptions
---@return HollowUiBarTabsNode
function bar.tabs(opts) end

---@param opts? HollowUiBarWorkspaceOptions
---@return HollowUiBarWorkspaceNode
function bar.workspace(opts) end

---@param fmt string
---@param opts? HollowUiBarTimeOptions
---@return HollowUiBarTimeNode
function bar.time(fmt, opts) end

---@param opts? HollowUiBarKeyLegendOptions
---@return HollowUiBarKeyLegendNode
function bar.key_legend(opts) end

---@param opts HollowUiBarCustomOptions
---@return HollowUiBarCustomNode
function bar.custom(opts) end

---@class HollowUiWidgetSurfaceNamespace
local topbar = {}

---@param opts HollowUiTopbarOptions
---@return HollowWidget
function topbar.new(opts) end

---@param widget HollowWidget
function topbar.mount(widget) end

function topbar.unmount() end

---@return boolean
function topbar.invalidate() end

---@param opts? HollowUiTopbarConfigureOptions
function topbar.configure(opts) end

---@alias HollowUiTopbarSlot "right"|"workspace_menu"
---@alias HollowUiTopbarRight fun(ctx: HollowWidgetCtx): HollowUiRenderableNode|HollowUiBarCustomNode|false|nil
---@alias HollowUiTopbarWorkspaceMenu fun(workspace: HollowWorkspace, switch?: fun()): HollowUiMenuItem[]|false|nil

---@overload fun(slot: "right", id: string, callback: HollowUiTopbarRight)
---@overload fun(slot: "workspace_menu", id: string, callback: HollowUiTopbarWorkspaceMenu)
---@param slot HollowUiTopbarSlot
---@param id string
---@param callback HollowUiTopbarRight|HollowUiTopbarWorkspaceMenu
function topbar.register(slot, id, callback) end

---@param slot HollowUiTopbarSlot
---@param id string
---@return boolean
function topbar.unregister(slot, id) end

---@alias HollowUiTopbarNamespace HollowUiWidgetSurfaceNamespace

---@class HollowUiBottombarNamespace
local bottombar = {}

---@param opts HollowUiBottombarOptions
---@return HollowWidget
function bottombar.new(opts) end

---@param widget HollowWidget
function bottombar.mount(widget) end

function bottombar.unmount() end

---@return boolean
function bottombar.invalidate() end

---@class HollowUiSidebarNamespace
local sidebar = {}

---@param opts HollowUiSidebarOptions
---@return HollowWidget
function sidebar.new(opts) end

---@param widget HollowWidget
function sidebar.mount(widget) end

function sidebar.unmount() end

---Hide or show the sidebar; hiding a docked sidebar closes its pane.
---@return boolean
function sidebar.toggle() end

---Toggle between the window-edge overlay and a split Lua pane; nil when undocking or unavailable.
---The docked sidebar lives in a window dock (`scope`, default "global") so it survives tab switches.
---@param opts? { edge?: "left"|"right"|"top"|"bottom", ratio?: number, focus?: boolean, scope?: "global"|"workspace" }
---@return HollowUiPane|nil
function sidebar.dock(opts) end

---@return boolean
function sidebar.is_docked() end

---@return boolean
function sidebar.invalidate() end

---@class HollowUiOverlayNamespace
local overlay = {}

---@param opts HollowUiOverlayOptions
---@return HollowWidget
function overlay.new(opts) end

---@param widget HollowWidget
function overlay.push(widget) end

function overlay.pop() end

function overlay.clear() end

---@return integer
function overlay.depth() end

---@class HollowUiNotifyNamespace
local notify = {}

---@param message string
---@param opts? HollowUiNotifyOptions
function notify.show(message, opts) end

---@param notification_id? string
function notify.clear(notification_id) end

---@param message string
---@param opts? HollowUiNotifyOptions
function notify.info(message, opts) end

---@param message string
---@param opts? HollowUiNotifyOptions
function notify.warn(message, opts) end

---@param message string
---@param opts? HollowUiNotifyOptions
function notify.error(message, opts) end

---@class HollowUiInputNamespace
local input = {}

---@param opts HollowUiInputOptions
function input.open(opts) end

function input.close() end

---@class HollowUiConfirmNamespace
local confirm = {}

---@param opts HollowUiConfirmOptions
function confirm.open(opts) end

function confirm.close() end

---@class HollowUiCommandPaletteNamespace
local command_palette = {}

---@param opts? HollowUiCommandPaletteOptions
function command_palette.open(opts) end

function command_palette.close() end

---@class HollowUiCommandLineOptions
---@field text? string Initial action command or =-prefixed Lua draft.
---@field width? integer Width in cells (default 80).
---@field theme? HollowUiTheme

---@class HollowUiCommandLineNamespace
local command_line = {}

---Open the one-shot Action/Lua command line. Lua is live and not sandboxed.
---@param opts? HollowUiCommandLineOptions
---@return HollowUiModalHandle? handle Nil if an exclusive dialog is active.
function command_line.open(opts) end

function command_line.close() end

---@class HollowUiFindOptions
---@field query? string Initial literal query (default: last query). Maximum 8192 bytes.
---@field width? integer Width in cells (default 60).
---@field theme? HollowUiTheme

---@class HollowUiFindNamespace
local find = {}

---Open live literal scrollback search in the current terminal pane, without copy mode.
---ASCII letters match case-insensitively. Enter visits older matches; Shift+Enter newer.
---@param opts? HollowUiFindOptions
---@return HollowUiModalHandle? handle Nil for Lua panes, copy mode, or an active exclusive dialog.
function find.open(opts) end

---Close Find and clear highlights; leave the viewport at its current position.
function find.close() end

---@class HollowUiLuaReplOptions
---@field text? string Replace the current draft, including when already open.
---@field width? integer Width in cells (default 80).
---@field height? integer Fixed height in cells; omitted for automatic content sizing.
---@field theme? HollowUiTheme

---@class HollowUiLuaReplNamespace
local lua_repl = {}

---Open the Clay console in the live Lua runtime. Not sandboxed.
---@param opts? HollowUiLuaReplOptions
---@return HollowUiModalHandle? handle Nil if an exclusive dialog is active.
function lua_repl.open(opts) end

function lua_repl.close() end

--- Add a LuaLS-style `fun(...)` completion hint for a plugin function.
---@param fn function
---@param signature string
function lua_repl.register_signature(fn, signature) end

---Toggle the console docked in a split Lua pane; nil when closing or unavailable.
---@param opts? { direction?: "horizontal"|"vertical", ratio?: number }
---@return HollowUiPane|nil
function lua_repl.dock(opts) end

---@class HollowUiMuxNavigatorOptions
---@field query? string
---@field filter? "all"|"pane_bell"|"hidden"
---@field title? string
---@field backdrop? HollowOverlayBackdropValue
---@field width? integer
---@field height? integer
---@field max_height? integer
---@field chrome? HollowUiChrome|boolean
---@field theme? HollowUiTheme

---@class HollowUiMuxNavigatorNamespace
local mux_navigator = {}

---@param opts? HollowUiMuxNavigatorOptions
function mux_navigator.open(opts) end

function mux_navigator.close() end

---@alias HollowActivityView "inbox"|"history"

---@class HollowActivityEntry
---@field source? "program_status"|"shell_command" Origin of a live Running entry; shell commands are not explicit task-status reports.
---@field category? "task"|"command" Live classification, independent of source.
---@field app? string Program-reported application name, independent of task title.
---@field id integer|string Numeric for retained events; string for live running tasks.
---@field kind "notification"|"bell"|"program"
---@field title? string
---@field message? string
---@field level? HollowNotifyLevel
---@field state? "working"|"blocked"|"done"|"error"
---@field block_kind? string
---@field program_id? string Protocol record identity within the originating pane.
---@field progress? integer
---@field timestamp_ms? integer Monotonic session timestamp; absent for live tasks.
---@field pending? boolean
---@field count? integer Grouped bell occurrences.
---@field pane_id? integer
---@field pane_closed? boolean
---@field pane_title? string
---@field workspace? string
---@field tab_title? string
---@field cwd? string

---@class HollowActivityNamespace
---@field setup fun(opts?: HollowActivityOptions) Replace Activity Center options. Omitted options reset to defaults.
---@field list fun(opts?: { view?: HollowActivityView|"running", pane_id?: integer, workspace?: string, activity_kind?: "notification"|"bell"|"program", level?: HollowNotifyLevel }): HollowActivityEntry[] Retained events newest first; isolated snapshots with exact-match filters. Never acknowledges entries.
---@field running fun(): HollowActivityEntry[] Live working/blocked programs and shell-integrated commands.
---@field summary fun(): { count: integer, level?: HollowNotifyLevel } Pending entries only; never running tasks.
---@field dismiss fun(id: integer): boolean Acknowledge an entry without changing program state.
---@field dismiss_all fun()
---@field clear_history fun() Remove acknowledged history, preserving pending entries.
---@field classify fun(pane: HollowPane): "task"|"command"|"ignore"|nil

---@alias HollowActivitySoundCue "notification"|"done"|"error"|"question"|"blocked"

---@class HollowActivityOptions
---@field audible? boolean Play a sound on Windows for new notification and program-status inbox entries; defaults to false.
---@field sound_path? string Fallback WAV path for all Activity Center cues.
---@field sound_paths? table<HollowActivitySoundCue, string> Per-cue WAV paths, taking precedence over `sound_path`.
---@field tasks? string[] Lua patterns matching full shell command text to promote into Tasks.
---@field commands? string[] Lua patterns forcing Commands, overriding tasks.
---@field ignore? string[] Lua patterns hiding shell commands from live listings and task badges, overriding both lists.

---@class HollowUiActivityOptions
---@field view? HollowActivityView
---@field width? integer
---@field height? integer
---@field max_height? integer
---@field theme? HollowUiTheme
---@field chrome? HollowUiChrome|boolean
---@field backdrop? HollowOverlayBackdropValue

---@class HollowUiActivityNamespace
---@field open fun(opts?: HollowUiActivityOptions): HollowUiModalHandle|nil

---@class HollowUiSelectNamespace
local select = {}

---@param opts HollowUiSelectOptions
function select.open(opts) end

function select.close() end

---@class HollowUiWorkspaceItem
---@field id string
---@field workspace_id? integer
---@field name string
---@field cwd? string
---@field domain? string
---@field source "open"|"user"|"local"|"wsl"|"ssh"|"host"|"session"|"session_load"|"project_load" Status rows explicitly load/retry their domain's sessions and configured SSH projects
---@field load_state? "idle"|"loading"|"ready"|"failed" State of a session/project status row
---@field host_id? string Host-backed discovery identity
---@field branch? string Git branch (or short detached SHA) read from the project's `.git/HEAD` during discovery
---@field is_active boolean
---@field is_open boolean
---@field has_bell boolean Any pane in this workspace has bell attention
---@field program_status_badge? string Aggregated OSC 7501 badge for open workspaces, including trailing space.
---@field program_status_state? string State of the aggregated visible OSC 7501 indicator; idle is hidden.
---@field program_status_attention? boolean True when any pane in an open workspace has unread blocked/error attention; independent of OSC bell state.
---@field program_status_attention_level? "warn"|"error"
---@field open_index? integer Used only for switching to an already-open workspace
---@field last_opened_at? integer
---@field session_id? string Persistent session id on `session` rows
---@field session_attached? boolean True when another window holds the session; activating asks before taking over
---@field session_badge? string Session summary such as "2 panes" or "attached elsewhere", without trailing space

---@class HollowWorkspaceLocalHost
---@field type "local"
---@field agent_path? string
---@field agent_dir? string
---@field timeout_ms? integer

---@class HollowWorkspaceWslHost: HollowWslHostOpts
---@field type "wsl"
---@field id? string Automatically allocated when omitted

---@class HollowWorkspaceSshHost: HollowSshHostOpts
---@field type "ssh"
---@field id? string Automatically allocated when omitted

---@class HollowWorkspacePodmanHost: HollowPodmanHostOpts
---@field type "podman"
---@field id? string Automatically allocated when omitted

---@class HollowWorkspaceDockerHost: HollowDockerHostOpts
---@field type "docker"
---@field id? string Automatically allocated when omitted

---@alias HollowWorkspaceHostDescriptor HollowWorkspaceLocalHost|HollowWorkspaceWslHost|HollowWorkspaceSshHost|HollowWorkspacePodmanHost|HollowWorkspaceDockerHost

---@class HollowUiWorkspaceSource
---@field resolver? "local"|"wsl"|"ssh" Deprecated; converted in memory with migration warning
---@field host? HollowAgentHost|HollowWorkspaceHostDescriptor Persistent discovery host; omitted uses native-local unless migrating an unambiguous legacy guest source
---@field name? string
---@field domain? string
---@field roots? string[]
---@field items? fun(): HollowUiWorkspaceItem[]|table[]|nil
---@field cwd_resolver? "wsl_unc"|fun(cwd: string, item: HollowUiWorkspaceItem, source: HollowUiWorkspaceSource): string|nil Deprecated compatibility transform; use host-native paths
---@field default? boolean

---@class HollowUiWorkspaceSwitcherOptions
---@field prompt? string
---@field width? integer
---@field height? integer
---@field max_height? integer
---@field backdrop? HollowOverlayBackdropValue
---@field chrome? HollowUiChrome|boolean
---@field theme? HollowUiTheme
---@field known_workspaces? fun(): HollowUiWorkspaceItem[]|table[]|nil
---@field sources? HollowUiWorkspaceSource[]|fun(): HollowUiWorkspaceSource[]|nil
---@field format_item? fun(workspace: HollowUiWorkspaceItem): HollowUiInlineNode|HollowUiInlineNode[]
---@field filter_item? fun(workspace: HollowUiWorkspaceItem): boolean|nil
---@field cache_ttl_ms? integer
---@field git_branch? boolean Read each discovered project's `.git/HEAD` and show its branch (default false)
---@field load_timeout_ms? number Session/project picker loading deadline, 1000–300000 ms; default 15000
---@field force_refresh? boolean
---@field project_roots? string[] Deprecated; use sources[].roots
---@field status_column_width? integer
---@field name_column_width? integer
---@field column_gap? integer
---@field workspace_color_fn? fun(name: string): HollowUiColorPair Workspace/domain paint only; geometry and event fields are ignored.
---@field rename_key? string
---@field rename_desc? string
---@field close_key? string
---@field close_desc? string
---@field create_key? string
---@field create_desc? string
---@field refresh_key? string Re-list persistent sessions and rescan sources (default `<C-l>`)
---@field refresh_desc? string

---@class HollowUiWorkspaceNamespace
---@field register fun(provider: HollowUiWorkspaceProvider, opts?: HollowUiWorkspaceSwitcherOptions)
---@field configure fun(opts?: HollowUiWorkspaceSwitcherOptions)
---@field clear_cache fun()
---@field known_workspaces fun(force_refresh?: boolean): HollowUiWorkspaceItem[]|nil
---@field items fun(force_refresh?: boolean): HollowUiWorkspaceItem[]|nil
---@field open_switcher fun(opts?: HollowUiWorkspaceSwitcherOptions)
---@field switcher fun(opts?: HollowUiWorkspaceSwitcherOptions)
---@field topbar_button fun(opts?: HollowUiWorkspaceTopbarOptions): HollowUiSpanNode|HollowUiSpanNode[]|nil
---@field create fun(opts?: { prompt?: string, on_confirm?: fun(name: string) })
---@field rename fun(workspace?: HollowWorkspaceSnapshot|HollowUiWorkspaceItem, opts?: { prompt?: string, on_confirm?: fun(name: string, workspace: any) })
---@field close fun(workspace?: HollowWorkspaceSnapshot|HollowUiWorkspaceItem)
---@field open fun(opts?: HollowUiWorkspaceOpenOptions)
local workspace = {}

---@class HollowUiWorkspaceProvider
---@field configure fun(opts?: HollowUiWorkspaceSwitcherOptions)
---@field clear_cache fun()
---@field known_workspaces fun(force_refresh?: boolean): HollowUiWorkspaceItem[]
---@field items fun(force_refresh?: boolean): HollowUiWorkspaceItem[]
---@field open_switcher fun(opts?: HollowUiWorkspaceSwitcherOptions)
---@field topbar_button fun(opts?: HollowUiWorkspaceTopbarOptions): HollowUiSpanNode|HollowUiSpanNode[]
---@field create fun(opts?: table)
---@field rename fun(workspace?: HollowWorkspaceSnapshot|HollowUiWorkspaceItem, opts?: table)
---@field close fun(workspace?: HollowWorkspaceSnapshot|HollowUiWorkspaceItem)
---@field open fun(opts?: HollowUiWorkspaceOpenOptions)

---@class HollowUiWorkspaceOpenOptions: HollowNewWorkspaceOpts
---@field source? string Configured discovery source name.
---@field item? HollowUiWorkspaceItem

---@class HollowUiWorkspaceTopbarOptions
---@field id? string
---@field tooltip? boolean|string Shows “Switch workspace” by default. Use `false` to hide it or a string to replace it.
---@field tooltip_shortcut? boolean Set to false to hide the workspace switcher shortcut.
---@field text? string
---@field prefix? string
---@field suffix? string
---@field style? HollowUiNodeStyle
---@field switcher? HollowUiWorkspaceSwitcherOptions
---@field colorize? boolean

--- Private discovery state; not an additional public configuration API.
---@class HollowUiWorkspaceSwitcherState: HollowUiWorkspaceSwitcherOptions
---@field host_scan_revision? integer

---@class HollowUiStylePresets
---@field muted HollowStyle
---@field title HollowStyle
---@field label HollowStyle
---@field empty HollowStyle
---@field counter HollowStyle
---@field key_hint HollowStyle
---@field pill HollowStyle
---@field badge HollowStyle
---@field kbd HollowStyle

--- Hierarchical Clay layout; inline row/column helpers remain for bars and rich labels.
---@alias HollowUiLayoutLength number|string Pixel number or cell unit string such as "1ch" or "0.5lh".
---@alias HollowUiLayoutPadding HollowUiLayoutLength|HollowUiLayoutLength[]|{x?: HollowUiLayoutLength, y?: HollowUiLayoutLength, horizontal?: HollowUiLayoutLength, vertical?: HollowUiLayoutLength, left?: HollowUiLayoutLength, right?: HollowUiLayoutLength, top?: HollowUiLayoutLength, bottom?: HollowUiLayoutLength}|false
---@class HollowUiLayoutOptions
---@field id? string Required for clickable nodes; unique within the surface.
---@field label? string Automation label for clickable containers.
---@field role? 'button'|'listitem' Automation role for clickable containers.
---@field width? HollowUiLayoutLength|'fit'|'grow' Pixel count, cell unit, content size, or remaining space.
---@field height? HollowUiLayoutLength|'fit'|'grow'
---@field min_width? HollowUiLayoutLength
---@field max_width? HollowUiLayoutLength
---@field min_height? HollowUiLayoutLength
---@field max_height? HollowUiLayoutLength
---@field border_width? number|{left?: number, right?: number, top?: number, bottom?: number, between_children?: number} Pixel border widths; border color comes from style.border.
---@field padding? HollowUiLayoutPadding
---@field gap? HollowUiLayoutLength
---@field style? HollowUiNodeStyle
---@field scroll? boolean Vertical scrolling.
---@field scroll_x? boolean Horizontal scrolling; children may exceed the viewport width.
---@field reveal? string Local ID of a descendant container to keep visible, e.g. a caret.
---@field reveal_start? boolean Align the reveal target with the viewport start instead of nearest-edge reveal.
---@field measure? boolean Report scroll viewport dimensions through ctx.metrics; opt-in to avoid per-node feedback.
---@field scrollbar_id? string Local selectable-list scrollbar ID; enables overlay scrollbar paint and drag routing.
---@field scrollbar_thumb_ratio? number Full-list scroll position from 0 to 1.
---@field scrollbar_thumb_size? number Visible fraction of the full logical list.
---@field scrollbar_track_color? string
---@field scrollbar_thumb_color? string
---@field align_y? 'start'|'center'|'end' Vertical alignment of container children.
---@field on_click? fun(event: { id: string }) Also makes the node keyboard-focusable.
---@field focusable? boolean Join the overlay focus order without a click handler; requires `id`.
---@field on_key? fun(key: string, mods: string): boolean Keys while focused, before the overlay; return true to consume.

---@class HollowUiLayoutTextOptions
---@field wrap? 'words'|'newlines'|'none'
---@field text_align? 'left'|'center'|'right'|0|1|2
---@field font? 'ui'|'mono' Font family role; defaults to `'ui'`, set `'mono'` to use the terminal monospace font.

---@class HollowUiLayoutNode: HollowUiLayoutOptions, HollowUiLayoutTextOptions
---@field kind integer
---@field children? table
---@field text? string
---@field value? number Progress value.
---@field private _caret? boolean Internal insertion cursor marker: true for filled, false for hollow.

---@class HollowUiComponentProps: HollowUiLayoutOptions
---@field theme? HollowUiTheme Override the render-scope palette.
---@field ctx? HollowUiLayoutContext Override the render-scope cell metrics (outside a surface).
---@field disabled? boolean Suppresses `on_click`.
---@field variant? string
---@field size? string
---@field selected? boolean
---@field hovered? boolean

---@class HollowUiLabelProps: HollowUiLayoutTextOptions
---@field [1]? any
---@field text? any
---@field tone? 'default'|'muted'|'title'|'empty'|'counter'
---@field theme? HollowUiTheme
---@field style? HollowUiNodeStyle

---@class HollowUiTitleProps: HollowUiLabelProps

---@class HollowUiEmptyProps: HollowUiLabelProps

---@class HollowUiBadgeProps: HollowUiComponentProps
---@field [1]? string
---@field text? string
---@field color? string
---@field wrap? 'words'|'newlines'|'none'

---@class HollowUiPillProps: HollowUiComponentProps
---@field [1]? string
---@field text? string
---@field fg? string
---@field bg? string

---@class HollowUiKbdProps: HollowUiComponentProps
---@field [1]? string
---@field key? string

---@class HollowUiIconProps: HollowUiLabelProps
---@field name string

---@class HollowUiButtonComponentProps: HollowUiButtonOptions, HollowUiComponentProps
---@field appearance? 'solid'|'quiet'

---@class HollowUiHintsProps: HollowUiComponentProps
---@field [integer] { [1]: string, [2]: string }
---@field separator? string
---@field trailing_separator? boolean
---@field plain? boolean One text node instead of separate key and description nodes.
---@field key_style? HollowUiNodeStyle
---@field description_style? HollowUiNodeStyle
---@field separator_style? HollowUiNodeStyle

---@class HollowUiInputProps: HollowUiComponentProps
---@field behavior HollowUiTextInput
---@field placeholder? string Display-only hint shown while behavior value is empty; dimmed against the input background.
---@field boxed? boolean Defaults to true.
---@field focusable? boolean Tab and clicks focus the field; defaults to true.
---@field focused? boolean Caret look: solid when true, hollow when false. Defaults to solid only while a focusable field has keyboard focus in a focused surface.
---@field font? 'ui'|'mono' Font family role for input text; defaults to `'ui'`.

---@class HollowUiTabComponentItem
---@field id string
---@field label string
---@field badge? string|number|{text: string|number, color?: string}
---@field disabled? boolean
---@field style? HollowUiNodeStyle

---@class HollowUiTabsProps: HollowUiComponentProps
---@field tabs HollowUiTabComponentItem[]
---@field active? string
---@field on_select? fun(id: string)

---@class HollowUiStackProps: HollowUiComponentProps
---@field [integer] HollowUiLayoutNode|table|boolean
---@field direction? 'row'|'column'
---@field divided? boolean

---@class HollowUiScrollbarProps
---@field id string
---@field ratio? number
---@field size? number
---@field track_color? string
---@field thumb_color? string

---@class HollowUiScrollProps: HollowUiComponentProps
---@field [integer] HollowUiLayoutNode|table|boolean
---@field id string
---@field axis? 'x'|'y'|'both'
---@field scrollbar? HollowUiScrollbarProps

---@class HollowUiRichProps: HollowUiComponentProps
---@field [integer] any Inline `ui.text`, `ui.span`, groups, fragments, or layout nodes (passed through).
---@field prefix? string Prefix for generated clickable run IDs.
---@field plain? boolean Collapse the runs into one text node.
---@field style? HollowUiNodeStyle Inherited by runs; the row itself stays unpainted.

---@class HollowUiRich
---@field height fun(children: table, ctx?: HollowUiLayoutContext): number Row height: cell height plus the largest run padding.
---@overload fun(props: HollowUiRichProps): HollowUiLayoutNode

---@class HollowUiListItemProps: HollowUiComponentProps
---@field [integer] HollowUiLayoutNode|table|boolean
---@field accent? boolean|string `true` forces the theme accent, `false` disables it, a string sets its color.
---@field detail? string|HollowUiLayoutNode
---@field on_activate? fun(event: { id: string })

---@class HollowUiListItem
---@field line_height fun(theme?: HollowUiTheme, ctx?: HollowUiLayoutContext): number One list line: cell height plus row indicator padding.
---@overload fun(props: HollowUiListItemProps): HollowUiLayoutNode

---@class HollowUiCategoryProps: HollowUiListItemProps
---@field label string Accessible category title
---@field text? string Optional truncated display title
---@field collapsed? boolean Disclosure arrow state
---@field title_style? HollowUiNodeStyle
---@field colors? HollowUiColorPair Category foreground/background
---@field plain? boolean Simplify inline rendering
---@field [integer] HollowUiLayoutNode|table|boolean Optional trailing controls, separate from disclosure activation

---@class HollowUiCategory
---@field height fun(theme: HollowUiTheme, ctx: HollowUiLayoutContext, title_style?: HollowUiNodeStyle): number
---@overload fun(props: HollowUiCategoryProps): HollowUiLayoutNode

---@class HollowUiListProps: HollowUiScrollProps
---@field items? any[]
---@field render_item fun(item: any, index: integer, view: {plain: boolean}): HollowUiLayoutNode|table
---@field selected? integer
---@field viewport? {start_idx?: integer, end_idx?: integer, show_scrollbar?: boolean, scrollbar_id?: string, thumb_ratio?: number, thumb_size?: number}
---@field window? integer Defaults to 24.
---@field budget? integer Soft item-node budget (default 410): off-screen unselected rows farthest from the selection re-render with `view.plain` until under budget. Visible and selected rows remain rich.
---@field empty? string|HollowUiLayoutNode

---@class HollowUiPickerProps: HollowUiComponentProps
---@field id string
---@field title? string
---@field counter? string|number
---@field prompt? boolean
---@field header? HollowUiLayoutNode Replaces the title/counter header.
---@field filter? HollowUiTextInput|HollowUiLayoutNode Text input behavior, or a prebuilt filter row.
---@field filter_focusable? boolean Let Tab and clicks focus the filter input; off when the widget routes keys to it.
---@field list HollowUiListProps
---@field hints? HollowUiHintsProps|HollowUiLayoutNode

---@class HollowUiPanelProps: HollowUiComponentProps
---@field [integer] HollowUiLayoutNode|table|boolean
---@field chrome? HollowUiChrome|boolean
---@field inset? 'overlay'|'modal'|'modal_centered'|'none'

---@class HollowUiHeaderProps: HollowUiComponentProps
---@field title? string
---@field meta? string|number|HollowUiLayoutNode|table
---@field meta_align? 'inline'|'end'
---@field prompt? boolean
---@field title_style? HollowUiNodeStyle
---@field meta_style? HollowUiNodeStyle

---@class HollowUiDialogAction
---@field id? string Defaults to the dialog ID plus an action index.
---@field text string
---@field kind? 'default'|'primary'|'destructive'
---@field disabled? boolean
---@field on_click? fun(event: {id: string})

---@class HollowUiDialogProps: HollowUiComponentProps
---@field title? string
---@field body? string|HollowUiLayoutNode|table
---@field actions? HollowUiDialogAction[]
---@field action_padding? HollowUiLayoutPadding Action button padding; defaults to one cell horizontally, zero vertically. False disables padding.
---@field selected? integer|string Selected action index or ID.

---@class HollowUiToastProps: HollowUiPanelProps
---@field level? 'info'|'success'|'warn'|'error'|string
---@field text? string
---@field text_style? HollowUiNodeStyle
---@field title? string
---@field icon? string|false
---@field action? HollowUiToastAction Shorthand for a single-entry `actions`.
---@field actions? HollowUiToastAction[]

---@class HollowUiToastAction
---@field label string
---@field kind? "primary"|"default"|"destructive"
---@field on_click? fun(event: {id: string})
---@field fn? fun()

--- Surface engine: mounts, invalidates and debugs Clay trees built with `hollow.ui.components`.
---@class HollowUiLayout
---@field new fun(opts: HollowUiLayoutSurfaceOptions): HollowUiLayoutSurface
---@field show fun(root: HollowUiLayoutNode) Replace the single modal surface with a validated snapshot.
---@field hide fun()
---@field debug fun(enabled: boolean) Toggle Clay's built-in inspector for the active surface.
---@field debug_grid fun(enabled: boolean) Toggle Clay's inspector over the window's bars, sidebar and pane layout.
---@field debug_width fun(width?: number): number? Get, or set in pixels, the inspector panel width (default 400; clamped to the window).

--- Clay node constructors and composed components.
---@class HollowUiComponents
---@field row fun(children: table, opts?: HollowUiLayoutOptions): HollowUiLayoutNode
---@field column fun(children: table, opts?: HollowUiLayoutOptions): HollowUiLayoutNode
---@field text fun(value: any, style?: HollowUiNodeStyle, opts?: HollowUiLayoutTextOptions): HollowUiLayoutNode
---@field spacer fun(): HollowUiLayoutNode One growing container.
---@field gap fun(value: HollowUiLayoutLength|HollowUiLayoutOptions): HollowUiLayoutNode
---@field stack fun(props: HollowUiStackProps): HollowUiLayoutNode
---@field scroll fun(props: HollowUiScrollProps): HollowUiLayoutNode
---@field rich HollowUiRich
---@field list_item HollowUiListItem
---@field category HollowUiCategory Shared disclosure row used by command palette and grouped selectors
---@field list fun(props: HollowUiListProps): HollowUiLayoutNode
---@field picker fun(props: HollowUiPickerProps): HollowUiLayoutNode
---@field toast fun(props: HollowUiToastProps): HollowUiLayoutNode
---@field label fun(value: string|HollowUiLabelProps): HollowUiLayoutNode
---@field title fun(value: string|HollowUiTitleProps): HollowUiLayoutNode
---@field empty fun(value: string|HollowUiEmptyProps): HollowUiLayoutNode
---@field badge fun(value: string|HollowUiBadgeProps): HollowUiLayoutNode
---@field pill fun(value: string|HollowUiPillProps): HollowUiLayoutNode
---@field kbd fun(value: string|HollowUiKbdProps): HollowUiLayoutNode
---@field icon fun(value: string|HollowUiIconProps): HollowUiLayoutNode
---@field button fun(opts?: HollowUiButtonComponentProps): HollowUiLayoutNode
---@field hints fun(props: HollowUiHintsProps): HollowUiLayoutNode
---@field tabs fun(props: HollowUiTabsProps): HollowUiLayoutNode
---@field panel fun(props: HollowUiPanelProps): HollowUiLayoutNode
---@field header fun(props: HollowUiHeaderProps): HollowUiLayoutNode
---@field when fun(cond: any, then_: any, else_?: any): any
---@field each fun(list: table|nil, fn: fun(item: any, index: integer): any): table
---@field join fun(items: table, sep: any): table
---@field progress fun(value: number, opts?: HollowUiLayoutOptions): HollowUiLayoutNode Custom-painted native progress element.
---@field dialog fun(props: HollowUiDialogProps): HollowUiLayoutNode Title, body and action buttons.
---@field input fun(props: HollowUiInputProps): HollowUiLayoutNode Text field for a `ui.text_input` behavior.
---@field demo fun(): HollowUiWidget Open the component gallery overlay (Esc or q closes it).

---@class HollowUiLayoutContext
---@field metrics? table<string, { width: number, height: number }> Latest measured overlay viewport dimensions by local ID. Read-only; changes invalidate the surface.
---@field width? number Host window width in pixels.
---@field height? number Host window height in pixels.
---@field cell_w? number UI font cell width (1ch).
---@field cell_h? number UI font line height.
---@field mono_cell_w? number Terminal monospace cell width.
---@field mono_cell_h? number Terminal monospace line height.
---@field focus_id? string Local ID of the keyboard-focused control, if any.

---@class HollowUiLayoutSurfaceOptions
---@field render fun(ctx: HollowUiLayoutContext): HollowUiLayoutNode
---@field theme? HollowUiTheme Token palette for this surface.
---@field frame? HollowUiLayoutFrame

---@class HollowUiLayoutFrame
---@field width? number Width in terminal cells.
---@field height? number Height in terminal rows; omitted uses fit sizing.
---@field max_height? number Maximum terminal rows, capping fit or fixed height.
---@field align_x? 0|1|2 Start, center or end alignment.
---@field align_y? 0|1|2 Start, center or end alignment.
---@field chrome? HollowUiChrome

---@class HollowUiLayoutSurface
---@field id integer
---@field namespace string
---@field show fun(self: HollowUiLayoutSurface): HollowUiLayoutSurface Show as the standalone surface.
---@field invalidate fun(self: HollowUiLayoutSurface) Rebuild on the next frame.
---@field destroy fun(self: HollowUiLayoutSurface) Drop cached nodes and callbacks.
---@field snapshot fun(self: HollowUiLayoutSurface, ctx?: HollowUiLayoutContext): table[] Validate and serialize only when dirty.
---@field focus fun(self: HollowUiLayoutSurface, id: string): boolean Focus a node by local ID and show the focus ring.
---@field blur fun(self: HollowUiLayoutSurface) Clear keyboard focus.
---@field focus_move fun(self: HollowUiLayoutSurface, delta: integer): boolean Move focus forward (1) or back (-1), wrapping.
---@field focused_id fun(self: HollowUiLayoutSurface): string|nil Local ID of the focused node.

---@alias HollowUiPaneJsonValue string|number|boolean|HollowUiPaneArgs
---@alias HollowUiPaneArgs table<string, HollowUiPaneJsonValue>|HollowUiPaneJsonValue[] Plain JSON data: finite numbers, dense arrays or string-keyed objects; no cycles/metatables. Depth 32, 4096 entries, descriptor 64 KiB.

---@class HollowUiPaneContext
---@field pane_id integer Stable native pane ID.
---@field cols integer
---@field rows integer
---@field width number Pane content width in pixels.
---@field height number Pane content height in pixels.
---@field cell_w number Renderer cell width in pixels.
---@field cell_h number Renderer cell height in pixels.
---@field focused boolean Active pane and OS window focus combined.
---@field keyboard_focus? boolean Whether the most recent input source was the keyboard; used for pane-entry autofocus.
---@field hovered_id? string Pane-local node ID, nil when none is hovered.
---@field state table Instance state supplied in options; never serialized.
---@field theme HollowUiTheme Explicit theme or current select palette.

---@class HollowUiPaneOptions
---@field module? string Factory name; used when render is omitted and on restore.
---@field args? HollowUiPaneArgs Copied creation args; default {}. Factory receives a separate copy.
---@field render? fun(ctx: HollowUiPaneContext): HollowUiLayoutNode Required unless module supplies a factory render.
---@field state? table Per-instance mutable state; default {}.
---@field theme? HollowUiTheme Explicit token palette.
---@field title? string
---@field direction? "horizontal"|"vertical" Default vertical.
---@field ratio? number New split fraction, strictly between 0 and 1; default 0.5.
---@field edge? "left"|"right"|"top"|"bottom" Split the whole tiled layout and place the pane on this window edge, instead of beside the active pane; overrides direction.
---@field dock? "global"|"workspace" With `edge`, place the pane in a window dock that survives tab switches.
---@field fullscreen? boolean Maximize after insertion.
---@field x? number Normalized floating x coordinate, 0–1.
---@field y? number Normalized floating y coordinate, 0–1.
---@field width? number Normalized floating width, 0–1; not render-context pixel width.
---@field height? number Normalized floating height, 0–1; not render-context pixel height.
---@field on_mount? fun(ctx: HollowUiPaneContext) Once at first snapshot with geometry.
---@field on_unmount? fun(ctx: HollowUiPaneContext) Once for mounted owners, including config reload.
---@field on_resize? fun(ctx: HollowUiPaneContext) Subsequent content size changes.
---@field on_focus? fun(ctx: HollowUiPaneContext, focused: boolean) Initial focus after mount, transitions and blur before unmount.
---@field on_key? fun(key: string, mods: HollowKeyMods, ctx: HollowUiPaneContext): boolean|nil Only true consumes; normalized key-down/repeat events.
---@field on_text? fun(text: string, ctx: HollowUiPaneContext): boolean|nil Text typed by a key `on_key` declined, using the keyboard layout (including AltGr); only true consumes.
---@field capture_keys? boolean Route modified keys to the pane before global bindings; the leader still escapes.
---@field on_pointer? fun(event: HollowUiPanePointerEvent, ctx: HollowUiPaneContext): boolean|nil Clicks and wheel; only true consumes.
---@field on_complete? fun(result: { success: boolean, pane_id?: integer }) Queued native insertion result; not called if creation immediately returns nil.

---@class HollowUiPanePointerEvent
---@field kind "click"|"scroll"
---@field id? string Pane-local node ID: clickable for clicks, scroll container for wheel.
---@field button? "left"|"right"|"middle" Click button.
---@field delta? number Wheel notches; positive scrolls toward earlier content.

---@class HollowUiPane
---@field id integer Reserved immediately; native insertion is queued.
---@field invalidate fun(self: HollowUiPane) Schedule a new snapshot.
---@field set_title fun(self: HollowUiPane, title: string) Queue a title update.
---@field close fun(self: HollowUiPane): boolean Queue close; false when already closed/closing or unavailable.

---@class HollowUiPaneNamespace
local ui_pane = {}

--- Create a GUI-only tiled pane; nil if native creation cannot be queued.
---@param opts HollowUiPaneOptions
---@return HollowUiPane|nil
function ui_pane.split(opts) end

--- Create a GUI-only floating pane with the same ownership and input behavior.
---@param opts HollowUiPaneOptions
---@return HollowUiPane|nil
function ui_pane.float(opts) end

---@param id integer
---@return HollowUiPane|nil
function ui_pane.get(id) end

--- Register during config loading, before config reload restores native nodes.
---@param name string Nonempty name without NUL; registering again replaces the factory.
---@param factory fun(args: HollowUiPaneArgs): HollowUiPaneOptions Must return a render function.
function ui_pane.register(name, factory) end

---@class HollowLeaderPreviewOptions
---@field enabled? boolean Default true; disabling hints does not disable the leader
---@field mode? 'overlay'|'bottombar' Default overlay
---@field delay_ms? integer Default 200; execution is never delayed
---@field align? HollowOverlayAlign Default bottom_right
---@field width? integer Width in cells, 20–240 (default 48)
---@field max_height? integer Height in rows, 6–100 (default 20)
---@field theme? HollowUiTheme Overrides for the leader_preview widget palette

---@class HollowLeaderPreviewNamespace
local leader_preview = {}

---Merge and validate preview settings. Pass false to hide hints.
---@param opts HollowLeaderPreviewOptions|false
function leader_preview.configure(opts) end

---@class HollowUiWorkspaceColor: HollowUiColorPair
---@field accent? HollowStyleColor

---@class HollowUiKitSheet
---@field name string
---@field slots table<string, table>
---@overload fun(palette: table, props?: table): table<string, HollowUiNodeStyle>

---@class HollowUiKitStylesheet
---@field define fun(name: string, slots: table<string, table>): HollowUiKitSheet
---@field merge fun(...: HollowStyleLayer): HollowUiNodeStyle
---@field common HollowUiStylePresets Read-only shared style presets.
---@field list_row HollowUiKitSheet

---@class HollowUiKitTooltipOptions
---@field tooltip? string|boolean|fun(): string|nil
---@field tooltip_shortcut? boolean

---@class HollowUiKitProgramStatus
---@field badge fun(panes?: HollowPane[], now_ms?: number): string|nil, "working"|"blocked"|"done"|"error"|nil, number|nil
---@field color fun(state?: "idle"|"working"|"blocked"|"done"|"error"): HollowColor|nil
---@field attention_style fun(level?: HollowNotifyLevel): HollowUiNodeStyle
---@field workspace_badge fun(workspace: HollowMuxWorkspace): string|nil, "working"|"blocked"|"done"|"error"|nil, number|nil
---@field workspace_attention_level fun(workspace: HollowMuxWorkspace): "warn"|"error"|nil
---@field workspace_needs_attention fun(workspace: HollowMuxWorkspace): boolean

---@class HollowUiKit
---@field theme fun(kind: string, overrides?: HollowUiTheme, decorate?: fun(theme: HollowUiTheme)): HollowUiTheme
---@field overlay_chrome fun(theme: HollowUiTheme, border?: HollowColor, border_size?: integer): HollowUiChrome|nil
---@field bar_palette fun(): HollowUiTheme
---@field workspace_color fun(name: string): HollowUiWorkspaceColor
---@field icons table<string, string>
---@field cell_size fun(ctx?: HollowUiLayoutContext): { width: number, height: number }
---@field rich_height fun(children: HollowUiChild[], ctx?: HollowUiLayoutContext): number
---@field program_status HollowUiKitProgramStatus
---@field workspace_menu fun(event: HollowUiBarNodePayload, switch?: fun())
---@field notify_warn fun(message: string, ttl_ms: number)
---@field mux_layout_events fun(...: string): string[]
---@field stylesheet HollowUiKitStylesheet
---@field hover fun(style: HollowUiNodeStyle, hovered_id?: string): HollowUiNodeStyle
---@field highlight fun(nodes: HollowUiRenderableNode[]|nil, query: string, match_style: HollowUiNodeStyle): HollowUiRenderableNode[]
---@field match fun(query: string, searchable: string, fuzzy?: boolean): boolean, number|nil
---@field match_style fun(theme: HollowUiTheme): HollowUiNodeStyle
---@field printable_char fun(key: string, mods?: string): string|nil
---@field tooltip fun<T>(node: T, options: HollowUiKitTooltipOptions, label: string|fun(): string, action?: string|fun(): string): T

---@class HollowUi
---@field leader_preview HollowLeaderPreviewNamespace Passive, delayed leader-key hints
---@field pane HollowUiPaneNamespace GUI-only native split/floating panes backed by Clay surfaces.
---@field layout HollowUiLayout Clay-backed surface engine behind overlays and Lua panes.
---@field components HollowUiComponents Clay node constructors and components for overlays and Lua panes.
---@field styles HollowUiStylePresets Shared presets; do not mutate. Clone with ui.style before modifying.
---@field kit HollowUiKit
---@field activity? HollowUiActivityNamespace Present when the Activity Center plugin is loaded.
local ui = {}

---@param name string
---@return HollowUiWorkspaceColor
function ui.workspace_color(name) end

--- Open a flat menu, unless an exclusive modal already owns input.
---@param opts HollowUiMenuOptions
---@return HollowUiMenu?
function ui.menu(opts) end

--- Request a frame without invalidating UI layout.
function ui.request_redraw() end

--- True when Hollow's window has OS focus, not merely when a pane is active.
---@return boolean
function ui.is_focused() end

---@param text string
---@param style? HollowUiNodeStyle|HollowHexColor
---@return HollowUiSpanNode
function ui.span(text, style) end

---@generic T: HollowUiRenderableNode
---@overload fun(value: T, style?: nil): T
---@param value HollowUiInlineNode|number|boolean|nil
---@param style? HollowUiNodeStyle|HollowHexColor
---@return HollowUiSpanNode
function ui.text(value, style) end

---@param children HollowUiChild[]
---@param opts? HollowUiRowOptions
---@return HollowUiRowNode
function ui.row(children, opts) end

---@param children HollowUiRowChild[]
---@return HollowUiColumnNode
function ui.column(children) end

---@param color? HollowColor
---@return HollowUiRowNode
function ui.divider(color) end

---@return HollowUiSpacerNode
function ui.spacer() end

---@param name string
---@param style? HollowUiNodeStyle|HollowHexColor
---@return HollowUiIconNode
function ui.icon(name, style) end

---@param children HollowUiChild[]|nil
---@param style? HollowUiNodeStyle|HollowHexColor
---@return HollowUiGroupNode
function ui.group(children, style) end

--- Select a branch, evaluating it only when it is a function.
---@param cond any
---@param then_ any
---@param else_? any
---@return any
function ui.when(cond, then_, else_) end

--- Map an array or HollowTbl wrapper into a fragment.
---@generic T, R
---@param list T[]|HollowTbl|nil
---@param fn fun(item: T, index: integer): R|nil|false
---@return (R|false)[]
function ui.each(list, fn) end

--- Join truthy items with a separator or separator factory.
---@param items any[]
---@param sep any|fun(index: integer): any
---@return any[]
function ui.join(items, sep) end

--- Merge style layers into a fresh table, skipping nil and false layers.
---@param ... HollowStyleLayer
---@return HollowStyle
function ui.style(...) end

--- Merge styles and resolve tokens against theme; nil theme leaves tokens unresolved.
---@param theme HollowUiTheme|nil
---@param ... HollowStyleLayer
---@return HollowStyle
function ui.styled(theme, ...) end

--- Inline padded button. In overlay renders prefer `ui.components.button`.
---@param opts HollowUiButtonOptions
---@return HollowUiSpanNode
function ui.button(opts) end

---@param spec HollowUiModalSpec
---@return HollowUiModalHandle|nil Returns nil if an exclusive dialog is already open.
function ui.modal(spec) end

---@param ... table
---@return function
function ui.keys(...) end

---@param fn function|nil
---@param value? any
function ui.fire(fn, value) end

---@param n integer
---@return HollowUiListNav
function ui.list_nav(n) end

---@param n integer
---@param opts? { row_count_fn?: fun(item: any): integer, row_budget?: integer }
---@return HollowUiScrollNav
function ui.scroll_nav(n, opts) end

---@param opts? { initial?: string, on_change?: fun(value: string) }
---@return HollowUiTextInput
function ui.text_input(opts) end

---@class HollowUiTextViewport
---@field lines string[]
---@field scrollbar? { id: string, ratio: number, size: number }

---@class HollowUiTextView
---@field nav HollowUiScrollNav
---@field set fun(text: string)
---@field visible fun(): HollowUiTextViewport
---@field keys fun(key: string, mods: HollowUiKeyMods): boolean
---@field on_event fun(name: string, event: table): boolean

--- Read-only wrapped text behavior. Width counts terminal display cells.
---@param opts? { text?: string, width?: integer, row_budget?: integer, id?: string }
---@return HollowUiTextView
function ui.text_view(opts) end

---@param opts { id_prefix: string, items: fun(): any[], row_budget: fun(): integer, row_count_fn?: fun(item: any): integer, on_activate: fun(index: integer) }
---@return table
function ui.selectable_list(opts) end

---@param kind string
---@param opts HollowUiWidgetOptions
---@return HollowUiWidget
function ui.new_widget(kind, opts) end

---@param widget HollowUiWidget
---@return HollowUiWidget|nil
function ui.close_overlay_widget(widget) end

---@param name string
---@param payload HollowUiNodeEventPayload
function ui.dispatch_widget_event(name, payload) end

---@param key string
---@param mods HollowUiKeyMods
---@return boolean
function ui.dispatch_overlay_key(key, mods) end

---@param row HollowUiRow
---@param max_chars number|nil
---@return HollowUiSegment[]
function ui.trim_row_for_width(row, max_chars) end

ui.bar = bar
ui.topbar = topbar
ui.bottombar = bottombar
ui.sidebar = sidebar
ui.pane = ui_pane
ui.overlay = overlay
ui.leader_preview = leader_preview
ui.notify = notify
ui.input = input
ui.command_palette = command_palette
ui.command_line = command_line
ui.find = find
ui.lua_repl = lua_repl
ui.mux_navigator = mux_navigator
ui.select = select
ui.confirm = confirm
ui.workspace = workspace

---@field handle_bar_node_event fun(kind:string, payload:HollowUiBarNodePayload|any)
---@field resolve_theme fun():HollowResolvedTheme
---@field resolve_theme fun(kind:string):HollowUiTheme
---@field _overlay_state fun():HollowUiOverlaySerializedWidget[]|nil
---@field _topbar_state fun():((HollowUiSegment|HollowUiTabsLayout|{kind:"spacer"})[])|nil
---@field _bottombar_state fun():((HollowUiSegment|HollowUiTabsLayout|{kind:"spacer"})[])|nil
---@field _bottombar_layout fun():{height:integer}|nil
---@field _sidebar_state fun():HollowUiSidebarState|nil

---@class HollowHtpNamespace
local htp = {}

---@param channel string
---@param handler fun(ctx: HtpQueryContext): HollowHtpValue
function htp.on_query(channel, handler) end

---@param channel string
---@param handler fun(ctx: HtpEmitContext)
function htp.on_emit(channel, handler) end

---@param channel string
function htp.off_query(channel) end

---@param channel string
function htp.off_emit(channel) end

---@class HollowProcessNamespace
local process = {}

---@param opts HollowProcessOpts
---@return HollowProcess
function process.spawn(opts) end

---@param opts HollowProcessOpts
---@return HollowPromise<HollowProcessRunResult>
function process.exec(opts) end

---@param args string[]
---@param opts? HollowProcessRunOpts
---@return boolean, string, string
function process.run_child_process(args, opts) end

---@param cmd string
---@param args? string[]
---@return HollowProcessRunResult
function process.run(cmd, args) end

---@class HollowFsNamespace
local fs = {}

---@class HollowHostError
---@field code string
---@field message string
---@field truncated boolean

---@class HollowHostConnectOpts
---@field id string Stable host identifier
---@field backend? "agent"|"local" Default agent; local never launches an agent
---@field argv? string[] Agent already on the host: exact argv that runs `hollow-agent stdio`
---@field connector? HollowHostConnector Install the agent through this connector, then run it
---@field agent? HollowHostAgentSource Where the agent comes from (with connector)

---@class HollowHostConnector
---@field argv string[] Command prefix that runs a command on the host
---@field remote_shell? boolean The connector joins arguments for a remote shell (ssh)

---@class HollowHostAgentSource
---@field path? string Absolute preinstalled Linux executable, or native Windows executable for local Windows sessions; skips deployment
---@field dir? string Client-native bundle directory with SHA256SUMS
---@field artifacts? {x86_64?:HollowAgentArtifact, aarch64?:HollowAgentArtifact}
---@field timeout_ms? integer Deploy deadline; default 60000, maximum 300000

---@class HollowAgentArtifact
---@field path string Absolute native path to a trusted Linux musl agent artifact
---@field sha256 string Expected 64-hex SHA-256 from the trusted release manifest

---@class HollowPodmanHostOpts
---@field id string Stable host identifier
---@field container string Existing running container name or ID
---@field podman? string Podman executable (inside WSL when via is set); defaults to "podman"
---@field via? HollowContainerWslVia Run container CLI inside this WSL distro
---@field artifacts? {x86_64?:HollowAgentArtifact, aarch64?:HollowAgentArtifact} Explicit artifacts override bundle discovery
---@field agent_dir? string Client-native absolute directory containing SHA256SUMS and linux-*/hollow-agent
---@field agent_path? string Absolute preinstalled Linux agent executable; skips deployment
---@field timeout_ms? integer Whole bootstrap deadline; default 60000, maximum 300000

---@class HollowContainerWslVia
---@field type "wsl"
---@field distro string Explicit existing WSL distribution name
---@field user? string WSL user owning the containers; omitted preserves distro default
---@field wsl? string Native launcher executable; defaults to "wsl.exe"

---@class HollowWslHostOpts
---@field id string Stable host identifier
---@field distro string Explicit existing WSL distribution name
---@field user? string Linux user; omitted preserves distro default, never implies root
---@field wsl? string Native WSL launcher executable; defaults to "wsl.exe"
---@field artifacts? {x86_64?:HollowAgentArtifact, aarch64?:HollowAgentArtifact} Explicit Windows artifacts override discovery
---@field agent_dir? string Absolute client-native bundle directory
---@field agent_path? string Absolute preinstalled Linux executable; skips deployment
---@field timeout_ms? integer Whole bootstrap deadline; default 60000, maximum 300000

---@class HollowSshHostOpts
---@field id string Stable host identifier
---@field destination string SSH alias, hostname or IP; supply user/port separately
---@field user? string Omitted preserves SSH configuration
---@field port? integer 1–65535
---@field ssh? string Native OpenSSH executable; default "ssh"
---@field identity_file? string Absolute native private-key path
---@field known_hosts? string Absolute native known_hosts path; strict verification always enabled
---@field config_file? string Absolute native SSH configuration path
---@field artifacts? {x86_64?:HollowAgentArtifact, aarch64?:HollowAgentArtifact}
---@field agent_dir? string Absolute client-native bundle directory
---@field agent_path? string Absolute preinstalled Linux executable; skips deployment
---@field timeout_ms? integer Whole bootstrap deadline; default 60000, maximum 300000

---@class HollowDockerHostOpts
---@field id string Stable host identifier
---@field container string Existing running Linux container name or ID
---@field docker? string Docker executable (inside WSL when via is set); default "docker"
---@field via? HollowContainerWslVia Run container CLI inside this WSL distro
---@field context? string Explicit Docker context; omitted uses native Docker client selection
---@field artifacts? {x86_64?:HollowAgentArtifact, aarch64?:HollowAgentArtifact}
---@field agent_dir? string Absolute client-native bundle directory
---@field agent_path? string Absolute preinstalled Linux executable; skips deployment
---@field timeout_ms? integer Whole bootstrap deadline; default 60000, maximum 300000

---@class HollowHostExecOpts
---@field argv string[] Byte strings; empty arguments after argv[1] are preserved
---@field cwd? string
---@field env? table<string, string>
---@field timeout_ms? integer Default 30000, maximum 86400000
---@field output_limit? integer Combined stdout/stderr limit; maximum 1048576

---@class HollowHostExecResult
---@field exit_code integer Nonzero exit is a successful RPC result
---@field stdout string Raw bytes
---@field stderr string Raw bytes

---@class HollowHostInfo
---@field executable_dir? string Native-local process executable directory; not supplied by remote agents
---@field os string
---@field arch string
---@field build string
---@field protocol_major integer
---@field protocol_minor integer
---@field cwd string Byte-valued path
---@field home string Byte-valued path

---@class HollowHostStat
---@field kind "file"|"directory"|"symlink"|"other"|"unknown"
---@field mode integer
---@field size integer|string Decimal string outside Lua's exact integer range
---@field mtime integer|string

---@class HollowHostList
---@field entries {name:string, kind:string}[] Byte-valued names; kinds currently "unknown"
---@field next_offset integer|nil
---@field eof boolean

---@class HollowHostFs
---@field stat fun(path:string): HollowPromise<HollowHostStat>
---@field list fun(path:string, opts?:{offset?:integer, limit?:integer}): HollowPromise<HollowHostList>
---@field read fun(path:string, opts?:{offset?:integer, limit?:integer}): HollowPromise<{bytes:string, eof:boolean}>

---@class HollowAgentHost
---@field id string
---@field generation string Opaque connection generation; cache identity only
---@field fs HollowHostFs
---@field status fun(self:HollowAgentHost): "connecting"|"ready"|"disconnected", HollowHostError|nil
---@field close fun(self:HollowAgentHost): boolean|nil, HollowHostError|nil
---@field info fun(self:HollowAgentHost): HollowPromise<HollowHostInfo>
---@field exec fun(self:HollowAgentHost, opts:HollowHostExecOpts): HollowPromise<HollowHostExecResult>

---@class HollowHostNamespace
local host = {}

---Experimental explicit subprocess connector; connection and operation promises support :cancel().
---@param opts HollowHostConnectOpts
---@return HollowPromise<HollowAgentHost>
function host.connect(opts) end

---Get the runtime's cached native-local host; existing hollow.process defaults are unchanged.
---@return HollowPromise<HollowAgentHost>
function host.local_host() end

---Agent host behind a terminal domain, resolved like pane PTYs (`host`, `wsl_distro`,
---or a `wsl.exe -d X` shell) and cached per domain. Nil when the domain runs natively.
---@param domain? string defaults to `default_domain`
---@return HollowPromise<HollowAgentHost>|nil
function host.for_domain(domain) end

---Bootstrap an agent in an existing container, then use the common persistent host API.
---Does not create/start/remove containers or elevate the configured container user.
---@param opts HollowPodmanHostOpts
---@return HollowPromise<HollowAgentHost>
function host.podman(opts) end

---Experimental WSL fs/exec host. Existing PTYs and WSL bypass are unchanged.
---@param opts HollowWslHostOpts
---@return HollowPromise<HollowAgentHost>
function host.wsl(opts) end

---Experimental noninteractive SSH fs/exec host; no PTY or ControlMaster dependency.
---@param opts HollowSshHostOpts
---@return HollowPromise<HollowAgentHost>
function host.ssh(opts) end

---Experimental Docker fs/exec host; selects an existing running Linux container.
---Preserves configured user and never creates, starts, stops or removes containers.
---@param opts HollowDockerHostOpts
---@return HollowPromise<HollowAgentHost>
function host.docker(opts) end

---@return string
function fs.data_dir() end

---@param pattern string
---@return string[]
function fs.glob(pattern) end

---@param path string
---@return boolean
function fs.is_dir(path) end

---@param path string
function fs.mkdir_p(path) end

---@class HollowPluginsNamespace
local plugins = {}

---@class HollowBundledPluginConfig
---@field enabled? boolean Whether the bundled plugin is enabled. Omitted means enabled.
---@field opts? table Options passed to the bundled plugin's setup(opts).

---@class HollowPluginInfo
---@field id string Plugin identifier.
---@field source "bundled"|"git"|"local"
---@field enabled boolean Whether the plugin is configured as enabled.
---@field status "loaded"|"disabled"|"error"|"missing"
---@field error? string Error message when loading failed.

---@param config { plugins?: (string|{[1]: string, opts?: table})[], bundled?: table<string, HollowBundledPluginConfig> }|nil
function plugins.setup(config) end

function plugins.sync() end

---@return HollowPluginInfo[]
function plugins.list() end

---@class HollowPlatformInfo
---@field os string
---@field is_windows boolean
---@field is_linux boolean
---@field is_macos boolean
---@field default_shell string

---@class HollowHostBridge
---@field shader_validate fun(path: string): HollowShaderValidationResult
---@field term_job_request fun(request: table, callback: fun(response: table)): boolean?, string?
---@field term_session_request fun(request: table, callback: fun(response: table)): boolean?, string?
---@field set_config fun(opts: table)
---@field list_fonts fun(): HollowFontInfo[]
---@field new_tab fun(opts?: table)
---@field close_tab fun()
---@field switch_tab fun(index: integer)
---@field new_workspace fun(opts?: { cwd?: string })
---@field attach_session fun(opts: { session_id: string, domain?: string, name?: string, trace_intent?: 'open'|'restore'|'recover', on_complete?: fun(result: HollowWorkspaceOpenResult), resume_approvals_json?: string }): boolean
---@field defer fun(handler: fun(), timeout_ms?: integer)
---@field schedule fun(handler: fun())
---@field close_workspace fun()
---@field next_workspace fun()
---@field prev_workspace fun()
---@field switch_workspace fun(index: integer)
---@field set_workspace_name fun(name: string, workspace_id?: integer)
---@field set_workspace_default_cwd fun(cwd: string)
---@field get_workspace_name fun(index: integer): string
---@field get_workspace_session_id fun(index: integer): string|nil
---@field get_workspace_session_host fun(index: integer): string|nil
---@field get_workspace_session_state fun(index: integer): string|nil
---@field session_takeover_action fun(workspace_id: integer, action: "reclaim"|"confirm"|"cancel"|"close") Queue a native session takeover card action
---@field get_workspace_count fun(): integer
---@field get_active_workspace_index fun(): integer
---@field set_tab_title fun(title: string)
---@field send_text fun(text: string)
---@field on_gui_ready fun(handler: fun())
---@field switch_tab_by_id fun(tab_id: integer): boolean
---@field close_tab_by_id fun(tab_id: integer): boolean
---@field close_pane_by_id fun(pane_id: integer): boolean
---@field respawn_pane fun(pane_id?: integer): boolean, string?
---@field set_tab_title_by_id fun(tab_id: integer, title: string): boolean
---@field bell_pane fun(pane_id: integer): boolean
---@field play_activity_sound? fun(cue: HollowActivitySoundCue, sound_path?: string)
---@field send_text_to_pane fun(pane_id: integer, text: string): boolean
---@field get_pane_domain fun(pane_id: integer): string
---@field get_pane_split_direction fun(pane_id: integer): "horizontal"|"vertical"|nil
---@field get_pane_split_ratio fun(pane_id: integer): number|nil
---@field get_window_width fun(): integer
---@field window_is_focused fun(): boolean|nil
---@field get_window_height fun(): integer
---@field now_ms fun(): integer
---@field pane_exists fun(pane_id: integer): boolean
---@field get_pane_pid fun(pane_id: integer): integer
---@field get_pane_cwd fun(pane_id: integer): string
---@field get_pane_title fun(pane_id: integer): string
---@field pane_is_focused fun(pane_id: integer): boolean
---@field get_pane_rows fun(pane_id: integer): integer
---@field get_pane_cols fun(pane_id: integer): integer
---@field get_pane_x fun(pane_id: integer): integer
---@field get_pane_y fun(pane_id: integer): integer
---@field get_pane_width fun(pane_id: integer): integer
---@field get_pane_height fun(pane_id: integer): integer
---@field pane_is_floating fun(pane_id: integer): boolean
---@field pane_is_maximized fun(pane_id: integer): boolean
---@field window_is_maximized fun(): boolean
---@field pane_has_bell fun(pane_id: integer): boolean
---@field get_tab_pane_count fun(tab_id: integer): integer
---@field get_tab_pane_id_at fun(tab_id: integer, index: integer): integer
---@field get_tab_active_pane_id fun(tab_id: integer): integer
---@field current_tab_id fun(): integer|nil
---@field get_tab_index_by_id fun(tab_id: integer): integer|nil
---@field get_tab_count fun(): integer
---@field get_tab_id_at fun(index: integer): integer|nil
---@field current_pane_id fun(): integer|nil
---@field reload_config fun(): boolean
---@field strftime fun(fmt: string): string
---@field read_dir fun(path: string): string[]
---@field data_dir fun(): string
---@field glob fun(pattern: string): string[]
---@field is_dir fun(path: string): boolean
---@field mkdir_p fun(path: string)
---@field read_file fun(path: string): string
---@field write_file fun(path: string, contents: string): boolean
---@field path_exists fun(path: string): boolean
---@field list_wsl_distros fun(): string[]
---@field run_child_process fun(args: string[], opts?: HollowProcessRunOpts): boolean, string, string
---@field run_process fun(cmd: string, args?: string[]): HollowProcessRunResult
---@field default_config_path fun(): string|nil
---@field json_encode fun(value: any): string

---@field json_decode fun(text: string): any
---@field on_key fun(handler: fun(key: string, mods: integer, text?: string): boolean) `text` is the layout's typed text ("" for none); nil when unknown.
---@field on_file_drop fun(handler: HollowFileDropHandler|nil)
---@field split_pane fun(opts_or_direction: HollowSplitPaneOpts|string, ratio?: number, domain?: string)
---@field toggle_pane_maximized fun(pane_id?: integer, show_background?: boolean)
---@field toggle_pane_minimized fun()
---@field set_pane_floating fun(pane_id?: integer, floating?: boolean)
---@field set_floating_pane_bounds fun(pane_id?: integer, x?: number, y?: number, width?: number, height?: number)
---@field move_pane fun(pane_id?: integer, direction: string, amount?: number)
---@field move_pane_to_tab fun(pane_id: integer, tab_id: integer, direction: "vertical"|"horizontal", ratio: number): boolean
---@field close_pane fun()
---@field focus_pane fun(direction: string)
---@field focus_pane_by_id fun(pane_id: integer): boolean
---@field resize_pane fun(axis: string, delta: number)
---@field copy_selection fun()
---@field clipboard_write fun(text:string):boolean
---@field paste_clipboard fun()
---@field scroll_active fun(delta: integer)
---@field scroll_active_page fun(pages: integer)
---@field scroll_active_top fun()
---@field scroll_active_bottom fun()
---@field prompt_jump fun(direction: "prev"|"next")
---@field set_bar_cache_state fun(surface: string, dirty: boolean, expires_at_ms: integer, visible: boolean)
---@field copy_mode_enter fun()
---@field copy_mode_exit fun()
---@field copy_mode_move fun(direction: "left"|"right"|"up"|"down"|"page_up"|"page_down"|"line_start"|"line_end"|"top"|"bottom", extend?: boolean)
---@field copy_mode_begin_selection fun(block?: boolean)
---@field copy_mode_clear_selection fun()
---@field copy_mode_copy fun()
---@field copy_mode_open_search fun()
---@field copy_mode_search_set_query fun(query: string)
---@field copy_mode_search_next fun()
---@field copy_mode_search_prev fun()
---@field quick_select_start fun(action: "open"|"copy")
---@field select_minimized_pane fun()
---@field quick_select_handlers fun(match_handler:fun(row_text:string):table[], action_handler:fun(kind:string, pattern_index:integer, text:string, fallback:string):string)
---@field link_route_handler fun(handler:fun(request:table):any)
---@field platform HollowPlatformInfo

---@class HollowUiModuleExports
---@field dispatch_widget_event fun(name:string, payload:HollowUiNodeEventPayload)
---@field dispatch_overlay_key fun(key:string, mods:HollowUiKeyMods):boolean
---@field handle_bar_node_event fun(kind:string, payload:HollowUiBarNodePayload|any)

---@class HollowClipboardNamespace
---@field write fun(text:string):boolean Queue a clipboard write; false if unavailable or rejected. Embedded NUL is unsupported.

---@class HollowTimeNamespace
---@field now_ms fun(): integer

---@class HollowResumeConfig
---@field enabled? boolean Collect and resume reports; defaults to true on persistent POSIX sessions
---@field defaults? boolean Use built-in trust rules; defaults to true
---@field allow_root? boolean Permit collection and recovery for root; defaults to false
---@field trust? table<string, HollowResumeRule|false> Rules keyed by program basename

---@alias HollowResumeMatcher fun(word: string, context: table): boolean
---@alias HollowResumeFlag "keep"|"drop"|"refuse"|false

---@class HollowResumeRule
---@field command (string|string[]|HollowResumeMatcher)[] Exact prefix; first word must be a literal or list of literals
---@field flags? table<string, HollowResumeFlag|{[1]: HollowResumeFlag, values?: integer}>
---@field dir? string|string[] Restrict the recorded working directory

---@class HollowResumeNamespace
---@field match { uuid: HollowResumeMatcher, id: HollowResumeMatcher, name: HollowResumeMatcher, any: HollowResumeMatcher, under: fun(dir: string): HollowResumeMatcher }

---@class Hollow
---@field clipboard HollowClipboardNamespace
---@field activity HollowActivityNamespace
---@field action HollowActionNamespace
---@field config HollowConfigNamespace
---@field shader HollowShaderNamespace
---@field fonts HollowFontsNamespace
---@field json HollowJsonNamespace
---@field term HollowTermNamespace
---@field resume HollowResumeNamespace
---@field workspace HollowWorkspaceNamespace
---@field async HollowAsyncNamespace
---@field events HollowEventsNamespace
---@field keymap HollowKeymapNamespace
---@field route HollowRouteNamespace
---@field ui HollowUi
---@field htp HollowHtpNamespace
---@field fs HollowFsNamespace
---@field process HollowProcessNamespace
---@field host HollowHostNamespace
---@field plugins HollowPluginsNamespace
---@field platform HollowPlatformInfo
---@field time HollowTimeNamespace
---@field on_gui_ready fun(handler: fun())
---@field on_file_drop fun(handler: HollowFileDropHandler|nil)
---@field log fun(...: any)
---@field inspect fun(value: any): string
---@field read_dir fun(path: string): string[]
---@field schedule fun(handler: fun())
---@field defer fun(handler: fun(), timeout_ms?: integer)
---@field color HollowColorModule
---@field util HollowUtilNamespace
---@field shape HollowShapeNamespace
---@field theme HollowThemeNamespace
---@field tbl HollowTblModule

---@type Hollow
hollow = {}

hollow.config = config
hollow.shader = shader
hollow.host = host
hollow.fonts = {}
hollow.json = json
hollow.term = term
hollow.workspace = workspace_api
hollow.events = events
hollow.keymap = keymap
hollow.route = {}
hollow.color = color
hollow.ui = ui
hollow.htp = htp
hollow.fs = fs
hollow.process = process
hollow.plugins = plugins

---@type HollowPlatformInfo
hollow.platform = {
  os = "",
  is_windows = false,
  is_linux = false,
  is_macos = false,
  default_shell = "",
}

---@class HollowColorModule
---@field is_hex_color fun(value:any): boolean
---@field normalize_hex_color fun<F>(value:any, fallback:F|nil): string|F|nil
---@field adjust_hex_color fun<F>(value:any, amount:number|string, fallback:F|nil): string|F|nil
---@field brighten_hex_color fun<F>(value:any, amount:number|string, fallback:F|nil): string|F|nil
---@field darken_hex_color fun<F>(value:any, amount:number|string, fallback:F|nil): string|F|nil
---@field contrast_hex_color fun<F>(value:any, amount:number|string, fallback:F|nil): string|F|nil
---@field hex_from_hsl fun(h:number, s:number, l:number): string
---@field hex_luminance fun(hex:string): number

---@class HollowUtilNamespace
---@field trim fun(value: any): string
---@field clone_value fun(value:any, seen:table|nil): any
---@field merge_tables fun(dst:table, src:table): table
---@field unsupported fun(name:string)
---@field host_now_ms fun(host_api:table|nil): integer
---@field path_separator fun(path:string|nil): string
---@field normalize_path fun(path:string, separator:string|nil): string|nil
---@field join_path fun(...:string): string
---@field basepath fun(path:string): string|nil
---@field basename fun(path:string): string|nil
---@field group_by fun(list:table, key_fn:fun(item:any):any): table, any[]
---@field has_any_key fun(t:table, keys:table): boolean

---@class HollowTbl
---@field get fun(self): table
---@field done fun(self): table
---@field totable fun(self): table
---@field each fun(self, fn:fun(v:any, i:integer, t:table)): HollowTbl
---@field map fun(self, fn:fun(v:any, i:integer, t:table):any): HollowTbl
---@field filter fun(self, fn:fun(v:any, i:integer, t:table):boolean): HollowTbl
---@field filter_map fun(self, fn:fun(v:any, i:integer, t:table):any|nil): HollowTbl
---@field take fun(self, n:integer): HollowTbl
---@field skip fun(self, n:integer): HollowTbl
---@field flatten fun(self): HollowTbl
---@field flat_map fun(self, fn:fun(v:any, i:integer, t:table):table|any): HollowTbl
---@field reduce fun(self, fn:fun(acc:any, v:any, i:integer, t:table):any, initial:any|nil): any
---@field some fun(self, fn:fun(v:any, i:integer, t:table):boolean): boolean
---@field every fun(self, fn:fun(v:any, i:integer, t:table):boolean): boolean
---@field find fun(self, fn:fun(v:any, i:integer, t:table):boolean): any, integer|nil
---@field first fun(self): any|nil
---@field last fun(self): any|nil
---@field len fun(self): integer
---@field count fun(self, fn?:fun(v:any):boolean): integer
---@field nth fun(self, n:integer): any|nil
---@field sort fun(self, fn?:fun(a:any, b:any):boolean): HollowTbl
---@field reverse fun(self): HollowTbl
---@field uniq fun(self, fn?:fun(v:any):any): HollowTbl
---@field concat fun(self, ...:table|any): HollowTbl
---@field join fun(self, sep?:string): string
---@field group_by fun(self, fn:fun(v:any):any): table
---@field chunk fun(self, n:integer): HollowTbl
---@field entries fun(self): table
---@field map_entries fun(self, fn:fun(k:any, v:any):any, any): table
---@field pick fun(self, ...:any): table
---@field omit fun(self, ...:any): table

---@class HollowTblModule
---@field range fun(start:integer, stop:integer, step?:integer): HollowTbl
---@field new fun(t:table|nil): HollowTbl
---@overload fun(t: table|nil): HollowTbl

---@type HollowTblModule
hollow.tbl = {}

hollow.util = {}

return hollow
