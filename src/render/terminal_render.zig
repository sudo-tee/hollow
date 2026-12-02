/// Terminal rendering (terminal -> sokol_gl quads).
///
/// Extracted from ft_renderer.zig for code organisation.  Contains the
/// terminal-rendering pipeline (pass 1 background/rasterise, pass 2 glyph draw).
const std = @import("std");
const io = @import("../io.zig");
const builtin = @import("builtin");
const c = @import("sokol_c");
const fastmem = @import("../fastmem.zig");
const ghostty = @import("../term/ghostty.zig");

const selection = @import("../selection.zig");

const color_math = @import("color_math.zig");
const text_util = @import("text_util.zig");
const font_discovery = @import("font_discovery.zig");
const synth_glyphs = @import("synth_glyphs.zig");
const ft_types = @import("ft_types.zig");
const FtRenderer = @import("ft_renderer.zig").FtRenderer;

const rowSelectionBounds = color_math.rowSelectionBounds;
const colorsEqual = color_math.colorsEqual;
const RowSelectionBounds = color_math.RowSelectionBounds;

const encodeUtf8 = text_util.encodeUtf8;

const firstRenderableCodepoint = font_discovery.firstRenderableCodepoint;

const isSynthesizedTerminalCodepoint = synth_glyphs.isSynthesizedTerminalCodepoint;
const drawSynthesizedTerminalCodepoint = synth_glyphs.drawSynthesizedTerminalCodepoint;
const drawSynthesizedTerminalUtf8 = synth_glyphs.drawSynthesizedTerminalUtf8;

const CachedStyleInfo = ft_types.CachedStyleInfo;
const Glyph = ft_types.Glyph;
const RasterMode = ft_types.RasterMode;
const ShapeResult = ft_types.ShapeResult;
const PreparedRun = ft_types.PreparedRun;
const PreparedGlyph = ft_types.PreparedGlyph;

// ── Types (moved from inside FtRenderer) ──────────────────────────────────────

const HASH_SKIP_MAX_ROWS = 512;
const HASH_SKIP_WORDS = HASH_SKIP_MAX_ROWS / 64;
const HashSkipBits = [HASH_SKIP_WORDS]u64;

pub const HoveredRange = struct {
    row: usize,
    start_col: usize,
    end_col: usize,
};

pub const SearchHighlight = struct {
    row: usize,
    start_col: usize,
    end_col: usize,
    active: bool,
};

pub const SearchHighlightFn = *const fn (?*anyopaque, usize) ?SearchHighlight;
pub const CursorColFn = *const fn (?*anyopaque, usize) ?usize;
pub const OverlayFn = *const fn (?*anyopaque, *FtRenderer, f32, f32) void;
pub const OverlayRowFn = *const fn (?*anyopaque, usize) bool;
pub const OverlayLabelFn = *const fn (?*anyopaque, usize, usize) ?u8;

pub const QueueColors = struct {
    default_bg: ghostty.ColorRgb,
    default_fg: ghostty.ColorRgb,
    cursor_bg: ghostty.ColorRgb,
    cursor_fg: ghostty.ColorRgb,
    selection_bg: ghostty.ColorRgb,
    selection_fg: ghostty.ColorRgb,
    search_bg: ghostty.ColorRgb,
    search_active_bg: ghostty.ColorRgb,
    palette: *const [256]ghostty.ColorRgb,
};

pub const QueueOptions = struct {
    render_state: ?*anyopaque,
    row_iterator: *?*anyopaque,
    row_cells: *?*anyopaque,
    row_count: usize,
    col_count: usize,
    offset_x: f32 = 0,
    offset_y: f32 = 0,
    viewport_width: f32,
    viewport_height: f32,
    force_full: bool,
    debug_timing: bool = false,
    focused: bool = true,
    cursor_row: usize = std.math.maxInt(usize),
    cursor_col: usize = std.math.maxInt(usize),
    cursor_style: ?ghostty.CursorVisualStyle = null,
    cursor_rounded: bool = true,
    cursor_bar_thickness: ?u8 = null,
    cursor_underline_thickness: u8 = 4,
    cursor_hollow_thickness: u8 = 2,
    cursor_wide: bool = false,
    cursor_block: bool = false,
    cursor_fg_explicit: bool = false,
    selection_range: ?selection.Range,
    redraw_range: ?selection.Range,
    search_highlight: ?SearchHighlight = null,
    search_highlight_fn: ?SearchHighlightFn = null,
    search_cell_fn: ?*const fn (?*anyopaque, usize, usize) ?bool = null,
    search_highlight_context: ?*anyopaque = null,
    cursor_col_fn: ?CursorColFn = null,
    cursor_col_context: ?*anyopaque = null,
    overlay_fn: ?OverlayFn = null,
    overlay_context: ?*anyopaque = null,
    overlay_row_fn: ?OverlayRowFn = null,
    overlay_label_fn: ?OverlayLabelFn = null,
    hovered_hyperlink: ?HoveredRange,
    prev_cursor_row: usize,
    row_map_keys: ?[]ghostty.RowId = null,
    row_map_vals: ?[]u64 = null,
    row_map_skip: bool = false,
    /// Leave default-background cells clear so window layers show through.
    translucent_bg: bool = false,
    /// Alpha for explicit cell backgrounds over the window layers.
    cell_bg_alpha: u8 = 255,
    powerline: ?*const @import("../powerline.zig").Config = null,
    colors: QueueColors,

    inline fn useRowMap(self: @This()) bool {
        return self.row_map_keys != null and self.row_map_vals != null;
    }

    inline fn helpersReady(self: @This()) bool {
        return self.render_state != null and self.row_iterator.* != null and self.row_cells.* != null;
    }

    inline fn rowNeedsRedraw(self: @This(), row: usize) bool {
        return if (self.redraw_range) |range| selection.rowIntersects(range, row) else false;
    }
};

const QueueContext = QueueOptions;

const RowRenderInfo = struct {
    row_y: usize,
    py: f32,
    selection: ?RowSelectionBounds,
    search_highlight: ?SearchHighlight,
    cursor_col: ?usize,
    cursor_wide: bool,
};

const CellTextStyle = struct {
    face_idx: u8,
    fg: ghostty.ColorRgb,
    needs_decorations: bool = false,
};

const GlyphRunMode = enum {
    raster,
    draw,
};

const GlyphRunState = struct {
    start_col: usize = 0,
    len: usize = 0,
    face_idx: u8 = 0,
    fg: ghostty.ColorRgb,
};

const Pass2Stats = struct {
    glyph_ns: i128 = 0,
    decoration_ns: i128 = 0,
};

// ── Entry points ──────────────────────────────────────────────────────────────

