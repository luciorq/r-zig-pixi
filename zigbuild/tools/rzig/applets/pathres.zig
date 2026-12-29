//! pathres: canonical paths, for realpath and readlink -f/-e/-m. Walks a
//! path component by component through the context's directory, looking
//! at each prefix with lstat and reading symbolic links itself, so that
//! the result is the same on every OS and a path that does not exist can
//! still be made absolute (-m). Results use `/` as separator, on Windows
//! too (`C:/dir/file`), and have no trailing separator except a root.
//!
//! Modes: `existing` (every component must exist), `all_but_last` (the
//! default of realpath and readlink -f: only the last may be missing),
//! `missing` (none need exist; `..` after a missing name takes it off
//! again). `symlinks = false` is realpath -s: names are looked at, but
//! links are not followed, only `.` and `..` are taken out. `logical` is
//! realpath -L: `..` is taken out lexically before links are followed.
//! Following more than 40 links in one path is `error.SymLinkLoop`. An
//! empty path is `error.FileNotFound`, as for gnulib's realpath.
//!
//! A trailing separator says "a directory": it is an error for an
//! existing file (`error.NotDir`), except in mode `missing`.
const std = @import("std");
const builtin = @import("builtin");
const Io = std.Io;
const Allocator = std.mem.Allocator;
const applet = @import("applet.zig");

pub const Mode = enum { all_but_last, existing, missing };

pub const Options = struct {
    mode: Mode = .all_but_last,
    symlinks: bool = true,
    logical: bool = false,
};

const win = builtin.os.tag == .windows;
const max_links = 40;

pub fn isSep(c: u8) bool {
    return c == '/' or (win and c == '\\');
}

/// The length of the root at the start of `path` (`/`, `C:\`, `\\server\share\`); 0 when
/// the path has none.
fn rootLen(path: []const u8) usize {
    if (win) {
        if (path.len >= 3 and path[1] == ':' and isSep(path[2]) and std.ascii.isAlphabetic(path[0])) return 3;
        if (path.len >= 3 and isSep(path[0]) and isSep(path[1]) and !isSep(path[2])) {
            var i: usize = 2;
            var parts: u8 = 0;
            while (parts < 2 and i < path.len) : (parts += 1) {
                while (i < path.len and !isSep(path[i])) i += 1;
                if (i < path.len) i += 1;
            }
            return i;
        }
        return 0;
    }
    return if (path.len > 0 and path[0] == '/') 1 else 0;
}

pub fn isAbsolute(path: []const u8) bool {
    if (win) return path.len > 0 and (isSep(path[0]) or rootLen(path) > 0);
    return rootLen(path) > 0;
}

fn tokens(text: []const u8) std.mem.TokenIterator(u8, .any) {
    return std.mem.tokenizeAny(u8, text, if (win) "/\\" else "/");
}

/// The root of `text` as it is written in a result: separators as `/`.
fn appendRoot(arena: Allocator, res: *std.ArrayList(u8), text: []const u8) !usize {
    const n = rootLen(text);
    for (text[0..n]) |c| try res.append(arena, if (isSep(c)) '/' else c);
    // "//" at the start of a posix path is "/"; a root without a last separator gets one
    if (win and n > 0 and res.items[n - 1] != '/') try res.append(arena, '/');
    return res.items.len;
}

fn dropLastComponent(res: *std.ArrayList(u8), root: usize) void {
    var i = res.items.len;
    while (i > root and res.items[i - 1] != '/') i -= 1;
    res.shrinkRetainingCapacity(if (i > root) i - 1 else root);
}

/// The directory of the context as an absolute path with `/` separators.
fn cwdPath(ctx: *applet.Ctx) ![]const u8 {
    var buf: [Io.Dir.max_path_bytes]u8 = undefined;
    const n = try ctx.cwd.realPath(ctx.io, &buf);
    var p = buf[0..n];
    if (win) {
        if (std.mem.startsWith(u8, p, "\\\\?\\UNC\\")) {
            const out = try ctx.arena.dupe(u8, p[6..]);
            out[0] = '\\';
            p = out;
        } else if (std.mem.startsWith(u8, p, "\\\\?\\") and p.len > 6 and p[5] == ':') p = p[4..];
    }
    const out = try ctx.arena.dupe(u8, p);
    if (win) std.mem.replaceScalar(u8, out, '\\', '/');
    return out;
}

/// `..` and `.` taken out of `path` by text alone (leading `..` of a relative path stay).
fn collapse(arena: Allocator, path: []const u8) ![]const u8 {
    var stack: std.ArrayList([]const u8) = .empty;
    var it = tokens(path);
    while (it.next()) |c| {
        if (std.mem.eql(u8, c, ".")) continue;
        if (std.mem.eql(u8, c, "..")) {
            if (stack.items.len > 0 and !std.mem.eql(u8, stack.items[stack.items.len - 1], "..")) {
                _ = stack.pop();
                continue;
            }
            if (isAbsolute(path) and stack.items.len == 0) continue;
        }
        try stack.append(arena, c);
    }
    var out: std.ArrayList(u8) = .empty;
    // on Windows "/dir" and "\dir" have no drive and no rootLen, but are rooted: the one separator stays
    const n = if (win and rootLen(path) == 0 and path.len > 0 and isSep(path[0])) 1 else rootLen(path);
    for (path[0..n]) |c| try out.append(arena, if (isSep(c)) '/' else c);
    for (stack.items, 0..) |c, i| {
        if (i > 0) try out.append(arena, '/');
        try out.appendSlice(arena, c);
    }
    // a path made of nothing but `.` and `..` pairs is the current directory
    if (out.items.len == 0) try out.append(arena, '.');
    return out.items;
}

fn pushComponents(arena: Allocator, pending: *std.ArrayList([]const u8), text: []const u8) !void {
    var list: std.ArrayList([]const u8) = .empty;
    var it = tokens(text);
    while (it.next()) |c| try list.append(arena, c);
    var i = list.items.len;
    while (i > 0) {
        i -= 1;
        try pending.append(arena, list.items[i]);
    }
}

