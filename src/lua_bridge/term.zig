const std = @import("std");
const Pane = @import("../pane.zig").Pane;
const payload_mod = @import("payload.zig");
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
const PaneContentInfo = bridge.PaneContentInfo;
const lua_checkstack = bridge.lua_checkstack;
const luaFunctionFieldRef = bridge.luaFunctionFieldRef;
const luaStringField = @import("config.zig").luaStringField;
const pushOwnedString = payload_mod.pushOwnedString;
const pushJsonValue = payload_mod.pushJsonValue;

pub fn luaNonNegativeIntegerField(api: Api, state: *State, table_idx: c_int, field: [:0]const u8) ?usize {
    api.get_field(state, table_idx, field);
    defer pop(api, state, 1);
    if (@as(LuaType, @fromBackingInt(@intCast(api.value_type(state, -1)))) != .number) return null;
    const value = api.to_number(state, -1);
    if (value < 0 or value > @as(f64, @floatFromInt(std.math.maxInt(usize))) or @floor(value) != value) return null;
    return @intFromFloat(value);
}

/// hollow.new_tab([domain|string|opts])
pub fn l_new_tab(state: *State) callconv(.c) c_int {
    const ctx = bridgeContext(state);
    const api = ctx.api;
    var cwd: ?[]const u8 = null;
    var domain_name: ?[]const u8 = null;
    var command: ?[]const u8 = null;
    var callback_ref: c_int = LUA_NOREF;
    var insert_at_end = false;

    switch (@as(LuaType, @fromBackingInt(@intCast(api.value_type(state, 1))))) {
        .string => {
            var len: usize = 0;
            if (api.to_lstring(state, 1, &len)) |ptr| domain_name = ptr[0..len];
        },
        .table => {
            const opts_idx = absoluteIndex(api, state, 1);
            cwd = luaStringField(api, state, opts_idx, "cwd");
            domain_name = luaStringField(api, state, opts_idx, "domain");
            command = luaStringField(api, state, opts_idx, "command");
            callback_ref = luaFunctionFieldRef(api, state, opts_idx, "on_complete");
            api.get_field(state, opts_idx, "insert_at_end");
            insert_at_end = api.to_boolean(state, -1) != 0;
            pop(api, state, 1);
        },
        else => {},
    }

    const queued = if (ctx.app_callbacks) |cbs| cbs.new_tab(cbs.app, cwd, domain_name, command, callback_ref, insert_at_end) else false;
    if (!queued and callback_ref != LUA_NOREF) api.unref(state, LUA_REGISTRYINDEX, callback_ref);
    return 0;
}

pub fn l_close_tab(state: *State) callconv(.c) c_int {
    const ctx = bridgeContext(state);
    if (ctx.app_callbacks) |cbs| cbs.close_tab(cbs.app);
    return 0;
}

pub fn l_close_pane(state: *State) callconv(.c) c_int {
    const ctx = bridgeContext(state);
    if (ctx.app_callbacks) |cbs| cbs.close_pane(cbs.app);
    return 0;
}

pub fn l_next_tab(state: *State) callconv(.c) c_int {
    const ctx = bridgeContext(state);
    if (ctx.app_callbacks) |cbs| cbs.next_tab(cbs.app);
    return 0;
}

pub fn l_prev_tab(state: *State) callconv(.c) c_int {
    const ctx = bridgeContext(state);
    if (ctx.app_callbacks) |cbs| cbs.prev_tab(cbs.app);
    return 0;
}

pub fn l_new_workspace(state: *State) callconv(.c) c_int {
    const ctx = bridgeContext(state);
    const api = ctx.api;
    var cwd: ?[]const u8 = null;
    var domain_name: ?[]const u8 = null;
    var command: ?[]const u8 = null;
    var name: ?[]const u8 = null;
    var callback_ref: c_int = LUA_NOREF;

    switch (@as(LuaType, @fromBackingInt(@intCast(api.value_type(state, 1))))) {
        .string => {
            var len: usize = 0;
            if (api.to_lstring(state, 1, &len)) |ptr| cwd = ptr[0..len];
        },
        .table => {
            const opts_idx = absoluteIndex(api, state, 1);
            cwd = luaStringField(api, state, opts_idx, "cwd");
            domain_name = luaStringField(api, state, opts_idx, "domain");
            command = luaStringField(api, state, opts_idx, "command");
            name = luaStringField(api, state, opts_idx, "name");
            callback_ref = luaFunctionFieldRef(api, state, opts_idx, "on_complete");
        },
        else => {},
    }

    const queued = if (ctx.app_callbacks) |cbs| cbs.new_workspace(cbs.app, cwd, domain_name, command, name, callback_ref) else false;
    if (!queued and callback_ref != LUA_NOREF) api.unref(state, LUA_REGISTRYINDEX, callback_ref);
    return 0;
}

pub fn l_close_workspace(state: *State) callconv(.c) c_int {
    const ctx = bridgeContext(state);
    const api = ctx.api;
    const workspace_id = switch (@as(LuaType, @fromBackingInt(@intCast(api.value_type(state, 1))))) {
        .number => blk: {
            const value = @as(isize, @intFromFloat(api.to_number(state, 1)));
            if (value >= 0) break :blk @as(?usize, @intCast(value)) else break :blk null;
        },
        else => null,
    };
    if (ctx.app_callbacks) |cbs| cbs.close_workspace(cbs.app, workspace_id);
    return 0;
}

pub fn l_get_workspace_id(state: *State) callconv(.c) c_int {
    const ctx = bridgeContext(state);
    const api = ctx.api;
    const cbs = ctx.app_callbacks orelse {
        api.push_nil(state);
        return 1;
    };
    const idx: usize = if (@as(LuaType, @fromBackingInt(@intCast(api.value_type(state, 1)))) == .number)
        @as(usize, @intFromFloat(api.to_number(state, 1)))
    else
        0;
    api.push_integer(state, @intCast(cbs.get_workspace_id(cbs.app, idx)));
    return 1;
}

pub fn l_next_workspace(state: *State) callconv(.c) c_int {
    const ctx = bridgeContext(state);
    if (ctx.app_callbacks) |cbs| cbs.next_workspace(cbs.app);
    return 0;
}

pub fn l_prev_workspace(state: *State) callconv(.c) c_int {
    const ctx = bridgeContext(state);
    if (ctx.app_callbacks) |cbs| cbs.prev_workspace(cbs.app);
    return 0;
}

pub fn luaPaneIdArg(api: Api, state: *State, index: c_int) ?usize {
    if (api.value_type(state, index) != @backingInt(LuaType.number)) return null;
    return paneIdFromLuaNumber(api.to_number(state, index));
}

pub fn paneIdFromLuaNumber(n: f64) ?usize {
    const max_safe_integer: f64 = 9007199254740991;
    const max_usize: f64 = @floatFromInt(std.math.maxInt(usize));
    if (!std.math.isFinite(n) or n < 1 or n > max_safe_integer or n > max_usize or @floor(n) != n) return null;
    return @intFromFloat(n);
}

pub fn l_create_lua_pane(state: *State) callconv(.c) c_int {
    const ctx = bridgeContext(state);
    const api = ctx.api;
    const cbs = ctx.app_callbacks orelse return 0;
    const create = cbs.create_lua_pane orelse return 0;
    if (api.value_type(state, 1) != @backingInt(LuaType.table)) return 0;
    const direction = luaStringField(api, state, 1, "direction") orelse "vertical";
    api.get_field(state, 1, "ratio");
    const ratio: f32 = if (api.value_type(state, -1) == @backingInt(LuaType.number)) @floatCast(api.to_number(state, -1)) else 0.5;
    pop(api, state, 1);
    api.get_field(state, 1, "floating");
    const floating = api.to_boolean(state, -1) != 0;
    pop(api, state, 1);
    api.push_value(state, 1);
    const ref = api.ref(state, LUA_REGISTRYINDEX);
    const descriptor = luaStringField(api, state, 1, "_descriptor") orelse "{\"kind\":\"lua\"}";
    const id = create(cbs.app, ref, direction, ratio, floating, descriptor);
    if (id == 0) {
        api.unref(state, LUA_REGISTRYINDEX, ref);
        return 0;
    }
    api.push_number(state, @floatFromInt(id));
    return 1;
}

pub fn l_get_pane_content(state: *State) callconv(.c) c_int {
    const ctx = bridgeContext(state);
    const api = ctx.api;
    const cbs = ctx.app_callbacks orelse return 0;
    const getter = cbs.get_pane_content orelse return 0;
    const id = luaPaneIdArg(api, state, 1) orelse return 0;
    const info = getter(cbs.app, id, api.to_boolean(state, 2) != 0) orelse return 0;
    const top = api.get_top(state);
    pushPaneContent(ctx.allocator, api, state, info) catch {
        api.set_top(state, top);
        return api.raise_error(state, "pane descriptor unavailable");
    };
    return 1;
}