pub fn queueTerminal(
    self: *FtRenderer,
    runtime: *ghostty.Runtime,
    options: QueueOptions,
) void {
    self.last_rows_rendered = 0;
    self.last_rows_skipped = 0;
    self.last_cells_visited = 0;
    self.last_glyph_runs = 0;
    self.last_bg_rects = 0;
    self.last_atlas_flushed = false;
    const queue = options;

    inline for (.{ ghostty.ImageLayer.below_bg, .below_text, .above_text }, .{ @as(c_int, -2), -1, 1 }) |layer, draw_layer| {
        c.sgl_layer(draw_layer);
        self.queueKittyLayerInPane(runtime, queue.render_state, layer, queue.offset_x, queue.offset_y, queue.viewport_width, queue.viewport_height);
    }
    c.sgl_layer(0);

    self.glyph_origin_x = queue.offset_x;
    self.glyph_origin_y = queue.offset_y;
    setupViewport(self, queue.offset_x, queue.offset_y, queue.viewport_width, queue.viewport_height);

    if (!self.logged_first_draw) {
        std.log.info("ft_renderer first draw: screen={d:.0}x{d:.0} cell={d:.1}x{d:.1}", .{
            queue.viewport_width, queue.viewport_height, self.cell_w, self.cell_h,
        });
    }

    if (!ensureRunBufferCapacity(self, queue.row_count, queue.col_count)) return;
    const run_buf = self.run_buf;
    resetQueueState(self);

    var hash_skip_bits: HashSkipBits = @splat(0);

    const t_pass1_start = if (queue.debug_timing) io.nanoTimestamp() else 0;
    queueBackgroundAndRasterPass(self, runtime, &queue, queue.viewport_width, queue.viewport_height, &hash_skip_bits, run_buf);
    if (queue.overlay_fn) |overlay| overlay(queue.overlay_context, self, queue.viewport_width, queue.viewport_height);

    if (self.atlas_dirty) {
        self.flushAtlas();
        self.last_atlas_flushed = true;
    }
    const t_pass2_start = if (queue.debug_timing) io.nanoTimestamp() else 0;
    var pass2_glyph_ns: i128 = 0;
    var pass2_decoration_ns: i128 = 0;

    const pass2_stats = queueGlyphPass(self, runtime, &queue, &hash_skip_bits, run_buf);
    pass2_glyph_ns = pass2_stats.glyph_ns;
    pass2_decoration_ns = pass2_stats.decoration_ns;

    if (!self.logged_first_draw) self.logged_first_draw = true;
    if (self.frame_count <= 3) {
        std.log.info("ft_renderer queueTerminal done: frame={d} glyph_verts={d} rows_rendered={d} bg_rects={d}", .{
            self.frame_count, self.glyph_verts_count, self.last_rows_rendered, self.last_bg_rects,
        });
    }
    const t_pass2_end = if (queue.debug_timing) io.nanoTimestamp() else 0;

    if (queue.debug_timing) {
        self.last_pass1_ns = t_pass2_start - t_pass1_start;
        self.last_pass2_ns = t_pass2_end - t_pass2_start;
    }

    self.last_pass2_glyph_ns = pass2_glyph_ns;
    self.last_pass2_decoration_ns = pass2_decoration_ns;
    c.sgl_load_default_pipeline();
}

// ── Pass management ───────────────────────────────────────────────────────────

pub fn setupViewport(self: *FtRenderer, offset_x: f32, offset_y: f32, pane_w: f32, pane_h: f32) void {
    c.sgl_defaults();
    c.sgl_load_pipeline(self.solid_pip);
    c.sgl_viewport(
        @as(c_int, @intFromFloat(offset_x)),
        @as(c_int, @intFromFloat(offset_y)),
        @as(c_int, @intFromFloat(pane_w)),
        @as(c_int, @intFromFloat(pane_h)),
        true,
    );
    c.sgl_scissor_rect(
        @as(c_int, @intFromFloat(offset_x)),
        @as(c_int, @intFromFloat(offset_y)),
        @as(c_int, @intFromFloat(pane_w)),
        @as(c_int, @intFromFloat(pane_h)),
        true,
    );
    c.sgl_matrix_mode_projection();
    c.sgl_load_identity();
    c.sgl_ortho(0.0, pane_w, pane_h, 0.0, -1.0, 1.0);
}

pub fn ensureRunBufferCapacity(self: *FtRenderer, row_count: usize, col_count: usize) bool {
    if (row_count != self.run_buf_rows or col_count != self.run_buf_cols) {
        const run_buf_needed = @max(@as(usize, 1), row_count * col_count * 4);
        if (run_buf_needed > self.run_buf.len) {
            if (self.run_buf.len > 0) self.allocator.free(self.run_buf);
            self.run_buf = self.allocator.alloc(u8, run_buf_needed) catch return false;
        }
        self.run_buf_rows = row_count;
        self.run_buf_cols = col_count;
    }
    return true;
}

pub fn resetQueueState(self: *FtRenderer) void {
    self.prepared_glyphs.clearRetainingCapacity();
    self.shaped_runs.clearRetainingCapacity();
    self.shaped_run_read_idx = 0;
    self.styleCacheReset();
}

// ── Pass 1: Background & Raster ───────────────────────────────────────────────

pub fn queueBackgroundAndRasterPass(
    self: *FtRenderer,
    runtime: *ghostty.Runtime,
    queue: *const QueueContext,
    pane_w: f32,
    pane_h: f32,
    hash_skip_bits: *HashSkipBits,
    run_buf: []u8,
) void {
    if (!queue.helpersReady()) return;
    if (!runtime.populateRowIterator(queue.render_state, queue.row_iterator)) return;

    var row_y: usize = 0;
    var quads_open = false;
    // Translucent targets are already cleared to transparent.
    if (queue.force_full and !queue.translucent_bg) {
        // Default background sits behind every image layer. Explicit cell
        // backgrounds remain on layer 0, above below-background images.
        c.sgl_layer(-3);
        c.sgl_begin_quads();
        c.sgl_c4b(queue.colors.default_bg.r, queue.colors.default_bg.g, queue.colors.default_bg.b, 255);
        c.sgl_v2f(0.0, 0.0);
        c.sgl_v2f(pane_w, 0.0);
        c.sgl_v2f(pane_w, pane_h);
        c.sgl_v2f(0.0, pane_h);
        c.sgl_end();
        c.sgl_layer(0);
    }
    while (runtime.nextRow(queue.row_iterator.*)) : (row_y += 1) {
        if (!queue.force_full and !queue.rowNeedsRedraw(row_y) and !runtime.rowDirty(queue.row_iterator.*) and row_y != queue.prev_cursor_row and row_y != queue.cursor_row) continue;
        if (shouldSkipRowByHash(self, runtime, queue, row_y, hash_skip_bits)) continue;

        const row = makeRowRenderInfo(self, queue, row_y);
        queueBackgroundAndRasterRow(self, runtime, queue, row, pane_w, &quads_open, run_buf);
    }
    if (quads_open) c.sgl_end();
}

