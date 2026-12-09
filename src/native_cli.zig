const std = @import("std");
const builtin = @import("builtin");
const command = @import("command.zig");
const transport = @import("cli/transport.zig");
const io = @import("io.zig");

const win32 = if (builtin.os.tag == .windows) struct {
    const BOOL = i32;
    const DWORD = u32;
    const HANDLE = ?*anyopaque;
    const ATTACH_PARENT_PROCESS: DWORD = 0xFFFF_FFFF;
    const STD_OUTPUT_HANDLE: DWORD = @bitCast(@as(i32, -11));
    const STD_ERROR_HANDLE: DWORD = @bitCast(@as(i32, -12));
    const INVALID_HANDLE_VALUE: HANDLE = @ptrFromInt(@as(usize, @bitCast(@as(isize, -1))));

    pub extern "kernel32" fn AttachConsole(dwProcessId: DWORD) callconv(.winapi) BOOL;
    pub extern "kernel32" fn GetStdHandle(nStdHandle: DWORD) callconv(.winapi) HANDLE;
} else struct {};

const CliAbort = error{CliFailed};

const CommonOptions = struct {
    pretty: bool = false,
    quiet: bool = false,
    envelope: bool = false,
    timeout_ms: u64 = 1500,
    transport: transport.Mode = .auto,
};

const CliError = struct {
    message: []const u8,
    code: []const u8,
    status: u8,
    owned_message: bool = false,
    owned_code: bool = false,
};

const Reply = command.Response;

const JsonObjectBuilder = struct {
    allocator: std.mem.Allocator,
    buf: std.ArrayListUnmanaged(u8) = .empty,
    first: bool = true,

    fn init(allocator: std.mem.Allocator) !JsonObjectBuilder {
        var builder = JsonObjectBuilder{ .allocator = allocator };
        try builder.buf.append(allocator, '{');
        return builder;
    }

    fn deinit(self: *JsonObjectBuilder) void {
        self.buf.deinit(self.allocator);
    }

    fn finish(self: *JsonObjectBuilder) ![]u8 {
        try self.buf.append(self.allocator, '}');
        return try self.buf.toOwnedSlice(self.allocator);
    }

    fn beginField(self: *JsonObjectBuilder, key: []const u8) !void {
        if (!self.first) try self.buf.append(self.allocator, ',');
        self.first = false;
        try appendJsonString(self.allocator, &self.buf, key);
        try self.buf.append(self.allocator, ':');
    }

    fn fieldString(self: *JsonObjectBuilder, key: []const u8, value: []const u8) !void {
        try self.beginField(key);
        try appendJsonString(self.allocator, &self.buf, value);
    }

    fn fieldOptionalString(self: *JsonObjectBuilder, key: []const u8, value: ?[]const u8) !void {
        const text = value orelse return;
        try self.fieldString(key, text);
    }

    fn fieldInt(self: *JsonObjectBuilder, key: []const u8, value: anytype) !void {
        try self.beginField(key);
        var buf: [64]u8 = undefined;
        const text = try std.fmt.bufPrint(&buf, "{d}", .{value});
        try self.buf.appendSlice(self.allocator, text);
    }

    fn fieldOptionalInt(self: *JsonObjectBuilder, key: []const u8, value: ?usize) !void {
        const number = value orelse return;
        try self.fieldInt(key, number);
    }

    fn fieldFloat(self: *JsonObjectBuilder, key: []const u8, value: f64) !void {
        try self.beginField(key);
        var buf: [64]u8 = undefined;
        const text = try std.fmt.bufPrint(&buf, "{d}", .{value});
        try self.buf.appendSlice(self.allocator, text);
    }

    fn fieldOptionalFloat(self: *JsonObjectBuilder, key: []const u8, value: ?f64) !void {
        const number = value orelse return;
        try self.fieldFloat(key, number);
    }

    fn fieldBool(self: *JsonObjectBuilder, key: []const u8, value: bool) !void {
        try self.beginField(key);
        try self.buf.appendSlice(self.allocator, if (value) "true" else "false");
    }

    fn fieldRaw(self: *JsonObjectBuilder, key: []const u8, value: []const u8) !void {
        try self.beginField(key);
        try self.buf.appendSlice(self.allocator, value);
    }

    fn fieldStringArray(self: *JsonObjectBuilder, field_name: []const u8, values: []const []const u8) !void {
        try self.beginField(field_name);
        try self.buf.append(self.allocator, '[');
        for (values, 0..) |item, index| {
            if (index > 0) try self.buf.append(self.allocator, ',');
            try appendJsonString(self.allocator, &self.buf, item);
        }
        try self.buf.append(self.allocator, ']');
    }
};

pub fn run(allocator: std.mem.Allocator, argv: []const []const u8) u8 {
    var arena = std.heap.ArenaAllocator.init(allocator);
    defer arena.deinit();
    var runner = Runner.init(arena.allocator(), argv);
    defer runner.deinit();

    runner.execute() catch |err| switch (err) {
        error.CliFailed => {
            runner.writeCliError(runner.last_error orelse .{
                .message = "native cli failed",
                .code = "error",
                .status = 1,
            });
            return if (runner.last_error) |cli_error| cli_error.status else 1;
        },
        else => {
            runner.writeCliError(.{
                .message = @errorName(err),
                .code = "error",
                .status = 1,
            });
            return 1;
        },
    };

    return 0;
}

