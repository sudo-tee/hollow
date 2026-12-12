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
const font_discovery = @import("render/font_discovery.zig");
const ghostty = @import("term/ghostty.zig");
const bar = @import("ui/bar.zig");
const shader_validation = @import("render/shaders/validation.zig");
const shadertoy = @import("render/shaders/shadertoy.zig");

extern fn luaL_newstate() callconv(.c) ?*State;
extern fn lua_close(*State) callconv(.c) void;
extern fn luaL_openlibs(*State) callconv(.c) void;
extern fn luaL_loadfile(*State, [*:0]const u8) callconv(.c) c_int;
extern fn luaL_loadbuffer(*State, [*]const u8, usize, [*:0]const u8) callconv(.c) c_int;
extern fn lua_pcall(*State, c_int, c_int, c_int) callconv(.c) c_int;
extern fn lua_gettop(*State) callconv(.c) c_int;
extern fn lua_checkstack(*State, c_int) callconv(.c) c_int;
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
extern fn lua_touserdata(*State, c_int) callconv(.c) ?*anyopaque;
extern fn lua_type(*State, c_int) callconv(.c) c_int;
extern fn lua_next(*State, c_int) callconv(.c) c_int;
extern fn luaL_ref(*State, c_int) callconv(.c) c_int;
extern fn lua_rawgeti(*State, c_int, c_int) callconv(.c) void;
extern fn luaL_unref(*State, c_int, c_int) callconv(.c) void;
extern fn luaL_error(*State, [*:0]const u8, ...) callconv(.c) c_int;
extern fn lua_error(*State) callconv(.c) c_int;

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

const LuaModule = struct {
    name: []const u8,
    source: [:0]const u8,
    project_path: ?[]const u8 = null,
};

