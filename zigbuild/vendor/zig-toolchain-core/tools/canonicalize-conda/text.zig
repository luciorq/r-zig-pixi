//! The text rewrites of info/about.json and
//! info/recipe/rendered_recipe.yaml: canonicalize-conda.py's
//! rewrite_text, sort_unordered_maps, sort_resolved_lists and
//! reduce_record, on UTF-8 bytes.
//!
//! Python works on str (code points); this works on the UTF-8 bytes,
//! which gives the same result: a replacement or sort of valid UTF-8 is
//! the same on either, and indentation is counted in code points, as
//! Python's len() does. Python's `\s` (and str.strip) is its Unicode
//! whitespace set (`isspace`, below). `\d` is ASCII 0-9 here, where
//! Python also takes other Unicode decimal digits; rattler-build writes
//! ASCII digits in the fields these patterns read.
const std = @import("std");
const mem = std.mem;
const Allocator = mem.Allocator;

pub const Map = struct { old: []const u8, new: []const u8 };

/// The (old, new) pairs of every --map OLD=NEW, as the reference's main()
/// builds them: OLD without trailing '/' or '\', in its own spelling,
/// with '\' as '/' and with '\' doubled, each also as a file:/// URL;
/// longest OLD first (stable, so equal lengths keep this order).
/// error.BadMap for a value with no '=' or an empty OLD.
pub fn parseMaps(a: Allocator, args: []const []const u8) ![]Map {
    var out: std.ArrayList(Map) = .empty;
    for (args) |m| {
        const eq = mem.indexOfScalar(u8, m, '=') orelse return error.BadMap;
        if (eq == 0) return error.BadMap;
        const old = mem.trimEnd(u8, m[0..eq], "/\\");
        // an OLD of only '/' and '\' leaves nothing to replace: the
        // reference would insert NEW between every character
        if (old.len == 0) return error.BadMap;
        const new = m[eq + 1 ..];
        const forms = [_][]const u8{
            old,
            try replaceAll(a, old, "\\", "/"),
            try replaceAll(a, old, "\\", "\\\\"),
        };
        for (forms, 0..) |f, i| {
            // a set in the reference: each spelling once
            var seen = false;
            for (forms[0..i]) |g| seen = seen or mem.eql(u8, f, g);
            if (seen) continue;
            try out.append(a, .{
                .old = try mem.concat(a, u8, &.{ "file:///", mem.trimStart(u8, f, "/") }),
                .new = try mem.concat(a, u8, &.{ "file://", new }),
            });
            try out.append(a, .{ .old = f, .new = new });
        }
    }
    // stable (insertion sort; the list is short), as Python's sort
    const ms = out.items;
    var i: usize = 1;
    while (i < ms.len) : (i += 1) {
        const x = ms[i];
        var j = i;
        while (j > 0 and ms[j - 1].old.len < x.old.len) : (j -= 1) ms[j] = ms[j - 1];
        ms[j] = x;
    }
    return ms;
}

pub fn replaceAll(a: Allocator, s: []const u8, old: []const u8, new: []const u8) ![]u8 {
    if (old.len == 0) return a.dupe(u8, s);
    return mem.replaceOwned(u8, a, s, old, new);
}

/// Python's str.isspace / re's `\s` for one code point.
pub fn isSpace(c: u21) bool {
    return switch (c) {
        '\t', '\n', 0x0b, 0x0c, '\r', 0x1c, 0x1d, 0x1e, 0x1f, ' ', 0x85, 0xa0, 0x1680, 0x2028, 0x2029, 0x202f, 0x205f, 0x3000 => true,
        0x2000...0x200a => true,
        else => false,
    };
}

/// The code point at s[i] and its length in bytes; an invalid byte is
/// one code point of one byte (the input is valid UTF-8: checked before).
fn cpAt(s: []const u8, i: usize) struct { c: u21, n: usize } {
    const n = std.unicode.utf8ByteSequenceLength(s[i]) catch return .{ .c = 0xfffd, .n = 1 };
    if (i + n > s.len) return .{ .c = 0xfffd, .n = 1 };
    const c = std.unicode.utf8Decode(s[i..][0..n]) catch return .{ .c = 0xfffd, .n = 1 };
    return .{ .c = c, .n = n };
}

