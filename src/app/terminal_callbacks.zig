const std = @import("std");
const ghostty = @import("../term/ghostty.zig");
const Pane = @import("../pane.zig").Pane;
const app_mod = @import("../app.zig");
const App = app_mod.App;
const c = @import("sokol_c");

pub fn terminalCallbacks() ghostty.TerminalCallbacks {
    return .{
        .write_pty = writePtyCallback,
        .bell = bellCallback,
        .enquiry = enquiryCallback,
        .xtversion = xtversionCallback,
        .size = sizeCallback,
        .color_scheme = colorSchemeCallback,
        .device_attributes = deviceAttributesCallback,
        .title_changed = titleChangedCallback,
        .render_hold = renderHoldCallback,
        .pwd_changed = pwdChangedCallback,
        .clipboard_write = clipboardWriteCallback,
        .clipboard_read = clipboardReadCallback,
        .program_status = programStatusCallback,
        .semantic_prompt = semanticPromptCallback,
        .reset = resetCallback,
        .desktop_notification = desktopNotificationCallback,
        .progress_report = progressReportCallback,
    };
}

fn paneFromUserdata(userdata: ?*anyopaque) ?*Pane {
    const pane: *Pane = @ptrCast(@alignCast(userdata orelse return null));
    return if (pane.isTerminal()) pane else null;
}

fn writePtyCallback(_: ?*anyopaque, userdata: ?*anyopaque, bytes: ?[*]const u8, len: usize) callconv(.c) void {
    if (bytes == null or len == 0) return;
    const bytes_ptr = bytes.?;
    const pane = paneFromUserdata(userdata) orelse return;
    const term = pane.asTerminal() orelse return;
    if (term.paste_output) |output| {
        output.append(bytes_ptr[0..len]);
        return;
    }
    term.sendText(bytes_ptr[0..len]);
}

fn bellCallback(_: ?*anyopaque, userdata: ?*anyopaque) callconv(.c) void {
    if (paneFromUserdata(userdata)) |pane| {
        // Mirror the title_changed pattern: just flag a dirty bit; the frame
        // thread drains it inside tickPanes(). Avoids touching Lua state or
        // any rendering data from ghostty's parser thread.
        pane.bell_flash_color = null;
        pane.bell_dirty = true;
        pane.bell_sound_pending = true;
    }
}

fn enquiryCallback(_: ?*anyopaque, _: ?*anyopaque) callconv(.c) ghostty.String {
    return .{ .ptr = null, .len = 0 };
}

fn xtversionCallback(_: ?*anyopaque, _: ?*anyopaque) callconv(.c) ghostty.String {
    // Report "ghostty" so that apps like nvim detect Ghostty via XTVERSION
    // and enable the Kitty keyboard protocol. The real Ghostty terminal reports
    // "ghostty <version>"; we omit the version since hollow doesn't track it.
    const version = "ghostty";
    return .{ .ptr = version.ptr, .len = version.len };
}

fn sizeCallback(_: ?*anyopaque, userdata: ?*anyopaque, out: ?*ghostty.SizeReportSize) callconv(.c) bool {
    if (out == null) return false;
    const out_ptr = out.?;
    const pane = paneFromUserdata(userdata) orelse return false;
    const app: *App = @ptrCast(@alignCast(pane.host_context orelse return false));
    // Report the actual per-pane terminal dimensions rather than the global
    // config values, so each split pane reports its own correct size.
    out_ptr.rows = if (pane.rows > 0) pane.rows else app.config.rows;
    out_ptr.columns = if (pane.cols > 0) pane.cols else app.config.cols;
    out_ptr.cell_width = app.cell_width_px;
    out_ptr.cell_height = app.cell_height_px;
    return true;
}

fn colorSchemeCallback(_: ?*anyopaque, userdata: ?*anyopaque, out: ?*ghostty.ColorScheme) callconv(.c) bool {
    const out_ptr = out orelse return false;
    const pane = paneFromUserdata(userdata) orelse return false;
    const app: *App = @ptrCast(@alignCast(pane.host_context orelse return false));
    out_ptr.* = colorSchemeForBackground(app.config.terminal_theme.background);
    return true;
}

