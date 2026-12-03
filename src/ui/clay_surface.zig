//! Active surface adapter. Parsed native trees are retained until Lua snapshot revision changes.
const std = @import("std");
const c = @import("clay_c");
const lua = @import("../lua_bridge.zig");
const inspector = @import("clay_inspector_input.zig");

/// Snapshot node fields. Lua omits defaults, so absent keys keep their zero value
/// except `alpha` (255) and `scrollbar_thumb_size` (1).
const Field = enum {
    id,
    text,
    label,
    reveal,
    scrollbar_id,
    scrollbar_thumb_ratio,
    scrollbar_thumb_size,
    scrollbar_track_color,
    scrollbar_thumb_color,
    kind,
    children,
    width,
    height,
    min_width,
    max_width,
    min_height,
    max_height,
    gap,
    radius,
    border_size,
    border_width,
    value,
    fg,
    bg,
    alpha,
    border,
    hover_bg,
    hover_fg,
    bold,
    mono,
    scroll,
    scroll_x,
    reveal_start,
    list_item,
    measure,
    align_y,
    wrap,
    text_align,
    button_label,
    clickable,
    text_cursor,
    caret,
    padding,
};
const fields = std.StaticStringMap(Field).initComptime(blk: {
    const values = std.enums.values(Field);
    var entries: [values.len]struct { []const u8, Field } = undefined;
    for (values, 0..) |value, i| entries[i] = .{ @tagName(value), value };
    break :blk entries;
});