/// Leading whitespace: its length in code points and in bytes.
const Lead = struct { cps: usize, bytes: usize };
fn lead(s: []const u8) Lead {
    var i: usize = 0;
    var cps: usize = 0;
    while (i < s.len) {
        const x = cpAt(s, i);
        if (!isSpace(x.c)) break;
        i += x.n;
        cps += 1;
    }
    return .{ .cps = cps, .bytes = i };
}

fn lstrip(s: []const u8) []const u8 {
    return s[lead(s).bytes..];
}

/// s holds only whitespace (or nothing): Python's `not s.strip()`
fn blank(s: []const u8) bool {
    return lead(s).bytes == s.len;
}

/// `^(\s*)KEY:\s*$` on one line: the indent in code points, or null.
fn keyLine(line: []const u8, key: []const u8) ?usize {
    const l = lead(line);
    const rest = line[l.bytes..];
    if (!mem.startsWith(u8, rest, key)) return null;
    if (rest.len == key.len or rest[key.len] != ':') return null;
    if (!blank(rest[key.len + 1 ..])) return null;
    return l.cps;
}

fn isDigit(c: u8) bool {
    return c >= '0' and c <= '9';
}

/// rewrite_text for info/about.json and info/recipe/rendered_recipe.yaml
/// (`yaml`: the second); text is valid UTF-8.
pub fn rewrite(a: Allocator, text: []const u8, maps: []const Map, epoch: u64, yaml: bool) ![]u8 {
    var t: []const u8 = text;
    for (maps) |m| t = try replaceAll(a, t, m.old, m.new);
    t = try dropBuildDirTime(a, t);
    t = try collapsePlacehold(a, t);
    if (yaml) {
        var lines: std.ArrayList([]const u8) = .empty;
        var it = mem.splitScalar(u8, t, '\n');
        while (it.next()) |l| try lines.append(a, l);
        try sortUnorderedMaps(a, &lines);
        try sortResolvedLists(a, &lines);
        try sortRunLists(a, &lines);
        try stripVirtualVersions(a, lines.items);
        try dropCuda(a, &lines);
        try setTimestamps(a, lines.items, epoch);
        t = try mem.join(a, "\n", lines.items);
    }
    return a.dupe(u8, t);
}

/// `(rattler-build_[A-Za-z0-9._-]+?)_\d{9,}(?=[/\s\\]|$)` (multiline) ->
/// the group: the build time leaves build-directory names.
fn dropBuildDirTime(a: Allocator, t: []const u8) ![]const u8 {
    const lit = "rattler-build_";
    var out: std.ArrayList(u8) = .empty;
    var i: usize = 0; // copied up to here
    var p: usize = 0; // next match attempt
    while (mem.indexOfPos(u8, t, p, lit)) |s| {
        const g0 = s + lit.len;
        var k = g0;
        var end: ?struct { g: usize, e: usize } = null;
        // the lazy group: the first '_' (with at least one group character
        // before it) that starts _\d{9,} followed by the lookahead
        while (k < t.len and isGroupChar(t[k])) : (k += 1) {
            if (k > g0 and t[k] == '_') {
                var d = k + 1;
                while (d < t.len and isDigit(t[d])) d += 1;
                if (d - (k + 1) >= 9 and lookahead(t, d)) {
                    end = .{ .g = k, .e = d };
                    break;
                }
            }
        }
        if (end) |m| {
            try out.appendSlice(a, t[i..m.g]);
            i = m.e;
            p = m.e;
        } else p = s + 1;
    }
    try out.appendSlice(a, t[i..]);
    return out.items;
}

fn isGroupChar(c: u8) bool {
    return std.ascii.isAlphanumeric(c) or c == '.' or c == '_' or c == '-';
}

/// `(?=[/\s\\]|$)` in multiline mode at t[d]
fn lookahead(t: []const u8, d: usize) bool {
    if (d == t.len) return true;
    if (t[d] == '/' or t[d] == '\\') return true;
    return isSpace(cpAt(t, d).c);
}

/// `host_env_placehold[_placehold]*` -> host_env_placehold
fn collapsePlacehold(a: Allocator, t: []const u8) ![]const u8 {
    const lit = "host_env_placehold";
    var out: std.ArrayList(u8) = .empty;
    var i: usize = 0;
    while (mem.indexOfPos(u8, t, i, lit)) |s| {
        try out.appendSlice(a, t[i..s]);
        try out.appendSlice(a, lit);
        var e = s + lit.len;
        while (e < t.len and mem.indexOfScalar(u8, "_placehold", t[e]) != null) e += 1;
        i = e;
    }
    try out.appendSlice(a, t[i..]);
    return out.items;
}

