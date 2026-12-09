//! `hollow-agent session serve` on Linux: the per-user owner that keeps
//! session panes alive across client disconnects (docs/persistent-sessions.md).
//! One poll loop drains every PTY into its headless VT, serves clients on a
//! unix socket, and streams output to the attached client under per-pane
//! credit.
const std = @import("std");
const trace = @import("session_trace.zig");
const p = @import("session_protocol.zig");
const core = @import("session_core.zig");
const delivery = @import("session_stream.zig");
const attachment = @import("session_attachment.zig");
const recovery = @import("session_recovery.zig");
const resume_protocol = @import("program_resume.zig");
const resume_records = @import("resume_records.zig");
const resume_process = @import("resume_process_linux.zig");
const resume_exec = @import("resume_execute_linux.zig");
const pty = @import("pty.zig");
const kitty_file = @import("kitty_file.zig");
const Vt = @import("session_vt.zig").Vt;
const session_vt = @import("session_vt.zig");
const handoff = @import("session_handoff.zig");
const upgrade = @import("session_upgrade.zig");
const build_len = @sizeOf(upgrade.Build);
const c = @import("posix_c");

const read_chunk = 64 * 1024;
/// Client input and query replies waiting for the PTY; beyond this, input
/// is dropped (the program is not reading).
const input_limit = 4 * 1024 * 1024;
/// A client whose socket backs up this far is disconnected.
const client_out_limit = 64 * 1024 * 1024;
const termination_grace_ms = 1500;
/// A freshly started owner nobody talks to exits after this.
const startup_grace_ms = 10_000;
/// Keeps tmpfiles aging (10 days on /tmp by default) off the socket and lock.
const touch_interval_ms = 60 * 60 * 1000;
/// After a pane's process is reaped, how long to wait for PTY EOF (a
/// background job may hold the slave) before sending its exit status.
const exit_linger_ms = 200;
const resume_poll_ms = 1000;
/// Pending snapshots are encoded only while the client's queue is below
/// this, so attaching many large panes never queues them all at once.
const snapshot_queue_low = 1024 * 1024;
/// Adaptive output coalescing: interactive bursts below `burst_threshold`
/// flush immediately; sustained bulk bursts batch up to `coalesce_bytes` or
/// `coalesce_ms` to amortize cross-VM pipe/socket wakes.
const burst_threshold = 16 * 1024;
const burst_window_ms = 4;
const coalesce_bytes = 64 * 1024;
const coalesce_ms = 2;
pub const default_scrollback_bytes = 10 * 1024 * 1024;

// ---------------------------------------------------------------------------
// Paths

pub const Paths = struct {
    dir: [:0]u8,
    socket: [:0]u8,
    lock: [:0]u8,

    pub fn deinit(self: Paths, a: std.mem.Allocator) void {
        a.free(self.dir);
        a.free(self.socket);
        a.free(self.lock);
    }
};

/// `/tmp/hollow-session-$UID` (or absolute `$HOLLOW_SESSION_DIR`, for
/// tests). Not `$XDG_RUNTIME_DIR`: systemd deletes it when the user's last
/// login session ends, taking the socket of a still-running owner with it.
/// Separate from the shell integration dir `/tmp/hollow-$UID`, which is not
/// `0700`. The directory is created `0700` and refused if it has another
/// owner or group/other bits.
pub fn resolvePaths(a: std.mem.Allocator) !Paths {
    const override = env("HOLLOW_SESSION_DIR");
    const dir = if (override != null and override.?.len > 0 and override.?[0] == '/')
        try a.dupeSentinel(u8, override.?, 0)
    else
        try std.fmt.allocPrintSentinel(a, "/tmp/hollow-session-{d}", .{c.getuid()}, 0);
    errdefer a.free(dir);
    try ensurePrivateDir(dir);
    const socket = try std.fmt.allocPrintSentinel(a, "{s}/{s}", .{ dir, p.socket_name }, 0);
    errdefer a.free(socket);
    const addr: c.struct_sockaddr_un = undefined;
    if (socket.len >= addr.sun_path.len) return error.NameTooLong;
    return .{ .dir = dir, .socket = socket, .lock = try std.fmt.allocPrintSentinel(a, "{s}/{s}", .{ dir, p.lock_name }, 0) };
}

pub fn ensurePrivateDir(path: [:0]const u8) !void {
    if (c.mkdir(path.ptr, 0o700) != 0 and errno() != c.EEXIST) return error.RuntimeDirFailed;
    const linux = std.os.linux;
    var st: linux.Statx = undefined;
    const rc = linux.statx(linux.AT.FDCWD, path.ptr, linux.AT.SYMLINK_NOFOLLOW, .BASIC_STATS, &st);
    if (linux.errno(rc) != .SUCCESS) return error.RuntimeDirFailed;
    if ((st.mode & c.S_IFMT) != c.S_IFDIR or st.uid != c.getuid() or (st.mode & 0o077) != 0) return error.UnsafeRuntimeDir;
}

/// `$XDG_STATE_HOME/hollow/sessions`, else `~/.local/state/hollow/sessions`.
fn stateDir(a: std.mem.Allocator) ![:0]u8 {
    const base = if (env("XDG_STATE_HOME")) |s| if (s.len > 0 and s[0] == '/') try a.dupe(u8, s) else null else null;
    const root = base orelse blk: {
        const home = env("HOME") orelse return error.NoHome;
        break :blk try std.fmt.allocPrint(a, "{s}/.local/state", .{home});
    };
    defer a.free(root);
    const out = try std.fmt.allocPrintSentinel(a, "{s}/hollow/sessions", .{root}, 0);
    errdefer a.free(out);
    var i: usize = 1;
    while (i <= out.len) : (i += 1) {
        if (i < out.len and out[i] != '/') continue;
        const saved = if (i < out.len) out[i] else 0;
        out[i] = 0;
        defer out[i] = saved;
        if (c.mkdir(out.ptr, 0o700) != 0 and errno() != c.EEXIST) return error.StateDirFailed;
    }
    try ensurePrivateDir(out);
    return out;
}

// ---------------------------------------------------------------------------
// Owner state

const Queue = delivery.ByteQueue;

const Pane = struct {
    id: u32,
    pid: c.pid_t,
    master: c_int,
    /// Exec-status pipe; closed by a successful exec (CLOEXEC).
    launch: c_int,
    vt: *Vt,
    cols: u16,
    rows: u16,
    cell_size: ?p.CellSize = null,
    /// Spawn request as JSON, kept for state files and later respawn.
    spawn: []u8,
    recovered: ?struct { title: []u8, cwd: []u8 } = null,
    resume_token: ?resume_protocol.Token = null,
    resume_times: resume_protocol.Times = .{},
    resume_records: resume_records.Set = .{},
    resume_last_poll: i64 = 0,
    pending_resume: ?resume_exec.Pending = null,
    close_on_exit: bool = false,
    /// Encoded exit status once reaped (see `p.encodeExit`).
    status: ?i32 = null,
    /// Exit is sent at PTY EOF or at this deadline, whichever comes first.
    exit_deadline: i64 = 0,
    stream: delivery.Stream = .{},
    /// Client input and VT query replies waiting for the PTY.
    input: Queue = .{},
    /// Turns guest image files into pixels the client can display.
    kitty: kitty_file.Filter = .{},
    removed: bool = false,
};

/// OSC 7 reports `file://host/path`; clients want the bare path, matching
/// the client-side pwd callback.
pub fn osc7Path(pwd: []const u8) []const u8 {
    var path = pwd;
    if (std.mem.startsWith(u8, path, "cwd;")) path = path[4..];
    if (std.mem.startsWith(u8, path, "file://")) {
        path = path[7..];
        path = if (std.mem.indexOfScalar(u8, path, '/')) |idx| path[idx..] else "";
    }
    return path;
}

/// Shell-reported cwd, else the spawn cwd: programs like nvim never report
/// one, and clients split new panes from this value.
fn paneCwd(arena: std.mem.Allocator, pane: *const Pane) ![]const u8 {
    if (pane.recovered) |saved| return saved.cwd;
    const pwd = osc7Path(try pane.vt.pwd(arena));
    if (pwd.len > 0) return pwd;
    const spawn = std.json.parseFromSliceLeaky(p.Spawn, arena, pane.spawn, .{ .ignore_unknown_fields = true }) catch return pwd;
    return spawn.cwd orelse pwd;
}

const Session = struct {
    meta: core.Metadata,
    panes: std.ArrayList(*Pane) = .empty,
    client: ?*Client = null,
    save_at: ?i64 = null,

    fn find(self: *Session, id: u32) ?*Pane {
        for (self.panes.items) |pane| if (pane.id == id and !pane.removed) return pane;
        return null;
    }
};

const Client = struct {
    fd: c_int,
    trace_identity: trace.Identity = .{},
    attach_intent: p.AttachIntent = .unknown,
    reader: p.Reader = .{},
    out: Queue = .{},
    hello: bool = false,
    drain_holder: bool = false,
    binary: bool = false,
    foreground_events: bool = false,
    window: u32 = p.window,
    resume_record_events: bool = false,
    resume_record_metadata: bool = false,
    session: ?*Session = null,
    /// Adaptive output coalescing state.
    burst_bytes: usize = 0,
    burst_at: i64 = 0,
    flush_deadline: ?i64 = null,
    flush_now: bool = false,
    /// Close once `out` is flushed.
    closing: bool = false,
    dead: bool = false,

    fn noteOutput(self: *Client, len: usize, now: i64) void {
        if (now - self.burst_at >= burst_window_ms) {
            self.burst_bytes = 0;
            self.burst_at = now;
        }
        self.burst_bytes +|= len;
        if (self.burst_bytes < burst_threshold) self.flush_now = true;
    }

    fn wantsPollout(self: *const Client) bool {
        if (self.out.len() == 0) return false;
        if (self.flush_now or self.closing or self.out.len() >= coalesce_bytes) return true;
        return self.flush_deadline == null;
    }

    fn shouldFlush(self: *const Client, now: i64) bool {
        if (self.out.len() == 0) return false;
        if (self.flush_now or self.closing or self.out.len() >= coalesce_bytes) return true;
        if (self.flush_deadline) |deadline| return now >= deadline;
        return false;
    }
};

test "adaptive output coalescing flushes interactive writes immediately and batches bulk bursts" {
    const a = std.testing.allocator;
    var client: Client = .{ .fd = -1 };
    defer client.out.deinit(a);
    try client.out.append(a, "hi", client_out_limit);
    client.noteOutput(2, 100);
    // Small interactive writes flush immediately.
    try std.testing.expect(client.shouldFlush(100));
    try std.testing.expect(client.wantsPollout());

    // Entering a bulk burst defers sub-threshold flushes until size or deadline.
    client.out.clear();
    client.flush_now = false;
    client.flush_deadline = null;
    try client.out.append(a, "burst-chunk", client_out_limit);
    client.noteOutput(burst_threshold, 100);
    try std.testing.expect(!client.shouldFlush(100));
    client.flush_deadline = 100 + coalesce_ms;
    try std.testing.expect(!client.wantsPollout());
    try std.testing.expect(!client.shouldFlush(101));
    try std.testing.expect(client.shouldFlush(102));

    // Reaching coalesce_bytes flushes immediately without waiting for the timer.
    var big: [coalesce_bytes]u8 = @splat('x');
    try client.out.append(a, &big, client_out_limit);
    try std.testing.expect(client.shouldFlush(100));
    try std.testing.expect(client.wantsPollout());
}

const Doomed = struct { pid: c.pid_t, deadline: i64, killed: bool = false };

test "handoff adoption keeps the foreground command smart split reads" {
    const a = std.testing.allocator;
    var owner = Owner.init(a, std.testing.io);
    defer owner.deinit();
    var session: Session = .{ .meta = .{ .id = @splat('a') } };
    defer {
        for (session.panes.items) |pane| owner.freePane(pane);
        session.panes.deinit(a);
    }
    const saved: handoff.PaneState = .{ .id = 1, .pid = 1, .master = -1, .cols = 80, .rows = 24, .spawn = "{}", .vt = .binary, .foreground = "nvim" };
    try owner.adoptPane(&session, saved, "");
    try std.testing.expectEqualStrings("nvim", session.panes.items[0].vt.shell_command.value());
    // Payloads from builds before this field adopt with no command.
    const old = try std.json.parseFromSlice(handoff.PaneState, a,
        \\{"id":2,"pid":1,"master":-1,"cols":80,"rows":24,"spawn":"{}","vt":"binary"}
    , .{ .ignore_unknown_fields = true });
    defer old.deinit();
    try owner.adoptPane(&session, old.value, "");
    try std.testing.expectEqualStrings("", session.panes.items[1].vt.shell_command.value());
    // Payloads from builds with extra additive fields ignore them on rollback.
    const newer = try std.json.parseFromSlice(handoff.State, a,
        \\{"listen_fd":3,"lock_fd":4,"exe_fd":5,"predecessor":"a","target":"b","extra_state_field":42,"sessions":[{"id":"aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa","next_pane":2,"revision":1,"layout":"","panes":[{"id":4,"pid":1,"master":-1,"cols":80,"rows":24,"spawn":"{}","vt":"binary","extra_pane_field":{"title":"x"}}]}]}
    , .{ .ignore_unknown_fields = true });
    defer newer.deinit();
    try std.testing.expectEqual(@as(usize, 1), newer.value.sessions.len);
    try std.testing.expectEqual(@as(u32, 4), newer.value.sessions[0].panes[0].id);
    var oversized = saved;
    oversized.id = 3;
    oversized.foreground = &(@as([@import("session_command.zig").Command.limit + 1]u8, @splat('x')));
    try std.testing.expectError(error.InvalidHandoff, owner.adoptPane(&session, oversized, ""));
    try std.testing.expectEqual(@as(usize, 2), session.panes.items.len);
}

test "output admission failure detaches without consuming cleared backlog or credit" {
    const a = std.testing.allocator;
    // Fail either the header allocation or the following payload allocation.
    for (0..2) |fail_index| {
        var failing = std.testing.FailingAllocator.init(a, .{ .fail_index = fail_index });
        var owner = Owner.init(failing.allocator(), std.testing.io);
        var client: Client = .{ .fd = -1 };
        defer client.out.deinit(failing.allocator());
        var session: Session = .{ .meta = .{ .id = @splat('a') } };
        defer session.panes.deinit(a);
        var pane: Pane = .{
            .id = 1,
            .pid = -1,
            .master = -1,
            .launch = -1,
            .vt = undefined,
            .cols = 80,
            .rows = 24,
            .spawn = undefined,
        };
        defer pane.stream.deinit(a);
        try session.panes.append(a, &pane);
        _ = attachment.link(&client, &session);
        var bytes: [p.max_data]u8 = @splat('x');
        pane.stream.appendOutput(a, &bytes);
        owner.flushPane(&session, &pane);
        try std.testing.expect(failing.has_induced_failure);
        try std.testing.expect(client.dead);
        try std.testing.expect(client.session == null and session.client == null);
        try std.testing.expectEqual(@as(usize, 0), pane.stream.unsent.len());
        try std.testing.expectEqual(@as(u32, p.window), pane.stream.credit);
        // A delayed detach from the dropped client cannot clear a new owner.
        var newer: Client = .{ .fd = -1 };
        _ = attachment.link(&newer, &session);
        pane.stream.appendOutput(a, "new backlog");
        owner.detach(&client, &session);
        try std.testing.expect(session.client == &newer and newer.session == &session);
        try std.testing.expectEqualStrings("new backlog", pane.stream.nextOutput());
    }
}

