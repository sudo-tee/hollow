const std = @import("std");
const io = @import("../io.zig");
const Harness = @import("resume_hook_linux.zig").Harness;

pub const Action = enum { install, status, uninstall };
pub const Target = enum { claude, codex, skill };

const guide = @embedFile("skills/hollow/SKILL.md");
const guide_marker = "\n<!-- Managed by hollow-cli integrations -->\n";
const settings_limit = std.Io.Limit.limited(1024 * 1024);

pub fn run(a: std.mem.Allocator, action: Action, target: Target) ![]const u8 {
    const home = try io.getEnvVarOwned(a, "HOME");
    const harness: Harness = if (target == .codex) .codex else .claude;
    const config = io.getEnvVarOwned(a, if (harness == .codex) "CODEX_HOME" else "CLAUDE_CONFIG_DIR") catch |err| switch (err) {
        error.EnvironmentVariableMissing => try std.fs.path.join(a, &.{ home, if (harness == .codex) ".codex" else ".claude" }),
        else => return err,
    };
    if (!std.fs.path.isAbsolute(home) or !std.fs.path.isAbsolute(config)) return error.InvalidConfigDirectory;

    if (target == .skill) {
        const claude_path = try std.fs.path.join(a, &.{ config, "skills", "hollow", "SKILL.md" });
        const shared_path = try std.fs.path.join(a, &.{ home, ".agents", "skills", "hollow", "SKILL.md" });
        // Check both destinations before changing either of them.
        const claude_skill = try skillState(a, claude_path);
        const shared_skill = try skillState(a, shared_path);
        if (action == .install and (claude_skill == .unmanaged or shared_skill == .unmanaged))
            return error.ExistingUnmanagedHollowSkill;
        return std.fmt.allocPrint(a, "Claude skill: {s}\nShared agent skill: {s}\n", .{
            @tagName(try applySkill(action, claude_path, claude_skill)),
            @tagName(try applySkill(action, shared_path, shared_skill)),
        });
    }
    return configureHooks(a, config, harness, action);
}

const SkillState = enum { installed, outdated, missing, unmanaged };

fn skillState(a: std.mem.Allocator, path: []const u8) !SkillState {
    const bytes = (try readFile(a, path)) orelse return .missing;
    if (std.mem.eql(u8, bytes, guide)) return .installed;
    return if (std.mem.indexOf(u8, bytes, guide_marker) != null) .outdated else .unmanaged;
}

fn applySkill(action: Action, path: []const u8, state: SkillState) !SkillState {
    switch (action) {
        .status => return state,
        .install => {
            if (state != .installed) try writeFile(path, guide, state != .missing);
            return .installed;
        },
        .uninstall => {
            if (state == .unmanaged or state == .missing) return state;
            std.Io.Dir.deleteFileAbsolute(io.get(), path) catch |err| if (err != error.FileNotFound) return err;
            return .missing;
        },
    }
}

fn configureHooks(a: std.mem.Allocator, config: []const u8, harness: Harness, action: Action) ![]const u8 {
    const runtime = io.get();
    const settings = try std.fs.path.join(a, &.{ config, if (harness == .claude) "settings.json" else "hooks.json" });
    const helper = try std.fs.path.join(a, &.{ config, "hollow", "hollow-cli" });
    const hook_command = try hookCommand(a, helper, harness);
    const dir = std.Io.Dir.cwd();

    if (action == .install) try dir.createDirPath(runtime, config);
    const lock: ?std.Io.File = if (action != .status) blk: {
        const path = try std.fs.path.join(a, &.{ config, ".hollow-integration.lock" });
        break :blk dir.createFile(runtime, path, .{
            .truncate = false,
            .lock = .exclusive,
            .lock_nonblocking = true,
            .permissions = .fromMode(0o600),
        }) catch |err| switch (err) {
            error.FileNotFound => if (action == .uninstall) return hookStatus(a, harness, "missing") else return err,
            else => return err,
        };
    } else null;
    defer if (lock) |file| file.close(runtime);

    const original = try readFile(a, settings);
    var root = try std.json.parseFromSliceLeaky(std.json.Value, a, original orelse "{}", .{
        .allocate = .alloc_always,
    });
    if (root != .object) return error.InvalidHarnessSettings;
    const edit = try editHooks(a, &root.object, hook_command, harness.events(), action);

    if (action == .install) {
        // /proc/self/exe is the running guest CLI. Copy it atomically so an
        // upgrade does not invalidate the command already in Claude's config.
        try std.Io.Dir.copyFileAbsolute("/proc/self/exe", helper, runtime, .{
            .make_path = true,
            .replace = true,
            .permissions = .fromMode(0o700),
        });
    }
    if (edit.changed) {
        const bytes = try std.json.Stringify.valueAlloc(a, root, .{ .whitespace = .indent_2 });
        try writeFile(settings, try std.mem.concat(a, u8, &.{ bytes, "\n" }), original != null);
    }
    if (action == .uninstall) {
        std.Io.Dir.deleteFileAbsolute(runtime, helper) catch |err| if (err != error.FileNotFound) return err;
        return hookStatus(a, harness, "missing");
    }
    const helper_exists = if (std.Io.Dir.accessAbsolute(runtime, helper, .{ .execute = true })) |_| true else |_| false;
    if (edit.registered == harness.events().len and helper_exists) return hookStatus(a, harness, "installed");
    if (edit.registered == 0 and !helper_exists) return hookStatus(a, harness, "missing");
    return hookStatus(a, harness, "incomplete");
}