pub fn canonicalize(ctx: *applet.Ctx, input: []const u8, o: Options) ![]const u8 {
    const arena = ctx.arena;
    const io = ctx.io;
    if (input.len == 0) return error.FileNotFound;
    const path = if (o.logical) try collapse(arena, input) else input;
    const want_dir = isSep(input[input.len - 1]);
    var res: std.ArrayList(u8) = .empty;
    var root: usize = 0;
    var rest: []const u8 = path;
    if (rootLen(path) > 0) {
        root = try appendRoot(arena, &res, path);
        rest = path[rootLen(path)..];
    } else {
        const cwd = try cwdPath(ctx);
        try res.appendSlice(arena, cwd);
        root = @max(rootLen(cwd), 1);
        // "\dir" on Windows: the drive of the current directory
        if (win and path.len > 0 and isSep(path[0])) res.shrinkRetainingCapacity(root);
        if (res.items.len > root and res.items[res.items.len - 1] == '/') res.shrinkRetainingCapacity(res.items.len - 1);
    }
    var pending: std.ArrayList([]const u8) = .empty;
    try pushComponents(arena, &pending, rest);
    var links: u32 = 0;
    // The component before this one is a file: below it a look says "not a
    // directory". Linux says so; macOS and the BSDs' stat gives ENOTDIR too,
    // but Zig's std maps it to FileNotFound there, so we know it ourselves.
    var prev_nondir = false;
    while (pending.pop()) |c| {
        if (std.mem.eql(u8, c, ".")) continue;
        if (std.mem.eql(u8, c, "..")) {
            dropLastComponent(&res, root);
            prev_nondir = false;
            continue;
        }
        const mark = res.items.len;
        if (res.items.len > root) try res.append(arena, '/');
        try res.appendSlice(arena, c);
        const more = pending.items.len > 0;
        if (ctx.cwd.statFile(io, res.items, .{ .follow_symlinks = false })) |st| {
            if (st.kind == .sym_link and o.symlinks) {
                links += 1;
                if (links > max_links) return error.SymLinkLoop;
                var buf: [Io.Dir.max_path_bytes]u8 = undefined;
                const n = try ctx.cwd.readLink(io, res.items, &buf);
                if (n == 0) return error.FileNotFound;
                const target = try arena.dupe(u8, buf[0..n]);
                res.shrinkRetainingCapacity(mark);
                prev_nondir = false;
                if (rootLen(target) > 0) {
                    res.clearRetainingCapacity();
                    root = try appendRoot(arena, &res, target);
                    try pushComponents(arena, &pending, target[rootLen(target)..]);
                } else {
                    // "\x" on Windows has no drive: it is on the one we are on
                    if (isAbsolute(target)) res.shrinkRetainingCapacity(root);
                    try pushComponents(arena, &pending, target);
                }
                continue;
            }
            // a file with components after it is only an error when one of them has to be looked at:
            // the look at it says "not a directory" (`file/..` is its parent, as gnulib's realpath has it)
            prev_nondir = st.kind != .directory and st.kind != .sym_link;
        } else |e0| switch (e0) {
            error.FileNotFound, error.NotDir => {
                const err: anyerror = if (e0 == error.FileNotFound and prev_nondir) error.NotDir else e0;
                prev_nondir = false;
                switch (o.mode) {
                    .missing => {},
                    .all_but_last => if (more or err == error.NotDir) return err,
                    // Windows: `realpath -e prog` is there when `prog.exe` is (fsmode.exeFile); the name stays `prog`
                    .existing => if (more or !win or !@import("fsmode.zig").exeFile(io, arena, ctx.cwd, res.items).added) return err,
                }
            },
            else => return e0,
        }
    }
    if (want_dir and o.mode != .missing and res.items.len > root) {
        if (ctx.cwd.statFile(io, res.items, .{})) |st| {
            if (st.kind != .directory) return error.NotDir;
        } else |err| switch (err) {
            error.FileNotFound => if (o.mode == .existing) return err,
            else => return err,
        }
    }
    return res.items;
}

/// Whether the canonical path `path` is `base` or below it.
pub fn isWithin(path: []const u8, base: []const u8) bool {
    var a = tokens(path);
    var b = tokens(base);
    if (!sameRoot(path, base)) return false;
    while (b.next()) |bc| {
        const ac = a.next() orelse return false;
        if (!sameName(ac, bc)) return false;
    }
    return true;
}

fn sameName(a: []const u8, b: []const u8) bool {
    return if (win) std.ascii.eqlIgnoreCase(a, b) else std.mem.eql(u8, a, b);
}

fn sameRoot(a: []const u8, b: []const u8) bool {
    // "//srv/share" and "//srv/share/" are one root; "C:/" and "c:\\" too
    const ra = std.mem.trimEnd(u8, a[0..rootLen(a)], "/\\");
    const rb = std.mem.trimEnd(u8, b[0..rootLen(b)], "/\\");
    return if (win) std.ascii.eqlIgnoreCase(ra, rb) else std.mem.eql(u8, ra, rb);
}

/// `path` as seen from the directory `base`, both canonical and absolute:
/// "." for the same place, "../x" for a path beside it. A path on another
/// root (drive) is returned as it is.
pub fn relative(arena: Allocator, path: []const u8, base: []const u8) ![]const u8 {
    if (!sameRoot(path, base)) return path;
    var a: std.ArrayList([]const u8) = .empty;
    var b: std.ArrayList([]const u8) = .empty;
    var it = tokens(path);
    while (it.next()) |c| try a.append(arena, c);
    it = tokens(base);
    while (it.next()) |c| try b.append(arena, c);
    var common: usize = 0;
    while (common < a.items.len and common < b.items.len and sameName(a.items[common], b.items[common])) common += 1;
    var out: std.ArrayList(u8) = .empty;
    var k = common;
    while (k < b.items.len) : (k += 1) {
        if (out.items.len > 0) try out.append(arena, '/');
        try out.appendSlice(arena, "..");
    }
    for (a.items[common..]) |c| {
        if (out.items.len > 0) try out.append(arena, '/');
        try out.appendSlice(arena, c);
    }
    if (out.items.len == 0) try out.append(arena, '.');
    return out.items;
}

const testing = std.testing;

const Fixture = struct {
    arena_state: std.heap.ArenaAllocator,
    tmp: testing.TmpDir,
    env: std.process.Environ.Map,
    in: Io.Reader,
    out: Io.Writer.Allocating,
    err: Io.Writer.Allocating,
    ctx: applet.Ctx,
    base: []const u8,

    fn init(f: *Fixture) !void {
        f.arena_state = .init(testing.allocator);
        const arena = f.arena_state.allocator();
        f.tmp = testing.tmpDir(.{ .iterate = true });
        f.env = .init(arena);
        f.in = .fixed("");
        f.out = .init(arena);
        f.err = .init(arena);
        f.ctx = .{ .io = testing.io, .arena = arena, .env = &f.env, .name = "t", .in = &f.in, .out = &f.out.writer, .err = &f.err.writer, .cwd = f.tmp.dir };
        f.base = try cwdPath(&f.ctx);
    }

    fn deinit(f: *Fixture) void {
        f.tmp.cleanup();
        f.arena_state.deinit();
    }

    /// `rel` below the directory, as the canonicalizer should print it.
    fn at(f: *Fixture, comptime rel: []const u8) ![]const u8 {
        return std.fmt.allocPrint(f.ctx.arena, "{s}{s}", .{ if (f.base.len > 1 and f.base[f.base.len - 1] == '/') f.base[0 .. f.base.len - 1] else f.base, rel });
    }

    fn canon(f: *Fixture, path: []const u8, o: Options) ![]const u8 {
        return canonicalize(&f.ctx, path, o);
    }
};

/// Whether a vector's path goes through one of the tree's symbolic links (not made on Windows), or has a name Windows reads as another.
fn usesLink(path: []const u8) bool {
    var it = std.mem.tokenizeScalar(u8, path, '/');
    while (it.next()) |t| {
        // not a link, but not for Windows either: a name that ends in a space or a dot is another name there
        if (!std.mem.eql(u8, t, ".") and !std.mem.eql(u8, t, "..") and (t[t.len - 1] == ' ' or t[t.len - 1] == '.')) return true;
        for ([_][]const u8{ "lnk", "lf", "dang", "lnk1", "lnk2", "up", "lslash", "deep", "abs" }) |l| if (std.mem.eql(u8, t, l)) return true;
    }
    return false;
}

