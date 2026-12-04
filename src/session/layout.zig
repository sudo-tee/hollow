//! Portable client layout blob. Pane references are owner IDs, never GUI IDs.
//! Revision checks and persistence policy belong to the caller, not this codec.
const std = @import("std");

pub const max_panes = 1024;
pub const max_tab_panes = 64;
pub const max_depth = 32;
pub const max_bytes = 256 * 1024;
/// Four slots per scope: workspace and window-global.
pub const max_docks = 8;

pub const DockEdge = enum { left, right, top, bottom };
pub const DockScope = enum { global, workspace };

pub const Dock = struct {
    pane: u32,
    edge: DockEdge,
    scope: DockScope = .workspace,
    ratio: f32 = 0.5,
};

pub const Layout = struct {
    version: u32 = 1,
    name: ?[]const u8 = null,
    active_tab: usize = 0,
    tabs: []const Tab,
    docks: []const Dock = &.{},
    hidden: []const u32 = &.{},
};

pub const Tab = struct {
    active_pane: u32,
    root: ?usize = null,
    nodes: []const Node = &.{},
    floating: []const Floating = &.{},
    /// Version 2: independent split trees whose leaves reference `floating`.
    floating_splits: ?[]const FloatingSplit = null,
    maximized_pane: ?u32 = null,
    maximized_show_background: bool = false,

    pub fn jsonStringify(self: Tab, writer: anytype) !void {
        try writer.beginObject();
        inline for (@typeInfo(Tab).@"struct".field_names) |name| {
            if (!std.mem.eql(u8, name, "floating_splits") or self.floating_splits != null) {
                try writer.objectField(name);
                try writer.write(@field(self, name));
            }
        }
        try writer.endObject();
    }
};

pub const FloatingSplit = struct {
    root: usize,
    nodes: []const Node,
};

pub const Node = struct {
    pane: ?u32 = null,
    first: ?usize = null,
    second: ?usize = null,
    direction: enum { horizontal, vertical } = .vertical,
    ratio: f32 = 0.5,
};

pub const Floating = struct {
    pane: u32,
    x: f32 = 0.15,
    y: f32 = 0.1,
    width: f32 = 0.7,
    height: f32 = 0.75,
    anchor: ?u32 = null,
    restore_ratio: f32 = 0.5,
    restore_horizontal: bool = false,
    restore_first: bool = false,
    minimized: bool = false,
    pill_position: ?struct { x: f32, y: f32 } = null,

    pub fn jsonStringify(self: Floating, writer: anytype) !void {
        try writer.beginObject();
        inline for (@typeInfo(Floating).@"struct".field_names) |name| {
            if ((!std.mem.eql(u8, name, "minimized") or self.minimized) and
                (!std.mem.eql(u8, name, "pill_position") or self.pill_position != null))
            {
                try writer.objectField(name);
                try writer.write(@field(self, name));
            }
        }
        try writer.endObject();
    }
};

/// The returned arena owns all strings and arrays, independent of input bytes.
pub fn decode(a: std.mem.Allocator, bytes: []const u8, panes: []const u32) !std.json.Parsed(Layout) {
    if (bytes.len > max_bytes) return error.SessionLayoutTooLarge;
    const parsed = std.json.parseFromSlice(Layout, a, bytes, .{
        .allocate = .alloc_always,
        .ignore_unknown_fields = false,
    }) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        else => return error.InvalidSessionLayout,
    };
    errdefer parsed.deinit();
    try validate(parsed.value, panes);
    return parsed;
}

pub const Reconciled = struct {
    parsed: std.json.Parsed(Layout),
    /// The blob referenced closed panes or omitted live ones.
    changed: bool,

    pub fn deinit(self: Reconciled) void {
        self.parsed.deinit();
    }
};