test "direct feed fast path sends credited prefix and queues remainder" {
    const a = std.testing.allocator;
    var owner = Owner.init(a, std.testing.io);
    defer owner.deinit();
    var client: Client = .{ .fd = -1 };
    defer client.out.deinit(a);
    var session: Session = .{ .meta = .{ .id = @splat('b') } };
    defer session.panes.deinit(a);
    var vt = try session_vt.Vt.create(a, 80, 24, 0);
    defer vt.destroy();
    var pane: Pane = .{
        .id = 1,
        .pid = -1,
        .master = -1,
        .launch = -1,
        .vt = vt,
        .cols = 80,
        .rows = 24,
        .spawn = undefined,
    };
    defer pane.stream.deinit(a);
    try session.panes.append(a, &pane);
    _ = attachment.link(&client, &session);
    pane.stream.snapshot_pending = false;
    pane.stream.credit = 5;

    owner.feed(&session, &pane, "hello world");
    try std.testing.expectEqual(@as(u32, 0), pane.stream.credit);
    try std.testing.expectEqualStrings(" world", pane.stream.unsent.slice());
    try std.testing.expectEqual(@as(usize, p.header_len + 5), client.out.len());
    try std.testing.expectEqualStrings("hello", client.out.slice()[p.header_len..]);
}

test "a transfer with budget left keeps the owner from sleeping in poll" {
    const a = std.testing.allocator;
    var owner = Owner.init(a, std.testing.io);
    defer owner.deinit();
    var client: Client = .{ .fd = -1 };
    defer client.out.deinit(a);
    var session: Session = .{ .meta = .{ .id = @splat('k') } };
    defer session.panes.deinit(a);
    var vt = try session_vt.Vt.create(a, 80, 24, 0);
    defer vt.destroy();
    var pane: Pane = .{ .id = 1, .pid = -1, .master = -1, .launch = -1, .vt = vt, .cols = 80, .rows = 24, .spawn = undefined };
    defer pane.stream.deinit(a);
    defer pane.kitty.deinit(a);
    try session.panes.append(a, &pane);
    try owner.sessions.append(a, &session);
    defer owner.sessions.clearRetainingCapacity();
    _ = attachment.link(&client, &session);
    pane.stream.snapshot_pending = false;

    const path = "/tmp/tty-graphics-protocol-hollow-owner-pump-test.rgb";
    {
        const fd = c.open(path, c.O_WRONLY | c.O_CREAT | c.O_TRUNC | c.O_CLOEXEC, @as(c_uint, 0o600));
        if (fd < 0) return error.TestFileFailed;
        defer _ = c.close(fd);
        if (c.ftruncate(fd, p.resync_limit) != 0) return error.TestFileFailed;
    }
    var b64: [128]u8 = undefined;
    var command: [256]u8 = undefined;
    const apc = try std.fmt.bufPrint(&command, "\x1b_Ga=T,f=24,s=1024,v=1024,t=t;{s}\x1b\\", .{std.base64.standard.Encoder.encode(&b64, path)});
    var sink: Owner.PaneSink = .{ .owner = &owner, .s = &session, .pane = &pane };
    try std.testing.expect(owner.canHandoff());
    try pane.kitty.feed(a, apc[0..1], &sink);
    try std.testing.expect(!owner.canHandoff());
    try pane.kitty.feed(a, apc[1..], &sink);
    try std.testing.expect(pane.kitty.busy());
    // Bytes sent within credit leave budget for the next pump.
    try std.testing.expect(owner.pumpKitties());
    // Without credit the queue fills and the owner waits for the client.
    var pumps: usize = 0;
    while (owner.pumpKitties()) pumps += 1;
    try std.testing.expect(pane.kitty.busy() and pumps < 4);
    try std.testing.expect(!owner.canHandoff());
    // Draining the queue lets the transfer resume.
    pane.stream.unsent.clear();
    _ = owner.pumpKitties();
    try std.testing.expect(pane.stream.unsent.len() > 0);
}

const Slot = union(enum) { listen, signal, client: *Client, master: struct { s: *Session, pane: *Pane }, launch: *Pane };

