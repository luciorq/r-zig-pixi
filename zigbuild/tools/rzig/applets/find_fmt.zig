//! find_fmt: what find prints about a file: the `-printf` format (compiled
//! once, rendered per file) and the `-ls` line. Part of find.zig; std only.
//!
//! The format's directives, as GNU find has them: %p path, %f its last
//! name, %h its directory, %P the path without the starting point, %H the
//! starting point, %s size in bytes, %m permission bits in octal, %M the
//! `-rwxr-xr-x` text, %y type letter, %Y type letter after following a
//! link (`N` when the link is broken, `L` for a loop), %d depth, %l link
//! target (empty for no link), %u %g owner and group names (the number when
//! there is no name), %U %G their numbers, %k size in 1K blocks, %b in 512
//! byte blocks, %n link count, %i inode, %D device, %S sparseness (blocks
//! x 512 / size, as %g), %%. Times: %t (modification) %a (access) %c
//! (status change) in ctime's style with ten digits of fraction, and
//! %A %C %T followed by a letter: `@` seconds since 1970 with the
//! fraction, and strftime's a A b B c C d D e F g G h H I j k l m M n p P
//! r R s S t T u U V w W x X y Y z Z, plus `+` (date+time as `ls
//! --full-time` without zone). As in GNU find %S, %T and %X carry the
//! fraction of the second ("15.0918543130"), the time stamp of the fraction
//! has nine digits and a final 0. A flag (`-` `0` `+` space `#`), a width
//! and a precision go before the letter as in printf: a string is cut to
//! the precision. Only %d (the depth) and %m (the mode, in octal: `#` puts a
//! 0 in front) take every flag as C's printf does, the precision as the least
//! number of digits and `0` as zero fill; the other numbers are
//! strings in GNU find: only the width, `-` and a precision (that cuts)
//! count.
//! Times are UTC: there is no time zone database here.
//!
//! Escapes in the format: \a \b \f \n \r \t \v \\ \NNN (octal, \0 is NUL)
//! and \c (stop printing here). Another \x and an unknown %x are a warning
//! on stderr and are printed as written, as GNU find does; a format that ends
//! inside a directive (`%`, `%5`) is an error, status 1. %F (file system
//! type), %Z (security context) and %B (birth time) are not implemented: a
//! format with them is an error (find exits 2).
const std = @import("std");
const builtin = @import("builtin");
const Io = std.Io;
const Allocator = std.mem.Allocator;
const applet = @import("applet.zig");
const fsx = @import("fsx.zig");
const tzinfo = @import("tzinfo.zig");

/// A file as find has it: what the tests and the actions look at.
pub const Entry = struct {
    ctx: *applet.Ctx,
    names: *fsx.Names,
    path: []const u8,
    /// The last name of the path without trailing separators (for -name).
    name: []const u8,
    /// The starting point this file was reached from.
    start: []const u8,
    /// Where %P begins in `path`.
    rel: usize,
    depth: usize,
    /// The file's own metadata, or the target's when find follows links.
    info: fsx.Info,
    /// The zone the times are written in (TZ; UTC when there is none).
    zone: tzinfo.Zone = tzinfo.Zone.utc,
};

pub fn isSep(c: u8) bool {
    return c == '/' or (builtin.os.tag == .windows and c == '\\');
}

fn lastSep(s: []const u8) ?usize {
    var i = s.len;
    while (i > 0) {
        i -= 1;
        if (isSep(s[i])) return i;
    }
    return null;
}

/// The path without its trailing separators.
pub fn core(path: []const u8) []const u8 {
    var end = path.len;
    while (end > 0 and isSep(path[end - 1])) end -= 1;
    return path[0..end];
}

/// The last name of a path, trailing separators left out: what -name sees.
/// A path of separators only is one separator.
pub fn baseName(path: []const u8) []const u8 {
    const c = core(path);
    if (c.len == 0) return path[0..@min(path.len, 1)];
    return c[if (lastSep(c)) |k| k + 1 else 0..];
}

/// %f: the last name, with one separator after it when the path had a
/// trailing one (`e/` gives `e/`), as GNU find shows it.
fn lastText(path: []const u8) []const u8 {
    const c = core(path);
    if (c.len == 0) return path[0..@min(path.len, 1)];
    const start = if (lastSep(c)) |k| k + 1 else 0;
    return path[start .. c.len + @as(usize, if (c.len < path.len) 1 else 0)];
}

/// %h: the text before the last separator, "." when there is none. A path
/// with trailing separators gives what GNU find gives: the directory of
/// the path without them, or (when that has no separator) the path less
/// its last byte for a name of one character and "." for any other.
fn dirText(path: []const u8) []const u8 {
    const c = core(path);
    if (c.len == path.len) {
        return if (lastSep(path)) |k| path[0..k] else ".";
    }
    if (lastSep(c)) |k| return path[0..k];
    // no separator but the trailing ones: a name of one character (or none) gives
    // the path less its last byte, any other name gives "."
    if (c.len <= 1) return path[0 .. path.len - 1];
    return ".";
}

// ---------------------------------------------------------------------
// the format

