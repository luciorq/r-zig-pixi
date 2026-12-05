//! The source of every copyleft component a release ships (b15-release
//! SR4, the user's decision UD5 a; GPL-2 section 3: the source offered
//! from the same place as the binaries, the release's own assets):
//!
//!   zig run -OReleaseSafe zigbuild/toolchain/mirror.zig -- [-n] <trees> <out>
//!
//! release.yaml's sources job extracts every SOURCES file of the release's
//! archives into <trees>/<platform>/<archive>/... and writes R's own
//! tarball as one more block (<trees>/source/R/SOURCES, R's sha256 from
//! scripts/checksums/). This reads them all with conda.zig's readSources
//! (the inverse of the one writer), keeps each record whose licence names
//! a copyleft licence (`copyleft`: GPL, LGPL, AGPL or MPL, any version,
//! anywhere in the expression), and fetches into <out>, once per URL:
//! - each `source:` of the record, checked against its sha256 (or md5);
//!   a git source as GitHub's archive of that revision. An MSYS2 binary
//!   package (`.pkg.tar.*`, the first source of an m2 package) is the
//!   binary itself and is left out: its `.src.tar.*` is the source;
//! - its feedstock at the recorded commit, GitHub's archive of it (the
//!   recipe and the patches the package's build applied), whose sha256 is
//!   recorded, as nothing pins it. A feedstock line with no commit (r-zig's
//!   own builds name this repository and a path: the release tag's source)
//!   is not fetched.
//! Then <out>/SOURCES-MANIFEST.tsv, one line per file: the file, its URL,
//! sha256, licences, packages (name=version) and platforms. A source that
//! cannot be fetched (a git source with no revision or not on GitHub, a
//! URL that names no file, a file name two other URLs took) or does not
//! match its checksum, and a copyleft record with no source to fetch, are
//! listed and the exit status is 1, with no manifest. A file already in <out> with the recorded checksum is kept
//! (a re-run). -n prints the plan and fetches nothing. Downloads as
//! zigbuild/tools/fetch.zig's (three tries per URL, a 4xx not retried;
//! the system's roots plus SSL_CERT_FILE; proxies from the environment),
//! and a checksummed https URL that fails is tried again over http, six
//! times (`download`).
//! Unit tests: `pixi run toolchain-test` (zigbuild/toolchain/build.zig).
const std = @import("std");
const conda = @import("conda.zig");
const Io = std.Io;
const mem = std.mem;
const Sha256 = std.crypto.hash.sha2.Sha256;
const Md5 = std.crypto.hash.Md5;

const usage = "usage: mirror [-n] <trees> <out>\n";

/// A licence expression that names a copyleft licence: a word that starts
/// with GPL, LGPL, AGPL or MPL in any case (SPDX ids and conda-forge's
/// spellings: GPL-3.0-or-later, GPLv2, LGPL-2.1-only), anywhere in the
/// expression. Conservative: `LGPL-2.1-only OR MPL-1.1` and `GPL-2.0-only
/// OR FTL` let a distributor choose, the mirror takes them all.
pub fn copyleft(license: []const u8) bool {
    var words = mem.tokenizeAny(u8, license, " ()\t,;/|&+");
    while (words.next()) |w| {
        for ([_][]const u8{ "GPL", "LGPL", "AGPL", "MPL" }) |p| {
            if (w.len >= p.len and std.ascii.eqlIgnoreCase(w[0..p.len], p)) return true;
        }
    }
    return false;
}

/// A GitHub repository URL's owner/name, without `.git` or a trailing `/`;
/// null for any other host.
fn githubRepo(url: []const u8) ?[]const u8 {
    const prefix = "https://github.com/";
    if (!mem.startsWith(u8, url, prefix)) return null;
    var repo = mem.trimEnd(u8, url[prefix.len..], "/");
    if (mem.endsWith(u8, repo, ".git")) repo = repo[0 .. repo.len - 4];
    if (mem.count(u8, repo, "/") != 1) return null;
    return repo;
}

