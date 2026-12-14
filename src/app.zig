const std = @import("std");
const io = @import("io.zig");
const c = @import("sokol_c");
const builtin = @import("builtin");
const command_mod = @import("command.zig");
const command_ipc = @import("ipc.zig");
const Config = @import("config.zig").Config;
const fastmem = @import("fastmem.zig");
const Backend = @import("render/backend.zig").Backend;
const FrameSnapshot = @import("render/debug_backend.zig").FrameSnapshot;
const build_options = @import("build_options");
const lua_mod = @import("lua_bridge.zig");
const LuaRuntime = lua_mod.Runtime;
const AppCallbacks = lua_mod.AppCallbacks;
const SidebarLayout = lua_mod.SidebarLayout;
const TopBarLayout = lua_mod.BottomBarLayout;
const BottomBarLayout = lua_mod.BottomBarLayout;
const LUA_NOREF: c_int = -1;
const GhosttyRuntime = @import("term/ghostty.zig").Runtime;
const ghostty = @import("term/ghostty.zig");
extern fn hollow_decode_png(
    userdata: ?*anyopaque,
    allocator: ?*const ghostty.Allocator,
    data: [*]const u8,
    data_len: usize,
    out: *ghostty.SysImage,
) callconv(.c) bool;
const mux_mod = @import("mux.zig");
const Mux = mux_mod.Mux;
const Workspace = mux_mod.Workspace;
const Tab = mux_mod.Tab;
const SplitDirection = mux_mod.SplitDirection;
const FocusDirection = mux_mod.FocusDirection;
const LayoutLeaf = mux_mod.LayoutLeaf;
const PaneBounds = mux_mod.PaneBounds;
const SplitNode = mux_mod.SplitNode;
const DividerHit = mux_mod.DividerHit;
const layoutSplitTree = mux_mod.layoutSplitTree;
const hitTestDivider = mux_mod.hitTestDivider;
const nodeIsInTree = mux_mod.nodeIsInTree;
const MAX_LAYOUT_LEAVES = mux_mod.MAX_LAYOUT_LEAVES;
const pane_mod = @import("pane.zig");
const Pane = pane_mod.Pane;
const TerminalPane = @import("term/terminal_pane.zig").TerminalPane;
const LaunchCommand = @import("pty/launch_command.zig").LaunchCommand;
const platform = @import("platform.zig");
const debug_timing = @import("render/debug_timing.zig");
const terminal_render_app = @import("render/terminal_render_app.zig");
const bar = @import("ui/bar.zig");
const ui_semantics = @import("ui/semantics.zig");
const ConfigWatcher = @import("config_watcher.zig").ConfigWatcher;
const selection = @import("selection.zig");
const terminal_callbacks = @import("app/terminal_callbacks.zig");
const lua_callbacks = @import("app/lua_callbacks.zig");
const text_helpers = @import("app/text_helpers.zig");
const selection_mod = @import("app/selection.zig");
const copy_mode = @import("app/copy_mode.zig");
const terminal_find = @import("app/terminal_find.zig");
const quick_select = @import("app/quick_select.zig");
pub const session_borrowers = @import("app/session_borrowers.zig");
const htp = @import("app/htp.zig");
const HtpCodec = @import("htp/codec.zig").Codec;
const input = @import("app/input.zig");
const PtyBudget = @import("app/pty_budget.zig").Budget;
const ActionQueue = @import("app/action_queue.zig").ActionQueue;
const Lifecycle = @import("app/lifecycle.zig").Lifecycle;
const SessionController = @import("session/controller.zig").Controller;
pub const session_open = @import("app/session_open.zig");
pub const session_query = @import("app/session_query.zig");
pub const session_spawn = @import("app/session_spawn.zig");
const hyperlinks = @import("app/hyperlinks.zig");
const scroll = @import("app/scroll.zig");
const cmd_ipc = @import("app/command_dispatcher.zig");
const mux_ops = @import("app/session_controller.zig");
const dead_pane = @import("session/dead_pane.zig");
const pane_lifecycle = @import("app/pane_lifecycle.zig");

const embedded_base_config: []const u8 = build_options.embedded_base_config;
const embedded_types: []const u8 = build_options.embedded_types;
const ALT_SCREEN_NUDGE_DELAY_NS: i128 = 500 * std.time.ns_per_ms;
const PTY_INTERACTIVE_BUDGET_NS: i128 = 1 * std.time.ns_per_ms;
const PTY_NORMAL_BUDGET_NS: i128 = 3 * std.time.ns_per_ms;
const PTY_IDLE_BUDGET_NS: i128 = 6 * std.time.ns_per_ms;
const PTY_PRESSURE_BUDGET_NS: i128 = 10 * std.time.ns_per_ms;
const PTY_RECENT_ACTIVITY_NS: i128 = 24 * std.time.ns_per_ms;
const PTY_RECENT_OUTPUT_NS: i128 = 100 * std.time.ns_per_ms;
const PTY_READER_HIGH_WATER_BYTES: usize = 4 * 1024 * 1024;
const PTY_READER_PRESSURE_BYTES: usize = PTY_READER_HIGH_WATER_BYTES * 3 / 4;
const SYNCHRONIZED_OUTPUT_TIMEOUT_NS: i128 = 1000 * std.time.ns_per_ms;

fn typesMatch(dir: std.Io.Dir, expected: []const u8) bool {
    const file = dir.openFile(io.get(), "types/hollow.lua", .{}) catch return false;
    defer file.close(io.get());
    var reader = file.reader(io.get(), &.{});
    var buffer: [8192]u8 = undefined;
    var offset: usize = 0;
    while (true) {
        const n = reader.interface.readSliceShort(&buffer) catch return false;
        if (n > expected.len - offset) return false;
        if (!std.mem.eql(u8, buffer[0..n], expected[offset..][0..n])) return false;
        offset += n;
        if (n < buffer.len) return offset == expected.len;
    }
}

fn installTypes(dir: std.Io.Dir, data: []const u8) !bool {
    // Leave the file and its modification time alone on ordinary launches.
    if (typesMatch(dir, data)) return false;
    try dir.createDirPath(io.get(), "types");
    try dir.writeFile(io.get(), .{ .sub_path = "types/hollow.lua", .data = data });
    return true;
}

test "LuaLS types are written only when missing or changed" {
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    try std.testing.expect(try installTypes(tmp.dir, "first"));
    try std.testing.expect(!try installTypes(tmp.dir, "first"));
    try std.testing.expect(try installTypes(tmp.dir, "other"));
    try std.testing.expect(try installTypes(tmp.dir, "oth"));
    try std.testing.expect(try installTypes(tmp.dir, "other"));
    const block: [8193]u8 = @splat('a');
    try std.testing.expect(try installTypes(tmp.dir, block[0..8192]));
    try std.testing.expect(!try installTypes(tmp.dir, block[0..8192]));
    try std.testing.expect(try installTypes(tmp.dir, &block));
    try std.testing.expect(!try installTypes(tmp.dir, &block));
}

pub const SplitCommandMode = enum {
    send,
    spawn,
};

extern fn sapp_set_window_title(title: [*:0]const u8) void;

const CLIPBOARD_EVENT_MAX = 8192;

pub const BarSurface = enum {
    topbar,
    bottombar,
};

pub const CopyModeMoveKind = enum {
    left,
    right,
    up,
    down,
    page_up,
    page_down,
    line_start,
    line_end,
    top,
    bottom,
};

pub const PromptJumpDir = enum {
    prev,
    next,
};

pub const AutomationWaitResult = enum {
    changed,
    timeout,
    shutting_down,
};

pub const UiClickResult = enum {
    clicked,
    unavailable,
    stale,
    unknown,
    ambiguous,
    not_actionable,
};

fn viewportIteratorRowIndex(visual_row: usize, visible_rows: usize) ?usize {
    if (visual_row >= visible_rows) return null;
    if (builtin.os.tag == .linux and visible_rows > 0) {
        return (visible_rows - 1) - visual_row;
    }
    return visual_row;
}

fn markVisibleTerminals(leaves: []const LayoutLeaf, active: ?*Pane) usize {
    var count: usize = 0;
    for (leaves) |leaf| {
        const pane = leaf.pane;
        if (pane.visible_for_pty_tick or !pane.isTerminal()) continue;
        pane.visible_for_pty_tick = true;
        if (pane != active) count += 1;
    }
    return count;
}

test "visible PTY budget counts each non-active terminal once" {
    var active = Pane.init(std.testing.allocator);
    var split = Pane.init(std.testing.allocator);
    var surface: @import("ui/lua_surface.zig").LuaSurface = undefined;
    var widget = Pane.initLua(std.testing.allocator, &surface);
    const bounds = mux_mod.PaneBounds{ .x = 0, .y = 0, .width = 80, .height = 24 };
    const leaves = [_]LayoutLeaf{
        .{ .pane = &active, .bounds = bounds },
        .{ .pane = &split, .bounds = bounds },
        .{ .pane = &widget, .bounds = bounds },
        .{ .pane = &split, .bounds = bounds },
    };
    try std.testing.expectEqual(@as(usize, 1), markVisibleTerminals(&leaves, &active));
    try std.testing.expect(active.visible_for_pty_tick);
    try std.testing.expect(split.visible_for_pty_tick);
    try std.testing.expect(!widget.visible_for_pty_tick);
}

fn selectPtyBudgetNs(now_ns: i128, last_input_ns: i128, last_resize_ns: i128, last_output_ns: i128, previous_frame_slow: bool, pending_output_bytes: usize) i128 {
    const recent_input = last_input_ns != 0 and now_ns - last_input_ns < PTY_RECENT_ACTIVITY_NS;
    const recent_resize = last_resize_ns != 0 and now_ns - last_resize_ns < PTY_RECENT_ACTIVITY_NS;
    const streaming_output = last_output_ns != 0 and now_ns - last_output_ns < PTY_RECENT_OUTPUT_NS;
    var budget = if (recent_input or recent_resize)
        PTY_INTERACTIVE_BUDGET_NS
    else if (pending_output_bytes > 0 or streaming_output)
        PTY_IDLE_BUDGET_NS
    else
        PTY_NORMAL_BUDGET_NS;

    if (previous_frame_slow) budget = @divFloor(budget, 2);
    if (!recent_input and !recent_resize and (pending_output_bytes >= PTY_READER_PRESSURE_BYTES or streaming_output)) {
        budget = @max(budget, PTY_PRESSURE_BUDGET_NS);
    }
    return budget;
}

pub fn jsonObjectString(object: std.json.ObjectMap, key: []const u8) ?[]const u8 {
    const value = object.get(key) orelse return null;
    return switch (value) {
        .string => |text| text,
        else => null,
    };
}

pub fn dupeJsonSafeString(allocator: std.mem.Allocator, text: []const u8) ![]u8 {
    if (std.unicode.utf8ValidateSlice(text)) return try allocator.dupe(u8, text);

    var out: std.ArrayListUnmanaged(u8) = .empty;
    errdefer out.deinit(allocator);

    var i: usize = 0;
    while (i < text.len) {
        const seq_len = std.unicode.utf8ByteSequenceLength(text[i]) catch {
            try out.append(allocator, '?');
            i += 1;
            continue;
        };
        if (i + seq_len > text.len) {
            try out.append(allocator, '?');
            break;
        }
        _ = std.unicode.utf8Decode(text[i .. i + seq_len]) catch {
            try out.append(allocator, '?');
            i += 1;
            continue;
        };
        try out.appendSlice(allocator, text[i .. i + seq_len]);
        i += seq_len;
    }

    return try out.toOwnedSlice(allocator);
}

pub fn jsonObjectValue(object: std.json.ObjectMap, key: []const u8) ?std.json.Value {
    return object.get(key);
}

pub fn jsonObjectIndex(object: std.json.ObjectMap, key: []const u8) ?usize {
    const value = object.get(key) orelse return null;
    return switch (value) {
        .integer => |n| if (n >= 0) @intCast(n) else null,
        .float => |n| if (n >= 0 and std.math.floor(n) == n) @intFromFloat(n) else null,
        else => null,
    };
}

pub fn cloneJsonValue(allocator: std.mem.Allocator, value: std.json.Value) !std.json.Value {
    switch (value) {
        .null => return .null,
        .bool => |v| return .{ .bool = v },
        .integer => |v| return .{ .integer = v },
        .float => |v| return .{ .float = v },
        .number_string => |v| return .{ .number_string = try allocator.dupe(u8, v) },
        .string => |v| return .{ .string = try allocator.dupe(u8, v) },
        .array => |arr| {
            var out = std.json.Array.init(allocator);
            errdefer {
                for (out.items) |*item| deinitJsonValue(allocator, item.*);
                out.deinit();
            }
            for (arr.items) |item| {
                try out.append(try cloneJsonValue(allocator, item));
            }
            return .{ .array = out };
        },
        .object => |obj| {
            var out = try std.json.ObjectMap.init(allocator, &.{}, &.{});
            errdefer {
                var it = out.iterator();
                while (it.next()) |entry| {
                    allocator.free(entry.key_ptr.*);
                    deinitJsonValue(allocator, entry.value_ptr.*);
                }
                out.deinit(allocator);
            }
            var it = obj.iterator();
            while (it.next()) |entry| {
                try out.put(allocator, try allocator.dupe(u8, entry.key_ptr.*), try cloneJsonValue(allocator, entry.value_ptr.*));
            }
            return .{ .object = out };
        },
    }
}

pub fn deinitJsonValue(allocator: std.mem.Allocator, value: std.json.Value) void {
    switch (value) {
        .number_string => |v| allocator.free(v),
        .string => |v| allocator.free(v),
        .array => |arr| {
            for (arr.items) |item| deinitJsonValue(allocator, item);
            var owned = arr;
            owned.deinit();
        },
        .object => |obj| {
            var owned = obj;
            var it = owned.iterator();
            while (it.next()) |entry| {
                allocator.free(entry.key_ptr.*);
                deinitJsonValue(allocator, entry.value_ptr.*);
            }
            owned.deinit(allocator);
        },
        else => {},
    }
}

fn putJsonField(allocator: std.mem.Allocator, object: *std.json.ObjectMap, key: []const u8, value: std.json.Value) !void {
    const owned_key = try allocator.dupe(u8, key);
    errdefer allocator.free(owned_key);
    errdefer deinitJsonValue(allocator, value);
    try object.put(allocator, owned_key, value);
}

fn appendJsonValue(allocator: std.mem.Allocator, array: *std.json.Array, value: std.json.Value) !void {
    array.append(value) catch |err| {
        deinitJsonValue(allocator, value);
        return err;
    };
}

pub fn jsonObjectValueClone(allocator: std.mem.Allocator, object: std.json.ObjectMap, key: []const u8) !?std.json.Value {
    const value = jsonObjectValue(object, key) orelse return null;
    return try cloneJsonValue(allocator, value);
}

/// Re-exported from input.zig (formerly PendingMouseEvent).
pub const PendingInputEvent = input.PendingInputEvent;

fn signalExternalWake(context: *anyopaque) void {
    const app: *App = @ptrCast(@alignCast(context));
    app.signalWake();
}

