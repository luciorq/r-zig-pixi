//! Time zones for date: the civil calendar, POSIX TZ strings
//! ("EST5EDT,M3.2.0,M11.1.0", "<+03>-3"), and TZif files (std.tz),
//! with the footer rule of a file used after its last transition.
//!
//! `load` picks the zone as C does from the TZ variable: unset is the
//! system's /etc/localtime (unix), empty is UTC, a name is a file below the
//! zoneinfo directories (a leading `:` is dropped), anything else is read
//! as a POSIX TZ string; text that is none of these is UTC under the
//! letters it starts with, as glibc does. Windows has no zone files here:
//! only TZ strings count there and the rest is UTC (the system's zone is
//! not read).
const std = @import("std");
const builtin = @import("builtin");
const Io = std.Io;
const Allocator = std.mem.Allocator;

pub const Info = struct { offset: i32, abbr: []const u8, dst: bool = false };

// ---- the calendar -------------------------------------------------------

pub fn daysFromCivil(y_in: i64, m: i64, d: i64) i64 {
    const y = if (m <= 2) y_in - 1 else y_in;
    const era = @divFloor(y, 400);
    const yoe = y - era * 400;
    const mp = @mod(m + 9, 12);
    const doy = @divFloor(153 * mp + 2, 5) + d - 1;
    const doe = yoe * 365 + @divFloor(yoe, 4) - @divFloor(yoe, 100) + doy;
    return era * 146097 + doe - 719468;
}

pub const Civil = struct { y: i64, m: u8, d: u8 };

pub fn civilFromDays(z_in: i64) Civil {
    const z = z_in + 719468;
    const era = @divFloor(z, 146097);
    const doe = z - era * 146097;
    const yoe = @divFloor(doe - @divFloor(doe, 1460) + @divFloor(doe, 36524) - @divFloor(doe, 146096), 365);
    const y = yoe + era * 400;
    const doy = doe - (365 * yoe + @divFloor(yoe, 4) - @divFloor(yoe, 100));
    const mp = @divFloor(5 * doy + 2, 153);
    const d = doy - @divFloor(153 * mp + 2, 5) + 1;
    const m = if (mp < 10) mp + 3 else mp - 9;
    return .{ .y = if (m <= 2) y + 1 else y, .m = @intCast(m), .d = @intCast(d) };
}

pub fn isLeap(y: i64) bool {
    return @mod(y, 4) == 0 and (@mod(y, 100) != 0 or @mod(y, 400) == 0);
}

pub fn daysInMonth(y: i64, m: u8) u8 {
    return switch (m) {
        2 => if (isLeap(y)) 29 else 28,
        4, 6, 9, 11 => 30,
        else => 31,
    };
}

// ---- POSIX TZ strings ---------------------------------------------------

pub const Rule = struct {
    kind: enum { m, j, n } = .m,
    month: u8 = 0,
    week: u8 = 0,
    day: u16 = 0,
    time: i32 = 7200,

    /// Seconds since the epoch (as if UTC) of the rule's moment in `year`.
    fn local(r: Rule, year: i64) i64 {
        const jan1 = daysFromCivil(year, 1, 1);
        const day: i64 = switch (r.kind) {
            .j => jan1 + @as(i64, r.day) - 1 + @intFromBool(isLeap(year) and r.day >= 60),
            .n => jan1 + r.day,
            .m => blk: {
                const first = daysFromCivil(year, r.month, 1);
                const dow1 = @mod(first + 4, 7); // 1970-01-01 was a Thursday
                var d: i64 = 1 + @mod(@as(i64, r.day) - dow1 + 7, 7) + (@as(i64, r.week) - 1) * 7;
                if (d > daysInMonth(year, r.month)) d -= 7;
                break :blk first + d - 1;
            },
        };
        return day * 86400 + r.time;
    }
};

pub const Posix = struct {
    std_abbr: []const u8,
    std_off: i32,
    dst_abbr: ?[]const u8 = null,
    dst_off: i32 = 0,
    start: Rule = .{},
    end: Rule = .{},

    pub fn infoAt(p: Posix, ts: i64) Info {
        const dst_abbr = p.dst_abbr orelse return .{ .offset = p.std_off, .abbr = p.std_abbr };
        const year = civilFromDays(@divFloor(ts + p.std_off, 86400)).y;
        const start = p.start.local(year) - p.std_off;
        const end = p.end.local(year) - p.dst_off;
        const in_dst = if (start < end) ts >= start and ts < end else !(ts >= end and ts < start);
        if (in_dst) return .{ .offset = p.dst_off, .abbr = dst_abbr, .dst = true };
        return .{ .offset = p.std_off, .abbr = p.std_abbr };
    }
};

