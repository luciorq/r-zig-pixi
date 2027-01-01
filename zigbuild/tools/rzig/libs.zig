//! Libraries on demand (goal G36; the user's direction of 2026-12-18,
//! runtime-capabilities/IMPLEMENTATION.md "Libraries on demand"; record
//! .github/devdocs/g36-libs-on-demand/PLAN.md): before an R package's
//! configure runs, rzig looks the package up in a map of what it needs,
//! and fetches the libs-zig-pixi `zig-*` packages that are not there into
//! a per-user cache, from the channel, by the file name and sha256 a
//! manifest pins. Both tables ship in R_HOME/etc and so are fixed per
//! release:
//!
//!   etc/zig-libs-manifest.tsv  the zig-* packages the release's lock
//!                              names for this platform (written by
//!                              zigbuild/tools/zig_libs_tables.zig)
//!     #rzlibs-manifest  1  <subdir>  <triple>  <channel url>
//!     pkg   <name> <version> <build> <file> <sha256> <size> <depends>
//!     pc    <module> <package>     a lib/pkgconfig/<module>.pc
//!     lib   <libfoo.a> <package>   a lib/<file>.a
//!     tool  <package>              a package with no zig-libs files
//!   etc/zig-libs-needs.tsv     R package -> what its build needs
//!     #rzig-needs  1  <subdir>
//!     package  libs  tools         (the column names, once)
//!     <R package>  <zig-* packages, by commas, or ->  <tools or ->
//!   A tool is <program>:<zig-* package> (cmake:zig-cmake): fetched only
//!   when the program is not on PATH. A package not in the map, a
//!   platform without a map, or an R without the tables installs as
//!   before.
//!
//! The cache (cache.zig's root): <root>/zig-libs/<triple>, one merged
//! prefix (include/, lib/, lib/pkgconfig, bin/, share/) like an
//! environment's zig-libs, so environment.zig takes it as one more
//! zig-libs entry (after R's own, before R's environment) and
//! etc/Rcmd_environ puts its lib/pkgconfig after R's own zig-libs'.
//!   .rzlibs/<package>.rec   line 1 "<file>\t<sha256>", then its files
//!   .rzlibs/log.tsv         one line per fetch
//!   .rzlibs/lock            held (exclusive) while anything is fetched
//!   .rzlibs/dl/, tmp/       the download, the unpack directory
//! A package counts as installed when its record's first line is the
//! manifest's: the record is renamed into place last. An archive is
//! checked (size, sha256) before anything of it is unpacked; its files
//! are renamed into the prefix one by one, .pc files last, so pkg-config
//! sees a module once its library is there. A record of another build
//! (an older release's manifest) has its files removed first. A process
//! that finds everything installed takes no lock; one that waited for
//! the lock looks again before it fetches.
//!
//! A package of the closure that another zig-libs directory rzig compiles
//! against has already (R's own environment's, R_ZIG_EXTRA_ENV's: every
//! `pc` and `lib` file of the package there) is not fetched.
//!
//! The switches: R_ZIG_LIBS_FETCH (on when unset; 0, false or no: the
//! cache and the environments only, nothing is fetched, and a package
//! whose libraries are missing stops with one line), R_ZIG_LIBS_CHANNEL
//! (another channel: an http(s) url, or a directory with the channel's
//! <subdir>/<file> layout, the way to go through a proxy or offline).
const std = @import("std");
const builtin = @import("builtin");
const mem = std.mem;
const Io = std.Io;
const Sha256 = std.crypto.hash.sha2.Sha256;
const Ctx = @import("Ctx.zig");
const cache = @import("cache.zig");
const conda = @import("conda.zig");
const environment = @import("environment.zig");
const target = @import("target.zig");
const find_zig = @import("find_zig.zig");
const download = @import("download");
const tables_mod = @import("libs_tables.zig");
const windows = @import("windows.zig");

pub const manifest_file = "zig-libs-manifest.tsv";
pub const needs_file = "zig-libs-needs.tsv";
pub const fetch_switch = "R_ZIG_LIBS_FETCH";
pub const channel_var = "R_ZIG_LIBS_CHANNEL";
/// The stdout line of the install preflight (check.zig, patch 0009): the
/// cache's bin/, first on PATH for this package's configure and build.
pub const path_line = "R_ZIG_PACKAGE_PATH=";
/// Windows: the stdout line of the install preflight that names the cache
/// as Makeconf's R_TOOLS_SOFT for this package's configure and build
/// (patch 0009), when the map row names a zig-* package the cache serves
/// (`toolsSoft`).
pub const tools_soft_line = "R_TOOLS_SOFT=";

// ---------------------------------------------------------------------------
// the tables (libs_tables.zig)

pub const Pkg = tables_mod.Pkg;
pub const Manifest = tables_mod.Manifest;
pub const Needs = tables_mod.Needs;
pub const Tool = tables_mod.Tool;
pub const parseManifest = tables_mod.parseManifest;
pub const parseNeeds = tables_mod.parseNeeds;
pub const resolve = tables_mod.resolve;
pub const closure = tables_mod.closure;

// ---------------------------------------------------------------------------
// the cache

/// <cache root>/zig-libs/<triple> for rzig's target; null for a target
/// without zig-libs (a wasm one), or with no cache home.
pub fn cacheDir(ctx: *const Ctx) !?[]const u8 {
    const triple = target.zigLibs(ctx.target.os, ctx.target.arch) orelse return null;
    const root = cache.root(ctx) catch return null;
    return try ctx.fmt("{s}/zig-libs/{s}", .{ root, triple });
}