const Runner = struct {
    allocator: std.mem.Allocator,
    argv: []const []const u8,
    options: CommonOptions = .{},
    request_counter: u64 = 0,
    last_error: ?CliError = null,
    /// `--scope`/`--workspace`/`--tab` narrowing for pane listing and `--tag` targets.
    pane_filter: command.PaneQuery = .{},

    fn init(allocator: std.mem.Allocator, argv: []const []const u8) Runner {
        return .{ .allocator = allocator, .argv = argv };
    }

    fn deinit(self: *Runner) void {
        self.clearLastError();
    }

    fn execute(self: *Runner) !void {
        var filtered: std.ArrayListUnmanaged([]const u8) = .empty;
        defer filtered.deinit(self.allocator);

        var wants_help = false;
        var i: usize = 0;
        while (i < self.argv.len) : (i += 1) {
            const arg = self.argv[i];
            if (std.mem.eql(u8, arg, "--")) {
                try filtered.appendSlice(self.allocator, self.argv[i..]);
                break;
            }
            if (std.mem.eql(u8, arg, "--pretty")) {
                self.options.pretty = true;
                continue;
            }
            if (std.mem.eql(u8, arg, "--quiet")) {
                self.options.quiet = true;
                continue;
            }
            if (std.mem.eql(u8, arg, "--envelope")) {
                self.options.envelope = true;
                continue;
            }
            if (std.mem.eql(u8, arg, "--timeout")) {
                i += 1;
                if (i >= self.argv.len) return self.fail("missing timeout value", "invalid_args", 2);
                self.options.timeout_ms = try parseTimeoutMs(self.argv[i]);
                continue;
            }
            if (std.mem.eql(u8, arg, "--transport")) {
                i += 1;
                if (i >= self.argv.len) return self.fail("missing transport value", "invalid_args", 2);
                self.options.transport = std.meta.stringToEnum(transport.Mode, self.argv[i]) orelse return self.fail("transport must be auto, socket, file, or osc", "invalid_args", 2);
                continue;
            }
            if (std.mem.eql(u8, arg, "--help") or std.mem.eql(u8, arg, "-h")) {
                wants_help = true;
                continue;
            }
            try filtered.append(self.allocator, arg);
        }

        if (wants_help) {
            try writeConsoleText(helpText(), false);
            return;
        }

        if (filtered.items.len == 0) {
            try writeConsoleText(helpText(), false);
            return self.fail("missing cli command", "invalid_args", 2);
        }

        const command_name = filtered.items[0];
        const args = filtered.items[1..];
        if (std.mem.eql(u8, command_name, "api")) return try self.executeApi(args);
        if (std.mem.eql(u8, command_name, "events")) return try self.executeEvents(args, false);
        if (std.mem.eql(u8, command_name, "job")) return try self.executeJob(args);
        if (std.mem.eql(u8, command_name, "session")) return try self.executeSession(args);
        if (std.mem.eql(u8, command_name, "integrations")) {
            if (builtin.os.tag != .linux)
                return self.fail("run integrations inside Linux or WSL", "unsupported", 2);
            if (args.len == 1) {
                const hook = @import("cli/resume_hook_linux.zig");
                if (std.mem.eql(u8, args[0], "claude-hook")) return hook.run(self.allocator, .claude);
                if (std.mem.eql(u8, args[0], "codex-hook")) return hook.run(self.allocator, .codex);
            }
            const usage = "usage: hollow-cli integrations install|status|uninstall claude|codex|skill";
            if (args.len != 2) return self.fail(usage, "invalid_args", 2);
            const integrations = @import("cli/integrations_linux.zig");
            const action = std.meta.stringToEnum(integrations.Action, args[0]) orelse return self.fail(usage, "invalid_args", 2);
            const target = std.meta.stringToEnum(integrations.Target, args[1]) orelse return self.fail(usage, "invalid_args", 2);
            const result = try integrations.run(self.allocator, action, target);
            if (!self.options.quiet) try writeConsoleText(result, false);
            return;
        }
        if (std.mem.eql(u8, command_name, "capabilities")) {
            if (args.len != 0) return self.fail("capabilities takes no arguments", "invalid_args", 2);
            return self.printQuery(.{ .data = .{ .capabilities = .{} } });
        }
        if (std.mem.eql(u8, command_name, "get")) return try self.executeGet(args);
        if (std.mem.eql(u8, command_name, "workspace")) return try self.executeWorkspace(args);
        if (std.mem.eql(u8, command_name, "tab")) return try self.executeTab(args);
        if (std.mem.eql(u8, command_name, "pane")) return try self.executePane(args);
        if (std.mem.eql(u8, command_name, "focus")) return try self.executeFocus(args);
        if (std.mem.eql(u8, command_name, "scroll")) return try self.executeScroll(args);
        if (std.mem.eql(u8, command_name, "config")) return try self.executeConfig(args);
        if (std.mem.eql(u8, command_name, "run")) return try self.executeRun(args);
        if (std.mem.eql(u8, command_name, "send-keys")) return try self.executeSendKeys(args);
        if (std.mem.eql(u8, command_name, "emit")) return try self.executeEmit(args);
        if (std.mem.eql(u8, command_name, "notify")) return try self.executeNotify(args);
        if (std.mem.eql(u8, command_name, "program-status")) {
            var request = parseProgramStatusRequest(self.allocator, args) catch |err| switch (err) {
                error.OutOfMemory => return err,
                else => return self.fail("usage: cli program-status set <state>|get|clear [--pane ID] [--id TASK] [--kind KIND] [--progress 0..100] [--app TEXT] [--title TEXT] [--message TEXT]", "invalid_args", 2),
            };
            defer request.deinit(self.allocator);
            const source_pane = io.getEnvVarOwned(self.allocator, "HOLLOW_PANE_ID") catch null;
            defer if (source_pane) |value| self.allocator.free(value);
            if (source_pane) |value| request.ctx.pane_id = std.fmt.parseInt(usize, value, 10) catch return self.fail("invalid HOLLOW_PANE_ID", "invalid_args", 2);
            var reply = try self.sendRequest(request);
            defer reply.deinit(self.allocator);
            if (!reply.success) return self.failFmt("{s}: {s}", .{ reply.status, reply.error_message orelse "program status command failed" }, "program_status_error", 1);
            return try self.emitOutput(&reply, std.mem.eql(u8, args[0], "get"));
        }
        if (std.mem.eql(u8, command_name, "ui")) return try self.executeUi(args);
        if (std.mem.eql(u8, command_name, "wait")) return try self.executeWait(args);
        return self.failFmt("unknown command: {s}", .{command_name}, "invalid_args", 2);
    }

    fn executeApi(self: *Runner, args: []const []const u8) !void {
        if (args.len == 1 and std.mem.eql(u8, args[0], "list")) {
            return self.printQuery(.{ .data = .{ .api_list = .{} } });
        }
        if (args.len == 2 and std.mem.eql(u8, args[0], "describe")) {
            return self.printQuery(.{ .data = .{ .api_describe = .{ .name = args[1] } } });
        }
        if ((args.len == 2 or args.len == 3) and std.mem.eql(u8, args[0], "call")) {
            var request = parseApiCall(self.allocator, args[1], if (args.len == 3) args[2] else "{}") catch |err| {
                return self.failFmt("invalid API call: {s}", .{@errorName(err)}, "invalid_args", 2);
            };
            defer request.deinit(self.allocator);
            return self.printQuery(request);
        }
        return self.fail("usage: cli api list | describe <name> | call <name> [args-json]", "invalid_args", 2);
    }

    fn executeJob(self: *Runner, args: []const []const u8) !void {
        if (args.len == 0) return self.fail("usage: job spawn|get|output|wait|cleanup", "invalid_args", 2);
        if (std.mem.eql(u8, args[0], "spawn")) {
            var launch: command.JobSpawn = .{};
            var wait = false;
            var auto_close = false;
            var i: usize = 1;
            while (i < args.len) {
                if (std.mem.eql(u8, args[i], "--")) {
                    launch.argv = args[i + 1 ..];
                    break;
                }
                if (std.mem.eql(u8, args[i], "--user-shell")) {
                    launch.user_shell = true;
                    i += 1;
                    continue;
                }
                if (std.mem.eql(u8, args[i], "--wait")) {
                    wait = true;
                    i += 1;
                    continue;
                }
                if (std.mem.eql(u8, args[i], "--auto-close")) {
                    auto_close = true;
                    i += 1;
                    continue;
                }
                if (i + 1 >= args.len) return self.fail("missing job spawn option value", "invalid_args", 2);
                if (std.mem.eql(u8, args[i], "--shell")) {
                    launch.cmd = args[i + 1];
                } else if (std.mem.eql(u8, args[i], "--cwd")) {
                    launch.cwd = args[i + 1];
                } else if (std.mem.eql(u8, args[i], "--domain")) {
                    launch.domain = args[i + 1];
                } else return self.fail("usage: job spawn [--user-shell] [--wait] [--cwd PATH] [--domain NAME] -- ARGV... | --shell COMMAND", "invalid_args", 2);
                i += 2;
            }
            command.validate(.{ .job_spawn = launch }) catch return self.fail("job spawn requires exactly one of -- ARGV... or --shell COMMAND", "invalid_args", 2);
            if (auto_close and !wait) return self.fail("job spawn --auto-close requires --wait", "invalid_args", 2);
            if (!wait) return self.printQuery(.{ .data = .{ .job_spawn = launch } });
            // Reject unsupported transports before launching any work.
            if (self.options.transport != .socket and self.options.transport != .auto) return self.fail("job spawn --wait requires socket transport", "unsupported_transport", 2);
            var reply = try transport.send(self.allocator, .{ .ctx = .{ .origin = .cli }, .data = .{ .job_spawn = launch } }, .socket, @max(self.options.timeout_ms, 1000));
            defer reply.deinit(self.allocator);
            if (!reply.success) return self.failFmt("{s}: {s}", .{ reply.status, reply.error_message orelse "job spawn failed" }, reply.status, 1);
            const payload = reply.payload orelse return error.InvalidCommandEnvelope;
            const handle: command.JobHandle = .{ .id = @intCast(payload.object.get("pane_id").?.integer), .token = payload.object.get("token").?.string };
            self.waitJob(handle, payload, auto_close) catch |err| {
                // Timeout/transport failure must not lose the only recovery
                // handle. Emit the spawn result on stdout, error on stderr.
                try self.emitOutput(&reply, true);
                return err;
            };
            return;
        }
        var id: ?usize = null;
        var token: ?[]const u8 = null;
        var auto_close = false;
        var i: usize = 1;
        while (i < args.len) {
            if (std.mem.eql(u8, args[i], "--auto-close") and std.mem.eql(u8, args[0], "wait")) {
                auto_close = true;
                i += 1;
                continue;
            }
            if (i + 1 >= args.len) return self.fail("missing job handle option value", "invalid_args", 2);
            if (std.mem.eql(u8, args[i], "--id")) {
                id = try std.fmt.parseInt(usize, args[i + 1], 10);
            } else if (std.mem.eql(u8, args[i], "--token")) {
                token = args[i + 1];
            } else return self.fail("expected --id ID --token TOKEN", "invalid_args", 2);
            i += 2;
        }
        const handle: command.JobHandle = .{ .id = id orelse return self.fail("--id required", "invalid_args", 2), .token = token orelse return self.fail("--token required", "invalid_args", 2) };
        const kind: command.Kind = if (std.mem.eql(u8, args[0], "get") or std.mem.eql(u8, args[0], "wait")) .job_get else if (std.mem.eql(u8, args[0], "output")) .job_output else if (std.mem.eql(u8, args[0], "cleanup")) .job_cleanup else return self.fail("unknown job command", "invalid_args", 2);
        command.validate(.{ .job_get = handle }) catch return self.fail("invalid job handle", "invalid_args", 2);
        if (std.mem.eql(u8, args[0], "wait")) return self.waitJob(handle, null, auto_close);
        const request: command.Request = .{ .data = switch (kind) {
            .job_get => .{ .job_get = handle },
            .job_output => .{ .job_output = handle },
            .job_cleanup => .{ .job_cleanup = handle },
            else => unreachable,
        } };
        return self.printQuery(request);
    }

    fn executeSession(self: *Runner, args: []const []const u8) !void {
        const usage = "usage: session list [--domain NAME] | kill <id> [--domain NAME] | attach <id> [--domain NAME] [--name NAME]";
        const parsed = parseSessionArgs(args) catch return self.fail(usage, "invalid_args", 2);
        const request: command.Request = .{ .ctx = .{ .origin = .cli }, .data = switch (parsed.op) {
            .list => .{ .session_list = .{ .domain = parsed.domain } },
            .kill => .{ .session_kill = .{ .session = parsed.session.?, .domain = parsed.domain } },
            .attach => return self.printQuery(.{ .ctx = .{ .origin = .cli }, .data = .{ .session_attach = .{ .session = parsed.session.?, .domain = parsed.domain, .name = parsed.name } } }),
        } };
        return self.waitSessionQuery(request, @tagName(parsed.op));
    }

    fn waitSessionQuery(self: *Runner, request: command.Request, label: []const u8) !void {
        var started = try self.sendRequest(request);
        defer started.deinit(self.allocator);
        if (!started.success) return self.failFmt("{s}: {s}", .{ started.status, started.error_message orelse "session query failed" }, started.status, 1);
        const payload = started.payload orelse return error.InvalidCommandEnvelope;
        const query: u64 = @intCast(payload.object.get("query").?.integer);
        var revision: u64 = @intCast(payload.object.get("revision").?.integer);
        // Connector startup (e.g. a cold WSL distro) can exceed the reply timeout.
        const deadline = io.nanoTimestamp() + @as(i128, @max(self.options.timeout_ms, 10_000) *| std.time.ns_per_ms);
        var revision_waits = true;
        while (true) {
            var arena = std.heap.ArenaAllocator.init(std.heap.page_allocator);
            defer arena.deinit();
            const a = arena.allocator();
            var reply = try self.sendRequest(.{ .ctx = .{ .origin = .cli }, .data = .{ .session_result = .{ .query = query } } });
            defer reply.deinit(self.allocator);
            if (!reply.success) return self.failFmt("{s}: {s}", .{ reply.status, reply.error_message orelse "session query failed" }, reply.status, 1);
            const object = (reply.payload orelse return error.InvalidCommandEnvelope).object;
            const state = object.get("state").?.string;
            if (!std.mem.eql(u8, state, "running")) {
                var result: Reply = .{ .payload = if (object.get("result")) |value| try command.cloneJsonValue(a, value) else null };
                if (std.mem.eql(u8, state, "done")) return self.emitOutput(&result, true);
                // Failure details go to stdout too: an uncertain kill needs a re-list.
                try self.emitOutput(&result, true);
                const detail = if (result.payload) |value| value.object else return self.fail("session query failed", "session_query_failed", 1);
                const outcome = if (detail.get("outcome")) |value| value.string else "unknown";
                const reason = if (detail.get("remote")) |value| value.string else if (detail.get("error")) |value| value.string else "unknown";
                return self.failFmt("session {s} failed ({s}): {s}", .{ label, outcome, reason }, "session_query_failed", 1);
            }
            revision = @intCast(object.get("revision").?.integer);
            const now = io.nanoTimestamp();
            if (now >= deadline) return self.failFmt("timed out waiting for session query {d}; its outcome is unknown", .{query}, "timeout", 1);
            if (revision_waits) {
                const remaining_ms: u64 = @intCast(@max(1, @divFloor(deadline - now, std.time.ns_per_ms)));
                var waited = transport.send(a, .{ .ctx = .{ .origin = .cli }, .data = .{ .wait_revision = .{ .revision = revision, .timeout_ms = @min(remaining_ms, 250) } } }, self.options.transport, @max(self.options.timeout_ms, 1000)) catch null;
                if (waited) |*value| {
                    defer value.deinit(a);
                    // Only socket transport can wait; others poll.
                    if (std.mem.eql(u8, value.status, "unsupported_transport")) revision_waits = false;
                } else revision_waits = false;
                if (revision_waits) continue;
            }
            std.Io.sleep(io.get(), .fromMilliseconds(50), .awake) catch {};
        }
    }

    fn waitJob(self: *Runner, handle: command.JobHandle, spawn: ?std.json.Value, auto_close: bool) !void {
        if (self.options.transport != .socket and self.options.transport != .auto) return self.fail("job wait requires socket transport", "unsupported_transport", 2);
        const deadline = io.nanoTimestamp() + @as(i128, self.options.timeout_ms *| std.time.ns_per_ms);
        while (true) {
            var arena = std.heap.ArenaAllocator.init(std.heap.page_allocator);
            defer arena.deinit();
            const a = arena.allocator();
            var reply = try transport.send(a, .{ .ctx = .{ .origin = .cli }, .data = .{ .job_get = handle } }, .socket, @max(self.options.timeout_ms, 1000));
            defer reply.deinit(a);
            if (!reply.success) return self.failFmt("{s}: {s}", .{ reply.status, reply.error_message orelse "job query failed" }, reply.status, 1);
            const payload = reply.payload orelse return error.InvalidCommandEnvelope;
            if (std.mem.eql(u8, payload.object.get("state").?.string, "exited")) {
                if (spawn) |metadata| {
                    inline for (.{ "tab_id", "workspace_id", "token" }) |key| {
                        try reply.payload.?.object.put(a, try a.dupe(u8, key), try command.cloneJsonValue(a, metadata.object.get(key).?));
                    }
                }
                if (auto_close) {
                    var closed = try transport.send(a, .{ .ctx = .{ .origin = .cli }, .data = .{ .job_cleanup = handle } }, .socket, @max(self.options.timeout_ms, 1000));
                    defer closed.deinit(a);
                    if (!closed.success) return self.failFmt("{s}: {s}", .{ closed.status, closed.error_message orelse "job cleanup failed" }, closed.status, 1);
                    try reply.payload.?.object.put(a, try a.dupe(u8, "closed"), .{ .bool = true });
                }
                return self.emitOutput(&reply, true);
            }
            const now = io.nanoTimestamp();
            if (now >= deadline) return self.fail("timed out waiting for job; job retained", "timeout", 1);
            const remaining_ms: u64 = @intCast(@max(1, @divFloor(deadline - now, std.time.ns_per_ms)));
            var events = try transport.send(a, .{ .ctx = .{ .origin = .cli }, .data = .{ .events_read = .{ .after = @intCast(payload.object.get("cursor").?.integer), .id = handle.id, .event = "process_exited", .timeout_ms = @min(remaining_ms, 250) } } }, .socket, @max(self.options.timeout_ms, 1000));
            defer events.deinit(a);
            // Retained process state is authoritative even if journal replay expired.
            if (!events.success and !std.mem.eql(u8, events.status, "event_overflow")) return self.failFmt("{s}", .{events.error_message orelse "job wait failed"}, events.status, 1);
        }
    }

    fn executeGet(self: *Runner, args: []const []const u8) !void {
        if (args.len == 0) return self.fail("missing get command", "invalid_args", 2);
        const sub = args[0];
        const rest = args[1..];

        if (std.mem.eql(u8, sub, "activities")) {
            const query = parseActivityArgs(rest) catch |err|
                return self.failFmt("invalid activity options: {s}", .{@errorName(err)}, "invalid_args", 2);
            return try self.printQuery(.{ .data = .{ .get_activities = query } });
        }
        if (std.mem.eql(u8, sub, "pane")) {
            var id: ?usize = null;
            var inspect = false;
            var index: usize = 0;
            while (index < rest.len) : (index += 1) {
                if (std.mem.eql(u8, rest[index], "--resume")) {
                    if (inspect) return self.fail("duplicate --resume", "invalid_args", 2);
                    inspect = true;
                } else if (std.mem.eql(u8, rest[index], "--id")) {
                    if (id != null) return self.fail("duplicate --id", "invalid_args", 2);
                    index += 1;
                    if (index >= rest.len) return self.fail("missing id value", "invalid_args", 2);
                    id = try parseUnsignedArg(rest[index], "id");
                } else return self.failFmt("unexpected argument: {s}", .{rest[index]}, "invalid_args", 2);
            }
            if (inspect) {
                const previous = self.options.transport;
                if (previous != .auto and previous != .socket) return self.fail("pane resume inspection requires socket transport", "unsupported_transport", 2);
                self.options.transport = .socket;
                defer self.options.transport = previous;
                return self.waitSessionQuery(.{ .data = .{ .get_pane_resume = .{ .id = id } } }, "resume inspection");
            }
            return try self.printQuery(.{ .data = .{ .get_pane = .{ .id = id } } });
        }
        if (std.mem.eql(u8, sub, "pane-text")) {
            var id: ?usize = null;
            try self.parseOnlyId(rest, &id);
            return try self.printQuery(.{ .data = .{ .get_pane_text = .{ .id = id } } });
        }
        if (std.mem.eql(u8, sub, "screen")) {
            var id: ?usize = null;
            try self.parseOnlyId(rest, &id);
            return try self.printQuery(.{ .data = .{ .get_screen = .{ .id = id } } });
        }
        if (std.mem.eql(u8, sub, "ui-nodes")) {
            if (rest.len != 0) return self.fail("ui-nodes takes no arguments", "invalid_args", 2);
            return try self.printQuery(.{ .data = .{ .get_ui_nodes = .{} } });
        }
        if (std.mem.eql(u8, sub, "revision")) {
            if (rest.len != 0) return self.fail("revision takes no arguments", "invalid_args", 2);
            return try self.printQuery(.{ .data = .{ .get_revision = .{} } });
        }
        if (std.mem.eql(u8, sub, "current-pane")) {
            if (rest.len != 0) return self.fail("current-pane takes no arguments", "invalid_args", 2);
            return try self.printQuery(.{ .data = .{ .get_current_pane = .{} } });
        }
        if (std.mem.eql(u8, sub, "tab")) {
            var id: ?usize = null;
            try self.parseOnlyId(rest, &id);
            return try self.printQuery(.{ .data = .{ .get_tab = .{ .id = id } } });
        }
        if (std.mem.eql(u8, sub, "current-tab")) {
            if (rest.len != 0) return self.fail("current-tab takes no arguments", "invalid_args", 2);
            return try self.printQuery(.{ .data = .{ .get_current_tab = .{} } });
        }
        if (std.mem.eql(u8, sub, "tabs")) {
            if (rest.len != 0) return self.fail("tabs takes no arguments", "invalid_args", 2);
            return try self.printQuery(.{ .data = .{ .get_tabs = .{} } });
        }
        if (std.mem.eql(u8, sub, "panes")) {
            var tag: ?[]const u8 = null;
            try self.parseOnlyTag(rest, &tag);
            return try self.printQuery(.{ .data = .{ .get_panes = try self.paneQuery(tag) } });
        }
        if (std.mem.eql(u8, sub, "workspace")) {
            var id: ?usize = null;
            var index: ?usize = null;
            try self.parseIdIndex(rest, &id, &index);
            const workspace_id = id orelse try self.resolveIndex(.get_workspaces, index);
            return try self.printQuery(.{ .data = .{ .get_workspace = .{ .id = workspace_id } } });
        }
        if (std.mem.eql(u8, sub, "current-workspace")) {
            if (rest.len != 0) return self.fail("current-workspace takes no arguments", "invalid_args", 2);
            return try self.printQuery(.{ .data = .{ .get_current_workspace = .{} } });
        }
        if (std.mem.eql(u8, sub, "workspaces")) {
            if (rest.len != 0) return self.fail("workspaces takes no arguments", "invalid_args", 2);
            return try self.printQuery(.{ .data = .{ .get_workspaces = .{} } });
        }
        if (std.mem.eql(u8, sub, "mux-tree")) {
            if (rest.len != 0) return self.fail("mux-tree takes no arguments", "invalid_args", 2);
            return try self.printQuery(.{ .data = .{ .get_mux_tree = .{} } });
        }
        if (std.mem.eql(u8, sub, "domain")) {
            if (rest.len != 0) return self.fail("domain takes no arguments", "invalid_args", 2);
            return try self.printQuery(.{ .data = .{ .get_domain = .{} } });
        }
        if (std.mem.eql(u8, sub, "htp")) {
            if (rest.len == 0 or rest.len > 2) return self.fail("usage: cli get htp <channel> [params-json]", "invalid_args", 2);
            const params = if (rest.len == 2) rest[1] else "{}";
            const parsed_params = try parseJsonObjectArg(self.allocator, params, "params");
            return try self.printQuery(.{ .data = .{ .get_htp = .{ .channel = rest[0], .params = parsed_params } } });
        }

        return self.failFmt("unknown get command: {s}", .{sub}, "invalid_args", 2);
    }

    fn executeWorkspace(self: *Runner, args: []const []const u8) !void {
        if (args.len == 0) return self.fail("missing workspace command", "invalid_args", 2);
        const sub = args[0];
        const rest = args[1..];

        if (std.mem.eql(u8, sub, "new")) {
            var cwd: ?[]const u8 = null;
            var domain: ?[]const u8 = null;
            var cmd: ?[]const u8 = null;
            var name: ?[]const u8 = null;
            try self.parseWorkspaceNewFlags(rest, &cwd, &domain, &cmd, &name);
            return try self.printEvent(.{ .data = .{ .workspace_new = .{ .cwd = cwd, .domain = domain, .cmd = cmd, .name = name } } });
        }
        if (std.mem.eql(u8, sub, "close")) {
            var id: ?usize = null;
            var index: ?usize = null;
            try self.parseIdIndex(rest, &id, &index);
            const workspace_id = id orelse try self.resolveIndex(.get_workspaces, index);
            return try self.printEvent(.{ .data = .{ .workspace_close = .{ .id = workspace_id } } });
        }
        if (std.mem.eql(u8, sub, "next")) {
            if (rest.len != 0) return self.fail("workspace next takes no arguments", "invalid_args", 2);
            return try self.printEvent(.{ .data = .{ .workspace_next = .{} } });
        }
        if (std.mem.eql(u8, sub, "prev")) {
            if (rest.len != 0) return self.fail("workspace prev takes no arguments", "invalid_args", 2);
            return try self.printEvent(.{ .data = .{ .workspace_prev = .{} } });
        }
        if (std.mem.eql(u8, sub, "select")) {
            if (rest.len != 1) return self.fail("usage: cli workspace select <index>", "invalid_args", 2);
            return try self.printEvent(.{ .data = .{ .workspace_select = .{ .index = try parseIndex(rest[0]) } } });
        }
        if (std.mem.eql(u8, sub, "rename")) {
            if (rest.len == 0) return self.fail("usage: cli workspace rename <name> [--id ID|--index N]", "invalid_args", 2);
            var id: ?usize = null;
            var index: ?usize = null;
            try self.parseIdIndex(rest[1..], &id, &index);
            const workspace_id = id orelse try self.resolveIndex(.get_workspaces, index);
            return try self.printEvent(.{ .data = .{ .workspace_rename = .{ .id = workspace_id, .name = rest[0] } } });
        }

        return self.failFmt("unknown workspace command: {s}", .{sub}, "invalid_args", 2);
    }

    fn executeTab(self: *Runner, args: []const []const u8) !void {
        if (args.len == 0) return self.fail("missing tab command", "invalid_args", 2);
        const sub = args[0];
        const rest = args[1..];

        if (std.mem.eql(u8, sub, "new")) {
            var cmd: ?[]const u8 = null;
            var domain: ?[]const u8 = null;
            var cwd: ?[]const u8 = null;
            try self.parseTabNewFlags(rest, &cmd, &domain, &cwd);
            return try self.printEvent(.{ .data = .{ .tab_new = .{ .cmd = cmd, .domain = domain, .cwd = cwd } } });
        }
        if (std.mem.eql(u8, sub, "close")) {
            var id: ?usize = null;
            var index: ?usize = null;
            try self.parseIdIndex(rest, &id, &index);
            const tab_id = id orelse try self.resolveIndex(.get_tabs, index);
            return try self.printEvent(.{ .data = .{ .tab_close = .{ .id = tab_id } } });
        }
        if (std.mem.eql(u8, sub, "next")) {
            if (rest.len != 0) return self.fail("tab next takes no arguments", "invalid_args", 2);
            return try self.printEvent(.{ .data = .{ .tab_next = .{} } });
        }
        if (std.mem.eql(u8, sub, "prev")) {
            if (rest.len != 0) return self.fail("tab prev takes no arguments", "invalid_args", 2);
            return try self.printEvent(.{ .data = .{ .tab_prev = .{} } });
        }
        if (std.mem.eql(u8, sub, "select")) {
            if (rest.len != 1) return self.fail("usage: cli tab select <index>", "invalid_args", 2);
            const tab_id = (try self.resolveIndex(.get_tabs, try parseIndex(rest[0]))).?;
            return try self.printEvent(.{ .data = .{ .tab_select = .{ .id = tab_id } } });
        }
        if (std.mem.eql(u8, sub, "rename")) {
            if (rest.len == 0) return self.fail("usage: cli tab rename <name> [--id ID|--index N]", "invalid_args", 2);
            var id: ?usize = null;
            var index: ?usize = null;
            try self.parseIdIndex(rest[1..], &id, &index);
            const tab_id = id orelse try self.resolveIndex(.get_tabs, index);
            return try self.printEvent(.{ .data = .{ .tab_rename = .{ .id = tab_id orelse try self.activeTabId(), .name = rest[0] } } });
        }
        if (std.mem.eql(u8, sub, "screenshot")) {
            if (rest.len == 0) return self.fail("usage: cli tab screenshot <path.png> [--id ID|--index N]", "invalid_args", 2);
            var id: ?usize = null;
            var index: ?usize = null;
            try self.parseIdIndex(rest[1..], &id, &index);
            return try self.printScreenshot(.{ .data = .{ .tab_screenshot = .{ .id = id orelse try self.resolveIndex(.get_tabs, index), .path = rest[0] } } });
        }

        return self.failFmt("unknown tab command: {s}", .{sub}, "invalid_args", 2);
    }

    fn executePane(self: *Runner, args: []const []const u8) !void {
        if (args.len == 0) return self.fail("missing pane command", "invalid_args", 2);
        const sub = args[0];
        const rest = args[1..];

        if (std.mem.eql(u8, sub, "screenshot")) {
            if (rest.len == 0) return self.fail("usage: cli pane screenshot <path.png> [--id ID]", "invalid_args", 2);
            var id: ?usize = null;
            try self.parseOnlyId(rest[1..], &id);
            return try self.printScreenshot(.{ .data = .{ .pane_screenshot = .{ .id = id, .path = rest[0] } } });
        }

        if (std.mem.eql(u8, sub, "split")) {
            if (rest.len == 0) return self.fail("usage: cli pane split vertical|horizontal [options]", "invalid_args", 2);
            if (!isOneOf(rest[0], &.{ "vertical", "horizontal" })) return self.fail("pane split direction must be vertical or horizontal", "invalid_args", 2);
            var cmd: ?[]const u8 = null;
            var cwd: ?[]const u8 = null;
            var domain: ?[]const u8 = null;
            var ratio: ?f64 = null;
            try self.parsePaneSplitFlags(rest[1..], &cmd, &cwd, &domain, &ratio);
            return try self.printEvent(.{ .data = .{ .pane_split = .{
                .direction = rest[0],
                .cmd = if (cmd) |value| try self.allocator.dupe(u8, value) else null,
                .cwd = if (cwd) |value| try self.allocator.dupe(u8, value) else null,
                .domain = if (domain) |value| try self.allocator.dupe(u8, value) else null,
                .ratio = ratio,
            } } });
        }
        if (std.mem.eql(u8, sub, "popup")) {
            if (rest.len == 0) return self.fail("usage: cli pane popup <cmd> [options]", "invalid_args", 2);
            var cwd: ?[]const u8 = null;
            var domain: ?[]const u8 = null;
            var x: ?f64 = null;
            var y: ?f64 = null;
            var width: ?f64 = null;
            var height: ?f64 = null;
            try self.parsePanePopupFlags(rest[1..], &cwd, &domain, &x, &y, &width, &height);
            return try self.printEvent(.{ .data = .{ .pane_popup = .{
                .cmd = try self.allocator.dupe(u8, rest[0]),
                .cwd = if (cwd) |value| try self.allocator.dupe(u8, value) else null,
                .domain = if (domain) |value| try self.allocator.dupe(u8, value) else null,
                .x = x,
                .y = y,
                .width = width,
                .height = height,
            } } });
        }
        if (std.mem.eql(u8, sub, "close")) {
            var id: ?usize = null;
            var tag: ?[]const u8 = null;
            try self.parseIdTag(rest, &id, &tag);
            return try self.emitToMatchingPanes(.{ .data = .{ .pane_close = .{ .id = 0 } } }, id, tag);
        }
        if (std.mem.eql(u8, sub, "zoom")) {
            var id: ?usize = null;
            var tag: ?[]const u8 = null;
            try self.parseIdTag(rest, &id, &tag);
            return try self.emitToMatchingPanes(.{ .data = .{ .pane_zoom = .{ .id = 0 } } }, id, tag);
        }
        if (std.mem.eql(u8, sub, "float")) {
            var id: ?usize = null;
            var tag: ?[]const u8 = null;
            try self.parseIdTag(rest, &id, &tag);
            return try self.emitToMatchingPanes(.{ .data = .{ .pane_float = .{ .id = 0 } } }, id, tag);
        }
        if (std.mem.eql(u8, sub, "tile")) {
            var id: ?usize = null;
            var tag: ?[]const u8 = null;
            try self.parseIdTag(rest, &id, &tag);
            return try self.emitToMatchingPanes(.{ .data = .{ .pane_tile = .{ .id = 0 } } }, id, tag);
        }
        if (std.mem.eql(u8, sub, "hide")) {
            var id: ?usize = null;
            var tag: ?[]const u8 = null;
            try self.parseIdTag(rest, &id, &tag);
            return try self.emitToMatchingPanes(.{ .data = .{ .pane_hide = .{ .id = 0 } } }, id, tag);
        }
        if (std.mem.eql(u8, sub, "show")) {
            var id: ?usize = null;
            var tag: ?[]const u8 = null;
            try self.parseIdTag(rest, &id, &tag);
            return try self.emitToMatchingPanes(.{ .data = .{ .pane_show = .{ .id = 0 } } }, id, tag);
        }
        if (std.mem.eql(u8, sub, "toggle-minimized")) {
            if (rest.len != 0) return self.fail("pane toggle-minimized takes no arguments", "invalid_args", 2);
            return try self.printEvent(.{ .data = .{ .pane_toggle_minimized = .{} } });
        }
        if (isOneOf(sub, &.{ "minimize", "unminimize", "restore" })) {
            var id: ?usize = null;
            var tag: ?[]const u8 = null;
            try self.parseIdTag(rest, &id, &tag);
            if (!std.mem.eql(u8, sub, "minimize") and id == null and tag == null) {
                return self.fail("pane unminimize requires --id or --tag", "invalid_args", 2);
            }
            return try self.emitToMatchingPanes(.{ .data = if (std.mem.eql(u8, sub, "minimize"))
                .{ .pane_minimize = .{ .id = 0 } }
            else
                .{ .pane_unminimize = .{ .id = 0 } } }, id, tag);
        }
        if (std.mem.eql(u8, sub, "dock")) {
            if (rest.len == 0) return self.fail("usage: cli pane dock <left|right|top|bottom> [--scope global|workspace] [--ratio R] [options]", "invalid_args", 2);
            if (!isOneOf(rest[0], &.{ "left", "right", "top", "bottom" })) return self.fail("pane dock edge must be left, right, top, or bottom", "invalid_args", 2);
            var id: ?usize = null;
            var tag: ?[]const u8 = null;
            var scope: ?[]const u8 = null;
            var ratio: ?f64 = null;
            var passthrough: std.ArrayList([]const u8) = .empty;
            defer passthrough.deinit(self.allocator);
            var i: usize = 1;
            while (i < rest.len) : (i += 1) {
                if (std.mem.eql(u8, rest[i], "--scope") or std.mem.eql(u8, rest[i], "--ratio")) {
                    if (i + 1 >= rest.len) return self.failFmt("missing {s} value", .{rest[i]}, "invalid_args", 2);
                    if (std.mem.eql(u8, rest[i], "--scope")) {
                        if (!isOneOf(rest[i + 1], &.{ "global", "workspace" })) return self.fail("pane dock scope must be global or workspace", "invalid_args", 2);
                        scope = try self.allocator.dupe(u8, rest[i + 1]);
                    } else {
                        ratio = try parseFloatArg(rest[i + 1], "ratio");
                    }
                    i += 1;
                    continue;
                }
                try passthrough.append(self.allocator, rest[i]);
            }
            try self.parseIdTag(passthrough.items, &id, &tag);
            return try self.emitToMatchingPanes(.{ .data = .{ .pane_dock = .{
                .id = 0,
                .edge = try self.allocator.dupe(u8, rest[0]),
                .scope = scope,
                .ratio = ratio,
            } } }, id, tag);
        }
        if (std.mem.eql(u8, sub, "undock")) {
            var id: ?usize = null;
            var tag: ?[]const u8 = null;
            try self.parseIdTag(rest, &id, &tag);
            return try self.emitToMatchingPanes(.{ .data = .{ .pane_undock = .{ .id = 0 } } }, id, tag);
        }
        if (std.mem.eql(u8, sub, "move")) {
            if (rest.len == 0) return self.fail("usage: cli pane move <left|right|up|down> [options]", "invalid_args", 2);
            if (!isOneOf(rest[0], &.{ "left", "right", "up", "down" })) return self.fail("pane move direction must be left, right, up, or down", "invalid_args", 2);
            var id: ?usize = null;
            var tag: ?[]const u8 = null;
            var amount: ?f64 = null;
            try self.parseIdTagAmount(rest[1..], &id, &tag, &amount);
            return try self.emitToMatchingPanes(.{ .data = .{ .pane_move = .{
                .id = 0,
                .direction = try self.allocator.dupe(u8, rest[0]),
                .amount = amount,
            } } }, id, tag);
        }
        if (std.mem.eql(u8, sub, "resize")) {
            if (rest.len == 0) return self.fail("usage: cli pane resize <left|right|up|down> [options]", "invalid_args", 2);
            if (!isOneOf(rest[0], &.{ "left", "right", "up", "down" })) return self.fail("pane resize direction must be left, right, up, or down", "invalid_args", 2);
            var id: ?usize = null;
            var tag: ?[]const u8 = null;
            var amount: ?f64 = 5.0;
            try self.parseIdTagAmount(rest[1..], &id, &tag, &amount);
            return try self.emitToMatchingPanes(.{ .data = .{ .pane_resize = .{
                .direction = try self.allocator.dupe(u8, rest[0]),
                .amount = resizeDelta(rest[0], amount.?),
            } } }, id, tag);
        }
        if (std.mem.eql(u8, sub, "bell")) {
            var id: ?usize = null;
            var tag: ?[]const u8 = null;
            var level: ?[]const u8 = null;
            var color: ?[]const u8 = null;
            try self.parsePaneBellFlags(rest, &id, &tag, &level, &color);
            return try self.emitToMatchingPanes(.{ .data = .{ .pane_bell = .{ .level = level, .color = color } } }, id, tag);
        }
        if (std.mem.eql(u8, sub, "send-text")) {
            if (rest.len == 0) return self.fail("usage: cli pane send-text <text> [--id ID|--tag TAG]", "invalid_args", 2);
            var id: ?usize = null;
            var tag: ?[]const u8 = null;
            try self.parseIdTag(rest[1..], &id, &tag);
            return try self.emitToMatchingPanes(.{ .data = .{ .pane_send_text = .{ .id = 0, .text = rest[0] } } }, id, tag);
        }
        if (std.mem.eql(u8, sub, "set-tag")) {
            if (rest.len == 0) return self.fail("usage: cli pane set-tag <tag> [--id ID|--tag TAG]", "invalid_args", 2);
            var id: ?usize = null;
            var tag: ?[]const u8 = null;
            try self.parseIdTag(rest[1..], &id, &tag);
            return try self.emitToMatchingPanes(.{ .data = .{ .pane_set_tag = .{ .id = 0, .tag = rest[0] } } }, id, tag);
        }
        if (std.mem.eql(u8, sub, "remove-tag")) {
            if (rest.len == 0) return self.fail("usage: cli pane remove-tag <tag> [--id ID|--tag TAG]", "invalid_args", 2);
            var id: ?usize = null;
            var tag: ?[]const u8 = null;
            try self.parseIdTag(rest[1..], &id, &tag);
            return try self.emitToMatchingPanes(.{ .data = .{ .pane_remove_tag = .{ .id = 0, .tag = rest[0] } } }, id, tag);
        }
        if (std.mem.eql(u8, sub, "set-tags")) {
            const split_index = firstOptionIndex(rest);
            var id: ?usize = null;
            var tag: ?[]const u8 = null;
            try self.parseIdTag(rest[split_index..], &id, &tag);
            return try self.emitToMatchingPanes(.{ .data = .{ .pane_set_tags = .{ .id = 0, .tags = rest[0..split_index] } } }, id, tag);
        }

        return self.failFmt("unknown pane command: {s}", .{sub}, "invalid_args", 2);
    }

    fn executeFocus(self: *Runner, args: []const []const u8) !void {
        if (args.len != 1) return self.fail("usage: cli focus <left|right|up|down>", "invalid_args", 2);
        if (!isOneOf(args[0], &.{ "left", "right", "up", "down" })) return self.fail("focus direction must be left, right, up, or down", "invalid_args", 2);
        return try self.printEvent(.{ .data = .{ .focus = .{ .direction = args[0] } } });
    }

    fn executeScroll(self: *Runner, args: []const []const u8) !void {
        if (args.len != 1) return self.fail("usage: cli scroll <top|bottom|page-up|page-down>", "invalid_args", 2);
        if (!isOneOf(args[0], &.{ "top", "bottom", "page-up", "page-down" })) return self.fail("scroll target must be top, bottom, page-up, or page-down", "invalid_args", 2);
        return try self.printEvent(.{ .data = .{ .scroll = .{ .direction = args[0] } } });
    }

    fn executeConfig(self: *Runner, args: []const []const u8) !void {
        if (args.len == 0) return self.fail("missing config command", "invalid_args", 2);
        if (std.mem.eql(u8, args[0], "reload")) {
            if (args.len != 1) return self.fail("config reload takes no arguments", "invalid_args", 2);
            return try self.printEvent(.{ .data = .{ .config_reload = .{} } });
        }
        if (std.mem.eql(u8, args[0], "theme")) {
            if (args.len != 2) return self.fail("usage: cli config theme <name>", "invalid_args", 2);
            return try self.printEvent(.{ .data = .{ .config_theme = .{ .name = args[1] } } });
        }
        return self.failFmt("unknown config command: {s}", .{args[0]}, "invalid_args", 2);
    }

    fn executeRun(self: *Runner, args: []const []const u8) !void {
        if (args.len == 0) return self.fail("usage: cli run <cmd> [--domain NAME]", "invalid_args", 2);
        var domain: ?[]const u8 = null;
        try self.parseRunFlags(args[1..], &domain);
        return try self.printEvent(.{ .data = .{ .run = .{ .cmd = args[0], .domain = domain } } });
    }

    fn executeSendKeys(self: *Runner, args: []const []const u8) !void {
        if (args.len == 0) return self.fail("usage: cli send-keys <keys> [--id ID|--tag TAG]", "invalid_args", 2);
        const text = try decodeKeySequence(self.allocator, args[0]);
        defer self.allocator.free(text);
        var id: ?usize = null;
        var tag: ?[]const u8 = null;
        try self.parseIdTag(args[1..], &id, &tag);
        return try self.emitToMatchingPanes(.{ .data = .{ .send_keys = .{ .id = 0, .text = text } } }, id, tag);
    }

    fn executeEmit(self: *Runner, args: []const []const u8) !void {
        if (args.len == 0 or args.len > 2) return self.fail("usage: cli emit <channel> [payload-json]", "invalid_args", 2);
        const payload = if (args.len == 2) args[1] else "{}";
        return try self.printEvent(.{ .data = .{ .emit = .{ .channel = args[0], .payload = try parseJsonObjectArg(self.allocator, payload, "payload") } } });
    }

    fn executeNotify(self: *Runner, args: []const []const u8) !void {
        if (args.len < 1) return self.fail("usage: cli notify <message> [--level info|warn|error|success] [--ttl ms] [--title text]", "invalid_args", 2);

        var level: ?[]const u8 = null;
        var ttl: ?u64 = null;
        var title: ?[]const u8 = null;
        var message: ?[]const u8 = null;
        var i: usize = 0;
        while (i < args.len) : (i += 1) {
            if (std.mem.eql(u8, args[i], "--level")) {
                i += 1;
                if (i >= args.len) return self.fail("missing level value", "invalid_args", 2);
                level = args[i];
                continue;
            }
            if (std.mem.eql(u8, args[i], "--ttl")) {
                i += 1;
                if (i >= args.len) return self.fail("missing ttl value", "invalid_args", 2);
                ttl = try std.fmt.parseInt(u64, args[i], 10);
                continue;
            }
            if (std.mem.eql(u8, args[i], "--title")) {
                i += 1;
                if (i >= args.len) return self.fail("missing title value", "invalid_args", 2);
                title = args[i];
                continue;
            }
            if (message == null) {
                message = args[i];
                continue;
            }
            return self.failFmt("unexpected argument: {s}", .{args[i]}, "invalid_args", 2);
        }

        const msg = message orelse return self.fail("missing notification message", "invalid_args", 2);

        var payload: std.json.ObjectMap = .empty;
        try payload.put(self.allocator, "message", .{ .string = msg });
        if (level) |lvl| {
            try payload.put(self.allocator, "level", .{ .string = lvl });
        }
        if (title) |t| {
            try payload.put(self.allocator, "title", .{ .string = t });
        }
        if (ttl) |t| {
            try payload.put(self.allocator, "ttl", .{ .integer = @intCast(t) });
        }

        return try self.printEvent(.{ .data = .{ .emit = .{
            .channel = try self.allocator.dupe(u8, "notify"),
            .payload = .{ .object = payload },
        } } });
    }

    fn executeUi(self: *Runner, args: []const []const u8) !void {
        if (args.len < 2 or !std.mem.eql(u8, args[0], "click")) {
            return self.fail("usage: cli ui click <id> [--surface topbar|bottombar|sidebar|overlay] [--generation N]", "invalid_args", 2);
        }

        var surface: ?[]const u8 = null;
        var generation: ?u64 = null;
        var i: usize = 2;
        while (i < args.len) : (i += 1) {
            if (std.mem.eql(u8, args[i], "--surface")) {
                i += 1;
                if (i >= args.len or !isOneOf(args[i], &.{ "topbar", "bottombar", "sidebar", "overlay" })) return self.fail("invalid UI surface", "invalid_args", 2);
                surface = args[i];
                continue;
            }
            if (std.mem.eql(u8, args[i], "--generation")) {
                i += 1;
                if (i >= args.len) return self.fail("missing UI generation", "invalid_args", 2);
                generation = try std.fmt.parseInt(u64, args[i], 10);
                continue;
            }
            return self.failFmt("unknown ui click option: {s}", .{args[i]}, "invalid_args", 2);
        }

        return try self.printEvent(.{ .data = .{ .ui_click = .{
            .node_id = try self.allocator.dupe(u8, args[1]),
            .surface = if (surface) |value| try self.allocator.dupe(u8, value) else null,
            .generation = generation,
        } } });
    }

    fn executeWait(self: *Runner, args: []const []const u8) !void {
        if (args.len > 0 and isOneOf(args[0], &.{ "command", "process-exit", "status-change" })) return self.executeEvents(args, true);
        if (args.len != 1) return self.fail("usage: cli wait <revision>", "invalid_args", 2);
        const revision = try std.fmt.parseInt(u64, args[0], 10);
        const deadline = io.nanoTimestamp() + @as(i128, @intCast(self.options.timeout_ms *| std.time.ns_per_ms));
        while (true) {
            const now = io.nanoTimestamp();
            if (now >= deadline) return self.fail("timed out waiting for revision change", "timeout", 1);
            const remaining_ms: u64 = @intCast(@max(@as(i128, 1), @divFloor(deadline - now, std.time.ns_per_ms)));
            var reply = try self.sendRequest(.{ .data = .{ .wait_revision = .{
                .revision = revision,
                .timeout_ms = @min(remaining_ms, 250),
            } } });
            defer reply.deinit(self.allocator);
            if (reply.success) return try self.emitOutput(&reply, true);
            if (!std.mem.eql(u8, reply.status, "timeout")) {
                return self.failFmt("{s}", .{reply.error_message orelse "revision wait failed"}, "wait_error", 1);
            }
        }
    }

    fn executeEvents(self: *Runner, args: []const []const u8, wait: bool) !void {
        if (!wait and args.len == 1 and std.mem.eql(u8, args[0], "subscribe")) return self.printQuery(.{ .data = .{ .events_subscribe = .{} } });
        if (args.len == 0 or (!wait and !isOneOf(args[0], &.{ "read", "watch" }))) return self.fail("usage: events subscribe | read|watch --after N [--pane ID] [--event KIND] [--command-id N]", "invalid_args", 2);
        var after: ?u64 = null;
        var id: ?usize = null;
        var event: ?[]const u8 = if (!wait) null else if (std.mem.eql(u8, args[0], "command")) "command_finished" else if (std.mem.eql(u8, args[0], "process-exit")) "process_exited" else "status_changed";
        var command_id: ?u64 = null;
        var i: usize = 1;
        while (i < args.len) : (i += 2) {
            if (i + 1 >= args.len) return self.fail("missing event option value", "invalid_args", 2);
            const option = args[i];
            const value = args[i + 1];
            if (std.mem.eql(u8, option, "--after")) {
                after = try std.fmt.parseInt(u64, value, 10);
            } else if (std.mem.eql(u8, option, "--pane")) {
                id = try std.fmt.parseInt(usize, value, 10);
            } else if (std.mem.eql(u8, option, "--command-id")) {
                command_id = try std.fmt.parseInt(u64, value, 10);
            } else if (!wait and std.mem.eql(u8, option, "--event")) {
                event = value;
            } else return self.fail("unknown event option", "invalid_args", 2);
        }
        var cursor = after orelse return self.fail("--after cursor required; subscribe before launching work", "invalid_args", 2);
        if (wait and id == null) return self.fail("completion waits require --pane ID", "invalid_args", 2);
        const watch = !wait and std.mem.eql(u8, args[0], "watch");
        if (watch and (self.options.pretty or self.options.envelope)) return self.fail("watch emits NDJSON; --pretty and --envelope are unsupported", "invalid_args", 2);
        const deadline = io.nanoTimestamp() + @as(i128, self.options.timeout_ms *| std.time.ns_per_ms);
        while (true) {
            // A watch can run indefinitely: reclaim every transport/JSON allocation.
            var arena = std.heap.ArenaAllocator.init(std.heap.page_allocator);
            defer arena.deinit();
            const a = arena.allocator();
            const now = io.nanoTimestamp();
            const remaining: u64 = if (watch) 250 else if (now >= deadline) 0 else @intCast(@max(1, @divFloor(deadline - now, std.time.ns_per_ms)));
            const request: command.Request = .{ .ctx = .{ .origin = .cli }, .data = .{ .events_read = .{ .after = cursor, .id = id, .event = event, .command_id = command_id, .timeout_ms = @min(remaining, 250) } } };
            command.validate(request.data) catch return self.fail("invalid event arguments", "invalid_args", 2);
            var reply = try transport.send(a, request, self.options.transport, @max(self.options.timeout_ms, 1000));
            defer reply.deinit(a);
            if (!reply.success) return self.failFmt("{s}: {s}", .{ reply.status, reply.error_message orelse "event read failed" }, reply.status, 1);
            const payload = reply.payload orelse return error.InvalidCommandEnvelope;
            const items = payload.object.get("events").?.array.items;
            cursor = @intCast(payload.object.get("cursor").?.integer);
            if (!watch and !wait) return self.emitOutput(&reply, true);
            for (items) |item| {
                if (wait) {
                    var result = command.Response.ok(item);
                    return self.emitOutput(&result, true);
                }
                if (!self.options.quiet) try writeJsonValue(item, false, false);
            }
            if (!watch and io.nanoTimestamp() >= deadline) return self.fail("timed out waiting for event", "timeout", 1);
        }
    }

    fn printQuery(self: *Runner, request: command.Request) !void {
        var reply = try self.sendRequest(request);
        defer reply.deinit(self.allocator);
        if (!reply.success) return self.failFmt("{s}: {s}", .{ reply.status, reply.error_message orelse "command failed" }, reply.status, 1);
        try self.emitOutput(&reply, true);
    }

    fn printScreenshot(self: *Runner, request: command.Request) !void {
        var reply = try self.sendRequest(request);
        defer reply.deinit(self.allocator);
        if (!reply.success) return self.failFmt("{s}: {s}", .{ reply.status, reply.error_message orelse "screenshot failed" }, "screenshot_error", 1);
        try self.emitOutput(&reply, true);
    }

    fn printEvent(self: *Runner, request: command.Request) !void {
        var reply = try self.sendRequest(request);
        defer reply.deinit(self.allocator);
        if (!reply.success) return self.failFmt("{s}: {s}", .{ reply.status, reply.error_message orelse "command failed" }, reply.status, 1);
        try self.emitOutput(&reply, false);
    }

    fn emitOutput(self: *Runner, reply: *Reply, payload_only: bool) !void {
        if (self.options.quiet) return;
        if (self.options.envelope) {
            const text = try command.writeResultJson(self.allocator, reply.*);
            defer self.allocator.free(text);
            try writeJsonText(text, self.options.pretty, false);
            return;
        }
        if (!payload_only) return;
        if (reply.payload) |payload| {
            try writeJsonValue(payload, self.options.pretty, false);
            return;
        }
        try writeJsonValue(.null, self.options.pretty, false);
    }

    fn sendRequest(self: *Runner, request: command.Request) !Reply {
        command.validate(request.data) catch |err| return self.failFmt("invalid command: {s}", .{@errorName(err)}, "invalid_args", 2);
        var contextual = request;
        if (contextual.ctx.origin == .internal) contextual.ctx.origin = .cli;
        return transport.send(self.allocator, contextual, self.options.transport, self.options.timeout_ms) catch |err| switch (err) {
            error.CommandAddrUnavailable => return self.fail("no running Hollow instance found", "transport_error", 1),
            error.Timeout => return self.fail("timed out waiting for command reply", "timeout", 1),
            else => return self.failFmt("command transport failed: {s}", .{@errorName(err)}, "transport_error", 1),
        };
    }

    fn resolveIndex(self: *Runner, kind: command.Kind, index: ?usize) !?usize {
        const idx = index orelse return null;
        if (idx < 1) return self.fail("index must be >= 1", "invalid_args", 2);

        const data: command.Command = switch (kind) {
            .get_tabs => .{ .get_tabs = .{} },
            .get_workspaces => .{ .get_workspaces = .{} },
            else => unreachable,
        };
        var reply = try self.sendRequest(.{ .data = data });
        defer reply.deinit(self.allocator);
        const payload = reply.payload orelse return self.fail("command did not return a payload", "invalid_response", 1);
        const items = switch (payload) {
            .array => |arr| arr.items,
            else => return self.fail("command did not return addressable items", "invalid_response", 1),
        };
        if (idx > items.len) return self.failFmt("index out of range: {d}", .{idx}, "invalid_args", 2);
        const item_obj = switch (items[idx - 1]) {
            .object => |obj| obj,
            else => return self.fail("command did not return addressable items", "invalid_response", 1),
        };
        const item_id = item_obj.get("id") orelse return self.fail("command did not return addressable items", "invalid_response", 1);
        return switch (item_id) {
            .integer => |value| if (value >= 0) @as(usize, @intCast(value)) else return self.fail("command returned an invalid id", "invalid_response", 1),
            else => return self.fail("command did not return addressable items", "invalid_response", 1),
        };
    }

    fn activeTabId(self: *Runner) !usize {
        var reply = try self.sendRequest(.{ .data = .{ .get_current_tab = .{} } });
        defer reply.deinit(self.allocator);
        const value = reply.payload orelse return self.fail("no active tab", "not_found", 1);
        if (value != .object) return self.fail("no active tab", "not_found", 1);
        const id = value.object.get("id") orelse return self.fail("missing tab id", "invalid_response", 1);
        if (id != .integer or id.integer <= 0) return self.fail("invalid tab id", "invalid_response", 1);
        return @intCast(id.integer);
    }

    fn resolveTargetPaneIds(self: *Runner, ident: ?usize, tag: ?[]const u8) !?[]usize {
        if (ident != null and tag != null) return self.fail("use either --id or --tag, not both", "invalid_args", 2);
        const filtered = self.pane_filter.scope != null or self.pane_filter.workspace != null or self.pane_filter.tab != null;
        if (filtered and tag == null) return self.fail("--scope, --workspace, and --tab require --tag", "invalid_args", 2);
        if (ident) |id| {
            const ids = try self.allocator.alloc(usize, 1);
            ids[0] = id;
            return ids;
        }
        if (tag == null) return null;

        var reply = try self.sendRequest(.{ .data = .{ .get_panes = try self.paneQuery(tag) } });
        defer reply.deinit(self.allocator);
        if (!reply.success) return self.failFmt("{s}: {s}", .{ reply.status, reply.error_message orelse "command failed" }, reply.status, 1);
        const payload = reply.payload orelse return self.fail("command did not return a pane list", "invalid_response", 1);
        const items = switch (payload) {
            .array => |arr| arr.items,
            else => return self.fail("command did not return a pane list", "invalid_response", 1),
        };

        var pane_ids: std.ArrayListUnmanaged(usize) = .empty;
        defer pane_ids.deinit(self.allocator);
        for (items) |item| {
            const obj = switch (item) {
                .object => |value| value,
                else => continue,
            };
            const id_value = obj.get("id") orelse continue;
            if (id_value == .integer and id_value.integer >= 0) {
                try pane_ids.append(self.allocator, @intCast(id_value.integer));
            }
        }
        if (pane_ids.items.len == 0) return self.failFmt("no panes found with tag: {s}", .{tag.?}, "invalid_args", 2);
        return try pane_ids.toOwnedSlice(self.allocator);
    }

    fn emitToMatchingPanes(self: *Runner, request: command.Request, ident: ?usize, tag: ?[]const u8) !void {
        const pane_ids = try self.resolveTargetPaneIds(ident, tag);
        defer if (pane_ids) |ids| self.allocator.free(ids);

        if (pane_ids) |ids| {
            for (ids) |pane_id| {
                var targeted = request;
                targeted.setTargetId(pane_id);
                var reply = try self.sendRequest(targeted);
                defer reply.deinit(self.allocator);
                if (!reply.success) return self.failFmt("{s}: {s}", .{ reply.status, reply.error_message orelse "command failed" }, reply.status, 1);
                try self.emitOutput(&reply, false);
            }
            return;
        }

        // Resolve CLI convenience defaults before crossing the typed API boundary.
        // Raw API mutators require an explicit id and never infer it from ctx.
        var targeted = request;
        var active = try self.sendRequest(.{ .data = .{ .get_current_pane = .{} } });
        defer active.deinit(self.allocator);
        const pane = active.payload orelse return self.fail("no active pane", "not_found", 1);
        if (pane != .object) return self.fail("no active pane", "not_found", 1);
        const pane_id = pane.object.get("id") orelse return self.fail("missing pane id", "invalid_response", 1);
        if (pane_id != .integer or pane_id.integer <= 0) return self.fail("invalid pane id", "invalid_response", 1);
        targeted.setTargetId(@intCast(pane_id.integer));
        var reply = try self.sendRequest(targeted);
        defer reply.deinit(self.allocator);
        if (!reply.success) return self.failFmt("{s}: {s}", .{ reply.status, reply.error_message orelse "command failed" }, reply.status, 1);
        try self.emitOutput(&reply, false);
    }

    fn parseOnlyId(self: *Runner, args: []const []const u8, id: *?usize) !void {
        var dummy_index: ?usize = null;
        try self.parseIdIndex(args, id, &dummy_index);
        if (dummy_index != null) return self.fail("unexpected --index", "invalid_args", 2);
    }

    fn parseOnlyTag(self: *Runner, args: []const []const u8, tag: *?[]const u8) !void {
        var dummy_id: ?usize = null;
        try self.parseIdTag(args, &dummy_id, tag);
        if (dummy_id != null) return self.fail("unexpected --id", "invalid_args", 2);
    }

    fn parseIdIndex(self: *Runner, args: []const []const u8, id: *?usize, index: *?usize) !void {
        var i: usize = 0;
        while (i < args.len) : (i += 1) {
            const arg = args[i];
            if (std.mem.eql(u8, arg, "--id")) {
                i += 1;
                if (i >= args.len) return self.fail("missing id value", "invalid_args", 2);
                if (id.* != null) return self.fail("duplicate --id", "invalid_args", 2);
                id.* = try parseUnsignedArg(args[i], "id");
                continue;
            }
            if (std.mem.eql(u8, arg, "--index")) {
                i += 1;
                if (i >= args.len) return self.fail("missing index value", "invalid_args", 2);
                if (index.* != null) return self.fail("duplicate --index", "invalid_args", 2);
                index.* = try parseIndex(args[i]);
                continue;
            }
            return self.failFmt("unexpected argument: {s}", .{arg}, "invalid_args", 2);
        }
    }

    fn paneQuery(self: *Runner, tag: ?[]const u8) !command.PaneQuery {
        var query = self.pane_filter;
        query.tag = tag;
        command.validate(.{ .get_panes = query }) catch return self.fail("invalid pane scope: use --scope all|workspace|tab; --workspace and --tab are exclusive and need a matching scope", "invalid_args", 2);
        return query;
    }

    /// Consume a `--scope`/`--workspace`/`--tab` flag at `args[i.*]`, if present.
    fn parsePaneFilterFlag(self: *Runner, args: []const []const u8, i: *usize) !bool {
        const arg = args[i.*];
        const is_scope = std.mem.eql(u8, arg, "--scope");
        const is_workspace = std.mem.eql(u8, arg, "--workspace");
        const is_tab = std.mem.eql(u8, arg, "--tab");
        if (!is_scope and !is_workspace and !is_tab) return false;
        i.* += 1;
        if (i.* >= args.len) return self.failFmt("missing {s} value", .{arg}, "invalid_args", 2);
        const value = args[i.*];
        if (is_scope) {
            if (self.pane_filter.scope != null) return self.fail("duplicate --scope", "invalid_args", 2);
            if (!isOneOf(value, &.{ "all", "workspace", "tab" })) return self.fail("--scope must be all, workspace, or tab", "invalid_args", 2);
            self.pane_filter.scope = value;
        } else {
            const field = if (is_workspace) &self.pane_filter.workspace else &self.pane_filter.tab;
            if (field.* != null) return self.failFmt("duplicate {s}", .{arg}, "invalid_args", 2);
            field.* = try parseUnsignedArg(value, arg[2..]);
        }
        return true;
    }

    fn parseIdTag(self: *Runner, args: []const []const u8, id: *?usize, tag: *?[]const u8) !void {
        var i: usize = 0;
        while (i < args.len) : (i += 1) {
            const arg = args[i];
            if (try self.parsePaneFilterFlag(args, &i)) continue;
            if (std.mem.eql(u8, arg, "--id")) {
                i += 1;
                if (i >= args.len) return self.fail("missing id value", "invalid_args", 2);
                if (id.* != null) return self.fail("duplicate --id", "invalid_args", 2);
                id.* = try parseUnsignedArg(args[i], "id");
                continue;
            }
            if (std.mem.eql(u8, arg, "--tag")) {
                i += 1;
                if (i >= args.len) return self.fail("missing tag value", "invalid_args", 2);
                if (tag.* != null) return self.fail("duplicate --tag", "invalid_args", 2);
                tag.* = args[i];
                continue;
            }
            return self.failFmt("unexpected argument: {s}", .{arg}, "invalid_args", 2);
        }
    }

    fn parsePaneBellFlags(
        self: *Runner,
        args: []const []const u8,
        id: *?usize,
        tag: *?[]const u8,
        level: *?[]const u8,
        color: *?[]const u8,
    ) !void {
        var i: usize = 0;
        while (i < args.len) : (i += 1) {
            const arg = args[i];
            if (try self.parsePaneFilterFlag(args, &i)) continue;
            if (std.mem.eql(u8, arg, "--id")) {
                i += 1;
                if (i >= args.len) return self.fail("missing id value", "invalid_args", 2);
                if (id.* != null) return self.fail("duplicate --id", "invalid_args", 2);
                id.* = try parseUnsignedArg(args[i], "id");
            } else if (std.mem.eql(u8, arg, "--tag")) {
                i += 1;
                if (i >= args.len) return self.fail("missing tag value", "invalid_args", 2);
                if (tag.* != null) return self.fail("duplicate --tag", "invalid_args", 2);
                tag.* = args[i];
            } else if (std.mem.eql(u8, arg, "--level")) {
                i += 1;
                if (i >= args.len) return self.fail("missing level value", "invalid_args", 2);
                if (level.* != null) return self.fail("duplicate --level", "invalid_args", 2);
                command.validate(.{ .pane_bell = .{ .level = args[i] } }) catch return self.fail("level must be info, warn, error, or success", "invalid_args", 2);
                level.* = args[i];
            } else if (std.mem.eql(u8, arg, "--color")) {
                i += 1;
                if (i >= args.len) return self.fail("missing color value", "invalid_args", 2);
                if (color.* != null) return self.fail("duplicate --color", "invalid_args", 2);
                command.validate(.{ .pane_bell = .{ .color = args[i] } }) catch return self.fail("color must use #RRGGBB format", "invalid_args", 2);
                color.* = args[i];
            } else {
                return self.failFmt("unexpected argument: {s}", .{arg}, "invalid_args", 2);
            }
        }
    }

    fn parseIdTagAmount(self: *Runner, args: []const []const u8, id: *?usize, tag: *?[]const u8, amount: *?f64) !void {
        var i: usize = 0;
        while (i < args.len) : (i += 1) {
            const arg = args[i];
            if (try self.parsePaneFilterFlag(args, &i)) continue;
            if (std.mem.eql(u8, arg, "--id")) {
                i += 1;
                if (i >= args.len) return self.fail("missing id value", "invalid_args", 2);
                if (id.* != null) return self.fail("duplicate --id", "invalid_args", 2);
                id.* = try parseUnsignedArg(args[i], "id");
                continue;
            }
            if (std.mem.eql(u8, arg, "--tag")) {
                i += 1;
                if (i >= args.len) return self.fail("missing tag value", "invalid_args", 2);
                if (tag.* != null) return self.fail("duplicate --tag", "invalid_args", 2);
                tag.* = args[i];
                continue;
            }
            if (std.mem.eql(u8, arg, "--amount")) {
                i += 1;
                if (i >= args.len) return self.fail("missing amount value", "invalid_args", 2);
                amount.* = try parseFloatArg(args[i], "amount");
                continue;
            }
            return self.failFmt("unexpected argument: {s}", .{arg}, "invalid_args", 2);
        }
    }

    fn parseWorkspaceNewFlags(self: *Runner, args: []const []const u8, cwd: *?[]const u8, domain: *?[]const u8, cmd: *?[]const u8, name: *?[]const u8) !void {
        var i: usize = 0;
        while (i < args.len) : (i += 1) {
            const arg = args[i];
            if (std.mem.eql(u8, arg, "--cwd")) {
                i += 1;
                if (i >= args.len) return self.fail("missing cwd value", "invalid_args", 2);
                cwd.* = args[i];
                continue;
            }
            if (std.mem.eql(u8, arg, "--domain")) {
                i += 1;
                if (i >= args.len) return self.fail("missing domain value", "invalid_args", 2);
                domain.* = args[i];
                continue;
            }
            if (std.mem.eql(u8, arg, "--cmd")) {
                i += 1;
                if (i >= args.len) return self.fail("missing cmd value", "invalid_args", 2);
                cmd.* = args[i];
                continue;
            }
            if (std.mem.eql(u8, arg, "--name")) {
                i += 1;
                if (i >= args.len) return self.fail("missing name value", "invalid_args", 2);
                name.* = args[i];
                continue;
            }
            return self.failFmt("unexpected argument: {s}", .{arg}, "invalid_args", 2);
        }
    }

    fn parseTabNewFlags(self: *Runner, args: []const []const u8, cmd: *?[]const u8, domain: *?[]const u8, cwd: *?[]const u8) !void {
        var i: usize = 0;
        while (i < args.len) : (i += 1) {
            const arg = args[i];
            if (std.mem.eql(u8, arg, "--cmd")) {
                i += 1;
                if (i >= args.len) return self.fail("missing cmd value", "invalid_args", 2);
                cmd.* = args[i];
                continue;
            }
            if (std.mem.eql(u8, arg, "--cwd")) {
                i += 1;
                if (i >= args.len) return self.fail("missing cwd value", "invalid_args", 2);
                cwd.* = args[i];
                continue;
            }
            if (std.mem.eql(u8, arg, "--domain")) {
                i += 1;
                if (i >= args.len) return self.fail("missing domain value", "invalid_args", 2);
                domain.* = args[i];
                continue;
            }
            return self.failFmt("unexpected argument: {s}", .{arg}, "invalid_args", 2);
        }
    }

    fn parsePaneSplitFlags(self: *Runner, args: []const []const u8, cmd: *?[]const u8, cwd: *?[]const u8, domain: *?[]const u8, ratio: *?f64) !void {
        var i: usize = 0;
        while (i < args.len) : (i += 1) {
            const arg = args[i];
            if (std.mem.eql(u8, arg, "--cmd")) {
                i += 1;
                if (i >= args.len) return self.fail("missing cmd value", "invalid_args", 2);
                cmd.* = args[i];
                continue;
            }
            if (std.mem.eql(u8, arg, "--cwd")) {
                i += 1;
                if (i >= args.len) return self.fail("missing cwd value", "invalid_args", 2);
                cwd.* = args[i];
                continue;
            }
            if (std.mem.eql(u8, arg, "--domain")) {
                i += 1;
                if (i >= args.len) return self.fail("missing domain value", "invalid_args", 2);
                domain.* = args[i];
                continue;
            }
            if (std.mem.eql(u8, arg, "--ratio")) {
                i += 1;
                if (i >= args.len) return self.fail("missing ratio value", "invalid_args", 2);
                ratio.* = try parseFloatArg(args[i], "ratio");
                continue;
            }
            return self.failFmt("unexpected argument: {s}", .{arg}, "invalid_args", 2);
        }
    }

    fn parsePanePopupFlags(self: *Runner, args: []const []const u8, cwd: *?[]const u8, domain: *?[]const u8, x: *?f64, y: *?f64, width: *?f64, height: *?f64) !void {
        var i: usize = 0;
        while (i < args.len) : (i += 1) {
            const arg = args[i];
            if (std.mem.eql(u8, arg, "--cwd")) {
                i += 1;
                if (i >= args.len) return self.fail("missing cwd value", "invalid_args", 2);
                cwd.* = args[i];
                continue;
            }
            if (std.mem.eql(u8, arg, "--domain")) {
                i += 1;
                if (i >= args.len) return self.fail("missing domain value", "invalid_args", 2);
                domain.* = args[i];
                continue;
            }
            if (std.mem.eql(u8, arg, "--x")) {
                i += 1;
                if (i >= args.len) return self.fail("missing x value", "invalid_args", 2);
                x.* = try parseFloatArg(args[i], "x");
                continue;
            }
            if (std.mem.eql(u8, arg, "--y")) {
                i += 1;
                if (i >= args.len) return self.fail("missing y value", "invalid_args", 2);
                y.* = try parseFloatArg(args[i], "y");
                continue;
            }
            if (std.mem.eql(u8, arg, "--width")) {
                i += 1;
                if (i >= args.len) return self.fail("missing width value", "invalid_args", 2);
                width.* = try parseFloatArg(args[i], "width");
                continue;
            }
            if (std.mem.eql(u8, arg, "--height")) {
                i += 1;
                if (i >= args.len) return self.fail("missing height value", "invalid_args", 2);
                height.* = try parseFloatArg(args[i], "height");
                continue;
            }
            return self.failFmt("unexpected argument: {s}", .{arg}, "invalid_args", 2);
        }
    }

    fn parseRunFlags(self: *Runner, args: []const []const u8, domain: *?[]const u8) !void {
        var i: usize = 0;
        while (i < args.len) : (i += 1) {
            if (!std.mem.eql(u8, args[i], "--domain")) return self.failFmt("unexpected argument: {s}", .{args[i]}, "invalid_args", 2);
            i += 1;
            if (i >= args.len) return self.fail("missing domain value", "invalid_args", 2);
            domain.* = args[i];
        }
    }

    fn fail(self: *Runner, message: []const u8, code: []const u8, status: u8) CliAbort {
        self.clearLastError();
        self.last_error = .{ .message = message, .code = code, .status = status };
        return error.CliFailed;
    }

    fn failFmt(self: *Runner, comptime fmt: []const u8, args: anytype, code: []const u8, status: u8) CliAbort {
        const message = std.fmt.allocPrint(self.allocator, fmt, args) catch return self.fail("out of memory", "error", 1);
        const owned_code = self.allocator.dupe(u8, code) catch {
            self.allocator.free(message);
            return self.fail("out of memory", "error", 1);
        };
        self.clearLastError();
        self.last_error = .{ .message = message, .code = owned_code, .status = status, .owned_message = true, .owned_code = true };
        return error.CliFailed;
    }

    fn clearLastError(self: *Runner) void {
        if (self.last_error) |err| {
            if (err.owned_message) self.allocator.free(err.message);
            if (err.owned_code) self.allocator.free(err.code);
            self.last_error = null;
        }
    }

    fn writeCliError(self: *Runner, cli_error: CliError) void {
        var writer: std.Io.Writer.Allocating = .init(self.allocator);
        defer writer.deinit();
        std.json.Stringify.value(.{
            .ok = false,
            .@"error" = cli_error.message,
            .code = cli_error.code,
        }, .{}, &writer.writer) catch return;
        writer.writer.writeByte('\n') catch return;
        writeConsoleText(writer.written(), true) catch {};
    }
};