fn pushPaneContent(allocator: std.mem.Allocator, api: Api, state: *State, info: PaneContentInfo) !void {
    api.create_table(state, 0, 4);
    const kind = @tagName(info.kind);
    api.push_lstring(state, kind.ptr, kind.len);
    api.set_field(state, -2, "kind");
    if (info.resume_metadata) |value| {
        api.create_table(state, 0, 3);
        api.push_lstring(state, value.program.ptr, value.program.len);
        api.set_field(state, -2, "program");
        api.push_lstring(state, value.cwd.ptr, value.cwd.len);
        api.set_field(state, -2, "cwd");
        api.push_number(state, @floatFromInt(value.time));
        api.set_field(state, -2, "time");
        api.set_field(state, -2, "resume");
    }
    if (info.descriptor_json) |text| {
        // Pane snapshots query this often; typical descriptors fit on the stack.
        var buffer: [8192]u8 = undefined;
        var fallback: std.heap.BufferFirstAllocator = .init(&buffer, allocator);
        var arena = std.heap.ArenaAllocator.init(fallback.allocator());
        defer arena.deinit();
        const scratch = arena.allocator();
        const value = try std.json.parseFromSliceLeaky(std.json.Value, scratch, text, .{});
        if (value == .object) {
            inline for (.{ "module", "args" }) |field| if (value.object.get(field)) |item| {
                try pushJsonValue(scratch, api, state, item);
                api.set_field(state, -2, field);
            };
        }
    }
    api.push_boolean(state, if (info.hidden) 1 else 0);
    api.set_field(state, -2, "is_hidden");
    api.push_boolean(state, if (info.minimized) 1 else 0);
    api.set_field(state, -2, "is_minimized");
    if (info.edge) |edge| {
        api.push_lstring(state, edge.ptr, edge.len);
        api.set_field(state, -2, "edge");
    }
    if (info.dock_edge) |edge| {
        api.create_table(state, 0, 3);
        api.push_lstring(state, edge.ptr, edge.len);
        api.set_field(state, -2, "edge");
        const scope = info.dock_scope orelse "global";
        api.push_lstring(state, scope.ptr, scope.len);
        api.set_field(state, -2, "scope");
        if (info.dock_workspace_id != 0) {
            api.push_number(state, @floatFromInt(info.dock_workspace_id));
            api.set_field(state, -2, "workspace_id");
        }
        api.push_number(state, info.dock_ratio);
        api.set_field(state, -2, "ratio");
        api.set_field(state, -2, "dock");
    }
    if (info.floating) {
        api.create_table(state, 0, 4);
        inline for (.{ "x", "y", "width", "height" }) |field| {
            api.push_number(state, @field(info, field));
            api.set_field(state, -2, field);
        }
        api.set_field(state, -2, "floating_bounds");
    }
    if (info.floating_tree) |root| {
        if (lua_checkstack(state, @import("../session/layout.zig").max_depth + 2) == 0) return error.OutOfMemory;
        pushFloatingSplitTree(api, state, root);
        api.set_field(state, -2, "floating_tree");
    }
}

fn pushFloatingSplitTree(api: Api, state: *State, node: *const @import("../mux.zig").SplitNode) void {
    if (node.kind == .pane) {
        api.push_number(state, @floatFromInt(node.pane.?.id));
        return;
    }
    api.create_table(state, 0, 4);
    const direction = @tagName(node.direction);
    api.push_lstring(state, direction.ptr, direction.len);
    api.set_field(state, -2, "direction");
    api.push_number(state, 1.0 - @as(f64, node.ratio));
    api.set_field(state, -2, "size");
    pushFloatingSplitTree(api, state, node.first.?);
    api.set_field(state, -2, "first");
    pushFloatingSplitTree(api, state, node.second.?);
    api.set_field(state, -2, "second");
}

pub fn l_invalidate_lua_pane(state: *State) callconv(.c) c_int {
    const ctx = bridgeContext(state);
    const cbs = ctx.app_callbacks orelse return 0;
    const id = luaPaneIdArg(ctx.api, state, 1) orelse return 0;
    if (cbs.invalidate_lua_pane) |callback| callback(cbs.app, id);
    return 0;
}

pub fn l_title_lua_pane(state: *State) callconv(.c) c_int {
    const ctx = bridgeContext(state);
    const cbs = ctx.app_callbacks orelse return 0;
    const id = luaPaneIdArg(ctx.api, state, 1) orelse return 0;
    var len: usize = 0;
    const title = ctx.api.to_lstring(state, 2, &len) orelse return 0;
    if (cbs.title_lua_pane) |callback| callback(cbs.app, id, title[0..len]);
    return 0;
}

/// hollow.split_pane(direction|opts, ratio?, domain?)
/// direction: "vertical" (left/right) or "horizontal" (top/bottom)
pub fn l_split_pane(state: *State) callconv(.c) c_int {
    const ctx = bridgeContext(state);
    const api = ctx.api;

    const cbs = ctx.app_callbacks orelse {
        std.log.warn("lua: split_pane called before app callbacks registered", .{});
        return 0;
    };

    var dir_len: usize = 0;
    const dir_ptr = if (@as(LuaType, @fromBackingInt(@intCast(api.value_type(state, 1)))) == .string)
        api.to_lstring(state, 1, &dir_len)
    else
        null;

    var direction: []const u8 = if (dir_ptr) |p| p[0..dir_len] else "vertical";

    // Optional second argument: ratio in (0, 1). Defaults to 0.5.
    var ratio: f32 = if (@as(LuaType, @fromBackingInt(@intCast(api.value_type(state, 2)))) == .number)
        @as(f32, @floatCast(api.to_number(state, 2)))
    else
        0.5;

    var domain_name: ?[]const u8 = null;
    var cwd: ?[]const u8 = null;
    var command: ?[]const u8 = null;
    var command_mode: []const u8 = "send";
    var edge: ?[]const u8 = null;
    var dock: ?[]const u8 = null;
    var close_on_exit = false;
    var floating = false;
    var fullscreen = false;
    var x: f32 = Pane.default_floating_x;
    var y: f32 = Pane.default_floating_y;
    var width: f32 = Pane.default_floating_width;
    var height: f32 = Pane.default_floating_height;
    var has_bounds = false;
    var callback_ref: c_int = LUA_NOREF;
    if (@as(LuaType, @fromBackingInt(@intCast(api.value_type(state, 3)))) == .string) {
        var domain_len: usize = 0;
        if (api.to_lstring(state, 3, &domain_len)) |ptr| domain_name = ptr[0..domain_len];
    } else if (@as(LuaType, @fromBackingInt(@intCast(api.value_type(state, 1)))) == .table) {
        const opts_idx = absoluteIndex(api, state, 1);
        domain_name = luaStringField(api, state, opts_idx, "domain");
        cwd = luaStringField(api, state, opts_idx, "cwd");
        command = luaStringField(api, state, opts_idx, "command");
        edge = luaStringField(api, state, opts_idx, "edge");
        dock = luaStringField(api, state, opts_idx, "dock");
        if (luaStringField(api, state, opts_idx, "command_mode")) |mode| command_mode = mode;
        api.get_field(state, opts_idx, "close_on_exit");
        if (@as(LuaType, @fromBackingInt(@intCast(api.value_type(state, -1)))) == .boolean) {
            close_on_exit = api.to_boolean(state, -1) != 0;
        }
        pop(api, state, 1);
        if (luaStringField(api, state, opts_idx, "direction")) |opt_direction| {
            dir_len = opt_direction.len;
            direction = opt_direction;
        }
        api.get_field(state, opts_idx, "floating");
        if (@as(LuaType, @fromBackingInt(@intCast(api.value_type(state, -1)))) == .boolean) {
            floating = api.to_boolean(state, -1) != 0;
        }
        pop(api, state, 1);
        api.get_field(state, opts_idx, "fullscreen");
        if (@as(LuaType, @fromBackingInt(@intCast(api.value_type(state, -1)))) == .boolean) {
            fullscreen = api.to_boolean(state, -1) != 0;
        }
        pop(api, state, 1);
        api.get_field(state, opts_idx, "ratio");
        if (@as(LuaType, @fromBackingInt(@intCast(api.value_type(state, -1)))) == .number) {
            ratio = @as(f32, @floatCast(api.to_number(state, -1)));
        }
        pop(api, state, 1);
        api.get_field(state, opts_idx, "x");
        if (@as(LuaType, @fromBackingInt(@intCast(api.value_type(state, -1)))) == .number) {
            x = @as(f32, @floatCast(api.to_number(state, -1)));
            has_bounds = true;
        }
        pop(api, state, 1);
        api.get_field(state, opts_idx, "y");
        if (@as(LuaType, @fromBackingInt(@intCast(api.value_type(state, -1)))) == .number) {
            y = @as(f32, @floatCast(api.to_number(state, -1)));
            has_bounds = true;
        }
        pop(api, state, 1);
        api.get_field(state, opts_idx, "width");
        if (@as(LuaType, @fromBackingInt(@intCast(api.value_type(state, -1)))) == .number) {
            width = @as(f32, @floatCast(api.to_number(state, -1)));
            has_bounds = true;
        }
        pop(api, state, 1);
        api.get_field(state, opts_idx, "height");
        if (@as(LuaType, @fromBackingInt(@intCast(api.value_type(state, -1)))) == .number) {
            height = @as(f32, @floatCast(api.to_number(state, -1)));
            has_bounds = true;
        }
        pop(api, state, 1);
        callback_ref = luaFunctionFieldRef(api, state, opts_idx, "on_complete");
    }

    if (!cbs.split_pane(cbs.app, direction, ratio, domain_name, cwd, command, command_mode, close_on_exit, floating, fullscreen, x, y, width, height, has_bounds, callback_ref, edge, dock) and callback_ref != LUA_NOREF) {
        api.unref(state, LUA_REGISTRYINDEX, callback_ref);
    }
    return 0;
}

pub fn l_toggle_pane_maximized(state: *State) callconv(.c) c_int {
    const ctx = bridgeContext(state);
    const api = ctx.api;
    const cbs = ctx.app_callbacks orelse return 0;

    const pane_id: usize = if (@as(LuaType, @fromBackingInt(@intCast(api.value_type(state, 1)))) == .number)
        @as(usize, @intFromFloat(api.to_number(state, 1)))
    else
        cbs.get_current_pane_id(cbs.app);
    const show_background = if (@as(LuaType, @fromBackingInt(@intCast(api.value_type(state, 2)))) == .boolean)
        api.to_boolean(state, 2) != 0
    else
        false;
    cbs.toggle_pane_maximized(cbs.app, pane_id, show_background);
    return 0;
}

pub fn l_restore_pane_layout(state: *State) callconv(.c) c_int {
    const ctx = bridgeContext(state);
    const cbs = ctx.app_callbacks orelse return 0;
    const restore = cbs.restore_pane_layout orelse return 0;
    const pane_id = ctx.api.to_number(state, 1);
    if (pane_id > 0 and pane_id <= 9007199254740991 and pane_id == @trunc(pane_id)) {
        restore(cbs.app, @intFromFloat(pane_id));
    }
    return 0;
}