pub fn queueBackgroundAndRasterRow(
    self: *FtRenderer,
    runtime: *ghostty.Runtime,
    queue: *const QueueContext,
    row: RowRenderInfo,
    pane_w: f32,
    quads_open: *bool,
    run_buf: []u8,
) void {
    if (!queue.helpersReady()) return;
    if (!runtime.populateRowCells(queue.row_iterator.*, queue.row_cells)) return;

    if (!queue.force_full) {
        if (!quads_open.*) {
            c.sgl_begin_quads();
            quads_open.* = true;
        }
        // The default pipeline does not blend, so a transparent quad erases
        // the row's previous pixels.
        if (queue.translucent_bg)
            c.sgl_c4b(0, 0, 0, 0)
        else
            c.sgl_c4b(queue.colors.default_bg.r, queue.colors.default_bg.g, queue.colors.default_bg.b, 255);
        c.sgl_v2f(0.0, row.py);
        c.sgl_v2f(pane_w, row.py);
        c.sgl_v2f(pane_w, row.py + self.cell_h);
        c.sgl_v2f(0.0, row.py + self.cell_h);
    }

    var col_x: usize = 0;
    var col_px = self.padding_x;
    var run = GlyphRunState{ .fg = queue.colors.default_fg };
    const has_selection = row.selection != null;
    var last_style_id: u16 = 0;
    var last_style_selected = false;
    var last_style_valid = false;
    var last_style_info: CachedStyleInfo = undefined;
    var background_run_color: ?ghostty.ColorRgb = null;
    var background_run_alpha: u8 = 255;
    var background_run_start = col_px;
    while (runtime.nextCell(queue.row_cells.*)) : ({
        col_x += 1;
        col_px += self.cell_w;
    }) {
        self.last_cells_visited += 1;
        const raw_cell = runtime.cellRaw(queue.row_cells.*);
        const content_tag = runtime.cellContentTagRaw(raw_cell);
        const style_id = runtime.cellStyleIdRaw(raw_cell);
        const is_selected = has_selection and isSelectedCell(row.selection, col_x);
        const cached_style = if (style_id != 0) blk: {
            if (last_style_valid and last_style_id == style_id and last_style_selected == is_selected) {
                break :blk &last_style_info;
            }
            const info = self.resolveCachedStyle(runtime, queue.row_cells.*, row.row_y, style_id, is_selected, queue.colors.default_fg, queue.colors.default_bg, queue.colors.selection_fg, queue.colors.palette) orelse break :blk null;
            last_style_info = info.*;
            last_style_id = style_id;
            last_style_selected = is_selected;
            last_style_valid = true;
            break :blk &last_style_info;
        } else null;
        const has_search_highlight = (if (queue.search_cell_fn) |callback|
            callback(queue.search_highlight_context, row.row_y, col_x) != null
        else
            false) or (if (row.search_highlight) |highlight|
            col_x >= highlight.start_col and col_x < highlight.end_col
        else
            false);
        const has_cursor = if (row.cursor_col) |cursor_col| col_x == cursor_col else false;
        const has_block_cursor = has_cursor and queue.cursor_block;
        const style_needs_background = if (style_id != 0)
            if (cached_style) |style|
                style.has_non_default_bg or style.renders_background_without_text
            else
                true
        else
            false;
        const needs_background = if (is_selected or has_search_highlight or has_cursor)
            true
        else if (content_tag == .bg_color_palette or content_tag == .bg_color_rgb)
            true
        else if (style_needs_background)
            true
        else
            false;
        const background = if (needs_background)
            resolveCellBackground(self, runtime, queue, row, content_tag, style_id, cached_style, is_selected, col_px, col_x)
        else
            null;
        if (background) |bg| {
            const fade_powerline = powerlineCell(self, runtime, queue, row, raw_cell, is_selected, col_x);
            const alpha: u8 = if (is_selected or has_search_highlight or fade_powerline) 255 else queue.cell_bg_alpha;
            if (background_run_color == null or !colorsEqual(background_run_color.?, bg) or background_run_alpha != alpha) {
                flushBackgroundRun(self, &background_run_color, background_run_alpha, background_run_start, col_px, row.py, quads_open);
                background_run_color = bg;
                background_run_alpha = alpha;
                background_run_start = col_px;
            }
        } else {
            flushBackgroundRun(self, &background_run_color, background_run_alpha, background_run_start, col_px, row.py, quads_open);
        }

        if (queue.cursor_block and !is_selected and !has_search_highlight) {
            if (row.cursor_col) |cursor_col| {
                const last_col = cursor_col + @as(usize, @intFromBool(row.cursor_wide));
                if (col_x >= cursor_col and col_x <= last_col) {
                    flushBackgroundRun(self, &background_run_color, background_run_alpha, background_run_start, col_px + self.cell_w, row.py, quads_open);
                    openQuadBatch(self, quads_open);
                    const color = if (queue.cursor_fg_explicit) queue.colors.cursor_bg else runtime.cellForeground(queue.row_cells.*) orelse queue.colors.cursor_bg;
                    emitBlockCursor(col_px, row.py, self.cell_w, self.cell_h, color, 0, queue.cursor_rounded, col_x == cursor_col, col_x == last_col);
                }
            }
        }

        switch (content_tag) {
            .codepoint => {
                const cp = runtime.cellCodepointRaw(raw_cell);
                if (cp == 0) {
                    flushQueuedRun(self, .raster, run_buf, &run, row.py);
                    continue;
                }
                const cursor_fg = if (has_block_cursor and !queue.cursor_fg_explicit)
                    runtime.cellBackground(queue.row_cells.*) orelse queue.colors.cursor_fg
                else
                    queue.colors.cursor_fg;
                const text_style = if (style_id == 0)
                    CellTextStyle{
                        .face_idx = 0,
                        .fg = if (is_selected)
                            queue.colors.selection_fg
                        else if (has_block_cursor)
                            cursor_fg
                        else
                            queue.colors.default_fg,
                    }
                else if (cached_style) |info|
                    CellTextStyle{
                        .face_idx = info.face_idx,
                        .fg = if (has_block_cursor) cursor_fg else info.fg,
                        .needs_decorations = info.needs_decorations,
                    }
                else {
                    flushQueuedRun(self, .raster, run_buf, &run, row.py);
                    continue;
                };
                const glyph_utf8 = encodeCodepointUtf8(self, cp);
                if (glyph_utf8.len == 0) {
                    flushQueuedRun(self, .raster, run_buf, &run, row.py);
                    continue;
                }
                if (!self.ligatures or !isLigatureCodepoint(cp)) {
                    flushQueuedRun(self, .raster, run_buf, &run, row.py);
                    if (isSynthesizedTerminalCodepoint(cp)) {
                        continue;
                    }
                    if (self.directGlyph(cp, text_style.face_idx) == null) {
                        if (self.prepareGlyphs(glyph_utf8, text_style.face_idx, .terminal)) |prepared| {
                            self.recordShapedRun(glyph_utf8, text_style.face_idx, prepared.start, prepared.glyphs.len);
                        }
                    }
                    continue;
                }
                appendQueuedRun(self, .raster, run_buf, glyph_utf8, col_x, text_style.face_idx, text_style.fg, &run, row.py);
            },
            .codepoint_grapheme => {
                var cps: [16]u32 = @splat(0);
                const grapheme_len = @min(runtime.cellGraphemeLen(queue.row_cells.*), cps.len);
                const glyph_utf8 = encodeCurrentCellGraphemeUtf8(self, runtime, queue.row_cells.*, &cps) orelse {
                    flushQueuedRun(self, .raster, run_buf, &run, row.py);
                    continue;
                };
                const cursor_fg = if (has_block_cursor and !queue.cursor_fg_explicit)
                    runtime.cellBackground(queue.row_cells.*) orelse queue.colors.cursor_fg
                else
                    queue.colors.cursor_fg;
                const text_style = if (style_id == 0)
                    CellTextStyle{
                        .face_idx = 0,
                        .fg = if (is_selected)
                            queue.colors.selection_fg
                        else if (has_block_cursor)
                            cursor_fg
                        else
                            queue.colors.default_fg,
                    }
                else if (cached_style) |info|
                    CellTextStyle{
                        .face_idx = info.face_idx,
                        .fg = if (has_block_cursor) cursor_fg else info.fg,
                        .needs_decorations = info.needs_decorations,
                    }
                else {
                    flushQueuedRun(self, .raster, run_buf, &run, row.py);
                    continue;
                };
                if (!self.ligatures or !isLigatureCandidate(cps[0..grapheme_len])) {
                    flushQueuedRun(self, .raster, run_buf, &run, row.py);
                    if (firstRenderableCodepoint(glyph_utf8)) |cp| {
                        if (isSynthesizedTerminalCodepoint(cp)) continue;
                    }
                    if (self.prepareGlyphs(glyph_utf8, text_style.face_idx, .terminal)) |prepared| {
                        self.recordShapedRun(glyph_utf8, text_style.face_idx, prepared.start, prepared.glyphs.len);
                    }
                    continue;
                }
                appendQueuedRun(self, .raster, run_buf, glyph_utf8, col_x, text_style.face_idx, text_style.fg, &run, row.py);
            },
            else => flushQueuedRun(self, .raster, run_buf, &run, row.py),
        }
    }
    flushBackgroundRun(self, &background_run_color, background_run_alpha, background_run_start, col_px, row.py, quads_open);
    flushQueuedRun(self, .raster, run_buf, &run, row.py);
}

