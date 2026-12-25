//! split: split a file into pieces (POSIX.1-2024 split, with GNU's options).
//!
//! `split [OPTION]... [INPUT [PREFIX]]`: INPUT (`-` or none: stdin) is cut
//! into files PREFIXaa, PREFIXab, ... (PREFIX is `x` by default).
//!
//! Size of a piece, one of: -l N / --lines=N (N lines; the default, 1000),
//! -b SIZE / --bytes=SIZE (SIZE bytes), -C SIZE / --line-bytes=SIZE (as many
//! whole lines as fit in SIZE bytes; a longer line is cut every SIZE bytes),
//! -n N / --number=N (N pieces of nearly equal size, the first ones longer
//! by a byte; `l/N`: the same cut, but a line goes whole to the piece that
//! holds its first byte; `r/N`: the lines dealt out in turn; `K/N`, `l/K/N`,
//! `r/K/N`: only piece K, on stdout, no files), and the obsolete -NUM for -l NUM. SIZE is digits and an
//! optional unit: b (512), K M G T P E Z Y R Q (powers of 1024; a lower
//! case letter is the same), each also with B (powers of 1000) or iB.
//! Giving two ways is exit status 1.
//!
//! Names: -a N / --suffix-length=N (letters, default 2), -d (digits),
//! -x (hex digits), --numeric-suffixes[=FROM], --hex-suffixes[=FROM] (start
//! at FROM), --additional-suffix=S (after the letters). Without -a (or with
//! `-a 0`) and without FROM, the suffix grows when the names run out, as
//! the reference: after `yz` come `zaaa` ... `zyzz`, then `zzaaaa`, and so
//! on (digits: `89`, then `9000`). Otherwise running out is an error
//! (status 1, the files made stay). With -n the suffix is as long as the
//! number of pieces needs, and -a below that is an error.
//!
//! Others: -e / --elide-empty-files (with -n, no empty pieces), --verbose
//! (`creating file 'NAME'` on stdout), -u / --unbuffered (accepted, nothing
//! is buffered across pieces anyway). An empty input makes no file (except
//! with -n, which makes N empty ones). A piece that would overwrite the
//! input file is an error (status 1). Not implemented, exit status 2:
//! --filter, -t / --separator.
const std = @import("std");
const Io = std.Io;
const mem = std.mem;
const applet = @import("applet.zig");
const opts = @import("opts.zig");

const Way = enum { none, lines, bytes, line_bytes, chunks };
const Kind = enum { alpha, numeric, hex };

fn radixOf(k: Kind) u64 {
    return switch (k) {
        .alpha => 26,
        .numeric => 10,
        .hex => 16,
    };
}

fn digitChar(k: Kind, v: u64) u8 {
    return switch (k) {
        .alpha => 'a' + @as(u8, @intCast(v)),
        .numeric => '0' + @as(u8, @intCast(v)),
        .hex => "0123456789abcdef"[@intCast(v)],
    };
}

/// The suffix of file number `i`, or null when the names have run out.
/// `width` 0 is the growing form.
fn suffixOf(arena: mem.Allocator, kind: Kind, width: usize, start: u64, i: u64) !?[]const u8 {
    const r = radixOf(kind);
    var out: std.ArrayList(u8) = .empty;
    if (width != 0) {
        var limit: u64 = 1;
        for (0..width) |_| limit = std.math.mul(u64, limit, r) catch break;
        const v = std.math.add(u64, start, i) catch return null;
        if (v >= limit) return null;
        try out.appendNTimes(arena, digitChar(kind, 0), width);
        var x = v;
        var k = width;
        while (k > 0) : (k -= 1) {
            out.items[k - 1] = digitChar(kind, x % r);
            x /= r;
        }
        return out.items;
    }
    var j = i;
    var k: usize = 1;
    while (true) : (k += 1) {
        var pw: u64 = 1;
        for (0..k) |_| pw = std.math.mul(u64, pw, r) catch return null;
        const blk = std.math.mul(u64, r - 1, pw) catch return null;
        if (j < blk) {
            try out.appendNTimes(arena, digitChar(kind, r - 1), k - 1);
            try out.append(arena, digitChar(kind, j / pw));
            var rest = j % pw;
            const at = out.items.len;
            try out.appendNTimes(arena, digitChar(kind, 0), k);
            var m = k;
            while (m > 0) : (m -= 1) {
                out.items[at + m - 1] = digitChar(kind, rest % r);
                rest /= r;
            }
            return out.items;
        }
        j -= blk;
    }
}

