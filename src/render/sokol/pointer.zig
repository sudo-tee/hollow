const rt = @import("../sokol_runtime.zig");
const ui_surfaces = @import("ui_surfaces.zig");
const win32_window = @import("win32_window.zig");

const App = rt.App;
const ClaySurface = rt.ClaySurface;
const Config = rt.Config;
const FtRenderer = rt.FtRenderer;
const LUA_GLOBALSINDEX = rt.LUA_GLOBALSINDEX;
const LayoutLeaf = rt.LayoutLeaf;
const LuaPaneSurface = rt.LuaPaneSurface;
const LuaType = rt.LuaType;
const MAX_LAYOUT_LEAVES = rt.MAX_LAYOUT_LEAVES;
const MotionCell = rt.MotionCell;
const Pane = rt.Pane;
const PaneBounds = rt.PaneBounds;
const ROW_MAP_EMPTY = rt.ROW_MAP_EMPTY;
const builtin = rt.builtin;
const c = rt.c;
const enqueueQuickSelectInput = rt.enqueueQuickSelectInput;
const fastmem = rt.fastmem;
const ghostty = rt.ghostty;
const ghosttyMods = rt.ghosttyMods;
const input = rt.input;
const io = rt.io;
const lua_mod = rt.lua_mod;
const mux_ops = rt.mux_ops;
const queueDividerRatio = rt.queueDividerRatio;
const quick_select = rt.quick_select;
const scroll = rt.scroll;
const selection_mod = rt.selection_mod;
const std = rt.std;
const ui_semantics = rt.ui_semantics;
const BarHit = ui_surfaces.BarHit;
const ButtonTooltipPlacement = ui_surfaces.ButtonTooltipPlacement;
const absoluteIndex = ui_surfaces.absoluteIndex;
const barTabId = ui_surfaces.barTabId;
const beginButtonPress = ui_surfaces.beginButtonPress;
const bottomBarHitTest = ui_surfaces.bottomBarHitTest;
const cancelOverlayScrollbarDrag = ui_surfaces.cancelOverlayScrollbarDrag;
const drawBorderRect = ui_surfaces.drawBorderRect;
const drawRectOutline = ui_surfaces.drawRectOutline;
const drawRoundedRect = ui_surfaces.drawRoundedRect;
const drawRoundedRectOutline = ui_surfaces.drawRoundedRectOutline;
const emitOverlayScrollbar = ui_surfaces.emitOverlayScrollbar;
const findOverlayScrollbar = ui_surfaces.findOverlayScrollbar;
const fitUiLabel = ui_surfaces.fitUiLabel;
const hitTestOverlay = ui_surfaces.hitTestOverlay;
const hitTestOverlayBackdrop = ui_surfaces.hitTestOverlayBackdrop;
const hitTestOverlayWheel = ui_surfaces.hitTestOverlayWheel;
const hitTestRoutableOverlayScrollbar = ui_surfaces.hitTestRoutableOverlayScrollbar;
const hitTestSessionNotice = ui_surfaces.hitTestSessionNotice;
const hitTestSidebar = ui_surfaces.hitTestSidebar;
const overlayHit = ui_surfaces.overlayHit;
const renderButtonTooltip = ui_surfaces.renderButtonTooltip;
const scrollbarHitThumb = ui_surfaces.scrollbarHitThumb;
const scrollbarTrackRowForPosition = ui_surfaces.scrollbarTrackRowForPosition;
const sidebarContains = ui_surfaces.sidebarContains;
const topBarHitTest = ui_surfaces.topBarHitTest;
const updateBarHover = ui_surfaces.updateBarHover;
const updateOverlayHover = ui_surfaces.updateOverlayHover;
const updateSidebarHover = ui_surfaces.updateSidebarHover;
const beginWindowDrag = win32_window.beginWindowDrag;
const linuxResizeDirection = win32_window.linuxResizeDirection;
const win32 = win32_window.win32;

fn paneMouseTracking(pane: *const Pane) u32 {
    const term = pane.asTerminalConst() orelse return 0;
    return term.last_mouse_tracking;
}