pub const Surface = struct {
    context: ?*c.HollowClay = null,
    arena: std.heap.ArenaAllocator = .init(std.heap.page_allocator),
    nodes: [c.HOLLOW_CLAY_MAX_NODES]c.HollowClayNode = undefined,
    len: usize = 0,
    active: bool = false,
    keyboard_owner: usize = 0,
    overlay_backdrop: enum { none, keep, dismiss } = .none,
    debug: bool = false,
    mouse_x: f32 = -1,
    mouse_y: f32 = -1,
    scroll_y: f32 = 0,
    /// Inspector button state and the window area of the latest layout.
    inspector_button: inspector.Latch = .{},
    /// Set when the inspector closed itself; prepare clears the Lua flag.
    debug_closed: bool = false,
    area: inspector.Rect = .{},
    pressed_id: [128]u8 = undefined,
    pressed_len: usize = 0,
    /// Last feedback painted into a Lua pane's cached texture.
    painted_press: ?usize = null,
    click_id: [128]u8 = undefined,
    click_len: usize = 0,
    close: bool = false,
    revision: f64 = -1,
    surface_id: f64 = -1,
    error_logged_revision: f64 = -1,
    owner_index: usize = 0,
    /// Cell width of the latest layout, for geometry derived at event time.
    cell_w: f32 = 0,
    runtime_generation: u64 = 0,
    frame: c.HollowClayFrame = std.mem.zeroes(c.HollowClayFrame),

    pub fn deinit(self: *Surface) void {
        c.hollow_clay_destroy(self.context);
        self.context = null;
        self.arena.deinit();
    }

    fn string(self: *Surface, api: lua.Api, state: *lua.State, index: c_int) !c.Clay_String {
        var len: usize = 0;
        const ptr = api.to_lstring(state, index, &len) orelse return std.mem.zeroes(c.Clay_String);
        const owned = try self.arena.allocator().dupe(u8, ptr[0..len]);
        return .{ .chars = owned.ptr, .length = @intCast(len), .isStaticallyAllocated = false };
    }

    fn numberAt(api: lua.Api, state: *lua.State, index: c_int) f32 {
        const n = api.to_number(state, index);
        return @floatCast(std.math.clamp(if (std.math.isFinite(n)) n else 0, -65535, 65535));
    }

    fn number(api: lua.Api, state: *lua.State, table: c_int, key: [:0]const u8) f32 {
        return @floatCast(std.math.clamp(counter(api, state, table, key), -65535, 65535));
    }

    fn counter(api: lua.Api, state: *lua.State, table: c_int, key: [:0]const u8) f64 {
        api.get_field(state, table, key);
        defer lua.pop(api, state, 1);
        const n = api.to_number(state, -1);
        return if (std.math.isFinite(n)) n else 0;
    }

    fn boolean(api: lua.Api, state: *lua.State, table: c_int, key: [:0]const u8) bool {
        api.get_field(state, table, key);
        defer lua.pop(api, state, 1);
        return api.to_boolean(state, -1) != 0;
    }

    fn parseFrame(api: lua.Api, state: *lua.State, frame_idx: c_int, cell_w: f32, cell_h: f32) c.HollowClayFrame {
        var frame = std.mem.zeroes(c.HollowClayFrame);
        frame.enabled = true;
        const pixels = boolean(api, state, frame_idx, "pixels");
        frame.width = @max(0, number(api, state, frame_idx, "width")) * if (pixels) @as(f32, 1) else cell_w;
        frame.height = @max(0, number(api, state, frame_idx, "height")) * if (pixels) @as(f32, 1) else cell_h;
        frame.max_height = @max(0, number(api, state, frame_idx, "max_height")) * if (pixels) @as(f32, 1) else cell_h;
        frame.align_x = @intFromFloat(number(api, state, frame_idx, "align_x"));
        frame.align_y = @intFromFloat(number(api, state, frame_idx, "align_y"));
        if (!pixels) frame.margin = .{ .left = @intFromFloat(cell_w), .right = @intFromFloat(cell_w), .top = @intFromFloat(cell_h), .bottom = @intFromFloat(cell_h) };
        api.get_field(state, frame_idx, "margin");
        if (api.value_type(state, -1) == @backingInt(lua.LuaType.table)) {
            const margin_idx = lua.absoluteIndex(api, state, -1);
            inline for (.{ "top", "right", "bottom", "left" }) |side| {
                @field(frame.margin, side) +|= @intFromFloat(@max(0, number(api, state, margin_idx, side)));
            }
        }
        lua.pop(api, state, 1);
        return frame;
    }

    fn colorAt(api: lua.Api, state: *lua.State, index: c_int) c.Clay_Color {
        var len: usize = 0;
        const ptr = api.to_lstring(state, index, &len) orelse return std.mem.zeroes(c.Clay_Color);
        if (len != 7 or ptr[0] != '#') return std.mem.zeroes(c.Clay_Color);
        const rgb = std.fmt.parseInt(u32, ptr[1..len], 16) catch return std.mem.zeroes(c.Clay_Color);
        return .{ .r = @floatFromInt((rgb >> 16) & 255), .g = @floatFromInt((rgb >> 8) & 255), .b = @floatFromInt(rgb & 255), .a = 255 };
    }

    fn call(api: lua.Api, state: *lua.State, field: [:0]const u8, id: ?[]const u8) void {
        const top = api.get_top(state);
        defer api.set_top(state, top);
        api.get_field(state, -1, field);
        if (api.value_type(state, -1) != @backingInt(lua.LuaType.function)) return;
        if (id) |value| api.push_lstring(state, value.ptr, value.len);
        if (api.pcall(state, if (id != null) 1 else 0, 0, 0) != 0) {
            var len: usize = 0;
            if (api.to_lstring(state, -1, &len)) |ptr| std.log.err("Clay surface callback: {s}", .{ptr[0..len]});
        }
    }

    /// Parses one sparse snapshot node table at absolute index `idx`, visiting only present keys.
    fn parseNode(self: *Surface, api: lua.Api, state: *lua.State, idx: c_int) !c.HollowClayNode {
        var node = std.mem.zeroes(c.HollowClayNode);
        node.scrollbar_thumb_size = 1;
        var alpha: f32 = 255;
        api.push_nil(state);
        while (api.next(state, idx) != 0) {
            defer lua.pop(api, state, 1);
            // Never coerce non-string keys: lua_tolstring would break lua_next.
            if (api.value_type(state, -2) != @backingInt(lua.LuaType.string)) continue;
            var key_len: usize = 0;
            const key_ptr = api.to_lstring(state, -2, &key_len) orelse continue;
            const field = fields.get(key_ptr[0..key_len]) orelse continue;
            switch (field) {
                .id => node.id = try self.string(api, state, -1),
                .text => node.text = try self.string(api, state, -1),
                .label => node.label = try self.string(api, state, -1),
                .reveal => node.reveal = try self.string(api, state, -1),
                .scrollbar_id => node.scrollbar_id = try self.string(api, state, -1),
                .scrollbar_thumb_ratio => node.scrollbar_thumb_ratio = std.math.clamp(numberAt(api, state, -1), 0, 1),
                .scrollbar_thumb_size => node.scrollbar_thumb_size = std.math.clamp(numberAt(api, state, -1), 0, 1),
                .scrollbar_track_color => node.scrollbar_track_color = colorAt(api, state, -1),
                .scrollbar_thumb_color => node.scrollbar_thumb_color = colorAt(api, state, -1),
                .kind => node.kind = @intFromFloat(numberAt(api, state, -1)),
                .children => node.children = @intFromFloat(@max(0, numberAt(api, state, -1))),
                .width => node.width = numberAt(api, state, -1),
                .height => node.height = numberAt(api, state, -1),
                .min_width => node.min_width = @max(0, numberAt(api, state, -1)),
                .max_width => node.max_width = @max(0, numberAt(api, state, -1)),
                .min_height => node.min_height = @max(0, numberAt(api, state, -1)),
                .max_height => node.max_height = @max(0, numberAt(api, state, -1)),
                .gap => node.gap = @intFromFloat(@max(0, numberAt(api, state, -1))),
                .radius => node.radius = @max(0, numberAt(api, state, -1)),
                .border_size => node.border_size = @intFromFloat(@max(0, numberAt(api, state, -1))),
                .border_width => if (api.value_type(state, -1) == @backingInt(lua.LuaType.table)) {
                    node.border_width_set = true;
                    const widths = lua.absoluteIndex(api, state, -1);
                    inline for (.{ "left", "right", "top", "bottom" }) |side| {
                        @field(node.border_width, side) = @intFromFloat(@max(0, number(api, state, widths, side)));
                    }
                    node.border_width.betweenChildren = @intFromFloat(@max(0, number(api, state, widths, "between_children")));
                },
                .value => node.value = std.math.clamp(numberAt(api, state, -1), 0, 1),
                .fg => node.fg = colorAt(api, state, -1),
                .bg => node.bg = colorAt(api, state, -1),
                .alpha => alpha = std.math.clamp(numberAt(api, state, -1), 0, 255),
                .border => node.border = colorAt(api, state, -1),
                .hover_bg => node.hover_bg = colorAt(api, state, -1),
                .hover_fg => node.hover_fg = colorAt(api, state, -1),
                .bold => node.bold = api.to_boolean(state, -1) != 0,
                .mono => node.mono = api.to_boolean(state, -1) != 0,
                .scroll => node.scroll = api.to_boolean(state, -1) != 0,
                .scroll_x => node.scroll_x = api.to_boolean(state, -1) != 0,
                .reveal_start => node.reveal_start = api.to_boolean(state, -1) != 0,
                .list_item => node.list_item = api.to_boolean(state, -1) != 0,
                .measure => node.measure = api.to_boolean(state, -1) != 0,
                .clickable => node.clickable = api.to_boolean(state, -1) != 0,
                .text_cursor => node.text_cursor = api.to_boolean(state, -1) != 0,
                .caret => {
                    node.caret = true;
                    node.caret_focused = api.to_boolean(state, -1) != 0;
                },
                .align_y => node.align_y = @intFromFloat(std.math.clamp(numberAt(api, state, -1), 0, 2)),
                .wrap => node.wrap = @intFromFloat(std.math.clamp(numberAt(api, state, -1), 0, 2)),
                .text_align => node.text_align = @intFromFloat(std.math.clamp(numberAt(api, state, -1), 0, 2)),
                .button_label => node.button_label = api.to_boolean(state, -1) != 0,
                .padding => if (api.value_type(state, -1) == @backingInt(lua.LuaType.table)) {
                    const padding = lua.absoluteIndex(api, state, -1);
                    inline for (.{ "top", "right", "bottom", "left" }) |side| {
                        @field(node.padding, side) = @intFromFloat(@max(0, number(api, state, padding, side)));
                    }
                },
            }
        }
        if (node.bg.a > 0) node.bg.a = alpha;
        return node;
    }

    /// Must run before atlas upload / swapchain rendering. Own all Lua strings until next prepare.
    pub fn prepare(self: *Surface, runtime: *lua.Runtime, renderer: anytype, width: f32, height: f32) void {
        self.prepareIndex(runtime, renderer, width, height, null);
    }

    /// Retained surfaces below the active overlay use the same sparse snapshot
    /// parser, but select their own stack entry before reading published fields.
    pub fn prepareOverlay(self: *Surface, runtime: *lua.Runtime, renderer: anytype, width: f32, height: f32, index: usize) void {
        self.prepareIndex(runtime, renderer, width, height, index);
        self.debug = false;
    }

    fn uiCellW(renderer: anytype) f32 {
        return if (@hasField(@TypeOf(renderer.*), "ui_cell_w")) renderer.ui_cell_w else renderer.cell_w;
    }

    fn uiCellH(renderer: anytype) f32 {
        return if (@hasField(@TypeOf(renderer.*), "ui_cell_h")) renderer.ui_cell_h else renderer.cell_h;
    }

    fn prepareIndex(self: *Surface, runtime: *lua.Runtime, renderer: anytype, width: f32, height: f32, overlay_index: ?usize) void {
        if (self.runtime_generation != runtime.generation) {
            self.deinit();
            self.* = .{ .runtime_generation = runtime.generation };
        }
        const api = runtime.context.api;
        const state = runtime.state;
        const top = api.get_top(state);
        defer api.set_top(state, top);
        api.get_field(state, -10002, "hollow");
        api.get_field(state, -1, "ui");
        const ui_idx = lua.absoluteIndex(api, state, -1);
        if (self.close) {
            self.close = false;
            self.click_len = 0;
            call(api, state, "_layout_hide", null);
        } else if (self.click_len > 0) {
            const len = self.click_len;
            self.click_len = 0;
            call(api, state, "_layout_click", self.click_id[0..len]);
        }
        const ui_cw = uiCellW(renderer);
        const ui_ch = uiCellH(renderer);
        api.get_field(state, ui_idx, if (overlay_index != null) "_layout_prepare_overlay" else "_layout_prepare");
        if (overlay_index) |index| api.push_number(state, @floatFromInt(index));
        api.push_number(state, width);
        api.push_number(state, height);
        api.push_number(state, ui_cw);
        api.push_number(state, ui_ch);
        api.push_number(state, renderer.cell_w);
        api.push_number(state, renderer.cell_h);
        if (api.pcall(state, if (overlay_index != null) 7 else 6, 0, 0) != 0) {
            self.active = false;
            self.keyboard_owner = 0;
            var error_len: usize = 0;
            if (api.to_lstring(state, -1, &error_len)) |ptr| std.log.err("Clay snapshot: {s}", .{ptr[0..error_len]});
            return;
        }
        self.owner_index = @intFromFloat(@max(0, number(api, state, ui_idx, "_layout_owner")));
        self.keyboard_owner = @intFromFloat(@max(0, number(api, state, ui_idx, "_layout_keyboard_owner")));
        if (self.debug_closed) {
            self.debug_closed = false;
            api.push_boolean(state, 0);
            api.set_field(state, ui_idx, "_layout_debug");
        }
        self.debug = boolean(api, state, ui_idx, "_layout_debug");
        const revision = counter(api, state, ui_idx, "_layout_revision");
        const surface_id = counter(api, state, ui_idx, "_layout_surface_id");
        self.frame = std.mem.zeroes(c.HollowClayFrame);
        api.get_field(state, ui_idx, "_layout_frame");
        if (api.value_type(state, -1) == @backingInt(lua.LuaType.table)) {
            self.frame = parseFrame(api, state, lua.absoluteIndex(api, state, -1), ui_cw, ui_ch);
        }
        lua.pop(api, state, 1);
        api.get_field(state, -1, "_layout_tree");
        self.prepareSnapshot(runtime, renderer, -1, revision, surface_id);
    }

    /// Consume a pane-owned snapshot without publishing overlay globals.
    /// Strings and nodes stay native-owned until the next snapshot revision.
    pub fn prepareSnapshot(self: *Surface, runtime: *lua.Runtime, renderer: anytype, index: c_int, revision: f64, surface_id: f64) void {
        const api = runtime.context.api;
        const state = runtime.state;
        const top = api.get_top(state);
        defer api.set_top(state, top);
        const tree = lua.absoluteIndex(api, state, index);
        self.active = false;
        if (api.value_type(state, tree) != @backingInt(lua.LuaType.table)) {
            self.pressed_len = 0;
            self.scroll_y = 0;
            return;
        }
        if (revision == self.revision and surface_id == self.surface_id and self.context != null) {
            self.active = self.len > 0;
            self.preRasterize(renderer);
            return;
        }
        // One Clay context serves every surface. IDs are namespaced per surface,
        // so retired scroll state is pruned by Clay instead of reallocating the arena.
        if (surface_id != self.surface_id) self.pressed_len = 0;
        self.len = 0;
        _ = self.arena.reset(.retain_capacity);
        while (self.len < self.nodes.len) {
            api.rawgeti(state, tree, @intCast(self.len + 1));
            if (api.value_type(state, -1) != @backingInt(lua.LuaType.table)) break;
            const idx = lua.absoluteIndex(api, state, -1);
            self.nodes[self.len] = self.parseNode(api, state, idx) catch return;
            lua.pop(api, state, 1);
            self.len += 1;
        }
        if (self.context == null) self.context = c.hollow_clay_create();
        self.active = self.context != null and self.len > 0;
        self.revision = revision;
        self.surface_id = surface_id;
        self.preRasterize(renderer);
    }

    pub fn preRasterize(self: *Surface, renderer: anytype) void {
        for (self.nodes[0..self.len]) |node| {
            if (node.text.length == 0) continue;
            const text = node.text.chars[0..@intCast(node.text.length)];
            if (@hasDecl(@TypeOf(renderer.*), "preRasterizeLabelStyled")) {
                renderer.preRasterizeLabelStyled(text, node.bold, node.mono);
            } else {
                renderer.preRasterizeLabelFace(text, if (node.bold) 1 else 0);
            }
        }
    }

    pub fn setMeasureText(self: *Surface, fn_ptr: c.HollowClayMeasureTextFn, user_data: ?*anyopaque, font_generation: u32) void {
        if (self.context) |ctx| c.hollow_clay_set_measure_text(ctx, fn_ptr, user_data, font_generation);
    }

    pub fn layout(self: *Surface, width: f32, height: f32, cell_w: f32, cell_h: f32, dt: f32) c.Clay_RenderCommandArray {
        self.cell_w = cell_w;
        c.hollow_clay_frame(self.context, self.frame);
        c.hollow_clay_set_debug(self.context, self.debug);
        if (!self.debug) self.inspector_button = .{};
        c.hollow_clay_set_pointer_down(self.context, self.inspector_button.down);
        // Clay scales wheel deltas by 10 px; one notch scrolls one cell row.
        const scroll = self.scroll_y * cell_h / 10;
        const commands = c.hollow_clay_layout(self.context, &self.nodes, @intCast(self.len), width, height, cell_w, cell_h, self.mouse_x, self.mouse_y, scroll, dt);
        self.scroll_y = 0;
        self.inspector_button.advance();
        if (c.hollow_clay_debug_closed(self.context)) {
            self.debug = false;
            self.debug_closed = true;
        }
        if (c.hollow_clay_failed(self.context)) {
            if (self.error_logged_revision != self.revision) {
                self.error_logged_revision = self.revision;
                const message = c.hollow_clay_error(self.context);
                const text = if (message.length > 0) message.chars[0..@intCast(message.length)] else "exceeded limits or received invalid layout";
                std.log.err("Clay surface {d} revision {d}: {s}", .{ self.surface_id, self.revision, text });
            }
            return std.mem.zeroes(c.Clay_RenderCommandArray);
        }
        return commands;
    }

    /// Window-space clipped bounds of node `index` from the latest layout.
    pub fn visibleBounds(self: *Surface, index: usize) ?c.Clay_BoundingBox {
        if (self.context == null or c.hollow_clay_failed(self.context)) return null;
        const element = c.hollow_clay_visible_bounds(self.context, &self.nodes, @intCast(self.len), @intCast(index));
        if (!element.found) return null;
        var bounds = element.boundingBox;
        bounds.x += self.area.x;
        bounds.y += self.area.y;
        return bounds;
    }

    pub const Target = enum { clickable, clickable_root, scroll };

    /// Last node in preorder (the deepest or latest sibling) of `target`
    /// under the window-space point. Scroll targets include the root panel.
    pub fn hitTest(self: *Surface, target: Target, x: f32, y: f32) ?usize {
        var index = self.len;
        while (index > 0) {
            index -= 1;
            const node = &self.nodes[index];
            if (node.id.length <= 0) continue;
            const wanted = switch (target) {
                .clickable => index != 0 and node.clickable,
                .clickable_root => node.clickable,
                .scroll => index == 0 or node.scroll or node.scroll_x,
            };
            if (!wanted) continue;
            const b = self.visibleBounds(index) orelse continue;
            if (x >= b.x and x < b.x + b.width and y >= b.y and y < b.y + b.height) return index;
        }
        return null;
    }

    pub fn nodeId(self: *const Surface, index: usize) []const u8 {
        const id = self.nodes[index].id;
        return if (id.length > 0) id.chars[0..@intCast(id.length)] else "";
    }

    pub fn pointerButton(self: *Surface, down: bool, x: f32, y: f32) void {
        const index = c.hollow_clay_hit(self.context, &self.nodes, @intCast(self.len), x, y);
        const hit: ?usize = if (index >= 0) @intCast(index) else null;
        const id: []const u8 = if (hit) |i| self.nodes[i].id.chars[0..@intCast(self.nodes[i].id.length)] else "";
        if (down) {
            self.pressed_len = @min(id.len, self.pressed_id.len);
            @memcpy(self.pressed_id[0..self.pressed_len], id[0..self.pressed_len]);
        } else {
            defer self.pressed_len = 0;
            if (id.len == 0 or id.len > self.click_id.len or !std.mem.eql(u8, id, self.pressed_id[0..self.pressed_len])) return;
            self.click_len = id.len;
            @memcpy(self.click_id[0..self.click_len], id);
        }
    }
};

