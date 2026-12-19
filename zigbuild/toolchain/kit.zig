//! The kit table (wave 19 G15): kit.tsv beside this file, read at compile
//! time into `rows`, one record per tool and OS set (kit.tsv's header
//! says what each column holds). Its readers:
//!   zigbuild/toolchain/build.zig   what the toolchain tree copies and
//!                                  builds, in which directory, under
//!                                  which names (the copies' details and
//!                                  each tool's build stay its own)
//!   build.zig (R's)                installRzig: rzig's names in
//!                                  R_HOME/bin/toolchain (the base's rows)
//!   recipe/recipe.yaml             its file lists, held to the table by
//!                                  this file's test (`recipe check`)
//!   recipe/test-build-tools.R      reads kit.tsv itself: every name of
//!                                  this OS's build-tools rows
//!   zigbuild/tools/census.zig      `--kit`: the host rows are the names
//!                                  of the allowed-host table's {posix}
//!   README.md                      its tool table, written by `zig run
//!                                  zigbuild/toolchain/kit.zig -- readme`
//!                                  and checked by this file's test
//! The tests run in the toolchain build's `test` step (pixi run
//! toolchain-test), with the paths of the recipe and the README.
const std = @import("std");
const mem = std.mem;

pub const Os = enum { linux, macos, windows };
pub const all_os = [_]Os{ .linux, .macos, .windows };
pub const OsSet = std.EnumSet(Os);
pub const Source = enum { built, own, rzig, conda, wheel, archive, host, gone };
pub const Phase = enum { @"build-r", @"run-r", @"build-pkg" };
pub const Group = enum { base, compilers, @"build-tools", extras, host };

pub const Row = struct {
    tool: []const u8,
    source: Source,
    os: OsSet,
    scope: std.EnumSet(Phase),
    group: Group,
    /// Under R_HOME/bin/toolchain (`.` is that directory), or the host's.
    dir: []const u8,
    /// The program names in `dir`, without Windows' .exe; empty for `-`
    /// and for busybox.zig's names (`busybox_names`).
    names: []const []const u8,
    /// `@busybox.zig`: busybox.zig's applets, long_tail and aliases.
    busybox_names: bool,
    note: []const u8,

    pub fn on(r: *const Row, os: Os) bool {
        return r.os.contains(os);
    }

    /// The group directory: `dir`'s first component (usr for usr/bin).
    pub fn top(r: *const Row) []const u8 {
        return r.dir[0 .. mem.indexOfScalar(u8, r.dir, '/') orelse r.dir.len];
    }

    /// `dir` below the group directory (bin for usr/bin), or "".
    pub fn sub(r: *const Row) []const u8 {
        const i = mem.indexOfScalar(u8, r.dir, '/') orelse return "";
        return r.dir[i + 1 ..];
    }

    /// Whether the toolchain build makes it (a group's program, not the
    /// base's rzig, which R's build installs).
    pub fn toolchainBuilt(r: *const Row) bool {
        return switch (r.source) {
            .built, .own => true,
            .rzig => r.group != .base,
            else => false,
        };
    }

    /// SOURCES' package of a file the toolchain build installs: the
    /// tool's own for a release source, r-zig's for r-zig's programs.
    pub fn package(r: *const Row) []const u8 {
        return if (r.source == .built) r.tool else "r-zig";
    }
};

/// ".exe" on Windows.
pub fn exe(os: Os) []const u8 {
    return if (os == .windows) ".exe" else "";
}

/// The table's OS for a zig OS tag; null for one r-zig does not build on.
pub fn osOf(tag: std.Target.Os.Tag) ?Os {
    return switch (tag) {
        .linux => .linux,
        .macos => .macos,
        .windows => .windows,
        else => null,
    };
}

/// R_HOME below the prefix, as targets.zig's rhome (Library/lib/R on
/// Windows), which this build root cannot import.
pub fn rhome(os: Os) []const u8 {
    return if (os == .windows) "Library/lib/R" else "lib/R";
}

