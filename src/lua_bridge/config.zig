const std = @import("std");
const config = @import("../config.zig");
const ghostty = @import("../term/ghostty.zig");
const pane_controls = @import("../ui/pane_controls.zig");
const shadertoy = @import("../render/shaders/shadertoy.zig");
const bridge = @import("../lua_bridge.zig");
const State = bridge.State;
const LuaType = bridge.LuaType;
const Api = bridge.Api;
const BridgeContext = bridge.BridgeContext;
const bridgeContext = bridge.bridgeContext;
const pop = bridge.pop;
const absoluteIndex = bridge.absoluteIndex;
const LUA_REGISTRYINDEX = bridge.LUA_REGISTRYINDEX;
const LUA_GLOBALSINDEX = bridge.LUA_GLOBALSINDEX;
const LUA_NOREF = bridge.LUA_NOREF;
const luaFunctionFieldRef = bridge.luaFunctionFieldRef;
const parseColorField = @import("payload.zig").parseColorField;

pub fn l_set_config(state: *State) callconv(.c) c_int {
    const ctx = bridgeContext(state);
    const api = ctx.api;
    var refresh_live_config = false;
    var has_cursor_table = false;
    if (@as(LuaType, @fromBackingInt(@intCast(api.value_type(state, 1)))) != .table) {
        std.log.err("set_config expects a Lua table", .{});
        return 0;
    }

    api.push_nil(state);
    while (api.next(state, 1) != 0) {
        defer pop(api, state, 1);

        var key_len: usize = 0;
        const key_ptr = api.to_lstring(state, -2, &key_len) orelse continue;
        const key = key_ptr[0..key_len];
        const value_type: LuaType = @fromBackingInt(@intCast(api.value_type(state, -1)));

        if (std.mem.eql(u8, key, "pane_controls") and (value_type == .table or value_type == .boolean)) {
            applyPaneControls(&ctx.cfg.pane_controls, api, state, absoluteIndex(api, state, -1), value_type);
            if (ctx.pane_controls_ref != LUA_NOREF) {
                api.unref(state, LUA_REGISTRYINDEX, ctx.pane_controls_ref);
                ctx.pane_controls_ref = LUA_NOREF;
            }
            if (value_type == .table) {
                api.push_value(state, -1);
                ctx.pane_controls_ref = api.ref(state, LUA_REGISTRYINDEX);
            }
            if (ctx.app_callbacks) |callbacks| {
                if (callbacks.request_redraw) |redraw| redraw(callbacks.app);
            }
            continue;
        }

        if (std.mem.eql(u8, key, "fonts") and value_type == .table) {
            const fonts_idx = absoluteIndex(api, state, -1);
            applyFontsTable(ctx.cfg, api, state, fonts_idx) catch |err| std.log.err("config fonts field failed: {s}", .{@errorName(err)});
            refresh_live_config = true;
            continue;
        }

        if (std.mem.eql(u8, key, "theme") and value_type == .table) {
            const theme_idx = absoluteIndex(api, state, -1);
            applyThemeTable(ctx.cfg, api, state, theme_idx) catch |err| std.log.err("config theme field failed: {s}", .{@errorName(err)});
            refresh_live_config = true;
            continue;
        }

        if (std.mem.eql(u8, key, "terminal_theme") and value_type == .table) {
            const theme_idx = absoluteIndex(api, state, -1);
            applyThemeTable(ctx.cfg, api, state, theme_idx) catch |err| std.log.err("config terminal_theme field failed: {s}", .{@errorName(err)});
            refresh_live_config = true;
            continue;
        }

        if (std.mem.eql(u8, key, "ui_theme") and value_type == .table) {
            const theme_idx = absoluteIndex(api, state, -1);
            applyUiThemeTable(ctx.cfg, api, state, theme_idx) catch |err| std.log.err("config ui_theme field failed: {s}", .{@errorName(err)});
            continue;
        }

        if (std.mem.eql(u8, key, "scrollbar") and value_type == .table) {
            const scrollbar_idx = absoluteIndex(api, state, -1);
            applyScrollbarThemeTable(ctx.cfg, api, state, scrollbar_idx) catch |err| std.log.err("config scrollbar field failed: {s}", .{@errorName(err)});
            continue;
        }

        if (std.mem.eql(u8, key, "hyperlinks") and value_type == .table) {
            const hyperlinks_idx = absoluteIndex(api, state, -1);
            applyHyperlinksTable(ctx.cfg, api, state, hyperlinks_idx) catch |err| std.log.err("config hyperlinks field failed: {s}", .{@errorName(err)});
            continue;
        }

        // Quick-select patterns and callbacks live in Lua state.
        if (std.mem.eql(u8, key, "quick_select") and value_type == .table) continue;

        if (std.mem.eql(u8, key, "cursor") and value_type == .table) {
            has_cursor_table = true;
            continue;
        }

        if (std.mem.eql(u8, key, "floating_pane") and value_type == .table) {
            applyFloatingPaneTable(&ctx.cfg.floating_pane, api, state, absoluteIndex(api, state, -1));
            if (ctx.app_callbacks) |callbacks| {
                if (callbacks.request_redraw) |redraw| redraw(callbacks.app);
            }
            continue;
        }

        if (std.mem.eql(u8, key, "dock_header") and (value_type == .table or value_type == .boolean)) {
            if (value_type == .boolean) {
                ctx.cfg.dock_header.enabled = api.to_boolean(state, -1) != 0;
            } else {
                applyDockHeaderTable(ctx.cfg, api, state, absoluteIndex(api, state, -1));
            }
            refresh_live_config = true;
            continue;
        }

        if (std.mem.eql(u8, key, "unfocused_pane") and value_type == .table) {
            const unfocused_pane_idx = absoluteIndex(api, state, -1);
            applyUnfocusedPaneTable(ctx.cfg, api, state, unfocused_pane_idx);
            refresh_live_config = true;
            continue;
        }

        if (std.mem.eql(u8, key, "background") and value_type == .table) {
            const background_idx = absoluteIndex(api, state, -1);
            applyBackgroundTable(ctx.cfg, api, state, background_idx) catch |err| std.log.err("config background field failed: {s}", .{@errorName(err)});
            continue;
        }

        if (std.mem.eql(u8, key, "widget_backdrop") and value_type == .table) {
            const index = absoluteIndex(api, state, -1);
            api.get_field(state, index, "opacity");
            if (api.value_type(state, -1) == @backingInt(LuaType.number)) {
                const opacity = api.to_number(state, -1);
                if (std.math.isFinite(opacity)) ctx.cfg.widget_backdrop.opacity = @floatCast(std.math.clamp(opacity, 0, 1));
            }
            pop(api, state, 1);
            api.get_field(state, index, "blur");
            if (api.value_type(state, -1) == @backingInt(LuaType.boolean)) {
                ctx.cfg.widget_backdrop.blur = api.to_boolean(state, -1) != 0;
            }
            pop(api, state, 1);
            refresh_live_config = true;
            continue;
        }

        if (std.mem.eql(u8, key, "bell") and value_type == .table) {
            const bell_idx = absoluteIndex(api, state, -1);
            applyBellTable(ctx.cfg, api, state, bell_idx) catch |err| std.log.err("config bell field failed: {s}", .{@errorName(err)});
            continue;
        }

        if (std.mem.eql(u8, key, "resume") and value_type == .table) {
            applyResumeSettings(&ctx.cfg.program_resume, api, state, absoluteIndex(api, state, -1));
            continue;
        }

        if (std.mem.eql(u8, key, "domains") and value_type == .table) {
            const domains_idx = absoluteIndex(api, state, -1);
            applyDomainsTable(ctx.cfg, api, state, domains_idx) catch |err| std.log.err("config domains field failed: {s}", .{@errorName(err)});
            continue;
        }

        if (std.mem.eql(u8, key, "ansi") and value_type == .table) {
            const ansi_idx = absoluteIndex(api, state, -1);
            applyPaletteArray(ctx.cfg, api, state, ansi_idx, 0, 8) catch |err| std.log.err("config ansi field failed: {s}", .{@errorName(err)});
            continue;
        }

        if (std.mem.eql(u8, key, "brights") and value_type == .table) {
            const brights_idx = absoluteIndex(api, state, -1);
            applyPaletteArray(ctx.cfg, api, state, brights_idx, 8, 8) catch |err| std.log.err("config brights field failed: {s}", .{@errorName(err)});
            continue;
        }

        if (std.mem.eql(u8, key, "indexed") and value_type == .table) {
            const indexed_idx = absoluteIndex(api, state, -1);
            applyIndexedPalette(ctx.cfg, api, state, indexed_idx) catch |err| std.log.err("config indexed field failed: {s}", .{@errorName(err)});
            continue;
        }

        if (std.mem.eql(u8, key, "custom_shader")) {
            applyCustomShader(ctx.cfg, api, state, value_type) catch |err| std.log.err("config custom_shader failed: {s}", .{@errorName(err)});
            continue;
        }

        if (std.mem.eql(u8, key, "shader_animation")) {
            const shader = &ctx.cfg.custom_shader;
            switch (value_type) {
                .boolean => shader.animation = if (api.to_boolean(state, -1) != 0) .always else .off,
                .string => {
                    var value_len: usize = 0;
                    const value_ptr = api.to_lstring(state, -1, &value_len) orelse continue;
                    const value = value_ptr[0..value_len];
                    shader.animation = std.meta.stringToEnum(config.Config.CustomShader.Animation, value) orelse {
                        std.log.err("config shader_animation: unknown value '{s}'", .{value});
                        continue;
                    };
                },
                else => {},
            }
            continue;
        }

        if (std.mem.eql(u8, key, "watch_dirs") and value_type == .table) {
            for (ctx.cfg.watch_dirs.items) |dir| ctx.allocator.free(dir);
            ctx.cfg.watch_dirs.clearRetainingCapacity();
            const watch_table = absoluteIndex(api, state, -1);
            api.push_nil(state);
            while (api.next(state, watch_table) != 0) {
                defer pop(api, state, 1);
                if (@as(LuaType, @fromBackingInt(@intCast(api.value_type(state, -1)))) != .string) continue;
                var dir_len: usize = 0;
                const dir_ptr = api.to_lstring(state, -1, &dir_len) orelse continue;
                const dir_slice = dir_ptr[0..dir_len];
                const owned = ctx.allocator.dupe(u8, dir_slice) catch |err| {
                    std.log.err("config watch_dirs dupe failed: {s}", .{@errorName(err)});
                    continue;
                };
                ctx.cfg.watch_dirs.append(ctx.allocator, owned) catch |err| {
                    std.log.err("config watch_dirs append failed: {s}", .{@errorName(err)});
                    ctx.allocator.free(owned);
                };
            }
            continue;
        }

        if (value_type == .string) {
            var value_len: usize = 0;
            const value_ptr = api.to_lstring(state, -1, &value_len) orelse continue;
            const value = value_ptr[0..value_len];
            applyString(ctx.cfg, key, value) catch |err| std.log.err("config string field {s} failed: {s}", .{ key, @errorName(err) });
            continue;
        }

        if (value_type == .number) {
            const value = api.to_number(state, -1);
            // These size the window at creation; once it exists the fields
            // track the live framebuffer, which config cannot resize.
            if (ctx.gui_ready_fired and (std.mem.eql(u8, key, "window_width") or std.mem.eql(u8, key, "window_height"))) {
                std.log.info("config: {s} only applies at startup; ignored", .{key});
                continue;
            }
            applyNumber(ctx.cfg, key, value) catch |err| std.log.err("config numeric field {s} failed: {s}", .{ key, @errorName(err) });
            continue;
        }

        if (value_type == .boolean) {
            const value = api.to_boolean(state, -1) != 0;
            applyBoolean(ctx.cfg, key, value) catch |err| std.log.err("config boolean field {s} failed: {s}", .{ key, @errorName(err) });
        }
    }

    // Apply the canonical cursor table after its legacy alias, regardless of
    // Lua's iteration order. Later calls can still update either spelling.
    if (has_cursor_table) {
        api.get_field(state, 1, "cursor");
        applyCursorTable(&ctx.cfg.cursor, api, state, absoluteIndex(api, state, -1));
        pop(api, state, 1);
        refresh_live_config = true;
    }
    if (refresh_live_config) {
        if (ctx.app_callbacks) |cbs| cbs.refresh_live_config(cbs.app);
    }

    return 0;
}