fn parseProgramStatusRequest(allocator: std.mem.Allocator, args: []const []const u8) !command.Request {
    if (args.len == 0 or !isOneOf(args[0], &.{ "set", "get", "clear" })) return error.InvalidProgramStatusArgs;
    const setting = std.mem.eql(u8, args[0], "set");
    const getting = std.mem.eql(u8, args[0], "get");
    var builder = try JsonObjectBuilder.init(allocator);
    defer builder.deinit();
    var i: usize = 1;
    var state: []const u8 = "";
    var kind: []const u8 = "none";
    var progress: ?u8 = null;
    if (setting) {
        if (args.len < 2 or !isOneOf(args[1], &.{ "idle", "working", "done", "blocked", "error" })) return error.InvalidProgramStatusArgs;
        state = args[1];
        try builder.fieldString("state", state);
        i = 2;
    }
    var seen: std.StringHashMapUnmanaged(void) = .empty;
    defer seen.deinit(allocator);
    while (i < args.len) : (i += 2) {
        if (i + 1 >= args.len) return error.InvalidProgramStatusArgs;
        const flag = args[i];
        const value = args[i + 1];
        const entry = try seen.getOrPut(allocator, flag);
        if (entry.found_existing) return error.InvalidProgramStatusArgs;
        if (std.mem.eql(u8, flag, "--pane")) {
            const pane_id = std.fmt.parseInt(usize, value, 10) catch return error.InvalidProgramStatusArgs;
            if (pane_id == 0) return error.InvalidProgramStatusArgs;
            try builder.fieldInt("pane", pane_id);
        } else if (!getting and std.mem.eql(u8, flag, "--id")) {
            try builder.fieldString("id", value);
        } else if (setting and std.mem.eql(u8, flag, "--kind")) {
            if (!isOneOf(value, &.{ "none", "permission", "question", "auth" })) return error.InvalidProgramStatusArgs;
            kind = value;
            try builder.fieldString("kind", value);
        } else if (setting and std.mem.eql(u8, flag, "--progress")) {
            progress = std.fmt.parseInt(u8, value, 10) catch return error.InvalidProgramStatusArgs;
            if (progress.? > 100) return error.InvalidProgramStatusArgs;
            try builder.fieldInt("progress", progress.?);
        } else if (setting and isOneOf(flag, &.{ "--app", "--title", "--message" })) {
            try builder.fieldString(flag[2..], value);
        } else return error.InvalidProgramStatusArgs;
    }
    if (!std.mem.eql(u8, kind, "none") and !std.mem.eql(u8, state, "blocked")) return error.InvalidProgramStatusArgs;
    if (progress != null and !isOneOf(state, &.{ "working", "blocked" })) return error.InvalidProgramStatusArgs;
    const json = try builder.finish();
    defer allocator.free(json);
    const params = try parseJsonObjectArg(allocator, json, "params");
    defer command.deinitJsonValue(allocator, params);
    const channel = try std.fmt.allocPrint(allocator, "program_status_{s}", .{args[0]});
    defer allocator.free(channel);
    return (command.Request{ .data = .{ .get_htp = .{ .channel = channel, .params = params } } }).clone(allocator);
}

