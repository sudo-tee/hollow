//! OSC 7577 report authentication and syntax. No process or filesystem I/O.
const std = @import("std");

pub const osc_prefix = "7577;";
pub const max_body = 4096;
pub const max_args = 64;
pub const clock_window = 60;
pub const token_len = 43;
pub const Token = [token_len:0]u8;
pub const Pid = i32;

pub const Inbox = struct {
    const capacity = 8;
    const Slot = struct { bytes: [max_body]u8, len: usize };
    slots: [capacity]Slot = undefined,
    head: usize = 0,
    len: usize = 0,
    overflow: u64 = 0,
    truncated: u64 = 0,
    pending: bool = false,

    /// Content is the entire unknown OSC, without introducer or terminator.
    pub fn pushOsc(self: *Inbox, content: []const u8, truncated: bool) void {
        if (!std.mem.startsWith(u8, content, osc_prefix)) return;
        const body = content[osc_prefix.len..];
        if (truncated or body.len > max_body) {
            self.truncated +|= 1;
            return;
        }
        if (std.mem.eql(u8, body, "?")) return;
        if (self.len == capacity) {
            self.overflow +|= 1;
            return;
        }
        const tail = &self.slots[(self.head + self.len) % capacity];
        tail.len = body.len;
        @memcpy(tail.bytes[0..body.len], body);
        self.len += 1;
    }

    /// Callback bytes are borrowed from Ghostty. Stage them until the
    /// enclosing terminal write can verify how the string ended.
    pub fn stageOsc(self: *Inbox, content: []const u8, truncated: bool) void {
        std.debug.assert(!self.pending);
        const len = self.len;
        self.pushOsc(content, truncated);
        self.pending = self.len != len;
    }

    pub fn finish(self: *Inbox, complete: bool) void {
        if (!self.pending) return;
        if (!complete) self.len -= 1;
        self.pending = false;
    }

    /// Borrowed until the caller feeds more VT output.
    pub fn pop(self: *Inbox) ?[]const u8 {
        if (self.len == @as(usize, @intFromBool(self.pending))) return null;
        const slot = &self.slots[self.head];
        self.head = (self.head + 1) % capacity;
        self.len -= 1;
        return slot.bytes[0..slot.len];
    }
};

pub fn encodeToken(random: [32]u8) Token {
    var token: Token = undefined;
    _ = std.base64.url_safe_no_pad.Encoder.encode(token[0..token_len], &random);
    token[token_len] = 0;
    return token;
}

pub fn validToken(token: []const u8) bool {
    if (token.len != token_len) return false;
    var random: [32]u8 = undefined;
    std.base64.url_safe_no_pad.Decoder.decode(&random, token) catch return false;
    return true;
}

pub const Times = struct {
    pub const Entry = struct { pid: Pid, time: i64 };
    entries: [64]Entry = undefined,
    len: usize = 0,

    pub fn last(self: *const Times, pid: Pid) ?i64 {
        for (self.entries[0..self.len]) |entry| if (entry.pid == pid) return entry.time;
        return null;
    }

    /// Called only after the owner has accepted a report (including clear).
    /// Do not evict a still-replayable timestamp to admit a new pid.
    pub fn remember(self: *Times, pid: Pid, time: i64, now: i64) bool {
        var i: usize = 0;
        while (i < self.len) {
            const entry = &self.entries[i];
            if (entry.pid == pid) {
                entry.time = @max(entry.time, time);
                return true;
            }
            if (entry.time < now -| clock_window) {
                self.len -= 1;
                entry.* = self.entries[self.len];
            } else i += 1;
        }
        if (self.len == self.entries.len) return false;
        self.entries[self.len] = .{ .pid = pid, .time = time };
        self.len += 1;
        return true;
    }
};

pub const Report = struct {
    pid: Pid,
    time: i64,
    cwd: ?[]const u8 = null,
    /// An empty slice represents clear. Strings borrow the caller's scratch.
    argv: []const []const u8 = &.{},
};

pub const Scratch = struct {
    argv: [max_args][]const u8 = undefined,
    bytes: [max_body]u8 = undefined,
    used: usize = 0,
};

pub const RejectReason = enum { syntax, duplicate, required, unsupported, text, command, cwd, too_many_args };