/// GitHub's archive of a repository at a revision, and its file name here
/// (`<name>-<rev>.tar.gz`, a `/` of the revision as `-`); null for a
/// repository elsewhere.
fn githubArchive(arena: mem.Allocator, repo_url: []const u8, rev: []const u8) !?[2][]const u8 {
    const repo = githubRepo(repo_url) orelse return null;
    const name = repo[mem.indexOfScalar(u8, repo, '/').? + 1 ..];
    const file = try mem.replaceOwned(u8, arena, try std.fmt.allocPrint(arena, "{s}-{s}.tar.gz", .{ name, rev }), "/", "-");
    return .{ try std.fmt.allocPrint(arena, "https://github.com/{s}/archive/{s}.tar.gz", .{ repo, rev }), file };
}

fn isCommit(s: []const u8) bool {
    if (s.len != 40) return false;
    for (s) |c| if (!std.ascii.isHex(c)) return false;
    return true;
}

/// One SOURCES file's text, the platform it came from and its path (for
/// messages).
pub const Input = struct {
    platform: []const u8,
    text: []const u8,
    path: []const u8 = "",
};

/// One file to fetch.
pub const Fetch = struct {
    url: []const u8,
    /// Its name in <out>.
    file: []const u8,
    /// The recorded checksum (sha256, else md5), or none: a feedstock
    /// archive, recorded only.
    sha256: []const u8 = "",
    md5: []const u8 = "",
    licenses: std.ArrayList([]const u8) = .empty,
    packages: std.ArrayList([]const u8) = .empty,
    platforms: std.ArrayList([]const u8) = .empty,
};

pub const Plan = struct {
    fetches: []Fetch,
    /// A copyleft record whose source cannot be fetched: why.
    problems: []const []const u8,
};

fn addUnique(arena: mem.Allocator, list: *std.ArrayList([]const u8), s: []const u8) !void {
    for (list.items) |x| if (mem.eql(u8, x, s)) return;
    try list.append(arena, s);
}

/// Every copyleft record's sources and feedstock, once per URL, in the
/// order first seen; each file named by its URL's last component, or
/// `<package>-<that>` when another URL took that name first.
pub fn plan(arena: mem.Allocator, inputs: []const Input) !Plan {
    var fetches: std.ArrayList(Fetch) = .empty;
    var by_url: std.StringArrayHashMapUnmanaged(usize) = .empty;
    var by_file: std.StringArrayHashMapUnmanaged(usize) = .empty;
    var problems: std.ArrayList([]const u8) = .empty;
    for (inputs) |in| {
        const records = conda.readSources(arena, in.text) catch |err| {
            try problems.append(arena, try std.fmt.allocPrint(arena, "{s} ({s}): cannot read it ({t})", .{ in.path, in.platform, err }));
            continue;
        };
        for (records) |r| {
            if (!copyleft(r.license)) continue;
            const pkg = try std.fmt.allocPrint(arena, "{s}={s}", .{ r.name, r.version });
            const up = r.upstream orelse conda.Upstream{};
            var wanted: std.ArrayList(Fetch) = .empty;
            // a source this cannot fetch is listed, and the record counts as
            // having one: its problem says which
            var listed = false;
            for (up.sources) |s| {
                if (s.git.len > 0) {
                    if (s.rev.len == 0) {
                        try problems.append(arena, try std.fmt.allocPrint(arena, "{s} ({s}): git source {s} has no revision", .{ pkg, in.platform, s.git }));
                        listed = true;
                        continue;
                    }
                    const a = try githubArchive(arena, s.git, s.rev) orelse {
                        try problems.append(arena, try std.fmt.allocPrint(arena, "{s} ({s}): git source {s} is not on GitHub", .{ pkg, in.platform, s.git }));
                        listed = true;
                        continue;
                    };
                    try wanted.append(arena, .{ .url = a[0], .file = a[1] });
                } else {
                    if (mem.indexOf(u8, s.url, ".pkg.tar.") != null) continue;
                    const path = s.url[0 .. mem.indexOfAny(u8, s.url, "?#") orelse s.url.len];
                    const slash = mem.lastIndexOfScalar(u8, path, '/');
                    const base = if (slash) |i| path[i + 1 ..] else "";
                    if (base.len == 0) {
                        try problems.append(arena, try std.fmt.allocPrint(arena, "{s} ({s}): source {s} names no file", .{ pkg, in.platform, s.url }));
                        listed = true;
                        continue;
                    }
                    try wanted.append(arena, .{ .url = s.url, .file = base, .sha256 = s.sha256, .md5 = s.md5 });
                }
            }
            if (wanted.items.len == 0 and !listed) {
                try problems.append(arena, try std.fmt.allocPrint(arena, "{s} ({s}, {s}): no source recorded", .{ pkg, in.platform, r.license }));
            }
            if (up.feedstock.len > 0 and isCommit(up.commit)) {
                if (try githubArchive(arena, up.feedstock, up.commit)) |a| {
                    try wanted.append(arena, .{ .url = a[0], .file = a[1] });
                } else {
                    try problems.append(arena, try std.fmt.allocPrint(arena, "{s} ({s}): feedstock {s} is not on GitHub", .{ pkg, in.platform, up.feedstock }));
                }
            }
            for (wanted.items) |w| {
                const at = by_url.get(w.url) orelse new: {
                    var f = w;
                    if (by_file.contains(f.file)) {
                        f.file = try std.fmt.allocPrint(arena, "{s}-{s}", .{ r.name, w.file });
                        if (by_file.contains(f.file)) {
                            try problems.append(arena, try std.fmt.allocPrint(arena, "{s} ({s}): {s}: its file names {s} and {s} are both taken by other URLs", .{ pkg, in.platform, w.url, w.file, f.file }));
                            continue;
                        }
                    }
                    try by_file.put(arena, f.file, fetches.items.len);
                    try by_url.put(arena, w.url, fetches.items.len);
                    try fetches.append(arena, f);
                    break :new fetches.items.len - 1;
                };
                const f = &fetches.items[at];
                // one URL, one checksum: two records naming different ones
                // are a broken record, not a choice
                if (w.sha256.len > 0 and f.sha256.len > 0 and !mem.eql(u8, w.sha256, f.sha256)) {
                    try problems.append(arena, try std.fmt.allocPrint(arena, "{s}: two sha256 recorded ({s}, {s})", .{ w.url, f.sha256, w.sha256 }));
                }
                if (f.sha256.len == 0 and w.sha256.len > 0) f.sha256 = w.sha256;
                if (f.md5.len == 0 and w.md5.len > 0) f.md5 = w.md5;
                try addUnique(arena, &f.licenses, r.license);
                try addUnique(arena, &f.packages, pkg);
                try addUnique(arena, &f.platforms, in.platform);
            }
        }
    }
    return .{ .fetches = fetches.items, .problems = problems.items };
}

