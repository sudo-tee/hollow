const frame_mod = @import("sokol/frame.zig");
const pointer_mod = @import("sokol/pointer.zig");
const ui_surfaces = @import("sokol/ui_surfaces.zig");
const win32_window = @import("sokol/win32_window.zig");

const defaultClearColor = frame_mod.defaultClearColor;
const frameCb = frame_mod.frameCb;
const DockHeaderHover = pointer_mod.DockHeaderHover;
const FloatingDrag = pointer_mod.FloatingDrag;
const FloatingPillHover = pointer_mod.FloatingPillHover;
const MenuGesture = pointer_mod.MenuGesture;
const PaneControlHover = pointer_mod.PaneControlHover;
const PaneControlPress = pointer_mod.PaneControlPress;
const PaneControlTarget = pointer_mod.PaneControlTarget;
const PaneDragHover = pointer_mod.PaneDragHover;
const cancelPillSelection = pointer_mod.cancelPillSelection;
const clearMenuGestures = pointer_mod.clearMenuGestures;
const expirePaneControlPress = pointer_mod.expirePaneControlPress;
const finishMenuGesture = pointer_mod.finishMenuGesture;
const floatingPillAt = pointer_mod.floatingPillAt;
const focusFloatingPill = pointer_mod.focusFloatingPill;
const handleMouseButton = pointer_mod.handleMouseButton;
const handleMouseMove = pointer_mod.handleMouseMove;
const handleScroll = pointer_mod.handleScroll;
const layoutDragEvent = pointer_mod.layoutDragEvent;
const layout_drag = pointer_mod.layout_drag;
const menuButtonMask = pointer_mod.menuButtonMask;
const menuSurfaces = pointer_mod.menuSurfaces;
const pane_actions = pointer_mod.pane_actions;
const pillKeyDown = pointer_mod.pillKeyDown;
const setDockHeaderHover = pointer_mod.setDockHeaderHover;
const setFloatingPillHover = pointer_mod.setFloatingPillHover;
const setMouseCursor = pointer_mod.setMouseCursor;
const setMouseCursorHidden = pointer_mod.setMouseCursorHidden;
const setPaneDragHover = pointer_mod.setPaneDragHover;
const setTextSelectionCursor = pointer_mod.setTextSelectionCursor;
const stopFloatingDrag = pointer_mod.stopFloatingDrag;
const takeLuaPaneRelease = pointer_mod.takeLuaPaneRelease;
const updateFloatingDrag = pointer_mod.updateFloatingDrag;
const updateLuaPaneHover = pointer_mod.updateLuaPaneHover;
const updatePaneControlHover = pointer_mod.updatePaneControlHover;
const updateTerminalPointerCursor = pointer_mod.updateTerminalPointerCursor;
const BarCache = ui_surfaces.BarCache;
const ButtonPress = ui_surfaces.ButtonPress;
const MAX_OVERLAY_SURFACES = ui_surfaces.MAX_OVERLAY_SURFACES;
const WidgetPreRasterCtx = ui_surfaces.WidgetPreRasterCtx;
const WidgetRenderCtx = ui_surfaces.WidgetRenderCtx;
const backgroundTintBlend = ui_surfaces.backgroundTintBlend;
const cancelOverlayScrollbarDrag = ui_surfaces.cancelOverlayScrollbarDrag;
const claySurfaceEvent = ui_surfaces.claySurfaceEvent;
const clay_grid_debug = ui_surfaces.clay_grid_debug;
const gridDebugEvent = ui_surfaces.gridDebugEvent;
const inspectorResizeEvent = ui_surfaces.inspectorResizeEvent;
const native_surface = ui_surfaces.native_surface;
const surfaceInspectorEvent = ui_surfaces.surfaceInspectorEvent;
const updateBarHover = ui_surfaces.updateBarHover;
const updateSidebarHover = ui_surfaces.updateSidebarHover;
const WinHwnd = win32_window.WinHwnd;
const WinLongPtr = win32_window.WinLongPtr;
const applyWindowChrome = win32_window.applyWindowChrome;
const beforeShowCb = win32_window.beforeShowCb;
const win32 = win32_window.win32;

pub const std = @import("std");
pub const io = @import("../io.zig");
pub const builtin = @import("builtin");
pub const c = @import("sokol_c");
const WindowHost = @import("window_host.zig").WindowHost;
const BackgroundImage = @import("background_image.zig").BackgroundImage;
pub const post_shader = @import("post_shader.zig");
const window_placement = if (builtin.os.tag == .windows) @import("window_placement_windows.zig") else struct {};
const icon_data = @import("icon_data");
pub const fastmem = @import("../fastmem.zig");
pub const App = @import("../app.zig").App;
pub const lua_mod = @import("../lua_bridge.zig");
pub const ghostty = @import("../term/ghostty.zig");
pub const bar = @import("../ui/bar.zig");
pub const ui_semantics = @import("../ui/semantics.zig");
pub const LayoutLeaf = @import("../mux.zig").LayoutLeaf;
pub const MAX_LAYOUT_LEAVES = @import("../mux.zig").MAX_LAYOUT_LEAVES;
const SplitNode = @import("../mux.zig").SplitNode;
const SplitDirection = @import("../mux.zig").SplitDirection;
pub const PaneBounds = @import("../mux.zig").PaneBounds;
pub const FtRenderer = @import("ft_renderer.zig").FtRenderer;
pub const terminal_render_app = @import("terminal_render_app.zig");
pub const terminal_render = @import("terminal_render.zig");
const FtRendererConfig = @import("font_config.zig").FtRendererConfig;
pub const Config = @import("../config.zig").Config;
const pane_cache = @import("pane_cache.zig");
const PaneCache = pane_cache.PaneCache;
pub const Pane = @import("../pane.zig").Pane;
const TerminalPane = @import("../term/terminal_pane.zig").TerminalPane;
pub const selection = @import("../selection.zig");
pub const scroll = @import("../app/scroll.zig");
pub const copy_mode = @import("../app/copy_mode.zig");
pub const quick_select = @import("../app/quick_select.zig");
pub const selection_mod = @import("../app/selection.zig");
pub const mux_ops = @import("../app/session_controller.zig");
pub const cmd_ipc = @import("../app/command_dispatcher.zig");
pub const input = @import("../app/input.zig");
pub const session_notice = @import("../session/notice.zig");
pub const dead_pane = @import("../session/dead_pane.zig");
const text_helpers = @import("../app/text_helpers.zig");
pub const debug_timing = @import("debug_timing.zig");
pub const app_profile = @import("app_profile.zig");
pub const rounded_border = @import("rounded_border.zig");
pub const text_width = @import("../text_width.zig");
pub const clay = @import("clay_c");
pub const ClaySurface = @import("../ui/clay_surface.zig").Surface;
pub const LuaPaneSurface = @import("../ui/lua_surface.zig").LuaSurface;

/// The window surface carries alpha. Decided once before the window opens.
pub var g_transparent_surface = false;
pub var g_requested_backdrop: ?Config.Background.Backdrop = null;
pub var g_backdrop_active = false;
pub var g_background_image: BackgroundImage = .{};
pub var g_post_chain: post_shader.Chain = .{};
pub var g_widget_blur: post_shader.WidgetBlur = .{};
pub var g_widget_blur_frame = false;
pub var g_widget_scene_pip: c.sgl_pipeline = .{ .id = 0 };

pub var g_clay_surface: ClaySurface = .{};
pub var g_sidebar_clay: ClaySurface = .{};
pub var g_sidebar_bounds: ?ui_semantics.Bounds = null;
// Stable allocations: each lower overlay retains its Clay scroll/layout state
// and owns all text until the following pre-raster pass.
pub var g_clay_overlays: std.ArrayList(*ClaySurface) = .empty;
pub var g_native_bars: [2]native_surface.Surface = .{ .{}, .{} };
pub var g_native_debug: native_surface.Surface = .{};
pub var g_grid_debug: clay_grid_debug.GridDebug = .{};

/// True while the inspector panel's left edge is being dragged.
pub var g_inspector_resizing = false;
/// Set by a drag so the next Lua sync publishes the new width.
pub var g_inspector_width_dirty = false;

pub fn enqueueQuickSelectInput(app: *App, value: quick_select.Input) void {
    if (!app.enqueueMouse(.{ .quick_select_input = value })) quick_select.disarmInput(app);
}

pub const LUA_GLOBALSINDEX: c_int = -10002;
pub const Api = lua_mod.Api;
pub const State = lua_mod.State;
pub const LuaType = lua_mod.LuaType;

pub fn readyTerminal(pane: *Pane) ?*TerminalPane {
    const term = pane.asTerminal() orelse return null;
    return if (term.renderHelpersReady()) term else null;
}

pub fn paneRenderHelpersReady(pane: *const Pane) bool {
    const term = pane.asTerminalConst() orelse return false;
    return term.renderHelpersReady();
}

pub fn paneSynchronizedOutputActive(pane: *const Pane) bool {
    const term = pane.asTerminalConst() orelse return false;
    return term.synchronized_output_active;
}

pub fn paneViewportScrollPending(pane: *const Pane) bool {
    const term = pane.asTerminalConst() orelse return false;
    return term.viewport_scroll_pending;
}

var g_title_buf: [256]u8 = @splat(0);
var g_last_window_title: [256]u8 = @splat(0);
pub var g_renderer_ready = false;
pub var g_logged_first_frame = false;
pub var g_frame_index: usize = 0;
pub var g_ft_renderer: ?FtRenderer = null;
pub var g_gui_ready_fired = false;
pub var g_window_chrome_applied = false;
pub var g_prev_wnd_proc: WinLongPtr = 0;
pub var g_subclassed_hwnd: ?WinHwnd = null;
/// Set once custom chrome is active; `windowProc` then handles chrome messages.
pub var g_custom_chrome = false;
pub var g_nc_hover_max = false;
pub var g_nc_max_pressed = false;
pub var g_nc_tracking = false;
pub var g_window_iconified = false;
pub var g_restore_pending = false;
pub var g_render_state_colors_scratch: ghostty.RenderStateColors = undefined;
pub var g_swapchain_pass: c.sg_pass = std.mem.zeroes(c.sg_pass);
pub var g_ignore_resize_frames: usize = 0;
// ── Pane-divider drag state ───────────────────────────────────────────────────
// When the user presses the left mouse button on a split seam we record the
// node being dragged plus enough context to compute a new ratio from the raw
// mouse position during MOUSE_MOVE events.
//
// `g_drag_node`        — the SplitNode whose ratio we are adjusting (null = not dragging)
// `g_drag_direction`   — .vertical (left/right seam) or .horizontal (top/bottom seam)
// `g_drag_bounds`      — pixel rect of the node (needed to map cursor → ratio)
//
// The ratio formula for a vertical split:
//   new_ratio = (mouse_x - bounds.x) / bounds.width
// For horizontal:
//   new_ratio = (mouse_y - bounds.y) / bounds.height
pub var g_drag_node: ?*SplitNode = null;
pub var g_floating_drag: ?FloatingDrag = null;
pub var g_layout_drag: ?layout_drag.Drag = null;
pub var g_layout_drag_escape_up = false;
pub var g_pane_drag_hover: ?PaneDragHover = null;

pub var g_pane_control_hover: ?PaneControlHover = null;
pub var g_pane_control_press: ?PaneControlPress = null;
pub var g_pane_controls_hidden: ?usize = null;
pub var g_pane_controls_shift = false;
pub var g_pane_control_tooltip_at: ?i128 = null;

pub var g_dock_header_hover: ?DockHeaderHover = null;

