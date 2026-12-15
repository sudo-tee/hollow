const rt = @import("../sokol_runtime.zig");
const pointer_mod = @import("pointer.zig");
const ui_surfaces = @import("ui_surfaces.zig");
const win32_window = @import("win32_window.zig");

const App = rt.App;
const ClaySurface = rt.ClaySurface;
const Config = rt.Config;
const FtRenderer = rt.FtRenderer;
const LayoutLeaf = rt.LayoutLeaf;
const LuaPaneSurface = rt.LuaPaneSurface;
const MAX_CACHED_VISIBLE_PANES = rt.MAX_CACHED_VISIBLE_PANES;
const MAX_LAYOUT_LEAVES = rt.MAX_LAYOUT_LEAVES;
const MAX_PANE_CACHES = rt.MAX_PANE_CACHES;
const Pane = rt.Pane;
const PaneBounds = rt.PaneBounds;
const ROW_MAP_EMPTY = rt.ROW_MAP_EMPTY;
const activeShaderAnimation = rt.activeShaderAnimation;
const appFromUserData = rt.appFromUserData;
const app_profile = rt.app_profile;
const boundsCoveredByFloat = rt.boundsCoveredByFloat;
const builtin = rt.builtin;
const c = rt.c;
const clay = rt.clay;
const cmd_ipc = rt.cmd_ipc;
const copy_mode = rt.copy_mode;
const dead_pane = rt.dead_pane;
const debug_timing = rt.debug_timing;
const evictStalePaneCaches = rt.evictStalePaneCaches;
const flushPendingMouseMove = rt.flushPendingMouseMove;
const frameDeadlineNs = rt.frameDeadlineNs;
const framebufferSize = rt.framebufferSize;
const getOrCreatePaneCacheEntry = rt.getOrCreatePaneCacheEntry;
const ghostty = rt.ghostty;
const invalidateAllPaneCaches = rt.invalidateAllPaneCaches;
const invalidatePaneCacheForPane = rt.invalidatePaneCacheForPane;
const io = rt.io;
const lua_mod = rt.lua_mod;
const mux_ops = rt.mux_ops;
const paneCacheReadyForPresent = rt.paneCacheReadyForPresent;
const paneRenderHelpersReady = rt.paneRenderHelpersReady;
const paneSynchronizedOutputActive = rt.paneSynchronizedOutputActive;
const paneViewportScrollPending = rt.paneViewportScrollPending;
const post_shader = rt.post_shader;
const prunePaneCachesToVisible = rt.prunePaneCachesToVisible;
const quick_select = rt.quick_select;
const readyTerminal = rt.readyTerminal;
const rebuildFtRenderer = rt.rebuildFtRenderer;
const releaseAllPaneCaches = rt.releaseAllPaneCaches;
const scroll = rt.scroll;
const selection = rt.selection;
const selectionRedrawRange = rt.selectionRedrawRange;
const selection_mod = rt.selection_mod;
const session_notice = rt.session_notice;
const shouldUseIdleFrameCap = rt.shouldUseIdleFrameCap;
const sleepForFrameCap = rt.sleepForFrameCap;
const sleepUntilWakeOrDeadline = rt.sleepUntilWakeOrDeadline;
const std = rt.std;
const terminal_render_app = rt.terminal_render_app;
const updateWindowTitle = rt.updateWindowTitle;
const PaneControls = pointer_mod.PaneControls;
const dockColor = pointer_mod.dockColor;
const drawLayoutDrag = pointer_mod.drawLayoutDrag;
const expirePaneControlPress = pointer_mod.expirePaneControlPress;
const layoutDragWorkspace = pointer_mod.layoutDragWorkspace;
const layout_drag = pointer_mod.layout_drag;
const luaPanePointerBlocked = pointer_mod.luaPanePointerBlocked;
const paneControlIcon = pointer_mod.paneControlIcon;
const paneControlValue = pointer_mod.paneControlValue;
const paneControls = pointer_mod.paneControls;
const pane_control_grip_icon = pointer_mod.pane_control_grip_icon;
const renderDockHeader = pointer_mod.renderDockHeader;
const renderDockHeaderTooltip = pointer_mod.renderDockHeaderTooltip;
const renderFloatingPills = pointer_mod.renderFloatingPills;
const renderPaneControlTooltip = pointer_mod.renderPaneControlTooltip;
const renderPaneControls = pointer_mod.renderPaneControls;
const setMouseCursor = pointer_mod.setMouseCursor;
const setMouseCursorHidden = pointer_mod.setMouseCursorHidden;
const setPaneControlHover = pointer_mod.setPaneControlHover;
const updateLayoutDrag = pointer_mod.updateLayoutDrag;
const updateLuaPaneHover = pointer_mod.updateLuaPaneHover;
const updateTerminalPointerCursor = pointer_mod.updateTerminalPointerCursor;
const clay_paint = ui_surfaces.clay_paint;
const countCodepoints = ui_surfaces.countCodepoints;
const drawBorderRect = ui_surfaces.drawBorderRect;
const drawClaySurface = ui_surfaces.drawClaySurface;
const drawDeadPaneFooter = ui_surfaces.drawDeadPaneFooter;
const drawFloatingPaneContent = ui_surfaces.drawFloatingPaneContent;
const drawFloatingShadow = ui_surfaces.drawFloatingShadow;
const drawGridDebug = ui_surfaces.drawGridDebug;
const drawPaneBell = ui_surfaces.drawPaneBell;
const drawRoundedRect = ui_surfaces.drawRoundedRect;
const drawRoundedRectOutline = ui_surfaces.drawRoundedRectOutline;
const drawScrollbar = ui_surfaces.drawScrollbar;
const drawSessionNotice = ui_surfaces.drawSessionNotice;
const drawTakenDockBadge = ui_surfaces.drawTakenDockBadge;
const native_surface = ui_surfaces.native_surface;
const preRasterizeLuaBarWidgets = ui_surfaces.preRasterizeLuaBarWidgets;
const prepareClaySurface = ui_surfaces.prepareClaySurface;
const pressedClayNode = ui_surfaces.pressedClayNode;
const renderLuaWidgets = ui_surfaces.renderLuaWidgets;
const resetBarCache = ui_surfaces.resetBarCache;
const takenGlobalDock = ui_surfaces.takenGlobalDock;
const widgetSceneQuad = ui_surfaces.widgetSceneQuad;
const applyWindowBackdrop = win32_window.applyWindowBackdrop;
const applyWindowChrome = win32_window.applyWindowChrome;
const taskbar_badge = win32_window.taskbar_badge;
const win32 = win32_window.win32;

const LuaPanePrepare = struct {
    app: *App,
    renderer: *FtRenderer,
    surface: *LuaPaneSurface,
    viewport: LuaPaneSurface.Viewport,
    changed: bool = false,
};
var g_lua_pane_prepare: ?*LuaPanePrepare = null;
fn rgbUniform(color: ghostty.ColorRgb) [3]f32 {
    return .{
        @as(f32, @floatFromInt(color.r)) / 255.0,
        @as(f32, @floatFromInt(color.g)) / 255.0,
        @as(f32, @floatFromInt(color.b)) / 255.0,
    };
}

/// Feed the focused pane's cursor and colours to the custom shader chain.
/// `ox`/`oy` place the pane in the framebuffer.
fn notePostShaderPane(app: *App, renderer: *FtRenderer, runtime: *ghostty.Runtime, pane: *Pane, ox: f32, oy: f32, fb_h: f32, now_ns: i128, owns_cursor: bool) void {
    const term = readyTerminal(pane) orelse return;
    const cfg = &app.config;
    const pad = if (term.active_screen == @backingInt(ghostty.TerminalScreen.alternate)) cfg.alternate_screen_padding else cfg.terminal_padding;
    const pad_x = (cfg.fonts.padding_x + @as(f32, @floatFromInt(pad.left))) * renderer.dpi_scale;
    const pad_y = (cfg.fonts.padding_y + @as(f32, @floatFromInt(pad.top))) * renderer.dpi_scale;
    const state = terminal_render_app.shaderState(renderer, runtime, cfg, app, pane, term.render_state, pad_x, pad_y, now_ns) orelse return;

    const u = &rt.g_post_chain.uniforms;
    u.background = rgbUniform(state.background);
    u.foreground = rgbUniform(state.foreground);
    u.selection_background = rgbUniform(state.selection_bg);
    u.selection_foreground = rgbUniform(state.selection_fg);
    for (&u.palette, state.palette) |*dst, src| dst.* = rgbUniform(src);

    if (!owns_cursor) return;
    u.cursor_color = rgbUniform(state.cursor);
    u.cursor_text = rgbUniform(state.cursor_text);
    if (state.cursor_rect) |r| notePostShaderCursor(.{ ox + r[0], oy + r[1], r[2], r[3] }, fb_h, now_ns);
    const style: post_shader.CursorStyle = if (state.cursor_style) |s| switch (s) {
        .block => .block,
        .block_hollow => .block_hollow,
        .bar => .bar,
        .underline => .underline,
    } else u.current_cursor_style;
    rt.g_post_chain.noteCursorStyle(style, state.cursor_visible);
}

fn notePostShaderCursor(r: [4]f32, fb_h: f32, now_ns: i128) void {
    // Ghostty's shader origin is the cursor's left +Y edge in fragment coordinates.
    const y = if (post_shader.y_is_down) r[1] + r[3] else fb_h - r[1];
    const rgb = rt.g_post_chain.uniforms.cursor_color;
    rt.g_post_chain.noteCursor(now_ns, .{ r[0], y, r[2], r[3] }, .{ rgb[0], rgb[1], rgb[2], 1 });
}

fn notePostShaderUiCaret(surface: ?*ClaySurface, fb_h: f32, now_ns: i128) void {
    if (surface) |tree| {
        for (tree.nodes[0..tree.len], 0..) |node, index| {
            if (!node.caret_focused or node.bg.a == 0) continue;
            const b = clay_paint.snap(tree.visibleBounds(index) orelse continue);
            if (b.width <= 0 or b.height <= 0) continue;
            rt.g_post_chain.uniforms.cursor_color = .{ node.bg.r / 255, node.bg.g / 255, node.bg.b / 255 };
            rt.g_post_chain.uniforms.cursor_text = .{ node.fg.r / 255, node.fg.g / 255, node.fg.b / 255 };
            notePostShaderCursor(.{ b.x, b.y, b.width, b.height }, fb_h, now_ns);
            rt.g_post_chain.noteCursorStyle(.block, true);
            return;
        }
    }
    rt.g_post_chain.uniforms.cursor_visible = false;
}

fn prepareLuaPane(runtime: *lua_mod.Runtime) void {
    const ctx = g_lua_pane_prepare orelse return;
    ctx.changed = ctx.surface.prepare(ctx.app.allocator, runtime, ctx.renderer, ctx.viewport);
}

fn reportLuaPaneGeometry(runtime: *lua_mod.Runtime) void {
    const ctx = g_lua_pane_prepare orelse return;
    ctx.surface.reportGeometry(runtime);
}

/// Lua content always uses the pane's existing retained texture, including
/// when terminals use a diagnostic direct path. No Ghostty handles are needed.
fn renderLuaPaneToCache(app: *App, renderer: *FtRenderer, pane: *Pane, bounds: PaneBounds, focused: bool) void {
    const surface = pane.asLua() orelse return;
    if (surface.ref < 0) surface.dirty = false;
    const pw: f32 = @floatFromInt(@max(1, bounds.width));
    const ph: f32 = @floatFromInt(@max(1, bounds.height));
    var ctx: LuaPanePrepare = .{
        .app = app,
        .renderer = renderer,
        .surface = surface,
        .viewport = .{ .pane_id = pane.id, .width = pw, .height = ph, .cols = pane.cols, .rows = pane.rows, .focused = focused and app.window_focused, .keyboard_focus = app.keyboard_navigation, .cell_w = renderer.ui_cell_w, .cell_h = renderer.ui_cell_h, .mono_cell_w = renderer.cell_w, .mono_cell_h = renderer.cell_h },
    };
    if (app.lua) |*runtime| {
        if (surface.needsPrepare(runtime.generation, ctx.viewport)) {
            g_lua_pane_prepare = &ctx;
            defer g_lua_pane_prepare = null;
            runtime.withLockedState(void, prepareLuaPane);
        }
    }
    var pressed: ?usize = null;
    var press_changed = false;
    if (surface.clayState()) |tree| {
        tree.area = .{ .x = @floatFromInt(bounds.x), .y = @floatFromInt(bounds.y), .width = pw, .height = ph };
        if (rt.g_button_press.target != null and rt.g_button_press.target.? == .pane and
            rt.g_button_press.target.?.pane == pane.id and !luaPanePointerBlocked(app, rt.g_mouse_x, rt.g_mouse_y))
        {
            pressed = pressedClayNode(tree, .{ .pane = pane.id }, .clickable_root);
        }
        press_changed = tree.painted_press != pressed;
    }
    const entry = getOrCreatePaneCacheEntry(pane, @intFromFloat(pw), @intFromFloat(ph)) orelse return;
    const atlas_stale = entry.last_atlas_reset_epoch != renderer.atlas_reset_epoch or entry.atlas_repair_pending;
    if (!ctx.changed and !press_changed and pane.render_dirty == .false_value and entry.validity == .valid and !entry.needs_clear and !atlas_stale) return;
    if (surface.clayState()) |tree| tree.preRasterize(renderer);
    renderer.flushAtlas();
    c.sgl_set_context(entry.cache.sgl_ctx);
    defer c.sgl_set_context(c.sgl_default_context());
    const saved_pipeline = renderer.atlas_pip;
    renderer.atlas_pip = entry.cache.atlas_pip;
    defer renderer.atlas_pip = saved_pipeline;
    const saved_rect_pipeline = rt.g_rect_pip;
    rt.g_rect_pip = entry.cache.uiRectPipeline();
    defer rt.g_rect_pip = saved_rect_pipeline;
    c.sgl_defaults();
    c.sgl_viewport(0, 0, @intFromFloat(pw), @intFromFloat(ph), true);
    c.sgl_scissor_rect(0, 0, @intFromFloat(pw), @intFromFloat(ph), true);
    c.sgl_matrix_mode_projection();
    c.sgl_load_identity();
    c.sgl_ortho(0, pw, ph, 0, -1, 1);
    if (surface.clayState()) |tree| {
        tree.mouse_x = surface.pointer_x;
        tree.mouse_y = surface.pointer_y;
        drawClaySurface(tree, renderer, pw, ph, 0, 0, false, pressed, &app.config);
        tree.painted_press = pressed;
        tree.area.x = @floatFromInt(bounds.x);
        tree.area.y = @floatFromInt(bounds.y);
    }
    if (app.lua) |*runtime| {
        g_lua_pane_prepare = &ctx;
        defer g_lua_pane_prepare = null;
        runtime.withLockedState(void, reportLuaPaneGeometry);
    }
    const bg = app.config.terminal_theme.background;
    var pass = std.mem.zeroes(c.sg_pass);
    pass.attachments.colors[0] = entry.cache.rt_att_view;
    pass.action.colors[0].load_action = c.SG_LOADACTION_CLEAR;
    pass.action.colors[0].clear_value = .{ .r = @as(f32, @floatFromInt(bg.r)) / 255, .g = @as(f32, @floatFromInt(bg.g)) / 255, .b = @as(f32, @floatFromInt(bg.b)) / 255, .a = 1 };
    c.sg_begin_pass(&pass);
    c.sgl_context_draw(entry.cache.sgl_ctx);
    c.sg_end_pass();
    entry.validity = .valid;
    entry.needs_clear = false;
    entry.last_atlas_reset_epoch = renderer.atlas_reset_epoch;
    entry.atlas_repair_pending = renderer.atlas_uploaded_this_frame and renderer.atlas_dirty;
    // An invalidate() from render itself must survive this paint.
    pane.render_dirty = if (surface.dirty) .full else .false_value;
}

