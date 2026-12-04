const std = @import("std");
const Pane = @import("../pane.zig").Pane;
const GhosttyRuntime = @import("../term/ghostty.zig").Runtime;
const types = @import("types.zig");
const layout = @import("layout.zig");

const SplitNode = types.SplitNode;
const SplitDirection = types.SplitDirection;
const FocusDirection = types.FocusDirection;
const PaneBounds = types.PaneBounds;
const LayoutLeaf = types.LayoutLeaf;
const MAX_LAYOUT_LEAVES = types.MAX_LAYOUT_LEAVES;

test "an explicit split targets an inactive pane and focuses only the new pane" {
    const a = std.testing.allocator;
    var tab = Tab.init(a, 1);
    defer {
        if (tab.root_split) |root| {
            root.deinit(a);
            a.destroy(root);
        }
        tab.panes.deinit(a);
    }
    var clicked = Pane.init(a);
    clicked.id = 1;
    var active = Pane.init(a);
    active.id = 2;
    var created = Pane.init(a);
    created.id = 3;
    try tab.appendPane(&clicked);
    try tab.splitActivePane(&active, .vertical, 0.5);
    try std.testing.expectEqual(&active, tab.activePane().?);

    try tab.splitPane(&clicked, &created, .horizontal, 0.5);
    try std.testing.expectEqual(&created, tab.activePane().?);
    try std.testing.expectEqual(clicked.id, created.restore_anchor_id);
    try std.testing.expect(created.restore_split_horizontal);
}

test "floating split shares one frame and uses the normal divider" {
    const a = std.testing.allocator;
    var tab = Tab.init(a, 1);
    defer {
        for (tab.floating_splits.items) |frame| {
            frame.deinit(a);
            a.destroy(frame);
        }
        tab.floating_splits.deinit(a);
        if (tab.root_split) |root| {
            root.deinit(a);
            a.destroy(root);
        }
        tab.panes.deinit(a);
    }
    var source = Pane.init(a);
    source.id = 1;
    var right = Pane.init(a);
    right.id = 2;
    var bottom = Pane.init(a);
    bottom.id = 3;
    try tab.appendPane(&source);
    try std.testing.expect(tab.setPaneFloating(&source, true));
    try std.testing.expect(tab.setFloatingPaneBounds(&source, 0.25, 0.125, 0.25, 0.5));
    try tab.splitPane(&source, &right, .vertical, 0.5);

    var buf: [2]LayoutLeaf = undefined;
    const leaves = tab.computeLayout(800, 640, &buf);
    try std.testing.expectEqual(@as(usize, 2), leaves.len);
    const frame = leaves[0].floating_frame.?;
    try std.testing.expectEqual(frame.root, leaves[1].floating_frame.?.root);
    try std.testing.expectEqual(PaneBounds{ .x = 200, .y = 80, .width = 200, .height = 320 }, frame.bounds);
    try std.testing.expectEqual(PaneBounds{ .x = 200, .y = 80, .width = 99, .height = 320 }, leaves[0].bounds);
    try std.testing.expectEqual(PaneBounds{ .x = 300, .y = 80, .width = 100, .height = 320 }, leaves[1].bounds);
    try std.testing.expect(source.is_floating and right.is_floating);
    try std.testing.expectEqual(&right, tab.activePane().?);
    try std.testing.expectEqual(&source, tab.root_split.?.pane.?);
    const divider = layout.hitTestVisibleDivider(frame.root, frame.bounds, 299.5, 100, 1, 0, 0, true).?;
    try std.testing.expectEqual(frame.root, divider.node);

    try std.testing.expect(tab.movePane(&right, .down, 800, 640, 0.125));
    try std.testing.expectEqual(@as(f32, 0.25), source.floating_y);
    try std.testing.expectEqual(source.floating_y, right.floating_y);
    try std.testing.expect(tab.setFloatingPaneBounds(&right, 0.25, 0.25, 0.5, 0.5));
    try std.testing.expectEqual(@as(f32, 0.5), source.floating_width);
    try std.testing.expectEqual(@as(u32, 400), tab.computeLayout(800, 640, &buf)[0].floating_frame.?.bounds.width);

    try std.testing.expect(tab.setFloatingMinimized(&right, true));
    try std.testing.expectEqual(@as(usize, 0), tab.computeLayout(800, 640, &buf).len);
    try std.testing.expect(tab.activePane() == null);
    try std.testing.expect(tab.floatingPillPane(&source));
    try std.testing.expect(!tab.floatingPillPane(&right));
    try std.testing.expect(tab.setFloatingMinimized(&source, false));
    try std.testing.expectEqual(&source, tab.activePane().?);
    try std.testing.expectEqual(@as(f32, 0.25), source.floating_x);
    try std.testing.expect(tab.setFloatingMinimized(&source, true));
    try std.testing.expect(tab.setFloatingPillPosition(&source, .{ .x = 0.375, .y = 0.25 }));
    try std.testing.expectEqual(@as(f32, 0.25), source.floating_x);
    try std.testing.expect(tab.setFloatingMinimized(&source, false));
    const restored = tab.computeLayout(800, 640, &buf);
    try std.testing.expectEqual(@as(usize, 2), restored.len);
    try std.testing.expectEqual(PaneBounds{ .x = 300, .y = 160, .width = 400, .height = 320 }, restored[0].floating_frame.?.bounds);

    try tab.splitPane(&right, &bottom, .horizontal, 0.5);
    try std.testing.expectEqual(frame.root, tab.floatingSplitRoot(&bottom).?);
    try std.testing.expectEqual(.horizontal, frame.root.second.?.direction);
    tab.detachPane(&bottom);
    try std.testing.expectEqual(&right, frame.root.second.?.pane.?);
    try std.testing.expect(tab.setPaneFloating(&right, false));
    try std.testing.expect(source.is_floating and !right.is_floating);
    try std.testing.expectEqual(@as(usize, 0), tab.floating_splits.items.len);
}