fn applyUiThemeTable(cfg: *config.Config, api: Api, state: *State, table_idx: c_int) !void {
    api.push_nil(state);
    while (api.next(state, table_idx) != 0) {
        defer pop(api, state, 1);
        var key_len: usize = 0;
        const key_ptr = api.to_lstring(state, -2, &key_len) orelse continue;
        const key = key_ptr[0..key_len];

        if (std.mem.eql(u8, key, "top_bar") and api.value_type(state, -1) == @backingInt(LuaType.table)) {
            const top_bar_idx = absoluteIndex(api, state, -1);
            try applyTopBarThemeTable(cfg, api, state, top_bar_idx);
            continue;
        }

        if (std.mem.eql(u8, key, "scrollbar") and api.value_type(state, -1) == @backingInt(LuaType.table)) {
            const scrollbar_idx = absoluteIndex(api, state, -1);
            try applyScrollbarThemeTable(cfg, api, state, scrollbar_idx);
            continue;
        }

        if (std.mem.eql(u8, key, "split_active")) {
            if (api.value_type(state, -1) == @backingInt(LuaType.string)) {
                var val_len: usize = 0;
                if (api.to_lstring(state, -1, &val_len)) |ptr| {
                    if (parseHexColor(ptr[0..val_len])) |color| cfg.split_active_color = color;
                }
            }
        } else if (std.mem.eql(u8, key, "split_inactive") or std.mem.eql(u8, key, "split")) {
            if (api.value_type(state, -1) == @backingInt(LuaType.string)) {
                var val_len: usize = 0;
                if (api.to_lstring(state, -1, &val_len)) |ptr| {
                    if (parseHexColor(ptr[0..val_len])) |color| cfg.split_inactive_color = color;
                }
            }
        } else if (std.mem.eql(u8, key, "floating_active")) {
            if (api.value_type(state, -1) == @backingInt(LuaType.string)) {
                var val_len: usize = 0;
                if (api.to_lstring(state, -1, &val_len)) |ptr| {
                    if (parseHexColor(ptr[0..val_len])) |color| cfg.floating_active_color = color;
                }
            }
        } else if (std.mem.eql(u8, key, "floating_inactive")) {
            if (api.value_type(state, -1) == @backingInt(LuaType.string)) {
                var val_len: usize = 0;
                if (api.to_lstring(state, -1, &val_len)) |ptr| {
                    if (parseHexColor(ptr[0..val_len])) |color| cfg.floating_inactive_color = color;
                }
            }
        } else if (std.mem.eql(u8, key, "dock_active")) {
            if (api.value_type(state, -1) == @backingInt(LuaType.string)) {
                var val_len: usize = 0;
                if (api.to_lstring(state, -1, &val_len)) |ptr| {
                    if (parseHexColor(ptr[0..val_len])) |color| cfg.dock_active_color = color;
                }
            }
        } else if (std.mem.eql(u8, key, "dock_inactive")) {
            if (api.value_type(state, -1) == @backingInt(LuaType.string)) {
                var val_len: usize = 0;
                if (api.to_lstring(state, -1, &val_len)) |ptr| {
                    if (parseHexColor(ptr[0..val_len])) |color| cfg.dock_inactive_color = color;
                }
            }
        } else if (std.mem.eql(u8, key, "dock_global_active")) {
            if (api.value_type(state, -1) == @backingInt(LuaType.string)) {
                var val_len: usize = 0;
                if (api.to_lstring(state, -1, &val_len)) |ptr| {
                    if (parseHexColor(ptr[0..val_len])) |color| cfg.dock_global_active_color = color;
                }
            }
        } else if (std.mem.eql(u8, key, "dock_global_inactive")) {
            if (api.value_type(state, -1) == @backingInt(LuaType.string)) {
                var val_len: usize = 0;
                if (api.to_lstring(state, -1, &val_len)) |ptr| {
                    if (parseHexColor(ptr[0..val_len])) |color| cfg.dock_global_inactive_color = color;
                }
            }
        } else if (std.mem.eql(u8, key, "dock_tint")) {
            if (api.value_type(state, -1) == @backingInt(LuaType.number)) {
                cfg.dock_tint = @intFromFloat(std.math.clamp(api.to_number(state, -1), 0, 255));
            }
        }
    }
}

fn applyTopBarThemeTable(cfg: *config.Config, api: Api, state: *State, table_idx: c_int) !void {
    api.push_nil(state);
    while (api.next(state, table_idx) != 0) {
        defer pop(api, state, 1);

        var key_len: usize = 0;
        const key_ptr = api.to_lstring(state, -2, &key_len) orelse continue;
        const key = key_ptr[0..key_len];
        const value_type: LuaType = @fromBackingInt(@intCast(api.value_type(state, -1)));

        if (value_type == .number and std.mem.eql(u8, key, "height")) {
            cfg.top_bar_height = try asInt(u32, api.to_number(state, -1));
            continue;
        }

        if (value_type != .string) continue;

        var value_len: usize = 0;
        const value_ptr = api.to_lstring(state, -1, &value_len) orelse continue;
        if (std.mem.eql(u8, key, "background")) {
            if (parseHexColor(value_ptr[0..value_len])) |color| cfg.top_bar_bg = color;
        }
    }
}

fn parseCursorStyle(value: []const u8) ?ghostty.CursorVisualStyle {
    if (std.mem.eql(u8, value, "block")) return .block;
    if (std.mem.eql(u8, value, "block_hollow")) return .block_hollow;
    if (std.mem.eql(u8, value, "bar")) return .bar;
    if (std.mem.eql(u8, value, "underline")) return .underline;
    return null;
}

fn applyOptionalCursorStyle(out: *?ghostty.CursorVisualStyle, api: Api, state: *State, value_type: LuaType) void {
    if (value_type == .boolean and api.to_boolean(state, -1) == 0) {
        out.* = null;
    } else if (value_type == .string) {
        var len: usize = 0;
        const value = api.to_lstring(state, -1, &len) orelse return;
        if (parseCursorStyle(value[0..len])) |style| out.* = style;
    }
}

