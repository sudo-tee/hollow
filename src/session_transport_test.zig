const std = @import("std");
const io = @import("io.zig");
const core = @import("session/client.zig");
const transport = @import("session/transport.zig");
const p = core.p;
const a = std.testing.allocator;

fn receive(client: *core.Client, kind: p.Kind, value: anytype) !void {
    const body = try p.stringify(a, value);
    defer a.free(body);
    try client.receive(p.header(kind, 0, body.len), body);
}

fn welcome(client: *core.Client) !void {
    try receive(client, .welcome, p.Welcome{ .ghostty = "test", .snapshot = .binary, .owner_pid = 1 });
    client.poll().?.deinit();
}

fn attach(client: *core.Client) !void {
    const id = try client.request(.{ .id = 0, .op = .attach, .session = "test-session" });
    client.nextWrite().?.deinit();
    try receive(client, .reply, p.Reply{
        .id = id,
        .session = .{ .id = "test-session", .attached = true, .revision = 0, .panes = &.{.{ .id = 1, .cols = 80, .rows = 24 }} },
    });
    client.poll().?.deinit();
}

test "session client holds requests until welcome and records ambiguous submission" {
    var client: core.Client = .{ .allocator = a, .identity = "test" };
    defer client.deinit();
    const first = try client.request(.{ .id = 999, .op = .create });
    const second = try client.request(.{ .id = 999, .op = .list });
    try std.testing.expect(client.nextWrite() == null);
    try std.testing.expectEqual(core.RequestState.queued, client.requestState(first));
    try welcome(&client);
    const frame = client.nextWrite().?;
    defer frame.deinit();
    const parsed = try p.parse(p.Request, a, frame.payload);
    defer parsed.deinit();
    try std.testing.expectEqual(first, parsed.value.id);
    try std.testing.expectEqual(core.RequestState.submitted, client.requestState(first));
    client.ended = true;
    try std.testing.expectEqual(core.RequestState.uncertain, client.requestState(first));
    try std.testing.expectEqual(core.RequestState.not_sent, client.requestState(second));
    try std.testing.expect(client.nextWrite() == null);
    try std.testing.expectError(error.Disconnected, client.request(.{ .id = 0, .op = .create }));
}

test "session client records a valid welcome host and ignores an invalid one" {
    var client: core.Client = .{ .allocator = a, .identity = "test" };
    defer client.deinit();
    try receive(&client, .welcome, p.Welcome{ .ghostty = "test", .snapshot = .binary, .owner_pid = 1, .host = "0123456789abcdef0123456789abcdef" });
    client.poll().?.deinit();
    try std.testing.expectEqualStrings("0123456789abcdef0123456789abcdef", client.host());

    var other: core.Client = .{ .allocator = a, .identity = "test" };
    defer other.deinit();
    try receive(&other, .welcome, p.Welcome{ .ghostty = "test", .snapshot = .binary, .owner_pid = 1, .host = "bad host\x1b" });
    other.poll().?.deinit();
    try std.testing.expect(other.ready);
    try std.testing.expectEqualStrings("", other.host());
}

test "session client validates welcome format direction and reply correlation" {
    var client: core.Client = .{ .allocator = a, .identity = "test" };
    defer client.deinit();
    try std.testing.expectError(error.ExpectedWelcome, client.receive(p.header(.snapshot_end, 1, 0), ""));
    try std.testing.expectError(error.ProtocolMismatch, receive(&client, .welcome, p.Welcome{ .version = 2, .ghostty = "test", .snapshot = .binary, .owner_pid = 1 }));
    try std.testing.expectError(error.IdentityMismatch, receive(&client, .welcome, p.Welcome{ .ghostty = "other", .snapshot = .binary, .owner_pid = 1 }));
    try receive(&client, .welcome, p.Welcome{ .ghostty = "other", .snapshot = .vt, .owner_pid = 1 });
    client.poll().?.deinit();
    try std.testing.expectEqual(p.SnapshotFormat.vt, client.format.?);
    try std.testing.expectError(error.DuplicateWelcome, receive(&client, .welcome, p.Welcome{ .ghostty = "test", .snapshot = .binary, .owner_pid = 1 }));
    try std.testing.expectError(error.InvalidKind, client.receive(p.header(.input, 1, 1), "x"));
    const id = try client.request(.{ .id = 0, .op = .list });
    try std.testing.expectError(error.UnexpectedReply, receive(&client, .reply, p.Reply{ .id = id }));
    client.nextWrite().?.deinit();
    try receive(&client, .reply, p.Reply{ .id = id });
    try std.testing.expectEqual(core.RequestState.reply_pending, client.requestState(id));
    try std.testing.expectError(error.UnexpectedReply, receive(&client, .reply, p.Reply{ .id = id }));
    client.poll().?.deinit();
    try std.testing.expectEqual(core.RequestState.unknown, client.requestState(id));
}

test "session client never submits WSL pin operations to a legacy owner" {
    var client: core.Client = .{ .allocator = a, .identity = "test" };
    defer client.deinit();
    try welcome(&client);
    try std.testing.expectError(error.Unsupported, client.request(.{ .id = 0, .op = .hold_wsl, .wsl = .{ .distro = "fixture", .agent = "/agent" } }));
    try std.testing.expect(client.nextWrite() == null);
}

/// Receives one full output frame and discards it; parsing is reported
/// separately through consumedBytes.
fn receiveFrame(client: *core.Client, pane: u32) !void {
    const bytes: [p.max_data]u8 = @splat('x');
    try client.receive(p.header(.output, pane, bytes.len), &bytes);
    client.poll().?.deinit();
}

fn expectGrant(client: *core.Client, pane: u32, amount: u32) !void {
    const grant = client.nextWrite() orelse return error.TestExpectedGrant;
    defer grant.deinit();
    try std.testing.expectEqual(p.Kind.credit, grant.kind);
    try std.testing.expectEqual(pane, grant.pane);
    try std.testing.expectEqual(amount, try p.decodeCredit(grant.payload));
}

test "session client grants credit on receipt up to the receive-ahead bound" {
    var client: core.Client = .{ .allocator = a, .identity = "test" };
    defer client.deinit();
    try welcome(&client);
    try attach(&client);
    // Credit no longer waits for a GUI frame to parse: throughput is bound by
    // the transport round trip, not by 64 KiB per rendered frame.
    const ahead_frames = (core.pane_receive_ahead - p.window) / p.max_data;
    for (0..ahead_frames) |_| {
        try receiveFrame(&client, 1);
        try expectGrant(&client, 1, p.max_data);
    }
    // At the bound, the owner may still fill one window, then must wait.
    for (0..p.window / p.max_data) |_| try receiveFrame(&client, 1);
    try std.testing.expect(client.nextWrite() == null);
    try std.testing.expectError(error.InvalidCredit, client.receive(p.header(.output, 1, 1), "x"));
    try std.testing.expectEqual(core.pane_receive_ahead, client.buffered);
    try std.testing.expectError(error.InvalidCredit, client.consumedBytes(1, client.generation, core.pane_receive_ahead + 1));
    try client.consumedBytes(1, client.generation, p.max_data);
    try std.testing.expect(client.nextWrite() == null); // Still above the bound.
    try client.consumedBytes(1, client.generation, p.window - p.max_data);
    try expectGrant(&client, 1, p.window);
    const generation = client.generation;
    try attach(&client);
    try std.testing.expectEqual(@as(usize, 0), client.buffered);
    try client.consumedBytes(1, generation, p.max_data); // Same pane ID, old attachment.
    try std.testing.expect(client.nextWrite() == null);
}

test "session client aggregate receive-ahead retries a drained pane's withheld grant" {
    var client: core.Client = .{ .allocator = a, .identity = "test" };
    defer client.deinit();
    try welcome(&client);
    const id = try client.request(.{ .id = 0, .op = .attach, .session = "s" });
    client.nextWrite().?.deinit();
    const pane_count = core.receive_ahead / core.pane_receive_ahead + 1;
    var panes: [pane_count]p.PaneInfo = undefined;
    for (&panes, 1..) |*info, pane| info.* = .{ .id = @intCast(pane), .cols = 80, .rows = 24 };
    try receive(&client, .reply, p.Reply{ .id = id, .session = .{ .id = "s", .attached = true, .revision = 0, .panes = &panes } });
    client.poll().?.deinit();
    // Fill every other pane to its own bound, so together they fill the
    // aggregate one; the last window of each stays uncredited.
    const per_pane = core.pane_receive_ahead - p.window;
    for (1..pane_count) |pane| {
        for (0..per_pane / p.max_data) |_| {
            try receiveFrame(&client, @intCast(pane));
            try expectGrant(&client, @intCast(pane), p.max_data);
        }
        for (0..p.window / p.max_data) |_| try receiveFrame(&client, @intCast(pane));
    }
    try std.testing.expect(client.nextWrite() == null);
    try std.testing.expectEqual(core.receive_ahead, client.buffered);
    try receiveFrame(&client, pane_count);
    try std.testing.expect(client.nextWrite() == null);
    // The withheld pane parses everything it has, yet stays withheld.
    try client.consumedBytes(pane_count, client.generation, p.max_data);
    try std.testing.expect(client.nextWrite() == null);
    // Another pane's parse must release it; nothing else would.
    try client.consumedBytes(1, client.generation, p.window);
    try expectGrant(&client, 1, p.window);
    try expectGrant(&client, pane_count, p.max_data);
    try std.testing.expect(client.nextWrite() == null);
}

test "session client close releases the closed pane's receive-ahead" {
    var client: core.Client = .{ .allocator = a, .identity = "test" };
    defer client.deinit();
    try welcome(&client);
    try attach(&client);
    try client.receive(p.header(.output, 1, 3), "abc");
    try expectGrant(&client, 1, 3);
    const id = try client.request(.{ .id = 0, .op = .close, .pane = 1 });
    client.nextWrite().?.deinit();
    try receive(&client, .reply, p.Reply{ .id = id });
    try std.testing.expectEqual(@as(usize, 0), client.buffered);
    while (client.poll()) |message| message.deinit();
    try client.consumedBytes(1, client.generation, 3); // Late parse of a closed pane.
    try std.testing.expect(client.nextWrite() == null);
}

