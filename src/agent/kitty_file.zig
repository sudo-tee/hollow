//! Rewrites Kitty graphics file-medium commands (`t=f`, `t=t`) in guest pty
//! output into direct transmissions. A GUI on another OS cannot open guest
//! paths; without this, programs fall back to sending base64 pixels through
//! the pty, which caps them at pty throughput.
//! Preserve each double-buffered swap: show the new image before deleting
//! the previous one. Under backlog, whole pairs of swaps can be coalesced.
const std = @import("std");
const linux = std.os.linux;
const c = @import("posix_c");
const flate = std.compress.flate;

pub const max_file_bytes = 32 * 1024 * 1024;
const max_command = 4096;
// Kitty limits each chunk to 4096 base64 bytes.
const chunk_raw = 3072;
const chunk_b64 = 4096;
const chunks_per_block = 64;
const read_block = chunk_raw * chunks_per_block;
pub const pump_work_limit = 4 * read_block;
const chunk_overhead = "\x1b_Gm=1;".len + "\x1b\\".len;
const end_chunk = "\x1b_Gm=0;\x1b\\";
const max_coalesced_pairs = 4;
/// Output a caller may read ahead into the filter while it is busy.
pub const read_ahead = 256 * 1024;

pub const Filter = struct {
    state: State = .ground,
    buf: [max_command + 2]u8 = undefined,
    len: usize = 0,
    scratch: ?[]u8 = null,
    compression: ?*Compression = null,
    transfer: ?Transfer = null,
    /// Output that followed a file command, held until its pixels are sent.
    stash: std.ArrayList(u8) = .empty,
    stash_start: usize = 0,

    const State = enum { ground, esc, esc_apc, control, payload, st };

    const Transfer = struct {
        fd: c_int,
        offset: u64,
        total: u64,
        sent: u64 = 0,
        emitted: bool = false,
        compressed: bool,
        control: [max_command]u8 = undefined,
        control_len: usize,
    };

    pub fn deinit(self: *Filter, allocator: std.mem.Allocator) void {
        self.reset();
        if (self.scratch) |s| allocator.free(s);
        self.scratch = null;
        if (self.compression) |compression| allocator.destroy(compression);
        self.compression = null;
        self.stash.deinit(allocator);
    }

    /// Drops held bytes, e.g. when the producing process is replaced.
    pub fn reset(self: *Filter) void {
        self.endTransfer();
        self.stash.clearRetainingCapacity();
        self.stash_start = 0;
        self.len = 0;
        self.state = .ground;
    }

    /// True while a transfer or the output after it is waiting for `pump`.
    pub fn busy(self: *const Filter) bool {
        return self.transfer != null or self.stash_start < self.stash.items.len;
    }

    /// Output held behind the current transfer.
    pub fn heldBytes(self: *const Filter) usize {
        return self.stash.items.len - self.stash_start;
    }

    pub fn hasPending(self: *const Filter) bool {
        return self.busy() or self.len != 0;
    }

    /// Passes `input` to `sink.write`, replacing complete file-medium
    /// commands with direct transmissions. Incomplete escape sequences are
    /// held until the next call or `finish`. Once a file command starts a
    /// transfer, the rest of `input` is held and the filter is `busy` until
    /// `pump` sends it. Input fed while busy is held too; keep `heldBytes` within
    /// `read_ahead`.
    pub fn feed(self: *Filter, allocator: std.mem.Allocator, input: []const u8, sink: anytype) !void {
        const consumed = if (self.busy()) 0 else try self.scan(allocator, input, sink) orelse return;
        const held = input[consumed..];
        if (held.len > read_ahead - self.heldBytes()) return error.ResourceExhausted;
        if (self.stash_start != 0 and held.len > read_ahead - self.stash.items.len) {
            const remaining = self.stash.items[self.stash_start..];
            std.mem.copyForwards(u8, self.stash.items[0..remaining.len], remaining);
            self.stash.items.len = remaining.len;
            self.stash_start = 0;
        }
        try self.stash.appendSlice(allocator, held);
    }

    /// Sends pending pixels, then held output. The budget covers both file
    /// bytes processed and output written so compression can't monopolize a tick.
    pub fn pump(self: *Filter, allocator: std.mem.Allocator, sink: anytype, budget: usize) !void {
        var used: usize = 0;
        while (used < budget) {
            if (self.transfer != null) {
                used += try self.sendBlock(sink);
                continue;
            }
            const rest = self.stash.items[self.stash_start..];
            if (rest.len == 0) break;
            if (try self.scan(allocator, rest, sink)) |n| self.stash_start += n else self.stash_start = self.stash.items.len;
        }
        if (self.stash_start == self.stash.items.len) {
            self.stash.clearRetainingCapacity();
            self.stash_start = 0;
        }
    }

    /// Forwards any held escape bytes unchanged.
    pub fn finish(self: *Filter, sink: anytype) !void {
        const held = self.buf[0..self.len];
        self.len = 0;
        self.state = .ground;
        if (held.len > 0) try sink.write(held);
    }

    /// Returns the input position after a file command that started a
    /// transfer, or null when all of `input` was consumed.
    fn scan(self: *Filter, allocator: std.mem.Allocator, input: []const u8, sink: anytype) !?usize {
        var rest = input;
        var coalesced_pairs: usize = 0;
        while (rest.len > 0) switch (self.state) {
            .ground => {
                if (findKittyStart(rest)) |at| {
                    if (at > 0) try sink.write(rest[0..at]);
                    self.startKitty();
                    rest = rest[at + 3 ..];
                    continue;
                }
                const hold: usize = if (std.mem.endsWith(u8, rest, "\x1b_"))
                    2
                else if (rest[rest.len - 1] == 0x1b)
                    1
                else
                    0;
                const pass = rest.len - hold;
                if (pass > 0) try sink.write(rest[0..pass]);
                if (hold > 0) {
                    self.len = 0;
                    self.append(rest[pass..]);
                    self.state = if (hold == 2) .esc_apc else .esc;
                }
                return null;
            },
            .esc, .esc_apc => {
                const want: u8 = if (self.state == .esc) '_' else 'G';
                if (rest[0] != want) {
                    try self.finish(sink);
                    continue;
                }
                self.append(rest[0..1]);
                rest = rest[1..];
                self.state = if (self.state == .esc) .esc_apc else .control;
            },
            .control, .payload => {
                const stop = if (self.state == .control)
                    std.mem.indexOfAny(u8, rest, ";\x1b")
                else
                    std.mem.indexOfScalar(u8, rest, 0x1b);
                const end = stop orelse rest.len;
                if (self.len + end + 1 > max_command) {
                    // Too large for a file command: forward it untouched.
                    try self.finish(sink);
                    continue;
                }
                self.append(rest[0..end]);
                rest = rest[end..];
                if (rest.len == 0) return null;
                self.append(rest[0..1]);
                const byte = rest[0];
                rest = rest[1..];
                if (byte == 0x1b) {
                    self.state = .st;
                } else if (fileMedium(self.buf[3 .. self.len - 1]) != null) {
                    self.state = .payload;
                } else {
                    try self.finish(sink);
                }
            },
            .st => {
                if (rest[0] != '\\') {
                    // ESC aborted the command; it may start a new sequence.
                    self.len -= 1;
                    try self.finish(sink);
                    self.startEscape();
                    continue;
                }
                self.append(rest[0..1]);
                rest = rest[1..];
                switch (self.complete(allocator, if (coalesced_pairs < max_coalesced_pairs) rest else "")) {
                    .forward => try self.finish(sink),
                    .coalesced => |skip| {
                        self.len = 0;
                        self.state = .ground;
                        rest = rest[skip..];
                        coalesced_pairs += 1;
                    },
                    .transfer => {
                        self.len = 0;
                        self.state = .ground;
                        return input.len - rest.len;
                    },
                }
            },
        };
        return null;
    }

    fn startEscape(self: *Filter) void {
        self.buf[0] = 0x1b;
        self.len = 1;
        self.state = .esc;
    }

    /// SIMD-backed search for `\x1b_G` anchored on `_`, which is far rarer in
    /// ANSI escape streams than ESC (`0x1b`).
    fn findKittyStart(bytes: []const u8) ?usize {
        if (bytes.len < 3) return null;
        var pos: usize = 1;
        const end = bytes.len - 1;
        while (pos < end) {
            const at = std.mem.indexOfScalarPos(u8, bytes[0..end], pos, '_') orelse return null;
            if (bytes[at - 1] == 0x1b and bytes[at + 1] == 'G') return at - 1;
            pos = at + 1;
        }
        return null;
    }

    fn startKitty(self: *Filter) void {
        @memcpy(self.buf[0..3], "\x1b_G");
        self.len = 3;
        self.state = .control;
    }

    fn append(self: *Filter, bytes: []const u8) void {
        @memcpy(self.buf[self.len..][0..bytes.len], bytes);
        self.len += bytes.len;
    }

    const Outcome = union(enum) { forward, transfer, coalesced: usize };

    fn complete(self: *Filter, allocator: std.mem.Allocator, following: []const u8) Outcome {
        // buf = ESC _ G <control> [; <payload>] ESC \
        const body = self.buf[3 .. self.len - 2];
        const semi = std.mem.indexOfScalar(u8, body, ';') orelse return .forward;
        if (coalesceFrames(body, following)) |skip| return .{ .coalesced = skip };
        return self.start(allocator, body[0..semi], body[semi + 1 ..]) catch .forward;
    }

    fn start(self: *Filter, allocator: std.mem.Allocator, control: []const u8, encoded_path: []const u8) !Outcome {
        var file: ImageFile = undefined;
        try file.open(control, encoded_path);
        defer file.close();
        if (self.scratch == null) self.scratch = try allocator.alloc(u8, read_block + chunks_per_block * (chunk_b64 + chunk_overhead) + max_command);
        const compressed = if (shouldCompress(control, file.total)) self.beginCompression(allocator) else false;
        file.removeTemporary();
        self.transfer = .{ .fd = file.fd, .offset = file.offset, .total = file.total, .compressed = compressed, .control_len = control.len };
        @memcpy(self.transfer.?.control[0..control.len], control);
        file.fd = -1;
        return .transfer;
    }

    fn endTransfer(self: *Filter) void {
        if (self.transfer) |t| _ = c.close(t.fd);
        self.transfer = null;
    }

    fn beginCompression(self: *Filter, allocator: std.mem.Allocator) bool {
        if (self.compression == null) self.compression = allocator.create(Compression) catch return false;
        const compression = self.compression.?;
        compression.writer = .fixed(&compression.output);
        compression.encoder = flate.Compress.init(&compression.writer, &compression.history, .zlib, .fastest) catch return false;
        return true;
    }

    /// Reads one file block and writes any resulting Kitty chunks.
    fn sendBlock(self: *Filter, sink: anytype) !usize {
        const t = &self.transfer.?;
        const scratch = self.scratch.?;
        const raw = scratch[0..read_block];
        const want: usize = @intCast(@min(read_block, t.total - t.sent));
        if (c.pread(t.fd, raw.ptr, want, @intCast(t.offset + t.sent)) != @as(isize, @intCast(want))) {
            return self.abortTransfer(sink);
        }
        t.sent += want;
        const last = t.sent == t.total;
        defer if (last) self.endTransfer();
        if (t.compressed) {
            const compression = self.compression.?;
            const bytes = compression.push(raw[0..want], last) catch return self.abortTransfer(sink);
            const written = try writeChunks(t, bytes, last, scratch[read_block..], sink);
            compression.consume(bytes.len);
            return @max(want, written);
        }
        return writeChunks(t, raw[0..want], last, scratch[read_block..], sink);
    }

    fn abortTransfer(self: *Filter, sink: anytype) !usize {
        const emitted = self.transfer.?.emitted;
        self.endTransfer();
        if (!emitted) return 0;
        // Close the partial upload so the terminal can report a decode error.
        try sink.write(end_chunk);
        return end_chunk.len;
    }
};

