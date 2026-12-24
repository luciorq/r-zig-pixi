//! touch: change a file's times, making it first when it is not there
//! (POSIX.1-2024 touch).
//!
//! Options: -a (the access time only), -m (the modification time only;
//! both without -a and -m), -c (do not make a missing file; no error),
//! -h (a symbolic link itself, not what it points to; unix only), -f
//! (accepted and ignored), -r FILE (the times of FILE), -d STRING and -t
//! STAMP (the time given); long forms --no-create --no-dereference
//! --reference=FILE --date=STRING. Without a time the current time is
//! used. Giving -t together with -d or -r is status 1 ("cannot specify
//! times from more than one source"), as GNU's; -r with -d is not
//! implemented (GNU reads -d as an offset from FILE's time) and is status
//! 2. --time=WORD takes atime, access, use (as -a) and mtime, modify (as
//! -m). Any other option is status 2.
//!
//! STAMP is `[[CC]YY]MMDDhhmm[.SS]` (POSIX; two-digit years 69-99 are 19xx,
//! 00-68 are 20xx; no year is the current one). STRING is: `@SECONDS`
//! (an optional `.` or `,` fraction, a minus sign allowed), `now`,
//! `today`, `yesterday`, `tomorrow` (24 hours apart), or a date `YYYY-MM-DD`,
//! `YYYY/MM/DD` (month and day of one or two digits) or `YYYYMMDD`,
//! optionally followed by a blank or `T` and a time `hh[:mm[:ss[.fraction]]]`
//! (for `YYYYMMDD` also `hhmm` and `hhmmss`), then optionally a zone: `Z`,
//! `UTC`, `GMT`, `+hh`, `+hhmm`, `+hh:mm` (and `-`); a time alone (`hh:mm`)
//! is today's date. Nothing else of GNU's date language is understood (no
//! month names, no `1 day ago`): that is status 1, "invalid date format".
//!
//! Local time is UTC: std has no time zone data. The one place this
//! shows is a date without a zone, which GNU reads in the machine's zone.
//!
//! The operand `-` means standard output as in GNU's touch and is skipped
//! (a context has no handle to set times on; `./-` names a file called `-`). Windows: the times are set through a handle opened
//! for writing attributes only (fsmode.setTimes), so a directory and a
//! read-only file can be touched; -h is ignored.
//!
//! Windows, MSYS2's `.exe` rule (fsmode.exeFile, one function for every applet): `touch prog` (and `-r
//!   prog`) is `prog.exe` when nothing is called `prog`; nothing new is made then. Linux and macOS: `prog`
//!   is never `prog.exe`.
const std = @import("std");
const Io = std.Io;
const applet = @import("applet.zig");
const opts = @import("opts.zig");
const fsmode = @import("fsmode.zig");

const ns_per_s: i96 = 1_000_000_000;

const longs = [_]opts.Long{
    .{ .name = "no-create", .short = 'c' },
    .{ .name = "no-dereference", .short = 'h' },
    .{ .name = "reference", .arg = true, .short = 'r' },
    .{ .name = "date", .arg = true, .short = 'd' },
    .{ .name = "time", .arg = true },
};

pub const DateError = error{InvalidDate};

fn daysFromCivil(y: i64, m: i64, d: i64) i64 {
    const yy = if (m <= 2) y - 1 else y;
    const era = @divFloor(yy, 400);
    const yoe = yy - era * 400;
    const mp = @mod(m + 9, 12);
    const doy = @divFloor(153 * mp + 2, 5) + d - 1;
    const doe = yoe * 365 + @divFloor(yoe, 4) - @divFloor(yoe, 100) + doy;
    return era * 146097 + doe - 719468;
}

fn daysInMonth(y: i64, m: i64) i64 {
    return switch (m) {
        1, 3, 5, 7, 8, 10, 12 => 31,
        4, 6, 9, 11 => 30,
        else => if (@mod(y, 4) == 0 and (@mod(y, 100) != 0 or @mod(y, 400) == 0)) 29 else 28,
    };
}

