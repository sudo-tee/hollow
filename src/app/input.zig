const std = @import("std");
const io = @import("../io.zig");
const builtin = @import("builtin");
const ghostty = @import("../term/ghostty.zig");
const c = @import("sokol_c");
const text_helpers = @import("text_helpers.zig");
const selection_mod = @import("selection.zig");
const selection = @import("../selection.zig");
const copy_mode = @import("copy_mode.zig");
const quick_select = @import("quick_select.zig");
const hyperlinks = @import("hyperlinks.zig");
const scroll_mod = @import("scroll.zig");
const mux_ops = @import("session_controller.zig");
const cmd_ipc = @import("command_dispatcher.zig");
const app_mod = @import("../app.zig");
const App = app_mod.App;
const Pane = @import("../pane.zig").Pane;
const mux_mod = @import("../mux.zig");
const SplitDirection = @import("../mux.zig").SplitDirection;
const FocusDirection = @import("../mux.zig").FocusDirection;
const SplitNode = @import("../mux.zig").SplitNode;
const HoveredHyperlink = hyperlinks.HoveredHyperlink;
const CopyModeMoveKind = app_mod.CopyModeMoveKind;
const PromptJumpDir = app_mod.PromptJumpDir;
const SplitCommandMode = app_mod.SplitCommandMode;
const command_mod = @import("../command.zig");
const debug_timing = @import("../render/debug_timing.zig");
const MAX_LAYOUT_LEAVES = @import("../mux.zig").MAX_LAYOUT_LEAVES;
const LayoutLeaf = @import("../mux.zig").LayoutLeaf;
const PaneBounds = @import("../mux.zig").PaneBounds;

const CLIPBOARD_EVENT_MAX = 8192;
pub const MAX_DROPPED_FILES = 8;

/// An event captured on the sokol event thread, to be dispatched
/// on the frame thread inside tick() to avoid data races into the ghostty DLL.
/// Covers both mouse/focus events and key/char events so ALL DLL calls are
/// serialised through tick() on the frame thread.
pub const WindowsKey = struct {
    event: ghostty.Win32KeyEvent,
    mods: u32,
    layout_text: bool = false,
};

pub const PendingInputEvent = union(enum) {
    none,
    /// A button press or release.
    button: struct {
        action: ghostty.MouseAction,
        button: ghostty.MouseButton,
        x: f32,
        y: f32,
        mods: u32,
        pane_id: ?usize = null,
    },
    /// A mouse-motion event (button may be null for hover).
    motion: struct {
        held_button: ?ghostty.MouseButton,
        x: f32,
        y: f32,
        mods: u32,
        pane_id: ?usize = null,
    },
    /// A scroll delta (raw float, accumulated in scrollFloat on frame thread).
    scroll: struct {
        x: f32,
        y: f32,
        raw_delta: f32,
        mods: u32,
    },
    /// Switch to a specific tab index (calls runtime.registerCallbacks on frame thread).
    switch_tab: usize,
    switch_tab_by_id: usize,
    /// Close a specific tab index without focusing it first.
    close_tab_at: usize,
    close_tab_by_id: usize,
    /// A tab-close button click; unlike raw operations, consults Lua action overrides.
    user_close_tab_at: usize,
    /// Native session notice activation, matched again on the frame thread.
    session_notice_activate: u64,
    session_takeover: struct { workspace_id: usize, action: @import("../session/takeover.zig").Action },
    new_tab: struct {
        cwd: ?[]const u8,
        domain_name: ?[]const u8,
        command: ?[]const u8,
        callback_ref: c_int,
        insert_at_end: bool = false,
        lua_generation: ?u64 = null,
    },
    lua_job_request: struct { request: @import("../command.zig").Request, callback_ref: c_int },
    close_tab,
    close_pane,
    close_pane_by_id: usize,
    create_lua_pane: @import("lua_panes.zig").Create,
    lua_pane_pointer: @import("lua_panes.zig").Pointer,
    invalidate_lua_pane: usize,
    title_lua_pane: struct { id: usize, text: []const u8 },
    focus_pane_by_id: usize,
    command_request: command_mod.Request,
    reload_config,
    next_tab,
    prev_tab,
    new_workspace: struct {
        cwd: ?[]const u8,
        domain_name: ?[]const u8,
        command: ?[]const u8,
        name: ?[]const u8,
        callback_ref: c_int,
        queued_at_ms: i64,
        lua_generation: ?u64 = null,
    },
    attach_session: struct {
        session_id: []u8,
        trace_intent: @import("../agent/session_protocol.zig").AttachIntent = .open,
        domain_name: ?[]u8,
        name: ?[]u8,
        approvals: ?[]u8 = null,
        callback_ref: c_int,
        lua_generation: ?u64 = null,
    },
    resume_candidates: struct {
        session_id: []u8,
        domain: ?[]u8 = null,
        callback_ref: c_int,
        lua_generation: ?u64,
    },
    close_workspace: ?usize,
    next_workspace,
    prev_workspace,
    switch_workspace: usize,
    move_tab_to_workspace: struct {
        tab_id: usize,
        workspace_index: usize,
    },
    move_pane_to_workspace: struct {
        pane_id: usize,
        workspace_index: usize,
    },
    move_pane_to_tab: struct {
        pane_id: usize,
        tab_id: usize,
        direction: SplitDirection,
        ratio: f32,
    },
    set_workspace_name: struct { name: []const u8, workspace_id: ?usize = null },
    set_workspace_default_cwd: []const u8,
    split_pane: struct {
        direction: SplitDirection,
        edge: ?@import("../mux/types.zig").PaneEdge = null,
        dock: ?@import("../mux.zig").DockScope = null,
        ratio: f32,
        domain_name: ?[]const u8,
        cwd: ?[]const u8,
        command: ?[]const u8,
        command_mode: SplitCommandMode,
        close_on_exit: bool,
        floating: bool,
        fullscreen: bool,
        x: ?f32,
        y: ?f32,
        width: ?f32,
        height: ?f32,
        callback_ref: c_int,
        lua_generation: ?u64 = null,
    },
    toggle_pane_maximized: struct {
        pane_id: usize,
        show_background: bool,
    },
    restore_pane_layout: usize,
    set_pane_visible: struct { pane_id: usize, visible: bool },
    set_pane_minimized: struct { pane_id: usize, minimized: bool },
    toggle_pane_minimized,
    close_minimized_frame: usize,
    dock_pane: struct { pane_id: usize, edge: @import("../mux/types.zig").PaneEdge, scope: @import("../mux.zig").DockScope, ratio: f32 },
    undock_pane: usize,
    set_pane_floating: struct {
        pane_id: usize,
        floating: ?bool, // null toggles against the state when the queue drains
    },
    set_floating_pane_bounds: struct {
        pane_id: usize,
        x: f32,
        y: f32,
        width: f32,
        height: f32,
    },
    move_pane: struct {
        pane_id: usize,
        direction: FocusDirection,
        amount: f32,
    },
    focus_pane: FocusDirection,
    resize_pane: struct {
        direction: SplitDirection,
        delta: f32,
    },
    /// Update top-bar hover state computed on the event thread.
    hover: struct {
        tab_index: ?usize,
        close_tab_index: ?usize,
    },
    /// Apply a divider drag ratio on the frame thread.
    divider_ratio: struct {
        node: *SplitNode,
        ratio: f32,
        commit: bool = false,
    },
    /// Focus gained (true) or lost (false) — calls runtime.encodeFocus on frame thread.
    focus: bool,
    /// A key event (calls app.sendKey on frame thread).
    key: struct {
        key: ghostty.Key,
        mods: u32,
        action: ghostty.KeyAction,
        /// True when right Alt and Ctrl produced layout text (AltGr).
        altgr: bool,
        windows: ?WindowsKey = null,
    },
    /// A printable character from a CHAR event (calls app.sendText on frame thread).
    /// Stored as a small UTF-8 byte array; len==0 means empty/invalid.
    char: struct {
        bytes: [5]u8,
        len: u8,
    },
    /// Files dropped onto the window, stored as NUL-delimited UTF-8 paths.
    file_drop: struct {
        paths: []u8,
        x: f32,
        y: f32,
    },
    selection_begin: struct {
        pane: *Pane,
        point: selection.CellPoint,
        extend: bool,
    },
    /// Double-click: expand selection to the word containing `point`.
    selection_begin_word: struct {
        pane: *Pane,
        point: selection.CellPoint,
    },
    /// Triple-click: select the entire row containing `point`.
    selection_begin_line: struct {
        pane: *Pane,
        point: selection.CellPoint,
    },
    selection_update: struct {
        pane: *Pane,
        point: selection.CellPoint,
    },
    selection_end,
    clear_selection,
    copy_selection,
    menu_action: @import("context_menu.zig").Request,
    clipboard_write: [:0]u8,
    paste_clipboard,
    paste: struct {
        bytes: [CLIPBOARD_EVENT_MAX]u8,
        len: u16,
    },
    scroll_pane_delta: struct {
        pane: *Pane,
        delta: isize,
    },
    scroll_pane_target: struct {
        pane: *Pane,
        top_row: u64,
    },
    scroll_active_delta: isize,
    scroll_active_page: isize,
    scroll_active_top,
    scroll_active_bottom,
    prompt_jump: PromptJumpDir,
    copy_mode_enter,
    copy_mode_exit,
    copy_mode_move: struct {
        kind: CopyModeMoveKind,
        extend: bool,
    },
    copy_mode_begin_selection: bool,
    copy_mode_clear_selection,
    copy_mode_copy,
    copy_mode_open_search,
    copy_mode_search_set_query: []u8,
    terminal_find: struct {
        pane_id: usize,
        session: usize,
        epoch: usize,
        operation: @import("terminal_find.zig").Operation,
        query: []u8,
    },
    copy_mode_search_next,
    copy_mode_search_prev,
    quick_select_start: quick_select.Action,
    quick_select_input: quick_select.Input,
    open_hyperlink: struct {
        pane: *Pane,
        point: selection.CellPoint,
        mods: u32,
    },
};