fn blitLuaPaneCache(renderer: *FtRenderer, pane: *Pane, bounds: PaneBounds, width: f32, height: f32) void {
    if (getOrCreatePaneCacheEntry(pane, @max(1, bounds.width), @max(1, bounds.height))) |entry| {
        renderer.blitCache(&entry.cache, @floatFromInt(bounds.x), @floatFromInt(bounds.y), @floatFromInt(bounds.width), @floatFromInt(bounds.height), width, height, .{});
    }
}
pub var g_last_frame_time_ns: i128 = 0;
pub var g_last_perf_sample_ns: i128 = 0;
pub var g_perf_accum_frame_ns: i128 = 0;
pub var g_perf_accum_frames: usize = 0;
pub var g_perf_fps: f32 = 0;
pub var g_perf_frame_ms: f32 = 0;
// Rolling max frame time: max delta seen across the current perf sample window.
pub var g_perf_window_max_frame_ns: i128 = 0;
// Worst-case frame time (ms) over the last completed sample window.
pub var g_perf_max_frame_ms: f32 = 0;

// Per-phase timing accumulators (logged every 2 seconds).
pub var g_phase_accum_tick_ns: i128 = 0;
pub var g_phase_accum_offscreen_ns: i128 = 0;
pub var g_phase_accum_swapchain_ns: i128 = 0;
pub var g_phase_accum_offscreen_terminal_ns: i128 = 0;
pub var g_phase_accum_offscreen_bar_preraster_ns: i128 = 0;
pub var g_phase_accum_swapchain_panes_ns: i128 = 0;
pub var g_phase_accum_swapchain_ui_ns: i128 = 0;
pub var g_phase_accum_swapchain_glyph_ns: i128 = 0;
pub var g_phase_accum_swapchain_submit_ns: i128 = 0;
var g_phase_accum_pty_read_ms: f64 = 0;
var g_phase_accum_terminal_write_ms: f64 = 0;
var g_phase_accum_renderstate_ms: f64 = 0;
var g_phase_accum_has_pending_ms: f64 = 0;
var g_phase_accum_sanitize_ms: f64 = 0;
var g_phase_accum_child_alive_ms: f64 = 0;
var g_phase_accum_encoder_sync_ms: f64 = 0;
var g_phase_accum_terminal_write_bytes: u64 = 0;
var g_phase_accum_terminal_write_chunks: u64 = 0;
var g_phase_accum_kitty_uploads: u64 = 0;
var g_logged_input_to_image_samples: u64 = 0;
var g_phase_accum_kitty_upload_ms: f32 = 0;
var g_phase_accum_kitty_upload_bytes: u64 = 0;
var g_phase_accum_active_read_bytes: u64 = 0;
var g_phase_accum_active_pending_bytes: u64 = 0;
var g_phase_max_active_pending_bytes: usize = 0;
var g_phase_accum_interactive_frames: usize = 0;
pub var g_phase_accum_dirty_frames: usize = 0;
pub var g_phase_accum_clean_frames: usize = 0;
pub var g_phase_sample_frames: usize = 0;
pub var g_phase_last_log_ns: i128 = 0;
// Row-level dirty counters (reset every log interval).
var g_phase_accum_rows_rendered: usize = 0;
var g_phase_accum_rows_skipped: usize = 0;
// Terminal timing nested within offscreen: queue work and draw-pass submission.
var g_phase_accum_queue_ns: i128 = 0;
var g_phase_accum_gpu_ns: i128 = 0;
// Sub-queue split: pass1 (bg quads) vs pass2 (glyph draw).
var g_phase_accum_pass1_ns: i128 = 0;
var g_phase_accum_pass2_ns: i128 = 0;
// Cell/glyph/bg-rect diagnostic counters (reset every log interval).
var g_phase_accum_cells_visited: usize = 0;
var g_phase_accum_glyph_runs: usize = 0;
var g_phase_accum_bg_rects: usize = 0;
var g_phase_accum_atlas_flushes: usize = 0;
// Render-mode counter: how many frames used direct render vs cache/blit this window.
var g_phase_accum_direct_frames: usize = 0;
var g_phase_accum_cached_frames: usize = 0;
// Dirty-level distribution: how many frames had ghostty dirty_level==.full vs .true_value.
// Useful for split-scroll: every scroll frame should be .full; cursor-blink frames .true_value.
var g_phase_accum_full_dl_frames: usize = 0;
var g_phase_accum_true_dl_frames: usize = 0;
// Atlas-stale frames: how many frames triggered a force_full due to atlas_epoch mismatch.
// If this is high during split-scroll, the atlas is being re-uploaded every frame (glyph churn).
var g_phase_accum_atlas_stale_frames: usize = 0;
// Last-frame timing breakdown (ms) for the debug overlay — updated every frame.
pub var g_last_frame_tick_ms: f32 = 0;
pub var g_last_frame_offscreen_ms: f32 = 0;
pub var g_last_frame_queue_ms: f32 = 0;
pub var g_last_frame_gpu_ms: f32 = 0;
pub var g_last_frame_swap_ms: f32 = 0;
pub var g_last_frame_offscreen_terminal_ms: f32 = 0;
pub var g_last_frame_offscreen_bar_preraster_ms: f32 = 0;
pub var g_last_frame_swapchain_panes_ms: f32 = 0;
pub var g_last_frame_swapchain_ui_ms: f32 = 0;
pub var g_last_frame_swapchain_glyph_ms: f32 = 0;
pub var g_last_frame_swapchain_submit_ms: f32 = 0;
// Frame-local queue/gpu accumulators, reset at frame start, captured at offscreen end.
var g_frame_queue_ns: i128 = 0;
var g_frame_gpu_ns: i128 = 0;
var g_frame_pass1_ns: i128 = 0;
var g_frame_pass2_ns: i128 = 0;
var g_frame_pass2_glyph_ns: i128 = 0;
var g_frame_pass2_decoration_ns: i128 = 0;

var execution_gap: @import("../../agent/diagnostics.zig").ExecutionGap = .{};

fn logRestoreFrame() void {
    const fb_width = c.sapp_width();
    const fb_height = c.sapp_height();
    if (builtin.os.tag == .windows) {
        if (c.sapp_win32_get_hwnd()) |raw| {
            const hwnd: win32.HWND = @ptrCast(@constCast(raw));
            var client_rect: win32.RECT = undefined;
            if (win32.GetClientRect(hwnd, &client_rect) != 0) {
                std.log.info("restore frame: sapp fb={d}x{d} Win32 client={d}x{d}", .{
                    fb_width,
                    fb_height,
                    client_rect.right - client_rect.left,
                    client_rect.bottom - client_rect.top,
                });
                return;
            }
        }
    }
    std.log.info("restore frame: sapp fb={d}x{d}", .{ fb_width, fb_height });
}

const FrameContext = struct {
    app: *App,
    profile_start: @TypeOf(app_profile.start()),
    profile_rendered: bool = false,
    profile_active_wall: ?i128 = null,
    frame_start_ns: i128,
    busy_start_ns: i128,
    profile_before_idle_ns: i128 = 0,
    frame_busy_recorded: bool = false,
    frame_wake_generation: u32,
    collect_perf: bool,
    after_tick_ns: i128 = 0,
    use_idle_frame_cap: bool = false,
    offscreen_start_ns: i128 = 0,
    after_offscreen_ns: i128 = 0,
    width: f32 = 0,
    height: f32 = 0,
    clear_r: f32 = 0,
    clear_g: f32 = 0,
    clear_b: f32 = 0,
    overlay_keyboard_owner: usize = 0,
    keyboard_pane: ?*Pane = null,
    layout_buf: [MAX_LAYOUT_LEAVES]LayoutLeaf = undefined,
    leaves_len: usize = 0,
    first_float: usize = 0,
    maximized: ?*Pane = null,
    offscreen_terminal_ns: i128 = 0,
    offscreen_bar_preraster_ns: i128 = 0,
    notice_value: ?session_notice.Notice = null,
    notice_text: session_notice.Text = .{},
    pane_controls: ?PaneControls = null,
    use_direct_render: bool = false,
    use_safe_render: bool = false,
    use_direct_multi_pane: bool = false,
    swapchain_panes_ns: i128 = 0,
    swapchain_ui_ns: i128 = 0,
    swapchain_glyph_ns: i128 = 0,
    swapchain_submit_ns: i128 = 0,
    after_commit_ns: i128 = 0,
};

pub fn frameCb(user_data: ?*anyopaque) callconv(.c) void {
    const app = appFromUserData(user_data) orelse return;
    if (execution_gap.observe(@import("../../agent/diagnostics.zig").utcMillis())) |gap| std.log.info("runtime.execution_gap wall_elapsed_ms={d} possible_sleep_or_stall=true", .{gap});
    const profile_start = app_profile.start();
    flushPendingMouseMove(app);
    const frame_start_ns = io.nanoTimestamp();
    var frame: FrameContext = .{
        .app = app,
        .profile_start = profile_start,
        .frame_start_ns = frame_start_ns,
        .busy_start_ns = frame_start_ns,
        .frame_wake_generation = app.currentWakeGeneration(),
        .collect_perf = app.config.debug_overlay,
    };
    defer app_profile.finish(frame.profile_start, frame.profile_rendered, frame.profile_active_wall);
    defer if (!frame.frame_busy_recorded) {
        app.previous_frame_slow = io.nanoTimestamp() - frame.busy_start_ns > frameDeadlineNs(app);
    };

    if (!tickAndReapFrame(&frame)) return;
    if (!renderOffscreenPanes(&frame)) return;
    renderSwapchainPass(&frame);
    recordFrameTimings(&frame);
}

fn tickAndReapFrame(frame: *FrameContext) bool {
    const app = frame.app;
    const frame_start_ns = frame.frame_start_ns;
    const frame_wake_generation = frame.frame_wake_generation;
    const collect_perf = frame.collect_perf;
    if (collect_perf) {
        updatePerfCounters(frame_start_ns);
    }
    if (builtin.os.tag == .windows and !rt.g_window_chrome_applied) {
        rt.g_window_chrome_applied = applyWindowChrome(app);
    }
    if (builtin.os.tag == .windows and rt.g_requested_backdrop != app.config.background.backdrop) {
        if (c.sapp_win32_get_hwnd()) |hwnd| {
            applyWindowBackdrop(@ptrCast(@constCast(hwnd)), app);
        }
    }
    rt.g_frame_index += 1;
    if (rt.g_frames_since_drag_release < std.math.maxInt(usize)) rt.g_frames_since_drag_release += 1;
    if (rt.g_ignore_resize_frames > 0) rt.g_ignore_resize_frames -= 1;
    if (@atomicLoad(bool, &rt.g_restore_pending, .acquire)) {
        @atomicStore(bool, &rt.g_restore_pending, false, .release);
        logRestoreFrame();
        invalidateAllPaneCaches();
        mux_ops.invalidateAllPanes(app);
        // Do not trust sapp_widthf()/heightf() here on Windows restore.
        // Sokol can still report the transient minimized size (e.g. 160x28)
        // for one frame, which collapses the shell grid to 17x1 and makes the
        // restored terminal look as if `clear` ran.  The real resize is handled
        // by the restore/resize events themselves.
    }
    if (!rt.g_logged_first_frame) {
        rt.g_logged_first_frame = true;
        std.log.info("sokol first frame (ft renderer)", .{});
    }
    app.tick() catch {};
    if (rt.g_layout_drag) |*drag| {
        if (layoutDragWorkspace(app, drag.*) == null or rt.g_overlay_has_modal or quick_select.inputActive(app)) {
            if (!drag.canceled) {
                setMouseCursor(c.SAPP_MOUSECURSOR_ARROW);
                app.requestRedraw();
            }
            drag.canceled = true;
        } else if (drag.hover_tab != null and drag.started and !drag.canceled) {
            const before = drag.preview_tab;
            updateLayoutDrag(app, drag, rt.g_mouse_x, rt.g_mouse_y, io.nanoTimestamp());
            if (before != drag.preview_tab) app.requestRedraw();
        }
    }
    updateTerminalPointerCursor(app);
    if (!app.config.hide_mouse_cursor_when_typing) setMouseCursorHidden(false);
    // Release cached render textures for panes destroyed during tick()
    // (closed tab, closed split, dead PTY). Must happen after tick() so the
    // mux has already removed dead panes from its lists.
    if (app.mux != null) evictStalePaneCaches(app);
    frame.after_tick_ns = io.nanoTimestamp();
    const after_tick_ns = frame.after_tick_ns;
    expirePaneControlPress(app, after_tick_ns);
    if (rt.g_pane_control_tooltip_at) |deadline| {
        if (after_tick_ns >= deadline) {
            rt.g_pane_control_tooltip_at = null;
            app.requestRedraw();
        }
    }
    if (rt.g_button_press.expire(after_tick_ns)) app.requestRedraw();
    const quick_press = rt.g_button_press.target != null and !rt.g_button_press.held;

    if (app.pending_quit) {
        // Keep the quit request path non-blocking. Full teardown can wait for
        // Sokol's cleanup callback, otherwise PTY/process shutdown can stall
        // the live window and leave it in a "Not Responding" state.
        c.sapp_request_quit();
        app.invalidateUiSemanticFrame();
        c.sapp_skip_present();
        return false;
    }

    if (builtin.os.tag == .windows) {
        if (rt.g_subclassed_hwnd) |hwnd| taskbar_badge.update(hwnd, app);
    }
    if (app.pending_window_minimize) {
        app.pending_window_minimize = false;
        c.hollow_minimize_window();
    }
    if (app.pending_window_toggle_maximize) {
        app.pending_window_toggle_maximize = false;
        c.hollow_toggle_maximize_window();
    }

    const current_shader_bg = (rt.g_post_chain.background_options orelse app.config.background).forWindowFocus(app.window_focused);
    var visually_active = true;
    if (rt.g_drag_node == null) {
        const atlas_upload_pending = if (rt.g_ft_renderer) |*renderer| renderer.atlas_dirty else false;
        visually_active = quick_press or app.hasVisualActivity() or atlas_upload_pending or cmd_ipc.hasPendingScreenshot(app) or
            rt.g_post_chain.wantsFrame(after_tick_ns, activeShaderAnimation(app.config.custom_shader.animation), current_shader_bg);
    }
    frame.use_idle_frame_cap = shouldUseIdleFrameCap(app, visually_active, after_tick_ns);

    if (rt.g_drag_node == null and !visually_active) {
        // With vsync on, a long pre-render idle sleep can push a newly-active
        // frame past the next refresh and make scrolling feel like 30 FPS.
        const idle_fps = if (frame.use_idle_frame_cap) app.config.idle_max_fps else 0;
        const idle_frame_ns = if (idle_fps > 0)
            @divFloor(std.time.ns_per_s, @as(i128, @intCast(idle_fps)))
        else if (app.config.vsync)
            @as(i128, 8_000_000)
        else
            rt.g_idle_frame_ns;
        const fps_deadline_ns = frame_start_ns + idle_frame_ns;
        const timed_wake_ns = app.nextIdleWakeNs();
        var idle_deadline_ns = if (timed_wake_ns != 0 and timed_wake_ns < fps_deadline_ns) timed_wake_ns else fps_deadline_ns;
        if (rt.g_pane_control_tooltip_at) |deadline| idle_deadline_ns = @min(idle_deadline_ns, deadline);
        if (rt.g_post_chain.backgroundDeadline(current_shader_bg)) |shader_deadline_ns| {
            idle_deadline_ns = @min(idle_deadline_ns, shader_deadline_ns);
        }
        if (frame.profile_start != null) frame.profile_before_idle_ns = io.nanoTimestamp() - frame_start_ns;
        sleepUntilWakeOrDeadline(app, frame_wake_generation, idle_deadline_ns);
        frame.busy_start_ns = io.nanoTimestamp();
        // Returning without also suppressing the backend present rotates to an
        // unrendered flip-model buffer on D3D11, producing a black flash.
        const atlas_upload_pending = if (rt.g_ft_renderer) |*renderer| renderer.atlas_dirty else false;
        const shader_wake = rt.g_post_chain.wantsFrame(frame.busy_start_ns, app.config.custom_shader.animation, current_shader_bg);
        if (rt.g_drag_node == null and !app.hasVisualActivity() and !atlas_upload_pending and !shader_wake) {
            c.sapp_skip_present();
            return false;
        }
        if (shader_wake) frame.use_idle_frame_cap = false;
    }

    if (@atomicLoad(bool, &rt.g_window_iconified, .acquire)) {
        cmd_ipc.finishScreenshot(app, null, 0, 0);
        app.invalidateUiSemanticFrame();
        c.sapp_skip_present();
        return false;
    }

    frame.offscreen_start_ns = if (collect_perf) io.nanoTimestamp() else 0;

    const fb = framebufferSize();
    frame.width = fb.width;
    frame.height = fb.height;
    const width = frame.width;
    const height = frame.height;
    if (width <= 0 or height <= 0) {
        app.invalidateUiSemanticFrame();
        c.sapp_skip_present();
        return false;
    }

    if (app.pending_renderer_refresh) {
        app.pending_renderer_refresh = false;
        rebuildFtRenderer(app);
    }
    // Resolve background color for the clear pass.
    const default_clear = defaultClearColor(app);
    frame.clear_r = @as(f32, @floatFromInt(default_clear[0])) / 255.0;
    frame.clear_g = @as(f32, @floatFromInt(default_clear[1])) / 255.0;
    frame.clear_b = @as(f32, @floatFromInt(default_clear[2])) / 255.0;
    if (app.ghostty) |*runtime| {
        if (app.activePane()) |pane| {
            if (readyTerminal(pane)) |term| {
                if (!app.config.terminal_theme.enabled) {
                    if (runtime.renderStateColorsInto(term.render_state, &rt.g_render_state_colors_scratch)) {
                        frame.clear_r = @as(f32, @floatFromInt(rt.g_render_state_colors_scratch.background.r)) / 255.0;
                        frame.clear_g = @as(f32, @floatFromInt(rt.g_render_state_colors_scratch.background.g)) / 255.0;
                        frame.clear_b = @as(f32, @floatFromInt(rt.g_render_state_colors_scratch.background.b)) / 255.0;
                    }
                }
            }
        }
    }

    return true;
}

