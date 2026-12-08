//! AgentPty client against a real `hollow-agent pty` (HOLLOW_TEST_AGENT).
const std = @import("std");
const io = @import("io.zig");
const agent = @import("pty/agent.zig");

fn agentPath() ![]u8 {
    return std.testing.environ.getAlloc(std.testing.allocator, "HOLLOW_TEST_AGENT") catch |err| switch (err) {
        error.EnvironmentVariableMissing => error.SkipZigTest,
        else => err,
    };
}

fn request(shell: [:0]const u8, host: agent.Host) agent.Request {
    return .{
        .shell = shell,
        .cols = 80,
        .rows = 24,
        .cwd = "/",
        .env_block = "HOLLOW_TEST_VALUE=from-client\x00\x00",
        .launch_command = null,
        .host = host,
    };
}

/// Runs the preinstalled test agent locally (no connector).
fn local(path: []const u8) agent.Host {
    return .{ .agent = .{ .path = path } };
}

fn multiplex(path: []const u8) agent.Host {
    return .{ .agent = .{ .path = path }, .multiplex = .{} };
}

test "background one-shot shell preserves failures and direct argv bypasses expansion on both agent transports" {
    const path = try agentPath();
    defer std.testing.allocator.free(path);
    for ([_]agent.Host{ local(path), multiplex(path) }) |host| {
        var shell_request = request("/bin/sh", host);
        shell_request.launch_command = .{ .command = "printf 'job-failed\\n'; exit 7", .one_shot = true };
        var shell = try agent.AgentPty.init(std.testing.allocator, shell_request, .{});
        defer shell.closeAndJoin();
        try std.testing.expect(!shell.fallbackAllowed());
        try shell.start();
        var out: std.ArrayList(u8) = .empty;
        defer out.deinit(std.testing.allocator);
        try readUntil(&shell, &out, "job-failed\r\n");
        try std.testing.expectEqual(@as(?u32, 7), try waitExit(&shell));
        var direct_request = request("/bin/sh", host);
        direct_request.launch_command = .{ .argv = &.{ "/usr/bin/printf", "<%s>\\n", "$HOME; & *", "" } };
        var direct = try agent.AgentPty.init(std.testing.allocator, direct_request, .{});
        defer direct.closeAndJoin();
        try direct.start();
        out.clearRetainingCapacity();
        try readUntil(&direct, &out, "<$HOME; & *>\r\n<>\r\n");
        try std.testing.expectEqual(@as(?u32, 0), try waitExit(&direct));
    }
}

test "user shell jobs load startup and preserve argv on dedicated and mux agents" {
    const a = std.testing.allocator;
    const path = try agentPath();
    defer a.free(path);
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    try tmp.dir.writeFile(io.get(), .{ .sub_path = ".bashrc", .data = "export HOLLOW_JOB_STARTUP=loaded\n" });
    const home = try tmp.dir.realPathFileAlloc(io.get(), ".", a);
    defer a.free(home);
    const env = try std.fmt.allocPrint(a, "HOME={s}\x00\x00", .{home});
    defer a.free(env);
    for ([_]agent.Host{ local(path), multiplex(path) }) |host| {
        // Explicit WSL inner shell selection also works in this local fixture.
        var req = request("wsl.exe --exec /bin/bash", host);
        req.env_block = env;
        req.launch_command = .{
            .argv = &.{ "/bin/sh", "-c", "printf '<%s>\\n' \"$HOLLOW_JOB_STARTUP\" \"$@\"; exit 7", "job", "$HOME; & *", "quote'\\tail", "" },
            .one_shot = true,
            .user_shell = true,
        };
        var pty = try agent.AgentPty.init(a, req, .{});
        defer pty.closeAndJoin();
        try pty.start();
        var output: std.ArrayList(u8) = .empty;
        defer output.deinit(a);
        try readUntil(&pty, &output, "<loaded>\r\n<$HOME; & *>\r\n<quote'\\tail>\r\n<>\r\n");
        try std.testing.expectEqual(@as(?u32, 7), try waitExit(&pty));
    }
}

