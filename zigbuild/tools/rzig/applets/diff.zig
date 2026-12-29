//! diff: compare files line by line (POSIX.1-2024 diff, GNU diff's output).
//! `diff [options] FILE1 FILE2`: two files, a file and `-` (stdin), or two
//! directories. Exit status 0: no differences, 1: differences, 2: trouble.
//!
//! Output formats: the normal format (the default), -u / -U N / --unified[=N]
//! (unified), -c / -C N / --context[=N] (context); -q / --brief (one line
//! `Files A and B differ`), -s / --report-identical-files (`Files A and B are
//! identical`). Comparison: -i (--ignore-case), -b (--ignore-space-change),
//! -w (--ignore-all-space), -Z (--ignore-trailing-space), -E
//! (--ignore-tab-expansion), -B (--ignore-blank-lines), --strip-trailing-cr
//! (the carriage return before each newline is dropped, and is not shown),
//! -a (--text: treat a file with NUL bytes as text). Output details: -t
//! (--expand-tabs), -T (--initial-tab), -L / --label (twice, as the names in
//! the headers). Directories: -r (--recursive), -N (--new-file: a missing
//! file is empty), -x PAT / --exclude=PAT and -X FILE (names matching a glob
//! are skipped), with `Only in D: NAME` and `Common subdirectories: A and B`
//! lines, and the `diff -r A/f B/f` line GNU prints before each file's
//! output inside a directory. Accepted and ignored because the result does
//! not change: -H (--speed-large-files), --horizon-lines=N; -d makes the
//! search for the script minimal throughout.
//! --help, -v / --version print a line or two. Any other option of GNU
//! diff (-e, -f, -n, -y, -D, -I, -F, -p, -l, -S, -W, --from-file, --to-file,
//! --color, --line-format, ...) is exit status 2 with a message.
//!
//! The edit script is GNU's, not only a minimal one: the same prefix and
//! suffix stripping, the same dropping of lines that occur in only one of
//! the files, Myers' divide and conquer with GNU's choices where several
//! scripts are equally short, and GNU's sliding of a group of changed
//! lines to where it lines up with a change in the other file (or to the
//! end of its run of equal lines): the hunks are the ones GNU gives, as
//! `diff -u` is fed to patch. As GNU's, the first search for a middle
//! snake is cut short after 4096 steps (the furthest point reached is
//! taken), later ones are not; -d (--minimal) cuts none short.
//!
//! Names in the lines about files are quoted as GNU does (`Files 'a b' and
//! c differ`, `"a b"` in the `diff -r` line and the headers).
//!
//! A file is binary (`Binary files A and B differ`) when one of the first
//! 4096 bytes is NUL, unless -a. Timestamps in the -u header are the file's
//! modification time (`2024-05-06 07:08:09.123456789 +0000`), in the -c
//! header `Mon May  6 07:08:09 2024`; the zone is UTC, or the one a TZ of
//! the plain form `EST5` or `<+0530>-5:30` names (no daylight saving rules,
//! no zone files); a file given as `-` has the
//! current time and a file missing under -N the epoch. With --label the
//! header has the label alone. Files are read whole into memory.
const std = @import("std");
const builtin = @import("builtin");
const mem = std.mem;
const Io = std.Io;
const Allocator = mem.Allocator;
const applet = @import("applet.zig");
const opts = @import("opts.zig");

/// The largest context length: GNU takes any size, the arithmetic here
/// must not overflow.
const max_context: usize = std.math.maxInt(u31);

/// A context length as GNU reads it: optional white space and sign, then
/// decimal digits; nothing at all is 0; `-0` is 0 and other negatives are
/// not lengths. Clamped to `max_context`.
fn parseContext(text: []const u8) ?usize {
    if (text.len == 0) return 0;
    var t = mem.trimStart(u8, text, " \t\n\x0b\x0c\r");
    var neg = false;
    if (t.len > 0 and (t[0] == '+' or t[0] == '-')) {
        neg = t[0] == '-';
        t = t[1..];
    }
    if (t.len == 0) return null;
    var v: usize = 0;
    for (t) |c| {
        if (c < '0' or c > '9') return null;
        v = @min(max_context, v *| 10 +| (c - '0'));
    }
    if (neg and v != 0) return null;
    return v;
}

const Style = enum { normal, unified, context };

const Config = struct {
    style: Style = .normal,
    context: usize = 3,
    text: bool = false,
    ignore_case: bool = false,
    ignore_all_space: bool = false,
    ignore_space_change: bool = false,
    ignore_trailing_space: bool = false,
    ignore_blank_lines: bool = false,
    /// -d: search every part of the script to the end
    minimal: bool = false,
    ignore_tab_expansion: bool = false,
    strip_cr: bool = false,
    brief: bool = false,
    report_identical: bool = false,
    recursive: bool = false,
    new_file: bool = false,
    expand_tabs: bool = false,
    initial_tab: bool = false,
    labels: [2]?[]const u8 = .{ null, null },
    /// The time zone of the headers, seconds east of UTC (see `tzOffset`).
    tz: i32 = 0,
    excludes: std.ArrayList([]const u8) = .empty,
    /// The options as typed, each preceded by a space, for the `diff -r A B` line.
    echo: []const u8 = "",
    /// -B's blank line: an empty one, and with -b, -w or -Z (found by
    /// experiment) one of white space only, a carriage return included.
    fn blank(c: *const Config, text: []const u8) bool {
        if (!c.ignoresEnd()) return text.len == 0;
        for (text) |ch| if (!std.ascii.isWhitespace(ch)) return false;
        return true;
    }
    /// Any change of the text of a line is ignored at its end (and so is
    /// the missing newline of a last line).
    fn ignoresEnd(c: *const Config) bool {
        return c.ignore_all_space or c.ignore_space_change or c.ignore_trailing_space;
    }
};

const long_opts = [_]opts.Long{
    .{ .name = "text", .short = 'a' },
    .{ .name = "ignore-space-change", .short = 'b' },
    .{ .name = "ignore-blank-lines", .short = 'B' },
    .{ .name = "context", .short = 'c' },
    .{ .name = "unified", .short = 'u' },
    .{ .name = "minimal", .short = 'd' },
    .{ .name = "ignore-tab-expansion", .short = 'E' },
    .{ .name = "ignore-case", .short = 'i' },
    .{ .name = "label", .arg = true, .short = 'L' },
    .{ .name = "new-file", .short = 'N' },
    .{ .name = "brief", .short = 'q' },
    .{ .name = "recursive", .short = 'r' },
    .{ .name = "report-identical-files", .short = 's' },
    .{ .name = "expand-tabs", .short = 't' },
    .{ .name = "initial-tab", .short = 'T' },
    .{ .name = "ignore-all-space", .short = 'w' },
    .{ .name = "exclude", .arg = true, .short = 'x' },
    .{ .name = "exclude-from", .arg = true, .short = 'X' },
    .{ .name = "ignore-trailing-space", .short = 'Z' },
    .{ .name = "speed-large-files", .short = 'H' },
    .{ .name = "version", .short = 'v' },
    .{ .name = "strip-trailing-cr" },
    .{ .name = "normal" },
    .{ .name = "help" },
    .{ .name = "horizon-lines", .arg = true },
    // GNU's, not here: each is exit status 2 with a message
    .{ .name = "ed", .short = 'e' },
    .{ .name = "rcs", .short = 'n' },
    .{ .name = "side-by-side", .short = 'y' },
    .{ .name = "ifdef", .arg = true, .short = 'D' },
    .{ .name = "ignore-matching-lines", .arg = true, .short = 'I' },
    .{ .name = "show-function-line", .arg = true, .short = 'F' },
    .{ .name = "show-c-function", .short = 'p' },
    .{ .name = "paginate", .short = 'l' },
    .{ .name = "starting-file", .arg = true, .short = 'S' },
    .{ .name = "width", .arg = true, .short = 'W' },
    .{ .name = "from-file", .arg = true },
    .{ .name = "to-file", .arg = true },
    .{ .name = "left-column" },
    .{ .name = "suppress-common-lines" },
    .{ .name = "tabsize", .arg = true },
    .{ .name = "palette", .arg = true },
    .{ .name = "color" },
    .{ .name = "line-format", .arg = true },
    .{ .name = "old-line-format", .arg = true },
    .{ .name = "new-line-format", .arg = true },
    .{ .name = "unchanged-line-format", .arg = true },
    .{ .name = "old-group-format", .arg = true },
    .{ .name = "new-group-format", .arg = true },
    .{ .name = "changed-group-format", .arg = true },
    .{ .name = "unchanged-group-format", .arg = true },
    .{ .name = "ignore-file-name-case" },
    .{ .name = "no-ignore-file-name-case" },
    .{ .name = "no-dereference" },
    .{ .name = "unidirectional-new-file" },
    .{ .name = "binary" },
};

// ---------------------------------------------------------------- lines

const Line = struct {
    /// Without the newline (and without a CR before it under --strip-trailing-cr).
    text: []const u8,
    /// Whether a newline ended it (only the last line of a file can lack it).
    nl: bool,
};

fn splitLines(arena: Allocator, data: []const u8, strip_cr: bool) ![]Line {
    var out: std.ArrayList(Line) = .empty;
    var i: usize = 0;
    while (i < data.len) {
        if (mem.indexOfScalarPos(u8, data, i, '\n')) |e| {
            var text = data[i..e];
            if (strip_cr and text.len > 0 and text[text.len - 1] == '\r') text = text[0 .. text.len - 1];
            try out.append(arena, .{ .text = text, .nl = true });
            i = e + 1;
        } else {
            try out.append(arena, .{ .text = data[i..], .nl = false });
            break;
        }
    }
    return out.items;
}

fn isSpace(c: u8) bool {
    return c == ' ' or (c >= '\t' and c <= '\r');
}

