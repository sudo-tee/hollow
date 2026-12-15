const ProcessJob = @import("process_jobs.zig").Job;
const host_runtime = @import("host.zig");
const host_lua = @import("host/lua.zig");
const std = @import("std");
const io = @import("io.zig");
const config = @import("config.zig");
const pane_controls = @import("ui/pane_controls.zig");
const Pane = @import("pane.zig").Pane;
const fastmem = @import("fastmem.zig");
const platform = @import("platform.zig");
const ghostty = @import("term/ghostty.zig");
const bar = @import("ui/bar.zig");

const config_mod = @import("lua_bridge/config.zig");
const expose = @import("lua_bridge/expose.zig");
const payload_mod = @import("lua_bridge/payload.zig");
const process_mod = @import("lua_bridge/process.zig");
const session_mod = @import("lua_bridge/session.zig");
const term_mod = @import("lua_bridge/term.zig");

pub const parseColorField = payload_mod.parseColorField;
pub const parseSegmentArray = payload_mod.parseSegmentArray;

const WslDistroCache = process_mod.WslDistroCache;
const luaValueToJson = payload_mod.luaValueToJson;
const pushJsonValue = payload_mod.pushJsonValue;
const pushOwnedString = payload_mod.pushOwnedString;
const pushFileDropPayload = payload_mod.pushFileDropPayload;
const pushBuiltInPayload = payload_mod.pushBuiltInPayload;
const parseLabelResult = payload_mod.parseLabelResult;
const parsePtyHost = session_mod.parsePtyHost;
const readSessionTarget = session_mod.readSessionTarget;
const windowsSessionPath = session_mod.windowsSessionPath;
const luaStringField = config_mod.luaStringField;
const asInt = config_mod.asInt;
const luaNonNegativeIntegerField = term_mod.luaNonNegativeIntegerField;

var next_runtime_generation: std.atomic.Value(u64) = .init(1);

extern fn luaL_newstate() callconv(.c) ?*State;
extern fn lua_close(*State) callconv(.c) void;
extern fn luaL_openlibs(*State) callconv(.c) void;
extern fn luaL_loadfile(*State, [*:0]const u8) callconv(.c) c_int;
extern fn luaL_loadbuffer(*State, [*]const u8, usize, [*:0]const u8) callconv(.c) c_int;
extern fn lua_pcall(*State, c_int, c_int, c_int) callconv(.c) c_int;
extern fn lua_gettop(*State) callconv(.c) c_int;
pub extern fn lua_checkstack(*State, c_int) callconv(.c) c_int;
extern fn lua_settop(*State, c_int) callconv(.c) void;
extern fn lua_createtable(*State, c_int, c_int) callconv(.c) void;
extern fn lua_setfield(*State, c_int, [*:0]const u8) callconv(.c) void;
extern fn lua_getfield(*State, c_int, [*:0]const u8) callconv(.c) void;
extern fn lua_pushstring(*State, [*:0]const u8) callconv(.c) void;
extern fn lua_pushlstring(*State, [*]const u8, usize) callconv(.c) void;
extern fn lua_pushnumber(*State, f64) callconv(.c) void;
extern fn lua_pushboolean(*State, c_int) callconv(.c) void;
extern fn lua_pushnil(*State) callconv(.c) void;
extern fn lua_pushlightuserdata(*State, ?*anyopaque) callconv(.c) void;
extern fn lua_pushvalue(*State, c_int) callconv(.c) void;
extern fn lua_pushcclosure(*State, *const fn (*State) callconv(.c) c_int, c_int) callconv(.c) void;
extern fn lua_pushinteger(*State, isize) callconv(.c) void;
extern fn lua_rawseti(*State, c_int, c_int) callconv(.c) void;
extern fn lua_settable(*State, c_int) callconv(.c) void;
extern fn lua_gettable(*State, c_int) callconv(.c) void;
extern fn lua_tolstring(*State, c_int, *usize) callconv(.c) ?[*]const u8;
extern fn lua_tonumber(*State, c_int) callconv(.c) f64;
extern fn lua_toboolean(*State, c_int) callconv(.c) c_int;
pub extern fn lua_touserdata(*State, c_int) callconv(.c) ?*anyopaque;
extern fn lua_type(*State, c_int) callconv(.c) c_int;
extern fn lua_next(*State, c_int) callconv(.c) c_int;
extern fn luaL_ref(*State, c_int) callconv(.c) c_int;
extern fn lua_rawgeti(*State, c_int, c_int) callconv(.c) void;
extern fn luaL_unref(*State, c_int, c_int) callconv(.c) void;
pub extern fn luaL_error(*State, [*:0]const u8, ...) callconv(.c) c_int;
pub extern fn lua_error(*State) callconv(.c) c_int;

pub const State = opaque {};

pub const LuaType = enum(c_int) {
    nil_type = 0,
    boolean = 1,
    lightuserdata = 2,
    number = 3,
    string = 4,
    table = 5,
    function = 6,
    userdata = 7,
    thread = 8,
    _,
};

pub const Api = struct {
    new_state: *const fn () callconv(.c) ?*State,
    close: *const fn (*State) callconv(.c) void,
    open_libs: *const fn (*State) callconv(.c) void,
    load_file: *const fn (*State, [*:0]const u8) callconv(.c) c_int,
    load_buffer: *const fn (*State, [*]const u8, usize, [*:0]const u8) callconv(.c) c_int,
    pcall: *const fn (*State, c_int, c_int, c_int) callconv(.c) c_int,
    get_top: *const fn (*State) callconv(.c) c_int,
    set_top: *const fn (*State, c_int) callconv(.c) void,
    create_table: *const fn (*State, c_int, c_int) callconv(.c) void,
    set_field: *const fn (*State, c_int, [*:0]const u8) callconv(.c) void,
    get_field: *const fn (*State, c_int, [*:0]const u8) callconv(.c) void,
    push_string: *const fn (*State, [*:0]const u8) callconv(.c) void,
    push_lstring: *const fn (*State, [*]const u8, usize) callconv(.c) void,
    push_number: *const fn (*State, f64) callconv(.c) void,
    push_boolean: *const fn (*State, c_int) callconv(.c) void,
    push_nil: *const fn (*State) callconv(.c) void,
    push_light_userdata: *const fn (*State, ?*anyopaque) callconv(.c) void,
    push_value: *const fn (*State, c_int) callconv(.c) void,
    push_cclosure: *const fn (*State, *const fn (*State) callconv(.c) c_int, c_int) callconv(.c) void,
    push_integer: *const fn (*State, isize) callconv(.c) void,
    rawseti: *const fn (*State, c_int, c_int) callconv(.c) void,
    set_table: *const fn (*State, c_int) callconv(.c) void,
    get_table: *const fn (*State, c_int) callconv(.c) void,
    to_lstring: *const fn (*State, c_int, *usize) callconv(.c) ?[*]const u8,
    to_number: *const fn (*State, c_int) callconv(.c) f64,
    to_boolean: *const fn (*State, c_int) callconv(.c) c_int,
    to_userdata: *const fn (*State, c_int) callconv(.c) ?*anyopaque,
    value_type: *const fn (*State, c_int) callconv(.c) c_int,
    next: *const fn (*State, c_int) callconv(.c) c_int,
    ref: *const fn (*State, c_int) callconv(.c) c_int,
    rawgeti: *const fn (*State, c_int, c_int) callconv(.c) void,
    unref: *const fn (*State, c_int, c_int) callconv(.c) void,
    raise_error: *const fn (*State, [*:0]const u8, ...) callconv(.c) c_int,
};

pub const LuaModule = struct {
    name: []const u8,
    source: [:0]const u8,
    project_path: ?[]const u8 = null,
};

pub const RuntimeLuaSources = struct {
    root_dir: []u8,

    pub fn deinit(self: *RuntimeLuaSources, allocator: std.mem.Allocator) void {
        allocator.free(self.root_dir);
    }

    fn rootParent(self: RuntimeLuaSources) []const u8 {
        return std.fs.path.dirname(self.root_dir) orelse ".";
    }
};

// Generated from src/lua/hollow and plugins by build.zig.
const embedded_lua_modules = blk: {
    @setEvalBranchQuota(100_000);
    const paths = @import("build_options").lua_modules;
    var modules: []const LuaModule = &.{};
    for (paths) |path| {
        const name = luaModuleName(path);
        const source = @embedFile(path);
        modules = modules ++ [_]LuaModule{.{ .name = name, .source = source }};
        if (std.mem.endsWith(u8, name, ".init")) {
            modules = modules ++ [_]LuaModule{.{ .name = name[0 .. name.len - ".init".len], .source = source }};
        }
    }
    for (@import("build_options").bundled_plugin_modules, 0..) |path, i| {
        modules = modules ++ [_]LuaModule{.{
            .name = luaModuleName(path),
            .source = @import("bundled_plugins").sources[i],
            .project_path = path,
        }};
    }
    break :blk modules;
};

pub fn luaModuleName(comptime path: []const u8) []const u8 {
    return comptime blk: {
        if (std.mem.startsWith(u8, path, "plugins/")) {
            const rest = path["plugins/".len..];
            const slash = std.mem.indexOfScalar(u8, rest, '/') orelse unreachable;
            const id = rest[0..slash];
            if (std.mem.startsWith(u8, rest[slash + 1 ..], "hollow_plugin/")) {
                const file = rest[slash + 1 + "hollow_plugin/".len .. rest.len - ".lua".len];
                break :blk std.fmt.comptimePrint("hollow.bundled.{s}.__autoload.{s}", .{ id, file });
            }
            if (!std.mem.startsWith(u8, rest[slash + 1 ..], "lua/")) unreachable;
            const raw_stem = rest[slash + 1 + "lua/".len .. rest.len - ".lua".len];
            const stem = if (std.mem.endsWith(u8, raw_stem, "/init"))
                raw_stem[0 .. raw_stem.len - "/init".len]
            else if (std.mem.eql(u8, raw_stem, "init"))
                ""
            else
                raw_stem;
            const dotted_stem = dots: {
                const stem_len = stem.len;
                var value: [stem_len]u8 = undefined;
                @memcpy(&value, stem);
                std.mem.replaceScalar(u8, &value, '/', '.');
                break :dots value;
            };
            break :blk std.fmt.comptimePrint("hollow.bundled.{s}.{s}", .{ id, dotted_stem[0..] });
        }
        const stem = path["lua/".len .. path.len - ".lua".len];
        var name: [stem.len]u8 = stem[0..stem.len].*;
        std.mem.replaceScalar(u8, &name, '/', '.');
        break :blk std.fmt.comptimePrint("{s}", .{name});
    };
}

pub fn bundledEntrypointId(comptime path: []const u8) ?[]const u8 {
    return comptime blk: {
        if (!std.mem.startsWith(u8, path, "plugins/")) break :blk null;
        const rest = path["plugins/".len..];
        const slash = std.mem.indexOfScalar(u8, rest, '/') orelse break :blk null;
        const id = rest[0..slash];
        if (std.mem.eql(u8, rest[slash + 1 ..], std.fmt.comptimePrint("lua/{s}/init.lua", .{id}))) break :blk id;
        break :blk null;
    };
}

pub fn isBundledAutoload(comptime id: []const u8, comptime path: []const u8) bool {
    return comptime blk: {
        const prefix = std.fmt.comptimePrint("plugins/{s}/hollow_plugin/", .{id});
        if (!std.mem.startsWith(u8, path, prefix) or !std.mem.endsWith(u8, path, ".lua")) break :blk false;
        break :blk std.mem.indexOfScalar(u8, path[prefix.len..], '/') == null;
    };
}

/// Callbacks from Lua into the App layer.
/// Using function pointers keeps luajit.zig free of App imports.
pub const PaneContentInfo = struct {
    kind: enum { terminal, lua },
    descriptor_json: ?[]const u8 = null,
    resume_metadata: ?@import("agent/session_protocol.zig").ResumeMetadata = null,
    floating: bool = false,
    floating_tree: ?*const @import("mux.zig").SplitNode = null,
    hidden: bool = false,
    minimized: bool = false,
    /// "left"/"right"/"top"/"bottom" while the pane is docked to that edge.
    edge: ?[]const u8 = null,
    /// Window-edge dock slot ("left"/...) and scope ("global"/"workspace").
    dock_edge: ?[]const u8 = null,
    dock_scope: ?[]const u8 = null,
    /// Owning workspace id for workspace-scoped docks.
    dock_workspace_id: usize = 0,
    dock_ratio: f32 = 0,
    x: f32 = 0,
    y: f32 = 0,
    width: f32 = 0,
    height: f32 = 0,
};