/// Digits only, saturating; null for anything else.
fn count(text: []const u8) ?u64 {
    if (text.len == 0) return null;
    var v: u64 = 0;
    for (text) |c| {
        if (c < '0' or c > '9') return null;
        v = std.math.mul(u64, v, 10) catch return std.math.maxInt(u64);
        v = std.math.add(u64, v, c - '0') catch return std.math.maxInt(u64);
    }
    return v;
}

/// A size: digits and an optional unit; saturates at the largest u64.
fn size(text: []const u8) ?u64 {
    var d: usize = 0;
    while (d < text.len and text[d] >= '0' and text[d] <= '9') d += 1;
    const n: u64 = if (d == 0) 1 else count(text[0..d]).?;
    if (d == 0 and text.len == 0) return null;
    const unit = text[d..];
    var mult: u128 = 1;
    if (unit.len == 0) {
        mult = 1;
    } else if (mem.eql(u8, unit, "b")) {
        mult = 512;
    } else {
        const idx = mem.indexOfScalar(u8, "kmgtpezyrq", std.ascii.toLower(unit[0])) orelse return null;
        const rest = unit[1..];
        var base: u128 = 1024;
        if (rest.len == 0 or mem.eql(u8, rest, "iB")) {
            base = 1024;
        } else if (mem.eql(u8, rest, "B")) {
            base = 1000;
        } else return null;
        mult = 1;
        for (0..idx + 1) |_| mult *= base;
    }
    const total = @as(u128, n) * mult;
    return if (total > std.math.maxInt(u64)) std.math.maxInt(u64) else @intCast(total);
}

const Range = struct { start: usize, end: usize };

/// What -n N cuts by: bytes, whole lines by where they start (`l/N`), or
/// lines dealt out in turn (`r/N`).
const ChunkMode = enum { bytes, lines, round_robin };

fn nameMatches(name: []const u8, full: []const u8, min: usize) bool {
    return name.len >= min and mem.startsWith(u8, full, name);
}

