//! Bounded, owned OSC 7577 records and their disk/handoff representation.
const std = @import("std");
const protocol = @import("program_resume.zig");

pub const max_per_pane = 8;
pub const max_session_bytes = 64 * 1024;
pub const max_ancestors = 64;
pub const exit_grace_ms = 2000;

pub const Identity = struct { pid: i32, start_time: u64 };

pub const Data = struct {
    pid: i32,
    start_time: u64,
    uid: u32,
    program: []const u8,
    argv: []const []const u8,
    cwd: []const u8,
    reported_cwd: bool,
    time: i64,
    ancestors: []const Identity,
    foreground: bool,
    /// Unix milliseconds. Never set for a live process.
    exited_at: ?i64 = null,
    attempted: bool = false,
};

pub const Handoff = struct {
    token: ?[]const u8 = null,
    times: ?[]const protocol.Times.Entry = null,
    records: ?[]const Data = null,
    last_poll: i64 = 0,
};

pub const Record = struct {
    arena: std.heap.ArenaAllocator,
    data: Data,
    budget: usize,
    exit_mono: ?i64,

    pub fn init(a: std.mem.Allocator, data: Data, now_ms: i64, real_ms: i64) !Record {
        var arena = std.heap.ArenaAllocator.init(a);
        errdefer arena.deinit();
        const alloc = arena.allocator();
        const budget = try budgetFor(data);
        var copy = data;
        copy.program = try alloc.dupe(u8, data.program);
        copy.cwd = try alloc.dupe(u8, data.cwd);
        copy.ancestors = try alloc.dupe(Identity, data.ancestors);
        const argv = try alloc.alloc([]const u8, data.argv.len);
        for (data.argv, argv) |word, *out| out.* = try alloc.dupe(u8, word);
        copy.argv = argv;
        return .{
            .arena = arena,
            .data = copy,
            .budget = budget,
            .exit_mono = if (data.exited_at) |at| now_ms -| @min(exit_grace_ms, @max(0, real_ms -| at)) else null,
        };
    }

    pub fn deinit(self: *Record) void {
        self.arena.deinit();
    }
};

pub fn budgetFor(data: Data) !usize {
    if (data.pid <= 0 or data.time <= 0 or data.program.len == 0 or data.program.len > 256 or
        data.argv.len == 0 or data.argv.len > protocol.max_args or data.ancestors.len > max_ancestors or
        data.cwd.len == 0 or data.cwd.len > std.fs.max_path_bytes or data.cwd[0] != '/' or
        !protocol.validText(data.program) or !protocol.validText(data.cwd) or
        (data.exited_at != null and data.exited_at.? <= 0))
        return error.InvalidRecord;
    var arg_bytes: usize = 0;
    for (data.argv) |word| {
        if (word.len == 0 or !protocol.validText(word)) return error.InvalidRecord;
        arg_bytes +|= word.len;
    }
    if (arg_bytes > protocol.max_body or !protocol.validCommand(data.argv[0])) return error.InvalidRecord;
    for (data.ancestors) |ancestor| if (ancestor.pid <= 0) return error.InvalidRecord;
    var max_record = data;
    max_record.exited_at = std.math.minInt(i64);
    max_record.foreground = false; // longer JSON literal
    max_record.attempted = false;
    var writer: std.Io.Writer.Discarding = .init(&.{});
    try std.json.Stringify.value(max_record, .{}, &writer.writer);
    // Pessimistically include per-pane member names, punctuation and commas.
    return @intCast(writer.fullCount() + 32);
}

pub const Set = struct {
    values: std.ArrayList(Record) = .empty,
    budget: usize = 0,

    pub fn deinit(self: *Set, a: std.mem.Allocator) void {
        for (self.values.items) |*record| record.deinit();
        self.values.deinit(a);
        self.* = .{};
    }

    pub fn indexOf(self: *const Set, pid: i32) ?usize {
        for (self.values.items, 0..) |record, i| if (record.data.pid == pid) return i;
        return null;
    }

    pub fn remove(self: *Set, index: usize) void {
        var record = self.values.swapRemove(index);
        self.budget -= record.budget;
        record.deinit();
    }

    /// If full, prefer evicting the earliest exit, then the oldest report.
    pub fn replacement(self: *const Set, pid: i32) ?usize {
        if (self.indexOf(pid)) |index| return index;
        if (self.values.items.len < max_per_pane) return null;
        var oldest: usize = 0;
        for (self.values.items, 0..) |record, i| {
            const previous = self.values.items[oldest].data;
            const exit = record.data.exited_at orelse std.math.maxInt(i64);
            const previous_exit = previous.exited_at orelse std.math.maxInt(i64);
            if (exit < previous_exit or (exit == previous_exit and record.data.time < previous.time)) oldest = i;
        }
        return oldest;
    }

    pub fn put(self: *Set, a: std.mem.Allocator, record: Record, replace: ?usize) !void {
        if (replace == null) try self.values.ensureUnusedCapacity(a, 1);
        if (replace) |index| self.remove(index);
        self.values.appendAssumeCapacity(record);
        self.budget += record.budget;
    }

    pub fn snapshot(self: *const Set, a: std.mem.Allocator) !?[]const Data {
        if (self.values.items.len == 0) return null;
        const out = try a.alloc(Data, self.values.items.len);
        for (self.values.items, out) |record, *data| data.* = record.data;
        return out;
    }

    pub fn load(self: *Set, a: std.mem.Allocator, raw: []const Data, now_ms: i64, real_ms: i64) !void {
        if (raw.len > max_per_pane) return error.InvalidRecord;
        for (raw) |data| {
            if (self.indexOf(data.pid) != null) return error.InvalidRecord;
            var record = try Record.init(a, data, now_ms, real_ms);
            errdefer record.deinit();
            if (self.budget + record.budget > max_session_bytes) return error.ResourceExhausted;
            try self.put(a, record, null);
        }
    }
};
