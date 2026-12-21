//! md5sum, sha1sum, sha256sum, sha384sum, sha512sum: one file, one `run`
//! function per name (the digests are std.crypto.hash's).
//!
//! Printing: for each operand (`-` and no operand are stdin) a line
//! `HASH  name` (two spaces; `HASH *name` with -b), or with --tag the BSD
//! style `ALGO (name) = HASH`. A name with a backslash or a newline is
//! written with a leading `\` and `\\`, `\n` in place of the bytes (not
//! with -z). A file that cannot be read gets a message, the other files
//! are still done, and the status is 1.
//!
//! Checking (-c): each operand is a list of such lines (the plain form
//! with one or two blanks, the tagged form of the same algorithm, either
//! with a leading `\` and escaped name; empty lines and lines starting
//! with `#` are skipped; a CR before the newline is ignored: a list made on
//! Windows works, where MSYS2's tools read the CR as part of the name and fail with
//! `a\r: FAILED open or read`; a CR at the very end of the file, with no newline
//! after it, is part of the name, as there), and for each
//! line prints `name: OK`, `name: FAILED` or `name: FAILED open or read`.
//! Then the warnings on stderr: how many lines were improperly formatted,
//! files could not be read, checksums did not match; and the status is 1
//! when any file failed or a list had no properly formatted line. A hash
//! may be in upper case.
//!
//! Options: -b/--binary, -t/--text, -c/--check, -w/--warn (a message for
//! each improper line), --status (no output at all, only the status),
//! --quiet (no `OK` lines), --strict (an improper line makes the status
//! 1), --ignore-missing (a listed file that does not exist is skipped; if
//! no file was verified the status is 1), --tag, -z/--zero (lines end in
//! NUL and names are not escaped), --help, --version. The options that
//! only mean something with -c (--status, --quiet, --strict, --warn,
//! --ignore-missing) and --tag with -c, --tag with --text are a message
//! and status 1, as GNU's. -b and -t with -c are accepted and ignored.
const std = @import("std");
const mem = std.mem;
const Io = std.Io;
const applet = @import("applet.zig");
const opts = @import("opts.zig");

const Algo = enum { md5, sha1, sha256, sha384, sha512 };

fn Hasher(comptime a: Algo) type {
    return switch (a) {
        .md5 => std.crypto.hash.Md5,
        .sha1 => std.crypto.hash.Sha1,
        .sha256 => std.crypto.hash.sha2.Sha256,
        .sha384 => std.crypto.hash.sha2.Sha384,
        .sha512 => std.crypto.hash.sha2.Sha512,
    };
}

fn digestLen(a: Algo) usize {
    return switch (a) {
        inline else => |x| Hasher(x).digest_length,
    };
}

/// The name BSD style lines and the improper-line message use.
fn label(a: Algo) []const u8 {
    return switch (a) {
        .md5 => "MD5",
        .sha1 => "SHA1",
        .sha256 => "SHA256",
        .sha384 => "SHA384",
        .sha512 => "SHA512",
    };
}

/// The digest of everything `r` gives, in `out`; its length.
fn digestReader(a: Algo, r: *Io.Reader, out: *[64]u8) error{ReadFailed}!usize {
    var buf: [65536]u8 = undefined;
    switch (a) {
        inline else => |x| {
            const H = Hasher(x);
            var h = H.init(.{});
            while (true) {
                const n = try r.readSliceShort(&buf);
                h.update(buf[0..n]);
                // a short read is the end of the stream
                if (n < buf.len) break;
            }
            h.final(out[0..H.digest_length]);
            return H.digest_length;
        },
    }
}

