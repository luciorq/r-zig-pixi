//! date: print a date and time. `date [OPTION]... [+FORMAT]`
//!
//!   -u, --utc, --universal    UTC, whatever TZ says
//!   -d STRING, --date=STRING  that time, not now; see below
//!   -r FILE, --reference=FILE the modification time of FILE
//!   -R, --rfc-email, --rfc-2822   Tue, 14 Nov 2023 22:13:20 +0000
//!   -I[FMT], --iso-8601[=FMT]     date (the default), hours, minutes,
//!                                 seconds or ns: 2023-11-14T22:13:20+00:00
//!   --rfc-3339=FMT                date, seconds or ns: 2023-11-14 22:13:20+00:00
//!
//! Windows: the operand of -r follows MSYS2's `.exe` rule (`prog` is `prog.exe` when that is
//! all there is; fsmode.exeFile).
//!
//! The format is POSIX's conversions with GNU's: %a %A %b %B %c %C %d %D
//! %e %F %g %G %h %H %I %j %k %l %m %M %n %N %p %P %r %R %s %S %t %T %u
//! %U %V %w %W %x %X %y %Y %z (and %:z, %::z, %:::z) %Z %%, the flags
//! `-` (no padding) `_` (spaces) `0` (zeros) `^` (upper case) `#` (the
//! other case), a width, and the modifiers E and O (taken as nothing, as in
//! the C locale). %N takes a width of digits (%3N is milliseconds). A
//! conversion that does not exist is written as it is. The default format is
//! `%a %b %e %H:%M:%S %Z %Y`. The names are English: the C locale.
//!
//! -d takes @SECONDS (negative, with a fraction), ISO 8601 dates and times
//! (2024-02-29, 2024-02-29T13:45:10.5Z, 2024-02-29 13:45+02:00, 20240229,
//! 2024/02/29), a time alone (13:45) for today, and the words now, today,
//! yesterday and tomorrow, and the empty string (today at midnight). A
//! zone in the string (Z, UTC, GMT, UT, +hh, +hhmm, +hh:mm) rules; else the
//! local zone (TZ, see tzinfo.zig) does, and a local time that a clock
//! change skips is read with the offset from before the change (02:30 in a
//! gap from 02:00 to 03:00 is 03:30), as GNU date and mktime do. Other phrases of GNU's date (`next friday`, `2 days ago`) are read by a second parser (see parsePhrase):
//! month names, M/D/Y, two digit years, AM/PM, N units [ago], next/last
//! unit and weekday, and the zones EST EDT CST CDT MST MDT PST PDT. What
//! it does not read is "invalid date". On Windows the local zone is UTC unless TZ is a POSIX
//! TZ string. SOURCE_DATE_EPOCH is not read. Setting the clock (`date MMDDhhmm`, -s) is not supported and
//! exits 2.
const std = @import("std");
const builtin = @import("builtin");
const Io = std.Io;
const Allocator = std.mem.Allocator;
const applet = @import("applet.zig");
const opts = @import("opts.zig");
const tzinfo = @import("tzinfo.zig");

pub const Instant = struct { secs: i64, nsec: u32 = 0 };

pub const Tm = struct {
    year: i64,
    mon: u8, // 1..12
    mday: u8,
    hour: u8,
    min: u8,
    sec: u8,
    wday: u8, // 0 = Sunday
    yday: u16, // 0-based
    nsec: u32,
    epoch: i64,
    info: tzinfo.Info,
};

pub fn breakdown(zone: tzinfo.Zone, inst: Instant) Tm {
    const info = zone.at(inst.secs);
    const local = inst.secs + info.offset;
    const days = @divFloor(local, 86400);
    const sod: u32 = @intCast(@mod(local, 86400));
    const c = tzinfo.civilFromDays(days);
    return .{
        .year = c.y,
        .mon = c.m,
        .mday = c.d,
        .hour = @intCast(sod / 3600),
        .min = @intCast(sod % 3600 / 60),
        .sec = @intCast(sod % 60),
        .wday = @intCast(@mod(days + 4, 7)),
        .yday = @intCast(days - tzinfo.daysFromCivil(c.y, 1, 1)),
        .nsec = inst.nsec,
        .epoch = inst.secs,
        .info = info,
    };
}

const day_names = [_][]const u8{ "Sunday", "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday" };
const month_names = [_][]const u8{ "January", "February", "March", "April", "May", "June", "July", "August", "September", "October", "November", "December" };

fn weeksInYear(y: i64) i64 {
    const p = struct {
        fn f(yy: i64) i64 {
            return @mod(yy + @divFloor(yy, 4) - @divFloor(yy, 100) + @divFloor(yy, 400), 7);
        }
    }.f;
    return if (p(y) == 4 or p(y - 1) == 3) 53 else 52;
}

/// ISO 8601's week number and the year it belongs to.
fn isoWeek(tm: Tm) struct { year: i64, week: i64 } {
    const iso_wday: i64 = if (tm.wday == 0) 7 else tm.wday;
    var week = @divFloor(@as(i64, tm.yday) + 1 - iso_wday + 10, 7);
    var year = tm.year;
    if (week < 1) {
        year -= 1;
        week = weeksInYear(year);
    } else if (week > weeksInYear(year)) {
        week = 1;
        year += 1;
    }
    return .{ .year = year, .week = week };
}

const Pad = enum { default, none, space, zero };

const Flags = struct { pad: Pad = .default, upper: bool = false, swap: bool = false, width: ?usize = null };

const SwapCase = enum { none, upper, lower };

fn emitText(arena: Allocator, out: *std.ArrayList(u8), s_in: []const u8, fl: Flags, swap: SwapCase) Allocator.Error!void {
    var s = s_in;
    if (fl.upper or (fl.swap and swap != .none)) {
        const lower = !fl.upper and swap == .lower;
        const buf = try arena.alloc(u8, s.len);
        for (s, 0..) |c, k| buf[k] = if (lower) std.ascii.toLower(c) else std.ascii.toUpper(c);
        s = buf;
    }
    if (fl.pad != .none) if (fl.width) |w| if (w > s.len) {
        try out.appendNTimes(arena, if (fl.pad == .zero) '0' else ' ', w - s.len);
    };
    try out.appendSlice(arena, s);
}

fn emitNum(arena: Allocator, out: *std.ArrayList(u8), value: i64, default_width: usize, default_pad: u8, fl: Flags) Allocator.Error!void {
    var buf: [24]u8 = undefined;
    const digits = std.fmt.bufPrint(&buf, "{d}", .{@abs(value)}) catch unreachable;
    const neg = value < 0;
    const width: usize = if (fl.pad == .none) 0 else fl.width orelse default_width;
    const pad: u8 = switch (fl.pad) {
        .default => default_pad,
        .space => ' ',
        .zero => '0',
        .none => ' ',
    };
    const used = digits.len + @intFromBool(neg);
    const fill = if (width > used) width - used else 0;
    if (pad == '0') {
        if (neg) try out.append(arena, '-');
        try out.appendNTimes(arena, '0', fill);
    } else {
        try out.appendNTimes(arena, ' ', fill);
        if (neg) try out.append(arena, '-');
    }
    try out.appendSlice(arena, digits);
}