const ImageFile = struct {
    path_buf: [max_command + 1]u8,
    path_len: usize,
    name_at: usize,
    dir: c_int,
    fd: c_int,
    st: linux.Statx,
    offset: u64,
    total: u64,

    fn open(self: *ImageFile, control: []const u8, encoded_path: []const u8) !void {
        const medium = fileMedium(control) orelse return error.UnsupportedMedium;
        const trimmed = std.mem.trimEnd(u8, encoded_path, "=");
        const decoder = std.base64.standard_no_pad.Decoder;
        self.path_len = try decoder.calcSizeForSlice(trimmed);
        if (self.path_len == 0 or self.path_len > max_command) return error.InvalidPath;
        const path = self.path_buf[0..self.path_len];
        try decoder.decode(path, trimmed);
        if (std.mem.indexOfScalar(u8, path, 0) != null or !allowedPath(medium, path)) return error.InvalidPath;
        self.path_buf[self.path_len] = 0;

        self.name_at = if (medium == 't') std.mem.lastIndexOfScalar(u8, path, '/').? + 1 else 0;
        self.dir = if (medium == 't') try openTempParent(path[0..self.name_at]) else c.AT_FDCWD;
        errdefer {
            if (self.dir != c.AT_FDCWD) _ = c.close(self.dir);
        }
        const flags: c_int = c.O_RDONLY | c.O_CLOEXEC | c.O_NONBLOCK | if (medium == 't') c.O_NOFOLLOW else 0;
        self.fd = c.openat(self.dir, self.name(), flags);
        if (self.fd < 0) return error.OpenFailed;
        errdefer _ = c.close(self.fd);
        if (linux.errno(linux.statx(self.fd, "", linux.AT.EMPTY_PATH, .{ .TYPE = true, .SIZE = true, .INO = true }, &self.st)) != .SUCCESS) return error.StatFailed;
        const st = &self.st;
        if (!st.mask.TYPE or !st.mask.SIZE or !st.mask.INO or (st.mode & c.S_IFMT) != c.S_IFREG) return error.NotRegular;
        self.offset = keyValue(control, 'O') orelse 0;
        if (self.offset >= st.size) return error.Empty;
        const available = st.size - self.offset;
        const wanted = keyValue(control, 'S') orelse 0;
        self.total = if (wanted == 0) available else @min(wanted, available);
        if (self.total > max_file_bytes) return error.TooLarge;
    }

    fn name(self: *const ImageFile) [*:0]const u8 {
        return self.path_buf[self.name_at..self.path_len :0].ptr;
    }

    fn removeTemporary(self: *const ImageFile) void {
        if (self.dir == c.AT_FDCWD) return;
        // Clean up through the validated parent, and only if this entry
        // still names the file we opened.
        var entry: linux.Statx = undefined;
        if (linux.errno(linux.statx(self.dir, self.name(), linux.AT.SYMLINK_NOFOLLOW, .{ .INO = true }, &entry)) == .SUCCESS and
            entry.mask.INO and entry.ino == self.st.ino and entry.dev_major == self.st.dev_major and entry.dev_minor == self.st.dev_minor)
        {
            _ = c.unlinkat(self.dir, self.name(), 0);
        }
    }

    fn close(self: *const ImageFile) void {
        if (self.fd >= 0) _ = c.close(self.fd);
        if (self.dir != c.AT_FDCWD) _ = c.close(self.dir);
    }

    fn sameFile(self: *const ImageFile, other: *const ImageFile) bool {
        return self.st.ino == other.st.ino and self.st.dev_major == other.st.dev_major and self.st.dev_minor == other.st.dev_minor;
    }
};

