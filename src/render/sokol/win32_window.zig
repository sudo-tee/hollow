const rt = @import("../sokol_runtime.zig");
const pointer_mod = @import("pointer.zig");
const ui_surfaces = @import("ui_surfaces.zig");

const App = rt.App;
const appFromUserData = rt.appFromUserData;
const builtin = rt.builtin;
const c = rt.c;
const ghostty = rt.ghostty;
const io = rt.io;
const std = rt.std;
const clearMenuGestures = pointer_mod.clearMenuGestures;
const BarHit = ui_surfaces.BarHit;
const beginButtonPress = ui_surfaces.beginButtonPress;
const topBarHitTest = ui_surfaces.topBarHitTest;
const updateBarHover = ui_surfaces.updateBarHover;

pub const win32 = if (builtin.os.tag == .windows) struct {
    pub const HWND = *anyopaque;
    pub const LONG_PTR = isize;
    pub const LRESULT = isize;
    pub const WNDPROC = *const fn (hWnd: HWND, Msg: u32, wParam: usize, lParam: isize) callconv(.winapi) LRESULT;
    pub const RECT = extern struct {
        left: i32,
        top: i32,
        right: i32,
        bottom: i32,
    };
    pub const POINT = extern struct {
        x: i32,
        y: i32,
    };
    pub const MONITORINFO = extern struct {
        cbSize: u32,
        rcMonitor: RECT,
        rcWork: RECT,
        dwFlags: u32,
    };
    pub const MINMAXINFO = extern struct {
        ptReserved: POINT,
        ptMaxSize: POINT,
        ptMaxPosition: POINT,
        ptMinTrackSize: POINT,
        ptMaxTrackSize: POINT,
    };
    pub const MARGINS = extern struct {
        cxLeftWidth: i32,
        cxRightWidth: i32,
        cyTopHeight: i32,
        cyBottomHeight: i32,
    };
    pub const NCCALCSIZE_PARAMS = extern struct {
        rgrc: [3]RECT,
        lppos: ?*anyopaque,
    };

    pub const GWL_STYLE: c_int = -16;
    pub const GWLP_WNDPROC: c_int = -4;
    pub const WS_CAPTION: u32 = 0x00C00000;
    pub const WS_SYSMENU: u32 = 0x00080000;
    pub const WS_THICKFRAME: u32 = 0x00040000;
    pub const WS_MINIMIZEBOX: u32 = 0x00020000;
    pub const WS_MAXIMIZEBOX: u32 = 0x00010000;
    pub const WM_SIZE: u32 = 0x0005;
    pub const WM_NCCALCSIZE: u32 = 0x0083;
    pub const WM_NCHITTEST: u32 = 0x0084;
    pub const WM_NCACTIVATE: u32 = 0x0086;
    pub const WM_NCMOUSEMOVE: u32 = 0x00A0;
    pub const WM_NCLBUTTONDOWN: u32 = 0x00A1;
    pub const WM_NCLBUTTONUP: u32 = 0x00A2;
    pub const WM_NCLBUTTONDBLCLK: u32 = 0x00A3;
    pub const WM_MOUSEMOVE: u32 = 0x0200;
    pub const WM_LBUTTONUP: u32 = 0x0202;
    pub const WM_NCMOUSELEAVE: u32 = 0x02A2;
    pub const WM_DWMCOMPOSITIONCHANGED: u32 = 0x031E;
    pub const SIZE_RESTORED: usize = 0;
    pub const SIZE_MAXIMIZED: usize = 2;
    pub const TME_LEAVE: u32 = 0x00000002;
    pub const TME_NONCLIENT: u32 = 0x00000010;
    pub const DWMWA_BORDER_COLOR: u32 = 34;
    pub const DWMWA_CAPTION_COLOR: u32 = 35;
    pub const DWMWA_TEXT_COLOR: u32 = 36;
    pub const DWMWA_SYSTEMBACKDROP_TYPE: u32 = 38;
    pub const DWMWA_USE_IMMERSIVE_DARK_MODE: u32 = 20;
    pub const DWMWA_COLOR_DEFAULT: u32 = 0xFFFFFFFF;
    pub const DWMWA_COLOR_NONE: u32 = 0xFFFFFFFE;
    pub const MONITOR_DEFAULTTONEAREST: u32 = 0x00000002;
    pub const SWP_NOSIZE: u32 = 0x0001;
    pub const SWP_NOMOVE: u32 = 0x0002;
    pub const SWP_NOZORDER: u32 = 0x0004;
    pub const SWP_NOACTIVATE: u32 = 0x0010;
    pub const SWP_FRAMECHANGED: u32 = 0x0020;
    pub const HTCLIENT: usize = 1;
    pub const HTCAPTION: usize = 2;
    pub const HTMAXBUTTON: usize = 9;
    pub const HTLEFT: usize = 10;
    pub const HTRIGHT: usize = 11;
    pub const HTTOP: usize = 12;
    pub const HTTOPLEFT: usize = 13;
    pub const HTTOPRIGHT: usize = 14;
    pub const HTBOTTOM: usize = 15;
    pub const HTBOTTOMLEFT: usize = 16;
    pub const HTBOTTOMRIGHT: usize = 17;
    pub const SM_CXSIZEFRAME: c_int = 32;
    pub const SM_CYSIZEFRAME: c_int = 33;
    pub const SM_CXPADDEDBORDER: c_int = 92;
    pub const VK_RMENU: c_int = 0xA5;
    pub const TRACKMOUSEEVENT = extern struct {
        cbSize: u32,
        dwFlags: u32,
        hwndTrack: HWND,
        dwHoverTime: u32,
    };

    pub extern "user32" fn GetKeyState(nVirtKey: c_int) callconv(.c) i16;
    pub extern "user32" fn TrackMouseEvent(lpEventTrack: *TRACKMOUSEEVENT) callconv(.c) i32;
    pub extern "user32" fn GetWindowLongPtrW(hWnd: HWND, nIndex: c_int) callconv(.c) LONG_PTR;
    pub extern "user32" fn SetWindowLongPtrW(hWnd: HWND, nIndex: c_int, dwNewLong: LONG_PTR) callconv(.c) LONG_PTR;
    pub extern "user32" fn SetWindowPos(
        hWnd: HWND,
        hWndInsertAfter: ?HWND,
        X: c_int,
        Y: c_int,
        cx: c_int,
        cy: c_int,
        uFlags: u32,
    ) callconv(.c) i32;
    pub extern "user32" fn GetWindowRect(hWnd: HWND, lpRect: *RECT) callconv(.c) i32;
    pub extern "user32" fn GetClientRect(hWnd: HWND, lpRect: *RECT) callconv(.c) i32;
    pub extern "user32" fn ScreenToClient(hWnd: HWND, lpPoint: *POINT) callconv(.c) i32;
    pub extern "user32" fn GetSystemMetrics(nIndex: c_int) callconv(.c) c_int;
    pub extern "user32" fn IsIconic(hWnd: HWND) callconv(.c) i32;
    pub extern "user32" fn IsZoomed(hWnd: HWND) callconv(.c) i32;
    pub extern "user32" fn MonitorFromWindow(hWnd: HWND, dwFlags: u32) callconv(.c) ?*anyopaque;
    pub extern "user32" fn MonitorFromRect(lprc: *const RECT, dwFlags: u32) callconv(.c) ?*anyopaque;
    pub extern "user32" fn GetMonitorInfoW(hMonitor: ?*anyopaque, lpmi: *MONITORINFO) callconv(.c) i32;
    pub extern "user32" fn SetCapture(hWnd: HWND) callconv(.c) ?HWND;
    pub extern "user32" fn ReleaseCapture() callconv(.c) i32;
    pub extern "user32" fn SendMessageW(hWnd: HWND, Msg: u32, wParam: usize, lParam: isize) callconv(.c) isize;
    pub extern "user32" fn CallWindowProcW(lpPrevWndFunc: ?WNDPROC, hWnd: HWND, Msg: u32, wParam: usize, lParam: isize) callconv(.c) LRESULT;
    pub extern "user32" fn DefWindowProcW(hWnd: HWND, Msg: u32, wParam: usize, lParam: isize) callconv(.c) LRESULT;
    pub extern "user32" fn ShowWindow(hWnd: HWND, nCmdShow: c_int) callconv(.c) i32;
    pub const SW_HIDE: c_int = 0;
    pub extern "dwmapi" fn DwmExtendFrameIntoClientArea(hWnd: HWND, pMarInset: *const MARGINS) callconv(.c) i32;
    pub extern "dwmapi" fn DwmSetWindowAttribute(hwnd: HWND, dwAttribute: u32, pvAttribute: *const anyopaque, cbAttribute: u32) callconv(.c) i32;
    // winmm — multimedia timer resolution
    pub extern "winmm" fn timeBeginPeriod(uPeriod: c_uint) callconv(.c) c_uint;
    pub extern "winmm" fn timeEndPeriod(uPeriod: c_uint) callconv(.c) c_uint;

    pub fn rightAltDown() bool {
        return GetKeyState(VK_RMENU) < 0;
    }
} else struct {};
pub const WinLongPtr = if (builtin.os.tag == .windows) win32.LONG_PTR else isize;
pub const WinHwnd = if (builtin.os.tag == .windows) win32.HWND else *anyopaque;