fn renderOffscreenPanes(frame: *FrameContext) bool {
    const app = frame.app;
    const width = frame.width;
    const height = frame.height;
    const after_tick_ns = frame.after_tick_ns;
    const collect_perf = frame.collect_perf;
    // ── Phase 1: Offscreen passes (render each pane to its cached RT) ────────
    //
    // Must happen BEFORE sg_begin_pass for the swapchain because sokol does not
    // allow nested passes.  For each pane we check the ghostty dirty flag:
    //   - dirty (or cache doesn't exist / wrong size): re-render to RT.
    //   - clean: skip queueInViewport entirely — just blit the cached texture.
    //
    // The atlas is flushed once per frame (inside the first dirty pane's
    // renderToCache call via queueInViewport → flushAtlas).

    if (rt.g_ft_renderer) |*renderer| {
        renderer.beginFrame();
        if (app.lua) |*lua| {
            rt.g_widget_pre_raster_ctx = .{ .app = app, .renderer = renderer, .menu_area = app.contentBounds() };
            lua.withLockedState(void, prepareClaySurface);
            rt.g_widget_pre_raster_ctx = null;
            frame.overlay_keyboard_owner = rt.g_clay_surface.keyboard_owner;
        }
    }
    app.setOverlayKeyboardFocus(frame.overlay_keyboard_owner != 0);
    frame.keyboard_pane = if (frame.overlay_keyboard_owner == 0) app.activePane() else null;
    const keyboard_pane = frame.keyboard_pane;

    // Compute layout once (used in both phases).
    const leaves = app.computeActiveLayout(&frame.layout_buf);
    frame.leaves_len = leaves.len;
    frame.maximized = if (app.mux) |*mux| if (mux.activeTab()) |tab| tab.maximized_pane else null else null;
    // Layout appends floats in paint order, after docks and tiled/frame.maximized panes.
    frame.first_float = for (leaves, 0..) |leaf, index| {
        if (leaf.pane.is_floating and leaf.pane != frame.maximized) break index;
    } else leaves.len;
    const floating_leaves = leaves[frame.first_float..];

    frame.notice_value = app.session_notices.currentNative();

    if (frame.notice_value) |value| {
        frame.notice_text.format(value);
        if (rt.g_ft_renderer) |*renderer| {
            for (frame.notice_text.lines[0..frame.notice_text.count]) |line| renderer.preRasterizeUiLabel(line, false);
        }
    }
    frame.pane_controls = if (rt.g_mouse_button_down == null and rt.g_ft_renderer != null)
        paneControls(app, &rt.g_ft_renderer.?, leaves)
    else
        null;
    // Layout changes can put a different pane under a stationary pointer.
    _ = setPaneControlHover(if (frame.pane_controls) |controls| controls.hover(app) else null, after_tick_ns);
    if (rt.g_ft_renderer) |*renderer| {
        renderFloatingPills(app, renderer, false);
        for (leaves) |leaf| if (leaf.header > 0) renderDockHeader(app, renderer, leaf, false);
        renderDockHeaderTooltip(app, renderer, leaves, false);
        if (frame.pane_controls) |controls| {
            if (controls.revision == app.config.pane_controls.revision) {
                for (controls.buttonIndices()) |index| {
                    const button = &controls.buttons[index];
                    renderer.preRasterizeUiLabel(paneControlIcon(button, paneControlValue(app, controls.pane, button.*)), false);
                }
                renderer.preRasterizeUiLabel(pane_control_grip_icon, false);
                renderer.preRasterizeUiLabel("…", false);
                renderPaneControlTooltip(app, renderer, controls, null);
            }
        }
    }
    if (rt.g_ft_renderer) |*renderer| if (app.ghostty) |*runtime| {
        if (leaves.len > 0) {
            for (leaves) |leaf| {
                if (leaf.pane.asTerminal()) |term| renderer.prepareKittyTextures(runtime, term.terminal, term.render_state, collect_perf);
            }
        } else if (app.activePane()) |pane| {
            if (pane.asTerminal()) |term| renderer.prepareKittyTextures(runtime, term.terminal, term.render_state, collect_perf);
        }
    };

    // Decide once whether to use direct rendering.
    // renderer_safe_mode forces the simpler direct path for all panes as a
    // diagnostic escape hatch from the cached RT pipeline.
    const atlas_reset_this_frame = if (rt.g_ft_renderer) |*renderer| renderer.atlas_reset_this_frame else false;
    const visible_sync_output = blk: {
        if (leaves.len == 0) {
            if (app.activePane()) |pane| break :blk paneSynchronizedOutputActive(pane);
            break :blk false;
        }
        for (leaves) |leaf| {
            if (paneSynchronizedOutputActive(leaf.pane)) break :blk true;
        }
        break :blk false;
    };
    // Direct rendering batches backgrounds and glyphs separately, so it
    // cannot reliably stack overlapping panes. Prefer composited surfaces
    // for floats whenever they fit in the cache table.
    const composite_floats = floating_leaves.len > 0;
    // A synchronized split needs retained per-pane surfaces so unrelated
    // panes can continue presenting. Fall back to the old whole-frame hold
    // only when the visible pane count exceeds the cache table.
    const sync_cache_supported = visible_sync_output and
        leaves.len > 0 and
        leaves.len <= MAX_PANE_CACHES and
        (composite_floats or (leaves.len <= MAX_CACHED_VISIBLE_PANES and
            !app.config.renderer_safe_mode and !app.config.renderer_disable_multi_pane_cache));
    const single_visible_pane = if (leaves.len == 0) app.activePane() else null;
    const viewport_scroll_active = if (leaves.len > 0)
        for (leaves) |leaf| {
            if (paneViewportScrollPending(leaf.pane)) break true;
        } else false
    else if (single_visible_pane) |pane|
        paneViewportScrollPending(pane)
    else
        false;
    if (viewport_scroll_active) {
        if (leaves.len > 0) {
            for (leaves) |leaf| {
                if (paneViewportScrollPending(leaf.pane)) invalidatePaneCacheForPane(leaf.pane);
            }
        } else if (single_visible_pane) |pane| {
            invalidatePaneCacheForPane(pane);
        }
    }
    // Direct rendering redraws partially over the swapchain, which cannot
    // leave default-background cells clear.
    frame.use_direct_render = app.config.renderer_single_pane_direct and leaves.len == 0 and !atlas_reset_this_frame and !app.config.background.translucentCells();
    frame.use_safe_render = app.config.renderer_safe_mode and !composite_floats and !sync_cache_supported;
    const auto_disable_multi_pane_cache = leaves.len > MAX_CACHED_VISIBLE_PANES;
    frame.use_direct_multi_pane = (app.config.renderer_disable_multi_pane_cache or auto_disable_multi_pane_cache) and leaves.len > 1 and !composite_floats and !sync_cache_supported;
    const sync_cache_unready = if (!visible_sync_output or frame.use_safe_render or frame.use_direct_multi_pane or frame.use_direct_render)
        false
    else if (leaves.len > 0)
        for (leaves) |leaf| {
            if (paneSynchronizedOutputActive(leaf.pane) and
                !paneCacheReadyForPresent(leaf.pane, leaf.bounds.width, leaf.bounds.height)) break true;
        } else false
    else if (single_visible_pane) |pane|
        paneSynchronizedOutputActive(pane) and
            !paneCacheReadyForPresent(pane, @intFromFloat(width), @intFromFloat(height))
    else
        false;
    // Direct paths have no retained terminal surface. Keep the last
    // presented frame until synchronized output ends instead of clearing the
    // swapchain and drawing newer terminal state. Cached paths must do the same
    // when a screen transition invalidated their retained surface mid-batch.
    if (visible_sync_output and
        (frame.use_safe_render or frame.use_direct_multi_pane or frame.use_direct_render or sync_cache_unready) and
        rt.g_renderer_ready)
    {
        c.sapp_skip_present();
        return false;
    }
    if (frame.use_direct_multi_pane) {
        releaseAllPaneCaches();
    } else {
        prunePaneCachesToVisible(leaves, single_visible_pane);
    }
    if (rt.g_ft_renderer) |*renderer| {
        // Reset frame-local queue/gpu accumulators for the debug overlay.
        g_frame_queue_ns = 0;
        g_frame_gpu_ns = 0;
        g_frame_pass1_ns = 0;
        g_frame_pass2_ns = 0;
        g_frame_pass2_glyph_ns = 0;
        g_frame_pass2_decoration_ns = 0;
        const offscreen_terminal_start_ns = if (app.config.debug_overlay) io.nanoTimestamp() else 0;

        for (leaves) |leaf| renderLuaPaneToCache(app, renderer, leaf.pane, leaf.bounds, leaf.pane == keyboard_pane);
        if (leaves.len == 0) {
            if (app.activePane()) |pane| renderLuaPaneToCache(app, renderer, pane, .{ .x = 0, .y = 0, .width = @intFromFloat(width), .height = @intFromFloat(height) }, pane == keyboard_pane);
        }

        if (app.ghostty) |*runtime| {
            const do_leaves = leaves.len > 0;
            const single_pane: ?*anyopaque = if (!do_leaves) blk: {
                if (app.activePane()) |p| {
                    if (paneRenderHelpersReady(p)) break :blk p else break :blk null;
                }
                break :blk null;
            } else null;
            // Helper closure: render one pane to its RT if dirty.
            const PaneRenderPath = enum {
                cached_clean,
                cached_dirty,
            };

            // Returns how this pane should be presented this frame.
            const renderPane = struct {
                fn call(
                    rend: *FtRenderer,
                    ghostty_rt: *ghostty.Runtime,
                    cfg: *const Config,
                    app_ctx: *const App,
                    selection_range: ?selection.Range,
                    hovered_hyperlink: ?App.HoveredHyperlink,
                    pane: *Pane,
                    ox: f32,
                    oy: f32,
                    pw: f32,
                    ph: f32,
                    fb_w: f32,
                    fb_h: f32,
                    focused: bool,
                    layout_generation: u32,
                ) PaneRenderPath {
                    _ = oy;
                    _ = fb_w;
                    _ = fb_h;
                    const term = pane.asTerminal() orelse return .cached_clean;
                    const pw_u: u32 = @max(1, @as(u32, @intFromFloat(pw)));
                    const ph_u: u32 = @max(1, @as(u32, @intFromFloat(ph)));
                    const cache_entry = getOrCreatePaneCacheEntry(pane, pw_u, ph_u) orelse return .cached_clean;

                    // The terminal model may advance while synchronized
                    // output is active, but the user must keep seeing the
                    // last completed render. An invalid cache is rendered
                    // once to establish the initial frame.
                    if (term.synchronized_output_active and
                        cache_entry.validity != .invalid and
                        !cache_entry.needs_clear)
                    {
                        return .cached_clean;
                    }

                    // Check dirty flag.
                    // We use pane.render_dirty, which tickPanes refreshes from
                    // Ghostty after updateRenderState() computes this frame's
                    // dirty level.
                    _ = ox; // suppress unused warning
                    const dirty_level = pane.render_dirty;
                    const selection_redraw_range = selectionRedrawRange(cache_entry.last_selection_range, selection_range);
                    const geometry_stale = cache_entry.force_full_frames > 0 or rt.g_drag_node != null or cache_entry.layout_generation != layout_generation;
                    // Atlas-epoch check: if the atlas was flushed since this pane's
                    // last render, its existing RT content has stale glyph UVs and
                    // must be fully redrawn. Crucially we use the epoch (not the
                    // atlas_dirty bool) so that panes rendered AFTER the atlas flush
                    // in the same frame don't cause unnecessary full redraws.
                    const atlas_stale = cache_entry.last_atlas_reset_epoch != rend.atlas_reset_epoch or cache_entry.atlas_repair_pending;

                    // Resolve background colour for the clear.
                    var cr: f32 = 0.0;
                    var cg: f32 = 0.0;
                    var cb: f32 = 0.0;
                    var bg_color = ghostty.ColorRgb{ .r = 0, .g = 0, .b = 0 };
                    if (cfg.terminal_theme.enabled) {
                        bg_color = cfg.terminal_theme.background;
                        cr = @as(f32, @floatFromInt(cfg.terminal_theme.background.r)) / 255.0;
                        cg = @as(f32, @floatFromInt(cfg.terminal_theme.background.g)) / 255.0;
                        cb = @as(f32, @floatFromInt(cfg.terminal_theme.background.b)) / 255.0;
                    } else {
                        if (ghostty_rt.renderStateColorsInto(term.render_state, &rt.g_render_state_colors_scratch)) {
                            bg_color = rt.g_render_state_colors_scratch.background;
                            cr = @as(f32, @floatFromInt(rt.g_render_state_colors_scratch.background.r)) / 255.0;
                            cg = @as(f32, @floatFromInt(rt.g_render_state_colors_scratch.background.g)) / 255.0;
                            cb = @as(f32, @floatFromInt(rt.g_render_state_colors_scratch.background.b)) / 255.0;
                        }
                    }
                    const bg = terminal_render_app.paneBackground(cfg.background, pane);
                    const background_changed = !cache_entry.has_bg_color or
                        cache_entry.last_translucent_bg != bg.translucent or
                        cache_entry.last_cell_bg_alpha != bg.cell_alpha or
                        cache_entry.last_powerline_generation != cfg.background.powerline.generation or
                        cache_entry.last_bg_color.r != bg_color.r or
                        cache_entry.last_bg_color.g != bg_color.g or
                        cache_entry.last_bg_color.b != bg_color.b;
                    const cursor_pos = ghostty_rt.cursorPos(term.render_state);
                    const cursor_row = if (cursor_pos) |cp| @as(usize, cp.y) else std.math.maxInt(usize);
                    const cursor_col = if (cursor_pos) |cp| @as(usize, cp.x) else std.math.maxInt(usize);
                    const cursor_visible = ghostty_rt.cursorVisible(term.render_state);
                    const busy_cursor = if (focused) terminal_render_app.busyShellCursor(pane, &cfg.cursor) else null;
                    const cursor_blinking = focused and busy_cursor == null and ghostty_rt.cursorBlinking(term.render_state);
                    const cursor_password_input = ghostty_rt.cursorPasswordInput(term.render_state);
                    const cursor_blink_visible = cursor_pos == null or
                        !cursor_visible or
                        !cursor_blinking or
                        cursor_password_input or
                        terminal_render_app.cursorBlinkVisible(ghostty_rt, term.render_state, pane, app_ctx, focused, io.nanoTimestamp());
                    const cursor_wide_tail = ghostty_rt.cursorWideTail(term.render_state);
                    const cursor_style = busy_cursor orelse ghostty_rt.cursorVisualStyle(term.render_state);
                    const cursor_state_changed = !cache_entry.has_cursor_state or
                        cache_entry.last_cursor_row != cursor_row or
                        cache_entry.last_cursor_col != cursor_col or
                        cache_entry.last_cursor_visible != cursor_visible or
                        cache_entry.last_cursor_blinking != cursor_blinking or
                        cache_entry.last_cursor_blink_visible != cursor_blink_visible or
                        cache_entry.last_cursor_password_input != cursor_password_input or
                        cache_entry.last_cursor_wide_tail != cursor_wide_tail or
                        cache_entry.last_cursor_style != cursor_style or
                        cache_entry.last_cursor_focused != focused;

                    // atlas stale → full redraw needed (glyph UVs changed under existing pixels).
                    // resize → handled by cache recreation (pw/ph mismatch), so we never see
                    //   a stale RT from a resize here.
                    // .full dirty_level is used for full-screen state transitions such as
                    // alt-screen enter/exit. Those transitions can replace the entire visible
                    // buffer without every row being individually dirty, so the cache path must
                    // redraw the whole pane instead of relying on per-row dirty flags.
                    // This is a little more expensive for scroll-heavy .full frames, but it
                    // avoids leaving stale cached rows visible after screen-buffer switches.
                    // .true_value dirty_level → normal content update; per-row dirty gives us the
                    //   minimal set of rows to re-render.
                    const expected_grid = app_ctx.paneGridSize(pane, .{ .x = 0, .y = 0, .width = pw_u, .height = ph_u });
                    const size_mismatch = pane.cols != expected_grid.cols or pane.rows != expected_grid.rows;
                    const grid_changed = cache_entry.last_cols != pane.cols or cache_entry.last_rows != pane.rows;
                    const pty_active = term.pty_wrote_this_frame;
                    if (grid_changed) {
                        cache_entry.stable_after_resize = false;
                    }
                    const settled_clean = dirty_level == .false_value and selection_redraw_range == null and !pty_active and !cache_entry.pty_burst_active and !atlas_stale and !cache_entry.needs_clear and !geometry_stale and !size_mismatch and !grid_changed and !cursor_state_changed and !background_changed;
                    if (dirty_level == .false_value and cache_entry.validity == .valid and settled_clean and cache_entry.stable_after_resize) {
                        if (cfg.debug_terminal_trace and focused) {
                            std.log.info("terminal-trace cache pane={x} mode=cached_clean dirty={s} cursor_changed={} cursor_visible={} cursor_blinking={} cursor_blink_visible={} cursor_style={s} cursor_row={d} cursor_col={d}", .{
                                pane.id,
                                @tagName(dirty_level),
                                cursor_state_changed,
                                cursor_visible,
                                cursor_blinking,
                                cursor_blink_visible,
                                @tagName(cursor_style),
                                cursor_row,
                                cursor_col,
                            });
                        }
                        // Nothing changed and the pane has already survived a clean
                        // post-reflow frame, so the cached RT is safe to reuse.
                        if (rt.g_frames_since_drag_release < 10) {
                            std.log.info("post_release[{d}] pane={x} cached_clean (skipped render entirely)", .{ rt.g_frames_since_drag_release, pane.id });
                        }
                        return .cached_clean;
                    }
                    const unsettled = size_mismatch or grid_changed or !cache_entry.stable_after_resize;
                    // PTY output may contain only part of a TUI repaint when the
                    // read budget expires. Do not mix those rows with an older
                    // retained surface: larger windows make that mismatch both
                    // more likely and visible for longer. The quiet frame after
                    // the burst remains a final full reconciliation.
                    const pty_burst_refresh = pty_active or cache_entry.pty_burst_active;
                    const force_full = dirty_level == .full or pty_burst_refresh or atlas_stale or cache_entry.needs_clear or geometry_stale or unsettled or background_changed;
                    if (cfg.debug_terminal_trace and focused) {
                        std.log.info("terminal-trace cache pane={x} mode=cached_dirty dirty={s} force_full={} cursor_changed={} cursor_visible={} cursor_blinking={} cursor_blink_visible={} cursor_style={s} cursor_row={d} cursor_col={d} pty_active={} size_mismatch={} grid_changed={}", .{
                            pane.id,
                            @tagName(dirty_level),
                            force_full,
                            cursor_state_changed,
                            cursor_visible,
                            cursor_blinking,
                            cursor_blink_visible,
                            @tagName(cursor_style),
                            cursor_row,
                            cursor_col,
                            pty_active,
                            size_mismatch,
                            grid_changed,
                        });
                    }

                    // Diagnostic counters for log output.
                    if (dirty_level == .full) g_phase_accum_full_dl_frames += 1;
                    if (dirty_level == .true_value) g_phase_accum_true_dl_frames += 1;
                    if (atlas_stale) g_phase_accum_atlas_stale_frames += 1;

                    // Post-release diagnostics: log every render for the first 10 frames
                    // after a drag release so we can see exactly when partial renders fire.
                    if (rt.g_frames_since_drag_release < 10) {
                        std.log.info(
                            "post_release[{d}] pane={x} dirty={s} force_full={} ff_frames={d} geom_stale={} atlas_stale={} needs_clear={} stable={} unsettled={} size_mm={} grid_chg={} pty_active={} rows_rendered={d} rows_skipped={d}",
                            .{
                                rt.g_frames_since_drag_release,
                                pane.id,
                                @tagName(dirty_level),
                                force_full,
                                cache_entry.force_full_frames,
                                geometry_stale,
                                atlas_stale,
                                cache_entry.needs_clear,
                                cache_entry.stable_after_resize,
                                unsettled,
                                size_mismatch,
                                grid_changed,
                                pty_active,
                                rend.last_rows_rendered,
                                rend.last_rows_skipped,
                            },
                        );
                    }

                    // Row-hash map strategy: the map lets renderToCache skip rows whose
                    // content hasn't changed by comparing a per-row cell hash against the
                    // stored value from the previous frame.  This is the key optimisation
                    // for cursor-blink frames (dirty_level == .true_value) where ghostty
                    // marks only the cursor row dirty but may re-scan all rows.
                    //
                    // dirty_level == .full means every row is dirty (content update, scroll,
                    // resize, alt-screen switch, etc.).  In this case the hash check cannot
                    // skip rows this frame, so maintaining the row map would add a second
                    // full-row scan on top of rendering. That increases frame-time variance
                    // during heavy app-driven scroll. Reserve row-map work for partial frames.
                    //
                    // force_full (atlas stale or resize) invalidates existing RT pixels, so
                    // any stored hash entry from before the atlas change is stale (the glyph
                    // UVs changed) → zero the map so no false-positive skips happen.
                    // dirty_level == .full from content updates can also invalidate the map
                    // because alt-screen switches / resize-like events may reuse rowRaw keys
                    // for different content. Clear the map and rebuild lazily on later partial
                    // frames where hash skips can actually pay off.
                    const use_row_map = rt.g_drag_node == null and dirty_level != .full and !force_full;
                    if (!use_row_map) {
                        @memset(&cache_entry.row_map_keys, ROW_MAP_EMPTY);
                        @memset(&cache_entry.row_map_vals, 0);
                    }

                    const saved_renderer_pad_x = rend.padding_x;
                    const saved_renderer_pad_y = rend.padding_y;
                    {
                        const pad_left: f32 = @floatFromInt(if (term.active_screen == @backingInt(ghostty.TerminalScreen.alternate))
                            cfg.alternate_screen_padding.left
                        else
                            cfg.terminal_padding.left);
                        const pad_top: f32 = @floatFromInt(if (term.active_screen == @backingInt(ghostty.TerminalScreen.alternate))
                            cfg.alternate_screen_padding.top
                        else
                            cfg.terminal_padding.top);
                        rend.padding_x = (cfg.fonts.padding_x + pad_left) * rend.dpi_scale;
                        rend.padding_y = (cfg.fonts.padding_y + pad_top) * rend.dpi_scale;
                    }

                    terminal_render_app.renderToCache(
                        rend,
                        &cache_entry.cache,
                        ghostty_rt,
                        cfg,
                        app_ctx,
                        pane,
                        term.terminal,
                        term.render_state,
                        &term.row_iterator,
                        &term.row_cells,
                        pw,
                        ph,
                        focused,
                        cr,
                        cg,
                        cb,
                        force_full,
                        if (use_row_map) &cache_entry.row_map_keys else null,
                        if (use_row_map) &cache_entry.row_map_vals else null,
                        use_row_map,
                        selection_range,
                        selection_redraw_range,
                        hovered_hyperlink,
                        cache_entry.prev_cursor_row,
                    );

                    rend.padding_x = saved_renderer_pad_x;
                    rend.padding_y = saved_renderer_pad_y;
                    g_phase_accum_rows_rendered += rend.last_rows_rendered;
                    g_phase_accum_rows_skipped += rend.last_rows_skipped;
                    g_phase_accum_queue_ns += rend.last_queue_ns;
                    g_phase_accum_gpu_ns += rend.last_gpu_ns;
                    g_phase_accum_pass1_ns += rend.last_pass1_ns;
                    g_phase_accum_pass2_ns += rend.last_pass2_ns;
                    g_phase_accum_cells_visited += rend.last_cells_visited;
                    g_phase_accum_glyph_runs += rend.last_glyph_runs;
                    g_phase_accum_bg_rects += rend.last_bg_rects;
                    if (rend.last_atlas_flushed) g_phase_accum_atlas_flushes += 1;
                    // Frame-local accumulators for the debug overlay.
                    g_frame_queue_ns += rend.last_queue_ns;
                    g_frame_gpu_ns += rend.last_gpu_ns;
                    g_frame_pass1_ns += rend.last_pass1_ns;
                    g_frame_pass2_ns += rend.last_pass2_ns;
                    g_frame_pass2_glyph_ns += rend.last_pass2_glyph_ns;
                    g_frame_pass2_decoration_ns += rend.last_pass2_decoration_ns;

                    // Record the atlas epoch at the time this pane was rendered.
                    // After renderToCache the atlas may have been flushed (epoch advanced)
                    // if this pane introduced new glyphs — record the post-render epoch so
                    // the pane is not forced into another full redraw next frame unless the
                    // atlas changes again.
                    cache_entry.last_atlas_reset_epoch = rend.atlas_reset_epoch;
                    cache_entry.atlas_repair_pending = rend.atlas_uploaded_this_frame and rend.atlas_dirty;
                    cache_entry.layout_generation = layout_generation;
                    cache_entry.last_cols = pane.cols;
                    cache_entry.last_rows = pane.rows;
                    // Cache invalidation state is now reserved for cases where the
                    // existing RT pixels are definitely stale (resize, drag-release,
                    // atlas change, background-color change). Normal PTY output and
                    // scroll frames redraw the dirty rows without forcing a CLEAR.
                    term.pty_wrote_this_frame = false; // consumed by renderer
                    cache_entry.needs_clear = false;
                    const now_stable = !atlas_stale and !geometry_stale and !size_mismatch and !grid_changed;
                    cache_entry.stable_after_resize = now_stable;
                    cache_entry.validity = if (cache_entry.stable_after_resize) .valid else .priming;
                    if (cache_entry.force_full_frames > 0) cache_entry.force_full_frames -= 1;
                    cache_entry.pty_burst_active = pty_active;
                    cache_entry.last_bg_color = bg_color;
                    cache_entry.has_bg_color = true;
                    cache_entry.last_translucent_bg = bg.translucent;
                    cache_entry.last_cell_bg_alpha = bg.cell_alpha;
                    cache_entry.last_powerline_generation = cfg.background.powerline.generation;
                    cache_entry.prev_cursor_row = cursor_row;
                    cache_entry.last_cursor_row = cursor_row;
                    cache_entry.last_cursor_col = cursor_col;
                    cache_entry.last_cursor_visible = cursor_visible;
                    cache_entry.last_cursor_blinking = cursor_blinking;
                    cache_entry.last_cursor_blink_visible = cursor_blink_visible;
                    cache_entry.last_cursor_password_input = cursor_password_input;
                    cache_entry.last_cursor_wide_tail = cursor_wide_tail;
                    cache_entry.last_cursor_style = cursor_style;
                    cache_entry.last_cursor_focused = focused;
                    cache_entry.has_cursor_state = true;
                    cache_entry.last_selection_range = selection_range;

                    // Clear the pane-level dirty flag so subsequent clean frames
                    // are skipped.
                    pane.render_dirty = .false_value;
                    term.viewport_scroll_pending = false;
                    return .cached_dirty;
                }
            }.call;

            if (frame.use_safe_render or frame.use_direct_multi_pane) {
                g_phase_accum_direct_frames += 1;
            } else if (do_leaves) {
                for (leaves) |leaf| {
                    if (!paneRenderHelpersReady(leaf.pane)) continue;
                    const ox: f32 = @floatFromInt(leaf.bounds.x);
                    const oy: f32 = @floatFromInt(leaf.bounds.y);
                    const pw: f32 = @floatFromInt(leaf.bounds.width);
                    const ph: f32 = @floatFromInt(leaf.bounds.height);
                    const focused = leaf.pane == keyboard_pane;
                    switch (renderPane(renderer, runtime, &app.config, app, copy_mode.copyModeSelectionRange(app, leaf.pane) orelse selection_mod.selectionRange(app, leaf.pane), app.hovered_hyperlink, leaf.pane, ox, oy, pw, ph, width, height, focused, app.currentLayoutGeneration())) {
                        .cached_dirty => {
                            g_phase_accum_dirty_frames += 1;
                            g_phase_accum_cached_frames += 1;
                        },
                        .cached_clean => {
                            g_phase_accum_clean_frames += 1;
                        },
                    }
                }
            } else if (single_pane) |sp| {
                const pane: *Pane = @ptrCast(@alignCast(sp));
                if (frame.use_direct_render) {
                    // For single pane without tab bar, skip offscreen RT entirely.
                    // We'll render directly in the swapchain pass for lower latency.
                    // Still need to flush atlas if dirty so glyphs are available.
                    const atlas_was_dirty = renderer.atlas_dirty;
                    if (atlas_was_dirty) {
                        renderer.flushAtlas();
                        g_phase_accum_atlas_flushes += 1;
                    }
                    // Track if we're rendering this frame (capture atlas state before clear).
                    if (pane.render_dirty != .false_value or atlas_was_dirty) {
                        g_phase_accum_dirty_frames += 1;
                    } else {
                        g_phase_accum_clean_frames += 1;
                    }
                    g_phase_accum_direct_frames += 1;
                } else {
                    // Use cached RT path
                    switch (renderPane(renderer, runtime, &app.config, app, copy_mode.copyModeSelectionRange(app, pane) orelse selection_mod.selectionRange(app, pane), app.hovered_hyperlink, pane, 0, 0, width, height, width, height, pane == keyboard_pane, app.currentLayoutGeneration())) {
                        .cached_dirty => {
                            g_phase_accum_dirty_frames += 1;
                        },
                        .cached_clean => {
                            g_phase_accum_clean_frames += 1;
                        },
                    }
                    g_phase_accum_cached_frames += 1;
                }
            }
        }

        if (frame.use_safe_render or frame.use_direct_multi_pane) {
            if (app.ghostty) |*runtime| {
                if (leaves.len > 0) {
                    for (leaves) |leaf| {
                        if (leaf.pane.asLua() != null) {
                            blitLuaPaneCache(renderer, leaf.pane, leaf.bounds, width, height);
                            continue;
                        }
                        const term = readyTerminal(leaf.pane) orelse continue;
                        const ox: f32 = @floatFromInt(leaf.bounds.x);
                        const oy: f32 = @floatFromInt(leaf.bounds.y);
                        const pw: f32 = @floatFromInt(leaf.bounds.width);
                        const ph: f32 = @floatFromInt(leaf.bounds.height);
                        const saved_pad_x_r = renderer.padding_x;
                        const saved_pad_y_r = renderer.padding_y;
                        {
                            const pad_left: f32 = @floatFromInt(if (term.active_screen == @backingInt(ghostty.TerminalScreen.alternate))
                                app.config.alternate_screen_padding.left
                            else
                                app.config.terminal_padding.left);
                            const pad_top: f32 = @floatFromInt(if (term.active_screen == @backingInt(ghostty.TerminalScreen.alternate))
                                app.config.alternate_screen_padding.top
                            else
                                app.config.terminal_padding.top);
                            renderer.padding_x = (app.config.fonts.padding_x + pad_left) * renderer.dpi_scale;
                            renderer.padding_y = (app.config.fonts.padding_y + pad_top) * renderer.dpi_scale;
                        }
                        terminal_render_app.queueInViewport(
                            renderer,
                            runtime,
                            &app.config,
                            app,
                            leaf.pane,
                            term.terminal,
                            term.render_state,
                            &term.row_iterator,
                            &term.row_cells,
                            ox,
                            oy,
                            pw,
                            ph,
                            width,
                            height,
                            leaf.pane == keyboard_pane,
                            true,
                            null,
                            null,
                            false,
                            copy_mode.copyModeSelectionRange(app, leaf.pane) orelse selection_mod.selectionRange(app, leaf.pane),
                            null,
                            app.hovered_hyperlink,
                            std.math.maxInt(usize),
                        );
                        renderer.padding_x = saved_pad_x_r;
                        renderer.padding_y = saved_pad_y_r;
                        g_phase_accum_rows_rendered += renderer.last_rows_rendered;
                        g_phase_accum_rows_skipped += renderer.last_rows_skipped;
                        g_phase_accum_cells_visited += renderer.last_cells_visited;
                        g_phase_accum_glyph_runs += renderer.last_glyph_runs;
                        g_phase_accum_bg_rects += renderer.last_bg_rects;
                        if (renderer.last_atlas_flushed) g_phase_accum_atlas_flushes += 1;
                        leaf.pane.render_dirty = .false_value;
                        term.pty_wrote_this_frame = false;
                        term.viewport_scroll_pending = false;
                    }
                } else if (app.activePane()) |pane| {
                    if (pane.asLua() != null) blitLuaPaneCache(renderer, pane, .{ .x = 0, .y = 0, .width = @intFromFloat(width), .height = @intFromFloat(height) }, width, height);
                    if (readyTerminal(pane)) |term| {
                        const saved_pad_x_r = renderer.padding_x;
                        const saved_pad_y_r = renderer.padding_y;
                        {
                            const pad_left: f32 = @floatFromInt(if (term.active_screen == @backingInt(ghostty.TerminalScreen.alternate))
                                app.config.alternate_screen_padding.left
                            else
                                app.config.terminal_padding.left);
                            const pad_top: f32 = @floatFromInt(if (term.active_screen == @backingInt(ghostty.TerminalScreen.alternate))
                                app.config.alternate_screen_padding.top
                            else
                                app.config.terminal_padding.top);
                            renderer.padding_x = (app.config.fonts.padding_x + pad_left) * renderer.dpi_scale;
                            renderer.padding_y = (app.config.fonts.padding_y + pad_top) * renderer.dpi_scale;
                        }
                        terminal_render_app.queueInViewport(
                            renderer,
                            runtime,
                            &app.config,
                            app,
                            pane,
                            term.terminal,
                            term.render_state,
                            &term.row_iterator,
                            &term.row_cells,
                            0,
                            0,
                            width,
                            height,
                            width,
                            height,
                            pane == keyboard_pane,
                            true,
                            null,
                            null,
                            false,
                            copy_mode.copyModeSelectionRange(app, pane) orelse selection_mod.selectionRange(app, pane),
                            null,
                            app.hovered_hyperlink,
                            std.math.maxInt(usize),
                        );
                        renderer.padding_x = saved_pad_x_r;
                        renderer.padding_y = saved_pad_y_r;
                        g_phase_accum_rows_rendered += renderer.last_rows_rendered;
                        g_phase_accum_rows_skipped += renderer.last_rows_skipped;
                        g_phase_accum_cells_visited += renderer.last_cells_visited;
                        g_phase_accum_glyph_runs += renderer.last_glyph_runs;
                        g_phase_accum_bg_rects += renderer.last_bg_rects;
                        if (renderer.last_atlas_flushed) g_phase_accum_atlas_flushes += 1;
                        pane.render_dirty = .false_value;
                        term.pty_wrote_this_frame = false;
                        term.viewport_scroll_pending = false;
                    }
                }
            }
        }
        if (app.config.debug_overlay) frame.offscreen_terminal_ns += io.nanoTimestamp() - offscreen_terminal_start_ns;

        if (app.lua) |*lua| {
            const now_ns = io.nanoTimestamp();
            const needs_topbar = app.barCacheNeedsRefresh(.topbar, now_ns);
            const needs_bottombar = app.barCacheNeedsRefresh(.bottombar, now_ns);
            const offscreen_bar_preraster_start_ns = if (app.config.debug_overlay) io.nanoTimestamp() else 0;
            if (needs_topbar or needs_bottombar) {
                rt.g_widget_pre_raster_ctx = .{ .app = app, .renderer = renderer };
                defer rt.g_widget_pre_raster_ctx = null;
                lua.withLockedState(void, preRasterizeLuaBarWidgets);
            }
            if (app.config.debug_overlay) frame.offscreen_bar_preraster_ns += io.nanoTimestamp() - offscreen_bar_preraster_start_ns;
        }

        // Flush atlas if any new glyphs were rasterized during the offscreen
        // pass(es) — needed before the swapchain pass uses the atlas.
        // Native notice glyphs also need uploading in the direct-render path.
        if (!frame.use_direct_render or frame.notice_value != null) {
            renderer.flushAtlasIfDirty();
        }
    }
    frame.after_offscreen_ns = if (app.config.debug_overlay) io.nanoTimestamp() else 0;

    return true;
}

