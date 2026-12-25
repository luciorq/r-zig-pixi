//! zig_libs_tables: the tables of libraries on demand (G36; rzig's
//! libs.zig, record .github/devdocs/g36-libs-on-demand/PLAN.md), std
//! only.
//!
//! Write the manifest of each subdir from pixi.lock (after a relock, as
//! .github/devdocs/RELEASE.md says), from the repository's root:
//!
//!   zig run zigbuild/tools/zig_libs_tables.zig -- [--lock pixi.lock]
//!       [--out zigbuild/libs] [--pkgs build/zig-libs-pkgs] <subdir>...
//!
//! For each zig-* package the lock names for the subdir: the .conda (from
//! --pkgs when it is there with the lock's sha256, else downloaded there
//! by download.zig), its info/paths.json (rzig's conda.zig), and the row
//! of libs.zig's format: name, version and build from the file name,
//! file, sha256, size and the zig-* depends from the lock; a `pc` row per
//! zig-libs/<triple>/lib/pkgconfig/<module>.pc, a `lib` row per
//! zig-libs/<triple>/lib/<file>.a (first package by name wins), a `tool`
//! row for a package with no zig-libs file (dropped from other rows'
//! depends). The same output as the ondemand prototype's manifest.py
//! --lock, which was checked against the channel's repodata.
//!
//! The check, rzig-test (zigbuild/tools/rzig/test.sh), from the root:
//!
//!   zig test zigbuild/tools/zig_libs_tables.zig
//!
//! fails when a subdir whose zig-* packages pixi.lock names has no
//! zigbuild/libs/manifest-<subdir>.tsv, when a manifest's pkg rows are
//! not exactly the lock's (file, version, build, sha256, size, depends,
//! the channel), or when a needs-<subdir>.tsv is for another subdir or
//! names a package its manifest lacks. Offline.
const std = @import("std");
const mem = std.mem;
const Io = std.Io;
const Sha256 = std.crypto.hash.sha2.Sha256;
const conda = @import("rzig/conda.zig");
const tables = @import("rzig/libs_tables.zig");
const download = @import("download.zig");

/// The subdirs R is built for that have zig-libs (targets.zig's six).
const subdirs = [_][]const u8{ "linux-64", "linux-aarch64", "osx-64", "osx-arm64", "win-64", "win-arm64" };

pub const LockPkg = struct {
    url: []const u8,
    channel: []const u8,
    file: []const u8,
    name: []const u8,
    version: []const u8,
    build: []const u8,
    sha256: []const u8 = "",
    size: u64 = 0,
    /// zig-* names only
    depends: std.ArrayList([]const u8) = .empty,
};

/// The channel libs-zig-pixi publishes the zig-* packages to.
pub const default_channel = "https://prefix.dev/universe";

/// The zig-* package records of `subdir` in pixi.lock's text: its
/// top-level `- conda: <channel>/<subdir>/zig-*.conda` entries (not
/// conda-forge's zig itself, which is another channel's).
pub fn lockPkgs(a: mem.Allocator, text: []const u8, channel: []const u8, subdir: []const u8) ![]LockPkg {
    var out: std.ArrayList(LockPkg) = .empty;
    var lines = mem.splitScalar(u8, text, '\n');
    var cur: ?*LockPkg = null;
    var in_depends = false;
    const lead = try std.fmt.allocPrint(a, "{s}/{s}/", .{ channel, subdir });
    while (lines.next()) |raw| {
        const line = mem.trimEnd(u8, raw, "\r");
        if (mem.startsWith(u8, line, "- ")) {
            cur = null;
            in_depends = false;
            const url = if (mem.startsWith(u8, line, "- conda: ")) line["- conda: ".len..] else continue;
            if (!mem.startsWith(u8, url, lead)) continue;
            const at = channel.len;
            const file = url[lead.len..];
            if (!mem.startsWith(u8, file, "zig-") or !mem.endsWith(u8, file, ".conda") or mem.findScalar(u8, file, '/') != null) continue;
            const stem = file[0 .. file.len - ".conda".len];
            const b = mem.findScalarLast(u8, stem, '-') orelse return error.BadFileName;
            const v = mem.findScalarLast(u8, stem[0..b], '-') orelse return error.BadFileName;
            try out.append(a, .{ .url = url, .channel = url[0..at], .file = file, .name = stem[0..v], .version = stem[v + 1 .. b], .build = stem[b + 1 ..] });
            cur = &out.items[out.items.len - 1];
            continue;
        }
        const p = cur orelse continue;
        if (!mem.startsWith(u8, line, "  ")) {
            cur = null;
            continue;
        }
        if (in_depends and mem.startsWith(u8, line, "  - ")) {
            var t = mem.tokenizeScalar(u8, line["  - ".len..], ' ');
            const dn = t.next() orelse continue;
            if (mem.startsWith(u8, dn, "zig-")) try p.depends.append(a, dn);
            continue;
        }
        in_depends = mem.eql(u8, line, "  depends:");
        if (mem.startsWith(u8, line, "  sha256: ")) p.sha256 = line["  sha256: ".len..];
        if (mem.startsWith(u8, line, "  size: ")) p.size = try std.fmt.parseInt(u64, line["  size: ".len..], 10);
    }
    for (out.items) |p| if (p.sha256.len != 64 or p.size == 0) return error.IncompleteLockRecord;
    return out.items;
}