test "explicit interactive and login shells report commands on dedicated and mux agents" {
    const a = std.testing.allocator;
    const path = try agentPath();
    defer a.free(path);
    var home = std.testing.tmpDir(.{});
    defer home.cleanup();
    const startup = "PS1='HOLLOW_READY> '\nnvim() { read -r reply; }\n";
    try home.dir.writeFile(io.get(), .{ .sub_path = ".bashrc", .data = startup });
    try home.dir.writeFile(io.get(), .{ .sub_path = ".bash_profile", .data = "source \"$HOME/.bashrc\"\n" });
    try home.dir.writeFile(io.get(), .{ .sub_path = ".zshrc", .data = startup });
    const dir = try home.dir.realPathFileAlloc(io.get(), ".", a);
    defer a.free(dir);
    const env = try std.fmt.allocPrint(a, "HOME={s}\x00ZDOTDIR={s}\x00HOLLOW_TRANSPORT=osc\x00\x00", .{ dir, dir });
    defer a.free(env);
    for ([_]agent.Host{ local(path), multiplex(path) }) |host| {
        for ([_][:0]const u8{ "/bin/bash -i", "/bin/bash -l", "/bin/bash --login", "/bin/bash -il", "/bin/zsh -l" }) |shell_command| {
            if (std.mem.startsWith(u8, shell_command, "/bin/zsh")) {
                std.Io.Dir.accessAbsolute(io.get(), "/bin/zsh", .{}) catch continue;
            }
            // The PTY client only forwards explicit WSL inner-shell argv;
            // ordinary shell hints otherwise select the guest default shell.
            const explicit_shell = try std.fmt.allocPrintSentinel(a, "wsl.exe --exec {s}", .{shell_command}, 0);
            defer a.free(explicit_shell);
            var req = request(explicit_shell, host);
            req.env_block = env;
            var pty = try agent.AgentPty.init(a, req, .{});
            defer pty.closeAndJoin();
            try pty.start();
            var output: std.ArrayList(u8) = .empty;
            defer output.deinit(a);
            try readUntil(&pty, &output, "HOLLOW_READY>");
            if (std.mem.startsWith(u8, shell_command, "/bin/zsh")) {
                // Other terminal apps may drop HOLLOW_* but inherit ZDOTDIR.
                // Both the normal environment and an inherited wrapper path
                // must start a child shell without trying to source /zsh.zsh.
                for ([_][]const u8{ "", "ZDOTDIR=\"$HOLLOW_SHELL_INTEGRATION_DIR/zsh\" " }) |override| {
                    const command = try std.fmt.allocPrint(
                        a,
                        "env -u HOLLOW_SHELL_INTEGRATION_DIR -u HOLLOW_ORIGINAL_ZDOTDIR -u HOLLOW_PANE_ID -u HOLLOW_TRANSPORT {s}/bin/zsh -ic '[[ $ZDOTDIR == $HOME ]] && printf \"CHILD_%s\\n\" CLEAN'\n",
                        .{override},
                    );
                    defer a.free(command);
                    output.clearRetainingCapacity();
                    try pty.writeAll(command);
                    try readUntil(&pty, &output, "CHILD_CLEAN\r\n");
                    try std.testing.expect(std.mem.indexOf(u8, output.items, "no such file or directory") == null);
                    try readUntil(&pty, &output, "HOLLOW_READY>");
                }
            }
            output.clearRetainingCapacity();
            try pty.writeAll("nvim\n");
            try readUntil(&pty, &output, "\"command\":\"nvim\"");
            try std.testing.expect(std.mem.indexOf(u8, output.items, "\"name\":\"command_started\"") != null);
        }
    }
}

test "bash login selects one profile and restores ENV before user startup" {
    const a = std.testing.allocator;
    const path = try agentPath();
    defer a.free(path);
    const profiles = [_][]const u8{ ".bash_profile", ".bash_login", ".profile" };
    const inherited_env = std.testing.environ.getAlloc(a, "ENV") catch |err| switch (err) {
        error.EnvironmentVariableMissing => null,
        else => return err,
    };
    defer if (inherited_env) |value| a.free(value);
    const inherited_history = std.testing.environ.getAlloc(a, "HISTFILE") catch |err| switch (err) {
        error.EnvironmentVariableMissing => null,
        else => return err,
    };
    defer if (inherited_history) |value| a.free(value);
    for (profiles, 0..) |_, selected| {
        var home = std.testing.tmpDir(.{});
        defer home.cleanup();
        const dir = try home.dir.realPathFileAlloc(io.get(), ".", a);
        defer a.free(dir);
        for (profiles[selected..], selected..) |profile, index| {
            const data = try std.fmt.allocPrint(
                a,
                "HOLLOW_TEST_SELECTED={d}\n" ++
                    "PS1='LOGIN_READY> '\n" ++
                    "nvim() {{ [[ $HOLLOW_TEST_SELECTED == $HOLLOW_EXPECTED_PROFILE && ${{ENV-unset}} == $HOLLOW_EXPECTED_ENV && $HISTFILE == $HOLLOW_EXPECTED_HISTFILE ]] && shopt -q login_shell && ! shopt -qo posix || return 1; printf 'LOGIN_PROFILE_OK\\n'; read -r reply; }}\n",
                .{index},
            );
            defer a.free(data);
            try home.dir.writeFile(io.get(), .{ .sub_path = profile, .data = data });
        }
        // Unlike non-login shells, a login shell must not read .bashrc unless
        // the selected profile chooses to source it.
        try home.dir.writeFile(io.get(), .{ .sub_path = ".bashrc", .data = "HOLLOW_TEST_SELECTED=unexpected-rc\n" });
        try home.dir.writeFile(io.get(), .{ .sub_path = ".bash_logout", .data = "printf 'logout\\n' > \"$HOME/logout\"\n" });
        const expected_env: []const u8 = switch (selected) {
            0 => inherited_env orelse "unset",
            1 => "",
            else => "user env",
        };
        const env_suffix: []const u8 = switch (selected) {
            0 => "",
            1 => "ENV=\x00",
            else => "ENV=user env\x00",
        };
        const default_history = try std.fs.path.join(a, &.{ dir, ".bash_history" });
        defer a.free(default_history);
        const env = try std.fmt.allocPrint(
            a,
            "HOME={s}\x00HOLLOW_TRANSPORT=osc\x00HOLLOW_EXPECTED_PROFILE={d}\x00HOLLOW_EXPECTED_ENV={s}\x00HOLLOW_EXPECTED_HISTFILE={s}\x00{s}\x00",
            .{ dir, selected, expected_env, inherited_history orelse default_history, env_suffix },
        );
        defer a.free(env);
        var req = request("wsl.exe --exec /bin/bash -l", local(path));
        req.env_block = env;
        var pty = try agent.AgentPty.init(a, req, .{});
        defer pty.closeAndJoin();
        try pty.start();
        var output: std.ArrayList(u8) = .empty;
        defer output.deinit(a);
        try readUntil(&pty, &output, "LOGIN_READY>");
        output.clearRetainingCapacity();
        try pty.writeAll("nvim\n");
        try readUntil(&pty, &output, "LOGIN_PROFILE_OK");
        try std.testing.expect(std.mem.indexOf(u8, output.items, "\"command\":\"nvim\"") != null);
        try pty.writeAll("\nexit\n");
        try std.testing.expectEqual(@as(?u32, 0), try waitExit(&pty));
        const logout = try home.dir.readFileAlloc(io.get(), "logout", a, .limited(100));
        defer a.free(logout);
        try std.testing.expectEqualStrings("logout\n", logout);
    }
}

