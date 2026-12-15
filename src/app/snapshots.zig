const std = @import("std");
const builtin = @import("builtin");
const io = @import("../io.zig");
const command_mod = @import("../command.zig");
const app_mod = @import("../app.zig");
const App = app_mod.App;
const UiClickResult = app_mod.UiClickResult;
const dupeJsonSafeString = app_mod.dupeJsonSafeString;
const deinitJsonValue = app_mod.deinitJsonValue;
const cloneJsonValue = app_mod.cloneJsonValue;
const cmd_ipc = @import("command_dispatcher.zig");
const text_helpers = @import("text_helpers.zig");
const GhosttyRuntime = @import("../term/ghostty.zig").Runtime;
const ghostty = @import("../term/ghostty.zig");
const mux_mod = @import("../mux.zig");
const Workspace = mux_mod.Workspace;
const Tab = mux_mod.Tab;
const LayoutLeaf = mux_mod.LayoutLeaf;
const MAX_LAYOUT_LEAVES = mux_mod.MAX_LAYOUT_LEAVES;
const Pane = @import("../pane.zig").Pane;
const TerminalPane = @import("../term/terminal_pane.zig").TerminalPane;
const ui_semantics = @import("../ui/semantics.zig");
const dead_pane = @import("../session/dead_pane.zig");
const htp = @import("htp.zig");

pub fn viewportIteratorRowIndex(visual_row: usize, visible_rows: usize) ?usize {
    if (visual_row >= visible_rows) return null;
    if (builtin.os.tag == .linux and visible_rows > 0) {
        return (visible_rows - 1) - visual_row;
    }
    return visual_row;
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
    return try domainValue(self, pane.domainName());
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
    try object.put(self.allocator, try self.allocator.dupe(u8, "frame"), try paneFrameValue(self, pane));
    try object.put(self.allocator, try self.allocator.dupe(u8, "size"), try paneSizeValue(self, pane));
    return .{ .object = object };
}

pub fn snapshotPaneValue(self: *App, pane_id: usize) !?std.json.Value {
    if (pane_id == 0) return currentPaneValue(self);
    return try snapshotPane(self, pane_id);
}

pub fn currentPaneValue(self: *App) !?std.json.Value {
    const pane = self.activePane() orelse return null;
    return try snapshotPane(self, pane.id);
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
        try appendJsonValue(self.allocator, &lines, try screenLineValue(self, visual_row, row_buffer[0..row_len]));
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
        try putJsonField(self.allocator, &cursor, "position", try cursorPositionValue(self, position.y, position.x));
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
    try putJsonField(self.allocator, &screen, "cursor", try screenCursorValue(self, runtime, term));
    try putJsonField(self.allocator, &screen, "lines", try screenLinesValue(self, runtime, term, rows, cols));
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
    try putJsonField(self.allocator, &value, "bounds", try uiBoundsValue(self, node.bounds));
    try putJsonField(self.allocator, &value, "actions", try uiActionsValue(self, node.clickable));
    return .{ .object = value };
}

fn uiNodeArrayValue(self: *App, snapshot: *const ui_semantics.Snapshot) !std.json.Value {
    var nodes = std.json.Array.init(self.allocator);
    errdefer deinitJsonValue(self.allocator, .{ .array = nodes });
    for (snapshot.nodes[0..snapshot.len]) |*node| {
        try appendJsonValue(self.allocator, &nodes, try uiNodeValue(self, node));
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
    try putJsonField(self.allocator, &result, "nodes", try uiNodeArrayValue(self, snapshot));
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
        const pane_value = try snapshotPane(self, pane.id);
        if (pane_value) |value| try panes.append(value);
    }

    var object = try std.json.ObjectMap.init(self.allocator, &.{}, &.{});
    errdefer deinitJsonValue(self.allocator, .{ .object = object });
    const active_pane = tab.activePane();
    const pane_value = if (active_pane) |pane| try snapshotPane(self, pane.id) else null;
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
    const id = tab_id orelse return currentTabValue(self);
    const workspace = self.activeWorkspace() orelse return null;
    for (workspace.tabs.items, 0..) |tab, index| {
        if (tab.id == id) return try snapshotTab(self, tab, index);
    }
    return null;
}