test "directional moves find a neighbor from the specified pane, not the active pane" {
    const a = std.testing.allocator;
    var tab = Tab.init(a, 1);
    defer {
        if (tab.root_split) |root| {
            root.deinit(a);
            a.destroy(root);
        }
        tab.panes.deinit(a);
    }
    var clicked = Pane.init(a);
    clicked.id = 1;
    var active = Pane.init(a);
    active.id = 2;
    try tab.appendPane(&clicked);
    try tab.splitActivePane(&active, .vertical, 0.5);

    try std.testing.expectEqual(&active, tab.activePane().?);
    try std.testing.expectEqual(null, tab.adjacentMoveTarget(&clicked, .left, 800, 600));
    try std.testing.expectEqual(&active, tab.adjacentMoveTarget(&clicked, .right, 800, 600).?);
    try std.testing.expect(tab.movePane(&clicked, .right, 800, 600, 0.08));
    try std.testing.expectEqual(&active, tab.adjacentMoveTarget(&clicked, .left, 800, 600).?);
}

pub const Tab = struct {
    allocator: std.mem.Allocator,
    id: usize,
    panes: std.ArrayList(*Pane),
    floating_splits: std.ArrayList(*SplitNode) = .empty,
    next_minimize_order: usize = 0,
    minimize_toggle_return: ?struct { order: usize, fallback_pane_id: usize } = null,
    active_pane: ?*Pane = null,
    /// App close-tab action waiting for remote session pane acknowledgements.
    close_after_session_ack: bool = false,
    root_split: ?*SplitNode = null,
    maximized_pane: ?*Pane = null,
    maximized_show_background: bool = false,

    pub const PaneIterator = struct {
        tab: *Tab,
        index: usize = 0,

        pub fn next(self: *PaneIterator) ?*Pane {
            if (self.index >= self.tab.panes.items.len) return null;
            const pane = self.tab.panes.items[self.index];
            self.index += 1;
            return pane;
        }
    };

    pub const Leaf = struct {
        node: *SplitNode,
        pane: *Pane,
    };

    pub const PaneSplitInfo = struct {
        direction: SplitDirection,
        size: f32,
    };

    pub const LeafIterator = struct {
        stack: [64]*SplitNode = undefined,
        len: usize = 0,

        pub fn init(root: ?*SplitNode) LeafIterator {
            var iter = LeafIterator{};
            if (root) |node| {
                iter.stack[0] = node;
                iter.len = 1;
            }
            return iter;
        }

        pub fn next(self: *LeafIterator) ?Leaf {
            while (self.len > 0) {
                self.len -= 1;
                const node = self.stack[self.len];
                switch (node.kind) {
                    .pane => {
                        const pane = node.pane orelse continue;
                        return .{ .node = node, .pane = pane };
                    },
                    .split => {
                        if (node.second) |second| {
                            self.stack[self.len] = second;
                            self.len += 1;
                        }
                        if (node.first) |first| {
                            self.stack[self.len] = first;
                            self.len += 1;
                        }
                    },
                }
            }
            return null;
        }
    };

    pub fn init(allocator: std.mem.Allocator, id: usize) Tab {
        return .{
            .allocator = allocator,
            .id = id,
            .panes = .empty,
        };
    }

    pub fn deinit(self: *Tab, runtime: *GhosttyRuntime) void {
        if (self.root_split) |root| {
            root.deinit(self.allocator);
            self.allocator.destroy(root);
        }
        for (self.floating_splits.items) |root| {
            root.deinit(self.allocator);
            self.allocator.destroy(root);
        }
        self.floating_splits.deinit(self.allocator);
        for (self.panes.items) |pane| {
            pane.deinit(runtime);
            self.allocator.destroy(pane);
        }
        self.panes.deinit(self.allocator);
        self.* = Tab.init(self.allocator, self.id);
    }

    pub fn appendPane(self: *Tab, pane: *Pane) !void {
        if (self.active_pane == null) {
            const root = try self.allocator.create(SplitNode);
            errdefer self.allocator.destroy(root);
            root.* = SplitNode.initPane(pane);
            try self.panes.append(self.allocator, pane);
            self.root_split = root;
            pane.is_hidden = false;
            self.active_pane = pane;
            return;
        }
        try self.panes.append(self.allocator, pane);
    }

    pub fn activePane(self: *Tab) ?*Pane {
        const pane = self.active_pane orelse return null;
        return if (pane.floating_minimized) null else pane;
    }

    pub fn paneIterator(self: *Tab) PaneIterator {
        return .{ .tab = self };
    }

    pub fn leafIterator(self: *Tab) LeafIterator {
        return LeafIterator.init(self.root_split);
    }

    pub fn splitActivePane(self: *Tab, new_pane: *Pane, direction: SplitDirection, ratio: f32) !void {
        const current_pane = self.active_pane orelse return error.NoActivePane;
        return self.splitPane(current_pane, new_pane, direction, ratio);
    }

    pub fn splitPane(self: *Tab, current_pane: *Pane, new_pane: *Pane, direction: SplitDirection, ratio: f32) !void {
        if (current_pane.is_floating) return self.splitFloatingPane(current_pane, new_pane, direction, ratio);
        const target = self.findPaneLeaf(current_pane) orelse return error.ActivePaneMissingFromLayout;
        try self.panes.ensureUnusedCapacity(self.allocator, 1);

        const existing_leaf = try self.allocator.create(SplitNode);
        errdefer self.allocator.destroy(existing_leaf);
        existing_leaf.* = SplitNode.initPane(current_pane);

        const new_leaf = try self.allocator.create(SplitNode);
        errdefer self.allocator.destroy(new_leaf);
        new_leaf.* = SplitNode.initPane(new_pane);

        target.* = SplitNode.initSplit(existing_leaf, new_leaf, direction, 1.0 - ratio);
        // Anchor metadata identifies this pane's split after later nested splits.
        new_pane.restore_anchor_id = current_pane.id;
        new_pane.restore_ratio = std.math.clamp(ratio, 0.05, 0.95);
        new_pane.restore_split_horizontal = direction == .horizontal;
        new_pane.restore_place_first = false;
        self.panes.appendAssumeCapacity(new_pane);
        self.active_pane = new_pane;
        self.maximized_pane = null;
    }

    fn splitFloatingPane(self: *Tab, source: *Pane, new_pane: *Pane, direction: SplitDirection, requested_ratio: f32) !void {
        if (self.panes.items.len >= MAX_LAYOUT_LEAVES) return error.ResourceExhausted;
        try self.panes.ensureUnusedCapacity(self.allocator, 1);
        const existing = if (self.floatingSplitRoot(source)) |root|
            floatingSplitTarget(root, source, @import("../session/layout.zig").max_depth - 1) orelse return error.ResourceExhausted
        else
            null;
        if (existing == null) try self.floating_splits.ensureUnusedCapacity(self.allocator, 1);
        const first = try self.allocator.create(SplitNode);
        errdefer self.allocator.destroy(first);
        const second = try self.allocator.create(SplitNode);
        errdefer self.allocator.destroy(second);
        const target = existing orelse try self.allocator.create(SplitNode);
        first.* = SplitNode.initPane(source);
        second.* = SplitNode.initPane(new_pane);
        const ratio = std.math.clamp(requested_ratio, 0.05, 0.95);
        target.* = SplitNode.initSplit(first, second, direction, 1.0 - ratio);
        if (existing == null) self.floating_splits.appendAssumeCapacity(target);
        copyFloatingBounds(new_pane, source);
        new_pane.is_floating = true;
        new_pane.floating_minimized = source.floating_minimized;
        new_pane.floating_minimize_order = source.floating_minimize_order;
        new_pane.floating_pill_position = source.floating_pill_position;
        new_pane.restore_anchor_id = source.id;
        new_pane.restore_ratio = ratio;
        new_pane.restore_split_horizontal = direction == .horizontal;
        new_pane.restore_place_first = false;
        self.panes.appendAssumeCapacity(new_pane);
        self.active_pane = new_pane;
        self.maximized_pane = null;
    }

    pub fn floatingSplitRoot(self: *const Tab, pane: *Pane) ?*SplitNode {
        if (!pane.is_floating) return null;
        for (self.floating_splits.items) |root| {
            if (layout.subtreeContainsPane(root, pane)) return root;
        }
        return null;
    }

    fn floatingSplitTarget(node: *SplitNode, pane: *Pane, remaining: usize) ?*SplitNode {
        if (remaining == 0) return null;
        if (node.kind == .pane) return if (node.pane == pane) node else null;
        return floatingSplitTarget(node.first.?, pane, remaining - 1) orelse
            floatingSplitTarget(node.second.?, pane, remaining - 1);
    }

    fn removeFromFloatingSplit(self: *Tab, pane: *Pane) void {
        const root = self.floatingSplitRoot(pane) orelse return;
        const sibling = layout.removePaneFromTree(self.allocator, root, pane);
        if (self.active_pane == pane and sibling != null) self.active_pane = sibling;
        if (root.kind == .pane) {
            const index = std.mem.indexOfScalar(*SplitNode, self.floating_splits.items, root).?;
            _ = self.floating_splits.orderedRemove(index);
            self.allocator.destroy(root);
        }
    }

    /// Split the whole tiled layout so `new_pane` spans one window edge:
    /// first (left/top) or second (right/bottom). `ratio` is the new pane's size.
    pub fn splitEdge(self: *Tab, new_pane: *Pane, direction: SplitDirection, ratio: f32, place_first: bool) !void {
        const root = self.root_split orelse return error.NoActivePane;
        try self.panes.ensureUnusedCapacity(self.allocator, 1);

        const existing = try self.allocator.create(SplitNode);
        errdefer self.allocator.destroy(existing);
        existing.* = root.*;

        const new_leaf = try self.allocator.create(SplitNode);
        errdefer self.allocator.destroy(new_leaf);
        new_leaf.* = SplitNode.initPane(new_pane);

        root.* = if (place_first)
            SplitNode.initSplit(new_leaf, existing, direction, ratio)
        else
            SplitNode.initSplit(existing, new_leaf, direction, 1.0 - ratio);
        // Any pane in the other subtree anchors the root split for restore.
        var leaves = LeafIterator.init(existing);
        new_pane.restore_anchor_id = if (leaves.next()) |leaf| leaf.pane.id else 0;
        new_pane.restore_ratio = std.math.clamp(ratio, 0.05, 0.95);
        new_pane.restore_split_horizontal = direction == .horizontal;
        new_pane.restore_place_first = place_first;
        new_pane.placed_edge = edgeFor(direction, place_first);
        self.panes.appendAssumeCapacity(new_pane);
        self.active_pane = new_pane;
        self.maximized_pane = null;
    }

    fn edgeFor(direction: SplitDirection, first: bool) types.PaneEdge {
        return switch (direction) {
            .vertical => if (first) .left else .right,
            .horizontal => if (first) .top else .bottom,
        };
    }

    fn leafPlacedAt(node: *const SplitNode, direction: SplitDirection, first: bool) ?*Pane {
        if (node.kind != .pane) return null;
        const pane = node.pane orelse return null;
        const edge = pane.placed_edge orelse return null;
        return if (edge == edgeFor(direction, first)) pane else null;
    }

    /// The edge `pane` is still docked to, or null once moves, closes or
    /// splits of the pane itself have taken it off the window edge. Edge panes
    /// wrap the tree, so walk inward through edge-docked siblings only.
    pub fn paneEdge(self: *const Tab, pane: *const Pane) ?types.PaneEdge {
        const wanted = pane.placed_edge orelse return null;
        var node = self.root_split orelse return null;
        while (node.kind == .split) {
            const first = node.first orelse return null;
            const second = node.second orelse return null;
            const docked_first = leafPlacedAt(first, node.direction, true);
            const docked_second = leafPlacedAt(second, node.direction, false);
            inline for (.{ docked_first, docked_second }) |docked| {
                if (docked) |candidate| if (candidate == pane) return wanted;
            }
            node = if (docked_first != null) second else if (docked_second != null) first else return null;
        }
        return null;
    }

    pub fn activeSplitRoot(self: *Tab) ?*SplitNode {
        return self.root_split;
    }

    pub fn splitInfoForPane(self: *Tab, pane: *Pane) ?PaneSplitInfo {
        const root = self.root_split orelse return null;
        if (pane.restore_anchor_id == 0) return null;
        for (self.panes.items) |candidate| {
            if (candidate.id != pane.restore_anchor_id) continue;
            return findSplitInfoBetween(root, candidate, pane);
        }
        return null;
    }

    fn findSplitInfoBetween(node: *SplitNode, anchor: *Pane, pane: *Pane) ?PaneSplitInfo {
        if (node.kind != .split) return null;
        const first = node.first orelse return null;
        const second = node.second orelse return null;
        const anchor_in_first = layout.findPaneLeafNode(first, anchor) != null;
        const pane_in_first = layout.findPaneLeafNode(first, pane) != null;
        const anchor_in_second = layout.findPaneLeafNode(second, anchor) != null;
        const pane_in_second = layout.findPaneLeafNode(second, pane) != null;

        if (anchor_in_first and pane_in_second) {
            return .{ .direction = node.direction, .size = 1.0 - node.ratio };
        }
        if (anchor_in_second and pane_in_first) {
            return .{ .direction = node.direction, .size = node.ratio };
        }
        if (anchor_in_first and pane_in_first) return findSplitInfoBetween(first, anchor, pane);
        if (anchor_in_second and pane_in_second) return findSplitInfoBetween(second, anchor, pane);
        return null;
    }

    /// Remove `pane` from this tab's split tree and panes list.
    /// The sibling of the removed leaf replaces the parent split node (collapsing
    /// the split). Focus moves to the sibling; if no sibling exists the root is
    /// cleared. Returns true if the tab is now empty (caller should close it).
    pub fn closePane(self: *Tab, runtime: *GhosttyRuntime, pane: *Pane) bool {
        if (self.maximized_pane == pane) self.maximized_pane = null;
        self.removeFromFloatingSplit(pane);
        // Collapse the split tree.
        if (self.root_split) |root| {
            if (root.kind == .pane and root.pane == pane) {
                // Last pane — clear root.
                root.deinit(self.allocator);
                self.allocator.destroy(root);
                self.root_split = null;
            } else {
                // Find and replace the parent split with the sibling.
                const sibling = layout.removePaneFromTree(self.allocator, root, pane);
                // `sibling` is the new focus candidate (may be null if not found).
                if (sibling) |s| {
                    if (self.active_pane == pane) {
                        self.active_pane = s;
                    }
                }
            }
        }

        // Remove from panes list and free.
        for (self.panes.items, 0..) |p, i| {
            if (p == pane) {
                _ = self.panes.orderedRemove(i);
                break;
            }
        }
        pane.deinit(runtime);
        self.allocator.destroy(pane);

        // If active_pane pointed at the dead pane, pick any survivor.
        if (self.active_pane == pane or self.active_pane == null) {
            self.active_pane = if (self.panes.items.len > 0) self.panes.items[self.panes.items.len - 1] else null;
        }
        self.ensureVisibleActivePane();

        return self.panes.items.len == 0;
    }

    /// Remove `pane` from this tab's split tree and panes list without freeing.
    /// The pane is returned intact for reuse elsewhere (e.g. moving to another tab).
    pub fn detachPane(self: *Tab, pane: *Pane) void {
        if (self.maximized_pane == pane) self.maximized_pane = null;
        self.removeFromFloatingSplit(pane);
        if (self.root_split) |root| {
            if (root.kind == .pane and root.pane == pane) {
                root.deinit(self.allocator);
                self.allocator.destroy(root);
                self.root_split = null;
            } else {
                const sibling = layout.removePaneFromTree(self.allocator, root, pane);
                if (sibling) |s| {
                    if (self.active_pane == pane) self.active_pane = s;
                }
            }
        }
        for (self.panes.items, 0..) |p, i| {
            if (p == pane) {
                _ = self.panes.orderedRemove(i);
                break;
            }
        }
        if (self.active_pane == pane or self.active_pane == null) {
            self.active_pane = if (self.panes.items.len > 0) self.panes.items[self.panes.items.len - 1] else null;
        }
        self.ensureVisibleActivePane();
    }

    fn ensureVisibleActivePane(self: *Tab) void {
        if (self.active_pane) |active| {
            if (!active.is_hidden and !active.floating_minimized) return;
        }
        for (self.panes.items) |candidate| {
            if (candidate.is_hidden or candidate.floating_minimized) continue;
            self.active_pane = candidate;
            return;
        }
        // A tab with only pills has no focused terminal, but still has a
        // member to use as its saved active pane.
        for (self.panes.items) |candidate| {
            if (candidate.is_hidden or !candidate.floating_minimized) continue;
            self.active_pane = candidate;
            return;
        }
        if (self.panes.items.len == 0) {
            self.active_pane = null;
            return;
        }
        const replacement = self.panes.items[0];
        replacement.is_hidden = false;
        self.active_pane = replacement;
    }

    /// Compute pixel bounds for every leaf pane in this tab's split tree.
    /// Returns a slice into `out` (length = number of panes).
    pub fn computeLayout(self: *Tab, window_width: u32, window_height: u32, out: []LayoutLeaf) []LayoutLeaf {
        return self.computeLayoutInBounds(.{
            .x = 0,
            .y = 0,
            .width = window_width,
            .height = window_height,
        }, out, 0, 0);
    }

    pub fn computeLayoutInBounds(self: *Tab, bounds: PaneBounds, out: []LayoutLeaf, cell_w: u32, cell_h: u32) []LayoutLeaf {
        var written: usize = 0;
        if (self.maximized_pane) |pane| {
            if (self.maximized_show_background) {
                if (self.root_split) |root| {
                    layout.layoutVisibleTree(root, bounds, out, &written, null, cell_w, cell_h);
                }
            }
            if (!pane.is_hidden and written < out.len) {
                out[written] = .{ .pane = pane, .bounds = bounds };
                written += 1;
            }
        } else if (self.root_split) |root| {
            layout.layoutVisibleTree(root, bounds, out, &written, null, cell_w, cell_h);
        }

        for (self.panes.items) |pane| {
            if (!pane.is_floating or pane.is_hidden or pane.floating_minimized) continue;
            if (written >= out.len) break;
            const frame_bounds = layout.floatingPaneBounds(bounds, pane);
            if (self.floatingSplitRoot(pane)) |root| {
                if (self.maximized_pane) |maximized| {
                    if (layout.subtreeContainsPane(root, maximized)) continue;
                }
                var leaves = LeafIterator.init(root);
                while (leaves.next()) |leaf| {
                    if (leaf.pane.is_hidden) continue;
                    if (leaf.pane == pane) {
                        layout.layoutFloatingTree(.{ .root = root, .bounds = frame_bounds }, out, &written, cell_w, cell_h);
                    }
                    break;
                }
            } else if (self.maximized_pane != pane) {
                out[written] = .{ .pane = pane, .bounds = frame_bounds };
                written += 1;
            }
        }

        return out[0..written];
    }

    pub fn floatingPillPane(self: *const Tab, pane: *Pane) bool {
        if (!pane.is_floating or !pane.floating_minimized or pane.is_hidden) return false;
        const root = self.floatingSplitRoot(pane) orelse return true;
        var leaves = LeafIterator.init(root);
        while (leaves.next()) |leaf| {
            if (!leaf.pane.is_hidden) return leaf.pane == pane;
        }
        return false;
    }

    pub fn setFloatingMinimized(self: *Tab, pane: *Pane, minimized: bool) bool {
        if (!pane.is_floating or pane.is_hidden or pane.floating_minimized == minimized) return false;
        if (!minimized) {
            if (pane.floating_pill_position) |position| {
                _ = self.setFloatingPaneBounds(pane, position.x, position.y, pane.floating_width, pane.floating_height);
            }
        }
        if (minimized) self.next_minimize_order += 1;
        const order = if (minimized) self.next_minimize_order else 0;
        pane.floating_minimized = minimized;
        pane.floating_minimize_order = order;
        pane.floating_pill_position = null;
        if (self.floatingSplitRoot(pane)) |root| {
            var leaves = LeafIterator.init(root);
            while (leaves.next()) |leaf| {
                leaf.pane.floating_minimized = minimized;
                leaf.pane.floating_minimize_order = order;
                leaf.pane.floating_pill_position = null;
            }
        }
        if (minimized) {
            if (self.maximized_pane) |maximized| {
                if (maximized.floating_minimized) _ = self.setPaneMaximized(maximized, false, false);
            }
            self.ensureVisibleActivePane();
        } else {
            self.active_pane = pane;
        }
        return true;
    }

    pub fn latestFloatingPill(self: *const Tab) ?*Pane {
        var latest: ?*Pane = null;
        for (self.panes.items) |pane| {
            if (!self.floatingPillPane(pane)) continue;
            if (latest == null or pane.floating_minimize_order >= latest.?.floating_minimize_order) latest = pane;
        }
        return latest;
    }

    pub fn setFloatingPillPosition(self: *Tab, pane: *Pane, position: Pane.PillPosition) bool {
        if (!pane.is_floating or !pane.floating_minimized or pane.is_hidden) return false;
        if (pane.floating_pill_position) |current| {
            if (current.x == position.x and current.y == position.y) return false;
        }
        pane.floating_pill_position = position;
        if (self.floatingSplitRoot(pane)) |root| {
            var leaves = LeafIterator.init(root);
            while (leaves.next()) |leaf| leaf.pane.floating_pill_position = position;
        }
        return true;
    }

    /// Hiding is a presentation operation, not a close/detach. Keep the last
    /// visible pane so this tab always has a usable focus target.
    pub fn setPaneVisible(self: *Tab, pane: *Pane, visible: bool) bool {
        if (pane.is_hidden == !visible) return true;
        if (!visible) {
            var replacement: ?*Pane = null;
            for (self.panes.items) |candidate| {
                if (candidate != pane and !candidate.is_hidden and !candidate.floating_minimized) {
                    replacement = candidate;
                    break;
                }
            }
            if (replacement == null) return false;
            if (self.active_pane == pane) self.active_pane = replacement;
            if (self.maximized_pane == pane) {
                self.maximized_pane = null;
                self.maximized_show_background = false;
            }
        }
        pane.is_hidden = !visible;
        return true;
    }

    pub fn isPaneMaximized(self: *const Tab, pane: *const Pane) bool {
        return self.maximized_pane == pane;
    }

    pub fn setPaneMaximized(self: *Tab, pane: *Pane, enabled: bool, show_background: bool) bool {
        if (!enabled) {
            self.maximized_pane = null;
            self.maximized_show_background = false;
            return false;
        }
        if (pane.floating_minimized) return false;
        self.maximized_pane = pane;
        self.maximized_show_background = show_background;
        self.active_pane = pane;
        return true;
    }

    pub fn togglePaneMaximized(self: *Tab, pane: *Pane, show_background: bool) bool {
        if (self.maximized_pane == pane) {
            if (self.maximized_show_background != show_background) {
                self.maximized_show_background = show_background;
                return true;
            }
            return self.setPaneMaximized(pane, false, false);
        }
        return self.setPaneMaximized(pane, true, show_background);
    }

    pub fn setPaneFloating(self: *Tab, pane: *Pane, floating: bool) bool {
        return self.setPaneFloatingWithFocus(pane, floating, true);
    }

    pub fn setPaneFloatingWithFocus(self: *Tab, pane: *Pane, floating: bool, focus: bool) bool {
        if (pane.is_floating == floating) return floating;
        if (floating) {
            if (self.active_pane) |active| {
                if (active != pane and !active.is_floating) {
                    pane.restore_anchor_id = active.id;
                }
            }
            pane.is_floating = true;
        } else {
            if (self.findPaneLeaf(pane) == null) {
                if (!self.reinsertFloatingPane(pane)) return false;
            }
            const previous_active = self.active_pane;
            self.removeFromFloatingSplit(pane);
            pane.is_floating = false;
            pane.floating_minimized = false;
            pane.floating_pill_position = null;
            pane.floating_x = Pane.default_floating_x;
            pane.floating_y = Pane.default_floating_y;
            pane.floating_width = Pane.default_floating_width;
            pane.floating_height = Pane.default_floating_height;
            self.active_pane = if (focus) pane else previous_active;
            return true;
        }
        if (self.maximized_pane == pane and floating) self.maximized_pane = null;
        if (floating and focus) self.active_pane = pane;
        return pane.is_floating;
    }

    pub fn setFloatingPaneBounds(self: *Tab, pane: *Pane, x: f32, y: f32, width: f32, height: f32) bool {
        pane.floating_x = std.math.clamp(x, 0.0, 1.0);
        pane.floating_y = std.math.clamp(y, 0.0, 1.0);
        pane.floating_width = std.math.clamp(width, 0.2, 1.0);
        pane.floating_height = std.math.clamp(height, 0.15, 1.0);
        if (pane.floating_x + pane.floating_width > 1.0) pane.floating_x = 1.0 - pane.floating_width;
        if (pane.floating_y + pane.floating_height > 1.0) pane.floating_y = 1.0 - pane.floating_height;
        if (pane.floating_x < 0.0) pane.floating_x = 0.0;
        if (pane.floating_y < 0.0) pane.floating_y = 0.0;
        if (self.floatingSplitRoot(pane)) |root| {
            var leaves = LeafIterator.init(root);
            while (leaves.next()) |leaf| copyFloatingBounds(leaf.pane, pane);
        }
        return true;
    }

    pub fn copyFloatingBounds(dest: *Pane, source: *const Pane) void {
        dest.floating_x = source.floating_x;
        dest.floating_y = source.floating_y;
        dest.floating_width = source.floating_width;
        dest.floating_height = source.floating_height;
    }

    pub fn movePane(self: *Tab, pane: *Pane, direction: FocusDirection, window_width: u32, window_height: u32, amount: f32) bool {
        if (pane.is_floating) {
            const delta = std.math.clamp(amount, 0.01, 0.5);
            switch (direction) {
                .left => pane.floating_x -= delta,
                .right => pane.floating_x += delta,
                .up => pane.floating_y -= delta,
                .down => pane.floating_y += delta,
            }
            _ = self.setFloatingPaneBounds(pane, pane.floating_x, pane.floating_y, pane.floating_width, pane.floating_height);
            return true;
        }

        const target = self.adjacentMoveTarget(pane, direction, window_width, window_height) orelse return false;
        return self.swapPanePositions(pane, target);
    }

    pub fn adjacentMoveTarget(self: *Tab, pane: *Pane, direction: FocusDirection, window_width: u32, window_height: u32) ?*Pane {
        var layout_buf: [MAX_LAYOUT_LEAVES]LayoutLeaf = undefined;
        const leaves = self.computeLayout(window_width, window_height, &layout_buf);
        return layout.findAdjacentPane(leaves, pane, direction);
    }

    pub fn swapPanePositions(self: *Tab, first_pane: *Pane, second_pane: *Pane) bool {
        if (first_pane == second_pane) return true;
        const first_leaf = self.findPaneLeaf(first_pane) orelse return false;
        const second_leaf = self.findPaneLeaf(second_pane) orelse return false;
        first_leaf.pane = second_pane;
        second_leaf.pane = first_pane;
        return true;
    }

    fn findPaneLeaf(self: *Tab, pane: *Pane) ?*SplitNode {
        const root = self.root_split orelse return null;
        return layout.findPaneLeafNode(root, pane);
    }

    fn reinsertFloatingPane(self: *Tab, pane: *Pane) bool {
        const root = self.root_split orelse {
            // A restored all-floating tab has no tiled tree yet.
            const leaf = self.allocator.create(SplitNode) catch return false;
            leaf.* = SplitNode.initPane(pane);
            self.root_split = leaf;
            return true;
        };

        var anchor: ?*Pane = null;
        if (pane.restore_anchor_id != 0) {
            for (self.panes.items) |candidate| {
                if (candidate.id == pane.restore_anchor_id and candidate != pane and !candidate.is_floating) {
                    anchor = candidate;
                    break;
                }
            }
        }
        if (anchor == null) {
            for (self.panes.items) |candidate| {
                if (candidate != pane and !candidate.is_floating) {
                    anchor = candidate;
                    break;
                }
            }
        }

        // An all-floating tab can still hold its original tiled leaves.
        var leaves = LeafIterator.init(root);
        const anchor_pane = anchor orelse (leaves.next() orelse return false).pane;
        const target = layout.findPaneLeafNode(root, anchor_pane) orelse return false;

        const existing_leaf = self.allocator.create(SplitNode) catch return false;
        errdefer self.allocator.destroy(existing_leaf);
        existing_leaf.* = SplitNode.initPane(anchor_pane);

        const new_leaf = self.allocator.create(SplitNode) catch return false;
        errdefer self.allocator.destroy(new_leaf);
        new_leaf.* = SplitNode.initPane(pane);

        const direction: SplitDirection = if (pane.restore_split_horizontal) .horizontal else .vertical;
        const ratio = std.math.clamp(pane.restore_ratio, 0.05, 0.95);
        if (pane.restore_place_first) {
            target.* = SplitNode.initSplit(new_leaf, existing_leaf, direction, ratio);
        } else {
            target.* = SplitNode.initSplit(existing_leaf, new_leaf, direction, 1.0 - ratio);
        }
        pane.restore_anchor_id = anchor_pane.id;
        return true;
    }
};