pub fn l_set_pane_visible(state: *State) callconv(.c) c_int {
    const ctx = bridgeContext(state);
    const api = ctx.api;
    const cbs = ctx.app_callbacks orelse return 0;
    const pane_id = luaPaneIdArg(api, state, 1) orelse return 0;
    if (api.value_type(state, 2) != @backingInt(LuaType.boolean)) return 0;
    const visible = api.to_boolean(state, 2) != 0;
    cbs.set_pane_visible(cbs.app, pane_id, visible);
    return 0;
}

pub fn l_set_pane_minimized(state: *State) callconv(.c) c_int {
    const ctx = bridgeContext(state);
    const api = ctx.api;
    const cbs = ctx.app_callbacks orelse return 0;
    const callback = cbs.set_pane_minimized orelse return 0;
    const pane_id = luaPaneIdArg(api, state, 1) orelse return 0;
    if (api.value_type(state, 2) != @backingInt(LuaType.boolean)) return 0;
    callback(cbs.app, pane_id, api.to_boolean(state, 2) != 0);
    return 0;
}

pub fn l_toggle_pane_minimized(state: *State) callconv(.c) c_int {
    const cbs = bridgeContext(state).app_callbacks orelse return 0;
    if (cbs.toggle_pane_minimized) |callback| callback(cbs.app);
    return 0;
}

pub fn l_dock_pane(state: *State) callconv(.c) c_int {
    const ctx = bridgeContext(state);
    const api = ctx.api;
    const cbs = ctx.app_callbacks orelse return 0;
    const callback = cbs.dock_pane orelse return 0;
    const pane_id = luaPaneIdArg(api, state, 1) orelse return 0;
    var edge_len: usize = 0;
    var scope_len: usize = 0;
    if (api.value_type(state, 2) != @backingInt(LuaType.string) or api.value_type(state, 3) != @backingInt(LuaType.string)) return 0;
    const edge = (api.to_lstring(state, 2, &edge_len) orelse return 0)[0..edge_len];
    const scope = (api.to_lstring(state, 3, &scope_len) orelse return 0)[0..scope_len];
    const ratio: f32 = if (api.value_type(state, 4) == @backingInt(LuaType.number)) @floatCast(api.to_number(state, 4)) else 0.3;
    callback(cbs.app, pane_id, edge, scope, ratio);
    return 0;
}

pub fn l_undock_pane(state: *State) callconv(.c) c_int {
    const ctx = bridgeContext(state);
    const api = ctx.api;
    const cbs = ctx.app_callbacks orelse return 0;
    const callback = cbs.undock_pane orelse return 0;
    const pane_id = luaPaneIdArg(api, state, 1) orelse return 0;
    callback(cbs.app, pane_id);
    return 0;
}

pub fn l_get_dock_pane_count(state: *State) callconv(.c) c_int {
    const ctx = bridgeContext(state);
    const api = ctx.api;
    const count = if (ctx.app_callbacks) |cbs| if (cbs.get_dock_pane_count) |callback| callback(cbs.app) else 0 else 0;
    api.push_number(state, @floatFromInt(count));
    return 1;
}

pub fn l_get_dock_pane_id_at(state: *State) callconv(.c) c_int {
    const ctx = bridgeContext(state);
    const api = ctx.api;
    const cbs = ctx.app_callbacks orelse {
        api.push_nil(state);
        return 1;
    };
    const callback = cbs.get_dock_pane_id_at orelse {
        api.push_nil(state);
        return 1;
    };
    if (api.value_type(state, 1) != @backingInt(LuaType.number)) {
        api.push_nil(state);
        return 1;
    }
    const raw = api.to_number(state, 1);
    if (!(raw >= 0) or raw > 1e9) {
        api.push_nil(state);
        return 1;
    }
    const id = callback(cbs.app, @intFromFloat(raw));
    if (id == 0) api.push_nil(state) else api.push_number(state, @floatFromInt(id));
    return 1;
}

pub fn l_set_pane_floating(state: *State) callconv(.c) c_int {
    const ctx = bridgeContext(state);
    const api = ctx.api;
    const cbs = ctx.app_callbacks orelse return 0;

    const pane_id: usize = if (@as(LuaType, @fromBackingInt(@intCast(api.value_type(state, 1)))) == .number)
        @as(usize, @intFromFloat(api.to_number(state, 1)))
    else
        cbs.get_current_pane_id(cbs.app);
    const floating = if (@as(LuaType, @fromBackingInt(@intCast(api.value_type(state, 2)))) == .boolean)
        api.to_boolean(state, 2) != 0
    else
        true;
    cbs.set_pane_floating(cbs.app, pane_id, floating);
    return 0;
}

pub fn l_toggle_pane_floating(state: *State) callconv(.c) c_int {
    const cbs = bridgeContext(state).app_callbacks orelse return 0;
    cbs.set_pane_floating(cbs.app, cbs.get_current_pane_id(cbs.app), null);
    return 0;
}

pub fn l_set_floating_pane_bounds(state: *State) callconv(.c) c_int {
    const ctx = bridgeContext(state);
    const api = ctx.api;
    const cbs = ctx.app_callbacks orelse return 0;

    const pane_id: usize = if (@as(LuaType, @fromBackingInt(@intCast(api.value_type(state, 1)))) == .number)
        @as(usize, @intFromFloat(api.to_number(state, 1)))
    else
        cbs.get_current_pane_id(cbs.app);
    const x: f32 = if (@as(LuaType, @fromBackingInt(@intCast(api.value_type(state, 2)))) == .number) @floatCast(api.to_number(state, 2)) else Pane.default_floating_x;
    const y: f32 = if (@as(LuaType, @fromBackingInt(@intCast(api.value_type(state, 3)))) == .number) @floatCast(api.to_number(state, 3)) else Pane.default_floating_y;
    const width: f32 = if (@as(LuaType, @fromBackingInt(@intCast(api.value_type(state, 4)))) == .number) @floatCast(api.to_number(state, 4)) else Pane.default_floating_width;
    const height: f32 = if (@as(LuaType, @fromBackingInt(@intCast(api.value_type(state, 5)))) == .number) @floatCast(api.to_number(state, 5)) else Pane.default_floating_height;
    cbs.set_floating_pane_bounds(cbs.app, pane_id, x, y, width, height);
    return 0;
}

pub fn l_move_pane(state: *State) callconv(.c) c_int {
    const ctx = bridgeContext(state);
    const api = ctx.api;
    const cbs = ctx.app_callbacks orelse return 0;

    const pane_id: usize = if (@as(LuaType, @fromBackingInt(@intCast(api.value_type(state, 1)))) == .number)
        @as(usize, @intFromFloat(api.to_number(state, 1)))
    else
        cbs.get_current_pane_id(cbs.app);
    var dir_len: usize = 0;
    const dir_ptr = if (@as(LuaType, @fromBackingInt(@intCast(api.value_type(state, 2)))) == .string)
        api.to_lstring(state, 2, &dir_len)
    else
        null;
    const direction = if (dir_ptr) |ptr| ptr[0..dir_len] else "right";
    const amount: f32 = if (@as(LuaType, @fromBackingInt(@intCast(api.value_type(state, 3)))) == .number)
        @floatCast(api.to_number(state, 3))
    else
        0.08;
    cbs.move_pane(cbs.app, pane_id, direction, amount);
    return 0;
}

/// hollow.focus_pane(direction)
/// direction: "left", "right", "up", or "down"
pub fn l_focus_pane(state: *State) callconv(.c) c_int {
    const ctx = bridgeContext(state);
    const api = ctx.api;

    const cbs = ctx.app_callbacks orelse return 0;

    var dir_len: usize = 0;
    const dir_ptr = if (@as(LuaType, @fromBackingInt(@intCast(api.value_type(state, 1)))) == .string)
        api.to_lstring(state, 1, &dir_len)
    else
        null;

    const direction: []const u8 = if (dir_ptr) |p| p[0..dir_len] else "right";
    cbs.focus_pane(cbs.app, direction);
    return 0;
}

/// hollow.resize_pane(direction, delta)
/// direction: "vertical" or "horizontal" (which split axis to adjust)
/// delta: fraction to move divider, e.g. 0.05 grows the first child by 5%
pub fn l_resize_pane(state: *State) callconv(.c) c_int {
    const ctx = bridgeContext(state);
    const api = ctx.api;

    const cbs = ctx.app_callbacks orelse return 0;

    var dir_len: usize = 0;
    const dir_ptr = if (@as(LuaType, @fromBackingInt(@intCast(api.value_type(state, 1)))) == .string)
        api.to_lstring(state, 1, &dir_len)
    else
        null;

    const direction: []const u8 = if (dir_ptr) |p| p[0..dir_len] else "vertical";

    const delta: f32 = if (@as(LuaType, @fromBackingInt(@intCast(api.value_type(state, 2)))) == .number)
        @as(f32, @floatCast(api.to_number(state, 2)))
    else
        0.05;

    cbs.resize_pane(cbs.app, direction, delta);
    return 0;
}

/// hollow.switch_tab(index)  — 0-based index
pub fn l_switch_tab(state: *State) callconv(.c) c_int {
    const ctx = bridgeContext(state);
    const api = ctx.api;
    const cbs = ctx.app_callbacks orelse return 0;
    const idx: usize = if (@as(LuaType, @fromBackingInt(@intCast(api.value_type(state, 1)))) == .number)
        @as(usize, @intFromFloat(api.to_number(state, 1)))
    else
        0;
    cbs.switch_tab(cbs.app, idx);
    return 0;
}

/// hollow.switch_workspace(index)  — 0-based index
pub fn l_switch_workspace(state: *State) callconv(.c) c_int {
    const ctx = bridgeContext(state);
    const api = ctx.api;
    const cbs = ctx.app_callbacks orelse return 0;
    const idx: usize = if (@as(LuaType, @fromBackingInt(@intCast(api.value_type(state, 1)))) == .number)
        @as(usize, @intFromFloat(api.to_number(state, 1)))
    else
        0;
    cbs.switch_workspace(cbs.app, idx);
    return 0;
}