/// The digest of the file `name` (stdin for `-`), or the error that
/// stopped it (for `applet.errText`).
fn digestPath(ctx: *applet.Ctx, a: Algo, name: []const u8, out: *[64]u8) anyerror!usize {
    if (mem.eql(u8, name, "-")) {
        return digestReader(a, ctx.in, out) catch return error.InputOutput;
    }
    const file = try ctx.cwd.openFile(ctx.io, ctx.operand(name), .{});
    defer file.close(ctx.io);
    var rbuf: [65536]u8 = undefined;
    var r = file.readerStreaming(ctx.io, &rbuf);
    return digestReader(a, &r.interface, out) catch return r.err orelse error.InputOutput;
}

const Flags = struct {
    binary: bool = false,
    text: bool = false,
    check: bool = false,
    warn: bool = false,
    status: bool = false,
    quiet: bool = false,
    strict: bool = false,
    ignore_missing: bool = false,
    tag: bool = false,
    zero: bool = false,
};

fn writeName(w: *Io.Writer, name: []const u8) Io.Writer.Error!void {
    for (name) |c| switch (c) {
        '\\' => try w.writeAll("\\\\"),
        '\n' => try w.writeAll("\\n"),
        else => try w.writeByte(c),
    };
}

fn needsEscape(name: []const u8) bool {
    return mem.indexOfAny(u8, name, "\\\n") != null;
}

fn print(ctx: *applet.Ctx, a: Algo, f: Flags, name: []const u8, digest: []const u8) !void {
    const escape = !f.zero and needsEscape(name);
    const w = ctx.out;
    if (escape) try w.writeByte('\\');
    if (f.tag) {
        try w.print("{s} (", .{label(a)});
        if (escape) try writeName(w, name) else try w.writeAll(name);
        try w.writeAll(") = ");
        try w.printHex(digest, .lower);
    } else {
        try w.printHex(digest, .lower);
        try w.writeAll(if (f.binary) " *" else "  ");
        if (escape) try writeName(w, name) else try w.writeAll(name);
    }
    try w.writeByte(if (f.zero) 0 else '\n');
}

fn isHex(s: []const u8) bool {
    for (s) |c| if (!std.ascii.isHex(c)) return false;
    return true;
}

const Line = struct { name: []const u8, hex: []const u8 };

/// The name `\\` and `\n` escapes of an escaped line stand for; null for
/// any other backslash sequence.
fn unescape(arena: std.mem.Allocator, s: []const u8) ?[]const u8 {
    if (mem.indexOfScalar(u8, s, '\\') == null) return s;
    var out: std.ArrayList(u8) = .empty;
    var i: usize = 0;
    while (i < s.len) : (i += 1) {
        if (s[i] != '\\') {
            out.append(arena, s[i]) catch return null;
            continue;
        }
        i += 1;
        if (i == s.len) return null;
        out.append(arena, switch (s[i]) {
            '\\' => '\\',
            'n' => '\n',
            else => return null,
        }) catch return null;
    }
    return out.items;
}

/// A line of a checksum list: the plain `HASH  name` / `HASH *name`, or the
/// tagged `ALGO (name) = HASH` (a space before the `(` is optional), each
/// with an optional leading `\` that says the name is escaped. Null when it
/// is neither (a hash of the wrong length or with a non-hex digit, no two
/// characters between hash and name, an empty name, another algorithm).
fn parseLine(arena: std.mem.Allocator, a: Algo, line_in: []const u8) ?Line {
    var s = line_in;
    var escaped = false;
    if (s.len > 0 and s[0] == '\\') {
        escaped = true;
        s = s[1..];
    }
    const hl = digestLen(a) * 2;
    var name: []const u8 = undefined;
    var hex: []const u8 = undefined;
    if (mem.startsWith(u8, s, label(a))) {
        var rest = s[label(a).len..];
        if (rest.len > 0 and rest[0] == ' ') rest = rest[1..];
        if (rest.len == 0 or rest[0] != '(') return null;
        rest = rest[1..];
        if (rest.len < hl + 4) return null;
        const at = rest.len - hl - 4;
        if (!mem.eql(u8, rest[at .. at + 4], ") = ")) return null;
        name = rest[0..at];
        hex = rest[at + 4 ..];
    } else {
        if (s.len < hl + 2) return null;
        hex = s[0..hl];
        if (s[hl] != ' ' or (s[hl + 1] != ' ' and s[hl + 1] != '*')) return null;
        name = s[hl + 2 ..];
    }
    if (!isHex(hex) or name.len == 0) return null;
    if (escaped) name = unescape(arena, name) orelse return null;
    return .{ .name = name, .hex = hex };
}

