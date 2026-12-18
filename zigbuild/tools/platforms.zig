//! The check that every place which writes the platform list out agrees
//! with the platform table, targets.zig's (T11 and T1 of the feat-wasm
//! review). One row per conda subdir; a place that names platforms by
//! another column (a CI runner, a config directory, a wheel tag) is read
//! through that column.
//!
//! The places, read as text from the repository's root:
//!   pixi.toml                 each `platforms = [...]` line, by section
//!   .github/workflows/*.yaml  each job's strategy matrix that names a
//!                             runner of the table (a matrix of other values,
//!                             or one from fromJSON, names none and is not a
//!                             platform list); an item's `name:` or
//!                             `platform:` must be its runner's row; each
//!                             `for s in <subdirs>` loop, where a cross
//!                             target's subdir (targets.cross) may stand
//!                             beside the table's
//!   recipe/recipe.yaml        each `target_platform == "<subdir>"`: a
//!                             subdir of the table, and an OS's subdirs as
//!                             often as each other (one condition per arch)
//!   compat/channel.py         ARCH (subdir to OS and arch) and PREFIX (the
//!                             OSes whose R_HOME is under Library/)
//!   scripts/make-wheel.py     PE_MACHINES, the Windows wheel tags
//!   scripts/release-assets.py PLATFORMS, subdir to archive type and wheel
//!                             tag
//!   zigbuild/config/          the config directories, `<config>-<variant>`
//!   zigbuild/config/contract.zig  its `platforms` list
//!
//! A place fails the check when it names a platform the table lacks, or
//! lacks one of the table's without an exception below that says why; an
//! exception whose place now has that platform fails too, so the list of
//! deliberate differences stays true. The repositories of libs-zig-pixi
//! (toolchain/src/target.zig) and flang-pixi (flang-rt-zig's recipe) keep
//! lists of their own, outside this check.
//!
//! Run from the repository's root (rzig-test, every platform):
//!   zig test zigbuild/tools/platforms.zig
const std = @import("std");
const mem = std.mem;
const Io = std.Io;
const testing = std.testing;
const targets = @import("rzig/targets.zig");

/// One row per conda subdir: targets.zig's table, which build.zig reads
/// too. The columns this check reads: subdir, channel_os and
/// channel_arch, config, runner, wheel, and library().
pub const Row = targets.Target;
pub const table = targets.table;

/// A deliberate difference: `place` lacks `subdir`, for `why`.
pub const Exception = struct { place: []const u8, subdir: []const u8, why: []const u8 };

pub const exceptions = [_]Exception{
    .{ .place = "pixi.toml [feature.openblas]", .subdir = "win-arm64", .why = "conda-forge's OpenBLAS 0.3.34 cannot detect the CPU on Windows ARM64 and R's make check fails with its generic kernels (pixi.toml, menu 38 a)" },
    .{ .place = ".github/workflows/gen-config.yaml job gen-config", .subdir = "linux-64", .why = "linux-x86_64's sets were captured locally; the workflow captures the others" },
    .{ .place = ".github/workflows/gen-config.yaml job gen-config", .subdir = "win-64", .why = "Windows has no configure: the win-* sets are R's gnuwin32 headers with the edits their PROVENANCE lists (gen-subst.sh refuses Windows)" },
    .{ .place = ".github/workflows/gen-config.yaml job gen-config", .subdir = "win-arm64", .why = "as win-64: one hand-written win-* set serves both arches" },
    .{ .place = ".github/workflows/repo.yaml job build", .subdir = "osx-64", .why = "the binary package repository holds linux binaries only (repo.yaml, b14-l5)" },
    .{ .place = ".github/workflows/repo.yaml job build", .subdir = "osx-arm64", .why = "the binary package repository holds linux binaries only (repo.yaml, b14-l5)" },
    .{ .place = ".github/workflows/repo.yaml job build", .subdir = "win-64", .why = "the binary package repository holds linux binaries only (repo.yaml, b14-l5)" },
    .{ .place = ".github/workflows/repo.yaml job build", .subdir = "win-arm64", .why = "the binary package repository holds linux binaries only (repo.yaml, b14-l5)" },
    .{ .place = ".github/workflows/repo.yaml job verify", .subdir = "osx-64", .why = "the binary package repository holds linux binaries only (repo.yaml, b14-l5)" },
    .{ .place = ".github/workflows/repo.yaml job verify", .subdir = "osx-arm64", .why = "the binary package repository holds linux binaries only (repo.yaml, b14-l5)" },
    .{ .place = ".github/workflows/repo.yaml job verify", .subdir = "win-64", .why = "the binary package repository holds linux binaries only (repo.yaml, b14-l5)" },
    .{ .place = ".github/workflows/repo.yaml job verify", .subdir = "win-arm64", .why = "the binary package repository holds linux binaries only (repo.yaml, b14-l5)" },
    .{ .place = "pixi.toml [feature.wasm]", .subdir = "linux-aarch64", .why = wasm_why },
    .{ .place = "pixi.toml [feature.wasm]", .subdir = "osx-64", .why = wasm_why },
    .{ .place = "pixi.toml [feature.wasm]", .subdir = "osx-arm64", .why = wasm_why },
    .{ .place = "pixi.toml [feature.wasm]", .subdir = "win-64", .why = wasm_why },
    .{ .place = "pixi.toml [feature.wasm]", .subdir = "win-arm64", .why = wasm_why },
};