pub var g_floating_pill_hover: ?FloatingPillHover = null;

pub var g_pill_keys: std.StaticBitSet(512) = .empty;

pub var g_drag_direction: SplitDirection = .vertical;
pub var g_drag_bounds: PaneBounds = .{ .x = 0, .y = 0, .width = 1, .height = 1 };
pub var g_drag_grab_offset: f32 = 0;
pub var g_mouse_button_down: ?ghostty.MouseButton = null;
pub var g_lua_pane_button: ?ghostty.MouseButton = null;
pub var g_mouse_x: f32 = 0;
pub var g_mouse_y: f32 = 0;
pub var g_top_bar_cache: BarCache = .{};
pub var g_bottom_bar_cache: BarCache = .{};
// Overlay surfaces painted this frame, bottom to top. Input queries their
// retained layouts instead of copying hit geometry each frame.
pub var g_overlay_surfaces: [MAX_OVERLAY_SURFACES]*ClaySurface = undefined;
pub var g_overlay_surface_count: usize = 0;
pub var g_overlay_has_modal: bool = false;

pub var g_sidebar_hovered = false;
pub var g_overlay_scrollbar_drag_id: [ui_semantics.max_id_len]u8 = undefined;
pub var g_overlay_scrollbar_drag_id_len: usize = 0;
pub var g_overlay_scrollbar_drag_grab_y: f32 = 0;
pub var g_overlay_scrollbar_drag_stack_index: usize = 0;

// Frames since last drag release — used for post-release diagnostics.
// Set to 0 on release, incremented each frame until > 20.
pub var g_frames_since_drag_release: usize = std.math.maxInt(usize);
pub var g_idle_frame_ns: i128 = 8_000_000;
var g_swallow_char_pending: u8 = 0;
var g_swallow_char_until_frame: u64 = 0;
/// Tracks modifier keys we have observed a physical key-up for while
/// focused.  The OS can report stuck modifiers after focus loss or modal
/// loops (e.g. GetKeyState on Windows) — if we saw the release but the OS
/// still reports the bit, ghosttyMods() suppresses it.
///
/// We track *released* bits rather than *held* bits so that modifiers held
/// before the window gains focus (Alt-Tab into hollow, Ctrl+click to focus)
/// are trusted: no key-down fires for an already-held modifier, so a
/// held-bit model would wrongly strip them.  Cleared on focus loss so the
/// OS report is authoritative again on refocus.
var g_released_mods: u32 = 0;
var g_shift_left_down = false;
var g_shift_right_down = false;
var g_right_alt_down = false;
pub var g_selection_pointer_active = false;
pub var g_selection_pointer_pane: ?*Pane = null;
pub const MotionCell = struct {
    pane: *Pane,
    point: selection.CellPoint,
    held_button: ?ghostty.MouseButton,
    mods: u32,
    tracking: u32,
    layout_generation: u32,
};
pub var g_last_motion_cell: ?MotionCell = null;
pub var g_motion_outside_terminal = false;
pub var g_pending_mouse_move: ?c.sapp_event = null;
pub var g_linux_window_resize_active = false;
// Double/triple click tracking (event thread only)
pub var g_click_count: u32 = 0;
pub var g_last_click_time_ms: u64 = 0;
pub var g_last_click_x: f32 = 0;
pub var g_last_click_y: f32 = 0;
pub var g_scrollbar_drag_pane: ?*Pane = null;
pub var g_scrollbar_drag_metrics: ?App.ScrollbarMetrics = null;
pub var g_scrollbar_drag_grab_y: f32 = 0.0;
pub var g_scrollbar_hover_pane: ?*Pane = null;
pub var g_terminal_pointer_mods: ?u32 = null;
pub var g_skip_mouse_release: ?ghostty.MouseButton = null;
pub var g_skip_mouse_move_frames: u32 = 0;
pub var g_block_left_mouse_until_up: bool = false;
pub var g_block_all_mouse_until_up: bool = false;

// Per-pane render-to-texture caches.
// Keyed by pane pointer (stable for the lifetime of the pane).
// MAX_LAYOUT_LEAVES is the max concurrent panes we ever render.
pub const MAX_PANE_CACHES = MAX_LAYOUT_LEAVES;
pub const MAX_CACHED_VISIBLE_PANES = 12;
/// Open-addressing hash map capacity for per-row content caching.
/// Keys are GhosttyRow raw values (u64); values are cell-content hashes (u64).
/// Must be a power of 2.  2048 slots at 2×8 bytes = 32 KB per pane — fine.
const ROW_MAP_CAP = 2048;
const ROW_MAP_MASK = ROW_MAP_CAP - 1;

const CacheValidity = enum {
    invalid,
    priming,
    valid,
};

const SelectionRowBounds = struct { start: usize, end: usize };

fn selectionBoundsForRow(range: ?selection.Range, row: usize) ?SelectionRowBounds {
    const value = range orelse return null;
    if (!selection.rowIntersects(value, row)) return null;
    if (value.block or value.start.row == value.end.row) return .{ .start = value.start.col, .end = value.end.col };
    if (row == value.start.row) return .{ .start = value.start.col, .end = std.math.maxInt(usize) };
    if (row == value.end.row) return .{ .start = 0, .end = value.end.col };
    return .{ .start = 0, .end = std.math.maxInt(usize) };
}

pub fn selectionRedrawRange(previous: ?selection.Range, current: ?selection.Range) ?selection.Range {
    if (std.meta.eql(previous, current)) return null;
    const first = previous orelse current.?;
    const second = current orelse previous.?;
    var start_row = @min(first.start.row, second.start.row);
    var end_row = @max(first.end.row, second.end.row);
    while (start_row <= end_row and std.meta.eql(selectionBoundsForRow(previous, start_row), selectionBoundsForRow(current, start_row))) start_row += 1;
    if (start_row > end_row) return null;
    while (end_row > start_row and std.meta.eql(selectionBoundsForRow(previous, end_row), selectionBoundsForRow(current, end_row))) end_row -= 1;
    return .{
        .start = .{ .row = start_row, .col = 0 },
        .end = .{ .row = end_row, .col = std.math.maxInt(usize) },
    };
}

pub const ROW_MAP_EMPTY: ghostty.RowId = 0; // sentinel: slot is unoccupied
const PaneCacheEntry = struct {
    pane: *const Pane,
    pane_id: usize,
    cache: PaneCache,
    /// Newly created or resized render targets must be cleared on their next
    /// render pass; LOAD on an uninitialized RT leaves visible garbage.
    needs_clear: bool = true,
    /// After a geometry change, keep forcing full redraws for a couple of
    /// frames so terminal reflow/resize fallout cannot leave stale glyphs in
    /// the cache.
    force_full_frames: u8 = 2,
    layout_generation: u32 = 0,
    stable_after_resize: bool = false,
    last_cols: u16 = 0,
    last_rows: u16 = 0,
    validity: CacheValidity = .invalid,
    /// This pane rendered after this frame's sole atlas upload, then rasterized
    /// more glyphs into CPU atlas memory. Redraw it after those glyphs upload.
    atlas_repair_pending: bool = false,
    /// The renderer's `atlas_reset_epoch` at the time this pane was last
    /// rendered to its RT. Only a destructive atlas eviction (which moves
    /// existing glyph UVs) invalidates cached RT pixels — append-only glyph
    /// uploads leave existing UVs untouched, so cached pixels stay valid
    /// and appends do NOT force a full redraw. Compared against
    /// `rend.atlas_reset_epoch`; mismatch → `atlas_stale` (force full redraw).
    last_atlas_reset_epoch: u64 = 0,
    /// Cached terminal background color used for the RT. If this changes we need
    /// one full clear so the padding and any untouched pixels match the new theme.
    last_bg_color: ghostty.ColorRgb = .{ .r = 0, .g = 0, .b = 0 },
    has_bg_color: bool = false,
    last_translucent_bg: bool = false,
    last_cell_bg_alpha: u8 = 255,
    last_powerline_generation: u32 = 0,
    /// Open-addressing map: opaque, scroll-stable row ID → cell-content hash.
    /// Slot is empty when key == ROW_MAP_EMPTY (0).
    row_map_keys: [ROW_MAP_CAP]ghostty.RowId = @splat(ROW_MAP_EMPTY),
    row_map_vals: [ROW_MAP_CAP]u64 = @splat(0),
    /// Cursor row from the *previous* rendered frame (0-based).
    /// Used to force-clear old cursor pixels when the cursor moves to a new row
    /// and ghostty does not mark the old cursor row as dirty (content unchanged).
    /// Initialised to maxInt(usize) so it matches no row on the first frame.
    prev_cursor_row: usize = std.math.maxInt(usize),
    /// True when the previous cached render consumed PTY output. The first
    /// quiet frame after a burst gets one full refresh before cache reuse.
    pty_burst_active: bool = false,
    last_cursor_row: usize = std.math.maxInt(usize),
    last_cursor_col: usize = std.math.maxInt(usize),
    last_cursor_visible: bool = false,
    last_cursor_blinking: bool = false,
    last_cursor_blink_visible: bool = true,
    last_cursor_password_input: bool = false,
    last_cursor_wide_tail: bool = false,
    last_cursor_style: ghostty.CursorVisualStyle = .block,
    last_cursor_focused: bool = false,
    has_cursor_state: bool = false,
    last_selection_range: ?selection.Range = null,
};
var g_checked_close_generation: ?u64 = null;
pub var g_pane_caches: [MAX_PANE_CACHES]?PaneCacheEntry = @splat(null);

/// Find or create a PaneCacheEntry for the given pane at the given pixel dimensions.
/// If the existing cache is the wrong size it is destroyed and recreated.
pub fn getOrCreatePaneCacheEntry(pane: *const Pane, w: u32, h: u32) ?*PaneCacheEntry {
    if (w == 0 or h == 0) return null;
    // Search for an existing entry.
    var free_slot: usize = MAX_PANE_CACHES;
    for (&g_pane_caches, 0..) |*slot, i| {
        if (slot.*) |*entry| {
            if (entry.pane == pane) {
                if (entry.cache.needsResize(w, h)) {
                    entry.cache.deinit();
                    entry.cache = PaneCache.init(w, h);
                    entry.cache.clear();
                    entry.needs_clear = true;
                    entry.force_full_frames = 2;
                    entry.layout_generation = 0;
                    entry.stable_after_resize = false;
                    entry.last_cols = 0;
                    entry.last_rows = 0;
                    entry.validity = .invalid;
                    entry.atlas_repair_pending = false;
                    @memset(&entry.row_map_keys, ROW_MAP_EMPTY);
                    @memset(&entry.row_map_vals, 0);
                    entry.prev_cursor_row = std.math.maxInt(usize);
                    entry.pty_burst_active = false;
                    entry.last_cursor_row = std.math.maxInt(usize);
                    entry.last_cursor_col = std.math.maxInt(usize);
                    entry.last_cursor_visible = false;
                    entry.last_cursor_blinking = false;
                    entry.last_cursor_blink_visible = true;
                    entry.last_cursor_password_input = false;
                    entry.last_cursor_wide_tail = false;
                    entry.last_cursor_style = .block;
                    entry.last_cursor_focused = false;
                    entry.has_cursor_state = false;
                    entry.last_selection_range = null;
                    entry.last_atlas_reset_epoch = 0; // size changed — force full redraw next frame
                    entry.has_bg_color = false;
                }
                return entry;
            }
        } else {
            if (free_slot == MAX_PANE_CACHES) free_slot = i;
        }
    }
    // Not found — allocate a new slot.
    if (free_slot == MAX_PANE_CACHES) {
        std.log.warn("sokol_runtime: pane cache table full ({d} entries)", .{MAX_PANE_CACHES});
        return null;
    }
    var new_entry = PaneCacheEntry{
        .pane = pane,
        .pane_id = pane.id,
        .cache = PaneCache.init(w, h),
        .needs_clear = true,
        .force_full_frames = 2,
        .layout_generation = 0,
        .stable_after_resize = false,
        .last_cols = 0,
        .last_rows = 0,
        .validity = .invalid,
        .last_atlas_reset_epoch = 0,
        .pty_burst_active = false,
    };
    new_entry.cache.clear();
    g_pane_caches[free_slot] = new_entry;
    return &g_pane_caches[free_slot].?;
}