pub const App = struct {
    pub const ScrollbarMetrics = scroll.ScrollbarMetrics;
    pub const HoveredHyperlink = hyperlinks.HoveredHyperlink;

    allocator: std.mem.Allocator,
    config: Config,
    lifecycle: Lifecycle = .{},
    startup_profile: @import("app/startup_profile.zig").Profile = .{},
    lua: ?LuaRuntime = null,
    ghostty: ?GhosttyRuntime = null,
    renderer: ?Backend = null,
    mux: ?Mux = null,
    using_embedded_base_config: bool = false,
    base_config_path: ?[]u8 = null,
    override_config_path: ?[]u8 = null,
    frame_count: usize = 0,
    last_input_activity_ns: i128 = 0,
    cursor_blink_start_ns: i128 = 0,
    last_resize_activity_ns: i128 = 0,
    last_visual_activity_ns: i128 = 0,
    next_audio_cue_ns: ?i128 = null,
    previous_frame_slow: bool = false,
    logged_first_render_update: bool = false,
    cell_width_px: u32 = 8,
    cell_height_px: u32 = 16,
    ui_cell_width_px: u32 = 8,
    ui_cell_height_px: u32 = 16,
    pending_resize: bool = false,
    pending_width: u32 = 0,
    pending_height: u32 = 0,
    pending_renderer_refresh: bool = false,
    cached_sidebar_layout: ?SidebarLayout = null,
    cached_top_bar_layout: ?TopBarLayout = null,
    cached_bottom_bar_layout: ?BottomBarLayout = null,
    cached_bar_layouts_dirty: bool = true,
    /// Set when a split has just been performed; causes tick() to re-layout
    /// all panes on the next frame (safe from the frame callback thread).
    pending_layout_resize: bool = false,
    pending_layout_recreate_render_helpers: bool = false,
    layout_generation: u32 = 1,
    pending_drag_layout_resize: bool = false,
    pending_split_ratio_node: ?*SplitNode = null,
    pending_split_ratio: f32 = 0.5,
    pending_post_split_snap: ?struct {
        node: *SplitNode,
        ratio: f32,
        direction: SplitDirection,
    } = null,
    debug_split_trace_frames: u8 = 0,
    /// The runtime should call sapp_request_quit().
    pending_quit: bool = false,
    pending_window_minimize: bool = false,
    pending_window_toggle_maximize: bool = false,
    hovered_tab_index: ?usize = null,
    hovered_close_tab_index: ?usize = null,
    startup_command: ?[]u8 = null,
    startup_command_delay_frames: usize = 0,
    startup_command_sent: bool = false,
    /// Fractional scroll accumulator — prevents sub-pixel scroll events from
    /// being silently dropped by integer truncation on smooth / touchpad input.
    scroll_accum: f32 = 0,
    pointer_x: f32 = 0,
    pointer_y: f32 = 0,
    pointer_mods: u32 = 0,
    hover_probe_dirty: bool = true,
    hover_probe_defer_until_ns: i128 = 0,
    selection_pane: ?*Pane = null,
    selection_anchor: ?selection.CellPoint = null,
    selection_head: ?selection.CellPoint = null,
    selection_drag_active: bool = false,
    selection_generation: u64 = 0,
    hovered_hyperlink: ?HoveredHyperlink = null,
    copy_mode_active: bool = false,
    copy_mode_epoch: usize = 0,
    find: terminal_find.State = .{},
    find_epoch: usize = 0,
    find_cancelled_session: usize = 0,
    copy_mode_pane: ?*Pane = null,
    copy_mode_history: std.ArrayListUnmanaged(copy_mode.CopyModeLine) = .empty,
    copy_mode_cursor: copy_mode.CopyModePoint = .{},
    copy_mode_anchor: ?copy_mode.CopyModePoint = null,
    copy_mode_matches: std.ArrayListUnmanaged(copy_mode.CopyModeMatch) = .empty,
    copy_mode_match_index: ?usize = null,
    copy_mode_query: []u8 = &.{},
    copy_mode_search: @import("term/search.zig").Search = .{},
    copy_mode_search_pending_jump: ?bool = null,
    copy_mode_snapshot_cols: u16 = 0,
    copy_mode_snapshot_screen: ghostty.TerminalScreen = .primary,
    copy_mode_needs_refresh: bool = false,
    copy_mode_top_row: usize = 0,
    copy_mode_block_selection: bool = false,
    copy_mode_restore_top_row: usize = 0,
    quick_select_active: bool = false,
    quick_select_epoch: usize = 0,
    quick_select_pending_capture: bool = false,
    quick_select_input_active: std.atomic.Value(bool) = std.atomic.Value(bool).init(false),
    quick_select_pane: ?*Pane = null,
    quick_select_action: quick_select.Action = .open,
    quick_select_candidates: std.ArrayListUnmanaged(quick_select.Candidate) = .empty,
    quick_select_prefix: [2]u8 = undefined,
    quick_select_prefix_len: usize = 0,
    quick_select_pending_inputs: [64]quick_select.Input = undefined,
    quick_select_pending_input_len: usize = 0,
    quick_select_layout_generation: u32 = 0,
    floating_pill_selection: ?struct { tab_id: usize, pane_id: usize } = null,
    focus_floating_pill: ?*const fn (*App, FocusDirection) bool = null,
    pending_session_borrowers: session_borrowers.PendingBorrowers = .{},
    /// App-owned session controllers outlive pane views until close replies
    /// settle. Their connections are destroyed only after mux views unbind.
    session_controllers: std.ArrayList(*SessionController) = .empty,
    session_opens: [session_open.max_pending]?*session_open.Pending = @splat(null),
    session_open_count: usize = 0,
    session_spawns: [session_spawn.max_pending]?*session_spawn.Operation = @splat(null),
    session_spawn_count: usize = 0,
    session_transfer: ?@import("app/session_transfer.zig").Operation = null,
    session_layout_suppressed: bool = false,
    session_open_next_id: u64 = 1,
    session_queries: [session_query.max_pending]?*session_query.Pending = @splat(null),
    session_query_count: usize = 0,
    session_query_next_id: u64 = 1,
    session_notices: @import("session/notice.zig").Notices = .{},
    /// Last reported owner handoff; one owner serves every window's domains.
    session_handoff_seen: ?@import("session/client.zig").Client.Handoff = null,
    /// Last takeover state reported to Lua; null forces the next report.
    session_takeover_seen: ?@import("session/takeover.zig").View = null,
    startup_session_target: session_open.StartupTarget = .unbound,
    htp_pending_messages: std.ArrayListUnmanaged(htp.HtpQueuedMessage) = .empty,
    htp_pending_message_head: usize = 0,
    htp_pending_message_bytes: usize = 0,
    htp_codec: HtpCodec,
    command_ipc_server: ?command_ipc.Server = null,
    pane_tags: std.ArrayListUnmanaged(cmd_ipc.PaneTagEntry) = .empty,
    command_mutex: std.Io.Mutex = .init,
    command_ready: std.Io.Condition = .init,
    command_done: std.Io.Condition = .init,
    pending_command: ?*cmd_ipc.PendingCommandRequest = null,
    pending_screenshot: ?*cmd_ipc.PendingCommandRequest = null,
    command_shutting_down: bool = false,
    automation_mutex: std.Io.Mutex = .init,
    automation_changed: std.Io.Condition = .init,
    automation_revision: u64 = 1,
    automation_events: @import("automation_events.zig").Journal = .{},
    automation_shutting_down: bool = false,
    ui_semantic_mutex: std.Io.Mutex = .init,
    ui_semantic_store: ui_semantics.Store = .{},
    leader_visual_active: bool = false,
    leader_visual_expires_at_ns: i128 = 0,
    topbar_cache_visible: bool = false,
    topbar_cache_dirty: bool = true,
    window_focused: bool = true,
    window_maximized: bool = false,
    overlay_keyboard_focused: bool = false,
    /// Input source used when entering a Lua pane.
    keyboard_navigation: bool = false,
    topbar_cache_expires_at_ns: i128 = 0,
    config_watcher: ?*ConfigWatcher = null,
    config_watch_reload_flag: std.atomic.Value(bool) = std.atomic.Value(bool).init(false),
    bottombar_cache_visible: bool = false,
    bottombar_cache_dirty: bool = true,
    bottombar_cache_expires_at_ns: i128 = 0,
    next_idle_render_poll_ns: i128 = 0,
    next_cursor_blink_ns: i128 = 0,
    wake_generation: std.atomic.Value(u32) = std.atomic.Value(u32).init(0),

    action_queue: ActionQueue = .{},

    pub fn hasPendingCommand(self: *App) bool {
        return cmd_ipc.hasPendingCommand(self);
    }

    /// Push any pending event onto the shared ring buffer.  Called from the
    /// event thread.  Returns true on success, false if the queue is full
    /// (event is dropped — better than a crash or a data race).
    pub fn enqueueMouse(self: *App, ev: input.PendingInputEvent) bool {
        if (!self.action_queue.push(ev)) return false;
        const now_ns = io.nanoTimestamp();
        self.last_input_activity_ns = now_ns;
        switch (ev) {
            .key => |key| if (key.action != .release) {
                self.cursor_blink_start_ns = now_ns;
            },
            .char, .paste, .paste_clipboard => self.cursor_blink_start_ns = now_ns,
            else => {},
        }
        self.last_visual_activity_ns = now_ns;
        input.signalWake(self);
        return true;
    }

    /// Convenience wrapper for key-down events: enqueues a .key variant.
    /// Called from the event thread.
    pub fn enqueueKey(self: *App, key: ghostty.Key, mods: u32, action: ghostty.KeyAction, altgr: bool) bool {
        return self.enqueueMouse(.{ .key = .{ .key = key, .mods = mods, .action = action, .altgr = altgr } });
    }

    /// Convenience wrapper for char events: enqueues a .char variant.
    /// `bytes` must be a valid UTF-8 slice of at most 4 bytes.
    /// Called from the event thread.
    pub fn enqueueChar(self: *App, bytes: []const u8) bool {
        if (bytes.len == 0 or bytes.len > 4) return false;
        var ev: input.PendingInputEvent = .{ .char = .{ .bytes = @splat(0), .len = @intCast(bytes.len) } };
        fastmem.copy(u8, ev.char.bytes[0..bytes.len], bytes);
        return self.enqueueMouse(ev);
    }

    /// Takes ownership of encoded paths, releasing them if the input queue is full.
    pub fn enqueueFileDrop(self: *App, paths: []u8, x: f32, y: f32) bool {
        var ev: input.PendingInputEvent = .{ .file_drop = .{ .paths = paths, .x = x, .y = y } };
        if (!self.enqueueMouse(ev)) {
            input.deinitPendingInputEvent(self.allocator, &ev);
            return false;
        }
        return true;
    }

    pub fn fireFileDrop(self: *App, paths: []const []const u8, pane_id: usize, x: f32, y: f32, text: []const u8) lua_mod.FileDropAction {
        if (self.lua) |*lua| return lua.fireOnFileDrop(paths, pane_id, x, y, text);
        return .default;
    }

    pub fn currentAutomationRevision(self: *App) u64 {
        self.automation_mutex.lockUncancelable(io.get());
        defer self.automation_mutex.unlock(io.get());
        return self.automation_revision;
    }

    pub fn markAutomationChanged(self: *App) void {
        self.automation_mutex.lockUncancelable(io.get());
        defer self.automation_mutex.unlock(io.get());
        if (self.automation_shutting_down) return;
        if (self.automation_revision < std.math.maxInt(i64)) self.automation_revision += 1;
        self.automation_changed.broadcast(io.get());
    }

    pub fn waitForAutomationRevision(self: *App, revision: u64, timeout_ms: u64) AutomationWaitResult {
        self.automation_mutex.lockUncancelable(io.get());
        defer self.automation_mutex.unlock(io.get());

        if (self.automation_revision > revision) return .changed;
        if (self.automation_shutting_down) return .shutting_down;
        if (timeout_ms == 0) return .timeout;

        const timeout_ns = timeout_ms *| std.time.ns_per_ms;
        const deadline = io.nanoTimestamp() + @as(i128, @intCast(timeout_ns));
        while (self.automation_revision <= revision and !self.automation_shutting_down) {
            const now = io.nanoTimestamp();
            if (now >= deadline) return .timeout;
            const remaining: u64 = @intCast(deadline - now);
            io.waitTimeout(&self.automation_changed, &self.automation_mutex, remaining) catch return .timeout;
        }
        return if (self.automation_shutting_down) .shutting_down else .changed;
    }

    pub fn beginUiSemanticFrame(self: *App) void {
        self.ui_semantic_mutex.lockUncancelable(io.get());
        defer self.ui_semantic_mutex.unlock(io.get());
        self.ui_semantic_store.begin();
    }

    pub fn appendUiSemanticNode(self: *App, surface: ui_semantics.Surface, role: ui_semantics.Role, clickable: bool, id: []const u8, label: []const u8, bounds: ui_semantics.Bounds) void {
        self.ui_semantic_mutex.lockUncancelable(io.get());
        defer self.ui_semantic_mutex.unlock(io.get());
        self.ui_semantic_store.append(surface, role, clickable, id, label, bounds);
    }

    pub fn publishUiSemanticFrame(self: *App) void {
        self.ui_semantic_mutex.lockUncancelable(io.get());
        const changed = self.ui_semantic_store.publish();
        self.ui_semantic_mutex.unlock(io.get());
        if (changed) self.markAutomationChanged();
    }

    pub fn invalidateUiSemanticFrame(self: *App) void {
        self.ui_semantic_mutex.lockUncancelable(io.get());
        const changed = self.ui_semantic_store.invalidate();
        self.ui_semantic_mutex.unlock(io.get());
        if (changed) self.markAutomationChanged();
    }

    pub fn currentPaneIdValue(self: *App) usize {
        const pane = self.activePane() orelse return 0;
        return pane.id;
    }

    pub fn currentWorkspaceIdValue(self: *App) ?usize {
        const workspace = self.activeWorkspace() orelse return null;
        return workspace.id;
    }

    pub fn domainValue(self: *App, name: []const u8) !std.json.Value {
        var object = try std.json.ObjectMap.init(self.allocator, &.{}, &.{});
        errdefer deinitJsonValue(self.allocator, .{ .object = object });

        try object.put(self.allocator, try self.allocator.dupe(u8, "name"), .{ .string = try dupeJsonSafeString(self.allocator, name) });
        try object.put(self.allocator, try self.allocator.dupe(u8, "is_active"), .{ .bool = if (self.activePane()) |pane| std.mem.eql(u8, pane.domainName(), name) else false });
        try object.put(self.allocator, try self.allocator.dupe(u8, "is_default"), .{ .bool = if (self.config.defaultDomainName()) |default_name| std.mem.eql(u8, default_name, name) else false });

        if (self.config.domainByName(name)) |domain| {
            if (domain.shell) |shell| try object.put(self.allocator, try self.allocator.dupe(u8, "shell"), .{ .string = try dupeJsonSafeString(self.allocator, shell) });
            if (domain.default_cwd) |cwd| try object.put(self.allocator, try self.allocator.dupe(u8, "default_cwd"), .{ .string = try dupeJsonSafeString(self.allocator, cwd) });
        }

        return .{ .object = object };
    }

    pub fn currentDomainValue(self: *App) !?std.json.Value {
        const pane = self.activePane() orelse return null;
        if (pane.domainName().len == 0) return null;
        return try self.domainValue(pane.domainName());
    }

    pub fn paneFrameValue(self: *App, pane: *Pane) !std.json.Value {
        var object = try std.json.ObjectMap.init(self.allocator, &.{}, &.{});
        errdefer deinitJsonValue(self.allocator, .{ .object = object });
        try object.put(self.allocator, try self.allocator.dupe(u8, "x"), .{ .integer = @intCast(pane.x_px) });
        try object.put(self.allocator, try self.allocator.dupe(u8, "y"), .{ .integer = @intCast(pane.y_px) });
        try object.put(self.allocator, try self.allocator.dupe(u8, "width"), .{ .integer = @intCast(pane.width_px) });
        try object.put(self.allocator, try self.allocator.dupe(u8, "height"), .{ .integer = @intCast(pane.height_px) });
        return .{ .object = object };
    }

    pub fn paneSizeValue(self: *App, pane: *Pane) !std.json.Value {
        var object = try std.json.ObjectMap.init(self.allocator, &.{}, &.{});
        errdefer deinitJsonValue(self.allocator, .{ .object = object });
        try object.put(self.allocator, try self.allocator.dupe(u8, "rows"), .{ .integer = @intCast(pane.rows) });
        try object.put(self.allocator, try self.allocator.dupe(u8, "cols"), .{ .integer = @intCast(pane.cols) });
        try object.put(self.allocator, try self.allocator.dupe(u8, "width"), .{ .integer = @intCast(pane.width_px) });
        try object.put(self.allocator, try self.allocator.dupe(u8, "height"), .{ .integer = @intCast(pane.height_px) });
        return .{ .object = object };
    }

    pub fn snapshotPane(self: *App, pane_id: usize) !?std.json.Value {
        const pane = self.findPaneById(pane_id) orelse return null;
        var object = try std.json.ObjectMap.init(self.allocator, &.{}, &.{});
        errdefer deinitJsonValue(self.allocator, .{ .object = object });

        try object.put(self.allocator, try self.allocator.dupe(u8, "id"), .{ .integer = @intCast(pane_id) });
        try putJsonField(self.allocator, &object, "kind", .{ .string = try self.allocator.dupe(u8, if (pane.asLua() != null) "lua" else "terminal") });
        if (pane.asLua()) |surface| {
            if (surface.descriptor_json) |text| {
                const parsed = try std.json.parseFromSlice(std.json.Value, self.allocator, text, .{});
                defer parsed.deinit();
                if (parsed.value == .object) {
                    inline for (.{ "module", "args" }) |field| if (parsed.value.object.get(field)) |value| {
                        try putJsonField(self.allocator, &object, field, try cloneJsonValue(self.allocator, value));
                    };
                }
            }
        }
        try object.put(self.allocator, try self.allocator.dupe(u8, "pid"), .{ .integer = @intCast(if (pane.asTerminalConst()) |term| term.childPid() else 0) });
        try object.put(self.allocator, try self.allocator.dupe(u8, "domain"), .{ .string = try dupeJsonSafeString(self.allocator, pane.domainName()) });
        try object.put(self.allocator, try self.allocator.dupe(u8, "cwd"), .{ .string = try dupeJsonSafeString(self.allocator, pane.cwd) });
        try object.put(self.allocator, try self.allocator.dupe(u8, "title"), .{ .string = try dupeJsonSafeString(self.allocator, pane.title) });
        try object.put(self.allocator, try self.allocator.dupe(u8, "foreground_process"), .{ .string = try dupeJsonSafeString(self.allocator, pane.foreground_process orelse "") });
        try object.put(self.allocator, try self.allocator.dupe(u8, "tags"), try cmd_ipc.getPaneTags(self, pane_id));
        try object.put(self.allocator, try self.allocator.dupe(u8, "is_focused"), .{ .bool = self.currentPaneIdValue() == pane_id });
        try object.put(self.allocator, try self.allocator.dupe(u8, "is_hidden"), .{ .bool = pane.is_hidden });
        if (self.mux) |*mux| if (mux.paneEdge(pane)) |edge| try putJsonField(self.allocator, &object, "edge", .{ .string = try self.allocator.dupe(u8, @tagName(edge)) });
        if (self.mux) |*mux| if (mux.paneDock(pane)) |location| {
            var dock = try std.json.ObjectMap.init(self.allocator, &.{}, &.{});
            errdefer deinitJsonValue(self.allocator, .{ .object = dock });
            try putJsonField(self.allocator, &dock, "edge", .{ .string = try self.allocator.dupe(u8, @tagName(location.edge)) });
            try putJsonField(self.allocator, &dock, "scope", .{ .string = try self.allocator.dupe(u8, @tagName(location.scope)) });
            if (location.workspace) |ws| try putJsonField(self.allocator, &dock, "workspace_id", .{ .integer = @intCast(ws.id) });
            try putJsonField(self.allocator, &dock, "ratio", .{ .float = location.ratio });
            try putJsonField(self.allocator, &object, "dock", .{ .object = dock });
        };
        try object.put(self.allocator, try self.allocator.dupe(u8, "is_floating"), .{ .bool = pane.is_floating });
        try object.put(self.allocator, try self.allocator.dupe(u8, "is_minimized"), .{ .bool = pane.floating_minimized });
        try object.put(self.allocator, try self.allocator.dupe(u8, "is_maximized"), .{ .bool = if (self.mux) |*mux| mux.paneIsMaximized(pane) else false });
        try object.put(self.allocator, try self.allocator.dupe(u8, "frame"), try self.paneFrameValue(pane));
        try object.put(self.allocator, try self.allocator.dupe(u8, "size"), try self.paneSizeValue(pane));
        return .{ .object = object };
    }

    pub fn snapshotPaneValue(self: *App, pane_id: usize) !?std.json.Value {
        if (pane_id == 0) return self.currentPaneValue();
        return try self.snapshotPane(pane_id);
    }

    pub fn currentPaneValue(self: *App) !?std.json.Value {
        const pane = self.activePane() orelse return null;
        return try self.snapshotPane(pane.id);
    }

    pub fn paneTextValue(self: *App, pane_id: usize) !std.json.Value {
        if (if (pane_id == 0) self.activePane() else self.findPaneById(pane_id)) |pane| {
            if (!pane.isTerminal()) return error.NotATerminal;
        }
        const buf = try self.allocator.alloc(u8, 256 * 1024);
        defer self.allocator.free(buf);
        const text = self.getPaneText(pane_id, buf);
        return .{ .string = try self.allocator.dupe(u8, text) };
    }

    fn screenLineValue(self: *App, row: usize, text: []const u8) !std.json.Value {
        var line = try std.json.ObjectMap.init(self.allocator, &.{}, &.{});
        errdefer deinitJsonValue(self.allocator, .{ .object = line });
        try putJsonField(self.allocator, &line, "row", .{ .integer = @intCast(row) });
        try putJsonField(self.allocator, &line, "text", .{ .string = try dupeJsonSafeString(self.allocator, text) });
        return .{ .object = line };
    }

    fn screenLinesValue(self: *App, runtime: *GhosttyRuntime, term: *TerminalPane, rows: u16, cols: u16) !std.json.Value {
        var lines = std.json.Array.init(self.allocator);
        errdefer deinitJsonValue(self.allocator, .{ .array = lines });
        const row_buffer = try self.allocator.alloc(u8, @max(@as(usize, cols) * 64, 1));
        defer self.allocator.free(row_buffer);

        var iterator_index: usize = 0;
        while (iterator_index < rows and runtime.nextRow(term.row_iterator)) : (iterator_index += 1) {
            if (!runtime.populateRowCells(term.row_iterator, &term.row_cells)) break;
            var row_len: usize = 0;
            while (runtime.nextCell(term.row_cells)) {
                text_helpers.appendCellText(runtime, term.row_cells, row_buffer, &row_len);
            }
            while (row_len > 0 and row_buffer[row_len - 1] == ' ') row_len -= 1;
            const visual_row = viewportIteratorRowIndex(iterator_index, rows) orelse continue;
            try appendJsonValue(self.allocator, &lines, try self.screenLineValue(visual_row, row_buffer[0..row_len]));
        }

        if (builtin.os.tag == .linux) {
            std.mem.reverse(std.json.Value, lines.items);
        }
        return .{ .array = lines };
    }

    fn cursorPositionValue(self: *App, row: u16, col: u16) !std.json.Value {
        var point = try std.json.ObjectMap.init(self.allocator, &.{}, &.{});
        errdefer deinitJsonValue(self.allocator, .{ .object = point });
        try putJsonField(self.allocator, &point, "row", .{ .integer = row });
        try putJsonField(self.allocator, &point, "col", .{ .integer = col });
        return .{ .object = point };
    }

    fn screenCursorValue(self: *App, runtime: *GhosttyRuntime, term: *const TerminalPane) !std.json.Value {
        var cursor = try std.json.ObjectMap.init(self.allocator, &.{}, &.{});
        errdefer deinitJsonValue(self.allocator, .{ .object = cursor });
        if (runtime.cursorPos(term.render_state)) |position| {
            try putJsonField(self.allocator, &cursor, "position", try self.cursorPositionValue(position.y, position.x));
        } else {
            try putJsonField(self.allocator, &cursor, "position", .null);
        }
        try putJsonField(self.allocator, &cursor, "visible", .{ .bool = runtime.cursorVisible(term.render_state) });
        try putJsonField(self.allocator, &cursor, "blinking", .{ .bool = runtime.cursorBlinking(term.render_state) });
        try putJsonField(self.allocator, &cursor, "password_input", .{ .bool = runtime.cursorPasswordInput(term.render_state) });
        try putJsonField(self.allocator, &cursor, "wide_tail", .{ .bool = runtime.cursorWideTail(term.render_state) });
        try putJsonField(self.allocator, &cursor, "style", .{ .string = try self.allocator.dupe(u8, @tagName(runtime.cursorVisualStyle(term.render_state))) });
        return .{ .object = cursor };
    }

    pub fn paneScreenValue(self: *App, pane_id: usize) !?std.json.Value {
        const runtime = if (self.ghostty) |*value| value else return null;
        const pane = if (pane_id == 0) self.activePane() orelse return null else self.findPaneById(pane_id) orelse return null;
        const term = pane.asTerminal() orelse return error.NotATerminal;
        if (!term.renderHelpersReady()) return null;

        const rows = runtime.renderStateRows(term.render_state) orelse pane.rows;
        const cols = runtime.renderStateCols(term.render_state) orelse pane.cols;
        if (!runtime.populateRowIterator(term.render_state, &term.row_iterator)) return null;

        var screen = try std.json.ObjectMap.init(self.allocator, &.{}, &.{});
        errdefer deinitJsonValue(self.allocator, .{ .object = screen });
        try putJsonField(self.allocator, &screen, "revision", .{ .integer = @intCast(self.currentAutomationRevision()) });
        try putJsonField(self.allocator, &screen, "pane_id", .{ .integer = @intCast(pane.id) });
        try putJsonField(self.allocator, &screen, "rows", .{ .integer = rows });
        try putJsonField(self.allocator, &screen, "cols", .{ .integer = cols });
        try putJsonField(self.allocator, &screen, "coordinate_base", .{ .integer = 0 });
        try putJsonField(self.allocator, &screen, "active_screen", .{ .string = try self.allocator.dupe(u8, if (term.active_screen == @backingInt(ghostty.TerminalScreen.alternate)) "alternate" else "primary") });
        try putJsonField(self.allocator, &screen, "cursor", try self.screenCursorValue(runtime, term));
        try putJsonField(self.allocator, &screen, "lines", try self.screenLinesValue(runtime, term, rows, cols));
        return .{ .object = screen };
    }

    fn uiBoundsValue(self: *App, bounds_value: ui_semantics.Bounds) !std.json.Value {
        var bounds = try std.json.ObjectMap.init(self.allocator, &.{}, &.{});
        errdefer deinitJsonValue(self.allocator, .{ .object = bounds });
        try putJsonField(self.allocator, &bounds, "x", .{ .float = bounds_value.x });
        try putJsonField(self.allocator, &bounds, "y", .{ .float = bounds_value.y });
        try putJsonField(self.allocator, &bounds, "width", .{ .float = bounds_value.width });
        try putJsonField(self.allocator, &bounds, "height", .{ .float = bounds_value.height });
        return .{ .object = bounds };
    }

    fn uiActionsValue(self: *App, clickable: bool) !std.json.Value {
        var actions = std.json.Array.init(self.allocator);
        errdefer deinitJsonValue(self.allocator, .{ .array = actions });
        if (clickable) try appendJsonValue(self.allocator, &actions, .{ .string = try self.allocator.dupe(u8, "click") });
        return .{ .array = actions };
    }

    fn uiNodeValue(self: *App, node: *const ui_semantics.Node) !std.json.Value {
        var value = try std.json.ObjectMap.init(self.allocator, &.{}, &.{});
        errdefer deinitJsonValue(self.allocator, .{ .object = value });
        try putJsonField(self.allocator, &value, "id", .{ .string = try self.allocator.dupe(u8, node.id()) });
        try putJsonField(self.allocator, &value, "name", .{ .string = try self.allocator.dupe(u8, node.label()) });
        try putJsonField(self.allocator, &value, "surface", .{ .string = try self.allocator.dupe(u8, @tagName(node.surface)) });
        try putJsonField(self.allocator, &value, "role", .{ .string = try self.allocator.dupe(u8, @tagName(node.role)) });
        try putJsonField(self.allocator, &value, "bounds", try self.uiBoundsValue(node.bounds));
        try putJsonField(self.allocator, &value, "actions", try self.uiActionsValue(node.clickable));
        return .{ .object = value };
    }

    fn uiNodeArrayValue(self: *App, snapshot: *const ui_semantics.Snapshot) !std.json.Value {
        var nodes = std.json.Array.init(self.allocator);
        errdefer deinitJsonValue(self.allocator, .{ .array = nodes });
        for (snapshot.nodes[0..snapshot.len]) |*node| {
            try appendJsonValue(self.allocator, &nodes, try self.uiNodeValue(node));
        }
        return .{ .array = nodes };
    }

    pub fn uiNodesValue(self: *App) !std.json.Value {
        self.ui_semantic_mutex.lockUncancelable(io.get());
        defer self.ui_semantic_mutex.unlock(io.get());
        const snapshot = &self.ui_semantic_store.published;
        var result = try std.json.ObjectMap.init(self.allocator, &.{}, &.{});
        errdefer deinitJsonValue(self.allocator, .{ .object = result });
        try putJsonField(self.allocator, &result, "revision", .{ .integer = @intCast(self.currentAutomationRevision()) });
        try putJsonField(self.allocator, &result, "generation", .{ .integer = @intCast(snapshot.generation) });
        try putJsonField(self.allocator, &result, "valid", .{ .bool = snapshot.valid });
        try putJsonField(self.allocator, &result, "truncated", .{ .bool = snapshot.truncated });
        try putJsonField(self.allocator, &result, "nodes", try self.uiNodeArrayValue(snapshot));
        return .{ .object = result };
    }

    pub fn clickUiNode(self: *App, id: []const u8, surface_filter: ?ui_semantics.Surface, generation: ?u64) UiClickResult {
        self.ui_semantic_mutex.lockUncancelable(io.get());
        const snapshot = &self.ui_semantic_store.published;
        var result: UiClickResult = .unknown;
        var matched_surface: ?ui_semantics.Surface = null;
        var matched_clickable = false;
        if (!snapshot.valid) {
            result = .unavailable;
        }
        if (result == .unknown) {
            if (generation) |expected| {
                if (snapshot.generation != expected) result = .stale;
            }
        }

        if (result == .unknown) {
            for (snapshot.nodes[0..snapshot.len]) |*node| {
                if (!std.mem.eql(u8, node.id(), id)) continue;
                if (surface_filter) |surface| {
                    if (node.surface != surface) continue;
                }
                if (matched_surface != null and matched_surface.? != node.surface) {
                    result = .ambiguous;
                    break;
                }
                matched_surface = node.surface;
                matched_clickable = matched_clickable or node.clickable;
            }
            if (result == .unknown and matched_surface != null) result = if (matched_clickable) .clicked else .not_actionable;
        }
        self.ui_semantic_mutex.unlock(io.get());

        if (result != .clicked) return result;
        const surface = matched_surface.?;

        switch (surface) {
            .topbar => self.emitLuaBuiltInEvent("topbar:click", .{ .topbar_node = .{ .id = id } }),
            .bottombar => self.emitLuaBuiltInEvent("bottombar:click", .{ .bottombar_node = .{ .id = id } }),
            .sidebar => self.emitLuaBuiltInEvent("sidebar:click", .{ .sidebar_node = .{ .id = id } }),
            .overlay => self.emitLuaBuiltInEvent("overlay:click", .{ .overlay_node = .{ .id = id } }),
        }
        self.markAutomationChanged();
        return .clicked;
    }

    pub fn snapshotTab(self: *App, tab: *Tab, index: usize) !std.json.Value {
        var panes = std.json.Array.init(self.allocator);
        errdefer deinitJsonValue(self.allocator, .{ .array = panes });
        for (tab.panes.items) |pane| {
            const pane_value = try self.snapshotPane(pane.id);
            if (pane_value) |value| try panes.append(value);
        }

        var object = try std.json.ObjectMap.init(self.allocator, &.{}, &.{});
        errdefer deinitJsonValue(self.allocator, .{ .object = object });
        const active_pane = tab.activePane();
        const pane_value = if (active_pane) |pane| try self.snapshotPane(pane.id) else null;
        try object.put(self.allocator, try self.allocator.dupe(u8, "id"), .{ .integer = @intCast(tab.id) });
        try object.put(self.allocator, try self.allocator.dupe(u8, "title"), .{ .string = try dupeJsonSafeString(self.allocator, if (active_pane) |pane| pane.title else "") });
        try object.put(self.allocator, try self.allocator.dupe(u8, "index"), .{ .integer = @intCast(index + 1) });
        try object.put(self.allocator, try self.allocator.dupe(u8, "is_active"), .{ .bool = if (self.activeTab()) |active| active == tab else false });
        try object.put(self.allocator, try self.allocator.dupe(u8, "panes"), .{ .array = panes });
        if (pane_value) |value| {
            try object.put(self.allocator, try self.allocator.dupe(u8, "pane"), value);
        } else {
            try object.put(self.allocator, try self.allocator.dupe(u8, "pane"), .null);
        }
        return .{ .object = object };
    }

    pub fn snapshotTabValue(self: *App, tab_id: ?usize) !?std.json.Value {
        const id = tab_id orelse return self.currentTabValue();
        const workspace = self.activeWorkspace() orelse return null;
        for (workspace.tabs.items, 0..) |tab, index| {
            if (tab.id == id) return try self.snapshotTab(tab, index);
        }
        return null;
    }

    pub fn currentTabValue(self: *App) !?std.json.Value {
        const workspace = self.activeWorkspace() orelse return null;
        const tab = self.activeTab() orelse return null;
        for (workspace.tabs.items, 0..) |candidate, index| {
            if (candidate == tab) return try self.snapshotTab(candidate, index);
        }
        return null;
    }

    pub fn tabsValue(self: *App) !std.json.Value {
        var array = std.json.Array.init(self.allocator);
        errdefer deinitJsonValue(self.allocator, .{ .array = array });
        const workspace = self.activeWorkspace() orelse return .{ .array = array };
        for (workspace.tabs.items, 0..) |tab, index| try array.append(try self.snapshotTab(tab, index));
        return .{ .array = array };
    }

    /// Narrowed scopes add the docks shown there: global docks and the
    /// owning workspace's docks.
    pub fn panesValue(self: *App, query: command_mod.Args(.get_panes)) !std.json.Value {
        var array = std.json.Array.init(self.allocator);
        errdefer deinitJsonValue(self.allocator, .{ .array = array });
        const mux = if (self.mux) |*m| m else return .{ .array = array };

        const Scope = enum { all, workspace, tab };
        const scope: Scope = if (query.tab != null)
            .tab
        else if (query.scope) |name|
            std.meta.stringToEnum(Scope, name) orelse .all
        else if (query.workspace != null)
            .workspace
        else
            .all;

        if (scope == .all) {
            var panes = mux.paneIterator();
            while (panes.next()) |pane| try self.appendTaggedPane(&array, pane, query.tag);
            return .{ .array = array };
        }

        var workspace: *Workspace = undefined;
        var tab: ?*Tab = null;
        if (query.tab) |tab_id| {
            tab = for (mux.workspaces.items) |ws| {
                if (for (ws.tabs.items) |candidate| {
                    if (candidate.id == tab_id) break candidate;
                } else null) |found| {
                    workspace = ws;
                    break found;
                }
            } else return error.TabNotFound;
        } else {
            workspace = if (query.workspace) |ws_id| for (mux.workspaces.items) |ws| {
                if (ws.id == ws_id) break ws;
            } else return error.WorkspaceNotFound else mux.activeWorkspace() orelse return .{ .array = array };
            if (scope == .tab) tab = workspace.activeTab() orelse return .{ .array = array };
        }

        if (tab) |t| {
            var panes = t.paneIterator();
            while (panes.next()) |pane| try self.appendTaggedPane(&array, pane, query.tag);
            var docks = workspace.docks.iterator();
            while (docks.next()) |pane| try self.appendTaggedPane(&array, pane, query.tag);
        } else {
            var panes = workspace.paneIterator();
            while (panes.next()) |pane| try self.appendTaggedPane(&array, pane, query.tag);
        }
        var global = mux.global_docks.iterator();
        while (global.next()) |pane| try self.appendTaggedPane(&array, pane, query.tag);
        return .{ .array = array };
    }

    fn appendTaggedPane(self: *App, array: *std.json.Array, pane: *Pane, wanted_tag: ?[]const u8) !void {
        if (wanted_tag) |tag| {
            const entry = cmd_ipc.findPaneTagEntry(self, pane.id) orelse return;
            if (!entry.tags.contains(tag)) return;
        }
        if (try self.snapshotPane(pane.id)) |value| try array.append(value);
    }

    pub fn snapshotWorkspace(self: *App, workspace: *Workspace, index: usize) !std.json.Value {
        var object = try std.json.ObjectMap.init(self.allocator, &.{}, &.{});
        errdefer deinitJsonValue(self.allocator, .{ .object = object });
        try object.put(self.allocator, try self.allocator.dupe(u8, "id"), .{ .integer = @intCast(workspace.id) });
        try object.put(self.allocator, try self.allocator.dupe(u8, "index"), .{ .integer = @intCast(index + 1) });
        try object.put(self.allocator, try self.allocator.dupe(u8, "name"), .{ .string = try self.allocator.dupe(u8, workspace.title()) });
        try object.put(self.allocator, try self.allocator.dupe(u8, "session_id"), if (workspace.session_controller) |controller|
            .{ .string = try self.allocator.dupe(u8, controller.session_id) }
        else
            .null);
        try object.put(self.allocator, try self.allocator.dupe(u8, "session_host"), if (workspace.session_controller) |controller|
            if (controller.host.len > 0) .{ .string = try self.allocator.dupe(u8, controller.host) } else .null
        else
            .null);
        try object.put(self.allocator, try self.allocator.dupe(u8, "session_state"), if (workspace.session_controller) |controller|
            .{ .string = try self.allocator.dupe(u8, controller.stateName()) }
        else
            .null);
        if (workspace.activeTab()) |tab| {
            if (tab.activePane()) |pane| {
                try object.put(self.allocator, try self.allocator.dupe(u8, "domain"), .{ .string = try dupeJsonSafeString(self.allocator, pane.domainName()) });
            } else {
                try object.put(self.allocator, try self.allocator.dupe(u8, "domain"), .null);
            }
        } else {
            try object.put(self.allocator, try self.allocator.dupe(u8, "domain"), .null);
        }
        try object.put(self.allocator, try self.allocator.dupe(u8, "is_active"), .{ .bool = if (self.activeWorkspace()) |active| active == workspace else false });
        return .{ .object = object };
    }

    pub fn snapshotWorkspaceValue(self: *App, workspace_id: ?usize) !?std.json.Value {
        const id = workspace_id orelse return self.currentWorkspaceValue();
        if (self.mux) |*mux| {
            for (mux.workspaces.items, 0..) |workspace, index| {
                if (workspace.id == id) return try self.snapshotWorkspace(workspace, index);
            }
        }
        return null;
    }

    pub fn currentWorkspaceValue(self: *App) !?std.json.Value {
        if (self.mux) |*mux| {
            const workspace = mux.activeWorkspace() orelse return null;
            return try self.snapshotWorkspace(workspace, mux.activeWorkspaceIndex());
        }
        return null;
    }

    pub fn workspacesValue(self: *App) !std.json.Value {
        var array = std.json.Array.init(self.allocator);
        errdefer deinitJsonValue(self.allocator, .{ .array = array });
        if (self.mux) |*mux| {
            for (mux.workspaces.items, 0..) |workspace, index| {
                try array.append(try self.snapshotWorkspace(workspace, index));
            }
        }
        return .{ .array = array };
    }

    pub fn muxTreeValue(self: *App) !std.json.Value {
        var array = std.json.Array.init(self.allocator);
        errdefer deinitJsonValue(self.allocator, .{ .array = array });
        if (self.mux) |*mux| {
            for (mux.workspaces.items, 0..) |workspace, workspace_index| {
                const workspace_value = try self.snapshotWorkspace(workspace, workspace_index);
                errdefer deinitJsonValue(self.allocator, workspace_value);
                var workspace_object = workspace_value.object;
                var tabs = std.json.Array.init(self.allocator);
                var tabs_owned_by_workspace = false;
                defer if (!tabs_owned_by_workspace) deinitJsonValue(self.allocator, .{ .array = tabs });
                for (workspace.tabs.items, 0..) |tab, tab_index| {
                    try tabs.append(try self.snapshotTab(tab, tab_index));
                }
                try workspace_object.put(self.allocator, try self.allocator.dupe(u8, "tabs"), .{ .array = tabs });
                tabs_owned_by_workspace = true;
                try array.append(.{ .object = workspace_object });
            }
        }
        return .{ .array = array };
    }

    pub fn init(allocator: std.mem.Allocator) App {
        return .{
            .allocator = allocator,
            .config = Config.init(allocator),
            .htp_codec = HtpCodec.init(allocator),
            .cursor_blink_start_ns = io.nanoTimestamp(),
        };
    }

    pub fn shutdownRuntime(self: *App) void {
        self.automation_events.stop();
        if (!self.lifecycle.beginRuntimeShutdown()) return;
        defer self.lifecycle.finishRuntimeShutdown();
        std.log.info("App.shutdownRuntime begin", .{});

        self.automation_mutex.lockUncancelable(io.get());
        self.automation_shutting_down = true;
        self.automation_changed.broadcast(io.get());
        self.automation_mutex.unlock(io.get());

        std.log.info("App.shutdownRuntime pending commands", .{});
        cmd_ipc.shutdownPendingCommands(self);
        if (self.command_ipc_server) |*server| {
            std.log.info("App.shutdownRuntime command-ipc stop", .{});
            server.deinit();
            self.command_ipc_server = null;
        }

        if (self.renderer) |*renderer| {
            std.log.info("App.shutdownRuntime renderer.deinit", .{});
            renderer.deinit();
            self.renderer = null;
        }

        @import("app/session_transfer.zig").shutdown(self);
        session_spawn.flushLayouts(self, session_spawn.shutdown_flush_ns);
        if (self.ghostty) |*runtime| {
            if (self.mux) |*mux| {
                std.log.info("App.shutdownRuntime mux.deinit", .{});
                mux.deinit(runtime);
                self.mux = null;
            }
            runtime.deinit();
            self.ghostty = null;
        }

        session_spawn.shutdown(self);
        mux_ops.deinitSessionControllers(self);
        session_open.shutdown(self);
        session_query.shutdown(self);

        std.log.info("App.shutdownRuntime agent_mux.shutdown", .{});
        @import("pty/agent_mux.zig").shutdown();

        // Lua-pane unmount hooks may have queued actions during mux teardown.
        // Release owned payloads/references while their runtime still exists.
        input.deinitInputQueue(self);
        if (self.lua) |*lua| {
            std.log.info("App.shutdownRuntime lua.deinit", .{});
            lua.deinit();
            self.lua = null;
        }

        std.log.info("App.shutdownRuntime done", .{});
    }

    pub fn deinit(self: *App) void {
        if (self.lifecycle.isDeinitialized()) return;
        std.log.info("App.deinit begin", .{});

        input.deinitInputQueue(self);
        self.shutdownRuntime();
        self.lifecycle.finishDeinit();
        copy_mode.deinitCopyModeState(self);
        self.find.deinit(self.allocator);
        quick_select.deinit(self);

        for (self.htp_pending_messages.items[self.htp_pending_message_head..]) |message| {
            self.allocator.free(message.payload);
            self.allocator.free(message.received_cwd);
        }
        self.htp_pending_messages.deinit(self.allocator);
        self.htp_codec.deinit();
        cmd_ipc.deinitPaneTags(self);

        if (self.base_config_path) |path| {
            self.allocator.free(path);
            self.base_config_path = null;
        }
        if (self.override_config_path) |path| {
            self.allocator.free(path);
            self.override_config_path = null;
        }
        if (self.startup_command) |cmd| {
            self.allocator.free(cmd);
            self.startup_command = null;
        }
        if (self.config_watcher) |w| {
            w.destroy(self.allocator);
            self.config_watcher = null;
        }
        self.config.deinit();
        std.log.info("App.deinit done", .{});
    }

    pub fn configureAutomation(self: *App, startup_command: ?[]const u8, startup_command_delay_frames: usize) !void {
        if (startup_command) |cmd| {
            if (self.startup_command) |owned| self.allocator.free(owned);
            self.startup_command = try self.allocator.dupe(u8, cmd);
            self.startup_command_delay_frames = startup_command_delay_frames;
            self.startup_command_sent = false;
        }
    }

    fn initTerminalRuntime(self: *App) !*GhosttyRuntime {
        // Pane callbacks retain this address; initialize in its final owner.
        self.ghostty = try GhosttyRuntime.init(self.allocator, null);
        const runtime = &self.ghostty.?;
        _ = runtime.setSysUserdata(null);
        _ = runtime.setSysDecodePng(hollow_decode_png);
        return runtime;
    }

    pub fn bootstrap(self: *App, config_override: ?[]const u8) !void {
        const config_paths = try self.resolveConfigPaths(config_override);
        self.using_embedded_base_config = config_paths.use_embedded_base;
        self.base_config_path = config_paths.base;
        self.override_config_path = config_paths.override;

        {
            const config_user_path = try platform.defaultConfigPath(self.allocator);
            defer self.allocator.free(config_user_path);
            if (std.fs.path.dirname(config_user_path)) |config_dir| {
                std.Io.Dir.cwd().createDirPath(io.get(), config_dir) catch |err| {
                    std.log.warn("could not create config dir for LuaLS types: {s}", .{@errorName(err)});
                };
                if (std.Io.Dir.cwd().openDir(io.get(), config_dir, .{})) |captured| {
                    var dir = captured;
                    defer dir.close(io.get());
                    _ = installTypes(dir, embedded_types) catch |err| blk: {
                        std.log.warn("failed to write LuaLS types: {s}", .{@errorName(err)});
                        break :blk false;
                    };
                } else |err| {
                    std.log.warn("could not open config dir for LuaLS types: {s}", .{@errorName(err)});
                }
            }
        }

        self.startup_profile.mark("config_paths_and_types");
        self.tryInitLua();
        self.startup_profile.mark("lua_config");
        std.log.info("config: command_timing={}", .{self.config.command_timing});
        cmd_ipc.syncCommandTimingEnv(self);

        const runtime = try self.initTerminalRuntime();
        errdefer {
            runtime.deinit();
            self.ghostty = null;
        }

        var mux = Mux.init(self.allocator);
        mux.host_context = self;
        mux.host_wake = .{ .context = self, .callback = signalExternalWake };
        mux.spawn_filter = .{ .context = self, .callback = pane_lifecycle.filterSpawn };
        mux.pty_host = .{ .context = self, .callback = pane_lifecycle.ptyHost };
        errdefer mux.deinit(runtime);

        self.startup_profile.mark("terminal_runtime");
        cmd_ipc.startCommandTransport(self);
        self.startup_profile.mark("command_transport");
        const cbs = terminal_callbacks.terminalCallbacks();
        const persistent_startup = self.config.persistForDomain(null);
        if (!persistent_startup) try mux.bootstrapSingle(runtime, cbs, self.config, self.cell_width_px, self.cell_height_px, self.config.window_width, self.config.window_height);

        self.startup_profile.mark("initial_mux");
        self.mux = mux;
        self.mux.?.pane_created = pane_lifecycle.created;
        self.mux.?.pane_closing = pane_lifecycle.closing;
        htp.bindHtpHandlers(self);
        self.renderer = Backend.init(self.allocator, self.config);

        // Register app action callbacks so Lua can call split_pane etc.
        if (self.lua) |*lua| {
            self.registerLuaCallbacks(lua);
        }

        if (self.activePane()) |pane| pane_lifecycle.created(self, pane);

        self.startup_profile.mark("renderer_and_callbacks");
        // A startup command needs its own fresh pane, so it never restores into
        // the default persistent domain; remembered extras still come back.
        const restore_domain = if (persistent_startup and self.startup_command == null) self.config.defaultDomainName() else null;
        const restored = if (self.lua) |*lua| lua.sessionStartup(restore_domain) else false;
        if (persistent_startup and !(restored and restore_domain != null)) {
            _ = @import("app/session_domain.zig").begin(self, null, self.config.defaultDomainName(), null, null, LUA_NOREF, true) catch |err| blk: {
                std.log.warn("persistent startup admission failed: {s}", .{@errorName(err)});
                session_open.reportAdmissionFailure(self, err, true);
                break :blk 0;
            };
        }

        self.startup_profile.mark("session_startup");
        try self.tick();
        self.startConfigWatcher();
        self.startup_profile.mark("first_tick_and_watcher");
    }

    pub fn fireGuiReady(self: *App) void {
        if (self.lua) |*lua| lua.fireGuiReady();
    }

    pub fn emitLuaBuiltInEvent(self: *App, name: []const u8, payload: lua_mod.BuiltInPayload) void {
        if (self.lua) |*lua| lua.emitBuiltInEvent(name, payload);
    }

    fn registerLuaCallbacks(self: *App, lua: *LuaRuntime) void {
        lua.registerAppCallbacks(.{
            .attach_session = lua_callbacks.luaAttachSessionCallback,
            .get_workspace_session_id = lua_callbacks.luaGetWorkspaceSessionIdCallback,
            .get_workspace_session_host = lua_callbacks.luaGetWorkspaceSessionHostCallback,
            .get_workspace_session_state = lua_callbacks.luaGetWorkspaceSessionStateCallback,
            .job_request = lua_callbacks.luaJobRequestCallback,
            .resume_candidates = lua_callbacks.luaResumeCandidatesCallback,
            .app = self,
            .refresh_live_config = lua_callbacks.luaRefreshLiveConfigCallback,
            .split_pane = lua_callbacks.luaSplitPaneCallback,
            .create_lua_pane = @import("app/lua_panes.zig").create,
            .get_pane_content = @import("app/lua_panes.zig").contentInfo,
            .invalidate_lua_pane = @import("app/lua_panes.zig").invalidate,
            .title_lua_pane = @import("app/lua_panes.zig").title,
            .toggle_pane_maximized = lua_callbacks.luaTogglePaneMaximizedCallback,
            .restore_pane_layout = lua_callbacks.luaRestorePaneLayoutCallback,
            .set_pane_visible = lua_callbacks.luaSetPaneVisibleCallback,
            .set_pane_minimized = lua_callbacks.luaSetPaneMinimizedCallback,
            .toggle_pane_minimized = lua_callbacks.luaTogglePaneMinimizedCallback,
            .dock_pane = lua_callbacks.luaDockPaneCallback,
            .undock_pane = lua_callbacks.luaUndockPaneCallback,
            .get_dock_pane_count = lua_callbacks.luaGetDockPaneCountCallback,
            .get_dock_pane_id_at = lua_callbacks.luaGetDockPaneIdAtCallback,
            .activate_session_notice = lua_callbacks.luaActivateSessionNoticeCallback,
            .session_takeover_action = lua_callbacks.luaSessionTakeoverActionCallback,
            .set_pane_floating = lua_callbacks.luaSetPaneFloatingCallback,
            .set_floating_pane_bounds = lua_callbacks.luaSetFloatingPaneBoundsCallback,
            .set_pane_foreground_process = lua_callbacks.luaSetPaneForegroundProcessCallback,
            .move_pane = lua_callbacks.luaMovePaneCallback,
            .new_tab = lua_callbacks.luaNewTabCallback,
            .close_tab = lua_callbacks.luaCloseTabCallback,
            .close_pane = lua_callbacks.luaClosePaneCallback,
            .next_tab = lua_callbacks.luaNextTabCallback,
            .prev_tab = lua_callbacks.luaPrevTabCallback,
            .new_workspace = lua_callbacks.luaNewWorkspaceCallback,
            .close_workspace = lua_callbacks.luaCloseWorkspaceCallback,
            .next_workspace = lua_callbacks.luaNextWorkspaceCallback,
            .prev_workspace = lua_callbacks.luaPrevWorkspaceCallback,
            .switch_workspace = lua_callbacks.luaSwitchWorkspaceCallback,
            .focus_pane = lua_callbacks.luaFocusPaneCallback,
            .focus_pane_by_id = lua_callbacks.luaFocusPaneByIdCallback,
            .resize_pane = lua_callbacks.luaResizePaneCallback,
            .switch_tab = lua_callbacks.luaSwitchTabCallback,
            .set_workspace_name = lua_callbacks.luaSetWorkspaceNameCallback,
            .set_workspace_default_cwd = lua_callbacks.luaSetWorkspaceDefaultCwdCallback,
            .set_tab_title = lua_callbacks.luaSetTabTitleCallback,
            .set_tab_title_by_id = lua_callbacks.luaSetTabTitleByIdCallback,
            .reload_config = lua_callbacks.luaReloadConfigCallback,
            .get_tab_count = lua_callbacks.luaGetTabCountCallback,
            .get_active_tab_index = lua_callbacks.luaGetActiveTabIndexCallback,
            .get_current_tab_id = lua_callbacks.luaCurrentTabIdCallback,
            .get_current_pane_id = lua_callbacks.luaCurrentPaneIdCallback,
            .get_tab_id_at = lua_callbacks.luaGetTabIdAtCallback,
            .get_tab_pane_count = lua_callbacks.luaGetTabPaneCountCallback,
            .get_tab_pane_id_at = lua_callbacks.luaGetTabPaneIdAtCallback,
            .get_tab_active_pane_id = lua_callbacks.luaGetTabActivePaneIdCallback,
            .get_tab_index_by_id = lua_callbacks.luaGetTabIndexByIdCallback,
            .get_workspace_count = lua_callbacks.luaGetWorkspaceCountCallback,
            .get_active_workspace_index = lua_callbacks.luaGetActiveWorkspaceIndexCallback,
            .get_workspace_id = lua_callbacks.luaGetWorkspaceIdCallback,
            .get_workspace_name = lua_callbacks.luaGetWorkspaceNameCallback,
            .get_workspace_tab_count = lua_callbacks.luaGetWorkspaceTabCountCallback,
            .get_workspace_tab_id_at = lua_callbacks.luaGetWorkspaceTabIdAtCallback,
            .get_pane_pid = lua_callbacks.luaGetPanePidCallback,
            .get_pane_title = lua_callbacks.luaGetPaneTitleCallback,
            .get_pane_cwd = lua_callbacks.luaGetPaneCwdCallback,
            .get_pane_text = lua_callbacks.luaGetPaneTextCallback,
            .get_pane_foreground_process = lua_callbacks.luaGetPaneForegroundProcessCallback,
            .get_pane_program_status = lua_callbacks.luaGetPaneProgramStatusCallback,
            .get_pane_rows = lua_callbacks.luaGetPaneRowsCallback,
            .get_pane_cols = lua_callbacks.luaGetPaneColsCallback,
            .get_pane_x = lua_callbacks.luaGetPaneXCallback,
            .get_pane_y = lua_callbacks.luaGetPaneYCallback,
            .get_pane_width = lua_callbacks.luaGetPaneWidthCallback,
            .get_pane_height = lua_callbacks.luaGetPaneHeightCallback,
            .get_window_width = lua_callbacks.luaGetWindowWidthCallback,
            .window_is_focused = lua_callbacks.luaWindowIsFocusedCallback,
            .get_window_height = lua_callbacks.luaGetWindowHeightCallback,
            .now_ms = lua_callbacks.luaNowMsCallback,
            .pane_is_floating = lua_callbacks.luaPaneIsFloatingCallback,
            .pane_is_maximized = lua_callbacks.luaPaneIsMaximizedCallback,
            .pane_is_focused = lua_callbacks.luaPaneIsFocusedCallback,
            .pane_has_bell = lua_callbacks.luaPaneHasBellCallback,
            .pane_exists = lua_callbacks.luaPaneExistsCallback,
            .menu_query = @import("app/context_menu.zig").queryCallback,
            .menu_action = @import("app/context_menu.zig").actionCallback,
            .switch_tab_by_id = lua_callbacks.luaSwitchTabByIdCallback,
            .close_tab_by_id = lua_callbacks.luaCloseTabByIdCallback,
            .close_pane_by_id = lua_callbacks.luaClosePaneByIdCallback,
            .respawn_pane = lua_callbacks.luaRespawnPaneCallback,
            .move_tab_to_workspace = lua_callbacks.luaMoveTabToWorkspaceCallback,
            .move_pane_to_workspace = lua_callbacks.luaMovePaneToWorkspaceCallback,
            .move_pane_to_tab = lua_callbacks.luaMovePaneToTabCallback,
            .bell_pane = lua_callbacks.luaBellPaneCallback,
            .send_text_to_pane = lua_callbacks.luaSendTextToPaneCallback,
            .send_key_to_pane = lua_callbacks.luaSendKeyToPaneCallback,
            .get_pane_domain = lua_callbacks.luaGetPaneDomainCallback,
            .get_pane_tag_count = lua_callbacks.luaGetPaneTagCountCallback,
            .get_pane_tag_at = lua_callbacks.luaGetPaneTagAtCallback,
            .set_pane_tags = lua_callbacks.luaSetPaneTagsCallback,
            .get_pane_split_direction = lua_callbacks.luaGetPaneSplitDirectionCallback,
            .get_pane_split_ratio = lua_callbacks.luaGetPaneSplitRatioCallback,
            .get_pane_active_screen = lua_callbacks.luaGetPaneActiveScreenCallback,
            .is_leader_active = lua_callbacks.luaIsLeaderActiveCallback,
            .set_leader_state = lua_callbacks.luaSetLeaderStateCallback,
            .set_bar_cache_state = lua_callbacks.luaSetBarCacheStateCallback,
            .request_layout_refresh = lua_callbacks.luaRequestLayoutRefreshCallback,
            .request_redraw = lua_callbacks.luaRequestRedrawCallback,
            .play_activity_sound = lua_callbacks.luaPlayActivitySoundCallback,
            .request_window_minimize = lua_callbacks.luaRequestWindowMinimizeCallback,
            .request_window_toggle_maximize = lua_callbacks.luaRequestWindowToggleMaximizeCallback,
            .window_is_maximized = lua_callbacks.luaWindowIsMaximizedCallback,
            .request_window_close = lua_callbacks.luaRequestWindowCloseCallback,
            .copy_selection = lua_callbacks.luaCopySelectionCallback,
            .clipboard_write = lua_callbacks.luaClipboardWriteCallback,
            .clipboard_read = lua_callbacks.luaClipboardReadCallback,
            .clipboard_read_authorize = lua_callbacks.luaClipboardReadAuthorizeCallback,
            .paste_confirm = lua_callbacks.luaPasteConfirmCallback,
            .paste_clipboard = lua_callbacks.luaPasteClipboardCallback,
            .scroll_active = lua_callbacks.luaScrollActiveCallback,
            .scroll_active_page = lua_callbacks.luaScrollActivePageCallback,
            .scroll_active_top = lua_callbacks.luaScrollActiveTopCallback,
            .scroll_active_bottom = lua_callbacks.luaScrollActiveBottomCallback,
            .prompt_jump = lua_callbacks.luaPromptJumpCallback,
            .copy_mode_enter = lua_callbacks.luaCopyModeEnterCallback,
            .copy_mode_exit = lua_callbacks.luaCopyModeExitCallback,
            .copy_mode_move = lua_callbacks.luaCopyModeMoveCallback,
            .copy_mode_begin_selection = lua_callbacks.luaCopyModeBeginSelectionCallback,
            .copy_mode_clear_selection = lua_callbacks.luaCopyModeClearSelectionCallback,
            .copy_mode_copy = lua_callbacks.luaCopyModeCopyCallback,
            .copy_mode_open_search = lua_callbacks.luaCopyModeOpenSearchCallback,
            .copy_mode_search_set_query = lua_callbacks.luaCopyModeSearchSetQueryCallback,
            .copy_mode_search_next = lua_callbacks.luaCopyModeSearchNextCallback,
            .copy_mode_search_prev = lua_callbacks.luaCopyModeSearchPrevCallback,
            .terminal_find = lua_callbacks.luaTerminalFindCallback,
            .quick_select_start = lua_callbacks.luaQuickSelectStartCallback,
            .select_minimized_pane = lua_callbacks.luaSelectMinimizedPaneCallback,
        });
    }

    fn tryInitLua(self: *App) void {
        self.leader_visual_active = false;
        self.leader_visual_expires_at_ns = 0;
        self.topbar_cache_dirty = true;
        self.topbar_cache_expires_at_ns = 0;
        self.bottombar_cache_dirty = true;
        self.bottombar_cache_expires_at_ns = 0;
        self.next_idle_render_poll_ns = 0;
        self.next_cursor_blink_ns = 0;
        var lua = LuaRuntime.init(self.allocator, &self.config) catch |err| {
            std.log.warn("LuaJIT unavailable, continuing without scripting: {s}", .{@errorName(err)});
            return;
        };

        const core_lua = @embedFile("lua/core.lua");
        lua.runEmbeddedLuaFile("core.lua", core_lua, "core.lua") catch |err| {
            std.log.warn("failed to bootstrap lua core, scripting may be broken: {s}", .{@errorName(err)});
        };
        lua.exposeBundledPlugins() catch |err| {
            std.log.warn("failed to expose bundled plugins: {s}", .{@errorName(err)});
        };

        if (self.using_embedded_base_config) {
            lua.runEmbeddedProjectFile("conf/init.lua", embedded_base_config, "conf/init.lua") catch |err| {
                std.log.warn("embedded base config load failed, continuing with compiled defaults: {s}", .{@errorName(err)});
            };
        } else if (self.base_config_path) |path| {
            lua.runFile(path) catch |err| {
                std.log.warn("base config load failed, continuing with compiled defaults: {s}", .{@errorName(err)});
            };
        }

        if (self.override_config_path) |path| {
            lua.runFile(path) catch |err| {
                std.log.warn("override config load failed, continuing with base config: {s}", .{@errorName(err)});
            };
        }

        lua.runString("if type(hollow) == 'table' and type(hollow.plugins) == 'table' and type(hollow.plugins._finalize) == 'function' then hollow.plugins._finalize() end") catch {};

        self.lua = lua;
    }

    pub fn tick(self: *App) !void {
        var cleanup_ns: i128 = 0;
        var prune_ns: i128 = 0;
        var events_ns: i128 = 0;
        var htp_ns: i128 = 0;
        var resize_ns: i128 = 0;
        var layout_ns: i128 = 0;
        var tick_panes_ns: i128 = 0;
        var hover_ns: i128 = 0;
        var startup_ns: i128 = 0;

        // Clean up dead panes BEFORE draining the mouse queue so that mouse
        // events never dispatch to panes whose PTY has already exited.  This
        // also invalidates any cached SplitNode pointers (g_drag_node,
        // pending_split_ratio_node) that referenced freed tree nodes, which
        // the validation in handleMouseMove / flushPendingLayoutResize will
        // detect and discard.
        if (self.ghostty) |*runtime| {
            const start_ns = if (self.config.debug_overlay) io.nanoTimestamp() else 0;
            mux_ops.cleanupDeadPanes(self, runtime);
            if (self.config.debug_overlay) cleanup_ns = io.nanoTimestamp() - start_ns;
        }
        {
            const start_ns = if (self.config.debug_overlay) io.nanoTimestamp() else 0;
            selection_mod.pruneSelectionIfInvalid(self);
            copy_mode.pruneCopyModeIfInvalid(self);
            quick_select.pruneIfInvalid(self);
            if (self.config.debug_overlay) prune_ns = io.nanoTimestamp() - start_ns;
        }
        {
            const start_ns = if (self.config.debug_overlay) io.nanoTimestamp() else 0;
            if (self.lua) |*lua| lua.runDeferredCallbacks();
            if (self.config.debug_overlay) events_ns = io.nanoTimestamp() - start_ns;
        }
        {
            const start_ns = if (self.config.debug_overlay) io.nanoTimestamp() else 0;
            input.processInputQueue(self);
            if (self.config.debug_overlay) events_ns = io.nanoTimestamp() - start_ns;
        }
        {
            const start_ns = if (self.config.debug_overlay) io.nanoTimestamp() else 0;
            htp.processHtpMessages(self);
            if (self.config.debug_overlay) htp_ns = io.nanoTimestamp() - start_ns;
        }
        {
            const start_ns = if (self.config.debug_overlay) io.nanoTimestamp() else 0;
            self.flushPendingResize();
            if (self.config.debug_overlay) resize_ns = io.nanoTimestamp() - start_ns;
        }
        {
            const start_ns = if (self.config.debug_overlay) io.nanoTimestamp() else 0;
            self.flushPendingLayoutResize();
            if (self.config.debug_overlay) layout_ns = io.nanoTimestamp() - start_ns;
        }
        if (self.ghostty) |*runtime| {
            const start_ns = if (self.config.debug_overlay) io.nanoTimestamp() else 0;
            try self.tickPanes(runtime);
            self.flushPendingSessionBorrowers();
            copy_mode.tickSearch(self) catch |err| {
                std.log.err("copy mode search failed: {s}", .{@errorName(err)});
            };
            terminal_find.tick(self) catch |err| {
                std.log.err("terminal find failed: {s}", .{@errorName(err)});
                terminal_find.close(self);
            };
            quick_select.refreshAfterPanes(self);
            if (self.config.debug_overlay) tick_panes_ns = io.nanoTimestamp() - start_ns;
        }
        {
            const start_ns = if (self.config.debug_overlay) io.nanoTimestamp() else 0;
            hyperlinks.updateHoveredHyperlink(self);
            if (self.config.debug_overlay) hover_ns = io.nanoTimestamp() - start_ns;
        }
        {
            const start_ns = if (self.config.debug_overlay) io.nanoTimestamp() else 0;
            mux_ops.maybeRunStartupCommand(
                self,
            );
            if (self.config.debug_overlay) startup_ns = io.nanoTimestamp() - start_ns;
        }
        session_open.syncNotices(self);
        {
            self.drainConfigWatchFlag();
        }
        debug_timing.setTickPhaseTimes(
            @as(f32, @floatFromInt(cleanup_ns)) / 1_000_000.0,
            @as(f32, @floatFromInt(prune_ns)) / 1_000_000.0,
            @as(f32, @floatFromInt(events_ns)) / 1_000_000.0,
            @as(f32, @floatFromInt(htp_ns)) / 1_000_000.0,
            @as(f32, @floatFromInt(resize_ns)) / 1_000_000.0,
            @as(f32, @floatFromInt(layout_ns)) / 1_000_000.0,
            @as(f32, @floatFromInt(tick_panes_ns)) / 1_000_000.0,
            @as(f32, @floatFromInt(hover_ns)) / 1_000_000.0,
            @as(f32, @floatFromInt(startup_ns)) / 1_000_000.0,
        );
        if (!self.logged_first_render_update) self.logged_first_render_update = true;
        self.frame_count += 1;
    }

    pub fn hasVisualActivity(self: *App) bool {
        return input.hasVisualActivityAt(self, io.nanoTimestamp(), true);
    }

    pub fn setLeaderState(self: *App, active: bool, expires_at_ms: i64) void {
        if (!active or expires_at_ms <= 0) {
            self.leader_visual_active = false;
            self.leader_visual_expires_at_ns = 0;
            return;
        }
        self.leader_visual_active = true;
        self.leader_visual_expires_at_ns = @as(i128, expires_at_ms) * std.time.ns_per_ms;
    }

    pub fn setWindowMaximized(self: *App, maximized: bool) void {
        if (self.window_maximized == maximized) return;
        self.window_maximized = maximized;
        self.topbar_cache_dirty = true;
        self.emitLuaBuiltInEvent("topbar:invalidate", .none);
        self.requestRedraw();
    }

    pub fn setBarCacheState(self: *App, surface: BarSurface, dirty: bool, expires_at_ms: i64, visible: bool) void {
        const expires_at_ns: i128 = if (expires_at_ms > 0) @as(i128, expires_at_ms) * std.time.ns_per_ms else 0;
        const was_visible = switch (surface) {
            .topbar => self.topbar_cache_visible,
            .bottombar => self.bottombar_cache_visible,
        };
        switch (surface) {
            .topbar => {
                self.topbar_cache_visible = visible;
                self.topbar_cache_dirty = dirty;
                self.topbar_cache_expires_at_ns = expires_at_ns;
            },
            .bottombar => {
                self.bottombar_cache_visible = visible;
                self.bottombar_cache_dirty = dirty;
                self.bottombar_cache_expires_at_ns = expires_at_ns;
            },
        }
        if (was_visible != visible) self.requestLayoutRefresh();
    }

    pub fn barCacheNeedsRefresh(self: *App, surface: BarSurface, now_ns: i128) bool {
        return switch (surface) {
            .topbar => self.topbar_cache_dirty or (self.topbar_cache_expires_at_ns != 0 and now_ns >= self.topbar_cache_expires_at_ns),
            .bottombar => self.bottombar_cache_dirty or (self.bottombar_cache_expires_at_ns != 0 and now_ns >= self.bottombar_cache_expires_at_ns),
        };
    }

    pub fn nextIdleWakeNs(self: *const App) i128 {
        var next_wake_ns = input.minWakeNs(self.next_idle_render_poll_ns, self.next_cursor_blink_ns);
        next_wake_ns = input.minWakeNs(next_wake_ns, session_spawn.nextLayoutWakeNs(self));
        if (self.session_transfer) |op| next_wake_ns = input.minWakeNs(next_wake_ns, op.deadline);
        if (self.leader_visual_active and self.leader_visual_expires_at_ns != 0) {
            next_wake_ns = input.minWakeNs(next_wake_ns, self.leader_visual_expires_at_ns);
        }
        if (self.topbar_cache_expires_at_ns != 0) {
            next_wake_ns = input.minWakeNs(next_wake_ns, self.topbar_cache_expires_at_ns);
        }
        if (self.bottombar_cache_expires_at_ns != 0) {
            next_wake_ns = input.minWakeNs(next_wake_ns, self.bottombar_cache_expires_at_ns);
        }
        return next_wake_ns;
    }

    pub fn currentLayoutGeneration(self: *const App) u32 {
        return self.layout_generation;
    }

    pub fn report(self: *App) void {
        std.log.info("native bootstrap ready", .{});
        std.log.info("host={s}", .{platform.name()});
        std.log.info("shell={s}", .{self.config.shellOrDefault()});
        std.log.info("backend requested={s} active={s}", .{ self.config.backend.asString(), self.renderer.?.activeName() });
        std.log.info("window={s} {d}x{d}", .{ self.config.windowTitle(), self.config.window_width, self.config.window_height });
        std.log.info("grid={d}x{d} scrollback={d}", .{ self.config.cols, self.config.rows, self.config.scrollback });
        std.log.info("renderer_safe_mode={}", .{self.config.renderer_safe_mode});
        std.log.info("renderer_disable_swapchain_glyphs={}", .{self.config.renderer_disable_swapchain_glyphs});
        std.log.info("renderer_disable_multi_pane_cache={}", .{self.config.renderer_disable_multi_pane_cache});
        std.log.info("synchronized_output={}", .{self.config.synchronized_output});
        std.log.info("alternate_screen_resize_nudge={}", .{self.config.alternate_screen_resize_nudge});
        std.log.info("embedded_base_config={}", .{self.using_embedded_base_config});
        if (self.base_config_path) |path| std.log.info("base_config={s}", .{path});
        if (self.override_config_path) |path| std.log.info("override_config={s}", .{path});
        for (self.config.watch_dirs.items) |dir| std.log.info("watch_dir={s}", .{dir});
    }

    pub fn setCellSize(self: *App, cell_w: u32, cell_h: u32) void {
        self.setCellSizes(cell_w, cell_h, cell_w, cell_h);
    }

    pub fn setCellSizes(self: *App, cell_w: u32, cell_h: u32, ui_cell_w: u32, ui_cell_h: u32) void {
        self.cell_width_px = @max(1, cell_w);
        self.cell_height_px = @max(1, cell_h);
        self.ui_cell_width_px = @max(1, ui_cell_w);
        self.ui_cell_height_px = @max(1, ui_cell_h);
        if (self.ghostty) |*runtime| self.resizeAllPanes(runtime, self.config.window_width, self.config.window_height, true, false);
        std.log.info("app: cell_size updated cell={d}x{d} ui_cell={d}x{d}", .{ self.cell_width_px, self.cell_height_px, self.ui_cell_width_px, self.ui_cell_height_px });
    }

    pub fn resize(self: *App, pixel_width: u32, pixel_height: u32) void {
        self.config.window_width = pixel_width;
        self.config.window_height = pixel_height;

        const tbh = self.tabBarHeight();
        const bbh = self.bottomBarHeight();
        const sidebar = self.sidebarLayout();
        const left_inset = if (sidebar != null and sidebar.?.reserve and sidebar.?.side == .left)
            self.sidebarReservedWidthPx(sidebar.?)
        else
            0;
        const right_inset = if (sidebar != null and sidebar.?.reserve and sidebar.?.side == .right)
            self.sidebarReservedWidthPx(sidebar.?)
        else
            0;
        const horizontal_reserved = if (self.activePane()) |pane|
            self.paneHorizontalReserved(pane)
        else
            self.config.terminal_padding.horizontal();
        const content_width = if (pixel_width > left_inset + right_inset) pixel_width - left_inset - right_inset else 1;
        const inner_width = if (content_width > horizontal_reserved) content_width - horizontal_reserved else 1;
        const vertical_reserved = tbh + bbh;
        const content_height = if (pixel_height > vertical_reserved) pixel_height - vertical_reserved else 1;
        const inner_height = if (content_height > self.config.terminal_padding.vertical()) content_height - self.config.terminal_padding.vertical() else 1;

        self.config.cols = @max(1, @as(u16, @intCast(inner_width / @max(@as(u32, 1), self.cell_width_px))));
        self.config.rows = @max(1, @as(u16, @intCast(inner_height / @max(@as(u32, 1), self.cell_height_px))));

        if (self.ghostty) |*runtime| {
            // Split panes and docks can cross a cell boundary even when the
            // whole window doesn't. Each terminal skips its own unchanged size.
            self.resizeAllPanes(runtime, pixel_width, pixel_height, false, false);
        }

        std.log.info("app: resized window={d}x{d} grid={d}x{d} cell={d}x{d}", .{ pixel_width, pixel_height, self.config.cols, self.config.rows, self.cell_width_px, self.cell_height_px });
        self.emitLuaBuiltInEvent("window:resized", .{ .window_size = .{
            .rows = self.config.rows,
            .cols = self.config.cols,
            .width = pixel_width,
            .height = pixel_height,
        } });
    }

    pub fn requestResize(self: *App, pixel_width: u32, pixel_height: u32) void {
        self.pending_width = pixel_width;
        self.pending_height = pixel_height;
        self.pending_resize = true;
        self.last_resize_activity_ns = io.nanoTimestamp();
        self.hover_probe_dirty = true;
        self.invalidateCachedBarLayouts();
        self.signalWake();
    }

    pub fn requestLayoutResize(self: *App, recreate_render_helpers: bool) void {
        self.markActiveSessionLayoutDirty();
        self.pending_layout_resize = true;
        self.pending_layout_recreate_render_helpers = self.pending_layout_recreate_render_helpers or recreate_render_helpers;
        self.last_resize_activity_ns = io.nanoTimestamp();
        self.layout_generation +%= 1;
        if (self.layout_generation == 0) self.layout_generation = 1;
        self.hover_probe_dirty = true;
        self.invalidateCachedBarLayouts();
        self.signalWake();
    }

    pub fn requestLayoutRefresh(self: *App) void {
        self.requestLayoutResize(false);
    }

    /// Repaint-only request: marks the next frame visually active and wakes the
    /// loop, without touching pane geometry or bar layout caches.
    pub fn playAudioCue(self: *App, cue: @import("app/audio_cues_windows.zig").Cue, sound_path: ?[]const u8) void {
        if (builtin.os.tag != .windows or self.pending_quit) return;
        const now_ns = io.nanoTimestamp();
        if (self.next_audio_cue_ns) |deadline| {
            if (now_ns < deadline) return;
        }
        self.next_audio_cue_ns = now_ns + 350 * std.time.ns_per_ms;
        @import("app/audio_cues_windows.zig").play(cue, sound_path);
    }

    pub fn requestRedraw(self: *App) void {
        self.last_visual_activity_ns = io.nanoTimestamp();
        self.signalWake();
    }

    pub fn markActiveSessionLayoutDirty(self: *App) void {
        if (self.session_layout_suppressed) return;
        const mux = if (self.mux) |*value| value else return;
        if (mux.session_workspace_count == 0) return;
        const workspace = mux.activeWorkspace() orelse return;
        if (workspace.session_controller) |controller| self.markControllerLayoutDirty(controller);
    }

    /// Dock and visibility edits can touch a pane whose owning session is not
    /// the active workspace (window-global docks, cross-session workspace
    /// docks), so refresh every attached session's captured layout.
    pub fn markSessionLayoutsDirty(self: *App) void {
        if (self.session_layout_suppressed) return;
        const mux = if (self.mux) |*value| value else return;
        if (mux.session_workspace_count == 0) return;
        for (mux.workspaces.items) |workspace| {
            const controller = workspace.session_controller orelse continue;
            self.markControllerLayoutDirty(controller);
        }
    }

    fn markControllerLayoutDirty(self: *App, controller: *SessionController) void {
        _ = self;
        // Membership ACKs set an immediate dirty flag; ordinary geometry
        // edits settle for 100 ms so dragging never serializes each frame.
        if (!controller.layout_dirty or controller.layout_due_ns != 0) controller.layout_due_ns = io.nanoTimestamp() + 100 * std.time.ns_per_ms;
        controller.layout_dirty = true;
    }

    fn invalidateCachedBarLayouts(self: *App) void {
        self.cached_bar_layouts_dirty = true;
        self.cached_sidebar_layout = null;
        self.cached_top_bar_layout = null;
        self.cached_bottom_bar_layout = null;
    }

    fn invalidateFocusedPaneCache(self: *App, previous: ?*Pane, current: ?*Pane) void {
        _ = self;
        if (previous == current) return;
        if (previous) |pane| pane.invalidate();
        if (current) |pane| pane.invalidate();
    }

    /// Focus a visible pane in the current layout without resetting its scrollback.
    pub fn focusVisiblePane(self: *App, pane: *Pane) void {
        const mux = if (self.mux) |*value| value else return;
        const previous = mux.activePane();
        mux.setActivePane(pane);
        const current = mux.activePane();
        if (previous == current) return;
        self.syncActivePaneChange(previous, current);
        if (current) |focused| self.emitLuaBuiltInEvent("term:pane_focused", .{ .pane_id = focused.id });
    }

    pub fn syncActivePaneChange(self: *App, previous: ?*Pane, current: ?*Pane) void {
        if (previous != current) self.markActiveSessionLayoutDirty();
        if (previous != current) {
            if (previous) |pane| {
                if (pane.asTerminal()) |term| term.clipboard_read.revoke(self.allocator);
                pane.program_status.setFocused(false);
                // Pane switches are focus changes for child terminals even when
                // Hollow's OS window remains focused.
                if (self.window_focused and !self.overlay_keyboard_focused) self.sendFocusToPane(pane, false);
            }
        }
        if (current) |pane| {
            pane.program_status.setFocused(true);
            if (self.window_focused and !self.overlay_keyboard_focused and previous != current) self.sendFocusToPane(pane, true);
        }
        self.invalidateFocusedPaneCache(previous, current);
        if (self.ghostty) |*runtime| {
            if (self.mux) |*mux| {
                var panes = mux.paneIterator();
                while (panes.next()) |pane| {
                    if (!mux.activeTabContainsPane(pane) and !mux.dockIsShown(pane)) if (pane.asTerminal()) |term| term.releaseRenderHelpers(runtime);
                }
            }
        }
        if (previous == current) return;
        if (current) |pane| {
            if (pane.has_bell_attention) {
                pane.has_bell_attention = false;
                // Tab labels may have been rendering an attention marker.
                self.topbar_cache_dirty = true;
            }
        }
        if (self.ghostty) |*runtime| {
            if (current) |pane| {
                registerTerminalCallbacks(runtime, pane);
            }
        }
    }

    pub fn refreshActivePaneBinding(self: *App) void {
        if (self.activePane()) |pane| {
            pane.invalidate();
            if (pane.asLua() != null) @import("app/lua_panes.zig").focus(self, pane, self.window_focused and !self.overlay_keyboard_focused);
            if (self.ghostty) |*runtime| {
                registerTerminalCallbacks(runtime, pane);
            }
        }
    }

    fn registerTerminalCallbacks(runtime: *GhosttyRuntime, pane: *Pane) void {
        const term = pane.asTerminal() orelse return;
        runtime.registerCallbacks(term.terminal, terminal_callbacks.terminalCallbacks());
    }

    pub fn refreshActivePaneDisplay(self: *App) void {
        const pane = self.activePane() orelse return;
        const runtime = if (self.ghostty) |*rt| rt else return;
        const term = pane.asTerminal() orelse {
            pane.invalidate();
            return;
        };
        runtime.terminalScrollBottom(term.terminal);
        pane.render_dirty = .full;
        term.last_render_state_update_ns = 0;
        term.pty_received_data = true;
        self.scroll_accum = 0;
        _ = scroll.refreshPaneScrollbar(self, runtime, pane);
    }

    pub fn pasteClipboard(self: *App) !void {
        const clipboard = c.sapp_get_clipboard_string();
        const text = std.mem.span(clipboard);
        if (text.len == 0) {
            std.log.warn("pasteClipboard: clipboard string is empty", .{});
            return;
        }
        try mux_ops.sendPaste(self, text);
    }

    pub fn readClipboard(_: *App) []const u8 {
        return std.mem.span(c.sapp_get_clipboard_string());
    }

    pub fn cellPointInPane(self: *App, pane: *Pane, x: f32, y: f32) ?selection.CellPoint {
        var layout_buf: [MAX_LAYOUT_LEAVES]LayoutLeaf = undefined;
        const leaves = self.computeActiveLayout(&layout_buf);
        for (leaves) |leaf| {
            if (leaf.pane != pane) continue;
            const inner = self.paneInnerBounds(leaf.pane, leaf.bounds);
            const inner_right = inner.x + inner.width;
            const inner_bottom = inner.y + inner.height;
            const clamped_x = std.math.clamp(x, @as(f32, @floatFromInt(inner.x)), @as(f32, @floatFromInt(inner_right - 1)));
            const clamped_y = std.math.clamp(y, @as(f32, @floatFromInt(inner.y)), @as(f32, @floatFromInt(inner_bottom - 1)));
            return selection_mod.cellPointFromPaneLocal(
                self,
                pane,
                clamped_x - @as(f32, @floatFromInt(inner.x)),
                clamped_y - @as(f32, @floatFromInt(inner.y)),
            );
        }
        if (self.activePane() == pane) {
            return selection_mod.cellPointFromPaneLocal(self, pane, x, y);
        }
        return null;
    }

    pub fn signalWake(self: *App) void {
        input.signalWake(self);
    }

    pub fn currentWakeGeneration(self: *const App) u32 {
        return input.currentWakeGeneration(self);
    }

    pub fn waitForWake(self: *const App, wake_generation: u32, timeout_ns: u64) void {
        io.get().futexWaitTimeout(u32, &self.wake_generation.raw, wake_generation, .{
            .duration = .{ .clock = .awake, .raw = .fromNanoseconds(@intCast(timeout_ns)) },
        }) catch {};
    }

    fn panePadding(self: *const App, pane: *const Pane) Config.TerminalPadding {
        const term = pane.asTerminalConst() orelse return self.config.terminal_padding;
        return if (term.active_screen == @backingInt(ghostty.TerminalScreen.alternate))
            self.config.alternate_screen_padding
        else
            self.config.terminal_padding;
    }

    fn paneHorizontalReserved(self: *const App, pane: *const Pane) u32 {
        return self.panePadding(pane).horizontal() + scroll.paneScrollbarGutter(self, pane);
    }

    pub fn hasPane(self: *App, needle: *const Pane) bool {
        if (self.mux) |*mux| {
            var panes = mux.paneIterator();
            while (panes.next()) |pane| {
                if (pane == needle) return true;
            }
        }
        return false;
    }

    pub fn findPaneById(self: *App, pane_id: usize) ?*Pane {
        if (self.mux) |*mux| {
            var panes = mux.paneIterator();
            while (panes.next()) |pane| {
                if (pane.id == pane_id) return pane;
            }
        }
        return null;
    }

    pub fn setPaneForegroundProcess(self: *App, pane_id: usize, process: []const u8) void {
        if (self.findPaneById(pane_id)) |pane| {
            if (pane.foreground_process) |existing_process| {
                self.allocator.free(existing_process);
            }
            pane.foreground_process = self.allocator.dupe(u8, process) catch null;
        }
    }

    pub fn getPaneForegroundProcess(self: *App, pane_id: usize, out_buf: []u8) []const u8 {
        _ = out_buf;
        const pane = self.findPaneById(pane_id) orelse return "";
        return pane.foreground_process orelse "";
    }

    pub fn paneRenderHelpersReady(pane: *const Pane) bool {
        const term = pane.asTerminalConst() orelse return false;
        return term.renderHelpersReady();
    }

    pub fn getPaneText(self: *App, pane_id: usize, out: []u8) []const u8 {
        const runtime = if (self.ghostty) |*rt| rt else return "";
        const pane = self.findPaneById(pane_id) orelse return "";
        if (pane.rows == 0) return "";
        const term = pane.asTerminal() orelse return "";
        const read = term.beginRead(runtime) orelse return "";
        defer read.end();
        if (!runtime.populateRowIterator(term.render_state, &term.row_iterator)) return "";

        var writer: std.Io.Writer = .fixed(out);
        var row_index: usize = 0;
        while (runtime.nextRow(term.row_iterator) and row_index < pane.rows) : (row_index += 1) {
            if (!runtime.populateRowCells(term.row_iterator, &term.row_cells)) break;

            var row_text: [4096]u8 = undefined;
            var row_len: usize = 0;
            while (runtime.nextCell(term.row_cells)) {
                text_helpers.appendCellText(runtime, term.row_cells, row_text[0..], &row_len);
            }
            while (row_len > 0 and row_text[row_len - 1] == ' ') row_len -= 1;
            writer.writeAll(row_text[0..row_len]) catch break;
            if (row_index + 1 < pane.rows) writer.writeByte('\n') catch break;
        }

        return out[0..writer.end];
    }

    pub fn isPaneVisible(self: *App, needle: *const Pane) bool {
        var layout_buf: [MAX_LAYOUT_LEAVES]LayoutLeaf = undefined;
        const leaves = self.computeActiveLayout(&layout_buf);
        for (leaves) |leaf| {
            if (leaf.pane == needle) return true;
        }
        return false;
    }

    /// Notify pane content without treating mux focus as terminal user input.
    fn sendFocusToPane(self: *App, pane: *Pane, gained: bool) void {
        const term = pane.asTerminal() orelse {
            @import("app/lua_panes.zig").focus(self, pane, gained);
            return;
        };
        const rt = if (self.ghostty) |*r| r else return;
        if (!rt.terminalMode(term.terminal, .focus_event)) return;
        var buf: [8]u8 = undefined;
        const bytes = rt.encodeFocus(if (gained) .gained else .lost, &buf) orelse return;
        term.sendUserText(pane.allocator, bytes);
        self.signalWake();
    }

    pub fn sendFocus(self: *App, gained: bool) !void {
        self.window_focused = gained;
        if (self.overlay_keyboard_focused) return;
        const pane = self.activePane() orelse return;
        if (!gained) if (pane.asTerminal()) |term| term.clipboard_read.revoke(self.allocator);
        self.sendFocusToPane(pane, gained);
    }

    pub fn setOverlayKeyboardFocus(self: *App, focused: bool) void {
        if (self.overlay_keyboard_focused == focused) return;
        self.overlay_keyboard_focused = focused;
        const pane = self.activePane() orelse return;
        pane.invalidate();
        if (focused) if (pane.asTerminal()) |term| term.clipboard_read.revoke(self.allocator);
        if (self.window_focused) self.sendFocusToPane(pane, !focused);
    }

    pub fn sendKey(self: *App, key: ghostty.Key, mods: u32, action: ghostty.KeyAction, text: ?[]const u8, altgr: bool) !bool {
        const pane = self.activePane() orelse return false;
        const term = pane.asTerminal() orelse return false;
        // Ctrl+D remains a local close for a taken view, without a per-pane
        // footer or silently reclaiming its whole session.
        if (term.pty) |pty| if (pty == .session and pty.session.taken and key == .d and mods == ghostty.Mods.ctrl) {
            if (action == .press) mux_ops.closePaneById(self, pane.id);
            return true;
        };
        // An exited pane's footer offers respawn/close.
        if (dead_pane.state(pane)) |dead| if (dead_pane.key(dead, key, mods)) |choice| {
            if (action != .press) return true;
            switch (choice) {
                .respawn => mux_ops.respawnPane(self, pane.id) catch |err| {
                    std.log.warn("pane respawn not queued: {s}", .{@errorName(err)});
                },
                .close => mux_ops.closePaneById(self, pane.id),
            }
            return true;
        };
        if (action == .press and key == .escape and mods == ghostty.Mods.none and text == null) {
            mux_ops.sendText(self, "\x1b");
            return true;
        }
        if (altgr and text_helpers.isLayoutTextKey(key)) {
            if (action != .release) {
                if (text) |bytes| mux_ops.sendText(self, bytes);
            }
            return true;
        }

        const rt = if (self.ghostty) |*r| r else return false;
        var buf: [128]u8 = undefined;
        var derived_text_buf: [4]u8 = undefined;
        const effective_text = text orelse text_helpers.legacyPrintableKeyText(key, mods, &derived_text_buf);
        const consumed: u32 = if (effective_text != null and (mods & ghostty.Mods.shift) != 0) ghostty.Mods.shift else ghostty.Mods.none;
        if (term.encodeKey(rt, key, mods, action, consumed, if (effective_text) |t| text_helpers.firstCodepoint(t) else 0, effective_text, &buf)) |bytes| {
            mux_ops.sendText(self, bytes);
            return true;
        }

        if (action != .release and effective_text != null and (mods & ghostty.Mods.alt) != 0 and (mods & (ghostty.Mods.ctrl | ghostty.Mods.super)) == 0) {
            mux_ops.sendText(self, "\x1b");
            mux_ops.sendText(self, effective_text.?);
            return true;
        }

        return false;
    }

    pub const HitTestResult = struct {
        pane: *Pane,
        x: f32,
        y: f32,
    };

    pub fn paneInnerBounds(self: *const App, pane: *const Pane, bounds: PaneBounds) PaneBounds {
        if (!pane.isTerminal()) return bounds;
        const pad = self.panePadding(pane);
        const scrollbar_gutter = @min(bounds.width, scroll.paneScrollbarGutter(self, pane));
        const inset_left = @min(pad.left, bounds.width -| scrollbar_gutter);
        const inset_top = @min(pad.top, bounds.height);
        const available_w = @max(@as(u32, 1), bounds.width -| inset_left -| scrollbar_gutter);
        const available_h = @max(@as(u32, 1), bounds.height -| inset_top);
        // Preserve top/left padding, but let bottom/right padding shrink before
        // sacrificing a whole row/column. This minimizes visible dead bands when
        // the pane is just a few pixels short of the next cell.
        const cell_w = @max(1, self.cell_width_px);
        const cell_h = @max(1, self.cell_height_px);
        const snapped_w = (available_w / cell_w) * cell_w;
        const snapped_h = (available_h / cell_h) * cell_h;
        return .{
            .x = bounds.x + inset_left,
            .y = bounds.y + inset_top,
            .width = @max(1, snapped_w),
            .height = @max(1, snapped_h),
        };
    }

    pub const PaneGridSize = struct {
        cols: u16,
        rows: u16,
    };

    pub fn paneGridSize(self: *const App, pane: *const Pane, bounds: PaneBounds) PaneGridSize {
        const inner = self.paneInnerBounds(pane, bounds);
        return .{
            .cols = @intCast(@min(1000, @max(1, inner.width / @max(1, self.cell_width_px)))),
            .rows = @intCast(@min(500, @max(1, inner.height / @max(1, self.cell_height_px)))),
        };
    }

    pub fn hitTestPane(self: *App, x: f32, y: f32) ?HitTestResult {
        return self.hitTestVisiblePane(x, y) orelse if (self.activePane()) |pane| .{ .pane = pane, .x = x, .y = y } else null;
    }

    pub fn hitTestVisiblePane(self: *App, x: f32, y: f32) ?HitTestResult {
        if (x < 0 or y < 0) return null;
        var layout_buf: [MAX_LAYOUT_LEAVES]LayoutLeaf = undefined;
        const leaves = self.computeActiveLayout(&layout_buf);
        const ix = @as(u32, @intFromFloat(@max(0, x)));
        const iy = @as(u32, @intFromFloat(@max(0, y)));
        var i = leaves.len;
        while (i > 0) {
            i -= 1;
            const leaf = leaves[i];
            const inner = self.paneInnerBounds(leaf.pane, leaf.bounds);
            if (ix >= leaf.bounds.x and ix < leaf.bounds.x + leaf.bounds.width and
                iy >= leaf.bounds.y and iy < leaf.bounds.y + leaf.bounds.height)
            {
                const inner_right = inner.x + inner.width;
                const inner_bottom = inner.y + inner.height;
                const clamped_x = std.math.clamp(x, @as(f32, @floatFromInt(inner.x)), @as(f32, @floatFromInt(inner_right - 1)));
                const clamped_y = std.math.clamp(y, @as(f32, @floatFromInt(inner.y)), @as(f32, @floatFromInt(inner_bottom - 1)));
                return .{
                    .pane = leaf.pane,
                    .x = clamped_x - @as(f32, @floatFromInt(inner.x)),
                    .y = clamped_y - @as(f32, @floatFromInt(inner.y)),
                };
            }
        }
        return null;
    }

    /// Hit-test the active tab's tiled and floating dividers, and dock dividers.
    /// `radius` is the pixel slop on each side of the 2px seam line.
    /// Returns the matching DividerHit (node + its bounds) or null.
    pub fn hitTestDividerAt(self: *App, x: f32, y: f32, radius: f32) ?DividerHit {
        const mux = if (self.mux) |*m| m else return null;
        var buf: [MAX_LAYOUT_LEAVES]LayoutLeaf = undefined;
        const leaves = self.computeActiveLayout(&buf);
        var i = leaves.len;
        while (i > 0) {
            i -= 1;
            const leaf = leaves[i];
            const bounds = if (leaf.floating_frame) |frame| frame.bounds else leaf.bounds;
            if (x < @as(f32, @floatFromInt(bounds.x)) or x >= @as(f32, @floatFromInt(bounds.x + bounds.width)) or
                y < @as(f32, @floatFromInt(bounds.y)) or y >= @as(f32, @floatFromInt(bounds.y + bounds.height))) continue;
            if (leaf.floating_frame) |frame| {
                return @import("mux/layout.zig").hitTestVisibleDivider(frame.root, bounds, x, y, radius, self.cell_width_px, self.cell_height_px, true);
            }
            if (leaf.pane.is_floating) return null;
            break;
        }
        if (mux.hitTestDockDivider(self.contentBounds(), x, y, radius, self.cell_width_px, self.cell_height_px)) |hit| return hit;
        const tab = mux.activeTab() orelse return null;
        const root = tab.root_split orelse return null;
        const bounds = self.activeLayoutBounds();
        return hitTestDivider(root, bounds, x, y, radius, self.cell_width_px, self.cell_height_px);
    }

    /// Returns true if `node` is still a valid node in the active tab's split
    /// tree.  Used to guard against use-after-free when cached node pointers
    /// (`g_drag_node`, `pending_split_ratio_node`) might have been invalidated
    /// by tree mutations (pane close, tab switch, etc.).
    pub fn isSplitNodeValid(self: *App, node: *const SplitNode) bool {
        const mux = if (self.mux) |*m| m else return false;
        if (mux.dockContainsNode(node)) return true;
        const tab = mux.activeTab() orelse return false;
        if (tab.root_split) |root| if (nodeIsInTree(root, node)) return true;
        for (tab.floating_splits.items) |root| {
            if (nodeIsInTree(root, node)) return true;
        }
        return false;
    }

    /// Directly set the ratio of a split node and schedule a layout re-flow.
    pub fn setSplitNodeRatio(self: *App, node: *SplitNode, ratio: f32) void {
        std.log.info("setSplitNodeRatio queued node={x} ratio={d:.4}", .{ @intFromPtr(node), ratio });
        self.pending_split_ratio_node = node;
        self.pending_split_ratio = std.math.clamp(ratio, 0.05, 0.95);
        self.requestLayoutResize(false);
    }

    pub fn previewSplitNodeRatio(self: *App, node: *SplitNode, ratio: f32) void {
        self.markActiveSessionLayoutDirty();
        node.ratio = std.math.clamp(ratio, 0.05, 0.95);
        self.pending_drag_layout_resize = true;
        self.signalWake();
    }

    pub fn hitTestScrollbar(self: *App, x: f32, y: f32) ?ScrollbarMetrics {
        return input.hitTestScrollbar(self, x, y);
    }

    pub fn hasLiveChild(self: *App) bool {
        const pane = self.activePane() orelse return false;
        const term = pane.asTerminal() orelse return false;
        return term.hasLiveChild();
    }

    pub fn activeWorkspace(self: *App) ?*Workspace {
        if (self.mux) |*mux| return mux.activeWorkspace();
        return null;
    }

    pub fn activeTab(self: *App) ?*Tab {
        if (self.mux) |*mux| return mux.activeTab();
        return null;
    }

    pub fn activePane(self: *App) ?*Pane {
        if (self.mux) |*mux| return mux.activePane();
        return null;
    }

    pub fn tabById(self: *App, id: usize) ?*Tab {
        if (self.mux) |*mux| return mux.tabById(id);
        return null;
    }

    pub fn reloadConfig(self: *App) bool {
        if (!self.using_embedded_base_config and self.base_config_path == null and self.override_config_path == null) return false;

        // Check the same disk files as tryInitLua before disturbing the live session.
        if (self.lua) |*lua| {
            const paths = [_]?[]const u8{
                if (self.using_embedded_base_config) null else self.base_config_path,
                self.override_config_path,
            };
            for (paths) |maybe_path| {
                const path = maybe_path orelse continue;
                const diagnostic = lua.checkFile(self.allocator, path) catch |err| {
                    std.log.warn("config reload cancelled for {s}: {s}", .{ path, @errorName(err) });
                    lua.notifyError("Could not check config. Kept current settings.");
                    return false;
                };
                if (diagnostic) |message| {
                    defer self.allocator.free(message);
                    std.log.warn("config reload cancelled: {s}", .{message});
                    lua.notifyError(message);
                    return false;
                }
            }
        }

        const command_states = if (self.lua) |*lua| lua.exportCommandStates() catch |err| {
            std.log.err("config reload: could not preserve command state: {s}", .{@errorName(err)});
            return false;
        } else null;
        defer if (command_states) |value| deinitJsonValue(self.allocator, value);

        const activity_state = if (self.lua) |*lua| lua.exportActivityState() catch |err| {
            std.log.err("config reload: could not preserve activity: {s}", .{@errorName(err)});
            return false;
        } else null;
        defer if (activity_state) |value| deinitJsonValue(self.allocator, value);

        quick_select.cancel(self);

        terminal_find.close(self);
        self.find_epoch +%= 1;
        self.find_cancelled_session = 0;
        if (self.mux) |*mux| {
            var panes = mux.paneIterator();
            while (panes.next()) |pane| {
                if (pane.asTerminal()) |term| term.clipboard_read.revoke(self.allocator);
            }
        }

        const old_window_width = self.config.window_width;
        const old_window_height = self.config.window_height;
        const old_cell_width = self.cell_width_px;
        const old_cell_height = self.cell_height_px;
        const old_ui_cell_width = self.ui_cell_width_px;
        const old_ui_cell_height = self.ui_cell_height_px;

        self.config.deinit();
        self.config = Config.init(self.allocator);
        self.invalidateCachedBarLayouts();

        if (self.lua) |*lua| {
            @import("app/lua_panes.zig").beforeReload(self);
            lua.deinit();
            self.lua = null;
        }

        self.tryInitLua();
        if (self.lua == null) return false;
        std.log.info("config: command_timing={}", .{self.config.command_timing});
        cmd_ipc.syncCommandTimingEnv(self);

        if (self.lua) |*lua| lua.markGuiReady();
        // The OS window keeps its size across reload, so keep the live size
        // even when the config sets window_width/window_height.
        if (old_window_width != 0) self.config.window_width = old_window_width;
        if (old_window_height != 0) self.config.window_height = old_window_height;
        self.cell_width_px = @max(1, old_cell_width);
        self.cell_height_px = @max(1, old_cell_height);
        self.ui_cell_width_px = @max(1, old_ui_cell_width);
        self.ui_cell_height_px = @max(1, old_ui_cell_height);

        if (self.ghostty) |*runtime| {
            if (self.mux) |*mux| {
                var panes = mux.paneIterator();
                while (panes.next()) |pane| {
                    pane.applyTerminalConfig(runtime, &self.config);
                    pane.refreshTitle(runtime, self.config.windowTitle(), self.config.shellForDomain(if (pane.domainName().len > 0) pane.domainName() else null) catch self.config.shellOrDefault());
                    _ = pane.refreshCwd();
                }
                if (mux.activePane()) |active| {
                    registerTerminalCallbacks(runtime, active);
                }
            }
            self.pending_renderer_refresh = self.config.backend == .sokol or self.config.backend == .webgpu;
            self.resize(self.config.window_width, self.config.window_height);
            self.requestLayoutResize(true);
        }

        const window_title = self.windowTitleCString();
        sapp_set_window_title(&window_title);

        if (self.lua) |*lua| {
            self.registerLuaCallbacks(lua);
            if (command_states) |value| lua.restoreCommandStates(value) catch |err| {
                std.log.err("config reload: could not restore command state: {s}", .{@errorName(err)});
                return false;
            };
            if (activity_state) |value| lua.restoreActivityState(value) catch |err| {
                std.log.err("config reload: could not restore activity: {s}", .{@errorName(err)});
                return false;
            };
        }
        @import("app/lua_panes.zig").restoreAll(self);
        self.session_takeover_seen = null; // The reloaded UI has no card yet.
        self.emitLuaBuiltInEvent("config:reloaded", .none);
        return true;
    }

    fn drainConfigWatchFlag(self: *App) void {
        if (self.config_watch_reload_flag.load(.acquire)) {
            self.config_watch_reload_flag.store(false, .release);
            std.log.info("config change detected by watcher", .{});
            _ = self.enqueueMouse(.reload_config);
        }
    }

    fn startConfigWatcher(self: *App) void {
        const has_watch_dirs = self.config.watch_dirs.items.len > 0;
        const has_config_file = self.base_config_path != null or self.override_config_path != null;
        if (!has_watch_dirs and !has_config_file) return;

        const watcher = ConfigWatcher.create(self.allocator, &self.config_watch_reload_flag) catch |err| {
            std.log.err("config watcher init failed: {s}", .{@errorName(err)});
            return;
        };
        for (self.config.watch_dirs.items) |dir| {
            watcher.watch(dir) catch |err| {
                std.log.warn("watch_dir add failed: {s} err={s}", .{ dir, @errorName(err) });
            };
        }
        if (self.base_config_path) |path| {
            watcher.watchFile(path) catch |err| {
                std.log.warn("base config watch failed: {s} err={s}", .{ path, @errorName(err) });
            };
        }
        if (self.override_config_path) |path| {
            watcher.watchFile(path) catch |err| {
                std.log.warn("override config watch failed: {s} err={s}", .{ path, @errorName(err) });
            };
        }
        self.config_watcher = watcher;
    }

    /// Dock leaves first, then the active tab's leaves.
    pub fn computeActiveLayout(self: *App, out: []LayoutLeaf) []LayoutLeaf {
        return self.layoutContent(self.contentBounds(), out);
    }

    pub fn layoutContent(self: *App, content: PaneBounds, out: []LayoutLeaf) []LayoutLeaf {
        const tab = if (self.mux) |*mux| mux.activeTab() else null;
        return self.layoutContentForTab(content, tab, out);
    }

    pub fn layoutContentForTab(self: *App, content: PaneBounds, requested_tab: ?*@import("mux.zig").Tab, out: []LayoutLeaf) []LayoutLeaf {
        const mux = if (self.mux) |*m| m else return out[0..0];
        var bounds = content;
        var written: usize = 0;
        mux.layoutDocks(&bounds, out, &written, self.cell_width_px, self.cell_height_px);
        const header = self.dockHeaderHeight();
        for (out[0..written]) |*leaf| mux_mod.reserveDockHeader(leaf, header);
        const tab = requested_tab orelse return out[0..written];
        const tab_leaves = tab.computeLayoutInBounds(bounds, out[written..], self.cell_width_px, self.cell_height_px);
        return out[0 .. written + tab_leaves.len];
    }

    /// Height of the title strip above each docked pane; 0 when disabled.
    pub fn dockHeaderHeight(self: *const App) u32 {
        return if (self.config.dock_header.enabled) self.ui_cell_height_px else 0;
    }

    /// The active tab's region: the content area minus the visible docks.
    pub fn activeLayoutBounds(self: *App) PaneBounds {
        var bounds = self.contentBounds();
        if (self.mux) |*mux| {
            var scratch: [8]LayoutLeaf = undefined;
            var written: usize = 0;
            mux.layoutDocks(&bounds, &scratch, &written, self.cell_width_px, self.cell_height_px);
        }
        return bounds;
    }

    /// Window area below the bars and outside the reserved sidebar.
    pub fn contentBounds(self: *App) PaneBounds {
        return self.contentBoundsFor(self.config.window_width, self.config.window_height);
    }

    fn contentBoundsFor(self: *App, window_width: u32, window_height: u32) PaneBounds {
        const tbh = self.tabBarHeight();
        const bbh = self.bottomBarHeight();
        const height = if (window_height > tbh + bbh) window_height - tbh - bbh else 1;
        const sidebar = self.sidebarLayout();
        const left_inset = if (sidebar != null and sidebar.?.reserve and sidebar.?.side == .left)
            self.sidebarReservedWidthPx(sidebar.?)
        else
            0;
        const right_inset = if (sidebar != null and sidebar.?.reserve and sidebar.?.side == .right)
            self.sidebarReservedWidthPx(sidebar.?)
        else
            0;
        const width = if (window_width > left_inset + right_inset)
            window_width - left_inset - right_inset
        else
            1;
        return .{
            .x = left_inset,
            .y = tbh,
            .width = width,
            .height = height,
        };
    }

    pub fn sidebarLayout(self: *App) ?SidebarLayout {
        if (self.cached_bar_layouts_dirty) self.refreshCachedBarLayouts();
        if (self.cached_sidebar_layout) |layout| return layout;
        return null;
    }

    pub fn sidebarReservedWidthPx(self: *App, sidebar: SidebarLayout) u32 {
        if (!sidebar.reserve or sidebar.width_cols == 0) return 0;
        const cols_u32 = std.math.cast(u32, sidebar.width_cols) orelse std.math.maxInt(u32);
        const base = cols_u32 * self.ui_cell_width_px;
        return @min(self.config.window_width, base + self.ui_cell_width_px);
    }

    pub fn activeTitle(self: *App) []const u8 {
        if (self.activePane()) |pane| {
            if (pane.title.len > 0) return pane.title;
        }
        return self.config.windowTitle();
    }

    pub fn windowTitleCString(self: *App) [256:0]u8 {
        const agent = if (self.activePane()) |pane|
            if (pane.asTerminalConst()) |term| term.usesAgent() else false
        else
            false;
        return text_helpers.windowTitleCString(self.activeTitle(), agent);
    }

    /// Height in pixels of the shared top bar. 0 when hidden.
    pub fn tabBarHeight(self: *App) u32 {
        if (!self.shouldShowTopBar()) return 0;
        if (self.topBarLayout()) |layout| return layout.height_px;
        if (self.config.top_bar_height > 0) return self.config.top_bar_height;
        return (self.ui_cell_height_px * 3 / 2 + 1) & ~@as(u32, 1);
    }

    pub fn shouldShowTopBar(self: *App) bool {
        return switch (self.config.top_bar_mode) {
            .always => true,
            .tabs => self.tabCount() > 1,
        };
    }

    pub fn topBarLayout(self: *App) ?TopBarLayout {
        if (!self.shouldShowTopBar()) return null;
        if (self.cached_bar_layouts_dirty) self.refreshCachedBarLayouts();
        if (self.cached_top_bar_layout) |layout| return layout;
        if (self.config.top_bar_height == 0) return null;
        return .{ .height_px = self.config.top_bar_height };
    }

    pub fn bottomBarLayout(self: *App) ?BottomBarLayout {
        if (!self.config.bottom_bar_show) return null;
        if (self.bottombar_cache_dirty) self.cached_bar_layouts_dirty = true;
        if (self.cached_bar_layouts_dirty) self.refreshCachedBarLayouts();
        if (self.cached_bottom_bar_layout) |layout| return layout;
        if (self.config.bottom_bar_height == 0) return null;
        return .{ .height_px = self.config.bottom_bar_height };
    }

    fn refreshCachedBarLayouts(self: *App) void {
        self.cached_bar_layouts_dirty = false;
        self.cached_sidebar_layout = null;
        self.cached_top_bar_layout = null;
        self.cached_bottom_bar_layout = null;
        if (self.lua) |*lua| {
            self.cached_sidebar_layout = lua.resolveSidebarLayout();
            if (self.shouldShowTopBar()) self.cached_top_bar_layout = lua.resolveTopBarLayout();
            if (self.config.bottom_bar_show) self.cached_bottom_bar_layout = lua.resolveBottomBarLayout();
        }
    }

    pub fn bottomBarHeight(self: *App) u32 {
        if (self.bottomBarLayout()) |layout| return layout.height_px;
        return 0;
    }

    pub fn shouldDrawWorkspaceSwitcher(self: *App) bool {
        return mux_ops.workspaceCount(
            self,
        ) > 0;
    }

    pub fn tabCount(self: *App) usize {
        if (self.mux) |*mux| return mux.tabCount();
        return 0;
    }

    pub fn topBarTitle(self: *App, index: usize, hover_close: bool, out_buf: []u8) []const u8 {
        const fallback = mux_ops.tabTitle(self, index);
        if (self.lua) |*lua| {
            return lua.resolveTopBarTitle(
                index,
                index == mux_ops.activeTabIndex(
                    self,
                ),
                self.hovered_tab_index != null and self.hovered_tab_index.? == index,
                hover_close,
                fallback,
                out_buf,
            ).text;
        }
        return fallback;
    }

    pub fn topBarTitleSegment(self: *App, index: usize, hover_close: bool, out_buf: []u8) bar.Segment {
        const fallback = mux_ops.tabTitle(self, index);
        if (self.lua) |*lua| {
            return lua.resolveTopBarTitle(
                index,
                index == mux_ops.activeTabIndex(
                    self,
                ),
                self.hovered_tab_index != null and self.hovered_tab_index.? == index,
                hover_close,
                fallback,
                out_buf,
            );
        }
        return .{ .text = fallback };
    }

    pub fn workspaceName(self: *App, index: usize, out_buf: []u8) []const u8 {
        if (self.mux) |*mux| {
            if (index < mux.workspaces.items.len) return mux.workspaces.items[index].title();
        }
        return std.fmt.bufPrint(out_buf, "workspace {d}", .{index + 1}) catch "workspace";
    }

    pub fn workspaceId(self: *App, index: usize) usize {
        if (self.mux) |*mux| {
            if (index < mux.workspaces.items.len) return mux.workspaces.items[index].id;
        }
        return 0;
    }

    pub fn hasCustomTopBarTabs(self: *App) bool {
        if (self.lua) |*lua| return lua.hasTopBarFormatter();
        return false;
    }

    pub fn hasCustomWorkspaceTitle(self: *App) bool {
        if (self.lua) |*lua| return lua.hasWorkspaceTitleFormatter();
        return false;
    }

    pub fn topBarStatus(self: *App, side: bar.Side, segments: []bar.Segment, text_buf: []u8) []bar.Segment {
        if (self.lua) |*lua| {
            return lua.resolveTopBarStatus(side, segments, text_buf, mux_ops.activeTabIndex(
                self,
            ), self.tabCount());
        }
        return segments[0..0];
    }

    pub fn updateTopBarHover(self: *App, mouse_x: f32, mouse_y: f32, window_width: f32, close_w: f32) void {
        _ = mouse_x;
        _ = mouse_y;
        _ = window_width;
        _ = close_w;
        self.hovered_tab_index = null;
        self.hovered_close_tab_index = null;
    }

    const ConfigPaths = struct {
        base: ?[]u8 = null,
        override: ?[]u8 = null,
        use_embedded_base: bool = false,
    };

    fn resolveConfigPaths(self: *App, override: ?[]const u8) !ConfigPaths {
        var result = ConfigPaths{};

        const fallback = platform.projectFallbackConfigPath();
        if (try platform.resolveRelativeToExe(self.allocator, fallback)) |exe_relative| {
            errdefer self.allocator.free(exe_relative);
            if (pathExists(exe_relative)) {
                result.base = exe_relative;
            } else {
                self.allocator.free(exe_relative);
                if (pathExists(fallback)) {
                    result.base = try self.allocator.dupe(u8, fallback);
                } else {
                    result.use_embedded_base = true;
                }
            }
        } else if (pathExists(fallback)) {
            result.base = try self.allocator.dupe(u8, fallback);
        } else {
            result.use_embedded_base = true;
        }

        if (override) |path| {
            result.override = try self.allocator.dupe(u8, path);
            return result;
        }

        if (platform.envConfigOverride(self.allocator)) |path| {
            result.override = path;
            return result;
        }

        const user_path = try platform.defaultConfigPath(self.allocator);
        errdefer self.allocator.free(user_path);
        if (pathExists(user_path) and (result.base == null or !std.mem.eql(u8, user_path, result.base.?))) {
            result.override = user_path;
            return result;
        }
        self.allocator.free(user_path);

        return result;
    }

    pub fn flushPendingSessionBorrowers(self: *App) void {
        session_borrowers.flush(self);
    }

    fn flushPendingResize(self: *App) void {
        if (!self.pending_resize) return;
        self.pending_resize = false;
        self.resize(self.pending_width, self.pending_height);
    }

    fn flushPendingLayoutResize(self: *App) void {
        if (self.pending_drag_layout_resize) {
            self.pending_drag_layout_resize = false;
            if (self.ghostty) |*runtime| {
                self.resizeAllPanes(runtime, self.config.window_width, self.config.window_height, false, true);
            }
        }
        if (!self.pending_layout_resize) return;
        const recreate_render_helpers = self.pending_layout_recreate_render_helpers;
        self.pending_layout_resize = false;
        self.pending_layout_recreate_render_helpers = false;
        if (self.pending_split_ratio_node) |node| {
            // Validate the cached node pointer is still in the active tree
            // before dereferencing it.  Tree mutations can free the node.
            if (self.isSplitNodeValid(node)) {
                node.ratio = self.pending_split_ratio;
            } else {
                std.log.warn("flushPendingLayoutResize: split node no longer valid, skipping ratio update", .{});
            }
            self.pending_split_ratio_node = null;
        }
        if (self.pending_post_split_snap) |pending| {
            if (self.isSplitNodeValid(pending.node)) {
                const mux = if (self.mux) |*m| m else null;
                if (mux) |*value| {
                    if (value.*.activeSplitRoot()) |root| {
                        const bounds = self.activeLayoutBounds();
                        if (mux_mod.boundsForNode(root, pending.node, bounds, self.cell_width_px, self.cell_height_px)) |node_bounds| {
                            const corrected_new_ratio = mux_ops.snapSplitRatio(self, pending.ratio, pending.node.direction, .{ .x = 0, .y = 0, .width = node_bounds.width, .height = node_bounds.height });
                            pending.node.ratio = std.math.clamp(1.0 - corrected_new_ratio, 0.05, 0.95);
                        }
                    }
                }
            }
            self.pending_post_split_snap = null;
        }
        if (self.ghostty) |*runtime| {
            self.resizeAllPanes(runtime, self.config.window_width, self.config.window_height, recreate_render_helpers, false);
        }
    }

    fn tickPanes(self: *App, runtime: *GhosttyRuntime) !void {
        session_open.pump(self);
        session_query.pump(self);
        mux_ops.pumpSessionControllers(self, runtime);
        var has_dead = false;
        var automation_changed = false;
        var next_idle_render_poll_ns: i128 = 0;
        var next_cursor_blink_ns: i128 = 0;
        if (self.mux) |*mux| {
            const active_pane = mux.activePane();
            var visible_buf: [MAX_LAYOUT_LEAVES]LayoutLeaf = undefined;
            const visible = self.computeActiveLayout(&visible_buf);
            const now = io.nanoTimestamp();
            const interacting = (self.last_input_activity_ns != 0 and now - self.last_input_activity_ns < PTY_RECENT_ACTIVITY_NS) or
                (self.last_resize_activity_ns != 0 and now - self.last_resize_activity_ns < PTY_RECENT_ACTIVITY_NS) or self.previous_frame_slow;
            var visible_budget = PtyBudget{ .bytes = 256 * 1024, .nanoseconds = if (interacting) 500_000 else 2_000_000, .panes = 0 };
            var hidden_budget = PtyBudget{
                .bytes = if (interacting) (if (self.frame_count % 2 == 0) @as(usize, 16 * 1024) else 0) else 256 * 1024,
                .nanoseconds = if (interacting) 500_000 else 1_000_000,
                .panes = 0,
            };
            // Rebuild visibility for this tick, even when the frame counter
            // hasn't advanced (for example during startup or a tab switch).
            var count_panes = mux.paneIterator();
            while (count_panes.next()) |pane| {
                pane.visible_for_pty_tick = false;
                if (pane != active_pane and pane.isTerminal()) hidden_budget.panes += 1;
            }
            visible_budget.panes = markVisibleTerminals(visible, active_pane);
            hidden_budget.panes -= visible_budget.panes;
            var panes = mux.paneIteratorActiveFirst();
            var pane_idx: usize = 0;
            var total_pty_read_ns: i128 = 0;
            var total_terminal_write_ns: i128 = 0;
            var total_terminal_write_bytes: usize = 0;
            var total_terminal_write_chunks: usize = 0;
            var total_renderstate_ns: i128 = 0;
            var total_title_ns: i128 = 0;
            var total_cwd_ns: i128 = 0;
            var total_scrollbar_ns: i128 = 0;
            var total_has_pending_ns: i128 = 0;
            var total_sanitize_ns: i128 = 0;
            var total_child_alive_ns: i128 = 0;
            var total_encoder_sync_ns: i128 = 0;
            while (panes.next()) |pane| {
                const pane_is_active = active_pane == pane;
                pane.program_status.setFocused(pane_is_active);
                const term = pane.asTerminal() orelse continue;
                const pane_has_keyboard_focus = pane_is_active and self.window_focused and !self.overlay_keyboard_focused;
                if (!pane_has_keyboard_focus) term.clipboard_read.revoke(self.allocator);
                term.clipboard_read.expire(self.allocator, io.nanoTimestamp());
                const active_screen_before = term.active_screen;
                const pane_is_visible = pane.visible_for_pty_tick;
                const background_budget = if (pane_is_visible) &visible_budget else &hidden_budget;
                const pty_read_loops: usize = (pane_mod.PTY_HARD_BYTE_LIMIT + pane_mod.PTY_PARSE_CHUNK_BYTES - 1) / pane_mod.PTY_PARSE_CHUNK_BYTES;
                const pty_read_bytes: usize = if (pane_is_active) pane_mod.PTY_HARD_BYTE_LIMIT else background_budget.byteQuota();
                const pending_output_bytes: usize = if (pane_is_active) blk: {
                    const deferred_output_bytes = term.boot_output.items.len +| term.pending_terminal_inject.items.len;
                    break :blk term.pendingPtyOutputBytes() +| deferred_output_bytes;
                } else 0;
                const pty_now_ns = io.nanoTimestamp();
                const recent_pty_output = term.last_pty_output_ns != 0 and pty_now_ns - term.last_pty_output_ns < PTY_RECENT_OUTPUT_NS;
                const recent_input = self.last_input_activity_ns != 0 and pty_now_ns - self.last_input_activity_ns < PTY_RECENT_ACTIVITY_NS;
                const recent_resize = self.last_resize_activity_ns != 0 and pty_now_ns - self.last_resize_activity_ns < PTY_RECENT_ACTIVITY_NS;
                const use_pressure_chunk = pane_is_active and !recent_input and !recent_resize and
                    (pending_output_bytes >= PTY_READER_PRESSURE_BYTES or recent_pty_output);
                const pty_parse_chunk_bytes = if (use_pressure_chunk)
                    pane_mod.PTY_PRESSURE_PARSE_CHUNK_BYTES
                else
                    pane_mod.PTY_PARSE_CHUNK_BYTES;
                const pty_budget_ns: i128 = if (pane_is_active)
                    selectPtyBudgetNs(pty_now_ns, self.last_input_activity_ns, self.last_resize_activity_ns, term.last_pty_output_ns, self.previous_frame_slow, pending_output_bytes)
                else if (pty_read_bytes > 0)
                    background_budget.timeQuota()
                else
                    0;
                term.synchronized_output_enabled = self.config.synchronized_output;
                if (!self.config.synchronized_output) term.synchronized_output_active = false;
                const poll_start_ns = io.nanoTimestamp();
                if (term.pty) |*pty| pty.setFocused(pane_is_active);
                const pty_bytes_read = term.pollPty(pane, runtime, pty_read_loops, pty_read_bytes, pty_budget_ns, pty_parse_chunk_bytes, self.config.debug_overlay) catch |err| result: {
                    std.log.err("pane pollPty error: {s}", .{@errorName(err)});
                    break :result 0;
                };
                if (!pane_is_active) {
                    background_budget.consume(pty_bytes_read, io.nanoTimestamp() - poll_start_ns);
                } else if (self.config.debug_overlay) {
                    debug_timing.setActivePty(
                        term.pendingPtyOutputBytes() +| term.boot_output.items.len +| term.pending_terminal_inject.items.len,
                        pty_bytes_read,
                        pty_budget_ns,
                        io.nanoTimestamp() - poll_start_ns,
                        recent_input or recent_resize,
                    );
                }
                const sync_now_ns = io.nanoTimestamp();
                if (term.clipboard_read.takePrompt()) |generation| {
                    if (pane_has_keyboard_focus and self.lua != null) {
                        self.emitLuaBuiltInEvent("term:clipboard_read_requested", .{ .clipboard_read_request = .{
                            .pane_id = pane.id,
                            .generation = generation,
                        } });
                    } else {
                        term.clipboard_read.revoke(self.allocator);
                    }
                }
                if (term.expireRenderHold(runtime, sync_now_ns, SYNCHRONIZED_OUTPUT_TIMEOUT_NS)) {
                    pane.render_dirty = .full;
                    std.log.warn("pane synchronized output timeout pane={x}; forcing render", .{pane.id});
                }
                if (term.synchronized_output_active) {
                    const sync_deadline_ns = term.synchronized_output_started_ns + SYNCHRONIZED_OUTPUT_TIMEOUT_NS;
                    if (next_idle_render_poll_ns == 0 or sync_deadline_ns < next_idle_render_poll_ns) {
                        next_idle_render_poll_ns = sync_deadline_ns;
                    }
                }
                if (term.active_screen != active_screen_before) {
                    automation_changed = true;
                    term.pending_alt_screen_nudge = self.config.alternate_screen_resize_nudge and
                        term.active_screen == @backingInt(ghostty.TerminalScreen.alternate);
                    term.alt_screen_nudge_quiet_ticks = 0;
                    term.alt_screen_nudge_not_before_ns = if (term.pending_alt_screen_nudge)
                        io.nanoTimestamp() + ALT_SCREEN_NUDGE_DELAY_NS
                    else
                        0;
                    self.requestLayoutResize(false);
                }
                if (!term.hasLiveChild()) pane.program_status.childExited(self.allocator);
                if (pane.program_status.dirty) {
                    pane.program_status.dirty = false;
                    automation_changed = true;
                    self.topbar_cache_dirty = true;
                    self.emitLuaBuiltInEvent("term:program_status_changed", .{ .pane_id = pane.id });
                    _ = self.automation_events.publish(.{ .kind = "status_changed", .pane_id = pane.id });
                }
                const had_pty_output_this_tick = term.pty_received_data;
                const had_notifications = term.osc99_notifications.hasNotifications();
                if (had_pty_output_this_tick or pane.title_dirty or pane.cwd_dirty or pane.bell_dirty or had_notifications) automation_changed = true;
                total_pty_read_ns += term.last_pty_read_ns;
                total_terminal_write_ns += term.last_terminal_write_ns;
                total_terminal_write_bytes += term.last_terminal_write_bytes;
                total_terminal_write_chunks += term.last_terminal_write_chunks;
                total_has_pending_ns += term.last_has_pending_ns;
                total_sanitize_ns += term.last_sanitize_ns;
                total_child_alive_ns += term.last_child_alive_ns;
                total_encoder_sync_ns += term.last_encoder_sync_ns;
                if (pane.title_dirty) {
                    const start_ns = if (self.config.debug_overlay) io.nanoTimestamp() else 0;
                    const old_title = self.allocator.dupe(u8, pane.title) catch null;
                    defer if (old_title) |value| self.allocator.free(value);
                    pane.refreshTitle(runtime, self.config.windowTitle(), self.config.shellForDomain(if (term.domain_name.len > 0) term.domain_name else null) catch self.config.shellOrDefault());
                    self.emitLuaBuiltInEvent("term:title_changed", .{ .pane_title_changed = .{
                        .pane_id = pane.id,
                        .old_title = if (old_title) |value| value else "",
                        .new_title = pane.title,
                    } });
                    if (self.config.debug_overlay) total_title_ns += io.nanoTimestamp() - start_ns;
                }
                if (pane.cwd_dirty) {
                    const start_ns = if (self.config.debug_overlay) io.nanoTimestamp() else 0;
                    const old_cwd = self.allocator.dupe(u8, pane.cwd) catch null;
                    defer if (old_cwd) |value| self.allocator.free(value);
                    if (pane.refreshCwd()) {
                        self.emitLuaBuiltInEvent("term:cwd_changed", .{ .pane_cwd_changed = .{
                            .pane_id = pane.id,
                            .old_cwd = if (old_cwd) |value| value else "",
                            .new_cwd = pane.cwd,
                        } });
                    }
                    if (self.config.debug_overlay) total_cwd_ns += io.nanoTimestamp() - start_ns;
                }
                while (term.osc99_notifications.popNotification()) |notification_value| {
                    var notification = notification_value;
                    defer notification.deinit(self.allocator);
                    const now_notification_ns = io.nanoTimestamp();
                    if (notification.close) {
                        self.emitLuaBuiltInEvent("term:notification", .{ .term_notification = .{
                            .pane_id = pane.id,
                            .title = "",
                            .message = "",
                            .level = @tagName(notification.level),
                            .id = notification.id,
                            .ttl_ms = null,
                            .close = true,
                        } });
                        continue;
                    }
                    if (self.config.bell.visual) {
                        pane.bell_active = true;
                        pane.bell_started_at_ns = now_notification_ns;
                        pane.bell_flash_color = notification.level.color();
                    }
                    if (self.activePane() != pane) pane.has_bell_attention = true;
                    self.last_visual_activity_ns = now_notification_ns;
                    self.topbar_cache_dirty = true;
                    self.emitLuaBuiltInEvent("term:notification", .{ .term_notification = .{
                        .pane_id = pane.id,
                        .title = notification.title,
                        .message = notification.message,
                        .level = @tagName(notification.level),
                        .id = notification.id,
                        .ttl_ms = notification.ttl_ms,
                        .close = false,
                    } });
                }
                if (pane.bell_dirty) {
                    pane.bell_dirty = false;
                    if (pane.bell_sound_pending and self.config.bell.audible) self.playAudioCue(.bell, self.config.bell.sound_path);
                    pane.bell_sound_pending = false;
                    const now_bell_ns = io.nanoTimestamp();
                    if (self.config.bell.visual) {
                        pane.bell_active = true;
                        pane.bell_started_at_ns = now_bell_ns;
                    } else {
                        pane.bell_flash_color = null;
                    }
                    const is_focused = (self.activePane() == pane);
                    if (!is_focused) pane.has_bell_attention = true;
                    self.last_visual_activity_ns = now_bell_ns;
                    // Tab labels may render an attention marker, so force the
                    // top bar to re-layout on the next frame.
                    self.topbar_cache_dirty = true;
                    self.emitLuaBuiltInEvent("term:bell", .{ .pane_id = pane.id });
                }
                if (pane.bell_active) {
                    const now_bell_ns = io.nanoTimestamp();
                    const duration_ns: i128 = @as(i128, @intCast(self.config.bell.visual_duration_ms)) * std.time.ns_per_ms;
                    if (now_bell_ns - pane.bell_started_at_ns >= duration_ns) {
                        pane.bell_active = false;
                        pane.bell_flash_color = null;
                    } else {
                        // hasVisualActivity() already wakes the render loop for
                        // every frame while bell_active is set, and the flash
                        // overlay is drawn on top of the (possibly cached) pane
                        // content, so we don't need to invalidate the pane
                        // render cache here.
                        self.last_visual_activity_ns = now_bell_ns;
                    }
                }
                if (!term.render_state_ready) {
                    pane_idx += 1;
                    continue;
                }
                const now_ns = io.nanoTimestamp();
                const is_active = pane_is_active;
                // Hidden panes still parse PTY output, but nobody sees their
                // animations or idle state until they are shown again.
                if (pane_is_visible) {
                    if (term.tickImageAnimation(runtime, now_ns)) pane.render_dirty = .full;
                    if (!term.synchronized_output_active and term.image_animation_deadline_ns != 0) {
                        next_idle_render_poll_ns = input.minWakeNs(next_idle_render_poll_ns, term.image_animation_deadline_ns);
                    }
                }
                // Ghostty-managed idle state (primarily cursor blink) does not
                // need a 60 Hz poll. Poll the active pane at a modest cadence so
                // idle windows do not burn CPU just to discover blink changes.
                const idle_poll_ns: i128 = if (is_active) 33_000_000 else 100_000_000;
                const pane_idle_deadline_ns = term.last_render_state_update_ns + idle_poll_ns;
                const idle_poll_due = pane_is_visible and now_ns - term.last_render_state_update_ns >= idle_poll_ns;
                const needs_update = if (term.synchronized_output_active)
                    term.render_state_fresh
                else
                    term.pty_received_data or
                        pane.render_dirty != .false_value or
                        idle_poll_due;
                if (needs_update) {
                    const renderstate_start_ns = if (self.config.debug_overlay) io.nanoTimestamp() else 0;
                    if (term.render_state_fresh) {
                        term.render_state_fresh = false;
                        term.pty_received_data = false;
                    } else {
                        term.pty_received_data = false;
                        term.last_render_state_update_ns = now_ns;
                        runtime.clearRenderStateDirty(term.render_state);
                        runtime.updateRenderState(term.render_state, term.terminal) catch |err| {
                            std.log.err("pane updateRenderState error: {s}", .{@errorName(err)});
                        };
                    }
                    if (self.config.debug_overlay) total_renderstate_ns += io.nanoTimestamp() - renderstate_start_ns;
                    const post_dirty = runtime.getRenderStateDirty(term.render_state) orelse .true_value;
                    if (self.config.debug_terminal_trace and pane_is_active) {
                        const cursor_pos = runtime.cursorPos(term.render_state);
                        std.log.info("terminal-trace render-state pane={x} fresh={} pty_received={} render_dirty_before={s} post_dirty={s} cursor_visible={} cursor_blinking={} cursor_password={} cursor_style={s} cursor_pos={any}", .{
                            pane.id,
                            term.render_state_fresh,
                            term.pty_received_data,
                            @tagName(pane.render_dirty),
                            @tagName(post_dirty),
                            runtime.cursorVisible(term.render_state),
                            runtime.cursorBlinking(term.render_state),
                            runtime.cursorPasswordInput(term.render_state),
                            @tagName(runtime.cursorVisualStyle(term.render_state)),
                            cursor_pos,
                        });
                    }
                    if (@backingInt(post_dirty) > @backingInt(pane.render_dirty)) {
                        pane.render_dirty = post_dirty;
                    }
                    if (self.copy_mode_active and self.copy_mode_pane == pane and !self.copy_mode_needs_refresh) {
                        copy_mode.refreshCopyModeVisibleSlice(self, pane) catch {};
                    }
                    if (builtin.os.tag != .windows and term.logged_first_pty_read and pane.title.len == 0) {
                        if (runtime.cursorPos(term.render_state)) |cp| {
                            std.log.info("linux startup cursor row={d} col={d} render_rows={d} render_cols={d}", .{
                                cp.y,
                                cp.x,
                                runtime.renderStateRows(term.render_state) orelse 0,
                                runtime.renderStateCols(term.render_state) orelse 0,
                            });
                        }
                    }
                    const scrollbar_start_ns = if (self.config.debug_overlay) io.nanoTimestamp() else 0;
                    _ = scroll.refreshPaneScrollbar(self, runtime, pane);
                    if (self.config.debug_overlay) total_scrollbar_ns += io.nanoTimestamp() - scrollbar_start_ns;
                    if (self.hovered_hyperlink != null and self.hovered_hyperlink.?.pane == pane) {
                        self.hover_probe_dirty = true;
                    }
                } else if (pane_is_visible and !term.synchronized_output_active and term.last_render_state_update_ns != 0) {
                    if (next_idle_render_poll_ns == 0 or pane_idle_deadline_ns < next_idle_render_poll_ns) {
                        next_idle_render_poll_ns = pane_idle_deadline_ns;
                    }
                }
                if (is_active and !self.overlay_keyboard_focused) {
                    next_cursor_blink_ns = terminal_render_app.nextCursorBlinkNs(runtime, term.render_state, pane, self, now_ns) orelse 0;
                }
                if (term.pending_alt_screen_nudge) {
                    if (term.active_screen != @backingInt(ghostty.TerminalScreen.alternate)) {
                        term.pending_alt_screen_nudge = false;
                        term.alt_screen_nudge_quiet_ticks = 0;
                        term.alt_screen_nudge_not_before_ns = 0;
                    } else if (now_ns < term.alt_screen_nudge_not_before_ns) {
                        term.alt_screen_nudge_quiet_ticks = 0;
                        self.last_visual_activity_ns = now_ns;
                    } else if (self.pending_resize or self.pending_layout_resize or self.pending_drag_layout_resize) {
                        term.alt_screen_nudge_quiet_ticks = 0;
                        self.last_visual_activity_ns = now_ns;
                    } else if (had_pty_output_this_tick) {
                        term.alt_screen_nudge_quiet_ticks = 0;
                        self.last_visual_activity_ns = now_ns;
                    } else {
                        term.alt_screen_nudge_quiet_ticks +|= 1;
                        if (term.alt_screen_nudge_quiet_ticks >= 3) {
                            std.log.info("app: pane alt-screen repaint nudge pane={x} rows={d} cols={d}", .{
                                pane.id,
                                pane.rows,
                                pane.cols,
                            });
                            term.nudgeTerminal(pane, runtime, self.cell_width_px, self.cell_height_px);
                            term.pending_alt_screen_nudge = false;
                            term.alt_screen_nudge_quiet_ticks = 0;
                            term.alt_screen_nudge_not_before_ns = 0;
                            self.last_visual_activity_ns = now_ns;
                        } else {
                            self.last_visual_activity_ns = now_ns;
                        }
                    }
                }
                term.tickCompression(runtime, now_ns);
                if (term.compression_deadline_ns != 0 and
                    (next_idle_render_poll_ns == 0 or term.compression_deadline_ns < next_idle_render_poll_ns))
                {
                    next_idle_render_poll_ns = term.compression_deadline_ns;
                }
                if (!term.hasLiveChild()) {
                    pane_lifecycle.exited(self, pane);
                    if (!term.retain_on_exit) has_dead = true;
                }
                pane_idx += 1;
            }
            debug_timing.setTickDetailTimes(
                @as(f32, @floatFromInt(total_pty_read_ns)) / 1_000_000.0,
                @as(f32, @floatFromInt(total_terminal_write_ns)) / 1_000_000.0,
                @as(f32, @floatFromInt(total_renderstate_ns)) / 1_000_000.0,
            );
            debug_timing.setTickWriteShape(
                @intCast(@min(total_terminal_write_bytes, std.math.maxInt(u32))),
                @intCast(@min(total_terminal_write_chunks, std.math.maxInt(u32))),
            );
            debug_timing.setTickPaneDetailTimes(
                @as(f32, @floatFromInt(total_title_ns)) / 1_000_000.0,
                @as(f32, @floatFromInt(total_cwd_ns)) / 1_000_000.0,
                @as(f32, @floatFromInt(total_scrollbar_ns)) / 1_000_000.0,
            );
            debug_timing.setPollPtyDetailTimes(
                @as(f32, @floatFromInt(total_has_pending_ns)) / 1_000_000.0,
                @as(f32, @floatFromInt(total_sanitize_ns)) / 1_000_000.0,
                @as(f32, @floatFromInt(total_child_alive_ns)) / 1_000_000.0,
                @as(f32, @floatFromInt(total_encoder_sync_ns)) / 1_000_000.0,
            );
        }

        // Pane parsing above may have freed queue space or completed snapshot
        // history. Retry transport dispatch once before the next GUI frame.
        mux_ops.pumpSessionControllers(self, runtime);

        if (has_dead) {
            if (self.mux) |*mux| {
                const should_quit = mux.closeDeadPanes(runtime);
                if (should_quit) {
                    mux_ops.quitOnWorkspaceRemoved(self, mux, "app: last pane closed, quitting");
                    return;
                }
                mux_ops.emitWorkspaceClosedIfRemoved(self, mux);
                // Re-register callbacks for the (possibly new) active pane so
                // write/size/title events are routed correctly.
                if (mux.activePane()) |active| {
                    registerTerminalCallbacks(runtime, active);
                }
                self.emitLuaBuiltInEvent("workspace:changed", .{ .workspace_index = mux.activeWorkspaceIndex() });
                if (mux.activeTab()) |tab| {
                    self.emitLuaBuiltInEvent("term:tab_activated", .{ .tab_id = tab.id });
                }
                self.requestLayoutResize(false);
            }
        }
        if (automation_changed) self.markAutomationChanged();
        self.syncSessionTakeover();
        self.next_idle_render_poll_ns = next_idle_render_poll_ns;
        self.next_cursor_blink_ns = next_cursor_blink_ns;
    }

    pub fn sessionTakeoverView(self: *App) @import("session/takeover.zig").View {
        const workspace = self.activeWorkspace() orelse return .{};
        const controller = workspace.session_controller orelse return .{};
        if (!controller.taken) return .{};
        return .{
            .workspace_id = workspace.id,
            .phase = workspace.session_reclaim,
            .reason = if (workspace.session_reclaim == .failed) workspace.session_reclaim_error orelse error.Unknown else null,
        };
    }

    /// Lua owns the takeover card; report active-workspace changes once.
    fn syncSessionTakeover(self: *App) void {
        const view = self.sessionTakeoverView();
        if (self.session_takeover_seen) |seen| if (seen.eql(view)) return;
        self.session_takeover_seen = view;
        self.emitLuaBuiltInEvent("session:takeover", .{ .session_takeover = .{
            .workspace_id = view.workspace_id,
            .phase = view.phaseName(),
            .reason = if (view.reason) |reason| @errorName(reason) else null,
        } });
        self.requestRedraw();
    }

    fn resizeAllPanes(self: *App, runtime: *GhosttyRuntime, pixel_width: u32, pixel_height: u32, recreate_render_helpers: bool, skip_pty: bool) void {
        const mux = if (self.mux) |*m| m else return;
        const ws = mux.activeWorkspace() orelse return;
        const active_tab = ws.activeTab();
        var layout_buf: [MAX_LAYOUT_LEAVES]LayoutLeaf = undefined;

        // How many pixels the tab bar steals from the top.  We compute this
        // from the current cell size rather than from mux.tabCount() because
        // the mux hasn't changed yet at this call site (new tab just added).
        // Use tabBarHeight() which already handles the count guard.
        const tbh = self.tabBarHeight();
        const bbh = self.bottomBarHeight();
        const pane_h = if (pixel_height > tbh + bbh) pixel_height - tbh - bbh else 1;
        const sidebar = self.sidebarLayout();
        const left_inset = if (sidebar != null and sidebar.?.reserve and sidebar.?.side == .left)
            self.sidebarReservedWidthPx(sidebar.?)
        else
            0;
        const right_inset = if (sidebar != null and sidebar.?.reserve and sidebar.?.side == .right)
            self.sidebarReservedWidthPx(sidebar.?)
        else
            0;
        const layout_width = if (pixel_width > left_inset + right_inset)
            pixel_width - left_inset - right_inset
        else
            1;

        // Only resize the active tab. Hidden tabs keep their last good render
        // state until activation, where they get an authoritative resize.
        // Updating hidden tabs here can wipe prompt rows until fresh PTY
        // activity arrives when the tab becomes active again.
        const tab = active_tab orelse return;
        {
            const leaves = self.layoutContent(self.contentBoundsFor(pixel_width, pixel_height), &layout_buf);
            if (leaves.len > 0) {
                for (leaves) |leaf| {
                    // Skip panes with zero-size bounds — can happen when the window
                    // is very small or during layout transitions.
                    if (leaf.bounds.width == 0 or leaf.bounds.height == 0) continue;
                    const inner = self.paneInnerBounds(leaf.pane, leaf.bounds);
                    const grid = self.paneGridSize(leaf.pane, leaf.bounds);
                    if (leaf.pane.asTerminal()) |term| {
                        if (recreate_render_helpers or !term.hasRenderHelpers()) term.recreateRenderHelpers(runtime);
                    }
                    leaf.pane.width_px = leaf.bounds.width;
                    leaf.pane.height_px = leaf.bounds.height;
                    leaf.pane.x_px = leaf.bounds.x;
                    leaf.pane.y_px = leaf.bounds.y;
                    leaf.pane.resize(runtime, grid.cols, grid.rows, self.cell_width_px, self.cell_height_px, skip_pty);
                    const actual_left = inner.x - leaf.bounds.x;
                    const actual_top = inner.y - leaf.bounds.y;
                    const actual_right = leaf.bounds.width - actual_left - inner.width;
                    const actual_bottom = leaf.bounds.height - actual_top - inner.height;
                    if (self.debug_split_trace_frames > 0) {
                        std.log.info("split-trace leaf pane={x} outer={d}x{d} inner={d}x{d} insets=t{d} r{d} b{d} l{d} rows={d} cols={d}", .{
                            leaf.pane.id,
                            leaf.bounds.width,
                            leaf.bounds.height,
                            inner.width,
                            inner.height,
                            actual_top,
                            actual_right,
                            actual_bottom,
                            actual_left,
                            grid.rows,
                            grid.cols,
                        });
                    }
                    if (leaf.pane.asTerminal()) |term| {
                        term.setMouseSize(
                            runtime,
                            leaf.bounds.width,
                            leaf.bounds.height,
                            self.cell_width_px,
                            self.cell_height_px,
                            actual_top,
                            actual_bottom,
                            actual_left,
                            actual_right,
                        );
                        term.render_state_ready = true;
                        term.terminal_output_ready = true;
                    }
                }
            } else {
                // Fallback: no split tree yet, resize all panes in this tab to
                // the full window size minus the tab bar.
                if (pixel_width == 0 or pane_h == 0) return;
                var panes = tab.paneIterator();
                while (panes.next()) |pane| {
                    const outer = PaneBounds{ .x = left_inset, .y = tbh, .width = layout_width, .height = pane_h };
                    const inner = self.paneInnerBounds(pane, outer);
                    const inner_width = inner.width;
                    const inner_height = inner.height;
                    const cols: u16 = @intCast(@min(1000, @max(1, inner_width / @max(1, self.cell_width_px))));
                    const rows: u16 = @intCast(@min(500, @max(1, inner_height / @max(1, self.cell_height_px))));
                    if (pane.asTerminal()) |term| {
                        if (recreate_render_helpers or !term.hasRenderHelpers()) term.recreateRenderHelpers(runtime);
                    }
                    pane.width_px = pixel_width;
                    pane.height_px = pane_h;
                    pane.x_px = left_inset;
                    pane.y_px = tbh;
                    pane.resize(runtime, cols, rows, self.cell_width_px, self.cell_height_px, skip_pty);
                    const actual_left = inner.x - outer.x;
                    const actual_top = inner.y - outer.y;
                    const actual_right = outer.width - actual_left - inner.width;
                    const actual_bottom = outer.height - actual_top - inner.height;
                    if (pane.asTerminal()) |term| {
                        term.setMouseSize(
                            runtime,
                            layout_width,
                            pane_h,
                            self.cell_width_px,
                            self.cell_height_px,
                            actual_top,
                            actual_bottom,
                            actual_left,
                            actual_right,
                        );
                        term.render_state_ready = true;
                        term.terminal_output_ready = true;
                    }
                }
            }
            if (self.debug_split_trace_frames > 0) self.debug_split_trace_frames -|= 1;
        }
    }
    /// Fire the Lua on_key handler. Returns true if the key was consumed.
    pub fn fireOnKey(self: *App, key: []const u8, mods: u32, text: ?[]const u8) bool {
        if (self.lua) |*lua| {
            const consumed = lua.fireOnKey(key, mods, text);
            if (!consumed) self.emitLuaBuiltInEvent("key:unhandled", .{ .key_unhandled = .{ .key = key, .mods = mods } });
            return consumed;
        }
        return false;
    }

    pub fn isLeaderActive(self: *App) bool {
        if (self.lua) |*lua| return lua.isLeaderActive();
        return false;
    }
};

