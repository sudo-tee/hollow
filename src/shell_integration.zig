const std = @import("std");
const build_options = @import("build_options");
const embedded_cli = if (@hasDecl(build_options, "native_cli_available")) @import("native_cli_blob").bytes else build_options.embedded_hollow_cli;
const embedded_python = if (@hasDecl(build_options, "embedded_hollow_cli_python")) build_options.embedded_hollow_cli_python else if (@hasDecl(build_options, "embedded_hollow_cli")) build_options.embedded_hollow_cli else "";

test "agent shell bundle embeds a matching ELF CLI rather than Python" {
    if (!@hasDecl(build_options, "native_cli_required")) return error.SkipZigTest;
    try std.testing.expect(embedded_cli.len >= 64);
    try std.testing.expectEqualStrings("\x7fELF", embedded_cli[0..4]);
    const machine = std.mem.readInt(u16, embedded_cli[18..20], .little);
    try std.testing.expectEqual(@as(u16, switch (@import("builtin").cpu.arch) {
        .x86_64 => 62,
        .aarch64 => 183,
        else => unreachable,
    }), machine);
}
pub const io = @import("io.zig");
const c = @import("posix_c");

pub const Shell = enum { bash, zsh, fish };

pub const Bundle = struct {
    root: []const u8,
    shell: Shell,
    bash_login: bool = false,
};

pub fn detect(shell_path: []const u8) ?Shell {
    const shell_name = std.fs.path.basename(shell_path);
    if (std.mem.eql(u8, shell_name, "bash")) return .bash;
    if (std.mem.eql(u8, shell_name, "zsh")) return .zsh;
    if (std.mem.eql(u8, shell_name, "fish")) return .fish;
    return null;
}

/// Creates or reuses a private per-user bundle under /tmp. Bundle identity is
/// derived from contents, so new builds never reuse stale shell code.
pub fn install(allocator: std.mem.Allocator, shell_path: []const u8) !?Bundle {
    const shell = detect(shell_path) orelse return null;
    var bundle_hash = std.hash.Wyhash.hash(0, build_options.embedded_bash_integration);
    bundle_hash = std.hash.Wyhash.hash(bundle_hash, build_options.embedded_zsh_integration);
    bundle_hash = std.hash.Wyhash.hash(bundle_hash, build_options.embedded_fish_integration);
    bundle_hash = std.hash.Wyhash.hash(bundle_hash, embedded_cli);
    bundle_hash = std.hash.Wyhash.hash(bundle_hash, embedded_python);
    inline for (.{ bashRc, bashLogin, zshEnv, zshProfile, zshRc, zshLogin, zshLogout, fishRc }) |contents| {
        bundle_hash = std.hash.Wyhash.hash(bundle_hash, contents);
    }
    const root = try std.fmt.allocPrint(allocator, "/tmp/hollow-{d}/shell-{x}", .{ c.getuid(), bundle_hash });
    errdefer allocator.free(root);
    const root_z = try allocator.dupeSentinel(u8, root, 0);
    defer allocator.free(root_z);

    const bin = try std.fs.path.join(allocator, &.{ root, "bin" });
    defer allocator.free(bin);
    const zsh_dir = try std.fs.path.join(allocator, &.{ root, "zsh" });
    defer allocator.free(zsh_dir);
    const fish_vendor = try std.fs.path.join(allocator, &.{ root, "fish", "vendor_conf.d" });
    defer allocator.free(fish_vendor);
    const marker = try std.fs.path.join(allocator, &.{ root, ".ready" });
    defer allocator.free(marker);
    if (std.Io.Dir.accessAbsolute(io.get(), marker, .{})) |_| return .{ .root = root, .shell = shell } else |_| {}

    try std.Io.Dir.cwd().createDirPath(io.get(), bin);
    try std.Io.Dir.cwd().createDirPath(io.get(), zsh_dir);
    try std.Io.Dir.cwd().createDirPath(io.get(), fish_vendor);
    if (c.chmod(root_z.ptr, 0o700) != 0) return error.SetBundlePermissionsFailed;

    try writeFile(allocator, root, "bash.sh", build_options.embedded_bash_integration, .fromMode(0o600));
    try writeFile(allocator, root, "zsh.zsh", build_options.embedded_zsh_integration, .fromMode(0o600));
    try writeFile(allocator, root, "fish.fish", build_options.embedded_fish_integration, .fromMode(0o600));
    try writeFile(allocator, bin, "hollow-cli", embedded_cli, .fromMode(0o700));
    if (embedded_python.len != 0) try writeFile(allocator, bin, "hollow-cli.py", embedded_python, .fromMode(0o700));
    try writeFile(allocator, root, "bashrc", bashRc, .fromMode(0o600));
    try writeFile(allocator, root, "bash-login", bashLogin, .fromMode(0o600));
    try writeFile(allocator, zsh_dir, ".zshenv", zshEnv, .fromMode(0o600));
    try writeFile(allocator, zsh_dir, ".zprofile", zshProfile, .fromMode(0o600));
    try writeFile(allocator, zsh_dir, ".zshrc", zshRc, .fromMode(0o600));
    try writeFile(allocator, zsh_dir, ".zlogin", zshLogin, .fromMode(0o600));
    try writeFile(allocator, zsh_dir, ".zlogout", zshLogout, .fromMode(0o600));
    try writeFile(allocator, fish_vendor, "hollow.fish", fishRc, .fromMode(0o600));
    try writeFile(allocator, root, ".ready", "", .fromMode(0o600));

    return .{ .root = root, .shell = shell };
}