const Frame = struct {
    control: []const u8,
    path: []const u8,
    width: u16,
    height: u16,
    id: u32,

    fn parse(body: []const u8) ?Frame {
        const semi = std.mem.indexOfScalar(u8, body, ';') orelse return null;
        const control = body[0..semi];
        var keys = std.mem.splitScalar(u8, control, ',');
        if (!std.mem.eql(u8, keys.next() orelse return null, "a=T") or
            !std.mem.eql(u8, keys.next() orelse return null, "f=24")) return null;
        const width = frameNumber(u16, keys.next() orelse return null, "s=") orelse return null;
        const height = frameNumber(u16, keys.next() orelse return null, "v=") orelse return null;
        const id = frameNumber(u32, keys.next() orelse return null, "i=") orelse return null;
        if (!std.mem.eql(u8, keys.rest(), "p=1,C=1,q=1,t=t")) return null;
        return .{ .control = control, .path = body[semi + 1 ..], .width = width, .height = height, .id = id };
    }

    fn sameSize(self: Frame, other: Frame) bool {
        return self.width == other.width and self.height == other.height;
    }

    fn open(self: Frame, file: *ImageFile) !void {
        try file.open(self.control, self.path);
        errdefer file.close();
        if (file.total != @as(u64, self.width) * self.height * 3) return error.InvalidFrame;
    }
};

fn frameNumber(comptime T: type, field: []const u8, prefix: []const u8) ?T {
    if (!std.mem.startsWith(u8, field, prefix)) return null;
    const digits = field[prefix.len..];
    if (digits.len == 0) return null;
    for (digits) |digit| if (!std.ascii.isDigit(digit)) return null;
    const number = std.fmt.parseInt(T, digits, 10) catch return null;
    return if (number == 0) null else number;
}

fn kittyCommand(bytes: *[]const u8) ?[]const u8 {
    if (!std.mem.startsWith(u8, bytes.*, "\x1b_G")) return null;
    const body = bytes.*[3..];
    const end = std.mem.indexOfScalar(u8, body[0..@min(body.len, max_command)], 0x1b) orelse return null;
    if (!std.mem.startsWith(u8, body[end..], "\x1b\\")) return null;
    bytes.* = body[end + 2 ..];
    return body[0..end];
}

fn frameDelete(bytes: *[]const u8) ?u32 {
    const ctl = kittyCommand(bytes) orelse return null;
    const suffix = ",q=2";
    if (!std.mem.endsWith(u8, ctl, suffix)) return null;
    return frameNumber(u32, ctl[0 .. ctl.len - suffix.len], "a=d,d=I,i=");
}

fn nextFrame(bytes: *[]const u8) ?Frame {
    const home = "\x1b[1;1H";
    if (!std.mem.startsWith(u8, bytes.*, home)) return null;
    bytes.* = bytes.*[home.len..];
    return Frame.parse(kittyCommand(bytes) orelse return null);
}

