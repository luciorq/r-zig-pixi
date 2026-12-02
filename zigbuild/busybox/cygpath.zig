//! cygpath for the build tools on Windows (b15 decision ND-D5 a, from the
//! census of CRAN's and Bioconductor's Windows build scripts, ND-6): 8
//! packages call MSYS2's cygpath. 7 guard the call (`command -v cygpath`,
//! `|| echo`) or call it in a developer branch (arrow's ARROW_HOME), and
//! smoothbp's Makevars.win does not: `$(shell cygpath -m "$(CURDIR)")`,
//! an empty path without one. This is the part of cygpath those scripts
//! use, on drive paths, without MSYS2's mount table (there is none):
//!
//!   cygpath [-u|-w|-m] [-a] [-p] [--] PATH...
//!
//! one line per PATH. -w: C:\dir\file; -m: C:/dir/file; -u (the default):
//! the path as busybox's sh spells it, which is C:/dir/file too (its pwd's
//! form: busybox-w32 has no /c/dir of its own, and its applets read none,
//! b14-l4 D30), so a script that converts with -u and hands the result to
//! cp or to a native program gets a path both read. An MSYS2 drive path
//! /c/dir is C:/dir (C:\dir with -w); any other path keeps its form, its
//! separators turned (no mount table: /usr/bin stays /usr/bin). -a: an
//! absolute path, from the current directory (Windows' GetFullPathNameW,
//! which also takes out . and ..). -p: PATH is a list, `;`-separated (or
//! `:`-separated when it has no `;`, a drive's colon kept), written back
//! `;`-separated, the separator busybox's sh and native programs read.
//! Long options --unix, --windows, --mixed, --absolute, --path. Anything
//! else, or an empty PATH, is an error (exit 1), as cygpath's.
//!
//! std only, Windows' kernel32 only; built by zigbuild/busybox/build.zig
//! (the `cygpath` artifact) for the busybox exe's target. `convert` and
//! `convertList` are tested on any host (toolchain-test).
const std = @import("std");
const builtin = @import("builtin");
const mem = std.mem;

pub const Mode = enum { unix, windows, mixed };

/// `path` (WTF-8) in `mode`, with `absolute` applied by the caller first
/// (main: GetFullPathNameW). Null for an empty path.
pub fn convert(gpa: mem.Allocator, path: []const u8, mode: Mode) !?[]u8 {
    if (path.len == 0) return null;
    var out: std.ArrayList(u8) = .empty;
    errdefer out.deinit(gpa);
    const sep: u8 = if (mode == .windows) '\\' else '/';
    var rest = path;
    if (msysDrive(path)) |letter| {
        try out.appendSlice(gpa, &.{ std.ascii.toUpper(letter), ':', sep });
        rest = if (path.len > 3) path[3..] else "";
    }
    for (rest) |c| try out.append(gpa, if (c == '/' or c == '\\') sep else c);
    return try out.toOwnedSlice(gpa);
}

/// The drive letter of an MSYS2 drive path, "/c" or "/c/...".
pub fn msysDrive(path: []const u8) ?u8 {
    if (path.len < 2 or path[0] != '/' or !std.ascii.isAlphabetic(path[1])) return null;
    if (path.len > 2 and path[2] != '/' and path[2] != '\\') return null;
    return path[1];
}

/// Whether `list[i]` is a drive's colon: a letter starting an entry,
/// followed by a separator or the end.
fn driveColon(list: []const u8, i: usize) bool {
    if (i == 0 or !std.ascii.isAlphabetic(list[i - 1])) return false;
    if (i >= 2 and list[i - 2] != ':' and list[i - 2] != ';') return false;
    return i + 1 == list.len or list[i + 1] == '/' or list[i + 1] == '\\';
}

/// The entries of a path list: `;`-separated, or `:`-separated when it has
/// no `;` (a drive's colon is no separator). Empty entries are left out.
pub fn splitList(gpa: mem.Allocator, list: []const u8) ![]const []const u8 {
    var parts: std.ArrayList([]const u8) = .empty;
    errdefer parts.deinit(gpa);
    const semi = mem.indexOfScalar(u8, list, ';') != null;
    var start: usize = 0;
    for (list, 0..) |c, i| {
        const is_sep = if (semi) c == ';' else c == ':' and !driveColon(list, i);
        if (!is_sep) continue;
        if (i > start) try parts.append(gpa, list[start..i]);
        start = i + 1;
    }
    if (list.len > start) try parts.append(gpa, list[start..]);
    return parts.toOwnedSlice(gpa);
}