const Scan = struct {
    s: []const u8,
    i: usize = 0,

    fn peek(self: *Scan) ?u8 {
        return if (self.i < self.s.len) self.s[self.i] else null;
    }

    fn name(self: *Scan) ?[]const u8 {
        const start = self.i;
        if (self.peek() == '<') {
            self.i += 1;
            const b = self.i;
            while (self.peek()) |c| : (self.i += 1) {
                if (c == '>') {
                    const n = self.s[b..self.i];
                    self.i += 1;
                    return if (n.len >= 3 or n.len > 0) n else null;
                }
                if (!(std.ascii.isAlphanumeric(c) or c == '+' or c == '-')) return null;
            }
            return null;
        }
        while (self.peek()) |c| : (self.i += 1) if (!std.ascii.isAlphabetic(c)) break;
        return if (self.i - start >= 3) self.s[start..self.i] else null;
    }

    fn number(self: *Scan, max_digits: usize) ?u32 {
        var v: u32 = 0;
        var n: usize = 0;
        while (self.peek()) |c| : (self.i += 1) {
            if (!std.ascii.isDigit(c) or n == max_digits) break;
            v = v * 10 + (c - '0');
            n += 1;
        }
        return if (n == 0) null else v;
    }

    /// [+-]hh[:mm[:ss]] in seconds.
    fn hms(self: *Scan) ?i32 {
        var sign: i32 = 1;
        if (self.peek() == '+') self.i += 1 else if (self.peek() == '-') {
            sign = -1;
            self.i += 1;
        }
        const h = self.number(3) orelse return null;
        var total: i32 = @as(i32, @intCast(h)) * 3600;
        if (self.peek() == ':') {
            self.i += 1;
            const m = self.number(2) orelse return null;
            total += @as(i32, @intCast(m)) * 60;
            if (self.peek() == ':') {
                self.i += 1;
                const sec = self.number(2) orelse return null;
                total += @intCast(sec);
            }
        }
        return sign * total;
    }

    fn rule(self: *Scan) ?Rule {
        var r: Rule = .{};
        if (self.peek() == 'M') {
            self.i += 1;
            const m = self.number(2) orelse return null;
            if (self.peek() != '.') return null;
            self.i += 1;
            const w = self.number(1) orelse return null;
            if (self.peek() != '.') return null;
            self.i += 1;
            const d = self.number(1) orelse return null;
            if (m < 1 or m > 12 or w < 1 or w > 5 or d > 6) return null;
            r = .{ .kind = .m, .month = @intCast(m), .week = @intCast(w), .day = @intCast(d) };
        } else if (self.peek() == 'J') {
            self.i += 1;
            const n = self.number(3) orelse return null;
            if (n < 1 or n > 365) return null;
            r = .{ .kind = .j, .day = @intCast(n) };
        } else {
            const n = self.number(3) orelse return null;
            if (n > 365) return null;
            r = .{ .kind = .n, .day = @intCast(n) };
        }
        if (self.peek() == '/') {
            self.i += 1;
            r.time = self.hms() orelse return null;
        }
        return r;
    }
};

/// A POSIX TZ string, or null when it is not one.
pub fn parsePosix(s: []const u8) ?Posix {
    var sc: Scan = .{ .s = s };
    const std_abbr = sc.name() orelse return null;
    const std_west = sc.hms() orelse return null;
    var p: Posix = .{ .std_abbr = std_abbr, .std_off = -std_west };
    if (sc.i == s.len) return p;
    p.dst_abbr = sc.name() orelse return null;
    p.dst_off = p.std_off + 3600;
    if (sc.peek() != null and sc.peek() != ',') p.dst_off = -(sc.hms() orelse return null);
    // without rules: the United States's
    p.start = .{ .kind = .m, .month = 3, .week = 2, .day = 0 };
    p.end = .{ .kind = .m, .month = 11, .week = 1, .day = 0 };
    if (sc.peek() == ',') {
        sc.i += 1;
        p.start = sc.rule() orelse return null;
        if (sc.peek() != ',') return null;
        sc.i += 1;
        p.end = sc.rule() orelse return null;
    }
    if (sc.i != s.len) return null;
    return p;
}

// ---- zones --------------------------------------------------------------