/// A civil date and time (UTC) as nanoseconds since the epoch; null when
/// a field is out of range. `sec` may be 60 (it rolls into the next minute).
fn civil(y: i64, mo: i64, d: i64, h: i64, mi: i64, sec: i64, frac_ns: i64) ?i96 {
    if (mo < 1 or mo > 12 or d < 1 or d > daysInMonth(y, mo)) return null;
    if (h < 0 or h > 23 or mi < 0 or mi > 59 or sec < 0 or sec > 60) return null;
    const days = daysFromCivil(y, mo, d);
    const secs: i96 = @as(i96, days) * 86400 + h * 3600 + mi * 60 + sec;
    return secs * ns_per_s + frac_ns;
}

const Scan = struct {
    s: []const u8,
    i: usize = 0,

    fn eof(p: *const Scan) bool {
        return p.i >= p.s.len;
    }
    fn peek(p: *const Scan) u8 {
        return if (p.i < p.s.len) p.s[p.i] else 0;
    }
    fn eat(p: *Scan, c: u8) bool {
        if (p.peek() == c and !p.eof()) {
            p.i += 1;
            return true;
        }
        return false;
    }
    /// 1..max_digits digits as a number, with how many there were.
    fn number(p: *Scan, min_digits: usize, max_digits: usize) ?struct { v: i64, n: usize } {
        var v: i64 = 0;
        var n: usize = 0;
        while (n < max_digits and p.i < p.s.len and std.ascii.isDigit(p.s[p.i])) : (n += 1) {
            v = v * 10 + (p.s[p.i] - '0');
            p.i += 1;
        }
        if (n < min_digits) return null;
        return .{ .v = v, .n = n };
    }
    fn blanks(p: *Scan) void {
        while (p.i < p.s.len and (p.s[p.i] == ' ' or p.s[p.i] == '\t')) p.i += 1;
    }
};

/// The fraction after a `.` or `,` as nanoseconds (digits past the ninth are dropped).
fn fraction(p: *Scan) ?i64 {
    var ns: i64 = 0;
    var n: usize = 0;
    if (!(p.peek() >= '0' and p.peek() <= '9')) return null;
    while (p.i < p.s.len and std.ascii.isDigit(p.s[p.i])) : (p.i += 1) {
        if (n < 9) {
            ns = ns * 10 + (p.s[p.i] - '0');
            n += 1;
        }
    }
    while (n < 9) : (n += 1) ns *= 10;
    return ns;
}

/// A zone at the end: Z, UTC, GMT, +hh, +hhmm, +hh:mm; the seconds east of UTC.
fn zone(p: *Scan) DateError!i64 {
    p.blanks();
    if (p.eof()) return 0;
    const c = p.peek();
    if (c == 'Z' or c == 'z') {
        p.i += 1;
    } else if (p.i + 3 <= p.s.len and (std.ascii.eqlIgnoreCase(p.s[p.i .. p.i + 3], "utc") or std.ascii.eqlIgnoreCase(p.s[p.i .. p.i + 3], "gmt"))) {
        p.i += 3;
    } else if (c == '+' or c == '-') {
        p.i += 1;
        const hh = p.number(1, 2) orelse return error.InvalidDate;
        var mm: i64 = 0;
        if (p.eat(':')) {
            mm = (p.number(2, 2) orelse return error.InvalidDate).v;
        } else if (hh.n == 2) {
            if (p.number(2, 2)) |m| mm = m.v;
        }
        if (hh.v > 23 or mm > 59) return error.InvalidDate;
        const east = hh.v * 3600 + mm * 60;
        if (!p.eof()) return error.InvalidDate;
        return if (c == '-') -east else east;
    }
    p.blanks();
    if (!p.eof()) return error.InvalidDate;
    return 0;
}

