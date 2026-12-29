//! mktemp: make a temporary file or directory with a name that did not
//! exist, and print the name (GNU mktemp; not in POSIX).
//!
//! TEMPLATE ends in at least three X, which are replaced by random letters
//! and digits (the last run of X in the name; what follows it is kept, as
//! `abXXX.txt`). Without a TEMPLATE it is `tmp.XXXXXXXXXX` in the
//! temporary directory. The file is created with mode 0600 and the
//! directory with 0700 (before the umask), and failing when the name
//! exists the next random name is tried.
//!
//! Options: -d (--directory), -u (--dry-run: print a name, make nothing),
//! -q (--quiet: no message when the file or directory cannot be made; a
//! template that is wrong is always a message, as GNU's),
//! -p DIR (also --tmpdir=DIR) and --tmpdir (alone: the temporary
//! directory): TEMPLATE is below DIR, and must then not be absolute; -t:
//! TEMPLATE is a plain file name below the temporary directory (or the
//! DIR of -p), no `/` allowed; --suffix=SUFF: SUFF is added after the
//! template, which must then end in X, and SUFF must hold no `/`. The
//! temporary directory is $TMPDIR if set and not empty, else `/tmp` (on
//! Windows $TMP and $TEMP are tried after $TMPDIR). A name is DIR and
//! TEMPLATE joined by a `/` unless DIR ends in one. More than one
//! TEMPLATE is exit status 2 (the real tool says 1); a template without
//! three X, a name that cannot be made or a bad --suffix is a message and
//! status 1; an unknown option is exit status 2.
const std = @import("std");
const builtin = @import("builtin");
const applet = @import("applet.zig");
const opts = @import("opts.zig");
const pathres = @import("pathres.zig");

const alphabet = "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789";

fn randomFill(ctx: *applet.Ctx, out: []u8) void {
    var i: usize = 0;
    var buf: [64]u8 = undefined;
    while (i < out.len) {
        ctx.io.random(&buf);
        for (buf) |b| {
            // 248 is the largest multiple of 62 below 256: no letter is likelier than another
            if (b >= 248) continue;
            out[i] = alphabet[b % 62];
            i += 1;
            if (i == out.len) break;
        }
    }
}

fn tmpDir(ctx: *applet.Ctx) []const u8 {
    const names: []const []const u8 = if (builtin.os.tag == .windows) &.{ "TMPDIR", "TMP", "TEMP" } else &.{"TMPDIR"};
    for (names) |n| if (ctx.env.get(n)) |v| if (v.len > 0) return v;
    return if (builtin.os.tag == .windows) "C:/Windows/Temp" else "/tmp";
}