pub const Zone = union(enum) {
    fixed: Info,
    posix: Posix,
    tzif: struct { tz: std.tz.Tz, footer: ?Posix },

    pub const utc: Zone = .{ .fixed = .{ .offset = 0, .abbr = "UTC" } };

    /// The offset, abbreviation and DST flag in force at `ts`.
    pub fn at(z: Zone, ts: i64) Info {
        switch (z) {
            .fixed => |f| return f,
            .posix => |p| return p.infoAt(ts),
            .tzif => |t| {
                const tr = t.tz.transitions;
                if (tr.len == 0) {
                    if (t.footer) |f| return f.infoAt(ts);
                    return info(&t.tz.timetypes[0]);
                }
                if (ts < tr[0].ts) return info(firstStandard(t.tz));
                // the last transition at or before ts
                var lo: usize = 0;
                var hi: usize = tr.len;
                while (lo + 1 < hi) {
                    const mid = (lo + hi) / 2;
                    if (tr[mid].ts <= ts) lo = mid else hi = mid;
                }
                if (lo == tr.len - 1) if (t.footer) |f| return f.infoAt(ts);
                return info(tr[lo].timetype);
            },
        }
    }

    /// The instant a local clock reading (seconds as if UTC) is at: the
    /// earlier of two when the clock repeats, null when it never shows it.
    pub fn localToUtc(z: Zone, local: i64) ?i64 {
        const a = z.at(local - 86400).offset;
        const b = z.at(local + 86400).offset;
        var best: ?i64 = null;
        for ([_]i32{ a, b }) |off| {
            const t = local - off;
            if (z.at(t).offset == off and (best == null or t < best.?)) best = t;
        }
        return best;
    }

    /// Like `localToUtc`, but a reading the clock never shows (it was
    /// skipped by a change forward) is read with the offset from before the
    /// change, as mktime does: 02:30 in a gap that skips 02:00-03:00 is 03:30.
    pub fn localToUtcForward(z: Zone, local: i64) i64 {
        return z.localToUtc(local) orelse local - z.at(local - 86400).offset;
    }
};

fn info(t: *const std.tz.Timetype) Info {
    return .{ .offset = t.offset, .abbr = t.name(), .dst = t.isDst() };
}

fn firstStandard(tz: std.tz.Tz) *const std.tz.Timetype {
    for (tz.timetypes) |*t| if (!t.isDst()) return t;
    return &tz.timetypes[0];
}

/// A TZif file's bytes as a zone.
pub fn parseTzif(arena: Allocator, bytes: []const u8) ?Zone {
    var r: Io.Reader = .fixed(bytes);
    const tz = std.tz.Tz.parse(arena, &r) catch return null;
    const footer: ?Posix = if (tz.footer) |f| parsePosix(f) else null;
    return .{ .tzif = .{ .tz = tz, .footer = footer } };
}

const zoneinfo_dirs = [_][]const u8{ "/usr/share/zoneinfo/", "/usr/lib/zoneinfo/", "/usr/share/lib/zoneinfo/", "/var/db/timezone/zoneinfo/" };

fn readZoneFile(arena: Allocator, io: Io, cwd: Io.Dir, path: []const u8) ?Zone {
    const bytes = cwd.readFileAlloc(io, path, arena, .limited(1 << 20)) catch return null;
    return parseTzif(arena, bytes);
}

/// The zone the TZ variable's value (null when unset) names.
pub fn load(arena: Allocator, io: Io, cwd: Io.Dir, tz_env: ?[]const u8) Zone {
    const tz = tz_env orelse {
        if (builtin.os.tag == .windows) return .utc;
        return readZoneFile(arena, io, cwd, "/etc/localtime") orelse .utc;
    };
    if (tz.len == 0) return .utc;
    const name = if (tz[0] == ':') tz[1..] else tz;
    if (builtin.os.tag != .windows and name.len > 0) {
        if (std.fs.path.isAbsolute(name)) {
            if (readZoneFile(arena, io, cwd, name)) |z| return z;
        } else if (std.mem.indexOf(u8, name, "..") == null) {
            for (zoneinfo_dirs) |dir| {
                const path = std.mem.concat(arena, u8, &.{ dir, name }) catch continue;
                if (readZoneFile(arena, io, cwd, path)) |z| return z;
            }
        }
    }
    if (parsePosix(name)) |p| return .{ .posix = p };
    var n: usize = 0;
    while (n < name.len and std.ascii.isAlphabetic(name[n])) n += 1;
    return .{ .fixed = .{ .offset = 0, .abbr = if (n >= 3) name[0..n] else "UTC" } };
}

const testing = std.testing;

test "calendar" {
    try testing.expectEqual(@as(i64, 0), daysFromCivil(1970, 1, 1));
    try testing.expectEqual(@as(i64, 19782), daysFromCivil(2024, 2, 29));
    try testing.expectEqual(@as(i64, -719162), daysFromCivil(1, 1, 1));
    const c = civilFromDays(19782);
    try testing.expectEqual(@as(i64, 2024), c.y);
    try testing.expectEqual(@as(u8, 2), c.m);
    try testing.expectEqual(@as(u8, 29), c.d);
    var z: i64 = -800000;
    while (z < 800000) : (z += 997) {
        const cv = civilFromDays(z);
        try testing.expectEqual(z, daysFromCivil(cv.y, cv.m, cv.d));
    }
    try testing.expect(isLeap(2000) and !isLeap(1900) and isLeap(2024) and !isLeap(2023));
}

