const std = @import("std");
const c = @import("posix_c");
const io = @import("../io.zig");
const protocol = @import("../agent/program_resume.zig");
const process = @import("../agent/resume_process_linux.zig");

pub const events = [_][]const u8{ "SessionStart", "UserPromptSubmit", "SessionEnd" };

const Input = struct {
    hook_event_name: []const u8,
    session_id: []const u8 = "",
    reason: []const u8 = "",
};

pub fn run(a: std.mem.Allocator) void {
    const token = io.getEnvVarOwned(a, "OSC7577_TOKEN") catch return;
    if (!protocol.validToken(token)) return;
    const transport = io.getEnvVarOwned(a, "HOLLOW_TRANSPORT") catch return;
    if (!std.mem.eql(u8, transport, "osc")) return;
    var reader = std.Io.File.stdin().readerStreaming(io.get(), &.{});
    const bytes = reader.interface.allocRemaining(a, .limited(2 * 1024 * 1024)) catch return;
    const input = std.json.parseFromSliceLeaky(Input, a, bytes, .{ .ignore_unknown_fields = true }) catch return;
    const terminal = process.claudeHookTerminal() catch return;
    defer _ = c.close(terminal.fd);
    const now: i64 = @intCast(@divFloor(std.Io.Clock.real.now(io.get()).toNanoseconds(), std.time.ns_per_s));
    var buf: [384]u8 = undefined;
    const sequence = encode(&buf, input, terminal.pid, now, token) orelse return;
    _ = c.write(terminal.fd, sequence.ptr, sequence.len);
}

fn encode(buf: []u8, input: Input, pid: i32, time: i64, token: []const u8) ?[]const u8 {
    var fields_buf: [192]u8 = undefined;
    const fields = if (std.mem.eql(u8, input.hook_event_name, events[2])) blk: {
        if (!std.mem.eql(u8, input.reason, "prompt_input_exit") and !std.mem.eql(u8, input.reason, "logout") and
            !std.mem.eql(u8, input.reason, "exit")) return null;
        break :blk std.fmt.bufPrint(&fields_buf, "pid={d}:time={d}:clear=1", .{ pid, time }) catch return null;
    } else blk: {
        if (!std.mem.eql(u8, input.hook_event_name, events[0]) and !std.mem.eql(u8, input.hook_event_name, events[1])) return null;
        if (!validUuid(input.session_id)) return null;
        var id_buf: [48]u8 = undefined;
        const id = std.base64.standard.Encoder.encode(&id_buf, input.session_id);
        // Base64 for "claude", "--resume", and the UUID. The owner reads the
        // actual working directory from Claude's process.
        break :blk std.fmt.bufPrint(&fields_buf, "pid={d}:time={d}:argv=Y2xhdWRl,LS1yZXN1bWU=,{s}", .{ pid, time, id }) catch return null;
    };
    return std.fmt.bufPrint(buf, "\x1b]7577;{s}:mac={s}\x1b\\", .{ fields, &protocol.mac(fields, token) }) catch null;
}

fn validUuid(id: []const u8) bool {
    if (id.len != 36) return false;
    for (id, 0..) |ch, i| {
        if (i == 8 or i == 13 or i == 18 or i == 23) {
            if (ch != '-') return false;
        } else if (!std.ascii.isHex(ch)) return false;
    }
    return true;
}