test "session client bounds queues and outstanding requests" {
    var client: core.Client = .{ .allocator = a, .identity = "test" };
    defer client.deinit();
    for (0..core.max_requests) |_| _ = try client.request(.{ .id = 0, .op = .list });
    try std.testing.expectError(error.ResourceExhausted, client.request(.{ .id = 0, .op = .list }));
    try welcome(&client);
    while (client.nextWrite()) |message| message.deinit();
    // A fresh client exercises receive queue bounds without pending work.
    var other: core.Client = .{ .allocator = a, .identity = "test" };
    defer other.deinit();
    try welcome(&other);
    try attach(&other);
    for (0..core.queue_frames) |_| try other.receive(p.header(.snapshot_end, 1, 0), "");
    try std.testing.expectError(error.ResourceExhausted, other.receive(p.header(.snapshot_end, 1, 0), ""));
    other.poll().?.deinit();
    try other.receive(p.header(.snapshot_end, 1, 0), "");
    try std.testing.expectError(error.PayloadTooLarge, other.receive(p.header(.snapshot, 1, p.max_data + 1), ""));
    var byte_bounded: core.Client = .{ .allocator = a, .identity = "test" };
    defer byte_bounded.deinit();
    const large = try a.alloc(u8, 300 * 1024);
    defer a.free(large);
    @memset(large, 'x');
    var count: usize = 0;
    while (true) {
        _ = byte_bounded.request(.{ .id = 0, .op = .layout, .layout = large }) catch |err| {
            try std.testing.expectEqual(error.ResourceExhausted, err);
            break;
        };
        count += 1;
    }
    try std.testing.expect(count < core.max_requests);
    try std.testing.expect(byte_bounded.outgoing.bytes <= core.queue_bytes);
}

test "session client never sends old pane actions or credits to a new attachment" {
    var client: core.Client = .{ .allocator = a, .identity = "test" };
    defer client.deinit();
    try welcome(&client);
    try attach(&client);
    try client.receive(p.header(.output, 1, 1), "x");
    try expectGrant(&client, 1, 1);
    const output = client.poll().?;
    defer output.deinit();
    const id = try client.request(.{ .id = 0, .op = .attach, .session = "other" });
    try std.testing.expectError(error.AttachmentPending, client.request(.{ .id = 0, .op = .close, .pane = 1 }));
    try std.testing.expectError(error.AttachmentPending, client.send(.input, 1, "stale"));
    client.nextWrite().?.deinit();
    try client.consumed(output);
    try std.testing.expect(client.nextWrite() == null); // Await attach result.
    try receive(&client, .reply, p.Reply{
        .id = id,
        .session = .{ .id = "other", .attached = true, .revision = 0, .panes = &.{.{ .id = 1, .cols = 80, .rows = 24 }} },
    });
    try std.testing.expectError(error.AttachmentPending, client.send(.input, 1, "not-published"));
    client.poll().?.deinit();
    try std.testing.expect(client.nextWrite() == null); // Stale credit dropped.
    try client.send(.input, 1, "stale");
    try receive(&client, .event, p.Event{ .event = .taken, .session = "other" });
    client.poll().?.deinit();
    try std.testing.expect(client.nextWrite() == null); // Take-over drops input.
}

test "session client close frees pane slots and detach keeps connection usable" {
    var client: core.Client = .{ .allocator = a, .identity = "test" };
    defer client.deinit();
    try welcome(&client);
    try attach(&client);
    const id = try client.request(.{ .id = 0, .op = .close, .pane = 1 });
    client.nextWrite().?.deinit();
    try receive(&client, .reply, p.Reply{ .id = id });
    client.poll().?.deinit();
    try std.testing.expectError(error.NotAttached, client.send(.input, 1, "closed"));
    for (2..core.max_panes + 4) |pane| {
        const spawn = try client.request(.{ .id = 0, .op = .spawn });
        client.nextWrite().?.deinit();
        try receive(&client, .reply, p.Reply{ .id = spawn, .pane = @intCast(pane) });
        client.poll().?.deinit();
        const close = try client.request(.{ .id = 0, .op = .close, .pane = @intCast(pane) });
        client.nextWrite().?.deinit();
        try receive(&client, .reply, p.Reply{ .id = close });
        client.poll().?.deinit();
    }
    const detach = try client.request(.{ .id = 0, .op = .detach });
    client.nextWrite().?.deinit();
    try receive(&client, .reply, p.Reply{ .id = detach });
    client.poll().?.deinit();
    try std.testing.expect(client.ready and !client.ended);
    _ = try client.request(.{ .id = 0, .op = .list });
    client.nextWrite().?.deinit();
}

test "session client transport API rejects invalid timeout on every platform" {
    std.testing.refAllDecls(transport.Connection);
    try std.testing.expectError(error.InvalidArgument, transport.Connection.create(a, io.get(), .{
        .agent = .{ .timeout_ms = 0 },
        .ghostty_identity = "test",
    }));
}

fn allocationFailures(allocator: std.mem.Allocator) !void {
    var client: core.Client = .{ .allocator = allocator, .identity = "test" };
    defer client.deinit();
    const id = try client.request(.{ .id = 0, .op = .list });
    const hello = "{\"ghostty\":\"test\",\"snapshot\":\"binary\",\"owner_pid\":1}";
    try client.receive(p.header(.welcome, 0, hello.len), hello);
    client.poll().?.deinit();
    client.nextWrite().?.deinit();
    const reply = "{\"id\":1,\"ok\":true,\"sessions\":[]}";
    client.receive(p.header(.reply, 0, reply.len), reply) catch |err| {
        try std.testing.expectEqual(core.RequestState.submitted, client.requestState(id));
        try std.testing.expect(client.poll() == null);
        return err;
    };
    client.poll().?.deinit();
}

test "session client allocation failure never loses a completed reply" {
    try std.testing.checkAllAllocationFailures(a, allocationFailures, .{});
}

test "session client keeps a welcome handoff notice only with hex builds" {
    var client: core.Client = .{ .allocator = a, .identity = "test" };
    defer client.deinit();
    const payload = "{\"ghostty\":\"test\",\"snapshot\":\"binary\",\"owner_pid\":7,\"handoff\":{\"from\":\"0123456789abcdef\",\"to\":\"fedcba9876543210\",\"ok\":true}}";
    try client.receive(p.header(.welcome, 0, payload.len), payload);
    client.poll().?.deinit();
    const notice = client.handoff.?;
    try std.testing.expectEqual(@as(i64, 7), notice.owner_pid);
    try std.testing.expectEqualStrings("0123456789ab", &notice.from);
    try std.testing.expectEqualStrings("fedcba987654", &notice.to);
    try std.testing.expect(notice.ok);

    var bad: core.Client = .{ .allocator = a, .identity = "test" };
    defer bad.deinit();
    const injected = "{\"ghostty\":\"test\",\"snapshot\":\"binary\",\"owner_pid\":7,\"handoff\":{\"from\":\"0123456789a\\n\",\"to\":\"fedcba9876543210\",\"ok\":true}}";
    try bad.receive(p.header(.welcome, 0, injected.len), injected);
    bad.poll().?.deinit();
    try std.testing.expect(bad.handoff == null);
}

fn inputAllocationFailures(allocator: std.mem.Allocator) !void {
    var client: core.Client = .{ .allocator = allocator, .identity = "test" };
    defer client.deinit();
    const hello = "{\"ghostty\":\"test\",\"snapshot\":\"binary\",\"owner_pid\":1}";
    try client.receive(p.header(.welcome, 0, hello.len), hello);
    client.poll().?.deinit();
    _ = try client.request(.{ .id = 0, .op = .attach, .session = "test" });
    client.nextWrite().?.deinit();
    const reply = "{\"id\":1,\"session\":{\"id\":\"test\",\"attached\":true,\"revision\":0,\"panes\":[{\"id\":1,\"cols\":80,\"rows\":24}]}}";
    try client.receive(p.header(.reply, 0, reply.len), reply);
    client.poll().?.deinit();
    const bytes: [2 * p.max_data + 3]u8 = @splat('x');
    client.input(1, &bytes) catch |err| {
        try std.testing.expect(client.nextWrite() == null);
        try std.testing.expectEqual(@as(usize, 0), client.outgoing.bytes);
        return err;
    };
    var count: usize = 0;
    while (client.nextWrite()) |message| {
        defer message.deinit();
        try std.testing.expectEqual(p.Kind.input, message.kind);
        count += message.payload.len;
    }
    try std.testing.expectEqual(bytes.len, count);
}

test "session client large paste admission is atomic across allocation failures" {
    try std.testing.checkAllAllocationFailures(a, inputAllocationFailures, .{});
}