pub fn applyWindowChrome(app: *App) bool {
    if (builtin.os.tag == .linux) {
        c.hollow_linux_set_window_decorated(app.config.window_titlebar_show);
        return true;
    }
    if (builtin.os.tag != .windows) return false;

    const hwnd_raw = c.sapp_win32_get_hwnd() orelse return false;
    return applyWin32WindowChrome(@ptrCast(@constCast(hwnd_raw)), app);
}

pub fn beforeShowCb(hwnd_raw: ?*const anyopaque, user_data: ?*anyopaque) callconv(.c) void {
    if (builtin.os.tag != .windows) return;
    const app = appFromUserData(user_data) orelse return;
    const hwnd: win32.HWND = @ptrCast(@constCast(hwnd_raw orelse return));
    rt.g_window_chrome_applied = applyWin32WindowChrome(hwnd, app);
}

fn applyWin32WindowChrome(hwnd: win32.HWND, app: *App) bool {
    applyWindowBackdrop(hwnd, app);
    if (rt.g_subclassed_hwnd == null) {
        taskbar_badge.init();
        const new_proc: win32.WNDPROC = &windowProc;
        const new_proc_raw: WinLongPtr = @bitCast(@intFromPtr(new_proc));
        const prev_proc_raw = win32.SetWindowLongPtrW(hwnd, win32.GWLP_WNDPROC, new_proc_raw);
        if (prev_proc_raw == 0) return false;
        rt.g_prev_wnd_proc = prev_proc_raw;
        rt.g_subclassed_hwnd = hwnd;
    }
    if (app.config.window_titlebar_show) return true;
    rt.g_custom_chrome = true;
    // Keep WS_CAPTION + WS_MAXIMIZEBOX so Windows 11 Snap Layouts (HTMAXBUTTON),
    // native Aero Snap, and the system menu stay active while WM_NCCALCSIZE removes
    // the non-client title bar.
    var style = win32.GetWindowLongPtrW(hwnd, win32.GWL_STYLE);
    style |= @as(WinLongPtr, @intCast(win32.WS_CAPTION | win32.WS_SYSMENU | win32.WS_THICKFRAME | win32.WS_MINIMIZEBOX | win32.WS_MAXIMIZEBOX));
    _ = win32.SetWindowLongPtrW(hwnd, win32.GWL_STYLE, style);
    _ = win32.SetWindowPos(
        hwnd,
        null,
        0,
        0,
        0,
        0,
        win32.SWP_NOSIZE | win32.SWP_NOMOVE | win32.SWP_NOZORDER | win32.SWP_NOACTIVATE | win32.SWP_FRAMECHANGED,
    );
    extendDwmFrame(hwnd);
    return true;
}