pub fn setupEnv(allocator: std.mem.Allocator, bundle: Bundle) !void {
    const bin = try std.fs.path.join(allocator, &.{ bundle.root, "bin" });
    defer allocator.free(bin);
    try setEnv(allocator, "HOLLOW_SHELL_INTEGRATION_DIR", bundle.root);
    try prependPath(allocator, "PATH", bin, ':');

    switch (bundle.shell) {
        .zsh => {
            const original = io.getEnvVarOwned(allocator, "ZDOTDIR") catch null;
            defer if (original) |value| allocator.free(value);
            try setEnv(allocator, "HOLLOW_ORIGINAL_ZDOTDIR", original orelse "");
            const zsh_dir = try std.fs.path.join(allocator, &.{ bundle.root, "zsh" });
            defer allocator.free(zsh_dir);
            try setEnv(allocator, "ZDOTDIR", zsh_dir);
        },
        .fish => {
            const fish_dir = try std.fs.path.join(allocator, &.{ bundle.root, "fish" });
            defer allocator.free(fish_dir);
            try prependPath(allocator, "XDG_DATA_DIRS", fish_dir, ':');
        },
        .bash => if (bundle.bash_login) {
            const original = c.getenv("ENV");
            try setEnv(allocator, "HOLLOW_BASH_ENV_SET", if (original != null) "1" else "0");
            try setEnv(allocator, "HOLLOW_BASH_ENV", if (original) |value| std.mem.span(value) else "");
            try setEnv(allocator, "HOLLOW_BASH_HISTFILE_SET", if (c.getenv("HISTFILE") != null) "1" else "0");
            const bootstrap = try std.fs.path.join(allocator, &.{ bundle.root, "bash-login" });
            defer allocator.free(bootstrap);
            try setEnv(allocator, "ENV", bootstrap);
        },
    }
}

pub fn argv(allocator: std.mem.Allocator, bundle: Bundle, command: ?[]const u8, close_on_exit: bool) ![]const []const u8 {
    var result: std.ArrayListUnmanaged([]const u8) = .empty;
    errdefer {
        for (result.items) |arg| allocator.free(arg);
        result.deinit(allocator);
    }
    switch (bundle.shell) {
        .bash => {
            if (bundle.bash_login) {
                // POSIX startup reads ENV even for a login shell. The bootstrap
                // immediately restores Bash mode before reading normal profiles.
                try result.append(allocator, try allocator.dupe(u8, "--posix"));
            } else {
                const rcfile = try std.fs.path.join(allocator, &.{ bundle.root, "bashrc" });
                defer allocator.free(rcfile);
                try result.append(allocator, try allocator.dupe(u8, "--rcfile"));
                try result.append(allocator, try allocator.dupe(u8, rcfile));
            }
        },
        .zsh, .fish => {},
    }
    if (command) |value| {
        const trimmed = std.mem.trimEnd(u8, value, "\r\n");
        const wrapped = if (close_on_exit)
            try std.fmt.allocPrint(allocator, "{s}; exit", .{trimmed})
        else
            try allocator.dupe(u8, trimmed);
        try result.append(allocator, try allocator.dupe(u8, "-ic"));
        try result.append(allocator, wrapped);
    } else {
        try result.append(allocator, try allocator.dupe(u8, "-i"));
    }
    return result.toOwnedSlice(allocator);
}

fn writeFile(allocator: std.mem.Allocator, dir: []const u8, name: []const u8, contents: []const u8, mode: std.Io.File.Permissions) !void {
    const path = try std.fs.path.join(allocator, &.{ dir, name });
    defer allocator.free(path);
    const file = try std.Io.Dir.createFileAbsolute(io.get(), path, .{ .permissions = mode });
    defer file.close(io.get());
    var buffer: [4096]u8 = undefined;
    var writer = file.writer(io.get(), &buffer);
    try writer.interface.writeAll(contents);
    try writer.interface.flush();
}