pub fn deinitPendingInputEvent(allocator: std.mem.Allocator, event: *PendingInputEvent) void {
    switch (event.*) {
        .create_lua_pane => |payload| allocator.free(payload.descriptor_json),
        .lua_pane_pointer => |payload| if (payload.id) |id| allocator.free(id),
        .title_lua_pane => |payload| allocator.free(payload.text),
        .new_tab => |payload| {
            if (payload.cwd) |value| allocator.free(value);
            if (payload.domain_name) |value| allocator.free(value);
            if (payload.command) |value| allocator.free(value);
        },
        .command_request => |*request| request.deinit(allocator),
        .clipboard_write => |text| allocator.free(text),
        .lua_job_request => |*payload| payload.request.deinit(allocator),
        .new_workspace => |payload| {
            if (payload.cwd) |value| allocator.free(value);
            if (payload.domain_name) |value| allocator.free(value);
            if (payload.command) |value| allocator.free(value);
            if (payload.name) |value| allocator.free(value);
        },
        .attach_session => |payload| {
            allocator.free(payload.session_id);
            if (payload.domain_name) |value| allocator.free(value);
            if (payload.name) |value| allocator.free(value);
            if (payload.approvals) |value| allocator.free(value);
        },
        .resume_candidates => |payload| {
            allocator.free(payload.session_id);
            if (payload.domain) |value| allocator.free(value);
        },
        .set_workspace_name => |value| allocator.free(value.name),
        .set_workspace_default_cwd => |value| allocator.free(value),
        .split_pane => |payload| {
            if (payload.domain_name) |value| allocator.free(value);
            if (payload.cwd) |value| allocator.free(value);
            if (payload.command) |value| allocator.free(value);
        },
        .file_drop => |drop| allocator.free(drop.paths),
        .copy_mode_search_set_query => |value| allocator.free(value),
        .terminal_find => |value| allocator.free(value.query),
        else => {},
    }
    event.* = .none;
}

fn sessionGenerationMatches(self: *const App, generation: ?u64) bool {
    const expected = generation orelse return true;
    return if (self.lua) |lua| lua.generation == expected else false;
}

test "session borrowers tab and split generation fences preserve replacement runtime refs" {
    const a = std.testing.allocator;
    const app = try a.create(App);
    defer a.destroy(app);
    app.* = App.init(a);
    defer app.deinit();
    try std.testing.expect(sessionGenerationMatches(app, null));
    try std.testing.expect(!sessionGenerationMatches(app, 1));
    app.lua = try @import("../lua_bridge.zig").Runtime.initForTests(a, &app.config);
    const lua = &app.lua.?;
    const api = lua.context.api;
    const registry_index = -10000;
    api.push_string(lua.state, "replacement-runtime-ref");
    const callback_ref = api.ref(lua.state, registry_index);
    defer lua.discardOperationCallback(callback_ref);
    try std.testing.expect(sessionGenerationMatches(app, lua.generation));
    try std.testing.expect(sessionGenerationMatches(app, null));

    const callbacks = @import("lua_callbacks.zig");
    for ([_]bool{ false, true }) |dispatch| {
        try std.testing.expect(callbacks.luaNewTabCallback(app, null, null, null, callback_ref, false));
        var tab_event = app.action_queue.pop().?;
        tab_event.new_tab.lua_generation = lua.generation - 1;
        try std.testing.expect(callbacks.luaSplitPaneCallback(app, "horizontal", 0.5, null, null, null, "spawn", false, false, false, 0, 0, 0, 0, false, callback_ref, null, null));
        var split_event = app.action_queue.pop().?;
        split_event.split_pane.lua_generation = lua.generation - 1;
        try std.testing.expect(app.action_queue.push(tab_event));
        try std.testing.expect(app.action_queue.push(split_event));
        const next_id = app.session_open_next_id;
        if (dispatch) processInputQueue(app) else deinitInputQueue(app);
        try std.testing.expect(app.action_queue.isEmpty());
        try std.testing.expectEqual(next_id + @as(u64, if (dispatch) 2 else 0), app.session_open_next_id);
        api.rawgeti(lua.state, registry_index, callback_ref);
        var len: usize = 0;
        const value = api.to_lstring(lua.state, -1, &len) orelse return error.TestExpectedEqual;
        try std.testing.expectEqualStrings("replacement-runtime-ref", value[0..len]);
        api.set_top(lua.state, -2);
    }
}