/// Attach-time decode. The owner keeps the last saved blob across spawn and
/// close, so it may reference closed panes or omit new ones: missing panes are
/// pruned (splits collapse into the surviving child) and unreferenced panes
/// become trailing tabs, in owner order. A malformed blob is
/// `InvalidSessionLayout`; callers fall back to one tab per pane. An unknown
/// version stays an error so an older client never overwrites a newer layout.
pub fn decodeReconciled(a: std.mem.Allocator, bytes: []const u8, panes: []const u32) !Reconciled {
    if (bytes.len > max_bytes) return error.SessionLayoutTooLarge;
    if (panes.len == 0 or panes.len > max_panes) return error.InvalidSessionLayout;
    var parsed = std.json.parseFromSlice(Layout, a, bytes, .{
        .allocate = .alloc_always,
        .ignore_unknown_fields = false,
    }) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        else => return error.InvalidSessionLayout,
    };
    errdefer parsed.deinit();
    if (!supportedVersion(parsed.value.version)) return error.UnsupportedSessionLayout;
    const arena = parsed.arena.allocator();
    var claimed: [max_panes]bool = @splat(false);
    var changed = false;
    var tabs: std.ArrayList(Tab) = .empty;
    try tabs.ensureTotalCapacity(arena, @min(parsed.value.tabs.len, max_panes) + panes.len);
    var active_tab: usize = 0;
    if (parsed.value.tabs.len > max_panes or parsed.value.active_tab >= @max(parsed.value.tabs.len, 1))
        return error.InvalidSessionLayout;
    for (parsed.value.tabs, 0..) |tab, old_index| {
        if (tab.nodes.len > max_nodes or tab.floating.len > max_tab_panes or (tab.root == null) != (tab.nodes.len == 0))
            return error.InvalidSessionLayout;
        var pruner: Pruner = .{ .source = tab.nodes, .panes = panes, .claimed = &claimed };
        pruner.nodes = try arena.alloc(Node, tab.nodes.len);
        const root = if (tab.root) |index| try pruner.visit(index, 1) else null;
        for (pruner.visited[0..tab.nodes.len]) |reached| if (!reached) return error.InvalidSessionLayout;
        var floating: std.ArrayList(Floating) = .empty;
        try floating.ensureTotalCapacity(arena, tab.floating.len);
        for (tab.floating) |item| {
            if (pruner.claim(item.pane)) floating.appendAssumeCapacity(item);
        }
        const members = pruner.members[0..pruner.count];
        changed = changed or pruner.pruned or floating.items.len != tab.floating.len;
        if (members.len == 0) {
            if (old_index == parsed.value.active_tab) active_tab = tabs.items.len -| 1;
            continue;
        }
        for (floating.items) |*item| if (item.anchor) |id| {
            if (id == item.pane or std.mem.indexOfScalar(u32, members, id) == null) {
                item.anchor = null;
                changed = true;
            }
        };
        var result = tab;
        // Pruning renumbers nodes in post-order; an intact tree keeps its own.
        if (pruner.pruned) {
            result.root = root;
            result.nodes = pruner.nodes[0..pruner.used];
        }
        result.floating = floating.items;
        if (tab.floating_splits) |frames| {
            if (parsed.value.version < 2 or frames.len > max_tab_panes / 2) return error.InvalidSessionLayout;
            var float_ids: [max_tab_panes]u32 = undefined;
            for (floating.items, 0..) |item, i| float_ids[i] = item.pane;
            var frame_claimed: [max_panes]bool = @splat(false);
            var surviving: std.ArrayList(FloatingSplit) = .empty;
            try surviving.ensureTotalCapacity(arena, frames.len);
            for (frames) |frame| {
                if (frame.nodes.len > max_nodes) return error.InvalidSessionLayout;
                var frame_pruner: Pruner = .{
                    .source = frame.nodes,
                    .panes = float_ids[0..floating.items.len],
                    .claimed = &frame_claimed,
                    .nodes = try arena.alloc(Node, frame.nodes.len),
                };
                const frame_root = try frame_pruner.visit(frame.root, 1);
                for (frame_pruner.visited[0..frame.nodes.len]) |reached| if (!reached) return error.InvalidSessionLayout;
                changed = changed or frame_pruner.pruned or frame_pruner.count < 2;
                if (frame_pruner.count < 2) continue;
                surviving.appendAssumeCapacity(if (frame_pruner.pruned)
                    .{ .root = frame_root.?, .nodes = frame_pruner.nodes[0..frame_pruner.used] }
                else
                    frame);
            }
            result.floating_splits = if (surviving.items.len == 0) null else surviving.items;
        }
        if (std.mem.indexOfScalar(u32, members, tab.active_pane) == null) {
            result.active_pane = members[0];
            changed = true;
        }
        if (tab.maximized_pane) |id| if (std.mem.indexOfScalar(u32, members, id) == null) {
            result.maximized_pane = null;
            changed = true;
        };
        if (old_index == parsed.value.active_tab) active_tab = tabs.items.len;
        tabs.appendAssumeCapacity(result);
    }
    if (parsed.value.docks.len > max_docks or parsed.value.hidden.len > max_panes)
        return error.InvalidSessionLayout;
    // Docks claim panes after tabs so tab membership wins stale duplicates.
    var dock_slots: [max_docks]bool = @splat(false);
    var docks: std.ArrayList(Dock) = .empty;
    try docks.ensureTotalCapacity(arena, parsed.value.docks.len);
    for (parsed.value.docks) |dock| {
        if (!inRange(dock.ratio, 0.05, 0.95)) return error.InvalidSessionLayout;
        const index = std.mem.indexOfScalar(u32, panes, dock.pane) orelse {
            changed = true;
            continue;
        };
        const slot = @as(usize, @backingInt(dock.scope)) * 4 + @backingInt(dock.edge);
        if (claimed[index] or dock_slots[slot]) {
            changed = true;
            continue;
        }
        claimed[index] = true;
        dock_slots[slot] = true;
        docks.appendAssumeCapacity(dock);
    }
    if (docks.items.len != parsed.value.docks.len) changed = true;
    parsed.value.docks = docks.items;
    for (panes, 0..) |id, i| {
        if (claimed[i]) continue;
        const node = try arena.alloc(Node, 1);
        node[0] = .{ .pane = id };
        tabs.appendAssumeCapacity(.{ .active_pane = id, .root = 0, .nodes = node });
        changed = true;
    }
    if (tabs.items.len != parsed.value.tabs.len) changed = true;
    parsed.value.tabs = tabs.items;
    parsed.value.active_tab = @min(active_tab, tabs.items.len - 1);
    // Hidden is orthogonal to ownership; drop stale, duplicate and active
    // references so restored tabs keep at least one visible pane.
    var hidden_seen: [max_panes]bool = @splat(false);
    var hidden: std.ArrayList(u32) = .empty;
    try hidden.ensureTotalCapacity(arena, parsed.value.hidden.len);
    for (parsed.value.hidden) |id| {
        const index = std.mem.indexOfScalar(u32, panes, id) orelse {
            changed = true;
            continue;
        };
        if (hidden_seen[index] or isActivePane(parsed.value.tabs, id)) {
            changed = true;
            continue;
        }
        hidden_seen[index] = true;
        hidden.appendAssumeCapacity(id);
    }
    if (hidden.items.len != parsed.value.hidden.len) changed = true;
    parsed.value.hidden = hidden.items;
    try validate(parsed.value, panes);
    return .{ .parsed = parsed, .changed = changed };
}