/// `text` as nanoseconds since the epoch; `now_ns` is the current time
/// (for `now`, and the date of a time alone). See the header for the forms.
pub fn parseDate(text: []const u8, now_ns: i96) DateError!i96 {
    var p: Scan = .{ .s = std.mem.trim(u8, text, " \t") };
    if (p.s.len == 0) return error.InvalidDate;
    if (p.peek() == '@') {
        p.i += 1;
        const neg = p.eat('-');
        const secs = p.number(1, 18) orelse return error.InvalidDate;
        var frac: i64 = 0;
        if (p.eat('.') or p.eat(',')) frac = fraction(&p) orelse return error.InvalidDate;
        if (!p.eof()) return error.InvalidDate;
        const base: i96 = @as(i96, secs.v) * ns_per_s;
        return if (neg) -(base + frac) else base + frac;
    }
    if (std.ascii.eqlIgnoreCase(p.s, "now") or std.ascii.eqlIgnoreCase(p.s, "today")) return now_ns;
    if (std.ascii.eqlIgnoreCase(p.s, "yesterday")) return now_ns - 86400 * ns_per_s;
    if (std.ascii.eqlIgnoreCase(p.s, "tomorrow")) return now_ns + 86400 * ns_per_s;

    var y: i64 = undefined;
    var mo: i64 = undefined;
    var d: i64 = undefined;
    var compact = false;
    const now_days: i64 = @intCast(@divFloor(now_ns, 86400 * ns_per_s));
    const start = p.i;
    const first = p.number(1, 8) orelse return error.InvalidDate;
    if (p.peek() == ':') {
        // a time alone: today's date
        p.i = start;
        const civ = civilFromDays(now_days);
        y = civ[0];
        mo = civ[1];
        d = civ[2];
    } else if (first.n == 8 and p.peek() != '-' and p.peek() != '/') {
        compact = true;
        y = @divTrunc(first.v, 10000);
        mo = @mod(@divTrunc(first.v, 100), 100);
        d = @mod(first.v, 100);
    } else if (first.n == 4 and (p.peek() == '-' or p.peek() == '/')) {
        const sep = p.peek();
        p.i += 1;
        y = first.v;
        mo = (p.number(1, 2) orelse return error.InvalidDate).v;
        if (!p.eat(sep)) return error.InvalidDate;
        d = (p.number(1, 2) orelse return error.InvalidDate).v;
    } else return error.InvalidDate;

    var h: i64 = 0;
    var mi: i64 = 0;
    var sec: i64 = 0;
    var frac: i64 = 0;
    const date_end = p.i;
    p.blanks();
    const had_blank = p.i != date_end;
    const has_t = (p.peek() == 'T' or p.peek() == 't') and p.i == date_end;
    if (has_t) p.i += 1;
    const time_start = p.i;
    if (p.s.len > p.i and std.ascii.isDigit(p.peek())) {
        const hh = p.number(1, 6) orelse return error.InvalidDate;
        if (p.eat(':')) {
            if (hh.n > 2) return error.InvalidDate;
            h = hh.v;
            mi = (p.number(1, 2) orelse return error.InvalidDate).v;
            if (p.eat(':')) {
                sec = (p.number(1, 2) orelse return error.InvalidDate).v;
                if (p.eat('.') or p.eat(',')) frac = fraction(&p) orelse return error.InvalidDate;
            }
        } else if (compact and had_blank and (hh.n == 4 or hh.n == 6)) {
            // hhmm or hhmmss
            const v = hh.v;
            if (hh.n == 4) {
                h = @divTrunc(v, 100);
                mi = @mod(v, 100);
            } else {
                h = @divTrunc(v, 10000);
                mi = @mod(@divTrunc(v, 100), 100);
                sec = @mod(v, 100);
            }
        } else if (hh.n <= 2 and (had_blank or has_t)) {
            h = hh.v;
        } else return error.InvalidDate;
    } else if (has_t or (p.i > time_start)) {
        return error.InvalidDate;
    }
    const east = try zone(&p);
    const ns = civil(y, mo, d, h, mi, sec, frac) orelse return error.InvalidDate;
    return ns - east * ns_per_s;
}

fn civilFromDays(z0: i64) [3]i64 {
    const z = z0 + 719468;
    const era = @divFloor(z, 146097);
    const doe = z - era * 146097;
    const yoe = @divFloor(doe - @divFloor(doe, 1460) + @divFloor(doe, 36524) - @divFloor(doe, 146096), 365);
    const y = yoe + era * 400;
    const doy = doe - (365 * yoe + @divFloor(yoe, 4) - @divFloor(yoe, 100));
    const mp = @divFloor(5 * doy + 2, 153);
    const d = doy - @divFloor(153 * mp + 2, 5) + 1;
    const m = if (mp < 10) mp + 3 else mp - 9;
    return .{ if (m <= 2) y + 1 else y, m, d };
}