pub fn currentTabValue(self: *App) !?std.json.Value {
    const workspace = self.activeWorkspace() orelse return null;
    const tab = self.activeTab() orelse return null;
    for (workspace.tabs.items, 0..) |candidate, index| {
        if (candidate == tab) return try snapshotTab(self, candidate, index);
    }
    return null;
}

pub fn tabsValue(self: *App) !std.json.Value {
    var array = std.json.Array.init(self.allocator);
    errdefer deinitJsonValue(self.allocator, .{ .array = array });
    const workspace = self.activeWorkspace() orelse return .{ .array = array };
    for (workspace.tabs.items, 0..) |tab, index| try array.append(try snapshotTab(self, tab, index));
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
        while (panes.next()) |pane| try appendTaggedPane(self, &array, pane, query.tag);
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
        while (panes.next()) |pane| try appendTaggedPane(self, &array, pane, query.tag);
        var docks = workspace.docks.iterator();
        while (docks.next()) |pane| try appendTaggedPane(self, &array, pane, query.tag);
    } else {
        var panes = workspace.paneIterator();
        while (panes.next()) |pane| try appendTaggedPane(self, &array, pane, query.tag);
    }
    var global = mux.global_docks.iterator();
    while (global.next()) |pane| try appendTaggedPane(self, &array, pane, query.tag);
    return .{ .array = array };
}

fn appendTaggedPane(self: *App, array: *std.json.Array, pane: *Pane, wanted_tag: ?[]const u8) !void {
    if (wanted_tag) |tag| {
        const entry = cmd_ipc.findPaneTagEntry(self, pane.id) orelse return;
        if (!entry.tags.contains(tag)) return;
    }
    if (try snapshotPane(self, pane.id)) |value| try array.append(value);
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
    const id = workspace_id orelse return currentWorkspaceValue(self);
    if (self.mux) |*mux| {
        for (mux.workspaces.items, 0..) |workspace, index| {
            if (workspace.id == id) return try snapshotWorkspace(self, workspace, index);
        }
    }
    return null;
}

pub fn currentWorkspaceValue(self: *App) !?std.json.Value {
    if (self.mux) |*mux| {
        const workspace = mux.activeWorkspace() orelse return null;
        return try snapshotWorkspace(self, workspace, mux.activeWorkspaceIndex());
    }
    return null;
}

pub fn workspacesValue(self: *App) !std.json.Value {
    var array = std.json.Array.init(self.allocator);
    errdefer deinitJsonValue(self.allocator, .{ .array = array });
    if (self.mux) |*mux| {
        for (mux.workspaces.items, 0..) |workspace, index| {
            try array.append(try snapshotWorkspace(self, workspace, index));
        }
    }
    return .{ .array = array };
}

pub fn muxTreeValue(self: *App) !std.json.Value {
    var array = std.json.Array.init(self.allocator);
    errdefer deinitJsonValue(self.allocator, .{ .array = array });
    if (self.mux) |*mux| {
        for (mux.workspaces.items, 0..) |workspace, workspace_index| {
            const workspace_value = try snapshotWorkspace(self, workspace, workspace_index);
            errdefer deinitJsonValue(self.allocator, workspace_value);
            var workspace_object = workspace_value.object;
            var tabs = std.json.Array.init(self.allocator);
            var tabs_owned_by_workspace = false;
            defer if (!tabs_owned_by_workspace) deinitJsonValue(self.allocator, .{ .array = tabs });
            for (workspace.tabs.items, 0..) |tab, tab_index| {
                try tabs.append(try snapshotTab(self, tab, tab_index));
            }
            try workspace_object.put(self.allocator, try self.allocator.dupe(u8, "tabs"), .{ .array = tabs });
            tabs_owned_by_workspace = true;
            try array.append(.{ .object = workspace_object });
        }
    }
    return .{ .array = array };
}