fn lessThanStr(_: void, x: []const u8, y: []const u8) bool {
    return mem.order(u8, x, y) == .lt;
}

/// sort_unordered_maps: the lines of each `library_to_package:` block
/// (deeper than the key, up to a blank line), sorted.
fn sortUnorderedMaps(a: Allocator, lines: *std.ArrayList([]const u8)) !void {
    _ = a;
    const ls = lines.items;
    var i: usize = 0;
    while (i < ls.len) {
        const ind = keyLine(ls[i], "library_to_package");
        i += 1;
        if (ind) |n| {
            const start = i;
            while (i < ls.len and !blank(ls[i]) and lead(ls[i]).cps > n) i += 1;
            mem.sort([]const u8, ls[start..i], {}, lessThanStr);
        }
    }
}

const Item = struct { lines: []const []const u8, key: []const u8 };

/// sort_resolved_lists: the items of each `resolved:` list, sorted by
/// their `fn:` (stable), each reduced by reduceRecord.
fn sortResolvedLists(a: Allocator, lines: *std.ArrayList([]const u8)) !void {
    const ls = lines.items;
    var out: std.ArrayList([]const u8) = .empty;
    var i: usize = 0;
    while (i < ls.len) {
        try out.append(a, ls[i]);
        const ind_opt = keyLine(ls[i], "resolved");
        i += 1;
        const ind = ind_opt orelse continue;
        var items: std.ArrayList(std.ArrayList([]const u8)) = .empty;
        var item_ind: ?usize = null;
        while (i < ls.len) {
            const ln = ls[i];
            const l = lead(ln).cps;
            if (blank(ln)) break;
            const dash = mem.startsWith(u8, lstrip(ln), "- ");
            if (item_ind == null and dash and ind <= l and l <= ind + 2) item_ind = l;
            if (item_ind) |n| {
                if (l == n and dash) {
                    var it: std.ArrayList([]const u8) = .empty;
                    try it.append(a, ln);
                    try items.append(a, it);
                    i += 1;
                    continue;
                }
                if (items.items.len > 0 and l > n) {
                    try items.items[items.items.len - 1].append(a, ln);
                    i += 1;
                    continue;
                }
            }
            break;
        }
        const keyed = try a.alloc(Item, items.items.len);
        for (items.items, keyed) |it, *k| k.* = .{ .lines = it.items, .key = try itemKey(a, it.items) };
        // Python's sorted() is stable
        stableSortItems(keyed);
        for (keyed) |k| try reduceRecord(a, &out, k.lines, item_ind.?);
    }
    lines.* = out;
}

fn stableSortItems(items: []Item) void {
    var i: usize = 1;
    while (i < items.len) : (i += 1) {
        const x = items[i];
        var j = i;
        while (j > 0 and mem.order(u8, items[j - 1].key, x.key) == .gt) : (j -= 1) items[j] = items[j - 1];
        items[j] = x;
    }
}

/// key(): the value of the first `^\s*-?\s*fn: (.*)$` line, else the
/// item's lines joined with "\n"
fn itemKey(a: Allocator, it: []const []const u8) ![]const u8 {
    for (it) |ln| {
        var s = lstrip(ln);
        if (s.len > 0 and s[0] == '-') s = lstrip(s[1..]);
        if (mem.startsWith(u8, s, "fn: ")) return s[4..];
    }
    return mem.join(a, "\n", it);
}