pub fn run(ctx: *applet.Ctx, args: []const []const u8) anyerror!u8 {
    var p: opts.Parser = .{
        .args = args,
        .shorts = "duqtp:",
        .longs = &.{
            .{ .name = "directory", .short = 'd' },
            .{ .name = "dry-run", .short = 'u' },
            .{ .name = "quiet", .short = 'q' },
            .{ .name = "suffix", .arg = true },
        },
        .permute = true,
    };
    var make_dir = false;
    var dry = false;
    var quiet = false;
    var use_tmpdir = false;
    var plain_name = false;
    var dir_arg: ?[]const u8 = null;
    var suffix: ?[]const u8 = null;
    // `--tmpdir` alone takes no argument and `--tmpdir=DIR` one: the parser knows only
    // "with" or "without", so these spellings are taken out before it sees the line
    var filtered: std.ArrayList([]const u8) = .empty;
    var ended = false;
    for (args) |a| {
        if (!ended) {
            if (std.mem.eql(u8, a, "--")) {
                ended = true;
            } else if (std.mem.startsWith(u8, a, "--tmpdir=")) {
                dir_arg = a["--tmpdir=".len..];
                use_tmpdir = true;
                continue;
            } else if (a.len >= 3 and std.mem.startsWith(u8, "--tmpdir", a)) {
                use_tmpdir = true;
                continue;
            }
        }
        try filtered.append(ctx.arena, a);
    }
    p.args = filtered.items;
    while (p.next(ctx.arena) catch |e| return p.report(ctx, e)) |o| switch (o.short) {
        'd' => make_dir = true,
        'u' => dry = true,
        'q' => quiet = true,
        't' => {
            plain_name = true;
            use_tmpdir = true;
        },
        'p' => {
            if (o.arg) |d| dir_arg = d;
            use_tmpdir = true;
        },
        0 => suffix = o.arg.?,
        else => unreachable,
    };
    const operands = p.rest();
    if (operands.len > 1) return ctx.usage("too many templates", .{});
    const template: []const u8 = if (operands.len == 1) operands[0] else "tmp.XXXXXXXXXX";
    if (operands.len == 0) use_tmpdir = true;

    const bad = struct {
        fn f(c: *applet.Ctx, q: bool, comptime fmt: []const u8, a: anytype) u8 {
            if (!q) c.warn(fmt, a);
            return 1;
        }
    }.f;

    if (suffix) |s| {
        if (std.mem.indexOfAny(u8, s, if (builtin.os.tag == .windows) "/\\" else "/") != null)
            return bad(ctx, false, "invalid suffix '{s}', contains directory separator", .{s});
    }
    if (plain_name and std.mem.indexOfAny(u8, template, if (builtin.os.tag == .windows) "/\\" else "/") != null)
        return bad(ctx, false, "invalid template, '{s}', contains directory separator", .{template});
    if (use_tmpdir and operands.len == 1 and pathres.isAbsolute(template))
        return bad(ctx, false, "invalid template, '{s}'; with --tmpdir, it may not be absolute", .{template});

    // where the X's are: the last run, which must end the template when there is a suffix
    const end_x: usize = blk: {
        if (suffix != null) {
            if (template.len == 0 or template[template.len - 1] != 'X')
                return bad(ctx, false, "with --suffix, template '{s}' must end in X", .{template});
            break :blk template.len;
        }
        var e = template.len;
        while (e > 0 and template[e - 1] != 'X') e -= 1;
        break :blk e;
    };
    var start_x = end_x;
    while (start_x > 0 and template[start_x - 1] == 'X') start_x -= 1;
    if (end_x - start_x < 3) return bad(ctx, false, "too few X's in template '{s}'", .{template});

    var prefix: []const u8 = "";
    if (use_tmpdir) {
        // an empty DIR is no DIR (as an empty TMPDIR is no TMPDIR)
        const d = if (dir_arg) |x| (if (x.len > 0) x else tmpDir(ctx)) else tmpDir(ctx);
        prefix = try @import("fsmode.zig").joinPath(ctx.arena, d, "");
    }

    const sfx = suffix orelse "";
    const name = try ctx.arena.alloc(u8, prefix.len + template.len + sfx.len);
    @memcpy(name[0..prefix.len], prefix);
    @memcpy(name[prefix.len..][0..template.len], template);
    @memcpy(name[prefix.len + template.len ..], sfx);
    const x0 = prefix.len + start_x;
    const x1 = prefix.len + end_x;

    var tries: u32 = 0;
    while (true) : (tries += 1) {
        randomFill(ctx, name[x0..x1]);
        if (dry) break;
        if (make_dir) {
            ctx.cwd.createDir(ctx.io, name, if (builtin.os.tag == .windows) .default_dir else .fromMode(0o700)) catch |err| {
                if (err == error.PathAlreadyExists and tries < 1000) continue;
                return bad(ctx, quiet, "failed to create directory via template '{s}{s}{s}': {s}", .{ prefix, template, sfx, applet.errText(err) });
            };
        } else {
            const f = ctx.cwd.createFile(ctx.io, name, .{ .exclusive = true, .permissions = if (builtin.os.tag == .windows) .default_file else .fromMode(0o600) }) catch |err| {
                if (err == error.PathAlreadyExists and tries < 1000) continue;
                return bad(ctx, quiet, "failed to create file via template '{s}{s}{s}': {s}", .{ prefix, template, sfx, applet.errText(err) });
            };
            f.close(ctx.io);
        }
        break;
    }
    try ctx.out.writeAll(name);
    try ctx.out.writeByte('\n');
    return 0;
}

const testing = std.testing;

const Fixture = struct {
    arena_state: std.heap.ArenaAllocator,
    tmp: testing.TmpDir,
    env: std.process.Environ.Map,
    in: std.Io.Reader,
    out: std.Io.Writer.Allocating,
    err: std.Io.Writer.Allocating,
    ctx: applet.Ctx,

    fn init(f: *Fixture) !void {
        f.arena_state = .init(testing.allocator);
        const arena = f.arena_state.allocator();
        f.tmp = testing.tmpDir(.{ .iterate = true });
        f.env = .init(arena);
        f.in = .fixed("");
        f.out = .init(arena);
        f.err = .init(arena);
        f.ctx = .{ .io = testing.io, .arena = arena, .env = &f.env, .name = "mktemp", .in = &f.in, .out = &f.out.writer, .err = &f.err.writer, .cwd = f.tmp.dir };
    }

    fn deinit(f: *Fixture) void {
        f.tmp.cleanup();
        f.arena_state.deinit();
    }

    /// The line printed by the run (without its newline); fails the test
    /// when the run did not give `status`.
    fn go(f: *Fixture, status: u8, args: []const []const u8) ![]const u8 {
        f.out.writer.end = 0;
        f.err.writer.end = 0;
        try testing.expectEqual(status, try run(&f.ctx, args));
        const w = f.out.written();
        if (w.len == 0) return "";
        try testing.expectEqual(@as(u8, '\n'), w[w.len - 1]);
        return try f.ctx.arena.dupe(u8, w[0 .. w.len - 1]);
    }
};

