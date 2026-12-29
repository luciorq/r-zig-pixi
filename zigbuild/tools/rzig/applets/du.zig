//! du: the disk space used by files and directories (GNU du; POSIX has
//! -a -H -k -L -s -x). One line, `SIZE<TAB>NAME`, per directory (and per
//! file with -a), the directory's after the entries below it. A
//! directory's size is its own plus all below it. Sizes are what the
//! file system has allocated (st_blocks x 512) in units of 1024 bytes,
//! rounded up, and a file with several names is counted once (the first
//! time it is met) unless -l.
//!
//! Options: -a (--all: files too), -s (--summarize: only the operands),
//! -d N (--max-depth=N: lines for entries at most N levels down; -d 0
//! is -s; -s with another -d is an error), -c (--total: a last line
//! `total`), -k (1024-byte units, the default), -m (1048576), -b (--bytes:
//! apparent sizes, in bytes), --apparent-size (the file's length, not
//! its allocation), -B SIZE (--block-size=SIZE), -h (--human-readable:
//! 1.5K 23M, powers of 1024, rounded up), --si (the same with powers
//! of 1000), -x (--one-file-system: not into directories of another
//! device), -L (--dereference: follow every symbolic link), -P (the
//! default: follow none), -H and -D (--dereference-args: follow the
//! operands only), -l (--count-links: a hard-linked file at each of its
//! names), -S (--separate-dirs: a directory's size leaves out its
//! subdirectories'), -0 (--null: end each line with NUL). Of the unit
//! options the last one given wins. SIZE is digits and a suffix: K M G
//! T P E Z Y (1024), KB MB ... (1000), KiB MiB ... (1024); a number alone
//! is bytes. Not here, exit status 2: --exclude, -X, -t, --time,
//! --files0-from and the other long options. DU_BLOCK_SIZE, BLOCK_SIZE
//! and POSIXLY_CORRECT are not read.
//!
//! With no operand it is `.`, and entries are named `./x`; a name below
//! an operand ending in `/` is joined without another. Entries are
//! listed in byte order of their names (GNU lists them as the file
//! system gives them, which is no order at all). A file that cannot be
//! examined is a message and status 1, the rest still done.
//!
//! Windows, MSYS2's `.exe` rule (fsmode.exeFile, one function for every applet): `du prog` is `prog.exe`
//!   when nothing is called `prog`, and says `prog`. Linux and macOS: `prog` is never `prog.exe`.
const std = @import("std");
const Io = std.Io;
const applet = @import("applet.zig");
const opts = @import("opts.zig");
const fsx = @import("fsx.zig");

const Key = struct { dev: u64, ino: u64 };