pub const Result = union(enum) {
    ignored: enum { truncated, reserved, mac, clock, replay },
    rejected: struct {
        pid: ?Pid,
        reason: RejectReason,
    },
    report: Report,
};

const Key = enum { pid, time, argv, cwd, clear, need, mac };

pub fn validate(body: []const u8, truncated: bool, token: []const u8, now: i64, times: *const Times, scratch: *Scratch) Result {
    if (truncated or body.len > max_body) return .{ .ignored = .truncated };
    if (std.mem.eql(u8, body, "?")) return .{ .ignored = .reserved };
    const suffix_len = ":mac=".len + 64;
    if (body.len <= suffix_len) return .{ .ignored = .mac };
    const fields = body[0 .. body.len - suffix_len];
    const suffix = body[fields.len..];
    if (!std.mem.startsWith(u8, suffix, ":mac=")) return .{ .ignored = .mac };
    const encoded = suffix[":mac=".len..][0..64].*;
    for (encoded) |ch| switch (ch) {
        '0'...'9', 'a'...'f' => {},
        else => return .{ .ignored = .mac },
    };
    if (!std.crypto.timing_safe.eql([64]u8, encoded, mac(fields, token))) return .{ .ignored = .mac };

    const time = decimal(i64, findValue(fields, "time", false) orelse return .{ .ignored = .clock }) orelse return .{ .ignored = .clock };
    if (time < now -| clock_window or time > now +| clock_window) return .{ .ignored = .clock };
    const pid = if (findValue(fields, "pid", true)) |value| decimal(Pid, value) else null;
    if (pid) |id| if (times.last(id)) |previous| {
        if (time < previous) return .{ .ignored = .replay };
    };

    scratch.used = 0;
    var argv_count: usize = 0;
    var clear = false;
    var cwd: ?[]const u8 = null;
    var pairs = std.mem.splitScalar(u8, fields, ':');
    while (true) {
        const offset = pairs.index orelse break;
        const pair = pairs.next() orelse break;
        const eq = std.mem.indexOfScalar(u8, pair, '=') orelse return reject(pid, .syntax);
        const key = pair[0..eq];
        const value = pair[eq + 1 ..];
        if (!validKey(key) or !validValue(value)) return reject(pid, .syntax);
        if (std.mem.eql(u8, key, "mac") or containsKey(fields[0..offset], key)) return reject(pid, .duplicate);
        switch (std.meta.stringToEnum(Key, key) orelse continue) {
            .pid, .time => {},
            .mac => unreachable,
            .need => {
                var needs = std.mem.splitScalar(u8, value, ',');
                while (needs.next()) |need| {
                    if (std.meta.stringToEnum(Key, need) == null) return reject(pid, .unsupported);
                }
            },
            .clear => {
                if (!std.mem.eql(u8, value, "1")) return reject(pid, .syntax);
                clear = true;
            },
            .cwd => {
                const path = decode(scratch, value) orelse return reject(pid, .text);
                if (path.len == 0 or path[0] != '/') return reject(pid, .cwd);
                cwd = path;
            },
            .argv => {
                var args = std.mem.splitScalar(u8, value, ',');
                while (args.next()) |arg| {
                    if (argv_count == max_args) return reject(pid, .too_many_args);
                    const text = decode(scratch, arg) orelse return reject(pid, .text);
                    if (text.len == 0) return reject(pid, .text);
                    if (argv_count == 0 and !validCommand(text)) return reject(pid, .command);
                    scratch.argv[argv_count] = text;
                    argv_count += 1;
                }
            },
        }
    }
    if (clear == (argv_count != 0)) return reject(pid, .required);
    return .{ .report = .{
        .pid = pid orelse return reject(null, .required),
        .time = time,
        .cwd = cwd,
        .argv = scratch.argv[0..argv_count],
    } };
}

fn reject(pid: ?Pid, reason: RejectReason) Result {
    return .{ .rejected = .{ .pid = pid, .reason = reason } };
}

pub fn mac(fields: []const u8, token: []const u8) [64]u8 {
    var hash = std.crypto.hash.sha2.Sha256.init(.{});
    hash.update(fields);
    hash.update(":");
    hash.update(token);
    return std.fmt.bytesToHex(hash.finalResult(), .lower);
}

