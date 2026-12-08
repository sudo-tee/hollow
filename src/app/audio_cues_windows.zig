const std = @import("std");

pub const Cue = enum { bell, notification, done, @"error", question, blocked };

// WinMM accepts either a UTF-16 filename or a pointer to WAV data.
extern "winmm" fn PlaySoundW(sound: *const anyopaque, module: ?*anyopaque, flags: u32) callconv(.winapi) i32;

const max_path_units = 255;
const playback_flags = 0x0001 | 0x0002 | 0x0010 | 0x200000; // ASYNC | NODEFAULT | NOSTOP | SYSTEM

pub fn isValidPath(path: []const u8) bool {
    if (path.len == 0 or path.len > max_path_units * 3 or std.mem.indexOfScalar(u8, path, 0) != null) return false;
    const units = std.unicode.calcUtf16LeLen(path) catch return false;
    return units <= max_path_units;
}

pub fn play(cue: Cue, sound_path: ?[]const u8) void {
    if (sound_path) |path| {
        if (!isValidPath(path)) return;
        var buffer: [max_path_units + 1]u16 = undefined;
        const len = std.unicode.utf8ToUtf16Le(&buffer, path) catch return;
        buffer[len] = 0;
        const sound_filename = 0x20000;
        _ = PlaySoundW(&buffer, null, playback_flags | sound_filename);
        return;
    }

    // Embedded WAV data stays alive for the duration of asynchronous playback.
    const wav: []const u8 = switch (cue) {
        .bell => @embedFile("sounds/bell.wav"),
        .notification => @embedFile("sounds/activity.wav"),
        .done => @embedFile("sounds/activity_done.wav"),
        .@"error" => @embedFile("sounds/activity_error.wav"),
        .question => @embedFile("sounds/activity_question.wav"),
        .blocked => @embedFile("sounds/activity_blocked.wav"),
    };
    const sound_memory = 0x0004;
    _ = PlaySoundW(wav.ptr, null, playback_flags | sound_memory);
}