pub fn paneCacheReadyForPresent(pane: *const Pane, w: u32, h: u32) bool {
    for (&g_pane_caches) |*slot| {
        const entry = if (slot.*) |*entry| entry else continue;
        if (entry.pane != pane) continue;
        return !entry.cache.needsResize(w, h) and
            entry.validity != .invalid and
            !entry.needs_clear;
    }
    return false;
}

/// Release the cache entry for a pane that has been destroyed.
fn releasePaneCache(pane: *const Pane) void {
    for (&g_pane_caches) |*slot| {
        if (slot.*) |*entry| {
            if (entry.pane == pane) {
                entry.cache.deinit();
                slot.* = null;
                return;
            }
        }
    }
}

pub fn releaseAllPaneCaches() void {
    g_checked_close_generation = null;
    for (&g_pane_caches) |*slot| {
        if (slot.*) |*entry| {
            entry.cache.deinit();
            slot.* = null;
        }
    }
}

pub fn prunePaneCachesToVisible(leaves: []const LayoutLeaf, single_visible_pane: ?*Pane) void {
    for (&g_pane_caches) |*slot| {
        const entry = if (slot.*) |*entry| entry else continue;
        var keep = false;
        if (single_visible_pane) |pane| {
            if (entry.pane == pane) keep = true;
        }
        if (!keep) {
            for (leaves) |leaf| {
                if (entry.pane == leaf.pane) {
                    keep = true;
                    break;
                }
            }
        }
        if (!keep) {
            entry.cache.deinit();
            slot.* = null;
        }
    }
}

pub var g_button_press: ButtonPress = .{};

pub var g_widget_render_ctx: ?WidgetRenderCtx = null;
pub var g_rect_pip: c.sgl_pipeline = .{ .id = 0 };
pub var g_background_overlay_pip: c.sgl_pipeline = .{ .id = 0 };

pub var g_widget_pre_raster_ctx: ?WidgetPreRasterCtx = null;

pub fn framebufferSize() struct { width: f32, height: f32 } {
    return .{
        .width = c.sapp_widthf(),
        .height = c.sapp_heightf(),
    };
}

fn windowSizeToPixels(width: f32, height: f32) struct { width: u32, height: u32 } {
    return .{
        .width = @max(1, @as(u32, @intFromFloat(width))),
        .height = @max(1, @as(u32, @intFromFloat(height))),
    };
}

pub fn rebuildFtRenderer(app: *App) void {
    if (g_ft_renderer) |*renderer| {
        renderer.deinit();
        g_ft_renderer = null;
    }

    const dpi_scale = c.sapp_dpi_scale();
    std.log.info("sokol dpi_scale={d:.2} font_size={d:.1} line_height={d:.2} family={s}", .{ dpi_scale, app.config.fonts.size, app.config.fonts.line_height, app.config.fonts.family orelse "(null)" });

    const swapchain = c.sglue_swapchain();
    const swapchain_color_format = if (swapchain.color_format != c.SG_PIXELFORMAT_NONE)
        swapchain.color_format
    else
        c.sglue_environment().defaults.color_format;

    g_ft_renderer = FtRenderer.init(app.allocator, .{
        .font_size = app.config.fonts.size,
        .dpi_scale = dpi_scale,
        .line_height = app.config.fonts.line_height,
        .padding_x = app.config.fonts.padding_x + @as(f32, @floatFromInt(app.config.terminal_padding.left)),
        .padding_y = app.config.fonts.padding_y + @as(f32, @floatFromInt(app.config.terminal_padding.top)),
        .coverage_boost = app.config.fonts.coverage_boost,
        .coverage_add = app.config.fonts.coverage_add,
        .smoothing = switch (app.config.fonts.smoothing) {
            .grayscale => .grayscale,
            .subpixel => .subpixel,
        },
        .hinting = switch (app.config.fonts.hinting) {
            .none => .none,
            .light => .light,
            .normal => .normal,
        },
        .ligatures = app.config.fonts.ligatures,
        .embolden = app.config.fonts.embolden,
        .regular_embolden = app.config.fonts.regular_embolden,
        .bold_embolden = app.config.fonts.bold_embolden,
        .italic_embolden = app.config.fonts.italic_embolden,
        .bold_italic_embolden = app.config.fonts.bold_italic_embolden,
        .family = app.config.fonts.family,
        .regular_path = app.config.fonts.regular,
        .bold_path = app.config.fonts.bold,
        .italic_path = app.config.fonts.italic,
        .bold_italic_path = app.config.fonts.bold_italic,
        .fallback_paths = app.config.fonts.fallback_paths.items,
        .ui = .{
            .font_size = app.config.fonts.ui.size,
            .line_height = app.config.fonts.ui.line_height,
            .embolden = app.config.fonts.ui.embolden,
            .regular_embolden = app.config.fonts.ui.regular_embolden,
            .bold_embolden = app.config.fonts.ui.bold_embolden,
            .family = app.config.fonts.ui.family,
            .regular_path = app.config.fonts.ui.regular,
            .bold_path = app.config.fonts.ui.bold,
            .fallback_paths = app.config.fonts.ui.fallback_paths.items,
        },
    }, swapchain_color_format) catch |err| blk: {
        std.log.err("ft_renderer init failed: {}", .{err});
        break :blk null;
    };

    invalidateAllPaneCaches();
    g_renderer_ready = false;

    if (g_ft_renderer) |*renderer| {
        renderer.warmupAtlas();
        const cw: u32 = @max(1, @as(u32, @intFromFloat(renderer.cell_w)));
        const ch: u32 = @max(1, @as(u32, @intFromFloat(renderer.cell_h)));
        const ui_cw: u32 = @max(1, @as(u32, @intFromFloat(renderer.ui_cell_w)));
        const ui_ch: u32 = @max(1, @as(u32, @intFromFloat(renderer.ui_cell_h)));
        app.setCellSizes(cw, ch, ui_cw, ui_ch);
        const pixel_size = windowSizeToPixels(c.sapp_widthf(), c.sapp_heightf());
        app.requestResize(pixel_size.width, pixel_size.height);
    }
}

pub fn sleepForFrameCap(app: *App, wake_generation: u32, frame_start_ns: i128, frame_end_ns: i128, target_fps: u32) void {
    if (app.config.vsync or target_fps == 0 or app.hasPendingCommand()) return;

    const target_frame_ns = @divFloor(std.time.ns_per_s, @as(i128, @intCast(target_fps)));
    const deadline_ns = frame_start_ns + target_frame_ns;
    if (frame_end_ns >= deadline_ns) return;

    sleepUntilWakeOrDeadline(app, wake_generation, deadline_ns);
}

pub fn frameDeadlineNs(app: *const App) i128 {
    const target_fps: u32 = if (!app.config.vsync and app.config.max_fps > 0) app.config.max_fps else 60;
    const configured_deadline_ns = @divFloor(std.time.ns_per_s, @as(i128, @intCast(target_fps)));
    // Keep 120 FPS caps from treating ordinary 60 FPS work as overload.
    return @max(@divFloor(std.time.ns_per_s, 60), configured_deadline_ns);
}

pub fn sleepUntilWakeOrDeadline(app: *App, wake_generation: u32, deadline_ns: i128) void {
    var now_ns = io.nanoTimestamp();
    while (now_ns < deadline_ns and app.currentWakeGeneration() == wake_generation) {
        const remaining_ns = deadline_ns - now_ns;
        app.waitForWake(wake_generation, @intCast(remaining_ns));
        now_ns = io.nanoTimestamp();
    }
}

/// `.always` shaders animate on their own, but an idle window still paces them
/// with the idle frame cap. Only the idle wake-up renders them at full rate.
pub fn activeShaderAnimation(animation: Config.CustomShader.Animation) Config.CustomShader.Animation {
    return if (animation == .always) .off else animation;
}

pub fn shouldUseIdleFrameCap(app: *App, visually_active: bool, now_ns: i128) bool {
    if (app.config.vsync or visually_active or app.config.idle_max_fps == 0) return false;
    const recent_activity_grace_ns: i128 = 150_000_000;
    return app.last_visual_activity_ns == 0 or now_ns - app.last_visual_activity_ns >= recent_activity_grace_ns;
}

