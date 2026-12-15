const std = @import("std");
const host_lua = @import("../host/lua.zig");
const process_mod = @import("process.zig");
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
const asInt = @import("config.zig").asInt;
const luaStringField = @import("config.zig").luaStringField;
const luaPaneIdArg = @import("term.zig").luaPaneIdArg;
const termRequest = process_mod.termRequest;

/// Copies a `hollow.host.pty` descriptor table into `host`.
pub fn parsePtyHost(api: Api, state: *State, idx: c_int, arena: std.mem.Allocator, host: *@import("../pty/agent.zig").Host, session: bool) !void {
    if (luaStringField(api, state, idx, "error")) |text| {
        host.error_message = try arena.dupe(u8, text);
        return;
    }
    const target = if (session) try readSessionTarget(api, state, idx, arena) else try host_lua.readTarget(arena, api, state, idx);
    host.connector = target.connector;
    host.agent = target.agent;
    api.get_field(state, idx, "multiplex");
    defer pop(api, state, 1);
    const multiplex_type: LuaType = @fromBackingInt(@intCast(api.value_type(state, -1)));
    if (multiplex_type != .nil_type) {
        if (multiplex_type != .table) return error.InvalidMuxSettings;
        const multiplex_idx = absoluteIndex(api, state, -1);
        var tuning: @import("../pty/agent.zig").Host.Multiplex = .{};
        inline for (.{ "read_workers", "batch_jobs" }) |field| {
            api.get_field(state, multiplex_idx, field);
            defer pop(api, state, 1);
            if (@as(LuaType, @fromBackingInt(@intCast(api.value_type(state, -1)))) != .number) return error.InvalidMuxSettings;
            const value = api.to_number(state, -1);
            if (!std.math.isFinite(value) or @floor(value) != value) return error.InvalidMuxSettings;
            @field(tuning, field) = try asInt(u8, value);
        }
        if (tuning.read_workers > 4 or tuning.batch_jobs < 1 or tuning.batch_jobs > 2) return error.InvalidMuxSettings;
        host.multiplex = tuning;
    }
    if (luaStringField(api, state, idx, "path_style")) |style| {
        host.path_style = std.meta.stringToEnum(@import("../pty/agent.zig").PathStyle, style) orelse return error.InvalidPathStyle;
    }
}

pub fn windowsSessionPath(path: []const u8) bool {
    return (path.len >= 3 and std.ascii.isAlphabetic(path[0]) and path[1] == ':' and (path[2] == '\\' or path[2] == '/')) or
        std.mem.startsWith(u8, path, "\\\\");
}

/// readTarget requires a process argv. For native sessions, use its agent
/// validator on a temporary descriptor, then discard the placeholder connector.
pub fn readSessionTarget(api: Api, state: *State, idx: c_int, arena: std.mem.Allocator) !host_lua.Target {
    const top = api.get_top(state);
    defer api.set_top(state, top);
    api.get_field(state, idx, "connector");
    if (api.value_type(state, -1) != @backingInt(LuaType.table)) return error.InvalidSessionHost;
    const connector = absoluteIndex(api, state, -1);
    api.get_field(state, connector, "remote_shell");
    const remote_type = api.value_type(state, -1);
    if (remote_type != @backingInt(LuaType.nil_type) and remote_type != @backingInt(LuaType.boolean)) return error.InvalidSessionHost;
    const remote = api.to_boolean(state, -1) != 0;
    pop(api, state, 1);
    api.get_field(state, connector, "argv");
    if (api.value_type(state, -1) != @backingInt(LuaType.table)) return error.InvalidSessionHost;
    const argv = absoluteIndex(api, state, -1);
    api.push_nil(state);
    if (api.next(state, argv) != 0) return host_lua.readTarget(arena, api, state, idx);
    const build_target = @import("builtin");
    const native_supported = build_target.os.tag == .linux or (build_target.os.tag == .windows and build_target.cpu.arch == .x86_64);
    if (remote or !native_supported) return error.InvalidSessionHost;
    api.create_table(state, 0, 2);
    const descriptor = absoluteIndex(api, state, -1);
    api.get_field(state, idx, "agent");
    api.set_field(state, descriptor, "agent");
    api.create_table(state, 0, 1);
    api.create_table(state, 1, 0);
    api.push_string(state, "native-session");
    api.rawseti(state, -2, 1);
    api.set_field(state, -2, "argv");
    api.set_field(state, descriptor, "connector");
    var target = try host_lua.readTarget(arena, api, state, descriptor);
    target.connector = .{};
    return target;
}