/// Rebuilds one tab's split tree keeping only live, not yet claimed panes.
/// Structural errors (cycles, bad indices, depth, ratios) still reject.
const Pruner = struct {
    source: []const Node,
    panes: []const u32,
    claimed: *[max_panes]bool,
    nodes: []Node = &.{},
    used: usize = 0,
    visited: [max_nodes]bool = @splat(false),
    members: [max_tab_panes]u32 = undefined,
    count: usize = 0,
    pruned: bool = false,

    fn claim(self: *Pruner, id: u32) bool {
        const index = std.mem.indexOfScalar(u32, self.panes, id) orelse return false;
        if (self.claimed[index] or self.count == max_tab_panes) return false;
        self.claimed[index] = true;
        self.members[self.count] = id;
        self.count += 1;
        return true;
    }

    fn visit(self: *Pruner, index: usize, depth: usize) Invalid!?usize {
        if (index >= self.source.len or depth > max_depth or self.visited[index]) return error.InvalidSessionLayout;
        self.visited[index] = true;
        const node = self.source[index];
        if (!inRange(node.ratio, 0.05, 0.95)) return error.InvalidSessionLayout;
        if (node.pane) |id| {
            if (node.first != null or node.second != null) return error.InvalidSessionLayout;
            if (!self.claim(id)) {
                self.pruned = true;
                return null;
            }
            return self.append(node);
        }
        const first = try self.visit(node.first orelse return error.InvalidSessionLayout, depth + 1);
        const second = try self.visit(node.second orelse return error.InvalidSessionLayout, depth + 1);
        if (first == null) return second;
        if (second == null) return first;
        var split = node;
        split.first = first;
        split.second = second;
        return self.append(split);
    }

    fn append(self: *Pruner, node: Node) usize {
        self.nodes[self.used] = node;
        self.used += 1;
        return self.used - 1;
    }
};

/// Discovery-only: the saved workspace name, without validating geometry.
/// Null for empty, oversized, foreign-version or malformed blobs.
pub fn peekName(a: std.mem.Allocator, bytes: []const u8) !?[]u8 {
    if (bytes.len == 0 or bytes.len > max_bytes) return null;
    const Header = struct { version: u32 = 1, name: ?[]const u8 = null };
    const parsed = std.json.parseFromSlice(Header, a, bytes, .{ .ignore_unknown_fields = true }) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        else => return null,
    };
    defer parsed.deinit();
    if (!supportedVersion(parsed.value.version)) return null;
    return if (parsed.value.name) |name| try a.dupe(u8, name) else null;
}

/// Caller owns the encoded bytes. A fixed writer bounds serialization memory.
pub fn encode(a: std.mem.Allocator, value: Layout, panes: []const u32) ![]u8 {
    try validate(value, panes);
    const buffer = try a.alloc(u8, max_bytes);
    errdefer a.free(buffer);
    var writer = std.Io.Writer.fixed(buffer);
    std.json.Stringify.value(value, .{}, &writer) catch return error.SessionLayoutTooLarge;
    return a.realloc(buffer, writer.buffered().len);
}

const max_nodes = 2 * max_tab_panes - 1;
const Invalid = error{InvalidSessionLayout};

fn supportedVersion(version: u32) bool {
    return version >= 1 and version <= 3;
}

pub fn validate(value: Layout, panes: []const u32) !void {
    if (!supportedVersion(value.version)) return error.UnsupportedSessionLayout;
    if (panes.len == 0 or panes.len > max_panes or value.tabs.len == 0 or
        value.tabs.len > max_panes or value.active_tab >= value.tabs.len)
        return error.InvalidSessionLayout;
    for (panes, 0..) |id, i| {
        if (id == 0 or std.mem.indexOfScalar(u32, panes[0..i], id) != null)
            return error.InvalidSessionLayout;
    }

    var seen: [max_panes]bool = @splat(false);
    for (value.tabs) |tab| {
        if (tab.nodes.len > max_nodes or tab.floating.len > max_tab_panes or
            (tab.root == null) != (tab.nodes.len == 0))
            return error.InvalidSessionLayout;

        var members: [max_tab_panes]u32 = undefined;
        var count: usize = 0;
        var visited: [max_nodes]bool = @splat(false);
        if (tab.root) |root| try visit(tab.nodes, root, 1, &visited, &members, &count, panes, &seen);
        for (visited[0..tab.nodes.len]) |reached| {
            if (!reached) return error.InvalidSessionLayout;
        }
        for (tab.floating) |floating| {
            if (!inRange(floating.x, 0, 1) or !inRange(floating.y, 0, 1) or
                (floating.minimized and value.version < 3) or
                !inRange(floating.width, 0, 1) or floating.width == 0 or
                !inRange(floating.height, 0, 1) or floating.height == 0 or
                !inRange(floating.restore_ratio, 0.05, 0.95))
                return error.InvalidSessionLayout;
            if (floating.pill_position) |position| {
                if (!floating.minimized or !inRange(position.x, 0, 1) or !inRange(position.y, 0, 1)) return error.InvalidSessionLayout;
            }
            try addPane(floating.pane, &members, &count, panes, &seen);
        }
        if (tab.floating_splits) |frames| {
            if (value.version < 2 or frames.len > max_tab_panes / 2) return error.InvalidSessionLayout;
            const float_ids = members[count - tab.floating.len .. count];
            var frame_seen: [max_panes]bool = @splat(false);
            for (frames) |frame| {
                if (frame.nodes.len > max_nodes) return error.InvalidSessionLayout;
                var frame_visited: [max_nodes]bool = @splat(false);
                var frame_members: [max_tab_panes]u32 = undefined;
                var frame_count: usize = 0;
                try visit(frame.nodes, frame.root, 1, &frame_visited, &frame_members, &frame_count, float_ids, &frame_seen);
                if (frame_count < 2) return error.InvalidSessionLayout;
                for (frame_visited[0..frame.nodes.len]) |reached| if (!reached) return error.InvalidSessionLayout;
            }
        }
        const ids = members[0..count];
        if (std.mem.indexOfScalar(u32, ids, tab.active_pane) == null)
            return error.InvalidSessionLayout;
        if (tab.maximized_pane) |id| {
            if (std.mem.indexOfScalar(u32, ids, id) == null) return error.InvalidSessionLayout;
        }
        for (tab.floating) |floating| {
            if (floating.anchor) |id| {
                if (id == floating.pane or std.mem.indexOfScalar(u32, ids, id) == null)
                    return error.InvalidSessionLayout;
            }
        }
    }
    if (value.docks.len > max_docks or value.hidden.len > max_panes)
        return error.InvalidSessionLayout;
    var dock_slots: [max_docks]bool = @splat(false);
    for (value.docks) |dock| {
        if (!inRange(dock.ratio, 0.05, 0.95)) return error.InvalidSessionLayout;
        const slot = @as(usize, @backingInt(dock.scope)) * 4 + @backingInt(dock.edge);
        if (dock_slots[slot]) return error.InvalidSessionLayout;
        dock_slots[slot] = true;
        try claimPane(dock.pane, panes, &seen);
    }
    for (seen[0..panes.len]) |present| {
        if (!present) return error.InvalidSessionLayout;
    }
    var hidden_seen: [max_panes]bool = @splat(false);
    for (value.hidden) |id| {
        const index = std.mem.indexOfScalar(u32, panes, id) orelse return error.InvalidSessionLayout;
        if (hidden_seen[index]) return error.InvalidSessionLayout;
        hidden_seen[index] = true;
        if (isActivePane(value.tabs, id)) return error.InvalidSessionLayout;
    }
}

