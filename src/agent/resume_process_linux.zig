//! Process ownership checks for OSC 7577. Never use terminal-reported cwd to
//! identify a process or the terminal it controls.
const std = @import("std");
const c = @import("posix_c");
const records = @import("resume_records.zig");
const protocol = @import("program_resume.zig");

const Stat = struct {
    parent: i32,
    tty: u32,
    session: i32,
    group: i32,
    foreground: i32,
    start: u64,
};

pub const Process = struct {
    start: u64,
    foreground: bool,
    ancestors: [records.max_ancestors]records.Identity = undefined,
    ancestors_len: usize = 0,
    program_buf: [256]u8 = undefined,
    program_len: usize = 0,
    cwd_buf: [std.fs.max_path_bytes]u8 = undefined,
    cwd_len: usize = 0,
};

pub fn inspect(pid: i32, first: i32, master: c_int, uid: u32, reported_program: ?[]const u8, read_cwd: bool, out: *Process) !void {
    const root = try openProc(pid);
    defer _ = c.close(root);
    const stat = try readStat(root);
    if (stat.tty == 0 or !sameTty(master, stat.tty, stat.session)) return error.WrongTerminal;
    var buf: [4096]u8 = undefined;
    if (!hasUid(try readField(root, "status", &buf), uid)) return error.WrongUser;

    out.* = .{ .start = stat.start, .foreground = isForeground(stat) };
    var current = pid;
    var current_stat = stat;
    while (current != first) {
        if (out.ancestors_len >= out.ancestors.len or current_stat.parent <= 1 or current_stat.parent == current)
            return error.NotDescendant;
        current = current_stat.parent;
        current_stat = try statPid(current);
        out.ancestors[out.ancestors_len] = .{ .pid = current, .start_time = current_stat.start };
        out.ancestors_len += 1;
    }
    if (current_stat.parent != c.getpid()) return error.NotDescendant;

    var exe_buf: [std.fs.max_path_bytes]u8 = undefined;
    const exe = try readLink(root, "exe", &exe_buf);
    const program = if (reported_program) |word| programIdentity(root, exe, word) else std.fs.path.basename(exe);
    if (program.len == 0 or program.len > out.program_buf.len or !protocol.validText(program)) return error.InvalidProgram;
    @memcpy(out.program_buf[0..program.len], program);
    out.program_len = program.len;
    if (read_cwd) {
        const cwd = try readLink(root, "cwd", &out.cwd_buf);
        if (cwd.len == 0 or cwd[0] != '/' or !protocol.validText(cwd)) return error.InvalidCwd;
        out.cwd_len = cwd.len;
    }
    const after = try readStat(root);
    if (after.start != stat.start or after.tty != stat.tty or after.session != stat.session or after.parent != stat.parent) return error.ProcessChanged;
}

fn isNode(exe: []const u8) bool {
    return std.mem.eql(u8, exe, "node") or std.mem.eql(u8, exe, "nodejs");
}

fn programIdentity(proc: c_int, exe: []const u8, requested: []const u8) []const u8 {
    const name = std.fs.path.basename(exe);
    if (std.mem.eql(u8, requested, "claude") and isClaudeInstall(proc, exe)) return "claude";
    if (!isNode(name) or std.mem.eql(u8, name, std.fs.path.basename(requested))) return name;
    var cmdline: [2 * std.fs.max_path_bytes + 2]u8 = undefined;
    const args = readFieldPrefix(proc, "cmdline", &cmdline) catch return name;
    return nodeScriptName(name, args, requested) orelse name;
}