fn tree(f: *Fixture) !void {
    const io = testing.io;
    const d = f.tmp.dir;
    try d.createDirPath(io, "d/sub");
    try d.createDirPath(io, "e");
    try d.createDirPath(io, "a/b/c");
    try d.writeFile(io, .{ .sub_path = "d/file", .data = "" });
    if (win) return; // symbolic links need a privilege most Windows users lack: the tests that use them gate on `win`
    try d.symLink(io, "d", "lnk", .{});
    try d.symLink(io, "d/file", "lf", .{});
    try d.symLink(io, "nowhere", "dang", .{});
    try d.symLink(io, "lnk2", "lnk1", .{});
    try d.symLink(io, "lnk1", "lnk2", .{});
    try d.symLink(io, "../d/sub", "e/up", .{});
    try d.symLink(io, "a/b/c", "deep", .{});
    try d.symLink(io, "d/", "lslash", .{});
}

test "the default mode: all but the last component must exist" {
    var f: Fixture = undefined;
    try f.init();
    defer f.deinit();
    try tree(&f);
    try testing.expectEqualStrings(try f.at("/d"), try f.canon("d", .{}));
    try testing.expectEqualStrings(try f.at("/d"), try f.canon("d/", .{}));
    try testing.expectEqualStrings(try f.at("/d"), try f.canon("./d//", .{}));
    try testing.expectEqualStrings(try f.at("/d/file"), try f.canon("d/file", .{}));
    try testing.expectError(error.NotDir, f.canon("d/file/", .{}));
    try testing.expectError(error.NotDir, f.canon("d/file/x", .{}));
    try testing.expectEqualStrings(try f.at("/d/nofile"), try f.canon("d/nofile", .{}));
    try testing.expectEqualStrings(try f.at("/d/nofile"), try f.canon("d/nofile/", .{}));
    try testing.expectError(error.FileNotFound, f.canon("d/nofile/x/y", .{}));
    try testing.expectError(error.FileNotFound, f.canon("nodir/x", .{}));
    try testing.expectError(error.FileNotFound, f.canon("", .{}));
    try testing.expectEqualStrings(f.base, try f.canon(".", .{}));
    try testing.expectEqualStrings(try f.at("/d"), try f.canon("./d/../d", .{}));
    try testing.expectEqualStrings(try f.at("/x"), try f.canon("d/../x", .{}));
    if (!win) try testing.expectEqualStrings(try f.at("/d"), try f.canon("lnk", .{}));
    if (!win) try testing.expectEqualStrings(try f.at("/d"), try f.canon("lnk/", .{}));
    if (!win) try testing.expectEqualStrings(try f.at("/d/sub"), try f.canon("lnk/sub", .{}));
    if (!win) try testing.expectEqualStrings(try f.at("/d/file"), try f.canon("lf", .{}));
    if (!win) try testing.expectError(error.NotDir, f.canon("lf/", .{}));
    if (!win) try testing.expectEqualStrings(try f.at("/nowhere"), try f.canon("dang", .{}));
    if (!win) try testing.expectEqualStrings(try f.at("/nowhere"), try f.canon("dang/", .{}));
    if (!win) try testing.expectError(error.FileNotFound, f.canon("dang/x", .{}));
    if (!win) try testing.expectError(error.FileNotFound, f.canon("dang/.", .{}));
    if (!win) try testing.expectError(error.FileNotFound, f.canon("dang/..", .{}));
    if (!win) try testing.expectError(error.SymLinkLoop, f.canon("lnk1", .{}));
    if (!win) try testing.expectEqualStrings(try f.at("/d/sub"), try f.canon("e/up", .{}));
    if (!win) try testing.expectEqualStrings(try f.at("/d"), try f.canon("e/up/..", .{}));
    if (!win) try testing.expectEqualStrings(try f.at("/d"), try f.canon("lslash", .{}));
    if (!win) try testing.expectEqualStrings(try f.at("/d"), try f.canon("lslash/", .{}));
    if (!win) {
        try testing.expectEqualStrings("/", try f.canon("/", .{}));
        try testing.expectEqualStrings("/", try f.canon("//", .{}));
        try testing.expectEqualStrings("/", try f.canon("/..", .{}));
        try testing.expectEqualStrings("/", try f.canon("/../..", .{}));
        try testing.expectEqualStrings("/a", try f.canon("//a/", .{}));
    }
}

test "Windows: both separators, a drive, the root of the current drive, a trailing separator" {
    if (!win) return error.SkipZigTest;
    var f: Fixture = undefined;
    try f.init();
    defer f.deinit();
    try tree(&f);
    // the base is "C:/.../tmp/xyz": the same path with backslashes is the same path
    const back = try std.mem.replaceOwned(u8, f.ctx.arena, f.base, "/", "\\");
    try testing.expectEqualStrings(f.base, try f.canon(back, .{}));
    try testing.expectEqualStrings(try f.at("/d/file"), try f.canon("d\\sub/..\\file", .{}));
    try testing.expectEqualStrings(try f.at("/d/sub"), try f.canon(".\\d\\\\sub\\", .{}));
    const abs_in = try std.fmt.allocPrint(f.ctx.arena, "{s}\\d/./file", .{back});
    try testing.expectEqualStrings(try f.at("/d/file"), try f.canon(abs_in, .{}));
    // a trailing separator of either kind says "a directory"
    try testing.expectError(error.NotDir, f.canon("d\\file\\", .{}));
    try testing.expectError(error.NotDir, f.canon("d/file/", .{}));
    try testing.expectEqualStrings(try f.at("/d/file"), try f.canon("d\\file\\", .{ .mode = .missing }));
    // the root of the drive: "\\", "/" and "C:\\" are "C:/"
    const drive = f.base[0..3];
    try testing.expect(drive[1] == ':' and drive[2] == '/');
    try testing.expectEqualStrings(drive, try f.canon("\\", .{}));
    try testing.expectEqualStrings(drive, try f.canon("/", .{}));
    try testing.expectEqualStrings(drive, try f.canon("/..", .{}));
    const droot = try std.fmt.allocPrint(f.ctx.arena, "{c}:\\", .{drive[0]});
    try testing.expectEqualStrings(drive, try f.canon(droot, .{}));
    const dforward = try std.fmt.allocPrint(f.ctx.arena, "{c}:/d\\..", .{drive[0]});
    try testing.expectEqualStrings(drive, try f.canon(dforward, .{ .mode = .missing }));
    // "\\d" is on the current drive: not below the current directory
    try testing.expectEqualStrings(try std.fmt.allocPrint(f.ctx.arena, "{s}nope/x", .{drive}), try f.canon("\\nope\\x", .{ .mode = .missing }));
    try testing.expectError(error.FileNotFound, f.canon("\\nope\\x", .{ .mode = .existing }));
    try testing.expectEqualStrings(try f.at("/d"), try f.canon(".\\d", .{ .symlinks = false }));
    // text only: -L takes .. out of backslash paths too
    try testing.expectEqualStrings(try f.at("/e"), try f.canon("d\\..\\e", .{ .logical = true }));
    try testing.expectEqualStrings(try f.at("/d/sub"), try f.canon("d/sub", .{ .logical = true }));
}