pub const AppCallbacks = struct {
    menu_query: ?*const fn (*anyopaque, usize, MenuAction) ?usize = null,
    menu_action: ?*const fn (*anyopaque, usize, MenuAction, ?usize) bool = null,
    app: *anyopaque,
    create_lua_pane: ?*const fn (*anyopaque, c_int, []const u8, f32, bool, []const u8) usize = null,
    get_pane_content: ?*const fn (*anyopaque, usize, bool) ?PaneContentInfo = null,
    invalidate_lua_pane: ?*const fn (*anyopaque, usize) void = null,
    activate_session_notice: ?*const fn (*anyopaque, u64) void = null,
    session_takeover_action: ?*const fn (*anyopaque, usize, @import("session/takeover.zig").Action) void = null,
    title_lua_pane: ?*const fn (*anyopaque, usize, []const u8) void = null,
    job_request: ?*const fn (app: *anyopaque, request: @import("command.zig").Request, callback_ref: c_int) bool = null,
    resume_candidates: ?*const fn (app: *anyopaque, session: []const u8, domain: ?[]const u8, callback_ref: c_int) bool = null,
    refresh_live_config: *const fn (app: *anyopaque) void,
    split_pane: *const fn (app: *anyopaque, direction: []const u8, ratio: f32, domain_name: ?[]const u8, cwd: ?[]const u8, command: ?[]const u8, command_mode: []const u8, close_on_exit: bool, floating: bool, fullscreen: bool, x: f32, y: f32, width: f32, height: f32, has_bounds: bool, callback_ref: c_int, edge: ?[]const u8, dock: ?[]const u8) bool,
    toggle_pane_maximized: *const fn (app: *anyopaque, pane_id: usize, show_background: bool) void,
    restore_pane_layout: ?*const fn (app: *anyopaque, pane_id: usize) void = null,
    set_pane_visible: *const fn (app: *anyopaque, pane_id: usize, visible: bool) void,
    set_pane_minimized: ?*const fn (app: *anyopaque, pane_id: usize, minimized: bool) void = null,
    toggle_pane_minimized: ?*const fn (app: *anyopaque) void = null,
    dock_pane: ?*const fn (app: *anyopaque, pane_id: usize, edge: []const u8, scope: []const u8, ratio: f32) void = null,
    undock_pane: ?*const fn (app: *anyopaque, pane_id: usize) void = null,
    get_dock_pane_count: ?*const fn (app: *anyopaque) usize = null,
    get_dock_pane_id_at: ?*const fn (app: *anyopaque, index: usize) usize = null,
    set_pane_floating: *const fn (app: *anyopaque, pane_id: usize, floating: ?bool) void,
    set_floating_pane_bounds: *const fn (app: *anyopaque, pane_id: usize, x: f32, y: f32, width: f32, height: f32) void,
    set_pane_foreground_process: *const fn (app: *anyopaque, pane_id: usize, process: []const u8) void,
    move_pane: *const fn (app: *anyopaque, pane_id: usize, direction: []const u8, amount: f32) void,
    new_tab: *const fn (app: *anyopaque, cwd: ?[]const u8, domain_name: ?[]const u8, command: ?[]const u8, callback_ref: c_int, insert_at_end: bool) bool,
    close_tab: *const fn (app: *anyopaque) void,
    close_pane: *const fn (app: *anyopaque) void,
    next_tab: *const fn (app: *anyopaque) void,
    prev_tab: *const fn (app: *anyopaque) void,
    new_workspace: *const fn (app: *anyopaque, cwd: ?[]const u8, domain_name: ?[]const u8, command: ?[]const u8, name: ?[]const u8, callback_ref: c_int) bool,
    attach_session: ?*const fn (app: *anyopaque, session_id: []const u8, domain: ?[]const u8, name: ?[]const u8, callback_ref: c_int, intent: @import("agent/session_protocol.zig").AttachIntent, approvals: ?[]const u8) bool = null,
    close_workspace: *const fn (app: *anyopaque, workspace_id: ?usize) void,
    next_workspace: *const fn (app: *anyopaque) void,
    prev_workspace: *const fn (app: *anyopaque) void,
    switch_workspace: *const fn (app: *anyopaque, index: usize) void,
    focus_pane: *const fn (app: *anyopaque, direction: []const u8) void,
    focus_pane_by_id: *const fn (app: *anyopaque, pane_id: usize) bool,
    resize_pane: *const fn (app: *anyopaque, direction: []const u8, delta: f32) void,
    switch_tab: *const fn (app: *anyopaque, index: usize) void,
    set_workspace_name: *const fn (app: *anyopaque, title: []const u8, workspace_id: ?usize) void,
    set_workspace_default_cwd: *const fn (app: *anyopaque, cwd: []const u8) void,
    set_tab_title: *const fn (app: *anyopaque, title: []const u8) void,
    set_tab_title_by_id: *const fn (app: *anyopaque, tab_id: usize, title: []const u8) bool,
    reload_config: *const fn (app: *anyopaque) bool,
    get_tab_count: *const fn (app: *anyopaque) usize,
    get_active_tab_index: *const fn (app: *anyopaque) usize,
    get_current_tab_id: *const fn (app: *anyopaque) usize,
    get_current_pane_id: *const fn (app: *anyopaque) usize,
    get_tab_id_at: *const fn (app: *anyopaque, index: usize) usize,
    get_tab_pane_count: *const fn (app: *anyopaque, tab_id: usize) usize,
    get_tab_pane_id_at: *const fn (app: *anyopaque, tab_id: usize, index: usize) usize,
    get_tab_active_pane_id: *const fn (app: *anyopaque, tab_id: usize) usize,
    get_tab_index_by_id: *const fn (app: *anyopaque, tab_id: usize) usize,
    get_workspace_count: *const fn (app: *anyopaque) usize,
    get_active_workspace_index: *const fn (app: *anyopaque) usize,
    get_workspace_id: *const fn (app: *anyopaque, index: usize) usize,
    get_workspace_name: *const fn (app: *anyopaque, index: usize, out_buf: []u8) []const u8,
    get_workspace_session_id: ?*const fn (app: *anyopaque, index: usize, out_buf: []u8) []const u8 = null,
    get_workspace_session_host: ?*const fn (app: *anyopaque, index: usize, out_buf: []u8) []const u8 = null,
    get_workspace_session_state: ?*const fn (app: *anyopaque, index: usize, out_buf: []u8) []const u8 = null,
    get_workspace_tab_count: *const fn (app: *anyopaque, workspace_index: usize) usize,
    get_workspace_tab_id_at: *const fn (app: *anyopaque, workspace_index: usize, tab_index: usize) usize,
    get_pane_pid: *const fn (app: *anyopaque, pane_id: usize) usize,
    get_pane_title: *const fn (app: *anyopaque, pane_id: usize, out_buf: []u8) []const u8,
    get_pane_cwd: *const fn (app: *anyopaque, pane_id: usize, out_buf: []u8) []const u8,
    get_pane_text: *const fn (app: *anyopaque, pane_id: usize, out_buf: []u8) []const u8,
    get_pane_foreground_process: *const fn (app: *anyopaque, pane_id: usize, out_buf: []u8) []const u8,
    get_pane_program_status: *const fn (app: *anyopaque, pane_id: usize) ?*const @import("term/program_status.zig").State,
    get_pane_domain: *const fn (app: *anyopaque, pane_id: usize, out_buf: []u8) []const u8,
    /// Pane tags live in the app (shared with the command API) so they
    /// survive config reloads, which rebuild the Lua state.
    get_pane_tag_count: *const fn (app: *anyopaque, pane_id: usize) usize,
    get_pane_tag_at: *const fn (app: *anyopaque, pane_id: usize, index: usize) ?[]const u8,
    set_pane_tags: *const fn (app: *anyopaque, pane_id: usize, tags: []const []const u8) bool,
    get_pane_split_direction: *const fn (app: *anyopaque, pane_id: usize) ?[]const u8,
    get_pane_split_ratio: *const fn (app: *anyopaque, pane_id: usize) ?f32,
    get_pane_active_screen: *const fn (app: *anyopaque, pane_id: usize) usize,
    get_pane_rows: *const fn (app: *anyopaque, pane_id: usize) usize,
    get_pane_cols: *const fn (app: *anyopaque, pane_id: usize) usize,
    get_pane_x: *const fn (app: *anyopaque, pane_id: usize) usize,
    get_pane_y: *const fn (app: *anyopaque, pane_id: usize) usize,
    get_pane_width: *const fn (app: *anyopaque, pane_id: usize) usize,
    get_pane_height: *const fn (app: *anyopaque, pane_id: usize) usize,
    pane_is_floating: *const fn (app: *anyopaque, pane_id: usize) bool,
    pane_is_maximized: *const fn (app: *anyopaque, pane_id: usize) bool,
    get_window_width: *const fn (app: *anyopaque) usize,
    window_is_focused: *const fn (app: *anyopaque) bool,
    get_window_height: *const fn (app: *anyopaque) usize,
    now_ms: *const fn (app: *anyopaque) i64,
    pane_is_focused: *const fn (app: *anyopaque, pane_id: usize) bool,
    pane_has_bell: *const fn (app: *anyopaque, pane_id: usize) bool,
    pane_exists: *const fn (app: *anyopaque, pane_id: usize) bool,
    switch_tab_by_id: *const fn (app: *anyopaque, tab_id: usize) bool,
    close_tab_by_id: *const fn (app: *anyopaque, tab_id: usize) bool,
    move_tab_to_workspace: *const fn (app: *anyopaque, tab_id: usize, workspace_index: usize) bool,
    move_pane_to_workspace: *const fn (app: *anyopaque, pane_id: usize, workspace_index: usize) bool,
    move_pane_to_tab: *const fn (app: *anyopaque, pane_id: usize, tab_id: usize, direction: @import("mux/types.zig").SplitDirection, ratio: f32) bool,
    close_pane_by_id: *const fn (app: *anyopaque, pane_id: usize) bool,
    /// Pane 0 is the active pane. Returns null once queued, else the reason.
    respawn_pane: ?*const fn (app: *anyopaque, pane_id: usize) ?[:0]const u8 = null,
    bell_pane: *const fn (app: *anyopaque, pane_id: usize) bool,
    send_text_to_pane: *const fn (app: *anyopaque, pane_id: usize, text: []const u8) bool,
    send_key_to_pane: *const fn (app: *anyopaque, pane_id: usize, key_name: []const u8, mods: u32) bool,
    is_leader_active: *const fn (app: *anyopaque) bool,
    set_leader_state: *const fn (app: *anyopaque, active: bool, expires_at_ms: i64) void,
    set_bar_cache_state: *const fn (app: *anyopaque, surface: []const u8, dirty: bool, expires_at_ms: i64, visible: bool) void,
    request_layout_refresh: *const fn (app: *anyopaque) void,
    request_redraw: ?*const fn (app: *anyopaque) void = null,
    play_activity_sound: ?*const fn (app: *anyopaque, cue: @import("app/audio_cues_windows.zig").Cue, sound_path: ?[]const u8) void = null,
    request_window_minimize: ?*const fn (app: *anyopaque) void = null,
    request_window_toggle_maximize: ?*const fn (app: *anyopaque) void = null,
    window_is_maximized: ?*const fn (app: *anyopaque) bool = null,
    request_window_close: ?*const fn (app: *anyopaque) void = null,
    copy_selection: *const fn (app: *anyopaque) void,
    clipboard_write: ?*const fn (app: *anyopaque, text: []const u8) bool = null,
    clipboard_read: ?*const fn (app: *anyopaque) []const u8 = null,
    clipboard_read_authorize: ?*const fn (app: *anyopaque, pane_id: usize, allow: bool, generation: ?usize) bool = null,
    paste_confirm: ?*const fn (app: *anyopaque, pane_id: usize, generation: usize, allow: bool) bool = null,
    paste_clipboard: *const fn (app: *anyopaque) void,
    scroll_active: *const fn (app: *anyopaque, delta: isize) void,
    scroll_active_page: *const fn (app: *anyopaque, pages: isize) void,
    scroll_active_top: *const fn (app: *anyopaque) void,
    scroll_active_bottom: *const fn (app: *anyopaque) void,
    prompt_jump: *const fn (app: *anyopaque, direction: []const u8) void,
    copy_mode_enter: *const fn (app: *anyopaque) void,
    copy_mode_exit: *const fn (app: *anyopaque) void,
    copy_mode_move: *const fn (app: *anyopaque, direction: []const u8, extend: bool) void,
    copy_mode_begin_selection: *const fn (app: *anyopaque, block: bool) void,
    copy_mode_clear_selection: *const fn (app: *anyopaque) void,
    copy_mode_copy: *const fn (app: *anyopaque) void,
    copy_mode_open_search: *const fn (app: *anyopaque) void,
    copy_mode_search_set_query: *const fn (app: *anyopaque, query: []const u8) void,
    copy_mode_search_next: *const fn (app: *anyopaque) void,
    copy_mode_search_prev: *const fn (app: *anyopaque) void,
    terminal_find: *const fn (app: *anyopaque, pane_id: usize, session: usize, operation: []const u8, query: []const u8) bool,
    quick_select_start: *const fn (app: *anyopaque, action: []const u8) void,
    select_minimized_pane: ?*const fn (app: *anyopaque) void = null,
};

// LUA_REGISTRYINDEX / LUA_GLOBALSINDEX constants (match the LuaJIT 2.1 ABI)
pub const LUA_REGISTRYINDEX: c_int = -10000;
pub const LUA_ENVIRONINDEX: c_int = -10001;
pub const LUA_GLOBALSINDEX: c_int = -10002;
pub const LUA_NOREF: c_int = -1;

pub fn luaFunctionFieldRef(api: Api, state: *State, table_idx: c_int, field: []const u8) c_int {
    const field_name = std.heap.page_allocator.dupeSentinel(u8, field, 0) catch return LUA_NOREF;
    defer std.heap.page_allocator.free(field_name);
    api.get_field(state, table_idx, field_name);
    defer pop(api, state, 1);
    if (@as(LuaType, @fromBackingInt(@intCast(api.value_type(state, -1)))) != .function) return LUA_NOREF;
    api.push_value(state, -1);
    return api.ref(state, LUA_REGISTRYINDEX);
}

pub fn luaUpvalueIndex(i: c_int) c_int {
    return LUA_GLOBALSINDEX - i;
}

pub const BarNode = struct {
    id: []const u8,
    mods: u32 = 0,
    shifted: bool = false,
    bounds: ?@import("ui/semantics.zig").Bounds = null,
    tab_id: ?usize = null,
};

pub const MenuAction = @import("app/menu_action.zig").MenuAction;

pub const BuiltInPayload = union(enum) {
    none,
    terminal_menu: struct { pane_id: usize, x: f32, y: f32 },
    tab_id: usize,
    pane_id: usize,
    pane_exited: struct {
        pane_id: usize,
        status: ?u32,
    },
    workspace_index: usize,
    pane_layout_changed: struct {
        pane_id: usize,
    },
    pane_title_changed: struct {
        pane_id: usize,
        old_title: []const u8,
        new_title: []const u8,
    },
    pane_cwd_changed: struct {
        pane_id: usize,
        old_cwd: []const u8,
        new_cwd: []const u8,
    },
    pane_foreground_process_changed: struct {
        pane_id: usize,
        old_process: []const u8,
        new_process: []const u8,
    },
    resume_record: struct {
        pane_id: usize,
        record: @import("agent/session_protocol.zig").ResumeRecordEvent,
    },
    term_notification: struct {
        pane_id: usize,
        title: []const u8,
        message: []const u8,
        level: []const u8,
        id: ?[]const u8,
        ttl_ms: ?u64,
        close: bool,
    },
    window_size: struct {
        rows: usize,
        cols: usize,
        width: usize,
        height: usize,
    },
    key_unhandled: struct {
        key: []const u8,
        mods: u32,
    },
    files_dropped: struct {
        paths: []const []const u8,
        pane_id: usize,
        x: f32,
        y: f32,
        text: []const u8,
    },
    topbar_node: BarNode,
    bottombar_node: BarNode,
    sidebar_node: BarNode,
    session_takeover: struct {
        workspace_id: usize,
        phase: []const u8,
        reason: ?[]const u8,
    },
    overlay_node: struct {
        id: []const u8,
        index: usize = 0,
    },
    overlay_scroll: struct {
        id: []const u8,
        delta: f32,
        index: usize = 0,
    },
    overlay_scrollbar: struct {
        id: []const u8,
        ratio: f32,
        index: usize = 0,
    },
    copy_mode: struct {
        active: bool,
        query: []const u8 = "",
        match_count: usize = 0,
        match_index: ?usize = null,
        selecting: bool = false,
        block: bool = false,
    },
    terminal_find: struct {
        pane_id: usize,
        session: usize,
        active: bool,
        query: []const u8 = "",
        match_count: usize = 0,
        match_index: ?usize = null,
        complete: bool = true,
    },
    clipboard_read_request: struct { pane_id: usize, generation: usize },
    paste_blocked: struct { pane_id: usize, generation: usize, bytes: usize, lines: usize, reason: []const u8 },
    quick_select: struct {
        active: bool,
        action: []const u8,
    },
    quick_select_action: struct {
        text: []const u8,
        kind: []const u8,
        action: []const u8,
        pattern_index: ?usize = null,
    },
    session_handoff: struct {
        from: []const u8,
        to: []const u8,
        ok: bool,
    },
    session_notice: struct {
        id: u64,
        close: bool = false,
        connecting: bool = false,
        level: []const u8 = "",
        title: []const u8 = "",
        message: []const u8 = "",
    },
    workspace_closed: struct {
        name: ?[]const u8 = null,
        session_id: ?[]const u8 = null,
        session_host: ?[]const u8 = null,
        session_ended: bool = false,
    },
    workspace_resumed: struct {
        workspace_id: usize,
        session_id: []const u8,
        panes: []const @import("agent/session_protocol.zig").PaneInfo,
    },
};

