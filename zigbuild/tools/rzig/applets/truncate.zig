//! truncate: set the size of files (GNU truncate; not in POSIX). Missing
//! files are created (mode 0666 before the umask) unless -c. A file made
//! longer reads as NUL bytes in the new part.
//!
//! Options: -s SIZE (--size), -r RFILE (--reference), -c (--no-create),
//! -o (--io-blocks: SIZE counts blocks of the file system's preferred I/O
//! size, st_blksize, instead of bytes). SIZE is decimal digits and an
//! optional suffix: K M G T P E (powers of 1024; k m g are the same),
//! KB MB GB ... (powers of 1000), KiB MiB ... (powers of 1024); Z and Y
//! are too large for 64 bits and are an error. SIZE may start with one of
//! `+` (the file's size plus SIZE), `-` (minus; not below 0), `<` (at
//! most SIZE), `>` (at least SIZE), `/` (rounded down to a multiple of
//! SIZE) or `%` (rounded up to a multiple). With -r the size starts as
//! RFILE's, and -s, when given, must then be relative. Without -r an
//! absolute SIZE is the new size.
//!
//! Neither -s nor -r, or no FILE, is exit status 2 (a command line the
//! applet does not take); a bad SIZE, a zero divisor, a file that cannot
//! be opened or resized is a message and status 1, the other files still
//! being done. A SIZE is decimal only ("0x10" and "010" are an error and
//! ten): uutils reads them in base 16 and 8, GNU does not.
//!
//! Windows, MSYS2's `.exe` rule (fsmode.exeFile, one function for every applet): `truncate -s 0 prog` is
//!   `prog.exe` when nothing is called `prog`. Linux and macOS: `prog` is never `prog.exe`.
const std = @import("std");
const builtin = @import("builtin");
const applet = @import("applet.zig");
const opts = @import("opts.zig");

const Mode = enum { absolute, add, sub, at_most, at_least, down, up };

const Spec = struct {
    mode: Mode,
    n: u64,
};

const SizeError = error{ Invalid, TooLarge };

/// A number with its suffix, as `Spec.n`.
fn parseNumber(text: []const u8) SizeError!u64 {
    var i: usize = 0;
    while (i < text.len and text[i] >= '0' and text[i] <= '9') i += 1;
    // a suffix alone counts once: "K" is 1024 (as GNU; uutils refuses "+K")
    var n: u64 = if (i == 0) 1 else 0;
    if (i == 0 and (text.len == 0 or std.mem.indexOfScalar(u8, "KMGTPEZYkmg", text[0]) == null)) return error.Invalid;
    for (text[0..i]) |c| {
        n = std.math.mul(u64, n, 10) catch return error.TooLarge;
        n = std.math.add(u64, n, c - '0') catch return error.TooLarge;
    }
    const suffix = text[i..];
    if (suffix.len == 0) return n;
    const letters = "KMGTPEZY";
    const lead = std.ascii.toUpper(suffix[0]);
    const power = std.mem.indexOfScalar(u8, letters, lead) orelse return error.Invalid;
    if (suffix[0] != lead and std.mem.indexOfScalar(u8, "kmg", suffix[0]) == null) return error.Invalid;
    var base: u64 = 1024;
    const rest = suffix[1..];
    if (rest.len == 0) {} else if (std.mem.eql(u8, rest, "B")) {
        base = 1000;
    } else if (std.mem.eql(u8, rest, "iB")) {} else return error.Invalid;
    var k: usize = 0;
    while (k <= power) : (k += 1) n = std.math.mul(u64, n, base) catch return error.TooLarge;
    return n;
}

fn parseSpec(text: []const u8) SizeError!Spec {
    if (text.len == 0) return error.Invalid;
    var mode: Mode = .absolute;
    var body = text;
    switch (text[0]) {
        '+' => mode = .add,
        '-' => mode = .sub,
        '<' => mode = .at_most,
        '>' => mode = .at_least,
        '/' => mode = .down,
        '%' => mode = .up,
        else => {},
    }
    if (mode != .absolute) body = text[1..];
    return .{ .mode = mode, .n = try parseNumber(body) };
}

const max_size: u64 = std.math.maxInt(i64);

/// The new size for a file now `cur` long, or null when a divisor is zero.
fn apply(spec: Spec, cur: u64) error{ DivideByZero, TooLarge }!u64 {
    const r: u64 = switch (spec.mode) {
        .absolute => spec.n,
        .add => std.math.add(u64, cur, spec.n) catch return error.TooLarge,
        .sub => if (spec.n > cur) 0 else cur - spec.n,
        .at_most => @min(cur, spec.n),
        .at_least => @max(cur, spec.n),
        .down => blk: {
            if (spec.n == 0) return error.DivideByZero;
            break :blk cur / spec.n * spec.n;
        },
        .up => blk: {
            if (spec.n == 0) return error.DivideByZero;
            const q = (cur + spec.n - 1) / spec.n;
            break :blk std.math.mul(u64, q, spec.n) catch return error.TooLarge;
        },
    };
    if (r > max_size) return error.TooLarge;
    return r;
}