fn applyCursorTable(cursor: *config.Config.Cursor, api: Api, state: *State, table_idx: c_int) void {
    api.push_nil(state);
    while (api.next(state, table_idx) != 0) {
        defer pop(api, state, 1);
        var key_len: usize = 0;
        const key_ptr = api.to_lstring(state, -2, &key_len) orelse continue;
        const key = key_ptr[0..key_len];
        const value_type: LuaType = @fromBackingInt(@intCast(api.value_type(state, -1)));
        if (std.mem.eql(u8, key, "style") and value_type == .string) {
            var value_len: usize = 0;
            const value_ptr = api.to_lstring(state, -1, &value_len) orelse continue;
            if (parseCursorStyle(value_ptr[0..value_len])) |style| cursor.style = style;
        } else if (std.mem.eql(u8, key, "blink") and value_type == .boolean) {
            cursor.blink = api.to_boolean(state, -1) != 0;
        } else if (std.mem.eql(u8, key, "rounded") and value_type == .boolean) {
            cursor.rounded = api.to_boolean(state, -1) != 0;
        } else if (std.mem.eql(u8, key, "busy")) {
            applyOptionalCursorStyle(&cursor.busy, api, state, value_type);
        } else if (std.mem.eql(u8, key, "unfocused")) {
            applyOptionalCursorStyle(&cursor.unfocused, api, state, value_type);
        } else if (std.mem.eql(u8, key, "trail")) {
            if (value_type == .table) applyCursorTrailTable(&cursor.trail, api, state, absoluteIndex(api, state, -1));
            if (value_type == .boolean and api.to_boolean(state, -1) == 0) cursor.trail = .{};
        } else if (std.mem.eql(u8, key, "bar_thickness") and value_type == .boolean and api.to_boolean(state, -1) == 0) {
            cursor.bar_thickness = null;
        } else if (value_type == .number) {
            const rate = api.to_number(state, -1);
            if (!std.math.isFinite(rate) or @trunc(rate) != rate) continue;
            const num = asInt(u32, rate) catch continue;
            if (std.mem.eql(u8, key, "blink_timeout")) cursor.blink_timeout = num;
            if (num == 0) continue;
            if (std.mem.eql(u8, key, "blink_rate")) cursor.blink_rate = num;
            const thickness: u8 = @intCast(@min(16, num));
            if (std.mem.eql(u8, key, "bar_thickness")) cursor.bar_thickness = thickness;
            if (std.mem.eql(u8, key, "underline_thickness")) cursor.underline_thickness = thickness;
            if (std.mem.eql(u8, key, "hollow_thickness")) cursor.hollow_thickness = thickness;
        }
    }
}

fn applyCursorTrailTable(trail: *config.Config.Cursor.Trail, api: Api, state: *State, table_idx: c_int) void {
    api.push_nil(state);
    while (api.next(state, table_idx) != 0) {
        defer pop(api, state, 1);
        var key_len: usize = 0;
        const key_ptr = api.to_lstring(state, -2, &key_len) orelse continue;
        const key = key_ptr[0..key_len];
        const value_type: LuaType = @fromBackingInt(@intCast(api.value_type(state, -1)));
        if (std.mem.eql(u8, key, "color")) {
            if (value_type == .boolean and api.to_boolean(state, -1) == 0) trail.color = null;
            if (value_type == .string) {
                var len: usize = 0;
                const color = api.to_lstring(state, -1, &len) orelse continue;
                if (parseHexColor(color[0..len])) |rgb| trail.color = rgb;
            }
        } else if (value_type == .number) {
            const value = api.to_number(state, -1);
            if (!std.math.isFinite(value) or value < 0) continue;
            if (std.mem.eql(u8, key, "min_distance")) trail.min_distance = @floatCast(@min(65535, value));
            if (std.mem.eql(u8, key, "decay") and @trunc(value) == value) trail.decay = @intFromFloat(@min(10_000, value));
        }
    }
}

fn applyFloatingPaneTable(settings: *config.Config.FloatingPane, api: Api, state: *State, table_idx: c_int) void {
    inline for (.{ "border_radius", "shadow_size", "shadow_opacity" }) |key| {
        api.get_field(state, table_idx, key);
        defer pop(api, state, 1);
        if (api.value_type(state, -1) == @backingInt(LuaType.number)) {
            const value = api.to_number(state, -1);
            if (std.math.isFinite(value)) {
                const limit = if (comptime std.mem.eql(u8, key, "shadow_opacity")) 1.0 else 64.0;
                @field(settings, key) = @floatCast(std.math.clamp(value, 0, limit));
            }
        }
    }
    api.get_field(state, table_idx, "pills");
    defer pop(api, state, 1);
    if (api.value_type(state, -1) != @backingInt(LuaType.table)) return;
    const pills = absoluteIndex(api, state, -1);
    inline for (.{ "anchor", "flow" }) |key| {
        api.get_field(state, pills, key);
        defer pop(api, state, 1);
        if (api.value_type(state, -1) == @backingInt(LuaType.string)) {
            var len: usize = 0;
            if (api.to_lstring(state, -1, &len)) |text| {
                if (std.meta.stringToEnum(@TypeOf(@field(settings.pills, key)), text[0..len])) |value| {
                    @field(settings.pills, key) = value;
                }
            }
        }
    }
    api.get_field(state, pills, "gap");
    defer pop(api, state, 1);
    if (api.value_type(state, -1) == @backingInt(LuaType.number)) {
        const gap = api.to_number(state, -1);
        if (std.math.isFinite(gap)) settings.pills.gap = @floatCast(std.math.clamp(gap, 0, 64));
    }
}

fn applyDockHeaderTable(cfg: *config.Config, api: Api, state: *State, table_idx: c_int) void {
    const Header = config.Config.DockHeader;
    api.push_nil(state);
    while (api.next(state, table_idx) != 0) {
        defer pop(api, state, 1);

        var key_len: usize = 0;
        const key_ptr = api.to_lstring(state, -2, &key_len) orelse continue;
        const key = key_ptr[0..key_len];
        const value_type: LuaType = @fromBackingInt(@intCast(api.value_type(state, -1)));

        if (std.mem.eql(u8, key, "enabled") and value_type == .boolean) {
            cfg.dock_header.enabled = api.to_boolean(state, -1) != 0;
            continue;
        }
        const items: *Header.Items = if (std.mem.eql(u8, key, "left"))
            &cfg.dock_header.left
        else if (std.mem.eql(u8, key, "center"))
            &cfg.dock_header.center
        else if (std.mem.eql(u8, key, "right"))
            &cfg.dock_header.right
        else
            continue;
        if (value_type != .table) continue;
        const list_idx = absoluteIndex(api, state, -1);
        items.* = .{};
        var n: c_int = 1;
        while (true) : (n += 1) {
            api.rawgeti(state, list_idx, n);
            defer pop(api, state, 1);
            var len: usize = 0;
            const ptr = api.to_lstring(state, -1, &len) orelse break;
            const item = std.meta.stringToEnum(Header.Item, ptr[0..len]) orelse {
                std.log.warn("config dock_header.{s}: unknown item '{s}'", .{ key, ptr[0..len] });
                continue;
            };
            items.append(item);
        }
    }
}

fn applyUnfocusedPaneTable(cfg: *config.Config, api: Api, state: *State, table_idx: c_int) void {
    api.push_nil(state);
    while (api.next(state, table_idx) != 0) {
        defer pop(api, state, 1);

        var key_len: usize = 0;
        const key_ptr = api.to_lstring(state, -2, &key_len) orelse continue;
        const key = key_ptr[0..key_len];
        const value_type: LuaType = @fromBackingInt(@intCast(api.value_type(state, -1)));

        if (std.mem.eql(u8, key, "cursor")) {
            applyOptionalCursorStyle(&cfg.cursor.unfocused, api, state, value_type);
            continue;
        }

        if (std.mem.eql(u8, key, "dim")) {
            if (value_type == .boolean) {
                cfg.unfocused_pane.dim = if (api.to_boolean(state, -1) != 0) config.Config.UnfocusedPane.default_dim else 0.0;
                continue;
            }

            if (value_type == .number) {
                cfg.unfocused_pane.dim = @floatCast(std.math.clamp(api.to_number(state, -1), 0.0, 1.0));
                continue;
            }
        }

        if (std.mem.eql(u8, key, "dim_opacity") and value_type == .number) {
            cfg.unfocused_pane.dim = @floatCast(std.math.clamp(api.to_number(state, -1), 0.0, 1.0));
            continue;
        }
    }
}