test "Windows: relative and isWithin compare names without case, and drives apart" {
    if (!win) return error.SkipZigTest;
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const a = arena_state.allocator();
    try testing.expect(isWithin("C:/Users/x", "c:/users"));
    try testing.expect(!isWithin("D:/Users/x", "C:/Users"));
    try testing.expectEqualStrings("../X", try relative(a, "C:/Users/X", "c:/users/y"));
    try testing.expectEqualStrings("D:/q", try relative(a, "D:/q", "C:/p"));
    try testing.expect(isWithin("//srv/share/a", "//srv/share"));
    try testing.expect(!isWithin("//srv/other/a", "//srv/share"));
}

test "an absolute link, and an absolute path through the fixture" {
    if (win) return error.SkipZigTest;
    var f: Fixture = undefined;
    try f.init();
    defer f.deinit();
    try tree(&f);
    const io = testing.io;
    const abs = try std.fmt.allocPrint(f.ctx.arena, "{s}/d/sub", .{f.base});
    try f.tmp.dir.symLink(io, abs, "abs", .{});
    try testing.expectEqualStrings(try f.at("/d/sub"), try f.canon("abs", .{}));
    try testing.expectEqualStrings(try f.at("/d/sub"), try f.canon(abs, .{}));
    const under = try std.fmt.allocPrint(f.ctx.arena, "{s}/abs/../file", .{f.base});
    try testing.expectEqualStrings(try f.at("/d/file"), try f.canon(under, .{}));
}

test "existing: every component must exist" {
    var f: Fixture = undefined;
    try f.init();
    defer f.deinit();
    try tree(&f);
    const o: Options = .{ .mode = .existing };
    try testing.expectEqualStrings(try f.at("/d/file"), try f.canon("d/file", o));
    try testing.expectError(error.FileNotFound, f.canon("d/nofile", o));
    try testing.expectError(error.FileNotFound, f.canon("d/nofile/", o));
    try testing.expectError(error.FileNotFound, f.canon("d/../x", o));
    if (!win) try testing.expectError(error.FileNotFound, f.canon("dang", o));
    try testing.expectError(error.NotDir, f.canon("d/file/", o));
    if (!win) try testing.expectError(error.SymLinkLoop, f.canon("lnk1", o));
    if (!win) try testing.expectEqualStrings(try f.at("/d"), try f.canon("lnk/", o));
}

test "missing: nothing need exist" {
    var f: Fixture = undefined;
    try f.init();
    defer f.deinit();
    try tree(&f);
    const o: Options = .{ .mode = .missing };
    try testing.expectEqualStrings(try f.at("/d/file"), try f.canon("d/file/", o));
    try testing.expectEqualStrings(try f.at("/d/file/x"), try f.canon("d/file/x", o));
    try testing.expectEqualStrings(try f.at("/d/nofile/x/y"), try f.canon("d/nofile/x/y", o));
    try testing.expectEqualStrings(try f.at("/nodir/x"), try f.canon("nodir/x", o));
    if (!win) try testing.expectEqualStrings(try f.at("/nowhere/x"), try f.canon("dang/x", o));
    if (!win) try testing.expectEqualStrings(f.base, try f.canon("dang/..", o));
    if (!win) try testing.expectEqualStrings(try f.at("/y"), try f.canon("dang/../y", o));
    if (!win) try testing.expectEqualStrings(try f.at("/d/sub"), try f.canon("nodir/../lnk/sub", o));
    if (!win) try testing.expectError(error.SymLinkLoop, f.canon("lnk1", o));
    try testing.expectError(error.FileNotFound, f.canon("", o));
}

test "symlinks = false (-s): names stay, dots go" {
    var f: Fixture = undefined;
    try f.init();
    defer f.deinit();
    try tree(&f);
    const o: Options = .{ .symlinks = false };
    if (!win) try testing.expectEqualStrings(try f.at("/lnk"), try f.canon("lnk", o));
    if (!win) try testing.expectEqualStrings(try f.at("/lnk/sub"), try f.canon("lnk/sub", o));
    if (!win) try testing.expectEqualStrings(try f.at("/x"), try f.canon("lnk/../x", o));
    try testing.expectEqualStrings(try f.at("/nodir"), try f.canon("nodir", o));
    try testing.expectEqualStrings(try f.at("/d/sub"), try f.canon("./d//sub/", o));
    try testing.expectError(error.FileNotFound, f.canon("d/nofile/x", o));
    if (!win) try testing.expectEqualStrings(try f.at("/lnk1"), try f.canon("lnk1", o));
    const m: Options = .{ .symlinks = false, .mode = .missing };
    try testing.expectEqualStrings(try f.at("/nodir/y"), try f.canon("nodir/./x/../y", m));
    const e: Options = .{ .symlinks = false, .mode = .existing };
    try testing.expectError(error.FileNotFound, f.canon("nodir", e));
    if (!win) try testing.expectEqualStrings(f.base, try f.canon("lnk/..", e));
}

test "logical (-L) takes .. out before links, physical after" {
    if (win) return error.SkipZigTest;
    var f: Fixture = undefined;
    try f.init();
    defer f.deinit();
    try tree(&f);
    try testing.expectEqualStrings(f.base, try f.canon("lnk/..", .{ .logical = true }));
    try testing.expectEqualStrings(f.base, try f.canon("lnk/..", .{}));
    try testing.expectEqualStrings(try f.at("/a"), try f.canon("deep/../..", .{}));
    const parent = std.fs.path.dirname(f.base).?;
    try testing.expectEqualStrings(parent, try f.canon("deep/../..", .{ .logical = true }));
}

test "relative and isWithin" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const a = arena_state.allocator();
    try testing.expectEqualStrings("sub", try relative(a, "/x/d/sub", "/x/d"));
    try testing.expectEqualStrings(".", try relative(a, "/x/d", "/x/d"));
    try testing.expectEqualStrings("..", try relative(a, "/x/d", "/x/d/sub"));
    try testing.expectEqualStrings("../../../e", try relative(a, "/x/e", "/x/a/b/c"));
    try testing.expectEqualStrings("../file", try relative(a, "/x/d/file", "/x/d/sub"));
    try testing.expectEqualStrings(".", try relative(a, "/", "/"));
    try testing.expectEqualStrings("x/y", try relative(a, "/x/y", "/"));
    try testing.expectEqualStrings("../x", try relative(a, "/x", "/y"));
    try testing.expect(isWithin("/x/d/sub", "/x/d"));
    try testing.expect(isWithin("/x/d", "/x/d"));
    try testing.expect(!isWithin("/x/dd", "/x/d"));
    try testing.expect(!isWithin("/x", "/x/d"));
    try testing.expect(isWithin("/x", "/"));
}

// ---- vectors from the reference realpath (second pass)