fn lessStr(_: void, x: []const u8, y: []const u8) bool {
    return mem.lessThan(u8, x, y);
}

/// The manifest's text for `pkgs` (one subdir), each package's paths.json
/// `_path`s in `paths` (same order).
pub fn manifest(a: mem.Allocator, subdir: []const u8, pkgs: []const LockPkg, paths: []const []const []const u8) ![]u8 {
    var order: std.ArrayList(usize) = .empty;
    for (pkgs, 0..) |_, i| try order.append(a, i);
    mem.sort(usize, order.items, pkgs, struct {
        fn lt(ps: []const LockPkg, x: usize, y: usize) bool {
            return mem.lessThan(u8, ps[x].name, ps[y].name);
        }
    }.lt);
    var triple: ?[]const u8 = null;
    var channel: ?[]const u8 = null;
    var tools: std.StringArrayHashMapUnmanaged(void) = .empty;
    var pcs: std.StringArrayHashMapUnmanaged([]const u8) = .empty;
    var libs: std.StringArrayHashMapUnmanaged([]const u8) = .empty;
    var kept: std.ArrayList(usize) = .empty;
    for (order.items) |i| {
        const p = pkgs[i];
        if (channel) |c| {
            if (!mem.eql(u8, c, p.channel)) return error.TwoChannels;
        } else channel = p.channel;
        var any = false;
        for (paths[i]) |raw| {
            var parts: std.ArrayList([]const u8) = .empty;
            var it = mem.splitScalar(u8, raw, '/');
            while (it.next()) |x| try parts.append(a, x);
            var ps = parts.items;
            if (ps.len > 0 and mem.eql(u8, ps[0], "Library")) ps = ps[1..]; // Windows
            if (ps.len > 0 and mem.eql(u8, ps[0], "zig-libs")) any = true;
            if (ps.len < 3 or !mem.eql(u8, ps[0], "zig-libs")) continue;
            if (triple) |t| {
                if (!mem.eql(u8, t, ps[1])) return error.TwoTriples;
            } else triple = ps[1];
            const rest = ps[2..];
            if (rest.len == 3 and mem.eql(u8, rest[0], "lib") and mem.eql(u8, rest[1], "pkgconfig") and mem.endsWith(u8, rest[2], ".pc")) {
                const g = try pcs.getOrPut(a, rest[2][0 .. rest[2].len - 3]);
                if (!g.found_existing) g.value_ptr.* = p.name;
            } else if (rest.len == 2 and mem.eql(u8, rest[0], "lib") and mem.endsWith(u8, rest[1], ".a")) {
                const g = try libs.getOrPut(a, rest[1]);
                if (!g.found_existing) g.value_ptr.* = p.name;
            }
        }
        if (any) try kept.append(a, i) else try tools.put(a, p.name, {});
    }
    var w: Io.Writer.Allocating = .init(a);
    try w.writer.print("#rzlibs-manifest\t1\t{s}\t{s}\t{s}\n", .{ subdir, triple orelse return error.NoTriple, channel.? });
    for (kept.items) |i| {
        const p = pkgs[i];
        var deps: std.ArrayList([]const u8) = .empty;
        for (p.depends.items) |d| {
            if (tools.contains(d)) continue;
            for (deps.items) |x| {
                if (mem.eql(u8, x, d)) break;
            } else try deps.append(a, d);
        }
        mem.sort([]const u8, deps.items, {}, lessStr);
        const dl = if (deps.items.len == 0) "-" else try mem.join(a, ",", deps.items);
        try w.writer.print("pkg\t{s}\t{s}\t{s}\t{s}\t{s}\t{d}\t{s}\n", .{ p.name, p.version, p.build, p.file, p.sha256, p.size, dl });
    }
    const tk = try a.dupe([]const u8, tools.keys());
    mem.sort([]const u8, tk, {}, lessStr);
    for (tk) |t| try w.writer.print("tool\t{s}\n", .{t});
    for ([_]struct { []const u8, *std.StringArrayHashMapUnmanaged([]const u8) }{ .{ "pc", &pcs }, .{ "lib", &libs } }) |kind| {
        const keys = try a.dupe([]const u8, kind[1].keys());
        mem.sort([]const u8, keys, {}, lessStr);
        for (keys) |k| try w.writer.print("{s}\t{s}\t{s}\n", .{ kind[0], k, kind[1].get(k).? });
    }
    return w.written();
}

