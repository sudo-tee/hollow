const std = @import("std");
const font_discovery = @import("../render/font_discovery.zig");
const io = @import("../io.zig");
const platform = @import("../platform.zig");
const shader_validation = @import("../render/shaders/validation.zig");
const shadertoy = @import("../render/shaders/shadertoy.zig");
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
const pushOwnedString = payload_mod.pushOwnedString;
const pushJsonValue = payload_mod.pushJsonValue;
const luaValueToJson = payload_mod.luaValueToJson;
const luaValueToOwnedString = bridge.luaValueToOwnedString;
const TimedCallback = bridge.TimedCallback;
const MenuAction = bridge.MenuAction;
const no_menu_surface = bridge.no_menu_surface;
const luaPaneIdArg = @import("term.zig").luaPaneIdArg;

pub fn l_log(state: *State) callconv(.c) c_int {
    const ctx = bridgeContext(state);
    const api = ctx.api;
    const argc = api.get_top(state);
    if (argc < 1) {
        std.log.info("lua: <empty>", .{});
        return 0;
    }

    const value_type: LuaType = @fromBackingInt(@intCast(api.value_type(state, 1)));
    switch (value_type) {
        .string => {
            var len: usize = 0;
            const ptr = api.to_lstring(state, 1, &len) orelse return 0;
            std.log.info("lua: {s}", .{ptr[0..len]});
        },
        .number => std.log.info("lua: {d}", .{api.to_number(state, 1)}),
        .boolean => std.log.info("lua: {s}", .{if (api.to_boolean(state, 1) != 0) "true" else "false"}),
        else => std.log.info("lua: <type {d}>", .{@backingInt(value_type)}),
    }

    return 0;
}

pub fn l_strftime(state: *State) callconv(.c) c_int {
    const ctx = bridgeContext(state);
    const api = ctx.api;

    var fmt_len: usize = 0;
    const fmt_ptr = if (@as(LuaType, @fromBackingInt(@intCast(api.value_type(state, 1)))) == .string)
        api.to_lstring(state, 1, &fmt_len)
    else
        null;
    const fmt = if (fmt_ptr) |p| p[0..fmt_len] else "%B %e, %H:%M:%S";

    const lt = platform.getLocalTime();

    var out: [128]u8 = undefined;
    var writer: std.Io.Writer = .fixed(&out);

    var i: usize = 0;
    while (i < fmt.len) : (i += 1) {
        if (fmt[i] != '%' or i + 1 >= fmt.len) {
            writer.writeByte(fmt[i]) catch break;
            continue;
        }
        i += 1;
        switch (fmt[i]) {
            '%' => writer.writeByte('%') catch break,
            'H' => writer.print("{d:0>2}", .{lt.hour}) catch break,
            'M' => writer.print("{d:0>2}", .{lt.minute}) catch break,
            'S' => writer.print("{d:0>2}", .{lt.second}) catch break,
            'e' => writer.print("{d}", .{lt.day}) catch break,
            'Y' => writer.print("{d}", .{lt.year}) catch break,
            'B' => writer.writeAll(monthName(@intCast(lt.month))) catch break,
            else => {
                writer.writeByte('%') catch break;
                writer.writeByte(fmt[i]) catch break;
            },
        }
    }

    const written = out[0..writer.end];
    api.push_lstring(state, written.ptr, written.len);
    return 1;
}

pub fn l_shader_validate(state: *State) callconv(.c) c_int {
    const ctx = bridgeContext(state);
    const api = ctx.api;
    const result = blk: {
        if (api.value_type(state, 1) != @backingInt(LuaType.string))
            break :blk shader_validation.Result.failure(.invalid_argument, "hollow.shader.validate expects a string path");
        var len: usize = 0;
        const path = api.to_lstring(state, 1, &len) orelse
            break :blk shader_validation.Result.failure(.invalid_argument, "hollow.shader.validate expects a string path");
        break :blk shader_validation.validateFile(ctx.cfg.allocator, path[0..len], shadertoy.native_target);
    };
    api.create_table(state, 0, 4);
    api.push_boolean(state, if (result.valid) 1 else 0);
    api.set_field(state, -2, "valid");
    const code = @tagName(result.code);
    api.push_lstring(state, code.ptr, code.len);
    api.set_field(state, -2, "code");
    const message = result.log.slice();
    api.push_lstring(state, message.ptr, message.len);
    api.set_field(state, -2, "message");
    const target = @tagName(shadertoy.native_target);
    api.push_lstring(state, target.ptr, target.len);
    api.set_field(state, -2, "target");
    return 1;
}