pub const Owner = struct {
    a: std.mem.Allocator,
    io: std.Io,
    identity: []const u8,
    listen_fd: c_int = -1,
    signal_fd: c_int = -1,
    reap_pending: bool = true,
    state_fd: c_int = -1,
    resume_dir: ?[:0]u8 = null,
    recoverable: [recovery.max_files]recovery.Entry = undefined,
    recoverable_len: usize = 0,
    /// Sent in every welcome; empty when no state dir could be used.
    host_buf: [32]u8 = undefined,
    host: []const u8 = "",
    /// Socket and lock paths to keep fresh; set by `serve`.
    touch_paths: []const [:0]const u8 = &.{},
    touched: i64 = 0,
    scrollback_bytes: usize = default_scrollback_bytes,
    sessions: std.ArrayList(*Session) = .empty,
    clients: std.ArrayList(*Client) = .empty,
    doomed: std.ArrayList(Doomed) = .empty,
    fds: std.ArrayList(c.struct_pollfd) = .empty,
    slots: std.ArrayList(Slot) = .empty,
    read_buf: [read_chunk]u8 = undefined,
    started: i64,
    had_client: bool = false,
    /// `idle` is cancelled by a new client; `kill` (kill_server, SIGTERM)
    /// stops listening.
    stop: enum { none, idle, kill, retire } = .none,
    upgrade: upgrade.Retirement = .{},
    /// Owner lock; kept open across an in-place handoff exec.
    lock_fd: c_int = -1,
    /// Validated in-place upgrade, run at the end of a step.
    handoff: ?Handoff = null,
    /// Never handed off to: the build that handed off to this one, and a
    /// target whose exec or takeover already failed.
    predecessor: ?upgrade.Build = null,
    failed: ?upgrade.Build = null,
    /// Latest handoff result, reported in welcomes for a short window.
    handoff_notice: ?struct { at: i64, from: upgrade.Build, to: upgrade.Build, ok: bool } = null,

    const Handoff = struct { path: [:0]u8, build: upgrade.Build, binary: bool };

    pub fn init(a: std.mem.Allocator, io: std.Io) Owner {
        return .{ .a = a, .io = io, .identity = session_vt.buildIdentity(), .started = nowMs() };
    }

    pub fn deinit(self: *Owner) void {
        for (self.sessions.items) |s| self.endSession(s, .preserve);
        self.collect();
        for (self.doomed.items) |d| {
            signalGroup(d.pid, c.SIGKILL);
            _ = c.waitpid(d.pid, null, 0);
        }
        for (self.clients.items) |client| self.freeClient(client);
        self.clients.deinit(self.a);
        self.sessions.deinit(self.a);
        self.doomed.deinit(self.a);
        self.fds.deinit(self.a);
        self.slots.deinit(self.a);
        if (self.state_fd >= 0) _ = c.close(self.state_fd);
        if (self.resume_dir) |dir| self.a.free(dir);
        if (self.handoff) |target| self.a.free(target.path);
    }

    /// Done once stopping and every killed process has been reaped (or
    /// escalated to SIGKILL).
    pub fn done(self: *Owner) bool {
        if (self.stop == .none) return false;
        // A WSL holder keeps the empty admission barrier alive until the
        // Windows owner commits retirement and closes its helper connection.
        if (self.stop == .retire) {
            for (self.clients.items) |client| if (!client.dead and client.drain_holder) return false;
        }
        for (self.doomed.items) |d| if (!d.killed) return false;
        return true;
    }

    pub fn addClient(self: *Owner, fd: c_int) !*Client {
        const client = try self.a.create(Client);
        errdefer self.a.destroy(client);
        client.* = .{ .fd = fd };
        try self.clients.append(self.a, client);
        self.had_client = true;
        if (self.stop == .idle) self.stop = .none;
        return client;
    }

    /// One poll round. `timeout_ms` caps the wait.
    pub fn step(self: *Owner, timeout_ms: i32) !void {
        self.fds.clearRetainingCapacity();
        self.slots.clearRetainingCapacity();
        if (self.listen_fd >= 0 and self.stop != .kill and self.stop != .retire) try self.watch(.listen, self.listen_fd, c.POLLIN);
        if (self.signal_fd >= 0) try self.watch(.signal, self.signal_fd, c.POLLIN);
        const pumping = self.pumpKitties();
        for (self.clients.items) |client| {
            if (client.dead) continue;
            const events: c_int = if (client.closing) 0 else c.POLLIN;
            try self.watch(.{ .client = client }, client.fd, events | if (client.wantsPollout()) @as(c_int, c.POLLOUT) else 0);
        }
        for (self.sessions.items) |s| for (s.panes.items) |pane| {
            // A busy filter holds output; the PTY waits until it is sent.
            if (pane.master >= 0 and pane.kitty.heldBytes() < kitty_file.read_ahead) try self.watch(.{ .master = .{ .s = s, .pane = pane } }, pane.master, c.POLLIN | if (pane.input.len() > 0) @as(c_int, c.POLLOUT) else 0);
            if (pane.launch >= 0) try self.watch(.{ .launch = pane }, pane.launch, c.POLLIN);
        };

        var timeout = timeout_ms;
        const now = nowMs();
        for (self.clients.items) |client| if (!client.dead) {
            if (client.flush_deadline) |deadline| timeout = clampTimeout(timeout, deadline - now);
        };
        for (self.doomed.items) |d| if (!d.killed) {
            timeout = clampTimeout(timeout, d.deadline - now);
        };
        if (!self.had_client and self.sessions.items.len == 0) timeout = clampTimeout(timeout, self.started + startup_grace_ms - now);
        for (self.sessions.items) |s| for (s.panes.items) |pane| if (pane.status != null and s.client != null and
            pane.master >= 0 and !pane.kitty.hasPending() and pane.stream.exitReady(true))
        {
            timeout = clampTimeout(timeout, pane.exit_deadline - now);
        };
        // Without signalfd (tests), exits are only noticed by polling.
        if (self.signal_fd < 0) timeout = clampTimeout(timeout, 20);
        for (self.sessions.items) |s| if (s.save_at) |at| {
            timeout = clampTimeout(timeout, at - now);
        };
        for (self.sessions.items) |s| for (s.panes.items) |pane| {
            if (pane.recovered == null and pane.resume_records.values.items.len != 0) {
                timeout = clampTimeout(timeout, pane.resume_last_poll + resume_poll_ms - now);
            }
            if (pane.pending_resume) |pending| timeout = clampTimeout(timeout, pending.deadline - now);
        };

        // Nothing wakes the poll for a transfer that still has room.
        if (pumping) timeout = 0;
        const polled = c.poll(self.fds.items.ptr, @intCast(self.fds.items.len), timeout);
        if (polled < 0 and errno() != c.EINTR) return error.PollFailed;
        if (polled > 0) for (self.fds.items, self.slots.items) |fd, slot| {
            if (fd.revents == 0) continue;
            switch (slot) {
                .listen => self.accept(),
                .signal => self.drainSignals(),
                .client => |client| {
                    if (client.dead) continue;
                    if ((fd.revents & c.POLLOUT) != 0) self.flushClient(client);
                    if ((fd.revents & (c.POLLIN | c.POLLHUP | c.POLLERR)) != 0) self.readClient(client);
                },
                .master => |m| {
                    if (m.pane.removed) continue;
                    if ((fd.revents & c.POLLOUT) != 0) flushInput(m.pane);
                    if ((fd.revents & (c.POLLIN | c.POLLHUP | c.POLLERR)) != 0) self.readPane(m.s, m.pane);
                },
                .launch => |pane| if (!pane.removed) self.readLaunch(pane),
            }
        };
        if (self.signal_fd < 0 or self.reap_pending) {
            self.reap_pending = false;
            self.reap();
        }
        self.escalate();
        const after_poll = nowMs();
        if (self.stop != .kill) self.pollResumeRecords(after_poll);
        for (self.sessions.items) |s| if (s.save_at) |at| {
            if (after_poll >= at) self.saveState(s);
        };
        for (self.sessions.items) |s| for (s.panes.items) |pane| if (!pane.removed) {
            self.checkPendingResume(s, pane, after_poll);
            flushInput(pane);
            // Exit deadlines expire without any fd activity.
            if (pane.status != null and !pane.stream.exit_sent) self.flushPane(s, pane);
        };
        var post_now: ?i64 = null;
        for (self.clients.items) |client| if (!client.dead) {
            self.serveSnapshots(client);
            if (client.dead) continue;
            if (client.out.len() == 0) {
                client.flush_now = false;
                client.flush_deadline = null;
                continue;
            }
            const t = post_now orelse blk: {
                const v = nowMs();
                post_now = v;
                break :blk v;
            };
            if (client.shouldFlush(t)) {
                client.flush_now = false;
                client.flush_deadline = null;
                self.flushClient(client);
                if (!client.dead and client.out.len() > 0) client.flush_now = true;
            } else if (client.flush_deadline == null) {
                client.flush_deadline = t + coalesce_ms;
            }
        };
        self.collect();
        if (self.handoff != null and self.stop == .none and self.canHandoff()) self.execHandoff();
        if (self.stop != .kill and self.upgrade.ready(self.sessionsEmpty())) self.stop = .retire;
        if (self.touch_paths.len > 0 and nowMs() - self.touched >= touch_interval_ms) {
            self.touched = nowMs();
            for (self.touch_paths) |path| _ = c.utimensat(c.AT_FDCWD, path.ptr, null, 0);
        }
        if (self.stop == .none and self.sessions.items.len == 0 and self.clients.items.len == 0 and
            (self.had_client or nowMs() - self.started >= startup_grace_ms)) self.stop = .idle;
    }

    fn watch(self: *Owner, slot: Slot, fd: c_int, events: c_int) !void {
        try self.fds.append(self.a, .{ .fd = fd, .events = @intCast(events), .revents = 0 });
        try self.slots.append(self.a, slot);
    }

    // -- clients -----------------------------------------------------------

    fn accept(self: *Owner) void {
        while (true) {
            const fd = std.c.accept4(self.listen_fd, null, null, @intCast(c.SOCK_CLOEXEC | c.SOCK_NONBLOCK));
            if (fd < 0) return;
            // The 0700 directory already restricts access; this also covers a
            // socket path opened before a permission change.
            var cred: c.struct_ucred = undefined;
            var len: c.socklen_t = @sizeOf(c.struct_ucred);
            if (c.getsockopt(fd, c.SOL_SOCKET, c.SO_PEERCRED, &cred, &len) != 0 or cred.uid != c.getuid()) {
                _ = c.close(fd);
                continue;
            }
            const buf_size: c_int = 512 * 1024;
            _ = c.setsockopt(fd, c.SOL_SOCKET, c.SO_SNDBUF, &buf_size, @sizeOf(c_int));
            _ = c.setsockopt(fd, c.SOL_SOCKET, c.SO_RCVBUF, &buf_size, @sizeOf(c_int));
            _ = self.addClient(fd) catch {
                _ = c.close(fd);
                return;
            };
        }
    }

    fn readClient(self: *Owner, client: *Client) void {
        var reads: usize = 0;
        while (reads < 4 and !client.dead and !client.closing) : (reads += 1) {
            const n = c.read(client.fd, &self.read_buf, self.read_buf.len);
            if (n == 0) return self.dropClient(client);
            if (n < 0) {
                if (errno() == c.EINTR) continue;
                if (errno() == c.EAGAIN) return;
                return self.dropClient(client);
            }
            const got: usize = @intCast(n);
            client.reader.push(self.a, self.read_buf[0..got]) catch return self.dropClient(client);
            while (!client.dead and !client.closing) {
                const frame = (client.reader.next() catch return self.protocolError(client, error.PayloadTooLarge)) orelse break;
                self.handleFrame(client, frame.header, frame.payload) catch |err| return self.protocolError(client, err);
            }
            if (got < self.read_buf.len) return;
        }
    }

    fn protocolError(self: *Owner, client: *Client, err: anyerror) void {
        std.log.warn("session.client.protocol_error connection={s} reason={s}", .{ client.trace_identity.wire().connection, @errorName(err) });
        self.replyError(client, 0, err);
        client.closing = true;
    }

    fn dropClient(self: *Owner, client: *Client) void {
        std.log.info("session.client.end connection={s} reason=TransportClosed", .{client.trace_identity.wire().connection});
        if (client.session) |s| self.detach(client, s);
        client.dead = true;
    }

    fn flushClient(self: *Owner, client: *Client) void {
        while (client.out.len() > 0) {
            const bytes = client.out.slice();
            const n = c.write(client.fd, bytes.ptr, bytes.len);
            if (n < 0) {
                if (errno() == c.EINTR) continue;
                if (errno() == c.EAGAIN) break;
                return self.dropClient(client);
            }
            client.out.consume(@intCast(n));
        }
        if (client.out.len() == 0) {
            client.flush_now = false;
            client.flush_deadline = null;
        }
        if (client.out.len() > client_out_limit) return self.dropClient(client);
        if (client.closing and client.out.len() == 0) self.dropClient(client);
    }

    /// Admission can synchronously detach and clear pane delivery queues.
    fn send(self: *Owner, client: *Client, kind: p.Kind, stream: u32, payload: []const u8) bool {
        if (client.dead) return false;
        if (client.out.len() > client_out_limit - p.header_len or payload.len > client_out_limit - p.header_len - client.out.len()) {
            self.dropClient(client);
            return false;
        }
        client.out.append(self.a, &p.header(kind, stream, payload.len).encode(), client_out_limit) catch {
            self.dropClient(client);
            return false;
        };
        client.out.append(self.a, payload, client_out_limit) catch {
            self.dropClient(client);
            return false;
        };
        if (kind != .output) client.flush_now = true;
        return true;
    }

    fn sendJson(self: *Owner, client: *Client, kind: p.Kind, value: anytype) void {
        const body = p.stringify(self.a, value) catch return self.dropClient(client);
        defer self.a.free(body);
        if (body.len > p.control_limit) return self.replyError(client, 0, error.ReplyTooLarge);
        _ = self.send(client, kind, 0, body);
    }

    fn reply(self: *Owner, client: *Client, value: p.Reply) void {
        self.sendJson(client, .reply, value);
    }

    fn replyError(self: *Owner, client: *Client, id: u64, err: anyerror) void {
        self.reply(client, .{ .id = id, .ok = false, .@"error" = @errorName(err) });
    }

    fn event(self: *Owner, client: *Client, kind: p.EventKind, s: *Session, pane: ?u32) void {
        self.sendJson(client, .event, p.Event{ .event = kind, .session = &s.meta.id, .pane = pane });
    }

    // -- in-place upgrade ----------------------------------------------------

    /// Accepts a probe's build as the in-place upgrade target. Any client of
    /// this socket can already run commands as this user, so the target is
    /// checked for compatibility (same executable the probe runs, same
    /// payload format), not trust.
    fn offerHandoff(self: *Owner, hello: p.Hello) bool {
        if (self.handoff != null) return true;
        if (self.lock_fd < 0 or self.listen_fd < 0 or self.stop != .none or self.sessionsEmpty()) return false;
        if (hello.handoff_format != handoff.format or hello.handoff_ghostty.len == 0) return false;
        if (!std.fs.path.isAbsolute(hello.handoff_path)) return false;
        const own = self.upgrade.build orelse return false;
        if (hello.owner_build.len != own.len or std.mem.eql(u8, hello.owner_build, &own)) return false;
        for ([_]?upgrade.Build{ self.predecessor, self.failed }) |refused| {
            if (refused) |build| if (std.mem.eql(u8, &build, hello.owner_build)) return false;
        }
        const path = self.a.dupeSentinel(u8, hello.handoff_path, 0) catch return false;
        const valid = c.access(path.ptr, c.X_OK) == 0 and if (upgrade.fingerprint(self.io, path)) |build|
            std.mem.eql(u8, &build, hello.owner_build)
        else |_|
            false;
        if (!valid) {
            self.a.free(path);
            return false;
        }
        self.handoff = .{ .path = path, .build = hello.owner_build[0..own.len].*, .binary = std.mem.eql(u8, hello.handoff_ghostty, self.identity) };
        return true;
    }

    fn recentHandoff(self: *const Owner) ?p.HandoffNotice {
        const notice = if (self.handoff_notice) |*n| n else return null;
        if (nowMs() - notice.at > p.handoff_notice_ms) return null;
        return .{ .from = &notice.from, .to = &notice.to, .ok = notice.ok };
    }

    fn canHandoff(self: *const Owner) bool {
        for (self.sessions.items) |s| for (s.panes.items) |pane| {
            // The exec pipe and bytes still held by the filter are not in
            // the terminal snapshot handed to the successor.
            if (pane.launch >= 0 or pane.kitty.hasPending()) return false;
        };
        return true;
    }

    /// Only returns when the exec failed; this build keeps serving and never
    /// retries the same target.
    fn execHandoff(self: *Owner) void {
        const target = self.handoff.?;
        self.handoff = null;
        defer self.a.free(target.path);
        self.handoffTo(target) catch |err| {
            std.log.warn("session handoff to {s} failed: {s}", .{ target.path, @errorName(err) });
            self.failed = target.build;
            if (self.upgrade.build) |own| self.handoff_notice = .{ .at = nowMs(), .from = own, .to = target.build, .ok = false };
        };
    }

    fn handoffTo(self: *Owner, target: Handoff) !void {
        for (self.sessions.items) |s| for (s.panes.items) |pane| flushInput(pane);
        // Best effort: the probe's welcome tells its connector to reconnect.
        // Other clients are closed by the exec and must attach again.
        for (self.clients.items) |client| if (!client.dead) self.flushClient(client);
        var arena_state = std.heap.ArenaAllocator.init(self.a);
        defer arena_state.deinit();
        const arena = arena_state.allocator();
        var keep: std.ArrayList(c_int) = .empty;
        try keep.appendSlice(arena, &.{ self.listen_fd, self.lock_fd });
        if (self.state_fd >= 0) try keep.append(arena, self.state_fd);
        var blobs: std.ArrayList([]const u8) = .empty;
        var sessions: std.ArrayList(handoff.SessionState) = .empty;
        for (self.sessions.items) |s| {
            if (s.meta.ended) continue;
            var panes: std.ArrayList(handoff.PaneState) = .empty;
            for (s.panes.items) |pane| {
                if (pane.removed) continue;
                var bytes: std.ArrayList(u8) = .empty;
                try if (target.binary) pane.vt.snapshot(arena, &bytes) else pane.vt.formatVt(arena, &bytes);
                try blobs.append(arena, bytes.items);
                try panes.append(arena, .{
                    .id = pane.id,
                    .pid = pane.pid,
                    .master = pane.master,
                    .cols = pane.cols,
                    .rows = pane.rows,
                    .spawn = pane.spawn,
                    .close_on_exit = pane.close_on_exit,
                    .status = pane.status,
                    .exit_deadline = pane.exit_deadline,
                    .vt = if (target.binary) .binary else .vt,
                    .foreground = pane.vt.shell_command.value(),
                    .recovered = if (pane.recovered) |saved| .{ .title = saved.title, .cwd = saved.cwd } else null,
                    .program_resume = if (pane.resume_token != null or pane.resume_records.budget != 0) .{
                        .token = if (pane.resume_token) |*token| token else null,
                        .times = if (pane.resume_times.len > 0) pane.resume_times.entries[0..pane.resume_times.len] else null,
                        .records = try pane.resume_records.snapshot(arena),
                        .last_poll = pane.resume_last_poll,
                    } else null,
                    .pending_resume = if (pane.pending_resume) |pending| .{
                        .path = pending.path,
                        .deadline = pending.deadline,
                        .prompts = pane.vt.shell_command.prompts,
                    } else null,
                });
                if (pane.master >= 0) try keep.append(arena, pane.master);
            }
            try sessions.append(arena, .{ .id = &s.meta.id, .creator = s.meta.creator, .next_pane = s.meta.next_pane, .revision = s.meta.revision, .layout = s.meta.layout, .panes = panes.items });
        }
        var doomed: std.ArrayList(handoff.DoomedState) = .empty;
        for (self.doomed.items) |d| try doomed.append(arena, .{ .pid = d.pid, .deadline = d.deadline, .killed = d.killed });
        // The fallback execs this image through an fd, so it still works
        // after a deploy replaced or removed the file.
        const exe = c.open("/proc/self/exe", c.O_RDONLY | c.O_CLOEXEC);
        if (exe < 0) return error.ExePathFailed;
        defer _ = c.close(exe);
        try keep.append(arena, exe);
        const fallback_path = try std.fmt.allocPrint(arena, "/proc/self/fd/{d}", .{exe});
        const json = try p.stringify(arena, handoff.State{
            .listen_fd = self.listen_fd,
            .lock_fd = self.lock_fd,
            .state_fd = if (self.state_fd >= 0) self.state_fd else null,
            .exe_fd = exe,
            .predecessor = self.upgrade.identity(),
            .target = &target.build,
            .sessions = sessions.items,
            .doomed = doomed.items,
        });
        const fd = try handoff.writeFd(try handoff.encode(arena, fallback_path, json, blobs.items));
        defer _ = c.close(fd);
        try keep.append(arena, fd);
        defer for (keep.items) |kept| setCloexec(kept, true) catch {};
        for (keep.items) |kept| try setCloexec(kept, false);
        try execServe(target.path, fd);
    }

    /// Adopts the state a previous build handed off. Validates everything
    /// before taking any fd, and never closes an adopted fd on failure, so
    /// the caller can still pass the payload back to the fallback build.
    pub fn takeover(self: *Owner, fd: c_int) !void {
        const bytes = try handoff.readFd(self.a, fd);
        defer self.a.free(bytes);
        const view = try handoff.parse(bytes);
        const parsed = try std.json.parseFromSlice(handoff.State, self.a, view.json, .{ .ignore_unknown_fields = true });
        defer parsed.deinit();
        const state = parsed.value;
        self.upgrade.build = try upgrade.current(self.a, self.io);
        for ([_]c_int{ state.listen_fd, state.lock_fd, state.exe_fd }) |kept| try checkFd(kept);
        if (state.state_fd) |kept| try checkFd(kept);
        var blobs: handoff.Blobs = .{ .rest = view.blobs };
        errdefer self.abandon();
        for (state.sessions) |saved| {
            const id = try core.reservedId(saved.id);
            try core.checkCollision(self.sessions.items, &id);
            const s = try self.a.create(Session);
            s.* = .{ .meta = .{ .id = id, .next_pane = saved.next_pane, .revision = saved.revision } };
            self.sessions.append(self.a, s) catch |err| {
                self.a.destroy(s);
                return err;
            };
            s.meta.layout = try self.a.dupe(u8, saved.layout);
            s.meta.creator = saved.creator;
            for (saved.panes) |pane| try self.adoptPane(s, pane, try blobs.next());
            if (resumeBudget(s) > resume_records.max_session_bytes) return error.InvalidHandoff;
        }
        try blobs.finish();
        for (state.doomed) |d| try self.doomed.append(self.a, .{ .pid = d.pid, .deadline = d.deadline, .killed = d.killed });
        if (state.predecessor.len == build_len) self.predecessor = state.predecessor[0..build_len].*;
        // Read by the fallback: never hand off to the build that rejected it.
        if (state.target.len == build_len and !std.mem.eql(u8, state.target, self.upgrade.identity()))
            self.failed = state.target[0..build_len].*;
        self.listen_fd = state.listen_fd;
        self.lock_fd = state.lock_fd;
        try setCloexec(self.listen_fd, true);
        try setCloexec(self.lock_fd, true);
        if (state.state_fd) |kept| {
            try setCloexec(kept, true);
            self.state_fd = kept;
        }
        for (self.sessions.items) |s| for (s.panes.items) |pane| if (pane.master >= 0) try setCloexec(pane.master, true);
        _ = c.close(state.exe_fd);
        _ = c.close(fd);
        self.had_client = true;
        var panes: usize = 0;
        for (self.sessions.items) |s| panes += s.panes.items.len;
        const own = self.upgrade.build.?;
        if (self.failed) |*target| {
            self.handoff_notice = .{ .at = nowMs(), .from = own, .to = target.*, .ok = false };
            std.log.warn("session handoff to build {s} failed; resumed with {d} sessions, {d} panes", .{ target[0..12], self.sessions.items.len, panes });
        } else {
            if (self.predecessor) |from| self.handoff_notice = .{ .at = nowMs(), .from = from, .to = own, .ok = true };
            const from: []const u8 = if (self.predecessor) |*b| b[0..12] else "unknown";
            std.log.info("session handoff from build {s} complete: adopted {d} sessions, {d} panes", .{ from, self.sessions.items.len, panes });
        }
    }

    fn adoptPane(self: *Owner, s: *Session, saved: handoff.PaneState, blob: []const u8) !void {
        if ((saved.pid <= 0 and (saved.recovered == null or saved.status == null or saved.master != -1)) or
            saved.cols == 0 or saved.rows == 0) return error.InvalidHandoff;
        if (saved.master >= 0) try checkFd(saved.master);
        if (s.find(saved.id) != null) return error.InvalidHandoff;
        var arena_state = std.heap.ArenaAllocator.init(self.a);
        defer arena_state.deinit();
        const parsed_spawn = try std.json.parseFromSliceLeaky(p.Spawn, arena_state.allocator(), saved.spawn, .{ .ignore_unknown_fields = true });
        const spawn = try self.serializeSpawn(parsed_spawn);
        errdefer self.a.free(spawn);
        // A screen that cannot be restored starts blank; the process lives on.
        const vt = Vt.adopt(self.a, blob, saved.vt == .binary, saved.cols, saved.rows, self.scrollback_bytes) catch
            try Vt.create(self.a, saved.cols, saved.rows, self.scrollback_bytes);
        errdefer vt.destroy();
        try vt.shell_command.set(saved.foreground);
        const pane = try self.a.create(Pane);
        errdefer self.a.destroy(pane);
        try s.panes.ensureUnusedCapacity(self.a, 1);
        var records: resume_records.Set = .{};
        errdefer records.deinit(self.a);
        var token: ?resume_protocol.Token = null;
        var times: resume_protocol.Times = .{};
        if (saved.program_resume) |incoming| {
            if (incoming.token) |bytes| {
                if (!resumeAllowed(parsed_spawn) or !resume_protocol.validToken(bytes)) return error.InvalidHandoff;
                var copy: resume_protocol.Token = undefined;
                @memcpy(copy[0..resume_protocol.token_len], bytes);
                copy[resume_protocol.token_len] = 0;
                token = copy;
                _ = try vt.enableResumeReports();
            }
            if (incoming.times) |entries| {
                if (token == null or entries.len > times.entries.len) return error.InvalidHandoff;
                for (entries) |entry| {
                    if (entry.pid <= 0 or entry.time <= 0 or times.last(entry.pid) != null) return error.InvalidHandoff;
                    times.entries[times.len] = entry;
                    times.len += 1;
                }
            }
            try records.load(self.a, incoming.records orelse &.{}, nowMs(), realMs());
        }
        const recovered: @FieldType(Pane, "recovered") = if (saved.recovered) |metadata| blk: {
            const title = try self.a.dupe(u8, metadata.title);
            errdefer self.a.free(title);
            break :blk .{ .title = title, .cwd = try self.a.dupe(u8, metadata.cwd) };
        } else null;
        errdefer if (recovered) |metadata| {
            self.a.free(metadata.title);
            self.a.free(metadata.cwd);
        };
        const pending: ?resume_exec.Pending = if (saved.pending_resume) |raw| blk: {
            const state_dir = try stateDir(self.a);
            defer self.a.free(state_dir);
            const resume_dir = try resumeDirPath(self.a, state_dir);
            defer self.a.free(resume_dir);
            if (!resume_exec.validPath(resume_dir, raw.path)) return error.InvalidHandoff;
            vt.shell_command.prompts = raw.prompts;
            break :blk .{ .path = try self.a.dupeSentinel(u8, raw.path, 0), .deadline = @min(raw.deadline, nowMs() + resume_exec.timeout_ms) };
        } else null;
        pane.* = .{
            .id = saved.id,
            .pid = saved.pid,
            .master = saved.master,
            .launch = -1,
            .vt = vt,
            .cols = saved.cols,
            .rows = saved.rows,
            .spawn = spawn,
            .recovered = recovered,
            .resume_token = token,
            .resume_times = times,
            .resume_records = records,
            .resume_last_poll = if (saved.program_resume) |incoming| @min(incoming.last_poll, nowMs()) else 0,
            .pending_resume = pending,
            .close_on_exit = saved.close_on_exit,
            .status = saved.status,
            .exit_deadline = saved.exit_deadline,
        };
        s.panes.appendAssumeCapacity(pane);
    }

    /// Frees a partial takeover without closing any inherited fd.
    fn abandon(self: *Owner) void {
        for (self.sessions.items) |s| {
            for (s.panes.items) |pane| {
                pane.master = -1;
                if (pane.pending_resume) |pending| _ = pending.dispose(self.a, false);
                pane.pending_resume = null;
                self.freePane(pane);
            }
            s.panes.deinit(self.a);
            s.meta.deinit(self.a);
            self.a.destroy(s);
        }
        self.sessions.clearRetainingCapacity();
        self.doomed.clearRetainingCapacity();
        self.predecessor = null;
        self.failed = null;
    }

    fn sessionsEmpty(self: *const Owner) bool {
        for (self.sessions.items) |s| if (!s.meta.ended) return false;
        return true;
    }

    fn handleFrame(self: *Owner, client: *Client, h: p.Header, payload: []const u8) !void {
        const kind = try p.validate(h, .to_owner);
        if (!client.hello and kind != .hello) return error.ExpectedHello;
        switch (kind) {
            .hello => {
                if (client.hello) return error.DuplicateHello;
                const hello = try p.parse(p.Hello, self.a, payload);
                defer hello.deinit();
                if (!std.mem.eql(u8, hello.value.protocol, p.protocol) or hello.value.version != p.version) return error.ProtocolMismatch;
                if (hello.value.owner_probe and !self.offerHandoff(hello.value)) self.upgrade.observe(hello.value.owner_build);
                if (hello.value.owner_drain) self.upgrade.pending = true;
                client.drain_holder = hello.value.owner_drain;
                client.hello = !hello.value.owner_probe;
                client.binary = std.mem.eql(u8, hello.value.ghostty, self.identity);
                client.foreground_events = hello.value.foreground_events;
                client.window = p.negotiatedWindow(hello.value.window);
                client.resume_record_events = hello.value.resume_record_events;
                client.resume_record_metadata = hello.value.resume_record_metadata orelse false;
                client.trace_identity = trace.Identity.capture(hello.value.trace);
                const identity = client.trace_identity.wire();
                std.log.info("session.client.hello instance={s} build={s} connection={s} role={s} pid={d} probe={any}", .{ identity.instance, identity.build, identity.connection, identity.role, identity.pid, hello.value.owner_probe });
                // Let clients connect while a deferred handoff waits for
                // output credit or for more bytes from a pane.
                const handing_off = hello.value.owner_probe and self.handoff != null and self.canHandoff();
                self.sendJson(client, .welcome, p.Welcome{ .ghostty = self.identity, .snapshot = if (client.binary) .binary else .vt, .owner_pid = c.getpid(), .host = self.host, .features = &p.posix_owner_features, .owner_build = self.upgrade.identity(), .retiring = handing_off or self.upgrade.ready(self.sessionsEmpty()), .handoff = self.recentHandoff(), .window = if (hello.value.window != 0) client.window else 0 });
            },
            .request => {
                const parsed = try p.parse(p.Request, self.a, payload);
                defer parsed.deinit();
                if (self.upgrade.ready(self.sessionsEmpty())) {
                    self.replyError(client, parsed.value.id, error.OwnerRetiring);
                    self.stop = .retire;
                    return;
                }
                self.handleRequest(client, parsed.value) catch |err| self.replyError(client, parsed.value.id, err);
            },
            .input => {
                const pane = self.attachedPane(client, h.stream) orelse return;
                if (pane.master < 0 or pane.status != null) return;
                if (pane.input.len() + payload.len > input_limit) return;
                try pane.input.append(self.a, payload, input_limit);
            },
            .resize => {
                const size = try p.decodeResize(payload);
                const s = client.session orelse return;
                const pane = self.attachedPane(client, h.stream) orelse return;
                try self.resizePane(pane, size);
                self.markStateDirty(s);
            },
            .credit => {
                const grant = try p.decodeCreditLimit(payload, client.window);
                const s = client.session orelse return;
                const pane = s.find(h.stream) orelse return;
                pane.stream.grant(grant);
                self.flushPane(s, pane);
            },
            else => unreachable,
        }
    }

    fn attachedPane(_: *Owner, client: *Client, id: u32) ?*Pane {
        const s = client.session orelse return null;
        return s.find(id);
    }

    fn handleRequest(self: *Owner, client: *Client, req: p.Request) !void {
        if (self.stop == .kill) return error.OwnerStopping;
        if (req.resume_approvals != null and req.op != .recover) return error.InvalidResumeApproval;
        if (req.op == .attach or req.op == .create or req.op == .recover) {
            client.attach_intent = req.attach_intent;
            std.log.info("session.request.received connection={s} request={d} op={s} session={s} intent={s}", .{ client.trace_identity.wire().connection, req.id, @tagName(req.op), trace.token(req.session orelse ""), @tagName(req.attach_intent) });
        }
        var arena_state = std.heap.ArenaAllocator.init(self.a);
        defer arena_state.deinit();
        const arena = arena_state.allocator();
        if (client.session) |session| if (session.meta.offer != null) switch (req.op) {
            .spawn, .close, .layout, .respawn, .transfer_offer => return error.SessionBusy,
            else => {},
        };
        switch (req.op) {
            .transfer_offer => {
                const source = client.session orelse return error.NotAttached;
                const offer = try core.TransferOffer.init(&source.meta, req);
                const destination = self.findSession(&offer.destination) orelse return error.SessionNotFound;
                if (destination.client == null or destination.meta.offer != null) return error.NotAttached;
                for (offer.panes[0..offer.count]) |id| _ = source.find(id) orelse return error.PaneNotFound;
                source.meta.offer = offer;
                self.reply(client, .{ .id = req.id, .revision = source.meta.revision });
            },
            .transfer_cancel => {
                const source = client.session orelse return error.NotAttached;
                if (source.meta.offer) |offer| {
                    if (!std.mem.eql(u8, req.transfer_token orelse "", &offer.token)) return error.InvalidTransfer;
                    source.meta.offer = null;
                }
                self.reply(client, .{ .id = req.id });
                for (source.panes.items) |pane| if (!pane.removed) self.flushPane(source, pane);
            },
            .transfer => try self.transferTab(client, req),
            .hold_wsl => return error.Unsupported,
            .list => {
                self.expireRecovery();
                var list: std.ArrayList(p.SessionInfo) = .empty;
                for (self.sessions.items) |s| if (!s.meta.ended) try list.append(arena, try self.info(arena, s, null));
                for (self.recoverable[0..self.recoverable_len]) |*entry| {
                    if (self.findSession(&entry.id) != null) continue;
                    try list.append(arena, .{ .id = &entry.id, .revision = entry.revision, .attached = false, .state = "recoverable" });
                }
                self.reply(client, .{ .id = req.id, .sessions = list.items });
            },
            .create => {
                const s = try self.createSession(req.create_id);
                s.meta.creator = client.trace_identity;
                std.log.info("session.created session={s} creator={s} creator_build={s} connection={s}", .{ &s.meta.id, s.meta.creator.wire().instance, s.meta.creator.wire().build, s.meta.creator.wire().connection });
                errdefer self.endSession(s, .preserve);
                // Copy layout before fork: allocation failure must not launch
                // a process whose create request is then rejected.
                if (req.layout) |layout| try s.meta.setInitialLayout(self.a, layout);
                _ = try self.spawnPane(s, req.spawn orelse .{}, false);
                self.attach(client, s, req.id, &.{}, null);
            },
            .attach => {
                const s = self.findSession(req.session orelse return error.MissingSession) orelse return error.SessionNotFound;
                self.attach(client, s, req.id, req.panes, null);
            },
            .recover => {
                const approvals = req.resume_approvals orelse &.{};
                const s = try self.recoverSession(arena, req.session orelse return error.MissingSession, approvals);
                s.meta.creator = client.trace_identity;
                self.attach(client, s, req.id, req.panes, approvals);
            },
            .resume_candidates => {
                const candidates = try self.resumeCandidates(arena, req.session orelse return error.MissingSession);
                self.reply(client, .{
                    .id = req.id,
                    .resume_candidates = candidates,
                    .resume_home = if (c.getenv("HOME")) |home| std.mem.sliceTo(home, 0) else null,
                    .resume_root = c.geteuid() == 0,
                });
            },
            .resume_inspect => {
                const s = self.findSession(req.session orelse return error.MissingSession) orelse return error.SessionNotFound;
                const pane = s.find(req.pane orelse return error.InvalidPane) orelse return error.PaneNotFound;
                const record = latestResumeRecord(pane);
                self.reply(client, .{ .id = req.id, .resume_inspection = if (record) |value| .{
                    .program = value.program,
                    .argv = value.argv,
                    .cwd = value.cwd,
                    .time = value.time,
                } else null });
            },
            .detach => {
                if (client.session) |s| self.detach(client, s);
                self.reply(client, .{ .id = req.id });
            },
            .kill => {
                if (req.session) |id| {
                    if (self.findSession(id)) |s| {
                        self.endSession(s, .discard);
                    } else {
                        const index = self.recoveryIndex(id) orelse return error.SessionNotFound;
                        try recovery.remove(self.state_fd, self.recoverable[index].id);
                        self.forgetRecovery(index);
                    }
                } else self.endSession(client.session orelse return error.NotAttached, .discard);
                self.reply(client, .{ .id = req.id });
            },
            .spawn => {
                const s = client.session orelse return error.NotAttached;
                const pane = try self.spawnPane(s, req.spawn orelse .{}, true);
                pane.stream.setWindow(client.window);
                self.reply(client, .{ .id = req.id, .pane = pane.id, .revision = s.meta.revision, .close_on_exit = pane.close_on_exit });
            },
            .close => {
                const s = client.session orelse return error.NotAttached;
                const pane = s.find(req.pane orelse return error.MissingPane) orelse return error.PaneNotFound;
                const revision = try s.meta.prepareMembershipChange();
                self.closePane(s, pane);
                s.meta.revision = revision;
                self.reply(client, .{ .id = req.id, .revision = s.meta.revision });
                if (livePanes(s) == 0) self.endSession(s, .discard) else self.saveState(s);
            },
            .layout => {
                const s = client.session orelse return error.NotAttached;
                s.meta.replaceLayout(self.a, req.revision, req.layout orelse "") catch |err| {
                    if (err != error.RevisionConflict) return err;
                    self.reply(client, .{ .id = req.id, .ok = false, .@"error" = "RevisionConflict", .revision = s.meta.revision });
                    return;
                };
                self.reply(client, .{ .id = req.id, .revision = s.meta.revision });
                self.saveState(s);
            },
            .respawn => {
                const s = client.session orelse return error.NotAttached;
                const pane = s.find(req.pane orelse return error.MissingPane) orelse return error.PaneNotFound;
                try self.respawnPane(s, pane, null);
                self.reply(client, .{ .id = req.id, .pane = pane.id, .close_on_exit = pane.close_on_exit });
            },
            .kill_server => {
                for (self.sessions.items) |s| self.endSession(s, .discard);
                for (self.recoverable[0..self.recoverable_len]) |entry| recovery.remove(self.state_fd, entry.id) catch {};
                self.recoverable_len = 0;
                self.reply(client, .{ .id = req.id });
                self.stop = .kill;
            },
        }
    }

    fn info(self: *Owner, arena: std.mem.Allocator, s: *Session, approvals: ?[]const p.ResumeApproval) !p.SessionInfo {
        _ = self;
        var panes: std.ArrayList(p.PaneInfo) = .empty;
        for (s.panes.items) |pane| if (!pane.removed) try panes.append(arena, .{
            .id = pane.id,
            .cols = pane.cols,
            .rows = pane.rows,
            .title = if (pane.recovered) |saved| saved.title else try pane.vt.title(arena),
            .cwd = try paneCwd(arena, pane),
            .foreground_process = if (pane.status == null) pane.vt.shell_command.value() else "",
            .exit = pane.status,
            .close_on_exit = pane.recovered == null and pane.close_on_exit,
            .recovered = if (pane.recovered != null) true else null,
            .resume_outcome = if (approvals) |approved| recoveryOutcome(pane, approved) else null,
        });
        return .{ .id = &s.meta.id, .attached = s.client != null, .revision = s.meta.revision, .layout = s.meta.layout, .panes = panes.items };
    }

    fn recoveryOutcome(pane: *const Pane, approvals: []const p.ResumeApproval) p.ResumeOutcome {
        if (pane.pending_resume != null) return .launch_queued;
        for (approvals) |approval| if (approval.pane == pane.id) return .launch_failed;
        if (pane.recovered == null) return .shell_queued;
        return .placeholder;
    }

    fn transferTab(self: *Owner, client: *Client, request: p.Request) !void {
        const destination = client.session orelse return error.NotAttached;
        const source = self.findSession(request.transfer_session orelse return error.MissingSession) orelse return error.SessionNotFound;
        if (source.client == null or source == destination) return error.NotAttached;
        const plan = try core.TransferPlan.prepare(&source.meta, &destination.meta, request);
        if (livePanes(destination) + plan.count > 1024) return error.ResourceExhausted;
        var panes: [64]*Pane = undefined;
        for (plan.mappings[0..plan.count], 0..) |mapping, i| panes[i] = source.find(mapping.from) orelse return error.PaneNotFound;
        var record_budget = resumeBudget(destination);
        for (panes[0..plan.count]) |pane| record_budget += pane.resume_records.budget;
        if (record_budget > resume_records.max_session_bytes) return error.ResourceExhausted;
        try destination.panes.ensureUnusedCapacity(self.a, plan.count);
        // Encode before committing. A failed send after commit is uncertain,
        // not a rejected operation that the client may safely retry.
        const bytes = try p.stringify(self.a, p.Reply{ .id = request.id, .revision = plan.destination_revision, .source_revision = plan.source_revision, .transferred = plan.mappings[0..plan.count] });
        defer self.a.free(bytes);
        for (panes[0..plan.count], plan.mappings[0..plan.count]) |pane, mapping| {
            for (source.panes.items, 0..) |candidate, i| if (candidate == pane) {
                _ = source.panes.orderedRemove(i);
                break;
            };
            pane.id = mapping.to;
            pane.stream.detach();
            pane.stream.attachWindow(client.window);
            destination.panes.appendAssumeCapacity(pane);
        }
        plan.commit(&source.meta, &destination.meta);
        if (!self.send(client, .reply, 0, bytes)) client.dead = true;
        if (livePanes(source) == 0) {
            self.endSession(source, .discard);
        } else {
            self.saveState(source);
            for (source.panes.items) |pane| if (!pane.removed) self.flushPane(source, pane);
        }
        self.saveState(destination);
    }

    /// Attach with take-over: the reply carries the session, then each pane
    /// gets a snapshot (see `serveSnapshots`) and live output resumes.
    fn attach(self: *Owner, client: *Client, s: *Session, id: u64, sizes: []const p.PaneSize, approvals: ?[]const p.ResumeApproval) void {
        s.meta.offer = null;
        if (client.session) |old| if (old != s) self.detach(client, old);
        if (attachment.link(client, s)) |other| {
            const owner_identity = trace.Identity.local("owner");
            const value = trace.takeover(&s.meta.creator, &other.trace_identity, &client.trace_identity, &owner_identity, client.attach_intent, id);
            trace.logTakeover(&s.meta.id, value);
            self.sendJson(other, .event, p.Event{ .event = .taken, .session = &s.meta.id, .takeover = value });
        }
        for (sizes) |size| if (s.find(size.pane)) |pane| {
            if (size.cols > 0 and size.rows > 0) self.resizePane(pane, .{ .cols = size.cols, .rows = size.rows }) catch {};
        };
        var arena_state = std.heap.ArenaAllocator.init(self.a);
        defer arena_state.deinit();
        // Existing edge: metadata OOM can reject after spawn/takeover. Keep
        // this ordering here; transactional attachment admission is separate.
        const session_info = self.info(arena_state.allocator(), s, approvals) catch return self.replyError(client, id, error.OutOfMemory);
        self.reply(client, .{ .id = id, .session = session_info });
        if (client.dead) return;
        for (s.panes.items) |pane| if (!pane.removed) {
            pane.stream.attachWindow(client.window);
        };
        self.serveSnapshots(client);
        self.saveState(s);
    }

    fn detach(self: *Owner, client: *Client, s: *Session) void {
        if (!attachment.unlink(client, s)) return;
        s.meta.offer = null;
        std.log.info("session.detached session={s} connection={s}", .{ &s.meta.id, client.trace_identity.wire().connection });
        for (s.panes.items) |pane| pane.stream.detach();
        self.saveState(s);
    }

    /// Encodes pending snapshots while the client keeps up. The snapshot is
    /// taken from the VT at send time, so bytes read while it was pending
    /// are already in it and are not streamed. Single-threaded, so no PTY
    /// bytes can slip in between snapshot and stream.
    fn serveSnapshots(self: *Owner, client: *Client) void {
        const s = client.session orelse return;
        if (s.meta.offer != null) return;
        for (s.panes.items) |pane| {
            if (client.dead or client.out.len() >= snapshot_queue_low) return;
            if (pane.removed or !pane.stream.startSnapshot()) continue;
            self.sendSnapshot(client, pane);
            if (client.dead) return;
            self.emitResumeRecord(s, pane, .{ .action = .sync });
            if (client.dead) return;
            self.flushPane(s, pane);
        }
    }

    fn sendSnapshot(self: *Owner, client: *Client, pane: *Pane) void {
        var bytes: std.ArrayList(u8) = .empty;
        defer bytes.deinit(self.a);
        const result = if (client.binary) pane.vt.snapshot(self.a, &bytes) else pane.vt.formatVt(self.a, &bytes);
        // An encode failure still ends the snapshot; the client starts blank.
        if (result) |_| {
            var offset: usize = 0;
            while (offset < bytes.items.len) {
                const n = @min(p.max_data, bytes.items.len - offset);
                if (!self.send(client, .snapshot, pane.id, bytes.items[offset..][0..n])) return;
                offset += n;
            }
        } else |_| bytes.clearRetainingCapacity();
        if (!self.send(client, .snapshot_end, pane.id, "")) return;
        if (!client.foreground_events) return;
        // HTP events swallowed by the snapshot must not leave stale foreground
        // state. Sync only the value, not command-start/completion side effects.
        const state = p.stringify(self.a, .{
            .kind = "event",
            .name = "session_foreground_process",
            .payload = .{ .command = if (pane.status == null) pane.vt.shell_command.value() else "" },
        }) catch {
            self.dropClient(client);
            return;
        };
        defer self.a.free(state);
        const framed = std.fmt.allocPrint(self.a, "\x1b]1337;Hollow;{s}\x1b\\", .{state}) catch {
            self.dropClient(client);
            return;
        };
        defer self.a.free(framed);
        pane.stream.unsent.append(self.a, framed, p.resync_limit) catch {
            self.dropClient(client);
        };
    }

    // -- sessions and panes -----------------------------------------------

    fn findSession(self: *Owner, id: []const u8) ?*Session {
        return core.findSession(self.sessions.items, id);
    }

    fn recoveryIndex(self: *Owner, id: []const u8) ?usize {
        for (self.recoverable[0..self.recoverable_len], 0..) |entry, i| {
            if (std.mem.eql(u8, &entry.id, id)) return i;
        }
        return null;
    }

    fn forgetRecovery(self: *Owner, index: usize) void {
        self.recoverable_len -= 1;
        self.recoverable[index] = self.recoverable[self.recoverable_len];
    }

    fn expireRecovery(self: *Owner) void {
        const now = c.time(null);
        var i: usize = 0;
        while (i < self.recoverable_len) {
            const entry = self.recoverable[i];
            if (entry.expires <= now) {
                recovery.remove(self.state_fd, entry.id) catch {};
                self.forgetRecovery(i);
            } else i += 1;
        }
    }

    fn loadRecoverable(self: *Owner, arena: std.mem.Allocator, index: usize) !recovery.State {
        const entry = self.recoverable[index];
        return recovery.read(arena, self.state_fd, entry.id, null) catch |err| {
            if (err == error.StateExpired or err == error.InvalidState) {
                recovery.remove(self.state_fd, entry.id) catch {};
                self.forgetRecovery(index);
                std.log.warn("session recovery: skipped {s}: {s}", .{ &entry.id, @errorName(err) });
                return error.SessionNotFound;
            }
            return err;
        };
    }

    fn candidateIndex(spawn: p.Spawn, metadata: recovery.Pane, saved_at: ?i64) ?usize {
        if (!resumeAllowed(spawn) or !pty.isResumeShell(spawn)) return null;
        return resume_exec.choose(metadata.resume_records orelse return null, c.geteuid(), saved_at);
    }

    fn resumeCandidates(self: *Owner, arena: std.mem.Allocator, id: []const u8) ![]p.ResumeCandidate {
        const saved = try self.loadRecoverable(arena, self.recoveryIndex(id) orelse return error.SessionNotFound);
        if (self.resume_dir == null) return arena.alloc(p.ResumeCandidate, 0);
        var out: std.ArrayList(p.ResumeCandidate) = .empty;
        for (saved.panes) |metadata| {
            const spawn = try std.json.parseFromSliceLeaky(p.Spawn, arena, metadata.spawn, .{ .ignore_unknown_fields = true });
            const selected = candidateIndex(spawn, metadata, saved.saved_at) orelse continue;
            const record = metadata.resume_records.?[selected];
            const key = try resume_exec.fingerprint(arena, record);
            var canonical_args: std.ArrayList(u16) = .empty;
            for (record.argv[1..], 2..) |arg, index| {
                if (resume_exec.isCanonicalAbsolute(arg)) try canonical_args.append(arena, @intCast(index));
            }
            try out.append(arena, .{
                .pane = metadata.id,
                .record = try arena.dupe(u8, &key),
                .argv = record.argv,
                .program = record.program,
                .cwd = record.cwd,
                .time = record.time,
                .canonical_cwd = if (resume_exec.isCanonicalAbsolute(record.cwd)) record.cwd else null,
                .canonical_args = canonical_args.items,
            });
        }
        return out.items;
    }

    fn recoverSession(self: *Owner, arena: std.mem.Allocator, id: []const u8, approvals: []const p.ResumeApproval) !*Session {
        const index = self.recoveryIndex(id) orelse return error.SessionNotFound;
        const saved = try self.loadRecoverable(arena, index);
        if (approvals.len > saved.panes.len) return error.InvalidResumeApproval;
        if (approvals.len != 0 and self.resume_dir == null) return error.ResumeDirectoryUnavailable;
        const s = try self.allocSession(self.recoverable[index].id);
        errdefer self.endSession(s, .preserve);
        try s.meta.setInitialLayout(self.a, saved.layout);
        s.meta.revision = saved.revision;
        s.meta.next_pane = saved.next_pane orelse 1;
        const Launch = struct { pane: *Pane, argv: []const []const u8, cwd: []const u8 };
        var launches: std.ArrayList(Launch) = .empty;
        var shells: std.ArrayList(*Pane) = .empty;
        for (saved.panes) |metadata| {
            const spawn = try std.json.parseFromSliceLeaky(p.Spawn, arena, metadata.spawn, .{ .ignore_unknown_fields = true });
            const cols = metadata.cols orelse spawn.cols;
            const rows = metadata.rows orelse spawn.rows;
            const vt = try Vt.create(self.a, cols, rows, self.scrollback_bytes);
            errdefer vt.destroy();
            const spawn_json = try self.serializeSpawn(spawn);
            errdefer self.a.free(spawn_json);
            const cwd = try self.a.dupe(u8, metadata.cwd);
            errdefer self.a.free(cwd);
            const title = try self.a.dupe(u8, metadata.title);
            errdefer self.a.free(title);
            const pane = try self.a.create(Pane);
            errdefer self.a.destroy(pane);
            try s.panes.ensureUnusedCapacity(self.a, 1);
            var records: resume_records.Set = .{};
            errdefer records.deinit(self.a);
            try records.load(self.a, metadata.resume_records orelse &.{}, nowMs(), realMs());
            const previous_launch_count = launches.items.len;
            for (approvals) |approval| {
                if (approval.pane != metadata.id) continue;
                const selected = candidateIndex(spawn, metadata, saved.saved_at) orelse return error.InvalidResumeApproval;
                const record = &records.values.items[selected].data;
                if (record.attempted) return error.InvalidResumeApproval; // Duplicate approval.
                const key = try resume_exec.fingerprint(arena, record.*);
                if (!std.mem.eql(u8, &key, approval.record) or !resume_exec.approved(record.argv, approval.argv))
                    return error.InvalidResumeApproval;
                record.attempted = true;
                try launches.append(arena, .{ .pane = pane, .argv = approval.argv, .cwd = metadata.resume_records.?[selected].cwd });
            }
            if (launches.items.len == previous_launch_count and
                (metadata.exit == null or metadata.exit == p.restarted_exit) and
                @import("pty_protocol.zig").isInteractiveShellSpawn(spawn))
            {
                try shells.append(arena, pane);
            }
            pane.* = .{
                .id = metadata.id,
                .pid = -1,
                .master = -1,
                .launch = -1,
                .vt = vt,
                .cols = cols,
                .rows = rows,
                .spawn = spawn_json,
                .recovered = .{ .title = title, .cwd = cwd },
                .resume_records = records,
                .status = metadata.exit orelse p.restarted_exit,
                .close_on_exit = @import("pty_protocol.zig").sessionCloseOnExit(spawn),
            };
            s.panes.appendAssumeCapacity(pane);
            s.meta.next_pane = @max(s.meta.next_pane, @as(u64, pane.id) + 1);
        }
        if (launches.items.len != approvals.len) return error.InvalidResumeApproval;
        // Approved panes serialize as launch_failed here, the same width as
        // launch_queued once the owner has started their shells.
        var session_info = try self.info(arena, s, approvals);
        session_info.attached = true;
        const reply_bytes = try p.stringify(arena, p.Reply{ .id = std.math.maxInt(u64), .session = session_info });
        if (reply_bytes.len > p.control_limit) return error.PayloadTooLarge;
        // Commit the attempts before creating a file any shell could consume.
        // A crash at any later point cannot run the same record again.
        try self.writeState(s);
        self.forgetRecovery(index);
        for (launches.items) |launch| {
            self.launchResume(s, launch.pane, launch.argv, launch.cwd) catch |err| {
                std.log.debug("session resume launch failed: {s}", .{@errorName(err)});
                launch.pane.vt.write("\r\n[hollow] Could not start program resume.\r\n");
            };
        }
        for (shells.items) |pane| {
            self.respawnPane(s, pane, null) catch |err| {
                std.log.debug("session recovery shell launch failed: {s}", .{@errorName(err)});
                pane.vt.write("\r\n[hollow] Could not restart the saved shell.\r\n");
            };
        }
        return s;
    }

    fn launchResume(self: *Owner, s: *Session, pane: *Pane, argv: []const []const u8, cwd: []const u8) !void {
        var random: [16]u8 = undefined;
        try fillRandom(&random);
        const pending = try resume_exec.writeArgv(self.a, self.resume_dir.?, random, argv, nowMs());
        errdefer _ = pending.dispose(self.a, true);
        if (!resume_exec.directoryExists(cwd)) return error.ResumeDirectoryMissing;
        try self.respawnPane(s, pane, .{ .cwd = cwd, .path = pending.path });
        pane.pending_resume = pending;
    }

    fn createSession(self: *Owner, reserved: ?[]const u8) !*Session {
        const id: [32]u8 = if (reserved) |value| try core.reservedId(value) else blk: {
            var random: [16]u8 = undefined;
            try fillRandom(&random);
            break :blk core.randomId(random);
        };
        if (self.recoveryIndex(&id) != null) return error.SessionExists;
        if (self.state_fd >= 0 and c.faccessat(self.state_fd, &recovery.filename(id), c.F_OK, c.AT_SYMLINK_NOFOLLOW) == 0)
            return error.SessionExists;
        return self.allocSession(id);
    }

    fn allocSession(self: *Owner, id: [32]u8) !*Session {
        // Ended entries reserve identity only until collect removes them.
        try core.checkCollision(self.sessions.items, &id);
        const s = try self.a.create(Session);
        errdefer self.a.destroy(s);
        s.* = .{ .meta = .{ .id = id } };
        try self.sessions.append(self.a, s);
        return s;
    }

    fn spawnPane(self: *Owner, s: *Session, spawn: p.Spawn, membership_change: bool) !*Pane {
        const prepared = try s.meta.preparePane(membership_change);
        if (spawn.cols == 0 or spawn.rows == 0) return error.InvalidSize;
        try pty.validateSpawn(spawn);
        const spawn_json = try self.serializeSpawn(spawn);
        errdefer self.a.free(spawn_json);
        const vt = try Vt.create(self.a, spawn.cols, spawn.rows, self.scrollback_bytes);
        errdefer vt.destroy();
        if (spawn.cell_size) |cell_size| try vt.resize(.{ .cols = spawn.cols, .rows = spawn.rows, .cell_size = cell_size });
        const pane = try self.a.create(Pane);
        errdefer self.a.destroy(pane);
        try s.panes.ensureUnusedCapacity(self.a, 1);
        const token = try newResumeToken(vt, spawn);
        const child = try self.forkChild(spawn, spawn.cols, spawn.rows, spawn.cell_size, token, null);
        pane.* = .{ .id = prepared.id, .pid = child.pid, .master = child.master, .launch = child.launch, .vt = vt, .cols = spawn.cols, .rows = spawn.rows, .cell_size = spawn.cell_size, .spawn = spawn_json, .close_on_exit = @import("pty_protocol.zig").sessionCloseOnExit(spawn), .resume_token = token };
        s.panes.appendAssumeCapacity(pane);
        prepared.commit(&s.meta);
        self.saveState(s);
        return pane;
    }

    /// Restarts an exited pane from its saved spawn at its current size. The
    /// VT, scrollback, and output credit carry over: the new process writes
    /// below the old screen.
    const ResumeLaunch = struct { cwd: []const u8, path: [:0]const u8 };

    fn respawnPane(self: *Owner, s: *Session, pane: *Pane, launch: ?ResumeLaunch) !void {
        if (pane.status == null) return error.PaneAlive;
        var arena_state = std.heap.ArenaAllocator.init(self.a);
        defer arena_state.deinit();
        var spawn = try std.json.parseFromSliceLeaky(p.Spawn, arena_state.allocator(), pane.spawn, .{ .ignore_unknown_fields = true });
        const new_spawn = if (pane.recovered) |saved| blk: {
            const cwd = if (launch) |value| value.cwd else saved.cwd;
            if (cwd.len == 0) break :blk null;
            spawn.cwd = cwd;
            if (cwd[0] == '/') spawn.path_style = .posix;
            break :blk try self.serializeSpawn(spawn);
        } else null;
        errdefer if (new_spawn) |json| self.a.free(json);
        const token = try newResumeToken(pane.vt, spawn);
        const child = try self.forkChild(spawn, pane.cols, pane.rows, pane.cell_size, token, if (launch) |value| value.path else null);
        if (new_spawn) |json| {
            self.a.free(pane.spawn);
            pane.spawn = json;
        }
        self.clearRecovered(pane);
        self.clearPendingResume(pane);
        // Late output of the old process (already reported dead) is dropped.
        if (pane.master >= 0) _ = c.close(pane.master);
        if (pane.launch >= 0) _ = c.close(pane.launch);
        pane.input.clear();
        pane.kitty.reset();
        pane.stream.respawn();
        pane.pid = child.pid;
        pane.master = child.master;
        pane.launch = child.launch;
        pane.status = null;
        pane.resume_token = token;
        pane.resume_times = .{};
        pane.resume_records.deinit(self.a);
        if (pane.vt.resume_inbox) |inbox| inbox.* = .{};
        pane.vt.shell_command = .{};
        pane.exit_deadline = 0;
        self.saveState(s);
        self.emitResumeRecord(s, pane, .{ .action = .sync });
    }

    fn serializeSpawn(self: *Owner, spawn: p.Spawn) ![]u8 {
        // Do not preserve a stale or client-supplied token in spawn JSON.
        for (spawn.env) |entry| {
            if (!pty.isResumeEnv(entry.key)) continue;
            var env_vars: std.ArrayList(@import("pty_protocol.zig").EnvVar) = .empty;
            defer env_vars.deinit(self.a);
            for (spawn.env) |var_entry| {
                if (!pty.isResumeEnv(var_entry.key)) try env_vars.append(self.a, var_entry);
            }
            var clean = spawn;
            clean.env = env_vars.items;
            return p.stringify(self.a, clean);
        }
        return p.stringify(self.a, spawn);
    }

    fn resumeAllowed(spawn: p.Spawn) bool {
        const uid = c.geteuid();
        return spawn.resume_enabled and uid == c.getuid() and (uid != 0 or spawn.resume_allow_root);
    }

    fn newResumeToken(vt: *Vt, spawn: p.Spawn) !?resume_protocol.Token {
        if (!resumeAllowed(spawn)) return null;
        var random: [32]u8 = undefined;
        try fillRandom(&random);
        _ = try vt.enableResumeReports();
        return resume_protocol.encodeToken(random);
    }

    const Child = struct { pid: c.pid_t, master: c_int, launch: c_int };

    fn forkChild(self: *Owner, spawn: p.Spawn, cols: u16, rows: u16, cell_size: ?p.CellSize, token: ?resume_protocol.Token, resume_path: ?[:0]const u8) !Child {
        var launch: [2]c_int = undefined;
        if (c.pipe2(&launch, c.O_CLOEXEC | c.O_NONBLOCK) != 0) return error.PipeFailed;
        errdefer _ = c.close(launch[0]);
        defer _ = c.close(launch[1]);
        var size = std.mem.zeroes(c.struct_winsize);
        size.ws_col = cols;
        size.ws_row = rows;
        pty.setPixels(&size, cell_size);
        var master: c_int = -1;
        const pid = c.forkpty(&master, null, null, &size);
        if (pid < 0) return error.ForkFailed;
        if (pid == 0) {
            // Keep only PTY stdio and the exec-status pipe; this closes the
            // listener, other panes' masters, and client sockets. No
            // parent-death signal: panes must outlive clients (and survive an
            // owner crash as orphans rather than die with it).
            if (launch[1] != 3 and c.dup3(launch[1], 3, c.O_CLOEXEC) < 0) c._exit(126);
            if (std.os.linux.errno(std.os.linux.close_range(4, std.math.maxInt(c_int), .{ .UNSHARE = false, .CLOEXEC = false })) != .SUCCESS) c._exit(126);
            // Client-local IDs/endpoints become stale after reattachment. Shell
            // integration in persistent panes must use its pane-bound OSC path.
            inline for (.{ "HOLLOW_PANE_ID", "HOLLOW_WORKSPACE_ID", "HOLLOW_COMMAND_ADDR" }) |key| _ = c.unsetenv(key);
            if (c.setenv("HOLLOW_TRANSPORT", "osc", 1) != 0) c._exit(126);
            pty.execSessionSpawn(self.a, self.io, spawn, .{ .token = if (token) |*value| value else null, .file = resume_path }) catch |err| {
                const name = @errorName(err);
                _ = c.write(3, name.ptr, name.len);
            };
            c._exit(127);
        }
        setNonBlocking(master);
        return .{ .pid = pid, .master = master, .launch = launch[0] };
    }

    fn readLaunch(self: *Owner, pane: *Pane) void {
        var buf: [256]u8 = undefined;
        const n = c.read(pane.launch, &buf, buf.len);
        if (n < 0 and (errno() == c.EAGAIN or errno() == c.EINTR)) return;
        _ = c.close(pane.launch);
        pane.launch = -1;
        if (n > 0) {
            // The child failed before exec; show why in the (dead) pane.
            var msg: [320]u8 = undefined;
            const text = std.fmt.bufPrint(&msg, "hollow-agent: spawn failed: {s}\r\n", .{buf[0..@intCast(n)]}) catch return;
            for (self.sessions.items) |s| if (std.mem.indexOfScalar(*Pane, s.panes.items, pane) != null) self.feed(s, pane, text);
        }
    }

    fn readPane(self: *Owner, s: *Session, pane: *Pane) void {
        var filled: usize = 0;
        var eof = false;
        const limit = @min(self.read_buf.len, kitty_file.read_ahead - pane.kitty.heldBytes());
        while (filled < limit) {
            const n = c.read(pane.master, self.read_buf[filled..limit].ptr, limit - filled);
            if (n > 0) {
                filled += @intCast(n);
                continue;
            }
            if (n < 0 and errno() == c.EINTR) continue;
            if (n < 0 and errno() == c.EAGAIN) break;
            // EIO: every slave fd is closed.
            eof = true;
            break;
        }
        var sink: PaneSink = .{ .owner = self, .s = s, .pane = pane };
        if (filled > 0) pane.kitty.feed(self.a, self.read_buf[0..filled], &sink) catch |err| {
            std.log.warn("kitty file filter: {s}", .{@errorName(err)});
            pane.kitty.reset();
        };
        if (eof) {
            _ = c.close(pane.master);
            pane.master = -1;
            pane.input.clear();
            if (!pane.kitty.busy()) pane.kitty.finish(&sink) catch {};
            self.flushPane(s, pane);
        }
    }

    /// Sends a pending image while the client keeps up, so its pixels do
    /// not overflow the resync queue.
    fn pumpKitty(self: *Owner, s: *Session, pane: *Pane) void {
        const budget = @min(kittyBudget(s, pane), kitty_file.pump_work_limit);
        if (budget == 0) return;
        var sink: PaneSink = .{ .owner = self, .s = s, .pane = pane };
        pane.kitty.pump(self.a, &sink, budget) catch |err| {
            std.log.warn("kitty file filter: {s}", .{@errorName(err)});
            pane.kitty.reset();
        };
        if (pane.master < 0 and !pane.kitty.busy()) pane.kitty.finish(&sink) catch {};
    }

    /// True when a transfer can continue without waiting for the client.
    fn pumpKitties(self: *Owner) bool {
        var more = false;
        for (self.sessions.items) |s| for (s.panes.items) |pane| if (pane.kitty.busy()) {
            self.pumpKitty(s, pane);
            more = more or (pane.kitty.busy() and kittyBudget(s, pane) > 0);
        };
        return more;
    }

    fn kittyBudget(s: *Session, pane: *Pane) usize {
        const live = s.client != null and s.meta.offer == null and !pane.stream.snapshot_pending and !pane.stream.stale and !pane.stream.exit_sent;
        return if (live) (p.resync_limit / 2) -| pane.stream.unsent.len() else std.math.maxInt(usize);
    }

    const PaneSink = struct {
        owner: *Owner,
        s: *Session,
        pane: *Pane,

        pub fn write(self: *PaneSink, bytes: []const u8) !void {
            self.owner.feed(self.s, self.pane, bytes);
        }
    };

    /// All PTY bytes go through the owner VT, even with no client attached.
    fn feed(self: *Owner, s: *Session, pane: *Pane, bytes: []const u8) void {
        pane.vt.write(bytes);
        self.drainResumeReports(s, pane);
        if (pane.vt.metadata_changed) {
            pane.vt.metadata_changed = false;
            self.markStateDirty(s);
        }
        const replied = self.queueVtReplies(pane);
        // Output after the exit status only updates the VT (and so the next
        // snapshot); the client has already been told the pane is dead.
        const client = s.client orelse return;
        client.noteOutput(bytes.len, nowMs());
        if (replied or pane.status != null) client.flush_now = true;
        var remaining = bytes;
        if (s.meta.offer == null and !pane.stream.snapshot_pending and !pane.stream.stale and !pane.stream.exit_sent and pane.stream.unsent.len() == 0) {
            while (remaining.len > 0 and pane.stream.credit > 0) {
                const n = @min(@min(remaining.len, p.max_data), pane.stream.credit);
                if (!self.send(client, .output, pane.id, remaining[0..n])) return;
                pane.stream.credit -= @intCast(n);
                remaining = remaining[n..];
            }
        }
        if (pane.stream.credit == 0 or pane.stream.stale) client.flush_now = true;
        if (remaining.len > 0) {
            pane.stream.appendOutput(self.a, remaining);
            self.flushPane(s, pane);
        } else if (pane.status != null and !pane.stream.exit_sent) {
            self.flushPane(s, pane);
        }
    }

    fn drainResumeReports(self: *Owner, s: *Session, pane: *Pane) void {
        const inbox = pane.vt.resume_inbox orelse return;
        const token = if (pane.resume_token) |*secret| secret else return;
        if (inbox.overflow != 0 or inbox.truncated != 0) {
            std.log.debug("session resume dropped reports: truncated={d} overflow={d}", .{ inbox.truncated, inbox.overflow });
            inbox.overflow = 0;
            inbox.truncated = 0;
        }
        var scratch: resume_protocol.Scratch = .{};
        while (inbox.pop()) |body| {
            const now = realMs();
            switch (resume_protocol.validate(body, false, token, @divFloor(now, 1000), &pane.resume_times, &scratch)) {
                .ignored => |why| std.log.debug("session resume ignored: {s}", .{@tagName(why)}),
                .rejected => |rejected| self.rejectResume(s, pane, rejected.pid, @tagName(rejected.reason)),
                .report => |report| {
                    self.recordResume(s, pane, report, now) catch |err| {
                        self.rejectResume(s, pane, report.pid, @errorName(err));
                    };
                },
            }
        }
    }

    fn rejectResume(self: *Owner, s: *Session, pane: *Pane, pid: ?i32, reason: []const u8) void {
        std.log.debug("session resume rejected: {s}", .{reason});
        if (pid) |value| if (pane.resume_records.indexOf(value)) |index| {
            pane.resume_records.remove(index);
            self.saveState(s);
        };
        self.emitResumeRecord(s, pane, .{ .action = .reject, .reason = reason });
    }

    fn emitResumeRecord(self: *Owner, s: *Session, pane: *Pane, notification: p.ResumeRecordEvent) void {
        const client = s.client orelse return;
        if (!client.resume_record_events) return;
        if (notification.action == .sync and !client.resume_record_metadata) return;
        var record = notification;
        if (client.resume_record_metadata) if (latestResumeRecord(pane)) |value| {
            record.metadata = .{ .program = value.program, .cwd = value.cwd, .time = value.time };
        };
        self.sendJson(client, .event, p.Event{ .event = .resume_record, .session = &s.meta.id, .pane = pane.id, .resume_record = record });
    }

    fn latestResumeRecord(pane: *const Pane) ?resume_records.Data {
        var selected: ?resume_records.Data = null;
        for (pane.resume_records.values.items) |entry| {
            const record = entry.data;
            if (record.attempted) continue;
            if (selected == null or record.time >= selected.?.time) selected = record;
        }
        return selected;
    }

    fn recordResume(self: *Owner, s: *Session, pane: *Pane, report: resume_protocol.Report, now: i64) !void {
        if (pane.status != null or pane.master < 0) return error.PaneExited;
        const uid = c.geteuid();
        var process: resume_process.Process = undefined;
        const clear = report.argv.len == 0;
        try resume_process.inspect(report.pid, pane.pid, pane.master, uid, if (clear) null else report.argv[0], !clear and report.cwd == null, &process);
        var times = pane.resume_times;
        if (!times.remember(report.pid, report.time, @divFloor(now, 1000))) return error.ResourceExhausted;
        if (clear) {
            pane.resume_times = times;
            if (pane.resume_records.indexOf(report.pid)) |index| {
                pane.resume_records.remove(index);
                self.saveState(s);
            }
            self.emitResumeRecord(s, pane, .{ .action = .clear });
            return;
        }
        const mono = nowMs();
        var record = try resume_records.Record.init(self.a, .{
            .pid = report.pid,
            .start_time = process.start,
            .uid = uid,
            .program = process.program_buf[0..process.program_len],
            .argv = report.argv,
            .cwd = report.cwd orelse process.cwd_buf[0..process.cwd_len],
            .reported_cwd = report.cwd != null,
            .time = report.time,
            .ancestors = process.ancestors[0..process.ancestors_len],
            .foreground = process.foreground,
        }, mono, now);
        errdefer record.deinit();
        const replacement = pane.resume_records.replacement(report.pid);
        const freed = if (replacement) |index| pane.resume_records.values.items[index].budget else 0;
        if (resumeBudget(s) - freed + record.budget > resume_records.max_session_bytes) return error.ResourceExhausted;
        if (pane.resume_records.values.items.len == 0) pane.resume_last_poll = mono;
        try pane.resume_records.put(self.a, record, replacement);
        pane.resume_times = times;
        self.saveState(s);
        self.emitResumeRecord(s, pane, .{ .action = .accept });
    }

    fn pollResumeRecords(self: *Owner, now: i64) void {
        for (self.sessions.items) |s| {
            var changed = false;
            for (s.panes.items) |pane| {
                const records = &pane.resume_records;
                if (pane.removed or pane.recovered != null or records.values.items.len == 0 or now < pane.resume_last_poll + resume_poll_ms) continue;
                pane.resume_last_poll = now;
                var i: usize = 0;
                var removed = false;
                while (i < records.values.items.len) {
                    const record = &records.values.items[i];
                    if (record.exit_mono) |exited| {
                        if (now >= exited + resume_records.exit_grace_ms) {
                            records.remove(i);
                            changed = true;
                            removed = true;
                            continue;
                        }
                    } else if (resume_process.foreground(record.data.pid, record.data.start_time)) |foreground| {
                        if (record.data.foreground != foreground) {
                            record.data.foreground = foreground;
                            changed = true;
                        }
                    } else {
                        record.exit_mono = now;
                        record.data.exited_at = realMs();
                        changed = true;
                    }
                    i += 1;
                }
                if (removed) self.emitResumeRecord(s, pane, .{ .action = .sync });
            }
            if (changed) self.saveState(s);
        }
    }

    /// Sends output within the pane's credit, then the exit status once all
    /// output before it is out. A stale pane is resynced when the client has
    /// returned all credit.
    fn flushPane(self: *Owner, s: *Session, pane: *Pane) void {
        if (s.meta.offer != null) return;
        const client = s.client orelse return;
        if (pane.stream.snapshot_pending) return;
        if (pane.stream.requestResync()) {
            self.event(client, .resync, s, pane.id);
            return self.serveSnapshots(client);
        }
        while (true) {
            const bytes = pane.stream.nextOutput();
            if (bytes.len == 0) break;
            if (!self.send(client, .output, pane.id, bytes)) return;
            pane.stream.consumeOutput(bytes.len);
        }
        if (pane.stream.credit == 0 or pane.stream.stale) client.flush_now = true;
        if (pane.status) |status| if (!pane.kitty.hasPending() and pane.stream.exitReady(pane.master < 0 or nowMs() >= pane.exit_deadline)) {
            if (self.send(client, .exit, pane.id, &p.encodeExit(status))) pane.stream.exit_sent = true;
        };
    }

    fn reap(self: *Owner) void {
        while (true) {
            var status: c_int = 0;
            const pid = c.waitpid(-1, &status, c.WNOHANG);
            if (pid <= 0) return;
            const code: i32 = if (c.WIFEXITED(status)) @intCast(c.WEXITSTATUS(status)) else if (c.WIFSIGNALED(status)) -@as(i32, @intCast(c.WTERMSIG(status))) else 1;
            for (self.doomed.items, 0..) |d, i| if (d.pid == pid) {
                _ = self.doomed.swapRemove(i);
                break;
            };
            for (self.sessions.items) |s| for (s.panes.items) |pane| {
                if (pane.pid != pid or pane.removed or pane.status != null) continue;
                // The exit frame waits for PTY EOF (or the linger deadline)
                // so output written just before exit precedes it.
                pane.status = code;
                pane.exit_deadline = nowMs() + exit_linger_ms;
                self.flushPane(s, pane);
                self.saveState(s);
            };
        }
    }

    /// SIGKILL closed panes that ignored SIGHUP for the grace period.
    fn escalate(self: *Owner) void {
        if (self.doomed.items.len == 0) return;
        const now = nowMs();
        for (self.doomed.items) |*d| if (!d.killed and now >= d.deadline) {
            signalGroup(d.pid, c.SIGKILL);
            d.killed = true;
        };
    }

    fn queueVtReplies(self: *Owner, pane: *Pane) bool {
        var replies = pane.vt.takeReplies();
        defer replies.deinit(self.a);
        if (replies.items.len > 0 and pane.master >= 0 and pane.input.len() + replies.items.len <= input_limit) {
            pane.input.append(self.a, replies.items, input_limit) catch {};
        }
        return replies.items.len > 0;
    }

    fn resizePane(self: *Owner, pane: *Pane, size: p.Resize) !void {
        try pane.vt.resize(size);
        _ = self.queueVtReplies(pane);
        const cell_size = size.cell_size orelse pane.cell_size;
        if (pane.master >= 0 and (size.cell_size == null or pane.cols != size.cols or pane.rows != size.rows or !std.meta.eql(cell_size, pane.cell_size))) {
            pty.applyResize(pane.master, .{ .cols = size.cols, .rows = size.rows, .cell_size = cell_size });
        }
        pane.cols = size.cols;
        pane.rows = size.rows;
        pane.cell_size = cell_size;
    }

    fn closePane(self: *Owner, s: *Session, pane: *Pane) void {
        _ = s;
        if (pane.removed) return;
        pane.removed = true;
        if (pane.status == null) {
            signalGroup(pane.pid, c.SIGHUP);
            self.doomed.append(self.a, .{ .pid = pane.pid, .deadline = nowMs() + termination_grace_ms }) catch signalGroup(pane.pid, c.SIGKILL);
        }
    }

    fn endSession(self: *Owner, s: *Session, files: enum { preserve, discard }) void {
        if (s.meta.ended) return;
        // Termination is not an admitted membership edit: shutdown and error
        // cleanup must still kill panes even when revision space is exhausted.
        for (s.panes.items) |pane| self.closePane(s, pane);
        s.meta.ended = true;
        if (s.client) |client| {
            _ = attachment.unlink(client, s);
            self.event(client, .session_end, s, null);
        }
        if (files == .discard and self.state_fd >= 0) recovery.remove(self.state_fd, s.meta.id) catch |err| {
            std.log.warn("session state: could not discard {s}: {s}", .{ &s.meta.id, @errorName(err) });
        };
    }

    /// Frees removed panes, ended sessions, and dead clients after a round,
    /// so poll slots never point at freed memory.
    fn collect(self: *Owner) void {
        var i: usize = 0;
        while (i < self.sessions.items.len) {
            const s = self.sessions.items[i];
            var j: usize = 0;
            while (j < s.panes.items.len) {
                const pane = s.panes.items[j];
                if (!pane.removed) {
                    j += 1;
                    continue;
                }
                _ = s.panes.orderedRemove(j);
                self.freePane(pane);
            }
            if (s.meta.ended) {
                _ = self.sessions.orderedRemove(i);
                s.panes.deinit(self.a);
                s.meta.deinit(self.a);
                self.a.destroy(s);
            } else i += 1;
        }
        i = 0;
        while (i < self.clients.items.len) {
            const client = self.clients.items[i];
            if (client.dead) {
                _ = self.clients.orderedRemove(i);
                self.freeClient(client);
            } else i += 1;
        }
    }

    fn freePane(self: *Owner, pane: *Pane) void {
        self.clearPendingResume(pane);
        if (pane.master >= 0) _ = c.close(pane.master);
        if (pane.launch >= 0) _ = c.close(pane.launch);
        pane.vt.destroy();
        pane.kitty.deinit(self.a);
        pane.input.deinit(self.a);
        pane.stream.deinit(self.a);
        pane.resume_records.deinit(self.a);
        self.clearRecovered(pane);
        self.a.free(pane.spawn);
        self.a.destroy(pane);
    }

    fn clearRecovered(self: *Owner, pane: *Pane) void {
        if (pane.recovered) |saved| {
            self.a.free(saved.title);
            self.a.free(saved.cwd);
            pane.recovered = null;
        }
    }

    fn clearPendingResume(self: *Owner, pane: *Pane) void {
        if (pane.pending_resume) |pending| _ = pending.dispose(self.a, true);
        pane.pending_resume = null;
    }

    fn checkPendingResume(self: *Owner, s: *Session, pane: *Pane, now: i64) void {
        const pending = pane.pending_resume orelse return;
        if (pane.status != null) return self.clearPendingResume(pane);
        if (now < pending.deadline and pane.vt.shell_command.prompts < 2) return;
        pane.pending_resume = null;
        if (pending.dispose(self.a, true)) {
            const notice = "\r\n[hollow] Program resume needs shell integration.\r\n";
            pane.vt.write(notice);
            if (s.client != null) {
                pane.stream.appendOutput(self.a, notice);
                self.flushPane(s, pane);
            }
        }
    }

    fn freeClient(self: *Owner, client: *Client) void {
        if (client.session) |s| _ = attachment.unlink(client, s);
        _ = c.close(client.fd);
        client.reader.deinit(self.a);
        client.out.deinit(self.a);
        self.a.destroy(client);
    }

    fn drainSignals(self: *Owner) void {
        var si: c.struct_signalfd_siginfo = undefined;
        while (c.read(self.signal_fd, &si, @sizeOf(c.struct_signalfd_siginfo)) == @sizeOf(c.struct_signalfd_siginfo)) {
            if (si.ssi_signo == c.SIGCHLD) {
                self.reap_pending = true;
            } else if (si.ssi_signo == c.SIGTERM or si.ssi_signo == c.SIGINT) {
                for (self.sessions.items) |s| {
                    // A shell can receive the host's shutdown signal just
                    // before we do. Treat that recent exit as interrupted.
                    for (s.panes.items) |pane| if (pane.status == -c.SIGHUP or pane.status == -c.SIGTERM) {
                        if (nowMs() - pane.exit_deadline <= termination_grace_ms) pane.status = p.restarted_exit;
                    };
                    self.saveState(s);
                    self.endSession(s, .preserve);
                }
                self.stop = .kill;
            }
            // SIGHUP is ignored (the owner has no controlling terminal).
        }
    }

    /// Reads `<dir>/host-id`, creating it once. Runs under the owner lock, so
    /// no other owner races the creation. A host ID that cannot be persisted
    /// is not used: clients would mistake every restart for a new host.
    pub fn loadHost(self: *Owner, dir: []const u8) void {
        var path_buf: [4096]u8 = undefined;
        const path = std.fmt.bufPrintSentinel(&path_buf, "{s}/host-id", .{dir}, 0) catch return;
        const fd = c.open(path.ptr, c.O_RDONLY | c.O_CLOEXEC | c.O_NOFOLLOW);
        if (fd >= 0) {
            defer _ = c.close(fd);
            var buf: [self.host_buf.len + 1]u8 = undefined;
            const n = c.read(fd, &buf, buf.len);
            if (n == self.host_buf.len) {
                const bytes = buf[0..self.host_buf.len];
                const valid = for (bytes) |byte| {
                    if (!std.ascii.isHex(byte)) break false;
                } else true;
                if (valid) {
                    @memcpy(&self.host_buf, bytes);
                    self.host = &self.host_buf;
                    return;
                }
            }
        }
        var random: [16]u8 = undefined;
        fillRandom(&random) catch return;
        const id = std.fmt.bytesToHex(random, .lower);
        var tmp_buf: [4096]u8 = undefined;
        const tmp = std.fmt.bufPrintSentinel(&tmp_buf, "{s}/host-id.tmp", .{dir}, 0) catch return;
        const out = c.open(tmp.ptr, c.O_WRONLY | c.O_CREAT | c.O_TRUNC | c.O_CLOEXEC | c.O_NOFOLLOW, @as(c_uint, 0o600));
        if (out < 0) return;
        const written = c.write(out, &id, id.len);
        const closed = c.close(out);
        if (written != id.len or closed != 0 or std.c.rename(tmp.ptr, path.ptr) != 0) {
            _ = c.unlink(tmp.ptr);
            return;
        }
        self.host_buf = id;
        self.host = &self.host_buf;
    }

    pub fn openState(self: *Owner, dir: [:0]const u8) !void {
        try ensurePrivateDir(dir);
        if (self.state_fd < 0) {
            const fd = c.open(dir.ptr, c.O_RDONLY | c.O_DIRECTORY | c.O_CLOEXEC | c.O_NOFOLLOW);
            if (fd < 0) return error.StateDirFailed;
            errdefer _ = c.close(fd);
            if (c.flock(fd, c.LOCK_EX | c.LOCK_NB) != 0) return error.StateDirBusy;
            self.state_fd = fd;
        }
        self.loadHost(dir);
        self.recoverable_len = recovery.scan(self.a, self.state_fd, self.sessions.items, &self.recoverable);
        if (self.resume_dir) |previous| self.a.free(previous);
        self.resume_dir = openResumeDir(self.a, dir) catch |err| blk: {
            std.log.warn("session resume directory unavailable: {s}", .{@errorName(err)});
            break :blk null;
        };
    }

    /// Metadata for crash recovery: layout plus per-pane spawn, title, cwd,
    /// exit. Written atomically on every structural change.
    fn saveState(self: *Owner, s: *Session) void {
        s.save_at = null;
        if (self.state_fd < 0 or s.meta.ended) return;
        self.writeState(s) catch |err| std.log.warn("session state: could not save {s}: {s}", .{ &s.meta.id, @errorName(err) });
    }

    fn markStateDirty(self: *Owner, s: *Session) void {
        // Terminal output can change the title several times per frame.
        // Limit synchronous disk writes without starving a busy pane.
        if (self.state_fd >= 0 and s.save_at == null) s.save_at = nowMs() + 500;
    }

    fn writeState(self: *Owner, s: *Session) !void {
        var arena_state = std.heap.ArenaAllocator.init(self.a);
        defer arena_state.deinit();
        const arena = arena_state.allocator();
        var panes: std.ArrayList(recovery.Pane) = .empty;
        for (s.panes.items) |pane| if (!pane.removed) {
            try panes.append(arena, .{
                .id = pane.id,
                .spawn = pane.spawn,
                .title = if (pane.recovered) |saved| saved.title else try pane.vt.title(arena),
                .cwd = try paneCwd(arena, pane),
                .exit = pane.status,
                .cols = pane.cols,
                .rows = pane.rows,
                .resume_records = try pane.resume_records.snapshot(arena),
            });
        };
        const body = try p.stringify(arena, recovery.State{ .id = &s.meta.id, .revision = s.meta.revision, .next_pane = s.meta.next_pane, .saved_at = realMs(), .layout = s.meta.layout, .panes = panes.items });
        try recovery.write(self.state_fd, s.meta.id, body);
    }
};