/// hollow.set_tab_title(title)  — override the active tab's title string
pub fn l_set_tab_title(state: *State) callconv(.c) c_int {
    const ctx = bridgeContext(state);
    const api = ctx.api;
    const cbs = ctx.app_callbacks orelse return 0;
    var len: usize = 0;
    const ptr = if (@as(LuaType, @fromBackingInt(@intCast(api.value_type(state, 1)))) == .string)
        api.to_lstring(state, 1, &len)
    else
        null;
    const title: []const u8 = if (ptr) |p| p[0..len] else "";
    cbs.set_tab_title(cbs.app, title);
    return 0;
}

pub fn l_set_tab_title_by_id(state: *State) callconv(.c) c_int {
    const ctx = bridgeContext(state);
    const api = ctx.api;
    const cbs = ctx.app_callbacks orelse {
        api.push_boolean(state, 0);
        return 1;
    };

    const tab_id: usize = if (@as(LuaType, @fromBackingInt(@intCast(api.value_type(state, 1)))) == .number)
        @as(usize, @intFromFloat(api.to_number(state, 1)))
    else
        0;

    var len: usize = 0;
    const ptr = if (@as(LuaType, @fromBackingInt(@intCast(api.value_type(state, 2)))) == .string)
        api.to_lstring(state, 2, &len)
    else
        null;
    const title: []const u8 = if (ptr) |p| p[0..len] else "";

    api.push_boolean(state, if (cbs.set_tab_title_by_id(cbs.app, tab_id, title)) 1 else 0);
    return 1;
}

/// hollow.set_workspace_name(title, workspace_id?) — rename an open workspace
pub fn l_set_workspace_name(state: *State) callconv(.c) c_int {
    const ctx = bridgeContext(state);
    const api = ctx.api;
    var len: usize = 0;
    const ptr = if (@as(LuaType, @fromBackingInt(@intCast(api.value_type(state, 1)))) == .string)
        api.to_lstring(state, 1, &len)
    else
        null;
    const title: []const u8 = if (ptr) |p| p[0..len] else "";
    const workspace_id: ?usize = if (api.value_type(state, 2) == @backingInt(LuaType.number))
        luaPaneIdArg(api, state, 2) orelse return 0
    else
        null;

    if (ctx.app_callbacks) |cbs| {
        cbs.set_workspace_name(cbs.app, title, workspace_id);
        return 0;
    }

    if (workspace_id != null) return 0;
    if (ctx.pending_workspace_name) |existing| ctx.cfg.allocator.free(existing);
    ctx.pending_workspace_name = if (title.len > 0) ctx.cfg.allocator.dupe(u8, title) catch null else null;
    return 0;
}

pub fn l_set_workspace_default_cwd(state: *State) callconv(.c) c_int {
    const ctx = bridgeContext(state);
    const api = ctx.api;
    var len: usize = 0;
    const ptr = if (@as(LuaType, @fromBackingInt(@intCast(api.value_type(state, 1)))) == .string)
        api.to_lstring(state, 1, &len)
    else
        null;
    const cwd: []const u8 = if (ptr) |p| p[0..len] else "";

    if (ctx.app_callbacks) |cbs| cbs.set_workspace_default_cwd(cbs.app, cwd);
    return 0;
}

/// hollow.get_workspace_name(index) → string
pub fn l_get_workspace_name(state: *State) callconv(.c) c_int {
    const ctx = bridgeContext(state);
    const api = ctx.api;
    const cbs = ctx.app_callbacks orelse {
        api.push_string(state, "");
        return 1;
    };
    var out_buf: [128]u8 = undefined;
    const idx: usize = if (@as(LuaType, @fromBackingInt(@intCast(api.value_type(state, 1)))) == .number)
        @as(usize, @intFromFloat(api.to_number(state, 1)))
    else
        0;

    const title = cbs.get_workspace_name(cbs.app, idx, &out_buf);
    api.push_lstring(state, title.ptr, title.len);
    return 1;
}

/// hollow.get_tab_count() → number  — number of open tabs (0-based count)
pub fn l_get_tab_count(state: *State) callconv(.c) c_int {
    const ctx = bridgeContext(state);
    const api = ctx.api;
    const cbs = ctx.app_callbacks orelse {
        api.push_number(state, 0);
        return 1;
    };
    const count = cbs.get_tab_count(cbs.app);
    api.push_number(state, @floatFromInt(count));
    return 1;
}

/// hollow.get_active_tab_index() → number  — 0-based index of active tab
pub fn l_get_active_tab_index(state: *State) callconv(.c) c_int {
    const ctx = bridgeContext(state);
    const api = ctx.api;
    const cbs = ctx.app_callbacks orelse {
        api.push_number(state, 0);
        return 1;
    };
    const idx = cbs.get_active_tab_index(cbs.app);
    api.push_number(state, @floatFromInt(idx));
    return 1;
}

pub fn l_current_tab_id(state: *State) callconv(.c) c_int {
    const ctx = bridgeContext(state);
    const api = ctx.api;
    const cbs = ctx.app_callbacks orelse {
        api.push_nil(state);
        return 1;
    };
    const id = cbs.get_current_tab_id(cbs.app);
    if (id == 0) {
        api.push_nil(state);
    } else {
        api.push_number(state, @floatFromInt(id));
    }
    return 1;
}

pub fn l_current_pane_id(state: *State) callconv(.c) c_int {
    const ctx = bridgeContext(state);
    const api = ctx.api;
    const cbs = ctx.app_callbacks orelse {
        api.push_nil(state);
        return 1;
    };
    const id = cbs.get_current_pane_id(cbs.app);
    if (id == 0) {
        api.push_nil(state);
    } else {
        api.push_number(state, @floatFromInt(id));
    }
    return 1;
}

pub fn l_get_tab_id_at(state: *State) callconv(.c) c_int {
    const ctx = bridgeContext(state);
    const api = ctx.api;
    const cbs = ctx.app_callbacks orelse {
        api.push_nil(state);
        return 1;
    };
    const index: usize = if (@as(LuaType, @fromBackingInt(@intCast(api.value_type(state, 1)))) == .number)
        @as(usize, @intFromFloat(api.to_number(state, 1)))
    else
        0;
    const id = cbs.get_tab_id_at(cbs.app, index);
    if (id == 0) {
        api.push_nil(state);
    } else {
        api.push_number(state, @floatFromInt(id));
    }
    return 1;
}

pub fn l_get_tab_pane_count(state: *State) callconv(.c) c_int {
    const ctx = bridgeContext(state);
    const api = ctx.api;
    const cbs = ctx.app_callbacks orelse {
        api.push_number(state, 0);
        return 1;
    };
    const tab_id: usize = if (@as(LuaType, @fromBackingInt(@intCast(api.value_type(state, 1)))) == .number)
        @as(usize, @intFromFloat(api.to_number(state, 1)))
    else
        0;
    api.push_number(state, @floatFromInt(cbs.get_tab_pane_count(cbs.app, tab_id)));
    return 1;
}

pub fn l_get_tab_pane_id_at(state: *State) callconv(.c) c_int {
    const ctx = bridgeContext(state);
    const api = ctx.api;
    const cbs = ctx.app_callbacks orelse {
        api.push_nil(state);
        return 1;
    };
    const tab_id: usize = if (@as(LuaType, @fromBackingInt(@intCast(api.value_type(state, 1)))) == .number)
        @as(usize, @intFromFloat(api.to_number(state, 1)))
    else
        0;
    const index: usize = if (@as(LuaType, @fromBackingInt(@intCast(api.value_type(state, 2)))) == .number)
        @as(usize, @intFromFloat(api.to_number(state, 2)))
    else
        0;
    const pane_id = cbs.get_tab_pane_id_at(cbs.app, tab_id, index);
    if (pane_id == 0) {
        api.push_nil(state);
    } else {
        api.push_number(state, @floatFromInt(pane_id));
    }
    return 1;
}

pub fn l_get_tab_active_pane_id(state: *State) callconv(.c) c_int {
    const ctx = bridgeContext(state);
    const api = ctx.api;
    const cbs = ctx.app_callbacks orelse {
        api.push_nil(state);
        return 1;
    };
    const tab_id: usize = if (@as(LuaType, @fromBackingInt(@intCast(api.value_type(state, 1)))) == .number)
        @as(usize, @intFromFloat(api.to_number(state, 1)))
    else
        0;
    const pane_id = cbs.get_tab_active_pane_id(cbs.app, tab_id);
    if (pane_id == 0) {
        api.push_nil(state);
    } else {
        api.push_number(state, @floatFromInt(pane_id));
    }
    return 1;
}

pub fn l_get_tab_index_by_id(state: *State) callconv(.c) c_int {
    const ctx = bridgeContext(state);
    const api = ctx.api;
    const cbs = ctx.app_callbacks orelse {
        api.push_nil(state);
        return 1;
    };
    const tab_id: usize = if (@as(LuaType, @fromBackingInt(@intCast(api.value_type(state, 1)))) == .number)
        @as(usize, @intFromFloat(api.to_number(state, 1)))
    else
        0;
    const index = cbs.get_tab_index_by_id(cbs.app, tab_id);
    if (index == std.math.maxInt(usize)) {
        api.push_nil(state);
    } else {
        api.push_number(state, @floatFromInt(index));
    }
    return 1;
}

pub fn l_get_workspace_count(state: *State) callconv(.c) c_int {
    const ctx = bridgeContext(state);
    const api = ctx.api;
    const cbs = ctx.app_callbacks orelse {
        api.push_number(state, 0);
        return 1;
    };
    const count = cbs.get_workspace_count(cbs.app);
    api.push_number(state, @floatFromInt(count));
    return 1;
}