fn applyNativeWindowColors(hwnd: win32.HWND, app: *App) void {
    if (builtin.os.tag != .windows) return;

    const dark_mode: i32 = 1;
    _ = win32.DwmSetWindowAttribute(
        hwnd,
        win32.DWMWA_USE_IMMERSIVE_DARK_MODE,
        @ptrCast(&dark_mode),
        @sizeOf(i32),
    );

    const caption_color = nativeCaptionColor(app.config.top_bar_bg, rt.g_backdrop_active);
    _ = win32.DwmSetWindowAttribute(
        hwnd,
        win32.DWMWA_CAPTION_COLOR,
        @ptrCast(&caption_color),
        @sizeOf(u32),
    );

    const text_color: u32 = 0x00FFFFFF;
    _ = win32.DwmSetWindowAttribute(
        hwnd,
        win32.DWMWA_TEXT_COLOR,
        @ptrCast(&text_color),
        @sizeOf(u32),
    );
}

pub fn nativeCaptionColor(color: ghostty.ColorRgb, backdrop_active: bool) u32 {
    // A forced caption colour overrides the material even under custom chrome
    // when DWM extends the frame across the client area.
    if (backdrop_active) return 0xFFFFFFFF; // DWMWA_COLOR_DEFAULT
    return @as(u32, color.r) | (@as(u32, color.g) << 8) | (@as(u32, color.b) << 16);
}