pub fn run(app: *App) !void {
    app.focus_floating_pill = focusFloatingPill;
    defer app.focus_floating_pill = null;
    g_renderer_ready = false;
    g_logged_first_frame = false;
    g_frame_index = 0;
    g_ft_renderer = null;
    @memset(g_last_window_title[0..], 0);
    g_gui_ready_fired = false;
    g_window_chrome_applied = false;
    g_requested_backdrop = null;
    g_backdrop_active = false;
    g_prev_wnd_proc = 0;
    g_subclassed_hwnd = null;
    g_window_iconified = false;
    g_restore_pending = false;
    g_ignore_resize_frames = 0;
    g_selection_pointer_active = false;
    g_selection_pointer_pane = null;
    g_last_motion_cell = null;
    g_motion_outside_terminal = false;
    g_pending_mouse_move = null;
    g_mouse_cursor_hidden = false;
    g_current_mouse_cursor = null;
    g_mouse_over_window = false;
    g_scrollbar_drag_pane = null;
    g_scrollbar_drag_metrics = null;
    g_scrollbar_drag_grab_y = 0.0;
    g_scrollbar_hover_pane = null;
    g_terminal_pointer_mods = null;
    g_skip_mouse_release = null;
    g_skip_mouse_move_frames = 0;
    g_block_left_mouse_until_up = false;
    g_block_all_mouse_until_up = false;
    frame_mod.g_last_frame_time_ns = 0;
    frame_mod.g_last_perf_sample_ns = 0;
    frame_mod.g_perf_accum_frame_ns = 0;
    frame_mod.g_perf_accum_frames = 0;
    frame_mod.g_perf_fps = 0;
    frame_mod.g_perf_frame_ms = 0;
    frame_mod.g_perf_window_max_frame_ns = 0;
    frame_mod.g_perf_max_frame_ms = 0;
    frame_mod.g_phase_accum_tick_ns = 0;
    frame_mod.g_phase_accum_offscreen_ns = 0;
    frame_mod.g_phase_accum_swapchain_ns = 0;
    frame_mod.g_phase_accum_offscreen_terminal_ns = 0;
    frame_mod.g_phase_accum_offscreen_bar_preraster_ns = 0;
    frame_mod.g_phase_accum_swapchain_panes_ns = 0;
    frame_mod.g_phase_accum_swapchain_ui_ns = 0;
    frame_mod.g_phase_accum_swapchain_glyph_ns = 0;
    frame_mod.g_phase_accum_swapchain_submit_ns = 0;
    frame_mod.g_phase_accum_dirty_frames = 0;
    frame_mod.g_phase_accum_clean_frames = 0;
    frame_mod.g_phase_sample_frames = 0;
    frame_mod.g_phase_last_log_ns = 0;
    frame_mod.g_last_frame_tick_ms = 0;
    frame_mod.g_last_frame_offscreen_ms = 0;
    frame_mod.g_last_frame_queue_ms = 0;
    frame_mod.g_last_frame_gpu_ms = 0;
    frame_mod.g_last_frame_swap_ms = 0;
    frame_mod.g_last_frame_offscreen_terminal_ms = 0;
    frame_mod.g_last_frame_offscreen_bar_preraster_ms = 0;
    frame_mod.g_last_frame_swapchain_panes_ms = 0;
    frame_mod.g_last_frame_swapchain_ui_ms = 0;
    frame_mod.g_last_frame_swapchain_glyph_ms = 0;
    frame_mod.g_last_frame_swapchain_submit_ms = 0;
    g_drag_node = null;
    g_floating_drag = null;
    g_pill_keys = .empty;
    g_layout_drag = null;
    g_layout_drag_escape_up = false;
    g_pane_drag_hover = null;
    g_dock_header_hover = null;
    g_pane_control_hover = null;
    g_pane_control_press = null;
    g_pane_controls_hidden = null;
    g_pane_controls_shift = false;
    g_pane_control_tooltip_at = null;
    g_mouse_button_down = null;
    g_lua_pane_button = null;
    g_transparent_surface = app.config.background.opacity < 1.0;

    var host = WindowHost.init(.{
        .context = app,
        .callbacks = .{
            .init = initCb,
            .frame = frameCb,
            .cleanup = cleanupCb,
            .event = eventCb,
        },
        .width = @intCast(app.config.window_width),
        .height = @intCast(app.config.window_height),
        .title = titleCString(app.config.windowTitle()),
        .vsync = app.config.vsync,
        .transparent = g_transparent_surface,
        .background = defaultClearColor(app),
        .before_show = if (builtin.os.tag == .windows) beforeShowCb else null,
    });
    if (builtin.os.tag == .linux) {
        // Sokol defaults to a GL 4.3 core context on Linux. Some GLX drivers
        // reject that request even though they can run a 3.3 core context.
        host.desc.gl.major_version = 3;
        host.desc.gl.minor_version = 3;
    }
    if (builtin.os.tag == .linux) {
        // On WSL2 the default Mesa DRI driver (virtio_gpu) can crash inside
        // the gallium driver during shader link.  The d3d12 gallium driver
        // (translates OpenGL → Direct3D 12 on the Windows host) works
        // reliably.  Detect WSL2 by the kernel release string and prefer
        // d3d12 unless the user already set GALLIUM_DRIVER.
        if (io.getEnvVarOwned(std.heap.page_allocator, "GALLIUM_DRIVER")) |owned| {
            std.heap.page_allocator.free(owned);
        } else |_| {
            var release_buf: [128]u8 = undefined;
            const release = readLineFromFile("/proc/sys/kernel/osrelease", &release_buf) catch "";
            if (std.ascii.findIgnoreCase(release, "microsoft") != null or
                std.ascii.findIgnoreCase(release, "wsl") != null)
            {
                std.log.info("WSL2 detected — forcing GALLIUM_DRIVER=d3d12", .{});
                _ = c.setenv("GALLIUM_DRIVER", "d3d12", 1);
            }
        }
    }
    std.log.info("sokol: vsync={s}", .{if (app.config.vsync) "on" else "off"});
    std.log.info("sokol: max_fps={d}", .{app.config.max_fps});
    std.log.info("sokol: renderer_single_pane_direct={s} (default=false, false=cached RT path)", .{
        if (app.config.renderer_single_pane_direct) "true" else "false",
    });
    std.log.info("sokol: renderer_safe_mode={s} (true=direct draw for all panes)", .{
        if (app.config.renderer_safe_mode) "true" else "false",
    });
    std.log.info("sokol: renderer_disable_swapchain_glyphs={s}", .{
        if (app.config.renderer_disable_swapchain_glyphs) "true" else "false",
    });
    std.log.info("sokol: renderer_disable_multi_pane_cache={s}", .{
        if (app.config.renderer_disable_multi_pane_cache) "true" else "false",
    });
    std.log.info("sokol: scroll_multiplier={d:.2}", .{app.config.scroll_multiplier});

    // Raise the Windows multimedia timer resolution to 1 ms so that
    // std.Thread.sleep() can hit sub-10ms targets accurately.
    // Without this the default 15.6 ms scheduler tick causes a 120 fps cap
    // to collapse to ~60 fps.  timeEndPeriod(1) is called in cleanupCb.
    if (builtin.os.tag == .windows and !app.config.vsync and app.config.max_fps > 0) {
        _ = win32.timeBeginPeriod(1);
    }

    // Set the window icon from pre-resized RGBA pixel data.
    host.desc.icon.images[0] = .{
        .width = 16,
        .height = 16,
        .pixels = .{ .ptr = &icon_data.icon_16x16_rgba, .size = icon_data.icon_16x16_rgba.len },
    };
    host.desc.icon.images[1] = .{
        .width = 32,
        .height = 32,
        .pixels = .{ .ptr = &icon_data.icon_32x32_rgba, .size = icon_data.icon_32x32_rgba.len },
    };
    host.desc.icon.images[2] = .{
        .width = 64,
        .height = 64,
        .pixels = .{ .ptr = &icon_data.icon_64x64_rgba, .size = icon_data.icon_64x64_rgba.len },
    };

    host.run();
}

fn initCb(user_data: ?*anyopaque) callconv(.c) void {
    app_profile.init();
    const app = appFromUserData(user_data) orelse return;
    std.log.info("sokol init callback", .{});

    var sg_desc = std.mem.zeroes(c.sg_desc);
    sg_desc.environment = c.sglue_environment();
    sg_desc.logger.func = c.slog_func;
    // The cached multi-pane renderer allocates per-pane images, views, samplers,
    // buffers, pipelines, and commit listeners. The sokol defaults are tuned for
    // simple demos and start failing once a realistic multi-project workspace has
    // many tabs plus split panes alive at once, even if only one tab is visible.
    sg_desc.buffer_pool_size = MAX_PANE_CACHES * 2 + 64;
    sg_desc.image_pool_size = MAX_PANE_CACHES * 2 + 32 + @import("ft_types.zig").MAX_ATLAS_PAGES;
    sg_desc.sampler_pool_size = MAX_PANE_CACHES * 3 + 32;
    sg_desc.shader_pool_size = 64;
    sg_desc.view_pool_size = MAX_PANE_CACHES * 4 + 64;
    sg_desc.max_commit_listeners = MAX_PANE_CACHES * 2 + 64;
    // Each pane cache ends up consuming a surprising number of sg pipelines:
    // one sokol_gl context default pipeline (5 backend pipelines) plus one
    // extra pane atlas and solid RGBA pipelines (another 10). With 6 panes we
    // exceed sokol_gfx's default pipeline pool size of 64. Lua
    // panes may lazily add a straight-alpha rectangle pipeline (another 5).
    // Terminal panes may lazily add a Powerline cell fade pipeline (another 5).
    sg_desc.pipeline_pool_size = MAX_PANE_CACHES * 28 + 64;
    c.sg_setup(&sg_desc);
    {
        const sc = c.sglue_swapchain();
        std.log.info("sokol: swapchain color_format={d} depth_format={d} samples={d}", .{ sc.color_format, sc.depth_format, sc.sample_count });
        std.log.info("sokol: environment color_format={d} depth_format={d} samples={d}", .{ sg_desc.environment.defaults.color_format, sg_desc.environment.defaults.depth_format, sg_desc.environment.defaults.sample_count });
    }

    // sokol_gl is required by sokol_fontstash for glyph rendering.
    var sgl_desc = std.mem.zeroes(c.sgl_desc_t);
    sgl_desc.logger.func = c.slog_func;
    // Floating layouts can queue several rounded contours per pane.
    sgl_desc.max_vertices = 1 << 18;
    sgl_desc.max_commands = 1 << 14;
    // Each pane cache owns its own sokol_gl context, plus the default context
    // used for swapchain/UI rendering. The sokol_gl default context pool size is
    // 4 total contexts, which makes the 4th cached pane fail to get a usable
    // context and drops overlays like the cursor. Size the pool to our cache cap.
    sgl_desc.context_pool_size = MAX_PANE_CACHES + 1;
    sgl_desc.pipeline_pool_size = MAX_PANE_CACHES * 5 + 16;
    c.sgl_setup(&sgl_desc);

    const swapchain = c.sglue_swapchain();
    const swapchain_color_format = if (swapchain.color_format != c.SG_PIXELFORMAT_NONE)
        swapchain.color_format
    else
        c.sglue_environment().defaults.color_format;

    var rect_pip_desc = pane_cache.uiRectPipelineDescriptor();
    rect_pip_desc.colors[0].pixel_format = swapchain_color_format;
    rect_pip_desc.depth.pixel_format = c.SG_PIXELFORMAT_NONE;
    g_rect_pip = c.sgl_make_pipeline(&rect_pip_desc);
    rect_pip_desc.colors[0].blend = backgroundTintBlend();
    g_background_overlay_pip = c.sgl_make_pipeline(&rect_pip_desc);
    rect_pip_desc.colors[0].blend = .{};
    g_widget_scene_pip = c.sgl_make_pipeline(&rect_pip_desc);

    if (!g_window_chrome_applied) g_window_chrome_applied = applyWindowChrome(app);
    if (builtin.os.tag == .windows and app.config.restore_window_placement) {
        if (c.sapp_win32_get_hwnd()) |hwnd| window_placement.restore(@ptrCast(@constCast(hwnd)));
    }
    app.setWindowMaximized(c.hollow_is_window_maximized());
    rebuildFtRenderer(app);

    _ = app.enqueueMouse(.{ .focus = true });
}

/// Release cache entries for panes that no longer exist in the mux.
/// Called once per frame after tick() has already cleaned up dead panes.
/// O(MAX_PANE_CACHES × live_pane_count) — negligible cost.
pub fn evictStalePaneCaches(app: *App) void {
    // Most frames only update existing panes. Coalesce all closures from
    // this tick into one sweep, after the mux has removed the dead panes.
    const generation = app.mux.?.pane_close_generation;
    if (g_checked_close_generation == generation) return;
    g_checked_close_generation = generation;

    for (&g_pane_caches) |*slot| {
        const entry = if (slot.*) |*entry| entry else continue;
        // Check if this pane pointer is still alive in the mux.
        var found = false;
        var iter = app.mux.?.paneIterator();
        while (iter.next()) |live_pane| {
            // The allocator can reuse a closed pane's address in the same tick.
            if (live_pane == entry.pane and live_pane.id == entry.pane_id) {
                found = true;
                break;
            }
        }
        if (!found) {
            std.log.info("evictStalePaneCaches: releasing cache for dead pane={x}", .{@intFromPtr(entry.pane)});
            entry.cache.deinit();
            slot.* = null;
        }
    }
}

pub fn invalidateAllPaneCaches() void {
    for (&g_pane_caches) |*slot| {
        if (slot.*) |*entry| {
            entry.needs_clear = true;
            entry.force_full_frames = 2;
            entry.layout_generation = 0;
            entry.stable_after_resize = false;
            entry.last_cols = 0;
            entry.last_rows = 0;
            entry.validity = .invalid;
            entry.atlas_repair_pending = false;
            entry.last_atlas_reset_epoch = 0;
            entry.has_bg_color = false;
            @memset(&entry.row_map_keys, ROW_MAP_EMPTY);
            @memset(&entry.row_map_vals, 0);
            entry.prev_cursor_row = std.math.maxInt(usize);
            entry.pty_burst_active = false;
        }
    }
}