/// What two lines are compared by: the text with the ignored differences
/// removed. The text itself when nothing is ignored.
fn keyOf(arena: Allocator, cfg: *const Config, text: []const u8) ![]const u8 {
    const need = cfg.ignore_case or cfg.ignore_all_space or cfg.ignore_space_change or
        cfg.ignore_trailing_space or cfg.ignore_tab_expansion;
    if (!need) return text;
    var out: std.ArrayList(u8) = .empty;
    var col: usize = 0;
    // tabs are expanded first, then the rest sees spaces
    var expanded: []const u8 = text;
    if (cfg.ignore_tab_expansion and mem.indexOfScalar(u8, text, '\t') != null) {
        var ex: std.ArrayList(u8) = .empty;
        for (text) |c| {
            if (c == '\t') {
                const n = 8 - col % 8;
                try ex.appendNTimes(arena, ' ', n);
                col += n;
            } else {
                try ex.append(arena, c);
                col += 1;
            }
        }
        expanded = ex.items;
    }
    var i: usize = 0;
    while (i < expanded.len) {
        var c = expanded[i];
        if (cfg.ignore_all_space and isSpace(c)) {
            i += 1;
            continue;
        }
        if (cfg.ignore_space_change and isSpace(c)) {
            var j = i;
            while (j < expanded.len and isSpace(expanded[j])) j += 1;
            if (j < expanded.len) try out.append(arena, ' ');
            i = j;
            continue;
        }
        if (cfg.ignore_case and c >= 'A' and c <= 'Z') c += 'a' - 'A';
        try out.append(arena, c);
        i += 1;
    }
    if (cfg.ignore_trailing_space) {
        while (out.items.len > 0 and isSpace(out.items[out.items.len - 1])) out.items.len -= 1;
    }
    return out.items;
}

/// Gives every line an id: equal ids, equal under the ignore options.
fn classify(arena: Allocator, cfg: *const Config, files: [2][]const Line, ids: [2][]u32) !u32 {
    // a line without a newline is not the same as one with it, unless the
    // end of a line is ignored
    var maps: [2]std.StringHashMapUnmanaged(u32) = .{ .empty, .empty };
    var next: u32 = 0;
    for (files, 0..) |lines, f| {
        for (lines, 0..) |ln, i| {
            const key = try keyOf(arena, cfg, ln.text);
            const which: usize = if (cfg.ignoresEnd() or ln.nl) 0 else 1;
            const gop = try maps[which].getOrPut(arena, key);
            if (!gop.found_existing) {
                gop.value_ptr.* = next;
                next += 1;
            }
            ids[f][i] = gop.value_ptr.*;
        }
    }
    return next;
}

// ----------------------------------------------------------- the script

const unset = std.math.minInt(isize);
/// Steps of the search for a middle snake after which the search is cut
/// short: the point furthest along the diagonals reached is taken instead
/// (GNU's bound, which only grows beyond 16 million lines). A search that
/// has found a middle snake splits the problem in two parts that are then
/// searched to the end ("minimal"); only the first search, and the part a
/// cut-short search left unsure, can be cut short again. -d searches to the
/// end throughout.
const cost_limit = 4096;

const Mid = struct { x: usize, y: usize, lo_minimal: bool, hi_minimal: bool };

const Myers = struct {
    a: []const u32,
    b: []const u32,
    del: []bool,
    ins: []bool,
    fd: []isize,
    bd: []isize,
    limit: isize = cost_limit,
    /// -d: no search is cut short.
    minimal: bool = false,

    /// Marks the lines of a[alo..ahi] and b[blo..bhi] that are not in a
    /// shortest common subsequence (GNU's choice among the shortest).
    fn rec(s: *Myers, alo_: usize, ahi_: usize, blo_: usize, bhi_: usize, minimal: bool) void {
        var alo = alo_;
        var ahi = ahi_;
        var blo = blo_;
        var bhi = bhi_;
        while (alo < ahi and blo < bhi and s.a[alo] == s.b[blo]) {
            alo += 1;
            blo += 1;
        }
        while (alo < ahi and blo < bhi and s.a[ahi - 1] == s.b[bhi - 1]) {
            ahi -= 1;
            bhi -= 1;
        }
        if (alo == ahi) {
            @memset(s.ins[blo..bhi], true);
            return;
        }
        if (blo == bhi) {
            @memset(s.del[alo..ahi], true);
            return;
        }
        const mid = s.middle(alo, ahi, blo, bhi, minimal or s.minimal);
        const x = mid.x;
        const y = mid.y;
        if ((x == 0 and y == 0) or (x == ahi - alo and y == bhi - blo)) {
            // no progress: cannot happen; a correct (not shortest) script
            @memset(s.del[alo..ahi], true);
            @memset(s.ins[blo..bhi], true);
            return;
        }
        s.rec(alo, alo + x, blo, blo + y, mid.lo_minimal);
        s.rec(alo + x, ahi, blo + y, bhi, mid.hi_minimal);
    }

    /// A point (x, y), relative to the start, on a shortest path through
    /// a[alo..ahi] x b[blo..bhi]: the forward and the backward search from
    /// the two corners meet. The diagonals are searched from the highest
    /// down; a tie between the two ways to reach a diagonal is the one from
    /// the lower diagonal going forward and the upper going backward.
    fn middle(s: *Myers, alo: usize, ahi: usize, blo: usize, bhi: usize, minimal: bool) Mid {
        const n: isize = @intCast(ahi - alo);
        const m: isize = @intCast(bhi - blo);
        const delta = n - m;
        const odd = (delta & 1) != 0;
        const size: usize = @intCast(n + m + 3);
        const fd = s.fd[0..size];
        const bd = s.bd[0..size];
        @memset(fd, unset);
        @memset(bd, unset);
        const off = m + 1;
        // forward and backward value of diagonal k
        const A = s.a[alo..ahi];
        const B = s.b[blo..bhi];
        {
            var x: isize = 0;
            while (x < n and x < m and A[@intCast(x)] == B[@intCast(x)]) x += 1;
            fd[@intCast(off)] = x;
            x = n;
            while (x > 0 and x - delta > 0 and A[@intCast(x - 1)] == B[@intCast(x - delta - 1)]) x -= 1;
            bd[@intCast(delta + off)] = x;
        }
        var fl: isize = 0; // the diagonals the forward step reached last
        var fh: isize = 0;
        var bl: isize = 0;
        var bh: isize = 0;
        var d: isize = 0;
        while (true) {
            d += 1;
            // forward
            {
                var lo = @max(-d, -m);
                var hi = @min(d, n);
                if (@mod(lo - d, 2) != 0) lo += 1;
                if (@mod(hi - d, 2) != 0) hi -= 1;
                fl = lo;
                fh = hi;
                var k = hi;
                while (k >= lo) : (k -= 2) {
                    const lo_c = fd[@intCast(k - 1 + off)];
                    const hi_c = fd[@intCast(k + 1 + off)];
                    const xr: isize = if (lo_c != unset and lo_c + 1 <= n) lo_c + 1 else unset;
                    const xd: isize = if (hi_c != unset and hi_c - k <= m) hi_c else unset;
                    var x: isize = undefined;
                    if (xr == unset and xd == unset) continue;
                    if (xr == unset) {
                        x = xd;
                    } else if (xd == unset) {
                        x = xr;
                    } else x = if (lo_c < hi_c) xd else xr;
                    var y = x - k;
                    while (x < n and y < m and A[@intCast(x)] == B[@intCast(y)]) {
                        x += 1;
                        y += 1;
                    }
                    fd[@intCast(k + off)] = x;
                    if (odd) {
                        const dk = k - delta;
                        const bk = bd[@intCast(k + off)];
                        if (dk <= d - 1 and -dk <= d - 1 and bk != unset and bk <= x) return .{ .x = @intCast(x), .y = @intCast(y), .lo_minimal = true, .hi_minimal = true };
                    }
                }
            }
            // backward
            {
                var lo = @max(delta - d, -m);
                var hi = @min(delta + d, n);
                if (@mod(lo - (delta + d), 2) != 0) lo += 1;
                if (@mod(hi - (delta + d), 2) != 0) hi -= 1;
                bl = lo;
                bh = hi;
                var kk = hi;
                while (kk >= lo) : (kk -= 2) {
                    const tl = bd[@intCast(kk - 1 + off)];
                    const th = bd[@intCast(kk + 1 + off)];
                    const xu: isize = if (tl != unset and tl - kk >= 0) tl else unset;
                    const xl: isize = if (th != unset and th - 1 >= 0 and th - 1 - kk >= 0) th - 1 else unset;
                    var x: isize = undefined;
                    if (xu == unset and xl == unset) continue;
                    if (xu == unset) {
                        x = xl;
                    } else if (xl == unset) {
                        x = xu;
                    } else x = if (tl < th) xu else xl;
                    var y = x - kk;
                    while (x > 0 and y > 0 and A[@intCast(x - 1)] == B[@intCast(y - 1)]) {
                        x -= 1;
                        y -= 1;
                    }
                    bd[@intCast(kk + off)] = x;
                    if (!odd) {
                        const fk = fd[@intCast(kk + off)];
                        if (kk <= d and -kk <= d and fk != unset and fk >= x) return .{ .x = @intCast(x), .y = @intCast(y), .lo_minimal = true, .hi_minimal = true };
                    }
                }
            }
            if (!minimal and d >= s.limit) {
                // cut short: the best forward point (the largest x + y, the
                // first of equals going down the diagonals) against the best
                // backward one (the smallest x + y)
                var fbest: isize = -1;
                var fx: isize = 0;
                var k = fh;
                while (k >= fl) : (k -= 2) {
                    const v = fd[@intCast(k + off)];
                    if (v == unset) continue;
                    var x: isize = @min(v, n);
                    var y = x - k;
                    if (y > m) {
                        x = m + k;
                        y = m;
                    }
                    if (fbest < x + y) {
                        fbest = x + y;
                        fx = x;
                    }
                }
                var bbest: isize = std.math.maxInt(isize);
                var bx: isize = 0;
                k = bh;
                while (k >= bl) : (k -= 2) {
                    const v = bd[@intCast(k + off)];
                    if (v == unset) continue;
                    var x: isize = @max(@as(isize, 0), v);
                    var y = x - k;
                    if (y < 0) {
                        x = k;
                        y = 0;
                    }
                    if (x + y < bbest) {
                        bbest = x + y;
                        bx = x;
                    }
                }
                if ((n + m) - bbest < fbest) return .{ .x = @intCast(fx), .y = @intCast(fbest - fx), .lo_minimal = true, .hi_minimal = false };
                return .{ .x = @intCast(bx), .y = @intCast(bbest - bx), .lo_minimal = false, .hi_minimal = true };
            }
        }
    }
};

