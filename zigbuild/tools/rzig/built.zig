//! The Built field of a package whose native code was swapped for a cross
//! target's (S11-D16): R's own packages in a wasm R_HOME (zigbuild/
//! emscripten/tree.zig) and the packages `rzig cross-install` builds
//! (cross_install.zig). The field names the platform the native code is
//! for, as an R built for the target writes it; metadata only, R 4.6's
//! library() does not check it on unix (S11-F16).
//!
//! Built is "R <version>; <platform>; <date>; <OS type>", in DESCRIPTION
//! and in Meta/package.rds ($Built$Platform). R writes an empty platform
//! for a package without native code (tools:::.install_package_description
//! names one only when the package has src/), so only a non-empty one is
//! replaced. DESCRIPTION's Built line is edited here, the rest of the file
//! byte for byte as R wrote it; package.rds is R's serialization, so R
//! rewrites it (`rds_script`, run by an Rscript of the same R version).
const std = @import("std");
const mem = std.mem;
const Io = std.Io;

/// Rscript -e rds_script <library> <platform> <package>...: each package's
/// Meta/package.rds with $Built$Platform set to <platform> where it is not
/// empty
pub const rds_script =
    \\a <- commandArgs(TRUE); lib <- a[1]; plat <- a[2]
    \\for (p in a[-(1:2)]) {
    \\  m <- file.path(lib, p, "Meta", "package.rds"); if (!file.exists(m)) next
    \\  r <- readRDS(m); if (!nzchar(r$Built$Platform)) next
    \\  r$Built$Platform <- plat; saveRDS(r, m)
    \\}
;

/// DESCRIPTION's text with the Built field's platform `platform`; null when
/// there is no Built field or its platform is empty (no native code). A
/// field's continuation lines (starting with a space or a tab) are part of
/// its value, and the field is written back on one line.
pub fn description(a: mem.Allocator, text: []const u8, platform: []const u8) !?[]const u8 {
    const key = "Built:";
    var start: usize = 0;
    while (start < text.len) {
        const eol = mem.indexOfScalarPos(u8, text, start, '\n') orelse text.len;
        if (mem.startsWith(u8, text[start..eol], key)) {
            // the field's lines: this one and its continuations
            var end = eol;
            var value: std.ArrayList(u8) = .empty;
            try value.appendSlice(a, mem.trim(u8, text[start + key.len .. eol], " \t\r"));
            while (end < text.len and end + 1 < text.len and (text[end + 1] == ' ' or text[end + 1] == '\t')) {
                const next = mem.indexOfScalarPos(u8, text, end + 1, '\n') orelse text.len;
                try value.append(a, ' ');
                try value.appendSlice(a, mem.trim(u8, text[end + 1 .. next], " \t\r"));
                end = next;
            }
            var parts: std.ArrayList([]const u8) = .empty;
            var it = mem.splitSequence(u8, value.items, "; ");
            while (it.next()) |x| try parts.append(a, x);
            if (parts.items.len < 2 or parts.items[1].len == 0) return null;
            parts.items[1] = platform;
            const joined = try mem.join(a, "; ", parts.items);
            return try mem.concat(a, u8, &.{ text[0..start], key, " ", joined, text[end..] });
        }
        start = eol + 1;
    }
    return null;
}

/// <library>/<package>/DESCRIPTION's Built platform set to `platform`
/// (`description`); false, the file untouched, when it has none to set
/// or there is no DESCRIPTION (library/translations)
pub fn rewriteDescription(io: Io, a: mem.Allocator, library: Io.Dir, package: []const u8, platform: []const u8) !bool {
    const sub = try std.fmt.allocPrint(a, "{s}/DESCRIPTION", .{package});
    const text = library.readFileAlloc(io, sub, a, .limited(4 << 20)) catch |err| switch (err) {
        error.FileNotFound => return false,
        else => return err,
    };
    const out = (try description(a, text, platform)) orelse return false;
    try library.writeFile(io, .{ .sub_path = sub, .data = out });
    return true;
}

test description {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const plat = "wasm32-unknown-emscripten";
    const native = "Package: x\nVersion: 1.0\nBuilt: R 4.6.2; x86_64-pc-linux-gnu; 2026-12-16 18:23:45 UTC;\n  unix\nNeedsCompilation: yes\n";
    try std.testing.expectEqualStrings(
        "Package: x\nVersion: 1.0\nBuilt: R 4.6.2; wasm32-unknown-emscripten; 2026-12-16 18:23:45 UTC; unix\nNeedsCompilation: yes\n",
        (try description(a, native, plat)).?,
    );
    // one line, last in the file, no final newline
    try std.testing.expectEqualStrings(
        "Package: y\nBuilt: R 4.6.2; wasm32-unknown-emscripten; 2026-12-16 18:23:45 UTC; unix",
        (try description(a, "Package: y\nBuilt: R 4.6.2; aarch64-apple-darwin20; 2026-12-16 18:23:45 UTC; unix", plat)).?,
    );
    // no native code, no Built field, a Built-like key: untouched
    try std.testing.expect(try description(a, "Package: z\nBuilt: R 4.6.2; ; 2026-12-16 18:23:45 UTC; unix\n", plat) == null);
    try std.testing.expect(try description(a, "Package: z\nVersion: 1\n", plat) == null);
    try std.testing.expect(try description(a, "Package: z\nBuiltBy: R 4.6.2; x; y; unix\n", plat) == null);
}