fn resumeDirPath(a: std.mem.Allocator, state_dir: []const u8) ![:0]u8 {
    return std.fmt.allocPrintSentinel(a, "{s}/resume", .{std.fs.path.dirname(state_dir) orelse return error.InvalidStateDir}, 0);
}

fn openResumeDir(a: std.mem.Allocator, state_dir: []const u8) ![:0]u8 {
    const dir = try resumeDirPath(a, state_dir);
    errdefer a.free(dir);
    try ensurePrivateDir(dir);
    return dir;
}

fn resumeBudget(s: *const Session) usize {
    var total: usize = 0;
    for (s.panes.items) |pane| {
        if (!pane.removed) total += pane.resume_records.budget;
    }
    return total;
}

test "a vanished resume process is retained for the exit grace window" {
    const a = std.testing.allocator;
    var owner = Owner.init(a, std.testing.io);
    defer owner.deinit();
    const s = try owner.allocSession(@splat('1'));
    const pane = try a.create(Pane);
    const vt = Vt.create(a, 80, 24, 0) catch |err| {
        a.destroy(pane);
        return err;
    };
    pane.* = .{ .id = 1, .pid = -1, .master = -1, .launch = -1, .vt = vt, .cols = 80, .rows = 24, .spawn = &.{}, .status = 0 };
    s.panes.append(a, pane) catch |err| {
        owner.freePane(pane);
        return err;
    };
    var record = try resume_records.Record.init(a, .{
        .pid = std.math.maxInt(i32), // outside Linux's pid range
        .start_time = 1,
        .uid = 1000,
        .program = "sh",
        .argv = &.{"sh"},
        .cwd = "/tmp",
        .reported_cwd = true,
        .time = 1,
        .ancestors = &.{},
        .foreground = true,
    }, 0, 0);
    pane.resume_records.put(a, record, null) catch |err| {
        record.deinit();
        return err;
    };
    owner.pollResumeRecords(1000);
    try std.testing.expect(pane.resume_records.values.items[0].data.exited_at != null);
    owner.pollResumeRecords(2000);
    try std.testing.expectEqual(@as(usize, 1), pane.resume_records.values.items.len);
    owner.pollResumeRecords(3000);
    try std.testing.expectEqual(@as(usize, 0), pane.resume_records.values.items.len);
}