/// Which lines of one file take part in the comparison (`keep`). A line
/// that is nowhere in the other file (`other[id]` is its count there) is
/// dropped. A line that is there more than `many` times (5, doubled for
/// every factor of 4 above 256 lines in this file) is dropped only
/// provisionally: it goes when it lies inside a run of dropped lines, at
/// least a quarter of the run is not such lines, no stretch of such lines
/// in the run is long, and it is not within the first or last few lines of
/// the run. This keeps the search from pairing off the blank lines and
/// braces of two unlike files, as GNU does. The rule was fitted to GNU
/// diff's results on generated inputs; it is not known to match them for
/// every input.
fn keepLines(arena: Allocator, ids: []const u32, other: []const u32, keep: []bool) !void {
    const n = ids.len;
    var many: u32 = 5;
    var t = n / 64;
    while (true) {
        t >>= 2;
        if (t == 0) break;
        many *= 2;
    }
    // 0: stays, 1: dropped, 2: dropped if the rules below say so
    const d = try arena.alloc(u8, n);
    for (ids, 0..) |id, i| {
        const c = other[id];
        d[i] = if (c == 0) 1 else if (c > many) 2 else 0;
    }
    var i: usize = 0;
    while (i < n) {
        if (d[i] == 2) {
            d[i] = 0;
            i += 1;
        } else if (d[i] != 0) {
            var prov: usize = 0;
            var j = i;
            while (j < n and d[j] != 0) : (j += 1) {
                if (d[j] == 2) prov += 1;
            }
            while (j > i and d[j - 1] == 2) {
                j -= 1;
                d[j] = 0;
                prov -= 1;
            }
            const len = j - i;
            const seg = d[i..j];
            if (prov * 4 > len) {
                for (seg) |*x| {
                    if (x.* == 2) x.* = 0;
                }
            } else {
                // a stretch of provisional lines this long or longer stays in
                var minimum: usize = 1;
                var q = len >> 2;
                while (true) {
                    q >>= 2;
                    if (q == 0) break;
                    minimum <<= 1;
                }
                minimum += 1;
                var k: usize = 0;
                while (k < len) {
                    if (seg[k] == 2) {
                        const s0 = k;
                        while (k < len and seg[k] == 2) k += 1;
                        if (k - s0 >= minimum) @memset(seg[s0..k], 0);
                    } else k += 1;
                }
                // from either end of the run, provisional lines stay in until
                // three dropped lines in a row, or a dropped line 8 lines in
                var consec: usize = 0;
                k = 0;
                while (k < len) : (k += 1) {
                    if (k >= 8 and seg[k] == 1) break;
                    if (seg[k] == 2) {
                        consec = 0;
                        seg[k] = 0;
                    } else if (seg[k] == 0) {
                        consec = 0;
                    } else consec += 1;
                    if (consec == 3) break;
                }
                consec = 0;
                k = 0;
                while (k < len) : (k += 1) {
                    const at = len - 1 - k;
                    if (k >= 8 and seg[at] == 1) break;
                    if (seg[at] == 2) {
                        consec = 0;
                        seg[at] = 0;
                    } else if (seg[at] == 0) {
                        consec = 0;
                    } else consec += 1;
                    if (consec == 3) break;
                }
            }
            i = j;
        } else i += 1;
    }
    for (d, 0..) |x, k| keep[k] = x == 0;
}

/// How many lines the two files have alike at their start and at their end
/// (bytes alike: GNU does not use the ignore options here), and how many
/// of them stay in the comparison.
const Ends = struct {
    prefix: usize,
    suffix: usize,
    keep: usize,

    fn of(a: []const Line, b: []const Line, keep: usize) Ends {
        var lo: usize = 0;
        while (lo < a.len and lo < b.len and sameLine(a[lo], b[lo])) lo += 1;
        var hi: usize = 0;
        while (hi < a.len - lo and hi < b.len - lo and sameLine(a[a.len - 1 - hi], b[b.len - 1 - hi])) hi += 1;
        return .{ .prefix = lo, .suffix = hi, .keep = keep };
    }

    fn sameLine(x: Line, y: Line) bool {
        return x.nl == y.nl and mem.eql(u8, x.text, y.text);
    }
};

/// The changed lines of two sequences of ids, as flags. GNU's steps: the
/// common start and end are set aside (all but `keep` lines of each, the
/// context a hunk will show); lines of one file that are not in
/// the other are changed outright; the rest is compared; each group of
/// changed lines is slid to line up with a group of the other file.
fn editScript(arena: Allocator, ida: []const u32, idb: []const u32, nclasses: u32, ends: Ends, minimal: bool, dela: []bool, insb: []bool) !void {
    const na = ida.len;
    const nb = idb.len;
    // the lines next to the differences that will be shown as context stay in the comparison
    const lo = ends.prefix -| ends.keep;
    const hi = ends.suffix -| ends.keep;
    const ma = ida[lo .. na - hi];
    const mb = idb[lo .. nb - hi];
    const cnt_a = try arena.alloc(u32, nclasses);
    const cnt_b = try arena.alloc(u32, nclasses);
    @memset(cnt_a, 0);
    @memset(cnt_b, 0);
    for (ma) |id| cnt_a[id] += 1;
    for (mb) |id| cnt_b[id] += 1;
    const keep_a = try arena.alloc(bool, ma.len);
    const keep_b = try arena.alloc(bool, mb.len);
    try keepLines(arena, ma, cnt_b, keep_a);
    try keepLines(arena, mb, cnt_a, keep_b);
    if (minimal) {
        @memset(keep_a, true);
        @memset(keep_b, true);
    }
    var ra: std.ArrayList(u32) = .empty;
    var rb: std.ArrayList(u32) = .empty;
    var xa: std.ArrayList(usize) = .empty;
    var xb: std.ArrayList(usize) = .empty;
    for (ma, 0..) |id, i| {
        if (keep_a[i]) {
            try ra.append(arena, id);
            try xa.append(arena, i);
        } else dela[lo + i] = true;
    }
    for (mb, 0..) |id, j| {
        if (keep_b[j]) {
            try rb.append(arena, id);
            try xb.append(arena, j);
        } else insb[lo + j] = true;
    }
    {
        const rdel = try arena.alloc(bool, ra.items.len);
        const rins = try arena.alloc(bool, rb.items.len);
        @memset(rdel, false);
        @memset(rins, false);
        const diag = try arena.alloc(isize, ra.items.len + rb.items.len + 3);
        const diag2 = try arena.alloc(isize, ra.items.len + rb.items.len + 3);
        var s: Myers = .{ .a = ra.items, .b = rb.items, .del = rdel, .ins = rins, .fd = diag, .bd = diag2, .minimal = minimal };
        s.rec(0, ra.items.len, 0, rb.items.len, false);
        for (xa.items, 0..) |i, k| dela[lo + i] = rdel[k];
        for (xb.items, 0..) |j, k| insb[lo + j] = rins[k];
    }
    // the sliding works on the part between the common start and end
    const da = dela[lo .. na - hi];
    const ib = insb[lo .. nb - hi];
    const gaps = try arena.alloc(bool, ma.len + mb.len + 2);
    groupGaps(ib, gaps);
    shiftGroups(ma, da, gaps);
    groupGaps(da, gaps);
    shiftGroups(mb, ib, gaps);
}

/// gaps[u]: some group of changed lines has u unchanged lines before it.
fn groupGaps(flags: []const bool, gaps: []bool) void {
    @memset(gaps, false);
    var u: usize = 0;
    var i: usize = 0;
    while (i < flags.len) {
        if (flags[i]) {
            gaps[u] = true;
            while (i < flags.len and flags[i]) i += 1;
        } else {
            u += 1;
            i += 1;
        }
    }
}

/// Slides each group of changed lines up as far as the line before it
/// equals its last line, then down as far as the line after it equals its
/// first, merging with the groups it meets; then back up to the last place
/// where it is level with a group of the other file (`gaps`), if there is
/// one: GNU's way to line changes up and to merge them.
fn shiftGroups(ids: []const u32, fa: []bool, gaps: []const bool) void {
    const n = ids.len;
    var i: usize = 0;
    var unch: usize = 0;
    while (i < n) {
        if (!fa[i]) {
            unch += 1;
            i += 1;
            continue;
        }
        var start = i;
        var end = i;
        while (end < n and fa[end]) end += 1;
        var u = unch;
        var corr: ?usize = null;
        while (true) {
            const runlength = end - start;
            while (start > 0 and ids[start - 1] == ids[end - 1]) {
                start -= 1;
                end -= 1;
                fa[start] = true;
                fa[end] = false;
                u -= 1;
                while (start > 0 and fa[start - 1]) start -= 1;
            }
            corr = null;
            if (u < gaps.len and gaps[u]) corr = start;
            while (end < n and ids[start] == ids[end]) {
                fa[start] = false;
                fa[end] = true;
                start += 1;
                end += 1;
                u += 1;
                while (end < n and fa[end]) end += 1;
                if (u < gaps.len and gaps[u]) corr = start;
            }
            if (runlength == end - start) break;
        }
        if (corr) |c| {
            while (start > c) {
                start -= 1;
                end -= 1;
                fa[start] = true;
                fa[end] = false;
                u -= 1;
            }
        }
        unch = u;
        i = end;
    }
}

const Change = struct { a0: usize, a1: usize, b0: usize, b1: usize, ignorable: bool };

fn changesOf(arena: Allocator, cfg: *const Config, a: []const Line, b: []const Line, dela: []const bool, insb: []const bool) ![]Change {
    var out: std.ArrayList(Change) = .empty;
    var i: usize = 0;
    var j: usize = 0;
    while (i < a.len or j < b.len) {
        if ((i < a.len and dela[i]) or (j < b.len and insb[j])) {
            const si = i;
            const sj = j;
            while (i < a.len and dela[i]) i += 1;
            while (j < b.len and insb[j]) j += 1;
            var ign = cfg.ignore_blank_lines;
            if (ign) {
                for (a[si..i]) |l| if (!cfg.blank(l.text)) {
                    ign = false;
                    break;
                };
            }
            if (ign) {
                for (b[sj..j]) |l| if (!cfg.blank(l.text)) {
                    ign = false;
                    break;
                };
            }
            try out.append(arena, .{ .a0 = si, .a1 = i, .b0 = sj, .b1 = j, .ignorable = ign });
        } else {
            i += 1;
            j += 1;
        }
    }
    return out.items;
}

// --------------------------------------------------------------- output

