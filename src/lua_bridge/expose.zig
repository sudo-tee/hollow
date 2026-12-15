const platform = @import("../platform.zig");
const bridge = @import("../lua_bridge.zig");
const config_mod = @import("config.zig");
const payload_mod = @import("payload.zig");
const process_mod = @import("process.zig");
const session_mod = @import("session.zig");
const term_mod = @import("term.zig");
const ui_mod = @import("ui.zig");

const State = bridge.State;
const Runtime = bridge.Runtime;
const LUA_GLOBALSINDEX = bridge.LUA_GLOBALSINDEX;

const CBinding = struct {
    name: [*:0]const u8,
    func: *const fn (*State) callconv(.c) c_int,
};

fn registerGroup(self: *Runtime, comptime bindings: []const CBinding) void {
    const api = self.context.api;
    inline for (bindings) |binding| {
        api.push_light_userdata(self.state, self.context);
        api.push_cclosure(self.state, binding.func, 1);
        api.set_field(self.state, -2, binding.name);
    }
}

const config_and_runtime_bindings = [_]CBinding{
    .{ .name = "set_config", .func = config_mod.l_set_config },
    .{ .name = "reload_config", .func = ui_mod.l_reload_config },
    .{ .name = "log", .func = ui_mod.l_log },
    .{ .name = "strftime", .func = ui_mod.l_strftime },
    .{ .name = "now_ms", .func = ui_mod.l_now_ms },
    .{ .name = "schedule", .func = ui_mod.l_schedule },
    .{ .name = "defer", .func = ui_mod.l_defer },
    .{ .name = "get_system_metrics", .func = ui_mod.l_get_system_metrics },
};

const fs_and_process_bindings = [_]CBinding{
    .{ .name = "list_wsl_distros", .func = process_mod.l_list_wsl_distros },
    .{ .name = "read_dir", .func = process_mod.l_read_dir },
    .{ .name = "data_dir", .func = process_mod.l_data_dir },
    .{ .name = "glob", .func = process_mod.l_glob },
    .{ .name = "is_dir", .func = process_mod.l_is_dir },
    .{ .name = "mkdir_p", .func = process_mod.l_mkdir_p },
    .{ .name = "read_file", .func = process_mod.l_read_file },
    .{ .name = "write_file", .func = process_mod.l_write_file },
    .{ .name = "path_exists", .func = process_mod.l_path_exists },
    .{ .name = "default_config_path", .func = process_mod.l_default_config_path },
    .{ .name = "json_encode", .func = process_mod.l_json_encode },
    .{ .name = "json_decode", .func = process_mod.l_json_decode },
    .{ .name = "run_child_process", .func = process_mod.l_run_child_process },
    .{ .name = "run_process", .func = process_mod.l_run_process },
    .{ .name = "run_domain_process", .func = process_mod.l_run_domain_process },
    .{ .name = "process_start", .func = process_mod.l_process_start },
    .{ .name = "term_job_request", .func = process_mod.l_term_job_request },
    .{ .name = "process_cancel", .func = process_mod.l_process_cancel },
    .{ .name = "process_poll", .func = process_mod.l_process_poll },
    .{ .name = "host_connect", .func = process_mod.l_host_connect },
    .{ .name = "host_status", .func = process_mod.l_host_status },
    .{ .name = "host_close", .func = process_mod.l_host_close },
    .{ .name = "host_start", .func = process_mod.l_host_start },
    .{ .name = "host_poll", .func = process_mod.l_host_poll },
    .{ .name = "host_cancel", .func = process_mod.l_host_cancel },
};

const session_bindings = [_]CBinding{
    .{ .name = "attach_session", .func = session_mod.l_attach_session },
    .{ .name = "activate_session_notice", .func = session_mod.l_activate_session_notice },
    .{ .name = "session_takeover_action", .func = session_mod.l_session_takeover_action },
    .{ .name = "get_workspace_session_id", .func = session_mod.l_get_workspace_session_id },
    .{ .name = "get_workspace_session_host", .func = session_mod.l_get_workspace_session_host },
    .{ .name = "get_workspace_session_state", .func = session_mod.l_get_workspace_session_state },
    .{ .name = "term_session_request", .func = session_mod.l_term_session_request },
};