const Digests = struct {
    sha256: []const u8,
    md5: []const u8,
    size: u64,
};

/// A file's sha256 and md5, hex, and its size.
fn digests(arena: mem.Allocator, io: Io, dir: Io.Dir, name: []const u8) !Digests {
    const file = try dir.openFile(io, name, .{});
    defer file.close(io);
    var buf: [64 * 1024]u8 = undefined;
    var r = file.reader(io, &buf);
    var s = Sha256.init(.{});
    var m = Md5.init(.{});
    var size: u64 = 0;
    var chunk: [64 * 1024]u8 = undefined;
    while (true) {
        const n = try r.interface.readSliceShort(&chunk);
        if (n == 0) break;
        s.update(chunk[0..n]);
        m.update(chunk[0..n]);
        size += n;
    }
    var sd: [Sha256.digest_length]u8 = undefined;
    var md: [Md5.digest_length]u8 = undefined;
    s.final(&sd);
    m.final(&md);
    return .{
        .sha256 = try arena.dupe(u8, &std.fmt.bytesToHex(sd, .lower)),
        .md5 = try arena.dupe(u8, &std.fmt.bytesToHex(md, .lower)),
        .size = size,
    };
}

/// The file's digests when they are the recorded ones (any, when none is
/// recorded); null otherwise.
fn matches(arena: mem.Allocator, io: Io, dir: Io.Dir, f: Fetch) !?Digests {
    const d = try digests(arena, io, dir, f.file);
    if (f.sha256.len > 0 and !std.ascii.eqlIgnoreCase(f.sha256, d.sha256)) return null;
    if (f.sha256.len == 0 and f.md5.len > 0 and !std.ascii.eqlIgnoreCase(f.md5, d.md5)) return null;
    return d;
}