pub fn deinitInputQueue(self: *App) void {
    while (self.action_queue.pop()) |queued| {
        var event = queued;
        if (self.lua) |*lua| switch (event) {
            .new_tab => |payload| if (sessionGenerationMatches(self, payload.lua_generation)) lua.discardOperationCallback(payload.callback_ref),
            .new_workspace => |payload| if (sessionGenerationMatches(self, payload.lua_generation)) lua.discardOperationCallback(payload.callback_ref),
            .attach_session => |payload| if (sessionGenerationMatches(self, payload.lua_generation)) lua.discardOperationCallback(payload.callback_ref),
            .resume_candidates => |payload| if (sessionGenerationMatches(self, payload.lua_generation)) lua.discardOperationCallback(payload.callback_ref),
            .split_pane => |payload| if (sessionGenerationMatches(self, payload.lua_generation)) lua.discardOperationCallback(payload.callback_ref),
            .lua_job_request => |payload| lua.discardOperationCallback(payload.callback_ref),
            .create_lua_pane => |payload| @import("lua_panes.zig").release(self, payload.ref, payload.generation),
            else => {},
        };
        deinitPendingInputEvent(self.allocator, &event);
    }
}

/// Drain all pending events and dispatch them.  Called from tick()
/// on the frame thread, where it is safe to call into the ghostty DLL.
pub fn processInputQueue(self: *App) void {
    var processed_event = false;
    while (self.action_queue.pop()) |queued| {
        processed_event = true;
        var ev = queued;
        defer deinitPendingInputEvent(self.allocator, &ev);
        if (self.config.debug_overlay) switch (ev) {
            .key, .char, .button, .motion, .scroll => debug_timing.noteInput(io.nanoTimestamp()),
            else => {},
        };

        switch (ev) {
            .session_notice_activate => |id| @import("session_open.zig").activateNotice(self, id),
            .session_takeover => |payload| @import("session_open.zig").takeoverAction(self, payload.workspace_id, payload.action),
            .lua_pane_pointer => |payload| @import("lua_panes.zig").pointer(self, payload),
            .create_lua_pane => |payload| @import("lua_panes.zig").process(self, payload),
            .invalidate_lua_pane => |id| {
                if (self.findPaneById(id)) |pane| if (pane.asLua() != null) {
                    pane.invalidate();
                };
            },
            .title_lua_pane => |payload| {
                // Unchanged titles must not re-emit: a handler that sets the
                // title again would requeue forever within this drain.
                if (self.findPaneById(payload.id)) |pane| if (pane.asLua() != null and !std.mem.eql(u8, pane.title, payload.text)) {
                    const old_title = self.allocator.dupe(u8, pane.title) catch null;
                    defer if (old_title) |value| self.allocator.free(value);
                    pane.setManualTitle(payload.text);
                    self.topbar_cache_dirty = true;
                    self.emitLuaBuiltInEvent("term:title_changed", .{ .pane_title_changed = .{
                        .pane_id = pane.id,
                        .old_title = if (old_title) |value| value else "",
                        .new_title = pane.title,
                    } });
                    self.requestRedraw();
                };
            },
            .none => {},
            .lua_job_request => |payload| {
                const jobs = @import("background_jobs.zig");
                const command = @import("../command.zig");
                const query: ?struct { op: @import("session_query.zig").Op, session: ?[]const u8, domain: ?[]const u8 } = switch (payload.request.data) {
                    .session_list => |args| .{ .op = .list, .session = null, .domain = args.domain },
                    .session_kill => |args| .{ .op = .kill, .session = args.session, .domain = args.domain },
                    else => null,
                };
                if (query) |q| {
                    // Admission transfers the callback; the result arrives on a later frame.
                    _ = @import("session_query.zig").begin(self, q.op, q.session, q.domain, payload.callback_ref) catch |err| {
                        if (self.lua) |*lua| lua.invokeJobCallback(payload.callback_ref, command.Response.fail(switch (err) {
                            error.InvalidSessionId => "invalid_args",
                            error.ResourceExhausted => "resource_exhausted",
                            error.UnknownDomain, error.PersistenceNotEnabled => "invalid_domain",
                            else => "session_unavailable",
                        }, @errorName(err)));
                    };
                    continue;
                }
                var response = switch (payload.request.data) {
                    .job_spawn => |args| jobs.spawn(self, args) catch |err| command.Response.fail("job_error", @errorName(err)),
                    .job_get => |args| jobs.get(self, args) catch |err| command.Response.fail("job_error", @errorName(err)),
                    .job_output => |args| jobs.output(self, args) catch |err| command.Response.fail("job_error", @errorName(err)),
                    .job_cleanup => |args| jobs.cleanup(self, args),
                    else => command.Response.fail("invalid_args", "unsupported job operation"),
                };
                defer response.deinit(self.allocator);
                if (self.lua) |*lua| lua.invokeJobCallback(payload.callback_ref, response);
            },
            .button => |b| {
                recordPointerState(self, b.x, b.y, b.mods);
                _ = sendMouseTarget(self, b.pane_id, b.action, b.button, b.x, b.y, b.mods) catch false;
            },
            .motion => |m| {
                recordPointerState(self, m.x, m.y, m.mods);
                _ = sendMouseTarget(self, m.pane_id, .motion, m.held_button, m.x, m.y, m.mods) catch false;
            },
            .scroll => |s| {
                recordPointerState(self, s.x, s.y, s.mods);
                scrollFloat(self, s.x, s.y, s.raw_delta, s.mods);
            },
            .switch_tab => |idx| {
                mux_ops.switchTab(self, idx);
            },
            .switch_tab_by_id => |id| {
                const idx = mux_ops.tabIndexById(self, id) orelse continue;
                mux_ops.switchTab(self, idx);
            },
            .close_tab_at => |idx| {
                mux_ops.closeTabAt(self, idx);
            },
            .close_tab_by_id => |id| {
                const idx = mux_ops.tabIndexById(self, id) orelse continue;
                mux_ops.closeTabAt(self, idx);
            },
            .user_close_tab_at => |idx| {
                const mux = if (self.mux) |*value| value else continue;
                const tab_id = if (mux.tabAt(idx)) |tab| tab.id else continue;
                if (self.lua) |*lua| {
                    if (lua.invokeTabAction("close_tab", tab_id)) continue;
                }
                mux_ops.closeTabAt(self, idx);
            },
            .new_tab => |payload| {
                if (!sessionGenerationMatches(self, payload.lua_generation)) {
                    @import("session_open.zig").reportAdmissionFailure(self, error.SessionConfigurationChanged, false);
                    continue;
                }
                mux_ops.newTab(self, payload.cwd, payload.domain_name, payload.command, payload.callback_ref, payload.insert_at_end);
            },
            .close_tab => {
                mux_ops.closeTab(
                    self,
                );
            },
            .close_pane => {
                mux_ops.closeActivePane(
                    self,
                );
            },
            .close_pane_by_id => |pane_id| {
                mux_ops.closePaneById(self, pane_id);
            },
            .focus_pane_by_id => |pane_id| {
                mux_ops.focusPaneById(self, pane_id);
            },
            .command_request => |request| {
                _ = cmd_ipc.executeCommand(self, request) catch |err| {
                    std.log.err("command-ipc: deferred command failed: {s}", .{@errorName(err)});
                };
            },
            .reload_config => {
                _ = self.reloadConfig();
            },
            .next_tab => {
                mux_ops.nextTab(
                    self,
                );
            },
            .prev_tab => {
                mux_ops.prevTab(
                    self,
                );
            },
            .new_workspace => |payload| {
                if (!sessionGenerationMatches(self, payload.lua_generation)) {
                    @import("session_open.zig").reportAdmissionFailure(self, error.SessionConfigurationChanged, false);
                    continue;
                }
                std.log.info("app: new_workspace dispatch_lag_ms={d}", .{io.milliTimestamp() - payload.queued_at_ms});
                mux_ops.newWorkspace(self, payload.cwd, payload.domain_name, payload.command, payload.name, payload.callback_ref);
            },
            .attach_session => |payload| {
                if (!sessionGenerationMatches(self, payload.lua_generation)) {
                    @import("session_open.zig").reportAdmissionFailure(self, error.SessionConfigurationChanged, false);
                    continue;
                }
                @import("session_domain.zig").attachWithIntent(self, payload.session_id, payload.domain_name, payload.name, payload.callback_ref, payload.trace_intent, payload.approvals);
            },
            .resume_candidates => |payload| {
                if (!sessionGenerationMatches(self, payload.lua_generation)) continue;
                _ = @import("session_query.zig").begin(self, .resume_candidates, payload.session_id, payload.domain, payload.callback_ref) catch |err| {
                    if (self.lua) |*lua| lua.invokeJobCallback(payload.callback_ref, @import("../command.zig").Response.fail("session_unavailable", @errorName(err)));
                };
            },
            .close_workspace => |idx| {
                mux_ops.closeWorkspace(self, idx);
            },
            .next_workspace => {
                mux_ops.nextWorkspace(
                    self,
                );
            },
            .prev_workspace => {
                mux_ops.prevWorkspace(
                    self,
                );
            },
            .switch_workspace => |idx| {
                mux_ops.switchWorkspace(self, idx);
            },
            .move_tab_to_workspace => |mev| {
                mux_ops.moveTabToWorkspace(self, mev.tab_id, mev.workspace_index);
            },
            .move_pane_to_workspace => |mev| {
                mux_ops.movePaneToWorkspace(self, mev.pane_id, mev.workspace_index);
            },
            .move_pane_to_tab => |move| {
                mux_ops.movePaneToTab(self, move.pane_id, move.tab_id, move.direction, move.ratio);
            },
            .set_workspace_name => |rename| {
                mux_ops.setWorkspaceName(self, rename.name, rename.workspace_id);
            },
            .set_workspace_default_cwd => |cwd| {
                mux_ops.setWorkspaceDefaultCwd(self, cwd);
            },
            .split_pane => |split| {
                if (!sessionGenerationMatches(self, split.lua_generation)) {
                    @import("session_open.zig").reportAdmissionFailure(self, error.SessionConfigurationChanged, false);
                    continue;
                }
                mux_ops.splitPane(self, split.direction, split.ratio, split.domain_name, split.cwd, split.command, split.command_mode, split.close_on_exit, split.floating, split.fullscreen, split.x, split.y, split.width, split.height, split.callback_ref, split.edge, split.dock);
            },
            .toggle_pane_maximized => |maximize| {
                mux_ops.togglePaneMaximizedById(self, maximize.pane_id, maximize.show_background);
            },
            .restore_pane_layout => |pane_id| mux_ops.restorePaneLayoutById(self, pane_id),
            .set_pane_visible => |visibility| {
                mux_ops.setPaneVisibleById(self, visibility.pane_id, visibility.visible);
            },
            .set_pane_minimized => |state| mux_ops.setFloatingMinimizedById(self, state.pane_id, state.minimized),
            .toggle_pane_minimized => mux_ops.toggleFloatingMinimized(self),
            .close_minimized_frame => |pane_id| mux_ops.closeMinimizedFrame(self, pane_id),
            .dock_pane => |dock| mux_ops.dockPaneById(self, dock.pane_id, dock.edge, dock.scope, dock.ratio),
            .undock_pane => |pane_id| mux_ops.undockPaneById(self, pane_id),
            .set_pane_floating => |floating| {
                const value = floating.floating orelse !(self.findPaneById(floating.pane_id) orelse continue).is_floating;
                mux_ops.setPaneFloatingById(self, floating.pane_id, value);
            },
            .set_floating_pane_bounds => |floating| {
                mux_ops.setFloatingPaneBoundsById(self, floating.pane_id, floating.x, floating.y, floating.width, floating.height);
            },
            .move_pane => |move_ev| {
                mux_ops.movePaneById(self, move_ev.pane_id, move_ev.direction, move_ev.amount);
            },
            .focus_pane => |direction| {
                mux_ops.focusPane(self, direction);
            },
            .resize_pane => |resize_ev| {
                mux_ops.resizePane(self, resize_ev.direction, resize_ev.delta);
            },
            .hover => |hover| {
                self.hovered_tab_index = hover.tab_index;
                self.hovered_close_tab_index = hover.close_tab_index;
            },
            .divider_ratio => |drag| {
                if (self.isSplitNodeValid(drag.node)) {
                    if (drag.commit) {
                        self.setSplitNodeRatio(drag.node, drag.ratio);
                    } else {
                        self.previewSplitNodeRatio(drag.node, drag.ratio);
                    }
                }
            },
            .focus => |gained| {
                self.sendFocus(gained) catch {};
                self.emitLuaBuiltInEvent(if (gained) "window:focused" else "window:blurred", .none);
            },
            .key => |k| {
                var text: ?[]const u8 = null;
                var fallback_buf: [4]u8 = undefined;
                var paired_char: ?PendingInputEvent = null;
                defer if (paired_char) |*event| deinitPendingInputEvent(self.allocator, event);
                if (k.action != .release) {
                    paired_char = self.action_queue.popIfChar();
                    if (paired_char) |*event| {
                        switch (event.*) {
                            .char => |*ch| {
                                if (ch.len > 0) text = ch.bytes[0..ch.len];
                            },
                            else => unreachable,
                        }
                    }
                }

                const printable_fallback = text_helpers.legacyPrintableKeyText(k.key, k.mods, &fallback_buf);
                var delivered = self.sendKeyWithWindowsEvent(k.key, k.mods, k.action, text, k.altgr, k.windows) catch false;
                if (!delivered) {
                    if (printable_fallback == null) {
                        if (text) |bytes| {
                            mux_ops.sendText(self, bytes);
                            delivered = bytes.len > 0;
                        }
                    }
                }
                if (delivered and k.action != .release) {
                    if (self.activePane()) |pane| pane.program_status.acknowledgeCompletion(pane.allocator);
                }
            },
            .char => |ch| {
                if (ch.len > 0) {
                    mux_ops.sendText(self, ch.bytes[0..ch.len]);
                    if (self.activePane()) |pane| pane.program_status.acknowledgeCompletion(pane.allocator);
                }
            },
            .selection_begin => |sel| {
                selection_mod.selectionBegin(self, sel.pane, sel.point, sel.extend);
            },
            .selection_begin_word => |sel| {
                selection_mod.selectionBeginWord(self, sel.pane, sel.point);
            },
            .selection_begin_line => |sel| {
                selection_mod.selectionBeginLine(self, sel.pane, sel.point);
            },
            .selection_update => |sel| {
                selection_mod.selectionUpdate(self, sel.pane, sel.point);
            },
            .selection_end => {
                selection_mod.selectionEnd(self);
            },
            .clear_selection => {
                selection_mod.clearSelection(self);
            },
            .copy_selection => {
                selection_mod.copySelectionToClipboard(self) catch |err| {
                    std.log.err("copy selection failed: {s}", .{@errorName(err)});
                };
            },
            .menu_action => |request| @import("context_menu.zig").dispatch(self, request),
            .clipboard_write => |text| c.sapp_set_clipboard_string(text.ptr),
            .paste_clipboard => {
                self.pasteClipboard() catch |err| {
                    std.log.err("paste clipboard failed: {s}", .{@errorName(err)});
                };
            },
            .paste => |paste| {
                if (paste.len > 0) {
                    mux_ops.sendPaste(self, paste.bytes[0..paste.len]) catch |err| {
                        std.log.err("paste failed: {s}", .{@errorName(err)});
                    };
                }
            },
            .file_drop => |drop| {
                var path_buf: [MAX_DROPPED_FILES][]const u8 = undefined;
                const paths = decodeDroppedFiles(drop.paths, &path_buf);
                if (paths.len == 0) return;

                const hit = self.hitTestPane(drop.x, drop.y) orelse return;
                self.focusVisiblePane(hit.pane);

                const text = formatDroppedFiles(self.allocator, paths) catch |err| {
                    std.log.err("format dropped files failed: {s}", .{@errorName(err)});
                    return;
                };
                defer self.allocator.free(text);

                self.emitLuaBuiltInEvent("window:files_dropped", .{ .files_dropped = .{
                    .paths = paths,
                    .pane_id = hit.pane.id,
                    .x = drop.x,
                    .y = drop.y,
                    .text = text,
                } });
                const action = self.fireFileDrop(paths, hit.pane.id, drop.x, drop.y, text);
                switch (action) {
                    .consume => return,
                    .text => |replacement| {
                        defer self.allocator.free(replacement);
                        mux_ops.sendPaste(self, replacement) catch |err| {
                            std.log.err("file drop replacement failed: {s}", .{@errorName(err)});
                        };
                        return;
                    },
                    .default => {},
                }

                const term = hit.pane.asTerminal() orelse return;
                if (term.is_remote) {
                    std.log.warn("file drop ignored for remote pane", .{});
                    return;
                }
                mux_ops.sendPaste(self, text) catch |err| {
                    std.log.err("file drop failed: {s}", .{@errorName(err)});
                };
            },
            .scroll_pane_delta => |scroll_ev| {
                if (self.hasPane(scroll_ev.pane)) {
                    if (self.copy_mode_active and self.copy_mode_pane == scroll_ev.pane) {
                        copy_mode.copyModeScrollDelta(self, scroll_ev.delta);
                    } else {
                        scroll_mod.scrollPaneViewport(self, scroll_ev.pane, scroll_ev.delta);
                    }
                }
            },
            .scroll_pane_target => |scroll_ev| {
                if (self.hasPane(scroll_ev.pane)) {
                    if (self.copy_mode_active and self.copy_mode_pane == scroll_ev.pane) {
                        copy_mode.copyModeScrollToRow(self, scroll_ev.top_row);
                    } else {
                        scroll_mod.scrollPaneViewportToRow(self, scroll_ev.pane, scroll_ev.top_row);
                    }
                }
            },
            .scroll_active_delta => |delta| {
                if (self.copy_mode_active) {
                    copy_mode.copyModeScrollDelta(self, delta);
                } else {
                    scrollActiveViewport(self, delta);
                }
            },
            .scroll_active_page => |pages| {
                if (self.copy_mode_active) {
                    if (self.copy_mode_pane) |pane| {
                        copy_mode.copyModeScrollDelta(self, pages * scroll_mod.pageScrollRows(pane));
                    }
                } else {
                    mux_ops.scrollActiveViewportPage(self, pages);
                }
            },
            .scroll_active_top => {
                if (self.copy_mode_active) {
                    copy_mode.copyModeScrollToRow(self, 0);
                } else {
                    mux_ops.scrollActiveViewportTop(
                        self,
                    );
                }
            },
            .scroll_active_bottom => {
                if (self.copy_mode_active) {
                    copy_mode.copyModeScrollToBottom(self);
                } else {
                    mux_ops.scrollActiveViewportBottom(
                        self,
                    );
                }
            },
            .prompt_jump => |dir| {
                if (self.copy_mode_active) {
                    copy_mode.copyModePromptJump(self, dir);
                } else {
                    copy_mode.handlePromptJump(self, dir);
                }
            },
            .copy_mode_enter => {
                copy_mode.enterCopyMode(self);
            },
            .copy_mode_exit => {
                copy_mode.exitCopyMode(self);
            },
            .copy_mode_move => |move| {
                copy_mode.copyModeMove(self, move.kind, move.extend);
            },
            .copy_mode_begin_selection => |block| {
                copy_mode.copyModeBeginSelectionWithBlock(self, block);
            },
            .copy_mode_clear_selection => {
                copy_mode.copyModeClearSelection(self);
            },
            .copy_mode_copy => {
                copy_mode.copyModeCopy(self) catch |err| {
                    std.log.err("copy mode copy failed: {s}", .{@errorName(err)});
                };
            },
            .copy_mode_open_search => {
                self.emitLuaBuiltInEvent("copy_mode:search_requested", .none);
            },
            .terminal_find => |value| {
                if (value.epoch != self.find_epoch) continue;
                @import("terminal_find.zig").request(self, value.pane_id, value.session, value.operation, value.query) catch |err| {
                    std.log.err("terminal find request failed: {s}", .{@errorName(err)});
                    @import("terminal_find.zig").close(self);
                };
            },
            .copy_mode_search_set_query => |query| {
                copy_mode.copyModeSetSearchQuery(self, query) catch |err| {
                    std.log.err("copy mode search query failed: {s}", .{@errorName(err)});
                };
            },
            .copy_mode_search_next => {
                copy_mode.copyModeJumpMatch(self, true);
            },
            .copy_mode_search_prev => {
                copy_mode.copyModeJumpMatch(self, false);
            },
            .quick_select_start => |action| {
                quick_select.start(self, action);
            },
            .quick_select_input => |value| {
                quick_select.handleInput(self, value);
            },
            .open_hyperlink => |open_ev| {
                if (self.hasPane(open_ev.pane)) hyperlinks.openHyperlinkAt(self, open_ev.pane, open_ev.point, open_ev.mods);
            },
        }
    }

    if (processed_event) self.markAutomationChanged();

    cmd_ipc.drainPendingCommand(self);
}