fn colorSchemeForBackground(background: ghostty.ColorRgb) ghostty.ColorScheme {
    const brightness: u32 = @as(u32, background.r) * 299 +
        @as(u32, background.g) * 587 +
        @as(u32, background.b) * 114;
    return if (brightness > 128_000) .light else .dark;
}

fn deviceAttributesCallback(_: ?*anyopaque, _: ?*anyopaque, out: ?*ghostty.DeviceAttributes) callconv(.c) bool {
    if (out == null) return false;
    const out_ptr = out.?;
    out_ptr.primary.conformance_level = 1;
    out_ptr.primary.features = [_]u16{ 1, 2, 22 } ++ @as([61]u16, @splat(0));
    out_ptr.primary.num_features = 3;
    out_ptr.secondary.device_type = 1;
    out_ptr.secondary.firmware_version = 1;
    out_ptr.secondary.rom_cartridge = 0;
    out_ptr.tertiary.unit_id = 0;
    return true;
}

fn titleChangedCallback(_: ?*anyopaque, userdata: ?*anyopaque) callconv(.c) void {
    if (paneFromUserdata(userdata)) |pane| {
        if (pane.title_is_manual) return;
        pane.title_dirty = true;
    }
}

fn renderHoldCallback(terminal: ?*anyopaque, userdata: ?*anyopaque, held: bool) callconv(.c) void {
    const pane = paneFromUserdata(userdata) orelse return;
    const term = pane.asTerminal() orelse return;
    if (!term.synchronized_output_enabled) return;
    if (held) {
        const runtime = term.terminal_runtime orelse return;
        if (term.render_state) |state| {
            // Runs at the exact stream boundary, before any held bytes.
            runtime.updateRenderState(state, terminal) catch return;
            term.render_state_fresh = true;
            pane.render_dirty = .full;
        }
        term.synchronized_output_started_ns = @import("../io.zig").nanoTimestamp();
    } else {
        term.synchronized_output_started_ns = 0;
        pane.render_dirty = .full;
        term.render_state_fresh = false;
    }
    term.synchronized_output_active = held;
}

fn programStatusCallback(_: ?*anyopaque, userdata: ?*anyopaque, report: *const ghostty.ProgramStatus) callconv(.c) void {
    const pane = paneFromUserdata(userdata) orelse return;
    pane.program_status.apply(pane.allocator, report) catch |err| {
        std.log.warn("program status rejected: {s}", .{@errorName(err)});
    };
}

fn desktopNotificationCallback(_: ?*anyopaque, userdata: ?*anyopaque, report: *const ghostty.DesktopNotification) callconv(.c) void {
    const pane = paneFromUserdata(userdata) orelse return;
    const term = pane.asTerminal() orelse return;
    if (report.size < @sizeOf(ghostty.DesktopNotification)) return;
    term.osc99_notifications.enqueueSimple(pane.allocator, report.title.slice(), report.body.slice(), .info) catch {};
}

fn progressReportCallback(_: ?*anyopaque, userdata: ?*anyopaque, report: *const ghostty.ProgressReport) callconv(.c) void {
    const pane = paneFromUserdata(userdata) orelse return;
    if (report.size < @sizeOf(ghostty.ProgressReport) or report.state < 0 or report.state > 4) return;
    const id = "hollow/osc9-progress";
    const title = if (report.state == 4) "Paused" else "Progress";
    const status: ghostty.ProgramStatus = .{
        .state = if (report.state == 0) 5 else if (report.state == 2) 4 else 1,
        .kind = 0,
        .progress = if (report.state == 3) -1 else report.progress,
        .id = .{ .ptr = id.ptr, .len = id.len },
        .app = .{ .ptr = null, .len = 0 },
        .title = .{ .ptr = title.ptr, .len = title.len },
        .message = .{ .ptr = null, .len = 0 },
    };
    pane.program_status.apply(pane.allocator, &status) catch {};
}