/// Ladybird alternates two opaque full frames: upload B, delete A, upload A,
/// delete B, upload B, delete A. Skip the first two swaps together so the
/// newest queued upload still uses the inactive ID. Never look past an
/// unrelated command, a resize, a partial swap, or an invalid image file.
fn coalesceFrames(body: []const u8, following: []const u8) ?usize {
    if (following.len == 0) return null;
    const first = Frame.parse(body) orelse return null;
    if (@as(u64, first.width) * first.height * 3 < read_block) return null;
    var rest = following;
    const active = frameDelete(&rest) orelse return null;
    if (active == first.id) return null;
    const second = nextFrame(&rest) orelse return null;
    if (second.id != active or !first.sameSize(second) or frameDelete(&rest) != first.id) return null;
    const skip = following.len - rest.len;
    const newest = nextFrame(&rest) orelse return null;
    if (newest.id != first.id or !first.sameSize(newest) or frameDelete(&rest) != active) return null;

    var first_file: ImageFile = undefined;
    first.open(&first_file) catch return null;
    defer first_file.close();
    var second_file: ImageFile = undefined;
    second.open(&second_file) catch return null;
    defer second_file.close();
    var newest_file: ImageFile = undefined;
    newest.open(&newest_file) catch return null;
    defer newest_file.close();
    if (first_file.sameFile(&second_file) or first_file.sameFile(&newest_file) or second_file.sameFile(&newest_file)) return null;
    first_file.removeTemporary();
    second_file.removeTemporary();
    return skip;
}

const Compression = struct {
    history: [flate.max_window_len]u8,
    // Flush once per block. Even stored or fixed-Huffman blocks have ample space.
    output: [2 * read_block]u8,
    writer: std.Io.Writer,
    encoder: flate.Compress,

    fn push(self: *Compression, raw: []const u8, last: bool) ![]const u8 {
        try self.encoder.writer.writeAll(raw);
        if (last) {
            try self.encoder.finish();
            return self.writer.buffered();
        }
        try self.encoder.writer.flush();
        const bytes = self.writer.buffered();
        // Only the last Kitty chunk may have Base64 padding.
        return bytes[0 .. bytes.len - bytes.len % 3];
    }

    fn consume(self: *Compression, len: usize) void {
        const remaining = self.writer.buffered()[len..];
        std.mem.copyForwards(u8, &self.output, remaining);
        self.writer.end = remaining.len;
    }
};

fn shouldCompress(control: []const u8, total: u64) bool {
    if (total < read_block or keyText(control, 'o') != null) return false;
    const format = keyValue(control, 'f') orelse return false;
    const channels: u64 = switch (format) {
        24 => 3,
        32 => 4,
        else => return false,
    };
    const width = keyValue(control, 's') orelse return false;
    const height = keyValue(control, 'v') orelse return false;
    if (width == 0 or height == 0 or width > max_file_bytes or height > max_file_bytes) return false;
    return width * height * channels == total;
}

fn writeChunks(transfer: *Filter.Transfer, bytes: []const u8, finished: bool, out: []u8, sink: anytype) !usize {
    var remaining = bytes;
    var written: usize = 0;
    while (remaining.len > 0) {
        const block_len = @min(read_block, remaining.len);
        var pos: usize = 0;
        var used: usize = 0;
        while (pos < block_len) {
            const len = @min(chunk_raw, block_len - pos);
            const last = finished and pos + len == remaining.len;
            used += if (!transfer.emitted)
                firstHeader(out[used..], transfer.control[0..transfer.control_len], !last, transfer.compressed)
            else
                copy(out[used..], if (last) "\x1b_Gm=0;" else "\x1b_Gm=1;");
            used += std.base64.standard.Encoder.encode(out[used..], remaining[pos..][0..len]).len;
            used += copy(out[used..], "\x1b\\");
            transfer.emitted = true;
            pos += len;
        }
        try sink.write(out[0..used]);
        written += used;
        remaining = remaining[block_len..];
    }
    return written;
}

fn copy(dest: []u8, bytes: []const u8) usize {
    @memcpy(dest[0..bytes.len], bytes);
    return bytes.len;
}

/// Writes ESC _ G with `control` minus the medium, size, offset and chunk
/// keys, followed by `m=1` when more chunks follow.
fn firstHeader(dest: []u8, control: []const u8, more: bool, compressed: bool) usize {
    var n = copy(dest, "\x1b_G");
    var first = true;
    var keys = std.mem.splitScalar(u8, control, ',');
    while (keys.next()) |kv| {
        if (kv.len >= 2 and kv[1] == '=' and std.mem.indexOfScalar(u8, "tSOm", kv[0]) != null) continue;
        if (!first) n += copy(dest[n..], ",");
        n += copy(dest[n..], kv);
        first = false;
    }
    if (compressed) {
        n += copy(dest[n..], if (first) "o=z" else ",o=z");
        first = false;
    }
    if (more) n += copy(dest[n..], if (first) "m=1" else ",m=1");
    return n + copy(dest[n..], ";");
}

fn keyValue(control: []const u8, key: u8) ?u64 {
    return std.fmt.parseInt(u64, keyText(control, key) orelse return null, 10) catch null;
}

fn keyText(control: []const u8, key: u8) ?[]const u8 {
    var keys = std.mem.splitScalar(u8, control, ',');
    while (keys.next()) |kv| {
        if (kv.len >= 2 and kv[0] == key and kv[1] == '=') return kv[2..];
    }
    return null;
}

/// Returns 'f' or 't' for file-medium transmissions.
fn fileMedium(control: []const u8) ?u8 {
    var keys = std.mem.splitScalar(u8, control, ',');
    var medium: ?u8 = null;
    while (keys.next()) |kv| {
        if (std.mem.eql(u8, kv, "t=f") or std.mem.eql(u8, kv, "t=t")) medium = kv[2];
        if (kv.len >= 2 and kv[0] == 'm' and kv[1] == '=') return null;
    }
    return medium;
}

fn allowedPath(medium: u8, path: []const u8) bool {
    if (path[0] != '/' or std.mem.indexOf(u8, path, "/../") != null) return false;
    if (medium == 't') {
        // Same rule as kitty: temporary files must say what they are.
        return (std.mem.startsWith(u8, path, "/tmp/") or std.mem.startsWith(u8, path, "/dev/shm/")) and
            std.mem.indexOf(u8, path, "tty-graphics-protocol") != null;
    }
    for ([_][]const u8{ "/proc/", "/sys/", "/dev/" }) |prefix| {
        if (std.mem.startsWith(u8, path, prefix) and !std.mem.startsWith(u8, path, "/dev/shm/")) return false;
    }
    return true;
}