pub fn applyWindowBackdrop(hwnd: win32.HWND, app: *App) void {
    if (builtin.os.tag != .windows) return;

    const requested = app.config.background.backdrop;
    if (rt.g_requested_backdrop == requested) {
        applyNativeWindowColors(hwnd, app);
        return;
    }
    rt.g_requested_backdrop = requested;
    const was_active = rt.g_backdrop_active;
    const backdrop: u32 = @backingInt(requested);
    // Older Windows versions reject this attribute. Keep the existing
    // transparency path and do not retry a rejected request every frame.
    const result = win32.DwmSetWindowAttribute(hwnd, win32.DWMWA_SYSTEMBACKDROP_TYPE, &backdrop, @sizeOf(u32));
    rt.g_backdrop_active = result >= 0 and requested != .none;
    if (result < 0 and requested != .none) {
        std.log.warn("Windows backdrop {s} unavailable (HRESULT 0x{x}); keeping existing transparency", .{ @tagName(requested), @as(u32, @bitCast(result)) });
    }
    // Update this on live material changes as well as during window creation.
    applyNativeWindowColors(hwnd, app);
    if (rt.g_backdrop_active or was_active) extendDwmFrame(hwnd);
}

fn extendDwmFrame(hwnd: win32.HWND) void {
    if (builtin.os.tag != .windows) return;

    // Extend the material across the client area, not only the resize border.
    const margin: i32 = if (rt.g_backdrop_active) -1 else 1;
    const margins = win32.MARGINS{
        .cxLeftWidth = margin,
        .cxRightWidth = margin,
        .cyTopHeight = margin,
        .cyBottomHeight = margin,
    };
    _ = win32.DwmExtendFrameIntoClientArea(hwnd, &margins);

    const default_border: u32 = win32.DWMWA_COLOR_DEFAULT;
    _ = win32.DwmSetWindowAttribute(
        hwnd,
        win32.DWMWA_BORDER_COLOR,
        @ptrCast(&default_border),
        @sizeOf(u32),
    );
}