const Cache = struct {
    ctx: *Ctx,
    m: *const Manifest,
    /// <root>/zig-libs/<triple>
    prefix: []const u8,
    channel: []const u8,
    fetched: usize = 0,
    bytes: u64 = 0,

    fn path(c: *const Cache, comptime f: []const u8, args: anytype) ![]const u8 {
        return c.ctx.fmt("{s}/" ++ f, .{c.prefix} ++ args);
    }

    fn recordHead(c: *const Cache, p: Pkg) ![]const u8 {
        return c.ctx.fmt("{s}\t{s}", .{ p.file, p.sha256 });
    }

    fn record(c: *const Cache, p: Pkg) !?[]const u8 {
        return Io.Dir.cwd().readFileAlloc(c.ctx.io, try c.path(".rzlibs/{s}.rec", .{p.name}), c.ctx.arena, .limited(1 << 26)) catch |err| switch (err) {
            error.FileNotFound => null,
            else => |e| return e,
        };
    }

    fn installed(c: *const Cache, p: Pkg) !bool {
        const r = try c.record(p) orelse return false;
        var lines = mem.splitScalar(u8, r, '\n');
        return mem.eql(u8, lines.first(), try c.recordHead(p));
    }

    /// The exclusive lock on .rzlibs/lock, which the caller closes
    /// (closing releases it).
    fn lock(c: *const Cache) !Io.File {
        const cwd = Io.Dir.cwd();
        try cwd.createDirPath(c.ctx.io, try c.path(".rzlibs", .{}));
        const f = try cwd.createFile(c.ctx.io, try c.path(".rzlibs/lock", .{}), .{ .truncate = false });
        errdefer f.close(c.ctx.io);
        try f.lock(c.ctx.io, .exclusive);
        return f;
    }

    /// The archive's bytes, checked against the manifest: from a directory
    /// channel, else downloaded (download.zig: tries, proxy rules) to
    /// .rzlibs/dl/<file>, where a file put by hand is taken as well.
    fn archive(c: *Cache, gpa: mem.Allocator, p: Pkg) ![]const u8 {
        const ctx = c.ctx;
        const io = ctx.io;
        const cwd = Io.Dir.cwd();
        const http = mem.startsWith(u8, c.channel, "https://") or mem.startsWith(u8, c.channel, "http://");
        const base = if (mem.startsWith(u8, c.channel, "file://")) c.channel["file://".len..] else c.channel;
        const url = try ctx.fmt("{s}/{s}/{s}", .{ base, c.m.subdir, p.file });
        const limit: Io.Limit = .limited(@intCast(p.size + 1));
        if (!http) {
            const bytes = cwd.readFileAlloc(io, url, gpa, limit) catch |err| {
                ctx.warn("{s}: {t}", .{ url, err });
                return error.FetchFailed;
            };
            try check(ctx, p, bytes, url);
            return bytes;
        }
        try cwd.createDirPath(io, try c.path(".rzlibs/dl", .{}));
        const dest = try c.path(".rzlibs/dl/{s}", .{p.file});
        if (cwd.readFileAlloc(io, dest, gpa, limit)) |bytes| {
            if (check(ctx, p, bytes, dest)) |_| return bytes else |_| cwd.deleteFile(io, dest) catch {};
        } else |_| {}
        const ok = download.download(ctx.arena, io, ctx.env, dest, &.{.{ .url = url }}, .{ .command = "the install" }) catch |err| {
            ctx.warn("{s}: {t}", .{ url, err });
            return error.FetchFailed;
        };
        if (!ok) return error.FetchFailed;
        const bytes = cwd.readFileAlloc(io, dest, gpa, limit) catch |err| {
            ctx.warn("{s}: {t}", .{ dest, err });
            return error.FetchFailed;
        };
        check(ctx, p, bytes, url) catch |err| {
            cwd.deleteFile(io, dest) catch {};
            return err;
        };
        return bytes;
    }

    /// One package into the prefix; the caller holds the lock.
    fn install(c: *Cache, p: Pkg) !void {
        const ctx = c.ctx;
        const io = ctx.io;
        const cwd = Io.Dir.cwd();
        const t0 = Io.Clock.awake.now(io);
        var pa: std.heap.ArenaAllocator = .init(std.heap.page_allocator);
        defer pa.deinit();
        const gpa = pa.allocator();
        const bytes = try c.archive(gpa, p);
        const t1 = Io.Clock.awake.now(io);

        const tmp = try c.path(".rzlibs/tmp", .{});
        cwd.deleteTree(io, tmp) catch {};
        defer cwd.deleteTree(io, tmp) catch {};
        try cwd.createDirPath(io, tmp);
        {
            var d = try cwd.openDir(io, tmp, .{});
            defer d.close(io);
            conda.extractPkg(gpa, io, d, bytes) catch |err| {
                ctx.warn("{s}: cannot unpack ({t})", .{ p.file, err });
                return error.BadArchive;
            };
        }
        // the package's part: zig-libs/<triple>, on Windows below Library/
        const from = for ([_][]const u8{ "", "Library/" }) |lead| {
            const s = try ctx.fmt("{s}/{s}zig-libs/{s}", .{ tmp, lead, c.m.triple });
            if (ctx.isDir(s)) break s;
        } else {
            ctx.warn("{s}: no zig-libs/{s} directory in it", .{ p.file, c.m.triple });
            return error.NotALibraryPackage;
        };
        const Moved = struct {
            rel: []const u8,
            fn lessThan(_: void, x: @This(), y: @This()) bool {
                const xp = mem.endsWith(u8, x.rel, ".pc");
                const yp = mem.endsWith(u8, y.rel, ".pc");
                if (xp != yp) return yp; // .pc files last
                return mem.order(u8, x.rel, y.rel) == .lt;
            }
        };
        var files: std.ArrayList(Moved) = .empty;
        {
            var d = try cwd.openDir(io, from, .{ .iterate = true });
            defer d.close(io);
            var w = try d.walk(gpa);
            defer w.deinit();
            while (try w.next(io)) |e| {
                // `/` in the record on every OS
                const rel = try mem.replaceOwned(u8, ctx.arena, e.path, "\\", "/");
                if (e.kind == .directory) {
                    try cwd.createDirPath(io, try c.path("{s}", .{rel}));
                } else try files.append(ctx.arena, .{ .rel = rel });
            }
        }
        mem.sort(Moved, files.items, {}, Moved.lessThan);

        // a record of another build: its files go first
        if (try c.record(p)) |old| {
            var lines = mem.splitScalar(u8, old, '\n');
            _ = lines.first();
            while (lines.next()) |rel| if (rel.len > 0) cwd.deleteFile(io, try c.path("{s}", .{rel})) catch {};
            cwd.deleteFile(io, try c.path(".rzlibs/{s}.rec", .{p.name})) catch {};
        }
        var rec: Io.Writer.Allocating = .init(gpa);
        try rec.writer.print("{s}\n", .{try c.recordHead(p)});
        var done: usize = 0;
        errdefer for (files.items[0..done]) |f| {
            cwd.deleteFile(io, c.path("{s}", .{f.rel}) catch continue) catch {};
        };
        for (files.items) |f| {
            try cwd.rename(try ctx.fmt("{s}/{s}", .{ from, f.rel }), cwd, try c.path("{s}", .{f.rel}), io);
            done += 1;
            try rec.writer.print("{s}\n", .{f.rel});
        }
        const part = try c.path(".rzlibs/{s}.rec.part", .{p.name});
        try cwd.writeFile(io, .{ .sub_path = part, .data = rec.written() });
        try cwd.rename(part, cwd, try c.path(".rzlibs/{s}.rec", .{p.name}), io);
        cwd.deleteFile(io, try c.path(".rzlibs/dl/{s}", .{p.file})) catch {};

        const t2 = Io.Clock.awake.now(io);
        c.fetched += 1;
        c.bytes += bytes.len;
        const ms_get = t0.durationTo(t1).toMilliseconds();
        const ms_unpack = t1.durationTo(t2).toMilliseconds();
        logLine(c, try ctx.fmt("{d}\t{s}\t{s}\t{s}\t{d}\t{d}\t{d}\t{d}\n", .{
            Io.Clock.real.now(io).toSeconds(), p.name, p.version, p.build, bytes.len, files.items.len, ms_get, ms_unpack,
        })) catch {};
    }

    /// .rzlibs/log.tsv: time, package, version, build, bytes, files, ms to
    /// get, ms to unpack.
    fn logLine(c: *const Cache, line: []const u8) !void {
        const f = try Io.Dir.cwd().createFile(c.ctx.io, try c.path(".rzlibs/log.tsv", .{}), .{ .truncate = false });
        defer f.close(c.ctx.io);
        try f.writePositionalAll(c.ctx.io, line, try f.length(c.ctx.io));
    }
};