test "program status CLI builds owned shared commands and validates arguments" {
    const a = std.testing.allocator;
    var request = try parseProgramStatusRequest(a, &.{ "set", "blocked", "--id", "build/tests", "--pane", "42", "--kind", "permission", "--progress", "0", "--message", "Allow deploy?" });
    defer request.deinit(a);
    try std.testing.expectEqualStrings("program_status_set", request.data.get_htp.channel);
    try std.testing.expectEqualStrings("build/tests", request.data.get_htp.params.?.object.get("id").?.string);
    try std.testing.expectEqual(@as(i64, 42), request.data.get_htp.params.?.object.get("pane").?.integer);
    for ([_][]const []const u8{
        &.{},                                    &.{ "set", "bogus" },                     &.{ "set", "working", "--progress", "101" },
        &.{ "set", "done", "--progress", "10" }, &.{ "set", "working", "--kind", "auth" }, &.{ "get", "--pane", "0" },
        &.{ "clear", "--message", "x" },         &.{ "get", "--id", "task" },
    }) |args| try std.testing.expectError(error.InvalidProgramStatusArgs, parseProgramStatusRequest(a, args));
    var clear = try parseProgramStatusRequest(a, &.{ "clear", "--id", "build" });
    defer clear.deinit(a);
    try std.testing.expectEqualStrings("program_status_clear", clear.data.get_htp.channel);
}