test "closing the last mux pane joins the shared reader and worker" {
    const path = try agentPath();
    defer std.testing.allocator.free(path);
    var pty = try agent.AgentPty.init(std.testing.allocator, request("/bin/sh", multiplex(path)), .{});
    defer pty.closeAndJoin();
    try pty.start();
    const connection = pty.session.mux_connection.?;
    _ = connection.refs.fetchAdd(1, .monotonic);
    defer connection.unref();
    pty.closeAndJoin();
    connection.mutex.lock();
    defer connection.mutex.unlock();
    try std.testing.expect(connection.finished);
    try std.testing.expect(connection.reader_done);
    for (connection.sessions) |session| try std.testing.expect(session == null);
}

test "mux panes reuse a connector and isolate env resize input exit and close" {
    const path = try agentPath();
    defer std.testing.allocator.free(path);
    var first = try agent.AgentPty.init(std.testing.allocator, request("/bin/sh", multiplex(path)), .{});
    defer first.closeAndJoin();
    try first.start();
    var second_request = request("/bin/sh", multiplex(path));
    second_request.env_block = "HOLLOW_TEST_VALUE=second\x00\x00";
    var second = try agent.AgentPty.init(std.testing.allocator, second_request, .{});
    defer second.closeAndJoin();
    try second.writeAll("stty size; echo v=$HOLLOW_TEST_VALUE\n");
    second.resize(123, 45, null);
    try second.start();
    try std.testing.expect(first.session.mux_connection == second.session.mux_connection);
    var out: std.ArrayList(u8) = .empty;
    defer out.deinit(std.testing.allocator);
    try readUntil(&second, &out, "45 123");
    try readUntil(&second, &out, "v=second");
    try first.writeAll("echo v=$HOLLOW_TEST_VALUE\n");
    out.clearRetainingCapacity();
    try readUntil(&first, &out, "v=from-client");
    first.closeAndJoin();
    try second.writeAll("echo survivor; exit 7\n");
    out.clearRetainingCapacity();
    try readUntil(&second, &out, "survivor\r\n");
    try std.testing.expectEqual(@as(?u32, 7), try waitExit(&second));
}

test "mux blocked output consumer never blocks a sibling and bounds unread bytes" {
    const path = try agentPath();
    defer std.testing.allocator.free(path);
    var flood_request = request("/bin/sh", multiplex(path));
    flood_request.launch_command = .{ .command = "exec yes flood" };
    var flood = try agent.AgentPty.init(std.testing.allocator, flood_request, .{});
    defer flood.closeAndJoin();
    try flood.start();
    var echo = try agent.AgentPty.init(std.testing.allocator, request("/bin/sh", multiplex(path)), .{});
    defer echo.closeAndJoin();
    try echo.start();
    const deadline = io.nanoTimestamp() + 10 * std.time.ns_per_s;
    while (flood.pendingOutputBytes() < @import("pty/agent_mux.zig").output_limit) {
        if (io.nanoTimestamp() > deadline) return error.Timeout;
        try std.Io.sleep(io.get(), .fromMilliseconds(5), .awake);
    }
    echo.setFocused(true);
    try echo.writeAll("echo independent; exit\n");
    var out: std.ArrayList(u8) = .empty;
    defer out.deinit(std.testing.allocator);
    try readUntil(&echo, &out, "independent\r\n");
    try std.testing.expectEqual(@as(usize, @import("pty/agent_mux.zig").output_limit), flood.pendingOutputBytes());
    try std.testing.expectEqual(@as(?u32, 0), try waitExit(&echo));
}

test "mux spawn error stays isolated and a later pane reuses live connection" {
    const path = try agentPath();
    defer std.testing.allocator.free(path);
    var survivor = try agent.AgentPty.init(std.testing.allocator, request("/bin/sh", multiplex(path)), .{});
    defer survivor.closeAndJoin();
    try survivor.start();
    const bad_request = request("wsl.exe --exec /nonexistent/hollow-test-shell", multiplex(path));
    var bad = try agent.AgentPty.init(std.testing.allocator, bad_request, .{});
    defer bad.closeAndJoin();
    try bad.start();
    try std.testing.expectEqual(@as(?u32, agent.failure_status), try waitExit(&bad));
    bad.closeAndJoin();
    var later = try agent.AgentPty.init(std.testing.allocator, request("/bin/sh", multiplex(path)), .{});
    defer later.closeAndJoin();
    try later.start();
    try std.testing.expect(survivor.session.mux_connection == later.session.mux_connection);
    try survivor.writeAll("echo still-alive; exit\n");
    var out: std.ArrayList(u8) = .empty;
    defer out.deinit(std.testing.allocator);
    try readUntil(&survivor, &out, "still-alive\r\n");
}