const wasm_why = "the cross targets (targets.cross: emscripten-wasm32) are built on " ++ targets.cross_host ++ " only (wave 19 S11-D2, S11-D7)";

/// The rows a name selects in one column; none when it is not that
/// column's.
fn bySubdir(name: []const u8) ?usize {
    for (table, 0..) |r, i| if (mem.eql(u8, r.subdir, name)) return i;
    return null;
}

fn byRunner(name: []const u8) ?usize {
    for (table, 0..) |r, i| if (mem.eql(u8, r.runner, name)) return i;
    return null;
}

/// A set of rows (bit i: table[i]).
const Set = u8;

fn configSet(name: []const u8) Set {
    var s: Set = 0;
    for (table, 0..) |r, i| if (mem.eql(u8, r.config, name)) {
        s |= @as(Set, 1) << @intCast(i);
    };
    return s;
}

const all: Set = (1 << table.len) - 1;

/// One place's reading: the rows it names, and what it names that is no
/// row (or a mismatch inside it).
const Place = struct {
    name: []const u8,
    rows: Set = 0,
    bad: std.ArrayList([]const u8) = .empty,
};

const Reader = struct {
    arena: mem.Allocator,
    io: Io,
    places: std.ArrayList(Place) = .empty,
    /// problems that belong to no one place
    errors: std.ArrayList([]const u8) = .empty,

    fn read(r: *Reader, path: []const u8) ![]const u8 {
        return Io.Dir.cwd().readFileAlloc(r.io, path, r.arena, .limited(8 * 1024 * 1024));
    }

    fn add(r: *Reader, name: []const u8) !*Place {
        try r.places.append(r.arena, .{ .name = name });
        return &r.places.items[r.places.items.len - 1];
    }

    fn fail(r: *Reader, comptime f: []const u8, args: anytype) !void {
        try r.errors.append(r.arena, try std.fmt.allocPrint(r.arena, f, args));
    }
};

fn badName(r: *Reader, p: *Place, comptime f: []const u8, args: anytype) !void {
    try p.bad.append(r.arena, try std.fmt.allocPrint(r.arena, f, args));
}

/// The double-quoted strings of a line, in order.
fn quoted(arena: mem.Allocator, line: []const u8) ![]const []const u8 {
    var out: std.ArrayList([]const u8) = .empty;
    var i: usize = 0;
    while (mem.indexOfScalarPos(u8, line, i, '"')) |a| {
        const b = mem.indexOfScalarPos(u8, line, a + 1, '"') orelse break;
        try out.append(arena, line[a + 1 .. b]);
        i = b + 1;
    }
    return out.items;
}

fn addSubdir(r: *Reader, p: *Place, name: []const u8) !void {
    if (bySubdir(name)) |i| p.rows |= @as(Set, 1) << @intCast(i) else try badName(r, p, "names {s}, no subdir of the table", .{name});
}