fn pathExists(path: []const u8) bool {
    if (std.fs.path.isAbsolute(path)) {
        std.Io.Dir.accessAbsolute(io.get(), path, .{}) catch return false;
        return true;
    }
    std.Io.Dir.cwd().access(io.get(), path, .{}) catch return false;
    return true;
}
test "HTP queue owns cwd at receipt including earlier OSC 7 in the same batch" {
    const app = try std.testing.allocator.create(App);
    defer std.testing.allocator.destroy(app);
    app.* = App.init(std.testing.allocator);
    defer app.deinit();

    var pane = Pane.init(std.testing.allocator);
    pane.setCwd("/launch");
    defer std.testing.allocator.free(pane.cwd);
    pane.content.terminal.pending_cwd = try std.testing.allocator.dupe(u8, "/origin");
    defer if (pane.content.terminal.pending_cwd) |cwd| std.testing.allocator.free(cwd);

    htp.queueHtpMessage(app, &pane, "start");
    try std.testing.expect(pane.refreshCwd());
    pane.setCwd("/destination");
    htp.queueHtpMessage(app, &pane, "finish");

    try std.testing.expectEqual(@as(usize, 2), app.htp_pending_messages.items.len);
    try std.testing.expectEqualStrings("/origin", app.htp_pending_messages.items[0].received_cwd);
    try std.testing.expectEqualStrings("/destination", app.htp_pending_messages.items[1].received_cwd);
}