/// POSIX's `[[CC]YY]MMDDhhmm[.SS]` as nanoseconds since the epoch.
pub fn parseStamp(text: []const u8, now_ns: i96) DateError!i96 {
    var main = text;
    var sec: i64 = 0;
    if (std.mem.indexOfScalar(u8, text, '.')) |dot| {
        main = text[0..dot];
        const ss = text[dot + 1 ..];
        if (ss.len != 2 or !std.ascii.isDigit(ss[0]) or !std.ascii.isDigit(ss[1])) return error.InvalidDate;
        sec = (ss[0] - '0') * 10 + (ss[1] - '0');
    }
    for (main) |c| if (!std.ascii.isDigit(c)) return error.InvalidDate;
    const n = main.len;
    if (n != 8 and n != 10 and n != 12) return error.InvalidDate;
    const num = struct {
        fn f(s: []const u8) i64 {
            return std.fmt.parseInt(i64, s, 10) catch 0;
        }
    }.f;
    var y: i64 = undefined;
    var rest: []const u8 = undefined;
    if (n == 12) {
        y = num(main[0..4]);
        rest = main[4..];
    } else if (n == 10) {
        const yy = num(main[0..2]);
        y = if (yy >= 69) 1900 + yy else 2000 + yy;
        rest = main[2..];
    } else {
        y = civilFromDays(@intCast(@divFloor(now_ns, 86400 * ns_per_s)))[0];
        rest = main;
    }
    return civil(y, num(rest[0..2]), num(rest[2..4]), num(rest[4..6]), num(rest[6..8]), sec, 0) orelse error.InvalidDate;
}

fn timestamp(ns: i96) Io.Timestamp {
    return .{ .nanoseconds = ns };
}

pub fn run(ctx: *applet.Ctx, args: []const []const u8) anyerror!u8 {
    var p: opts.Parser = .{ .args = args, .shorts = "acfhmr:d:t:", .longs = &longs, .permute = true };
    var only_a = false;
    var only_m = false;
    var no_create = false;
    var no_follow = false;
    var ref: ?[]const u8 = null;
    var date: ?[]const u8 = null;
    var stamp: ?[]const u8 = null;
    while (p.next(ctx.arena) catch |e| return p.report(ctx, e)) |o| switch (o.short) {
        'a' => only_a = true,
        'm' => only_m = true,
        'c' => no_create = true,
        'f' => {},
        'h' => no_follow = true,
        'r' => ref = o.arg.?,
        'd' => date = o.arg.?,
        't' => stamp = o.arg.?,
        0 => {
            // --time=WORD: atime, access, use are -a; mtime, modify are -m
            const w = o.arg.?;
            if (std.mem.eql(u8, w, "atime") or std.mem.eql(u8, w, "access") or std.mem.eql(u8, w, "use")) {
                only_a = true;
            } else if (std.mem.eql(u8, w, "mtime") or std.mem.eql(u8, w, "modify")) {
                only_m = true;
            } else return ctx.usage("invalid argument '{s}' for '--time'", .{w});
        },
        else => unreachable,
    };
    const operands = p.rest();
    if (operands.len == 0) return ctx.usage("missing file operand", .{});
    if (stamp != null and (date != null or ref != null)) return ctx.fail("cannot specify times from more than one source", .{});
    if (ref != null and date != null) return ctx.usage("-r together with -d is not implemented", .{});

    const now = Io.Timestamp.now(ctx.io, .real);
    var given: ?Io.Timestamp = null;
    var given_atime: ?Io.Timestamp = null;
    if (date) |t| {
        given = timestamp(parseDate(t, now.nanoseconds) catch return ctx.fail("invalid date format '{s}'", .{t}));
    } else if (stamp) |t| {
        given = timestamp(parseStamp(t, now.nanoseconds) catch return ctx.fail("invalid date format '{s}'", .{t}));
    } else if (ref) |r| {
        const st = ctx.cwd.statFile(ctx.io, ctx.exe(r), .{ .follow_symlinks = !no_follow }) catch |e|
            return ctx.fail("failed to get attributes of '{s}': {s}", .{ r, applet.errText(e) });
        given = st.mtime;
        given_atime = st.atime orelse st.mtime;
    }
    if (given_atime == null) given_atime = given;

    const change_a = only_a or !only_m;
    const change_m = only_m or !only_a;
    const at: Io.File.SetTimestamp = if (!change_a) .unchanged else if (given_atime) |t| .{ .new = t } else .now;
    const mt: Io.File.SetTimestamp = if (!change_m) .unchanged else if (given) |t| .{ .new = t } else .now;

    var status: u8 = 0;
    for (operands) |operand| {
        // GNU: `-` is standard output, whose times a context has no handle for
        if (std.mem.eql(u8, operand, "-")) continue;
        const path = ctx.exe(operand); // Windows: `touch prog` is `prog.exe` when that is all there is
        const exists = if (path.len == 0) false else if (ctx.cwd.statFile(ctx.io, path, .{ .follow_symlinks = !no_follow })) |_| true else |e| switch (e) {
            error.FileNotFound => false,
            else => {
                ctx.warn("cannot touch '{s}': {s}", .{ path, applet.errText(e) });
                status = 1;
                continue;
            },
        };
        if (!exists) {
            if (no_create) continue;
            const f = ctx.cwd.createFile(ctx.io, path, .{ .truncate = false }) catch |e| {
                ctx.warn("cannot touch '{s}': {s}", .{ path, applet.errText(if (e == error.BadPathName) error.FileNotFound else e) });
                status = 1;
                continue;
            };
            f.close(ctx.io);
        }
        fsmode.setTimes(ctx, path, at, mt, !no_follow) catch |e| {
            ctx.warn("cannot touch '{s}': {s}", .{ path, applet.errText(e) });
            status = 1;
        };
    }
    return status;
}