fn readPixi(r: *Reader) !void {
    const text = try r.read("pixi.toml");
    var section: []const u8 = "";
    var lines = mem.splitScalar(u8, text, '\n');
    while (lines.next()) |raw| {
        const line = mem.trimEnd(u8, raw, "\r");
        if (mem.startsWith(u8, line, "[")) section = line;
        if (!mem.startsWith(u8, line, "platforms = [")) continue;
        const p = try r.add(try std.fmt.allocPrint(r.arena, "pixi.toml {s}", .{section}));
        for (try quoted(r.arena, line)) |q| try addSubdir(r, p, q);
    }
}

/// A line without its `#` comment (one at the start, or after a space).
fn uncomment(line: []const u8) []const u8 {
    if (mem.startsWith(u8, mem.trimStart(u8, line, " "), "#")) return "";
    return if (mem.indexOf(u8, line, " #")) |i| line[0..i] else line;
}

fn indentOf(line: []const u8) usize {
    return line.len - mem.trimStart(u8, line, " ").len;
}

/// The runners a line names, as whole words (`ubuntu-26.04` is not a
/// prefix of `ubuntu-26.04-arm`).
fn runnersIn(line: []const u8) Set {
    var s: Set = 0;
    var it = mem.tokenizeAny(u8, line, " \t,[]{}\"'|:()");
    while (it.next()) |w| if (byRunner(w)) |i| {
        s |= @as(Set, 1) << @intCast(i);
    };
    return s;
}

/// The value of `key:` in a matrix item's text (`- name: x`, `{ os: a,
/// platform: b }`), or null.
fn itemValue(text: []const u8, key: []const u8) ?[]const u8 {
    var it = mem.tokenizeAny(u8, text, " \t,{}");
    while (it.next()) |w| {
        if (w.len == key.len + 1 and mem.startsWith(u8, w, key) and w[key.len] == ':') {
            const v = it.next() orelse return null;
            return mem.trim(u8, v, "\"'");
        }
    }
    return null;
}

fn checkItem(r: *Reader, p: *Place, item: []const u8) !void {
    const runners = runnersIn(item);
    if (@popCount(runners) != 1) return;
    const row = table[@ctz(runners)];
    inline for (.{ "name", "platform" }) |key| if (itemValue(item, key)) |v| {
        if (bySubdir(v)) |i| {
            if (!mem.eql(u8, table[i].subdir, row.subdir)) try badName(r, p, "{s}: {s} on {s}, whose row is {s}", .{ key, v, row.runner, row.subdir });
        } else if (configSet(v) != 0) {
            if (!mem.eql(u8, v, row.config)) try badName(r, p, "{s}: {s} on {s}, whose config is {s}", .{ key, v, row.runner, row.config });
        }
    };
}

fn readWorkflow(r: *Reader, file: []const u8) !void {
    const path = try std.fmt.allocPrint(r.arena, ".github/workflows/{s}", .{file});
    const text = try r.read(path);
    var lines: std.ArrayList([]const u8) = .empty;
    var split = mem.splitScalar(u8, text, '\n');
    while (split.next()) |raw| try lines.append(r.arena, mem.trimEnd(u8, raw, "\r"));
    const ls = lines.items;
    var in_jobs = false;
    var job: []const u8 = "";
    var i: usize = 0;
    while (i < ls.len) : (i += 1) {
        const line = ls[i];
        if (mem.eql(u8, line, "jobs:")) in_jobs = true;
        if (in_jobs and indentOf(line) == 2 and mem.endsWith(u8, line, ":") and line.len > 3 and line[2] != '#') job = line[2 .. line.len - 1];
        // `for s in <subdirs>; do`
        if (mem.indexOf(u8, line, "for s in ")) |at| {
            const rest = line[at + "for s in ".len ..];
            const end = mem.indexOfScalar(u8, rest, ';') orelse rest.len;
            const p = try r.add(try std.fmt.allocPrint(r.arena, "{s}:{d} for s in", .{ path, i + 1 }));
            var it = mem.tokenizeScalar(u8, rest[0..end], ' ');
            // a cross target's subdir: not a platform of the table
            while (it.next()) |w| if (targets.findCross(w) == null) try addSubdir(r, p, w);
        }
        if (!in_jobs or !mem.eql(u8, mem.trim(u8, line, " "), "matrix:")) continue;
        const m = indentOf(line);
        var j = i + 1;
        var rows: Set = 0;
        var items: std.ArrayList([]const u8) = .empty;
        var item: std.ArrayList(u8) = .empty;
        while (j < ls.len) : (j += 1) {
            const l = uncomment(ls[j]);
            if (mem.trim(u8, l, " ").len == 0) continue;
            if (indentOf(l) <= m) break;
            rows |= runnersIn(l);
            if (mem.startsWith(u8, mem.trimStart(u8, l, " "), "- ")) {
                if (item.items.len > 0) try items.append(r.arena, item.items);
                item = .empty;
            }
            try item.appendSlice(r.arena, l);
            try item.append(r.arena, ' ');
        }
        if (item.items.len > 0) try items.append(r.arena, item.items);
        i = j - 1;
        if (rows == 0) continue;
        const p = try r.add(try std.fmt.allocPrint(r.arena, "{s} job {s}", .{ path, job }));
        p.rows = rows;
        for (items.items) |it| try checkItem(r, p, it);
    }
}