pub fn formatDroppedFiles(allocator: std.mem.Allocator, paths: []const []const u8) ![]u8 {
    var formatted = std.ArrayList(u8).empty;
    errdefer formatted.deinit(allocator);

    for (paths) |path| {
        if (path.len == 0) continue;
        if (formatted.items.len > 0) try formatted.append(allocator, ' ');

        const needs_quotes = std.mem.indexOfAny(u8, path, " \t") != null;
        if (needs_quotes) try formatted.append(allocator, '"');
        try formatted.appendSlice(allocator, path);
        if (needs_quotes) try formatted.append(allocator, '"');
    }

    return formatted.toOwnedSlice(allocator);
}

pub fn encodeDroppedFiles(allocator: std.mem.Allocator, paths: []const []const u8) ![]u8 {
    var encoded = std.ArrayList(u8).empty;
    errdefer encoded.deinit(allocator);

    for (paths) |path| {
        if (path.len == 0) continue;
        try encoded.appendSlice(allocator, path);
        try encoded.append(allocator, 0);
    }

    return encoded.toOwnedSlice(allocator);
}

pub fn decodeDroppedFiles(encoded: []const u8, paths: *[MAX_DROPPED_FILES][]const u8) []const []const u8 {
    var count: usize = 0;
    var iter = std.mem.splitScalar(u8, encoded, 0);
    while (iter.next()) |path| {
        if (path.len == 0) continue;
        paths[count] = path;
        count += 1;
    }
    return paths[0..count];
}