// ── Pass 2: Glyph draw pass ───────────────────────────────────────────────────

pub fn queueGlyphPass(
    self: *FtRenderer,
    runtime: *ghostty.Runtime,
    queue: *const QueueContext,
    hash_skip_bits: *const HashSkipBits,
    run_buf: []u8,
) Pass2Stats {
    var stats = Pass2Stats{};
    if (!queue.helpersReady()) return stats;
    if (!runtime.populateRowIterator(queue.render_state, queue.row_iterator)) return stats;

    c.sgl_load_pipeline(self.solid_pip);
    var row_y: usize = 0;
    while (runtime.nextRow(queue.row_iterator.*)) : (row_y += 1) {
        const overlay_row = if (queue.overlay_row_fn) |callback| callback(queue.overlay_context, row_y) else false;
        const row_is_dirty = queue.force_full or queue.rowNeedsRedraw(row_y) or runtime.rowDirty(queue.row_iterator.*) or row_y == queue.prev_cursor_row or row_y == queue.cursor_row or overlay_row;
        if (!row_is_dirty) {
            self.last_rows_skipped += 1;
            continue;
        }
        if (skipSetGet(hash_skip_bits, row_y) and row_y != queue.prev_cursor_row and row_y != queue.cursor_row) {
            self.last_rows_skipped += 1;
            continue;
        }

        self.last_rows_rendered += 1;
        if (!runtime.populateRowCells(queue.row_iterator.*, queue.row_cells)) {
            if (!queue.force_full) runtime.clearRowDirty(queue.row_iterator.*);
            continue;
        }

        const row = makeRowRenderInfo(self, queue, row_y);
        queueGlyphRow(self, runtime, queue, row, run_buf, &stats);
        queueCursorShapeRow(self, queue, row, run_buf);
        if (!queue.force_full) runtime.clearRowDirty(queue.row_iterator.*);
    }

    return stats;
}

pub fn queueGlyphRow(
    self: *FtRenderer,
    runtime: *ghostty.Runtime,
    queue: *const QueueContext,
    row: RowRenderInfo,
    run_buf: []u8,
    stats: *Pass2Stats,
) void {
    const row_glyph_start_ns = if (queue.debug_timing) io.nanoTimestamp() else 0;
    var row_needs_decorations = if (queue.hovered_hyperlink) |hovered| hovered.row == row.row_y else false;
    var col_x: usize = 0;
    var col_px = self.padding_x;
    var run = GlyphRunState{ .fg = queue.colors.default_fg };
    const has_selection = row.selection != null;
    var last_style_id: u16 = 0;
    var last_style_selected = false;
    var last_style_valid = false;
    var last_style_info: CachedStyleInfo = undefined;
    while (runtime.nextCell(queue.row_cells.*)) : ({
        col_x += 1;
        col_px += self.cell_w;
    }) {
        const raw_cell = runtime.cellRaw(queue.row_cells.*);
        const content_tag = runtime.cellContentTagRaw(raw_cell);
        const style_id = runtime.cellStyleIdRaw(raw_cell);
        const is_selected = has_selection and isSelectedCell(row.selection, col_x);
        const cached_style = if (style_id != 0) blk: {
            if (last_style_valid and last_style_id == style_id and last_style_selected == is_selected) {
                break :blk &last_style_info;
            }
            const info = self.resolveCachedStyle(runtime, queue.row_cells.*, row.row_y, style_id, is_selected, queue.colors.default_fg, queue.colors.default_bg, queue.colors.selection_fg, queue.colors.palette) orelse break :blk null;
            last_style_info = info.*;
            last_style_id = style_id;
            last_style_selected = is_selected;
            last_style_valid = true;
            break :blk &last_style_info;
        } else null;
        const has_cursor = if (row.cursor_col) |cursor_col| col_x == cursor_col else false;
        const has_block_cursor = has_cursor and queue.cursor_block;

        if (powerlineCell(self, runtime, queue, row, raw_cell, is_selected, col_x)) {
            // Fade the foreground and its cell background together after glyph
            // drawing. Fading only the glyph would double-blend coloured joins.
            c.sgl_layer(2);
            c.sgl_load_pipeline(self.powerline_pip);
            c.sgl_disable_texture();
            c.sgl_begin_quads();
            c.sgl_c4b(0, 0, 0, queue.cell_bg_alpha);
            c.sgl_v2f(col_px, row.py);
            c.sgl_v2f(col_px + self.cell_w, row.py);
            c.sgl_v2f(col_px + self.cell_w, row.py + self.cell_h);
            c.sgl_v2f(col_px, row.py + self.cell_h);
            c.sgl_end();
            c.sgl_layer(0);
            c.sgl_load_pipeline(self.solid_pip);
        }

        if (queue.overlay_label_fn) |callback| {
            if (callback(queue.overlay_context, row.row_y, col_x)) |label_ch| {
                flushQueuedRun(self, .draw, run_buf, &run, row.py);
                self.last_glyph_runs += 1;
                const fg = ghostty.ColorRgb{ .r = 255, .g = 255, .b = 255 };
                const direct = self.drawDirectGlyph(col_px, row.py, label_ch, 0, fg, row.py, row.py + self.cell_h);
                if (!direct) {
                    const text = [1]u8{label_ch};
                    self.batchGlyphs(col_px, row.py, &text, 0, fg, .terminal, row.py, row.py + self.cell_h);
                }
                continue;
            }
        }

        switch (content_tag) {
            .codepoint => {
                const cp = runtime.cellCodepointRaw(raw_cell);
                if (cp == 0) {
                    flushQueuedRun(self, .draw, run_buf, &run, row.py);
                    continue;
                }
                const cursor_fg = if (has_block_cursor and !queue.cursor_fg_explicit)
                    runtime.cellBackground(queue.row_cells.*) orelse queue.colors.cursor_fg
                else
                    queue.colors.cursor_fg;
                const text_style = if (style_id == 0)
                    CellTextStyle{
                        .face_idx = 0,
                        .fg = if (is_selected)
                            queue.colors.selection_fg
                        else if (has_block_cursor)
                            cursor_fg
                        else
                            queue.colors.default_fg,
                    }
                else if (cached_style) |info|
                    CellTextStyle{
                        .face_idx = info.face_idx,
                        .fg = if (has_block_cursor) cursor_fg else info.fg,
                        .needs_decorations = info.needs_decorations,
                    }
                else {
                    flushQueuedRun(self, .draw, run_buf, &run, row.py);
                    continue;
                };
                if (text_style.needs_decorations) row_needs_decorations = true;
                if (!self.ligatures or !isLigatureCodepoint(cp)) {
                    flushQueuedRun(self, .draw, run_buf, &run, row.py);
                    self.last_glyph_runs += 1;
                    if (self.drawSynthesizedBoxGlyph(col_px, row.py, cp, text_style.fg, row.py, row.py + self.cell_h)) {
                        continue;
                    }
                    if (drawSynthesizedTerminalCodepoint(col_px, row.py, self.cell_w, self.cell_h, cp, text_style.fg)) {
                        continue;
                    }
                    if (!self.drawDirectGlyph(col_px, row.py, cp, text_style.face_idx, text_style.fg, row.py, row.py + self.cell_h)) {
                        const glyph_utf8 = encodeCodepointUtf8(self, cp);
                        if (glyph_utf8.len == 0) continue;
                        if (self.consumeShapedRun(glyph_utf8, text_style.face_idx)) |prepared| {
                            self.batchPreparedGlyphs(col_px, row.py, prepared, text_style.fg, row.py, row.py + self.cell_h);
                        } else {
                            self.batchGlyphs(col_px, row.py, glyph_utf8, text_style.face_idx, text_style.fg, .terminal, row.py, row.py + self.cell_h);
                        }
                    }
                    continue;
                }
                appendQueuedRun(self, .draw, run_buf, encodeCodepointUtf8(self, cp), col_x, text_style.face_idx, text_style.fg, &run, row.py);
            },
            .codepoint_grapheme => {
                var cps: [16]u32 = @splat(0);
                const grapheme_len = @min(runtime.cellGraphemeLen(queue.row_cells.*), cps.len);
                const glyph_utf8 = encodeCurrentCellGraphemeUtf8(self, runtime, queue.row_cells.*, &cps) orelse {
                    flushQueuedRun(self, .draw, run_buf, &run, row.py);
                    continue;
                };
                const cursor_fg = if (has_block_cursor and !queue.cursor_fg_explicit)
                    runtime.cellBackground(queue.row_cells.*) orelse queue.colors.cursor_fg
                else
                    queue.colors.cursor_fg;
                const text_style = if (style_id == 0)
                    CellTextStyle{
                        .face_idx = 0,
                        .fg = if (is_selected)
                            queue.colors.selection_fg
                        else if (has_block_cursor)
                            cursor_fg
                        else
                            queue.colors.default_fg,
                    }
                else if (cached_style) |info|
                    CellTextStyle{
                        .face_idx = info.face_idx,
                        .fg = if (has_block_cursor) cursor_fg else info.fg,
                        .needs_decorations = info.needs_decorations,
                    }
                else {
                    flushQueuedRun(self, .draw, run_buf, &run, row.py);
                    continue;
                };
                if (text_style.needs_decorations) row_needs_decorations = true;
                if (!self.ligatures or !isLigatureCandidate(cps[0..grapheme_len])) {
                    flushQueuedRun(self, .draw, run_buf, &run, row.py);
                    const px = columnPixelX(self, col_x, queue.col_count);
                    self.last_glyph_runs += 1;
                    if (self.drawSynthesizedBoxUtf8(px, row.py, glyph_utf8, text_style.fg, row.py, row.py + self.cell_h)) {
                        continue;
                    }
                    if (drawSynthesizedTerminalUtf8(px, row.py, self.cell_w, self.cell_h, glyph_utf8, text_style.fg)) {
                        continue;
                    }
                    if (self.consumeShapedRun(glyph_utf8, text_style.face_idx)) |prepared| {
                        self.batchPreparedGlyphs(px, row.py, prepared, text_style.fg, row.py, row.py + self.cell_h);
                    } else {
                        self.batchGlyphs(px, row.py, glyph_utf8, text_style.face_idx, text_style.fg, .terminal, row.py, row.py + self.cell_h);
                    }
                    continue;
                }
                appendQueuedRun(self, .draw, run_buf, glyph_utf8, col_x, text_style.face_idx, text_style.fg, &run, row.py);
            },
            else => flushQueuedRun(self, .draw, run_buf, &run, row.py),
        }
    }
    flushQueuedRun(self, .draw, run_buf, &run, row.py);
    if (queue.debug_timing) stats.glyph_ns += io.nanoTimestamp() - row_glyph_start_ns;

    const row_decoration_start_ns = if (queue.debug_timing) io.nanoTimestamp() else 0;
    if (row_needs_decorations) drawRowDecorations(self, runtime, queue, row);
    if (queue.debug_timing) stats.decoration_ns += io.nanoTimestamp() - row_decoration_start_ns;
}