pub const tsv = @embedFile("kit.tsv");
pub const rows: []const Row = parse(tsv);

const columns = [_][]const u8{ "tool", "source", "os", "scope", "group", "dir", "names", "note" };

fn parse(comptime text: []const u8) []const Row {
    @setEvalBranchQuota(1_000_000);
    comptime {
        var out: []const Row = &.{};
        var header = false;
        var n: usize = 0;
        var lines = mem.splitScalar(u8, text, '\n');
        while (lines.next()) |raw| {
            n += 1;
            const line = mem.trimEnd(u8, raw, "\r");
            if (line.len == 0 or line[0] == '#') continue;
            var f: [columns.len][]const u8 = undefined;
            var k: usize = 0;
            var cols = mem.splitScalar(u8, line, '\t');
            while (cols.next()) |c| : (k += 1) {
                if (k == columns.len) bad(n, "more than 8 fields");
                f[k] = c;
            }
            if (k != columns.len) bad(n, "fewer than 8 fields");
            if (!header) {
                for (columns, f) |want, got| if (!mem.eql(u8, want, got)) bad(n, "the header is not tool, source, os, scope, group, dir, names, note");
                header = true;
                continue;
            }
            const source = std.meta.stringToEnum(Source, f[1]) orelse bad(n, "an unknown source");
            var os = OsSet.empty;
            if (mem.eql(u8, f[2], "*")) os = OsSet.full else {
                var it = mem.splitScalar(u8, f[2], ',');
                while (it.next()) |o| os.insert(std.meta.stringToEnum(Os, o) orelse bad(n, "an unknown os"));
            }
            var scope = std.EnumSet(Phase).empty;
            if (mem.eql(u8, f[3], "*")) scope = std.EnumSet(Phase).full else if (!mem.eql(u8, f[3], "-")) {
                var it = mem.splitScalar(u8, f[3], ',');
                while (it.next()) |p| scope.insert(std.meta.stringToEnum(Phase, p) orelse bad(n, "an unknown phase"));
            }
            const group = std.meta.stringToEnum(Group, f[4]) orelse bad(n, "an unknown group");
            const busybox_names = mem.eql(u8, f[6], "@busybox.zig");
            var names: []const []const u8 = &.{};
            if (!busybox_names and !mem.eql(u8, f[6], "-")) {
                var it = mem.splitScalar(u8, f[6], ',');
                while (it.next()) |x| {
                    if (x.len == 0 or mem.indexOfAny(u8, x, " ./\\") != null) bad(n, "a name that is empty or has a blank, dot or slash");
                    names = names ++ [_][]const u8{x};
                }
            }
            if (f[5].len == 0 or f[0].len == 0) bad(n, "no tool or dir");
            if ((source == .host) != (group == .host)) bad(n, "a host row is source host and group host, and only it");
            if ((source == .gone) != (scope.count() == 0)) bad(n, "a gone row has scope -, and only it");
            if (source == .gone and (names.len > 0 or busybox_names)) bad(n, "a gone row has no names");
            if (switch (source) {
                .built, .own, .rzig, .host => names.len == 0 and !busybox_names,
                else => false,
            }) bad(n, "a program row without names");
            const frozen: [names.len][]const u8 = names[0..names.len].*;
            out = out ++ [_]Row{.{
                .tool = f[0],
                .source = source,
                .os = os,
                .scope = scope,
                .group = group,
                .dir = f[5],
                .names = &frozen,
                .busybox_names = busybox_names,
                .note = f[7],
            }};
        }
        const all: [out.len]Row = out[0..out.len].*;
        return &all;
    }
}

fn bad(comptime n: usize, comptime why: []const u8) noreturn {
    @compileError(std.fmt.comptimePrint("zigbuild/toolchain/kit.tsv:{d}: {s}", .{ n, why }));
}

// ---------------------------------------------------------------------------
// The README's tool table

