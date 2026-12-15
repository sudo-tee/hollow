const std = @import("std");
const builtin = @import("builtin");

pub fn ignoreSignal(_: c_int) callconv(.c) void {}

extern "kernel32" fn GetTickCount64() callconv(.winapi) u64;

pub fn monotonicMs() i64 {
    return clockMs(.MONOTONIC);
}

pub fn monotonicMsUnsigned() u64 {
    if (builtin.os.tag == .windows) return GetTickCount64();
    return @intCast(monotonicMs());
}

pub fn clockMs(clock: std.c.clockid_t) i64 {
    var ts: std.c.timespec = undefined;
    _ = std.c.clock_gettime(clock, &ts);
    return @as(i64, ts.sec) * 1000 + @divTrunc(@as(i64, ts.nsec), 1_000_000);
}