fn helpText() []const u8 {
    return "usage: hollow-cli [--pretty] [--quiet] [--envelope] [--timeout seconds] [--transport auto|socket|file|osc] <command>\n" ++
        "       hollow cli <same options and commands>\n" ++
        "commands: api, capabilities, events, job, session, integrations, get, workspace, tab, pane, focus, scroll, config, run, send-keys, emit, notify, program-status, ui, wait\n" ++
        "api list | describe <name> | call <name> [args-json]\n" ++
        "get activities [--view inbox|history|running] [--pane ID] [--workspace NAME] [--kind notification|bell|program] [--severity info|warn|error|success]\n" ++
        "get pane [--id ID] [--resume]\n" ++
        "get panes [--tag TAG] [--scope all|workspace|tab] [--workspace ID | --tab ID]\n" ++
        "pane toggle-minimized  (active tab)\n" ++
        "pane <cmd> --tag TAG [--scope all|workspace|tab] [--workspace ID | --tab ID]  (pane dock: --workspace/--tab only)\n" ++
        "events subscribe | read|watch --after N [--pane ID] [--event KIND] [--command-id N]\n" ++
        "job spawn [--user-shell] [--wait [--auto-close]] [--cwd PATH] [--domain NAME] -- ARGV... | --shell COMMAND\n" ++
        "job get|output|wait|cleanup --id ID --token TOKEN\n" ++
        "job wait --id ID --token TOKEN [--auto-close]\n" ++
        "session list [--domain NAME] | kill <id> [--domain NAME] | attach <id> [--domain NAME] [--name NAME]\n" ++
        "integrations install|status|uninstall claude|codex|skill  (Linux/WSL)\n" ++
        "wait <revision> | command|process-exit|status-change --after N --pane ID [--command-id N]\n" ++
        "program-status set <idle|working|done|blocked|error> [--pane ID] [--id TASK] [--kind none|permission|question|auth] [--progress 0..100] [--app TEXT] [--title TEXT] [--message TEXT]\n" ++
        "program-status get [--pane ID]\nprogram-status clear [--pane ID] [--id TASK]\n";
}

