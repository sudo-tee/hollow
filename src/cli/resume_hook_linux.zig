const std = @import("std");
const c = @import("posix_c");
const io = @import("../io.zig");
const protocol = @import("../agent/program_resume.zig");
const process = @import("../agent/resume_process_linux.zig");

pub const Harness = enum {
    claude,
    codex,

    pub fn events(self: Harness) []const []const u8 {
        return switch (self) {
            .claude => &.{ "SessionStart", "UserPromptSubmit", "SessionEnd" },
            // Codex currently reports "other" for all SessionEnd events.
            // The owner already drops records after an ordinary process exit.
            .codex => &.{ "SessionStart", "UserPromptSubmit" },
        };
    }
};

const Input = struct {
    hook_event_name: []const u8,
    session_id: []const u8 = "",
    reason: []const u8 = "",
};

pub fn run(a: std.mem.Allocator, harness: Harness) void {
    const token = io.getEnvVarOwned(a, "OSC7577_TOKEN") catch return;
    if (!protocol.validToken(token)) return;
    const transport = io.getEnvVarOwned(a, "HOLLOW_TRANSPORT") catch return;
    if (!std.mem.eql(u8, transport, "osc")) return;
    var reader = std.Io.File.stdin().readerStreaming(io.get(), &.{});
    const bytes = reader.interface.allocRemaining(a, .limited(2 * 1024 * 1024)) catch return;
    const input = std.json.parseFromSliceLeaky(Input, a, bytes, .{ .ignore_unknown_fields = true }) catch return;
    const terminal = process.hookTerminal(@tagName(harness)) catch return;
    defer _ = c.close(terminal.fd);
    const now: i64 = @intCast(@divFloor(std.Io.Clock.real.now(io.get()).toNanoseconds(), std.time.ns_per_s));
    var buf: [384]u8 = undefined;
    const sequence = encode(&buf, harness, input, terminal.pid, now, token) orelse return;
    _ = c.write(terminal.fd, sequence.ptr, sequence.len);
}

fn encode(buf: []u8, harness: Harness, input: Input, pid: i32, time: i64, token: []const u8) ?[]const u8 {
    var fields_buf: [192]u8 = undefined;
    const fields = if (harness == .claude and std.mem.eql(u8, input.hook_event_name, "SessionEnd")) blk: {
        if (!std.mem.eql(u8, input.reason, "prompt_input_exit") and !std.mem.eql(u8, input.reason, "logout") and
            !std.mem.eql(u8, input.reason, "exit")) return null;
        break :blk std.fmt.bufPrint(&fields_buf, "pid={d}:time={d}:clear=1", .{ pid, time }) catch return null;
    } else blk: {
        if (!std.mem.eql(u8, input.hook_event_name, "SessionStart") and !std.mem.eql(u8, input.hook_event_name, "UserPromptSubmit")) return null;
        if (!validUuid(input.session_id)) return null;
        var id_buf: [48]u8 = undefined;
        var name_buf: [8]u8 = undefined;
        var verb_buf: [12]u8 = undefined;
        const name = std.base64.standard.Encoder.encode(&name_buf, @tagName(harness));
        const verb = std.base64.standard.Encoder.encode(&verb_buf, if (harness == .claude) "--resume" else "resume");
        const id = std.base64.standard.Encoder.encode(&id_buf, input.session_id);
        // The owner reads the working directory from the running program.
        break :blk std.fmt.bufPrint(&fields_buf, "pid={d}:time={d}:argv={s},{s},{s}", .{ pid, time, name, verb, id }) catch return null;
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