/// Opens the parent of a temporary image without following directory symlinks.
/// All subsequent operations on the filename are relative to this descriptor.
fn openTempParent(parent: []const u8) !c_int {
    const flags = c.O_PATH | c.O_DIRECTORY | c.O_CLOEXEC | c.O_NOFOLLOW;
    var dir = c.open("/", flags);
    if (dir < 0) return error.OpenFailed;
    errdefer _ = c.close(dir);
    var components = std.mem.tokenizeScalar(u8, parent, '/');
    while (components.next()) |component| {
        var buf: [max_command + 1]u8 = undefined;
        @memcpy(buf[0..component.len], component);
        buf[component.len] = 0;
        const next = c.openat(dir, &buf, flags);
        if (next < 0) return error.OpenFailed;
        _ = c.close(dir);
        dir = next;
    }
    return dir;
}

const Collector = struct {
    out: std.ArrayList(u8) = .empty,
    writes: usize = 0,

    fn write(self: *Collector, bytes: []const u8) !void {
        self.writes += 1;
        try self.out.appendSlice(std.testing.allocator, bytes);
    }
};

fn feedSplit(input: []const u8, split: usize, collector: *Collector) !void {
    return feedBudget(input, split, std.math.maxInt(usize), collector);
}

fn feedBudget(input: []const u8, split: usize, budget: usize, collector: *Collector) !void {
    var filter: Filter = .{};
    defer filter.deinit(std.testing.allocator);
    var rest = input;
    while (rest.len > 0) {
        const n = @min(split, rest.len);
        try filter.feed(std.testing.allocator, rest[0..n], collector);
        rest = rest[n..];
        while (filter.busy()) {
            const before = collector.out.items.len;
            try filter.pump(std.testing.allocator, collector, budget);
            try std.testing.expect(collector.out.items.len - before <= budget +| read_block * 2);
        }
    }
    try filter.finish(collector);
}

fn writeTestFile(path: [:0]const u8, data: []const u8) !void {
    const fd = c.open(path.ptr, c.O_WRONLY | c.O_CREAT | c.O_TRUNC | c.O_CLOEXEC, @as(c_uint, 0o600));
    if (fd < 0) return error.TestFileFailed;
    defer _ = c.close(fd);
    if (c.write(fd, data.ptr, data.len) != @as(isize, @intCast(data.len))) return error.TestFileFailed;
}

fn fileCommand(buf: []u8, control: []const u8, path: []const u8) ![]const u8 {
    var b64: [256]u8 = undefined;
    return std.fmt.bufPrint(buf, "\x1b_G{s};{s}\x1b\\", .{ control, std.base64.standard.Encoder.encode(&b64, path) });
}

/// Reassembles chunked direct transmissions into (first control, payload).
fn decodeDirect(stream: []const u8, control: *std.ArrayList(u8), payload: *std.ArrayList(u8)) !void {
    const a = std.testing.allocator;
    var rest = stream;
    var first = true;
    while (std.mem.indexOf(u8, rest, "\x1b_G")) |start| {
        const end = std.mem.indexOfPos(u8, rest, start, "\x1b\\").?;
        const body = rest[start + 3 .. end];
        const semi = std.mem.indexOfScalar(u8, body, ';').?;
        if (first) try control.appendSlice(a, body[0..semi]);
        first = false;
        const b64 = body[semi + 1 ..];
        const raw = try a.alloc(u8, try std.base64.standard.Decoder.calcSizeForSlice(b64));
        defer a.free(raw);
        try std.base64.standard.Decoder.decode(raw, b64);
        try payload.appendSlice(a, raw);
        rest = rest[end + 2 ..];
    }
}

test "plain output and other graphics commands pass through unchanged at every split" {
    const input = "hi\x1b[31mred\x1b_Ga=d,d=I,i=1,q=2\x1b\\\x1b_Ga=T,f=24,s=1,v=1,m=1;AAAA\x1b\\\x1b_Gm=0;AAAA\x1b\\\x1b_Xother\x1b\\\x1b\x1b_\x1bx tail\x1b";
    for (1..input.len + 1) |split| {
        var collector: Collector = .{};
        defer collector.out.deinit(std.testing.allocator);
        try feedSplit(input, split, &collector);
        try std.testing.expectEqualStrings(input, collector.out.items);
    }
}

test "ANSI escape bursts forward in a single write instead of splitting on every ESC" {
    const a = std.testing.allocator;
    const chunk = "\x1b[H\x1b[38;5;45mframe=00001\x1b[38;5;85m====\x1b[0m\n\x1b]0;title\x1b\\\x1b_Xapc\x1b\\";
    var filter: Filter = .{};
    defer filter.deinit(a);
    var collector: Collector = .{};
    defer collector.out.deinit(a);

    try filter.feed(a, chunk, &collector);
    try std.testing.expectEqual(@as(usize, 1), collector.writes);
    try std.testing.expectEqualStrings(chunk, collector.out.items);
    try std.testing.expect(!filter.hasPending());

    // Trailing ESC or ESC _ is held across chunk boundaries without fragmenting the prefix.
    collector.out.clearRetainingCapacity();
    collector.writes = 0;
    try filter.feed(a, "\x1b[31mred\x1b[0m\x1b_", &collector);
    try std.testing.expectEqual(@as(usize, 1), collector.writes);
    try std.testing.expectEqualStrings("\x1b[31mred\x1b[0m", collector.out.items);
    try std.testing.expect(filter.hasPending());

    try filter.feed(a, "[32mgreen\x1b[0m", &collector);
    try std.testing.expectEqual(@as(usize, 3), collector.writes);
    try std.testing.expectEqualStrings("\x1b[31mred\x1b[0m\x1b_[32mgreen\x1b[0m", collector.out.items);
    try std.testing.expect(!filter.hasPending());

    // Underscores and non-Kitty APCs before `\x1b_G` do not confuse the `_`-anchored scan.
    try std.testing.expectEqual(@as(?usize, null), Filter.findKittyStart("_G"));
    try std.testing.expectEqual(@as(?usize, null), Filter.findKittyStart("a_b\x1b_X_G\x1b_"));
    try std.testing.expectEqual(@as(?usize, 8), Filter.findKittyStart("_a\x1b_X_G_\x1b_Ga=q;\x1b\\"));
}