test "mux connection loss fails siblings without restarting shells" {
    const path = try agentPath();
    defer std.testing.allocator.free(path);
    var first = try agent.AgentPty.init(std.testing.allocator, request("/bin/sh", multiplex(path)), .{});
    defer first.closeAndJoin();
    try first.start();
    var second = try agent.AgentPty.init(std.testing.allocator, request("/bin/sh", multiplex(path)), .{});
    defer second.closeAndJoin();
    try second.start();
    try second.writeAll("echo READY\n");
    var out: std.ArrayList(u8) = .empty;
    defer out.deinit(std.testing.allocator);
    try readUntil(&second, &out, "READY\r\n");
    const connection = first.session.mux_connection.?;
    connection.mutex.lock();
    @import("host/deploy.zig").terminate(connection.child.?);
    connection.mutex.unlock();
    try std.testing.expectEqual(@as(?u32, agent.failure_status), try waitExit(&first));
    try std.testing.expectEqual(@as(?u32, agent.failure_status), try waitExit(&second));
    try std.testing.expect(!first.wantsFallback());
    try std.testing.expect(!second.wantsFallback());
    var replacement = try agent.AgentPty.init(std.testing.allocator, request("/bin/sh", multiplex(path)), .{});
    defer replacement.closeAndJoin();
    try replacement.start();
    try std.testing.expect(replacement.session.mux_connection != connection);
}

test "mux identity separates connectors and tuning and bounds input admission" {
    const path = try agentPath();
    defer std.testing.allocator.free(path);
    var first = try agent.AgentPty.init(std.testing.allocator, request("/bin/sh", multiplex(path)), .{});
    defer first.closeAndJoin();
    try first.start();
    var host = multiplex(path);
    host.connector.argv = &.{ "env", "HOLLOW_TEST_VALUE=connector" };
    var second = try agent.AgentPty.init(std.testing.allocator, request("/bin/sh", host), .{});
    defer second.closeAndJoin();
    try second.start();
    try std.testing.expect(first.session.mux_connection != second.session.mux_connection);
    host = multiplex(path);
    host.multiplex.?.batch_jobs = 1;
    var third = try agent.AgentPty.init(std.testing.allocator, request("/bin/sh", host), .{});
    defer third.closeAndJoin();
    try third.start();
    try std.testing.expect(first.session.mux_connection != third.session.mux_connection);
    var queued = try agent.AgentPty.init(std.testing.allocator, request("/bin/sh", host), .{});
    defer queued.closeAndJoin();
    const bytes = try std.testing.allocator.alloc(u8, 4 * 1024 * 1024);
    defer std.testing.allocator.free(bytes);
    @memset(bytes, 'x');
    try queued.writeAll(bytes);
    try std.testing.expectError(error.InputQueueFull, queued.writeAll("x"));
}

test "mux silent hello and close during bootstrap are bounded" {
    var host: agent.Host = .{
        .connector = .{ .argv = &.{ "/bin/sh", "-c", "exec sleep 30", "x" } },
        .agent = .{ .path = "/agent", .timeout_ms = 150 },
        .multiplex = .{},
    };
    var pty = try agent.AgentPty.init(std.testing.allocator, request("/bin/sh", host), .{});
    defer pty.closeAndJoin();
    try pty.start();
    try std.testing.expectEqual(@as(?u32, agent.failure_status), try waitExit(&pty));
    host.agent.timeout_ms = 60000;
    var closing = try agent.AgentPty.init(std.testing.allocator, request("/bin/sh", host), .{});
    try closing.start();
    const started = io.nanoTimestamp();
    closing.closeAndJoin();
    try std.testing.expect(io.nanoTimestamp() - started < 4 * std.time.ns_per_s);
}

test "mux binary output crosses many credit windows without loss" {
    const path = try agentPath();
    defer std.testing.allocator.free(path);
    const req = request("wsl.exe --exec python3 -c 'import os,tty; tty.setraw(0); os.write(1,bytes(range(256))*4096)'", multiplex(path));
    var pty = try agent.AgentPty.init(std.testing.allocator, req, .{});
    defer pty.closeAndJoin();
    try pty.start();
    const deadline = io.nanoTimestamp() + 10 * std.time.ns_per_s;
    var offset: usize = 0;
    var bytes: [8192]u8 = undefined;
    while (pty.isAlive()) {
        if (io.nanoTimestamp() > deadline) return error.Timeout;
        const n = try pty.read(&bytes);
        for (bytes[0..n]) |byte| {
            try std.testing.expectEqual(@as(u8, @truncate(offset)), byte);
            offset += 1;
        }
        if (n == 0) try std.Io.sleep(io.get(), .fromMilliseconds(1), .awake);
    }
    try std.testing.expectEqual(@as(usize, 1024 * 1024), offset);
    try std.testing.expectEqual(@as(?u32, 0), pty.exitStatus());
}