const PathsJson = struct { paths: []const struct { _path: []const u8 } };

/// The `_path`s of a .conda's info/paths.json.
fn condaPaths(a: mem.Allocator, bytes: []const u8) ![]const []const u8 {
    const text = try conda.infoFile(a, bytes, "info/paths.json");
    const parsed = try std.json.parseFromSliceLeaky(PathsJson, a, text, .{ .ignore_unknown_fields = true });
    var out: std.ArrayList([]const u8) = .empty;
    for (parsed.paths) |p| try out.append(a, p._path);
    return out.items;
}

fn sha256Hex(bytes: []const u8) [64]u8 {
    var d: [32]u8 = undefined;
    Sha256.hash(bytes, &d, .{});
    return std.fmt.bytesToHex(d, .lower);
}

/// The package's .conda, checked: from `pkgs_dir`, else downloaded there.
fn archive(a: mem.Allocator, io: Io, env: *std.process.Environ.Map, pkgs_dir: []const u8, p: LockPkg) ![]const u8 {
    const cwd = Io.Dir.cwd();
    const dest = try std.fmt.allocPrint(a, "{s}/{s}", .{ pkgs_dir, p.file });
    const limit: Io.Limit = .limited(@intCast(p.size + 1));
    if (cwd.readFileAlloc(io, dest, a, limit)) |bytes| {
        if (bytes.len == p.size and mem.eql(u8, &sha256Hex(bytes), p.sha256)) return bytes;
    } else |_| {}
    try cwd.createDirPath(io, pkgs_dir);
    if (!try download.download(a, io, env, dest, &.{.{ .url = p.url }}, .{ .command = "zig run zigbuild/tools/zig_libs_tables.zig" })) return error.DownloadFailed;
    const bytes = try cwd.readFileAlloc(io, dest, a, limit);
    if (bytes.len != p.size or !mem.eql(u8, &sha256Hex(bytes), p.sha256)) {
        std.debug.print("error: {s}: not the lock's size and sha256\n", .{dest});
        return error.WrongSha256;
    }
    return bytes;
}