fn containsKey(fields: []const u8, key: []const u8) bool {
    var pairs = std.mem.splitScalar(u8, fields, ':');
    while (pairs.next()) |pair| {
        const eq = std.mem.indexOfScalar(u8, pair, '=') orelse continue;
        if (std.mem.eql(u8, pair[0..eq], key)) return true;
    }
    return false;
}

fn findValue(fields: []const u8, key: []const u8, unique: bool) ?[]const u8 {
    var pairs = std.mem.splitScalar(u8, fields, ':');
    var found: ?[]const u8 = null;
    while (pairs.next()) |pair| {
        const eq = std.mem.indexOfScalar(u8, pair, '=') orelse continue;
        if (!std.mem.eql(u8, pair[0..eq], key)) continue;
        // A duplicate pid is ambiguous and must not remove a record.
        if (found != null) return null;
        found = pair[eq + 1 ..];
        if (!unique) return found;
    }
    return found;
}

fn decimal(comptime T: type, value: []const u8) ?T {
    if (value.len == 0 or value[0] == '0') return null;
    for (value) |ch| if (!std.ascii.isDigit(ch)) return null;
    return std.fmt.parseInt(T, value, 10) catch null;
}

fn validKey(value: []const u8) bool {
    if (value.len == 0) return false;
    for (value) |ch| if (ch < 'a' or ch > 'z') return false;
    return true;
}

fn validValue(value: []const u8) bool {
    for (value) |ch| switch (ch) {
        'A'...'Z', 'a'...'z', '0'...'9', '_', '.', ',', '+', '/', '=', '-' => {},
        else => return false,
    };
    return true;
}

fn decode(scratch: *Scratch, value: []const u8) ?[]const u8 {
    const decoder = if (std.mem.indexOfScalar(u8, value, '=') != null)
        std.base64.standard.Decoder
    else
        std.base64.standard_no_pad.Decoder;
    const len = decoder.calcSizeForSlice(value) catch return null;
    if (len > scratch.bytes.len - scratch.used) return null;
    const out = scratch.bytes[scratch.used..][0..len];
    decoder.decode(out, value) catch return null;
    if (!validText(out)) return null;
    scratch.used += len;
    return out;
}

pub fn validText(text: []const u8) bool {
    const utf8 = std.unicode.Utf8View.init(text) catch return false;
    var iter = utf8.iterator();
    while (iter.nextCodepoint()) |codepoint| {
        if (codepoint < 0x20 or (codepoint >= 0x7f and codepoint <= 0x9f)) return false;
    }
    return true;
}

pub fn validCommand(text: []const u8) bool {
    if (text.len == 0) return false;
    if (std.mem.indexOfScalar(u8, text, '=') != null) return false;
    if (text[0] == '/') return true;
    return text[0] != '-' and !std.mem.eql(u8, text, ".") and !std.mem.eql(u8, text, "..") and
        std.mem.indexOfScalar(u8, text, '/') == null;
}

const example_token = "dummy-token-replace-me";
const example_time = 1795543200;