const ui_bindings = [_]CBinding{
    .{ .name = "shader_validate", .func = ui_mod.l_shader_validate },
    .{ .name = "list_fonts", .func = ui_mod.l_list_fonts },
    .{ .name = "on_top_bar", .func = ui_mod.l_on_top_bar },
    .{ .name = "on_workspace_title", .func = ui_mod.l_on_workspace_title },
    .{ .name = "on_gui_ready", .func = ui_mod.l_on_gui_ready },
    .{ .name = "on_status", .func = ui_mod.l_on_status },
    .{ .name = "on_key", .func = ui_mod.l_on_key },
    .{ .name = "is_leader_active", .func = ui_mod.l_is_leader_active },
    .{ .name = "set_leader_state", .func = ui_mod.l_set_leader_state },
    .{ .name = "set_bar_cache_state", .func = ui_mod.l_set_bar_cache_state },
    .{ .name = "request_layout_refresh", .func = ui_mod.l_request_layout_refresh },
    .{ .name = "request_redraw", .func = ui_mod.l_request_redraw },
    .{ .name = "play_activity_sound", .func = ui_mod.l_play_activity_sound },
    .{ .name = "request_window_minimize", .func = ui_mod.l_request_window_minimize },
    .{ .name = "request_window_close", .func = ui_mod.l_request_window_close },
    .{ .name = "request_window_toggle_maximize", .func = ui_mod.l_request_window_toggle_maximize },
    .{ .name = "window_is_maximized", .func = ui_mod.l_window_is_maximized },
    .{ .name = "get_window_width", .func = ui_mod.l_get_window_width },
    .{ .name = "get_window_height", .func = ui_mod.l_get_window_height },
    .{ .name = "window_is_focused", .func = ui_mod.l_window_is_focused },
    .{ .name = "text_graphemes", .func = ui_mod.l_text_graphemes },
    .{ .name = "menu_query", .func = ui_mod.l_menu_query },
    .{ .name = "menu_action", .func = ui_mod.l_menu_action },
    .{ .name = "menu_surfaces", .func = ui_mod.l_menu_surfaces },
};