pub fn main(init: std.process.Init) !u8 {
    const a = init.arena.allocator();
    const io = init.io;
    const argv = try init.minimal.args.toSlice(a);
    if (download.child(a, io, init.environ_map, argv)) |code| return code;
    var lock: []const u8 = "pixi.lock";
    var out_dir: []const u8 = "zigbuild/libs";
    var pkgs_dir: []const u8 = "build/zig-libs-pkgs";
    var channel: []const u8 = default_channel;
    var wanted: std.ArrayList([]const u8) = .empty;
    var i: usize = 1;
    while (i < argv.len) : (i += 1) {
        const x: []const u8 = argv[i];
        if ((mem.eql(u8, x, "--lock") or mem.eql(u8, x, "--out") or mem.eql(u8, x, "--pkgs") or mem.eql(u8, x, "--channel")) and i + 1 < argv.len) {
            const v: []const u8 = argv[i + 1];
            switch (x[2]) {
                'l' => lock = v,
                'o' => out_dir = v,
                'p' => pkgs_dir = v,
                else => channel = mem.trimEnd(u8, v, "/"),
            }
            i += 1;
        } else if (mem.startsWith(u8, x, "-")) {
            std.debug.print("usage: zig run zigbuild/tools/zig_libs_tables.zig -- [--lock pixi.lock] [--out zigbuild/libs] [--pkgs build/zig-libs-pkgs] [--channel https://prefix.dev/universe] <subdir>...\n", .{});
            return 2;
        } else try wanted.append(a, x);
    }
    if (wanted.items.len == 0) try wanted.appendSlice(a, &subdirs);
    const text = try Io.Dir.cwd().readFileAlloc(io, lock, a, .limited(256 << 20));
    for (wanted.items) |sub| {
        const pkgs = try lockPkgs(a, text, channel, sub);
        if (pkgs.len == 0) {
            std.debug.print("{s}: {s} names no zig-* package; no manifest\n", .{ sub, lock });
            continue;
        }
        var paths: std.ArrayList([]const []const u8) = .empty;
        for (pkgs) |p| try paths.append(a, try condaPaths(a, try archive(a, io, init.environ_map, pkgs_dir, p)));
        const m = try manifest(a, sub, pkgs, paths.items);
        // what rzig reads must parse
        _ = try tables.parseManifest(a, m);
        const dest = try std.fmt.allocPrint(a, "{s}/manifest-{s}.tsv", .{ out_dir, sub });
        try Io.Dir.cwd().createDirPath(io, out_dir);
        try Io.Dir.cwd().writeFile(io, .{ .sub_path = dest, .data = m });
        std.debug.print("{s}: {d} packages -> {s}\n", .{ sub, pkgs.len, dest });
    }
    return 0;
}

// ---------------------------------------------------------------------------
// the check (run from the repository's root)