pub fn run(ctx: *applet.Ctx, args: []const []const u8) anyerror!u8 {
    var p: opts.Parser = .{
        .args = args,
        .shorts = "cos:r:",
        .longs = &.{
            .{ .name = "no-create", .short = 'c' },
            .{ .name = "io-blocks", .short = 'o' },
            .{ .name = "size", .arg = true, .short = 's' },
            .{ .name = "reference", .arg = true, .short = 'r' },
        },
        .permute = true,
    };
    var no_create = false;
    var io_blocks = false;
    var size_text: ?[]const u8 = null;
    var ref_name: ?[]const u8 = null;
    while (p.next(ctx.arena) catch |e| return p.report(ctx, e)) |o| switch (o.short) {
        'c' => no_create = true,
        'o' => io_blocks = true,
        's' => size_text = o.arg.?,
        'r' => ref_name = o.arg.?,
        else => unreachable,
    };
    const files = p.rest();
    if (size_text == null and ref_name == null) return ctx.usage("you must specify either --size or --reference", .{});
    if (files.len == 0) return ctx.usage("missing file operand", .{});

    var spec: ?Spec = null;
    if (size_text) |t| {
        spec = parseSpec(t) catch |e| return ctx.fail("invalid number: '{s}'{s}", .{ t, if (e == error.TooLarge) ": value too large" else "" });
        if (ref_name != null and spec.?.mode == .absolute) return ctx.usage("you must specify a relative size with a reference file", .{});
    }
    var ref_size: u64 = 0;
    var ref_block: u64 = 1;
    if (ref_name) |r| {
        const st = ctx.cwd.statFile(ctx.io, ctx.exe(r), .{}) catch |err| return ctx.fail("cannot stat '{s}': {s}", .{ r, applet.errText(err) });
        ref_size = st.size;
        ref_block = st.block_size;
    }

    var status: u8 = 0;
    for (files) |name| {
        const real = ctx.exe(name); // Windows: `truncate prog` is `prog.exe` when that is all there is
        const file = (if (no_create)
            ctx.cwd.openFile(ctx.io, real, .{ .mode = .write_only })
        else
            ctx.cwd.createFile(ctx.io, real, .{ .truncate = false })) catch |err| {
            if (no_create and err == error.FileNotFound) continue;
            status = ctx.fail("cannot open '{s}' for writing: {s}", .{ name, applet.errText(err) });
            continue;
        };
        defer file.close(ctx.io);
        // (a Windows handle opened for writing only may not be asked its attributes: ask by name there)
        const st = (if (builtin.os.tag == .windows) ctx.cwd.statFile(ctx.io, real, .{}) else file.stat(ctx.io)) catch |err| {
            status = ctx.fail("cannot fstat '{s}': {s}", .{ name, applet.errText(err) });
            continue;
        };
        const block: u64 = if (io_blocks) @max(st.block_size, 1) else 1;
        const base: u64 = if (ref_name != null) ref_size else st.size;
        var target: u64 = base;
        if (spec) |s0| {
            var s = s0;
            if (io_blocks) s.n = std.math.mul(u64, s.n, if (ref_name != null) @max(ref_block, 1) else block) catch {
                status = ctx.fail("invalid number: size too large", .{});
                continue;
            };
            target = apply(s, base) catch |e| {
                status = ctx.fail("{s}", .{if (e == error.DivideByZero) "division by zero" else "size too large"});
                continue;
            };
        }
        file.setLength(ctx.io, target) catch |err| {
            status = ctx.fail("failed to truncate '{s}' at {d} bytes: {s}", .{ name, target, applet.errText(err) });
            continue;
        };
    }
    return status;
}

test "sizes and suffixes" {
    const t = std.testing;
    try t.expectEqual(@as(u64, 5), try parseNumber("5"));
    try t.expectEqual(@as(u64, 1024), try parseNumber("1K"));
    try t.expectEqual(@as(u64, 1024), try parseNumber("1k"));
    try t.expectEqual(@as(u64, 1000), try parseNumber("1KB"));
    try t.expectEqual(@as(u64, 2048), try parseNumber("2KiB"));
    try t.expectEqual(@as(u64, 1 << 20), try parseNumber("1M"));
    try t.expectEqual(@as(u64, 1000000), try parseNumber("1MB"));
    try t.expectEqual(@as(u64, 1 << 30), try parseNumber("1G"));
    try t.expectEqual(@as(u64, 1 << 40), try parseNumber("1T"));
    try t.expectEqual(@as(u64, 1 << 50), try parseNumber("1P"));
    try t.expectEqual(@as(u64, 1 << 60), try parseNumber("1E"));
    try t.expectEqual(@as(u64, 10), try parseNumber("010"));
    try t.expectError(error.TooLarge, parseNumber("1Z"));
    try t.expectError(error.TooLarge, parseNumber("1Y"));
    try t.expectError(error.TooLarge, parseNumber("99999999999999999999"));
    try t.expectError(error.Invalid, parseNumber("0x10"));
    try t.expectError(error.Invalid, parseNumber(""));
    try t.expectEqual(@as(u64, 1024), try parseNumber("K"));
    try t.expectEqual(@as(u64, 1000), try parseNumber("KB"));
    try t.expectError(error.Invalid, parseNumber("B"));
    try t.expectError(error.Invalid, parseNumber("b"));
    try t.expectError(error.Invalid, parseNumber("5e"));
    try t.expectError(error.Invalid, parseNumber("1B"));
    try t.expectError(error.Invalid, parseNumber("1b"));
    try t.expectError(error.Invalid, parseNumber("1w"));
    try t.expectError(error.Invalid, parseNumber("1KX"));
    try t.expectError(error.Invalid, parseNumber("1 K"));
    try t.expectError(error.Invalid, parseNumber("-5"));
}

