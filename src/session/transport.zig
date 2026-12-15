//! One asynchronous connector per attached workspace. Filesystem/RPC and
//! nonpersistent PTYs remain separate. Destroying this connection closes only
//! the bridge: the host owner and its panes remain alive.
const std = @import("std");
const builtin = @import("builtin");
const deploy = @import("../host/deploy.zig");
const protocol = @import("client.zig");
const Wake = @import("../pty/wake.zig").Wake;
pub const p = protocol.p;
pub const Message = protocol.Message;
pub const RequestState = protocol.RequestState;
const write_timeout_ns = 3 * std.time.ns_per_s;
const trace = @import("../agent/session_trace.zig");
const diagnostics = @import("../agent/diagnostics.zig");

pub const Options = struct {
    connector: deploy.Connector = .{},
    agent: deploy.Agent = .{},
    ghostty_identity: []const u8,
    wake: Wake = .{},
    path_style: p.pty.PathStyle = .posix,
    /// Internal isolated fixture endpoint. Never read from user Lua config.
    /// Only valid for native Windows local owners; guests keep their namespace.
    namespace: ?[]const u8 = null,
    wsl: ?p.WslHold = null,
    /// Isolated WSL fixtures only, never read from user Lua configuration.
    wsl_owner: ?[]const u8 = null,
    wsl_namespace: ?[]const u8 = null,
    /// `session connect --upgrade <mode>` for POSIX owners; null keeps the
    /// connector default (`handoff`). Native Windows owners ignore it.
    upgrade: ?[]const u8 = null,
    trace_role: []const u8 = "gui",
};

pub const Status = struct {
    phase: enum { connecting, ready, closing, ended },
    format: ?p.SnapshotFormat,
    failure: ?anyerror,
    queued_frames: usize,
    queued_bytes: usize,
    watchdog_turns: u64,
};