/// sort_run_lists: under the top-level `finalized_dependencies:` and
/// `finalized_cache_dependencies:`, the items of the `depends:` and
/// `constraints:` lists of each `run:` (indent 2), sorted by their lines
/// joined with "\n" (code point order, as Python's sorted). Run
/// requirements are sets; rattler-build writes the run exports in
/// hash-map order, which differs per build.
fn sortRunLists(a: Allocator, lines: *std.ArrayList([]const u8)) !void {
    const ls = lines.items;
    var out: std.ArrayList([]const u8) = .empty;
    var in_parent = false;
    var in_run = false;
    var i: usize = 0;
    while (i < ls.len) {
        const ln = ls[i];
        try out.append(a, ln);
        i += 1;
        const l = lead(ln).cps;
        if (!blank(ln) and l == 0) {
            in_parent = keyLine(ln, "finalized_dependencies") != null or keyLine(ln, "finalized_cache_dependencies") != null;
            in_run = false;
            continue;
        }
        if (!in_parent) continue;
        if (l == 2 and !blank(ln)) {
            in_run = keyLine(ln, "run") != null;
            continue;
        }
        if (!in_run) continue;
        const ind = keyLine(ln, "depends") orelse keyLine(ln, "constraints") orelse continue;
        var items: std.ArrayList(std.ArrayList([]const u8)) = .empty;
        var item_ind: ?usize = null;
        while (i < ls.len) {
            const nx = ls[i];
            const nl = lead(nx).cps;
            if (blank(nx)) break;
            const dash = mem.startsWith(u8, lstrip(nx), "- ");
            if (item_ind == null and dash and ind <= nl and nl <= ind + 2) item_ind = nl;
            if (item_ind) |n| {
                if (nl == n and dash) {
                    var it: std.ArrayList([]const u8) = .empty;
                    try it.append(a, nx);
                    try items.append(a, it);
                    i += 1;
                    continue;
                }
                if (items.items.len > 0 and nl > n) {
                    try items.items[items.items.len - 1].append(a, nx);
                    i += 1;
                    continue;
                }
            }
            break;
        }
        const keyed = try a.alloc(Item, items.items.len);
        for (items.items, keyed) |it, *k| k.* = .{ .lines = it.items, .key = try mem.join(a, "\n", it.items) };
        stableSortItems(keyed);
        for (keyed) |k| try out.appendSlice(a, k.lines);
    }
    lines.* = out;
}

const record_keep = [_][]const u8{ "name", "version", "build", "build_number", "subdir", "fn", "channel", "sha256", "md5", "size" };

/// `([A-Za-z0-9_]+):( |$)` at the start of s: the key, or null
fn fieldKey(s: []const u8) ?[]const u8 {
    var k: usize = 0;
    while (k < s.len and (std.ascii.isAlphanumeric(s[k]) or s[k] == '_')) k += 1;
    if (k == 0 or k == s.len or s[k] != ':') return null;
    if (k + 1 < s.len and s[k + 1] != ' ') return null;
    return s[0..k];
}

/// reduce_record: an item's fields (the first on its `- ` line, later
/// ones 2 deeper, deeper lines continue the field before); keeps the
/// identity fields. An item that is no record (a field without a key, or
/// no fn) stays as it is.
fn reduceRecord(a: Allocator, out: *std.ArrayList([]const u8), it: []const []const u8, item_ind: usize) !void {
    const Field = struct { first: []const u8, start: usize, end: usize };
    var fields: std.ArrayList(Field) = .empty;
    for (it, 0..) |ln, idx| {
        const l = lead(ln).cps;
        const st = lstrip(ln);
        if (l == item_ind and mem.startsWith(u8, st, "- ")) {
            try fields.append(a, .{ .first = st[2..], .start = idx, .end = idx + 1 });
        } else if (l == item_ind + 2 and !mem.startsWith(u8, st, "- ")) {
            try fields.append(a, .{ .first = st, .start = idx, .end = idx + 1 });
        } else {
            // the first line always opens a field (it is a `- ` line)
            fields.items[fields.items.len - 1].end = idx + 1;
        }
    }
    var has_fn = false;
    for (fields.items) |f| {
        const k = fieldKey(f.first) orelse return out.appendSlice(a, it);
        if (mem.eql(u8, k, "fn")) has_fn = true;
    }
    if (!has_fn) return out.appendSlice(a, it);
    const pad = try a.alloc(u8, item_ind);
    @memset(pad, ' ');
    var first = true;
    for (fields.items) |f| {
        const k = fieldKey(f.first).?;
        var keep = false;
        for (record_keep) |r| keep = keep or mem.eql(u8, k, r);
        if (!keep) continue;
        try out.append(a, try mem.concat(a, u8, &.{ pad, if (first) "- " else "  ", f.first }));
        first = false;
        try out.appendSlice(a, it[f.start + 1 .. f.end]);
    }
}

const virtual_names = [_][]const u8{ "unix", "linux", "glibc", "archspec", "osx", "win", "cuda" };

