const std = @import("std");
const io = @import("../io.zig");
const builtin = @import("builtin");
const c = @import("sokol_c");
const WindowHost = @import("window_host.zig").WindowHost;
const BackgroundImage = @import("background_image.zig").BackgroundImage;
const post_shader = @import("post_shader.zig");
const window_placement = if (builtin.os.tag == .windows) @import("window_placement_windows.zig") else struct {};
const icon_data = @import("icon_data");
const fastmem = @import("../fastmem.zig");
const App = @import("../app.zig").App;
const lua_mod = @import("../lua_bridge.zig");
const ghostty = @import("../term/ghostty.zig");
const bar = @import("../ui/bar.zig");
const ui_semantics = @import("../ui/semantics.zig");
const LayoutLeaf = @import("../mux.zig").LayoutLeaf;
const MAX_LAYOUT_LEAVES = @import("../mux.zig").MAX_LAYOUT_LEAVES;
const SplitNode = @import("../mux.zig").SplitNode;
const SplitDirection = @import("../mux.zig").SplitDirection;
const PaneBounds = @import("../mux.zig").PaneBounds;
const FtRenderer = @import("ft_renderer.zig").FtRenderer;
const terminal_render_app = @import("terminal_render_app.zig");
const terminal_render = @import("terminal_render.zig");
const FtRendererConfig = @import("font_config.zig").FtRendererConfig;
const Config = @import("../config.zig").Config;
const pane_cache = @import("pane_cache.zig");
const PaneCache = pane_cache.PaneCache;
const Pane = @import("../pane.zig").Pane;
const TerminalPane = @import("../term/terminal_pane.zig").TerminalPane;
const selection = @import("../selection.zig");
const scroll = @import("../app/scroll.zig");
const copy_mode = @import("../app/copy_mode.zig");
const quick_select = @import("../app/quick_select.zig");
const selection_mod = @import("../app/selection.zig");
const mux_ops = @import("../app/session_controller.zig");
const cmd_ipc = @import("../app/command_dispatcher.zig");
const input = @import("../app/input.zig");
const session_notice = @import("../session/notice.zig");
const dead_pane = @import("../session/dead_pane.zig");
const text_helpers = @import("../app/text_helpers.zig");
const debug_timing = @import("debug_timing.zig");
const app_profile = @import("app_profile.zig");
const rounded_border = @import("rounded_border.zig");
const text_width = @import("../text_width.zig");
const clay = @import("clay_c");
const ClaySurface = @import("../ui/clay_surface.zig").Surface;
const LuaPaneSurface = @import("../ui/lua_surface.zig").LuaSurface;

const LuaPanePrepare = struct {
    app: *App,
    renderer: *FtRenderer,
    surface: *LuaPaneSurface,
    viewport: LuaPaneSurface.Viewport,
    changed: bool = false,
};
var g_lua_pane_prepare: ?*LuaPanePrepare = null;
/// The window surface carries alpha. Decided once before the window opens.
var g_transparent_surface = false;
var g_requested_backdrop: ?Config.Background.Backdrop = null;
var g_backdrop_active = false;
var g_background_image: BackgroundImage = .{};
var g_post_chain: post_shader.Chain = .{};
var g_widget_blur: post_shader.WidgetBlur = .{};
var g_widget_blur_frame = false;
var g_widget_scene_pip: c.sgl_pipeline = .{ .id = 0 };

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

    const u = &g_post_chain.uniforms;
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
    g_post_chain.noteCursorStyle(style, state.cursor_visible);
}

fn notePostShaderCursor(r: [4]f32, fb_h: f32, now_ns: i128) void {
    // Ghostty's shader origin is the cursor's left +Y edge in fragment coordinates.
    const y = if (post_shader.y_is_down) r[1] + r[3] else fb_h - r[1];
    const rgb = g_post_chain.uniforms.cursor_color;
    g_post_chain.noteCursor(now_ns, .{ r[0], y, r[2], r[3] }, .{ rgb[0], rgb[1], rgb[2], 1 });
}

fn notePostShaderUiCaret(surface: ?*ClaySurface, fb_h: f32, now_ns: i128) void {
    if (surface) |tree| {
        for (tree.nodes[0..tree.len], 0..) |node, index| {
            if (!node.caret_focused or node.bg.a == 0) continue;
            const b = clay_paint.snap(tree.visibleBounds(index) orelse continue);
            if (b.width <= 0 or b.height <= 0) continue;
            g_post_chain.uniforms.cursor_color = .{ node.bg.r / 255, node.bg.g / 255, node.bg.b / 255 };
            g_post_chain.uniforms.cursor_text = .{ node.fg.r / 255, node.fg.g / 255, node.fg.b / 255 };
            notePostShaderCursor(.{ b.x, b.y, b.width, b.height }, fb_h, now_ns);
            g_post_chain.noteCursorStyle(.block, true);
            return;
        }
    }
    g_post_chain.uniforms.cursor_visible = false;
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
        if (g_button_press.target != null and g_button_press.target.? == .pane and
            g_button_press.target.?.pane == pane.id and !luaPanePointerBlocked(app, g_mouse_x, g_mouse_y))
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
    const saved_rect_pipeline = g_rect_pip;
    g_rect_pip = entry.cache.uiRectPipeline();
    defer g_rect_pip = saved_rect_pipeline;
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
const clay_paint = @import("../ui/clay_paint.zig");
var g_clay_surface: ClaySurface = .{};
var g_sidebar_clay: ClaySurface = .{};
var g_sidebar_bounds: ?ui_semantics.Bounds = null;
// Stable allocations: each lower overlay retains its Clay scroll/layout state
// and owns all text until the following pre-raster pass.
var g_clay_overlays: std.ArrayList(*ClaySurface) = .empty;
const clay_grid_debug = @import("../ui/clay_grid_debug.zig");
const native_surface = @import("../ui/native_surface.zig");
var g_native_bars: [2]native_surface.Surface = .{ .{}, .{} };
var g_native_debug: native_surface.Surface = .{};
const clay_inspector_input = @import("../ui/clay_inspector_input.zig");
var g_grid_debug: clay_grid_debug.GridDebug = .{};

fn prepareClaySurface(runtime: *lua_mod.Runtime) void {
    const ctx = g_widget_pre_raster_ctx orelse return;
    const area = ctx.menu_area orelse return;
    {
        const api = runtime.context.api;
        const state = runtime.state;
        const top = api.get_top(state);
        defer api.set_top(state, top);
        api.get_field(state, LUA_GLOBALSINDEX, "hollow");
        api.get_field(state, -1, "ui");
        api.create_table(state, 0, 4);
        inline for (.{ "x", "y", "width", "height" }) |field| {
            api.push_number(state, @floatFromInt(@field(area, field)));
            api.set_field(state, -2, field);
        }
        api.set_field(state, -2, "_menu_area");
        api.get_field(state, -1, "_menu_anchor_id");
        var len: usize = 0;
        if (api.to_lstring(state, -1, &len)) |ptr| {
            const bounds = findTopbarAnchor(ptr[0..len]);
            pop(api, state, 1);
            if (bounds) |rect| {
                api.create_table(state, 0, 4);
                inline for (.{ "x", "y", "width", "height" }) |field| {
                    api.push_number(state, @field(rect, field));
                    api.set_field(state, -2, field);
                }
            } else {
                api.push_boolean(state, 0);
            }
            api.set_field(state, -2, "_menu_anchor_bounds");
        }
    }
    g_clay_surface.prepare(runtime, ctx.renderer, c.sapp_widthf(), c.sapp_heightf());
    prepareSidebarClaySurface(runtime, ctx.renderer, c.sapp_widthf(), c.sapp_heightf());
    prepareLowerClayOverlays(runtime, ctx.renderer, c.sapp_widthf(), c.sapp_heightf());
    g_grid_debug.sync(runtime);
    syncInspectorWidth(runtime);
    // Both inspectors dock on the right edge; the grid one takes precedence.
    if (g_grid_debug.enabled) g_clay_surface.debug = false;
    // Inspector labels are produced during the swapchain pass, after the atlas flush.
    if (g_grid_debug.enabled or (g_clay_surface.active and g_clay_surface.debug))
        ctx.renderer.preRasterizeUiLabel(&clay_grid_debug.inspector_glyphs, false);
}

// The edge sidebar owns its Clay context independently of the overlay stack.
// Snapshot and pre-rasterize it before drawing, just like the other surfaces.
fn prepareSidebarClaySurface(runtime: *lua_mod.Runtime, renderer: *FtRenderer, width: f32, height: f32) void {
    if (g_sidebar_clay.runtime_generation != runtime.generation) {
        g_sidebar_clay.deinit();
        g_sidebar_clay = .{ .runtime_generation = runtime.generation };
    }
    const api = runtime.context.api;
    const state = runtime.state;
    const saved_top = api.get_top(state);
    defer api.set_top(state, saved_top);
    api.get_field(state, LUA_GLOBALSINDEX, "hollow");
    api.get_field(state, -1, "ui");
    const ui_idx = absoluteIndex(api, state, -1);
    api.get_field(state, ui_idx, "_sidebar_layout_prepare");
    if (@as(LuaType, @fromBackingInt(@intCast(api.value_type(state, -1)))) != .function) {
        g_sidebar_clay.active = false;
        return;
    }
    api.push_number(state, width);
    api.push_number(state, height);
    api.push_number(state, renderer.ui_cell_w);
    api.push_number(state, renderer.ui_cell_h);
    if (api.pcall(state, 4, 0, 0) != 0) {
        g_sidebar_clay.active = false;
        return;
    }

    api.get_field(state, ui_idx, "_sidebar_layout_revision");
    const revision = if (api.value_type(state, -1) == @backingInt(LuaType.number)) api.to_number(state, -1) else 0;
    pop(api, state, 1);
    api.get_field(state, ui_idx, "_sidebar_layout_surface_id");
    const surface_id = if (api.value_type(state, -1) == @backingInt(LuaType.number)) api.to_number(state, -1) else 0;
    pop(api, state, 1);
    api.get_field(state, ui_idx, "_sidebar_layout_tree");
    g_sidebar_clay.prepareSnapshot(runtime, renderer, -1, revision, surface_id);
}

fn prepareLowerClayOverlays(runtime: *lua_mod.Runtime, renderer: anytype, width: f32, height: f32) void {
    const count = if (g_clay_surface.active) g_clay_surface.owner_index else 0;
    const lower_count = count -| 1;
    // Painted-surface pointers must not outlive retired surfaces.
    g_overlay_surface_count = 0;
    while (g_clay_overlays.items.len > lower_count) {
        const retired = g_clay_overlays.pop().?;
        retired.deinit();
        std.heap.page_allocator.destroy(retired);
    }
    while (g_clay_overlays.items.len < lower_count) {
        const surface = std.heap.page_allocator.create(ClaySurface) catch return;
        surface.* = .{};
        g_clay_overlays.append(std.heap.page_allocator, surface) catch {
            std.heap.page_allocator.destroy(surface);
            return;
        };
    }
    for (g_clay_overlays.items, 1..) |surface, index| {
        surface.active = false;
        surface.prepareOverlay(runtime, renderer, width, height, index);
    }
    // Restore Lua's active callback target after selecting the lower entries.
    if (count > 0) {
        const api = runtime.context.api;
        const state = runtime.state;
        const top = api.get_top(state);
        defer api.set_top(state, top);
        api.get_field(state, LUA_GLOBALSINDEX, "hollow");
        api.get_field(state, -1, "ui");
        api.get_field(state, -1, "_layout_prepare_overlay");
        const ui_cw = if (@hasField(@TypeOf(renderer.*), "ui_cell_w")) renderer.ui_cell_w else renderer.cell_w;
        const ui_ch = if (@hasField(@TypeOf(renderer.*), "ui_cell_h")) renderer.ui_cell_h else renderer.cell_h;
        api.push_number(state, @floatFromInt(count));
        api.push_number(state, width);
        api.push_number(state, height);
        api.push_number(state, ui_cw);
        api.push_number(state, ui_ch);
        api.push_number(state, renderer.cell_w);
        api.push_number(state, renderer.cell_h);
        if (api.pcall(state, 7, 0, 0) != 0) std.log.err("Clay active overlay restore failed", .{});
    }
}

test "stacked Clay overlays retain separate trees and pre-rasterize every surface" {
    var cfg = @import("../config.zig").Config.init(std.testing.allocator);
    defer cfg.deinit();
    var runtime = try lua_mod.Runtime.init(std.testing.allocator, &cfg);
    defer runtime.deinit();
    try runtime.runString(
        \\local ui = {}
        \\hollow = {ui = ui}
        \\local function publish(index)
        \\  ui._layout_owner = index
        \\  ui._layout_surface_id = index
        \\  ui._layout_revision = index
        \\  ui._layout_tree = {{kind = 2, text = index == 1 and 'modal' or 'toast'}}
        \\end
        \\ui._layout_prepare = function() publish(2) end
        \\ui._layout_prepare_overlay = publish
    );
    const MockRenderer = struct {
        cell_w: f32 = 10,
        cell_h: f32 = 20,
        modal: bool = false,
        toast: bool = false,

        pub fn preRasterizeLabelFace(self: *@This(), text: []const u8, _: u8) void {
            if (std.mem.eql(u8, text, "modal")) self.modal = true;
            if (std.mem.eql(u8, text, "toast")) self.toast = true;
        }
    };
    var renderer = MockRenderer{};
    defer {
        for (g_clay_overlays.items) |surface| {
            surface.deinit();
            std.heap.page_allocator.destroy(surface);
        }
        g_clay_overlays.deinit(std.heap.page_allocator);
        g_clay_overlays = .empty;
        g_clay_surface.deinit();
        g_clay_surface = .{};
    }
    const top = runtime.context.api.get_top(runtime.state);
    g_clay_surface.prepare(&runtime, &renderer, 400, 300);
    prepareLowerClayOverlays(&runtime, &renderer, 400, 300);
    try std.testing.expect(renderer.modal and renderer.toast);
    try std.testing.expectEqual(top, runtime.context.api.get_top(runtime.state));
    try std.testing.expectEqual(@as(usize, 1), g_clay_overlays.items.len);
    const lower = g_clay_overlays.items[0];
    try std.testing.expect(lower.active and g_clay_surface.active);
    try std.testing.expect(lower.context != g_clay_surface.context);
    try std.testing.expectEqual(@as(usize, 1), lower.owner_index);
    try std.testing.expectEqual(@as(usize, 2), g_clay_surface.owner_index);
    try std.testing.expectEqualStrings("modal", lower.nodes[0].text.chars[0..5]);
    try std.testing.expectEqualStrings("toast", g_clay_surface.nodes[0].text.chars[0..5]);
    try std.testing.expect(lower.layout(400, 300, 10, 20, 0).length > 0);
    try std.testing.expect(g_clay_surface.layout(400, 300, 10, 20, 0).length > 0);
    try runtime.runString("assert(hollow.ui._layout_owner == 2)");
}

/// True while the inspector panel's left edge is being dragged.
var g_inspector_resizing = false;
/// Set by a drag so the next Lua sync publishes the new width.
var g_inspector_width_dirty = false;

/// `hollow.ui._layout_debug_width` drives the inspector panel width; drags and
/// clamping are written back so Lua always reads the applied width.
fn syncInspectorWidth(runtime: *lua_mod.Runtime) void {
    const api = runtime.context.api;
    const state = runtime.state;
    const top = api.get_top(state);
    defer api.set_top(state, top);
    api.get_field(state, LUA_GLOBALSINDEX, "hollow");
    if (api.value_type(state, -1) != @backingInt(LuaType.table)) return;
    api.get_field(state, -1, "ui");
    if (api.value_type(state, -1) != @backingInt(LuaType.table)) return;
    const ui_idx = lua_mod.absoluteIndex(api, state, -1);
    var applied = clay_inspector_input.width();
    if (!g_inspector_width_dirty) {
        api.get_field(state, ui_idx, "_layout_debug_width");
        const requested: f32 = if (api.value_type(state, -1) == @backingInt(LuaType.number)) @floatCast(api.to_number(state, -1)) else clay_inspector_input.default_width;
        applied = clay_inspector_input.setWidth(requested, c.sapp_widthf());
        if (applied == requested) return;
    }
    g_inspector_width_dirty = false;
    api.push_number(state, applied);
    api.set_field(state, ui_idx, "_layout_debug_width");
}

/// Window area of the inspector that currently owns the panel, if any.
fn activeInspectorArea() ?clay_inspector_input.Rect {
    if (g_grid_debug.enabled) return .{ .width = c.sapp_widthf(), .height = c.sapp_heightf() };
    if (g_clay_surface.active and g_clay_surface.debug) return g_clay_surface.area;
    return null;
}

/// Dragging the panel's left edge resizes the inspector.
fn inspectorResizeEvent(app: *App, event: c.sapp_event) bool {
    const area = activeInspectorArea() orelse {
        g_inspector_resizing = false;
        return false;
    };
    switch (event.type) {
        c.SAPP_EVENTTYPE_MOUSE_DOWN => {
            if (event.mouse_button != c.SAPP_MOUSEBUTTON_LEFT or !clay_inspector_input.nearEdge(area, event.mouse_x, event.mouse_y)) return false;
            g_inspector_resizing = true;
        },
        c.SAPP_EVENTTYPE_MOUSE_MOVE => {
            if (g_inspector_resizing) {
                _ = clay_inspector_input.setWidth(area.x + area.width - event.mouse_x, area.width);
                g_inspector_width_dirty = true;
                app.requestRedraw();
            } else if (!clay_inspector_input.nearEdge(area, event.mouse_x, event.mouse_y)) return false;
        },
        c.SAPP_EVENTTYPE_MOUSE_UP => {
            if (!g_inspector_resizing or event.mouse_button != c.SAPP_MOUSEBUTTON_LEFT) return false;
            g_inspector_resizing = false;
        },
        else => return false,
    }
    g_mouse_x = event.mouse_x;
    g_mouse_y = event.mouse_y;
    setMouseCursorHidden(false);
    setMouseCursor(c.SAPP_MOUSECURSOR_RESIZE_EW);
    c.sapp_consume_event();
    return true;
}

fn clayMeasureTextCallback(chars: [*c]const u8, length: i32, bold: bool, mono: bool, user_data: ?*anyopaque) callconv(.c) clay.HollowClayTextMetrics {
    const renderer: *FtRenderer = @ptrCast(@alignCast(user_data orelse return .{ .width = 0, .height = 0 }));
    const len: usize = if (length > 0) @intCast(length) else 0;
    const text: []const u8 = if (len > 0 and chars != null) chars[0..len] else "";
    const m = renderer.measureLabelStyled(text, bold, mono);
    return .{ .width = m.width, .height = m.height };
}

/// Clay inspector over the window's bars, sidebar and pane layout.
fn drawGridDebug(app: *App, renderer: *FtRenderer, width: f32, height: f32) void {
    if (!g_grid_debug.enabled) return;
    g_grid_debug.collect(app, width, height, renderer.ui_cell_w);
    g_grid_debug.setMeasureText(clayMeasureTextCallback, renderer, renderer.font_generation);
    const commands = g_grid_debug.layout(width, height, renderer.ui_cell_w, renderer.ui_cell_h, @floatCast(c.sapp_frame_duration()));
    paintClayCommands(renderer, commands, 0, 0, .{ .x = 0, .y = 0, .width = width, .height = height }, null, 1);
}

fn gridDebugEvent(app: *App, event: c.sapp_event) bool {
    if (!g_grid_debug.enabled) return false;
    const area: clay_inspector_input.Rect = .{ .width = c.sapp_widthf(), .height = c.sapp_heightf() };
    const consumed = switch (event.type) {
        c.SAPP_EVENTTYPE_MOUSE_MOVE => g_grid_debug.pointer(.move, event.mouse_x, event.mouse_y, 0, area),
        c.SAPP_EVENTTYPE_MOUSE_DOWN => event.mouse_button == c.SAPP_MOUSEBUTTON_LEFT and g_grid_debug.pointer(.down, event.mouse_x, event.mouse_y, 0, area),
        c.SAPP_EVENTTYPE_MOUSE_UP => event.mouse_button == c.SAPP_MOUSEBUTTON_LEFT and g_grid_debug.pointer(.up, event.mouse_x, event.mouse_y, 0, area),
        c.SAPP_EVENTTYPE_MOUSE_SCROLL => g_grid_debug.pointer(.scroll, event.mouse_x, event.mouse_y, event.scroll_y, area),
        else => return false,
    };
    app.requestRedraw();
    if (!consumed) return false;
    setMouseCursorHidden(false);
    setMouseCursor(c.SAPP_MOUSECURSOR_ARROW);
    c.sapp_consume_event();
    return true;
}

/// Pointer input over the active surface's inspector panel goes to Clay
/// before the surface or the overlay owning it can claim it.
fn surfaceInspectorEvent(app: *App, event: c.sapp_event) bool {
    const surface = &g_clay_surface;
    if (!surface.active or !surface.debug) return false;
    const over = clay_inspector_input.inPanel(surface.area, event.mouse_x, event.mouse_y);
    const left = event.mouse_button == c.SAPP_MOUSEBUTTON_LEFT;
    switch (event.type) {
        c.SAPP_EVENTTYPE_MOUSE_MOVE => {},
        c.SAPP_EVENTTYPE_MOUSE_DOWN => if (over and left) surface.inspector_button.press(),
        c.SAPP_EVENTTYPE_MOUSE_UP => if (!(left and surface.inspector_button.release()) and !over) return false,
        c.SAPP_EVENTTYPE_MOUSE_SCROLL => if (over) {
            surface.scroll_y += event.scroll_y;
        },
        else => return false,
    }
    // Overlay layouts read the window pointer; standalone ones the local one.
    g_mouse_x = event.mouse_x;
    g_mouse_y = event.mouse_y;
    surface.mouse_x = event.mouse_x - surface.area.x;
    surface.mouse_y = event.mouse_y - surface.area.y;
    app.requestRedraw();
    if (!over and event.type != c.SAPP_EVENTTYPE_MOUSE_UP) return false;
    setMouseCursorHidden(false);
    setMouseCursor(c.SAPP_MOUSECURSOR_ARROW);
    c.sapp_consume_event();
    return true;
}

fn reportClayMeasurements(runtime: *lua_mod.Runtime, ui_idx: c_int, surface: *ClaySurface) void {
    const api = runtime.context.api;
    const state = runtime.state;
    const top = api.get_top(state);
    defer api.set_top(state, top);
    for (surface.nodes[0..surface.len], 0..) |node, index| {
        if (!node.measure or (!node.scroll and !node.scroll_x)) continue;
        const element = clay.hollow_clay_bounds(surface.context, &surface.nodes, @intCast(index));
        if (!element.found or node.id.length == 0) continue;
        api.get_field(state, ui_idx, "_layout_measure");
        if (api.value_type(state, -1) != @backingInt(lua_mod.LuaType.function)) {
            lua_mod.pop(api, state, 1);
            return;
        }
        api.push_number(state, surface.surface_id);
        api.push_lstring(state, node.id.chars, @intCast(node.id.length));
        api.push_number(state, element.boundingBox.width);
        api.push_number(state, element.boundingBox.height);
        if (api.pcall(state, 4, 0, 0) != 0) {
            std.log.err("Clay viewport measurement callback failed", .{});
            lua_mod.pop(api, state, 1);
        }
    }
}

fn clayChannel(value: f32) u8 {
    return @intFromFloat(std.math.clamp(value, 0, 255));
}

/// Framed overlay panel whose paint policy (full-bleed rows, subdued rounded
/// outline) applies while painting its Clay commands.
/// Paints one Clay command array translated by the offset and clipped to
/// `initial_clip`.
fn paintClayCommands(renderer: *FtRenderer, commands: clay.Clay_RenderCommandArray, offset_x: f32, offset_y: f32, initial_clip: clay.Clay_BoundingBox, panel_node: ?*const clay.HollowClayNode, panel_opacity: f32) void {
    // Failed layouts return a zeroed array with a null buffer.
    if (commands.length <= 0 or commands.internalArray == null) return;
    var clips: [34]clay.Clay_BoundingBox = undefined;
    clips[0] = initial_clip;
    c.sgl_scissor_rect(@intFromFloat(initial_clip.x), @intFromFloat(initial_clip.y), @intFromFloat(initial_clip.width), @intFromFloat(initial_clip.height), true);
    defer c.sgl_scissor_rect(0, 0, c.sapp_width(), c.sapp_height(), true);
    var depth: usize = 0;
    for (commands.internalArray[0..@intCast(commands.length)]) |command| {
        var b = command.boundingBox;
        b.x += offset_x;
        b.y += offset_y;
        const is_panel = if (panel_node) |p| command.userData == @as(?*anyopaque, @ptrCast(@constCast(p))) else false;
        switch (command.commandType) {
            clay.CLAY_RENDER_COMMAND_TYPE_RECTANGLE => {
                const rect = command.renderData.rectangle;
                const color = rect.backgroundColor;
                b = clay_paint.snap(b);
                const radius = rect.cornerRadius.topLeft;
                if (is_panel and panel_opacity < 1 and g_widget_blur_frame) {
                    queueWidgetBlur(b, radius, clips[depth]);
                }
                const alpha = if (is_panel) @round(color.a * panel_opacity) else color.a;
                drawRoundedRect(b.x, b.y, b.width, b.height, radius, clayChannel(color.r), clayChannel(color.g), clayChannel(color.b), clayChannel(alpha));
            },
            clay.CLAY_RENDER_COMMAND_TYPE_BORDER => {
                const border = command.renderData.border;
                const color = border.color;
                // Rounded legacy overlay chrome deliberately uses a subdued
                // outline. Preserve that paint policy for the Clay panel only,
                // not nested component borders or standalone surfaces.
                const alpha: u8 = if (is_panel and border.cornerRadius.topLeft > 0) 72 else clayChannel(color.a);
                b = clay_paint.snap(b);
                drawClayBorder(b, border, alpha);
            },
            clay.CLAY_RENDER_COMMAND_TYPE_TEXT => {
                const text = command.renderData.text;
                const color = text.textColor;
                if ((text.fontId >> 2) > 0) {
                    const node: *const clay.HollowClayNode = @ptrCast(@alignCast(command.userData orelse continue));
                    b.x += node.ink_offset;
                }
                if (text.stringContents.length > 0 and color.a > 0) {
                    renderer.drawLabelStyled(
                        b.x,
                        b.y,
                        text.stringContents.chars[0..@intCast(text.stringContents.length)],
                        clayChannel(color.r),
                        clayChannel(color.g),
                        clayChannel(color.b),
                        (text.fontId & 1) != 0,
                        (text.fontId & 2) != 0,
                    );
                }
                c.sgl_load_default_pipeline();
            },
            clay.CLAY_RENDER_COMMAND_TYPE_CUSTOM => {
                const node: *const clay.HollowClayNode = @ptrCast(@alignCast(command.renderData.custom.customData orelse continue));
                b = clay_paint.snap(b);
                drawRoundedRect(b.x, b.y, b.width, b.height, 4, 48, 58, 76, 255);
                drawRoundedRect(b.x, b.y, @round(b.width * node.value), b.height, 4, 136, 192, 208, 255);
            },
            clay.CLAY_RENDER_COMMAND_TYPE_SCISSOR_START => {
                if (depth + 1 >= clips.len) return;
                const previous = clips[depth];
                depth += 1;
                clips[depth] = clay_paint.scissorBounds(previous, clay_paint.snap(b), command.renderData.clip);
                const clip = clips[depth];
                c.sgl_scissor_rect(@intFromFloat(clip.x), @intFromFloat(clip.y), @intFromFloat(clip.width), @intFromFloat(clip.height), true);
            },
            clay.CLAY_RENDER_COMMAND_TYPE_SCISSOR_END => {
                depth -|= 1;
                const clip = clips[depth];
                c.sgl_scissor_rect(@intFromFloat(clip.x), @intFromFloat(clip.y), @intFromFloat(clip.width), @intFromFloat(clip.height), true);
            },
            else => {}, // Images and transitions are intentionally outside this prototype.
        }
    }
}

/// Strips a Lua layout surface namespace (`layout:<n>:`) so sidebar automation
/// sees the stable span ids authored in the sidebar render callback.
fn layoutLocalId(id: []const u8) []const u8 {
    const prefix = "layout:";
    if (!std.mem.startsWith(u8, id, prefix)) return id;
    const sep = std.mem.indexOfScalarPos(u8, id, prefix.len, ':') orelse return id;
    return id[sep + 1 ..];
}

test "sidebar semantic ids drop the layout surface namespace" {
    try std.testing.expectEqualStrings("row:one", layoutLocalId("layout:12:row:one"));
    try std.testing.expectEqualStrings("plain", layoutLocalId("plain"));
}

fn drawClaySurface(surface: *ClaySurface, renderer: *FtRenderer, width: f32, height: f32, offset_x: f32, offset_y: f32, sidebar: bool, pressed: ?usize, cfg: *const Config) void {
    if (!surface.active) return;
    surface.area = .{ .x = offset_x, .y = offset_y, .width = width, .height = height };
    const interactive = surface.owner_index > 0 or sidebar;
    if (interactive) {
        surface.mouse_x = if (g_mouse_over_window) g_mouse_x - offset_x else -1;
        surface.mouse_y = if (g_mouse_over_window) g_mouse_y - offset_y else -1;
    }
    for (surface.nodes[0..surface.len]) |*node| {
        if (node.caret) node.radius = if (cfg.cursor.rounded) terminal_render.block_cursor_corner_radius else 0;
        if (!node.button_label) continue;
        node.center_ink = false;
        if (node.text.length <= 0 or node.wrap != clay.CLAY_TEXT_WRAP_NONE) continue;
        const text = node.text.chars[0..@intCast(node.text.length)];
        const cluster = text_width.next(text) orelse continue;
        if (cluster.len != text.len or cluster.width == 0 or text[0] <= ' ') continue;
        const ink = renderer.labelInkStyled(text, node.bold, node.mono) orelse continue;
        const cells = renderer.measureLabelStyled(text, node.bold, node.mono).width;
        const extra = @ceil(barLabelWidth(cells, ink) - cells);
        if (extra > 16382) continue;
        node.center_ink = true;
        node.ink_extra = @intFromFloat(extra);
        node.ink_offset = barLabelOffset(cells + extra, ink);
    }
    const press_ink = cfg.terminal_theme.foreground;
    clay.hollow_clay_set_pressed(surface.context, if (pressed) |index| @intCast(index) else -1, .{
        .r = @floatFromInt(press_ink.r),
        .g = @floatFromInt(press_ink.g),
        .b = @floatFromInt(press_ink.b),
        .a = 255,
    });
    surface.setMeasureText(clayMeasureTextCallback, renderer, renderer.font_generation);
    const commands = surface.layout(width, height, renderer.ui_cell_w, renderer.ui_cell_h, @floatCast(c.sapp_frame_duration()));
    const context = surface.context;
    const nodes = &surface.nodes;
    const framed = surface.frame.enabled;
    const panel_node: *const clay.HollowClayNode = &nodes[0];
    var panel = clay.hollow_clay_bounds(context, nodes, 0).boundingBox;
    panel.x += offset_x;
    panel.y += offset_y;
    var clip = clay_paint.snap(.{ .x = offset_x, .y = offset_y, .width = width, .height = height });
    // Paint clipping must not enable Clay's horizontal overflow sizing. The
    // inspector draws beside the panel, so it keeps the whole host clip.
    if (framed and !surface.debug) {
        const x = @max(offset_x, panel.x);
        const y = @max(offset_y, panel.y);
        clip = clay_paint.snap(.{
            .x = x,
            .y = y,
            .width = @max(0, @min(offset_x + width, panel.x + panel.width) - x),
            .height = @max(0, @min(offset_y + height, panel.y + panel.height) - y),
        });
    }
    const panel_opacity = if (surface.owner_index > 0 and !sidebar and g_widget_render_ctx != null)
        g_widget_render_ctx.?.app.config.widget_backdrop.opacity
    else
        1;
    paintClayCommands(renderer, commands, offset_x, offset_y, clip, if (interactive and framed) panel_node else null, panel_opacity);
    if (interactive) {
        for (0..surface.len) |index| {
            if (overlayScrollbar(surface, index)) |scrollbar| drawOverlayScrollbar(scrollbar);
        }
        if (g_widget_render_ctx) |ctx| {
            for (nodes[0..surface.len], 0..) |node, index| {
                if (index != 0 and !node.clickable) continue;
                // The sidebar panel itself is not a dialog.
                if (sidebar and index == 0) continue;
                if (node.id.length == 0) continue;
                const b = surface.visibleBounds(index) orelse continue;
                const label = if (node.label.length > 0) node.label.chars[0..@intCast(node.label.length)] else "";
                const role: ui_semantics.Role = if (index == 0) .dialog else if (node.list_item) .listitem else .button;
                const id = if (sidebar) layoutLocalId(surface.nodeId(index)) else surface.nodeId(index);
                ctx.app.appendUiSemanticNode(if (sidebar) .sidebar else .overlay, role, index != 0, id, label, .{ .x = b.x, .y = b.y, .width = b.width, .height = b.height });
            }
        }
    }
}

// A standalone Clay surface is modal. Never leak its pointer/keyboard input to PTYs.
fn claySurfaceEvent(app: *App, event: c.sapp_event) bool {
    if (!g_clay_surface.active or g_clay_surface.owner_index > 0) return false;
    switch (event.type) {
        c.SAPP_EVENTTYPE_MOUSE_MOVE => {
            g_mouse_x = event.mouse_x;
            g_mouse_y = event.mouse_y;
            g_clay_surface.mouse_x = event.mouse_x;
            g_clay_surface.mouse_y = event.mouse_y;
            if (g_button_press.target != null) app.requestRedraw();
            const hit = g_clay_surface.hitTest(.clickable, event.mouse_x, event.mouse_y);
            setTextSelectionCursor(if (hit) |index| (if (g_clay_surface.nodes[index].text_cursor) .ibeam else .hand) else .arrow);
        },
        c.SAPP_EVENTTYPE_MOUSE_DOWN, c.SAPP_EVENTTYPE_MOUSE_UP => {
            g_clay_surface.mouse_x = event.mouse_x;
            g_clay_surface.mouse_y = event.mouse_y;
            if (event.mouse_button == c.SAPP_MOUSEBUTTON_LEFT) {
                const down = event.type == c.SAPP_EVENTTYPE_MOUSE_DOWN;
                g_clay_surface.pointerButton(down, event.mouse_x, event.mouse_y);
                if (down) {
                    const id = g_clay_surface.pressed_id[0..g_clay_surface.pressed_len];
                    beginButtonPress(app, .{ .clay = g_clay_surface.surface_id }, id);
                }
            }
        },
        c.SAPP_EVENTTYPE_MOUSE_SCROLL => {
            g_clay_surface.mouse_x = event.mouse_x;
            g_clay_surface.mouse_y = event.mouse_y;
            g_clay_surface.scroll_y += event.scroll_y;
        },
        c.SAPP_EVENTTYPE_KEY_DOWN => {
            if (event.key_code == c.SAPP_KEYCODE_ESCAPE) g_clay_surface.close = true;
        },
        c.SAPP_EVENTTYPE_KEY_UP, c.SAPP_EVENTTYPE_CHAR => {},
        c.SAPP_EVENTTYPE_UNFOCUSED => {
            g_clay_surface.pressed_len = 0;
            return false;
        },
        else => return false,
    }
    setMouseCursorHidden(false);
    c.sapp_consume_event();
    return true;
}

fn enqueueQuickSelectInput(app: *App, value: quick_select.Input) void {
    if (!app.enqueueMouse(.{ .quick_select_input = value })) quick_select.disarmInput(app);
}

const LUA_GLOBALSINDEX: c_int = -10002;
const Api = lua_mod.Api;
const State = lua_mod.State;
const LuaType = lua_mod.LuaType;

fn readyTerminal(pane: *Pane) ?*TerminalPane {
    const term = pane.asTerminal() orelse return null;
    return if (term.renderHelpersReady()) term else null;
}

fn paneRenderHelpersReady(pane: *const Pane) bool {
    const term = pane.asTerminalConst() orelse return false;
    return term.renderHelpersReady();
}

fn paneSynchronizedOutputActive(pane: *const Pane) bool {
    const term = pane.asTerminalConst() orelse return false;
    return term.synchronized_output_active;
}

fn paneViewportScrollPending(pane: *const Pane) bool {
    const term = pane.asTerminalConst() orelse return false;
    return term.viewport_scroll_pending;
}

fn paneMouseTracking(pane: *const Pane) u32 {
    const term = pane.asTerminalConst() orelse return 0;
    return term.last_mouse_tracking;
}

const win32 = if (builtin.os.tag == .windows) struct {
    const HWND = *anyopaque;
    const LONG_PTR = isize;
    const LRESULT = isize;
    const WNDPROC = *const fn (hWnd: HWND, Msg: u32, wParam: usize, lParam: isize) callconv(.winapi) LRESULT;
    const RECT = extern struct {
        left: i32,
        top: i32,
        right: i32,
        bottom: i32,
    };
    const POINT = extern struct {
        x: i32,
        y: i32,
    };
    const MONITORINFO = extern struct {
        cbSize: u32,
        rcMonitor: RECT,
        rcWork: RECT,
        dwFlags: u32,
    };
    const MINMAXINFO = extern struct {
        ptReserved: POINT,
        ptMaxSize: POINT,
        ptMaxPosition: POINT,
        ptMinTrackSize: POINT,
        ptMaxTrackSize: POINT,
    };
    const MARGINS = extern struct {
        cxLeftWidth: i32,
        cxRightWidth: i32,
        cyTopHeight: i32,
        cyBottomHeight: i32,
    };
    const NCCALCSIZE_PARAMS = extern struct {
        rgrc: [3]RECT,
        lppos: ?*anyopaque,
    };

    const GWL_STYLE: c_int = -16;
    const GWLP_WNDPROC: c_int = -4;
    const WS_CAPTION: u32 = 0x00C00000;
    const WS_SYSMENU: u32 = 0x00080000;
    const WS_THICKFRAME: u32 = 0x00040000;
    const WS_MINIMIZEBOX: u32 = 0x00020000;
    const WS_MAXIMIZEBOX: u32 = 0x00010000;
    const WM_SIZE: u32 = 0x0005;
    const WM_NCCALCSIZE: u32 = 0x0083;
    const WM_NCHITTEST: u32 = 0x0084;
    const WM_NCACTIVATE: u32 = 0x0086;
    const WM_NCMOUSEMOVE: u32 = 0x00A0;
    const WM_NCLBUTTONDOWN: u32 = 0x00A1;
    const WM_NCLBUTTONUP: u32 = 0x00A2;
    const WM_NCLBUTTONDBLCLK: u32 = 0x00A3;
    const WM_MOUSEMOVE: u32 = 0x0200;
    const WM_LBUTTONUP: u32 = 0x0202;
    const WM_NCMOUSELEAVE: u32 = 0x02A2;
    const WM_DWMCOMPOSITIONCHANGED: u32 = 0x031E;
    const SIZE_RESTORED: usize = 0;
    const SIZE_MAXIMIZED: usize = 2;
    const TME_LEAVE: u32 = 0x00000002;
    const TME_NONCLIENT: u32 = 0x00000010;
    const DWMWA_BORDER_COLOR: u32 = 34;
    const DWMWA_CAPTION_COLOR: u32 = 35;
    const DWMWA_TEXT_COLOR: u32 = 36;
    const DWMWA_SYSTEMBACKDROP_TYPE: u32 = 38;
    const DWMWA_USE_IMMERSIVE_DARK_MODE: u32 = 20;
    const DWMWA_COLOR_DEFAULT: u32 = 0xFFFFFFFF;
    const DWMWA_COLOR_NONE: u32 = 0xFFFFFFFE;
    const MONITOR_DEFAULTTONEAREST: u32 = 0x00000002;
    const SWP_NOSIZE: u32 = 0x0001;
    const SWP_NOMOVE: u32 = 0x0002;
    const SWP_NOZORDER: u32 = 0x0004;
    const SWP_NOACTIVATE: u32 = 0x0010;
    const SWP_FRAMECHANGED: u32 = 0x0020;
    const HTCLIENT: usize = 1;
    const HTCAPTION: usize = 2;
    const HTMAXBUTTON: usize = 9;
    const HTLEFT: usize = 10;
    const HTRIGHT: usize = 11;
    const HTTOP: usize = 12;
    const HTTOPLEFT: usize = 13;
    const HTTOPRIGHT: usize = 14;
    const HTBOTTOM: usize = 15;
    const HTBOTTOMLEFT: usize = 16;
    const HTBOTTOMRIGHT: usize = 17;
    const SM_CXSIZEFRAME: c_int = 32;
    const SM_CYSIZEFRAME: c_int = 33;
    const SM_CXPADDEDBORDER: c_int = 92;
    const VK_RMENU: c_int = 0xA5;
    const TRACKMOUSEEVENT = extern struct {
        cbSize: u32,
        dwFlags: u32,
        hwndTrack: HWND,
        dwHoverTime: u32,
    };

    extern "user32" fn GetKeyState(nVirtKey: c_int) callconv(.c) i16;
    extern "user32" fn TrackMouseEvent(lpEventTrack: *TRACKMOUSEEVENT) callconv(.c) i32;
    extern "user32" fn GetWindowLongPtrW(hWnd: HWND, nIndex: c_int) callconv(.c) LONG_PTR;
    extern "user32" fn SetWindowLongPtrW(hWnd: HWND, nIndex: c_int, dwNewLong: LONG_PTR) callconv(.c) LONG_PTR;
    extern "user32" fn SetWindowPos(
        hWnd: HWND,
        hWndInsertAfter: ?HWND,
        X: c_int,
        Y: c_int,
        cx: c_int,
        cy: c_int,
        uFlags: u32,
    ) callconv(.c) i32;
    extern "user32" fn GetWindowRect(hWnd: HWND, lpRect: *RECT) callconv(.c) i32;
    extern "user32" fn GetClientRect(hWnd: HWND, lpRect: *RECT) callconv(.c) i32;
    extern "user32" fn ScreenToClient(hWnd: HWND, lpPoint: *POINT) callconv(.c) i32;
    extern "user32" fn GetSystemMetrics(nIndex: c_int) callconv(.c) c_int;
    extern "user32" fn IsIconic(hWnd: HWND) callconv(.c) i32;
    extern "user32" fn IsZoomed(hWnd: HWND) callconv(.c) i32;
    extern "user32" fn MonitorFromWindow(hWnd: HWND, dwFlags: u32) callconv(.c) ?*anyopaque;
    extern "user32" fn MonitorFromRect(lprc: *const RECT, dwFlags: u32) callconv(.c) ?*anyopaque;
    extern "user32" fn GetMonitorInfoW(hMonitor: ?*anyopaque, lpmi: *MONITORINFO) callconv(.c) i32;
    extern "user32" fn SetCapture(hWnd: HWND) callconv(.c) ?HWND;
    extern "user32" fn ReleaseCapture() callconv(.c) i32;
    extern "user32" fn SendMessageW(hWnd: HWND, Msg: u32, wParam: usize, lParam: isize) callconv(.c) isize;
    extern "user32" fn CallWindowProcW(lpPrevWndFunc: ?WNDPROC, hWnd: HWND, Msg: u32, wParam: usize, lParam: isize) callconv(.c) LRESULT;
    extern "user32" fn DefWindowProcW(hWnd: HWND, Msg: u32, wParam: usize, lParam: isize) callconv(.c) LRESULT;
    extern "user32" fn ShowWindow(hWnd: HWND, nCmdShow: c_int) callconv(.c) i32;
    const SW_HIDE: c_int = 0;
    extern "dwmapi" fn DwmExtendFrameIntoClientArea(hWnd: HWND, pMarInset: *const MARGINS) callconv(.c) i32;
    extern "dwmapi" fn DwmSetWindowAttribute(hwnd: HWND, dwAttribute: u32, pvAttribute: *const anyopaque, cbAttribute: u32) callconv(.c) i32;
    // winmm — multimedia timer resolution
    extern "winmm" fn timeBeginPeriod(uPeriod: c_uint) callconv(.c) c_uint;
    extern "winmm" fn timeEndPeriod(uPeriod: c_uint) callconv(.c) c_uint;

    fn rightAltDown() bool {
        return GetKeyState(VK_RMENU) < 0;
    }
} else struct {};
const WinLongPtr = if (builtin.os.tag == .windows) win32.LONG_PTR else isize;
const WinHwnd = if (builtin.os.tag == .windows) win32.HWND else *anyopaque;

var g_title_buf: [256]u8 = @splat(0);
var g_last_window_title: [256]u8 = @splat(0);
var g_renderer_ready = false;
var g_logged_first_frame = false;
var g_frame_index: usize = 0;
var g_ft_renderer: ?FtRenderer = null;
var g_gui_ready_fired = false;
var g_window_chrome_applied = false;
var g_prev_wnd_proc: WinLongPtr = 0;
var g_subclassed_hwnd: ?WinHwnd = null;
/// Set once custom chrome is active; `windowProc` then handles chrome messages.
var g_custom_chrome = false;
var g_nc_hover_max = false;
var g_nc_max_pressed = false;
var g_nc_tracking = false;
var g_window_iconified = false;
var g_restore_pending = false;
var g_render_state_colors_scratch: ghostty.RenderStateColors = undefined;
var g_swapchain_pass: c.sg_pass = std.mem.zeroes(c.sg_pass);
var g_ignore_resize_frames: usize = 0;
var g_last_frame_time_ns: i128 = 0;
var g_last_perf_sample_ns: i128 = 0;
var g_perf_accum_frame_ns: i128 = 0;
var g_perf_accum_frames: usize = 0;
var g_perf_fps: f32 = 0;
var g_perf_frame_ms: f32 = 0;
// Rolling max frame time: max delta seen across the current perf sample window.
var g_perf_window_max_frame_ns: i128 = 0;
// Worst-case frame time (ms) over the last completed sample window.
var g_perf_max_frame_ms: f32 = 0;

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
var g_drag_node: ?*SplitNode = null;
var g_floating_drag: ?FloatingDrag = null;
const layout_drag = @import("layout_drag.zig");
const pane_drop = @import("../mux/pane_drop.zig");
const dock_drop = @import("../mux/dock_drop.zig");
const color_math = @import("color_math.zig");
var g_layout_drag: ?layout_drag.Drag = null;
var g_layout_drag_escape_up = false;
const PaneDragHover = struct { pane: usize, tab: usize, hot: bool };
var g_pane_drag_hover: ?PaneDragHover = null;

const FloatingDrag = struct {
    const Grip = enum {
        move,
        left,
        right,
        bottom,
        top_left,
        top_right,
        bottom_left,
        bottom_right,

        fn cursor(self: Grip) c.sapp_mouse_cursor {
            return switch (self) {
                .move => c.SAPP_MOUSECURSOR_RESIZE_ALL,
                .left, .right => c.SAPP_MOUSECURSOR_RESIZE_EW,
                .bottom => c.SAPP_MOUSECURSOR_RESIZE_NS,
                .top_left, .bottom_right => c.SAPP_MOUSECURSOR_RESIZE_NWSE,
                .top_right, .bottom_left => c.SAPP_MOUSECURSOR_RESIZE_NESW,
            };
        }
    };

    pane_id: usize,
    grip: Grip,
    mouse_x: f32,
    mouse_y: f32,
    bounds: [4]f32,
    pill: bool = false,
    moved: bool = false,

    fn shouldMove(self: FloatingDrag, x: f32, y: f32, scale: f32) bool {
        return !self.pill or self.moved or @max(@abs(x - self.mouse_x), @abs(y - self.mouse_y)) >= 4 * scale;
    }

    fn movedBounds(self: FloatingDrag, dx: f32, dy: f32) [4]f32 {
        const x, const y, const width, const height = self.bounds;
        if (self.grip == .move) return .{
            std.math.clamp(x + dx, 0, @max(0, 1 - width)),
            std.math.clamp(y + dy, 0, @max(0, 1 - height)),
            width,
            height,
        };
        const left = switch (self.grip) {
            .left, .top_left, .bottom_left => std.math.clamp(x + dx, 0, @max(0, x + width - 0.2)),
            else => x,
        };
        const top = switch (self.grip) {
            .top_left, .top_right => std.math.clamp(y + dy, 0, @max(0, y + height - 0.15)),
            else => y,
        };
        const right = switch (self.grip) {
            .right, .top_right, .bottom_right => std.math.clamp(x + width + dx, @min(1, x + 0.2), 1),
            else => x + width,
        };
        const bottom = switch (self.grip) {
            .bottom, .bottom_left, .bottom_right => std.math.clamp(y + height + dy, @min(1, y + 0.15), 1),
            else => y + height,
        };
        return .{ left, top, right - left, bottom - top };
    }
};

fn floatingGrip(app: *App, x: f32, y: f32) ?struct { pane: *Pane, grip: FloatingDrag.Grip } {
    const mux = if (app.mux) |*m| m else return null;
    const tab = mux.activeTab() orelse return null;
    var buf: [MAX_LAYOUT_LEAVES]LayoutLeaf = undefined;
    const leaves = app.computeActiveLayout(&buf);
    var i = leaves.len;
    while (i > 0) {
        i -= 1;
        const leaf = leaves[i];
        const bounds = if (leaf.floating_frame) |frame| frame.bounds else leaf.bounds;
        const w: f32 = @floatFromInt(bounds.width);
        const h: f32 = @floatFromInt(bounds.height);
        const px = x - @as(f32, @floatFromInt(bounds.x));
        const py = y - @as(f32, @floatFromInt(bounds.y));
        if (px < 0 or px >= w or py < 0 or py >= h) continue;
        if (!leaf.pane.is_floating or leaf.pane == tab.maximized_pane) return null;
        const edge_x = @min(6, w * 0.2);
        const edge_y = @min(6, h * 0.2);
        const left = px < edge_x;
        const right = px >= w - edge_x;
        const grip: FloatingDrag.Grip = if (py < edge_y)
            (if (left) .top_left else if (right) .top_right else .move)
        else if (py >= h - edge_y)
            (if (left) .bottom_left else if (right) .bottom_right else .bottom)
        else if (left) .left else if (right) .right else return null;
        return .{ .pane = leaf.pane, .grip = grip };
    }
    return null;
}

fn updateFloatingDrag(app: *App, drag: FloatingDrag, x: f32, y: f32) void {
    const mux = if (app.mux) |*m| m else return;
    const tab = mux.activeTab() orelse return;
    const pane = app.findPaneById(drag.pane_id) orelse return;
    if (pane.is_hidden or !pane.is_floating or pane.floating_minimized != drag.pill or
        tab.maximized_pane == pane or !mux.activeTabContainsPane(pane)) return;
    const region = app.activeLayoutBounds();
    if (region.width == 0 or region.height == 0) return;
    const dx = (x - drag.mouse_x) / @as(f32, @floatFromInt(region.width));
    const dy = (y - drag.mouse_y) / @as(f32, @floatFromInt(region.height));
    const bx, const by, const w, const h = drag.movedBounds(dx, dy);
    if (drag.pill) {
        mux_ops.setFloatingPillPosition(app, pane, .{ .x = bx, .y = by });
        return;
    }
    if (@abs(pane.floating_x - bx) < 0.000001 and @abs(pane.floating_y - by) < 0.000001 and
        @abs(pane.floating_width - w) < 0.000001 and @abs(pane.floating_height - h) < 0.000001) return;
    @import("../app/session_controller.zig").setFloatingPaneBoundsById(app, pane.id, bx, by, w, h);
}

fn beginFloatingDrag(event: c.sapp_event, pane: *Pane, grip: FloatingDrag.Grip, pill_bounds: ?[4]f32) void {
    g_floating_drag = .{
        .pane_id = pane.id,
        .grip = grip,
        .mouse_x = event.mouse_x,
        .mouse_y = event.mouse_y,
        .bounds = pill_bounds orelse .{ pane.floating_x, pane.floating_y, pane.floating_width, pane.floating_height },
        .pill = pill_bounds != null,
    };
    g_mouse_button_down = null;
    g_scrollbar_hover_pane = null;
    g_terminal_pointer_mods = null;
    setMouseCursor(if (pill_bounds != null) c.SAPP_MOUSECURSOR_POINTING_HAND else grip.cursor());
    if (builtin.os.tag == .windows) {
        if (c.sapp_win32_get_hwnd()) |hwnd| _ = win32.SetCapture(@ptrCast(@constCast(hwnd)));
    }
    c.sapp_consume_event();
}

fn stopFloatingDrag() void {
    g_floating_drag = null;
    g_mouse_button_down = null;
    if (builtin.os.tag == .windows) _ = win32.ReleaseCapture();
}

fn layoutDragWorkspace(app: *App, drag: layout_drag.Drag) ?*@import("../mux.zig").Workspace {
    const mux = if (app.mux) |*m| m else return null;
    const ws = mux.activeWorkspace() orelse return null;
    if (ws.id != drag.workspace or ws.active_tab == null or ws.active_tab.?.id != drag.active_tab or !mux_ops.canArrangeWorkspace(ws)) return null;
    return ws;
}

const pane_drag_cursor = c.SAPP_MOUSECURSOR_RESIZE_ALL;

fn beginLayoutDrag(app: *App, event: c.sapp_event, tab_id: usize, pane_id: ?usize) void {
    const mux = if (app.mux) |*m| m else return;
    const ws = mux.activeWorkspace() orelse return;
    const active = ws.active_tab orelse return;
    if (!mux_ops.canArrangeWorkspace(ws)) return;
    g_layout_drag = .{ .workspace = ws.id, .tab = tab_id, .active_tab = active.id, .pane = pane_id, .x = event.mouse_x, .y = event.mouse_y };
    g_mouse_button_down = null;
    g_terminal_pointer_mods = null;
    g_scrollbar_hover_pane = null;
    if (pane_id != null) setMouseCursor(pane_drag_cursor);
    if (builtin.os.tag == .windows) {
        if (c.sapp_win32_get_hwnd()) |hwnd| _ = win32.SetCapture(@ptrCast(@constCast(hwnd)));
    }
    app.requestRedraw();
    c.sapp_consume_event();
}

fn stopLayoutDrag(app: *App) void {
    g_layout_drag = null;
    if (builtin.os.tag == .windows) _ = win32.ReleaseCapture();
    setMouseCursor(c.SAPP_MOUSECURSOR_ARROW);
    app.requestRedraw();
}

fn layoutDragBlocked(x: f32, y: f32) bool {
    return g_overlay_has_modal or hitTestOverlayWheel(x, y) != null;
}

fn topBarTabBounds(index: usize) ?ui_semantics.Bounds {
    const cache = &g_top_bar_cache;
    for (cache.hits[0..cache.hit_count]) |region| {
        if (region.tab_index == index) return .{ .x = region.x, .y = cache.y, .width = region.width, .height = cache.height };
    }
    return null;
}

fn updateLayoutDrag(app: *App, drag: *layout_drag.Drag, x: f32, y: f32, now: i128) void {
    drag.drop = null;
    drag.blocked = null;
    if (!drag.track(x, y, @max(1, c.sapp_dpi_scale()))) return;
    defer setMouseCursor(if (drag.canceled)
        c.SAPP_MOUSECURSOR_ARROW
    else if (drag.drop == null)
        c.SAPP_MOUSECURSOR_NOT_ALLOWED
    else if (drag.pane != null)
        pane_drag_cursor
    else
        c.SAPP_MOUSECURSOR_POINTING_HAND);
    const ws = layoutDragWorkspace(app, drag.*) orelse {
        drag.canceled = true;
        return;
    };
    if (layoutDragBlocked(x, y)) return;
    const source = ws.tabById(drag.tab) orelse return;
    const hit = topBarHitTest(app, x, y, c.sapp_widthf());
    const hovered_id = if (hit.tab_index) |index| barTabId(app, index) else null;
    if (drag.pane == null) {
        if (hit.surface != .top) return;
        // Include the gaps between visible tabs, but not controls or empty bar.
        const cache = &g_top_bar_cache;
        var first_x: f32 = std.math.inf(f32);
        var last_x: f32 = -std.math.inf(f32);
        var nearest: ?BarHit = null;
        var distance: f32 = std.math.inf(f32);
        var seen_index: ?usize = null;
        for (cache.hits[0..cache.hit_count]) |region| {
            const index = region.tab_index orelse continue;
            if (index == seen_index or region.width <= 0) continue;
            seen_index = index;
            first_x = @min(first_x, region.x);
            last_x = @max(last_x, region.x + region.width);
            const d = @abs(x - region.x - region.width / 2);
            if (d < distance) {
                distance = d;
                nearest = .{ .tab_index = index };
            }
        }
        const candidate = if (hovered_id != null) hit else nearest orelse return;
        if (x < first_x or x >= last_x or (hit.node_id != null and hovered_id == null)) return;
        const id = barTabId(app, candidate.tab_index.?) orelse return;
        const b = topBarTabBounds(candidate.tab_index.?) orelse return;
        const after = x >= b.x + b.width / 2;
        if (id != drag.tab) drag.drop = .{ .reorder = .{
            .id = id,
            .after = after,
            .marker = .{ .x = (if (after) b.x + b.width else b.x) - 1, .y = b.y + 2, .width = 3, .height = @max(0, b.height - 4) },
        } };
        return;
    }
    const mux = &app.mux.?;
    const pane = app.findPaneById(drag.pane.?) orelse return;
    const docked = mux.paneDock(pane) != null;
    const floating = pane_drop.floatingSource(source, pane);
    if (!docked and !floating and !pane_drop.eligible(source, pane)) return;
    if (hit.surface == .top) {
        if (drag.hover_tab != hovered_id) {
            drag.hover_tab = hovered_id;
            drag.hover_since = now;
        }
        if (hovered_id) |id| {
            const dest = ws.tabById(id) orelse return;
            if (dest.maximized_pane != null or dest.root_split == null) return;
            if (now - drag.hover_since >= 350 * std.time.ns_per_ms) drag.preview_tab = if (id == drag.tab) null else id;
            if (!docked and id != source.id and @import("../mux.zig").Mux.canMovePaneToTabRoot(dest)) {
                const marker = topBarTabBounds(hit.tab_index.?) orelse return;
                drag.drop = .{ .tab = .{ .id = id, .marker = marker } };
            }
        }
        return;
    }
    drag.hover_tab = null;
    if (drag.preview_tab == null) {
        const content = app.contentBounds();
        const scale = @max(1, c.sapp_dpi_scale());
        if (dock_drop.edgeAt(content, x, y, 32 * scale)) |edge| {
            const target: dock_drop.Target = .{ .edge = edge, .scope = dock_drop.scopeFor(mux, pane, drag.shift) };
            switch (dock_drop.status(mux, pane, target)) {
                .ok => if (dock_drop.preview(mux, pane, target, content, app.cell_width_px, app.cell_height_px)) |b| {
                    drag.drop = .{ .dock = .{ .edge = edge, .scope = target.scope, .marker = layout_drag.rect(b) } };
                },
                .occupied => drag.blocked = .{ .edge = edge, .marker = layout_drag.edgeBand(content, edge, 32 * scale) },
                .none => {},
            }
            if (drag.drop != null or drag.blocked != null) return;
        }
    }
    if (docked and !mux.canUndockToTab(pane)) return;
    const from: ?*@import("../mux.zig").Tab = if (docked) null else source;
    const dest = ws.tabById(drag.preview_tab orelse drag.tab) orelse return;
    const bounds = app.activeLayoutBounds();
    var buffer: [MAX_LAYOUT_LEAVES]LayoutLeaf = undefined;
    const leaves = app.layoutContentForTab(app.contentBounds(), dest, &buffer);
    var i = leaves.len;
    while (i > 0) {
        i -= 1;
        const leaf = leaves[i];
        // Target the tiled layout underneath floating panes, not the overlays.
        if (floating and leaf.pane.is_floating) continue;
        if (!layout_drag.contains(layout_drag.rect(leaf.bounds), x, y)) continue;
        if (app.mux.?.paneDock(leaf.pane) != null) return;
        const zone = pane_drop.zoneAt(leaf.bounds, x, y);
        _ = pane_drop.preview(from, pane, dest, leaf.pane, zone, bounds, app.cell_width_px, app.cell_height_px) orelse return;
        drag.drop = .{ .pane = .{ .id = leaf.pane.id, .tab = dest.id, .zone = zone, .marker = layout_drag.paneMarker(leaf.bounds, zone) } };
        return;
    }
    const marker = layout_drag.rect(bounds);
    if (floating and source == dest and layout_drag.contains(marker, x, y) and pane_drop.canTileWithoutTarget(source, pane)) {
        drag.drop = .{ .tile = .{ .marker = marker } };
    }
}

fn layoutDragEvent(app: *App, event: c.sapp_event) bool {
    if (g_layout_drag_escape_up and event.type == c.SAPP_EVENTTYPE_KEY_UP and event.key_code == c.SAPP_KEYCODE_ESCAPE) {
        g_layout_drag_escape_up = false;
        c.sapp_consume_event();
        return true;
    }
    const drag = if (g_layout_drag) |*value| value else return false;
    switch (event.type) {
        c.SAPP_EVENTTYPE_MOUSE_MOVE => {
            g_mouse_x = event.mouse_x;
            g_mouse_y = event.mouse_y;
            drag.shift = (event.modifiers & c.SAPP_MODIFIER_SHIFT) != 0;
            setMouseCursorHidden(false);
            updateLayoutDrag(app, drag, event.mouse_x, event.mouse_y, io.nanoTimestamp());
            app.requestRedraw();
        },
        c.SAPP_EVENTTYPE_MOUSE_UP => {
            if (event.mouse_button == c.SAPP_MOUSEBUTTON_LEFT) {
                g_mouse_x = event.mouse_x;
                g_mouse_y = event.mouse_y;
                drag.shift = (event.modifiers & c.SAPP_MODIFIER_SHIFT) != 0;
                updateLayoutDrag(app, drag, event.mouse_x, event.mouse_y, io.nanoTimestamp());
                const result = drag.*;
                stopLayoutDrag(app);
                if (!result.canceled) {
                    if (result.drop) |drop| {
                        switch (drop) {
                            .tab => |item| mux_ops.movePaneToTab(app, result.pane.?, item.id, .vertical, 0.5),
                            .pane => |item| mux_ops.dropTiledPane(app, result.tab, result.pane.?, item.tab, item.id, item.zone),
                            .tile => mux_ops.setPaneFloatingById(app, result.pane.?, false),
                            .dock => |item| mux_ops.dockPaneById(app, result.pane.?, item.edge, item.scope, null),
                            .reorder => |item| if (layoutDragWorkspace(app, result)) |ws| {
                                if (ws.reorderTab(result.tab, item.id, item.after)) {
                                    app.requestLayoutRefresh();
                                    app.emitLuaBuiltInEvent("term:tab_reordered", .{ .tab_id = result.tab });
                                }
                            },
                        }
                    } else if (result.pane == null and !result.started and layoutDragWorkspace(app, result) != null and !layoutDragBlocked(event.mouse_x, event.mouse_y)) {
                        const hit = updateBarHover(app, event.mouse_x, event.mouse_y, c.sapp_widthf(), event.modifiers);
                        if (hit.surface == .top and hit.close_tab_index == null) {
                            if (hit.tab_index) |index| {
                                if (barTabId(app, index) == result.tab) {
                                    if (hit.node_id) |id| {
                                        app.emitLuaBuiltInEvent("topbar:click", .{ .topbar_node = .{
                                            .id = id,
                                            .mods = ghosttyMods(event.modifiers),
                                            .shifted = false,
                                            .bounds = hit.bounds,
                                        } });
                                    } else {
                                        _ = app.enqueueMouse(.{ .switch_tab = index });
                                    }
                                }
                            }
                        }
                    }
                }
            }
        },
        c.SAPP_EVENTTYPE_KEY_DOWN, c.SAPP_EVENTTYPE_KEY_UP => {
            if (event.key_code == c.SAPP_KEYCODE_LEFT_SHIFT or event.key_code == c.SAPP_KEYCODE_RIGHT_SHIFT) {
                drag.shift = event.type == c.SAPP_EVENTTYPE_KEY_DOWN;
                updateLayoutDrag(app, drag, g_mouse_x, g_mouse_y, io.nanoTimestamp());
            } else {
                if (event.type != c.SAPP_EVENTTYPE_KEY_DOWN or event.key_code != c.SAPP_KEYCODE_ESCAPE) return false;
                drag.canceled = true;
                setMouseCursor(c.SAPP_MOUSECURSOR_ARROW);
                g_layout_drag_escape_up = true;
            }
            app.requestRedraw();
        },
        c.SAPP_EVENTTYPE_UNFOCUSED, c.SAPP_EVENTTYPE_ICONIFIED => {
            stopLayoutDrag(app);
            g_layout_drag_escape_up = false;
            g_skip_mouse_release = .left;
            return false;
        },
        c.SAPP_EVENTTYPE_MOUSE_DOWN, c.SAPP_EVENTTYPE_MOUSE_SCROLL => {},
        else => return false,
    }
    c.sapp_consume_event();
    return true;
}

/// Returns the active tab id when the pane can start a layout drag.
fn paneDragTab(app: *App, pane: *Pane) ?usize {
    const mux = if (app.mux) |*m| m else return null;
    const ws = mux.activeWorkspace() orelse return null;
    if (!mux_ops.canArrangeWorkspace(ws)) return null;
    const tab = ws.active_tab orelse return null;
    if (!pane_drop.eligible(tab, pane) and !pane_drop.floatingSource(tab, pane) and !mux.dockIsShown(pane)) return null;
    return tab.id;
}

fn paneDragHoverAt(app: *App, x: f32, y: f32) ?PaneDragHover {
    if (layoutDragBlocked(x, y)) return null;
    const mux = if (app.mux) |*m| m else return null;
    var buffer: [MAX_LAYOUT_LEAVES]LayoutLeaf = undefined;
    const leaves = app.computeActiveLayout(&buffer);
    const scale = @max(1, c.sapp_dpi_scale());
    var i = leaves.len;
    while (i > 0) {
        i -= 1;
        const leaf = leaves[i];
        if (!layout_drag.contains(layout_drag.rect(leaf.bounds), x, y)) continue;
        // A dock title strip is its drag handle.
        if (leaf.header > 0) return null;
        const tab = paneDragTab(app, leaf.pane) orelse return null;
        if (leaf.bounds.width < 20 or !layout_drag.contains(layout_drag.handleReveal(leaf.bounds, scale), x, y)) return null;
        const controls = if (g_ft_renderer) |*renderer| paneControls(app, renderer, leaves) else null;
        const h = paneControlGrip(controls, leaf.pane.id) orelse dock: {
            if (mux.paneDock(leaf.pane) == null) return null;
            break :dock layout_drag.dockHandle(leaf.bounds, scale);
        };
        if (layoutDragBlocked(h.x + h.width / 2, h.y + h.height / 2)) return null;
        return .{ .pane = leaf.pane.id, .tab = tab, .hot = layout_drag.contains(h, x, y) };
    }
    return null;
}

fn setPaneDragHover(app: *App, hover: ?PaneDragHover) void {
    if (std.meta.eql(g_pane_drag_hover, hover)) return;
    g_pane_drag_hover = hover;
    app.requestRedraw();
}

const pane_actions = @import("../app/context_menu.zig");
const pane_controls_mod = @import("../ui/pane_controls.zig");
const PaneControlButton = pane_controls_mod.Button;
const pane_control_hold_ns = 500 * std.time.ns_per_ms;
const pane_control_tooltip_delay_ns = 500 * std.time.ns_per_ms;

const PaneControlTarget = struct { pane: usize, button: usize, value: usize };
const PaneControlHover = struct { pane: usize, revision: u64, button: ?usize, target: ?PaneControlTarget };
const PaneControlPress = struct {
    target: PaneControlTarget,
    started: i128,
    layout_generation: u32,
    revision: u64,
    lua_generation: ?u64,
    canceled: bool = false,
};

var g_pane_control_hover: ?PaneControlHover = null;
var g_pane_control_press: ?PaneControlPress = null;
var g_pane_controls_hidden: ?usize = null;
var g_pane_controls_shift = false;
var g_pane_control_tooltip_at: ?i128 = null;

const PaneControls = struct {
    pane: usize,
    /// Buttons only; the grip sits immediately to the left.
    rect: ui_semantics.Bounds,
    grip: ?ui_semantics.Bounds,
    size: f32,
    first: usize,
    end: usize,
    indices: [pane_controls_mod.Settings.max_buttons]u8,
    buttons: []const PaneControlButton,
    revision: u64,

    fn buttonIndices(self: *const PaneControls) []const u8 {
        return self.indices[self.first..self.end];
    }

    fn buttonAt(self: PaneControls) ?usize {
        if (!layout_drag.contains(self.rect, g_mouse_x, g_mouse_y)) return null;
        const indices = self.buttonIndices();
        const slot: usize = @intFromFloat((g_mouse_x - self.rect.x) / self.size);
        return indices[@min(indices.len - 1, slot)];
    }

    fn targetAt(self: PaneControls, app: *App) ?PaneControlTarget {
        const button = self.buttonAt() orelse return null;
        return .{ .pane = self.pane, .button = button, .value = paneControlValue(app, self.pane, self.buttons[button]) orelse return null };
    }

    fn hover(self: PaneControls, app: *App) PaneControlHover {
        return .{ .pane = self.pane, .revision = self.revision, .button = self.buttonAt(), .target = self.targetAt(app) };
    }
};

fn paneControlGrip(controls: ?PaneControls, pane: usize) ?ui_semantics.Bounds {
    const strip = controls orelse return null;
    return if (strip.pane == pane) strip.grip else null;
}

/// Float and Zoom report 2 while active; they then show their alternate label and icon.
fn paneControlToggled(button: PaneControlButton, value: ?usize) bool {
    return switch (button.action) {
        .builtin => |action| (action == .float or action == .zoom) and value == 2,
        .callback => false,
    };
}

fn paneControlIcon(button: *const PaneControlButton, value: ?usize) []const u8 {
    return if (paneControlToggled(button.*, value) and button.alternate_icon.len != 0) button.alternate_icon.slice() else button.icon.slice();
}

fn paneControlValue(app: *App, pane: usize, button: PaneControlButton) ?usize {
    return switch (button.action) {
        .builtin => |action| pane_actions.query(app, pane, action),
        .callback => if (app.lua != null) pane_actions.query(app, pane, .target) else null,
    };
}

fn paneControls(app: *App, renderer: *FtRenderer, leaves: []const LayoutLeaf) ?PaneControls {
    const buttons = app.config.pane_controls.items();
    if (buttons.len == 0) return null;
    if (!g_mouse_over_window or !app.window_focused or g_mouse_cursor_hidden or
        g_pane_controls_shift or g_layout_drag != null or g_floating_drag != null or
        panePointerBlocked(app, g_mouse_x, g_mouse_y) or g_overlay_has_modal or
        g_menu_gesture.held != 0 or g_app_right_pane != null) return null;
    var i = leaves.len;
    while (i > 0) {
        i -= 1;
        const leaf = leaves[i];
        const bounds = layout_drag.rect(leaf.bounds);
        if (!layout_drag.contains(bounds, g_mouse_x, g_mouse_y)) continue;
        if (leaf.header > 0 or !leaf.pane.isTerminal() or leaf.pane.id == g_pane_controls_hidden) return null;
        const scale = @max(1, c.sapp_dpi_scale());
        const reveal = layout_drag.handleReveal(leaf.bounds, scale);
        if (!layout_drag.contains(reveal, g_mouse_x, g_mouse_y)) return null;
        // Context menus capture the pointer even outside their painted bounds.
        if (menuSurfaces(app) != null) return null;
        const right_inset = @max(9 * scale, @as(f32, @floatFromInt(scroll.paneScrollbarGutter(app, leaf.pane))) + 2 * scale);
        const size = @ceil(@max(18 * scale, renderer.ui_cell_h + scale));
        const height = @min(reveal.height, size);
        const grip_width: f32 = if (leaf.bounds.width >= 20 and paneDragTab(app, leaf.pane) != null) @ceil(size * 0.75) else 0;
        // Wider than tall so the glyphs breathe without growing the strip's height.
        const button_width = size + 6 * scale;
        const available = bounds.width - right_inset - 9 * scale - grip_width;
        var indices: [pane_controls_mod.Settings.max_buttons]u8 = undefined;
        const eligible = app.config.pane_controls.visibleButtonIndices(leaf.pane.is_floating, &indices).len;
        const count: usize = @intFromFloat(@min(@as(f32, @floatFromInt(eligible)), @max(0, @floor(available / button_width))));
        if (count == 0 or height < renderer.ui_cell_h) return null;
        const width = button_width * @as(f32, @floatFromInt(count));
        const rect: ui_semantics.Bounds = .{
            .x = bounds.x + bounds.width - right_inset - width,
            .y = bounds.y,
            .width = width,
            .height = height,
        };
        const strip_x = rect.x - grip_width;
        for (leaves[i + 1 ..]) |above| {
            const b = layout_drag.rect(above.bounds);
            if (b.x < rect.x + rect.width and b.x + b.width > strip_x and
                b.y < rect.y + rect.height and b.y + b.height > rect.y) return null;
        }
        return .{
            .pane = leaf.pane.id,
            .rect = rect,
            .grip = if (grip_width > 0) .{ .x = strip_x, .y = rect.y, .width = grip_width, .height = height } else null,
            .size = button_width,
            .first = eligible - count,
            .end = eligible,
            .indices = indices,
            .buttons = buttons,
            .revision = app.config.pane_controls.revision,
        };
    }
    return null;
}

fn probePaneControls(app: *App) ?PaneControls {
    const renderer = if (g_ft_renderer) |*value| value else return null;
    var buf: [MAX_LAYOUT_LEAVES]LayoutLeaf = undefined;
    return paneControls(app, renderer, app.computeActiveLayout(&buf));
}

fn updatePaneControlHover(app: *App) void {
    if (g_pane_controls_hidden != null) {
        const hit = if (g_mouse_over_window) app.hitTestVisiblePane(g_mouse_x, g_mouse_y) else null;
        if (hit == null or hit.?.pane.id != g_pane_controls_hidden) g_pane_controls_hidden = null;
    }
    const controls = if (g_mouse_button_down == null) probePaneControls(app) else null;
    const hover = if (controls) |value| value.hover(app) else null;
    if (g_pane_control_press) |*press| {
        if (hover == null or hover.?.revision != press.revision or
            !std.meta.eql(hover.?.target, @as(?PaneControlTarget, press.target))) press.canceled = true;
    }
    if (setPaneControlHover(hover, io.nanoTimestamp())) app.requestRedraw();
}

fn setPaneControlHover(hover: ?PaneControlHover, now: i128) bool {
    if (std.meta.eql(g_pane_control_hover, hover)) return false;
    g_pane_control_hover = hover;
    g_pane_control_tooltip_at = if (hover != null and hover.?.button != null) now + pane_control_tooltip_delay_ns else null;
    return true;
}

fn expirePaneControlPress(app: *App, now: i128) void {
    const press = if (g_pane_control_press) |*value| value else return;
    if (press.canceled or now - press.started < pane_control_hold_ns) return;
    press.canceled = true;
    g_pane_controls_hidden = press.target.pane;
    updatePaneControlHover(app);
    setTextSelectionCursor(.arrow);
}

fn renderPaneControls(app: *App, renderer: *FtRenderer, controls: PaneControls) void {
    const theme = app.config.terminal_theme;
    const rect = controls.rect;
    const scale = @max(1, c.sapp_dpi_scale());
    const hover = controls.buttonAt();
    // Opaque so terminal text never shows through, but barely tinted.
    const bg = color_math.mixColor(theme.background, theme.palette[4], 0.04);
    const strip_x = if (controls.grip) |grip| grip.x else rect.x;
    const strip_w = rect.x + rect.width - strip_x;
    drawRoundedRect(strip_x, rect.y, strip_w, rect.height, 4 * scale, bg.r, bg.g, bg.b, 255);
    drawBorderRect(strip_x, rect.y, strip_w, 4 * scale, bg.r, bg.g, bg.b, 255);
    if (controls.grip) |grip| {
        const hot = layout_drag.contains(grip, g_mouse_x, g_mouse_y);
        const fg = color_math.mixColor(bg, theme.foreground, if (hot) 0.85 else 0.35);
        drawCenteredUiIcon(renderer, grip, pane_control_grip_icon, fg);
    }
    for (controls.buttonIndices(), 0..) |i, slot| {
        const button = &controls.buttons[i];
        const left = rect.x + controls.size * @as(f32, @floatFromInt(slot));
        const value = paneControlValue(app, controls.pane, button.*);
        const enabled = value != null;
        const fg = color_math.mixColor(bg, theme.foreground, if (!enabled) 0.2 else if (hover == i) 0.92 else 0.42);
        if (enabled and hover == i) {
            const pressed = if (g_pane_control_press) |press| !press.canceled else false;
            drawRoundedRect(left + scale, rect.y + scale, controls.size - 2 * scale, rect.height - 2 * scale, 3 * scale, fg.r, fg.g, fg.b, if (pressed) 75 else 40);
        }
        drawCenteredUiIcon(renderer, .{ .x = left, .y = rect.y, .width = controls.size, .height = rect.height }, paneControlIcon(button, value), fg);
    }
    c.sgl_load_default_pipeline();
}

const pane_control_grip_icon = "\u{eb04}"; // nf-cod-gripper

fn drawCenteredUiIcon(renderer: *FtRenderer, box: ui_semantics.Bounds, text: []const u8, fg: ghostty.ColorRgb) void {
    const scale = @max(1, c.sapp_dpi_scale());
    var icon_buf: [64]u8 = undefined;
    const icon = fitUiLabel(renderer, text, false, @max(0, box.width - 4 * scale), &icon_buf);
    const ink = renderer.labelInkStyled(icon, false, false) orelse FtRenderer.LabelInk{ .left = 0, .right = renderer.ui_cell_w, .bottom = renderer.ui_cell_h };
    const x = @round(box.x + box.width / 2 - (ink.left + ink.right) / 2);
    const y = @round(box.y + box.height / 2 - (ink.top + ink.bottom) / 2);
    renderer.drawUiLabel(x, y, icon, fg.r, fg.g, fg.b, false);
}

const PaneTooltipCtx = struct {
    renderer: *FtRenderer,
    label: []const u8,
    action: []const u8,
    placement: ?ButtonTooltipPlacement,
};

var g_pane_tooltip_ctx: ?PaneTooltipCtx = null;

fn renderPaneControlTooltip(app: *App, renderer: *FtRenderer, controls: PaneControls, viewport: ?[2]f32) void {
    if (g_pane_control_tooltip_at != null or g_pane_control_press != null or
        controls.revision != app.config.pane_controls.revision) return;
    const runtime = if (app.lua) |*lua| lua else return;
    const hover = g_pane_control_hover orelse return;
    const index = hover.button orelse return;
    const slot = std.mem.indexOfScalar(u8, controls.buttonIndices(), @intCast(index)) orelse return;
    const button = &controls.buttons[index];
    const toggled = paneControlToggled(button.*, if (hover.target) |target| target.value else null);
    const label = if (toggled and button.alternate.len != 0)
        button.alternate.slice()
    else
        button.label.slice();
    g_pane_tooltip_ctx = .{
        .renderer = renderer,
        .label = label,
        .action = button.shortcut_action.slice(),
        .placement = if (viewport) |size| .{
            .viewport = size,
            .anchor = .{
                .x = controls.rect.x + @as(f32, @floatFromInt(slot)) * controls.size,
                .y = controls.rect.y,
                .width = controls.size,
                .height = controls.rect.height,
            },
            .allow_above = true,
        } else null,
    };
    defer g_pane_tooltip_ctx = null;
    runtime.withLockedState(void, paintPaneControlTooltip);
}

fn paintPaneControlTooltip(runtime: *lua_mod.Runtime) void {
    const ctx = g_pane_tooltip_ctx orelse return;
    const api = runtime.context.api;
    const state = runtime.state;
    const top = api.get_top(state);
    defer api.set_top(state, top);
    api.get_field(state, LUA_GLOBALSINDEX, "hollow");
    if (api.value_type(state, -1) != @backingInt(LuaType.table)) return;
    api.get_field(state, -1, "ui");
    if (api.value_type(state, -1) != @backingInt(LuaType.table)) return;
    api.get_field(state, -1, "_button_tooltip");
    if (api.value_type(state, -1) != @backingInt(LuaType.function)) return;
    api.push_lstring(state, ctx.label.ptr, ctx.label.len);
    if (ctx.action.len == 0) api.push_nil(state) else api.push_lstring(state, ctx.action.ptr, ctx.action.len);
    if (api.pcall(state, 2, 1, 0) != 0 or api.value_type(state, -1) != @backingInt(LuaType.table)) return;
    renderButtonTooltip(api, state, absoluteIndex(api, state, -1), ctx.renderer, ctx.placement);
}

fn chipWidth(renderer: *FtRenderer, label: []const u8) f32 {
    return renderer.measureUiLabel(label, false) + renderer.ui_cell_w * 2;
}

/// A chip centered in `m`, or null when the label does not fit.
fn centeredChip(renderer: *FtRenderer, m: ui_semantics.Bounds, label: []const u8) ?ui_semantics.Bounds {
    const w = chipWidth(renderer, label);
    if (w >= m.width or renderer.ui_cell_h >= m.height) return null;
    return .{ .x = m.x + (m.width - w) / 2, .y = m.y + (m.height - renderer.ui_cell_h) / 2, .width = w, .height = renderer.ui_cell_h };
}

fn drawDropChip(renderer: *FtRenderer, chip: ?ui_semantics.Bounds, label: []const u8, scale: f32, bg: ghostty.ColorRgb, fg: ghostty.ColorRgb) void {
    const b = chip orelse return;
    drawRoundedRect(b.x, b.y, b.width, b.height, 4 * scale, bg.r, bg.g, bg.b, 245);
    renderer.drawUiLabel(b.x + renderer.ui_cell_w, b.y, label, fg.r, fg.g, fg.b, false);
    c.sgl_load_default_pipeline();
}

/// Docks are colored by scope so global and workspace docks read apart.
fn dockColor(app: *const App, scope: @import("../mux.zig").DockScope, focused: bool) ghostty.ColorRgb {
    const cfg = &app.config;
    return switch (scope) {
        .global => if (focused) cfg.dock_global_active_color else cfg.dock_global_inactive_color,
        .workspace => if (focused) cfg.dock_active_color else cfg.dock_inactive_color,
    };
}

const DockHeaderItem = Config.DockHeader.Item;
const DockHeaderPart = struct { item: DockHeaderItem, x: f32, width: f32, cells: usize };

const DockHeader = struct {
    pane: *Pane,
    location: @import("../mux/mux.zig").Mux.DockLocation,
    rect: ui_semantics.Bounds,
    parts: [3 * Config.DockHeader.max_items]DockHeaderPart = undefined,
    len: usize = 0,

    fn add(self: *DockHeader, item: DockHeaderItem, x: f32, width: f32, cells: usize) void {
        self.parts[self.len] = .{ .item = item, .x = x, .width = width, .cells = cells };
        self.len += 1;
    }

    fn buttonAt(self: *const DockHeader, x: f32) ?DockHeaderItem {
        for (self.parts[0..self.len]) |part| {
            if (dockHeaderIsClickable(part.item) and x >= part.x and x < part.x + part.width) return part.item;
        }
        return null;
    }
};

const DockHeaderHover = struct { pane: usize, item: ?DockHeaderItem };
var g_dock_header_hover: ?DockHeaderHover = null;

fn dockHeaderIsButton(item: DockHeaderItem) bool {
    return switch (item) {
        .hide, .undock => true,
        .title, .scope, .edge => false,
    };
}

/// Clicking the scope label moves the dock to the other scope.
fn dockHeaderIsClickable(item: DockHeaderItem) bool {
    return dockHeaderIsButton(item) or item == .scope;
}

/// A pane's label, by the default tab label rules: its title, then its
/// foreground process, then the last part of its cwd.
fn paneLabel(pane: *const Pane, buf: []u8) []const u8 {
    if (pane.title.len > 0) return pane.title;
    if (pane.foreground_process) |process| if (process.len > 0) return process;
    const cwd = std.mem.trimEnd(u8, pane.cwd, "/\\");
    const base = cwd[if (std.mem.lastIndexOfAny(u8, cwd, "/\\")) |i| i + 1 else 0..];
    if (base.len > 0) return base;
    return std.fmt.bufPrint(buf, "Pane {d}", .{pane.id}) catch "Pane";
}

const floating_pill_icon = "\u{ea85}"; // Codicon terminal
const floating_pill_close_icon = "\u{eab8}"; // Codicon close

const PillTiling = struct {
    advance: f32 = 0,
    cross: f32 = 0,
    line_size: f32 = 0,

    fn place(self: *PillTiling, region: PaneBounds, width: f32, height: f32, position: ?Pane.PillPosition, settings: Config.FloatingPane.Pills, scale: f32) ui_semantics.Bounds {
        const area = layout_drag.rect(region);
        const w = @min(width, area.width);
        const h = @min(height, area.height);
        const x, const y = if (position) |p|
            .{ p.x * area.width, p.y * area.height }
        else blk: {
            const horizontal = settings.flow == .horizontal;
            const size = if (horizontal) w else h;
            const gap = settings.gap * scale;
            const span = if (horizontal) area.width else area.height;
            if (self.line_size > 0 and gap + self.advance + size + gap > span) {
                self.cross += self.line_size + gap;
                self.advance = 0;
                self.line_size = 0;
            }
            const dx = gap + if (horizontal) self.advance else self.cross;
            const dy = gap + if (horizontal) self.cross else self.advance;
            self.line_size = @max(self.line_size, if (horizontal) h else w);
            self.advance += size + gap;
            const right = settings.anchor == .bottom_right or settings.anchor == .top_right;
            const bottom = settings.anchor == .bottom_right or settings.anchor == .bottom_left;
            break :blk .{ if (right) area.width - w - dx else dx, if (bottom) area.height - h - dy else dy };
        };
        return .{
            .x = area.x + std.math.clamp(x, 0, area.width - w),
            .y = area.y + std.math.clamp(y, 0, area.height - h),
            .width = w,
            .height = h,
        };
    }
};

const FloatingPill = struct {
    pane: *Pane,
    rect: ui_semantics.Bounds,
    region: PaneBounds,

    fn closeBounds(self: FloatingPill, scale: f32) ui_semantics.Bounds {
        const size = @min(24 * scale, self.rect.height, self.rect.width);
        const inset = @min(6 * scale, self.rect.width - size);
        return .{
            .x = self.rect.x + self.rect.width - size - inset,
            .y = self.rect.y + (self.rect.height - size) / 2,
            .width = size,
            .height = size,
        };
    }

    fn normalizedBounds(self: FloatingPill) [4]f32 {
        const area = layout_drag.rect(self.region);
        return .{ (self.rect.x - area.x) / area.width, (self.rect.y - area.y) / area.height, self.rect.width / area.width, self.rect.height / area.height };
    }
};

const FloatingPillHover = struct { pane_id: usize, close: bool };
var g_floating_pill_hover: ?FloatingPillHover = null;

fn setFloatingPillHover(app: *App, hover: ?FloatingPillHover) void {
    if (std.meta.eql(g_floating_pill_hover, hover)) return;
    g_floating_pill_hover = hover;
    app.requestRedraw();
}

fn pillDirectionScore(direction: @import("../mux.zig").FocusDirection, from: ui_semantics.Bounds, to: ui_semantics.Bounds) [3]f32 {
    const dx = to.x + to.width / 2 - from.x - from.width / 2;
    const dy = to.y + to.height / 2 - from.y - from.height / 2;
    const advance, const across = switch (direction) {
        .left => .{ -dx, dy },
        .right => .{ dx, dy },
        .up => .{ -dy, dx },
        .down => .{ dy, dx },
    };
    // Prefer a pill in the requested half-plane. At the edge, wrap to
    // the opposite side, breaking ties by distance across that axis.
    if (advance < 0) return .{ 1, advance, @abs(across) };
    if (advance == 0) {
        // A single row or column can still be cycled using either axis.
        const along_line = if (direction == .left or direction == .up) -across else across;
        return .{ if (along_line > 0) 2 else 3, along_line, 0 };
    }
    return .{ 0, advance * advance + across * across, @abs(across) };
}

fn pillScoreLess(a: [3]f32, b: [3]f32) bool {
    for (a, b) |left, right| {
        if (left != right) return left < right;
    }
    return false;
}

fn visiblePaneFromPill(direction: @import("../mux.zig").FocusDirection, origin: ui_semantics.Bounds, leaves: []const LayoutLeaf, best: [3]f32) ?*Pane {
    var nearest: ?*Pane = null;
    var nearest_score = best;
    for (leaves) |leaf| {
        if (leaf.bounds.width == 0 or leaf.bounds.height == 0) continue;
        const score = pillDirectionScore(direction, origin, layout_drag.rect(leaf.bounds));
        if (score[0] != 0 or !pillScoreLess(score, nearest_score)) continue;
        nearest = leaf.pane;
        nearest_score = score;
    }
    return nearest;
}

const FloatingPills = struct {
    tab: *@import("../mux.zig").Tab,
    region: PaneBounds,
    index: usize = 0,
    tiling: PillTiling = .{},
    settings: Config.FloatingPane.Pills,
    scale: f32,

    fn init(app: *App) ?FloatingPills {
        const tab = if (app.mux) |*mux| mux.activeTab() orelse return null else return null;
        for (tab.panes.items) |pane| {
            if (tab.floatingPillPane(pane)) break;
        } else return null;
        return .{ .tab = tab, .region = app.activeLayoutBounds(), .settings = app.config.floating_pane.pills, .scale = @max(1, c.sapp_dpi_scale()) };
    }

    fn next(self: *FloatingPills, renderer: *FtRenderer) ?FloatingPill {
        while (self.index < self.tab.panes.items.len) {
            const pane = self.tab.panes.items[self.index];
            self.index += 1;
            if (!self.tab.floatingPillPane(pane)) continue;
            var fallback: [32]u8 = undefined;
            const label = paneLabel(pane, &fallback);
            const width = @ceil(std.math.clamp(renderer.measureUiLabel(label, false) + pillLabelInset(self.scale) + 12 * self.scale, 110 * self.scale, 280 * self.scale));
            const height = @ceil(@max(36 * self.scale, renderer.ui_cell_h + 14 * self.scale));
            const rect = self.tiling.place(self.region, width, height, pane.floating_pill_position, self.settings, self.scale);
            return .{ .pane = pane, .rect = rect, .region = self.region };
        }
        return null;
    }
};

fn pillLabelInset(scale: f32) f32 {
    return 36 * scale;
}

fn floatingPillAt(app: *App, x: f32, y: f32) ?FloatingPill {
    const renderer = if (g_ft_renderer) |*renderer| renderer else return null;
    var pills = FloatingPills.init(app) orelse return null;
    var hit: ?FloatingPill = null;
    while (pills.next(renderer)) |pill| {
        if (layout_drag.contains(pill.rect, x, y)) hit = pill;
    }
    return hit;
}

fn selectedFloatingPill(app: *App) ?*Pane {
    const target = app.floating_pill_selection orelse return null;
    if (app.mux) |*mux| if (mux.activeTab()) |tab| {
        if (tab.id == target.tab_id) for (tab.panes.items) |pane| {
            if (pane.id == target.pane_id and tab.floatingPillPane(pane)) return pane;
        };
    };
    app.floating_pill_selection = null;
    return null;
}

fn focusFloatingPill(app: *App, direction: @import("../mux.zig").FocusDirection) bool {
    const selected = selectedFloatingPill(app);
    const renderer = if (g_ft_renderer) |*value| value else return selected != null;
    var pills = FloatingPills.init(app) orelse return false;
    const origin = if (selected) |pane| blk: {
        while (pills.next(renderer)) |pill| {
            if (pill.pane == pane) break :blk pill.rect;
        }
        return false;
    } else if (app.activePane()) |pane| blk: {
        var leaves: [MAX_LAYOUT_LEAVES]LayoutLeaf = undefined;
        for (app.computeActiveLayout(&leaves)) |leaf| {
            if (leaf.pane == pane) break :blk layout_drag.rect(leaf.bounds);
        }
        return false;
    } else {
        const latest = pills.tab.latestFloatingPill() orelse return false;
        app.floating_pill_selection = .{ .tab_id = pills.tab.id, .pane_id = latest.id };
        app.requestRedraw();
        return true;
    };
    pills.index = 0;
    pills.tiling = .{};
    var next = selected;
    // Enter from a regular pane only when a pill is in the requested direction.
    // Once among pills, allow wrapping in every direction.
    var best: [3]f32 = .{ if (selected == null) 1 else 4, 0, 0 };
    while (pills.next(renderer)) |pill| {
        if (pill.pane == selected) continue;
        const score = pillDirectionScore(direction, origin, pill.rect);
        if (pillScoreLess(score, best)) {
            best = score;
            next = pill.pane;
        }
    }
    if (selected != null) {
        var leaves: [MAX_LAYOUT_LEAVES]LayoutLeaf = undefined;
        if (visiblePaneFromPill(direction, origin, app.computeActiveLayout(&leaves), best)) |pane| {
            cancelPillSelection(app);
            mux_ops.focusPaneById(app, pane.id);
            return true;
        }
    }
    const target = next orelse return false;
    app.floating_pill_selection = .{ .tab_id = pills.tab.id, .pane_id = target.id };
    app.requestRedraw();
    return true;
}

var g_pill_keys: std.StaticBitSet(512) = .empty;

fn cancelPillSelection(app: *App) void {
    if (app.floating_pill_selection == null) return;
    app.floating_pill_selection = null;
    app.requestRedraw();
}

fn pillKeyDown(app: *App, event: c.sapp_event, key: ghostty.Key) bool {
    if (key == .tab) {
        cancelPillSelection(app);
        return false;
    }
    const index = event.key_code;
    if (index < g_pill_keys.capacity() and event.key_repeat and g_pill_keys.isSet(index) and app.floating_pill_selection == null) return true;
    if (key != .enter and key != .numpad_enter and key != .escape) return false;
    const pane = selectedFloatingPill(app) orelse return false;
    if (index < g_pill_keys.capacity()) g_pill_keys.set(index);
    cancelPillSelection(app);
    if (key != .escape) mux_ops.setFloatingMinimizedById(app, pane.id, false);
    return true;
}

fn renderFloatingPills(app: *App, renderer: *FtRenderer, draw: bool) void {
    const selected = selectedFloatingPill(app);
    var pills = FloatingPills.init(app) orelse return;
    const label_inset = pillLabelInset(pills.scale);
    while (pills.next(renderer)) |pill| {
        var fallback: [32]u8 = undefined;
        var cut: [256]u8 = undefined;
        const label = paneLabel(pill.pane, &fallback);
        const rect = pill.rect;
        const hover = g_floating_pill_hover;
        const close = pill.closeBounds(pills.scale);
        const hovered = if (hover) |value| value.pane_id == pill.pane.id else false;
        const label_end = if (hovered) close.x - 4 * pills.scale else rect.x + rect.width - 12 * pills.scale;
        const text = fitUiLabel(renderer, label, false, @max(0, label_end - rect.x - label_inset), &cut);
        if (!draw) {
            renderer.preRasterizeUiLabel(floating_pill_icon, false);
            if (hovered) renderer.preRasterizeUiLabel(floating_pill_close_icon, false);
            renderer.preRasterizeUiLabel(text, false);
            continue;
        }
        const colors = app.config.terminal_theme;
        const fg = colors.foreground;
        const highlighted = pill.pane == selected;
        const border = if (highlighted) colors.palette[4] else app.config.floating_active_color;
        const bg = color_math.mixColor(colors.background, border, if (highlighted) 0.42 else 0.16);
        const radius = rect.height / 2;
        drawRoundedRect(rect.x, rect.y, rect.width, rect.height, radius, bg.r, bg.g, bg.b, 255);
        drawRoundedRectOutline(rect.x, rect.y, rect.width, rect.height, radius, if (highlighted) 2 * pills.scale else 1, border.r, border.g, border.b, 255);
        if (hovered and hover.?.close) {
            const accent = color_math.mixColor(bg, colors.palette[1], 0.55);
            drawRoundedRect(close.x, close.y, close.width, close.height, 5 * pills.scale, accent.r, accent.g, accent.b, 255);
        }
        if (rect.height >= renderer.ui_cell_h) {
            if (rect.width >= label_inset) {
                drawCenteredUiIcon(renderer, .{ .x = rect.x, .y = rect.y, .width = label_inset, .height = rect.height }, floating_pill_icon, fg);
            }
            renderer.drawUiLabel(rect.x + label_inset, rect.y + (rect.height - renderer.ui_cell_h) / 2, text, fg.r, fg.g, fg.b, false);
            if (hovered) drawCenteredUiIcon(renderer, close, floating_pill_close_icon, fg);
            c.sgl_load_default_pipeline();
        }
    }
}

fn dockHeaderText(item: DockHeaderItem, header: *const DockHeader, buf: []u8) []const u8 {
    return switch (item) {
        .hide => "\u{f0209}",
        .undock => "\u{f0404}",
        .title => paneLabel(header.pane, buf),
        .scope => dock_drop.scopeLabel(header.location.scope),
        .edge => dock_drop.label(header.location.edge),
    };
}

fn textCells(text: []const u8) usize {
    return std.unicode.utf8CountCodepoints(text) catch text.len;
}

/// `text` cut to `cells` codepoints, ending in an ellipsis when shortened.
fn truncateCells(text: []const u8, cells: usize, buf: []u8) []const u8 {
    if (textCells(text) <= cells) return text;
    if (cells == 0) return "";
    var view = std.unicode.Utf8View.init(text) catch return text[0..@min(text.len, cells)];
    var it = view.iterator();
    var n: usize = 0;
    while (n + 1 < cells) : (n += 1) _ = it.nextCodepointSlice() orelse break;
    const head = text[0..it.i];
    if (head.len + 3 > buf.len) return head;
    @memcpy(buf[0..head.len], head);
    @memcpy(buf[head.len..][0..3], "…");
    return buf[0 .. head.len + 3];
}

/// Lay out the configured items of a dock's title strip. Each item gets half
/// a cell of padding per side. Left items win, then right items; the center
/// shrinks its titles to fit what is left. Left docks mirror the side items
/// so their buttons sit next to the tab area.
fn dockHeaderLayout(app: *App, renderer: *FtRenderer, leaf: LayoutLeaf) ?DockHeader {
    const mux = if (app.mux) |*m| m else return null;
    const location = mux.paneDock(leaf.pane) orelse return null;
    const strip = @import("../mux.zig").dockHeaderBounds(leaf) orelse return null;
    var header: DockHeader = .{ .pane = leaf.pane, .location = location, .rect = layout_drag.rect(strip) };
    const cw = renderer.ui_cell_w;
    if (cw <= 0) return header;
    const total: usize = @intFromFloat(@floor(header.rect.width / cw));
    const config = &app.config.dock_header;
    var buf: [32]u8 = undefined;
    const cellsOf = struct {
        fn get(r: *FtRenderer, item: DockHeaderItem, h: *const DockHeader, b: []u8) usize {
            // Nerd Font icons draw wider than one cell, so buttons get two.
            if (dockHeaderIsButton(item)) return 2;
            const text = dockHeaderText(item, h, b);
            if (!r.has_ui_font) return textCells(text);
            return @max(@as(usize, 1), @as(usize, @intFromFloat(@ceil(r.measureUiLabel(text, false) / r.ui_cell_w))));
        }
    }.get;
    const at = struct {
        fn x(h: *const DockHeader, w: f32, cell: usize) f32 {
            return h.rect.x + w * @as(f32, @floatFromInt(cell));
        }
    }.x;
    const mirror = location.edge == .left;
    // Side items are placed in strip cells counted from the leading edge.
    const side = struct {
        fn x(h: *const DockHeader, w: f32, cell: usize, cells: usize, flip: bool) f32 {
            if (!flip) return h.rect.x + w * @as(f32, @floatFromInt(cell));
            return h.rect.x + h.rect.width - w * @as(f32, @floatFromInt(cell + cells + 1));
        }
    }.x;
    var left: usize = 0;
    var right: usize = total;
    for (config.left.slice()) |item| {
        const cells = cellsOf(renderer, item, &header, &buf);
        if (left + cells + 1 > right) break;
        header.add(item, side(&header, cw, left, cells, mirror), cw * @as(f32, @floatFromInt(cells + 1)), cells);
        left += cells + 1;
    }
    left += 1;
    var i = config.right.len;
    while (i > 0) {
        i -= 1;
        const item = config.right.buf[i];
        const cells = cellsOf(renderer, item, &header, &buf);
        if (right < left + cells + 1) continue;
        right -= cells + 1;
        header.add(item, side(&header, cw, right, cells, mirror), cw * @as(f32, @floatFromInt(cells + 1)), cells);
    }
    if (right <= left) return header;
    // Fixed center items keep their size; titles share what remains.
    var fixed: usize = 0;
    var titles: usize = 0;
    var wanted: usize = 0;
    for (config.center.slice()) |item| {
        const cells = cellsOf(renderer, item, &header, &buf) + 1;
        wanted += cells;
        if (item == .title) titles += 1 else fixed += cells;
    }
    const room = right - left;
    if (fixed > room) return header;
    const title_room = if (titles == 0) 0 else (room - fixed) / titles;
    const width = @min(wanted, room);
    const lo = if (mirror) total - right else left;
    var cursor = std.math.clamp(total / 2 -| width / 2, lo, lo + room - width);
    for (config.center.slice()) |item| {
        var cells = cellsOf(renderer, item, &header, &buf);
        if (item == .title) cells = @min(cells, title_room -| 1);
        if (cells == 0) continue;
        header.add(item, at(&header, cw, cursor), cw * @as(f32, @floatFromInt(cells + 1)), cells);
        cursor += cells + 1;
    }
    return header;
}

/// The dock title strip under the pointer, unless a floating pane or a
/// dock seam is there first.
fn dockHeaderAt(app: *App, x: f32, y: f32) ?DockHeader {
    const renderer = if (g_ft_renderer) |*r| r else return null;
    if (layoutDragBlocked(x, y) or app.hitTestDividerAt(x, y, 6.0) != null) return null;
    var buffer: [MAX_LAYOUT_LEAVES]LayoutLeaf = undefined;
    const leaves = app.computeActiveLayout(&buffer);
    var i = leaves.len;
    while (i > 0) {
        i -= 1;
        const leaf = leaves[i];
        if (layout_drag.contains(layout_drag.rect(leaf.bounds), x, y)) return null;
        const strip = @import("../mux.zig").dockHeaderBounds(leaf) orelse continue;
        if (!layout_drag.contains(layout_drag.rect(strip), x, y)) continue;
        return dockHeaderLayout(app, renderer, leaf);
    }
    return null;
}

fn runDockHeaderAction(app: *App, header: *const DockHeader, item: DockHeaderItem) void {
    const id = header.pane.id;
    switch (item) {
        .hide => mux_ops.setPaneVisibleById(app, id, false),
        .undock => mux_ops.undockPaneById(app, id),
        .scope => {
            const mux = if (app.mux) |*m| m else return;
            const target: dock_drop.Target = .{ .edge = header.location.edge, .scope = dock_drop.scopeFor(mux, header.pane, true) };
            if (dock_drop.status(mux, header.pane, target) != .ok) {
                std.log.info("dock header: {s} {s} dock is taken", .{ dock_drop.scopeLabel(target.scope), dock_drop.label(target.edge) });
                return;
            }
            mux_ops.dockPaneById(app, id, target.edge, target.scope, null);
        },
        .title, .edge => {},
    }
}

fn setDockHeaderHover(app: *App, hover: ?DockHeaderHover) void {
    if (std.meta.eql(g_dock_header_hover, hover)) return;
    g_dock_header_hover = hover;
    app.requestRedraw();
}

/// Draw a dock's title strip, or with `draw` false only rasterize its glyphs.
fn renderDockHeader(app: *App, renderer: *FtRenderer, leaf: LayoutLeaf, draw: bool) void {
    const header = dockHeaderLayout(app, renderer, leaf) orelse return;
    const focused = if (app.mux) |*m| m.activePane() == leaf.pane else false;
    const theme = app.config.terminal_theme;
    const accent = dockColor(app, header.location.scope, focused);
    // A faint wash of the scope color keeps the bar quiet but tells the
    // scopes apart.
    const bg = color_math.mixColor(theme.background, accent, if (focused) 0.18 else 0.08);
    const fg = if (focused) theme.foreground else color_math.mixColor(theme.background, theme.foreground, 0.7);
    const r = header.rect;
    const scale = @max(1, c.sapp_dpi_scale());
    if (draw) drawBorderRect(r.x, r.y, r.width, r.height, bg.r, bg.g, bg.b, 255);
    const hover = g_dock_header_hover;
    const text_y = r.y + (r.height - renderer.ui_cell_h) / 2;
    for (header.parts[0..header.len]) |part| {
        var buf: [32]u8 = undefined;
        var cut: [256]u8 = undefined;
        const raw_text = dockHeaderText(part.item, &header, &buf);
        const text = if (dockHeaderIsButton(part.item) or !renderer.has_ui_font)
            truncateCells(raw_text, part.cells, &cut)
        else
            fitUiLabel(renderer, raw_text, false, @max(0, part.width - renderer.ui_cell_w), &cut);
        if (!draw) {
            renderer.preRasterizeUiLabel(text, false);
            continue;
        }
        if (hover != null and hover.?.pane == leaf.pane.id and hover.?.item == part.item) {
            drawRoundedRect(part.x + scale, r.y + scale, part.width - 2 * scale, r.height - 2 * scale, 3 * scale, fg.r, fg.g, fg.b, 40);
        }
        if (!dockHeaderIsButton(part.item)) {
            const color = if (part.item == .scope) accent else fg;
            renderer.drawUiLabel(part.x + renderer.ui_cell_w / 2, text_y, text, color.r, color.g, color.b, false);
            continue;
        }
        // Center the icon's ink, not its advance or baseline, on the button.
        const ink = renderer.labelInkStyled(text, false, false) orelse FtRenderer.LabelInk{ .left = 0, .right = renderer.ui_cell_w, .bottom = renderer.ui_cell_h };
        const x = @round(part.x + part.width / 2 - (ink.left + ink.right) / 2);
        const y = @round(r.y + r.height / 2 - (ink.top + ink.bottom) / 2);
        renderer.drawUiLabel(x, y, text, fg.r, fg.g, fg.b, false);
    }
    if (draw) c.sgl_load_default_pipeline();
}

fn dockHeaderTooltipText(app: *App, header: *const DockHeader, item: DockHeaderItem, buf: []u8) ?[]const u8 {
    return switch (item) {
        .hide => "Hide",
        .undock => "Undock to tab",
        .scope => {
            const mux = if (app.mux) |*m| m else return null;
            const target: dock_drop.Target = .{ .edge = header.location.edge, .scope = dock_drop.scopeFor(mux, header.pane, true) };
            const taken = dock_drop.status(mux, header.pane, target) != .ok;
            return std.fmt.bufPrint(buf, "{s} {s} dock{s}", .{
                if (taken) dock_drop.scopeLabel(target.scope) else "Move to",
                if (taken) dock_drop.label(target.edge) else dock_drop.scopeLabel(target.scope),
                if (taken) " is taken" else "",
            }) catch null;
        },
        .title, .edge => null,
    };
}

/// Draw the tooltip of the hovered strip button below the strip, or with
/// `draw` false only rasterize its glyphs.
fn renderDockHeaderTooltip(app: *App, renderer: *FtRenderer, leaves: []const LayoutLeaf, draw: bool) void {
    const hover = g_dock_header_hover orelse return;
    const item = hover.item orelse return;
    const leaf = for (leaves) |leaf| {
        if (leaf.header > 0 and leaf.pane.id == hover.pane) break leaf;
    } else return;
    const header = dockHeaderLayout(app, renderer, leaf) orelse return;
    const part = for (header.parts[0..header.len]) |part| {
        if (part.item == item) break part;
    } else return;
    var buf: [64]u8 = undefined;
    const text = dockHeaderTooltipText(app, &header, item, &buf) orelse return;
    if (!draw) return renderer.preRasterizeUiLabel(text, false);
    const scale = @max(1, c.sapp_dpi_scale());
    const w = chipWidth(renderer, text);
    const max_x = @max(0, c.sapp_widthf() - w);
    const chip: ui_semantics.Bounds = .{
        .x = std.math.clamp(part.x + part.width / 2 - w / 2, 0, max_x),
        .y = header.rect.y + header.rect.height + 2 * scale,
        .width = w,
        .height = renderer.ui_cell_h,
    };
    const theme = app.config.terminal_theme;
    const accent = dockColor(app, header.location.scope, true);
    drawRoundedRect(chip.x, chip.y, chip.width, chip.height, 4 * scale, theme.background.r, theme.background.g, theme.background.b, 245);
    drawRoundedRectOutline(chip.x, chip.y, chip.width, chip.height, 4 * scale, scale, accent.r, accent.g, accent.b, 200);
    renderer.drawUiLabel(chip.x + renderer.ui_cell_w, chip.y, text, theme.foreground.r, theme.foreground.g, theme.foreground.b, false);
    c.sgl_load_default_pipeline();
}

fn drawLayoutDrag(app: *App, renderer: *FtRenderer, leaves: []const LayoutLeaf, controls: ?PaneControls) void {
    const mux = if (app.mux) |*m| m else return;
    const ws = mux.activeWorkspace() orelse return;
    const tab = ws.active_tab orelse return;
    if (!mux_ops.canArrangeWorkspace(ws) or g_overlay_has_modal) return;
    const scale = @max(1, c.sapp_dpi_scale());
    const fg = app.config.terminal_theme.foreground;
    const bg = app.config.terminal_theme.background;
    const accent = app.config.terminal_theme.palette[4];
    if (g_layout_drag) |drag| {
        if (drag.canceled or !drag.started) return;
        if (drag.preview_tab) |id| if (ws.tabById(id)) |preview_tab| {
            // A layout map previews inactive tabs without changing focus,
            // resizing their PTYs, or persisting a temporary tab switch.
            const b = app.activeLayoutBounds();
            const r = layout_drag.rect(b);
            drawBorderRect(r.x, r.y, r.width, r.height, bg.r, bg.g, bg.b, 255);
            var buffer: [MAX_LAYOUT_LEAVES]LayoutLeaf = undefined;
            for (preview_tab.computeLayoutInBounds(b, &buffer, app.cell_width_px, app.cell_height_px)) |leaf| {
                const box = layout_drag.rect(leaf.bounds);
                drawBorderRect(box.x, box.y, box.width, box.height, bg.r, bg.g, bg.b, 255);
                drawRectOutline(box.x, box.y, box.width, box.height, 1, fg.r, fg.g, fg.b, 90);
                if (box.width > 7 * renderer.ui_cell_w and box.height > renderer.ui_cell_h * 2) {
                    var text: [48]u8 = undefined;
                    var fit_buf: [256]u8 = undefined;
                    const title = paneLabel(leaf.pane, &text);
                    const label = fitUiLabel(renderer, title, false, @max(0, box.width - 2 * renderer.ui_cell_w), &fit_buf);
                    renderer.drawUiLabel(box.x + renderer.ui_cell_w, box.y + renderer.ui_cell_h / 2, label, fg.r, fg.g, fg.b, false);
                    c.sgl_load_default_pipeline();
                }
            }
        };
        if (drag.blocked) |blocked| {
            const red = app.config.terminal_theme.palette[1];
            const m = blocked.marker;
            drawBorderRect(m.x, m.y, m.width, m.height, red.r, red.g, red.b, 40);
            drawRectOutline(m.x, m.y, m.width, m.height, 2 * scale, red.r, red.g, red.b, 255);
            var text: [48]u8 = undefined;
            const label = std.fmt.bufPrint(&text, "{s} dock occupied", .{dock_drop.label(blocked.edge)}) catch "";
            drawDropChip(renderer, centeredChip(renderer, m, label), label, scale, bg, fg);
        }
        if (drag.drop) |drop| if (drop == .dock) {
            const dock = dockColor(app, drop.dock.scope, true);
            const m = drop.dock.marker;
            drawBorderRect(m.x, m.y, m.width, m.height, dock.r, dock.g, dock.b, 76);
            drawRectOutline(m.x, m.y, m.width, m.height, 2 * scale, dock.r, dock.g, dock.b, 255);
            var text: [48]u8 = undefined;
            const label = std.fmt.bufPrint(&text, "Dock {s} · {s}", .{ dock_drop.label(drop.dock.edge), dock_drop.scopeLabel(drop.dock.scope) }) catch "";
            drawDropChip(renderer, centeredChip(renderer, m, label), label, scale, bg, fg);
        } else {
            const marker = switch (drop) {
                inline else => |item| item.marker,
            };
            const reorder = drop == .reorder;
            drawBorderRect(marker.x, marker.y, marker.width, marker.height, accent.r, accent.g, accent.b, if (reorder) 255 else 76);
            if (!reorder) drawRectOutline(marker.x, marker.y, marker.width, marker.height, 2 * scale, accent.r, accent.g, accent.b, 255);
            if (drop == .pane or drop == .tile) {
                const label = if (drop == .pane) drop.pane.zone.label() else "Tile";
                drawDropChip(renderer, centeredChip(renderer, marker, label), label, scale, bg, fg);
            }
        };
        // Draw last so the dragged item stays visible even over a drop preview.
        const size = 16 * scale;
        const offset = 12 * scale;
        const x = g_mouse_x + if (g_mouse_x + offset + size <= c.sapp_widthf()) offset else -offset - size;
        const y = g_mouse_y + if (g_mouse_y + offset + size <= c.sapp_heightf()) offset else -offset - size;
        drawRoundedRect(x, y, size, size, 3 * scale, accent.r, accent.g, accent.b, 216);
        drawRoundedRectOutline(x, y, size, size, 3 * scale, scale, fg.r, fg.g, fg.b, 215);
        return;
    }
    const hover = g_pane_drag_hover orelse return;
    if (!g_mouse_over_window or tab.id != hover.tab or tab.maximized_pane != null) return;
    for (leaves) |leaf| {
        if (leaf.pane.id != hover.pane or leaf.header > 0 or leaf.bounds.width < 20) continue;
        const location = mux.paneDock(leaf.pane) orelse break;
        if (!layout_drag.contains(layout_drag.handleReveal(leaf.bounds, scale), g_mouse_x, g_mouse_y)) break;
        const grip = paneControlGrip(controls, leaf.pane.id);
        const h = grip orelse layout_drag.dockHandle(leaf.bounds, scale);
        if (layoutDragBlocked(h.x + h.width / 2, h.y + h.height / 2)) break;
        if (grip == null) drawRoundedRect(h.x + h.width / 4, h.y + 3 * scale, h.width / 2, 3 * scale, 1.5 * scale, fg.r, fg.g, fg.b, if (hover.hot) 220 else 145);
        // Name the dock so it does not read as another split.
        var text: [48]u8 = undefined;
        const full = std.fmt.bufPrint(&text, "{s} dock · {s}", .{ dock_drop.label(location.edge), dock_drop.scopeLabel(location.scope) }) catch break;
        const box = layout_drag.rect(leaf.bounds);
        // Beside the handle when there is room, else below it; narrow
        // docks fall back to the scope alone.
        const spots = [_][2]f32{ .{ h.x + h.width + 4 * scale, box.y + 1 * scale }, .{ box.x + 2 * scale, h.y + h.height + 2 * scale } };
        const first: usize = if (grip == null) 0 else 1;
        place: for (spots[first..]) |spot| for ([_][]const u8{ full, dock_drop.scopeLabel(location.scope) }) |label| {
            const w = chipWidth(renderer, label);
            if (spot[0] + w > box.x + box.width or spot[1] + renderer.ui_cell_h > box.y + box.height) continue;
            drawDropChip(renderer, .{ .x = spot[0], .y = spot[1], .width = w, .height = renderer.ui_cell_h }, label, scale, bg, dockColor(app, location.scope, true));
            break :place;
        };
        break;
    }
}

test "floating pills pack right to left and wrap upward" {
    var tiling: PillTiling = .{};
    const region: PaneBounds = .{ .x = 20, .y = 30, .width = 340, .height = 600 };
    const first = tiling.place(region, 140, 36, null, .{}, 1);
    const second = tiling.place(region, 120, 36, null, .{}, 1);
    const third = tiling.place(region, 110, 36, null, .{}, 1);
    try std.testing.expectEqual(ui_semantics.Bounds{ .x = 210, .y = 584, .width = 140, .height = 36 }, first);
    try std.testing.expectEqual(ui_semantics.Bounds{ .x = 80, .y = 584, .width = 120, .height = 36 }, second);
    try std.testing.expectEqual(ui_semantics.Bounds{ .x = 240, .y = 538, .width = 110, .height = 36 }, third);
    tiling = .{};
    const settings: Config.FloatingPane.Pills = .{ .anchor = .top_left, .flow = .vertical, .gap = 8 };
    const top = tiling.place(region, 140, 36, null, settings, 1);
    _ = tiling.place(region, 140, 36, .{ .x = 0.5, .y = 0.5 }, settings, 1);
    const below = tiling.place(region, 120, 36, null, settings, 1);
    try std.testing.expectEqual(ui_semantics.Bounds{ .x = 28, .y = 38, .width = 140, .height = 36 }, top);
    try std.testing.expectEqual(ui_semantics.Bounds{ .x = 28, .y = 82, .width = 120, .height = 36 }, below);
}

test "pill navigation prefers the requested direction and wraps at the edge" {
    const left: ui_semantics.Bounds = .{ .x = 20, .y = 80, .width = 110, .height = 36 };
    const middle: ui_semantics.Bounds = .{ .x = 140, .y = 80, .width = 110, .height = 36 };
    const right: ui_semantics.Bounds = .{ .x = 260, .y = 80, .width = 110, .height = 36 };
    const above: ui_semantics.Bounds = .{ .x = 260, .y = 30, .width = 110, .height = 36 };
    try std.testing.expect(pillScoreLess(pillDirectionScore(.left, right, middle), pillDirectionScore(.left, right, left)));
    try std.testing.expect(pillScoreLess(pillDirectionScore(.left, left, right), pillDirectionScore(.left, left, middle)));
    try std.testing.expect(pillScoreLess(pillDirectionScore(.right, right, left), pillDirectionScore(.right, right, middle)));
    try std.testing.expect(pillScoreLess(pillDirectionScore(.up, above, right), pillDirectionScore(.up, above, left)));
    try std.testing.expect(pillScoreLess(pillDirectionScore(.down, left, middle), pillDirectionScore(.down, left, right)));
    try std.testing.expect(pillScoreLess(pillDirectionScore(.down, right, left), pillDirectionScore(.down, right, middle)));
}

test "focus can leave a pill for a visible pane before wrapping" {
    const origin: ui_semantics.Bounds = .{ .x = 200, .y = 400, .width = 100, .height = 36 };
    const other_pill: ui_semantics.Bounds = .{ .x = 80, .y = 400, .width = 100, .height = 36 };
    var terminal = Pane.init(std.testing.allocator);
    const leaves: []const LayoutLeaf = &.{.{ .pane = &terminal, .bounds = .{
        .x = 0,
        .y = 0,
        .width = 500,
        .height = 450,
    } }};
    try std.testing.expectEqual(&terminal, visiblePaneFromPill(.up, origin, leaves, pillDirectionScore(.up, origin, other_pill)).?);
    try std.testing.expect(visiblePaneFromPill(.left, origin, leaves, pillDirectionScore(.left, origin, other_pill)) == null);
}

test "pill selection leaves directional bindings and Tab to normal key routing" {
    var app = App.init(std.testing.allocator);
    app.floating_pill_selection = .{ .tab_id = 1, .pane_id = 2 };
    var event = std.mem.zeroes(c.sapp_event);
    event.key_code = c.SAPP_KEYCODE_LEFT;
    try std.testing.expect(!pillKeyDown(&app, event, .arrow_left));
    try std.testing.expectEqual(@as(usize, 2), app.floating_pill_selection.?.pane_id);
    event.key_code = c.SAPP_KEYCODE_TAB;
    event.modifiers = c.SAPP_MODIFIER_SHIFT;
    try std.testing.expect(!pillKeyDown(&app, event, .tab));
    try std.testing.expect(app.floating_pill_selection == null);
    try std.testing.expect(!g_pill_keys.isSet(c.SAPP_KEYCODE_TAB));
}

test "floating pills drag using their own height" {
    const region: PaneBounds = .{ .x = 20, .y = 30, .width = 800, .height = 600 };
    var tiling: PillTiling = .{};
    const first = tiling.place(region, 140, 36, null, .{}, 1);
    var pane = Pane.init(std.testing.allocator);
    const pill: FloatingPill = .{ .pane = &pane, .rect = first, .region = region };
    const drag: FloatingDrag = .{ .pane_id = 1, .grip = .move, .mouse_x = 0, .mouse_y = 0, .bounds = pill.normalizedBounds(), .pill = true };
    const x, const y, _, _ = drag.movedBounds(0, 0.5);
    const bottom = tiling.place(region, 140, 36, .{ .x = x, .y = y }, .{}, 1);
    try std.testing.expectApproxEqAbs(@as(f32, 594), bottom.y, 0.001);
    try std.testing.expect(layout_drag.contains(bottom, 700, 629));
}

test "a pill click stays below the drag threshold even at high DPI" {
    var drag: FloatingDrag = .{
        .pane_id = 1,
        .grip = .move,
        .mouse_x = 20,
        .mouse_y = 40,
        .bounds = .{ 0.25, 0.25, 0.5, 0.5 },
        .pill = true,
    };
    try std.testing.expect(!drag.shouldMove(27, 42, 2));
    try std.testing.expect(drag.shouldMove(28, 42, 2));
    drag.moved = true;
    try std.testing.expect(drag.shouldMove(20, 40, 2));
}

test "floating drag clamps movement and keeps opposite resize edges anchored" {
    var drag: FloatingDrag = .{
        .pane_id = 1,
        .grip = .move,
        .mouse_x = 0,
        .mouse_y = 0,
        .bounds = .{ 0.25, 0.25, 0.5, 0.5 },
    };
    try std.testing.expectEqual([4]f32{ 0, 0.5, 0.5, 0.5 }, drag.movedBounds(-2, 2));
    drag.grip = .top_left;
    try std.testing.expectEqual([4]f32{ 0.375, 0.125, 0.375, 0.625 }, drag.movedBounds(0.125, -0.125));
    const shrunk = drag.movedBounds(2, 2);
    try std.testing.expectApproxEqAbs(@as(f32, 0.2), shrunk[2], 0.000001);
    try std.testing.expectApproxEqAbs(@as(f32, 0.15), shrunk[3], 0.000001);
    drag.grip = .bottom_right;
    try std.testing.expectEqual([4]f32{ 0.25, 0.25, 0.75, 0.75 }, drag.movedBounds(2, 2));
}
var g_drag_direction: SplitDirection = .vertical;
var g_drag_bounds: PaneBounds = .{ .x = 0, .y = 0, .width = 1, .height = 1 };
var g_drag_grab_offset: f32 = 0;
var g_mouse_button_down: ?ghostty.MouseButton = null;
var g_lua_pane_button: ?ghostty.MouseButton = null;
var g_mouse_x: f32 = 0;
var g_mouse_y: f32 = 0;
var g_top_bar_cache: BarCache = .{};
var g_bottom_bar_cache: BarCache = .{};
// Overlay surfaces painted this frame, bottom to top. Input queries their
// retained layouts instead of copying hit geometry each frame.
var g_overlay_surfaces: [MAX_OVERLAY_SURFACES]*ClaySurface = undefined;
var g_overlay_surface_count: usize = 0;
var g_overlay_has_modal: bool = false;

var g_sidebar_hovered = false;
var g_overlay_scrollbar_drag_id: [ui_semantics.max_id_len]u8 = undefined;
var g_overlay_scrollbar_drag_id_len: usize = 0;
var g_overlay_scrollbar_drag_grab_y: f32 = 0;
var g_overlay_scrollbar_drag_stack_index: usize = 0;

// Per-phase timing accumulators (logged every 2 seconds).
var g_phase_accum_tick_ns: i128 = 0;
var g_phase_accum_offscreen_ns: i128 = 0;
var g_phase_accum_swapchain_ns: i128 = 0;
var g_phase_accum_offscreen_terminal_ns: i128 = 0;
var g_phase_accum_offscreen_bar_preraster_ns: i128 = 0;
var g_phase_accum_swapchain_panes_ns: i128 = 0;
var g_phase_accum_swapchain_ui_ns: i128 = 0;
var g_phase_accum_swapchain_glyph_ns: i128 = 0;
var g_phase_accum_swapchain_submit_ns: i128 = 0;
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
var g_phase_accum_dirty_frames: usize = 0;
var g_phase_accum_clean_frames: usize = 0;
var g_phase_sample_frames: usize = 0;
var g_phase_last_log_ns: i128 = 0;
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
// Frames since last drag release — used for post-release diagnostics.
// Set to 0 on release, incremented each frame until > 20.
var g_frames_since_drag_release: usize = std.math.maxInt(usize);
var g_idle_frame_ns: i128 = 8_000_000;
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
var g_selection_pointer_active = false;
var g_selection_pointer_pane: ?*Pane = null;
const MotionCell = struct {
    pane: *Pane,
    point: selection.CellPoint,
    held_button: ?ghostty.MouseButton,
    mods: u32,
    tracking: u32,
    layout_generation: u32,
};
var g_last_motion_cell: ?MotionCell = null;
var g_motion_outside_terminal = false;
var g_pending_mouse_move: ?c.sapp_event = null;
var g_linux_window_resize_active = false;
// Double/triple click tracking (event thread only)
var g_click_count: u32 = 0;
var g_last_click_time_ms: u64 = 0;
var g_last_click_x: f32 = 0;
var g_last_click_y: f32 = 0;
var g_scrollbar_drag_pane: ?*Pane = null;
var g_scrollbar_drag_metrics: ?App.ScrollbarMetrics = null;
var g_scrollbar_drag_grab_y: f32 = 0.0;
var g_scrollbar_hover_pane: ?*Pane = null;
var g_terminal_pointer_mods: ?u32 = null;
var g_skip_mouse_release: ?ghostty.MouseButton = null;
var g_skip_mouse_move_frames: u32 = 0;
var g_block_left_mouse_until_up: bool = false;
var g_block_all_mouse_until_up: bool = false;

// Last-frame timing breakdown (ms) for the debug overlay — updated every frame.
var g_last_frame_tick_ms: f32 = 0;
var g_last_frame_offscreen_ms: f32 = 0;
var g_last_frame_queue_ms: f32 = 0;
var g_last_frame_gpu_ms: f32 = 0;
var g_last_frame_swap_ms: f32 = 0;
var g_last_frame_offscreen_terminal_ms: f32 = 0;
var g_last_frame_offscreen_bar_preraster_ms: f32 = 0;
var g_last_frame_swapchain_panes_ms: f32 = 0;
var g_last_frame_swapchain_ui_ms: f32 = 0;
var g_last_frame_swapchain_glyph_ms: f32 = 0;
var g_last_frame_swapchain_submit_ms: f32 = 0;
// Frame-local queue/gpu accumulators, reset at frame start, captured at offscreen end.
var g_frame_queue_ns: i128 = 0;
var g_frame_gpu_ns: i128 = 0;
var g_frame_pass1_ns: i128 = 0;
var g_frame_pass2_ns: i128 = 0;
var g_frame_pass2_glyph_ns: i128 = 0;
var g_frame_pass2_decoration_ns: i128 = 0;

// Per-pane render-to-texture caches.
// Keyed by pane pointer (stable for the lifetime of the pane).
// MAX_LAYOUT_LEAVES is the max concurrent panes we ever render.
const MAX_PANE_CACHES = MAX_LAYOUT_LEAVES;
const MAX_CACHED_VISIBLE_PANES = 12;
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

fn selectionRedrawRange(previous: ?selection.Range, current: ?selection.Range) ?selection.Range {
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

const ROW_MAP_EMPTY: ghostty.RowId = 0; // sentinel: slot is unoccupied
const PaneCacheEntry = struct {
    pane: *const Pane,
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
var g_pane_caches: [MAX_PANE_CACHES]?PaneCacheEntry = @splat(null);

/// Find or create a PaneCacheEntry for the given pane at the given pixel dimensions.
/// If the existing cache is the wrong size it is destroyed and recreated.
fn getOrCreatePaneCacheEntry(pane: *const Pane, w: u32, h: u32) ?*PaneCacheEntry {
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

fn paneCacheReadyForPresent(pane: *const Pane, w: u32, h: u32) bool {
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

fn releaseAllPaneCaches() void {
    for (&g_pane_caches) |*slot| {
        if (slot.*) |*entry| {
            entry.cache.deinit();
            slot.* = null;
        }
    }
}

fn prunePaneCachesToVisible(leaves: []const LayoutLeaf, single_visible_pane: ?*Pane) void {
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

const BarSurface = enum {
    top,
    bottom,
};

const BarWindowAction = enum {
    none,
    maximize,
};

const BarHit = struct {
    surface: ?BarSurface = null,
    tab_index: ?usize = null,
    close_tab_index: ?usize = null,
    node_id: ?[]const u8 = null,
    window_action: BarWindowAction = .none,
    bounds: ?ui_semantics.Bounds = null,

    fn inBar(self: BarHit) bool {
        return self.surface != null;
    }
};

const ButtonPressTarget = union(enum) {
    bar: struct { surface: BarSurface, tab_id: ?usize },
    clay: f64,
    pane: usize,
    notice: u64,
};

const ButtonPress = struct {
    const minimum_ns = 85 * std.time.ns_per_ms;

    target: ?ButtonPressTarget = null,
    id: [512]u8 = undefined,
    len: usize = 0,
    until_ns: i128 = 0,
    held: bool = false,

    fn begin(self: *ButtonPress, target: ButtonPressTarget, id: []const u8, now: i128) void {
        self.target = null;
        if (id.len > self.id.len or (id.len == 0 and (target == .clay or target == .pane))) return;
        @memcpy(self.id[0..id.len], id);
        self.len = id.len;
        self.target = target;
        self.until_ns = now + minimum_ns;
        self.held = true;
    }

    fn expire(self: *ButtonPress, now: i128) bool {
        if (self.target == null or self.held or now < self.until_ns) return false;
        self.target = null;
        return true;
    }

    fn matches(self: *const ButtonPress, target: ButtonPressTarget, id: []const u8) bool {
        const current = self.target orelse return false;
        return std.meta.eql(current, target) and std.mem.eql(u8, self.id[0..self.len], id);
    }
};

var g_button_press: ButtonPress = .{};

fn barTabId(app: *App, index: usize) ?usize {
    const mux = if (app.mux) |*value| value else return null;
    const workspace = mux.activeWorkspace() orelse return null;
    return if (index < workspace.tabs.items.len) workspace.tabs.items[index].id else null;
}

fn beginButtonPress(app: *App, target: ButtonPressTarget, id: []const u8) void {
    g_button_press.begin(target, id, io.nanoTimestamp());
    app.requestRedraw();
}

fn pressedClayNode(surface: *ClaySurface, target: ButtonPressTarget, kind: ClaySurface.Target) ?usize {
    const current = g_button_press.target orelse return null;
    if (!surface.active or !g_mouse_over_window or !std.meta.eql(current, target)) return null;
    const index = surface.hitTest(kind, g_mouse_x, g_mouse_y) orelse return null;
    if (surface.nodes[index].text_cursor or !g_button_press.matches(target, surface.nodeId(index))) return null;
    return index;
}

test "button press owns its target and keeps quick clicks visible without extending holds" {
    var press: ButtonPress = .{};
    var id = [_]u8{ 'o', 'k' };
    const target: ButtonPressTarget = .{ .bar = .{ .surface = .top, .tab_id = null } };
    press.begin(target, &id, 0);
    id[0] = 'n';
    try std.testing.expect(press.matches(target, "ok"));
    try std.testing.expect(!press.matches(target, "nk"));
    try std.testing.expect(!press.matches(.{ .bar = .{ .surface = .bottom, .tab_id = null } }, "ok"));
    press.held = false;
    try std.testing.expect(!press.expire(ButtonPress.minimum_ns - 1));
    try std.testing.expect(press.expire(ButtonPress.minimum_ns));
    try std.testing.expect(!press.matches(target, "ok"));

    press.begin(target, "ok", 0);
    try std.testing.expect(!press.expire(2 * ButtonPress.minimum_ns));
    press.held = false;
    try std.testing.expect(press.expire(2 * ButtonPress.minimum_ns));
}

const MAX_BAR_HIT_REGIONS = 256;
const MAX_OVERLAY_SURFACES = 32;

const OverlayHit = struct {
    id: []const u8,
    stack_index: usize,
    text_cursor: bool = false,
};

/// Window-space scrollbar derived from a node's latest layout. The hit strip
/// is `x..x+width` by the track (`y..y+height`); paint uses `bar_x/bar_width`.
const OverlayScrollbar = struct {
    id: []const u8,
    stack_index: usize,
    x: f32,
    width: f32,
    y: f32,
    height: f32,
    bar_x: f32,
    bar_width: f32,
    thumb_y: f32,
    thumb_height: f32,
    track_color: ghostty.ColorRgb,
    thumb_color: ghostty.ColorRgb,
};

const CachedBarHitRegion = struct {
    x: f32 = 0,
    width: f32 = 0,
    close_x: f32 = 0,
    close_w: f32 = 0,
    has_close: bool = false,
    tab_index: ?usize = null,
    node_id: ?[]const u8 = null,
    window_action: BarWindowAction = .none,
};

const BarBox = struct {
    top: f32 = 0,
    right: f32 = 0,
    bottom: f32 = 0,
    left: f32 = 0,

    fn horizontal(self: BarBox) f32 {
        return self.left + self.right;
    }

    fn vertical(self: BarBox) f32 {
        return self.top + self.bottom;
    }
};

const BarStyle = struct {
    fg: ?ghostty.ColorRgb = null,
    bg: ?ghostty.ColorRgb = null,
    border: ?ghostty.ColorRgb = null,
    selection_accent: ?ghostty.ColorRgb = null,
    alpha: ?u8 = null,
    close_fg: ?ghostty.ColorRgb = null,
    close_bg: ?ghostty.ColorRgb = null,
    close_hover_fg: ?ghostty.ColorRgb = null,
    close_hover_bg: ?ghostty.ColorRgb = null,
    radius: f32 = 0,
    close_radius: f32 = 0,
    bold: bool = false,
    padding: BarBox = .{},
    margin: BarBox = .{},
};

const BarLayout = struct {
    padding: BarBox = .{},
    margin: BarBox = .{},
};

const BarSegmentView = struct {
    segment: bar.Segment = .{ .text = "" },
    style: BarStyle = .{},
    window_action: BarWindowAction = .none,
    segments: [16]bar.Segment = @splat(.{ .text = "" }),
    segments_len: usize = 0,
    text_storage: [512]u8 = @splat(0),
    id_storage: [128]u8 = @splat(0),
    segments_text_storage: [1024]u8 = @splat(0),
    segments_id_storage: [16][128]u8 = @splat(@splat(0)),
};

const BarTabView = struct {
    segment: bar.Segment = .{ .text = "" },
    style: BarStyle = .{},
    fallback_style: BarStyle = .{},
    segments: [16]bar.Segment = @splat(.{ .text = "" }),
    segments_len: usize = 0,
    text_storage: [512]u8 = @splat(0),
    id_storage: [128]u8 = @splat(0),
    segments_text_storage: [1024]u8 = @splat(0),
    segments_id_storage: [16][128]u8 = @splat(@splat(0)),
};

// Resolve paint independently of layout. Fallback metadata never supplies
// padding, margins, radius or hit-target geometry.
fn resolvedTabPaint(tab: *const BarTabView, active: bool) BarStyle {
    var style = tab.style;
    style.bg = style.bg orelse tab.segment.bg orelse tab.fallback_style.bg orelse ghostty.ColorRgb{
        .r = if (active) 55 else 35,
        .g = if (active) 58 else 37,
        .b = if (active) 72 else 46,
    };
    style.fg = style.fg orelse tab.segment.fg orelse tab.fallback_style.fg orelse ghostty.ColorRgb{
        .r = if (active) 255 else 185,
        .g = if (active) 255 else 185,
        .b = if (active) 255 else 185,
    };
    style.selection_accent = style.selection_accent orelse tab.fallback_style.selection_accent orelse ghostty.ColorRgb{ .r = 120, .g = 150, .b = 220 };
    return style;
}

test "tab paint fallback precedence preserves explicit layout and resets cached paint" {
    const testing = std.testing;
    var tab = BarTabView{};
    tab.style.padding.left = 7;
    tab.style.margin.right = 3;
    tab.segment.bg = .{ .r = 1, .g = 2, .b = 3 };
    tab.fallback_style.bg = .{ .r = 4, .g = 5, .b = 6 };
    tab.fallback_style.fg = .{ .r = 7, .g = 8, .b = 9 };
    tab.fallback_style.padding.left = 100;
    tab.fallback_style.radius = 20;
    const paint = resolvedTabPaint(&tab, true);
    try testing.expectEqual(tab.segment.bg.?, paint.bg.?);
    try testing.expectEqual(tab.fallback_style.fg.?, paint.fg.?);
    try testing.expectEqual(@as(f32, 7), paint.padding.left);
    try testing.expectEqual(@as(f32, 3), paint.margin.right);
    try testing.expectEqual(@as(f32, 0), paint.radius);
    tab.style.bg = .{ .r = 10, .g = 11, .b = 12 };
    try testing.expectEqual(tab.style.bg.?, resolvedTabPaint(&tab, false).bg.?);
    resetBarTabView(&tab);
    try testing.expect(tab.fallback_style.bg == null);
    try testing.expect(tab.fallback_style.fg == null);
    try testing.expectEqual(@as(u8, 55), resolvedTabPaint(&tab, true).bg.?.r);
    try testing.expectEqual(@as(u8, 35), resolvedTabPaint(&tab, false).bg.?.r);
}

const BarItemKind = enum {
    spacer,
    segment,
    tabs,
};

const BarTabsView = struct {
    fit_content: bool = false,
    max_width: f32 = 0,
    style: BarStyle = .{},
    tabs: [16]BarTabView = @splat(.{}),
    len: usize = 0,
};

const BarItemView = struct {
    kind: BarItemKind = .spacer,
    segment: BarSegmentView = .{ .segment = .{ .text = "" } },
    tabs: BarTabsView = .{},
};

const BarWidgetView = struct {
    layout: BarLayout = .{},
    style: BarStyle = .{},
    items: [32]BarItemView = @splat(.{}),
    len: usize = 0,
};

const BarWidgetScratch = struct {
    widget: BarWidgetView = .{},
    text_buf: [2048]u8 = @splat(0),
    seg_buf_16: [16]bar.Segment = @splat(.{ .text = "" }),
    seg_text_buf_1024: [1024]u8 = @splat(0),
    seg_buf_32: [32]bar.Segment = @splat(.{ .text = "" }),
};

threadlocal var g_bar_widget_scratch: BarWidgetScratch = .{};

fn resetBarSegmentView(dst: *BarSegmentView) void {
    dst.segment = .{ .text = "" };
    dst.style = .{};
    dst.window_action = .none;
    dst.segments_len = 0;
}

fn resetBarTabView(dst: *BarTabView) void {
    dst.fallback_style = .{};
    dst.segment = .{ .text = "" };
    dst.style = .{};
    dst.segments_len = 0;
}

fn resetBarTabsView(dst: *BarTabsView) void {
    dst.fit_content = false;
    dst.max_width = 0;
    dst.style = .{};
    dst.len = 0;
}

fn resetBarItemView(dst: *BarItemView) void {
    dst.kind = .spacer;
    resetBarSegmentView(&dst.segment);
    resetBarTabsView(&dst.tabs);
}

fn resetBarWidgetView(dst: *BarWidgetView) void {
    dst.layout = .{};
    dst.style = .{};
    dst.len = 0;
}

fn barBoxField(api: Api, state: *State, table_idx: c_int, field: [*:0]const u8) BarBox {
    var box = BarBox{};
    api.get_field(state, table_idx, field);
    defer pop(api, state, 1);
    if (@as(LuaType, @fromBackingInt(@intCast(api.value_type(state, -1)))) != .table) return box;
    const box_idx = absoluteIndex(api, state, -1);

    api.get_field(state, box_idx, "top");
    if (@as(LuaType, @fromBackingInt(@intCast(api.value_type(state, -1)))) == .number) box.top = @floatCast(api.to_number(state, -1));
    pop(api, state, 1);
    api.get_field(state, box_idx, "right");
    if (@as(LuaType, @fromBackingInt(@intCast(api.value_type(state, -1)))) == .number) box.right = @floatCast(api.to_number(state, -1));
    pop(api, state, 1);
    api.get_field(state, box_idx, "bottom");
    if (@as(LuaType, @fromBackingInt(@intCast(api.value_type(state, -1)))) == .number) box.bottom = @floatCast(api.to_number(state, -1));
    pop(api, state, 1);
    api.get_field(state, box_idx, "left");
    if (@as(LuaType, @fromBackingInt(@intCast(api.value_type(state, -1)))) == .number) box.left = @floatCast(api.to_number(state, -1));
    pop(api, state, 1);
    return box;
}

fn barStyleField(api: Api, state: *State, table_idx: c_int, field: [*:0]const u8) BarStyle {
    var style = BarStyle{};
    api.get_field(state, table_idx, field);
    defer pop(api, state, 1);
    if (@as(LuaType, @fromBackingInt(@intCast(api.value_type(state, -1)))) != .table) return style;
    const style_idx = absoluteIndex(api, state, -1);
    style.fg = lua_mod.parseColorField(api, state, style_idx, "fg");
    style.bg = lua_mod.parseColorField(api, state, style_idx, "bg");
    style.border = lua_mod.parseColorField(api, state, style_idx, "border");
    style.selection_accent = lua_mod.parseColorField(api, state, style_idx, "selection_accent");
    if (overlayRowNumberField(api, state, style_idx, "alpha")) |alpha| {
        if (std.math.isFinite(alpha)) style.alpha = @as(u8, @intFromFloat(std.math.clamp(alpha, 0, 255)));
    }
    style.close_fg = lua_mod.parseColorField(api, state, style_idx, "close_fg");
    style.close_bg = lua_mod.parseColorField(api, state, style_idx, "close_bg");
    style.close_hover_fg = lua_mod.parseColorField(api, state, style_idx, "close_hover_fg");
    style.close_hover_bg = lua_mod.parseColorField(api, state, style_idx, "close_hover_bg");
    api.get_field(state, style_idx, "radius");
    if (@as(LuaType, @fromBackingInt(@intCast(api.value_type(state, -1)))) == .number) style.radius = @floatCast(api.to_number(state, -1));
    pop(api, state, 1);
    api.get_field(state, style_idx, "close_radius");
    if (@as(LuaType, @fromBackingInt(@intCast(api.value_type(state, -1)))) == .number) style.close_radius = @floatCast(api.to_number(state, -1));
    pop(api, state, 1);
    api.get_field(state, style_idx, "bold");
    style.bold = api.to_boolean(state, -1) != 0;
    pop(api, state, 1);
    style.padding = barBoxField(api, state, style_idx, "padding");
    style.margin = barBoxField(api, state, style_idx, "margin");
    return style;
}

fn topLevelBarLayout(api: Api, state: *State, table_idx: c_int) BarLayout {
    return .{
        .padding = barBoxField(api, state, table_idx, "padding"),
        .margin = barBoxField(api, state, table_idx, "margin"),
    };
}

fn copySegmentArray(parsed: []const bar.Segment, dst: []bar.Segment, text_storage: []u8, id_storage: [][128]u8) struct { len: usize, used: usize } {
    var seg_count: usize = 0;
    var text_used: usize = 0;
    for (parsed) |seg| {
        if (seg_count >= dst.len or seg.text.len == 0) break;
        if (text_used + seg.text.len > text_storage.len) break;
        fastmem.copy(u8, text_storage[text_used .. text_used + seg.text.len], seg.text);
        dst[seg_count] = seg;
        dst[seg_count].text = text_storage[text_used .. text_used + seg.text.len];
        if (seg.id) |id| {
            const id_len = @min(id.len, id_storage[seg_count].len);
            fastmem.copy(u8, id_storage[seg_count][0..id_len], id[0..id_len]);
            dst[seg_count].id = id_storage[seg_count][0..id_len];
        }
        seg_count += 1;
        text_used += seg.text.len;
    }
    return .{ .len = seg_count, .used = text_used };
}

fn fillBarSegmentView(dst: *BarSegmentView, api: Api, state: *State, item_idx: c_int, text_buf: []u8, scratch: *BarWidgetScratch) void {
    resetBarSegmentView(dst);
    dst.style = barStyleField(api, state, item_idx, "style");
    api.get_field(state, item_idx, "window_action");
    if (@as(LuaType, @fromBackingInt(@intCast(api.value_type(state, -1)))) == .string) {
        var action_len: usize = 0;
        if (api.to_lstring(state, -1, &action_len)) |ptr| {
            if (std.mem.eql(u8, ptr[0..action_len], "maximize")) {
                dst.window_action = .maximize;
            }
        }
    }
    lua_mod.pop(api, state, 1);
    const parsed = topBarSegmentFromLuaItem(api, state, item_idx, text_buf);
    const text_len = @min(parsed.text.len, dst.text_storage.len);
    fastmem.copy(u8, dst.text_storage[0..text_len], parsed.text[0..text_len]);
    dst.segment = parsed;
    dst.segment.text = dst.text_storage[0..text_len];
    if (parsed.id) |id| {
        const id_len = @min(id.len, dst.id_storage.len);
        fastmem.copy(u8, dst.id_storage[0..id_len], id[0..id_len]);
        dst.segment.id = dst.id_storage[0..id_len];
    }
    if (segmentArrayFieldIndex(api, state, item_idx)) |segments_idx| {
        const parsed_segments = lua_mod.parseSegmentArray(api, state, scratch.seg_buf_16[0..], scratch.seg_text_buf_1024[0..], segments_idx);
        const copied = copySegmentArray(parsed_segments, dst.segments[0..], dst.segments_text_storage[0..], dst.segments_id_storage[0..]);
        dst.segments_len = copied.len;
        pop(api, state, 1);
    }
}

fn fillBarTabView(dst: *BarTabView, api: Api, state: *State, item_idx: c_int, text_buf: []u8, scratch: *BarWidgetScratch) void {
    resetBarTabView(dst);
    dst.style = barStyleField(api, state, item_idx, "style");
    dst.fallback_style = barStyleField(api, state, item_idx, "fallback_style");
    const parsed = topBarSegmentFromLuaItem(api, state, item_idx, text_buf);
    const text_len = @min(parsed.text.len, dst.text_storage.len);
    fastmem.copy(u8, dst.text_storage[0..text_len], parsed.text[0..text_len]);
    dst.segment = parsed;
    dst.segment.text = dst.text_storage[0..text_len];
    if (parsed.id) |id| {
        const id_len = @min(id.len, dst.id_storage.len);
        fastmem.copy(u8, dst.id_storage[0..id_len], id[0..id_len]);
        dst.segment.id = dst.id_storage[0..id_len];
    }
    if (segmentArrayFieldIndex(api, state, item_idx)) |segments_idx| {
        const parsed_segments = lua_mod.parseSegmentArray(api, state, scratch.seg_buf_16[0..], scratch.seg_text_buf_1024[0..], segments_idx);
        const copied = copySegmentArray(parsed_segments, dst.segments[0..], dst.segments_text_storage[0..], dst.segments_id_storage[0..]);
        dst.segments_len = copied.len;
        pop(api, state, 1);
    }
}

fn parseBarWidgetView(dst: *BarWidgetView, api: Api, state: *State, table_idx: c_int, text_buf: []u8, scratch: *BarWidgetScratch) void {
    resetBarWidgetView(dst);

    api.get_field(state, table_idx, "layout");
    if (@as(LuaType, @fromBackingInt(@intCast(api.value_type(state, -1)))) == .table) {
        const layout_idx = lua_mod.absoluteIndex(api, state, -1);
        dst.layout = topLevelBarLayout(api, state, layout_idx);
    }
    pop(api, state, 1);

    dst.style = barStyleField(api, state, table_idx, "style");

    api.get_field(state, table_idx, "items");
    defer pop(api, state, 1);
    if (@as(LuaType, @fromBackingInt(@intCast(api.value_type(state, -1)))) != .table) return;
    const items_idx = absoluteIndex(api, state, -1);

    var item_i: c_int = 1;
    while (dst.len < dst.items.len) : (item_i += 1) {
        api.rawgeti(state, items_idx, item_i);
        if (@as(LuaType, @fromBackingInt(@intCast(api.value_type(state, -1)))) == .nil_type) {
            lua_mod.pop(api, state, 1);
            break;
        }
        defer lua_mod.pop(api, state, 1);
        if (@as(LuaType, @fromBackingInt(@intCast(api.value_type(state, -1)))) != .table) continue;
        const item_idx = absoluteIndex(api, state, -1);

        api.get_field(state, item_idx, "kind");
        var item_kind: BarItemKind = .segment;
        var kind_len: usize = 0;
        if (api.to_lstring(state, -1, &kind_len)) |ptr| {
            const kind = ptr[0..kind_len];
            if (std.mem.eql(u8, kind, "spacer")) {
                item_kind = .spacer;
            } else if (std.mem.eql(u8, kind, "tabs")) {
                item_kind = .tabs;
            }
        }
        lua_mod.pop(api, state, 1);

        const item_ptr = &dst.items[dst.len];
        resetBarItemView(item_ptr);
        if (item_kind == .spacer) {
            item_ptr.kind = .spacer;
        } else if (item_kind == .tabs) {
            item_ptr.kind = .tabs;
            item_ptr.tabs.style = barStyleField(api, state, item_idx, "style");
            api.get_field(state, item_idx, "fit");
            var fit_len: usize = 0;
            const fit_ptr = api.to_lstring(state, -1, &fit_len);
            item_ptr.tabs.fit_content = fit_ptr != null and std.mem.eql(u8, fit_ptr.?[0..fit_len], "content");
            lua_mod.pop(api, state, 1);

            api.get_field(state, item_idx, "max_width");
            if (@as(LuaType, @fromBackingInt(@intCast(api.value_type(state, -1)))) == .number) {
                item_ptr.tabs.max_width = @max(0, @as(f32, @floatCast(api.to_number(state, -1))));
            }
            lua_mod.pop(api, state, 1);

            api.get_field(state, item_idx, "tabs");
            if (@as(LuaType, @fromBackingInt(@intCast(api.value_type(state, -1)))) == .table) {
                const tabs_idx = absoluteIndex(api, state, -1);
                var tab_i: c_int = 1;
                while (item_ptr.tabs.len < item_ptr.tabs.tabs.len) : (tab_i += 1) {
                    api.rawgeti(state, tabs_idx, tab_i);
                    if (@as(LuaType, @fromBackingInt(@intCast(api.value_type(state, -1)))) == .nil_type) {
                        lua_mod.pop(api, state, 1);
                        break;
                    }
                    defer lua_mod.pop(api, state, 1);
                    if (@as(LuaType, @fromBackingInt(@intCast(api.value_type(state, -1)))) != .table) continue;
                    const tab_idx = absoluteIndex(api, state, -1);
                    fillBarTabView(&item_ptr.tabs.tabs[item_ptr.tabs.len], api, state, tab_idx, text_buf, scratch);
                    item_ptr.tabs.len += 1;
                }
            }
            lua_mod.pop(api, state, 1);
        } else {
            item_ptr.kind = .segment;
            fillBarSegmentView(&item_ptr.segment, api, state, item_idx, text_buf, scratch);
        }

        dst.len += 1;
    }
}

fn segmentArrayTextLen(segments: []const bar.Segment) usize {
    var total: usize = 0;
    for (segments) |seg| total += seg.text.len;
    return total;
}

fn segmentArrayCodepoints(segments: []const bar.Segment) usize {
    var total: usize = 0;
    for (segments) |seg| total += countCodepoints(seg.text);
    return total;
}

fn segmentArrayFieldIndex(api: Api, state: *State, item_idx: c_int) ?c_int {
    api.get_field(state, item_idx, "segments");
    if (@as(LuaType, @fromBackingInt(@intCast(api.value_type(state, -1)))) == .table) {
        return absoluteIndex(api, state, -1);
    }
    pop(api, state, 1);
    return null;
}

fn drawSegmentArray(renderer: *FtRenderer, x: f32, y: f32, max_width: f32, segments: []const bar.Segment, default_fg: ghostty.ColorRgb) void {
    var cursor_x = x;
    for (segments) |seg| {
        if (seg.text.len == 0) continue;
        const seg_w = renderer.measureUiLabel(seg.text, seg.bold);
        if (cursor_x + seg_w > x + max_width + 0.01) break;
        const fg = seg.fg orelse default_fg;
        renderer.drawUiLabel(cursor_x, y, seg.text, fg.r, fg.g, fg.b, seg.bold);
        c.sgl_load_default_pipeline();
        cursor_x += seg_w;
    }
}

fn cacheBarSegmentArray(cache: *BarCache, renderer: *FtRenderer, x: f32, max_width: f32, segments: []const bar.Segment, tab_index: ?usize, window_action: BarWindowAction) void {
    var cursor_x = x;
    for (segments) |seg| {
        if (seg.text.len == 0) continue;
        const seg_w = renderer.measureUiLabel(seg.text, seg.bold);
        if (cursor_x + seg_w > x + max_width + 0.01) break;
        if (seg.id != null or tab_index != null or window_action != .none) {
            cacheBarHitRegion(cache, cursor_x, seg_w, null, 0.0, tab_index, seg.id, window_action);
        }
        cursor_x += seg_w;
    }
}

fn topBarSegmentFromLuaItem(api: Api, state: *State, item_idx: c_int, text_buf: []u8) bar.Segment {
    var seg = bar.Segment{ .text = "" };

    api.get_field(state, item_idx, "text");
    if (@as(LuaType, @fromBackingInt(@intCast(api.value_type(state, -1)))) == .string) {
        var len: usize = 0;
        if (api.to_lstring(state, -1, &len)) |ptr| {
            const n = @min(len, text_buf.len);
            fastmem.copy(u8, text_buf[0..n], ptr[0..n]);
            seg.text = text_buf[0..n];
        }
    }
    lua_mod.pop(api, state, 1);

    api.get_field(state, item_idx, "bold");
    seg.bold = api.to_boolean(state, -1) != 0;
    lua_mod.pop(api, state, 1);

    seg.fg = lua_mod.parseColorField(api, state, item_idx, "fg");
    seg.bg = lua_mod.parseColorField(api, state, item_idx, "bg");

    api.get_field(state, item_idx, "id");
    if (@as(LuaType, @fromBackingInt(@intCast(api.value_type(state, -1)))) == .string) {
        var len: usize = 0;
        if (api.to_lstring(state, -1, &len)) |ptr| {
            seg.id = ptr[0..len];
        }
    }
    lua_mod.pop(api, state, 1);

    return seg;
}

const BarCache = struct {
    enabled: bool = false,
    width: f32 = 0,
    height: f32 = 0,
    y: f32 = 0,
    hit_count: usize = 0,
    hits: [MAX_BAR_HIT_REGIONS]CachedBarHitRegion = @splat(.{}),
};

// Historical helper names retained at paint/cache call sites. Counts are
// display columns, and truncation never splits a Ghostty grapheme cluster.
fn takeCodepoints(text: []const u8, count: usize) []const u8 {
    if (count == 0) return "";
    var used_bytes: usize = 0;
    var columns: usize = 0;
    while (text_width.next(text[used_bytes..])) |cluster| {
        if (cluster.width > count - columns) break;
        used_bytes += cluster.len;
        columns += cluster.width;
    }
    return text[0..used_bytes];
}

fn takeTrailingCodepoints(text: []const u8, count: usize) []const u8 {
    if (count == 0) return "";
    var remaining = text_width.width(text);
    var used_bytes: usize = 0;
    while (remaining > count) {
        const cluster = text_width.next(text[used_bytes..]) orelse break;
        used_bytes += cluster.len;
        remaining -= cluster.width;
    }
    return text[used_bytes..];
}

fn countCodepoints(text: []const u8) usize {
    return text_width.width(text);
}

fn fitTabLabel(text: []const u8, max_chars: usize, out_buf: []u8) []const u8 {
    const ellipsis = "...";
    if (max_chars == 0) return "";

    const full = takeCodepoints(text, max_chars);
    if (full.len == text.len) return full;

    if (max_chars <= ellipsis.len) {
        const n = @min(max_chars, out_buf.len);
        fastmem.copy(u8, out_buf[0..n], ellipsis[0..n]);
        return out_buf[0..n];
    }

    const prefix = takeCodepoints(text, max_chars - ellipsis.len);
    const total = prefix.len + ellipsis.len;
    if (total > out_buf.len) {
        return takeCodepoints(text, max_chars);
    }

    fastmem.copy(u8, out_buf[0..prefix.len], prefix);
    fastmem.copy(u8, out_buf[prefix.len..total], ellipsis);
    return out_buf[0..total];
}

test "native label fitting uses shared columns without splitting graphemes" {
    try std.testing.expectEqual(@as(usize, 4), countCodepoints("中文"));
    try std.testing.expectEqual(@as(usize, 1), countCodepoints("e\u{301}"));
    try std.testing.expectEqualStrings("e\u{301}", takeCodepoints("e\u{301}中x", 2));
    try std.testing.expectEqualStrings("中", takeTrailingCodepoints("A中", 2));
    try std.testing.expectEqualStrings("B", takeTrailingCodepoints("A中B", 2));
    const family = "👨\u{200D}👩\u{200D}👧";
    try std.testing.expectEqualStrings("", takeCodepoints(family, 1));
    try std.testing.expectEqualStrings(family, takeCodepoints(family, 2));
    var buffer: [64]u8 = undefined;
    try std.testing.expectEqualStrings("中...", fitTabLabel("中文abc", 5, &buffer));
    try std.testing.expectEqualStrings("e\u{301}...", fitTabLabel("e\u{301}abcd", 4, &buffer));
    try std.testing.expectEqualStrings("中文", fitTabLabel("中文", 4, &buffer));
}

fn absoluteIndex(api: lua_mod.Api, state: *lua_mod.State, idx: c_int) c_int {
    if (idx > 0 or idx <= LUA_GLOBALSINDEX) return idx;
    return api.get_top(state) + idx + 1;
}

fn pop(api: lua_mod.Api, state: *lua_mod.State, count: c_int) void {
    api.set_top(state, -count - 1);
}

fn parseHexColor(text: []const u8) ?ghostty.ColorRgb {
    if (text.len != 7 or text[0] != '#') return null;
    const r = std.fmt.parseInt(u8, text[1..3], 16) catch return null;
    const g = std.fmt.parseInt(u8, text[3..5], 16) catch return null;
    const b = std.fmt.parseInt(u8, text[5..7], 16) catch return null;
    return .{ .r = r, .g = g, .b = b };
}

fn overlayRowNumberField(api: lua_mod.Api, state: *lua_mod.State, row_idx: c_int, field: [*:0]const u8) ?f32 {
    api.get_field(state, row_idx, field);
    defer pop(api, state, 1);
    if (@as(LuaType, @fromBackingInt(@intCast(api.value_type(state, -1)))) != .number) return null;
    return @floatCast(api.to_number(state, -1));
}

fn overlayScrollbar(surface: *ClaySurface, index: usize) ?OverlayScrollbar {
    const node = &surface.nodes[index];
    if (node.scrollbar_id.length <= 0) return null;
    const b = surface.visibleBounds(index) orelse return null;
    const hit_width = @min(b.width, @max(@as(f32, 8), surface.cell_w));
    const bar_width = @min(@as(f32, 5), @max(@as(f32, 3), hit_width - 2));
    const x = b.x + b.width - hit_width;
    const track_y = b.y + 2;
    const track_height = @max(@as(f32, 1), b.height - 4);
    const ratio = std.math.clamp(node.scrollbar_thumb_ratio, 0, 1);
    const size = std.math.clamp(node.scrollbar_thumb_size, 0, 1);
    const thumb_height = @min(track_height, @max(@as(f32, 12), track_height * size));
    const track = node.scrollbar_track_color;
    const thumb = node.scrollbar_thumb_color;
    const fallback: ghostty.ColorRgb = .{ .r = 90, .g = 99, .b = 117 };
    return .{
        .id = node.scrollbar_id.chars[0..@intCast(node.scrollbar_id.length)],
        .stack_index = surface.owner_index,
        .x = x,
        .width = hit_width,
        .y = track_y,
        .height = track_height,
        .bar_x = x + hit_width - bar_width - 1,
        .bar_width = bar_width,
        .thumb_y = track_y + ratio * (track_height - thumb_height),
        .thumb_height = thumb_height,
        .track_color = if (track.a > 0) .{ .r = clayChannel(track.r), .g = clayChannel(track.g), .b = clayChannel(track.b) } else fallback,
        .thumb_color = if (thumb.a > 0) .{ .r = clayChannel(thumb.r), .g = clayChannel(thumb.g), .b = clayChannel(thumb.b) } else fallback,
    };
}

fn drawOverlayScrollbar(scrollbar: OverlayScrollbar) void {
    const radius = scrollbar.bar_width * 0.5;
    const track = scrollbar.track_color;
    const thumb = scrollbar.thumb_color;
    drawRoundedRect(scrollbar.bar_x, scrollbar.y, scrollbar.bar_width, scrollbar.height, radius, track.r, track.g, track.b, 100);
    drawRoundedRect(scrollbar.bar_x, scrollbar.thumb_y, scrollbar.bar_width, scrollbar.thumb_height, radius, thumb.r, thumb.g, thumb.b, 255);
}

fn overlayHit(surface: *ClaySurface, target: ClaySurface.Target, mouse_x: f32, mouse_y: f32) ?OverlayHit {
    const index = surface.hitTest(target, mouse_x, mouse_y) orelse return null;
    return .{ .id = surface.nodeId(index), .stack_index = surface.owner_index, .text_cursor = surface.nodes[index].text_cursor };
}

fn overlayScrollbarAt(surface: *ClaySurface, mouse_x: f32, mouse_y: f32) ?OverlayScrollbar {
    var index = surface.len;
    while (index > 0) {
        index -= 1;
        const scrollbar = overlayScrollbar(surface, index) orelse continue;
        if (mouse_x < scrollbar.x or mouse_x >= scrollbar.x + scrollbar.width) continue;
        if (mouse_y < scrollbar.y or mouse_y >= scrollbar.y + scrollbar.height) continue;
        return scrollbar;
    }
    return null;
}

/// Topmost clickable overlay node under the pointer.
fn hitTestOverlay(mouse_x: f32, mouse_y: f32) ?OverlayHit {
    var i = g_overlay_surface_count;
    while (i > 0) {
        i -= 1;
        if (overlayHit(g_overlay_surfaces[i], .clickable, mouse_x, mouse_y)) |hit| return hit;
    }
    return null;
}

fn hitTestOverlayBackdrop(x: f32, y: f32) ?*ClaySurface {
    var i = g_overlay_surface_count;
    while (i > 0) {
        i -= 1;
        const surface = g_overlay_surfaces[i];
        // A higher panel covers the backdrop beneath it, including blank space.
        if (overlayHit(surface, .scroll, x, y) != null) return null;
        if (surface.overlay_backdrop == .none) continue;
        const area = surface.area;
        if (boundsContain(.{ .x = area.x, .y = area.y, .width = area.width, .height = area.height }, x, y)) return surface;
    }
    return null;
}

/// Clickable rows are the most specific wheel target within an overlay, then
/// its scroll viewports and panel. A higher overlay wins over lower rows.
fn hitTestOverlayWheel(mouse_x: f32, mouse_y: f32) ?OverlayHit {
    var i = g_overlay_surface_count;
    while (i > 0) {
        i -= 1;
        const surface = g_overlay_surfaces[i];
        if (overlayHit(surface, .clickable, mouse_x, mouse_y)) |hit| return hit;
        if (overlayHit(surface, .scroll, mouse_x, mouse_y)) |hit| return hit;
    }
    return null;
}

fn sessionNoticePanel(app: *App, line_count: usize) session_notice.Rect {
    return session_notice.panel(app.activeLayoutBounds(), @floatFromInt(app.ui_cell_width_px), @floatFromInt(app.ui_cell_height_px), line_count);
}

fn hitTestSessionNotice(app: *App, x: f32, y: f32) ?u64 {
    const value = app.session_notices.currentNative() orelse return null;
    // A modal owns the whole viewport, including empty space outside its panel.
    // Nonmodal overlays own their painted panels, not just clickable children.
    if (g_overlay_has_modal or hitTestOverlayWheel(x, y) != null) return null;
    var text: session_notice.Text = .{};
    text.format(value);
    return if (sessionNoticePanel(app, text.count).contains(x, y)) value.id else null;
}

fn drawSessionNotice(app: *App, renderer: *FtRenderer, value: session_notice.Notice, text: *const session_notice.Text) void {
    const panel = sessionNoticePanel(app, text.count);
    if (panel.width <= 0 or panel.height <= 0) return;
    const theme = &app.config.terminal_theme;
    const fg = theme.foreground;
    const bg = theme.background;
    const muted: ghostty.ColorRgb = .{
        .r = @intCast((@as(u16, fg.r) + bg.r) / 2),
        .g = @intCast((@as(u16, fg.g) + bg.g) / 2),
        .b = @intCast((@as(u16, fg.b) + bg.b) / 2),
    };
    const accent = if (value.state == .failed) theme.palette[1] else muted;
    c.sgl_scissor_rect(@intFromFloat(panel.x), @intFromFloat(panel.y), @intFromFloat(panel.width), @intFromFloat(panel.height), true);
    defer {
        c.sgl_scissor_rect(0, 0, c.sapp_width(), c.sapp_height(), true);
        c.sgl_load_default_pipeline();
    }
    drawBorderRect(panel.x, panel.y, panel.width, panel.height, bg.r, bg.g, bg.b, 255);
    if (g_mouse_over_window and panel.contains(g_mouse_x, g_mouse_y) and g_button_press.matches(.{ .notice = value.id }, "")) {
        drawPressTint(panel.x, panel.y, panel.width, panel.height, 0, fg);
    }
    drawBorderRect(panel.x, panel.y, panel.width, 2, accent.r, accent.g, accent.b, 255);
    const x = panel.x + renderer.ui_cell_w;
    var y = panel.y + renderer.ui_cell_h * 0.5;
    for (text.lines[0..text.count], 0..) |line, index| {
        const color = if (index == 0) accent else fg;
        renderer.drawUiLabel(x, y, line, color.r, color.g, color.b, false);
        y += renderer.ui_cell_h;
    }
}

fn bannerLabel(renderer: *FtRenderer, rect: session_notice.Rect, text: []const u8, color: ghostty.ColorRgb) void {
    if (rect.width < 1 or rect.height < 1) return;
    c.sgl_scissor_rect(@intFromFloat(rect.x), @intFromFloat(rect.y), @intFromFloat(rect.width), @intFromFloat(rect.height), true);
    renderer.drawUiLabel(rect.x + renderer.ui_cell_w * 0.25, rect.y + (rect.height - renderer.ui_cell_h) / 2, text, color.r, color.g, color.b, false);
    c.sgl_scissor_rect(0, 0, c.sapp_width(), c.sapp_height(), true);
}

fn takenGlobalDock(app: *App, pane: *Pane) bool {
    const term = pane.asTerminal() orelse return false;
    const pty = term.pty orelse return false;
    if (pty != .session or !pty.session.taken) return false;
    const mux = if (app.mux) |*value| value else return false;
    const location = mux.paneDock(pane) orelse return false;
    return location.scope == .global;
}

fn drawTakenDockBadge(app: *App, renderer: *FtRenderer, leaf: LayoutLeaf) void {
    const width = @min(@as(f32, @floatFromInt(leaf.bounds.width)), renderer.ui_cell_w * 10);
    const rect: session_notice.Rect = .{
        .x = @as(f32, @floatFromInt(leaf.bounds.x + leaf.bounds.width)) - width,
        .y = @floatFromInt(leaf.bounds.y),
        .width = width,
        .height = renderer.ui_cell_h * 1.25,
    };
    const bg = app.config.terminal_theme.background;
    drawBorderRect(rect.x, rect.y, rect.width, rect.height, bg.r, bg.g, bg.b, 230);
    bannerLabel(renderer, rect, "detached", app.config.terminal_theme.palette[3]);
}

/// One-line placeholder for an exited process.
fn drawDeadPaneFooter(app: *App, renderer: *FtRenderer, leaf: LayoutLeaf, value: dead_pane.State) void {
    const x: f32 = @floatFromInt(leaf.bounds.x);
    const w: f32 = @floatFromInt(leaf.bounds.width);
    const h: f32 = @floatFromInt(leaf.bounds.height);
    const row = renderer.ui_cell_h * 1.25;
    if (w <= renderer.ui_cell_w * 2 or h < row) return;
    const y = @as(f32, @floatFromInt(leaf.bounds.y)) + h - row;
    const theme = &app.config.terminal_theme;
    const fg = theme.foreground;
    const bg = theme.background;
    const accent = if (value.status orelse 0 == 0) theme.palette[4] else theme.palette[1];
    c.sgl_scissor_rect(@intFromFloat(x), @intFromFloat(y), @intFromFloat(w), @intFromFloat(row), true);
    defer {
        c.sgl_scissor_rect(0, 0, c.sapp_width(), c.sapp_height(), true);
        c.sgl_load_default_pipeline();
    }
    drawBorderRect(x, y, w, row, bg.r, bg.g, bg.b, 255);
    drawBorderRect(x, y, w, 1, accent.r, accent.g, accent.b, 255);
    var buf: [dead_pane.max_text]u8 = undefined;
    renderer.drawUiLabel(x + renderer.ui_cell_w * 0.5, y + renderer.ui_cell_h * 0.125, dead_pane.format(&buf, value), fg.r, fg.g, fg.b, false);
}

/// Topmost scrollbar under the pointer, unless a higher overlay's clickable
/// node covers it.
fn hitTestRoutableOverlayScrollbar(mouse_x: f32, mouse_y: f32) ?OverlayScrollbar {
    var i = g_overlay_surface_count;
    while (i > 0) {
        i -= 1;
        const surface = g_overlay_surfaces[i];
        if (overlayScrollbarAt(surface, mouse_x, mouse_y)) |scrollbar| return scrollbar;
        if (surface.hitTest(.clickable, mouse_x, mouse_y) != null) return null;
    }
    return null;
}

fn findOverlayScrollbar(id: []const u8, stack_index: usize) ?OverlayScrollbar {
    for (g_overlay_surfaces[0..g_overlay_surface_count]) |surface| {
        if (surface.owner_index != stack_index) continue;
        for (0..surface.len) |index| {
            const scrollbar = overlayScrollbar(surface, index) orelse continue;
            if (std.mem.eql(u8, scrollbar.id, id)) return scrollbar;
        }
    }
    return null;
}

fn updateOverlayHover(app: *App, mouse_x: f32, mouse_y: f32) void {
    if (hitTestOverlay(mouse_x, mouse_y)) |hit| {
        app.emitLuaBuiltInEvent("overlay:hover", .{ .overlay_node = .{ .id = hit.id, .index = hit.stack_index } });
    } else app.emitLuaBuiltInEvent("overlay:leave", .none);
}

const LuaPaneHit = struct {
    pane: *Pane,
    surface: *LuaPaneSurface,
    bounds: PaneBounds,
    id: ?[]const u8 = null,
    text_cursor: bool = false,
};

/// Pane order includes floating panes. Never look through an opaque terminal or
/// outside the pane scissor, even when a Clay node overflows its root.
fn luaPaneAt(leaves: []const LayoutLeaf, x: f32, y: f32) ?LuaPaneHit {
    var i = leaves.len;
    while (i > 0) {
        i -= 1;
        const leaf = leaves[i];
        if (x < @as(f32, @floatFromInt(leaf.bounds.x)) or y < @as(f32, @floatFromInt(leaf.bounds.y)) or
            x >= @as(f32, @floatFromInt(leaf.bounds.x + leaf.bounds.width)) or y >= @as(f32, @floatFromInt(leaf.bounds.y + leaf.bounds.height))) continue;
        const surface = leaf.pane.asLua() orelse return null;
        var hit: LuaPaneHit = .{ .pane = leaf.pane, .surface = surface, .bounds = leaf.bounds };
        if (surface.clayState()) |tree| if (tree.active) {
            if (tree.hitTest(.clickable_root, x, y)) |node| {
                hit.id = tree.nodeId(node);
                hit.text_cursor = tree.nodes[node].text_cursor;
            }
        };
        return hit;
    }
    return null;
}

fn hitTestLuaPane(app: *App, x: f32, y: f32) ?LuaPaneHit {
    var buf: [MAX_LAYOUT_LEAVES]LayoutLeaf = undefined;
    return luaPaneAt(app.computeActiveLayout(&buf), x, y);
}

const LuaPanePointer = @import("../app/lua_panes.zig").Pointer;

fn queueLuaPanePointer(app: *App, hit: LuaPaneHit, kind: @FieldType(LuaPanePointer, "kind"), x: f32, y: f32, extra: struct { button: LuaPanePointer.Button = .left, delta: f32 = 0 }) void {
    const id = if (hit.id) |value| app.allocator.dupe(u8, value) catch return else null;
    if (!app.enqueueMouse(.{ .lua_pane_pointer = .{
        .pane_id = hit.pane.id,
        .generation = hit.surface.runtime_generation,
        .revision = hit.surface.revision,
        .layout_generation = app.currentLayoutGeneration(),
        .kind = kind,
        .id = id,
        .x = x,
        .y = y,
        .button = extra.button,
        .delta = extra.delta,
    } })) if (id) |value| app.allocator.free(value);
}

fn panePointerBlocked(app: *App, x: f32, y: f32) bool {
    return !g_mouse_over_window or g_block_all_mouse_until_up or g_block_left_mouse_until_up or
        g_drag_node != null or g_scrollbar_drag_pane != null or g_overlay_scrollbar_drag_id_len > 0 or
        g_selection_pointer_active or quick_select.inputActive(app) or sidebarContains(x, y) or
        topBarHitTest(app, x, y, c.sapp_widthf()).inBar() or bottomBarHitTest(app, x, y, c.sapp_widthf()).inBar() or
        hitTestOverlayWheel(x, y) != null or (g_clay_surface.active and g_clay_surface.owner_index == 0) or
        floatingPillAt(app, x, y) != null;
}

fn luaPanePointerBlocked(app: *App, x: f32, y: f32) bool {
    return panePointerBlocked(app, x, y) or app.hitTestDividerAt(x, y, 6) != null;
}

/// Queue only pointer transitions. Re-probing after layout/overlay rendering
/// clears occluded/retired hover without waking clean panes forever.
fn updateLuaPaneHover(app: *App) void {
    const mux = if (app.mux) |*m| m else return;
    var hit: ?LuaPaneHit = null;
    var probed = false;
    var panes = mux.paneIterator();
    while (panes.next()) |pane| {
        const surface = pane.asLua() orelse continue;
        if (surface.ref < 0) continue;
        if (!probed) {
            probed = true;
            hit = if (luaPanePointerBlocked(app, g_mouse_x, g_mouse_y)) null else hitTestLuaPane(app, g_mouse_x, g_mouse_y);
        }
        if (hit) |target| if (target.pane == pane) {
            const x = g_mouse_x - @as(f32, @floatFromInt(target.bounds.x));
            const y = g_mouse_y - @as(f32, @floatFromInt(target.bounds.y));
            const same_id = if (target.id) |id| (if (surface.hovered_id) |old| std.mem.eql(u8, id, old) else false) else surface.hovered_id == null;
            if (!same_id or surface.pointer_x != x or surface.pointer_y != y) queueLuaPanePointer(app, target, .hover, x, y, .{});
            continue;
        };
        if (surface.hovered_id != null or surface.pointer_x >= 0 or surface.pointer_y >= 0) {
            queueLuaPanePointer(app, .{ .pane = pane, .surface = surface, .bounds = .{ .x = 0, .y = 0, .width = 0, .height = 0 } }, .hover, -1, -1, .{});
        }
    }
}

test "Lua pane pointer hit testing clips roots and respects opaque pane order" {
    var tree: ClaySurface = .{ .active = true, .area = .{ .x = 100, .y = 50, .width = 100, .height = 100 } };
    defer tree.deinit();
    tree.context = clay.hollow_clay_create();
    tree.nodes[0] = std.mem.zeroes(clay.HollowClayNode);
    tree.nodes[0].width = 300;
    tree.nodes[0].height = 30;
    tree.nodes[0].clickable = true;
    tree.nodes[0].id = .{ .chars = "layout:1:button", .length = 15 };
    tree.len = 1;
    _ = tree.layout(100, 100, 10, 20, 0);
    var surface: LuaPaneSurface = .{ .clay = &tree };
    var pane = Pane.initLua(std.testing.allocator, &surface);
    var terminal = Pane.init(std.testing.allocator);
    const leaves = [_]LayoutLeaf{
        .{ .pane = &pane, .bounds = .{ .x = 100, .y = 50, .width = 100, .height = 100 } },
        .{ .pane = &terminal, .bounds = .{ .x = 120, .y = 50, .width = 20, .height = 30 } },
    };
    try std.testing.expectEqualStrings("layout:1:button", luaPaneAt(&leaves, 110, 60).?.id.?);
    try std.testing.expect(luaPaneAt(&leaves, 125, 60) == null);
    try std.testing.expect(luaPaneAt(&leaves, 99, 60) == null);
    try std.testing.expect(luaPaneAt(&leaves, 205, 60) == null);
    try std.testing.expect(luaPaneAt(&leaves, 150, 100).?.id == null);
    // Pane roots can be buttons; overlay root semantics remain unchanged.
    try std.testing.expect(tree.hitTest(.clickable, 110, 60) == null);
    tree.active = false;
    try std.testing.expect(luaPaneAt(&leaves, 110, 60).?.id == null);
}

fn boundsContain(b: ui_semantics.Bounds, x: f32, y: f32) bool {
    return x >= b.x and x < b.x + b.width and y >= b.y and y < b.y + b.height;
}

fn sidebarContains(x: f32, y: f32) bool {
    const panel = g_sidebar_bounds orelse return false;
    return boundsContain(panel, x, y);
}

// Reuse the same clipped Clay hit-testing semantics as Lua panes.
fn hitTestSidebar(x: f32, y: f32) ?[]const u8 {
    if (!g_sidebar_clay.active or !sidebarContains(x, y)) return null;
    const index = g_sidebar_clay.hitTest(.clickable_root, x, y) orelse return null;
    if (index == 0) return null;
    return g_sidebar_clay.nodeId(index);
}

/// Hover is still exposed as sidebar events, but node identity is now Clay's.
fn updateSidebarHover(app: *App, x: f32, y: f32, modifiers: u32, covered: bool) void {
    if (!covered) {
        if (hitTestSidebar(x, y)) |id| {
            g_sidebar_hovered = true;
            app.emitLuaBuiltInEvent("sidebar:hover", .{ .sidebar_node = .{ .id = id, .mods = ghosttyMods(modifiers), .shifted = (modifiers & c.SAPP_MODIFIER_SHIFT) != 0 } });
            return;
        }
    }
    if (!g_sidebar_hovered) return;
    g_sidebar_hovered = false;
    app.emitLuaBuiltInEvent("sidebar:leave", .none);
}

test "sidebar Clay hit testing rejects points outside the edge rectangle" {
    const previous_bounds = g_sidebar_bounds;
    const previous_active = g_sidebar_clay.active;
    defer {
        g_sidebar_bounds = previous_bounds;
        g_sidebar_clay.active = previous_active;
    }
    g_sidebar_clay.active = false;
    g_sidebar_bounds = .{ .x = 0, .y = 20, .width = 100, .height = 50 };
    try std.testing.expect(sidebarContains(10, 30));
    try std.testing.expect(!sidebarContains(105, 30));
    try std.testing.expect(!sidebarContains(10, 72));
    try std.testing.expect(hitTestSidebar(10, 30) == null);
    try std.testing.expect(hitTestSidebar(105, 30) == null);
}

test "overlay input queries painted Clay surfaces from the top of the stack" {
    const static = struct {
        fn str(text: []const u8) clay.Clay_String {
            return .{ .chars = text.ptr, .length = @intCast(text.len), .isStaticallyAllocated = true };
        }
        fn box(kind: c_int, width: f32, height: f32, children: c_int, id: []const u8) clay.HollowClayNode {
            var node = std.mem.zeroes(clay.HollowClayNode);
            node.kind = kind;
            node.width = width;
            node.height = height;
            node.children = children;
            node.id = str(id);
            node.scrollbar_thumb_size = 1;
            return node;
        }
    };
    var lower: ClaySurface = .{ .owner_index = 1, .area = .{ .x = 0, .y = 0, .width = 200, .height = 200 } };
    var upper: ClaySurface = .{ .owner_index = 2, .area = .{ .x = 60, .y = 0, .width = 200, .height = 200 } };
    defer lower.deinit();
    defer upper.deinit();
    lower.context = clay.hollow_clay_create();
    upper.context = clay.hollow_clay_create();
    lower.nodes[0] = static.box(0, 100, 100, 1, "layout:1:root");
    lower.nodes[0].scrollbar_id = static.str("layout:1:bar");
    lower.nodes[1] = static.box(1, 100, 40, 0, "layout:1:row");
    lower.nodes[1].clickable = true;
    lower.len = 2;
    upper.nodes[0] = static.box(0, 50, 50, 1, "layout:2:root");
    upper.nodes[1] = static.box(1, 50, 20, 0, "layout:2:row");
    upper.nodes[1].clickable = true;
    upper.len = 2;
    _ = lower.layout(200, 200, 8, 19, 0);
    _ = upper.layout(200, 200, 8, 19, 0);
    try std.testing.expect(!clay.hollow_clay_failed(lower.context) and !clay.hollow_clay_failed(upper.context));
    g_overlay_surfaces[0] = &lower;
    g_overlay_surfaces[1] = &upper;
    g_overlay_surface_count = 2;
    defer g_overlay_surface_count = 0;

    try std.testing.expectEqualStrings("layout:1:row", hitTestOverlay(5, 5).?.id);
    try std.testing.expectEqualStrings("layout:2:row", hitTestOverlay(70, 10).?.id);
    try std.testing.expectEqualStrings("layout:1:row", hitTestOverlay(70, 30).?.id);
    try std.testing.expect(hitTestOverlay(150, 150) == null);
    // A higher overlay's panel beats clickable rows beneath it for the wheel.
    try std.testing.expectEqualStrings("layout:2:root", hitTestOverlayWheel(70, 30).?.id);
    try std.testing.expectEqual(@as(usize, 2), hitTestOverlayWheel(70, 30).?.stack_index);
    try std.testing.expectEqualStrings("layout:1:row", hitTestOverlayWheel(5, 30).?.id);
    try std.testing.expectEqualStrings("layout:1:root", hitTestOverlayWheel(5, 60).?.id);
    try std.testing.expect(hitTestOverlayWheel(150, 150) == null);

    lower.overlay_backdrop = .dismiss;
    try std.testing.expect(hitTestOverlayBackdrop(70, 30) == null); // Blank upper panel.
    try std.testing.expect(hitTestOverlayBackdrop(150, 150) == &lower);
    upper.overlay_backdrop = .keep;
    try std.testing.expect(hitTestOverlayBackdrop(70, 60) == &upper); // Disabled upper backdrop covers lower panel.
    try std.testing.expect(hitTestOverlayBackdrop(5, 60) == null); // Inside lower panel, outside upper backdrop.
    try std.testing.expect(hitTestOverlayBackdrop(250, 250) == null);

    const scrollbar = hitTestRoutableOverlayScrollbar(95, 60).?;
    try std.testing.expectEqualStrings("layout:1:bar", scrollbar.id);
    try std.testing.expectEqual(@as(usize, 1), scrollbar.stack_index);
    try std.testing.expectEqual(@as(f32, 92), scrollbar.x);
    // A higher overlay's clickable row covers the lower scrollbar.
    try std.testing.expect(hitTestRoutableOverlayScrollbar(95, 10) == null);
    try std.testing.expect(findOverlayScrollbar("layout:1:bar", 1) != null);
    try std.testing.expect(findOverlayScrollbar("layout:1:bar", 2) == null);
    try std.testing.expectEqual(@as(f32, 0), overlayScrollbarRatio(scrollbar, 60, 10));
}

fn roundedRectRowInset(h: f32, radius: f32, sample_y: f32) f32 {
    if (radius <= 0.5) return 0.0;

    var inset: f32 = 0.0;
    if (sample_y < radius) {
        const dy = radius - sample_y;
        inset = radius - @sqrt(@max(@as(f32, 0.0), radius * radius - dy * dy));
    } else if (sample_y > h - radius) {
        const dy = sample_y - (h - radius);
        inset = radius - @sqrt(@max(@as(f32, 0.0), radius * radius - dy * dy));
    }
    return inset;
}

/// Map the same framebuffer coordinates into either the sharp or blurred scene.
fn widgetSceneQuad(x: f32, y: f32, w: f32, h: f32) void {
    const width, const height = .{ c.sapp_widthf(), c.sapp_heightf() };
    const left = x / width;
    const right = (x + w) / width;
    const v0 = if (post_shader.y_is_down) y / height else 1 - y / height;
    const v1 = if (post_shader.y_is_down) (y + h) / height else 1 - (y + h) / height;
    c.sgl_v2f_t2f(x, y, left, v0);
    c.sgl_v2f_t2f(x + w, y, right, v0);
    c.sgl_v2f_t2f(x + w, y + h, right, v1);
    c.sgl_v2f_t2f(x, y + h, left, v1);
}

fn queueWidgetBlur(b: clay.Clay_BoundingBox, radius: f32, clip: clay.Clay_BoundingBox) void {
    if (b.width <= 0 or b.height <= 0 or clip.width <= 0 or clip.height <= 0) return;
    const r = @min(radius, @min(b.width, b.height) * 0.5);
    c.sgl_layer(2);
    c.sgl_scissor_rect(@intFromFloat(clip.x), @intFromFloat(clip.y), @intFromFloat(clip.width), @intFromFloat(clip.height), true);
    c.sgl_load_pipeline(g_widget_scene_pip);
    c.sgl_enable_texture();
    c.sgl_texture(g_widget_blur.blurredTexture(), g_widget_blur.sampler);
    c.sgl_c4b(255, 255, 255, 255);
    c.sgl_begin_quads();
    // Use the same pixel rows as the rounded tint fill, excluding its fringe.
    const rows: u32 = @intFromFloat(b.height);
    const corners: u32 = if (r > 0.5) @min(rows / 2, @as(u32, @intFromFloat(@ceil(r)))) else 0;
    for (0..corners) |row| {
        const dy: f32 = @floatFromInt(row);
        const inset = @ceil(roundedRectRowInset(b.height, r, dy + 0.5));
        if (b.width > 2 * inset) {
            widgetSceneQuad(b.x + inset, b.y + dy, b.width - 2 * inset, 1);
            widgetSceneQuad(b.x + inset, b.y + b.height - dy - 1, b.width - 2 * inset, 1);
        }
    }
    if (rows > 2 * corners) {
        const dy: f32 = @floatFromInt(corners);
        widgetSceneQuad(b.x, b.y + dy, b.width, b.height - 2 * dy);
    }
    c.sgl_end();
    c.sgl_disable_texture();
    c.sgl_load_default_pipeline();
    c.sgl_layer(1);
}

fn drawRoundedRect(x: f32, y: f32, w: f32, h: f32, radius: f32, r: u8, g: u8, b: u8, a: u8) void {
    drawRoundedRectWithAlphaMode(x, y, w, h, radius, r, g, b, a, false);
}

fn drawRoundedRectWithAlphaMode(x: f32, y: f32, w: f32, h: f32, radius: f32, r: u8, g: u8, b: u8, a: u8, preserve_alpha: bool) void {
    if (w <= 0 or h <= 0) return;
    const clamped_radius = @min(radius, @min(w, h) * 0.5);
    if (clamped_radius <= 0.5) {
        drawBorderRectWithAlphaMode(x, y, w, h, r, g, b, a, preserve_alpha);
        return;
    }

    const row_count: usize = @max(1, @as(usize, @intFromFloat(@ceil(h))));
    var row: usize = 0;
    while (row < row_count) : (row += 1) {
        const row_y = y + @as(f32, @floatFromInt(row));
        const row_h = @min(@as(f32, 1.0), y + h - row_y);
        if (row_h <= 0) break;

        const sample_y = @as(f32, @floatFromInt(row)) + row_h * 0.5;
        const inset = roundedRectRowInset(h, clamped_radius, sample_y);

        const full_inset = @ceil(inset);
        const fringe = full_inset - inset;
        const row_x = x + full_inset;
        const row_w = w - full_inset * 2.0;
        if (row_w > 0) drawBorderRectWithAlphaMode(row_x, row_y, row_w, row_h, r, g, b, a, preserve_alpha);

        if (fringe > 0.001 and a > 0) {
            const fringe_alpha = @as(u8, @intFromFloat(@round(std.math.clamp(fringe, 0.0, 1.0) * @as(f32, @floatFromInt(a)))));
            if (fringe_alpha > 0) {
                const left_x = x + full_inset - 1.0;
                const right_x = x + w - full_inset;
                if (left_x >= x) drawBorderRectWithAlphaMode(left_x, row_y, 1.0, row_h, r, g, b, fringe_alpha, preserve_alpha);
                if (right_x + 1.0 <= x + w) drawBorderRectWithAlphaMode(right_x, row_y, 1.0, row_h, r, g, b, fringe_alpha, preserve_alpha);
            }
        }
    }
}

fn drawRectOutline(x: f32, y: f32, w: f32, h: f32, thickness: f32, r: u8, g: u8, b: u8, a: u8) void {
    if (w <= 0 or h <= 0 or thickness <= 0 or a == 0) return;

    const clamped = @min(thickness, @min(w, h) * 0.5);
    if (clamped <= 0) return;

    drawBorderRect(x, y, w, clamped, r, g, b, a);
    if (h > clamped) {
        drawBorderRect(x, y + h - clamped, w, clamped, r, g, b, a);
    }

    const middle_h = h - clamped * 2.0;
    if (middle_h > 0) {
        drawBorderRect(x, y + clamped, clamped, middle_h, r, g, b, a);
        if (w > clamped) {
            drawBorderRect(x + w - clamped, y + clamped, clamped, middle_h, r, g, b, a);
        }
    }
}

fn drawRoundedRectOutline(x: f32, y: f32, w: f32, h: f32, radius: f32, thickness: f32, r: u8, g: u8, b: u8, a: u8) void {
    if (w <= 0 or h <= 0 or thickness <= 0 or a == 0) return;

    const clamped_radius = @min(radius, @min(w, h) * 0.5);
    if (clamped_radius <= 0.5) {
        drawRectOutline(x, y, w, h, thickness, r, g, b, a);
        return;
    }

    if (thickness * 2 >= @min(w, h)) {
        drawRoundedRect(x, y, w, h, clamped_radius, r, g, b, a);
        return;
    }

    const mesh = rounded_border.Border.init(w, h, clamped_radius, thickness);
    const rf = @as(f32, @floatFromInt(r)) / 255.0;
    const gf = @as(f32, @floatFromInt(g)) / 255.0;
    const bf = @as(f32, @floatFromInt(b)) / 255.0;
    const af = @as(f32, @floatFromInt(a)) / 255.0;
    if (g_rect_pip.id != 0) c.sgl_load_pipeline(g_rect_pip);
    c.sgl_begin_quads();
    var previous = mesh.sample(mesh.count() - 1);
    for (0..mesh.count()) |index| {
        const current = mesh.sample(index);
        for (0..3) |band| {
            const points = [4]rounded_border.Point{ previous.points[band], current.points[band], current.points[band + 1], previous.points[band + 1] };
            const coverage = [4]f32{ previous.coverage[band], current.coverage[band], current.coverage[band + 1], previous.coverage[band + 1] };
            for (points, coverage) |point, opacity| {
                c.sgl_c4f(rf, gf, bf, af * opacity);
                c.sgl_v2f(x + point.x, y + point.y);
            }
        }
        previous = current;
    }
    c.sgl_end();
    c.sgl_load_default_pipeline();
}

fn drawFloatingShadow(b: ui_semantics.Bounds, radius: f32, size: f32, opacity: f32) void {
    if (size <= 0 or opacity <= 0) return;
    // Subdivide for the outermost curve. Nested contours create a fade
    // without stacking translucent quads over each other.
    const mesh = rounded_border.Border.init(b.width + 2 * size, b.height + 2 * size, radius + size, 0);
    const spread = [3]f32{ 0, size * 0.5, size };
    const alpha = [3]f32{ opacity, opacity * 0.25, 0 };
    if (g_rect_pip.id != 0) c.sgl_load_pipeline(g_rect_pip);
    c.sgl_begin_quads();
    var previous = mesh.count() - 1;
    for (0..mesh.count()) |current| {
        for (0..2) |band| {
            for ([4]usize{ previous, current, current, previous }, [4]usize{ band, band, band + 1, band + 1 }) |index, ring| {
                const point = mesh.point(index, size - spread[ring]);
                c.sgl_c4f(0, 0, 0, alpha[ring]);
                c.sgl_v2f(b.x + point.x - size, b.y + point.y - size + spread[ring] * 0.25);
            }
        }
        previous = current;
    }
    c.sgl_end();
    c.sgl_load_default_pipeline();
}

fn drawFloatingPaneContent(app: *App, renderer: *FtRenderer, leaf: LayoutLeaf, width: f32, height: f32, radius: f32, dim: u8, bell_now: ?i128) void {
    if (leaf.pane.asTerminalConst()) |term| if (!term.render_state_ready) return;
    const b = layout_drag.rect(leaf.bounds);
    if (b.width <= 0 or b.height <= 0) return;
    const entry = getOrCreatePaneCacheEntry(leaf.pane, leaf.bounds.width, leaf.bounds.height) orelse return;
    renderer.blitCache(&entry.cache, b.x, b.y, b.width, b.height, width, height, .{
        .radius = radius,
        .dim = dim,
        .frame = if (leaf.floating_frame) |frame| frame.bounds else null,
    });
    c.sgl_load_default_pipeline();
    if (bell_now) |now_ns| drawPaneBell(app, leaf, if (leaf.floating_frame == null) radius else 0, now_ns);
    if (scroll.paneScrollbarMetrics(app, leaf.pane, leaf.bounds)) |metrics| drawScrollbar(app, metrics);
}

fn drawPaneBell(app: *App, leaf: LayoutLeaf, radius: f32, now_ns: i128) void {
    if (!leaf.pane.bell_active) return;
    const elapsed = now_ns - leaf.pane.bell_started_at_ns;
    const duration_ns: i128 = @as(i128, @intCast(app.config.bell.visual_duration_ms)) * std.time.ns_per_ms;
    if (elapsed < 0 or elapsed >= duration_ns) return;
    const remaining = 1.0 - @as(f32, @floatFromInt(elapsed)) / @as(f32, @floatFromInt(duration_ns));
    const alpha: u8 = @intFromFloat(remaining * @as(f32, @floatFromInt(app.config.bell.visual_alpha)));
    if (alpha == 0) return;
    const color = leaf.pane.bell_flash_color orelse app.config.bell.visual_color;
    const b = layout_drag.rect(leaf.bounds);
    drawRoundedRect(b.x, b.y, b.width, b.height, radius, color.r, color.g, color.b, alpha);
}

fn drawBarBackground(x: f32, y: f32, w: f32, h: f32, style: BarStyle) void {
    drawBarBackgroundWithAlphaMode(x, y, w, h, style, false);
}

fn drawPressTint(x: f32, y: f32, w: f32, h: f32, radius: f32, ink: ghostty.ColorRgb) void {
    drawRoundedRect(x, y, w, h, radius, ink.r, ink.g, ink.b, clay.HOLLOW_UI_PRESS_ALPHA);
}

fn drawBarBackgroundWithAlphaMode(x: f32, y: f32, w: f32, h: f32, style: BarStyle, preserve_alpha: bool) void {
    if (style.bg) |bg| drawRoundedRectWithAlphaMode(x, y, w, h, style.radius, bg.r, bg.g, bg.b, 255, preserve_alpha);
    if (style.border) |border| {
        drawRoundedRectOutline(x, y, w, h, style.radius, 1.0, border.r, border.g, border.b, 72);
    }
}

/// Clay can emit independent side widths. Paint the outer rounded shape minus
/// its independently inset inner shape, rather than treating `top` as uniform.
fn drawClayBorder(b: clay.Clay_BoundingBox, border: clay.Clay_BorderRenderData, alpha: u8) void {
    const widths = border.width;
    const radii = border.cornerRadius;
    const color = border.color;
    const r = clayChannel(color.r);
    const g = clayChannel(color.g);
    const blue = clayChannel(color.b);
    if (widths.top == widths.bottom and widths.top == widths.left and widths.top == widths.right and
        radii.topLeft == radii.topRight and radii.topLeft == radii.bottomLeft and radii.topLeft == radii.bottomRight)
    {
        drawRoundedRectOutline(b.x, b.y, b.width, b.height, radii.topLeft, @floatFromInt(widths.top), r, g, blue, alpha);
        return;
    }
    if (b.width <= 0 or b.height <= 0 or alpha == 0) return;
    const left: f32 = @floatFromInt(widths.left);
    const right: f32 = @floatFromInt(widths.right);
    const top: f32 = @floatFromInt(widths.top);
    const bottom: f32 = @floatFromInt(widths.bottom);
    const inner_w = @max(0, b.width - left - right);
    const inner_h = @max(0, b.height - top - bottom);
    var row: f32 = 0;
    while (row < b.height) : (row += 1) {
        const row_h = @min(1, b.height - row);
        const y = row + row_h * 0.5;
        const outer_left = roundedSideInset(b.height, radii.topLeft, radii.bottomLeft, y);
        const outer_right = roundedSideInset(b.height, radii.topRight, radii.bottomRight, y);
        if (inner_w <= 0 or inner_h <= 0 or y < top or y >= b.height - bottom) {
            drawBorderRect(b.x + outer_left, b.y + row, @max(0, b.width - outer_left - outer_right), row_h, r, g, blue, alpha);
            continue;
        }
        const inner_y = y - top;
        const inner_left = left + roundedSideInset(inner_h, @max(0, radii.topLeft - @max(top, left)), @max(0, radii.bottomLeft - @max(bottom, left)), inner_y);
        const inner_right = right + roundedSideInset(inner_h, @max(0, radii.topRight - @max(top, right)), @max(0, radii.bottomRight - @max(bottom, right)), inner_y);
        const left_end = @min(b.width - outer_right, inner_left);
        const right_start = @max(left_end, b.width - inner_right);
        drawBorderRect(b.x + outer_left, b.y + row, @max(0, left_end - outer_left), row_h, r, g, blue, alpha);
        drawBorderRect(b.x + right_start, b.y + row, @max(0, b.width - outer_right - right_start), row_h, r, g, blue, alpha);
    }
}

fn roundedSideInset(height: f32, top_radius: f32, bottom_radius: f32, y: f32) f32 {
    const top = @min(top_radius, height * 0.5);
    const bottom = @min(bottom_radius, height * 0.5);
    if (y < top) return @ceil(roundedRectRowInset(top * 2, top, y));
    if (y > height - bottom) return @ceil(roundedRectRowInset(bottom * 2, bottom, y - height + bottom * 2));
    return 0;
}

fn segmentViewCodepoints(view: *const BarSegmentView) usize {
    if (view.segments_len > 0) return segmentArrayCodepoints(view.segments[0..view.segments_len]);
    return countCodepoints(view.segment.text);
}

fn segmentViewTextLen(view: *const BarSegmentView) usize {
    if (view.segments_len > 0) return segmentArrayTextLen(view.segments[0..view.segments_len]);
    return view.segment.text.len;
}

fn tabViewTextLen(view: *const BarTabView) usize {
    if (view.segments_len > 0) return segmentArrayTextLen(view.segments[0..view.segments_len]);
    return view.segment.text.len;
}

fn tabViewCodepoints(view: *const BarTabView) usize {
    if (view.segments_len > 0) return segmentArrayCodepoints(view.segments[0..view.segments_len]);
    return countCodepoints(view.segment.text);
}

fn segmentViewShowsFullSegments(view: *const BarSegmentView, display: []const u8) bool {
    return view.segments_len > 0 and display.len == view.segment.text.len and segmentViewTextLen(view) == view.segment.text.len;
}

fn tabViewShowsFullSegments(view: *const BarTabView, display: []const u8) bool {
    return view.segments_len > 0 and countCodepoints(display) == tabViewCodepoints(view) and tabViewTextLen(view) == view.segment.text.len;
}

/// The one tab truncation implementation: keeps segment styles, preserves a
/// trailing clickable suffix when it fits and ends the clipped prefix with
/// "...". Columns are display cells; graphemes are never split.
fn fitTabSegments(segments: []const bar.Segment, max_cols: usize, out: []bar.Segment, buf: []u8) []const bar.Segment {
    const ellipsis = "...";
    var suffix_index: usize = segments.len;
    var index = segments.len;
    while (index > 0) {
        index -= 1;
        if (segments[index].id != null) {
            suffix_index = index;
            break;
        }
    }
    var suffix_cols = segmentArrayCodepoints(segments[suffix_index..]);
    if (suffix_cols > max_cols) {
        suffix_index = segments.len;
        suffix_cols = 0;
    }
    const prefix = segments[0..suffix_index];
    const budget = max_cols - suffix_cols;
    var len: usize = 0;
    var used: usize = 0;
    if (segmentArrayCodepoints(prefix) <= budget) {
        for (prefix) |segment| {
            if (len == out.len) break;
            out[len] = segment;
            len += 1;
        }
    } else if (budget <= ellipsis.len) {
        if (budget > 0 and out.len > 0) {
            out[0] = prefix[0];
            out[0].text = ellipsis[0..budget];
            len = 1;
        }
    } else {
        var remaining = budget - ellipsis.len;
        for (prefix) |segment| {
            if (len == out.len) break;
            const cols = countCodepoints(segment.text);
            if (cols <= remaining) {
                out[len] = segment;
                len += 1;
                remaining -= cols;
                continue;
            }
            const head = takeCodepoints(segment.text, remaining);
            if (used + head.len + ellipsis.len > buf.len) break;
            fastmem.copy(u8, buf[used .. used + head.len], head);
            fastmem.copy(u8, buf[used + head.len .. used + head.len + ellipsis.len], ellipsis);
            out[len] = segment;
            out[len].text = buf[used .. used + head.len + ellipsis.len];
            used += head.len + ellipsis.len;
            len += 1;
            break;
        }
    }
    for (segments[suffix_index..]) |segment| {
        if (len == out.len) break;
        out[len] = segment;
        len += 1;
    }
    return out[0..len];
}

test "tab segment fitting keeps styles and the clickable suffix" {
    const red: ghostty.ColorRgb = .{ .r = 255, .g = 0, .b = 0 };
    var out: [8]bar.Segment = undefined;
    var buf: [64]u8 = undefined;
    const styled = [_]bar.Segment{ .{ .text = "prefix " }, .{ .text = "this is a very long name", .fg = red } };
    const fitted = fitTabSegments(&styled, 20, &out, &buf);
    try std.testing.expectEqual(@as(usize, 2), fitted.len);
    try std.testing.expectEqualStrings("prefix ", fitted[0].text);
    try std.testing.expectEqualStrings("this is a ...", fitted[1].text);
    try std.testing.expectEqual(red, fitted[1].fg.?);
    const closable = [_]bar.Segment{ .{ .text = "this is a very looooong title" }, .{ .text = " ×", .id = "close" } };
    const kept = fitTabSegments(&closable, 20, &out, &buf);
    try std.testing.expectEqual(@as(usize, 2), kept.len);
    try std.testing.expectEqualStrings("this is a very ...", kept[0].text);
    try std.testing.expectEqualStrings(" ×", kept[1].text);
    try std.testing.expectEqual(@as(usize, 1), fitTabSegments(&styled, 30, &out, &buf)[1..].len);
    const wide = [_]bar.Segment{.{ .text = "中文abc" }};
    try std.testing.expectEqualStrings("中...", fitTabSegments(&wide, 5, &out, &buf)[0].text);
    try std.testing.expectEqualStrings("..", fitTabSegments(&wide, 2, &out, &buf)[0].text);
}

fn segmentArrayWidth(renderer: *FtRenderer, segments: []const bar.Segment) f32 {
    var width: f32 = 0;
    for (segments) |seg| {
        if (seg.text.len == 0) continue;
        width += renderer.measureUiLabel(seg.text, seg.bold);
    }
    return width;
}

fn segmentViewWidth(renderer: *FtRenderer, view: *const BarSegmentView) f32 {
    if (view.segments_len > 0 and segmentViewShowsFullSegments(view, view.segment.text)) {
        return segmentArrayWidth(renderer, view.segments[0..view.segments_len]);
    }
    return renderer.measureUiLabel(view.segment.text, view.segment.bold or view.style.bold);
}

fn tabViewWidth(renderer: *FtRenderer, view: *const BarTabView) f32 {
    if (view.segments_len > 0 and tabViewTextLen(view) == view.segment.text.len) {
        return segmentArrayWidth(renderer, view.segments[0..view.segments_len]);
    }
    return renderer.measureUiLabel(view.segment.text, view.segment.bold or view.style.bold);
}

fn fitUiLabel(renderer: *FtRenderer, text: []const u8, bold: bool, max_width: f32, out_buf: []u8) []const u8 {
    if (max_width <= 0) return "";
    if (!renderer.has_ui_font) {
        const max_chars: usize = @max(1, @as(usize, @intFromFloat(max_width / renderer.cell_w)));
        return fitTabLabel(text, max_chars, out_buf);
    }
    if (renderer.measureUiLabel(text, bold) <= max_width + 0.01) return text;
    const ellipsis = "...";
    const ellipsis_w = renderer.measureUiLabel(ellipsis, bold);
    if (max_width < ellipsis_w) {
        var dots: usize = 0;
        while (dots < ellipsis.len) : (dots += 1) {
            if (renderer.measureUiLabel(ellipsis[0 .. dots + 1], bold) > max_width + 0.01) break;
        }
        return ellipsis[0..dots];
    }
    const budget = max_width - ellipsis_w;
    var end: usize = 0;
    var offset: usize = 0;
    while (offset < text.len) {
        const cluster = text_width.next(text[offset..]) orelse break;
        const candidate = offset + cluster.len;
        if (candidate + ellipsis.len > out_buf.len) break;
        if (renderer.measureUiLabel(text[0..candidate], bold) > budget + 0.01) break;
        end = candidate;
        offset = candidate;
    }
    fastmem.copy(u8, out_buf[0..end], text[0..end]);
    fastmem.copy(u8, out_buf[end .. end + ellipsis.len], ellipsis);
    return out_buf[0 .. end + ellipsis.len];
}

fn fitUiTrailing(renderer: *FtRenderer, text: []const u8, bold: bool, max_width: f32) []const u8 {
    if (max_width <= 0) return "";
    if (!renderer.has_ui_font) {
        const max_chars: usize = @max(1, @as(usize, @intFromFloat(max_width / renderer.cell_w)));
        return if (countCodepoints(text) > max_chars) takeTrailingCodepoints(text, max_chars) else text;
    }
    if (renderer.measureUiLabel(text, bold) <= max_width + 0.01) return text;
    var offset: usize = 0;
    while (offset < text.len) {
        const cluster = text_width.next(text[offset..]) orelse break;
        offset += cluster.len;
        if (renderer.measureUiLabel(text[offset..], bold) <= max_width + 0.01) return text[offset..];
    }
    return "";
}

fn fitUiTabSegments(renderer: *FtRenderer, segments: []const bar.Segment, max_width: f32, out: []bar.Segment, buf: []u8) []const bar.Segment {
    if (max_width <= 0) return out[0..0];
    if (!renderer.has_ui_font) {
        const max_cols: usize = @max(1, @as(usize, @intFromFloat(max_width / renderer.cell_w)));
        return fitTabSegments(segments, max_cols, out, buf);
    }
    const ellipsis = "...";
    var suffix_index: usize = segments.len;
    var index = segments.len;
    while (index > 0) {
        index -= 1;
        if (segments[index].id != null) {
            suffix_index = index;
            break;
        }
    }
    var suffix_w = segmentArrayWidth(renderer, segments[suffix_index..]);
    if (suffix_w > max_width + 0.01) {
        suffix_index = segments.len;
        suffix_w = 0;
    }
    const prefix = segments[0..suffix_index];
    const budget = @max(@as(f32, 0), max_width - suffix_w);
    var len: usize = 0;
    var used: usize = 0;
    if (segmentArrayWidth(renderer, prefix) <= budget + 0.01) {
        for (prefix) |segment| {
            if (len == out.len) break;
            out[len] = segment;
            len += 1;
        }
    } else if (prefix.len > 0) {
        const ellipsis_w = renderer.measureUiLabel(ellipsis, prefix[0].bold);
        if (budget < ellipsis_w) {
            if (out.len > 0) {
                var dots: usize = 0;
                while (dots < ellipsis.len) : (dots += 1) {
                    if (renderer.measureUiLabel(ellipsis[0 .. dots + 1], prefix[0].bold) > budget + 0.01) break;
                }
                if (dots > 0) {
                    out[0] = prefix[0];
                    out[0].text = ellipsis[0..dots];
                    len = 1;
                }
            }
        } else {
            var remaining = budget - ellipsis_w;
            for (prefix) |segment| {
                if (len == out.len) break;
                const seg_w = renderer.measureUiLabel(segment.text, segment.bold);
                if (seg_w <= remaining + 0.01) {
                    out[len] = segment;
                    len += 1;
                    remaining = @max(0, remaining - seg_w);
                    continue;
                }
                var end: usize = 0;
                var offset: usize = 0;
                while (offset < segment.text.len) {
                    const cluster = text_width.next(segment.text[offset..]) orelse break;
                    const candidate = offset + cluster.len;
                    if (used + candidate + ellipsis.len > buf.len) break;
                    if (renderer.measureUiLabel(segment.text[0..candidate], segment.bold) > remaining + 0.01) break;
                    end = candidate;
                    offset = candidate;
                }
                if (used + end + ellipsis.len > buf.len) break;
                fastmem.copy(u8, buf[used .. used + end], segment.text[0..end]);
                fastmem.copy(u8, buf[used + end .. used + end + ellipsis.len], ellipsis);
                out[len] = segment;
                out[len].text = buf[used .. used + end + ellipsis.len];
                used += end + ellipsis.len;
                len += 1;
                break;
            }
        }
    }
    for (segments[suffix_index..]) |segment| {
        if (len == out.len) break;
        out[len] = segment;
        len += 1;
    }
    return out[0..len];
}

fn topbarButtonInk(renderer: *FtRenderer, view: *const BarSegmentView) ?FtRenderer.LabelInk {
    if (view.segment.id == null) return null;
    const text = view.segment.text;
    if (!segmentViewShowsFullSegments(view, text)) {
        return renderer.labelInkStyled(text, view.segment.bold or view.style.bold, false);
    }
    var bounds: ?FtRenderer.LabelInk = null;
    var pen: f32 = 0;
    for (view.segments[0..view.segments_len]) |seg| {
        if (renderer.labelInkStyled(seg.text, seg.bold, false)) |ink| {
            FtRenderer.LabelInk.include(&bounds, .{ .left = pen + ink.left, .right = pen + ink.right, .top = ink.top, .bottom = ink.bottom });
        }
        pen += renderer.measureUiLabel(seg.text, seg.bold);
    }
    return bounds;
}

fn barLabelWidth(cells: f32, ink: ?FtRenderer.LabelInk) f32 {
    return if (ink) |bounds| @max(cells, bounds.right - bounds.left) else cells;
}

fn barLabelOffset(width: f32, ink: ?FtRenderer.LabelInk) f32 {
    return if (ink) |bounds| (width - bounds.left - bounds.right) / 2 else 0;
}

test "bar button centers visible ink and reserves room for wide icons" {
    const narrow: FtRenderer.LabelInk = .{ .left = 4, .right = 10 };
    const wide: FtRenderer.LabelInk = .{ .left = 2, .right = 17 };
    try std.testing.expectEqual(@as(f32, 10), barLabelWidth(10, narrow));
    try std.testing.expectEqual(@as(f32, -2), barLabelOffset(10, narrow));
    try std.testing.expectEqual(@as(f32, 15), barLabelWidth(10, wide));
    try std.testing.expectEqual(@as(f32, -2), barLabelOffset(15, wide));
    try std.testing.expectEqual(@as(f32, 0), barLabelOffset(10, null));
}

fn tabViewFullWidth(renderer: *FtRenderer, view: *const BarTabView) f32 {
    return view.style.margin.horizontal() + view.style.padding.horizontal() + tabViewWidth(renderer, view);
}

fn debugRgb(value: ?ghostty.ColorRgb) ?clay_grid_debug.Rgb {
    const rgb = value orelse return null;
    return .{ .r = rgb.r, .g = rgb.g, .b = rgb.b };
}

/// Inspector view of a bar paint, matching `drawBarBackground`.
fn debugBarStyle(style: BarStyle, padding: BarBox) clay_grid_debug.Style {
    return .{
        .bg = debugRgb(style.bg),
        .fg = debugRgb(style.fg),
        .border = debugRgb(style.border),
        .border_alpha = 72,
        .radius = style.radius,
        .bold = style.bold,
        .padding = .{ padding.top, padding.right, padding.bottom, padding.left },
    };
}

fn barItemHeight(renderer: *FtRenderer, style: BarStyle) f32 {
    return renderer.ui_cell_h + style.padding.top + style.padding.bottom;
}

fn nativePadding(box: BarBox) clay.Clay_Padding {
    return .{ .left = native_surface.edge(box.left), .right = native_surface.edge(box.right), .top = native_surface.edge(box.top), .bottom = native_surface.edge(box.bottom) };
}

fn layoutNativeBar(layout: *native_surface.Surface, renderer: *FtRenderer, width: f32, height: f32, widget: *const BarWidgetView, ink: []const ?FtRenderer.LabelInk) bool {
    const Surface = native_surface.Surface;
    const fixed = native_surface.fixed;
    const grow = native_surface.grow;
    if (!layout.begin(width, height)) return false;
    Surface.open(0, .{ .sizing = .{ .width = fixed(width), .height = fixed(height) }, .padding = nativePadding(widget.layout.margin) });
    Surface.open(1, .{
        .sizing = .{ .width = grow(0), .height = grow(0) },
        .padding = nativePadding(widget.layout.padding),
        .layoutDirection = clay.CLAY_LEFT_TO_RIGHT,
        .childAlignment = .{ .y = clay.CLAY_ALIGN_Y_CENTER },
    });
    var unbounded_tabs = false;
    for (widget.items[0..widget.len]) |*item| {
        if (item.kind == .tabs and !item.tabs.fit_content and item.tabs.max_width <= 0 and item.tabs.len > 0) unbounded_tabs = true;
    }
    var right = false;
    for (widget.items[0..widget.len], 0..) |*item, i| {
        const id: u32 = @intCast(10 + i * 100);
        switch (item.kind) {
            .spacer => {
                Surface.open(id, .{ .sizing = .{ .width = if (unbounded_tabs) fixed(0) else grow(0), .height = fixed(0) } });
                Surface.close();
                right = true;
            },
            .segment => {
                const view = &item.segment;
                const cell_width = segmentViewWidth(renderer, view);
                const text_width_px = barLabelWidth(cell_width, if (i < ink.len) ink[i] else null);
                const desired = view.style.margin.horizontal() + view.style.padding.horizontal() + text_width_px;
                Surface.preferred(id, .{ .sizing = .{
                    .width = if (right) fixed(desired) else native_surface.fit(),
                    .height = fixed(barItemHeight(renderer, view.style) + view.style.margin.vertical()),
                } }, desired);
            },
            .tabs => {
                var cap: f32 = 0;
                if (item.tabs.max_width > 0) for (item.tabs.tabs[0..item.tabs.len]) |*tab| {
                    cap += tab.style.margin.horizontal() + tab.style.padding.horizontal() + item.tabs.max_width * renderer.ui_cell_w;
                };
                Surface.open(id, .{
                    .sizing = .{ .width = if (item.tabs.fit_content or cap > 0) native_surface.fit() else grow(0), .height = grow(0) },
                    .layoutDirection = clay.CLAY_LEFT_TO_RIGHT,
                    .childAlignment = .{ .y = clay.CLAY_ALIGN_Y_CENTER },
                });
                for (item.tabs.tabs[0..item.tabs.len], 0..) |*tab, ti| {
                    const max_w = if (item.tabs.max_width > 0) tab.style.margin.horizontal() + tab.style.padding.horizontal() + item.tabs.max_width * renderer.ui_cell_w else 0;
                    var axis = if (item.tabs.fit_content or max_w > 0) native_surface.fit() else grow(0);
                    axis.size.minMax.max = max_w;
                    Surface.preferred(id + 1 + @as(u32, @intCast(ti)), .{ .sizing = .{
                        .width = axis,
                        .height = fixed(barItemHeight(renderer, tab.style) + tab.style.margin.vertical()),
                    } }, if (!item.tabs.fit_content and max_w > 0) max_w else tabViewFullWidth(renderer, tab));
                }
                Surface.close();
            },
        }
    }
    Surface.close();
    Surface.close();
    return layout.end();
}

test "native bars reserve right items and grow tabs before the spacer" {
    var renderer: FtRenderer = undefined;
    renderer.cell_w = 10;
    renderer.cell_h = 20;
    renderer.ui_cell_w = 10;
    renderer.ui_cell_h = 20;
    renderer.has_ui_font = false;
    const widget = try std.testing.allocator.create(BarWidgetView);
    defer std.testing.allocator.destroy(widget);
    widget.* = .{};
    widget.len = 3;
    widget.items[0].kind = .tabs;
    widget.items[0].tabs.len = 2;
    widget.items[0].tabs.max_width = 8;
    widget.items[0].tabs.tabs[0].segment.text = "first";
    widget.items[0].tabs.tabs[1].segment.text = "second";
    widget.items[1].kind = .spacer;
    widget.items[2].kind = .segment;
    widget.items[2].segment.segment.text = "right";
    var layout = native_surface.Surface{};
    defer layout.deinit();
    try std.testing.expect(layoutNativeBar(&layout, &renderer, 400, 30, widget, &.{}));
    try std.testing.expectApproxEqAbs(@as(f32, 80), layout.bounds(11).width, 0.02);
    try std.testing.expectApproxEqAbs(@as(f32, 350), layout.bounds(210).x, 0.02);
    try std.testing.expect(layoutNativeBar(&layout, &renderer, 100, 30, widget, &.{}));
    try std.testing.expectApproxEqAbs(@as(f32, 25), layout.bounds(11).width, 0.02);
    try std.testing.expectApproxEqAbs(@as(f32, 50), layout.bounds(210).x, 0.02);
    widget.items[0].tabs.max_width = 0;
    try std.testing.expect(layoutNativeBar(&layout, &renderer, 400, 30, widget, &.{}));
    try std.testing.expectApproxEqAbs(@as(f32, 175), layout.bounds(11).width, 0.02);
}

/// Spans may handle clicks independently, but the containing bar item owns
/// the background (e.g. the workspace switcher's icon, name, and count).
fn barItemOwnsPress(item_id: ?[]const u8, spans: []const bar.Segment, pressed_id: []const u8) bool {
    if (pressed_id.len == 0) return false;
    if (item_id) |id| if (std.mem.eql(u8, id, pressed_id)) return true;
    for (spans) |span| {
        if (span.id) |id| if (std.mem.eql(u8, id, pressed_id)) return true;
    }
    return false;
}

test "workspace bar item owns press feedback for its clickable name span" {
    const spans = [_]bar.Segment{
        .{ .text = "icon " },
        .{ .text = "default", .id = "workspace-switcher-button" },
        .{ .text = " 1/1" },
    };
    try std.testing.expect(barItemOwnsPress(null, &spans, "workspace-switcher-button"));
    try std.testing.expect(!barItemOwnsPress(null, &spans, "new-tab"));
    try std.testing.expect(barItemOwnsPress("new-tab", &.{}, "new-tab"));
    try std.testing.expect(!barItemOwnsPress(null, &spans, ""));
}

fn renderBarWidgetSurface(surface: BarSurface, renderer: *FtRenderer, app: *App, width: f32, bar_y: f32, bar_h: f32, widget: *const BarWidgetView) void {
    if (bar_h <= 0) return;
    const layout = &g_native_bars[@backingInt(surface)];
    var ink: [@typeInfo(@FieldType(BarWidgetView, "items")).array.len]?FtRenderer.LabelInk = @splat(null);
    if (surface == .top) for (widget.items[0..widget.len], 0..) |*item, i| {
        if (item.kind == .segment) ink[i] = topbarButtonInk(renderer, &item.segment);
    };
    if (!layoutNativeBar(layout, renderer, width, bar_h, widget, &ink)) return;
    const cache = if (surface == .top) &g_top_bar_cache else &g_bottom_bar_cache;
    const default_fg = ghostty.ColorRgb{ .r = 220, .g = 220, .b = 220 };
    const press_ink = app.config.terminal_theme.foreground;
    const bar_press = if (g_button_press.target) |target|
        g_mouse_over_window and target == .bar and target.bar.surface == surface and g_mouse_y >= bar_y and g_mouse_y < bar_y + bar_h
    else
        false;
    const pressed_id = if (bar_press) g_button_press.id[0..g_button_press.len] else "";

    const frame = layout.bounds(1);
    const frame_x = frame.x;
    const frame_y = bar_y + frame.y;
    const frame_w = frame.width;
    const frame_h = frame.height;
    if (widget.style.bg != null or widget.style.border != null) {
        // Tint the existing background without covering its desktop material.
        // Child tab highlights and labels still use ordinary opaque UI paint.
        drawBarBackgroundWithAlphaMode(frame_x, frame_y, frame_w, frame_h, widget.style, g_transparent_surface);
    }

    const content_y = frame_y + widget.layout.padding.top;
    const content_h = @max(@as(f32, 0.0), frame_h - widget.layout.padding.vertical());
    const debug_record: ?*clay_grid_debug.BarRecord = if (g_grid_debug.enabled) &g_grid_debug.bars[@backingInt(surface)] else null;
    if (debug_record) |record| record.begin(.{ .x = frame_x, .y = frame_y, .width = frame_w, .height = frame_h }, debugBarStyle(widget.style, widget.layout.padding), content_y, content_h);

    const active_idx = mux_ops.activeTabIndex(app);
    for (widget.items[0..widget.len], 0..) |*item, item_index| {
        const item_id: u32 = @intCast(10 + item_index * 100);
        const item_box = layout.bounds(item_id);
        switch (item.kind) {
            .spacer => {},
            .segment => {
                const view = &item.segment;
                const cursor_x = item_box.x;
                const available_w = item_box.width;
                const available_text_w = @max(@as(f32, 0.0), available_w - view.style.margin.horizontal() - view.style.padding.horizontal());
                const seg_bold = view.segment.bold or view.style.bold;
                const nominal_width = segmentViewWidth(renderer, view);
                const preferred_width = barLabelWidth(nominal_width, ink[item_index]);
                const centered = ink[item_index] != null and preferred_width <= available_text_w + 0.01;
                const display = if (centered)
                    view.segment.text
                else
                    fitUiTrailing(renderer, view.segment.text, seg_bold, available_text_w);
                if (display.len == 0) continue;

                const spans = if (segmentViewShowsFullSegments(view, display)) view.segments[0..view.segments_len] else &.{};
                const text_w = if (spans.len > 0) segmentArrayWidth(renderer, spans) else renderer.measureUiLabel(display, seg_bold);
                const bg_h = barItemHeight(renderer, view.style);
                const bg_x = cursor_x + view.style.margin.left;
                const bg_y = bar_y + item_box.y + view.style.margin.top;
                const bg_w = view.style.padding.left + (if (centered) preferred_width else text_w) + view.style.padding.right;
                var bg_style = view.style;
                if (bg_style.bg == null) bg_style.bg = view.segment.bg;
                if (bg_style.fg == null) bg_style.fg = view.segment.fg;
                if (view.segment.id != null or view.window_action != .none) {
                    cacheBarHitRegion(cache, cursor_x, view.style.margin.horizontal() + bg_w, null, 0.0, null, view.segment.id, view.window_action);
                }
                if (debug_record) |record| {
                    var paint = debugBarStyle(bg_style, view.style.padding);
                    paint.fg = debugRgb(bg_style.fg orelse default_fg);
                    paint.bold = seg_bold;
                    record.add(.segment, item_index, cursor_x, view.style.margin.horizontal() + bg_w, .{ .x = bg_x, .y = bg_y, .width = bg_w, .height = bg_h }, paint, false, display);
                }
                if (bg_style.bg != null or bg_style.border != null) {
                    drawBarBackground(bg_x, bg_y, bg_w, bg_h, bg_style);
                }
                const segment_press = bar_press and g_button_press.target.?.bar.tab_id == null and
                    g_mouse_x >= cursor_x and g_mouse_x < cursor_x + view.style.margin.horizontal() + bg_w;
                const paint_press = segment_press and barItemOwnsPress(view.segment.id, spans, pressed_id);
                if (paint_press) drawPressTint(bg_x, bg_y, bg_w, bg_h, bg_style.radius, press_ink);

                const text_x = bg_x + view.style.padding.left;
                const draw_x = text_x + if (centered) barLabelOffset(preferred_width, ink[item_index]) else 0;
                const text_y = bg_y + view.style.padding.top;
                const fg = bg_style.fg orelse default_fg;
                if (spans.len > 0) {
                    cacheBarSegmentArray(cache, renderer, text_x, text_w, spans, null, view.window_action);
                    drawSegmentArray(renderer, draw_x, text_y, text_w, spans, fg);
                } else {
                    renderer.drawUiLabel(draw_x, text_y, display, fg.r, fg.g, fg.b, seg_bold);
                    c.sgl_load_default_pipeline();
                }
            },
            .tabs => {
                for (item.tabs.tabs[0..item.tabs.len], 0..) |*tab, ti| {
                    const tab_box = layout.bounds(item_id + 1 + @as(u32, @intCast(ti)));
                    const tx = tab_box.x;
                    const tab_w = tab_box.width;
                    if (tab_w <= 0) continue;
                    const bg_h = barItemHeight(renderer, tab.style);
                    const bg_x = tx + tab.style.margin.left;
                    const bg_y = bar_y + tab_box.y + tab.style.margin.top;
                    const bg_w = @max(@as(f32, 0.0), tab_w - tab.style.margin.horizontal());

                    const bg_style = resolvedTabPaint(tab, ti == active_idx);

                    cacheBarHitRegion(cache, tx, tab_w, null, 0.0, ti, tab.segment.id, .none);
                    if (debug_record) |record| {
                        var paint = debugBarStyle(bg_style, tab.style.padding);
                        paint.fg = debugRgb(bg_style.fg orelse default_fg);
                        paint.bold = tab.segment.bold or tab.style.bold;
                        record.add(.tab, ti, tx, tab_w, .{ .x = bg_x, .y = bg_y, .width = bg_w, .height = bg_h }, paint, ti == active_idx, tab.segment.text);
                    }
                    drawBarBackground(bg_x, bg_y, bg_w, bg_h, bg_style);
                    // Tabs keep their per-span click handlers, but press paint follows
                    // the rounded tab background, not the span's text bounds.
                    if (bar_press and g_button_press.target.?.bar.tab_id != null and
                        g_button_press.target.?.bar.tab_id == barTabId(app, ti) and
                        g_mouse_x >= tx and g_mouse_x < tx + tab_w)
                    {
                        drawPressTint(bg_x, bg_y, bg_w, bg_h, bg_style.radius, press_ink);
                    }
                    if (tab.style.radius <= 0 and tab.style.bg == null and tab.segment.bg == null and ti == active_idx) {
                        const accent = bg_style.selection_accent.?;
                        if (surface == .top) {
                            drawBorderRect(bg_x, bg_y, bg_w, @min(@as(f32, 2.0), bg_h), accent.r, accent.g, accent.b, 255);
                        } else {
                            drawBorderRect(bg_x, bg_y + @max(@as(f32, 0.0), bg_h - 2.0), bg_w, @min(@as(f32, 2.0), bg_h), accent.r, accent.g, accent.b, 255);
                        }
                    }

                    const label_x = bg_x + tab.style.padding.left;
                    const label_space = @max(@as(f32, 0.0), bg_x + bg_w - tab.style.padding.right - label_x);
                    const tab_bold = tab.segment.bold or tab.style.bold;
                    var display_buf: [256]u8 = undefined;
                    const display_title = fitUiLabel(renderer, tab.segment.text, tab_bold, label_space, display_buf[0..]);
                    const text_y = bg_y + tab.style.padding.top;
                    const fg = bg_style.fg orelse default_fg;
                    const needs_tab_fit = if (renderer.has_ui_font)
                        tabViewWidth(renderer, tab) > label_space + 0.01
                    else blk: {
                        const max_label_chars: usize = if (label_space > 0)
                            @max(1, @as(usize, @intFromFloat(label_space / renderer.cell_w)))
                        else
                            0;
                        break :blk tabViewCodepoints(tab) > max_label_chars;
                    };
                    if (tab.segments_len > 0 and needs_tab_fit and tabViewTextLen(tab) == tab.segment.text.len) {
                        var fitted_buf: [16]bar.Segment = undefined;
                        var fitted_text: [1024]u8 = undefined;
                        const fitted = fitUiTabSegments(renderer, tab.segments[0..tab.segments_len], label_space, &fitted_buf, &fitted_text);
                        cacheBarSegmentArray(cache, renderer, label_x, label_space, fitted, ti, .none);
                        drawSegmentArray(renderer, label_x, text_y, label_space, fitted, fg);
                    } else if (tabViewShowsFullSegments(tab, display_title)) {
                        cacheBarSegmentArray(cache, renderer, label_x, label_space, tab.segments[0..tab.segments_len], ti, .none);
                        drawSegmentArray(renderer, label_x, text_y, label_space, tab.segments[0..tab.segments_len], fg);
                    } else if (display_title.len > 0) {
                        renderer.drawUiLabel(label_x, text_y, display_title, fg.r, fg.g, fg.b, tab_bold);
                        c.sgl_load_default_pipeline();
                    }
                }
            },
        }
    }
}

const WidgetRenderCtx = struct {
    app: *App,
    renderer: *FtRenderer,
    width: f32,
    height: f32,
    base_layer: c_int,
};

var g_widget_render_ctx: ?WidgetRenderCtx = null;
var g_rect_pip: c.sgl_pipeline = .{ .id = 0 };
var g_background_overlay_pip: c.sgl_pipeline = .{ .id = 0 };

const WidgetPreRasterCtx = struct {
    app: *App,
    renderer: *FtRenderer,
    menu_area: ?PaneBounds = null,
};

var g_widget_pre_raster_ctx: ?WidgetPreRasterCtx = null;

fn barCacheDirty(api: Api, state: *State, ui_idx: c_int, dirty_field: [:0]const u8) bool {
    api.get_field(state, ui_idx, dirty_field);
    const dirty = api.to_boolean(state, -1) != 0;
    pop(api, state, 1);
    return dirty;
}

fn pushBarCachedTable(api: Api, state: *State, ui_idx: c_int, dirty_field: [:0]const u8, cache_field: [:0]const u8, producer_field: [:0]const u8) bool {
    const dirty = barCacheDirty(api, state, ui_idx, dirty_field);
    if (!dirty) {
        api.get_field(state, ui_idx, cache_field);
        if (@as(LuaType, @fromBackingInt(@intCast(api.value_type(state, -1)))) == .table) {
            const expires_field: [:0]const u8 = if (std.mem.eql(u8, cache_field, "bottombar_cache_state") or std.mem.eql(u8, cache_field, "bottombar_cache_layout"))
                "bottombar_cache_expires_at"
            else
                "topbar_cache_expires_at";
            api.get_field(state, ui_idx, expires_field);
            const expires_type: LuaType = @fromBackingInt(@intCast(api.value_type(state, -1)));
            if (expires_type == .number) {
                const now_ms = @divFloor(io.nanoTimestamp(), std.time.ns_per_ms);
                const expires_at = api.to_number(state, -1);
                pop(api, state, 1);
                if (expires_at <= @as(f64, @floatFromInt(now_ms))) {
                    // Expired: drop the stale cached table before recomputing.
                    pop(api, state, 1);
                } else {
                    return true;
                }
            } else {
                pop(api, state, 1);
                return true;
            }
        } else {
            pop(api, state, 1);
        }
    }

    api.get_field(state, ui_idx, producer_field);
    if (@as(LuaType, @fromBackingInt(@intCast(api.value_type(state, -1)))) == .function and api.pcall(state, 0, 1, 0) == 0 and @as(LuaType, @fromBackingInt(@intCast(api.value_type(state, -1)))) == .table) {
        return true;
    }
    pop(api, state, 1);
    return false;
}

const ButtonTooltipPlacement = struct {
    viewport: [2]f32,
    anchor: ui_semantics.Bounds,
    allow_above: bool = false,
};

fn tooltipField(api: Api, state: *State, idx: c_int, name: [:0]const u8) ?[]const u8 {
    api.get_field(state, idx, name);
    defer pop(api, state, 1);
    var len: usize = 0;
    const ptr = api.to_lstring(state, -1, &len) orelse return null;
    if (len == 0 or len > 512) return null;
    return ptr[0..len];
}

fn renderButtonTooltip(api: Api, state: *State, tooltip_idx: c_int, renderer: *FtRenderer, placement: ?ButtonTooltipPlacement) void {
    const label = tooltipField(api, state, tooltip_idx, "text") orelse return;
    const shortcut = tooltipField(api, state, tooltip_idx, "shortcut");
    const position = placement orelse {
        renderer.preRasterizeUiLabel(label, false);
        if (shortcut) |text| renderer.preRasterizeUiLabel(text, true);
        return;
    };
    const bg = parseHexColor(tooltipField(api, state, tooltip_idx, "bg") orelse "") orelse ghostty.ColorRgb{ .r = 35, .g = 39, .b = 47 };
    const fg = parseHexColor(tooltipField(api, state, tooltip_idx, "fg") orelse "") orelse ghostty.ColorRgb{ .r = 235, .g = 235, .b = 235 };
    const shortcut_fg = parseHexColor(tooltipField(api, state, tooltip_idx, "shortcut_fg") orelse "") orelse fg;
    const shortcut_bg = parseHexColor(tooltipField(api, state, tooltip_idx, "shortcut_bg") orelse "");
    const shortcut_border = parseHexColor(tooltipField(api, state, tooltip_idx, "shortcut_border") orelse "");
    const padding = 7.0;
    const gap = 4.0;
    const shortcut_gap = 8.0;
    const chip_padding = 4.0;
    const label_width = renderer.measureUiLabel(label, false);
    var width = label_width + 2 * padding;
    var show_shortcut = false;
    var shortcut_width: f32 = 0;
    if (shortcut) |text| {
        shortcut_width = renderer.measureUiLabel(text, true) + 2 * chip_padding;
        const extra = shortcut_gap + shortcut_width;
        if (width + extra + 2 * gap <= position.viewport[0]) {
            show_shortcut = true;
            width += extra;
        }
    }
    const height = renderer.ui_cell_h + 8;
    const below = position.anchor.y + position.anchor.height + gap;
    const y = if (position.allow_above and below + height > position.viewport[1]) position.anchor.y - height - gap else below;
    if (width + 2 * gap > position.viewport[0] or y < 0 or y + height > position.viewport[1]) return;
    const x = @round(std.math.clamp(position.anchor.x + (position.anchor.width - width) / 2, gap, position.viewport[0] - width - gap));
    drawRoundedRect(x, y, width, height, 6, bg.r, bg.g, bg.b, 255);
    drawRoundedRectOutline(x, y, width, height, 6, 1, fg.r, fg.g, fg.b, 64);
    renderer.drawUiLabel(x + padding, y + 4, label, fg.r, fg.g, fg.b, false);
    c.sgl_load_default_pipeline();
    if (show_shortcut) {
        const chip_x = x + padding + label_width + shortcut_gap;
        if (shortcut_bg) |chip| drawRoundedRect(chip_x, y + 3, shortcut_width, height - 6, 3, chip.r, chip.g, chip.b, 255);
        if (shortcut_border) |line| drawRoundedRectOutline(chip_x, y + 3, shortcut_width, height - 6, 3, 1, line.r, line.g, line.b, 255);
        renderer.drawUiLabel(chip_x + chip_padding, y + 4, shortcut.?, shortcut_fg.r, shortcut_fg.g, shortcut_fg.b, true);
        c.sgl_load_default_pipeline();
    }
}

fn renderTopbarTooltip(api: Api, state: *State, ui_idx: c_int, renderer: *FtRenderer, viewport: ?[2]f32) void {
    const saved_top = api.get_top(state);
    defer api.set_top(state, saved_top);
    api.get_field(state, ui_idx, "_topbar_tooltip");
    if (api.value_type(state, -1) != @backingInt(LuaType.function) or
        api.pcall(state, 0, 1, 0) != 0 or api.value_type(state, -1) != @backingInt(LuaType.table)) return;
    const tooltip_idx = absoluteIndex(api, state, -1);
    const size = viewport orelse return renderButtonTooltip(api, state, tooltip_idx, renderer, null);
    const id = tooltipField(api, state, tooltip_idx, "id") orelse return;
    if (!g_top_bar_cache.enabled) return;
    const hit = for (g_top_bar_cache.hits[0..g_top_bar_cache.hit_count]) |region| {
        if (region.node_id) |node_id| if (std.mem.eql(u8, id, node_id)) break region;
    } else return;
    renderButtonTooltip(api, state, tooltip_idx, renderer, .{
        .viewport = size,
        .anchor = .{ .x = hit.x, .y = g_top_bar_cache.y, .width = hit.width, .height = g_top_bar_cache.height },
    });
}

fn renderLuaWidgets(runtime: *lua_mod.Runtime) void {
    g_overlay_surface_count = 0;
    g_overlay_has_modal = false;
    g_sidebar_bounds = null;
    const ctx = g_widget_render_ctx orelse return;
    const scratch = &g_bar_widget_scratch;
    const api = runtime.context.api;
    const state = runtime.state;
    const saved_top = api.get_top(state);
    defer api.set_top(state, saved_top);
    api.get_field(state, LUA_GLOBALSINDEX, "hollow");
    if (@as(LuaType, @fromBackingInt(@intCast(api.value_type(state, -1)))) != .table) {
        pop(api, state, 1);
        return;
    }
    api.get_field(state, -1, "ui");
    if (@as(LuaType, @fromBackingInt(@intCast(api.value_type(state, -1)))) != .table) {
        pop(api, state, 2);
        return;
    }
    const ui_idx = lua_mod.absoluteIndex(api, state, -1);
    var reserved_sidebar_width: f32 = 0.0;
    var reserved_sidebar_side_right = false;
    var top_h: f32 = @as(f32, @floatFromInt(ctx.app.config.top_bar_height));
    var bottom_h: f32 = 0.0;

    if (pushBarCachedTable(api, state, ui_idx, "topbar_cache_dirty", "topbar_cache_layout", "_topbar_layout")) {
        const layout_idx = lua_mod.absoluteIndex(api, state, -1);
        api.get_field(state, layout_idx, "height");
        if (@as(LuaType, @fromBackingInt(@intCast(api.value_type(state, -1)))) == .number) {
            const height = api.to_number(state, -1);
            if (height > 0) top_h = @floatCast(height);
        }
        lua_mod.pop(api, state, 1);
        lua_mod.pop(api, state, 1);
    }

    if (pushBarCachedTable(api, state, ui_idx, "bottombar_cache_dirty", "bottombar_cache_layout", "_bottombar_layout")) {
        const layout_idx = lua_mod.absoluteIndex(api, state, -1);
        api.get_field(state, layout_idx, "height");
        if (@as(LuaType, @fromBackingInt(@intCast(api.value_type(state, -1)))) == .number) {
            const height = api.to_number(state, -1);
            if (height > 0) bottom_h = @as(f32, @floatCast(height));
        }
        lua_mod.pop(api, state, 1);
        lua_mod.pop(api, state, 1);
    }

    const bottom_y: f32 = ctx.height - bottom_h;

    if (top_h > 0 and pushBarCachedTable(api, state, ui_idx, "topbar_cache_dirty", "topbar_cache_state", "_topbar_state")) {
        parseBarWidgetView(&scratch.widget, api, state, lua_mod.absoluteIndex(api, state, -1), scratch.text_buf[0..], scratch);
        renderBarWidgetSurface(.top, ctx.renderer, ctx.app, ctx.width, 0.0, top_h, &scratch.widget);
        lua_mod.pop(api, state, 1);
    }

    if (bottom_h > 0 and pushBarCachedTable(api, state, ui_idx, "bottombar_cache_dirty", "bottombar_cache_state", "_bottombar_state")) {
        parseBarWidgetView(&scratch.widget, api, state, lua_mod.absoluteIndex(api, state, -1), scratch.text_buf[0..], scratch);
        renderBarWidgetSurface(.bottom, ctx.renderer, ctx.app, ctx.width, bottom_y, bottom_h, &scratch.widget);
        lua_mod.pop(api, state, 1);
    }

    api.get_field(state, -1, "_sidebar_state");
    if (@as(LuaType, @fromBackingInt(@intCast(api.value_type(state, -1)))) == .function and api.pcall(state, 0, 1, 0) == 0 and @as(LuaType, @fromBackingInt(@intCast(api.value_type(state, -1)))) == .table) {
        const sidebar_idx = absoluteIndex(api, state, -1);
        api.get_field(state, sidebar_idx, "width");
        const sidebar_cols = if (@as(LuaType, @fromBackingInt(@intCast(api.value_type(state, -1)))) == .number) @as(usize, @intFromFloat(api.to_number(state, -1))) else 24;
        pop(api, state, 1);
        const sidebar_width = @as(f32, @floatFromInt(sidebar_cols)) * ctx.renderer.ui_cell_w + ctx.renderer.ui_cell_w;

        api.get_field(state, sidebar_idx, "reserve");
        const reserve = api.to_boolean(state, -1) != 0;
        pop(api, state, 1);

        api.get_field(state, sidebar_idx, "side");
        var sidebar_on_right = false;
        var side_len: usize = 0;
        if (api.to_lstring(state, -1, &side_len)) |ptr| {
            sidebar_on_right = std.mem.eql(u8, ptr[0..side_len], "right");
        }
        pop(api, state, 1);
        if (reserve) {
            reserved_sidebar_width = sidebar_width;
            reserved_sidebar_side_right = sidebar_on_right;
        }

        const panel_x: f32 = if (sidebar_on_right) ctx.width - sidebar_width else 0.0;
        const panel_y: f32 = top_h;
        const panel_h: f32 = ctx.height - panel_y - bottom_h;
        g_sidebar_bounds = .{ .x = panel_x, .y = panel_y, .width = sidebar_width, .height = @max(0, panel_h) };
        if (g_sidebar_clay.active and panel_h > 0) {
            // Clay owns background, segments, clipping and scrolling.
            const pressed = pressedClayNode(&g_sidebar_clay, .{ .clay = g_sidebar_clay.surface_id }, .clickable);
            drawClaySurface(&g_sidebar_clay, ctx.renderer, sidebar_width, panel_h, panel_x, panel_y, true, pressed, &ctx.app.config);
        }
    }
    pop(api, state, 1);

    api.get_field(state, -1, "_overlay_state");
    if (@as(LuaType, @fromBackingInt(@intCast(api.value_type(state, -1)))) == .function and api.pcall(state, 0, 1, 0) == 0 and @as(LuaType, @fromBackingInt(@intCast(api.value_type(state, -1)))) == .table) {
        if (ctx.app.config.widget_backdrop.opacity < 1) {
            // Keep the overlay stack, including full-window dimmers, above
            // both the captured scene and the direct terminal glyphs.
            c.sgl_layer(1);
            c.sgl_viewport(0, 0, @intFromFloat(ctx.width), @intFromFloat(ctx.height), true);
            c.sgl_scissor_rect(0, 0, @intFromFloat(ctx.width), @intFromFloat(ctx.height), true);
        }
        defer c.sgl_layer(ctx.base_layer);
        const stacks_idx = absoluteIndex(api, state, -1);
        var stack_i: c_int = 1;
        while (true) : (stack_i += 1) {
            api.rawgeti(state, stacks_idx, stack_i);
            if (@as(LuaType, @fromBackingInt(@intCast(api.value_type(state, -1)))) == .nil_type) {
                pop(api, state, 1);
                break;
            }
            if (@as(LuaType, @fromBackingInt(@intCast(api.value_type(state, -1)))) == .table) {
                const overlay_idx = absoluteIndex(api, state, -1);
                if (ctx.app.session_notices.count != 0) {
                    api.get_field(state, overlay_idx, "stack_context");
                    var context_len: usize = 0;
                    if (api.to_lstring(state, -1, &context_len)) |context| {
                        if (std.mem.eql(u8, context[0..context_len], "modal")) g_overlay_has_modal = true;
                    }
                    pop(api, state, 1);
                }
                api.get_field(state, overlay_idx, "backdrop");
                var backdrop_color: ?ghostty.ColorRgb = null;
                var backdrop_alpha: u8 = 0;
                var dismiss_on_click = true;
                if (@as(LuaType, @fromBackingInt(@intCast(api.value_type(state, -1)))) == .table) {
                    api.get_field(state, -1, "color");
                    if (@as(LuaType, @fromBackingInt(@intCast(api.value_type(state, -1)))) == .string) {
                        var color_len: usize = 0;
                        if (api.to_lstring(state, -1, &color_len)) |color_ptr| {
                            backdrop_color = parseHexColor(color_ptr[0..color_len]);
                        }
                    }
                    pop(api, state, 1);

                    api.get_field(state, -1, "alpha");
                    if (@as(LuaType, @fromBackingInt(@intCast(api.value_type(state, -1)))) == .number) {
                        const value = api.to_number(state, -1);
                        backdrop_alpha = @intCast(std.math.clamp(@as(i32, @intFromFloat(value)), 0, 255));
                    }
                    pop(api, state, 1);

                    api.get_field(state, -1, "dismiss_on_click");
                    if (api.value_type(state, -1) == @backingInt(LuaType.boolean)) {
                        dismiss_on_click = api.to_boolean(state, -1) != 0;
                    }
                    pop(api, state, 1);
                }
                pop(api, state, 1);

                const overlay_index: usize = @intCast(stack_i);
                const surface = if (g_clay_surface.owner_index == overlay_index)
                    &g_clay_surface
                else if (overlay_index <= g_clay_overlays.items.len)
                    g_clay_overlays.items[overlay_index - 1]
                else
                    null;
                if (surface != null and surface.?.active and surface.?.owner_index == overlay_index) {
                    surface.?.overlay_backdrop = if (backdrop_color == null) .none else if (dismiss_on_click) .dismiss else .keep;
                    const content_x = if (reserved_sidebar_width > 0 and !reserved_sidebar_side_right) reserved_sidebar_width else 0;
                    const content_w = @max(1, ctx.width - reserved_sidebar_width);
                    const content_h = @max(1, ctx.height - top_h - bottom_h);
                    if (backdrop_color) |bg| {
                        if (backdrop_alpha > 0) drawBorderRect(content_x, top_h, content_w, content_h, bg.r, bg.g, bg.b, backdrop_alpha);
                    }
                    const pressed = pressedClayNode(surface.?, .{ .clay = surface.?.surface_id }, .clickable);
                    drawClaySurface(surface.?, ctx.renderer, content_w, content_h, content_x, top_h, false, pressed, &ctx.app.config);
                    if (g_overlay_surface_count < g_overlay_surfaces.len) {
                        g_overlay_surfaces[g_overlay_surface_count] = surface.?;
                        g_overlay_surface_count += 1;
                    }
                    reportClayMeasurements(runtime, ui_idx, surface.?);
                }
            }
            pop(api, state, 1);
        }
    }
    renderTopbarTooltip(api, state, ui_idx, ctx.renderer, .{ ctx.width, ctx.height });
    pop(api, state, 3);
}

fn preRasterizeLuaBarWidgets(runtime: *lua_mod.Runtime) void {
    const ctx = g_widget_pre_raster_ctx orelse return;
    const scratch = &g_bar_widget_scratch;
    const renderer = ctx.renderer;
    const api = runtime.context.api;
    const state = runtime.state;
    api.get_field(state, LUA_GLOBALSINDEX, "hollow");
    if (@as(LuaType, @fromBackingInt(@intCast(api.value_type(state, -1)))) != .table) {
        pop(api, state, 1);
        return;
    }
    api.get_field(state, -1, "ui");
    if (@as(LuaType, @fromBackingInt(@intCast(api.value_type(state, -1)))) != .table) {
        pop(api, state, 2);
        return;
    }
    const ui_idx = lua_mod.absoluteIndex(api, state, -1);

    const process_bar = struct {
        fn preRasterizeSegments(renderer_: *FtRenderer, segments: []const bar.Segment) void {
            for (segments) |seg| {
                if (seg.text.len == 0) continue;
                renderer_.preRasterizeUiLabel(seg.text, seg.bold);
            }
        }

        fn run(api_: Api, state_: *lua_mod.State, renderer_: *FtRenderer, scratch_: *BarWidgetScratch, ui_idx_: c_int, dirty_field: [:0]const u8, cache_field: [:0]const u8, producer_field: [:0]const u8) void {
            const dirty = barCacheDirty(api_, state_, ui_idx_, dirty_field);
            if (!dirty and !renderer_.atlas_dirty) return;
            if (pushBarCachedTable(api_, state_, ui_idx_, dirty_field, cache_field, producer_field)) {
                parseBarWidgetView(&scratch_.widget, api_, state_, lua_mod.absoluteIndex(api_, state_, -1), scratch_.text_buf[0..], scratch_);
                for (scratch_.widget.items[0..scratch_.widget.len]) |item| {
                    switch (item.kind) {
                        .segment => {
                            if (item.segment.segments_len > 0) {
                                preRasterizeSegments(renderer_, item.segment.segments[0..item.segment.segments_len]);
                            } else if (item.segment.segment.text.len > 0) {
                                renderer_.preRasterizeUiLabel(item.segment.segment.text, item.segment.segment.bold or item.segment.style.bold);
                            }
                        },
                        .tabs => {
                            for (item.tabs.tabs[0..item.tabs.len]) |tab| {
                                if (tab.segments_len > 0) {
                                    preRasterizeSegments(renderer_, tab.segments[0..tab.segments_len]);
                                } else if (tab.segment.text.len > 0) {
                                    renderer_.preRasterizeUiLabel(tab.segment.text, tab.segment.bold or tab.style.bold);
                                }
                            }
                        },
                        .spacer => {},
                    }
                }
                lua_mod.pop(api_, state_, 1);
            }
        }
    };

    process_bar.run(api, state, renderer, scratch, ui_idx, "topbar_cache_dirty", "topbar_cache_state", "_topbar_state");
    process_bar.run(api, state, renderer, scratch, ui_idx, "bottombar_cache_dirty", "bottombar_cache_state", "_bottombar_state");
    renderTopbarTooltip(api, state, ui_idx, renderer, null);

    pop(api, state, 2);
}

fn resetBarCache(cache: *BarCache, window_width: f32, y: f32, bar_h: f32) void {
    cache.* = .{
        .enabled = bar_h > 0,
        .width = window_width,
        .height = bar_h,
        .y = y,
    };
}

fn cacheBarHitRegion(cache: *BarCache, x: f32, width: f32, close_x: ?f32, close_w: f32, tab_index: ?usize, node_id: ?[]const u8, window_action: BarWindowAction) void {
    if (cache.hit_count >= cache.hits.len or width <= 0) return;
    cache.hits[cache.hit_count] = .{
        .x = x,
        .width = width,
        .close_x = close_x orelse 0,
        .close_w = close_w,
        .has_close = close_x != null,
        .tab_index = tab_index,
        .node_id = node_id,
        .window_action = window_action,
    };
    cache.hit_count += 1;
    if (node_id) |id| {
        if (g_widget_render_ctx) |ctx| {
            const surface: ui_semantics.Surface = if (cache == &g_top_bar_cache) .topbar else .bottombar;
            ctx.app.appendUiSemanticNode(surface, .button, true, id, "", .{
                .x = x,
                .y = cache.y,
                .width = width,
                .height = cache.height,
            });
        }
    }
}

fn hitTestBar(cache: *const BarCache, surface: BarSurface, mouse_x: f32, mouse_y: f32, window_width: f32) BarHit {
    var hit = BarHit{};
    if (!cache.enabled or mouse_y < cache.y or mouse_y >= cache.y + cache.height or mouse_x < 0 or mouse_x >= window_width) return hit;

    hit.surface = surface;
    var idx = @min(cache.hit_count, cache.hits.len);
    while (idx > 0) {
        idx -= 1;
        const region = cache.hits[idx];
        if (region.width <= 0) continue;
        if (mouse_x < region.x or mouse_x >= region.x + region.width) continue;

        hit.tab_index = region.tab_index;
        hit.node_id = region.node_id;
        hit.window_action = region.window_action;
        hit.bounds = .{ .x = region.x, .y = cache.y, .width = region.width, .height = cache.height };
        if (region.has_close and mouse_x >= region.close_x and mouse_x < region.close_x + region.close_w) {
            hit.close_tab_index = region.tab_index;
        }
        return hit;
    }
    return hit;
}

fn findTopbarAnchor(id: []const u8) ?ui_semantics.Bounds {
    const cache = &g_top_bar_cache;
    if (!cache.enabled) return null;
    for (cache.hits[0..cache.hit_count]) |hit| {
        if (hit.width > 0 and hit.node_id != null and std.mem.eql(u8, id, hit.node_id.?)) {
            return .{ .x = hit.x, .y = cache.y, .width = hit.width, .height = cache.height };
        }
    }
    return null;
}

fn topBarHitTest(_: *App, mouse_x: f32, mouse_y: f32, window_width: f32) BarHit {
    return hitTestBar(&g_top_bar_cache, .top, mouse_x, mouse_y, window_width);
}

fn bottomBarHitTest(_: *App, mouse_x: f32, mouse_y: f32, window_width: f32) BarHit {
    return hitTestBar(&g_bottom_bar_cache, .bottom, mouse_x, mouse_y, window_width);
}

fn updateBarHover(app: *App, mouse_x: f32, mouse_y: f32, window_width: f32, modifiers: u32) BarHit {
    const bottom_hit = bottomBarHitTest(app, mouse_x, mouse_y, window_width);
    const top_hit = topBarHitTest(app, mouse_x, mouse_y, window_width);
    const hit = if (bottom_hit.surface != null) bottom_hit else top_hit;
    _ = app.enqueueMouse(.{ .hover = .{
        .tab_index = hit.tab_index,
        .close_tab_index = hit.close_tab_index,
    } });
    if (hit.surface == .top) {
        if (hit.node_id) |id| {
            const mods = ghosttyMods(modifiers);
            app.emitLuaBuiltInEvent("topbar:hover", .{ .topbar_node = .{ .id = id, .mods = mods, .shifted = (modifiers & c.SAPP_MODIFIER_SHIFT) != 0 } });
        } else {
            app.emitLuaBuiltInEvent("topbar:leave", .none);
        }
        app.emitLuaBuiltInEvent("bottombar:leave", .none);
        return hit;
    }

    app.emitLuaBuiltInEvent("topbar:leave", .none);
    if (hit.node_id) |id| {
        const mods = ghosttyMods(modifiers);
        app.emitLuaBuiltInEvent("bottombar:hover", .{ .bottombar_node = .{ .id = id, .mods = mods, .shifted = (modifiers & c.SAPP_MODIFIER_SHIFT) != 0 } });
    } else {
        app.emitLuaBuiltInEvent("bottombar:leave", .none);
    }
    return hit;
}

fn overlayScrollbarRatio(scrollbar: OverlayScrollbar, pointer_y: f32, grab_y: f32) f32 {
    const travel = @max(@as(f32, 0), scrollbar.height - scrollbar.thumb_height);
    if (travel == 0) return 0;
    const thumb_y = std.math.clamp(pointer_y - grab_y, scrollbar.y, scrollbar.y + travel);
    return (thumb_y - scrollbar.y) / travel;
}

fn emitOverlayScrollbar(app: *App, scrollbar: OverlayScrollbar, pointer_y: f32, grab_y: f32) void {
    app.emitLuaBuiltInEvent("overlay:scrollbar", .{ .overlay_scrollbar = .{
        .id = scrollbar.id,
        .ratio = overlayScrollbarRatio(scrollbar, pointer_y, grab_y),
        .index = scrollbar.stack_index,
    } });
}

fn cancelOverlayScrollbarDrag() void {
    g_overlay_scrollbar_drag_id_len = 0;
    g_overlay_scrollbar_drag_grab_y = 0;
    g_overlay_scrollbar_drag_stack_index = 0;
}

fn scrollbarTrackRowForPosition(metrics: App.ScrollbarMetrics, pointer_y: f32, grab_offset_y: f32) u64 {
    const travel = @max(@as(f32, 0.0), metrics.track_h - metrics.thumb_h);
    if (travel <= 0 or metrics.total <= metrics.len) return 0;

    const thumb_y = std.math.clamp(pointer_y - grab_offset_y, metrics.track_y, metrics.track_y + travel);
    const ratio = (thumb_y - metrics.track_y) / travel;
    const max_top = if (metrics.total > metrics.len) metrics.total - metrics.len else 0;
    return @intFromFloat(@round(ratio * @as(f32, @floatFromInt(max_top))));
}

fn scrollbarHitThumb(metrics: App.ScrollbarMetrics, x: f32, y: f32) bool {
    return x >= metrics.track_x and x < metrics.track_x + metrics.track_w and y >= metrics.thumb_y and y < metrics.thumb_y + metrics.thumb_h;
}

fn drawScrollbar(app: *App, metrics: App.ScrollbarMetrics) void {
    const cfg = app.config.scrollbar;
    const hover = g_scrollbar_hover_pane == metrics.pane;
    const active = g_scrollbar_drag_pane == metrics.pane;
    const thumb_color = if (active)
        cfg.thumb_active_color
    else if (hover)
        cfg.thumb_hover_color
    else
        cfg.thumb_color;
    const inset_x = metrics.track_x + 2.0;
    const inset_w = @max(@as(f32, 2.0), metrics.track_w - 4.0);

    drawBorderRect(metrics.track_x, metrics.track_y, metrics.track_w, metrics.track_h, cfg.track_color.r, cfg.track_color.g, cfg.track_color.b, 72);
    drawBorderRect(metrics.track_x + metrics.track_w - 1.0, metrics.track_y, 1.0, metrics.track_h, cfg.border_color.r, cfg.border_color.g, cfg.border_color.b, 96);
    drawBorderRect(inset_x, metrics.track_y, 1.0, metrics.track_h, cfg.border_color.r, cfg.border_color.g, cfg.border_color.b, 36);
    drawBorderRect(inset_x, metrics.thumb_y, inset_w, metrics.thumb_h, thumb_color.r, thumb_color.g, thumb_color.b, if (active) 230 else 190);
}

fn framebufferSize() struct { width: f32, height: f32 } {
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

fn rebuildFtRenderer(app: *App) void {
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

fn sleepForFrameCap(app: *App, wake_generation: u32, frame_start_ns: i128, frame_end_ns: i128, target_fps: u32) void {
    if (app.config.vsync or target_fps == 0 or app.hasPendingCommand()) return;

    const target_frame_ns = @divFloor(std.time.ns_per_s, @as(i128, @intCast(target_fps)));
    const deadline_ns = frame_start_ns + target_frame_ns;
    if (frame_end_ns >= deadline_ns) return;

    sleepUntilWakeOrDeadline(app, wake_generation, deadline_ns);
}

fn frameDeadlineNs(app: *const App) i128 {
    const target_fps: u32 = if (!app.config.vsync and app.config.max_fps > 0) app.config.max_fps else 60;
    const configured_deadline_ns = @divFloor(std.time.ns_per_s, @as(i128, @intCast(target_fps)));
    // Keep 120 FPS caps from treating ordinary 60 FPS work as overload.
    return @max(@divFloor(std.time.ns_per_s, 60), configured_deadline_ns);
}

fn sleepUntilWakeOrDeadline(app: *App, wake_generation: u32, deadline_ns: i128) void {
    var now_ns = io.nanoTimestamp();
    while (now_ns < deadline_ns and app.currentWakeGeneration() == wake_generation) {
        const remaining_ns = deadline_ns - now_ns;
        app.waitForWake(wake_generation, @intCast(remaining_ns));
        now_ns = io.nanoTimestamp();
    }
}

/// `.always` shaders animate on their own, but an idle window still paces them
/// with the idle frame cap. Only the idle wake-up renders them at full rate.
fn activeShaderAnimation(animation: Config.CustomShader.Animation) Config.CustomShader.Animation {
    return if (animation == .always) .off else animation;
}

fn shouldUseIdleFrameCap(app: *App, visually_active: bool, now_ns: i128) bool {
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
    g_last_frame_time_ns = 0;
    g_last_perf_sample_ns = 0;
    g_perf_accum_frame_ns = 0;
    g_perf_accum_frames = 0;
    g_perf_fps = 0;
    g_perf_frame_ms = 0;
    g_perf_window_max_frame_ns = 0;
    g_perf_max_frame_ms = 0;
    g_phase_accum_tick_ns = 0;
    g_phase_accum_offscreen_ns = 0;
    g_phase_accum_swapchain_ns = 0;
    g_phase_accum_offscreen_terminal_ns = 0;
    g_phase_accum_offscreen_bar_preraster_ns = 0;
    g_phase_accum_swapchain_panes_ns = 0;
    g_phase_accum_swapchain_ui_ns = 0;
    g_phase_accum_swapchain_glyph_ns = 0;
    g_phase_accum_swapchain_submit_ns = 0;
    g_phase_accum_dirty_frames = 0;
    g_phase_accum_clean_frames = 0;
    g_phase_sample_frames = 0;
    g_phase_last_log_ns = 0;
    g_last_frame_tick_ms = 0;
    g_last_frame_offscreen_ms = 0;
    g_last_frame_queue_ms = 0;
    g_last_frame_gpu_ms = 0;
    g_last_frame_swap_ms = 0;
    g_last_frame_offscreen_terminal_ms = 0;
    g_last_frame_offscreen_bar_preraster_ms = 0;
    g_last_frame_swapchain_panes_ms = 0;
    g_last_frame_swapchain_ui_ms = 0;
    g_last_frame_swapchain_glyph_ms = 0;
    g_last_frame_swapchain_submit_ms = 0;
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
fn evictStalePaneCaches(app: *App) void {
    for (&g_pane_caches) |*slot| {
        const entry = if (slot.*) |*entry| entry else continue;
        // Check if this pane pointer is still alive in the mux.
        var found = false;
        var iter = app.mux.?.paneIterator();
        while (iter.next()) |live_pane| {
            if (live_pane == entry.pane) {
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

fn invalidateAllPaneCaches() void {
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

var execution_gap: @import("../agent/diagnostics.zig").ExecutionGap = .{};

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

fn frameCb(user_data: ?*anyopaque) callconv(.c) void {
    const app = appFromUserData(user_data) orelse return;
    if (execution_gap.observe(@import("../agent/diagnostics.zig").utcMillis())) |gap| std.log.info("runtime.execution_gap wall_elapsed_ms={d} possible_sleep_or_stall=true", .{gap});
    const profile_start = app_profile.start();
    var profile_rendered = false;
    var profile_active_wall: ?i128 = null;
    defer app_profile.finish(profile_start, profile_rendered, profile_active_wall);
    flushPendingMouseMove(app);
    const frame_start_ns = io.nanoTimestamp();
    var busy_start_ns = frame_start_ns;
    var profile_before_idle_ns: i128 = 0;
    var frame_busy_recorded = false;
    defer if (!frame_busy_recorded) {
        app.previous_frame_slow = io.nanoTimestamp() - busy_start_ns > frameDeadlineNs(app);
    };
    const frame_wake_generation = app.currentWakeGeneration();
    const collect_perf = app.config.debug_overlay;
    if (collect_perf) {
        updatePerfCounters(frame_start_ns);
    }
    if (builtin.os.tag == .windows and !g_window_chrome_applied) {
        g_window_chrome_applied = applyWindowChrome(app);
    }
    if (builtin.os.tag == .windows and g_requested_backdrop != app.config.background.backdrop) {
        if (c.sapp_win32_get_hwnd()) |hwnd| {
            applyWindowBackdrop(@ptrCast(@constCast(hwnd)), app);
        }
    }
    g_frame_index += 1;
    if (g_frames_since_drag_release < std.math.maxInt(usize)) g_frames_since_drag_release += 1;
    if (g_ignore_resize_frames > 0) g_ignore_resize_frames -= 1;
    if (@atomicLoad(bool, &g_restore_pending, .acquire)) {
        @atomicStore(bool, &g_restore_pending, false, .release);
        logRestoreFrame();
        invalidateAllPaneCaches();
        mux_ops.invalidateAllPanes(app);
        // Do not trust sapp_widthf()/heightf() here on Windows restore.
        // Sokol can still report the transient minimized size (e.g. 160x28)
        // for one frame, which collapses the shell grid to 17x1 and makes the
        // restored terminal look as if `clear` ran.  The real resize is handled
        // by the restore/resize events themselves.
    }
    if (!g_logged_first_frame) {
        g_logged_first_frame = true;
        std.log.info("sokol first frame (ft renderer)", .{});
    }
    app.tick() catch {};
    if (g_layout_drag) |*drag| {
        if (layoutDragWorkspace(app, drag.*) == null or g_overlay_has_modal or quick_select.inputActive(app)) {
            if (!drag.canceled) {
                setMouseCursor(c.SAPP_MOUSECURSOR_ARROW);
                app.requestRedraw();
            }
            drag.canceled = true;
        } else if (drag.hover_tab != null and drag.started and !drag.canceled) {
            const before = drag.preview_tab;
            updateLayoutDrag(app, drag, g_mouse_x, g_mouse_y, io.nanoTimestamp());
            if (before != drag.preview_tab) app.requestRedraw();
        }
    }
    updateTerminalPointerCursor(app);
    if (!app.config.hide_mouse_cursor_when_typing) setMouseCursorHidden(false);
    // Release cached render textures for panes destroyed during tick()
    // (closed tab, closed split, dead PTY). Must happen after tick() so the
    // mux has already removed dead panes from its lists.
    if (app.mux != null) evictStalePaneCaches(app);
    const after_tick_ns = io.nanoTimestamp();
    expirePaneControlPress(app, after_tick_ns);
    if (g_pane_control_tooltip_at) |deadline| {
        if (after_tick_ns >= deadline) {
            g_pane_control_tooltip_at = null;
            app.requestRedraw();
        }
    }
    if (g_button_press.expire(after_tick_ns)) app.requestRedraw();
    const quick_press = g_button_press.target != null and !g_button_press.held;

    if (app.pending_quit) {
        // Keep the quit request path non-blocking. Full teardown can wait for
        // Sokol's cleanup callback, otherwise PTY/process shutdown can stall
        // the live window and leave it in a "Not Responding" state.
        c.sapp_request_quit();
        app.invalidateUiSemanticFrame();
        c.sapp_skip_present();
        return;
    }

    if (builtin.os.tag == .windows) {
        if (g_subclassed_hwnd) |hwnd| taskbar_badge.update(hwnd, app);
    }
    if (app.pending_window_minimize) {
        app.pending_window_minimize = false;
        c.hollow_minimize_window();
    }
    if (app.pending_window_toggle_maximize) {
        app.pending_window_toggle_maximize = false;
        c.hollow_toggle_maximize_window();
    }

    const current_shader_bg = (g_post_chain.background_options orelse app.config.background).forWindowFocus(app.window_focused);
    var visually_active = true;
    if (g_drag_node == null) {
        const atlas_upload_pending = if (g_ft_renderer) |*renderer| renderer.atlas_dirty else false;
        visually_active = quick_press or app.hasVisualActivity() or atlas_upload_pending or cmd_ipc.hasPendingScreenshot(app) or
            g_post_chain.wantsFrame(after_tick_ns, activeShaderAnimation(app.config.custom_shader.animation), current_shader_bg);
    }
    var use_idle_frame_cap = shouldUseIdleFrameCap(app, visually_active, after_tick_ns);

    if (g_drag_node == null and !visually_active) {
        // With vsync on, a long pre-render idle sleep can push a newly-active
        // frame past the next refresh and make scrolling feel like 30 FPS.
        const idle_fps = if (use_idle_frame_cap) app.config.idle_max_fps else 0;
        const idle_frame_ns = if (idle_fps > 0)
            @divFloor(std.time.ns_per_s, @as(i128, @intCast(idle_fps)))
        else if (app.config.vsync)
            @as(i128, 8_000_000)
        else
            g_idle_frame_ns;
        const fps_deadline_ns = frame_start_ns + idle_frame_ns;
        const timed_wake_ns = app.nextIdleWakeNs();
        var idle_deadline_ns = if (timed_wake_ns != 0 and timed_wake_ns < fps_deadline_ns) timed_wake_ns else fps_deadline_ns;
        if (g_pane_control_tooltip_at) |deadline| idle_deadline_ns = @min(idle_deadline_ns, deadline);
        if (g_post_chain.backgroundDeadline(current_shader_bg)) |shader_deadline_ns| {
            idle_deadline_ns = @min(idle_deadline_ns, shader_deadline_ns);
        }
        if (profile_start != null) profile_before_idle_ns = io.nanoTimestamp() - frame_start_ns;
        sleepUntilWakeOrDeadline(app, frame_wake_generation, idle_deadline_ns);
        busy_start_ns = io.nanoTimestamp();
        // Returning without also suppressing the backend present rotates to an
        // unrendered flip-model buffer on D3D11, producing a black flash.
        const atlas_upload_pending = if (g_ft_renderer) |*renderer| renderer.atlas_dirty else false;
        const shader_wake = g_post_chain.wantsFrame(busy_start_ns, app.config.custom_shader.animation, current_shader_bg);
        if (g_drag_node == null and !app.hasVisualActivity() and !atlas_upload_pending and !shader_wake) {
            c.sapp_skip_present();
            return;
        }
        if (shader_wake) use_idle_frame_cap = false;
    }

    if (@atomicLoad(bool, &g_window_iconified, .acquire)) {
        cmd_ipc.finishScreenshot(app, null, 0, 0);
        app.invalidateUiSemanticFrame();
        c.sapp_skip_present();
        return;
    }

    const offscreen_start_ns = if (collect_perf) io.nanoTimestamp() else 0;

    const fb = framebufferSize();
    const width = fb.width;
    const height = fb.height;
    if (width <= 0 or height <= 0) {
        app.invalidateUiSemanticFrame();
        c.sapp_skip_present();
        return;
    }

    if (app.pending_renderer_refresh) {
        app.pending_renderer_refresh = false;
        rebuildFtRenderer(app);
    }
    // Resolve background color for the clear pass.
    const default_clear = defaultClearColor(app);
    var clear_r: f32 = @as(f32, @floatFromInt(default_clear[0])) / 255.0;
    var clear_g: f32 = @as(f32, @floatFromInt(default_clear[1])) / 255.0;
    var clear_b: f32 = @as(f32, @floatFromInt(default_clear[2])) / 255.0;
    if (app.ghostty) |*runtime| {
        if (app.activePane()) |pane| {
            if (readyTerminal(pane)) |term| {
                if (!app.config.terminal_theme.enabled) {
                    if (runtime.renderStateColorsInto(term.render_state, &g_render_state_colors_scratch)) {
                        clear_r = @as(f32, @floatFromInt(g_render_state_colors_scratch.background.r)) / 255.0;
                        clear_g = @as(f32, @floatFromInt(g_render_state_colors_scratch.background.g)) / 255.0;
                        clear_b = @as(f32, @floatFromInt(g_render_state_colors_scratch.background.b)) / 255.0;
                    }
                }
            }
        }
    }

    // ── Phase 1: Offscreen passes (render each pane to its cached RT) ────────
    //
    // Must happen BEFORE sg_begin_pass for the swapchain because sokol does not
    // allow nested passes.  For each pane we check the ghostty dirty flag:
    //   - dirty (or cache doesn't exist / wrong size): re-render to RT.
    //   - clean: skip queueInViewport entirely — just blit the cached texture.
    //
    // The atlas is flushed once per frame (inside the first dirty pane's
    // renderToCache call via queueInViewport → flushAtlas).

    var overlay_keyboard_owner: usize = 0;
    if (g_ft_renderer) |*renderer| {
        renderer.beginFrame();
        if (app.lua) |*lua| {
            g_widget_pre_raster_ctx = .{ .app = app, .renderer = renderer, .menu_area = app.contentBounds() };
            lua.withLockedState(void, prepareClaySurface);
            g_widget_pre_raster_ctx = null;
            overlay_keyboard_owner = g_clay_surface.keyboard_owner;
        }
    }
    app.setOverlayKeyboardFocus(overlay_keyboard_owner != 0);
    const keyboard_pane = if (overlay_keyboard_owner == 0) app.activePane() else null;

    // Compute layout once (used in both phases).
    var layout_buf: [MAX_LAYOUT_LEAVES]LayoutLeaf = undefined;
    const leaves = app.computeActiveLayout(&layout_buf);
    const maximized = if (app.mux) |*mux| if (mux.activeTab()) |tab| tab.maximized_pane else null else null;
    // Layout appends floats in paint order, after docks and tiled/maximized panes.
    const first_float = for (leaves, 0..) |leaf, index| {
        if (leaf.pane.is_floating and leaf.pane != maximized) break index;
    } else leaves.len;
    const base_leaves = leaves[0..first_float];
    const floating_leaves = leaves[first_float..];
    var offscreen_terminal_ns: i128 = 0;
    var offscreen_bar_preraster_ns: i128 = 0;

    const notice_value = app.session_notices.currentNative();
    var notice_text: session_notice.Text = .{};
    if (notice_value) |value| {
        notice_text.format(value);
        if (g_ft_renderer) |*renderer| {
            for (notice_text.lines[0..notice_text.count]) |line| renderer.preRasterizeUiLabel(line, false);
        }
    }
    const pane_controls = if (g_mouse_button_down == null and g_ft_renderer != null)
        paneControls(app, &g_ft_renderer.?, leaves)
    else
        null;
    // Layout changes can put a different pane under a stationary pointer.
    _ = setPaneControlHover(if (pane_controls) |controls| controls.hover(app) else null, after_tick_ns);
    if (g_ft_renderer) |*renderer| {
        renderFloatingPills(app, renderer, false);
        for (leaves) |leaf| if (leaf.header > 0) renderDockHeader(app, renderer, leaf, false);
        renderDockHeaderTooltip(app, renderer, leaves, false);
        if (pane_controls) |controls| {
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
    if (g_ft_renderer) |*renderer| if (app.ghostty) |*runtime| {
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
    const atlas_reset_this_frame = if (g_ft_renderer) |*renderer| renderer.atlas_reset_this_frame else false;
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
    const use_direct_render = app.config.renderer_single_pane_direct and leaves.len == 0 and !atlas_reset_this_frame and !app.config.background.translucentCells();
    const use_safe_render = app.config.renderer_safe_mode and !composite_floats and !sync_cache_supported;
    const auto_disable_multi_pane_cache = leaves.len > MAX_CACHED_VISIBLE_PANES;
    const use_direct_multi_pane = (app.config.renderer_disable_multi_pane_cache or auto_disable_multi_pane_cache) and leaves.len > 1 and !composite_floats and !sync_cache_supported;
    const sync_cache_unready = if (!visible_sync_output or use_safe_render or use_direct_multi_pane or use_direct_render)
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
        (use_safe_render or use_direct_multi_pane or use_direct_render or sync_cache_unready) and
        g_renderer_ready)
    {
        c.sapp_skip_present();
        return;
    }
    if (use_direct_multi_pane) {
        releaseAllPaneCaches();
    } else {
        prunePaneCachesToVisible(leaves, single_visible_pane);
    }
    if (g_ft_renderer) |*renderer| {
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
                    rt: *ghostty.Runtime,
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
                    const geometry_stale = cache_entry.force_full_frames > 0 or g_drag_node != null or cache_entry.layout_generation != layout_generation;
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
                        if (rt.renderStateColorsInto(term.render_state, &g_render_state_colors_scratch)) {
                            bg_color = g_render_state_colors_scratch.background;
                            cr = @as(f32, @floatFromInt(g_render_state_colors_scratch.background.r)) / 255.0;
                            cg = @as(f32, @floatFromInt(g_render_state_colors_scratch.background.g)) / 255.0;
                            cb = @as(f32, @floatFromInt(g_render_state_colors_scratch.background.b)) / 255.0;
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
                    const cursor_pos = rt.cursorPos(term.render_state);
                    const cursor_row = if (cursor_pos) |cp| @as(usize, cp.y) else std.math.maxInt(usize);
                    const cursor_col = if (cursor_pos) |cp| @as(usize, cp.x) else std.math.maxInt(usize);
                    const cursor_visible = rt.cursorVisible(term.render_state);
                    const busy_cursor = if (focused) terminal_render_app.busyShellCursor(pane, &cfg.cursor) else null;
                    const cursor_blinking = focused and busy_cursor == null and rt.cursorBlinking(term.render_state);
                    const cursor_password_input = rt.cursorPasswordInput(term.render_state);
                    const cursor_blink_visible = cursor_pos == null or
                        !cursor_visible or
                        !cursor_blinking or
                        cursor_password_input or
                        terminal_render_app.cursorBlinkVisible(rt, term.render_state, pane, app_ctx, focused, io.nanoTimestamp());
                    const cursor_wide_tail = rt.cursorWideTail(term.render_state);
                    const cursor_style = busy_cursor orelse rt.cursorVisualStyle(term.render_state);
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
                        if (g_frames_since_drag_release < 10) {
                            std.log.info("post_release[{d}] pane={x} cached_clean (skipped render entirely)", .{ g_frames_since_drag_release, pane.id });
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
                    if (g_frames_since_drag_release < 10) {
                        std.log.info(
                            "post_release[{d}] pane={x} dirty={s} force_full={} ff_frames={d} geom_stale={} atlas_stale={} needs_clear={} stable={} unsettled={} size_mm={} grid_chg={} pty_active={} rows_rendered={d} rows_skipped={d}",
                            .{
                                g_frames_since_drag_release,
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
                    const use_row_map = g_drag_node == null and dirty_level != .full and !force_full;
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
                        rt,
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

            if (use_safe_render or use_direct_multi_pane) {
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
                if (use_direct_render) {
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

        if (use_safe_render or use_direct_multi_pane) {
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
        if (app.config.debug_overlay) offscreen_terminal_ns += io.nanoTimestamp() - offscreen_terminal_start_ns;

        if (app.lua) |*lua| {
            const now_ns = io.nanoTimestamp();
            const needs_topbar = app.barCacheNeedsRefresh(.topbar, now_ns);
            const needs_bottombar = app.barCacheNeedsRefresh(.bottombar, now_ns);
            const offscreen_bar_preraster_start_ns = if (app.config.debug_overlay) io.nanoTimestamp() else 0;
            if (needs_topbar or needs_bottombar) {
                g_widget_pre_raster_ctx = .{ .app = app, .renderer = renderer };
                defer g_widget_pre_raster_ctx = null;
                lua.withLockedState(void, preRasterizeLuaBarWidgets);
            }
            if (app.config.debug_overlay) offscreen_bar_preraster_ns += io.nanoTimestamp() - offscreen_bar_preraster_start_ns;
        }

        // Flush atlas if any new glyphs were rasterized during the offscreen
        // pass(es) — needed before the swapchain pass uses the atlas.
        // Native notice glyphs also need uploading in the direct-render path.
        if (!use_direct_render or notice_value != null) {
            renderer.flushAtlasIfDirty();
        }
    }
    const after_offscreen_ns = if (app.config.debug_overlay) io.nanoTimestamp() else 0;

    // ── Phase 2: Swapchain pass ────────────────────────────────────────────

    // Upload any pending glyph vertices BEFORE beginning the swapchain pass.
    // sg_update_buffer must NOT be called inside an active sg_pass on D3D11.
    if (g_ft_renderer) |*renderer| {
        _ = renderer.uploadGlyphVerts();
    }

    g_background_image.sync(app.allocator, app.config.background.image);
    var shader_notice: @import("shaders/shadertoy.zig").Log = .{};
    g_post_chain.sync(app.allocator, app.config.custom_shader.paths.items, app.config.background, app.config.custom_shader.generation, &shader_notice);
    const shader_bg = (g_post_chain.background_options orelse app.config.background).forWindowFocus(app.window_focused);
    const shader_now_ns = io.nanoTimestamp();
    const shader_active = g_post_chain.anyActive();
    defer if (shader_active) g_post_chain.endFrame();
    if (shader_active) {
        g_post_chain.noteFocus(shader_now_ns, app.window_focused);
        if (g_ft_renderer) |*renderer| if (app.ghostty) |*runtime| if (app.activePane()) |active_pane| {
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
                g_post_chain.uniforms.cursor_visible = false;
            }
        } else if (overlay_keyboard_owner == 0) {
            g_post_chain.uniforms.cursor_visible = false;
        }
        const u = &g_post_chain.uniforms;
        u.cursor_trail_decay = @as(f32, @floatFromInt(app.config.cursor.trail.decay)) / 1000;
        u.cursor_trail_min_distance = app.config.cursor.trail.min_distance;
        u.cursor_trail_color = if (app.config.cursor.trail.color) |color| rgbUniform(color) else u.cursor_color;
        g_post_chain.beginFrame(shader_now_ns, width, height);
    }

    const clear_alpha: f32 = if (g_transparent_surface) app.config.background.opacity else 1.0;
    g_post_chain.prepareBackground(shader_bg, @intFromFloat(width), @intFromFloat(height), shader_now_ns, clear_alpha);
    g_swapchain_pass = std.mem.zeroes(c.sg_pass);
    const shader_scene = g_post_chain.sceneAttachments(@intFromFloat(width), @intFromFloat(height));
    const widget_backdrop = app.config.widget_backdrop;
    const can_blur = widget_backdrop.blur and widget_backdrop.opacity < 1;
    if (!can_blur and g_widget_blur.size[0] != 0) g_widget_blur.deinit();
    const has_widget_panel = can_blur and app.lua != null and g_clay_surface.active and g_clay_surface.owner_index > 0 and
        (g_clay_surface.frame.enabled and g_clay_surface.nodes[0].bg.a > 0 or for (g_clay_overlays.items) |surface| {
            if (surface.active and surface.frame.enabled and surface.nodes[0].bg.a > 0) break true;
        } else false);
    const widget_scene = if (has_widget_panel and g_widget_scene_pip.id != 0)
        g_widget_blur.prepare(app.allocator, @intFromFloat(width), @intFromFloat(height))
    else
        null;
    g_widget_blur_frame = widget_scene != null;
    if (widget_scene orelse shader_scene) |attachments| {
        g_swapchain_pass.attachments = attachments;
    } else {
        g_swapchain_pass.swapchain = c.sglue_swapchain();
    }
    g_swapchain_pass.action.colors[0].load_action = c.SG_LOADACTION_CLEAR;
    g_swapchain_pass.action.colors[0].clear_value = .{ .r = clear_r * clear_alpha, .g = clear_g * clear_alpha, .b = clear_b * clear_alpha, .a = clear_alpha };
    if (g_widget_blur_frame) {
        // Queue the sharp copy before batching vertices. Layer 2 is drawn
        // into the destination after the scene and both blur passes finish.
        c.sgl_layer(2);
        c.sgl_defaults();
        c.sgl_viewport(0, 0, @intFromFloat(width), @intFromFloat(height), true);
        c.sgl_scissor_rect(0, 0, @intFromFloat(width), @intFromFloat(height), true);
        c.sgl_matrix_mode_projection();
        c.sgl_ortho(0, width, height, 0, -1, 1);
        c.sgl_load_pipeline(g_widget_scene_pip);
        c.sgl_enable_texture();
        c.sgl_texture(g_widget_blur.sceneTexture(), g_widget_blur.sampler);
        c.sgl_begin_quads();
        widgetSceneQuad(0, 0, width, height);
        c.sgl_end();
        c.sgl_defaults();
        c.sgl_layer(0);
    }
    c.sg_begin_pass(&g_swapchain_pass);
    g_post_chain.drawBackground(shader_bg.shader_opacity, shader_bg.shader_brightness, clear_alpha);
    // Background layers must precede even terminal geometry queued before this pass.
    c.sgl_layer(-4);
    if (g_ft_renderer) |*renderer| {
        const bg = app.config.background;
        g_background_image.draw(renderer.atlas_pip, bg.image_fit, bg.image_opacity, width, height);
    }
    if (app.config.background.overlay_color) |color| {
        const opacity = app.config.background.overlay_opacity;
        if (opacity > 0) {
            c.sgl_defaults();
            c.sgl_viewport(0, 0, @intFromFloat(width), @intFromFloat(height), true);
            c.sgl_scissor_rect(0, 0, @intFromFloat(width), @intFromFloat(height), true);
            c.sgl_load_pipeline(g_background_overlay_pip);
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
    var swapchain_panes_ns: i128 = 0;
    var swapchain_ui_ns: i128 = 0;
    var swapchain_glyph_ns: i128 = 0;

    // Blit each pane's cached RT into the swapchain pass.
    // For single pane without tab bar with direct render enabled, render directly instead.
    // use_direct_render was computed once above before both phases.
    const swapchain_panes_start_ns = if (app.config.debug_overlay) io.nanoTimestamp() else 0;
    if (g_ft_renderer) |*renderer| {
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
    if (app.config.debug_overlay) swapchain_panes_ns += io.nanoTimestamp() - swapchain_panes_start_ns;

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
                const frame = @import("../mux.zig").dockFrameBounds(leaf);
                const x0: f32 = @floatFromInt(frame.x);
                const y0: f32 = @floatFromInt(frame.y);
                const lw: f32 = @floatFromInt(frame.width);
                const lh: f32 = @floatFromInt(frame.height);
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
    resetBarCache(&g_top_bar_cache, width, 0.0, @floatFromInt(tbh_u));
    resetBarCache(&g_bottom_bar_cache, width, height - @as(f32, @floatFromInt(bbh_u)), @floatFromInt(bbh_u));
    app.beginUiSemanticFrame();
    if (g_ft_renderer) |*renderer| {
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
            if (leaf.floating_frame) |frame| {
                const previous = if (i > 0) floating_leaves[i - 1].floating_frame else null;
                const next = if (i + 1 < floating_leaves.len) floating_leaves[i + 1].floating_frame else null;
                const outer = layout_drag.rect(frame.bounds);
                const radius = style.radius(outer.width, outer.height);
                if (previous == null or previous.?.root != frame.root) {
                    frame_has_focus = false;
                    drawFloatingShadow(outer, radius, style.shadow_size, style.shadow_opacity);
                    const seam = app.config.split_inactive_color;
                    drawRoundedRect(outer.x, outer.y, outer.width, outer.height, radius, seam.r, seam.g, seam.b, 255);
                }
                frame_has_focus = frame_has_focus or leaf.pane == active;
                drawFloatingPaneContent(app, renderer, leaf, width, height, radius, if (active != null and leaf.pane != active) dim_alpha else 0, bell_now);
                if (next == null or next.?.root != frame.root) {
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

    if (g_ft_renderer) |*renderer| {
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
                if (leaf.header > 0 and !boundsCoveredByFloat(floating_leaves, @import("../mux.zig").dockHeaderBounds(leaf).?)) renderDockHeader(app, renderer, leaf, true);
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
        if (notice_value) |value| drawSessionNotice(app, renderer, value, &notice_text);

        if (app.lua) |*lua| {
            g_widget_render_ctx = .{ .app = app, .renderer = renderer, .width = width, .height = height, .base_layer = widget_base_layer };
            defer g_widget_render_ctx = null;
            lua.withLockedState(void, renderLuaWidgets);
        } else {
            // A failed Lua reload must not leave stale modal hit ownership
            // blocking this native fallback.
            g_overlay_surface_count = 0;
            g_overlay_has_modal = false;
        }
        c.sgl_layer(1);
        drawLayoutDrag(app, renderer, leaves, pane_controls);
        c.sgl_layer(0);
        if (g_clay_surface.owner_index == 0) {
            const pressed = pressedClayNode(&g_clay_surface, .{ .clay = g_clay_surface.surface_id }, .clickable_root);
            drawClaySurface(&g_clay_surface, renderer, width, height, 0, 0, false, pressed, &app.config);
        }
        drawGridDebug(app, renderer, width, height);
    }
    if (@atomicLoad(bool, &g_window_iconified, .acquire)) {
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
    swapchain_ui_ns += io.nanoTimestamp() - swapchain_ui_start_ns;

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
    if (g_ft_renderer) |*renderer| {
        if (app.config.renderer_disable_swapchain_glyphs) {
            renderer.discardGlyphQuads();
        } else {
            renderer.drawGlyphQuads(width, height, false, .{ 0.0, 0.0, 0.0, 1.0 });
        }
    }
    swapchain_glyph_ns += io.nanoTimestamp() - swapchain_glyph_start_ns;
    const swapchain_submit_start_ns = io.nanoTimestamp();
    if (g_widget_blur_frame) {
        c.sg_end_pass();
        g_widget_blur.filter();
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
            for (g_overlay_surfaces[0..g_overlay_surface_count]) |overlay| {
                if (overlay.owner_index != overlay_keyboard_owner) continue;
                surface = overlay;
                break;
            }
        }
        const u = &g_post_chain.uniforms;
        const previous_rect = u.current_cursor;
        const previous_visible = u.cursor_visible;
        notePostShaderUiCaret(surface, height, shader_now_ns);
        if (app.config.cursor.trail.color == null) u.cursor_trail_color = u.cursor_color;
        if (g_post_chain.backgroundActive() and
            (!std.meta.eql(previous_rect, u.current_cursor) or previous_visible != u.cursor_visible))
        {
            app.requestRedraw();
        }
    }
    if (shader_scene != null) g_post_chain.run();
    if (cmd_ipc.hasPendingScreenshot(app)) {
        const frame_width: usize = @intFromFloat(width);
        const frame_height: usize = @intFromFloat(height);
        const pixels = app.allocator.alloc(u8, frame_width * frame_height * 4) catch null;
        if (pixels) |rgba| {
            defer app.allocator.free(rgba);
            const captured = c.hollow_capture_frame(rgba.ptr, @intCast(frame_width), @intCast(frame_height));
            // Premultiplied pixels over black: export opaque, as PNG alpha is straight.
            if (captured and g_transparent_surface) {
                var i: usize = 3;
                while (i < rgba.len) : (i += 4) rgba[i] = 255;
            }
            cmd_ipc.finishScreenshot(app, if (captured) rgba else null, frame_width, frame_height);
        } else cmd_ipc.finishScreenshot(app, null, 0, 0);
    }
    c.sg_commit();
    if (shader_notice.slice().len != 0) {
        if (app.lua) |*runtime| runtime.notifyError(shader_notice.slice());
    }
    profile_rendered = true;
    const after_commit_ns = io.nanoTimestamp();
    if (profile_start != null) profile_active_wall = profile_before_idle_ns + after_commit_ns - busy_start_ns;
    const swapchain_submit_ns = after_commit_ns - swapchain_submit_start_ns;
    const frame_cap_fps = if (use_idle_frame_cap)
        app.config.idle_max_fps
    else
        app.config.max_fps;
    app.previous_frame_slow = after_commit_ns - busy_start_ns > frameDeadlineNs(app);
    frame_busy_recorded = true;
    sleepForFrameCap(app, frame_wake_generation, frame_start_ns, after_commit_ns, frame_cap_fps);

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

    g_renderer_ready = true;

    if (!g_gui_ready_fired) {
        g_gui_ready_fired = true;
        app.fireGuiReady();
    }

    const window_title = app.windowTitleCString();
    updateWindowTitle(std.mem.span(@as([*:0]const u8, &window_title)));
}

fn defaultClearColor(app: *const App) [3]u8 {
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
    if (runtime) |*rt| {
        if (if (pane) |p| p.asTerminal() else null) |term| {
            cols = rt.renderStateCols(term.render_state) orelse 0;
            rows = rt.renderStateRows(term.render_state) orelse 0;
            if (rt.terminalScrollbar(term.terminal)) |scrollbar| {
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
    const text5 = std.fmt.bufPrint(&lines[5], "frame #{d}", .{g_frame_index}) catch "frame #?";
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
    if (!g_native_debug.begin(width, height)) return;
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
    if (!g_native_debug.end()) return;
    const panel = g_native_debug.bounds(1);
    const panel_w = panel.width;
    const panel_h = panel.height;
    const panel_x = panel.x;
    const panel_y = panel.y;

    drawBorderRect(panel_x, panel_y, panel_w, panel_h, 20, 22, 29, 230);
    drawBorderRect(panel_x, panel_y, panel_w, 1.0, 122, 162, 247, 255);

    for (overlay_lines, 0..) |line, i| {
        const bounds = g_native_debug.bounds(@intCast(i + 2));
        renderer.drawLabelFace(bounds.x, bounds.y, line, 220, 225, 238, if (i < 2) 1 else 0);
        c.sgl_load_default_pipeline();
    }
}

fn rectsOverlap(a: PaneBounds, b: PaneBounds) bool {
    const a_right = a.x + a.width;
    const a_bottom = a.y + a.height;
    const b_right = b.x + b.width;
    const b_bottom = b.y + b.height;
    return a.x < b_right and a_right > b.x and a.y < b_bottom and a_bottom > b.y;
}

fn boundsCoveredByFloat(leaves: []const LayoutLeaf, bounds: PaneBounds) bool {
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

fn applyWindowChrome(app: *App) bool {
    if (builtin.os.tag == .linux) {
        c.hollow_linux_set_window_decorated(app.config.window_titlebar_show);
        return true;
    }
    if (builtin.os.tag != .windows) return false;

    const hwnd_raw = c.sapp_win32_get_hwnd() orelse return false;
    return applyWin32WindowChrome(@ptrCast(@constCast(hwnd_raw)), app);
}

fn beforeShowCb(hwnd_raw: ?*const anyopaque, user_data: ?*anyopaque) callconv(.c) void {
    if (builtin.os.tag != .windows) return;
    const app = appFromUserData(user_data) orelse return;
    const hwnd: win32.HWND = @ptrCast(@constCast(hwnd_raw orelse return));
    g_window_chrome_applied = applyWin32WindowChrome(hwnd, app);
}

fn applyWin32WindowChrome(hwnd: win32.HWND, app: *App) bool {
    applyWindowBackdrop(hwnd, app);
    if (g_subclassed_hwnd == null) {
        taskbar_badge.init();
        const new_proc: win32.WNDPROC = &windowProc;
        const new_proc_raw: WinLongPtr = @bitCast(@intFromPtr(new_proc));
        const prev_proc_raw = win32.SetWindowLongPtrW(hwnd, win32.GWLP_WNDPROC, new_proc_raw);
        if (prev_proc_raw == 0) return false;
        g_prev_wnd_proc = prev_proc_raw;
        g_subclassed_hwnd = hwnd;
    }
    if (app.config.window_titlebar_show) return true;
    g_custom_chrome = true;
    // Keep WS_CAPTION + WS_MAXIMIZEBOX so Windows 11 Snap Layouts (HTMAXBUTTON),
    // native Aero Snap, and the system menu stay active while WM_NCCALCSIZE removes
    // the non-client title bar.
    var style = win32.GetWindowLongPtrW(hwnd, win32.GWL_STYLE);
    style |= @as(WinLongPtr, @intCast(win32.WS_CAPTION | win32.WS_SYSMENU | win32.WS_THICKFRAME | win32.WS_MINIMIZEBOX | win32.WS_MAXIMIZEBOX));
    _ = win32.SetWindowLongPtrW(hwnd, win32.GWL_STYLE, style);
    _ = win32.SetWindowPos(
        hwnd,
        null,
        0,
        0,
        0,
        0,
        win32.SWP_NOSIZE | win32.SWP_NOMOVE | win32.SWP_NOZORDER | win32.SWP_NOACTIVATE | win32.SWP_FRAMECHANGED,
    );
    extendDwmFrame(hwnd);
    return true;
}

fn applyNativeWindowColors(hwnd: win32.HWND, app: *App) void {
    if (builtin.os.tag != .windows) return;

    const dark_mode: i32 = 1;
    _ = win32.DwmSetWindowAttribute(
        hwnd,
        win32.DWMWA_USE_IMMERSIVE_DARK_MODE,
        @ptrCast(&dark_mode),
        @sizeOf(i32),
    );

    const caption_color = nativeCaptionColor(app.config.top_bar_bg, g_backdrop_active);
    _ = win32.DwmSetWindowAttribute(
        hwnd,
        win32.DWMWA_CAPTION_COLOR,
        @ptrCast(&caption_color),
        @sizeOf(u32),
    );

    const text_color: u32 = 0x00FFFFFF;
    _ = win32.DwmSetWindowAttribute(
        hwnd,
        win32.DWMWA_TEXT_COLOR,
        @ptrCast(&text_color),
        @sizeOf(u32),
    );
}

fn nativeCaptionColor(color: ghostty.ColorRgb, backdrop_active: bool) u32 {
    // A forced caption colour overrides the material even under custom chrome
    // when DWM extends the frame across the client area.
    if (backdrop_active) return 0xFFFFFFFF; // DWMWA_COLOR_DEFAULT
    return @as(u32, color.r) | (@as(u32, color.g) << 8) | (@as(u32, color.b) << 16);
}

test "native caption releases its solid tint for system backdrops and restores the theme" {
    const theme = ghostty.ColorRgb{ .r = 0x24, .g = 0x20, .b = 0x38 };
    try std.testing.expectEqual(@as(u32, 0x00382024), nativeCaptionColor(theme, false));
    try std.testing.expectEqual(@as(u32, 0xFFFFFFFF), nativeCaptionColor(theme, true));
    try std.testing.expectEqual(@as(u32, 0x00382024), nativeCaptionColor(theme, false));
}

fn applyWindowBackdrop(hwnd: win32.HWND, app: *App) void {
    if (builtin.os.tag != .windows) return;

    const requested = app.config.background.backdrop;
    if (g_requested_backdrop == requested) {
        applyNativeWindowColors(hwnd, app);
        return;
    }
    g_requested_backdrop = requested;
    const was_active = g_backdrop_active;
    const backdrop: u32 = @backingInt(requested);
    // Older Windows versions reject this attribute. Keep the existing
    // transparency path and do not retry a rejected request every frame.
    const result = win32.DwmSetWindowAttribute(hwnd, win32.DWMWA_SYSTEMBACKDROP_TYPE, &backdrop, @sizeOf(u32));
    g_backdrop_active = result >= 0 and requested != .none;
    if (result < 0 and requested != .none) {
        std.log.warn("Windows backdrop {s} unavailable (HRESULT 0x{x}); keeping existing transparency", .{ @tagName(requested), @as(u32, @bitCast(result)) });
    }
    // Update this on live material changes as well as during window creation.
    applyNativeWindowColors(hwnd, app);
    if (g_backdrop_active or was_active) extendDwmFrame(hwnd);
}

fn extendDwmFrame(hwnd: win32.HWND) void {
    if (builtin.os.tag != .windows) return;

    // Extend the material across the client area, not only the resize border.
    const margin: i32 = if (g_backdrop_active) -1 else 1;
    const margins = win32.MARGINS{
        .cxLeftWidth = margin,
        .cxRightWidth = margin,
        .cyTopHeight = margin,
        .cyBottomHeight = margin,
    };
    _ = win32.DwmExtendFrameIntoClientArea(hwnd, &margins);

    const default_border: u32 = win32.DWMWA_COLOR_DEFAULT;
    _ = win32.DwmSetWindowAttribute(
        hwnd,
        win32.DWMWA_BORDER_COLOR,
        @ptrCast(&default_border),
        @sizeOf(u32),
    );
}

fn borderHitTest(local_x: i32, local_y: i32, width: i32, height: i32) usize {
    if (builtin.os.tag != .windows) return win32.HTCLIENT;

    const border = windowFrameBorder();
    const border_x = border.x;
    const border_y = border.y;
    const on_left = local_x >= 0 and local_x < border_x;
    const on_right = local_x < width and local_x >= width - border_x;
    const on_top = local_y >= 0 and local_y < border_y;
    const on_bottom = local_y < height and local_y >= height - border_y;

    if (on_top and on_left) return win32.HTTOPLEFT;
    if (on_top and on_right) return win32.HTTOPRIGHT;
    if (on_bottom and on_left) return win32.HTBOTTOMLEFT;
    if (on_bottom and on_right) return win32.HTBOTTOMRIGHT;
    if (on_top) return win32.HTTOP;
    if (on_bottom) return win32.HTBOTTOM;
    if (on_left) return win32.HTLEFT;
    if (on_right) return win32.HTRIGHT;
    return win32.HTCLIENT;
}

fn windowFrameBorder() struct { x: i32, y: i32 } {
    if (builtin.os.tag != .windows) return .{ .x = 0, .y = 0 };

    return .{
        .x = @max(1, win32.GetSystemMetrics(win32.SM_CXSIZEFRAME) + win32.GetSystemMetrics(win32.SM_CXPADDEDBORDER)),
        .y = @max(1, win32.GetSystemMetrics(win32.SM_CYSIZEFRAME) + win32.GetSystemMetrics(win32.SM_CXPADDEDBORDER)),
    };
}

fn getXLParam(lparam: isize) i32 {
    const bits: usize = @bitCast(lparam);
    const value: u16 = @truncate(bits & 0xFFFF);
    return @as(i32, @as(i16, @bitCast(value)));
}

fn getYLParam(lparam: isize) i32 {
    const bits: usize = @bitCast(lparam);
    const value: u16 = @truncate((bits >> 16) & 0xFFFF);
    return @as(i32, @as(i16, @bitCast(value)));
}

const ChromeRect = struct {
    left: i32,
    top: i32,
    right: i32,
    bottom: i32,
};

fn clampMaximizedClientRect(rect: ChromeRect, work: ChromeRect) ChromeRect {
    if (work.right <= work.left or work.bottom <= work.top) return rect;
    const clamped: ChromeRect = .{
        .left = @max(rect.left, work.left),
        .top = @max(rect.top, work.top),
        .right = @min(rect.right, work.right),
        .bottom = @min(rect.bottom, work.bottom),
    };
    // A legitimate clamp only trims the hidden frame overhang. An empty or
    // sliver intersection means the work area belongs to another monitor
    // (e.g. chosen from the previous window bounds during restore);
    // keep the proposed rect instead of collapsing the client area.
    const rect_w: i64 = @intCast(@as(i64, rect.right) - rect.left);
    const rect_h: i64 = @intCast(@as(i64, rect.bottom) - rect.top);
    const clamped_w: i64 = @as(i64, clamped.right) - clamped.left;
    const clamped_h: i64 = @as(i64, clamped.bottom) - clamped.top;
    if (clamped_w <= 0 or clamped_h <= 0) return rect;
    if (rect_w > 0 and clamped_w * 2 < rect_w) return rect;
    if (rect_h > 0 and clamped_h * 2 < rect_h) return rect;
    return clamped;
}

fn resolveCustomChromeHit(
    bar_hit: BarHit,
    border_hit: usize,
    zoomed: bool,
    overlay_open: bool,
    dragging: bool,
) usize {
    const ht_client: usize = 1;
    const ht_caption: usize = 2;
    const ht_max_button: usize = 9;
    if (!overlay_open and !dragging) {
        if (bar_hit.window_action == .maximize) return ht_max_button;
        if (bar_hit.node_id != null or bar_hit.tab_index != null) return ht_client;
    }
    if (!zoomed and border_hit != ht_client) return border_hit;
    if (!overlay_open and !dragging and bar_hit.inBar()) return ht_caption;
    return ht_client;
}

test "custom chrome hit test exposes HTMAXBUTTON, HTCAPTION, and border precedence" {
    const ht_client: usize = 1;
    const ht_caption: usize = 2;
    const ht_max_button: usize = 9;
    const ht_top: usize = 12;
    const ht_top_right: usize = 14;

    const max_hit: BarHit = .{ .surface = .top, .node_id = "window-maximize-button", .window_action = .maximize };
    const close_hit: BarHit = .{ .surface = .top, .node_id = "window-close-button" };
    const empty_bar_hit: BarHit = .{ .surface = .top };
    const body_hit: BarHit = .{};

    // Maximize button reports HTMAXBUTTON even along the top resize edge or when maximized.
    try std.testing.expectEqual(ht_max_button, resolveCustomChromeHit(max_hit, ht_top, false, false, false));
    try std.testing.expectEqual(ht_max_button, resolveCustomChromeHit(max_hit, ht_top_right, true, false, false));
    // Other buttons take precedence over top resize border as HTCLIENT.
    try std.testing.expectEqual(ht_client, resolveCustomChromeHit(close_hit, ht_top_right, false, false, false));
    // Empty top-bar edge stays resizable while restored, and becomes HTCAPTION inside or when maximized.
    try std.testing.expectEqual(ht_top, resolveCustomChromeHit(empty_bar_hit, ht_top, false, false, false));
    try std.testing.expectEqual(ht_caption, resolveCustomChromeHit(empty_bar_hit, ht_client, false, false, false));
    try std.testing.expectEqual(ht_caption, resolveCustomChromeHit(empty_bar_hit, ht_top, true, false, false));
    // Overlays and drags keep hit-testing in client space (except outer resize edges while restored).
    try std.testing.expectEqual(ht_client, resolveCustomChromeHit(max_hit, ht_client, false, true, false));
    try std.testing.expectEqual(ht_client, resolveCustomChromeHit(empty_bar_hit, ht_client, false, true, false));
    try std.testing.expectEqual(ht_client, resolveCustomChromeHit(body_hit, ht_client, false, false, false));
}

test "clampMaximizedClientRect trims hidden Windows frame overhang to monitor work area" {
    const raw: ChromeRect = .{ .left = 1908, .top = -12, .right = 3852, .bottom = 1052 };
    const work: ChromeRect = .{ .left = 1920, .top = 0, .right = 3840, .bottom = 1040 };
    try std.testing.expectEqual(work, clampMaximizedClientRect(raw, work));
}

test "clampMaximizedClientRect keeps proposed rect when work area is another monitor's sliver" {
    // Restore-from-minimized regression: the proposed maximized rect is on
    // the primary monitor, but the work area came from the left neighbor.
    // Intersecting them produced an 8px-wide client area that left the
    // window blank until the next manual resize.
    const raw: ChromeRect = .{ .left = -8, .top = -8, .right = 1928, .bottom = 1160 };
    const wrong_work: ChromeRect = .{ .left = -1920, .top = 0, .right = 0, .bottom = 1140 };
    try std.testing.expectEqual(raw, clampMaximizedClientRect(raw, wrong_work));
}

test "clampMaximizedClientRect keeps proposed rect for an empty intersection" {
    const raw: ChromeRect = .{ .left = -8, .top = -8, .right = 1928, .bottom = 1160 };
    const disjoint: ChromeRect = .{ .left = 5000, .top = 0, .right = 6920, .bottom = 1152 };
    try std.testing.expectEqual(raw, clampMaximizedClientRect(raw, disjoint));
}

fn adjustMaximizedNcCalcSize(rect: *win32.RECT, hwnd: win32.HWND) void {
    if (builtin.os.tag != .windows) return;

    // WM_NCCALCSIZE supplies the bounds Windows is about to apply.
    // MonitorFromWindow uses the pre-minimize bounds for a minimized window,
    // which can select a different monitor from the proposed restore bounds.
    const monitor = win32.MonitorFromRect(rect, win32.MONITOR_DEFAULTTONEAREST) orelse
        win32.MonitorFromWindow(hwnd, win32.MONITOR_DEFAULTTONEAREST) orelse return;
    var mi = std.mem.zeroes(win32.MONITORINFO);
    mi.cbSize = @sizeOf(win32.MONITORINFO);
    if (win32.GetMonitorInfoW(monitor, &mi) == 0) return;

    const clamped = clampMaximizedClientRect(
        .{ .left = rect.left, .top = rect.top, .right = rect.right, .bottom = rect.bottom },
        .{ .left = mi.rcWork.left, .top = mi.rcWork.top, .right = mi.rcWork.right, .bottom = mi.rcWork.bottom },
    );
    var win_rect: win32.RECT = undefined;
    const has_win_rect = win32.GetWindowRect(hwnd, &win_rect) != 0;
    std.log.info("nccalcsize-zoomed rect=({d},{d})-({d},{d}) work=({d},{d})-({d},{d}) clamped=({d},{d})-({d},{d}) iconic={} winrect={}({d},{d})-({d},{d})", .{
        rect.left,
        rect.top,
        rect.right,
        rect.bottom,
        mi.rcWork.left,
        mi.rcWork.top,
        mi.rcWork.right,
        mi.rcWork.bottom,
        clamped.left,
        clamped.top,
        clamped.right,
        clamped.bottom,
        win32.IsIconic(hwnd) != 0,
        has_win_rect,
        if (has_win_rect) win_rect.left else 0,
        if (has_win_rect) win_rect.top else 0,
        if (has_win_rect) win_rect.right else 0,
        if (has_win_rect) win_rect.bottom else 0,
    });
    rect.left = clamped.left;
    rect.top = clamped.top;
    rect.right = clamped.right;
    rect.bottom = clamped.bottom;
}

fn clearNcMaximizeHover(app: *App) void {
    const had_hover = g_nc_hover_max;
    const had_press = g_nc_max_pressed;
    g_nc_hover_max = false;
    g_nc_max_pressed = false;
    if (had_press and g_button_press.target != null) {
        g_button_press.target = null;
        app.requestRedraw();
    }
    if (had_hover) {
        app.emitLuaBuiltInEvent("topbar:leave", .none);
    }
}

const taskbar_badge = @import("taskbar_badge_windows.zig");

fn windowProc(hWnd: win32.HWND, Msg: u32, wParam: usize, lParam: isize) callconv(.winapi) win32.LRESULT {
    taskbar_badge.handleMessage(Msg);
    if (Msg == 0x0215) {
        clearMenuGestures(); // WM_CAPTURECHANGED
        g_nc_max_pressed = false;
    }
    if (Msg == win32.WM_SIZE and (wParam == win32.SIZE_RESTORED or wParam == win32.SIZE_MAXIMIZED)) {
        if (g_gui_ready_fired) {
            if (appFromUserData(c.sapp_userdata())) |app| {
                app.setWindowMaximized(wParam == win32.SIZE_MAXIMIZED);
            }
        }
    }
    // With the native title bar, observe messages without changing the chrome.
    if (!g_custom_chrome and g_prev_wnd_proc != 0) {
        const prev: win32.WNDPROC = @ptrFromInt(@as(usize, @intCast(g_prev_wnd_proc)));
        return win32.CallWindowProcW(prev, hWnd, Msg, wParam, lParam);
    }
    switch (Msg) {
        win32.WM_NCCALCSIZE => {
            if (wParam != 0) {
                if (win32.IsZoomed(hWnd) != 0) {
                    const params: *win32.NCCALCSIZE_PARAMS = @ptrFromInt(@as(usize, @intCast(lParam)));
                    adjustMaximizedNcCalcSize(&params.rgrc[0], hWnd);
                }
                return 0;
            }
        },
        win32.WM_NCACTIVATE => {
            if (win32.IsIconic(hWnd) == 0) {
                // lParam = -1 updates activation state without DefWindowProc painting
                // a classic title bar over the custom chrome.
                return win32.DefWindowProcW(hWnd, Msg, wParam, -1);
            }
        },
        win32.WM_DWMCOMPOSITIONCHANGED => {
            extendDwmFrame(hWnd);
        },
        win32.WM_NCHITTEST => {
            const screen_x = getXLParam(lParam);
            const screen_y = getYLParam(lParam);
            const zoomed = win32.IsZoomed(hWnd) != 0;
            var bar_hit: BarHit = .{};
            var custom_top_bar = false;
            if (g_gui_ready_fired) {
                if (appFromUserData(c.sapp_userdata())) |app| {
                    var point = win32.POINT{ .x = screen_x, .y = screen_y };
                    if (!app.config.window_titlebar_show and win32.ScreenToClient(hWnd, &point) != 0) {
                        custom_top_bar = true;
                        bar_hit = topBarHitTest(app, @floatFromInt(point.x), @floatFromInt(point.y), c.sapp_widthf());
                    }
                }
            }
            var border_hit: usize = win32.HTCLIENT;
            if (!zoomed) {
                var rect: win32.RECT = undefined;
                if (win32.GetWindowRect(hWnd, &rect) != 0) {
                    const local_x = screen_x - rect.left;
                    const local_y = screen_y - rect.top;
                    const width = rect.right - rect.left;
                    const height = rect.bottom - rect.top;
                    border_hit = borderHitTest(local_x, local_y, width, height);
                }
            }
            const resolved = resolveCustomChromeHit(
                bar_hit,
                border_hit,
                zoomed,
                g_overlay_surface_count > 0 or !custom_top_bar,
                g_drag_node != null or g_layout_drag != null,
            );
            if (resolved != win32.HTCLIENT) return @as(win32.LRESULT, @intCast(resolved));
            if (custom_top_bar and (bar_hit.node_id != null or bar_hit.tab_index != null)) {
                return @as(win32.LRESULT, @intCast(win32.HTCLIENT));
            }
        },
        win32.WM_NCMOUSEMOVE => {
            if (g_gui_ready_fired) {
                if (appFromUserData(c.sapp_userdata())) |app| {
                    if (wParam == win32.HTMAXBUTTON) {
                        var point = win32.POINT{ .x = getXLParam(lParam), .y = getYLParam(lParam) };
                        if (win32.ScreenToClient(hWnd, &point) != 0) {
                            g_mouse_over_window = true;
                            g_mouse_x = @floatFromInt(point.x);
                            g_mouse_y = @floatFromInt(point.y);
                            if (!g_nc_tracking) {
                                var tme = win32.TRACKMOUSEEVENT{
                                    .cbSize = @sizeOf(win32.TRACKMOUSEEVENT),
                                    .dwFlags = win32.TME_NONCLIENT | win32.TME_LEAVE,
                                    .hwndTrack = hWnd,
                                    .dwHoverTime = 0,
                                };
                                _ = win32.TrackMouseEvent(&tme);
                                g_nc_tracking = true;
                            }
                            g_nc_hover_max = true;
                            _ = updateBarHover(app, g_mouse_x, g_mouse_y, c.sapp_widthf(), 0);
                        }
                    } else {
                        clearNcMaximizeHover(app);
                    }
                }
            }
        },
        win32.WM_NCMOUSELEAVE => {
            g_nc_tracking = false;
            if (g_gui_ready_fired) {
                if (appFromUserData(c.sapp_userdata())) |app| {
                    clearNcMaximizeHover(app);
                }
            }
        },
        win32.WM_MOUSEMOVE, win32.WM_LBUTTONUP => {
            if (g_nc_hover_max or g_nc_max_pressed) {
                g_nc_hover_max = false;
                g_nc_max_pressed = false;
            }
        },
        win32.WM_NCLBUTTONDOWN => {
            if (wParam == win32.HTMAXBUTTON) {
                // Consume instead of passing to DefWindowProcW so Windows does not paint
                // a legacy classic maximize button over the D3D11 top bar.
                g_nc_max_pressed = true;
                if (g_gui_ready_fired) {
                    if (appFromUserData(c.sapp_userdata())) |app| {
                        var point = win32.POINT{ .x = getXLParam(lParam), .y = getYLParam(lParam) };
                        if (win32.ScreenToClient(hWnd, &point) != 0) {
                            g_mouse_x = @floatFromInt(point.x);
                            g_mouse_y = @floatFromInt(point.y);
                            const hit = topBarHitTest(app, g_mouse_x, g_mouse_y, c.sapp_widthf());
                            if (hit.node_id) |id| {
                                beginButtonPress(app, .{ .bar = .{ .surface = .top, .tab_id = null } }, id);
                            }
                        }
                    }
                }
                return 0;
            }
        },
        win32.WM_NCLBUTTONUP => {
            if (wParam == win32.HTMAXBUTTON) {
                const was_pressed = g_nc_max_pressed;
                g_nc_max_pressed = false;
                if (g_gui_ready_fired) {
                    if (appFromUserData(c.sapp_userdata())) |app| {
                        if (g_button_press.target != null) {
                            g_button_press.held = false;
                            _ = g_button_press.expire(io.nanoTimestamp());
                            app.requestRedraw();
                        }
                        if (was_pressed) {
                            var point = win32.POINT{ .x = getXLParam(lParam), .y = getYLParam(lParam) };
                            if (win32.ScreenToClient(hWnd, &point) != 0) {
                                const hit = topBarHitTest(app, @floatFromInt(point.x), @floatFromInt(point.y), c.sapp_widthf());
                                if (hit.window_action == .maximize) {
                                    if (hit.node_id) |id| {
                                        app.emitLuaBuiltInEvent("topbar:click", .{ .topbar_node = .{
                                            .id = id,
                                            .bounds = hit.bounds,
                                        } });
                                    } else {
                                        app.pending_window_toggle_maximize = true;
                                    }
                                }
                            }
                        }
                    }
                }
                return 0;
            }
        },
        win32.WM_NCLBUTTONDBLCLK => {
            if (wParam == win32.HTMAXBUTTON) return 0;
        },
        else => {},
    }

    if (g_prev_wnd_proc != 0) {
        const prev: win32.WNDPROC = @ptrFromInt(@as(usize, @intCast(g_prev_wnd_proc)));
        return win32.CallWindowProcW(prev, hWnd, Msg, wParam, lParam);
    }
    return win32.DefWindowProcW(hWnd, Msg, wParam, lParam);
}

fn beginWindowDrag() void {
    if (builtin.os.tag == .linux) {
        c.hollow_linux_begin_window_drag();
        return;
    }
    if (builtin.os.tag != .windows) return;
    const hwnd_raw = c.sapp_win32_get_hwnd() orelse return;
    const hwnd: win32.HWND = @ptrCast(@constCast(hwnd_raw));
    _ = win32.ReleaseCapture();
    _ = win32.SendMessageW(hwnd, win32.WM_NCLBUTTONDOWN, win32.HTCAPTION, 0);
}

fn linuxResizeDirection(x: f32, y: f32) ?c_int {
    if (builtin.os.tag != .linux) return null;
    const edge: f32 = 8.0;
    const width = c.sapp_widthf();
    const height = c.sapp_heightf();
    const left = x < edge;
    const right = x >= width - edge;
    const top = y < edge;
    const bottom = y >= height - edge;

    if (top and left) return 0;
    if (top and right) return 2;
    if (bottom and right) return 4;
    if (bottom and left) return 6;
    if (top) return 1;
    if (right) return 3;
    if (bottom) return 5;
    if (left) return 7;
    return null;
}

/// A click callback may open a modal before release. Retire the Lua gesture
/// before modal/inspector routing; terminal-origin gestures remain untouched.
fn takeLuaPaneRelease(event: c.sapp_event) bool {
    const button = g_lua_pane_button orelse return false;
    // A release outside the window may never arrive; a new press or a move
    // without the held button means the gesture already ended.
    const held_mask: u32 = switch (button) {
        .left => c.SAPP_MODIFIER_LMB,
        .right => c.SAPP_MODIFIER_RMB,
        .middle => c.SAPP_MODIFIER_MMB,
        else => 0,
    };
    const released = held_mask != 0 and event.modifiers & held_mask == 0;
    const same_button = switch (button) {
        .left => event.mouse_button == c.SAPP_MOUSEBUTTON_LEFT,
        .right => event.mouse_button == c.SAPP_MOUSEBUTTON_RIGHT,
        .middle => event.mouse_button == c.SAPP_MOUSEBUTTON_MIDDLE,
        else => false,
    };
    // Only X11 reports per-event button state on moves; Win32/macOS sample the
    // live state, which can race a queued release (Windows uses capture instead).
    const stale = (event.type == c.SAPP_EVENTTYPE_MOUSE_DOWN and (same_button or released)) or
        (builtin.os.tag == .linux and event.type == c.SAPP_EVENTTYPE_MOUSE_MOVE and released);
    if (event.type == c.SAPP_EVENTTYPE_UNFOCUSED or stale) {
        endLuaPaneGesture();
        return false;
    }
    if (event.type != c.SAPP_EVENTTYPE_MOUSE_UP or !same_button) return false;
    endLuaPaneGesture();
    return true;
}

/// Capture like divider/scrollbar drags so the release is delivered even
/// when it happens outside the window.
fn beginLuaPaneGesture(button: ghostty.MouseButton) void {
    g_lua_pane_button = button;
    if (builtin.os.tag == .windows) {
        if (c.sapp_win32_get_hwnd()) |raw| _ = win32.SetCapture(@ptrCast(@constCast(raw)));
    }
}

fn endLuaPaneGesture() void {
    g_lua_pane_button = null;
    g_mouse_button_down = null;
    if (builtin.os.tag == .windows) _ = win32.ReleaseCapture();
}

test "Lua gesture release retires before modal routing without stealing terminal releases" {
    const old_lua = g_lua_pane_button;
    const old_button = g_mouse_button_down;
    defer {
        g_lua_pane_button = old_lua;
        g_mouse_button_down = old_button;
    }
    var event = std.mem.zeroes(c.sapp_event);
    event.type = c.SAPP_EVENTTYPE_MOUSE_UP;
    event.mouse_button = c.SAPP_MOUSEBUTTON_LEFT;
    g_mouse_button_down = .left;
    g_lua_pane_button = null;
    try std.testing.expect(!takeLuaPaneRelease(event));
    try std.testing.expect(g_mouse_button_down == .left);
    g_lua_pane_button = .left;
    event.mouse_button = c.SAPP_MOUSEBUTTON_RIGHT;
    try std.testing.expect(!takeLuaPaneRelease(event));
    event.mouse_button = c.SAPP_MOUSEBUTTON_LEFT;
    try std.testing.expect(takeLuaPaneRelease(event));
    try std.testing.expect(g_lua_pane_button == null and g_mouse_button_down == null);
    g_lua_pane_button = .left;
    event.type = c.SAPP_EVENTTYPE_UNFOCUSED;
    try std.testing.expect(!takeLuaPaneRelease(event));
    try std.testing.expect(g_lua_pane_button == null);

    // A release lost outside the window must not stick the gesture.
    g_lua_pane_button = .left;
    event.type = c.SAPP_EVENTTYPE_MOUSE_MOVE;
    event.modifiers = c.SAPP_MODIFIER_LMB;
    try std.testing.expect(!takeLuaPaneRelease(event));
    try std.testing.expect(g_lua_pane_button == .left);
    event.modifiers = 0;
    try std.testing.expect(!takeLuaPaneRelease(event));
    try std.testing.expect((g_lua_pane_button == null) == (builtin.os.tag == .linux));
    g_lua_pane_button = .left;
    event.type = c.SAPP_EVENTTYPE_MOUSE_DOWN;
    event.mouse_button = c.SAPP_MOUSEBUTTON_LEFT;
    event.modifiers = c.SAPP_MODIFIER_LMB;
    try std.testing.expect(!takeLuaPaneRelease(event));
    try std.testing.expect(g_lua_pane_button == null);
    g_lua_pane_button = .left;
    event.mouse_button = c.SAPP_MOUSEBUTTON_RIGHT;
    event.modifiers = c.SAPP_MODIFIER_LMB | c.SAPP_MODIFIER_RMB;
    try std.testing.expect(!takeLuaPaneRelease(event));
    try std.testing.expect(g_lua_pane_button == .left);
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

fn flushPendingMouseMove(app: *App) void {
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
        .windows = if (app.config.win32_input) windowsKey(event, mods) else null,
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
const PendingKeyDown = struct {
    key: ghostty.Key,
    key_code: c.sapp_keycode,
    mods: u32,
    is_altgr: bool,
    repeat: bool,
    windows: ?input.WindowsKey = null,

    /// Plain, Shift or AltGr layout keys: their text depends on the keyboard
    /// layout, while key names are US physical positions.
    fn typesText(self: PendingKeyDown) bool {
        const can_have_paired_char = (self.mods & (ghostty.Mods.ctrl | ghostty.Mods.alt | ghostty.Mods.super)) == 0 or self.is_altgr;
        return can_have_paired_char and (text_helpers.isLayoutTextKey(self.key) or
            (self.windows != null and self.windows.?.layout_text));
    }
};

test "layout text keys wait for their CHAR unless a shortcut modifier is held" {
    const altgr = ghostty.Mods.ctrl | ghostty.Mods.alt;
    var key_down: PendingKeyDown = .{ .key = .q, .key_code = c.SAPP_KEYCODE_Q, .mods = 0, .is_altgr = false, .repeat = false };
    try std.testing.expect(key_down.typesText());
    key_down.mods = ghostty.Mods.shift;
    try std.testing.expect(key_down.typesText());
    key_down.mods = ghostty.Mods.ctrl;
    try std.testing.expect(!key_down.typesText());
    key_down.mods = altgr;
    try std.testing.expect(!key_down.typesText());
    key_down.is_altgr = true;
    try std.testing.expect(key_down.typesText());
    key_down = .{ .key = .enter, .key_code = c.SAPP_KEYCODE_ENTER, .mods = 0, .is_altgr = false, .repeat = false };
    try std.testing.expect(!key_down.typesText());
    try std.testing.expectEqual(ghostty.Key.intl_backslash, mapKey(c.SAPP_KEYCODE_WORLD_1));
    try std.testing.expectEqual(ghostty.Key.intl_backslash, mapKey(c.SAPP_KEYCODE_WORLD_2));
}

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
    if (k.key != .unidentified or k.windows != null) {
        var windows = k.windows;
        if (windows) |*native| native.layout_text = k.typesText();
        _ = app.enqueueKey(k.key, k.mods, if (k.repeat) .repeat else .press, k.is_altgr, windows);
    }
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
    const windows = if (app.config.win32_input) windowsKey(event, mods) else null;
    if (key != .unidentified or windows != null) _ = app.enqueueKey(key, mods, .release, is_altgr, windows);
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
        if ((pending.key == .unidentified and typed.len > 0 and dispatchOrphanText(app, typed)) or
            finishKeyDown(app, pending, typed, event.frame_count))
        {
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

const MenuGesture = struct {
    held: u32 = 0,
    cancelled: u32 = 0,
    /// Held buttons that were pressed inside an open menu; their release
    /// activates the row under the pointer.
    inside: u32 = 0,

    fn newPress(self: *MenuGesture, mask: u32) void {
        self.held &= ~mask;
        self.cancelled &= ~mask;
        self.inside &= ~mask;
    }

    fn takeRelease(self: *MenuGesture, mask: u32) bool {
        const owned = (self.held | self.cancelled) & mask != 0;
        self.newPress(mask);
        return owned;
    }

    /// Like `takeRelease`, but also reports whether the release should
    /// activate a menu row.
    fn takeActivation(self: *MenuGesture, mask: u32) struct { owned: bool, activate: bool } {
        const activate = self.held & self.inside & mask != 0;
        return .{ .owned = self.takeRelease(mask), .activate = activate };
    }

    fn cancel(self: *MenuGesture, mask: u32) void {
        self.cancelled |= self.held & mask;
        self.held &= ~mask;
        self.inside &= ~mask;
    }
};

var g_menu_gesture: MenuGesture = .{};
var g_app_right_pane: ?usize = null;

fn clearMenuGestures() void {
    g_menu_gesture.cancel(~@as(u32, 0));
    if (g_app_right_pane != null) g_menu_gesture.cancelled |= c.SAPP_MODIFIER_RMB;
    g_app_right_pane = null;
}

fn menuButtonMask(button: c.sapp_mousebutton) u32 {
    return switch (button) {
        c.SAPP_MOUSEBUTTON_LEFT => c.SAPP_MODIFIER_LMB,
        c.SAPP_MOUSEBUTTON_RIGHT => c.SAPP_MODIFIER_RMB,
        c.SAPP_MOUSEBUTTON_MIDDLE => c.SAPP_MODIFIER_MMB,
        else => 0,
    };
}

fn activateMenuRow(app: *App, x: f32, y: f32) void {
    const menus = menuSurfaces(app) orelse return;
    const surface = menus.at(x, y) orelse return;
    const hit = overlayHit(surface, .clickable, x, y) orelse return;
    app.emitLuaBuiltInEvent("overlay:click", .{ .overlay_node = .{ .id = hit.id, .index = hit.stack_index } });
}

fn finishMenuGesture(app: *App, event: c.sapp_event) bool {
    const mask = menuButtonMask(event.mouse_button);
    const release = g_menu_gesture.takeActivation(mask);
    if (release.activate) activateMenuRow(app, event.mouse_x, event.mouse_y);
    if (release.owned) return true;
    if (mask != c.SAPP_MODIFIER_RMB) return false;
    const id = g_app_right_pane orelse return false;
    g_app_right_pane = null;
    _ = app.enqueueMouse(.{ .button = .{
        .action = .release,
        .button = .right,
        .x = event.mouse_x,
        .y = event.mouse_y,
        .mods = ghosttyMods(event.modifiers),
        .pane_id = id,
    } });
    return true;
}

test "menu gesture consumes its own releases after close or capture loss, not unrelated gestures" {
    const left = c.SAPP_MODIFIER_LMB;
    const right = c.SAPP_MODIFIER_RMB;
    const middle = c.SAPP_MODIFIER_MMB;
    var gesture: MenuGesture = .{ .held = right };
    try std.testing.expect(!gesture.takeRelease(left));
    try std.testing.expect(gesture.held & right != 0);
    gesture.held |= left;
    try std.testing.expect(gesture.takeRelease(right));
    gesture.cancel(~@as(u32, 0));
    try std.testing.expect(gesture.held == 0);
    try std.testing.expect(!gesture.takeRelease(middle));
    try std.testing.expect(gesture.takeRelease(left));
    gesture.held |= right;
    gesture.cancel(right);
    gesture.newPress(right);
    try std.testing.expect(!gesture.takeRelease(right));

    // Presses inside the menu activate on release; the opening press and
    // presses cancelled by focus or capture loss do not.
    gesture = .{ .held = right };
    const opening = gesture.takeActivation(right);
    try std.testing.expect(opening.owned and !opening.activate);
    gesture = .{ .held = left | right, .inside = left | right };
    const inside = gesture.takeActivation(left);
    try std.testing.expect(inside.owned and inside.activate);
    gesture.cancel(right);
    const lost = gesture.takeActivation(right);
    try std.testing.expect(lost.owned and !lost.activate);
    try std.testing.expect(gesture.inside == 0);
}

const MenuSurfaces = struct {
    root: f64,
    child: ?f64,

    fn at(self: MenuSurfaces, x: f32, y: f32) ?*ClaySurface {
        for ([_]?f64{ self.child, self.root }) |id| {
            const surface = findMenuSurface(id orelse continue) orelse continue;
            if (overlayHit(surface, .scroll, x, y) != null) return surface;
        }
        return null;
    }
};

fn menuSurfaces(app: *App) ?MenuSurfaces {
    const runtime = if (app.lua) |*rt| rt else return null;
    const menus = runtime.menuSurfaces() orelse return null;
    return .{ .root = menus.root, .child = menus.child };
}

fn findMenuSurface(id: f64) ?*ClaySurface {
    for (g_overlay_surfaces[0..g_overlay_surface_count]) |surface| {
        if (surface.surface_id == id) return surface;
    }
    return null;
}

const RightClickRoute = enum { legacy, app, menu, ignore };

fn rightClickRoute(enabled: bool, hit: bool, tracking: bool, shifted: bool) RightClickRoute {
    if (!enabled) return .legacy;
    if (!hit) return .ignore;
    return if (tracking and !shifted) .app else .menu;
}

test "right click routes on tracking and shift, independent of terminal selection" {
    for ([_]bool{ false, true }) |tracking| {
        for ([_]bool{ false, true }) |shifted| {
            try std.testing.expect(rightClickRoute(false, true, tracking, shifted) == .legacy);
            try std.testing.expect(rightClickRoute(true, false, tracking, shifted) == .ignore);
            try std.testing.expectEqual(if (tracking and !shifted) RightClickRoute.app else .menu, rightClickRoute(true, true, tracking, shifted));
        }
    }
}

fn handleMouseButton(app: *App, event: c.sapp_event, action: ghostty.MouseAction) void {
    if (action == .press) app.keyboard_navigation = false;
    g_pane_controls_shift = ghosttyMods(event.modifiers) & ghostty.Mods.shift != 0;
    defer updatePaneControlHover(app);
    const button = switch (event.mouse_button) {
        c.SAPP_MOUSEBUTTON_LEFT => ghostty.MouseButton.left,
        c.SAPP_MOUSEBUTTON_RIGHT => ghostty.MouseButton.right,
        c.SAPP_MOUSEBUTTON_MIDDLE => ghostty.MouseButton.middle,
        else => null,
    };
    const releasing_overlay_scrollbar = action == .release and
        event.mouse_button == c.SAPP_MOUSEBUTTON_LEFT and
        g_overlay_scrollbar_drag_id_len > 0;

    if (quick_select.inputActive(app)) {
        if (action == .press) enqueueQuickSelectInput(app, .cancel);
        c.sapp_consume_event();
        return;
    }

    const mask = menuButtonMask(event.mouse_button);
    if (action == .press) {
        if (!g_block_all_mouse_until_up and (mask != c.SAPP_MODIFIER_LMB or !g_block_left_mouse_until_up)) {
            if (menuSurfaces(app)) |menus| route: {
                if (menus.at(event.mouse_x, event.mouse_y)) |surface| {
                    g_menu_gesture.held |= mask;
                    // Rows activate on release so press-drag-release works.
                    if (mask & (c.SAPP_MODIFIER_LMB | c.SAPP_MODIFIER_RMB) != 0) g_menu_gesture.inside |= mask;
                    if (mask == c.SAPP_MODIFIER_LMB and overlayHit(surface, .clickable, event.mouse_x, event.mouse_y) == null) {
                        app.emitLuaBuiltInEvent("overlay:menu_background", .{ .overlay_node = .{ .id = "", .index = surface.owner_index } });
                    }
                } else if (mask == c.SAPP_MODIFIER_RMB) {
                    // Dismiss without copying, then route the press normally so
                    // it can reopen the menu at the new spot.
                    app.emitLuaBuiltInEvent("overlay:invalidate_menu", .none);
                    break :route;
                } else {
                    g_menu_gesture.held |= mask;
                    app.emitLuaBuiltInEvent("overlay:outside", .none);
                }
                c.sapp_consume_event();
                return;
            }
        }
    }

    const previous_button = g_mouse_button_down;
    if (action == .press) {
        g_mouse_button_down = button;
    }

    if (builtin.os.tag == .linux and !app.config.window_titlebar_show and
        action == .press and event.mouse_button == c.SAPP_MOUSEBUTTON_LEFT)
    {
        if (linuxResizeDirection(event.mouse_x, event.mouse_y)) |direction| {
            g_linux_window_resize_active = c.hollow_linux_begin_window_resize(direction);
            if (g_linux_window_resize_active) return;
        }
    }

    if (g_block_all_mouse_until_up) {
        c.sapp_consume_event();
        if (action == .release and event.mouse_button == c.SAPP_MOUSEBUTTON_LEFT) {
            g_block_all_mouse_until_up = false;
            g_block_left_mouse_until_up = false;
            g_skip_mouse_release = null;
            g_skip_mouse_move_frames = 0;
            g_mouse_button_down = null;
        }
        return;
    }

    if (g_block_left_mouse_until_up and event.mouse_button == c.SAPP_MOUSEBUTTON_LEFT) {
        c.sapp_consume_event();
        if (action == .release) {
            g_block_left_mouse_until_up = false;
            g_skip_mouse_release = null;
            g_skip_mouse_move_frames = 0;
            g_mouse_button_down = null;
        }
        return;
    }

    if (action == .release and button != null and g_skip_mouse_release == button.?) {
        g_skip_mouse_release = null;
        if (event.mouse_button == c.SAPP_MOUSEBUTTON_LEFT) g_mouse_button_down = null;
        return;
    }

    // On left-button release always end any active drag.
    if (action == .release and event.mouse_button == c.SAPP_MOUSEBUTTON_LEFT) {
        if (g_linux_window_resize_active) {
            c.hollow_linux_end_window_resize();
            g_linux_window_resize_active = false;
            return;
        }
        if (g_scrollbar_drag_pane != null) {
            g_scrollbar_drag_pane = null;
            g_scrollbar_drag_metrics = null;
            g_scrollbar_drag_grab_y = 0.0;
        }
        cancelOverlayScrollbarDrag();
        if (g_selection_pointer_active) {
            g_selection_pointer_active = false;
            g_selection_pointer_pane = null;
            g_mouse_button_down = null;
            if (builtin.os.tag == .windows) _ = win32.ReleaseCapture();
            _ = app.enqueueMouse(.selection_end);
            // Restore hover at the release point even if the mouse stops here.
            if (g_mouse_over_window) g_pending_mouse_move = event;
            return;
        }
        if (g_drag_node) |node| {
            queueDividerRatio(app, node, event.mouse_x, event.mouse_y, true);
            // Reset all pane cache entries so they do force-full CLEAR renders
            // for the next few frames after the drag ends.  During the drag,
            // force_full_frames may have been decremented to 0 and
            // stable_after_resize may be true — leaving the first post-release
            // partial render to fire with a hash map built during the drag.
            // That map can contain stale entries if the terminal reflowed
            // content between the last drag frame and the release frame.
            // Resetting here guarantees every pane gets at least
            // force_full_frames CLEAR renders before any hash-skip logic runs.
            for (&g_pane_caches) |*slot| {
                if (slot.*) |*entry| {
                    entry.force_full_frames = 3;
                    entry.stable_after_resize = false;
                    entry.needs_clear = true;
                    entry.pty_burst_active = false;
                    @memset(&entry.row_map_keys, ROW_MAP_EMPTY);
                    @memset(&entry.row_map_vals, 0);
                }
            }
            g_frames_since_drag_release = 0;
            std.log.info("drag_release: reset all pane caches, g_frames_since_drag_release=0", .{});
        }
        g_drag_node = null;
        if (builtin.os.tag == .windows) _ = win32.ReleaseCapture();
        if (releasing_overlay_scrollbar) {
            g_mouse_button_down = null;
            c.sapp_consume_event();
            return;
        }
    }

    const bar_hit = updateBarHover(app, event.mouse_x, event.mouse_y, c.sapp_widthf(), event.modifiers);
    if (bar_hit.inBar()) {
        if (action == .press and mask == c.SAPP_MODIFIER_RMB) {
            if (bar_hit.surface == .top) {
                const tab_id = if (bar_hit.tab_index) |index| barTabId(app, index) else null;
                if (tab_id != null or bar_hit.node_id != null) {
                    app.emitLuaBuiltInEvent("topbar:context_menu", .{ .topbar_node = .{
                        .id = bar_hit.node_id orelse "",
                        .bounds = bar_hit.bounds,
                        .tab_id = tab_id,
                    } });
                }
            }
            if (app.config.terminal_menu or menuSurfaces(app) != null) {
                g_menu_gesture.held |= mask;
                g_mouse_button_down = previous_button;
                c.sapp_consume_event();
            }
            return;
        }
        if (action == .press and event.mouse_button == c.SAPP_MOUSEBUTTON_LEFT) {
            if (bar_hit.surface == .top and bar_hit.close_tab_index == null and !layoutDragBlocked(event.mouse_x, event.mouse_y) and ghosttyMods(event.modifiers) == 0) {
                if (bar_hit.tab_index) |index| if (barTabId(app, index)) |id| {
                    beginLayoutDrag(app, event, id, null);
                    if (g_layout_drag != null) return;
                };
            }
            if (bar_hit.tab_index) |index| {
                if (barTabId(app, index)) |id| {
                    beginButtonPress(app, .{ .bar = .{ .surface = bar_hit.surface.?, .tab_id = id } }, "");
                }
            } else if (bar_hit.node_id) |id| {
                beginButtonPress(app, .{ .bar = .{ .surface = bar_hit.surface.?, .tab_id = null } }, id);
            }
            const click_mods = ghosttyMods(event.modifiers);
            const click_shifted = (event.modifiers & c.SAPP_MODIFIER_SHIFT) != 0;
            if (bar_hit.node_id != null and bar_hit.tab_index == null) {
                if (bar_hit.surface == .top) {
                    app.emitLuaBuiltInEvent("topbar:click", .{ .topbar_node = .{ .id = bar_hit.node_id.?, .mods = click_mods, .shifted = click_shifted, .bounds = bar_hit.bounds } });
                    if (menuSurfaces(app) != null) {
                        g_menu_gesture.held |= mask;
                        g_mouse_button_down = null;
                    }
                } else if (bar_hit.surface == .bottom) {
                    app.emitLuaBuiltInEvent("bottombar:click", .{ .bottombar_node = .{ .id = bar_hit.node_id.?, .mods = click_mods, .shifted = click_shifted } });
                }
                return;
            }
            if (bar_hit.tab_index) |ti| {
                if (bar_hit.surface == .top and bar_hit.node_id != null and bar_hit.close_tab_index == null) {
                    app.emitLuaBuiltInEvent("topbar:click", .{ .topbar_node = .{ .id = bar_hit.node_id.?, .mods = click_mods, .shifted = click_shifted } });
                } else if (bar_hit.surface == .bottom and bar_hit.node_id != null) {
                    app.emitLuaBuiltInEvent("bottombar:click", .{ .bottombar_node = .{ .id = bar_hit.node_id.?, .mods = click_mods, .shifted = click_shifted } });
                } else if (bar_hit.close_tab_index != null and bar_hit.close_tab_index.? == ti) {
                    _ = app.enqueueMouse(.{ .user_close_tab_at = ti });
                } else {
                    _ = app.enqueueMouse(.{ .switch_tab = ti });
                }
                return;
            }
            if (!app.config.window_titlebar_show) {
                beginWindowDrag();
            }
        }
        return;
    }

    if (action == .press and event.mouse_button == c.SAPP_MOUSEBUTTON_LEFT) {
        if (hitTestOverlayBackdrop(event.mouse_x, event.mouse_y)) |surface| {
            // The release belongs to the backdrop even if the press closes it.
            g_block_left_mouse_until_up = true;
            g_mouse_button_down = null;
            if (surface.overlay_backdrop == .dismiss) {
                if (app.lua) |*runtime| {
                    if (runtime.generation == surface.runtime_generation) runtime.dismissOverlayBackdrop(surface.surface_id);
                }
            }
            c.sapp_consume_event();
            return;
        }
    }

    updateOverlayHover(app, event.mouse_x, event.mouse_y);

    if (action == .press and event.mouse_button == c.SAPP_MOUSEBUTTON_LEFT) {
        if (hitTestRoutableOverlayScrollbar(event.mouse_x, event.mouse_y)) |scrollbar| {
            const id = scrollbar.id;
            if (id.len > g_overlay_scrollbar_drag_id.len) return;
            g_overlay_scrollbar_drag_id_len = id.len;
            fastmem.copy(u8, g_overlay_scrollbar_drag_id[0..id.len], id);
            g_overlay_scrollbar_drag_stack_index = scrollbar.stack_index;
            const on_thumb = event.mouse_y >= scrollbar.thumb_y and event.mouse_y < scrollbar.thumb_y + scrollbar.thumb_height;
            g_overlay_scrollbar_drag_grab_y = if (on_thumb) event.mouse_y - scrollbar.thumb_y else scrollbar.thumb_height * 0.5;
            if (builtin.os.tag == .windows) {
                const hwnd_raw = c.sapp_win32_get_hwnd() orelse null;
                if (hwnd_raw) |raw| {
                    const hwnd: win32.HWND = @ptrCast(@constCast(raw));
                    _ = win32.SetCapture(hwnd);
                }
            }
            emitOverlayScrollbar(app, scrollbar, event.mouse_y, g_overlay_scrollbar_drag_grab_y);
            return;
        }
        if (hitTestOverlay(event.mouse_x, event.mouse_y)) |hit| {
            if (!hit.text_cursor) {
                for (g_overlay_surfaces[0..g_overlay_surface_count]) |surface| {
                    if (surface.owner_index != hit.stack_index) continue;
                    beginButtonPress(app, .{ .clay = surface.surface_id }, hit.id);
                    break;
                }
            }
            app.emitLuaBuiltInEvent("overlay:click", .{ .overlay_node = .{
                .id = hit.id,
                .index = hit.stack_index,
            } });
            return;
        }
    }

    // Route only after suppression, bars and overlay clicks. Queue the stable
    // notice ID; cancellation/dismissal belongs to the frame-thread lifecycle.
    if (action == .press and event.mouse_button == c.SAPP_MOUSEBUTTON_LEFT) {
        if (hitTestSessionNotice(app, event.mouse_x, event.mouse_y)) |id| {
            beginButtonPress(app, .{ .notice = id }, "");
            _ = app.enqueueMouse(.{ .session_notice_activate = id });
            g_block_left_mouse_until_up = true;
            g_mouse_button_down = null;
            c.sapp_consume_event();
            return;
        }
    }

    // The sidebar panel is opaque: presses on it never reach the terminal.
    if (action == .press and sidebarContains(event.mouse_x, event.mouse_y)) {
        if (mask == c.SAPP_MODIFIER_RMB and app.config.terminal_menu) {
            g_menu_gesture.held |= mask;
            g_mouse_button_down = previous_button;
        }
        if (event.mouse_button == c.SAPP_MOUSEBUTTON_LEFT) {
            if (hitTestSidebar(event.mouse_x, event.mouse_y)) |id| {
                beginButtonPress(app, .{ .clay = g_sidebar_clay.surface_id }, id);
                app.emitLuaBuiltInEvent("sidebar:click", .{ .sidebar_node = .{
                    .id = id,
                    .mods = ghosttyMods(event.modifiers),
                    .shifted = (event.modifiers & c.SAPP_MODIFIER_SHIFT) != 0,
                } });
            }
        }
        return;
    }

    if (action == .press and hitTestOverlayWheel(event.mouse_x, event.mouse_y) == null) {
        if (floatingPillAt(app, event.mouse_x, event.mouse_y)) |pill| {
            if (event.mouse_button == c.SAPP_MOUSEBUTTON_LEFT) {
                if (g_floating_pill_hover) |hover| {
                    if (hover.pane_id == pill.pane.id and layout_drag.contains(pill.closeBounds(@max(1, c.sapp_dpi_scale())), event.mouse_x, event.mouse_y)) {
                        if (app.enqueueMouse(.{ .close_minimized_frame = pill.pane.id })) setFloatingPillHover(app, null);
                        g_block_left_mouse_until_up = true;
                        g_mouse_button_down = null;
                        c.sapp_consume_event();
                        return;
                    }
                }
                setFloatingPillHover(app, null);
                beginFloatingDrag(event, pill.pane, .move, pill.normalizedBounds());
            } else {
                g_menu_gesture.held |= mask;
                g_mouse_button_down = previous_button;
                c.sapp_consume_event();
            }
            return;
        }
    }

    if (action == .press and event.mouse_button != c.SAPP_MOUSEBUTTON_LEFT) {
        if (hitTestLuaPane(app, event.mouse_x, event.mouse_y)) |target| {
            if (button) |b| {
                beginLuaPaneGesture(b);
                if (hitTestOverlayWheel(event.mouse_x, event.mouse_y) == null) {
                    if (target.surface.ref >= 0) {
                        var hit = target;
                        const lua_button: LuaPanePointer.Button = switch (b) {
                            .right => .right,
                            .middle => .middle,
                            else => blk: {
                                // Extra buttons only move focus.
                                hit.id = null;
                                break :blk .middle;
                            },
                        };
                        queueLuaPanePointer(app, hit, .click, event.mouse_x - @as(f32, @floatFromInt(hit.bounds.x)), event.mouse_y - @as(f32, @floatFromInt(hit.bounds.y)), .{ .button = lua_button });
                    } else {
                        _ = app.enqueueMouse(.{ .button = .{ .action = action, .button = b, .x = event.mouse_x, .y = event.mouse_y, .mods = ghosttyMods(event.modifiers) } });
                    }
                }
            }
            c.sapp_consume_event();
            return;
        }
    }

    if (action == .press and event.mouse_button == c.SAPP_MOUSEBUTTON_RIGHT) {
        const blocked = app.config.terminal_menu and (hitTestOverlayWheel(event.mouse_x, event.mouse_y) != null or
            hitTestSessionNotice(app, event.mouse_x, event.mouse_y) != null or
            app.hitTestDividerAt(event.mouse_x, event.mouse_y, 6) != null or
            app.hitTestScrollbar(event.mouse_x, event.mouse_y) != null);
        const hit = if (app.config.terminal_menu and !blocked) app.hitTestVisiblePane(event.mouse_x, event.mouse_y) else null;
        const pane = if (hit) |h| (if (h.pane.isTerminal()) h.pane else null) else null;
        const mods = ghosttyMods(event.modifiers);
        switch (rightClickRoute(app.config.terminal_menu, pane != null, if (pane) |p| paneMouseTracking(p) != 0 else false, mods & ghostty.Mods.shift != 0)) {
            .legacy => {},
            .ignore, .menu => |route| {
                g_mouse_button_down = previous_button;
                g_menu_gesture.held |= mask;
                if (route == .menu)
                    app.emitLuaBuiltInEvent("term:context_menu", .{ .terminal_menu = .{ .pane_id = pane.?.id, .x = event.mouse_x, .y = event.mouse_y } });
                c.sapp_consume_event();
                return;
            },
            .app => {
                g_mouse_button_down = previous_button;
                if (app.enqueueMouse(.{ .button = .{
                    .action = action,
                    .button = .right,
                    .x = event.mouse_x,
                    .y = event.mouse_y,
                    .mods = mods,
                    .pane_id = pane.?.id,
                } })) {
                    g_app_right_pane = pane.?.id;
                } else {
                    g_menu_gesture.held |= mask;
                }
                c.sapp_consume_event();
                return;
            },
        }
        if (selection_mod.hasSelection(app)) {
            _ = app.enqueueMouse(.copy_selection);
            return;
        }
    }

    // On left-button press, check for a divider hit before forwarding to the terminal.
    if (action == .press and event.mouse_button == c.SAPP_MOUSEBUTTON_LEFT) {
        if (previous_button == null) {
            if (g_pane_control_hover) |hover| controls: {
                const controls = probePaneControls(app) orelse break :controls;
                if (controls.pane != hover.pane or controls.revision != hover.revision) break :controls;
                if (controls.buttonAt() == null) break :controls;
                if (controls.targetAt(app)) |target| {
                    g_pane_control_press = .{
                        .target = target,
                        .started = io.nanoTimestamp(),
                        .layout_generation = app.currentLayoutGeneration(),
                        .revision = controls.revision,
                        .lua_generation = if (app.lua) |runtime| runtime.generation else null,
                    };
                } else {
                    g_block_left_mouse_until_up = true;
                }
                g_mouse_button_down = null;
                app.requestRedraw();
                c.sapp_consume_event();
                return;
            }
        }
        if (ghosttyMods(event.modifiers) == 0) {
            if (paneDragHoverAt(app, event.mouse_x, event.mouse_y)) |hit| {
                if (hit.hot) {
                    beginLayoutDrag(app, event, hit.tab, hit.pane);
                    if (g_layout_drag != null) return;
                }
            }
        }
        if (floatingGrip(app, event.mouse_x, event.mouse_y)) |hit| {
            beginFloatingDrag(event, hit.pane, hit.grip, null);
            return;
        }
        if (dockHeaderAt(app, event.mouse_x, event.mouse_y)) |header| {
            c.sapp_consume_event();
            g_mouse_button_down = null;
            if (header.buttonAt(event.mouse_x)) |item| {
                g_block_left_mouse_until_up = true;
                g_skip_mouse_release = .left;
                setDockHeaderHover(app, null);
                runDockHeaderAction(app, &header, item);
                return;
            }
            mux_ops.focusPaneById(app, header.pane.id);
            if (app.mux.?.activeTab()) |tab| beginLayoutDrag(app, event, tab.id, header.pane.id);
            if (g_layout_drag == null) g_block_left_mouse_until_up = true;
            return;
        }
        const mods = ghosttyMods(event.modifiers);
        if (app.hitTestPane(event.mouse_x, event.mouse_y)) |_| {
            const wants_shift_click_link = app.config.hyperlinks.enabled and
                (!app.config.hyperlinks.shift_click_only or (mods & ghostty.Mods.shift) != 0);
            if (wants_shift_click_link) {
                if (input.hoveredHyperlinkAtPointer(app)) |hovered_link| {
                    c.sapp_consume_event();
                    g_block_all_mouse_until_up = true;
                    g_block_left_mouse_until_up = true;
                    g_skip_mouse_release = .left;
                    g_skip_mouse_move_frames = 8;
                    g_mouse_button_down = null;
                    _ = app.enqueueMouse(.{ .open_hyperlink = .{ .pane = hovered_link.pane, .point = hovered_link.point, .mods = mods } });
                    return;
                }
            }
        }

        if (app.hitTestScrollbar(event.mouse_x, event.mouse_y)) |metrics| {
            g_scrollbar_hover_pane = metrics.pane;
            if (scrollbarHitThumb(metrics, event.mouse_x, event.mouse_y)) {
                g_scrollbar_drag_pane = metrics.pane;
                g_scrollbar_drag_metrics = metrics;
                g_scrollbar_drag_grab_y = event.mouse_y - metrics.thumb_y;
            } else {
                if (app.config.scrollbar.jump_to_click) {
                    const jump_grab_y = metrics.thumb_h * 0.5;
                    const target_row = scrollbarTrackRowForPosition(metrics, event.mouse_y, jump_grab_y);
                    _ = app.enqueueMouse(.{ .scroll_pane_target = .{
                        .pane = metrics.pane,
                        .top_row = target_row,
                    } });
                    g_scrollbar_drag_pane = metrics.pane;
                    g_scrollbar_drag_metrics = metrics;
                    g_scrollbar_drag_grab_y = jump_grab_y;
                } else {
                    const visible_rows: isize = @max(@as(isize, 1), std.math.cast(isize, metrics.len) orelse std.math.maxInt(isize));
                    const page_delta: isize = if (event.mouse_y < metrics.thumb_y) -visible_rows else visible_rows;
                    _ = app.enqueueMouse(.{ .scroll_pane_delta = .{
                        .pane = metrics.pane,
                        .delta = page_delta,
                    } });
                }
            }
            return;
        }

        // Give the rendered seam a 6-pixel grab radius.
        if (app.hitTestDividerAt(event.mouse_x, event.mouse_y, 6.0)) |hit| {
            g_drag_node = hit.node;
            g_drag_direction = hit.node.direction;
            g_drag_bounds = hit.bounds;
            g_drag_grab_offset = switch (g_drag_direction) {
                .vertical => event.mouse_x - hit.seam,
                .horizontal => event.mouse_y - hit.seam,
            };
            if (builtin.os.tag == .windows) {
                const hwnd_raw = c.sapp_win32_get_hwnd() orelse null;
                if (hwnd_raw) |raw| {
                    const hwnd: win32.HWND = @ptrCast(@constCast(raw));
                    _ = win32.SetCapture(hwnd);
                }
            }
            // Don't forward the click to the terminal — it's a resize gesture.
            return;
        }

        if (hitTestLuaPane(app, event.mouse_x, event.mouse_y)) |hit| {
            beginLuaPaneGesture(.left);
            if (hitTestOverlayWheel(event.mouse_x, event.mouse_y) == null) {
                if (hit.surface.ref >= 0) {
                    if (hit.id) |id| {
                        if (!hit.text_cursor) beginButtonPress(app, .{ .pane = hit.pane.id }, id);
                    }
                    queueLuaPanePointer(app, hit, .click, event.mouse_x - @as(f32, @floatFromInt(hit.bounds.x)), event.mouse_y - @as(f32, @floatFromInt(hit.bounds.y)), .{});
                } else {
                    _ = app.enqueueMouse(.{ .button = .{ .action = action, .button = .left, .x = event.mouse_x, .y = event.mouse_y, .mods = mods } });
                }
            }
            c.sapp_consume_event();
            return;
        }

        if (app.hitTestPane(event.mouse_x, event.mouse_y)) |hit| {
            const wants_selection = terminalMouseSelectsText(mods, paneMouseTracking(hit.pane));
            if (wants_selection) {
                const extend = (mods & ghostty.Mods.shift) != 0;
                const point = selection_mod.cellPointFromPaneLocal(app, hit.pane, hit.x, hit.y);

                // Detect double/triple click: same position within 500 ms.
                const now_ms: u64 = @intCast(@divFloor(io.nanoTimestamp(), std.time.ns_per_ms));
                const dt_ms = now_ms -| g_last_click_time_ms;
                const dx = event.mouse_x - g_last_click_x;
                const dy = event.mouse_y - g_last_click_y;
                const same_spot = dx * dx + dy * dy < 16.0; // within ~4 px radius
                if (dt_ms < 500 and same_spot) {
                    g_click_count += 1;
                } else {
                    g_click_count = 1;
                }
                g_last_click_time_ms = now_ms;
                g_last_click_x = event.mouse_x;
                g_last_click_y = event.mouse_y;

                g_selection_pointer_active = true;
                g_selection_pointer_pane = hit.pane;
                g_terminal_pointer_mods = null;
                setMouseCursorHidden(false);
                setTextSelectionCursor(.ibeam);
                if (g_click_count >= 3) {
                    _ = app.enqueueMouse(.{ .selection_begin_line = .{
                        .pane = hit.pane,
                        .point = point,
                    } });
                } else if (g_click_count == 2) {
                    _ = app.enqueueMouse(.{ .selection_begin_word = .{
                        .pane = hit.pane,
                        .point = point,
                    } });
                } else {
                    _ = app.enqueueMouse(.{ .selection_begin = .{
                        .pane = hit.pane,
                        .point = point,
                        .extend = extend,
                    } });
                }
                return;
            }
        }

        if (selection_mod.hasSelection(app)) {
            _ = app.enqueueMouse(.clear_selection);
        }
    }

    if (button) |b| {
        _ = app.enqueueMouse(.{ .button = .{
            .action = action,
            .button = b,
            .x = event.mouse_x,
            .y = event.mouse_y,
            .mods = ghosttyMods(event.modifiers),
        } });
    }

    if (action == .release) {
        g_mouse_button_down = null;
    }
}

fn queueDividerRatio(app: *App, node: *SplitNode, x: f32, y: f32, commit: bool) void {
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

fn handleMouseMove(app: *App, event: c.sapp_event) void {
    var pane_hover: ?PaneDragHover = null;
    defer setPaneDragHover(app, pane_hover);
    var pill_hover: ?FloatingPillHover = null;
    defer setFloatingPillHover(app, pill_hover);
    g_mouse_over_window = true;
    g_mouse_x = event.mouse_x;
    g_mouse_y = event.mouse_y;
    if (g_button_press.target != null) app.requestRedraw();
    g_terminal_pointer_mods = null;
    defer updateLuaPaneHover(app);
    setMouseCursorHidden(false);
    g_pane_controls_shift = ghosttyMods(event.modifiers) & ghostty.Mods.shift != 0;
    updatePaneControlHover(app);
    if (g_pane_control_press != null) {
        setTextSelectionCursor(if (g_pane_control_hover != null and g_pane_control_hover.?.target != null) .hand else .arrow);
        return;
    }
    if (g_linux_window_resize_active) {
        c.hollow_linux_update_window_resize();
        return;
    }
    if (g_block_all_mouse_until_up) {
        return;
    }

    if (g_block_left_mouse_until_up) {
        return;
    }

    if (g_skip_mouse_move_frames > 0) {
        g_skip_mouse_move_frames -= 1;
        return;
    }

    // The selection owns the pointer until button-up, including over links,
    // overlays and dividers. Clamp motion to the pane where the drag started.
    if (g_selection_pointer_active) {
        setTextSelectionCursor(.ibeam);
        if (g_selection_pointer_pane) |pane| {
            if (app.cellPointInPane(pane, event.mouse_x, event.mouse_y)) |point| {
                const mods = ghosttyMods(event.modifiers);
                const motion = MotionCell{
                    .pane = pane,
                    .point = point,
                    .held_button = .left,
                    .mods = mods,
                    .tracking = paneMouseTracking(pane),
                    .layout_generation = app.currentLayoutGeneration(),
                };
                if (g_last_motion_cell == null or !std.meta.eql(g_last_motion_cell.?, motion)) {
                    if (app.enqueueMouse(.{ .selection_update = .{ .pane = pane, .point = point } })) {
                        g_last_motion_cell = motion;
                        g_motion_outside_terminal = false;
                    }
                }
            }
        }
        return;
    }

    if (g_lua_pane_button != null) {
        setTextSelectionCursor(.arrow);
        return;
    }

    if (builtin.os.tag == .linux) {
        g_menu_gesture.cancel(~event.modifiers);
        if (g_app_right_pane != null and event.modifiers & c.SAPP_MODIFIER_RMB == 0) {
            g_app_right_pane = null;
            g_menu_gesture.cancelled |= c.SAPP_MODIFIER_RMB;
        }
    }
    if (g_app_right_pane) |id| {
        _ = app.enqueueMouse(.{ .motion = .{
            .held_button = .right,
            .x = event.mouse_x,
            .y = event.mouse_y,
            .mods = ghosttyMods(event.modifiers),
            .pane_id = id,
        } });
        return;
    }
    if (menuSurfaces(app)) |menus| {
        if (findMenuSurface(menus.root)) |root| {
            const hit = if (menus.at(event.mouse_x, event.mouse_y) == root)
                overlayHit(root, .clickable, event.mouse_x, event.mouse_y)
            else
                null;
            app.emitLuaBuiltInEvent("overlay:menu_hover", .{ .overlay_node = .{
                .id = if (hit) |row| row.id else "",
                .index = root.owner_index,
            } });
        }
        // Clay paints the hovered row during layout. Menu motion never
        // reaches the terminal, so wake the renderer even when the PTY is idle.
        app.requestRedraw();
        updateOverlayHover(app, event.mouse_x, event.mouse_y);
        setTextSelectionCursor(.arrow);
        return;
    }
    if (g_menu_gesture.held != 0 and g_mouse_button_down == null) {
        app.requestRedraw();
        updateOverlayHover(app, event.mouse_x, event.mouse_y);
        setTextSelectionCursor(.arrow);
        return;
    }

    if (g_scrollbar_drag_pane) |pane| {
        const metrics = if (scroll.scrollbarMetricsForPane(app, pane)) |m| m else blk: {
            g_scrollbar_drag_pane = null;
            g_scrollbar_drag_metrics = null;
            g_scrollbar_drag_grab_y = 0.0;
            break :blk null;
        };
        if (metrics) |scroll_metrics| {
            g_scrollbar_drag_metrics = scroll_metrics;
            g_scrollbar_hover_pane = pane;
            const target_row = scrollbarTrackRowForPosition(scroll_metrics, event.mouse_y, g_scrollbar_drag_grab_y);
            _ = app.enqueueMouse(.{ .scroll_pane_target = .{
                .pane = pane,
                .top_row = target_row,
            } });
            setMouseCursor(c.SAPP_MOUSECURSOR_ARROW);
            return;
        }
    }

    if (g_scrollbar_drag_metrics) |metrics| {
        g_scrollbar_hover_pane = metrics.pane;
    }

    if (g_overlay_scrollbar_drag_id_len > 0) {
        const id = g_overlay_scrollbar_drag_id[0..g_overlay_scrollbar_drag_id_len];
        if (findOverlayScrollbar(id, g_overlay_scrollbar_drag_stack_index)) |scrollbar| {
            emitOverlayScrollbar(app, scrollbar, event.mouse_y, g_overlay_scrollbar_drag_grab_y);
            setMouseCursor(c.SAPP_MOUSECURSOR_ARROW);
            return;
        }
        cancelOverlayScrollbarDrag();
    }

    // If we are currently dragging a divider, update the split ratio and skip
    // forwarding the event to the terminal (the cursor is a resize cursor, not
    // a text cursor).
    if (g_drag_node) |node| {
        // Validate that the cached node pointer is still part of the active
        // split tree.  Tree mutations (pane close, tab switch) can free the
        // node, leaving g_drag_node dangling.
        if (!app.isSplitNodeValid(node)) {
            std.log.info("divider drag cancelled: node={x} no longer in tree", .{@intFromPtr(node)});
            g_drag_node = null;
        } else {
            queueDividerRatio(app, node, event.mouse_x, event.mouse_y, false);
            // Keep the resize cursor active while dragging.
            setMouseCursor(switch (g_drag_direction) {
                .vertical => c.SAPP_MOUSECURSOR_RESIZE_EW,
                .horizontal => c.SAPP_MOUSECURSOR_RESIZE_NS,
            });
            return;
        }
    }

    const bar_hit = updateBarHover(app, event.mouse_x, event.mouse_y, c.sapp_widthf(), event.modifiers);
    if (bar_hit.inBar()) {
        updateSidebarHover(app, event.mouse_x, event.mouse_y, event.modifiers, true);
        g_scrollbar_hover_pane = null;
        setTextSelectionCursor(.arrow);
        return;
    }

    updateOverlayHover(app, event.mouse_x, event.mouse_y);
    const overlay_scrollbar = hitTestRoutableOverlayScrollbar(event.mouse_x, event.mouse_y) != null;
    const overlay_hit = if (overlay_scrollbar) null else hitTestOverlay(event.mouse_x, event.mouse_y);
    if (overlay_scrollbar or overlay_hit != null) {
        updateSidebarHover(app, event.mouse_x, event.mouse_y, event.modifiers, true);
        g_scrollbar_hover_pane = null;
        setTextSelectionCursor(if (overlay_hit) |hit| (if (hit.text_cursor) .ibeam else .hand) else .arrow);
        return;
    }

    updateSidebarHover(app, event.mouse_x, event.mouse_y, event.modifiers, false);
    // Drags that started in a pane keep updating across the sidebar.
    if (g_mouse_button_down == null and sidebarContains(event.mouse_x, event.mouse_y)) {
        g_scrollbar_hover_pane = null;
        setTextSelectionCursor(.arrow);
        return;
    }

    if (g_mouse_button_down == null) {
        if (floatingPillAt(app, event.mouse_x, event.mouse_y)) |pill| {
            const close = pill.closeBounds(@max(1, c.sapp_dpi_scale()));
            pill_hover = .{ .pane_id = pill.pane.id, .close = layout_drag.contains(close, event.mouse_x, event.mouse_y) };
            g_scrollbar_hover_pane = null;
            setDockHeaderHover(app, null);
            setTextSelectionCursor(.hand);
            return;
        }
        if (ghosttyMods(event.modifiers) == 0) {
            pane_hover = paneDragHoverAt(app, event.mouse_x, event.mouse_y);
            if (pane_hover) |hover| if (hover.hot) {
                g_scrollbar_hover_pane = null;
                setDockHeaderHover(app, null);
                setMouseCursor(pane_drag_cursor);
                return;
            };
        }
        if (g_pane_control_hover != null and g_pane_control_hover.?.button != null) {
            g_scrollbar_hover_pane = null;
            setDockHeaderHover(app, null);
            setTextSelectionCursor(if (g_pane_control_hover.?.target != null) .hand else .arrow);
            return;
        }
        if (floatingGrip(app, event.mouse_x, event.mouse_y)) |hit| {
            g_scrollbar_hover_pane = null;
            setMouseCursor(hit.grip.cursor());
            return;
        }
        if (dockHeaderAt(app, event.mouse_x, event.mouse_y)) |header| {
            const item = header.buttonAt(event.mouse_x);
            setDockHeaderHover(app, .{ .pane = header.pane.id, .item = item });
            g_scrollbar_hover_pane = null;
            setMouseCursor(if (item != null) c.SAPP_MOUSECURSOR_POINTING_HAND else pane_drag_cursor);
            return;
        }
        setDockHeaderHover(app, null);
    }
    if (app.hitTestScrollbar(event.mouse_x, event.mouse_y)) |scrollbar_hit| {
        g_scrollbar_hover_pane = scrollbar_hit.pane;
        setTextSelectionCursor(.arrow);
        return;
    }
    g_scrollbar_hover_pane = null;

    // Check if hovering over a split divider to show resize cursor.
    if (app.hitTestDividerAt(event.mouse_x, event.mouse_y, 6.0)) |hit| {
        setMouseCursor(switch (hit.node.direction) {
            .vertical => c.SAPP_MOUSECURSOR_RESIZE_EW,
            .horizontal => c.SAPP_MOUSECURSOR_RESIZE_NS,
        });
    } else {
        if (hitTestLuaPane(app, event.mouse_x, event.mouse_y)) |hit| {
            setTextSelectionCursor(if (hit.id != null) (if (hit.text_cursor) .ibeam else .hand) else .arrow);
            return;
        }
        if (app.hitTestPane(event.mouse_x, event.mouse_y) != null) {
            // The app probes the new cell after consuming the motion event.
            g_terminal_pointer_mods = ghosttyMods(event.modifiers);
        } else {
            setTextSelectionCursor(.arrow);
        }
    }

    const mods = ghosttyMods(event.modifiers);
    if (app.hitTestPane(event.mouse_x, event.mouse_y)) |hit| {
        const point = selection_mod.cellPointFromPaneLocal(app, hit.pane, hit.x, hit.y);
        const motion = MotionCell{
            .pane = hit.pane,
            .point = point,
            .held_button = g_mouse_button_down,
            .mods = mods,
            .tracking = paneMouseTracking(hit.pane),
            .layout_generation = app.currentLayoutGeneration(),
        };
        if (app.enqueueMouse(.{ .motion = .{
            .held_button = g_mouse_button_down,
            .x = event.mouse_x,
            .y = event.mouse_y,
            .mods = mods,
        } })) {
            g_last_motion_cell = motion;
            g_motion_outside_terminal = false;
        }
    } else if (!g_motion_outside_terminal) {
        if (app.enqueueMouse(.{ .motion = .{
            .held_button = g_mouse_button_down,
            .x = event.mouse_x,
            .y = event.mouse_y,
            .mods = mods,
        } })) {
            g_last_motion_cell = null;
            g_motion_outside_terminal = true;
        }
    }
}

fn handleScroll(app: *App, event: c.sapp_event) void {
    app.keyboard_navigation = false;
    if (g_block_all_mouse_until_up) {
        c.sapp_consume_event();
        return;
    }

    if (menuSurfaces(app)) |menus| {
        if (menus.at(event.mouse_x, event.mouse_y)) |surface| {
            if (overlayHit(surface, .scroll, event.mouse_x, event.mouse_y)) |hit| {
                if (event.scroll_y != 0) app.emitLuaBuiltInEvent("overlay:scroll", .{ .overlay_scroll = .{
                    .id = hit.id,
                    .index = hit.stack_index,
                    .delta = event.scroll_y,
                } });
            }
        }
        c.sapp_consume_event();
        return;
    }
    if (topBarHitTest(app, event.mouse_x, event.mouse_y, c.sapp_widthf()).inBar()) return;
    if (bottomBarHitTest(app, event.mouse_x, event.mouse_y, c.sapp_widthf()).inBar()) return;

    if (hitTestOverlayWheel(event.mouse_x, event.mouse_y)) |hit| {
        if (event.scroll_y == 0) return;
        app.emitLuaBuiltInEvent("overlay:scroll", .{ .overlay_scroll = .{
            .id = hit.id,
            .delta = event.scroll_y,
            .index = hit.stack_index,
        } });
        return;
    }

    // Clay edge sidebar has its own scroll context. Never leak wheel input
    // through the opaque sidebar into a terminal pane.
    if (sidebarContains(event.mouse_x, event.mouse_y)) {
        if (g_sidebar_clay.active) g_sidebar_clay.scroll_y += event.scroll_y;
        c.sapp_consume_event();
        return;
    }

    if (g_scrollbar_drag_pane != null) return;
    if (floatingPillAt(app, event.mouse_x, event.mouse_y) != null) {
        c.sapp_consume_event();
        return;
    }
    if (hitTestLuaPane(app, event.mouse_x, event.mouse_y)) |target| {
        if (event.scroll_y == 0 or target.surface.ref < 0) return;
        var hit = target;
        hit.id = null;
        if (target.surface.clayState()) |tree| if (tree.active) {
            if (tree.hitTest(.scroll, event.mouse_x, event.mouse_y)) |node| hit.id = tree.nodeId(node);
        };
        queueLuaPanePointer(app, hit, .scroll, event.mouse_x - @as(f32, @floatFromInt(hit.bounds.x)), event.mouse_y - @as(f32, @floatFromInt(hit.bounds.y)), .{ .delta = event.scroll_y });
        c.sapp_consume_event();
        return;
    }
    if (app.hitTestScrollbar(event.mouse_x, event.mouse_y)) |_| {
        _ = app.enqueueMouse(.{ .scroll = .{
            .x = event.mouse_x,
            .y = event.mouse_y,
            .raw_delta = -event.scroll_y,
            .mods = ghosttyMods(event.modifiers),
        } });
        return;
    }
    _ = app.enqueueMouse(.{ .scroll = .{
        .x = event.mouse_x,
        .y = event.mouse_y,
        .raw_delta = -event.scroll_y,
        .mods = ghosttyMods(event.modifiers),
    } });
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

fn mapKey(key_code: c.sapp_keycode) ghostty.Key {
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

fn isWindowCloseChord(key: ghostty.Key, mods: u32) bool {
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

fn windowsKey(event: c.sapp_event, mods: u32) ?input.WindowsKey {
    if (comptime builtin.os.tag != .windows) return null;
    const vk = event.win32_virtual_key;
    // VK_PROCESSKEY and VK_PACKET can produce independent IME/compose text.
    if (vk == 0 or vk > 0xFF or vk == 0xE5 or vk == 0xE7) return null;
    var encoder_mods = mods;
    if (win32.GetKeyState(0x14) & 1 != 0) encoder_mods |= ghostty.Mods.caps_lock; // VK_CAPITAL
    if (win32.GetKeyState(0x90) & 1 != 0) encoder_mods |= ghostty.Mods.num_lock; // VK_NUMLOCK
    if (win32.GetKeyState(0xA1) < 0) encoder_mods |= ghostty.Mods.shift_side; // VK_RSHIFT
    if (win32.GetKeyState(0xA3) < 0) encoder_mods |= ghostty.Mods.ctrl_side; // VK_RCONTROL
    if (win32.rightAltDown()) encoder_mods |= ghostty.Mods.alt_side;
    if (win32.GetKeyState(0x5C) < 0) encoder_mods |= ghostty.Mods.super_side; // VK_RWIN
    return .{
        .event = .{
            .virtual_key = vk,
            .scan_code = event.win32_scan_code & 0xFF,
            .extended = event.win32_scan_code & 0x100 != 0,
        },
        .mods = encoder_mods,
        // VK_NUMPAD0 through VK_DIVIDE includes digits and operators.
        .layout_text = vk >= 0x60 and vk <= 0x6F,
    };
}

fn ghosttyMods(modifiers: u32) u32 {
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

fn terminalMouseSelectsText(mods: u32, tracking: u32) bool {
    const primary = if (builtin.os.tag == .macos) ghostty.Mods.super else ghostty.Mods.ctrl;
    return tracking == 0 or (mods & (ghostty.Mods.shift | primary)) != 0;
}

test "Shift drag selects terminal text even when the application tracks the mouse" {
    const tracking = 1;
    const primary = if (builtin.os.tag == .macos) ghostty.Mods.super else ghostty.Mods.ctrl;
    try std.testing.expect(terminalMouseSelectsText(ghostty.Mods.shift, tracking));
    try std.testing.expect(terminalMouseSelectsText(primary, tracking));
    try std.testing.expect(!terminalMouseSelectsText(ghostty.Mods.none, tracking));
    try std.testing.expect(!terminalMouseSelectsText(ghostty.Mods.alt, tracking));
    try std.testing.expect(terminalMouseSelectsText(ghostty.Mods.none, 0));
}

fn updateTerminalPointerCursor(app: *App) void {
    const mods = g_terminal_pointer_mods orelse return;
    if (!g_mouse_over_window or g_selection_pointer_active or (g_clay_surface.active and g_clay_surface.owner_index == 0)) return;
    const hit = app.hitTestPane(g_mouse_x, g_mouse_y) orelse return setTextSelectionCursor(.arrow);
    const link = app.config.hyperlinks.enabled and
        app.pointer_x == g_mouse_x and app.pointer_y == g_mouse_y and
        input.hoveredHyperlinkAtPointer(app) != null;
    setTextSelectionCursor(if (link) .hand else if (terminalMouseSelectsText(mods, paneMouseTracking(hit.pane))) .ibeam else .arrow);
}

const SelectionCursor = enum {
    arrow,
    ibeam,
    hand,
};

var g_current_mouse_cursor: ?c.sapp_mouse_cursor = null;
var g_mouse_cursor_hidden = false;
var g_mouse_over_window = false;

fn setMouseCursorHidden(hidden: bool) void {
    if (g_mouse_cursor_hidden == hidden) return;
    g_mouse_cursor_hidden = hidden;
    c.sapp_show_mouse(!hidden);
}

fn setMouseCursor(cursor: c.sapp_mouse_cursor) void {
    if (g_current_mouse_cursor == cursor) return;
    g_current_mouse_cursor = cursor;
    c.sapp_set_mouse_cursor(cursor);
}

fn setTextSelectionCursor(cursor: SelectionCursor) void {
    setMouseCursor(switch (cursor) {
        .arrow => c.SAPP_MOUSECURSOR_ARROW,
        .ibeam => c.SAPP_MOUSECURSOR_IBEAM,
        .hand => c.SAPP_MOUSECURSOR_POINTING_HAND,
    });
}

fn titleCString(text: []const u8) [*:0]const u8 {
    const len = @min(text.len, g_title_buf.len - 1);
    @memset(g_title_buf[0..], 0);
    fastmem.copy(u8, g_title_buf[0..len], text[0..len]);
    g_title_buf[len] = 0;
    return @ptrCast(&g_title_buf);
}

fn updateWindowTitle(text: []const u8) void {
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

fn appFromUserData(user_data: ?*anyopaque) ?*App {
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

/// Draw a filled RGBA rectangle using the current sokol_gl projection.
/// Assumes the default pipeline (no texture) is active.
fn drawBorderRect(x: f32, y: f32, w: f32, h: f32, r: u8, g: u8, b: u8, a: u8) void {
    drawBorderRectWithAlphaMode(x, y, w, h, r, g, b, a, false);
}

fn backgroundTintBlend() c.sg_blend_state {
    var blend = std.mem.zeroes(c.sg_blend_state);
    blend.enabled = true;
    blend.src_factor_rgb = c.SG_BLENDFACTOR_DST_ALPHA;
    blend.dst_factor_rgb = c.SG_BLENDFACTOR_ONE_MINUS_SRC_ALPHA;
    blend.src_factor_alpha = c.SG_BLENDFACTOR_DST_ALPHA;
    blend.dst_factor_alpha = c.SG_BLENDFACTOR_ONE_MINUS_SRC_ALPHA;
    return blend;
}

fn rectPaintColor(r: u8, g: u8, b: u8, a: u8, preserve_alpha: bool) [4]f32 {
    const alpha = @as(f32, @floatFromInt(a)) / 255.0;
    const scale = (if (preserve_alpha) alpha else @as(f32, 1)) / 255.0;
    return .{ @as(f32, @floatFromInt(r)) * scale, @as(f32, @floatFromInt(g)) * scale, @as(f32, @floatFromInt(b)) * scale, alpha };
}

fn drawBorderRectWithAlphaMode(x: f32, y: f32, w: f32, h: f32, r: u8, g: u8, b: u8, a: u8, preserve_alpha: bool) void {
    const color = rectPaintColor(r, g, b, a, preserve_alpha);
    const pipeline = if (preserve_alpha) g_background_overlay_pip else g_rect_pip;
    if (pipeline.id != 0) {
        c.sgl_load_pipeline(pipeline);
    }
    c.sgl_begin_quads();
    c.sgl_c4f(color[0], color[1], color[2], color[3]);
    c.sgl_v2f(x, y);
    c.sgl_v2f(x + w, y);
    c.sgl_v2f(x + w, y + h);
    c.sgl_v2f(x, y + h);
    c.sgl_end();
    c.sgl_load_default_pipeline();
}

test "bar surface tint preserves backdrop alpha including rounded edge coverage" {
    const blend = backgroundTintBlend();
    try std.testing.expect(blend.enabled);
    try std.testing.expectEqual(@as(c_uint, c.SG_BLENDFACTOR_DST_ALPHA), blend.src_factor_rgb);
    try std.testing.expectEqual(@as(c_uint, c.SG_BLENDFACTOR_ONE_MINUS_SRC_ALPHA), blend.dst_factor_rgb);
    try std.testing.expectEqual(@as(c_uint, c.SG_BLENDFACTOR_DST_ALPHA), blend.src_factor_alpha);
    try std.testing.expectEqual(@as(c_uint, c.SG_BLENDFACTOR_ONE_MINUS_SRC_ALPHA), blend.dst_factor_alpha);
    for ([_]f32{ 0, 0.2, 0.8, 1 }) |destination_alpha| {
        for ([_]u8{ 0, 64, 128, 255 }) |coverage| {
            const tint = rectPaintColor(255, 128, 0, coverage, true);
            const result_alpha = tint[3] * destination_alpha + destination_alpha * (1 - tint[3]);
            try std.testing.expectApproxEqAbs(destination_alpha, result_alpha, 0.00001);
            try std.testing.expectApproxEqAbs(tint[3], tint[0], 0.00001);
            try std.testing.expectApproxEqAbs(tint[3] * (128.0 / 255.0), tint[1], 0.00001);
        }
    }
    // Text and tab highlights keep straight-alpha paint, independent of the backdrop.
    const solid = rectPaintColor(255, 128, 0, 255, false);
    try std.testing.expectEqual(@as(f32, 1), solid[0]);
    try std.testing.expectEqual(@as(f32, 1), solid[3]);
}

test "Alt+F4 is the window close chord, not pane input" {
    try std.testing.expect(isWindowCloseChord(.f4, ghostty.Mods.alt));
    try std.testing.expect(isWindowCloseChord(.f4, ghostty.Mods.alt | ghostty.Mods.shift));
    try std.testing.expect(!isWindowCloseChord(.f4, ghostty.Mods.none));
    try std.testing.expect(!isWindowCloseChord(.f4, ghostty.Mods.ctrl | ghostty.Mods.alt));
}

test "altGrAdjustedModsFor strips synthetic ctrl+alt only while right alt is down" {
    const ctrl_alt = ghostty.Mods.ctrl | ghostty.Mods.alt;
    const ctrl_shift = ghostty.Mods.ctrl | ghostty.Mods.shift;
    const shift_ctrl_alt = ghostty.Mods.shift | ctrl_alt;

    try std.testing.expectEqual(@as(u32, 0), altGrAdjustedModsFor(ctrl_alt, true));
    try std.testing.expectEqual(@as(u32, ghostty.Mods.shift), altGrAdjustedModsFor(shift_ctrl_alt, true));
    try std.testing.expectEqual(@as(u32, ghostty.Mods.shift | ghostty.Mods.ctrl), altGrAdjustedModsFor(ctrl_shift, false));

    try std.testing.expectEqual(@as(u32, ghostty.Mods.shift), altGrAdjustedModsFor(ghostty.Mods.shift, true));
    try std.testing.expectEqual(@as(u32, 0), altGrAdjustedModsFor(0, true));
    try std.testing.expectEqual(@as(u32, 0), altGrAdjustedModsFor(0, false));
}

test "an always shader does not count as visual activity" {
    try std.testing.expectEqual(Config.CustomShader.Animation.off, activeShaderAnimation(.always));
    try std.testing.expectEqual(Config.CustomShader.Animation.cursor, activeShaderAnimation(.cursor));
    try std.testing.expectEqual(Config.CustomShader.Animation.off, activeShaderAnimation(.off));
}