pub const FileDropAction = union(enum) {
    default,
    consume,
    text: []u8,
};

pub const QuickSelectMatch = struct {
    start_col: usize,
    end_col: usize,
    text: []u8,
    pattern_index: usize,
};

pub const QuickSelectActionResult = enum {
    fallback,
    open,
    copy,
    command,
    handled,
    failed,
};

pub const LinkRouteRequest = struct {
    url: []const u8,
    text: []const u8,
    pane_id: usize,
    mods: u32,
    source: []const u8,
    kind: []const u8,
    pattern_index: ?usize = null,
};

pub const LinkRouteResult = union(enum) {
    fallback,
    handled,
    rewrite: []u8,
    failed,
};

pub const SidebarLayoutSide = enum {
    left,
    right,
};

pub const SidebarLayout = struct {
    side: SidebarLayoutSide = .left,
    width_cols: usize = 0,
    reserve: bool = false,
};

pub const BottomBarLayout = struct {
    height_px: u32 = 0,
};

pub const deinitJsonValue = @import("json_util.zig").deinitJsonValue;

pub const HtpQueryResult = struct {
    success: bool,
    value: ?std.json.Value = null,
    error_message: ?[]u8 = null,

    pub fn deinit(self: HtpQueryResult, allocator: std.mem.Allocator) void {
        if (self.value) |value| deinitJsonValue(allocator, value);
        if (self.error_message) |message| allocator.free(message);
    }
};

pub const OperationCallbackPayload = union(enum) {
    none,
    pane_id: usize,
    tab_id: usize,
    workspace_index: usize,
    /// Persistent open failure. `remote` is the owner's error text, if any.
    failure: struct { reason: []const u8, outcome: []const u8, remote: ?[]const u8 = null, session_id: ?[]const u8 = null },
};

pub const HtpDispatchResult = struct {
    success: bool,
    error_message: ?[]u8 = null,

    pub fn deinit(self: HtpDispatchResult, allocator: std.mem.Allocator) void {
        if (self.error_message) |message| allocator.free(message);
    }
};