pub fn queueCursorShapeRow(self: *FtRenderer, queue: *const QueueContext, row: RowRenderInfo, run_buf: []u8) void {
    _ = run_buf;
    const cursor_style = queue.cursor_style orelse return;
    if (cursor_style == .block) return;
    const cursor_col = row.cursor_col orelse return;

    const cursor_width = if (row.cursor_wide and cursor_style != .bar) self.cell_w * 2.0 else self.cell_w;
    const px = columnPixelX(self, cursor_col, queue.col_count);
    c.sgl_disable_texture();
    c.sgl_load_pipeline(if (cursor_style == .bar and queue.cursor_rounded) self.atlas_pip else self.solid_pip);
    drawCursor(px, row.py, cursor_width, self.cell_h, queue.colors.cursor_bg, cursor_style, queue);
}

// ── Decoration helpers ────────────────────────────────────────────────────────

pub fn drawRowDecorations(
    self: *FtRenderer,
    runtime: *ghostty.Runtime,
    queue: *const QueueContext,
    row: RowRenderInfo,
) void {
    if (!queue.helpersReady()) return;
    if (!runtime.populateRowCells(queue.row_iterator.*, queue.row_cells)) return;

    var dec_col_x: usize = 0;
    var dec_px = self.padding_x;
    var dec_quads_open = false;
    var last_style_id: u16 = 0;
    var last_style_selected = false;
    var last_style_valid = false;
    var last_style_info: CachedStyleInfo = undefined;
    while (runtime.nextCell(queue.row_cells.*)) : ({
        dec_col_x += 1;
        dec_px += self.cell_w;
    }) {
        const raw_cell = runtime.cellRaw(queue.row_cells.*);
        const hovered_link_visual = if (queue.hovered_hyperlink) |hovered|
            hovered.row == row.row_y and dec_col_x >= hovered.start_col and dec_col_x < hovered.end_col
        else
            false;
        const style_id = runtime.cellStyleIdRaw(raw_cell);
        if (style_id == 0 and !hovered_link_visual) continue;

        const is_selected = isSelectedCell(row.selection, dec_col_x);
        const cached_style = if (style_id != 0) blk: {
            if (last_style_valid and last_style_id == style_id and last_style_selected == is_selected) {
                break :blk &last_style_info;
            }
            const info = self.resolveCachedStyle(runtime, queue.row_cells.*, row.row_y, style_id, is_selected, queue.colors.default_fg, queue.colors.default_bg, queue.colors.selection_fg, queue.colors.palette) orelse break :blk null;
            last_style_info = info.*;
            last_style_id = style_id;
            last_style_selected = is_selected;
            last_style_valid = true;
            break :blk &last_style_info;
        } else null;
        if (style_id != 0 and cached_style == null) continue;

        const underline = if (cached_style) |info| info.underline else 0;
        const strikethrough = if (cached_style) |info| info.strikethrough else false;
        const overline = if (cached_style) |info| info.overline else false;
        if (underline == 0 and !strikethrough and !overline and !hovered_link_visual) continue;

        if (!dec_quads_open) {
            c.sgl_load_pipeline(self.solid_pip);
            c.sgl_begin_quads();
            dec_quads_open = true;
        }

        const dec_fg = if (cached_style) |info| info.fg else queue.colors.selection_fg;
        const dec_color = ghostty.resolveStyleColor(
            if (cached_style) |info| info.underline_color else .{ .tag = .none, .value = .{ ._padding = 0 } },
            dec_fg,
            queue.colors.palette,
        );
        const effective_underline: i32 = if (hovered_link_visual and underline == 0) 1 else underline;
        emitUnderlineDecoration(self, dec_px, row.py, effective_underline, dec_color.r, dec_color.g, dec_color.b);

        if (strikethrough) {
            const thickness: f32 = 1.0;
            const st_y = row.py + self.cell_h * 0.5 - 0.5;
            emitRect(dec_px, st_y, self.cell_w, thickness, dec_fg.r, dec_fg.g, dec_fg.b, 255);
        }

        if (overline) {
            emitRect(dec_px, row.py, self.cell_w, 1.0, dec_fg.r, dec_fg.g, dec_fg.b, 255);
        }
    }
    if (dec_quads_open) c.sgl_end();
}