test "temporary file commands become chunked direct transmissions and the file is deleted" {
    const a = std.testing.allocator;
    const path = "/tmp/tty-graphics-protocol-hollow-agent-test.rgb";
    const pixels = try a.alloc(u8, chunk_raw * 3 + 17);
    defer a.free(pixels);
    for (pixels, 0..) |*p, i| p.* = @truncate(i *% 31);
    try writeTestFile(path, pixels);

    var cmd: [512]u8 = undefined;
    const command = try fileCommand(&cmd, "a=T,f=24,s=10,v=10,i=7,t=t,q=1", path);
    const input = try std.mem.concat(a, u8, &.{ "before", command, "after" });
    defer a.free(input);
    for ([_]usize{ 1, 5, input.len }) |split| {
        try writeTestFile(path, pixels);
        var collector: Collector = .{};
        defer collector.out.deinit(a);
        try feedSplit(input, split, &collector);
        try std.testing.expect(c.access(path, c.F_OK) != 0);
        const got = collector.out.items;
        try std.testing.expect(std.mem.startsWith(u8, got, "before"));
        try std.testing.expect(std.mem.endsWith(u8, got, "after"));
        var control: std.ArrayList(u8) = .empty;
        defer control.deinit(a);
        var payload: std.ArrayList(u8) = .empty;
        defer payload.deinit(a);
        try decodeDirect(got, &control, &payload);
        try std.testing.expectEqualStrings("a=T,f=24,s=10,v=10,i=7,q=1,m=1", control.items);
        try std.testing.expectEqualSlices(u8, pixels, payload.items);
        try std.testing.expectEqual(@as(usize, 4), std.mem.count(u8, got, "\x1b_G"));
        try std.testing.expect(std.mem.indexOf(u8, got, "\x1b_Gm=0;") != null);
    }
}

test "regular file commands honour size and offset and keep the file" {
    const a = std.testing.allocator;
    const path = "/tmp/hollow-agent-kitty-file-test.bin";
    try writeTestFile(path, "0123456789");
    defer _ = c.unlink(path);
    var cmd: [512]u8 = undefined;
    const command = try fileCommand(&cmd, "a=t,f=100,t=f,O=2,S=5", path);
    var collector: Collector = .{};
    defer collector.out.deinit(a);
    try feedSplit(command, command.len, &collector);
    try std.testing.expectEqual(@as(c_int, 0), c.access(path, c.F_OK));
    var control: std.ArrayList(u8) = .empty;
    defer control.deinit(a);
    var payload: std.ArrayList(u8) = .empty;
    defer payload.deinit(a);
    try decodeDirect(collector.out.items, &control, &payload);
    try std.testing.expectEqualStrings("a=t,f=100", control.items);
    try std.testing.expectEqualStrings("23456", payload.items);
}

test "raw RGB frames are compressed across pump blocks without changing the pixels" {
    const a = std.testing.allocator;
    const path = "/tmp/tty-graphics-protocol-hollow-agent-compressed.rgb";
    defer _ = c.unlink(path);
    const pixels = try a.alloc(u8, 512 * 513 * 3);
    defer a.free(pixels);
    var command_buf: [512]u8 = undefined;
    const command = try fileCommand(&command_buf, "a=T,f=24,s=512,v=513,i=1,t=t", path);

    var prng = std.Random.DefaultPrng.init(0);
    for ([_]bool{ true, false }) |compressible| {
        if (compressible) {
            for (pixels, 0..) |*pixel, i| pixel.* = @truncate((i / 96) % 32);
        } else {
            prng.random().bytes(pixels);
        }
        try writeTestFile(path, pixels);
        var collector: Collector = .{};
        defer collector.out.deinit(a);
        try feedBudget(command, command.len, 1, &collector);
        if (compressible) try std.testing.expect(collector.out.items.len < pixels.len / 8);

        var control: std.ArrayList(u8) = .empty;
        defer control.deinit(a);
        var payload: std.ArrayList(u8) = .empty;
        defer payload.deinit(a);
        try decodeDirect(collector.out.items, &control, &payload);
        try std.testing.expectEqualStrings("a=T,f=24,s=512,v=513,i=1,o=z,m=1", control.items);
        var reader: std.Io.Reader = .fixed(payload.items);
        var window: [flate.max_window_len]u8 = undefined;
        var decoder: flate.Decompress = .init(&reader, .zlib, &window);
        const decoded = try decoder.reader.allocRemaining(a, .limited(pixels.len + 1));
        defer a.free(decoded);
        try std.testing.expectEqualSlices(u8, pixels, decoded);
    }
}

test "missing or disallowed files forward the original command" {
    const a = std.testing.allocator;
    const kept = "/tmp/hollow-agent-kitty-not-temp.rgb";
    try writeTestFile(kept, "abc");
    defer _ = c.unlink(kept);
    var cmd: [512]u8 = undefined;
    for ([_]struct { []const u8, []const u8 }{
        .{ "a=T,t=t", "/tmp/tty-graphics-protocol-missing.rgb" },
        .{ "a=T,t=t", kept },
        .{ "a=T,t=f", "/proc/self/environ" },
    }) |case| {
        const command = try fileCommand(&cmd, case[0], case[1]);
        var collector: Collector = .{};
        defer collector.out.deinit(a);
        try feedSplit(command, 3, &collector);
        try std.testing.expectEqualStrings(command, collector.out.items);
    }
    try std.testing.expectEqual(@as(c_int, 0), c.access(kept, c.F_OK));
}