pub fn invalidatePaneCacheForPane(pane: *const Pane) void {
    for (&g_pane_caches) |*slot| {
        if (slot.*) |*entry| {
            if (entry.pane != pane) continue;
            entry.needs_clear = true;
            entry.force_full_frames = 2;
            entry.layout_generation = 0;
            entry.stable_after_resize = false;
            entry.last_cols = 0;
            entry.last_rows = 0;
            entry.validity = .invalid;
            entry.atlas_repair_pending = false;
            entry.last_atlas_reset_epoch = 0;
            entry.has_bg_color = false;
            @memset(&entry.row_map_keys, ROW_MAP_EMPTY);
            @memset(&entry.row_map_vals, 0);
            entry.prev_cursor_row = std.math.maxInt(usize);
            entry.pty_burst_active = false;
            return;
        }
    }
}

fn rectsOverlap(a: PaneBounds, b: PaneBounds) bool {
    const a_right = a.x + a.width;
    const a_bottom = a.y + a.height;
    const b_right = b.x + b.width;
    const b_bottom = b.y + b.height;
    return a.x < b_right and a_right > b.x and a.y < b_bottom and a_bottom > b.y;
}

pub fn boundsCoveredByFloat(leaves: []const LayoutLeaf, bounds: PaneBounds) bool {
    for (leaves) |leaf| {
        if (rectsOverlap(leaf.bounds, bounds)) return true;
    }
    return false;
}

/// Force-exits if app teardown stalls, so a hidden window cannot linger as a
/// background process holding PTYs and the command-ipc address.
const ShutdownWatchdog = struct {
    const timeout_ns: u64 = 5 * std.time.ns_per_s;

    mutex: std.Io.Mutex = .init,
    done_condition: std.Io.Condition = .init,
    done: bool = false,
    thread: ?std.Thread = null,

    fn start(self: *ShutdownWatchdog) void {
        self.thread = std.Thread.spawn(.{}, watch, .{self}) catch null;
    }

    fn finish(self: *ShutdownWatchdog) void {
        self.mutex.lockUncancelable(io.get());
        self.done = true;
        self.done_condition.signal(io.get());
        self.mutex.unlock(io.get());
        if (self.thread) |thread| thread.join();
    }

    fn watch(self: *ShutdownWatchdog) void {
        self.mutex.lockUncancelable(io.get());
        defer self.mutex.unlock(io.get());
        const deadline = io.nanoTimestamp() + timeout_ns;
        while (!self.done) {
            const now = io.nanoTimestamp();
            if (now >= deadline) {
                std.log.err("shutdown watchdog: app teardown exceeded {d}ms; forcing exit", .{timeout_ns / std.time.ns_per_ms});
                std.process.exit(0);
            }
            io.waitTimeout(&self.done_condition, &self.mutex, @intCast(deadline - now)) catch {};
        }
    }
};

fn cleanupCb(user_data: ?*anyopaque) callconv(.c) void {
    app_profile.deinit();
    g_clay_surface.deinit();
    g_sidebar_clay.deinit();
    for (g_clay_overlays.items) |surface| {
        surface.deinit();
        std.heap.page_allocator.destroy(surface);
    }
    g_clay_overlays.deinit(std.heap.page_allocator);
    g_grid_debug.deinit();
    for (&g_native_bars) |*surface| surface.deinit();
    g_native_debug.deinit();
    if (appFromUserData(user_data)) |app| g_background_image.deinit(app.allocator);
    g_post_chain.deinit();
    g_widget_blur.deinit();
    std.log.info("sokol cleanup callback frame_count={d}", .{g_frame_index});
    if (builtin.os.tag == .windows) {
        // Sokol stops pumping messages before cleanup but destroys the window
        // after it. Hide it so slow teardown cannot show a white
        // "Not Responding" window.
        if (c.sapp_win32_get_hwnd()) |hwnd_raw| {
            if (appFromUserData(user_data)) |app| {
                if (app.config.restore_window_placement) window_placement.save(@ptrCast(@constCast(hwnd_raw)));
            }
            _ = win32.ShowWindow(@ptrCast(@constCast(hwnd_raw)), win32.SW_HIDE);
        }
    }
    if (appFromUserData(user_data)) |app| {
        std.log.info("sokol cleanup: deinit via callback context", .{});
        var watchdog: ShutdownWatchdog = .{};
        watchdog.start();
        defer watchdog.finish();
        app.deinit();
    }
    if (builtin.os.tag == .windows) {
        if (g_subclassed_hwnd) |hwnd| {
            if (g_prev_wnd_proc != 0) _ = win32.SetWindowLongPtrW(hwnd, win32.GWLP_WNDPROC, g_prev_wnd_proc);
        }
        g_prev_wnd_proc = 0;
        g_subclassed_hwnd = null;
        // Restore default timer resolution.
        _ = win32.timeEndPeriod(1);
    }
    if (g_ft_renderer) |*renderer| {
        renderer.deinit();
        g_ft_renderer = null;
    }
    if (g_rect_pip.id != 0) {
        c.sgl_destroy_pipeline(g_rect_pip);
        g_rect_pip = .{ .id = 0 };
    }
    if (g_background_overlay_pip.id != 0) {
        c.sgl_destroy_pipeline(g_background_overlay_pip);
        g_background_overlay_pip = .{ .id = 0 };
    }
    if (g_widget_scene_pip.id != 0) {
        c.sgl_destroy_pipeline(g_widget_scene_pip);
        g_widget_scene_pip = .{ .id = 0 };
    }
    c.sgl_shutdown();
    c.sg_shutdown();
}