fn borderHitTest(local_x: i32, local_y: i32, width: i32, height: i32) usize {
    if (builtin.os.tag != .windows) return win32.HTCLIENT;

    const border = windowFrameBorder();
    const border_x = border.x;
    const border_y = border.y;
    const on_left = local_x >= 0 and local_x < border_x;
    const on_right = local_x < width and local_x >= width - border_x;
    const on_top = local_y >= 0 and local_y < border_y;
    const on_bottom = local_y < height and local_y >= height - border_y;

    if (on_top and on_left) return win32.HTTOPLEFT;
    if (on_top and on_right) return win32.HTTOPRIGHT;
    if (on_bottom and on_left) return win32.HTBOTTOMLEFT;
    if (on_bottom and on_right) return win32.HTBOTTOMRIGHT;
    if (on_top) return win32.HTTOP;
    if (on_bottom) return win32.HTBOTTOM;
    if (on_left) return win32.HTLEFT;
    if (on_right) return win32.HTRIGHT;
    return win32.HTCLIENT;
}

fn windowFrameBorder() struct { x: i32, y: i32 } {
    if (builtin.os.tag != .windows) return .{ .x = 0, .y = 0 };

    return .{
        .x = @max(1, win32.GetSystemMetrics(win32.SM_CXSIZEFRAME) + win32.GetSystemMetrics(win32.SM_CXPADDEDBORDER)),
        .y = @max(1, win32.GetSystemMetrics(win32.SM_CYSIZEFRAME) + win32.GetSystemMetrics(win32.SM_CXPADDEDBORDER)),
    };
}

fn getXLParam(lparam: isize) i32 {
    const bits: usize = @bitCast(lparam);
    const value: u16 = @truncate(bits & 0xFFFF);
    return @as(i32, @as(i16, @bitCast(value)));
}

fn getYLParam(lparam: isize) i32 {
    const bits: usize = @bitCast(lparam);
    const value: u16 = @truncate((bits >> 16) & 0xFFFF);
    return @as(i32, @as(i16, @bitCast(value)));
}

pub const ChromeRect = struct {
    left: i32,
    top: i32,
    right: i32,
    bottom: i32,
};

pub fn clampMaximizedClientRect(rect: ChromeRect, work: ChromeRect) ChromeRect {
    if (work.right <= work.left or work.bottom <= work.top) return rect;
    const clamped: ChromeRect = .{
        .left = @max(rect.left, work.left),
        .top = @max(rect.top, work.top),
        .right = @min(rect.right, work.right),
        .bottom = @min(rect.bottom, work.bottom),
    };
    // A legitimate clamp only trims the hidden frame overhang. An empty or
    // sliver intersection means the work area belongs to another monitor
    // (e.g. chosen from the previous window bounds during restore);
    // keep the proposed rect instead of collapsing the client area.
    const rect_w: i64 = @intCast(@as(i64, rect.right) - rect.left);
    const rect_h: i64 = @intCast(@as(i64, rect.bottom) - rect.top);
    const clamped_w: i64 = @as(i64, clamped.right) - clamped.left;
    const clamped_h: i64 = @as(i64, clamped.bottom) - clamped.top;
    if (clamped_w <= 0 or clamped_h <= 0) return rect;
    if (rect_w > 0 and clamped_w * 2 < rect_w) return rect;
    if (rect_h > 0 and clamped_h * 2 < rect_h) return rect;
    return clamped;
}

pub fn resolveCustomChromeHit(
    bar_hit: BarHit,
    border_hit: usize,
    zoomed: bool,
    overlay_open: bool,
    dragging: bool,
) usize {
    const ht_client: usize = 1;
    const ht_caption: usize = 2;
    const ht_max_button: usize = 9;
    if (!overlay_open and !dragging) {
        if (bar_hit.window_action == .maximize) return ht_max_button;
        if (bar_hit.node_id != null or bar_hit.tab_index != null) return ht_client;
    }
    if (!zoomed and border_hit != ht_client) return border_hit;
    if (!overlay_open and !dragging and bar_hit.inBar()) return ht_caption;
    return ht_client;
}