const Out = struct {
    w: *Io.Writer,
    cfg: *const Config,

    /// A line with its mark: `<`, `>`, `-`, `+`, `!` or a space, the
    /// separator the format has after it (a space, none in unified), the
    /// text, and the note for a last line without newline.
    fn line(o: Out, mark: u8, sep: bool, ln: Line) !void {
        if (o.cfg.initial_tab) {
            // the tab takes the place of the space after the mark, and of an unchanged line's mark in unified
            if (mark != ' ' or sep) try o.w.writeByte(mark);
            try o.w.writeByte('\t');
        } else {
            try o.w.writeByte(mark);
            if (sep) try o.w.writeByte(' ');
        }
        if (o.cfg.expand_tabs and mem.indexOfScalar(u8, ln.text, '\t') != null) {
            var col: usize = 0;
            for (ln.text) |c| {
                if (c == '\t') {
                    const n = 8 - col % 8;
                    try o.w.splatByteAll(' ', n);
                    col += n;
                } else {
                    try o.w.writeByte(c);
                    col += 1;
                }
            }
        } else try o.w.writeAll(ln.text);
        try o.w.writeByte('\n');
        if (!ln.nl) try o.w.writeAll("\\ No newline at end of file\n");
    }
};

/// `N` for one line, `N,M` for several (normal format and context).
fn rangeNormal(w: *Io.Writer, start: usize, end: usize) !void {
    if (end - start == 1) try w.print("{d}", .{start + 1}) else try w.print("{d},{d}", .{ start + 1, end });
}

fn printNormal(o: Out, a: []const Line, b: []const Line, changes: []const Change) !void {
    const w = o.w;
    for (changes) |c| {
        if (c.ignorable) continue;
        if (c.a0 == c.a1) {
            try w.print("{d}a", .{c.a0});
            try rangeNormal(w, c.b0, c.b1);
        } else if (c.b0 == c.b1) {
            try rangeNormal(w, c.a0, c.a1);
            try w.print("d{d}", .{c.b0});
        } else {
            try rangeNormal(w, c.a0, c.a1);
            try w.writeByte('c');
            try rangeNormal(w, c.b0, c.b1);
        }
        try w.writeByte('\n');
        for (a[c.a0..c.a1]) |l| try o.line('<', true, l);
        if (c.a0 != c.a1 and c.b0 != c.b1) try w.writeAll("---\n");
        for (b[c.b0..c.b1]) |l| try o.line('>', true, l);
    }
}

const Hunk = struct { first: usize, last: usize };

/// The groups of changes that share a hunk: a group joins the one before
/// it when at most twice the context in unchanged lines lie between them,
/// but a group that is ignorable (-B) only when fewer than the context
/// lie between (it is then inside the context shown anyway). A hunk of
/// only ignorable groups is left out.
fn hunksOf(arena: Allocator, cfg: *const Config, changes: []const Change) ![]Hunk {
    var out: std.ArrayList(Hunk) = .empty;
    var i: usize = 0;
    while (i < changes.len) {
        var j = i;
        var real = !changes[i].ignorable;
        while (j + 1 < changes.len) {
            const gap = changes[j + 1].a0 - changes[j].a1;
            const joins = if (changes[j + 1].ignorable) gap < cfg.context else gap <= 2 * cfg.context;
            if (!joins) break;
            j += 1;
            if (!changes[j].ignorable) real = true;
        }
        if (real) try out.append(arena, .{ .first = i, .last = j });
        i = j + 1;
    }
    return out.items;
}

/// `start,len` of a unified hunk header: the line before for an empty range.
fn rangeUnified(w: *Io.Writer, start: usize, len: usize) !void {
    if (len == 1) {
        try w.print("{d}", .{start + 1});
    } else if (len == 0) {
        try w.print("{d},0", .{start});
    } else try w.print("{d},{d}", .{ start + 1, len });
}

const Span = struct { a0: usize, a1: usize, b0: usize, b1: usize };

fn spanOf(cfg: *const Config, changes: []const Change, h: Hunk, na: usize) Span {
    const f = changes[h.first];
    const l = changes[h.last];
    const a0 = f.a0 -| cfg.context;
    const a1 = @min(na, l.a1 + cfg.context);
    return .{ .a0 = a0, .a1 = a1, .b0 = f.b0 - (f.a0 - a0), .b1 = l.b1 + (a1 - l.a1) };
}

fn printUnified(o: Out, a: []const Line, b: []const Line, changes: []const Change, hunks: []const Hunk) !void {
    const w = o.w;
    for (hunks) |h| {
        const sp = spanOf(o.cfg, changes, h, a.len);
        try w.writeAll("@@ -");
        try rangeUnified(w, sp.a0, sp.a1 - sp.a0);
        try w.writeAll(" +");
        try rangeUnified(w, sp.b0, sp.b1 - sp.b0);
        try w.writeAll(" @@\n");
        var pos = sp.a0;
        for (changes[h.first .. h.last + 1]) |c| {
            for (a[pos..c.a0]) |l| try o.line(' ', false, l);
            for (a[c.a0..c.a1]) |l| try o.line('-', false, l);
            for (b[c.b0..c.b1]) |l| try o.line('+', false, l);
            pos = c.a1;
        }
        for (a[pos..sp.a1]) |l| try o.line(' ', false, l);
    }
}

/// `start,end` of a context hunk: the line before for an empty range.
fn rangeContext(w: *Io.Writer, start: usize, end: usize) !void {
    if (end == start) {
        try w.print("{d}", .{start});
    } else try rangeNormal(w, start, end);
}

fn printContext(o: Out, a: []const Line, b: []const Line, changes: []const Change, hunks: []const Hunk) !void {
    const w = o.w;
    for (hunks) |h| {
        const sp = spanOf(o.cfg, changes, h, a.len);
        const cs = changes[h.first .. h.last + 1];
        var any_del = false;
        var any_ins = false;
        for (cs) |c| {
            if (c.a1 > c.a0) any_del = true;
            if (c.b1 > c.b0) any_ins = true;
        }
        try w.writeAll("***************\n*** ");
        try rangeContext(w, sp.a0, sp.a1);
        try w.writeAll(" ****\n");
        if (any_del) {
            var pos = sp.a0;
            for (cs) |c| {
                for (a[pos..c.a0]) |l| try o.line(' ', true, l);
                const mark: u8 = if (c.b1 > c.b0) '!' else '-';
                for (a[c.a0..c.a1]) |l| try o.line(mark, true, l);
                pos = c.a1;
            }
            for (a[pos..sp.a1]) |l| try o.line(' ', true, l);
        }
        try w.writeAll("--- ");
        try rangeContext(w, sp.b0, sp.b1);
        try w.writeAll(" ----\n");
        if (any_ins) {
            var pos = sp.b0;
            for (cs) |c| {
                for (b[pos..c.b0]) |l| try o.line(' ', true, l);
                const mark: u8 = if (c.a1 > c.a0) '!' else '+';
                for (b[c.b0..c.b1]) |l| try o.line(mark, true, l);
                pos = c.b1;
            }
            for (b[pos..sp.b1]) |l| try o.line(' ', true, l);
        }
    }
}

// ----------------------------------------------------------------- time

/// Days since 1970-01-01 to (year, month 1-12, day 1-31).
fn civil(days: i64) struct { y: i64, m: u8, d: u8 } {
    const z = days + 719468;
    const era = @divFloor(z, 146097);
    const doe = z - era * 146097;
    const yoe = @divFloor(doe - @divFloor(doe, 1460) + @divFloor(doe, 36524) - @divFloor(doe, 146096), 365);
    const doy = doe - (365 * yoe + @divFloor(yoe, 4) - @divFloor(yoe, 100));
    const mp = @divFloor(5 * doy + 2, 153);
    const d = doy - @divFloor(153 * mp + 2, 5) + 1;
    const m = if (mp < 10) mp + 3 else mp - 9;
    return .{ .y = yoe + era * 400 + @intFromBool(m <= 2), .m = @intCast(m), .d = @intCast(d) };
}

const month_names = [_][]const u8{ "Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec" };
const day_names = [_][]const u8{ "Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat" };

/// `2024-05-06 07:08:09.123456789 +0000`, or `Mon May  6 07:08:09 2024`.
/// The zone of a TZ setting of the plain form `[<]NAME[>][+-]hh[:mm[:ss]]`
/// (no daylight saving part), in seconds east of UTC, which is the
/// opposite sign of the setting. Anything else (unset, a zone file's name,
/// a daylight saving rule) is UTC: the zone data of the system is not read.
fn tzOffset(tz: ?[]const u8) i32 {
    var t = tz orelse return 0;
    if (t.len == 0) return 0;
    if (t[0] == '<') {
        const e = mem.indexOfScalar(u8, t, '>') orelse return 0;
        t = t[e + 1 ..];
    } else {
        var i: usize = 0;
        while (i < t.len and std.ascii.isAlphabetic(t[i])) i += 1;
        if (i < 3) return 0;
        t = t[i..];
    }
    var sign: i32 = 1;
    if (t.len > 0 and (t[0] == '+' or t[0] == '-')) {
        if (t[0] == '-') sign = -1;
        t = t[1..];
    }
    var parts: [3]i32 = .{ 0, 0, 0 };
    var n: usize = 0;
    while (true) {
        var i: usize = 0;
        var v: i32 = 0;
        while (i < t.len and std.ascii.isDigit(t[i]) and i < 2) : (i += 1) v = v * 10 + (t[i] - '0');
        if (i == 0) return 0;
        parts[n] = v;
        n += 1;
        t = t[i..];
        if (t.len == 0) break;
        if (t[0] != ':' or n == 3) return 0;
        t = t[1..];
    }
    if (parts[0] > 24 or parts[1] > 59 or parts[2] > 59) return 0;
    return -sign * (parts[0] * 3600 + parts[1] * 60 + parts[2]);
}

fn formatTime(w: *Io.Writer, ns_utc: i128, style: Style, zone: i32) !void {
    const ns = ns_utc + @as(i128, zone) * std.time.ns_per_s;
    const secs: i64 = @intCast(@divFloor(ns, std.time.ns_per_s));
    const frac: u64 = @intCast(@mod(ns, std.time.ns_per_s));
    const days = @divFloor(secs, 86400);
    const rem: u64 = @intCast(@mod(secs, 86400));
    const c = civil(days);
    const year: u32 = @intCast(c.y);
    const hh = rem / 3600;
    const mm = rem % 3600 / 60;
    const ss = rem % 60;
    if (style == .unified) {
        const za: u32 = @intCast(@abs(zone));
        try w.print("{d:0>4}-{d:0>2}-{d:0>2} {d:0>2}:{d:0>2}:{d:0>2}.{d:0>9} {c}{d:0>2}{d:0>2}", .{ year, c.m, c.d, hh, mm, ss, frac, @as(u8, if (zone < 0) '-' else '+'), za / 3600, za % 3600 / 60 });
    } else {
        const wd: usize = @intCast(@mod(days + 4, 7));
        try w.print("{s} {s} {d: >2} {d:0>2}:{d:0>2}:{d:0>2} {d}", .{ day_names[wd], month_names[c.m - 1], c.d, hh, mm, ss, year });
    }
}