fn eventCb(ev: [*c]const c.sapp_event, user_data: ?*anyopaque) callconv(.c) void {
    const app = appFromUserData(user_data) orelse return;
    const event = ev.*;

    switch (event.type) {
        c.SAPP_EVENTTYPE_MOUSE_DOWN => cancelPillSelection(app),
        c.SAPP_EVENTTYPE_UNFOCUSED, c.SAPP_EVENTTYPE_ICONIFIED => {
            cancelPillSelection(app);
            setFloatingPillHover(app, null);
            g_pill_keys = .empty;
        },
        else => {},
    }
    if (layoutDragEvent(app, event)) return;
    if (g_floating_drag) |*drag| {
        switch (event.type) {
            c.SAPP_EVENTTYPE_MOUSE_MOVE => {
                g_mouse_x = event.mouse_x;
                g_mouse_y = event.mouse_y;
                if (drag.shouldMove(event.mouse_x, event.mouse_y, @max(1, c.sapp_dpi_scale()))) {
                    drag.moved = true;
                    updateFloatingDrag(app, drag.*, event.mouse_x, event.mouse_y);
                    setMouseCursor(drag.grip.cursor());
                }
                c.sapp_consume_event();
                return;
            },
            c.SAPP_EVENTTYPE_MOUSE_UP => if (event.mouse_button == c.SAPP_MOUSEBUTTON_LEFT) {
                g_mouse_x = event.mouse_x;
                g_mouse_y = event.mouse_y;
                if (drag.shouldMove(event.mouse_x, event.mouse_y, @max(1, c.sapp_dpi_scale()))) {
                    updateFloatingDrag(app, drag.*, event.mouse_x, event.mouse_y);
                } else if (floatingPillAt(app, event.mouse_x, event.mouse_y)) |pill| {
                    if (pill.pane.id == drag.pane_id) mux_ops.setFloatingMinimizedById(app, pill.pane.id, false);
                }
                stopFloatingDrag();
                setMouseCursor(c.SAPP_MOUSECURSOR_ARROW);
                c.sapp_consume_event();
                return;
            },
            c.SAPP_EVENTTYPE_UNFOCUSED, c.SAPP_EVENTTYPE_ICONIFIED => stopFloatingDrag(),
            else => {},
        }
    }
    if (event.type != c.SAPP_EVENTTYPE_CHAR and event.type != c.SAPP_EVENTTYPE_MOUSE_MOVE) flushPendingTextKey(app, event.frame_count);
    if (event.mouse_button == c.SAPP_MOUSEBUTTON_LEFT and
        (event.type == c.SAPP_EVENTTYPE_MOUSE_DOWN or event.type == c.SAPP_EVENTTYPE_MOUSE_UP))
    {
        flushPendingMouseMove(app);
        g_mouse_x = event.mouse_x;
        g_mouse_y = event.mouse_y;
        if (event.type == c.SAPP_EVENTTYPE_MOUSE_DOWN) {
            g_mouse_over_window = true;
            if (g_button_press.target != null) {
                g_button_press.target = null;
                app.requestRedraw();
            }
        } else if (g_button_press.target != null) {
            g_button_press.held = false;
            _ = g_button_press.expire(io.nanoTimestamp());
            app.requestRedraw();
        }
    }
    const nc_max_leave = builtin.os.tag == .windows and event.type == c.SAPP_EVENTTYPE_MOUSE_LEAVE and g_nc_hover_max;
    if (!nc_max_leave and (event.type == c.SAPP_EVENTTYPE_UNFOCUSED or event.type == c.SAPP_EVENTTYPE_ICONIFIED or event.type == c.SAPP_EVENTTYPE_MOUSE_LEAVE)) {
        if (g_pane_control_press) |*press| press.canceled = true;
        if (g_button_press.target != null) {
            g_button_press.target = null;
            app.requestRedraw();
        }
    }
    if (event.type == c.SAPP_EVENTTYPE_UNFOCUSED or event.type == c.SAPP_EVENTTYPE_ICONIFIED) {
        g_nc_hover_max = false;
        g_nc_max_pressed = false;
        g_nc_tracking = false;
        g_pane_controls_shift = false;
        g_pane_controls_hidden = null;
        if (g_menu_gesture.held != 0 or g_app_right_pane != null) g_pending_mouse_move = null;
        clearMenuGestures();
        app.emitLuaBuiltInEvent("overlay:invalidate_menu", .none);
    }
    if (event.mouse_button == c.SAPP_MOUSEBUTTON_LEFT and event.type == c.SAPP_EVENTTYPE_MOUSE_UP and g_pane_control_press != null) {
        expirePaneControlPress(app, io.nanoTimestamp());
        const press = g_pane_control_press.?;
        g_pane_control_press = null;
        g_pane_controls_shift = ghosttyMods(event.modifiers) & ghostty.Mods.shift != 0;
        updatePaneControlHover(app);
        const lua_generation = if (app.lua) |runtime| runtime.generation else null;
        if (!press.canceled and press.layout_generation == app.currentLayoutGeneration() and
            press.revision == app.config.pane_controls.revision and press.lua_generation == lua_generation)
        {
            if (g_pane_control_hover) |hover| {
                if (std.meta.eql(hover.target, @as(?PaneControlTarget, press.target))) {
                    const target = press.target;
                    switch (app.config.pane_controls.items()[target.button].action) {
                        .builtin => |builtin_action| _ = pane_actions.enqueue(app, target.pane, builtin_action, target.value, null),
                        .callback => |index| if (app.lua) |*runtime| runtime.clickPaneControl(index, target.pane),
                    }
                }
            }
        }
        app.requestRedraw();
        c.sapp_consume_event();
        return;
    }
    if ((g_lua_pane_button != null or g_menu_gesture.held != 0 or g_app_right_pane != null) and event.type == c.SAPP_EVENTTYPE_MOUSE_UP) flushPendingMouseMove(app);
    if (event.type == c.SAPP_EVENTTYPE_MOUSE_UP and finishMenuGesture(app, event)) {
        c.sapp_consume_event();
        return;
    }
    if (event.type == c.SAPP_EVENTTYPE_MOUSE_DOWN) {
        const mask = menuButtonMask(event.mouse_button);
        if (mask == c.SAPP_MODIFIER_LMB) g_pane_control_press = null;
        g_menu_gesture.newPress(mask);
        if (mask == c.SAPP_MODIFIER_RMB) g_app_right_pane = null;
    }
    if (takeLuaPaneRelease(event)) {
        g_mouse_x = event.mouse_x;
        g_mouse_y = event.mouse_y;
        updateLuaPaneHover(app);
        c.sapp_consume_event();
        return;
    }

    if (inspectorResizeEvent(app, event)) return;
    if (gridDebugEvent(app, event)) return;
    if (surfaceInspectorEvent(app, event)) return;
    if (claySurfaceEvent(app, event)) return;

    if (event.type == c.SAPP_EVENTTYPE_MOUSE_MOVE) {
        g_pending_mouse_move = event;
        return;
    }
    flushPendingMouseMove(app);

    if (event.type == c.SAPP_EVENTTYPE_MOUSE_ENTER) {
        g_mouse_over_window = true;
        return;
    }
    if (event.type == c.SAPP_EVENTTYPE_MOUSE_LEAVE) {
        if (builtin.os.tag == .windows and g_nc_hover_max) return;
        g_mouse_over_window = false;
        setFloatingPillHover(app, null);
        updatePaneControlHover(app);
        if (g_overlay_surface_count != 0) app.requestRedraw();
        if (menuSurfaces(app) != null) app.emitLuaBuiltInEvent("overlay:leave", .none);
        setPaneDragHover(app, null);
        setDockHeaderHover(app, null);
        app.emitLuaBuiltInEvent("topbar:leave", .none);
        g_terminal_pointer_mods = null;
        updateLuaPaneHover(app);
        setMouseCursorHidden(false);
        updateSidebarHover(app, 0, 0, 0, true);
        return;
    }

    if (event.type == c.SAPP_EVENTTYPE_FILES_DROPPED) {
        handleFilesDropped(app, event);
        return;
    }

    if (event.type == c.SAPP_EVENTTYPE_QUIT_REQUESTED) {
        std.log.info("sokol quit requested", .{});
    }
    if (event.type == c.SAPP_EVENTTYPE_UNFOCUSED) {
        app.emitLuaBuiltInEvent("topbar:leave", .none);
    }

    if (builtin.os.tag == .windows) {
        switch (event.type) {
            c.SAPP_EVENTTYPE_KEY_DOWN => handleKeyDown(app, event),
            c.SAPP_EVENTTYPE_KEY_UP => handleKeyUp(app, event),
            c.SAPP_EVENTTYPE_CHAR => handleChar(app, event),
            c.SAPP_EVENTTYPE_MOUSE_DOWN => handleMouseButton(app, event, .press),
            c.SAPP_EVENTTYPE_MOUSE_UP => handleMouseButton(app, event, .release),
            c.SAPP_EVENTTYPE_MOUSE_MOVE => handleMouseMove(app, event),
            c.SAPP_EVENTTYPE_MOUSE_SCROLL => handleScroll(app, event),
            c.SAPP_EVENTTYPE_RESIZED => handleResize(app, event),
            c.SAPP_EVENTTYPE_ICONIFIED => {
                // Focus is lost: trust the OS modifier report again on
                // restore (any pending key-ups went to another window).
                g_released_mods = 0;
                g_shift_left_down = false;
                g_shift_right_down = false;
                g_right_alt_down = false;
                cancelOverlayScrollbarDrag();
                @atomicStore(bool, &g_window_iconified, true, .release);
                app.invalidateUiSemanticFrame();
            },
            c.SAPP_EVENTTYPE_RESTORED => {
                g_right_alt_down = win32.rightAltDown();
                @atomicStore(bool, &g_window_iconified, false, .release);
                @atomicStore(bool, &g_restore_pending, true, .release);
                g_ignore_resize_frames = 2;
            },
            c.SAPP_EVENTTYPE_FOCUSED => {
                g_right_alt_down = win32.rightAltDown();
                setMouseCursorHidden(false);
                _ = app.enqueueMouse(.{ .focus = true });
            },
            c.SAPP_EVENTTYPE_UNFOCUSED => {
                // Focus is lost: trust the OS modifier report again on
                // refocus (any pending key-ups went to another window).
                g_released_mods = 0;
                g_shift_left_down = false;
                g_shift_right_down = false;
                g_right_alt_down = false;
                cancelOverlayScrollbarDrag();
                setMouseCursorHidden(false);
                _ = app.enqueueMouse(.{ .focus = false });
            },
            c.SAPP_EVENTTYPE_QUIT_REQUESTED => app.pending_quit = true,
            else => {},
        }
        return;
    }

    switch (event.type) {
        c.SAPP_EVENTTYPE_KEY_DOWN => handleKeyDown(app, event),
        c.SAPP_EVENTTYPE_KEY_UP => handleKeyUp(app, event),
        c.SAPP_EVENTTYPE_CHAR => handleChar(app, event),
        c.SAPP_EVENTTYPE_MOUSE_DOWN => handleMouseButton(app, event, .press),
        c.SAPP_EVENTTYPE_MOUSE_UP => handleMouseButton(app, event, .release),
        c.SAPP_EVENTTYPE_MOUSE_MOVE => handleMouseMove(app, event),
        c.SAPP_EVENTTYPE_MOUSE_SCROLL => handleScroll(app, event),
        c.SAPP_EVENTTYPE_RESIZED => handleResize(app, event),
        c.SAPP_EVENTTYPE_ICONIFIED => {
            // Focus is lost: trust the OS modifier report again on
            // restore (any pending key-ups went to another window).
            g_released_mods = 0;
            g_shift_left_down = false;
            g_shift_right_down = false;
            g_right_alt_down = false;
            cancelOverlayScrollbarDrag();
            @atomicStore(bool, &g_window_iconified, true, .release);
            app.invalidateUiSemanticFrame();
        },
        c.SAPP_EVENTTYPE_RESTORED => {
            @atomicStore(bool, &g_window_iconified, false, .release);
            @atomicStore(bool, &g_restore_pending, true, .release);
            g_ignore_resize_frames = 2;
        },
        c.SAPP_EVENTTYPE_FOCUSED => {
            setMouseCursorHidden(false);
            _ = app.enqueueMouse(.{ .focus = true });
        },
        c.SAPP_EVENTTYPE_UNFOCUSED => {
            // Focus is lost: trust the OS modifier report again on
            // refocus (any pending key-ups went to another window).
            g_released_mods = 0;
            g_shift_left_down = false;
            g_shift_right_down = false;
            g_right_alt_down = false;
            cancelOverlayScrollbarDrag();
            setMouseCursorHidden(false);
            _ = app.enqueueMouse(.{ .focus = false });
        },
        c.SAPP_EVENTTYPE_QUIT_REQUESTED => app.pending_quit = true,
        else => {},
    }
}

fn handleFilesDropped(app: *App, event: c.sapp_event) void {
    var paths: [input.MAX_DROPPED_FILES][]const u8 = undefined;
    const count: usize = @intCast(c.sapp_get_num_dropped_files());
    for (0..count) |index| {
        paths[index] = std.mem.span(c.sapp_get_dropped_file_path(@intCast(index)));
    }

    const encoded = input.encodeDroppedFiles(app.allocator, paths[0..count]) catch |err| {
        std.log.err("encode dropped files failed: {s}", .{@errorName(err)});
        return;
    };
    if (encoded.len == 0) {
        app.allocator.free(encoded);
        return;
    }
    _ = app.enqueueFileDrop(encoded, event.mouse_x, event.mouse_y);
}

pub fn flushPendingMouseMove(app: *App) void {
    const event = g_pending_mouse_move orelse return;
    g_pending_mouse_move = null;
    handleMouseMove(app, event);
}

fn handleKeyDown(app: *App, event: c.sapp_event) void {
    app.keyboard_navigation = true;
    const key = mapKey(event.key_code);
    const modifier = modifierBitForKey(key);
    if (modifier == 0 and !g_selection_pointer_active and app.config.hide_mouse_cursor_when_typing and g_mouse_over_window) {
        setMouseCursorHidden(true);
        updatePaneControlHover(app);
    }
    if (key == .alt_right) g_right_alt_down = true;
    // Physical key-down: this modifier is genuinely held, clear any stale
    // "released" flag so its OS bit is trusted again.
    g_released_mods &= ~modifier;
    const mods = ghosttyMods(event.modifiers);
    const is_altgr = key != .alt_right and text_helpers.isAltGrMods(mods, g_right_alt_down);

    setPhysicalShiftState(key, true);
    if (modifier != 0 and g_terminal_pointer_mods != null) {
        g_terminal_pointer_mods = mods | modifier;
        updateTerminalPointerCursor(app);
    }
    if ((key == .shift_left or key == .shift_right) and g_mouse_over_window) {
        g_pane_controls_shift = true;
        if (g_pane_control_hover != null and g_pane_control_hover.?.target != null) setTextSelectionCursor(.arrow);
        updatePaneControlHover(app);
        _ = updateBarHover(app, g_mouse_x, g_mouse_y, c.sapp_widthf(), event.modifiers);
    }

    // Windows closes the window on Alt+F4; the pane must not also get F4.
    if (builtin.os.tag == .windows and isWindowCloseChord(key, mods)) return;

    if (pillKeyDown(app, event, key)) {
        c.sapp_consume_event();
        return;
    }

    if (quick_select.inputActive(app)) {
        if (key == .escape) {
            enqueueQuickSelectInput(app, .cancel);
        } else if (key == .backspace) {
            enqueueQuickSelectInput(app, .backspace);
        }
        c.sapp_consume_event();
        return;
    }

    if (copy_mode.copyModeActive(app) and !is_altgr and key == .v and (mods & ghostty.Mods.ctrl) != 0) {
        _ = app.enqueueMouse(.{ .copy_mode_begin_selection = true });
        g_swallow_char_pending = 1;
        g_swallow_char_until_frame = event.frame_count;
        c.sapp_consume_event();
        return;
    }

    const key_down: PendingKeyDown = .{
        .key = key,
        .key_code = event.key_code,
        .mods = mods,
        .is_altgr = is_altgr,
        .repeat = event.key_repeat,
    };
    g_char_claimed = false;
    if (key_down.typesText()) {
        // Lua needs the layout's text, which only the following CHAR carries.
        g_pending_text_key = key_down;
        c.sapp_consume_event();
        return;
    }
    if (finishKeyDown(app, key_down, null, event.frame_count)) {
        g_char_claimed = true;
        c.sapp_consume_event();
    }
}

/// Set when Lua consumed the last key-down, so a CHAR it produces (e.g. a
/// numpad digit) is not offered to Lua a second time as text.
var g_char_claimed = false;

/// Text without a known key: injected input (WinCompose and other compose
/// tools send VK_PACKET, which has no key code) or numpad digits. Lua text
/// inputs get it first; returns true when consumed.
fn dispatchOrphanText(app: *App, text: []const u8) bool {
    return app.fireOnKey(@tagName(ghostty.Key.unidentified), 0, text);
}