const Du = struct {
    ctx: *applet.Ctx,
    all: bool = false,
    summarize: bool = false,
    max_depth: ?u64 = null,
    total: bool = false,
    apparent: bool = false,
    /// bytes per unit; 0 means "human readable"
    block: u128 = 1024,
    human_base: u64 = 1024,
    one_fs: bool = false,
    deref_all: bool = false,
    deref_args: bool = false,
    count_links: bool = false,
    separate: bool = false,
    nul: bool = false,
    status: u8 = 0,
    grand: u128 = 0,
    seen: std.AutoHashMapUnmanaged(Key, void) = .empty,

    fn measure(d: *const Du, i: fsx.Info) u64 {
        return if (d.apparent) i.size else i.blocks * 512;
    }

    fn complain(d: *Du, comptime fmt: []const u8, args: anytype) void {
        d.status = d.ctx.fail(fmt, args);
    }

    fn emit(d: *Du, bytes: u128, path: []const u8) !void {
        const w = d.ctx.out;
        if (d.block == 0) {
            var buf: [32]u8 = undefined;
            try w.writeAll(fsx.human(&buf, bytes, d.human_base));
        } else {
            try w.print("{d}", .{(bytes + d.block - 1) / d.block});
        }
        try w.writeByte('\t');
        try w.writeAll(path);
        try w.writeByte(if (d.nul) 0 else '\n');
    }

    const Result = struct { size: u128, is_dir: bool };

    /// One name and everything below it: null when it is left out (not
    /// there, a name met before, another device). `path` is what is
    /// printed, `name` what is looked at inside `dir` (so a deep tree is
    /// not walked from the top again for every file).
    fn visit(d: *Du, path: []const u8, dir: Io.Dir, name: []const u8, depth: u64, follow: bool, top_dev: u64, ancestors: *std.ArrayList(Key)) anyerror!?Result {
        const ctx = d.ctx;
        const info = fsx.stat(ctx.io, ctx.arena, dir, name, follow) catch |err| {
            d.complain("cannot access '{s}': {s}", .{ path, applet.errText(err) });
            return null;
        };
        return d.visitInfo(path, dir, name, info, depth, top_dev, ancestors);
    }

    fn visitInfo(d: *Du, path: []const u8, dir: Io.Dir, name: []const u8, info: fsx.Info, depth: u64, top_dev: u64, ancestors: *std.ArrayList(Key)) anyerror!?Result {
        const ctx = d.ctx;
        const own: u128 = d.measure(info);
        const shown = if (d.max_depth) |m| depth <= m else true;
        if (info.kind != .directory) {
            if (!d.count_links and info.nlink > 1) {
                const g = try d.seen.getOrPut(ctx.arena, .{ .dev = info.dev, .ino = info.ino });
                if (g.found_existing) return null;
            }
            if (shown and (d.all or depth == 0)) try d.emit(own, path);
            d.grand += own;
            return .{ .size = own, .is_dir = false };
        }
        if (d.one_fs and info.dev != top_dev) return null;
        const me: Key = .{ .dev = info.dev, .ino = info.ino };
        for (ancestors.items) |a| if (a.dev == me.dev and a.ino == me.ino) {
            ctx.warn("WARNING: Circular directory structure.\nThis almost certainly means that you have a corrupted file system.\nNOTIFY YOUR SYSTEM MANAGER.\nThe following directory is part of the cycle:\n  {s}", .{path});
            d.status = 1;
            return null;
        };
        try ancestors.append(ctx.arena, me);
        defer _ = ancestors.pop();
        d.grand += own;
        var total: u128 = own;
        var names: std.ArrayList([]const u8) = .empty;
        var opened: ?Io.Dir = null;
        if (dir.openDir(ctx.io, name, .{ .iterate = true })) |od| {
            opened = od;
            var it = od.iterate();
            while (it.next(ctx.io)) |maybe| {
                const e = maybe orelse break;
                try names.append(ctx.arena, try ctx.arena.dupe(u8, e.name));
            } else |err| d.complain("cannot read directory '{s}': {s}", .{ path, applet.errText(err) });
        } else |err| d.complain("cannot read directory '{s}': {s}", .{ path, applet.errText(err) });
        defer if (opened) |od| od.close(ctx.io);
        std.mem.sort([]const u8, names.items, {}, nameLess);
        const sep: []const u8 = if (path.len > 0 and path[path.len - 1] == '/') "" else "/";
        if (opened) |od| for (names.items) |n| {
            const child = try std.fmt.allocPrint(ctx.arena, "{s}{s}{s}", .{ path, sep, n });
            const r = (try d.visit(child, od, n, depth + 1, d.deref_all, top_dev, ancestors)) orelse continue;
            if (!(d.separate and r.is_dir)) total += r.size;
        };
        if (shown) try d.emit(total, path);
        return .{ .size = total, .is_dir = true };
    }
};

fn nameLess(_: void, a: []const u8, b: []const u8) bool {
    return std.mem.lessThan(u8, a, b);
}

/// -B's SIZE: digits (1 when none) and a suffix.
fn parseBlockSize(text: []const u8) ?u128 {
    var i: usize = 0;
    while (i < text.len and text[i] >= '0' and text[i] <= '9') i += 1;
    var n: u128 = 1;
    if (i > 0) {
        n = std.fmt.parseInt(u64, text[0..i], 10) catch return null;
    }
    const suffix = text[i..];
    if (suffix.len > 0) {
        const power = std.mem.indexOfScalar(u8, "KMGTPEZY", std.ascii.toUpper(suffix[0])) orelse return null;
        if (suffix[0] != std.ascii.toUpper(suffix[0]) and std.mem.indexOfScalar(u8, "kmg", suffix[0]) == null) return null;
        var base: u128 = 1024;
        const rest = suffix[1..];
        if (rest.len == 0 or std.mem.eql(u8, rest, "iB")) {} else if (std.mem.eql(u8, rest, "B")) {
            base = 1000;
        } else return null;
        var k: usize = 0;
        while (k <= power) : (k += 1) n *= base;
    } else if (i == 0) return null;
    if (n == 0) return null;
    return n;
}

