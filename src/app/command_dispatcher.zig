const std = @import("std");
const io = @import("../io.zig");
const builtin = @import("builtin");
const command_ipc = @import("../ipc.zig");
const command_mod = @import("../command.zig");
const mux_mod = @import("../mux.zig");
const SplitDirection = mux_mod.SplitDirection;
const FocusDirection = mux_mod.FocusDirection;
const app_mod = @import("../app.zig");
const App = app_mod.App;
const htp = @import("htp.zig");
const ui_semantics = @import("../ui/semantics.zig");
const screenshot = @import("../render/screenshot.zig");
const SplitCommandMode = app_mod.SplitCommandMode;
const mux_ops = @import("session_controller.zig");
const lua_panes = @import("lua_panes.zig");
const notification = @import("../notification.zig");

const LUA_NOREF: c_int = -1;

const libc = if (builtin.os.tag == .windows) void else @import("posix_c");

const win32_env = if (builtin.os.tag == .windows) struct {
    pub extern "kernel32" fn SetEnvironmentVariableW(name: [*:0]const u16, value: ?[*:0]const u16) callconv(.winapi) i32;
} else struct {};

pub const PaneTagEntry = struct {
    pane_id: usize,
    tags: std.StringArrayHashMapUnmanaged(void) = .empty,

    pub fn deinit(self: *PaneTagEntry, allocator: std.mem.Allocator) void {
        var it = self.tags.iterator();
        while (it.next()) |entry| allocator.free(entry.key_ptr.*);
        self.tags.deinit(allocator);
    }
};

pub const PendingCommandRequest = struct {
    request: command_mod.Request,
    response: ?command_mod.Response = null,
    done: bool = false,
};

pub const CommandExecutionMode = enum {
    sync,
    deferred,
};

fn setProcessEnvVar(name: []const u8, value: []const u8) !void {
    if (builtin.os.tag == .windows) {
        const name_w = try std.unicode.utf8ToUtf16LeAllocZ(std.heap.page_allocator, name);
        defer std.heap.page_allocator.free(name_w);
        const value_w = try std.unicode.utf8ToUtf16LeAllocZ(std.heap.page_allocator, value);
        defer std.heap.page_allocator.free(value_w);
        if (win32_env.SetEnvironmentVariableW(name_w.ptr, value_w.ptr) == 0) return error.SetEnvironmentVariableFailed;
        return;
    }

    const name_z = try std.heap.page_allocator.dupeSentinel(u8, name, 0);
    defer std.heap.page_allocator.free(name_z);
    const value_z = try std.heap.page_allocator.dupeSentinel(u8, value, 0);
    defer std.heap.page_allocator.free(value_z);
    if (libc.setenv(name_z.ptr, value_z.ptr, 1) != 0) return error.SetEnvironmentVariableFailed;
}

fn unsetProcessEnvVar(name: []const u8) !void {
    if (builtin.os.tag == .windows) {
        const name_w = try std.unicode.utf8ToUtf16LeAllocZ(std.heap.page_allocator, name);
        defer std.heap.page_allocator.free(name_w);
        if (win32_env.SetEnvironmentVariableW(name_w.ptr, null) == 0) return error.SetEnvironmentVariableFailed;
        return;
    }

    const name_z = try std.heap.page_allocator.dupeSentinel(u8, name, 0);
    defer std.heap.page_allocator.free(name_z);
    if (libc.unsetenv(name_z.ptr) != 0) return error.SetEnvironmentVariableFailed;
}

fn sortStringsAsc(_: void, lhs: []const u8, rhs: []const u8) bool {
    return std.mem.order(u8, lhs, rhs) == .lt;
}

fn appendOwnedJsonString(array: *std.json.Array, allocator: std.mem.Allocator, value: []const u8) !void {
    try array.append(.{ .string = try allocator.dupe(u8, value) });
}

pub fn parseFocusDirection(direction: []const u8) ?FocusDirection {
    if (std.mem.eql(u8, direction, "left")) return .left;
    if (std.mem.eql(u8, direction, "right")) return .right;
    if (std.mem.eql(u8, direction, "up")) return .up;
    if (std.mem.eql(u8, direction, "down")) return .down;
    return null;
}

pub fn parseSplitDirection(direction: []const u8) ?SplitDirection {
    if (std.mem.eql(u8, direction, "vertical") or std.mem.eql(u8, direction, "horizontal")) {
        return if (std.mem.eql(u8, direction, "horizontal")) .horizontal else .vertical;
    }
    if (std.mem.eql(u8, direction, "left") or std.mem.eql(u8, direction, "right")) return .horizontal;
    if (std.mem.eql(u8, direction, "up") or std.mem.eql(u8, direction, "down")) return .vertical;
    return null;
}

fn okNull() command_mod.Response {
    return .ok(null);
}

pub fn startCommandTransport(self: *App) void {
    if (self.command_ipc_server != null) return;
    self.command_ipc_server = command_ipc.Server.init(self.allocator, self, commandIpcHandler);
    self.command_ipc_server.?.start() catch |err| {
        std.log.warn("command-ipc: failed to start: {s}", .{@errorName(err)});
        self.command_ipc_server.?.deinit();
        self.command_ipc_server = null;
        return;
    };
    if (self.command_ipc_server.?.address()) |addr| {
        std.log.info("command-ipc: listening on {s}", .{addr});
        setProcessEnvVar(command_ipc.EnvVar, addr) catch |err| {
            std.log.warn("command-ipc: failed to export {s}: {s}", .{ command_ipc.EnvVar, @errorName(err) });
        };
    }
    syncCommandTimingEnv(self);
}

pub fn syncCommandTimingEnv(self: *App) void {
    if (self.config.command_timing) {
        std.log.info("command-ipc: command_timing enabled", .{});
        setProcessEnvVar(command_ipc.TimingEnvVar, "1") catch |err| {
            std.log.warn("command-ipc: failed to export {s}: {s}", .{ command_ipc.TimingEnvVar, @errorName(err) });
        };
        return;
    }

    std.log.info("command-ipc: command_timing disabled", .{});
    unsetProcessEnvVar(command_ipc.TimingEnvVar) catch |err| {
        std.log.warn("command-ipc: failed to clear {s}: {s}", .{ command_ipc.TimingEnvVar, @errorName(err) });
    };
}

pub fn drainPendingCommand(self: *App) void {
    self.command_mutex.lockUncancelable(io.get());
    defer self.command_mutex.unlock(io.get());

    const pending = self.pending_command orelse return;
    if (pending.done) return;

    if (pending.request.kind() == .pane_screenshot or pending.request.kind() == .tab_screenshot) {
        self.pending_screenshot = pending;
        return;
    }

    const timing_enabled = self.config.command_timing;
    const start_ns = if (timing_enabled) io.nanoTimestamp() else 0;
    pending.response = switch (commandExecutionMode(pending.request.kind())) {
        .sync => executeCommand(self, pending.request) catch |err| command_mod.Response.fail("internal", @errorName(err)),
        .deferred => enqueueDeferredCommand(self, pending.request),
    };
    if (timing_enabled) {
        std.log.info("command-ipc: dispatch_ms={d:.3} kind={s}", .{ elapsedMs(start_ns), @tagName(pending.request.kind()) });
    }
    pending.done = true;
    self.command_done.broadcast(io.get());
}