const SessionArgs = struct { op: enum { list, kill, attach }, session: ?[]const u8 = null, domain: ?[]const u8 = null, name: ?[]const u8 = null };

fn parseSessionArgs(args: []const []const u8) !SessionArgs {
    if (args.len == 0) return error.MissingSubcommand;
    var parsed: SessionArgs = .{ .op = std.meta.stringToEnum(@FieldType(SessionArgs, "op"), args[0]) orelse return error.UnknownSubcommand };
    var i: usize = 1;
    if (parsed.op != .list) {
        if (args.len < 2 or std.mem.startsWith(u8, args[1], "--")) return error.MissingSession;
        parsed.session = args[1];
        i = 2;
    }
    while (i < args.len) : (i += 2) {
        if (i + 1 >= args.len) return error.MissingFlagValue;
        const field: *?[]const u8 = if (std.mem.eql(u8, args[i], "--domain")) &parsed.domain else if (std.mem.eql(u8, args[i], "--name") and parsed.op == .attach) &parsed.name else return error.UnknownFlag;
        if (field.* != null) return error.DuplicateFlag;
        field.* = args[i + 1];
    }
    switch (parsed.op) {
        .list => try command.validate(.{ .session_list = .{ .domain = parsed.domain } }),
        .kill => try command.validate(.{ .session_kill = .{ .session = parsed.session.?, .domain = parsed.domain } }),
        .attach => try command.validate(.{ .session_attach = .{ .session = parsed.session.?, .domain = parsed.domain, .name = parsed.name } }),
    }
    return parsed;
}