pub fn run(ctx: *applet.Ctx, args: []const []const u8) anyerror!u8 {
    var p: opts.Parser = .{
        .args = args,
        .shorts = "abcd:hkmsxLPHDlS0B:",
        .longs = &.{
            .{ .name = "all", .short = 'a' },
            .{ .name = "bytes", .short = 'b' },
            .{ .name = "total", .short = 'c' },
            .{ .name = "max-depth", .arg = true, .short = 'd' },
            .{ .name = "human-readable", .short = 'h' },
            .{ .name = "summarize", .short = 's' },
            .{ .name = "one-file-system", .short = 'x' },
            .{ .name = "dereference", .short = 'L' },
            .{ .name = "no-dereference", .short = 'P' },
            .{ .name = "dereference-args", .short = 'D' },
            .{ .name = "count-links", .short = 'l' },
            .{ .name = "separate-dirs", .short = 'S' },
            .{ .name = "null", .short = '0' },
            .{ .name = "block-size", .arg = true, .short = 'B' },
            .{ .name = "apparent-size" },
            .{ .name = "si" },
        },
        .permute = true,
    };
    var d: Du = .{ .ctx = ctx };
    while (p.next(ctx.arena) catch |e| return p.report(ctx, e)) |o| switch (o.short) {
        'a' => d.all = true,
        'b' => {
            d.apparent = true;
            d.block = 1;
        },
        'c' => d.total = true,
        'd' => {
            d.max_depth = std.fmt.parseInt(u64, o.arg.?, 10) catch return ctx.fail("invalid maximum depth '{s}'", .{o.arg.?});
        },
        'h' => {
            d.block = 0;
            d.human_base = 1024;
        },
        'k' => d.block = 1024,
        'm' => d.block = 1 << 20,
        's' => d.summarize = true,
        'x' => d.one_fs = true,
        'L' => {
            d.deref_all = true;
            d.deref_args = true;
        },
        'P' => {
            d.deref_all = false;
            d.deref_args = false;
        },
        'H', 'D' => d.deref_args = true,
        'l' => d.count_links = true,
        'S' => d.separate = true,
        '0' => d.nul = true,
        'B' => d.block = parseBlockSize(o.arg.?) orelse return ctx.fail("invalid --block-size argument '{s}'", .{o.arg.?}),
        0 => if (std.mem.eql(u8, o.long, "apparent-size")) {
            d.apparent = true;
        } else {
            d.block = 0;
            d.human_base = 1000;
        },
        else => unreachable,
    };
    if (d.summarize and d.all) return ctx.fail("cannot both summarize and show all entries", .{});
    if (d.summarize) {
        if (d.max_depth) |m| if (m != 0) return ctx.fail("summarizing conflicts with --max-depth={d}", .{m});
        d.max_depth = 0;
    }
    const operands: []const []const u8 = if (p.rest().len == 0) &.{"."} else p.rest();

    var ancestors: std.ArrayList(Key) = .empty;
    for (operands) |name| {
        // the device of the operand, for -x
        const real = ctx.exe(name); // Windows: `prog` is `prog.exe` when that is all there is
        const top = fsx.stat(ctx.io, ctx.arena, ctx.cwd, real, d.deref_args or d.deref_all) catch |err| {
            d.complain("cannot access '{s}': {s}", .{ name, applet.errText(err) });
            continue;
        };
        _ = try d.visitInfo(name, ctx.cwd, real, top, 0, top.dev, &ancestors);
    }
    if (d.total) try d.emit(d.grand, "total");
    return d.status;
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

    fn init(f: *Fixture) !void {
        f.arena_state = .init(testing.allocator);
        const arena = f.arena_state.allocator();
        f.tmp = testing.tmpDir(.{ .iterate = true });
        f.env = .init(arena);
        f.in = .fixed("");
        f.out = .init(arena);
        f.err = .init(arena);
        f.ctx = .{ .io = testing.io, .arena = arena, .env = &f.env, .name = "du", .in = &f.in, .out = &f.out.writer, .err = &f.err.writer, .cwd = f.tmp.dir };
    }

    fn deinit(f: *Fixture) void {
        f.tmp.cleanup();
        f.arena_state.deinit();
    }

    fn go(f: *Fixture, status: u8, args: []const []const u8) ![]const u8 {
        f.out.writer.end = 0;
        f.err.writer.end = 0;
        try testing.expectEqual(status, try run(&f.ctx, args));
        return try f.ctx.arena.dupe(u8, f.out.written());
    }

    fn file(f: *Fixture, path: []const u8, n: usize) !void {
        if (std.fs.path.dirname(path)) |dn| try f.tmp.dir.createDirPath(testing.io, dn);
        const data = try f.ctx.arena.alloc(u8, n);
        @memset(data, 'x');
        try f.tmp.dir.writeFile(testing.io, .{ .sub_path = path, .data = data });
    }

    /// The apparent size of a directory itself, which depends on the file system.
    fn dirSize(f: *Fixture, path: []const u8) !u64 {
        return (try fsx.stat(testing.io, f.ctx.arena, f.tmp.dir, path, true)).size;
    }
};

