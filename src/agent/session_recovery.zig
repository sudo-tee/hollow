//! Bounded crash metadata, separate from live owner handoff.
const std = @import("std");
const c = @import("posix_c");
const p = @import("session_protocol.zig");
const resume_records = @import("resume_records.zig");

pub const max_files = 64;
pub const max_bytes = 1024 * 1024;
pub const max_panes = 64;
const max_age = 30 * 24 * 60 * 60;

pub const Pane = struct {
    id: u32,
    spawn: []const u8,
    title: []const u8,
    cwd: []const u8,
    exit: ?i32 = null,
    // Older writers only stored the original size inside spawn.
    cols: ?u16 = null,
    rows: ?u16 = null,
    resume_records: ?[]const resume_records.Data = null,
};

pub const State = struct {
    id: []const u8,
    revision: u64,
    next_pane: ?u64 = null,
    saved_at: ?i64 = null,
    layout: []const u8,
    panes: []const Pane,
};

pub const Entry = struct { id: [32]u8, revision: u64, expires: i64 };

pub fn filename(id: [32]u8) [37:0]u8 {
    return id ++ ".json".*;
}

pub fn remove(dir: c_int, id: [32]u8) !void {
    if (c.unlinkat(dir, &filename(id), 0) != 0) return error.StateUnlinkFailed;
    _ = c.fsync(dir);
}

fn parse(a: std.mem.Allocator, bytes: []const u8, id: [32]u8) !State {
    const saved = try std.json.parseFromSliceLeaky(State, a, bytes, .{ .allocate = .alloc_always, .ignore_unknown_fields = true });
    if (!std.mem.eql(u8, saved.id, &id) or saved.panes.len == 0 or saved.panes.len > max_panes or
        (saved.next_pane != null and (saved.next_pane.? == 0 or saved.next_pane.? > @as(u64, std.math.maxInt(u32)) + 1)) or
        saved.layout.len > p.control_limit) return error.InvalidState;
    var cells: usize = 0;
    var resume_budget: usize = 0;
    for (saved.panes, 0..) |pane, i| {
        if (pane.id == 0 or std.mem.indexOfScalar(u8, pane.cwd, 0) != null) return error.InvalidState;
        for (saved.panes[0..i]) |previous| if (previous.id == pane.id) return error.InvalidState;
        const spawn = try std.json.parseFromSliceLeaky(p.Spawn, a, pane.spawn, .{ .ignore_unknown_fields = true });
        const cols = pane.cols orelse spawn.cols;
        const rows = pane.rows orelse spawn.rows;
        cells += @as(usize, cols) * rows;
        if (rows == 0 or cols == 0 or cells > 1024 * 1024) return error.InvalidState;
        try @import("pty.zig").validateSpawn(spawn);
        if (pane.resume_records) |records| {
            if (records.len > resume_records.max_per_pane) return error.InvalidState;
            for (records, 0..) |data, j| {
                for (records[0..j]) |prior| if (prior.pid == data.pid) return error.InvalidState;
                resume_budget += try resume_records.budgetFor(data);
                if (resume_budget > resume_records.max_session_bytes) return error.InvalidState;
            }
        }
    }
    return saved;
}

pub fn read(a: std.mem.Allocator, dir: c_int, id: [32]u8, expires: ?*i64) !State {
    const fd = c.openat(dir, &filename(id), c.O_RDONLY | c.O_NOFOLLOW | c.O_NONBLOCK | c.O_CLOEXEC);
    if (fd < 0) return error.StateOpenFailed;
    defer _ = c.close(fd);
    const linux = std.os.linux;
    var st: linux.Statx = undefined;
    if (linux.errno(linux.statx(fd, "", linux.AT.EMPTY_PATH, .BASIC_STATS, &st)) != .SUCCESS) return error.StateReadFailed;
    if ((st.mode & c.S_IFMT) != c.S_IFREG or st.uid != c.getuid() or (st.mode & 0o077) != 0) return error.UnsafeState;
    const expiration = st.mtime.sec +| max_age;
    if (c.time(null) >= expiration) return error.StateExpired;
    if (expires) |out| out.* = expiration;
    if (st.size > max_bytes) return error.InvalidState;
    const bytes = try a.alloc(u8, @as(usize, @intCast(st.size)) + 1);
    var len: usize = 0;
    while (len < bytes.len) {
        const n = c.read(fd, bytes.ptr + len, bytes.len - len);
        if (n < 0 and std.c._errno().* == c.EINTR) continue;
        if (n < 0) return error.StateReadFailed;
        if (n == 0) break;
        len += @intCast(n);
    }
    if (len != st.size) return error.StateReadFailed;
    return parse(a, bytes[0..len], id) catch |err| switch (err) {
        error.OutOfMemory => error.OutOfMemory,
        else => error.InvalidState,
    };
}