/// The problems of the committed tables against the lock's text, the
/// zig-* packages of `channel`.
pub fn check(a: mem.Allocator, io: Io, lock_text: []const u8, channel: []const u8, dir: []const u8) ![]const []const u8 {
    var problems: std.ArrayList([]const u8) = .empty;
    const cwd = Io.Dir.cwd();
    for (subdirs) |sub| {
        const pkgs = try lockPkgs(a, lock_text, channel, sub);
        const mp = try std.fmt.allocPrint(a, "{s}/manifest-{s}.tsv", .{ dir, sub });
        const mtext = cwd.readFileAlloc(io, mp, a, .limited(1 << 26)) catch |err| {
            if (pkgs.len > 0) try problems.append(a, try std.fmt.allocPrint(a, "{s}: {t}, and pixi.lock names {d} zig-* packages for {s}: zig run zigbuild/tools/zig_libs_tables.zig -- {s}", .{ mp, err, pkgs.len, sub, sub }));
            continue;
        };
        const m = tables.parseManifest(a, mtext) catch |err| {
            try problems.append(a, try std.fmt.allocPrint(a, "{s}: {t}", .{ mp, err }));
            continue;
        };
        if (!mem.eql(u8, m.subdir, sub)) try problems.append(a, try std.fmt.allocPrint(a, "{s}: its header names {s}", .{ mp, m.subdir }));
        if (m.pkgs.count() + m.tools.count() != pkgs.len) try problems.append(a, try std.fmt.allocPrint(a, "{s}: {d} packages, pixi.lock names {d}: zig run zigbuild/tools/zig_libs_tables.zig -- {s}", .{ mp, m.pkgs.count() + m.tools.count(), pkgs.len, sub }));
        for (pkgs) |lp| {
            if (!mem.eql(u8, lp.channel, m.channel)) try problems.append(a, try std.fmt.allocPrint(a, "{s}: channel {s}, pixi.lock's {s}", .{ mp, m.channel, lp.channel }));
            if (m.tools.contains(lp.name)) continue;
            const p = m.pkgs.get(lp.name) orelse {
                try problems.append(a, try std.fmt.allocPrint(a, "{s}: no {s} (pixi.lock: {s})", .{ mp, lp.name, lp.file }));
                continue;
            };
            var deps: std.ArrayList([]const u8) = .empty;
            for (lp.depends.items) |d| if (!m.tools.contains(d)) {
                for (deps.items) |x| {
                    if (mem.eql(u8, x, d)) break;
                } else try deps.append(a, d);
            };
            mem.sort([]const u8, deps.items, {}, lessStr);
            const want_deps = try mem.join(a, ",", deps.items);
            const got_deps = try mem.join(a, ",", p.depends);
            if (!mem.eql(u8, p.file, lp.file) or !mem.eql(u8, p.sha256, lp.sha256) or p.size != lp.size or
                !mem.eql(u8, p.version, lp.version) or !mem.eql(u8, p.build, lp.build) or !mem.eql(u8, want_deps, got_deps))
                try problems.append(a, try std.fmt.allocPrint(a, "{s}: {s} is {s} {s} {d} [{s}], pixi.lock's {s} {s} {d} [{s}]", .{ mp, lp.name, p.file, p.sha256, p.size, got_deps, lp.file, lp.sha256, lp.size, want_deps }));
        }
        const np = try std.fmt.allocPrint(a, "{s}/needs-{s}.tsv", .{ dir, sub });
        const ntext = cwd.readFileAlloc(io, np, a, .limited(1 << 24)) catch continue;
        const nd = tables.parseNeeds(a, ntext) catch |err| {
            try problems.append(a, try std.fmt.allocPrint(a, "{s}: {t}", .{ np, err }));
            continue;
        };
        if (!mem.eql(u8, nd.subdir, sub)) try problems.append(a, try std.fmt.allocPrint(a, "{s}: its header names {s}", .{ np, nd.subdir }));
        var it = nd.rows.iterator();
        while (it.next()) |e| {
            for (e.value_ptr.libs) |l| if (!m.pkgs.contains(l)) try problems.append(a, try std.fmt.allocPrint(a, "{s}: {s} needs {s}, which {s} does not have", .{ np, e.key_ptr.*, l, mp }));
            for (e.value_ptr.tools) |t| if (!m.pkgs.contains(t.package)) try problems.append(a, try std.fmt.allocPrint(a, "{s}: {s}'s tool {s} is in {s}, which {s} does not have", .{ np, e.key_ptr.*, t.program, t.package, mp }));
        }
    }
    return problems.items;
}

const testing = std.testing;

test "the committed tables are pixi.lock's (zigbuild/libs)" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const text = try Io.Dir.cwd().readFileAlloc(testing.io, "pixi.lock", a, .limited(256 << 20));
    const found = try check(a, testing.io, text, default_channel, "zigbuild/libs");
    for (found) |p| std.debug.print("zig-libs tables: error: {s}\n", .{p});
    try testing.expectEqual(@as(usize, 0), found.len);
}

const test_lock =
    \\environments:
    \\  default:
    \\    packages:
    \\      linux-64:
    \\      - conda: https://ch.invalid/u/linux-64/zig-a-1.0-zig_x_1.conda
    \\packages:
    \\- conda: https://ch.invalid/u/linux-64/zig-a-1.0-zig_x_1.conda
    \\  sha256: aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa
    \\  md5: 0
    \\  depends:
    \\  - zig-b >=2
    \\  - zig-toolchain
    \\  - __glibc >=2.17
    \\  - zig-b
    \\  license: MIT
    \\  size: 10
    \\- conda: https://ch.invalid/u/linux-64/zig-b-9f-zig_y_0.conda
    \\  sha256: bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb
    \\  size: 20
    \\- conda: https://ch.invalid/u/linux-64/zig-toolchain-0.17-h_0.conda
    \\  sha256: cccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccc
    \\  size: 30
    \\- conda: https://ch.invalid/u/win-64/zig-a-1.0-zig_w_1.conda
    \\  sha256: dddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddd
    \\  size: 40
    \\- conda: https://conda.invalid/cf/linux-64/zig-0.17.1-h_0.conda
    \\  sha256: ffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffff
    \\  size: 60
    \\- conda: https://ch.invalid/u/linux-64/r-zig-4.6.2-h_20.conda
    \\  sha256: eeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeee
    \\  size: 50
    \\
