const std = @import("std");
const ProcessJob = @import("../process_jobs.zig").Job;
const host_lua = @import("../host/lua.zig");
const io = @import("../io.zig");
const platform = @import("../platform.zig");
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
const luaFunctionFieldRef = bridge.luaFunctionFieldRef;
const deinitJsonValue = bridge.deinitJsonValue;
const luaStringField = @import("config.zig").luaStringField;
const luaNonNegativeIntegerField = @import("term.zig").luaNonNegativeIntegerField;
const luaValueToJson = payload_mod.luaValueToJson;
const pushJsonValue = payload_mod.pushJsonValue;
const pushOwnedString = payload_mod.pushOwnedString;

pub const WslDistroCache = struct {
    mutex: io.Mutex = .{},
    distros: std.ArrayListUnmanaged([]u8) = .empty,
    loading: bool = false,
    loaded: bool = false,

    pub fn ensureStarted(self: *WslDistroCache) void {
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

pub var wsl_distro_cache = WslDistroCache{};

pub fn parseWslDistroList(allocator: std.mem.Allocator, stdout: []const u8) !std.ArrayListUnmanaged([]u8) {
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

pub const ChildRunOptions = struct {
    hide_window: bool = true,
};

pub fn runChildProcess(allocator: std.mem.Allocator, argv: []const []const u8, cwd: ?[]const u8, opts: ChildRunOptions) !std.process.RunResult {
    return std.process.run(allocator, io.get(), .{
        .argv = argv,
        .cwd = if (cwd) |path| .{ .path = path } else .inherit,
        .create_no_window = opts.hide_window,
        .stdout_limit = .limited(50 * 1024),
        .stderr_limit = .limited(50 * 1024),
    });
}

pub fn luaChildRunOptions(api: Api, state: *State, idx: c_int) ChildRunOptions {
    const abs_idx = absoluteIndex(api, state, idx);
    if (@as(LuaType, @fromBackingInt(@intCast(api.value_type(state, abs_idx)))) != .table) return .{};

    var opts = ChildRunOptions{};
    api.get_field(state, abs_idx, "hide_window");
    opts.hide_window = api.to_boolean(state, -1) != 0;
    pop(api, state, 1);
    return opts;
}

pub fn childRunResultToLua(state: *State, api: Api, result: std.process.RunResult, err_label: [*:0]const u8) c_int {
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

pub fn l_list_wsl_distros(state: *State) callconv(.c) c_int {
    const ctx = bridgeContext(state);
    const api = ctx.api;

    wsl_distro_cache.ensureStarted();
    wsl_distro_cache.snapshotToLua(state, api);
    return 1;
}

pub fn l_read_dir(state: *State) callconv(.c) c_int {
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

pub fn l_data_dir(state: *State) callconv(.c) c_int {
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

pub fn l_glob(state: *State) callconv(.c) c_int {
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

pub fn l_is_dir(state: *State) callconv(.c) c_int {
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

pub fn l_mkdir_p(state: *State) callconv(.c) c_int {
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

pub fn l_read_file(state: *State) callconv(.c) c_int {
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

pub fn l_write_file(state: *State) callconv(.c) c_int {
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

pub fn l_path_exists(state: *State) callconv(.c) c_int {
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

pub fn l_default_config_path(state: *State) callconv(.c) c_int {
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

pub fn l_json_encode(state: *State) callconv(.c) c_int {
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

pub fn l_json_decode(state: *State) callconv(.c) c_int {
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

pub fn l_run_child_process(state: *State) callconv(.c) c_int {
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

pub fn l_run_process(state: *State) callconv(.c) c_int {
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

pub fn l_run_domain_process(state: *State) callconv(.c) c_int {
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

pub fn parseCommandString(command: []const u8) ![]const []const u8 {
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

pub fn freeOwnedArgv(argv: []const []const u8) void {
    for (argv) |item| std.heap.page_allocator.free(item);
    std.heap.page_allocator.free(argv);
}

pub fn shellCommandFromArgv(args: []const []const u8) ![]u8 {
    var buffer = std.ArrayList(u8).empty;
    errdefer buffer.deinit(std.heap.page_allocator);

    for (args, 0..) |arg, index| {
        if (index != 0) try buffer.append(std.heap.page_allocator, ' ');
        try appendShellQuoted(&buffer, arg);
    }

    return try buffer.toOwnedSlice(std.heap.page_allocator);
}

pub fn remoteShellCommandFromArgv(args: []const []const u8, cwd: ?[]const u8) ![]u8 {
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

pub fn powershellCommandFromArgv(args: []const []const u8) ![]u8 {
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

pub fn cmdCommandFromArgv(args: []const []const u8) ![]u8 {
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

pub fn l_host_connect(state: *State) callconv(.c) c_int {
    return host_lua.connect(bridgeContext(state), state);
}
pub fn l_host_status(state: *State) callconv(.c) c_int {
    return host_lua.status(bridgeContext(state), state);
}
pub fn l_host_close(state: *State) callconv(.c) c_int {
    return host_lua.close(bridgeContext(state), state);
}
pub fn l_host_start(state: *State) callconv(.c) c_int {
    return host_lua.start(bridgeContext(state), state);
}
pub fn l_host_poll(state: *State) callconv(.c) c_int {
    return host_lua.poll(bridgeContext(state), state);
}
pub fn l_host_cancel(state: *State) callconv(.c) c_int {
    return host_lua.cancel(bridgeContext(state), state);
}

pub fn l_process_start(state: *State) callconv(.c) c_int {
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

pub fn l_term_job_request(state: *State) callconv(.c) c_int {
    return termRequest(state, &.{ "job_spawn", "job_get", "job_output", "job_cleanup" });
}

pub fn termRequest(state: *State, kinds: []const []const u8) c_int {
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
    const command = @import("../command.zig");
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

pub fn l_process_cancel(state: *State) callconv(.c) c_int {
    const ctx = bridgeContext(state);
    if (processSlot(ctx, state)) |slot| if (ctx.process_jobs[slot]) |job| {
        job.cancel();
    };
    return 0;
}

pub fn l_process_poll(state: *State) callconv(.c) c_int {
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