fn plural(n: usize, one: []const u8, many: []const u8) []const u8 {
    return if (n == 1) one else many;
}

/// -c: 1 when any list failed.
fn check(ctx: *applet.Ctx, a: Algo, f: Flags, operands: []const []const u8) !u8 {
    var failed = false;
    for (operands) |path| {
        const shown: []const u8 = if (mem.eql(u8, path, "-")) "standard input" else path;
        const data = ctx.readAll(path) catch |err| {
            ctx.warn("{s}: {s}", .{ path, applet.errText(err) });
            failed = true;
            continue;
        };
        var proper: usize = 0;
        var bad: usize = 0;
        var missing: usize = 0;
        var mismatched: usize = 0;
        var matched: usize = 0;
        var lineno: usize = 0;
        var it = mem.splitScalar(u8, data, '\n');
        while (it.next()) |raw| {
            lineno += 1;
            if (raw.len == 0 and it.peek() == null) break;
            // a CR before the LF ends a line (a list made on Windows); one at the very end of the file, with no LF
            // after it, is part of the name, as GNU's and MSYS2's tools read it
            const line = if (raw.len > 0 and raw[raw.len - 1] == '\r' and it.peek() != null) raw[0 .. raw.len - 1] else raw;
            if (line.len == 0 or line[0] == '#') continue;
            const p = parseLine(ctx.arena, a, line) orelse {
                bad += 1;
                if (f.warn and !f.status) ctx.warn("{s}: {d}: improperly formatted {s} checksum line", .{ shown, lineno, label(a) });
                continue;
            };
            proper += 1;
            var buf: [64]u8 = undefined;
            const n = digestPath(ctx, a, p.name, &buf) catch |err| {
                if (f.ignore_missing and err == error.FileNotFound) continue;
                missing += 1;
                if (!f.status) {
                    try ctx.out.print("{s}: FAILED open or read\n", .{p.name});
                    ctx.warn("{s}: {s}", .{ p.name, applet.errText(err) });
                }
                continue;
            };
            var got: [128]u8 = undefined;
            const hex = std.fmt.bufPrint(&got, "{x}", .{buf[0..n]}) catch unreachable;
            if (std.ascii.eqlIgnoreCase(hex, p.hex)) {
                matched += 1;
                if (!f.quiet and !f.status) try ctx.out.print("{s}: OK\n", .{p.name});
            } else {
                mismatched += 1;
                if (!f.status) try ctx.out.print("{s}: FAILED\n", .{p.name});
            }
        }
        if (proper == 0) {
            if (!f.status) ctx.warn("{s}: no properly formatted checksum lines found", .{shown});
            failed = true;
            continue;
        }
        if (!f.status) {
            if (bad > 0) ctx.warn("WARNING: {d} {s} improperly formatted", .{ bad, plural(bad, "line is", "lines are") });
            if (missing > 0) ctx.warn("WARNING: {d} listed {s} could not be read", .{ missing, plural(missing, "file", "files") });
            if (mismatched > 0) ctx.warn("WARNING: {d} computed {s} did NOT match", .{ mismatched, plural(mismatched, "checksum", "checksums") });
        }
        if (missing > 0 or mismatched > 0 or (f.strict and bad > 0)) failed = true;
        if (f.ignore_missing and matched + mismatched == 0) {
            if (!f.status) ctx.warn("{s}: no file was verified", .{shown});
            failed = true;
        }
    }
    return if (failed) 1 else 0;
}