pub fn applyBackgroundTable(cfg: *config.Config, api: Api, state: *State, table_idx: c_int) !void {
    const background = &cfg.background;
    api.push_nil(state);
    while (api.next(state, table_idx) != 0) {
        defer pop(api, state, 1);

        var key_len: usize = 0;
        const key_ptr = api.to_lstring(state, -2, &key_len) orelse continue;
        const key = key_ptr[0..key_len];
        const value_type: LuaType = @fromBackingInt(@intCast(api.value_type(state, -1)));

        if (std.mem.eql(u8, key, "opacity") and value_type == .number) {
            background.opacity = @floatCast(std.math.clamp(api.to_number(state, -1), 0.0, 1.0));
            continue;
        }

        if (std.mem.eql(u8, key, "cell_opacity") and value_type == .number) {
            background.cell_opacity = @floatCast(std.math.clamp(api.to_number(state, -1), 0.0, 1.0));
            continue;
        }

        if (std.mem.eql(u8, key, "powerline_opacity") and value_type == .boolean) {
            background.powerline.enabled = api.to_boolean(state, -1) != 0;
            background.powerline.generation +%= 1;
            continue;
        }

        if (std.mem.eql(u8, key, "powerline_glyphs") and value_type == .table) {
            var next = background.powerline;
            next.extra_len = 0;
            const glyphs_idx = absoluteIndex(api, state, -1);
            var i: c_int = 1;
            while (true) : (i += 1) {
                api.rawgeti(state, glyphs_idx, i);
                defer pop(api, state, 1);
                if (api.value_type(state, -1) == @backingInt(LuaType.nil_type)) break;
                if (i > @import("../powerline.zig").max_extra_glyphs) return error.ResourceExhausted;
                if (api.value_type(state, -1) != @backingInt(LuaType.string)) return error.InvalidArgument;
                var len: usize = 0;
                const ptr = api.to_lstring(state, -1, &len) orelse return error.InvalidArgument;
                try next.add(ptr[0..len]);
                if (@import("../text_width.zig").width(ptr[0..len]) != 1) return error.InvalidArgument;
            }
            next.generation +%= 1;
            background.powerline = next;
            continue;
        }

        if (std.mem.eql(u8, key, "backdrop") and value_type == .string) {
            var value_len: usize = 0;
            const value_ptr = api.to_lstring(state, -1, &value_len) orelse continue;
            if (std.meta.stringToEnum(config.Config.Background.Backdrop, value_ptr[0..value_len])) |backdrop| {
                background.backdrop = backdrop;
            }
            continue;
        }

        if (std.mem.eql(u8, key, "overlay")) {
            if (value_type == .boolean and api.to_boolean(state, -1) == 0) {
                background.overlay_color = null;
            } else if (value_type == .table) {
                const idx = absoluteIndex(api, state, -1);
                if (parseColorField(api, state, idx, "color")) |color| background.overlay_color = color;
                api.get_field(state, idx, "opacity");
                if (api.value_type(state, -1) == @backingInt(LuaType.number)) {
                    background.overlay_opacity = @floatCast(std.math.clamp(api.to_number(state, -1), 0.0, 1.0));
                }
                pop(api, state, 1);
            }
            continue;
        }

        if (std.mem.eql(u8, key, "image")) {
            switch (value_type) {
                .boolean => background.clearImage(cfg.allocator),
                .string => {
                    var value_len: usize = 0;
                    const value_ptr = api.to_lstring(state, -1, &value_len) orelse continue;
                    if (value_len == 0) background.clearImage(cfg.allocator) else try background.setImage(cfg.allocator, value_ptr[0..value_len]);
                },
                .table => try applyBackgroundImageTable(cfg, api, state, absoluteIndex(api, state, -1)),
                else => {},
            }
            continue;
        }

        if (std.mem.eql(u8, key, "shader")) {
            cfg.custom_shader.bumpGeneration();
            switch (value_type) {
                .boolean => background.clearShader(cfg.allocator),
                .string => {
                    var value_len: usize = 0;
                    const value_ptr = api.to_lstring(state, -1, &value_len) orelse continue;
                    if (value_len == 0) background.clearShader(cfg.allocator) else try background.setShader(cfg.allocator, value_ptr[0..value_len]);
                    background.shader_max_fps = config.Config.Background.default_shader_max_fps;
                    background.shader_render_scale = 1.0;
                    background.shader_unfocused_max_fps = null;
                },
                .table => try applyBackgroundShaderTable(cfg, api, state, absoluteIndex(api, state, -1)),
                else => {},
            }
            continue;
        }
    }
}

fn applyBackgroundShaderTable(cfg: *config.Config, api: Api, state: *State, table_idx: c_int) !void {
    const background = &cfg.background;
    api.push_nil(state);
    while (api.next(state, table_idx) != 0) {
        defer pop(api, state, 1);

        var key_len: usize = 0;
        const key_ptr = api.to_lstring(state, -2, &key_len) orelse continue;
        const key = key_ptr[0..key_len];
        const value_type: LuaType = @fromBackingInt(@intCast(api.value_type(state, -1)));

        if (std.mem.eql(u8, key, "opacity") and value_type == .number) {
            background.shader_opacity = @floatCast(std.math.clamp(api.to_number(state, -1), 0.0, 1.0));
        } else if (std.mem.eql(u8, key, "brightness") and value_type == .number) {
            background.shader_brightness = @floatCast(std.math.clamp(api.to_number(state, -1), 0.0, 1.0));
        } else if (std.mem.eql(u8, key, "animate") and value_type == .boolean) {
            background.shader_animate = api.to_boolean(state, -1) != 0;
        } else if (std.mem.eql(u8, key, "max_fps") and value_type == .number) {
            const fps = api.to_number(state, -1);
            if (std.math.isFinite(fps)) background.shader_max_fps = @intFromFloat(std.math.clamp(fps, 0, 240));
        } else if (std.mem.eql(u8, key, "unfocused_max_fps") and value_type == .number) {
            const fps = api.to_number(state, -1);
            if (std.math.isFinite(fps)) background.shader_unfocused_max_fps = @intFromFloat(std.math.clamp(fps, 0, 240));
        } else if (std.mem.eql(u8, key, "render_scale") and value_type == .number) {
            const scale = api.to_number(state, -1);
            if (std.math.isFinite(scale)) background.shader_render_scale = @floatCast(std.math.clamp(scale, 0.25, 1.0));
        } else if (std.mem.eql(u8, key, "path") and value_type == .string) {
            var value_len: usize = 0;
            const value_ptr = api.to_lstring(state, -1, &value_len) orelse continue;
            if (value_len == 0) background.clearShader(cfg.allocator) else try background.setShader(cfg.allocator, value_ptr[0..value_len]);
        }
    }
}

/// `custom_shader` is a path, a list of paths applied in order, or false.
fn applyCustomShader(cfg: *config.Config, api: Api, state: *State, value_type: LuaType) !void {
    const shader = &cfg.custom_shader;
    shader.clearPaths(cfg.allocator);
    shader.bumpGeneration();
    switch (value_type) {
        .string => {
            var len: usize = 0;
            const ptr = api.to_lstring(state, -1, &len) orelse return;
            if (len > 0) try shader.addPath(cfg.allocator, ptr[0..len]);
        },
        .table => {
            const table_idx = absoluteIndex(api, state, -1);
            var i: c_int = 1;
            while (true) : (i += 1) {
                api.rawgeti(state, table_idx, i);
                defer pop(api, state, 1);
                const item_type: LuaType = @fromBackingInt(@intCast(api.value_type(state, -1)));
                if (item_type != .string) break;
                var len: usize = 0;
                const ptr = api.to_lstring(state, -1, &len) orelse break;
                if (len > 0) try shader.addPath(cfg.allocator, ptr[0..len]);
            }
        },
        else => {},
    }
}

fn applyBackgroundImageTable(cfg: *config.Config, api: Api, state: *State, table_idx: c_int) !void {
    const background = &cfg.background;
    api.push_nil(state);
    while (api.next(state, table_idx) != 0) {
        defer pop(api, state, 1);

        var key_len: usize = 0;
        const key_ptr = api.to_lstring(state, -2, &key_len) orelse continue;
        const key = key_ptr[0..key_len];
        const value_type: LuaType = @fromBackingInt(@intCast(api.value_type(state, -1)));

        if (std.mem.eql(u8, key, "opacity") and value_type == .number) {
            background.image_opacity = @floatCast(std.math.clamp(api.to_number(state, -1), 0.0, 1.0));
            continue;
        }

        if (value_type != .string) continue;
        var value_len: usize = 0;
        const value_ptr = api.to_lstring(state, -1, &value_len) orelse continue;
        const value = value_ptr[0..value_len];
        if (std.mem.eql(u8, key, "path")) {
            if (value.len == 0) background.clearImage(cfg.allocator) else try background.setImage(cfg.allocator, value);
        } else if (std.mem.eql(u8, key, "fit")) {
            if (std.meta.stringToEnum(config.Config.Background.Fit, value)) |fit| background.image_fit = fit;
        }
    }
}

fn applyBellTable(cfg: *config.Config, api: Api, state: *State, table_idx: c_int) !void {
    api.push_nil(state);
    while (api.next(state, table_idx) != 0) {
        defer pop(api, state, 1);

        var key_len: usize = 0;
        const key_ptr = api.to_lstring(state, -2, &key_len) orelse continue;
        const key = key_ptr[0..key_len];
        const value_type: LuaType = @fromBackingInt(@intCast(api.value_type(state, -1)));

        if (std.mem.eql(u8, key, "visual") and value_type == .boolean) {
            cfg.bell.visual = api.to_boolean(state, -1) != 0;
            continue;
        }

        if (std.mem.eql(u8, key, "audible") and value_type == .boolean) {
            cfg.bell.audible = api.to_boolean(state, -1) != 0;
            continue;
        }

        if (std.mem.eql(u8, key, "visual_duration_ms") and value_type == .number) {
            const ms = api.to_number(state, -1);
            if (ms >= 0) cfg.bell.visual_duration_ms = @intFromFloat(@min(ms, 10000.0));
            continue;
        }

        if (std.mem.eql(u8, key, "visual_alpha") and value_type == .number) {
            const a = api.to_number(state, -1);
            cfg.bell.visual_alpha = @intFromFloat(std.math.clamp(a, 0.0, 255.0));
            continue;
        }

        if (std.mem.eql(u8, key, "visual_color") and value_type == .string) {
            var value_len: usize = 0;
            const value_ptr = api.to_lstring(state, -1, &value_len) orelse continue;
            if (parseHexColor(value_ptr[0..value_len])) |color| cfg.bell.visual_color = color;
            continue;
        }
    }

    api.get_field(state, table_idx, "sound_path");
    if (api.value_type(state, -1) == @backingInt(LuaType.nil_type)) {
        pop(api, state, 1);
        api.get_field(state, table_idx, "sound");
    }
    defer pop(api, state, 1);
    const sound_path_type: LuaType = @fromBackingInt(@intCast(api.value_type(state, -1)));
    switch (sound_path_type) {
        .string => {
            var len: usize = 0;
            const ptr = api.to_lstring(state, -1, &len) orelse return;
            try cfg.setBellSoundPath(ptr[0..len]);
        },
        .boolean => if (api.to_boolean(state, -1) == 0) try cfg.setBellSoundPath(null),
        else => {},
    }
}