fn renderSwapchainPass(frame: *FrameContext) void {
    const app = frame.app;
    const width = frame.width;
    const height = frame.height;
    const clear_r = frame.clear_r;
    const clear_g = frame.clear_g;
    const clear_b = frame.clear_b;
    const leaves = frame.layout_buf[0..frame.leaves_len];
    const base_leaves = leaves[0..frame.first_float];
    const floating_leaves = leaves[frame.first_float..];
    const keyboard_pane = frame.keyboard_pane;
    const overlay_keyboard_owner = frame.overlay_keyboard_owner;
    const notice_value = frame.notice_value;
    const pane_controls = frame.pane_controls;
    const use_direct_render = frame.use_direct_render;
    const use_safe_render = frame.use_safe_render;
    const use_direct_multi_pane = frame.use_direct_multi_pane;
    const use_idle_frame_cap = frame.use_idle_frame_cap;
    const frame_start_ns = frame.frame_start_ns;
    const frame_wake_generation = frame.frame_wake_generation;
    // ── Phase 2: Swapchain pass ────────────────────────────────────────────

    // Upload any pending glyph vertices BEFORE beginning the swapchain pass.
    // sg_update_buffer must NOT be called inside an active sg_pass on D3D11.
    if (rt.g_ft_renderer) |*renderer| {
        _ = renderer.uploadGlyphVerts();
    }

    rt.g_background_image.sync(app.allocator, app.config.background.image);
    var shader_notice: @import("../shaders/shadertoy.zig").Log = .{};
    rt.g_post_chain.sync(app.allocator, app.config.custom_shader.paths.items, app.config.background, app.config.custom_shader.generation, &shader_notice);
    const shader_bg = (rt.g_post_chain.background_options orelse app.config.background).forWindowFocus(app.window_focused);
    const shader_now_ns = io.nanoTimestamp();
    const shader_active = rt.g_post_chain.anyActive();
    defer if (shader_active) rt.g_post_chain.endFrame();
    if (shader_active) {
        rt.g_post_chain.noteFocus(shader_now_ns, app.window_focused);
        if (rt.g_ft_renderer) |*renderer| if (app.ghostty) |*runtime| if (app.activePane()) |active_pane| {
            var ox: f32 = 0;
            var oy: f32 = 0;
            for (leaves) |leaf| if (leaf.pane == active_pane) {
                ox = @floatFromInt(leaf.bounds.x);
                oy = @floatFromInt(leaf.bounds.y);
            };
            notePostShaderPane(app, renderer, runtime, active_pane, ox, oy, height, shader_now_ns, active_pane == keyboard_pane);
        };
        if (keyboard_pane) |pane| {
            if (pane.asLua()) |surface| {
                notePostShaderUiCaret(if (app.window_focused) surface.clayState() else null, height, shader_now_ns);
            } else if (readyTerminal(pane) == null) {
                rt.g_post_chain.uniforms.cursor_visible = false;
            }
        } else if (overlay_keyboard_owner == 0) {
            rt.g_post_chain.uniforms.cursor_visible = false;
        }
        const u = &rt.g_post_chain.uniforms;
        u.cursor_trail_decay = @as(f32, @floatFromInt(app.config.cursor.trail.decay)) / 1000;
        u.cursor_trail_min_distance = app.config.cursor.trail.min_distance;
        u.cursor_trail_color = if (app.config.cursor.trail.color) |color| rgbUniform(color) else u.cursor_color;
        rt.g_post_chain.beginFrame(shader_now_ns, width, height);
    }

    const clear_alpha: f32 = if (rt.g_transparent_surface) app.config.background.opacity else 1.0;
    rt.g_post_chain.prepareBackground(shader_bg, @intFromFloat(width), @intFromFloat(height), shader_now_ns, clear_alpha);
    rt.g_swapchain_pass = std.mem.zeroes(c.sg_pass);
    const shader_scene = rt.g_post_chain.sceneAttachments(@intFromFloat(width), @intFromFloat(height));
    const widget_backdrop = app.config.widget_backdrop;
    const can_blur = widget_backdrop.blur and widget_backdrop.opacity < 1;
    if (!can_blur and rt.g_widget_blur.size[0] != 0) rt.g_widget_blur.deinit();
    const has_widget_panel = can_blur and app.lua != null and rt.g_clay_surface.active and rt.g_clay_surface.owner_index > 0 and
        (rt.g_clay_surface.frame.enabled and rt.g_clay_surface.nodes[0].bg.a > 0 or for (rt.g_clay_overlays.items) |surface| {
            if (surface.active and surface.frame.enabled and surface.nodes[0].bg.a > 0) break true;
        } else false);
    const widget_scene = if (has_widget_panel and rt.g_widget_scene_pip.id != 0)
        rt.g_widget_blur.prepare(app.allocator, @intFromFloat(width), @intFromFloat(height))
    else
        null;
    rt.g_widget_blur_frame = widget_scene != null;
    if (widget_scene orelse shader_scene) |attachments| {
        rt.g_swapchain_pass.attachments = attachments;
    } else {
        rt.g_swapchain_pass.swapchain = c.sglue_swapchain();
    }
    rt.g_swapchain_pass.action.colors[0].load_action = c.SG_LOADACTION_CLEAR;
    rt.g_swapchain_pass.action.colors[0].clear_value = .{ .r = clear_r * clear_alpha, .g = clear_g * clear_alpha, .b = clear_b * clear_alpha, .a = clear_alpha };
    if (rt.g_widget_blur_frame) {
        // Queue the sharp copy before batching vertices. Layer 2 is drawn
        // into the destination after the scene and both blur passes finish.
        c.sgl_layer(2);
        c.sgl_defaults();
        c.sgl_viewport(0, 0, @intFromFloat(width), @intFromFloat(height), true);
        c.sgl_scissor_rect(0, 0, @intFromFloat(width), @intFromFloat(height), true);
        c.sgl_matrix_mode_projection();
        c.sgl_ortho(0, width, height, 0, -1, 1);
        c.sgl_load_pipeline(rt.g_widget_scene_pip);
        c.sgl_enable_texture();
        c.sgl_texture(rt.g_widget_blur.sceneTexture(), rt.g_widget_blur.sampler);
        c.sgl_begin_quads();
        widgetSceneQuad(0, 0, width, height);
        c.sgl_end();
        c.sgl_defaults();
        c.sgl_layer(0);
    }
    c.sg_begin_pass(&rt.g_swapchain_pass);
    rt.g_post_chain.drawBackground(shader_bg.shader_opacity, shader_bg.shader_brightness, clear_alpha);
    // Background layers must precede even terminal geometry queued before this pass.
    c.sgl_layer(-4);
    if (rt.g_ft_renderer) |*renderer| {
        const bg = app.config.background;
        rt.g_background_image.draw(renderer.atlas_pip, bg.image_fit, bg.image_opacity, width, height);
    }
    if (app.config.background.overlay_color) |color| {
        const opacity = app.config.background.overlay_opacity;
        if (opacity > 0) {
            c.sgl_defaults();
            c.sgl_viewport(0, 0, @intFromFloat(width), @intFromFloat(height), true);
            c.sgl_scissor_rect(0, 0, @intFromFloat(width), @intFromFloat(height), true);
            c.sgl_load_pipeline(rt.g_background_overlay_pip);
            c.sgl_matrix_mode_projection();
            c.sgl_load_identity();
            c.sgl_ortho(0.0, width, height, 0.0, -1.0, 1.0);
            const scale = opacity / 255.0;
            c.sgl_begin_quads();
            c.sgl_c4f(@as(f32, @floatFromInt(color.r)) * scale, @as(f32, @floatFromInt(color.g)) * scale, @as(f32, @floatFromInt(color.b)) * scale, opacity);
            c.sgl_v2f(0, 0);
            c.sgl_v2f(width, 0);
            c.sgl_v2f(width, height);
            c.sgl_v2f(0, height);
            c.sgl_end();
            c.sgl_load_default_pipeline();
        }
    }
    c.sgl_layer(0);

    // Blit each pane's cached RT into the swapchain pass.
    // For single pane without tab bar with direct render enabled, render directly instead.
    // use_direct_render was computed once above before both phases.
    const swapchain_panes_start_ns = if (app.config.debug_overlay) io.nanoTimestamp() else 0;
    if (rt.g_ft_renderer) |*renderer| {
        if (app.ghostty) |*runtime| {
            const do_leaves = leaves.len > 0;
            if (use_safe_render or use_direct_multi_pane) {
                // Visible panes were already queued on the default sgl context
                // before the swapchain pass so we can upload glyph verts outside
                // the pass. Nothing to blit here.
            } else if (do_leaves) {
                for (base_leaves) |leaf| {
                    if (leaf.pane.asTerminalConst()) |term| if (!term.render_state_ready) continue;
                    const ox: f32 = @floatFromInt(leaf.bounds.x);
                    const oy: f32 = @floatFromInt(leaf.bounds.y);
                    const pw: f32 = @floatFromInt(leaf.bounds.width);
                    const ph: f32 = @floatFromInt(leaf.bounds.height);
                    const pw_u: u32 = @max(1, @as(u32, @intFromFloat(pw)));
                    const ph_u: u32 = @max(1, @as(u32, @intFromFloat(ph)));
                    if (getOrCreatePaneCacheEntry(leaf.pane, pw_u, ph_u)) |entry| {
                        renderer.blitCache(&entry.cache, ox, oy, pw, ph, width, height, .{});
                    }
                }
            } else if (app.activePane()) |pane| {
                if (pane.asLua() != null) blitLuaPaneCache(renderer, pane, .{ .x = 0, .y = 0, .width = @intFromFloat(width), .height = @intFromFloat(height) }, width, height);
                if (readyTerminal(pane)) |term| {
                    if (use_direct_render) {
                        // Direct render: skip the offscreen RT and render straight to swapchain
                        terminal_render_app.drawDirect(
                            renderer,
                            runtime,
                            &app.config,
                            app,
                            pane,
                            term.terminal,
                            term.render_state,
                            &term.row_iterator,
                            &term.row_cells,
                            0,
                            0,
                            width,
                            height,
                            width,
                            height,
                            pane == keyboard_pane,
                            pane.render_dirty == .full or term.pty_wrote_this_frame or renderer.atlas_dirty,
                            copy_mode.copyModeSelectionRange(app, pane) orelse selection_mod.selectionRange(app, pane),
                            null,
                            app.hovered_hyperlink,
                            std.math.maxInt(usize),
                        );
                        // Accumulate direct-render diagnostics.
                        g_phase_accum_rows_rendered += renderer.last_rows_rendered;
                        g_phase_accum_rows_skipped += renderer.last_rows_skipped;
                        g_phase_accum_cells_visited += renderer.last_cells_visited;
                        g_phase_accum_glyph_runs += renderer.last_glyph_runs;
                        g_phase_accum_bg_rects += renderer.last_bg_rects;
                        if (renderer.last_atlas_flushed) g_phase_accum_atlas_flushes += 1;
                        // Mark pane clean after direct render.
                        pane.render_dirty = .false_value;
                        term.pty_wrote_this_frame = false;
                        term.viewport_scroll_pending = false;
                    } else {
                        // Use cached RT
                        const pw_u: u32 = @max(1, @as(u32, @intFromFloat(width)));
                        const ph_u: u32 = @max(1, @as(u32, @intFromFloat(height)));
                        if (getOrCreatePaneCacheEntry(pane, pw_u, ph_u)) |entry| {
                            renderer.blitCache(&entry.cache, 0, 0, width, height, width, height, .{});
                        }
                    }
                }
            }
        }
    }
    if (app.config.debug_overlay) frame.swapchain_panes_ns += io.nanoTimestamp() - swapchain_panes_start_ns;

    // Draw the tiled decorations beneath the floating stack, so seams remain
    // visible through the rounded corners and under the shadow.
    const dim_alpha = app.config.unfocused_pane.dimAlpha();
    const active = app.activePane();
    if (leaves.len > 1 or dim_alpha > 0) {
        const fw: i32 = @intFromFloat(width);
        const fh: i32 = @intFromFloat(height);
        const border_px = app.config.split_width;
        // Split layout reserves one pixel between panes. Keep seam inside that
        // reservation so it cannot cover final row/column glyph pixels.
        const split_border_px = @min(border_px, 1.0);

        // Reset viewport + scissor to the full framebuffer so rects are not
        // clipped to the last pane's sub-rect (sgl_defaults() would leave the
        // viewport at whatever queueInViewport set last).
        c.sgl_defaults();
        c.sgl_viewport(0, 0, fw, fh, true);
        c.sgl_scissor_rect(0, 0, fw, fh, true);
        c.sgl_load_default_pipeline();
        c.sgl_matrix_mode_projection();
        c.sgl_load_identity();
        c.sgl_ortho(0.0, width, height, 0.0, -1.0, 1.0);

        if (dim_alpha > 0) {
            if (active) |active_pane| {
                for (base_leaves) |leaf| {
                    if (leaf.pane == active_pane) continue;
                    drawBorderRect(
                        @floatFromInt(leaf.bounds.x),
                        @floatFromInt(leaf.bounds.y),
                        @floatFromInt(leaf.bounds.width),
                        @floatFromInt(leaf.bounds.height),
                        0,
                        0,
                        0,
                        dim_alpha,
                    );
                }
            }
        }

        if (leaves.len > 1) {
            for (base_leaves) |leaf| {
                const is_active = leaf.pane == active;
                const x0: f32 = @floatFromInt(leaf.bounds.x);
                const y0: f32 = @floatFromInt(leaf.bounds.y);
                const lw: f32 = @floatFromInt(leaf.bounds.width);
                const lh: f32 = @floatFromInt(leaf.bounds.height);
                const x1 = x0 + lw;
                const y1 = y0 + lh;

                // Colour: active pane gets a light-blue accent; others get a
                // subtle grey.
                const br = if (is_active) app.config.split_active_color.r else app.config.split_inactive_color.r;
                const bg = if (is_active) app.config.split_active_color.g else app.config.split_inactive_color.g;
                const bb = if (is_active) app.config.split_active_color.b else app.config.split_inactive_color.b;
                const ba: u8 = 255;

                // Right seam — only draw if the right edge does not touch the
                // framebuffer boundary (i.e. there is a neighbour to the right).
                if (@as(i32, @intFromFloat(x1)) < fw) {
                    drawBorderRect(x1, y0, split_border_px, lh, br, bg, bb, ba);
                }
                // Bottom seam — same logic vertically.
                if (@as(i32, @intFromFloat(y1)) < fh) {
                    drawBorderRect(x0, y1, lw, split_border_px, br, bg, bb, ba);
                }
            }

            // Docks belong to the window frame: tint them and color the seam
            // facing the tab region so they do not read as another split.
            if (app.mux) |*mux| for (base_leaves) |leaf| {
                const location = mux.paneDock(leaf.pane) orelse continue;
                const color = dockColor(app, location.scope, leaf.pane == active);
                if (app.config.dock_tint > 0) {
                    const b = layout_drag.rect(leaf.bounds);
                    drawBorderRect(b.x, b.y, b.width, b.height, color.r, color.g, color.b, app.config.dock_tint);
                }
                // The seam bounds the whole dock, title strip included.
                const dock_frame = @import("../../mux.zig").dockFrameBounds(leaf);
                const x0: f32 = @floatFromInt(dock_frame.x);
                const y0: f32 = @floatFromInt(dock_frame.y);
                const lw: f32 = @floatFromInt(dock_frame.width);
                const lh: f32 = @floatFromInt(dock_frame.height);
                const seam: [4]f32 = switch (location.edge) {
                    .left => .{ x0 + lw, y0, split_border_px, lh },
                    .right => .{ x0 - 1, y0, split_border_px, lh },
                    .top => .{ x0, y0 + lh, lw, split_border_px },
                    .bottom => .{ x0, y0 - 1, lw, split_border_px },
                };
                if (seam[0] < 0 or seam[1] < 0 or seam[0] >= width or seam[1] >= height) continue;
                drawBorderRect(seam[0], seam[1], seam[2], seam[3], color.r, color.g, color.b, 255);
            };
        }
    }

    // Visual bell flash overlay: a brief tinted rect over any pane whose
    // bell_active flag is set, fading from `bell.visual_alpha` to 0 over
    // `bell.visual_duration_ms`. Skipped when no pane is flashing so the
    // hot path stays at zero overhead.
    const bell_now = if (app.config.bell.visual and for (leaves) |leaf| {
        if (leaf.pane.bell_active) break true;
    } else false) io.nanoTimestamp() else null;
    if (bell_now) |now_ns| {
        const fw: i32 = @intFromFloat(width);
        const fh: i32 = @intFromFloat(height);
        c.sgl_defaults();
        c.sgl_viewport(0, 0, fw, fh, true);
        c.sgl_scissor_rect(0, 0, fw, fh, true);
        c.sgl_load_default_pipeline();
        c.sgl_matrix_mode_projection();
        c.sgl_load_identity();
        c.sgl_ortho(0.0, width, height, 0.0, -1.0, 1.0);

        for (base_leaves) |leaf| drawPaneBell(app, leaf, 0, now_ns);
    }

    // Draw top bar background; Lua widgets render the contents.
    const swapchain_ui_start_ns = io.nanoTimestamp();
    const tbh_u = app.tabBarHeight();
    const bbh_u = app.bottomBarHeight();
    resetBarCache(&rt.g_top_bar_cache, width, 0.0, @floatFromInt(tbh_u));
    resetBarCache(&rt.g_bottom_bar_cache, width, height - @as(f32, @floatFromInt(bbh_u)), @floatFromInt(bbh_u));
    app.beginUiSemanticFrame();
    if (rt.g_ft_renderer) |*renderer| {
        const fw: i32 = @intFromFloat(width);
        const fh: i32 = @intFromFloat(height);
        c.sgl_defaults();
        c.sgl_viewport(0, 0, fw, fh, true);
        c.sgl_scissor_rect(0, 0, fw, fh, true);
        c.sgl_load_default_pipeline();
        c.sgl_matrix_mode_projection();
        c.sgl_load_identity();
        c.sgl_ortho(0.0, width, height, 0.0, -1.0, 1.0);

        for (base_leaves) |leaf| {
            if (scroll.paneScrollbarMetrics(app, leaf.pane, leaf.bounds)) |metrics| {
                drawScrollbar(app, metrics);
            }
        }
        const style = app.config.floating_pane;
        var frame_has_focus = false;
        for (floating_leaves, 0..) |leaf, i| {
            if (leaf.floating_frame) |floating_frame| {
                const previous = if (i > 0) floating_leaves[i - 1].floating_frame else null;
                const next = if (i + 1 < floating_leaves.len) floating_leaves[i + 1].floating_frame else null;
                const outer = layout_drag.rect(floating_frame.bounds);
                const radius = style.radius(outer.width, outer.height);
                if (previous == null or previous.?.root != floating_frame.root) {
                    frame_has_focus = false;
                    drawFloatingShadow(outer, radius, style.shadow_size, style.shadow_opacity);
                    const seam = app.config.split_inactive_color;
                    drawRoundedRect(outer.x, outer.y, outer.width, outer.height, radius, seam.r, seam.g, seam.b, 255);
                }
                frame_has_focus = frame_has_focus or leaf.pane == active;
                drawFloatingPaneContent(app, renderer, leaf, width, height, radius, if (active != null and leaf.pane != active) dim_alpha else 0, bell_now);
                if (next == null or next.?.root != floating_frame.root) {
                    const border = if (frame_has_focus) app.config.floating_active_color else app.config.floating_inactive_color;
                    drawRoundedRectOutline(outer.x, outer.y, outer.width, outer.height, radius, app.config.split_width, border.r, border.g, border.b, 255);
                }
            } else {
                const b = layout_drag.rect(leaf.bounds);
                if (b.width <= 0 or b.height <= 0) continue;
                const radius = style.radius(b.width, b.height);
                const border = if (leaf.pane == active) app.config.floating_active_color else app.config.floating_inactive_color;
                drawFloatingShadow(b, radius, style.shadow_size, style.shadow_opacity);
                drawFloatingPaneContent(app, renderer, leaf, width, height, radius, if (active != null and leaf.pane != active) dim_alpha else 0, bell_now);
                drawRoundedRectOutline(b.x, b.y, b.width, b.height, radius, app.config.split_width, border.r, border.g, border.b, 255);
            }
        }
        renderFloatingPills(app, renderer, true);
        if (app.config.debug_overlay) {
            drawDebugOverlay(app, renderer, width, height);
        }
    }

    if (rt.g_ft_renderer) |*renderer| {
        c.sgl_defaults();
        c.sgl_viewport(0, 0, @intFromFloat(width), @intFromFloat(height), true);
        c.sgl_scissor_rect(0, 0, @intFromFloat(width), @intFromFloat(height), true);
        c.sgl_load_default_pipeline();
        c.sgl_matrix_mode_projection();
        c.sgl_load_identity();
        c.sgl_ortho(0.0, width, height, 0.0, -1.0, 1.0);

        // Keep native notices and the Lua UI above direct terminal glyphs.
        // Their order within this layer leaves Lua overlays above the card.
        var any_dead = false;
        if (app.mux) |*mux| if (mux.session_workspace_count != 0) {
            for (leaves) |leaf| if (dead_pane.state(leaf.pane) != null or takenGlobalDock(app, leaf.pane)) {
                any_dead = true;
                break;
            };
        };
        const any_header = for (leaves) |leaf| {
            if (leaf.header > 0) break true;
        } else false;
        const widget_base_layer: c_int = if (notice_value != null or any_dead or any_header or pane_controls != null) 1 else 0;
        c.sgl_layer(widget_base_layer);
        defer c.sgl_layer(0);
        if (any_header) {
            for (leaves) |leaf| {
                if (leaf.header > 0 and !boundsCoveredByFloat(floating_leaves, @import("../../mux.zig").dockHeaderBounds(leaf).?)) renderDockHeader(app, renderer, leaf, true);
            }
            renderDockHeaderTooltip(app, renderer, leaves, true);
        }
        if (any_dead) for (leaves) |leaf| {
            if (dead_pane.state(leaf.pane)) |value| drawDeadPaneFooter(app, renderer, leaf, value);
            if (takenGlobalDock(app, leaf.pane)) drawTakenDockBadge(app, renderer, leaf);
        };
        if (pane_controls) |controls| {
            if (controls.revision == app.config.pane_controls.revision) {
                renderPaneControls(app, renderer, controls);
                renderPaneControlTooltip(app, renderer, controls, .{ width, height });
            }
        }
        if (notice_value) |value| drawSessionNotice(app, renderer, value, &frame.notice_text);

        if (app.lua) |*lua| {
            rt.g_widget_render_ctx = .{ .app = app, .renderer = renderer, .width = width, .height = height, .base_layer = widget_base_layer };
            defer rt.g_widget_render_ctx = null;
            lua.withLockedState(void, renderLuaWidgets);
        } else {
            // A failed Lua reload must not leave stale modal hit ownership
            // blocking this native fallback.
            rt.g_overlay_surface_count = 0;
            rt.g_overlay_has_modal = false;
        }
        c.sgl_layer(1);
        drawLayoutDrag(app, renderer, leaves, pane_controls);
        c.sgl_layer(0);
        if (rt.g_clay_surface.owner_index == 0) {
            const pressed = pressedClayNode(&rt.g_clay_surface, .{ .clay = rt.g_clay_surface.surface_id }, .clickable_root);
            drawClaySurface(&rt.g_clay_surface, renderer, width, height, 0, 0, false, pressed, &app.config);
        }
        drawGridDebug(app, renderer, width, height);
    }
    if (@atomicLoad(bool, &rt.g_window_iconified, .acquire)) {
        app.invalidateUiSemanticFrame();
    } else {
        app.publishUiSemanticFrame();
    }
    updateLuaPaneHover(app);

    // Flush all queued geometry — exactly once per frame.
    c.sgl_draw_layer(-4);
    c.sgl_draw_layer(-3);
    c.sgl_draw_layer(-2);
    c.sgl_draw();
    c.sgl_draw_layer(-1);
    frame.swapchain_ui_ns += io.nanoTimestamp() - swapchain_ui_start_ns;

    // Draw glyph quads through the custom gamma-correct pipeline.
    // In direct-render mode these are the glyphs accumulated by drawDirect().
    // In cached-RT mode this is a no-op (glyph_verts_count == 0 after per-pane offscreen draws).
    //
    // NOTE: sg_update_buffer is normally illegal inside an active pass on D3D11.
    // The pre-pass uploadGlyphVerts() handles the normal path.  The second call
    // here is only needed when verts are added *during* the swapchain pass (e.g.
    // direct-render mode).  In cached-RT mode count is 0 so it's a no-op.
    // In direct-render mode, drawDirect() adds verts but uploadGlyphVerts() was
    // called before sg_begin_pass when count was still 0, so we need another
    // upload here.  sg_update_buffer inside a pass is technically invalid on
    // D3D11 debug; the real fix is to call drawDirect() before sg_begin_pass too.
    // For now we keep this as a safety net — it will be hit only in direct-render
    // mode which is disabled by default.
    const swapchain_glyph_start_ns = io.nanoTimestamp();
    if (rt.g_ft_renderer) |*renderer| {
        if (app.config.renderer_disable_swapchain_glyphs) {
            renderer.discardGlyphQuads();
        } else {
            renderer.drawGlyphQuads(width, height, false, .{ 0.0, 0.0, 0.0, 1.0 });
        }
    }
    frame.swapchain_glyph_ns += io.nanoTimestamp() - swapchain_glyph_start_ns;
    const swapchain_submit_start_ns = io.nanoTimestamp();
    if (rt.g_widget_blur_frame) {
        c.sg_end_pass();
        rt.g_widget_blur.filter();
        var destination = std.mem.zeroes(c.sg_pass);
        if (shader_scene) |attachments| {
            destination.attachments = attachments;
        } else {
            destination.swapchain = c.sglue_swapchain();
        }
        destination.action.colors[0].load_action = c.SG_LOADACTION_DONTCARE;
        c.sg_begin_pass(&destination);
        c.sgl_draw_layer(2);
        // The blur layer ends with a panel scissor. Native UI on layer 1
        // can start drawing before the overlay sets its own clip.
        c.sg_apply_scissor_rect(0, 0, @intFromFloat(width), @intFromFloat(height), true);
    }
    c.sgl_draw_layer(1);
    c.sg_end_pass();
    if (shader_active and overlay_keyboard_owner != 0) {
        // Overlay geometry is known after Clay paints, including the scroll
        // offsets and clipping. Submit it before the scene's post passes.
        var surface: ?*ClaySurface = null;
        if (app.window_focused) {
            for (rt.g_overlay_surfaces[0..rt.g_overlay_surface_count]) |overlay| {
                if (overlay.owner_index != overlay_keyboard_owner) continue;
                surface = overlay;
                break;
            }
        }
        const u = &rt.g_post_chain.uniforms;
        const previous_rect = u.current_cursor;
        const previous_visible = u.cursor_visible;
        notePostShaderUiCaret(surface, height, shader_now_ns);
        if (app.config.cursor.trail.color == null) u.cursor_trail_color = u.cursor_color;
        if (rt.g_post_chain.backgroundActive() and
            (!std.meta.eql(previous_rect, u.current_cursor) or previous_visible != u.cursor_visible))
        {
            app.requestRedraw();
        }
    }
    if (shader_scene != null) rt.g_post_chain.run();
    if (cmd_ipc.hasPendingScreenshot(app)) {
        const frame_width: usize = @intFromFloat(width);
        const frame_height: usize = @intFromFloat(height);
        const pixels = app.allocator.alloc(u8, frame_width * frame_height * 4) catch null;
        if (pixels) |rgba| {
            defer app.allocator.free(rgba);
            const captured = c.hollow_capture_frame(rgba.ptr, @intCast(frame_width), @intCast(frame_height));
            // Premultiplied pixels over black: export opaque, as PNG alpha is straight.
            if (captured and rt.g_transparent_surface) {
                var i: usize = 3;
                while (i < rgba.len) : (i += 4) rgba[i] = 255;
            }
            cmd_ipc.finishScreenshot(app, if (captured) rgba else null, frame_width, frame_height);
        } else cmd_ipc.finishScreenshot(app, null, 0, 0);
    }
    c.sg_commit();
    app.startup_profile.finish();
    if (shader_notice.slice().len != 0) {
        if (app.lua) |*runtime| runtime.notifyError(shader_notice.slice());
    }
    frame.profile_rendered = true;
    frame.after_commit_ns = io.nanoTimestamp();
    const after_commit_ns = frame.after_commit_ns;
    if (frame.profile_start != null) frame.profile_active_wall = frame.profile_before_idle_ns + after_commit_ns - frame.busy_start_ns;
    frame.swapchain_submit_ns = after_commit_ns - swapchain_submit_start_ns;
    const frame_cap_fps = if (use_idle_frame_cap)
        app.config.idle_max_fps
    else
        app.config.max_fps;
    app.previous_frame_slow = after_commit_ns - frame.busy_start_ns > frameDeadlineNs(app);
    frame.frame_busy_recorded = true;
    sleepForFrameCap(app, frame_wake_generation, frame_start_ns, after_commit_ns, frame_cap_fps);
}