fn isClaudeInstall(proc: c_int, exe: []const u8) bool {
    // The Nix package execs this file with argv[0] set to "claude".
    if (std.mem.startsWith(u8, exe, "/nix/store/") and std.mem.endsWith(u8, exe, "/bin/.claude-wrapped")) {
        const package = std.fs.path.basename(std.fs.path.dirname(std.fs.path.dirname(exe) orelse return false) orelse return false);
        if (std.mem.indexOf(u8, package, "-claude-code-") != null) return true;
    }
    // Anthropic's native installer uses a symlink to a version-named binary.
    const home = c.getenv("HOME") orelse return false;
    var path_buf: [std.fs.max_path_bytes]u8 = undefined;
    const path = std.fmt.bufPrintSentinel(&path_buf, "{s}/.local/bin/claude", .{std.mem.span(home)}, 0) catch return false;
    const linux = std.os.linux;
    var actual: linux.Statx = undefined;
    var installed: linux.Statx = undefined;
    if (linux.errno(linux.statx(proc, "exe", 0, .BASIC_STATS, &actual)) != .SUCCESS or
        linux.errno(linux.statx(linux.AT.FDCWD, path, 0, .BASIC_STATS, &installed)) != .SUCCESS) return false;
    return actual.ino == installed.ino and actual.dev_major == installed.dev_major and actual.dev_minor == installed.dev_minor;
}

/// Only recognize `node /absolute/script`. Interpreter options and eval
/// strings are not script identities. Never persist the process's argv.
fn nodeScriptName(exe: []const u8, cmdline: []const u8, requested: []const u8) ?[]const u8 {
    if (!isNode(exe)) return null;
    const first_end = std.mem.indexOfScalar(u8, cmdline, 0) orelse return null;
    if (!isNode(std.fs.path.basename(cmdline[0..first_end]))) return null;
    const rest = cmdline[first_end + 1 ..];
    const second_end = std.mem.indexOfScalar(u8, rest, 0) orelse return null;
    const script = rest[0..second_end];
    if (script.len == 0 or script[0] != '/' or script[script.len - 1] == '/' or !protocol.validText(script)) return null;
    const name = std.fs.path.basename(script);
    if (name.len == 0 or name[0] == '-' or std.mem.eql(u8, name, ".") or std.mem.eql(u8, name, "..")) return null;
    if (std.mem.eql(u8, requested, "pi") and
        (std.mem.endsWith(u8, script, "/node_modules/@earendil-works/pi-coding-agent/dist/bundle/cli.js") or
            std.mem.endsWith(u8, script, "/node_modules/@mariozechner/pi-coding-agent/dist/cli.js"))) return "pi";
    return if (std.mem.eql(u8, requested, name) or std.mem.eql(u8, requested, script)) std.fs.path.basename(requested) else null;
}

pub fn foreground(pid: i32, start: u64) ?bool {
    const stat = statPid(pid) catch return null;
    if (stat.start != start) return null;
    return isForeground(stat);
}

fn isForeground(stat: Stat) bool {
    return stat.tty != 0 and stat.group > 0 and stat.group == stat.foreground;
}

pub const HookTerminal = struct { pid: i32, fd: c_int };

/// Hooks have JSON on stdin and captured stdout. Find the terminal of the
/// actual harness ancestor, even if the hook has no controlling terminal.
pub fn hookTerminal(program: []const u8) !HookTerminal {
    var pid = c.getppid();
    for (0..records.max_ancestors) |_| {
        if (pid <= 1) break;
        const proc = try openProc(pid);
        defer _ = c.close(proc);
        const stat = try readStat(proc);
        if (stat.parent == pid) break;
        var path_buf: [std.fs.max_path_bytes]u8 = undefined;
        const exe = readLink(proc, "exe", &path_buf) catch {
            pid = stat.parent;
            continue;
        };
        if (std.mem.eql(u8, programIdentity(proc, exe, program), program)) {
            if (!isForeground(stat)) return error.WrongTerminal;
            for ([_][*:0]const u8{ "fd/0", "fd/1", "fd/2" }) |name| {
                const fd = c.openat(proc, name, c.O_WRONLY | c.O_NOCTTY | c.O_CLOEXEC | c.O_NONBLOCK);
                if (fd < 0) continue;
                var session: c.pid_t = 0;
                const same = c.ioctl(fd, c.TIOCGSID, &session) == 0 and session == stat.session;
                const after = readStat(proc) catch null;
                if (same and after != null and after.?.start == stat.start and isForeground(after.?))
                    return .{ .pid = pid, .fd = fd };
                _ = c.close(fd);
            }
            return error.WrongTerminal;
        }
        pid = stat.parent;
    }
    return error.HookProcessUnavailable;
}