pub fn emitUnderlineDecoration(self: *FtRenderer, x: f32, y: f32, underline: i32, r: u8, g: u8, b: u8) void {
    const thickness: f32 = 1.0;
    const ul_y = y + self.cell_h - thickness - 1.0;
    switch (underline) {
        0 => {},
        1 => emitRect(x, ul_y, self.cell_w, thickness, r, g, b, 255),
        2 => {
            emitRect(x, ul_y - 2.0, self.cell_w, thickness, r, g, b, 255);
            emitRect(x, ul_y, self.cell_w, thickness, r, g, b, 255);
        },
        3 => {
            const n_segs: usize = 8;
            const seg_w = self.cell_w / @as(f32, @floatFromInt(n_segs));
            const amp: f32 = 1.0;
            const base_y = ul_y + amp;
            var seg: usize = 0;
            while (seg < n_segs) : (seg += 1) {
                const t = @as(f32, @floatFromInt(seg)) / @as(f32, @floatFromInt(n_segs));
                const t1 = @as(f32, @floatFromInt(seg + 1)) / @as(f32, @floatFromInt(n_segs));
                const sx0 = x + t * self.cell_w;
                const sy0 = base_y - amp * @sin(t * std.math.tau);
                const sy1 = base_y - amp * @sin(t1 * std.math.tau);
                const seg_h = @abs(sy1 - sy0) + thickness;
                const seg_y = @min(sy0, sy1);
                emitRect(sx0, seg_y, seg_w, seg_h, r, g, b, 255);
            }
        },
        4 => {
            var dot_x = x;
            const dot_w: f32 = 1.0;
            const gap: f32 = 2.0;
            while (dot_x + dot_w <= x + self.cell_w) : (dot_x += dot_w + gap) {
                emitRect(dot_x, ul_y, dot_w, thickness, r, g, b, 255);
            }
        },
        5 => {
            var dash_x = x;
            const dash_w: f32 = 4.0;
            const dash_gap: f32 = 2.0;
            while (dash_x + dash_w <= x + self.cell_w) : (dash_x += dash_w + dash_gap) {
                emitRect(dash_x, ul_y, dash_w, thickness, r, g, b, 255);
            }
        },
        else => emitRect(x, ul_y, self.cell_w, thickness, r, g, b, 255),
    }
}

// ── Row hashing / skip ────────────────────────────────────────────────────────

pub fn shouldSkipRowByHash(
    self: *FtRenderer,
    runtime: *ghostty.Runtime,
    queue: *const QueueContext,
    row_y: usize,
    hash_skip_bits: *HashSkipBits,
) bool {
    _ = self;
    if (queue.overlay_row_fn) |callback| {
        if (callback(queue.overlay_context, row_y)) return false;
    }
    if (!queue.useRowMap() or row_y == queue.cursor_row or row_y == queue.prev_cursor_row) return false;

    const row_raw = runtime.rowId(queue.row_iterator.*);
    if (row_raw == 0) return false;

    const keys = queue.row_map_keys.?;
    const vals = queue.row_map_vals.?;
    const slot = rowMapProbe(keys, row_raw);
    if (runtime.rowHashCells(queue.row_iterator.*, queue.row_cells)) |new_hash| {
        if (!queue.rowNeedsRedraw(row_y) and queue.row_map_skip and new_hash != 0 and keys[slot] == row_raw and vals[slot] == new_hash) {
            skipSetSet(hash_skip_bits, row_y);
            return true;
        }
        keys[slot] = row_raw;
        vals[slot] = new_hash;
    }
    return false;
}

// ── Cell-level helpers ────────────────────────────────────────────────────────

pub fn resolveCellBackground(
    self: *FtRenderer,
    runtime: *ghostty.Runtime,
    queue: *const QueueContext,
    row: RowRenderInfo,
    content_tag: ghostty.CellContentTag,
    style_id: u16,
    cached_style: ?*const CachedStyleInfo,
    is_selected: bool,
    col_px: f32,
    col_x: usize,
) ?ghostty.ColorRgb {
    const is_bg_tag = content_tag == .bg_color_palette or content_tag == .bg_color_rgb;
    if (is_selected) {
        return queue.colors.selection_bg;
    }

    if (queue.search_cell_fn) |callback| {
        if (callback(queue.search_highlight_context, row.row_y, col_x)) |active| {
            return if (active) queue.colors.search_active_bg else queue.colors.search_bg;
        }
    }

    if (row.search_highlight) |highlight| {
        if (highlight.start_col <= highlight.end_col and col_px >= self.padding_x + @as(f32, @floatFromInt(highlight.start_col)) * self.cell_w and col_px < self.padding_x + @as(f32, @floatFromInt(highlight.end_col)) * self.cell_w) {
            return if (highlight.active) queue.colors.search_active_bg else queue.colors.search_bg;
        }
    }

    if (!is_bg_tag and style_id == 0) return null;
    const bg: ghostty.ColorRgb = if (!is_bg_tag and style_id != 0)
        if (cached_style) |style|
            style.bg
        else if (self.resolveCachedStyle(runtime, queue.row_cells.*, row.row_y, style_id, is_selected, queue.colors.default_fg, queue.colors.default_bg, queue.colors.selection_fg, queue.colors.palette)) |style|
            style.bg
        else
            runtime.cellBackground(queue.row_cells.*) orelse queue.colors.default_bg
    else
        runtime.cellBackground(queue.row_cells.*) orelse queue.colors.default_bg;
    if (colorsEqual(bg, queue.colors.default_bg)) return null;

    return bg;
}

fn powerlineCell(self: *FtRenderer, runtime: *ghostty.Runtime, queue: *const QueueContext, row: RowRenderInfo, raw_cell: u64, selected: bool, col: usize) bool {
    if (self.powerline_pip.id == 0) return false;
    if (!runtime.cellHasTextRaw(raw_cell)) return false;
    const policy = queue.powerline orelse return false;
    if (!policy.fades(runtime.cellCodepointRaw(raw_cell), queue.cell_bg_alpha, false)) return false;
    const highlighted = (if (queue.search_cell_fn) |callback|
        callback(queue.search_highlight_context, row.row_y, col) != null
    else
        false) or (if (row.search_highlight) |highlight|
        col >= highlight.start_col and col < highlight.end_col
    else
        false);
    const cursor = if (row.cursor_col) |cursor_col|
        col >= cursor_col and col < cursor_col + @as(usize, if (row.cursor_wide) 2 else 1)
    else
        false;
    const overlay = if (queue.overlay_row_fn) |callback| callback(queue.overlay_context, row.row_y) else false;
    return !selected and !highlighted and !cursor and !overlay;
}