pub fn runCommandSync(self: *App, request: command_mod.Request) command_mod.Response {
    var pending = PendingCommandRequest{ .request = request };

    self.command_mutex.lockUncancelable(io.get());
    defer self.command_mutex.unlock(io.get());

    while (self.pending_command != null and !self.command_shutting_down) {
        self.command_done.waitUncancelable(io.get(), &self.command_mutex);
    }

    if (self.command_shutting_down) return command_mod.Response.fail("shutting_down", "Hollow is shutting down");

    self.pending_command = &pending;
    self.signalWake();
    self.command_ready.signal(io.get());

    while (!pending.done) {
        self.command_done.waitUncancelable(io.get(), &self.command_mutex);
    }

    self.pending_command = null;
    self.command_done.broadcast(io.get());
    return pending.response orelse command_mod.Response.fail("internal", "missing command response");
}

pub fn hasPendingCommand(self: *App) bool {
    self.command_mutex.lockUncancelable(io.get());
    defer self.command_mutex.unlock(io.get());

    const pending = self.pending_command orelse return false;
    return !pending.done;
}

pub fn hasPendingScreenshot(self: *App) bool {
    return self.pending_screenshot != null;
}

pub fn finishScreenshot(self: *App, pixels: ?[]const u8, frame_width: usize, frame_height: usize) void {
    const pending = self.pending_screenshot orelse return;
    self.pending_screenshot = null;
    pending.response = if (pixels) |rgba|
        exportScreenshot(self, pending.request, rgba, frame_width, frame_height) catch |err| command_mod.Response.fail("screenshot_error", @errorName(err))
    else
        command_mod.Response.fail("screenshot_unavailable", "framebuffer capture unavailable");
    self.command_mutex.lockUncancelable(io.get());
    defer self.command_mutex.unlock(io.get());
    pending.done = true;
    self.command_done.broadcast(io.get());
}

fn exportScreenshot(self: *App, request: command_mod.Request, pixels: []const u8, frame_width: usize, frame_height: usize) !command_mod.Response {
    const args = switch (request.data) {
        .pane_screenshot, .tab_screenshot => |args| args,
        else => unreachable,
    };
    const path = args.path;
    if (path.len == 0) return command_mod.Response.fail("invalid_args", "empty screenshot path");
    const tab = self.activeTab() orelse return command_mod.Response.fail("not_visible", "no active tab");
    var x: usize = 0;
    var y: usize = 0;
    var width = frame_width;
    var height = frame_height;
    if (request.kind() == .tab_screenshot) {
        if (args.id) |id| {
            if (tab.id != id) return command_mod.Response.fail("not_visible", "tab is not visible");
        }
    } else {
        const pane = if (args.id) |id|
            self.findPaneById(id)
        else if (request.ctx.pane_id != 0)
            self.findPaneById(request.ctx.pane_id)
        else
            self.activePane() orelse return command_mod.Response.fail("not_visible", "no active pane");
        const target = pane orelse return command_mod.Response.fail("not_found", "pane not found");
        if (std.mem.indexOfScalar(*@import("../pane.zig").Pane, tab.panes.items, target) == null or
            (tab.maximized_pane != null and tab.maximized_pane.? != target))
            return command_mod.Response.fail("not_visible", "pane is not visible");
        x = target.x_px;
        y = target.y_px;
        width = target.width_px;
        height = target.height_px;
    }
    const png = screenshot.encode(self.allocator, pixels, frame_width, x, y, width, height) catch |err| switch (err) {
        error.InvalidScreenshotBounds => return command_mod.Response.fail("not_visible", "pane is outside framebuffer"),
        else => return err,
    };
    defer self.allocator.free(png);
    try std.Io.Dir.cwd().writeFile(io.get(), .{ .sub_path = path, .data = png });
    var object: std.json.ObjectMap = .empty;
    errdefer command_mod.deinitJsonValue(self.allocator, .{ .object = object });
    try object.put(self.allocator, try self.allocator.dupe(u8, "path"), .{ .string = try self.allocator.dupe(u8, path) });
    try object.put(self.allocator, try self.allocator.dupe(u8, "width"), .{ .integer = @intCast(width) });
    try object.put(self.allocator, try self.allocator.dupe(u8, "height"), .{ .integer = @intCast(height) });
    return .ok(.{ .object = object });
}

fn elapsedMs(start_ns: i128) f64 {
    return @as(f64, @floatFromInt(io.nanoTimestamp() - start_ns)) / @as(f64, @floatFromInt(std.time.ns_per_ms));
}

fn commandExecutionMode(kind: command_mod.Kind) CommandExecutionMode {
    return if (command_mod.contract.isDeferred(kind)) .deferred else .sync;
}

fn enqueueDeferredCommand(self: *App, request: command_mod.Request) command_mod.Response {
    switch (request.data) {
        .workspace_new => |args| return enqueueWorkspaceNewCommand(self, args),
        .workspace_close => |args| {
            if (!self.enqueueMouse(.{ .close_workspace = args.id })) return command_mod.Response.fail("error", "command queue full");
            return okNull();
        },
        .workspace_next => {
            if (!self.enqueueMouse(.next_workspace)) return command_mod.Response.fail("error", "command queue full");
            return okNull();
        },
        .workspace_prev => {
            if (!self.enqueueMouse(.prev_workspace)) return command_mod.Response.fail("error", "command queue full");
            return okNull();
        },
        .workspace_select => |args| {
            const index = args.index;
            if (!self.enqueueMouse(.{ .switch_workspace = index -| 1 })) return command_mod.Response.fail("error", "command queue full");
            return okNull();
        },
        .workspace_rename => |args| return enqueueWorkspaceRenameCommand(self, args),
        .tab_new => |args| return enqueueTabNewCommand(self, args),
        .tab_close => |args| return enqueueTabCloseCommand(self, args),
        .tab_next => {
            if (!self.enqueueMouse(.next_tab)) return command_mod.Response.fail("error", "command queue full");
            return okNull();
        },
        .tab_prev => {
            if (!self.enqueueMouse(.prev_tab)) return command_mod.Response.fail("error", "command queue full");
            return okNull();
        },
        .tab_select => |args| return enqueueTabSelectCommand(self, args),
        .tab_rename => return enqueueCommandRequest(self, request),
        .pane_split => |args| return enqueuePaneSplitCommand(self, args),
        .pane_popup => |args| return enqueuePanePopupCommand(self, args),
        .pane_close => return enqueueCommandRequest(self, request),
        .pane_zoom => |args| return enqueuePaneZoomCommand(self, args),
        .pane_float => |args| return enqueuePaneFloatingCommand(self, args, true),
        .pane_tile => |args| return enqueuePaneFloatingCommand(self, args, false),
        .pane_hide => |args| return enqueuePaneVisibleCommand(self, args, false),
        .pane_show => |args| return enqueuePaneVisibleCommand(self, args, true),
        .pane_minimize => |args| return enqueuePaneMinimizedCommand(self, args, true),
        .pane_unminimize => |args| return enqueuePaneMinimizedCommand(self, args, false),
        .pane_toggle_minimized => {
            if (!self.enqueueMouse(.toggle_pane_minimized)) return command_mod.Response.fail("error", "command queue full");
            return okNull();
        },
        .pane_dock => |args| return enqueuePaneDockCommand(self, args),
        .pane_undock => |args| {
            if (!self.enqueueMouse(.{ .undock_pane = args.id })) return command_mod.Response.fail("error", "command queue full");
            return okNull();
        },
        .pane_move => |args| return enqueuePaneMoveCommand(self, args),
        .pane_resize => |args| return enqueuePaneResizeCommand(self, args),
        .pane_send_text, .pane_bell, .send_keys => return enqueueCommandRequest(self, request),
        .pane_set_tag => return enqueueCommandRequest(self, request),
        .pane_remove_tag => return enqueueCommandRequest(self, request),
        .pane_set_tags => return enqueueCommandRequest(self, request),
        .focus => |args| return enqueueFocusCommand(self, args),
        .scroll => |args| return enqueueScrollCommand(self, args),
        .config_reload => {
            if (!self.enqueueMouse(.reload_config)) return command_mod.Response.fail("error", "command queue full");
            return okNull();
        },
        .config_theme => return enqueueCommandRequest(self, request),
        .run => |args| return enqueueTabNewCommand(self, .{ .cmd = args.cmd, .cwd = args.cwd, .domain = args.domain }),
        .emit => return enqueueCommandRequest(self, request),
        else => return enqueueCommandRequest(self, request),
    }
}