pub const Runtime = struct {
    generation: u64 = 0,
    allocator: std.mem.Allocator,
    state: *State,
    context: *BridgeContext,
    lua_sources: ?RuntimeLuaSources = null,
    mutex: io.Mutex = .{},

    pub fn init(allocator: std.mem.Allocator, cfg: *config.Config) !Runtime {
        return initWithDiscovery(allocator, cfg, true);
    }

    pub fn initForTests(allocator: std.mem.Allocator, cfg: *config.Config) !Runtime {
        if (!@import("builtin").is_test) @compileError("initForTests is only available in test builds");
        return initWithDiscovery(allocator, cfg, false);
    }

    pub fn initWithDiscovery(allocator: std.mem.Allocator, cfg: *config.Config, discover_platform: bool) !Runtime {
        const api = Api{
            .new_state = luaL_newstate,
            .close = lua_close,
            .open_libs = luaL_openlibs,
            .load_file = luaL_loadfile,
            .load_buffer = luaL_loadbuffer,
            .pcall = lua_pcall,
            .get_top = lua_gettop,
            .set_top = lua_settop,
            .create_table = lua_createtable,
            .set_field = lua_setfield,
            .get_field = lua_getfield,
            .push_string = lua_pushstring,
            .push_lstring = lua_pushlstring,
            .push_number = lua_pushnumber,
            .push_boolean = lua_pushboolean,
            .push_nil = lua_pushnil,
            .push_light_userdata = lua_pushlightuserdata,
            .push_value = lua_pushvalue,
            .push_cclosure = lua_pushcclosure,
            .push_integer = lua_pushinteger,
            .rawseti = lua_rawseti,
            .set_table = lua_settable,
            .get_table = lua_gettable,
            .to_lstring = lua_tolstring,
            .to_number = lua_tonumber,
            .to_boolean = lua_toboolean,
            .to_userdata = lua_touserdata,
            .value_type = lua_type,
            .next = lua_next,
            .ref = luaL_ref,
            .rawgeti = lua_rawgeti,
            .unref = luaL_unref,
            .raise_error = luaL_error,
        };

        const state = api.new_state() orelse return error.LuaStateInitFailed;
        errdefer api.close(state);
        api.open_libs(state);

        const ctx = try allocator.create(BridgeContext);
        errdefer allocator.destroy(ctx);
        ctx.* = .{
            .api = api,
            .cfg = cfg,
            .state = state,
            .allocator = allocator,
            .deferred_callback_refs = .empty,
            .timed_callback_refs = .empty,
        };
        const lua_sources = discoverLuaSources(allocator);
        errdefer if (lua_sources) |sources| {
            var owned = sources;
            owned.deinit(allocator);
        };
        ctx.lua_sources = lua_sources;
        var runtime = Runtime{
            .generation = next_runtime_generation.fetchAdd(1, .monotonic),
            .allocator = allocator,
            .state = state,
            .context = ctx,
            .lua_sources = lua_sources,
        };

        if (discover_platform) process_mod.wsl_distro_cache.ensureStarted();

        try runtime.exposeHollowTable();
        try runtime.preloadLuaModules();
        return runtime;
    }

    pub const MenuSurfaces = struct { root: f64, child: ?f64 };

    /// Lock-free view of the open context menu, synced by `menu_surfaces`.
    pub fn menuSurfaces(self: *const Runtime) ?MenuSurfaces {
        const root = self.context.menu_surfaces[0].load(.acquire);
        if (root == no_menu_surface) return null;
        const child = self.context.menu_surfaces[1].load(.acquire);
        return .{ .root = @bitCast(root), .child = if (child == no_menu_surface) null else @bitCast(child) };
    }

    pub fn deinit(self: *Runtime) void {
        // Close/join every transport before Lua callbacks and state disappear.
        if (self.context.host_manager) |*manager| manager.deinit();
        for (self.context.process_jobs) |job| if (job) |value| value.destroy();
        if (self.lua_sources) |*sources| sources.deinit(self.allocator);
        if (self.context.pending_workspace_name) |name| self.allocator.free(name);
        if (self.context.on_key_ref != LUA_NOREF) self.context.api.unref(self.state, LUA_REGISTRYINDEX, self.context.on_key_ref);
        if (self.context.on_file_drop_ref != LUA_NOREF) self.context.api.unref(self.state, LUA_REGISTRYINDEX, self.context.on_file_drop_ref);
        if (self.context.top_bar_ref != LUA_NOREF) self.context.api.unref(self.state, LUA_REGISTRYINDEX, self.context.top_bar_ref);
        if (self.context.workspace_title_ref != LUA_NOREF) self.context.api.unref(self.state, LUA_REGISTRYINDEX, self.context.workspace_title_ref);
        if (self.context.status_ref != LUA_NOREF) self.context.api.unref(self.state, LUA_REGISTRYINDEX, self.context.status_ref);
        if (self.context.gui_ready_ref != LUA_NOREF) self.context.api.unref(self.state, LUA_REGISTRYINDEX, self.context.gui_ready_ref);
        if (self.context.quick_select_match_ref != LUA_NOREF) self.context.api.unref(self.state, LUA_REGISTRYINDEX, self.context.quick_select_match_ref);
        if (self.context.quick_select_action_ref != LUA_NOREF) self.context.api.unref(self.state, LUA_REGISTRYINDEX, self.context.quick_select_action_ref);
        if (self.context.link_route_ref != LUA_NOREF) self.context.api.unref(self.state, LUA_REGISTRYINDEX, self.context.link_route_ref);
        if (self.context.pane_controls_ref != LUA_NOREF) self.context.api.unref(self.state, LUA_REGISTRYINDEX, self.context.pane_controls_ref);
        for (self.context.deferred_callback_refs.items) |callback_ref| {
            if (callback_ref != LUA_NOREF) self.context.api.unref(self.state, LUA_REGISTRYINDEX, callback_ref);
        }
        for (self.context.timed_callback_refs.items) |tc_entry| {
            if (tc_entry.ref != LUA_NOREF) self.context.api.unref(self.state, LUA_REGISTRYINDEX, tc_entry.ref);
        }
        self.context.deferred_callback_refs.deinit(self.allocator);
        self.context.timed_callback_refs.deinit(self.allocator);
        self.context.api.close(self.state);
        self.allocator.destroy(self.context);
    }

    pub fn runString(self: *Runtime, code: []const u8) !void {
        if (self.context.api.load_buffer(self.state, code.ptr, code.len, "core.lua") != 0) {
            logLuaError(self.context.api, self.state, "load_string");
            return error.LuaLoadFailed;
        }
        if (self.context.api.pcall(self.state, 0, 0, 0) != 0) {
            logLuaError(self.context.api, self.state, "pcall");
            return error.LuaRuntimeFailed;
        }
    }

    pub fn runEmbeddedLuaFile(self: *Runtime, relative_path: []const u8, fallback_source: []const u8, chunk_name: []const u8) !void {
        if (try self.runDiskLuaFile(relative_path)) return;
        try self.runStringNamed(fallback_source, chunk_name);
    }

    pub fn runEmbeddedProjectFile(self: *Runtime, relative_path: []const u8, fallback_source: []const u8, chunk_name: []const u8) !void {
        if (try self.runDiskProjectFile(relative_path)) return;
        try self.runStringNamed(fallback_source, chunk_name);
    }

    fn runStringNamed(self: *Runtime, code: []const u8, chunk_name: []const u8) !void {
        const zchunk_name = try self.allocator.dupeSentinel(u8, chunk_name, 0);
        defer self.allocator.free(zchunk_name);

        if (self.context.api.load_buffer(self.state, code.ptr, code.len, zchunk_name) != 0) {
            logLuaError(self.context.api, self.state, "load_string");
            return error.LuaLoadFailed;
        }
        if (self.context.api.pcall(self.state, 0, 0, 0) != 0) {
            logLuaError(self.context.api, self.state, "pcall");
            return error.LuaRuntimeFailed;
        }
    }

    fn runDiskLuaFile(self: *Runtime, relative_path: []const u8) !bool {
        return self.runDiskRelativeFile(relative_path, .lua_root);
    }

    fn runDiskProjectFile(self: *Runtime, relative_path: []const u8) !bool {
        return self.runDiskRelativeFile(relative_path, .project_root);
    }

    fn runDiskRelativeFile(self: *Runtime, relative_path: []const u8, base: enum { lua_root, project_root }) !bool {
        const api = self.context.api;
        const sources = self.lua_sources orelse return false;
        const root = switch (base) {
            .lua_root => sources.root_dir,
            .project_root => sources.rootParent(),
        };
        const disk_path = std.fs.path.join(self.allocator, &.{ root, relative_path }) catch return false;
        defer self.allocator.free(disk_path);

        std.Io.Dir.accessAbsolute(io.get(), disk_path, .{}) catch return false;
        try loadLuaChunkFromDisk(api, self.state, disk_path);
        if (api.pcall(self.state, 0, 0, 0) != 0) {
            logLuaError(api, self.state, "pcall");
            return error.LuaRuntimeFailed;
        }
        return true;
    }

    /// Compile without executing. The caller owns any returned diagnostic.
    pub fn checkFile(self: *Runtime, allocator: std.mem.Allocator, path: []const u8) !?[]u8 {
        const zpath = try allocator.dupeSentinel(u8, path, 0);
        defer allocator.free(zpath);
        self.mutex.lock();
        defer self.mutex.unlock();
        const api = self.context.api;
        const top = api.get_top(self.state);
        defer api.set_top(self.state, top);
        if (api.load_file(self.state, zpath) == 0) return null;
        const message = luaErrorToOwnedString(allocator, api, self.state) orelse return error.OutOfMemory;
        return message;
    }

    pub fn runFile(self: *Runtime, path: []const u8) !void {
        const zpath = try self.allocator.dupeSentinel(u8, path, 0);
        defer self.allocator.free(zpath);

        if (self.context.api.load_file(self.state, zpath) != 0) {
            logLuaError(self.context.api, self.state, "load_file");
            return error.LuaLoadFailed;
        }

        if (self.context.api.pcall(self.state, 0, 0, 0) != 0) {
            logLuaError(self.context.api, self.state, "pcall");
            return error.LuaRuntimeFailed;
        }
    }

    /// Register app-level action callbacks so Lua can call split_pane etc.
    pub fn registerAppCallbacks(self: *Runtime, callbacks: AppCallbacks) void {
        self.mutex.lock();
        defer self.mutex.unlock();
        self.context.app_callbacks = callbacks;
        if (self.context.pending_workspace_name) |name| {
            callbacks.set_workspace_name(callbacks.app, name, null);
            self.allocator.free(name);
            self.context.pending_workspace_name = null;
        }
    }

    /// A runtime created by config reload starts after the window is up;
    /// gui:ready fires once per process and will not reach it.
    pub fn markGuiReady(self: *Runtime) void {
        self.mutex.lock();
        defer self.mutex.unlock();
        self.context.gui_ready_fired = true;
    }

    pub fn fireGuiReady(self: *Runtime) void {
        self.mutex.lock();
        defer self.mutex.unlock();
        const ctx = self.context;
        if (ctx.gui_ready_fired) return;
        ctx.gui_ready_fired = true;

        const ref = ctx.gui_ready_ref;
        if (ref == LUA_NOREF) return;

        const api = ctx.api;
        api.rawgeti(self.state, LUA_REGISTRYINDEX, ref);
        if (@as(LuaType, @fromBackingInt(@intCast(api.value_type(self.state, -1)))) != .function) {
            pop(api, self.state, 1);
            return;
        }

        if (api.pcall(self.state, 0, 0, 0) != 0) {
            logLuaError(api, self.state, "on_gui_ready");
        }
    }

    /// Invoke a user-facing tab action with an explicit target. Raw API operations
    /// do not use this path. Returns false only when no Lua action exists.
    pub fn invokeTabAction(self: *Runtime, name: [:0]const u8, tab_id: usize) bool {
        self.mutex.lock();
        defer self.mutex.unlock();
        const api = self.context.api;
        const top = api.get_top(self.state);
        defer api.set_top(self.state, top);
        api.get_field(self.state, LUA_GLOBALSINDEX, "hollow");
        if (@as(LuaType, @fromBackingInt(@intCast(api.value_type(self.state, -1)))) != .table) return false;
        api.get_field(self.state, -1, "action");
        if (@as(LuaType, @fromBackingInt(@intCast(api.value_type(self.state, -1)))) != .table) return false;
        api.get_field(self.state, -1, name);
        if (@as(LuaType, @fromBackingInt(@intCast(api.value_type(self.state, -1)))) != .function) return false;
        api.create_table(self.state, 0, 1);
        api.push_number(self.state, @floatFromInt(tab_id));
        api.set_field(self.state, -2, "tab_id");
        if (api.pcall(self.state, 1, 0, 0) != 0) {
            logLuaError(api, self.state, "tab action");
        }
        return true;
    }

    /// Report a native UI error without interpolating its text into Lua code.
    pub fn notifyError(self: *Runtime, message: []const u8) void {
        self.mutex.lock();
        defer self.mutex.unlock();
        const api = self.context.api;
        const top = api.get_top(self.state);
        defer api.set_top(self.state, top);
        api.get_field(self.state, LUA_GLOBALSINDEX, "hollow");
        for ([_][:0]const u8{ "ui", "notify", "error" }) |field| {
            if (api.value_type(self.state, -1) != @backingInt(LuaType.table)) return;
            api.get_field(self.state, -1, field);
        }
        if (api.value_type(self.state, -1) != @backingInt(LuaType.function)) return;
        api.push_lstring(self.state, message.ptr, message.len);
        if (api.pcall(self.state, 1, 0, 0) != 0) logLuaError(api, self.state, "native notification");
    }

    /// Transform a local launch spec. Commit only after reading all fields.
    /// Caller supplies an arena whose lifetime includes PTY creation.
    pub fn filterSpawn(self: *Runtime, allocator: std.mem.Allocator, spec: *@import("pty/spawn_spec.zig").SpawnSpec) !void {
        self.mutex.lock();
        defer self.mutex.unlock();
        const api = self.context.api;
        const top = api.get_top(self.state);
        defer api.set_top(self.state, top);
        api.get_field(self.state, LUA_GLOBALSINDEX, "hollow");
        if (@as(LuaType, @fromBackingInt(@intCast(api.value_type(self.state, -1)))) != .table) return;
        api.get_field(self.state, -1, "_filter_spawn");
        if (@as(LuaType, @fromBackingInt(@intCast(api.value_type(self.state, -1)))) != .function) return;
        api.create_table(self.state, 0, 4);
        try pushOwnedString(allocator, api, self.state, spec.shell);
        api.set_field(self.state, -2, "shell");
        if (spec.domain) |domain| {
            try pushOwnedString(allocator, api, self.state, domain);
            api.set_field(self.state, -2, "domain");
        }
        if (spec.cwd) |cwd| {
            try pushOwnedString(allocator, api, self.state, cwd);
            api.set_field(self.state, -2, "cwd");
        }
        api.create_table(self.state, 0, 16);
        var entries = std.mem.splitScalar(u8, spec.env_block, 0);
        while (entries.next()) |entry| {
            const equal = std.mem.indexOfScalar(u8, entry, '=') orelse continue;
            const key = try allocator.dupeSentinel(u8, entry[0..equal], 0);
            try pushOwnedString(allocator, api, self.state, entry[equal + 1 ..]);
            api.set_field(self.state, -2, key);
        }
        api.set_field(self.state, -2, "env");
        if (api.pcall(self.state, 1, 1, 0) != 0) {
            logLuaError(api, self.state, "spawn filter");
            return;
        }
        if (@as(LuaType, @fromBackingInt(@intCast(api.value_type(self.state, -1)))) != .table) return error.InvalidSpawnSpec;
        api.get_field(self.state, -1, "cwd");
        var cwd: ?[]const u8 = null;
        if (@as(LuaType, @fromBackingInt(@intCast(api.value_type(self.state, -1)))) != .nil_type) {
            if (@as(LuaType, @fromBackingInt(@intCast(api.value_type(self.state, -1)))) != .string) return error.InvalidSpawnSpec;
            var len: usize = 0;
            const ptr = api.to_lstring(self.state, -1, &len) orelse return error.InvalidSpawnSpec;
            if (len == 0 or std.mem.indexOfScalar(u8, ptr[0..len], 0) != null) return error.InvalidSpawnSpec;
            cwd = try allocator.dupe(u8, ptr[0..len]);
        }
        pop(api, self.state, 1);
        api.get_field(self.state, -1, "env");
        if (@as(LuaType, @fromBackingInt(@intCast(api.value_type(self.state, -1)))) != .table) return error.InvalidSpawnSpec;
        var block: std.ArrayList(u8) = .empty;
        api.push_nil(self.state);
        while (api.next(self.state, -2) != 0) {
            if (@as(LuaType, @fromBackingInt(@intCast(api.value_type(self.state, -2)))) != .string or
                @as(LuaType, @fromBackingInt(@intCast(api.value_type(self.state, -1)))) != .string) return error.InvalidSpawnSpec;
            var key_len: usize = 0;
            const key = api.to_lstring(self.state, -2, &key_len) orelse return error.InvalidSpawnSpec;
            var value_len: usize = 0;
            const value = api.to_lstring(self.state, -1, &value_len) orelse return error.InvalidSpawnSpec;
            if (key_len == 0 or std.mem.indexOfAny(u8, key[0..key_len], "=\x00") != null or
                std.mem.indexOfScalar(u8, value[0..value_len], 0) != null) return error.InvalidSpawnSpec;
            try block.appendSlice(allocator, key[0..key_len]);
            try block.append(allocator, '=');
            try block.appendSlice(allocator, value[0..value_len]);
            try block.append(allocator, 0);
            pop(api, self.state, 1);
        }
        if (block.items.len == 0) try block.append(allocator, 0);
        try block.append(allocator, 0);
        spec.cwd = cwd;
        spec.env_block = block.items;
    }

    /// Asks `hollow._pty_host(domain, shell)` whether the pane runs on an
    /// agent host. The descriptor is copied into `arena`.
    pub fn ptyHost(self: *Runtime, arena: std.mem.Allocator, domain: ?[]const u8, shell: []const u8) ?@import("pty/agent.zig").Host {
        self.mutex.lock();
        defer self.mutex.unlock();
        const api = self.context.api;
        const top = api.get_top(self.state);
        defer api.set_top(self.state, top);
        api.get_field(self.state, LUA_GLOBALSINDEX, "hollow");
        if (@as(LuaType, @fromBackingInt(@intCast(api.value_type(self.state, -1)))) != .table) return null;
        api.get_field(self.state, -1, "_pty_host");
        if (@as(LuaType, @fromBackingInt(@intCast(api.value_type(self.state, -1)))) != .function) return null;
        if (domain) |name| api.push_lstring(self.state, name.ptr, name.len) else api.push_nil(self.state);
        api.push_lstring(self.state, shell.ptr, shell.len);
        if (api.pcall(self.state, 2, 1, 0) != 0) {
            logLuaError(api, self.state, "pty host");
            return null;
        }
        if (@as(LuaType, @fromBackingInt(@intCast(api.value_type(self.state, -1)))) != .table) return null;
        const idx = absoluteIndex(api, self.state, -1);
        const mode = luaStringField(api, self.state, idx, "mode") orelse return null;
        var host: @import("pty/agent.zig").Host = .{};
        if (std.mem.eql(u8, mode, "implicit")) {
            host.fallback = true;
        } else if (!std.mem.eql(u8, mode, "explicit")) return null;
        parsePtyHost(api, self.state, idx, arena, &host, false) catch |err| {
            std.log.warn("invalid pty host descriptor: {s}", .{@errorName(err)});
            host = .{ .fallback = host.fallback, .error_message = "invalid PTY host descriptor" };
        };
        return host;
    }

    /// Runs once at startup so Lua can restore remembered sessions.
    /// `persistent_domain` is the default domain when startup would create a
    /// persistent session; true means Lua took over that creation.
    pub fn sessionStartup(self: *Runtime, persistent_domain: ?[]const u8) bool {
        self.mutex.lock();
        defer self.mutex.unlock();
        const api = self.context.api;
        const top = api.get_top(self.state);
        defer api.set_top(self.state, top);
        api.get_field(self.state, LUA_GLOBALSINDEX, "hollow");
        if (api.value_type(self.state, -1) != @backingInt(LuaType.table)) return false;
        api.get_field(self.state, -1, "_session_startup");
        if (api.value_type(self.state, -1) != @backingInt(LuaType.function)) return false;
        if (persistent_domain) |name| api.push_lstring(self.state, name.ptr, name.len) else api.push_nil(self.state);
        if (api.pcall(self.state, 1, 1, 0) != 0) {
            logLuaError(api, self.state, "session startup");
            return false;
        }
        return api.value_type(self.state, -1) == @backingInt(LuaType.boolean) and api.to_boolean(self.state, -1) != 0;
    }

    /// Strict, synchronous session host resolution. No deployment or network I/O.
    pub fn sessionHost(self: *Runtime, arena: std.mem.Allocator, domain: ?[]const u8, shell: []const u8) !@import("pty/agent.zig").Host {
        if (std.mem.indexOfScalar(u8, shell, 0) != null) return error.InvalidSessionHost;
        self.mutex.lock();
        defer self.mutex.unlock();
        const api = self.context.api;
        const top = api.get_top(self.state);
        defer api.set_top(self.state, top);
        api.get_field(self.state, LUA_GLOBALSINDEX, "hollow");
        if (api.value_type(self.state, -1) != @backingInt(LuaType.table)) return error.InvalidSessionHost;
        api.get_field(self.state, -1, "_session_host");
        if (api.value_type(self.state, -1) != @backingInt(LuaType.function)) return error.InvalidSessionHost;
        if (domain) |name| api.push_lstring(self.state, name.ptr, name.len) else api.push_nil(self.state);
        api.push_lstring(self.state, shell.ptr, shell.len);
        if (api.pcall(self.state, 2, 1, 0) != 0) return error.InvalidSessionHost;
        if (api.value_type(self.state, -1) != @backingInt(LuaType.table)) return error.InvalidSessionHost;
        const idx = absoluteIndex(api, self.state, -1);
        const mode = luaStringField(api, self.state, idx, "mode") orelse return error.InvalidSessionHost;
        if (!std.mem.eql(u8, mode, "explicit")) return error.InvalidSessionHost;
        api.get_field(self.state, idx, "error");
        if (api.value_type(self.state, -1) != @backingInt(LuaType.nil_type)) return error.InvalidSessionHost;
        pop(api, self.state, 1);
        api.get_field(self.state, idx, "path_style");
        if (api.value_type(self.state, -1) != @backingInt(LuaType.string)) return error.InvalidSessionHost;
        pop(api, self.state, 1);
        var host: @import("pty/agent.zig").Host = .{};
        parsePtyHost(api, self.state, idx, arena, &host, true) catch |err| switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            else => return error.InvalidSessionHost,
        };
        api.get_field(self.state, idx, "wsl");
        const wsl_type = api.value_type(self.state, -1);
        if (wsl_type != @backingInt(LuaType.nil_type)) {
            if (wsl_type != @backingInt(LuaType.table)) return error.InvalidSessionHost;
            const wsl_idx = absoluteIndex(api, self.state, -1);
            const distro = luaStringField(api, self.state, wsl_idx, "distro") orelse return error.InvalidSessionHost;
            const launcher = luaStringField(api, self.state, wsl_idx, "launcher") orelse return error.InvalidSessionHost;
            api.get_field(self.state, wsl_idx, "user");
            const user_type = api.value_type(self.state, -1);
            if (user_type != @backingInt(LuaType.nil_type) and user_type != @backingInt(LuaType.string)) return error.InvalidSessionHost;
            pop(api, self.state, 1);
            const value: @import("agent/session_protocol.zig").WslHold = .{
                .distro = distro,
                .launcher = launcher,
                .user = luaStringField(api, self.state, wsl_idx, "user"),
                .agent = "/pending-deploy",
            };
            value.validate(false) catch return error.InvalidSessionHost;
            if (!value.matchesConnector(host.connector.argv, host.connector.remote_shell)) return error.InvalidSessionHost;
            host.wsl = try value.dupe(arena);
        }
        pop(api, self.state, 1);
        const native_windows = @import("builtin").os.tag == .windows and host.connector.argv.len == 0;
        if (native_windows and @import("pty/spawn_spec.zig").isWsl(shell)) return error.InvalidSessionHost;
        if (host.agent.path) |path| {
            const absolute = if (native_windows) windowsSessionPath(path) else path.len > 0 and path[0] == '/';
            if (!absolute or std.mem.indexOfScalar(u8, path, 0) != null) return error.InvalidSessionHost;
        }
        if (host.agent.dir) |dir| {
            if (!std.fs.path.isAbsolute(dir) or std.mem.indexOfScalar(u8, dir, 0) != null) return error.InvalidSessionHost;
        }
        for (host.agent.artifacts.values) |item| if (item) |artifact| {
            if (!std.fs.path.isAbsolute(artifact.path) or std.mem.indexOfScalar(u8, artifact.path, 0) != null) return error.InvalidSessionHost;
            if (artifact.sha256.len != 64) return error.InvalidSessionHost;
            for (artifact.sha256) |ch| if (!std.ascii.isHex(ch)) return error.InvalidSessionHost;
        };
        return host;
    }

    /// Fire the Lua on_key handler (if registered).
    /// `text` is the layout text the key typed ("" for none); null when unknown.
    /// Returns true if the key was consumed by Lua (handler returned true).
    pub fn fireOnKey(self: *Runtime, key: []const u8, mods: u32, text: ?[]const u8) bool {
        self.mutex.lock();
        defer self.mutex.unlock();
        const ctx = self.context;
        const api = ctx.api;
        const ref = ctx.on_key_ref;
        if (ref == LUA_NOREF) return false;

        // Push the handler function from the registry.
        api.rawgeti(self.state, LUA_REGISTRYINDEX, ref);
        const fn_type: LuaType = @fromBackingInt(@intCast(api.value_type(self.state, -1)));
        if (fn_type == .function) {
            const zkey = std.heap.page_allocator.dupeSentinel(u8, key, 0) catch {
                pop(api, self.state, 1);
                return false;
            };
            defer std.heap.page_allocator.free(zkey);
            api.push_string(self.state, zkey);
            api.push_number(self.state, @floatFromInt(mods));
            if (text) |bytes| api.push_lstring(self.state, bytes.ptr, bytes.len) else api.push_nil(self.state);
            const rc = api.pcall(self.state, 3, 1, 0);
            if (rc != 0) {
                var err_len: usize = 0;
                const err_ptr = api.to_lstring(self.state, -1, &err_len);
                const err_str = if (err_ptr) |ptr| ptr[0..err_len] else "unknown";
                std.log.err("fireOnKey: pcall failed rc={d} err={s}", .{ rc, err_str });
                pop(api, self.state, 1);
                return false;
            }
            const consumed = api.to_boolean(self.state, -1) != 0;
            pop(api, self.state, 1);
            return consumed;
        }
        pop(api, self.state, 1);
        return false;
    }

    /// Fire the Lua file-drop handler. A nil/true return uses default handling,
    /// false consumes the drop, and a string replaces the default paste text.
    pub fn fireOnFileDrop(self: *Runtime, paths: []const []const u8, pane_id: usize, x: f32, y: f32, text: []const u8) FileDropAction {
        self.mutex.lock();
        defer self.mutex.unlock();
        const api = self.context.api;
        const ref = self.context.on_file_drop_ref;
        if (ref == LUA_NOREF) return .default;

        api.rawgeti(self.state, LUA_REGISTRYINDEX, ref);
        if (@as(LuaType, @fromBackingInt(@intCast(api.value_type(self.state, -1)))) != .function) {
            pop(api, self.state, 1);
            return .default;
        }

        const payload_top = api.get_top(self.state);
        pushFileDropPayload(self.allocator, api, self.state, paths, pane_id, x, y, text) catch {
            api.set_top(self.state, payload_top - 1);
            return .default;
        };
        if (api.pcall(self.state, 1, 1, 0) != 0) {
            var err_len: usize = 0;
            const err_ptr = api.to_lstring(self.state, -1, &err_len);
            const err_str = if (err_ptr) |ptr| ptr[0..err_len] else "unknown";
            std.log.err("fireOnFileDrop: pcall failed err={s}", .{err_str});
            pop(api, self.state, 1);
            return .default;
        }

        const result_type: LuaType = @fromBackingInt(@intCast(api.value_type(self.state, -1)));
        switch (result_type) {
            .nil_type => {
                pop(api, self.state, 1);
                return .default;
            },
            .boolean => {
                const consume = api.to_boolean(self.state, -1) == 0;
                pop(api, self.state, 1);
                return if (consume) .consume else .default;
            },
            .string => {
                var len: usize = 0;
                const ptr = api.to_lstring(self.state, -1, &len) orelse {
                    pop(api, self.state, 1);
                    return .default;
                };
                const replacement = self.allocator.dupe(u8, ptr[0..len]) catch {
                    pop(api, self.state, 1);
                    return .default;
                };
                pop(api, self.state, 1);
                return .{ .text = replacement };
            },
            else => {
                std.log.warn("fireOnFileDrop: handler must return nil, boolean, or string", .{});
                pop(api, self.state, 1);
                return .default;
            },
        }
    }

    pub fn isLeaderActive(self: *Runtime) bool {
        self.mutex.lock();
        defer self.mutex.unlock();
        const ctx = self.context;
        const api = ctx.api;

        api.get_field(self.state, LUA_GLOBALSINDEX, "hollow");
        if (@as(LuaType, @fromBackingInt(@intCast(api.value_type(self.state, -1)))) != .table) {
            pop(api, self.state, 1);
            return false;
        }

        api.get_field(self.state, -1, "keymap");
        if (@as(LuaType, @fromBackingInt(@intCast(api.value_type(self.state, -1)))) != .table) {
            pop(api, self.state, 2);
            return false;
        }

        api.get_field(self.state, -1, "is_leader_active");
        if (@as(LuaType, @fromBackingInt(@intCast(api.value_type(self.state, -1)))) != .function) {
            pop(api, self.state, 3);
            return false;
        }

        if (api.pcall(self.state, 0, 1, 0) != 0) {
            logLuaError(api, self.state, "keymap.is_leader_active");
            pop(api, self.state, 2);
            return false;
        }

        const active = api.to_boolean(self.state, -1) != 0;
        pop(api, self.state, 3);
        return active;
    }

    pub fn dismissOverlayBackdrop(self: *Runtime, surface_id: f64) void {
        self.mutex.lock();
        defer self.mutex.unlock();
        const api = self.context.api;
        const top = api.get_top(self.state);
        defer api.set_top(self.state, top);
        api.get_field(self.state, LUA_GLOBALSINDEX, "hollow");
        if (api.value_type(self.state, -1) != @backingInt(LuaType.table)) return;
        api.get_field(self.state, -1, "ui");
        if (api.value_type(self.state, -1) != @backingInt(LuaType.table)) return;
        api.get_field(self.state, -1, "_dismiss_overlay_backdrop");
        if (api.value_type(self.state, -1) != @backingInt(LuaType.function)) return;
        api.push_number(self.state, surface_id);
        if (api.pcall(self.state, 1, 0, 0) != 0) logLuaError(api, self.state, "ui._dismiss_overlay_backdrop");
    }

    pub fn emitBuiltInEvent(self: *Runtime, name: []const u8, payload: BuiltInPayload) void {
        _ = self.emitBuiltInEventChecked(name, payload);
    }

    /// Whether the Lua dispatcher ran; handler errors are logged by Lua.
    pub fn emitBuiltInEventChecked(self: *Runtime, name: []const u8, payload: BuiltInPayload) bool {
        self.mutex.lock();
        defer self.mutex.unlock();

        const api = self.context.api;
        api.get_field(self.state, LUA_GLOBALSINDEX, "hollow");
        if (@as(LuaType, @fromBackingInt(@intCast(api.value_type(self.state, -1)))) != .table) {
            pop(api, self.state, 1);
            return false;
        }

        api.get_field(self.state, -1, "_emit_builtin_event");
        if (@as(LuaType, @fromBackingInt(@intCast(api.value_type(self.state, -1)))) != .function) {
            pop(api, self.state, 2);
            return false;
        }

        pushOwnedString(self.allocator, api, self.state, name) catch {
            pop(api, self.state, 3);
            return false;
        };
        pushBuiltInPayload(self.allocator, api, self.state, payload) catch {
            pop(api, self.state, 4);
            return false;
        };

        if (api.pcall(self.state, 2, 0, 0) != 0) {
            logLuaError(api, self.state, "emit_builtin_event");
            pop(api, self.state, 1);
            return false;
        }

        pop(api, self.state, 1);
        return true;
    }

    pub fn invokeOperationCallback(self: *Runtime, callback_ref: c_int, success: bool, payload: OperationCallbackPayload) void {
        if (callback_ref == LUA_NOREF) return;

        self.mutex.lock();
        defer self.mutex.unlock();

        const api = self.context.api;
        defer api.unref(self.state, LUA_REGISTRYINDEX, callback_ref);

        api.rawgeti(self.state, LUA_REGISTRYINDEX, callback_ref);
        if (@as(LuaType, @fromBackingInt(@intCast(api.value_type(self.state, -1)))) != .function) {
            pop(api, self.state, 1);
            return;
        }

        api.create_table(self.state, 0, 2);
        api.push_boolean(self.state, if (success) 1 else 0);
        api.set_field(self.state, -2, "success");
        switch (payload) {
            .none => {},
            .pane_id => |pane_id| {
                api.push_number(self.state, @floatFromInt(pane_id));
                api.set_field(self.state, -2, "pane_id");
            },
            .tab_id => |tab_id| {
                api.push_number(self.state, @floatFromInt(tab_id));
                api.set_field(self.state, -2, "tab_id");
            },
            .workspace_index => |workspace_index| {
                api.push_number(self.state, @floatFromInt(workspace_index + 1));
                api.set_field(self.state, -2, "workspace_index");
            },
            .failure => |failure| {
                api.push_lstring(self.state, failure.reason.ptr, failure.reason.len);
                api.set_field(self.state, -2, "error");
                api.push_lstring(self.state, failure.outcome.ptr, failure.outcome.len);
                api.set_field(self.state, -2, "outcome");
                if (failure.remote) |remote| {
                    api.push_lstring(self.state, remote.ptr, remote.len);
                    api.set_field(self.state, -2, "remote");
                }
                if (failure.session_id) |sid| {
                    api.push_lstring(self.state, sid.ptr, sid.len);
                    api.set_field(self.state, -2, "session_id");
                }
                const status = if (failure.remote) |remote| (if (std.mem.eql(u8, remote, "SessionNotFound")) "session_not_found" else "session_open_failed") else "session_open_failed";
                api.push_lstring(self.state, status.ptr, status.len);
                api.set_field(self.state, -2, "status");
            },
        }

        if (api.pcall(self.state, 1, 0, 0) != 0) {
            logLuaError(api, self.state, "operation_callback");
            pop(api, self.state, 1);
        }
    }

    pub fn discardOperationCallback(self: *Runtime, callback_ref: c_int) void {
        if (callback_ref == LUA_NOREF) return;
        self.mutex.lock();
        defer self.mutex.unlock();
        self.context.api.unref(self.state, LUA_REGISTRYINDEX, callback_ref);
    }

    /// For synchronous native callbacks entered from Lua, with mutex already held.
    pub fn discardOperationCallbackFromLua(self: *Runtime, callback_ref: c_int) void {
        if (callback_ref == LUA_NOREF) return;
        self.context.api.unref(self.state, LUA_REGISTRYINDEX, callback_ref);
    }

    pub fn invokeJobCallback(self: *Runtime, callback_ref: c_int, response: @import("command.zig").Response) void {
        if (callback_ref == LUA_NOREF) return;
        self.mutex.lock();
        defer self.mutex.unlock();
        const api = self.context.api;
        const top = api.get_top(self.state);
        defer api.set_top(self.state, top);
        defer api.unref(self.state, LUA_REGISTRYINDEX, callback_ref);
        api.rawgeti(self.state, LUA_REGISTRYINDEX, callback_ref);
        if (@as(LuaType, @fromBackingInt(@intCast(api.value_type(self.state, -1)))) != .function) return;
        api.create_table(self.state, 0, 4);
        api.push_boolean(self.state, if (response.success) 1 else 0);
        api.set_field(self.state, -2, "success");
        api.push_lstring(self.state, response.status.ptr, response.status.len);
        api.set_field(self.state, -2, "status");
        if (response.error_message) |message| {
            api.push_lstring(self.state, message.ptr, message.len);
            api.set_field(self.state, -2, "error");
        }
        if (response.payload) |payload| {
            const response_top = api.get_top(self.state);
            if (pushJsonValue(self.allocator, api, self.state, payload)) |_| {
                api.set_field(self.state, -2, "payload");
            } else |_| {
                api.set_top(self.state, response_top);
                api.push_boolean(self.state, 0);
                api.set_field(self.state, -2, "success");
                api.push_lstring(self.state, "out_of_memory", 13);
                api.set_field(self.state, -2, "status");
            }
        }
        if (api.pcall(self.state, 1, 0, 0) != 0) logLuaError(api, self.state, "job_callback");
    }

    fn fireCallback(api: Api, state: *State, ref: c_int, tag: []const u8) void {
        api.rawgeti(state, LUA_REGISTRYINDEX, ref);
        if (@as(LuaType, @fromBackingInt(@intCast(api.value_type(state, -1)))) != .function) {
            pop(api, state, 1);
            api.unref(state, LUA_REGISTRYINDEX, ref);
            return;
        }
        if (api.pcall(state, 0, 0, 0) != 0) {
            logLuaError(api, state, tag);
            pop(api, state, 1);
        }
        api.unref(state, LUA_REGISTRYINDEX, ref);
    }

    pub fn drainExpiredTimedCallbacks(
        allocator: std.mem.Allocator,
        timed_callback_refs: *std.ArrayListUnmanaged(TimedCallback),
        now: i64,
    ) std.ArrayListUnmanaged(TimedCallback) {
        var pending: std.ArrayListUnmanaged(TimedCallback) = .empty;
        var expired_count: usize = 0;
        for (timed_callback_refs.items) |entry| {
            if (entry.expires_at_ms == 0 or now >= entry.expires_at_ms) expired_count += 1;
        }
        if (expired_count == 0) return pending;

        // Allocate expired storage before mutating the source. On OOM all
        // callbacks remain registered and can be retried next frame.
        pending.ensureTotalCapacity(allocator, expired_count) catch return pending;

        var remaining_count: usize = 0;
        for (timed_callback_refs.items) |entry| {
            if (entry.expires_at_ms == 0 or now >= entry.expires_at_ms) {
                pending.appendAssumeCapacity(entry);
            } else {
                timed_callback_refs.items[remaining_count] = entry;
                remaining_count += 1;
            }
        }
        timed_callback_refs.shrinkRetainingCapacity(remaining_count);
        return pending;
    }

    pub fn runDeferredCallbacks(self: *Runtime) void {
        self.mutex.lock();
        defer self.mutex.unlock();

        const api = self.context.api;

        // Fire immediate deferred callbacks.
        {
            const deferred = self.context.deferred_callback_refs.items;
            if (deferred.len > 0) {
                var pending: std.ArrayListUnmanaged(c_int) = .empty;
                defer pending.deinit(self.allocator);
                pending.appendSlice(self.allocator, deferred) catch return;
                self.context.deferred_callback_refs.clearRetainingCapacity();
                for (pending.items) |callback_ref| {
                    fireCallback(api, self.state, callback_ref, "deferred_callback");
                }
            }
        }

        // Fire timed callbacks whose expiry has passed.
        {
            const now: i64 = if (self.context.app_callbacks) |cbs| cbs.now_ms(cbs.app) else 0;
            var pending = drainExpiredTimedCallbacks(self.allocator, &self.context.timed_callback_refs, now);
            defer pending.deinit(self.allocator);
            for (pending.items) |tc_entry| {
                fireCallback(api, self.state, tc_entry.ref, "timed_callback");
            }
        }
    }

    pub fn withLockedState(self: *Runtime, comptime T: type, callback: fn (*Runtime) T) T {
        self.mutex.lock();
        defer self.mutex.unlock();
        return callback(self);
    }

    fn pushStateHandler(self: *Runtime, namespace: [:0]const u8, name: [:0]const u8) !void {
        const api = self.context.api;
        api.get_field(self.state, LUA_GLOBALSINDEX, "hollow");
        if (@as(LuaType, @fromBackingInt(@intCast(api.value_type(self.state, -1)))) != .table) return error.MissingHollow;
        api.get_field(self.state, -1, namespace);
        if (@as(LuaType, @fromBackingInt(@intCast(api.value_type(self.state, -1)))) != .table) return error.MissingLuaStateNamespace;
        api.get_field(self.state, -1, name);
        if (@as(LuaType, @fromBackingInt(@intCast(api.value_type(self.state, -1)))) != .function) return error.MissingLuaStateHandler;
    }

    pub fn clickPaneControl(self: *Runtime, index: u8, pane_id: usize) void {
        self.mutex.lock();
        defer self.mutex.unlock();
        if (self.context.pane_controls_ref == LUA_NOREF) return;
        const api = self.context.api;
        const top = api.get_top(self.state);
        defer api.set_top(self.state, top);
        api.rawgeti(self.state, LUA_REGISTRYINDEX, self.context.pane_controls_ref);
        api.rawgeti(self.state, -1, index);
        if (api.value_type(self.state, -1) != @backingInt(LuaType.table)) return;
        api.get_field(self.state, -1, "action");
        if (api.value_type(self.state, -1) != @backingInt(LuaType.function)) return;
        const action = absoluteIndex(api, self.state, -1);
        self.pushStateHandler("term", "pane_by_id") catch return;
        api.push_integer(self.state, @intCast(pane_id));
        if (api.pcall(self.state, 1, 1, 0) != 0) {
            logLuaError(api, self.state, "pane control target");
            return;
        }
        if (api.value_type(self.state, -1) != @backingInt(LuaType.table)) return;
        api.push_value(self.state, action);
        api.push_value(self.state, -2);
        if (api.pcall(self.state, 1, 0, 0) != 0) {
            logLuaError(api, self.state, "pane control callback");
        }
    }

    fn exportLuaState(self: *Runtime, namespace: [:0]const u8, handler: [:0]const u8) !std.json.Value {
        self.mutex.lock();
        defer self.mutex.unlock();
        const api = self.context.api;
        const initial_top = api.get_top(self.state);
        defer api.set_top(self.state, initial_top);

        try self.pushStateHandler(namespace, handler);
        if (api.pcall(self.state, 0, 1, 0) != 0) {
            logLuaError(api, self.state, handler);
            return error.LuaStateExportFailed;
        }
        return try luaValueToJson(self.allocator, api, self.state, -1);
    }

    fn restoreLuaState(self: *Runtime, namespace: [:0]const u8, handler: [:0]const u8, value: std.json.Value) !void {
        self.mutex.lock();
        defer self.mutex.unlock();
        const api = self.context.api;
        const initial_top = api.get_top(self.state);
        defer api.set_top(self.state, initial_top);

        try self.pushStateHandler(namespace, handler);
        try pushJsonValue(self.allocator, api, self.state, value);
        if (api.pcall(self.state, 1, 0, 0) != 0) {
            logLuaError(api, self.state, handler);
            return error.LuaStateRestoreFailed;
        }
    }

    pub fn exportCommandStates(self: *Runtime) !std.json.Value {
        return self.exportLuaState("term", "_export_command_states");
    }

    pub fn restoreCommandStates(self: *Runtime, value: std.json.Value) !void {
        return self.restoreLuaState("term", "_restore_command_states", value);
    }

    pub fn exportActivityState(self: *Runtime) !std.json.Value {
        return self.exportLuaState("activity", "_export");
    }

    pub fn queryActivities(self: *Runtime, opts: anytype) !std.json.Value {
        const text = try std.json.Stringify.valueAlloc(self.allocator, opts, .{});
        defer self.allocator.free(text);
        var parsed = try std.json.parseFromSlice(std.json.Value, self.allocator, text, .{});
        defer parsed.deinit();
        self.mutex.lock();
        defer self.mutex.unlock();
        const api = self.context.api;
        const initial_top = api.get_top(self.state);
        defer api.set_top(self.state, initial_top);
        try self.pushStateHandler("activity", "list");
        try pushJsonValue(self.allocator, api, self.state, parsed.value);
        if (api.pcall(self.state, 1, 1, 0) != 0) {
            logLuaError(api, self.state, "activity.list");
            return error.LuaActivityQueryFailed;
        }
        // Empty Lua tables are ambiguous; this contract always returns an array.
        var value = try luaValueToJson(self.allocator, api, self.state, -1);
        if (value == .object and value.object.count() == 0) {
            deinitJsonValue(self.allocator, value);
            value = .{ .array = std.json.Array.init(self.allocator) };
        }
        return value;
    }

    pub fn restoreActivityState(self: *Runtime, value: std.json.Value) !void {
        return self.restoreLuaState("activity", "_restore", value);
    }

    pub fn dispatchHtpEvent(self: *Runtime, pane_id: usize, channel: []const u8, payload: ?std.json.Value, received_at_ms: ?i64, received_cwd: ?[]const u8) !HtpDispatchResult {
        self.mutex.lock();
        defer self.mutex.unlock();

        const api = self.context.api;
        api.get_field(self.state, LUA_GLOBALSINDEX, "hollow");
        if (@as(LuaType, @fromBackingInt(@intCast(api.value_type(self.state, -1)))) != .table) {
            pop(api, self.state, 1);
            return .{ .success = false, .error_message = try self.allocator.dupe(u8, "missing hollow global") };
        }
        api.get_field(self.state, -1, "htp");
        if (@as(LuaType, @fromBackingInt(@intCast(api.value_type(self.state, -1)))) != .table) {
            pop(api, self.state, 2);
            return .{ .success = false, .error_message = try self.allocator.dupe(u8, "missing hollow.htp namespace") };
        }
        api.get_field(self.state, -1, "_handle_emit");
        if (@as(LuaType, @fromBackingInt(@intCast(api.value_type(self.state, -1)))) != .function) {
            pop(api, self.state, 3);
            return .{ .success = false, .error_message = try self.allocator.dupe(u8, "missing htp emit handler") };
        }

        try pushOwnedString(self.allocator, api, self.state, channel);
        if (payload) |value| {
            try pushJsonValue(self.allocator, api, self.state, value);
        } else {
            api.push_nil(self.state);
        }
        api.push_number(self.state, @floatFromInt(pane_id));
        if (received_at_ms) |value| {
            api.push_number(self.state, @floatFromInt(value));
        } else {
            api.push_nil(self.state);
        }

        if (received_cwd) |cwd| {
            try pushOwnedString(self.allocator, api, self.state, cwd);
        } else {
            api.push_nil(self.state);
        }

        if (api.pcall(self.state, 5, 2, 0) != 0) {
            const message = luaErrorToOwnedString(self.allocator, api, self.state);
            pop(api, self.state, 2);
            return .{ .success = false, .error_message = message };
        }

        const success = api.to_boolean(self.state, -2) != 0;
        const error_message = if (!success) luaValueToOwnedString(self.allocator, api, self.state, -1) else null;
        pop(api, self.state, 4);
        return .{ .success = success, .error_message = error_message };
    }

    pub fn dispatchHtpQuery(self: *Runtime, pane_id: usize, channel: []const u8, params: ?std.json.Value) !HtpQueryResult {
        self.mutex.lock();
        defer self.mutex.unlock();

        const api = self.context.api;
        api.get_field(self.state, LUA_GLOBALSINDEX, "hollow");
        if (@as(LuaType, @fromBackingInt(@intCast(api.value_type(self.state, -1)))) != .table) {
            pop(api, self.state, 1);
            return .{ .success = false, .error_message = try self.allocator.dupe(u8, "missing hollow global") };
        }
        api.get_field(self.state, -1, "htp");
        if (@as(LuaType, @fromBackingInt(@intCast(api.value_type(self.state, -1)))) != .table) {
            pop(api, self.state, 2);
            return .{ .success = false, .error_message = try self.allocator.dupe(u8, "missing hollow.htp namespace") };
        }
        api.get_field(self.state, -1, "_handle_query");
        if (@as(LuaType, @fromBackingInt(@intCast(api.value_type(self.state, -1)))) != .function) {
            pop(api, self.state, 3);
            return .{ .success = false, .error_message = try self.allocator.dupe(u8, "missing htp query handler") };
        }

        try pushOwnedString(self.allocator, api, self.state, channel);
        if (params) |value| {
            try pushJsonValue(self.allocator, api, self.state, value);
        } else {
            api.push_nil(self.state);
        }
        api.push_number(self.state, @floatFromInt(pane_id));

        if (api.pcall(self.state, 3, 2, 0) != 0) {
            const message = luaErrorToOwnedString(self.allocator, api, self.state);
            pop(api, self.state, 2);
            return .{ .success = false, .error_message = message };
        }

        const success = api.to_boolean(self.state, -2) != 0;
        const result = if (success)
            HtpQueryResult{ .success = true, .value = try luaValueToJson(self.allocator, api, self.state, -1) }
        else
            HtpQueryResult{ .success = false, .error_message = luaValueToOwnedString(self.allocator, api, self.state, -1) };
        pop(api, self.state, 4);
        return result;
    }

    pub fn resolveQuickSelectMatches(self: *Runtime, row_text: []const u8, out: *std.ArrayListUnmanaged(QuickSelectMatch)) void {
        self.mutex.lock();
        defer self.mutex.unlock();
        const api = self.context.api;
        const ref = self.context.quick_select_match_ref;
        if (ref == LUA_NOREF) return;
        const initial_top = api.get_top(self.state);
        defer api.set_top(self.state, initial_top);

        api.rawgeti(self.state, LUA_REGISTRYINDEX, ref);
        api.push_lstring(self.state, row_text.ptr, row_text.len);
        if (api.pcall(self.state, 1, 1, 0) != 0) {
            logLuaError(api, self.state, "quick_select_match");
            return;
        }
        if (@as(LuaType, @fromBackingInt(@intCast(api.value_type(self.state, -1)))) != .table) return;

        const results_idx = absoluteIndex(api, self.state, -1);
        api.push_nil(self.state);
        while (api.next(self.state, results_idx) != 0) {
            defer pop(api, self.state, 1);
            if (@as(LuaType, @fromBackingInt(@intCast(api.value_type(self.state, -1)))) != .table) continue;
            const match_idx = absoluteIndex(api, self.state, -1);
            const start_col = luaNonNegativeIntegerField(api, self.state, match_idx, "start_col") orelse continue;
            const end_col = luaNonNegativeIntegerField(api, self.state, match_idx, "end_col") orelse continue;
            const pattern_index = luaNonNegativeIntegerField(api, self.state, match_idx, "pattern_index") orelse continue;
            if (end_col <= start_col or pattern_index == 0) continue;

            api.get_field(self.state, match_idx, "text");
            var text_len: usize = 0;
            const text_ptr = api.to_lstring(self.state, -1, &text_len);
            if (text_ptr == null or text_len == 0) {
                pop(api, self.state, 1);
                continue;
            }
            const text = self.allocator.dupe(u8, text_ptr.?[0..text_len]) catch {
                pop(api, self.state, 1);
                continue;
            };
            pop(api, self.state, 1);
            out.append(self.allocator, .{
                .start_col = start_col,
                .end_col = end_col,
                .text = text,
                .pattern_index = pattern_index,
            }) catch self.allocator.free(text);
        }
    }

    pub fn runQuickSelectAction(self: *Runtime, kind: []const u8, pattern_index: usize, text: []const u8, fallback: []const u8, command: *std.ArrayListUnmanaged([]u8)) QuickSelectActionResult {
        self.mutex.lock();
        defer self.mutex.unlock();
        const api = self.context.api;
        const ref = self.context.quick_select_action_ref;
        if (ref == LUA_NOREF) return .fallback;
        const initial_top = api.get_top(self.state);
        defer api.set_top(self.state, initial_top);

        api.rawgeti(self.state, LUA_REGISTRYINDEX, ref);
        api.push_lstring(self.state, kind.ptr, kind.len);
        api.push_number(self.state, @floatFromInt(pattern_index));
        api.push_lstring(self.state, text.ptr, text.len);
        api.push_lstring(self.state, fallback.ptr, fallback.len);
        if (api.pcall(self.state, 4, 1, 0) != 0) {
            logLuaError(api, self.state, "quick_select_action");
            return .failed;
        }
        if (@as(LuaType, @fromBackingInt(@intCast(api.value_type(self.state, -1)))) == .table) {
            const command_idx = absoluteIndex(api, self.state, -1);
            var index: c_int = 1;
            while (true) : (index += 1) {
                api.rawgeti(self.state, command_idx, index);
                defer pop(api, self.state, 1);
                const value_type: LuaType = @fromBackingInt(@intCast(api.value_type(self.state, -1)));
                if (value_type == .nil_type) break;
                if (value_type != .string) return .failed;
                var arg_len: usize = 0;
                const arg_ptr = api.to_lstring(self.state, -1, &arg_len) orelse return .failed;
                const arg = self.allocator.dupe(u8, arg_ptr[0..arg_len]) catch return .failed;
                command.append(self.allocator, arg) catch {
                    self.allocator.free(arg);
                    return .failed;
                };
            }
            return if (command.items.len > 0) .command else .failed;
        }
        var result_len: usize = 0;
        const result_ptr = api.to_lstring(self.state, -1, &result_len) orelse return .fallback;
        const result = result_ptr[0..result_len];
        if (std.mem.eql(u8, result, "open")) return .open;
        if (std.mem.eql(u8, result, "copy")) return .copy;
        if (std.mem.eql(u8, result, "handled")) return .handled;
        if (std.mem.eql(u8, result, "failed")) return .failed;
        return .fallback;
    }

    pub fn runLinkRoute(self: *Runtime, request: LinkRouteRequest) LinkRouteResult {
        self.mutex.lock();
        defer self.mutex.unlock();
        const api = self.context.api;
        const ref = self.context.link_route_ref;
        if (ref == LUA_NOREF) return .fallback;
        const initial_top = api.get_top(self.state);
        defer api.set_top(self.state, initial_top);

        api.rawgeti(self.state, LUA_REGISTRYINDEX, ref);
        api.create_table(self.state, 0, 7);
        api.push_lstring(self.state, request.url.ptr, request.url.len);
        api.set_field(self.state, -2, "url");
        api.push_lstring(self.state, request.text.ptr, request.text.len);
        api.set_field(self.state, -2, "text");
        api.push_number(self.state, @floatFromInt(request.pane_id));
        api.set_field(self.state, -2, "pane_id");
        api.push_number(self.state, @floatFromInt(request.mods));
        api.set_field(self.state, -2, "mods");
        api.push_lstring(self.state, request.source.ptr, request.source.len);
        api.set_field(self.state, -2, "source");
        api.push_lstring(self.state, request.kind.ptr, request.kind.len);
        api.set_field(self.state, -2, "kind");
        if (request.pattern_index) |pattern_index| {
            api.push_number(self.state, @floatFromInt(pattern_index));
        } else {
            api.push_nil(self.state);
        }
        api.set_field(self.state, -2, "pattern_index");

        if (api.pcall(self.state, 1, 1, 0) != 0) {
            logLuaError(api, self.state, "link_route");
            return .failed;
        }

        const result_type: LuaType = @fromBackingInt(@intCast(api.value_type(self.state, -1)));
        if (result_type == .nil_type) return .fallback;
        if (result_type != .table) {
            std.log.err("lua: link route must return nil, a handled result, or a URL rewrite", .{});
            return .failed;
        }

        const result_idx = absoluteIndex(api, self.state, -1);
        api.get_field(self.state, result_idx, "handled");
        const handled = @as(LuaType, @fromBackingInt(@intCast(api.value_type(self.state, -1)))) == .boolean and api.to_boolean(self.state, -1) != 0;
        pop(api, self.state, 1);
        if (handled) return .handled;

        api.get_field(self.state, result_idx, "url");
        const url_type: LuaType = @fromBackingInt(@intCast(api.value_type(self.state, -1)));
        if (url_type == .nil_type) {
            std.log.err("lua: link route result must include handled=true or a url string", .{});
            return .failed;
        }
        if (url_type != .string) {
            std.log.err("lua: link route result url must be a string", .{});
            return .failed;
        }
        var url_len: usize = 0;
        const url_ptr = api.to_lstring(self.state, -1, &url_len) orelse return .failed;
        if (url_len == 0 or std.mem.indexOfScalar(u8, url_ptr[0..url_len], 0) != null) {
            std.log.err("lua: link route result url must be non-empty and contain no NUL", .{});
            return .failed;
        }
        const url = self.allocator.dupe(u8, url_ptr[0..url_len]) catch return .failed;
        return .{ .rewrite = url };
    }

    pub fn resolveTopBarTitle(self: *Runtime, index: usize, is_active: bool, is_hovered: bool, hover_close: bool, fallback: []const u8, out_buf: []u8) bar.Segment {
        self.mutex.lock();
        defer self.mutex.unlock();
        const ctx = self.context;
        const api = ctx.api;
        const ref = ctx.top_bar_ref;
        var segment = bar.Segment{ .text = fallback };
        if (ref == LUA_NOREF) return segment;

        api.rawgeti(self.state, LUA_REGISTRYINDEX, ref);
        const fn_type: LuaType = @fromBackingInt(@intCast(api.value_type(self.state, -1)));
        if (fn_type != .function) {
            pop(api, self.state, 1);
            return segment;
        }

        api.push_number(self.state, @floatFromInt(index));
        api.push_boolean(self.state, if (is_active) 1 else 0);
        api.push_boolean(self.state, if (is_hovered) 1 else 0);
        api.push_boolean(self.state, if (hover_close) 1 else 0);

        const zfallback = std.heap.page_allocator.dupeSentinel(u8, fallback, 0) catch {
            pop(api, self.state, 1);
            return segment;
        };
        defer std.heap.page_allocator.free(zfallback);
        api.push_string(self.state, zfallback);

        const rc = api.pcall(self.state, 5, 1, 0);
        if (rc != 0) {
            std.log.err("resolveTopBarTitle: pcall failed rc={d}", .{rc});
            pop(api, self.state, 1);
            return segment;
        }

        segment = parseLabelResult(api, self.state, out_buf, fallback);
        pop(api, self.state, 1);
        return segment;
    }

    pub fn resolveWorkspaceTitle(self: *Runtime, index: usize, is_active: bool, active_workspace_index: usize, workspace_count: usize, fallback: []const u8, out_buf: []u8) bar.Segment {
        self.mutex.lock();
        defer self.mutex.unlock();
        const ctx = self.context;
        const api = ctx.api;
        const ref = ctx.workspace_title_ref;
        var segment = bar.Segment{ .text = fallback };
        if (ref == LUA_NOREF) return segment;

        api.rawgeti(self.state, LUA_REGISTRYINDEX, ref);
        const fn_type: LuaType = @fromBackingInt(@intCast(api.value_type(self.state, -1)));
        if (fn_type != .function) {
            pop(api, self.state, 1);
            return segment;
        }

        api.push_number(self.state, @floatFromInt(index));
        api.push_boolean(self.state, if (is_active) 1 else 0);
        api.push_number(self.state, @floatFromInt(active_workspace_index));
        api.push_number(self.state, @floatFromInt(workspace_count));

        const zfallback = std.heap.page_allocator.dupeSentinel(u8, fallback, 0) catch {
            pop(api, self.state, 1);
            return segment;
        };
        defer std.heap.page_allocator.free(zfallback);
        api.push_string(self.state, zfallback);

        const rc = api.pcall(self.state, 5, 1, 0);
        if (rc != 0) {
            std.log.err("resolveWorkspaceTitle: pcall failed rc={d}", .{rc});
            pop(api, self.state, 1);
            return segment;
        }

        segment = parseLabelResult(api, self.state, out_buf, fallback);
        pop(api, self.state, 1);
        return segment;
    }

    pub fn hasTopBarFormatter(self: *Runtime) bool {
        self.mutex.lock();
        defer self.mutex.unlock();
        return self.context.top_bar_ref != LUA_NOREF;
    }

    pub fn hasWorkspaceTitleFormatter(self: *Runtime) bool {
        self.mutex.lock();
        defer self.mutex.unlock();
        return self.context.workspace_title_ref != LUA_NOREF;
    }

    pub fn resolveTopBarStatus(self: *Runtime, side: bar.Side, seg_buf: []bar.Segment, text_buf: []u8, active_tab_index: usize, tab_count: usize) []bar.Segment {
        self.mutex.lock();
        defer self.mutex.unlock();
        const ctx = self.context;
        const api = ctx.api;
        const ref = ctx.status_ref;
        if (ref == LUA_NOREF or seg_buf.len == 0 or text_buf.len == 0) return seg_buf[0..0];

        api.rawgeti(self.state, LUA_REGISTRYINDEX, ref);
        if (@as(LuaType, @fromBackingInt(@intCast(api.value_type(self.state, -1)))) != .function) {
            pop(api, self.state, 1);
            return seg_buf[0..0];
        }

        const side_text = switch (side) {
            .left => "left",
            .right => "right",
        };
        const zside = std.heap.page_allocator.dupeSentinel(u8, side_text, 0) catch {
            pop(api, self.state, 1);
            return seg_buf[0..0];
        };
        defer std.heap.page_allocator.free(zside);

        api.push_string(self.state, zside);
        api.push_integer(self.state, @intCast(active_tab_index));
        api.push_integer(self.state, @intCast(tab_count));

        if (api.pcall(self.state, 3, 1, 0) != 0) {
            logLuaError(api, self.state, "on_status");
            return seg_buf[0..0];
        }

        if (@as(LuaType, @fromBackingInt(@intCast(api.value_type(self.state, -1)))) != .table) {
            pop(api, self.state, 1);
            return seg_buf[0..0];
        }

        var seg_count: usize = 0;
        var text_used: usize = 0;
        api.push_nil(self.state);
        while (api.next(self.state, -2) != 0) {
            defer pop(api, self.state, 1);
            if (seg_count >= seg_buf.len) break;
            if (@as(LuaType, @fromBackingInt(@intCast(api.value_type(self.state, -1)))) != .table) continue;

            var seg = bar.Segment{ .text = "" };

            api.get_field(self.state, -1, "text");
            if (@as(LuaType, @fromBackingInt(@intCast(api.value_type(self.state, -1)))) == .string) {
                var len: usize = 0;
                if (api.to_lstring(self.state, -1, &len)) |ptr| {
                    if (text_used + len <= text_buf.len) {
                        fastmem.copy(u8, text_buf[text_used .. text_used + len], ptr[0..len]);
                        seg.text = text_buf[text_used .. text_used + len];
                        text_used += len;
                    }
                }
            }
            pop(api, self.state, 1);

            api.get_field(self.state, -1, "bold");
            seg.bold = api.to_boolean(self.state, -1) != 0;
            pop(api, self.state, 1);

            seg.fg = parseColorField(api, self.state, -1, "fg");
            seg.bg = parseColorField(api, self.state, -1, "bg");

            if (seg.text.len > 0) {
                seg_buf[seg_count] = seg;
                seg_count += 1;
            }
        }

        pop(api, self.state, 1);
        return seg_buf[0..seg_count];
    }

    pub fn resolveSidebarLayout(self: *Runtime) ?SidebarLayout {
        self.mutex.lock();
        defer self.mutex.unlock();

        const api = self.context.api;
        api.get_field(self.state, LUA_GLOBALSINDEX, "hollow");
        if (@as(LuaType, @fromBackingInt(@intCast(api.value_type(self.state, -1)))) != .table) {
            pop(api, self.state, 1);
            return null;
        }

        api.get_field(self.state, -1, "ui");
        if (@as(LuaType, @fromBackingInt(@intCast(api.value_type(self.state, -1)))) != .table) {
            pop(api, self.state, 2);
            return null;
        }

        api.get_field(self.state, -1, "_sidebar_state");
        if (@as(LuaType, @fromBackingInt(@intCast(api.value_type(self.state, -1)))) != .function) {
            pop(api, self.state, 3);
            return null;
        }

        if (api.pcall(self.state, 0, 1, 0) != 0) {
            logLuaError(api, self.state, "sidebar_state");
            pop(api, self.state, 3);
            return null;
        }

        if (@as(LuaType, @fromBackingInt(@intCast(api.value_type(self.state, -1)))) != .table) {
            pop(api, self.state, 3);
            return null;
        }

        const sidebar_idx = absoluteIndex(api, self.state, -1);
        var layout = SidebarLayout{};

        api.get_field(self.state, sidebar_idx, "width");
        if (@as(LuaType, @fromBackingInt(@intCast(api.value_type(self.state, -1)))) == .number) {
            const width = api.to_number(self.state, -1);
            if (width > 0) layout.width_cols = @as(usize, @intFromFloat(width));
        }
        pop(api, self.state, 1);

        api.get_field(self.state, sidebar_idx, "reserve");
        layout.reserve = api.to_boolean(self.state, -1) != 0;
        pop(api, self.state, 1);

        api.get_field(self.state, sidebar_idx, "side");
        if (@as(LuaType, @fromBackingInt(@intCast(api.value_type(self.state, -1)))) == .string) {
            var side_len: usize = 0;
            if (api.to_lstring(self.state, -1, &side_len)) |ptr| {
                const side = ptr[0..side_len];
                if (std.mem.eql(u8, side, "right")) layout.side = .right;
            }
        }
        pop(api, self.state, 1);

        pop(api, self.state, 3);
        if (layout.width_cols == 0) return null;
        return layout;
    }

    pub fn resolveBottomBarLayout(self: *Runtime) ?BottomBarLayout {
        self.mutex.lock();
        defer self.mutex.unlock();

        const api = self.context.api;
        api.get_field(self.state, LUA_GLOBALSINDEX, "hollow");
        if (@as(LuaType, @fromBackingInt(@intCast(api.value_type(self.state, -1)))) != .table) {
            pop(api, self.state, 1);
            return null;
        }

        api.get_field(self.state, -1, "ui");
        if (@as(LuaType, @fromBackingInt(@intCast(api.value_type(self.state, -1)))) != .table) {
            pop(api, self.state, 2);
            return null;
        }

        api.get_field(self.state, -1, "_bottombar_layout");
        if (@as(LuaType, @fromBackingInt(@intCast(api.value_type(self.state, -1)))) != .function) {
            pop(api, self.state, 3);
            return null;
        }

        if (api.pcall(self.state, 0, 1, 0) != 0) {
            logLuaError(api, self.state, "bottombar_layout");
            pop(api, self.state, 3);
            return null;
        }

        if (@as(LuaType, @fromBackingInt(@intCast(api.value_type(self.state, -1)))) != .table) {
            pop(api, self.state, 3);
            return null;
        }

        const layout_idx = absoluteIndex(api, self.state, -1);
        var layout = BottomBarLayout{};

        api.get_field(self.state, layout_idx, "height");
        if (@as(LuaType, @fromBackingInt(@intCast(api.value_type(self.state, -1)))) == .number) {
            const height = api.to_number(self.state, -1);
            if (height > 0) layout.height_px = asInt(u32, height) catch 0;
        }
        pop(api, self.state, 1);

        pop(api, self.state, 3);
        if (layout.height_px == 0) return null;
        return layout;
    }

    pub fn resolveTopBarLayout(self: *Runtime) ?BottomBarLayout {
        self.mutex.lock();
        defer self.mutex.unlock();

        const api = self.context.api;
        api.get_field(self.state, LUA_GLOBALSINDEX, "hollow");
        if (@as(LuaType, @fromBackingInt(@intCast(api.value_type(self.state, -1)))) != .table) {
            pop(api, self.state, 1);
            return null;
        }

        api.get_field(self.state, -1, "ui");
        if (@as(LuaType, @fromBackingInt(@intCast(api.value_type(self.state, -1)))) != .table) {
            pop(api, self.state, 2);
            return null;
        }

        api.get_field(self.state, -1, "_topbar_layout");
        if (@as(LuaType, @fromBackingInt(@intCast(api.value_type(self.state, -1)))) != .function) {
            pop(api, self.state, 3);
            return null;
        }

        if (api.pcall(self.state, 0, 1, 0) != 0) {
            logLuaError(api, self.state, "topbar_layout");
            pop(api, self.state, 3);
            return null;
        }

        if (@as(LuaType, @fromBackingInt(@intCast(api.value_type(self.state, -1)))) != .table) {
            pop(api, self.state, 3);
            return null;
        }

        const layout_idx = absoluteIndex(api, self.state, -1);
        var layout = BottomBarLayout{};

        api.get_field(self.state, layout_idx, "height");
        if (@as(LuaType, @fromBackingInt(@intCast(api.value_type(self.state, -1)))) == .number) {
            const height = api.to_number(self.state, -1);
            if (height > 0) layout.height_px = asInt(u32, height) catch 0;
        }
        pop(api, self.state, 1);

        pop(api, self.state, 3);
        if (layout.height_px == 0) return null;
        return layout;
    }

    fn exposeHollowTable(self: *Runtime) !void {
        try expose.exposeHollowTable(self);
    }

    fn preloadLuaModules(self: *Runtime) !void {
        for (embedded_lua_modules) |module| {
            try self.preloadLuaModule(module);
        }
    }

    /// Install the build-time inventory after core.lua has created hollow.plugins.
    pub fn exposeBundledPlugins(self: *Runtime) !void {
        return self.installBundledManifest(@import("build_options").bundled_plugin_modules);
    }

    pub fn installBundledManifest(self: *Runtime, comptime paths: []const []const u8) !void {
        const api = self.context.api;
        api.get_field(self.state, LUA_GLOBALSINDEX, "hollow");
        if (@as(LuaType, @fromBackingInt(@intCast(api.value_type(self.state, -1)))) != .table) {
            pop(api, self.state, 1);
            return error.LuaRuntimeFailed;
        }
        api.get_field(self.state, -1, "plugins");
        if (@as(LuaType, @fromBackingInt(@intCast(api.value_type(self.state, -1)))) != .table) {
            pop(api, self.state, 2);
            return error.LuaRuntimeFailed;
        }
        api.create_table(self.state, 0, 0);
        var index: c_int = 1;
        inline for (paths) |path| {
            if (comptime bundledEntrypointId(path)) |id| {
                api.create_table(self.state, 0, 3);
                api.push_lstring(self.state, id.ptr, id.len);
                api.set_field(self.state, -2, "id");
                const module = comptime luaModuleName(path);
                api.push_lstring(self.state, module.ptr, module.len);
                api.set_field(self.state, -2, "module");
                api.create_table(self.state, 0, 0);
                var auto_index: c_int = 1;
                inline for (paths) |auto_path| {
                    if (comptime isBundledAutoload(id, auto_path)) {
                        const name = comptime luaModuleName(auto_path);
                        api.push_lstring(self.state, name.ptr, name.len);
                        api.rawseti(self.state, -2, auto_index);
                        auto_index += 1;
                    }
                }
                api.set_field(self.state, -2, "autoload");
                api.rawseti(self.state, -2, index);
                index += 1;
            }
        }
        api.set_field(self.state, -2, "_bundled");
        pop(api, self.state, 2);
    }

    pub fn preloadLuaModule(self: *Runtime, module: LuaModule) !void {
        const api = self.context.api;

        api.get_field(self.state, LUA_GLOBALSINDEX, "package");
        if (@as(LuaType, @fromBackingInt(@intCast(api.value_type(self.state, -1)))) != .table) {
            pop(api, self.state, 1);
            return error.LuaRuntimeFailed;
        }

        api.get_field(self.state, -1, "preload");
        if (@as(LuaType, @fromBackingInt(@intCast(api.value_type(self.state, -1)))) != .table) {
            pop(api, self.state, 2);
            return error.LuaRuntimeFailed;
        }

        try pushOwnedString(self.allocator, api, self.state, module.name);
        api.push_light_userdata(self.state, self.context);
        api.push_light_userdata(self.state, @ptrCast(@constCast(module.source.ptr)));
        api.push_integer(self.state, @as(isize, @intCast(module.source.len)));
        if (module.project_path) |path| {
            api.push_lstring(self.state, path.ptr, path.len);
        } else {
            api.push_nil(self.state);
        }
        api.push_cclosure(self.state, l_preloaded_module_loader, 5);

        const zname = try self.allocator.dupeSentinel(u8, module.name, 0);
        defer self.allocator.free(zname);
        api.set_field(self.state, -2, zname);
        pop(api, self.state, 2);
    }
};

