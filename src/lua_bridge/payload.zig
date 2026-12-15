const std = @import("std");
const bar = @import("../ui/bar.zig");
const fastmem = @import("../fastmem.zig");
const ghostty = @import("../term/ghostty.zig");
const config_mod = @import("config.zig");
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
const BuiltInPayload = bridge.BuiltInPayload;
const deinitJsonValue = bridge.deinitJsonValue;
const parseHexColor = config_mod.parseHexColor;

pub fn luaValueToJson(allocator: std.mem.Allocator, api: Api, state: *State, idx: c_int) anyerror!std.json.Value {
    const abs_idx = absoluteIndex(api, state, idx);
    const value_type: LuaType = @fromBackingInt(@intCast(api.value_type(state, abs_idx)));
    switch (value_type) {
        .nil_type => return .null,
        .boolean => return .{ .bool = api.to_boolean(state, abs_idx) != 0 },
        .number => {
            const num = api.to_number(state, abs_idx);
            // maxInt(i64) rounds up to 2^63 as f64; that endpoint cannot be
            // converted back to i64. Preserve it (and larger values) as floats.
            if (std.math.floor(num) == num and num >= @as(f64, @floatFromInt(std.math.minInt(i64))) and num < -@as(f64, @floatFromInt(std.math.minInt(i64)))) {
                return .{ .integer = @intFromFloat(num) };
            }
            return .{ .float = num };
        },
        .string => {
            var len: usize = 0;
            const ptr = api.to_lstring(state, abs_idx, &len) orelse return .null;
            return .{ .string = try allocator.dupe(u8, ptr[0..len]) };
        },
        .table => return try luaTableToJson(allocator, api, state, abs_idx),
        else => return error.UnsupportedLuaType,
    }
}

pub fn luaTableToJson(allocator: std.mem.Allocator, api: Api, state: *State, table_idx: c_int) anyerror!std.json.Value {
    const abs_idx = absoluteIndex(api, state, table_idx);
    var max_numeric_key: usize = 0;
    var numeric_key_count: usize = 0;
    var has_non_numeric = false;

    api.push_nil(state);
    while (api.next(state, abs_idx) != 0) {
        defer pop(api, state, 1);
        const key_type: LuaType = @fromBackingInt(@intCast(api.value_type(state, -2)));
        switch (key_type) {
            .number => {
                const n = api.to_number(state, -2);
                if (std.math.floor(n) != n or n < 1) {
                    has_non_numeric = true;
                } else {
                    const k: usize = @intFromFloat(n);
                    numeric_key_count += 1;
                    if (k > max_numeric_key) max_numeric_key = k;
                }
            },
            .string => has_non_numeric = true,
            else => return error.UnsupportedLuaTableKey,
        }
    }

    if (!has_non_numeric and numeric_key_count > 0 and max_numeric_key == numeric_key_count) {
        var array = std.json.Array.init(allocator);
        errdefer {
            for (array.items) |item| deinitJsonValue(allocator, item);
            array.deinit();
        }
        var index: usize = 1;
        while (index <= max_numeric_key) : (index += 1) {
            api.push_number(state, @floatFromInt(index));
            api.get_table(state, abs_idx);
            defer pop(api, state, 1);
            try array.append(try luaValueToJson(allocator, api, state, -1));
        }
        return .{ .array = array };
    }

    var object = try std.json.ObjectMap.init(allocator, &.{}, &.{});
    errdefer {
        var it = object.iterator();
        while (it.next()) |entry| {
            allocator.free(entry.key_ptr.*);
            deinitJsonValue(allocator, entry.value_ptr.*);
        }
        object.deinit(allocator);
    }

    api.push_nil(state);
    while (api.next(state, abs_idx) != 0) {
        defer pop(api, state, 1);
        const key_type: LuaType = @fromBackingInt(@intCast(api.value_type(state, -2)));
        const key = switch (key_type) {
            .string => blk: {
                var len: usize = 0;
                const ptr = api.to_lstring(state, -2, &len) orelse return error.UnsupportedLuaTableKey;
                break :blk try allocator.dupe(u8, ptr[0..len]);
            },
            .number => blk: {
                const num = api.to_number(state, -2);
                break :blk try std.fmt.allocPrint(allocator, "{d}", .{@as(i64, @intFromFloat(num))});
            },
            else => return error.UnsupportedLuaTableKey,
        };
        errdefer allocator.free(key);
        try object.put(allocator, key, try luaValueToJson(allocator, api, state, -1));
    }

    return .{ .object = object };
}