pub const Flags = struct { minus: bool = false, plus: bool = false, space: bool = false, hash: bool = false, zero: bool = false };

const Directive = struct { flags: Flags = .{}, width: usize = 0, prec: ?usize = null, kind: u8, sub: u8 = 0 };

const Piece = union(enum) { lit: []const u8, dir: Directive, stop };

pub const Format = struct { pieces: []const Piece };

/// BadFormat: a directive that is not implemented (status 2); FormatSyntax:
/// a format that ends inside a directive (status 1, as GNU find).
pub const CompileError = error{ BadFormat, FormatSyntax } || Allocator.Error;

const known = "pfhPHsmMyYdlugUGkbniDStacATC";

/// The format `text` compiled. A warning goes to ctx.err for what GNU warns
/// about; an error (a directive that is not implemented) is a message and
/// error.BadFormat.
pub fn compile(ctx: *applet.Ctx, text: []const u8) CompileError!Format {
    const arena = ctx.arena;
    var pieces: std.ArrayList(Piece) = .empty;
    var lit: std.ArrayList(u8) = .empty;
    var i: usize = 0;
    while (i < text.len) {
        const c = text[i];
        if (c == '\\') {
            i += 1;
            if (i >= text.len) {
                ctx.warn("warning: unrecognized escape `\\' at the end of the format", .{});
                try lit.append(arena, '\\');
                break;
            }
            const e = text[i];
            switch (e) {
                'a' => try lit.append(arena, 7),
                'b' => try lit.append(arena, 8),
                'f' => try lit.append(arena, 12),
                'n' => try lit.append(arena, '\n'),
                'r' => try lit.append(arena, '\r'),
                't' => try lit.append(arena, '\t'),
                'v' => try lit.append(arena, 11),
                '\\' => try lit.append(arena, '\\'),
                'c' => {
                    if (lit.items.len > 0) try pieces.append(arena, .{ .lit = try lit.toOwnedSlice(arena) });
                    try pieces.append(arena, .stop);
                    return .{ .pieces = pieces.items };
                },
                '0'...'7' => {
                    var v: u32 = 0;
                    var n: usize = 0;
                    while (n < 3 and i < text.len and text[i] >= '0' and text[i] <= '7') : (n += 1) {
                        v = v * 8 + (text[i] - '0');
                        i += 1;
                    }
                    try lit.append(arena, @truncate(v));
                    continue;
                },
                else => {
                    ctx.warn("warning: unrecognized escape `\\{c}'", .{e});
                    try lit.append(arena, '\\');
                    try lit.append(arena, e);
                },
            }
            i += 1;
            continue;
        }
        if (c != '%') {
            try lit.append(arena, c);
            i += 1;
            continue;
        }
        // a directive
        const begin = i;
        i += 1;
        if (i < text.len and text[i] == '%') {
            try lit.append(arena, '%');
            i += 1;
            continue;
        }
        var d: Directive = .{ .kind = 0 };
        while (i < text.len) : (i += 1) switch (text[i]) {
            '-' => d.flags.minus = true,
            '+' => d.flags.plus = true,
            ' ' => d.flags.space = true,
            '#' => d.flags.hash = true,
            '0' => d.flags.zero = true,
            else => break,
        };
        while (i < text.len and std.ascii.isDigit(text[i])) : (i += 1) d.width = d.width *| 10 +| (text[i] - '0');
        if (i < text.len and text[i] == '.') {
            i += 1;
            var p: usize = 0;
            while (i < text.len and std.ascii.isDigit(text[i])) : (i += 1) p = p *| 10 +| (text[i] - '0');
            d.prec = p;
        }
        if (i >= text.len) {
            ctx.warn("error: % at end of format string", .{});
            return error.FormatSyntax;
        }
        d.kind = text[i];
        i += 1;
        if (d.kind == '%') {
            // `%5%` writes `%5`: the flags and the width are kept, the second `%` is not
            try lit.appendSlice(arena, text[begin .. i - 1]);
            continue;
        }
        switch (d.kind) {
            'F', 'Z', 'B' => {
                ctx.warn("-printf: %{c} is not implemented", .{d.kind});
                return error.BadFormat;
            },
            else => {},
        }
        if (std.mem.indexOfScalar(u8, known, d.kind) == null) {
            ctx.warn("warning: unrecognized format directive `%{c}'", .{d.kind});
            try lit.appendSlice(arena, text[begin..i]);
            continue;
        }
        if (d.kind == 'A' or d.kind == 'C' or d.kind == 'T') {
            if (i >= text.len) {
                ctx.warn("warning: unrecognized format directive `%{c}'", .{d.kind});
                try lit.appendSlice(arena, text[begin..i]);
                continue;
            }
            d.sub = text[i];
            i += 1;
        }
        if (lit.items.len > 0) try pieces.append(arena, .{ .lit = try lit.toOwnedSlice(arena) });
        try pieces.append(arena, .{ .dir = d });
    }
    if (lit.items.len > 0) try pieces.append(arena, .{ .lit = try lit.toOwnedSlice(arena) });
    return .{ .pieces = pieces.items };
}

// ---------------------------------------------------------------------
// times