pub fn l_get_workspace_tab_count(state: *State) callconv(.c) c_int {
    const ctx = bridgeContext(state);
    const api = ctx.api;
    const cbs = ctx.app_callbacks orelse {
        api.push_number(state, 0);
        return 1;
    };
    const workspace_index: usize = if (@as(LuaType, @fromBackingInt(@intCast(api.value_type(state, 1)))) == .number)
        @as(usize, @intFromFloat(api.to_number(state, 1)))
    else
        0;
    api.push_number(state, @floatFromInt(cbs.get_workspace_tab_count(cbs.app, workspace_index)));
    return 1;
}

pub fn l_get_workspace_tab_id_at(state: *State) callconv(.c) c_int {
    const ctx = bridgeContext(state);
    const api = ctx.api;
    const cbs = ctx.app_callbacks orelse {
        api.push_nil(state);
        return 1;
    };
    const workspace_index: usize = if (@as(LuaType, @fromBackingInt(@intCast(api.value_type(state, 1)))) == .number)
        @as(usize, @intFromFloat(api.to_number(state, 1)))
    else
        0;
    const tab_index: usize = if (@as(LuaType, @fromBackingInt(@intCast(api.value_type(state, 2)))) == .number)
        @as(usize, @intFromFloat(api.to_number(state, 2)))
    else
        0;
    const tab_id = cbs.get_workspace_tab_id_at(cbs.app, workspace_index, tab_index);
    if (tab_id == 0) {
        api.push_nil(state);
    } else {
        api.push_number(state, @floatFromInt(tab_id));
    }
    return 1;
}

pub fn l_get_active_workspace_index(state: *State) callconv(.c) c_int {
    const ctx = bridgeContext(state);
    const api = ctx.api;
    const cbs = ctx.app_callbacks orelse {
        api.push_number(state, 0);
        return 1;
    };
    const idx = cbs.get_active_workspace_index(cbs.app);
    api.push_number(state, @floatFromInt(idx));
    return 1;
}

pub fn l_get_pane_pid(state: *State) callconv(.c) c_int {
    const ctx = bridgeContext(state);
    const api = ctx.api;
    const cbs = ctx.app_callbacks orelse {
        api.push_number(state, 0);
        return 1;
    };
    const pane_id: usize = if (@as(LuaType, @fromBackingInt(@intCast(api.value_type(state, 1)))) == .number)
        @as(usize, @intFromFloat(api.to_number(state, 1)))
    else
        0;
    api.push_number(state, @floatFromInt(cbs.get_pane_pid(cbs.app, pane_id)));
    return 1;
}

pub fn l_get_pane_title(state: *State) callconv(.c) c_int {
    const ctx = bridgeContext(state);
    const api = ctx.api;
    const cbs = ctx.app_callbacks orelse {
        api.push_string(state, "");
        return 1;
    };
    const pane_id: usize = if (@as(LuaType, @fromBackingInt(@intCast(api.value_type(state, 1)))) == .number)
        @as(usize, @intFromFloat(api.to_number(state, 1)))
    else
        0;
    var out_buf: [256]u8 = undefined;
    const title = cbs.get_pane_title(cbs.app, pane_id, &out_buf);
    api.push_lstring(state, title.ptr, title.len);
    return 1;
}

pub fn l_get_pane_cwd(state: *State) callconv(.c) c_int {
    const ctx = bridgeContext(state);
    const api = ctx.api;
    const cbs = ctx.app_callbacks orelse {
        api.push_string(state, "");
        return 1;
    };
    const pane_id: usize = if (@as(LuaType, @fromBackingInt(@intCast(api.value_type(state, 1)))) == .number)
        @as(usize, @intFromFloat(api.to_number(state, 1)))
    else
        0;
    var out_buf: [512]u8 = undefined;
    const cwd = cbs.get_pane_cwd(cbs.app, pane_id, &out_buf);
    api.push_lstring(state, cwd.ptr, cwd.len);
    return 1;
}

pub fn l_get_pane_text(state: *State) callconv(.c) c_int {
    const ctx = bridgeContext(state);
    const api = ctx.api;
    const cbs = ctx.app_callbacks orelse {
        api.push_string(state, "");
        return 1;
    };
    const pane_id: usize = if (@as(LuaType, @fromBackingInt(@intCast(api.value_type(state, 1)))) == .number)
        @as(usize, @intFromFloat(api.to_number(state, 1)))
    else
        0;
    var out_buf: [64 * 1024]u8 = undefined;
    const text = cbs.get_pane_text(cbs.app, pane_id, &out_buf);
    // Lua copies the slice synchronously and accepts embedded zero bytes.
    api.push_lstring(state, text.ptr, text.len);
    return 1;
}

pub fn l_get_pane_foreground_process(state: *State) callconv(.c) c_int {
    const ctx = bridgeContext(state);
    const api = ctx.api;
    const cbs = ctx.app_callbacks orelse {
        api.push_string(state, "");
        return 1;
    };
    const pane_id: usize = if (@as(LuaType, @fromBackingInt(@intCast(api.value_type(state, 1)))) == .number)
        @as(usize, @intFromFloat(api.to_number(state, 1)))
    else
        0;
    var out_buf: [512]u8 = undefined;
    const proc = cbs.get_pane_foreground_process(cbs.app, pane_id, &out_buf);
    api.push_lstring(state, proc.ptr, proc.len);
    return 1;
}

pub fn l_get_pane_program_status(state: *State) callconv(.c) c_int {
    const ctx = bridgeContext(state);
    const api = ctx.api;
    api.create_table(state, 0, 0);
    const cbs = ctx.app_callbacks orelse return 1;
    if (@as(LuaType, @fromBackingInt(@intCast(api.value_type(state, 1)))) != .number) return 1;
    const pane_number = api.to_number(state, 1);
    if (!std.math.isFinite(pane_number) or pane_number < 0 or pane_number >= @as(f64, @floatFromInt(std.math.maxInt(usize)))) return 1;
    const pane_id: usize = @intFromFloat(pane_number);
    const status = cbs.get_pane_program_status(cbs.app, pane_id) orelse return 1;
    for (status.records.items, 0..) |record, i| {
        api.create_table(state, 0, 8);
        inline for (.{ "id", "title", "message" }) |field| {
            const value = @field(record, field);
            api.push_lstring(state, value.ptr, value.len);
            api.set_field(state, -2, field);
        }
        const app = status.effectiveApp(record);
        api.push_lstring(state, app.ptr, app.len);
        api.set_field(state, -2, "app");
        const name = record.stateName();
        api.push_lstring(state, name.ptr, name.len);
        api.set_field(state, -2, "state");
        const kind = @tagName(record.kind);
        api.push_lstring(state, kind.ptr, kind.len);
        api.set_field(state, -2, "kind");
        api.push_boolean(state, if (record.attention) 1 else 0);
        api.set_field(state, -2, "attention");
        if (record.progress >= 0) {
            api.push_number(state, @floatFromInt(record.progress));
            api.set_field(state, -2, "progress");
        }
        api.rawseti(state, -2, @intCast(i + 1));
    }
    return 1;
}

pub fn l_set_pane_foreground_process(state: *State) callconv(.c) c_int {
    const ctx = bridgeContext(state);
    const api = ctx.api;
    const cbs = ctx.app_callbacks orelse return 0;
    const pane_id: usize = if (@as(LuaType, @fromBackingInt(@intCast(api.value_type(state, 1)))) == .number)
        @as(usize, @intFromFloat(api.to_number(state, 1)))
    else
        0;
    var len: usize = 0;
    const proc_ptr = if (@as(LuaType, @fromBackingInt(@intCast(api.value_type(state, 2)))) == .string)
        api.to_lstring(state, 2, &len)
    else
        null;
    const process = if (proc_ptr) |p| p[0..len] else "";
    cbs.set_pane_foreground_process(cbs.app, pane_id, process);
    return 0;
}

pub fn l_get_pane_domain(state: *State) callconv(.c) c_int {
    const ctx = bridgeContext(state);
    const api = ctx.api;
    const cbs = ctx.app_callbacks orelse {
        api.push_string(state, "");
        return 1;
    };
    const pane_id: usize = if (@as(LuaType, @fromBackingInt(@intCast(api.value_type(state, 1)))) == .number)
        @as(usize, @intFromFloat(api.to_number(state, 1)))
    else
        0;
    var out_buf: [128]u8 = undefined;
    const domain = cbs.get_pane_domain(cbs.app, pane_id, &out_buf);
    api.push_lstring(state, domain.ptr, domain.len);
    return 1;
}

/// host_api.get_pane_tags(pane_id) -> string[] (unsorted)
pub fn l_get_pane_tags(state: *State) callconv(.c) c_int {
    const ctx = bridgeContext(state);
    const api = ctx.api;
    api.create_table(state, 0, 0);
    const cbs = ctx.app_callbacks orelse return 1;
    const pane_id = luaPaneIdArg(api, state, 1) orelse return 1;
    const count = cbs.get_pane_tag_count(cbs.app, pane_id);
    var index: usize = 0;
    var out: c_int = 0;
    while (index < count) : (index += 1) {
        const tag = cbs.get_pane_tag_at(cbs.app, pane_id, index) orelse continue;
        api.push_lstring(state, tag.ptr, tag.len);
        out += 1;
        api.rawseti(state, -2, out);
    }
    return 1;
}

/// host_api.set_pane_tags(pane_id, tags: string[]) -> boolean
pub fn l_set_pane_tags(state: *State) callconv(.c) c_int {
    const ctx = bridgeContext(state);
    const api = ctx.api;
    const cbs = ctx.app_callbacks orelse {
        api.push_boolean(state, 0);
        return 1;
    };
    const pane_id = luaPaneIdArg(api, state, 1) orelse {
        api.push_boolean(state, 0);
        return 1;
    };
    var tags: [64][]const u8 = undefined;
    var count: usize = 0;
    if (api.value_type(state, 2) == @backingInt(LuaType.table)) {
        // Strings stay referenced by the table at index 2 until we return.
        while (count < tags.len) {
            api.rawgeti(state, 2, @intCast(count + 1));
            if (api.value_type(state, -1) != @backingInt(LuaType.string)) {
                api.set_top(state, -2);
                break;
            }
            var len: usize = 0;
            const ptr = api.to_lstring(state, -1, &len) orelse {
                api.set_top(state, -2);
                break;
            };
            tags[count] = ptr[0..len];
            count += 1;
            api.set_top(state, -2);
        }
    }
    api.push_boolean(state, @intFromBool(cbs.set_pane_tags(cbs.app, pane_id, tags[0..count])));
    return 1;
}