/// A key-down whose dispatch may wait for its CHAR event.
pub const PendingKeyDown = struct {
    key: ghostty.Key,
    key_code: c.sapp_keycode,
    mods: u32,
    is_altgr: bool,
    repeat: bool,

    /// Plain, Shift or AltGr layout keys: their text depends on the keyboard
    /// layout, while key names are US physical positions.
    pub fn typesText(self: PendingKeyDown) bool {
        const can_have_paired_char = (self.mods & (ghostty.Mods.ctrl | ghostty.Mods.alt | ghostty.Mods.super)) == 0 or self.is_altgr;
        return can_have_paired_char and text_helpers.isLayoutTextKey(self.key);
    }
};

/// Sokol emits a key's CHAR right after its KEY_DOWN, so any other event
/// means none is coming (for example a dead key).
var g_pending_text_key: ?PendingKeyDown = null;

fn flushPendingTextKey(app: *App, frame_count: u64) void {
    const pending = g_pending_text_key orelse return;
    g_pending_text_key = null;
    _ = finishKeyDown(app, pending, "", frame_count);
}

/// `text` is the layout text the key typed ("" for none), or null when the key
/// has none to wait for. Returns true when the key was consumed.
fn finishKeyDown(app: *App, k: PendingKeyDown, text: ?[]const u8, frame_count: u64) bool {
    // Let Lua/modal handlers consume keys before built-in shortcuts like paste.
    // fireOnKey calls LuaJIT (not the ghostty DLL) so it is safe on the
    // event thread.  If Lua consumes the key we stop here — no DLL call needed.
    if (k.key != .unidentified and app.fireOnKey(@tagName(k.key), k.mods, text)) return true;

    if (shouldPasteOnKeyDown(k.key_code, k.mods)) {
        _ = app.enqueueMouse(.paste_clipboard);
        return false;
    }

    if (k.key != .unidentified and !k.is_altgr and handleClipboardShortcut(app, k.key, k.mods)) return true;

    if (k.key != .unidentified) {
        if (handleScrollbackKey(app, k.key, k.mods)) {
            g_swallow_char_pending = 1;
            g_swallow_char_until_frame = frame_count;
            return true;
        }
    }

    // Defer the actual DLL call (encodeKey) to the frame thread via the queue.
    // This prevents a data race with syncKeyEncoder / syncMouseEncoder which
    // run on the frame thread inside tickPanes / resizeAllPanes.
    if (k.key != .unidentified) _ = app.enqueueKey(k.key, k.mods, if (k.repeat) .repeat else .press, k.is_altgr);
    return false;
}

fn handleKeyUp(app: *App, event: c.sapp_event) void {
    const key = mapKey(event.key_code);
    // Compute mods before recording the release so the modifier's own
    // release event still carries its bit (encoders expect the mod flag on
    // the key-up that releases it).
    const mods = ghosttyMods(event.modifiers);
    const is_altgr = key != .alt_right and text_helpers.isAltGrMods(mods, g_right_alt_down);
    if (key == .alt_right) g_right_alt_down = false;
    setPhysicalShiftState(key, false);
    g_released_mods |= modifierBitForKey(key);
    if (modifierBitForKey(key) != 0 and g_terminal_pointer_mods != null) {
        g_terminal_pointer_mods = ghosttyMods(event.modifiers);
        updateTerminalPointerCursor(app);
    }
    if ((key == .shift_left or key == .shift_right) and g_mouse_over_window) {
        g_pane_controls_shift = physicalShiftHeld() or ghosttyMods(event.modifiers) & ghostty.Mods.shift != 0;
        updatePaneControlHover(app);
        if (g_pane_control_hover != null and g_pane_control_hover.?.target != null) setTextSelectionCursor(.hand);
        var modifiers = event.modifiers;
        if (physicalShiftHeld()) {
            modifiers |= c.SAPP_MODIFIER_SHIFT;
        } else {
            modifiers &= ~@as(u32, c.SAPP_MODIFIER_SHIFT);
        }
        _ = updateBarHover(app, g_mouse_x, g_mouse_y, c.sapp_widthf(), modifiers);
    }
    if (quick_select.inputActive(app)) {
        c.sapp_consume_event();
        return;
    }
    const index = event.key_code;
    if (index < g_pill_keys.capacity() and g_pill_keys.isSet(index)) {
        g_pill_keys.unset(index);
        c.sapp_consume_event();
        return;
    }
    if (key != .unidentified) _ = app.enqueueKey(key, mods, .release, is_altgr);
}

fn handleChar(app: *App, event: c.sapp_event) void {
    if (!g_selection_pointer_active and app.config.hide_mouse_cursor_when_typing and g_mouse_over_window) setMouseCursorHidden(true);
    const char_claimed = g_char_claimed;
    g_char_claimed = false;
    const had_key = g_pending_text_key != null;
    if (g_pending_text_key) |pending| {
        g_pending_text_key = null;
        var text_buf: [5]u8 = @splat(0);
        const char_mods = altGrAdjustedMods(ghosttyMods(event.modifiers));
        const typed = if (text_helpers.shouldForwardChar(char_mods, event.char_code, g_right_alt_down))
            encodeCodepoint(event.char_code, &text_buf) orelse ""
        else
            "";
        if (finishKeyDown(app, pending, typed, event.frame_count)) {
            c.sapp_consume_event();
            return;
        }
        // Declined keys were queued for the terminal; their CHAR follows as usual.
    }
    if (g_swallow_char_pending > 0) {
        if (event.frame_count <= g_swallow_char_until_frame) {
            g_swallow_char_pending -= 1;
            c.sapp_consume_event();
            return;
        }
        g_swallow_char_pending = 0;
    }

    var utf8_buf: [5]u8 = @splat(0);
    const utf8 = encodeCodepoint(event.char_code, &utf8_buf) orelse return;
    if (quick_select.inputActive(app)) {
        if (utf8.len == 1) enqueueQuickSelectInput(app, .{ .character = utf8[0] });
        c.sapp_consume_event();
        return;
    }
    const mods = altGrAdjustedMods(ghosttyMods(event.modifiers));
    if (copy_mode.copyModeActive(app) and (mods & ghostty.Mods.ctrl) != 0 and utf8.len == 1 and utf8[0] == 0x16) {
        _ = app.enqueueMouse(.{ .copy_mode_begin_selection = true });
        c.sapp_consume_event();
        return;
    }
    if (!text_helpers.shouldForwardChar(mods, event.char_code, g_right_alt_down)) {
        c.sapp_consume_event();
        return;
    }
    if (!had_key and !char_claimed and dispatchOrphanText(app, utf8)) {
        c.sapp_consume_event();
        return;
    }
    // Defer sendText to the frame thread — avoids racing with DLL calls in tick().
    _ = app.enqueueChar(utf8);
    c.sapp_consume_event();
}

pub var g_menu_gesture: MenuGesture = .{};
pub var g_app_right_pane: ?usize = null;

pub fn queueDividerRatio(app: *App, node: *SplitNode, x: f32, y: f32, commit: bool) void {
    const cursor, const start, const span, const cell_px = switch (g_drag_direction) {
        .vertical => .{ x, g_drag_bounds.x, g_drag_bounds.width, app.cell_width_px },
        .horizontal => .{ y, g_drag_bounds.y, g_drag_bounds.height, app.cell_height_px },
    };
    const cell = @max(1, cell_px);
    const total = (span -| 1) / cell;
    if (total <= 1) return;
    const seam = cursor - g_drag_grab_offset - @as(f32, @floatFromInt(start)) - 0.5;
    const first = std.math.clamp(@round(seam / @as(f32, @floatFromInt(cell))), 1, @as(f32, @floatFromInt(total - 1)));
    _ = app.enqueueMouse(.{ .divider_ratio = .{ .node = node, .ratio = first / @as(f32, @floatFromInt(total)), .commit = commit } });
}

fn handleResize(app: *App, event: c.sapp_event) void {
    if (@atomicLoad(bool, &g_window_iconified, .acquire)) {
        std.log.info("handleResize: ignored while iconified fb={d}x{d}", .{ event.framebuffer_width, event.framebuffer_height });
        return;
    }
    if (g_ignore_resize_frames > 0 and (event.framebuffer_width < 256 or event.framebuffer_height < 128)) {
        std.log.info("handleResize: ignored transient fb={d}x{d} ignore_frames={d}", .{ event.framebuffer_width, event.framebuffer_height, g_ignore_resize_frames });
        return;
    }
    var fb_width = event.framebuffer_width;
    var fb_height = event.framebuffer_height;

    if (builtin.os.tag == .windows) {
        const hwnd_raw = c.sapp_win32_get_hwnd() orelse return;
        const hwnd: win32.HWND = @ptrCast(@constCast(hwnd_raw));
        if (win32.IsIconic(hwnd) != 0) return;

        if (fb_width <= 0 or fb_height <= 0 or fb_width < 64 or fb_height < 64) {
            var client_rect: win32.RECT = undefined;
            if (win32.GetClientRect(hwnd, &client_rect) != 0) {
                const client_w = client_rect.right - client_rect.left;
                const client_h = client_rect.bottom - client_rect.top;
                if (client_w > 0 and client_h > 0) {
                    fb_width = client_w;
                    fb_height = client_h;
                }
            }
        }
    }

    if (fb_width <= 0 or fb_height <= 0) return;
    app.setWindowMaximized(c.hollow_is_window_maximized());
    const pixel_size = windowSizeToPixels(@floatFromInt(fb_width), @floatFromInt(fb_height));
    app.requestResize(pixel_size.width, pixel_size.height);
}