pub fn l_list_fonts(state: *State) callconv(.c) c_int {
    const ctx = bridgeContext(state);
    const api = ctx.api;

    const allocator = std.heap.page_allocator;
    const families = font_discovery.listAvailableFontsDetailed(allocator) catch {
        api.create_table(state, 0, 0);
        return 1;
    };
    defer {
        for (families) |*family| family.deinit(allocator);
        allocator.free(families);
    }

    api.create_table(state, 0, @intCast(families.len));
    for (families, 0..) |family, family_index| {
        api.create_table(state, 0, 2);

        api.push_lstring(state, family.family.ptr, family.family.len);
        api.set_field(state, -2, "family");

        api.create_table(state, 0, @intCast(family.styles.len));
        for (family.styles, 0..) |style, style_index| {
            api.push_lstring(state, style.style.ptr, style.style.len);
            api.rawseti(state, -2, @intCast(style_index + 1));
        }
        api.set_field(state, -2, "styles");

        api.rawseti(state, -2, @intCast(family_index + 1));
    }

    return 1;
}

pub fn monthName(month: u8) []const u8 {
    return switch (month) {
        1 => "January",
        2 => "February",
        3 => "March",
        4 => "April",
        5 => "May",
        6 => "June",
        7 => "July",
        8 => "August",
        9 => "September",
        10 => "October",
        11 => "November",
        12 => "December",
        else => "",
    };
}

pub fn l_schedule(state: *State) callconv(.c) c_int {
    const ctx = bridgeContext(state);
    const api = ctx.api;
    if (@as(LuaType, @fromBackingInt(@intCast(api.value_type(state, 1)))) != .function) {
        std.log.err("lua: schedule expects a function", .{});
        return 0;
    }

    api.push_value(state, 1);
    const callback_ref = api.ref(state, LUA_REGISTRYINDEX);
    ctx.deferred_callback_refs.append(ctx.cfg.allocator, callback_ref) catch {
        api.unref(state, LUA_REGISTRYINDEX, callback_ref);
    };
    return 0;
}

pub fn l_defer(state: *State) callconv(.c) c_int {
    const ctx = bridgeContext(state);
    const api = ctx.api;

    if (@as(LuaType, @fromBackingInt(@intCast(api.value_type(state, 1)))) != .function) {
        std.log.err("lua: defer expects a function", .{});
        return 0;
    }

    var timeout_ms: i64 = 0;
    if (api.get_top(state) >= 2) {
        timeout_ms = @intFromFloat(api.to_number(state, 2));
    }

    api.push_value(state, 1);
    const callback_ref = api.ref(state, LUA_REGISTRYINDEX);

    if (timeout_ms > 0) {
        const now: i64 = if (ctx.app_callbacks) |cbs| cbs.now_ms(cbs.app) else 0;
        ctx.timed_callback_refs.append(ctx.cfg.allocator, TimedCallback{
            .ref = callback_ref,
            .expires_at_ms = now + timeout_ms,
        }) catch {
            api.unref(state, LUA_REGISTRYINDEX, callback_ref);
        };
    } else {
        ctx.deferred_callback_refs.append(ctx.cfg.allocator, callback_ref) catch {
            api.unref(state, LUA_REGISTRYINDEX, callback_ref);
        };
    }
    return 0;
}