fn livePanes(s: *Session) usize {
    var n: usize = 0;
    for (s.panes.items) |pane| if (!pane.removed) {
        n += 1;
    };
    return n;
}

fn flushInput(pane: *Pane) void {
    while (pane.master >= 0 and pane.input.len() > 0) {
        const bytes = pane.input.slice();
        const n = c.write(pane.master, bytes.ptr, bytes.len);
        if (n < 0) {
            if (errno() == c.EINTR) continue;
            return;
        }
        pane.input.consume(@intCast(n));
    }
}

// ---------------------------------------------------------------------------
// serve

/// Runs the owner in the foreground until its last session ends. `session
/// connect` daemonizes it; running it directly is useful for debugging.
/// With `handoff_fd`, adopts the lock, socket, and panes a previous build
/// handed off (`session serve --handoff <fd>`) instead of opening them.
pub fn serve(a: std.mem.Allocator, io: std.Io, handoff_fd: ?c_int) !void {
    const paths = try resolvePaths(a);
    defer paths.deinit(a);
    var owner = Owner.init(a, io);
    if (handoff_fd) |fd| {
        owner.takeover(fd) catch |err| {
            std.log.err("session handoff takeover failed: {s}", .{@errorName(err)});
            fallback(a, io, fd);
            return err;
        };
    } else {
        owner.lock_fd = c.open(paths.lock.ptr, c.O_RDWR | c.O_CREAT | c.O_CLOEXEC, @as(c_uint, 0o600));
        if (owner.lock_fd < 0) return error.LockFailed;
    }
    defer _ = c.close(owner.lock_fd);
    // A second owner (two racing connects) waits briefly for a stopping
    // owner to exit, then gives up quietly if one is still running.
    const lock_deadline = nowMs() + 5000;
    while (handoff_fd == null and c.flock(owner.lock_fd, c.LOCK_EX | c.LOCK_NB) != 0) {
        if (nowMs() >= lock_deadline) return;
        _ = c.poll(null, 0, 20);
    }

    var signals: c.sigset_t = undefined;
    _ = c.sigemptyset(&signals);
    inline for (.{ c.SIGCHLD, c.SIGTERM, c.SIGINT, c.SIGHUP }) |sig| _ = c.sigaddset(&signals, sig);
    if (c.sigprocmask(c.SIG_BLOCK, &signals, null) != 0) return error.SignalSetupFailed;
    const signal_fd = c.signalfd(-1, &signals, c.SFD_CLOEXEC | c.SFD_NONBLOCK);
    if (signal_fd < 0) return error.SignalSetupFailed;
    defer _ = c.close(signal_fd);
    // A handler, not SIG_IGN, so exec restores the default for pane shells.
    _ = c.signal(c.SIGPIPE, ignoreSignal);

    defer owner.deinit();
    if (stateDir(a)) |dir| {
        defer a.free(dir);
        owner.openState(dir) catch |err| {
            if (err == error.StateDirBusy) return err;
            std.log.warn("session state unavailable: {s}", .{@errorName(err)});
        };
        if (handoff_fd == null) {
            if (owner.resume_dir) |resume_dir| resume_exec.cleanOrphans(resume_dir);
        }
    } else |err| std.log.warn("session state unavailable: {s}", .{@errorName(err)});

    if (handoff_fd == null) owner.listen_fd = try listenAt(paths.socket);
    defer {
        _ = c.close(owner.listen_fd);
        _ = c.unlink(paths.socket.ptr);
    }

    if (handoff_fd == null) owner.upgrade.build = try upgrade.current(a, io);
    owner.signal_fd = signal_fd;
    const touch = [_][:0]const u8{ paths.socket, paths.lock };
    owner.touch_paths = &touch;
    owner.touched = nowMs();
    while (!owner.done()) try owner.step(1000);
    // Best effort: let the kill_server reply reach its client.
    for (owner.clients.items) |client| if (!client.dead) owner.flushClient(client);
}

