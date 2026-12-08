const App = @import("../app.zig").App;

// Ordered like the workspace badges. Values match enum badge_state in C.
const Badge = enum(c_int) { none, done, working, blocked, failure };

extern fn hollow_taskbar_button_created_message() callconv(.c) u32;
extern fn hollow_set_taskbar_badge(window: *anyopaque, badge: Badge) callconv(.c) void;

var button_created_message: u32 = 0;
var button_ready = false;
var last_badge: Badge = .none;

pub fn init() void {
    button_created_message = hollow_taskbar_button_created_message();
    button_ready = false;
    last_badge = .none;
}

pub fn handleMessage(message: u32) void {
    if (button_created_message == 0 or message != button_created_message) return;
    button_ready = true;
    // Explorer drops overlays when it recreates taskbar buttons.
    last_badge = .none;
}

pub fn update(window: *anyopaque, app: *App) void {
    if (!button_ready) return;
    const badge = selectBadge(app);
    if (badge == last_badge) return;
    last_badge = badge;
    hollow_set_taskbar_badge(window, badge);
}

fn selectBadge(app: *App) Badge {
    const mux = if (app.mux) |*mux| mux else return .none;
    var panes = mux.paneIterator();
    var selected: Badge = .none;
    while (panes.next()) |pane| {
        for (pane.program_status.records.items) |record| {
            const badge: Badge = switch (record.state) {
                .idle => .none,
                .done => .done,
                .working => .working,
                .blocked => .blocked,
                .failure => return .failure,
            };
            if (@backingInt(badge) > @backingInt(selected)) selected = badge;
        }
    }
    return selected;
}