test "canonicalize: the tree of the reference realpath, three modes" {
    const V = struct { mode: Mode, path: []const u8, want: ?[]const u8 };
    const v = [_]V{
        .{ .mode = .all_but_last, .path = ".", .want = "@" },
        .{ .mode = .existing, .path = ".", .want = "@" },
        .{ .mode = .missing, .path = ".", .want = "@" },
        .{ .mode = .all_but_last, .path = "d", .want = "@/d" },
        .{ .mode = .existing, .path = "d", .want = "@/d" },
        .{ .mode = .missing, .path = "d", .want = "@/d" },
        .{ .mode = .all_but_last, .path = "d/", .want = "@/d" },
        .{ .mode = .existing, .path = "d/", .want = "@/d" },
        .{ .mode = .missing, .path = "d/", .want = "@/d" },
        .{ .mode = .all_but_last, .path = "./d//", .want = "@/d" },
        .{ .mode = .existing, .path = "./d//", .want = "@/d" },
        .{ .mode = .missing, .path = "./d//", .want = "@/d" },
        .{ .mode = .all_but_last, .path = "d/file", .want = "@/d/file" },
        .{ .mode = .existing, .path = "d/file", .want = "@/d/file" },
        .{ .mode = .missing, .path = "d/file", .want = "@/d/file" },
        .{ .mode = .all_but_last, .path = "d/file/", .want = null },
        .{ .mode = .existing, .path = "d/file/", .want = null },
        .{ .mode = .missing, .path = "d/file/", .want = "@/d/file" },
        .{ .mode = .all_but_last, .path = "d/file/x", .want = null },
        .{ .mode = .existing, .path = "d/file/x", .want = null },
        .{ .mode = .missing, .path = "d/file/x", .want = "@/d/file/x" },
        .{ .mode = .all_but_last, .path = "d/nofile", .want = "@/d/nofile" },
        .{ .mode = .existing, .path = "d/nofile", .want = null },
        .{ .mode = .missing, .path = "d/nofile", .want = "@/d/nofile" },
        .{ .mode = .all_but_last, .path = "d/nofile/", .want = "@/d/nofile" },
        .{ .mode = .existing, .path = "d/nofile/", .want = null },
        .{ .mode = .missing, .path = "d/nofile/", .want = "@/d/nofile" },
        .{ .mode = .all_but_last, .path = "d/nofile/x/y", .want = null },
        .{ .mode = .existing, .path = "d/nofile/x/y", .want = null },
        .{ .mode = .missing, .path = "d/nofile/x/y", .want = "@/d/nofile/x/y" },
        .{ .mode = .all_but_last, .path = "nodir/x", .want = null },
        .{ .mode = .existing, .path = "nodir/x", .want = null },
        .{ .mode = .missing, .path = "nodir/x", .want = "@/nodir/x" },
        .{ .mode = .all_but_last, .path = "", .want = null },
        .{ .mode = .existing, .path = "", .want = null },
        .{ .mode = .missing, .path = "", .want = null },
        .{ .mode = .all_but_last, .path = "./d/../d", .want = "@/d" },
        .{ .mode = .existing, .path = "./d/../d", .want = "@/d" },
        .{ .mode = .missing, .path = "./d/../d", .want = "@/d" },
        .{ .mode = .all_but_last, .path = "d/../x", .want = "@/x" },
        .{ .mode = .existing, .path = "d/../x", .want = null },
        .{ .mode = .missing, .path = "d/../x", .want = "@/x" },
        .{ .mode = .all_but_last, .path = "lnk", .want = "@/d" },
        .{ .mode = .existing, .path = "lnk", .want = "@/d" },
        .{ .mode = .missing, .path = "lnk", .want = "@/d" },
        .{ .mode = .all_but_last, .path = "lnk/", .want = "@/d" },
        .{ .mode = .existing, .path = "lnk/", .want = "@/d" },
        .{ .mode = .missing, .path = "lnk/", .want = "@/d" },
        .{ .mode = .all_but_last, .path = "lnk/sub", .want = "@/d/sub" },
        .{ .mode = .existing, .path = "lnk/sub", .want = "@/d/sub" },
        .{ .mode = .missing, .path = "lnk/sub", .want = "@/d/sub" },
        .{ .mode = .all_but_last, .path = "lf", .want = "@/d/file" },
        .{ .mode = .existing, .path = "lf", .want = "@/d/file" },
        .{ .mode = .missing, .path = "lf", .want = "@/d/file" },
        .{ .mode = .all_but_last, .path = "lf/", .want = null },
        .{ .mode = .existing, .path = "lf/", .want = null },
        .{ .mode = .missing, .path = "lf/", .want = "@/d/file" },
        .{ .mode = .all_but_last, .path = "dang", .want = "@/nowhere" },
        .{ .mode = .existing, .path = "dang", .want = null },
        .{ .mode = .missing, .path = "dang", .want = "@/nowhere" },
        .{ .mode = .all_but_last, .path = "dang/", .want = "@/nowhere" },
        .{ .mode = .existing, .path = "dang/", .want = null },
        .{ .mode = .missing, .path = "dang/", .want = "@/nowhere" },
        .{ .mode = .all_but_last, .path = "dang/x", .want = null },
        .{ .mode = .existing, .path = "dang/x", .want = null },
        .{ .mode = .missing, .path = "dang/x", .want = "@/nowhere/x" },
        .{ .mode = .all_but_last, .path = "dang/.", .want = null },
        .{ .mode = .existing, .path = "dang/.", .want = null },
        .{ .mode = .missing, .path = "dang/.", .want = "@/nowhere" },
        .{ .mode = .all_but_last, .path = "dang/..", .want = null },
        .{ .mode = .existing, .path = "dang/..", .want = null },
        .{ .mode = .missing, .path = "dang/..", .want = "@" },
        .{ .mode = .all_but_last, .path = "lnk1", .want = null },
        .{ .mode = .existing, .path = "lnk1", .want = null },
        .{ .mode = .missing, .path = "lnk1", .want = null },
        .{ .mode = .all_but_last, .path = "e/up", .want = "@/d/sub" },
        .{ .mode = .existing, .path = "e/up", .want = "@/d/sub" },
        .{ .mode = .missing, .path = "e/up", .want = "@/d/sub" },
        .{ .mode = .all_but_last, .path = "e/up/..", .want = "@/d" },
        .{ .mode = .existing, .path = "e/up/..", .want = "@/d" },
        .{ .mode = .missing, .path = "e/up/..", .want = "@/d" },
        .{ .mode = .all_but_last, .path = "lslash", .want = "@/d" },
        .{ .mode = .existing, .path = "lslash", .want = "@/d" },
        .{ .mode = .missing, .path = "lslash", .want = "@/d" },
        .{ .mode = .all_but_last, .path = "lslash/", .want = "@/d" },
        .{ .mode = .existing, .path = "lslash/", .want = "@/d" },
        .{ .mode = .missing, .path = "lslash/", .want = "@/d" },
        .{ .mode = .all_but_last, .path = "deep", .want = "@/a/b/c" },
        .{ .mode = .existing, .path = "deep", .want = "@/a/b/c" },
        .{ .mode = .missing, .path = "deep", .want = "@/a/b/c" },
        .{ .mode = .all_but_last, .path = "deep/..", .want = "@/a/b" },
        .{ .mode = .existing, .path = "deep/..", .want = "@/a/b" },
        .{ .mode = .missing, .path = "deep/..", .want = "@/a/b" },
        .{ .mode = .all_but_last, .path = "deep/../..", .want = "@/a" },
        .{ .mode = .existing, .path = "deep/../..", .want = "@/a" },
        .{ .mode = .missing, .path = "deep/../..", .want = "@/a" },
        .{ .mode = .all_but_last, .path = "a/b/c/../..", .want = "@/a" },
        .{ .mode = .existing, .path = "a/b/c/../..", .want = "@/a" },
        .{ .mode = .missing, .path = "a/b/c/../..", .want = "@/a" },
        .{ .mode = .all_but_last, .path = "a/b/../b/c", .want = "@/a/b/c" },
        .{ .mode = .existing, .path = "a/b/../b/c", .want = "@/a/b/c" },
        .{ .mode = .missing, .path = "a/b/../b/c", .want = "@/a/b/c" },
        .{ .mode = .all_but_last, .path = "d/sub/..", .want = "@/d" },
        .{ .mode = .existing, .path = "d/sub/..", .want = "@/d" },
        .{ .mode = .missing, .path = "d/sub/..", .want = "@/d" },
        .{ .mode = .all_but_last, .path = "d/sub/../..", .want = "@" },
        .{ .mode = .existing, .path = "d/sub/../..", .want = "@" },
        .{ .mode = .missing, .path = "d/sub/../..", .want = "@" },
        .{ .mode = .all_but_last, .path = "lnk/..", .want = "@" },
        .{ .mode = .existing, .path = "lnk/..", .want = "@" },
        .{ .mode = .missing, .path = "lnk/..", .want = "@" },
        .{ .mode = .all_but_last, .path = "lnk/../d", .want = "@/d" },
        .{ .mode = .existing, .path = "lnk/../d", .want = "@/d" },
        .{ .mode = .missing, .path = "lnk/../d", .want = "@/d" },
        .{ .mode = .all_but_last, .path = "lf/..", .want = "@/d" },
        .{ .mode = .existing, .path = "lf/..", .want = "@/d" },
        .{ .mode = .missing, .path = "lf/..", .want = "@/d" },
        .{ .mode = .all_but_last, .path = "e/../d/sub", .want = "@/d/sub" },
        .{ .mode = .existing, .path = "e/../d/sub", .want = "@/d/sub" },
        .{ .mode = .missing, .path = "e/../d/sub", .want = "@/d/sub" },
        .{ .mode = .all_but_last, .path = "e/up/../file", .want = "@/d/file" },
        .{ .mode = .existing, .path = "e/up/../file", .want = "@/d/file" },
        .{ .mode = .missing, .path = "e/up/../file", .want = "@/d/file" },
        .{ .mode = .all_but_last, .path = "nofile", .want = "@/nofile" },
        .{ .mode = .existing, .path = "nofile", .want = null },
        .{ .mode = .missing, .path = "nofile", .want = "@/nofile" },
        .{ .mode = .all_but_last, .path = "nofile/", .want = "@/nofile" },
        .{ .mode = .existing, .path = "nofile/", .want = null },
        .{ .mode = .missing, .path = "nofile/", .want = "@/nofile" },
        .{ .mode = .all_but_last, .path = "nofile/..", .want = null },
        .{ .mode = .existing, .path = "nofile/..", .want = null },
        .{ .mode = .missing, .path = "nofile/..", .want = "@" },
        .{ .mode = .all_but_last, .path = "./.", .want = "@" },
        .{ .mode = .existing, .path = "./.", .want = "@" },
        .{ .mode = .missing, .path = "./.", .want = "@" },
        .{ .mode = .all_but_last, .path = "././d", .want = "@/d" },
        .{ .mode = .existing, .path = "././d", .want = "@/d" },
        .{ .mode = .missing, .path = "././d", .want = "@/d" },
        .{ .mode = .all_but_last, .path = "/.", .want = "/" },
        .{ .mode = .existing, .path = "/.", .want = "/" },
        .{ .mode = .missing, .path = "/.", .want = "/" },
        .{ .mode = .all_but_last, .path = "//", .want = "/" },
        .{ .mode = .existing, .path = "//", .want = "/" },
        .{ .mode = .missing, .path = "//", .want = "/" },
        .{ .mode = .all_but_last, .path = "/..", .want = "/" },
        .{ .mode = .existing, .path = "/..", .want = "/" },
        .{ .mode = .missing, .path = "/..", .want = "/" },
        .{ .mode = .all_but_last, .path = "a//b", .want = "@/a/b" },
        .{ .mode = .existing, .path = "a//b", .want = "@/a/b" },
        .{ .mode = .missing, .path = "a//b", .want = "@/a/b" },
        .{ .mode = .all_but_last, .path = "a/./b/./c/", .want = "@/a/b/c" },
        .{ .mode = .existing, .path = "a/./b/./c/", .want = "@/a/b/c" },
        .{ .mode = .missing, .path = "a/./b/./c/", .want = "@/a/b/c" },
        .{ .mode = .all_but_last, .path = "d/sub/", .want = "@/d/sub" },
        .{ .mode = .existing, .path = "d/sub/", .want = "@/d/sub" },
        .{ .mode = .missing, .path = "d/sub/", .want = "@/d/sub" },
        .{ .mode = .all_but_last, .path = "d/sub/./", .want = "@/d/sub" },
        .{ .mode = .existing, .path = "d/sub/./", .want = "@/d/sub" },
        .{ .mode = .missing, .path = "d/sub/./", .want = "@/d/sub" },
        .{ .mode = .all_but_last, .path = "d/sub/../file", .want = "@/d/file" },
        .{ .mode = .existing, .path = "d/sub/../file", .want = "@/d/file" },
        .{ .mode = .missing, .path = "d/sub/../file", .want = "@/d/file" },
        .{ .mode = .all_but_last, .path = "lnk/file", .want = "@/d/file" },
        .{ .mode = .existing, .path = "lnk/file", .want = "@/d/file" },
        .{ .mode = .missing, .path = "lnk/file", .want = "@/d/file" },
        .{ .mode = .all_but_last, .path = "lnk/nofile", .want = "@/d/nofile" },
        .{ .mode = .existing, .path = "lnk/nofile", .want = null },
        .{ .mode = .missing, .path = "lnk/nofile", .want = "@/d/nofile" },
        .{ .mode = .all_but_last, .path = "lnk/nofile/x", .want = null },
        .{ .mode = .existing, .path = "lnk/nofile/x", .want = null },
        .{ .mode = .missing, .path = "lnk/nofile/x", .want = "@/d/nofile/x" },
        .{ .mode = .all_but_last, .path = "deep/x", .want = "@/a/b/c/x" },
        .{ .mode = .existing, .path = "deep/x", .want = null },
        .{ .mode = .missing, .path = "deep/x", .want = "@/a/b/c/x" },
        .{ .mode = .all_but_last, .path = "deep/x/y", .want = null },
        .{ .mode = .existing, .path = "deep/x/y", .want = null },
        .{ .mode = .missing, .path = "deep/x/y", .want = "@/a/b/c/x/y" },
        .{ .mode = .all_but_last, .path = "e/up/zz", .want = "@/d/sub/zz" },
        .{ .mode = .existing, .path = "e/up/zz", .want = null },
        .{ .mode = .missing, .path = "e/up/zz", .want = "@/d/sub/zz" },
        .{ .mode = .all_but_last, .path = "e/up/zz/..", .want = null },
        .{ .mode = .existing, .path = "e/up/zz/..", .want = null },
        .{ .mode = .missing, .path = "e/up/zz/..", .want = "@/d/sub" },
        .{ .mode = .all_but_last, .path = "dang/../d", .want = null },
        .{ .mode = .existing, .path = "dang/../d", .want = null },
        .{ .mode = .missing, .path = "dang/../d", .want = "@/d" },
        .{ .mode = .all_but_last, .path = "lnk2", .want = null },
        .{ .mode = .existing, .path = "lnk2", .want = null },
        .{ .mode = .missing, .path = "lnk2", .want = null },
        .{ .mode = .all_but_last, .path = "lnk2/x", .want = null },
        .{ .mode = .existing, .path = "lnk2/x", .want = null },
        .{ .mode = .missing, .path = "lnk2/x", .want = null },
        .{ .mode = .all_but_last, .path = "a/b/c/..", .want = "@/a/b" },
        .{ .mode = .existing, .path = "a/b/c/..", .want = "@/a/b" },
        .{ .mode = .missing, .path = "a/b/c/..", .want = "@/a/b" },
        .{ .mode = .all_but_last, .path = "a/b/c/.", .want = "@/a/b/c" },
        .{ .mode = .existing, .path = "a/b/c/.", .want = "@/a/b/c" },
        .{ .mode = .missing, .path = "a/b/c/.", .want = "@/a/b/c" },
        .{ .mode = .all_but_last, .path = "a/b/c//.", .want = "@/a/b/c" },
        .{ .mode = .existing, .path = "a/b/c//.", .want = "@/a/b/c" },
        .{ .mode = .missing, .path = "a/b/c//.", .want = "@/a/b/c" },
        .{ .mode = .all_but_last, .path = "d//sub//.", .want = "@/d/sub" },
        .{ .mode = .existing, .path = "d//sub//.", .want = "@/d/sub" },
        .{ .mode = .missing, .path = "d//sub//.", .want = "@/d/sub" },
        .{ .mode = .all_but_last, .path = "d/ ", .want = "@/d/ " },
        .{ .mode = .existing, .path = "d/ ", .want = null },
        .{ .mode = .missing, .path = "d/ ", .want = "@/d/ " },
        .{ .mode = .all_but_last, .path = " d", .want = "@/ d" },
        .{ .mode = .existing, .path = " d", .want = null },
        .{ .mode = .missing, .path = " d", .want = "@/ d" },
        .{ .mode = .all_but_last, .path = "d/.", .want = "@/d" },
        .{ .mode = .existing, .path = "d/.", .want = "@/d" },
        .{ .mode = .missing, .path = "d/.", .want = "@/d" },
        .{ .mode = .all_but_last, .path = "d/..", .want = "@" },
        .{ .mode = .existing, .path = "d/..", .want = "@" },
        .{ .mode = .missing, .path = "d/..", .want = "@" },
    };
    var f: Fixture = undefined;
    try f.init();
    defer f.deinit();
    try tree(&f);
    var bad: usize = 0;
    for (v) |x| {
        if (win and (usesLink(x.path) or std.mem.startsWith(u8, x.path, "/"))) continue; // a path without a drive is the drive of the current directory there
        const got = f.canon(x.path, .{ .mode = x.mode }) catch |e| {
            if (x.want != null) {
                std.debug.print("canonicalize({s}, {t}) failed with {t}, wanted {s}\n", .{ x.path, x.mode, e, x.want.? });
                bad += 1;
            }
            continue;
        };
        const want = x.want orelse {
            std.debug.print("canonicalize({s}, {t}) gave {s}, wanted an error\n", .{ x.path, x.mode, got });
            bad += 1;
            continue;
        };
        const expect = if (want[0] == '@') try std.fmt.allocPrint(f.ctx.arena, "{s}{s}", .{ if (f.base.len > 1 and f.base[f.base.len - 1] == '/') f.base[0 .. f.base.len - 1] else f.base, want[1..] }) else want;
        if (!std.mem.eql(u8, expect, got)) {
            std.debug.print("canonicalize({s}, {t}) = {s}, wanted {s}\n", .{ x.path, x.mode, got, expect });
            bad += 1;
        }
    }
    try testing.expectEqual(@as(usize, 0), bad);
}