const term_bindings = [_]CBinding{
    .{ .name = "new_tab", .func = term_mod.l_new_tab },
    .{ .name = "close_tab", .func = term_mod.l_close_tab },
    .{ .name = "close_pane", .func = term_mod.l_close_pane },
    .{ .name = "next_tab", .func = term_mod.l_next_tab },
    .{ .name = "prev_tab", .func = term_mod.l_prev_tab },
    .{ .name = "new_workspace", .func = term_mod.l_new_workspace },
    .{ .name = "close_workspace", .func = term_mod.l_close_workspace },
    .{ .name = "get_workspace_id", .func = term_mod.l_get_workspace_id },
    .{ .name = "next_workspace", .func = term_mod.l_next_workspace },
    .{ .name = "prev_workspace", .func = term_mod.l_prev_workspace },
    .{ .name = "create_lua_pane", .func = term_mod.l_create_lua_pane },
    .{ .name = "get_pane_content", .func = term_mod.l_get_pane_content },
    .{ .name = "invalidate_lua_pane", .func = term_mod.l_invalidate_lua_pane },
    .{ .name = "title_lua_pane", .func = term_mod.l_title_lua_pane },
    .{ .name = "split_pane", .func = term_mod.l_split_pane },
    .{ .name = "toggle_pane_maximized", .func = term_mod.l_toggle_pane_maximized },
    .{ .name = "restore_pane_layout", .func = term_mod.l_restore_pane_layout },
    .{ .name = "set_pane_visible", .func = term_mod.l_set_pane_visible },
    .{ .name = "set_pane_minimized", .func = term_mod.l_set_pane_minimized },
    .{ .name = "toggle_pane_minimized", .func = term_mod.l_toggle_pane_minimized },
    .{ .name = "dock_pane", .func = term_mod.l_dock_pane },
    .{ .name = "undock_pane", .func = term_mod.l_undock_pane },
    .{ .name = "get_dock_pane_count", .func = term_mod.l_get_dock_pane_count },
    .{ .name = "get_dock_pane_id_at", .func = term_mod.l_get_dock_pane_id_at },
    .{ .name = "set_pane_floating", .func = term_mod.l_set_pane_floating },
    .{ .name = "toggle_pane_floating", .func = term_mod.l_toggle_pane_floating },
    .{ .name = "set_floating_pane_bounds", .func = term_mod.l_set_floating_pane_bounds },
    .{ .name = "move_pane", .func = term_mod.l_move_pane },
    .{ .name = "focus_pane", .func = term_mod.l_focus_pane },
    .{ .name = "resize_pane", .func = term_mod.l_resize_pane },
    .{ .name = "switch_tab", .func = term_mod.l_switch_tab },
    .{ .name = "switch_workspace", .func = term_mod.l_switch_workspace },
    .{ .name = "set_tab_title", .func = term_mod.l_set_tab_title },
    .{ .name = "set_tab_title_by_id", .func = term_mod.l_set_tab_title_by_id },
    .{ .name = "set_workspace_name", .func = term_mod.l_set_workspace_name },
    .{ .name = "set_workspace_default_cwd", .func = term_mod.l_set_workspace_default_cwd },
    .{ .name = "get_workspace_name", .func = term_mod.l_get_workspace_name },
    .{ .name = "get_tab_count", .func = term_mod.l_get_tab_count },
    .{ .name = "get_active_tab_index", .func = term_mod.l_get_active_tab_index },
    .{ .name = "current_tab_id", .func = term_mod.l_current_tab_id },
    .{ .name = "current_pane_id", .func = term_mod.l_current_pane_id },
    .{ .name = "get_tab_id_at", .func = term_mod.l_get_tab_id_at },
    .{ .name = "get_tab_pane_count", .func = term_mod.l_get_tab_pane_count },
    .{ .name = "get_tab_pane_id_at", .func = term_mod.l_get_tab_pane_id_at },
    .{ .name = "get_tab_active_pane_id", .func = term_mod.l_get_tab_active_pane_id },
    .{ .name = "get_tab_index_by_id", .func = term_mod.l_get_tab_index_by_id },
    .{ .name = "get_workspace_count", .func = term_mod.l_get_workspace_count },
    .{ .name = "get_workspace_tab_count", .func = term_mod.l_get_workspace_tab_count },
    .{ .name = "get_workspace_tab_id_at", .func = term_mod.l_get_workspace_tab_id_at },
    .{ .name = "get_active_workspace_index", .func = term_mod.l_get_active_workspace_index },
    .{ .name = "get_pane_pid", .func = term_mod.l_get_pane_pid },
    .{ .name = "get_pane_title", .func = term_mod.l_get_pane_title },
    .{ .name = "get_pane_cwd", .func = term_mod.l_get_pane_cwd },
    .{ .name = "get_pane_text", .func = term_mod.l_get_pane_text },
    .{ .name = "get_pane_foreground_process", .func = term_mod.l_get_pane_foreground_process },
    .{ .name = "get_pane_program_status", .func = term_mod.l_get_pane_program_status },
    .{ .name = "set_pane_foreground_process", .func = term_mod.l_set_pane_foreground_process },
    .{ .name = "get_pane_domain", .func = term_mod.l_get_pane_domain },
    .{ .name = "get_pane_tags", .func = term_mod.l_get_pane_tags },
    .{ .name = "set_pane_tags", .func = term_mod.l_set_pane_tags },
    .{ .name = "get_pane_split_direction", .func = term_mod.l_get_pane_split_direction },
    .{ .name = "get_pane_split_ratio", .func = term_mod.l_get_pane_split_ratio },
    .{ .name = "get_pane_active_screen", .func = term_mod.l_get_pane_active_screen },
    .{ .name = "get_pane_rows", .func = term_mod.l_get_pane_rows },
    .{ .name = "get_pane_cols", .func = term_mod.l_get_pane_cols },
    .{ .name = "get_pane_x", .func = term_mod.l_get_pane_x },
    .{ .name = "get_pane_y", .func = term_mod.l_get_pane_y },
    .{ .name = "get_pane_width", .func = term_mod.l_get_pane_width },
    .{ .name = "get_pane_height", .func = term_mod.l_get_pane_height },
    .{ .name = "pane_is_floating", .func = term_mod.l_pane_is_floating },
    .{ .name = "pane_is_maximized", .func = term_mod.l_pane_is_maximized },
    .{ .name = "pane_is_focused", .func = term_mod.l_pane_is_focused },
    .{ .name = "pane_has_bell", .func = term_mod.l_pane_has_bell },
    .{ .name = "pane_exists", .func = term_mod.l_pane_exists },
    .{ .name = "focus_pane_by_id", .func = term_mod.l_focus_pane_by_id },
    .{ .name = "switch_tab_by_id", .func = term_mod.l_switch_tab_by_id },
    .{ .name = "close_tab_by_id", .func = term_mod.l_close_tab_by_id },
    .{ .name = "move_tab_to_workspace", .func = term_mod.l_move_tab_to_workspace },
    .{ .name = "move_pane_to_tab", .func = term_mod.l_move_pane_to_tab },
    .{ .name = "move_pane_to_workspace", .func = term_mod.l_move_pane_to_workspace },
    .{ .name = "bell_pane", .func = term_mod.l_bell_pane },
    .{ .name = "send_text_to_pane", .func = term_mod.l_send_text_to_pane },
    .{ .name = "respawn_pane", .func = term_mod.l_respawn_pane },
    .{ .name = "close_pane_by_id", .func = term_mod.l_close_pane_by_id },
    .{ .name = "send_key_to_pane", .func = term_mod.l_send_key_to_pane },
    .{ .name = "send_text", .func = term_mod.l_send_text },
    .{ .name = "copy_selection", .func = term_mod.l_copy_selection },
    .{ .name = "clipboard_write", .func = term_mod.l_clipboard_write },
    .{ .name = "paste_clipboard", .func = term_mod.l_paste_clipboard },
    .{ .name = "clipboard_read", .func = term_mod.l_clipboard_read },
    .{ .name = "scroll_active", .func = term_mod.l_scroll_active },
    .{ .name = "scroll_active_page", .func = term_mod.l_scroll_active_page },
    .{ .name = "scroll_active_top", .func = term_mod.l_scroll_active_top },
    .{ .name = "scroll_active_bottom", .func = term_mod.l_scroll_active_bottom },
    .{ .name = "prompt_jump", .func = term_mod.l_prompt_jump },
    .{ .name = "copy_mode_enter", .func = term_mod.l_copy_mode_enter },
    .{ .name = "copy_mode_exit", .func = term_mod.l_copy_mode_exit },
    .{ .name = "copy_mode_move", .func = term_mod.l_copy_mode_move },
    .{ .name = "copy_mode_begin_selection", .func = term_mod.l_copy_mode_begin_selection },
    .{ .name = "copy_mode_clear_selection", .func = term_mod.l_copy_mode_clear_selection },
    .{ .name = "copy_mode_copy", .func = term_mod.l_copy_mode_copy },
    .{ .name = "paste_confirm", .func = term_mod.l_paste_confirm },
    .{ .name = "clipboard_read_authorize", .func = term_mod.l_clipboard_read_authorize },
    .{ .name = "copy_mode_open_search", .func = term_mod.l_copy_mode_open_search },
    .{ .name = "copy_mode_search_set_query", .func = term_mod.l_copy_mode_search_set_query },
    .{ .name = "copy_mode_search_next", .func = term_mod.l_copy_mode_search_next },
    .{ .name = "copy_mode_search_prev", .func = term_mod.l_copy_mode_search_prev },
    .{ .name = "terminal_find", .func = term_mod.l_terminal_find },
    .{ .name = "select_minimized_pane", .func = term_mod.l_select_minimized_pane },
    .{ .name = "quick_select_start", .func = term_mod.l_quick_select_start },
    .{ .name = "quick_select_handlers", .func = term_mod.l_quick_select_handlers },
    .{ .name = "link_route_handler", .func = term_mod.l_link_route_handler },
};

pub fn exposeHollowTable(self: *Runtime) !void {
    const api = self.context.api;

    api.create_table(self.state, 0, 64);

    registerGroup(self, &config_and_runtime_bindings);
    registerGroup(self, &fs_and_process_bindings);
    registerGroup(self, &session_bindings);
    registerGroup(self, &ui_bindings);
    registerGroup(self, &term_bindings);

    api.create_table(self.state, 0, 5);
    try payload_mod.pushOwnedString(self.allocator, api, self.state, platform.name());
    api.set_field(self.state, -2, "os");
    api.push_boolean(self.state, if (platform.isWindows()) 1 else 0);
    api.set_field(self.state, -2, "is_windows");
    api.push_boolean(self.state, if (platform.isLinux()) 1 else 0);
    api.set_field(self.state, -2, "is_linux");
    api.push_boolean(self.state, if (platform.isMacos()) 1 else 0);
    api.set_field(self.state, -2, "is_macos");
    try payload_mod.pushOwnedString(self.allocator, api, self.state, platform.defaultShell());
    api.set_field(self.state, -2, "default_shell");
    api.set_field(self.state, -2, "platform");

    api.set_field(self.state, LUA_GLOBALSINDEX, "host_api");
}