pub fn pushJsonValue(allocator: std.mem.Allocator, api: Api, state: *State, value: std.json.Value) !void {
    switch (value) {
        .null => api.push_nil(state),
        .bool => |v| api.push_boolean(state, if (v) 1 else 0),
        .integer => |v| api.push_number(state, @floatFromInt(v)),
        .float => |v| api.push_number(state, v),
        .number_string => |v| {
            // std.json retains integer tokens outside i64 as number strings.
            // Lua has doubles, so finite values must still round-trip as numbers.
            const n = std.fmt.parseFloat(f64, v) catch {
                api.push_lstring(state, v.ptr, v.len);
                return;
            };
            if (std.math.isFinite(n)) api.push_number(state, n) else api.push_lstring(state, v.ptr, v.len);
        },
        .string => |v| api.push_lstring(state, v.ptr, v.len),
        .array => |arr| {
            api.create_table(state, @intCast(arr.items.len), 0);
            for (arr.items, 0..) |item, idx| {
                try pushJsonValue(allocator, api, state, item);
                api.rawseti(state, -2, @intCast(idx + 1));
            }
        },
        .object => |obj| {
            api.create_table(state, 0, @intCast(obj.count()));
            var it = obj.iterator();
            while (it.next()) |entry| {
                api.push_lstring(state, entry.key_ptr.*.ptr, entry.key_ptr.*.len);
                try pushJsonValue(allocator, api, state, entry.value_ptr.*);
                api.set_table(state, -3);
            }
        },
    }
}

pub fn pushOwnedString(allocator: std.mem.Allocator, api: Api, state: *State, value: []const u8) !void {
    const zvalue = try allocator.dupeSentinel(u8, value, 0);
    defer allocator.free(zvalue);
    api.push_string(state, zvalue);
}

pub fn pushFileDropPayload(allocator: std.mem.Allocator, api: Api, state: *State, paths: []const []const u8, pane_id: usize, x: f32, y: f32, text: []const u8) !void {
    api.create_table(state, 0, 5);
    api.create_table(state, 0, @intCast(paths.len));
    for (paths, 0..) |path, index| {
        try pushOwnedString(allocator, api, state, path);
        api.rawseti(state, -2, @intCast(index + 1));
    }
    api.set_field(state, -2, "paths");
    api.push_number(state, @floatFromInt(pane_id));
    api.set_field(state, -2, "pane_id");
    api.push_number(state, x);
    api.set_field(state, -2, "x");
    api.push_number(state, y);
    api.set_field(state, -2, "y");
    try pushOwnedString(allocator, api, state, text);
    api.set_field(state, -2, "text");
}