fn readWorkflows(r: *Reader) !void {
    var dir = try Io.Dir.cwd().openDir(r.io, ".github/workflows", .{ .iterate = true });
    defer dir.close(r.io);
    var names: std.ArrayList([]const u8) = .empty;
    var it = dir.iterate();
    while (try it.next(r.io)) |e| if (e.kind == .file and mem.endsWith(u8, e.name, ".yaml")) try names.append(r.arena, try r.arena.dupe(u8, e.name));
    mem.sort([]const u8, names.items, {}, lessThan);
    for (names.items) |n| try readWorkflow(r, n);
}

fn lessThan(_: void, a: []const u8, b: []const u8) bool {
    return mem.lessThan(u8, a, b);
}

fn readRecipe(r: *Reader) !void {
    const text = try r.read("recipe/recipe.yaml");
    var count: [table.len]usize = @splat(0);
    const p = try r.add("recipe/recipe.yaml target_platform");
    const needle = "target_platform == \"";
    var at: usize = 0;
    while (mem.indexOfPos(u8, text, at, needle)) |a| {
        const s = a + needle.len;
        const e = mem.indexOfScalarPos(u8, text, s, '"') orelse break;
        at = e;
        const name = text[s..e];
        if (bySubdir(name)) |i| count[i] += 1 else try badName(r, p, "names {s}, no subdir of the table", .{name});
    }
    // an OS that is named at all is named once per arch
    for (table, 0..) |a, i| for (table, 0..) |b, j| {
        if (i < j and mem.eql(u8, a.channel_os, b.channel_os) and count[i] != count[j])
            try badName(r, p, "{s} in {d} conditions, {s} in {d}", .{ a.subdir, count[i], b.subdir, count[j] });
    };
    // the check is on the OSes it names: rows it does not name are no lack
    p.rows = all;
}

fn readChannel(r: *Reader) !void {
    const text = try r.read("compat/channel.py");
    const arch = try r.add("compat/channel.py ARCH");
    const start = mem.indexOf(u8, text, "\nARCH = {") orelse return r.fail("compat/channel.py: no `ARCH = {{`", .{});
    const end = mem.indexOfScalarPos(u8, text, start, '}') orelse return r.fail("compat/channel.py: ARCH has no `}}`", .{});
    const q = try quoted(r.arena, text[start..end]);
    if (q.len % 3 != 0) try badName(r, arch, "entries are not \"subdir\": (\"os\", \"arch\")", .{});
    var k: usize = 0;
    while (k + 2 < q.len) : (k += 3) {
        try addSubdir(r, arch, q[k]);
        if (bySubdir(q[k])) |i| if (!mem.eql(u8, q[k + 1], table[i].channel_os) or !mem.eql(u8, q[k + 2], table[i].channel_arch))
            try badName(r, arch, "{s}: (\"{s}\", \"{s}\"), the table's (\"{s}\", \"{s}\")", .{ q[k], q[k + 1], q[k + 2], table[i].channel_os, table[i].channel_arch });
    }
    // PREFIX: the OSes whose R_HOME is Library/lib/R
    const prefix = try r.add("compat/channel.py PREFIX");
    const ps = mem.indexOf(u8, text, "\nPREFIX = {") orelse return r.fail("compat/channel.py: no `PREFIX = {{`", .{});
    const pe = mem.indexOfScalarPos(u8, text, ps, '}') orelse return r.fail("compat/channel.py: PREFIX has no `}}`", .{});
    const pq = try quoted(r.arena, text[ps..pe]);
    var named: Set = 0;
    k = 0;
    while (k < pq.len) : (k += 2) {
        var any = false;
        for (table, 0..) |row, i| if (mem.eql(u8, row.channel_os, pq[k])) {
            any = true;
            named |= @as(Set, 1) << @intCast(i);
            if (!row.library()) try badName(r, prefix, "{s}: a prefix for {s}, whose R_HOME is lib/R", .{ pq[k], row.subdir });
        };
        if (!any) try badName(r, prefix, "names OS {s}, none of the table's", .{pq[k]});
    }
    for (table, 0..) |row, i| if (row.library() and named & (@as(Set, 1) << @intCast(i)) == 0)
        try badName(r, prefix, "no prefix for {s}, whose R_HOME is Library/lib/R", .{row.subdir});
    prefix.rows = all;
}