test "formatDroppedFiles joins paths and quotes whitespace" {
    const allocator = std.testing.allocator;
    const formatted = try formatDroppedFiles(allocator, &.{
        "C:\\tmp\\one.txt",
        "C:\\tmp\\two files.txt",
        "",
    });
    defer allocator.free(formatted);

    try std.testing.expectEqualStrings("C:\\tmp\\one.txt \"C:\\tmp\\two files.txt\"", formatted);
}

test "encodeDroppedFiles preserves paths" {
    const allocator = std.testing.allocator;
    const encoded = try encodeDroppedFiles(allocator, &.{ "C:\\tmp\\one.txt", "C:\\tmp\\two files.txt" });
    defer allocator.free(encoded);

    var path_buf: [MAX_DROPPED_FILES][]const u8 = undefined;
    const paths = decodeDroppedFiles(encoded, &path_buf);
    try std.testing.expectEqual(@as(usize, 2), paths.len);
    try std.testing.expectEqualStrings("C:\\tmp\\one.txt", paths[0]);
    try std.testing.expectEqualStrings("C:\\tmp\\two files.txt", paths[1]);
}

pub fn hasVisualActivityAt(self: *App, now_ns: i128, check_panes: bool) bool {
    const recent_input_grace_ns: i128 = 24_000_000;
    const recent_visual_grace_ns: i128 = 16_000_000;
    if (self.last_input_activity_ns != 0 and now_ns - self.last_input_activity_ns < recent_input_grace_ns) {
        return true;
    }
    if (self.last_visual_activity_ns != 0 and now_ns - self.last_visual_activity_ns < recent_visual_grace_ns) {
        return true;
    }
    if (self.pending_resize or self.pending_layout_resize or self.pending_drag_layout_resize or self.pending_quit) {
        self.last_visual_activity_ns = now_ns;
        return true;
    }
    if (!self.action_queue.isEmpty()) {
        self.last_visual_activity_ns = now_ns;
        return true;
    }
    if (self.htp_pending_message_head < self.htp_pending_messages.items.len) {
        self.last_visual_activity_ns = now_ns;
        return true;
    }
    if (self.quick_select_active or self.selection_drag_active or self.hovered_tab_index != null or self.hovered_close_tab_index != null) {
        self.last_visual_activity_ns = now_ns;
        return true;
    }
    if (leaderVisualActive(self, now_ns)) {
        self.last_visual_activity_ns = now_ns;
        return true;
    }
    if (self.startup_command != null and !self.startup_command_sent and self.frame_count >= self.startup_command_delay_frames and mux_ops.startupCommandHasTarget(self)) {
        self.last_visual_activity_ns = now_ns;
        return true;
    }
    if (self.barCacheNeedsRefresh(.topbar, now_ns) or self.barCacheNeedsRefresh(.bottombar, now_ns)) {
        self.last_visual_activity_ns = now_ns;
        return true;
    }
    if (self.next_cursor_blink_ns != 0 and now_ns >= self.next_cursor_blink_ns) {
        self.last_visual_activity_ns = now_ns;
        return true;
    }
    // Terminal poll deadlines wake app.tick(), not the renderer. A poll that
    // changes visible content will mark its pane dirty during the tick.
    if (check_panes and self.mux != null and visiblePanesHaveDamage(self)) {
        self.last_visual_activity_ns = now_ns;
        return true;
    }
    return false;
}

