const std = @import("std");
const builtin = @import("builtin");
const platform = @import("platform.zig");
const io = @import("io.zig");

const Importance = enum { required, optional, personal, override_path };

fn checkFile(dir: std.Io.Dir, path: []const u8, importance: Importance, out: *std.Io.Writer) !bool {
    const file = dir.openFile(io.get(), path, .{}) catch |err| {
        if (err == error.FileNotFound and importance == .personal) {
            try out.print("[info] {s} absent, using defaults\n", .{path});
            return true;
        }
        const level: []const u8 = if (importance == .optional) "warn" else "error";
        try out.print("[{s}] {s} ({s})\n", .{ level, path, @errorName(err) });
        return importance == .optional;
    };
    defer file.close(io.get());
    const stat = try file.stat(io.get());
    if (stat.kind != .file or (stat.size == 0 and (importance == .required or importance == .optional))) {
        const level: []const u8 = if (importance == .optional) "warn" else "error";
        try out.print("[{s}] {s} is empty or not a regular file\n", .{ level, path });
        return importance == .optional;
    }
    try out.print("[ok] {s}\n", .{path});
    return true;
}

pub fn run(allocator: std.mem.Allocator, args: []const []const u8, out: *std.Io.Writer) !u8 {
    if (args.len == 1 and std.mem.eql(u8, args[0], "--help")) {
        try out.writeAll("usage: hollow doctor [--config path]\nCheck local runtime files without launching the GUI.\n");
        return 0;
    }
    if (args.len != 0 and (args.len != 2 or !std.mem.eql(u8, args[0], "--config"))) {
        try out.writeAll("usage: hollow doctor [--config path]\n");
        return 2;
    }
    const exe_dir = try platform.selfExeDir(allocator);
    defer allocator.free(exe_dir);
    const data_dir = try platform.userDataDir(allocator);
    defer allocator.free(data_dir);
    const log_path = try std.fs.path.join(allocator, &.{ data_dir, "hollow.log" });
    defer allocator.free(log_path);
    try out.print("Hollow ({s})\nInstall: {s}\nLog: {s}\n", .{ platform.name(), exe_dir, log_path });

    var ok = true;
    if (builtin.os.tag == .windows) {
        var dir = try std.Io.Dir.cwd().openDir(io.get(), exe_dir, .{});
        defer dir.close(io.get());
        for ([_][]const u8{ "hollow-native.exe", "lua.dll" }) |path| {
            if (!try checkFile(dir, path, .required, out)) ok = false;
        }
        for ([_][]const u8{
            "hollow-cli.exe",
            "agents/SHA256SUMS",
            "agents/linux-x86_64/hollow-agent",
            "agents/linux-aarch64/hollow-agent",
            "agents/windows-x86_64/hollow-agent.exe",
        }) |path| {
            _ = try checkFile(dir, path, .optional, out);
        }
        try out.writeAll("For missing bundle files, extract the full Windows archive together.\n");
    }

    const env_path = if (args.len == 0) platform.envConfigOverride(allocator) else null;
    defer if (env_path) |path| allocator.free(path);
    const personal = try platform.defaultConfigPath(allocator);
    defer allocator.free(personal);
    const config = if (args.len == 2) args[1] else env_path orelse personal;
    const explicit = args.len == 2 or env_path != null;
    try out.writeAll("Config override (file check only)\n");
    if (!try checkFile(std.Io.Dir.cwd(), config, if (explicit) .override_path else .personal, out)) ok = false;
    return if (ok) 0 else 1;
}

test "doctor distinguishes optional helpers, defaults and missing required files" {
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    var buf: [1024]u8 = undefined;
    var out = std.Io.Writer.fixed(&buf);
    try std.testing.expect(try checkFile(tmp.dir, "missing", .optional, &out));
    try std.testing.expect(try checkFile(tmp.dir, "init.lua", .personal, &out));
    try std.testing.expect(!try checkFile(tmp.dir, "missing", .required, &out));
    try tmp.dir.writeFile(io.get(), .{ .sub_path = "helper", .data = "" });
    try std.testing.expect(!try checkFile(tmp.dir, "helper", .required, &out));
    try tmp.dir.writeFile(io.get(), .{ .sub_path = "helper", .data = "installed" });
    try std.testing.expect(try checkFile(tmp.dir, "helper", .required, &out));
    try std.testing.expectEqual(@as(u8, 0), try run(std.testing.allocator, &.{"--help"}, &out));
    try std.testing.expectEqual(@as(u8, 2), try run(std.testing.allocator, &.{"--config"}, &out));
}
