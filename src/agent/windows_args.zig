const std = @import("std");

pub const Quoting = enum { always, when_needed };

pub fn appendArg(a: std.mem.Allocator, out: *std.ArrayList(u8), arg: []const u8, quoting: Quoting) !void {
    // wsl.exe reparses its --exec tail, so leave ordinary option words bare.
    if (quoting == .when_needed and arg.len > 0 and std.mem.indexOfAny(u8, arg, " \t\n\r\"") == null) {
        try out.appendSlice(a, arg);
        return;
    }
    try out.append(a, '"');
    var slashes: usize = 0;
    for (arg) |ch| switch (ch) {
        '\\' => slashes += 1,
        '"' => {
            try out.appendNTimes(a, '\\', slashes * 2 + 1);
            try out.append(a, '"');
            slashes = 0;
        },
        else => {
            try out.appendNTimes(a, '\\', slashes);
            try out.append(a, ch);
            slashes = 0;
        },
    };
    try out.appendNTimes(a, '\\', slashes * 2);
    try out.append(a, '"');
}