fn recordFrameTimings(frame: *FrameContext) void {
    const app = frame.app;
    const collect_perf = frame.collect_perf;
    const frame_start_ns = frame.frame_start_ns;
    const after_tick_ns = frame.after_tick_ns;
    const offscreen_start_ns = frame.offscreen_start_ns;
    const after_offscreen_ns = frame.after_offscreen_ns;
    const after_commit_ns = frame.after_commit_ns;
    const offscreen_terminal_ns = frame.offscreen_terminal_ns;
    const offscreen_bar_preraster_ns = frame.offscreen_bar_preraster_ns;
    const swapchain_panes_ns = frame.swapchain_panes_ns;
    const swapchain_ui_ns = frame.swapchain_ui_ns;
    const swapchain_glyph_ns = frame.swapchain_glyph_ns;
    const swapchain_submit_ns = frame.swapchain_submit_ns;
    if (collect_perf) {
        debug_timing.finishFrame();
        if (debug_timing.input_to_image_samples != g_logged_input_to_image_samples) {
            g_logged_input_to_image_samples = debug_timing.input_to_image_samples;
            std.log.info("kitty input->image {d:.1}ms", .{debug_timing.last_input_to_image_ms});
        }
        // ── Phase timing accumulation (logged every ~2 s) ─────────────────
        g_phase_accum_kitty_uploads += debug_timing.last_frame_kitty_uploads;
        g_phase_accum_kitty_upload_ms += debug_timing.last_frame_kitty_upload_ms;
        g_phase_accum_kitty_upload_bytes += debug_timing.last_frame_kitty_upload_bytes;
        g_phase_accum_active_read_bytes += debug_timing.active_read_bytes;
        g_phase_accum_active_pending_bytes += debug_timing.active_pending_bytes;
        g_phase_max_active_pending_bytes = @max(g_phase_max_active_pending_bytes, debug_timing.active_pending_bytes);
        if (debug_timing.active_interactive) g_phase_accum_interactive_frames += 1;
        g_phase_accum_tick_ns += after_tick_ns - frame_start_ns;
        g_phase_accum_offscreen_ns += after_offscreen_ns - offscreen_start_ns;
        g_phase_accum_swapchain_ns += after_commit_ns - after_offscreen_ns;
        g_phase_accum_offscreen_terminal_ns += offscreen_terminal_ns;
        g_phase_accum_offscreen_bar_preraster_ns += offscreen_bar_preraster_ns;
        g_phase_accum_swapchain_panes_ns += swapchain_panes_ns;
        g_phase_accum_swapchain_ui_ns += swapchain_ui_ns;
        g_phase_accum_swapchain_glyph_ns += swapchain_glyph_ns;
        g_phase_accum_swapchain_submit_ns += swapchain_submit_ns;
        g_phase_accum_pty_read_ms += debug_timing.last_frame_pty_read_ms;
        g_phase_accum_terminal_write_ms += debug_timing.last_frame_terminal_write_ms;
        g_phase_accum_renderstate_ms += debug_timing.last_frame_renderstate_ms;
        g_phase_accum_has_pending_ms += debug_timing.last_frame_has_pending_ms;
        g_phase_accum_sanitize_ms += debug_timing.last_frame_sanitize_ms;
        g_phase_accum_child_alive_ms += debug_timing.last_frame_child_alive_ms;
        g_phase_accum_encoder_sync_ms += debug_timing.last_frame_encoder_sync_ms;
        g_phase_accum_terminal_write_bytes += debug_timing.last_frame_terminal_write_bytes;
        g_phase_accum_terminal_write_chunks += debug_timing.last_frame_terminal_write_chunks;
        g_phase_sample_frames += 1;

        // Update per-frame last values for the debug overlay (no division needed).
        g_last_frame_tick_ms = @as(f32, @floatFromInt(after_tick_ns - frame_start_ns)) / 1_000_000.0;
        g_last_frame_offscreen_ms = @as(f32, @floatFromInt(after_offscreen_ns - offscreen_start_ns)) / 1_000_000.0;
        g_last_frame_swap_ms = @as(f32, @floatFromInt(after_commit_ns - after_offscreen_ns)) / 1_000_000.0;
        g_last_frame_queue_ms = @as(f32, @floatFromInt(g_frame_queue_ns)) / 1_000_000.0;
        g_last_frame_gpu_ms = @as(f32, @floatFromInt(g_frame_gpu_ns)) / 1_000_000.0;
        debug_timing.setRendererQueueDetailTimes(
            @as(f32, @floatFromInt(g_frame_pass1_ns)) / 1_000_000.0,
            @as(f32, @floatFromInt(g_frame_pass2_ns)) / 1_000_000.0,
        );
        debug_timing.setRendererPass2DetailTimes(
            @as(f32, @floatFromInt(g_frame_pass2_glyph_ns)) / 1_000_000.0,
            @as(f32, @floatFromInt(g_frame_pass2_decoration_ns)) / 1_000_000.0,
        );
        g_last_frame_offscreen_terminal_ms = @as(f32, @floatFromInt(offscreen_terminal_ns)) / 1_000_000.0;
        g_last_frame_offscreen_bar_preraster_ms = @as(f32, @floatFromInt(offscreen_bar_preraster_ns)) / 1_000_000.0;
        g_last_frame_swapchain_panes_ms = @as(f32, @floatFromInt(swapchain_panes_ns)) / 1_000_000.0;
        g_last_frame_swapchain_ui_ms = @as(f32, @floatFromInt(swapchain_ui_ns)) / 1_000_000.0;
        g_last_frame_swapchain_glyph_ms = @as(f32, @floatFromInt(swapchain_glyph_ns)) / 1_000_000.0;
        g_last_frame_swapchain_submit_ms = @as(f32, @floatFromInt(swapchain_submit_ns)) / 1_000_000.0;

        if (g_phase_last_log_ns == 0) g_phase_last_log_ns = frame_start_ns;
        if (frame_start_ns - g_phase_last_log_ns >= 2_000_000_000) {
            const n: f32 = @floatFromInt(@max(1, g_phase_sample_frames));
            const tick_ms = @as(f32, @floatFromInt(g_phase_accum_tick_ns)) / n / 1_000_000.0;
            const off_ms = @as(f32, @floatFromInt(g_phase_accum_offscreen_ns)) / n / 1_000_000.0;
            const swap_ms = @as(f32, @floatFromInt(g_phase_accum_swapchain_ns)) / n / 1_000_000.0;
            const off_term_ms = @as(f32, @floatFromInt(g_phase_accum_offscreen_terminal_ns)) / n / 1_000_000.0;
            const off_bar_ms = @as(f32, @floatFromInt(g_phase_accum_offscreen_bar_preraster_ns)) / n / 1_000_000.0;
            const swap_panes_ms = @as(f32, @floatFromInt(g_phase_accum_swapchain_panes_ns)) / n / 1_000_000.0;
            const swap_ui_ms = @as(f32, @floatFromInt(g_phase_accum_swapchain_ui_ns)) / n / 1_000_000.0;
            const swap_glyph_ms = @as(f32, @floatFromInt(g_phase_accum_swapchain_glyph_ns)) / n / 1_000_000.0;
            const swap_submit_ms = @as(f32, @floatFromInt(g_phase_accum_swapchain_submit_ns)) / n / 1_000_000.0;
            const queue_ms = @as(f32, @floatFromInt(g_phase_accum_queue_ns)) / n / 1_000_000.0;
            const draw_ms = @as(f32, @floatFromInt(g_phase_accum_gpu_ns)) / n / 1_000_000.0;
            const pass1_ms = @as(f32, @floatFromInt(g_phase_accum_pass1_ns)) / n / 1_000_000.0;
            const pass2_ms = @as(f32, @floatFromInt(g_phase_accum_pass2_ns)) / n / 1_000_000.0;
            const fps = n / 2.0; // 2-second window → fps = frames/2
            const dirty = g_phase_accum_dirty_frames;
            const clean = g_phase_accum_clean_frames;
            const rows_rendered = g_phase_accum_rows_rendered;
            const rows_skipped = g_phase_accum_rows_skipped;
            const cells = g_phase_accum_cells_visited;
            const gruns = g_phase_accum_glyph_runs;
            const bgrects = g_phase_accum_bg_rects;
            const atlas_fl = g_phase_accum_atlas_flushes;
            const direct_f = g_phase_accum_direct_frames;
            const cached_f = g_phase_accum_cached_frames;
            const full_dl = g_phase_accum_full_dl_frames;
            const true_dl = g_phase_accum_true_dl_frames;
            const stale_f = g_phase_accum_atlas_stale_frames;
            std.log.info(
                "frame phases (avg/{d:.0}f  fps={d:.1}): tick={d:.2}ms offscreen={d:.2}ms (term={d:.2}ms [queue={d:.2}ms p1={d:.2}ms p2={d:.2}ms draw={d:.2}ms] bars={d:.2}ms) swapchain={d:.2}ms (panes={d:.2}ms ui={d:.2}ms glyph={d:.2}ms submit={d:.2}ms)  dirty={d} clean={d}  dl full={d} true={d}  atlas_stale={d} atlas_fl={d}  rows r={d} s={d}  cells={d} gruns={d} bgrects={d}  mode direct={d} cached={d}",
                .{ n, fps, tick_ms, off_ms, off_term_ms, queue_ms, pass1_ms, pass2_ms, draw_ms, off_bar_ms, swap_ms, swap_panes_ms, swap_ui_ms, swap_glyph_ms, swap_submit_ms, dirty, clean, full_dl, true_dl, stale_f, atlas_fl, rows_rendered, rows_skipped, cells, gruns, bgrects, direct_f, cached_f },
            );
            std.log.info(
                "tick phases (avg): read={d:.2}ms write={d:.2}ms renderstate={d:.2}ms pending={d:.2}ms sanitize={d:.2}ms child={d:.2}ms encoder={d:.2}ms write_bytes={d:.0} chunks={d:.1}",
                .{
                    g_phase_accum_pty_read_ms / n,
                    g_phase_accum_terminal_write_ms / n,
                    g_phase_accum_renderstate_ms / n,
                    g_phase_accum_has_pending_ms / n,
                    g_phase_accum_sanitize_ms / n,
                    g_phase_accum_child_alive_ms / n,
                    g_phase_accum_encoder_sync_ms / n,
                    @as(f64, @floatFromInt(g_phase_accum_terminal_write_bytes)) / n,
                    @as(f64, @floatFromInt(g_phase_accum_terminal_write_chunks)) / n,
                },
            );
            g_phase_accum_tick_ns = 0;
            g_phase_accum_offscreen_ns = 0;
            g_phase_accum_swapchain_ns = 0;
            g_phase_accum_offscreen_terminal_ns = 0;
            g_phase_accum_offscreen_bar_preraster_ns = 0;
            g_phase_accum_swapchain_panes_ns = 0;
            g_phase_accum_swapchain_ui_ns = 0;
            g_phase_accum_swapchain_glyph_ns = 0;
            g_phase_accum_swapchain_submit_ns = 0;
            g_phase_accum_pty_read_ms = 0;
            g_phase_accum_terminal_write_ms = 0;
            g_phase_accum_renderstate_ms = 0;
            g_phase_accum_has_pending_ms = 0;
            g_phase_accum_sanitize_ms = 0;
            g_phase_accum_child_alive_ms = 0;
            g_phase_accum_encoder_sync_ms = 0;
            std.log.info(
                "active pty (2s): read={d:.2}MiB/s pending avg={d:.0}KiB max={d}KiB interactive_frames={d}/{d}  kitty uploads={d} upload={d:.2}ms total ({d:.2}ms each) data={d:.2}MiB  input->image last={d:.1}ms",
                .{
                    @as(f64, @floatFromInt(g_phase_accum_active_read_bytes)) / 2.0 / (1024.0 * 1024.0),
                    @as(f64, @floatFromInt(g_phase_accum_active_pending_bytes)) / @as(f64, n) / 1024.0,
                    g_phase_max_active_pending_bytes / 1024,
                    g_phase_accum_interactive_frames,
                    g_phase_sample_frames,
                    g_phase_accum_kitty_uploads,
                    g_phase_accum_kitty_upload_ms,
                    g_phase_accum_kitty_upload_ms / @as(f32, @floatFromInt(@max(1, g_phase_accum_kitty_uploads))),
                    @as(f64, @floatFromInt(g_phase_accum_kitty_upload_bytes)) / (1024.0 * 1024.0),
                    debug_timing.last_input_to_image_ms,
                },
            );
            g_phase_accum_terminal_write_bytes = 0;
            g_phase_accum_terminal_write_chunks = 0;
            g_phase_accum_kitty_uploads = 0;
            g_phase_accum_kitty_upload_ms = 0;
            g_phase_accum_kitty_upload_bytes = 0;
            g_phase_accum_active_read_bytes = 0;
            g_phase_accum_active_pending_bytes = 0;
            g_phase_max_active_pending_bytes = 0;
            g_phase_accum_interactive_frames = 0;
            g_phase_accum_queue_ns = 0;
            g_phase_accum_gpu_ns = 0;
            g_phase_accum_pass1_ns = 0;
            g_phase_accum_pass2_ns = 0;
            g_phase_accum_dirty_frames = 0;
            g_phase_accum_clean_frames = 0;
            g_phase_accum_rows_rendered = 0;
            g_phase_accum_rows_skipped = 0;
            g_phase_accum_cells_visited = 0;
            g_phase_accum_glyph_runs = 0;
            g_phase_accum_bg_rects = 0;
            g_phase_accum_atlas_flushes = 0;
            g_phase_accum_direct_frames = 0;
            g_phase_accum_cached_frames = 0;
            g_phase_accum_full_dl_frames = 0;
            g_phase_accum_true_dl_frames = 0;
            g_phase_accum_atlas_stale_frames = 0;
            g_phase_sample_frames = 0;
            g_phase_last_log_ns = frame_start_ns;
        }
    }

    rt.g_renderer_ready = true;

    if (!rt.g_gui_ready_fired) {
        rt.g_gui_ready_fired = true;
        app.fireGuiReady();
    }

    const window_title = app.windowTitleCString();
    updateWindowTitle(std.mem.span(@as([*:0]const u8, &window_title)));
}