pub fn l_get_pane_split_direction(state: *State) callconv(.c) c_int {
    const ctx = bridgeContext(state);
    const api = ctx.api;
    const cbs = ctx.app_callbacks orelse {
        api.push_nil(state);
        return 1;
    };
    const pane_id: usize = if (@as(LuaType, @fromBackingInt(@intCast(api.value_type(state, 1)))) == .number)
        @as(usize, @intFromFloat(api.to_number(state, 1)))
    else
        0;
    if (cbs.get_pane_split_direction(cbs.app, pane_id)) |direction| {
        api.push_lstring(state, direction.ptr, direction.len);
    } else {
        api.push_nil(state);
    }
    return 1;
}

pub fn l_get_pane_split_ratio(state: *State) callconv(.c) c_int {
    const ctx = bridgeContext(state);
    const api = ctx.api;
    const cbs = ctx.app_callbacks orelse {
        api.push_nil(state);
        return 1;
    };
    const pane_id: usize = if (@as(LuaType, @fromBackingInt(@intCast(api.value_type(state, 1)))) == .number)
        @as(usize, @intFromFloat(api.to_number(state, 1)))
    else
        0;
    if (cbs.get_pane_split_ratio(cbs.app, pane_id)) |ratio| {
        api.push_number(state, ratio);
    } else {
        api.push_nil(state);
    }
    return 1;
}

pub fn l_get_pane_active_screen(state: *State) callconv(.c) c_int {
    const ctx = bridgeContext(state);
    const api = ctx.api;
    const cbs = ctx.app_callbacks orelse {
        api.push_string(state, "primary");
        return 1;
    };
    const pane_id: usize = if (@as(LuaType, @fromBackingInt(@intCast(api.value_type(state, 1)))) == .number)
        @as(usize, @intFromFloat(api.to_number(state, 1)))
    else
        0;
    const screen = cbs.get_pane_active_screen(cbs.app, pane_id);
    api.push_string(state, if (screen == 1) "alternate" else "primary");
    return 1;
}

pub fn l_get_pane_rows(state: *State) callconv(.c) c_int {
    const ctx = bridgeContext(state);
    const api = ctx.api;
    const cbs = ctx.app_callbacks orelse {
        api.push_number(state, 0);
        return 1;
    };
    const pane_id: usize = if (@as(LuaType, @fromBackingInt(@intCast(api.value_type(state, 1)))) == .number)
        @as(usize, @intFromFloat(api.to_number(state, 1)))
    else
        0;
    api.push_number(state, @floatFromInt(cbs.get_pane_rows(cbs.app, pane_id)));
    return 1;
}

pub fn l_get_pane_cols(state: *State) callconv(.c) c_int {
    const ctx = bridgeContext(state);
    const api = ctx.api;
    const cbs = ctx.app_callbacks orelse {
        api.push_number(state, 0);
        return 1;
    };
    const pane_id: usize = if (@as(LuaType, @fromBackingInt(@intCast(api.value_type(state, 1)))) == .number)
        @as(usize, @intFromFloat(api.to_number(state, 1)))
    else
        0;
    api.push_number(state, @floatFromInt(cbs.get_pane_cols(cbs.app, pane_id)));
    return 1;
}

pub fn l_get_pane_x(state: *State) callconv(.c) c_int {
    const ctx = bridgeContext(state);
    const api = ctx.api;
    const cbs = ctx.app_callbacks orelse {
        api.push_number(state, 0);
        return 1;
    };
    const pane_id: usize = if (@as(LuaType, @fromBackingInt(@intCast(api.value_type(state, 1)))) == .number)
        @as(usize, @intFromFloat(api.to_number(state, 1)))
    else
        0;
    api.push_number(state, @floatFromInt(cbs.get_pane_x(cbs.app, pane_id)));
    return 1;
}

pub fn l_get_pane_y(state: *State) callconv(.c) c_int {
    const ctx = bridgeContext(state);
    const api = ctx.api;
    const cbs = ctx.app_callbacks orelse {
        api.push_number(state, 0);
        return 1;
    };
    const pane_id: usize = if (@as(LuaType, @fromBackingInt(@intCast(api.value_type(state, 1)))) == .number)
        @as(usize, @intFromFloat(api.to_number(state, 1)))
    else
        0;
    api.push_number(state, @floatFromInt(cbs.get_pane_y(cbs.app, pane_id)));
    return 1;
}

pub fn l_get_pane_width(state: *State) callconv(.c) c_int {
    const ctx = bridgeContext(state);
    const api = ctx.api;
    const cbs = ctx.app_callbacks orelse {
        api.push_number(state, 0);
        return 1;
    };
    const pane_id: usize = if (@as(LuaType, @fromBackingInt(@intCast(api.value_type(state, 1)))) == .number)
        @as(usize, @intFromFloat(api.to_number(state, 1)))
    else
        0;
    api.push_number(state, @floatFromInt(cbs.get_pane_width(cbs.app, pane_id)));
    return 1;
}

pub fn l_get_pane_height(state: *State) callconv(.c) c_int {
    const ctx = bridgeContext(state);
    const api = ctx.api;
    const cbs = ctx.app_callbacks orelse {
        api.push_number(state, 0);
        return 1;
    };
    const pane_id: usize = if (@as(LuaType, @fromBackingInt(@intCast(api.value_type(state, 1)))) == .number)
        @as(usize, @intFromFloat(api.to_number(state, 1)))
    else
        0;
    api.push_number(state, @floatFromInt(cbs.get_pane_height(cbs.app, pane_id)));
    return 1;
}

pub fn l_pane_is_floating(state: *State) callconv(.c) c_int {
    const ctx = bridgeContext(state);
    const api = ctx.api;
    const cbs = ctx.app_callbacks orelse {
        api.push_boolean(state, 0);
        return 1;
    };
    const pane_id: usize = if (@as(LuaType, @fromBackingInt(@intCast(api.value_type(state, 1)))) == .number)
        @as(usize, @intFromFloat(api.to_number(state, 1)))
    else
        0;
    api.push_boolean(state, if (cbs.pane_is_floating(cbs.app, pane_id)) 1 else 0);
    return 1;
}

pub fn l_pane_is_maximized(state: *State) callconv(.c) c_int {
    const ctx = bridgeContext(state);
    const api = ctx.api;
    const cbs = ctx.app_callbacks orelse {
        api.push_boolean(state, 0);
        return 1;
    };
    const pane_id: usize = if (@as(LuaType, @fromBackingInt(@intCast(api.value_type(state, 1)))) == .number)
        @as(usize, @intFromFloat(api.to_number(state, 1)))
    else
        0;
    api.push_boolean(state, if (cbs.pane_is_maximized(cbs.app, pane_id)) 1 else 0);
    return 1;
}

pub fn l_pane_is_focused(state: *State) callconv(.c) c_int {
    const ctx = bridgeContext(state);
    const api = ctx.api;
    const cbs = ctx.app_callbacks orelse {
        api.push_boolean(state, 0);
        return 1;
    };
    const pane_id: usize = if (@as(LuaType, @fromBackingInt(@intCast(api.value_type(state, 1)))) == .number)
        @as(usize, @intFromFloat(api.to_number(state, 1)))
    else
        0;
    api.push_boolean(state, if (cbs.pane_is_focused(cbs.app, pane_id)) 1 else 0);
    return 1;
}

pub fn l_pane_has_bell(state: *State) callconv(.c) c_int {
    const ctx = bridgeContext(state);
    const api = ctx.api;
    const cbs = ctx.app_callbacks orelse {
        api.push_boolean(state, 0);
        return 1;
    };
    const pane_id: usize = if (@as(LuaType, @fromBackingInt(@intCast(api.value_type(state, 1)))) == .number)
        @as(usize, @intFromFloat(api.to_number(state, 1)))
    else
        0;
    api.push_boolean(state, if (cbs.pane_has_bell(cbs.app, pane_id)) 1 else 0);
    return 1;
}

pub fn l_pane_exists(state: *State) callconv(.c) c_int {
    const ctx = bridgeContext(state);
    const api = ctx.api;
    const cbs = ctx.app_callbacks orelse {
        api.push_boolean(state, 0);
        return 1;
    };
    const pane_id: usize = if (@as(LuaType, @fromBackingInt(@intCast(api.value_type(state, 1)))) == .number)
        @as(usize, @intFromFloat(api.to_number(state, 1)))
    else
        0;
    api.push_boolean(state, if (cbs.pane_exists(cbs.app, pane_id)) 1 else 0);
    return 1;
}

pub fn l_focus_pane_by_id(state: *State) callconv(.c) c_int {
    const ctx = bridgeContext(state);
    const api = ctx.api;
    const cbs = ctx.app_callbacks orelse {
        api.push_boolean(state, 0);
        return 1;
    };
    const pane_id: usize = if (@as(LuaType, @fromBackingInt(@intCast(api.value_type(state, 1)))) == .number)
        @as(usize, @intFromFloat(api.to_number(state, 1)))
    else
        0;
    api.push_boolean(state, if (cbs.focus_pane_by_id(cbs.app, pane_id)) 1 else 0);
    return 1;
}

pub fn l_switch_tab_by_id(state: *State) callconv(.c) c_int {
    const ctx = bridgeContext(state);
    const api = ctx.api;
    const cbs = ctx.app_callbacks orelse {
        api.push_boolean(state, 0);
        return 1;
    };
    const tab_id: usize = if (@as(LuaType, @fromBackingInt(@intCast(api.value_type(state, 1)))) == .number)
        @as(usize, @intFromFloat(api.to_number(state, 1)))
    else
        0;
    api.push_boolean(state, if (cbs.switch_tab_by_id(cbs.app, tab_id)) 1 else 0);
    return 1;
}

