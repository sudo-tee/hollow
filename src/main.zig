const std = @import("std");
const builtin = @import("builtin");
const build_options = @import("build_options");
const native_cli = @import("native_cli.zig");
const font_config = @import("render/font_config.zig");
const io = @import("io.zig");
const platform = @import("platform.zig");

const win32 = if (builtin.os.tag == .windows) struct {
    const BOOL = i32;
    const DWORD = u32;
    const HANDLE = ?*anyopaque;
    const ATTACH_PARENT_PROCESS: DWORD = 0xFFFF_FFFF;
    const STD_OUTPUT_HANDLE: DWORD = @bitCast(@as(i32, -11));
    const STD_ERROR_HANDLE: DWORD = @bitCast(@as(i32, -12));
    const INVALID_HANDLE_VALUE: HANDLE = @ptrFromInt(@as(usize, @bitCast(@as(isize, -1))));

    pub extern "kernel32" fn AttachConsole(dwProcessId: DWORD) callconv(.winapi) BOOL;
    pub extern "kernel32" fn CreateProcessW(lpApplicationName: ?LPWSTR, lpCommandLine: ?LPWSTR, lpProcessAttributes: ?*SECURITY_ATTRIBUTES, lpThreadAttributes: ?*SECURITY_ATTRIBUTES, bInheritHandles: BOOL, dwCreationFlags: DWORD, lpEnvironment: ?*anyopaque, lpCurrentDirectory: ?LPWSTR, lpStartupInfo: *STARTUPINFOW, lpProcessInformation: *PROCESS_INFORMATION) callconv(.winapi) BOOL;
    pub extern "kernel32" fn CreateMutexW(lpMutexAttributes: ?*SECURITY_ATTRIBUTES, bInitialOwner: BOOL, lpName: ?[*:0]const u16) callconv(.winapi) HANDLE;
    pub extern "kernel32" fn GetStdHandle(nStdHandle: DWORD) callconv(.winapi) HANDLE;
    pub extern "kernel32" fn CloseHandle(hObject: HANDLE) callconv(.winapi) BOOL;
    pub extern "kernel32" fn ReleaseMutex(hMutex: HANDLE) callconv(.winapi) BOOL;
    pub extern "kernel32" fn WaitForSingleObject(hHandle: HANDLE, dwMilliseconds: DWORD) callconv(.winapi) DWORD;

    const LPWSTR = [*:0]u16;
    const SECURITY_ATTRIBUTES = extern struct {
        nLength: DWORD,
        lpSecurityDescriptor: ?*anyopaque,
        bInheritHandle: BOOL,
    };
    const STARTUPINFOW = extern struct {
        cb: DWORD,
        lpReserved: ?LPWSTR,
        lpDesktop: ?LPWSTR,
        lpTitle: ?LPWSTR,
        dwX: DWORD,
        dwY: DWORD,
        dwXSize: DWORD,
        dwYSize: DWORD,
        dwXCountChars: DWORD,
        dwYCountChars: DWORD,
        dwFillAttribute: DWORD,
        dwFlags: DWORD,
        wShowWindow: u16,
        cbReserved2: u16,
        lpReserved2: ?[*]u8,
        hStdInput: HANDLE,
        hStdOutput: HANDLE,
        hStdError: HANDLE,
    };
    const PROCESS_INFORMATION = extern struct {
        hProcess: HANDLE,
        hThread: HANDLE,
        dwProcessId: DWORD,
        dwThreadId: DWORD,
    };

    const CREATE_UNICODE_ENVIRONMENT: DWORD = 0x00000400;
    const INFINITE: DWORD = 0xFFFF_FFFF;
    const WAIT_ABANDONED: DWORD = 0x0000_0080;
    const WAIT_OBJECT_0: DWORD = 0x0000_0000;
} else struct {};

var g_log_file: ?std.Io.File = null;
var g_log_named_mutex: ?*anyopaque = null;
var g_log_mutex: std.Io.Mutex = .init;
threadlocal var g_log_recursion_depth: usize = 0;
const LogLock = enum { none, file, named_mutex };

pub const std_options: std.Options = .{
    .logFn = fileLogFn,
    .enable_segfault_handler = true,
};