pub const Connection = struct {
    allocator: std.mem.Allocator,
    io: std.Io,
    arena: std.heap.ArenaAllocator,
    options: Options,
    client: protocol.Client,
    mutex: std.Io.Mutex = .init,
    changed: std.Io.Condition = .init,
    watch: std.Io.Condition = .init,
    future: ?std.Io.Future(void) = null,
    control: deploy.Control = .{},
    child: ?std.process.Child = null, // owner task only, borrowed by its tasks
    closing: bool = false,
    finished: bool = false,
    read_blocked: bool = false,
    failure: ?anyerror = null,
    deploy_failure: deploy.Failure = .{},
    connect_deadline: i128 = 0,
    writing_since: ?i128 = null,
    watch_deadline: ?i128 = null,
    write_probe_until: ?i128 = null,
    watchdog_turns: u64 = 0,
    trace_identity: trace.Identity = .{},
    last_receive_ms: ?i64 = null,
    last_send_ms: ?i64 = null,

    /// Copies all configuration before starting any background work.
    pub fn create(a: std.mem.Allocator, io: std.Io, options: Options) !*Connection {
        if (options.agent.timeout_ms == 0) return error.InvalidArgument;
        if (options.wsl) |value| {
            try value.validate(options.wsl_namespace != null);
            if (!value.matchesConnector(options.connector.argv, options.connector.remote_shell)) return error.InvalidArgument;
        } else if (options.wsl_owner != null or options.wsl_namespace != null) return error.InvalidArgument;
        if (options.wsl_owner != null and options.wsl_namespace == null) return error.InvalidArgument;
        if (options.namespace != null and !(builtin.os.tag == .windows and options.connector.argv.len == 0)) return error.InvalidArgument;
        if (builtin.os.tag == .windows and options.connector.argv.len == 0) {
            if (builtin.cpu.arch != .x86_64) return error.NativeSessionOwnerUnsupported;
            if (options.connector.remote_shell) return error.InvalidSessionHost;
            try @import("native_windows.zig").validateNamespace(options.namespace);
        }
        const self = try a.create(Connection);
        errdefer a.destroy(self);
        self.* = .{
            .allocator = a,
            .io = io,
            .arena = .init(a),
            .options = options,
            .client = .{ .allocator = a, .identity = undefined },
        };
        errdefer self.arena.deinit();
        const arena = self.arena.allocator();
        self.trace_identity = trace.Identity.capture(.{ .instance = &diagnostics.processId(), .connection = &diagnostics.randomId(), .pid = diagnostics.pid(), .role = options.trace_role });
        self.options.trace_role = try arena.dupe(u8, options.trace_role);
        self.options.connector = try options.connector.dupe(arena);
        self.options.agent = try options.agent.dupe(arena);
        if (options.namespace) |namespace| self.options.namespace = try arena.dupe(u8, namespace);
        if (options.wsl) |value| self.options.wsl = try value.dupe(arena);
        if (options.wsl_owner) |value| self.options.wsl_owner = try arena.dupe(u8, value);
        if (options.wsl_namespace) |value| self.options.wsl_namespace = try arena.dupe(u8, value);
        self.client.identity = try arena.dupe(u8, options.ghostty_identity);
        self.options.ghostty_identity = self.client.identity;
        self.future = try io.concurrent(run, .{self});
        return self;
    }

    /// Nonblocking cancellation. No kill request is sent to the host owner.
    pub fn close(self: *Connection) void {
        self.mutex.lockUncancelable(self.io);
        defer self.mutex.unlock(self.io);
        self.closing = true;
        self.changed.broadcast(self.io);
        self.watch.signal(self.io);
        self.control.cancel(self.io);
    }

    /// Teardown only: joins all I/O before freeing shared state. Returned
    /// Messages own their payload and may outlive the connection.
    pub fn destroy(self: *Connection) void {
        self.close();
        if (self.future) |*future| future.cancel(self.io);
        self.client.deinit();
        self.arena.deinit();
        self.allocator.destroy(self);
    }

    pub fn status(self: *Connection) Status {
        self.mutex.lockUncancelable(self.io);
        defer self.mutex.unlock(self.io);
        return .{
            .phase = if (self.finished) .ended else if (self.closing) .closing else if (self.client.ready) .ready else .connecting,
            .format = self.client.format,
            .failure = self.failure,
            .queued_frames = self.client.incoming.count(),
            .queued_bytes = self.client.incoming.bytes,
            .watchdog_turns = self.watchdog_turns,
        };
    }

    /// Owner host ID, copied out; empty until ready or from older owners.
    pub fn host(self: *Connection, out: *[p.max_host_len]u8) []const u8 {
        self.mutex.lockUncancelable(self.io);
        defer self.mutex.unlock(self.io);
        const value = self.client.host();
        @memcpy(out[0..value.len], value);
        return out[0..value.len];
    }

    /// Owner handoff reported by the welcome; returned once.
    pub fn takeHandoff(self: *Connection) ?protocol.Client.Handoff {
        self.mutex.lockUncancelable(self.io);
        defer self.mutex.unlock(self.io);
        defer self.client.handoff = null;
        return self.client.handoff;
    }

    pub fn attachmentGeneration(self: *Connection) u64 {
        self.mutex.lockUncancelable(self.io);
        defer self.mutex.unlock(self.io);
        return self.client.generation;
    }

    pub fn request(self: *Connection, value: p.Request) !u64 {
        self.mutex.lockUncancelable(self.io);
        defer self.mutex.unlock(self.io);
        if (self.closing) return error.Disconnected;
        const id = try self.client.request(value);
        if (self.client.traceRequest(id)) std.log.info("session.request.queued connection={s} request={d} op={s} session={s} intent={s}", .{ self.trace_identity.wire().connection, id, @tagName(value.op), trace.token(value.session orelse ""), @tagName(value.attach_intent) });
        self.changed.broadcast(self.io);
        return id;
    }

    pub fn requestState(self: *Connection, id: u64) RequestState {
        self.mutex.lockUncancelable(self.io);
        defer self.mutex.unlock(self.io);
        return self.client.requestState(id);
    }

    pub fn deploymentFailure(self: *Connection) ?deploy.Failure {
        self.mutex.lockUncancelable(self.io);
        defer self.mutex.unlock(self.io);
        return if (self.failure != null and self.failure.? == error.DeployFailed) self.deploy_failure else null;
    }

    /// Returned frame is owned; call deinit after use. Reply dequeue releases
    /// its pending-request slot. Output requires consumed AFTER terminal parse.
    pub fn poll(self: *Connection) ?Message {
        self.mutex.lockUncancelable(self.io);
        defer self.mutex.unlock(self.io);
        const message = self.client.poll() orelse return null;
        if (self.read_blocked) self.changed.broadcast(self.io);
        return message;
    }

    /// Consume at most a welcome and the matching reply, leaving later frames
    /// queued. As with poll, the caller owns the returned reply.
    pub fn pollReply(self: *Connection, request_id: u64) error{InvalidReply}!?Message {
        for (0..2) |_| {
            const message = self.poll() orelse return null;
            if (message.kind == .reply and message.request_id == request_id) return message;
            defer message.deinit();
            if (message.kind != .welcome) return error.InvalidReply;
        }
        return null;
    }

    /// Teardown only: like `poll`, but waits until `deadline_ns` (awake clock)
    /// for a frame. Null at the deadline, at end of stream, or when no
    /// transport task exists that could deliver one.
    pub fn pollUntil(self: *Connection, deadline_ns: i128) ?Message {
        self.mutex.lockUncancelable(self.io);
        defer self.mutex.unlock(self.io);
        while (true) {
            if (self.client.poll()) |message| {
                if (self.read_blocked) self.changed.broadcast(self.io);
                return message;
            }
            if (self.finished or self.future == null or now(self.io) >= deadline_ns) return null;
            const timeout: std.Io.Timeout = .{ .deadline = .{ .clock = .awake, .raw = .fromNanoseconds(@intCast(deadline_ns)) } };
            self.changed.waitTimeout(self.io, &self.mutex, timeout) catch return null;
        }
    }

    /// Awake-clock timestamp matching `pollUntil` deadlines.
    pub fn clock(self: *Connection) i128 {
        return now(self.io);
    }

    pub fn send(self: *Connection, kind: p.Kind, pane: u32, bytes: []const u8) !void {
        self.mutex.lockUncancelable(self.io);
        defer self.mutex.unlock(self.io);
        if (self.closing) return error.Disconnected;
        try self.client.send(kind, pane, bytes);
        self.changed.broadcast(self.io);
    }

    /// Pane handles retain an attachment generation. Never let an old pane
    /// silently target a new session that happens to reuse its numeric ID.
    pub fn input(self: *Connection, generation: u64, pane: u32, bytes: []const u8) !void {
        self.mutex.lockUncancelable(self.io);
        defer self.mutex.unlock(self.io);
        if (self.closing or generation != self.client.generation) return error.Detached;
        try self.client.input(pane, bytes);
        self.changed.broadcast(self.io);
    }

    pub fn resize(self: *Connection, generation: u64, pane: u32, size: p.Resize) !void {
        self.mutex.lockUncancelable(self.io);
        defer self.mutex.unlock(self.io);
        if (self.closing or generation != self.client.generation) return error.Detached;
        if (self.client.cell_size_supported and size.cell_size != null) {
            try self.client.send(.resize, pane, &p.encodePixelResize(size.cols, size.rows, size.cell_size.?));
        } else {
            try self.client.send(.resize, pane, &p.encodeResize(size.cols, size.rows));
        }
        self.changed.broadcast(self.io);
    }

    pub fn closePane(self: *Connection, generation: u64, pane: u32) !u64 {
        self.mutex.lockUncancelable(self.io);
        defer self.mutex.unlock(self.io);
        if (self.closing or generation != self.client.generation) return error.Detached;
        const id = try self.client.request(.{ .id = 0, .op = .close, .pane = pane });
        self.changed.broadcast(self.io);
        return id;
    }

    /// error.Unsupported when the owner did not advertise respawn.
    pub fn respawnPane(self: *Connection, generation: u64, pane: u32) !u64 {
        self.mutex.lockUncancelable(self.io);
        defer self.mutex.unlock(self.io);
        if (self.closing or generation != self.client.generation) return error.Detached;
        const id = try self.client.request(.{ .id = 0, .op = .respawn, .pane = pane });
        self.changed.broadcast(self.io);
        return id;
    }

    pub fn supportsRespawn(self: *Connection) bool {
        self.mutex.lockUncancelable(self.io);
        defer self.mutex.unlock(self.io);
        return self.client.respawn_supported;
    }

    pub fn supportsTabTransfer(self: *Connection) bool {
        self.mutex.lockUncancelable(self.io);
        defer self.mutex.unlock(self.io);
        return self.client.tab_transfer_supported;
    }

    pub fn transferRequest(self: *Connection, generation: u64, value: p.Request) !u64 {
        self.mutex.lockUncancelable(self.io);
        defer self.mutex.unlock(self.io);
        if (self.closing or generation != self.client.generation) return error.Detached;
        const id = try self.client.request(value);
        self.changed.broadcast(self.io);
        return id;
    }

    pub fn forgetTransferredPane(self: *Connection, generation: u64, pane: u32) void {
        self.mutex.lockUncancelable(self.io);
        defer self.mutex.unlock(self.io);
        if (generation == self.client.generation) self.client.forgetPane(pane);
    }

    pub fn supportsCreateId(self: *Connection) bool {
        self.mutex.lockUncancelable(self.io);
        defer self.mutex.unlock(self.io);
        return self.client.create_id_supported;
    }

    pub fn spawnAttached(self: *Connection, generation: u64, spawn: p.Spawn) !u64 {
        self.mutex.lockUncancelable(self.io);
        defer self.mutex.unlock(self.io);
        if (self.closing or generation != self.client.generation) return error.Detached;
        const id = try self.client.request(.{ .id = 0, .op = .spawn, .spawn = spawn });
        self.changed.broadcast(self.io);
        return id;
    }

    pub fn killAttached(self: *Connection, generation: u64) !u64 {
        self.mutex.lockUncancelable(self.io);
        defer self.mutex.unlock(self.io);
        if (self.closing or generation != self.client.generation) return error.Detached;
        // No explicit session ID: owner must still consider this client
        // attached. A take-over racing this request cannot kill the new viewer.
        const id = try self.client.request(.{ .id = 0, .op = .kill });
        self.changed.broadcast(self.io);
        return id;
    }

    pub fn requestAttachedLayout(self: *Connection, generation: u64, revision: u64, bytes: []const u8) !u64 {
        self.mutex.lockUncancelable(self.io);
        defer self.mutex.unlock(self.io);
        if (self.closing or generation != self.client.generation) return error.Detached;
        const id = try self.client.request(.{ .id = 0, .op = .layout, .revision = revision, .layout = bytes });
        self.changed.broadcast(self.io);
        return id;
    }

    pub fn consumedBytes(self: *Connection, generation: u64, pane: u32, count: usize) !void {
        self.mutex.lockUncancelable(self.io);
        defer self.mutex.unlock(self.io);
        if (self.closing) return;
        try self.client.consumedBytes(pane, generation, count);
        if (self.client.grants_pending > 0) self.changed.broadcast(self.io);
    }

    pub fn consumed(self: *Connection, message: Message) !void {
        self.mutex.lockUncancelable(self.io);
        defer self.mutex.unlock(self.io);
        if (self.closing) return;
        try self.client.consumed(message);
        if (self.client.grants_pending > 0) self.changed.broadcast(self.io);
    }

    fn run(self: *Connection) void {
        const failure: ?anyerror = if (self.runInner()) |_| error.Disconnected else |err| err;
        self.mutex.lockUncancelable(self.io);
        self.client.ended = true;
        self.failure = if (self.closing) null else failure;
        std.log.info("session.connection.end connection={s} local_close={any} reason={s} last_receive_ms={any} last_send_ms={any}", .{ self.trace_identity.wire().connection, self.closing, if (self.failure) |err| @errorName(err) else "LocalClose", self.last_receive_ms, self.last_send_ms });
        self.finished = true;
        self.changed.broadcast(self.io);
        self.options.wake.signal();
        self.mutex.unlock(self.io);
    }

    fn runInner(self: *Connection) !void {
        const build = diagnostics.buildId();
        self.mutex.lockUncancelable(self.io);
        @memcpy(self.trace_identity.build[0..build.len], &build);
        self.client.trace = self.trace_identity.wire();
        self.mutex.unlock(self.io);
        std.log.info("session.connection.start instance={s} build={s} connection={s} role={s} transport={s}", .{ self.client.trace.instance, self.client.trace.build, self.client.trace.connection, self.client.trace.role, if (self.options.wsl != null) "wsl" else if (self.options.connector.argv.len == 0) "local" else "remote" });
        var failure: deploy.Failure = .{};
        const arena = self.arena.allocator();
        const native = builtin.os.tag == .windows and self.options.connector.argv.len == 0;
        const installed = self.install(&failure) catch |err| {
            self.mutex.lockUncancelable(self.io);
            self.deploy_failure = failure;
            self.mutex.unlock(self.io);
            return err;
        };
        // The borrowed Windows-owner pin is admitted before a guest bridge can
        // submit anything. Tear it down only after that bridge and its I/O stop.
        const keeper = if (builtin.os.tag == .windows and self.options.wsl != null) try self.keepWsl(installed.path) else null;
        defer if (keeper) |connection| connection.destroy();
        const connect_command: []const []const u8 = if (self.options.wsl) |spec| blk: {
            if (spec.session_dir) |directory| break :blk &.{
                "/usr/bin/env",
                try std.fmt.allocPrint(arena, "HOLLOW_SESSION_DIR={s}", .{directory}),
                try std.fmt.allocPrint(arena, "XDG_STATE_HOME={s}/state", .{directory}),
                installed.path,
                "session",
                "connect",
            };
            break :blk &.{ installed.path, "session", "connect" };
        } else &.{ installed.path, "session", "connect" };
        const guest_command = if (self.options.upgrade) |mode|
            try std.mem.concat(arena, []const u8, &.{ connect_command, &.{ "--upgrade", mode } })
        else
            connect_command;
        const argv = if (native)
            try @import("native_windows.zig").command(arena, installed.path, self.options.namespace)
        else
            try self.options.connector.command(arena, guest_command);
        self.mutex.lockUncancelable(self.io);
        const closing = self.closing;
        self.connect_deadline = now(self.io) + @as(i128, self.options.agent.timeout_ms) * std.time.ns_per_ms;
        self.mutex.unlock(self.io);
        if (closing) return error.Disconnected;
        self.child = try std.process.spawn(self.io, .{ .argv = argv, .stdin = .pipe, .stdout = .pipe, .stderr = .ignore, .create_no_window = true });
        defer self.child.?.kill(self.io);
        // Cancellation joins both blocked pipe I/O and condition waits. In
        // particular a descendant retaining stdout cannot hang GUI teardown.
        const Tasks = union(enum) { reader: anyerror!void, writer: anyerror!void, watchdog: anyerror!void };
        var results: [3]Tasks = undefined;
        var tasks = std.Io.Select(Tasks).init(self.io, &results);
        defer tasks.cancelDiscard();
        try tasks.concurrent(.reader, readLoop, .{self});
        try tasks.concurrent(.writer, writeLoop, .{self});
        try tasks.concurrent(.watchdog, watchdog, .{self});
        const result = try tasks.await();
        switch (result) {
            inline else => |value| try value,
        }
    }

    fn install(self: *Connection, failure: *deploy.Failure) !deploy.Install {
        const arena = self.arena.allocator();
        if (builtin.os.tag == .windows and self.options.connector.argv.len == 0) {
            const path = try @import("native_windows.zig").resolve(self.io, arena, self.options.agent, failure);
            // Explicit preinstalled paths remain caller-controlled. Managed
            // bundles execute immutably, so upgrading the GUI never overwrites
            // an image still owned by persistent processes. Fixtures never
            // access production cache or host state.
            if (self.options.agent.path != null or self.options.namespace != null) return .{ .path = path };
            const root = @import("../io.zig").getEnvVarOwned(arena, "LOCALAPPDATA") catch
                return failure.set("native Windows session owner cache requires LOCALAPPDATA", .{});
            if (!std.fs.path.isAbsolute(root) or std.mem.indexOfScalar(u8, root, 0) != null)
                return failure.set("native Windows session owner cache requires an absolute LOCALAPPDATA path", .{});
            const cache_root = try std.fs.path.join(arena, &.{ root, "hollow", "session-owners" });
            return .{ .path = @import("native_windows_cache.zig").install(self.io, arena, path, cache_root) catch |err|
                return failure.set("cannot prepare immutable native Windows session owner: {s}", .{@errorName(err)}) };
        }
        return deploy.install(self.io, arena, &self.control, self.options.connector, self.options.agent, failure, .{});
    }

    fn keepWsl(self: *Connection, path: []const u8) !*Connection {
        var spec = self.options.wsl.?;
        spec.agent = path;
        const keeper = try Connection.create(self.allocator, self.io, .{
            .agent = .{ .path = self.options.wsl_owner, .timeout_ms = self.options.agent.timeout_ms },
            .namespace = self.options.wsl_namespace,
            .ghostty_identity = self.options.ghostty_identity,
            .trace_role = "keeper",
        });
        errdefer keeper.destroy();
        const deadline = now(self.io) + @as(i128, @min(self.options.agent.timeout_ms, 40_000)) * std.time.ns_per_ms;
        var request_id: ?u64 = null;
        while (now(self.io) < deadline) {
            if (self.control.isCancelled(self.io)) return error.Disconnected;
            const status_value = keeper.status();
            if (status_value.phase == .ended) {
                if (keeper.deploymentFailure()) |detail| {
                    self.mutex.lockUncancelable(self.io);
                    self.deploy_failure = detail;
                    self.mutex.unlock(self.io);
                }
                return status_value.failure orelse error.KeepaliveFailed;
            }
            if (status_value.phase == .ready and request_id == null)
                request_id = try keeper.request(.{ .id = 0, .op = .hold_wsl, .wsl = spec });
            if (keeper.pollUntil(now(self.io) + 50 * std.time.ns_per_ms)) |message| {
                defer message.deinit();
                if (message.kind == .reply and message.request_id == request_id and request_id != null) {
                    const parsed = try p.parse(p.Reply, self.allocator, message.payload);
                    defer parsed.deinit();
                    if (!parsed.value.ok) return error.KeepaliveRejected;
                    return keeper;
                }
            }
        }
        return error.Timeout;
    }

    fn beginWriteLocked(self: *Connection) void {
        self.writing_since = now(self.io);
        // Do not wake the watchdog per output-credit frame. An already armed
        // earlier deadline covers new writes too; wake only to arm/advance it.
        const deadline = self.writing_since.? + write_timeout_ns;
        if (self.watch_deadline == null or deadline < self.watch_deadline.?) {
            self.write_probe_until = if (self.write_probe_until) |previous| @min(previous, deadline) else deadline;
            self.watch.signal(self.io);
        }
    }

    fn finishWrite(self: *Connection, sent: bool) void {
        self.mutex.lockUncancelable(self.io);
        self.writing_since = null;
        if (sent) self.last_send_ms = diagnostics.utcMillis();
        self.mutex.unlock(self.io);
    }

    fn writeLoop(self: *Connection) !void {
        const hello = try self.client.hello();
        defer self.allocator.free(hello);
        try self.writeFrame(.hello, 0, hello);
        var batch: [4096]u8 = undefined;
        while (true) {
            var batch_len: usize = 0;
            var large: ?Message = null;
            {
                try self.mutex.lock(self.io);
                defer self.mutex.unlock(self.io);
                while (!self.closing and !self.client.ended) {
                    while (batch_len + p.header_len + 4 <= batch.len) {
                        const grant = self.client.nextCreditGrant() orelse break;
                        const header = p.header(.credit, grant.pane, 4).encode();
                        @memcpy(batch[batch_len..][0..p.header_len], &header);
                        std.mem.writeInt(u32, batch[batch_len + p.header_len ..][0..4], grant.amount, .little);
                        batch_len += p.header_len + 4;
                    }
                    while (batch_len == 0 or self.client.nextOutgoingFits(batch.len - batch_len)) {
                        const message = self.client.nextWrite() orelse break;
                        if (message.request_id) |id| {
                            self.client.submittedAt(id, now(self.io));
                            if (self.client.traceRequest(id)) std.log.info("session.request.submitted connection={s} request={d}", .{ self.trace_identity.wire().connection, id });
                            self.watch.signal(self.io);
                        }
                        if (p.header_len + message.payload.len <= batch.len - batch_len) {
                            const header = p.header(message.kind, message.pane, message.payload.len).encode();
                            @memcpy(batch[batch_len..][0..p.header_len], &header);
                            @memcpy(batch[batch_len + p.header_len ..][0..message.payload.len], message.payload);
                            batch_len += p.header_len + message.payload.len;
                            message.deinit();
                            continue;
                        }
                        large = message;
                        break;
                    }
                    if (batch_len > 0 or large != null) break;
                    try self.changed.wait(self.io, &self.mutex);
                }
                if (batch_len == 0 and large == null) return error.Disconnected;
                self.beginWriteLocked();
            }
            defer if (large) |message| message.deinit();
            var sent = false;
            defer self.finishWrite(sent);
            const file = self.child.?.stdin.?;
            if (batch_len > 0) try file.writeStreamingAll(self.io, batch[0..batch_len]);
            if (large) |message| {
                const header = p.header(message.kind, message.pane, message.payload.len).encode();
                try file.writeStreamingAll(self.io, &header);
                try file.writeStreamingAll(self.io, message.payload);
            }
            sent = true;
        }
    }

    fn writeFrame(self: *Connection, kind: p.Kind, pane: u32, bytes: []const u8) !void {
        try self.mutex.lock(self.io);
        self.beginWriteLocked();
        self.mutex.unlock(self.io);
        var sent = false;
        defer self.finishWrite(sent);
        const file = self.child.?.stdin.?;
        const header = p.header(kind, pane, bytes.len).encode();
        if (bytes.len <= 256) {
            var combined: [p.header_len + 256]u8 = undefined;
            @memcpy(combined[0..p.header_len], &header);
            @memcpy(combined[p.header_len..][0..bytes.len], bytes);
            try file.writeStreamingAll(self.io, combined[0 .. p.header_len + bytes.len]);
        } else {
            try file.writeStreamingAll(self.io, &header);
            try file.writeStreamingAll(self.io, bytes);
        }
        sent = true;
    }

    fn readLoop(self: *Connection) !void {
        const file = self.child.?.stdout.?;
        var frames: p.Reader = .{};
        defer frames.deinit(self.allocator);
        var buf: [128 * 1024]u8 = undefined;
        while (true) {
            const count = try file.readStreaming(self.io, &.{&buf});
            if (count == 0) return error.EndOfStream;
            try frames.push(self.allocator, buf[0..count]);
            var wake_needed = false;
            {
                try self.mutex.lock(self.io);
                defer self.mutex.unlock(self.io);
                var batch_received = false;
                var watch_needed = false;
                while (true) {
                    const available = frames.buffer.items[frames.start..];
                    if (available.len >= p.header_len) {
                        const pending_header = try p.Header.decode(available[0..p.header_len]);
                        _ = try p.validate(pending_header, .to_client);
                    }
                    const frame = (try frames.next()) orelse break;
                    const kind = try p.validate(frame.header, .to_client);
                    while (!self.closing and !self.client.incoming.fits(frame.payload.len)) {
                        if (batch_received) {
                            self.last_receive_ms = diagnostics.utcMillis();
                            self.changed.broadcast(self.io);
                            if (watch_needed) {
                                self.watch.signal(self.io);
                                watch_needed = false;
                            }
                            batch_received = false;
                        }
                        if (wake_needed) {
                            self.options.wake.signal();
                            wake_needed = false;
                        }
                        self.read_blocked = true;
                        defer self.read_blocked = false;
                        try self.changed.wait(self.io, &self.mutex);
                    }
                    if (self.closing) return error.Disconnected;
                    try self.client.receive(frame.header, frame.payload);
                    if (kind == .welcome or kind == .reply) {
                        self.traceReceived(kind, frame.payload);
                        watch_needed = true;
                    }
                    batch_received = true;
                    wake_needed = true;
                }
                if (batch_received) {
                    self.last_receive_ms = diagnostics.utcMillis();
                    self.changed.broadcast(self.io);
                    if (watch_needed) self.watch.signal(self.io);
                }
            }
            if (wake_needed) self.options.wake.signal();
        }
    }

    /// Diagnostics are best effort and cannot fail a valid protocol exchange.
    fn traceReceived(self: *Connection, kind: p.Kind, body: []const u8) void {
        if (kind == .reply) {
            const reply = p.parse(p.Reply, self.allocator, body) catch return;
            defer reply.deinit();
            if (self.client.traceRequest(reply.value.id)) std.log.info("session.request.reply connection={s} request={d} ok={any} error={s} session={s}", .{ self.trace_identity.wire().connection, reply.value.id, reply.value.ok, trace.token(reply.value.@"error" orelse ""), if (reply.value.session) |session| trace.token(session.id) else "" });
        } else if (kind == .welcome) {
            const welcome = p.parse(p.Welcome, self.allocator, body) catch return;
            defer welcome.deinit();
            const owner = trace.Identity.capture(.{ .build = welcome.value.owner_build });
            std.log.info("session.connection.ready connection={s} owner_pid={d} owner_build={s}", .{ self.trace_identity.wire().connection, welcome.value.owner_pid, owner.wire().build });
        }
    }

    fn watchdog(self: *Connection) !void {
        try self.mutex.lock(self.io);
        defer self.mutex.unlock(self.io);
        while (true) {
            self.watchdog_turns += 1;
            if (self.closing) return error.Disconnected;
            const timestamp = now(self.io);
            if (!self.client.ready and timestamp >= self.connect_deadline) return error.Timeout;
            if (self.writing_since) |since| if (timestamp - since >= write_timeout_ns) return error.WriteTimeout;
            const request_deadline = self.client.requestDeadline(@as(i128, self.options.agent.timeout_ms) * std.time.ns_per_ms);
            if (request_deadline) |deadline| if (timestamp >= deadline) return error.RequestTimeout;
            var next: ?i128 = if (!self.client.ready) self.connect_deadline else request_deadline;
            if (self.writing_since) |since| next = if (next) |deadline| @min(deadline, since + write_timeout_ns) else since + write_timeout_ns;
            if (self.write_probe_until) |deadline| {
                if (deadline <= timestamp) {
                    self.write_probe_until = null;
                } else next = if (next) |previous| @min(previous, deadline) else deadline;
            }
            self.watch_deadline = next;
            const timeout: std.Io.Timeout = if (next) |deadline| .{ .deadline = .{
                .clock = .awake,
                .raw = .fromNanoseconds(@intCast(deadline)),
            } } else .none;
            self.watch.waitTimeout(self.io, &self.mutex, timeout) catch |err| switch (err) {
                error.Timeout => {},
                else => return err,
            };
        }
    }
};

fn now(io: std.Io) i128 {
    return std.Io.Clock.awake.now(io).toNanoseconds();
}