pub const TimedCallback = struct { ref: c_int, expires_at_ms: i64 };

pub const no_menu_surface = std.math.maxInt(u64);

pub const BridgeContext = struct {
    /// Open menu surface ids as f64 bits, mirrored from Lua so mouse routing
    /// can test for an open menu without taking the runtime lock.
    menu_surfaces: [2]std.atomic.Value(u64) = .{ .init(no_menu_surface), .init(no_menu_surface) },
    cfg: *config.Config,
    state: *State,
    api: Api,
    allocator: std.mem.Allocator,
    lua_sources: ?RuntimeLuaSources = null,
    app_callbacks: ?AppCallbacks = null,
    pending_workspace_name: ?[]u8 = null,
    capabilities: u32 = 0,
    key_queue: std.ArrayListUnmanaged(struct { key: [:0]const u8, mods: [:0]const u8 }) = .empty,
    key_queue_blocked: bool = false,
    on_key_ref: c_int = -1,
    pane_controls_ref: c_int = LUA_NOREF,
    on_file_drop_ref: c_int = -1,
    top_bar_ref: c_int = -1,
    workspace_title_ref: c_int = -1,
    status_ref: c_int = -1,
    gui_ready_ref: c_int = -1,
    quick_select_match_ref: c_int = -1,
    quick_select_action_ref: c_int = -1,
    link_route_ref: c_int = -1,
    gui_ready_fired: bool = false,
    process_jobs: [16]?*ProcessJob = @splat(null),
    host_manager: ?host_runtime.Manager = null,
    deferred_callback_refs: std.ArrayListUnmanaged(c_int) = .empty,
    timed_callback_refs: std.ArrayListUnmanaged(TimedCallback) = .empty,
};