// ------------------------------------------------------------ the files

const Kind = enum { missing, file, dir, other };
const Info = struct { kind: Kind, mtime: i128 = 0 };

const Run = struct {
    ctx: *applet.Ctx,
    cfg: *const Config,
    stdin_data: ?[]const u8 = null,
    depth: usize = 0,

    /// A name as GNU quotes it in what it says about files.
    fn q(r: *Run, name: []const u8) []const u8 {
        return shellName(r.ctx.arena, name) catch name;
    }

    /// A name as the `diff -r` line and the headers have it.
    fn cq(r: *Run, name: []const u8) []const u8 {
        return cName(r.ctx.arena, name) catch name;
    }

    fn out(r: *Run) Out {
        return .{ .w = r.ctx.out, .cfg = r.cfg };
    }

    fn stat(r: *Run, path: []const u8) !Info {
        const st = r.ctx.cwd.statFile(r.ctx.io, r.ctx.exe(path), .{}) catch |err| switch (err) {
            error.FileNotFound => return .{ .kind = .missing },
            else => |e| return e,
        };
        return .{ .kind = switch (st.kind) {
            .file => .file,
            .directory => .dir,
            else => .other,
        }, .mtime = st.mtime.nanoseconds };
    }

    fn readFile(r: *Run, path: []const u8) ![]const u8 {
        if (mem.eql(u8, path, "-")) {
            if (r.stdin_data == null) r.stdin_data = try r.ctx.in.allocRemaining(r.ctx.arena, .unlimited);
            return r.stdin_data.?;
        }
        return r.ctx.cwd.readFileAlloc(r.ctx.io, r.ctx.operand(path), r.ctx.arena, .unlimited);
    }

    fn trouble(r: *Run, path: []const u8, err: anyerror) u8 {
        r.ctx.warn("{s}: {s}", .{ path, applet.errText(err) });
        return 2;
    }

    fn header(r: *Run, mark: []const u8, which: usize, name: []const u8, mtime: i128) !void {
        const w = r.ctx.out;
        try w.writeAll(mark);
        try w.writeByte(' ');
        if (r.cfg.labels[which]) |l| {
            try w.writeAll(l);
        } else {
            try w.writeAll(r.cq(name));
            try w.writeByte('\t');
            try formatTime(w, mtime, r.cfg.style, r.cfg.tz);
        }
        try w.writeByte('\n');
    }

    /// Two files (a missing one counts as empty). Returns the status.
    fn diffFiles(r: *Run, n1: []const u8, inf1: Info, n2: []const u8, inf2: Info, echo: bool) !u8 {
        const ctx = r.ctx;
        const cfg = r.cfg;
        const w = ctx.out;
        const d1: []const u8 = if (inf1.kind == .missing) "" else r.readFile(n1) catch |e| return r.trouble(n1, e);
        const d2: []const u8 = if (inf2.kind == .missing) "" else r.readFile(n2) catch |e| return r.trouble(n2, e);
        // GNU shows a --label in place of the name in these messages too
        const q1 = cfg.labels[0] orelse r.q(n1);
        const q2 = cfg.labels[1] orelse r.q(n2);
        const identical = "Files {s} and {s} are identical\n";
        if (mem.eql(u8, d1, d2)) {
            if (cfg.report_identical) try w.print(identical, .{ q1, q2 });
            return 0;
        }
        if (!cfg.text and (mem.indexOfScalar(u8, d1[0..@min(d1.len, 4096)], 0) != null or
            mem.indexOfScalar(u8, d2[0..@min(d2.len, 4096)], 0) != null))
        {
            if (cfg.brief) {
                try w.print("Files {s} and {s} differ\n", .{ q1, q2 });
            } else try w.print("Binary files {s} and {s} differ\n", .{ q1, q2 });
            return 1;
        }
        const arena = ctx.arena;
        const a = try splitLines(arena, d1, cfg.strip_cr);
        const b = try splitLines(arena, d2, cfg.strip_cr);
        const ida = try arena.alloc(u32, a.len);
        const idb = try arena.alloc(u32, b.len);
        const nclasses = try classify(arena, cfg, .{ a, b }, .{ ida, idb });
        const dela = try arena.alloc(bool, a.len);
        const insb = try arena.alloc(bool, b.len);
        @memset(dela, false);
        @memset(insb, false);
        try editScript(arena, ida, idb, nclasses, Ends.of(a, b, if (cfg.style == .normal) 0 else cfg.context), cfg.minimal, dela, insb);
        const changes = try changesOf(arena, cfg, a, b, dela, insb);
        var real = false;
        for (changes) |c| if (!c.ignorable) {
            real = true;
            break;
        };
        if (!real) {
            if (cfg.report_identical) try w.print(identical, .{ q1, q2 });
            return 0;
        }
        if (cfg.brief) {
            try w.print("Files {s} and {s} differ\n", .{ q1, q2 });
            return 1;
        }
        if (echo) {
            try w.print("diff{s} {s} {s}\n", .{ cfg.echo, r.cq(cfg.labels[0] orelse n1), r.cq(cfg.labels[1] orelse n2) });
        }
        const o = r.out();
        switch (cfg.style) {
            .normal => try printNormal(o, a, b, changes),
            .unified => {
                const hunks = try hunksOf(arena, cfg, changes);
                if (hunks.len != 0) {
                    try r.header("---", 0, n1, inf1.mtime);
                    try r.header("+++", 1, n2, inf2.mtime);
                    try printUnified(o, a, b, changes, hunks);
                }
            },
            .context => {
                const hunks = try hunksOf(arena, cfg, changes);
                if (hunks.len != 0) {
                    try r.header("***", 0, n1, inf1.mtime);
                    try r.header("---", 1, n2, inf2.mtime);
                    try printContext(o, a, b, changes, hunks);
                }
            },
        }
        return 1;
    }

    fn excluded(r: *Run, name: []const u8) bool {
        for (r.cfg.excludes.items) |pat| if (globMatch(pat, name)) return true;
        return false;
    }

    /// The sorted names in a directory (none when it is missing).
    fn listDir(r: *Run, path: []const u8, missing: bool) ![][]const u8 {
        var names: std.ArrayList([]const u8) = .empty;
        if (missing) return names.items;
        var dir = try r.ctx.cwd.openDir(r.ctx.io, path, .{ .iterate = true });
        defer dir.close(r.ctx.io);
        var it = dir.iterate();
        while (try it.next(r.ctx.io)) |e| {
            if (mem.eql(u8, e.name, ".") or mem.eql(u8, e.name, "..")) continue;
            if (r.excluded(e.name)) continue;
            try names.append(r.ctx.arena, try r.ctx.arena.dupe(u8, e.name));
        }
        mem.sort([]const u8, names.items, {}, struct {
            fn lt(_: void, x: []const u8, y: []const u8) bool {
                return mem.lessThan(u8, x, y);
            }
        }.lt);
        return names.items;
    }

    /// DIR/NAME as GNU names it: the slashes at the end of DIR are
    /// replaced by one (`d//` gives `d/x`, `d/.` gives `d/./x`).
    fn join(r: *Run, dir: []const u8, name: []const u8) ![]const u8 {
        const seps: []const u8 = if (builtin.os.tag == .windows) "/\\" else "/";
        const trimmed = mem.trimEnd(u8, dir, seps);
        // a drive's own directory (`C:`) takes the name without a separator
        if (builtin.os.tag == .windows and trimmed.len == dir.len and dir.len == 2 and dir[1] == ':')
            return std.fmt.allocPrint(r.ctx.arena, "{s}{s}", .{ dir, name });
        return std.fmt.allocPrint(r.ctx.arena, "{s}/{s}", .{ trimmed, name });
    }

    fn kindName(k: Kind) []const u8 {
        return switch (k) {
            .dir => "directory",
            .file => "regular file",
            else => "special file",
        };
    }

    /// Two directories (either may be missing, under -N).
    fn diffDirs(r: *Run, d1: []const u8, inf1: Info, d2: []const u8, inf2: Info) anyerror!u8 {
        const w = r.ctx.out;
        // a directory against itself is the same, and nothing is said of it
        if (mem.eql(u8, mem.trimEnd(u8, d1, "/"), mem.trimEnd(u8, d2, "/"))) return 0;
        // a link to a directory above it would go on for ever
        if (r.depth >= 200) return r.trouble(d1, error.SymLinkLoop);
        r.depth += 1;
        defer r.depth -= 1;
        const l1 = r.listDir(d1, inf1.kind == .missing) catch |e| return r.trouble(d1, e);
        const l2 = r.listDir(d2, inf2.kind == .missing) catch |e| return r.trouble(d2, e);
        var status: u8 = 0;
        var x: usize = 0;
        var y: usize = 0;
        while (x < l1.len or y < l2.len) {
            const ord: std.math.Order = if (x == l1.len) .gt else if (y == l2.len) .lt else mem.order(u8, l1[x], l2[y]);
            const name = if (ord == .gt) l2[y] else l1[x];
            const p1 = try r.join(d1, name);
            const p2 = try r.join(d2, name);
            const only: ?usize = switch (ord) {
                .lt => 1,
                .gt => 2,
                .eq => null,
            };
            if (ord != .gt) x += 1;
            if (ord != .lt) y += 1;
            if (only) |which| {
                if (!r.cfg.new_file) {
                    try w.print("Only in {s}: {s}\n", .{ r.q(if (which == 1) d1 else d2), r.q(name) });
                    status = @max(status, 1);
                    continue;
                }
            }
            const s = r.stat(p1) catch |e| {
                status = 2;
                _ = r.trouble(p1, e);
                continue;
            };
            const t = r.stat(p2) catch |e| {
                status = 2;
                _ = r.trouble(p2, e);
                continue;
            };
            if ((s.kind == .dir or t.kind == .dir) and !r.cfg.recursive and s.kind != .file and t.kind != .file) {
                try w.print("Common subdirectories: {s} and {s}\n", .{ r.q(p1), r.q(p2) });
                continue;
            }
            status = @max(status, try r.comparePair(p1, s, p2, t, true));
        }
        return status;
    }

    /// Whatever the two paths are (the status of a trouble is 2).
    fn comparePair(r: *Run, p1: []const u8, s: Info, p2: []const u8, t: Info, echo: bool) anyerror!u8 {
        const w = r.ctx.out;
        if ((s.kind == .dir and t.kind == .dir) or (s.kind == .dir and t.kind == .missing) or (s.kind == .missing and t.kind == .dir))
            return r.diffDirs(p1, s, p2, t);
        if (s.kind == .dir or t.kind == .dir) {
            try w.print("File {s} is a {s} while file {s} is a {s}\n", .{ r.cfg.labels[0] orelse r.q(p1), kindName(s.kind), r.cfg.labels[1] orelse r.q(p2), kindName(t.kind) });
            return 1;
        }
        return r.diffFiles(p1, s, p2, t, echo);
    }

    /// The command line's two operands.
    fn top(r: *Run, n1_: []const u8, n2_: []const u8) !u8 {
        const ctx = r.ctx;
        var n1 = n1_;
        var n2 = n2_;
        const stdin1 = mem.eql(u8, n1, "-");
        const stdin2 = mem.eql(u8, n2, "-");
        var s: Info = .{ .kind = .file, .mtime = Io.Timestamp.now(ctx.io, .real).nanoseconds };
        var t = s;
        var failed = false;
        if (!stdin1) s = r.stat(n1) catch |e| blk: {
            _ = r.trouble(n1, e);
            failed = true;
            break :blk .{ .kind = .missing };
        };
        if (!stdin2) t = r.stat(n2) catch |e| blk: {
            _ = r.trouble(n2, e);
            failed = true;
            break :blk .{ .kind = .missing };
        };
        if (failed) return 2;
        if (s.kind == .missing and t.kind == .missing) {
            _ = r.trouble(n1, error.FileNotFound);
            _ = r.trouble(n2, error.FileNotFound);
            return 2;
        }
        if (s.kind == .missing or t.kind == .missing) {
            if (!r.cfg.new_file) {
                return r.trouble(if (s.kind == .missing) n1 else n2, error.FileNotFound);
            }
            // GNU: a missing first operand is an empty file, which a directory is not
            if (s.kind == .missing and t.kind == .dir) return r.trouble(n2, error.IsDir);
        }
        if ((stdin1 and t.kind == .dir) or (stdin2 and s.kind == .dir)) {
            ctx.warn("cannot compare '-' to a directory", .{});
            return 2;
        }
        // a directory and a file: the file's name in the directory
        if (s.kind == .dir and t.kind != .dir and t.kind != .missing) {
            n1 = try r.join(n1, std.fs.path.basename(n2));
            s = r.stat(n1) catch |e| return r.trouble(n1, e);
            if (s.kind == .missing and !r.cfg.new_file) return r.trouble(n1, error.FileNotFound);
        } else if (t.kind == .dir and s.kind != .dir and s.kind != .missing) {
            n2 = try r.join(n2, std.fs.path.basename(n1));
            t = r.stat(n2) catch |e| return r.trouble(n2, e);
            if (t.kind == .missing and !r.cfg.new_file) return r.trouble(n2, error.FileNotFound);
        }
        if ((s.kind == .dir and t.kind == .dir) or (s.kind == .dir and t.kind == .missing) or (s.kind == .missing and t.kind == .dir))
            return r.diffDirs(n1, s, n2, t);
        return r.diffFiles(n1, s, n2, t, false);
    }
};