fn adjustMaximizedNcCalcSize(rect: *win32.RECT, hwnd: win32.HWND) void {
    if (builtin.os.tag != .windows) return;

    // WM_NCCALCSIZE supplies the bounds Windows is about to apply.
    // MonitorFromWindow uses the pre-minimize bounds for a minimized window,
    // which can select a different monitor from the proposed restore bounds.
    const monitor = win32.MonitorFromRect(rect, win32.MONITOR_DEFAULTTONEAREST) orelse
        win32.MonitorFromWindow(hwnd, win32.MONITOR_DEFAULTTONEAREST) orelse return;
    var mi = std.mem.zeroes(win32.MONITORINFO);
    mi.cbSize = @sizeOf(win32.MONITORINFO);
    if (win32.GetMonitorInfoW(monitor, &mi) == 0) return;

    const clamped = clampMaximizedClientRect(
        .{ .left = rect.left, .top = rect.top, .right = rect.right, .bottom = rect.bottom },
        .{ .left = mi.rcWork.left, .top = mi.rcWork.top, .right = mi.rcWork.right, .bottom = mi.rcWork.bottom },
    );
    var win_rect: win32.RECT = undefined;
    const has_win_rect = win32.GetWindowRect(hwnd, &win_rect) != 0;
    std.log.info("nccalcsize-zoomed rect=({d},{d})-({d},{d}) work=({d},{d})-({d},{d}) clamped=({d},{d})-({d},{d}) iconic={} winrect={}({d},{d})-({d},{d})", .{
        rect.left,
        rect.top,
        rect.right,
        rect.bottom,
        mi.rcWork.left,
        mi.rcWork.top,
        mi.rcWork.right,
        mi.rcWork.bottom,
        clamped.left,
        clamped.top,
        clamped.right,
        clamped.bottom,
        win32.IsIconic(hwnd) != 0,
        has_win_rect,
        if (has_win_rect) win_rect.left else 0,
        if (has_win_rect) win_rect.top else 0,
        if (has_win_rect) win_rect.right else 0,
        if (has_win_rect) win_rect.bottom else 0,
    });
    rect.left = clamped.left;
    rect.top = clamped.top;
    rect.right = clamped.right;
    rect.bottom = clamped.bottom;
}

fn clearNcMaximizeHover(app: *App) void {
    const had_hover = rt.g_nc_hover_max;
    const had_press = rt.g_nc_max_pressed;
    rt.g_nc_hover_max = false;
    rt.g_nc_max_pressed = false;
    if (had_press and rt.g_button_press.target != null) {
        rt.g_button_press.target = null;
        app.requestRedraw();
    }
    if (had_hover) {
        app.emitLuaBuiltInEvent("topbar:leave", .none);
    }
}

pub const taskbar_badge = @import("../taskbar_badge_windows.zig");

