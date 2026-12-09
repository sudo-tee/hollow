//! Selects a saved resume record and passes approved argv to shell integration.
//! A report is never shell source code.
const std = @import("std");
const c = @import("posix_c");
const p = @import("session_protocol.zig");
const records = @import("resume_records.zig");

pub const timeout_ms = 15_000;
const suffix = ".argv";
const name_len = 32 + suffix.len;

pub const Pending = struct {
    path: [:0]u8,
    deadline: i64,

    pub fn dispose(self: Pending, a: std.mem.Allocator, remove: bool) bool {
        defer a.free(self.path);
        return remove and c.unlink(self.path.ptr) == 0;
    }
};

pub fn choose(values: []const records.Data, uid: u32, saved_at: ?i64) ?usize {
    var eligible: [records.max_per_pane]bool = @splat(false);
    if (values.len > eligible.len) return null;
    for (values, 0..) |record, i| {
        if (record.attempted or record.uid != uid or record.argv.len == 0) continue;
        if (!std.mem.eql(u8, record.program, std.fs.path.basename(record.argv[0]))) continue;
        if (saved_at) |saved| if (record.exited_at) |exited| {
            if (saved -| exited >= records.exit_grace_ms) continue;
        };
        if (!directoryExists(record.cwd)) continue;
        eligible[i] = true;
    }
    var best: ?usize = null;
    candidates: for (values, 0..) |record, i| {
        if (!eligible[i]) continue;
        for (values, 0..) |parent, j| {
            if (i == j or !eligible[j]) continue;
            for (record.ancestors) |ancestor| {
                if (parent.pid == ancestor.pid and parent.start_time == ancestor.start_time) continue :candidates;
            }
        }
        if (best) |prior| {
            const previous = values[prior];
            if (record.foreground != previous.foreground) {
                if (!record.foreground) continue;
            } else if (record.time <= previous.time) continue;
        }
        best = i;
    }
    return best;
}

pub fn directoryExists(path: []const u8) bool {
    if (path.len == 0 or path.len >= std.fs.max_path_bytes) return false;
    var buf: [std.fs.max_path_bytes]u8 = undefined;
    @memcpy(buf[0..path.len], path);
    buf[path.len] = 0;
    const fd = c.open(&buf, c.O_PATH | c.O_DIRECTORY | c.O_CLOEXEC);
    if (fd < 0) return false;
    _ = c.close(fd);
    return true;
}

/// Lua may trust a directory only when the session host verified the path.
/// Omit symlinked paths rather than attempting to normalize rules on the GUI.
pub fn isCanonicalAbsolute(path: []const u8) bool {
    if (path.len == 0 or path[0] != '/' or path.len >= std.fs.max_path_bytes or
        std.mem.indexOfScalar(u8, path, 0) != null) return false;
    var input: [std.fs.max_path_bytes]u8 = undefined;
    @memcpy(input[0..path.len], path);
    input[path.len] = 0;
    var output: [std.fs.max_path_bytes]u8 = undefined;
    const canonical = c.realpath(&input, &output);
    return canonical != null and std.mem.eql(u8, path, std.mem.sliceTo(canonical, 0));
}

test "resume path verification rejects symlinks and noncanonical spellings" {
    try std.testing.expect(isCanonicalAbsolute("/"));
    try std.testing.expect(!isCanonicalAbsolute("/proc/self"));
    try std.testing.expect(!isCanonicalAbsolute("/./"));
    try std.testing.expect(!isCanonicalAbsolute("relative/path"));
}

pub fn fingerprint(a: std.mem.Allocator, record: records.Data) ![64]u8 {
    const encoded = try p.stringify(a, record);
    defer a.free(encoded);
    var hash: [32]u8 = undefined;
    std.crypto.hash.sha2.Sha256.hash(encoded, &hash, .{});
    return std.fmt.bytesToHex(hash, .lower);
}

/// The first word is never removable: it is the program trust evaluated.
pub fn approved(original: []const []const u8, proposed: []const []const u8) bool {
    if (original.len == 0 or proposed.len == 0 or proposed.len > original.len or
        !std.mem.eql(u8, original[0], proposed[0])) return false;
    var matched: usize = 1;
    for (original[1..]) |word| {
        if (matched == proposed.len) break;
        if (std.mem.eql(u8, word, proposed[matched])) matched += 1;
    }
    return matched == proposed.len;
}