pub const layout_drag = @import("../layout_drag.zig");
const pane_drop = @import("../../mux/pane_drop.zig");
const dock_drop = @import("../../mux/dock_drop.zig");
const color_math = @import("../color_math.zig");
pub const PaneDragHover = struct { pane: usize, tab: usize, hot: bool };
pub const FloatingDrag = struct {
    const Grip = enum {
        move,
        left,
        right,
        bottom,
        top_left,
        top_right,
        bottom_left,
        bottom_right,

        pub fn cursor(self: Grip) c.sapp_mouse_cursor {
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

    pub fn shouldMove(self: FloatingDrag, x: f32, y: f32, scale: f32) bool {
        return !self.pill or self.moved or @max(@abs(x - self.mouse_x), @abs(y - self.mouse_y)) >= 4 * scale;
    }

    pub fn movedBounds(self: FloatingDrag, dx: f32, dy: f32) [4]f32 {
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

pub fn updateFloatingDrag(app: *App, drag: FloatingDrag, x: f32, y: f32) void {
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
    @import("../../app/session_controller.zig").setFloatingPaneBoundsById(app, pane.id, bx, by, w, h);
}

fn beginFloatingDrag(event: c.sapp_event, pane: *Pane, grip: FloatingDrag.Grip, pill_bounds: ?[4]f32) void {
    rt.g_floating_drag = .{
        .pane_id = pane.id,
        .grip = grip,
        .mouse_x = event.mouse_x,
        .mouse_y = event.mouse_y,
        .bounds = pill_bounds orelse .{ pane.floating_x, pane.floating_y, pane.floating_width, pane.floating_height },
        .pill = pill_bounds != null,
    };
    rt.g_mouse_button_down = null;
    rt.g_scrollbar_hover_pane = null;
    rt.g_terminal_pointer_mods = null;
    setMouseCursor(if (pill_bounds != null) c.SAPP_MOUSECURSOR_POINTING_HAND else grip.cursor());
    if (builtin.os.tag == .windows) {
        if (c.sapp_win32_get_hwnd()) |hwnd| _ = win32.SetCapture(@ptrCast(@constCast(hwnd)));
    }
    c.sapp_consume_event();
}

pub fn stopFloatingDrag() void {
    rt.g_floating_drag = null;
    rt.g_mouse_button_down = null;
    if (builtin.os.tag == .windows) _ = win32.ReleaseCapture();
}

pub fn layoutDragWorkspace(app: *App, drag: layout_drag.Drag) ?*@import("../../mux.zig").Workspace {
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
    rt.g_layout_drag = .{ .workspace = ws.id, .tab = tab_id, .active_tab = active.id, .pane = pane_id, .x = event.mouse_x, .y = event.mouse_y };
    rt.g_mouse_button_down = null;
    rt.g_terminal_pointer_mods = null;
    rt.g_scrollbar_hover_pane = null;
    if (pane_id != null) setMouseCursor(pane_drag_cursor);
    if (builtin.os.tag == .windows) {
        if (c.sapp_win32_get_hwnd()) |hwnd| _ = win32.SetCapture(@ptrCast(@constCast(hwnd)));
    }
    app.requestRedraw();
    c.sapp_consume_event();
}

fn stopLayoutDrag(app: *App) void {
    rt.g_layout_drag = null;
    if (builtin.os.tag == .windows) _ = win32.ReleaseCapture();
    setMouseCursor(c.SAPP_MOUSECURSOR_ARROW);
    app.requestRedraw();
}

fn layoutDragBlocked(x: f32, y: f32) bool {
    return rt.g_overlay_has_modal or hitTestOverlayWheel(x, y) != null;
}

fn topBarTabBounds(index: usize) ?ui_semantics.Bounds {
    const cache = &rt.g_top_bar_cache;
    for (cache.hits[0..cache.hit_count]) |region| {
        if (region.tab_index == index) return .{ .x = region.x, .y = cache.y, .width = region.width, .height = cache.height };
    }
    return null;
}

pub fn updateLayoutDrag(app: *App, drag: *layout_drag.Drag, x: f32, y: f32, now: i128) void {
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
        const cache = &rt.g_top_bar_cache;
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
            if (!docked and id != source.id and @import("../../mux.zig").Mux.canMovePaneToTabRoot(dest)) {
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
    const from: ?*@import("../../mux.zig").Tab = if (docked) null else source;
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

pub fn layoutDragEvent(app: *App, event: c.sapp_event) bool {
    if (rt.g_layout_drag_escape_up and event.type == c.SAPP_EVENTTYPE_KEY_UP and event.key_code == c.SAPP_KEYCODE_ESCAPE) {
        rt.g_layout_drag_escape_up = false;
        c.sapp_consume_event();
        return true;
    }
    const drag = if (rt.g_layout_drag) |*value| value else return false;
    switch (event.type) {
        c.SAPP_EVENTTYPE_MOUSE_MOVE => {
            rt.g_mouse_x = event.mouse_x;
            rt.g_mouse_y = event.mouse_y;
            drag.shift = (event.modifiers & c.SAPP_MODIFIER_SHIFT) != 0;
            setMouseCursorHidden(false);
            updateLayoutDrag(app, drag, event.mouse_x, event.mouse_y, io.nanoTimestamp());
            app.requestRedraw();
        },
        c.SAPP_EVENTTYPE_MOUSE_UP => {
            if (event.mouse_button == c.SAPP_MOUSEBUTTON_LEFT) {
                rt.g_mouse_x = event.mouse_x;
                rt.g_mouse_y = event.mouse_y;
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
                updateLayoutDrag(app, drag, rt.g_mouse_x, rt.g_mouse_y, io.nanoTimestamp());
            } else {
                if (event.type != c.SAPP_EVENTTYPE_KEY_DOWN or event.key_code != c.SAPP_KEYCODE_ESCAPE) return false;
                drag.canceled = true;
                setMouseCursor(c.SAPP_MOUSECURSOR_ARROW);
                rt.g_layout_drag_escape_up = true;
            }
            app.requestRedraw();
        },
        c.SAPP_EVENTTYPE_UNFOCUSED, c.SAPP_EVENTTYPE_ICONIFIED => {
            stopLayoutDrag(app);
            rt.g_layout_drag_escape_up = false;
            rt.g_skip_mouse_release = .left;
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
        const controls = if (rt.g_ft_renderer) |*renderer| paneControls(app, renderer, leaves) else null;
        const h = paneControlGrip(controls, leaf.pane.id) orelse dock: {
            if (mux.paneDock(leaf.pane) == null) return null;
            break :dock layout_drag.dockHandle(leaf.bounds, scale);
        };
        if (layoutDragBlocked(h.x + h.width / 2, h.y + h.height / 2)) return null;
        return .{ .pane = leaf.pane.id, .tab = tab, .hot = layout_drag.contains(h, x, y) };
    }
    return null;
}

pub fn setPaneDragHover(app: *App, hover: ?PaneDragHover) void {
    if (std.meta.eql(rt.g_pane_drag_hover, hover)) return;
    rt.g_pane_drag_hover = hover;
    app.requestRedraw();
}

pub const pane_actions = @import("../../app/context_menu.zig");
const pane_controls_mod = @import("../../ui/pane_controls.zig");
const PaneControlButton = pane_controls_mod.Button;
const pane_control_hold_ns = 500 * std.time.ns_per_ms;
const pane_control_tooltip_delay_ns = 500 * std.time.ns_per_ms;

pub const PaneControlTarget = struct { pane: usize, button: usize, value: usize };
pub const PaneControlHover = struct { pane: usize, revision: u64, button: ?usize, target: ?PaneControlTarget };
pub const PaneControlPress = struct {
    target: PaneControlTarget,
    started: i128,
    layout_generation: u32,
    revision: u64,
    lua_generation: ?u64,
    canceled: bool = false,
};

pub const PaneControls = struct {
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

    pub fn buttonIndices(self: *const PaneControls) []const u8 {
        return self.indices[self.first..self.end];
    }

    pub fn buttonAt(self: PaneControls) ?usize {
        if (!layout_drag.contains(self.rect, rt.g_mouse_x, rt.g_mouse_y)) return null;
        const indices = self.buttonIndices();
        const slot: usize = @intFromFloat((rt.g_mouse_x - self.rect.x) / self.size);
        return indices[@min(indices.len - 1, slot)];
    }

    pub fn targetAt(self: PaneControls, app: *App) ?PaneControlTarget {
        const button = self.buttonAt() orelse return null;
        return .{ .pane = self.pane, .button = button, .value = paneControlValue(app, self.pane, self.buttons[button]) orelse return null };
    }

    pub fn hover(self: PaneControls, app: *App) PaneControlHover {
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

pub fn paneControlIcon(button: *const PaneControlButton, value: ?usize) []const u8 {
    return if (paneControlToggled(button.*, value) and button.alternate_icon.len != 0) button.alternate_icon.slice() else button.icon.slice();
}

pub fn paneControlValue(app: *App, pane: usize, button: PaneControlButton) ?usize {
    return switch (button.action) {
        .builtin => |action| pane_actions.query(app, pane, action),
        .callback => if (app.lua != null) pane_actions.query(app, pane, .target) else null,
    };
}

pub fn paneControls(app: *App, renderer: *FtRenderer, leaves: []const LayoutLeaf) ?PaneControls {
    const buttons = app.config.pane_controls.items();
    if (buttons.len == 0) return null;
    if (!rt.g_mouse_over_window or !app.window_focused or rt.g_mouse_cursor_hidden or
        rt.g_pane_controls_shift or rt.g_layout_drag != null or rt.g_floating_drag != null or
        panePointerBlocked(app, rt.g_mouse_x, rt.g_mouse_y) or rt.g_overlay_has_modal or
        rt.g_menu_gesture.held != 0 or rt.g_app_right_pane != null) return null;
    var i = leaves.len;
    while (i > 0) {
        i -= 1;
        const leaf = leaves[i];
        const bounds = layout_drag.rect(leaf.bounds);
        if (!layout_drag.contains(bounds, rt.g_mouse_x, rt.g_mouse_y)) continue;
        if (leaf.header > 0 or !leaf.pane.isTerminal() or leaf.pane.id == rt.g_pane_controls_hidden) return null;
        const scale = @max(1, c.sapp_dpi_scale());
        const reveal = layout_drag.handleReveal(leaf.bounds, scale);
        if (!layout_drag.contains(reveal, rt.g_mouse_x, rt.g_mouse_y)) return null;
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
    const renderer = if (rt.g_ft_renderer) |*value| value else return null;
    var buf: [MAX_LAYOUT_LEAVES]LayoutLeaf = undefined;
    return paneControls(app, renderer, app.computeActiveLayout(&buf));
}

pub fn updatePaneControlHover(app: *App) void {
    if (rt.g_pane_controls_hidden != null) {
        const hit = if (rt.g_mouse_over_window) app.hitTestVisiblePane(rt.g_mouse_x, rt.g_mouse_y) else null;
        if (hit == null or hit.?.pane.id != rt.g_pane_controls_hidden) rt.g_pane_controls_hidden = null;
    }
    const controls = if (rt.g_mouse_button_down == null) probePaneControls(app) else null;
    const hover = if (controls) |value| value.hover(app) else null;
    if (rt.g_pane_control_press) |*press| {
        if (hover == null or hover.?.revision != press.revision or
            !std.meta.eql(hover.?.target, @as(?PaneControlTarget, press.target))) press.canceled = true;
    }
    if (setPaneControlHover(hover, io.nanoTimestamp())) app.requestRedraw();
}

pub fn setPaneControlHover(hover: ?PaneControlHover, now: i128) bool {
    if (std.meta.eql(rt.g_pane_control_hover, hover)) return false;
    rt.g_pane_control_hover = hover;
    rt.g_pane_control_tooltip_at = if (hover != null and hover.?.button != null) now + pane_control_tooltip_delay_ns else null;
    return true;
}

pub fn expirePaneControlPress(app: *App, now: i128) void {
    const press = if (rt.g_pane_control_press) |*value| value else return;
    if (press.canceled or now - press.started < pane_control_hold_ns) return;
    press.canceled = true;
    rt.g_pane_controls_hidden = press.target.pane;
    updatePaneControlHover(app);
    setTextSelectionCursor(.arrow);
}

pub fn renderPaneControls(app: *App, renderer: *FtRenderer, controls: PaneControls) void {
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
        const hot = layout_drag.contains(grip, rt.g_mouse_x, rt.g_mouse_y);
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
            const pressed = if (rt.g_pane_control_press) |press| !press.canceled else false;
            drawRoundedRect(left + scale, rect.y + scale, controls.size - 2 * scale, rect.height - 2 * scale, 3 * scale, fg.r, fg.g, fg.b, if (pressed) 75 else 40);
        }
        drawCenteredUiIcon(renderer, .{ .x = left, .y = rect.y, .width = controls.size, .height = rect.height }, paneControlIcon(button, value), fg);
    }
    c.sgl_load_default_pipeline();
}

pub const pane_control_grip_icon = "\u{eb04}"; // nf-cod-gripper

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

pub fn renderPaneControlTooltip(app: *App, renderer: *FtRenderer, controls: PaneControls, viewport: ?[2]f32) void {
    if (rt.g_pane_control_tooltip_at != null or rt.g_pane_control_press != null or
        controls.revision != app.config.pane_controls.revision) return;
    const runtime = if (app.lua) |*lua| lua else return;
    const hover = rt.g_pane_control_hover orelse return;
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
pub fn dockColor(app: *const App, scope: @import("../../mux.zig").DockScope, focused: bool) ghostty.ColorRgb {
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
    location: @import("../../mux/mux.zig").Mux.DockLocation,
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

pub const DockHeaderHover = struct { pane: usize, item: ?DockHeaderItem };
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

pub const PillTiling = struct {
    advance: f32 = 0,
    cross: f32 = 0,
    line_size: f32 = 0,

    pub fn place(self: *PillTiling, region: PaneBounds, width: f32, height: f32, position: ?Pane.PillPosition, settings: Config.FloatingPane.Pills, scale: f32) ui_semantics.Bounds {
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

pub const FloatingPill = struct {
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

    pub fn normalizedBounds(self: FloatingPill) [4]f32 {
        const area = layout_drag.rect(self.region);
        return .{ (self.rect.x - area.x) / area.width, (self.rect.y - area.y) / area.height, self.rect.width / area.width, self.rect.height / area.height };
    }
};

pub const FloatingPillHover = struct { pane_id: usize, close: bool };
pub fn setFloatingPillHover(app: *App, hover: ?FloatingPillHover) void {
    if (std.meta.eql(rt.g_floating_pill_hover, hover)) return;
    rt.g_floating_pill_hover = hover;
    app.requestRedraw();
}

pub fn pillDirectionScore(direction: @import("../../mux.zig").FocusDirection, from: ui_semantics.Bounds, to: ui_semantics.Bounds) [3]f32 {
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

pub fn pillScoreLess(a: [3]f32, b: [3]f32) bool {
    for (a, b) |left, right| {
        if (left != right) return left < right;
    }
    return false;
}

pub fn visiblePaneFromPill(direction: @import("../../mux.zig").FocusDirection, origin: ui_semantics.Bounds, leaves: []const LayoutLeaf, best: [3]f32) ?*Pane {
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
    tab: *@import("../../mux.zig").Tab,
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

pub fn floatingPillAt(app: *App, x: f32, y: f32) ?FloatingPill {
    const renderer = if (rt.g_ft_renderer) |*renderer| renderer else return null;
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

pub fn focusFloatingPill(app: *App, direction: @import("../../mux.zig").FocusDirection) bool {
    const selected = selectedFloatingPill(app);
    const renderer = if (rt.g_ft_renderer) |*value| value else return selected != null;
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

pub fn cancelPillSelection(app: *App) void {
    if (app.floating_pill_selection == null) return;
    app.floating_pill_selection = null;
    app.requestRedraw();
}

pub fn pillKeyDown(app: *App, event: c.sapp_event, key: ghostty.Key) bool {
    if (key == .tab) {
        cancelPillSelection(app);
        return false;
    }
    const index = event.key_code;
    if (index < rt.g_pill_keys.capacity() and event.key_repeat and rt.g_pill_keys.isSet(index) and app.floating_pill_selection == null) return true;
    if (key != .enter and key != .numpad_enter and key != .escape) return false;
    const pane = selectedFloatingPill(app) orelse return false;
    if (index < rt.g_pill_keys.capacity()) rt.g_pill_keys.set(index);
    cancelPillSelection(app);
    if (key != .escape) mux_ops.setFloatingMinimizedById(app, pane.id, false);
    return true;
}

pub fn renderFloatingPills(app: *App, renderer: *FtRenderer, draw: bool) void {
    const selected = selectedFloatingPill(app);
    var pills = FloatingPills.init(app) orelse return;
    const label_inset = pillLabelInset(pills.scale);
    while (pills.next(renderer)) |pill| {
        var fallback: [32]u8 = undefined;
        var cut: [256]u8 = undefined;
        const label = paneLabel(pill.pane, &fallback);
        const rect = pill.rect;
        const hover = rt.g_floating_pill_hover;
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
    const strip = @import("../../mux.zig").dockHeaderBounds(leaf) orelse return null;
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
    const renderer = if (rt.g_ft_renderer) |*r| r else return null;
    if (layoutDragBlocked(x, y) or app.hitTestDividerAt(x, y, 6.0) != null) return null;
    var buffer: [MAX_LAYOUT_LEAVES]LayoutLeaf = undefined;
    const leaves = app.computeActiveLayout(&buffer);
    var i = leaves.len;
    while (i > 0) {
        i -= 1;
        const leaf = leaves[i];
        if (layout_drag.contains(layout_drag.rect(leaf.bounds), x, y)) return null;
        const strip = @import("../../mux.zig").dockHeaderBounds(leaf) orelse continue;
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

pub fn setDockHeaderHover(app: *App, hover: ?DockHeaderHover) void {
    if (std.meta.eql(rt.g_dock_header_hover, hover)) return;
    rt.g_dock_header_hover = hover;
    app.requestRedraw();
}

/// Draw a dock's title strip, or with `draw` false only rasterize its glyphs.
pub fn renderDockHeader(app: *App, renderer: *FtRenderer, leaf: LayoutLeaf, draw: bool) void {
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
    const hover = rt.g_dock_header_hover;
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
pub fn renderDockHeaderTooltip(app: *App, renderer: *FtRenderer, leaves: []const LayoutLeaf, draw: bool) void {
    const hover = rt.g_dock_header_hover orelse return;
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

pub fn drawLayoutDrag(app: *App, renderer: *FtRenderer, leaves: []const LayoutLeaf, controls: ?PaneControls) void {
    const mux = if (app.mux) |*m| m else return;
    const ws = mux.activeWorkspace() orelse return;
    const tab = ws.active_tab orelse return;
    if (!mux_ops.canArrangeWorkspace(ws) or rt.g_overlay_has_modal) return;
    const scale = @max(1, c.sapp_dpi_scale());
    const fg = app.config.terminal_theme.foreground;
    const bg = app.config.terminal_theme.background;
    const accent = app.config.terminal_theme.palette[4];
    if (rt.g_layout_drag) |drag| {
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
        const x = rt.g_mouse_x + if (rt.g_mouse_x + offset + size <= c.sapp_widthf()) offset else -offset - size;
        const y = rt.g_mouse_y + if (rt.g_mouse_y + offset + size <= c.sapp_heightf()) offset else -offset - size;
        drawRoundedRect(x, y, size, size, 3 * scale, accent.r, accent.g, accent.b, 216);
        drawRoundedRectOutline(x, y, size, size, 3 * scale, scale, fg.r, fg.g, fg.b, 215);
        return;
    }
    const hover = rt.g_pane_drag_hover orelse return;
    if (!rt.g_mouse_over_window or tab.id != hover.tab or tab.maximized_pane != null) return;
    for (leaves) |leaf| {
        if (leaf.pane.id != hover.pane or leaf.header > 0 or leaf.bounds.width < 20) continue;
        const location = mux.paneDock(leaf.pane) orelse break;
        if (!layout_drag.contains(layout_drag.handleReveal(leaf.bounds, scale), rt.g_mouse_x, rt.g_mouse_y)) break;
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

const LuaPaneHit = struct {
    pane: *Pane,
    surface: *LuaPaneSurface,
    bounds: PaneBounds,
    id: ?[]const u8 = null,
    text_cursor: bool = false,
};

/// Pane order includes floating panes. Never look through an opaque terminal or
/// outside the pane scissor, even when a Clay node overflows its root.
pub fn luaPaneAt(leaves: []const LayoutLeaf, x: f32, y: f32) ?LuaPaneHit {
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

const LuaPanePointer = @import("../../app/lua_panes.zig").Pointer;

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
    return !rt.g_mouse_over_window or rt.g_block_all_mouse_until_up or rt.g_block_left_mouse_until_up or
        rt.g_drag_node != null or rt.g_scrollbar_drag_pane != null or rt.g_overlay_scrollbar_drag_id_len > 0 or
        rt.g_selection_pointer_active or quick_select.inputActive(app) or sidebarContains(x, y) or
        topBarHitTest(app, x, y, c.sapp_widthf()).inBar() or bottomBarHitTest(app, x, y, c.sapp_widthf()).inBar() or
        hitTestOverlayWheel(x, y) != null or (rt.g_clay_surface.active and rt.g_clay_surface.owner_index == 0) or
        floatingPillAt(app, x, y) != null;
}

pub fn luaPanePointerBlocked(app: *App, x: f32, y: f32) bool {
    return panePointerBlocked(app, x, y) or app.hitTestDividerAt(x, y, 6) != null;
}

/// Queue only pointer transitions. Re-probing after layout/overlay rendering
/// clears occluded/retired hover without waking clean panes forever.
pub fn updateLuaPaneHover(app: *App) void {
    const mux = if (app.mux) |*m| m else return;
    var hit: ?LuaPaneHit = null;
    var probed = false;
    var panes = mux.paneIterator();
    while (panes.next()) |pane| {
        const surface = pane.asLua() orelse continue;
        if (surface.ref < 0) continue;
        if (!probed) {
            probed = true;
            hit = if (luaPanePointerBlocked(app, rt.g_mouse_x, rt.g_mouse_y)) null else hitTestLuaPane(app, rt.g_mouse_x, rt.g_mouse_y);
        }
        if (hit) |target| if (target.pane == pane) {
            const x = rt.g_mouse_x - @as(f32, @floatFromInt(target.bounds.x));
            const y = rt.g_mouse_y - @as(f32, @floatFromInt(target.bounds.y));
            const same_id = if (target.id) |id| (if (surface.hovered_id) |old| std.mem.eql(u8, id, old) else false) else surface.hovered_id == null;
            if (!same_id or surface.pointer_x != x or surface.pointer_y != y) queueLuaPanePointer(app, target, .hover, x, y, .{});
            continue;
        };
        if (surface.hovered_id != null or surface.pointer_x >= 0 or surface.pointer_y >= 0) {
            queueLuaPanePointer(app, .{ .pane = pane, .surface = surface, .bounds = .{ .x = 0, .y = 0, .width = 0, .height = 0 } }, .hover, -1, -1, .{});
        }
    }
}

/// A click callback may open a modal before release. Retire the Lua gesture
/// before modal/inspector routing; terminal-origin gestures remain untouched.
pub fn takeLuaPaneRelease(event: c.sapp_event) bool {
    const button = rt.g_lua_pane_button orelse return false;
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
    rt.g_lua_pane_button = button;
    if (builtin.os.tag == .windows) {
        if (c.sapp_win32_get_hwnd()) |raw| _ = win32.SetCapture(@ptrCast(@constCast(raw)));
    }
}

fn endLuaPaneGesture() void {
    rt.g_lua_pane_button = null;
    rt.g_mouse_button_down = null;
    if (builtin.os.tag == .windows) _ = win32.ReleaseCapture();
}

pub const MenuGesture = struct {
    held: u32 = 0,
    cancelled: u32 = 0,
    /// Held buttons that were pressed inside an open menu; their release
    /// activates the row under the pointer.
    inside: u32 = 0,

    pub fn newPress(self: *MenuGesture, mask: u32) void {
        self.held &= ~mask;
        self.cancelled &= ~mask;
        self.inside &= ~mask;
    }

    pub fn takeRelease(self: *MenuGesture, mask: u32) bool {
        const owned = (self.held | self.cancelled) & mask != 0;
        self.newPress(mask);
        return owned;
    }

    /// Like `takeRelease`, but also reports whether the release should
    /// activate a menu row.
    pub fn takeActivation(self: *MenuGesture, mask: u32) struct { owned: bool, activate: bool } {
        const activate = self.held & self.inside & mask != 0;
        return .{ .owned = self.takeRelease(mask), .activate = activate };
    }

    pub fn cancel(self: *MenuGesture, mask: u32) void {
        self.cancelled |= self.held & mask;
        self.held &= ~mask;
        self.inside &= ~mask;
    }
};

pub fn clearMenuGestures() void {
    rt.g_menu_gesture.cancel(~@as(u32, 0));
    if (rt.g_app_right_pane != null) rt.g_menu_gesture.cancelled |= c.SAPP_MODIFIER_RMB;
    rt.g_app_right_pane = null;
}

pub fn menuButtonMask(button: c.sapp_mousebutton) u32 {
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

pub fn finishMenuGesture(app: *App, event: c.sapp_event) bool {
    const mask = menuButtonMask(event.mouse_button);
    const release = rt.g_menu_gesture.takeActivation(mask);
    if (release.activate) activateMenuRow(app, event.mouse_x, event.mouse_y);
    if (release.owned) return true;
    if (mask != c.SAPP_MODIFIER_RMB) return false;
    const id = rt.g_app_right_pane orelse return false;
    rt.g_app_right_pane = null;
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

pub fn menuSurfaces(app: *App) ?MenuSurfaces {
    const runtime = if (app.lua) |*lua_rt| lua_rt else return null;
    const menus = runtime.menuSurfaces() orelse return null;
    return .{ .root = menus.root, .child = menus.child };
}

fn findMenuSurface(id: f64) ?*ClaySurface {
    for (rt.g_overlay_surfaces[0..rt.g_overlay_surface_count]) |surface| {
        if (surface.surface_id == id) return surface;
    }
    return null;
}

pub const RightClickRoute = enum { legacy, app, menu, ignore };

pub fn rightClickRoute(enabled: bool, hit: bool, tracking: bool, shifted: bool) RightClickRoute {
    if (!enabled) return .legacy;
    if (!hit) return .ignore;
    return if (tracking and !shifted) .app else .menu;
}

pub fn handleMouseButton(app: *App, event: c.sapp_event, action: ghostty.MouseAction) void {
    if (action == .press) app.keyboard_navigation = false;
    rt.g_pane_controls_shift = ghosttyMods(event.modifiers) & ghostty.Mods.shift != 0;
    defer updatePaneControlHover(app);
    const button = switch (event.mouse_button) {
        c.SAPP_MOUSEBUTTON_LEFT => ghostty.MouseButton.left,
        c.SAPP_MOUSEBUTTON_RIGHT => ghostty.MouseButton.right,
        c.SAPP_MOUSEBUTTON_MIDDLE => ghostty.MouseButton.middle,
        else => null,
    };
    const releasing_overlay_scrollbar = action == .release and
        event.mouse_button == c.SAPP_MOUSEBUTTON_LEFT and
        rt.g_overlay_scrollbar_drag_id_len > 0;

    if (quick_select.inputActive(app)) {
        if (action == .press) enqueueQuickSelectInput(app, .cancel);
        c.sapp_consume_event();
        return;
    }

    const mask = menuButtonMask(event.mouse_button);
    if (action == .press) {
        if (!rt.g_block_all_mouse_until_up and (mask != c.SAPP_MODIFIER_LMB or !rt.g_block_left_mouse_until_up)) {
            if (menuSurfaces(app)) |menus| route: {
                if (menus.at(event.mouse_x, event.mouse_y)) |surface| {
                    rt.g_menu_gesture.held |= mask;
                    // Rows activate on release so press-drag-release works.
                    if (mask & (c.SAPP_MODIFIER_LMB | c.SAPP_MODIFIER_RMB) != 0) rt.g_menu_gesture.inside |= mask;
                    if (mask == c.SAPP_MODIFIER_LMB and overlayHit(surface, .clickable, event.mouse_x, event.mouse_y) == null) {
                        app.emitLuaBuiltInEvent("overlay:menu_background", .{ .overlay_node = .{ .id = "", .index = surface.owner_index } });
                    }
                } else if (mask == c.SAPP_MODIFIER_RMB) {
                    // Dismiss without copying, then route the press normally so
                    // it can reopen the menu at the new spot.
                    app.emitLuaBuiltInEvent("overlay:invalidate_menu", .none);
                    break :route;
                } else {
                    rt.g_menu_gesture.held |= mask;
                    app.emitLuaBuiltInEvent("overlay:outside", .none);
                }
                c.sapp_consume_event();
                return;
            }
        }
    }

    const previous_button = rt.g_mouse_button_down;
    if (action == .press) {
        rt.g_mouse_button_down = button;
    }

    if (builtin.os.tag == .linux and !app.config.window_titlebar_show and
        action == .press and event.mouse_button == c.SAPP_MOUSEBUTTON_LEFT)
    {
        if (linuxResizeDirection(event.mouse_x, event.mouse_y)) |direction| {
            rt.g_linux_window_resize_active = c.hollow_linux_begin_window_resize(direction);
            if (rt.g_linux_window_resize_active) return;
        }
    }

    if (rt.g_block_all_mouse_until_up) {
        c.sapp_consume_event();
        if (action == .release and event.mouse_button == c.SAPP_MOUSEBUTTON_LEFT) {
            rt.g_block_all_mouse_until_up = false;
            rt.g_block_left_mouse_until_up = false;
            rt.g_skip_mouse_release = null;
            rt.g_skip_mouse_move_frames = 0;
            rt.g_mouse_button_down = null;
        }
        return;
    }

    if (rt.g_block_left_mouse_until_up and event.mouse_button == c.SAPP_MOUSEBUTTON_LEFT) {
        c.sapp_consume_event();
        if (action == .release) {
            rt.g_block_left_mouse_until_up = false;
            rt.g_skip_mouse_release = null;
            rt.g_skip_mouse_move_frames = 0;
            rt.g_mouse_button_down = null;
        }
        return;
    }

    if (action == .release and button != null and rt.g_skip_mouse_release == button.?) {
        rt.g_skip_mouse_release = null;
        if (event.mouse_button == c.SAPP_MOUSEBUTTON_LEFT) rt.g_mouse_button_down = null;
        return;
    }

    // On left-button release always end any active drag.
    if (action == .release and event.mouse_button == c.SAPP_MOUSEBUTTON_LEFT) {
        if (rt.g_linux_window_resize_active) {
            c.hollow_linux_end_window_resize();
            rt.g_linux_window_resize_active = false;
            return;
        }
        if (rt.g_scrollbar_drag_pane != null) {
            rt.g_scrollbar_drag_pane = null;
            rt.g_scrollbar_drag_metrics = null;
            rt.g_scrollbar_drag_grab_y = 0.0;
        }
        cancelOverlayScrollbarDrag();
        if (rt.g_selection_pointer_active) {
            rt.g_selection_pointer_active = false;
            rt.g_selection_pointer_pane = null;
            rt.g_mouse_button_down = null;
            if (builtin.os.tag == .windows) _ = win32.ReleaseCapture();
            _ = app.enqueueMouse(.selection_end);
            // Restore hover at the release point even if the mouse stops here.
            if (rt.g_mouse_over_window) rt.g_pending_mouse_move = event;
            return;
        }
        if (rt.g_drag_node) |node| {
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
            for (&rt.g_pane_caches) |*slot| {
                if (slot.*) |*entry| {
                    entry.force_full_frames = 3;
                    entry.stable_after_resize = false;
                    entry.needs_clear = true;
                    entry.pty_burst_active = false;
                    @memset(&entry.row_map_keys, ROW_MAP_EMPTY);
                    @memset(&entry.row_map_vals, 0);
                }
            }
            rt.g_frames_since_drag_release = 0;
            std.log.info("drag_release: reset all pane caches, g_frames_since_drag_release=0", .{});
        }
        rt.g_drag_node = null;
        if (builtin.os.tag == .windows) _ = win32.ReleaseCapture();
        if (releasing_overlay_scrollbar) {
            rt.g_mouse_button_down = null;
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
                rt.g_menu_gesture.held |= mask;
                rt.g_mouse_button_down = previous_button;
                c.sapp_consume_event();
            }
            return;
        }
        if (action == .press and event.mouse_button == c.SAPP_MOUSEBUTTON_LEFT) {
            if (bar_hit.surface == .top and bar_hit.close_tab_index == null and !layoutDragBlocked(event.mouse_x, event.mouse_y) and ghosttyMods(event.modifiers) == 0) {
                if (bar_hit.tab_index) |index| if (barTabId(app, index)) |id| {
                    beginLayoutDrag(app, event, id, null);
                    if (rt.g_layout_drag != null) return;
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
                        rt.g_menu_gesture.held |= mask;
                        rt.g_mouse_button_down = null;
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
            rt.g_block_left_mouse_until_up = true;
            rt.g_mouse_button_down = null;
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
            if (id.len > rt.g_overlay_scrollbar_drag_id.len) return;
            rt.g_overlay_scrollbar_drag_id_len = id.len;
            fastmem.copy(u8, rt.g_overlay_scrollbar_drag_id[0..id.len], id);
            rt.g_overlay_scrollbar_drag_stack_index = scrollbar.stack_index;
            const on_thumb = event.mouse_y >= scrollbar.thumb_y and event.mouse_y < scrollbar.thumb_y + scrollbar.thumb_height;
            rt.g_overlay_scrollbar_drag_grab_y = if (on_thumb) event.mouse_y - scrollbar.thumb_y else scrollbar.thumb_height * 0.5;
            if (builtin.os.tag == .windows) {
                const hwnd_raw = c.sapp_win32_get_hwnd() orelse null;
                if (hwnd_raw) |raw| {
                    const hwnd: win32.HWND = @ptrCast(@constCast(raw));
                    _ = win32.SetCapture(hwnd);
                }
            }
            emitOverlayScrollbar(app, scrollbar, event.mouse_y, rt.g_overlay_scrollbar_drag_grab_y);
            return;
        }
        if (hitTestOverlay(event.mouse_x, event.mouse_y)) |hit| {
            if (!hit.text_cursor) {
                for (rt.g_overlay_surfaces[0..rt.g_overlay_surface_count]) |surface| {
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
            rt.g_block_left_mouse_until_up = true;
            rt.g_mouse_button_down = null;
            c.sapp_consume_event();
            return;
        }
    }

    // The sidebar panel is opaque: presses on it never reach the terminal.
    if (action == .press and sidebarContains(event.mouse_x, event.mouse_y)) {
        if (mask == c.SAPP_MODIFIER_RMB and app.config.terminal_menu) {
            rt.g_menu_gesture.held |= mask;
            rt.g_mouse_button_down = previous_button;
        }
        if (event.mouse_button == c.SAPP_MOUSEBUTTON_LEFT) {
            if (hitTestSidebar(event.mouse_x, event.mouse_y)) |id| {
                beginButtonPress(app, .{ .clay = rt.g_sidebar_clay.surface_id }, id);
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
                if (rt.g_floating_pill_hover) |hover| {
                    if (hover.pane_id == pill.pane.id and layout_drag.contains(pill.closeBounds(@max(1, c.sapp_dpi_scale())), event.mouse_x, event.mouse_y)) {
                        if (app.enqueueMouse(.{ .close_minimized_frame = pill.pane.id })) setFloatingPillHover(app, null);
                        rt.g_block_left_mouse_until_up = true;
                        rt.g_mouse_button_down = null;
                        c.sapp_consume_event();
                        return;
                    }
                }
                setFloatingPillHover(app, null);
                beginFloatingDrag(event, pill.pane, .move, pill.normalizedBounds());
            } else {
                rt.g_menu_gesture.held |= mask;
                rt.g_mouse_button_down = previous_button;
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
                rt.g_mouse_button_down = previous_button;
                rt.g_menu_gesture.held |= mask;
                if (route == .menu)
                    app.emitLuaBuiltInEvent("term:context_menu", .{ .terminal_menu = .{ .pane_id = pane.?.id, .x = event.mouse_x, .y = event.mouse_y } });
                c.sapp_consume_event();
                return;
            },
            .app => {
                rt.g_mouse_button_down = previous_button;
                if (app.enqueueMouse(.{ .button = .{
                    .action = action,
                    .button = .right,
                    .x = event.mouse_x,
                    .y = event.mouse_y,
                    .mods = mods,
                    .pane_id = pane.?.id,
                } })) {
                    rt.g_app_right_pane = pane.?.id;
                } else {
                    rt.g_menu_gesture.held |= mask;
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
            if (rt.g_pane_control_hover) |hover| controls: {
                const controls = probePaneControls(app) orelse break :controls;
                if (controls.pane != hover.pane or controls.revision != hover.revision) break :controls;
                if (controls.buttonAt() == null) break :controls;
                if (controls.targetAt(app)) |target| {
                    rt.g_pane_control_press = .{
                        .target = target,
                        .started = io.nanoTimestamp(),
                        .layout_generation = app.currentLayoutGeneration(),
                        .revision = controls.revision,
                        .lua_generation = if (app.lua) |runtime| runtime.generation else null,
                    };
                } else {
                    rt.g_block_left_mouse_until_up = true;
                }
                rt.g_mouse_button_down = null;
                app.requestRedraw();
                c.sapp_consume_event();
                return;
            }
        }
        if (ghosttyMods(event.modifiers) == 0) {
            if (paneDragHoverAt(app, event.mouse_x, event.mouse_y)) |hit| {
                if (hit.hot) {
                    beginLayoutDrag(app, event, hit.tab, hit.pane);
                    if (rt.g_layout_drag != null) return;
                }
            }
        }
        if (floatingGrip(app, event.mouse_x, event.mouse_y)) |hit| {
            beginFloatingDrag(event, hit.pane, hit.grip, null);
            return;
        }
        if (dockHeaderAt(app, event.mouse_x, event.mouse_y)) |header| {
            c.sapp_consume_event();
            rt.g_mouse_button_down = null;
            if (header.buttonAt(event.mouse_x)) |item| {
                rt.g_block_left_mouse_until_up = true;
                rt.g_skip_mouse_release = .left;
                setDockHeaderHover(app, null);
                runDockHeaderAction(app, &header, item);
                return;
            }
            mux_ops.focusPaneById(app, header.pane.id);
            if (app.mux.?.activeTab()) |tab| beginLayoutDrag(app, event, tab.id, header.pane.id);
            if (rt.g_layout_drag == null) rt.g_block_left_mouse_until_up = true;
            return;
        }
        const mods = ghosttyMods(event.modifiers);
        if (app.hitTestPane(event.mouse_x, event.mouse_y)) |_| {
            const wants_shift_click_link = app.config.hyperlinks.enabled and
                (!app.config.hyperlinks.shift_click_only or (mods & ghostty.Mods.shift) != 0);
            if (wants_shift_click_link) {
                if (input.hoveredHyperlinkAtPointer(app)) |hovered_link| {
                    c.sapp_consume_event();
                    rt.g_block_all_mouse_until_up = true;
                    rt.g_block_left_mouse_until_up = true;
                    rt.g_skip_mouse_release = .left;
                    rt.g_skip_mouse_move_frames = 8;
                    rt.g_mouse_button_down = null;
                    _ = app.enqueueMouse(.{ .open_hyperlink = .{ .pane = hovered_link.pane, .point = hovered_link.point, .mods = mods } });
                    return;
                }
            }
        }

        if (app.hitTestScrollbar(event.mouse_x, event.mouse_y)) |metrics| {
            rt.g_scrollbar_hover_pane = metrics.pane;
            if (scrollbarHitThumb(metrics, event.mouse_x, event.mouse_y)) {
                rt.g_scrollbar_drag_pane = metrics.pane;
                rt.g_scrollbar_drag_metrics = metrics;
                rt.g_scrollbar_drag_grab_y = event.mouse_y - metrics.thumb_y;
            } else {
                if (app.config.scrollbar.jump_to_click) {
                    const jump_grab_y = metrics.thumb_h * 0.5;
                    const target_row = scrollbarTrackRowForPosition(metrics, event.mouse_y, jump_grab_y);
                    _ = app.enqueueMouse(.{ .scroll_pane_target = .{
                        .pane = metrics.pane,
                        .top_row = target_row,
                    } });
                    rt.g_scrollbar_drag_pane = metrics.pane;
                    rt.g_scrollbar_drag_metrics = metrics;
                    rt.g_scrollbar_drag_grab_y = jump_grab_y;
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
            rt.g_drag_node = hit.node;
            rt.g_drag_direction = hit.node.direction;
            rt.g_drag_bounds = hit.bounds;
            rt.g_drag_grab_offset = switch (rt.g_drag_direction) {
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
                const dt_ms = now_ms -| rt.g_last_click_time_ms;
                const dx = event.mouse_x - rt.g_last_click_x;
                const dy = event.mouse_y - rt.g_last_click_y;
                const same_spot = dx * dx + dy * dy < 16.0; // within ~4 px radius
                if (dt_ms < 500 and same_spot) {
                    rt.g_click_count += 1;
                } else {
                    rt.g_click_count = 1;
                }
                rt.g_last_click_time_ms = now_ms;
                rt.g_last_click_x = event.mouse_x;
                rt.g_last_click_y = event.mouse_y;

                rt.g_selection_pointer_active = true;
                rt.g_selection_pointer_pane = hit.pane;
                rt.g_terminal_pointer_mods = null;
                setMouseCursorHidden(false);
                setTextSelectionCursor(.ibeam);
                if (rt.g_click_count >= 3) {
                    _ = app.enqueueMouse(.{ .selection_begin_line = .{
                        .pane = hit.pane,
                        .point = point,
                    } });
                } else if (rt.g_click_count == 2) {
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
        rt.g_mouse_button_down = null;
    }
}

pub fn handleMouseMove(app: *App, event: c.sapp_event) void {
    var pane_hover: ?PaneDragHover = null;
    defer setPaneDragHover(app, pane_hover);
    var pill_hover: ?FloatingPillHover = null;
    defer setFloatingPillHover(app, pill_hover);
    rt.g_mouse_over_window = true;
    rt.g_mouse_x = event.mouse_x;
    rt.g_mouse_y = event.mouse_y;
    if (rt.g_button_press.target != null) app.requestRedraw();
    rt.g_terminal_pointer_mods = null;
    defer updateLuaPaneHover(app);
    setMouseCursorHidden(false);
    rt.g_pane_controls_shift = ghosttyMods(event.modifiers) & ghostty.Mods.shift != 0;
    updatePaneControlHover(app);
    if (rt.g_pane_control_press != null) {
        setTextSelectionCursor(if (rt.g_pane_control_hover != null and rt.g_pane_control_hover.?.target != null) .hand else .arrow);
        return;
    }
    if (rt.g_linux_window_resize_active) {
        c.hollow_linux_update_window_resize();
        return;
    }
    if (rt.g_block_all_mouse_until_up) {
        return;
    }

    if (rt.g_block_left_mouse_until_up) {
        return;
    }

    if (rt.g_skip_mouse_move_frames > 0) {
        rt.g_skip_mouse_move_frames -= 1;
        return;
    }

    // The selection owns the pointer until button-up, including over links,
    // overlays and dividers. Clamp motion to the pane where the drag started.
    if (rt.g_selection_pointer_active) {
        setTextSelectionCursor(.ibeam);
        if (rt.g_selection_pointer_pane) |pane| {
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
                if (rt.g_last_motion_cell == null or !std.meta.eql(rt.g_last_motion_cell.?, motion)) {
                    if (app.enqueueMouse(.{ .selection_update = .{ .pane = pane, .point = point } })) {
                        rt.g_last_motion_cell = motion;
                        rt.g_motion_outside_terminal = false;
                    }
                }
            }
        }
        return;
    }

    if (rt.g_lua_pane_button != null) {
        setTextSelectionCursor(.arrow);
        return;
    }

    if (builtin.os.tag == .linux) {
        rt.g_menu_gesture.cancel(~event.modifiers);
        if (rt.g_app_right_pane != null and event.modifiers & c.SAPP_MODIFIER_RMB == 0) {
            rt.g_app_right_pane = null;
            rt.g_menu_gesture.cancelled |= c.SAPP_MODIFIER_RMB;
        }
    }
    if (rt.g_app_right_pane) |id| {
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
    if (rt.g_menu_gesture.held != 0 and rt.g_mouse_button_down == null) {
        app.requestRedraw();
        updateOverlayHover(app, event.mouse_x, event.mouse_y);
        setTextSelectionCursor(.arrow);
        return;
    }

    if (rt.g_scrollbar_drag_pane) |pane| {
        const metrics = if (scroll.scrollbarMetricsForPane(app, pane)) |m| m else blk: {
            rt.g_scrollbar_drag_pane = null;
            rt.g_scrollbar_drag_metrics = null;
            rt.g_scrollbar_drag_grab_y = 0.0;
            break :blk null;
        };
        if (metrics) |scroll_metrics| {
            rt.g_scrollbar_drag_metrics = scroll_metrics;
            rt.g_scrollbar_hover_pane = pane;
            const target_row = scrollbarTrackRowForPosition(scroll_metrics, event.mouse_y, rt.g_scrollbar_drag_grab_y);
            _ = app.enqueueMouse(.{ .scroll_pane_target = .{
                .pane = pane,
                .top_row = target_row,
            } });
            setMouseCursor(c.SAPP_MOUSECURSOR_ARROW);
            return;
        }
    }

    if (rt.g_scrollbar_drag_metrics) |metrics| {
        rt.g_scrollbar_hover_pane = metrics.pane;
    }

    if (rt.g_overlay_scrollbar_drag_id_len > 0) {
        const id = rt.g_overlay_scrollbar_drag_id[0..rt.g_overlay_scrollbar_drag_id_len];
        if (findOverlayScrollbar(id, rt.g_overlay_scrollbar_drag_stack_index)) |scrollbar| {
            emitOverlayScrollbar(app, scrollbar, event.mouse_y, rt.g_overlay_scrollbar_drag_grab_y);
            setMouseCursor(c.SAPP_MOUSECURSOR_ARROW);
            return;
        }
        cancelOverlayScrollbarDrag();
    }

    // If we are currently dragging a divider, update the split ratio and skip
    // forwarding the event to the terminal (the cursor is a resize cursor, not
    // a text cursor).
    if (rt.g_drag_node) |node| {
        // Validate that the cached node pointer is still part of the active
        // split tree.  Tree mutations (pane close, tab switch) can free the
        // node, leaving g_drag_node dangling.
        if (!app.isSplitNodeValid(node)) {
            std.log.info("divider drag cancelled: node={x} no longer in tree", .{@intFromPtr(node)});
            rt.g_drag_node = null;
        } else {
            queueDividerRatio(app, node, event.mouse_x, event.mouse_y, false);
            // Keep the resize cursor active while dragging.
            setMouseCursor(switch (rt.g_drag_direction) {
                .vertical => c.SAPP_MOUSECURSOR_RESIZE_EW,
                .horizontal => c.SAPP_MOUSECURSOR_RESIZE_NS,
            });
            return;
        }
    }

    const bar_hit = updateBarHover(app, event.mouse_x, event.mouse_y, c.sapp_widthf(), event.modifiers);
    if (bar_hit.inBar()) {
        updateSidebarHover(app, event.mouse_x, event.mouse_y, event.modifiers, true);
        rt.g_scrollbar_hover_pane = null;
        setTextSelectionCursor(.arrow);
        return;
    }

    updateOverlayHover(app, event.mouse_x, event.mouse_y);
    const overlay_scrollbar = hitTestRoutableOverlayScrollbar(event.mouse_x, event.mouse_y) != null;
    const overlay_hit = if (overlay_scrollbar) null else hitTestOverlay(event.mouse_x, event.mouse_y);
    if (overlay_scrollbar or overlay_hit != null) {
        updateSidebarHover(app, event.mouse_x, event.mouse_y, event.modifiers, true);
        rt.g_scrollbar_hover_pane = null;
        setTextSelectionCursor(if (overlay_hit) |hit| (if (hit.text_cursor) .ibeam else .hand) else .arrow);
        return;
    }

    updateSidebarHover(app, event.mouse_x, event.mouse_y, event.modifiers, false);
    // Drags that started in a pane keep updating across the sidebar.
    if (rt.g_mouse_button_down == null and sidebarContains(event.mouse_x, event.mouse_y)) {
        rt.g_scrollbar_hover_pane = null;
        setTextSelectionCursor(.arrow);
        return;
    }

    if (rt.g_mouse_button_down == null) {
        if (floatingPillAt(app, event.mouse_x, event.mouse_y)) |pill| {
            const close = pill.closeBounds(@max(1, c.sapp_dpi_scale()));
            pill_hover = .{ .pane_id = pill.pane.id, .close = layout_drag.contains(close, event.mouse_x, event.mouse_y) };
            rt.g_scrollbar_hover_pane = null;
            setDockHeaderHover(app, null);
            setTextSelectionCursor(.hand);
            return;
        }
        if (ghosttyMods(event.modifiers) == 0) {
            pane_hover = paneDragHoverAt(app, event.mouse_x, event.mouse_y);
            if (pane_hover) |hover| if (hover.hot) {
                rt.g_scrollbar_hover_pane = null;
                setDockHeaderHover(app, null);
                setMouseCursor(pane_drag_cursor);
                return;
            };
        }
        if (rt.g_pane_control_hover != null and rt.g_pane_control_hover.?.button != null) {
            rt.g_scrollbar_hover_pane = null;
            setDockHeaderHover(app, null);
            setTextSelectionCursor(if (rt.g_pane_control_hover.?.target != null) .hand else .arrow);
            return;
        }
        if (floatingGrip(app, event.mouse_x, event.mouse_y)) |hit| {
            rt.g_scrollbar_hover_pane = null;
            setMouseCursor(hit.grip.cursor());
            return;
        }
        if (dockHeaderAt(app, event.mouse_x, event.mouse_y)) |header| {
            const item = header.buttonAt(event.mouse_x);
            setDockHeaderHover(app, .{ .pane = header.pane.id, .item = item });
            rt.g_scrollbar_hover_pane = null;
            setMouseCursor(if (item != null) c.SAPP_MOUSECURSOR_POINTING_HAND else pane_drag_cursor);
            return;
        }
        setDockHeaderHover(app, null);
    }
    if (app.hitTestScrollbar(event.mouse_x, event.mouse_y)) |scrollbar_hit| {
        rt.g_scrollbar_hover_pane = scrollbar_hit.pane;
        setTextSelectionCursor(.arrow);
        return;
    }
    rt.g_scrollbar_hover_pane = null;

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
            rt.g_terminal_pointer_mods = ghosttyMods(event.modifiers);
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
            .held_button = rt.g_mouse_button_down,
            .mods = mods,
            .tracking = paneMouseTracking(hit.pane),
            .layout_generation = app.currentLayoutGeneration(),
        };
        if (app.enqueueMouse(.{ .motion = .{
            .held_button = rt.g_mouse_button_down,
            .x = event.mouse_x,
            .y = event.mouse_y,
            .mods = mods,
        } })) {
            rt.g_last_motion_cell = motion;
            rt.g_motion_outside_terminal = false;
        }
    } else if (!rt.g_motion_outside_terminal) {
        if (app.enqueueMouse(.{ .motion = .{
            .held_button = rt.g_mouse_button_down,
            .x = event.mouse_x,
            .y = event.mouse_y,
            .mods = mods,
        } })) {
            rt.g_last_motion_cell = null;
            rt.g_motion_outside_terminal = true;
        }
    }
}

pub fn handleScroll(app: *App, event: c.sapp_event) void {
    app.keyboard_navigation = false;
    if (rt.g_block_all_mouse_until_up) {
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
        if (rt.g_sidebar_clay.active) rt.g_sidebar_clay.scroll_y += event.scroll_y;
        c.sapp_consume_event();
        return;
    }

    if (rt.g_scrollbar_drag_pane != null) return;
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

pub fn terminalMouseSelectsText(mods: u32, tracking: u32) bool {
    const primary = if (builtin.os.tag == .macos) ghostty.Mods.super else ghostty.Mods.ctrl;
    return tracking == 0 or (mods & (ghostty.Mods.shift | primary)) != 0;
}

pub fn updateTerminalPointerCursor(app: *App) void {
    const mods = rt.g_terminal_pointer_mods orelse return;
    if (!rt.g_mouse_over_window or rt.g_selection_pointer_active or (rt.g_clay_surface.active and rt.g_clay_surface.owner_index == 0)) return;
    const hit = app.hitTestPane(rt.g_mouse_x, rt.g_mouse_y) orelse return setTextSelectionCursor(.arrow);
    const link = app.config.hyperlinks.enabled and
        app.pointer_x == rt.g_mouse_x and app.pointer_y == rt.g_mouse_y and
        input.hoveredHyperlinkAtPointer(app) != null;
    setTextSelectionCursor(if (link) .hand else if (terminalMouseSelectsText(mods, paneMouseTracking(hit.pane))) .ibeam else .arrow);
}

const SelectionCursor = enum {
    arrow,
    ibeam,
    hand,
};

pub fn setMouseCursorHidden(hidden: bool) void {
    if (rt.g_mouse_cursor_hidden == hidden) return;
    rt.g_mouse_cursor_hidden = hidden;
    c.sapp_show_mouse(!hidden);
}

pub fn setMouseCursor(cursor: c.sapp_mouse_cursor) void {
    if (rt.g_current_mouse_cursor == cursor) return;
    rt.g_current_mouse_cursor = cursor;
    c.sapp_set_mouse_cursor(cursor);
}

pub fn setTextSelectionCursor(cursor: SelectionCursor) void {
    setMouseCursor(switch (cursor) {
        .arrow => c.SAPP_MOUSECURSOR_ARROW,
        .ibeam => c.SAPP_MOUSECURSOR_IBEAM,
        .hand => c.SAPP_MOUSECURSOR_POINTING_HAND,
    });
}