test "mux full read-ahead budget cannot steal an interactive sibling window" {
    const path = try agentPath();
    defer std.testing.allocator.free(path);
    var floods: [8]agent.AgentPty = undefined;
    var initialized: usize = 0;
    defer @import("pty/agent_mux.zig").shutdown();
    defer for (floods[0..initialized]) |*pane| pane.close();
    for (&floods) |*pane| {
        const req = request("wsl.exe --exec /usr/bin/yes flood", multiplex(path));
        pane.* = try agent.AgentPty.init(std.testing.allocator, req, .{});
        initialized += 1;
        try pane.start();
    }
    const req = request("wsl.exe --exec python3 -c \"import os,tty;tty.setraw(0);os.write(1,b'R');exec('while True:\\n data=os.read(0,4096)\\n os.write(1,data)')\"", multiplex(path));
    var echo = try agent.AgentPty.init(std.testing.allocator, req, .{});
    defer echo.closeAndJoin();
    try echo.start();
    var ready: std.ArrayList(u8) = .empty;
    defer ready.deinit(std.testing.allocator);
    try readUntil(&echo, &ready, "R");
    echo.setFocused(true);
    const c = echo.session.mux_connection.?;
    const deadline = io.nanoTimestamp() + 10 * std.time.ns_per_s;
    while (true) {
        c.mutex.lock();
        const reserved = c.output_reserved;
        c.mutex.unlock();
        if (reserved == @import("pty/agent_mux.zig").output_budget) break;
        if (io.nanoTimestamp() > deadline) return error.Timeout;
        try std.Io.sleep(io.get(), .fromMilliseconds(5), .awake);
    }
    const bytes = try std.testing.allocator.alloc(u8, 256 * 1024);
    defer std.testing.allocator.free(bytes);
    @memset(bytes, 'q');
    try echo.writeAll(bytes);
    var received: usize = 0;
    var buf: [8192]u8 = undefined;
    while (received < bytes.len) {
        if (io.nanoTimestamp() > deadline) return error.Timeout;
        const n = try echo.read(&buf);
        for (buf[0..n]) |byte| try std.testing.expectEqual(@as(u8, 'q'), byte);
        received += n;
        if (n == 0) try std.Io.sleep(io.get(), .fromMilliseconds(1), .awake);
    }
    c.mutex.lock();
    const high = c.output_high_water;
    c.mutex.unlock();
    try std.testing.expect(high <= @import("pty/agent_mux.zig").output_budget);
    try std.testing.expectEqual(bytes.len, received);
}

test "mux spills at 32 streams and application shutdown drains shared workers" {
    const path = try agentPath();
    defer std.testing.allocator.free(path);
    var panes: [33]agent.AgentPty = undefined;
    var initialized: usize = 0;
    defer for (panes[0..initialized]) |*pty| pty.closeAndJoin();
    for (&panes) |*pty| {
        pty.* = try agent.AgentPty.init(std.testing.allocator, request("/bin/sh", multiplex(path)), .{});
        initialized += 1;
        try pty.start();
    }
    try std.testing.expect(panes[0].session.mux_connection == panes[31].session.mux_connection);
    try std.testing.expect(panes[0].session.mux_connection != panes[32].session.mux_connection);
    const started = io.nanoTimestamp();
    @import("pty/agent_mux.zig").shutdown();
    try std.testing.expect(io.nanoTimestamp() - started < 4 * std.time.ns_per_s);
    for (&panes) |*pty| try std.testing.expectEqual(@as(?u32, agent.failure_status), pty.exitStatus());
}

/// Reads until `needle` appears or the session ends; returns everything read.
fn readUntil(pty: *agent.AgentPty, out: *std.ArrayList(u8), needle: []const u8) !void {
    const deadline = io.nanoTimestamp() + 10 * std.time.ns_per_s;
    var buf: [4096]u8 = undefined;
    while (std.mem.indexOf(u8, out.items, needle) == null) {
        if (io.nanoTimestamp() > deadline) {
            std.debug.print("timed out waiting for {s}; got: {s}\n", .{ needle, out.items });
            return error.Timeout;
        }
        const n = try pty.read(&buf);
        if (n > 0) {
            try out.appendSlice(std.testing.allocator, buf[0..n]);
            continue;
        }
        if (!pty.isAlive()) return error.EndOfStream;
        try std.Io.sleep(io.get(), .fromMilliseconds(5), .awake);
    }
}

fn waitExit(pty: *agent.AgentPty) !?u32 {
    const deadline = io.nanoTimestamp() + 10 * std.time.ns_per_s;
    var buf: [4096]u8 = undefined;
    while (pty.isAlive()) {
        if (io.nanoTimestamp() > deadline) return error.Timeout;
        if (try pty.read(&buf) == 0) try std.Io.sleep(io.get(), .fromMilliseconds(5), .awake);
    }
    return pty.exitStatus();
}