test "touch's cases" {
    try @import("casetest.zig").run(@embedFile("testdata/touch.cases"), &run);
}

const testing = std.testing;
const fstest = @import("fstest.zig");
const builtin = @import("builtin");

fn wholeSecs(ns: i96) i64 {
    return @intCast(@divFloor(ns, ns_per_s));
}

test "-d: the forms (values as GNU date reads them in UTC)" {
    const now: i96 = 1797729314 * ns_per_s + 614633001;
    const v = [_]struct { text: []const u8, want_s: i64, want_ns: i64 = 0 }{
        .{ .text = "2024-03-05", .want_s = 1709596800 },
        .{ .text = "2024-03-05 10:20", .want_s = 1709634000 },
        .{ .text = "2024-03-05 10:20:30", .want_s = 1709634030 },
        .{ .text = "2024-03-05T10:20:30", .want_s = 1709634030 },
        .{ .text = "2024-03-05t10:20:30", .want_s = 1709634030 },
        .{ .text = "2024-03-05T10:20:30Z", .want_s = 1709634030 },
        .{ .text = "2024-03-05 10:20:30.123456789", .want_s = 1709634030, .want_ns = 123456789 },
        .{ .text = "2024-03-05 10:20:30,5", .want_s = 1709634030, .want_ns = 500000000 },
        .{ .text = "2024-03-05 10:20:30.5Z", .want_s = 1709634030, .want_ns = 500000000 },
        .{ .text = "2024-03-05T10:20:30+02:00", .want_s = 1709626830 },
        .{ .text = "2024-03-05 10:20:30 +0530", .want_s = 1709614230 },
        .{ .text = "2024-03-05 10:20:30 UTC", .want_s = 1709634030 },
        .{ .text = "2024-03-05 10:20:30 -03", .want_s = 1709644830 },
        .{ .text = "@1700000000", .want_s = 1700000000 },
        .{ .text = "@1700000000.5", .want_s = 1700000000, .want_ns = 500000000 },
        .{ .text = "@-5", .want_s = -5 },
        .{ .text = "@0", .want_s = 0 },
        .{ .text = "20240305", .want_s = 1709596800 },
        .{ .text = "20240305 1020", .want_s = 1709634000 },
        .{ .text = "20240305 102030", .want_s = 1709634030 },
        .{ .text = "2024-3-5", .want_s = 1709596800 },
        .{ .text = "2024/03/05", .want_s = 1709596800 },
        .{ .text = "2024-03-05Z", .want_s = 1709596800 },
        .{ .text = "1999-12-31T23:59:59", .want_s = 946684799 },
        .{ .text = "1970-01-01", .want_s = 0 },
        .{ .text = "1969-12-31 23:59:59", .want_s = -1 },
        .{ .text = "2100-01-01", .want_s = 4102444800 },
        .{ .text = "0000-01-01", .want_s = -62167219200 },
        .{ .text = "2024-03-05 10", .want_s = 1709632800 },
        .{ .text = "2000-02-29", .want_s = 951782400 },
        .{ .text = "  2024-03-05  ", .want_s = 1709596800 },
        .{ .text = "10:20", .want_s = 1797762000 },
    };
    for (v) |c| {
        const got = parseDate(c.text, now) catch |e| {
            std.debug.print("date '{s}': {t}\n", .{ c.text, e });
            return e;
        };
        testing.expectEqual(c.want_s, wholeSecs(got)) catch |e| {
            std.debug.print("date '{s}'\n", .{c.text});
            return e;
        };
        testing.expectEqual(@as(i96, c.want_ns), got - @as(i96, c.want_s) * ns_per_s) catch |e| {
            std.debug.print("date '{s}' fraction\n", .{c.text});
            return e;
        };
    }
    try testing.expectEqual(now, try parseDate("now", now));
    try testing.expectEqual(now - 86400 * ns_per_s, try parseDate("yesterday", now));
    try testing.expectEqual(now + 86400 * ns_per_s, try parseDate("tomorrow", now));
}

