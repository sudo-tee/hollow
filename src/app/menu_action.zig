const types = @import("../mux/types.zig");

pub const MenuAction = enum {
    target,
    copy,
    paste,
    split_right,
    split_down,
    float,
    minimize,
    hide,
    zoom,
    dock,
    dock_left,
    dock_right,
    dock_top,
    dock_bottom,
    move_left,
    move_right,
    move_top,
    move_bottom,
    close,

    pub fn dockEdge(self: MenuAction) ?types.PaneEdge {
        return switch (self) {
            .dock_left => .left,
            .dock_right => .right,
            .dock_top => .top,
            .dock_bottom => .bottom,
            else => null,
        };
    }

    pub fn moveDirection(self: MenuAction) ?types.FocusDirection {
        return switch (self) {
            .move_left => .left,
            .move_right => .right,
            .move_top => .up,
            .move_bottom => .down,
            else => null,
        };
    }
};