fn applyString(cfg: *config.Config, key: []const u8, value: []const u8) !void {
    if (applyHexColor(cfg, key, value)) return;
    if (std.mem.eql(u8, key, "top_bar_mode")) {
        if (std.mem.eql(u8, value, "always")) {
            cfg.top_bar_mode = .always;
            return;
        }
        if (std.mem.eql(u8, value, "tabs")) {
            cfg.top_bar_mode = .tabs;
            return;
        }
        return error.InvalidTopBarMode;
    }
    if (std.mem.eql(u8, key, "backend")) return cfg.setBackend(value);
    if (std.mem.eql(u8, key, "shell")) return cfg.setShell(value);
    if (std.mem.eql(u8, key, "default_domain")) return cfg.setDefaultDomain(value);
    if (std.mem.eql(u8, key, "htp_transport")) return cfg.setHtpTransport(value);
    if (std.mem.eql(u8, key, "window_title")) return cfg.setWindowTitle(value);
    if (std.mem.eql(u8, key, "lib_dir")) return cfg.setLibDir(value);
    if (std.mem.eql(u8, key, "font_family")) return cfg.setFontFamily(value);
    if (std.mem.eql(u8, key, "font_path")) return cfg.setFontRegular(value);
    if (std.mem.eql(u8, key, "font_bold_path")) return cfg.setFontBold(value);
    if (std.mem.eql(u8, key, "font_italic_path")) return cfg.setFontItalic(value);
    if (std.mem.eql(u8, key, "font_bold_italic_path")) return cfg.setFontBoldItalic(value);
    if (std.mem.eql(u8, key, "font_smoothing")) return cfg.setFontSmoothing(value);
    if (std.mem.eql(u8, key, "font_hinting")) return cfg.setFontHinting(value);
    if (std.mem.eql(u8, key, "hyperlink_prefixes")) return cfg.setHyperlinkPrefixes(value);
    if (std.mem.eql(u8, key, "hyperlink_opener")) return cfg.setHyperlinkOpener(value);
    if (std.mem.eql(u8, key, "hyperlink_delimiters")) return cfg.setHyperlinkDelimiters(value);
    if (std.mem.eql(u8, key, "hyperlink_trim_trailing")) return cfg.setHyperlinkTrimTrailing(value);
    if (std.mem.eql(u8, key, "hyperlink_trim_leading")) return cfg.setHyperlinkTrimLeading(value);
}

fn applyNumber(cfg: *config.Config, key: []const u8, value: f64) !void {
    if (std.mem.eql(u8, key, "split_width")) {
        cfg.split_width = @floatCast(value);
        return;
    }
    if (std.mem.eql(u8, key, "font_size")) {
        cfg.fonts.size = @floatCast(value);
        return;
    }

    if (std.mem.eql(u8, key, "font_line_height")) {
        cfg.fonts.line_height = @floatCast(value);
        return;
    }

    if (std.mem.eql(u8, key, "window_width")) {
        cfg.window_width = try asInt(u32, value);
        return;
    }

    if (std.mem.eql(u8, key, "window_height")) {
        cfg.window_height = try asInt(u32, value);
        return;
    }

    if (std.mem.eql(u8, key, "cols")) {
        cfg.cols = try asInt(u16, value);
        return;
    }

    if (std.mem.eql(u8, key, "rows")) {
        cfg.rows = try asInt(u16, value);
        return;
    }

    if (std.mem.eql(u8, key, "font_embolden")) {
        cfg.fonts.embolden = @floatCast(value);
        return;
    }

    if (std.mem.eql(u8, key, "font_regular_embolden")) {
        cfg.setFontRegularEmbolden(@floatCast(value));
        return;
    }

    if (std.mem.eql(u8, key, "font_bold_embolden")) {
        cfg.setFontBoldEmbolden(@floatCast(value));
        return;
    }

    if (std.mem.eql(u8, key, "font_italic_embolden")) {
        cfg.setFontItalicEmbolden(@floatCast(value));
        return;
    }

    if (std.mem.eql(u8, key, "font_bold_italic_embolden")) {
        cfg.setFontBoldItalicEmbolden(@floatCast(value));
        return;
    }

    if (std.mem.eql(u8, key, "font_padding_x")) {
        cfg.fonts.padding_x = @floatCast(value);
        return;
    }

    if (std.mem.eql(u8, key, "font_padding_y")) {
        cfg.fonts.padding_y = @floatCast(value);
        return;
    }

    if (std.mem.eql(u8, key, "font_coverage_boost")) {
        cfg.fonts.coverage_boost = @floatCast(value);
        return;
    }

    if (std.mem.eql(u8, key, "font_coverage_add")) {
        cfg.fonts.coverage_add = @floatCast(value);
        return;
    }

    if (std.mem.eql(u8, key, "scrollback")) {
        cfg.scrollback = try asInt(usize, value);
        return;
    }

    if (std.mem.eql(u8, key, "padding")) {
        const pad = try asInt(u32, value);
        cfg.terminal_padding = .{ .left = pad, .right = pad, .top = pad, .bottom = pad };
        return;
    }

    if (std.mem.eql(u8, key, "padding_x")) {
        const pad = try asInt(u32, value);
        cfg.terminal_padding.left = pad;
        cfg.terminal_padding.right = pad;
        return;
    }

    if (std.mem.eql(u8, key, "padding_y")) {
        const pad = try asInt(u32, value);
        cfg.terminal_padding.top = pad;
        cfg.terminal_padding.bottom = pad;
        return;
    }

    if (std.mem.eql(u8, key, "padding_left")) {
        cfg.terminal_padding.left = try asInt(u32, value);
        return;
    }

    if (std.mem.eql(u8, key, "padding_right")) {
        cfg.terminal_padding.right = try asInt(u32, value);
        return;
    }

    if (std.mem.eql(u8, key, "padding_top")) {
        cfg.terminal_padding.top = try asInt(u32, value);
        return;
    }

    if (std.mem.eql(u8, key, "padding_bottom")) {
        cfg.terminal_padding.bottom = try asInt(u32, value);
        return;
    }

    if (std.mem.eql(u8, key, "alternate_screen_padding")) {
        const pad = try asInt(u32, value);
        cfg.alternate_screen_padding = .{ .left = pad, .right = pad, .top = pad, .bottom = pad };
        return;
    }

    if (std.mem.eql(u8, key, "alternate_padding_x")) {
        const pad = try asInt(u32, value);
        cfg.alternate_screen_padding.left = pad;
        cfg.alternate_screen_padding.right = pad;
        return;
    }

    if (std.mem.eql(u8, key, "alternate_padding_y")) {
        const pad = try asInt(u32, value);
        cfg.alternate_screen_padding.top = pad;
        cfg.alternate_screen_padding.bottom = pad;
        return;
    }

    if (std.mem.eql(u8, key, "alternate_padding_left")) {
        cfg.alternate_screen_padding.left = try asInt(u32, value);
        return;
    }

    if (std.mem.eql(u8, key, "alternate_padding_right")) {
        cfg.alternate_screen_padding.right = try asInt(u32, value);
        return;
    }

    if (std.mem.eql(u8, key, "alternate_padding_top")) {
        cfg.alternate_screen_padding.top = try asInt(u32, value);
        return;
    }

    if (std.mem.eql(u8, key, "alternate_padding_bottom")) {
        cfg.alternate_screen_padding.bottom = try asInt(u32, value);
        return;
    }

    if (std.mem.eql(u8, key, "top_bar_height")) {
        cfg.top_bar_height = try asInt(u32, value);
        return;
    }

    if (std.mem.eql(u8, key, "bottom_bar_height")) {
        cfg.bottom_bar_height = try asInt(u32, value);
        return;
    }

    if (std.mem.eql(u8, key, "scroll_multiplier")) {
        cfg.scroll_multiplier = @floatCast(value);
        return;
    }

    if (std.mem.eql(u8, key, "max_fps")) {
        cfg.max_fps = try asInt(u32, value);
        return;
    }
    if (std.mem.eql(u8, key, "idle_max_fps")) {
        cfg.idle_max_fps = try asInt(u32, value);
        return;
    }
}