test "protocol example hashes, commands and clear" {
    var scratch: Scratch = .{};
    const times: Times = .{};
    const nvim = validate(
        "pid=74877:time=1795543200:argv=bnZpbQ==,LVM=,L2hvbWUvdXNlci8ubG9jYWwvc3RhdGUvbnZpbS9zZXNzaW9ucy84ZjJjMWQudmlt:mac=9dbb99bfb856749a87563839d7ce9062818d78cf25909db93f309e0cd3b1909b",
        false,
        example_token,
        example_time,
        &times,
        &scratch,
    ).report;
    try std.testing.expectEqual(@as(Pid, 74877), nvim.pid);
    try std.testing.expectEqual(@as(i64, example_time), nvim.time);
    try std.testing.expectEqual(@as(usize, 3), nvim.argv.len);
    try std.testing.expectEqualStrings("nvim", nvim.argv[0]);
    try std.testing.expectEqualStrings("-S", nvim.argv[1]);
    try std.testing.expectEqualStrings("/home/user/.local/state/nvim/sessions/8f2c1d.vim", nvim.argv[2]);
    const clear = validate("pid=74877:time=1795543200:clear=1:mac=c30603369f98fef581a4098be889175b0c74f0641e49f8b25f4326cb38f97c93", false, example_token, example_time, &times, &scratch);
    try std.testing.expectEqual(@as(usize, 0), clear.report.argv.len);
    const lazygit = validate("pid=74877:time=1795543200:argv=bGF6eWdpdA==:cwd=L2hvbWUvdXNlci9zcmMvcHJvamVjdA==:mac=35cb909805c380336efd3689a125acc774a9dec8422a1d21492ebec06ca758e1", false, example_token, example_time, &times, &scratch);
    try std.testing.expectEqualStrings("lazygit", lazygit.report.argv[0]);
    try std.testing.expectEqualStrings("/home/user/src/project", lazygit.report.cwd.?);
    const wrapper = validate("pid=90412:time=1795543200:argv=cmVzdW1lLXdyYXA=,c3No,ZGV2Ym94:mac=e76149d0ba54a83570ffab0583867dacdfa23928ba9d18604f0badea88b62b65", false, example_token, example_time, &times, &scratch);
    try std.testing.expectEqualStrings("resume-wrap", wrapper.report.argv[0]);
}

fn validateSigned(fields: []const u8, now: i64, times: *const Times, scratch: *Scratch) !Result {
    var body: [max_body]u8 = undefined;
    const hash = mac(fields, example_token);
    return validate(try std.fmt.bufPrint(&body, "{s}:mac={s}", .{ fields, &hash }), false, example_token, now, times, scratch);
}

test "authentication and freshness checks never reject a report" {
    var scratch: Scratch = .{};
    var times: Times = .{};
    const fields = "pid=42:time=100:argv=bnZpbQ";
    const valid = "pid=42:time=100:argv=bnZpbQ:mac=" ++ mac(fields, example_token);
    try std.testing.expectEqual(.reserved, validate("?", false, example_token, 100, &times, &scratch).ignored);
    try std.testing.expectEqual(.truncated, validate(valid, true, example_token, 100, &times, &scratch).ignored);
    try std.testing.expectEqual(.truncated, validate(&@as([max_body + 1]u8, @splat('x')), false, example_token, 100, &times, &scratch).ignored);
    try std.testing.expectEqual(.mac, validate(fields, false, example_token, 100, &times, &scratch).ignored);
    try std.testing.expectEqual(.mac, validate(valid, false, "wrong-token", 100, &times, &scratch).ignored);
    try std.testing.expectEqual(.mac, validate("mac=" ++ mac(fields, example_token) ++ ":" ++ fields, false, example_token, 100, &times, &scratch).ignored);
    try std.testing.expectEqual(.clock, validate(valid, false, example_token, 161, &times, &scratch).ignored);
    try std.testing.expectEqual(.clock, validate(valid, false, example_token, 39, &times, &scratch).ignored);
    try std.testing.expectEqual(.clock, (try validateSigned("pid=42:clear=1", 100, &times, &scratch)).ignored);
    try std.testing.expect(validate(valid, false, example_token, 160, &times, &scratch) == .report);
    try std.testing.expect(times.remember(42, 101, 100));
    try std.testing.expectEqual(.replay, validate(valid, false, example_token, 100, &times, &scratch).ignored);
    try std.testing.expect((try validateSigned("pid=42:time=101:clear=1", 100, &times, &scratch)) == .report);
}