fn initLogProcessLock() void {
    if (comptime builtin.os.tag == .windows) {
        g_log_named_mutex = win32.CreateMutexW(null, 0, std.unicode.utf8ToUtf16LeStringLiteral("Local\\HollowLog"));
    }
}

fn deinitLogProcessLock() void {
    if (comptime builtin.os.tag == .windows) {
        if (g_log_named_mutex) |mutex| _ = win32.CloseHandle(mutex);
        g_log_named_mutex = null;
    }
}

fn lockLogFile(file: std.Io.File) LogLock {
    if (comptime builtin.os.tag == .windows) {
        const mutex = g_log_named_mutex orelse return .none;
        const result = win32.WaitForSingleObject(mutex, win32.INFINITE);
        if (result == win32.WAIT_OBJECT_0 or result == win32.WAIT_ABANDONED) return .named_mutex;
        return .none;
    }
    file.lock(io.get(), .exclusive) catch return .none;
    return .file;
}

fn unlockLogFile(file: std.Io.File, lock: LogLock) void {
    switch (lock) {
        .none => {},
        .file => file.unlock(io.get()),
        .named_mutex => {
            if (comptime builtin.os.tag == .windows) {
                if (g_log_named_mutex) |mutex| {
                    _ = win32.ReleaseMutex(mutex);
                }
            }
        },
    }
}

fn seekLogWriterToEnd(file: std.Io.File, writer: *std.Io.File.Writer) bool {
    const stat = file.stat(io.get()) catch return false;
    writer.seekTo(stat.size) catch return false;
    return true;
}

fn openLogFile() ?std.Io.File {
    const allocator = std.heap.page_allocator;
    const log_dir = if (builtin.os.tag == .windows or builtin.os.tag == .linux)
        platform.userDataDir(allocator) catch return null
    else
        platform.selfExeDir(allocator) catch return null;
    defer allocator.free(log_dir);
    std.Io.Dir.cwd().createDirPath(io.get(), log_dir) catch {};
    const log_path = std.fs.path.join(allocator, &.{ log_dir, "hollow.log" }) catch return null;
    defer allocator.free(log_path);
    return std.Io.Dir.createFileAbsolute(io.get(), log_path, .{ .read = true, .truncate = false }) catch null;
}

fn writeLogLine(prefix: []const u8, text: []const u8) void {
    if (g_log_file) |f| {
        const needs_lock = g_log_recursion_depth == 0;
        if (needs_lock) {
            g_log_recursion_depth = 1;
            g_log_mutex.lockUncancelable(io.get());
        } else {
            g_log_recursion_depth += 1;
        }
        defer {
            g_log_recursion_depth -= 1;
            if (needs_lock) g_log_mutex.unlock(io.get());
        }
        const log_lock = if (needs_lock) lockLogFile(f) else .none;
        defer unlockLogFile(f, log_lock);
        var buf: [1024]u8 = undefined;
        var w = f.writer(io.get(), &buf);
        if (!seekLogWriterToEnd(f, &w)) return;
        @import("agent/diagnostics.zig").prefix(&w.interface, prefix, "panic") catch {};
        w.interface.print("{s}\n", .{text}) catch {};
        w.interface.flush() catch {};
        f.sync(io.get()) catch {};
    }
}

fn writeCurrentStackToLog(start_addr: ?usize) void {
    if (g_log_file) |f| {
        const needs_lock = g_log_recursion_depth == 0;
        if (needs_lock) {
            g_log_recursion_depth = 1;
            g_log_mutex.lockUncancelable(io.get());
        } else {
            g_log_recursion_depth += 1;
        }
        defer {
            g_log_recursion_depth -= 1;
            if (needs_lock) g_log_mutex.unlock(io.get());
        }
        const log_lock = if (needs_lock) lockLogFile(f) else .none;
        defer unlockLogFile(f, log_lock);
        var buf: [2048]u8 = undefined;
        var w = f.writer(io.get(), &buf);
        if (!seekLogWriterToEnd(f, &w)) return;

        @import("agent/diagnostics.zig").prefix(&w.interface, "panic", "stack") catch {};
        w.interface.writeAll("stack trace:\n") catch {};
        std.debug.writeCurrentStackTrace(.{ .first_address = start_addr }, .{ .writer = &w.interface, .mode = .no_color }) catch |err| {
            w.interface.print("[panic] unable to write stack trace: {s}\n", .{@errorName(err)}) catch {};
        };
        w.interface.writeAll("\n") catch {};
        w.interface.flush() catch {};
        f.sync(io.get()) catch {};
    }
}