const day_names = [7][]const u8{ "Sunday", "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday" };
const month_full = [12][]const u8{ "January", "February", "March", "April", "May", "June", "July", "August", "September", "October", "November", "December" };

fn isLeap(y: i64) bool {
    return (@mod(y, 4) == 0 and @mod(y, 100) != 0) or @mod(y, 400) == 0;
}

/// Day of the year, 0 for January 1st.
fn yearDay(c: fsx.Civil) u32 {
    const cum = [12]u32{ 0, 31, 59, 90, 120, 151, 181, 212, 243, 273, 304, 334 };
    var d = cum[c.month - 1] + c.day - 1;
    if (c.month > 2 and isLeap(c.year)) d += 1;
    return d;
}

fn isoWeeksIn(y: i64) u32 {
    const p = struct {
        fn f(yy: i64) i64 {
            return @mod(yy + @divFloor(yy, 4) - @divFloor(yy, 100) + @divFloor(yy, 400), 7);
        }
    }.f;
    return if (p(y) == 4 or p(y - 1) == 3) 53 else 52;
}

const IsoWeek = struct { year: i64, week: u32 };

fn isoWeek(c: fsx.Civil) IsoWeek {
    const wd: i64 = if (c.wday == 0) 7 else c.wday; // Monday = 1
    const yd: i64 = @as(i64, yearDay(c)) + 1;
    const w = @divFloor(yd - wd + 10, 7);
    if (w < 1) return .{ .year = c.year - 1, .week = isoWeeksIn(c.year - 1) };
    if (w > isoWeeksIn(c.year)) return .{ .year = c.year + 1, .week = 1 };
    return .{ .year = c.year, .week = @intCast(w) };
}

/// The fraction as GNU find writes it: nine digits and a 0.
fn frac(w: *Io.Writer, nsec: u32) !void {
    try w.print("{d:0>9}0", .{nsec});
}

/// One time directive's text (`letter` after %A, %C or %T); false when the
/// letter is not one.
fn timeText(w: *Io.Writer, ts: fsx.Ts, letter: u8, zi: tzinfo.Info) !bool {
    const c = fsx.civil(ts.sec + zi.offset);
    const year: u32 = @intCast(@max(c.year, 0));
    const h12: u32 = if (c.hour % 12 == 0) 12 else c.hour % 12;
    switch (letter) {
        '@' => {
            try w.print("{d}.", .{ts.sec});
            try frac(w, ts.nsec);
        },
        'a' => try w.writeAll(day_names[c.wday][0..3]),
        'A' => try w.writeAll(day_names[c.wday]),
        'b', 'h' => try w.writeAll(fsx.month_names[c.month - 1]),
        'B' => try w.writeAll(month_full[c.month - 1]),
        'c' => try w.print("{s} {s} {d: >2} {d:0>2}:{d:0>2}:{d:0>2} {d}", .{ day_names[c.wday][0..3], fsx.month_names[c.month - 1], c.day, c.hour, c.min, c.sec, year }),
        'C' => try w.print("{d:0>2}", .{year / 100}),
        'd' => try w.print("{d:0>2}", .{c.day}),
        'D', 'x' => try w.print("{d:0>2}/{d:0>2}/{d:0>2}", .{ c.month, c.day, year % 100 }),
        'e' => try w.print("{d: >2}", .{c.day}),
        'F' => try w.print("{d:0>4}-{d:0>2}-{d:0>2}", .{ year, c.month, c.day }),
        'g' => try w.print("{d:0>2}", .{@as(u32, @intCast(@max(isoWeek(c).year, 0))) % 100}),
        'G' => try w.print("{d}", .{isoWeek(c).year}),
        'H' => try w.print("{d:0>2}", .{c.hour}),
        'I' => try w.print("{d:0>2}", .{h12}),
        'j' => try w.print("{d:0>3}", .{yearDay(c) + 1}),
        'k' => try w.print("{d: >2}", .{c.hour}),
        'l' => try w.print("{d: >2}", .{h12}),
        'm' => try w.print("{d:0>2}", .{c.month}),
        'M' => try w.print("{d:0>2}", .{c.min}),
        'n' => try w.writeByte('\n'),
        'p' => try w.writeAll(if (c.hour < 12) "AM" else "PM"),
        'P' => try w.writeAll(if (c.hour < 12) "am" else "pm"),
        'r' => try w.print("{d:0>2}:{d:0>2}:{d:0>2} {s}", .{ h12, c.min, c.sec, if (c.hour < 12) "AM" else "PM" }),
        'R' => try w.print("{d:0>2}:{d:0>2}", .{ c.hour, c.min }),
        's' => try w.print("{d}", .{ts.sec}),
        'S' => {
            try w.print("{d:0>2}.", .{c.sec});
            try frac(w, ts.nsec);
        },
        't' => try w.writeByte('\t'),
        'T', 'X' => {
            try w.print("{d:0>2}:{d:0>2}:{d:0>2}.", .{ c.hour, c.min, c.sec });
            try frac(w, ts.nsec);
        },
        'u' => try w.print("{d}", .{if (c.wday == 0) @as(u8, 7) else c.wday}),
        'U' => try w.print("{d:0>2}", .{(yearDay(c) + 7 - c.wday) / 7}),
        'V' => try w.print("{d:0>2}", .{isoWeek(c).week}),
        'w' => try w.print("{d}", .{c.wday}),
        'W' => try w.print("{d:0>2}", .{(yearDay(c) + 7 - (@as(u32, c.wday) + 6) % 7) / 7}),
        'y' => try w.print("{d:0>2}", .{year % 100}),
        'Y' => try w.print("{d}", .{year}),
        'z' => {
            const off: u32 = @abs(zi.offset);
            try w.print("{c}{d:0>2}{d:0>2}", .{ @as(u8, if (zi.offset < 0) '-' else '+'), off / 3600, off % 3600 / 60 });
        },
        'Z' => try w.writeAll(zi.abbr),
        '+' => {
            try w.print("{d:0>4}-{d:0>2}-{d:0>2}+{d:0>2}:{d:0>2}:{d:0>2}.", .{ year, c.month, c.day, c.hour, c.min, c.sec });
            try frac(w, ts.nsec);
        },
        '%' => try w.writeByte('%'),
        else => return false,
    }
    return true;
}