pub fn writeArgv(a: std.mem.Allocator, dir: []const u8, random: [16]u8, argv: []const []const u8, now: i64) !Pending {
    const hex = std.fmt.bytesToHex(random, .lower);
    const path = try std.fmt.allocPrintSentinel(a, "{s}/{s}" ++ suffix, .{ dir, &hex }, 0);
    errdefer a.free(path);
    const fd = c.open(path.ptr, c.O_WRONLY | c.O_CREAT | c.O_EXCL | c.O_NOFOLLOW | c.O_CLOEXEC, @as(c_uint, 0o600));
    if (fd < 0) return error.ResumeFileOpenFailed;
    defer _ = c.close(fd);
    errdefer _ = c.unlink(path.ptr);
    for (argv) |word| {
        if (std.mem.indexOfScalar(u8, word, 0) != null) return error.InvalidResumeArgv;
        try writeAll(fd, word);
        try writeAll(fd, "\x00");
    }
    return .{ .path = path, .deadline = now + timeout_ms };
}

fn writeAll(fd: c_int, bytes: []const u8) !void {
    var offset: usize = 0;
    while (offset < bytes.len) {
        const count = c.write(fd, bytes.ptr + offset, bytes.len - offset);
        if (count < 0 and std.c._errno().* == c.EINTR) continue;
        if (count <= 0) return error.ResumeFileWriteFailed;
        offset += @intCast(count);
    }
}

pub fn validPath(dir: []const u8, path: []const u8) bool {
    if (path.len != dir.len + 1 + name_len or !std.mem.startsWith(u8, path, dir) or path[dir.len] != '/') return false;
    return validName(path[dir.len + 1 ..]);
}

fn validName(name: []const u8) bool {
    return name.len == name_len and p.validCreateId(name[0..32]) and std.mem.eql(u8, name[32..], suffix);
}

/// Called only by a new owner with the session directory locked, never an
/// exec handoff that still owns live shells.
pub fn cleanOrphans(dir: [:0]const u8) void {
    const stream = c.opendir(dir.ptr) orelse return;
    defer _ = c.closedir(stream);
    const fd = c.dirfd(stream);
    for (0..1024) |_| {
        const entry = c.readdir(stream) orelse break;
        const name = std.mem.sliceTo(@as([*:0]const u8, @ptrCast(&entry.*.d_name)), 0);
        if (validName(name)) _ = c.unlinkat(fd, name.ptr, 0);
    }
}

test "resume approval can only remove words and never the lead word" {
    const original = &.{ "neovim", "-S", "/a", "--flag", "value" };
    try std.testing.expect(approved(original, &.{ "neovim", "-S", "/a" }));
    try std.testing.expect(!approved(original, &.{ "-S", "/a" }));
    try std.testing.expect(!approved(original, &.{ "neovim", "/a", "-S" }));
    try std.testing.expect(!approved(original, &.{ "neovim", "-S", "/b" }));
    try std.testing.expect(!approved(original, &.{}));
}

test "resume selection prefers ancestors then foreground and freshness" {
    const ancestor: records.Data = .{
        .pid = 1,
        .start_time = 123,
        .uid = 1000,
        .program = "nvim",
        .argv = &.{ "nvim", "-S", "/session" },
        .cwd = "/",
        .reported_cwd = false,
        .time = 1,
        .ancestors = &.{},
        .foreground = false,
    };
    var child = ancestor;
    child.pid = 2;
    child.foreground = true;
    child.time = 2;
    child.ancestors = &.{.{ .pid = 1, .start_time = 123 }};
    var unrelated = ancestor;
    unrelated.pid = 3;
    unrelated.time = 3;
    unrelated.exited_at = 1000;
    try std.testing.expectEqual(@as(?usize, 1), choose(&.{ child, ancestor }, 1000, null));
    try std.testing.expectEqual(@as(?usize, 2), choose(&.{ child, ancestor, unrelated }, 1000, 2999));
    try std.testing.expectEqual(@as(?usize, 1), choose(&.{ child, ancestor, unrelated }, 1000, 3000));
    unrelated.attempted = true;
    try std.testing.expectEqual(@as(?usize, null), choose(&.{unrelated}, 1000, null));
    try std.testing.expectEqual(@as(?usize, null), choose(&.{ ancestor, child }, 1001, null));
    child.cwd = "/dev/null/a-directory";
    try std.testing.expectEqual(@as(?usize, null), choose(&.{child}, 1000, null));
}