fn fileLogFn(
    comptime level: std.log.Level,
    comptime scope: @TypeOf(.enum_literal),
    comptime format: []const u8,
    args: anytype,
) void {
    if (g_log_file == null) return;
    const prefix = comptime level.asText();
    var buf: [4096]u8 = undefined;
    var w: std.Io.Writer = .fixed(&buf);
    @import("agent/diagnostics.zig").prefix(&w, prefix, @tagName(scope)) catch {};
    w.print(format ++ "\n", args) catch {};
    appendLogBytes(w.buffered());
}

// Shared by every std.log call site; noinline keeps the locking and file
// I/O out of each per-format-string instantiation of fileLogFn.
noinline fn appendLogBytes(bytes: []const u8) void {
    if (g_log_file) |f| {
        const needs_lock = g_log_recursion_depth == 0;
        if (needs_lock) {
            g_log_recursion_depth = 1;
            g_log_mutex.lockUncancelable(io.get());
        } else {
            g_log_recursion_depth += 1;
        }
        defer {
            g_log_recursion_depth -= 1;
            if (needs_lock) g_log_mutex.unlock(io.get());
        }
        const log_lock = if (needs_lock) lockLogFile(f) else .none;
        defer unlockLogFile(f, log_lock);
        var file_buf: [1024]u8 = undefined;
        var file_writer = f.writer(io.get(), &file_buf);
        if (!seekLogWriterToEnd(f, &file_writer)) return;
        file_writer.interface.writeAll(bytes) catch {};
        file_writer.interface.flush() catch {};
    }
}

pub fn panic(msg: []const u8, trace: ?*std.builtin.StackTrace, ra: ?usize) noreturn {
    std.log.err("PANIC: {s}", .{msg});
    writeLogLine("panic", msg);
    if (trace) |t| {
        if (g_log_file) |f| {
            const needs_lock = g_log_recursion_depth == 0;
            if (needs_lock) {
                g_log_recursion_depth = 1;
                g_log_mutex.lockUncancelable(io.get());
            } else {
                g_log_recursion_depth += 1;
            }
            defer {
                g_log_recursion_depth -= 1;
                if (needs_lock) g_log_mutex.unlock(io.get());
            }
            const log_lock = if (needs_lock) lockLogFile(f) else .none;
            defer unlockLogFile(f, log_lock);
            var buf: [2048]u8 = undefined;
            var w = f.writer(io.get(), &buf);
            if (!seekLogWriterToEnd(f, &w)) std.process.abort();

            w.interface.writeAll("[panic] error return trace:\n") catch {};
            std.debug.writeErrorReturnTrace(t, .{ .writer = &w.interface, .mode = .no_color }) catch |err| {
                w.interface.print("[panic] unable to write error return trace: {s}\n", .{@errorName(err)}) catch {};
            };
            w.interface.writeAll("\n") catch {};
            w.interface.flush() catch {};
            f.sync(io.get()) catch {};
        }
    }
    writeCurrentStackToLog(ra orelse @returnAddress());
    std.process.abort();
}

pub fn main(init: std.process.Init) !void {
    io.init(init.io, init.minimal.environ);
    @import("agent/diagnostics.zig").init(init.io);
    if (build_options.launcher_mode) {
        return try launcherMain(init.minimal.args);
    }

    return try guiMain(init.minimal.args);
}

fn logStartupPhase(phase: []const u8, delta_ns: i128, total_ns: i128) void {
    // Explicit diagnostics must also work in builds that omit info logs.
    fileLogFn(.info, .startup, "startup.profile phase={s} elapsed_us={d} total_us={d}", .{
        phase, @divFloor(delta_ns, std.time.ns_per_us), @divFloor(total_ns, std.time.ns_per_us),
    });
}