/// The archive's size and sha256 are the manifest's.
fn check(ctx: *const Ctx, p: Pkg, bytes: []const u8, where: []const u8) !void {
    if (bytes.len != p.size) {
        ctx.warn("{s}: {d} bytes, the manifest says {d}", .{ where, bytes.len, p.size });
        return error.WrongSize;
    }
    var digest: [Sha256.digest_length]u8 = undefined;
    Sha256.hash(bytes, &digest, .{});
    const actual = std.fmt.bytesToHex(digest, .lower);
    if (!mem.eql(u8, &actual, p.sha256)) {
        ctx.warn("{s}: sha256 {s} is not the manifest's {s}", .{ where, &actual, p.sha256 });
        return error.WrongSha256;
    }
}

// ---------------------------------------------------------------------------
// what to fetch

pub const Tables = struct {
    m: Manifest,
    needs: ?Needs,
};

/// R_HOME/etc's tables; null when R has no manifest (a build without
/// G36, a wasm R). A needs map is optional: a platform without one
/// installs every package as before.
pub fn tables(ctx: *Ctx, r_home: []const u8) !?Tables {
    const a = ctx.arena;
    const cwd = Io.Dir.cwd();
    const mp = try ctx.fmt("{s}/etc/" ++ manifest_file, .{r_home});
    const text = cwd.readFileAlloc(ctx.io, mp, a, .limited(1 << 26)) catch |err| switch (err) {
        error.FileNotFound => return null,
        else => |e| return e,
    };
    const m = parseManifest(a, text) catch |err| {
        ctx.warn("error: {s}: {t}", .{ mp, err });
        return error.BadTable;
    };
    const np = try ctx.fmt("{s}/etc/" ++ needs_file, .{r_home});
    const ntext = cwd.readFileAlloc(ctx.io, np, a, .limited(1 << 24)) catch |err| switch (err) {
        error.FileNotFound => return .{ .m = m, .needs = null },
        else => |e| return e,
    };
    const nd = parseNeeds(a, ntext) catch |err| {
        ctx.warn("error: {s}: {t}", .{ np, err });
        return error.BadTable;
    };
    if (!mem.eql(u8, nd.subdir, m.subdir)) {
        ctx.warn("error: {s} is for {s}, the manifest for {s}", .{ np, nd.subdir, m.subdir });
        return error.BadTable;
    }
    return .{ .m = m, .needs = nd };
}

/// The other zig-libs directories rzig compiles against (R's own
/// environment's, R_ZIG_EXTRA_ENV's), not the cache.
fn otherZigLibs(ctx: *Ctx, prefix: []const u8) ![]const []const u8 {
    var out: std.ArrayList([]const u8) = .empty;
    for (try environment.list(ctx)) |e| {
        if (!e.zig_libs or mem.eql(u8, e.dir, prefix)) continue;
        try out.append(ctx.arena, e.dir);
    }
    return out.items;
}

/// Every pc and lib file of package `name` is in `dir`.
fn presentIn(ctx: *const Ctx, m: *const Manifest, name: []const u8, dir: []const u8) !bool {
    const marks = m.markers.get(name) orelse return false;
    if (marks.items.len == 0) return false;
    for (marks.items) |mk| if (!ctx.isFile(try ctx.fmt("{s}/{s}", .{ dir, mk }))) return false;
    return true;
}

pub const Plan = struct {
    /// to fetch, a package after the ones it depends on
    fetch: []const Pkg,
    /// what the cache serves, the packages to fetch included
    from_cache: []const []const u8,
};

/// The packages `roots` (and their depends) need from the cache: those no
/// other zig-libs directory has, split by whether the cache has them.
pub fn plan(ctx: *Ctx, m: *const Manifest, prefix: []const u8, roots: []const []const u8) !Plan {
    const a = ctx.arena;
    var seen: std.StringHashMapUnmanaged(void) = .empty;
    var order: std.ArrayList([]const u8) = .empty;
    for (roots) |r| try closure(a, m, r, &seen, &order);
    const others = try otherZigLibs(ctx, prefix);
    const c: Cache = .{ .ctx = ctx, .m = m, .prefix = prefix, .channel = "" };
    var fetch: std.ArrayList(Pkg) = .empty;
    var from_cache: std.ArrayList([]const u8) = .empty;
    outer: for (order.items) |n| {
        for (others) |d| if (try presentIn(ctx, m, n, d)) continue :outer;
        const p = m.pkgs.get(n).?;
        try from_cache.append(a, n);
        if (!try c.installed(p)) try fetch.append(a, p);
    }
    return .{ .fetch = fetch.items, .from_cache = from_cache.items };
}

/// R_ZIG_LIBS_FETCH: on when unset (as R_ZIG_MACHO_BINDCHECK), else the
/// onoff rule.
pub fn fetchOn(ctx: *Ctx) bool {
    if (ctx.env.get(fetch_switch) == null) return true;
    return ctx.on(fetch_switch);
}

pub const Fetched = struct { count: usize, bytes: u64, ms: i64 };

