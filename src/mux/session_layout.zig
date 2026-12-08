//! GUI geometry uses owner pane IDs, never process-local mux IDs. The portable
//! codec validates the entire blob before these helpers touch a workspace.
const std = @import("std");
const codec = @import("../session/layout.zig");
const Pane = @import("../pane.zig").Pane;
const Tab = @import("tab.zig").Tab;
const Workspace = @import("workspace.zig").Workspace;
const SplitNode = @import("types.zig").SplitNode;
const PaneEdge = @import("types.zig").PaneEdge;
const Docks = @import("dock.zig").Docks;
const Controller = @import("../session/controller.zig").Controller;

const dock_edges = [_]PaneEdge{ .left, .right, .top, .bottom };

pub fn ownerId(pane: *const Pane) !u32 {
    const term = pane.asTerminalConst() orelse return error.InvalidSessionLayout;
    const pty = term.pty orelse return error.InvalidSessionLayout;
    return if (pty == .session) pty.session.pane else error.InvalidSessionLayout;
}

/// Owner ID only when the view belongs to this attachment. Docked panes can
/// be borrowed across sessions, which a per-session blob cannot represent.
fn ownedId(pane: *const Pane, controller: *const Controller) ?u32 {
    const term = pane.asTerminalConst() orelse return null;
    const pty = term.pty orelse return null;
    if (pty != .session or pty.session.connection != controller.connection) return null;
    return pty.session.pane;
}

fn find(tab: *Tab, id: u32) !*Pane {
    for (tab.panes.items) |pane| if (try ownerId(pane) == id) return pane;
    return error.InvalidSessionLayout;
}

/// Called only for a newly allocated tab with no root and all its views owned
/// by tab.panes. Failure cleanup is therefore ordinary Tab.deinit.
pub fn restoreTab(tab: *Tab, value: codec.Tab) !void {
    if (value.root) |root| tab.root_split = try restoreNode(tab, value.nodes, root);
    for (value.floating) |floating| {
        const pane = try find(tab, floating.pane);
        pane.is_floating = true;
        pane.floating_minimized = floating.minimized;
        if (floating.pill_position) |position| pane.floating_pill_position = .{ .x = position.x, .y = position.y };
        pane.floating_x = floating.x;
        pane.floating_y = floating.y;
        pane.floating_width = floating.width;
        pane.floating_height = floating.height;
        pane.restore_anchor_id = if (floating.anchor) |id| (try find(tab, id)).id else 0;
        pane.restore_ratio = floating.restore_ratio;
        pane.restore_split_horizontal = floating.restore_horizontal;
        pane.restore_place_first = floating.restore_first;
    }
    if (value.floating_splits) |frames| {
        try tab.floating_splits.ensureTotalCapacity(tab.allocator, frames.len);
        for (frames) |frame| {
            const root = try restoreNode(tab, frame.nodes, frame.root);
            tab.floating_splits.appendAssumeCapacity(root);
            var leaves = Tab.LeafIterator.init(root);
            const source = leaves.next().?.pane;
            while (leaves.next()) |leaf| {
                Tab.copyFloatingBounds(leaf.pane, source);
                leaf.pane.floating_minimized = source.floating_minimized;
                leaf.pane.floating_pill_position = source.floating_pill_position;
            }
        }
    }
    tab.active_pane = try find(tab, value.active_pane);
    tab.maximized_pane = if (value.maximized_pane) |id| try find(tab, id) else null;
    tab.maximized_show_background = value.maximized_show_background;
    if (tab.maximized_pane) |pane| {
        if (pane.floating_minimized) _ = tab.setPaneMaximized(pane, false, false);
    }
}

fn restoreNode(tab: *Tab, nodes: []const codec.Node, index: usize) anyerror!*SplitNode {
    const value = nodes[index];
    const node = try tab.allocator.create(SplitNode);
    node.* = .{ .kind = .pane };
    errdefer {
        node.deinit(tab.allocator);
        tab.allocator.destroy(node);
    }
    if (value.pane) |id| {
        node.pane = try find(tab, id);
    } else {
        node.kind = .split;
        node.direction = if (value.direction == .horizontal) .horizontal else .vertical;
        node.ratio = value.ratio;
        node.first = try restoreNode(tab, nodes, value.first.?);
        node.second = try restoreNode(tab, nodes, value.second.?);
    }
    return node;
}

