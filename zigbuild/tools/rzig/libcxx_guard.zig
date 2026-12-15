//! conda-forge's shared libc++ (register ZT-060, M-16 c). conda-forge's
//! zig (feedstock patch Lld.zig-prefer-shared-libcxx) links a shared
//! libc++ in place of zig's static one, only for darwin targets, only in
//! its macOS-host binaries, and only when ZIG_LIBCXX is exactly `shared`;
//! it then looks for a Mach-O libc++ in the -L directories and in <zig
//! lib dir>/../../lib (settled C-2). conda-forge's activation sets
//! ZIG_LIBCXX=shared whenever CONDA_BUILD is set, so a recipe build's
//! package linked `@rpath/libc++.1.dylib` (r-zig T68, libs LZ-25).
//! Upstream zig never does, and linux-64 conda-forge zig has no such
//! patch.
//!
//! So rzig removes ZIG_LIBCXX from the environment of every zig it runs
//! (`unset`, main.zig): the patch then never acts, whatever the -L
//! directories or <zig lib dir>/../../lib hold. It replaces the libc++
//! mirror rzig and build.zig gave zig as its lib dir until wave 18, which
//! defeated only the ../../lib probe (verified on omicron, osx-arm64:
//! with ZIG_LIBCXX unset a C++ package links zig's static libc++ with no
//! mirror). A no-op with upstream zig and on linux. And the
//! tripwire (`afterLink`, after every macOS link rzig waits for): an
//! image rzig linked that loads a shared libc++ or libc++abi fails the
//! link and is removed, so a way around the unset (another variable, a
//! later patch) shows at the link, not when a user loads the package.
//! It is the libc++ part of flang's load-dependency allowlist (FP-41); a
//! package's other load dependencies are its own.
const std = @import("std");
const mem = std.mem;
const Io = std.Io;
const Allocator = mem.Allocator;
const Ctx = @import("Ctx.zig");
const bindcheck = @import("bindcheck.zig");

/// The variable conda-forge's patch reads.
pub const variable = "ZIG_LIBCXX";

/// ZIG_LIBCXX removed from `ctx.env`, the environment main.zig hands
/// zig. Whether it was there (main.zig then passes `ctx.env` to zig).
pub fn unset(ctx: *Ctx) bool {
    return ctx.env.swapRemove(variable);
}

/// Whether a load command's library name is libc++'s or libc++abi's
/// (`libc++.1.dylib`, `@rpath/libc++.1.dylib`, `/usr/lib/libc++abi.dylib`).
pub fn isLibcxx(name: []const u8) bool {
    const base = if (mem.findScalarLast(u8, name, '/')) |i| name[i + 1 ..] else name;
    return mem.startsWith(u8, base, "libc++.") or mem.startsWith(u8, base, "libc++abi.");
}

/// The shared libc++ libraries the images of Mach-O file data `d` load,
/// as named; none for other data.
pub fn sharedLibcxx(a: Allocator, d: []const u8) bindcheck.Error![]const []const u8 {
    var out: std.ArrayList([]const u8) = .empty;
    if (!bindcheck.isMachO(d)) return out.items;
    for (try bindcheck.slices(a, d)) |s| {
        const img = try bindcheck.parse(a, s);
        if (!img.linkable()) continue;
        for (img.dylibs) |n| if (isLibcxx(n)) try out.append(a, n);
    }
    return out.items;
}