fn applyBoolean(cfg: *config.Config, key: []const u8, value: bool) !void {
    if (std.mem.eql(u8, key, "restore_window_placement")) {
        cfg.restore_window_placement = value;
        return;
    }
    if (std.mem.eql(u8, key, "font_lcd")) {
        cfg.fonts.smoothing = if (value) .subpixel else .grayscale;
        return;
    }
    if (std.mem.eql(u8, key, "top_bar_show")) {
        cfg.top_bar_mode = if (value) .always else .tabs;
        return;
    }
    if (std.mem.eql(u8, key, "bottom_bar_show")) {
        cfg.bottom_bar_show = value;
        return;
    }
    if (std.mem.eql(u8, key, "window_titlebar_show")) {
        cfg.window_titlebar_show = value;
        return;
    }
    if (std.mem.eql(u8, key, "top_bar_show_when_single_tab")) {
        cfg.top_bar_mode = if (value) .always else .tabs;
        return;
    }
    if (std.mem.eql(u8, key, "top_bar_draw_tabs") or std.mem.eql(u8, key, "top_bar_draw_status")) {
        return;
    }
    if (std.mem.eql(u8, key, "bottom_bar_draw_status")) {
        cfg.bottom_bar_draw_status = value;
        return;
    }
    if (std.mem.eql(u8, key, "debug_overlay")) {
        cfg.debug_overlay = value;
        return;
    }
    if (std.mem.eql(u8, key, "debug_terminal_trace")) {
        cfg.debug_terminal_trace = value;
        return;
    }
    if (std.mem.eql(u8, key, "synchronized_output")) {
        cfg.synchronized_output = value;
        return;
    }
    if (std.mem.eql(u8, key, "paste_protection")) {
        cfg.paste_protection = value;
        return;
    }
    if (std.mem.eql(u8, key, "terminal_menu")) {
        cfg.terminal_menu = value;
        return;
    }
    if (std.mem.eql(u8, key, "alternate_screen_resize_nudge")) {
        cfg.alternate_screen_resize_nudge = value;
        return;
    }
    if (std.mem.eql(u8, key, "vsync")) {
        cfg.vsync = value;
        return;
    }
    if (std.mem.eql(u8, key, "hide_mouse_cursor_when_typing")) {
        cfg.hide_mouse_cursor_when_typing = value;
        return;
    }
    if (std.mem.eql(u8, key, "command_timing")) {
        cfg.command_timing = value;
        return;
    }
    if (std.mem.eql(u8, key, "renderer_single_pane_direct")) {
        cfg.renderer_single_pane_direct = value;
        return;
    }
    if (std.mem.eql(u8, key, "renderer_safe_mode")) {
        cfg.renderer_safe_mode = value;
        return;
    }
    if (std.mem.eql(u8, key, "renderer_disable_swapchain_glyphs")) {
        cfg.renderer_disable_swapchain_glyphs = value;
        return;
    }
    if (std.mem.eql(u8, key, "renderer_disable_multi_pane_cache")) {
        cfg.renderer_disable_multi_pane_cache = value;
        return;
    }
    if (std.mem.eql(u8, key, "scrollbar")) {
        cfg.scrollbar.enabled = value;
        return;
    }
    if (std.mem.eql(u8, key, "hyperlinks")) {
        cfg.hyperlinks.enabled = value;
        return;
    }
}

fn applyHyperlinksTable(cfg: *config.Config, api: Api, state: *State, table_idx: c_int) !void {
    api.push_nil(state);
    while (api.next(state, table_idx) != 0) {
        defer pop(api, state, 1);

        var key_len: usize = 0;
        const key_ptr = api.to_lstring(state, -2, &key_len) orelse continue;
        const key = key_ptr[0..key_len];
        const value_type: LuaType = @fromBackingInt(@intCast(api.value_type(state, -1)));

        if (value_type == .boolean) {
            const value = api.to_boolean(state, -1) != 0;
            if (std.mem.eql(u8, key, "enabled")) {
                cfg.hyperlinks.enabled = value;
                continue;
            }
            if (std.mem.eql(u8, key, "shift_click_only")) {
                cfg.hyperlinks.shift_click_only = value;
                continue;
            }
            if (std.mem.eql(u8, key, "match_www")) {
                cfg.hyperlinks.match_www = value;
                continue;
            }
        }

        if (value_type != .string) continue;
        var value_len: usize = 0;
        const value_ptr = api.to_lstring(state, -1, &value_len) orelse continue;
        const value = value_ptr[0..value_len];

        if (std.mem.eql(u8, key, "prefixes")) {
            try cfg.setHyperlinkPrefixes(value);
            continue;
        }
        if (std.mem.eql(u8, key, "opener")) {
            try cfg.setHyperlinkOpener(value);
            continue;
        }
        if (std.mem.eql(u8, key, "delimiters")) {
            try cfg.setHyperlinkDelimiters(value);
            continue;
        }
        if (std.mem.eql(u8, key, "trim_trailing")) {
            try cfg.setHyperlinkTrimTrailing(value);
            continue;
        }
        if (std.mem.eql(u8, key, "trim_leading")) {
            try cfg.setHyperlinkTrimLeading(value);
            continue;
        }
    }
}

fn applyDomainsTable(cfg: *config.Config, api: Api, state: *State, table_idx: c_int) !void {
    api.push_nil(state);
    while (api.next(state, table_idx) != 0) {
        defer pop(api, state, 1);

        var key_len: usize = 0;
        const key_ptr = api.to_lstring(state, -2, &key_len) orelse continue;
        const key = key_ptr[0..key_len];
        const value_type: LuaType = @fromBackingInt(@intCast(api.value_type(state, -1)));
        if (value_type == .string) {
            var value_len: usize = 0;
            const value_ptr = api.to_lstring(state, -1, &value_len) orelse continue;
            try cfg.setDomainShell(key, value_ptr[0..value_len]);
            continue;
        }

        if (value_type == .table) {
            const domain_idx = absoluteIndex(api, state, -1);
            try applyDomainTable(cfg, api, state, key, domain_idx);
            const has_shell = if (cfg.domainByName(key)) |domain| domain.shell != null else false;
            if (!has_shell) std.log.warn("config: domain '{s}' has no shell; panes cannot open in it (set `shell`)", .{key});
        }
    }
}

fn applyResumeSettings(settings: *config.Config.ResumeConfig, api: Api, state: *State, table_idx: c_int) void {
    api.get_field(state, table_idx, "enabled");
    if (api.value_type(state, -1) == @backingInt(LuaType.boolean)) settings.enabled = api.to_boolean(state, -1) != 0;
    pop(api, state, 1);
    api.get_field(state, table_idx, "allow_root");
    if (api.value_type(state, -1) == @backingInt(LuaType.boolean)) settings.allow_root = api.to_boolean(state, -1) != 0;
    pop(api, state, 1);
}

fn applyDomainTable(cfg: *config.Config, api: Api, state: *State, domain_name: []const u8, table_idx: c_int) !void {
    api.push_nil(state);
    while (api.next(state, table_idx) != 0) {
        defer pop(api, state, 1);

        var key_len: usize = 0;
        const key_ptr = api.to_lstring(state, -2, &key_len) orelse continue;
        const key = key_ptr[0..key_len];

        const value_type: LuaType = @fromBackingInt(@intCast(api.value_type(state, -1)));

        if (std.mem.eql(u8, key, "persist") and value_type == .boolean) {
            try cfg.setDomainPersist(domain_name, api.to_boolean(state, -1) != 0);
            continue;
        }

        if (std.mem.eql(u8, key, "resume") and value_type == .table) {
            applyResumeSettings(try cfg.domainResumeConfig(domain_name), api, state, absoluteIndex(api, state, -1));
            continue;
        }

        if (std.mem.eql(u8, key, "ssh") and value_type == .table) {
            const ssh_idx = absoluteIndex(api, state, -1);
            try applyDomainSshTable(cfg, api, state, domain_name, ssh_idx);
            continue;
        }

        if (std.mem.eql(u8, key, "env") and value_type == .table) {
            const env_idx = absoluteIndex(api, state, -1);
            try applyDomainEnvTable(cfg, api, state, domain_name, env_idx);
            continue;
        }

        if (value_type != .string) continue;

        var value_len: usize = 0;
        const value_ptr = api.to_lstring(state, -1, &value_len) orelse continue;
        const value = value_ptr[0..value_len];

        if (std.mem.eql(u8, key, "shell")) {
            try cfg.setDomainShell(domain_name, value);
            continue;
        }

        if (std.mem.eql(u8, key, "default_cwd")) {
            try cfg.setDomainDefaultCwd(domain_name, value);
            continue;
        }

        if (std.mem.eql(u8, key, "upgrade")) {
            if (std.meta.stringToEnum(config.Config.SessionUpgrade, value)) |upgrade| try cfg.setDomainUpgrade(domain_name, upgrade);
            continue;
        }
    }
}

fn applyDomainEnvTable(cfg: *config.Config, api: Api, state: *State, domain_name: []const u8, table_idx: c_int) !void {
    api.push_nil(state);
    while (api.next(state, table_idx) != 0) {
        defer pop(api, state, 1);

        var key_len: usize = 0;
        const key_ptr = api.to_lstring(state, -2, &key_len) orelse continue;
        const key = key_ptr[0..key_len];

        if (@as(LuaType, @fromBackingInt(@intCast(api.value_type(state, -1)))) != .string) continue;

        var value_len: usize = 0;
        const value_ptr = api.to_lstring(state, -1, &value_len) orelse continue;
        const value = value_ptr[0..value_len];

        try cfg.setDomainEnv(domain_name, key, value);
    }
}

fn applyDomainSshTable(cfg: *config.Config, api: Api, state: *State, domain_name: []const u8, table_idx: c_int) !void {
    var spec: config.Config.DomainSshSpec = .{};

    api.push_nil(state);
    while (api.next(state, table_idx) != 0) {
        defer pop(api, state, 1);

        var key_len: usize = 0;
        const key_ptr = api.to_lstring(state, -2, &key_len) orelse continue;
        const key = key_ptr[0..key_len];
        if (@as(LuaType, @fromBackingInt(@intCast(api.value_type(state, -1)))) != .string) continue;

        var value_len: usize = 0;
        const value_ptr = api.to_lstring(state, -1, &value_len) orelse continue;
        const value = value_ptr[0..value_len];

        if (std.mem.eql(u8, key, "host")) {
            spec.host = value;
            continue;
        }

        if (std.mem.eql(u8, key, "user")) {
            spec.user = value;
            continue;
        }

        if (std.mem.eql(u8, key, "alias")) {
            spec.alias = value;
            continue;
        }

        if (std.mem.eql(u8, key, "backend")) {
            if (std.mem.eql(u8, value, "wsl")) {
                spec.backend = .wsl;
            } else {
                spec.backend = .native;
            }
            continue;
        }

        if (std.mem.eql(u8, key, "reuse")) {
            if (std.mem.eql(u8, value, "auto")) {
                spec.reuse = .auto;
            } else {
                spec.reuse = .none;
            }
            continue;
        }
    }

    try cfg.setDomainSsh(domain_name, spec);
}