fn guiMain(process_args: std.process.Args) !void {
    const App = @import("app.zig").App;
    const sokol_runtime = @import("render/sokol_runtime.zig");

    const gui_start_ns = io.nanoTimestamp();
    // Open log file before GUI startup (works even without a console).
    initLogProcessLock();
    defer deinitLogProcessLock();
    g_log_file = openLogFile();
    defer if (g_log_file) |f| f.close(io.get());

    var gpa: std.heap.DebugAllocator(.{ .thread_safe = true }) = .init;
    defer _ = gpa.deinit();
    const allocator = gpa.allocator();

    const args = try io.argsAlloc(allocator, process_args);
    defer io.argsFree(allocator, args);

    if (args.len > 1 and std.mem.eql(u8, args[1], "doctor")) {
        return runDoctor(allocator, args[2..]);
    }

    if (args.len > 1 and std.mem.eql(u8, args[1], "cli")) {
        const status = native_cli.run(allocator, args[2..]);
        if (status != 0) std.process.exit(status);
        return;
    }

    const cli = parseArgs(allocator, args) catch |err| {
        std.log.err("parseArgs failed: {s}", .{@errorName(err)});
        std.process.exit(1);
    };
    defer if (cli.config_path) |path| allocator.free(path);
    defer if (cli.startup_command) |cmd| allocator.free(cmd);
    defer if (cli.match_font) |query| allocator.free(query);

    if (cli.list_fonts or cli.match_font != null) {
        try printAvailableFonts(allocator, cli.match_font, cli.list_fonts_json);
        return;
    }

    var app = App.init(allocator);
    if (cli.profile_startup) {
        app.startup_profile.start(gui_start_ns, logStartupPhase);
        app.startup_profile.mark("gui_init");
    }
    defer app.deinit();
    try app.configureAutomation(cli.startup_command, cli.startup_command_delay_frames);

    app.bootstrap(cli.config_path) catch |err| {
        std.log.err("bootstrap failed: {s}", .{@errorName(err)});
        std.process.exit(1);
    };
    if (cli.renderer_safe_mode) {
        app.config.renderer_safe_mode = true;
        app.config.renderer_disable_swapchain_glyphs = true;
    }
    if (cli.renderer_disable_swapchain_glyphs) app.config.renderer_disable_swapchain_glyphs = true;
    if (cli.renderer_disable_multi_pane_cache) app.config.renderer_disable_multi_pane_cache = true;
    app.report();
    sokol_runtime.run(&app) catch |err| {
        std.log.err("sokol_runtime failed: {s}", .{@errorName(err)});
        std.process.exit(1);
    };
}

fn runDoctor(allocator: std.mem.Allocator, args: []const []const u8) !void {
    var report = std.Io.Writer.Allocating.init(allocator);
    defer report.deinit();
    const status = try @import("doctor.zig").run(allocator, args, &report.writer);
    try writeConsoleText(report.written());
    if (status != 0) std.process.exit(status);
}

fn launcherMain(process_args: std.process.Args) !void {
    var gpa: std.heap.DebugAllocator(.{ .thread_safe = true }) = .init;
    defer _ = gpa.deinit();
    const allocator = gpa.allocator();

    const args = try io.argsAlloc(allocator, process_args);
    defer io.argsFree(allocator, args);

    if (args.len > 1 and std.mem.eql(u8, args[1], "doctor")) {
        return runDoctor(allocator, args[2..]);
    }

    if (args.len > 1 and std.mem.eql(u8, args[1], "cli")) {
        const status = native_cli.run(allocator, args[2..]);
        if (status != 0) std.process.exit(status);
        return;
    }

    const cli = parseArgs(allocator, args) catch |err| {
        std.log.err("parseArgs failed: {s}", .{@errorName(err)});
        std.process.exit(1);
    };
    defer if (cli.config_path) |path| allocator.free(path);
    defer if (cli.startup_command) |cmd| allocator.free(cmd);
    defer if (cli.match_font) |query| allocator.free(query);

    if (cli.list_fonts or cli.match_font != null) {
        try printAvailableFonts(allocator, cli.match_font, cli.list_fonts_json);
        return;
    }

    try spawnGuiSibling(allocator, args);
}