fn semanticPromptCallback(_: ?*anyopaque, userdata: ?*anyopaque, event: *const ghostty.SemanticPrompt) callconv(.c) void {
    const pane = paneFromUserdata(userdata) orelse return;
    const term = pane.asTerminal() orelse return;
    // Only a primary prompt ends a command, not RPROMPT/continuations.
    const primary_prompt = event.kind == 1 and event.prompt_kind == 0;
    if (primary_prompt) pane.program_status.endCommand(pane.allocator);
    if (event.kind == 3) term.shell_command_running = true; // output start
    if (event.kind == 4 or primary_prompt) term.shell_command_running = false; // command end
}

fn resetCallback(terminal: ?*anyopaque, userdata: ?*anyopaque) callconv(.c) void {
    const pane = paneFromUserdata(userdata) orelse return;
    pane.asTerminal().?.clipboard_read.revoke(pane.allocator);
    pane.asTerminal().?.shell_command_running = false;
    pane.title_dirty = !pane.title_is_manual;
    pwdChangedCallback(terminal, userdata);
}

fn pwdChangedCallback(terminal: ?*anyopaque, userdata: ?*anyopaque) callconv(.c) void {
    const pane = paneFromUserdata(userdata) orelse return;
    const term = pane.asTerminal() orelse return;
    const runtime = term.terminal_runtime orelse return;
    var pwd: ghostty.String = .{ .ptr = null, .len = 0 };
    if (runtime.terminal_get(terminal, @backingInt(ghostty.TerminalData.pwd), &pwd) != ghostty.success) return;
    var path = pwd.slice();
    if (std.mem.startsWith(u8, path, "cwd;")) path = path[4..];
    if (std.mem.startsWith(u8, path, "file://")) {
        path = path[7..];
        if (std.mem.indexOfScalar(u8, path, '/')) |idx| path = path[idx..];
    }
    const owned = pane.allocator.dupe(u8, path) catch return;
    if (term.pending_cwd) |old| pane.allocator.free(old);
    term.pending_cwd = owned;
    pane.cwd_dirty = true;
}

fn clipboardWriteCallback(_: ?*anyopaque, userdata: ?*anyopaque, request: *const ghostty.ClipboardWrite) callconv(.c) void {
    const pane = paneFromUserdata(userdata) orelse return;
    // Preserve text-only writes; read permissions are separate and one-shot.
    if (request.size < @sizeOf(ghostty.ClipboardWrite)) return;
    const reply: ghostty.ClipboardWriteReply = .{ .result = commitClipboardWrite(pane.allocator, request, struct {
        fn commit(text: [:0]const u8) void {
            c.sapp_set_clipboard_string(text);
        }
    }.commit) };
    request.reply(request, &reply);
}

fn clipboardReadCallback(_: ?*anyopaque, userdata: ?*anyopaque, request: *const ghostty.ClipboardRead) callconv(.c) void {
    const pane = paneFromUserdata(userdata) orelse return;
    const term = pane.asTerminal() orelse return;
    const app: ?*App = if (pane.host_context) |ptr| @ptrCast(@alignCast(ptr)) else null;
    const focused = if (app) |value| value.window_focused and value.activePane() == pane else false;
    const now = @import("../io.zig").nanoTimestamp();
    if (!term.clipboard_read.reply(pane.allocator, request, now, focused) and focused) {
        term.clipboard_read.requestPrompt(request, now);
    }
}