/// s is one or more non-whitespace code points: `\S+$`
fn nonSpaceRun(s: []const u8) bool {
    if (s.len == 0) return false;
    var i: usize = 0;
    while (i < s.len) {
        const x = cpAt(s, i);
        if (isSpace(x.c)) return false;
        i += x.n;
    }
    return true;
}

/// `(?m)^(\s*- __(?:unix|...|cuda))=\S+$` -> the name only. The
/// alternatives are tried in order (Python's alternation); a later one
/// can match where an earlier prefix fails the rest.
fn stripVirtualVersions(a: Allocator, lines: [][]const u8) !void {
    _ = a;
    for (lines) |*ln| {
        const l = lead(ln.*).bytes;
        const rest = ln.*[l..];
        if (!mem.startsWith(u8, rest, "- __")) continue;
        for (virtual_names) |n| {
            if (!mem.startsWith(u8, rest[4..], n)) continue;
            const e = l + 4 + n.len;
            if (e < ln.len and ln.*[e] == '=' and nonSpaceRun(ln.*[e + 1 ..])) {
                ln.* = ln.*[0..e];
                break;
            }
        }
    }
}

/// `(?m)^\s*- __cuda(?:_arch)?(?:=\S+)?\n` -> removed. The match starts
/// at the earliest line start whose `\s*` reaches the `-`, so blank lines
/// right before a removed line go with it. The last line (no "\n" after
/// it) never matches.
fn dropCuda(a: Allocator, lines: *std.ArrayList([]const u8)) !void {
    const ls = lines.items;
    var out: std.ArrayList([]const u8) = .empty;
    for (ls, 0..) |ln, idx| {
        if (idx + 1 < ls.len and isCudaLine(ln)) {
            // the blank lines just before it go too
            while (out.items.len > 0 and blank(out.items[out.items.len - 1])) _ = out.pop();
            continue;
        }
        try out.append(a, ln);
    }
    lines.* = out;
}

fn isCudaLine(ln: []const u8) bool {
    const l = lead(ln).bytes;
    var r = ln[l..];
    if (!mem.startsWith(u8, r, "- __cuda")) return false;
    r = r["- __cuda".len..];
    // without _arch, "_arch..." cannot pass cudaTail: no backtracking needed
    if (mem.startsWith(u8, r, "_arch")) r = r["_arch".len..];
    return cudaTail(r);
}

/// `(?:=\S+)?` then the end of the line
fn cudaTail(r: []const u8) bool {
    if (r.len == 0) return true;
    return r[0] == '=' and nonSpaceRun(r[1..]);
}

/// `^(\s*timestamp: )\d{4}-\d\d-\d\dT[0-9:.]+Z$` -> the epoch (UTC,
/// %Y-%m-%dT%H:%M:%SZ); `^(\s*indexed_timestamp: )\d+$` -> epoch * 1000.
fn setTimestamps(a: Allocator, lines: [][]const u8, epoch: u64) !void {
    var iso_buf: [32]u8 = undefined;
    const iso = isoTime(&iso_buf, epoch);
    for (lines) |*ln| {
        const l = lead(ln.*).bytes;
        const rest = ln.*[l..];
        if (mem.startsWith(u8, rest, "timestamp: ") and isIsoValue(rest["timestamp: ".len..])) {
            const head = ln.*[0 .. l + "timestamp: ".len];
            ln.* = try mem.concat(a, u8, &.{ head, iso });
        } else if (mem.startsWith(u8, rest, "indexed_timestamp: ")) {
            const v = rest["indexed_timestamp: ".len..];
            if (v.len > 0 and allDigits(v)) {
                const head = ln.*[0 .. l + "indexed_timestamp: ".len];
                ln.* = try std.fmt.allocPrint(a, "{s}{d}", .{ head, epoch * 1000 });
            }
        }
    }
}

fn allDigits(s: []const u8) bool {
    for (s) |c| if (!isDigit(c)) return false;
    return true;
}

/// `\d{4}-\d\d-\d\dT[0-9:.]+Z` and the end
fn isIsoValue(v: []const u8) bool {
    if (v.len < 13) return false;
    if (!allDigits(v[0..4]) or v[4] != '-' or !allDigits(v[5..7]) or v[7] != '-' or !allDigits(v[8..10]) or v[10] != 'T') return false;
    const tail = v[11..];
    if (tail.len < 2 or tail[tail.len - 1] != 'Z') return false;
    for (tail[0 .. tail.len - 1]) |c| if (!(isDigit(c) or c == ':' or c == '.')) return false;
    return true;
}