test "temporary image cleanup refuses symlinked parents" {
    const a = std.testing.allocator;
    var dir_template = "/tmp/tty-graphics-protocol-hollow-agent-XXXXXX".*;
    if (c.mkdtemp(&dir_template) == null) return error.TestFileFailed;
    defer _ = c.rmdir(&dir_template);
    var target_buf: [128]u8 = undefined;
    const target = try std.fmt.bufPrintSentinel(&target_buf, "{s}/pixels.rgb", .{&dir_template}, 0);
    try writeTestFile(target, "rgb");
    defer _ = c.unlink(target);
    var link_buf: [128]u8 = undefined;
    const link = try std.fmt.bufPrintSentinel(&link_buf, "{s}/link", .{&dir_template}, 0);
    if (c.symlink(".", link) != 0) return error.TestFileFailed;
    defer _ = c.unlink(link);
    var path_buf: [128]u8 = undefined;
    const path = try std.fmt.bufPrint(&path_buf, "{s}/pixels.rgb", .{link});
    var cmd_buf: [512]u8 = undefined;
    const cmd = try fileCommand(&cmd_buf, "a=T,f=24,s=1,v=1,i=1,q=2,t=t", path);
    var collector: Collector = .{};
    defer collector.out.deinit(a);
    try feedSplit(cmd, cmd.len, &collector);
    try std.testing.expectEqualStrings(cmd, collector.out.items);
    try std.testing.expectEqual(@as(c_int, 0), c.access(target, c.F_OK));
}

test "a continuously occupied read-ahead queue reclaims consumed bytes" {
    const a = std.testing.allocator;
    const path = "/tmp/hollow-agent-kitty-repeated-frame.rgb";
    try writeTestFile(path, "rgb");
    defer _ = c.unlink(path);
    var buf: [512]u8 = undefined;
    const command = try fileCommand(&buf, "a=T,f=24,s=1,v=1,t=f", path);
    const burst = try std.mem.concat(a, u8, &.{ command, &(@as([1024]u8, @splat('a'))) });
    defer a.free(burst);
    var filter: Filter = .{};
    defer filter.deinit(a);
    var collector: Collector = .{};
    defer collector.out.deinit(a);
    for (0..3) |_| try filter.feed(a, burst, &collector);
    for (0..read_ahead / burst.len + 1) |_| {
        try filter.pump(a, &collector, 1);
        try filter.feed(a, burst, &collector);
        try std.testing.expect(filter.stash.items.len <= read_ahead);
    }
    try std.testing.expectEqual(4 * burst.len - command.len, filter.heldBytes());
}

test "output after a file command waits for its pixels, also across small pump budgets" {
    const a = std.testing.allocator;
    const first = "/tmp/tty-graphics-protocol-hollow-agent-test-1.rgb";
    const second = "/tmp/tty-graphics-protocol-hollow-agent-test-2.rgb";
    const pixels = try a.alloc(u8, read_block * 2 + 5);
    defer a.free(pixels);
    for (pixels, 0..) |*p, i| p.* = @truncate(i *% 7);
    var cmd1: [512]u8 = undefined;
    var cmd2: [512]u8 = undefined;
    const input = try std.mem.concat(a, u8, &.{ "a", try fileCommand(&cmd1, "a=T,f=24,t=t", first), "b", try fileCommand(&cmd2, "a=T,f=32,t=t", second), "c" });
    defer a.free(input);
    for ([_]usize{ 1, read_block }) |budget| {
        try writeTestFile(first, pixels);
        try writeTestFile(second, pixels[0..10]);
        var collector: Collector = .{};
        defer collector.out.deinit(a);
        try feedBudget(input, input.len, budget, &collector);
        const got = collector.out.items;
        const b = std.mem.indexOf(u8, got, "\x1b\\b\x1b_G").?;
        try std.testing.expect(std.mem.startsWith(u8, got, "a\x1b_Ga=T,f=24,m=1;"));
        try std.testing.expect(std.mem.endsWith(u8, got, "\x1b\\c"));
        var control: std.ArrayList(u8) = .empty;
        defer control.deinit(a);
        var payload: std.ArrayList(u8) = .empty;
        defer payload.deinit(a);
        try decodeDirect(got[1 .. b + 2], &control, &payload);
        try std.testing.expectEqualSlices(u8, pixels, payload.items);
        control.clearRetainingCapacity();
        payload.clearRetainingCapacity();
        try decodeDirect(got[b + 3 ..], &control, &payload);
        try std.testing.expectEqualStrings("a=T,f=32", control.items);
        try std.testing.expectEqualSlices(u8, pixels[0..10], payload.items);
    }
}

test "double-buffered frames are displayed before the previous frame is deleted" {
    const a = std.testing.allocator;
    const paths = [_][:0]const u8{
        "/tmp/tty-graphics-protocol-hollow-agent-frame-0.rgb",
        "/tmp/tty-graphics-protocol-hollow-agent-frame-1.rgb",
        "/tmp/tty-graphics-protocol-hollow-agent-frame-2.rgb",
    };
    var cmds: [3][512]u8 = undefined;
    // Ladybird double-buffers whole frames between image ids 1 and 2.
    const first = try fileCommand(&cmds[0], "a=T,f=24,s=1,v=1,i=1,p=1,q=1,t=t", paths[0]);
    const delete_first = "\x1b_Ga=d,d=I,i=1,q=2\x1b\\";
    const delete_second = "\x1b_Ga=d,d=I,i=2,q=2\x1b\\";
    const home = "\x1b[1;1H";
    const input = try std.mem.concat(a, u8, &.{
        first,
        delete_second,
        home,
        try fileCommand(&cmds[1], "a=T,f=24,s=1,v=1,i=2,p=1,q=1,t=t", paths[1]),
        delete_first,
        home,
        try fileCommand(&cmds[2], "a=T,f=24,s=1,v=1,i=1,p=1,q=1,t=t", paths[2]),
        delete_second,
    });
    defer a.free(input);
    // Split at the first command: the rest is read ahead while it is sent.
    for ([_]usize{ input.len, first.len + 1 }) |split| {
        for (paths, 0..) |path, i| try writeTestFile(path, &.{ 'r', 'g', @intCast('0' + i) });
        var collector: Collector = .{};
        defer collector.out.deinit(a);
        var filter: Filter = .{};
        defer filter.deinit(a);
        try filter.feed(a, input[0..split], &collector);
        try filter.feed(a, input[split..], &collector);
        while (filter.busy()) try filter.pump(a, &collector, 1);
        for (paths) |path| try std.testing.expect(c.access(path, c.F_OK) != 0);
        // Even with all the commands queued, every upload must precede the
        // corresponding delete so the client always has a visible frame.
        try std.testing.expectEqualStrings(
            "\x1b_Ga=T,f=24,s=1,v=1,i=1,p=1,q=1;cmcw\x1b\\" ++ delete_second ++ home ++
                "\x1b_Ga=T,f=24,s=1,v=1,i=2,p=1,q=1;cmcx\x1b\\" ++ delete_first ++ home ++
                "\x1b_Ga=T,f=24,s=1,v=1,i=1,p=1,q=1;cmcy\x1b\\" ++ delete_second,
            collector.out.items,
        );
    }
}