/// hollow.on_top_bar(fn(index, is_active, is_hovered, hover_close, fallback_title) -> string|nil)
pub fn l_on_top_bar(state: *State) callconv(.c) c_int {
    const ctx = bridgeContext(state);
    const api = ctx.api;
    const arg_type: LuaType = @fromBackingInt(@intCast(api.value_type(state, 1)));

    if (arg_type == .nil_type) {
        if (ctx.top_bar_ref != LUA_NOREF) {
            api.unref(state, LUA_REGISTRYINDEX, ctx.top_bar_ref);
            ctx.top_bar_ref = LUA_NOREF;
        }
        return 0;
    }

    if (arg_type != .function) {
        std.log.err("lua: on_top_bar expects a function, got type {d}", .{@backingInt(arg_type)});
        return 0;
    }

    if (ctx.top_bar_ref != LUA_NOREF) {
        api.unref(state, LUA_REGISTRYINDEX, ctx.top_bar_ref);
    }

    api.push_value(state, 1);
    ctx.top_bar_ref = api.ref(state, LUA_REGISTRYINDEX);
    std.log.info("lua: top bar handler registered", .{});
    return 0;
}

/// hollow.on_workspace_title(fn(index, is_active, fallback_title) -> string|nil)
pub fn l_on_workspace_title(state: *State) callconv(.c) c_int {
    const ctx = bridgeContext(state);
    const api = ctx.api;
    const arg_type: LuaType = @fromBackingInt(@intCast(api.value_type(state, 1)));

    if (arg_type == .nil_type) {
        if (ctx.workspace_title_ref != LUA_NOREF) {
            api.unref(state, LUA_REGISTRYINDEX, ctx.workspace_title_ref);
            ctx.workspace_title_ref = LUA_NOREF;
        }
        return 0;
    }

    if (arg_type != .function) {
        std.log.err("lua: on_workspace_title expects a function, got type {d}", .{@backingInt(arg_type)});
        return 0;
    }

    if (ctx.workspace_title_ref != LUA_NOREF) {
        api.unref(state, LUA_REGISTRYINDEX, ctx.workspace_title_ref);
    }

    api.push_value(state, 1);
    ctx.workspace_title_ref = api.ref(state, LUA_REGISTRYINDEX);
    std.log.info("lua: workspace title handler registered", .{});
    return 0;
}

/// hollow.on_gui_ready(fn())
pub fn l_on_gui_ready(state: *State) callconv(.c) c_int {
    const ctx = bridgeContext(state);
    const api = ctx.api;
    const arg_type: LuaType = @fromBackingInt(@intCast(api.value_type(state, 1)));

    if (arg_type == .nil_type) {
        if (ctx.gui_ready_ref != LUA_NOREF) {
            api.unref(state, LUA_REGISTRYINDEX, ctx.gui_ready_ref);
            ctx.gui_ready_ref = LUA_NOREF;
        }
        return 0;
    }

    if (arg_type != .function) {
        std.log.err("lua: on_gui_ready expects a function, got type {d}", .{@backingInt(arg_type)});
        return 0;
    }

    if (ctx.gui_ready_ref != LUA_NOREF) {
        api.unref(state, LUA_REGISTRYINDEX, ctx.gui_ready_ref);
    }

    api.push_value(state, 1);
    ctx.gui_ready_ref = api.ref(state, LUA_REGISTRYINDEX);
    return 0;
}

/// hollow.on_status(fn(side, active_tab_index, tab_count) -> { segments... } | nil)
pub fn l_on_status(state: *State) callconv(.c) c_int {
    const ctx = bridgeContext(state);
    const api = ctx.api;
    const arg_type: LuaType = @fromBackingInt(@intCast(api.value_type(state, 1)));

    if (arg_type == .nil_type) {
        if (ctx.status_ref != LUA_NOREF) {
            api.unref(state, LUA_REGISTRYINDEX, ctx.status_ref);
            ctx.status_ref = LUA_NOREF;
        }
        return 0;
    }

    if (arg_type != .function) {
        std.log.err("lua: on_status expects a function, got type {d}", .{@backingInt(arg_type)});
        return 0;
    }

    if (ctx.status_ref != LUA_NOREF) {
        api.unref(state, LUA_REGISTRYINDEX, ctx.status_ref);
    }

    api.push_value(state, 1);
    ctx.status_ref = api.ref(state, LUA_REGISTRYINDEX);
    std.log.info("lua: status handler registered", .{});
    return 0;
}