/// Three tries, until the whole file arrives with 200; a 4xx is not
/// retried (fetch.zig's download, for one URL), nor a TLS handshake that
/// failed (it fails the same way again). Then, for an https URL with a
/// recorded checksum, six tries over http: zig 0.17.1's TLS client cannot
/// talk to every server (download.savannah.gnu.org's TLS 1.2 with
/// ECDHE-ECDSA and P-384 fails with TlsInitializationFailed, where curl
/// succeeds; b15-release PLAN.md), and the checksum, not the transport,
/// is what proves the file. Over http savannah's redirector sends each
/// request to a mirror of its choice, and some time out (three timeouts
/// in a row stopped one Test stage run), hence the six.
fn download(arena: mem.Allocator, client: *std.http.Client, io: Io, dir: Io.Dir, f: Fetch) !bool {
    var part_buf: [Io.Dir.max_path_bytes]u8 = undefined;
    const part = try std.fmt.bufPrint(&part_buf, "{s}.part", .{f.file});
    var urls: [2][]const u8 = .{ f.url, "" };
    var n: usize = 1;
    if (mem.startsWith(u8, f.url, "https://") and (f.sha256.len > 0 or f.md5.len > 0)) {
        urls[1] = try std.fmt.allocPrint(arena, "http://{s}", .{f.url["https://".len..]});
        n = 2;
    }
    for (urls[0..n], 0..) |url, i| {
        const tries: usize = if (i == 0) 3 else 6;
        var attempt: usize = 1;
        while (attempt <= tries) : (attempt += 1) {
            std.debug.print("Downloading {s} (try {d})\n", .{ url, attempt });
            if (get(client, io, dir, url, part)) |status| {
                if (status == .ok) {
                    try dir.rename(part, dir, f.file, io);
                    return true;
                }
                std.debug.print("  {d} {s}\n", .{ @backingInt(status), status.phrase() orelse "" });
                if (@backingInt(status) >= 400 and @backingInt(status) < 500) break;
            } else |err| {
                std.debug.print("  failed: {t}\n", .{err});
                if (err == error.TlsInitializationFailed) break;
            }
            dir.deleteFile(io, part) catch {};
            if (attempt < tries) io.sleep(.fromSeconds(@intCast(2 * @min(attempt, 3))), .awake) catch {};
        }
    }
    dir.deleteFile(io, part) catch {};
    return false;
}

fn get(client: *std.http.Client, io: Io, dir: Io.Dir, url: []const u8, part: []const u8) !std.http.Status {
    const file = try dir.createFile(io, part, .{});
    defer file.close(io);
    var buf: [64 * 1024]u8 = undefined;
    var fw = file.writer(io, &buf);
    const res = try client.fetch(.{ .location = .{ .url = url }, .response_writer = &fw.interface });
    try fw.interface.flush();
    return res.status;
}

fn join(arena: mem.Allocator, list: []const []const u8, sep: []const u8) ![]const u8 {
    return mem.join(arena, sep, list);
}