/// ctime's style with the fraction: "Sun Dec 20 02:51:15.0918543130 2026".
fn ctimeText(w: *Io.Writer, ts: fsx.Ts, zi: tzinfo.Info) !void {
    const c = fsx.civil(ts.sec + zi.offset);
    try w.print("{s} {s} {d: >2} {d:0>2}:{d:0>2}:{d:0>2}.", .{ day_names[c.wday][0..3], fsx.month_names[c.month - 1], c.day, c.hour, c.min, c.sec });
    try frac(w, ts.nsec);
    try w.print(" {d}", .{c.year});
}

// ---------------------------------------------------------------------
// rendering

fn pad(w: *Io.Writer, text: []const u8, d: Directive) !void {
    var s = text;
    if (d.prec) |p| if (s.len > p) {
        s = s[0..p];
    };
    const n = if (d.width > s.len) d.width - s.len else 0;
    if (!d.flags.minus) try w.splatByteAll(' ', n);
    try w.writeAll(s);
    if (d.flags.minus) try w.splatByteAll(' ', n);
}

/// A number as GNU find prints most of them: as a string, so that only
/// the width, `-` and a precision (which cuts it) count.
fn plain(w: *Io.Writer, value: u64, d: Directive) !void {
    var buf: [24]u8 = undefined;
    try pad(w, std.fmt.bufPrint(&buf, "{d}", .{value}) catch unreachable, d);
}

fn number(w: *Io.Writer, value: u64, octal: bool, d: Directive) !void {
    var buf: [80]u8 = undefined;
    const digits = if (octal) std.fmt.bufPrint(&buf, "{o}", .{value}) catch unreachable else std.fmt.bufPrint(&buf, "{d}", .{value}) catch unreachable;
    var body: [100]u8 = undefined;
    var n: usize = 0;
    if (d.prec) |p| {
        if (p == 0 and value == 0) {
            // C prints nothing for a zero with precision 0
        } else {
            var zeros = if (p > digits.len) p - digits.len else 0;
            if (octal and d.flags.hash and zeros == 0 and digits[0] != '0') zeros = 1;
            if (zeros > body.len - digits.len) zeros = body.len - digits.len;
            @memset(body[0..zeros], '0');
            n = zeros;
            @memcpy(body[n .. n + digits.len], digits);
            n += digits.len;
        }
    } else {
        if (octal and d.flags.hash and digits[0] != '0') {
            body[0] = '0';
            n = 1;
        }
        @memcpy(body[n .. n + digits.len], digits);
        n += digits.len;
    }
    const sign: []const u8 = if (octal) "" else if (d.flags.plus) "+" else if (d.flags.space) " " else "";
    const total = sign.len + n;
    const fill = if (d.width > total) d.width - total else 0;
    if (d.flags.minus) {
        try w.writeAll(sign);
        try w.writeAll(body[0..n]);
        try w.splatByteAll(' ', fill);
    } else if (d.flags.zero and d.prec == null) {
        try w.writeAll(sign);
        try w.splatByteAll('0', fill);
        try w.writeAll(body[0..n]);
    } else {
        try w.splatByteAll(' ', fill);
        try w.writeAll(sign);
        try w.writeAll(body[0..n]);
    }
}