pub fn l_is_leader_active(state: *State) callconv(.c) c_int {
    const ctx = bridgeContext(state);
    const api = ctx.api;
    const cbs = ctx.app_callbacks orelse return 0;
    api.push_boolean(state, if (cbs.is_leader_active(cbs.app)) 1 else 0);
    return 1;
}

pub fn l_set_leader_state(state: *State) callconv(.c) c_int {
    const ctx = bridgeContext(state);
    const api = ctx.api;
    const cbs = ctx.app_callbacks orelse return 0;

    const active = api.to_boolean(state, 1) != 0;
    const expires_at_ms: i64 = if (@as(LuaType, @fromBackingInt(@intCast(api.value_type(state, 2)))) == .number)
        @intFromFloat(api.to_number(state, 2))
    else
        0;
    cbs.set_leader_state(cbs.app, active, expires_at_ms);
    return 0;
}

pub fn l_set_bar_cache_state(state: *State) callconv(.c) c_int {
    const ctx = bridgeContext(state);
    const api = ctx.api;
    const cbs = ctx.app_callbacks orelse return 0;

    var surface_len: usize = 0;
    const surface = api.to_lstring(state, 1, &surface_len) orelse return 0;
    const dirty = api.to_boolean(state, 2) != 0;
    const expires_at_ms: i64 = if (@as(LuaType, @fromBackingInt(@intCast(api.value_type(state, 3)))) == .number)
        @intFromFloat(api.to_number(state, 3))
    else
        0;
    const visible = api.to_boolean(state, 4) != 0;
    cbs.set_bar_cache_state(cbs.app, surface[0..surface_len], dirty, expires_at_ms, visible);
    return 0;
}

pub fn l_request_layout_refresh(state: *State) callconv(.c) c_int {
    const ctx = bridgeContext(state);
    const cbs = ctx.app_callbacks orelse return 0;
    cbs.request_layout_refresh(cbs.app);
    return 0;
}

/// Wakes the frame loop for a repaint without recomputing pane layout.
pub fn l_request_redraw(state: *State) callconv(.c) c_int {
    const ctx = bridgeContext(state);
    const cbs = ctx.app_callbacks orelse return 0;
    if (cbs.request_redraw) |callback| callback(cbs.app) else cbs.request_layout_refresh(cbs.app);
    return 0;
}

pub fn l_play_activity_sound(state: *State) callconv(.c) c_int {
    const ctx = bridgeContext(state);
    const cbs = ctx.app_callbacks orelse return 0;
    const callback = cbs.play_activity_sound orelse return 0;
    var len: usize = 0;
    const name = ctx.api.to_lstring(state, 1, &len) orelse return 0;
    const cue = std.meta.stringToEnum(@import("../app/audio_cues_windows.zig").Cue, name[0..len]) orelse return 0;
    if (cue == .bell) return 0;
    const sound_path = if (ctx.api.to_lstring(state, 2, &len)) |ptr| ptr[0..len] else null;
    callback(cbs.app, cue, sound_path);
    return 0;
}

pub fn l_request_window_minimize(state: *State) callconv(.c) c_int {
    const cbs = bridgeContext(state).app_callbacks orelse return 0;
    if (cbs.request_window_minimize) |callback| callback(cbs.app);
    return 0;
}

pub fn l_request_window_close(state: *State) callconv(.c) c_int {
    const cbs = bridgeContext(state).app_callbacks orelse return 0;
    if (cbs.request_window_close) |callback| callback(cbs.app);
    return 0;
}

pub fn l_request_window_toggle_maximize(state: *State) callconv(.c) c_int {
    const cbs = bridgeContext(state).app_callbacks orelse return 0;
    if (cbs.request_window_toggle_maximize) |callback| callback(cbs.app);
    return 0;
}

pub fn l_window_is_maximized(state: *State) callconv(.c) c_int {
    const ctx = bridgeContext(state);
    const maximized = if (ctx.app_callbacks) |cbs|
        if (cbs.window_is_maximized) |callback| callback(cbs.app) else false
    else
        false;
    ctx.api.push_boolean(state, if (maximized) 1 else 0);
    return 1;
}