test "block sizes" {
    try testing.expectEqual(@as(?u128, 1), parseBlockSize("1"));
    try testing.expectEqual(@as(?u128, 512), parseBlockSize("512"));
    try testing.expectEqual(@as(?u128, 1024), parseBlockSize("K"));
    try testing.expectEqual(@as(?u128, 1024), parseBlockSize("1K"));
    try testing.expectEqual(@as(?u128, 1000), parseBlockSize("KB"));
    try testing.expectEqual(@as(?u128, 1000), parseBlockSize("1KB"));
    try testing.expectEqual(@as(?u128, 1024), parseBlockSize("1KiB"));
    try testing.expectEqual(@as(?u128, 1 << 20), parseBlockSize("1M"));
    try testing.expectEqual(@as(?u128, 2 << 20), parseBlockSize("2MiB"));
    try testing.expectEqual(@as(?u128, 1000 * 1000 * 1000), parseBlockSize("GB"));
    try testing.expectEqual(@as(?u128, 1 << 70), parseBlockSize("Z"));
    try testing.expectEqual(@as(?u128, null), parseBlockSize("0"));
    try testing.expectEqual(@as(?u128, null), parseBlockSize(""));
    try testing.expectEqual(@as(?u128, null), parseBlockSize("x"));
    try testing.expectEqual(@as(?u128, null), parseBlockSize("1Q"));
    try testing.expectEqual(@as(?u128, null), parseBlockSize("1KX"));
    try testing.expectEqual(@as(?u128, null), parseBlockSize("-1"));
}