/// fnmatch without flags: `*`, `?`, `[...]` (with `!` or `^`, ranges) and
/// `\` quoting.
pub fn globMatch(pat: []const u8, name: []const u8) bool {
    var p: usize = 0;
    var n: usize = 0;
    var star_p: ?usize = null;
    var star_n: usize = 0;
    while (n < name.len) {
        if (p < pat.len) {
            const c = pat[p];
            if (c == '*') {
                star_p = p;
                star_n = n;
                p += 1;
                continue;
            }
            if (c == '?') {
                p += 1;
                n += 1;
                continue;
            }
            if (c == '[') {
                if (classMatch(pat, p, name[n])) |next| {
                    if (next.ok) {
                        p = next.end;
                        n += 1;
                        continue;
                    }
                } else if (name[n] == '[') {
                    p += 1;
                    n += 1;
                    continue;
                }
            } else {
                var lit = c;
                var adv: usize = 1;
                if (c == '\\' and p + 1 < pat.len) {
                    lit = pat[p + 1];
                    adv = 2;
                }
                if (lit == name[n]) {
                    p += adv;
                    n += 1;
                    continue;
                }
            }
        }
        if (star_p) |sp| {
            p = sp + 1;
            star_n += 1;
            n = star_n;
            continue;
        }
        return false;
    }
    while (p < pat.len and pat[p] == '*') p += 1;
    return p == pat.len;
}

/// The bracket expression at pat[p]: null when it is not closed (then `[`
/// is an ordinary character), else whether `c` is in it and where it ends.
fn classMatch(pat: []const u8, p: usize, c: u8) ?struct { ok: bool, end: usize } {
    var i = p + 1;
    var neg = false;
    if (i < pat.len and (pat[i] == '!' or pat[i] == '^')) {
        neg = true;
        i += 1;
    }
    var ok = false;
    var first = true;
    while (i < pat.len) {
        if (pat[i] == ']' and !first) return .{ .ok = ok != neg, .end = i + 1 };
        first = false;
        var lo = pat[i];
        if (lo == '\\' and i + 1 < pat.len) {
            i += 1;
            lo = pat[i];
        }
        if (i + 2 < pat.len and pat[i + 1] == '-' and pat[i + 2] != ']') {
            const hi = pat[i + 2];
            if (c >= lo and c <= hi) ok = true;
            i += 3;
        } else {
            if (c == lo) ok = true;
            i += 1;
        }
    }
    return null;
}

/// Whether a file name needs quoting: anything but letters, digits and
/// `_@%+:,./-` (and `~` and `#` away from the start, and `{`, `}`, `]`).
fn nameIsPlain(name: []const u8) bool {
    if (name.len == 0 or name[0] == '~' or name[0] == '#') return false;
    for (name) |c| {
        if (std.ascii.isAlphanumeric(c) or mem.indexOfScalar(u8, "_@%+:,./-~#{}]", c) != null) continue;
        return false;
    }
    return true;
}

fn isPrintable(c: u8) bool {
    return c >= 0x20 and c < 0x7f;
}

/// `\a`, `\n`, ... or `\ooo`.
fn appendEscape(arena: Allocator, out: *std.ArrayList(u8), c: u8) !void {
    const named: u8 = switch (c) {
        7 => 'a',
        8 => 'b',
        12 => 'f',
        10 => 'n',
        13 => 'r',
        9 => 't',
        11 => 'v',
        else => 0,
    };
    if (named != 0) {
        try out.append(arena, '\\');
        try out.append(arena, named);
    } else try out.print(arena, "\\{o:0>3}", .{c});
}

/// A file name as GNU writes it in a line about files (`Files A and B
/// differ`, `Only in D: N`): as it is when it has nothing special, else in
/// single quotes, with `$'\303\251'` for bytes that are not printable ASCII.
fn shellName(arena: Allocator, name: []const u8) ![]const u8 {
    if (nameIsPlain(name)) return name;
    var out: std.ArrayList(u8) = .empty;
    // a single quote in a name of printable characters, none of which the shell reads inside "": in double quotes
    var printable = true;
    var shell_reads = false;
    for (name) |c| {
        if (!isPrintable(c)) printable = false;
        if (mem.indexOfScalar(u8, "\"$`\\!", c) != null) shell_reads = true;
    }
    if (printable and !shell_reads and mem.indexOfScalar(u8, name, '\'') != null) {
        try out.append(arena, '"');
        try out.appendSlice(arena, name);
        try out.append(arena, '"');
        return out.items;
    }
    try out.append(arena, '\'');
    var open = true;
    var i: usize = 0;
    while (i < name.len) {
        const c = name[i];
        if (isPrintable(c)) {
            if (!open) {
                try out.append(arena, '\'');
                open = true;
            }
            if (c == '\'') try out.appendSlice(arena, "'\\''") else try out.append(arena, c);
            i += 1;
        } else {
            if (open) try out.append(arena, '\'');
            open = false;
            try out.appendSlice(arena, "$'");
            while (i < name.len and !isPrintable(name[i])) : (i += 1) try appendEscape(arena, &out, name[i]);
            try out.append(arena, '\'');
        }
    }
    if (open) try out.append(arena, '\'');
    return out.items;
}

/// A file name as GNU writes it in the `diff -r A B` line and in the
/// `---` and `***` lines: as it is, or, when it has a space, a double quote
/// or a byte that is not printable ASCII, in double quotes with C escapes.
fn cName(arena: Allocator, name: []const u8) ![]const u8 {
    var needs = false;
    for (name) |c| {
        if (c == ' ' or c == '"' or !isPrintable(c)) needs = true;
    }
    if (!needs) return name;
    var out: std.ArrayList(u8) = .empty;
    try out.append(arena, '"');
    for (name) |c| {
        if (c == '"' or c == '\\') {
            try out.append(arena, '\\');
            try out.append(arena, c);
        } else if (isPrintable(c)) {
            try out.append(arena, c);
        } else try appendEscape(arena, &out, c);
    }
    try out.append(arena, '"');
    return out.items;
}

/// As GNU quotes a word for the `diff -r A B` line: as it is when it has
/// only harmless characters, else in single quotes (double quotes when it
/// has a single quote and nothing the shell would act on in them).
fn shellQuote(arena: Allocator, out: *std.ArrayList(u8), word: []const u8) !void {
    var plain = word.len > 0 and word[0] != '~' and word[0] != '#';
    var quote = false;
    var special = false;
    for (word) |c| {
        if (c == '\'') quote = true;
        if (std.ascii.isAlphanumeric(c) or c >= 0x80 or mem.indexOfScalar(u8, "_@%+:,./-~#{}]", c) != null) continue;
        plain = false;
        if (mem.indexOfScalar(u8, "\"$`\\!", c) != null) special = true;
    }
    if (plain) {
        try out.appendSlice(arena, word);
        return;
    }
    if (quote and !special) {
        try out.append(arena, '"');
        try out.appendSlice(arena, word);
        try out.append(arena, '"');
        return;
    }
    try out.append(arena, '\'');
    for (word) |c| {
        if (c == '\'') try out.appendSlice(arena, "'\\''") else try out.append(arena, c);
    }
    try out.append(arena, '\'');
}