/// The plan's packages into the cache, under its lock. error.FetchFailed
/// after a line that names the package.
pub fn fetchAll(ctx: *Ctx, m: *const Manifest, prefix: []const u8, pkgs: []const Pkg) !Fetched {
    const io = ctx.io;
    var c: Cache = .{
        .ctx = ctx,
        .m = m,
        .prefix = prefix,
        .channel = mem.trimEnd(u8, ctx.getenv(channel_var) orelse m.channel, "/"),
    };
    const t0 = Io.Clock.awake.now(io);
    const l = c.lock() catch |err| {
        ctx.warn("error: cannot lock the zig-libs cache {s}: {t}", .{ prefix, err });
        return error.FetchFailed;
    };
    defer l.close(io);
    for (pkgs) |p| {
        if (try c.installed(p)) continue; // another process did it while this one waited
        c.install(p) catch |err| {
            ctx.warn("error: {s} {s} ({s}) could not be fetched into {s}: {t}", .{ p.name, p.version, p.file, prefix, err });
            return error.FetchFailed;
        };
    }
    return .{ .count = c.fetched, .bytes = c.bytes, .ms = t0.durationTo(Io.Clock.awake.now(io)).toMilliseconds() };
}

fn names(ctx: *const Ctx, pkgs: []const Pkg) ![]const u8 {
    var out: std.ArrayList(u8) = .empty;
    for (pkgs, 0..) |p, i| try out.print(ctx.arena, "{s}{s}", .{ if (i > 0) ", " else "", p.name });
    return out.items;
}

pub const ForPackage = struct {
    /// 0: go on; 1: stop (a line said why)
    code: u8 = 0,
    /// the cache's bin/, for this package's PATH (`path_line`)
    path: ?[]const u8 = null,
    /// Windows: the cache, for this package's R_TOOLS_SOFT
    /// (`tools_soft_line`, `toolsSoft`)
    tools_soft: ?[]const u8 = null,
};

/// Windows: the cache `prefix` (with `/`) as Makeconf's R_TOOLS_SOFT for
/// a package whose map row names a zig-* package the cache serves (G36,
/// just-works F117). Packages copy $(R_TOOLS_SOFT)/share/gdal, share/proj
/// or share/udunits (sf, terra, gdalraster, udunits2, PROJ: some of them
/// unquoted, so `/`), and Rcmd_environ defaults R_TOOLS_SOFT to R's own
/// zig-libs, which then has no such directory. A value the user set is
/// kept: R CMD has read Rcmd_environ by now, so the cache takes its place
/// only when it is unset, empty or R_ZIG_LIBS (`windows.samePath`: case,
/// `/` or `\`). LOCAL_SOFT stays. null on other OSes, where Makeconf has
/// no R_TOOLS_SOFT.
pub fn toolsSoft(ctx: *Ctx, prefix: []const u8) !?[]const u8 {
    if (ctx.target.os != .windows) return null;
    if (ctx.getenv("R_TOOLS_SOFT")) |cur| {
        const own = ctx.getenv("R_ZIG_LIBS") orelse return null;
        if (!try windows.samePath(ctx, cur, own)) return null;
    }
    return try mem.replaceOwned(u8, ctx.arena, shortIfSpaced(ctx.arena, prefix), "\\", "/");
}

extern "kernel32" fn GetShortPathNameW(long: [*:0]const u16, short: [*]u16, len: u32) callconv(.winapi) u32;

/// Windows: `path`'s 8.3 short form when it has a space and its volume
/// keeps short names (NTFS's default on C:); `path` otherwise, also when
/// the short form still has one. Some packages read R_TOOLS_SOFT unquoted,
/// as under Rtools: udunits2's Makevars.ucrt copies
/// $(R_TOOLS_SOFT)/share/udunits/* with a bare cp, which a user name with
/// a space broke ("cp: cannot stat 'C:/rz'"; the just-works lane's test,
/// 2027-01-01). The path must exist: the cache, fetched by then.
fn shortIfSpaced(arena: mem.Allocator, path: []const u8) []const u8 {
    if (builtin.os.tag != .windows or mem.indexOfScalar(u8, path, ' ') == null) return path;
    const w = std.unicode.utf8ToUtf16LeAllocZ(arena, path) catch return path;
    const buf = arena.alloc(u16, 32768) catch return path;
    const n = GetShortPathNameW(w.ptr, buf.ptr, @intCast(buf.len));
    if (n == 0 or n > buf.len) return path;
    const short = std.unicode.utf16LeToUtf8Alloc(arena, buf[0..n]) catch return path;
    return if (mem.indexOfScalar(u8, short, ' ') == null) short else path;
}

/// The install preflight's step (check.zig, `--rzig-check=package`): what
/// the map says `pkg` needs, fetched into the cache unless another
/// zig-libs directory or the cache has it.
pub fn forPackage(ctx: *Ctx, r_home: []const u8, pkg: []const u8) !ForPackage {
    const t = (tables(ctx, r_home) catch return .{ .code = 1 }) orelse return .{};
    const needs = t.needs orelse return .{};
    const need = needs.rows.get(pkg) orelse return .{};
    const prefix = (try cacheDir(ctx)) orelse {
        ctx.warn("error: {s} needs zig-* libraries, and there is no cache directory (set XDG_CACHE_HOME or HOME)", .{pkg});
        return .{ .code = 1 };
    };
    const a = ctx.arena;
    var roots: std.ArrayList([]const u8) = .empty;
    for (need.libs) |l| {
        if (!t.m.pkgs.contains(l)) {
            ctx.warn("error: {s}: the map names {s}, which the manifest ({s}) does not have", .{ pkg, l, t.m.subdir });
            return .{ .code = 1 };
        }
        try roots.append(a, l);
    }
    for (need.tools) |tool| {
        if (try find_zig.onPath(ctx, tool.program) != null) continue;
        if (!t.m.pkgs.contains(tool.package)) {
            ctx.warn("error: {s}: the map names {s}, which the manifest ({s}) does not have", .{ pkg, tool.package, t.m.subdir });
            return .{ .code = 1 };
        }
        try roots.append(a, tool.package);
    }
    const p = try plan(ctx, &t.m, prefix, roots.items);
    if (p.fetch.len > 0) {
        if (!fetchOn(ctx)) {
            ctx.warn("error: {s} needs {s} (zig-* libraries), which neither R's environment nor the cache {s} has, and " ++ fetch_switch ++ " is off: unset it to fetch them, or install them into the environment", .{ pkg, try names(ctx, p.fetch), prefix });
            return .{ .code = 1 };
        }
        const f = fetchAll(ctx, &t.m, prefix, p.fetch) catch {
            ctx.warn("error: {s} needs {s}, which could not be fetched (see above); nothing of a package that failed is in the cache", .{ pkg, try names(ctx, p.fetch) });
            return .{ .code = 1 };
        };
        if (f.count == 0) {
            // another install held the lock and fetched them meanwhile
            ctx.warn("{s}: its zig-* packages are in the cache {s}, fetched by another install it waited {d} ms for", .{ pkg, prefix, f.ms });
        } else ctx.warn("{s}: fetched {d} zig-* packages ({d} bytes) in {d} ms into {s}", .{ pkg, f.count, f.bytes, f.ms, prefix });
    }
    if (p.from_cache.len == 0) return .{};
    const bin = try ctx.fmt("{s}/bin", .{prefix});
    // R_TOOLS_SOFT: when the row's own libraries (not only their depends
    // or a tool) come from the cache, fetched now or before
    const row_cached = for (need.libs) |l| {
        if (inList(p.from_cache, l)) break true;
    } else false;
    return .{
        .path = if (ctx.isDir(bin)) bin else null,
        .tools_soft = if (row_cached) try toolsSoft(ctx, prefix) else null,
    };
}