fn spawnGuiSibling(allocator: std.mem.Allocator, args: []const []const u8) !void {
    if (builtin.os.tag != .windows) return error.Unsupported;

    const self_exe = try std.process.executablePathAlloc(io.get(), allocator);
    defer allocator.free(self_exe);
    const dir = std.fs.path.dirname(self_exe) orelse return error.FileNotFound;
    const gui_path = try std.fs.path.join(allocator, &.{ dir, "hollow-native.exe" });
    defer allocator.free(gui_path);

    var cmd_utf8: std.ArrayListUnmanaged(u8) = .empty;
    defer cmd_utf8.deinit(allocator);
    try appendWindowsCommandArg(allocator, &cmd_utf8, gui_path);
    for (args[1..]) |arg| {
        try cmd_utf8.append(allocator, ' ');
        try appendWindowsCommandArg(allocator, &cmd_utf8, arg);
    }

    const app_utf16 = try std.unicode.utf8ToUtf16LeAllocZ(allocator, gui_path);
    defer allocator.free(app_utf16);
    const cmd_utf16 = try std.unicode.utf8ToUtf16LeAllocZ(allocator, cmd_utf8.items);
    defer allocator.free(cmd_utf16);

    var si = std.mem.zeroes(win32.STARTUPINFOW);
    si.cb = @sizeOf(win32.STARTUPINFOW);
    var pi = std.mem.zeroes(win32.PROCESS_INFORMATION);

    if (win32.CreateProcessW(app_utf16.ptr, cmd_utf16.ptr, null, null, 1, win32.CREATE_UNICODE_ENVIRONMENT, null, null, &si, &pi) == 0) {
        return error.CreateProcessFailed;
    }
    defer _ = win32.CloseHandle(pi.hThread);
    defer _ = win32.CloseHandle(pi.hProcess);
}

fn appendWindowsCommandArg(allocator: std.mem.Allocator, out: *std.ArrayListUnmanaged(u8), arg: []const u8) !void {
    const needs_quotes = arg.len == 0 or std.mem.indexOfAny(u8, arg, " \t\n\r\"") != null;
    if (!needs_quotes) {
        try out.appendSlice(allocator, arg);
        return;
    }

    try out.append(allocator, '"');
    var backslashes: usize = 0;
    for (arg) |ch| {
        switch (ch) {
            '\\' => backslashes += 1,
            '"' => {
                for (0..backslashes * 2 + 1) |_| try out.append(allocator, '\\');
                try out.append(allocator, '"');
                backslashes = 0;
            },
            else => {
                for (0..backslashes) |_| try out.append(allocator, '\\');
                backslashes = 0;
                try out.append(allocator, ch);
            },
        }
    }
    for (0..backslashes * 2) |_| try out.append(allocator, '\\');
    try out.append(allocator, '"');
}

const Cli = struct {
    config_path: ?[]u8 = null,
    profile_startup: bool = false,
    renderer_safe_mode: bool = false,
    renderer_disable_swapchain_glyphs: bool = false,
    renderer_disable_multi_pane_cache: bool = false,
    startup_command: ?[]u8 = null,
    startup_command_delay_frames: usize = 20,
    list_fonts: bool = false,
    list_fonts_json: bool = false,
    match_font: ?[]u8 = null,
};

fn parseArgs(allocator: std.mem.Allocator, args: []const []const u8) !Cli {
    var cli = Cli{};
    var i: usize = 1;
    while (i < args.len) : (i += 1) {
        const arg = args[i];
        if (std.mem.eql(u8, arg, "--config")) {
            i += 1;
            if (i >= args.len) return error.MissingConfigPath;
            cli.config_path = try allocator.dupe(u8, args[i]);
            continue;
        }

        if (std.mem.eql(u8, arg, "--profile-startup")) {
            cli.profile_startup = true;
            continue;
        }

        if (std.mem.eql(u8, arg, "--renderer-safe-mode")) {
            cli.renderer_safe_mode = true;
            continue;
        }

        if (std.mem.eql(u8, arg, "--renderer-disable-swapchain-glyphs")) {
            cli.renderer_disable_swapchain_glyphs = true;
            continue;
        }

        if (std.mem.eql(u8, arg, "--renderer-disable-multi-pane-cache")) {
            cli.renderer_disable_multi_pane_cache = true;
            continue;
        }

        if (std.mem.eql(u8, arg, "--startup-command")) {
            i += 1;
            if (i >= args.len) return error.MissingStartupCommand;
            cli.startup_command = try allocator.dupe(u8, args[i]);
            continue;
        }

        if (std.mem.eql(u8, arg, "--startup-command-delay-frames")) {
            i += 1;
            if (i >= args.len) return error.MissingStartupCommandDelay;
            cli.startup_command_delay_frames = try std.fmt.parseInt(usize, args[i], 10);
            continue;
        }

        if (std.mem.eql(u8, arg, "--list-fonts")) {
            cli.list_fonts = true;
            continue;
        }

        if (std.mem.eql(u8, arg, "--json")) {
            cli.list_fonts_json = true;
            continue;
        }

        if (std.mem.eql(u8, arg, "--match-font")) {
            i += 1;
            if (i >= args.len) return error.MissingMatchFontQuery;
            cli.match_font = try allocator.dupe(u8, args[i]);
            continue;
        }

        if (std.mem.eql(u8, arg, "--help")) {
            try writeConsoleText("usage: hollow [cli ...] [--config path] [--profile-startup] [--renderer-safe-mode] [--renderer-disable-swapchain-glyphs] [--renderer-disable-multi-pane-cache] [--startup-command text] [--startup-command-delay-frames n] [--list-fonts] [--match-font query] [--json]\n");
            std.process.exit(0);
        }
    }

    return cli;
}