pub fn l_get_window_width(state: *State) callconv(.c) c_int {
    const ctx = bridgeContext(state);
    const api = ctx.api;
    const cbs = ctx.app_callbacks orelse {
        api.push_number(state, 0);
        return 1;
    };
    api.push_number(state, @floatFromInt(cbs.get_window_width(cbs.app)));
    return 1;
}

pub fn l_get_window_height(state: *State) callconv(.c) c_int {
    const ctx = bridgeContext(state);
    const api = ctx.api;
    const cbs = ctx.app_callbacks orelse {
        api.push_number(state, 0);
        return 1;
    };
    api.push_number(state, @floatFromInt(cbs.get_window_height(cbs.app)));
    return 1;
}

pub fn l_window_is_focused(state: *State) callconv(.c) c_int {
    const ctx = bridgeContext(state);
    const cbs = ctx.app_callbacks orelse {
        ctx.api.push_nil(state);
        return 1;
    };
    const focused = cbs.window_is_focused(cbs.app);
    ctx.api.push_boolean(state, if (focused) 1 else 0);
    return 1;
}

// Kept independent of app callbacks so startup/config-time text uses the same widths.
pub fn l_text_graphemes(state: *State) callconv(.c) c_int {
    const api = bridgeContext(state).api;
    var len: usize = 0;
    const ptr = api.to_lstring(state, 1, &len) orelse {
        api.create_table(state, 0, 0);
        return 1;
    };
    const text = ptr[0..len];
    api.create_table(state, 0, 0);
    var offset: usize = 0;
    var index: c_int = 1;
    while (@import("../text_width.zig").next(text[offset..])) |cluster| {
        api.create_table(state, 0, 2);
        api.push_lstring(state, cluster.text.ptr, cluster.text.len);
        api.set_field(state, -2, "text");
        api.push_number(state, @floatFromInt(cluster.width));
        api.set_field(state, -2, "width");
        api.rawseti(state, -2, index);
        index += 1;
        offset += cluster.len;
    }
    return 1;
}

pub fn l_now_ms(state: *State) callconv(.c) c_int {
    const ctx = bridgeContext(state);
    const api = ctx.api;
    const cbs = ctx.app_callbacks orelse {
        // Config-time/startup filters run before app callbacks are registered.
        api.push_number(state, @floatFromInt(@divFloor(io.nanoTimestamp(), std.time.ns_per_ms)));
        return 1;
    };
    api.push_number(state, @floatFromInt(cbs.now_ms(cbs.app)));
    return 1;
}

pub fn l_menu_query(state: *State) callconv(.c) c_int {
    const ctx = bridgeContext(state);
    const cbs = ctx.app_callbacks orelse return 0;
    const query = cbs.menu_query orelse return 0;
    const pane = luaPaneIdArg(ctx.api, state, 1) orelse return 0;
    var len: usize = 0;
    const ptr = ctx.api.to_lstring(state, 2, &len) orelse return 0;
    const action = std.meta.stringToEnum(MenuAction, ptr[0..len]) orelse return 0;
    const value = query(cbs.app, pane, action) orelse return 0;
    ctx.api.push_number(state, @floatFromInt(value));
    return 1;
}

pub fn l_menu_action(state: *State) callconv(.c) c_int {
    const ctx = bridgeContext(state);
    const cbs = ctx.app_callbacks orelse return 0;
    const enqueue = cbs.menu_action orelse return 0;
    const pane = luaPaneIdArg(ctx.api, state, 1) orelse return 0;
    var len: usize = 0;
    const ptr = ctx.api.to_lstring(state, 2, &len) orelse return 0;
    const action = std.meta.stringToEnum(MenuAction, ptr[0..len]) orelse return 0;
    ctx.api.push_boolean(state, @intFromBool(enqueue(cbs.app, pane, action, luaPaneIdArg(ctx.api, state, 3))));
    return 1;
}

pub fn l_menu_surfaces(state: *State) callconv(.c) c_int {
    const ctx = bridgeContext(state);
    for (&ctx.menu_surfaces, 1..) |*slot, index| {
        const arg: c_int = @intCast(index);
        const bits: u64 = if (ctx.api.value_type(state, arg) == @backingInt(LuaType.number))
            @bitCast(ctx.api.to_number(state, arg))
        else
            no_menu_surface;
        slot.store(bits, .release);
    }
    return 0;
}