test "the modes" {
    const t = std.testing;
    try t.expectEqual(@as(u64, 7), try apply(try parseSpec("7"), 100));
    try t.expectEqual(@as(u64, 13), try apply(try parseSpec("+3"), 10));
    try t.expectEqual(@as(u64, 7), try apply(try parseSpec("-3"), 10));
    try t.expectEqual(@as(u64, 0), try apply(try parseSpec("-30"), 10));
    try t.expectEqual(@as(u64, 4), try apply(try parseSpec("<4"), 10));
    try t.expectEqual(@as(u64, 10), try apply(try parseSpec("<40"), 10));
    try t.expectEqual(@as(u64, 40), try apply(try parseSpec(">40"), 10));
    try t.expectEqual(@as(u64, 10), try apply(try parseSpec(">4"), 10));
    try t.expectEqual(@as(u64, 8), try apply(try parseSpec("/4"), 10));
    try t.expectEqual(@as(u64, 12), try apply(try parseSpec("%4"), 10));
    try t.expectEqual(@as(u64, 8), try apply(try parseSpec("%4"), 8));
    try t.expectEqual(@as(u64, 0), try apply(try parseSpec("/4"), 3));
    try t.expectEqual(@as(u64, 0), try apply(try parseSpec("%4"), 0));
    try t.expectError(error.DivideByZero, apply(try parseSpec("/0"), 5));
    try t.expectError(error.DivideByZero, apply(try parseSpec("%0"), 5));
    try t.expectError(error.Invalid, parseSpec("<-5"));
    try t.expectEqual(@as(u64, 1024), try apply(try parseSpec("+K"), 0));
    try t.expectError(error.TooLarge, apply(try parseSpec("+9223372036854775807"), 10));
}

test "a real file grows with NULs, shrinks, and -c does not create" {
    const io = std.testing.io;
    var arena_state: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    try tmp.dir.writeFile(io, .{ .sub_path = "f", .data = "abcdef" });
    var env: std.process.Environ.Map = .init(arena);
    var in: std.Io.Reader = .fixed("");
    var out: std.Io.Writer.Allocating = .init(arena);
    var err: std.Io.Writer.Allocating = .init(arena);
    var ctx: applet.Ctx = .{ .io = io, .arena = arena, .env = &env, .name = "truncate", .in = &in, .out = &out.writer, .err = &err.writer, .cwd = tmp.dir };
    try t_expect(try run(&ctx, &.{ "-s", "+1K", "f" }), 0);
    try std.testing.expectEqual(@as(u64, 1030), (try tmp.dir.statFile(io, "f", .{})).size);
    try t_expect(try run(&ctx, &.{ "-s", "3", "f", "g" }), 0);
    try std.testing.expectEqual(@as(u64, 3), (try tmp.dir.statFile(io, "g", .{})).size);
    const text = try tmp.dir.readFileAlloc(io, "f", arena, .unlimited);
    try std.testing.expectEqualStrings("abc", text);
    try t_expect(try run(&ctx, &.{ "-r", "f", "-s", "+2", "h" }), 0);
    try std.testing.expectEqual(@as(u64, 5), (try tmp.dir.statFile(io, "h", .{})).size);
    try t_expect(try run(&ctx, &.{ "-c", "-s", "3", "nope" }), 0);
    try std.testing.expectError(error.FileNotFound, tmp.dir.statFile(io, "nope", .{}));
    // -o: blocks of the file system's preferred size
    try t_expect(try run(&ctx, &.{ "-o", "-s", "2", "o" }), 0);
    const st = try tmp.dir.statFile(io, "o", .{});
    try std.testing.expectEqual(@as(u64, 2) * st.block_size, st.size);
}

fn t_expect(got: u8, want: u8) !void {
    try std.testing.expectEqual(want, got);
}

test "truncate's cases" {
    try @import("casetest.zig").run(@embedFile("testdata/truncate.cases"), &run);
}