fn sameTty(master: c_int, tty: u32, session: i32) bool {
    // Device numbers can repeat across separate devpts mounts. Check the
    // actual PTY's controlling session as well as the slave device number.
    var slave_session: c.pid_t = 0;
    if (session <= 0 or c.ioctl(master, c.TIOCGSID, &slave_session) != 0 or slave_session != session) return false;
    const slave = c.ioctl(master, c.TIOCGPTPEER, @as(c_int, c.O_RDONLY | c.O_NOCTTY | c.O_CLOEXEC | c.O_NONBLOCK));
    if (slave < 0) return false;
    defer _ = c.close(slave);
    const linux = std.os.linux;
    var st: linux.Statx = undefined;
    if (linux.errno(linux.statx(slave, "", linux.AT.EMPTY_PATH, .BASIC_STATS, &st)) != .SUCCESS) return false;
    const major = (tty >> 8) & 0xfff;
    const minor = (tty & 0xff) | ((tty >> 12) & 0xfff00);
    return st.rdev_major == major and st.rdev_minor == minor;
}

fn statPid(pid: i32) !Stat {
    const fd = try openProc(pid);
    defer _ = c.close(fd);
    return readStat(fd);
}

fn openProc(pid: i32) !c_int {
    if (pid <= 0) return error.InvalidPid;
    var buf: [32]u8 = undefined;
    const path = try std.fmt.bufPrintSentinel(&buf, "/proc/{d}", .{pid}, 0);
    const fd = c.open(path.ptr, c.O_RDONLY | c.O_DIRECTORY | c.O_NOFOLLOW | c.O_CLOEXEC);
    if (fd < 0) return error.ProcessUnavailable;
    return fd;
}

fn readStat(proc: c_int) !Stat {
    var buf: [4096]u8 = undefined;
    return parseStat(try readField(proc, "stat", &buf));
}

fn readField(proc: c_int, name: [*:0]const u8, buf: []u8) ![]u8 {
    const bytes = try readFieldPrefix(proc, name, buf);
    if (bytes.len == buf.len) return error.ProcessFieldTooLong;
    return bytes;
}

fn readFieldPrefix(proc: c_int, name: [*:0]const u8, buf: []u8) ![]u8 {
    const fd = c.openat(proc, name, c.O_RDONLY | c.O_CLOEXEC | c.O_NOFOLLOW);
    if (fd < 0) return error.ProcessUnavailable;
    defer _ = c.close(fd);
    var len: usize = 0;
    while (len < buf.len) {
        const n = c.read(fd, buf.ptr + len, buf.len - len);
        if (n < 0 and std.c._errno().* == c.EINTR) continue;
        if (n < 0) return error.ProcessUnavailable;
        if (n == 0) return buf[0..len];
        len += @intCast(n);
    }
    return buf;
}

fn readLink(proc: c_int, name: [*:0]const u8, buf: []u8) ![]const u8 {
    const n = c.readlinkat(proc, name, buf.ptr, buf.len);
    if (n < 0 or n == buf.len) return error.ProcessUnavailable;
    return buf[0..@intCast(n)];
}