fn enqueueCommandRequest(self: *App, request: command_mod.Request) command_mod.Response {
    var cloned = cloneCommandRequest(self, request) catch return command_mod.Response.fail("internal", "oom");
    errdefer cloned.deinit(self.allocator);
    if (!self.enqueueMouse(.{ .command_request = cloned })) {
        cloned.deinit(self.allocator);
        return command_mod.Response.fail("error", "command queue full");
    }
    return okNull();
}

fn cloneCommandRequest(self: *App, request: command_mod.Request) !command_mod.Request {
    return request.clone(self.allocator);
}

fn enqueueTabNewCommand(self: *App, request: command_mod.Launch) command_mod.Response {
    const owned_cwd = if (request.cwd) |value| self.allocator.dupe(u8, value) catch return command_mod.Response.fail("internal", "oom") else null;
    errdefer if (owned_cwd) |value| self.allocator.free(value);
    const owned_domain = if (request.domain) |value| self.allocator.dupe(u8, value) catch return command_mod.Response.fail("internal", "oom") else null;
    errdefer if (owned_domain) |value| self.allocator.free(value);
    const owned_command = if (request.cmd) |value| self.allocator.dupe(u8, value) catch return command_mod.Response.fail("internal", "oom") else null;
    errdefer if (owned_command) |value| self.allocator.free(value);
    if (!self.enqueueMouse(.{ .new_tab = .{ .cwd = owned_cwd, .domain_name = owned_domain, .command = owned_command, .callback_ref = LUA_NOREF } })) {
        if (owned_command) |value| self.allocator.free(value);
        if (owned_domain) |value| self.allocator.free(value);
        if (owned_cwd) |value| self.allocator.free(value);
        return command_mod.Response.fail("error", "command queue full");
    }
    return okNull();
}

fn enqueueWorkspaceNewCommand(self: *App, request: command_mod.WorkspaceNew) command_mod.Response {
    const owned_cwd = if (request.cwd) |value| self.allocator.dupe(u8, value) catch return command_mod.Response.fail("internal", "oom") else null;
    errdefer if (owned_cwd) |value| self.allocator.free(value);
    const owned_domain = if (request.domain) |value| self.allocator.dupe(u8, value) catch return command_mod.Response.fail("internal", "oom") else null;
    errdefer if (owned_domain) |value| self.allocator.free(value);
    const owned_command = if (request.cmd) |value| self.allocator.dupe(u8, value) catch return command_mod.Response.fail("internal", "oom") else null;
    errdefer if (owned_command) |value| self.allocator.free(value);
    const owned_name = if (request.name) |value| self.allocator.dupe(u8, value) catch return command_mod.Response.fail("internal", "oom") else null;
    errdefer if (owned_name) |value| self.allocator.free(value);
    if (!self.enqueueMouse(.{ .new_workspace = .{ .cwd = owned_cwd, .domain_name = owned_domain, .command = owned_command, .name = owned_name, .callback_ref = LUA_NOREF, .queued_at_ms = io.milliTimestamp() } })) {
        if (owned_name) |value| self.allocator.free(value);
        if (owned_command) |value| self.allocator.free(value);
        if (owned_domain) |value| self.allocator.free(value);
        if (owned_cwd) |value| self.allocator.free(value);
        return command_mod.Response.fail("error", "command queue full");
    }
    return okNull();
}

fn enqueueWorkspaceRenameCommand(self: *App, request: command_mod.Rename) command_mod.Response {
    const name = request.name;
    if (request.id) |workspace_id| {
        const found = if (self.mux) |*mux| mux.workspaceById(workspace_id) != null else false;
        if (!found) return command_mod.Response.fail("invalid_args", "unknown workspace id");
    }
    const owned_name = self.allocator.dupe(u8, name) catch return command_mod.Response.fail("internal", "oom");
    if (!self.enqueueMouse(.{ .set_workspace_name = .{ .name = owned_name, .workspace_id = request.id } })) {
        self.allocator.free(owned_name);
        return command_mod.Response.fail("error", "command queue full");
    }
    return okNull();
}

fn enqueueTabCloseCommand(self: *App, request: command_mod.Id) command_mod.Response {
    if (request.id) |tab_id| {
        const index = mux_ops.tabIndexById(self, tab_id) orelse return command_mod.Response.fail("invalid_args", "unknown tab id");
        if (!self.enqueueMouse(.{ .close_tab_at = index })) return command_mod.Response.fail("error", "command queue full");
        return okNull();
    }
    if (!self.enqueueMouse(.close_tab)) return command_mod.Response.fail("error", "command queue full");
    return okNull();
}

fn enqueueTabSelectCommand(self: *App, request: command_mod.RequiredId) command_mod.Response {
    const tab_id = request.id;
    const index = mux_ops.tabIndexById(self, tab_id) orelse return command_mod.Response.fail("invalid_args", "unknown tab id");
    if (!self.enqueueMouse(.{ .switch_tab = index })) return command_mod.Response.fail("error", "command queue full");
    return okNull();
}

fn enqueuePaneSplitCommand(self: *App, request: command_mod.Split) command_mod.Response {
    const direction_text = request.direction;
    const direction = parseSplitDirection(direction_text) orelse return command_mod.Response.fail("invalid_args", "invalid pane direction");
    const owned_domain = if (request.domain) |value| self.allocator.dupe(u8, value) catch return command_mod.Response.fail("internal", "oom") else null;
    errdefer if (owned_domain) |value| self.allocator.free(value);
    const owned_cwd = if (request.cwd) |value| self.allocator.dupe(u8, value) catch return command_mod.Response.fail("internal", "oom") else null;
    errdefer if (owned_cwd) |value| self.allocator.free(value);
    const owned_command = if (request.cmd) |value| self.allocator.dupe(u8, value) catch return command_mod.Response.fail("internal", "oom") else null;
    errdefer if (owned_command) |value| self.allocator.free(value);
    if (!self.enqueueMouse(.{ .split_pane = .{
        .direction = direction,
        .ratio = @floatCast(request.ratio orelse 0.5),
        .domain_name = owned_domain,
        .cwd = owned_cwd,
        .command = owned_command,
        .command_mode = .spawn,
        .close_on_exit = false,
        .floating = false,
        .fullscreen = false,
        .x = null,
        .y = null,
        .width = null,
        .height = null,
        .callback_ref = LUA_NOREF,
    } })) {
        if (owned_command) |value| self.allocator.free(value);
        if (owned_cwd) |value| self.allocator.free(value);
        if (owned_domain) |value| self.allocator.free(value);
        return command_mod.Response.fail("error", "command queue full");
    }
    return okNull();
}