fn commitClipboardWrite(allocator: std.mem.Allocator, request: *const ghostty.ClipboardWrite, commit: *const fn ([:0]const u8) void) c_int {
    if (request.contents_len == 0) {
        commit("");
        return 0;
    }
    const contents = request.contents orelse return 2;
    // Sokol cannot atomically store multiple MIME representations.
    if (request.contents_len != 1 or !std.mem.eql(u8, contents[0].mime.slice(), "text/plain")) return 2;
    const text = contents[0].data.slice();
    const end = std.mem.indexOfScalar(u8, text, 0) orelse text.len;
    const owned = allocator.dupeSentinel(u8, text[0..end], 0) catch return 5;
    defer allocator.free(owned);
    commit(owned);
    return 0;
}

test "native callbacks ignore non-terminal pane userdata" {
    var runtime = try ghostty.Runtime.init(std.testing.allocator, null);
    defer runtime.deinit();
    var surface: @import("../ui/lua_surface.zig").LuaSurface = .{};
    var pane = Pane.initLua(std.testing.allocator, &surface);
    const userdata: ?*anyopaque = &pane;
    const terminal = try runtime.createTerminal(80, 24, 0);
    defer runtime.freeTerminal(terminal);
    runtime.setTerminalUserdata(terminal, userdata);
    runtime.registerCallbacks(terminal, terminalCallbacks());
    runtime.terminalWrite(terminal, "\x07\x1b]2;ignored\x07\x1b]7;file://host/ignored\x07\x1b]9;ignored\x07\x1b]7501;state=working\x07\x1b[?2026h");
    try std.testing.expect(!pane.bell_dirty and !pane.title_dirty and !pane.cwd_dirty);
    try std.testing.expectEqual(@as(usize, 0), pane.program_status.records.items.len);
    try std.testing.expect(surface.dirty);
}

test "native clipboard read replies deny by default and encode approved text once" {
    const allocator = std.testing.allocator;
    var runtime = try ghostty.Runtime.init(allocator, null);
    defer runtime.deinit();
    var pane = Pane.init(allocator);
    defer pane.deinit(&runtime);
    const term = pane.asTerminal().?;
    term.terminal_runtime = &runtime;
    term.terminal = try runtime.createTerminal(20, 3, 0);
    var output: ghostty.PasteOutput = .{ .allocator = allocator };
    defer output.deinit();
    term.paste_output = &output;
    runtime.setTerminalUserdata(term.terminal, &pane);
    runtime.registerCallbacks(term.terminal, terminalCallbacks());
    runtime.terminalWrite(term.terminal, "\x1b]52;c;?\x07");
    try std.testing.expectEqualStrings("\x1b]52;c;\x07", output.bytes.items);
    output.bytes.clearRetainingCapacity();
    runtime.terminalWrite(term.terminal, "\x1b]5522;type=read:id=r1;dGV4dC9wbGFpbg==\x1b\\");
    try std.testing.expect(std.mem.indexOf(u8, output.bytes.items, "status=EPERM") != null);
    // Supply a fake focused embedding, keeping the real protocol encoder and
    // the same policy state without calling the OS clipboard in tests.
    runtime.setClipboardReadCallback(term.terminal, struct {
        fn read(_: ?*anyopaque, data: ?*anyopaque, request: *const ghostty.ClipboardRead) callconv(.c) void {
            const node: *Pane = @ptrCast(@alignCast(data.?));
            _ = node.asTerminal().?.clipboard_read.reply(node.allocator, request, @import("../io.zig").nanoTimestamp(), true);
        }
    }.read);
    try term.clipboard_read.approve(allocator, "secret", @import("../io.zig").nanoTimestamp());
    output.bytes.clearRetainingCapacity();
    runtime.terminalWrite(term.terminal, "\x1b]52;c;?\x1b\\");
    try std.testing.expectEqualStrings("\x1b]52;c;c2VjcmV0\x1b\\", output.bytes.items);
    output.bytes.clearRetainingCapacity();
    runtime.terminalWrite(term.terminal, "\x1b]52;c;?\x1b\\");
    try std.testing.expectEqualStrings("\x1b]52;c;\x1b\\", output.bytes.items);
    try term.clipboard_read.approve(allocator, "secret", @import("../io.zig").nanoTimestamp());
    output.bytes.clearRetainingCapacity();
    runtime.terminalWrite(term.terminal, "\x1b]5522;type=read:id=r2;dGV4dC9wbGFpbg==\x1b\\");
    try std.testing.expect(std.mem.indexOf(u8, output.bytes.items, "status=OK") != null);
    try std.testing.expect(std.mem.indexOf(u8, output.bytes.items, ";c2VjcmV0") != null);
    try std.testing.expect(std.mem.indexOf(u8, output.bytes.items, "status=DONE") != null);
    try std.testing.expect(term.clipboard_read.text == null);
}