/// `fmt` expanded for `tm`, appended to `out`.
pub fn strftime(arena: Allocator, out: *std.ArrayList(u8), fmt: []const u8, tm: Tm) Allocator.Error!void {
    var i: usize = 0;
    while (i < fmt.len) {
        if (fmt[i] != '%') {
            try out.append(arena, fmt[i]);
            i += 1;
            continue;
        }
        const start = i;
        i += 1;
        var fl: Flags = .{};
        flags: while (i < fmt.len) : (i += 1) switch (fmt[i]) {
            '-' => fl.pad = .none,
            '_' => fl.pad = .space,
            '0' => fl.pad = .zero,
            '^' => fl.upper = true,
            '#' => fl.swap = true,
            else => break :flags,
        };
        if (i < fmt.len and std.ascii.isDigit(fmt[i])) {
            var w: usize = 0;
            while (i < fmt.len and std.ascii.isDigit(fmt[i])) : (i += 1) w = @min(w * 10 + (fmt[i] - '0'), 4096);
            fl.width = w;
        }
        var colons: usize = 0;
        while (i < fmt.len and fmt[i] == ':' and colons < 3) : (i += 1) colons += 1;
        while (i < fmt.len and (fmt[i] == 'E' or fmt[i] == 'O')) i += 1;
        if (i >= fmt.len) {
            try out.appendSlice(arena, fmt[start..]);
            break;
        }
        const conv = fmt[i];
        i += 1;
        if (!try conversion(arena, out, conv, colons, fl, tm)) try out.appendSlice(arena, fmt[start..i]);
    }
}

fn composite(arena: Allocator, out: *std.ArrayList(u8), pattern: []const u8, fl: Flags, tm: Tm) Allocator.Error!void {
    var sub: std.ArrayList(u8) = .empty;
    try strftime(arena, &sub, pattern, tm);
    var f2 = fl;
    f2.swap = false;
    try emitText(arena, out, sub.items, f2, .none);
}

fn conversion(arena: Allocator, out: *std.ArrayList(u8), conv: u8, colons: usize, fl: Flags, tm: Tm) Allocator.Error!bool {
    if (colons > 0 and conv != 'z') return false;
    const hour12: i64 = if (tm.hour % 12 == 0) 12 else tm.hour % 12;
    switch (conv) {
        'a' => try emitText(arena, out, day_names[tm.wday][0..3], fl, .upper),
        'A' => try emitText(arena, out, day_names[tm.wday], fl, .upper),
        'b', 'h' => try emitText(arena, out, month_names[tm.mon - 1][0..3], fl, .upper),
        'B' => try emitText(arena, out, month_names[tm.mon - 1], fl, .upper),
        'c' => try composite(arena, out, "%a %b %e %H:%M:%S %Y", fl, tm),
        'C' => try emitNum(arena, out, @divFloor(tm.year, 100), 2, '0', fl),
        'd' => try emitNum(arena, out, tm.mday, 2, '0', fl),
        'D', 'x' => try composite(arena, out, "%m/%d/%y", fl, tm),
        'e' => try emitNum(arena, out, tm.mday, 2, ' ', fl),
        'F' => {
            // the year is at least four digits (0001-01-01), after a sign if any
            var sub: std.ArrayList(u8) = .empty;
            var yf: Flags = .{ .pad = .zero, .width = if (tm.year < 0) 5 else 4 };
            try emitNum(arena, &sub, tm.year, 1, '0', yf);
            yf = fl;
            yf.swap = false;
            try strftime(arena, &sub, "-%m-%d", tm);
            try emitText(arena, out, sub.items, yf, .none);
        },
        'g' => try emitNum(arena, out, @mod(isoWeek(tm).year, 100), 2, '0', fl),
        'G' => try emitNum(arena, out, isoWeek(tm).year, 1, '0', fl),
        'H' => try emitNum(arena, out, tm.hour, 2, '0', fl),
        'I' => try emitNum(arena, out, hour12, 2, '0', fl),
        'j' => try emitNum(arena, out, @as(i64, tm.yday) + 1, 3, '0', fl),
        'k' => try emitNum(arena, out, tm.hour, 2, ' ', fl),
        'l' => try emitNum(arena, out, hour12, 2, ' ', fl),
        'm' => try emitNum(arena, out, tm.mon, 2, '0', fl),
        'M' => try emitNum(arena, out, tm.min, 2, '0', fl),
        'n' => try out.append(arena, '\n'),
        'N' => {
            var buf: [9]u8 = undefined;
            _ = std.fmt.bufPrint(&buf, "{d:0>9}", .{tm.nsec}) catch unreachable;
            const w = fl.width orelse 9;
            if (w <= 9) try out.appendSlice(arena, buf[0..w]) else {
                try out.appendSlice(arena, &buf);
                try out.appendNTimes(arena, '0', w - 9);
            }
        },
        'p' => try emitText(arena, out, if (tm.hour < 12) "AM" else "PM", fl, .lower),
        'P' => try emitText(arena, out, if (tm.hour < 12) "am" else "pm", fl, .lower),
        'r' => try composite(arena, out, "%I:%M:%S %p", fl, tm),
        'R' => try composite(arena, out, "%H:%M", fl, tm),
        's' => try emitNum(arena, out, tm.epoch, 1, '0', fl),
        'S' => try emitNum(arena, out, tm.sec, 2, '0', fl),
        't' => try out.append(arena, '\t'),
        'T', 'X' => try composite(arena, out, "%H:%M:%S", fl, tm),
        'u' => try emitNum(arena, out, if (tm.wday == 0) 7 else tm.wday, 1, '0', fl),
        'U' => try emitNum(arena, out, @divFloor(@as(i64, tm.yday) + 7 - tm.wday, 7), 2, '0', fl),
        'V' => try emitNum(arena, out, isoWeek(tm).week, 2, '0', fl),
        'w' => try emitNum(arena, out, tm.wday, 1, '0', fl),
        'W' => try emitNum(arena, out, @divFloor(@as(i64, tm.yday) + 7 - @mod(@as(i64, tm.wday) + 6, 7), 7), 2, '0', fl),
        'y' => try emitNum(arena, out, @mod(tm.year, 100), 2, '0', fl),
        'Y' => try emitNum(arena, out, tm.year, 1, '0', fl),
        'z' => {
            const off = tm.info.offset;
            const a: u32 = @abs(off);
            var buf: [16]u8 = undefined;
            const sign: u8 = if (off < 0) '-' else '+';
            const s = switch (colons) {
                0 => (std.fmt.bufPrint(&buf, "{c}{d:0>2}{d:0>2}", .{ sign, a / 3600, a % 3600 / 60 }) catch unreachable),
                1 => (std.fmt.bufPrint(&buf, "{c}{d:0>2}:{d:0>2}", .{ sign, a / 3600, a % 3600 / 60 }) catch unreachable),
                2 => (std.fmt.bufPrint(&buf, "{c}{d:0>2}:{d:0>2}:{d:0>2}", .{ sign, a / 3600, a % 3600 / 60, a % 60 }) catch unreachable),
                else => if (a % 3600 == 0)
                    (std.fmt.bufPrint(&buf, "{c}{d:0>2}", .{ sign, a / 3600 }) catch unreachable)
                else if (a % 60 == 0)
                    (std.fmt.bufPrint(&buf, "{c}{d:0>2}:{d:0>2}", .{ sign, a / 3600, a % 3600 / 60 }) catch unreachable)
                else
                    (std.fmt.bufPrint(&buf, "{c}{d:0>2}:{d:0>2}:{d:0>2}", .{ sign, a / 3600, a % 3600 / 60, a % 60 }) catch unreachable),
            };
            try out.appendSlice(arena, s);
        },
        'Z' => try emitText(arena, out, tm.info.abbr, fl, .lower),
        '%' => try out.append(arena, '%'),
        else => return false,
    }
    return true;
}

// ---- parsing a date -----------------------------------------------------

const Fields = struct { y: i64, mo: u8, d: u8, h: u8 = 0, mi: u8 = 0, s: u8 = 0, nsec: u32 = 0 };

const Reader = struct {
    s: []const u8,
    i: usize = 0,

    fn eof(r: *Reader) bool {
        return r.i >= r.s.len;
    }

    fn peek(r: *Reader) u8 {
        return if (r.i < r.s.len) r.s[r.i] else 0;
    }

    fn digits(r: *Reader, min: usize, max: usize) ?u32 {
        var v: u32 = 0;
        var n: usize = 0;
        while (r.i < r.s.len and n < max and std.ascii.isDigit(r.s[r.i])) : (r.i += 1) {
            v = v * 10 + (r.s[r.i] - '0');
            n += 1;
        }
        return if (n < min or n == 0) null else v;
    }

    fn skipSpaces(r: *Reader) void {
        while (r.i < r.s.len and (r.s[r.i] == ' ' or r.s[r.i] == '\t')) r.i += 1;
    }
};