test "-d: what is not a date" {
    for ([_][]const u8{ "", "  ", "@", "@abc", "2024-03-05 24:00", "2024-02-30", "2024-13-01", "2024-00-10", "2024-03-05 10:20:61", "2024-03-05 10:60", "Mar 5 2024", "5 Mar 2024", "03/05/2024", "abc", "2024-03", "2024-03-05 10:20 foo", "2024-03-05T", "2024-03-05 10:20:30 +25", "20240230", "2023-02-29" }) |t| {
        testing.expectError(error.InvalidDate, parseDate(t, 0)) catch |e| {
            std.debug.print("'{s}' was taken as a date\n", .{t});
            return e;
        };
    }
}

test "-t: the stamp forms" {
    const now: i96 = 1797729314 * ns_per_s;
    const v = [_]struct { text: []const u8, want_s: i64 }{
        .{ .text = "202403051020.30", .want_s = 1709634030 },
        .{ .text = "202403051020", .want_s = 1709634000 },
        .{ .text = "2403051020", .want_s = 1709634000 },
        .{ .text = "2403051020.30", .want_s = 1709634030 },
        .{ .text = "0305102030", .want_s = 1052598600 },
        .{ .text = "9912312359", .want_s = 946684740 },
        .{ .text = "6912312359", .want_s = -60 },
        .{ .text = "6812312359", .want_s = 3124223940 },
        .{ .text = "7001010000", .want_s = 0 },
        .{ .text = "202403052359.60", .want_s = 1709683200 },
        .{ .text = "200002291020", .want_s = 951819600 },
        .{ .text = "190001010000", .want_s = -2208988800 },
        .{ .text = "03051020", .want_s = 1772706000 },
    };
    for (v) |c| {
        const got = try parseStamp(c.text, now);
        testing.expectEqual(c.want_s, wholeSecs(got)) catch |e| {
            std.debug.print("stamp '{s}'\n", .{c.text});
            return e;
        };
    }
    for ([_][]const u8{ "202413051020", "202403321020", "202403051060", "202403052460", "202403052359.61", "2024030510", "1", "20240305102", "24030510201", "0229", "202402301020", "9901010000.5", "abcd", "", "2024030510200", "20240305102.3" }) |t| {
        testing.expectError(error.InvalidDate, parseStamp(t, now)) catch |e| {
            std.debug.print("'{s}' was taken as a stamp\n", .{t});
            return e;
        };
    }
}

fn mtimeOf(dir: Io.Dir, path: []const u8) !i96 {
    return (try dir.statFile(testing.io, path, .{})).mtime.nanoseconds;
}

fn atimeOf(dir: Io.Dir, path: []const u8) !i96 {
    return (try dir.statFile(testing.io, path, .{})).atime.?.nanoseconds;
}