test "relative: realpath -m --relative-to" {
    const V = struct { path: []const u8, base: []const u8, want: []const u8 };
    const v = [_]V{
        .{ .path = "/a/b/c", .base = "/a/b", .want = "c" },
        .{ .path = "/a/b", .base = "/a/b/c", .want = ".." },
        .{ .path = "/a/b", .base = "/a/b", .want = "." },
        .{ .path = "/a", .base = "/a/b/c", .want = "../.." },
        .{ .path = "/a/b/c/d", .base = "/a", .want = "b/c/d" },
        .{ .path = "/", .base = "/", .want = "." },
        .{ .path = "/", .base = "/a", .want = ".." },
        .{ .path = "/a", .base = "/", .want = "a" },
        .{ .path = "/a/x", .base = "/a/y", .want = "../x" },
        .{ .path = "/a/b/c", .base = "/d/e/f", .want = "../../../a/b/c" },
        .{ .path = "/a/b/c", .base = "/a/b/d/e", .want = "../../c" },
        .{ .path = "/abc", .base = "/ab", .want = "../abc" },
        .{ .path = "/ab", .base = "/abc", .want = "../ab" },
        .{ .path = "/a/b/../c", .base = "/a", .want = "c" },
        .{ .path = "/a/./b", .base = "/a", .want = "b" },
        .{ .path = "/a//b", .base = "/a", .want = "b" },
        .{ .path = "/a/b/", .base = "/a", .want = "b" },
        .{ .path = "/a/b", .base = "/a/", .want = "b" },
        .{ .path = "/x/y/z", .base = "/x/y/z/w/v", .want = "../.." },
        .{ .path = "/x/y/z/w", .base = "/x/y/z", .want = "w" },
        .{ .path = "/a/b/c", .base = "/a/b/c", .want = "." },
        .{ .path = "/home/u/x", .base = "/home/u/y/z", .want = "../../x" },
        .{ .path = "/var/log", .base = "/var/lib/dpkg", .want = "../../log" },
        .{ .path = "/usr/lib", .base = "/usr/lib64", .want = "../lib" },
        .{ .path = "/usr/lib64", .base = "/usr/lib", .want = "../lib64" },
        .{ .path = "/usr", .base = "/usr/local/lib/x", .want = "../../.." },
        .{ .path = "/tmp/a", .base = "/tmp", .want = "a" },
        .{ .path = "/tmp", .base = "/tmp/a", .want = ".." },
        .{ .path = "/tmp/a/b/c/d", .base = "/tmp/a/x", .want = "../b/c/d" },
        .{ .path = "/m/n", .base = "/m/n/o/p/q/r", .want = "../../../.." },
        .{ .path = "/m/n/o/p/q/r", .base = "/m/n", .want = "o/p/q/r" },
        .{ .path = "/p/q", .base = "/r/s", .want = "../../p/q" },
        .{ .path = "/p", .base = "/r", .want = "../p" },
        .{ .path = "/p/q/r", .base = "/p/s/t", .want = "../../q/r" },
        .{ .path = "/a/b/../../c", .base = "/a", .want = "../c" },
        .{ .path = "/a/b", .base = "/a/b/..", .want = "b" },
        .{ .path = "/../a", .base = "/a", .want = "." },
        .{ .path = "/a", .base = "/../a", .want = "." },
        .{ .path = "/a/b/c", .base = "/a/b/c/", .want = "." },
        .{ .path = "/aa/b", .base = "/aa/c", .want = "../b" },
        .{ .path = "/aa/b", .base = "/a/c", .want = "../../aa/b" },
        .{ .path = "/a.b", .base = "/a", .want = "../a.b" },
        .{ .path = "/a", .base = "/a.b", .want = "../a" },
        .{ .path = "/é", .base = "/é/x", .want = ".." },
        .{ .path = "/é/x", .base = "/é", .want = "x" },
        .{ .path = "/1/2/3/4/5/6", .base = "/1/2/3/7/8", .want = "../../4/5/6" },
        .{ .path = "/1/2/3", .base = "/1/2/3/4/5/6/7/8/9", .want = "../../../../../.." },
        .{ .path = "/1/2/3/4/5/6/7/8/9", .base = "/1/2/3", .want = "4/5/6/7/8/9" },
        .{ .path = "/x", .base = "/y", .want = "../x" },
        .{ .path = "/x/y", .base = "/x/z", .want = "../y" },
        .{ .path = "/x/y/z", .base = "/x/y/w", .want = "../z" },
        .{ .path = "/./a", .base = "/a/.", .want = "." },
        .{ .path = "/a/.", .base = "/a/./b", .want = ".." },
        .{ .path = "/a/b/.", .base = "/a/b/..", .want = "b" },
    };
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    var bad: usize = 0;
    for (v) |x| {
        // "//m/n" is a share on Windows, not "/m/n"
        if (win and (std.mem.startsWith(u8, x.path, "//") or std.mem.startsWith(u8, x.base, "//"))) continue;
        const a = arena_state.allocator();
        // the reference takes `..` and `.` out first; relative() is for canonical paths
        const p = try collapse(a, x.path);
        const b = try collapse(a, x.base);
        const got = try relative(a, p, b);
        if (!std.mem.eql(u8, got, x.want)) {
            std.debug.print("relative({s}, {s}) = {s}, realpath says {s}\n", .{ x.path, x.base, got, x.want });
            bad += 1;
        }
    }
    try testing.expectEqual(@as(usize, 0), bad);
}