/// Whether R_HOME/etc's map gives `pkg` the program `program` as a tool
/// (its row's tools column, such as `cmake:zig-cmake`). forPackage then
/// puts the cache's bin/ on the package's PATH, or stops with a line of
/// its own, so the preflight's cmake note stays quiet for such a package
/// (just-works' RcppParallel run on win-64, 2026-12-31: the note said the
/// build would stop, then the fetch brought cmake and the build ran).
/// Read without a warning: forPackage reads the tables again and names
/// what is wrong with them.
pub fn mapGivesTool(ctx: *Ctx, r_home: []const u8, pkg: []const u8, program: []const u8) bool {
    const mp = ctx.fmt("{s}/etc/" ++ manifest_file, .{r_home}) catch return false;
    if (!ctx.isFile(mp)) return false; // no manifest: forPackage does nothing
    const np = ctx.fmt("{s}/etc/" ++ needs_file, .{r_home}) catch return false;
    const text = Io.Dir.cwd().readFileAlloc(ctx.io, np, ctx.arena, .limited(1 << 24)) catch return false;
    const nd = parseNeeds(ctx.arena, text) catch return false;
    const need = nd.rows.get(pkg) orelse return false;
    for (need.tools) |tool| if (mem.eql(u8, tool.program, program)) return true;
    return false;
}

fn inList(list: []const []const u8, x: []const u8) bool {
    for (list) |y| if (mem.eql(u8, x, y)) return true;
    return false;
}

// ---------------------------------------------------------------------------
// rzig libs