/// hh:mm[:ss[.fraction]] after the reader's position.
fn parseTime(r: *Reader, f: *Fields) bool {
    const h = r.digits(1, 2) orelse return false;
    if (r.peek() != ':') return false;
    r.i += 1;
    const m = r.digits(1, 2) orelse return false;
    f.h = @intCast(@min(h, 255));
    f.mi = @intCast(@min(m, 255));
    if (r.peek() == ':') {
        r.i += 1;
        const s = r.digits(1, 2) orelse return false;
        f.s = @intCast(@min(s, 255));
        if (r.peek() == '.' or r.peek() == ',') {
            r.i += 1;
            var ns: u32 = 0;
            var n: usize = 0;
            while (r.i < r.s.len and std.ascii.isDigit(r.s[r.i])) : (r.i += 1) {
                if (n < 9) {
                    ns = ns * 10 + (r.s[r.i] - '0');
                    n += 1;
                }
            }
            if (n == 0) return false;
            while (n < 9) : (n += 1) ns *= 10;
            f.nsec = ns;
        }
    }
    return true;
}

/// A zone suffix: Z, UTC, GMT, UT, +hh, +hhmm, +hh:mm: the offset in seconds.
fn parseZone(r: *Reader) ??i32 {
    r.skipSpaces();
    if (r.eof()) return @as(?i32, null);
    const c = r.peek();
    if (c == '+' or c == '-') {
        r.i += 1;
        const hh = r.digits(2, 2) orelse return null;
        var mm: u32 = 0;
        if (r.peek() == ':') {
            r.i += 1;
            mm = r.digits(2, 2) orelse return null;
        } else if (std.ascii.isDigit(r.peek())) {
            mm = r.digits(2, 2) orelse return null;
        }
        if (hh > 23 or mm > 59) return null;
        const v: i32 = @intCast(hh * 3600 + mm * 60);
        return @as(?i32, if (c == '-') -v else v);
    }
    const rest = r.s[r.i..];
    for ([_][]const u8{ "UTC", "GMT", "UT", "Z" }) |z| {
        if (rest.len >= z.len and std.ascii.eqlIgnoreCase(rest[0..z.len], z)) {
            r.i += z.len;
            return @as(?i32, 0);
        }
    }
    return null;
}

fn parseFields(text: []const u8, f: *Fields, have_date: *bool, zone_off: *?i32) bool {
    var r: Reader = .{ .s = text };
    // a date, then a time
    const first = r.i;
    _ = first;
    if (r.i < r.s.len and std.ascii.isDigit(r.s[r.i])) {
        // time alone: 1 or 2 digits then a colon
        var probe = r;
        _ = probe.digits(1, 2);
        if (probe.peek() == ':') {
            have_date.* = false;
            if (!parseTime(&r, f)) return false;
        } else {
            have_date.* = true;
            const y = r.digits(4, 4) orelse return false;
            f.y = y;
            if (r.peek() == '-' or r.peek() == '/') {
                const sep = r.peek();
                r.i += 1;
                f.mo = @intCast(@min(r.digits(1, 2) orelse return false, 255));
                if (r.peek() != sep) return false;
                r.i += 1;
                f.d = @intCast(@min(r.digits(1, 2) orelse return false, 255));
            } else {
                // YYYYMMDD
                f.mo = @intCast(@min(r.digits(2, 2) orelse return false, 255));
                f.d = @intCast(@min(r.digits(2, 2) orelse return false, 255));
            }
            if (!r.eof()) {
                const c = r.peek();
                const t_sep = c == 'T' or c == 't';
                if (t_sep) {
                    r.i += 1;
                } else if (c == ' ') {
                    r.skipSpaces();
                }
                if (t_sep and !std.ascii.isDigit(r.peek())) return false;
                if (!r.eof() and std.ascii.isDigit(r.peek())) {
                    if (!parseTime(&r, f)) return false;
                }
            }
        }
    } else return false;
    if (!r.eof()) {
        zone_off.* = parseZone(&r) orelse return false;
        r.skipSpaces();
        if (!r.eof()) return false;
    }
    return true;
}

/// The instant `text` names, or null when it is no date.
pub fn parseDate(text: []const u8, zone: tzinfo.Zone, now: Instant) ?Instant {
    const s = std.mem.trim(u8, text, " \t\n\r");
    const today_local = struct {
        fn f(z: tzinfo.Zone, n: Instant) i64 {
            return @divFloor(n.secs + z.at(n.secs).offset, 86400);
        }
    }.f;
    if (s.len == 0) {
        const days = today_local(zone, now);
        return .{ .secs = zone.localToUtcForward(days * 86400) };
    }
    if (s[0] == '@') {
        var r: Reader = .{ .s = s, .i = 1 };
        var neg = false;
        if (r.peek() == '-') {
            neg = true;
            r.i += 1;
        } else if (r.peek() == '+') r.i += 1;
        const start = r.i;
        var v: i64 = 0;
        while (r.i < s.len and std.ascii.isDigit(s[r.i])) : (r.i += 1) {
            v = std.math.mul(i64, v, 10) catch return null;
            v = std.math.add(i64, v, s[r.i] - '0') catch return null;
        }
        if (r.i == start or v > max_seconds) return null;
        var ns: u32 = 0;
        if (r.peek() == '.' or r.peek() == ',') {
            r.i += 1;
            var n: usize = 0;
            while (r.i < s.len and std.ascii.isDigit(s[r.i])) : (r.i += 1) {
                if (n < 9) {
                    ns = ns * 10 + (s[r.i] - '0');
                    n += 1;
                }
            }
            if (n == 0) return null;
            while (n < 9) : (n += 1) ns *= 10;
        }
        if (r.i != s.len) return null;
        if (neg) {
            // -1.5 is 1.5 seconds before the epoch
            if (ns == 0) return .{ .secs = -v };
            return .{ .secs = -v - 1, .nsec = 1_000_000_000 - ns };
        }
        return .{ .secs = v, .nsec = ns };
    }
    if (std.ascii.eqlIgnoreCase(s, "now") or std.ascii.eqlIgnoreCase(s, "today")) return now;
    if (std.ascii.eqlIgnoreCase(s, "yesterday") or std.ascii.eqlIgnoreCase(s, "tomorrow")) {
        const delta: i64 = if (s[0] == 'y' or s[0] == 'Y') -1 else 1;
        const local = now.secs + zone.at(now.secs).offset + delta * 86400;
        return .{ .secs = zone.localToUtcForward(local), .nsec = now.nsec };
    }
    var f: Fields = .{ .y = 0, .mo = 1, .d = 1 };
    var have_date = true;
    var off: ?i32 = null;
    if (!parseFields(s, &f, &have_date, &off)) return parsePhrase(s, zone, now);
    if (!have_date) {
        const c = tzinfo.civilFromDays(today_local(zone, now));
        f.y = c.y;
        f.mo = c.m;
        f.d = c.d;
    }
    if (f.mo < 1 or f.mo > 12 or f.d < 1 or f.d > tzinfo.daysInMonth(f.y, f.mo)) return null;
    if (f.h > 23 or f.mi > 59 or f.s > 60) return null;
    const local = tzinfo.daysFromCivil(f.y, f.mo, f.d) * 86400 + @as(i64, f.h) * 3600 + @as(i64, f.mi) * 60 + f.s;
    const secs = if (off) |o| local - o else zone.localToUtcForward(local);
    return .{ .secs = secs, .nsec = f.nsec };
}

// ---- phrases of GNU's date ----------------------------------------------

const Unit = enum { sec, min, hour, day, week, fortnight, month, year };