test "initial pane callbacks retain the App-owned runtime after initialization returns" {
    const app = try std.testing.allocator.create(App);
    defer std.testing.allocator.destroy(app);
    app.* = App.init(std.testing.allocator);
    defer app.deinit();

    var pane = pane_mod.Pane.init(std.testing.allocator);
    const runtime = try app.initTerminalRuntime();
    try std.testing.expectEqual(@intFromPtr(&app.ghostty.?), @intFromPtr(runtime));
    pane.content.terminal.terminal_runtime = runtime;
    pane.content.terminal.terminal = try runtime.createTerminal(80, 24, 0);
    defer pane.deinit(&app.ghostty.?);
    pane.content.terminal.render_state = try runtime.createRenderState();
    runtime.setTerminalUserdata(pane.content.terminal.terminal, &pane);
    runtime.registerCallbacks(pane.content.terminal.terminal, terminal_callbacks.terminalCallbacks());

    // Initial shell output invokes both callbacks after startup's stack unwinds.
    app.ghostty.?.terminalWrite(pane.content.terminal.terminal, "\x1b]7;file:///startup\x07A\x1b[?2026hB");
    try std.testing.expect(pane.refreshCwd());
    try std.testing.expectEqualStrings("/startup", pane.cwd);
    try std.testing.expect(pane.content.terminal.synchronized_output_active);
    try std.testing.expectEqual(@as(u16, 1), runtime.cursorPos(pane.content.terminal.render_state).?.x);
}