fn expectShape(name: []const u8, prefix: []const u8, nx: usize, suffix: []const u8) !void {
    try testing.expectEqual(prefix.len + nx + suffix.len, name.len);
    try testing.expect(std.mem.startsWith(u8, name, prefix));
    try testing.expect(std.mem.endsWith(u8, name, suffix));
    for (name[prefix.len..][0..nx]) |c| try testing.expect(std.mem.indexOfScalar(u8, alphabet, c) != null);
}

test "a file in the directory: mode 0600, empty, new name each time" {
    var f: Fixture = undefined;
    try f.init();
    defer f.deinit();
    const a = try f.go(0, &.{"abcXXXXXX"});
    const b = try f.go(0, &.{"abcXXXXXX"});
    try expectShape(a, "abc", 6, "");
    try expectShape(b, "abc", 6, "");
    try testing.expect(!std.mem.eql(u8, a, b));
    const st = try f.tmp.dir.statFile(testing.io, a, .{});
    try testing.expect(st.kind == .file);
    try testing.expectEqual(@as(u64, 0), st.size);
    if (builtin.os.tag != .windows) try testing.expectEqual(@as(u32, 0o600), @as(u32, @intCast(st.permissions.toMode())) & 0o777);
}

test "a directory: mode 0700" {
    var f: Fixture = undefined;
    try f.init();
    defer f.deinit();
    const a = try f.go(0, &.{ "-d", "dXXX" });
    try expectShape(a, "d", 3, "");
    const st = try f.tmp.dir.statFile(testing.io, a, .{});
    try testing.expect(st.kind == .directory);
    if (builtin.os.tag != .windows) try testing.expectEqual(@as(u32, 0o700), @as(u32, @intCast(st.permissions.toMode())) & 0o777);
}

test "-u makes nothing" {
    var f: Fixture = undefined;
    try f.init();
    defer f.deinit();
    const a = try f.go(0, &.{ "-u", "uXXXXXX" });
    try expectShape(a, "u", 6, "");
    try testing.expectError(error.FileNotFound, f.tmp.dir.statFile(testing.io, a, .{}));
    const d = try f.go(0, &.{ "-u", "-d", "uXXXXXX" });
    try testing.expectError(error.FileNotFound, f.tmp.dir.statFile(testing.io, d, .{}));
}

test "X's: more than three, a suffix after them, not at the end" {
    var f: Fixture = undefined;
    try f.init();
    defer f.deinit();
    try expectShape(try f.go(0, &.{"aXXXXXXXXXXXXb"}), "a", 12, "b");
    try expectShape(try f.go(0, &.{"abXXX.txt"}), "ab", 3, ".txt");
    try expectShape(try f.go(0, &.{"XXXXXX"}), "", 6, "");
    try expectShape(try f.go(0, &.{ "--suffix=.txt", "abXXX" }), "ab", 3, ".txt");
    try expectShape(try f.go(0, &.{ "abXXX", "--suffix=ABCXXX" }), "ab", 3, "ABCXXX");
    // the run of X's is the last one
    try expectShape(try f.go(0, &.{"XXXaXXX"}), "XXXa", 3, "");
    _ = try f.go(1, &.{"abcXX"});
    try testing.expect(f.err.written().len != 0);
    _ = try f.go(1, &.{"abc"});
    _ = try f.go(1, &.{""});
    _ = try f.go(1, &.{"XXaXX"});
    _ = try f.go(1, &.{ "--suffix=x", "abXXXc" });
    _ = try f.go(1, &.{ "--suffix=a/b", "abXXX" });
    _ = try f.go(2, &.{ "a", "b" });
}

