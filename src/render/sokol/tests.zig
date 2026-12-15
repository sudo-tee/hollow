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
const Pane = rt.Pane;
const PaneBounds = rt.PaneBounds;
const PendingKeyDown = rt.PendingKeyDown;
const activeShaderAnimation = rt.activeShaderAnimation;
const altGrAdjustedModsFor = rt.altGrAdjustedModsFor;
const bar = rt.bar;
const builtin = rt.builtin;
const c = rt.c;
const clay = rt.clay;
const ghostty = rt.ghostty;
const isWindowCloseChord = rt.isWindowCloseChord;
const lua_mod = rt.lua_mod;
const mapKey = rt.mapKey;
const std = rt.std;
const ui_semantics = rt.ui_semantics;
const FloatingDrag = pointer_mod.FloatingDrag;
const FloatingPill = pointer_mod.FloatingPill;
const MenuGesture = pointer_mod.MenuGesture;
const PillTiling = pointer_mod.PillTiling;
const RightClickRoute = pointer_mod.RightClickRoute;
const layout_drag = pointer_mod.layout_drag;
const luaPaneAt = pointer_mod.luaPaneAt;
const pillDirectionScore = pointer_mod.pillDirectionScore;
const pillKeyDown = pointer_mod.pillKeyDown;
const pillScoreLess = pointer_mod.pillScoreLess;
const rightClickRoute = pointer_mod.rightClickRoute;
const takeLuaPaneRelease = pointer_mod.takeLuaPaneRelease;
const terminalMouseSelectsText = pointer_mod.terminalMouseSelectsText;
const visiblePaneFromPill = pointer_mod.visiblePaneFromPill;
const BarHit = ui_surfaces.BarHit;
const BarTabView = ui_surfaces.BarTabView;
const BarWidgetView = ui_surfaces.BarWidgetView;
const ButtonPress = ui_surfaces.ButtonPress;
const ButtonPressTarget = ui_surfaces.ButtonPressTarget;
const backgroundTintBlend = ui_surfaces.backgroundTintBlend;
const barItemOwnsPress = ui_surfaces.barItemOwnsPress;
const barLabelOffset = ui_surfaces.barLabelOffset;
const barLabelWidth = ui_surfaces.barLabelWidth;
const countCodepoints = ui_surfaces.countCodepoints;
const findOverlayScrollbar = ui_surfaces.findOverlayScrollbar;
const fitTabLabel = ui_surfaces.fitTabLabel;
const fitTabSegments = ui_surfaces.fitTabSegments;
const hitTestOverlay = ui_surfaces.hitTestOverlay;
const hitTestOverlayBackdrop = ui_surfaces.hitTestOverlayBackdrop;
const hitTestOverlayWheel = ui_surfaces.hitTestOverlayWheel;
const hitTestRoutableOverlayScrollbar = ui_surfaces.hitTestRoutableOverlayScrollbar;
const hitTestSidebar = ui_surfaces.hitTestSidebar;
const layoutLocalId = ui_surfaces.layoutLocalId;
const layoutNativeBar = ui_surfaces.layoutNativeBar;
const native_surface = ui_surfaces.native_surface;
const overlayScrollbarRatio = ui_surfaces.overlayScrollbarRatio;
const prepareLowerClayOverlays = ui_surfaces.prepareLowerClayOverlays;
const rectPaintColor = ui_surfaces.rectPaintColor;
const resetBarTabView = ui_surfaces.resetBarTabView;
const resolvedTabPaint = ui_surfaces.resolvedTabPaint;
const sidebarContains = ui_surfaces.sidebarContains;
const takeCodepoints = ui_surfaces.takeCodepoints;
const takeTrailingCodepoints = ui_surfaces.takeTrailingCodepoints;
const ChromeRect = win32_window.ChromeRect;
const clampMaximizedClientRect = win32_window.clampMaximizedClientRect;
const nativeCaptionColor = win32_window.nativeCaptionColor;
const resolveCustomChromeHit = win32_window.resolveCustomChromeHit;

test "stacked Clay overlays retain separate trees and pre-rasterize every surface" {
    var cfg = @import("../../config.zig").Config.init(std.testing.allocator);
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
        for (rt.g_clay_overlays.items) |surface| {
            surface.deinit();
            std.heap.page_allocator.destroy(surface);
        }
        rt.g_clay_overlays.deinit(std.heap.page_allocator);
        rt.g_clay_overlays = .empty;
        rt.g_clay_surface.deinit();
        rt.g_clay_surface = .{};
    }
    const top = runtime.context.api.get_top(runtime.state);
    rt.g_clay_surface.prepare(&runtime, &renderer, 400, 300);
    prepareLowerClayOverlays(&runtime, &renderer, 400, 300);
    try std.testing.expect(renderer.modal and renderer.toast);
    try std.testing.expectEqual(top, runtime.context.api.get_top(runtime.state));
    try std.testing.expectEqual(@as(usize, 1), rt.g_clay_overlays.items.len);
    const lower = rt.g_clay_overlays.items[0];
    try std.testing.expect(lower.active and rt.g_clay_surface.active);
    try std.testing.expect(lower.context != rt.g_clay_surface.context);
    try std.testing.expectEqual(@as(usize, 1), lower.owner_index);
    try std.testing.expectEqual(@as(usize, 2), rt.g_clay_surface.owner_index);
    try std.testing.expectEqualStrings("modal", lower.nodes[0].text.chars[0..5]);
    try std.testing.expectEqualStrings("toast", rt.g_clay_surface.nodes[0].text.chars[0..5]);
    try std.testing.expect(lower.layout(400, 300, 10, 20, 0).length > 0);
    try std.testing.expect(rt.g_clay_surface.layout(400, 300, 10, 20, 0).length > 0);
    try runtime.runString("assert(hollow.ui._layout_owner == 2)");
}