/// A path list in `mode`, `;`-separated.
pub fn convertList(gpa: mem.Allocator, list: []const u8, mode: Mode) ![]u8 {
    const parts = try splitList(gpa, list);
    defer gpa.free(parts);
    var out: std.ArrayList(u8) = .empty;
    errdefer out.deinit(gpa);
    for (parts, 0..) |p, i| {
        if (i > 0) try out.append(gpa, ';');
        const c = (try convert(gpa, p, mode)).?;
        defer gpa.free(c);
        try out.appendSlice(gpa, c);
    }
    return out.toOwnedSlice(gpa);
}

/// What the options ask for.
pub const Options = struct {
    mode: Mode = .unix,
    absolute: bool = false,
    list: bool = false,
    /// Index of the first PATH in the arguments.
    first: usize,
};

pub const OptionError = error{ UnknownOption, NoPath };

/// The options before the first PATH (`--` ends them), `args` without
/// argv[0].
pub fn parseOptions(args: []const []const u8) OptionError!Options {
    var o: Options = .{ .first = args.len };
    for (args, 0..) |a, i| {
        if (mem.eql(u8, a, "--")) {
            o.first = i + 1;
            break;
        }
        if (a.len < 2 or a[0] != '-') {
            o.first = i;
            break;
        }
        if (a[1] == '-') {
            const long = a[2..];
            if (mem.eql(u8, long, "unix")) o.mode = .unix else if (mem.eql(u8, long, "windows")) o.mode = .windows else if (mem.eql(u8, long, "mixed")) o.mode = .mixed else if (mem.eql(u8, long, "absolute")) o.absolute = true else if (mem.eql(u8, long, "path")) o.list = true else return error.UnknownOption;
            continue;
        }
        for (a[1..]) |c| switch (c) {
            'u' => o.mode = .unix,
            'w' => o.mode = .windows,
            'm' => o.mode = .mixed,
            'a' => o.absolute = true,
            'p' => o.list = true,
            else => return error.UnknownOption,
        };
    }
    if (o.first >= args.len) return error.NoPath;
    return o;
}

// --- Windows -------------------------------------------------------------

const win = struct {
    const HANDLE = *anyopaque;
    extern "kernel32" fn GetFullPathNameW(name: [*:0]const u16, size: u32, buf: [*]u16, file: ?*?[*:0]u16) callconv(.winapi) u32;
    extern "kernel32" fn GetStdHandle(which: u32) callconv(.winapi) ?HANDLE;
    extern "kernel32" fn WriteFile(h: HANDLE, buf: [*]const u8, n: u32, written: ?*u32, overlapped: ?*anyopaque) callconv(.winapi) i32;
};

fn write(which: i32, bytes: []const u8) void {
    const h = win.GetStdHandle(@bitCast(which)) orelse return;
    var rest = bytes;
    while (rest.len > 0) {
        var n: u32 = 0;
        if (win.WriteFile(h, rest.ptr, @intCast(@min(rest.len, 1 << 20)), &n, null) == 0 or n == 0) return;
        rest = rest[n..];
    }
}

/// `path`, absolute (GetFullPathNameW), as WTF-8; an MSYS2 drive path is
/// made C:/... first.
fn absolute(gpa: mem.Allocator, path: []const u8) ![]u8 {
    const drive = (try convert(gpa, path, .mixed)).?;
    defer gpa.free(drive);
    const w = try std.unicode.wtf8ToWtf16LeAllocZ(gpa, drive);
    defer gpa.free(w);
    var buf: [32768]u16 = undefined;
    const n = win.GetFullPathNameW(w.ptr, buf.len, &buf, null);
    if (n == 0 or n >= buf.len) return error.CannotMakeAbsolute;
    return std.unicode.wtf16LeToWtf8Alloc(gpa, buf[0..n]);
}