pub fn l_reload_config(state: *State) callconv(.c) c_int {
    const ctx = bridgeContext(state);
    const api = ctx.api;
    const cbs = ctx.app_callbacks orelse {
        api.push_boolean(state, 0);
        return 1;
    };
    api.push_boolean(state, if (cbs.reload_config(cbs.app)) 1 else 0);
    return 1;
}

/// hollow.on_key(fn(key, mods) -> bool)
/// Registers a Lua function that is called for every key event before the
/// terminal sees it. Return true to consume the key.
pub fn l_on_key(state: *State) callconv(.c) c_int {
    const ctx = bridgeContext(state);
    const api = ctx.api;

    const arg_type: LuaType = @fromBackingInt(@intCast(api.value_type(state, 1)));

    // nil argument → unregister handler
    if (arg_type == .nil_type) {
        if (ctx.on_key_ref != LUA_NOREF) {
            api.unref(state, LUA_REGISTRYINDEX, ctx.on_key_ref);
            ctx.on_key_ref = LUA_NOREF;
        }
        return 0;
    }

    if (arg_type != .function) {
        std.log.err("lua: on_key expects a function, got type {d}", .{@backingInt(arg_type)});
        return 0;
    }

    // Unregister old handler if any.
    if (ctx.on_key_ref != LUA_NOREF) {
        api.unref(state, LUA_REGISTRYINDEX, ctx.on_key_ref);
    }

    // The function is at stack index 1 (top). luaL_ref pops it and returns a ref.
    ctx.on_key_ref = api.ref(state, LUA_REGISTRYINDEX);
    std.log.info("lua: on_key handler registered", .{});
    return 0;
}

/// hollow.on_file_drop(fn(event) -> nil|boolean|string)
/// Registers the handler used for dropped files. nil/true keeps default
/// insertion, false consumes the drop, and a string replaces inserted text.
pub fn l_on_file_drop(state: *State) callconv(.c) c_int {
    const ctx = bridgeContext(state);
    const api = ctx.api;
    const arg_type: LuaType = @fromBackingInt(@intCast(api.value_type(state, 1)));

    if (arg_type == .nil_type) {
        if (ctx.on_file_drop_ref != LUA_NOREF) {
            api.unref(state, LUA_REGISTRYINDEX, ctx.on_file_drop_ref);
            ctx.on_file_drop_ref = LUA_NOREF;
        }
        return 0;
    }

    if (arg_type != .function) {
        std.log.err("lua: on_file_drop expects a function or nil", .{});
        return 0;
    }

    if (ctx.on_file_drop_ref != LUA_NOREF) {
        api.unref(state, LUA_REGISTRYINDEX, ctx.on_file_drop_ref);
    }
    ctx.on_file_drop_ref = api.ref(state, LUA_REGISTRYINDEX);
    std.log.info("lua: on_file_drop handler registered", .{});
    return 0;
}

/// hollow.get_system_metrics() → table with CPU/GPU/memory stats
pub fn l_get_system_metrics(state: *State) callconv(.c) c_int {
    const ctx = bridgeContext(state);
    const api = ctx.api;

    api.create_table(state, 0, 12);

    const metrics = platform.getSystemMetrics(ctx.cfg.allocator) catch {
        api.push_string(state, "error");
        api.set_field(state, -2, "error");
        return 1;
    };

    api.push_number(state, metrics.cpu_usage);
    api.set_field(state, -2, "cpu_usage");

    api.push_number(state, @floatFromInt(metrics.memory_used_mb));
    api.set_field(state, -2, "memory_used_mb");

    api.push_number(state, @floatFromInt(metrics.memory_total_mb));
    api.set_field(state, -2, "memory_total_mb");

    api.push_number(state, metrics.gpu_usage);
    api.set_field(state, -2, "gpu_usage");

    api.push_number(state, @floatFromInt(metrics.gpu_memory_used_mb));
    api.set_field(state, -2, "gpu_memory_used_mb");

    api.push_number(state, @floatFromInt(metrics.gpu_memory_total_mb));
    api.set_field(state, -2, "gpu_memory_total_mb");

    return 1;
}