fn isActivePane(tabs: []const Tab, id: u32) bool {
    for (tabs) |tab| if (tab.active_pane == id) return true;
    return false;
}

fn claimPane(id: u32, panes: []const u32, seen: *[max_panes]bool) Invalid!void {
    const index = std.mem.indexOfScalar(u32, panes, id) orelse return error.InvalidSessionLayout;
    if (seen[index]) return error.InvalidSessionLayout;
    seen[index] = true;
}

fn inRange(value: f32, min: f32, max: f32) bool {
    return std.math.isFinite(value) and value >= min and value <= max;
}

fn addPane(id: u32, members: *[max_tab_panes]u32, count: *usize, panes: []const u32, seen: *[max_panes]bool) Invalid!void {
    if (count.* == max_tab_panes) return error.InvalidSessionLayout;
    const index = std.mem.indexOfScalar(u32, panes, id) orelse return error.InvalidSessionLayout;
    if (seen[index]) return error.InvalidSessionLayout;
    seen[index] = true;
    members[count.*] = id;
    count.* += 1;
}

fn visit(nodes: []const Node, index: usize, depth: usize, visited: *[max_nodes]bool, members: *[max_tab_panes]u32, count: *usize, panes: []const u32, seen: *[max_panes]bool) Invalid!void {
    // Check bounds and depth before indexing or recursing, including cycles.
    if (index >= nodes.len or depth > max_depth or visited[index]) return error.InvalidSessionLayout;
    visited[index] = true;
    const node = nodes[index];
    if (!inRange(node.ratio, 0.05, 0.95)) return error.InvalidSessionLayout;
    if (node.pane) |id| {
        if (node.first != null or node.second != null) return error.InvalidSessionLayout;
        try addPane(id, members, count, panes, seen);
    } else {
        const first = node.first orelse return error.InvalidSessionLayout;
        const second = node.second orelse return error.InvalidSessionLayout;
        try visit(nodes, first, depth + 1, visited, members, count, panes, seen);
        try visit(nodes, second, depth + 1, visited, members, count, panes, seen);
    }
}

test "session pane layout roundtrip nested splits floating and tabs" {
    const a = std.testing.allocator;
    const panes = [_]u32{ 11, 22, 33, 44, 55, 0xffffffff };
    const value: Layout = .{ .name = "work \"🌙\"", .active_tab = 1, .tabs = &.{
        .{
            .active_pane = 44,
            .root = 0,
            .nodes = &.{
                .{ .first = 1, .second = 2, .direction = .horizontal, .ratio = 0.3 },
                .{ .pane = 11 },
                .{ .first = 3, .second = 4 },
                .{ .pane = 22 },
                .{ .pane = 33 },
            },
            .floating = &.{.{ .pane = 44, .anchor = 22, .restore_horizontal = true, .restore_first = true }},
            .maximized_pane = 33,
            .maximized_show_background = true,
        },
        .{ .active_pane = 55, .floating = &.{ .{ .pane = 55, .anchor = 0xffffffff }, .{ .pane = 0xffffffff, .anchor = 55 } } },
    } };
    const bytes = try encode(a, value, &panes);
    defer a.free(bytes);
    const parsed = try decode(a, bytes, &panes);
    defer parsed.deinit();
    try std.testing.expectEqualDeep(value, parsed.value);
    const again = try encode(a, parsed.value, &panes);
    defer a.free(again);
    try std.testing.expectEqualStrings(bytes, again);
}