pub fn main(init: std.process.Init) !u8 {
    const arena = init.arena.allocator();
    const io = init.io;
    var args = try init.minimal.args.toSlice(arena);
    var dry = false;
    if (args.len > 1 and mem.eql(u8, args[1], "-n")) {
        dry = true;
        args = args[1..];
    }
    if (args.len != 3) {
        std.debug.print("{s}", .{usage});
        return 2;
    }
    const cwd = Io.Dir.cwd();

    // Every SOURCES under <trees>, in path order, its platform the first
    // directory of its path.
    var inputs: std.ArrayList(Input) = .empty;
    {
        var d = try cwd.openDir(io, args[1], .{ .iterate = true });
        defer d.close(io);
        var walker = try d.walk(arena);
        defer walker.deinit();
        var paths: std.ArrayList([]const u8) = .empty;
        while (try walker.next(io)) |e| {
            if (e.kind == .file and mem.eql(u8, e.basename, "SOURCES")) try paths.append(arena, try arena.dupe(u8, e.path));
        }
        mem.sort([]const u8, paths.items, {}, struct {
            fn lt(_: void, a: []const u8, b: []const u8) bool {
                return mem.lessThan(u8, a, b);
            }
        }.lt);
        for (paths.items) |p| {
            const slash = mem.indexOfAny(u8, p, "/\\") orelse return error.SourcesNotUnderAPlatform;
            try inputs.append(arena, .{
                .platform = p[0..slash],
                .text = try d.readFileAlloc(io, p, arena, .limited(64 * 1024 * 1024)),
                .path = p,
            });
        }
    }
    const p = try plan(arena, inputs.items);
    std.debug.print("{d} SOURCES files, {d} copyleft sources to mirror\n", .{ inputs.items.len, p.fetches.len });
    if (dry) {
        for (p.fetches) |f| std.debug.print("{s}\t{s}\t{s}\t{s}\t{s}\n", .{
            f.file,
            f.url,
            if (f.sha256.len > 0) f.sha256 else if (f.md5.len > 0) f.md5 else "-",
            try join(arena, f.packages.items, ","),
            try join(arena, f.platforms.items, ","),
        });
    }
    var failed: std.ArrayList([]const u8) = .empty;
    try failed.appendSlice(arena, p.problems);
    if (dry) {
        for (failed.items) |s| std.debug.print("problem: {s}\n", .{s});
        return if (failed.items.len == 0) 0 else 1;
    }

    try cwd.createDirPath(io, args[2]);
    var out = try cwd.openDir(io, args[2], .{});
    defer out.close(io);
    var client: std.http.Client = .{ .allocator = arena, .io = io };
    defer client.deinit();
    try client.initDefaultProxies(arena, init.environ_map);
    // The system's roots, plus SSL_CERT_FILE's, loaded now: the client
    // loads them itself only for a request that starts on https, and an
    // http URL redirected to https would find none (zig 0.17.1 panics on
    // client.now there).
    {
        const now = Io.Clock.real.now(io);
        try client.ca_bundle.rescan(arena, io, now);
        if (init.environ_map.get("SSL_CERT_FILE")) |extra| if (extra.len > 0) {
            client.ca_bundle.addCertsFromFilePath(arena, io, now, cwd, extra) catch |err|
                std.debug.print("warning: SSL_CERT_FILE={s}: {t}\n", .{ extra, err });
        };
        client.now = now;
    }

    var manifest: std.Io.Writer.Allocating = .init(arena);
    try manifest.writer.writeAll("file\turl\tsha256\tlicenses\tpackages\tplatforms\n");
    var total: u64 = 0;
    for (p.fetches) |f| {
        // a re-run keeps a file that is already right
        var d: ?Digests = null;
        if (out.access(io, f.file, .{})) |_| {
            d = try matches(arena, io, out, f);
        } else |_| {}
        if (d == null) {
            if (!try download(arena, &client, io, out, f)) {
                try failed.append(arena, try std.fmt.allocPrint(arena, "{s}: could not download", .{f.url}));
                continue;
            }
            d = try matches(arena, io, out, f);
            if (d == null) {
                try failed.append(arena, try std.fmt.allocPrint(arena, "{s}: not the recorded {s}", .{ f.url, if (f.sha256.len > 0) f.sha256 else f.md5 }));
                out.deleteFile(io, f.file) catch {};
                continue;
            }
        }
        total += d.?.size;
        try manifest.writer.print("{s}\t{s}\t{s}\t{s}\t{s}\t{s}\n", .{
            f.file,
            f.url,
            d.?.sha256,
            try join(arena, f.licenses.items, " | "),
            try join(arena, f.packages.items, ","),
            try join(arena, f.platforms.items, ","),
        });
    }
    if (failed.items.len > 0) {
        std.debug.print("error: {d} source(s) not mirrored:\n", .{failed.items.len});
        for (failed.items) |s| std.debug.print("  {s}\n", .{s});
        return 1;
    }
    try out.writeFile(io, .{ .sub_path = "SOURCES-MANIFEST.tsv", .data = manifest.written() });
    std.debug.print("{d} files, {d} bytes, and SOURCES-MANIFEST.tsv in {s}\n", .{ p.fetches.len, total, args[2] });
    return 0;
}

test "copyleft: GPL, LGPL, AGPL and MPL anywhere in the expression; permissive ones not" {
    for ([_][]const u8{
        "GPL-3.0-or-later",
        "GPL-2.0-only OR FTL",
        "LGPL-2.1-only or MPL-1.1",
        "GPL-3.0-only WITH GCC-exception-3.1",
        "LGPL-2.1-or-later AND GPL-3.0-or-later WITH GCC-exception-3.1 AND GFDL-1.3-or-later",
        "GPL-2.0-only OR GPL-3.0-only",
        "AGPL-3.0-only",
        "GPLv2",
        "(MIT AND LGPL-3.0-or-later)",
    }) |l| try std.testing.expect(copyleft(l));
    for ([_][]const u8{
        "MIT",      "Apache-2.0 WITH LLVM-exception", "BSD-3-Clause", "zlib-acknowledgement",
        "Info-ZIP", "ISC",                            "bzip2-1.0.6",  "curl",
        "",         "0BSD",
    }) |l| try std.testing.expect(!copyleft(l));
}