fn enqueuePanePopupCommand(self: *App, request: command_mod.PanePopup) command_mod.Response {
    const cmd = request.cmd;
    const owned_domain = if (request.domain) |value| self.allocator.dupe(u8, value) catch return command_mod.Response.fail("internal", "oom") else null;
    errdefer if (owned_domain) |value| self.allocator.free(value);
    const owned_cwd = if (request.cwd) |value| self.allocator.dupe(u8, value) catch return command_mod.Response.fail("internal", "oom") else null;
    errdefer if (owned_cwd) |value| self.allocator.free(value);
    const owned_command = self.allocator.dupe(u8, cmd) catch return command_mod.Response.fail("internal", "oom");
    errdefer self.allocator.free(owned_command);
    if (!self.enqueueMouse(.{ .split_pane = .{
        .direction = .vertical,
        .ratio = 0.5,
        .domain_name = owned_domain,
        .cwd = owned_cwd,
        .command = owned_command,
        .command_mode = .spawn,
        .close_on_exit = false,
        .floating = true,
        .fullscreen = false,
        .x = if (request.x) |value| @floatCast(value) else null,
        .y = if (request.y) |value| @floatCast(value) else null,
        .width = if (request.width) |value| @floatCast(value) else null,
        .height = if (request.height) |value| @floatCast(value) else null,
        .callback_ref = LUA_NOREF,
    } })) {
        self.allocator.free(owned_command);
        if (owned_cwd) |value| self.allocator.free(value);
        if (owned_domain) |value| self.allocator.free(value);
        return command_mod.Response.fail("error", "command queue full");
    }
    return okNull();
}

fn enqueuePaneZoomCommand(self: *App, request: command_mod.RequiredId) command_mod.Response {
    const pane_id = request.id;
    if (!self.enqueueMouse(.{ .toggle_pane_maximized = .{ .pane_id = pane_id, .show_background = false } })) return command_mod.Response.fail("error", "command queue full");
    return okNull();
}

fn enqueuePaneFloatingCommand(self: *App, request: command_mod.RequiredId, floating: bool) command_mod.Response {
    const pane_id = request.id;
    if (!self.enqueueMouse(.{ .set_pane_floating = .{ .pane_id = pane_id, .floating = floating } })) return command_mod.Response.fail("error", "command queue full");
    return okNull();
}

fn enqueuePaneVisibleCommand(self: *App, request: command_mod.RequiredId, visible: bool) command_mod.Response {
    if (!self.enqueueMouse(.{ .set_pane_visible = .{ .pane_id = request.id, .visible = visible } })) return command_mod.Response.fail("error", "command queue full");
    return okNull();
}

fn enqueuePaneMinimizedCommand(self: *App, request: command_mod.RequiredId, minimized: bool) command_mod.Response {
    const pane = self.findPaneById(request.id) orelse return command_mod.Response.fail("not_found", "pane not found");
    if (!pane.is_floating or pane.is_hidden) return command_mod.Response.fail("invalid_args", "pane must be floating and not hidden");
    if (!self.enqueueMouse(.{ .set_pane_minimized = .{ .pane_id = request.id, .minimized = minimized } })) return command_mod.Response.fail("error", "command queue full");
    return okNull();
}

const DockArgs = struct { edge: mux_mod.PaneEdge, scope: mux_mod.DockScope, ratio: f32 };

fn parseDockArgs(request: command_mod.PaneDock) ?DockArgs {
    const edge = std.meta.stringToEnum(mux_mod.PaneEdge, request.edge) orelse return null;
    const scope = if (request.scope) |value| std.meta.stringToEnum(mux_mod.DockScope, value) orelse return null else .global;
    const ratio = request.ratio orelse 0.3;
    if (!(ratio > 0 and ratio < 1)) return null;
    return .{ .edge = edge, .scope = scope, .ratio = @floatCast(ratio) };
}

fn enqueuePaneDockCommand(self: *App, request: command_mod.PaneDock) command_mod.Response {
    const args = parseDockArgs(request) orelse return command_mod.Response.fail("invalid_args", "dock needs edge left|right|top|bottom, scope global|workspace, ratio in (0, 1)");
    if (!self.enqueueMouse(.{ .dock_pane = .{ .pane_id = request.id, .edge = args.edge, .scope = args.scope, .ratio = args.ratio } })) return command_mod.Response.fail("error", "command queue full");
    return okNull();
}

fn enqueuePaneMoveCommand(self: *App, request: command_mod.PaneMove) command_mod.Response {
    const pane_id = request.id;
    const direction = request.direction;
    const focus_direction = parseFocusDirection(direction) orelse return command_mod.Response.fail("invalid_args", "invalid pane direction");
    if (!self.enqueueMouse(.{ .move_pane = .{ .pane_id = pane_id, .direction = focus_direction, .amount = @floatCast(request.amount orelse 0.08) } })) return command_mod.Response.fail("error", "command queue full");
    return okNull();
}

fn enqueuePaneResizeCommand(self: *App, request: command_mod.Move) command_mod.Response {
    const direction = request.direction;
    const split_direction = parseSplitDirection(direction) orelse return command_mod.Response.fail("invalid_args", "invalid pane direction");
    const amount = @as(f32, @floatCast(request.amount orelse 0));
    const delta: f32 = if (std.mem.eql(u8, direction, "left") or std.mem.eql(u8, direction, "up")) -@abs(amount) else @abs(amount);
    if (!self.enqueueMouse(.{ .resize_pane = .{ .direction = split_direction, .delta = delta } })) return command_mod.Response.fail("error", "command queue full");
    return okNull();
}

fn enqueueFocusCommand(self: *App, request: command_mod.Direction) command_mod.Response {
    const direction = request.direction;
    const focus_direction = parseFocusDirection(direction) orelse return command_mod.Response.fail("invalid_args", "invalid focus direction");
    if (!self.enqueueMouse(.{ .focus_pane = focus_direction })) return command_mod.Response.fail("error", "command queue full");
    return okNull();
}

fn enqueueScrollCommand(self: *App, request: command_mod.Direction) command_mod.Response {
    const target = request.direction;
    if (std.mem.eql(u8, target, "top")) {
        if (!self.enqueueMouse(.scroll_active_top)) return command_mod.Response.fail("error", "command queue full");
    } else if (std.mem.eql(u8, target, "bottom")) {
        if (!self.enqueueMouse(.scroll_active_bottom)) return command_mod.Response.fail("error", "command queue full");
    } else if (std.mem.eql(u8, target, "page-up")) {
        if (!self.enqueueMouse(.{ .scroll_active_page = -1 })) return command_mod.Response.fail("error", "command queue full");
    } else if (std.mem.eql(u8, target, "page-down")) {
        if (!self.enqueueMouse(.{ .scroll_active_page = 1 })) return command_mod.Response.fail("error", "command queue full");
    } else {
        return command_mod.Response.fail("invalid_args", "invalid scroll target");
    }
    return okNull();
}

pub fn findPaneTagEntry(self: *App, pane_id: usize) ?*PaneTagEntry {
    for (self.pane_tags.items) |*entry| {
        if (entry.pane_id == pane_id) return entry;
    }
    return null;
}

fn ensurePaneTagEntry(self: *App, pane_id: usize) !*PaneTagEntry {
    if (findPaneTagEntry(self, pane_id)) |entry| return entry;
    try self.pane_tags.append(self.allocator, .{ .pane_id = pane_id });
    return &self.pane_tags.items[self.pane_tags.items.len - 1];
}

fn normalizePaneTag(tag: []const u8) ?[]const u8 {
    const trimmed = std.mem.trim(u8, tag, " \t\r\n");
    if (trimmed.len == 0) return null;
    return trimmed;
}