pub const readme_begin = "<!-- the kit table: zigbuild/toolchain/kit.tsv, written by `zig run zigbuild/toolchain/kit.zig -- readme`; not edited by hand -->";
pub const readme_end = "<!-- end of the kit table -->";

fn osText(s: OsSet) []const u8 {
    if (s.eql(OsSet.full)) return "all";
    if (s.eql(OsSet.initMany(&.{ .linux, .macos }))) return "linux, macOS";
    if (s.eql(OsSet.initOne(.linux))) return "linux";
    if (s.eql(OsSet.initOne(.macos))) return "macOS";
    if (s.eql(OsSet.initOne(.windows))) return "Windows";
    return "linux and Windows";
}

fn sourceText(s: Source) []const u8 {
    return switch (s) {
        .built => "built from its release source",
        .own => "r-zig's, built from source",
        .rzig => "rzig",
        .conda => "a conda package",
        .wheel => "a PyPI wheel",
        .archive => "the upstream archive",
        .host => "the host",
        .gone => unreachable,
    };
}

/// The README's table, between its two marker lines: every row but the
/// gone ones.
pub fn writeReadme(w: *std.Io.Writer) !void {
    try w.print("{s}\n", .{readme_begin});
    try w.writeAll("| tool | names | where | OS | phases | from | group | what it is |\n");
    try w.writeAll("|---|---|---|---|---|---|---|---|\n");
    for (rows) |*r| {
        if (r.source == .gone) continue;
        try w.print("| {s} | ", .{r.tool});
        if (r.busybox_names) try w.writeAll("every other busybox name") else if (r.names.len == 0) try w.writeAll("-") else for (r.names, 0..) |x, i| {
            try w.print("{s}`{s}`", .{ if (i == 0) "" else ", ", x });
        }
        if (r.source == .host)
            try w.print(" | `{s}` | ", .{r.dir})
        else if (mem.eql(u8, r.dir, "."))
            try w.writeAll(" | `bin/toolchain` | ")
        else
            try w.print(" | `bin/toolchain/{s}` | ", .{r.dir});
        try w.print("{s} | ", .{osText(r.os)});
        var it = r.scope.iterator();
        var first = true;
        while (it.next()) |p| : (first = false) try w.print("{s}{t}", .{ if (first) "" else ", ", p });
        try w.print(" | {s} | {t} | {s} |\n", .{ sourceText(r.source), r.group, r.note });
    }
    try w.print("{s}\n", .{readme_end});
}

pub fn main(init: std.process.Init) !u8 {
    const args = try init.minimal.args.toSlice(init.arena.allocator());
    if (args.len != 2 or !mem.eql(u8, args[1], "readme")) {
        std.debug.print("usage: zig run zigbuild/toolchain/kit.zig -- readme\n", .{});
        return 2;
    }
    var buf: [4096]u8 = undefined;
    var out = std.Io.File.stdout().writer(init.io, &buf);
    try writeReadme(&out.interface);
    try out.interface.flush();
    return 0;
}

// ---------------------------------------------------------------------------
// The recipe check: recipe/recipe.yaml's lists of R_HOME/bin/toolchain,
// held to the table. The recipe cannot read kit.tsv (rattler-build reads
// JSON, YAML or TOML), so its lists stay written out and this test reads
// them:
//   r-zig-base's files.exclude and its test's not_exists: every group
//     directory (the gone ones too) as `<R_HOME>/bin/toolchain/<dir>/**`
//     for both R_HOMEs; a directory the base shares with a group (unix
//     rcmd/) as the group's names, SOURCES and LICENSES/**
//   r-zig-build-tools' files: its directories on each OS, shared ones as
//     above
//   the package_contents `exists` lists of r-zig-base and
//     r-zig-build-tools: each entry that names a program in one of the
//     package's directories names one of its rows' programs, and each
//     row has at least one such entry (one entry per tool)
//   r-zig-build-tools' not_exists: the base's names in a shared directory
// The selectors `if: win`, `unix`, `linux`, `osx` and `target_platform ==
// "<subdir>"` name the OSes of their then: branch, else: the others.