pub fn isoTime(buf: *[32]u8, epoch: u64) []const u8 {
    const es = std.time.epoch.EpochSeconds{ .secs = epoch };
    const day = es.getEpochDay().calculateYearDay();
    const md = day.calculateMonthDay();
    const ds = es.getDaySeconds();
    return std.fmt.bufPrint(buf, "{d:0>4}-{d:0>2}-{d:0>2}T{d:0>2}:{d:0>2}:{d:0>2}Z", .{
        day.year, md.month.numeric(), md.day_index + 1, ds.getHoursIntoDay(), ds.getMinutesIntoHour(), ds.getSecondsIntoMinute(),
    }) catch unreachable;
}

const testing = std.testing;

test isoTime {
    var b: [32]u8 = undefined;
    try testing.expectEqualStrings("2026-12-08T00:00:00Z", isoTime(&b, 1796688000));
    try testing.expectEqualStrings("1970-01-01T00:00:00Z", isoTime(&b, 0));
}

test "build-dir time and placehold padding" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    try testing.expectEqualStrings(
        "/o/bld/rattler-build_fixture_h0/work rattler-build_x-split\n",
        try rewrite(a, "/o/bld/rattler-build_fixture_h0_1797000000/work rattler-build_x-split_123456789\n", &.{}, 0, false),
    );
    // 8 digits, or not followed by / \ space or the end: kept
    try testing.expectEqualStrings("rattler-build_a_12345678/ rattler-build_a_123456789x", try rewrite(a, "rattler-build_a_12345678/ rattler-build_a_123456789x", &.{}, 0, false));
    try testing.expectEqualStrings("p/host_env_placehold/x", try rewrite(a, "p/host_env_placehold_placehold_pl/x", &.{}, 0, false));
}

test "maps: longest first, URL and Windows spellings" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const maps = try parseMaps(a, &.{ "/home/runner/work/x/o=/o", "C:\\b\\c\\=/c" });
    try testing.expectEqualStrings("file:///home/runner/work/x/o", maps[0].old);
    try testing.expectEqualStrings(
        "file:///o /o/a C:/c /c /c/d",
        try rewrite(a, "file:///home/runner/work/x/o /home/runner/work/x/o/a C:/c C:\\b\\c C:\\\\b\\\\c/d", maps, 0, false),
    );
    try testing.expectError(error.BadMap, parseMaps(a, &.{"x"}));
    try testing.expectError(error.BadMap, parseMaps(a, &.{"=x"}));
}

test "finalized run lists: items sorted, other lists kept" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const in =
        \\recipe:
        \\  requirements:
        \\    run:
        \\    - zlib
        \\    - abc
        \\finalized_dependencies:
        \\  run:
        \\    depends:
        \\    - spec: zig-zlib >=1.3
        \\      from: host
        \\      run_export: zig-zlib
        \\    - source: libgcc
        \\    - spec: llvm-openmp >=23
        \\      from: host
        \\    constraints:
        \\    - b >=1
        \\    - a >=1
        \\finalized_cache_dependencies:
        \\  host:
        \\    specs:
        \\    - z
        \\    - y
        \\  run:
        \\    depends:
        \\    - spec: zz
        \\    - spec: aa
        \\    constraints: []
        \\
    ;
    const want =
        \\recipe:
        \\  requirements:
        \\    run:
        \\    - zlib
        \\    - abc
        \\finalized_dependencies:
        \\  run:
        \\    depends:
        \\    - source: libgcc
        \\    - spec: llvm-openmp >=23
        \\      from: host
        \\    - spec: zig-zlib >=1.3
        \\      from: host
        \\      run_export: zig-zlib
        \\    constraints:
        \\    - a >=1
        \\    - b >=1
        \\finalized_cache_dependencies:
        \\  host:
        \\    specs:
        \\    - z
        \\    - y
        \\  run:
        \\    depends:
        \\    - spec: aa
        \\    - spec: zz
        \\    constraints: []
        \\
    ;
    try std.testing.expectEqualStrings(want, try rewrite(a, in, &.{}, 1796688000, true));
}