test "agent pty runs a shell with env, size, resize, input and exit status" {
    const path = try agentPath();
    defer std.testing.allocator.free(path);
    var pty = try agent.AgentPty.init(std.testing.allocator, request("/bin/sh", local(path)), .{});
    defer pty.closeAndJoin();
    // Input and resizes before the agent starts are buffered and replayed.
    try pty.writeAll("stty size; echo \"v=$HOLLOW_TEST_VALUE\"\n");
    pty.resize(100, 30, null);
    try pty.start();
    try std.testing.expect(pty.isAlive());

    var out: std.ArrayList(u8) = .empty;
    defer out.deinit(std.testing.allocator);
    try readUntil(&pty, &out, "30 100");
    try readUntil(&pty, &out, "v=from-client");

    pty.resize(120, 40, .{ .width = 9, .height = 18 });
    try pty.writeAll("stty size\n");
    try readUntil(&pty, &out, "40 120");

    try pty.writeAll("exit 7\n");
    try std.testing.expectEqual(@as(?u32, 7), try waitExit(&pty));
}

test "agent pty close hangs up a running shell" {
    const path = try agentPath();
    defer std.testing.allocator.free(path);
    var pty = try agent.AgentPty.init(std.testing.allocator, request("/bin/sh", local(path)), .{});
    try pty.start();
    var out: std.ArrayList(u8) = .empty;
    defer out.deinit(std.testing.allocator);
    try pty.writeAll("echo ready\n");
    try readUntil(&pty, &out, "ready\r\n");
    const started = io.nanoTimestamp();
    pty.closeAndJoin();
    try std.testing.expect(io.nanoTimestamp() - started < 2 * std.time.ns_per_s);
}

fn sha256Hex(path: []const u8) ![64]u8 {
    const bytes = try std.Io.Dir.cwd().readFileAlloc(io.get(), path, std.testing.allocator, .unlimited);
    defer std.testing.allocator.free(bytes);
    var digest: [32]u8 = undefined;
    std.crypto.hash.sha2.Sha256.hash(bytes, &digest, .{});
    return std.fmt.bytesToHex(digest, .lower);
}

test "agent pty bootstraps the agent into the host cache, then reuses it" {
    const path = try agentPath();
    defer std.testing.allocator.free(path);
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const home = try tmp.dir.realPathFileAlloc(io.get(), ".", std.testing.allocator);
    defer std.testing.allocator.free(home);
    const home_env = try std.fmt.allocPrint(std.testing.allocator, "HOME={s}", .{home});
    defer std.testing.allocator.free(home_env);
    const sum = try sha256Hex(path);
    var host: agent.Host = .{ .connector = .{ .argv = &.{ "env", home_env } } };
    host.agent.artifacts.set(.x86_64, .{ .path = path, .sha256 = &sum });
    host.agent.artifacts.set(.aarch64, .{ .path = path, .sha256 = &sum });

    for (0..2) |round| {
        var pty = try agent.AgentPty.init(std.testing.allocator, request("/bin/sh", host), .{});
        defer pty.closeAndJoin();
        try pty.start();
        var out: std.ArrayList(u8) = .empty;
        defer out.deinit(std.testing.allocator);
        try pty.writeAll("echo \"home=$HOME\"; exit 3\n");
        try readUntil(&pty, &out, "home=");
        try std.testing.expectEqual(@as(?u32, 3), try waitExit(&pty));
        if (round == 0) {
            // Deleting the install makes the cached path stale; the next pane
            // must notice and bootstrap again.
            const arch = if (@import("builtin").cpu.arch == .aarch64) "aarch64" else "x86_64";
            const installed = try std.fmt.allocPrint(std.testing.allocator, ".cache/hollow/agents/linux-{s}/{s}/hollow-agent", .{ arch, &sum });
            defer std.testing.allocator.free(installed);
            try tmp.dir.deleteFile(io.get(), installed);
        }
    }
}

test "agent pty reports a checksum mismatch" {
    const path = try agentPath();
    defer std.testing.allocator.free(path);
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const home = try tmp.dir.realPathFileAlloc(io.get(), ".", std.testing.allocator);
    defer std.testing.allocator.free(home);
    const home_env = try std.fmt.allocPrint(std.testing.allocator, "HOME={s}", .{home});
    defer std.testing.allocator.free(home_env);
    var host: agent.Host = .{ .connector = .{ .argv = &.{ "env", home_env } } };
    const wrong = &@as([64:0]u8, @splat('0'));
    host.agent.artifacts.set(.x86_64, .{ .path = path, .sha256 = wrong });
    host.agent.artifacts.set(.aarch64, .{ .path = path, .sha256 = wrong });
    var pty = try agent.AgentPty.init(std.testing.allocator, request("/bin/sh", host), .{});
    defer pty.closeAndJoin();
    try pty.start();
    var out: std.ArrayList(u8) = .empty;
    defer out.deinit(std.testing.allocator);
    try std.testing.expectError(error.EndOfStream, readUntil(&pty, &out, "never"));
    try std.testing.expect(std.mem.indexOf(u8, out.items, "checksum mismatch") != null);
}

test "unreachable implicit host requests native fallback with queued input" {
    var host: agent.Host = .{ .connector = .{ .argv = &.{"/bin/false"} }, .fallback = true };
    host.agent.artifacts.set(.x86_64, .{ .path = "/nonexistent", .sha256 = &@as([64:0]u8, @splat('0')) });
    var pty = try agent.AgentPty.init(std.testing.allocator, request("/bin/sh", host), .{});
    defer pty.closeAndJoin();
    try pty.writeAll("typed early");
    try pty.start();
    const deadline = io.nanoTimestamp() + 5 * std.time.ns_per_s;
    while (!pty.wantsFallback()) {
        if (io.nanoTimestamp() > deadline) return error.Timeout;
        try std.Io.sleep(io.get(), .fromMilliseconds(1), .awake);
    }
    const queued = try pty.takeQueuedInput(std.testing.allocator);
    defer std.testing.allocator.free(queued);
    try std.testing.expectEqualStrings("typed early", queued);
    try std.testing.expectEqualStrings("/bin/sh", pty.fallback_spec.shell);
}