test "TMPDIR, -p, --tmpdir, -t" {
    var f: Fixture = undefined;
    try f.init();
    defer f.deinit();
    try f.tmp.dir.createDirPath(testing.io, "td/sub");
    try f.env.put("TMPDIR", "td");
    // without a template: tmp.XXXXXXXXXX in TMPDIR
    try expectShape(try f.go(0, &.{}), "td/tmp.", 10, "");
    try expectShape(try f.go(0, &.{"-d"}), "td/tmp.", 10, "");
    // a template alone is below the current directory, TMPDIR or not
    try expectShape(try f.go(0, &.{"aXXXX"}), "a", 4, "");
    // -t and --tmpdir put it below TMPDIR
    try expectShape(try f.go(0, &.{ "-t", "fooXXXXXX" }), "td/foo", 6, "");
    try expectShape(try f.go(0, &.{ "--tmpdir", "fooXXXXXX" }), "td/foo", 6, "");
    // -p and --tmpdir=DIR name the directory
    try expectShape(try f.go(0, &.{ "-p", "td/sub", "fooXXXXXX" }), "td/sub/foo", 6, "");
    try expectShape(try f.go(0, &.{ "--tmpdir=td/sub", "fooXXXXXX" }), "td/sub/foo", 6, "");
    try expectShape(try f.go(0, &.{ "-ptd/sub", "fooXXXXXX" }), "td/sub/foo", 6, "");
    try expectShape(try f.go(0, &.{ "-p", "td/sub/", "fooXXXXXX" }), "td/sub/foo", 6, "");
    try expectShape(try f.go(0, &.{ "-p", "td", "sub/fooXXXXXX" }), "td/sub/foo", 6, "");
    try expectShape(try f.go(0, &.{ "-p", "td", "-t", "fooXXXXXX" }), "td/foo", 6, "");
    // the files are there
    var it = (try f.tmp.dir.openDir(testing.io, "td/sub", .{ .iterate = true })).iterate();
    var n: usize = 0;
    while (try it.next(testing.io)) |_| n += 1;
    try testing.expectEqual(@as(usize, 5), n);
    // errors
    _ = try f.go(1, &.{ "-t", "a/bXXX" });
    _ = try f.go(1, &.{ "-p", "td", "/aXXX" });
    _ = try f.go(1, &.{ "-p", "td", "--suffix=/", "aXXX" });
    _ = try f.go(1, &.{ "-p", "nodir", "aXXX" });
    try testing.expect(f.err.written().len != 0);
    _ = try f.go(1, &.{ "-q", "-p", "nodir", "aXXX" });
    try testing.expectEqual(@as(usize, 0), f.err.written().len);
    // an empty TMPDIR is no TMPDIR
    try f.env.put("TMPDIR", "");
    try expectShape(try f.go(0, &.{ "-u", "-t", "fooXXXXXX" }), if (builtin.os.tag == .windows) "C:/Windows/Temp/foo" else "/tmp/foo", 6, "");
    if (builtin.os.tag == .windows) { // TMP and TEMP come after TMPDIR (case does not matter there)
        try f.env.put("temp", "td\\sub");
        try expectShape(try f.go(0, &.{ "-u", "-t", "fooXXXXXX" }), "td\\sub/foo", 6, "");
    }
    try f.env.put("TMPDIR", "td/");
    try expectShape(try f.go(0, &.{ "-u", "-t", "fooXXXXXX" }), "td/foo", 6, "");
}

test "an empty -p or --tmpdir= is the temporary directory" {
    var f: Fixture = undefined;
    try f.init();
    defer f.deinit();
    try f.env.put("TMPDIR", "td/");
    try expectShape(try f.go(0, &.{ "-u", "-p", "", "fooXXXXXX" }), "td/foo", 6, "");
    try expectShape(try f.go(0, &.{ "-u", "--tmpdir=", "fooXXXXXX" }), "td/foo", 6, "");
    try expectShape(try f.go(0, &.{ "-u", "-p", "", "-t", "fooXXXXXX" }), "td/foo", 6, "");
}

test "many names in a row are all new" {
    var f: Fixture = undefined;
    try f.init();
    defer f.deinit();
    for (0..200) |_| _ = try f.go(0, &.{"abcXXX"});
    var it = f.tmp.dir.iterate();
    var n: usize = 0;
    while (try it.next(testing.io)) |_| n += 1;
    try testing.expectEqual(@as(usize, 200), n);
}

test "an unknown option is 2" {
    var f: Fixture = undefined;
    try f.init();
    defer f.deinit();
    _ = try f.go(2, &.{ "-Z", "aXXX" });
    _ = try f.go(2, &.{"-p"});
    _ = try f.go(2, &.{"--suffix"});
}

test "mktemp's cases" {
    try @import("casetest.zig").run(@embedFile("testdata/mktemp.cases"), &run);
}