pub fn l_close_tab_by_id(state: *State) callconv(.c) c_int {
    const ctx = bridgeContext(state);
    const api = ctx.api;
    const cbs = ctx.app_callbacks orelse {
        api.push_boolean(state, 0);
        return 1;
    };
    const tab_id: usize = if (@as(LuaType, @fromBackingInt(@intCast(api.value_type(state, 1)))) == .number)
        @as(usize, @intFromFloat(api.to_number(state, 1)))
    else
        0;
    api.push_boolean(state, if (cbs.close_tab_by_id(cbs.app, tab_id)) 1 else 0);
    return 1;
}

pub fn l_move_tab_to_workspace(state: *State) callconv(.c) c_int {
    const ctx = bridgeContext(state);
    const api = ctx.api;
    const cbs = ctx.app_callbacks orelse {
        api.push_boolean(state, 0);
        return 1;
    };
    const tab_id: usize = if (@as(LuaType, @fromBackingInt(@intCast(api.value_type(state, 1)))) == .number)
        @as(usize, @intFromFloat(api.to_number(state, 1)))
    else
        0;
    const ws_idx: usize = if (@as(LuaType, @fromBackingInt(@intCast(api.value_type(state, 2)))) == .number)
        @as(usize, @intFromFloat(api.to_number(state, 2)))
    else
        0;
    api.push_boolean(state, if (cbs.move_tab_to_workspace(cbs.app, tab_id, ws_idx)) 1 else 0);
    return 1;
}

pub fn l_move_pane_to_tab(state: *State) callconv(.c) c_int {
    const ctx = bridgeContext(state);
    const api = ctx.api;
    api.push_boolean(state, 0);
    const cbs = ctx.app_callbacks orelse return 1;
    const pane_id = luaPaneIdArg(api, state, 1) orelse return 1;
    const tab_id = luaPaneIdArg(api, state, 2) orelse return 1;
    var direction_len: usize = 0;
    const direction_name = (api.to_lstring(state, 3, &direction_len) orelse return 1)[0..direction_len];
    const direction: @import("../mux/types.zig").SplitDirection = if (std.mem.eql(u8, direction_name, "vertical"))
        .vertical
    else if (std.mem.eql(u8, direction_name, "horizontal"))
        .horizontal
    else
        return 1;
    if (@as(LuaType, @fromBackingInt(@intCast(api.value_type(state, 4)))) != .number) return 1;
    const ratio = api.to_number(state, 4);
    if (!std.math.isFinite(ratio) or ratio <= 0 or ratio >= 1) return 1;
    api.push_boolean(state, if (cbs.move_pane_to_tab(cbs.app, pane_id, tab_id, direction, @floatCast(ratio))) 1 else 0);
    return 1;
}

pub fn l_move_pane_to_workspace(state: *State) callconv(.c) c_int {
    const ctx = bridgeContext(state);
    const api = ctx.api;
    const cbs = ctx.app_callbacks orelse {
        api.push_boolean(state, 0);
        return 1;
    };
    const pane_id: usize = if (@as(LuaType, @fromBackingInt(@intCast(api.value_type(state, 1)))) == .number)
        @as(usize, @intFromFloat(api.to_number(state, 1)))
    else
        0;
    const ws_idx: usize = if (@as(LuaType, @fromBackingInt(@intCast(api.value_type(state, 2)))) == .number)
        @as(usize, @intFromFloat(api.to_number(state, 2)))
    else
        0;
    api.push_boolean(state, if (cbs.move_pane_to_workspace(cbs.app, pane_id, ws_idx)) 1 else 0);
    return 1;
}

pub fn l_bell_pane(state: *State) callconv(.c) c_int {
    const ctx = bridgeContext(state);
    const api = ctx.api;
    const cbs = ctx.app_callbacks orelse {
        api.push_boolean(state, 0);
        return 1;
    };
    const pane_id: usize = if (@as(LuaType, @fromBackingInt(@intCast(api.value_type(state, 1)))) == .number)
        @as(usize, @intFromFloat(api.to_number(state, 1)))
    else
        0;
    api.push_boolean(state, if (cbs.bell_pane(cbs.app, pane_id)) 1 else 0);
    return 1;
}

pub fn l_send_text_to_pane(state: *State) callconv(.c) c_int {
    const ctx = bridgeContext(state);
    const api = ctx.api;
    const cbs = ctx.app_callbacks orelse {
        api.push_boolean(state, 0);
        return 1;
    };
    const pane_id: usize = if (@as(LuaType, @fromBackingInt(@intCast(api.value_type(state, 1)))) == .number)
        @as(usize, @intFromFloat(api.to_number(state, 1)))
    else
        0;
    var len: usize = 0;
    const ptr = if (@as(LuaType, @fromBackingInt(@intCast(api.value_type(state, 2)))) == .string)
        api.to_lstring(state, 2, &len)
    else
        null;
    const text: []const u8 = if (ptr) |p| p[0..len] else "";
    api.push_boolean(state, if (cbs.send_text_to_pane(cbs.app, pane_id, text)) 1 else 0);
    return 1;
}

pub fn l_respawn_pane(state: *State) callconv(.c) c_int {
    const ctx = bridgeContext(state);
    const api = ctx.api;
    const reason: [:0]const u8 = blk: {
        const cbs = ctx.app_callbacks orelse break :blk "unavailable";
        const respawn = cbs.respawn_pane orelse break :blk "unavailable";
        var pane_id: usize = 0;
        if (@as(LuaType, @fromBackingInt(@intCast(api.value_type(state, 1)))) == .number) {
            const value = api.to_number(state, 1);
            if (!std.math.isFinite(value) or value < 1 or value >= @as(f64, @floatFromInt(std.math.maxInt(usize)))) break :blk "PaneNotFound";
            pane_id = @intFromFloat(value);
        }
        const failure = respawn(cbs.app, pane_id) orelse {
            api.push_boolean(state, 1);
            return 1;
        };
        break :blk failure;
    };
    api.push_boolean(state, 0);
    api.push_lstring(state, reason.ptr, reason.len);
    return 2;
}

pub fn l_close_pane_by_id(state: *State) callconv(.c) c_int {
    const ctx = bridgeContext(state);
    const api = ctx.api;
    const cbs = ctx.app_callbacks orelse {
        api.push_boolean(state, 0);
        return 1;
    };
    const pane_id: usize = if (@as(LuaType, @fromBackingInt(@intCast(api.value_type(state, 1)))) == .number)
        @as(usize, @intFromFloat(api.to_number(state, 1)))
    else
        0;
    api.push_boolean(state, if (cbs.close_pane_by_id(cbs.app, pane_id)) 1 else 0);
    return 1;
}

pub fn l_send_key_to_pane(state: *State) callconv(.c) c_int {
    const ctx = bridgeContext(state);
    const api = ctx.api;
    const cbs = ctx.app_callbacks orelse {
        api.push_boolean(state, 0);
        return 1;
    };
    const pane_id: usize = if (@as(LuaType, @fromBackingInt(@intCast(api.value_type(state, 1)))) == .number)
        @as(usize, @intFromFloat(api.to_number(state, 1)))
    else
        0;
    var key_len: usize = 0;
    const key_ptr = if (@as(LuaType, @fromBackingInt(@intCast(api.value_type(state, 2)))) == .string)
        api.to_lstring(state, 2, &key_len)
    else
        null;
    const key_name: []const u8 = if (key_ptr) |p| p[0..key_len] else "";
    const mods: u32 = if (@as(LuaType, @fromBackingInt(@intCast(api.value_type(state, 3)))) == .number)
        @as(u32, @intFromFloat(api.to_number(state, 3)))
    else
        0;
    api.push_boolean(state, if (cbs.send_key_to_pane(cbs.app, pane_id, key_name, mods)) 1 else 0);
    return 1;
}

pub fn l_send_text(state: *State) callconv(.c) c_int {
    const ctx = bridgeContext(state);
    const api = ctx.api;
    const cbs = ctx.app_callbacks orelse {
        api.push_boolean(state, 0);
        return 1;
    };
    var len: usize = 0;
    const ptr = if (@as(LuaType, @fromBackingInt(@intCast(api.value_type(state, 1)))) == .string)
        api.to_lstring(state, 1, &len)
    else
        null;
    const text: []const u8 = if (ptr) |p| p[0..len] else "";
    api.push_boolean(state, if (cbs.send_text_to_pane(cbs.app, cbs.get_current_pane_id(cbs.app), text)) 1 else 0);
    return 1;
}

pub fn l_copy_selection(state: *State) callconv(.c) c_int {
    const ctx = bridgeContext(state);
    if (ctx.app_callbacks) |cbs| cbs.copy_selection(cbs.app);
    return 0;
}

pub fn l_clipboard_write(state: *State) callconv(.c) c_int {
    const ctx = bridgeContext(state);
    const api = ctx.api;
    var success = false;
    if (@as(LuaType, @fromBackingInt(@intCast(api.value_type(state, 1)))) == .string) {
        var len: usize = 0;
        if (api.to_lstring(state, 1, &len)) |ptr| {
            if (ctx.app_callbacks) |cbs| {
                if (cbs.clipboard_write) |write| success = write(cbs.app, ptr[0..len]);
            }
        }
    }
    api.push_boolean(state, if (success) 1 else 0);
    return 1;
}

pub fn l_paste_clipboard(state: *State) callconv(.c) c_int {
    const ctx = bridgeContext(state);
    if (ctx.app_callbacks) |cbs| cbs.paste_clipboard(cbs.app);
    return 0;
}

pub fn l_clipboard_read(state: *State) callconv(.c) c_int {
    const ctx = bridgeContext(state);
    const text = if (ctx.app_callbacks) |cbs|
        if (cbs.clipboard_read) |read| read(cbs.app) else ""
    else
        "";
    ctx.api.push_lstring(state, text.ptr, text.len);
    return 1;
}

