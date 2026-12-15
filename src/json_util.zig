const std = @import("std");

pub fn cloneJsonValue(allocator: std.mem.Allocator, value: std.json.Value) !std.json.Value {
    switch (value) {
        .null, .bool, .integer, .float => return value,
        .number_string => |v| return .{ .number_string = try allocator.dupe(u8, v) },
        .string => |v| return .{ .string = try allocator.dupe(u8, v) },
        .array => |arr| {
            var out = std.json.Array.init(allocator);
            errdefer deinitJsonValue(allocator, .{ .array = out });
            for (arr.items) |item| {
                const copy = try cloneJsonValue(allocator, item);
                errdefer deinitJsonValue(allocator, copy);
                try out.append(copy);
            }
            return .{ .array = out };
        },
        .object => |obj| {
            var out: std.json.ObjectMap = .empty;
            errdefer deinitJsonValue(allocator, .{ .object = out });
            var it = obj.iterator();
            while (it.next()) |entry| {
                const key = try allocator.dupe(u8, entry.key_ptr.*);
                errdefer allocator.free(key);
                const copy = try cloneJsonValue(allocator, entry.value_ptr.*);
                errdefer deinitJsonValue(allocator, copy);
                try out.put(allocator, key, copy);
            }
            return .{ .object = out };
        },
    }
}

pub fn deinitJsonValue(allocator: std.mem.Allocator, value: std.json.Value) void {
    switch (value) {
        .number_string, .string => |v| allocator.free(v),
        .array => |arr| {
            for (arr.items) |item| deinitJsonValue(allocator, item);
            arr.deinit();
        },
        .object => |obj| {
            var owned = obj;
            var it = owned.iterator();
            while (it.next()) |entry| {
                allocator.free(entry.key_ptr.*);
                deinitJsonValue(allocator, entry.value_ptr.*);
            }
            owned.deinit(allocator);
        },
        else => {},
    }
}

pub fn appendJsonString(allocator: std.mem.Allocator, list: *std.ArrayListUnmanaged(u8), value: []const u8) !void {
    try list.append(allocator, '"');
    for (value) |ch| {
        switch (ch) {
            '\\' => try list.appendSlice(allocator, "\\\\"),
            '"' => try list.appendSlice(allocator, "\\\""),
            '\n' => try list.appendSlice(allocator, "\\n"),
            '\r' => try list.appendSlice(allocator, "\\r"),
            '\t' => try list.appendSlice(allocator, "\\t"),
            0...8, 11, 12, 14...31 => {
                var buf: [6]u8 = undefined;
                _ = try std.fmt.bufPrint(&buf, "\\u{X:0>4}", .{ch});
                try list.appendSlice(allocator, &buf);
            },
            else => try list.append(allocator, ch),
        }
    }
    try list.append(allocator, '"');
}

fn cloneAndFree(allocator: std.mem.Allocator, source: std.json.Value) !void {
    deinitJsonValue(allocator, try cloneJsonValue(allocator, source));
}

test "cloning nested JSON cleans up on allocation failure" {
    const allocator = std.testing.allocator;
    const source = try std.json.parseFromSlice(std.json.Value, allocator, "{\"items\":[\"first\",{\"more\":\"second\"}]}", .{});
    defer source.deinit();
    try std.testing.checkAllAllocationFailures(allocator, cloneAndFree, .{source.value});
}

test "JSON string escaping preserves CLI output" {
    const allocator = std.testing.allocator;
    var out: std.ArrayList(u8) = .empty;
    defer out.deinit(allocator);
    try appendJsonString(allocator, &out, "\"\\\n\r\t\x00\x1fé");
    try std.testing.expectEqualStrings("\"\\\"\\\\\\n\\r\\t\\u0000\\u001Fé\"", out.items);
}