pub fn getPaneTags(self: *App, pane_id: usize) !std.json.Value {
    var array = std.json.Array.init(self.allocator);
    errdefer {
        for (array.items) |item| app_mod.deinitJsonValue(self.allocator, item);
        array.deinit();
    }

    const entry = findPaneTagEntry(self, pane_id) orelse return .{ .array = array };
    var tags: std.ArrayListUnmanaged([]const u8) = .empty;
    defer tags.deinit(self.allocator);

    var it = entry.tags.iterator();
    while (it.next()) |item| try tags.append(self.allocator, item.key_ptr.*);
    std.sort.insertion([]const u8, tags.items, {}, sortStringsAsc);
    for (tags.items) |tag| try appendOwnedJsonString(&array, self.allocator, tag);
    return .{ .array = array };
}

pub fn setPaneTags(self: *App, pane_id: usize, tags: []const []const u8) !void {
    const entry = try ensurePaneTagEntry(self, pane_id);
    entry.deinit(self.allocator);
    entry.* = .{ .pane_id = pane_id };

    for (tags) |tag| {
        const normalized = normalizePaneTag(tag) orelse continue;
        const gop = try entry.tags.getOrPut(self.allocator, normalized);
        if (!gop.found_existing) gop.key_ptr.* = try self.allocator.dupe(u8, normalized);
    }

    if (entry.tags.count() == 0) clearPaneTags(self, pane_id);
}

pub fn addPaneTag(self: *App, pane_id: usize, tag: []const u8) !void {
    const normalized = normalizePaneTag(tag) orelse return;
    const entry = try ensurePaneTagEntry(self, pane_id);
    const gop = try entry.tags.getOrPut(self.allocator, normalized);
    if (!gop.found_existing) gop.key_ptr.* = try self.allocator.dupe(u8, normalized);
}

pub fn removePaneTag(self: *App, pane_id: usize, tag: []const u8) void {
    const normalized = normalizePaneTag(tag) orelse return;
    const entry = findPaneTagEntry(self, pane_id) orelse return;
    const removed = entry.tags.fetchSwapRemove(normalized) orelse return;
    self.allocator.free(removed.key);
    if (entry.tags.count() == 0) clearPaneTags(self, pane_id);
}

pub fn clearPaneTags(self: *App, pane_id: usize) void {
    var index: usize = 0;
    while (index < self.pane_tags.items.len) : (index += 1) {
        if (self.pane_tags.items[index].pane_id != pane_id) continue;
        self.pane_tags.items[index].deinit(self.allocator);
        _ = self.pane_tags.swapRemove(index);
        return;
    }
}

pub fn deinitPaneTags(self: *App) void {
    for (self.pane_tags.items) |*entry| entry.deinit(self.allocator);
    self.pane_tags.deinit(self.allocator);
}

pub fn executeCommand(self: *App, request: command_mod.Request) !command_mod.Response {
    try command_mod.validate(request.data);
    return switch (request.data) {
        .get_pane => |args| .ok(try self.snapshotPaneValue(args.id orelse request.ctx.pane_id)),
        .get_pane_resume => |args| blk: {
            const id = app_mod.session_query.beginResumeInspection(self, args.id orelse request.ctx.pane_id) catch |err| break :blk switch (err) {
                error.OutOfMemory => err,
                error.PaneNotFound => .fail("pane_not_found", "pane does not exist"),
                error.NotSessionPane, error.Unsupported => .fail("unsupported", "pane does not support program resume inspection"),
                error.ResourceExhausted => .fail("resource_exhausted", "too many session queries in flight"),
                else => .fail("session_unavailable", @errorName(err)),
            };
            break :blk app_mod.session_query.started(self, id);
        },
        .get_pane_text => |args| .ok(try self.paneTextValue(args.id orelse request.ctx.pane_id)),
        .get_screen => |args| .ok(try self.paneScreenValue(args.id orelse request.ctx.pane_id)),
        .pane_screenshot, .tab_screenshot => command_mod.Response.fail("internal", "screenshot dispatched outside render frame"),
        .get_ui_nodes => .ok(try self.uiNodesValue()),
        .get_revision => revisionResponse(self),
        .get_current_pane => .ok(try self.currentPaneValue()),
        .get_tab => |args| .ok(try self.snapshotTabValue(args.id)),
        .get_current_tab => .ok(try self.currentTabValue()),
        .get_tabs => .ok(try self.tabsValue()),
        .get_panes => |args| if (self.panesValue(args)) |value| .ok(value) else |err| switch (err) {
            error.WorkspaceNotFound => .fail("not_found", "workspace not found"),
            error.TabNotFound => .fail("not_found", "tab not found"),
            else => |e| return e,
        },
        .get_activities => |args| if (self.lua) |*lua|
            .ok(try lua.queryActivities(.{
                .view = args.view,
                .pane_id = args.id,
                .workspace = args.workspace,
                .activity_kind = args.activity_kind,
                .level = args.level,
            }))
        else
            .fail("unavailable", "Activity Center requires an initialized Lua runtime"),
        .get_workspace => |args| .ok(try self.snapshotWorkspaceValue(args.id)),
        .get_current_workspace => .ok(try self.currentWorkspaceValue()),
        .get_workspaces => .ok(try self.workspacesValue()),
        .get_mux_tree => .ok(try self.muxTreeValue()),
        .get_domain => .ok(try self.currentDomainValue()),
        .workspace_new => |args| execWorkspaceNew(self, args),
        .workspace_close => |args| execWorkspaceClose(self, args),
        .workspace_next => execWorkspaceNext(self),
        .workspace_prev => execWorkspacePrev(self),
        .workspace_select => |args| execWorkspaceSelect(self, args),
        .workspace_rename => |args| execWorkspaceRename(self, args),
        .tab_new => |args| execTabNew(self, args),
        .tab_close => |args| execTabClose(self, args),
        .tab_next => execTabNext(self),
        .tab_prev => execTabPrev(self),
        .tab_select => |args| execTabSelect(self, args),
        .tab_rename => |args| execTabRename(self, args),
        .pane_split => |args| execPaneSplit(self, args),
        .pane_popup => |args| execPanePopup(self, args),
        .pane_close => |args| execPaneClose(self, args),
        .pane_zoom => |args| execPaneZoom(self, args),
        .pane_float => |args| execPaneFloating(self, args, true),
        .pane_tile => |args| execPaneFloating(self, args, false),
        .pane_hide => |args| execPaneVisible(self, args, false),
        .pane_show => |args| execPaneVisible(self, args, true),
        .pane_minimize => |args| execPaneMinimized(self, args, true),
        .pane_unminimize => |args| execPaneMinimized(self, args, false),
        .pane_toggle_minimized => blk: {
            mux_ops.toggleFloatingMinimized(self);
            break :blk okNull();
        },
        .pane_dock => |args| execPaneDock(self, args),
        .pane_undock => |args| blk: {
            mux_ops.undockPaneById(self, args.id);
            break :blk okNull();
        },
        .pane_move => |args| execPaneMove(self, args),
        .pane_resize => |args| execPaneResize(self, args),
        .pane_send_text, .send_keys => |args| execPaneSendText(self, args),
        .pane_bell => |args| execPaneBell(self, args),
        .pane_set_tag => |args| execPaneSetTag(self, args),
        .pane_remove_tag => |args| execPaneRemoveTag(self, args),
        .pane_set_tags => |args| execPaneSetTags(self, args),
        .ui_click => |args| execUiClick(self, args),
        .wait_revision => command_mod.Response.fail("internal", "wait_revision dispatched on frame thread"),
        .events_subscribe => try eventsValue(self, .{ .cursor = self.automation_events.subscribe(), .capacity = @import("../automation_events.zig").max_events }),
        .events_read => command_mod.Response.fail("internal", "events_read dispatched on frame thread"),
        .job_spawn => |args| try @import("background_jobs.zig").spawn(self, args),
        .job_get => |args| try @import("background_jobs.zig").get(self, args),
        .job_output => |args| try @import("background_jobs.zig").output(self, args),
        .job_cleanup => |args| @import("background_jobs.zig").cleanup(self, args),
        .session_list => |args| try startSessionQuery(self, .list, null, args.domain),
        .session_kill => |args| try startSessionQuery(self, .kill, args.session, args.domain),
        .session_result => |args| try app_mod.session_query.fetch(self, args.query),
        .session_attach => |args| blk: {
            @import("session_domain.zig").attach(self, args.session, args.domain, args.name, LUA_NOREF);
            break :blk okNull();
        },
        .focus => |args| execFocus(self, args),
        .scroll => |args| execScroll(self, args),
        .get_htp => |args| execGetHtp(self, request.ctx, args),
        .config_reload => execConfigReload(self),
        .config_theme => |args| execConfigTheme(self, args),
        .run => |args| execRun(self, args),
        .emit => |args| execEmit(self, request.ctx, args),
        .api_list => .ok(try command_mod.contract.listValue(self.allocator)),
        .api_describe => |args| blk: {
            const kind = command_mod.parseKind(args.name) catch break :blk command_mod.Response.fail("method_not_found", "unknown command name");
            break :blk .ok(try command_mod.contract.describeValue(self.allocator, kind));
        },
        .capabilities => .ok(try command_mod.contract.capabilitiesValue(self.allocator)),
    };
}