pub fn main(init: std.process.Init.Minimal) u8 {
    if (builtin.os.tag != .windows) @compileError("this cygpath is a Windows program");
    var arena_state: std.heap.ArenaAllocator = .init(std.heap.page_allocator);
    const arena = arena_state.allocator();
    const all = init.args.toSlice(arena) catch return fail("cannot read its arguments");
    const args = all[1..];
    const o = parseOptions(args) catch |err| switch (err) {
        error.UnknownOption => return fail("an unknown option (this cygpath knows -u, -w, -m, -a and -p)"),
        error.NoPath => return fail("no path given"),
    };
    var out: std.ArrayList(u8) = .empty;
    for (args[o.first..]) |a| {
        if (a.len == 0) return fail("can't convert empty path");
        if (o.list) {
            const parts = splitList(arena, a) catch return fail("out of memory");
            for (parts, 0..) |p, i| {
                if (i > 0) out.append(arena, ';') catch return fail("out of memory");
                const src = if (o.absolute) (absolute(arena, p) catch return fail("cannot make a path absolute")) else p;
                out.appendSlice(arena, (convert(arena, src, o.mode) catch return fail("out of memory")).?) catch return fail("out of memory");
            }
        } else {
            const src = if (o.absolute) (absolute(arena, a) catch return fail("cannot make a path absolute")) else a;
            out.appendSlice(arena, (convert(arena, src, o.mode) catch return fail("out of memory")).?) catch return fail("out of memory");
        }
        out.append(arena, '\n') catch return fail("out of memory");
    }
    write(-11, out.items);
    return 0;
}

fn fail(comptime what: []const u8) u8 {
    write(-12, "cygpath: " ++ what ++ "\n");
    return 1;
}

// --- tests (any host) ------------------------------------------------------

fn expectConvert(want: []const u8, path: []const u8, mode: Mode) !void {
    const got = (try convert(std.testing.allocator, path, mode)).?;
    defer std.testing.allocator.free(got);
    try std.testing.expectEqualStrings(want, got);
}

test "convert: drive paths in the three forms" {
    try expectConvert("C:/Users/r z/pkg", "/c/Users/r z/pkg", .unix);
    try expectConvert("C:/Users/r z/pkg", "/c/Users/r z/pkg", .mixed);
    try expectConvert("C:\\Users\\r z\\pkg", "/c/Users/r z/pkg", .windows);
    try expectConvert("C:/", "/c", .mixed);
    try expectConvert("D:\\", "/d/", .windows);
    try expectConvert("C:/a/b", "C:\\a\\b", .unix);
    try expectConvert("c:/a/b", "c:\\a\\b", .mixed);
    try expectConvert("C:\\a\\b", "C:/a/b", .windows);
}

test "convert: other paths keep their form, separators turned" {
    try expectConvert("/usr/bin", "/usr/bin", .unix);
    try expectConvert("\\usr\\bin", "/usr/bin", .windows);
    try expectConvert("/cd/x", "/cd/x", .mixed);
    try expectConvert("src/a.c", "src\\a.c", .mixed);
    try expectConvert("\\\\server\\share\\x", "//server/share/x", .windows);
    try expectConvert("/", "/", .mixed);
    try std.testing.expect(try convert(std.testing.allocator, "", .unix) == null);
}

test "splitList and convertList: ; or :, a drive's colon kept" {
    const a = std.testing.allocator;
    const got = try convertList(a, "C:\\a;/c/b;;rel", .mixed);
    defer a.free(got);
    try std.testing.expectEqualStrings("C:/a;C:/b;rel", got);
    const posix = try convertList(a, "/c/a:/d/b:C:/x:/usr/bin", .windows);
    defer a.free(posix);
    try std.testing.expectEqualStrings("C:\\a;D:\\b;C:\\x;\\usr\\bin", posix);
    const one = try convertList(a, "C:/only", .unix);
    defer a.free(one);
    try std.testing.expectEqualStrings("C:/only", one);
}

test "parseOptions" {
    const o = try parseOptions(&.{ "-am", "x" });
    try std.testing.expectEqual(Mode.mixed, o.mode);
    try std.testing.expect(o.absolute and !o.list);
    try std.testing.expectEqual(@as(usize, 1), o.first);
    const p = try parseOptions(&.{ "--windows", "-p", "--", "-x" });
    try std.testing.expectEqual(Mode.windows, p.mode);
    try std.testing.expect(p.list);
    try std.testing.expectEqual(@as(usize, 3), p.first);
    try std.testing.expectEqual(Mode.unix, (try parseOptions(&.{"/c/x"})).mode);
    try std.testing.expectError(error.UnknownOption, parseOptions(&.{ "-l", "x" }));
    try std.testing.expectError(error.NoPath, parseOptions(&.{"-m"}));
}