/// C's %g (six significant digits) of a non-negative number.
fn formatG(buf: []u8, v: f64) []const u8 {
    if (v == 0) return "0";
    var exp: i32 = 0;
    var x = v;
    while (x >= 10) : (x /= 10) exp += 1;
    while (x < 1) : (x *= 10) exp -= 1;
    if (exp < -4 or exp >= 6) {
        // exponent form: d.ddddde+XX
        var mant = std.fmt.bufPrint(buf, "{d:.5}", .{x}) catch return "0";
        var e = exp;
        if (std.mem.startsWith(u8, mant, "10")) {
            e += 1;
            mant = std.fmt.bufPrint(buf, "1.00000", .{}) catch return "0";
        }
        var m = mant.len;
        while (m > 0 and buf[m - 1] == '0') m -= 1;
        if (m > 0 and buf[m - 1] == '.') m -= 1;
        const sign: u8 = if (e < 0) '-' else '+';
        const ae: u32 = @intCast(if (e < 0) -e else e);
        const tail = std.fmt.bufPrint(buf[m..], "e{c}{d:0>2}", .{ sign, ae }) catch return "0";
        return buf[0 .. m + tail.len];
    }
    const decimals: usize = @intCast(@max(5 - exp, 0));
    var s = std.fmt.bufPrint(buf, "{[v]d:.[p]}", .{ .v = v, .p = decimals }) catch return "0";
    if (std.mem.indexOfScalar(u8, s, '.') != null) {
        var m = s.len;
        while (m > 0 and s[m - 1] == '0') m -= 1;
        if (m > 0 and s[m - 1] == '.') m -= 1;
        s = s[0..m];
    }
    return s;
}

fn typeChar(kind: Io.File.Kind) u8 {
    return switch (kind) {
        .directory => 'd',
        .file => 'f',
        .sym_link => 'l',
        .named_pipe => 'p',
        .unix_domain_socket => 's',
        .block_device => 'b',
        .character_device => 'c',
        else => 'U',
    };
}

fn followedType(e: *Entry) u8 {
    if (e.info.kind != .sym_link) return typeChar(e.info.kind);
    const t = fsx.stat(e.ctx.io, e.ctx.arena, e.ctx.cwd, e.path, true) catch |err| return switch (err) {
        error.FileNotFound => 'N',
        error.SymLinkLoop => 'L',
        else => '?',
    };
    return typeChar(t.kind);
}

fn linkTarget(e: *Entry) []const u8 {
    if (e.info.kind != .sym_link) return "";
    var buf: [std.Io.Dir.max_path_bytes]u8 = undefined;
    const n = e.ctx.cwd.readLink(e.ctx.io, e.path, &buf) catch return "";
    return e.ctx.arena.dupe(u8, buf[0..n]) catch "";
}

fn ownerText(e: *Entry, group: bool) []const u8 {
    const id = if (group) e.info.gid else e.info.uid;
    const nm = if (group) e.names.groupName(e.ctx, id) else e.names.user(e.ctx, id);
    return nm orelse std.fmt.allocPrint(e.ctx.arena, "{d}", .{id}) catch "";
}

/// The format's text for one file, written to `w`.
pub fn render(f: Format, w: *Io.Writer, e: *Entry) !void {
    const info = e.info;
    for (f.pieces) |piece| switch (piece) {
        .lit => |t| try w.writeAll(t),
        .stop => return,
        .dir => |d| switch (d.kind) {
            'p' => try pad(w, e.path, d),
            'f' => try pad(w, lastText(e.path), d),
            'h' => try pad(w, dirText(e.path), d),
            'P' => try pad(w, e.path[e.rel..], d),
            'H' => try pad(w, e.start, d),
            's' => try plain(w, info.size, d),
            'm' => try number(w, info.mode & 0o7777, true, d),
            'M' => try pad(w, &fsx.modeString(info.mode), d),
            'y' => try pad(w, &[1]u8{typeChar(info.kind)}, d),
            'Y' => try pad(w, &[1]u8{followedType(e)}, d),
            'd' => try number(w, e.depth, false, d),
            'l' => try pad(w, linkTarget(e), d),
            'u' => try pad(w, ownerText(e, false), d),
            'g' => try pad(w, ownerText(e, true), d),
            'U' => try plain(w, info.uid, d),
            'G' => try plain(w, info.gid, d),
            'k' => try plain(w, (info.blocks * 512 + 1023) / 1024, d),
            'b' => try plain(w, info.blocks, d),
            'n' => try plain(w, info.nlink, d),
            'i' => try plain(w, info.ino, d),
            'D' => try plain(w, info.dev, d),
            'S' => {
                var buf: [64]u8 = undefined;
                const v: f64 = if (info.size == 0) 1.0 else @as(f64, @floatFromInt(info.blocks)) * 512.0 / @as(f64, @floatFromInt(info.size));
                try pad(w, formatG(&buf, v), d);
            },
            't', 'a', 'c' => {
                var buf: [96]u8 = undefined;
                var fw: Io.Writer = .fixed(&buf);
                const when = switch (d.kind) {
                    't' => info.mtime,
                    'a' => info.atime,
                    else => info.ctime,
                };
                try ctimeText(&fw, when, e.zone.at(when.sec));
                try pad(w, fw.buffered(), d);
            },
            'A', 'C', 'T' => {
                var buf: [128]u8 = undefined;
                var fw: Io.Writer = .fixed(&buf);
                const ts = switch (d.kind) {
                    'A' => info.atime,
                    'C' => info.ctime,
                    else => info.mtime,
                };
                const ok = try timeText(&fw, ts, d.sub, e.zone.at(ts.sec));
                if (ok) try pad(w, fw.buffered(), d) else {
                    // GNU find prints an unknown time letter as "%" and the letter;
                    // a digit as the letter also makes the width of that digit
                    if (d.sub >= '1' and d.sub <= '9') try w.splatByteAll(' ', @as(usize, d.sub - '0') -| 2);
                    try w.writeByte('%');
                    try w.writeByte(d.sub);
                }
            },
            else => unreachable,
        },
    };
}