test "explicit host failure reports in the pane and exits" {
    var pty = try agent.AgentPty.init(std.testing.allocator, request("/bin/sh", .{ .connector = .{ .argv = &.{"/nonexistent/hollow-connector"} }, .agent = .{ .path = "/agent" } }), .{});
    defer pty.closeAndJoin();
    try pty.start();
    var out: std.ArrayList(u8) = .empty;
    defer out.deinit(std.testing.allocator);
    try std.testing.expectError(error.EndOfStream, readUntil(&pty, &out, "never"));
    try std.testing.expect(std.mem.indexOf(u8, out.items, "[hollow]") != null);
    try std.testing.expectEqual(@as(?u32, agent.failure_status), pty.exitStatus());
    try std.testing.expect(!pty.wantsFallback());
}

test "a Lua descriptor error is shown in the pane" {
    var pty = try agent.AgentPty.init(std.testing.allocator, request("/bin/sh", .{ .error_message = "destination must be an SSH alias" }), .{});
    defer pty.closeAndJoin();
    try pty.start();
    var out: std.ArrayList(u8) = .empty;
    defer out.deinit(std.testing.allocator);
    try std.testing.expectError(error.EndOfStream, readUntil(&pty, &out, "never"));
    try std.testing.expect(std.mem.indexOf(u8, out.items, "destination must be an SSH alias") != null);
}

test "a stalled bootstrap is bounded by the host timeout and by close" {
    var host: agent.Host = .{ .connector = .{ .argv = &.{ "/bin/sh", "-c", "exec sleep 30", "x" } }, .agent = .{ .timeout_ms = 200 } };
    host.agent.artifacts.set(.x86_64, .{ .path = "/nonexistent", .sha256 = &@as([64:0]u8, @splat('0')) });
    var pty = try agent.AgentPty.init(std.testing.allocator, request("/bin/sh", host), .{});
    defer pty.closeAndJoin();
    try pty.start();
    var out: std.ArrayList(u8) = .empty;
    defer out.deinit(std.testing.allocator);
    try std.testing.expectError(error.EndOfStream, readUntil(&pty, &out, "never"));
    try std.testing.expect(std.mem.indexOf(u8, out.items, "timed out") != null);

    host.agent.timeout_ms = 60_000;
    var stalled = try agent.AgentPty.init(std.testing.allocator, request("/bin/sh", host), .{});
    try stalled.start();
    try std.Io.sleep(io.get(), .fromMilliseconds(50), .awake);
    const started = io.nanoTimestamp();
    stalled.closeAndJoin();
    try std.testing.expect(io.nanoTimestamp() - started < 2 * std.time.ns_per_s);
}

test "agent shutdown cancels reads when connector descendants retain stdout" {
    if (@import("builtin").os.tag != .linux) return error.SkipZigTest;
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const directory = try tmp.dir.realPathFileAlloc(io.get(), ".", std.testing.allocator);
    defer std.testing.allocator.free(directory);
    const marker = try std.fs.path.join(std.testing.allocator, &.{ directory, "holder-pid" });
    defer std.testing.allocator.free(marker);
    const script =
        \\import pathlib,subprocess,sys,time
        \\child=subprocess.Popen(['sleep','30'])
        \\pathlib.Path(sys.argv[1]).write_text(str(child.pid))
        \\time.sleep(30)
    ;
    const Mode = enum { dedicated, mux_pane, mux_app };
    for ([_]Mode{ .dedicated, .mux_pane, .mux_app }) |mode| {
        var host: agent.Host = .{
            .connector = .{ .argv = &.{ "python3", "-c", script, marker } },
            .agent = .{ .path = "/unused-agent" },
        };
        if (mode != .dedicated) host.multiplex = .{};
        var pty = try agent.AgentPty.init(std.testing.allocator, request("/bin/sh", host), .{});
        defer pty.closeAndJoin();
        try pty.start();
        const deadline = io.nanoTimestamp() + 5 * std.time.ns_per_s;
        const holder_pid = while (true) {
            if (tmp.dir.readFileAlloc(io.get(), "holder-pid", std.testing.allocator, .limited(64))) |bytes| {
                defer std.testing.allocator.free(bytes);
                if (bytes.len != 0) break try std.fmt.parseInt(std.posix.pid_t, bytes, 10);
            } else |err| switch (err) {
                error.FileNotFound => {},
                else => return err,
            }
            if (io.nanoTimestamp() >= deadline) return error.Timeout;
            try std.Io.sleep(io.get(), .fromMilliseconds(5), .awake);
        };
        defer std.posix.kill(holder_pid, .KILL) catch {};
        const started = io.nanoTimestamp();
        if (mode == .mux_app) {
            pty.close();
            @import("pty/agent_mux.zig").shutdown();
        } else {
            pty.closeAndJoin();
            if (mode == .mux_pane) @import("pty/agent_mux.zig").shutdown();
        }
        try std.testing.expect(io.nanoTimestamp() - started < 5 * std.time.ns_per_s);
        try tmp.dir.deleteFile(io.get(), "holder-pid");
    }
}

