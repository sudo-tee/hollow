const std = @import("std");
const MenuAction = @import("../app/menu_action.zig").MenuAction;

pub const Text = struct {
    bytes: [64]u8 = undefined,
    len: u8 = 0,

    pub fn init(text: []const u8) ?Text {
        var result: Text = .{};
        if (text.len > result.bytes.len or !std.unicode.utf8ValidateSlice(text) or
            std.mem.indexOfAny(u8, text, "\x00\r\n") != null) return null;
        @memcpy(result.bytes[0..text.len], text);
        result.len = @intCast(text.len);
        return result;
    }

    pub fn slice(self: *const Text) []const u8 {
        return self.bytes[0..self.len];
    }
};

pub const Action = union(enum) {
    builtin: MenuAction,
    callback: u8,
};

pub const Button = struct {
    action: Action,
    icon: Text = .{},
    label: Text = .{},
    alternate: Text = .{},
    alternate_icon: Text = .{},
    shortcut_action: Text = .{},
};

fn standard(action: MenuAction, icon: []const u8, label: []const u8, shortcut: []const u8, alternate: []const u8) Button {
    return .{
        .action = .{ .builtin = action },
        .icon = Text.init(icon).?,
        .label = Text.init(label).?,
        .alternate = Text.init(alternate).?,
        .shortcut_action = Text.init(shortcut).?,
    };
}

const defaults = [_]Button{
    standard(.split_right, "\u{eb56}", "Split Right", "split_vertical", ""),
    standard(.split_down, "\u{eb57}", "Split Down", "split_horizontal", ""),
    standard(.float, "\u{eb23}", "Float", "float_pane", "Unfloat"),
    zoom: {
        var button = standard(.zoom, "\u{f0616}", "Zoom", "maximize_pane", "Restore Layout");
        button.alternate_icon = Text.init("\u{f0615}").?;
        break :zoom button;
    },
    standard(.close, "\u{eab8}", "Close Pane", "close_pane", ""),
};

pub fn builtin(name: []const u8) ?Button {
    const action = std.meta.stringToEnum(MenuAction, name) orelse return null;
    for (defaults) |button| {
        if (button.action.builtin == action) return button;
    }
    return switch (action) {
        .copy => standard(.copy, "\u{f0c5}", "Copy", "copy_selection", ""),
        .paste => standard(.paste, "\u{f0ea}", "Paste", "paste_clipboard", ""),
        .hide => standard(.hide, "\u{f0209}", "Hide Pane", "", ""),
        else => null,
    };
}

pub const Settings = struct {
    pub const max_buttons = 16;

    revision: u64 = 0,
    use_defaults: bool = true,
    buttons: [max_buttons]Button = undefined,
    len: usize = 0,

    pub fn items(self: *const Settings) []const Button {
        return if (self.use_defaults) &defaults else self.buttons[0..self.len];
    }
};