test "session client coalesces zero-alloc credit grants and enforces attachment barrier" {
    var client: core.Client = .{ .allocator = a, .identity = "test" };
    defer client.deinit();
    const hello = "{\"ghostty\":\"test\",\"snapshot\":\"binary\",\"owner_pid\":1}";
    try client.receive(p.header(.welcome, 0, hello.len), hello);
    client.poll().?.deinit();
    _ = try client.request(.{ .id = 0, .op = .attach, .session = "test" });
    client.nextWrite().?.deinit();
    const reply = "{\"id\":1,\"session\":{\"id\":\"test\",\"attached\":true,\"revision\":0,\"panes\":[{\"id\":1,\"cols\":80,\"rows\":24}]}}";
    try client.receive(p.header(.reply, 0, reply.len), reply);
    client.poll().?.deinit();

    // Multiple output frames received in one batch coalesce into a single grant.
    try client.receive(p.header(.output, 1, 5), "hello");
    try client.receive(p.header(.output, 1, 6), " world");
    try std.testing.expectEqual(@as(usize, 1), client.grants_pending);
    try std.testing.expect(client.nextOutgoingFits(p.header_len + 4));
    try std.testing.expect(!client.nextOutgoingFits(p.header_len + 3));
    const coalesced = client.nextCreditGrant().?;
    try std.testing.expectEqual(@as(u32, 1), coalesced.pane);
    try std.testing.expectEqual(@as(u32, 11), coalesced.amount);
    try std.testing.expect(client.nextCreditGrant() == null);

    // A submitted attach request holds old-attachment credits until its reply.
    _ = try client.request(.{ .id = 0, .op = .attach, .session = "other" });
    const attach_msg = client.nextWrite().?;
    defer attach_msg.deinit();
    try std.testing.expectEqual(p.Kind.request, attach_msg.kind);
    try client.receive(p.header(.output, 1, 4), "late");
    try std.testing.expect(client.nextCreditGrant() == null);
    try std.testing.expect(!client.nextOutgoingFits(64));

    // A rejected attach keeps the old panes and releases the held grant.
    const rejected = "{\"id\":2,\"ok\":false,\"error\":\"NotFound\"}";
    try client.receive(p.header(.reply, 0, rejected.len), rejected);
    const held = client.nextCreditGrant().?;
    try std.testing.expectEqual(@as(u32, 1), held.pane);
    try std.testing.expectEqual(@as(u32, 4), held.amount);
    try std.testing.expect(client.nextCreditGrant() == null);
    while (client.poll()) |message| message.deinit();
}

test "session client negotiates expanded output window with v1 fallback and validation" {
    var client: core.Client = .{ .allocator = a, .identity = "test" };
    defer client.deinit();
    const hello_json = try client.hello();
    defer a.free(hello_json);
    const parsed_hello = try p.parse(p.Hello, a, hello_json);
    defer parsed_hello.deinit();
    try std.testing.expectEqual(@as(u32, p.max_window), parsed_hello.value.window);

    // Owner echoes negotiated window; client accepts > p.window in flight before taking grants.
    const welcome_json = "{\"ghostty\":\"test\",\"snapshot\":\"binary\",\"owner_pid\":1,\"window\":524288}";
    try client.receive(p.header(.welcome, 0, welcome_json.len), welcome_json);
    client.poll().?.deinit();
    try std.testing.expectEqual(@as(u32, p.max_window), client.window);
    _ = try client.request(.{ .id = 0, .op = .attach, .session = "test" });
    client.nextWrite().?.deinit();
    const reply = "{\"id\":1,\"session\":{\"id\":\"test\",\"attached\":true,\"revision\":0,\"panes\":[{\"id\":1,\"cols\":80,\"rows\":24}]}}";
    try client.receive(p.header(.reply, 0, reply.len), reply);
    client.poll().?.deinit();

    var block: [p.max_data]u8 = @splat('a');
    for (0..p.max_window / p.max_data) |_| try client.receive(p.header(.output, 1, block.len), &block);
    try std.testing.expectError(error.InvalidCredit, client.receive(p.header(.output, 1, 1), "x"));
    const grant = client.nextCreditGrant().?;
    try std.testing.expectEqual(@as(u32, p.max_window), grant.amount);
    while (client.poll()) |message| message.deinit();

    // Invalid owner welcome window is rejected.
    var bad: core.Client = .{ .allocator = a, .identity = "test" };
    defer bad.deinit();
    const too_small = "{\"ghostty\":\"test\",\"snapshot\":\"binary\",\"owner_pid\":1,\"window\":1024}";
    try std.testing.expectError(error.InvalidWelcome, bad.receive(p.header(.welcome, 0, too_small.len), too_small));
    const too_large = "{\"ghostty\":\"test\",\"snapshot\":\"binary\",\"owner_pid\":1,\"window\":1048576}";
    try std.testing.expectError(error.InvalidWelcome, bad.receive(p.header(.welcome, 0, too_large.len), too_large));
}

pub fn waitMessage(connection: *transport.Connection, kind: p.Kind) !transport.Message {
    const deadline = io.nanoTimestamp() + 5 * std.time.ns_per_s;
    while (io.nanoTimestamp() < deadline) {
        while (connection.poll()) |message| {
            if (message.kind == kind) return message;
            defer message.deinit();
            try connection.consumed(message);
        }
        if (connection.status().phase == .ended) return error.ConnectionEnded;
        try std.Io.sleep(io.get(), .fromMilliseconds(5), .awake);
    }
    return error.Timeout;
}

pub fn waitEnded(connection: *transport.Connection) !void {
    const deadline = io.nanoTimestamp() + 5 * std.time.ns_per_s;
    while (connection.status().phase != .ended) {
        if (io.nanoTimestamp() > deadline) return error.Timeout;
        try std.Io.sleep(io.get(), .fromMilliseconds(5), .awake);
    }
}

test "session transport negotiates times out and joins connectors without a welcome" {
    const connection = try transport.Connection.create(a, io.get(), .{
        .connector = .{ .argv = &.{ "/bin/sh", "-c", "exec sleep 30" } },
        .agent = .{ .path = "unused", .timeout_ms = 50 },
        .ghostty_identity = "test",
    });
    defer connection.destroy();
    const id = try connection.request(.{ .id = 0, .op = .create });
    try waitEnded(connection);
    try std.testing.expectEqual(error.Timeout, connection.status().failure.?);
    try std.testing.expectEqual(core.RequestState.not_sent, connection.requestState(id));
}

test "session transport cancel joins deployment and rejects future requests" {
    const connection = try transport.Connection.create(a, io.get(), .{
        .connector = .{ .argv = &.{ "/bin/sh", "-c", "exec sleep 30" } },
        .agent = .{ .path = "unused" },
        .ghostty_identity = "test",
    });
    connection.close();
    try std.testing.expectError(error.Disconnected, connection.request(.{ .id = 0, .op = .create }));
    connection.destroy();
}

// Connector fixtures still consume the real framed hello/request stream.
const fake_prelude =
    \\import os, sys, json, struct
    \\def exact(n):
    \\    out = b''
    \\    while len(out) < n:
    \\        data = os.read(0, n-len(out))
    \\        if not data: raise SystemExit(0)
    \\        out += data
    \\    return out
    \\def read():
    \\    k, s, n = struct.unpack('<BII', exact(9))
    \\    return k, s, exact(n)
    \\def send(k, s, data):
    \\    if isinstance(data, dict): data = json.dumps(data).encode()
    \\    wire = struct.pack('<BII', k, s, len(data)) + data
    \\    while wire:
    \\        wire = wire[os.write(1, wire):]
    \\assert read()[0] == 1
    \\send(16, 0, dict(ghostty='test', snapshot='vt', owner_pid=1))
    \\kind, stream, data = read()
    \\assert kind == 2
    \\request = json.loads(data)
    \\
;

test "session transport never replays create after lost reply" {
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const dir = try tmp.dir.realPathFileAlloc(io.get(), ".", a);
    defer a.free(dir);
    const log = try std.fmt.allocPrint(a, "{s}/submissions", .{dir});
    defer a.free(log);
    const script = fake_prelude ++ "with open(sys.argv[1], 'a') as f: f.write('create\\n')\n";
    const connection = try transport.Connection.create(a, io.get(), .{
        .connector = .{ .argv = &.{ "/usr/bin/python3", "-c", script, log } },
        .agent = .{ .path = "unused" },
        .ghostty_identity = "test",
    });
    defer connection.destroy();
    const id = try connection.request(.{ .id = 0, .op = .create });
    try waitEnded(connection);
    try std.testing.expectEqual(core.RequestState.uncertain, connection.requestState(id));
    const contents = try tmp.dir.readFileAlloc(io.get(), "submissions", a, .limited(1024));
    defer a.free(contents);
    try std.testing.expectEqualStrings("create\n", contents);
}

test "session transport times out unanswered requests as uncertain without replay" {
    const script = fake_prelude ++ "import time; time.sleep(30)\n";
    const connection = try transport.Connection.create(a, io.get(), .{
        .connector = .{ .argv = &.{ "/usr/bin/python3", "-c", script } },
        .agent = .{ .path = "unused", .timeout_ms = 500 },
        .ghostty_identity = "test",
    });
    defer connection.destroy();
    const id = try connection.request(.{ .id = 0, .op = .create });
    try waitEnded(connection);
    try std.testing.expectEqual(error.RequestTimeout, connection.status().failure.?);
    try std.testing.expectEqual(core.RequestState.uncertain, connection.requestState(id));
}

test "session transport watchdog sleeps while idle instead of polling" {
    const script = fake_prelude ++
        \\send(17, 0, dict(id=request['id'], sessions=[]))
        \\import time; time.sleep(30)
    ;
    const connection = try transport.Connection.create(a, io.get(), .{
        .connector = .{ .argv = &.{ "/usr/bin/python3", "-c", script } },
        .agent = .{ .path = "unused" },
        .ghostty_identity = "test",
    });
    defer connection.destroy();
    _ = try connection.request(.{ .id = 0, .op = .list });
    const reply = try waitMessage(connection, .reply);
    reply.deinit();
    const turns = connection.status().watchdog_turns;
    try std.Io.sleep(io.get(), .fromMilliseconds(200), .awake);
    try std.testing.expect(connection.status().watchdog_turns <= turns + 2);
}

test "session transport stalled writes are canceled without hanging teardown" {
    const script = fake_prelude ++
        \\send(17, 0, dict(id=request['id'], session=dict(id='test', attached=True, revision=0, panes=[dict(id=1, cols=80, rows=24)])))
        \\import time; time.sleep(30)
    ;
    const connection = try transport.Connection.create(a, io.get(), .{
        .connector = .{ .argv = &.{ "/usr/bin/python3", "-c", script } },
        .agent = .{ .path = "unused" },
        .ghostty_identity = "test",
    });
    defer connection.destroy();
    _ = try connection.request(.{ .id = 0, .op = .create });
    const reply = try waitMessage(connection, .reply);
    reply.deinit();
    const input: [p.max_data]u8 = @splat('x');
    while (true) {
        connection.send(.input, 1, &input) catch |err| {
            try std.testing.expectEqual(error.ResourceExhausted, err);
            break;
        };
    }
    try waitEnded(connection);
    try std.testing.expectEqual(error.WriteTimeout, connection.status().failure.?);
}