test "the times a touch sets" {
    if (builtin.os.tag == .windows) return error.SkipZigTest;
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const d = tmp.dir;
    var r = try fstest.run(arena, d, &run, "touch", &.{ "-d", "@1000", "a", "b" }, "");
    try testing.expectEqual(@as(u8, 0), r.status);
    try testing.expectEqual(@as(i96, 1000 * ns_per_s), try mtimeOf(d, "a"));
    try testing.expectEqual(@as(i96, 1000 * ns_per_s), try atimeOf(d, "a"));
    try testing.expectEqual(@as(i96, 1000 * ns_per_s), try mtimeOf(d, "b"));
    // -a only the access time, -m only the modification time
    r = try fstest.run(arena, d, &run, "touch", &.{ "-a", "-d", "@500", "a" }, "");
    try testing.expectEqual(@as(i96, 500 * ns_per_s), try atimeOf(d, "a"));
    try testing.expectEqual(@as(i96, 1000 * ns_per_s), try mtimeOf(d, "a"));
    r = try fstest.run(arena, d, &run, "touch", &.{ "-m", "-d", "@600", "a" }, "");
    try testing.expectEqual(@as(i96, 500 * ns_per_s), try atimeOf(d, "a"));
    try testing.expectEqual(@as(i96, 600 * ns_per_s), try mtimeOf(d, "a"));
    r = try fstest.run(arena, d, &run, "touch", &.{ "-am", "-d", "@700", "a" }, "");
    try testing.expectEqual(@as(i96, 700 * ns_per_s), try atimeOf(d, "a"));
    try testing.expectEqual(@as(i96, 700 * ns_per_s), try mtimeOf(d, "a"));
    // -r
    try d.setTimestamps(testing.io, "b", .{ .access_timestamp = .{ .new = .{ .nanoseconds = 111 * ns_per_s } }, .modify_timestamp = .{ .new = .{ .nanoseconds = 222 * ns_per_s } } });
    r = try fstest.run(arena, d, &run, "touch", &.{ "-r", "b", "c" }, "");
    try testing.expectEqual(@as(u8, 0), r.status);
    try testing.expectEqual(@as(i96, 222 * ns_per_s), try mtimeOf(d, "c"));
    try testing.expectEqual(@as(i96, 111 * ns_per_s), try atimeOf(d, "c"));
    // -t
    r = try fstest.run(arena, d, &run, "touch", &.{ "-t", "202403051020.30", "e" }, "");
    try testing.expectEqual(@as(i96, 1709634030 * ns_per_s), try mtimeOf(d, "e"));
    // no time: now, and an existing file keeps its content
    try d.writeFile(testing.io, .{ .sub_path = "keep", .data = "kept" });
    r = try fstest.run(arena, d, &run, "touch", &.{ "-d", "@5", "keep" }, "");
    r = try fstest.run(arena, d, &run, "touch", &.{"keep"}, "");
    try testing.expect((try mtimeOf(d, "keep")) > 1_000_000_000 * ns_per_s);
    try testing.expectEqualStrings("kept", try d.readFileAlloc(testing.io, "keep", arena, .unlimited));
    // -c: nothing made, no error
    r = try fstest.run(arena, d, &run, "touch", &.{ "-c", "nothere" }, "");
    try testing.expectEqual(@as(u8, 0), r.status);
    try testing.expectError(error.FileNotFound, d.statFile(testing.io, "nothere", .{}));
    // a directory
    try d.createDirPath(testing.io, "dir");
    r = try fstest.run(arena, d, &run, "touch", &.{ "-d", "@1000", "dir" }, "");
    try testing.expectEqual(@as(u8, 0), r.status);
    try testing.expectEqual(@as(i96, 1000 * ns_per_s), try mtimeOf(d, "dir"));
    // links: followed, or with -h not
    try d.symLink(testing.io, "a", "sl", .{});
    r = try fstest.run(arena, d, &run, "touch", &.{ "-d", "@2000", "sl" }, "");
    try testing.expectEqual(@as(i96, 2000 * ns_per_s), try mtimeOf(d, "a"));
    r = try fstest.run(arena, d, &run, "touch", &.{ "-h", "-d", "@3000", "sl" }, "");
    try testing.expectEqual(@as(i96, 2000 * ns_per_s), try mtimeOf(d, "a"));
    try testing.expectEqual(@as(i96, 3000 * ns_per_s), (try d.statFile(testing.io, "sl", .{ .follow_symlinks = false })).mtime.nanoseconds);
    // a dangling link: the target is made
    try d.symLink(testing.io, "made-by-touch", "dang", .{});
    r = try fstest.run(arena, d, &run, "touch", &.{"dang"}, "");
    try testing.expectEqual(@as(u8, 0), r.status);
    _ = try d.statFile(testing.io, "made-by-touch", .{});
    // bad dates make nothing
    r = try fstest.run(arena, d, &run, "touch", &.{ "-d", "next tuesday", "nope" }, "");
    try testing.expectEqual(@as(u8, 1), r.status);
    try testing.expectError(error.FileNotFound, d.statFile(testing.io, "nope", .{}));
}