fn l_preloaded_module_loader(state: *State) callconv(.c) c_int {
    const module_name_index = luaUpvalueIndex(1);
    const ctx_ptr = lua_touserdata(state, luaUpvalueIndex(2)) orelse {
        _ = luaL_error(state, "missing bridge context for module loader");
        return 0;
    };
    const module_ctx: *BridgeContext = @ptrCast(@alignCast(ctx_ptr));
    const api = module_ctx.api;
    const source_ptr = api.to_userdata(state, luaUpvalueIndex(3)) orelse {
        _ = api.raise_error(state, "missing embedded module source");
        return 0;
    };
    const source_len = @as(usize, @intFromFloat(api.to_number(state, luaUpvalueIndex(4))));
    const source: [*]const u8 = @ptrCast(source_ptr);
    var module_name_len: usize = 0;
    const module_name_ptr = api.to_lstring(state, module_name_index, &module_name_len) orelse "(unknown)";
    const module_name = module_name_ptr[0..module_name_len];
    var project_path_len: usize = 0;
    const project_path = if (api.to_lstring(state, luaUpvalueIndex(5), &project_path_len)) |ptr|
        ptr[0..project_path_len]
    else
        null;

    loadLuaModuleIntoState(module_ctx, state, .{
        .name = module_name,
        .source = source[0..source_len :0],
        .project_path = project_path,
    }) catch {
        return api.raise_error(state, "failed to load module");
    };

    api.push_value(state, 1);
    if (api.pcall(state, 1, 1, 0) != 0) {
        return lua_error(state);
    }
    return 1;
}