fn visiblePanesHaveDamage(self: *App) bool {
    // Damage outside the active layout stays pending until the pane is shown.
    var layout_buf: [MAX_LAYOUT_LEAVES]LayoutLeaf = undefined;
    for (self.computeActiveLayout(&layout_buf)) |leaf| {
        if (paneHasVisualDamage(leaf.pane)) return true;
    }
    return false;
}

fn paneHasVisualDamage(pane: *const Pane) bool {
    if (pane.title_dirty or pane.cwd_dirty or pane.bell_dirty or pane.bell_active) return true;
    if (pane.asTerminalConst()) |term| {
        // Synchronized output keeps terminal damage pending until the mode is
        // cleared or its watchdog expires. PTY wakeups still drive ticks, but
        // idle frames should not spin on stale damage.
        if (term.synchronized_output_active) return false;
        if (term.pty_received_data or term.pty_wrote_this_frame) return true;
    }
    return pane.render_dirty != .false_value;
}

test "visual damage checks terminal hold policy without suppressing Lua damage" {
    var pane = Pane.init(std.testing.allocator);
    try std.testing.expect(!paneHasVisualDamage(&pane));
    pane.content.terminal.pty_received_data = true;
    try std.testing.expect(paneHasVisualDamage(&pane));
    pane.content.terminal.synchronized_output_active = true;
    pane.render_dirty = .full;
    try std.testing.expect(!paneHasVisualDamage(&pane));
    pane.bell_dirty = true;
    try std.testing.expect(paneHasVisualDamage(&pane));
    var surface: @import("../ui/lua_surface.zig").LuaSurface = .{};
    var lua_pane = Pane.initLua(std.testing.allocator, &surface);
    lua_pane.render_dirty = .full;
    try std.testing.expect(paneHasVisualDamage(&lua_pane));
    lua_pane.render_dirty = .false_value;
    try std.testing.expect(!paneHasVisualDamage(&lua_pane));
}

