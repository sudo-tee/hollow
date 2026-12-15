const std = @import("std");
const builtin = @import("builtin");
const io = @import("../io.zig");
const app_mod = @import("../app.zig");
const App = app_mod.App;
const BarSurface = app_mod.BarSurface;
const GhosttyRuntime = @import("../term/ghostty.zig").Runtime;
const ghostty = @import("../term/ghostty.zig");
const mux_mod = @import("../mux.zig");
const LayoutLeaf = mux_mod.LayoutLeaf;
const PaneBounds = mux_mod.PaneBounds;
const MAX_LAYOUT_LEAVES = mux_mod.MAX_LAYOUT_LEAVES;
const pane_mod = @import("../pane.zig");
const Pane = pane_mod.Pane;
const TerminalPane = @import("../term/terminal_pane.zig").TerminalPane;
const debug_timing = @import("../render/debug_timing.zig");
const terminal_render_app = @import("../render/terminal_render_app.zig");
const PtyBudget = @import("pty_budget.zig").Budget;
const input = @import("input.zig");
const htp = @import("htp.zig");
const scroll = @import("scroll.zig");
const cmd_ipc = @import("command_dispatcher.zig");
const mux_ops = @import("session_controller.zig");
const session_open = @import("session_open.zig");
const session_query = @import("session_query.zig");
const session_spawn = @import("session_spawn.zig");
const dead_pane = @import("../session/dead_pane.zig");
const pane_lifecycle = @import("pane_lifecycle.zig");
const copy_mode = @import("copy_mode.zig");
const lua_mod = @import("../lua_bridge.zig");

const ALT_SCREEN_NUDGE_DELAY_NS: i128 = 500 * std.time.ns_per_ms;
pub const PTY_INTERACTIVE_BUDGET_NS: i128 = 1 * std.time.ns_per_ms;
pub const PTY_NORMAL_BUDGET_NS: i128 = 3 * std.time.ns_per_ms;
pub const PTY_IDLE_BUDGET_NS: i128 = 6 * std.time.ns_per_ms;
pub const PTY_PRESSURE_BUDGET_NS: i128 = 10 * std.time.ns_per_ms;
pub const PTY_RECENT_ACTIVITY_NS: i128 = 24 * std.time.ns_per_ms;
const PTY_RECENT_OUTPUT_NS: i128 = 100 * std.time.ns_per_ms;
const PTY_READER_HIGH_WATER_BYTES: usize = 4 * 1024 * 1024;
pub const PTY_READER_PRESSURE_BYTES: usize = PTY_READER_HIGH_WATER_BYTES * 3 / 4;
const SYNCHRONIZED_OUTPUT_TIMEOUT_NS: i128 = 1000 * std.time.ns_per_ms;

pub fn markVisibleTerminals(leaves: []const LayoutLeaf, active: ?*Pane) usize {
    var count: usize = 0;
    for (leaves) |leaf| {
        const pane = leaf.pane;
        if (pane.visible_for_pty_tick or !pane.isTerminal()) continue;
        pane.visible_for_pty_tick = true;
        if (pane != active) count += 1;
    }
    return count;
}

pub fn selectPtyBudgetNs(now_ns: i128, last_input_ns: i128, last_resize_ns: i128, last_output_ns: i128, previous_frame_slow: bool, pending_output_bytes: usize) i128 {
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

pub fn flushPendingLayoutResize(self: *App) void {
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

pub fn tickPanes(self: *App, runtime: *GhosttyRuntime) !void {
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
                App.registerTerminalCallbacks(runtime, active);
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

pub fn sessionTakeoverView(self: *App) @import("../session/takeover.zig").View {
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
pub fn syncSessionTakeover(self: *App) void {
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

pub fn resizeAllPanes(self: *App, runtime: *GhosttyRuntime, pixel_width: u32, pixel_height: u32, recreate_render_helpers: bool, skip_pty: bool) void {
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