fn startSessionQuery(self: *App, op: app_mod.session_query.Op, session: ?[]const u8, domain: ?[]const u8) !command_mod.Response {
    const id = app_mod.session_query.begin(self, op, session, domain, LUA_NOREF) catch |err| return switch (err) {
        error.OutOfMemory => err,
        error.InvalidSessionId => .fail("invalid_args", "session must be 1 to 128 bytes without NUL"),
        error.ResourceExhausted => .fail("resource_exhausted", "too many session queries in flight; read their results first"),
        error.UnknownDomain, error.PersistenceNotEnabled => .fail("invalid_domain", if (err == error.UnknownDomain) "unknown domain" else "domain does not enable persistent sessions"),
        else => .fail("session_unavailable", @errorName(err)),
    };
    return app_mod.session_query.started(self, id);
}

/// Called on the frame thread by the HTP/file compatibility bridge. Never wait
/// for this same frame thread, and never perform render-time screenshot work.
pub fn executeTransportCommand(self: *App, request: command_mod.Request) !command_mod.Response {
    try command_mod.validate(request.data);
    switch (request.data) {
        .pane_screenshot, .tab_screenshot, .wait_revision, .events_read, .get_pane_resume => return .fail("unsupported_transport", "this command requires socket transport"),
        .session_result => |args| return app_mod.session_query.fetchNonSocket(self, args.query),
        .get_htp => |args| if (std.mem.eql(u8, args.channel, "command_api")) return .fail("invalid_args", "recursive command bridge is not supported"),
        else => {},
    }
    return if (command_mod.contract.isDeferred(request.kind())) enqueueDeferredCommand(self, request) else try executeCommand(self, request);
}

fn commandIpcHandler(app_ptr: *anyopaque, request: command_mod.Request) command_mod.Response {
    const app: *App = @ptrCast(@alignCast(app_ptr));
    if (request.kind() == .wait_revision) return execWaitRevision(app, request.data.wait_revision);
    if (request.kind() == .events_read) return execEventsRead(app, request.data.events_read);
    return runCommandSync(app, request);
}

fn eventsValue(self: *App, value: anytype) !command_mod.Response {
    const text = try std.json.Stringify.valueAlloc(self.allocator, value, .{});
    defer self.allocator.free(text);
    var parsed = try std.json.parseFromSlice(std.json.Value, self.allocator, text, .{});
    defer parsed.deinit();
    return .ok(try command_mod.cloneJsonValue(self.allocator, parsed.value));
}

fn execEventsRead(self: *App, args: command_mod.Args(.events_read)) command_mod.Response {
    const batch = self.automation_events.read(args.after, .{ .id = args.id, .event = args.event, .command_id = args.command_id }, @min(args.timeout_ms orelse 250, 250)) catch |err| return switch (err) {
        error.EventOverflow => .fail("event_overflow", "event cursor expired; events were lost; subscribe again before launching new work"),
        error.InvalidCursor => .fail("invalid_cursor", "cursor is ahead of this host's event journal"),
        else => .fail("shutting_down", "Hollow is shutting down"),
    };
    return eventsValue(self, .{ .cursor = batch.cursor, .events = batch.events[0..batch.count] }) catch .fail("internal", "oom");
}

fn revisionResponse(self: *App) command_mod.Response {
    var object: std.json.ObjectMap = .empty;
    const key = self.allocator.dupe(u8, "revision") catch return command_mod.Response.fail("internal", "oom");
    object.put(self.allocator, key, .{ .integer = @intCast(self.currentAutomationRevision()) }) catch {
        self.allocator.free(key);
        return command_mod.Response.fail("internal", "oom");
    };
    return .ok(.{ .object = object });
}

fn execWaitRevision(self: *App, request: command_mod.Args(.wait_revision)) command_mod.Response {
    const revision = request.revision;
    const timeout_ms = @min(request.timeout_ms orelse 250, 250);
    return switch (self.waitForAutomationRevision(revision, timeout_ms)) {
        .changed => revisionResponse(self),
        .timeout => command_mod.Response.fail("timeout", "revision did not change before timeout"),
        .shutting_down => command_mod.Response.fail("shutting_down", "Hollow is shutting down"),
    };
}

fn execUiClick(self: *App, request: command_mod.Args(.ui_click)) command_mod.Response {
    const node_id = request.node_id;
    const surface = if (request.surface) |value|
        ui_semantics.Surface.parse(value) orelse return command_mod.Response.fail("invalid_args", "invalid UI surface")
    else
        null;
    return switch (self.clickUiNode(node_id, surface, request.generation)) {
        .clicked => revisionResponse(self),
        .unavailable => command_mod.Response.fail("ui_unavailable", "UI snapshot is not available"),
        .stale => command_mod.Response.fail("stale_ui", "UI generation changed"),
        .unknown => command_mod.Response.fail("unknown_ui_node", "UI node was not found"),
        .ambiguous => command_mod.Response.fail("ambiguous_ui_node", "UI node id exists on multiple surfaces; specify surface"),
        .not_actionable => command_mod.Response.fail("ui_node_not_actionable", "UI node does not support click"),
    };
}

fn execWorkspaceNew(self: *App, request: command_mod.WorkspaceNew) command_mod.Response {
    mux_ops.newWorkspace(self, request.cwd, request.domain, request.cmd, request.name, LUA_NOREF);
    return okNull();
}

fn execWorkspaceClose(self: *App, request: command_mod.Id) command_mod.Response {
    mux_ops.closeWorkspace(self, request.id);
    return okNull();
}

fn execWorkspaceNext(self: *App) command_mod.Response {
    mux_ops.nextWorkspace(
        self,
    );
    return okNull();
}