pub fn defaultClearColor(app: *const App) [3]u8 {
    if (!app.config.terminal_theme.enabled) return .{ 18, 20, 28 };
    const bg = app.config.terminal_theme.background;
    return .{ bg.r, bg.g, bg.b };
}

fn updatePerfCounters(frame_start_ns: i128) void {
    if (g_last_frame_time_ns != 0) {
        const frame_delta = frame_start_ns - g_last_frame_time_ns;
        g_perf_accum_frame_ns += frame_delta;
        g_perf_accum_frames += 1;
        if (frame_delta > g_perf_window_max_frame_ns) {
            g_perf_window_max_frame_ns = frame_delta;
        }
    }

    if (g_last_perf_sample_ns == 0) g_last_perf_sample_ns = frame_start_ns;
    const sample_delta = frame_start_ns - g_last_perf_sample_ns;
    if (sample_delta >= std.time.ns_per_s / 4 and g_perf_accum_frames > 0) {
        const sample_seconds = @as(f32, @floatFromInt(sample_delta)) / @as(f32, @floatFromInt(std.time.ns_per_s));
        g_perf_fps = @as(f32, @floatFromInt(g_perf_accum_frames)) / sample_seconds;
        g_perf_frame_ms = (@as(f32, @floatFromInt(g_perf_accum_frame_ns)) / @as(f32, @floatFromInt(g_perf_accum_frames))) / @as(f32, @floatFromInt(std.time.ns_per_ms));
        g_perf_max_frame_ms = @as(f32, @floatFromInt(g_perf_window_max_frame_ns)) / @as(f32, @floatFromInt(std.time.ns_per_ms));
        g_last_perf_sample_ns = frame_start_ns;
        g_perf_accum_frame_ns = 0;
        g_perf_accum_frames = 0;
        g_perf_window_max_frame_ns = 0;
    }

    g_last_frame_time_ns = frame_start_ns;
}