fn unitOf(w: []const u8) ?Unit {
    const names = [_]struct { n: []const u8, u: Unit }{
        .{ .n = "sec", .u = .sec },     .{ .n = "second", .u = .sec },
        .{ .n = "min", .u = .min },     .{ .n = "minute", .u = .min },
        .{ .n = "hour", .u = .hour },   .{ .n = "day", .u = .day },
        .{ .n = "week", .u = .week },   .{ .n = "fortnight", .u = .fortnight },
        .{ .n = "month", .u = .month }, .{ .n = "year", .u = .year },
    };
    var base = w;
    if (base.len > 1 and (base[base.len - 1] == 's' or base[base.len - 1] == 'S')) base = base[0 .. base.len - 1];
    for (names) |e| if (std.ascii.eqlIgnoreCase(base, e.n)) return e.u;
    return null;
}

fn monthOf(w_in: []const u8) ?u8 {
    var w = w_in;
    if (w.len > 3 and w[w.len - 1] == '.') w = w[0 .. w.len - 1];
    if (w.len < 3) return null;
    for (month_names, 0..) |m, i| {
        if (std.ascii.eqlIgnoreCase(w, m) or (w.len == 3 and std.ascii.eqlIgnoreCase(w, m[0..3]))) return @intCast(i + 1);
    }
    if (std.ascii.eqlIgnoreCase(w, "sept")) return 9;
    return null;
}

fn weekdayOf(w: []const u8) ?u8 {
    if (w.len < 3) return null;
    for (day_names, 0..) |d, i| {
        if (std.ascii.eqlIgnoreCase(w, d) or (w.len == 3 and std.ascii.eqlIgnoreCase(w, d[0..3]))) return @intCast(i);
    }
    if (std.ascii.eqlIgnoreCase(w, "tues") or std.ascii.eqlIgnoreCase(w, "wednes") or std.ascii.eqlIgnoreCase(w, "thur") or std.ascii.eqlIgnoreCase(w, "thurs")) {
        return if (std.ascii.toLower(w[0]) == 't' and std.ascii.toLower(w[1]) == 'u') 2 else if (std.ascii.toLower(w[0]) == 'w') 3 else 4;
    }
    return null;
}

fn zoneAbbr(w: []const u8) ?i32 {
    const names = [_]struct { n: []const u8, h: i32 }{
        .{ .n = "utc", .h = 0 },  .{ .n = "gmt", .h = 0 },  .{ .n = "ut", .h = 0 },   .{ .n = "z", .h = 0 },
        .{ .n = "est", .h = -5 }, .{ .n = "edt", .h = -4 }, .{ .n = "cst", .h = -6 }, .{ .n = "cdt", .h = -5 },
        .{ .n = "mst", .h = -7 }, .{ .n = "mdt", .h = -6 }, .{ .n = "pst", .h = -8 }, .{ .n = "pdt", .h = -7 },
    };
    for (names) |e| if (std.ascii.eqlIgnoreCase(w, e.n)) return e.h * 3600;
    return null;
}

fn allDigits(w: []const u8) bool {
    if (w.len == 0) return false;
    for (w) |c| if (!std.ascii.isDigit(c)) return false;
    return true;
}

fn smallNumber(w: []const u8) ?u32 {
    if (!allDigits(w) or w.len > 9) return null;
    return std.fmt.parseInt(u32, w, 10) catch null;
}

/// 69..99 are 19xx, 0..68 are 20xx; a four digit year is itself.
fn yearOf(w: []const u8) ?i64 {
    const v = smallNumber(w) orelse return null;
    if (w.len == 4) return v;
    if (w.len <= 2) return if (v >= 69) 1900 + v else 2000 + v;
    return null;
}

/// h:mm[:ss[.frac]] and the meridian or zone stuck to it; false when it is no time.
fn clockOf(w: []const u8, f: *Fields, pm: *?bool, off: *?i32) bool {
    var rest = w;
    var parts: [3][]const u8 = undefined;
    var n: usize = 0;
    var i: usize = 0;
    while (n < 3) {
        const st = i;
        while (i < rest.len and std.ascii.isDigit(rest[i])) i += 1;
        if (i == st or i - st > 2) return false;
        parts[n] = rest[st..i];
        n += 1;
        if (i < rest.len and rest[i] == ':' and n < 3) {
            i += 1;
            continue;
        }
        break;
    }
    if (n < 2) return false;
    f.h = @intCast(smallNumber(parts[0]).?);
    f.mi = @intCast(smallNumber(parts[1]).?);
    f.s = 0;
    f.nsec = 0;
    if (n == 3) f.s = @intCast(smallNumber(parts[2]).?);
    if (n == 3 and i < rest.len and (rest[i] == '.' or rest[i] == ',')) {
        i += 1;
        var digits: usize = 0;
        var ns: u32 = 0;
        while (i < rest.len and std.ascii.isDigit(rest[i])) : (i += 1) {
            if (digits < 9) {
                ns = ns * 10 + (rest[i] - '0');
                digits += 1;
            }
        }
        if (digits == 0) return false;
        while (digits < 9) : (digits += 1) ns *= 10;
        f.nsec = ns;
    }
    rest = rest[i..];
    if (rest.len >= 2 and (std.ascii.eqlIgnoreCase(rest[0..2], "am") or std.ascii.eqlIgnoreCase(rest[0..2], "pm"))) {
        pm.* = std.ascii.toLower(rest[0]) == 'p';
        rest = rest[2..];
    }
    if (rest.len == 0) return true;
    var r: Reader = .{ .s = rest };
    off.* = parseZone(&r) orelse return false;
    return r.eof();
}

fn daysToNextWeekday(from: i64, want: u8, ordinal: i64) i64 {
    const wday: i64 = @mod(from + 4, 7);
    const diff = @mod(@as(i64, want) - wday + 7, 7);
    return 7 * (ordinal - @as(i64, if (ordinal > 0 and wday != want) 1 else 0)) + diff;
}