test "queued Ladybird swaps coalesce in pairs only if the newest frame can replace them" {
    const a = std.testing.allocator;
    const paths = [_][:0]const u8{
        "/tmp/tty-graphics-protocol-hollow-queued-0.rgb",
        "/tmp/tty-graphics-protocol-hollow-queued-1.rgb",
        "/tmp/tty-graphics-protocol-hollow-queued-2.rgb",
    };
    defer for (paths) |path| {
        _ = c.unlink(path);
    };
    const pixels = try a.alloc(u8, 512 * 512 * 3);
    defer a.free(pixels);
    const Case = enum { complete, truncated, resized, intervening_text };
    for ([_]Case{ .complete, .truncated, .resized, .intervening_text }) |case| {
        @memset(pixels, 1);
        try writeTestFile(paths[0], pixels);
        @memset(pixels, 2);
        try writeTestFile(paths[1], pixels);
        @memset(pixels, 3);
        const omitted: usize = switch (case) {
            .truncated => 1,
            .resized => 512 * 3,
            else => 0,
        };
        try writeTestFile(paths[2], pixels[0 .. pixels.len - omitted]);
        var cmds: [3][512]u8 = undefined;
        const frame_one = "a=T,f=24,s=512,v=512,i=1,p=1,C=1,q=1,t=t";
        const frame_two = "a=T,f=24,s=512,v=512,i=2,p=1,C=1,q=1,t=t";
        const frame_resized = "a=T,f=24,s=512,v=511,i=1,p=1,C=1,q=1,t=t";
        const delete_one = "\x1b_Ga=d,d=I,i=1,q=2\x1b\\";
        const delete_two = "\x1b_Ga=d,d=I,i=2,q=2\x1b\\";
        const input = try std.mem.concat(a, u8, &.{
            try fileCommand(&cmds[0], frame_one, paths[0]),
            delete_two,
            "\x1b[1;1H",
            try fileCommand(&cmds[1], frame_two, paths[1]),
            delete_one,
            if (case == .intervening_text) "message" else "",
            "\x1b[1;1H",
            try fileCommand(&cmds[2], if (case == .resized) frame_resized else frame_one, paths[2]),
            delete_two,
        });
        defer a.free(input);
        var collector: Collector = .{};
        defer collector.out.deinit(a);
        try feedBudget(input, input.len, 1, &collector);
        const output = collector.out.items;
        if (case == .complete) {
            try std.testing.expectEqual(@as(usize, 1), std.mem.count(u8, output, "a=T,"));
            try std.testing.expectEqual(@as(usize, 1), std.mem.count(u8, output, delete_two));
            try std.testing.expect(std.mem.indexOf(u8, output, delete_one) == null);
            var control: std.ArrayList(u8) = .empty;
            defer control.deinit(a);
            var compressed: std.ArrayList(u8) = .empty;
            defer compressed.deinit(a);
            const end = output.len - delete_two.len;
            try decodeDirect(output[0..end], &control, &compressed);
            var reader: std.Io.Reader = .fixed(compressed.items);
            var window: [flate.max_window_len]u8 = undefined;
            var decoder: flate.Decompress = .init(&reader, .zlib, &window);
            const decoded = try decoder.reader.allocRemaining(a, .limited(pixels.len + 1));
            defer a.free(decoded);
            try std.testing.expectEqualSlices(u8, pixels, decoded);
        } else {
            try std.testing.expectEqual(@as(usize, 3), std.mem.count(u8, output, "a=T,"));
            try std.testing.expectEqual(@as(usize, 2), std.mem.count(u8, output, delete_two));
            try std.testing.expectEqual(@as(usize, 1), std.mem.count(u8, output, delete_one));
            if (case == .intervening_text) try std.testing.expect(std.mem.indexOf(u8, output, "message") != null);
        }
        for (paths) |path| try std.testing.expect(c.access(path, c.F_OK) != 0);
    }
}

test "a delete is preserved before a missing replacement image" {
    const a = std.testing.allocator;
    var buf: [512]u8 = undefined;
    const command = try fileCommand(&buf, "a=T,i=1,t=t", "/tmp/tty-graphics-protocol-hollow-missing.bin");
    const input = try std.mem.concat(a, u8, &.{ "\x1b_Ga=d,d=I,i=1,q=2\x1b\\", command });
    defer a.free(input);
    var collector: Collector = .{};
    defer collector.out.deinit(a);
    try feedSplit(input, input.len, &collector);
    try std.testing.expectEqualStrings(input, collector.out.items);
}

test "frames that may still be used or need a reply are always sent" {
    const a = std.testing.allocator;
    const path = "/tmp/tty-graphics-protocol-hollow-agent-kept-frame.rgb";
    var cmd: [512]u8 = undefined;
    for ([_]struct { []const u8, []const u8 }{
        // OK reply expected.
        .{ "a=T,f=24,s=1,v=1,i=1,t=t", "\x1b_Ga=d,d=I,i=1\x1b\\" },
        // Placements removed, data kept.
        .{ "a=T,f=24,s=1,v=1,i=1,q=2,t=t", "\x1b_Ga=d,d=i,i=1\x1b\\" },
        // Placed again before the delete.
        .{ "a=t,f=24,s=1,v=1,i=1,q=2,t=t", "\x1b_Ga=p,i=1,q=2\x1b\\\x1b_Ga=d,d=I,i=1\x1b\\" },
    }) |case| {
        try writeTestFile(path, "rgb");
        const input = try std.mem.concat(a, u8, &.{ try fileCommand(&cmd, case[0], path), case[1] });
        defer a.free(input);
        var collector: Collector = .{};
        defer collector.out.deinit(a);
        try feedSplit(input, input.len, &collector);
        try std.testing.expect(std.mem.indexOf(u8, collector.out.items, ";cmdi\x1b\\") != null);
        try std.testing.expect(std.mem.endsWith(u8, collector.out.items, case[1]));
    }
}