test "an idle terminal poll wakes the app without requesting a redraw" {
    const a = std.testing.allocator;
    const app = try a.create(App);
    defer a.destroy(app);
    app.* = App.init(a);
    defer app.deinit();
    app.topbar_cache_dirty = false;
    app.bottombar_cache_dirty = false;
    const deadline_ns = 100 * std.time.ns_per_ms;
    app.next_idle_render_poll_ns = deadline_ns;

    try std.testing.expectEqual(@as(i128, deadline_ns), app.nextIdleWakeNs());
    try std.testing.expect(!hasVisualActivityAt(app, deadline_ns, true));
    try std.testing.expectEqual(@as(i128, 0), app.last_visual_activity_ns);
}

test "a cursor blink phase change requests an idle redraw" {
    const a = std.testing.allocator;
    const app = try a.create(App);
    defer a.destroy(app);
    app.* = App.init(a);
    defer app.deinit();
    app.topbar_cache_dirty = false;
    app.bottombar_cache_dirty = false;
    const blink_ns = 600 * std.time.ns_per_ms;
    app.next_idle_render_poll_ns = 100 * std.time.ns_per_ms;
    app.next_cursor_blink_ns = blink_ns;

    try std.testing.expect(!hasVisualActivityAt(app, blink_ns - 1, true));
    try std.testing.expect(hasVisualActivityAt(app, blink_ns, true));
}

test "inactive tab damage does not redraw until the tab is shown" {
    const a = std.testing.allocator;
    const app = try a.create(App);
    defer a.destroy(app);
    app.* = App.init(a);
    defer app.deinit();
    var foreground_pane = Pane.init(a);
    var background_pane = Pane.init(a);
    var foreground_root = SplitNode.initPane(&foreground_pane);
    var background_root = SplitNode.initPane(&background_pane);
    var foreground_panes = [_]*Pane{&foreground_pane};
    var background_panes = [_]*Pane{&background_pane};
    var foreground = mux_mod.Tab.init(a, 1);
    var background = mux_mod.Tab.init(a, 2);
    foreground.root_split = &foreground_root;
    background.root_split = &background_root;
    foreground.panes.items = &foreground_panes;
    background.panes.items = &background_panes;
    var tabs = [_]*mux_mod.Tab{ &foreground, &background };
    var workspace = mux_mod.Workspace.init(a, 1);
    workspace.tabs.items = &tabs;
    app.mux = mux_mod.Mux.init(a);
    defer app.mux = null;
    app.mux.?.active_workspace = &workspace;
    workspace.active_tab = &foreground;
    foreground_pane.render_dirty = .false_value;
    background_pane.render_dirty = .full;

    try std.testing.expect(!visiblePanesHaveDamage(app));
    try std.testing.expectEqual(.full, background_pane.render_dirty);
    workspace.active_tab = &background;
    try std.testing.expect(visiblePanesHaveDamage(app));
    background_pane.is_hidden = true;
    try std.testing.expect(!visiblePanesHaveDamage(app));
    try std.testing.expectEqual(.full, background_pane.render_dirty);
}

fn leaderVisualActive(self: *App, now_ns: i128) bool {
    if (!self.leader_visual_active) return false;
    if (self.leader_visual_expires_at_ns != 0 and now_ns > self.leader_visual_expires_at_ns) {
        self.leader_visual_active = false;
        self.leader_visual_expires_at_ns = 0;
        return false;
    }
    return true;
}

pub fn signalWake(self: *App) void {
    _ = self.wake_generation.fetchAdd(1, .release);
    io.get().futexWake(u32, &self.wake_generation.raw, 1);
    self.last_visual_activity_ns = io.nanoTimestamp();
}

pub fn currentWakeGeneration(self: *const App) u32 {
    return self.wake_generation.load(.acquire);
}

pub fn minWakeNs(current: i128, candidate: i128) i128 {
    if (candidate == 0) return current;
    if (current == 0 or candidate < current) return candidate;
    return current;
}

fn recordPointerState(self: *App, x: f32, y: f32, mods: u32) void {
    if (self.pointer_x != x or self.pointer_y != y) self.hover_probe_dirty = true;
    self.pointer_x = x;
    self.pointer_y = y;
    self.pointer_mods = mods;
}

pub fn hoveredHyperlinkAtPointer(self: *App) ?struct {
    pane: *Pane,
    point: selection.CellPoint,
} {
    const hovered = self.hovered_hyperlink orelse return null;
    if (self.hitTestPane(self.pointer_x, self.pointer_y)) |hit| {
        if (hit.pane != hovered.pane) return null;
        const point = selection_mod.cellPointFromPaneLocal(self, hit.pane, hit.x, hit.y);
        if (point.row != hovered.row or point.col < hovered.start_col or point.col >= hovered.end_col) return null;
        return .{ .pane = hit.pane, .point = point };
    }
    return null;
}

fn encodeMouseForPane(self: *App, pane: *Pane, action: ghostty.MouseAction, button: ?ghostty.MouseButton, x: f32, y: f32, mods: u32) !bool {
    const term = pane.asTerminal() orelse return false;
    const runtime = if (self.ghostty) |*rt| rt else return false;
    var buf: [64]u8 = undefined;
    const bytes = term.encodeMouse(
        runtime,
        action,
        button,
        mods,
        .{
            .x = x,
            .y = y,
        },
        &buf,
    ) orelse return false;
    term.sendUserText(pane.allocator, bytes);
    return true;
}