test "a tree: apparent sizes, depth, -a, -s, -c" {
    var f: Fixture = undefined;
    try f.init();
    defer f.deinit();
    try f.file("t/a", 5000);
    try f.file("t/sub/b", 10);
    try f.file("t/sub/deep/c", 7);
    const dt = try f.dirSize("t");
    const ds = try f.dirSize("t/sub");
    const dd = try f.dirSize("t/sub/deep");
    const deep = dd + 7;
    const sub = ds + 10 + deep;
    const t = dt + 5000 + sub;
    const arena = f.ctx.arena;
    try testing.expectEqualStrings(
        try std.fmt.allocPrint(arena, "{d}\tt/sub/deep\n{d}\tt/sub\n{d}\tt\n", .{ deep, sub, t }),
        try f.go(0, &.{ "-b", "t" }),
    );
    try testing.expectEqualStrings(
        try std.fmt.allocPrint(arena, "{d}\tt/a\n{d}\tt/sub/b\n{d}\tt/sub/deep/c\n{d}\tt/sub/deep\n{d}\tt/sub\n{d}\tt\n", .{ 5000, 10, 7, deep, sub, t }),
        try f.go(0, &.{ "-ab", "t" }),
    );
    try testing.expectEqualStrings(try std.fmt.allocPrint(arena, "{d}\tt\n", .{t}), try f.go(0, &.{ "-sb", "t" }));
    try testing.expectEqualStrings(try std.fmt.allocPrint(arena, "{d}\tt\n", .{t}), try f.go(0, &.{ "-b", "-d", "0", "t" }));
    try testing.expectEqualStrings(try std.fmt.allocPrint(arena, "{d}\tt/sub\n{d}\tt\n", .{ sub, t }), try f.go(0, &.{ "-b", "-d", "1", "t" }));
    try testing.expectEqualStrings(try std.fmt.allocPrint(arena, "{d}\tt/a\n{d}\tt/sub\n{d}\tt\n", .{ 5000, sub, t }), try f.go(0, &.{ "-ab", "--max-depth=1", "t" }));
    try testing.expectEqualStrings(try std.fmt.allocPrint(arena, "{d}\tt\n{d}\ttotal\n", .{ t, t }), try f.go(0, &.{ "-sbc", "t" }));
    // -S: a directory without its subdirectories
    try testing.expectEqualStrings(
        try std.fmt.allocPrint(arena, "{d}\tt/sub/deep\n{d}\tt/sub\n{d}\tt\n", .{ deep, ds + 10, dt + 5000 }),
        try f.go(0, &.{ "-bS", "t" }),
    );
    // a trailing slash, and the default operand
    try testing.expectEqualStrings(try std.fmt.allocPrint(arena, "{d}\tt/sub\n{d}\tt/\n", .{ sub, t }), try f.go(0, &.{ "-b", "-d", "1", "t/" }));
    const dot = try f.go(0, &.{ "-b", "-d", "0" });
    try testing.expect(std.mem.endsWith(u8, dot, "\t.\n"));
    const nul = try f.go(0, &.{ "-bs", "-0", "t/a" });
    try testing.expectEqualStrings("5000\tt/a\x00", nul);
    // -k, -m, -B on a known apparent size
    try testing.expectEqualStrings("5\tt/a\n", try f.go(0, &.{ "--apparent-size", "t/a" }));
    try testing.expectEqualStrings("5\tt/a\n", try f.go(0, &.{ "--apparent-size", "-k", "t/a" }));
    try testing.expectEqualStrings("1\tt/a\n", try f.go(0, &.{ "--apparent-size", "-m", "t/a" }));
    try testing.expectEqualStrings("10\tt/a\n", try f.go(0, &.{ "--apparent-size", "-B", "512", "t/a" }));
    try testing.expectEqualStrings("5\tt/a\n", try f.go(0, &.{ "--apparent-size", "-B", "KB", "t/a" }));
    try testing.expectEqualStrings("5\tt/a\n", try f.go(0, &.{ "-b", "-B", "1000", "t/a" }));
    try testing.expectEqualStrings("4.9K\tt/a\n", try f.go(0, &.{ "-bh", "t/a" }));
    try testing.expectEqualStrings("5.0k\tt/a\n", try f.go(0, &.{ "-b", "--si", "t/a" }));
    // the last unit option wins
    try testing.expectEqualStrings("5000\tt/a\n", try f.go(0, &.{ "-k", "-b", "t/a" }));
    try testing.expectEqualStrings("5\tt/a\n", try f.go(0, &.{ "-b", "-k", "t/a" }));
    // an operand is counted at each mention when it has one name, the total adds them
    try testing.expectEqualStrings("5000\tt/a\n5000\tt/a\n10000\ttotal\n", try f.go(0, &.{ "-bc", "t/a", "t/a" }));
}

test "disk usage is the allocated blocks, in 1K units, rounded up" {
    var f: Fixture = undefined;
    try f.init();
    defer f.deinit();
    try f.file("a", 5000);
    const st = try fsx.stat(testing.io, f.ctx.arena, f.tmp.dir, "a", true);
    const want = try std.fmt.allocPrint(f.ctx.arena, "{d}\ta\n", .{(st.blocks * 512 + 1023) / 1024});
    try testing.expectEqualStrings(want, try f.go(0, &.{"a"}));
    try testing.expectEqualStrings(want, try f.go(0, &.{ "-k", "a" }));
    const want_b = try std.fmt.allocPrint(f.ctx.arena, "{d}\ta\n", .{st.blocks * 512});
    try testing.expectEqualStrings(want_b, try f.go(0, &.{ "-B", "1", "a" }));
}