/// Execs `path session serve --handoff <fd>`; returns only on failure.
fn execServe(path: [*:0]const u8, fd: c_int) !void {
    var fd_buf: [16]u8 = undefined;
    const fd_arg = try std.fmt.bufPrintSentinel(&fd_buf, "{d}", .{fd}, 0);
    const argv = [_:null]?[*:0]const u8{ path, "session", "serve", "--handoff", fd_arg.ptr };
    _ = std.c.execve(path, &argv, @ptrCast(std.c.environ));
    return error.ExecFailed;
}

/// A successor that cannot adopt the payload passes it back to the build
/// that wrote it, whose fds are all still open.
fn fallback(a: std.mem.Allocator, io: std.Io, fd: c_int) void {
    const bytes = handoff.readFd(a, fd) catch return;
    defer a.free(bytes);
    const path = a.dupeSentinel(u8, handoff.fallbackPath(bytes) catch return, 0) catch return;
    defer a.free(path);
    // The fallback itself failing must not exec itself again.
    const own = upgrade.current(a, io) catch return;
    const previous = upgrade.fingerprint(io, path) catch return;
    if (std.mem.eql(u8, &own, &previous)) return;
    execServe(path, fd) catch {};
}

fn checkFd(fd: c_int) !void {
    if (fd < 0 or c.fcntl(fd, c.F_GETFD) < 0) return error.InvalidHandoff;
}