test "isWithin: realpath -m --relative-base prints a relative name exactly when the path is within" {
    const V = struct { path: []const u8, base: []const u8, within: bool };
    const v = [_]V{
        .{ .path = "/a/b/c", .base = "/a/b", .within = true },
        .{ .path = "/a/b", .base = "/a/b/c", .within = false },
        .{ .path = "/a/b", .base = "/a/b", .within = true },
        .{ .path = "/a", .base = "/a/b/c", .within = false },
        .{ .path = "/", .base = "/", .within = true },
        .{ .path = "/", .base = "/a", .within = false },
        .{ .path = "/a", .base = "/", .within = true },
        .{ .path = "/a/x", .base = "/a/y", .within = false },
        .{ .path = "/abc", .base = "/ab", .within = false },
        .{ .path = "/ab", .base = "/abc", .within = false },
        .{ .path = "/a/b/../c", .base = "/a", .within = true },
        .{ .path = "/a/./b", .base = "/a", .within = true },
        .{ .path = "/a//b", .base = "/a", .within = true },
        .{ .path = "/a/b/", .base = "/a", .within = true },
        .{ .path = "/a/b", .base = "/a/", .within = true },
        .{ .path = "/tmp/a", .base = "/tmp", .within = true },
        .{ .path = "/tmp", .base = "/tmp/a", .within = false },
        .{ .path = "/aa/b", .base = "/aa", .within = true },
        .{ .path = "/aa/b", .base = "/a", .within = false },
        .{ .path = "/a.b", .base = "/a", .within = false },
        .{ .path = "/a", .base = "/a.b", .within = false },
        .{ .path = "/a/b/c/d/e", .base = "/a/b", .within = true },
        .{ .path = "/x/y", .base = "/x/y/z", .within = false },
        .{ .path = "/x/y/z", .base = "/x/y", .within = true },
        .{ .path = "/p/q", .base = "/r/s", .within = false },
        .{ .path = "/a/b/../../c", .base = "/a", .within = false },
        .{ .path = "/a/b/..", .base = "/a/b", .within = false },
        .{ .path = "/../a", .base = "/a", .within = true },
        .{ .path = "/a", .base = "/../a", .within = true },
        .{ .path = "/a/b/c", .base = "/a/b/c/", .within = true },
        .{ .path = "/é/x", .base = "/é", .within = true },
        .{ .path = "/é", .base = "/é/x", .within = false },
        .{ .path = "/a/b", .base = "/", .within = true },
        .{ .path = "/a", .base = "/", .within = true },
        .{ .path = "/home/u/x", .base = "/home/u", .within = true },
        .{ .path = "/home/u", .base = "/home/u/x", .within = false },
        .{ .path = "/home/u2", .base = "/home/u", .within = false },
        .{ .path = "/home/u", .base = "/home/u2", .within = false },
        .{ .path = "/usr/lib64/x", .base = "/usr/lib", .within = false },
        .{ .path = "/usr/lib/x", .base = "/usr/lib", .within = true },
        .{ .path = "/usr/lib/x", .base = "/usr/lib/x/y", .within = false },
        .{ .path = "/usr/lib", .base = "/usr", .within = true },
        .{ .path = "/var/tmp", .base = "/var/tm", .within = false },
        .{ .path = "/var/tm", .base = "/var/tmp", .within = false },
        .{ .path = "/.", .base = "/", .within = true },
        .{ .path = "/./a", .base = "/a", .within = true },
        .{ .path = "/a/.", .base = "/a", .within = true },
        .{ .path = "/a/..", .base = "/a", .within = false },
        .{ .path = "/a", .base = "/a/.", .within = true },
        .{ .path = "/a", .base = "/a/..", .within = true },
        .{ .path = "/m/n/o", .base = "/m/n/o", .within = true },
        .{ .path = "/m/n/o/", .base = "/m/n/o", .within = true },
        .{ .path = "/m/n/o//", .base = "/m/n", .within = true },
        .{ .path = "//m/n", .base = "/m", .within = true },
        .{ .path = "/m", .base = "//m/n", .within = false },
    };
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    var bad: usize = 0;
    for (v) |x| {
        if (win and (std.mem.startsWith(u8, x.path, "//") or std.mem.startsWith(u8, x.base, "//"))) continue; // a share on Windows
        const a = arena_state.allocator();
        const p = try collapse(a, x.path);
        const b = try collapse(a, x.base);
        if (isWithin(p, b) != x.within) {
            std.debug.print("isWithin({s}, {s}) = {}, realpath says {}\n", .{ x.path, x.base, !x.within, x.within });
            bad += 1;
        }
    }
    try testing.expectEqual(@as(usize, 0), bad);
}