inline fn premultiply(channel: u8, alpha: u8) u8 {
    return @intCast((@as(u16, channel) * alpha + 127) / 255);
}

pub fn flushBackgroundRun(
    self: *FtRenderer,
    color: *?ghostty.ColorRgb,
    alpha: u8,
    start_x: f32,
    end_x: f32,
    py: f32,
    quads_open: *bool,
) void {
    const bg = color.* orelse return;
    self.last_bg_rects += 1;
    openQuadBatch(self, quads_open);
    // The pane target is premultiplied and this pipeline writes without
    // blending, so a translucent run replaces the row's previous pixels.
    c.sgl_c4b(premultiply(bg.r, alpha), premultiply(bg.g, alpha), premultiply(bg.b, alpha), alpha);
    c.sgl_v2f(start_x, py);
    c.sgl_v2f(end_x, py);
    c.sgl_v2f(end_x, py + self.cell_h);
    c.sgl_v2f(start_x, py + self.cell_h);
    color.* = null;
}

pub inline fn resolveCellTextStyle(
    self: *FtRenderer,
    runtime: *ghostty.Runtime,
    queue: *const QueueContext,
    row: usize,
    style_id: u16,
    is_selected: bool,
) ?CellTextStyle {
    if (style_id == 0) {
        return .{
            .face_idx = 0,
            .fg = if (is_selected) queue.colors.selection_fg else queue.colors.default_fg,
        };
    }

    var resolved = CellTextStyle{ .face_idx = 0, .fg = queue.colors.default_fg };
    {
        const info = self.resolveCachedStyle(runtime, queue.row_cells.*, row, style_id, is_selected, queue.colors.default_fg, queue.colors.default_bg, queue.colors.selection_fg, queue.colors.palette) orelse return null;
        resolved.face_idx = info.face_idx;
        resolved.fg = info.fg;
        resolved.needs_decorations = info.needs_decorations;
    }
    return resolved;
}

pub fn makeRowRenderInfo(self: *FtRenderer, queue: *const QueueContext, row_y: usize) RowRenderInfo {
    const row_y_px = @as(f32, @floatFromInt(row_y)) * self.cell_h;
    return .{
        .row_y = row_y,
        .py = self.padding_y + row_y_px,
        .selection = if (queue.selection_range) |range| rowSelectionBounds(range, row_y) else null,
        .search_highlight = if (queue.search_highlight_fn) |callback|
            callback(queue.search_highlight_context, row_y)
        else
            queue.search_highlight,
        .cursor_col = if (queue.cursor_col_fn) |callback|
            callback(queue.cursor_col_context, row_y)
        else if (row_y == queue.cursor_row)
            queue.cursor_col -| @intFromBool(queue.cursor_wide)
        else
            null,
        .cursor_wide = row_y == queue.cursor_row and queue.cursor_wide,
    };
}

pub fn encodeCodepointUtf8(self: *FtRenderer, cp: u32) []const u8 {
    const glyph_len: usize = encodeUtf8(cp, &self.glyph_buf) catch 0;
    return self.glyph_buf[0..glyph_len];
}

pub fn encodeCurrentCellGraphemeUtf8(self: *FtRenderer, runtime: *ghostty.Runtime, row_cells: ?*anyopaque, cps: *[16]u32) ?[]const u8 {
    const utf8_len = runtime.cellGraphemeUtf8Len(row_cells) orelse return null;
    if (utf8_len == 0) return null;
    if (self.grapheme_buf.len < utf8_len) {
        self.grapheme_buf = if (self.grapheme_buf.len == 0)
            self.allocator.alloc(u8, utf8_len) catch return null
        else
            self.allocator.realloc(self.grapheme_buf, utf8_len) catch return null;
    }
    const text = runtime.cellGraphemeUtf8Into(row_cells, self.grapheme_buf) orelse return null;

    cps.* = @splat(0);
    var view = std.unicode.Utf8View.init(text) catch return null;
    var iter = view.iterator();
    var i: usize = 0;
    while (i < cps.len) : (i += 1) {
        cps[i] = iter.nextCodepoint() orelse break;
    }
    if (cps[0] == 0) return null;
    return text;
}

// ── Run batching (ligature grouping) ──────────────────────────────────────────

pub inline fn appendQueuedRun(
    self: *FtRenderer,
    mode: GlyphRunMode,
    run_buf: []u8,
    utf8: []const u8,
    col_x: usize,
    face_idx: u8,
    fg: ghostty.ColorRgb,
    run: *GlyphRunState,
    py: f32,
) void {
    if (utf8.len == 0) {
        flushQueuedRun(self, mode, run_buf, run, py);
        return;
    }

    const next_len = run.len + utf8.len;
    const same_style = run.face_idx == face_idx and colorsEqual(run.fg, fg);
    if (run.len != 0 and same_style and next_len <= run_buf.len) {
        copyUtf8Inline(run_buf[run.len..next_len], utf8);
        run.len = next_len;
        return;
    }

    if (next_len > run_buf.len) flushQueuedRun(self, mode, run_buf, run, py);
    if (run.len > 0 and !same_style) {
        flushQueuedRun(self, mode, run_buf, run, py);
    }
    if (run.len == 0) {
        run.start_col = col_x;
        run.face_idx = face_idx;
        run.fg = fg;
    }
    copyUtf8Inline(run_buf[run.len .. run.len + utf8.len], utf8);
    run.len += utf8.len;
}

pub inline fn copyUtf8Inline(dst: []u8, src: []const u8) void {
    switch (src.len) {
        0 => {},
        1 => dst[0] = src[0],
        2 => {
            dst[0] = src[0];
            dst[1] = src[1];
        },
        3 => {
            dst[0] = src[0];
            dst[1] = src[1];
            dst[2] = src[2];
        },
        4 => {
            dst[0] = src[0];
            dst[1] = src[1];
            dst[2] = src[2];
            dst[3] = src[3];
        },
        else => fastmem.copy(u8, dst, src),
    }
}

pub inline fn flushQueuedRun(self: *FtRenderer, mode: GlyphRunMode, run_buf: []u8, run: *GlyphRunState, py: f32) void {
    switch (mode) {
        .raster => self.flushRasterRun(run_buf, &run.start_col, &run.len, run.face_idx, run.fg, py),
        .draw => self.flushDrawRun(run_buf, &run.start_col, &run.len, run.face_idx, run.fg, py),
    }
}

// ── Geometry helpers ──────────────────────────────────────────────────────────

pub fn columnPixelX(self: *FtRenderer, col_x: usize, col_count: usize) f32 {
    const col_x_px = if (builtin.os.tag == .linux and col_count > 0)
        @as(f32, @floatFromInt((col_count - 1) - col_x)) * self.cell_w
    else
        @as(f32, @floatFromInt(col_x)) * self.cell_w;
    return self.padding_x + col_x_px;
}

pub inline fn openQuadBatch(self: *FtRenderer, quads_open: *bool) void {
    _ = self;
    if (quads_open.*) return;
    c.sgl_begin_quads();
    quads_open.* = true;
}

pub inline fn isSelectedCell(row_selection: ?RowSelectionBounds, col_x: usize) bool {
    return if (row_selection) |selection_bounds|
        col_x >= selection_bounds.start_col and col_x <= selection_bounds.end_col
    else
        false;
}