test "session transport backpressure stays bounded and cancel joins a full receive queue" {
    const script = fake_prelude ++
        \\send(17, 0, dict(id=request['id'], session=dict(id='test', attached=True, revision=0, panes=[dict(id=1, cols=80, rows=24)])))
        \\while True: send(21, 1, b'')
    ;
    const connection = try transport.Connection.create(a, io.get(), .{
        .connector = .{ .argv = &.{ "/usr/bin/python3", "-c", script } },
        .agent = .{ .path = "unused" },
        .ghostty_identity = "test",
    });
    defer connection.destroy();
    _ = try connection.request(.{ .id = 0, .op = .create });
    const deadline = io.nanoTimestamp() + 5 * std.time.ns_per_s;
    while (connection.status().queued_frames < core.queue_frames) {
        if (io.nanoTimestamp() >= deadline) return error.Timeout;
        if (connection.status().phase == .ended) return error.ConnectionEnded;
        try std.Io.sleep(io.get(), .fromMilliseconds(5), .awake);
    }
    try std.testing.expect(connection.status().queued_bytes <= core.queue_bytes);
    connection.close();
    try waitEnded(connection);
}

test "session transport rejects oversized headers before reading any payload" {
    const script = fake_prelude ++
        \\os.write(1, struct.pack('<BII', 19, 1, 16385))
        \\import time; time.sleep(30)
    ;
    const connection = try transport.Connection.create(a, io.get(), .{
        .connector = .{ .argv = &.{ "/usr/bin/python3", "-c", script } },
        .agent = .{ .path = "unused" },
        .ghostty_identity = "test",
    });
    defer connection.destroy();
    _ = try connection.request(.{ .id = 0, .op = .create });
    try waitEnded(connection);
    try std.testing.expectEqual(error.PayloadTooLarge, connection.status().failure.?);
}

test "updated connector replaces an empty old owner despite an idle GUI connection" {
    try replaceOldOwner(false);
}

test "updated connector preserves an old owner's live session and replaces it after close" {
    try replaceOldOwner(true);
}

test "POSIX owner recovers the saved layout after SIGKILL and SIGTERM" {
    const c = @import("posix_c");
    for ([_]c_int{ c.SIGKILL, c.SIGTERM }) |signal| try recoverOwner(signal);
}

fn sessionReply(connection: *transport.Connection, request: p.Request) !std.json.Parsed(p.Reply) {
    const id = try connection.request(request);
    const message = try waitMessage(connection, .reply);
    defer message.deinit();
    const reply = try std.json.parseFromSlice(p.Reply, a, message.payload, .{ .ignore_unknown_fields = true, .allocate = .alloc_always, .max_value_len = p.control_limit });
    errdefer reply.deinit();
    try std.testing.expectEqual(id, reply.value.id);
    return reply;
}

const report_script =
    \\umask 077
    \\printf '%s' "${OSC7577_TOKEN-}" > "token-$PROBE"
    \\printf 'RESUME_READY\n'
    \\while read -r mode pid time; do
    \\  case "$mode" in
    \\    quit) exit 0 ;;
    \\    clear) command=clear=1 ;;
    \\    invalid) command=argv=Li9iaW4 ;;
    \\    *) command=argv=c2g=,LS1yZXN1bWU= ;;
    \\  esac
    \\  if [ "$pid" = self ]; then pid=$$; fi
    \\  fields="pid=$pid:time=$time:$command"
    \\  token=${OSC7577_TOKEN-}
    \\  if [ "$mode" = wrongmac ]; then token=bad-token; fi
    \\  hash=$(printf '%s:%s' "$fields" "$token" | /usr/bin/sha256sum)
    \\  printf '\033]7577;%s:mac=%s\007RESUME_DONE\n' "$fields" "${hash%% *}"
    \\done
    \\
;

test "POSIX owner validates and persists OSC 7577 across handoff without saving its token" {
    const c = @import("posix_c");
    std.Io.Dir.accessAbsolute(io.get(), "/usr/bin/sha256sum", .{}) catch return error.SkipZigTest;
    const path = std.testing.environ.getAlloc(a, "HOLLOW_TEST_AGENT") catch return error.SkipZigTest;
    defer a.free(path);
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const dir = try tmp.dir.realPathFileAlloc(io.get(), ".", a);
    defer a.free(dir);
    try tmp.dir.writeFile(io.get(), .{ .sub_path = "probe.sh", .data = report_script });
    const older = try oldAgent(path, dir);
    defer a.free(older);
    const runtime_env = try std.fmt.allocPrint(a, "HOLLOW_SESSION_DIR={s}/socket", .{dir});
    defer a.free(runtime_env);
    const state_env = try std.fmt.allocPrint(a, "XDG_STATE_HOME={s}", .{dir});
    defer a.free(state_env);
    const options: transport.Options = .{
        .connector = .{ .argv = &.{ "/usr/bin/env", runtime_env, state_env, "OSC7577_TOKEN=inherited-from-login" } },
        .agent = .{ .path = path },
        .ghostty_identity = "test",
        .upgrade = "handoff",
    };
    var old_options = options;
    old_options.agent.path = older;
    defer {
        if (transport.Connection.create(a, io.get(), options)) |cleanup| {
            defer cleanup.destroy();
            if (sessionReply(cleanup, .{ .id = 0, .op = .kill_server })) |reply| reply.deinit() else |_| {}
            waitEnded(cleanup) catch {};
        } else |_| {}
    }
    const first = try transport.Connection.create(a, io.get(), old_options);
    defer first.destroy();
    const welcome_before = try waitMessage(first, .welcome);
    defer welcome_before.deinit();
    var spawn: p.Spawn = .{
        .argv = &.{ "/bin/sh", "probe.sh" },
        .cwd = dir,
        .shell_integration = false,
        .resume_allow_root = true,
        .env = &.{ .{ .key = "PROBE", .value = "one" }, .{ .key = "OSC7577_TOKEN", .value = "injected-by-client" } },
    };
    const created = try sessionReply(first, .{ .id = 0, .op = .create, .spawn = spawn });
    defer created.deinit();
    try std.testing.expect(created.value.ok);
    const session = created.value.session.?;
    const pane = session.panes[0].id;
    try waitShellOutput(first, "RESUME_READY");
    const token_one = try tmp.dir.readFileAlloc(io.get(), "token-one", a, .limited(100));
    defer a.free(token_one);
    try std.testing.expect(@import("agent/program_resume.zig").validToken(token_one));

    spawn.env = &.{.{ .key = "PROBE", .value = "two" }};
    const added = try sessionReply(first, .{ .id = 0, .op = .spawn, .spawn = spawn });
    defer added.deinit();
    try std.testing.expect(added.value.ok);
    try waitShellOutput(first, "RESUME_READY");
    const token_two = try tmp.dir.readFileAlloc(io.get(), "token-two", a, .limited(100));
    defer a.free(token_two);
    try std.testing.expect(@import("agent/program_resume.zig").validToken(token_two));
    try std.testing.expect(!std.mem.eql(u8, token_one, token_two));
    spawn.env = &.{ .{ .key = "PROBE", .value = "disabled" }, .{ .key = "OSC7577_TOKEN", .value = "injected-by-client" } };
    spawn.resume_enabled = false;
    const disabled = try sessionReply(first, .{ .id = 0, .op = .spawn, .spawn = spawn });
    defer disabled.deinit();
    try std.testing.expect(disabled.value.ok);
    try waitShellOutput(first, "RESUME_READY");
    const no_token = try tmp.dir.readFileAlloc(io.get(), "token-disabled", a, .limited(100));
    defer a.free(no_token);
    try std.testing.expectEqual(@as(usize, 0), no_token.len);

    const state_path = try std.fmt.allocPrint(a, "hollow/sessions/{s}.json", .{session.id});
    defer a.free(state_path);
    const now = c.time(null);
    var foreign_pid: [16]u8 = undefined;
    try sendReport(first, pane, "valid", try std.fmt.bufPrint(&foreign_pid, "{d}", .{c.getpid()}), now, .reject);
    try expectRecordCount(tmp.dir, state_path, pane, 0);
    try sendReport(first, pane, "valid", "self", now, .accept);
    {
        const file = try tmp.dir.readFileAlloc(io.get(), state_path, a, .limited(1024 * 1024));
        defer a.free(file);
        for ([_][]const u8{ token_one, token_two, "OSC7577_TOKEN", "injected-by-client", "inherited-from-login" }) |needle| {
            try std.testing.expect(std.mem.indexOf(u8, file, needle) == null);
        }
        const parsed = try parseResumeState(file);
        defer parsed.deinit();
        const records = stateRecords(parsed.value, pane);
        try std.testing.expectEqual(@as(usize, 1), records.len);
        const record = records[0];
        try std.testing.expectEqualStrings("sh", record.argv[0]);
        try std.testing.expectEqualStrings("--resume", record.argv[1]);
        try std.testing.expectEqualStrings(dir, record.cwd);
        try std.testing.expect(!record.reported_cwd and record.start_time != 0 and record.foreground);
    }
    try sendReport(first, pane, "wrongmac", "self", now, null);
    try expectRecordCount(tmp.dir, state_path, pane, 1);

    const second = try transport.Connection.create(a, io.get(), options);
    defer second.destroy();
    const welcome_after = try waitMessage(second, .welcome);
    defer welcome_after.deinit();
    const welcomed = try p.parse(p.Welcome, a, welcome_after.payload);
    defer welcomed.deinit();
    try std.testing.expect(welcomed.value.handoff.?.ok);
    const attached = try sessionReply(second, .{ .id = 0, .op = .attach, .session = session.id });
    defer attached.deinit();
    try std.testing.expect(attached.value.ok);
    try expectRecordCount(tmp.dir, state_path, pane, 1);
    const inspector = try transport.Connection.create(a, io.get(), options);
    defer inspector.destroy();
    const inspector_welcome = try waitMessage(inspector, .welcome);
    inspector_welcome.deinit();
    const inspected = try sessionReply(inspector, .{ .id = 0, .op = .resume_inspect, .session = session.id, .pane = pane });
    defer inspected.deinit();
    const inspection = inspected.value.resume_inspection orelse return error.MissingResumeRecord;
    try std.testing.expectEqualStrings("--resume", inspection.argv[1]);
    try std.testing.expectEqualStrings(dir, inspection.cwd);
    try std.testing.expectEqual(now, inspection.time);
    try sendReport(second, pane, "invalid", "self", now - 1, null);
    try expectRecordCount(tmp.dir, state_path, pane, 1);
    try sendReport(second, pane, "invalid", "self", now, .reject);
    try expectRecordCount(tmp.dir, state_path, pane, 0);
    try sendReport(second, pane, "valid", "self", now, .accept);
    try expectRecordCount(tmp.dir, state_path, pane, 1);
    try sendReport(second, pane, "clear", "self", now, .clear);
    try expectRecordCount(tmp.dir, state_path, pane, 0);
    const cleared = try sessionReply(inspector, .{ .id = 0, .op = .resume_inspect, .session = session.id, .pane = pane });
    defer cleared.deinit();
    try std.testing.expect(cleared.value.ok and cleared.value.resume_inspection == null);
    try sendReport(second, pane, "valid", "self", now, .accept);
    try second.send(.input, pane, "quit\n");
    const exited = try waitMessage(second, .exit);
    defer exited.deinit();
    try expectRecordCount(tmp.dir, state_path, pane, 1); // still within the exit grace window
    const respawned = try sessionReply(second, .{ .id = 0, .op = .respawn, .pane = pane });
    defer respawned.deinit();
    try std.testing.expect(respawned.value.ok);
    try waitShellOutput(second, "RESUME_READY");
    const new_token = try tmp.dir.readFileAlloc(io.get(), "token-one", a, .limited(100));
    defer a.free(new_token);
    try std.testing.expect(@import("agent/program_resume.zig").validToken(new_token));
    try std.testing.expect(!std.mem.eql(u8, token_one, new_token));
    try expectRecordCount(tmp.dir, state_path, pane, 0);

    try sendReport(second, pane, "valid", "self", now, .accept);
    try std.testing.expectEqual(@as(c_int, 0), c.kill(@intCast(welcomed.value.owner_pid), c.SIGKILL));
    try waitEnded(second);
    const third = try transport.Connection.create(a, io.get(), options);
    defer third.destroy();
    const welcome_recovery = try waitMessage(third, .welcome);
    defer welcome_recovery.deinit();
    const recovered = try sessionReply(third, .{ .id = 0, .op = .recover, .session = session.id });
    defer recovered.deinit();
    try std.testing.expect(recovered.value.ok);
    try std.testing.expectEqual(@as(?i32, p.restarted_exit), recovered.value.session.?.panes[0].exit);
    try std.testing.expectEqual(p.ResumeOutcome.placeholder, recovered.value.session.?.panes[0].resume_outcome.?);
    try expectRecordCount(tmp.dir, state_path, pane, 1);
}