test "agent pty close is bounded while output is backpressured" {
    const path = try agentPath();
    defer std.testing.allocator.free(path);
    var flood = request("/bin/sh", local(path));
    flood.launch_command = .{ .command = "yes hollow" };
    var pty = try agent.AgentPty.init(std.testing.allocator, flood, .{});
    try pty.start();
    const deadline = io.nanoTimestamp() + 10 * std.time.ns_per_s;
    while (pty.pendingOutputBytes() < 1024 * 1024) {
        if (io.nanoTimestamp() > deadline) return error.Timeout;
        try std.Io.sleep(io.get(), .fromMilliseconds(5), .awake);
    }
    const started = io.nanoTimestamp();
    pty.closeAndJoin();
    try std.testing.expect(io.nanoTimestamp() - started < 4 * std.time.ns_per_s);
}

test "a connector speaking garbage is killed instead of hanging the pane" {
    var pty = try agent.AgentPty.init(std.testing.allocator, request("/bin/sh", .{ .connector = .{ .argv = &.{ "/bin/sh", "-c", "echo 'Welcome to box!'; exec sleep 30", "x" } }, .agent = .{ .path = "/agent" } }), .{});
    defer pty.closeAndJoin();
    try pty.start();
    const started = io.nanoTimestamp();
    try std.testing.expectEqual(@as(?u32, agent.failure_status), try waitExit(&pty));
    try std.testing.expect(io.nanoTimestamp() - started < 5 * std.time.ns_per_s);
}

test "a silent connector is killed once the host timeout passes" {
    var pty = try agent.AgentPty.init(std.testing.allocator, request("/bin/sh", .{ .connector = .{ .argv = &.{ "/bin/sh", "-c", "exec sleep 30", "x" } }, .agent = .{ .path = "/agent", .timeout_ms = 200 } }), .{});
    defer pty.closeAndJoin();
    try pty.start();
    const started = io.nanoTimestamp();
    try std.testing.expectEqual(@as(?u32, agent.failure_status), try waitExit(&pty));
    try std.testing.expect(io.nanoTimestamp() - started < 5 * std.time.ns_per_s);
}

test "dedicated spawn waits for hello and never falls back after submission" {
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const directory = try tmp.dir.realPathFileAlloc(io.get(), ".", std.testing.allocator);
    defer std.testing.allocator.free(directory);
    const script =
        \\import pathlib,select,struct,sys
        \\marker=pathlib.Path(sys.argv[1])/'spawn-state'
        \\if select.select([sys.stdin],[],[],0.15)[0]:
        \\ marker.write_text('early')
        \\ sys.exit(0)
        \\hello=b'{"version":1}'
        \\sys.stdout.buffer.write(struct.pack('<BII',1,1,len(hello))+hello)
        \\sys.stdout.buffer.flush()
        \\def exact(n):
        \\ data=b''
        \\ while len(data)<n:
        \\  part=sys.stdin.buffer.read(n-len(data))
        \\  if not part: raise EOFError()
        \\  data+=part
        \\ return data
        \\kind,stream,size=struct.unpack('<BII',exact(9))
        \\assert kind==2 and stream==1
        \\exact(size)
        \\marker.write_text('submitted')
        \\# Lose all responses after receiving the spawn request.
    ;
    var pty = try agent.AgentPty.init(std.testing.allocator, request("/bin/sh", .{
        .fallback = true,
        .connector = .{ .argv = &.{ "python3", "-c", script, directory } },
        .agent = .{ .path = "/unused", .timeout_ms = 3000 },
    }), .{});
    defer pty.closeAndJoin();
    try pty.writeAll("queued before startup");
    try pty.start();
    try std.testing.expectEqual(@as(?u32, agent.failure_status), try waitExit(&pty));
    try std.testing.expect(!pty.wantsFallback());
    const marker = try tmp.dir.readFileAlloc(io.get(), "spawn-state", std.testing.allocator, .limited(32));
    defer std.testing.allocator.free(marker);
    try std.testing.expectEqualStrings("submitted", marker);
}

test "connector EOF terminates a live dedicated wrapper and permits safe fallback" {
    var pty = try agent.AgentPty.init(std.testing.allocator, request("/bin/sh", .{
        .fallback = true,
        .connector = .{ .argv = &.{ "/bin/sh", "-c", "exec 1>&-; exec sleep 30" } },
        .agent = .{ .path = "/unused", .timeout_ms = 100 },
    }), .{});
    defer pty.closeAndJoin();
    try pty.writeAll("retain me");
    const started = io.nanoTimestamp();
    try pty.start();
    while (pty.exitStatus() == null) {
        if (io.nanoTimestamp() - started >= 3 * std.time.ns_per_s) return error.Timeout;
        try std.Io.sleep(io.get(), .fromMilliseconds(5), .awake);
    }
    try std.testing.expectEqual(@as(?u32, agent.failure_status), pty.exitStatus());
    try std.testing.expect(io.nanoTimestamp() - started < 3 * std.time.ns_per_s);
    try std.testing.expect(pty.wantsFallback());
    const queued = try pty.takeQueuedInput(std.testing.allocator);
    defer std.testing.allocator.free(queued);
    try std.testing.expectEqualStrings("retain me", queued);
}