pub inline fn skipSetSet(bits: *HashSkipBits, row: usize) void {
    if (row >= HASH_SKIP_MAX_ROWS) return;
    bits[row / 64] |= @as(u64, 1) << @intCast(row % 64);
}

pub inline fn skipSetGet(bits: *const HashSkipBits, row: usize) bool {
    if (row >= HASH_SKIP_MAX_ROWS) return false;
    return (bits[row / 64] >> @intCast(row % 64)) & 1 != 0;
}

pub fn rowMapProbe(keys: []ghostty.RowId, key: ghostty.RowId) usize {
    const cap = keys.len;
    const mask = cap - 1;
    var idx = @as(usize, @truncate(key ^ (key >> 64))) & mask;
    var i: usize = 0;
    while (i < cap) : (i += 1) {
        const existing = keys[idx];
        if (existing == 0 or existing == key) return idx;
        idx = (idx + 1) & mask;
    }
    return 0;
}

// ── Standalone helpers ────────────────────────────────────────────────────────

/// Emit a single filled rectangle quad into an already-open sgl_begin_quads batch.
/// Caller must have called sgl_begin_quads() before and sgl_end() after.
pub inline fn emitRect(x: f32, y: f32, w: f32, h: f32, r: u8, g: u8, b: u8, a: u8) void {
    const rf = @as(f32, @floatFromInt(r)) / 255.0;
    const gf = @as(f32, @floatFromInt(g)) / 255.0;
    const bf = @as(f32, @floatFromInt(b)) / 255.0;
    const af = @as(f32, @floatFromInt(a)) / 255.0;
    c.sgl_c4f(rf, gf, bf, af);
    c.sgl_v2f(x, y);
    c.sgl_v2f(x + w, y);
    c.sgl_v2f(x + w, y + h);
    c.sgl_v2f(x, y + h);
}

pub fn barThickness(w: f32, pixels: ?u8) f32 {
    return @min(w, if (pixels) |value| @as(f32, @floatFromInt(value)) else std.math.clamp(@floor(w * 0.16), 2, 3));
}

pub fn underlineThickness(h: f32, pixels: u8) f32 {
    return @min(h, @as(f32, @floatFromInt(pixels)));
}

/// Draw the cursor shape using a single sgl_begin_quads/sgl_end batch.
fn drawCursor(x: f32, y: f32, w: f32, h: f32, color: ghostty.ColorRgb, style: ghostty.CursorVisualStyle, queue: *const QueueContext) void {
    const rounded = queue.cursor_rounded;
    c.sgl_begin_quads();
    switch (style) {
        .block, .block_hollow => emitBlockCursor(x, y, w, h, color, if (style == .block_hollow) @floatFromInt(queue.cursor_hollow_thickness) else 0, rounded, true, true),
        .bar => {
            const bar_w = barThickness(w, queue.cursor_bar_thickness);
            if (rounded and h >= 2 * @ceil(bar_w * 0.5) and bar_w == @floor(bar_w)) {
                emitRoundedBar(x, y, bar_w, h, color);
            } else {
                emitRect(x, y, bar_w, h, color.r, color.g, color.b, 255);
            }
        },
        .underline => {
            const thickness = underlineThickness(h, queue.cursor_underline_thickness);
            emitRect(x, y + h - thickness, w, thickness, color.r, color.g, color.b, 255);
        },
    }
    c.sgl_end();
}

fn cursorCornerInset(radius: f32, y: f32) f32 {
    const dy = @max(0, radius - y);
    return radius - @sqrt(@max(0, radius * radius - dy * dy));
}

// A two-pixel-wide bar has no spare pixels for a hard-edged curve: use
// premultiplied coverage in its caps rather than dropping an entire pixel.
fn emitRoundedBar(x: f32, y: f32, w: f32, h: f32, color: ghostty.ColorRgb) void {
    const radius = w * 0.5;
    const cap = @ceil(radius);
    emitRect(x, y + cap, w, h - 2 * cap, color.r, color.g, color.b, 255);
    var dy: f32 = 0;
    while (dy < cap) : (dy += 1) {
        var dx: f32 = 0;
        while (dx < w) : (dx += 1) {
            var coverage: f32 = 0;
            for ([_]f32{ 0.125, 0.375, 0.625, 0.875 }) |sample| {
                const inset = cursorCornerInset(radius, dy + sample);
                coverage += @max(0, @min(dx + 1, w - inset) - @max(dx, inset)) * 0.25;
            }
            const alpha: u8 = @intFromFloat(@round(255 * coverage));
            emitRect(x + dx, y + dy, 1, 1, premultiply(color.r, alpha), premultiply(color.g, alpha), premultiply(color.b, alpha), alpha);
            emitRect(x + dx, y + h - dy - 1, 1, 1, premultiply(color.r, alpha), premultiply(color.g, alpha), premultiply(color.b, alpha), alpha);
        }
    }
}

pub const block_cursor_corner_radius: f32 = 3;

fn emitBlockCursor(x: f32, y: f32, w: f32, h: f32, color: ghostty.ColorRgb, outline: f32, rounded: bool, round_left: bool, round_right: bool) void {
    const half_size = @min(w, h) * 0.5;
    const radius = if (rounded) @min(block_cursor_corner_radius, half_size) else 0;
    const hollow = outline > 0;
    const border = @min(outline, half_size);
    const cap = @min(@ceil(@max(radius, border)), h * 0.5);
    var dy: f32 = 0;
    while (dy < cap) : (dy += 1) {
        const thickness = @min(1, cap - dy);
        const sample = dy + thickness * 0.5;
        const inset = cursorCornerInset(radius, sample);
        const left = if (round_left) inset else 0;
        const right = w - if (round_right) inset else 0;
        const inner = if (hollow and sample >= border)
            border + cursorCornerInset(@max(0, radius - border), sample - border)
        else
            w * 0.5;
        if (inner >= w * 0.5) {
            emitRect(x + left, y + dy, right - left, thickness, color.r, color.g, color.b, 255);
            emitRect(x + left, y + h - dy - thickness, right - left, thickness, color.r, color.g, color.b, 255);
        } else {
            emitRect(x + left, y + dy, inner - left, thickness, color.r, color.g, color.b, 255);
            emitRect(x + w - inner, y + dy, right - (w - inner), thickness, color.r, color.g, color.b, 255);
            emitRect(x + left, y + h - dy - thickness, inner - left, thickness, color.r, color.g, color.b, 255);
            emitRect(x + w - inner, y + h - dy - thickness, right - (w - inner), thickness, color.r, color.g, color.b, 255);
        }
    }
    if (h > 2 * cap) {
        if (hollow and w > 2 * border) {
            emitRect(x, y + cap, border, h - 2 * cap, color.r, color.g, color.b, 255);
            emitRect(x + w - border, y + cap, border, h - 2 * cap, color.r, color.g, color.b, 255);
        } else {
            emitRect(x, y + cap, w, h - 2 * cap, color.r, color.g, color.b, 255);
        }
    }
}

inline fn isLigatureCodepoint(cp: u32) bool {
    return switch (cp) {
        '!', '#', '$', '%', '&', '*', '+', '-', '.', '/', ':', ';', '<', '=', '>', '?', '@', '\\', '^', '|', '~' => true,
        else => false,
    };
}

inline fn isLigatureCandidate(cps: []const u32) bool {
    if (cps.len == 0) return false;
    for (cps) |cp| {
        if (cp == 0) break;
        if (!isLigatureCodepoint(cp)) return false;
    }
    return true;
}