test "window resize updates a split PTY even when the full window grid is unchanged" {
    if (builtin.os.tag != .linux) return error.SkipZigTest;
    const posix_c = @import("posix_c");
    const a = std.testing.allocator;
    const app = try a.create(App);
    defer a.destroy(app);
    app.* = App.init(a);
    defer app.deinit();
    app.config.shell = try a.dupe(u8, "/bin/sh");
    app.config.scrollbar.enabled = false;
    app.config.terminal_padding = .{};
    app.setCellSize(8, 16);
    const runtime = try app.initTerminalRuntime();
    app.mux = Mux.init(a);
    const mux = &app.mux.?;
    const callbacks = terminal_callbacks.terminalCallbacks();
    try mux.bootstrapSingle(runtime, callbacks, app.config, 8, 16, 800, 600);
    const right = try mux.splitActivePane(runtime, callbacks, app.config, 8, 16, 800, 600, .vertical, 0.5, null, null, false, null);
    app.resize(800, 600);
    const window_cols = app.config.cols;
    const right_cols = right.cols;
    const fd = right.content.terminal.pty.?.native.fd;

    // The split consumes one pixel for its divider. The right pane can
    // gain a column while the whole window still fits exactly 100 columns.
    app.resize(801, 600);
    try std.testing.expectEqual(window_cols, app.config.cols);
    try std.testing.expectEqual(right_cols + 1, right.cols);
    var size = std.mem.zeroes(posix_c.struct_winsize);
    try std.testing.expectEqual(@as(c_int, 0), posix_c.ioctl(fd, posix_c.TIOCGWINSZ, &size));
    try std.testing.expectEqual(right.cols, size.ws_col);
}