test "session pane layout roundtrip docks and hidden panes" {
    const a = std.testing.allocator;
    const panes = [_]u32{ 1, 2, 3, 4, 5, 6 };
    const value: Layout = .{
        .name = "docks",
        .tabs = &.{singleTab(&.{ .{ .first = 1, .second = 2 }, .{ .pane = 1 }, .{ .pane = 2 } })},
        .docks = &.{
            .{ .pane = 3, .edge = .left, .scope = .workspace, .ratio = 0.3 },
            .{ .pane = 4, .edge = .right, .scope = .global, .ratio = 0.2 },
            .{ .pane = 5, .edge = .top, .scope = .workspace, .ratio = 0.4 },
            .{ .pane = 6, .edge = .bottom, .scope = .global, .ratio = 0.6 },
        },
        .hidden = &.{2},
    };
    const bytes = try encode(a, value, &panes);
    defer a.free(bytes);
    const parsed = try decode(a, bytes, &panes);
    defer parsed.deinit();
    try std.testing.expectEqualDeep(value, parsed.value);
    const again = try encode(a, parsed.value, &panes);
    defer a.free(again);
    try std.testing.expectEqualStrings(bytes, again);
}

fn singleTab(nodes: []const Node) Tab {
    // Also used for malformed shapes, with the same declared owner membership.
    return .{ .active_pane = 1, .root = 0, .nodes = nodes };
}

test "session pane layout malformed trees" {
    const bad = [_][]const Node{
        &.{.{ .pane = 1, .first = 0 }},
        &.{.{ .pane = 1, .second = 0 }},
        &.{.{}},
        &.{.{ .first = 0 }},
        &.{.{ .second = 0 }},
        &.{ .{ .first = 1, .second = 99 }, .{ .pane = 1 } },
        &.{ .{ .first = 1, .second = 1 }, .{ .pane = 1 } },
        &.{ .{ .first = 0, .second = 1 }, .{ .pane = 1 } },
        &.{ .{ .first = 1, .second = 2 }, .{ .first = 0, .second = 2 }, .{ .pane = 1 } },
        &.{ .{ .pane = 1 }, .{ .pane = 2 } },
    };
    for (bad) |nodes| try std.testing.expectError(error.InvalidSessionLayout, validate(.{ .tabs = &.{singleTab(nodes)} }, &.{1}));
    try std.testing.expectError(error.InvalidSessionLayout, validate(.{ .tabs = &.{.{ .active_pane = 1, .root = 0 }} }, &.{1}));
    try std.testing.expectError(error.InvalidSessionLayout, validate(.{ .tabs = &.{.{ .active_pane = 1, .nodes = &.{.{ .pane = 1 }} }} }, &.{1}));
    try std.testing.expectError(error.InvalidSessionLayout, validate(.{ .tabs = &.{.{ .active_pane = 1, .root = 1, .nodes = &.{.{ .pane = 1 }} }} }, &.{1}));
}

test "session pane layout depth boundary" {
    var nodes: [2 * max_depth + 1]Node = undefined;
    var panes: [max_depth + 1]u32 = undefined;
    for (&panes, 0..) |*id, i| id.* = @intCast(i + 1);
    // A comb tree: each internal node adds one leaf and extends the spine.
    for (0..max_depth) |i| {
        nodes[2 * i] = .{ .first = 2 * i + 1, .second = 2 * i + 2 };
        nodes[2 * i + 1] = .{ .pane = panes[i] };
    }
    nodes[2 * max_depth] = .{ .pane = panes[max_depth] };
    try std.testing.expectError(error.InvalidSessionLayout, validate(.{ .tabs = &.{singleTab(&nodes)} }, &panes));
    nodes[2 * (max_depth - 1)] = .{ .pane = panes[max_depth - 1] };
    try validate(.{ .tabs = &.{singleTab(nodes[0 .. 2 * max_depth - 1])} }, panes[0..max_depth]);
}

test "session pane layout owner membership and references" {
    const value: Layout = .{ .tabs = &.{singleTab(&.{.{ .pane = 1 }})} };
    for ([_][]const u32{ &.{}, &.{0}, &.{ 1, 1 }, &.{2}, &.{ 1, 2 } }) |panes|
        try std.testing.expectError(error.InvalidSessionLayout, validate(value, panes));
    try std.testing.expectError(error.InvalidSessionLayout, validate(.{ .tabs = &.{singleTab(&.{.{ .pane = 0 }})} }, &.{1}));
    try std.testing.expectError(error.InvalidSessionLayout, validate(.{ .tabs = &.{} }, &.{1}));
    try std.testing.expectError(error.InvalidSessionLayout, validate(.{ .active_tab = 1, .tabs = value.tabs }, &.{1}));
    try std.testing.expectError(error.InvalidSessionLayout, validate(.{ .tabs = &.{ value.tabs[0], value.tabs[0] } }, &.{1}));
    var tab = value.tabs[0];
    tab.active_pane = 2;
    try std.testing.expectError(error.InvalidSessionLayout, validate(.{ .tabs = &.{tab} }, &.{1}));
    tab.active_pane = 1;
    tab.maximized_pane = 2;
    try std.testing.expectError(error.InvalidSessionLayout, validate(.{ .tabs = &.{tab} }, &.{1}));
    for ([_]u32{ 2, 3, 99 }) |anchor| {
        try std.testing.expectError(error.InvalidSessionLayout, validate(.{ .tabs = &.{
            .{ .active_pane = 1, .root = 0, .nodes = &.{.{ .pane = 1 }}, .floating = &.{.{ .pane = 2, .anchor = anchor }} },
            .{ .active_pane = 3, .floating = &.{.{ .pane = 3 }} },
        } }, &.{ 1, 2, 3 }));
    }
    // Active and maximized references cannot cross tab boundaries either.
    for ([_]bool{ false, true }) |maximized| {
        try std.testing.expectError(error.InvalidSessionLayout, validate(.{ .tabs = &.{
            .{ .active_pane = if (maximized) 1 else 2, .floating = &.{.{ .pane = 1 }}, .maximized_pane = if (maximized) 2 else null },
            .{ .active_pane = 2, .floating = &.{.{ .pane = 2 }} },
        } }, &.{ 1, 2 }));
    }
}