/// GNU's looser phrases: `Jan 1 2024`, `1 Jan 2024 12:00 PM`, `01/02/2024`,
/// `99-01-01`, `2 days ago`, `next month`, `yesterday 12:00`, `Mon, 01 Jan
/// 2024 00:00:00 +0000`, `2024-01-01 EST`, `next friday`. Null when a word is not one of them.
fn parsePhrase(text: []const u8, zone: tzinfo.Zone, now: Instant) ?Instant {
    var toks: [32][]const u8 = undefined;
    var nt: usize = 0;
    var it = std.mem.tokenizeAny(u8, text, " \t\n\r");
    while (it.next()) |t0| {
        var t = t0;
        while (t.len > 1 and t[t.len - 1] == ',') t = t[0 .. t.len - 1];
        if (t.len == 0 or nt == toks.len) return null;
        toks[nt] = t;
        nt += 1;
    }
    if (nt == 0) return null;
    var f: Fields = .{ .y = 0, .mo = 0, .d = 0 };
    var have_y = false;
    var have_date = false;
    var have_time = false;
    var pm: ?bool = null;
    var off: ?i32 = null;
    var rel_months: i64 = 0; // years are 12 months
    var rel_days: i64 = 0;
    var rel_secs: i64 = 0;
    var last_unit: ?Unit = null;
    var last_amount: i64 = 0;
    var weekday: ?u8 = null;
    var ordinal: i64 = 0;
    var k: usize = 0;
    while (k < nt) : (k += 1) {
        const t = toks[k];
        const next: ?[]const u8 = if (k + 1 < nt) toks[k + 1] else null;
        if (std.ascii.eqlIgnoreCase(t, "now") or std.ascii.eqlIgnoreCase(t, "today")) continue;
        if (std.ascii.eqlIgnoreCase(t, "yesterday")) {
            rel_days -= 1;
            continue;
        }
        if (std.ascii.eqlIgnoreCase(t, "tomorrow")) {
            rel_days += 1;
            continue;
        }
        if (std.ascii.eqlIgnoreCase(t, "noon") or std.ascii.eqlIgnoreCase(t, "midnight")) {
            f.h = if (t[0] == 'n' or t[0] == 'N') 12 else 0;
            f.mi = 0;
            f.s = 0;
            f.nsec = 0;
            have_time = true;
            continue;
        }
        if (std.ascii.eqlIgnoreCase(t, "ago")) {
            const u = last_unit orelse return null;
            applyRel(u, -2 * last_amount, &rel_months, &rel_days, &rel_secs);
            last_unit = null;
            continue;
        }
        if (std.ascii.eqlIgnoreCase(t, "next") or std.ascii.eqlIgnoreCase(t, "last") or std.ascii.eqlIgnoreCase(t, "this")) {
            const amount: i64 = if (t[0] == 'n' or t[0] == 'N') 1 else if (t[0] == 'l' or t[0] == 'L') -1 else 0;
            const w = next orelse return null;
            if (unitOf(w)) |u| {
                applyRel(u, amount, &rel_months, &rel_days, &rel_secs);
                last_unit = u;
                last_amount = amount;
            } else if (weekdayOf(w)) |wd| {
                if (weekday != null) return null;
                weekday = wd;
                ordinal = amount;
            } else return null;
            k += 1;
            continue;
        }
        if (weekdayOf(t)) |wd| {
            if (weekday != null) return null;
            weekday = wd;
            ordinal = 0;
            continue;
        }
        if (zoneAbbr(t)) |z| {
            off = z;
            continue;
        }
        if (t[0] == '+' or t[0] == '-') {
            const num = t[1..];
            if (allDigits(num) and next != null and unitOf(next.?) != null) {
                const v: i64 = @intCast(smallNumber(num) orelse return null);
                const amount = if (t[0] == '-') -v else v;
                const u = unitOf(next.?).?;
                applyRel(u, amount, &rel_months, &rel_days, &rel_secs);
                last_unit = u;
                last_amount = amount;
                k += 1;
                continue;
            }
            var r: Reader = .{ .s = t };
            off = parseZone(&r) orelse return null;
            if (!r.eof()) return null;
            continue;
        }
        if (monthOf(t)) |m| {
            if (f.mo != 0) return null;
            f.mo = m;
            have_date = true;
            if (next) |n| {
                if (allDigits(n) and n.len <= 2 and f.d == 0) {
                    f.d = @intCast(smallNumber(n).?);
                    k += 1;
                    if (k + 1 < nt and allDigits(toks[k + 1]) and toks[k + 1].len == 4) {
                        f.y = @intCast(smallNumber(toks[k + 1]).?);
                        have_y = true;
                        k += 1;
                    }
                } else if (allDigits(n) and n.len == 4) {
                    f.y = @intCast(smallNumber(n).?);
                    have_y = true;
                    k += 1;
                }
            }
            continue;
        }
        if (std.mem.indexOfScalar(u8, t, ':') != null or
            (t.len >= 3 and allDigits(t[0 .. t.len - 2]) and t[0 .. t.len - 2].len <= 2 and
                (std.ascii.eqlIgnoreCase(t[t.len - 2 ..], "am") or std.ascii.eqlIgnoreCase(t[t.len - 2 ..], "pm"))))
        {
            if (have_time) return null;
            if (std.mem.indexOfScalar(u8, t, ':') != null) {
                if (!clockOf(t, &f, &pm, &off)) return null;
            } else {
                f.h = @intCast(smallNumber(t[0 .. t.len - 2]).?);
                f.mi = 0;
                f.s = 0;
                f.nsec = 0;
                pm = std.ascii.toLower(t[t.len - 2]) == 'p';
            }
            have_time = true;
            if (pm == null and next != null and (std.ascii.eqlIgnoreCase(next.?, "am") or std.ascii.eqlIgnoreCase(next.?, "pm"))) {
                pm = std.ascii.toLower(next.?[0]) == 'p';
                k += 1;
            }
            continue;
        }
        if (std.mem.indexOfScalar(u8, t, '/') != null) {
            if (have_date) return null;
            var parts: [3][]const u8 = undefined;
            var n: usize = 0;
            var sp = std.mem.splitScalar(u8, t, '/');
            while (sp.next()) |part| {
                if (n == 3) return null;
                parts[n] = part;
                n += 1;
            }
            if (n < 2) return null;
            if (n == 3 and parts[0].len == 4) {
                f.y = smallNumber(parts[0]).?;
                f.mo = @intCast(@min(smallNumber(parts[1]) orelse return null, 255));
                f.d = @intCast(@min(smallNumber(parts[2]) orelse return null, 255));
                have_y = true;
            } else {
                f.mo = @intCast(@min(smallNumber(parts[0]) orelse return null, 255));
                f.d = @intCast(@min(smallNumber(parts[1]) orelse return null, 255));
                if (n == 3) {
                    f.y = yearOf(parts[2]) orelse return null;
                    have_y = true;
                }
            }
            have_date = true;
            continue;
        }
        if (std.mem.indexOfScalar(u8, t[1..], '-') != null) {
            if (have_date) return null;
            var parts: [3][]const u8 = undefined;
            var n: usize = 0;
            var sp = std.mem.splitScalar(u8, t, '-');
            while (sp.next()) |part| {
                if (n == 3) return null;
                parts[n] = part;
                n += 1;
            }
            if (n != 3) return null;
            if (monthOf(parts[1])) |m| {
                f.d = @intCast(@min(smallNumber(parts[0]) orelse return null, 255));
                f.mo = m;
                f.y = yearOf(parts[2]) orelse return null;
            } else {
                f.y = yearOf(parts[0]) orelse return null;
                f.mo = @intCast(@min(smallNumber(parts[1]) orelse return null, 255));
                f.d = @intCast(@min(smallNumber(parts[2]) orelse return null, 255));
            }
            have_y = true;
            have_date = true;
            continue;
        }
        if (allDigits(t)) {
            const v = smallNumber(t) orelse return null;
            if (next) |n| {
                if (unitOf(n)) |u| {
                    applyRel(u, @intCast(v), &rel_months, &rel_days, &rel_secs);
                    last_unit = u;
                    last_amount = @intCast(v);
                    k += 1;
                    continue;
                }
                if (monthOf(n)) |m| {
                    if (f.mo != 0 or t.len > 2) return null;
                    f.d = @intCast(@min(v, 255));
                    f.mo = m;
                    have_date = true;
                    k += 1;
                    if (k + 1 < nt and allDigits(toks[k + 1]) and toks[k + 1].len == 4) {
                        f.y = @intCast(smallNumber(toks[k + 1]).?);
                        have_y = true;
                        k += 1;
                    }
                    continue;
                }
            }
            if (t.len == 4 and have_date and !have_y) {
                f.y = v;
                have_y = true;
                continue;
            }
            return null;
        }
        return null;
    }
    if (have_time) {
        if (pm) |is_pm| {
            if (f.h < 1 or f.h > 12) return null;
            f.h = if (f.h == 12) (if (is_pm) 12 else 0) else if (is_pm) f.h + 12 else f.h;
        }
        if (f.h > 23 or f.mi > 59 or f.s > 60) return null;
    }
    const today = @divFloor(now.secs + zone.at(now.secs).offset, 86400);
    const tc = tzinfo.civilFromDays(today);
    var y = if (have_y) f.y else tc.y;
    var mo: i64 = if (f.mo != 0) f.mo else tc.m;
    const d: i64 = if (f.mo != 0 or f.d != 0) (if (f.d != 0) f.d else 1) else tc.d;
    if (f.mo != 0 or f.d != 0) {
        if (f.mo < 1 or f.mo > 12 or f.d < 1 or f.d > tzinfo.daysInMonth(y, f.mo)) return null;
    }
    // relative months and years first, then the days: mktime's rolling over
    const total = y * 12 + (mo - 1) + rel_months;
    y = @divFloor(total, 12);
    mo = @mod(total, 12) + 1;
    var days = tzinfo.daysFromCivil(y, @intCast(mo), 1) + d - 1 + rel_days;
    if (weekday) |wd| days += daysToNextWeekday(days, wd, ordinal);
    var sod: i64 = 0;
    var nsec: u32 = 0;
    if (have_time) {
        sod = @as(i64, f.h) * 3600 + @as(i64, f.mi) * 60 + f.s;
        nsec = f.nsec;
    } else if (!have_date and weekday == null) {
        sod = @mod(now.secs + zone.at(now.secs).offset, 86400);
        nsec = now.nsec;
    }
    const local = days * 86400 + sod;
    const secs = if (off) |o| local - o else zone.localToUtcForward(local);
    return .{ .secs = secs + rel_secs, .nsec = nsec };
}