pub fn pushBuiltInPayload(allocator: std.mem.Allocator, api: Api, state: *State, payload: BuiltInPayload) !void {
    switch (payload) {
        .none => api.create_table(state, 0, 0),
        .tab_id => |tab_id| {
            api.create_table(state, 0, 1);
            api.push_number(state, @floatFromInt(tab_id));
            api.set_field(state, -2, "tab_id");
        },
        .workspace_index => |workspace_index| {
            api.create_table(state, 0, 1);
            api.push_number(state, @floatFromInt(workspace_index));
            api.set_field(state, -2, "workspace_index");
        },
        .pane_id => |pane_id| {
            api.create_table(state, 0, 1);
            api.push_number(state, @floatFromInt(pane_id));
            api.set_field(state, -2, "pane_id");
        },
        .pane_exited => |value| {
            api.create_table(state, 0, 2);
            api.push_number(state, @floatFromInt(value.pane_id));
            api.set_field(state, -2, "pane_id");
            if (value.status) |status| {
                api.push_number(state, @floatFromInt(status));
            } else {
                api.push_nil(state);
            }
            api.set_field(state, -2, "status");
        },
        .pane_layout_changed => |value| {
            api.create_table(state, 0, 1);
            api.push_number(state, @floatFromInt(value.pane_id));
            api.set_field(state, -2, "pane_id");
        },
        .pane_title_changed => |value| {
            api.create_table(state, 0, 3);
            api.push_number(state, @floatFromInt(value.pane_id));
            api.set_field(state, -2, "pane_id");
            try pushOwnedString(allocator, api, state, value.old_title);
            api.set_field(state, -2, "old_title");
            try pushOwnedString(allocator, api, state, value.new_title);
            api.set_field(state, -2, "new_title");
        },
        .pane_cwd_changed => |value| {
            api.create_table(state, 0, 3);
            api.push_number(state, @floatFromInt(value.pane_id));
            api.set_field(state, -2, "pane_id");
            try pushOwnedString(allocator, api, state, value.old_cwd);
            api.set_field(state, -2, "old_cwd");
            try pushOwnedString(allocator, api, state, value.new_cwd);
            api.set_field(state, -2, "new_cwd");
        },
        .pane_foreground_process_changed => |value| {
            api.create_table(state, 0, 3);
            api.push_number(state, @floatFromInt(value.pane_id));
            api.set_field(state, -2, "pane_id");
            try pushOwnedString(allocator, api, state, value.old_process);
            api.set_field(state, -2, "old_process");
            try pushOwnedString(allocator, api, state, value.new_process);
            api.set_field(state, -2, "new_process");
        },
        .term_notification => |value| {
            api.create_table(state, 0, 7);
            api.push_number(state, @floatFromInt(value.pane_id));
            api.set_field(state, -2, "pane_id");
            try pushOwnedString(allocator, api, state, value.title);
            api.set_field(state, -2, "title");
            try pushOwnedString(allocator, api, state, value.message);
            api.set_field(state, -2, "message");
            try pushOwnedString(allocator, api, state, value.level);
            api.set_field(state, -2, "level");
            if (value.id) |id| {
                try pushOwnedString(allocator, api, state, id);
                api.set_field(state, -2, "id");
            }
            if (value.ttl_ms) |ttl_ms| {
                api.push_number(state, @floatFromInt(ttl_ms));
                api.set_field(state, -2, "ttl_ms");
            }
            api.push_boolean(state, if (value.close) 1 else 0);
            api.set_field(state, -2, "close");
        },
        .window_size => |value| {
            api.create_table(state, 0, 4);
            api.push_number(state, @floatFromInt(value.rows));
            api.set_field(state, -2, "rows");
            api.push_number(state, @floatFromInt(value.cols));
            api.set_field(state, -2, "cols");
            api.push_number(state, @floatFromInt(value.width));
            api.set_field(state, -2, "width");
            api.push_number(state, @floatFromInt(value.height));
            api.set_field(state, -2, "height");
        },
        .key_unhandled => |value| {
            api.create_table(state, 0, 2);
            try pushOwnedString(allocator, api, state, value.key);
            api.set_field(state, -2, "key");
            api.push_number(state, @floatFromInt(value.mods));
            api.set_field(state, -2, "mods");
        },
        .files_dropped => |value| {
            try pushFileDropPayload(allocator, api, state, value.paths, value.pane_id, value.x, value.y, value.text);
        },
        .session_takeover => |value| {
            api.create_table(state, 0, 3);
            api.push_number(state, @floatFromInt(value.workspace_id));
            api.set_field(state, -2, "workspace_id");
            try pushOwnedString(allocator, api, state, value.phase);
            api.set_field(state, -2, "phase");
            if (value.reason) |reason| {
                try pushOwnedString(allocator, api, state, reason);
                api.set_field(state, -2, "reason");
            }
        },
        .terminal_menu => |value| {
            api.create_table(state, 0, 3);
            api.push_number(state, @floatFromInt(value.pane_id));
            api.set_field(state, -2, "pane_id");
            api.push_number(state, value.x);
            api.set_field(state, -2, "x");
            api.push_number(state, value.y);
            api.set_field(state, -2, "y");
        },
        .topbar_node, .bottombar_node, .sidebar_node => |value| {
            api.create_table(state, 0, 3);
            try pushOwnedString(allocator, api, state, value.id);
            api.set_field(state, -2, "id");
            api.push_number(state, @floatFromInt(value.mods));
            api.set_field(state, -2, "mods");
            api.push_boolean(state, if (value.shifted) 1 else 0);
            api.set_field(state, -2, "shifted");
            if (value.bounds) |bounds| {
                api.create_table(state, 0, 4);
                inline for (.{ "x", "y", "width", "height" }) |field| {
                    api.push_number(state, @field(bounds, field));
                    api.set_field(state, -2, field);
                }
                api.set_field(state, -2, "bounds");
            }
            if (value.tab_id) |id| {
                api.push_number(state, @floatFromInt(id));
                api.set_field(state, -2, "tab_id");
            }
        },
        .overlay_node => |value| {
            api.create_table(state, 0, 2);
            try pushOwnedString(allocator, api, state, value.id);
            api.set_field(state, -2, "id");
            if (value.index > 0) {
                api.push_number(state, @floatFromInt(value.index));
            } else {
                api.push_nil(state);
            }
            api.set_field(state, -2, "index");
        },
        .overlay_scroll => |value| {
            api.create_table(state, 0, 3);
            try pushOwnedString(allocator, api, state, value.id);
            api.set_field(state, -2, "id");
            api.push_number(state, value.delta);
            api.set_field(state, -2, "delta");
            api.push_number(state, @floatFromInt(value.index));
            api.set_field(state, -2, "index");
        },
        .overlay_scrollbar => |value| {
            api.create_table(state, 0, 3);
            try pushOwnedString(allocator, api, state, value.id);
            api.set_field(state, -2, "id");
            api.push_number(state, value.ratio);
            api.set_field(state, -2, "ratio");
            api.push_number(state, @floatFromInt(value.index));
            api.set_field(state, -2, "index");
        },
        .copy_mode => |value| {
            api.create_table(state, 0, 6);
            api.push_boolean(state, if (value.active) 1 else 0);
            api.set_field(state, -2, "active");
            try pushOwnedString(allocator, api, state, value.query);
            api.set_field(state, -2, "query");
            api.push_number(state, @floatFromInt(value.match_count));
            api.set_field(state, -2, "match_count");
            if (value.match_index) |match_index| {
                api.push_number(state, @floatFromInt(match_index + 1));
            } else {
                api.push_nil(state);
            }
            api.set_field(state, -2, "match_index");
            api.push_boolean(state, if (value.selecting) 1 else 0);
            api.set_field(state, -2, "selecting");
            api.push_boolean(state, if (value.block) 1 else 0);
            api.set_field(state, -2, "block");
        },
        .quick_select => |value| {
            api.create_table(state, 0, 2);
            api.push_boolean(state, if (value.active) 1 else 0);
            api.set_field(state, -2, "active");
            try pushOwnedString(allocator, api, state, value.action);
            api.set_field(state, -2, "action");
        },
        .terminal_find => |value| {
            api.create_table(state, 0, 7);
            api.push_number(state, @floatFromInt(value.pane_id));
            api.set_field(state, -2, "pane_id");
            api.push_number(state, @floatFromInt(value.session));
            api.set_field(state, -2, "session");
            api.push_boolean(state, if (value.active) 1 else 0);
            api.set_field(state, -2, "active");
            try pushOwnedString(allocator, api, state, value.query);
            api.set_field(state, -2, "query");
            api.push_number(state, @floatFromInt(value.match_count));
            api.set_field(state, -2, "match_count");
            if (value.match_index) |i| api.push_number(state, @floatFromInt(i)) else api.push_nil(state);
            api.set_field(state, -2, "match_index");
            api.push_boolean(state, if (value.complete) 1 else 0);
            api.set_field(state, -2, "complete");
        },
        .clipboard_read_request => |value| {
            api.create_table(state, 0, 2);
            api.push_number(state, @floatFromInt(value.pane_id));
            api.set_field(state, -2, "pane_id");
            api.push_number(state, @floatFromInt(value.generation));
            api.set_field(state, -2, "generation");
        },
        .paste_blocked => |value| {
            api.create_table(state, 0, 5);
            api.push_number(state, @floatFromInt(value.pane_id));
            api.set_field(state, -2, "pane_id");
            api.push_number(state, @floatFromInt(value.generation));
            api.set_field(state, -2, "generation");
            api.push_number(state, @floatFromInt(value.bytes));
            api.set_field(state, -2, "bytes");
            api.push_number(state, @floatFromInt(value.lines));
            api.set_field(state, -2, "lines");
            try pushOwnedString(allocator, api, state, value.reason);
            api.set_field(state, -2, "reason");
        },
        .quick_select_action => |value| {
            api.create_table(state, 0, 4);
            try pushOwnedString(allocator, api, state, value.text);
            api.set_field(state, -2, "text");
            try pushOwnedString(allocator, api, state, value.kind);
            api.set_field(state, -2, "kind");
            try pushOwnedString(allocator, api, state, value.action);
            api.set_field(state, -2, "action");
            if (value.pattern_index) |pattern_index| {
                api.push_number(state, @floatFromInt(pattern_index));
            } else {
                api.push_nil(state);
            }
            api.set_field(state, -2, "pattern_index");
        },
        .session_handoff => |value| {
            api.create_table(state, 0, 3);
            try pushOwnedString(allocator, api, state, value.from);
            api.set_field(state, -2, "from");
            try pushOwnedString(allocator, api, state, value.to);
            api.set_field(state, -2, "to");
            api.push_boolean(state, if (value.ok) 1 else 0);
            api.set_field(state, -2, "ok");
        },
        .session_notice => |value| {
            api.create_table(state, 0, 6);
            api.push_number(state, @floatFromInt(value.id));
            api.set_field(state, -2, "id");
            if (value.close) {
                api.push_boolean(state, 1);
                api.set_field(state, -2, "close");
                return;
            }
            api.push_boolean(state, if (value.connecting) 1 else 0);
            api.set_field(state, -2, "connecting");
            try pushOwnedString(allocator, api, state, value.level);
            api.set_field(state, -2, "level");
            try pushOwnedString(allocator, api, state, value.title);
            api.set_field(state, -2, "title");
            try pushOwnedString(allocator, api, state, value.message);
            api.set_field(state, -2, "message");
        },
        .workspace_closed => |value| {
            api.create_table(state, 0, 4);
            if (value.name) |name| {
                try pushOwnedString(allocator, api, state, name);
                api.set_field(state, -2, "name");
            }
            if (value.session_id) |id| {
                try pushOwnedString(allocator, api, state, id);
                api.set_field(state, -2, "session_id");
                if (value.session_host) |host| {
                    try pushOwnedString(allocator, api, state, host);
                    api.set_field(state, -2, "session_host");
                }
                api.push_boolean(state, if (value.session_ended) 1 else 0);
                api.set_field(state, -2, "session_ended");
            }
        },
        .workspace_resumed => |value| {
            api.create_table(state, 0, 3);
            api.push_number(state, @floatFromInt(value.workspace_id));
            api.set_field(state, -2, "workspace_id");
            try pushOwnedString(allocator, api, state, value.session_id);
            api.set_field(state, -2, "session_id");
            api.create_table(state, @intCast(value.panes.len), 0);
            for (value.panes, 1..) |pane, index| {
                api.create_table(state, 0, 2);
                api.push_number(state, @floatFromInt(pane.id));
                api.set_field(state, -2, "owner_pane_id");
                try pushOwnedString(allocator, api, state, if (pane.resume_outcome) |outcome| @tagName(outcome) else "unknown");
                api.set_field(state, -2, "outcome");
                api.rawseti(state, -2, @intCast(index));
            }
            api.set_field(state, -2, "panes");
        },
        .resume_record => |value| {
            api.create_table(state, 0, 3);
            api.push_number(state, @floatFromInt(value.pane_id));
            api.set_field(state, -2, "pane_id");
            try pushOwnedString(allocator, api, state, @tagName(value.record.action));
            api.set_field(state, -2, "action");
            if (value.record.reason) |reason| {
                try pushOwnedString(allocator, api, state, reason);
                api.set_field(state, -2, "reason");
            }
        },
    }
}