test "native clipboard prompt is deferred and stale consent cannot authorize a later request" {
    const allocator = std.testing.allocator;
    const app = try allocator.create(App);
    defer allocator.destroy(app);
    app.* = App.init(allocator);
    defer app.deinit();
    app.ghostty = try ghostty.Runtime.init(allocator, null);
    const runtime = &app.ghostty.?;
    app.mux = @import("../mux.zig").Mux.init(allocator);
    const mux = &app.mux.?;
    const Workspace = @import("../mux/workspace.zig").Workspace;
    const workspace = try allocator.create(Workspace);
    workspace.* = Workspace.init(allocator, 1);
    try mux.workspaces.append(allocator, workspace);
    mux.active_workspace = workspace;
    const tab = try workspace.newTab(2, false);
    const pane = try allocator.create(Pane);
    pane.* = Pane.init(allocator);
    pane.id = 3;
    pane.host_context = app;
    const term = pane.asTerminal().?;
    term.terminal_runtime = runtime;
    term.terminal = try runtime.createTerminal(20, 3, 0);
    try tab.appendPane(pane);
    var output: ghostty.PasteOutput = .{ .allocator = allocator };
    defer output.deinit();
    term.paste_output = &output;
    defer term.paste_output = null;
    runtime.setTerminalUserdata(term.terminal, pane);
    runtime.registerCallbacks(term.terminal, terminalCallbacks());
    runtime.terminalWrite(term.terminal, "\x1b]52;c;?\x07");
    try std.testing.expectEqualStrings("\x1b]52;c;\x07", output.bytes.items);
    try std.testing.expect(term.clipboard_read.text == null);
    const first = term.clipboard_read.takePrompt().?;
    try std.testing.expect(term.clipboard_read.takePrompt() == null);
    // Revocation invalidates a dispatched UI prompt as well as a queued one.
    term.clipboard_read.revoke(allocator);
    const authorize = @import("lua_callbacks.zig").luaClipboardReadAuthorizeCallback;
    // A stale Allow must fail before any OS clipboard access (no Sokol app exists).
    try std.testing.expect(!authorize(app, pane.id, true, first));
    term.clipboard_read.last_notice_ns = null;
    runtime.terminalWrite(term.terminal, "\x1b]52;c;?\x07");
    const second = term.clipboard_read.takePrompt().?;
    try std.testing.expect(first != second);
    try std.testing.expect(!authorize(app, pane.id, false, first));
    try std.testing.expect(term.clipboard_read.matchesPrompt(second));
    try std.testing.expect(authorize(app, pane.id, false, second));
    try std.testing.expect(!term.clipboard_read.prompt_outstanding and term.clipboard_read.text == null);
}

test "color scheme follows configured terminal background" {
    try std.testing.expectEqual(
        ghostty.ColorScheme.dark,
        colorSchemeForBackground(.{ .r = 25, .g = 26, .b = 28 }),
    );
    try std.testing.expectEqual(
        ghostty.ColorScheme.light,
        colorSchemeForBackground(.{ .r = 240, .g = 240, .b = 240 }),
    );
}