fn execWorkspacePrev(self: *App) command_mod.Response {
    mux_ops.prevWorkspace(
        self,
    );
    return okNull();
}

fn execWorkspaceSelect(self: *App, request: command_mod.Args(.workspace_select)) command_mod.Response {
    const index = request.index;
    mux_ops.switchWorkspace(self, index -| 1);
    return okNull();
}

fn execWorkspaceRename(self: *App, request: command_mod.Rename) command_mod.Response {
    const name = request.name;
    if (request.id) |workspace_id| {
        const found = if (self.mux) |*mux| mux.workspaceById(workspace_id) != null else false;
        if (!found) return command_mod.Response.fail("invalid_args", "unknown workspace id");
    }
    mux_ops.setWorkspaceName(self, name, request.id);
    return okNull();
}

fn execTabNew(self: *App, request: command_mod.Launch) command_mod.Response {
    mux_ops.newTab(self, request.cwd, request.domain, request.cmd, LUA_NOREF, false);
    return okNull();
}

fn execTabClose(self: *App, request: command_mod.Id) command_mod.Response {
    if (request.id) |tab_id| {
        const index = mux_ops.tabIndexById(self, tab_id) orelse return command_mod.Response.fail("invalid_args", "unknown tab id");
        mux_ops.closeTabAt(self, index);
    } else {
        mux_ops.closeTab(
            self,
        );
    }
    return okNull();
}

fn execTabNext(self: *App) command_mod.Response {
    mux_ops.nextTab(
        self,
    );
    return okNull();
}

fn execTabPrev(self: *App) command_mod.Response {
    mux_ops.prevTab(
        self,
    );
    return okNull();
}

fn execTabSelect(self: *App, request: command_mod.RequiredId) command_mod.Response {
    const tab_id = request.id;
    const index = mux_ops.tabIndexById(self, tab_id) orelse return command_mod.Response.fail("invalid_args", "unknown tab id");
    mux_ops.switchTab(self, index);
    return okNull();
}

fn execTabRename(self: *App, request: command_mod.Args(.tab_rename)) command_mod.Response {
    const title = request.name;
    const tab_id = request.id;
    if (!mux_ops.setTabTitleById(self, tab_id, title)) return command_mod.Response.fail("invalid_args", "unknown tab id");
    return okNull();
}

fn execPaneClose(self: *App, request: command_mod.RequiredId) command_mod.Response {
    const pane_id = request.id;
    mux_ops.closePaneById(self, pane_id);
    clearPaneTags(self, pane_id);
    return okNull();
}

fn execPaneSplit(self: *App, request: command_mod.Split) command_mod.Response {
    const direction_text = request.direction;
    const direction = parseSplitDirection(direction_text) orelse return command_mod.Response.fail("invalid_args", "invalid pane direction");
    mux_ops.splitPane(
        self,
        direction,
        @floatCast(request.ratio orelse 0.5),
        request.domain,
        request.cwd,
        request.cmd,
        .spawn,
        false,
        false,
        false,
        null,
        null,
        null,
        null,
        LUA_NOREF,
        null,
        null,
    );
    return okNull();
}

fn execPanePopup(self: *App, request: command_mod.PanePopup) command_mod.Response {
    const cmd = request.cmd;
    mux_ops.splitPane(
        self,
        .vertical,
        0.5,
        request.domain,
        request.cwd,
        cmd,
        .spawn,
        false,
        true,
        false,
        if (request.x) |value| @floatCast(value) else null,
        if (request.y) |value| @floatCast(value) else null,
        if (request.width) |value| @floatCast(value) else null,
        if (request.height) |value| @floatCast(value) else null,
        LUA_NOREF,
        null,
        null,
    );
    return okNull();
}

fn execPaneZoom(self: *App, request: command_mod.RequiredId) command_mod.Response {
    const pane_id = request.id;
    mux_ops.togglePaneMaximizedById(self, pane_id, false);
    return okNull();
}

fn execPaneFloating(self: *App, request: command_mod.RequiredId, floating: bool) command_mod.Response {
    const pane_id = request.id;
    mux_ops.setPaneFloatingById(self, pane_id, floating);
    return okNull();
}

fn execPaneVisible(self: *App, request: command_mod.RequiredId, visible: bool) command_mod.Response {
    mux_ops.setPaneVisibleById(self, request.id, visible);
    return okNull();
}

fn execPaneMinimized(self: *App, request: command_mod.RequiredId, minimized: bool) command_mod.Response {
    const pane = self.findPaneById(request.id) orelse return command_mod.Response.fail("not_found", "pane not found");
    if (!pane.is_floating or pane.is_hidden) return command_mod.Response.fail("invalid_args", "pane must be floating and not hidden");
    mux_ops.setFloatingMinimizedById(self, request.id, minimized);
    return okNull();
}

fn execPaneDock(self: *App, request: command_mod.PaneDock) command_mod.Response {
    const args = parseDockArgs(request) orelse return command_mod.Response.fail("invalid_args", "dock needs edge left|right|top|bottom, scope global|workspace, ratio in (0, 1)");
    mux_ops.dockPaneById(self, request.id, args.edge, args.scope, args.ratio);
    return okNull();
}

fn execPaneMove(self: *App, request: command_mod.PaneMove) command_mod.Response {
    const pane_id = request.id;
    const direction = request.direction;
    const focus_direction = parseFocusDirection(direction) orelse return command_mod.Response.fail("invalid_args", "invalid pane direction");
    mux_ops.movePaneById(self, pane_id, focus_direction, @floatCast(request.amount orelse 0.08));
    return okNull();
}

fn execPaneResize(self: *App, request: command_mod.Move) command_mod.Response {
    const direction = request.direction;
    const split_direction = parseSplitDirection(direction) orelse return command_mod.Response.fail("invalid_args", "invalid pane direction");
    const amount = @as(f32, @floatCast(request.amount orelse 0));
    const delta: f32 = if (std.mem.eql(u8, direction, "left") or std.mem.eql(u8, direction, "up")) -@abs(amount) else @abs(amount);
    mux_ops.resizePane(self, split_direction, delta);
    return okNull();
}

fn execPaneSendText(self: *App, request: command_mod.Text) command_mod.Response {
    const text = request.text;
    const pane_id = request.id;
    if (self.findPaneById(pane_id)) |pane| {
        if (pane.asLua() != null) {
            if (!lua_panes.input(self, pane, text)) return command_mod.Response.fail("unavailable", "Lua pane is not ready");
            return okNull();
        }
    }
    if (!mux_ops.sendTextToPane(self, pane_id, text)) return command_mod.Response.fail("invalid_args", "unknown pane id");
    return okNull();
}

fn execPaneBell(self: *App, request: command_mod.Args(.pane_bell)) command_mod.Response {
    const pane_id = request.id orelse self.currentPaneIdValue();
    if (pane_id == 0) return command_mod.Response.fail("invalid_args", "no active pane");
    const level = if (request.level) |value| notification.Level.parse(value) orelse return command_mod.Response.fail("invalid_args", "invalid bell level") else null;
    const color = if (request.color) |value| notification.parseHexColor(value) orelse return command_mod.Response.fail("invalid_args", "invalid bell color") else null;
    if (!mux_ops.sendBellToPane(self, pane_id, level, color)) return command_mod.Response.fail("invalid_args", "unknown pane id");
    return okNull();
}

fn execPaneSetTag(self: *App, request: command_mod.Tag) command_mod.Response {
    const pane_id = request.id;
    const tag = request.tag;
    addPaneTag(self, pane_id, tag) catch return command_mod.Response.fail("internal", "failed to add pane tag");
    return okNull();
}