/// Explicit capture only: never run geometry serialization per output frame.
/// Intermediate allocations are arena-owned; caller owns only returned bytes.
/// `global` contributes this attachment's window docks; panes borrowed from
/// other sessions are omitted because they belong in those sessions' blobs.
pub fn capture(a: std.mem.Allocator, workspace: *Workspace, global: ?*Docks) ![]u8 {
    var arena = std.heap.ArenaAllocator.init(a);
    defer arena.deinit();
    const temp = arena.allocator();
    const controller = workspace.session_controller orelse return error.InvalidSessionLayout;
    var ids: std.ArrayList(u32) = .empty;
    var tabs: std.ArrayList(codec.Tab) = .empty;
    var docks: std.ArrayList(codec.Dock) = .empty;
    var hidden: std.ArrayList(u32) = .empty;
    var version: u32 = 1;
    for (workspace.tabs.items) |tab| {
        var nodes: std.ArrayList(codec.Node) = .empty;
        var floating: std.ArrayList(codec.Floating) = .empty;
        const root = if (tab.root_split) |node| try captureNode(temp, &nodes, node, 0, false) else null;
        var floating_splits: std.ArrayList(codec.FloatingSplit) = .empty;
        for (tab.floating_splits.items) |frame| {
            var frame_nodes: std.ArrayList(codec.Node) = .empty;
            const frame_root = (try captureNode(temp, &frame_nodes, frame, 0, true)).?;
            try floating_splits.append(temp, .{ .root = frame_root, .nodes = frame_nodes.items });
            version = @max(version, 2);
        }
        for (tab.panes.items) |pane| {
            const id = ownedId(pane, controller) orelse return error.InvalidSessionLayout;
            try ids.append(temp, id);
            if (pane.is_hidden) try hidden.append(temp, id);
            if (!pane.is_floating) continue;
            if (pane.floating_minimized) version = 3;
            const anchor: ?u32 = if (pane.restore_anchor_id == 0) null else blk: {
                for (tab.panes.items) |candidate| {
                    if (candidate.id == pane.restore_anchor_id) break :blk try ownerId(candidate);
                }
                // Closing an anchor need not prevent saving a floating pane.
                break :blk null;
            };
            try floating.append(temp, .{
                .pane = id,
                .x = pane.floating_x,
                .y = pane.floating_y,
                .width = pane.floating_width,
                .height = pane.floating_height,
                .anchor = anchor,
                .restore_ratio = pane.restore_ratio,
                .restore_horizontal = pane.restore_split_horizontal,
                .restore_first = pane.restore_place_first,
                .minimized = pane.floating_minimized,
                .pill_position = if (pane.floating_pill_position) |position| .{ .x = position.x, .y = position.y } else null,
            });
        }
        try tabs.append(temp, .{
            .active_pane = try ownerId(tab.active_pane orelse return error.InvalidSessionLayout),
            .root = root,
            .nodes = nodes.items,
            .floating = floating.items,
            .floating_splits = if (floating_splits.items.len > 0) floating_splits.items else null,
            .maximized_pane = if (tab.maximized_pane) |pane| try ownerId(pane) else null,
            .maximized_show_background = tab.maximized_show_background,
        });
    }
    try captureDocks(temp, &docks, &ids, &hidden, &workspace.docks, .workspace, controller);
    if (global) |source| try captureDocks(temp, &docks, &ids, &hidden, source, .global, controller);
    return codec.encode(a, .{
        .version = version,
        .name = workspace.name,
        .active_tab = workspace.activeTabIndex(),
        .tabs = tabs.items,
        .docks = docks.items,
        .hidden = hidden.items,
    }, ids.items);
}

fn captureDocks(a: std.mem.Allocator, docks: *std.ArrayList(codec.Dock), ids: *std.ArrayList(u32), hidden: *std.ArrayList(u32), source: *Docks, scope: codec.DockScope, controller: *const Controller) !void {
    for (dock_edges) |edge| {
        const pane = source.slot(edge).pane orelse continue;
        const id = ownedId(pane, controller) orelse continue;
        try ids.append(a, id);
        try docks.append(a, .{
            .pane = id,
            .edge = @fromBackingInt(@intCast(@backingInt(edge))),
            .scope = scope,
            .ratio = source.size(edge),
        });
        if (pane.is_hidden) try hidden.append(a, id);
    }
}

fn captureNode(a: std.mem.Allocator, nodes: *std.ArrayList(codec.Node), node: *SplitNode, depth: usize, floating: bool) anyerror!?usize {
    if (depth >= codec.max_depth or nodes.items.len >= codec.max_panes * 2) return error.InvalidSessionLayout;
    const index = nodes.items.len;
    if (node.kind == .pane) {
        const pane = node.pane orelse return error.InvalidSessionLayout;
        // A floated tile can keep its original leaf as an unfloat shortcut.
        // The wire layout represents it only in the floating list.
        if (pane.is_floating and !floating) return null;
        try nodes.append(a, .{ .pane = try ownerId(pane) });
        return index;
    }
    try nodes.append(a, .{});
    const first = try captureNode(a, nodes, node.first orelse return error.InvalidSessionLayout, depth + 1, floating);
    const second = try captureNode(a, nodes, node.second orelse return error.InvalidSessionLayout, depth + 1, floating);
    if (first == null or second == null) {
        // Drop the collapsed split. Only its descendants can refer to the
        // shifted indices; earlier nodes still precede this subtree.
        _ = nodes.orderedRemove(index);
        for (nodes.items[index..]) |*child| {
            if (child.first) |i| child.first = i - 1;
            if (child.second) |i| child.second = i - 1;
        }
        return if (first != null or second != null) index else null;
    }
    nodes.items[index] = .{
        .first = first,
        .second = second,
        .direction = if (node.direction == .horizontal) .horizontal else .vertical,
        .ratio = node.ratio,
    };
    return index;
}