test "githubArchive: owner/name at a revision, .git and slashes; other hosts none" {
    var a = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer a.deinit();
    const x = (try githubArchive(a.allocator(), "https://github.com/o/r.git", "v1.2")).?;
    try std.testing.expectEqualStrings("https://github.com/o/r/archive/v1.2.tar.gz", x[0]);
    try std.testing.expectEqualStrings("r-v1.2.tar.gz", x[1]);
    const y = (try githubArchive(a.allocator(), "https://github.com/conda-forge/make-feedstock/", "refs/tags/x")).?;
    try std.testing.expectEqualStrings("make-feedstock-refs-tags-x.tar.gz", y[1]);
    try std.testing.expect(try githubArchive(a.allocator(), "https://gitlab.com/o/r", "v1") == null);
    try std.testing.expect(try githubArchive(a.allocator(), "https://github.com/o", "v1") == null);
}

const feed = "0123456789abcdef0123456789abcdef01234567";

test "plan: copyleft records only, once per URL, MSYS2 binaries out, feedstocks at their commit, r-zig's own not" {
    var a = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer a.deinit();
    const arena = a.allocator();
    const linux =
        \\package: make
        \\version: 4.4.1
        \\build: zig
        \\url: https://ftp.gnu.org/gnu/make/make-4.4.1.tar.gz
        \\sha256: dd16
        \\license: GPL-3.0-or-later
        \\source: https://ftp.gnu.org/gnu/make/make-4.4.1.tar.gz sha256:dd16
        \\feedstock: https://github.com/luciorq/r-zig-pixi zigbuild/make/build.zig
        \\file: make -> bin/make 00
        \\
        \\package: zlib
        \\version: 1.3.1
        \\build: h0
        \\url: https://conda.anaconda.org/conda-forge/linux-64/zlib.conda
        \\sha256: 11
        \\license: Zlib
        \\source: https://zlib.net/zlib-1.3.1.tar.gz sha256:9a93
        \\feedstock: https://github.com/conda-forge/zlib-feedstock 0123456789abcdef0123456789abcdef01234567
        \\file: lib/libz.so.1 -> lib/libz.so.1 00
        \\
        \\package: cairo
        \\version: 1.18.6
        \\build: h3c
        \\url: https://conda.anaconda.org/conda-forge/linux-64/cairo.conda
        \\sha256: 22
        \\license: LGPL-2.1-only or MPL-1.1
        \\source: http://cairographics.org/releases/cairo-1.18.6.tar.xz sha256:1c76
        \\feedstock: https://github.com/conda-forge/cairo-feedstock 0123456789abcdef0123456789abcdef01234567
        \\file: lib/libcairo.so.2 -> lib/libcairo.so.2 00
        \\
    ;
    const win =
        \\written: a note
        \\
        \\package: make
        \\version: 4.4.1
        \\build: zig_windows
        \\url: https://ftp.gnu.org/gnu/make/make-4.4.1.tar.gz
        \\sha256: dd16
        \\license: GPL-3.0-or-later
        \\source: https://ftp.gnu.org/gnu/make/make-4.4.1.tar.gz sha256:dd16
        \\feedstock: https://github.com/luciorq/r-zig-pixi zigbuild/make/build.zig
        \\
        \\package: m2-sed
        \\version: 4.9.1
        \\build: h0
        \\url: https://conda.anaconda.org/conda-forge/noarch/m2-sed.conda
        \\sha256: 33
        \\license: GPL-3.0-or-later
        \\source: https://repo.msys2.org/msys/x86_64/sed-4.9-1-x86_64.pkg.tar.zst sha256:3748
        \\source: https://repo.msys2.org/msys/sources/sed-4.9-1.src.tar.zst sha256:a968
        \\feedstock: https://github.com/conda-forge/m2-binary-packages-feedstock 0123456789abcdef0123456789abcdef01234567
        \\
        \\package: other-make
        \\version: 1
        \\build: h0
        \\url: https://example.org/x.conda
        \\sha256: 44
        \\license: GPL-2.0-only
        \\source: https://example.org/other/make-4.4.1.tar.gz md5:9e10
        \\source: https://gitlab.com/o/r.git rev:v1
        \\feedstock: unknown (the package's about.json names none)
        \\
        \\package: nothing
        \\version: 1
        \\build: h0
        \\url: https://example.org/n.conda
        \\sha256: 55
        \\license: LGPL-3.0-only
        \\source: unknown (the package's recipe lists none)
        \\feedstock: unknown (the package's about.json names none)
    ;
    const p = try plan(arena, &.{ .{ .platform = "linux-64", .text = linux }, .{ .platform = "win-64", .text = win } });
    var names: std.ArrayList([]const u8) = .empty;
    for (p.fetches) |f| try names.append(arena, f.file);
    const want = [_][]const u8{
        "make-4.4.1.tar.gz",
        "cairo-1.18.6.tar.xz",
        "cairo-feedstock-" ++ feed ++ ".tar.gz",
        "sed-4.9-1.src.tar.zst",
        "m2-binary-packages-feedstock-" ++ feed ++ ".tar.gz",
        "other-make-make-4.4.1.tar.gz",
    };
    try std.testing.expectEqual(want.len, names.items.len);
    for (want, names.items) |w, n| try std.testing.expectEqualStrings(w, n);
    // make: one file for both platforms, its checksum
    try std.testing.expectEqualStrings("linux-64,win-64", try mem.join(arena, ",", p.fetches[0].platforms.items));
    try std.testing.expectEqualStrings("dd16", p.fetches[0].sha256);
    try std.testing.expectEqualStrings("https://github.com/conda-forge/cairo-feedstock/archive/" ++ feed ++ ".tar.gz", p.fetches[2].url);
    try std.testing.expectEqualStrings("", p.fetches[2].sha256);
    try std.testing.expectEqualStrings("9e10", p.fetches[5].md5);
    // the git source off GitHub and the record with no source
    try std.testing.expectEqual(@as(usize, 2), p.problems.len);
    try std.testing.expect(mem.indexOf(u8, p.problems[0], "gitlab.com") != null);
    try std.testing.expect(mem.indexOf(u8, p.problems[1], "nothing=1") != null);
}

test "plan: what it cannot fetch is a problem, not an error: a git source with no revision, a URL with no file, a file name taken twice" {
    var a = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer a.deinit();
    const arena = a.allocator();
    const text =
        \\package: branch-only
        \\version: 1
        \\build: h0
        \\url: https://example.org/b.conda
        \\sha256: 11
        \\license: GPL-3.0-or-later
        \\source: https://github.com/o/b.git rev:
        \\feedstock: unknown (the package's about.json names none)
        \\
        \\package: dir
        \\version: 1
        \\build: h0
        \\url: https://example.org/d.conda
        \\sha256: 22
        \\license: GPL-2.0-only
        \\source: https://example.org/src/ sha256:aa
        \\feedstock: unknown (the package's about.json names none)
        \\
        \\package: x
        \\version: 1
        \\build: h0
        \\url: https://example.org/x.conda
        \\sha256: 33
        \\license: LGPL-2.1-or-later
        \\source: https://one.example/x-1.tar.gz sha256:01
        \\source: https://two.example/x-1.tar.gz sha256:02
        \\source: https://three.example/x-1.tar.gz sha256:03
        \\feedstock: unknown (the package's about.json names none)
    ;
    const p = try plan(arena, &.{.{ .platform = "linux-64", .text = text }});
    try std.testing.expectEqual(@as(usize, 2), p.fetches.len);
    try std.testing.expectEqualStrings("x-1.tar.gz", p.fetches[0].file);
    try std.testing.expectEqualStrings("x-x-1.tar.gz", p.fetches[1].file);
    // one problem each, and no "no source recorded" beside them
    try std.testing.expectEqual(@as(usize, 3), p.problems.len);
    try std.testing.expect(mem.indexOf(u8, p.problems[0], "github.com/o/b.git has no revision") != null);
    try std.testing.expect(mem.indexOf(u8, p.problems[1], "example.org/src/ names no file") != null);
    try std.testing.expect(mem.indexOf(u8, p.problems[2], "three.example") != null);
}