test "session CLI arguments share typed contracts" {
    const listed = try parseSessionArgs(&.{ "list", "--domain", "wsl" });
    try std.testing.expect(listed.op == .list and listed.session == null);
    try std.testing.expectEqualStrings("wsl", listed.domain.?);
    const attached = try parseSessionArgs(&.{ "attach", "s1", "--name", "work", "--domain", "wsl" });
    try std.testing.expectEqualStrings("s1", attached.session.?);
    try std.testing.expectEqualStrings("work", attached.name.?);
    try std.testing.expectError(error.MissingSession, parseSessionArgs(&.{"kill"}));
    try std.testing.expectError(error.MissingSession, parseSessionArgs(&.{ "kill", "--domain", "x" }));
    try std.testing.expectError(error.UnknownFlag, parseSessionArgs(&.{ "kill", "s1", "--name", "x" }));
    try std.testing.expectError(error.UnknownFlag, parseSessionArgs(&.{ "list", "extra", "x" }));
    try std.testing.expectError(error.DuplicateFlag, parseSessionArgs(&.{ "list", "--domain", "a", "--domain", "b" }));
    try std.testing.expectError(error.MissingFlagValue, parseSessionArgs(&.{ "list", "--domain" }));
    try std.testing.expectError(error.InvalidArgumentValue, parseSessionArgs(&.{ "kill", "bad\x00id" }));
    try std.testing.expectError(error.InvalidArgumentValue, parseSessionArgs(&.{ "list", "--domain", "" }));
    try std.testing.expectError(error.UnknownSubcommand, parseSessionArgs(&.{"show"}));
}

fn parseActivityArgs(args: []const []const u8) !command.Args(.get_activities) {
    var query: command.Args(.get_activities) = .{};
    var i: usize = 0;
    while (i < args.len) : (i += 2) {
        const flag = args[i];
        if (i + 1 >= args.len) return error.MissingFlagValue;
        const value = args[i + 1];
        if (std.mem.eql(u8, flag, "--pane")) {
            if (query.id != null) return error.DuplicateFlag;
            query.id = try parseUnsignedArg(value, "pane");
        } else {
            const field: *?[]const u8 = if (std.mem.eql(u8, flag, "--view")) &query.view else if (std.mem.eql(u8, flag, "--workspace")) &query.workspace else if (std.mem.eql(u8, flag, "--kind")) &query.activity_kind else if (std.mem.eql(u8, flag, "--severity") or std.mem.eql(u8, flag, "--level")) &query.level else return error.UnknownFlag;
            if (field.* != null) return error.DuplicateFlag;
            field.* = value;
        }
    }
    try command.validate(.{ .get_activities = query });
    return query;
}

test "activity CLI filters share typed contracts and reject malformed options" {
    const query = try parseActivityArgs(&.{ "--view", "history", "--pane", "101", "--workspace", "main", "--kind", "program", "--severity", "error" });
    try std.testing.expectEqualStrings("history", query.view.?);
    try std.testing.expectEqual(@as(?usize, 101), query.id);
    try std.testing.expectEqualStrings("main", query.workspace.?);
    try std.testing.expectEqualStrings("program", query.activity_kind.?);
    try std.testing.expectEqualStrings("error", query.level.?);
    try std.testing.expectEqual(@as(?[]const u8, null), (try parseActivityArgs(&.{})).view);
    try std.testing.expectError(error.MissingFlagValue, parseActivityArgs(&.{"--view"}));
    try std.testing.expectError(error.DuplicateFlag, parseActivityArgs(&.{ "--view", "inbox", "--view", "history" }));
    try std.testing.expectError(error.DuplicateFlag, parseActivityArgs(&.{ "--level", "warn", "--severity", "error" }));
    try std.testing.expectError(error.UnknownFlag, parseActivityArgs(&.{ "--typo", "x" }));
    try std.testing.expectError(error.InvalidArgumentValue, parseActivityArgs(&.{ "--pane", "0" }));
    try std.testing.expectError(error.InvalidArgumentValue, parseActivityArgs(&.{ "--view", "all" }));
    try std.testing.expectError(error.InvalidArgumentValue, parseActivityArgs(&.{ "--kind", "status" }));
    try std.testing.expectError(error.InvalidArgumentValue, parseActivityArgs(&.{ "--severity", "debug" }));
    const a = std.testing.allocator;
    var request = try parseApiCall(a, "get_activities", "{\"view\":\"running\",\"id\":101,\"activity_kind\":\"program\"}");
    defer request.deinit(a);
    try std.testing.expectEqual(@as(?usize, 101), request.data.get_activities.id);
    try std.testing.expectEqual(@as(usize, 0), request.ctx.pane_id);
}

fn parseApiCall(allocator: std.mem.Allocator, name: []const u8, text: []const u8) !command.Request {
    var args = try std.json.parseFromSlice(std.json.Value, allocator, text, .{});
    defer args.deinit();
    if (args.value != .object) return error.InvalidArgumentType;
    if (args.value.object.contains("kind") or args.value.object.contains("ctx") or args.value.object.contains("pane_id")) return error.InvalidArgumentName;
    const encoded_name = try std.json.Stringify.valueAlloc(allocator, name, .{});
    defer allocator.free(encoded_name);
    const encoded_args = try std.json.Stringify.valueAlloc(allocator, args.value, .{});
    defer allocator.free(encoded_args);
    const envelope = try std.fmt.allocPrint(allocator, "{{\"kind\":{s}{s}{s}", .{ encoded_name, if (encoded_args.len > 2) "," else "", encoded_args[1..] });
    defer allocator.free(envelope);
    var request = (try command.parseEnvelope(allocator, envelope)).request;
    request.ctx.origin = .api;
    return request;
}

test "raw API calls use the same typed parser as socket commands" {
    const a = std.testing.allocator;
    var request = try parseApiCall(a, "pane_split", "{\"direction\":\"vertical\",\"ratio\":0.3}");
    defer request.deinit(a);
    try std.testing.expectEqual(.api, request.ctx.origin);
    try std.testing.expectEqual(@as(?f64, 0.3), request.data.pane_split.ratio);
    try std.testing.expectError(error.UnknownField, parseApiCall(a, "get_revision", "{\"text\":\"typo\"}"));
    try std.testing.expectError(error.InvalidArgumentName, parseApiCall(a, "get_revision", "{\"kind\":\"config_reload\"}"));
}

fn emptyObject(allocator: std.mem.Allocator) ![]u8 {
    return try allocator.dupe(u8, "{}");
}

fn dupArgs(allocator: std.mem.Allocator, args: []const []const u8) ![]const []const u8 {
    const out = try allocator.alloc([]const u8, args.len);
    errdefer {
        for (out[0..args.len]) |value| allocator.free(value);
        allocator.free(out);
    }
    for (args, 0..) |arg, index| {
        out[index] = try allocator.dupe(u8, arg);
    }
    return out;
}

fn jsonIdPayload(allocator: std.mem.Allocator, id: ?usize) ![]u8 {
    if (id == null) return try emptyObject(allocator);
    var builder = try JsonObjectBuilder.init(allocator);
    defer builder.deinit();
    try builder.fieldInt("id", id.?);
    return try builder.finish();
}

fn jsonTagPayload(allocator: std.mem.Allocator, tag: ?[]const u8) ![]u8 {
    if (tag == null) return try emptyObject(allocator);
    var builder = try JsonObjectBuilder.init(allocator);
    defer builder.deinit();
    try builder.fieldString("tag", tag.?);
    return try builder.finish();
}

fn jsonWorkspaceNewPayload(allocator: std.mem.Allocator, cwd: ?[]const u8, domain: ?[]const u8, cmd: ?[]const u8, name: ?[]const u8) ![]u8 {
    var builder = try JsonObjectBuilder.init(allocator);
    defer builder.deinit();
    try builder.fieldOptionalString("cwd", cwd);
    try builder.fieldOptionalString("domain", domain);
    try builder.fieldOptionalString("command", cmd);
    try builder.fieldOptionalString("name", name);
    return try builder.finish();
}

fn jsonTabNewPayload(allocator: std.mem.Allocator, cmd: ?[]const u8, domain: ?[]const u8) ![]u8 {
    var builder = try JsonObjectBuilder.init(allocator);
    defer builder.deinit();
    try builder.fieldOptionalString("command", cmd);
    try builder.fieldOptionalString("domain", domain);
    return try builder.finish();
}

fn jsonWithPaneId(allocator: std.mem.Allocator, payload_json: []const u8, pane_id: usize) ![]u8 {
    if (std.mem.eql(u8, payload_json, "{}")) {
        return try std.fmt.allocPrint(allocator, "{{\"id\":{d}}}", .{pane_id});
    }
    if (payload_json.len < 2 or payload_json[0] != '{' or payload_json[payload_json.len - 1] != '}') return error.InvalidJson;
    return try std.fmt.allocPrint(allocator, "{s},\"id\":{d}}}", .{ payload_json[0 .. payload_json.len - 1], pane_id });
}

fn validateJsonObject(allocator: std.mem.Allocator, text: []const u8, kind: []const u8) !void {
    var parsed = std.json.parseFromSlice(std.json.Value, allocator, text, .{ .ignore_unknown_fields = true }) catch |err| {
        return switch (err) {
            else => error.InvalidJson,
        };
    };
    defer parsed.deinit();
    if (parsed.value != .object) return error.InvalidJson;
    _ = kind;
}

fn parseJsonObjectArg(allocator: std.mem.Allocator, text: []const u8, kind: []const u8) !std.json.Value {
    try validateJsonObject(allocator, text, kind);
    var parsed = try std.json.parseFromSlice(std.json.Value, allocator, text, .{ .ignore_unknown_fields = true });
    defer parsed.deinit();
    return try command.cloneJsonValue(allocator, parsed.value);
}

fn writeJsonText(text: []const u8, pretty: bool, stderr: bool) !void {
    if (!pretty) {
        var out: std.ArrayListUnmanaged(u8) = .empty;
        defer out.deinit(std.heap.page_allocator);
        try out.appendSlice(std.heap.page_allocator, text);
        try out.append(std.heap.page_allocator, '\n');
        return try writeConsoleText(out.items, stderr);
    }

    var parsed = try std.json.parseFromSlice(std.json.Value, std.heap.page_allocator, text, .{ .ignore_unknown_fields = true });
    defer parsed.deinit();
    try writeJsonValue(parsed.value, true, stderr);
}

fn parseUnsignedArg(text: []const u8, _: []const u8) !usize {
    return std.fmt.parseInt(usize, text, 10);
}

fn parseIndex(text: []const u8) !usize {
    const index = try std.fmt.parseInt(usize, text, 10);
    if (index < 1) return error.InvalidIndex;
    return index;
}

fn parseFloatArg(text: []const u8, _: []const u8) !f64 {
    return try std.fmt.parseFloat(f64, text);
}

fn parseTimeoutMs(text: []const u8) !u64 {
    const seconds = try std.fmt.parseFloat(f64, text);
    if (!std.math.isFinite(seconds) or seconds < 0 or seconds > 300) return error.InvalidTimeout;
    return @intFromFloat(seconds * 1000.0);
}

fn isOneOf(value: []const u8, options: []const []const u8) bool {
    for (options) |option| {
        if (std.mem.eql(u8, value, option)) return true;
    }
    return false;
}

fn firstOptionIndex(args: []const []const u8) usize {
    for (args, 0..) |arg, index| {
        if (std.mem.startsWith(u8, arg, "--")) return index;
    }
    return args.len;
}

test "timeout parser rejects non-finite and excessive values" {
    try std.testing.expectError(error.InvalidTimeout, parseTimeoutMs("nan"));
    try std.testing.expectError(error.InvalidTimeout, parseTimeoutMs("inf"));
    try std.testing.expectError(error.InvalidTimeout, parseTimeoutMs("301"));
    try std.testing.expectEqual(@as(u64, 1500), try parseTimeoutMs("1.5"));
}

fn resizeDelta(direction: []const u8, amount: f64) f64 {
    const magnitude = @abs(amount);
    if (std.mem.eql(u8, direction, "left") or std.mem.eql(u8, direction, "up")) return -magnitude;
    return magnitude;
}

fn jsonObjectString(object: std.json.ObjectMap, key: []const u8) ?[]const u8 {
    const value = object.get(key) orelse return null;
    return switch (value) {
        .string => |text| text,
        else => null,
    };
}

fn appendJsonString(allocator: std.mem.Allocator, list: *std.ArrayListUnmanaged(u8), value: []const u8) !void {
    try list.append(allocator, '"');
    for (value) |ch| {
        switch (ch) {
            '\\' => try list.appendSlice(allocator, "\\\\"),
            '"' => try list.appendSlice(allocator, "\\\""),
            '\n' => try list.appendSlice(allocator, "\\n"),
            '\r' => try list.appendSlice(allocator, "\\r"),
            '\t' => try list.appendSlice(allocator, "\\t"),
            0...8, 11, 12, 14...31 => {
                var buf: [6]u8 = undefined;
                _ = try std.fmt.bufPrint(&buf, "\\u{X:0>4}", .{ch});
                try list.appendSlice(allocator, &buf);
            },
            else => try list.append(allocator, ch),
        }
    }
    try list.append(allocator, '"');
}

fn writeJsonValue(value: std.json.Value, pretty: bool, stderr: bool) !void {
    var out: std.Io.Writer.Allocating = .init(std.heap.page_allocator);
    defer out.deinit();
    try std.json.Stringify.value(value, .{ .whitespace = if (pretty) .indent_2 else .minified }, &out.writer);
    try out.writer.writeByte('\n');
    try writeConsoleText(out.written(), stderr);
}

