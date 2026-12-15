const std = @import("std");
const bar = @import("../ui/bar.zig");
const config = @import("../config.zig");
const ghostty = @import("../term/ghostty.zig");
const io = @import("../io.zig");
const pane_controls = @import("../ui/pane_controls.zig");
const platform = @import("../platform.zig");
const bridge = @import("../lua_bridge.zig");
const config_mod = @import("config.zig");
const payload_mod = @import("payload.zig");
const process_mod = @import("process.zig");
const term_mod = @import("term.zig");
const ui_mod = @import("ui.zig");

const Runtime = bridge.Runtime;
const State = bridge.State;
const Api = bridge.Api;
const LuaType = bridge.LuaType;
const TimedCallback = bridge.TimedCallback;
const HtpQueryResult = bridge.HtpQueryResult;
const OperationCallbackPayload = bridge.OperationCallbackPayload;
const MenuAction = bridge.MenuAction;
const applyBackgroundTable = config_mod.applyBackgroundTable;
const absoluteIndex = bridge.absoluteIndex;
const pop = bridge.pop;
const LUA_REGISTRYINDEX = bridge.LUA_REGISTRYINDEX;
const LUA_GLOBALSINDEX = bridge.LUA_GLOBALSINDEX;
const luaModuleName = bridge.luaModuleName;
const bundledEntrypointId = bridge.bundledEntrypointId;
const isBundledAutoload = bridge.isBundledAutoload;
const deinitJsonValue = bridge.deinitJsonValue;
const parseHexColor = config_mod.parseHexColor;
const parseSegmentArray = payload_mod.parseSegmentArray;
const parseCommandString = process_mod.parseCommandString;
const freeOwnedArgv = process_mod.freeOwnedArgv;
const shellCommandFromArgv = process_mod.shellCommandFromArgv;
const remoteShellCommandFromArgv = process_mod.remoteShellCommandFromArgv;
const powershellCommandFromArgv = process_mod.powershellCommandFromArgv;
const cmdCommandFromArgv = process_mod.cmdCommandFromArgv;
const paneIdFromLuaNumber = term_mod.paneIdFromLuaNumber;
const monthName = ui_mod.monthName;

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
    try runtime.runEmbeddedLuaFile("core.lua", @embedFile("../lua/core.lua"), "core.lua");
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

test "pane ID conversion rejects invalid Lua numbers" {
    try std.testing.expectEqual(@as(?usize, 101), paneIdFromLuaNumber(101));
    try std.testing.expectEqual(@as(?usize, null), paneIdFromLuaNumber(0));
    try std.testing.expectEqual(@as(?usize, null), paneIdFromLuaNumber(-1));
    try std.testing.expectEqual(@as(?usize, null), paneIdFromLuaNumber(101.5));
    try std.testing.expectEqual(@as(?usize, null), paneIdFromLuaNumber(std.math.nan(f64)));
    try std.testing.expectEqual(@as(?usize, null), paneIdFromLuaNumber(9007199254740992));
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
    try runtime.runString(@embedFile("../lua/core.lua"));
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
    var spec: @import("../pty/spawn_spec.zig").SpawnSpec = .{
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
    try runtime.runString(@embedFile("../lua/core.lua"));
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
    var typed = try std.json.parseFromValue([]const @import("../command/results.zig").Activity, std.testing.allocator, entries, .{ .ignore_unknown_fields = true });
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