pub fn luaStringField(api: Api, state: *State, table_idx: c_int, field: [*:0]const u8) ?[]const u8 {
    api.get_field(state, table_idx, field);
    defer pop(api, state, 1);
    if (@as(LuaType, @fromBackingInt(@intCast(api.value_type(state, -1)))) != .string) return null;
    var len: usize = 0;
    const ptr = api.to_lstring(state, -1, &len) orelse return null;
    return ptr[0..len];
}

fn readPaneControl(api: Api, state: *State, index: c_int, kind: LuaType, entry: u8) ?pane_controls.Button {
    if (kind == .string) {
        var len: usize = 0;
        const name = api.to_lstring(state, index, &len) orelse return null;
        return pane_controls.builtin(name[0..len]);
    }
    if (kind != .table) return null;
    api.get_field(state, index, "action");
    defer pop(api, state, 1);
    const action_type: LuaType = @fromBackingInt(@intCast(api.value_type(state, -1)));
    var button = if (action_type == .function)
        pane_controls.Button{ .action = .{ .callback = entry } }
    else
        readPaneControl(api, state, -1, if (action_type == .string) .string else return null, entry) orelse return null;

    if (luaStringField(api, state, index, "icon")) |text| button.icon = pane_controls.Text.init(text) orelse return null;
    if (luaStringField(api, state, index, "label")) |text| {
        button.label = pane_controls.Text.init(text) orelse return null;
        button.alternate = .{};
    }
    if (luaStringField(api, state, index, "icon") != null) button.alternate_icon = .{};
    if (luaStringField(api, state, index, "alternate_icon")) |text| button.alternate_icon = pane_controls.Text.init(text) orelse return null;
    if (luaStringField(api, state, index, "alternate_label")) |text| button.alternate = pane_controls.Text.init(text) orelse return null;
    if (luaStringField(api, state, index, "shortcut_action")) |text| button.shortcut_action = pane_controls.Text.init(text) orelse return null;
    if (button.icon.len == 0 or button.label.len == 0) return null;
    return button;
}

fn applyPaneControls(settings: *pane_controls.Settings, api: Api, state: *State, index: c_int, kind: LuaType) void {
    settings.* = .{
        .revision = settings.revision +% 1,
        .use_defaults = kind == .boolean and api.to_boolean(state, index) != 0,
    };
    if (kind != .table) return;
    for (1..pane_controls.Settings.max_buttons + 1) |entry| {
        api.rawgeti(state, index, @intCast(entry));
        defer pop(api, state, 1);
        const entry_type: LuaType = @fromBackingInt(@intCast(api.value_type(state, -1)));
        if (entry_type == .nil_type) break;
        const button = readPaneControl(api, state, absoluteIndex(api, state, -1), entry_type, @intCast(entry)) orelse {
            std.log.warn("config pane_controls: invalid button at index {d}", .{entry});
            continue;
        };
        settings.buttons[settings.len] = button;
        settings.len += 1;
    }
}

fn applyFontsTable(cfg: *config.Config, api: Api, state: *State, table_idx: c_int) !void {
    api.push_nil(state);
    while (api.next(state, table_idx) != 0) {
        defer pop(api, state, 1);

        var key_len: usize = 0;
        const key_ptr = api.to_lstring(state, -2, &key_len) orelse continue;
        const key = key_ptr[0..key_len];
        const value_type: LuaType = @fromBackingInt(@intCast(api.value_type(state, -1)));

        if (std.mem.eql(u8, key, "fallbacks") and value_type == .table) {
            cfg.clearFontFallbacks();
            const fallbacks_idx = absoluteIndex(api, state, -1);
            try applyFontFallbacksTable(cfg, api, state, fallbacks_idx);
            continue;
        }

        if (std.mem.eql(u8, key, "ui")) {
            if (value_type == .boolean) {
                if (api.to_boolean(state, -1) == 0) cfg.clearUiFont();
                continue;
            }
            if (value_type == .string) {
                var value_len: usize = 0;
                const value_ptr = api.to_lstring(state, -1, &value_len) orelse continue;
                cfg.clearUiFont();
                if (value_len > 0) try cfg.setUiFontFamily(value_ptr[0..value_len]);
                continue;
            }
            if (value_type == .table) {
                const ui_idx = absoluteIndex(api, state, -1);
                try applyUiFontTable(cfg, api, state, ui_idx);
                continue;
            }
            continue;
        }

        if (value_type == .string) {
            var value_len: usize = 0;
            const value_ptr = api.to_lstring(state, -1, &value_len) orelse continue;
            const value = value_ptr[0..value_len];

            if (std.mem.eql(u8, key, "family")) {
                try cfg.setFontFamily(value);
                continue;
            }
            if (std.mem.eql(u8, key, "regular")) {
                try cfg.setFontRegular(value);
                continue;
            }
            if (std.mem.eql(u8, key, "bold")) {
                try cfg.setFontBold(value);
                continue;
            }
            if (std.mem.eql(u8, key, "italic")) {
                try cfg.setFontItalic(value);
                continue;
            }
            if (std.mem.eql(u8, key, "bold_italic")) {
                try cfg.setFontBoldItalic(value);
                continue;
            }
            if (std.mem.eql(u8, key, "smoothing")) {
                try cfg.setFontSmoothing(value);
                continue;
            }
            if (std.mem.eql(u8, key, "hinting")) {
                try cfg.setFontHinting(value);
                continue;
            }
        }

        if (value_type == .number) {
            const value = api.to_number(state, -1);
            if (std.mem.eql(u8, key, "size")) {
                cfg.fonts.size = @floatCast(value);
                continue;
            }
            if (std.mem.eql(u8, key, "line_height")) {
                cfg.fonts.line_height = @floatCast(value);
                continue;
            }
            if (std.mem.eql(u8, key, "padding_x")) {
                cfg.fonts.padding_x = @floatCast(value);
                continue;
            }
            if (std.mem.eql(u8, key, "padding_y")) {
                cfg.fonts.padding_y = @floatCast(value);
                continue;
            }
            if (std.mem.eql(u8, key, "coverage_boost")) {
                cfg.fonts.coverage_boost = @floatCast(value);
                continue;
            }
            if (std.mem.eql(u8, key, "coverage_add")) {
                cfg.fonts.coverage_add = @floatCast(value);
                continue;
            }
            if (std.mem.eql(u8, key, "embolden")) {
                cfg.fonts.embolden = @floatCast(value);
                continue;
            }
            if (std.mem.eql(u8, key, "regular_embolden")) {
                cfg.setFontRegularEmbolden(@floatCast(value));
                continue;
            }
            if (std.mem.eql(u8, key, "bold_embolden")) {
                cfg.setFontBoldEmbolden(@floatCast(value));
                continue;
            }
            if (std.mem.eql(u8, key, "italic_embolden")) {
                cfg.setFontItalicEmbolden(@floatCast(value));
                continue;
            }
            if (std.mem.eql(u8, key, "bold_italic_embolden")) {
                cfg.setFontBoldItalicEmbolden(@floatCast(value));
                continue;
            }
        }

        if (value_type == .boolean) {
            const value = api.to_boolean(state, -1) != 0;
            if (std.mem.eql(u8, key, "lcd")) {
                cfg.fonts.smoothing = if (value) .subpixel else .grayscale;
                continue;
            }
            if (std.mem.eql(u8, key, "ligatures")) {
                cfg.fonts.ligatures = value;
                continue;
            }
        }
    }
}

fn applyFontFallbacksTable(cfg: *config.Config, api: Api, state: *State, table_idx: c_int) !void {
    api.push_nil(state);
    while (api.next(state, table_idx) != 0) {
        defer pop(api, state, 1);
        if (@as(LuaType, @fromBackingInt(@intCast(api.value_type(state, -1)))) != .string) continue;

        var value_len: usize = 0;
        const value_ptr = api.to_lstring(state, -1, &value_len) orelse continue;
        try cfg.addFontFallback(value_ptr[0..value_len]);
    }
}

fn applyUiFontFallbacksTable(cfg: *config.Config, api: Api, state: *State, table_idx: c_int) !void {
    api.push_nil(state);
    while (api.next(state, table_idx) != 0) {
        defer pop(api, state, 1);
        if (@as(LuaType, @fromBackingInt(@intCast(api.value_type(state, -1)))) != .string) continue;

        var value_len: usize = 0;
        const value_ptr = api.to_lstring(state, -1, &value_len) orelse continue;
        try cfg.addUiFontFallback(value_ptr[0..value_len]);
    }
}