fn parseStat(bytes: []const u8) !Stat {
    // comm can contain spaces and ')'; the final ')' ends it.
    const close = std.mem.lastIndexOfScalar(u8, bytes, ')') orelse return error.InvalidStat;
    var fields = std.mem.tokenizeScalar(u8, bytes[close + 1 ..], ' ');
    const state = fields.next() orelse return error.InvalidStat; // 3
    if (state.len != 1 or state[0] == 'Z' or state[0] == 'X' or state[0] == 'x') return error.ProcessExited;
    const parent = try std.fmt.parseInt(i32, fields.next() orelse return error.InvalidStat, 10); // 4
    const group = try std.fmt.parseInt(i32, fields.next() orelse return error.InvalidStat, 10); // 5
    const session = try std.fmt.parseInt(i32, fields.next() orelse return error.InvalidStat, 10); // 6
    const tty: u32 = @bitCast(try std.fmt.parseInt(i32, fields.next() orelse return error.InvalidStat, 10)); // 7
    const fg = try std.fmt.parseInt(i32, fields.next() orelse return error.InvalidStat, 10); // 8
    for (9..22) |_| _ = fields.next() orelse return error.InvalidStat;
    const start = try std.fmt.parseInt(u64, fields.next() orelse return error.InvalidStat, 10); // 22
    return .{ .parent = parent, .tty = tty, .session = session, .group = group, .foreground = fg, .start = start };
}

fn hasUid(status: []const u8, uid: u32) bool {
    var lines = std.mem.splitScalar(u8, status, '\n');
    while (lines.next()) |line| {
        if (!std.mem.startsWith(u8, line, "Uid:")) continue;
        var values = std.mem.tokenizeAny(u8, line["Uid:".len..], " \t");
        for (0..4) |_| {
            if ((std.fmt.parseInt(u32, values.next() orelse return false, 10) catch return false) != uid) return false;
        }
        return values.next() == null;
    }
    return false;
}

test "proc stat uses the final comm delimiter and extracts tty and start time" {
    const stat = try parseStat("42 (program ) with spaces) S 41 42 41 34819 42 0 0 0 0 0 0 0 0 0 0 0 0 0 12345 0");
    try std.testing.expectEqual(@as(i32, 41), stat.parent);
    try std.testing.expectEqual(@as(u32, 34819), stat.tty);
    try std.testing.expectEqual(@as(u64, 12345), stat.start);
    try std.testing.expect(isForeground(stat));
    try std.testing.expectError(error.ProcessExited, parseStat("42 (program) Z"));
    try std.testing.expect(hasUid("Name:\ttest\nUid:\t1000\t1000\t1000\t1000\n", 1000));
    try std.testing.expect(!hasUid("Uid:\t1000\t0\t1000\t0\n", 1000));
}

test "resume resolves a Node launcher from its absolute script argument only" {
    var args_buf = "/usr/bin/node\x00/opt/bin/claude\x00--launch-secret\x00".*;
    const by_name = nodeScriptName("node", &args_buf, "claude").?;
    const by_path = nodeScriptName("node", &args_buf, "/opt/bin/claude").?;
    @memset(&args_buf, 'X');
    try std.testing.expectEqualStrings("claude", by_name);
    try std.testing.expectEqualStrings("claude", by_path);
    const args = "/usr/bin/node\x00/opt/bin/claude\x00--launch-secret\x00";
    try std.testing.expect(nodeScriptName("node", args, "/elsewhere/claude") == null);
    try std.testing.expect(nodeScriptName("node", args, "opencode") == null);
    try std.testing.expect(nodeScriptName("sh", args, "claude") == null);
    try std.testing.expect(nodeScriptName("node", "node\x00--eval\x00/opt/bin/claude\x00", "claude") == null);
    try std.testing.expect(nodeScriptName("node", "node\x00./claude\x00", "claude") == null);
    try std.testing.expect(nodeScriptName("node", "node\x00/opt/bin/claude", "claude") == null);
    try std.testing.expect(nodeScriptName("node", "claude\x00/opt/bin/claude\x00", "claude") == null);
}

test "resume recognizes Pi's npm entry point" {
    const pi = "node\x00/opt/node_modules/@earendil-works/pi-coding-agent/dist/bundle/cli.js\x00";
    try std.testing.expectEqualStrings("pi", nodeScriptName("node", pi, "pi").?);
    try std.testing.expect(nodeScriptName("node", "node\x00/opt/pi-coding-agent/dist/bundle/cli.js\x00", "pi") == null);
    try std.testing.expect(nodeScriptName("node", pi, "opencode") == null);
}