const Item = struct { path: []const u8, os: OsSet };

fn indentOf(line: []const u8) usize {
    var i: usize = 0;
    while (i < line.len and line[i] == ' ') i += 1;
    return i;
}

fn selectorOs(cond: []const u8) OsSet {
    const c = mem.trim(u8, cond, " ");
    if (mem.eql(u8, c, "win")) return OsSet.initOne(.windows);
    if (mem.eql(u8, c, "unix")) return OsSet.initMany(&.{ .linux, .macos });
    if (mem.eql(u8, c, "linux")) return OsSet.initOne(.linux);
    if (mem.eql(u8, c, "osx")) return OsSet.initOne(.macos);
    const tp = "target_platform == \"";
    if (mem.startsWith(u8, c, tp)) {
        const s = c[tp.len..];
        if (mem.startsWith(u8, s, "win-")) return OsSet.initOne(.windows);
        if (mem.startsWith(u8, s, "linux-")) return OsSet.initOne(.linux);
        if (mem.startsWith(u8, s, "osx-")) return OsSet.initOne(.macos);
    }
    return OsSet.empty;
}

/// The items of the list under the line `key` (its exact text, indent
/// included) at or after `from`, each with the OSes of its if/then/else
/// branch; comments skipped.
fn listAt(a: mem.Allocator, text: []const u8, from: usize, comptime key: []const u8) ![]Item {
    const at = mem.indexOfPos(u8, text, from, key ++ "\n") orelse return error.RecipeListNotFound;
    const key_indent = indentOf(key);
    var out: std.ArrayList(Item) = .empty;
    var lines = mem.splitScalar(u8, text[at + key.len + 1 ..], '\n');
    var cond = OsSet.empty;
    var cond_indent: ?usize = null;
    var cur = OsSet.full;
    while (lines.next()) |raw| {
        const line = mem.trimEnd(u8, raw, "\r");
        const t = mem.trim(u8, line, " ");
        if (t.len == 0 or t[0] == '#') continue;
        const ind = indentOf(line);
        if (ind <= key_indent) break;
        if (mem.startsWith(u8, t, "- if:")) {
            cond = selectorOs(t["- if:".len..]);
            cond_indent = ind;
            continue;
        }
        if (mem.eql(u8, t, "then:")) {
            cur = cond;
            continue;
        }
        if (mem.eql(u8, t, "else:")) {
            cur = cond.complement();
            continue;
        }
        if (!mem.startsWith(u8, t, "- ")) return error.RecipeListLine;
        if (cond_indent) |ci| if (ind <= ci) {
            cur = OsSet.full;
            cond_indent = null;
        };
        try out.append(a, .{ .path = mem.trim(u8, t[2..], " "), .os = cur });
    }
    return out.toOwnedSlice(a);
}

/// A path with one {a,b,...} group as its paths.
fn expand(a: mem.Allocator, path: []const u8) ![]const []const u8 {
    const open = mem.indexOfScalar(u8, path, '{') orelse return a.dupe([]const u8, &.{path});
    const close = mem.indexOfScalarPos(u8, path, open, '}') orelse return error.RecipeBrace;
    var out: std.ArrayList([]const u8) = .empty;
    var it = mem.splitScalar(u8, path[open + 1 .. close], ',');
    while (it.next()) |x| try out.append(a, try mem.concat(a, u8, &.{ path[0..open], x, path[close + 1 ..] }));
    return out.toOwnedSlice(a);
}

/// The paths a list holds for `os` that are under R_HOME/bin/toolchain.
fn toolchainPaths(a: mem.Allocator, items: []const Item, os: ?Os) ![]const []const u8 {
    var out: std.ArrayList([]const u8) = .empty;
    for (items) |it| {
        if (os) |o| if (!it.os.contains(o)) continue;
        for (try expand(a, it.path)) |p| {
            if (!mem.startsWith(u8, p, "lib/R/bin/toolchain/") and !mem.startsWith(u8, p, "Library/lib/R/bin/toolchain/")) continue;
            try out.append(a, p);
        }
    }
    return out.toOwnedSlice(a);
}