fn applyRel(u: Unit, amount: i64, months: *i64, days: *i64, secs: *i64) void {
    switch (u) {
        .sec => secs.* += amount,
        .min => secs.* += amount * 60,
        .hour => secs.* += amount * 3600,
        .day => days.* += amount,
        .week => days.* += amount * 7,
        .fortnight => days.* += amount * 14,
        .month => months.* += amount,
        .year => months.* += amount * 12,
    }
}

/// The largest |seconds| accepted: the end of year 2147483647's neighbours.
const max_seconds: i64 = 67768036191676799;

// ---- the applet ---------------------------------------------------------

const Mode = enum { default, rfc_email, iso, rfc3339 };

/// The one of `names` that `kind` is a prefix of, or null (several or none).
fn matchKind(kind: []const u8, names: []const []const u8) ?usize {
    var found: ?usize = null;
    for (names, 0..) |n, i| {
        if (kind.len > 0 and std.mem.startsWith(u8, n, kind)) {
            if (std.mem.eql(u8, n, kind)) return i;
            if (found != null) return null;
            found = i;
        }
    }
    return found;
}

fn isoFormat(kind: []const u8) ?[]const u8 {
    const names = [_][]const u8{ "date", "hours", "minutes", "seconds", "ns" };
    const formats = [_][]const u8{ "%Y-%m-%d", "%Y-%m-%dT%H%:z", "%Y-%m-%dT%H:%M%:z", "%Y-%m-%dT%H:%M:%S%:z", "%Y-%m-%dT%H:%M:%S,%N%:z" };
    return formats[matchKind(kind, &names) orelse return null];
}

fn rfc3339Format(kind: []const u8) ?[]const u8 {
    const names = [_][]const u8{ "date", "seconds", "ns" };
    const formats = [_][]const u8{ "%Y-%m-%d", "%Y-%m-%d %H:%M:%S%:z", "%Y-%m-%d %H:%M:%S.%N%:z" };
    return formats[matchKind(kind, &names) orelse return null];
}

pub fn run(ctx: *applet.Ctx, args_in: []const []const u8) anyerror!u8 {
    // -I and --iso-8601 take their argument only when joined: spell the default out
    const args = try ctx.arena.alloc([]const u8, args_in.len);
    var past_dashes = false;
    for (args_in, 0..) |a, k| {
        if (std.mem.eql(u8, a, "--")) past_dashes = true;
        args[k] = a;
        if (past_dashes) continue;
        if (std.mem.eql(u8, a, "-I")) args[k] = "-Idate";
        if (std.mem.eql(u8, a, "--iso-8601")) args[k] = "--iso-8601=date";
    }
    var p: opts.Parser = .{
        .args = args,
        .shorts = "ud:r:RI:",
        .permute = true,
        .longs = &.{
            .{ .name = "utc", .short = 'u' },
            .{ .name = "universal", .short = 'u' },
            .{ .name = "date", .short = 'd', .arg = true },
            .{ .name = "reference", .short = 'r', .arg = true },
            .{ .name = "rfc-email", .short = 'R' },
            .{ .name = "rfc-2822", .short = 'R' },
            .{ .name = "iso-8601", .short = 'I', .arg = true },
            .{ .name = "rfc-3339", .arg = true },
        },
    };
    var utc = false;
    var date_text: ?[]const u8 = null;
    var ref_file: ?[]const u8 = null;
    var mode: Mode = .default;
    var kind: []const u8 = "";
    var modes: usize = 0;
    while (p.next(ctx.arena) catch |e| return p.report(ctx, e)) |o| switch (o.short) {
        'u' => utc = true,
        'd' => date_text = o.arg.?,
        'r' => ref_file = o.arg.?,
        'R' => {
            mode = .rfc_email;
            modes += 1;
        },
        'I' => {
            mode = .iso;
            kind = o.arg.?;
            modes += 1;
        },
        else => {
            mode = .rfc3339;
            kind = o.arg.?;
            modes += 1;
        },
    };
    const operands = p.rest();
    var format: ?[]const u8 = null;
    for (operands) |op| {
        if (op.len > 0 and op[0] == '+') {
            if (format != null) return ctx.fail("extra operand '{s}'", .{op});
            format = op[1..];
            modes += 1;
        } else if (date_text != null or ref_file != null) {
            return ctx.fail("the argument '{s}' lacks a leading '+';\nwhen using an option to specify date(s), any non-option\nargument must be a format string beginning with '+'", .{op});
        } else return ctx.usage("setting the clock is not supported: '{s}'", .{op});
    }
    if (operands.len > 1 and format == null) return ctx.fail("extra operand '{s}'", .{operands[1]});
    if (modes > 1) return ctx.fail("multiple output formats specified", .{});
    if (date_text != null and ref_file != null) return ctx.fail("the options to specify dates for printing are mutually exclusive", .{});
    var fmt: []const u8 = "%a %b %e %H:%M:%S %Z %Y";
    if (format) |f| fmt = f else switch (mode) {
        .default => {},
        .rfc_email => fmt = "%a, %d %b %Y %H:%M:%S %z",
        .iso => fmt = isoFormat(kind) orelse return ctx.fail("invalid argument '{s}' for '--iso-8601'", .{kind}),
        .rfc3339 => fmt = rfc3339Format(kind) orelse return ctx.fail("invalid argument '{s}' for '--rfc-3339'", .{kind}),
    }
    const zone: tzinfo.Zone = if (utc) .utc else tzinfo.load(ctx.arena, ctx.io, ctx.cwd, ctx.env.get("TZ"));
    const now_ns = Io.Clock.real.now(ctx.io).nanoseconds;
    const now: Instant = .{ .secs = @intCast(@divFloor(now_ns, std.time.ns_per_s)), .nsec = @intCast(@mod(now_ns, std.time.ns_per_s)) };
    var inst = now;
    if (date_text) |t| {
        inst = parseDate(t, zone, now) orelse return ctx.fail("invalid date '{s}'", .{t});
    } else if (ref_file) |f| {
        const st = ctx.cwd.statFile(ctx.io, ctx.operand(f), .{}) catch |err| return ctx.fail("{s}: {s}", .{ f, applet.errText(err) });
        const ns = st.mtime.nanoseconds;
        inst = .{ .secs = @intCast(@divFloor(ns, std.time.ns_per_s)), .nsec = @intCast(@mod(ns, std.time.ns_per_s)) };
    }
    const tm = breakdown(zone, inst);
    var out: std.ArrayList(u8) = .empty;
    try strftime(ctx.arena, &out, fmt, tm);
    try out.append(ctx.arena, '\n');
    try ctx.out.writeAll(out.items);
    return 0;
}

const misctest = @import("misctest.zig");
const testing = std.testing;

fn fmtAt(arena: Allocator, zone: tzinfo.Zone, secs: i64, fmt: []const u8) ![]const u8 {
    var out: std.ArrayList(u8) = .empty;
    try strftime(arena, &out, fmt, breakdown(zone, .{ .secs = secs }));
    return out.items;
}