test "sidebar semantic ids drop the layout surface namespace" {
    try std.testing.expectEqualStrings("row:one", layoutLocalId("layout:12:row:one"));
    try std.testing.expectEqualStrings("plain", layoutLocalId("plain"));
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
    try std.testing.expect(!rt.g_pill_keys.isSet(c.SAPP_KEYCODE_TAB));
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

test "sidebar Clay hit testing rejects points outside the edge rectangle" {
    const previous_bounds = rt.g_sidebar_bounds;
    const previous_active = rt.g_sidebar_clay.active;
    defer {
        rt.g_sidebar_bounds = previous_bounds;
        rt.g_sidebar_clay.active = previous_active;
    }
    rt.g_sidebar_clay.active = false;
    rt.g_sidebar_bounds = .{ .x = 0, .y = 20, .width = 100, .height = 50 };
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
    rt.g_overlay_surfaces[0] = &lower;
    rt.g_overlay_surfaces[1] = &upper;
    rt.g_overlay_surface_count = 2;
    defer rt.g_overlay_surface_count = 0;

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

test "bar button centers visible ink and reserves room for wide icons" {
    const narrow: FtRenderer.LabelInk = .{ .left = 4, .right = 10 };
    const wide: FtRenderer.LabelInk = .{ .left = 2, .right = 17 };
    try std.testing.expectEqual(@as(f32, 10), barLabelWidth(10, narrow));
    try std.testing.expectEqual(@as(f32, -2), barLabelOffset(10, narrow));
    try std.testing.expectEqual(@as(f32, 15), barLabelWidth(10, wide));
    try std.testing.expectEqual(@as(f32, -2), barLabelOffset(15, wide));
    try std.testing.expectEqual(@as(f32, 0), barLabelOffset(10, null));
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

test "native caption releases its solid tint for system backdrops and restores the theme" {
    const theme = ghostty.ColorRgb{ .r = 0x24, .g = 0x20, .b = 0x38 };
    try std.testing.expectEqual(@as(u32, 0x00382024), nativeCaptionColor(theme, false));
    try std.testing.expectEqual(@as(u32, 0xFFFFFFFF), nativeCaptionColor(theme, true));
    try std.testing.expectEqual(@as(u32, 0x00382024), nativeCaptionColor(theme, false));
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

test "Lua gesture release retires before modal routing without stealing terminal releases" {
    const old_lua = rt.g_lua_pane_button;
    const old_button = rt.g_mouse_button_down;
    defer {
        rt.g_lua_pane_button = old_lua;
        rt.g_mouse_button_down = old_button;
    }
    var event = std.mem.zeroes(c.sapp_event);
    event.type = c.SAPP_EVENTTYPE_MOUSE_UP;
    event.mouse_button = c.SAPP_MOUSEBUTTON_LEFT;
    rt.g_mouse_button_down = .left;
    rt.g_lua_pane_button = null;
    try std.testing.expect(!takeLuaPaneRelease(event));
    try std.testing.expect(rt.g_mouse_button_down == .left);
    rt.g_lua_pane_button = .left;
    event.mouse_button = c.SAPP_MOUSEBUTTON_RIGHT;
    try std.testing.expect(!takeLuaPaneRelease(event));
    event.mouse_button = c.SAPP_MOUSEBUTTON_LEFT;
    try std.testing.expect(takeLuaPaneRelease(event));
    try std.testing.expect(rt.g_lua_pane_button == null and rt.g_mouse_button_down == null);
    rt.g_lua_pane_button = .left;
    event.type = c.SAPP_EVENTTYPE_UNFOCUSED;
    try std.testing.expect(!takeLuaPaneRelease(event));
    try std.testing.expect(rt.g_lua_pane_button == null);

    // A release lost outside the window must not stick the gesture.
    rt.g_lua_pane_button = .left;
    event.type = c.SAPP_EVENTTYPE_MOUSE_MOVE;
    event.modifiers = c.SAPP_MODIFIER_LMB;
    try std.testing.expect(!takeLuaPaneRelease(event));
    try std.testing.expect(rt.g_lua_pane_button == .left);
    event.modifiers = 0;
    try std.testing.expect(!takeLuaPaneRelease(event));
    try std.testing.expect((rt.g_lua_pane_button == null) == (builtin.os.tag == .linux));
    rt.g_lua_pane_button = .left;
    event.type = c.SAPP_EVENTTYPE_MOUSE_DOWN;
    event.mouse_button = c.SAPP_MOUSEBUTTON_LEFT;
    event.modifiers = c.SAPP_MODIFIER_LMB;
    try std.testing.expect(!takeLuaPaneRelease(event));
    try std.testing.expect(rt.g_lua_pane_button == null);
    rt.g_lua_pane_button = .left;
    event.mouse_button = c.SAPP_MOUSEBUTTON_RIGHT;
    event.modifiers = c.SAPP_MODIFIER_LMB | c.SAPP_MODIFIER_RMB;
    try std.testing.expect(!takeLuaPaneRelease(event));
    try std.testing.expect(rt.g_lua_pane_button == .left);
}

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

test "right click routes on tracking and shift, independent of terminal selection" {
    for ([_]bool{ false, true }) |tracking| {
        for ([_]bool{ false, true }) |shifted| {
            try std.testing.expect(rightClickRoute(false, true, tracking, shifted) == .legacy);
            try std.testing.expect(rightClickRoute(true, false, tracking, shifted) == .ignore);
            try std.testing.expectEqual(if (tracking and !shifted) RightClickRoute.app else .menu, rightClickRoute(true, true, tracking, shifted));
        }
    }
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