/// Whether the base and a group (not the host) both have rows in the
/// group directory `top` (unix rcmd/).
fn shared(top: []const u8) bool {
    var base = false;
    var group = false;
    for (rows) |*r| {
        if (r.source == .host or !mem.eql(u8, r.top(), top)) continue;
        if (r.group == .base) base = true else group = true;
    }
    return base and group;
}

fn addUnique(a: mem.Allocator, list: *std.ArrayList([]const u8), s: []const u8) !void {
    for (list.items) |x| if (mem.eql(u8, x, s)) return;
    try list.append(a, s);
}

/// A shared directory's paths that a group's rows on `os` own: their
/// names, SOURCES and LICENSES/**.
fn sharedPaths(a: mem.Allocator, list: *std.ArrayList([]const u8), top: []const u8, group: ?Group, os: Os) !void {
    var any = false;
    for (rows) |*r| {
        if (r.source == .host or r.group == .base or !r.on(os) or !mem.eql(u8, r.top(), top)) continue;
        if (group) |g| if (r.group != g) continue;
        any = true;
        for (r.names) |x| try addUnique(a, list, try std.fmt.allocPrint(a, "{s}/bin/toolchain/{s}/{s}{s}", .{ rhome(os), r.dir, x, exe(os) }));
    }
    if (!any) return;
    try addUnique(a, list, try std.fmt.allocPrint(a, "{s}/bin/toolchain/{s}/SOURCES", .{ rhome(os), top }));
    try addUnique(a, list, try std.fmt.allocPrint(a, "{s}/bin/toolchain/{s}/LICENSES/**", .{ rhome(os), top }));
}

/// What r-zig-base leaves out: every group directory under both R_HOMEs,
/// and in a shared directory the groups' files.
fn baseExcluded(a: mem.Allocator) ![]const []const u8 {
    var list: std.ArrayList([]const u8) = .empty;
    for (rows) |*r| {
        if (r.source == .host or r.group == .base or shared(r.top())) continue;
        for ([_][]const u8{ "lib/R", "Library/lib/R" }) |h|
            try addUnique(a, &list, try std.fmt.allocPrint(a, "{s}/bin/toolchain/{s}/**", .{ h, r.top() }));
    }
    for (rows) |*r| {
        if (r.source == .host or r.group == .base or !shared(r.top())) continue;
        for (all_os) |os| try sharedPaths(a, &list, r.top(), null, os);
    }
    return list.toOwnedSlice(a);
}

/// What r-zig-build-tools holds on `os`.
fn buildToolsFiles(a: mem.Allocator, os: Os) ![]const []const u8 {
    var list: std.ArrayList([]const u8) = .empty;
    for (rows) |*r| {
        if (r.group != .@"build-tools" or r.source == .gone or !r.on(os)) continue;
        if (shared(r.top()))
            try sharedPaths(a, &list, r.top(), .@"build-tools", os)
        else
            try addUnique(a, &list, try std.fmt.allocPrint(a, "{s}/bin/toolchain/{s}/**", .{ rhome(os), r.top() }));
    }
    return list.toOwnedSlice(a);
}

fn sameSet(want: []const []const u8, got: []const []const u8) bool {
    for (want) |w| {
        for (got) |g| {
            if (mem.eql(u8, w, g)) break;
        } else return false;
    }
    for (got) |g| {
        for (want) |w| {
            if (mem.eql(u8, w, g)) break;
        } else return false;
    }
    return true;
}

fn expectSet(place: []const u8, want: []const []const u8, got: []const []const u8) !void {
    if (sameSet(want, got)) return;
    std.debug.print("recipe/recipe.yaml {s}: not the kit table's\n  kit:", .{place});
    for (want) |w| std.debug.print(" {s}", .{w});
    std.debug.print("\n  recipe:", .{});
    for (got) |g| std.debug.print(" {s}", .{g});
    std.debug.print("\n", .{});
    return error.RecipeNotTheKit;
}