test "Clay snapshot parser reads border overrides alignment and sizing constraints" {
    const native = struct {
        extern fn luaL_newstate() callconv(.c) ?*lua.State;
        extern fn lua_close(*lua.State) callconv(.c) void;
        extern fn luaL_loadbuffer(*lua.State, [*]const u8, usize, [*:0]const u8) callconv(.c) c_int;
        extern fn lua_pcall(*lua.State, c_int, c_int, c_int) callconv(.c) c_int;
        extern fn lua_gettop(*lua.State) callconv(.c) c_int;
        extern fn lua_settop(*lua.State, c_int) callconv(.c) void;
        extern fn lua_getfield(*lua.State, c_int, [*:0]const u8) callconv(.c) void;
        extern fn lua_pushnil(*lua.State) callconv(.c) void;
        extern fn lua_tolstring(*lua.State, c_int, *usize) callconv(.c) ?[*]const u8;
        extern fn lua_tonumber(*lua.State, c_int) callconv(.c) f64;
        extern fn lua_toboolean(*lua.State, c_int) callconv(.c) c_int;
        extern fn lua_type(*lua.State, c_int) callconv(.c) c_int;
        extern fn lua_next(*lua.State, c_int) callconv(.c) c_int;
    };
    const state = native.luaL_newstate() orelse return error.OutOfMemory;
    defer native.lua_close(state);
    // Only the parser's API subset is exercised; no application runtime needed.
    var api: lua.Api = undefined;
    api.get_top = native.lua_gettop;
    api.set_top = native.lua_settop;
    api.get_field = native.lua_getfield;
    api.push_nil = native.lua_pushnil;
    api.to_lstring = native.lua_tolstring;
    api.to_number = native.lua_tonumber;
    api.to_boolean = native.lua_toboolean;
    api.value_type = native.lua_type;
    api.next = native.lua_next;
    var surface: Surface = .{};
    defer surface.deinit();
    const source =
        \\return { border_size = 9, border_width = { left = 3, top = 1, between_children = 2 },
        \\text_align = 2, min_width = 80, max_width = 120, min_height = 30, max_height = 60 }
    ;
    try std.testing.expectEqual(@as(c_int, 0), native.luaL_loadbuffer(state, source.ptr, source.len, "parser-test"));
    try std.testing.expectEqual(@as(c_int, 0), native.lua_pcall(state, 0, 1, 0));
    const node = try surface.parseNode(api, state, 1);
    try std.testing.expectEqual(@as(c_int, 1), native.lua_gettop(state));
    try std.testing.expect(node.border_width_set);
    try std.testing.expectEqual(@as(u16, 9), node.border_size);
    try std.testing.expectEqualDeep(c.Clay_BorderWidth{ .left = 3, .right = 0, .top = 1, .bottom = 0, .betweenChildren = 2 }, node.border_width);
    try std.testing.expectEqual(@as(c_int, 2), node.text_align);
    try std.testing.expectEqual(@as(f32, 80), node.min_width);
    try std.testing.expectEqual(@as(f32, 120), node.max_width);
    try std.testing.expectEqual(@as(f32, 30), node.min_height);
    try std.testing.expectEqual(@as(f32, 60), node.max_height);
    const frame = Surface.parseFrame(api, state, 1, 8, 19);
    try std.testing.expectEqual(@as(f32, 1140), frame.max_height);
    try std.testing.expectEqual(@as(c_int, 1), native.lua_gettop(state));
    native.lua_settop(state, 0);
    const invalid = "return { border_width = false, text_align = 99, min_width = -5, max_height = -1 }";
    try std.testing.expectEqual(@as(c_int, 0), native.luaL_loadbuffer(state, invalid.ptr, invalid.len, "parser-test"));
    try std.testing.expectEqual(@as(c_int, 0), native.lua_pcall(state, 0, 1, 0));
    const clamped = try surface.parseNode(api, state, 1);
    try std.testing.expect(!clamped.border_width_set);
    try std.testing.expectEqual(@as(c_int, 2), clamped.text_align);
    try std.testing.expectEqual(@as(f32, 0), clamped.min_width);
    try std.testing.expectEqual(@as(f32, 0), clamped.max_height);
    try std.testing.expect(!clamped.mono);

    native.lua_settop(state, 0);
    const mono_src = "return { kind = 2, text = 'abc', mono = true, bold = true }";
    try std.testing.expectEqual(@as(c_int, 0), native.luaL_loadbuffer(state, mono_src.ptr, mono_src.len, "parser-test"));
    try std.testing.expectEqual(@as(c_int, 0), native.lua_pcall(state, 0, 1, 0));
    const mono_node = try surface.parseNode(api, state, 1);
    try std.testing.expect(mono_node.mono);
    try std.testing.expect(mono_node.bold);
}