fn setEnv(allocator: std.mem.Allocator, key: []const u8, value: []const u8) !void {
    const key_z = try allocator.dupeSentinel(u8, key, 0);
    defer allocator.free(key_z);
    const value_z = try allocator.dupeSentinel(u8, value, 0);
    defer allocator.free(value_z);
    if (c.setenv(key_z.ptr, value_z.ptr, 1) != 0) return error.SetEnvFailed;
}

fn prependPath(allocator: std.mem.Allocator, key: []const u8, prefix: []const u8, separator: u8) !void {
    const current = io.getEnvVarOwned(allocator, key) catch null;
    defer if (current) |value| allocator.free(value);
    const value = if (current) |existing|
        try std.fmt.allocPrint(allocator, "{s}{c}{s}", .{ prefix, separator, existing })
    else
        try allocator.dupe(u8, prefix);
    defer allocator.free(value);
    try setEnv(allocator, key, value);
}

const bashResume =
    "declare -g +x _hollow_resume_file=\"${HOLLOW_RESUME_FILE-}\"\n" ++
    "unset HOLLOW_RESUME_FILE\n";
const bashRc = bashResume ++
    "[ -f /etc/bash.bashrc ] && source /etc/bash.bashrc\n" ++
    "[ -f \"$HOME/.bashrc\" ] && source \"$HOME/.bashrc\"\n" ++
    "source \"$HOLLOW_SHELL_INTEGRATION_DIR/bash.sh\"\n";
const bashLogin = bashResume ++
    "set +o posix\n" ++
    // Bash initializes this default before reading ENV, while still in POSIX
    // mode. Restore the Bash default, but preserve an explicit inherited value.
    "if [ \"$HOLLOW_BASH_HISTFILE_SET\" = 0 ]; then HISTFILE=\"$HOME/.bash_history\"; fi\n" ++
    "if [ \"$HOLLOW_BASH_ENV_SET\" = 1 ]; then\n" ++
    "  export ENV=\"$HOLLOW_BASH_ENV\"\n" ++
    "else\n" ++
    "  unset ENV\n" ++
    "fi\n" ++
    "unset HOLLOW_BASH_ENV_SET HOLLOW_BASH_ENV HOLLOW_BASH_HISTFILE_SET\n" ++
    "[ -r /etc/profile ] && source /etc/profile\n" ++
    "if [ -r \"$HOME/.bash_profile\" ]; then\n" ++
    "  source \"$HOME/.bash_profile\"\n" ++
    "elif [ -r \"$HOME/.bash_login\" ]; then\n" ++
    "  source \"$HOME/.bash_login\"\n" ++
    "elif [ -r \"$HOME/.profile\" ]; then\n" ++
    "  source \"$HOME/.profile\"\n" ++
    "fi\n" ++
    "source \"$HOLLOW_SHELL_INTEGRATION_DIR/bash.sh\"\n";
const zshEnv =
    "typeset -g +x _hollow_resume_file=\"${HOLLOW_RESUME_FILE-}\"\n" ++
    "unset HOLLOW_RESUME_FILE\n" ++
    "[ -n \"$HOLLOW_ORIGINAL_ZDOTDIR\" ] || HOLLOW_ORIGINAL_ZDOTDIR=\"$HOME\"\n" ++
    "export HOLLOW_ORIGINAL_ZDOTDIR\n" ++
    "[ -f \"$HOLLOW_ORIGINAL_ZDOTDIR/.zshenv\" ] && source \"$HOLLOW_ORIGINAL_ZDOTDIR/.zshenv\"\n";
const zshRc =
    // Do not export the private wrapper directory to applications that start
    // their own shells (or strip Hollow's environment, such as other terminals).
    "export ZDOTDIR=\"$HOLLOW_ORIGINAL_ZDOTDIR\"\n" ++
    "unset HOLLOW_ORIGINAL_ZDOTDIR\n" ++
    "[ -f \"$ZDOTDIR/.zshrc\" ] && source \"$ZDOTDIR/.zshrc\"\n" ++
    "source \"${${(%):-%x}:A:h:h}/zsh.zsh\"\n";
const zshProfile = "[ -f \"$HOLLOW_ORIGINAL_ZDOTDIR/.zprofile\" ] && source \"$HOLLOW_ORIGINAL_ZDOTDIR/.zprofile\"\n";
const zshLogin = "[ -f \"$HOLLOW_ORIGINAL_ZDOTDIR/.zlogin\" ] && source \"$HOLLOW_ORIGINAL_ZDOTDIR/.zlogin\"\n";
const zshLogout = "[ -f \"$HOLLOW_ORIGINAL_ZDOTDIR/.zlogout\" ] && source \"$HOLLOW_ORIGINAL_ZDOTDIR/.zlogout\"\n";
const fishRc = "source \"$HOLLOW_SHELL_INTEGRATION_DIR/fish.fish\"\n";