pub fn l_scroll_active(state: *State) callconv(.c) c_int {
    const ctx = bridgeContext(state);
    const api = ctx.api;
    const cbs = ctx.app_callbacks orelse return 0;
    const delta: isize = if (@as(LuaType, @fromBackingInt(@intCast(api.value_type(state, 1)))) == .number)
        @intFromFloat(api.to_number(state, 1))
    else
        0;
    cbs.scroll_active(cbs.app, delta);
    return 0;
}

pub fn l_scroll_active_page(state: *State) callconv(.c) c_int {
    const ctx = bridgeContext(state);
    const api = ctx.api;
    const cbs = ctx.app_callbacks orelse return 0;
    const pages: isize = if (@as(LuaType, @fromBackingInt(@intCast(api.value_type(state, 1)))) == .number)
        @intFromFloat(api.to_number(state, 1))
    else
        0;
    cbs.scroll_active_page(cbs.app, pages);
    return 0;
}

pub fn l_scroll_active_top(state: *State) callconv(.c) c_int {
    const ctx = bridgeContext(state);
    if (ctx.app_callbacks) |cbs| cbs.scroll_active_top(cbs.app);
    return 0;
}

pub fn l_scroll_active_bottom(state: *State) callconv(.c) c_int {
    const ctx = bridgeContext(state);
    if (ctx.app_callbacks) |cbs| cbs.scroll_active_bottom(cbs.app);
    return 0;
}

pub fn l_prompt_jump(state: *State) callconv(.c) c_int {
    const ctx = bridgeContext(state);
    const api = ctx.api;
    const cbs = ctx.app_callbacks orelse return 0;
    var direction_len: usize = 0;
    const direction_ptr = if (@as(LuaType, @fromBackingInt(@intCast(api.value_type(state, 1)))) == .string)
        api.to_lstring(state, 1, &direction_len)
    else
        null;
    cbs.prompt_jump(cbs.app, if (direction_ptr) |ptr| ptr[0..direction_len] else "next");
    return 0;
}

pub fn l_copy_mode_enter(state: *State) callconv(.c) c_int {
    const ctx = bridgeContext(state);
    if (ctx.app_callbacks) |cbs| cbs.copy_mode_enter(cbs.app);
    return 0;
}

pub fn l_copy_mode_exit(state: *State) callconv(.c) c_int {
    const ctx = bridgeContext(state);
    if (ctx.app_callbacks) |cbs| cbs.copy_mode_exit(cbs.app);
    return 0;
}

pub fn l_copy_mode_move(state: *State) callconv(.c) c_int {
    const ctx = bridgeContext(state);
    const api = ctx.api;
    const cbs = ctx.app_callbacks orelse return 0;

    var direction_len: usize = 0;
    const direction_ptr = if (@as(LuaType, @fromBackingInt(@intCast(api.value_type(state, 1)))) == .string)
        api.to_lstring(state, 1, &direction_len)
    else
        null;
    const direction: []const u8 = if (direction_ptr) |ptr| ptr[0..direction_len] else return 0;
    const extend = api.to_boolean(state, 2) != 0;
    cbs.copy_mode_move(cbs.app, direction, extend);
    return 0;
}

pub fn l_copy_mode_begin_selection(state: *State) callconv(.c) c_int {
    const ctx = bridgeContext(state);
    const api = ctx.api;
    const block = api.to_boolean(state, 1) != 0;
    if (ctx.app_callbacks) |cbs| cbs.copy_mode_begin_selection(cbs.app, block);
    return 0;
}

pub fn l_copy_mode_clear_selection(state: *State) callconv(.c) c_int {
    const ctx = bridgeContext(state);
    if (ctx.app_callbacks) |cbs| cbs.copy_mode_clear_selection(cbs.app);
    return 0;
}

pub fn l_copy_mode_copy(state: *State) callconv(.c) c_int {
    const ctx = bridgeContext(state);
    if (ctx.app_callbacks) |cbs| cbs.copy_mode_copy(cbs.app);
    return 0;
}

pub fn l_paste_confirm(state: *State) callconv(.c) c_int {
    const ctx = bridgeContext(state);
    const cbs = ctx.app_callbacks orelse return 0;
    const callback = cbs.paste_confirm orelse return 0;
    const pane_id = luaPaneIdArg(ctx.api, state, 1) orelse return 0;
    const generation = luaPaneIdArg(ctx.api, state, 2) orelse return 0;
    const allow = ctx.api.to_boolean(state, 3) != 0;
    ctx.api.push_boolean(state, if (callback(cbs.app, pane_id, generation, allow)) 1 else 0);
    return 1;
}

pub fn l_clipboard_read_authorize(state: *State) callconv(.c) c_int {
    const ctx = bridgeContext(state);
    const cbs = ctx.app_callbacks orelse return 0;
    const callback = cbs.clipboard_read_authorize orelse return 0;
    const pane_id = luaPaneIdArg(ctx.api, state, 1) orelse return 0;
    const allow = ctx.api.to_boolean(state, 2) != 0;
    const generation = luaPaneIdArg(ctx.api, state, 3);
    ctx.api.push_boolean(state, if (callback(cbs.app, pane_id, allow, generation)) 1 else 0);
    return 1;
}

pub fn l_copy_mode_open_search(state: *State) callconv(.c) c_int {
    const ctx = bridgeContext(state);
    if (ctx.app_callbacks) |cbs| cbs.copy_mode_open_search(cbs.app);
    return 0;
}

pub fn l_copy_mode_search_set_query(state: *State) callconv(.c) c_int {
    const ctx = bridgeContext(state);
    const api = ctx.api;
    const cbs = ctx.app_callbacks orelse return 0;

    var query_len: usize = 0;
    const query_ptr = if (@as(LuaType, @fromBackingInt(@intCast(api.value_type(state, 1)))) == .string)
        api.to_lstring(state, 1, &query_len)
    else
        null;
    const query: []const u8 = if (query_ptr) |ptr| ptr[0..query_len] else "";
    cbs.copy_mode_search_set_query(cbs.app, query);
    return 0;
}

pub fn l_copy_mode_search_next(state: *State) callconv(.c) c_int {
    const ctx = bridgeContext(state);
    if (ctx.app_callbacks) |cbs| cbs.copy_mode_search_next(cbs.app);
    return 0;
}

pub fn l_copy_mode_search_prev(state: *State) callconv(.c) c_int {
    const ctx = bridgeContext(state);
    if (ctx.app_callbacks) |cbs| cbs.copy_mode_search_prev(cbs.app);
    return 0;
}

pub fn l_terminal_find(state: *State) callconv(.c) c_int {
    const ctx = bridgeContext(state);
    const api = ctx.api;
    const cbs = ctx.app_callbacks orelse return 0;
    const id = luaPaneIdArg(api, state, 1) orelse return 0;
    const session = luaPaneIdArg(api, state, 2) orelse return 0;
    var op_len: usize = 0;
    const op = api.to_lstring(state, 3, &op_len) orelse return 0;
    var query_len: usize = 0;
    const query = api.to_lstring(state, 4, &query_len);
    api.push_boolean(state, if (cbs.terminal_find(cbs.app, id, session, op[0..op_len], if (query) |q| q[0..query_len] else "")) 1 else 0);
    return 1;
}

pub fn l_select_minimized_pane(state: *State) callconv(.c) c_int {
    const cbs = bridgeContext(state).app_callbacks orelse return 0;
    if (cbs.select_minimized_pane) |callback| callback(cbs.app);
    return 0;
}

pub fn l_quick_select_start(state: *State) callconv(.c) c_int {
    const ctx = bridgeContext(state);
    const api = ctx.api;
    const cbs = ctx.app_callbacks orelse return 0;
    var action_len: usize = 0;
    const action_ptr = if (@as(LuaType, @fromBackingInt(@intCast(api.value_type(state, 1)))) == .string)
        api.to_lstring(state, 1, &action_len)
    else
        null;
    const action: []const u8 = if (action_ptr) |ptr| ptr[0..action_len] else "open";
    cbs.quick_select_start(cbs.app, action);
    return 0;
}

pub fn l_quick_select_handlers(state: *State) callconv(.c) c_int {
    const ctx = bridgeContext(state);
    const api = ctx.api;
    if (ctx.quick_select_match_ref != LUA_NOREF) {
        api.unref(state, LUA_REGISTRYINDEX, ctx.quick_select_match_ref);
        ctx.quick_select_match_ref = LUA_NOREF;
    }
    if (ctx.quick_select_action_ref != LUA_NOREF) {
        api.unref(state, LUA_REGISTRYINDEX, ctx.quick_select_action_ref);
        ctx.quick_select_action_ref = LUA_NOREF;
    }
    if (@as(LuaType, @fromBackingInt(@intCast(api.value_type(state, 1)))) != .function or @as(LuaType, @fromBackingInt(@intCast(api.value_type(state, 2)))) != .function) {
        std.log.err("lua: quick_select_handlers expects match and action functions", .{});
        return 0;
    }
    api.push_value(state, 1);
    ctx.quick_select_match_ref = api.ref(state, LUA_REGISTRYINDEX);
    api.push_value(state, 2);
    ctx.quick_select_action_ref = api.ref(state, LUA_REGISTRYINDEX);
    return 0;
}

pub fn l_link_route_handler(state: *State) callconv(.c) c_int {
    const ctx = bridgeContext(state);
    const api = ctx.api;
    if (ctx.link_route_ref != LUA_NOREF) {
        api.unref(state, LUA_REGISTRYINDEX, ctx.link_route_ref);
        ctx.link_route_ref = LUA_NOREF;
    }
    if (@as(LuaType, @fromBackingInt(@intCast(api.value_type(state, 1)))) != .function) {
        std.log.err("lua: link_route_handler expects a function", .{});
        return 0;
    }
    api.push_value(state, 1);
    ctx.link_route_ref = api.ref(state, LUA_REGISTRYINDEX);
    return 0;
}