test "closePaneById synchronizes surviving focus without accessing the destroyed pane" {
    if (builtin.os.tag == .windows) return error.SkipZigTest;
    const app = try std.testing.allocator.create(App);
    defer std.testing.allocator.destroy(app);
    app.* = App.init(std.testing.allocator);
    defer app.deinit();
    const runtime = try app.initTerminalRuntime();
    app.config.shell = try app.allocator.dupe(u8, "/bin/sh");
    // Unmap destroyed pane storage immediately: the old focus path must not
    // silently write into freed storage still mapped by a small-object allocator.
    app.mux = Mux.init(std.heap.page_allocator);
    const mux = &app.mux.?;
    const callbacks = terminal_callbacks.terminalCallbacks();
    try mux.bootstrapSingle(runtime, callbacks, app.config, 8, 16, 800, 600);
    const survivor = mux.activePane().?;
    for (0..3) |_| {
        _ = try mux.splitActivePane(runtime, callbacks, app.config, 8, 16, 800, 600, .vertical, 0.5, null, null, false, null);
        const closing = mux.activePane().?;
        closing.program_status.setFocused(true);
        survivor.program_status.setFocused(false);
        survivor.has_bell_attention = true;
        mux_ops.closePaneById(app, closing.id);
        try std.testing.expectEqual(survivor, mux.activePane().?);
        try std.testing.expect(survivor.program_status.focused);
        try std.testing.expect(!survivor.has_bell_attention);
    }
    // A background close must still synchronize the surviving active pane.
    _ = try mux.splitActivePane(runtime, callbacks, app.config, 8, 16, 800, 600, .vertical, 0.5, null, null, false, null);
    const background = mux.activePane().?;
    try std.testing.expect(mux.focusPaneById(survivor.id));
    survivor.program_status.setFocused(true);
    mux_ops.closePaneById(app, background.id);
    try std.testing.expectEqual(survivor, mux.activePane().?);
    try std.testing.expect(survivor.program_status.focused);
    mux_ops.closePaneById(app, 0);
    try std.testing.expectEqual(survivor, mux.activePane().?);
}