fn runAlgo(ctx: *applet.Ctx, args: []const []const u8, a: Algo) anyerror!u8 {
    const longs = [_]opts.Long{
        .{ .name = "binary", .short = 'b' },
        .{ .name = "check", .short = 'c' },
        .{ .name = "text", .short = 't' },
        .{ .name = "warn", .short = 'w' },
        .{ .name = "zero", .short = 'z' },
        .{ .name = "tag" },
        .{ .name = "status" },
        .{ .name = "quiet" },
        .{ .name = "strict" },
        .{ .name = "ignore-missing" },
        .{ .name = "help" },
        .{ .name = "version" },
    };
    var p: opts.Parser = .{ .args = args, .shorts = "bctwz", .longs = &longs, .permute = true };
    var f: Flags = .{};
    while (p.next(ctx.arena) catch |e| return p.report(ctx, e)) |o| {
        switch (o.short) {
            'b' => {
                f.binary = true;
                f.text = false;
            },
            't' => {
                f.text = true;
                f.binary = false;
            },
            'c' => f.check = true,
            'w' => f.warn = true,
            'z' => f.zero = true,
            else => {
                const l = o.long;
                if (mem.eql(u8, l, "tag")) {
                    f.tag = true;
                } else if (mem.eql(u8, l, "status")) {
                    f.status = true;
                } else if (mem.eql(u8, l, "quiet")) {
                    f.quiet = true;
                } else if (mem.eql(u8, l, "strict")) {
                    f.strict = true;
                } else if (mem.eql(u8, l, "ignore-missing")) {
                    f.ignore_missing = true;
                } else if (mem.eql(u8, l, "help")) {
                    try ctx.out.print("Usage: {s} [OPTION]... [FILE]...\nPrint or check {s} checksums.\nWith no FILE, or when FILE is -, read standard input.\n" ++
                        "  -b, --binary   read in binary mode\n  -c, --check    read checksums from the FILEs and check them\n" ++
                        "      --tag      create a BSD-style checksum\n  -t, --text     read in text mode (default)\n" ++
                        "  -z, --zero     end each output line with NUL, not newline\n" ++
                        "  -w, --warn     warn about improperly formatted checksum lines\n" ++
                        "      --status   with -c: output nothing, the status shows success\n" ++
                        "      --quiet    with -c: do not print OK for each verified file\n" ++
                        "      --strict   with -c: exit non-zero for improperly formatted lines\n" ++
                        "      --ignore-missing  with -c: do not fail for missing files\n", .{ ctx.name, label(a) });
                    return 0;
                } else if (mem.eql(u8, l, "version")) {
                    try ctx.out.print("{s} (rzig applets)\n", .{ctx.name});
                    return 0;
                } else unreachable;
            },
        }
    }
    if (f.check) {
        if (f.tag) return ctx.fail("the --tag option is meaningless when verifying checksums", .{});
    } else {
        if (f.ignore_missing) return ctx.fail("the --ignore-missing option is meaningful only when verifying checksums", .{});
        if (f.quiet) return ctx.fail("the --quiet option is meaningful only when verifying checksums", .{});
        if (f.status) return ctx.fail("the --status option is meaningful only when verifying checksums", .{});
        if (f.strict) return ctx.fail("the --strict option is meaningful only when verifying checksums", .{});
        if (f.warn) return ctx.fail("the --warn option is meaningful only when verifying checksums", .{});
    }
    if (f.tag and f.text) return ctx.fail("--tag does not support --text mode", .{});
    const operands: []const []const u8 = if (p.rest().len == 0) &.{"-"} else p.rest();
    if (f.check) return check(ctx, a, f, operands);
    var status: u8 = 0;
    for (operands) |name| {
        var buf: [64]u8 = undefined;
        const n = digestPath(ctx, a, name, &buf) catch |err| {
            status = ctx.fail("{s}: {s}", .{ name, applet.errText(err) });
            continue;
        };
        try print(ctx, a, f, name, buf[0..n]);
    }
    return status;
}