fn writeConsoleText(text: []const u8, stderr: bool) !void {
    if (builtin.os.tag != .windows) {
        try writeFileText(if (stderr) std.Io.File.stderr() else std.Io.File.stdout(), text);
        return;
    }

    // Prefer the process parameter std handles first. Under WSL interop these
    // can be valid redirected pipes even when GetStdHandle/AttachConsole do not
    // describe a usable console relationship.
    const inherited = if (stderr) std.Io.File.stderr() else std.Io.File.stdout();
    if (writeFileText(inherited, text)) |_| {
        return;
    } else |_| {}

    const stream_id = if (stderr) win32.STD_ERROR_HANDLE else win32.STD_OUTPUT_HANDLE;
    if (tryWriteWindowsStdHandle(stream_id, text)) return;
    _ = win32.AttachConsole(win32.ATTACH_PARENT_PROCESS);
    if (tryWriteWindowsStdHandle(stream_id, text)) return;

    return error.NoConsoleOutput;
}

fn ensureConsoleStream(stderr: bool) ?std.Io.File {
    if (builtin.os.tag != .windows) return if (stderr) std.Io.File.stderr() else std.Io.File.stdout();

    const stream_id = if (stderr) win32.STD_ERROR_HANDLE else win32.STD_OUTPUT_HANDLE;
    return windowsStdHandle(stream_id);
}

fn tryWriteWindowsStdHandle(stream_id: win32.DWORD, text: []const u8) bool {
    const file = windowsStdHandle(stream_id) orelse return false;
    writeFileText(file, text) catch return false;
    return true;
}

fn windowsStdHandle(stream_id: win32.DWORD) ?std.Io.File {
    const handle = win32.GetStdHandle(stream_id) orelse return null;
    if (handle == win32.INVALID_HANDLE_VALUE) return null;
    return .{ .handle = handle, .flags = .{ .nonblocking = false } };
}

fn writeFileText(file: std.Io.File, text: []const u8) !void {
    var buffer: [4096]u8 = undefined;
    var writer = file.writer(io.get(), &buffer);
    try writer.interface.writeAll(text);
    try writer.interface.flush();
}

fn decodeKeySequence(allocator: std.mem.Allocator, text: []const u8) ![]u8 {
    var out: std.ArrayListUnmanaged(u8) = .empty;
    defer out.deinit(allocator);

    var i: usize = 0;
    while (i < text.len) {
        const ch = text[i];
        if (ch == '{') {
            const end = std.mem.indexOfScalarPos(u8, text, i + 1, '}') orelse return error.InvalidKeySequence;
            const token = try decodeKeyToken(allocator, text[i + 1 .. end]);
            defer allocator.free(token);
            try out.appendSlice(allocator, token);
            i = end + 1;
            continue;
        }
        if (ch == '\\') {
            const decoded = try decodeEscape(text, i);
            try out.appendSlice(allocator, decoded.value);
            i = decoded.next_index;
            continue;
        }
        try out.append(allocator, ch);
        i += 1;
    }

    return try out.toOwnedSlice(allocator);
}

const DecodedEscape = struct {
    value: []const u8,
    next_index: usize,
};

fn decodeEscape(text: []const u8, index: usize) !DecodedEscape {
    if (index + 1 >= text.len) return error.InvalidKeySequence;
    return switch (text[index + 1]) {
        'n' => .{ .value = "\n", .next_index = index + 2 },
        'r' => .{ .value = "\r", .next_index = index + 2 },
        't' => .{ .value = "\t", .next_index = index + 2 },
        'e' => .{ .value = "\x1b", .next_index = index + 2 },
        '\\' => .{ .value = "\\", .next_index = index + 2 },
        '"' => .{ .value = "\"", .next_index = index + 2 },
        '\'' => .{ .value = "'", .next_index = index + 2 },
        '{' => .{ .value = "{", .next_index = index + 2 },
        '}' => .{ .value = "}", .next_index = index + 2 },
        'x' => blk: {
            if (index + 3 >= text.len) return error.InvalidKeySequence;
            const byte = try std.fmt.parseInt(u8, text[index + 2 .. index + 4], 16);
            break :blk .{ .value = &[_]u8{byte}, .next_index = index + 4 };
        },
        else => error.InvalidKeySequence,
    };
}

fn decodeKeyToken(allocator: std.mem.Allocator, token_text: []const u8) ![]u8 {
    const raw = std.mem.trim(u8, token_text, " \t\r\n");
    if (raw.len == 0) return error.InvalidKeySequence;

    var normalized = try allocator.alloc(u8, raw.len);
    defer allocator.free(normalized);
    for (raw, 0..) |ch, index| {
        normalized[index] = switch (ch) {
            '_', ' ' => '-',
            else => std.ascii.toLower(ch),
        };
    }

    var parts: std.ArrayListUnmanaged([]const u8) = .empty;
    defer parts.deinit(allocator);
    var start: usize = 0;
    var index: usize = 0;
    while (index <= normalized.len) : (index += 1) {
        if (index == normalized.len or normalized[index] == '-') {
            if (index > start) try parts.append(allocator, normalized[start..index]);
            start = index + 1;
        }
    }
    if (parts.items.len == 0) return error.InvalidKeySequence;
    if (parts.items.len == 1) return try allocator.dupe(u8, try namedKeySequence(parts.items[0]));

    const key_name = parts.items[parts.items.len - 1];
    var ctrl = false;
    var alt = false;
    var shift = false;
    for (parts.items[0 .. parts.items.len - 1]) |part| {
        if (std.mem.eql(u8, part, "ctrl") or std.mem.eql(u8, part, "control") or std.mem.eql(u8, part, "c")) {
            ctrl = true;
            continue;
        }
        if (std.mem.eql(u8, part, "alt") or std.mem.eql(u8, part, "meta") or std.mem.eql(u8, part, "a") or std.mem.eql(u8, part, "m")) {
            alt = true;
            continue;
        }
        if (std.mem.eql(u8, part, "shift") or std.mem.eql(u8, part, "s")) {
            shift = true;
            continue;
        }
        return error.InvalidKeySequence;
    }
    if (shift and !ctrl and !alt and std.mem.eql(u8, key_name, "tab")) return try allocator.dupe(u8, "\x1b[Z");
    if (try modifiedNamedKey(allocator, key_name, ctrl, alt, shift)) |sequence| return sequence;
    const key_text = modifiedKeyText(key_name) orelse return error.InvalidKeySequence;

    var out: std.ArrayListUnmanaged(u8) = .empty;
    defer out.deinit(allocator);
    if (alt) try out.append(allocator, 0x1b);

    if (ctrl) {
        if (key_text.len != 1) return error.InvalidKeySequence;
        const upper = std.ascii.toUpper(key_text[0]);
        if (!(upper > '@' and upper < '`')) return error.InvalidKeySequence;
        try out.append(allocator, upper - '@');
        return try out.toOwnedSlice(allocator);
    }

    if (shift and key_text.len == 1 and key_text[0] >= 'a' and key_text[0] <= 'z') {
        try out.append(allocator, std.ascii.toUpper(key_text[0]));
        return try out.toOwnedSlice(allocator);
    }

    try out.appendSlice(allocator, key_text);
    return try out.toOwnedSlice(allocator);
}

/// xterm form of a modified cursor, editing, or function key: Ctrl+Up is
/// ESC[1;5A and Shift+Delete is ESC[3;2~.
fn modifiedNamedKey(allocator: std.mem.Allocator, key_name: []const u8, ctrl: bool, alt: bool, shift: bool) !?[]u8 {
    const plain = namedKeySequence(key_name) catch return null;
    if (plain.len < 3 or plain[0] != 0x1b) return null;
    const modifier = 1 + @as(u8, @intFromBool(shift)) + 2 * @as(u8, @intFromBool(alt)) + 4 * @as(u8, @intFromBool(ctrl));
    const final = plain[plain.len - 1];
    if (final == '~') return try std.fmt.allocPrint(allocator, "{s};{d}~", .{ plain[0 .. plain.len - 1], modifier });
    return try std.fmt.allocPrint(allocator, "\x1b[1;{d}{c}", .{ modifier, final });
}

fn modifiedKeyText(key_name: []const u8) ?[]const u8 {
    if (std.mem.eql(u8, key_name, "enter")) return "\r";
    if (std.mem.eql(u8, key_name, "tab")) return "\t";
    if (std.mem.eql(u8, key_name, "escape") or std.mem.eql(u8, key_name, "esc")) return "\x1b";
    if (std.mem.eql(u8, key_name, "space")) return " ";
    if (std.mem.eql(u8, key_name, "backspace")) return "\x7f";
    if (key_name.len == 1) return key_name;
    return null;
}

fn namedKeySequence(key_name: []const u8) ![]const u8 {
    if (std.mem.eql(u8, key_name, "up")) return "\x1b[A";
    if (std.mem.eql(u8, key_name, "down")) return "\x1b[B";
    if (std.mem.eql(u8, key_name, "right")) return "\x1b[C";
    if (std.mem.eql(u8, key_name, "left")) return "\x1b[D";
    if (std.mem.eql(u8, key_name, "home")) return "\x1b[H";
    if (std.mem.eql(u8, key_name, "end")) return "\x1b[F";
    if (std.mem.eql(u8, key_name, "pgup") or std.mem.eql(u8, key_name, "pageup")) return "\x1b[5~";
    if (std.mem.eql(u8, key_name, "pgdn") or std.mem.eql(u8, key_name, "pagedown")) return "\x1b[6~";
    if (std.mem.eql(u8, key_name, "enter")) return "\r";
    if (std.mem.eql(u8, key_name, "tab")) return "\t";
    if (std.mem.eql(u8, key_name, "escape") or std.mem.eql(u8, key_name, "esc")) return "\x1b";
    if (std.mem.eql(u8, key_name, "backspace")) return "\x7f";
    if (std.mem.eql(u8, key_name, "delete")) return "\x1b[3~";
    if (std.mem.eql(u8, key_name, "insert")) return "\x1b[2~";
    if (std.mem.eql(u8, key_name, "space")) return " ";
    if (std.mem.eql(u8, key_name, "f1")) return "\x1bOP";
    if (std.mem.eql(u8, key_name, "f2")) return "\x1bOQ";
    if (std.mem.eql(u8, key_name, "f3")) return "\x1bOR";
    if (std.mem.eql(u8, key_name, "f4")) return "\x1bOS";
    if (std.mem.eql(u8, key_name, "f5")) return "\x1b[15~";
    if (std.mem.eql(u8, key_name, "f6")) return "\x1b[17~";
    if (std.mem.eql(u8, key_name, "f7")) return "\x1b[18~";
    if (std.mem.eql(u8, key_name, "f8")) return "\x1b[19~";
    if (std.mem.eql(u8, key_name, "f9")) return "\x1b[20~";
    if (std.mem.eql(u8, key_name, "f10")) return "\x1b[21~";
    if (std.mem.eql(u8, key_name, "f11")) return "\x1b[23~";
    if (std.mem.eql(u8, key_name, "f12")) return "\x1b[24~";
    if (key_name.len == 1) return key_name;
    return error.InvalidKeySequence;
}

test "jsonWithPaneId appends pane id" {
    const payload = try jsonWithPaneId(std.testing.allocator, "{\"text\":\"hi\"}", 42);
    defer std.testing.allocator.free(payload);
    try std.testing.expectEqualStrings("{\"text\":\"hi\",\"id\":42}", payload);
}

test "pane bell accepts level and custom color flags" {
    var runner = Runner.init(std.testing.allocator, &.{});
    defer runner.deinit();

    var id: ?usize = null;
    var tag: ?[]const u8 = null;
    var level: ?[]const u8 = null;
    var color: ?[]const u8 = null;
    try runner.parsePaneBellFlags(&.{ "--level", "error", "--color", "#ff00aa", "--tag", "build" }, &id, &tag, &level, &color);

    try std.testing.expect(id == null);
    try std.testing.expectEqualStrings("build", tag.?);
    try std.testing.expectEqualStrings("error", level.?);
    try std.testing.expectEqualStrings("#ff00aa", color.?);
}

test "pane target flags parse scope filters and reject invalid combinations" {
    {
        var runner = Runner.init(std.testing.allocator, &.{});
        defer runner.deinit();
        var id: ?usize = null;
        var tag: ?[]const u8 = null;
        try runner.parseIdTag(&.{ "--tag", "scratch", "--scope", "tab", "--workspace", "3" }, &id, &tag);
        const query = try runner.paneQuery(tag);
        try std.testing.expectEqualStrings("scratch", query.tag.?);
        try std.testing.expectEqualStrings("tab", query.scope.?);
        try std.testing.expectEqual(@as(?usize, 3), query.workspace);
    }
    inline for (.{
        &.{ "--scope", "everything" },
        &.{ "--scope", "all", "--scope", "tab" },
        &.{"--workspace"},
    }) |args| {
        var runner = Runner.init(std.testing.allocator, &.{});
        defer runner.deinit();
        var id: ?usize = null;
        var tag: ?[]const u8 = null;
        try std.testing.expectError(error.CliFailed, runner.parseIdTag(args, &id, &tag));
    }
    inline for (.{
        &.{ "--tab", "0" },
        &.{ "--workspace", "1", "--tab", "2" },
        &.{ "--scope", "all", "--workspace", "1" },
        &.{ "--scope", "workspace", "--tab", "2" },
    }) |args| {
        var runner = Runner.init(std.testing.allocator, &.{});
        defer runner.deinit();
        var id: ?usize = null;
        var tag: ?[]const u8 = null;
        try runner.parseIdTag(args, &id, &tag);
        try std.testing.expectError(error.CliFailed, runner.paneQuery("scratch"));
    }
}

test "decodeKeySequence handles modifiers and escapes" {
    const decoded = try decodeKeySequence(std.testing.allocator, "{ctrl-c}{alt-x}\\n{f5}");
    defer std.testing.allocator.free(decoded);
    try std.testing.expectEqualStrings("\x03\x1bx\n\x1b[15~", decoded);
}

test "decodeKeySequence keeps modifiers on special keys" {
    const decoded = try decodeKeySequence(std.testing.allocator, "{S-Tab}{shift-tab}{C-c}{s-a}{C-Up}{A-S-left}{S-Delete}{C-PgDn}{S-f1}{C-f5}");
    defer std.testing.allocator.free(decoded);
    try std.testing.expectEqualStrings("\x1b[Z\x1b[Z\x03A\x1b[1;5A\x1b[1;4D\x1b[3;2~\x1b[6;5~\x1b[1;2P\x1b[15;5~", decoded);
}