fn printAvailableFonts(allocator: std.mem.Allocator, query: ?[]const u8, as_json: bool) !void {
    const font_discovery = @import("render/font_discovery.zig");
    const families = try font_discovery.listAvailableFontsDetailed(allocator);
    defer {
        for (families) |*family| family.deinit(allocator);
        allocator.free(families);
    }

    if (as_json) {
        try printAvailableFontsJson(allocator, families, query);
        return;
    }

    for (families) |family| {
        if (!fontFamilyMatchesQuery(family, query)) continue;
        try writeConsoleText(family.family);
        if (family.styles.len > 0) {
            try writeConsoleText(": ");
            for (family.styles, 0..) |style, i| {
                if (i > 0) try writeConsoleText(", ");
                try writeConsoleText(style.style);
            }
        }
        try writeConsoleText("\n");
    }
}

fn printAvailableFontsJson(allocator: std.mem.Allocator, families: []const font_config.FontFamilyInfo, query: ?[]const u8) !void {
    var list: std.ArrayListUnmanaged(u8) = .empty;
    defer list.deinit(allocator);

    try list.appendSlice(allocator, "[\n");
    var first_family = true;
    for (families) |family| {
        if (!fontFamilyMatchesQuery(family, query)) continue;
        if (!first_family) try list.appendSlice(allocator, ",\n");
        first_family = false;

        try list.appendSlice(allocator, "  {\"family\":");
        try appendJsonString(allocator, &list, family.family);
        try list.appendSlice(allocator, ",\"styles\":[");
        for (family.styles, 0..) |style, i| {
            if (i > 0) try list.appendSlice(allocator, ",");
            try appendJsonString(allocator, &list, style.style);
        }
        try list.appendSlice(allocator, "]}");
    }
    try list.appendSlice(allocator, "\n]\n");
    try writeConsoleText(list.items);
}

fn appendJsonString(allocator: std.mem.Allocator, list: *std.ArrayListUnmanaged(u8), value: []const u8) !void {
    try list.append(allocator, '"');
    for (value) |ch| {
        switch (ch) {
            '\\' => try list.appendSlice(allocator, "\\\\"),
            '"' => try list.appendSlice(allocator, "\\\""),
            '\n' => try list.appendSlice(allocator, "\\n"),
            '\r' => try list.appendSlice(allocator, "\\r"),
            '\t' => try list.appendSlice(allocator, "\\t"),
            0...8, 11, 12, 14...31 => {
                var buf: [6]u8 = undefined;
                _ = try std.fmt.bufPrint(&buf, "\\u{X:0>4}", .{ch});
                try list.appendSlice(allocator, &buf);
            },
            else => try list.append(allocator, ch),
        }
    }
    try list.append(allocator, '"');
}

fn fontFamilyMatchesQuery(family: font_config.FontFamilyInfo, query: ?[]const u8) bool {
    const q = query orelse return true;
    var query_buf: [256]u8 = undefined;
    const normalized_query = normalizeCliQuery(&query_buf, q);
    if (normalized_query.len == 0) return true;

    var family_buf: [256]u8 = undefined;
    const normalized_family = normalizeCliQuery(&family_buf, family.family);
    if (std.mem.indexOf(u8, normalized_family, normalized_query) != null) return true;

    for (family.styles) |style| {
        var style_buf: [256]u8 = undefined;
        const normalized_style = normalizeCliQuery(&style_buf, style.style);
        if (std.mem.indexOf(u8, normalized_style, normalized_query) != null) return true;
    }
    return false;
}