/// After a macOS link that exited 0: 1 when `out` loads a shared libc++
/// (the output removed, why on stderr), else 0. An output that cannot be
/// read or parsed, or is no Mach-O image, passes: bindcheck.afterLink
/// says so when it checks.
pub fn afterLink(ctx: *Ctx, out: []const u8) u8 {
    var arena: std.heap.ArenaAllocator = .init(std.heap.page_allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const data = Io.Dir.cwd().readFileAlloc(ctx.io, out, a, .unlimited) catch return 0;
    const found = sharedLibcxx(a, data) catch return 0;
    if (found.len == 0) return 0;
    ctx.warn("error: {s} loads a shared libc++ ({s}); rzig links zig's static libc++ (register M-16: conda-forge's zig links the shared one when {s}=shared, which rzig unsets for zig)", .{ out, found[0], variable });
    Io.Dir.cwd().deleteFile(ctx.io, out) catch |err| ctx.warn("cannot remove {s}: {t}", .{ out, err });
    ctx.warn("{s} removed", .{out});
    return 1;
}

// ---------------------------------------------------------------------------

const testing = std.testing;
const testutil = @import("testutil.zig");

/// `img` with the name of its first load command renamed to `name`, in
/// place (no longer than the old name).
fn renameFirstDylib(img: []u8, name: []const u8) !void {
    const ncmds = mem.readInt(u32, img[16..20], .little);
    var p: usize = 32;
    for (0..ncmds) |_| {
        const cmd = mem.readInt(u32, img[p..][0..4], .little);
        const size = mem.readInt(u32, img[p + 4 ..][0..4], .little);
        if (cmd == 0xC) {
            const off = mem.readInt(u32, img[p + 8 ..][0..4], .little);
            const field = img[p + off .. p + size];
            const old_len = mem.findScalar(u8, field, 0).?;
            try testing.expect(name.len <= old_len);
            @memset(field, 0);
            @memcpy(field[0..name.len], name);
            return;
        }
        p += size;
    }
    return error.NoLoadDylib;
}

test isLibcxx {
    for ([_][]const u8{ "libc++.1.dylib", "@rpath/libc++.1.dylib", "/usr/lib/libc++.1.dylib", "@rpath/libc++abi.1.dylib", "/usr/lib/libc++abi.dylib", "libc++.so.1" }) |n| try testing.expect(isLibcxx(n));
    for ([_][]const u8{ "/usr/lib/libSystem.B.dylib", "@rpath/libR.dylib", "@rpath/libc++fs.a", "/x/libc++.1.dylib/libz.dylib", "libcurl.4.dylib" }) |n| try testing.expect(!isLibcxx(n));
}

test "unset: ZIG_LIBCXX gone from zig's environment, whatever its value; nothing else touched" {
    var f: testutil.Fixture = undefined;
    try f.init(.macos);
    defer f.deinit();
    try testing.expect(!unset(&f.ctx));
    for ([_][]const u8{ "shared", "static", "" }) |v| {
        try f.env.put(variable, v);
        try f.env.put("CONDA_BUILD", "1");
        try testing.expect(unset(&f.ctx));
        try testing.expect(f.env.get(variable) == null);
        try testing.expectEqualStrings("1", f.env.get("CONDA_BUILD").?);
    }
}

test "the load commands: libSystem in every fixture image, the libc++ one found when renamed in" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    for ([_][]const u8{ @embedFile("testdata/macho-plain-arm64.so"), @embedFile("testdata/macho-hidden-x64.so") }) |fx| {
        const img = try bindcheck.parse(a, fx);
        var system = false;
        for (img.dylibs) |n| {
            if (mem.endsWith(u8, n, "libSystem.B.dylib")) system = true;
        }
        try testing.expect(system);
        try testing.expectEqual(0, (try sharedLibcxx(a, fx)).len);
        const copy = try a.dupe(u8, fx);
        try renameFirstDylib(copy, "@rpath/libc++.1.dylib");
        const found = try sharedLibcxx(a, copy);
        try testing.expectEqual(1, found.len);
        try testing.expectEqualStrings("@rpath/libc++.1.dylib", found[0]);
    }
    // other data: none
    try testing.expectEqual(0, (try sharedLibcxx(a, "not an image\n")).len);
    try testing.expectEqual(0, (try sharedLibcxx(a, @embedFile("testdata/f-g-macos.o"))).len);
}

test "afterLink: an image that loads a shared libc++ fails the link and is removed; others pass" {
    var f: testutil.Fixture = undefined;
    try f.init(.macos);
    defer f.deinit();
    const c = &f.ctx;
    const out = f.path("pkg.so");
    const fx = @embedFile("testdata/macho-hidden-arm64.so");
    try f.write("pkg.so", fx, .default_file);
    try testing.expectEqual(0, afterLink(c, out));
    try testing.expect(c.exists(out));
    try testing.expectEqualStrings("", f.takeWarnings());
    const bad = try c.arena.dupe(u8, fx);
    try renameFirstDylib(bad, "@rpath/libc++.1.dylib");
    try f.write("pkg.so", bad, .default_file);
    try testing.expectEqual(1, afterLink(c, out));
    try testing.expect(!c.exists(out));
    const w = f.takeWarnings();
    try testing.expect(mem.find(u8, w, "error: ") != null);
    try testing.expect(mem.find(u8, w, "@rpath/libc++.1.dylib") != null);
    try testing.expect(mem.find(u8, w, "M-16") != null);
    try testing.expect(mem.find(u8, w, "removed") != null);
    // no output, a text file, a truncated image: pass, quiet
    try testing.expectEqual(0, afterLink(c, f.path("none.so")));
    try f.write("pkg.so", "not an image\n", .default_file);
    try testing.expectEqual(0, afterLink(c, out));
    try f.write("pkg.so", fx[0..200], .default_file);
    try testing.expectEqual(0, afterLink(c, out));
    try testing.expectEqualStrings("", f.takeWarnings());
}
