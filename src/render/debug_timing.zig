pub var last_frame_pty_read_ms: f32 = 0;
pub var last_frame_terminal_write_ms: f32 = 0;
pub var last_frame_terminal_write_bytes: u32 = 0;
pub var last_frame_terminal_write_chunks: u32 = 0;
pub var last_frame_renderstate_ms: f32 = 0;
pub var last_frame_cleanup_ms: f32 = 0;
pub var last_frame_prune_ms: f32 = 0;
pub var last_frame_events_ms: f32 = 0;
pub var last_frame_htp_ms: f32 = 0;
pub var last_frame_resize_ms: f32 = 0;
pub var last_frame_layout_ms: f32 = 0;
pub var last_frame_tick_panes_ms: f32 = 0;
pub var last_frame_title_ms: f32 = 0;
pub var last_frame_cwd_ms: f32 = 0;
pub var last_frame_scrollbar_ms: f32 = 0;
pub var last_frame_has_pending_ms: f32 = 0;
pub var last_frame_sanitize_ms: f32 = 0;
pub var last_frame_child_alive_ms: f32 = 0;
pub var last_frame_encoder_sync_ms: f32 = 0;
pub var last_frame_pass1_ms: f32 = 0;
pub var last_frame_pass2_ms: f32 = 0;
pub var last_frame_pass2_glyph_ms: f32 = 0;
pub var last_frame_pass2_decoration_ms: f32 = 0;
pub var last_frame_hover_ms: f32 = 0;
pub var last_frame_startup_ms: f32 = 0;

pub fn setTickDetailTimes(pty_read_ms: f32, terminal_write_ms: f32, renderstate_ms: f32) void {
    last_frame_pty_read_ms = pty_read_ms;
    last_frame_terminal_write_ms = terminal_write_ms;
    last_frame_renderstate_ms = renderstate_ms;
}

pub fn setTickWriteShape(bytes: u32, chunks: u32) void {
    last_frame_terminal_write_bytes = bytes;
    last_frame_terminal_write_chunks = chunks;
}

pub fn setTickPhaseTimes(cleanup_ms: f32, prune_ms: f32, events_ms: f32, htp_ms: f32, resize_ms: f32, layout_ms: f32, tick_panes_ms: f32, hover_ms: f32, startup_ms: f32) void {
    last_frame_cleanup_ms = cleanup_ms;
    last_frame_prune_ms = prune_ms;
    last_frame_events_ms = events_ms;
    last_frame_htp_ms = htp_ms;
    last_frame_resize_ms = resize_ms;
    last_frame_layout_ms = layout_ms;
    last_frame_tick_panes_ms = tick_panes_ms;
    last_frame_hover_ms = hover_ms;
    last_frame_startup_ms = startup_ms;
}

pub fn setTickPaneDetailTimes(title_ms: f32, cwd_ms: f32, scrollbar_ms: f32) void {
    last_frame_title_ms = title_ms;
    last_frame_cwd_ms = cwd_ms;
    last_frame_scrollbar_ms = scrollbar_ms;
}

pub fn setPollPtyDetailTimes(has_pending_ms: f32, sanitize_ms: f32, child_alive_ms: f32, encoder_sync_ms: f32) void {
    last_frame_has_pending_ms = has_pending_ms;
    last_frame_sanitize_ms = sanitize_ms;
    last_frame_child_alive_ms = child_alive_ms;
    last_frame_encoder_sync_ms = encoder_sync_ms;
}

pub fn setRendererQueueDetailTimes(pass1_ms: f32, pass2_ms: f32) void {
    last_frame_pass1_ms = pass1_ms;
    last_frame_pass2_ms = pass2_ms;
}

pub fn setRendererPass2DetailTimes(glyph_ms: f32, decoration_ms: f32) void {
    last_frame_pass2_glyph_ms = glyph_ms;
    last_frame_pass2_decoration_ms = decoration_ms;
}

// Kitty uploads and active-pane PTY backlog, for diagnosing graphics-heavy
// programs. Accumulated during a frame, published by finishFrame().
var kitty_uploads: u32 = 0;
var kitty_upload_ns: i128 = 0;
var kitty_upload_bytes: usize = 0;
var input_waiting_since_ns: i128 = 0;
pub var last_frame_kitty_uploads: u32 = 0;
pub var last_frame_kitty_upload_ms: f32 = 0;
pub var last_frame_kitty_upload_bytes: usize = 0;
/// Time from the first unanswered key/mouse event to the next Kitty upload.
pub var last_input_to_image_ms: f32 = 0;
pub var input_to_image_samples: u64 = 0;

pub var active_pending_bytes: usize = 0;
pub var active_read_bytes: usize = 0;
pub var active_budget_ms: f32 = 0;
pub var active_poll_ms: f32 = 0;
pub var active_interactive: bool = false;

pub fn noteInput(now_ns: i128) void {
    if (input_waiting_since_ns == 0) input_waiting_since_ns = now_ns;
}

pub fn noteKittyUpload(elapsed_ns: i128, bytes: usize, now_ns: i128) void {
    kitty_uploads +|= 1;
    kitty_upload_ns += elapsed_ns;
    kitty_upload_bytes +|= bytes;
    if (input_waiting_since_ns != 0) {
        last_input_to_image_ms = @as(f32, @floatFromInt(now_ns - input_waiting_since_ns)) / 1_000_000.0;
        input_to_image_samples += 1;
        input_waiting_since_ns = 0;
    }
}

pub fn setActivePty(pending_bytes: usize, read_bytes: usize, budget_ns: i128, poll_ns: i128, interactive: bool) void {
    active_pending_bytes = pending_bytes;
    active_read_bytes = read_bytes;
    active_budget_ms = @as(f32, @floatFromInt(budget_ns)) / 1_000_000.0;
    active_poll_ms = @as(f32, @floatFromInt(poll_ns)) / 1_000_000.0;
    active_interactive = interactive;
}

pub fn finishFrame() void {
    last_frame_kitty_uploads = kitty_uploads;
    last_frame_kitty_upload_ms = @as(f32, @floatFromInt(kitty_upload_ns)) / 1_000_000.0;
    last_frame_kitty_upload_bytes = kitty_upload_bytes;
    kitty_uploads = 0;
    kitty_upload_ns = 0;
    kitty_upload_bytes = 0;
}