// ---------------------------------------------------------------------
// -ls

/// A name as -ls writes it: a space, a double quote and a backslash with a
/// backslash before, \n \t and the other C escapes, an octal \ooo for the
/// other control characters and the bytes above 127.
fn lsName(w: *Io.Writer, name: []const u8) !void {
    for (name) |c| switch (c) {
        '\\', '"', ' ' => {
            try w.writeByte('\\');
            try w.writeByte(c);
        },
        7 => try w.writeAll("\\a"),
        8 => try w.writeAll("\\b"),
        9 => try w.writeAll("\\t"),
        10 => try w.writeAll("\\n"),
        11 => try w.writeAll("\\v"),
        12 => try w.writeAll("\\f"),
        13 => try w.writeAll("\\r"),
        else => if (c < 0x20 or c >= 0x7f) try w.print("\\{o:0>3}", .{c}) else try w.writeByte(c),
    };
}

/// The widths of the columns of `-ls`: GNU find makes a column as wide as
/// the widest value it has written in the run (and never narrower than
/// these), and so does this.
pub const LsWidths = struct { inode: usize = 9, blocks: usize = 6, nlink: usize = 3, user: usize = 8, group: usize = 8, size: usize = 8 };

fn grow(width: *usize, text: []const u8) void {
    if (text.len > width.*) width.* = text.len;
}

fn padLeft(w: *Io.Writer, text: []const u8, width: usize) !void {
    try w.splatByteAll(' ', if (width > text.len) width - text.len else 0);
    try w.writeAll(text);
}

fn padRight(w: *Io.Writer, text: []const u8, width: usize) !void {
    try w.writeAll(text);
    try w.splatByteAll(' ', if (width > text.len) width - text.len else 0);
}

/// The `-ls` line: inode, 1K blocks, mode, links, owner, group, size (major,
/// minor for a device), time, path and a link's target.
pub fn writeLs(w: *Io.Writer, e: *Entry, now_sec: i64, widths: *LsWidths) !void {
    const info = e.info;
    var b1: [24]u8 = undefined;
    var b2: [24]u8 = undefined;
    var b3: [24]u8 = undefined;
    const ino = std.fmt.bufPrint(&b1, "{d}", .{info.ino}) catch "";
    const blocks = std.fmt.bufPrint(&b2, "{d}", .{(info.blocks * 512 + 1023) / 1024}) catch "";
    const nlink = std.fmt.bufPrint(&b3, "{d}", .{info.nlink}) catch "";
    const user = ownerText(e, false);
    const group = ownerText(e, true);
    var sz: [48]u8 = undefined;
    const device = info.kind == .character_device or info.kind == .block_device;
    const size_text = if (device)
        std.fmt.bufPrint(&sz, "{d: >3}, {d: >3}", .{ fsx.devMajor(info.rdev), fsx.devMinor(info.rdev) }) catch ""
    else
        std.fmt.bufPrint(&sz, "{d}", .{info.size}) catch "";
    grow(&widths.inode, ino);
    grow(&widths.blocks, blocks);
    grow(&widths.nlink, nlink);
    grow(&widths.user, user);
    grow(&widths.group, group);
    if (!device) grow(&widths.size, size_text);
    try padLeft(w, ino, widths.inode);
    try w.writeByte(' ');
    try padLeft(w, blocks, widths.blocks);
    try w.writeByte(' ');
    try w.writeAll(&fsx.modeString(info.mode));
    try w.writeByte(' ');
    try padLeft(w, nlink, widths.nlink);
    try w.writeByte(' ');
    try padRight(w, user, widths.user);
    try w.writeByte(' ');
    try padRight(w, group, widths.group);
    try w.writeByte(' ');
    try padLeft(w, size_text, if (device) 8 else widths.size);
    try w.writeByte(' ');
    const t = info.mtime;
    const c = fsx.civil(t.sec + e.zone.at(t.sec).offset);
    const recent = t.sec <= now_sec and t.sec > now_sec - 15778476;
    if (recent) {
        try w.print("{s} {d: >2} {d:0>2}:{d:0>2}", .{ fsx.month_names[c.month - 1], c.day, c.hour, c.min });
    } else {
        try w.print("{s} {d: >2}  {d}", .{ fsx.month_names[c.month - 1], c.day, c.year });
    }
    try w.writeByte(' ');
    try lsName(w, e.path);
    if (info.kind == .sym_link) {
        try w.writeAll(" -> ");
        try lsName(w, linkTarget(e));
    }
    try w.writeByte('\n');
}

// ---------------------------------------------------------------------
// tests

const testing = std.testing;

fn testEntry(ctx: *applet.Ctx, names: *fsx.Names, path: []const u8, info: fsx.Info) Entry {
    return .{ .ctx = ctx, .names = names, .path = path, .name = baseName(path), .start = "top", .rel = 4, .depth = 2, .info = info };
}

