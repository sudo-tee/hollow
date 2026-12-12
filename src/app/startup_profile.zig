const std = @import("std");
const io = @import("../io.zig");

pub const Profile = struct {
    const Sink = *const fn ([]const u8, i128, i128) void;

    sink: ?Sink = null,
    start_ns: i128 = 0,
    last_ns: i128 = 0,

    pub fn start(self: *Profile, start_ns: i128, sink: Sink) void {
        self.* = .{ .sink = sink, .start_ns = start_ns, .last_ns = start_ns };
    }

    pub fn mark(self: *Profile, phase: []const u8) void {
        if (self.sink == null) return;
        self.record(phase, io.nanoTimestamp());
    }

    fn record(self: *Profile, phase: []const u8, now: i128) void {
        const emit = self.sink orelse return;
        emit(phase, now - self.last_ns, now - self.start_ns);
        self.last_ns = now;
    }

    pub fn finish(self: *Profile) void {
        if (self.sink == null) return;
        self.mark("first_commit");
        self.sink = null;
    }
};

test "startup profile distinguishes phase and cumulative time and stops after commit" {
    const Recorder = struct {
        var count: usize = 0;
        var delta: i128 = 0;
        var total: i128 = 0;
        fn log(_: []const u8, elapsed: i128, cumulative: i128) void {
            count += 1;
            delta = elapsed;
            total = cumulative;
        }
    };
    var profile: Profile = .{};
    profile.finish();
    profile.start(100, Recorder.log);
    profile.record("one", 110);
    profile.record("two", 125);
    try std.testing.expectEqual(@as(i128, 15), Recorder.delta);
    try std.testing.expectEqual(@as(i128, 25), Recorder.total);
    profile.finish();
    profile.finish();
    try std.testing.expectEqual(@as(usize, 3), Recorder.count);
}