pub fn md5sum(ctx: *applet.Ctx, args: []const []const u8) anyerror!u8 {
    return runAlgo(ctx, args, .md5);
}
pub fn sha1sum(ctx: *applet.Ctx, args: []const []const u8) anyerror!u8 {
    return runAlgo(ctx, args, .sha1);
}
pub fn sha256sum(ctx: *applet.Ctx, args: []const []const u8) anyerror!u8 {
    return runAlgo(ctx, args, .sha256);
}
pub fn sha384sum(ctx: *applet.Ctx, args: []const []const u8) anyerror!u8 {
    return runAlgo(ctx, args, .sha384);
}
pub fn sha512sum(ctx: *applet.Ctx, args: []const []const u8) anyerror!u8 {
    return runAlgo(ctx, args, .sha512);
}

const testing = std.testing;

fn runOn(a: Algo, args: []const []const u8, input: []const u8, out: *std.ArrayList(u8), arena: std.mem.Allocator) !u8 {
    var env: std.process.Environ.Map = .init(arena);
    var in: Io.Reader = .fixed(input);
    var o: Io.Writer.Allocating = .init(arena);
    var e: Io.Writer.Allocating = .init(arena);
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    var ctx: applet.Ctx = .{ .io = testing.io, .arena = arena, .env = &env, .name = "t", .in = &in, .out = &o.writer, .err = &e.writer, .cwd = tmp.dir };
    const st = try runAlgo(&ctx, args, a);
    try out.appendSlice(arena, o.written());
    return st;
}