fn setCloexec(fd: c_int, on: bool) !void {
    const flags = c.fcntl(fd, c.F_GETFD);
    if (flags < 0) return error.FcntlFailed;
    const next = if (on) flags | c.FD_CLOEXEC else flags & ~@as(c_int, c.FD_CLOEXEC);
    if (c.fcntl(fd, c.F_SETFD, next) < 0) return error.FcntlFailed;
}

/// Binds the socket under the held lock, replacing any stale file.
pub fn listenAt(path: [:0]const u8) !c_int {
    var addr = std.mem.zeroes(c.struct_sockaddr_un);
    addr.sun_family = c.AF_UNIX;
    if (path.len >= addr.sun_path.len) return error.NameTooLong;
    @memcpy(addr.sun_path[0..path.len], path);
    const fd = c.socket(c.AF_UNIX, c.SOCK_STREAM | c.SOCK_CLOEXEC | c.SOCK_NONBLOCK, 0);
    if (fd < 0) return error.SocketFailed;
    errdefer _ = c.close(fd);
    _ = c.unlink(path.ptr);
    if (std.c.bind(fd, @ptrCast(&addr), @sizeOf(c.struct_sockaddr_un)) != 0) return error.BindFailed;
    _ = c.chmod(path.ptr, 0o600);
    if (c.listen(fd, 64) != 0) return error.ListenFailed;
    return fd;
}