test "public Lua pane host API queues creation title invalidation close and reload cleanup" {
    const a = std.testing.allocator;
    const app = try a.create(App);
    defer a.destroy(app);
    app.* = App.init(a);
    defer app.deinit();
    _ = try app.initTerminalRuntime();
    app.lua = try LuaRuntime.init(a, &app.config);
    app.registerLuaCallbacks(&app.lua.?);
    app.mux = Mux.init(a);
    const mux = &app.mux.?;
    const workspace = try a.create(Workspace);
    workspace.* = Workspace.init(a, 1);
    try mux.workspaces.append(a, workspace);
    mux.active_workspace = workspace;
    const tab = try workspace.newTab(2, false);
    const initial = try mux.createLuaPane();
    try tab.appendPane(initial);
    try app.lua.?.runString(
        \\destroyed = 0
        \\focuses = {}
        \\pointers = {}
        \\inputs = {}
        \\owner = {direction='horizontal', ratio=0.4, destroy=function() destroyed=destroyed+1 end,
        \\  input=function(_, text) inputs[#inputs+1] = text; return true end,
        \\  focus=function(_, ctx, focused)
        \\    assert(ctx.focused == focused and ctx.pane_id == id)
        \\    assert(type(ctx.cols)=='number' and type(ctx.cell_w)=='number')
        \\    focuses[#focuses+1] = focused
        \\  end,
        \\  pointer=function(_, kind, node, _, x)
        \\    pointers[#pointers+1] = {kind=kind, id=node, x=x}
        \\  end}
        \\id = host_api.create_lua_pane(owner)
        \\assert(type(id)=='number')
        \\host_api.title_lua_pane(id, 'Lua tasks')
        \\host_api.invalidate_lua_pane(id)
    );
    try std.testing.expectEqual(@as(usize, 1), tab.panes.items.len);
    input.processInputQueue(app);
    const pane = mux.activePane().?;
    const id = pane.id;
    try std.testing.expectEqual(@as(usize, 2), tab.panes.items.len);
    try std.testing.expect(pane.asLua() != null);
    try std.testing.expectEqualStrings("Lua tasks", pane.title);
    try std.testing.expect(pane.asLua().?.dirty);
    try app.lua.?.runString("assert(#focuses == 1 and focuses[1])");
    try app.sendFocus(false);
    mux_ops.focusPaneById(app, initial.id);
    try app.sendFocus(true);
    mux_ops.focusPaneById(app, id);
    try app.lua.?.runString("assert(#focuses == 3 and not focuses[2] and focuses[3])");
    // Stale owners are never looked up in the new runtime's registry.
    pane.asLua().?.runtime_generation +%= 1;
    try app.sendFocus(false);
    pane.asLua().?.runtime_generation -%= 1;
    try app.lua.?.runString("assert(#focuses == 3)");
    try app.sendFocus(true);
    try app.lua.?.runString("assert(#focuses == 4 and focuses[4])");
    try app.lua.?.runString(
        \\pane_focus_events = 0
        \\hollow = {_emit_builtin_event=function(name, payload)
        \\  if name == 'term:pane_focused' then
        \\    assert(payload.pane_id == id)
        \\    pane_focus_events = pane_focus_events + 1
        \\  end
        \\end}
    );
    const lua_panes = @import("app/lua_panes.zig");
    var pointer: lua_panes.Pointer = .{
        .pane_id = id,
        .generation = app.lua.?.generation,
        .revision = pane.asLua().?.revision,
        .layout_generation = app.currentLayoutGeneration(),
        .kind = .hover,
        .id = "layout:test:button",
        .x = 10,
        .y = 20,
    };
    lua_panes.pointer(app, pointer);
    try std.testing.expectEqualStrings(pointer.id.?, pane.asLua().?.hovered_id.?);
    pane.asLua().?.dirty = false;
    pointer.x = 11;
    lua_panes.pointer(app, pointer);
    try std.testing.expectEqual(@as(f32, 11), pane.asLua().?.pointer_x);
    try std.testing.expect(!pane.asLua().?.dirty);
    // Same-node motion reaches Lua for modality, but repaints only on request.
    try app.lua.?.runString("assert(#pointers == 2 and pointers[2].kind == 'hover' and pointers[2].x == 11)");
    mux.setActivePane(initial);
    app.syncActivePaneChange(pane, initial);
    pointer.kind = .click;
    lua_panes.pointer(app, pointer);
    try std.testing.expectEqual(pane, mux.activePane().?);
    var stale = pointer;
    stale.revision += 1;
    lua_panes.pointer(app, stale);
    stale = pointer;
    stale.generation +%= 1;
    lua_panes.pointer(app, stale);
    stale = pointer;
    stale.layout_generation +%= 1;
    lua_panes.pointer(app, stale);
    try app.lua.?.runString("assert(#pointers == 3 and pointers[3].kind == 'click' and pointers[3].id == 'layout:test:button'); assert(pane_focus_events == 1)");
    pointer.kind = .hover;
    pointer.id = null;
    pointer.x = -1;
    pointer.y = -1;
    lua_panes.pointer(app, pointer);
    try std.testing.expect(pane.asLua().?.hovered_id == null);
    try app.lua.?.runString("assert(#pointers == 4 and pointers[4].id == nil)");
    var keys = try cmd_ipc.executeCommand(app, .{ .data = .{ .send_keys = .{ .id = id, .text = "\x1b[B\r" } } });
    defer keys.deinit(a);
    try std.testing.expect(keys.success);
    try app.lua.?.runString("assert(#inputs == 1 and inputs[1] == '\\27[B\\r')");
    pointer.id = try a.dupe(u8, "owned queued node");
    try std.testing.expect(app.enqueueMouse(.{ .lua_pane_pointer = pointer }));
    input.deinitInputQueue(app);
    try app.lua.?.runString("assert(#pointers == 4)");
    try app.lua.?.runString("assert(host_api.close_pane_by_id(id))");
    input.processInputQueue(app);
    try std.testing.expect(app.findPaneById(id) == null);
    try app.lua.?.runString("assert(destroyed == 1); id = host_api.create_lua_pane(owner)");
    input.processInputQueue(app);
    @import("app/lua_panes.zig").beforeReload(app);
    try app.lua.?.runString("assert(destroyed == 2)");
    try std.testing.expectEqual(@as(c_int, -1), mux.activePane().?.asLua().?.ref);
    // Repeated cleanup must not unref or destroy the old owner again.
    @import("app/lua_panes.zig").beforeReload(app);
    try app.lua.?.runString("assert(destroyed == 2)");
    // Pending (never mounted) owners also release on queue teardown.
    try app.lua.?.runString("host_api.create_lua_pane(owner)");
    input.deinitInputQueue(app);
    try app.lua.?.runString("assert(destroyed == 3)");
    // Creation without an active layout rolls back its registry ownership.
    const active = mux.active_workspace;
    mux.active_workspace = null;
    try app.lua.?.runString("host_api.create_lua_pane(owner)");
    input.processInputQueue(app);
    mux.active_workspace = active;
    try app.lua.?.runString("assert(destroyed == 4)");
}

test "factory pane metadata and reload retain native identity while rebuilding Lua state" {
    const a = std.testing.allocator;
    const app = try a.create(App);
    defer a.destroy(app);
    app.* = App.init(a);
    defer app.deinit();
    _ = try app.initTerminalRuntime();
    app.mux = Mux.init(a);
    const mux = &app.mux.?;
    const workspace = try a.create(Workspace);
    workspace.* = Workspace.init(a, 1);
    try mux.workspaces.append(a, workspace);
    mux.active_workspace = workspace;
    const tab = try workspace.newTab(2, false);
    try tab.appendPane(try mux.createLuaPane());
    app.lua = try LuaRuntime.init(a, &app.config);
    app.registerLuaCallbacks(&app.lua.?);
    const configure =
        \\local h = hollow
        \\factory_calls = 0
        \\h.ui.pane.register('tasks', function(args)
        \\  factory_calls = factory_calls + 1
        \\  assert(type(args.huge) == 'number' and args.huge == 2^63)
        \\  assert(args['key\0x'] == 'v\0z')
        \\  return {title='Tasks', state={n=args.n+(offset or 0)},
        \\    render=function(ctx) return h.ui.components.text(ctx.state.n) end}
        \\end)
    ;
    try app.lua.?.runString(@embedFile("lua/core.lua"));
    try app.lua.?.runString(configure);
    try app.lua.?.runString(
        \\id = hollow.ui.pane.split({module='tasks', args={n=2, huge=2^63, ['key\0x']='v\0z'},
        \\  on_complete=function(result) completed=result end}).id
    );
    input.processInputQueue(app);
    const pane = mux.activePane().?;
    const id = pane.id;
    const old_generation = app.lua.?.generation;
    const next_id = mux.next_pane_id.load(.monotonic);
    const snapshot = (try app.snapshotPane(id)).?;
    defer deinitJsonValue(a, snapshot);
    try std.testing.expectEqualStrings("lua", snapshot.object.get("kind").?.string);
    try std.testing.expectEqualStrings("tasks", snapshot.object.get("module").?.string);
    try std.testing.expectEqual(@as(i64, 2), snapshot.object.get("args").?.object.get("n").?.integer);
    try app.lua.?.runString(
        \\assert(completed.success and completed.pane_id == id and factory_calls == 1)
        \\local p = hollow.term.current_pane()
        \\assert(p.kind == 'lua' and p.module == 'tasks' and p.args.n == 2 and p.args.huge == 2^63,
        \\  tostring(p.kind)..'/'..tostring(p.module)..'/'..type(p.args.huge)..':'..tostring(p.args.huge))
        \\hollow.ui.pane.get(id).opts.state.n = 99
    );
    try std.testing.expect(mux.setPaneFloating(pane, true));
    try std.testing.expect(mux.setFloatingPaneBounds(pane, 0.2, 0.3, 0.4, 0.5));
    @import("app/lua_panes.zig").beforeReload(app);
    app.lua.?.deinit();
    app.lua = null;
    app.lua = try LuaRuntime.init(a, &app.config);
    app.registerLuaCallbacks(&app.lua.?);
    try app.lua.?.runString("offset = 100");
    try app.lua.?.runString(@embedFile("lua/core.lua"));
    try app.lua.?.runString(configure);
    @import("app/lua_panes.zig").restoreAll(app);
    input.processInputQueue(app);
    try std.testing.expectEqual(pane, app.findPaneById(id).?);
    try std.testing.expectEqual(next_id, mux.next_pane_id.load(.monotonic));
    try std.testing.expect(pane.asLua().?.ref >= 0);
    try std.testing.expect(pane.asLua().?.runtime_generation != old_generation);
    try std.testing.expect(pane.is_floating);
    try std.testing.expectEqual(@as(f32, 0.4), pane.floating_width);
    try app.lua.?.runString(
        \\local p = hollow.term.current_pane()
        \\assert(p.kind == 'lua' and p.module == 'tasks' and p.args.n == 2)
        \\assert(hollow.ui.pane.get(p.id).opts.state.n == 102 and factory_calls == 1)
        \\assert(math.abs(p.floating_bounds.x - 0.2) < 0.001)
        \\local exported = hollow.workspace.export_current()
        \\assert(#exported.tabs[1].panes == 1 and exported.tabs[1].panes[1].lua == 'tasks')
        \\assert(exported.tabs[1].panes[1].args.n == 2)
    );
    @import("app/lua_panes.zig").restoreAll(app);
    try app.lua.?.runString("assert(factory_calls == 1)");
    // Missing factories disable the old owner without resolving its registry
    // index against a new runtime, and leave the descriptor available to retry.
    @import("app/lua_panes.zig").beforeReload(app);
    app.lua.?.deinit();
    app.lua = null;
    app.lua = try LuaRuntime.init(a, &app.config);
    app.registerLuaCallbacks(&app.lua.?);
    try app.lua.?.runString(@embedFile("lua/core.lua"));
    @import("app/lua_panes.zig").restoreAll(app);
    try std.testing.expectEqual(@as(c_int, -1), pane.asLua().?.ref);
    try std.testing.expectEqual(next_id, mux.next_pane_id.load(.monotonic));
    try app.lua.?.runString(configure);
    @import("app/lua_panes.zig").restoreAll(app);
    try std.testing.expect(pane.asLua().?.ref >= 0);
    try std.testing.expectEqual(@as(c_int, 0), app.lua.?.context.api.get_top(app.lua.?.state));
}

test "malformed override preserves the active Lua session on reload" {
    const a = std.testing.allocator;
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    try tmp.dir.writeFile(io.get(), .{ .sub_path = "init.lua", .data = "local =" });
    const app = try a.create(App);
    defer a.destroy(app);
    app.* = App.init(a);
    defer app.deinit();
    app.using_embedded_base_config = true;
    const root = try tmp.dir.realPathFileAlloc(io.get(), ".", a);
    defer a.free(root);
    app.override_config_path = try std.fs.path.join(a, &.{ root, "init.lua" });
    app.lua = try LuaRuntime.initForTests(a, &app.config);
    try app.lua.?.runString("live_config = 42");
    try std.testing.expect(!app.reloadConfig());
    try app.lua.?.runString("assert(live_config == 42)");
}

test "Lua pane tags share the command store and survive Lua reloads" {
    const a = std.testing.allocator;
    const app = try a.create(App);
    defer a.destroy(app);
    app.* = App.init(a);
    defer app.deinit();
    _ = try app.initTerminalRuntime();
    app.mux = Mux.init(a);
    const mux = &app.mux.?;
    const workspace = try a.create(Workspace);
    workspace.* = Workspace.init(a, 1);
    try mux.workspaces.append(a, workspace);
    mux.active_workspace = workspace;
    const tab = try workspace.newTab(2, false);
    const pane = try mux.createLuaPane();
    try tab.appendPane(pane);
    app.lua = try LuaRuntime.init(a, &app.config);
    app.registerLuaCallbacks(&app.lua.?);
    try app.lua.?.runString(@embedFile("lua/core.lua"));
    var buf: [256]u8 = undefined;
    try app.lua.?.runString(try std.fmt.bufPrint(&buf,
        \\hollow.term.set_pane_tags({{ 'sidebar', ' git ' }}, {d})
        \\hollow.term.add_pane_tag('extra', {d})
        \\hollow.term.remove_pane_tag('extra', {d})
    , .{ pane.id, pane.id, pane.id }));

    const entry = cmd_ipc.findPaneTagEntry(app, pane.id).?;
    try std.testing.expect(entry.tags.contains("sidebar") and entry.tags.contains("git"));
    try std.testing.expectEqual(@as(usize, 2), entry.tags.count());
    const tagged = try app.panesValue(.{ .tag = "sidebar" });
    defer deinitJsonValue(a, tagged);
    try std.testing.expectEqual(@as(usize, 1), tagged.array.items.len);

    try cmd_ipc.addPaneTag(app, pane.id, "from-cli");
    app.lua.?.deinit();
    app.lua = null;
    app.lua = try LuaRuntime.init(a, &app.config);
    app.registerLuaCallbacks(&app.lua.?);
    try app.lua.?.runString(@embedFile("lua/core.lua"));
    try app.lua.?.runString(try std.fmt.bufPrint(&buf,
        \\local tags = table.concat(hollow.term.get_pane_tags({d}), ',')
        \\assert(tags == 'from-cli,git,sidebar', tags)
    , .{pane.id}));
}

test "pane queries scope to workspaces and tabs with their visible docks" {
    const a = std.testing.allocator;
    const app = try a.create(App);
    defer a.destroy(app);
    app.* = App.init(a);
    defer app.deinit();
    _ = try app.initTerminalRuntime();
    app.mux = Mux.init(a);
    const mux = &app.mux.?;
    var workspaces: [2]*Workspace = undefined;
    for (&workspaces, 1..) |*slot, id| {
        slot.* = try a.create(Workspace);
        slot.*.* = Workspace.init(a, id);
        try mux.workspaces.append(a, slot.*);
    }
    mux.active_workspace = workspaces[0];
    // ws1: tab 10 = {p0, p1}, tab 11 = {p2} (active); ws2: tab 20 = {p3} + workspace dock p4; global dock p5.
    var panes: [6]*Pane = undefined;
    for (&panes) |*slot| {
        slot.* = try mux.createLuaPane();
        try cmd_ipc.addPaneTag(app, slot.*.id, "t");
    }
    const tab10 = try workspaces[0].newTab(10, true);
    try tab10.appendPane(panes[0]);
    try tab10.appendPane(panes[1]);
    try (try workspaces[0].newTab(11, true)).appendPane(panes[2]);
    try (try workspaces[1].newTab(20, true)).appendPane(panes[3]);
    try workspaces[1].docks.place(.bottom, panes[4], 0.25);
    try mux.global_docks.place(.right, panes[5], 0.3);

    const Case = struct { query: command_mod.PaneQuery, expected: []const usize };
    const cases = [_]Case{
        .{ .query = .{ .tag = "t" }, .expected = &.{ 0, 1, 2, 3, 4, 5 } },
        .{ .query = .{ .tag = "t", .scope = "workspace" }, .expected = &.{ 0, 1, 2, 5 } },
        .{ .query = .{ .tag = "t", .scope = "tab" }, .expected = &.{ 2, 5 } },
        .{ .query = .{ .tag = "t", .workspace = 2 }, .expected = &.{ 3, 4, 5 } },
        .{ .query = .{ .tag = "t", .tab = 10 }, .expected = &.{ 0, 1, 5 } },
        .{ .query = .{ .tag = "t", .scope = "tab", .workspace = 2 }, .expected = &.{ 3, 4, 5 } },
    };
    for (cases) |case| {
        const value = try app.panesValue(case.query);
        defer deinitJsonValue(a, value);
        try std.testing.expectEqual(case.expected.len, value.array.items.len);
        for (case.expected, value.array.items) |index, item| {
            try std.testing.expectEqual(@as(i64, @intCast(panes[index].id)), item.object.get("id").?.integer);
        }
    }
    try std.testing.expectError(error.WorkspaceNotFound, app.panesValue(.{ .workspace = 99 }));
    try std.testing.expectError(error.TabNotFound, app.panesValue(.{ .tab = 99 }));
}

test "Lua panes survive app ticks and terminal-only input without terminal handles" {
    const a = std.testing.allocator;
    const app = try a.create(App);
    defer a.destroy(app);
    app.* = App.init(a);
    defer app.deinit();
    const runtime = try app.initTerminalRuntime();
    app.mux = Mux.init(a);
    const mux = &app.mux.?;
    const workspace = try a.create(Workspace);
    workspace.* = Workspace.init(a, 1);
    try mux.workspaces.append(a, workspace);
    mux.active_workspace = workspace;
    mux.next_id = 3;
    const tab = try workspace.newTab(2, false);
    const pane = try mux.createLuaPane();
    try tab.appendPane(pane);
    const id = pane.id;

    pane.setManualTitle("Lua pane");
    app.resize(800, 600);
    try app.tick();
    try std.testing.expectEqual(pane, app.findPaneById(id).?);
    try std.testing.expect(pane.asTerminal() == null);
    try std.testing.expect(pane.cols > 0 and pane.rows > 0);
    try std.testing.expectEqualStrings("Lua pane", pane.title);
    try std.testing.expect(!app.pending_quit);

    pane.asLua().?.dirty = false;
    pane.resize(runtime, 30, 10, 8, 16, true);
    try std.testing.expectEqual(@as(u16, 30), pane.cols);
    try std.testing.expectEqual(@as(u16, 10), pane.rows);
    try std.testing.expect(pane.asLua().?.dirty);
    pane.asLua().?.dirty = false;
    pane.applyTerminalConfig(runtime, &app.config);
    try std.testing.expect(pane.asLua().?.dirty);
    pane.asLua().?.dirty = false;
    try app.sendFocus(false);
    try std.testing.expect(pane.asLua().?.dirty);

    try std.testing.expect(!mux_ops.sendTextToPane(app, id, "text"));
    try std.testing.expect(!mux_ops.sendKeyToPane(app, id, "enter", 0));
    try std.testing.expectError(error.NotATerminal, mux_ops.sendPaste(app, "paste"));
    try std.testing.expect(!try app.sendKey(.enter, 0, .press, null, false));
    selection_mod.selectionBegin(app, pane, .{ .row = 0, .col = 0 }, false);
    selection_mod.selectionBeginWord(app, pane, .{ .row = 0, .col = 0 });
    selection_mod.selectionBeginLine(app, pane, .{ .row = 0, .col = 0 });
    try std.testing.expect(!selection_mod.hasSelection(app));
    copy_mode.enterCopyMode(app);
    try std.testing.expect(!app.copy_mode_active);
    quick_select.start(app, .copy);
    try std.testing.expect(!app.quick_select_active);
    try std.testing.expect(!quick_select.inputActive(app));
    try copy_mode.refreshCopyModeVisibleSlice(app, pane);
    copy_mode.handlePromptJump(app, .prev);
    scroll.scrollPaneViewport(app, pane, 1);
    scroll.scrollPaneViewportToRow(app, pane, 1);
    try std.testing.expect(pane.asTerminal() == null);
    try std.testing.expect(pane.asTerminalConst() == null);
    try std.testing.expectEqual(@as(u32, 0), scroll.paneScrollbarGutter(app, pane));
    try std.testing.expectEqualDeep(ghostty.TerminalScrollbar{ .total = 0, .offset = 0, .len = 0 }, scroll.refreshPaneScrollbar(app, runtime, pane));
    try std.testing.expect(selection_mod.gridRefForHistoryRow(app, pane, 0) == null);
    try std.testing.expect(selection_mod.gridRefForHistoryCell(app, pane, 0, 0) == null);
    var link_buf: [128]u8 = undefined;
    try std.testing.expect(hyperlinks.hyperlinkUriAt(app, pane, .{ .row = 0, .col = 0 }, &link_buf) == null);
    var response = try cmd_ipc.executeCommand(app, .{ .data = .{ .pane_send_text = .{ .id = id, .text = "text" } } });
    defer response.deinit(a);
    try std.testing.expect(!response.success);
    // No Lua owner is attached, so automation input has nowhere to go.
    try std.testing.expectEqualStrings("unavailable", response.status);
    try std.testing.expectError(error.NotATerminal, app.paneScreenValue(id));
    try std.testing.expectError(error.NotATerminal, app.paneScreenValue(0));
    try std.testing.expectError(error.NotATerminal, app.paneTextValue(id));
    try std.testing.expectError(error.NotATerminal, app.paneTextValue(0));
    pane_lifecycle.exited(app, pane);
    try app.tick();
    try std.testing.expectEqual(pane, app.findPaneById(id).?);

    const second = try mux.createLuaPane();
    try mux.splitActivePaneWith(second, .horizontal, 0.5, false);
    app.syncActivePaneChange(pane, second);
    app.requestLayoutResize(false);
    try app.tick();

    lua_callbacks.luaSetPaneFloatingCallback(app, second.id, null);
    try app.tick();
    try std.testing.expect(second.is_floating);
    // Both pending toggles must see the result of the previous operation.
    lua_callbacks.luaSetPaneFloatingCallback(app, second.id, null);
    lua_callbacks.luaSetPaneFloatingCallback(app, second.id, null);
    try app.tick();
    try std.testing.expect(second.is_floating);
    lua_callbacks.luaSetPaneFloatingCallback(app, second.id, null);
    try app.tick();
    try std.testing.expect(!second.is_floating);

    _ = tab.setPaneMaximized(second, true, false);
    app.requestLayoutResize(false);
    try app.tick();
    _ = tab.setPaneMaximized(second, false, false);
    app.requestLayoutResize(false);
    try app.tick();
    try std.testing.expectEqual(pane, app.findPaneById(id).?);
    try std.testing.expectEqual(second, app.findPaneById(second.id).?);
}

test "window focus is retained even without an active terminal" {
    const app = try std.testing.allocator.create(App);
    defer std.testing.allocator.destroy(app);
    app.* = App.init(std.testing.allocator);
    defer app.deinit();
    try app.sendFocus(false);
    try std.testing.expect(!lua_callbacks.luaWindowIsFocusedCallback(app));
    try app.sendFocus(true);
    try std.testing.expect(lua_callbacks.luaWindowIsFocusedCallback(app));
}

test "mux pane changes forward focus events to child terminals" {
    const app = try std.testing.allocator.create(App);
    defer std.testing.allocator.destroy(app);
    app.* = App.init(std.testing.allocator);
    defer app.deinit();

    const runtime = try app.initTerminalRuntime();
    var previous = pane_mod.Pane.init(std.testing.allocator);
    defer previous.deinit(&app.ghostty.?);
    previous.content.terminal.terminal_runtime = runtime;
    previous.content.terminal.terminal = try runtime.createTerminal(80, 24, 0);
    try previous.content.terminal.queueStartupInput(std.testing.allocator, "previous");
    try std.testing.expect(runtime.setTerminalMode(previous.content.terminal.terminal, .focus_event, true));

    var current = pane_mod.Pane.init(std.testing.allocator);
    defer current.deinit(&app.ghostty.?);
    current.content.terminal.terminal_runtime = runtime;
    current.content.terminal.terminal = try runtime.createTerminal(80, 24, 0);
    try current.content.terminal.queueStartupInput(std.testing.allocator, "current");
    try std.testing.expect(runtime.setTerminalMode(current.content.terminal.terminal, .focus_event, true));

    app.syncActivePaneChange(&previous, &current);
    try std.testing.expect(std.mem.endsWith(u8, previous.content.terminal.pending_startup_input, "\x1b[O"));
    try std.testing.expect(std.mem.endsWith(u8, current.content.terminal.pending_startup_input, "\x1b[I"));

    const previous_len = previous.content.terminal.pending_startup_input.len;
    const current_len = current.content.terminal.pending_startup_input.len;
    app.window_focused = false;
    app.syncActivePaneChange(&current, &previous);
    try std.testing.expectEqual(previous_len, previous.content.terminal.pending_startup_input.len);
    try std.testing.expectEqual(current_len, current.content.terminal.pending_startup_input.len);
}

test "viewport iterator row mapping follows platform row order" {
    if (builtin.os.tag == .linux) {
        try std.testing.expectEqual(@as(?usize, 4), viewportIteratorRowIndex(0, 5));
        try std.testing.expectEqual(@as(?usize, 2), viewportIteratorRowIndex(2, 5));
        try std.testing.expectEqual(@as(?usize, 0), viewportIteratorRowIndex(4, 5));
    } else {
        try std.testing.expectEqual(@as(?usize, 0), viewportIteratorRowIndex(0, 5));
        try std.testing.expectEqual(@as(?usize, 2), viewportIteratorRowIndex(2, 5));
        try std.testing.expectEqual(@as(?usize, 4), viewportIteratorRowIndex(4, 5));
    }
    try std.testing.expectEqual(@as(?usize, null), viewportIteratorRowIndex(5, 5));
}

test "session borrowers Lua program resume bridge keeps approvals in recovery" {
    const a = std.testing.allocator;
    const app = try a.create(App);
    defer a.destroy(app);
    app.* = App.init(a);
    defer app.deinit();
    app.lua = try LuaRuntime.initForTests(a, &app.config);
    const lua = &app.lua.?;
    app.registerLuaCallbacks(lua);
    try lua.runString(
        \\host_api.set_config({ resume = { enabled = false }, domains = {
        \\  project = { resume = { enabled = true, allow_root = true } },
        \\} })
        \\assert(host_api.term_session_request({
        \\  kind = "resume_candidates", session = "saved", domain = "project",
        \\}, function() end))
        \\local opts = {
        \\  session_id = "saved", domain = "project",
        \\  resume_approvals_json = '[{"pane":7,"record":"fingerprint","argv":["tool"]}]',
        \\}
        \\assert(not host_api.attach_session(opts))
        \\opts.trace_intent = "recover"
        \\assert(host_api.attach_session(opts))
    );
    try std.testing.expectEqual(false, app.config.resumeForDomain("other").enabled.?);
    try std.testing.expectEqual(true, app.config.resumeForDomain("project").enabled.?);
    try std.testing.expectEqual(true, app.config.resumeForDomain("project").allow_root.?);
    var query = app.action_queue.pop().?;
    defer input.deinitPendingInputEvent(a, &query);
    try std.testing.expect(query == .resume_candidates);
    defer lua.discardOperationCallback(query.resume_candidates.callback_ref);
    try std.testing.expectEqualStrings("saved", query.resume_candidates.session_id);
    try std.testing.expectEqualStrings("project", query.resume_candidates.domain.?);
    var attach = app.action_queue.pop().?;
    defer input.deinitPendingInputEvent(a, &attach);
    try std.testing.expect(attach == .attach_session);
    try std.testing.expectEqual(.recover, attach.attach_session.trace_intent);
    try std.testing.expectEqualStrings(
        "[{\"pane\":7,\"record\":\"fingerprint\",\"argv\":[\"tool\"]}]",
        attach.attach_session.approvals.?,
    );
    try std.testing.expect(app.action_queue.isEmpty());
}

test "Lua terminal jobs queue shared backend operations without focus changes" {
    if (builtin.os.tag != .linux) return error.SkipZigTest;
    const a = std.testing.allocator;
    const app = try a.create(App);
    defer a.destroy(app);
    app.* = App.init(a);
    defer app.deinit();
    const runtime = try app.initTerminalRuntime();
    app.config.shell = try a.dupe(u8, "/bin/sh");
    app.mux = Mux.init(a);
    try app.mux.?.bootstrapSingle(runtime, terminal_callbacks.terminalCallbacks(), app.config, 8, 16, 800, 600);
    const original = app.mux.?.activePane().?;
    app.lua = try LuaRuntime.init(a, &app.config);
    app.registerLuaCallbacks(&app.lua.?);
    try app.lua.?.runString(@embedFile("lua/core.lua"));
    try app.lua.?.runString(
        \\job = hollow.term.jobs.spawn({cmd = "printf 'lua-job\\n'; exit 7"})
        \\assert(job:handle() == nil)
        \\job:ready():next(function(value) spawned = value end)
    );
    try std.testing.expectEqual(@as(usize, 1), app.mux.?.activeWorkspace().?.tabs.items.len);
    input.processInputQueue(app);
    try app.lua.?.runString("assert(spawned.pane_id and spawned.token); assert(job:handle().pane_id == spawned.pane_id)");
    try std.testing.expect(app.mux.?.activePane() == original);
    var owned: ?*pane_mod.Pane = null;
    var panes = app.mux.?.paneIterator();
    while (panes.next()) |pane| if (pane.asTerminal()) |term| if (term.automation_token != null) {
        owned = pane;
    };
    const pane = owned orelse return error.MissingJobPane;
    const deadline = io.nanoTimestamp() + 5 * std.time.ns_per_s;
    while (pane.content.terminal.hasLiveChild() or pane.content.terminal.pty.?.jobOutputPending()) {
        _ = try pane.content.terminal.pollPty(pane, runtime, 16, 256 * 1024, 10 * std.time.ns_per_ms, 4096, false);
        if (io.nanoTimestamp() > deadline) return error.Timeout;
        try std.Io.sleep(io.get(), .fromMilliseconds(5), .awake);
    }
    try app.lua.?.runString(
        \\job:output():next(function(value) output = value end)
        \\job:wait({auto_close = true}):next(function(value) completed = value end)
    );
    input.processInputQueue(app);
    try app.lua.?.runString(
        \\assert(output.encoding == 'base64' and output.data == 'bHVhLWpvYg0K')
        \\assert(completed.state == 'exited' and completed.status == 7 and completed.closed)
        \\assert(completed.token == spawned.token)
        \\local queued, err = host_api.term_job_request({kind='close_pane'}, function() error('must not execute') end)
        \\assert(not queued and err == 'UnsupportedJobOperation')
        \\job:get():catch(function(err) missing = err.code end)
    );
    input.processInputQueue(app);
    try app.lua.?.runString("assert(missing == 'job_not_found')");
    try std.testing.expect(app.mux.?.activePane() == original);
    try std.testing.expectEqual(@as(usize, 1), app.mux.?.activeWorkspace().?.tabs.items.len);
    // Pending callback references and owned requests are released on shutdown.
    try app.lua.?.runString("job:get()");
}

test "PTY budget adapts to interaction, backlog, pressure, and slow frames" {
    const now_ns: i128 = 1_000 * std.time.ns_per_ms;
    const stale_ns = now_ns - PTY_RECENT_ACTIVITY_NS - 1;

    try std.testing.expectEqual(PTY_INTERACTIVE_BUDGET_NS, selectPtyBudgetNs(now_ns, now_ns, 0, 0, false, 0));
    try std.testing.expectEqual(PTY_INTERACTIVE_BUDGET_NS, selectPtyBudgetNs(now_ns, stale_ns, now_ns, 0, false, 0));
    try std.testing.expectEqual(PTY_NORMAL_BUDGET_NS, selectPtyBudgetNs(now_ns, stale_ns, stale_ns, 0, false, 0));
    try std.testing.expectEqual(PTY_IDLE_BUDGET_NS, selectPtyBudgetNs(now_ns, stale_ns, stale_ns, 0, false, 1));
    try std.testing.expectEqual(PTY_PRESSURE_BUDGET_NS, selectPtyBudgetNs(now_ns, stale_ns, stale_ns, 0, false, PTY_READER_PRESSURE_BYTES));
    try std.testing.expectEqual(PTY_PRESSURE_BUDGET_NS, selectPtyBudgetNs(now_ns, stale_ns, stale_ns, now_ns, false, 0));
    try std.testing.expectEqual(PTY_INTERACTIVE_BUDGET_NS / 2, selectPtyBudgetNs(now_ns, now_ns, 0, 0, true, 0));
    try std.testing.expectEqual(PTY_PRESSURE_BUDGET_NS, selectPtyBudgetNs(now_ns, stale_ns, stale_ns, 0, true, PTY_READER_PRESSURE_BYTES));
}

test "jsonObjectIndex accepts non-negative integers and whole floats" {
    var object = try std.json.ObjectMap.init(std.testing.allocator, &.{}, &.{});
    defer object.deinit(std.testing.allocator);

    try object.put(std.testing.allocator, "int", .{ .integer = 7 });
    try object.put(std.testing.allocator, "float", .{ .float = 3.0 });
    try object.put(std.testing.allocator, "negative", .{ .integer = -1 });
    try object.put(std.testing.allocator, "fraction", .{ .float = 2.5 });
    try object.put(std.testing.allocator, "text", .{ .string = "4" });

    try std.testing.expectEqual(@as(?usize, 7), jsonObjectIndex(object, "int"));
    try std.testing.expectEqual(@as(?usize, 3), jsonObjectIndex(object, "float"));
    try std.testing.expectEqual(@as(?usize, null), jsonObjectIndex(object, "negative"));
    try std.testing.expectEqual(@as(?usize, null), jsonObjectIndex(object, "fraction"));
    try std.testing.expectEqual(@as(?usize, null), jsonObjectIndex(object, "text"));
    try std.testing.expectEqual(@as(?usize, null), jsonObjectIndex(object, "missing"));
}

test "cloneJsonValue deep copies nested JSON values" {
    var source = try std.json.ObjectMap.init(std.testing.allocator, &.{}, &.{});
    defer {
        const source_value = std.json.Value{ .object = source };
        deinitJsonValue(std.testing.allocator, source_value);
    }

    var nested = std.json.Array.init(std.testing.allocator);
    try nested.append(.{ .string = try std.testing.allocator.dupe(u8, "alpha") });
    try nested.append(.{ .integer = 9 });
    try source.put(std.testing.allocator, try std.testing.allocator.dupe(u8, "list"), .{ .array = nested });

    const clone = try cloneJsonValue(std.testing.allocator, .{ .object = source });
    defer deinitJsonValue(std.testing.allocator, clone);

    const cloned_object = clone.object;
    const cloned_array = cloned_object.get("list").?.array;
    try std.testing.expectEqual(@as(usize, 2), cloned_array.items.len);
    try std.testing.expectEqualStrings("alpha", cloned_array.items[0].string);
    try std.testing.expectEqual(@as(i64, 9), cloned_array.items[1].integer);

    const original_array = source.get("list").?.array;
    try std.testing.expect(cloned_array.items.ptr != original_array.items.ptr);
    try std.testing.expect(cloned_array.items[0].string.ptr != original_array.items[0].string.ptr);
}

test "Lua pane text preserves embedded zeros and a full output buffer" {
    const Fixture = struct {
        fn read(_: *anyopaque, id: usize, out: []u8) []const u8 {
            if (id == 1) return "a\x00b";
            @memset(out, 'x');
            return out;
        }
    };
    const allocator = std.testing.allocator;
    const app = try allocator.create(App);
    defer allocator.destroy(app);
    app.* = App.init(allocator);
    defer app.deinit();
    app.lua = try LuaRuntime.init(allocator, &app.config);
    app.registerLuaCallbacks(&app.lua.?);
    app.lua.?.context.app_callbacks.?.get_pane_text = Fixture.read;
    try app.lua.?.runString(
        \\assert(host_api.get_pane_text(1) == "a" .. string.char(0) .. "b")
        \\assert(host_api.get_pane_text(2) == string.rep("x", 65536))
    );
}