pub fn mapKey(key_code: c.sapp_keycode) ghostty.Key {
    return switch (key_code) {
        c.SAPP_KEYCODE_A => .a,
        c.SAPP_KEYCODE_B => .b,
        c.SAPP_KEYCODE_C => .c,
        c.SAPP_KEYCODE_D => .d,
        c.SAPP_KEYCODE_E => .e,
        c.SAPP_KEYCODE_F => .f,
        c.SAPP_KEYCODE_G => .g,
        c.SAPP_KEYCODE_H => .h,
        c.SAPP_KEYCODE_I => .i,
        c.SAPP_KEYCODE_J => .j,
        c.SAPP_KEYCODE_K => .k,
        c.SAPP_KEYCODE_L => .l,
        c.SAPP_KEYCODE_M => .m,
        c.SAPP_KEYCODE_N => .n,
        c.SAPP_KEYCODE_O => .o,
        c.SAPP_KEYCODE_P => .p,
        c.SAPP_KEYCODE_Q => .q,
        c.SAPP_KEYCODE_R => .r,
        c.SAPP_KEYCODE_S => .s,
        c.SAPP_KEYCODE_T => .t,
        c.SAPP_KEYCODE_U => .u,
        c.SAPP_KEYCODE_V => .v,
        c.SAPP_KEYCODE_W => .w,
        c.SAPP_KEYCODE_X => .x,
        c.SAPP_KEYCODE_Y => .y,
        c.SAPP_KEYCODE_Z => .z,
        c.SAPP_KEYCODE_0 => .digit_0,
        c.SAPP_KEYCODE_1 => .digit_1,
        c.SAPP_KEYCODE_2 => .digit_2,
        c.SAPP_KEYCODE_3 => .digit_3,
        c.SAPP_KEYCODE_4 => .digit_4,
        c.SAPP_KEYCODE_5 => .digit_5,
        c.SAPP_KEYCODE_6 => .digit_6,
        c.SAPP_KEYCODE_7 => .digit_7,
        c.SAPP_KEYCODE_8 => .digit_8,
        c.SAPP_KEYCODE_9 => .digit_9,
        c.SAPP_KEYCODE_ENTER => .enter,
        c.SAPP_KEYCODE_KP_ENTER => .numpad_enter,
        c.SAPP_KEYCODE_TAB => .tab,
        c.SAPP_KEYCODE_BACKSPACE => .backspace,
        c.SAPP_KEYCODE_DELETE => .delete,
        c.SAPP_KEYCODE_INSERT => .insert,
        c.SAPP_KEYCODE_RIGHT => .arrow_right,
        c.SAPP_KEYCODE_LEFT => .arrow_left,
        c.SAPP_KEYCODE_DOWN => .arrow_down,
        c.SAPP_KEYCODE_UP => .arrow_up,
        c.SAPP_KEYCODE_PAGE_UP => .page_up,
        c.SAPP_KEYCODE_PAGE_DOWN => .page_down,
        c.SAPP_KEYCODE_HOME => .home,
        c.SAPP_KEYCODE_END => .end,
        c.SAPP_KEYCODE_SPACE => .space,
        c.SAPP_KEYCODE_MINUS => .minus,
        c.SAPP_KEYCODE_EQUAL => .equal,
        c.SAPP_KEYCODE_LEFT_BRACKET => .bracket_left,
        c.SAPP_KEYCODE_RIGHT_BRACKET => .bracket_right,
        c.SAPP_KEYCODE_BACKSLASH => .backslash,
        c.SAPP_KEYCODE_SEMICOLON => .semicolon,
        c.SAPP_KEYCODE_APOSTROPHE => .quote,
        c.SAPP_KEYCODE_GRAVE_ACCENT => .backquote,
        c.SAPP_KEYCODE_COMMA => .comma,
        c.SAPP_KEYCODE_PERIOD => .period,
        c.SAPP_KEYCODE_SLASH => .slash,
        // The ISO key between left Shift and Z: WORLD_2 on Windows, WORLD_1 elsewhere.
        c.SAPP_KEYCODE_WORLD_1, c.SAPP_KEYCODE_WORLD_2 => .intl_backslash,
        c.SAPP_KEYCODE_ESCAPE => .escape,
        c.SAPP_KEYCODE_LEFT_SHIFT => .shift_left,
        c.SAPP_KEYCODE_RIGHT_SHIFT => .shift_right,
        c.SAPP_KEYCODE_LEFT_CONTROL => .control_left,
        c.SAPP_KEYCODE_RIGHT_CONTROL => .control_right,
        c.SAPP_KEYCODE_LEFT_ALT => .alt_left,
        c.SAPP_KEYCODE_RIGHT_ALT => .alt_right,
        c.SAPP_KEYCODE_LEFT_SUPER => .meta_left,
        c.SAPP_KEYCODE_RIGHT_SUPER => .meta_right,
        c.SAPP_KEYCODE_F1 => .f1,
        c.SAPP_KEYCODE_F2 => .f2,
        c.SAPP_KEYCODE_F3 => .f3,
        c.SAPP_KEYCODE_F4 => .f4,
        c.SAPP_KEYCODE_F5 => .f5,
        c.SAPP_KEYCODE_F6 => .f6,
        c.SAPP_KEYCODE_F7 => .f7,
        c.SAPP_KEYCODE_F8 => .f8,
        c.SAPP_KEYCODE_F9 => .f9,
        c.SAPP_KEYCODE_F10 => .f10,
        c.SAPP_KEYCODE_F11 => .f11,
        c.SAPP_KEYCODE_F12 => .f12,
        else => .unidentified,
    };
}

fn setPhysicalShiftState(key: ghostty.Key, down: bool) void {
    switch (key) {
        .shift_left => g_shift_left_down = down,
        .shift_right => g_shift_right_down = down,
        else => {},
    }
}

fn physicalShiftHeld() bool {
    return g_shift_left_down or g_shift_right_down;
}

fn modifierBitForKey(key: ghostty.Key) u32 {
    return switch (key) {
        .shift_left, .shift_right => ghostty.Mods.shift,
        .control_left, .control_right => ghostty.Mods.ctrl,
        .alt_left, .alt_right => ghostty.Mods.alt,
        .meta_left, .meta_right => ghostty.Mods.super,
        else => 0,
    };
}

pub fn isWindowCloseChord(key: ghostty.Key, mods: u32) bool {
    return key == .f4 and (mods & ghostty.Mods.alt) != 0 and (mods & (ghostty.Mods.ctrl | ghostty.Mods.super)) == 0;
}

/// Strips the synthetic Ctrl+Alt bits that Windows reports while AltGr is
/// held (and the Alt bit some X11 layouts put on ISO_Level3_Shift), so
/// AltGr-produced characters are delivered as plain text.  Only applies
/// when the physical right-hand Alt key is down; real Ctrl/Alt chords with
/// the left-hand keys are untouched.
pub fn altGrAdjustedModsFor(mods: u32, alt_right_down: bool) u32 {
    if (!alt_right_down) return mods;
    if ((mods & (ghostty.Mods.ctrl | ghostty.Mods.alt)) == 0) return mods;
    return mods & ~@as(u32, ghostty.Mods.ctrl | ghostty.Mods.alt);
}

fn altGrAdjustedMods(mods: u32) u32 {
    return altGrAdjustedModsFor(mods, g_right_alt_down);
}

pub fn ghosttyMods(modifiers: u32) u32 {
    var mods: u32 = ghostty.Mods.none;
    if ((modifiers & c.SAPP_MODIFIER_SHIFT) != 0) mods |= ghostty.Mods.shift;
    if ((modifiers & c.SAPP_MODIFIER_CTRL) != 0) mods |= ghostty.Mods.ctrl;
    if ((modifiers & c.SAPP_MODIFIER_ALT) != 0) mods |= ghostty.Mods.alt;
    if ((modifiers & c.SAPP_MODIFIER_SUPER) != 0) mods |= ghostty.Mods.super;
    // Suppress bits the OS still reports but which we saw physically
    // released (stale modifiers after focus loss or modal loops). Bits we
    // never saw released are trusted, so modifiers held before focus work.
    return mods & ~g_released_mods;
}

fn handleClipboardShortcut(app: *App, key: ghostty.Key, mods: u32) bool {
    const primary = if (builtin.os.tag == .macos) ghostty.Mods.super else ghostty.Mods.ctrl;
    if ((mods & primary) == 0) return false;
    if ((mods & (if (builtin.os.tag == .macos) ghostty.Mods.ctrl else ghostty.Mods.super)) != 0) return false;

    switch (key) {
        .c => {
            if (selection_mod.hasSelection(app)) {
                _ = app.enqueueMouse(.copy_selection);
                return true;
            }
        },
        else => {},
    }
    return false;
}

fn handleScrollbackKey(app: *App, key: ghostty.Key, mods: u32) bool {
    switch (key) {
        .page_up => {
            if (mods == (ghostty.Mods.alt | ghostty.Mods.shift)) {
                _ = app.enqueueMouse(.{ .scroll_active_page = -1 });
                return true;
            }
        },
        .page_down => {
            if (mods == (ghostty.Mods.alt | ghostty.Mods.shift)) {
                _ = app.enqueueMouse(.{ .scroll_active_page = 1 });
                return true;
            }
        },
        .home => {
            if (mods == (ghostty.Mods.ctrl | ghostty.Mods.shift)) {
                _ = app.enqueueMouse(.scroll_active_top);
                return true;
            }
        },
        .end => {
            if (mods == (ghostty.Mods.ctrl | ghostty.Mods.shift)) {
                _ = app.enqueueMouse(.scroll_active_bottom);
                return true;
            }
        },
        else => {},
    }
    return false;
}

fn shouldPasteOnKeyDown(key_code: c.sapp_keycode, mods: u32) bool {
    const only_shift = (mods & ghostty.Mods.shift) != 0 and (mods & (ghostty.Mods.ctrl | ghostty.Mods.alt | ghostty.Mods.super)) == ghostty.Mods.shift;
    if (only_shift and key_code == c.SAPP_KEYCODE_INSERT) return true;
    if (only_shift and key_code == c.SAPP_KEYCODE_KP_0) return true;

    const primary = if (builtin.os.tag == .macos) ghostty.Mods.super else ghostty.Mods.ctrl;
    const required = primary | ghostty.Mods.shift;
    if ((mods & required) != required) return false;
    if ((mods & ~(ghostty.Mods.shift | ghostty.Mods.ctrl | ghostty.Mods.alt | ghostty.Mods.super)) != 0) return false;
    if (builtin.os.tag == .macos) {
        if ((mods & (ghostty.Mods.ctrl | ghostty.Mods.alt)) != 0) return false;
    } else {
        if ((mods & (ghostty.Mods.alt | ghostty.Mods.super)) != 0) return false;
    }
    return key_code == c.SAPP_KEYCODE_V;
}

pub var g_current_mouse_cursor: ?c.sapp_mouse_cursor = null;
pub var g_mouse_cursor_hidden = false;
pub var g_mouse_over_window = false;

fn titleCString(text: []const u8) [*:0]const u8 {
    const len = @min(text.len, g_title_buf.len - 1);
    @memset(g_title_buf[0..], 0);
    fastmem.copy(u8, g_title_buf[0..len], text[0..len]);
    g_title_buf[len] = 0;
    return @ptrCast(&g_title_buf);
}

pub fn updateWindowTitle(text: []const u8) void {
    const len = @min(text.len, g_last_window_title.len - 1);
    if (std.mem.eql(u8, g_last_window_title[0..len], text) and g_last_window_title[len] == 0) return;
    @memset(g_last_window_title[0..], 0);
    fastmem.copy(u8, g_last_window_title[0..len], text[0..len]);
    g_last_window_title[len] = 0;
    c.sapp_set_window_title(titleCString(text));
}

fn encodeCodepoint(codepoint: u32, buf: *[5]u8) ?[]const u8 {
    if (codepoint == 0) return null;
    if (codepoint < 0x80) {
        buf[0] = @intCast(codepoint);
        return buf[0..1];
    }
    if (codepoint < 0x800) {
        buf[0] = @intCast(0xC0 | (codepoint >> 6));
        buf[1] = @intCast(0x80 | (codepoint & 0x3F));
        return buf[0..2];
    }
    if (codepoint < 0x10000) {
        buf[0] = @intCast(0xE0 | (codepoint >> 12));
        buf[1] = @intCast(0x80 | ((codepoint >> 6) & 0x3F));
        buf[2] = @intCast(0x80 | (codepoint & 0x3F));
        return buf[0..3];
    }
    buf[0] = @intCast(0xF0 | (codepoint >> 18));
    buf[1] = @intCast(0x80 | ((codepoint >> 12) & 0x3F));
    buf[2] = @intCast(0x80 | ((codepoint >> 6) & 0x3F));
    buf[3] = @intCast(0x80 | (codepoint & 0x3F));
    return buf[0..4];
}

pub fn appFromUserData(user_data: ?*anyopaque) ?*App {
    const ptr = user_data orelse return null;
    return @ptrCast(@alignCast(ptr));
}

/// Read first line from an absolute path (e.g. /proc file) into buf.
/// Returns slice of buf containing the line (without trailing newline).
fn readLineFromFile(path: []const u8, buf: []u8) ![]u8 {
    const file = try std.Io.Dir.openFileAbsolute(io.get(), path, .{});
    defer file.close(io.get());
    var reader = file.reader(io.get(), &.{});
    const n = try reader.interface.readSliceShort(buf);
    if (n == 0) return error.EndOfFile;
    var end = n;
    while (end > 0 and (buf[end - 1] == '\n' or buf[end - 1] == '\r')) {
        end -= 1;
    }
    return buf[0..end];
}

test {
    _ = @import("sokol/tests.zig");
}