test "session pane layout finite geometry and ratios" {
    const invalid = [_]f32{ std.math.nan(f32), std.math.inf(f32), -std.math.inf(f32), -0.01, 1.01 };
    inline for (.{ "x", "y", "width", "height", "restore_ratio" }) |field| {
        for (invalid) |number| {
            var floating: Floating = .{ .pane = 1 };
            @field(floating, field) = number;
            try std.testing.expectError(error.InvalidSessionLayout, validate(.{ .tabs = &.{.{ .active_pane = 1, .floating = &.{floating} }} }, &.{1}));
        }
    }
    inline for (.{ "width", "height" }) |field| {
        var floating: Floating = .{ .pane = 1 };
        @field(floating, field) = 0;
        try std.testing.expectError(error.InvalidSessionLayout, validate(.{ .tabs = &.{.{ .active_pane = 1, .floating = &.{floating} }} }, &.{1}));
    }
    for (invalid ++ [_]f32{ 0.049, 0.951 }) |number| {
        try std.testing.expectError(error.InvalidSessionLayout, validate(.{ .tabs = &.{singleTab(&.{.{ .pane = 1, .ratio = number }})} }, &.{1}));
        try std.testing.expectError(error.InvalidSessionLayout, validate(.{ .tabs = &.{.{ .active_pane = 1, .floating = &.{.{ .pane = 1, .restore_ratio = number }} }} }, &.{1}));
    }
    try validate(.{ .tabs = &.{.{ .active_pane = 1, .root = 0, .nodes = &.{.{ .pane = 1, .ratio = 0.05 }}, .floating = &.{.{ .pane = 2, .x = 0, .y = 1, .width = 1, .height = 1, .restore_ratio = 0.95 }} }} }, &.{ 1, 2 });
}

test "session pane layout strict JSON version and length" {
    const a = std.testing.allocator;
    const bad = [_][]const u8{
        "",
        "null",
        "{}",
        "[]",
        "{",
        "{\"tabs\":[],\"future\":1}",
        "{\"tabs\":[{\"active_pane\":1,\"floating\":[{\"pane\":1,\"future\":1}]}]}",
        "{\"tabs\":[{\"active_pane\":1,\"root\":0,\"nodes\":[{\"pane\":1,\"future\":1}]}]}",
        "{\"tabs\":[{\"active_pane\":1,\"future\":1}]}",
        "{\"tabs\":[{\"active_pane\":1,\"root\":0,\"nodes\":[{\"pane\":1,\"direction\":\"diagonal\"}]}]}",
        "{\"tabs\":[{\"active_pane\":1,\"floating\":[{\"pane\":1}]}],\"active_tab\":-1}",
        "{\"tabs\":[],\"tabs\":[]}",
    };
    for (bad) |bytes| try std.testing.expectError(error.InvalidSessionLayout, decode(a, bytes, &.{1}));
    try std.testing.expectError(error.UnsupportedSessionLayout, decode(a, "{\"version\":4,\"tabs\":[]}", &.{1}));
    var value: Layout = .{ .tabs = &.{singleTab(&.{.{ .pane = 1 }})} };
    value.version = 4;
    try std.testing.expectError(error.UnsupportedSessionLayout, encode(a, value, &.{1}));
    value.version = 1;
    const huge = try a.alloc(u8, max_bytes + 1);
    defer a.free(huge);
    @memset(huge, 'x');
    try std.testing.expectError(error.SessionLayoutTooLarge, decode(a, huge, &.{1}));
    value.name = huge;
    try std.testing.expectError(error.SessionLayoutTooLarge, encode(a, value, &.{1}));
    // Escaping can exceed the limit even when the source name is shorter.
    @memset(huge, '\n');
    value.name = huge[0 .. max_bytes / 2];
    try std.testing.expectError(error.SessionLayoutTooLarge, encode(a, value, &.{1}));
}

test "session pane layout pane tab and node count bounds" {
    var panes: [max_panes + 1]u32 = undefined;
    for (&panes, 0..) |*id, i| id.* = @intCast(i + 1);
    var floating: [max_tab_panes + 1]Floating = undefined;
    for (&floating, 0..) |*item, i| item.* = .{ .pane = panes[i] };
    try validate(.{ .tabs = &.{.{ .active_pane = 1, .floating = floating[0..max_tab_panes] }} }, panes[0..max_tab_panes]);
    try std.testing.expectError(error.InvalidSessionLayout, validate(.{ .tabs = &.{.{ .active_pane = 1, .floating = &floating }} }, panes[0..floating.len]));
    // The cap includes both tiled and floating panes.
    try std.testing.expectError(error.InvalidSessionLayout, validate(.{ .tabs = &.{.{ .active_pane = 1, .root = 0, .nodes = &.{.{ .pane = 65 }}, .floating = floating[0..max_tab_panes] }} }, panes[0 .. max_tab_panes + 1]));
    var tabs: [max_panes + 1]Tab = undefined;
    var all_floating: [max_panes + 1]Floating = undefined;
    for (&tabs, &all_floating, &panes) |*tab, *item, id| {
        item.* = .{ .pane = id };
        tab.* = .{ .active_pane = id, .floating = @as(*[1]Floating, item) };
    }
    try validate(.{ .tabs = tabs[0..max_panes] }, panes[0..max_panes]);
    try std.testing.expectError(error.InvalidSessionLayout, validate(.{ .tabs = &tabs }, panes[0..max_panes]));
    try std.testing.expectError(error.InvalidSessionLayout, validate(.{ .tabs = tabs[0..max_panes] }, &panes));
    const nodes: [max_nodes + 1]Node = @splat(.{ .pane = 1 });
    try std.testing.expectError(error.InvalidSessionLayout, validate(.{ .tabs = &.{singleTab(&nodes)} }, &.{1}));
}

