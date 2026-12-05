//! include/usage_compressed.h from busybox's applets/usage output, as
//! applets/usage_compressed writes it with `od -v -b` and sed, less the
//! bzip2 part: FEATURE_COMPRESS_USAGE is off (config/<arch>.config), so
//! appletlib.c reads UNPACKED_USAGE and never PACKED_USAGE.
//!
//!   usage_h <usage's output> <usage_compressed.h>
//!
//! usage's output is its usage texts, NUL-separated, as write() put them
//! on its stdout. On a Windows host stdout is in the C runtime's text mode,
//! which writes each \n as \r\n: those \r are taken out again (no usage
//! text has one of its own), so a busybox.exe built on Windows has the
//! texts a cross build has, byte for byte (b14-l4 F35: kappa's native
//! build differed from delta's cross build by 1,360 such bytes in .rdata;
//! b15-native ND-20).
const std = @import("std");

/// `text` without each \r that comes before a \n (a Windows host's text
/// mode), in place; returns the kept part.
pub fn dropCr(text: []u8) []u8 {
    var n: usize = 0;
    for (text, 0..) |c, i| {
        if (c == '\r' and i + 1 < text.len and text[i + 1] == '\n') continue;
        text[n] = c;
        n += 1;
    }
    return text[0..n];
}

pub fn main(init: std.process.Init) !void {
    const io = init.io;
    const arena = init.arena.allocator();
    const args = try init.minimal.args.toSlice(arena);
    if (args.len != 3) return error.Usage;
    const text = dropCr(try std.Io.Dir.cwd().readFileAlloc(io, args[1], arena, .limited(64 << 20)));
    var out: std.ArrayList(u8) = .empty;
    try out.appendSlice(arena, "#define UNPACKED_USAGE \"\" \\\n");
    var i: usize = 0;
    while (i < text.len) : (i += 16) {
        try out.append(arena, '"');
        for (text[i..@min(i + 16, text.len)]) |c| try out.print(arena, "\\{o:0>3}", .{c});
        try out.appendSlice(arena, "\" \\\n");
    }
    try out.print(arena, "\n#define UNPACKED_USAGE_LENGTH {d}\n\n#define PACKED_USAGE \\\n\n", .{text.len});
    try std.Io.Dir.cwd().writeFile(io, .{ .sub_path = args[2], .data = out.items });
}

test "dropCr: a Windows host's \\r\\n, back to \\n" {
    var buf = "Usage: awk\r\n\r\n\t-v VAR\r\n\x00x\ry\r".*;
    try std.testing.expectEqualStrings("Usage: awk\n\n\t-v VAR\n\x00x\ry\r", dropCr(&buf));
}