const TestCtx = struct {
    arena_state: std.heap.ArenaAllocator,
    env: std.process.Environ.Map,
    in: Io.Reader,
    out: Io.Writer.Allocating,
    err: Io.Writer.Allocating,
    ctx: applet.Ctx,
    names: fsx.Names = .{},

    fn init(t: *TestCtx, dir: Io.Dir) void {
        t.arena_state = .init(testing.allocator);
        const a = t.arena_state.allocator();
        t.env = .init(a);
        t.in = .fixed("");
        t.out = .init(a);
        t.err = .init(a);
        t.names = .{};
        t.ctx = .{ .io = testing.io, .arena = a, .env = &t.env, .name = "find", .in = &t.in, .out = &t.out.writer, .err = &t.err.writer, .cwd = dir };
    }
    fn deinit(t: *TestCtx) void {
        t.arena_state.deinit();
    }
};

fn rendered(t: *TestCtx, text: []const u8, e: *Entry) ![]const u8 {
    const f = try compile(&t.ctx, text);
    var out: Io.Writer.Allocating = .init(t.ctx.arena);
    try render(f, &out.writer, e);
    return out.written();
}

test "path pieces: name, last text, directory text" {
    try testing.expectEqualStrings("x", baseName("a/b/x"));
    try testing.expectEqualStrings("e", baseName("e//"));
    try testing.expectEqualStrings("/", baseName("/"));
    try testing.expectEqualStrings(".", baseName("."));
    try testing.expectEqualStrings("e/", lastText("../d/e//"));
    try testing.expectEqualStrings("f", lastText("e//f"));
    try testing.expectEqualStrings("/", lastText("/"));
    try testing.expectEqualStrings("/", lastText("///"));
    try testing.expectEqualStrings("/", baseName("//"));
    try testing.expectEqualStrings("../d", dirText("../d/e/"));
    try testing.expectEqualStrings("e", dirText("e/"));
    try testing.expectEqualStrings("e/", dirText("e//"));
    try testing.expectEqualStrings(".", dirText("ee/"));
    try testing.expectEqualStrings(".", dirText("../"));
    try testing.expectEqualStrings(".", dirText("..//"));
    try testing.expectEqualStrings("./", dirText(".//"));
    try testing.expectEqualStrings("//", dirText("///"));
    try testing.expectEqualStrings("a", dirText("a/b//"));
    try testing.expectEqualStrings(".", dirText("e"));
    try testing.expectEqualStrings(".", dirText("./"));
    try testing.expectEqualStrings("", dirText("/bin"));
    try testing.expectEqualStrings("", dirText("/"));
    try testing.expectEqualStrings("e/", dirText("e//f"));
}

test "format: escapes, widths, flags, unknown directives" {
    var t: TestCtx = undefined;
    t.init(Io.Dir.cwd());
    defer t.deinit();
    const info: fsx.Info = .{ .mode = fsx.S_IFREG | 0o4755, .size = 1234, .blocks = 8, .nlink = 3, .ino = 77, .uid = 4242, .gid = 4343, .kind = .file, .mtime = .{ .sec = 1709212455, .nsec = 123456789 } };
    var e = testEntry(&t.ctx, &t.names, "top/e/f.txt", info);
    try testing.expectEqualStrings("top/e/f.txt|f.txt|top/e|e/f.txt|top", try rendered(&t, "%p|%f|%h|%P|%H", &e));
    try testing.expectEqualStrings("1234 4755 -rwsr-xr-x f 2 3 77 4 8", try rendered(&t, "%s %m %M %y %d %n %i %k %b", &e));
    try testing.expectEqualStrings("[  1234|1234  |   1234|04755|  4755]", try rendered(&t, "[%6s|%-6s|%07s|%#m|%6m]", &e));
    try testing.expectEqualStrings("[00002|+2|002|    2|2    ]", try rendered(&t, "[%05d|%+d|%.3d|%5d|%-5d]", &e));
    try testing.expectEqualStrings("[04755|4755|004755|  04755]", try rendered(&t, "[%05m|%+m|%.6m|%#7m]", &e));
    try testing.expectEqualStrings("[to|    top]", try rendered(&t, "[%.2H|%7H]", &e));
    try testing.expectEqualStrings("a\tb\\c\x07\x41 %", try rendered(&t, "a\\tb\\\\c\\a\\101 %%", &e));
    try testing.expectEqualStrings("x", try rendered(&t, "x\\cy%p", &e));
    try testing.expectEqualStrings("%z \\q", try rendered(&t, "%z \\q", &e));
    try testing.expect(t.err.written().len > 0);
    try testing.expectEqualStrings("4242:4343", try rendered(&t, "%U:%G", &e));
    try testing.expectError(error.BadFormat, compile(&t.ctx, "%F"));
    try testing.expectError(error.BadFormat, compile(&t.ctx, "%B@"));
}