test "session pane layout exact byte boundary and owned decoding" {
    const a = std.testing.allocator;
    var value: Layout = .{ .tabs = &.{singleTab(&.{.{ .pane = 1 }})} };
    value.name = "";
    const empty = try encode(a, value, &.{1});
    defer a.free(empty);
    const name = try a.alloc(u8, max_bytes - empty.len);
    defer a.free(name);
    @memset(name, 'a');
    value.name = name;
    const bytes = try encode(a, value, &.{1});
    defer a.free(bytes);
    try std.testing.expectEqual(max_bytes, bytes.len);
    const parsed = try decode(a, bytes, &.{1});
    defer parsed.deinit();
    @memset(bytes, ' ');
    try std.testing.expectEqualStrings(name, parsed.value.name.?);
    try validate(parsed.value, &.{1});
}

test "session pane layout reconcile prunes closed panes and appends new ones" {
    const a = std.testing.allocator;
    // Saved with 1|(2/3) split, floating 4 anchored to 2, maximized 2, then
    // pane 2 closed and pane 5 spawned before the next save landed.
    const saved: Layout = .{ .name = "work", .active_tab = 1, .tabs = &.{
        .{ .active_pane = 6, .root = 0, .nodes = &.{.{ .pane = 6 }} },
        .{
            .active_pane = 2,
            .root = 0,
            .nodes = &.{
                .{ .first = 1, .second = 2, .direction = .horizontal, .ratio = 0.3 },
                .{ .pane = 1 },
                .{ .first = 3, .second = 4, .ratio = 0.6 },
                .{ .pane = 2 },
                .{ .pane = 3 },
            },
            .floating = &.{.{ .pane = 4, .anchor = 2 }},
            .maximized_pane = 2,
        },
    } };
    const bytes = try encode(a, saved, &.{ 1, 2, 3, 4, 6 });
    defer a.free(bytes);
    const result = try decodeReconciled(a, bytes, &.{ 1, 3, 4, 5 });
    defer result.deinit();
    try std.testing.expect(result.changed);
    const value = result.parsed.value;
    try std.testing.expectEqualStrings("work", value.name.?);
    try std.testing.expectEqual(@as(usize, 2), value.tabs.len);
    // Tab of the closed pane 6 is gone; the formerly active tab stays active.
    try std.testing.expectEqual(@as(usize, 0), value.active_tab);
    const tab = value.tabs[0];
    const root = tab.nodes[tab.root.?];
    try std.testing.expectEqual(@as(f32, 0.3), root.ratio);
    try std.testing.expectEqual(@as(?u32, 1), tab.nodes[root.first.?].pane);
    try std.testing.expectEqual(@as(?u32, 3), tab.nodes[root.second.?].pane);
    try std.testing.expectEqual(@as(usize, 3), tab.nodes.len);
    try std.testing.expectEqual(@as(?u32, null), tab.floating[0].anchor);
    try std.testing.expectEqual(@as(u32, 1), tab.active_pane);
    try std.testing.expectEqual(@as(?u32, null), tab.maximized_pane);
    try std.testing.expectEqual(@as(u32, 5), value.tabs[1].active_pane);
    try std.testing.expectEqual(@as(?u32, 5), value.tabs[1].nodes[0].pane);
    // The reconciled value is a valid, savable layout.
    const again = try encode(a, value, &.{ 1, 3, 4, 5 });
    defer a.free(again);
}

test "session pane layout reconcile keeps exact layouts and rejects malformed ones" {
    const a = std.testing.allocator;
    const value: Layout = .{ .tabs = &.{singleTab(&.{ .{ .first = 1, .second = 2 }, .{ .pane = 1 }, .{ .pane = 2 } })} };
    const bytes = try encode(a, value, &.{ 1, 2 });
    defer a.free(bytes);
    const same = try decodeReconciled(a, bytes, &.{ 2, 1 });
    defer same.deinit();
    try std.testing.expect(!same.changed);
    try std.testing.expectEqualDeep(value.tabs[0].nodes, same.parsed.value.tabs[0].nodes);
    const bad = [_][]const u8{
        "",
        "{\"tabs\":[{\"active_pane\":1,\"root\":0,\"nodes\":[{\"first\":0,\"second\":0}]}]}",
        "{\"tabs\":[{\"active_pane\":1,\"root\":0,\"nodes\":[{\"pane\":1},{\"pane\":2}]}]}",
        "{\"tabs\":[{\"active_pane\":1,\"root\":0,\"nodes\":[{\"pane\":1,\"ratio\":2}]}]}",
        "{\"tabs\":[{\"active_pane\":1,\"floating\":[{\"pane\":1,\"width\":0}]}]}",
        "{\"active_tab\":3,\"tabs\":[{\"active_pane\":1}]}",
    };
    for (bad) |item| try std.testing.expectError(error.InvalidSessionLayout, decodeReconciled(a, item, &.{1}));
    try std.testing.expectError(error.UnsupportedSessionLayout, decodeReconciled(a, "{\"version\":4,\"tabs\":[]}", &.{1}));
    // Duplicate references keep the first and still cover every pane.
    const dup = try decodeReconciled(a, "{\"tabs\":[{\"active_pane\":1,\"root\":0,\"nodes\":[{\"pane\":1}]},{\"active_pane\":1,\"floating\":[{\"pane\":1}]}]}", &.{1});
    defer dup.deinit();
    try std.testing.expect(dup.changed);
    try std.testing.expectEqual(@as(usize, 1), dup.parsed.value.tabs.len);
}