fn discoverLuaSources(allocator: std.mem.Allocator) ?RuntimeLuaSources {
    const exe_dir = std.process.executableDirPathAlloc(io.get(), allocator) catch return discoverLuaSourcesWalkUp(allocator, null);
    defer allocator.free(exe_dir);

    {
        const root_dir = std.fs.path.join(allocator, &.{ exe_dir, "src", "lua" }) catch return null;
        defer allocator.free(root_dir);
        if (std.Io.Dir.accessAbsolute(io.get(), root_dir, .{})) |_| {
            return .{ .root_dir = allocator.dupe(u8, root_dir) catch return null };
        } else |_| {}
    }

    return discoverLuaSourcesWalkUp(allocator, exe_dir);
}

fn discoverLuaSourcesWalkUp(allocator: std.mem.Allocator, start: ?[]const u8) ?RuntimeLuaSources {
    const seed = start orelse {
        const cwd = std.Io.Dir.cwd().realPathFileAlloc(io.get(), ".", allocator) catch return null;
        defer allocator.free(cwd);
        return discoverLuaSourcesWalkUpFrom(allocator, cwd);
    };
    return discoverLuaSourcesWalkUpFrom(allocator, seed);
}

fn discoverLuaSourcesWalkUpFrom(allocator: std.mem.Allocator, start: []const u8) ?RuntimeLuaSources {
    var current = allocator.dupe(u8, start) catch return null;
    defer allocator.free(current);

    var depth: usize = 0;
    while (depth < 5) : (depth += 1) {
        const candidate = std.fs.path.join(allocator, &.{ current, "src", "lua" }) catch return null;
        defer allocator.free(candidate);

        if (std.Io.Dir.accessAbsolute(io.get(), candidate, .{})) |_| {
            return .{ .root_dir = allocator.dupe(u8, candidate) catch return null };
        } else |_| {}

        const parent = std.fs.path.dirname(current) orelse return null;
        const new_current = allocator.dupe(u8, parent) catch return null;
        allocator.free(current);
        current = new_current;
    }

    return null;
}