fn readWheelTags(r: *Reader) !void {
    const mw = try r.read("scripts/make-wheel.py");
    const p = try r.add("scripts/make-wheel.py PE_MACHINES");
    const s = mem.indexOf(u8, mw, "\nPE_MACHINES = {") orelse return r.fail("scripts/make-wheel.py: no `PE_MACHINES = {{`", .{});
    const e = mem.indexOfScalarPos(u8, mw, s, '}') orelse return r.fail("scripts/make-wheel.py: PE_MACHINES has no `}}`", .{});
    for (try quoted(r.arena, mw[s..e])) |tag| {
        var found = false;
        for (table, 0..) |row, i| if (mem.eql(u8, row.wheel, tag)) {
            found = true;
            p.rows |= @as(Set, 1) << @intCast(i);
        };
        if (!found) try badName(r, p, "names {s}, no wheel tag of the table", .{tag});
    }
    // the Windows rows only: linux's and macOS's tags are computed from
    // the binaries
    for (table, 0..) |row, i| if (!row.library()) {
        p.rows |= @as(Set, 1) << @intCast(i);
    };

    const ra = try r.read("scripts/release-assets.py");
    const q = try r.add("scripts/release-assets.py PLATFORMS");
    const rs = mem.indexOf(u8, ra, "\nPLATFORMS = {") orelse return r.fail("scripts/release-assets.py: no `PLATFORMS = {{`", .{});
    const re = mem.indexOfPos(u8, ra, rs, "\n}") orelse return r.fail("scripts/release-assets.py: PLATFORMS has no `}}`", .{});
    const qs = try quoted(r.arena, ra[rs..re]);
    var k: usize = 0;
    while (k + 2 < qs.len) : (k += 3) {
        try addSubdir(r, q, qs[k]);
        if (bySubdir(qs[k])) |i| if (!mem.eql(u8, qs[k + 2], table[i].wheel))
            try badName(r, q, "{s}: wheel tag {s}, the table's {s}", .{ qs[k], qs[k + 2], table[i].wheel });
    }
}

fn readConfig(r: *Reader) !void {
    const p = try r.add("zigbuild/config");
    var dir = try Io.Dir.cwd().openDir(r.io, "zigbuild/config", .{ .iterate = true });
    defer dir.close(r.io);
    var it = dir.iterate();
    while (try it.next(r.io)) |e| {
        if (e.kind != .directory or mem.eql(u8, e.name, "win-common")) continue;
        // a cross target's set (targets.cross): not a platform of the table
        if (for (targets.cross) |x| {
            if (mem.eql(u8, e.name, x.config)) break true;
        } else false) continue;
        const dash = mem.lastIndexOfScalar(u8, e.name, '-') orelse continue;
        const s = configSet(e.name[0..dash]);
        if (s == 0) try badName(r, p, "{s}: no config of the table", .{e.name});
        p.rows |= s;
    }
    const c = try r.add("zigbuild/config/contract.zig platforms");
    const text = try r.read("zigbuild/config/contract.zig");
    var lines = mem.splitScalar(u8, text, '\n');
    while (lines.next()) |line| {
        const at = mem.indexOf(u8, line, ".{ .name = \"") orelse continue;
        const q = try quoted(r.arena, line[at..]);
        if (q.len == 0) continue;
        const s = configSet(q[0]);
        if (s == 0) try badName(r, c, "{s}: no config of the table", .{q[0]});
        c.rows |= s;
    }
}