const usage =
    \\usage: rzig libs want <name>...   fetch zig-* packages (a package, pkg-config module or library)
    \\       rzig libs need <R package>  what the map says the package needs, and what is missing
    \\       rzig libs list             the packages in the cache
    \\       rzig libs dir              the cache directory
    \\  (R_HOME's etc/zig-libs-manifest.tsv; --manifest <file> and --needs <file> name others)
    \\
;

/// R_HOME, two directories above rzig's own (R_HOME/bin/toolchain), else
/// $R_HOME.
fn rHome(ctx: *Ctx) ?[]const u8 {
    if (environment.toolchain(ctx)) |tc| {
        const suffix = "/bin/toolchain";
        if (mem.endsWith(u8, tc, suffix)) return tc[0 .. tc.len - suffix.len];
    }
    return ctx.getenv("R_HOME");
}

pub fn run(ctx: *Ctx, args: []const []const u8) !u8 {
    if (args.len == 0) {
        std.debug.print("{s}", .{usage});
        return 2;
    }
    var manifest_path: ?[]const u8 = null;
    var needs_path: ?[]const u8 = null;
    var rest: std.ArrayList([]const u8) = .empty;
    var i: usize = 1;
    while (i < args.len) : (i += 1) {
        if ((mem.eql(u8, args[i], "--manifest") or mem.eql(u8, args[i], "--needs")) and i + 1 < args.len) {
            if (args[i][2] == 'm') manifest_path = args[i + 1] else needs_path = args[i + 1];
            i += 1;
        } else try rest.append(ctx.arena, args[i]);
    }
    const cmd = args[0];
    const prefix = (try cacheDir(ctx)) orelse {
        ctx.warn("error: no cache directory (set XDG_CACHE_HOME or HOME)", .{});
        return 1;
    };
    if (mem.eql(u8, cmd, "dir")) return emit(ctx, try ctx.fmt("{s}\n", .{prefix}));
    const a = ctx.arena;
    const cwd = Io.Dir.cwd();
    var t: Tables = undefined;
    if (manifest_path) |mp| {
        t.m = parseManifest(a, try cwd.readFileAlloc(ctx.io, mp, a, .limited(1 << 26))) catch |err| {
            ctx.warn("error: {s}: {t}", .{ mp, err });
            return 2;
        };
        t.needs = null;
        if (needs_path) |np| {
            t.needs = parseNeeds(a, try cwd.readFileAlloc(ctx.io, np, a, .limited(1 << 24))) catch |err| {
                ctx.warn("error: {s}: {t}", .{ np, err });
                return 2;
            };
        }
    } else {
        const home = rHome(ctx) orelse {
            ctx.warn("error: no R_HOME (rzig is not in R_HOME/bin/toolchain): name the tables with --manifest", .{});
            return 2;
        };
        t = (tables(ctx, home) catch return 2) orelse {
            ctx.warn("error: {s}/etc has no " ++ manifest_file, .{home});
            return 2;
        };
    }
    const c: Cache = .{ .ctx = ctx, .m = &t.m, .prefix = prefix, .channel = "" };
    if (mem.eql(u8, cmd, "list")) {
        var text: std.ArrayList(u8) = .empty;
        for (t.m.pkgs.values()) |p| if (try c.installed(p)) try text.print(a, "{s}\t{s}\t{s}\n", .{ p.name, p.version, p.build });
        return emit(ctx, text.items);
    }
    if (mem.eql(u8, cmd, "need")) {
        if (rest.items.len != 1) {
            std.debug.print("{s}", .{usage});
            return 2;
        }
        const nd = t.needs orelse return emit(ctx, try ctx.fmt("no map for {s}: every package installs as before\n", .{t.m.subdir}));
        const need = nd.rows.get(rest.items[0]) orelse return emit(ctx, try ctx.fmt("{s}: not in the map ({s})\n", .{ rest.items[0], t.m.subdir }));
        var roots: std.ArrayList([]const u8) = .empty;
        try roots.appendSlice(a, need.libs);
        var text: std.ArrayList(u8) = .empty;
        for (need.tools) |tool| {
            const found = try find_zig.onPath(ctx, tool.program);
            if (found == null) try roots.append(a, tool.package);
            try text.print(a, "tool {s}: {s}\n", .{ tool.program, found orelse tool.package });
        }
        const p = try plan(ctx, &t.m, prefix, roots.items);
        try text.print(a, "libs: {s}\nfrom the cache: {d} packages; to fetch: {s}\n", .{ if (need.libs.len > 0) try mem.join(a, ",", need.libs) else "-", p.from_cache.len, if (p.fetch.len > 0) try names(ctx, p.fetch) else "-" });
        return emit(ctx, text.items);
    }
    if (!mem.eql(u8, cmd, "want") or rest.items.len == 0) {
        std.debug.print("{s}", .{usage});
        return 2;
    }
    var roots: std.ArrayList([]const u8) = .empty;
    var unknown = false;
    for (rest.items) |n| {
        if (try resolve(a, &t.m, n)) |p| try roots.append(a, p) else {
            ctx.warn("'{s}' is not a zig-* package, pkg-config module or library of the manifest ({s}, {d} packages)", .{ n, t.m.subdir, t.m.pkgs.count() });
            unknown = true;
        }
    }
    const p = try plan(ctx, &t.m, prefix, roots.items);
    if (p.fetch.len > 0) {
        if (!fetchOn(ctx)) {
            ctx.warn("error: {s} not in the cache {s}, and " ++ fetch_switch ++ " is off", .{ try names(ctx, p.fetch), prefix });
            return 1;
        }
        const f = fetchAll(ctx, &t.m, prefix, p.fetch) catch return 1;
        ctx.warn("fetched {d} zig-* packages ({d} bytes) in {d} ms", .{ f.count, f.bytes, f.ms });
    }
    _ = try emit(ctx, try ctx.fmt("{s}\n", .{prefix}));
    return if (unknown) 3 else 0;
}

fn emit(ctx: *Ctx, s: []const u8) !u8 {
    if (ctx.echoed) |e| {
        try e.appendSlice(ctx.arena, s);
        return 0;
    }
    try Io.File.stdout().writeStreamingAll(ctx.io, s);
    return 0;
}

// ---------------------------------------------------------------------------

const testing = std.testing;
const testutil = @import("testutil.zig");

const test_manifest = tables_mod.test_manifest;
const testManifestText = tables_mod.testManifestText;
const zeros = tables_mod.zeros;

/// A directory channel with zig-a, zig-b and zig-cmake for linux-64, the
/// manifest (its sha256 the archives'), and R_HOME/etc with both tables.
const TestChannel = struct {
    m: Manifest,
    shas: [3][]const u8,

    fn make(f: *testutil.Fixture, needs: []const u8) !TestChannel {
        const a = f.ctx.arena;
        const T = conda.TestFile;
        const contents = [3][]const T{
            &.{ .{ .path = "zig-libs/x86_64-linux-gnu/lib/liba.a", .data = "A" }, .{ .path = "zig-libs/x86_64-linux-gnu/lib/pkgconfig/a.pc", .data = "Libs: -la\n" }, .{ .path = "zig-libs/x86_64-linux-gnu/include/a.h", .data = "int a;\n" } },
            &.{ .{ .path = "zig-libs/x86_64-linux-gnu/lib/libb.a", .data = "B" }, .{ .path = "zig-libs/x86_64-linux-gnu/lib/pkgconfig/b-1.0.pc", .data = "Libs: -lb\n" } },
            &.{.{ .path = "zig-libs/x86_64-linux-gnu/bin/cmake", .data = "#!/bin/sh\n", .mode = 0o755 }},
        };
        const files = [3][]const u8{ "zig-a-1.0-zig_x_1.conda", "zig-b-2.0-zig_y_0.conda", "zig-cmake-4.4.5-zig_z_2.conda" };
        var shas: [3][]const u8 = undefined;
        var sizes: [3]usize = undefined;
        for (contents, files, 0..) |c, name, i| {
            const bytes = try conda.testConda(a, &.{}, c, true);
            try f.write(f.fmt("ch/linux-64/{s}", .{name}), bytes, .default_file);
            var d: [32]u8 = undefined;
            Sha256.hash(bytes, &d, .{});
            shas[i] = try a.dupe(u8, &std.fmt.bytesToHex(d, .lower));
            sizes[i] = bytes.len;
        }
        var text = try testManifestText(a, shas);
        text = try mem.replaceOwned(u8, a, text, "\t10\t", f.fmt("\t{d}\t", .{sizes[0]}));
        text = try mem.replaceOwned(u8, a, text, "\t20\t", f.fmt("\t{d}\t", .{sizes[1]}));
        text = try mem.replaceOwned(u8, a, text, "\t30\t", f.fmt("\t{d}\t", .{sizes[2]}));
        text = try mem.replaceOwned(u8, a, text, "https://example.invalid/ch/", f.path("ch"));
        try f.write("R/etc/" ++ manifest_file, text, .default_file);
        try f.write("R/etc/" ++ needs_file, needs, .default_file);
        try f.env.put("XDG_CACHE_HOME", f.path("cache"));
        return .{ .m = try parseManifest(a, text), .shas = shas };
    }
};

const test_needs =
    "#rzig-needs\t1\tlinux-64\n" ++
    "package\tlibs\ttools\n" ++
    "pa\tzig-a\t-\n" ++
    "pb\tzig-b\t-\n" ++
    "pt\t-\tnocmake-here:zig-cmake\n" ++
    "bad\tzig-none\t-\n";

test "forPackage: fetch from a directory channel, the closure, the record; again from the cache; a package not in the map" {
    var f: testutil.Fixture = undefined;
    try f.init(.linux);
    defer f.deinit();
    f.ctx.target.arch = .x86_64;
    const ch = try TestChannel.make(&f, test_needs);
    const r = f.path("R");
    const prefix = f.path("cache/r-zig/zig-libs/x86_64-linux-gnu");
    // not in the map: nothing, no cache made
    try testing.expectEqual(ForPackage{}, try forPackage(&f.ctx, r, "ggplot2"));
    try testing.expect(!f.ctx.isDir(prefix));
    const got = try forPackage(&f.ctx, r, "pa");
    try testing.expectEqual(@as(u8, 0), got.code);
    try testing.expect(got.path == null); // no bin/ yet
    try testing.expect(got.tools_soft == null); // linux: no R_TOOLS_SOFT
    for ([_][]const u8{ "lib/liba.a", "lib/libb.a", "lib/pkgconfig/a.pc", "include/a.h" }) |x| try testing.expect(f.ctx.isFile(f.fmt("{s}/{s}", .{ prefix, x })));
    const rec = try Io.Dir.cwd().readFileAlloc(testing.io, f.fmt("{s}/.rzlibs/zig-a.rec", .{prefix}), f.ctx.arena, .unlimited);
    try testing.expect(mem.startsWith(u8, rec, f.fmt("zig-a-1.0-zig_x_1.conda\t{s}\n", .{ch.shas[0]})));
    // .pc files last in the record (the order they were moved in)
    try testing.expect(mem.endsWith(u8, rec, "lib/pkgconfig/a.pc\n"));
    try testing.expect(mem.find(u8, f.takeWarnings(), "pa: fetched 2 zig-* packages") != null);
    // again: everything there, nothing fetched, and with fetching off too
    try f.env.put(fetch_switch, "0");
    try testing.expectEqual(@as(u8, 0), (try forPackage(&f.ctx, r, "pa")).code);
    try testing.expectEqualStrings("", f.takeWarnings());
    // the tool: its bin/ for the package's PATH, when the program is not on PATH
    try testing.expectEqual(@as(u8, 1), (try forPackage(&f.ctx, r, "pt")).code);
    const w = f.takeWarnings();
    try testing.expect(mem.find(u8, w, "pt needs zig-cmake (zig-* libraries)") != null);
    try testing.expect(mem.find(u8, w, fetch_switch ++ " is off") != null);
    _ = f.env.swapRemove(fetch_switch);
    const pt = try forPackage(&f.ctx, r, "pt");
    try testing.expectEqualStrings(f.fmt("{s}/bin", .{prefix}), pt.path.?);
    // a map row naming a package the manifest lacks: a stop
    try testing.expectEqual(@as(u8, 1), (try forPackage(&f.ctx, r, "bad")).code);
    // the tools column, for the preflight's cmake note: no warning of its own
    _ = f.takeWarnings();
    try testing.expect(mapGivesTool(&f.ctx, r, "pt", "nocmake-here"));
    try testing.expect(!mapGivesTool(&f.ctx, r, "pt", "cmake"));
    try testing.expect(!mapGivesTool(&f.ctx, r, "pa", "nocmake-here"));
    try testing.expect(!mapGivesTool(&f.ctx, r, "ggplot2", "nocmake-here"));
    try testing.expect(!mapGivesTool(&f.ctx, f.path("nowhere"), "pt", "nocmake-here"));
    try testing.expectEqualStrings("", f.takeWarnings());
    // rzig libs list
    try testing.expectEqual(@as(u8, 0), try run(&f.ctx, &.{ "list", "--manifest", f.path("R/etc/" ++ manifest_file) }));
    try testing.expectEqualStrings("zig-a\t1.0\tzig_x_1\nzig-b\t2.0\tzig_y_0\nzig-cmake\t4.4.5\tzig_z_2\n", f.takeEchoed());
}

test "forPackage: a package another zig-libs directory has is not fetched; a wrong sha256 leaves nothing" {
    var f: testutil.Fixture = undefined;
    try f.init(.linux);
    defer f.deinit();
    f.ctx.target.arch = .x86_64;
    _ = try TestChannel.make(&f, test_needs);
    const r = f.path("R");
    const prefix = f.path("cache/r-zig/zig-libs/x86_64-linux-gnu");
    // R's own environment's zig-libs has zig-b (every pc and lib file)
    f.ctx.self_exe = f.path("env/lib/R/bin/toolchain/zig-cc");
    try f.touch("env/zig-libs/x86_64-linux-gnu/lib/libb.a");
    try f.touch("env/zig-libs/x86_64-linux-gnu/lib/pkgconfig/b-1.0.pc");
    try testing.expectEqual(@as(u8, 0), (try forPackage(&f.ctx, r, "pa")).code);
    try testing.expect(f.ctx.isFile(f.fmt("{s}/lib/liba.a", .{prefix})));
    try testing.expect(!f.ctx.isFile(f.fmt("{s}/lib/libb.a", .{prefix})));
    try testing.expect(mem.find(u8, f.takeWarnings(), "fetched 1 zig-* packages") != null);
    // only part of it there: fetched
    try f.write("R/etc/" ++ needs_file, "#rzig-needs\t1\tlinux-64\npackage\tlibs\ttools\npb\tzig-b\t-\n", .default_file);
    try Io.Dir.cwd().deleteFile(testing.io, f.path("env/zig-libs/x86_64-linux-gnu/lib/libb.a"));
    // a corrupt archive in the channel: a stop that names it, nothing in the cache
    try f.write("ch/linux-64/zig-b-2.0-zig_y_0.conda", "not the archive", .default_file);
    try testing.expectEqual(@as(u8, 1), (try forPackage(&f.ctx, r, "pb")).code);
    const w = f.takeWarnings();
    try testing.expect(mem.find(u8, w, "zig-b 2.0 (zig-b-2.0-zig_y_0.conda) could not be fetched") != null);
    try testing.expect(mem.find(u8, w, "pb needs zig-b, which could not be fetched") != null);
    try testing.expect(!f.ctx.isFile(f.fmt("{s}/lib/libb.a", .{prefix})));
    try testing.expect(!f.ctx.isFile(f.fmt("{s}/.rzlibs/zig-b.rec", .{prefix})));
}

test "forPackage on Windows: R_TOOLS_SOFT names the cache for a row it serves, fetched or not; a user's value kept; not for a row of depends or tools only" {
    var f: testutil.Fixture = undefined;
    try f.init(.windows);
    defer f.deinit();
    f.ctx.target.arch = .x86_64;
    _ = try TestChannel.make(&f, test_needs);
    const r = f.path("R");
    const prefix = f.path("cache/r-zig/zig-libs/x86_64-windows-gnu");
    // Rcmd_environ's default: R_TOOLS_SOFT is R_ZIG_LIBS
    try f.env.put("R_ZIG_LIBS", "C:/R/lib/R/../../zig-libs/x86_64-windows-gnu");
    try f.env.put("R_TOOLS_SOFT", "C:/R/lib/R/../../zig-libs/x86_64-windows-gnu");
    const got = try forPackage(&f.ctx, r, "pa");
    try testing.expectEqual(@as(u8, 0), got.code);
    try testing.expectEqualStrings(prefix, got.tools_soft.?);
    try testing.expect(f.ctx.isFile(f.fmt("{s}/lib/liba.a", .{prefix})));
    try testing.expect(mem.find(u8, f.takeWarnings(), "pa: fetched 2 zig-* packages") != null);
    // again, nothing to fetch (the cache has it): the same line
    const again = try forPackage(&f.ctx, r, "pa");
    try testing.expectEqualStrings("", f.takeWarnings());
    try testing.expectEqualStrings(prefix, again.tools_soft.?);
    // a row of tools only: the cache's bin/, no R_TOOLS_SOFT
    const pt = try forPackage(&f.ctx, r, "pt");
    try testing.expectEqualStrings(f.fmt("{s}/bin", .{prefix}), pt.path.?);
    try testing.expect(pt.tools_soft == null);
    // a value the user set: kept (no line)
    try f.env.put("R_TOOLS_SOFT", "D:/mysoft");
    const mine = try forPackage(&f.ctx, r, "pa");
    try testing.expectEqual(@as(u8, 0), mine.code);
    try testing.expect(mine.tools_soft == null);
    // R's own zig-libs has the row's package: nothing from the cache for
    // it, no line, even though its depend comes from the cache
    try f.env.put("R_TOOLS_SOFT", "C:/R/lib/R/../../zig-libs/x86_64-windows-gnu");
    f.ctx.self_exe = f.path("env/Library/lib/R/bin/toolchain/gcc.exe");
    try f.touch("env/Library/zig-libs/x86_64-windows-gnu/lib/liba.a");
    try f.touch("env/Library/zig-libs/x86_64-windows-gnu/lib/pkgconfig/a.pc");
    try testing.expect((try forPackage(&f.ctx, r, "pa")).tools_soft == null);
}

test "shortIfSpaced: a path with a space, its 8.3 form on Windows where the volume keeps them; else the path" {
    var f: testutil.Fixture = undefined;
    try f.init(.windows);
    defer f.deinit();
    try f.write("a b/c.txt", "", .default_file);
    const p = f.path("a b");
    const s = shortIfSpaced(f.ctx.arena, p);
    if (builtin.os.tag == .windows) {
        try testing.expect(mem.indexOfScalar(u8, s, ' ') == null or mem.eql(u8, s, p));
    } else try testing.expectEqualStrings(p, s);
    const q = f.path("nospace");
    try testing.expectEqualStrings(q, shortIfSpaced(f.ctx.arena, q));
}

test "toolsSoft: unset, empty or R_ZIG_LIBS in any spelling is replaced, with `/`; a user's value is not; never on linux" {
    var f: testutil.Fixture = undefined;
    try f.init(.windows);
    defer f.deinit();
    const cache_dir = "C:\\Users\\me\\AppData\\Local/r-zig/zig-libs/x86_64-windows-gnu";
    const want = "C:/Users/me/AppData/Local/r-zig/zig-libs/x86_64-windows-gnu";
    try testing.expectEqualStrings(want, (try toolsSoft(&f.ctx, cache_dir)).?);
    try f.env.put("R_TOOLS_SOFT", "");
    try testing.expectEqualStrings(want, (try toolsSoft(&f.ctx, cache_dir)).?);
    try f.env.put("R_ZIG_LIBS", "C:/pixi/env/Library/lib/R/../../zig-libs/x86_64-windows-gnu");
    try f.env.put("R_TOOLS_SOFT", "c:\\PIXI\\env\\Library\\zig-libs\\x86_64-windows-gnu\\");
    try testing.expectEqualStrings(want, (try toolsSoft(&f.ctx, cache_dir)).?);
    // the user's tree: kept
    try f.env.put("R_TOOLS_SOFT", "C:/rtools45/x86_64-w64-mingw32.static.posix");
    try testing.expect(try toolsSoft(&f.ctx, cache_dir) == null);
    // set, and no R_ZIG_LIBS to compare with: the user's
    _ = f.env.swapRemove("R_ZIG_LIBS");
    try f.env.put("R_TOOLS_SOFT", "C:/pixi/env/Library/zig-libs/x86_64-windows-gnu");
    try testing.expect(try toolsSoft(&f.ctx, cache_dir) == null);
    // linux and macOS: Makeconf has no R_TOOLS_SOFT
    _ = f.env.swapRemove("R_TOOLS_SOFT");
    f.ctx.target.os = .linux;
    try testing.expect(try toolsSoft(&f.ctx, "/home/me/.cache/r-zig/zig-libs/x86_64-linux-gnu") == null);
}

test "the cache: a newer build replaces the old one's files; the lock is exclusive" {
    var f: testutil.Fixture = undefined;
    try f.init(.linux);
    defer f.deinit();
    f.ctx.target.arch = .x86_64;
    const ch = try TestChannel.make(&f, test_needs);
    const prefix = f.path("cache/r-zig/zig-libs/x86_64-linux-gnu");
    const p = try plan(&f.ctx, &ch.m, prefix, &.{"zig-b"});
    try testing.expectEqual(@as(usize, 1), p.fetch.len);
    _ = try fetchAll(&f.ctx, &ch.m, prefix, p.fetch);
    try testing.expectEqual(@as(usize, 0), (try plan(&f.ctx, &ch.m, prefix, &.{"zig-b"})).fetch.len);
    // an older release's record with a file this build no longer has
    try f.write("cache/r-zig/zig-libs/x86_64-linux-gnu/lib/libold.a", "", .default_file);
    try f.write("cache/r-zig/zig-libs/x86_64-linux-gnu/.rzlibs/zig-b.rec", "zig-b-1.0-zig_old_0.conda\t" ++ zeros ++ "\nlib/libold.a\n", .default_file);
    const again = try plan(&f.ctx, &ch.m, prefix, &.{"zig-b"});
    try testing.expectEqual(@as(usize, 1), again.fetch.len);
    _ = try fetchAll(&f.ctx, &ch.m, prefix, again.fetch);
    try testing.expect(!f.ctx.isFile(f.fmt("{s}/lib/libold.a", .{prefix})));
    try testing.expect(f.ctx.isFile(f.fmt("{s}/lib/libb.a", .{prefix})));
    // the lock: a second holder must wait
    const c: Cache = .{ .ctx = &f.ctx, .m = &ch.m, .prefix = prefix, .channel = "" };
    const held = try c.lock();
    const other = try Io.Dir.cwd().openFile(testing.io, f.fmt("{s}/.rzlibs/lock", .{prefix}), .{ .mode = .read_write });
    defer other.close(testing.io);
    try testing.expect(!try other.tryLock(testing.io, .exclusive));
    held.close(testing.io);
    try testing.expect(try other.tryLock(testing.io, .exclusive));
    other.unlock(testing.io);
}

test "check: size and sha256" {
    var f: testutil.Fixture = undefined;
    try f.init(.linux);
    defer f.deinit();
    var d: [32]u8 = undefined;
    Sha256.hash("abc", &d, .{});
    const p: Pkg = .{ .name = "zig-x", .version = "1", .build = "b", .file = "x.conda", .sha256 = &std.fmt.bytesToHex(d, .lower), .size = 3, .depends = &.{} };
    try check(&f.ctx, p, "abc", "x");
    try testing.expectError(error.WrongSize, check(&f.ctx, p, "abcd", "x"));
    try testing.expectError(error.WrongSha256, check(&f.ctx, p, "abd", "x"));
}