pub fn l_attach_session(state: *State) callconv(.c) c_int {
    const ctx = bridgeContext(state);
    const api = ctx.api;
    if (@as(LuaType, @fromBackingInt(@intCast(api.value_type(state, 1)))) != .table) return 0;
    const opts_idx = absoluteIndex(api, state, 1);
    const session_id = luaStringField(api, state, opts_idx, "session_id") orelse return 0;
    if (session_id.len == 0 or session_id.len > 128 or std.mem.indexOfScalar(u8, session_id, 0) != null) return 0;
    const domain_name = luaStringField(api, state, opts_idx, "domain");
    const name = luaStringField(api, state, opts_idx, "name");
    const approvals = luaStringField(api, state, opts_idx, "resume_approvals_json");
    const callback_ref = luaFunctionFieldRef(api, state, opts_idx, "on_complete");
    if (ctx.app_callbacks) |cbs| {
        if (cbs.attach_session) |attach| {
            const intent_text = luaStringField(api, state, opts_idx, "trace_intent") orelse "open";
            const p = @import("../agent/session_protocol.zig");
            const intent = std.meta.stringToEnum(p.AttachIntent, intent_text) orelse .open;
            if ((approvals == null or (intent == .recover and approvals.?.len <= p.control_limit)) and
                attach(cbs.app, session_id, domain_name, name, callback_ref, intent, approvals))
            {
                api.push_boolean(state, 1);
                return 1;
            }
        }
    }
    if (callback_ref != LUA_NOREF) api.unref(state, LUA_REGISTRYINDEX, callback_ref);
    api.push_boolean(state, 0);
    return 1;
}

pub fn l_activate_session_notice(state: *State) callconv(.c) c_int {
    const ctx = bridgeContext(state);
    const cbs = ctx.app_callbacks orelse return 0;
    const id = luaPaneIdArg(ctx.api, state, 1) orelse return 0;
    if (cbs.activate_session_notice) |callback| callback(cbs.app, id);
    return 0;
}

pub fn l_session_takeover_action(state: *State) callconv(.c) c_int {
    const ctx = bridgeContext(state);
    const cbs = ctx.app_callbacks orelse return 0;
    const id = ctx.api.to_number(state, 1);
    if (!std.math.isFinite(id) or id < 0 or id >= @as(f64, @floatFromInt(std.math.maxInt(usize)))) return 0;
    var len: usize = 0;
    const name = (ctx.api.to_lstring(state, 2, &len) orelse return 0)[0..len];
    const action = std.meta.stringToEnum(@import("../session/takeover.zig").Action, name) orelse return 0;
    if (cbs.session_takeover_action) |callback| callback(cbs.app, @intFromFloat(id), action);
    return 0;
}

pub fn l_get_workspace_session_id(state: *State) callconv(.c) c_int {
    return workspaceSessionString(state, "get_workspace_session_id");
}

pub fn l_get_workspace_session_host(state: *State) callconv(.c) c_int {
    return workspaceSessionString(state, "get_workspace_session_host");
}

pub fn l_get_workspace_session_state(state: *State) callconv(.c) c_int {
    return workspaceSessionString(state, "get_workspace_session_state");
}

pub fn workspaceSessionString(state: *State, comptime field: []const u8) c_int {
    const ctx = bridgeContext(state);
    const api = ctx.api;
    blk: {
        const cbs = ctx.app_callbacks orelse break :blk;
        const get = @field(cbs, field) orelse break :blk;
        const index = if (@as(LuaType, @fromBackingInt(@intCast(api.value_type(state, 1)))) == .number) api.to_number(state, 1) else 0;
        if (!std.math.isFinite(index) or index < 0 or index >= @as(f64, @floatFromInt(std.math.maxInt(usize)))) break :blk;
        var out_buf: [128]u8 = undefined;
        const value = get(cbs.app, @intFromFloat(index), &out_buf);
        if (value.len == 0) break :blk;
        api.push_lstring(state, value.ptr, value.len);
        return 1;
    }
    api.push_nil(state);
    return 1;
}

pub fn l_term_session_request(state: *State) callconv(.c) c_int {
    const ctx = bridgeContext(state);
    const api = ctx.api;
    if (api.value_type(state, 1) == @backingInt(LuaType.table)) {
        const kind = luaStringField(api, state, 1, "kind") orelse "";
        if (std.mem.eql(u8, kind, "resume_candidates")) {
            const queued = queueResumeCandidates(ctx, state);
            api.push_boolean(state, @intFromBool(queued));
            return 1;
        }
    }
    return termRequest(state, &.{ "session_list", "session_kill" });
}

pub fn queueResumeCandidates(ctx: *BridgeContext, state: *State) bool {
    const api = ctx.api;
    if (api.value_type(state, 2) != @backingInt(LuaType.function)) return false;
    const session = luaStringField(api, state, 1, "session") orelse return false;
    if (session.len == 0 or session.len > 128 or std.mem.indexOfScalar(u8, session, 0) != null) return false;
    const domain = luaStringField(api, state, 1, "domain");
    if (domain) |value| if (value.len > 1024) return false;
    const cbs = ctx.app_callbacks orelse return false;
    const callback = cbs.resume_candidates orelse return false;
    api.push_value(state, 2);
    const ref = api.ref(state, LUA_REGISTRYINDEX);
    if (callback(cbs.app, session, domain, ref)) return true;
    api.unref(state, LUA_REGISTRYINDEX, ref);
    return false;
}