test "Clay measure callback routes bold/mono flags and invalidates cache on font generation" {
    const State = struct {
        scale: f32 = 1.0,
        calls: usize = 0,
        fn measure(chars: [*c]const u8, length: i32, bold: bool, mono: bool, user_data: ?*anyopaque) callconv(.c) c.HollowClayTextMetrics {
            _ = chars;
            const st: *@This() = @ptrCast(@alignCast(user_data.?));
            st.calls += 1;
            const n: f32 = if (length > 0) @floatFromInt(length) else 0;
            const char_w: f32 = if (mono) 10.0 else if (bold) 7.0 else 6.0;
            return .{ .width = n * char_w * st.scale, .height = if (mono) 20.0 else 16.0 };
        }
    };

    var surface: Surface = .{};
    defer surface.deinit();
    surface.context = c.hollow_clay_create();
    try std.testing.expect(surface.context != null);

    var root = std.mem.zeroes(c.HollowClayNode);
    root.kind = 0;
    root.children = 2;
    root.id = .{ .chars = "root", .length = 4, .isStaticallyAllocated = true };

    var ui_node = std.mem.zeroes(c.HollowClayNode);
    ui_node.kind = 2;
    ui_node.text = .{ .chars = "hello", .length = 5, .isStaticallyAllocated = true };
    ui_node.wrap = c.CLAY_TEXT_WRAP_NONE;

    var mono_node = std.mem.zeroes(c.HollowClayNode);
    mono_node.kind = 2;
    mono_node.text = .{ .chars = "hello", .length = 5, .isStaticallyAllocated = true };
    mono_node.mono = true;
    mono_node.wrap = c.CLAY_TEXT_WRAP_NONE;

    surface.nodes[0] = root;
    surface.nodes[1] = ui_node;
    surface.nodes[2] = mono_node;
    surface.len = 3;

    var st: State = .{};
    surface.setMeasureText(State.measure, &st, 1);
    const cmds1 = surface.layout(400, 200, 6, 16, 0);
    var ui_box: ?c.Clay_BoundingBox = null;
    var mono_box: ?c.Clay_BoundingBox = null;
    for (cmds1.internalArray[0..@intCast(cmds1.length)]) |cmd| {
        if (cmd.commandType != c.CLAY_RENDER_COMMAND_TYPE_TEXT) continue;
        if ((cmd.renderData.text.fontId & 2) != 0) {
            mono_box = cmd.boundingBox;
        } else {
            ui_box = cmd.boundingBox;
        }
    }
    try std.testing.expect(ui_box != null and mono_box != null);
    try std.testing.expectApproxEqAbs(@as(f32, 30.0), ui_box.?.width, 0.1);
    try std.testing.expectApproxEqAbs(@as(f32, 16.0), ui_box.?.height, 0.1);
    try std.testing.expectApproxEqAbs(@as(f32, 50.0), mono_box.?.width, 0.1);
    try std.testing.expectApproxEqAbs(@as(f32, 20.0), mono_box.?.height, 0.1);

    // Changing scale with a bumped font_generation flushes Clay's text cache.
    st.scale = 2.0;
    surface.setMeasureText(State.measure, &st, 2);
    const cmds2 = surface.layout(400, 200, 6, 16, 0);
    var ui_box_scaled: ?c.Clay_BoundingBox = null;
    for (cmds2.internalArray[0..@intCast(cmds2.length)]) |cmd| {
        if (cmd.commandType == c.CLAY_RENDER_COMMAND_TYPE_TEXT and (cmd.renderData.text.fontId & 2) == 0) {
            ui_box_scaled = cmd.boundingBox;
        }
    }
    try std.testing.expect(ui_box_scaled != null);
    try std.testing.expectApproxEqAbs(@as(f32, 60.0), ui_box_scaled.?.width, 0.1);
}