test "formats against glibc's strftime (vectors made with gawk, in UTC)" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var failed: usize = 0;
    var total: usize = 0;
    var lines = std.mem.splitScalar(u8, @embedFile("testdata/datefmt.vec"), '\n');
    while (lines.next()) |line| {
        if (line.len == 0) continue;
        var it = std.mem.splitScalar(u8, line, '\t');
        const t = try std.fmt.parseInt(i64, it.next().?, 10);
        const f = it.next().?;
        const want = it.rest();
        const got = try fmtAt(arena, .utc, t, f);
        total += 1;
        if (!std.mem.eql(u8, got, want)) {
            failed += 1;
            if (failed < 15) std.debug.print("{d} {s}: want '{s}' got '{s}'\n", .{ t, f, want, got });
        }
    }
    try testing.expect(total > 1500);
    try testing.expectEqual(@as(usize, 0), failed);
}

const tz_files = [_]struct { name: []const u8, data: []const u8 }{
    .{ .name = "America/New_York", .data = @embedFile("testdata/tz/america_new_york.tzif") },
    .{ .name = "Europe/London", .data = @embedFile("testdata/tz/europe_london.tzif") },
    .{ .name = "Europe/Dublin", .data = @embedFile("testdata/tz/europe_dublin.tzif") },
    .{ .name = "Australia/Sydney", .data = @embedFile("testdata/tz/australia_sydney.tzif") },
    .{ .name = "Asia/Kolkata", .data = @embedFile("testdata/tz/asia_kolkata.tzif") },
    .{ .name = "Asia/Kathmandu", .data = @embedFile("testdata/tz/asia_kathmandu.tzif") },
    .{ .name = "America/St_Johns", .data = @embedFile("testdata/tz/america_st_johns.tzif") },
    .{ .name = "Pacific/Auckland", .data = @embedFile("testdata/tz/pacific_auckland.tzif") },
    .{ .name = "America/Sao_Paulo", .data = @embedFile("testdata/tz/america_sao_paulo.tzif") },
    .{ .name = "Asia/Tokyo", .data = @embedFile("testdata/tz/asia_tokyo.tzif") },
    .{ .name = "Africa/Casablanca", .data = @embedFile("testdata/tz/africa_casablanca.tzif") },
};

test "zones: TZif files and POSIX strings against glibc (vectors made with gawk)" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var failed: usize = 0;
    var total: usize = 0;
    var lines = std.mem.splitScalar(u8, @embedFile("testdata/tzvec.txt"), '\n');
    while (lines.next()) |line| {
        if (line.len == 0) continue;
        var it = std.mem.splitScalar(u8, line, '\t');
        const tz = it.next().?;
        const t = try std.fmt.parseInt(i64, it.next().?, 10);
        const want = it.rest();
        var zone: ?tzinfo.Zone = null;
        for (tz_files) |zf| if (std.mem.eql(u8, zf.name, tz)) {
            zone = tzinfo.parseTzif(arena, zf.data);
        };
        if (zone == null) zone = if (tzinfo.parsePosix(tz)) |p| tzinfo.Zone{ .posix = p } else null;
        // glibc's reading of a TZ string with no rules (its own default) and of
        // times before 1970 under rules differs from the standard's: not compared
        const rule_less = std.mem.indexOfScalar(u8, tz, ',') == null and tzinfo.parsePosix(tz) != null and std.mem.indexOfAny(u8, tz, "0123456789") != null and (tzinfo.parsePosix(tz).?.dst_abbr != null);
        if (rule_less or (t < 0 and zone.? == .posix and tzinfo.parsePosix(tz).?.dst_abbr != null)) continue;
        const got = try fmtAt(arena, zone.?, t, "%Y-%m-%d %H:%M:%S %z %Z");
        total += 1;
        if (!std.mem.eql(u8, got, want)) {
            failed += 1;
            if (failed < 15) std.debug.print("{s} {d}: want '{s}' got '{s}'\n", .{ tz, t, want, got });
        }
    }
    try testing.expect(total > 400);
    try testing.expectEqual(@as(usize, 0), failed);
}

test "parsing dates" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const a = arena_state.allocator();
    const now: Instant = .{ .secs = 1700000000, .nsec = 5 };
    const ny: tzinfo.Zone = .{ .posix = tzinfo.parsePosix("EST5EDT,M3.2.0,M11.1.0").? };
    const P = struct {
        fn secs(text: []const u8, z: tzinfo.Zone, n: Instant) ?i64 {
            return if (parseDate(text, z, n)) |i| i.secs else null;
        }
    };
    try testing.expectEqual(@as(?i64, 0), P.secs("@0", .utc, now));
    try testing.expectEqual(@as(?i64, -1), P.secs("@-1", .utc, now));
    try testing.expectEqual(@as(?i64, 1709214310), P.secs("2024-02-29T13:45:10Z", .utc, now));
    try testing.expectEqual(@as(?i64, 1709207110), P.secs("2024-02-29T13:45:10+02:00", .utc, now));
    try testing.expectEqual(@as(?i64, 1709207110), P.secs("2024-02-29 13:45:10 +0200", .utc, now));
    try testing.expectEqual(@as(?i64, 1709207110), P.secs("2024-02-29 13:45:10+02", .utc, now));
    try testing.expectEqual(@as(?i64, 1709214310), P.secs("2024-02-29 13:45:10 UTC", .utc, now));
    try testing.expectEqual(@as(?i64, 1709214310), P.secs("2024-02-29 13:45:10 gmt", .utc, now));
    try testing.expectEqual(@as(?i64, 1709164800), P.secs("2024-02-29", .utc, now));
    try testing.expectEqual(@as(?i64, 1709164800), P.secs("20240229", .utc, now));
    try testing.expectEqual(@as(?i64, 1709164800), P.secs("2024/02/29", .utc, now));
    try testing.expectEqual(@as(?i64, 1709164800), P.secs("2024-2-29", .utc, now));
    try testing.expectEqual(@as(?i64, 1709214300), P.secs("2024-02-29 13:45", .utc, now));
    try testing.expectEqual(@as(?i64, 1709214300), P.secs("2024-02-29t13:45", .utc, now));
    try testing.expectEqual(@as(?i64, 1709214300), P.secs("  2024-02-29   13:45  ", .utc, now));
    // a time alone is today's
    try testing.expectEqual(@as(?i64, 1699920000 + 13 * 3600 + 45 * 60), P.secs("13:45", .utc, now));
    try testing.expectEqual(@as(?i64, 1699920000), P.secs("", .utc, now));
    try testing.expectEqual(@as(?i64, 1700000000), P.secs("now", .utc, now));
    try testing.expectEqual(@as(?i64, 1700000000 - 86400), P.secs("yesterday", .utc, now));
    try testing.expectEqual(@as(?i64, 1700000000 + 86400), P.secs("tomorrow", .utc, now));
    // the local zone rules without a zone in the text
    try testing.expectEqual(@as(?i64, 1709214310 + 5 * 3600), P.secs("2024-02-29 13:45:10", ny, now));
    try testing.expectEqual(@as(?i64, 1688212800), P.secs("2023-07-01 08:00:00", ny, now));
    // a skipped local time and a repeated one
    try testing.expectEqual(@as(?i64, 1678606200), P.secs("2023-03-12 02:30:00", ny, now));
    try testing.expectEqual(@as(?i64, 1699162200), P.secs("2023-11-05 01:30:00", ny, now));
    // fractions
    const f = parseDate("2024-02-29T13:45:10.5Z", .utc, now).?;
    try testing.expectEqual(@as(u32, 500000000), f.nsec);
    const g = parseDate("@1.25", .utc, now).?;
    try testing.expectEqual(@as(u32, 250000000), g.nsec);
    const h = parseDate("@-1.25", .utc, now).?;
    try testing.expectEqual(@as(i64, -2), h.secs);
    try testing.expectEqual(@as(u32, 750000000), h.nsec);
    // leap second 60 is accepted, as the next minute
    try testing.expectEqual(@as(?i64, 1709214360), P.secs("2024-02-29 13:45:60", .utc, now));
    // not dates
    for ([_][]const u8{ "nonsense", "2024-13-01", "2023-02-29", "2024-02-30", "2024-02-29 24:00", "2024-02-29 13:60", "@", "@x", "@1e9", "2024-02-", "13:", "2024-02-29T", "@99999999999999999999", "next", "Jan 32", "monday tuesday" }) |bad| {
        try testing.expectEqual(@as(?i64, null), P.secs(bad, .utc, now));
    }
    _ = a;
}