pub fn run(ctx: *applet.Ctx, args: []const []const u8) anyerror!u8 {
    // The option parser has no optional arguments, and -NUM is not an
    // option of its own: rewrite both before it sees the arguments.
    var rewritten: std.ArrayList([]const u8) = .empty;
    var num_from: ?[]const u8 = null;
    var hex_from: ?[]const u8 = null;
    var ai: usize = 0;
    while (ai < args.len) : (ai += 1) {
        const a = args[ai];
        if (mem.eql(u8, a, "--")) {
            try rewritten.appendSlice(ctx.arena, args[ai..]);
            break;
        }
        if (a.len > 1 and a[0] == '-' and a[1] != '-' and count(a[1..]) != null) {
            try rewritten.append(ctx.arena, "-l");
            try rewritten.append(ctx.arena, a[1..]);
            continue;
        }
        if (mem.startsWith(u8, a, "--")) {
            const eq = mem.indexOfScalar(u8, a, '=');
            const name = a[2 .. eq orelse a.len];
            if (nameMatches(name, "numeric-suffixes", 5)) {
                if (eq) |e| num_from = a[e + 1 ..];
                try rewritten.append(ctx.arena, "--numeric-suffixes");
                continue;
            }
            if (nameMatches(name, "hex-suffixes", 1)) {
                if (eq) |e| hex_from = a[e + 1 ..];
                try rewritten.append(ctx.arena, "--hex-suffixes");
                continue;
            }
        }
        try rewritten.append(ctx.arena, a);
    }

    var way: Way = .none;
    var amount: u64 = 1000;
    var suffix_len: usize = 0;
    var kind: Kind = .alpha;
    var additional: []const u8 = "";
    var elide = false;
    var verbose = false;
    var chunk_mode: ChunkMode = .bytes;
    // -n K/N: the K-th piece (1-based) goes to stdout; 0: files are made.
    var chunk_k: u64 = 0;
    const longs = [_]opts.Long{
        .{ .name = "lines", .arg = true, .short = 'l' },
        .{ .name = "bytes", .arg = true, .short = 'b' },
        .{ .name = "line-bytes", .arg = true, .short = 'C' },
        .{ .name = "number", .arg = true, .short = 'n' },
        .{ .name = "suffix-length", .arg = true, .short = 'a' },
        .{ .name = "numeric-suffixes", .short = 'd' },
        .{ .name = "hex-suffixes", .short = 'x' },
        .{ .name = "additional-suffix", .arg = true, .short = 'A' },
        .{ .name = "elide-empty-files", .short = 'e' },
        .{ .name = "unbuffered", .short = 'u' },
        .{ .name = "verbose", .short = 'V' },
    };
    var p: opts.Parser = .{ .args = rewritten.items, .shorts = "l:b:C:n:a:dxeu", .longs = &longs, .permute = true };
    while (p.next(ctx.arena) catch |e| return p.report(ctx, e)) |o| switch (o.short) {
        'l', 'b', 'C', 'n' => {
            const w: Way = switch (o.short) {
                'l' => .lines,
                'b' => .bytes,
                'C' => .line_bytes,
                else => .chunks,
            };
            if (way != .none) return ctx.fail("cannot split in more than one way", .{});
            way = w;
            const arg = o.arg.?;
            switch (w) {
                .lines => amount = count(arg) orelse return ctx.fail("invalid number of lines: '{s}'", .{arg}),
                .chunks => {
                    var spec = arg;
                    if (mem.startsWith(u8, spec, "l/")) {
                        chunk_mode = .lines;
                        spec = spec[2..];
                    } else if (mem.startsWith(u8, spec, "r/")) {
                        chunk_mode = .round_robin;
                        spec = spec[2..];
                    }
                    if (mem.indexOfScalar(u8, spec, '/')) |sl| {
                        chunk_k = count(spec[0..sl]) orelse return ctx.fail("invalid chunk number: '{s}'", .{spec[0..sl]});
                        if (chunk_k == 0) return ctx.fail("invalid chunk number: '{s}'", .{spec[0..sl]});
                        spec = spec[sl + 1 ..];
                    }
                    amount = count(spec) orelse return ctx.fail("invalid number of chunks: '{s}'", .{spec});
                    if (chunk_k > amount) return ctx.fail("invalid chunk number: '{d}'", .{chunk_k});
                },
                else => amount = size(arg) orelse return ctx.fail("invalid number of bytes: '{s}'", .{arg}),
            }
            if (amount == 0) return ctx.fail("invalid number of {s}: '{s}'", .{ if (w == .lines) "lines" else if (w == .chunks) "chunks" else "bytes", arg });
        },
        'a' => {
            const v = count(o.arg.?) orelse return ctx.fail("invalid suffix length: '{s}'", .{o.arg.?});
            if (v > 4096) return ctx.fail("invalid suffix length: '{s}'", .{o.arg.?});
            suffix_len = @intCast(v);
        },
        'd' => kind = .numeric,
        'x' => kind = .hex,
        'A' => {
            additional = o.arg.?;
            if (mem.indexOfAny(u8, additional, "/\\") != null) return ctx.fail("invalid suffix '{s}', contains directory separator", .{additional});
        },
        'e' => elide = true,
        'u' => {},
        'V' => verbose = true,
        else => unreachable,
    };
    const operands = p.rest();
    if (operands.len > 2) return ctx.usage("extra operand '{s}'", .{operands[2]});
    const input: []const u8 = if (operands.len > 0) operands[0] else "-";
    const prefix: []const u8 = if (operands.len > 1) operands[1] else "x";

    var start: u64 = 0;
    var have_from = false;
    if (kind != .alpha) {
        const from = if (kind == .hex) hex_from else num_from;
        if (from) |f| {
            have_from = true;
            start = std.fmt.parseInt(u64, f, if (kind == .hex) 16 else 10) catch return ctx.fail("invalid suffix start: '{s}'", .{f});
        }
    }
    if (way == .none) way = .lines;

    const data = ctx.readAll(input) catch |err| return ctx.fail("{s}: {s}", .{ input, applet.errText(err) });

    // Where each piece starts and ends.
    var ranges: std.ArrayList(Range) = .empty;
    // the pieces as bytes, for those that are not one stretch of the input
    var pieces: std.ArrayList([]const u8) = .empty;
    const total = data.len;
    switch (way) {
        .none => unreachable,
        .lines => {
            var from: usize = 0;
            var seen: u64 = 0;
            for (data, 0..) |c, i| if (c == '\n') {
                seen += 1;
                if (seen == amount) {
                    try ranges.append(ctx.arena, .{ .start = from, .end = i + 1 });
                    from = i + 1;
                    seen = 0;
                }
            };
            if (from < total) try ranges.append(ctx.arena, .{ .start = from, .end = total });
        },
        .bytes => {
            var from: usize = 0;
            while (from < total) {
                const len: usize = @intCast(@min(amount, total - from));
                try ranges.append(ctx.arena, .{ .start = from, .end = from + len });
                from += len;
            }
        },
        .line_bytes => {
            const sz: usize = @intCast(@min(amount, std.math.maxInt(usize) / 2));
            var cur_start: usize = 0;
            var cur_len: usize = 0;
            var pos: usize = 0;
            while (pos < total) {
                const nl = mem.indexOfScalarPos(u8, data, pos, '\n');
                const le = if (nl) |n| n + 1 else total;
                const len = le - pos;
                // A last line without its newline counts one more, as the reference.
                const eff = if (nl == null) len + 1 else len;
                if (cur_len + eff <= sz) {
                    if (cur_len == 0) cur_start = pos;
                    cur_len += len;
                } else {
                    if (cur_len > 0) try ranges.append(ctx.arena, .{ .start = cur_start, .end = cur_start + cur_len });
                    var at = pos;
                    if (eff > sz) {
                        while (le - at > sz) {
                            try ranges.append(ctx.arena, .{ .start = at, .end = at + sz });
                            at += sz;
                        }
                    }
                    cur_start = at;
                    cur_len = le - at;
                }
                pos = le;
            }
            if (cur_len > 0) try ranges.append(ctx.arena, .{ .start = cur_start, .end = cur_start + cur_len });
        },
        .chunks => {
            const n = amount;
            const each = total / n;
            const extra = total % n;
            switch (chunk_mode) {
                .bytes => {
                    var at: usize = 0;
                    var k: u64 = 0;
                    while (k < n) : (k += 1) {
                        const len: usize = @intCast(each + @as(u64, if (k < extra) 1 else 0));
                        // -n K/N makes no files, so no piece is left out for -e
                        if (chunk_k != 0 or !(elide and len == 0)) try ranges.append(ctx.arena, .{ .start = at, .end = at + len });
                        at += len;
                    }
                },
                .lines => {
                    // A line belongs to the piece that holds the byte it starts at;
                    // the pieces are as many bytes as -n N would cut.
                    const spans = try ctx.arena.alloc(Range, @intCast(n));
                    @memset(spans, .{ .start = 0, .end = 0 });
                    var c: u64 = 0;
                    var chunk_next: u64 = each + @as(u64, if (extra > 0) 1 else 0);
                    var seen = false;
                    var pos: usize = 0;
                    while (pos < total) {
                        while (c + 1 < n and pos >= chunk_next) {
                            c += 1;
                            chunk_next += each + @as(u64, if (c < extra) 1 else 0);
                            seen = false;
                        }
                        const le = if (mem.indexOfScalarPos(u8, data, pos, '\n')) |nl| nl + 1 else total;
                        const sp = &spans[@intCast(c)];
                        if (!seen) {
                            sp.start = pos;
                            seen = true;
                        }
                        sp.end = le;
                        pos = le;
                    }
                    // an empty piece sits where the previous one ended
                    var prev_end: usize = 0;
                    for (spans) |*sp| {
                        if (sp.end == 0 and sp.start == 0) {
                            sp.start = prev_end;
                            sp.end = prev_end;
                        }
                        prev_end = sp.end;
                    }
                    for (spans) |sp| {
                        if (chunk_k != 0 or !(elide and sp.start == sp.end)) try ranges.append(ctx.arena, sp);
                    }
                },
                .round_robin => {
                    const bufs = try ctx.arena.alloc(std.ArrayList(u8), @intCast(n));
                    for (bufs) |*b| b.* = .empty;
                    var pos: usize = 0;
                    var li: u64 = 0;
                    while (pos < total) : (li += 1) {
                        const le = if (mem.indexOfScalarPos(u8, data, pos, '\n')) |nl| nl + 1 else total;
                        try bufs[@intCast(li % n)].appendSlice(ctx.arena, data[pos..le]);
                        pos = le;
                    }
                    for (bufs) |b| {
                        if (chunk_k != 0 or !(elide and b.items.len == 0)) try pieces.append(ctx.arena, b.items);
                    }
                },
            }
        },
    }

    if (chunk_k != 0) {
        const k: usize = @intCast(chunk_k - 1);
        if (chunk_mode == .round_robin) {
            try ctx.out.writeAll(pieces.items[k]);
        } else {
            try ctx.out.writeAll(data[ranges.items[k].start..ranges.items[k].end]);
        }
        return 0;
    }
    for (ranges.items) |rg| try pieces.append(ctx.arena, data[rg.start..rg.end]);

    // The suffix: a fixed width, or the growing form.
    var width: usize = suffix_len;
    if (way == .chunks) {
        const r = radixOf(kind);
        var need: usize = 1;
        var cap: u64 = r;
        while (cap < amount) {
            cap = std.math.mul(u64, cap, r) catch break;
            need += 1;
        }
        if (width != 0 and width < need) return ctx.fail("the suffix length needs to be at least {d}", .{need});
        if (width == 0) width = @max(2, need);
    } else if (width == 0 and have_from) width = 2;

    // The input's identity, so that no piece overwrites it.
    const input_stat: ?Io.File.Stat = if (mem.eql(u8, input, "-")) null else ctx.cwd.statFile(ctx.io, input, .{}) catch null;
    var status: u8 = 0;
    for (pieces.items, 0..) |piece, i| {
        const suf = (try suffixOf(ctx.arena, kind, width, start, i)) orelse {
            status = ctx.fail("output file suffixes exhausted", .{});
            break;
        };
        const name = try std.mem.concat(ctx.arena, u8, &.{ prefix, suf, additional });
        if (input_stat) |ist| {
            if (ctx.cwd.statFile(ctx.io, name, .{})) |ost| {
                if (ist.inode != 0 and ost.inode == ist.inode and ost.kind == ist.kind) {
                    status = ctx.fail("'{s}' would overwrite input; aborting", .{name});
                    break;
                }
            } else |_| {}
        }
        if (verbose) try ctx.out.print("creating file '{s}'\n", .{name});
        ctx.cwd.writeFile(ctx.io, .{ .sub_path = name, .data = piece }) catch |err| {
            status = ctx.fail("{s}: {s}", .{ name, applet.errText(err) });
            break;
        };
    }
    return status;
}