const ResumeData = @import("agent/resume_records.zig").Data;
const ResumeStateInspect = struct {
    panes: []const struct { id: u32, resume_records: ?[]const ResumeData = null },
};

fn parseResumeState(bytes: []const u8) !std.json.Parsed(ResumeStateInspect) {
    return std.json.parseFromSlice(ResumeStateInspect, a, bytes, .{ .ignore_unknown_fields = true });
}

fn stateRecords(state: ResumeStateInspect, id: u32) []const ResumeData {
    for (state.panes) |pane| if (pane.id == id) return pane.resume_records orelse &.{};
    unreachable;
}

fn expectRecordCount(dir: std.Io.Dir, path: []const u8, pane: u32, count: usize) !void {
    const bytes = try dir.readFileAlloc(io.get(), path, a, .limited(1024 * 1024));
    defer a.free(bytes);
    const parsed = try parseResumeState(bytes);
    defer parsed.deinit();
    try std.testing.expectEqual(count, stateRecords(parsed.value, pane).len);
}

fn sendReport(connection: *transport.Connection, pane: u32, mode: []const u8, pid: []const u8, time: i64, expected: ?p.ResumeRecordAction) !void {
    var buf: [128]u8 = undefined;
    try connection.send(.input, pane, try std.fmt.bufPrint(&buf, "{s} {s} {d}\n", .{ mode, pid, time }));
    var output: std.ArrayList(u8) = .empty;
    defer output.deinit(a);
    var action: ?p.ResumeRecordAction = null;
    const deadline = io.nanoTimestamp() + 5 * std.time.ns_per_s;
    while (std.mem.indexOf(u8, output.items, "RESUME_DONE") == null) {
        const message = connection.pollUntil(deadline) orelse return error.Timeout;
        defer message.deinit();
        switch (message.kind) {
            .output => try output.appendSlice(a, message.payload),
            .event => {
                const parsed = try p.parse(p.Event, a, message.payload);
                defer parsed.deinit();
                if (parsed.value.event == .resume_record) {
                    const record = parsed.value.resume_record orelse return error.MissingResumeEvent;
                    if (record.action == .sync) continue;
                    try std.testing.expectEqual(@as(?u32, pane), parsed.value.pane);
                    try std.testing.expect(action == null);
                    action = record.action;
                    try std.testing.expectEqual(action == .reject, record.reason != null);
                    try std.testing.expect(std.mem.indexOf(u8, message.payload, "\"argv\"") == null);
                    if (action == .accept) {
                        const meta = record.metadata orelse return error.MissingResumeMetadata;
                        try std.testing.expect(meta.program.len != 0);
                        try std.testing.expectEqual(time, meta.time);
                    }
                    if (action == .clear) try std.testing.expect(record.metadata == null);
                }
            },
            else => {},
        }
        try connection.consumed(message);
    }
    try std.testing.expectEqual(expected, action);
}

test "approved recovery runs literal argv once after Bash startup" {
    const c = @import("posix_c");
    std.Io.Dir.accessAbsolute(io.get(), "/bin/bash", .{}) catch return error.SkipZigTest;
    const path = std.testing.environ.getAlloc(a, "HOLLOW_TEST_AGENT") catch return error.SkipZigTest;
    defer a.free(path);
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const dir = try tmp.dir.realPathFileAlloc(io.get(), ".", a);
    defer a.free(dir);
    try tmp.dir.writeFile(io.get(), .{ .sub_path = ".bashrc", .data =
        \\[[ ! ${HOLLOW_RESUME_FILE+x} ]] && export STARTUP_RAN=yes
        \\PS1='HOLLOW_RECOVERED> '
        \\
    });
    try tmp.dir.writeFile(io.get(), .{ .sub_path = "resume-test.sh", .data =
        \\printf 'literal=<%s> startup=<%s> env=<%s>\n' "$1" "$STARTUP_RAN" "${HOLLOW_RESUME_FILE-unset}" >> ran
        \\printf 'RESUME_COMMAND_RAN\n'
        \\
    });
    const runtime_env = try std.fmt.allocPrint(a, "HOLLOW_SESSION_DIR={s}/socket", .{dir});
    defer a.free(runtime_env);
    const state_env = try std.fmt.allocPrint(a, "XDG_STATE_HOME={s}", .{dir});
    defer a.free(state_env);
    const options: transport.Options = .{
        .connector = .{ .argv = &.{ "/usr/bin/env", runtime_env, state_env } },
        .agent = .{ .path = path },
        .ghostty_identity = "test",
    };
    defer {
        if (transport.Connection.create(a, io.get(), options)) |cleanup| {
            defer cleanup.destroy();
            if (sessionReply(cleanup, .{ .id = 0, .op = .kill_server })) |reply| reply.deinit() else |_| {}
            waitEnded(cleanup) catch {};
        } else |_| {}
    }
    const first = try transport.Connection.create(a, io.get(), options);
    defer first.destroy();
    const welcome_first = try waitMessage(first, .welcome);
    defer welcome_first.deinit();
    const owner_first = try p.parse(p.Welcome, a, welcome_first.payload);
    defer owner_first.deinit();
    const created = try sessionReply(first, .{ .id = 0, .op = .create, .spawn = .{
        .argv = &.{"/bin/bash"},
        .cwd = dir,
        .env = &.{.{ .key = "HOME", .value = dir }},
        .resume_allow_root = true,
    } });
    defer created.deinit();
    try std.testing.expect(created.value.ok);
    const session = created.value.session.?;
    const pane = session.panes[0].id;
    try waitShellOutput(first, "HOLLOW_RECOVERED>");
    try first.send(.input, pane, "fields=\"pid=$$:time=$(date +%s):argv=L2Jpbi9iYXNo,cmVzdW1lLXRlc3Quc2g=,JChlY2hvIGV4cGFuZGVkKTsgdHdvIHdvcmRz\"; " ++
        "mac=$(printf '%s:%s' \"$fields\" \"$OSC7577_TOKEN\" | sha256sum); " ++
        "printf '\\033]7577;%s:mac=%s\\007REPORT_%s\\n' \"$fields\" \"${mac%% *}\" SAVED\n");
    try waitShellOutput(first, "REPORT_SAVED");
    try std.testing.expectEqual(@as(c_int, 0), c.kill(@intCast(owner_first.value.owner_pid), c.SIGKILL));
    try waitEnded(first);

    const second = try transport.Connection.create(a, io.get(), options);
    defer second.destroy();
    const welcome_second = try waitMessage(second, .welcome);
    defer welcome_second.deinit();
    const owner_second = try p.parse(p.Welcome, a, welcome_second.payload);
    defer owner_second.deinit();
    const listed = try sessionReply(second, .{ .id = 0, .op = .list });
    defer listed.deinit();
    try std.testing.expect(listed.value.resume_candidates == null);
    const proposed = try sessionReply(second, .{ .id = 0, .op = .resume_candidates, .session = session.id });
    defer proposed.deinit();
    const candidates = proposed.value.resume_candidates orelse return error.NoResumeCandidates;
    try std.testing.expectEqual(@as(usize, 1), candidates.len);
    const candidate = candidates[0];
    try std.testing.expectEqual(pane, candidate.pane);
    const refused = try sessionReply(second, .{ .id = 0, .op = .recover, .session = session.id, .resume_approvals = &.{
        .{ .pane = pane, .record = candidate.record, .argv = &.{ "/bin/bash", "different-file" } },
    } });
    defer refused.deinit();
    try std.testing.expectEqualStrings("InvalidResumeApproval", refused.value.@"error".?);
    const recovered = try sessionReply(second, .{ .id = 0, .op = .recover, .session = session.id, .resume_approvals = &.{
        .{ .pane = pane, .record = candidate.record, .argv = candidate.argv },
    } });
    defer recovered.deinit();
    try std.testing.expect(recovered.value.ok);
    try std.testing.expectEqual(p.ResumeOutcome.launch_queued, recovered.value.session.?.panes[0].resume_outcome.?);
    try waitShellOutput(second, "RESUME_COMMAND_RAN");
    const ran = try tmp.dir.readFileAlloc(io.get(), "ran", a, .limited(1024));
    defer a.free(ran);
    try std.testing.expectEqualStrings("literal=<$(echo expanded); two words> startup=<yes> env=<unset>\n", ran);

    try std.testing.expectEqual(@as(c_int, 0), c.kill(@intCast(owner_second.value.owner_pid), c.SIGKILL));
    try waitEnded(second);
    const third = try transport.Connection.create(a, io.get(), options);
    defer third.destroy();
    const welcome_third = try waitMessage(third, .welcome);
    defer welcome_third.deinit();
    const after = try sessionReply(third, .{ .id = 0, .op = .resume_candidates, .session = session.id });
    defer after.deinit();
    try std.testing.expectEqual(@as(usize, 0), after.value.resume_candidates.?.len);
}