pub fn sendMouse(self: *App, action: ghostty.MouseAction, button: ?ghostty.MouseButton, x: f32, y: f32, mods: u32) !bool {
    return sendMouseTarget(self, null, action, button, x, y, mods);
}

test "mouse press and selection notify Lua when pane focus changes" {
    const a = std.testing.allocator;
    const app = try a.create(App);
    defer a.destroy(app);
    app.* = App.init(a);
    defer app.deinit();
    app.lua = try @import("../lua_bridge.zig").Runtime.initForTests(a, &app.config);

    var first = Pane.init(a);
    first.id = 1;
    var second = Pane.init(a);
    second.id = 2;
    var panes = [_]*Pane{ &first, &second };
    var tab = mux_mod.Tab.init(a, 1);
    tab.panes.items = &panes;
    tab.active_pane = &first;
    var tabs = [_]*mux_mod.Tab{&tab};
    var workspace = mux_mod.Workspace.init(a, 1);
    workspace.tabs.items = &tabs;
    workspace.active_tab = &tab;
    var workspaces = [_]*mux_mod.Workspace{&workspace};
    app.mux = mux_mod.Mux.init(a);
    defer app.mux = null;
    app.mux.?.workspaces.items = &workspaces;
    app.mux.?.active_workspace = &workspace;

    try app.lua.?.runString(
        \\focused = {}
        \\hollow = {_emit_builtin_event = function(name, payload)
        \\  if name == 'term:pane_focused' then focused[#focused + 1] = payload.pane_id end
        \\end}
    );
    _ = try sendMouseTarget(app, second.id, .press, null, 0, 0, 0);
    try std.testing.expectEqual(&second, tab.activePane().?);
    _ = try sendMouseTarget(app, second.id, .press, null, 0, 0, 0);
    selection_mod.selectionBegin(app, &first, .{ .row = 0, .col = 0 }, false);
    try std.testing.expectEqual(&first, tab.activePane().?);
    try app.lua.?.runString("assert(#focused == 2 and focused[1] == 2 and focused[2] == 1)");
}

fn sendMouseTarget(self: *App, pane_id: ?usize, action: ghostty.MouseAction, button: ?ghostty.MouseButton, x: f32, y: f32, mods: u32) !bool {
    const pane = if (pane_id) |id| self.findPaneById(id) orelse return false else (self.hitTestPane(x, y) orelse return false).pane;
    if (action == .press) self.focusVisiblePane(pane);
    return try encodeMouseForPane(
        self,
        pane,
        action,
        button,
        x - @as(f32, @floatFromInt(pane.x_px)),
        y - @as(f32, @floatFromInt(pane.y_px)),
        mods,
    );
}

pub fn hitTestScrollbar(self: *App, x: f32, y: f32) ?App.ScrollbarMetrics {
    var layout_buf: [MAX_LAYOUT_LEAVES]LayoutLeaf = undefined;
    const leaves = self.computeActiveLayout(&layout_buf);
    var i = leaves.len;
    while (i > 0) {
        i -= 1;
        const leaf = leaves[i];
        const metrics = scroll_mod.paneScrollbarMetrics(self, leaf.pane, leaf.bounds) orelse continue;
        if (x >= metrics.track_x and x < metrics.track_x + metrics.track_w and y >= metrics.track_y and y < metrics.track_y + metrics.track_h) {
            return metrics;
        }
    }

    if (self.activePane()) |pane| {
        if (scroll_mod.scrollbarMetricsForPane(self, pane)) |metrics| {
            if (x >= metrics.track_x and x < metrics.track_x + metrics.track_w and y >= metrics.track_y and y < metrics.track_y + metrics.track_h) {
                return metrics;
            }
        }
    }

    return null;
}

pub fn scroll(self: *App, x: f32, y: f32, delta: isize, mods: u32) void {
    const hit = self.hitTestPane(x, y) orelse return;
    const term = hit.pane.asTerminal() orelse return;
    if (self.copy_mode_active and self.copy_mode_pane == hit.pane) {
        if (hitTestScrollbar(self, x, y)) |metrics| {
            const ratio = std.math.clamp((y - metrics.track_y) / metrics.track_h, 0.0, 1.0);
            const runtime = if (self.ghostty) |*rt| rt else return;
            const scrollbar = scroll_mod.refreshPaneScrollbar(self, runtime, hit.pane);
            const max_top: usize = @intCast(scroll_mod.scrollbarMaxTopRow(scrollbar));
            const target = @as(u64, @intFromFloat(@round(ratio * @as(f32, @floatFromInt(max_top)))));
            copy_mode.copyModeScrollToRow(self, target);
        } else {
            copy_mode.copyModeScrollDelta(self, delta);
        }
        return;
    }
    const runtime = if (self.ghostty) |*rt| rt else return;
    const scrollbar = scroll_mod.refreshPaneScrollbar(self, runtime, hit.pane);
    const max_top = scroll_mod.scrollbarMaxTopRow(scrollbar);
    const in_scrollback = scroll_mod.scrollbarTopRow(scrollbar) < max_top;
    const over_scrollbar = hitTestScrollbar(self, x, y) != null;
    const should_scroll_viewport = in_scrollback or over_scrollbar or term.last_mouse_tracking == 0;

    if (should_scroll_viewport) {
        scroll_mod.scrollPaneViewport(self, hit.pane, delta);
        return;
    }

    const count: usize = @intCast(if (delta < 0) -delta else delta);
    if (count > 0) {
        const button: ghostty.MouseButton = if (delta < 0) .four else .five;
        const pane_x = x - @as(f32, @floatFromInt(hit.pane.x_px));
        const pane_y = y - @as(f32, @floatFromInt(hit.pane.y_px));
        if (encodeMouseForPane(self, hit.pane, .press, button, pane_x, pane_y, mods) catch false) {
            var i: usize = 1;
            while (i < count) : (i += 1) {
                _ = encodeMouseForPane(self, hit.pane, .press, button, pane_x, pane_y, mods) catch false;
            }
            return;
        }
    }
    scroll_mod.scrollPaneViewport(self, hit.pane, delta);
}

pub fn scrollFloat(self: *App, x: f32, y: f32, raw_delta: f32, mods: u32) void {
    self.scroll_accum += raw_delta * self.config.scroll_multiplier;
    const steps = @as(isize, @intFromFloat(self.scroll_accum));
    if (steps != 0) {
        self.scroll_accum -= @as(f32, @floatFromInt(steps));
        scroll(self, x, y, steps, mods);
    }
}

fn scrollActiveViewport(self: *App, delta: isize) void {
    const pane = self.activePane() orelse return;
    scroll_mod.scrollPaneViewport(self, pane, delta);
}