test "digests of zero bytes of several sizes against the host's tools" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const Row = struct { n: usize, a: Algo, hex: []const u8 };
    const rows = [_]Row{
        .{ .n = 0, .a = .md5, .hex = "d41d8cd98f00b204e9800998ecf8427e" },
        .{ .n = 0, .a = .sha1, .hex = "da39a3ee5e6b4b0d3255bfef95601890afd80709" },
        .{ .n = 0, .a = .sha256, .hex = "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855" },
        .{ .n = 0, .a = .sha384, .hex = "38b060a751ac96384cd9327eb1b1e36a21fdb71114be07434c0cc7bf63f6e1da274edebfe76f65fbd51ad2f14898b95b" },
        .{ .n = 0, .a = .sha512, .hex = "cf83e1357eefb8bdf1542850d66d8007d620e4050b5715dc83f4a921d36ce9ce47d0d13c5d85f2b0ff8318d2877eec2f63b931bd47417a81a538327af927da3e" },
        .{ .n = 1, .a = .md5, .hex = "93b885adfe0da089cdf634904fd59f71" },
        .{ .n = 1, .a = .sha1, .hex = "5ba93c9db0cff93f52b521d7420e43f6eda2784f" },
        .{ .n = 1, .a = .sha256, .hex = "6e340b9cffb37a989ca544e6bb780a2c78901d3fb33738768511a30617afa01d" },
        .{ .n = 1, .a = .sha384, .hex = "bec021b4f368e3069134e012c2b4307083d3a9bdd206e24e5f0d86e13d6636655933ec2b413465966817a9c208a11717" },
        .{ .n = 1, .a = .sha512, .hex = "b8244d028981d693af7b456af8efa4cad63d282e19ff14942c246e50d9351d22704a802a71c3580b6370de4ceb293c324a8423342557d4e5c38438f0e36910ee" },
        .{ .n = 65536, .a = .md5, .hex = "fcd6bcb56c1689fcef28b57c22475bad" },
        .{ .n = 65536, .a = .sha1, .hex = "1adc95bebe9eea8c112d40cd04ab7a8d75c4f961" },
        .{ .n = 65536, .a = .sha256, .hex = "de2f256064a0af797747c2b97505dc0b9f3df0de4f489eac731c23ae9ca9cc31" },
        .{ .n = 65536, .a = .sha384, .hex = "69fca46943118a952e4f165e122a47f2b7b5336fa8fa1674a26437d183a7e947f15a4a0afabece6d6b28e3c84f60fac2" },
        .{ .n = 65536, .a = .sha512, .hex = "73e4153936dab198397b74ee9efc26093dda721eaab2f8d92786891153b45b04265a161b169c988edb0db2c53124607b6eaaa816559c5ce54f3dbc9fa6a7a4b2" },
        .{ .n = 65537, .a = .md5, .hex = "0b76eb861bbfc3afd2905c01d37b320c" },
        .{ .n = 65537, .a = .sha1, .hex = "98cb09a876245bf113424e8114af2ba9ba9f2658" },
        .{ .n = 65537, .a = .sha256, .hex = "3266304f31be278d06c3bd3eb9aa3e00c59bedec0a890de466568b0b90b0e01f" },
        .{ .n = 65537, .a = .sha384, .hex = "71860424d1dabfd54f5bd245c2018beae9da8cb34c0216622ab655d91b131c38f612d1dc7ed1cdc5eb21f55141469ca5" },
        .{ .n = 65537, .a = .sha512, .hex = "490821004e5a6025fe335a11f6c27b0f73cae0434bd9d2e5ac7aee3370bd421718cad7d8fbfd5f39153b6ca3b05faede68f5d6e462eeaf143bb034791ceb72ab" },
        .{ .n = 300000, .a = .md5, .hex = "4a21de7a58fb8ecb9a1b1f08a3068269" },
        .{ .n = 300000, .a = .sha1, .hex = "bae46700642c33ce9dbb4d78445eb61e8231b56e" },
        .{ .n = 300000, .a = .sha256, .hex = "886715e4051e827f4fe215df3053af3f85ad0d352db2c829c7487af6d78efe30" },
        .{ .n = 300000, .a = .sha384, .hex = "08de9d257e962b8e50f47655dc79077a1b99ff2b15e38a1830a564f7c77bfd680bcf8ecc8dae85e0b1d0344c3d392732" },
        .{ .n = 300000, .a = .sha512, .hex = "28562856abbd31d9934d11ff93244864ad8e59a041665e54ebf0723b4f9448b0d0ae6ac42e880c12a22b0206b221d32a31c650b36da5590c3cf72a556ad206bd" },
    };
    const zeros = try arena.alloc(u8, 300000);
    @memset(zeros, 0);
    for (rows) |row| {
        var out: std.ArrayList(u8) = .empty;
        // from stdin
        try testing.expectEqual(@as(u8, 0), try runOn(row.a, &.{}, zeros[0..row.n], &out, arena));
        try testing.expect(mem.startsWith(u8, out.items, row.hex));
        try testing.expectEqualStrings("  -\n", out.items[row.hex.len..]);
    }
}

test "stdin of every size around the buffer matches the one-shot digest" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const data = try arena.alloc(u8, 140000);
    for (data, 0..) |*b, i| b.* = @truncate(i *% 31 +% (i >> 8));
    const sizes = [_]usize{ 0, 1, 2, 55, 56, 63, 64, 65, 111, 112, 119, 120, 127, 128, 129, 4095, 4096, 4097, 65535, 65536, 65537, 131071, 131072, 131073, 140000 };
    for (sizes) |n| {
        var out: std.ArrayList(u8) = .empty;
        try testing.expectEqual(@as(u8, 0), try runOn(.sha512, &.{}, data[0..n], &out, arena));
        var want: [64]u8 = undefined;
        std.crypto.hash.sha2.Sha512.hash(data[0..n], &want, .{});
        const expect = try std.fmt.allocPrint(arena, "{x}  -\n", .{want[0..]});
        try testing.expectEqualStrings(expect, out.items);
        out.clearRetainingCapacity();
        try testing.expectEqual(@as(u8, 0), try runOn(.md5, &.{}, data[0..n], &out, arena));
        var w5: [16]u8 = undefined;
        std.crypto.hash.Md5.hash(data[0..n], &w5, .{});
        const e5 = try std.fmt.allocPrint(arena, "{x}  -\n", .{w5[0..]});
        try testing.expectEqualStrings(e5, out.items);
    }
}