test "native notifications and progress retain ordering and ignore cancellation" {
    var runtime = try ghostty.Runtime.init(std.testing.allocator, null);
    defer runtime.deinit();
    var pane = Pane.init(std.testing.allocator);
    pane.content.terminal.terminal_runtime = &runtime;
    pane.content.terminal.terminal = try runtime.createTerminal(80, 24, 0);
    defer pane.deinit(&runtime);
    runtime.setTerminalUserdata(pane.content.terminal.terminal, &pane);
    runtime.registerCallbacks(pane.content.terminal.terminal, terminalCallbacks());
    runtime.terminalWrite(pane.content.terminal.terminal, "\x1b]9;Build comp");
    try std.testing.expect(!pane.content.terminal.osc99_notifications.hasNotifications());
    runtime.terminalWrite(pane.content.terminal.terminal, "lete\x07\x1b]777;notify;Build;Tests passed\x1b\\");
    var first = pane.content.terminal.osc99_notifications.popNotification().?;
    defer first.deinit(std.testing.allocator);
    try std.testing.expectEqualStrings("Build complete", first.message);
    var second = pane.content.terminal.osc99_notifications.popNotification().?;
    defer second.deinit(std.testing.allocator);
    try std.testing.expectEqualStrings("Build", second.title);
    try std.testing.expectEqualStrings("Tests passed", second.message);
    runtime.terminalWrite(pane.content.terminal.terminal, "\x1b]9;cancelled\x18\x1b]9;1;420\x07");
    try std.testing.expect(!pane.content.terminal.osc99_notifications.hasNotifications());
    runtime.terminalWrite(pane.content.terminal.terminal, "\x1b]9;4;1;42\x07");
    try std.testing.expectEqual(@as(usize, 1), pane.program_status.records.items.len);
    try std.testing.expectEqual(@as(i8, 42), pane.program_status.records.items[0].progress);
    runtime.terminalWrite(pane.content.terminal.terminal, "\x1b]9;4;3\x07");
    try std.testing.expectEqual(@as(i8, -1), pane.program_status.records.items[0].progress);
    runtime.terminalWrite(pane.content.terminal.terminal, "\x1b]9;4;0\x07");
    try std.testing.expectEqual(@as(usize, 0), pane.program_status.records.items.len);
}

test "render hold captures each exact boundary including end and restart in one write" {
    var runtime = try ghostty.Runtime.init(std.testing.allocator, null);
    defer runtime.deinit();
    var pane = Pane.init(std.testing.allocator);
    pane.content.terminal.terminal_runtime = &runtime;
    pane.content.terminal.terminal = try runtime.createTerminal(80, 24, 0);
    defer pane.deinit(&runtime);
    pane.content.terminal.render_state = try runtime.createRenderState();
    runtime.setTerminalUserdata(pane.content.terminal.terminal, &pane);
    runtime.registerCallbacks(pane.content.terminal.terminal, terminalCallbacks());

    runtime.terminalWrite(pane.content.terminal.terminal, "A\x1b[?2026hBBBB");
    try std.testing.expect(pane.content.terminal.synchronized_output_active);
    try std.testing.expectEqual(@as(u16, 1), runtime.cursorPos(pane.content.terminal.render_state).?.x);
    const started = pane.content.terminal.synchronized_output_started_ns;
    runtime.terminalWrite(pane.content.terminal.terminal, "C\x1b[?2026h");
    try std.testing.expectEqual(started, pane.content.terminal.synchronized_output_started_ns);
    runtime.terminalWrite(pane.content.terminal.terminal, "\x1b[?2026lD\x1b[?2026hEEEE");
    try std.testing.expectEqual(@as(u16, 7), runtime.cursorPos(pane.content.terminal.render_state).?.x);
    runtime.resizeTerminal(pane.content.terminal.terminal, 81, 24, 8, 16);
    try std.testing.expect(!pane.content.terminal.synchronized_output_active);
    runtime.terminalWrite(pane.content.terminal.terminal, "\x1b[?2026h");
    const deadline = pane.content.terminal.synchronized_output_started_ns + std.time.ns_per_s;
    try std.testing.expect(!pane.content.terminal.expireRenderHold(&runtime, deadline - 1, std.time.ns_per_s));
    runtime.terminalWrite(pane.content.terminal.terminal, "still busy\x1b[?2026h");
    try std.testing.expect(pane.content.terminal.expireRenderHold(&runtime, deadline, std.time.ns_per_s));
    try std.testing.expect(!runtime.terminalMode(pane.content.terminal.terminal, .synchronized_output));
}