/// The program a path under R_HOME/bin/toolchain names, as (dir, name
/// without .exe), when it is directly in a directory of the table and its
/// name has no dot but Windows' .exe; SOURCES is a record, not a program.
fn programOf(p: []const u8, os: Os) ?struct { dir: []const u8, name: []const u8 } {
    const tc = if (mem.startsWith(u8, p, "Library/lib/R/bin/toolchain/")) "Library/lib/R/bin/toolchain/" else if (mem.startsWith(u8, p, "lib/R/bin/toolchain/")) "lib/R/bin/toolchain/" else return null;
    const rel = p[tc.len..];
    const slash = mem.lastIndexOfScalar(u8, rel, '/');
    const dir = if (slash) |i| rel[0..i] else ".";
    var name = if (slash) |i| rel[i + 1 ..] else rel;
    if (os == .windows and mem.endsWith(u8, name, ".exe")) name = name[0 .. name.len - 4];
    if (mem.indexOfAny(u8, name, ".*") != null or mem.eql(u8, name, "SOURCES")) return null;
    for (rows) |*r| if (r.source != .host and mem.eql(u8, r.dir, dir)) return .{ .dir = dir, .name = name };
    return null;
}

fn rowNames(a: mem.Allocator, r: *const Row) ![]const []const u8 {
    if (r.busybox_names) return @import("busybox.zig").launcherNames(a);
    return r.names;
}

/// One entry per tool: each program entry of `items` for `os` names a
/// program of a row of `group` in its directory, and each such row has
/// one.
fn checkExists(a: mem.Allocator, place: []const u8, items: []const Item, group: Group, os: Os) !void {
    var hit: std.ArrayList(*const Row) = .empty;
    for (items) |it| {
        if (!it.os.contains(os)) continue;
        for (try expand(a, it.path)) |p| {
            const prog = programOf(p, os) orelse continue;
            const row = row: for (rows) |*r| {
                if (r.group != group or !r.on(os) or !mem.eql(u8, r.dir, prog.dir)) continue;
                for (try rowNames(a, r)) |x| if (mem.eql(u8, x, prog.name)) break :row r;
            } else null;
            const r = row orelse {
                std.debug.print("recipe/recipe.yaml {s} on {t}: {s} is no program of a {t} row of the kit table\n", .{ place, os, p, group });
                return error.RecipeNotTheKit;
            };
            try hit.append(a, r);
        }
    }
    for (rows) |*r| {
        if (r.group != group or !r.on(os) or (!r.toolchainBuilt() and r.source != .rzig)) continue;
        if (mem.indexOfScalar(*const Row, hit.items, r) == null) {
            std.debug.print("recipe/recipe.yaml {s} on {t}: no entry names a program of the kit table's {s} ({s})\n", .{ place, os, r.tool, r.dir });
            return error.RecipeNotTheKit;
        }
    }
}

