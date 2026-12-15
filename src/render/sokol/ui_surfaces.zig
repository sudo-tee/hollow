const rt = @import("../sokol_runtime.zig");
const pointer_mod = @import("pointer.zig");

const Api = rt.Api;
const App = rt.App;
const ClaySurface = rt.ClaySurface;
const Config = rt.Config;
const FtRenderer = rt.FtRenderer;
const LUA_GLOBALSINDEX = rt.LUA_GLOBALSINDEX;
const LayoutLeaf = rt.LayoutLeaf;
const LuaType = rt.LuaType;
const Pane = rt.Pane;
const PaneBounds = rt.PaneBounds;
const State = rt.State;
const bar = rt.bar;
const c = rt.c;
const clay = rt.clay;
const dead_pane = rt.dead_pane;
const fastmem = rt.fastmem;
const getOrCreatePaneCacheEntry = rt.getOrCreatePaneCacheEntry;
const ghostty = rt.ghostty;
const ghosttyMods = rt.ghosttyMods;
const io = rt.io;
const lua_mod = rt.lua_mod;
const mux_ops = rt.mux_ops;
const post_shader = rt.post_shader;
const rounded_border = rt.rounded_border;
const run = rt.run;
const scroll = rt.scroll;
const session_notice = rt.session_notice;
const std = rt.std;
const terminal_render = rt.terminal_render;
const text_width = rt.text_width;
const ui_semantics = rt.ui_semantics;
const layout_drag = pointer_mod.layout_drag;
const setMouseCursor = pointer_mod.setMouseCursor;
const setMouseCursorHidden = pointer_mod.setMouseCursorHidden;
const setTextSelectionCursor = pointer_mod.setTextSelectionCursor;

pub const clay_paint = @import("../../ui/clay_paint.zig");
pub const clay_grid_debug = @import("../../ui/clay_grid_debug.zig");
pub const native_surface = @import("../../ui/native_surface.zig");
const clay_inspector_input = @import("../../ui/clay_inspector_input.zig");
pub fn prepareClaySurface(runtime: *lua_mod.Runtime) void {
    const ctx = rt.g_widget_pre_raster_ctx orelse return;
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
    rt.g_clay_surface.prepare(runtime, ctx.renderer, c.sapp_widthf(), c.sapp_heightf());
    prepareSidebarClaySurface(runtime, ctx.renderer, c.sapp_widthf(), c.sapp_heightf());
    prepareLowerClayOverlays(runtime, ctx.renderer, c.sapp_widthf(), c.sapp_heightf());
    rt.g_grid_debug.sync(runtime);
    syncInspectorWidth(runtime);
    // Both inspectors dock on the right edge; the grid one takes precedence.
    if (rt.g_grid_debug.enabled) rt.g_clay_surface.debug = false;
    // Inspector labels are produced during the swapchain pass, after the atlas flush.
    if (rt.g_grid_debug.enabled or (rt.g_clay_surface.active and rt.g_clay_surface.debug))
        ctx.renderer.preRasterizeUiLabel(&clay_grid_debug.inspector_glyphs, false);
}

// The edge sidebar owns its Clay context independently of the overlay stack.
// Snapshot and pre-rasterize it before drawing, just like the other surfaces.
fn prepareSidebarClaySurface(runtime: *lua_mod.Runtime, renderer: *FtRenderer, width: f32, height: f32) void {
    if (rt.g_sidebar_clay.runtime_generation != runtime.generation) {
        rt.g_sidebar_clay.deinit();
        rt.g_sidebar_clay = .{ .runtime_generation = runtime.generation };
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
        rt.g_sidebar_clay.active = false;
        return;
    }
    api.push_number(state, width);
    api.push_number(state, height);
    api.push_number(state, renderer.ui_cell_w);
    api.push_number(state, renderer.ui_cell_h);
    if (api.pcall(state, 4, 0, 0) != 0) {
        rt.g_sidebar_clay.active = false;
        return;
    }

    api.get_field(state, ui_idx, "_sidebar_layout_revision");
    const revision = if (api.value_type(state, -1) == @backingInt(LuaType.number)) api.to_number(state, -1) else 0;
    pop(api, state, 1);
    api.get_field(state, ui_idx, "_sidebar_layout_surface_id");
    const surface_id = if (api.value_type(state, -1) == @backingInt(LuaType.number)) api.to_number(state, -1) else 0;
    pop(api, state, 1);
    api.get_field(state, ui_idx, "_sidebar_layout_tree");
    rt.g_sidebar_clay.prepareSnapshot(runtime, renderer, -1, revision, surface_id);
}