;

test "lockPkgs and manifest: the lock's zig-* records of one subdir, the manifest.py layout" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const pkgs = try lockPkgs(a, test_lock, "https://ch.invalid/u", "linux-64");
    try testing.expectEqual(@as(usize, 3), pkgs.len);
    try testing.expectEqualStrings("zig-a", pkgs[0].name);
    try testing.expectEqualStrings("1.0", pkgs[0].version);
    try testing.expectEqualStrings("zig_x_1", pkgs[0].build);
    try testing.expectEqualStrings("https://ch.invalid/u", pkgs[0].channel);
    try testing.expectEqual(@as(usize, 3), pkgs[0].depends.items.len);
    try testing.expectEqualStrings("9f", pkgs[1].version);
    try testing.expectEqual(@as(u64, 20), pkgs[1].size);
    try testing.expectEqual(@as(usize, 1), (try lockPkgs(a, test_lock, "https://ch.invalid/u", "win-64")).len);
    // another channel's zig-* (conda-forge's zig itself): only by its channel
    try testing.expectEqual(@as(usize, 1), (try lockPkgs(a, test_lock, "https://conda.invalid/cf", "linux-64")).len);
    const m = try manifest(a, "linux-64", pkgs, &.{
        &.{ "zig-libs/x86_64-linux-gnu/lib/liba.a", "zig-libs/x86_64-linux-gnu/lib/pkgconfig/a.pc", "zig-libs/x86_64-linux-gnu/include/a.h" },
        &.{ "zig-libs/x86_64-linux-gnu/lib/libb.a", "zig-libs/x86_64-linux-gnu/lib/liba.a", "zig-libs/x86_64-linux-gnu/lib/cmake/b.cmake" },
        &.{"bin/zig"},
    });
    try testing.expectEqualStrings("#rzlibs-manifest\t1\tlinux-64\tx86_64-linux-gnu\thttps://ch.invalid/u\n" ++
        "pkg\tzig-a\t1.0\tzig_x_1\tzig-a-1.0-zig_x_1.conda\taaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa\t10\tzig-b\n" ++
        "pkg\tzig-b\t9f\tzig_y_0\tzig-b-9f-zig_y_0.conda\tbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb\t20\t-\n" ++
        "tool\tzig-toolchain\n" ++
        "pc\ta\tzig-a\n" ++
        "lib\tliba.a\tzig-a\n" ++
        "lib\tlibb.a\tzig-b\n", m);
    _ = try tables.parseManifest(a, m);
    // the check: the manifest against the lock it came from, and a needs map
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    try tmp.dir.writeFile(testing.io, .{ .sub_path = "manifest-linux-64.tsv", .data = m });
    try tmp.dir.writeFile(testing.io, .{ .sub_path = "needs-linux-64.tsv", .data = "#rzig-needs\t1\tlinux-64\npackage\tlibs\ttools\np\tzig-a\tcmake:zig-cmake\n" });
    const root = try tmp.dir.realPathFileAlloc(testing.io, ".", a);
    const found = try check(a, testing.io, test_lock, "https://ch.invalid/u", root);
    // win-64's package has no manifest; zig-cmake is not in linux-64's
    try testing.expectEqual(@as(usize, 2), found.len);
    try testing.expect(mem.find(u8, found[0], "zig-cmake") != null);
    try testing.expect(mem.find(u8, found[1], "manifest-win-64.tsv") != null);
}