pub fn parseColorField(api: Api, state: *State, table_idx: c_int, field: [*:0]const u8) ?ghostty.ColorRgb {
    api.get_field(state, table_idx, field);
    defer pop(api, state, 1);
    if (@as(LuaType, @fromBackingInt(@intCast(api.value_type(state, -1)))) != .string) return null;
    var len: usize = 0;
    const ptr = api.to_lstring(state, -1, &len) orelse return null;
    return parseHexColor(ptr[0..len]);
}

pub fn parseSegmentArray(api: Api, state: *State, seg_buf: []bar.Segment, text_buf: []u8, table_idx: c_int) []bar.Segment {
    var seg_count: usize = 0;
    var text_used: usize = 0;
    const abs_idx = absoluteIndex(api, state, table_idx);

    api.push_nil(state);
    while (api.next(state, abs_idx) != 0) {
        defer pop(api, state, 1);
        if (seg_count >= seg_buf.len) {
            pop(api, state, 1);
            break;
        }
        if (@as(LuaType, @fromBackingInt(@intCast(api.value_type(state, -1)))) != .table) continue;

        var seg = bar.Segment{ .text = "" };
        api.get_field(state, -1, "text");
        if (@as(LuaType, @fromBackingInt(@intCast(api.value_type(state, -1)))) == .string) {
            var len: usize = 0;
            if (api.to_lstring(state, -1, &len)) |ptr| {
                if (text_used + len <= text_buf.len) {
                    fastmem.copy(u8, text_buf[text_used .. text_used + len], ptr[0..len]);
                    seg.text = text_buf[text_used .. text_used + len];
                    text_used += len;
                }
            }
        }
        pop(api, state, 1);

        api.get_field(state, -1, "bold");
        seg.bold = api.to_boolean(state, -1) != 0;
        pop(api, state, 1);

        seg.fg = parseColorField(api, state, -1, "fg");
        seg.bg = parseColorField(api, state, -1, "bg");
        api.get_field(state, -1, "id");
        if (@as(LuaType, @fromBackingInt(@intCast(api.value_type(state, -1)))) == .string) {
            var len: usize = 0;
            if (api.to_lstring(state, -1, &len)) |ptr| {
                if (text_used + len <= text_buf.len) {
                    fastmem.copy(u8, text_buf[text_used .. text_used + len], ptr[0..len]);
                    seg.id = text_buf[text_used .. text_used + len];
                    text_used += len;
                }
            }
        }
        pop(api, state, 1);

        api.get_field(state, -1, "spacer");
        seg.spacer = api.to_boolean(state, -1) != 0;
        pop(api, state, 1);

        api.get_field(state, -1, "radius");
        if (@as(LuaType, @fromBackingInt(@intCast(api.value_type(state, -1)))) == .number) {
            seg.radius = @floatCast(api.to_number(state, -1));
        }
        pop(api, state, 1);

        api.get_field(state, -1, "background_extend");
        if (@as(LuaType, @fromBackingInt(@intCast(api.value_type(state, -1)))) == .number) {
            const count = api.to_number(state, -1);
            if (std.math.isFinite(count)) seg.background_extend = @intFromFloat(std.math.clamp(count, 0, 32));
        }
        pop(api, state, 1);

        seg.border = parseColorField(api, state, -1, "border");
        api.get_field(state, -1, "padding");
        if (@as(LuaType, @fromBackingInt(@intCast(api.value_type(state, -1)))) == .table) {
            inline for (.{ "top", "right", "bottom", "left" }) |edge| {
                api.get_field(state, -1, edge);
                if (@as(LuaType, @fromBackingInt(@intCast(api.value_type(state, -1)))) == .number) {
                    const px = api.to_number(state, -1);
                    if (std.math.isFinite(px)) @field(seg.padding, edge) = @floatCast(std.math.clamp(px, 0, 4096));
                }
                pop(api, state, 1);
            }
        }
        pop(api, state, 1);

        api.get_field(state, -1, "border_size");
        if (@as(LuaType, @fromBackingInt(@intCast(api.value_type(state, -1)))) == .number) {
            seg.border_size = @max(@as(f32, 0.0), @as(f32, @floatCast(api.to_number(state, -1))));
        }
        pop(api, state, 1);

        if (seg.text.len > 0 or seg.spacer) {
            seg_buf[seg_count] = seg;
            seg_count += 1;
        }
    }

    return seg_buf[0..seg_count];
}