fn recoverOwner(signal: c_int) !void {
    const c = @import("posix_c");
    const path = std.testing.environ.getAlloc(a, "HOLLOW_TEST_AGENT") catch return error.SkipZigTest;
    defer a.free(path);
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const dir = try tmp.dir.realPathFileAlloc(io.get(), ".", a);
    defer a.free(dir);
    const runtime_env = try std.fmt.allocPrint(a, "HOLLOW_SESSION_DIR={s}/socket", .{dir});
    defer a.free(runtime_env);
    const state_env = try std.fmt.allocPrint(a, "XDG_STATE_HOME={s}", .{dir});
    defer a.free(state_env);
    const options: transport.Options = .{
        .connector = .{ .argv = &.{ "/usr/bin/env", runtime_env, state_env } },
        .agent = .{ .path = path },
        .ghostty_identity = "test",
    };
    defer {
        if (transport.Connection.create(a, io.get(), options)) |cleanup| {
            defer cleanup.destroy();
            if (sessionReply(cleanup, .{ .id = 0, .op = .kill_server })) |reply| reply.deinit() else |_| {}
            waitEnded(cleanup) catch {};
        } else |_| {}
    }
    const first = try transport.Connection.create(a, io.get(), options);
    defer first.destroy();
    const first_welcome = try waitMessage(first, .welcome);
    defer first_welcome.deinit();
    const old = try p.parse(p.Welcome, a, first_welcome.payload);
    defer old.deinit();
    const spawn: p.Spawn = .{
        .argv = &.{ "/bin/sh", "-c", "printf 'recovery-shell\\n'; read -r ignored" },
        .cwd = dir,
        .shell_integration = false,
        .close_on_exit = true,
    };
    const created = try sessionReply(first, .{ .id = 0, .op = .create, .spawn = spawn });
    defer created.deinit();
    const session = created.value.session.?;
    try waitShellOutput(first, "recovery-shell");
    const added = try sessionReply(first, .{ .id = 0, .op = .spawn, .spawn = .{
        .argv = &.{ "/bin/sh", "-i" },
        .cwd = dir,
        .shell_integration = false,
    } });
    defer added.deinit();
    const saved = try sessionReply(first, .{ .id = 0, .op = .layout, .revision = added.value.revision.?, .layout = "saved-layout" });
    defer saved.deinit();
    try std.testing.expect(saved.value.ok);
    try std.testing.expectEqual(@as(c_int, 0), c.kill(@intCast(old.value.owner_pid), signal));
    try waitEnded(first);

    const corrupt_rel = "hollow/sessions/00000000000000000000000000000001.json";
    try tmp.dir.writeFile(io.get(), .{ .sub_path = corrupt_rel, .data = "{\"unexpected\":true}" });
    const corrupt_path = try std.fmt.allocPrintSentinel(a, "{s}/{s}", .{ dir, corrupt_rel }, 0);
    defer a.free(corrupt_path);
    try std.testing.expectEqual(@as(c_int, 0), c.chmod(corrupt_path.ptr, 0o600));
    const second = try transport.Connection.create(a, io.get(), options);
    defer second.destroy();
    const second_welcome = try waitMessage(second, .welcome);
    defer second_welcome.deinit();
    const restarted = try p.parse(p.Welcome, a, second_welcome.payload);
    defer restarted.deinit();
    try std.testing.expect(old.value.host.len != 0);
    try std.testing.expectEqualStrings(old.value.host, restarted.value.host);
    const listed = try sessionReply(second, .{ .id = 0, .op = .list });
    defer listed.deinit();
    try std.testing.expectEqual(@as(usize, 1), listed.value.sessions.?.len);
    try std.testing.expectEqualStrings("recoverable", listed.value.sessions.?[0].state.?);
    try std.testing.expectError(error.FileNotFound, tmp.dir.access(io.get(), corrupt_rel, .{}));
    const recovered = try sessionReply(second, .{ .id = 0, .op = .recover, .session = session.id });
    defer recovered.deinit();
    const restored = recovered.value.session.?;
    try std.testing.expectEqualStrings(session.id, restored.id);
    try std.testing.expectEqualStrings("saved-layout", restored.layout);
    try std.testing.expectEqual(@as(usize, 2), restored.panes.len);
    for (restored.panes) |pane| {
        try std.testing.expectEqualStrings(dir, pane.cwd);
    }
    const command_pane, const shell_pane = .{ restored.panes[0], restored.panes[1] };
    try std.testing.expectEqual(session.panes[0].id, command_pane.id);
    try std.testing.expectEqual(@as(?i32, p.restarted_exit), command_pane.exit);
    try std.testing.expectEqual(p.ResumeOutcome.placeholder, command_pane.resume_outcome.?);
    try std.testing.expect(!command_pane.close_on_exit);
    try std.testing.expectEqual(added.value.pane.?, shell_pane.id);
    try std.testing.expectEqual(@as(?i32, null), shell_pane.exit);
    try std.testing.expectEqual(p.ResumeOutcome.shell_queued, shell_pane.resume_outcome.?);
    try std.testing.expect(shell_pane.close_on_exit);
    // Terminal echo cannot satisfy the check: the shell must join the words.
    try second.send(.input, shell_pane.id, "printf '%s%s\\n' SHELL_ RECOVERED\n");
    try waitShellOutput(second, "SHELL_RECOVERED");
    const duplicate = try sessionReply(second, .{ .id = 0, .op = .recover, .session = session.id });
    defer duplicate.deinit();
    try std.testing.expectEqualStrings("SessionNotFound", duplicate.value.@"error".?);
    const resumed = try sessionReply(second, .{ .id = 0, .op = .respawn, .pane = restored.panes[0].id });
    defer resumed.deinit();
    try std.testing.expect(resumed.value.ok and resumed.value.close_on_exit.?);
    try waitShellOutput(second, "recovery-shell");
    const killed = try sessionReply(second, .{ .id = 0, .op = .kill, .session = session.id });
    defer killed.deinit();
    try std.testing.expect(killed.value.ok);
    const recovered_rel = try std.fmt.allocPrint(a, "hollow/sessions/{s}.json", .{session.id});
    defer a.free(recovered_rel);
    try std.testing.expectError(error.FileNotFound, tmp.dir.access(io.get(), recovered_rel, .{}));
}