fn hookStatus(a: std.mem.Allocator, harness: Harness, state: []const u8) ![]const u8 {
    return std.fmt.allocPrint(a, "{s} resume: {s}\n", .{ if (harness == .claude) "Claude" else "Codex", state });
}

fn hookCommand(a: std.mem.Allocator, path: []const u8, harness: Harness) ![]const u8 {
    const escaped = try std.mem.replaceOwned(u8, a, path, "'", "'\\''");
    return std.fmt.allocPrint(a, "'{s}' integrations {s}-hook", .{ escaped, @tagName(harness) });
}

const Edit = struct { registered: usize = 0, changed: bool = false };

fn editHooks(a: std.mem.Allocator, root: *std.json.ObjectMap, command: []const u8, events: []const []const u8, action: Action) !Edit {
    const hooks = root.getPtr("hooks") orelse blk: {
        if (action != .install) return .{};
        try root.put(a, "hooks", .{ .object = .{} });
        break :blk root.getPtr("hooks").?;
    };
    if (hooks.* != .object) return error.InvalidHarnessHooks;
    var result: Edit = .{};
    for (events) |event| {
        const groups = hooks.object.getPtr(event) orelse blk: {
            if (action != .install) continue;
            try hooks.object.put(a, event, .{ .array = .init(a) });
            break :blk hooks.object.getPtr(event).?;
        };
        if (groups.* != .array) return error.InvalidHarnessHooks;
        var matched = false;
        var index: usize = groups.array.items.len;
        while (index != 0) {
            index -= 1;
            const group = &groups.array.items[index];
            if (group.* != .object) continue;
            const handlers = group.object.getPtr("hooks") orelse continue;
            if (handlers.* != .array) continue;
            var removed = false;
            var handler_index = handlers.array.items.len;
            while (handler_index != 0) {
                handler_index -= 1;
                const handler = handlers.array.items[handler_index];
                if (handler != .object) continue;
                const kind = handler.object.get("type") orelse continue;
                const value = handler.object.get("command") orelse continue;
                if (kind != .string or value != .string or !std.mem.eql(u8, kind.string, "command") or
                    !std.mem.eql(u8, value.string, command)) continue;
                matched = true;
                if (action == .uninstall) {
                    _ = handlers.array.orderedRemove(handler_index);
                    removed = true;
                    result.changed = true;
                }
            }
            if (removed and handlers.array.items.len == 0)
                _ = groups.array.orderedRemove(index);
        }
        if (matched or action == .install) result.registered += 1;
        if (action == .install and !matched) {
            var handler: std.json.ObjectMap = .{};
            try handler.put(a, "type", .{ .string = "command" });
            try handler.put(a, "command", .{ .string = command });
            var handlers: std.json.Array = .init(a);
            try handlers.append(.{ .object = handler });
            var group: std.json.ObjectMap = .{};
            try group.put(a, "hooks", .{ .array = handlers });
            try groups.array.append(.{ .object = group });
            result.changed = true;
        } else if (action == .uninstall and matched and groups.array.items.len == 0) {
            _ = hooks.object.orderedRemove(event);
        }
    }
    if (action == .uninstall and result.changed and hooks.object.count() == 0) _ = root.orderedRemove("hooks");
    return result;
}

fn readFile(a: std.mem.Allocator, path: []const u8) !?[]const u8 {
    const runtime = io.get();
    const file = std.Io.Dir.openFileAbsolute(runtime, path, .{ .allow_directory = false, .follow_symlinks = false }) catch |err| switch (err) {
        error.FileNotFound => return null,
        else => return err,
    };
    defer file.close(runtime);
    if ((try file.stat(runtime)).kind != .file) return error.NotRegularFile;
    var reader = file.reader(runtime, &.{});
    return try reader.interface.allocRemaining(a, settings_limit);
}

fn writeFile(path: []const u8, bytes: []const u8, replace: bool) !void {
    const runtime = io.get();
    var file = try std.Io.Dir.cwd().createFileAtomic(runtime, path, .{
        .permissions = .fromMode(0o600),
        .make_path = true,
        .replace = replace,
    });
    defer file.deinit(runtime);
    try file.file.writeStreamingAll(runtime, bytes);
    try file.file.sync(runtime);
    if (replace) try file.replace(runtime) else try file.link(runtime);
}