test "a file larger than the internal buffer, through a path" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const data = try arena.alloc(u8, 200001);
    for (data, 0..) |*b, i| b.* = @truncate(i *% 7);
    try tmp.dir.writeFile(testing.io, .{ .sub_path = "big", .data = data });
    var env: std.process.Environ.Map = .init(arena);
    var in: Io.Reader = .fixed("");
    var o: Io.Writer.Allocating = .init(arena);
    var e: Io.Writer.Allocating = .init(arena);
    var ctx: applet.Ctx = .{ .io = testing.io, .arena = arena, .env = &env, .name = "sha512sum", .in = &in, .out = &o.writer, .err = &e.writer, .cwd = tmp.dir };
    try testing.expectEqual(@as(u8, 0), try runAlgo(&ctx, &.{"big"}, .sha512));
    var want: [64]u8 = undefined;
    std.crypto.hash.sha2.Sha512.hash(data, &want, .{});
    const expect = try std.fmt.allocPrint(arena, "{x}  big\n", .{want[0..]});
    try testing.expectEqualStrings(expect, o.written());
    // and checked back
    try tmp.dir.writeFile(testing.io, .{ .sub_path = "sums", .data = o.written() });
    o.clearRetainingCapacity();
    try testing.expectEqual(@as(u8, 0), try runAlgo(&ctx, &.{ "--status", "-c", "sums" }, .sha512));
    try testing.expectEqualStrings("", o.written());
    try testing.expectEqualStrings("", e.written());
}

test "a name with a newline is escaped, and checks back" {
    if (@import("builtin").os.tag == .windows) return error.SkipZigTest;
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    try tmp.dir.writeFile(testing.io, .{ .sub_path = "a\nb\\c", .data = "abc" });
    var env: std.process.Environ.Map = .init(arena);
    var in: Io.Reader = .fixed("");
    var o: Io.Writer.Allocating = .init(arena);
    var e: Io.Writer.Allocating = .init(arena);
    var ctx: applet.Ctx = .{ .io = testing.io, .arena = arena, .env = &env, .name = "md5sum", .in = &in, .out = &o.writer, .err = &e.writer, .cwd = tmp.dir };
    try testing.expectEqual(@as(u8, 0), try runAlgo(&ctx, &.{"a\nb\\c"}, .md5));
    try testing.expectEqualStrings("\\900150983cd24fb0d6963f7d28e17f72  a\\nb\\\\c\n", o.written());
    try tmp.dir.writeFile(testing.io, .{ .sub_path = "list", .data = o.written() });
    o.clearRetainingCapacity();
    try testing.expectEqual(@as(u8, 0), try runAlgo(&ctx, &.{ "-c", "list" }, .md5));
    try testing.expectEqualStrings("a\nb\\c: OK\n", o.written());
    // -z: not escaped, ends in NUL
    o.clearRetainingCapacity();
    try testing.expectEqual(@as(u8, 0), try runAlgo(&ctx, &.{ "-z", "a\nb\\c" }, .md5));
    try testing.expectEqualStrings("900150983cd24fb0d6963f7d28e17f72  a\nb\\c\x00", o.written());
}

test "md5sum's cases" {
    try @import("casetest.zig").run(@embedFile("testdata/md5sum.cases"), &md5sum);
}
test "sha1sum's cases" {
    try @import("casetest.zig").run(@embedFile("testdata/sha1sum.cases"), &sha1sum);
}
test "sha256sum's cases" {
    try @import("casetest.zig").run(@embedFile("testdata/sha256sum.cases"), &sha256sum);
}
test "sha384sum's cases" {
    try @import("casetest.zig").run(@embedFile("testdata/sha384sum.cases"), &sha384sum);
}
test "sha512sum's cases" {
    try @import("casetest.zig").run(@embedFile("testdata/sha512sum.cases"), &sha512sum);
}