/// `--unified=N` and `--context=N` take an optional argument, which the
/// option parser has no way to say: they become `-U N` and `-C N`.
fn rewriteArgs(arena: Allocator, args: []const []const u8) ![]const []const u8 {
    var out: std.ArrayList([]const u8) = .empty;
    var operands_only = false;
    for (args) |a| {
        if (mem.eql(u8, a, "--")) operands_only = true;
        if (!operands_only and mem.startsWith(u8, a, "--") and mem.indexOfScalar(u8, a, '=') != null) {
            const eq = mem.indexOfScalar(u8, a, '=').?;
            const name = a[2..eq];
            const val = a[eq + 1 ..];
            if (name.len >= 4 and mem.startsWith(u8, "unified", name)) {
                try out.append(arena, "-U");
                try out.append(arena, val);
                continue;
            }
            if (name.len >= 4 and mem.startsWith(u8, "context", name)) {
                try out.append(arena, "-C");
                try out.append(arena, val);
                continue;
            }
        }
        try out.append(arena, a);
    }
    return out.items;
}

fn setStyle(ctx: *applet.Ctx, cfg: *Config, style: Style, set: *bool) bool {
    if (set.* and cfg.style != style) {
        ctx.warn("conflicting output style options", .{});
        return false;
    }
    cfg.style = style;
    set.* = true;
    return true;
}

pub fn run(ctx: *applet.Ctx, args_in: []const []const u8) anyerror!u8 {
    const arena = ctx.arena;
    const args = try rewriteArgs(arena, args_in);
    var cfg: Config = .{ .tz = tzOffset(ctx.env.get("TZ")) };
    var p: opts.Parser = .{
        .args = args,
        .shorts = "abBcC:dEHiL:NqrstTuU:vwx:X:Z0123456789efnyD:I:F:plS:W:",
        .longs = &long_opts,
        .permute = true,
    };
    var style_set = false;
    var ctx_num: ?usize = null; // the largest of -U N and -C N
    var ctx_digits: ?usize = null; // -NUM
    var last_digit = false;
    var bare = false; // -u or -c without a number
    var exclude_from: std.ArrayList([]const u8) = .empty;
    var labels: usize = 0;
    while (p.next(arena) catch |e| return p.report(ctx, e)) |o| {
        const was_digit = last_digit;
        last_digit = false;
        switch (o.short) {
            'a' => cfg.text = true,
            'b' => cfg.ignore_space_change = true,
            'B' => cfg.ignore_blank_lines = true,
            'c' => {
                bare = true;
                if (!setStyle(ctx, &cfg, .context, &style_set)) return 2;
            },
            'u' => {
                bare = true;
                if (!setStyle(ctx, &cfg, .unified, &style_set)) return 2;
            },
            'C', 'U' => {
                const v = parseContext(o.arg.?) orelse {
                    ctx.warn("invalid context length '{s}'", .{o.arg.?});
                    return 2;
                };
                ctx_num = @max(ctx_num orelse 0, v);
                if (!setStyle(ctx, &cfg, if (o.short == 'C') .context else .unified, &style_set)) return 2;
            },
            'd' => cfg.minimal = true,
            'H' => {},
            'E' => cfg.ignore_tab_expansion = true,
            'i' => cfg.ignore_case = true,
            'L' => {
                if (labels == 2) {
                    ctx.warn("too many file label options", .{});
                    return 2;
                }
                cfg.labels[labels] = o.arg.?;
                labels += 1;
            },
            'N' => cfg.new_file = true,
            'q' => cfg.brief = true,
            'r' => cfg.recursive = true,
            's' => cfg.report_identical = true,
            't' => cfg.expand_tabs = true,
            'T' => cfg.initial_tab = true,
            'w' => cfg.ignore_all_space = true,
            'x' => try cfg.excludes.append(arena, o.arg.?),
            'X' => try exclude_from.append(arena, o.arg.?),
            'Z' => cfg.ignore_trailing_space = true,
            'v' => {
                try ctx.out.writeAll("diff (rzig applets)\n");
                return 0;
            },
            '0'...'9' => {
                const d: usize = o.short - '0';
                ctx_digits = @min(max_context, if (was_digit) (ctx_digits.? *| 10 +| d) else d);
                last_digit = true;
            },
            0 => {
                if (mem.eql(u8, o.long, "help")) {
                    try ctx.out.writeAll("Usage: diff [OPTION]... FILE1 FILE2\nCompare files line by line.\n" ++
                        "  -q  report only whether files differ; -s  report when files are the same\n" ++
                        "  -u, -U NUM, -c, -C NUM  unified and context output; the default is the normal format\n" ++
                        "  -i -b -w -Z -E -B --strip-trailing-cr  ignore case, space, blank lines\n" ++
                        "  -a  treat all files as text; -r  recurse; -N  absent files are empty\n" ++
                        "  -x PAT  exclude files; -L LABEL  use a label; -t -T  tabs\n");
                    return 0;
                } else if (mem.eql(u8, o.long, "strip-trailing-cr")) {
                    cfg.strip_cr = true;
                } else if (mem.eql(u8, o.long, "normal")) {
                    if (!setStyle(ctx, &cfg, .normal, &style_set)) return 2;
                } else if (mem.eql(u8, o.long, "horizon-lines")) {
                    // no effect on what is shown
                } else return notSupported(ctx, o.long);
            },
            else => return notSupported(ctx, if (o.long.len != 0) o.long else &[_]u8{o.short}),
        }
    }
    for (exclude_from.items) |path| {
        const text = ctx.readAll(path) catch |e| {
            ctx.warn("{s}: {s}", .{ path, applet.errText(e) });
            return 2;
        };
        var it = mem.splitScalar(u8, text, '\n');
        while (it.next()) |l| {
            const t = mem.trimEnd(u8, l, "\r");
            if (t.len != 0) try cfg.excludes.append(arena, t);
        }
    }
    // the context length: the largest number given, but a bare -u or -c
    // means 3 when no digits were given or a number is (GNU's rule)
    var c: usize = 3;
    if (ctx_num != null or ctx_digits != null) {
        c = @max(ctx_num orelse 0, ctx_digits orelse 0);
        if (bare and ctx_num != null) c = @max(c, 3);
    }
    cfg.context = c;
    const rest = p.rest();
    if (rest.len < 2) return ctx.usage("missing operand after '{s}'", .{if (rest.len == 0) "diff" else rest[0]});
    if (rest.len > 2) return ctx.usage("extra operand '{s}'", .{rest[2]});
    // the options as typed, for the line before a file's diff in a directory
    var echo: std.ArrayList(u8) = .empty;
    {
        var k: usize = 0;
        for (args_in) |a| {
            if (k < rest.len and a.ptr == rest[k].ptr and a.len == rest[k].len) {
                k += 1;
                continue;
            }
            try echo.append(arena, ' ');
            try shellQuote(arena, &echo, a);
        }
    }
    cfg.echo = echo.items;
    var r: Run = .{ .ctx = ctx, .cfg = &cfg };
    return r.top(rest[0], rest[1]);
}

fn notSupported(ctx: *applet.Ctx, name: []const u8) u8 {
    if (name.len == 1) {
        ctx.warn("option -{s} is not supported by this diff", .{name});
    } else ctx.warn("option --{s} is not supported by this diff", .{name});
    return 2;
}

// ---------------------------------------------------------------- tests

const testing = std.testing;

/// The ends of two sequences of ids (as lines of one byte each).
fn endsOf(a: []const u32, b: []const u32) Ends {
    var lo: usize = 0;
    while (lo < a.len and lo < b.len and a[lo] == b[lo]) lo += 1;
    var hi: usize = 0;
    while (hi < a.len - lo and hi < b.len - lo and a[a.len - 1 - hi] == b[b.len - 1 - hi]) hi += 1;
    return .{ .prefix = lo, .suffix = hi, .keep = 0 };
}

fn lcsLen(a: []const u32, b: []const u32, arena: Allocator) !usize {
    const t = try arena.alloc(usize, (a.len + 1) * (b.len + 1));
    @memset(t, 0);
    const w = b.len + 1;
    for (a, 0..) |x, i| for (b, 0..) |y, j| {
        t[(i + 1) * w + j + 1] = if (x == y) t[i * w + j] + 1 else @max(t[i * w + j + 1], t[(i + 1) * w + j]);
    };
    return t[a.len * w + b.len];
}

test "the script is a shortest one and consistent, on random small inputs" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var prng: std.Random.DefaultPrng = .init(12345);
    const rnd = prng.random();
    var round: usize = 0;
    while (round < 400) : (round += 1) {
        const alpha: u32 = rnd.intRangeAtMost(u32, 1, 5);
        const na = rnd.intRangeAtMost(usize, 0, 14);
        const nb = rnd.intRangeAtMost(usize, 0, 14);
        const a = try arena.alloc(u32, na);
        const b = try arena.alloc(u32, nb);
        for (a) |*x| x.* = rnd.intRangeLessThan(u32, 0, alpha);
        for (b) |*x| x.* = rnd.intRangeLessThan(u32, 0, alpha);
        const da = try arena.alloc(bool, na);
        const ib = try arena.alloc(bool, nb);
        @memset(da, false);
        @memset(ib, false);
        try editScript(arena, a, b, alpha, endsOf(a, b), false, da, ib);
        // the lines kept are equal in order
        var i: usize = 0;
        var j: usize = 0;
        var kept: usize = 0;
        while (i < na or j < nb) {
            while (i < na and da[i]) i += 1;
            while (j < nb and ib[j]) j += 1;
            if (i < na or j < nb) {
                try testing.expect(i < na and j < nb);
                try testing.expectEqual(a[i], b[j]);
                kept += 1;
                i += 1;
                j += 1;
            }
        }
        try testing.expectEqual(try lcsLen(a, b, arena), kept);
    }
}