test "POSIX strings" {
    const ny = parsePosix("EST5EDT,M3.2.0,M11.1.0").?;
    try testing.expectEqual(@as(i32, -18000), ny.std_off);
    try testing.expectEqual(@as(i32, -14400), ny.dst_off);
    // 2023-07-01 12:00 UTC is in DST, 2023-12-01 is not
    try testing.expect(ny.infoAt(1688212800).dst);
    try testing.expect(!ny.infoAt(1701432000).dst);
    // 2023-03-12 06:59:59 UTC is the last second of EST; 07:00:00 is EDT
    try testing.expectEqualStrings("EST", ny.infoAt(1678604399).abbr);
    try testing.expectEqualStrings("EDT", ny.infoAt(1678604400).abbr);
    // 2023-11-05 05:59:59 UTC is EDT, 06:00:00 is EST
    try testing.expectEqualStrings("EDT", ny.infoAt(1699163999).abbr);
    try testing.expectEqualStrings("EST", ny.infoAt(1699164000).abbr);
    // the default rules are the US ones
    try testing.expectEqualStrings("EDT", parsePosix("EST5EDT").?.infoAt(1688212800).abbr);
    // a quoted name and no DST
    const p = parsePosix("<+0530>-5:30").?;
    try testing.expectEqual(@as(i32, 19800), p.std_off);
    try testing.expectEqualStrings("+0530", p.std_abbr);
    // the southern hemisphere
    const syd = parsePosix("AEST-10AEDT,M10.1.0,M4.1.0/3").?;
    try testing.expect(syd.infoAt(1704067200).dst); // 2024-01-01
    try testing.expect(!syd.infoAt(1688212800).dst); // 2023-07-01
    // times beyond 24 hours and Julian days
    const j = parsePosix("XYZ0DST,J60/-1,300/25").?;
    try testing.expectEqual(@as(i32, -3600), j.start.time);
    try testing.expectEqual(@as(i32, 90000), j.end.time);
    // not TZ strings
    try testing.expect(parsePosix("") == null);
    try testing.expect(parsePosix("UTC") == null);
    try testing.expect(parsePosix("EST") == null);
    try testing.expect(parsePosix("EST5EDT,M13.1.0,M11.1.0") == null);
    try testing.expect(parsePosix("EST5EDT,M3.2.0") == null);
    try testing.expect(parsePosix("America/New_York") == null);
    try testing.expectEqual(@as(i32, 0), parsePosix("UTC0").?.std_off);
}

test "load: names that are no file" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const a = arena_state.allocator();
    const io = testing.io;
    const cwd = Io.Dir.cwd();
    try testing.expectEqualStrings("UTC", load(a, io, cwd, "").at(0).abbr);
    try testing.expectEqualStrings("Foo", load(a, io, cwd, "Foo/Bar-nowhere").at(0).abbr);
    try testing.expectEqualStrings("UTC", load(a, io, cwd, "x").at(0).abbr);
    const z = load(a, io, cwd, "EST5EDT,M3.2.0,M11.1.0");
    try testing.expectEqual(@as(i32, -14400), z.at(1688212800).offset);
    // local to UTC: a gap has no answer, a repeated hour the first
    try testing.expectEqual(@as(?i64, null), z.localToUtc(1678604400 - 18000 + 1800)); // 2023-03-12 02:30
    try testing.expectEqual(@as(i64, 1678606200), z.localToUtcForward(1678604400 - 18000 + 1800)); // 02:30 in the gap is 03:30 EDT
    try testing.expectEqual(@as(?i64, 1699162200), z.localToUtc(1699147800)); // 2023-11-05 01:30, first as EDT
    try testing.expectEqual(@as(?i64, 1688212800), z.localToUtc(1688212800 - 14400));
}

test "Windows: only TZ strings count, a zone name is UTC under its letters, unset is UTC" {
    if (builtin.os.tag != .windows) return error.SkipZigTest;
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const a = arena_state.allocator();
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const io = testing.io;
    try testing.expectEqualStrings("UTC", load(a, io, tmp.dir, null).at(0).abbr);
    try testing.expectEqualStrings("UTC", load(a, io, tmp.dir, "").at(0).abbr);
    const ny = load(a, io, tmp.dir, "EST5EDT,M3.2.0,M11.1.0");
    try testing.expectEqualStrings("EDT", ny.at(1688212800).abbr);
    const named = load(a, io, tmp.dir, "America/New_York");
    try testing.expectEqual(@as(i32, 0), named.at(1688212800).offset);
    try testing.expectEqualStrings("America", named.at(1688212800).abbr);
}