pub fn parseLabelResult(api: Api, state: *State, out_buf: []u8, fallback: []const u8) bar.Segment {
    const value_type: LuaType = @fromBackingInt(@intCast(api.value_type(state, -1)));
    if (value_type == .string) {
        var len: usize = 0;
        if (api.to_lstring(state, -1, &len)) |ptr| {
            const n = @min(len, out_buf.len);
            fastmem.copy(u8, out_buf[0..n], ptr[0..n]);
            return .{ .text = out_buf[0..n] };
        }
        return .{ .text = fallback };
    }

    if (value_type != .table) return .{ .text = fallback };

    var seg = bar.Segment{ .text = fallback };

    api.get_field(state, -1, "text");
    if (@as(LuaType, @fromBackingInt(@intCast(api.value_type(state, -1)))) == .string) {
        var len: usize = 0;
        if (api.to_lstring(state, -1, &len)) |ptr| {
            const n = @min(len, out_buf.len);
            fastmem.copy(u8, out_buf[0..n], ptr[0..n]);
            seg.text = out_buf[0..n];
        }
    }
    pop(api, state, 1);

    api.get_field(state, -1, "bold");
    seg.bold = api.to_boolean(state, -1) != 0;
    pop(api, state, 1);

    seg.fg = parseColorField(api, state, -1, "fg");
    seg.bg = parseColorField(api, state, -1, "bg");
    return seg;
}