const RuntimeLuaSources = struct {
    root_dir: []u8,

    fn deinit(self: *RuntimeLuaSources, allocator: std.mem.Allocator) void {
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

fn luaModuleName(comptime path: []const u8) []const u8 {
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

fn bundledEntrypointId(comptime path: []const u8) ?[]const u8 {
    return comptime blk: {
        if (!std.mem.startsWith(u8, path, "plugins/")) break :blk null;
        const rest = path["plugins/".len..];
        const slash = std.mem.indexOfScalar(u8, rest, '/') orelse break :blk null;
        const id = rest[0..slash];
        if (std.mem.eql(u8, rest[slash + 1 ..], std.fmt.comptimePrint("lua/{s}/init.lua", .{id}))) break :blk id;
        break :blk null;
    };
}

fn isBundledAutoload(comptime id: []const u8, comptime path: []const u8) bool {
    return comptime blk: {
        const prefix = std.fmt.comptimePrint("plugins/{s}/hollow_plugin/", .{id});
        if (!std.mem.startsWith(u8, path, prefix) or !std.mem.endsWith(u8, path, ".lua")) break :blk false;
        break :blk std.mem.indexOfScalar(u8, path[prefix.len..], '/') == null;
    };
}

test "bundled plugin modules use reserved names without entrypoint aliases" {
    try std.testing.expectEqualStrings(
        "hollow.bundled.activity_center.activity_center",
        luaModuleName("plugins/activity_center/lua/activity_center/init.lua"),
    );
    try std.testing.expectEqualStrings(
        "hollow.bundled.sample.lib.deep",
        luaModuleName("plugins/sample/lua/lib/deep.lua"),
    );
    try std.testing.expectEqualStrings("sample", bundledEntrypointId("plugins/sample/lua/sample/init.lua").?);
    try std.testing.expect(isBundledAutoload("sample", "plugins/sample/hollow_plugin/start.lua"));
    try std.testing.expect(!isBundledAutoload("sample", "plugins/sample/hollow_plugin/nested/start.lua"));
}

test "bundled manifest exposes modules with disk and embedded sources" {
    const allocator = std.testing.allocator;
    var cfg = config.Config.init(allocator);
    defer cfg.deinit();
    var runtime = try Runtime.initForTests(allocator, &cfg);
    defer runtime.deinit();
    // Exercise the embedded fallback even in a source checkout.
    if (runtime.lua_sources) |*sources| sources.deinit(allocator);
    runtime.context.lua_sources = null;
    runtime.lua_sources = null;
    const entrypoint = "plugins/fixture/lua/fixture/init.lua";
    try runtime.preloadLuaModule(.{
        .name = "hollow.bundled.fixture.fixture",
        .source = "return { value = 42 }",
        .project_path = entrypoint,
    });
    try runtime.preloadLuaModule(.{
        .name = "hollow.bundled.fixture.broken",
        .source = "error('fixture module failed')",
    });
    try runtime.runString("hollow = { plugins = {} }");
    try runtime.installBundledManifest(&.{
        "plugins/fixture/hollow_plugin/start.lua",
        entrypoint,
    });
    try runtime.runString(
        \\local manifest = hollow.plugins._bundled
        \\assert(#manifest == 1)
        \\assert(manifest[1].id == 'fixture')
        \\assert(manifest[1].autoload[1] == 'hollow.bundled.fixture.__autoload.start')
        \\assert(require(manifest[1].module).value == 42)
        \\local ok, err = pcall(require, "hollow.bundled.fixture.broken")
        \\assert(not ok and err:find("fixture module failed", 1, true))
    );

    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    try tmp.dir.createDirPath(io.get(), "plugins/fixture/lua/fixture");
    try tmp.dir.writeFile(io.get(), .{ .sub_path = entrypoint, .data = "return { value = 43 }" });
    const root = try tmp.dir.realPathFileAlloc(io.get(), ".", allocator);
    defer allocator.free(root);
    runtime.lua_sources = .{ .root_dir = try std.fs.path.join(allocator, &.{ root, "src", "lua" }) };
    runtime.context.lua_sources = runtime.lua_sources;
    try runtime.runString(
        \\local module = hollow.plugins._bundled[1].module
        \\package.loaded[module] = nil
        \\assert(require(module).value == 43)
    );
}

fn testPackagedLuaRuntime(allocator: std.mem.Allocator, cfg: *config.Config) !Runtime {
    var runtime = try Runtime.initForTests(allocator, cfg);
    errdefer runtime.deinit();
    if (runtime.lua_sources) |*sources| sources.deinit(allocator);
    runtime.context.lua_sources = null;
    runtime.lua_sources = null;
    try runtime.runEmbeddedLuaFile("core.lua", @embedFile("lua/core.lua"), "core.lua");
    try runtime.exposeBundledPlugins();
    return runtime;
}

test "packaged Activity Center honors bundled configuration at boot" {
    const allocator = std.testing.allocator;
    for ([_]bool{ true, false }) |enabled| {
        var cfg = config.Config.init(allocator);
        defer cfg.deinit();
        var runtime = try testPackagedLuaRuntime(allocator, &cfg);
        defer runtime.deinit();
        try runtime.runString(
            \\hollow.action.override("activity_center", function()
            \\  activity_override_called = true
            \\  return true
            \\end)
        );
        if (!enabled) {
            try runtime.runString("hollow.plugins.setup({ bundled = { activity_center = { enabled = false } } })");
        }
        try runtime.runString(
            \\hollow.plugins._finalize()
            \\assert(type(hollow.activity.list) == "function")
            \\for _, plugin in ipairs(hollow.plugins.list()) do
            \\  if plugin.id == "activity_center" then
            \\    activity_status = plugin.status
            \\    activity_error = plugin.error
            \\  end
            \\end
        );
        if (enabled) {
            try runtime.runString(
                \\assert(activity_status == "loaded", activity_error or activity_status)
                \\assert(type(hollow.ui.activity.open) == "function")
                \\hollow.action.activity_center()
                \\assert(activity_override_called)
                \\assert(hollow.keymap.get("<C-S-.>") == "activity_center")
                \\local tools = require("hollow.ui.widgets.lua_repl.tools")
                \\local name = "hollow.ui.activity.open"
                \\assert(tools.hint(name, #name, _G, name):find("HollowUiActivityOptions", 1, true))
                \\assert(type(hollow.ui.activity.open()) == "table")
            );
        } else {
            try runtime.runString(
                \\assert(activity_status == "disabled")
                \\assert(hollow.ui.activity == nil)
                \\assert(hollow.action.activity_center == nil)
                \\assert(hollow.keymap.get("<C-S-.>") == nil)
            );
        }
    }
}

test "packaged Workspace Switcher preserves configuration and has a disabled fallback" {
    const allocator = std.testing.allocator;
    for ([_]bool{ true, false }) |enabled| {
        var cfg = config.Config.init(allocator);
        defer cfg.deinit();
        var runtime = try testPackagedLuaRuntime(allocator, &cfg);
        defer runtime.deinit();
        try runtime.runString(
            \\hollow.ui.workspace.configure({
            \\  known_workspaces = function() return { { name = "configured", cwd = "/tmp" } } end,
            \\})
        );
        if (!enabled) {
            try runtime.runString("hollow.plugins.setup({ bundled = { workspace_switcher = { enabled = false } } })");
        }
        try runtime.runString(
            \\hollow.plugins._finalize()
            \\for _, plugin in ipairs(hollow.plugins.list()) do
            \\  if plugin.id == "workspace_switcher" then
            \\    switcher = plugin
            \\  end
            \\end
            \\assert(type(hollow.action.workspace_switcher) == "function")
            \\assert(type(hollow.action.create_workspace) == "function")
            \\assert(type(hollow.ui.activity.open) == "function")
            \\assert(hollow.keymap.get("<C-S-p>") == "workspace_switcher")
        );
        if (enabled) {
            try runtime.runString(
                \\assert(switcher and switcher.status == "loaded", switcher and switcher.error)
                \\assert(hollow.ui.workspace.known_workspaces()[1].name == "configured")
            );
        } else {
            try runtime.runString(
                \\assert(switcher and switcher.status == "disabled")
                \\assert(hollow.ui.workspace.topbar_button() == nil)
                \\hollow.action.workspace_switcher()
                \\assert(hollow.ui.overlay.depth() == 1)
            );
        }
    }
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
const LUA_REGISTRYINDEX: c_int = -10000;
const LUA_ENVIRONINDEX: c_int = -10001;
const LUA_GLOBALSINDEX: c_int = -10002;
const LUA_NOREF: c_int = -1;

fn luaFunctionFieldRef(api: Api, state: *State, table_idx: c_int, field: []const u8) c_int {
    const field_name = std.heap.page_allocator.dupeSentinel(u8, field, 0) catch return LUA_NOREF;
    defer std.heap.page_allocator.free(field_name);
    api.get_field(state, table_idx, field_name);
    defer pop(api, state, 1);
    if (@as(LuaType, @fromBackingInt(@intCast(api.value_type(state, -1)))) != .function) return LUA_NOREF;
    api.push_value(state, -1);
    return api.ref(state, LUA_REGISTRYINDEX);
}

const WslDistroCache = struct {
    mutex: io.Mutex = .{},
    distros: std.ArrayListUnmanaged([]u8) = .empty,
    loading: bool = false,
    loaded: bool = false,

    fn ensureStarted(self: *WslDistroCache) void {
        if (!platform.isWindows()) return;

        self.mutex.lock();
        if (self.loading or self.loaded) {
            self.mutex.unlock();
            return;
        }
        self.loading = true;
        self.mutex.unlock();

        const thread = std.Thread.spawn(.{}, loadWslDistrosThread, .{self}) catch {
            self.mutex.lock();
            self.loading = false;
            self.mutex.unlock();
            return;
        };
        thread.detach();
    }

    fn snapshotToLua(self: *WslDistroCache, state: *State, api: Api) void {
        self.mutex.lock();
        defer self.mutex.unlock();

        api.create_table(state, 0, @intCast(self.distros.items.len));
        for (self.distros.items, 0..) |distro, index| {
            const zdistro = std.heap.page_allocator.dupeSentinel(u8, distro, 0) catch continue;
            defer std.heap.page_allocator.free(zdistro);
            api.push_string(state, zdistro);
            api.rawseti(state, -2, @intCast(index + 1));
        }
    }
};

var wsl_distro_cache = WslDistroCache{};

fn parseWslDistroList(allocator: std.mem.Allocator, stdout: []const u8) !std.ArrayListUnmanaged([]u8) {
    var utf8_stdout = stdout;
    var decoded_utf8: ?[]u8 = null;
    defer if (decoded_utf8) |owned| allocator.free(owned);

    if (stdout.len % 2 == 0) {
        var null_count: usize = 0;
        for (stdout) |b| {
            if (b == 0) null_count += 1;
        }
        if (null_count > stdout.len / 4) {
            const wide = try allocator.alloc(u16, stdout.len / 2);
            defer allocator.free(wide);
            for (wide, 0..) |*code_unit, index| {
                const lo = @as(u16, stdout[index * 2]);
                const hi = @as(u16, stdout[index * 2 + 1]) << 8;
                code_unit.* = lo | hi;
            }
            decoded_utf8 = try std.unicode.utf16LeToUtf8Alloc(allocator, wide);
            utf8_stdout = decoded_utf8.?;
        }
    }

    var distros: std.ArrayListUnmanaged([]u8) = .empty;
    errdefer {
        for (distros.items) |distro| allocator.free(distro);
        distros.deinit(allocator);
    }

    var iter = std.mem.splitSequence(u8, utf8_stdout, "\n");
    while (iter.next()) |line| {
        const trimmed = std.mem.trim(u8, line, " \r\t");
        if (trimmed.len == 0) continue;
        try distros.append(allocator, try allocator.dupe(u8, trimmed));
    }

    return distros;
}

fn loadWslDistrosThread(cache: *WslDistroCache) void {
    const allocator = std.heap.page_allocator;
    const result = runChildProcess(allocator, &.{ "wsl.exe", "-l", "-q" }, null, .{ .hide_window = true }) catch |err| {
        std.log.warn("lua: list_wsl_distros failed err={s}", .{@errorName(err)});
        cache.mutex.lock();
        cache.loading = false;
        cache.loaded = true;
        cache.mutex.unlock();
        return;
    };
    defer allocator.free(result.stdout);
    defer allocator.free(result.stderr);

    const success = switch (result.term) {
        .exited => |code| code == 0,
        else => false,
    };
    if (!success) {
        std.log.warn("lua: list_wsl_distros exited unsuccessfully", .{});
        cache.mutex.lock();
        cache.loading = false;
        cache.loaded = true;
        cache.mutex.unlock();
        return;
    }

    const distros = parseWslDistroList(allocator, result.stdout) catch |err| {
        std.log.warn("lua: parse_wsl_distros failed err={s}", .{@errorName(err)});
        cache.mutex.lock();
        cache.loading = false;
        cache.loaded = true;
        cache.mutex.unlock();
        return;
    };

    cache.mutex.lock();
    defer cache.mutex.unlock();
    for (cache.distros.items) |distro| allocator.free(distro);
    cache.distros.deinit(allocator);
    cache.distros = distros;
    cache.loading = false;
    cache.loaded = true;
}

fn luaValueToJson(allocator: std.mem.Allocator, api: Api, state: *State, idx: c_int) anyerror!std.json.Value {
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

fn luaTableToJson(allocator: std.mem.Allocator, api: Api, state: *State, table_idx: c_int) anyerror!std.json.Value {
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

fn pushJsonValue(allocator: std.mem.Allocator, api: Api, state: *State, value: std.json.Value) !void {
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

fn luaUpvalueIndex(i: c_int) c_int {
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

fn deinitJsonValue(allocator: std.mem.Allocator, value: std.json.Value) void {
    switch (value) {
        .number_string => |v| allocator.free(v),
        .string => |v| allocator.free(v),
        .array => |arr| {
            for (arr.items) |item| deinitJsonValue(allocator, item);
            var owned = arr;
            owned.deinit();
        },
        .object => |obj| {
            var owned = obj;
            var it = owned.iterator();
            while (it.next()) |entry| {
                allocator.free(entry.key_ptr.*);
                deinitJsonValue(allocator, entry.value_ptr.*);
            }
            owned.deinit(allocator);
        },
        else => {},
    }
}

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

const ChildRunOptions = struct {
    hide_window: bool = true,
};

fn runChildProcess(allocator: std.mem.Allocator, argv: []const []const u8, cwd: ?[]const u8, opts: ChildRunOptions) !std.process.RunResult {
    return std.process.run(allocator, io.get(), .{
        .argv = argv,
        .cwd = if (cwd) |path| .{ .path = path } else .inherit,
        .create_no_window = opts.hide_window,
        .stdout_limit = .limited(50 * 1024),
        .stderr_limit = .limited(50 * 1024),
    });
}

fn luaChildRunOptions(api: Api, state: *State, idx: c_int) ChildRunOptions {
    const abs_idx = absoluteIndex(api, state, idx);
    if (@as(LuaType, @fromBackingInt(@intCast(api.value_type(state, abs_idx)))) != .table) return .{};

    var opts = ChildRunOptions{};
    api.get_field(state, abs_idx, "hide_window");
    opts.hide_window = api.to_boolean(state, -1) != 0;
    pop(api, state, 1);
    return opts;
}

fn childRunResultToLua(state: *State, api: Api, result: std.process.RunResult, err_label: [*:0]const u8) c_int {
    defer std.heap.page_allocator.free(result.stdout);
    defer std.heap.page_allocator.free(result.stderr);

    const success = switch (result.term) {
        .exited => |code| code == 0,
        else => false,
    };

    const zstdout = std.heap.page_allocator.dupeSentinel(u8, result.stdout, 0) catch return api.raise_error(state, err_label);
    defer std.heap.page_allocator.free(zstdout);
    const zstderr = std.heap.page_allocator.dupeSentinel(u8, result.stderr, 0) catch return api.raise_error(state, err_label);
    defer std.heap.page_allocator.free(zstderr);

    api.push_boolean(state, if (success) 1 else 0);
    api.push_string(state, zstdout);
    api.push_string(state, zstderr);
    return 3;
}

var next_runtime_generation: std.atomic.Value(u64) = .init(1);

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

    fn initWithDiscovery(allocator: std.mem.Allocator, cfg: *config.Config, discover_platform: bool) !Runtime {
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

        if (discover_platform) wsl_distro_cache.ensureStarted();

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

    fn drainExpiredTimedCallbacks(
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
        const api = self.context.api;

        api.create_table(self.state, 0, 64);

        api.push_light_userdata(self.state, self.context);
        api.push_cclosure(self.state, l_set_config, 1);
        api.set_field(self.state, -2, "set_config");

        api.push_light_userdata(self.state, self.context);
        api.push_cclosure(self.state, l_list_wsl_distros, 1);
        api.set_field(self.state, -2, "list_wsl_distros");

        api.push_light_userdata(self.state, self.context);
        api.push_cclosure(self.state, l_log, 1);
        api.set_field(self.state, -2, "log");

        api.push_light_userdata(self.state, self.context);
        api.push_cclosure(self.state, l_strftime, 1);
        api.set_field(self.state, -2, "strftime");

        api.push_light_userdata(self.state, self.context);
        api.push_cclosure(self.state, l_read_dir, 1);
        api.set_field(self.state, -2, "read_dir");

        api.push_light_userdata(self.state, self.context);
        api.push_cclosure(self.state, l_data_dir, 1);
        api.set_field(self.state, -2, "data_dir");

        api.push_light_userdata(self.state, self.context);
        api.push_cclosure(self.state, l_glob, 1);
        api.set_field(self.state, -2, "glob");

        api.push_light_userdata(self.state, self.context);
        api.push_cclosure(self.state, l_is_dir, 1);
        api.set_field(self.state, -2, "is_dir");

        api.push_light_userdata(self.state, self.context);
        api.push_cclosure(self.state, l_mkdir_p, 1);
        api.set_field(self.state, -2, "mkdir_p");

        api.push_light_userdata(self.state, self.context);
        api.push_cclosure(self.state, l_read_file, 1);
        api.set_field(self.state, -2, "read_file");

        api.push_light_userdata(self.state, self.context);
        api.push_cclosure(self.state, l_shader_validate, 1);
        api.set_field(self.state, -2, "shader_validate");

        api.push_light_userdata(self.state, self.context);
        api.push_cclosure(self.state, l_write_file, 1);
        api.set_field(self.state, -2, "write_file");

        api.push_light_userdata(self.state, self.context);
        api.push_cclosure(self.state, l_path_exists, 1);
        api.set_field(self.state, -2, "path_exists");

        api.push_light_userdata(self.state, self.context);
        api.push_cclosure(self.state, l_default_config_path, 1);
        api.set_field(self.state, -2, "default_config_path");

        api.push_light_userdata(self.state, self.context);
        api.push_cclosure(self.state, l_json_encode, 1);
        api.set_field(self.state, -2, "json_encode");

        api.push_light_userdata(self.state, self.context);
        api.push_cclosure(self.state, l_json_decode, 1);
        api.set_field(self.state, -2, "json_decode");

        api.push_light_userdata(self.state, self.context);
        api.push_cclosure(self.state, l_list_fonts, 1);
        api.set_field(self.state, -2, "list_fonts");

        api.push_light_userdata(self.state, self.context);
        api.push_cclosure(self.state, l_run_child_process, 1);
        api.set_field(self.state, -2, "run_child_process");

        api.push_light_userdata(self.state, self.context);
        api.push_cclosure(self.state, l_process_start, 1);
        api.set_field(self.state, -2, "process_start");
        api.push_light_userdata(self.state, self.context);
        api.push_cclosure(self.state, l_term_job_request, 1);
        api.set_field(self.state, -2, "term_job_request");
        api.push_light_userdata(self.state, self.context);
        api.push_cclosure(self.state, l_term_session_request, 1);
        api.set_field(self.state, -2, "term_session_request");
        api.push_light_userdata(self.state, self.context);
        api.push_cclosure(self.state, l_process_poll, 1);
        api.set_field(self.state, -2, "process_poll");
        api.push_light_userdata(self.state, self.context);
        api.push_cclosure(self.state, l_process_cancel, 1);
        api.set_field(self.state, -2, "process_cancel");

        inline for (.{
            .{ "host_connect", l_host_connect }, .{ "host_status", l_host_status },
            .{ "host_close", l_host_close },     .{ "host_start", l_host_start },
            .{ "host_poll", l_host_poll },       .{ "host_cancel", l_host_cancel },
        }) |entry| {
            api.push_light_userdata(self.state, self.context);
            api.push_cclosure(self.state, entry[1], 1);
            api.set_field(self.state, -2, entry[0]);
        }

        api.push_light_userdata(self.state, self.context);
        api.push_cclosure(self.state, l_run_process, 1);
        api.set_field(self.state, -2, "run_process");

        api.push_light_userdata(self.state, self.context);
        api.push_cclosure(self.state, l_run_domain_process, 1);
        api.set_field(self.state, -2, "run_domain_process");

        api.push_light_userdata(self.state, self.context);
        api.push_cclosure(self.state, l_split_pane, 1);
        api.set_field(self.state, -2, "split_pane");
        api.push_light_userdata(self.state, self.context);
        api.push_cclosure(self.state, l_create_lua_pane, 1);
        api.set_field(self.state, -2, "create_lua_pane");
        api.push_light_userdata(self.state, self.context);
        api.push_cclosure(self.state, l_get_pane_content, 1);
        api.set_field(self.state, -2, "get_pane_content");
        api.push_light_userdata(self.state, self.context);
        api.push_cclosure(self.state, l_invalidate_lua_pane, 1);
        api.set_field(self.state, -2, "invalidate_lua_pane");
        api.push_light_userdata(self.state, self.context);
        api.push_cclosure(self.state, l_title_lua_pane, 1);
        api.set_field(self.state, -2, "title_lua_pane");

        api.push_light_userdata(self.state, self.context);
        api.push_cclosure(self.state, l_toggle_pane_maximized, 1);
        api.set_field(self.state, -2, "toggle_pane_maximized");
        api.push_light_userdata(self.state, self.context);
        api.push_cclosure(self.state, l_restore_pane_layout, 1);
        api.set_field(self.state, -2, "restore_pane_layout");

        api.push_light_userdata(self.state, self.context);
        api.push_cclosure(self.state, l_set_pane_visible, 1);
        api.set_field(self.state, -2, "set_pane_visible");
        api.push_light_userdata(self.state, self.context);
        api.push_cclosure(self.state, l_set_pane_minimized, 1);
        api.set_field(self.state, -2, "set_pane_minimized");

        api.push_light_userdata(self.state, self.context);
        api.push_cclosure(self.state, l_toggle_pane_minimized, 1);
        api.set_field(self.state, -2, "toggle_pane_minimized");
        inline for (.{ .{ l_dock_pane, "dock_pane" }, .{ l_undock_pane, "undock_pane" }, .{ l_get_dock_pane_count, "get_dock_pane_count" }, .{ l_get_dock_pane_id_at, "get_dock_pane_id_at" } }) |entry| {
            api.push_light_userdata(self.state, self.context);
            api.push_cclosure(self.state, entry[0], 1);
            api.set_field(self.state, -2, entry[1]);
        }
        api.push_light_userdata(self.state, self.context);
        api.push_cclosure(self.state, l_activate_session_notice, 1);
        api.set_field(self.state, -2, "activate_session_notice");
        api.push_light_userdata(self.state, self.context);
        api.push_cclosure(self.state, l_session_takeover_action, 1);
        api.set_field(self.state, -2, "session_takeover_action");

        api.push_light_userdata(self.state, self.context);
        api.push_cclosure(self.state, l_set_pane_floating, 1);
        api.set_field(self.state, -2, "set_pane_floating");

        api.push_light_userdata(self.state, self.context);
        api.push_cclosure(self.state, l_toggle_pane_floating, 1);
        api.set_field(self.state, -2, "toggle_pane_floating");

        api.push_light_userdata(self.state, self.context);
        api.push_cclosure(self.state, l_set_floating_pane_bounds, 1);
        api.set_field(self.state, -2, "set_floating_pane_bounds");

        api.push_light_userdata(self.state, self.context);
        api.push_cclosure(self.state, l_set_pane_foreground_process, 1);
        api.set_field(self.state, -2, "set_pane_foreground_process");

        api.push_light_userdata(self.state, self.context);
        api.push_cclosure(self.state, l_move_pane, 1);

        api.set_field(self.state, -2, "move_pane");

        api.push_light_userdata(self.state, self.context);
        api.push_cclosure(self.state, l_new_tab, 1);
        api.set_field(self.state, -2, "new_tab");

        api.push_light_userdata(self.state, self.context);
        api.push_cclosure(self.state, l_close_tab, 1);
        api.set_field(self.state, -2, "close_tab");

        api.push_light_userdata(self.state, self.context);
        api.push_cclosure(self.state, l_close_pane, 1);
        api.set_field(self.state, -2, "close_pane");

        api.push_light_userdata(self.state, self.context);
        api.push_cclosure(self.state, l_next_tab, 1);
        api.set_field(self.state, -2, "next_tab");

        api.push_light_userdata(self.state, self.context);
        api.push_cclosure(self.state, l_prev_tab, 1);
        api.set_field(self.state, -2, "prev_tab");

        api.push_light_userdata(self.state, self.context);
        api.push_cclosure(self.state, l_new_workspace, 1);
        api.set_field(self.state, -2, "new_workspace");
        api.push_light_userdata(self.state, self.context);
        api.push_cclosure(self.state, l_attach_session, 1);
        api.set_field(self.state, -2, "attach_session");

        api.push_light_userdata(self.state, self.context);
        api.push_cclosure(self.state, l_close_workspace, 1);
        api.set_field(self.state, -2, "close_workspace");

        api.push_light_userdata(self.state, self.context);
        api.push_cclosure(self.state, l_next_workspace, 1);
        api.set_field(self.state, -2, "next_workspace");

        api.push_light_userdata(self.state, self.context);
        api.push_cclosure(self.state, l_prev_workspace, 1);
        api.set_field(self.state, -2, "prev_workspace");

        api.push_light_userdata(self.state, self.context);
        api.push_cclosure(self.state, l_focus_pane, 1);
        api.set_field(self.state, -2, "focus_pane");

        api.push_light_userdata(self.state, self.context);
        api.push_cclosure(self.state, l_focus_pane_by_id, 1);
        api.set_field(self.state, -2, "focus_pane_by_id");

        api.push_light_userdata(self.state, self.context);
        api.push_cclosure(self.state, l_resize_pane, 1);
        api.set_field(self.state, -2, "resize_pane");

        api.push_light_userdata(self.state, self.context);
        api.push_cclosure(self.state, l_on_key, 1);
        api.set_field(self.state, -2, "on_key");

        api.push_light_userdata(self.state, self.context);
        api.push_cclosure(self.state, l_on_top_bar, 1);
        api.set_field(self.state, -2, "on_top_bar");

        api.push_light_userdata(self.state, self.context);
        api.push_cclosure(self.state, l_on_workspace_title, 1);
        api.set_field(self.state, -2, "on_workspace_title");

        api.push_light_userdata(self.state, self.context);
        api.push_cclosure(self.state, l_on_status, 1);
        api.set_field(self.state, -2, "on_status");

        api.push_light_userdata(self.state, self.context);
        api.push_cclosure(self.state, l_on_gui_ready, 1);
        api.set_field(self.state, -2, "on_gui_ready");

        api.push_light_userdata(self.state, self.context);
        api.push_cclosure(self.state, l_defer, 1);
        api.set_field(self.state, -2, "defer");

        api.push_light_userdata(self.state, self.context);
        api.push_cclosure(self.state, l_schedule, 1);
        api.set_field(self.state, -2, "schedule");

        api.push_light_userdata(self.state, self.context);
        api.push_cclosure(self.state, l_is_leader_active, 1);
        api.set_field(self.state, -2, "is_leader_active");

        api.push_light_userdata(self.state, self.context);
        api.push_cclosure(self.state, l_set_leader_state, 1);
        api.set_field(self.state, -2, "set_leader_state");

        api.push_light_userdata(self.state, self.context);
        api.push_cclosure(self.state, l_set_bar_cache_state, 1);
        api.set_field(self.state, -2, "set_bar_cache_state");

        api.push_light_userdata(self.state, self.context);
        api.push_cclosure(self.state, l_request_layout_refresh, 1);
        api.set_field(self.state, -2, "request_layout_refresh");

        api.push_light_userdata(self.state, self.context);
        api.push_cclosure(self.state, l_request_redraw, 1);
        api.set_field(self.state, -2, "request_redraw");

        api.push_light_userdata(self.state, self.context);
        api.push_cclosure(self.state, l_play_activity_sound, 1);
        api.set_field(self.state, -2, "play_activity_sound");

        api.push_light_userdata(self.state, self.context);
        api.push_cclosure(self.state, l_request_window_minimize, 1);
        api.set_field(self.state, -2, "request_window_minimize");

        api.push_light_userdata(self.state, self.context);
        api.push_cclosure(self.state, l_request_window_toggle_maximize, 1);
        api.set_field(self.state, -2, "request_window_toggle_maximize");

        api.push_light_userdata(self.state, self.context);
        api.push_cclosure(self.state, l_window_is_maximized, 1);
        api.set_field(self.state, -2, "window_is_maximized");

        api.push_light_userdata(self.state, self.context);
        api.push_cclosure(self.state, l_request_window_close, 1);
        api.set_field(self.state, -2, "request_window_close");

        api.push_light_userdata(self.state, self.context);
        api.push_cclosure(self.state, l_switch_tab, 1);
        api.set_field(self.state, -2, "switch_tab");

        api.push_light_userdata(self.state, self.context);
        api.push_cclosure(self.state, l_switch_workspace, 1);
        api.set_field(self.state, -2, "switch_workspace");

        api.push_light_userdata(self.state, self.context);
        api.push_cclosure(self.state, l_set_workspace_name, 1);
        api.set_field(self.state, -2, "set_workspace_name");

        api.push_light_userdata(self.state, self.context);
        api.push_cclosure(self.state, l_set_workspace_default_cwd, 1);
        api.set_field(self.state, -2, "set_workspace_default_cwd");

        api.push_light_userdata(self.state, self.context);
        api.push_cclosure(self.state, l_get_workspace_id, 1);
        api.set_field(self.state, -2, "get_workspace_id");

        api.push_light_userdata(self.state, self.context);
        api.push_cclosure(self.state, l_get_workspace_name, 1);
        api.set_field(self.state, -2, "get_workspace_name");
        api.push_light_userdata(self.state, self.context);
        api.push_cclosure(self.state, l_get_workspace_session_id, 1);
        api.set_field(self.state, -2, "get_workspace_session_id");
        api.push_light_userdata(self.state, self.context);
        api.push_cclosure(self.state, l_get_workspace_session_host, 1);
        api.set_field(self.state, -2, "get_workspace_session_host");
        api.push_light_userdata(self.state, self.context);
        api.push_cclosure(self.state, l_get_workspace_session_state, 1);
        api.set_field(self.state, -2, "get_workspace_session_state");

        api.push_light_userdata(self.state, self.context);
        api.push_cclosure(self.state, l_get_workspace_tab_count, 1);
        api.set_field(self.state, -2, "get_workspace_tab_count");

        api.push_light_userdata(self.state, self.context);
        api.push_cclosure(self.state, l_get_workspace_tab_id_at, 1);
        api.set_field(self.state, -2, "get_workspace_tab_id_at");

        api.push_light_userdata(self.state, self.context);
        api.push_cclosure(self.state, l_set_tab_title, 1);
        api.set_field(self.state, -2, "set_tab_title");

        api.push_light_userdata(self.state, self.context);
        api.push_cclosure(self.state, l_get_tab_count, 1);
        api.set_field(self.state, -2, "get_tab_count");

        api.push_light_userdata(self.state, self.context);
        api.push_cclosure(self.state, l_get_active_tab_index, 1);
        api.set_field(self.state, -2, "get_active_tab_index");

        api.push_light_userdata(self.state, self.context);
        api.push_cclosure(self.state, l_get_workspace_count, 1);
        api.set_field(self.state, -2, "get_workspace_count");

        api.push_light_userdata(self.state, self.context);
        api.push_cclosure(self.state, l_get_active_workspace_index, 1);
        api.set_field(self.state, -2, "get_active_workspace_index");

        api.push_light_userdata(self.state, self.context);
        api.push_cclosure(self.state, l_get_system_metrics, 1);
        api.set_field(self.state, -2, "get_system_metrics");

        api.push_light_userdata(self.state, self.context);
        api.push_cclosure(self.state, l_copy_selection, 1);
        api.set_field(self.state, -2, "copy_selection");
        api.push_light_userdata(self.state, self.context);
        api.push_cclosure(self.state, l_clipboard_write, 1);
        api.set_field(self.state, -2, "clipboard_write");

        api.push_light_userdata(self.state, self.context);
        api.push_cclosure(self.state, l_clipboard_read, 1);
        api.set_field(self.state, -2, "clipboard_read");

        api.push_light_userdata(self.state, self.context);
        api.push_cclosure(self.state, l_clipboard_read_authorize, 1);
        api.set_field(self.state, -2, "clipboard_read_authorize");

        api.push_light_userdata(self.state, self.context);
        api.push_cclosure(self.state, l_paste_confirm, 1);
        api.set_field(self.state, -2, "paste_confirm");

        api.push_light_userdata(self.state, self.context);
        api.push_cclosure(self.state, l_paste_clipboard, 1);
        api.set_field(self.state, -2, "paste_clipboard");

        api.push_light_userdata(self.state, self.context);
        api.push_cclosure(self.state, l_scroll_active, 1);
        api.set_field(self.state, -2, "scroll_active");

        api.push_light_userdata(self.state, self.context);
        api.push_cclosure(self.state, l_scroll_active_page, 1);
        api.set_field(self.state, -2, "scroll_active_page");

        api.push_light_userdata(self.state, self.context);
        api.push_cclosure(self.state, l_scroll_active_top, 1);
        api.set_field(self.state, -2, "scroll_active_top");

        api.push_light_userdata(self.state, self.context);
        api.push_cclosure(self.state, l_scroll_active_bottom, 1);
        api.set_field(self.state, -2, "scroll_active_bottom");

        api.push_light_userdata(self.state, self.context);
        api.push_cclosure(self.state, l_prompt_jump, 1);
        api.set_field(self.state, -2, "prompt_jump");

        api.push_light_userdata(self.state, self.context);
        api.push_cclosure(self.state, l_copy_mode_enter, 1);
        api.set_field(self.state, -2, "copy_mode_enter");

        api.push_light_userdata(self.state, self.context);
        api.push_cclosure(self.state, l_copy_mode_exit, 1);
        api.set_field(self.state, -2, "copy_mode_exit");

        api.push_light_userdata(self.state, self.context);
        api.push_cclosure(self.state, l_copy_mode_move, 1);
        api.set_field(self.state, -2, "copy_mode_move");

        api.push_light_userdata(self.state, self.context);
        api.push_cclosure(self.state, l_copy_mode_begin_selection, 1);
        api.set_field(self.state, -2, "copy_mode_begin_selection");

        api.push_light_userdata(self.state, self.context);
        api.push_cclosure(self.state, l_copy_mode_clear_selection, 1);
        api.set_field(self.state, -2, "copy_mode_clear_selection");

        api.push_light_userdata(self.state, self.context);
        api.push_cclosure(self.state, l_copy_mode_copy, 1);
        api.set_field(self.state, -2, "copy_mode_copy");

        api.push_light_userdata(self.state, self.context);
        api.push_cclosure(self.state, l_copy_mode_open_search, 1);
        api.set_field(self.state, -2, "copy_mode_open_search");

        api.push_light_userdata(self.state, self.context);
        api.push_cclosure(self.state, l_copy_mode_search_set_query, 1);
        api.set_field(self.state, -2, "copy_mode_search_set_query");

        api.push_light_userdata(self.state, self.context);
        api.push_cclosure(self.state, l_copy_mode_search_next, 1);
        api.set_field(self.state, -2, "copy_mode_search_next");

        api.push_light_userdata(self.state, self.context);
        api.push_cclosure(self.state, l_copy_mode_search_prev, 1);
        api.set_field(self.state, -2, "copy_mode_search_prev");

        api.push_light_userdata(self.state, self.context);
        api.push_cclosure(self.state, l_terminal_find, 1);
        api.set_field(self.state, -2, "terminal_find");

        api.push_light_userdata(self.state, self.context);
        api.push_cclosure(self.state, l_quick_select_start, 1);
        api.set_field(self.state, -2, "quick_select_start");
        api.push_light_userdata(self.state, self.context);
        api.push_cclosure(self.state, l_select_minimized_pane, 1);
        api.set_field(self.state, -2, "select_minimized_pane");

        api.push_light_userdata(self.state, self.context);
        api.push_cclosure(self.state, l_quick_select_handlers, 1);
        api.set_field(self.state, -2, "quick_select_handlers");

        api.push_light_userdata(self.state, self.context);
        api.push_cclosure(self.state, l_link_route_handler, 1);
        api.set_field(self.state, -2, "link_route_handler");

        api.push_light_userdata(self.state, self.context);
        api.push_cclosure(self.state, l_current_tab_id, 1);
        api.set_field(self.state, -2, "current_tab_id");

        api.push_light_userdata(self.state, self.context);
        api.push_cclosure(self.state, l_current_pane_id, 1);
        api.set_field(self.state, -2, "current_pane_id");

        api.push_light_userdata(self.state, self.context);
        api.push_cclosure(self.state, l_get_tab_id_at, 1);
        api.set_field(self.state, -2, "get_tab_id_at");

        api.push_light_userdata(self.state, self.context);
        api.push_cclosure(self.state, l_get_tab_pane_count, 1);
        api.set_field(self.state, -2, "get_tab_pane_count");

        api.push_light_userdata(self.state, self.context);
        api.push_cclosure(self.state, l_get_tab_pane_id_at, 1);
        api.set_field(self.state, -2, "get_tab_pane_id_at");

        api.push_light_userdata(self.state, self.context);
        api.push_cclosure(self.state, l_get_tab_active_pane_id, 1);
        api.set_field(self.state, -2, "get_tab_active_pane_id");

        api.push_light_userdata(self.state, self.context);
        api.push_cclosure(self.state, l_get_tab_index_by_id, 1);
        api.set_field(self.state, -2, "get_tab_index_by_id");

        api.push_light_userdata(self.state, self.context);
        api.push_cclosure(self.state, l_get_pane_pid, 1);
        api.set_field(self.state, -2, "get_pane_pid");

        api.push_light_userdata(self.state, self.context);
        api.push_cclosure(self.state, l_get_pane_title, 1);
        api.set_field(self.state, -2, "get_pane_title");

        api.push_light_userdata(self.state, self.context);
        api.push_cclosure(self.state, l_get_pane_text, 1);
        api.set_field(self.state, -2, "get_pane_text");

        api.push_light_userdata(self.state, self.context);
        api.push_cclosure(self.state, l_get_pane_active_screen, 1);
        api.set_field(self.state, -2, "get_pane_active_screen");

        api.push_light_userdata(self.state, self.context);
        api.push_cclosure(self.state, l_get_pane_cwd, 1);
        api.set_field(self.state, -2, "get_pane_cwd");

        api.push_light_userdata(self.state, self.context);
        api.push_cclosure(self.state, l_get_pane_foreground_process, 1);
        api.set_field(self.state, -2, "get_pane_foreground_process");

        api.push_light_userdata(self.state, self.context);
        api.push_cclosure(self.state, l_get_pane_program_status, 1);
        api.set_field(self.state, -2, "get_pane_program_status");

        api.push_light_userdata(self.state, self.context);
        api.push_cclosure(self.state, l_get_pane_rows, 1);

        api.set_field(self.state, -2, "get_pane_rows");

        api.push_light_userdata(self.state, self.context);
        api.push_cclosure(self.state, l_get_pane_cols, 1);
        api.set_field(self.state, -2, "get_pane_cols");

        api.push_light_userdata(self.state, self.context);
        api.push_cclosure(self.state, l_get_pane_x, 1);
        api.set_field(self.state, -2, "get_pane_x");

        api.push_light_userdata(self.state, self.context);
        api.push_cclosure(self.state, l_get_pane_y, 1);
        api.set_field(self.state, -2, "get_pane_y");

        api.push_light_userdata(self.state, self.context);
        api.push_cclosure(self.state, l_get_pane_width, 1);
        api.set_field(self.state, -2, "get_pane_width");

        api.push_light_userdata(self.state, self.context);
        api.push_cclosure(self.state, l_get_pane_height, 1);
        api.set_field(self.state, -2, "get_pane_height");

        api.push_light_userdata(self.state, self.context);
        api.push_cclosure(self.state, l_get_window_width, 1);
        api.set_field(self.state, -2, "get_window_width");

        api.push_light_userdata(self.state, self.context);
        api.push_cclosure(self.state, l_window_is_focused, 1);
        api.set_field(self.state, -2, "window_is_focused");

        api.push_light_userdata(self.state, self.context);
        api.push_cclosure(self.state, l_get_window_height, 1);
        api.set_field(self.state, -2, "get_window_height");

        api.push_light_userdata(self.state, self.context);
        api.push_cclosure(self.state, l_now_ms, 1);
        api.set_field(self.state, -2, "now_ms");

        api.push_light_userdata(self.state, self.context);
        api.push_cclosure(self.state, l_text_graphemes, 1);
        api.set_field(self.state, -2, "text_graphemes");

        api.push_light_userdata(self.state, self.context);
        api.push_cclosure(self.state, l_pane_is_floating, 1);
        api.set_field(self.state, -2, "pane_is_floating");

        api.push_light_userdata(self.state, self.context);
        api.push_cclosure(self.state, l_pane_is_maximized, 1);
        api.set_field(self.state, -2, "pane_is_maximized");

        api.push_light_userdata(self.state, self.context);
        api.push_cclosure(self.state, l_pane_is_focused, 1);
        api.set_field(self.state, -2, "pane_is_focused");

        api.push_light_userdata(self.state, self.context);
        api.push_cclosure(self.state, l_pane_has_bell, 1);
        api.set_field(self.state, -2, "pane_has_bell");

        api.push_light_userdata(self.state, self.context);
        api.push_cclosure(self.state, l_pane_exists, 1);
        api.set_field(self.state, -2, "pane_exists");
        api.push_light_userdata(self.state, self.context);
        api.push_cclosure(self.state, l_menu_query, 1);
        api.set_field(self.state, -2, "menu_query");
        api.push_light_userdata(self.state, self.context);
        api.push_cclosure(self.state, l_menu_action, 1);
        api.set_field(self.state, -2, "menu_action");
        api.push_light_userdata(self.state, self.context);
        api.push_cclosure(self.state, l_menu_surfaces, 1);
        api.set_field(self.state, -2, "menu_surfaces");

        api.push_light_userdata(self.state, self.context);
        api.push_cclosure(self.state, l_switch_tab_by_id, 1);
        api.set_field(self.state, -2, "switch_tab_by_id");

        api.push_light_userdata(self.state, self.context);
        api.push_cclosure(self.state, l_close_tab_by_id, 1);
        api.set_field(self.state, -2, "close_tab_by_id");

        api.push_light_userdata(self.state, self.context);
        api.push_cclosure(self.state, l_close_pane_by_id, 1);
        api.set_field(self.state, -2, "close_pane_by_id");

        api.push_light_userdata(self.state, self.context);
        api.push_cclosure(self.state, l_respawn_pane, 1);
        api.set_field(self.state, -2, "respawn_pane");

        api.push_light_userdata(self.state, self.context);
        api.push_cclosure(self.state, l_move_tab_to_workspace, 1);
        api.set_field(self.state, -2, "move_tab_to_workspace");

        api.push_light_userdata(self.state, self.context);
        api.push_cclosure(self.state, l_move_pane_to_workspace, 1);
        api.set_field(self.state, -2, "move_pane_to_workspace");

        api.push_light_userdata(self.state, self.context);
        api.push_cclosure(self.state, l_move_pane_to_tab, 1);
        api.set_field(self.state, -2, "move_pane_to_tab");

        api.push_light_userdata(self.state, self.context);
        api.push_cclosure(self.state, l_set_tab_title_by_id, 1);
        api.set_field(self.state, -2, "set_tab_title_by_id");

        api.push_light_userdata(self.state, self.context);
        api.push_cclosure(self.state, l_send_text_to_pane, 1);
        api.set_field(self.state, -2, "send_text_to_pane");

        api.push_light_userdata(self.state, self.context);
        api.push_cclosure(self.state, l_bell_pane, 1);
        api.set_field(self.state, -2, "bell_pane");

        api.push_light_userdata(self.state, self.context);
        api.push_cclosure(self.state, l_send_key_to_pane, 1);
        api.set_field(self.state, -2, "send_key_to_pane");

        api.push_light_userdata(self.state, self.context);
        api.push_cclosure(self.state, l_get_pane_domain, 1);
        api.set_field(self.state, -2, "get_pane_domain");

        api.push_light_userdata(self.state, self.context);
        api.push_cclosure(self.state, l_get_pane_tags, 1);
        api.set_field(self.state, -2, "get_pane_tags");

        api.push_light_userdata(self.state, self.context);
        api.push_cclosure(self.state, l_set_pane_tags, 1);
        api.set_field(self.state, -2, "set_pane_tags");

        api.push_light_userdata(self.state, self.context);
        api.push_cclosure(self.state, l_get_pane_split_direction, 1);
        api.set_field(self.state, -2, "get_pane_split_direction");

        api.push_light_userdata(self.state, self.context);
        api.push_cclosure(self.state, l_get_pane_split_ratio, 1);
        api.set_field(self.state, -2, "get_pane_split_ratio");

        api.push_light_userdata(self.state, self.context);
        api.push_cclosure(self.state, l_send_text, 1);
        api.set_field(self.state, -2, "send_text");

        api.push_light_userdata(self.state, self.context);
        api.push_cclosure(self.state, l_reload_config, 1);
        api.set_field(self.state, -2, "reload_config");

        api.create_table(self.state, 0, 5);
        try pushOwnedString(self.allocator, api, self.state, platform.name());
        api.set_field(self.state, -2, "os");
        api.push_boolean(self.state, if (platform.isWindows()) 1 else 0);
        api.set_field(self.state, -2, "is_windows");
        api.push_boolean(self.state, if (platform.isLinux()) 1 else 0);
        api.set_field(self.state, -2, "is_linux");
        api.push_boolean(self.state, if (platform.isMacos()) 1 else 0);
        api.set_field(self.state, -2, "is_macos");
        try pushOwnedString(self.allocator, api, self.state, platform.defaultShell());
        api.set_field(self.state, -2, "default_shell");
        api.set_field(self.state, -2, "platform");

        api.set_field(self.state, LUA_GLOBALSINDEX, "host_api");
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

    fn installBundledManifest(self: *Runtime, comptime paths: []const []const u8) !void {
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

    fn preloadLuaModule(self: *Runtime, module: LuaModule) !void {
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

const TimedCallback = struct { ref: c_int, expires_at_ms: i64 };

const no_menu_surface = std.math.maxInt(u64);

const BridgeContext = struct {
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

fn pushOwnedString(allocator: std.mem.Allocator, api: Api, state: *State, value: []const u8) !void {
    const zvalue = try allocator.dupeSentinel(u8, value, 0);
    defer allocator.free(zvalue);
    api.push_string(state, zvalue);
}

fn pushFileDropPayload(allocator: std.mem.Allocator, api: Api, state: *State, paths: []const []const u8, pane_id: usize, x: f32, y: f32, text: []const u8) !void {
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

fn pushBuiltInPayload(allocator: std.mem.Allocator, api: Api, state: *State, payload: BuiltInPayload) !void {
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

fn bridgeContext(state: *State) *BridgeContext {
    const ptr = lua_touserdata(state, luaUpvalueIndex(1)) orelse @panic("missing bridge context");
    // Coroutines have distinct lua_State pointers but share closure upvalues
    // and the registry with their owning runtime.
    return @ptrCast(@alignCast(ptr));
}

fn l_list_wsl_distros(state: *State) callconv(.c) c_int {
    const ctx = bridgeContext(state);
    const api = ctx.api;

    wsl_distro_cache.ensureStarted();
    wsl_distro_cache.snapshotToLua(state, api);
    return 1;
}

fn l_log(state: *State) callconv(.c) c_int {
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

fn l_strftime(state: *State) callconv(.c) c_int {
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

fn l_read_dir(state: *State) callconv(.c) c_int {
    const ctx = bridgeContext(state);
    const api = ctx.api;

    if (@as(LuaType, @fromBackingInt(@intCast(api.value_type(state, 1)))) != .string) {
        return api.raise_error(state, "read_dir expects a string path");
    }

    var path_len: usize = 0;
    const path_ptr = api.to_lstring(state, 1, &path_len) orelse {
        return api.raise_error(state, "read_dir expects a string path");
    };
    const path = path_ptr[0..path_len];

    var dir = std.Io.Dir.openDirAbsolute(io.get(), path, .{ .iterate = true }) catch |err| {
        std.log.warn("lua: read_dir failed path={s} err={s}", .{ path, @errorName(err) });
        return api.raise_error(state, "read_dir failed");
    };
    defer dir.close(io.get());

    api.create_table(state, 0, 0);
    var it = dir.iterate();
    var index: c_int = 1;
    while (true) {
        const entry = it.next(io.get()) catch |err| {
            std.log.warn("lua: read_dir iterate failed path={s} err={s}", .{ path, @errorName(err) });
            return api.raise_error(state, "read_dir failed");
        };
        const item = entry orelse break;
        if (std.mem.eql(u8, item.name, ".") or std.mem.eql(u8, item.name, "..")) continue;

        const joined = std.fs.path.join(std.heap.page_allocator, &.{ path, item.name }) catch {
            return api.raise_error(state, "read_dir failed");
        };
        defer std.heap.page_allocator.free(joined);

        const zjoined = std.heap.page_allocator.dupeSentinel(u8, joined, 0) catch {
            return api.raise_error(state, "read_dir failed");
        };
        defer std.heap.page_allocator.free(zjoined);

        api.push_string(state, zjoined);
        api.rawseti(state, -2, index);
        index += 1;
    }

    return 1;
}

fn l_data_dir(state: *State) callconv(.c) c_int {
    const ctx = bridgeContext(state);
    const api = ctx.api;
    const path = platform.userDataDir(std.heap.page_allocator) catch {
        return api.raise_error(state, "data_dir failed");
    };
    defer std.heap.page_allocator.free(path);
    api.push_lstring(state, path.ptr, path.len);
    return 1;
}

fn wildcardMatch(pattern: []const u8, text: []const u8) bool {
    var pattern_index: usize = 0;
    var text_index: usize = 0;
    var star_index: ?usize = null;
    var match_index: usize = 0;

    while (text_index < text.len) {
        if (pattern_index < pattern.len and pattern[pattern_index] == text[text_index]) {
            pattern_index += 1;
            text_index += 1;
            continue;
        }

        if (pattern_index < pattern.len and pattern[pattern_index] == '*') {
            star_index = pattern_index;
            pattern_index += 1;
            match_index = text_index;
            continue;
        }

        if (star_index) |star| {
            pattern_index = star + 1;
            match_index += 1;
            text_index = match_index;
            continue;
        }

        return false;
    }

    while (pattern_index < pattern.len and pattern[pattern_index] == '*') {
        pattern_index += 1;
    }

    return pattern_index == pattern.len;
}

fn l_glob(state: *State) callconv(.c) c_int {
    const ctx = bridgeContext(state);
    const api = ctx.api;

    if (@as(LuaType, @fromBackingInt(@intCast(api.value_type(state, 1)))) != .string) {
        return api.raise_error(state, "glob expects a string pattern");
    }

    var pattern_len: usize = 0;
    const pattern_ptr = api.to_lstring(state, 1, &pattern_len) orelse {
        return api.raise_error(state, "glob expects a string pattern");
    };
    const pattern = pattern_ptr[0..pattern_len];
    const dir_path = std.fs.path.dirname(pattern) orelse pattern;
    const name_pattern = std.fs.path.basename(pattern);

    const dir_result = if (std.fs.path.isAbsolute(dir_path))
        std.Io.Dir.openDirAbsolute(io.get(), dir_path, .{ .iterate = true })
    else
        std.Io.Dir.cwd().openDir(io.get(), dir_path, .{ .iterate = true });

    var dir = dir_result catch |err| switch (err) {
        error.FileNotFound, error.NotDir => {
            api.create_table(state, 0, 0);
            return 1;
        },
        else => {
            std.log.warn("lua: glob failed pattern={s} err={s}", .{ pattern, @errorName(err) });
            return api.raise_error(state, "glob failed");
        },
    };
    defer dir.close(io.get());

    api.create_table(state, 0, 0);
    var iter = dir.iterate();
    var index: c_int = 1;
    while (true) {
        const entry = iter.next(io.get()) catch |err| {
            std.log.warn("lua: glob iterate failed pattern={s} err={s}", .{ pattern, @errorName(err) });
            return api.raise_error(state, "glob failed");
        };
        const item = entry orelse break;
        if (!wildcardMatch(name_pattern, item.name)) continue;

        const joined = std.fs.path.join(std.heap.page_allocator, &.{ dir_path, item.name }) catch {
            return api.raise_error(state, "glob failed");
        };
        defer std.heap.page_allocator.free(joined);

        const zjoined = std.heap.page_allocator.dupeSentinel(u8, joined, 0) catch {
            return api.raise_error(state, "glob failed");
        };
        defer std.heap.page_allocator.free(zjoined);

        api.push_string(state, zjoined);
        api.rawseti(state, -2, index);
        index += 1;
    }

    return 1;
}

fn l_is_dir(state: *State) callconv(.c) c_int {
    const ctx = bridgeContext(state);
    const api = ctx.api;

    if (@as(LuaType, @fromBackingInt(@intCast(api.value_type(state, 1)))) != .string) {
        return api.raise_error(state, "is_dir expects a string path");
    }

    var path_len: usize = 0;
    const path_ptr = api.to_lstring(state, 1, &path_len) orelse {
        return api.raise_error(state, "is_dir expects a string path");
    };
    const path = path_ptr[0..path_len];

    const dir_result = if (std.fs.path.isAbsolute(path))
        std.Io.Dir.openDirAbsolute(io.get(), path, .{})
    else
        std.Io.Dir.cwd().openDir(io.get(), path, .{});

    var dir = dir_result catch {
        api.push_boolean(state, 0);
        return 1;
    };
    dir.close(io.get());

    api.push_boolean(state, 1);
    return 1;
}

fn makePathAbsolute(path: []const u8) !void {
    if (path.len == 0) return;

    const separator: u8 = if (std.mem.indexOfScalar(u8, path, '\\') != null) '\\' else '/';
    var root_len: usize = 0;
    if (path.len >= 3 and std.ascii.isAlphabetic(path[0]) and path[1] == ':' and (path[2] == '\\' or path[2] == '/')) {
        root_len = 3;
    } else if (path[0] == '/' or path[0] == '\\') {
        root_len = 1;
    } else {
        return std.Io.Dir.cwd().createDirPath(io.get(), path);
    }

    var current = std.ArrayList(u8).empty;
    defer current.deinit(std.heap.page_allocator);
    try current.appendSlice(std.heap.page_allocator, path[0..root_len]);

    var iter = std.mem.tokenizeAny(u8, path[root_len..], "/\\");
    while (iter.next()) |part| {
        if (part.len == 0) continue;
        if (current.items.len > 0 and current.items[current.items.len - 1] != separator) {
            try current.append(std.heap.page_allocator, separator);
        }
        try current.appendSlice(std.heap.page_allocator, part);
        std.Io.Dir.createDirAbsolute(io.get(), current.items, .default_dir) catch |err| {
            if (err != error.PathAlreadyExists) return err;
        };
    }
}

fn l_mkdir_p(state: *State) callconv(.c) c_int {
    const ctx = bridgeContext(state);
    const api = ctx.api;

    if (@as(LuaType, @fromBackingInt(@intCast(api.value_type(state, 1)))) != .string) {
        return api.raise_error(state, "mkdir_p expects a string path");
    }

    var path_len: usize = 0;
    const path_ptr = api.to_lstring(state, 1, &path_len) orelse {
        return api.raise_error(state, "mkdir_p expects a string path");
    };
    const path = path_ptr[0..path_len];

    if (std.fs.path.isAbsolute(path)) {
        makePathAbsolute(path) catch |err| {
            std.log.warn("lua: mkdir_p failed path={s} err={s}", .{ path, @errorName(err) });
            return api.raise_error(state, "mkdir_p failed");
        };
    } else {
        std.Io.Dir.cwd().createDirPath(io.get(), path) catch |err| {
            std.log.warn("lua: mkdir_p failed path={s} err={s}", .{ path, @errorName(err) });
            return api.raise_error(state, "mkdir_p failed");
        };
    }

    return 0;
}

fn l_read_file(state: *State) callconv(.c) c_int {
    const ctx = bridgeContext(state);
    const api = ctx.api;

    if (@as(LuaType, @fromBackingInt(@intCast(api.value_type(state, 1)))) != .string) {
        return api.raise_error(state, "read_file expects a string path");
    }

    var path_len: usize = 0;
    const path_ptr = api.to_lstring(state, 1, &path_len) orelse {
        return api.raise_error(state, "read_file expects a string path");
    };
    const path = path_ptr[0..path_len];

    const bytes = std.Io.Dir.cwd().readFileAlloc(io.get(), path, std.heap.page_allocator, .limited(16 * 1024 * 1024)) catch |err| {
        std.log.warn("lua: read_file failed path={s} err={s}", .{ path, @errorName(err) });
        return api.raise_error(state, "read_file failed");
    };
    defer std.heap.page_allocator.free(bytes);

    api.push_lstring(state, bytes.ptr, bytes.len);
    return 1;
}

fn l_shader_validate(state: *State) callconv(.c) c_int {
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

fn l_write_file(state: *State) callconv(.c) c_int {
    const ctx = bridgeContext(state);
    const api = ctx.api;

    if (@as(LuaType, @fromBackingInt(@intCast(api.value_type(state, 1)))) != .string) {
        return api.raise_error(state, "write_file expects a string path");
    }
    if (@as(LuaType, @fromBackingInt(@intCast(api.value_type(state, 2)))) != .string) {
        return api.raise_error(state, "write_file expects string contents");
    }

    var path_len: usize = 0;
    const path_ptr = api.to_lstring(state, 1, &path_len) orelse {
        return api.raise_error(state, "write_file expects a string path");
    };
    const path = path_ptr[0..path_len];

    var contents_len: usize = 0;
    const contents_ptr = api.to_lstring(state, 2, &contents_len) orelse {
        return api.raise_error(state, "write_file expects string contents");
    };
    const contents = contents_ptr[0..contents_len];

    if (std.fs.path.dirname(path)) |dir_path| {
        std.Io.Dir.cwd().createDirPath(io.get(), dir_path) catch |err| {
            std.log.warn("lua: write_file makePath failed path={s} err={s}", .{ path, @errorName(err) });
            return api.raise_error(state, "write_file failed");
        };
    }

    std.Io.Dir.cwd().writeFile(io.get(), .{ .sub_path = path, .data = contents }) catch |err| {
        std.log.warn("lua: write_file failed path={s} err={s}", .{ path, @errorName(err) });
        return api.raise_error(state, "write_file failed");
    };

    api.push_boolean(state, 1);
    return 1;
}

fn l_path_exists(state: *State) callconv(.c) c_int {
    const ctx = bridgeContext(state);
    const api = ctx.api;

    if (@as(LuaType, @fromBackingInt(@intCast(api.value_type(state, 1)))) != .string) {
        return api.raise_error(state, "path_exists expects a string path");
    }

    var path_len: usize = 0;
    const path_ptr = api.to_lstring(state, 1, &path_len) orelse {
        return api.raise_error(state, "path_exists expects a string path");
    };
    const path = path_ptr[0..path_len];

    std.Io.Dir.cwd().access(io.get(), path, .{}) catch {
        api.push_boolean(state, 0);
        return 1;
    };

    api.push_boolean(state, 1);
    return 1;
}

fn l_default_config_path(state: *State) callconv(.c) c_int {
    const ctx = bridgeContext(state);
    const api = ctx.api;
    const path = platform.defaultConfigPath(std.heap.page_allocator) catch {
        api.push_nil(state);
        return 1;
    };
    defer std.heap.page_allocator.free(path);
    api.push_lstring(state, path.ptr, path.len);
    return 1;
}

fn l_json_encode(state: *State) callconv(.c) c_int {
    const ctx = bridgeContext(state);
    const api = ctx.api;
    const value = luaValueToJson(std.heap.page_allocator, api, state, 1) catch |err| {
        std.log.warn("lua: json_encode failed err={s}", .{@errorName(err)});
        return api.raise_error(state, "json_encode failed");
    };
    defer deinitJsonValue(std.heap.page_allocator, value);

    var writer: std.Io.Writer.Allocating = .init(std.heap.page_allocator);
    defer writer.deinit();
    std.json.Stringify.value(value, .{ .whitespace = .indent_2 }, &writer.writer) catch {
        return api.raise_error(state, "json_encode failed");
    };
    const written = writer.written();
    api.push_lstring(state, written.ptr, written.len);
    return 1;
}

fn l_json_decode(state: *State) callconv(.c) c_int {
    const ctx = bridgeContext(state);
    const api = ctx.api;

    if (@as(LuaType, @fromBackingInt(@intCast(api.value_type(state, 1)))) != .string) {
        return api.raise_error(state, "json_decode expects a JSON string");
    }

    var text_len: usize = 0;
    const text_ptr = api.to_lstring(state, 1, &text_len) orelse {
        return api.raise_error(state, "json_decode expects a JSON string");
    };
    const text = text_ptr[0..text_len];

    var parsed = std.json.parseFromSlice(std.json.Value, std.heap.page_allocator, text, .{ .ignore_unknown_fields = true }) catch |err| {
        std.log.warn("lua: json_decode failed err={s}", .{@errorName(err)});
        return api.raise_error(state, "json_decode failed");
    };
    defer parsed.deinit();

    pushJsonValue(std.heap.page_allocator, api, state, parsed.value) catch {
        return api.raise_error(state, "json_decode failed");
    };
    return 1;
}

fn l_list_fonts(state: *State) callconv(.c) c_int {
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

/// Copies a `hollow.host.pty` descriptor table into `host`.
fn parsePtyHost(api: Api, state: *State, idx: c_int, arena: std.mem.Allocator, host: *@import("pty/agent.zig").Host, session: bool) !void {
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
        var tuning: @import("pty/agent.zig").Host.Multiplex = .{};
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
        host.path_style = std.meta.stringToEnum(@import("pty/agent.zig").PathStyle, style) orelse return error.InvalidPathStyle;
    }
}

fn windowsSessionPath(path: []const u8) bool {
    return (path.len >= 3 and std.ascii.isAlphabetic(path[0]) and path[1] == ':' and (path[2] == '\\' or path[2] == '/')) or
        std.mem.startsWith(u8, path, "\\\\");
}

/// readTarget requires a process argv. For native sessions, use its agent
/// validator on a temporary descriptor, then discard the placeholder connector.
fn readSessionTarget(api: Api, state: *State, idx: c_int, arena: std.mem.Allocator) !host_lua.Target {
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

fn l_run_child_process(state: *State) callconv(.c) c_int {
    const ctx = bridgeContext(state);
    const api = ctx.api;
    if (@as(LuaType, @fromBackingInt(@intCast(api.value_type(state, 1)))) != .table) {
        return api.raise_error(state, "run_child_process expects an argv table");
    }

    const argv_idx = absoluteIndex(api, state, 1);
    var argv = std.ArrayList([]const u8).empty;
    defer argv.deinit(std.heap.page_allocator);

    var arg_index: c_int = 1;
    while (true) : (arg_index += 1) {
        api.push_number(state, @floatFromInt(arg_index));
        api.get_table(state, argv_idx);
        defer pop(api, state, 1);

        if (@as(LuaType, @fromBackingInt(@intCast(api.value_type(state, -1)))) == .nil_type) break;
        if (@as(LuaType, @fromBackingInt(@intCast(api.value_type(state, -1)))) != .string) {
            return api.raise_error(state, "run_child_process argv items must be strings");
        }

        var item_len: usize = 0;
        const item_ptr = api.to_lstring(state, -1, &item_len) orelse {
            return api.raise_error(state, "run_child_process argv items must be strings");
        };
        argv.append(std.heap.page_allocator, item_ptr[0..item_len]) catch {
            return api.raise_error(state, "run_child_process failed");
        };
    }

    if (argv.items.len == 0) {
        return api.raise_error(state, "run_child_process expects at least one argv item");
    }

    const opts = if (api.get_top(state) >= 2) luaChildRunOptions(api, state, 2) else ChildRunOptions{};

    const result = runChildProcess(std.heap.page_allocator, argv.items, null, opts) catch |err| {
        std.log.warn("lua: run_child_process failed err={s}", .{@errorName(err)});
        api.push_boolean(state, 0);
        api.push_string(state, "");
        const zerr = std.heap.page_allocator.dupeSentinel(u8, @errorName(err), 0) catch return 3;
        defer std.heap.page_allocator.free(zerr);
        api.push_string(state, zerr);
        return 3;
    };
    return childRunResultToLua(state, api, result, "run_child_process failed");
}

fn childExitCode(term: std.process.Child.Term) isize {
    return switch (term) {
        .exited => |code| @intCast(code),
        else => -1,
    };
}

fn l_run_process(state: *State) callconv(.c) c_int {
    const ctx = bridgeContext(state);
    const api = ctx.api;
    if (@as(LuaType, @fromBackingInt(@intCast(api.value_type(state, 1)))) != .string) {
        return api.raise_error(state, "run_process expects a command string");
    }

    var cmd_len: usize = 0;
    const cmd_ptr = api.to_lstring(state, 1, &cmd_len) orelse {
        return api.raise_error(state, "run_process expects a command string");
    };
    const cmd = cmd_ptr[0..cmd_len];

    var argv = std.ArrayList([]const u8).empty;
    defer argv.deinit(std.heap.page_allocator);
    argv.append(std.heap.page_allocator, cmd) catch return api.raise_error(state, "run_process failed");

    if (api.get_top(state) >= 2) {
        if (@as(LuaType, @fromBackingInt(@intCast(api.value_type(state, 2)))) != .table) {
            return api.raise_error(state, "run_process expects an args table");
        }

        const argv_idx = absoluteIndex(api, state, 2);
        var arg_index: c_int = 1;
        while (true) : (arg_index += 1) {
            api.push_number(state, @floatFromInt(arg_index));
            api.get_table(state, argv_idx);
            defer pop(api, state, 1);

            if (@as(LuaType, @fromBackingInt(@intCast(api.value_type(state, -1)))) == .nil_type) break;
            if (@as(LuaType, @fromBackingInt(@intCast(api.value_type(state, -1)))) != .string) {
                return api.raise_error(state, "run_process args must be strings");
            }

            var item_len: usize = 0;
            const item_ptr = api.to_lstring(state, -1, &item_len) orelse {
                return api.raise_error(state, "run_process args must be strings");
            };
            argv.append(std.heap.page_allocator, item_ptr[0..item_len]) catch {
                return api.raise_error(state, "run_process failed");
            };
        }
    }

    const result = runChildProcess(std.heap.page_allocator, argv.items, null, .{}) catch |err| {
        std.log.warn("lua: run_process failed err={s}", .{@errorName(err)});
        api.create_table(state, 0, 3);
        api.push_integer(state, -1);
        api.set_field(state, -2, "code");
        api.push_string(state, "");
        api.set_field(state, -2, "stdout");
        const zerr = std.heap.page_allocator.dupeSentinel(u8, @errorName(err), 0) catch return 1;
        defer std.heap.page_allocator.free(zerr);
        api.push_string(state, zerr);
        api.set_field(state, -2, "stderr");
        return 1;
    };
    defer std.heap.page_allocator.free(result.stdout);
    defer std.heap.page_allocator.free(result.stderr);

    api.create_table(state, 0, 3);
    api.push_integer(state, childExitCode(result.term));
    api.set_field(state, -2, "code");
    api.push_lstring(state, result.stdout.ptr, result.stdout.len);
    api.set_field(state, -2, "stdout");
    api.push_lstring(state, result.stderr.ptr, result.stderr.len);
    api.set_field(state, -2, "stderr");
    return 1;
}

fn l_run_domain_process(state: *State) callconv(.c) c_int {
    const ctx = bridgeContext(state);
    const api = ctx.api;
    if (@as(LuaType, @fromBackingInt(@intCast(api.value_type(state, 1)))) != .string) {
        return api.raise_error(state, "run_domain_process expects a domain string");
    }
    if (@as(LuaType, @fromBackingInt(@intCast(api.value_type(state, 2)))) != .table) {
        return api.raise_error(state, "run_domain_process expects an argv table");
    }

    var domain_len: usize = 0;
    const domain_ptr = api.to_lstring(state, 1, &domain_len) orelse {
        return api.raise_error(state, "run_domain_process expects a domain string");
    };
    const domain = domain_ptr[0..domain_len];

    const argv_idx = absoluteIndex(api, state, 2);
    var args = std.ArrayList([]const u8).empty;
    defer args.deinit(std.heap.page_allocator);

    var arg_index: c_int = 1;
    while (true) : (arg_index += 1) {
        api.push_number(state, @floatFromInt(arg_index));
        api.get_table(state, argv_idx);
        defer pop(api, state, 1);

        if (@as(LuaType, @fromBackingInt(@intCast(api.value_type(state, -1)))) == .nil_type) break;
        if (@as(LuaType, @fromBackingInt(@intCast(api.value_type(state, -1)))) != .string) {
            return api.raise_error(state, "run_domain_process argv items must be strings");
        }

        var item_len: usize = 0;
        const item_ptr = api.to_lstring(state, -1, &item_len) orelse {
            return api.raise_error(state, "run_domain_process argv items must be strings");
        };
        args.append(std.heap.page_allocator, item_ptr[0..item_len]) catch {
            return api.raise_error(state, "run_domain_process failed");
        };
    }

    if (args.items.len == 0) {
        return api.raise_error(state, "run_domain_process expects at least one argv item");
    }

    const shell = ctx.cfg.shellForDomain(domain) catch |err| {
        std.log.warn("lua: run_domain_process unknown shell domain={s} err={s}", .{ domain, @errorName(err) });
        api.push_boolean(state, 0);
        api.push_string(state, "");
        const zerr = std.heap.page_allocator.dupeSentinel(u8, @errorName(err), 0) catch return 3;
        defer std.heap.page_allocator.free(zerr);
        api.push_string(state, zerr);
        return 3;
    };

    const opts = if (api.get_top(state) >= 3) luaChildRunOptions(api, state, 3) else ChildRunOptions{};

    const result = runDomainProcess(shell, ctx.cfg.defaultCwdForDomain(domain), args.items, opts) catch |err| {
        std.log.warn("lua: run_domain_process failed domain={s} err={s}", .{ domain, @errorName(err) });
        api.push_boolean(state, 0);
        api.push_string(state, "");
        const zerr = std.heap.page_allocator.dupeSentinel(u8, @errorName(err), 0) catch return 3;
        defer std.heap.page_allocator.free(zerr);
        api.push_string(state, zerr);
        return 3;
    };
    return childRunResultToLua(state, api, result, "run_domain_process failed");
}

fn runDomainProcess(shell: []const u8, cwd: ?[]const u8, args: []const []const u8, opts: ChildRunOptions) !std.process.RunResult {
    const parsed_shell = try parseCommandString(shell);
    defer freeOwnedArgv(parsed_shell);

    if (parsed_shell.len == 0) return error.InvalidExe;

    const shell_program = parsed_shell[0];
    const shell_name = std.fs.path.basename(shell_program);
    const shell_is_wsl = std.mem.eql(u8, shell_name, "wsl.exe") or std.mem.eql(u8, shell_name, "wsl");
    const wrapped_program = if (shell_is_wsl and parsed_shell.len > 1) std.fs.path.basename(parsed_shell[1]) else "";
    const shell_is_ssh = std.mem.eql(u8, shell_name, "ssh") or std.mem.eql(u8, shell_name, "ssh.exe") or std.mem.eql(u8, wrapped_program, "ssh") or std.mem.eql(u8, wrapped_program, "ssh.exe");
    const command = if (std.mem.eql(u8, shell_name, "cmd.exe") or std.mem.eql(u8, shell_name, "cmd"))
        try cmdCommandFromArgv(args)
    else if (std.mem.eql(u8, shell_name, "pwsh.exe") or std.mem.eql(u8, shell_name, "pwsh") or std.mem.eql(u8, shell_name, "powershell.exe") or std.mem.eql(u8, shell_name, "powershell"))
        try powershellCommandFromArgv(args)
    else if (shell_is_ssh)
        try remoteShellCommandFromArgv(args, cwd)
    else
        try shellCommandFromArgv(args);
    defer std.heap.page_allocator.free(command);

    var argv = std.ArrayList([]const u8).empty;
    defer argv.deinit(std.heap.page_allocator);

    try argv.appendSlice(std.heap.page_allocator, parsed_shell);

    if (shell_is_wsl and shell_is_ssh) {
        try argv.append(std.heap.page_allocator, command);
        return try runChildProcess(std.heap.page_allocator, argv.items, null, opts);
    }

    if (shell_is_wsl) {
        if (cwd) |dir| {
            if (dir.len > 0) {
                try argv.append(std.heap.page_allocator, "--cd");
                try argv.append(std.heap.page_allocator, dir);
            }
        }
        try argv.append(std.heap.page_allocator, "sh");
        try argv.append(std.heap.page_allocator, "-lc");
        try argv.append(std.heap.page_allocator, command);
        return try runChildProcess(std.heap.page_allocator, argv.items, null, opts);
    }

    if (shell_is_ssh) {
        try argv.append(std.heap.page_allocator, "sh");
        try argv.append(std.heap.page_allocator, "-lc");
        try argv.append(std.heap.page_allocator, command);
        return try runChildProcess(std.heap.page_allocator, argv.items, null, opts);
    }

    if (std.mem.eql(u8, shell_name, "pwsh.exe") or std.mem.eql(u8, shell_name, "pwsh") or std.mem.eql(u8, shell_name, "powershell.exe") or std.mem.eql(u8, shell_name, "powershell")) {
        try argv.append(std.heap.page_allocator, "-Command");
        try argv.append(std.heap.page_allocator, command);
    } else if (std.mem.eql(u8, shell_name, "cmd.exe") or std.mem.eql(u8, shell_name, "cmd")) {
        try argv.append(std.heap.page_allocator, "/C");
        try argv.append(std.heap.page_allocator, command);
    } else {
        try argv.append(std.heap.page_allocator, "-lc");
        try argv.append(std.heap.page_allocator, command);
    }

    return try runChildProcess(std.heap.page_allocator, argv.items, if (std.mem.eql(u8, shell_name, "wsl.exe") or std.mem.eql(u8, shell_name, "wsl")) null else cwd, opts);
}

fn parseCommandString(command: []const u8) ![]const []const u8 {
    var parts = std.ArrayList([]const u8).empty;
    errdefer freeOwnedArgv(parts.items);

    var current = std.ArrayList(u8).empty;
    defer current.deinit(std.heap.page_allocator);

    var quote: ?u8 = null;
    var escaped = false;

    for (command) |ch| {
        if (escaped) {
            try current.append(std.heap.page_allocator, ch);
            escaped = false;
            continue;
        }

        if (ch == '\\') {
            escaped = true;
            continue;
        }

        if (quote) |q| {
            if (ch == q) {
                quote = null;
            } else {
                try current.append(std.heap.page_allocator, ch);
            }
            continue;
        }

        if (ch == '\'' or ch == '"') {
            quote = ch;
            continue;
        }

        if (std.ascii.isWhitespace(ch)) {
            if (current.items.len == 0) continue;
            try parts.append(std.heap.page_allocator, try current.toOwnedSlice(std.heap.page_allocator));
            current = std.ArrayList(u8).empty;
            continue;
        }

        try current.append(std.heap.page_allocator, ch);
    }

    if (escaped) try current.append(std.heap.page_allocator, '\\');
    if (quote != null) return error.InvalidCharacter;
    if (current.items.len > 0) {
        try parts.append(std.heap.page_allocator, try current.toOwnedSlice(std.heap.page_allocator));
    }

    return try parts.toOwnedSlice(std.heap.page_allocator);
}

fn freeOwnedArgv(argv: []const []const u8) void {
    for (argv) |item| std.heap.page_allocator.free(item);
    std.heap.page_allocator.free(argv);
}

fn shellCommandFromArgv(args: []const []const u8) ![]u8 {
    var buffer = std.ArrayList(u8).empty;
    errdefer buffer.deinit(std.heap.page_allocator);

    for (args, 0..) |arg, index| {
        if (index != 0) try buffer.append(std.heap.page_allocator, ' ');
        try appendShellQuoted(&buffer, arg);
    }

    return try buffer.toOwnedSlice(std.heap.page_allocator);
}

fn remoteShellCommandFromArgv(args: []const []const u8, cwd: ?[]const u8) ![]u8 {
    const command = try shellCommandFromArgv(args);
    errdefer std.heap.page_allocator.free(command);
    if (cwd) |dir| {
        if (dir.len > 0) {
            const dir_command = try shellCommandFromArgv(&.{ "cd", dir });
            defer std.heap.page_allocator.free(dir_command);
            return try std.fmt.allocPrint(std.heap.page_allocator, "{s} && {s}", .{ dir_command, command });
        }
    }
    return command;
}

fn powershellCommandFromArgv(args: []const []const u8) ![]u8 {
    var buffer = std.ArrayList(u8).empty;
    errdefer buffer.deinit(std.heap.page_allocator);

    for (args, 0..) |arg, index| {
        if (index != 0) try buffer.append(std.heap.page_allocator, ' ');
        try appendPowershellQuoted(&buffer, arg);
    }

    return try buffer.toOwnedSlice(std.heap.page_allocator);
}

fn appendPowershellQuoted(buffer: *std.ArrayList(u8), value: []const u8) !void {
    try buffer.append(std.heap.page_allocator, '\'');
    for (value) |ch| {
        if (ch == '\'') {
            try buffer.appendSlice(std.heap.page_allocator, "''");
        } else {
            try buffer.append(std.heap.page_allocator, ch);
        }
    }
    try buffer.append(std.heap.page_allocator, '\'');
}

fn cmdCommandFromArgv(args: []const []const u8) ![]u8 {
    var buffer = std.ArrayList(u8).empty;
    errdefer buffer.deinit(std.heap.page_allocator);

    for (args, 0..) |arg, index| {
        if (index != 0) try buffer.append(std.heap.page_allocator, ' ');
        try appendCmdQuoted(&buffer, arg);
    }

    return try buffer.toOwnedSlice(std.heap.page_allocator);
}

fn appendCmdQuoted(buffer: *std.ArrayList(u8), value: []const u8) !void {
    const needs_quotes = value.len == 0 or std.mem.indexOfAny(u8, value, " \t\n\"&|<>^()%!") != null;
    if (!needs_quotes) {
        try buffer.appendSlice(std.heap.page_allocator, value);
        return;
    }

    try buffer.append(std.heap.page_allocator, '"');
    for (value) |ch| {
        switch (ch) {
            '"' => try buffer.appendSlice(std.heap.page_allocator, "\\\""),
            '%', '^', '&', '|', '<', '>', '(', ')', '!' => {
                try buffer.append(std.heap.page_allocator, '^');
                try buffer.append(std.heap.page_allocator, ch);
            },
            else => try buffer.append(std.heap.page_allocator, ch),
        }
    }
    try buffer.append(std.heap.page_allocator, '"');
}

fn appendShellQuoted(buffer: *std.ArrayList(u8), value: []const u8) !void {
    try buffer.append(std.heap.page_allocator, '\'');
    for (value) |ch| {
        if (ch == '\'') {
            try buffer.appendSlice(std.heap.page_allocator, "'\\''");
        } else {
            try buffer.append(std.heap.page_allocator, ch);
        }
    }
    try buffer.append(std.heap.page_allocator, '\'');
}

fn monthName(month: u8) []const u8 {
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

fn l_set_config(state: *State) callconv(.c) c_int {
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

fn applyBackgroundTable(cfg: *config.Config, api: Api, state: *State, table_idx: c_int) !void {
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
                if (i > @import("powerline.zig").max_extra_glyphs) return error.ResourceExhausted;
                if (api.value_type(state, -1) != @backingInt(LuaType.string)) return error.InvalidArgument;
                var len: usize = 0;
                const ptr = api.to_lstring(state, -1, &len) orelse return error.InvalidArgument;
                try next.add(ptr[0..len]);
                if (@import("text_width.zig").width(ptr[0..len]) != 1) return error.InvalidArgument;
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

fn luaStringField(api: Api, state: *State, table_idx: c_int, field: [*:0]const u8) ?[]const u8 {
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

fn asInt(comptime T: type, value: f64) !T {
    if (value < 0 or value > @as(f64, @floatFromInt(std.math.maxInt(T)))) {
        return error.OutOfRange;
    }
    return @intFromFloat(value);
}

fn logLuaError(api: Api, state: *State, ctx_label: []const u8) void {
    var len: usize = 0;
    if (api.to_lstring(state, -1, &len)) |ptr| {
        std.log.err("lua {s} error: {s}", .{ ctx_label, ptr[0..len] });
    } else {
        std.log.err("lua {s} error: (no message)", .{ctx_label});
    }
    pop(api, state, 1);
}

fn luaValueToOwnedString(allocator: std.mem.Allocator, api: Api, state: *State, idx: c_int) ?[]u8 {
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

fn luaErrorToOwnedString(allocator: std.mem.Allocator, api: Api, state: *State) ?[]u8 {
    const message = luaValueToOwnedString(allocator, api, state, -1);
    pop(api, state, 1);
    return message;
}

fn parseHexColor(text: []const u8) ?ghostty.ColorRgb {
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

fn parseLabelResult(api: Api, state: *State, out_buf: []u8, fallback: []const u8) bar.Segment {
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

pub fn pop(api: Api, state: *State, count: c_int) void {
    api.set_top(state, -count - 1);
}

pub fn absoluteIndex(api: Api, state: *State, idx: c_int) c_int {
    if (idx > 0 or idx <= LUA_REGISTRYINDEX) return idx;
    return api.get_top(state) + idx + 1;
}

fn luaNonNegativeIntegerField(api: Api, state: *State, table_idx: c_int, field: [:0]const u8) ?usize {
    api.get_field(state, table_idx, field);
    defer pop(api, state, 1);
    if (@as(LuaType, @fromBackingInt(@intCast(api.value_type(state, -1)))) != .number) return null;
    const value = api.to_number(state, -1);
    if (value < 0 or value > @as(f64, @floatFromInt(std.math.maxInt(usize))) or @floor(value) != value) return null;
    return @intFromFloat(value);
}

/// hollow.new_tab([domain|string|opts])
fn l_new_tab(state: *State) callconv(.c) c_int {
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

fn l_close_tab(state: *State) callconv(.c) c_int {
    const ctx = bridgeContext(state);
    if (ctx.app_callbacks) |cbs| cbs.close_tab(cbs.app);
    return 0;
}

fn l_close_pane(state: *State) callconv(.c) c_int {
    const ctx = bridgeContext(state);
    if (ctx.app_callbacks) |cbs| cbs.close_pane(cbs.app);
    return 0;
}

fn l_next_tab(state: *State) callconv(.c) c_int {
    const ctx = bridgeContext(state);
    if (ctx.app_callbacks) |cbs| cbs.next_tab(cbs.app);
    return 0;
}

fn l_prev_tab(state: *State) callconv(.c) c_int {
    const ctx = bridgeContext(state);
    if (ctx.app_callbacks) |cbs| cbs.prev_tab(cbs.app);
    return 0;
}

fn l_new_workspace(state: *State) callconv(.c) c_int {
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

fn l_attach_session(state: *State) callconv(.c) c_int {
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
            const p = @import("agent/session_protocol.zig");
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

fn l_close_workspace(state: *State) callconv(.c) c_int {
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

fn l_get_workspace_id(state: *State) callconv(.c) c_int {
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

fn l_next_workspace(state: *State) callconv(.c) c_int {
    const ctx = bridgeContext(state);
    if (ctx.app_callbacks) |cbs| cbs.next_workspace(cbs.app);
    return 0;
}

fn l_prev_workspace(state: *State) callconv(.c) c_int {
    const ctx = bridgeContext(state);
    if (ctx.app_callbacks) |cbs| cbs.prev_workspace(cbs.app);
    return 0;
}

fn l_schedule(state: *State) callconv(.c) c_int {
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

fn l_defer(state: *State) callconv(.c) c_int {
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

fn luaPaneIdArg(api: Api, state: *State, index: c_int) ?usize {
    if (api.value_type(state, index) != @backingInt(LuaType.number)) return null;
    return paneIdFromLuaNumber(api.to_number(state, index));
}

fn paneIdFromLuaNumber(n: f64) ?usize {
    const max_safe_integer: f64 = 9007199254740991;
    const max_usize: f64 = @floatFromInt(std.math.maxInt(usize));
    if (!std.math.isFinite(n) or n < 1 or n > max_safe_integer or n > max_usize or @floor(n) != n) return null;
    return @intFromFloat(n);
}

test "pane ID conversion rejects invalid Lua numbers" {
    try std.testing.expectEqual(@as(?usize, 101), paneIdFromLuaNumber(101));
    try std.testing.expectEqual(@as(?usize, null), paneIdFromLuaNumber(0));
    try std.testing.expectEqual(@as(?usize, null), paneIdFromLuaNumber(-1));
    try std.testing.expectEqual(@as(?usize, null), paneIdFromLuaNumber(101.5));
    try std.testing.expectEqual(@as(?usize, null), paneIdFromLuaNumber(std.math.nan(f64)));
    try std.testing.expectEqual(@as(?usize, null), paneIdFromLuaNumber(9007199254740992));
}

fn l_create_lua_pane(state: *State) callconv(.c) c_int {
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

fn l_get_pane_content(state: *State) callconv(.c) c_int {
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
        if (lua_checkstack(state, @import("session/layout.zig").max_depth + 2) == 0) return error.OutOfMemory;
        pushFloatingSplitTree(api, state, root);
        api.set_field(state, -2, "floating_tree");
    }
}

fn pushFloatingSplitTree(api: Api, state: *State, node: *const @import("mux.zig").SplitNode) void {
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

fn l_invalidate_lua_pane(state: *State) callconv(.c) c_int {
    const ctx = bridgeContext(state);
    const cbs = ctx.app_callbacks orelse return 0;
    const id = luaPaneIdArg(ctx.api, state, 1) orelse return 0;
    if (cbs.invalidate_lua_pane) |callback| callback(cbs.app, id);
    return 0;
}

fn l_activate_session_notice(state: *State) callconv(.c) c_int {
    const ctx = bridgeContext(state);
    const cbs = ctx.app_callbacks orelse return 0;
    const id = luaPaneIdArg(ctx.api, state, 1) orelse return 0;
    if (cbs.activate_session_notice) |callback| callback(cbs.app, id);
    return 0;
}

fn l_session_takeover_action(state: *State) callconv(.c) c_int {
    const ctx = bridgeContext(state);
    const cbs = ctx.app_callbacks orelse return 0;
    const id = ctx.api.to_number(state, 1);
    if (!std.math.isFinite(id) or id < 0 or id >= @as(f64, @floatFromInt(std.math.maxInt(usize)))) return 0;
    var len: usize = 0;
    const name = (ctx.api.to_lstring(state, 2, &len) orelse return 0)[0..len];
    const action = std.meta.stringToEnum(@import("session/takeover.zig").Action, name) orelse return 0;
    if (cbs.session_takeover_action) |callback| callback(cbs.app, @intFromFloat(id), action);
    return 0;
}

fn l_title_lua_pane(state: *State) callconv(.c) c_int {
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
fn l_split_pane(state: *State) callconv(.c) c_int {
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

fn l_toggle_pane_maximized(state: *State) callconv(.c) c_int {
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

fn l_restore_pane_layout(state: *State) callconv(.c) c_int {
    const ctx = bridgeContext(state);
    const cbs = ctx.app_callbacks orelse return 0;
    const restore = cbs.restore_pane_layout orelse return 0;
    const pane_id = ctx.api.to_number(state, 1);
    if (pane_id > 0 and pane_id <= 9007199254740991 and pane_id == @trunc(pane_id)) {
        restore(cbs.app, @intFromFloat(pane_id));
    }
    return 0;
}

fn l_set_pane_visible(state: *State) callconv(.c) c_int {
    const ctx = bridgeContext(state);
    const api = ctx.api;
    const cbs = ctx.app_callbacks orelse return 0;
    const pane_id = luaPaneIdArg(api, state, 1) orelse return 0;
    if (api.value_type(state, 2) != @backingInt(LuaType.boolean)) return 0;
    const visible = api.to_boolean(state, 2) != 0;
    cbs.set_pane_visible(cbs.app, pane_id, visible);
    return 0;
}

fn l_set_pane_minimized(state: *State) callconv(.c) c_int {
    const ctx = bridgeContext(state);
    const api = ctx.api;
    const cbs = ctx.app_callbacks orelse return 0;
    const callback = cbs.set_pane_minimized orelse return 0;
    const pane_id = luaPaneIdArg(api, state, 1) orelse return 0;
    if (api.value_type(state, 2) != @backingInt(LuaType.boolean)) return 0;
    callback(cbs.app, pane_id, api.to_boolean(state, 2) != 0);
    return 0;
}

fn l_toggle_pane_minimized(state: *State) callconv(.c) c_int {
    const cbs = bridgeContext(state).app_callbacks orelse return 0;
    if (cbs.toggle_pane_minimized) |callback| callback(cbs.app);
    return 0;
}

fn l_dock_pane(state: *State) callconv(.c) c_int {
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

fn l_undock_pane(state: *State) callconv(.c) c_int {
    const ctx = bridgeContext(state);
    const api = ctx.api;
    const cbs = ctx.app_callbacks orelse return 0;
    const callback = cbs.undock_pane orelse return 0;
    const pane_id = luaPaneIdArg(api, state, 1) orelse return 0;
    callback(cbs.app, pane_id);
    return 0;
}

fn l_get_dock_pane_count(state: *State) callconv(.c) c_int {
    const ctx = bridgeContext(state);
    const api = ctx.api;
    const count = if (ctx.app_callbacks) |cbs| if (cbs.get_dock_pane_count) |callback| callback(cbs.app) else 0 else 0;
    api.push_number(state, @floatFromInt(count));
    return 1;
}

fn l_get_dock_pane_id_at(state: *State) callconv(.c) c_int {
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

fn l_set_pane_floating(state: *State) callconv(.c) c_int {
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

fn l_toggle_pane_floating(state: *State) callconv(.c) c_int {
    const cbs = bridgeContext(state).app_callbacks orelse return 0;
    cbs.set_pane_floating(cbs.app, cbs.get_current_pane_id(cbs.app), null);
    return 0;
}

fn l_set_floating_pane_bounds(state: *State) callconv(.c) c_int {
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

fn l_move_pane(state: *State) callconv(.c) c_int {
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
fn l_focus_pane(state: *State) callconv(.c) c_int {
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
fn l_resize_pane(state: *State) callconv(.c) c_int {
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

/// hollow.on_top_bar(fn(index, is_active, is_hovered, hover_close, fallback_title) -> string|nil)
fn l_on_top_bar(state: *State) callconv(.c) c_int {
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
fn l_on_workspace_title(state: *State) callconv(.c) c_int {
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
fn l_on_gui_ready(state: *State) callconv(.c) c_int {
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
fn l_on_status(state: *State) callconv(.c) c_int {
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

/// hollow.switch_tab(index)  — 0-based index
fn l_switch_tab(state: *State) callconv(.c) c_int {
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
fn l_switch_workspace(state: *State) callconv(.c) c_int {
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
fn l_set_tab_title(state: *State) callconv(.c) c_int {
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

fn l_set_tab_title_by_id(state: *State) callconv(.c) c_int {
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

fn l_is_leader_active(state: *State) callconv(.c) c_int {
    const ctx = bridgeContext(state);
    const api = ctx.api;
    const cbs = ctx.app_callbacks orelse return 0;
    api.push_boolean(state, if (cbs.is_leader_active(cbs.app)) 1 else 0);
    return 1;
}

fn l_set_leader_state(state: *State) callconv(.c) c_int {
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

fn l_set_bar_cache_state(state: *State) callconv(.c) c_int {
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

fn l_request_layout_refresh(state: *State) callconv(.c) c_int {
    const ctx = bridgeContext(state);
    const cbs = ctx.app_callbacks orelse return 0;
    cbs.request_layout_refresh(cbs.app);
    return 0;
}

/// Wakes the frame loop for a repaint without recomputing pane layout.
fn l_request_redraw(state: *State) callconv(.c) c_int {
    const ctx = bridgeContext(state);
    const cbs = ctx.app_callbacks orelse return 0;
    if (cbs.request_redraw) |callback| callback(cbs.app) else cbs.request_layout_refresh(cbs.app);
    return 0;
}

fn l_play_activity_sound(state: *State) callconv(.c) c_int {
    const ctx = bridgeContext(state);
    const cbs = ctx.app_callbacks orelse return 0;
    const callback = cbs.play_activity_sound orelse return 0;
    var len: usize = 0;
    const name = ctx.api.to_lstring(state, 1, &len) orelse return 0;
    const cue = std.meta.stringToEnum(@import("app/audio_cues_windows.zig").Cue, name[0..len]) orelse return 0;
    if (cue == .bell) return 0;
    const sound_path = if (ctx.api.to_lstring(state, 2, &len)) |ptr| ptr[0..len] else null;
    callback(cbs.app, cue, sound_path);
    return 0;
}

fn l_request_window_minimize(state: *State) callconv(.c) c_int {
    const cbs = bridgeContext(state).app_callbacks orelse return 0;
    if (cbs.request_window_minimize) |callback| callback(cbs.app);
    return 0;
}

fn l_request_window_close(state: *State) callconv(.c) c_int {
    const cbs = bridgeContext(state).app_callbacks orelse return 0;
    if (cbs.request_window_close) |callback| callback(cbs.app);
    return 0;
}

fn l_request_window_toggle_maximize(state: *State) callconv(.c) c_int {
    const cbs = bridgeContext(state).app_callbacks orelse return 0;
    if (cbs.request_window_toggle_maximize) |callback| callback(cbs.app);
    return 0;
}

fn l_window_is_maximized(state: *State) callconv(.c) c_int {
    const ctx = bridgeContext(state);
    const maximized = if (ctx.app_callbacks) |cbs|
        if (cbs.window_is_maximized) |callback| callback(cbs.app) else false
    else
        false;
    ctx.api.push_boolean(state, if (maximized) 1 else 0);
    return 1;
}

/// hollow.set_workspace_name(title, workspace_id?) — rename an open workspace
fn l_set_workspace_name(state: *State) callconv(.c) c_int {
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

fn l_set_workspace_default_cwd(state: *State) callconv(.c) c_int {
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
fn l_get_workspace_name(state: *State) callconv(.c) c_int {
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

fn l_get_workspace_session_id(state: *State) callconv(.c) c_int {
    return workspaceSessionString(state, "get_workspace_session_id");
}

fn l_get_workspace_session_host(state: *State) callconv(.c) c_int {
    return workspaceSessionString(state, "get_workspace_session_host");
}

fn l_get_workspace_session_state(state: *State) callconv(.c) c_int {
    return workspaceSessionString(state, "get_workspace_session_state");
}

fn workspaceSessionString(state: *State, comptime field: []const u8) c_int {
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

/// hollow.get_tab_count() → number  — number of open tabs (0-based count)
fn l_get_tab_count(state: *State) callconv(.c) c_int {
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
fn l_get_active_tab_index(state: *State) callconv(.c) c_int {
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

fn l_current_tab_id(state: *State) callconv(.c) c_int {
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

fn l_current_pane_id(state: *State) callconv(.c) c_int {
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

fn l_get_tab_id_at(state: *State) callconv(.c) c_int {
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

fn l_get_tab_pane_count(state: *State) callconv(.c) c_int {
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

fn l_get_tab_pane_id_at(state: *State) callconv(.c) c_int {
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

fn l_get_tab_active_pane_id(state: *State) callconv(.c) c_int {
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

fn l_get_tab_index_by_id(state: *State) callconv(.c) c_int {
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

fn l_get_workspace_count(state: *State) callconv(.c) c_int {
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

fn l_get_workspace_tab_count(state: *State) callconv(.c) c_int {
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

fn l_get_workspace_tab_id_at(state: *State) callconv(.c) c_int {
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

fn l_get_active_workspace_index(state: *State) callconv(.c) c_int {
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

fn l_get_pane_pid(state: *State) callconv(.c) c_int {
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

fn l_get_pane_title(state: *State) callconv(.c) c_int {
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

fn l_get_pane_cwd(state: *State) callconv(.c) c_int {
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

fn l_get_pane_text(state: *State) callconv(.c) c_int {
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
    const ztext = std.heap.page_allocator.dupeSentinel(u8, text, 0) catch {
        api.push_string(state, "");
        return 1;
    };
    defer std.heap.page_allocator.free(ztext);
    api.push_string(state, ztext);
    return 1;
}

fn l_get_pane_foreground_process(state: *State) callconv(.c) c_int {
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

fn l_get_pane_program_status(state: *State) callconv(.c) c_int {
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

fn l_set_pane_foreground_process(state: *State) callconv(.c) c_int {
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

fn l_get_pane_domain(state: *State) callconv(.c) c_int {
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
fn l_get_pane_tags(state: *State) callconv(.c) c_int {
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
fn l_set_pane_tags(state: *State) callconv(.c) c_int {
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

fn l_get_pane_split_direction(state: *State) callconv(.c) c_int {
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

fn l_get_pane_split_ratio(state: *State) callconv(.c) c_int {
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

fn l_get_pane_active_screen(state: *State) callconv(.c) c_int {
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

fn l_get_pane_rows(state: *State) callconv(.c) c_int {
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

fn l_get_pane_cols(state: *State) callconv(.c) c_int {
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

fn l_get_pane_x(state: *State) callconv(.c) c_int {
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

fn l_get_pane_y(state: *State) callconv(.c) c_int {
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

fn l_get_pane_width(state: *State) callconv(.c) c_int {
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

fn l_get_pane_height(state: *State) callconv(.c) c_int {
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

fn l_get_window_width(state: *State) callconv(.c) c_int {
    const ctx = bridgeContext(state);
    const api = ctx.api;
    const cbs = ctx.app_callbacks orelse {
        api.push_number(state, 0);
        return 1;
    };
    api.push_number(state, @floatFromInt(cbs.get_window_width(cbs.app)));
    return 1;
}

fn l_get_window_height(state: *State) callconv(.c) c_int {
    const ctx = bridgeContext(state);
    const api = ctx.api;
    const cbs = ctx.app_callbacks orelse {
        api.push_number(state, 0);
        return 1;
    };
    api.push_number(state, @floatFromInt(cbs.get_window_height(cbs.app)));
    return 1;
}

fn l_window_is_focused(state: *State) callconv(.c) c_int {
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
fn l_text_graphemes(state: *State) callconv(.c) c_int {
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
    while (@import("text_width.zig").next(text[offset..])) |cluster| {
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

fn l_now_ms(state: *State) callconv(.c) c_int {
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

fn l_pane_is_floating(state: *State) callconv(.c) c_int {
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

fn l_pane_is_maximized(state: *State) callconv(.c) c_int {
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

fn l_pane_is_focused(state: *State) callconv(.c) c_int {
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

fn l_pane_has_bell(state: *State) callconv(.c) c_int {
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

fn l_menu_query(state: *State) callconv(.c) c_int {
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

fn l_menu_action(state: *State) callconv(.c) c_int {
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

fn l_menu_surfaces(state: *State) callconv(.c) c_int {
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

fn l_pane_exists(state: *State) callconv(.c) c_int {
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

fn l_focus_pane_by_id(state: *State) callconv(.c) c_int {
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

fn l_switch_tab_by_id(state: *State) callconv(.c) c_int {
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

fn l_close_tab_by_id(state: *State) callconv(.c) c_int {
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

fn l_move_tab_to_workspace(state: *State) callconv(.c) c_int {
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

fn l_move_pane_to_tab(state: *State) callconv(.c) c_int {
    const ctx = bridgeContext(state);
    const api = ctx.api;
    api.push_boolean(state, 0);
    const cbs = ctx.app_callbacks orelse return 1;
    const pane_id = luaPaneIdArg(api, state, 1) orelse return 1;
    const tab_id = luaPaneIdArg(api, state, 2) orelse return 1;
    var direction_len: usize = 0;
    const direction_name = (api.to_lstring(state, 3, &direction_len) orelse return 1)[0..direction_len];
    const direction: @import("mux/types.zig").SplitDirection = if (std.mem.eql(u8, direction_name, "vertical"))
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

fn l_move_pane_to_workspace(state: *State) callconv(.c) c_int {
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

fn l_bell_pane(state: *State) callconv(.c) c_int {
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

fn l_send_text_to_pane(state: *State) callconv(.c) c_int {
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

fn l_respawn_pane(state: *State) callconv(.c) c_int {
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

fn l_close_pane_by_id(state: *State) callconv(.c) c_int {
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

fn l_send_key_to_pane(state: *State) callconv(.c) c_int {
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

fn l_send_text(state: *State) callconv(.c) c_int {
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

fn l_reload_config(state: *State) callconv(.c) c_int {
    const ctx = bridgeContext(state);
    const api = ctx.api;
    const cbs = ctx.app_callbacks orelse {
        api.push_boolean(state, 0);
        return 1;
    };
    api.push_boolean(state, if (cbs.reload_config(cbs.app)) 1 else 0);
    return 1;
}

fn l_copy_selection(state: *State) callconv(.c) c_int {
    const ctx = bridgeContext(state);
    if (ctx.app_callbacks) |cbs| cbs.copy_selection(cbs.app);
    return 0;
}

fn l_clipboard_write(state: *State) callconv(.c) c_int {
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

fn l_paste_clipboard(state: *State) callconv(.c) c_int {
    const ctx = bridgeContext(state);
    if (ctx.app_callbacks) |cbs| cbs.paste_clipboard(cbs.app);
    return 0;
}

fn l_clipboard_read(state: *State) callconv(.c) c_int {
    const ctx = bridgeContext(state);
    const text = if (ctx.app_callbacks) |cbs|
        if (cbs.clipboard_read) |read| read(cbs.app) else ""
    else
        "";
    ctx.api.push_lstring(state, text.ptr, text.len);
    return 1;
}

fn l_scroll_active(state: *State) callconv(.c) c_int {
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

fn l_scroll_active_page(state: *State) callconv(.c) c_int {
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

fn l_scroll_active_top(state: *State) callconv(.c) c_int {
    const ctx = bridgeContext(state);
    if (ctx.app_callbacks) |cbs| cbs.scroll_active_top(cbs.app);
    return 0;
}

fn l_scroll_active_bottom(state: *State) callconv(.c) c_int {
    const ctx = bridgeContext(state);
    if (ctx.app_callbacks) |cbs| cbs.scroll_active_bottom(cbs.app);
    return 0;
}

fn l_prompt_jump(state: *State) callconv(.c) c_int {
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

fn l_copy_mode_enter(state: *State) callconv(.c) c_int {
    const ctx = bridgeContext(state);
    if (ctx.app_callbacks) |cbs| cbs.copy_mode_enter(cbs.app);
    return 0;
}

fn l_copy_mode_exit(state: *State) callconv(.c) c_int {
    const ctx = bridgeContext(state);
    if (ctx.app_callbacks) |cbs| cbs.copy_mode_exit(cbs.app);
    return 0;
}

fn l_copy_mode_move(state: *State) callconv(.c) c_int {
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

fn l_copy_mode_begin_selection(state: *State) callconv(.c) c_int {
    const ctx = bridgeContext(state);
    const api = ctx.api;
    const block = api.to_boolean(state, 1) != 0;
    if (ctx.app_callbacks) |cbs| cbs.copy_mode_begin_selection(cbs.app, block);
    return 0;
}

fn l_copy_mode_clear_selection(state: *State) callconv(.c) c_int {
    const ctx = bridgeContext(state);
    if (ctx.app_callbacks) |cbs| cbs.copy_mode_clear_selection(cbs.app);
    return 0;
}

fn l_copy_mode_copy(state: *State) callconv(.c) c_int {
    const ctx = bridgeContext(state);
    if (ctx.app_callbacks) |cbs| cbs.copy_mode_copy(cbs.app);
    return 0;
}

fn l_paste_confirm(state: *State) callconv(.c) c_int {
    const ctx = bridgeContext(state);
    const cbs = ctx.app_callbacks orelse return 0;
    const callback = cbs.paste_confirm orelse return 0;
    const pane_id = luaPaneIdArg(ctx.api, state, 1) orelse return 0;
    const generation = luaPaneIdArg(ctx.api, state, 2) orelse return 0;
    const allow = ctx.api.to_boolean(state, 3) != 0;
    ctx.api.push_boolean(state, if (callback(cbs.app, pane_id, generation, allow)) 1 else 0);
    return 1;
}

fn l_clipboard_read_authorize(state: *State) callconv(.c) c_int {
    const ctx = bridgeContext(state);
    const cbs = ctx.app_callbacks orelse return 0;
    const callback = cbs.clipboard_read_authorize orelse return 0;
    const pane_id = luaPaneIdArg(ctx.api, state, 1) orelse return 0;
    const allow = ctx.api.to_boolean(state, 2) != 0;
    const generation = luaPaneIdArg(ctx.api, state, 3);
    ctx.api.push_boolean(state, if (callback(cbs.app, pane_id, allow, generation)) 1 else 0);
    return 1;
}

fn l_copy_mode_open_search(state: *State) callconv(.c) c_int {
    const ctx = bridgeContext(state);
    if (ctx.app_callbacks) |cbs| cbs.copy_mode_open_search(cbs.app);
    return 0;
}

fn l_copy_mode_search_set_query(state: *State) callconv(.c) c_int {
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

fn l_copy_mode_search_next(state: *State) callconv(.c) c_int {
    const ctx = bridgeContext(state);
    if (ctx.app_callbacks) |cbs| cbs.copy_mode_search_next(cbs.app);
    return 0;
}

fn l_copy_mode_search_prev(state: *State) callconv(.c) c_int {
    const ctx = bridgeContext(state);
    if (ctx.app_callbacks) |cbs| cbs.copy_mode_search_prev(cbs.app);
    return 0;
}

fn l_terminal_find(state: *State) callconv(.c) c_int {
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

fn l_select_minimized_pane(state: *State) callconv(.c) c_int {
    const cbs = bridgeContext(state).app_callbacks orelse return 0;
    if (cbs.select_minimized_pane) |callback| callback(cbs.app);
    return 0;
}

fn l_quick_select_start(state: *State) callconv(.c) c_int {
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

fn l_quick_select_handlers(state: *State) callconv(.c) c_int {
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

fn l_link_route_handler(state: *State) callconv(.c) c_int {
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

/// hollow.on_key(fn(key, mods) -> bool)
/// Registers a Lua function that is called for every key event before the
/// terminal sees it. Return true to consume the key.
fn l_on_key(state: *State) callconv(.c) c_int {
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
fn l_on_file_drop(state: *State) callconv(.c) c_int {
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
fn l_get_system_metrics(state: *State) callconv(.c) c_int {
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

test "absoluteIndex keeps positive and registry indexes stable" {
    const api = Api{
        .new_state = undefined,
        .close = undefined,
        .open_libs = undefined,
        .load_file = undefined,
        .load_buffer = undefined,
        .pcall = undefined,
        .get_top = struct {
            fn f(_: *State) callconv(.c) c_int {
                return 5;
            }
        }.f,
        .set_top = undefined,
        .create_table = undefined,
        .set_field = undefined,
        .get_field = undefined,
        .push_string = undefined,
        .push_lstring = undefined,
        .push_number = undefined,
        .push_boolean = undefined,
        .push_nil = undefined,
        .push_light_userdata = undefined,
        .push_value = undefined,
        .push_cclosure = undefined,
        .push_integer = undefined,
        .rawseti = undefined,
        .set_table = undefined,
        .get_table = undefined,
        .to_lstring = undefined,
        .to_number = undefined,
        .to_boolean = undefined,
        .to_userdata = undefined,
        .value_type = undefined,
        .next = undefined,
        .ref = undefined,
        .rawgeti = undefined,
        .unref = undefined,
        .raise_error = undefined,
    };

    const fake_state: *State = @ptrFromInt(1);
    try std.testing.expectEqual(@as(c_int, 2), absoluteIndex(api, fake_state, 2));
    try std.testing.expectEqual(@as(c_int, LUA_REGISTRYINDEX), absoluteIndex(api, fake_state, LUA_REGISTRYINDEX));
    try std.testing.expectEqual(@as(c_int, 5), absoluteIndex(api, fake_state, -1));
    try std.testing.expectEqual(@as(c_int, 4), absoluteIndex(api, fake_state, -2));
}

test "parseCommandString handles whitespace quotes and escapes" {
    const argv = try parseCommandString("cmd  'two words' \"three four\" escaped\\ space");
    defer freeOwnedArgv(argv);

    try std.testing.expectEqual(@as(usize, 4), argv.len);
    try std.testing.expectEqualStrings("cmd", argv[0]);
    try std.testing.expectEqualStrings("two words", argv[1]);
    try std.testing.expectEqualStrings("three four", argv[2]);
    try std.testing.expectEqualStrings("escaped space", argv[3]);
}

test "parseCommandString rejects unterminated quotes" {
    try std.testing.expectError(error.InvalidCharacter, parseCommandString("cmd 'unterminated"));
}

test "shellCommandFromArgv and remoteShellCommandFromArgv quote safely" {
    const shell = try shellCommandFromArgv(&.{ "echo", "a'b", "two words" });
    defer std.heap.page_allocator.free(shell);
    try std.testing.expectEqualStrings("'echo' 'a'\\''b' 'two words'", shell);

    const remote = try remoteShellCommandFromArgv(&.{ "printf", "%s", "ok" }, "/tmp/work dir");
    defer std.heap.page_allocator.free(remote);
    try std.testing.expectEqualStrings("'cd' '/tmp/work dir' && 'printf' '%s' 'ok'", remote);
}

test "powershell and cmd quoting escape shell metacharacters" {
    const powershell = try powershellCommandFromArgv(&.{ "Write-Host", "it's fine" });
    defer std.heap.page_allocator.free(powershell);
    try std.testing.expectEqualStrings("'Write-Host' 'it''s fine'", powershell);

    const cmd = try cmdCommandFromArgv(&.{ "echo", "hello & goodbye" });
    defer std.heap.page_allocator.free(cmd);
    try std.testing.expectEqualStrings("echo \"hello ^& goodbye\"", cmd);
}

test "monthName and parseHexColor stay stable" {
    try std.testing.expectEqualStrings("January", monthName(1));
    try std.testing.expectEqualStrings("December", monthName(12));
    try std.testing.expectEqualStrings("", monthName(0));

    try std.testing.expectEqualDeep(ghostty.ColorRgb{ .r = 0x12, .g = 0x34, .b = 0xAB }, parseHexColor("#1234AB").?);
    try std.testing.expectEqual(@as(?ghostty.ColorRgb, null), parseHexColor("1234AB"));
    try std.testing.expectEqual(@as(?ghostty.ColorRgb, null), parseHexColor("#12GGAB"));
}

test "deinitJsonValue and htp query result deinit release owned values" {
    var array = std.json.Array.init(std.testing.allocator);
    try array.append(.{ .string = try std.testing.allocator.dupe(u8, "alpha") });
    try array.append(.{ .integer = 5 });
    var object: std.json.ObjectMap = .empty;
    try object.put(std.testing.allocator, try std.testing.allocator.dupe(u8, "items"), .{ .array = array });

    const value = std.json.Value{ .object = object };
    deinitJsonValue(std.testing.allocator, value);

    const error_message = try std.testing.allocator.dupe(u8, "boom");
    const json_text = try std.testing.allocator.dupe(u8, "payload");
    const result = HtpQueryResult{
        .success = false,
        .value = .{ .string = json_text },
        .error_message = error_message,
    };
    result.deinit(std.testing.allocator);
}

test "drainExpiredTimedCallbacks keeps remaining timers reusable" {
    var timed_callback_refs: std.ArrayListUnmanaged(TimedCallback) = .empty;
    defer timed_callback_refs.deinit(std.testing.allocator);

    try timed_callback_refs.append(std.testing.allocator, .{ .ref = 11, .expires_at_ms = 10 });
    try timed_callback_refs.append(std.testing.allocator, .{ .ref = 22, .expires_at_ms = 30 });

    var pending = Runtime.drainExpiredTimedCallbacks(std.testing.allocator, &timed_callback_refs, 20);
    defer pending.deinit(std.testing.allocator);

    try std.testing.expectEqual(@as(usize, 1), pending.items.len);
    try std.testing.expectEqual(@as(c_int, 11), pending.items[0].ref);
    try std.testing.expectEqual(@as(usize, 1), timed_callback_refs.items.len);
    try std.testing.expectEqual(@as(c_int, 22), timed_callback_refs.items[0].ref);

    try timed_callback_refs.append(std.testing.allocator, .{ .ref = 33, .expires_at_ms = 40 });
    try std.testing.expectEqual(@as(usize, 2), timed_callback_refs.items.len);
    try std.testing.expectEqual(@as(c_int, 33), timed_callback_refs.items[1].ref);
}

test "drainExpiredTimedCallbacks does not allocate without expired timers" {
    var timed_callback_refs: std.ArrayListUnmanaged(TimedCallback) = .empty;
    defer timed_callback_refs.deinit(std.testing.allocator);
    try timed_callback_refs.append(std.testing.allocator, .{ .ref = 11, .expires_at_ms = 30 });

    const original_ptr = timed_callback_refs.items.ptr;
    const original_capacity = timed_callback_refs.capacity;
    var pending = Runtime.drainExpiredTimedCallbacks(std.testing.failing_allocator, &timed_callback_refs, 20);
    defer pending.deinit(std.testing.failing_allocator);

    try std.testing.expectEqual(@as(usize, 0), pending.items.len);
    try std.testing.expectEqual(original_ptr, timed_callback_refs.items.ptr);
    try std.testing.expectEqual(original_capacity, timed_callback_refs.capacity);
    try std.testing.expectEqual(@as(c_int, 11), timed_callback_refs.items[0].ref);
}

test "drainExpiredTimedCallbacks leaves timers untouched on allocation failure" {
    var timed_callback_refs: std.ArrayListUnmanaged(TimedCallback) = .empty;
    defer timed_callback_refs.deinit(std.testing.allocator);
    try timed_callback_refs.appendSlice(std.testing.allocator, &.{
        .{ .ref = 11, .expires_at_ms = 10 },
        .{ .ref = 22, .expires_at_ms = 30 },
    });

    var pending = Runtime.drainExpiredTimedCallbacks(std.testing.failing_allocator, &timed_callback_refs, 20);
    defer pending.deinit(std.testing.failing_allocator);

    try std.testing.expectEqual(@as(usize, 0), pending.items.len);
    try std.testing.expectEqual(@as(usize, 2), timed_callback_refs.items.len);
    try std.testing.expectEqual(@as(c_int, 11), timed_callback_refs.items[0].ref);
    try std.testing.expectEqual(@as(c_int, 22), timed_callback_refs.items[1].ref);
}

test "drainExpiredTimedCallbacks preserves timer order" {
    var timed_callback_refs: std.ArrayListUnmanaged(TimedCallback) = .empty;
    defer timed_callback_refs.deinit(std.testing.allocator);
    try timed_callback_refs.appendSlice(std.testing.allocator, &.{
        .{ .ref = 11, .expires_at_ms = 10 },
        .{ .ref = 22, .expires_at_ms = 30 },
        .{ .ref = 33, .expires_at_ms = 15 },
        .{ .ref = 44, .expires_at_ms = 40 },
    });

    var pending = Runtime.drainExpiredTimedCallbacks(std.testing.allocator, &timed_callback_refs, 20);
    defer pending.deinit(std.testing.allocator);

    try std.testing.expectEqualSlices(c_int, &.{ 11, 33 }, &.{ pending.items[0].ref, pending.items[1].ref });
    try std.testing.expectEqualSlices(c_int, &.{ 22, 44 }, &.{ timed_callback_refs.items[0].ref, timed_callback_refs.items[1].ref });
}

fn startProcess(ctx: *BridgeContext, state: *State) !usize {
    const api = ctx.api;
    const slot = for (ctx.process_jobs, 0..) |job, i| {
        if (job == null) break i;
    } else return error.ProcessJobLimit;
    if (@as(LuaType, @fromBackingInt(@intCast(api.value_type(state, 1)))) != .table) return error.ExpectedOptions;
    api.get_field(state, 1, "cmd");
    if (@as(LuaType, @fromBackingInt(@intCast(api.value_type(state, -1)))) != .table) return error.ExpectedArgv;
    var argv: std.ArrayList([]const u8) = .empty;
    defer argv.deinit(std.heap.page_allocator);
    var i: c_int = 1;
    while (true) : (i += 1) {
        api.rawgeti(state, -1, i);
        if (@as(LuaType, @fromBackingInt(@intCast(api.value_type(state, -1)))) == .nil_type) {
            pop(api, state, 1);
            break;
        }
        var len: usize = 0;
        const ptr = api.to_lstring(state, -1, &len) orelse return error.InvalidArgument;
        argv.append(std.heap.page_allocator, ptr[0..len]) catch return error.OutOfMemory;
        pop(api, state, 1);
    }
    const cwd = luaStringField(api, state, 1, "cwd");
    const timeout = @min(luaNonNegativeIntegerField(api, state, 1, "timeout_ms") orelse 30_000, 24 * 60 * 60 * 1000);
    const limit = @min(luaNonNegativeIntegerField(api, state, 1, "output_limit") orelse 1024 * 1024, 16 * 1024 * 1024);
    var environment = io.environ().createMap(std.heap.page_allocator) catch return error.EnvironmentUnavailable;
    defer environment.deinit();
    api.get_field(state, 1, "env");
    if (@as(LuaType, @fromBackingInt(@intCast(api.value_type(state, -1)))) == .table) {
        const env_idx = absoluteIndex(api, state, -1);
        api.push_nil(state);
        while (api.next(state, env_idx) != 0) {
            if (@as(LuaType, @fromBackingInt(@intCast(api.value_type(state, -2)))) != .string or
                @as(LuaType, @fromBackingInt(@intCast(api.value_type(state, -1)))) != .string) return error.InvalidEnvironment;
            var key_len: usize = 0;
            var value_len: usize = 0;
            const key = api.to_lstring(state, -2, &key_len) orelse return error.InvalidEnvironment;
            const value = api.to_lstring(state, -1, &value_len) orelse return error.InvalidEnvironment;
            environment.put(key[0..key_len], value[0..value_len]) catch return error.InvalidEnvironment;
            pop(api, state, 1);
        }
    }
    const job = try ProcessJob.create(ctx.allocator, argv.items, cwd, timeout, limit, &environment);
    ctx.process_jobs[slot] = job;
    return slot + 1;
}

fn l_host_connect(state: *State) callconv(.c) c_int {
    return host_lua.connect(bridgeContext(state), state);
}
fn l_host_status(state: *State) callconv(.c) c_int {
    return host_lua.status(bridgeContext(state), state);
}
fn l_host_close(state: *State) callconv(.c) c_int {
    return host_lua.close(bridgeContext(state), state);
}
fn l_host_start(state: *State) callconv(.c) c_int {
    return host_lua.start(bridgeContext(state), state);
}
fn l_host_poll(state: *State) callconv(.c) c_int {
    return host_lua.poll(bridgeContext(state), state);
}
fn l_host_cancel(state: *State) callconv(.c) c_int {
    return host_lua.cancel(bridgeContext(state), state);
}

fn l_process_start(state: *State) callconv(.c) c_int {
    const ctx = bridgeContext(state);
    const id = startProcess(ctx, state) catch |err| {
        ctx.api.push_nil(state);
        const name = @errorName(err);
        ctx.api.push_lstring(state, name.ptr, name.len);
        return 2;
    };
    ctx.api.push_integer(state, @intCast(id));
    return 1;
}

fn l_term_job_request(state: *State) callconv(.c) c_int {
    return termRequest(state, &.{ "job_spawn", "job_get", "job_output", "job_cleanup" });
}

fn l_term_session_request(state: *State) callconv(.c) c_int {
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

fn queueResumeCandidates(ctx: *BridgeContext, state: *State) bool {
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

fn termRequest(state: *State, kinds: []const []const u8) c_int {
    const ctx = bridgeContext(state);
    const api = ctx.api;
    queueTermJobRequest(ctx, state, kinds) catch |err| {
        api.push_nil(state);
        const name = @errorName(err);
        api.push_lstring(state, name.ptr, name.len);
        return 2;
    };
    api.push_boolean(state, 1);
    return 1;
}

fn queueTermJobRequest(ctx: *BridgeContext, state: *State, kinds: []const []const u8) !void {
    const command = @import("command.zig");
    const api = ctx.api;
    if (@as(LuaType, @fromBackingInt(@intCast(api.value_type(state, 1)))) != .table or @as(LuaType, @fromBackingInt(@intCast(api.value_type(state, 2)))) != .function) return error.InvalidArgumentType;
    // Scope each bridge to its operations, not arbitrary command dispatch.
    const kind = luaStringField(api, state, 1, "kind") orelse return error.InvalidArgumentType;
    for (kinds) |allowed| {
        if (std.mem.eql(u8, kind, allowed)) break;
    } else return error.UnsupportedJobOperation;
    var arena = std.heap.ArenaAllocator.init(std.heap.page_allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const json = try luaValueToJson(a, api, state, 1);
    const text = try std.json.Stringify.valueAlloc(a, json, .{});
    var parsed = try command.parseEnvelope(a, text);
    defer parsed.deinit(a);
    const callbacks = ctx.app_callbacks orelse return error.AppUnavailable;
    const callback = callbacks.job_request orelse return error.AppUnavailable;
    api.push_value(state, 2);
    const ref = api.ref(state, LUA_REGISTRYINDEX);
    if (!callback(callbacks.app, parsed.request, ref)) {
        api.unref(state, LUA_REGISTRYINDEX, ref);
        return error.ResourceExhausted;
    }
}

fn processSlot(ctx: *BridgeContext, state: *State) ?usize {
    const number = ctx.api.to_number(state, 1);
    if (!std.math.isFinite(number) or number != @floor(number) or number < 1 or number > ctx.process_jobs.len) return null;
    const id: usize = @intFromFloat(number);
    return @intCast(id - 1);
}

fn l_process_cancel(state: *State) callconv(.c) c_int {
    const ctx = bridgeContext(state);
    if (processSlot(ctx, state)) |slot| if (ctx.process_jobs[slot]) |job| {
        job.cancel();
    };
    return 0;
}

fn l_process_poll(state: *State) callconv(.c) c_int {
    const ctx = bridgeContext(state);
    const api = ctx.api;
    const slot = processSlot(ctx, state) orelse return 0;
    const job = ctx.process_jobs[slot] orelse return 0;
    if (!job.ready()) return 0;
    defer {
        job.destroy();
        ctx.process_jobs[slot] = null;
    }
    api.create_table(state, 0, 5);
    api.push_integer(state, if (job.failure != null) -1 else if (job.result) |result| childExitCode(result.term) else -1);
    api.set_field(state, -2, "code");
    const stdout = if (job.result) |result| result.stdout else "";
    api.push_lstring(state, stdout.ptr, stdout.len);
    api.set_field(state, -2, "stdout");
    const stderr = if (job.result) |result| result.stderr else "";
    api.push_lstring(state, stderr.ptr, stderr.len);
    api.set_field(state, -2, "stderr");
    if (job.failure) |err| {
        const name = @errorName(err);
        api.push_lstring(state, name.ptr, name.len);
        api.set_field(state, -2, "error");
    }
    api.push_boolean(state, if (job.canceled) 1 else 0);
    api.set_field(state, -2, "canceled");
    return 1;
}

test "config checks leave Lua state intact for valid, malformed and missing files" {
    const allocator = std.testing.allocator;
    var cfg = config.Config.init(allocator);
    defer cfg.deinit();
    var runtime = try Runtime.initForTests(allocator, &cfg);
    defer runtime.deinit();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const root = try tmp.dir.realPathFileAlloc(io.get(), ".", allocator);
    defer allocator.free(root);
    const path = try std.fs.path.join(allocator, &.{ root, "init.lua" });
    defer allocator.free(path);

    const top = runtime.context.api.get_top(runtime.state);
    const missing = (try runtime.checkFile(allocator, path)).?;
    defer allocator.free(missing);
    try std.testing.expect(missing.len > 0);
    try std.testing.expectEqual(top, runtime.context.api.get_top(runtime.state));

    try tmp.dir.writeFile(io.get(), .{ .sub_path = "init.lua", .data = "local =" });
    const malformed = (try runtime.checkFile(allocator, path)).?;
    defer allocator.free(malformed);
    try std.testing.expect(std.mem.indexOf(u8, malformed, "init.lua") != null);
    try std.testing.expectEqual(top, runtime.context.api.get_top(runtime.state));

    try tmp.dir.writeFile(io.get(), .{ .sub_path = "init.lua", .data = "config_check_ran = true" });
    try std.testing.expect(try runtime.checkFile(allocator, path) == null);
    try std.testing.expectEqual(top, runtime.context.api.get_top(runtime.state));
    try runtime.runString("assert(config_check_ran == nil)");
}

test "pane host API callbacks retain Lua bridge context" {
    var cfg = config.Config.init(std.testing.allocator);
    defer cfg.deinit();
    var runtime = try Runtime.init(std.testing.allocator, &cfg);
    defer runtime.deinit();
    try runtime.runString(
        \\assert(type(host_api.set_pane_visible) == "function")
        \\assert(type(host_api.dock_pane) == "function")
        \\assert(type(host_api.undock_pane) == "function")
        \\assert(host_api.get_dock_pane_count() == 0)
        \\assert(host_api.get_dock_pane_id_at(0) == nil)
        \\host_api.dock_pane(1, "right", "global", 0.3)
        \\host_api.undock_pane(1)
        \\assert(type(host_api.set_pane_floating) == "function")
        \\host_api.set_pane_visible(1, false)
        \\host_api.set_pane_floating(1, true)
    );
}

test "session borrowers host resolution is strict and preserves the Lua stack" {
    var cfg = config.Config.init(std.testing.allocator);
    defer cfg.deinit();
    var runtime = try Runtime.initWithDiscovery(std.testing.allocator, &cfg, false);
    defer runtime.deinit();
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const top = runtime.context.api.get_top(runtime.state);
    for ([_][:0]const u8{
        "hollow = nil",
        "hollow = {}",
        "hollow = {_session_host = false}",
        "hollow = {_session_host = function() error('unavailable') end}",
        "hollow = {_session_host = function() return nil end}",
        "hollow = {_session_host = function() return false end}",
        "hollow = {_session_host = function() return 'local' end}",
        "hollow = {_session_host = function() return {} end}",
        "hollow = {_session_host = function() return {mode='implicit'} end}",
        "hollow = {_session_host = function() return {mode='explicit', error='unavailable'} end}",
        "hollow = {_session_host = function() return {mode='explicit', error=false} end}",
    }) |script| {
        try runtime.runString(script);
        try std.testing.expectError(error.InvalidSessionHost, runtime.sessionHost(arena.allocator(), "box", "sh"));
        try std.testing.expectEqual(top, runtime.context.api.get_top(runtime.state));
    }
    for ([_][:0]const u8{
        "{}", "{argv=false}", "{argv={'ssh'},remote_shell='yes'}", "{argv={false}}", "{argv={'ssh', [3]='box'}}", "{argv={'sh\\0bad'}}",
    }) |connector| {
        const script = try std.fmt.allocPrintSentinel(arena.allocator(), "hollow = {{_session_host = function() return {{mode='explicit', path_style='posix', connector={s}}} end}}", .{connector}, 0);
        try runtime.runString(script);
        try std.testing.expectError(error.InvalidSessionHost, runtime.sessionHost(arena.allocator(), null, "sh"));
        try std.testing.expectEqual(top, runtime.context.api.get_top(runtime.state));
    }
    for ([_][:0]const u8{
        "path_style=false", "path_style='invalid'", "agent=false", "agent={timeout_ms=0}", "agent={timeout_ms=1.5}", "agent={path=false}", "agent={path='relative'}", "agent={path='/bad\\0path'}", "agent={dir='relative'}", "agent={artifacts=false}", "agent={artifacts={x86_64={path='/agent',sha256='bad'}}}", "multiplex=false",
    }) |field| {
        const script = try std.fmt.allocPrintSentinel(arena.allocator(), "hollow = {{_session_host = function() return {{mode='explicit', path_style='posix', connector={{argv={{'ssh','box'}}}}, {s}}} end}}", .{field}, 0);
        try runtime.runString(script);
        try std.testing.expectError(error.InvalidSessionHost, runtime.sessionHost(arena.allocator(), null, "sh"));
        try std.testing.expectEqual(top, runtime.context.api.get_top(runtime.state));
    }
    try runtime.runString(
        \\hollow = {_session_host = function(domain, shell)
        \\  assert(domain == 'box' and shell == '/bin/sh')
        \\  return {mode='explicit', path_style='wsl', connector={argv={'wsl.exe','--exec'}}, agent={path='/opt/agent',timeout_ms=5000}}
        \\end}
    );
    const host = try runtime.sessionHost(arena.allocator(), "box", "/bin/sh");
    try std.testing.expect(!host.fallback);
    try std.testing.expect(host.error_message == null);
    try std.testing.expectEqual(.wsl, host.path_style);
    try std.testing.expectEqualStrings("wsl.exe", host.connector.argv[0]);
    try std.testing.expectEqualStrings("/opt/agent", host.agent.path.?);
    try std.testing.expectEqual(@as(u32, 5000), host.agent.timeout_ms);
    try runtime.runString("hollow = nil");
    try std.testing.expectEqualStrings("/opt/agent", host.agent.path.?);
    try std.testing.expectEqual(top, runtime.context.api.get_top(runtime.state));
}

test "session borrowers WSL host identity is copied and cannot disagree with its connector" {
    var cfg = config.Config.init(std.testing.allocator);
    defer cfg.deinit();
    var runtime = try Runtime.initForTests(std.testing.allocator, &cfg);
    defer runtime.deinit();
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const source =
        \\hollow = {_session_host = function() return {
        \\mode='explicit',path_style='wsl',
        \\connector={argv={'wsl.exe','--distribution','Guest Distro','--user','alice','--cd','/','--exec'}},
        \\wsl={distro='Guest Distro',user='alice',launcher='wsl.exe'}} end}
    ;
    try runtime.runString(source);
    const top = runtime.context.api.get_top(runtime.state);
    const host = try runtime.sessionHost(arena.allocator(), null, "/bin/sh");
    try std.testing.expectEqualStrings("Guest Distro", host.wsl.?.distro);
    try std.testing.expectEqualStrings("alice", host.wsl.?.user.?);
    try runtime.runString("hollow._session_host=function() return {mode='explicit',path_style='wsl',connector={argv={'ssh','box'}},wsl={distro='Guest Distro',launcher='wsl.exe'}} end");
    try std.testing.expectError(error.InvalidSessionHost, runtime.sessionHost(arena.allocator(), null, "/bin/sh"));
    try runtime.runString("hollow=nil;collectgarbage('collect')");
    try std.testing.expectEqualStrings("Guest Distro", host.wsl.?.distro);
    try std.testing.expectEqual(top, runtime.context.api.get_top(runtime.state));
}

test "session borrowers host native connector accepts only supported local platforms" {
    var cfg = config.Config.init(std.testing.allocator);
    defer cfg.deinit();
    var runtime = try Runtime.initWithDiscovery(std.testing.allocator, &cfg, false);
    defer runtime.deinit();
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    try runtime.runString("hollow = {_session_host = function() return {mode='explicit',path_style='posix',connector={argv={},remote_shell=false}} end}");
    const target = @import("builtin");
    const supported = target.os.tag == .linux or (target.os.tag == .windows and target.cpu.arch == .x86_64);
    if (supported) {
        const host = try runtime.sessionHost(arena.allocator(), null, "sh");
        try std.testing.expectEqual(@as(usize, 0), host.connector.argv.len);
        try std.testing.expect(!host.fallback);
    } else {
        try std.testing.expectError(error.InvalidSessionHost, runtime.sessionHost(arena.allocator(), null, "sh"));
    }
    try runtime.runString("hollow = {_session_host = function() return {mode='explicit',path_style='posix',connector={argv={},remote_shell=true}} end}");
    try std.testing.expectError(error.InvalidSessionHost, runtime.sessionHost(arena.allocator(), null, "sh"));
    for ([_][:0]const u8{ "'/opt/agent'", "'C:\\\\Program Files\\\\Hollow\\\\agent.exe'", "'\\\\\\\\server\\\\share\\\\agent.exe'", "'C:agent.exe'", "'C:\\\\bad\\0agent.exe'" }, 0..) |path, i| {
        const script = try std.fmt.allocPrintSentinel(arena.allocator(), "hollow = {{_session_host = function() return {{mode='explicit',path_style='posix',connector={{argv={{}}}},agent={{path={s}}}}} end}}", .{path}, 0);
        try runtime.runString(script);
        const valid = supported and (if (target.os.tag == .windows) i == 1 or i == 2 else i == 0);
        if (valid) {
            const host = try runtime.sessionHost(arena.allocator(), null, "sh");
            try std.testing.expect(host.agent.path != null);
        } else {
            try std.testing.expectError(error.InvalidSessionHost, runtime.sessionHost(arena.allocator(), null, "sh"));
        }
        // Guest paths remain Linux paths on every client platform.
        const guest = try std.fmt.allocPrintSentinel(arena.allocator(), "hollow = {{_session_host = function() return {{mode='explicit',path_style='posix',connector={{argv={{'ssh','box'}}}},agent={{path={s}}}}} end}}", .{path}, 0);
        try runtime.runString(guest);
        if (i == 0) {
            _ = try runtime.sessionHost(arena.allocator(), null, "sh");
        } else {
            try std.testing.expectError(error.InvalidSessionHost, runtime.sessionHost(arena.allocator(), null, "sh"));
        }
    }
    if (target.os.tag == .windows) {
        try runtime.runString("hollow = {_session_host = function() return {mode='explicit',path_style='posix',connector={argv={}}} end}");
        for ([_][]const u8{ "wsl.exe", "\"C:\\Windows\\System32\\WSL.EXE\" -d Ubuntu", "pwsh.exe\x00bad" }) |shell| {
            try std.testing.expectError(error.InvalidSessionHost, runtime.sessionHost(arena.allocator(), null, shell));
        }
    }
}

test "session borrowers config parses persistence without requiring a domain shell" {
    var cfg = config.Config.init(std.testing.allocator);
    defer cfg.deinit();
    var runtime = try Runtime.initWithDiscovery(std.testing.allocator, &cfg, false);
    defer runtime.deinit();
    const top = runtime.context.api.get_top(runtime.state);
    try runtime.runString(
        \\host_api.set_config({ default_domain = 'persist_only', domains = {
        \\  ordinary = '/bin/sh',
        \\  persist_only = { persist = true },
        \\  disabled = { persist = false },
        \\  hosted = { host = { type = 'local' }, persist = true },
        \\  shell = { shell = '/bin/zsh', persist = true },
        \\} })
    );
    try std.testing.expect(cfg.persistForDomain(null));
    try std.testing.expect(cfg.persistForDomain("persist_only"));
    try std.testing.expect(cfg.domainByName("persist_only").?.shell == null);
    try std.testing.expect(cfg.persistForDomain("hosted"));
    try std.testing.expect(cfg.domainByName("hosted").?.shell == null);
    try std.testing.expect(cfg.domainByName("disabled") != null);
    try std.testing.expect(!cfg.persistForDomain("disabled"));
    try std.testing.expect(!cfg.persistForDomain("ordinary"));
    try std.testing.expect(cfg.persistForDomain("shell"));
    try std.testing.expectEqualStrings("/bin/zsh", cfg.domainByName("shell").?.shell.?);
    try std.testing.expectEqual(config.Config.SessionUpgrade.handoff, cfg.domainByName("persist_only").?.upgrade);
    try runtime.runString("host_api.set_config({ domains = { pinned = { persist = true, upgrade = 'retire_empty' }, typo = { persist = true, upgrade = 'sometimes' } } })");
    try std.testing.expectEqual(config.Config.SessionUpgrade.retire_empty, cfg.domainByName("pinned").?.upgrade);
    try std.testing.expectEqual(config.Config.SessionUpgrade.handoff, cfg.domainByName("typo").?.upgrade);
    try runtime.runString("host_api.set_config({ domains = { persist_only = { persist = false } } })");
    try std.testing.expect(!cfg.persistForDomain(null));
    try std.testing.expectEqual(top, runtime.context.api.get_top(runtime.state));
}

test "session borrowers config ignores nonboolean persistence values" {
    var cfg = config.Config.init(std.testing.allocator);
    defer cfg.deinit();
    var runtime = try Runtime.initWithDiscovery(std.testing.allocator, &cfg, false);
    defer runtime.deinit();
    try cfg.setDomainPersist("enabled", true);
    const top = runtime.context.api.get_top(runtime.state);
    try runtime.runString(
        \\for _, value in ipairs({ 'true', 'false', 0, 1, {}, function() end }) do
        \\  host_api.set_config({ domains = {
        \\    enabled = { persist = value },
        \\    ordinary = { shell = '/bin/sh', persist = value },
        \\    invalid_only = { persist = value },
        \\  } })
        \\end
    );
    try std.testing.expect(cfg.persistForDomain("enabled"));
    try std.testing.expect(!cfg.persistForDomain("ordinary"));
    try std.testing.expect(cfg.domainByName("invalid_only") == null);
    try std.testing.expectEqual(top, runtime.context.api.get_top(runtime.state));
}

test "set_config ignores window size once the GUI is ready" {
    var cfg = config.Config.init(std.testing.allocator);
    defer cfg.deinit();
    var runtime = try Runtime.init(std.testing.allocator, &cfg);
    defer runtime.deinit();
    try runtime.runString("host_api.set_config({ window_width = 1100, window_height = 720 })");
    try std.testing.expectEqual(@as(u32, 1100), cfg.window_width);
    try std.testing.expectEqual(@as(u32, 720), cfg.window_height);
    cfg.window_width = 1920;
    cfg.window_height = 1080;
    runtime.markGuiReady();
    try runtime.runString("host_api.set_config({ window_width = 1100, window_height = 720, cols = 90 })");
    try std.testing.expectEqual(@as(u32, 1920), cfg.window_width);
    try std.testing.expectEqual(@as(u32, 1080), cfg.window_height);
    try std.testing.expectEqual(@as(u16, 90), cfg.cols);
}

test "public shader validation reports diagnostics without changing active shaders" {
    const allocator = std.testing.allocator;
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    try tmp.dir.writeFile(io.get(), .{ .sub_path = "shader.glsl", .data = "void mainImage(out vec4 c, in vec2 p) { c = vec4(1.0); }" });
    const path = try tmp.dir.realPathFileAlloc(io.get(), "shader.glsl", allocator);
    defer allocator.free(path);
    var cfg = config.Config.init(allocator);
    defer cfg.deinit();
    var runtime = try Runtime.init(allocator, &cfg);
    defer runtime.deinit();
    try runtime.runString(@embedFile("lua/core.lua"));
    const api = runtime.context.api;
    api.push_lstring(runtime.state, path.ptr, path.len);
    api.set_field(runtime.state, LUA_GLOBALSINDEX, "shader_test_path");
    try runtime.runString(
        \\host_api.set_config({custom_shader = 'active.glsl', background = {shader = 'background.glsl'}})
        \\local result = hollow.shader.validate(shader_test_path)
        \\assert(result.valid and result.code == 'ok' and result.message == '')
        \\assert(result.target == (hollow.platform.is_windows and 'hlsl' or 'glsl'))
    );
    const generation = cfg.custom_shader.generation;
    try tmp.dir.writeFile(io.get(), .{ .sub_path = "shader.glsl", .data = "vec4 color = vec4(1.0);" });
    try runtime.runString(
        \\local result = hollow.shader.validate(shader_test_path)
        \\assert(not result.valid and result.code == 'shader_invalid')
        \\assert(result.message:find('mainImage', 1, true))
        \\assert(#result.message <= 4096)
        \\assert(hollow.shader.validate().code == 'invalid_argument')
        \\assert(hollow.shader.validate(42).code == 'invalid_argument')
        \\assert(hollow.shader.validate('').code == 'invalid_argument')
        \\assert(hollow.shader.validate('a\0b').code == 'invalid_argument')
    );
    try std.testing.expectEqual(generation, cfg.custom_shader.generation);
    try std.testing.expectEqualStrings("active.glsl", cfg.custom_shader.paths.items[0]);
    try std.testing.expectEqualStrings("background.glsl", cfg.background.shader.?);
}

test "set_config changes and resets the bell sound without toggling the bell" {
    var cfg = config.Config.init(std.testing.allocator);
    defer cfg.deinit();
    var runtime = try Runtime.init(std.testing.allocator, &cfg);
    defer runtime.deinit();

    try runtime.runString("host_api.set_config({ bell = { audible = true, sound = 'C:/Sounds/bell.wav' } })");
    try std.testing.expectEqualStrings("C:/Sounds/bell.wav", cfg.bell.sound_path.?);
    try runtime.runString("host_api.set_config({ bell = { sound = 'old.wav', sound_path = 'C:/Sounds/next.wav' } })");
    try std.testing.expectEqualStrings("C:/Sounds/next.wav", cfg.bell.sound_path.?);
    try runtime.runString("host_api.set_config({ bell = { sound = 'old.wav', sound_path = false } })");
    try std.testing.expectEqual(null, cfg.bell.sound_path);
    try std.testing.expect(cfg.bell.audible);
}

test "set_config updates widget tint and blur independently" {
    var cfg = config.Config.init(std.testing.allocator);
    defer cfg.deinit();
    var runtime = try Runtime.init(std.testing.allocator, &cfg);
    defer runtime.deinit();
    try std.testing.expectEqual(config.Config.WidgetBackdrop{}, cfg.widget_backdrop);

    try runtime.runString("host_api.set_config({ widget_backdrop = { opacity = 0.78, blur = true } })");
    try std.testing.expectEqual(config.Config.WidgetBackdrop{ .opacity = 0.78, .blur = true }, cfg.widget_backdrop);

    try runtime.runString("host_api.set_config({ widget_backdrop = { opacity = 0/0, blur = false } })");
    try std.testing.expectEqual(config.Config.WidgetBackdrop{ .opacity = 0.78 }, cfg.widget_backdrop);

    try runtime.runString("host_api.set_config({ widget_backdrop = { opacity = -1 } })");
    try std.testing.expectEqual(config.Config.WidgetBackdrop{ .opacity = 0 }, cfg.widget_backdrop);
}

test "set_config parses background opacity and image" {
    var cfg = config.Config.init(std.testing.allocator);
    defer cfg.deinit();
    var runtime = try Runtime.init(std.testing.allocator, &cfg);
    defer runtime.deinit();
    try std.testing.expect(!cfg.background.translucentCells());

    try runtime.runString("host_api.set_config({ background = { opacity = 1.5 } })");
    try std.testing.expectEqual(@as(f32, 1.0), cfg.background.opacity);

    try runtime.runString("host_api.set_config({ background = { opacity = 0.8, image = { path = '/tmp/bg.png', fit = 'tile', opacity = 0.25 } } })");
    try std.testing.expectEqual(@as(f32, 0.8), cfg.background.opacity);
    try std.testing.expectEqualStrings("/tmp/bg.png", cfg.background.image.?);
    try std.testing.expectEqual(config.Config.Background.Fit.tile, cfg.background.image_fit);
    try std.testing.expectEqual(@as(f32, 0.25), cfg.background.image_opacity);

    try runtime.runString("host_api.set_config({ background = { image = '/tmp/other.jpg' } })");
    try std.testing.expectEqualStrings("/tmp/other.jpg", cfg.background.image.?);

    try runtime.runString("host_api.set_config({ background = { opacity = 1, image = false } })");
    try std.testing.expect(cfg.background.image == null);
    try std.testing.expect(!cfg.background.translucentCells());
}

test "set_config extends Powerline defaults and invalidates cached opacity policy" {
    var cfg = config.Config.init(std.testing.allocator);
    defer cfg.deinit();
    var runtime = try Runtime.init(std.testing.allocator, &cfg);
    defer runtime.deinit();
    try std.testing.expect(!cfg.background.powerline.enabled);
    try runtime.runString("host_api.set_config({ background = { powerline_opacity = true, powerline_glyphs = { '▶', '◀' } } })");
    try std.testing.expect(cfg.background.powerline.enabled);
    try std.testing.expect(cfg.background.powerline.contains(0x25b6));
    try std.testing.expect(cfg.background.powerline.contains(0x25c0));
    try std.testing.expect(cfg.background.powerline.contains(0xe0b6));
    const generation = cfg.background.powerline.generation;
    try runtime.runString("host_api.set_config({ background = { powerline_glyphs = {} } })");
    try std.testing.expect(!cfg.background.powerline.contains(0x25b6));
    try std.testing.expect(cfg.background.powerline.contains(0xe0b6));
    try std.testing.expect(cfg.background.powerline.generation != generation);
    try runtime.runString("host_api.set_config({ background = { powerline_opacity = false } })");
    try std.testing.expect(!cfg.background.powerline.enabled);
}

test "Powerline config rejects invalid extensions without replacing the previous set" {
    var cfg = config.Config.init(std.testing.allocator);
    defer cfg.deinit();
    var runtime = try Runtime.init(std.testing.allocator, &cfg);
    defer runtime.deinit();
    try runtime.runString("host_api.set_config({ background = { powerline_glyphs = { '▶' } } })");
    const api = runtime.context.api;
    const generation = cfg.background.powerline.generation;
    const cases = .{
        "invalid_powerline = { powerline_glyphs = { 'ab' } }",
        "invalid_powerline = { powerline_glyphs = { '😀' } }",
        "invalid_powerline = { powerline_glyphs = { 42 } }",
    };
    inline for (cases) |source| {
        const top = api.get_top(runtime.state);
        defer api.set_top(runtime.state, top);
        try runtime.runString(source);
        api.get_field(runtime.state, LUA_GLOBALSINDEX, "invalid_powerline");
        try std.testing.expectError(error.InvalidArgument, applyBackgroundTable(&cfg, api, runtime.state, absoluteIndex(api, runtime.state, -1)));
        pop(api, runtime.state, 1);
        try std.testing.expect(cfg.background.powerline.contains(0x25b6));
        try std.testing.expectEqual(generation, cfg.background.powerline.generation);
    }
    try runtime.runString("local glyphs = {}; for i = 1, 128 do glyphs[i] = '▶' end; host_api.set_config({ background = { powerline_glyphs = glyphs } }); invalid_powerline = { powerline_glyphs = glyphs }; glyphs[129] = '▶'");
    try std.testing.expectEqual(@as(u8, 1), cfg.background.powerline.extra_len);
    const bounded_generation = cfg.background.powerline.generation;
    const top = api.get_top(runtime.state);
    defer api.set_top(runtime.state, top);
    api.get_field(runtime.state, LUA_GLOBALSINDEX, "invalid_powerline");
    try std.testing.expectError(error.ResourceExhausted, applyBackgroundTable(&cfg, api, runtime.state, absoluteIndex(api, runtime.state, -1)));
    try std.testing.expectEqual(bounded_generation, cfg.background.powerline.generation);
}

test "set_config parses Windows backdrops without changing opacity" {
    var cfg = config.Config.init(std.testing.allocator);
    defer cfg.deinit();
    var runtime = try Runtime.init(std.testing.allocator, &cfg);
    defer runtime.deinit();
    const Backdrop = config.Config.Background.Backdrop;
    try std.testing.expectEqual(Backdrop.none, cfg.background.backdrop);

    inline for (.{ Backdrop.acrylic, Backdrop.mica, Backdrop.mica_alt, Backdrop.none }) |backdrop| {
        try runtime.runString("host_api.set_config({ background = { backdrop = '" ++ @tagName(backdrop) ++ "' } })");
        try std.testing.expectEqual(backdrop, cfg.background.backdrop);
        try std.testing.expectEqual(@as(f32, 1), cfg.background.opacity);
        try std.testing.expect(!cfg.background.translucentCells());
    }
    try runtime.runString("host_api.set_config({ background = { opacity = 0.8, backdrop = 'acrylic' } })");
    try runtime.runString("host_api.set_config({ background = { backdrop = 'invalid' } })");
    try runtime.runString("host_api.set_config({ background = { backdrop = false } })");
    try std.testing.expectEqual(Backdrop.acrylic, cfg.background.backdrop);
    try std.testing.expectEqual(@as(f32, 0.8), cfg.background.opacity);
    try runtime.runString("host_api.set_config({ background = { backdrop = 'none' } })");
    try std.testing.expectEqual(Backdrop.none, cfg.background.backdrop);
    try std.testing.expectEqual(@as(f32, 0.8), cfg.background.opacity);
}

test "set_config parses and removes a background overlay" {
    var cfg = config.Config.init(std.testing.allocator);
    defer cfg.deinit();
    var runtime = try Runtime.init(std.testing.allocator, &cfg);
    defer runtime.deinit();

    try std.testing.expect(!cfg.background.translucentCells());
    try runtime.runString("host_api.set_config({ background = { overlay = { color = '#242038', opacity = 0.4 } } })");
    try std.testing.expectEqualDeep(ghostty.ColorRgb{ .r = 0x24, .g = 0x20, .b = 0x38 }, cfg.background.overlay_color.?);
    try std.testing.expectEqual(@as(f32, 0.4), cfg.background.overlay_opacity);
    try std.testing.expect(cfg.background.translucentCells());
    try runtime.runString("host_api.set_config({ background = { overlay = { opacity = 2 } } })");
    try std.testing.expectEqual(@as(f32, 1), cfg.background.overlay_opacity);
    try runtime.runString("host_api.set_config({ background = { overlay = false } })");
    try std.testing.expect(cfg.background.overlay_color == null);
    try std.testing.expect(!cfg.background.translucentCells());
}

test "set_config parses fonts.ui shorthand, table, partial zoom preservation, and false reset" {
    var cfg = config.Config.init(std.testing.allocator);
    defer cfg.deinit();
    var runtime = try Runtime.init(std.testing.allocator, &cfg);
    defer runtime.deinit();

    try runtime.runString(
        \\host_api.set_config({
        \\  fonts = {
        \\    size = 16,
        \\    fallbacks = { 'Noto Sans' },
        \\    ui = 'Segoe UI',
        \\  },
        \\})
    );
    try std.testing.expectEqual(@as(f32, 16), cfg.fonts.size);
    try std.testing.expectEqual(@as(usize, 1), cfg.fonts.fallback_paths.items.len);
    try std.testing.expectEqualStrings("Segoe UI", cfg.fonts.ui.family.?);
    try std.testing.expect(cfg.fonts.ui.size == null);

    try runtime.runString(
        \\host_api.set_config({
        \\  fonts = {
        \\    ui = {
        \\      family = 'Inter',
        \\      size = 13,
        \\      line_height = 1.15,
        \\      regular = '/tmp/inter-reg.ttf',
        \\      bold = '/tmp/inter-bold.ttf',
        \\      embolden = 0.2,
        \\      regular_embolden = 0.1,
        \\      bold_embolden = 0.3,
        \\      fallbacks = { 'Symbols Nerd Font' },
        \\    },
        \\  },
        \\})
    );
    try std.testing.expectEqualStrings("Inter", cfg.fonts.ui.family.?);
    try std.testing.expectEqual(@as(f32, 13), cfg.fonts.ui.size.?);
    try std.testing.expectEqual(@as(f32, 1.15), cfg.fonts.ui.line_height.?);
    try std.testing.expectEqualStrings("/tmp/inter-reg.ttf", cfg.fonts.ui.regular.?);
    try std.testing.expectEqualStrings("/tmp/inter-bold.ttf", cfg.fonts.ui.bold.?);
    try std.testing.expectEqual(@as(f32, 0.2), cfg.fonts.ui.embolden.?);
    try std.testing.expectEqual(@as(f32, 0.1), cfg.fonts.ui.regular_embolden.?);
    try std.testing.expectEqual(@as(f32, 0.3), cfg.fonts.ui.bold_embolden.?);
    try std.testing.expectEqual(@as(usize, 1), cfg.fonts.ui.fallback_paths.items.len);
    try std.testing.expectEqualStrings("Symbols Nerd Font", cfg.fonts.ui.fallback_paths.items[0]);

    // Terminal zoom sends a partial fonts.size table; UI font and fallbacks stay intact.
    try runtime.runString("host_api.set_config({ fonts = { size = 22 } })");
    try std.testing.expectEqual(@as(f32, 22), cfg.fonts.size);
    try std.testing.expectEqual(@as(usize, 1), cfg.fonts.fallback_paths.items.len);
    try std.testing.expectEqualStrings("Inter", cfg.fonts.ui.family.?);
    try std.testing.expectEqual(@as(f32, 13), cfg.fonts.ui.size.?);

    try runtime.runString("host_api.set_config({ fonts = { ui = false } })");
    try std.testing.expect(cfg.fonts.ui.family == null);
    try std.testing.expect(cfg.fonts.ui.size == null);
    try std.testing.expectEqual(@as(usize, 0), cfg.fonts.ui.fallback_paths.items.len);
}

test "set_config parses cursor defaults and preserves partial updates" {
    var cfg = config.Config.init(std.testing.allocator);
    defer cfg.deinit();
    var runtime = try Runtime.init(std.testing.allocator, &cfg);
    defer runtime.deinit();

    try runtime.runString("host_api.set_config({ cursor = { style = 'bar', blink = true, blink_rate = 500 } })");
    try std.testing.expectEqual(config.Config.Cursor{ .style = .bar, .blink = true, .blink_rate = 500 }, cfg.cursor);
    try runtime.runString("host_api.set_config({ cursor = { blink = false, blink_rate = 0 } })");
    try std.testing.expectEqual(config.Config.Cursor{ .style = .bar, .blink = false, .blink_rate = 500 }, cfg.cursor);
}

test "set_config replaces pane controls and retains original Lua callback indices" {
    var cfg = config.Config.init(std.testing.allocator);
    defer cfg.deinit();
    var runtime = try Runtime.init(std.testing.allocator, &cfg);
    defer runtime.deinit();
    try std.testing.expectEqual(@as(usize, 6), cfg.pane_controls.items().len);
    try std.testing.expectEqual(.minimize, cfg.pane_controls.items()[4].action.builtin);
    try runtime.runString(
        \\hollow = { term = { pane_by_id = function(id) return { id = id } end } }
        \\host_api.set_config({ pane_controls = {
        \\  { action = "zoom", label = "Expand" },
        \\  { action = function() end },
        \\  { icon = "!", label = "Focus", action = function(pane) clicked = pane.id end },
        \\  "close",
        \\} })
    );
    const items = cfg.pane_controls.items();
    try std.testing.expectEqual(@as(usize, 3), items.len);
    try std.testing.expectEqual(MenuAction.zoom, items[0].action.builtin);
    try std.testing.expectEqualStrings("Expand", items[0].label.slice());
    try std.testing.expectEqualStrings("\u{f0616}", items[0].icon.slice());
    try std.testing.expectEqualStrings("\u{f0615}", items[0].alternate_icon.slice());
    try std.testing.expectEqual(@as(u8, 3), items[1].action.callback);
    try std.testing.expectEqual(MenuAction.close, items[2].action.builtin);
    try std.testing.expectEqualStrings("\u{eab8}", items[2].icon.slice());
    runtime.clickPaneControl(items[1].action.callback, 42);
    try runtime.runString("assert(clicked == 42); clicked = nil");
    const revision = cfg.pane_controls.revision;
    try runtime.runString("host_api.set_config({ pane_controls = false })");
    try std.testing.expect(cfg.pane_controls.revision != revision);
    try std.testing.expectEqual(@as(usize, 0), cfg.pane_controls.items().len);
    runtime.clickPaneControl(3, 42);
    try runtime.runString("assert(clicked == nil)");
    try runtime.runString("host_api.set_config({ pane_controls = true })");
    try std.testing.expectEqual(@as(usize, 6), cfg.pane_controls.items().len);
}

test "set_config supports floating pill tiling options" {
    var cfg = config.Config.init(std.testing.allocator);
    defer cfg.deinit();
    var runtime = try Runtime.init(std.testing.allocator, &cfg);
    defer runtime.deinit();

    try runtime.runString("host_api.set_config({ floating_pane = { pills = { anchor = 'top_left', flow = 'vertical', gap = 8 } } })");
    try std.testing.expectEqual(.top_left, cfg.floating_pane.pills.anchor);
    try std.testing.expectEqual(.vertical, cfg.floating_pane.pills.flow);
    try std.testing.expectEqual(@as(f32, 8), cfg.floating_pane.pills.gap);
    try runtime.runString("host_api.set_config({ floating_pane = { pills = { flow = 'invalid', gap = 100 } } })");
    try std.testing.expectEqual(.top_left, cfg.floating_pane.pills.anchor);
    try std.testing.expectEqual(.vertical, cfg.floating_pane.pills.flow);
    try std.testing.expectEqual(@as(f32, 64), cfg.floating_pane.pills.gap);
}

test "set_config clamps floating pane decoration values and keeps unset fields" {
    var cfg = config.Config.init(std.testing.allocator);
    defer cfg.deinit();
    var runtime = try Runtime.init(std.testing.allocator, &cfg);
    defer runtime.deinit();

    try runtime.runString("host_api.set_config({ floating_pane = { border_radius = -1, shadow_size = 100, shadow_opacity = 0.25 } })");
    try std.testing.expectEqual(@as(f32, 0), cfg.floating_pane.border_radius);
    try std.testing.expectEqual(@as(f32, 64), cfg.floating_pane.shadow_size);
    try std.testing.expectEqual(@as(f32, 0.25), cfg.floating_pane.shadow_opacity);

    try runtime.runString("host_api.set_config({ floating_pane = { border_radius = 12, shadow_size = math.huge } })");
    try std.testing.expectEqual(@as(f32, 12), cfg.floating_pane.border_radius);
    try std.testing.expectEqual(@as(f32, 64), cfg.floating_pane.shadow_size);
    try std.testing.expectEqual(@as(f32, 0.25), cfg.floating_pane.shadow_opacity);
}

test "set_config parses dock header items and keeps unset slots" {
    var cfg = config.Config.init(std.testing.allocator);
    defer cfg.deinit();
    var runtime = try Runtime.init(std.testing.allocator, &cfg);
    defer runtime.deinit();

    const Item = config.Config.DockHeader.Item;
    try runtime.runString("host_api.set_config({ dock_header = { left = { 'title' }, right = { 'bogus', 'edge', 'scope' } } })");
    try std.testing.expect(cfg.dock_header.enabled);
    try std.testing.expectEqualSlices(Item, &.{.title}, cfg.dock_header.left.slice());
    try std.testing.expectEqualSlices(Item, &.{.title}, cfg.dock_header.center.slice());
    try std.testing.expectEqualSlices(Item, &.{ .edge, .scope }, cfg.dock_header.right.slice());
    try runtime.runString("host_api.set_config({ dock_header = false })");
    try std.testing.expect(!cfg.dock_header.enabled);
    try std.testing.expectEqualSlices(Item, &.{.title}, cfg.dock_header.left.slice());
}

test "set_config accepts legacy and canonical unfocused cursors" {
    var cfg = config.Config.init(std.testing.allocator);
    defer cfg.deinit();
    var runtime = try Runtime.init(std.testing.allocator, &cfg);
    defer runtime.deinit();

    try runtime.runString("host_api.set_config({ unfocused_pane = { cursor = 'bar', dim = 0.25 } })");
    try std.testing.expectEqual(ghostty.CursorVisualStyle.bar, cfg.cursor.unfocused.?);
    try runtime.runString("host_api.set_config({ cursor = { unfocused = false, busy = 'underline', rounded = false }, unfocused_pane = { cursor = 'block' } })");
    try std.testing.expectEqual(null, cfg.cursor.unfocused);
    try std.testing.expectEqual(ghostty.CursorVisualStyle.underline, cfg.cursor.busy.?);
    try std.testing.expect(!cfg.cursor.rounded);
    try std.testing.expectEqual(@as(f32, 0.25), cfg.unfocused_pane.dim);
    try runtime.runString("host_api.set_config({ cursor = { busy = false }, unfocused_pane = { cursor = 'block_hollow' } })");
    try std.testing.expectEqual(null, cfg.cursor.busy);
    try std.testing.expectEqual(ghostty.CursorVisualStyle.block_hollow, cfg.cursor.unfocused.?);
}

test "set_config parses cursor thickness, idle timeout and trail overrides" {
    var cfg = config.Config.init(std.testing.allocator);
    defer cfg.deinit();
    var runtime = try Runtime.init(std.testing.allocator, &cfg);
    defer runtime.deinit();
    try runtime.runString("host_api.set_config({cursor={bar_thickness=3,underline_thickness=2,hollow_thickness=1,blink_timeout=2000,trail={decay=450,min_distance=3.5,color='#123456'}}})");
    try std.testing.expectEqual(@as(?u8, 3), cfg.cursor.bar_thickness);
    try std.testing.expectEqual(@as(u8, 2), cfg.cursor.underline_thickness);
    try std.testing.expectEqual(@as(u8, 1), cfg.cursor.hollow_thickness);
    try std.testing.expectEqual(@as(u32, 2000), cfg.cursor.blink_timeout);
    try std.testing.expectEqual(config.Config.Cursor.Trail{ .decay = 450, .min_distance = 3.5, .color = .{ .r = 0x12, .g = 0x34, .b = 0x56 } }, cfg.cursor.trail);
    try runtime.runString("host_api.set_config({cursor={bar_thickness=false,blink_timeout=0,trail={color=false}}})");
    try std.testing.expectEqual(null, cfg.cursor.bar_thickness);
    try std.testing.expectEqual(@as(u32, 0), cfg.cursor.blink_timeout);
    try std.testing.expectEqual(config.Config.Cursor.Trail{ .decay = 450, .min_distance = 3.5 }, cfg.cursor.trail);
}

test "set_config parses background cell opacity" {
    var cfg = config.Config.init(std.testing.allocator);
    defer cfg.deinit();
    var runtime = try Runtime.init(std.testing.allocator, &cfg);
    defer runtime.deinit();

    try runtime.runString("host_api.set_config({ background = { cell_opacity = 0.6 } })");
    try std.testing.expectEqual(@as(f32, 0.6), cfg.background.cell_opacity);
    // Without layers behind the panes, cells stay opaque.
    try std.testing.expectEqual(@as(u8, 255), cfg.background.cellAlpha());
    try runtime.runString("host_api.set_config({ background = { overlay = { color = '#242038' } } })");
    try std.testing.expectEqual(@as(u8, 153), cfg.background.cellAlpha());
    try runtime.runString("host_api.set_config({ background = { cell_opacity = -1 } })");
    try std.testing.expectEqual(@as(u8, 0), cfg.background.cellAlpha());
}

test "set_config parses a background shader" {
    var cfg = config.Config.init(std.testing.allocator);
    defer cfg.deinit();
    var runtime = try Runtime.init(std.testing.allocator, &cfg);
    defer runtime.deinit();

    const first_generation = cfg.custom_shader.generation;
    try runtime.runString("host_api.set_config({ background = { shader = '/tmp/stars.glsl' } })");
    try std.testing.expectEqualStrings("/tmp/stars.glsl", cfg.background.shader.?);
    try std.testing.expect(cfg.custom_shader.generation != first_generation);
    try std.testing.expect(cfg.background.translucentCells());
    try std.testing.expectEqual(@as(f32, 1), cfg.background.shader_brightness);

    try std.testing.expectEqual(@as(u32, 60), cfg.background.shader_max_fps);
    try runtime.runString("host_api.set_config({ background = { shader = { path = '/tmp/waves.glsl', opacity = 0.5, brightness = 0.3, animate = false, max_fps = 30 } } })");
    try std.testing.expectEqualStrings("/tmp/waves.glsl", cfg.background.shader.?);
    try std.testing.expectEqual(@as(f32, 0.5), cfg.background.shader_opacity);
    try std.testing.expectEqual(@as(f32, 0.3), cfg.background.shader_brightness);
    try std.testing.expect(!cfg.background.shader_animate);
    try std.testing.expectEqual(@as(u32, 30), cfg.background.shader_max_fps);
    try runtime.runString("host_api.set_config({ background = { shader = { max_fps = 500 } } })");
    try std.testing.expectEqual(@as(u32, 240), cfg.background.shader_max_fps);
    try runtime.runString("host_api.set_config({ background = { shader = { max_fps = 0 } } })");
    try std.testing.expectEqual(@as(u32, 0), cfg.background.shader_max_fps);
    try runtime.runString("host_api.set_config({ background = { shader = '/tmp/waves.glsl' } })");
    try std.testing.expectEqual(@as(u32, 60), cfg.background.shader_max_fps);

    try runtime.runString("host_api.set_config({ background = { shader = { brightness = -1 } } })");
    try std.testing.expectEqual(@as(f32, 0), cfg.background.shader_brightness);
    try runtime.runString("host_api.set_config({ background = { shader = { brightness = 2 } } })");
    try std.testing.expectEqual(@as(f32, 1), cfg.background.shader_brightness);

    try runtime.runString("host_api.set_config({ background = { shader = false } })");
    try std.testing.expect(cfg.background.shader == null);
    try std.testing.expect(!cfg.background.translucentCells());
}

test "set_config parses background shader render scale" {
    var cfg = config.Config.init(std.testing.allocator);
    defer cfg.deinit();
    var runtime = try Runtime.init(std.testing.allocator, &cfg);
    defer runtime.deinit();

    try std.testing.expectEqual(@as(f32, 1), cfg.background.shader_render_scale);
    try runtime.runString("host_api.set_config({ background = { shader = { path = '/tmp/waves.glsl', render_scale = 0.5 } } })");
    try std.testing.expectEqual(@as(f32, 0.5), cfg.background.shader_render_scale);
    try runtime.runString("host_api.set_config({ background = { shader = { render_scale = 0/0 } } })");
    try std.testing.expectEqual(@as(f32, 0.5), cfg.background.shader_render_scale);
    try runtime.runString("host_api.set_config({ background = { shader = { render_scale = 0.1 } } })");
    try std.testing.expectEqual(@as(f32, 0.25), cfg.background.shader_render_scale);
    try runtime.runString("host_api.set_config({ background = { shader = '/tmp/waves.glsl' } })");
    try std.testing.expectEqual(@as(f32, 1), cfg.background.shader_render_scale);
}

test "set_config parses background shader unfocused refresh cap" {
    var cfg = config.Config.init(std.testing.allocator);
    defer cfg.deinit();
    var runtime = try Runtime.init(std.testing.allocator, &cfg);
    defer runtime.deinit();

    try std.testing.expectEqual(@as(?u32, null), cfg.background.shader_unfocused_max_fps);
    try runtime.runString("host_api.set_config({ background = { shader = { path = '/tmp/waves.glsl', unfocused_max_fps = 0 } } })");
    try std.testing.expectEqual(@as(?u32, 0), cfg.background.shader_unfocused_max_fps);
    try runtime.runString("host_api.set_config({ background = { shader = { unfocused_max_fps = 500 } } })");
    try std.testing.expectEqual(@as(?u32, 240), cfg.background.shader_unfocused_max_fps);
    try runtime.runString("host_api.set_config({ background = { shader = '/tmp/waves.glsl' } })");
    try std.testing.expectEqual(@as(?u32, null), cfg.background.shader_unfocused_max_fps);
}

test "set_config parses custom shaders in order" {
    var cfg = config.Config.init(std.testing.allocator);
    defer cfg.deinit();
    var runtime = try Runtime.init(std.testing.allocator, &cfg);
    defer runtime.deinit();

    try runtime.runString("host_api.set_config({ custom_shader = { '/tmp/a.glsl', '/tmp/b.glsl' }, shader_animation = 'always' })");
    try std.testing.expectEqual(@as(usize, 2), cfg.custom_shader.paths.items.len);
    try std.testing.expectEqualStrings("/tmp/a.glsl", cfg.custom_shader.paths.items[0]);
    try std.testing.expectEqualStrings("/tmp/b.glsl", cfg.custom_shader.paths.items[1]);
    try std.testing.expectEqual(config.Config.CustomShader.Animation.always, cfg.custom_shader.animation);

    const first_generation = cfg.custom_shader.generation;
    try runtime.runString("host_api.set_config({ custom_shader = '/tmp/c.glsl', shader_animation = false })");
    try std.testing.expect(cfg.custom_shader.generation != first_generation);
    try std.testing.expectEqual(@as(usize, 1), cfg.custom_shader.paths.items.len);
    try std.testing.expectEqualStrings("/tmp/c.glsl", cfg.custom_shader.paths.items[0]);
    try std.testing.expectEqual(config.Config.CustomShader.Animation.off, cfg.custom_shader.animation);

    try runtime.runString("host_api.set_config({ custom_shader = false })");
    try std.testing.expectEqual(@as(usize, 0), cfg.custom_shader.paths.items.len);
}

test "set_config toggles window placement restoration" {
    var cfg = config.Config.init(std.testing.allocator);
    defer cfg.deinit();
    var runtime = try Runtime.init(std.testing.allocator, &cfg);
    defer runtime.deinit();
    try std.testing.expect(cfg.restore_window_placement);
    try runtime.runString("host_api.set_config({ restore_window_placement = false })");
    try std.testing.expect(!cfg.restore_window_placement);
    runtime.markGuiReady();
    try runtime.runString("host_api.set_config({ restore_window_placement = true })");
    try std.testing.expect(cfg.restore_window_placement);
}

test "spawn filter bridge commits valid results atomically and preserves stack" {
    var cfg = config.Config.init(std.testing.allocator);
    defer cfg.deinit();
    var runtime = try Runtime.init(std.testing.allocator, &cfg);
    defer runtime.deinit();
    try runtime.runString("assert(host_api.now_ms() > 0)");
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    var spec: @import("pty/spawn_spec.zig").SpawnSpec = .{
        .shell = "/bin/sh",
        .domain = "local",
        .cwd = "/original",
        .env_block = "TERM=xterm-256color\x00EDITOR=vi\x00\x00",
    };
    try runtime.runString(
        \\hollow = {_filter_spawn = function(spec)
        \\  assert(spec.shell == '/bin/sh' and spec.domain == 'local')
        \\  assert(spec.cwd == '/original' and spec.env.EDITOR == 'vi')
        \\  spec.cwd = '/project'
        \\  spec.env.EDITOR = 'nvim'
        \\  spec.env.EMPTY = ''
        \\  return spec
        \\end}
    );
    const top = runtime.context.api.get_top(runtime.state);
    try runtime.filterSpawn(arena.allocator(), &spec);
    try std.testing.expectEqualStrings("/project", spec.cwd.?);
    try std.testing.expect(std.mem.indexOf(u8, spec.env_block, "EDITOR=nvim\x00") != null);
    try std.testing.expect(std.mem.indexOf(u8, spec.env_block, "EMPTY=\x00") != null);
    try std.testing.expect(std.mem.endsWith(u8, spec.env_block, "\x00\x00"));
    const previous = spec;
    try runtime.runString("hollow._filter_spawn = function(s) s.cwd = '/bad'; s.env.BAD = 1; return s end");
    try std.testing.expectError(error.InvalidSpawnSpec, runtime.filterSpawn(arena.allocator(), &spec));
    try std.testing.expectEqualStrings(previous.cwd.?, spec.cwd.?);
    try std.testing.expectEqualStrings(previous.env_block, spec.env_block);
    try runtime.runString("hollow._filter_spawn = nil");
    try runtime.filterSpawn(arena.allocator(), &spec);
    try std.testing.expectEqual(top, runtime.context.api.get_top(runtime.state));
}

test "tab action bridge preserves target and Lua stack" {
    var cfg = config.Config.init(std.testing.allocator);
    defer cfg.deinit();
    var runtime = try Runtime.init(std.testing.allocator, &cfg);
    defer runtime.deinit();
    try runtime.runString(
        \\received = {}
        \\hollow = {action = {close_tab = function(opts)
        \\  received[#received + 1] = opts.tab_id
        \\end}}
    );
    const api = runtime.context.api;
    const top = api.get_top(runtime.state);
    try std.testing.expect(runtime.invokeTabAction("close_tab", 201));
    try std.testing.expect(runtime.invokeTabAction("close_tab", 202));
    try std.testing.expect(!runtime.invokeTabAction("missing", 201));
    try std.testing.expectEqual(top, api.get_top(runtime.state));
    try runtime.runString("assert(#received == 2 and received[1] == 201 and received[2] == 202)");
    try runtime.runString("hollow = nil");
    try std.testing.expect(!runtime.invokeTabAction("close_tab", 201));
    try std.testing.expectEqual(top, api.get_top(runtime.state));
}

test "command state crosses runtime recreation without losing numeric pane IDs" {
    var cfg = config.Config.init(std.testing.allocator);
    defer cfg.deinit();
    var saved: std.json.Value = undefined;
    {
        var runtime = try Runtime.init(std.testing.allocator, &cfg);
        defer runtime.deinit();
        try runtime.runString(
            \\hollow = { term = { _export_command_states = function()
            \\  return {{pane_id = 101, pid = 4242,
            \\    running = {command = "sleep 60", cwd = "/origin", started_at_ms = 1000},
            \\    last = {command = "false", status = 1, took_ms = 25}}}
            \\end } }
        );
        saved = try runtime.exportCommandStates();
    }
    defer deinitJsonValue(std.testing.allocator, saved);
    var runtime = try Runtime.init(std.testing.allocator, &cfg);
    defer runtime.deinit();
    try runtime.runString(
        \\hollow = {term = {_restore_command_states = function(entries)
        \\  local entry = entries[1]
        \\  assert(entry.pane_id == 101 and entry.pid == 4242)
        \\  assert(entry.running.command == "sleep 60")
        \\  assert(entry.running.cwd == "/origin" and entry.running.started_at_ms == 1000)
        \\  assert(entry.last.command == "false" and entry.last.status == 1 and entry.last.took_ms == 25)
        \\end}}
    );
    try runtime.restoreCommandStates(saved);
}

test "activity state survives Lua reload when both bundled UI plugins are replaced" {
    const allocator = std.testing.allocator;
    var cfg = config.Config.init(allocator);
    defer cfg.deinit();
    var saved: std.json.Value = undefined;
    var previous_generation: u64 = 0;
    {
        var runtime = try testPackagedLuaRuntime(allocator, &cfg);
        defer runtime.deinit();
        previous_generation = runtime.generation;
        try std.testing.expect(previous_generation != 0);
        try runtime.runString(
            \\hollow.plugins._finalize()
            \\assert(type(hollow.ui.activity.open) == "function")
            \\assert(type(hollow.ui.workspace.known_workspaces()) == "table")
            \\hollow._emit_builtin_event("window:blurred", {})
            \\hollow.ui.notify.info("retained notification")
            \\hollow.ui.notify.error("dismissed error")
            \\hollow.activity.dismiss(2)
        );
        saved = try runtime.exportActivityState();
    }
    defer deinitJsonValue(allocator, saved);
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    try tmp.dir.createDirPath(io.get(), "workspace_switcher/lua");
    try tmp.dir.writeFile(io.get(), .{
        .sub_path = "workspace_switcher/lua/workspace_switcher.lua",
        .data =
        \\local hollow = require("hollow")
        \\return { setup = function()
        \\  hollow.action.register("workspace_switcher", {
        \\    keys = { "<C-S-p>" }, run = function() return "local workspace picker" end,
        \\  })
        \\  hollow.action.register("activity_center", {
        \\    keys = { "<C-S-.>" }, run = function() return "local activity viewer" end,
        \\  })
        \\end }
        ,
    });
    const plugin_path = try tmp.dir.realPathFileAlloc(io.get(), "workspace_switcher", allocator);
    defer allocator.free(plugin_path);

    var runtime = try testPackagedLuaRuntime(allocator, &cfg);
    defer runtime.deinit();
    // Surface IDs/revisions restart in Lua, but native cache identity must not.
    try std.testing.expect(runtime.generation > previous_generation);
    const api = runtime.context.api;
    api.push_lstring(runtime.state, plugin_path.ptr, plugin_path.len);
    api.set_field(runtime.state, LUA_GLOBALSINDEX, "test_plugin_path");
    try runtime.runString(
        \\hollow.keymap.set("<C-S-p>", "new_tab")
        \\hollow.plugins.setup({
        \\  bundled = { activity_center = { enabled = false }, workspace_switcher = { enabled = false } },
        \\  plugins = { test_plugin_path },
        \\})
        \\hollow.plugins._finalize()
        \\local statuses = {}
        \\for _, plugin in ipairs(hollow.plugins.list()) do
        \\  statuses[plugin.source .. "/" .. plugin.id] = plugin.status
        \\end
        \\assert(statuses["bundled/activity_center"] == "disabled")
        \\assert(statuses["bundled/workspace_switcher"] == "disabled")
        \\assert(statuses["local/workspace_switcher"] == "loaded")
        \\assert(hollow.ui.activity == nil and hollow.ui.workspace.topbar_button() == nil)
        \\assert(hollow.action.workspace_switcher() == "local workspace picker")
        \\assert(hollow.action.activity_center() == "local activity viewer")
        \\assert(hollow.keymap.get("<C-S-p>") == "new_tab")
        \\assert(hollow.keymap.get("<C-S-.>") == "activity_center")
    );
    try runtime.restoreActivityState(saved);
    try runtime.runString(
        \\local entries = hollow.activity.list({view = "history"})
        \\assert(#entries == 2 and entries[1].id == 2 and entries[1].pending == false)
        \\assert(entries[2].id == 1 and entries[2].message == "retained notification")
        \\assert(hollow.activity.summary().count == 1)
        \\hollow.ui.notify.info("new notification")
        \\assert(hollow.activity.list({view = "history"})[1].id == 3)
    );
}

test "activity query returns JSON arrays and full filtered content without acknowledgement" {
    var cfg = config.Config.init(std.testing.allocator);
    defer cfg.deinit();
    var runtime = try Runtime.init(std.testing.allocator, &cfg);
    defer runtime.deinit();
    try runtime.runString(@embedFile("lua/core.lua"));
    const empty = try runtime.queryActivities(.{ .view = "inbox" });
    defer deinitJsonValue(std.testing.allocator, empty);
    try std.testing.expect(empty == .array);
    try std.testing.expectEqual(@as(usize, 0), empty.array.items.len);
    try runtime.runString(
        \\hollow._emit_builtin_event("window:blurred", {})
        \\hollow.ui.notify.error("full message\nsecond line", {title = "Task"})
    );
    const entries = try runtime.queryActivities(.{ .view = "history", .activity_kind = "notification", .level = "error" });
    defer deinitJsonValue(std.testing.allocator, entries);
    try std.testing.expect(entries == .array);
    try std.testing.expectEqual(@as(usize, 1), entries.array.items.len);
    try std.testing.expectEqualStrings("full message\nsecond line", entries.array.items[0].object.get("message").?.string);
    var typed = try std.json.parseFromValue([]const @import("command/results.zig").Activity, std.testing.allocator, entries, .{ .ignore_unknown_fields = true });
    defer typed.deinit();
    try std.testing.expect(typed.value[0].pending.?);
    try runtime.runString("assert(hollow.activity.summary().count == 1)");
}

test "clipboard bridge rejects writes without application callbacks" {
    var cfg = config.Config.init(std.testing.allocator);
    defer cfg.deinit();
    var runtime = try Runtime.init(std.testing.allocator, &cfg);
    defer runtime.deinit();
    try runtime.runString(
        \\assert(type(host_api.clipboard_write) == "function")
        \\assert(host_api.clipboard_write("hello\nworld") == false)
        \\assert(host_api.clipboard_write({}) == false)
        \\assert(host_api.clipboard_read() == "")
    );
}

test "overlay segment padding parses and contributes to row insets" {
    var cfg = config.Config.init(std.testing.allocator);
    defer cfg.deinit();
    var runtime = try Runtime.init(std.testing.allocator, &cfg);
    defer runtime.deinit();
    try runtime.runString(
        \\padding_segments = {
        \\  {text = "pill", padding = {left = 8, right = 8, top = 3, bottom = 3}},
        \\  {text = "plain"},
        \\  {text = "invalid", padding = {left = -1, right = math.huge, top = 0/0}},
        \\}
    );
    const api = runtime.context.api;
    api.get_field(runtime.state, LUA_GLOBALSINDEX, "padding_segments");
    defer pop(api, runtime.state, 1);
    var segments: [4]bar.Segment = undefined;
    var text: [128]u8 = undefined;
    const parsed = parseSegmentArray(api, runtime.state, &segments, &text, -1);
    try std.testing.expectEqual(@as(usize, 3), parsed.len);
    try std.testing.expectEqual(@as(f32, 8), parsed[0].padding.left);
    try std.testing.expectEqual(@as(f32, 8), parsed[0].padding.right);
    try std.testing.expectEqual(@as(f32, 0), parsed[1].padding.left);
    try std.testing.expectEqual(@as(f32, 0), parsed[2].padding.left);
    try std.testing.expectEqual(@as(f32, 0), parsed[2].padding.right);
    const padding = bar.rowPadding(parsed);
    try std.testing.expectEqual(@as(f32, 3), padding.top);
    try std.testing.expectEqual(@as(f32, 3), padding.bottom);
    const stack_top = api.get_top(runtime.state);
    const truncated = parseSegmentArray(api, runtime.state, segments[0..1], &text, -1);
    try std.testing.expectEqual(@as(usize, 1), truncated.len);
    try std.testing.expectEqual(stack_top, api.get_top(runtime.state));
}

test "session borrowers operation callback reports persistent open failure and recovery details" {
    var cfg = config.Config.init(std.testing.allocator);
    defer cfg.deinit();
    var runtime = try Runtime.initForTests(std.testing.allocator, &cfg);
    defer runtime.deinit();
    try runtime.runString("results = {}; function record(value) results[#results + 1] = value end");
    const api = runtime.context.api;
    inline for (.{
        OperationCallbackPayload{ .failure = .{ .reason = "Rejected", .outcome = "rejected", .remote = "SessionNotFound" } },
        OperationCallbackPayload{ .failure = .{ .reason = "Disconnected", .outcome = "uncertain", .session_id = "0123456789abcdef0123456789abcdef" } },
    }) |payload| {
        api.get_field(runtime.state, LUA_GLOBALSINDEX, "record");
        runtime.invokeOperationCallback(api.ref(runtime.state, LUA_REGISTRYINDEX), false, payload);
    }
    try runtime.runString(
        \\local missing, lost = results[1], results[2]
        \\assert(missing.success == false and missing.status == "session_not_found")
        \\assert(missing.error == "Rejected" and missing.outcome == "rejected" and missing.remote == "SessionNotFound")
        \\assert(lost.status == "session_open_failed" and lost.outcome == "uncertain" and lost.remote == nil)
        \\assert(missing.session_id == nil and lost.session_id == "0123456789abcdef0123456789abcdef")
    );
}

test "session borrowers workspace close reports session identity and startup restore" {
    var cfg = config.Config.init(std.testing.allocator);
    defer cfg.deinit();
    var runtime = try Runtime.initForTests(std.testing.allocator, &cfg);
    defer runtime.deinit();
    try runtime.runString(
        \\closed = {}
        \\hollow = {
        \\  _emit_builtin_event = function(name, payload) closed[#closed + 1] = payload end,
        \\  _session_startup = function(domain) startup_domain = domain; return domain == "main" end,
        \\}
    );
    runtime.emitBuiltInEvent("workspace:closed", .{ .workspace_closed = .{ .name = "work" } });
    runtime.emitBuiltInEvent("workspace:closed", .{ .workspace_closed = .{ .session_id = "s1", .session_host = "h1", .session_ended = true } });
    runtime.emitBuiltInEvent("workspace:closed", .{ .workspace_closed = .{ .session_id = "s2" } });
    runtime.emitBuiltInEvent("session:handoff", .{ .session_handoff = .{ .from = "0123456789ab", .to = "ba9876543210", .ok = true } });
    try std.testing.expect(runtime.emitBuiltInEventChecked("session:notice", .{ .session_notice = .{ .id = 7, .connecting = true, .level = "info", .title = "Connecting", .message = "a\nb" } }));
    runtime.emitBuiltInEvent("session:notice", .{ .session_notice = .{ .id = 7, .close = true, .title = "unused" } });
    try std.testing.expect(runtime.sessionStartup("main"));
    try runtime.runString(
        \\local named, ended, detached = closed[1], closed[2], closed[3]
        \\assert(named.name == "work" and named.session_id == nil and named.session_ended == nil)
        \\assert(ended.name == nil and ended.session_id == "s1" and ended.session_host == "h1" and ended.session_ended == true)
        \\assert(detached.session_id == "s2" and detached.session_host == nil and detached.session_ended == false)
        \\assert(closed[4].from == "0123456789ab" and closed[4].to == "ba9876543210" and closed[4].ok == true)
        \\local shown, gone = closed[5], closed[6]
        \\assert(shown.id == 7 and shown.connecting == true and shown.level == "info" and shown.title == "Connecting" and shown.message == "a\nb")
        \\assert(gone.id == 7 and gone.close == true and gone.title == nil)
        \\assert(startup_domain == "main")
    );
    try std.testing.expect(!runtime.sessionStartup(null));
    try runtime.runString("hollow._session_startup = nil");
    try std.testing.expect(!runtime.sessionStartup("main"));
}

test "HTP bridge forwards receipt timestamp and cwd" {
    var cfg = config.Config.init(std.testing.allocator);
    defer cfg.deinit();
    var runtime = try Runtime.init(std.testing.allocator, &cfg);
    defer runtime.deinit();
    try runtime.runString(
        \\hollow = {htp = {_handle_emit = function(channel, payload, pane_id, received_at_ms, received_cwd)
        \\  assert(channel == "command_started" and payload == nil and pane_id == 101)
        \\  assert(received_at_ms == 1000 and received_cwd == "/origin")
        \\  return true
        \\end}}
    );
    const result = try runtime.dispatchHtpEvent(101, "command_started", null, 1000, "/origin");
    try std.testing.expect(result.success);
}

test "pane lifecycle bridge preserves zero and unknown exit status" {
    var cfg = config.Config.init(std.testing.allocator);
    defer cfg.deinit();
    var runtime = try Runtime.init(std.testing.allocator, &cfg);
    defer runtime.deinit();
    try runtime.runString(
        \\received = {}
        \\hollow = {_emit_builtin_event = function(name, payload)
        \\  received[#received + 1] = {name = name, payload = payload}
        \\end}
    );
    runtime.emitBuiltInEvent("term:pane_created", .{ .pane_id = 101 });
    runtime.emitBuiltInEvent("term:pane_exited", .{ .pane_exited = .{ .pane_id = 101, .status = 0 } });
    runtime.emitBuiltInEvent("term:pane_exited", .{ .pane_exited = .{ .pane_id = 102, .status = null } });
    runtime.emitBuiltInEvent("term:pane_closed", .{ .pane_id = 101 });
    try runtime.runString(
        \\assert(#received == 4)
        \\assert(received[1].name == "term:pane_created" and received[1].payload.pane_id == 101)
        \\assert(received[2].payload.status == 0)
        \\assert(received[3].payload.status == nil and received[3].payload.pane_id == 102)
        \\assert(received[4].name == "term:pane_closed" and received[4].payload.pane_id == 101)
    );
}

test "native process bridge owns argv and returns structured results" {
    if (@import("builtin").os.tag == .windows) return error.SkipZigTest;
    var cfg = config.Config.init(std.testing.allocator);
    defer cfg.deinit();
    var runtime = try Runtime.init(std.testing.allocator, &cfg);
    defer runtime.deinit();
    try runtime.runString(
        \\job_id = assert(host_api.process_start({
        \\  cmd = {"/bin/sh", "-c", "printf '%s' \"$HOLLOW_JOB_TEST\"; printf problem >&2; exit 7"},
        \\  cwd = "/tmp", env = {HOLLOW_JOB_TEST = "owned-value"}, timeout_ms = 2000,
        \\}))
        \\collectgarbage("collect")
    );
    runtime.context.process_jobs[0].?.future.?.await(io.get());
    try runtime.runString(
        \\local result = host_api.process_poll(job_id)
        \\assert(result.code == 7)
        \\assert(result.stdout == "owned-value")
        \\assert(result.stderr == "problem")
        \\assert(result.error == nil)
    );
    try std.testing.expect(runtime.context.process_jobs[0] == null);
}