fn windowProc(hWnd: win32.HWND, Msg: u32, wParam: usize, lParam: isize) callconv(.winapi) win32.LRESULT {
    taskbar_badge.handleMessage(Msg);
    if (Msg == 0x0215) {
        clearMenuGestures(); // WM_CAPTURECHANGED
        rt.g_nc_max_pressed = false;
    }
    if (Msg == win32.WM_SIZE and (wParam == win32.SIZE_RESTORED or wParam == win32.SIZE_MAXIMIZED)) {
        if (rt.g_gui_ready_fired) {
            if (appFromUserData(c.sapp_userdata())) |app| {
                app.setWindowMaximized(wParam == win32.SIZE_MAXIMIZED);
            }
        }
    }
    // With the native title bar, observe messages without changing the chrome.
    if (!rt.g_custom_chrome and rt.g_prev_wnd_proc != 0) {
        const prev: win32.WNDPROC = @ptrFromInt(@as(usize, @intCast(rt.g_prev_wnd_proc)));
        return win32.CallWindowProcW(prev, hWnd, Msg, wParam, lParam);
    }
    switch (Msg) {
        win32.WM_NCCALCSIZE => {
            if (wParam != 0) {
                if (win32.IsZoomed(hWnd) != 0) {
                    const params: *win32.NCCALCSIZE_PARAMS = @ptrFromInt(@as(usize, @intCast(lParam)));
                    adjustMaximizedNcCalcSize(&params.rgrc[0], hWnd);
                }
                return 0;
            }
        },
        win32.WM_NCACTIVATE => {
            if (win32.IsIconic(hWnd) == 0) {
                // lParam = -1 updates activation state without DefWindowProc painting
                // a classic title bar over the custom chrome.
                return win32.DefWindowProcW(hWnd, Msg, wParam, -1);
            }
        },
        win32.WM_DWMCOMPOSITIONCHANGED => {
            extendDwmFrame(hWnd);
        },
        win32.WM_NCHITTEST => {
            const screen_x = getXLParam(lParam);
            const screen_y = getYLParam(lParam);
            const zoomed = win32.IsZoomed(hWnd) != 0;
            var bar_hit: BarHit = .{};
            var custom_top_bar = false;
            if (rt.g_gui_ready_fired) {
                if (appFromUserData(c.sapp_userdata())) |app| {
                    var point = win32.POINT{ .x = screen_x, .y = screen_y };
                    if (!app.config.window_titlebar_show and win32.ScreenToClient(hWnd, &point) != 0) {
                        custom_top_bar = true;
                        bar_hit = topBarHitTest(app, @floatFromInt(point.x), @floatFromInt(point.y), c.sapp_widthf());
                    }
                }
            }
            var border_hit: usize = win32.HTCLIENT;
            if (!zoomed) {
                var rect: win32.RECT = undefined;
                if (win32.GetWindowRect(hWnd, &rect) != 0) {
                    const local_x = screen_x - rect.left;
                    const local_y = screen_y - rect.top;
                    const width = rect.right - rect.left;
                    const height = rect.bottom - rect.top;
                    border_hit = borderHitTest(local_x, local_y, width, height);
                }
            }
            const resolved = resolveCustomChromeHit(
                bar_hit,
                border_hit,
                zoomed,
                rt.g_overlay_surface_count > 0 or !custom_top_bar,
                rt.g_drag_node != null or rt.g_layout_drag != null,
            );
            if (resolved != win32.HTCLIENT) return @as(win32.LRESULT, @intCast(resolved));
            if (custom_top_bar and (bar_hit.node_id != null or bar_hit.tab_index != null)) {
                return @as(win32.LRESULT, @intCast(win32.HTCLIENT));
            }
        },
        win32.WM_NCMOUSEMOVE => {
            if (rt.g_gui_ready_fired) {
                if (appFromUserData(c.sapp_userdata())) |app| {
                    if (wParam == win32.HTMAXBUTTON) {
                        var point = win32.POINT{ .x = getXLParam(lParam), .y = getYLParam(lParam) };
                        if (win32.ScreenToClient(hWnd, &point) != 0) {
                            rt.g_mouse_over_window = true;
                            rt.g_mouse_x = @floatFromInt(point.x);
                            rt.g_mouse_y = @floatFromInt(point.y);
                            if (!rt.g_nc_tracking) {
                                var tme = win32.TRACKMOUSEEVENT{
                                    .cbSize = @sizeOf(win32.TRACKMOUSEEVENT),
                                    .dwFlags = win32.TME_NONCLIENT | win32.TME_LEAVE,
                                    .hwndTrack = hWnd,
                                    .dwHoverTime = 0,
                                };
                                _ = win32.TrackMouseEvent(&tme);
                                rt.g_nc_tracking = true;
                            }
                            rt.g_nc_hover_max = true;
                            _ = updateBarHover(app, rt.g_mouse_x, rt.g_mouse_y, c.sapp_widthf(), 0);
                        }
                    } else {
                        clearNcMaximizeHover(app);
                    }
                }
            }
        },
        win32.WM_NCMOUSELEAVE => {
            rt.g_nc_tracking = false;
            if (rt.g_gui_ready_fired) {
                if (appFromUserData(c.sapp_userdata())) |app| {
                    clearNcMaximizeHover(app);
                }
            }
        },
        win32.WM_MOUSEMOVE, win32.WM_LBUTTONUP => {
            if (rt.g_nc_hover_max or rt.g_nc_max_pressed) {
                rt.g_nc_hover_max = false;
                rt.g_nc_max_pressed = false;
            }
        },
        win32.WM_NCLBUTTONDOWN => {
            if (wParam == win32.HTMAXBUTTON) {
                // Consume instead of passing to DefWindowProcW so Windows does not paint
                // a legacy classic maximize button over the D3D11 top bar.
                rt.g_nc_max_pressed = true;
                if (rt.g_gui_ready_fired) {
                    if (appFromUserData(c.sapp_userdata())) |app| {
                        var point = win32.POINT{ .x = getXLParam(lParam), .y = getYLParam(lParam) };
                        if (win32.ScreenToClient(hWnd, &point) != 0) {
                            rt.g_mouse_x = @floatFromInt(point.x);
                            rt.g_mouse_y = @floatFromInt(point.y);
                            const hit = topBarHitTest(app, rt.g_mouse_x, rt.g_mouse_y, c.sapp_widthf());
                            if (hit.node_id) |id| {
                                beginButtonPress(app, .{ .bar = .{ .surface = .top, .tab_id = null } }, id);
                            }
                        }
                    }
                }
                return 0;
            }
        },
        win32.WM_NCLBUTTONUP => {
            if (wParam == win32.HTMAXBUTTON) {
                const was_pressed = rt.g_nc_max_pressed;
                rt.g_nc_max_pressed = false;
                if (rt.g_gui_ready_fired) {
                    if (appFromUserData(c.sapp_userdata())) |app| {
                        if (rt.g_button_press.target != null) {
                            rt.g_button_press.held = false;
                            _ = rt.g_button_press.expire(io.nanoTimestamp());
                            app.requestRedraw();
                        }
                        if (was_pressed) {
                            var point = win32.POINT{ .x = getXLParam(lParam), .y = getYLParam(lParam) };
                            if (win32.ScreenToClient(hWnd, &point) != 0) {
                                const hit = topBarHitTest(app, @floatFromInt(point.x), @floatFromInt(point.y), c.sapp_widthf());
                                if (hit.window_action == .maximize) {
                                    if (hit.node_id) |id| {
                                        app.emitLuaBuiltInEvent("topbar:click", .{ .topbar_node = .{
                                            .id = id,
                                            .bounds = hit.bounds,
                                        } });
                                    } else {
                                        app.pending_window_toggle_maximize = true;
                                    }
                                }
                            }
                        }
                    }
                }
                return 0;
            }
        },
        win32.WM_NCLBUTTONDBLCLK => {
            if (wParam == win32.HTMAXBUTTON) return 0;
        },
        else => {},
    }

    if (rt.g_prev_wnd_proc != 0) {
        const prev: win32.WNDPROC = @ptrFromInt(@as(usize, @intCast(rt.g_prev_wnd_proc)));
        return win32.CallWindowProcW(prev, hWnd, Msg, wParam, lParam);
    }
    return win32.DefWindowProcW(hWnd, Msg, wParam, lParam);
}

pub fn beginWindowDrag() void {
    if (builtin.os.tag == .linux) {
        c.hollow_linux_begin_window_drag();
        return;
    }
    if (builtin.os.tag != .windows) return;
    const hwnd_raw = c.sapp_win32_get_hwnd() orelse return;
    const hwnd: win32.HWND = @ptrCast(@constCast(hwnd_raw));
    _ = win32.ReleaseCapture();
    _ = win32.SendMessageW(hwnd, win32.WM_NCLBUTTONDOWN, win32.HTCAPTION, 0);
}

pub fn linuxResizeDirection(x: f32, y: f32) ?c_int {
    if (builtin.os.tag != .linux) return null;
    const edge: f32 = 8.0;
    const width = c.sapp_widthf();
    const height = c.sapp_heightf();
    const left = x < edge;
    const right = x >= width - edge;
    const top = y < edge;
    const bottom = y >= height - edge;

    if (top and left) return 0;
    if (top and right) return 2;
    if (bottom and right) return 4;
    if (bottom and left) return 6;
    if (top) return 1;
    if (right) return 3;
    if (bottom) return 5;
    if (left) return 7;
    return null;
}