pub fn prepareLowerClayOverlays(runtime: *lua_mod.Runtime, renderer: anytype, width: f32, height: f32) void {
    const count = if (rt.g_clay_surface.active) rt.g_clay_surface.owner_index else 0;
    const lower_count = count -| 1;
    // Painted-surface pointers must not outlive retired surfaces.
    rt.g_overlay_surface_count = 0;
    while (rt.g_clay_overlays.items.len > lower_count) {
        const retired = rt.g_clay_overlays.pop().?;
        retired.deinit();
        std.heap.page_allocator.destroy(retired);
    }
    while (rt.g_clay_overlays.items.len < lower_count) {
        const surface = std.heap.page_allocator.create(ClaySurface) catch return;
        surface.* = .{};
        rt.g_clay_overlays.append(std.heap.page_allocator, surface) catch {
            std.heap.page_allocator.destroy(surface);
            return;
        };
    }
    for (rt.g_clay_overlays.items, 1..) |surface, index| {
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
    if (!rt.g_inspector_width_dirty) {
        api.get_field(state, ui_idx, "_layout_debug_width");
        const requested: f32 = if (api.value_type(state, -1) == @backingInt(LuaType.number)) @floatCast(api.to_number(state, -1)) else clay_inspector_input.default_width;
        applied = clay_inspector_input.setWidth(requested, c.sapp_widthf());
        if (applied == requested) return;
    }
    rt.g_inspector_width_dirty = false;
    api.push_number(state, applied);
    api.set_field(state, ui_idx, "_layout_debug_width");
}

/// Window area of the inspector that currently owns the panel, if any.
fn activeInspectorArea() ?clay_inspector_input.Rect {
    if (rt.g_grid_debug.enabled) return .{ .width = c.sapp_widthf(), .height = c.sapp_heightf() };
    if (rt.g_clay_surface.active and rt.g_clay_surface.debug) return rt.g_clay_surface.area;
    return null;
}

/// Dragging the panel's left edge resizes the inspector.
pub fn inspectorResizeEvent(app: *App, event: c.sapp_event) bool {
    const area = activeInspectorArea() orelse {
        rt.g_inspector_resizing = false;
        return false;
    };
    switch (event.type) {
        c.SAPP_EVENTTYPE_MOUSE_DOWN => {
            if (event.mouse_button != c.SAPP_MOUSEBUTTON_LEFT or !clay_inspector_input.nearEdge(area, event.mouse_x, event.mouse_y)) return false;
            rt.g_inspector_resizing = true;
        },
        c.SAPP_EVENTTYPE_MOUSE_MOVE => {
            if (rt.g_inspector_resizing) {
                _ = clay_inspector_input.setWidth(area.x + area.width - event.mouse_x, area.width);
                rt.g_inspector_width_dirty = true;
                app.requestRedraw();
            } else if (!clay_inspector_input.nearEdge(area, event.mouse_x, event.mouse_y)) return false;
        },
        c.SAPP_EVENTTYPE_MOUSE_UP => {
            if (!rt.g_inspector_resizing or event.mouse_button != c.SAPP_MOUSEBUTTON_LEFT) return false;
            rt.g_inspector_resizing = false;
        },
        else => return false,
    }
    rt.g_mouse_x = event.mouse_x;
    rt.g_mouse_y = event.mouse_y;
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
pub fn drawGridDebug(app: *App, renderer: *FtRenderer, width: f32, height: f32) void {
    if (!rt.g_grid_debug.enabled) return;
    rt.g_grid_debug.collect(app, width, height, renderer.ui_cell_w);
    rt.g_grid_debug.setMeasureText(clayMeasureTextCallback, renderer, renderer.font_generation);
    const commands = rt.g_grid_debug.layout(width, height, renderer.ui_cell_w, renderer.ui_cell_h, @floatCast(c.sapp_frame_duration()));
    paintClayCommands(renderer, commands, 0, 0, .{ .x = 0, .y = 0, .width = width, .height = height }, null, 1);
}

pub fn gridDebugEvent(app: *App, event: c.sapp_event) bool {
    if (!rt.g_grid_debug.enabled) return false;
    const area: clay_inspector_input.Rect = .{ .width = c.sapp_widthf(), .height = c.sapp_heightf() };
    const consumed = switch (event.type) {
        c.SAPP_EVENTTYPE_MOUSE_MOVE => rt.g_grid_debug.pointer(.move, event.mouse_x, event.mouse_y, 0, area),
        c.SAPP_EVENTTYPE_MOUSE_DOWN => event.mouse_button == c.SAPP_MOUSEBUTTON_LEFT and rt.g_grid_debug.pointer(.down, event.mouse_x, event.mouse_y, 0, area),
        c.SAPP_EVENTTYPE_MOUSE_UP => event.mouse_button == c.SAPP_MOUSEBUTTON_LEFT and rt.g_grid_debug.pointer(.up, event.mouse_x, event.mouse_y, 0, area),
        c.SAPP_EVENTTYPE_MOUSE_SCROLL => rt.g_grid_debug.pointer(.scroll, event.mouse_x, event.mouse_y, event.scroll_y, area),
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
pub fn surfaceInspectorEvent(app: *App, event: c.sapp_event) bool {
    const surface = &rt.g_clay_surface;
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
    rt.g_mouse_x = event.mouse_x;
    rt.g_mouse_y = event.mouse_y;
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
                if (is_panel and panel_opacity < 1 and rt.g_widget_blur_frame) {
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
pub fn layoutLocalId(id: []const u8) []const u8 {
    const prefix = "layout:";
    if (!std.mem.startsWith(u8, id, prefix)) return id;
    const sep = std.mem.indexOfScalarPos(u8, id, prefix.len, ':') orelse return id;
    return id[sep + 1 ..];
}

pub fn drawClaySurface(surface: *ClaySurface, renderer: *FtRenderer, width: f32, height: f32, offset_x: f32, offset_y: f32, sidebar: bool, pressed: ?usize, cfg: *const Config) void {
    if (!surface.active) return;
    surface.area = .{ .x = offset_x, .y = offset_y, .width = width, .height = height };
    const interactive = surface.owner_index > 0 or sidebar;
    if (interactive) {
        surface.mouse_x = if (rt.g_mouse_over_window) rt.g_mouse_x - offset_x else -1;
        surface.mouse_y = if (rt.g_mouse_over_window) rt.g_mouse_y - offset_y else -1;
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
    const panel_opacity = if (surface.owner_index > 0 and !sidebar and rt.g_widget_render_ctx != null)
        rt.g_widget_render_ctx.?.app.config.widget_backdrop.opacity
    else
        1;
    paintClayCommands(renderer, commands, offset_x, offset_y, clip, if (interactive and framed) panel_node else null, panel_opacity);
    if (interactive) {
        for (0..surface.len) |index| {
            if (overlayScrollbar(surface, index)) |scrollbar| drawOverlayScrollbar(scrollbar);
        }
        if (rt.g_widget_render_ctx) |ctx| {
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
pub fn claySurfaceEvent(app: *App, event: c.sapp_event) bool {
    if (!rt.g_clay_surface.active or rt.g_clay_surface.owner_index > 0) return false;
    switch (event.type) {
        c.SAPP_EVENTTYPE_MOUSE_MOVE => {
            rt.g_mouse_x = event.mouse_x;
            rt.g_mouse_y = event.mouse_y;
            rt.g_clay_surface.mouse_x = event.mouse_x;
            rt.g_clay_surface.mouse_y = event.mouse_y;
            if (rt.g_button_press.target != null) app.requestRedraw();
            const hit = rt.g_clay_surface.hitTest(.clickable, event.mouse_x, event.mouse_y);
            setTextSelectionCursor(if (hit) |index| (if (rt.g_clay_surface.nodes[index].text_cursor) .ibeam else .hand) else .arrow);
        },
        c.SAPP_EVENTTYPE_MOUSE_DOWN, c.SAPP_EVENTTYPE_MOUSE_UP => {
            rt.g_clay_surface.mouse_x = event.mouse_x;
            rt.g_clay_surface.mouse_y = event.mouse_y;
            if (event.mouse_button == c.SAPP_MOUSEBUTTON_LEFT) {
                const down = event.type == c.SAPP_EVENTTYPE_MOUSE_DOWN;
                rt.g_clay_surface.pointerButton(down, event.mouse_x, event.mouse_y);
                if (down) {
                    const id = rt.g_clay_surface.pressed_id[0..rt.g_clay_surface.pressed_len];
                    beginButtonPress(app, .{ .clay = rt.g_clay_surface.surface_id }, id);
                }
            }
        },
        c.SAPP_EVENTTYPE_MOUSE_SCROLL => {
            rt.g_clay_surface.mouse_x = event.mouse_x;
            rt.g_clay_surface.mouse_y = event.mouse_y;
            rt.g_clay_surface.scroll_y += event.scroll_y;
        },
        c.SAPP_EVENTTYPE_KEY_DOWN => {
            if (event.key_code == c.SAPP_KEYCODE_ESCAPE) rt.g_clay_surface.close = true;
        },
        c.SAPP_EVENTTYPE_KEY_UP, c.SAPP_EVENTTYPE_CHAR => {},
        c.SAPP_EVENTTYPE_UNFOCUSED => {
            rt.g_clay_surface.pressed_len = 0;
            return false;
        },
        else => return false,
    }
    setMouseCursorHidden(false);
    c.sapp_consume_event();
    return true;
}

const BarSurface = enum {
    top,
    bottom,
};

const BarWindowAction = enum {
    none,
    maximize,
};

pub const BarHit = struct {
    surface: ?BarSurface = null,
    tab_index: ?usize = null,
    close_tab_index: ?usize = null,
    node_id: ?[]const u8 = null,
    window_action: BarWindowAction = .none,
    bounds: ?ui_semantics.Bounds = null,

    pub fn inBar(self: BarHit) bool {
        return self.surface != null;
    }
};

pub const ButtonPressTarget = union(enum) {
    bar: struct { surface: BarSurface, tab_id: ?usize },
    clay: f64,
    pane: usize,
    notice: u64,
};

pub const ButtonPress = struct {
    pub const minimum_ns = 85 * std.time.ns_per_ms;

    target: ?ButtonPressTarget = null,
    id: [512]u8 = undefined,
    len: usize = 0,
    until_ns: i128 = 0,
    held: bool = false,

    pub fn begin(self: *ButtonPress, target: ButtonPressTarget, id: []const u8, now: i128) void {
        self.target = null;
        if (id.len > self.id.len or (id.len == 0 and (target == .clay or target == .pane))) return;
        @memcpy(self.id[0..id.len], id);
        self.len = id.len;
        self.target = target;
        self.until_ns = now + minimum_ns;
        self.held = true;
    }

    pub fn expire(self: *ButtonPress, now: i128) bool {
        if (self.target == null or self.held or now < self.until_ns) return false;
        self.target = null;
        return true;
    }

    pub fn matches(self: *const ButtonPress, target: ButtonPressTarget, id: []const u8) bool {
        const current = self.target orelse return false;
        return std.meta.eql(current, target) and std.mem.eql(u8, self.id[0..self.len], id);
    }
};

pub fn barTabId(app: *App, index: usize) ?usize {
    const mux = if (app.mux) |*value| value else return null;
    const workspace = mux.activeWorkspace() orelse return null;
    return if (index < workspace.tabs.items.len) workspace.tabs.items[index].id else null;
}

pub fn beginButtonPress(app: *App, target: ButtonPressTarget, id: []const u8) void {
    rt.g_button_press.begin(target, id, io.nanoTimestamp());
    app.requestRedraw();
}

pub fn pressedClayNode(surface: *ClaySurface, target: ButtonPressTarget, kind: ClaySurface.Target) ?usize {
    const current = rt.g_button_press.target orelse return null;
    if (!surface.active or !rt.g_mouse_over_window or !std.meta.eql(current, target)) return null;
    const index = surface.hitTest(kind, rt.g_mouse_x, rt.g_mouse_y) orelse return null;
    if (surface.nodes[index].text_cursor or !rt.g_button_press.matches(target, surface.nodeId(index))) return null;
    return index;
}

const MAX_BAR_HIT_REGIONS = 256;
pub const MAX_OVERLAY_SURFACES = 32;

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

pub const BarTabView = struct {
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
pub fn resolvedTabPaint(tab: *const BarTabView, active: bool) BarStyle {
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

pub const BarWidgetView = struct {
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

pub fn resetBarTabView(dst: *BarTabView) void {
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

pub const BarCache = struct {
    enabled: bool = false,
    width: f32 = 0,
    height: f32 = 0,
    y: f32 = 0,
    hit_count: usize = 0,
    hits: [MAX_BAR_HIT_REGIONS]CachedBarHitRegion = @splat(.{}),
};

// Historical helper names retained at paint/cache call sites. Counts are
// display columns, and truncation never splits a Ghostty grapheme cluster.
pub fn takeCodepoints(text: []const u8, count: usize) []const u8 {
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

pub fn takeTrailingCodepoints(text: []const u8, count: usize) []const u8 {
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

pub fn countCodepoints(text: []const u8) usize {
    return text_width.width(text);
}

pub fn fitTabLabel(text: []const u8, max_chars: usize, out_buf: []u8) []const u8 {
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

pub fn absoluteIndex(api: lua_mod.Api, state: *lua_mod.State, idx: c_int) c_int {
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

pub fn overlayHit(surface: *ClaySurface, target: ClaySurface.Target, mouse_x: f32, mouse_y: f32) ?OverlayHit {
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
pub fn hitTestOverlay(mouse_x: f32, mouse_y: f32) ?OverlayHit {
    var i = rt.g_overlay_surface_count;
    while (i > 0) {
        i -= 1;
        if (overlayHit(rt.g_overlay_surfaces[i], .clickable, mouse_x, mouse_y)) |hit| return hit;
    }
    return null;
}

pub fn hitTestOverlayBackdrop(x: f32, y: f32) ?*ClaySurface {
    var i = rt.g_overlay_surface_count;
    while (i > 0) {
        i -= 1;
        const surface = rt.g_overlay_surfaces[i];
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
pub fn hitTestOverlayWheel(mouse_x: f32, mouse_y: f32) ?OverlayHit {
    var i = rt.g_overlay_surface_count;
    while (i > 0) {
        i -= 1;
        const surface = rt.g_overlay_surfaces[i];
        if (overlayHit(surface, .clickable, mouse_x, mouse_y)) |hit| return hit;
        if (overlayHit(surface, .scroll, mouse_x, mouse_y)) |hit| return hit;
    }
    return null;
}

fn sessionNoticePanel(app: *App, line_count: usize) session_notice.Rect {
    return session_notice.panel(app.activeLayoutBounds(), @floatFromInt(app.ui_cell_width_px), @floatFromInt(app.ui_cell_height_px), line_count);
}

pub fn hitTestSessionNotice(app: *App, x: f32, y: f32) ?u64 {
    const value = app.session_notices.currentNative() orelse return null;
    // A modal owns the whole viewport, including empty space outside its panel.
    // Nonmodal overlays own their painted panels, not just clickable children.
    if (rt.g_overlay_has_modal or hitTestOverlayWheel(x, y) != null) return null;
    var text: session_notice.Text = .{};
    text.format(value);
    return if (sessionNoticePanel(app, text.count).contains(x, y)) value.id else null;
}

pub fn drawSessionNotice(app: *App, renderer: *FtRenderer, value: session_notice.Notice, text: *const session_notice.Text) void {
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
    if (rt.g_mouse_over_window and panel.contains(rt.g_mouse_x, rt.g_mouse_y) and rt.g_button_press.matches(.{ .notice = value.id }, "")) {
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

pub fn takenGlobalDock(app: *App, pane: *Pane) bool {
    const term = pane.asTerminal() orelse return false;
    const pty = term.pty orelse return false;
    if (pty != .session or !pty.session.taken) return false;
    const mux = if (app.mux) |*value| value else return false;
    const location = mux.paneDock(pane) orelse return false;
    return location.scope == .global;
}

pub fn drawTakenDockBadge(app: *App, renderer: *FtRenderer, leaf: LayoutLeaf) void {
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
pub fn drawDeadPaneFooter(app: *App, renderer: *FtRenderer, leaf: LayoutLeaf, value: dead_pane.State) void {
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
pub fn hitTestRoutableOverlayScrollbar(mouse_x: f32, mouse_y: f32) ?OverlayScrollbar {
    var i = rt.g_overlay_surface_count;
    while (i > 0) {
        i -= 1;
        const surface = rt.g_overlay_surfaces[i];
        if (overlayScrollbarAt(surface, mouse_x, mouse_y)) |scrollbar| return scrollbar;
        if (surface.hitTest(.clickable, mouse_x, mouse_y) != null) return null;
    }
    return null;
}

pub fn findOverlayScrollbar(id: []const u8, stack_index: usize) ?OverlayScrollbar {
    for (rt.g_overlay_surfaces[0..rt.g_overlay_surface_count]) |surface| {
        if (surface.owner_index != stack_index) continue;
        for (0..surface.len) |index| {
            const scrollbar = overlayScrollbar(surface, index) orelse continue;
            if (std.mem.eql(u8, scrollbar.id, id)) return scrollbar;
        }
    }
    return null;
}

pub fn updateOverlayHover(app: *App, mouse_x: f32, mouse_y: f32) void {
    if (hitTestOverlay(mouse_x, mouse_y)) |hit| {
        app.emitLuaBuiltInEvent("overlay:hover", .{ .overlay_node = .{ .id = hit.id, .index = hit.stack_index } });
    } else app.emitLuaBuiltInEvent("overlay:leave", .none);
}

fn boundsContain(b: ui_semantics.Bounds, x: f32, y: f32) bool {
    return x >= b.x and x < b.x + b.width and y >= b.y and y < b.y + b.height;
}

pub fn sidebarContains(x: f32, y: f32) bool {
    const panel = rt.g_sidebar_bounds orelse return false;
    return boundsContain(panel, x, y);
}

// Reuse the same clipped Clay hit-testing semantics as Lua panes.
pub fn hitTestSidebar(x: f32, y: f32) ?[]const u8 {
    if (!rt.g_sidebar_clay.active or !sidebarContains(x, y)) return null;
    const index = rt.g_sidebar_clay.hitTest(.clickable_root, x, y) orelse return null;
    if (index == 0) return null;
    return rt.g_sidebar_clay.nodeId(index);
}

/// Hover is still exposed as sidebar events, but node identity is now Clay's.
pub fn updateSidebarHover(app: *App, x: f32, y: f32, modifiers: u32, covered: bool) void {
    if (!covered) {
        if (hitTestSidebar(x, y)) |id| {
            rt.g_sidebar_hovered = true;
            app.emitLuaBuiltInEvent("sidebar:hover", .{ .sidebar_node = .{ .id = id, .mods = ghosttyMods(modifiers), .shifted = (modifiers & c.SAPP_MODIFIER_SHIFT) != 0 } });
            return;
        }
    }
    if (!rt.g_sidebar_hovered) return;
    rt.g_sidebar_hovered = false;
    app.emitLuaBuiltInEvent("sidebar:leave", .none);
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
pub fn widgetSceneQuad(x: f32, y: f32, w: f32, h: f32) void {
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
    c.sgl_load_pipeline(rt.g_widget_scene_pip);
    c.sgl_enable_texture();
    c.sgl_texture(rt.g_widget_blur.blurredTexture(), rt.g_widget_blur.sampler);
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

pub fn drawRoundedRect(x: f32, y: f32, w: f32, h: f32, radius: f32, r: u8, g: u8, b: u8, a: u8) void {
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

pub fn drawRectOutline(x: f32, y: f32, w: f32, h: f32, thickness: f32, r: u8, g: u8, b: u8, a: u8) void {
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

pub fn drawRoundedRectOutline(x: f32, y: f32, w: f32, h: f32, radius: f32, thickness: f32, r: u8, g: u8, b: u8, a: u8) void {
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
    if (rt.g_rect_pip.id != 0) c.sgl_load_pipeline(rt.g_rect_pip);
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

pub fn drawFloatingShadow(b: ui_semantics.Bounds, radius: f32, size: f32, opacity: f32) void {
    if (size <= 0 or opacity <= 0) return;
    // Subdivide for the outermost curve. Nested contours create a fade
    // without stacking translucent quads over each other.
    const mesh = rounded_border.Border.init(b.width + 2 * size, b.height + 2 * size, radius + size, 0);
    const spread = [3]f32{ 0, size * 0.5, size };
    const alpha = [3]f32{ opacity, opacity * 0.25, 0 };
    if (rt.g_rect_pip.id != 0) c.sgl_load_pipeline(rt.g_rect_pip);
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

pub fn drawFloatingPaneContent(app: *App, renderer: *FtRenderer, leaf: LayoutLeaf, width: f32, height: f32, radius: f32, dim: u8, bell_now: ?i128) void {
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

pub fn drawPaneBell(app: *App, leaf: LayoutLeaf, radius: f32, now_ns: i128) void {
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
pub fn fitTabSegments(segments: []const bar.Segment, max_cols: usize, out: []bar.Segment, buf: []u8) []const bar.Segment {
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

pub fn fitUiLabel(renderer: *FtRenderer, text: []const u8, bold: bool, max_width: f32, out_buf: []u8) []const u8 {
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

pub fn barLabelWidth(cells: f32, ink: ?FtRenderer.LabelInk) f32 {
    return if (ink) |bounds| @max(cells, bounds.right - bounds.left) else cells;
}

pub fn barLabelOffset(width: f32, ink: ?FtRenderer.LabelInk) f32 {
    return if (ink) |bounds| (width - bounds.left - bounds.right) / 2 else 0;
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

pub fn layoutNativeBar(layout: *native_surface.Surface, renderer: *FtRenderer, width: f32, height: f32, widget: *const BarWidgetView, ink: []const ?FtRenderer.LabelInk) bool {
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

/// Spans may handle clicks independently, but the containing bar item owns
/// the background (e.g. the workspace switcher's icon, name, and count).
pub fn barItemOwnsPress(item_id: ?[]const u8, spans: []const bar.Segment, pressed_id: []const u8) bool {
    if (pressed_id.len == 0) return false;
    if (item_id) |id| if (std.mem.eql(u8, id, pressed_id)) return true;
    for (spans) |span| {
        if (span.id) |id| if (std.mem.eql(u8, id, pressed_id)) return true;
    }
    return false;
}

fn renderBarWidgetSurface(surface: BarSurface, renderer: *FtRenderer, app: *App, width: f32, bar_y: f32, bar_h: f32, widget: *const BarWidgetView) void {
    if (bar_h <= 0) return;
    const layout = &rt.g_native_bars[@backingInt(surface)];
    var ink: [@typeInfo(@FieldType(BarWidgetView, "items")).array.len]?FtRenderer.LabelInk = @splat(null);
    if (surface == .top) for (widget.items[0..widget.len], 0..) |*item, i| {
        if (item.kind == .segment) ink[i] = topbarButtonInk(renderer, &item.segment);
    };
    if (!layoutNativeBar(layout, renderer, width, bar_h, widget, &ink)) return;
    const cache = if (surface == .top) &rt.g_top_bar_cache else &rt.g_bottom_bar_cache;
    const default_fg = ghostty.ColorRgb{ .r = 220, .g = 220, .b = 220 };
    const press_ink = app.config.terminal_theme.foreground;
    const bar_press = if (rt.g_button_press.target) |target|
        rt.g_mouse_over_window and target == .bar and target.bar.surface == surface and rt.g_mouse_y >= bar_y and rt.g_mouse_y < bar_y + bar_h
    else
        false;
    const pressed_id = if (bar_press) rt.g_button_press.id[0..rt.g_button_press.len] else "";

    const frame = layout.bounds(1);
    const frame_x = frame.x;
    const frame_y = bar_y + frame.y;
    const frame_w = frame.width;
    const frame_h = frame.height;
    if (widget.style.bg != null or widget.style.border != null) {
        // Tint the existing background without covering its desktop material.
        // Child tab highlights and labels still use ordinary opaque UI paint.
        drawBarBackgroundWithAlphaMode(frame_x, frame_y, frame_w, frame_h, widget.style, rt.g_transparent_surface);
    }

    const content_y = frame_y + widget.layout.padding.top;
    const content_h = @max(@as(f32, 0.0), frame_h - widget.layout.padding.vertical());
    const debug_record: ?*clay_grid_debug.BarRecord = if (rt.g_grid_debug.enabled) &rt.g_grid_debug.bars[@backingInt(surface)] else null;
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
                const segment_press = bar_press and rt.g_button_press.target.?.bar.tab_id == null and
                    rt.g_mouse_x >= cursor_x and rt.g_mouse_x < cursor_x + view.style.margin.horizontal() + bg_w;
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
                    if (bar_press and rt.g_button_press.target.?.bar.tab_id != null and
                        rt.g_button_press.target.?.bar.tab_id == barTabId(app, ti) and
                        rt.g_mouse_x >= tx and rt.g_mouse_x < tx + tab_w)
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

pub const WidgetRenderCtx = struct {
    app: *App,
    renderer: *FtRenderer,
    width: f32,
    height: f32,
    base_layer: c_int,
};

pub const WidgetPreRasterCtx = struct {
    app: *App,
    renderer: *FtRenderer,
    menu_area: ?PaneBounds = null,
};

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

pub const ButtonTooltipPlacement = struct {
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

pub fn renderButtonTooltip(api: Api, state: *State, tooltip_idx: c_int, renderer: *FtRenderer, placement: ?ButtonTooltipPlacement) void {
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
    if (!rt.g_top_bar_cache.enabled) return;
    const hit = for (rt.g_top_bar_cache.hits[0..rt.g_top_bar_cache.hit_count]) |region| {
        if (region.node_id) |node_id| if (std.mem.eql(u8, id, node_id)) break region;
    } else return;
    renderButtonTooltip(api, state, tooltip_idx, renderer, .{
        .viewport = size,
        .anchor = .{ .x = hit.x, .y = rt.g_top_bar_cache.y, .width = hit.width, .height = rt.g_top_bar_cache.height },
    });
}

pub fn renderLuaWidgets(runtime: *lua_mod.Runtime) void {
    rt.g_overlay_surface_count = 0;
    rt.g_overlay_has_modal = false;
    rt.g_sidebar_bounds = null;
    const ctx = rt.g_widget_render_ctx orelse return;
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
        rt.g_sidebar_bounds = .{ .x = panel_x, .y = panel_y, .width = sidebar_width, .height = @max(0, panel_h) };
        if (rt.g_sidebar_clay.active and panel_h > 0) {
            // Clay owns background, segments, clipping and scrolling.
            const pressed = pressedClayNode(&rt.g_sidebar_clay, .{ .clay = rt.g_sidebar_clay.surface_id }, .clickable);
            drawClaySurface(&rt.g_sidebar_clay, ctx.renderer, sidebar_width, panel_h, panel_x, panel_y, true, pressed, &ctx.app.config);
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
                        if (std.mem.eql(u8, context[0..context_len], "modal")) rt.g_overlay_has_modal = true;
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
                const surface = if (rt.g_clay_surface.owner_index == overlay_index)
                    &rt.g_clay_surface
                else if (overlay_index <= rt.g_clay_overlays.items.len)
                    rt.g_clay_overlays.items[overlay_index - 1]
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
                    if (rt.g_overlay_surface_count < rt.g_overlay_surfaces.len) {
                        rt.g_overlay_surfaces[rt.g_overlay_surface_count] = surface.?;
                        rt.g_overlay_surface_count += 1;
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

pub fn preRasterizeLuaBarWidgets(runtime: *lua_mod.Runtime) void {
    const ctx = rt.g_widget_pre_raster_ctx orelse return;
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

pub fn resetBarCache(cache: *BarCache, window_width: f32, y: f32, bar_h: f32) void {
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
        if (rt.g_widget_render_ctx) |ctx| {
            const surface: ui_semantics.Surface = if (cache == &rt.g_top_bar_cache) .topbar else .bottombar;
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
    const cache = &rt.g_top_bar_cache;
    if (!cache.enabled) return null;
    for (cache.hits[0..cache.hit_count]) |hit| {
        if (hit.width > 0 and hit.node_id != null and std.mem.eql(u8, id, hit.node_id.?)) {
            return .{ .x = hit.x, .y = cache.y, .width = hit.width, .height = cache.height };
        }
    }
    return null;
}

pub fn topBarHitTest(_: *App, mouse_x: f32, mouse_y: f32, window_width: f32) BarHit {
    return hitTestBar(&rt.g_top_bar_cache, .top, mouse_x, mouse_y, window_width);
}

pub fn bottomBarHitTest(_: *App, mouse_x: f32, mouse_y: f32, window_width: f32) BarHit {
    return hitTestBar(&rt.g_bottom_bar_cache, .bottom, mouse_x, mouse_y, window_width);
}

pub fn updateBarHover(app: *App, mouse_x: f32, mouse_y: f32, window_width: f32, modifiers: u32) BarHit {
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

pub fn overlayScrollbarRatio(scrollbar: OverlayScrollbar, pointer_y: f32, grab_y: f32) f32 {
    const travel = @max(@as(f32, 0), scrollbar.height - scrollbar.thumb_height);
    if (travel == 0) return 0;
    const thumb_y = std.math.clamp(pointer_y - grab_y, scrollbar.y, scrollbar.y + travel);
    return (thumb_y - scrollbar.y) / travel;
}

pub fn emitOverlayScrollbar(app: *App, scrollbar: OverlayScrollbar, pointer_y: f32, grab_y: f32) void {
    app.emitLuaBuiltInEvent("overlay:scrollbar", .{ .overlay_scrollbar = .{
        .id = scrollbar.id,
        .ratio = overlayScrollbarRatio(scrollbar, pointer_y, grab_y),
        .index = scrollbar.stack_index,
    } });
}

pub fn cancelOverlayScrollbarDrag() void {
    rt.g_overlay_scrollbar_drag_id_len = 0;
    rt.g_overlay_scrollbar_drag_grab_y = 0;
    rt.g_overlay_scrollbar_drag_stack_index = 0;
}

pub fn scrollbarTrackRowForPosition(metrics: App.ScrollbarMetrics, pointer_y: f32, grab_offset_y: f32) u64 {
    const travel = @max(@as(f32, 0.0), metrics.track_h - metrics.thumb_h);
    if (travel <= 0 or metrics.total <= metrics.len) return 0;

    const thumb_y = std.math.clamp(pointer_y - grab_offset_y, metrics.track_y, metrics.track_y + travel);
    const ratio = (thumb_y - metrics.track_y) / travel;
    const max_top = if (metrics.total > metrics.len) metrics.total - metrics.len else 0;
    return @intFromFloat(@round(ratio * @as(f32, @floatFromInt(max_top))));
}

pub fn scrollbarHitThumb(metrics: App.ScrollbarMetrics, x: f32, y: f32) bool {
    return x >= metrics.track_x and x < metrics.track_x + metrics.track_w and y >= metrics.thumb_y and y < metrics.thumb_y + metrics.thumb_h;
}

pub fn drawScrollbar(app: *App, metrics: App.ScrollbarMetrics) void {
    const cfg = app.config.scrollbar;
    const hover = rt.g_scrollbar_hover_pane == metrics.pane;
    const active = rt.g_scrollbar_drag_pane == metrics.pane;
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

/// Draw a filled RGBA rectangle using the current sokol_gl projection.
/// Assumes the default pipeline (no texture) is active.
pub fn drawBorderRect(x: f32, y: f32, w: f32, h: f32, r: u8, g: u8, b: u8, a: u8) void {
    drawBorderRectWithAlphaMode(x, y, w, h, r, g, b, a, false);
}

pub fn backgroundTintBlend() c.sg_blend_state {
    var blend = std.mem.zeroes(c.sg_blend_state);
    blend.enabled = true;
    blend.src_factor_rgb = c.SG_BLENDFACTOR_DST_ALPHA;
    blend.dst_factor_rgb = c.SG_BLENDFACTOR_ONE_MINUS_SRC_ALPHA;
    blend.src_factor_alpha = c.SG_BLENDFACTOR_DST_ALPHA;
    blend.dst_factor_alpha = c.SG_BLENDFACTOR_ONE_MINUS_SRC_ALPHA;
    return blend;
}

pub fn rectPaintColor(r: u8, g: u8, b: u8, a: u8, preserve_alpha: bool) [4]f32 {
    const alpha = @as(f32, @floatFromInt(a)) / 255.0;
    const scale = (if (preserve_alpha) alpha else @as(f32, 1)) / 255.0;
    return .{ @as(f32, @floatFromInt(r)) * scale, @as(f32, @floatFromInt(g)) * scale, @as(f32, @floatFromInt(b)) * scale, alpha };
}

fn drawBorderRectWithAlphaMode(x: f32, y: f32, w: f32, h: f32, r: u8, g: u8, b: u8, a: u8, preserve_alpha: bool) void {
    const color = rectPaintColor(r, g, b, a, preserve_alpha);
    const pipeline = if (preserve_alpha) rt.g_background_overlay_pip else rt.g_rect_pip;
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