pub fn scan(a: std.mem.Allocator, dir: c_int, live_sessions: anytype, entries: *[max_files]Entry) usize {
    // Open a fresh directory stream without moving the lock fd's offset.
    const fd = c.openat(dir, ".", c.O_RDONLY | c.O_DIRECTORY | c.O_CLOEXEC);
    if (fd < 0) return 0;
    const stream = c.fdopendir(fd) orelse {
        _ = c.close(fd);
        return 0;
    };
    defer _ = c.closedir(stream);
    var candidates: usize = 0;
    var count: usize = 0;
    candidates_loop: for (0..1024) |_| {
        const item = c.readdir(stream) orelse break;
        const name = std.mem.sliceTo(@as([*:0]const u8, @ptrCast(&item.*.d_name)), 0);
        if (name.len != 37 or !std.mem.endsWith(u8, name, ".json") or !p.validCreateId(name[0..32])) continue;
        const id = name[0..32].*;
        for (live_sessions) |session| {
            if (std.mem.eql(u8, &session.meta.id, &id)) continue :candidates_loop;
        }
        candidates += 1;
        var arena = std.heap.ArenaAllocator.init(a);
        defer arena.deinit();
        var expires: i64 = undefined;
        if (read(arena.allocator(), dir, id, &expires)) |state| {
            entries[count] = .{ .id = id, .revision = state.revision, .expires = expires };
            count += 1;
        } else |err| {
            if (err == error.StateExpired or err == error.InvalidState) remove(dir, id) catch {};
            std.log.warn("session recovery: skipped {s}: {s}", .{ &id, @errorName(err) });
        }
        if (candidates >= max_files) break;
    }
    return count;
}

pub fn write(dir: c_int, id: [32]u8, bytes: []const u8) !void {
    if (bytes.len > max_bytes) return error.ResourceExhausted;
    const tmp: [41:0]u8 = filename(id)[0..37].* ++ ".tmp".*;
    // A crashed writer can leave its temporary file behind. The caller holds
    // the directory lock, so no other writer can still be using it.
    _ = c.unlinkat(dir, &tmp, 0);
    const fd = c.openat(dir, &tmp, c.O_WRONLY | c.O_CREAT | c.O_EXCL | c.O_CLOEXEC, @as(c_uint, 0o600));
    if (fd < 0) return error.StateOpenFailed;
    defer _ = c.close(fd);
    errdefer _ = c.unlinkat(dir, &tmp, 0);
    var len: usize = 0;
    while (len < bytes.len) {
        const n = c.write(fd, bytes.ptr + len, bytes.len - len);
        if (n < 0 and std.c._errno().* == c.EINTR) continue;
        if (n <= 0) return error.StateWriteFailed;
        len += @intCast(n);
    }
    if (c.fsync(fd) != 0) return error.StateWriteFailed;
    if (std.c.renameat(dir, &tmp, dir, &filename(id)) != 0) return error.StateWriteFailed;
    if (c.fsync(dir) != 0) return error.StateSyncFailed;
}

test "recovery state parser ignores unknown fields for downgrade safety" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const id = "0123456789abcdef0123456789abcdef".*;
    const raw =
        \\{"id":"0123456789abcdef0123456789abcdef","revision":3,"future_state":true,"layout":"{}","panes":[
        \\  {"id":1,"spawn":"{\"cols\":80,\"rows\":24,\"future_spawn\":1}","title":"sh","cwd":"/tmp","future_pane":"x"}
        \\]}
    ;
    const saved = try parse(arena.allocator(), raw, id);
    try std.testing.expectEqual(@as(u64, 3), saved.revision);
    try std.testing.expectEqual(@as(usize, 1), saved.panes.len);
    try std.testing.expectError(error.MissingField, parse(arena.allocator(), "{\"unexpected\":true}", id));
}