test "with the search cut short the script is still a correct one" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var prng: std.Random.DefaultPrng = .init(777);
    const rnd = prng.random();
    var round: usize = 0;
    while (round < 60) : (round += 1) {
        const na = rnd.intRangeAtMost(usize, 20, 80);
        const nb = rnd.intRangeAtMost(usize, 20, 80);
        const a = try arena.alloc(u32, na);
        const b = try arena.alloc(u32, nb);
        for (a) |*x| x.* = rnd.intRangeLessThan(u32, 0, 12);
        for (b) |*x| x.* = rnd.intRangeLessThan(u32, 0, 12);
        const da = try arena.alloc(bool, na);
        const ib = try arena.alloc(bool, nb);
        @memset(da, false);
        @memset(ib, false);
        var s: Myers = .{ .a = a, .b = b, .del = da, .ins = ib, .fd = try arena.alloc(isize, na + nb + 3), .bd = try arena.alloc(isize, na + nb + 3), .limit = 3 };
        s.rec(0, na, 0, nb, false);
        var i: usize = 0;
        var j: usize = 0;
        while (i < na or j < nb) {
            while (i < na and da[i]) i += 1;
            while (j < nb and ib[j]) j += 1;
            if (i < na or j < nb) {
                try testing.expect(i < na and j < nb);
                try testing.expectEqual(a[i], b[j]);
                i += 1;
                j += 1;
            }
        }
    }
}

test "GNU's choices: the later of equal lines goes, a group lines up with the other file's" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    // x a a y -> x a y: the second a is deleted
    {
        const a = [_]u32{ 0, 1, 1, 2 };
        const b = [_]u32{ 0, 1, 2 };
        var da = [_]bool{ false, false, false, false };
        var ib = [_]bool{ false, false, false };
        try editScript(arena, &a, &b, 3, endsOf(&a, &b), false, &da, &ib);
        try testing.expectEqualSlices(bool, &.{ false, false, true, false }, &da);
    }
    // b b -> c b: the first b is replaced (one change), not an insert and a delete
    {
        const a = [_]u32{ 0, 0 };
        const b = [_]u32{ 1, 0 };
        var da = [_]bool{ false, false };
        var ib = [_]bool{ false, false };
        try editScript(arena, &a, &b, 2, endsOf(&a, &b), false, &da, &ib);
        try testing.expectEqualSlices(bool, &.{ true, false }, &da);
        try testing.expectEqualSlices(bool, &.{ true, false }, &ib);
    }
}

test "TZ of the plain form is the zone of the headers" {
    try testing.expectEqual(@as(i32, 0), tzOffset(null));
    try testing.expectEqual(@as(i32, 0), tzOffset("UTC0"));
    try testing.expectEqual(@as(i32, -18000), tzOffset("EST5"));
    try testing.expectEqual(@as(i32, 32400), tzOffset("JST-9"));
    try testing.expectEqual(@as(i32, 19800), tzOffset("<+0530>-5:30"));
    try testing.expectEqual(@as(i32, 0), tzOffset("EST5EDT"));
    try testing.expectEqual(@as(i32, 0), tzOffset("Europe/Paris"));
    try testing.expectEqual(@as(i32, 0), tzOffset("XY5"));
    var buf: [128]u8 = undefined;
    var w: Io.Writer = .fixed(&buf);
    try formatTime(&w, 0, .unified, -18000);
    try testing.expectEqualStrings("1969-12-31 19:00:00.000000000 -0500", w.buffered());
    var w2: Io.Writer = .fixed(&buf);
    try formatTime(&w2, 0, .context, 19800);
    try testing.expectEqualStrings("Thu Jan  1 05:30:00 1970", w2.buffered());
}

test "formatTime has the two shapes" {
    var buf: [128]u8 = undefined;
    var w: Io.Writer = .fixed(&buf);
    try formatTime(&w, 1717657689_123456789, .unified, 0);
    try testing.expectEqualStrings("2024-06-06 07:08:09.123456789 +0000", w.buffered());
    var w2: Io.Writer = .fixed(&buf);
    try formatTime(&w2, 0, .context, 0);
    try testing.expectEqualStrings("Thu Jan  1 00:00:00 1970", w2.buffered());
    var w3: Io.Writer = .fixed(&buf);
    try formatTime(&w3, 951782400_000000000, .context, 0);
    try testing.expectEqualStrings("Tue Feb 29 00:00:00 2000", w3.buffered());
}

test "headers of -u and -c show the file's name, a tab and the time" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const io = std.testing.io;
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    try tmp.dir.writeFile(io, .{ .sub_path = "a", .data = "x\n" });
    try tmp.dir.writeFile(io, .{ .sub_path = "b", .data = "y\n" });
    var env: std.process.Environ.Map = .init(arena);
    var in: Io.Reader = .fixed("");
    var out: Io.Writer.Allocating = .init(arena);
    var err: Io.Writer.Allocating = .init(arena);
    var ctx: applet.Ctx = .{ .io = io, .arena = arena, .env = &env, .name = "diff", .in = &in, .out = &out.writer, .err = &err.writer, .cwd = tmp.dir };
    try testing.expectEqual(@as(u8, 1), try run(&ctx, &.{ "-u", "a", "b" }));
    var lines = mem.splitScalar(u8, out.written(), '\n');
    const h1 = lines.next().?;
    try testing.expect(mem.startsWith(u8, h1, "--- a\t"));
    // 2024-06-06 07:08:09.123456789 +0000
    try testing.expectEqual(@as(usize, 6 + 35), h1.len);
    try testing.expect(mem.endsWith(u8, h1, " +0000"));
    try testing.expectEqual(@as(u8, '.'), h1[6 + 19]);
    out.clearRetainingCapacity();
    try testing.expectEqual(@as(u8, 1), try run(&ctx, &.{ "-c", "a", "b" }));
    var l2 = mem.splitScalar(u8, out.written(), '\n');
    const c1 = l2.next().?;
    try testing.expect(mem.startsWith(u8, c1, "*** a\t"));
    try testing.expectEqual(@as(usize, 6 + 24), c1.len);
}

test "glob" {
    try testing.expect(globMatch("*", "anything"));
    try testing.expect(globMatch("*.o", "a.o"));
    try testing.expect(!globMatch("*.o", "a.c"));
    try testing.expect(globMatch("a?c", "abc"));
    try testing.expect(globMatch("[a-c]x", "bx"));
    try testing.expect(!globMatch("[!a-c]x", "bx"));
    try testing.expect(globMatch("a\\*b", "a*b"));
    try testing.expect(!globMatch("only*", "f"));
    try testing.expect(globMatch("a*b*c", "aXbYbZc"));
    try testing.expect(globMatch("[", "["));
}

fn runOn(arena: Allocator, tmp: Io.Dir, stdin: []const u8, args: []const []const u8, out: *[]const u8) !u8 {
    var env: std.process.Environ.Map = .init(arena);
    var in: Io.Reader = .fixed(stdin);
    var o: Io.Writer.Allocating = .init(arena);
    var e: Io.Writer.Allocating = .init(arena);
    var ctx: applet.Ctx = .{ .io = std.testing.io, .arena = arena, .env = &env, .name = "diff", .in = &in, .out = &o.writer, .err = &e.writer, .cwd = tmp };
    const status = try run(&ctx, args);
    out.* = o.written();
    return status;
}

test "an option of GNU diff that is not here is status 2 and nothing on stdout" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    try tmp.dir.writeFile(std.testing.io, .{ .sub_path = "a", .data = "a\n" });
    try tmp.dir.writeFile(std.testing.io, .{ .sub_path = "b", .data = "b\n" });
    const unsupported = [_][]const u8{ "-e", "-f", "-n", "-y", "--side-by-side", "-D", "-I", "-F", "-p", "-l", "-S", "-W", "--from-file", "--to-file", "--color", "--ed", "--rcs", "--ifdef", "--ignore-matching-lines", "--show-c-function", "--left-column", "--suppress-common-lines", "--line-format", "--palette", "--no-dereference", "--tabsize", "--unidirectional-new-file", "--ignore-file-name-case", "--no-ignore-file-name-case", "--binary", "--old-line-format", "--changed-group-format" };
    for (unsupported) |o| {
        var out: []const u8 = "";
        // the option's own argument, where it takes one, is the x
        const args: []const []const u8 = &.{ o, "x", "a", "b" };
        const st = try runOn(arena, tmp.dir, "", args, &out);
        if (st != 2 or out.len != 0) {
            std.debug.print("{s}: status {d}, stdout '{s}'\n", .{ o, st, out });
            return error.TestUnexpectedResult;
        }
    }
}

test "--help, --version and -v print something and are status 0" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    for ([_][]const u8{ "--help", "--version", "-v" }) |o| {
        var out: []const u8 = "";
        try testing.expectEqual(@as(u8, 0), try runOn(arena, tmp.dir, "", &.{o}, &out));
        try testing.expect(out.len > 10);
    }
}

test "-T, names with a space in the headers, and the directory form" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const io = std.testing.io;
    try tmp.dir.writeFile(io, .{ .sub_path = "a b", .data = "x\n" });
    try tmp.dir.writeFile(io, .{ .sub_path = "c", .data = "y\n" });
    var out: []const u8 = "";
    try testing.expectEqual(@as(u8, 1), try runOn(arena, tmp.dir, "", &.{ "-u", "a b", "c" }, &out));
    try testing.expect(mem.startsWith(u8, out, "--- \"a b\"\t"));
    try testing.expectEqual(@as(u8, 1), try runOn(arena, tmp.dir, "", &.{ "-c", "c", "a b" }, &out));
    try testing.expect(mem.indexOf(u8, out, "\n--- \"a b\"\t") != null);
    // a tree: the line GNU writes before each file's diff, and the time of -u in each header
    try tmp.dir.createDirPath(io, "d1/s");
    try tmp.dir.createDirPath(io, "d2/s");
    try tmp.dir.writeFile(io, .{ .sub_path = "d1/s/f", .data = "1\n" });
    try tmp.dir.writeFile(io, .{ .sub_path = "d2/s/f", .data = "2\n" });
    try testing.expectEqual(@as(u8, 1), try runOn(arena, tmp.dir, "", &.{ "-ru", "d1", "d2" }, &out));
    var lines = mem.splitScalar(u8, out, '\n');
    try testing.expectEqualStrings("diff -ru d1/s/f d2/s/f", lines.next().?);
    try testing.expect(mem.startsWith(u8, lines.next().?, "--- d1/s/f\t"));
    try testing.expect(mem.startsWith(u8, lines.next().?, "+++ d2/s/f\t"));
    try testing.expectEqualStrings("@@ -1 +1 @@", lines.next().?);
    // -N: a file that is not there has the epoch for its time
    try testing.expectEqual(@as(u8, 1), try runOn(arena, tmp.dir, "", &.{ "-N", "-u", "c", "nope" }, &out));
    try testing.expect(mem.indexOf(u8, out, "+++ nope\t1970-01-01 00:00:00.000000000 +0000\n") != null);
}

test "diff's cases" {
    try @import("casetest.zig").run(@embedFile("testdata/diff.cases"), &run);
}