test "semantic prompt and full reset clear the appropriate program status" {
    var runtime = try ghostty.Runtime.init(std.testing.allocator, null);
    defer runtime.deinit();
    var pane = Pane.init(std.testing.allocator);
    pane.content.terminal.terminal_runtime = &runtime;
    pane.content.terminal.terminal = try runtime.createTerminal(80, 24, 0);
    defer pane.deinit(&runtime);
    runtime.setTerminalUserdata(pane.content.terminal.terminal, &pane);
    runtime.registerCallbacks(pane.content.terminal.terminal, terminalCallbacks());

    runtime.terminalWrite(pane.content.terminal.terminal, "\x1b]7501;state=working:app=build\x1b\\");
    runtime.terminalWrite(pane.content.terminal.terminal, "\x1b]7501;state=done:id=tests\x1b\\");
    runtime.terminalWrite(pane.content.terminal.terminal, "\x1b]7501;state=blocked:kind=permission:id=approval\x07");
    runtime.terminalWrite(pane.content.terminal.terminal, "\x1b]7501;state=error:id=failed\x07");
    try std.testing.expectEqual(@as(usize, 4), pane.program_status.records.items.len);
    try std.testing.expectEqualStrings("build", pane.program_status.records.items[0].app);
    runtime.terminalWrite(pane.content.terminal.terminal, "\x1b]133;A\x07");
    try std.testing.expectEqual(@as(usize, 2), pane.program_status.records.items.len);
    try std.testing.expectEqualStrings("done", pane.program_status.records.items[0].stateName());
    try std.testing.expectEqualStrings("error", pane.program_status.records.items[1].stateName());
    runtime.terminalWrite(pane.content.terminal.terminal, "\x1b[?1049h\x1b[?1049l\x1b[!p");
    try std.testing.expectEqual(@as(usize, 2), pane.program_status.records.items.len);
    runtime.terminalWrite(pane.content.terminal.terminal, "\x1bc");
    try std.testing.expectEqual(@as(usize, 0), pane.program_status.records.items.len);
    try std.testing.expect(pane.title_dirty);
    try std.testing.expect(pane.cwd_dirty);
}

test "shell output markers track the busy cursor until completion or a new prompt" {
    var runtime = try ghostty.Runtime.init(std.testing.allocator, null);
    defer runtime.deinit();
    var pane = Pane.init(std.testing.allocator);
    const term = pane.asTerminal().?;
    term.terminal_runtime = &runtime;
    term.terminal = try runtime.createTerminal(80, 24, 0);
    defer pane.deinit(&runtime);
    runtime.setTerminalUserdata(term.terminal, &pane);
    runtime.registerCallbacks(term.terminal, terminalCallbacks());

    runtime.terminalWrite(term.terminal, "\x1b]133;C\x07");
    try std.testing.expect(term.shell_command_running);
    runtime.terminalWrite(term.terminal, "\x1b]133;D;0\x07");
    try std.testing.expect(!term.shell_command_running);
    runtime.terminalWrite(term.terminal, "\x1b]133;C\x07");
    try std.testing.expect(term.shell_command_running);
    runtime.terminalWrite(term.terminal, "\x1b]133;A\x07");
    try std.testing.expect(!term.shell_command_running);
}