/// Connects to the owner socket; null when no owner is listening.
pub fn connectTo(path: [:0]const u8) !?c_int {
    var addr = std.mem.zeroes(c.struct_sockaddr_un);
    addr.sun_family = c.AF_UNIX;
    if (path.len >= addr.sun_path.len) return error.NameTooLong;
    @memcpy(addr.sun_path[0..path.len], path);
    const fd = c.socket(c.AF_UNIX, c.SOCK_STREAM | c.SOCK_CLOEXEC, 0);
    if (fd < 0) return error.SocketFailed;
    if (std.c.connect(fd, @ptrCast(&addr), @sizeOf(c.struct_sockaddr_un)) == 0) return fd;
    const err = errno();
    _ = c.close(fd);
    if (err == c.ENOENT or err == c.ECONNREFUSED) return null;
    return error.ConnectFailed;
}

// ---------------------------------------------------------------------------
// helpers

/// glibc and musl translate `getenv` with different pointer types.
fn env(name: [*:0]const u8) ?[:0]const u8 {
    const value: ?[*:0]const u8 = @ptrCast(c.getenv(name));
    return if (value) |v| std.mem.span(v) else null;
}

fn signalGroup(pid: c.pid_t, sig: c_int) void {
    _ = c.kill(-pid, sig);
    // Close can race forkpty's child before it has created its process group.
    _ = c.kill(pid, sig);
}

fn setNonBlocking(fd: c_int) void {
    const flags = c.fcntl(fd, c.F_GETFL, @as(c_int, 0));
    if (flags >= 0) _ = c.fcntl(fd, c.F_SETFL, flags | c.O_NONBLOCK);
}

pub fn fillRandom(out: []u8) !void {
    var count: usize = 0;
    while (count < out.len) {
        const result = std.os.linux.getrandom(out[count..].ptr, out.len - count, 0);
        const err = std.os.linux.errno(result);
        if (err == .INTR) continue;
        if (err != .SUCCESS or result == 0) return error.RandomFailed;
        count += result;
    }
}

fn clampTimeout(current: i32, ms: i64) i32 {
    const bounded: i32 = @intCast(std.math.clamp(ms, 0, std.math.maxInt(i32)));
    return if (current < 0) bounded else @min(current, bounded);
}

fn ignoreSignal(_: c_int) callconv(.c) void {}

fn errno() c_int {
    return c.__errno_location().*;
}

pub fn nowMs() i64 {
    return clockMs(.MONOTONIC);
}

fn realMs() i64 {
    return clockMs(.REALTIME);
}

fn clockMs(clock: std.c.clockid_t) i64 {
    var ts: std.c.timespec = undefined;
    _ = std.c.clock_gettime(clock, &ts);
    return @as(i64, ts.sec) * 1000 + @divTrunc(@as(i64, ts.nsec), 1_000_000);
}