test "the recipe's lists of R_HOME/bin/toolchain are the kit table's" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const a = arena_state.allocator();
    const yaml = try std.Io.Dir.cwd().readFileAlloc(std.testing.io, @import("paths").recipe, a, .limited(4 * 1024 * 1024));
    const base = mem.indexOf(u8, yaml, "      name: r-zig-base\n") orelse return error.RecipeHasNoBase;
    const bt = mem.indexOf(u8, yaml, "      name: r-zig-build-tools\n") orelse return error.RecipeHasNoBuildTools;
    const excluded = try baseExcluded(a);
    try expectSet("r-zig-base files.exclude", excluded, try toolchainPaths(a, try listAt(a, yaml, base, "        exclude:"), null));
    try expectSet("r-zig-base not_exists", excluded, try toolchainPaths(a, try listAt(a, yaml, base, "            not_exists:"), null));
    const bt_files = try listAt(a, yaml, bt, "      files:");
    const bt_exists = try listAt(a, yaml, bt, "            exists:");
    const bt_not = try listAt(a, yaml, bt, "            not_exists:");
    const base_exists = try listAt(a, yaml, base, "            exists:");
    for (all_os) |os| {
        try expectSet(try std.fmt.allocPrint(a, "r-zig-build-tools files on {t}", .{os}), try buildToolsFiles(a, os), try toolchainPaths(a, bt_files, os));
        try checkExists(a, "r-zig-base exists", base_exists, .base, os);
        try checkExists(a, "r-zig-build-tools exists", bt_exists, .@"build-tools", os);
        // the base's names in a shared directory, which the group's
        // package must not hold
        const not = try toolchainPaths(a, bt_not, os);
        for (rows) |*r| {
            if (r.group != .base or !r.on(os) or !shared(r.top())) continue;
            for (r.names) |x| {
                const p = try std.fmt.allocPrint(a, "{s}/bin/toolchain/{s}/{s}{s}", .{ rhome(os), r.dir, x, exe(os) });
                for (not) |q| {
                    if (mem.eql(u8, p, q)) break;
                } else {
                    std.debug.print("recipe/recipe.yaml r-zig-build-tools not_exists on {t}: no {s}, the base's\n", .{ os, p });
                    return error.RecipeNotTheKit;
                }
            }
        }
    }
}

test "the README's tool table is the kit table's" {
    const a = std.testing.allocator;
    const md = try std.Io.Dir.cwd().readFileAlloc(std.testing.io, @import("paths").readme, a, .limited(4 * 1024 * 1024));
    defer a.free(md);
    const begin = mem.indexOf(u8, md, readme_begin) orelse return error.ReadmeHasNoKitTable;
    const end = mem.indexOfPos(u8, md, begin, readme_end) orelse return error.ReadmeHasNoKitTableEnd;
    var out: std.Io.Writer.Allocating = .init(a);
    defer out.deinit();
    try writeReadme(&out.writer);
    const got = md[begin .. end + readme_end.len + 1];
    if (!mem.eql(u8, out.written(), got)) {
        std.debug.print("README.md's kit table is not kit.tsv's: run zig run zigbuild/toolchain/kit.zig -- readme and put its output in place of the table\n", .{});
        return error.ReadmeNotTheKit;
    }
}

test "the table: names once per directory and OS, a group's directory in one group, phases on every program" {
    const a = std.testing.allocator;
    for (all_os) |os| {
        for (rows, 0..) |*r, i| {
            if (!r.on(os)) continue;
            for (rows[i + 1 ..]) |*s| {
                if (!s.on(os)) continue;
                if (mem.eql(u8, r.tool, s.tool)) {
                    std.debug.print("kit.tsv: {s} twice on {t}\n", .{ r.tool, os });
                    return error.KitToolTwice;
                }
                if (r.source != .host and s.source != .host and mem.eql(u8, r.top(), s.top()) and r.group != s.group and r.group != .base and s.group != .base) {
                    std.debug.print("kit.tsv: {s}/ is {t}'s and {t}'s\n", .{ r.top(), r.group, s.group });
                    return error.KitDirTwoGroups;
                }
                if (!mem.eql(u8, r.dir, s.dir)) continue;
                const rn = try rowNames(a, r);
                defer if (r.busybox_names) a.free(rn);
                const sn = try rowNames(a, s);
                defer if (s.busybox_names) a.free(sn);
                for (rn) |x| for (sn) |y| if (mem.eql(u8, x, y)) {
                    std.debug.print("kit.tsv: {s}/{s} is {s}'s and {s}'s on {t}\n", .{ r.dir, x, r.tool, s.tool, os });
                    return error.KitNameTwice;
                };
            }
        }
    }
    for (rows) |*r| try std.testing.expect(r.source == .gone or r.scope.count() > 0);
}