test "suffixes grow as the reference's" {
    var arena_state: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena_state.deinit();
    const a = arena_state.allocator();
    const t = std.testing;
    try t.expectEqualStrings("aa", (try suffixOf(a, .alpha, 0, 0, 0)).?);
    try t.expectEqualStrings("yz", (try suffixOf(a, .alpha, 0, 0, 649)).?);
    try t.expectEqualStrings("zaaa", (try suffixOf(a, .alpha, 0, 0, 650)).?);
    try t.expectEqualStrings("zyzz", (try suffixOf(a, .alpha, 0, 0, 650 + 25 * 676 - 1)).?);
    try t.expectEqualStrings("zzaaaa", (try suffixOf(a, .alpha, 0, 0, 650 + 25 * 676)).?);
    try t.expectEqualStrings("89", (try suffixOf(a, .numeric, 0, 0, 89)).?);
    try t.expectEqualStrings("9000", (try suffixOf(a, .numeric, 0, 0, 90)).?);
    try t.expectEqualStrings("05", (try suffixOf(a, .numeric, 2, 5, 0)).?);
    try t.expect((try suffixOf(a, .numeric, 2, 95, 5)) == null);
    try t.expectEqualStrings("0f", (try suffixOf(a, .hex, 2, 0, 15)).?);
}

test "sizes" {
    const t = std.testing;
    try t.expectEqual(@as(?u64, 5), size("5"));
    try t.expectEqual(@as(?u64, 1024), size("1K"));
    try t.expectEqual(@as(?u64, 1024), size("1k"));
    try t.expectEqual(@as(?u64, 1000), size("1kB"));
    try t.expectEqual(@as(?u64, 1024), size("1KiB"));
    try t.expectEqual(@as(?u64, 512), size("1b"));
    try t.expectEqual(@as(?u64, 1 << 20), size("1M"));
    try t.expectEqual(@as(?u64, std.math.maxInt(u64)), size("1Y"));
    try t.expectEqual(@as(?u64, 1024), size("K"));
    try t.expectEqual(@as(?u64, null), size("x"));
    try t.expectEqual(@as(?u64, null), size("5kx"));
    try t.expectEqual(@as(?u64, null), size(""));
}

test "split's cases" {
    try @import("casetest.zig").run(@embedFile("testdata/split.cases"), &run);
}