/// Every problem of the places against the table and the exceptions.
pub fn check(arena: mem.Allocator, io: Io, log: bool) ![]const []const u8 {
    var r: Reader = .{ .arena = arena, .io = io };
    try readPixi(&r);
    try readWorkflows(&r);
    try readRecipe(&r);
    try readChannel(&r);
    try readWheelTags(&r);
    try readConfig(&r);
    var out: std.ArrayList([]const u8) = .empty;
    try out.appendSlice(arena, r.errors.items);
    for (r.places.items) |p| {
        var lacks: std.ArrayList(u8) = .empty;
        for (table, 0..) |row, i| {
            const has = p.rows & (@as(Set, 1) << @intCast(i)) != 0;
            const excused = for (exceptions) |e| {
                if (mem.eql(u8, e.place, p.name) and mem.eql(u8, e.subdir, row.subdir)) break true;
            } else false;
            if (!has and !excused) try out.append(arena, try std.fmt.allocPrint(arena, "{s}: lacks {s} (the table has it; add it there, or an exception that says why not)", .{ p.name, row.subdir }));
            if (has and excused) try out.append(arena, try std.fmt.allocPrint(arena, "{s}: has {s}, which an exception says it lacks: remove the exception", .{ p.name, row.subdir }));
            if (!has) try lacks.print(arena, " {s}", .{row.subdir});
        }
        for (p.bad.items) |b| try out.append(arena, try std.fmt.allocPrint(arena, "{s}: {s}", .{ p.name, b }));
        if (log) std.debug.print("platforms: {s}: {d} of {d}{s}{s}\n", .{ p.name, @popCount(p.rows), table.len, if (lacks.items.len > 0) ", lacks" else "", lacks.items });
    }
    // an exception names a place that is read
    for (exceptions) |e| {
        for (r.places.items) |p| {
            if (mem.eql(u8, p.name, e.place)) break;
        } else try out.append(arena, try std.fmt.allocPrint(arena, "exception for {s}: no such place (renamed?)", .{e.place}));
    }
    return out.items;
}

test "every place that lists the platforms agrees with the table, but for its recorded exceptions" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const found = try check(arena.allocator(), testing.io, true);
    for (found) |p| std.debug.print("platforms: error: {s}\n", .{p});
    try testing.expectEqual(@as(usize, 0), found.len);
}

test "the table's own" {
    _ = targets;
}

test "the table: one row per subdir, runner and wheel tag" {
    for (table, 0..) |a, i| for (table[i + 1 ..]) |b| {
        try testing.expect(!mem.eql(u8, a.subdir, b.subdir));
        try testing.expect(!mem.eql(u8, a.runner, b.runner));
        try testing.expect(!mem.eql(u8, a.wheel, b.wheel));
    };
}

test "matrix items: runners as whole words, an item's name and platform against its runner's row" {
    try testing.expectEqual(@as(Set, 0b10), runnersIn("os: [ubuntu-26.04-arm]"));
    try testing.expectEqual(@as(Set, 0b11), runnersIn("os: [\"${{ inputs.linux_runner || 'ubuntu-26.04' }}\", ubuntu-26.04-arm]"));
    try testing.expectEqualStrings("osx-64", itemValue("- { os: macos-26-intel, platform: osx-64, ext: tar.gz }", "platform").?);
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    var r: Reader = .{ .arena = arena.allocator(), .io = testing.io };
    const p = try r.add("t");
    try checkItem(&r, p, "- { os: macos-26, platform: osx-arm64, ext: tar.gz }");
    try checkItem(&r, p, "- runner: ubuntu-26.04-arm platform: linux-arm64 env: full");
    try testing.expectEqual(@as(usize, 0), p.bad.items.len);
    try checkItem(&r, p, "- name: osx-64 runner: macos-26");
    try checkItem(&r, p, "- runner: macos-26-intel platform: osx-arm64");
    try testing.expectEqual(@as(usize, 2), p.bad.items.len);
}