fn luaModuleDiskPath(allocator: std.mem.Allocator, sources: RuntimeLuaSources, module_name: []const u8) ![]u8 {
    const relative = try std.mem.replaceOwned(u8, allocator, module_name, ".", std.fs.path.sep_str);
    defer allocator.free(relative);
    return std.fmt.allocPrint(allocator, "{s}{c}{s}.lua", .{ sources.root_dir, std.fs.path.sep, relative });
}

fn loadLuaChunkFromDisk(api: Api, state: *State, path: []const u8) !void {
    const zpath = try std.heap.page_allocator.dupeSentinel(u8, path, 0);
    defer std.heap.page_allocator.free(zpath);

    if (api.load_file(state, zpath) != 0) {
        logLuaError(api, state, "load_file");
        return error.LuaLoadFailed;
    }
}

fn loadLuaChunkFromSource(api: Api, state: *State, source: []const u8, chunk_name: []const u8) !void {
    const zchunk_name = try std.heap.page_allocator.dupeSentinel(u8, chunk_name, 0);
    defer std.heap.page_allocator.free(zchunk_name);

    if (api.load_buffer(state, source.ptr, source.len, zchunk_name) != 0) {
        logLuaError(api, state, "load_buffer");
        return error.LuaLoadFailed;
    }
}

fn loadLuaModuleIntoState(ctx: *BridgeContext, state: *State, module: LuaModule) !void {
    const api = ctx.api;
    if (ctx.lua_sources) |sources| {
        const disk_path = if (module.project_path) |path|
            std.fs.path.join(ctx.allocator, &.{ std.fs.path.dirname(sources.rootParent()) orelse ".", path }) catch null
        else
            luaModuleDiskPath(ctx.allocator, sources, module.name) catch null;
        if (disk_path) |path| {
            defer ctx.allocator.free(path);
            if (std.Io.Dir.accessAbsolute(io.get(), path, .{})) |_| {
                try loadLuaChunkFromDisk(api, state, path);
                return;
            } else |_| {}
        }
    }

    const chunk_name = try std.fmt.allocPrint(ctx.allocator, "embedded:{s}", .{module.name});
    defer ctx.allocator.free(chunk_name);
    try loadLuaChunkFromSource(api, state, module.source, chunk_name);
}

pub fn bridgeContext(state: *State) *BridgeContext {
    const ptr = lua_touserdata(state, luaUpvalueIndex(1)) orelse @panic("missing bridge context");
    // Coroutines have distinct lua_State pointers but share closure upvalues
    // and the registry with their owning runtime.
    return @ptrCast(@alignCast(ptr));
}

pub fn logLuaError(api: Api, state: *State, ctx_label: []const u8) void {
    var len: usize = 0;
    if (api.to_lstring(state, -1, &len)) |ptr| {
        std.log.err("lua {s} error: {s}", .{ ctx_label, ptr[0..len] });
    } else {
        std.log.err("lua {s} error: (no message)", .{ctx_label});
    }
    pop(api, state, 1);
}

pub fn luaValueToOwnedString(allocator: std.mem.Allocator, api: Api, state: *State, idx: c_int) ?[]u8 {
    const value_type: LuaType = @fromBackingInt(@intCast(api.value_type(state, idx)));
    if (value_type == .string) {
        var len: usize = 0;
        const ptr = api.to_lstring(state, idx, &len) orelse return null;
        return allocator.dupe(u8, ptr[0..len]) catch null;
    }
    if (value_type == .number) {
        return std.fmt.allocPrint(allocator, "{d}", .{api.to_number(state, idx)}) catch null;
    }
    if (value_type == .boolean) {
        return allocator.dupe(u8, if (api.to_boolean(state, idx) != 0) "true" else "false") catch null;
    }
    if (value_type == .nil_type) {
        return allocator.dupe(u8, "nil") catch null;
    }
    return allocator.dupe(u8, "<non-string lua value>") catch null;
}

pub fn luaErrorToOwnedString(allocator: std.mem.Allocator, api: Api, state: *State) ?[]u8 {
    const message = luaValueToOwnedString(allocator, api, state, -1);
    pop(api, state, 1);
    return message;
}

pub fn pop(api: Api, state: *State, count: c_int) void {
    api.set_top(state, -count - 1);
}

pub fn absoluteIndex(api: Api, state: *State, idx: c_int) c_int {
    if (idx > 0 or idx <= LUA_REGISTRYINDEX) return idx;
    return api.get_top(state) + idx + 1;
}

test {
    _ = @import("lua_bridge/tests.zig");
}