fn replaceOldOwner(active: bool) !void {
    const path = std.testing.environ.getAlloc(a, "HOLLOW_TEST_AGENT") catch return error.SkipZigTest;
    defer a.free(path);
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const dir = try tmp.dir.realPathFileAlloc(io.get(), ".", a);
    defer a.free(dir);
    const old_path = try oldAgent(path, dir);
    defer a.free(old_path);
    const runtime_env = try std.fmt.allocPrint(a, "HOLLOW_SESSION_DIR={s}/socket", .{dir});
    defer a.free(runtime_env);
    const state_env = try std.fmt.allocPrint(a, "XDG_STATE_HOME={s}", .{dir});
    defer a.free(state_env);
    const options: transport.Options = .{
        .connector = .{ .argv = &.{ "/usr/bin/env", runtime_env, state_env } },
        .agent = .{ .path = path },
        .ghostty_identity = "test",
        // Empty owners retire in every mode; live ones only wait without handoff.
        .upgrade = "retire_empty",
    };
    var old_options = options;
    old_options.agent.path = old_path;
    defer {
        if (transport.Connection.create(a, io.get(), options)) |cleanup| {
            defer cleanup.destroy();
            _ = cleanup.request(.{ .id = 0, .op = .kill_server }) catch 0;
            if (waitMessage(cleanup, .reply)) |message| message.deinit() else |_| {}
            waitEnded(cleanup) catch {};
        } else |_| {}
    }
    const first = try transport.Connection.create(a, io.get(), old_options);
    defer first.destroy();
    const first_welcome = try waitMessage(first, .welcome);
    defer first_welcome.deinit();
    const old = try p.parse(p.Welcome, a, first_welcome.payload);
    defer old.deinit();
    var pane: u32 = 0;
    if (active) {
        _ = try first.request(.{ .id = 0, .op = .create, .spawn = .{ .argv = &.{ "/bin/sh", "-c", "printf 'session-alive\\n'; sleep 30" }, .shell_integration = false } });
        const created = try waitMessage(first, .reply);
        defer created.deinit();
        const reply = try p.parse(p.Reply, a, created.payload);
        defer reply.deinit();
        pane = reply.value.session.?.panes[0].id;
        try waitShellOutput(first, "session-alive");
    }
    const second = try transport.Connection.create(a, io.get(), options);
    defer second.destroy();
    const second_welcome = try waitMessage(second, .welcome);
    defer second_welcome.deinit();
    const observed = try p.parse(p.Welcome, a, second_welcome.payload);
    defer observed.deinit();
    var current = second;
    var replacement: ?*transport.Connection = null;
    defer if (replacement) |connection| connection.destroy();
    if (active) {
        try std.testing.expectEqual(old.value.owner_pid, observed.value.owner_pid);
        _ = try second.request(.{ .id = 0, .op = .list });
        const listed = try waitMessage(second, .reply);
        defer listed.deinit();
        const list = try p.parse(p.Reply, a, listed.payload);
        defer list.deinit();
        try std.testing.expectEqual(@as(usize, 1), list.value.sessions.?.len);
        try std.testing.expectEqual(@as(?i32, null), list.value.sessions.?[0].panes[0].exit);
        _ = try first.request(.{ .id = 0, .op = .close, .pane = pane });
        const closed = try waitMessage(first, .reply);
        closed.deinit();
        try waitEnded(first);
        try waitEnded(second);
        replacement = try transport.Connection.create(a, io.get(), options);
        current = replacement.?;
    } else {
        try std.testing.expect(old.value.owner_pid != observed.value.owner_pid);
        try std.testing.expect(!std.mem.eql(u8, old.value.owner_build, observed.value.owner_build));
        try waitEnded(first);
    }
    // The chosen runtime must admit the next session, not merely exit cleanly.
    _ = try current.request(.{ .id = 0, .op = .create, .spawn = .{ .argv = &.{ "/bin/sh", "-c", "sleep 30" }, .shell_integration = false } });
    const created = try waitMessage(current, .reply);
    defer created.deinit();
    const result = try p.parse(p.Reply, a, created.payload);
    defer result.deinit();
    try std.testing.expect(result.value.ok);
}

/// A copy of the test agent with a different build fingerprint.
fn oldAgent(path: []const u8, dir: []const u8) ![]u8 {
    const old_path = try std.fs.path.join(a, &.{ dir, "old-agent" });
    errdefer a.free(old_path);
    try std.Io.Dir.copyFile(.cwd(), path, .cwd(), old_path, io.get(), .{});
    const file = try std.Io.Dir.cwd().openFile(io.get(), old_path, .{ .mode = .read_write });
    defer file.close(io.get());
    try file.setPermissions(io.get(), .fromMode(0o700));
    var writer = file.writer(io.get(), &.{});
    try writer.seekTo((try file.stat(io.get())).size);
    // ELF permits trailing bytes: simulate a different installed build
    // without a second compilation or any production owner endpoint.
    try writer.interface.writeAll("old-owner-fixture");
    try writer.interface.flush();
    return old_path;
}

test "updated connector hands a live old owner off in place and keeps its pane" {
    const path = std.testing.environ.getAlloc(a, "HOLLOW_TEST_AGENT") catch return error.SkipZigTest;
    defer a.free(path);
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const dir = try tmp.dir.realPathFileAlloc(io.get(), ".", a);
    defer a.free(dir);
    const old_path = try oldAgent(path, dir);
    defer a.free(old_path);
    const runtime_env = try std.fmt.allocPrint(a, "HOLLOW_SESSION_DIR={s}/socket", .{dir});
    defer a.free(runtime_env);
    const state_env = try std.fmt.allocPrint(a, "XDG_STATE_HOME={s}", .{dir});
    defer a.free(state_env);
    const options: transport.Options = .{
        .connector = .{ .argv = &.{ "/usr/bin/env", runtime_env, state_env } },
        .agent = .{ .path = path },
        .ghostty_identity = "test",
    };
    var old_options = options;
    old_options.agent.path = old_path;
    defer {
        if (transport.Connection.create(a, io.get(), options)) |cleanup| {
            defer cleanup.destroy();
            _ = cleanup.request(.{ .id = 0, .op = .kill_server }) catch 0;
            if (waitMessage(cleanup, .reply)) |message| message.deinit() else |_| {}
            waitEnded(cleanup) catch {};
        } else |_| {}
    }
    const first = try transport.Connection.create(a, io.get(), old_options);
    defer first.destroy();
    const first_welcome = try waitMessage(first, .welcome);
    defer first_welcome.deinit();
    const old = try p.parse(p.Welcome, a, first_welcome.payload);
    defer old.deinit();
    _ = try first.request(.{ .id = 0, .op = .create, .spawn = .{
        .argv = &.{ "/bin/sh", "-c", "printf 'before-handoff\\n'; read x; printf 'after-%s\\n' \"$x\"; sleep 30" },
        .shell_integration = false,
    } });
    const created = try waitMessage(first, .reply);
    defer created.deinit();
    const reply = try p.parse(p.Reply, a, created.payload);
    defer reply.deinit();
    const sid = reply.value.session.?.id;
    const pane = reply.value.session.?.panes[0].id;
    try waitShellOutput(first, "before-handoff");

    const second = try transport.Connection.create(a, io.get(), options);
    defer second.destroy();
    const second_welcome = try waitMessage(second, .welcome);
    defer second_welcome.deinit();
    const observed = try p.parse(p.Welcome, a, second_welcome.payload);
    defer observed.deinit();
    // Same process and pane, new image.
    try std.testing.expectEqual(old.value.owner_pid, observed.value.owner_pid);
    try std.testing.expect(!std.mem.eql(u8, old.value.owner_build, observed.value.owner_build));
    try std.testing.expect(p.hasFeature(observed.value.features, "exec-handoff"));
    const notice = observed.value.handoff.?;
    try std.testing.expect(notice.ok);
    try std.testing.expectEqualStrings(old.value.owner_build, notice.from);
    try std.testing.expectEqualStrings(observed.value.owner_build, notice.to);
    const reported = second.takeHandoff().?;
    try std.testing.expectEqualStrings(old.value.owner_build[0..12], &reported.from);
    try std.testing.expect(second.takeHandoff() == null);
    try waitEnded(first);
    _ = try second.request(.{ .id = 0, .op = .attach, .session = sid });
    const attached = try waitMessage(second, .reply);
    defer attached.deinit();
    const attach_reply = try p.parse(p.Reply, a, attached.payload);
    defer attach_reply.deinit();
    try std.testing.expectEqual(pane, attach_reply.value.session.?.panes[0].id);
    var output: std.ArrayList(u8) = .empty;
    defer output.deinit(a);
    const deadline = io.nanoTimestamp() + 5 * std.time.ns_per_s;
    while (true) {
        if (io.nanoTimestamp() >= deadline) return error.Timeout;
        const message = second.poll() orelse {
            try std.Io.sleep(io.get(), .fromMilliseconds(5), .awake);
            continue;
        };
        defer message.deinit();
        if (message.kind == .snapshot) try output.appendSlice(a, message.payload);
        if (message.kind == .snapshot_end) break;
    }
    try std.testing.expect(std.mem.indexOf(u8, output.items, "before-handoff") != null);
    try second.send(.input, pane, "works\n");
    try waitShellOutput(second, "after-works");
    const log = try tmp.dir.readFileAlloc(io.get(), "socket/owner.log", a, .limited(64 * 1024));
    defer a.free(log);
    const expected = try std.fmt.allocPrint(a, "session handoff from build {s} complete: adopted 1 sessions, 1 panes", .{old.value.owner_build[0..12]});
    defer a.free(expected);
    try std.testing.expect(std.mem.indexOf(u8, log, expected) != null);
}

test "zsh login session preserves startup files and reports foreground commands through real owner" {
    try loginShellSession("/bin/zsh");
}

test "bash login session preserves startup files and reports foreground commands through real owner" {
    try loginShellSession("/bin/bash");
}