test "hard links are counted once, unless -l" {
    const builtin = @import("builtin");
    if (builtin.os.tag == .windows) return error.SkipZigTest;
    var f: Fixture = undefined;
    try f.init();
    defer f.deinit();
    try f.file("d/a", 3000);
    try f.tmp.dir.hardLink("d/a", f.tmp.dir, "d/hard", testing.io, .{});
    const arena = f.ctx.arena;
    const dd = try f.dirSize("d");
    try testing.expectEqualStrings(try std.fmt.allocPrint(arena, "{d}\td/a\n{d}\td\n", .{ 3000, dd + 3000 }), try f.go(0, &.{ "-ab", "d" }));
    try testing.expectEqualStrings(try std.fmt.allocPrint(arena, "{d}\td/a\n{d}\td/hard\n{d}\td\n", .{ 3000, 3000, dd + 6000 }), try f.go(0, &.{ "-abl", "d" }));
    // across operands
    try testing.expectEqualStrings("3000\td/a\n", try f.go(0, &.{ "-b", "d/a", "d/hard" }));
    try testing.expectEqualStrings("3000\td/a\n3000\td/hard\n", try f.go(0, &.{ "-bl", "d/a", "d/hard" }));
}

test "symbolic links: not followed unless -L (or -H for an operand)" {
    const builtin = @import("builtin");
    if (builtin.os.tag == .windows) return error.SkipZigTest;
    var f: Fixture = undefined;
    try f.init();
    defer f.deinit();
    try f.file("d/a", 3000);
    try f.file("e/z", 10);
    try f.tmp.dir.symLink(testing.io, "../e", "d/link", .{});
    try f.tmp.dir.symLink(testing.io, "d", "dl", .{});
    const arena = f.ctx.arena;
    const dd = try f.dirSize("d");
    const de = try f.dirSize("e");
    // the link itself has the length of its text: "../e" is 4
    try testing.expectEqualStrings(try std.fmt.allocPrint(arena, "{d}\td\n", .{dd + 3000 + 4}), try f.go(0, &.{ "-bs", "d" }));
    try testing.expectEqualStrings(try std.fmt.allocPrint(arena, "{d}\td\n", .{dd + 3000 + de + 10}), try f.go(0, &.{ "-bsL", "d" }));
    // an operand that is a link: itself, or with -H what it points to
    try testing.expectEqualStrings("1\tdl\n", try f.go(0, &.{ "-bs", "dl" }));
    try testing.expectEqualStrings(try std.fmt.allocPrint(arena, "{d}\tdl\n", .{dd + 3000 + 4}), try f.go(0, &.{ "-bsH", "dl" }));
    try testing.expectEqualStrings(try std.fmt.allocPrint(arena, "{d}\tdl/\n", .{dd + 3000 + 4}), try f.go(0, &.{ "-bs", "dl/" }));
    // a cycle through links is reported, not followed forever
    try f.tmp.dir.symLink(testing.io, "..", "d/up", .{});
    _ = try f.go(1, &.{ "-bsL", "d" });
    try testing.expect(std.mem.indexOf(u8, f.err.written(), "Circular") != null);
}

test "errors and options" {
    var f: Fixture = undefined;
    try f.init();
    defer f.deinit();
    try f.file("a", 100);
    try testing.expectEqualStrings("100\ta\n", try f.go(1, &.{ "-b", "nope", "a" }));
    try testing.expect(std.mem.indexOf(u8, f.err.written(), "cannot access 'nope'") != null);
    try testing.expectEqualStrings("100\ta\n100\ttotal\n", try f.go(1, &.{ "-bc", "nope", "a" }));
    _ = try f.go(1, &.{ "-d", "x", "a" });
    _ = try f.go(1, &.{ "-B", "0", "a" });
    _ = try f.go(1, &.{ "-sa", "a" });
    _ = try f.go(1, &.{ "-s", "-d", "1", "a" });
    _ = try f.go(2, &.{"-d"});
    _ = try f.go(2, &.{ "-Z", "a" });
    _ = try f.go(2, &.{ "--exclude=a", "a" });
    _ = try f.go(2, &.{ "-t", "1", "a" });
    _ = try f.go(2, &.{ "--time", "a" });
    try testing.expectEqualStrings("100\ta\n", try f.go(0, &.{ "-b", "--", "a" }));
}

test "du's cases" {
    try @import("casetest.zig").run(@embedFile("testdata/du.cases"), &run);
}