fn normalizeCliQuery(buf: []u8, input: []const u8) []const u8 {
    var len: usize = 0;
    for (input) |ch| {
        if (!std.ascii.isAlphanumeric(ch)) continue;
        if (len == buf.len) break;
        buf[len] = std.ascii.toLower(ch);
        len += 1;
    }
    return buf[0..len];
}

fn writeConsoleText(text: []const u8) !void {
    if (builtin.os.tag != .windows) {
        var buffer: [4096]u8 = undefined;
        var writer = std.Io.File.stdout().writer(io.get(), &buffer);
        try writer.interface.writeAll(text);
        try writer.interface.flush();
        return;
    }

    if (tryWriteWindowsStdHandle(win32.STD_OUTPUT_HANDLE, text)) return;
    _ = win32.AttachConsole(win32.ATTACH_PARENT_PROCESS);
    if (tryWriteWindowsStdHandle(win32.STD_OUTPUT_HANDLE, text)) return;

    return error.NoConsoleOutput;
}

fn tryWriteWindowsStdHandle(stream_id: win32.DWORD, text: []const u8) bool {
    const file = windowsStdHandle(stream_id) orelse return false;
    var buffer: [4096]u8 = undefined;
    var writer = file.writer(io.get(), &buffer);
    writer.interface.writeAll(text) catch return false;
    writer.interface.flush() catch return false;
    return true;
}

fn windowsStdHandle(stream_id: win32.DWORD) ?std.Io.File {
    const handle = win32.GetStdHandle(stream_id) orelse return null;
    if (handle == win32.INVALID_HANDLE_VALUE) return null;
    return .{ .handle = handle, .flags = .{ .nonblocking = false } };
}

test {
    _ = @import("app/session_controller.zig");
    _ = @import("app/session_open.zig");
    _ = @import("app/session_query.zig");
    _ = @import("app/session_domain.zig");
    _ = @import("app/session_spawn.zig");
    _ = @import("app/session_borrowers.zig");
    _ = @import("ipc.zig");
    _ = @import("process_jobs.zig");
    _ = @import("app/pty_budget.zig");
    _ = @import("app/command_dispatcher.zig");
    _ = @import("app/action_queue.zig");
    _ = @import("app/hyperlinks.zig");
    _ = @import("render/app_profile.zig");
    _ = @import("render/sokol_runtime.zig");
    _ = @import("render/layout_drag.zig");
    _ = @import("mux/pane_drop.zig");
    _ = @import("mux/dock_drop.zig");
    _ = @import("mux/dock.zig");
    _ = @import("mux/workspace.zig");
    if (builtin.os.tag != .windows) _ = @import("pty/pty_posix.zig");
    _ = @import("config.zig");
    _ = @import("platform.zig");
    _ = @import("window_placement_test.zig");
    _ = @import("lua_bridge.zig");
    _ = @import("render/color_math.zig");
    _ = @import("render/terminal_render_app.zig");
    _ = @import("render/text_util.zig");
    _ = @import("render/font_config.zig");
    _ = @import("render/font_discovery.zig");
    _ = @import("render/ft_types.zig");
    _ = @import("render/synth_glyphs.zig");
    _ = @import("render/kitty_graphics.zig");
    _ = @import("render/background_image.zig");
    _ = @import("render/post_shader.zig");
    _ = @import("render/shaders/shadertoy.zig");
    _ = @import("doctor.zig");
    _ = @import("render/shaders/validation.zig");
    _ = @import("render/shaping.zig");
    _ = @import("render/glyph_batch.zig");
    _ = @import("render/terminal_render.zig");
    _ = @import("powerline.zig");
    _ = @import("render/box_draw.zig");
    _ = @import("render/ft_renderer.zig");
}

test "startup profiling is opt-in and accepts renderer flags" {
    const plain = try parseArgs(std.testing.allocator, &.{"hollow"});
    try std.testing.expect(!plain.profile_startup);
    const profiled = try parseArgs(std.testing.allocator, &.{ "hollow", "--profile-startup", "--renderer-safe-mode" });
    try std.testing.expect(profiled.profile_startup and profiled.renderer_safe_mode);
}