fn applyUiFontTable(cfg: *config.Config, api: Api, state: *State, table_idx: c_int) !void {
    api.push_nil(state);
    while (api.next(state, table_idx) != 0) {
        defer pop(api, state, 1);

        if (@as(LuaType, @fromBackingInt(@intCast(api.value_type(state, -2)))) != .string) continue;
        var key_len: usize = 0;
        const key_ptr = api.to_lstring(state, -2, &key_len) orelse continue;
        const key = key_ptr[0..key_len];
        const value_type: LuaType = @fromBackingInt(@intCast(api.value_type(state, -1)));

        if (std.mem.eql(u8, key, "fallbacks") and value_type == .table) {
            cfg.clearUiFontFallbacks();
            const fallbacks_idx = absoluteIndex(api, state, -1);
            try applyUiFontFallbacksTable(cfg, api, state, fallbacks_idx);
            continue;
        }

        if (value_type == .string) {
            var value_len: usize = 0;
            const value_ptr = api.to_lstring(state, -1, &value_len) orelse continue;
            const value = value_ptr[0..value_len];

            if (std.mem.eql(u8, key, "family")) {
                try cfg.setUiFontFamily(value);
                continue;
            }
            if (std.mem.eql(u8, key, "regular")) {
                try cfg.setUiFontRegular(value);
                continue;
            }
            if (std.mem.eql(u8, key, "bold")) {
                try cfg.setUiFontBold(value);
                continue;
            }
        }

        if (value_type == .number) {
            const value = api.to_number(state, -1);
            if (!std.math.isFinite(value)) continue;
            if (std.mem.eql(u8, key, "size")) {
                if (value > 0) cfg.setUiFontSize(@floatCast(value));
                continue;
            }
            if (std.mem.eql(u8, key, "line_height")) {
                if (value > 0) cfg.setUiFontLineHeight(@floatCast(value));
                continue;
            }
            if (std.mem.eql(u8, key, "embolden")) {
                cfg.setUiFontEmbolden(@floatCast(value));
                continue;
            }
            if (std.mem.eql(u8, key, "regular_embolden")) {
                cfg.setUiFontRegularEmbolden(@floatCast(value));
                continue;
            }
            if (std.mem.eql(u8, key, "bold_embolden")) {
                cfg.setUiFontBoldEmbolden(@floatCast(value));
                continue;
            }
        }
    }
}

pub fn asInt(comptime T: type, value: f64) !T {
    if (value < 0 or value > @as(f64, @floatFromInt(std.math.maxInt(T)))) {
        return error.OutOfRange;
    }
    return @intFromFloat(value);
}

pub fn parseHexColor(text: []const u8) ?ghostty.ColorRgb {
    if (text.len != 7 or text[0] != '#') return null;
    const r = std.fmt.parseInt(u8, text[1..3], 16) catch return null;
    const g = std.fmt.parseInt(u8, text[3..5], 16) catch return null;
    const b = std.fmt.parseInt(u8, text[5..7], 16) catch return null;
    return .{ .r = r, .g = g, .b = b };
}

fn applyHexColor(cfg: *config.Config, key: []const u8, value: []const u8) bool {
    const color = parseHexColor(value) orelse return false;
    if (std.mem.eql(u8, key, "top_bar_bg")) {
        cfg.top_bar_bg = color;
        return true;
    }
    if (std.mem.eql(u8, key, "bottom_bar_bg")) {
        cfg.bottom_bar_bg = color;
        return true;
    }
    if (std.mem.eql(u8, key, "foreground")) {
        cfg.terminal_theme.enabled = true;
        cfg.terminal_theme.foreground = color;
        return true;
    }
    if (std.mem.eql(u8, key, "background")) {
        cfg.terminal_theme.enabled = true;
        cfg.terminal_theme.background = color;
        return true;
    }
    if (std.mem.eql(u8, key, "cursor_bg")) {
        cfg.terminal_theme.enabled = true;
        cfg.terminal_theme.cursor = color;
        return true;
    }
    if (std.mem.eql(u8, key, "cursor_fg")) {
        cfg.terminal_theme.enabled = true;
        cfg.terminal_theme.cursor_fg = color;
        return true;
    }
    if (std.mem.eql(u8, key, "selection_fg")) {
        cfg.terminal_theme.enabled = true;
        cfg.terminal_theme.selection_fg = color;
        return true;
    }
    if (std.mem.eql(u8, key, "selection_bg")) {
        cfg.terminal_theme.enabled = true;
        cfg.terminal_theme.selection_bg = color;
        return true;
    }
    if (std.mem.eql(u8, key, "scrollbar_thumb")) {
        cfg.scrollbar.thumb_color = color;
        cfg.scrollbar.thumb_hover_color = color;
        return true;
    }
    return false;
}

fn applyPaletteArray(cfg: *config.Config, api: Api, state: *State, table_idx: c_int, start: usize, count: usize) !void {
    var i: usize = 0;
    while (i < count) : (i += 1) {
        api.rawgeti(state, table_idx, @intCast(i + 1));
        defer pop(api, state, 1);
        if (@as(LuaType, @fromBackingInt(@intCast(api.value_type(state, -1)))) != .string) continue;

        var value_len: usize = 0;
        const value_ptr = api.to_lstring(state, -1, &value_len) orelse continue;
        const color = parseHexColor(value_ptr[0..value_len]) orelse continue;
        cfg.terminal_theme.enabled = true;
        cfg.terminal_theme.palette[start + i] = color;
    }
}

fn applyIndexedPalette(cfg: *config.Config, api: Api, state: *State, table_idx: c_int) !void {
    api.push_nil(state);
    while (api.next(state, table_idx) != 0) {
        defer pop(api, state, 1);

        const key_type: LuaType = @fromBackingInt(@intCast(api.value_type(state, -2)));
        const value_type: LuaType = @fromBackingInt(@intCast(api.value_type(state, -1)));
        if (key_type != .number or value_type != .string) continue;

        const key_num = api.to_number(state, -2);
        const palette_index = asInt(u8, key_num) catch continue;

        var value_len: usize = 0;
        const value_ptr = api.to_lstring(state, -1, &value_len) orelse continue;
        const color = parseHexColor(value_ptr[0..value_len]) orelse continue;
        cfg.terminal_theme.enabled = true;
        cfg.terminal_theme.palette[palette_index] = color;
    }
}

fn applyThemeTable(cfg: *config.Config, api: Api, state: *State, table_idx: c_int) !void {
    api.push_nil(state);
    while (api.next(state, table_idx) != 0) {
        defer pop(api, state, 1);

        var key_len: usize = 0;
        const key_ptr = api.to_lstring(state, -2, &key_len) orelse continue;
        const key = key_ptr[0..key_len];
        const value_type: LuaType = @fromBackingInt(@intCast(api.value_type(state, -1)));

        if (std.mem.eql(u8, key, "ansi") and value_type == .table) {
            const ansi_idx = absoluteIndex(api, state, -1);
            try applyPaletteArray(cfg, api, state, ansi_idx, 0, 8);
            continue;
        }

        if (std.mem.eql(u8, key, "brights") and value_type == .table) {
            const brights_idx = absoluteIndex(api, state, -1);
            try applyPaletteArray(cfg, api, state, brights_idx, 8, 8);
            continue;
        }

        if (std.mem.eql(u8, key, "indexed") and value_type == .table) {
            const indexed_idx = absoluteIndex(api, state, -1);
            try applyIndexedPalette(cfg, api, state, indexed_idx);
            continue;
        }

        if (std.mem.eql(u8, key, "scrollbar") and value_type == .table) {
            const scrollbar_idx = absoluteIndex(api, state, -1);
            try applyScrollbarThemeTable(cfg, api, state, scrollbar_idx);
            continue;
        }

        if (value_type != .string) continue;

        var value_len: usize = 0;
        const value_ptr = api.to_lstring(state, -1, &value_len) orelse continue;
        _ = applyHexColor(cfg, key, value_ptr[0..value_len]);
    }
}

fn applyScrollbarThemeTable(cfg: *config.Config, api: Api, state: *State, table_idx: c_int) !void {
    api.push_nil(state);
    while (api.next(state, table_idx) != 0) {
        defer pop(api, state, 1);

        var key_len: usize = 0;
        const key_ptr = api.to_lstring(state, -2, &key_len) orelse continue;
        const key = key_ptr[0..key_len];
        const value_type: LuaType = @fromBackingInt(@intCast(api.value_type(state, -1)));

        if (value_type == .boolean) {
            const value = api.to_boolean(state, -1) != 0;
            if (std.mem.eql(u8, key, "enabled")) {
                cfg.scrollbar.enabled = value;
                continue;
            }
            if (std.mem.eql(u8, key, "jump_to_click")) {
                cfg.scrollbar.jump_to_click = value;
                continue;
            }
        }

        if (value_type == .number) {
            const value = api.to_number(state, -1);
            if (std.mem.eql(u8, key, "width")) {
                cfg.scrollbar.width = try asInt(u32, value);
                continue;
            }
            if (std.mem.eql(u8, key, "min_thumb_size")) {
                cfg.scrollbar.min_thumb_size = try asInt(u32, value);
                continue;
            }
            if (std.mem.eql(u8, key, "margin")) {
                cfg.scrollbar.margin = try asInt(u32, value);
                continue;
            }
        }

        if (value_type != .string) continue;

        var value_len: usize = 0;
        const value_ptr = api.to_lstring(state, -1, &value_len) orelse continue;
        const color = parseHexColor(value_ptr[0..value_len]) orelse continue;
        if (std.mem.eql(u8, key, "track")) {
            cfg.scrollbar.track_color = color;
            continue;
        }
        if (std.mem.eql(u8, key, "thumb")) {
            cfg.scrollbar.thumb_color = color;
            continue;
        }
        if (std.mem.eql(u8, key, "thumb_hover")) {
            cfg.scrollbar.thumb_hover_color = color;
            continue;
        }
        if (std.mem.eql(u8, key, "thumb_active")) {
            cfg.scrollbar.thumb_active_color = color;
            continue;
        }
        if (std.mem.eql(u8, key, "border")) {
            cfg.scrollbar.border_color = color;
            continue;
        }
    }
}