fn execPaneRemoveTag(self: *App, request: command_mod.Tag) command_mod.Response {
    const pane_id = request.id;
    const tag = request.tag;
    removePaneTag(self, pane_id, tag);
    return okNull();
}

fn execPaneSetTags(self: *App, request: command_mod.Args(.pane_set_tags)) command_mod.Response {
    const pane_id = request.id;
    setPaneTags(self, pane_id, request.tags) catch return command_mod.Response.fail("internal", "failed to set pane tags");
    return okNull();
}

fn execFocus(self: *App, request: command_mod.Direction) command_mod.Response {
    const direction = request.direction;
    const focus_direction = parseFocusDirection(direction) orelse return command_mod.Response.fail("invalid_args", "invalid focus direction");
    mux_ops.focusPane(self, focus_direction);
    return okNull();
}

fn execScroll(self: *App, request: command_mod.Direction) command_mod.Response {
    const target = request.direction;
    if (std.mem.eql(u8, target, "top")) {
        mux_ops.scrollActiveViewportTop(
            self,
        );
    } else if (std.mem.eql(u8, target, "bottom")) {
        mux_ops.scrollActiveViewportBottom(
            self,
        );
    } else if (std.mem.eql(u8, target, "page-up")) {
        mux_ops.scrollActiveViewportPage(self, -1);
    } else if (std.mem.eql(u8, target, "page-down")) {
        mux_ops.scrollActiveViewportPage(self, 1);
    } else {
        return command_mod.Response.fail("invalid_args", "invalid scroll target");
    }
    return okNull();
}

fn execConfigReload(self: *App) command_mod.Response {
    if (!self.reloadConfig()) return command_mod.Response.fail("error", "reload_config failed");
    return okNull();
}

fn execConfigTheme(self: *App, request: command_mod.Args(.config_theme)) command_mod.Response {
    const name = request.name;
    const theme_payload = std.json.Value{ .object = blk: {
        var object: std.json.ObjectMap = .{};
        errdefer app_mod.deinitJsonValue(self.allocator, .{ .object = object });
        object.put(self.allocator, self.allocator.dupe(u8, "name") catch return command_mod.Response.fail("internal", "oom"), .{ .string = self.allocator.dupe(u8, name) catch return command_mod.Response.fail("internal", "oom") }) catch return command_mod.Response.fail("internal", "oom");
        break :blk object;
    } };
    defer app_mod.deinitJsonValue(self.allocator, theme_payload);

    const result = htp.dispatchHtpEventSync(self, self.currentPaneIdValue(), "set_theme", theme_payload) catch |err| {
        return command_mod.Response.fail("internal", @errorName(err));
    };
    defer result.deinit(self.allocator);
    if (!result.success) return command_mod.Response.fail("error", result.error_message orelse "set_theme failed");
    return okNull();
}

fn execRun(self: *App, request: command_mod.Run) command_mod.Response {
    mux_ops.newTab(self, request.cwd, request.domain, request.cmd, LUA_NOREF, false);
    return okNull();
}

fn execGetHtp(self: *App, ctx: command_mod.Context, request: command_mod.Args(.get_htp)) command_mod.Response {
    const channel = request.channel;
    const pane_id = request.id orelse ctx.pane_id;
    const program_status = @import("program_status_commands.zig");
    if (program_status.handles(channel)) return program_status.execute(self, pane_id, channel, request.params) catch |err| command_mod.Response.fail("internal", @errorName(err));
    const result = htp.dispatchHtpQuerySync(self, pane_id, channel, request.params) catch |err| {
        return command_mod.Response.fail("internal", @errorName(err));
    };
    defer result.deinit(self.allocator);
    if (!result.success) return command_mod.Response.fail("error", result.error_message orelse "htp query failed");
    if (result.value) |value| {
        const cloned = command_mod.cloneJsonValue(self.allocator, value) catch return command_mod.Response.fail("internal", "failed to clone htp payload");
        return .ok(cloned);
    }
    return .ok(null);
}

fn execEmit(self: *App, ctx: command_mod.Context, request: command_mod.Args(.emit)) command_mod.Response {
    const channel = request.channel;
    const pane_id = request.id orelse ctx.pane_id;
    const result = htp.dispatchHtpEventSync(self, pane_id, channel, request.payload) catch |err| {
        return command_mod.Response.fail("internal", @errorName(err));
    };
    defer result.deinit(self.allocator);
    if (!result.success) return command_mod.Response.fail("error", result.error_message orelse "htp emit failed");
    return okNull();
}

/// Wake every connection waiting for the frame thread before joining workers.
pub fn shutdownPendingCommands(self: *App) void {
    self.command_mutex.lockUncancelable(io.get());
    defer self.command_mutex.unlock(io.get());
    self.command_shutting_down = true;
    self.pending_screenshot = null;
    if (self.pending_command) |pending| {
        if (!pending.done) {
            pending.response = command_mod.Response.fail("shutting_down", "Hollow is shutting down");
            pending.done = true;
        }
    }
    self.command_done.broadcast(io.get());
}

test "shutdown releases commands waiting for the frame thread" {
    const app = try std.testing.allocator.create(App);
    defer std.testing.allocator.destroy(app);
    app.* = App.init(std.testing.allocator);
    defer app.deinit();
    const Waiter = struct {
        fn run(target: *App) void {
            var response = runCommandSync(target, .{ .data = .{ .get_revision = .{} } });
            defer response.deinit(target.allocator);
            std.debug.assert(!response.success);
            std.debug.assert(std.mem.eql(u8, response.status, "shutting_down"));
        }
    };
    const worker = try std.Thread.spawn(.{}, Waiter.run, .{app});
    defer worker.join();
    defer shutdownPendingCommands(app);
    {
        app.command_mutex.lockUncancelable(io.get());
        defer app.command_mutex.unlock(io.get());
        while (app.pending_command == null) {
            try io.waitTimeout(&app.command_ready, &app.command_mutex, std.time.ns_per_s);
        }
    }
    // The defer order cancels the pending request before joining the worker.
}

test "discovery and empty snapshots obey their structural result contracts" {
    const a = std.testing.allocator;
    const app = try a.create(App);
    defer a.destroy(app);
    app.* = App.init(a);
    defer app.deinit();
    inline for ([_]command_mod.Kind{
        .get_pane,         .get_pane_text,         .get_screen,      .get_ui_nodes, .get_revision,
        .get_current_pane, .get_tab,               .get_current_tab, .get_tabs,     .get_panes,
        .get_workspace,    .get_current_workspace, .get_workspaces,  .get_mux_tree, .get_domain,
        .api_list,         .capabilities,
    }) |kind| {
        var response = try executeCommand(app, .{ .data = @unionInit(command_mod.Command, @tagName(kind), .{}) });
        defer response.deinit(a);
        try std.testing.expect(response.success);
        var result = try std.json.parseFromValue(command_mod.contract.Result(kind), a, response.payload orelse .null, .{ .ignore_unknown_fields = true });
        defer result.deinit();
    }
    var unknown = try executeCommand(app, .{ .data = .{ .api_describe = .{ .name = "does_not_exist" } } });
    defer unknown.deinit(a);
    try std.testing.expect(!unknown.success);
    try std.testing.expectEqualStrings("method_not_found", unknown.status);
    var activities = try executeCommand(app, .{ .data = .{ .get_activities = .{} } });
    defer activities.deinit(a);
    try std.testing.expect(!activities.success);
    try std.testing.expectEqualStrings("unavailable", activities.status);
}