test "authenticated syntax failures reject with an unambiguous owner only" {
    var scratch: Scratch = .{};
    const times: Times = .{};
    for ([_]struct { []const u8, RejectReason }{
        .{ "argv=Li9ydW4uc2g=", .command }, // ./run.sh
        .{ "argv=LT8=", .command }, // -?
        .{ "argv=YT1i", .command }, // a=b
        .{ "argv=bnZpbQ==:clear=1", .required },
        .{ "argv=bnZpbQ==:cwd=cHJvamVjdA==", .cwd },
        .{ "argv=bnZpbQ==:need=later", .unsupported },
        .{ "argv=bnZpbQ==:later=1:later=2", .duplicate },
        .{ "argv=bnZpbQ==:time=100", .duplicate },
        .{ "argv=bnZpbQ=", .text },
        .{ "argv=bnZpbQ==,", .text },
        .{ "argv=bnZpbQ==,Cg==", .text }, // newline
        .{ "argv=bnZpbQ==,woA=", .text }, // U+0080
        .{ "argv=bnZpbQ==,/w==", .text }, // invalid UTF-8
        .{ "clear=0", .syntax },
        .{ "clear=1:", .syntax },
    }) |case| {
        var fields: [256]u8 = undefined;
        const result = try validateSigned(try std.fmt.bufPrint(&fields, "pid=42:time=100:{s}", .{case[0]}), 100, &times, &scratch);
        try std.testing.expectEqual(case[1], result.rejected.reason);
        try std.testing.expectEqual(@as(?Pid, 42), result.rejected.pid);
    }
    const dup_pid = try validateSigned("pid=42:time=100:pid=43:clear=1", 100, &times, &scratch);
    try std.testing.expectEqual(.duplicate, dup_pid.rejected.reason);
    try std.testing.expectEqual(@as(?Pid, null), dup_pid.rejected.pid);
    const overflow = try validateSigned("pid=2147483648:time=100:clear=1", 100, &times, &scratch);
    try std.testing.expectEqual(@as(?Pid, null), overflow.rejected.pid);
    const extension = try validateSigned("pid=42:time=100:argv=bnZpbQ:later=a_b:need=pid,time,argv,mac", 100, &times, &scratch);
    try std.testing.expectEqualStrings("nvim", extension.report.argv[0]);
}

test "argument count and replay table remain bounded" {
    var scratch: Scratch = .{};
    var times: Times = .{};
    var fields_buf: ["pid=100:time=100:argv=bg".len + 3 * (max_args - 1)]u8 = undefined;
    var fields_writer: std.Io.Writer = .fixed(&fields_buf);
    try fields_writer.writeAll("pid=100:time=100:argv=bg");
    for (1..max_args) |_| try fields_writer.writeAll(",YQ");
    const fields = fields_writer.buffered();
    try std.testing.expectEqual(max_args, (try validateSigned(fields, 100, &times, &scratch)).report.argv.len);
    var overflow_buf: [fields_buf.len + 3]u8 = undefined;
    const overflow = try std.fmt.bufPrint(&overflow_buf, "{s},YQ", .{fields});
    try std.testing.expectEqual(.too_many_args, (try validateSigned(overflow, 100, &times, &scratch)).rejected.reason);
    for (1..65) |pid| try std.testing.expect(times.remember(@intCast(pid), 100, 100));
    try std.testing.expect(!times.remember(100, 101, 101));
    try std.testing.expectEqual(@as(?i64, 100), times.last(1));
    try std.testing.expect(times.remember(100, 161, 161));
    try std.testing.expectEqual(@as(?i64, null), times.last(1));
}

test "pane token encoding is unpadded URL-safe base64" {
    const token = encodeToken(@splat(0xff));
    try std.testing.expect(validToken(&token));
    try std.testing.expectEqualStrings("__________________________________________8", &token);
    try std.testing.expect(!validToken("inherited"));
}

test "report inbox filters and drops new reports when full" {
    var inbox: Inbox = .{};
    inbox.pushOsc("7578;not-a-report", false);
    inbox.pushOsc("7577;?", false);
    inbox.pushOsc("7577;partial", true);
    for (0..Inbox.capacity) |i| {
        var buf: [16]u8 = undefined;
        inbox.pushOsc(try std.fmt.bufPrint(&buf, "7577;{d}", .{i}), false);
    }
    inbox.pushOsc("7577;overflow", false);
    try std.testing.expectEqual(@as(u64, 1), inbox.overflow);
    try std.testing.expectEqual(@as(u64, 1), inbox.truncated);
    for (0..Inbox.capacity) |i| {
        const body = inbox.pop().?;
        try std.testing.expectEqual(i, try std.fmt.parseInt(usize, body, 10));
    }
    try std.testing.expect(inbox.pop() == null);
    inbox.pushOsc("7577;next", false);
    try std.testing.expectEqualStrings("next", inbox.pop().?);
}