fn drawDebugOverlay(app: *App, renderer: *FtRenderer, width: f32, height: f32) void {
    var runtime = app.ghostty;
    const pane = app.activePane();

    var rows: u16 = 0;
    var cols: u16 = 0;
    var scroll_total: u64 = 0;
    var scroll_offset: u64 = 0;
    var scroll_len: u64 = 0;
    if (runtime) |*ghostty_rt| {
        if (if (pane) |p| p.asTerminal() else null) |term| {
            cols = ghostty_rt.renderStateCols(term.render_state) orelse 0;
            rows = ghostty_rt.renderStateRows(term.render_state) orelse 0;
            if (ghostty_rt.terminalScrollbar(term.terminal)) |scrollbar| {
                scroll_total = scrollbar.total;
                scroll_offset = scrollbar.offset;
                scroll_len = scrollbar.len;
            }
        }
    }

    const render_mode: []const u8 = if (app.config.renderer_safe_mode) "safe-direct" else if (app.config.renderer_single_pane_direct and
        app.activePane() != null) "direct" else "cached";
    const dirty_count = g_phase_accum_dirty_frames;
    const clean_count = g_phase_accum_clean_frames;

    var lines: [23][128]u8 = undefined;
    const text0 = std.fmt.bufPrint(&lines[0], "fps {d:.1}  max {d:.2}ms", .{ g_perf_fps, g_perf_max_frame_ms }) catch "fps ?";
    const text1 = std.fmt.bufPrint(&lines[1], "avg {d:.2}ms", .{g_perf_frame_ms}) catch "frame ?";
    const text2 = std.fmt.bufPrint(&lines[2], "grid {d}x{d}", .{ cols, rows }) catch "grid ?";
    const text3 = std.fmt.bufPrint(&lines[3], "tabs {d} ws {d}", .{ app.tabCount(), mux_ops.workspaceCount(app) }) catch "tabs ?";
    const text4 = std.fmt.bufPrint(&lines[4], "scroll {d}/{d} vis {d}", .{ scroll_offset, scroll_total, scroll_len }) catch "scroll ?";
    const text5 = std.fmt.bufPrint(&lines[5], "frame #{d}", .{rt.g_frame_index}) catch "frame #?";
    const text6 = std.fmt.bufPrint(&lines[6], "mode {s}", .{render_mode}) catch "mode ?";
    const text7 = std.fmt.bufPrint(&lines[7], "dirty {d} clean {d}", .{ dirty_count, clean_count }) catch "dirty ?";
    const text8 = std.fmt.bufPrint(&lines[8], "rows r={d} s={d}", .{ g_phase_accum_rows_rendered, g_phase_accum_rows_skipped }) catch "rows ?";
    const text9 = std.fmt.bufPrint(&lines[9], "cells={d} gruns={d} bgrects={d}", .{ g_phase_accum_cells_visited, g_phase_accum_glyph_runs, g_phase_accum_bg_rects }) catch "cells ?";
    // Queue and draw are nested terminal details within offscreen.
    const text10 = std.fmt.bufPrint(&lines[10], "t={d:.2} off={d:.2}(q={d:.2} d={d:.2}) sw={d:.2}", .{
        g_last_frame_tick_ms,  g_last_frame_offscreen_ms,
        g_last_frame_queue_ms, g_last_frame_gpu_ms,
        g_last_frame_swap_ms,
    }) catch "timing ?";
    const text11 = std.fmt.bufPrint(&lines[11], "off term={d:.2} bars={d:.2}", .{
        g_last_frame_offscreen_terminal_ms,
        g_last_frame_offscreen_bar_preraster_ms,
    }) catch "off detail ?";
    const text12 = std.fmt.bufPrint(&lines[12], "q p1={d:.2} p2={d:.2}", .{ debug_timing.last_frame_pass1_ms, debug_timing.last_frame_pass2_ms }) catch "q detail ?";
    const text13 = std.fmt.bufPrint(&lines[13], "p2 g={d:.2} dec={d:.2}", .{ debug_timing.last_frame_pass2_glyph_ms, debug_timing.last_frame_pass2_decoration_ms }) catch "p2 detail ?";
    const text14 = std.fmt.bufPrint(&lines[14], "sw panes={d:.2} ui={d:.2} glyph={d:.2} sub={d:.2}", .{
        g_last_frame_swapchain_panes_ms,
        g_last_frame_swapchain_ui_ms,
        g_last_frame_swapchain_glyph_ms,
        g_last_frame_swapchain_submit_ms,
    }) catch "sw detail ?";
    const text15 = std.fmt.bufPrint(&lines[15], "tick rd={d:.2} wt={d:.2} rs={d:.2}", .{ debug_timing.last_frame_pty_read_ms, debug_timing.last_frame_terminal_write_ms, debug_timing.last_frame_renderstate_ms }) catch "tick detail ?";
    const text16 = std.fmt.bufPrint(&lines[16], "app cl={d:.2} pr={d:.2} ev={d:.2} htp={d:.2}", .{ debug_timing.last_frame_cleanup_ms, debug_timing.last_frame_prune_ms, debug_timing.last_frame_events_ms, debug_timing.last_frame_htp_ms }) catch "app detail ?";
    const text17 = std.fmt.bufPrint(&lines[17], "app rz={d:.2} ly={d:.2} tp={d:.2} ho={d:.2}", .{ debug_timing.last_frame_resize_ms, debug_timing.last_frame_layout_ms, debug_timing.last_frame_tick_panes_ms, debug_timing.last_frame_hover_ms }) catch "app detail 2 ?";
    const text18 = std.fmt.bufPrint(&lines[18], "tp ti={d:.2} cwd={d:.2} sb={d:.2} st={d:.2}", .{ debug_timing.last_frame_title_ms, debug_timing.last_frame_cwd_ms, debug_timing.last_frame_scrollbar_ms, debug_timing.last_frame_startup_ms }) catch "app detail 3 ?";
    const text19 = std.fmt.bufPrint(&lines[19], "wt bytes={d} chunks={d}", .{ debug_timing.last_frame_terminal_write_bytes, debug_timing.last_frame_terminal_write_chunks }) catch "wt shape ?";
    const text20 = std.fmt.bufPrint(&lines[20], "pty hp={d:.2} san={d:.2} ch={d:.2} enc={d:.2}", .{ debug_timing.last_frame_has_pending_ms, debug_timing.last_frame_sanitize_ms, debug_timing.last_frame_child_alive_ms, debug_timing.last_frame_encoder_sync_ms }) catch "pty detail ?";
    const text21 = std.fmt.bufPrint(&lines[21], "act pend={d}K rd={d}K bud={d:.2} poll={d:.2}{s}", .{
        debug_timing.active_pending_bytes / 1024,
        debug_timing.active_read_bytes / 1024,
        debug_timing.active_budget_ms,
        debug_timing.active_poll_ms,
        if (debug_timing.active_interactive) " int" else "",
    }) catch "act pty ?";
    const text22 = std.fmt.bufPrint(&lines[22], "kitty up={d} {d:.2}ms {d}K in->img={d:.1}ms", .{
        debug_timing.last_frame_kitty_uploads,
        debug_timing.last_frame_kitty_upload_ms,
        debug_timing.last_frame_kitty_upload_bytes / 1024,
        debug_timing.last_input_to_image_ms,
    }) catch "kitty ?";
    const overlay_lines = [_][]const u8{ text0, text1, text2, text3, text4, text5, text6, text7, text8, text9, text10, text11, text12, text13, text14, text15, text16, text17, text18, text19, text20, text21, text22 };

    const pad_x = renderer.cell_w * 0.75;
    const pad_y = renderer.cell_h * 0.5;
    if (!rt.g_native_debug.begin(width, height)) return;
    native_surface.Surface.open(0, .{
        .sizing = .{ .width = native_surface.fixed(width), .height = native_surface.fixed(height) },
        .padding = .{ .right = native_surface.edge(renderer.cell_w), .bottom = native_surface.edge(renderer.cell_h) },
        .childAlignment = .{ .x = clay.CLAY_ALIGN_X_RIGHT, .y = clay.CLAY_ALIGN_Y_BOTTOM },
    });
    native_surface.Surface.open(1, .{
        .sizing = .{ .width = native_surface.fit(), .height = native_surface.fit() },
        .layoutDirection = clay.CLAY_TOP_TO_BOTTOM,
        .padding = .{ .left = native_surface.edge(pad_x), .right = native_surface.edge(pad_x), .top = native_surface.edge(pad_y), .bottom = native_surface.edge(pad_y) },
    });
    for (overlay_lines, 0..) |line, i| {
        native_surface.Surface.open(@intCast(i + 2), .{ .sizing = .{
            .width = native_surface.fixed(@as(f32, @floatFromInt(countCodepoints(line))) * renderer.cell_w),
            .height = native_surface.fixed(renderer.cell_h),
        } });
        native_surface.Surface.close();
    }
    native_surface.Surface.close();
    native_surface.Surface.close();
    if (!rt.g_native_debug.end()) return;
    const panel = rt.g_native_debug.bounds(1);
    const panel_w = panel.width;
    const panel_h = panel.height;
    const panel_x = panel.x;
    const panel_y = panel.y;

    drawBorderRect(panel_x, panel_y, panel_w, panel_h, 20, 22, 29, 230);
    drawBorderRect(panel_x, panel_y, panel_w, 1.0, 122, 162, 247, 255);

    for (overlay_lines, 0..) |line, i| {
        const bounds = rt.g_native_debug.bounds(@intCast(i + 2));
        renderer.drawLabelFace(bounds.x, bounds.y, line, 220, 225, 238, if (i < 2) 1 else 0);
        c.sgl_load_default_pipeline();
    }
}