test "cwd callbacks handle split, cancelled and legacy OSC 7 without changing old cwd early" {
    var runtime = try ghostty.Runtime.init(std.testing.allocator, null);
    defer runtime.deinit();
    var pane = Pane.init(std.testing.allocator);
    pane.content.terminal.terminal_runtime = &runtime;
    pane.content.terminal.terminal = try runtime.createTerminal(80, 24, 0);
    defer pane.deinit(&runtime);
    runtime.setTerminalUserdata(pane.content.terminal.terminal, &pane);
    runtime.registerCallbacks(pane.content.terminal.terminal, terminalCallbacks());
    pane.setCwd("/old");
    runtime.terminalWrite(pane.content.terminal.terminal, "\x1b]7;file://host/");
    try std.testing.expect(!pane.cwd_dirty);
    runtime.terminalWrite(pane.content.terminal.terminal, "new\x1b\\");
    try std.testing.expectEqualStrings("/old", pane.cwd);
    try std.testing.expect(pane.refreshCwd());
    try std.testing.expectEqualStrings("/new", pane.cwd);
    runtime.terminalWrite(pane.content.terminal.terminal, "\x1b]7;file:///cancelled\x18");
    try std.testing.expect(!pane.cwd_dirty);
    runtime.terminalWrite(pane.content.terminal.terminal, "\x1b]7;cwd;/legacy\x07");
    try std.testing.expect(pane.refreshCwd());
    try std.testing.expectEqualStrings("/legacy", pane.cwd);
}

test "cwd callbacks confirm an unchanged launch cwd for workspace bootstrap" {
    var runtime = try ghostty.Runtime.init(std.testing.allocator, null);
    defer runtime.deinit();
    var pane = Pane.init(std.testing.allocator);
    pane.content.terminal.terminal_runtime = &runtime;
    pane.content.terminal.terminal = try runtime.createTerminal(80, 24, 0);
    defer pane.deinit(&runtime);
    runtime.setTerminalUserdata(pane.content.terminal.terminal, &pane);
    runtime.registerCallbacks(pane.content.terminal.terminal, terminalCallbacks());
    pane.setCwd("/project");

    runtime.terminalWrite(pane.content.terminal.terminal, "\x1b]7;file://host/project\x1b\\");
    try std.testing.expect(pane.cwd_dirty);
    try std.testing.expect(pane.refreshCwd());
    try std.testing.expectEqualStrings("/project", pane.cwd);
    try std.testing.expect(!pane.cwd_dirty);
    try std.testing.expect(pane.content.terminal.pending_cwd == null);
    try std.testing.expect(!pane.refreshCwd());
}

test "clipboard writes decode once across chunks, ignore cancellation and never serve reads" {
    const Sink = struct {
        var bytes: [128]u8 = undefined;
        var len: usize = 0;
        var count: usize = 0;
        fn commit(text: [:0]const u8) void {
            @memcpy(bytes[0..text.len], text);
            len = text.len;
            count += 1;
        }
        fn onWrite(_: ?*anyopaque, _: ?*anyopaque, request: *const ghostty.ClipboardWrite) callconv(.c) void {
            const reply: ghostty.ClipboardWriteReply = .{ .result = commitClipboardWrite(std.testing.allocator, request, commit) };
            request.reply(request, &reply);
        }
    };
    Sink.count = 0;
    var runtime = try ghostty.Runtime.init(std.testing.allocator, null);
    defer runtime.deinit();
    const terminal = try runtime.createTerminal(80, 24, 0);
    defer runtime.freeTerminal(terminal);
    var callbacks = terminalCallbacks();
    callbacks.clipboard_write = Sink.onWrite;
    runtime.registerCallbacks(terminal, callbacks);
    runtime.terminalWrite(terminal, "\x1b]52;c;aGVs");
    try std.testing.expectEqual(@as(usize, 0), Sink.count);
    runtime.terminalWrite(terminal, "bG8=\x07");
    try std.testing.expectEqualStrings("hello", Sink.bytes[0..Sink.len]);
    try std.testing.expectEqual(@as(usize, 1), Sink.count);
    runtime.terminalWrite(terminal, "\x1b]52;c;YmFk\x18\x1b]52;c;?\x07");
    try std.testing.expectEqual(@as(usize, 1), Sink.count);
}