test "date without options prints now, in the default format" {
    var f: misctest.Fixture = undefined;
    f.init("");
    defer f.deinit();
    try f.env.put("TZ", "UTC");
    try testing.expectEqual(@as(u8, 0), try f.run(&run, &.{"+%s"}));
    const printed = try std.fmt.parseInt(i64, std.mem.trimEnd(u8, f.stdout(), "\n"), 10);
    const now_s: i64 = @intCast(@divFloor(Io.Clock.real.now(f.ctx.io).nanoseconds, std.time.ns_per_s));
    try testing.expect(printed <= now_s and now_s - printed < 60);
    f.out.clearRetainingCapacity();
    try testing.expectEqual(@as(u8, 0), try f.run(&run, &.{}));
    const line = f.stdout();
    // Thu Jan  1 00:00:00 UTC 1970 has 28 characters and a newline
    try testing.expectEqual(@as(usize, 29), line.len);
    try testing.expect(std.mem.indexOf(u8, line, " UTC ") != null);
}

test "-r takes the modification time of a file" {
    var f: misctest.Fixture = undefined;
    f.init("");
    defer f.deinit();
    try f.env.put("TZ", "UTC");
    try f.write("file", "x");
    // Windows keeps times in units of 100 ns
    const frac: i96 = if (@import("builtin").os.tag == .windows) 123456700 else 123456789;
    try @import("fsmode.zig").setTimes(&f.ctx, "file", .unchanged, .{ .new = .fromNanoseconds(1700000000 * std.time.ns_per_s + frac) }, true);
    try testing.expectEqual(@as(u8, 0), try f.run(&run, &.{ "-r", "file", "+%F %T.%N" }));
    try testing.expectEqualStrings(if (@import("builtin").os.tag == .windows) "2023-11-14 22:13:20.123456700\n" else "2023-11-14 22:13:20.123456789\n", f.stdout());
    f.out.clearRetainingCapacity();
    try testing.expectEqual(@as(u8, 1), try f.run(&run, &.{ "-r", "nope" }));
    try testing.expectEqualStrings("", f.stdout());
}

test "TZ selects the zone for -d and for printing" {
    var f: misctest.Fixture = undefined;
    f.init("");
    defer f.deinit();
    try f.env.put("TZ", "EST5EDT,M3.2.0,M11.1.0");
    try testing.expectEqual(@as(u8, 0), try f.run(&run, &.{ "-d", "@1688212800", "+%F %T %z %Z" }));
    try testing.expectEqualStrings("2023-07-01 08:00:00 -0400 EDT\n", f.stdout());
    f.out.clearRetainingCapacity();
    try testing.expectEqual(@as(u8, 0), try f.run(&run, &.{ "-d", "2023-07-01 08:00", "+%s" }));
    try testing.expectEqualStrings("1688212800\n", f.stdout());
    f.out.clearRetainingCapacity();
    try testing.expectEqual(@as(u8, 0), try f.run(&run, &.{ "-u", "-d", "@1688212800", "+%F %T %z %Z" }));
    try testing.expectEqualStrings("2023-07-01 12:00:00 +0000 UTC\n", f.stdout());
    f.out.clearRetainingCapacity();
    f.out.clearRetainingCapacity();
    try testing.expectEqual(@as(u8, 0), try f.run(&run, &.{ "-d", "2023-03-12 02:30", "+%F %T %Z" }));
    try testing.expectEqualStrings("2023-03-12 03:30:00 EDT\n", f.stdout());
}

test "phrases: relative items, month names, weekdays, 12-hour clocks" {
    // 2023-11-14 22:13:20 UTC, a Tuesday
    const now: Instant = .{ .secs = 1700000000, .nsec = 5 };
    const P = struct {
        fn secs(text: []const u8) ?i64 {
            return if (parseDate(text, .utc, now)) |i| i.secs else null;
        }
    };
    const day = 86400;
    try testing.expectEqual(@as(?i64, 1700000000 + day), P.secs("tomorrow"));
    try testing.expectEqual(@as(?i64, 1700000000 - day), P.secs("1 day ago"));
    try testing.expectEqual(@as(?i64, 1700000000 - 14 * day), P.secs("2 weeks ago"));
    try testing.expectEqual(@as(?i64, 1700000000 - 31 * day), P.secs("1 month ago"));
    try testing.expectEqual(@as(?i64, 1700000000 + 3600), P.secs("+1 hour"));
    try testing.expectEqual(@as(?i64, 1700000000 - 90), P.secs("90 seconds ago"));
    try testing.expectEqual(@as(?i64, 1699920000), P.secs("tuesday"));
    try testing.expectEqual(@as(?i64, 1700524800), P.secs("next tuesday"));
    try testing.expectEqual(@as(?i64, 1699315200), P.secs("last tuesday"));
    try testing.expectEqual(@as(?i64, 1700179200), P.secs("next friday"));
    try testing.expectEqual(@as(?i64, 1700179200), P.secs("friday"));
    try testing.expectEqual(@as(?i64, 1699963200), P.secs("noon"));
    try testing.expectEqual(@as(?i64, 1699966800), P.secs("1pm"));
    try testing.expectEqual(@as(?i64, 1699966800), P.secs("1:00 PM"));
    try testing.expectEqual(@as(?i64, 1704067200), P.secs("Jan 1 2024"));
    try testing.expectEqual(@as(?i64, 1704067200), P.secs("1 January 2024"));
    try testing.expectEqual(@as(?i64, 1704067200), P.secs("January 1, 2024"));
    try testing.expectEqual(@as(?i64, 1704067200), P.secs("Mon, 01 Jan 2024 00:00:00 +0000"));
    try testing.expectEqual(@as(?i64, 1704153600), P.secs("1/2/2024"));
    try testing.expectEqual(@as(?i64, 915148800), P.secs("99-01-01"));
    try testing.expectEqual(@as(?i64, -86400), P.secs("12/31/69"));
    try testing.expectEqual(@as(?i64, 1704110400), P.secs("2024-01-01 12:00 PM"));
    try testing.expectEqual(@as(?i64, 1704067200), P.secs("2024-01-01 12:00 AM"));
    try testing.expectEqual(@as(?i64, 1704085200), P.secs("2024-01-01 EST"));
    try testing.expectEqual(@as(?i64, 1704090600), P.secs("2024-01-01 12:00 +05:30"));
    try testing.expectEqual(@as(?i64, 1709337600), P.secs("2024-01-31 1 month"));
    // not understood
    for ([_][]const u8{ "Jan 32 2024", "13:00 PM", "next", "1 foo", "tuesday wednesday", "Feb 30", "2024-01-01 12:00 AM PM" }) |bad| {
        try testing.expectEqual(@as(?i64, null), P.secs(bad));
    }
}

test "years under 1000 are padded by %F" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const a = arena_state.allocator();
    try testing.expectEqualStrings("0001-01-01", try fmtAt(a, .utc, -62135596800, "%F"));
    try testing.expectEqualStrings("-0001-12-31", try fmtAt(a, .utc, -62167219201, "%F"));
    try testing.expectEqualStrings("10000-01-01", try fmtAt(a, .utc, 253402300800, "%F"));
}

test "date's cases" {
    try @import("casetest.zig").run(@embedFile("testdata/date.cases"), &run);
}