fn loginShellSession(shell: []const u8) !void {
    std.Io.Dir.accessAbsolute(io.get(), shell, .{}) catch return error.SkipZigTest;
    const path = std.testing.environ.getAlloc(a, "HOLLOW_TEST_AGENT") catch return error.SkipZigTest;
    defer a.free(path);
    var home = std.testing.tmpDir(.{});
    defer home.cleanup();
    const dir = try home.dir.realPathFileAlloc(io.get(), ".", a);
    defer a.free(dir);
    try home.dir.writeFile(io.get(), .{ .sub_path = ".zprofile", .data = "export HOLLOW_TEST_STARTUP=profile\n" });
    const rc = "HOLLOW_TEST_STARTUP+=:rc\nPS1='HOLLOW_READY> '\n" ++
        "nvim() { [[ $HOLLOW_TEST_STARTUP == profile:rc:login ]] || return 1; printf 'HOLLOW_NVIM_RUNNING\\n'; read -r reply; }\n";
    try home.dir.writeFile(io.get(), .{ .sub_path = ".zshrc", .data = rc });
    try home.dir.writeFile(io.get(), .{ .sub_path = ".zlogin", .data = "HOLLOW_TEST_STARTUP+=:login\n" });
    try home.dir.writeFile(io.get(), .{ .sub_path = ".zlogout", .data = "print -r -- logout > \"$HOME/logout\"\n" });
    try home.dir.writeFile(io.get(), .{ .sub_path = ".bashrc", .data = rc });
    try home.dir.writeFile(io.get(), .{
        .sub_path = ".bash_profile",
        .data = "HOLLOW_TEST_STARTUP=profile\nsource \"$HOME/.bashrc\"\nHOLLOW_TEST_STARTUP+=:login\n" ++
            "shopt -q login_shell && ! shopt -qo posix || HOLLOW_TEST_STARTUP=broken\n" ++
            "[[ $ENV == 'original value' && ! ${HOLLOW_BASH_ENV+x} && ! ${HOLLOW_BASH_ENV_SET+x} ]] || HOLLOW_TEST_STARTUP=broken\n",
    });
    try home.dir.writeFile(io.get(), .{ .sub_path = ".bash_logout", .data = "printf 'logout\\n' > \"$HOME/logout\"\n" });
    const runtime_env = try std.fmt.allocPrint(a, "HOLLOW_SESSION_DIR={s}/socket", .{dir});
    defer a.free(runtime_env);
    const state_env = try std.fmt.allocPrint(a, "XDG_STATE_HOME={s}", .{dir});
    defer a.free(state_env);
    const options: transport.Options = .{
        .connector = .{ .argv = &.{ "/usr/bin/env", runtime_env, state_env } },
        .agent = .{ .path = path },
        .ghostty_identity = "test",
    };
    const connection = try transport.Connection.create(a, io.get(), options);
    defer connection.destroy();
    defer {
        _ = connection.request(.{ .id = 0, .op = .kill_server }) catch 0;
        if (waitMessage(connection, .reply)) |message| message.deinit() else |_| {}
        waitEnded(connection) catch {};
    }
    _ = try connection.request(.{ .id = 0, .op = .create, .spawn = .{
        .argv = &.{ shell, "-l" },
        .cwd = dir,
        .env = &.{ .{ .key = "HOME", .value = dir }, .{ .key = "ZDOTDIR", .value = dir }, .{ .key = "ENV", .value = "original value" } },
    } });
    const created = try waitMessage(connection, .reply);
    defer created.deinit();
    const reply = try p.parse(p.Reply, a, created.payload);
    defer reply.deinit();
    try std.testing.expect(reply.value.ok);
    const pane = reply.value.session.?.panes[0].id;
    try waitShellOutput(connection, "HOLLOW_READY>");
    try connection.send(.input, pane, "nvim\n");
    try waitShellOutput(connection, "HOLLOW_NVIM_RUNNING");
    _ = try connection.request(.{ .id = 0, .op = .list });
    const listed = try waitMessage(connection, .reply);
    defer listed.deinit();
    const list = try p.parse(p.Reply, a, listed.payload);
    defer list.deinit();
    try std.testing.expectEqualStrings("nvim", list.value.sessions.?[0].panes[0].foreground_process);
    try connection.send(.input, pane, "\n");
    try waitShellOutput(connection, "HOLLOW_READY>");
    try connection.send(.input, pane, "exit\n");
    const exited = try waitMessage(connection, .exit);
    exited.deinit();
    const logout = try home.dir.readFileAlloc(io.get(), "logout", a, .limited(100));
    defer a.free(logout);
    try std.testing.expectEqualStrings("logout\n", logout);
}

fn waitShellOutput(connection: *transport.Connection, needle: []const u8) !void {
    var output: std.ArrayList(u8) = .empty;
    defer output.deinit(a);
    const deadline = io.nanoTimestamp() + 5 * std.time.ns_per_s;
    while (std.mem.indexOf(u8, output.items, needle) == null) {
        if (io.nanoTimestamp() >= deadline) return error.Timeout;
        const message = try waitMessage(connection, .output);
        defer message.deinit();
        try output.appendSlice(a, message.payload);
        try connection.consumed(message);
    }
}

test "session transport detaches without killing pane and reattaches through the real owner" {
    const path = std.testing.environ.getAlloc(a, "HOLLOW_TEST_AGENT") catch return error.SkipZigTest;
    defer a.free(path);
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const dir = try tmp.dir.realPathFileAlloc(io.get(), ".", a);
    defer a.free(dir);
    const private_dir = try std.fmt.allocPrint(a, "{s}/socket", .{dir});
    defer a.free(private_dir);
    const runtime_env = try std.fmt.allocPrint(a, "HOLLOW_SESSION_DIR={s}", .{private_dir});
    defer a.free(runtime_env);
    const state_env = try std.fmt.allocPrint(a, "XDG_STATE_HOME={s}", .{dir});
    defer a.free(state_env);
    const options: transport.Options = .{
        .connector = .{ .argv = &.{ "/usr/bin/env", runtime_env, state_env } },
        .agent = .{ .path = path },
        .ghostty_identity = "test", // VT fallback, readable without linking GUI.
    };
    // Registered before connection cleanup, so the bridge is gone before the
    // owner is killed. Also runs when assertions fail before the second attach.
    defer {
        if (transport.Connection.create(a, io.get(), options)) |cleanup| {
            defer cleanup.destroy();
            _ = cleanup.request(.{ .id = 0, .op = .kill_server }) catch 0;
            if (waitMessage(cleanup, .reply)) |message| message.deinit() else |_| {}
            waitEnded(cleanup) catch {};
        } else |_| {}
    }
    const first = try transport.Connection.create(a, io.get(), options);
    var first_live = true;
    defer if (first_live) first.destroy();
    const create_id = try first.request(.{ .id = 0, .op = .create, .spawn = .{
        .argv = &.{ "/bin/sh", "-c", "printf 'before-detach\\n'; read x; printf 'after-%s\\n' \"$x\"; sleep 30" },
        .shell_integration = false,
    } });
    const created = try waitMessage(first, .reply);
    defer created.deinit();
    try std.testing.expectEqual(create_id, created.request_id.?);
    const reply = try p.parse(p.Reply, a, created.payload);
    defer reply.deinit();
    try std.testing.expect(reply.value.ok);
    const sid = reply.value.session.?.id;
    const pane = reply.value.session.?.panes[0].id;
    var output: std.ArrayList(u8) = .empty;
    defer output.deinit(a);
    while (std.mem.indexOf(u8, output.items, "before-detach") == null) {
        const message = try waitMessage(first, .output);
        defer message.deinit();
        try output.appendSlice(a, message.payload);
        try first.consumed(message);
    }
    first.destroy();
    first_live = false;
    const second = try transport.Connection.create(a, io.get(), options);
    defer second.destroy();
    _ = try second.request(.{ .id = 0, .op = .list });
    const listed = try waitMessage(second, .reply);
    defer listed.deinit();
    const list = try p.parse(p.Reply, a, listed.payload);
    defer list.deinit();
    try std.testing.expectEqualStrings(sid, list.value.sessions.?[0].id);
    try std.testing.expect(!list.value.sessions.?[0].attached);
    _ = try second.request(.{ .id = 0, .op = .attach, .session = sid });
    const attached = try waitMessage(second, .reply);
    attached.deinit();
    output.clearRetainingCapacity();
    const snapshot_deadline = io.nanoTimestamp() + 5 * std.time.ns_per_s;
    while (true) {
        if (io.nanoTimestamp() >= snapshot_deadline) return error.Timeout;
        const message = second.poll() orelse {
            try std.Io.sleep(io.get(), .fromMilliseconds(5), .awake);
            continue;
        };
        defer message.deinit();
        if (message.kind == .snapshot) try output.appendSlice(a, message.payload);
        if (message.kind == .snapshot_end) break;
    }
    try std.testing.expect(std.mem.indexOf(u8, output.items, "before-detach") != null);
    try second.send(.input, pane, "works\n");
    output.clearRetainingCapacity();
    while (std.mem.indexOf(u8, output.items, "after-works") == null) {
        const message = try waitMessage(second, .output);
        defer message.deinit();
        try output.appendSlice(a, message.payload);
        try second.consumed(message);
    }
    // New panes share the session, but close affects only its target.
    _ = try second.request(.{ .id = 0, .op = .spawn, .spawn = .{
        .argv = &.{ "/bin/sh", "-c", "head -c 200000 /dev/zero | tr '\\000' y; printf 'flow-end'; sleep 30" },
        .shell_integration = false,
    } });
    const spawned = try waitMessage(second, .reply);
    defer spawned.deinit();
    const spawn_reply = try p.parse(p.Reply, a, spawned.payload);
    defer spawn_reply.deinit();
    const sibling = spawn_reply.value.pane.?;
    output.clearRetainingCapacity();
    while (std.mem.indexOf(u8, output.items, "flow-end") == null) {
        const message = try waitMessage(second, .output);
        defer message.deinit();
        if (message.pane == sibling) try output.appendSlice(a, message.payload);
        try second.consumed(message);
    }
    try std.testing.expect(output.items.len > p.window);
    _ = try second.request(.{ .id = 0, .op = .close, .pane = pane });
    const closed = try waitMessage(second, .reply);
    closed.deinit();
    _ = try second.request(.{ .id = 0, .op = .list });
    const remaining = try waitMessage(second, .reply);
    defer remaining.deinit();
    const remaining_reply = try p.parse(p.Reply, a, remaining.payload);
    defer remaining_reply.deinit();
    try std.testing.expectEqual(@as(usize, 1), remaining_reply.value.sessions.?[0].panes.len);
    try std.testing.expectEqual(sibling, remaining_reply.value.sessions.?[0].panes[0].id);
    // Take-over is an event, not connector loss or a remote kill.
    const third = try transport.Connection.create(a, io.get(), options);
    defer third.destroy();
    _ = try third.request(.{ .id = 0, .op = .attach, .session = sid });
    const third_attached = try waitMessage(third, .reply);
    third_attached.deinit();
    const taken = try waitMessage(second, .event);
    defer taken.deinit();
    const event = try p.parse(p.Event, a, taken.payload);
    defer event.deinit();
    try std.testing.expectEqual(p.EventKind.taken, event.value.event);
    try std.testing.expectError(error.NotAttached, second.send(.input, sibling, "ignored"));
}