test "format: times" {
    var t: TestCtx = undefined;
    t.init(Io.Dir.cwd());
    defer t.deinit();
    // 2024-02-29 13:14:15.123456789 UTC, a Thursday
    const ts: fsx.Ts = .{ .sec = 1709212455, .nsec = 123456789 };
    const info: fsx.Info = .{ .kind = .file, .mtime = ts, .atime = .{ .sec = 0, .nsec = 5 }, .ctime = ts };
    var e = testEntry(&t.ctx, &t.names, "f", info);
    try testing.expectEqualStrings("Thu Feb 29 13:14:15.1234567890 2024", try rendered(&t, "%t", &e));
    try testing.expectEqualStrings("Thu Jan  1 00:00:00.0000000050 1970", try rendered(&t, "%a", &e));
    try testing.expectEqualStrings("1709212455.1234567890 1709212455", try rendered(&t, "%T@ %Ts", &e));
    try testing.expectEqualStrings("2024-02-29 13:14 15.1234567890", try rendered(&t, "%TY-%Tm-%Td %TH:%TM %TS", &e));
    try testing.expectEqualStrings("Thu Thursday Feb February Thu Feb 29 13:14:15 2024", try rendered(&t, "%Ta %TA %Tb %TB %Tc", &e));
    try testing.expectEqualStrings("060 29 13  1 24 UTC PM 4 4", try rendered(&t, "%Tj %Te %Tk %Tl %Ty %TZ %Tp %Tu %Tw", &e));
    try testing.expectEqualStrings("08 09 09 2024 24 20", try rendered(&t, "%TU %TW %TV %TG %Tg %TC", &e));
    try testing.expectEqualStrings("02/29/24 01:14:15 PM 13:14:15.1234567890 2024-02-29+13:14:15.1234567890", try rendered(&t, "%TD %Tr %TT %T+", &e));
    try testing.expectEqualStrings("%q %|", try rendered(&t, "%Tq %T|", &e));
    // ISO weeks at the year's edges: 2021-01-03 is week 53 of 2020, 2018-12-31 is week 1 of 2019
    try testing.expectEqual(IsoWeek{ .year = 2020, .week = 53 }, isoWeek(fsx.civil(1609632000)));
    try testing.expectEqual(IsoWeek{ .year = 2019, .week = 1 }, isoWeek(fsx.civil(1546214400)));
}

test "formatG" {
    var buf: [64]u8 = undefined;
    try testing.expectEqualStrings("819.2", formatG(&buf, 4096.0 / 5.0));
    try testing.expectEqualStrings("585.143", formatG(&buf, 4096.0 / 7.0));
    try testing.expectEqualStrings("1", formatG(&buf, 1.0));
    try testing.expectEqualStrings("0", formatG(&buf, 0));
    try testing.expectEqualStrings("0.5", formatG(&buf, 0.5));
    try testing.expectEqualStrings("4096", formatG(&buf, 4096));
    try testing.expectEqualStrings("1e+06", formatG(&buf, 1e6));
    try testing.expectEqualStrings("123457", formatG(&buf, 123456.7));
}

test "ls line" {
    var t: TestCtx = undefined;
    t.init(Io.Dir.cwd());
    defer t.deinit();
    const old: fsx.Info = .{ .kind = .file, .mode = fsx.S_IFREG | 0o754, .size = 5, .blocks = 8, .nlink = 1, .ino = 296114222, .uid = 4242, .gid = 4343, .mtime = .{ .sec = 1709212455 } };
    var e = testEntry(&t.ctx, &t.names, "d/e/f.txt", old);
    var out: Io.Writer.Allocating = .init(t.ctx.arena);
    // today is 2026-12-20: the file is older than six months
    var width: LsWidths = .{};
    try writeLs(&out.writer, &e, 1797735075, &width);
    try testing.expect(std.mem.indexOf(u8, out.written(), "296114222      4 -rwxr-xr-- ") == 0);
    try testing.expect(std.mem.endsWith(u8, out.written(), "        5 Feb 29  2024 d/e/f.txt\n"));
    var out2: Io.Writer.Allocating = .init(t.ctx.arena);
    var recent = old;
    recent.mtime = .{ .sec = 1797735075 - 3600 };
    e.info = recent;
    try writeLs(&out2.writer, &e, 1797735075, &width);
    try testing.expect(std.mem.endsWith(u8, out2.written(), " Dec 20 01:51 d/e/f.txt\n"));
    // a wider size widens the column for the lines after it
    var out4: Io.Writer.Allocating = .init(t.ctx.arena);
    var big = old;
    big.size = 123456789012;
    e.info = big;
    var width2: LsWidths = .{};
    try writeLs(&out4.writer, &e, 1797735075, &width2);
    try testing.expectEqual(@as(usize, 12), width2.size);
    e.info = old;
    out4.clearRetainingCapacity();
    try writeLs(&out4.writer, &e, 1797735075, &width2);
    try testing.expect(std.mem.indexOf(u8, out4.written(), "            5 Feb 29  2024 ") != null);
    var out3: Io.Writer.Allocating = .init(t.ctx.arena);
    e.path = "a b\"c\\d\te\nf\x01\xc3\xa9'";
    try writeLs(&out3.writer, &e, 1797735075, &width);
    try testing.expect(std.mem.endsWith(u8, out3.written(), " a\\ b\\\"c\\\\d\\te\\nf\\001\\303\\251'\n"));
}