test "session pane layout reconcile prunes stale and duplicate docks and hidden panes" {
    const a = std.testing.allocator;
    const blob =
        \\{"tabs":[{"active_pane":1,"root":0,"nodes":[{"pane":1}]},{"active_pane":4,"root":0,"nodes":[{"pane":4}]}],
        \\"docks":[{"pane":2,"edge":"left","scope":"workspace","ratio":0.3},
        \\{"pane":3,"edge":"left","scope":"workspace","ratio":0.4},
        \\{"pane":4,"edge":"top","scope":"global","ratio":0.5},
        \\{"pane":5,"edge":"top","scope":"global","ratio":0.6},
        \\{"pane":99,"edge":"right","scope":"global","ratio":0.5}],
        \\"hidden":[2,3,1,99,2]}
    ;
    const result = try decodeReconciled(a, blob, &.{ 1, 2, 3, 4, 5 });
    defer result.deinit();
    try std.testing.expect(result.changed);
    const value = result.parsed.value;
    // The second workspace-left dock lost to the first, the tab member stays
    // in its tab, and the closed pane's dock is gone.
    try std.testing.expectEqual(@as(usize, 2), value.docks.len);
    try std.testing.expectEqual(@as(u32, 2), value.docks[0].pane);
    try std.testing.expectEqual(DockEdge.left, value.docks[0].edge);
    try std.testing.expectEqual(DockScope.workspace, value.docks[0].scope);
    try std.testing.expectEqual(@as(u32, 5), value.docks[1].pane);
    try std.testing.expectEqual(DockEdge.top, value.docks[1].edge);
    try std.testing.expectEqual(DockScope.global, value.docks[1].scope);
    // Pane 3 lost its dock slot and becomes a trailing tab.
    try std.testing.expectEqual(@as(usize, 3), value.tabs.len);
    try std.testing.expectEqual(@as(u32, 3), value.tabs[2].active_pane);
    // Hidden 3 is now active, 1 is active and 99 is closed.
    try std.testing.expectEqualSlices(u32, &.{2}, value.hidden);
    const again = try encode(a, value, &.{ 1, 2, 3, 4, 5 });
    defer a.free(again);
}

test "session pane layout rejects invalid docks and hidden panes" {
    const a = std.testing.allocator;
    const duplicate_edge =
        \\{"tabs":[{"active_pane":1,"root":0,"nodes":[{"pane":1}]}],"docks":[{"pane":2,"edge":"left"},{"pane":3,"edge":"left"}]}
    ;
    const duplicate_owner =
        \\{"tabs":[{"active_pane":1,"root":0,"nodes":[{"pane":1}]}],"docks":[{"pane":1,"edge":"left"}]}
    ;
    const bad_ratio =
        \\{"tabs":[{"active_pane":1,"root":0,"nodes":[{"pane":1}]}],"docks":[{"pane":2,"edge":"left","ratio":1.5}]}
    ;
    const hidden_active =
        \\{"tabs":[{"active_pane":1,"root":0,"nodes":[{"pane":1}]}],"hidden":[1]}
    ;
    const hidden_closed =
        \\{"tabs":[{"active_pane":1,"root":0,"nodes":[{"pane":1}]}],"hidden":[99]}
    ;
    const hidden_duplicate =
        \\{"tabs":[{"active_pane":1,"root":0,"nodes":[{"pane":1}]}],"hidden":[2,2]}
    ;
    const cases = [_]struct { blob: []const u8, panes: []const u32 }{
        .{ .blob = duplicate_edge, .panes = &.{ 1, 2, 3 } },
        .{ .blob = duplicate_owner, .panes = &.{ 1, 2 } },
        .{ .blob = bad_ratio, .panes = &.{ 1, 2 } },
        .{ .blob = hidden_active, .panes = &.{ 1, 2 } },
        .{ .blob = hidden_closed, .panes = &.{ 1, 2 } },
        .{ .blob = hidden_duplicate, .panes = &.{ 1, 2 } },
    };
    for (cases) |case| try std.testing.expectError(error.InvalidSessionLayout, decode(a, case.blob, case.panes));
}

test "session pane layout name peek tolerates unusable blobs" {
    const a = std.testing.allocator;
    const named = (try peekName(a, "{\"name\":\"work\",\"tabs\":[{\"active_pane\":9}]}")).?;
    defer a.free(named);
    try std.testing.expectEqualStrings("work", named);
    for ([_][]const u8{ "", "{", "{\"tabs\":[]}", "{\"version\":4,\"name\":\"new\"}", "[1]" }) |bytes|
        try std.testing.expect(try peekName(a, bytes) == null);
}

fn reconcileAllocations(a: std.mem.Allocator) !void {
    const result = try decodeReconciled(a, "{\"tabs\":[{\"active_pane\":9,\"root\":0,\"nodes\":[{\"first\":1,\"second\":2},{\"pane\":9},{\"pane\":1}]}]}", &.{ 1, 2 });
    result.deinit();
}

test "session pane layout reconcile allocation rollback" {
    try std.testing.checkAllAllocationFailures(std.testing.allocator, reconcileAllocations, .{});
}

fn allocationRoundtrip(a: std.mem.Allocator) !void {
    const value: Layout = .{ .name = "allocation test", .tabs = &.{singleTab(&.{.{ .pane = 1 }})} };
    const bytes = try encode(a, value, &.{1});
    defer a.free(bytes);
    const parsed = try decode(a, bytes, &.{1});
    defer parsed.deinit();
    try std.testing.expectEqualDeep(value, parsed.value);
    // Failed semantic validation must also release the parser arena.
    const invalid = decode(a, bytes, &.{2}) catch |err| switch (err) {
        error.InvalidSessionLayout => return,
        else => return err,
    };
    invalid.deinit();
    return error.TestUnexpectedResult;
}

test "session pane layout allocation rollback" {
    try std.testing.checkAllAllocationFailures(std.testing.allocator, allocationRoundtrip, .{});
}
