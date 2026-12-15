//! fetch: R's source with r-zig's patch series applied, for `zig build
//! fetch` (build.zig; backlog M-20, .github/devdocs/b13-build/PLAN.md;
//! b15-rzig RV5). It replaced scripts/fetch-r.sh with the same sources and
//! checks, and zig-build.sh's GNU patch loop:
//!
//!   fetch [--pin] <tarball> <checksum-file> <src-dir> <patch-dir> <url>...
//!
//! - <src-dir>/configure there: its stamp (rsource.zig) decides. The
//!   series applied: nothing to do. Pristine: the series is applied.
//!   Anything else (another series, no stamp: a tree patched by an older
//!   series or a run that stopped half-way): the tree is removed and
//!   extracted again, then the series applied, so a changed patch never
//!   meets an old one.
//! - <tarball> missing: each url in turn (CRAN, then its CDN,
//!   cloud.r-project.org), three tries each, into <tarball>.part, renamed
//!   once complete. TLS with the system's roots (as zig's own package
//!   fetch), plus SSL_CERT_FILE when set; proxies from the environment
//!   (HTTPS_PROXY, ALL_PROXY, ...), as zig's fetch, but an https url that
//!   would go through one stops with an error before any connection (b16,
//!   B16-D67): zig 0.17's std.http client sends plain HTTP into the
//!   proxy's CONNECT tunnel (the proxy answers 400) and, when the proxy
//!   refuses the CONNECT, sends the request in clear. Plain http through
//!   a proxy is allowed. no_proxy/NO_PROXY (which std.http ignores) is
//!   honoured: a host it covers is fetched directly (`proxyRoute`).
//!   Each try runs in a child process (`fetch --get <url> <part>`), so a
//!   panic in zig's HTTP client ends that try, not the fetch: build 17's
//!   publish run had two legs stop at "attempt to use null value" in
//!   std.http on the first try, with no second try or url (b20-core B20-D5).
//! - Its sha256 against <checksum-file>'s first word ("<sha256>  R-<v>.tar.gz",
//!   scripts/checksums/). A mismatch stops, and the tarball is removed so
//!   the next run downloads it again. No checksum file stops too, the
//!   tarball kept: a sha256 computed from the download itself checks
//!   nothing (chore-review-consistency N8, b15-rzig RV2). For a new R
//!   version, compare the tarball's sha256 with R's release announcement
//!   and recipe/recipe.yaml's source sha256, then write the file, or run
//!   `zig build fetch -Dpin-r-checksum` (`--pin`), which writes it.
//! - Extracted (gzip, then tar) into a new directory beside <src-dir>, whose
//!   one top directory is then renamed to <src-dir>: an interrupted run
//!   leaves no half tree. Any extraction failure stops, except, on
//!   Windows, a symbolic link std.tar cannot make (no developer mode).
//! - Windows: every symbolic link entry becomes a real copy of its target,
//!   a file or a whole directory, whether or not std.tar made the link
//!   (`materialize`), as Git's MSYS tar did for fetch-r.sh. R's tarball
//!   has 16: src/library/Recommended/<pkg>.tgz -> <pkg>_<ver>.tar.gz (15;
//!   no step reads them, the tree is fetch-r.sh's) and tests/Pkgs/pkgA ->
//!   xDir/pkg (`check` copies tests/, and the MSYS `cp -R` that did it
//!   then failed on a link to a directory: upstream-zig run 45447897929). A
//!   target is resolved against the link's directory and must stay inside
//!   the archive's top directory. The copies get their targets' tar times.
//!   linux and macOS keep real symbolic links.
//! - The extracted tree gets the empty stamp (pristine), then the series
//!   (`applySeries`): each <patch-dir>/*.patch in name order, each of its
//!   files in turn, by zigbuild/patcher/patch.zig (strict as `patch -p1
//!   -F0`: a hunk applies at its header's line, shifted by the hunks
//!   before it, or at its one match), then the series' stamp. A patch
//!   that does not apply stops, naming the patch and the file, with no
//!   stamp: the next run extracts again.
const std = @import("std");
const builtin = @import("builtin");
const Io = std.Io;
const Sha256 = std.crypto.hash.sha2.Sha256;
const patch = @import("patch");
const rsource = @import("rsource.zig");

const usage = "usage: fetch [--pin] <tarball> <checksum-file> <src-dir> <patch-dir> <url>...\n";

pub fn main(init: std.process.Init) !u8 {
    const arena = init.arena.allocator();
    const all = try init.minimal.args.toSlice(arena);
    // one download try, in a child of `download` (getOnce)
    if (all.len == 4 and std.mem.eql(u8, all[1], get_flag)) return getOnce(arena, init.io, init.environ_map, all[2], all[3]);
    const pin = all.len > 1 and std.mem.eql(u8, all[1], "--pin");
    const args = if (pin) all[1..] else all;
    if (args.len < 6) {
        std.debug.print("{s}", .{usage});
        return 2;
    }
    return prepare(arena, init.io, init.environ_map, .{
        .tarball = args[1],
        .checksum_file = args[2],
        .src_dir = args[3],
        .patch_dir = args[4],
        .urls = args[5..],
        .pin = pin,
    });
}

const Options = struct {
    tarball: []const u8,
    checksum_file: []const u8,
    src_dir: []const u8,
    patch_dir: []const u8,
    urls: []const []const u8,
    pin: bool = false,
};

/// R's source at `o.src_dir` with the series in `o.patch_dir` applied, as
/// the file's header says: 0 when it is, else 1 (2 for a bad call), with
/// the reason on stderr.
fn prepare(arena: std.mem.Allocator, io: Io, environ_map: *std.process.Environ.Map, o: Options) !u8 {
    const cwd = Io.Dir.cwd();
    const series = rsource.load(arena, io, o.patch_dir) catch |err| {
        std.debug.print("error: cannot read the patch series {s}: {t}\n", .{ o.patch_dir, err });
        return 1;
    };
    if (cwd.access(io, try std.fmt.allocPrint(arena, "{s}/configure", .{o.src_dir}), .{})) |_| {
        switch (try rsource.state(arena, io, o.src_dir, series.stamp)) {
            .applied => {
                std.debug.print("R source at {s}, with the {d} patches of {s}\n", .{ o.src_dir, series.names.len, o.patch_dir });
                return 0;
            },
            .pristine => return applySeries(arena, io, o.src_dir, series),
            .other => {
                std.debug.print("{s} does not carry the patch series {s}: extracting it again\n", .{ o.src_dir, o.patch_dir });
                try cwd.deleteTree(io, o.src_dir);
            },
        }
    } else |_| {}
    const rc = try extract(arena, io, environ_map, o);
    if (rc != 0) return rc;
    return applySeries(arena, io, o.src_dir, series);
}

/// Applies `series` to the pristine tree `src_dir`, each patch in name
/// order and each of its files in turn (read, patched in memory, written
/// back in place: the file keeps its mode), then writes the series' stamp.
/// The stamp goes first, so a run that stops half-way leaves a tree the
/// next one extracts again.
fn applySeries(arena: std.mem.Allocator, io: Io, src_dir: []const u8, series: rsource.Series) !u8 {
    const cwd = Io.Dir.cwd();
    const stamp = try std.fmt.allocPrint(arena, "{s}/{s}", .{ src_dir, rsource.stamp_name });
    cwd.deleteFile(io, stamp) catch |err| switch (err) {
        error.FileNotFound => {},
        else => |e| return e,
    };
    var src = try cwd.openDir(io, src_dir, .{});
    defer src.close(io);
    for (series.names, series.texts) |name, text| {
        const files = patch.parse(arena, text) catch |err| {
            std.debug.print("error: {s}: not a patch ({t})\n", .{ name, err });
            return 1;
        };
        if (files.len == 0) {
            std.debug.print("error: {s}: no file in it\n", .{name});
            return 1;
        }
        for (files) |f| {
            if ((try normalize(arena, f.path)) == null or hasDotDot(f.path)) {
                std.debug.print("error: {s}: {s} is outside the source tree\n", .{ name, f.path });
                return 1;
            }
            const original = src.readFileAlloc(io, f.path, arena, .limited(1 << 26)) catch |err| {
                std.debug.print("error: {s}: cannot read {s}/{s}: {t}\n", .{ name, src_dir, f.path, err });
                return 1;
            };
            const out = patch.apply(arena, original, f) catch |err| {
                std.debug.print("error: {s} did not apply to {s}/{s} ({t})\n", .{ name, src_dir, f.path, err });
                return 1;
            };
            // The patched file's time: the archive's second, not the
            // build's clock, which reaches R's databases (an Rd file's
            // srcfile record holds its file's time, b17 patch 0024); and a
            // fraction of that second from the patched bytes, so a patch
            // that changes a file's content but not its size still gives
            // it a new time (zig's cache takes size, time and inode).
            const archive_ns = (try src.statFile(io, f.path, .{})).mtime.toNanoseconds();
            const frac: i96 = @intCast((std.hash.Wyhash.hash(0, out) % 10_000_000) * 100);
            const mtime = @divFloor(archive_ns, std.time.ns_per_s) * std.time.ns_per_s + frac;
            try src.writeFile(io, .{ .sub_path = f.path, .data = out });
            try setTime(io, src, f.path, mtime);
        }
    }
    try cwd.writeFile(io, .{ .sub_path = stamp, .data = series.stamp });
    std.debug.print("Applied the {d} patches of the series to {s}\n", .{ series.names.len, src_dir });
    return 0;
}

/// The tarball (downloaded when missing), checked against the pinned
/// sha256 and extracted to `o.src_dir` with the empty (pristine) stamp.
fn extract(arena: std.mem.Allocator, io: Io, environ_map: *std.process.Environ.Map, o: Options) !u8 {
    const cwd = Io.Dir.cwd();
    const tarball = o.tarball;
    const src_dir = o.src_dir;
    const build_dir = std.fs.path.dirname(tarball) orelse ".";
    try cwd.createDirPath(io, build_dir);

    if (cwd.access(io, tarball, .{})) |_| {} else |_| {
        if (!try download(arena, io, environ_map, tarball, o.urls)) {
            std.debug.print("error: could not download {s}\n", .{std.fs.path.basename(tarball)});
            return 1;
        }
    }

    const bytes = try cwd.readFileAlloc(io, tarball, arena, .limited(1 << 30));
    var digest: [Sha256.digest_length]u8 = undefined;
    Sha256.hash(bytes, &digest, .{});
    const actual = std.fmt.bytesToHex(digest, .lower);
    switch (try checkPin(arena, io, cwd, o.checksum_file, std.fs.path.basename(tarball), &actual, o.pin)) {
        .ok => std.debug.print("Checksum OK\n", .{}),
        .pinned => std.debug.print("Pinned new checksum in {s}: commit this file.\n", .{o.checksum_file}),
        .missing => {
            std.debug.print(
                \\error: no checksum for {s} in {s}.
                \\  For a new R version, compare the tarball's sha256 ({s}) with R's
                \\  release announcement (r-announce lists it) and recipe/recipe.yaml's
                \\  source sha256, then write the file, or run `zig build fetch -Dpin-r-checksum`.
                \\
            , .{ std.fs.path.basename(tarball), o.checksum_file, &actual });
            return 1;
        },
        .mismatch => |expected| {
            std.debug.print("error: checksum mismatch for {s}\n  expected: {s}\n  actual:   {s}\n", .{ tarball, expected, &actual });
            cwd.deleteFile(io, tarball) catch {};
            return 1;
        },
    }

    std.debug.print("Extracting to {s}\n", .{src_dir});
    var tar: []u8 = &.{};
    var links: []const Link = &.{};
    const tmp = try std.fmt.allocPrint(arena, "{s}.extract", .{src_dir});
    cwd.deleteTree(io, tmp) catch {};
    try cwd.createDirPath(io, tmp);
    {
        var out = try cwd.openDir(io, tmp, .{});
        defer out.close(io);
        var in: Io.Reader = .fixed(bytes);
        var window: [std.compress.flate.max_window_len]u8 = undefined;
        var gz: std.compress.flate.Decompress = .init(&in, .gzip, &window);
        tar = try gz.reader.allocRemaining(arena, .limited(1 << 31));
        var tar_in: Io.Reader = .fixed(tar);
        var diagnostics: std.tar.Diagnostics = .{ .allocator = arena };
        try std.tar.extract(io, out, &tar_in, .{ .diagnostics = &diagnostics });
        for (diagnostics.errors.items) |item| switch (item) {
            // Windows: materialized below, link or not
            .unable_to_create_sym_link => |i| if (builtin.os.tag != .windows) {
                std.debug.print("error: cannot make the link {s} -> {s}: {t}\n", .{ i.file_name, i.link_name, i.code });
                return 1;
            },
            .unable_to_create_file => |i| {
                std.debug.print("error: cannot write {s}: {t}\n", .{ i.file_name, i.code });
                return 1;
            },
            .unsupported_file_type => |i| {
                std.debug.print("error: {s}: unsupported tar entry type {d}\n", .{ i.file_name, @backingInt(i.file_type) });
                return 1;
            },
            .components_outside_stripped_prefix => |i| {
                std.debug.print("error: {s}: outside the archive's top directory\n", .{i.file_name});
                return 1;
            },
        };
        if (diagnostics.root_dir.len == 0) {
            std.debug.print("error: {s} has no single top directory\n", .{tarball});
            return 1;
        }
        // The top directory must be the one src_dir names (R-<version>).
        if (!std.mem.eql(u8, diagnostics.root_dir, std.fs.path.basename(src_dir))) {
            std.debug.print("error: {s}'s top directory is {s}, not {s}\n", .{ tarball, diagnostics.root_dir, std.fs.path.basename(src_dir) });
            return 1;
        }
        if (builtin.os.tag == .windows) {
            links = try linkEntries(arena, tar);
            materialize(arena, io, out, links) catch |err| {
                std.debug.print("error: cannot copy the symbolic links' targets: {t}\n", .{err});
                return 1;
            };
            if (links.len > 0) std.debug.print("Copied the targets of {d} symbolic links (Windows)\n", .{links.len});
        }
    }
    cwd.deleteTree(io, src_dir) catch {};
    try cwd.rename(try std.fmt.allocPrint(arena, "{s}/{s}", .{ tmp, std.fs.path.basename(src_dir) }), cwd, src_dir, io);
    try cwd.deleteTree(io, tmp);
    // The entries' modification times, as tar sets them (std.tar leaves
    // the time of extraction): R's build records some (doc/NEWS.rds keeps
    // NEWS.Rd's in its srcref), so the tree must not depend on when it
    // was extracted. After the rename, which can change a moved
    // directory's time.
    // The archive's names are relative to src_dir's parent (the tarball
    // may be elsewhere).
    try setMtimes(arena, io, std.fs.path.dirname(src_dir) orelse ".", tar, links);
    try cwd.access(io, try std.fmt.allocPrint(arena, "{s}/configure", .{src_dir}), .{});
    // Pristine: no patches applied yet.
    try cwd.writeFile(io, .{ .sub_path = try std.fmt.allocPrint(arena, "{s}/{s}", .{ src_dir, rsource.stamp_name }), .data = "" });
    std.debug.print("Extracted.\n", .{});
    return 0;
}

const Pin = union(enum) {
    /// the checksum file names this sha256
    ok,
    /// there was none; --pin wrote it
    pinned,
    /// there is none, and no --pin
    missing,
    /// the checksum file names another sha256 (this one)
    mismatch: []const u8,
};

/// The tarball's sha256 `actual` against `checksum_file` (in `dir`): its
/// first word. A missing file is written only with `pin`, as
/// "<sha256>  <tarball_name>\n" (sha256sum's form).
fn checkPin(arena: std.mem.Allocator, io: Io, dir: Io.Dir, checksum_file: []const u8, tarball_name: []const u8, actual: []const u8, pin: bool) !Pin {
    if (dir.readFileAlloc(io, checksum_file, arena, .limited(4096))) |pinned| {
        var words = std.mem.tokenizeAny(u8, pinned, " \t\r\n");
        const expected = words.next() orelse "";
        return if (std.mem.eql(u8, expected, actual)) .ok else .{ .mismatch = expected };
    } else |err| switch (err) {
        error.FileNotFound => {
            if (!pin) return .missing;
            if (std.fs.path.dirname(checksum_file)) |d| try dir.createDirPath(io, d);
            try dir.writeFile(io, .{
                .sub_path = checksum_file,
                .data = try std.fmt.allocPrint(arena, "{s}  {s}\n", .{ actual, tarball_name }),
            });
            return .pinned;
        },
        else => |e| return e,
    }
}

/// Each url, three tries each, until one gives the whole file with 200.
fn download(arena: std.mem.Allocator, io: Io, environ_map: *std.process.Environ.Map, tarball: []const u8, urls: []const []const u8) !bool {
    // which proxy variables are set, as std.http reads them; the child
    // makes its own client (getOnce)
    var probe: std.http.Client = .{ .allocator = arena, .io = io };
    defer probe.deinit();
    try probe.initDefaultProxies(arena, environ_map);
    const https_proxy = probe.https_proxy != null;
    var refused = false;

    const self = try std.process.executablePathAlloc(io, arena);
    const part = try std.fmt.allocPrint(arena, "{s}.part", .{tarball});
    const cwd = Io.Dir.cwd();
    for (urls) |url| {
        // b16, B16-D67: an https url that would go through a proxy
        switch (proxyRoute(environ_map, url)) {
            .direct, .no_proxy => {},
            .https_proxy => |name| if (https_proxy) {
                if (!refused) std.debug.print(
                    \\error: {s} is set: {s} would go through that proxy, and Zig's HTTP
                    \\  client cannot tunnel https through a proxy yet (b16, B16-D67).
                    \\  For `zig build fetch`, either unset it (every one of https_proxy, HTTPS_PROXY,
                    \\  all_proxy, ALL_PROXY that is set), or add the host to no_proxy if it is reachable
                    \\  directly, or download the file yourself (curl, a browser) to
                    \\    {s}
                    \\  and run `zig build fetch` again: it checks the file's sha256 and goes on.
                    \\
                , .{ name, url, tarball }) else std.debug.print("error: {s} would go through {s}'s proxy too: skipped (B16-D67)\n", .{ url, name });
                refused = true;
                continue;
            },
        }
        var attempt: usize = 1;
        while (attempt <= 3) : (attempt += 1) {
            std.debug.print("Downloading {s} (try {d})\n", .{ url, attempt });
            var term: std.process.Child.Term = .{ .exited = exit_again };
            if (std.process.spawn(io, .{ .argv = &.{ self, get_flag, url, part } })) |c| {
                var child = c;
                term = child.wait(io) catch |err| blk: {
                    std.debug.print("  failed: {t}\n", .{err});
                    break :blk .{ .exited = exit_again };
                };
            } else |err| std.debug.print("  failed: cannot start {s}: {t}\n", .{ self, err });
            const outcome = outcomeOf(term);
            switch (outcome) {
                .ok => {
                    try cwd.rename(part, cwd, tarball, io);
                    return true;
                },
                // a 4xx will not change on a retry: next url
                .client_error => {
                    cwd.deleteFile(io, part) catch {};
                    break;
                },
                .again => {},
                // a panic (its message above), or an error out of getOnce
                .crashed => std.debug.print("  failed: the try ended abnormally ({any})\n", .{term}),
            }
            cwd.deleteFile(io, part) catch {};
            if (attempt < 3) io.sleep(.fromSeconds(@intCast(2 * attempt)), .awake) catch {};
        }
    }
    return false;
}

/// fetch's hidden first argument for one download try (getOnce).
const get_flag = "--get";

/// getOnce's exit codes: the file is complete (200), the server answered
/// 4xx (no retry helps), or another failure (try again). Codes no other
/// way of ending gives: a crash exits 3 on Windows (std's abort) or ends
/// by a signal elsewhere.
const exit_ok = 0;
const exit_client_error = 10;
const exit_again = 11;

const Outcome = enum { ok, client_error, again, crashed };

/// What a getOnce child's end means for `download`.
fn outcomeOf(term: std.process.Child.Term) Outcome {
    return switch (term) {
        .exited => |code| switch (code) {
            exit_ok => .ok,
            exit_client_error => .client_error,
            exit_again => .again,
            else => .crashed,
        },
        else => .crashed,
    };
}

/// One try of `url` into `part`, in a child process of `download`: the
/// client as std.http makes it (the system's roots, plus SSL_CERT_FILE;
/// the environment's proxies, none for a host no_proxy covers), its
/// answer on stderr, and an exit code for outcomeOf.
fn getOnce(arena: std.mem.Allocator, io: Io, environ_map: *std.process.Environ.Map, url: []const u8, part: []const u8) !u8 {
    var client: std.http.Client = .{ .allocator = arena, .io = io };
    defer client.deinit();
    try client.initDefaultProxies(arena, environ_map);
    if (environ_map.get("SSL_CERT_FILE")) |extra| if (extra.len > 0) {
        // The system's roots first (what the client would scan itself),
        // then the file's; client.now set marks the bundle as loaded.
        const now = Io.Clock.real.now(io);
        client.ca_bundle.rescan(arena, io, now) catch {};
        client.ca_bundle.addCertsFromFilePath(arena, io, now, Io.Dir.cwd(), extra) catch |err|
            std.debug.print("warning: SSL_CERT_FILE={s}: {t}\n", .{ extra, err });
        client.now = now;
    };
    // the url's route (proxyRoute): `download` has refused an https url
    // through a proxy already
    if (proxyRoute(environ_map, url) == .no_proxy) {
        client.http_proxy = null;
        client.https_proxy = null;
    }
    const status = get(&client, io, url, part) catch |err| {
        std.debug.print("  failed: {t}\n", .{err});
        return exit_again;
    };
    if (status == .ok) return exit_ok;
    std.debug.print("  {d} {s}\n", .{ @backingInt(status), status.phrase() orelse "" });
    return if (@backingInt(status) >= 400 and @backingInt(status) < 500) exit_client_error else exit_again;
}

/// How `url` is fetched (b16, B16-D67): `.https_proxy` names the variable
/// that gives an https url its proxy, as std.http's initDefaultProxies
/// reads them (the first set and non-empty of https_proxy, HTTPS_PROXY,
/// all_proxy, ALL_PROXY; http_proxy, HTTP_PROXY, all_proxy, ALL_PROXY for
/// http); `.no_proxy` a proxy variable is set but no_proxy (else NO_PROXY)
/// covers the host; `.direct` otherwise, plain http through its proxy
/// included, and a url that does not parse (the client reports it).
const Route = union(enum) { direct, no_proxy, https_proxy: []const u8 };

fn proxyRoute(environ_map: *const std.process.Environ.Map, url: []const u8) Route {
    const uri = std.Uri.parse(url) catch return .direct;
    const https = std.ascii.eqlIgnoreCase(uri.scheme, "https");
    if (!https and !std.ascii.eqlIgnoreCase(uri.scheme, "http")) return .direct;
    const names: []const []const u8 = if (https)
        &.{ "https_proxy", "HTTPS_PROXY", "all_proxy", "ALL_PROXY" }
    else
        &.{ "http_proxy", "HTTP_PROXY", "all_proxy", "ALL_PROXY" };
    const name = for (names) |n| {
        if (environ_map.get(n)) |v| if (v.len > 0) break n;
    } else return .direct;
    var buf: [255]u8 = undefined;
    const host = (uri.host orelse return .direct).toRaw(&buf) catch return .direct;
    for ([_][]const u8{ "no_proxy", "NO_PROXY" }) |n| {
        const list = environ_map.get(n) orelse continue;
        if (list.len == 0) continue;
        if (noProxyCovers(list, host)) return .no_proxy;
        break;
    }
    return if (https) .{ .https_proxy = name } else .direct;
}

/// Whether a no_proxy list (names separated by commas or spaces) covers
/// `host`, as curl reads it: `*` covers every host; an entry covers that
/// name and the names under it (`example.org`, `.example.org` and
/// `*.example.org` all cover `cran.example.org`), case aside; an entry's
/// `:port` is ignored.
fn noProxyCovers(list: []const u8, host: []const u8) bool {
    var it = std.mem.tokenizeAny(u8, list, ", \t");
    while (it.next()) |raw| {
        if (std.mem.eql(u8, raw, "*")) return true;
        var e = raw;
        if (std.mem.startsWith(u8, e, "*")) e = e[1..];
        if (std.mem.startsWith(u8, e, ".")) e = e[1..];
        if (std.mem.indexOfScalar(u8, e, ':')) |c| {
            if (std.mem.lastIndexOfScalar(u8, e, ':').? == c) e = e[0..c];
        }
        if (e.len == 0 or e.len > host.len) continue;
        if (!std.ascii.eqlIgnoreCase(host[host.len - e.len ..], e)) continue;
        if (host.len == e.len or host[host.len - e.len - 1] == '.') return true;
    }
    return false;
}

fn get(client: *std.http.Client, io: Io, url: []const u8, part: []const u8) !std.http.Status {
    const file = try Io.Dir.cwd().createFile(io, part, .{});
    defer file.close(io);
    var buf: [64 * 1024]u8 = undefined;
    var fw = file.writer(io, &buf);
    const res = try client.fetch(.{ .location = .{ .url = url }, .response_writer = &fw.interface });
    try fw.interface.flush();
    return res.status;
}

/// Sets each file's and directory's modification (and access) time to its
/// tar header's, for the entries under `root` (the archive's names are
/// relative to it). ustar names (prefix and name), GNU long names ('L')
/// and pax `path`/`mtime` records; symbolic links keep theirs. Directories
/// last, deepest first, as their entries' creation changed them. `links`
/// (Windows: materialized ones): a file at or under a link's target also
/// sets the time of its copy under the link (setCopies).
fn setMtimes(arena: std.mem.Allocator, io: Io, root: []const u8, tar: []const u8, links: []const Link) !void {
    var dir = try Io.Dir.cwd().openDir(io, root, .{});
    defer dir.close(io);
    var dirs: std.ArrayList(struct { name: []const u8, ns: i96 }) = .empty;
    var long_name: ?[]const u8 = null;
    var pax_name: ?[]const u8 = null;
    var pax_mtime: ?i96 = null;
    var off: usize = 0;
    while (off + 512 <= tar.len) {
        const h = tar[off..][0..512];
        if (std.mem.allEqual(u8, h, 0)) break;
        const size = try octal(h[124..136]);
        const data = tar[off + 512 ..][0..@intCast(size)];
        off += 512 + std.mem.alignForward(usize, @intCast(size), 512);
        switch (h[156]) {
            'L' => {
                long_name = std.mem.sliceTo(data, 0);
                continue;
            },
            'x' => {
                var rest = data;
                while (std.mem.indexOfScalar(u8, rest, ' ')) |sp| {
                    const len = std.fmt.parseInt(usize, rest[0..sp], 10) catch break;
                    if (len > rest.len or len < sp + 2) break;
                    const rec = rest[sp + 1 .. len - 1];
                    if (std.mem.startsWith(u8, rec, "path=")) pax_name = rec["path=".len..];
                    if (std.mem.startsWith(u8, rec, "mtime=")) {
                        const v = rec["mtime=".len..];
                        const secs = v[0 .. std.mem.indexOfScalar(u8, v, '.') orelse v.len];
                        pax_mtime = @as(i96, std.fmt.parseInt(i64, secs, 10) catch 0) * std.time.ns_per_s;
                    }
                    rest = rest[len..];
                }
                continue;
            },
            'g' => continue,
            else => {},
        }
        const name = pax_name orelse long_name orelse blk: {
            const n = std.mem.sliceTo(h[0..100], 0);
            const prefix = std.mem.sliceTo(h[345..500], 0);
            break :blk if (prefix.len > 0) try std.fmt.allocPrint(arena, "{s}/{s}", .{ prefix, n }) else n;
        };
        const ns = pax_mtime orelse @as(i96, @intCast(try octal(h[136..148]))) * std.time.ns_per_s;
        long_name = null;
        pax_name = null;
        pax_mtime = null;
        const rel = std.mem.trimEnd(u8, name, "/");
        if (rel.len == 0 or rel[0] == '/' or hasDotDot(rel)) continue;
        switch (h[156]) {
            0, '0', '7' => {
                setTime(io, dir, rel, ns) catch |err| {
                    std.debug.print("error: cannot set the time of {s}: {t}\n", .{ rel, err });
                    return err;
                };
                if (links.len > 0) if (try normalize(arena, rel)) |n| try setCopies(arena, io, dir, links, n, ns);
            },
            '5' => try dirs.append(arena, .{ .name = rel, .ns = ns }),
            else => {}, // links: theirs stay
        }
    }
    // Windows: files only. A directory handle zig opens has no
    // FILE_WRITE_ATTRIBUTES, so directories keep their extraction time;
    // R's build reads files' times, not directories'.
    if (builtin.os.tag == .windows) return;
    var i = dirs.items.len;
    while (i > 0) {
        i -= 1;
        try setTime(io, dir, dirs.items[i].name, dirs.items[i].ns);
    }
}

/// The time of each copy of the file `file` (normalized) under `links`,
/// and of the copies of those copies (a link to a link).
fn setCopies(arena: std.mem.Allocator, io: Io, dir: Io.Dir, links: []const Link, file: []const u8, ns: i96) !void {
    for (links) |l| {
        const copy = (try copyPath(arena, l, file)) orelse continue;
        setTime(io, dir, copy, ns) catch |err| {
            std.debug.print("error: cannot set the time of {s}: {t}\n", .{ copy, err });
            return err;
        };
        try setCopies(arena, io, dir, links, copy, ns);
    }
}

/// Sets `rel`'s modification and access time. Windows (files only):
/// through an open handle (GENERIC_WRITE carries FILE_WRITE_ATTRIBUTES),
/// as zig 0.17.1's Dir.setTimestamps is not implemented there (it
/// panics); File's is.
fn setTime(io: Io, dir: Io.Dir, rel: []const u8, ns: i96) !void {
    const t: Io.File.SetTimestamp = .{ .new = .fromNanoseconds(ns) };
    if (builtin.os.tag == .windows) {
        const f = try dir.openFile(io, rel, .{ .mode = .write_only });
        defer f.close(io);
        return f.setTimestamps(io, .{ .access_timestamp = t, .modify_timestamp = t });
    }
    return dir.setTimestamps(io, rel, .{ .access_timestamp = t, .modify_timestamp = t });
}

/// A symbolic link entry of the archive: its name and its target's, both
/// relative to the extraction directory, `/`-separated and normalized.
const Link = struct { name: []const u8, target: []const u8 };

/// The archive's symbolic link entries (std.tar's iterator: ustar, GNU
/// long names and pax records alike), each target resolved against the
/// link's directory (`resolveLink`). An entry whose name or target leaves
/// the archive's top directory is an error.
fn linkEntries(arena: std.mem.Allocator, tar: []const u8) ![]const Link {
    var name_buf: [Io.Dir.max_path_bytes]u8 = undefined;
    var link_buf: [Io.Dir.max_path_bytes]u8 = undefined;
    var in: Io.Reader = .fixed(tar);
    var it: std.tar.Iterator = .init(&in, .{ .file_name_buffer = &name_buf, .link_name_buffer = &link_buf });
    var out: std.ArrayList(Link) = .empty;
    while (try it.next()) |f| {
        if (f.kind != .sym_link) continue;
        const name = (try normalize(arena, f.name)) orelse {
            std.debug.print("error: the link {s} is outside the archive\n", .{f.name});
            return error.LinkOutsideTree;
        };
        const t = (try resolveLink(arena, name, f.link_name)) orelse {
            std.debug.print("error: the link {s} -> {s} leaves the archive's top directory\n", .{ f.name, f.link_name });
            return error.LinkOutsideTree;
        };
        try out.append(arena, .{ .name = name, .target = t });
    }
    return out.items;
}

/// `path` without empty and `.` components, each `..` removing the one
/// before it, `/`-separated (`\` counts as one too). null when it is
/// absolute (a leading separator or a drive letter) or a `..` would leave
/// it, or nothing is left.
fn normalize(arena: std.mem.Allocator, path: []const u8) !?[]const u8 {
    if (path.len == 0 or path[0] == '/' or path[0] == '\\') return null;
    if (path.len >= 2 and path[1] == ':') return null;
    var parts: std.ArrayList([]const u8) = .empty;
    var it = std.mem.tokenizeAny(u8, path, "/\\");
    while (it.next()) |c| {
        if (std.mem.eql(u8, c, ".")) continue;
        if (std.mem.eql(u8, c, "..")) {
            if (parts.items.len == 0) return null;
            _ = parts.pop();
            continue;
        }
        try parts.append(arena, c);
    }
    if (parts.items.len == 0) return null;
    return try std.mem.join(arena, "/", parts.items);
}

/// The target of the link `name` (normalized) to `link`, relative to the
/// extraction directory: `link` against `name`'s directory. null when it
/// is absolute or leaves `name`'s top directory (the archive's).
fn resolveLink(arena: std.mem.Allocator, name: []const u8, link: []const u8) !?[]const u8 {
    if (link.len == 0 or link[0] == '/' or link[0] == '\\' or (link.len >= 2 and link[1] == ':')) return null;
    const dir = std.fs.path.dirnamePosix(name) orelse return null;
    const t = (try normalize(arena, try std.fmt.allocPrint(arena, "{s}/{s}", .{ dir, link }))) orelse return null;
    const top = name[0 .. std.mem.indexOfScalar(u8, name, '/') orelse name.len];
    if (!under(t, top) or std.mem.eql(u8, t, top)) return null;
    return t;
}

/// `path` is `dir` or below it.
fn under(path: []const u8, dir: []const u8) bool {
    return std.mem.startsWith(u8, path, dir) and (path.len == dir.len or path[dir.len] == '/');
}

/// Where the file `file` (normalized) has a copy under the link `l`: at
/// `l.name` when it is the target, below it when it is under the target;
/// null otherwise.
fn copyPath(arena: std.mem.Allocator, l: Link, file: []const u8) !?[]const u8 {
    if (!under(file, l.target)) return null;
    return try std.fmt.allocPrint(arena, "{s}{s}", .{ l.name, file[l.target.len..] });
}

/// Replaces each link (whatever std.tar left at its name: a symbolic link
/// or nothing) by a copy of its target, a file or a directory tree. A link
/// whose target is or holds another link, or lies under one, waits until
/// that one is a copy; a link into itself, or a cycle, is an error.
fn materialize(arena: std.mem.Allocator, io: Io, dir: Io.Dir, links: []const Link) !void {
    var done = try arena.alloc(bool, links.len);
    @memset(done, false);
    var left = links.len;
    while (left > 0) {
        var progressed = false;
        for (links, 0..) |l, i| {
            if (done[i]) continue;
            if (under(l.target, l.name) or under(l.name, l.target)) {
                std.debug.print("error: the link {s} -> {s} contains itself\n", .{ l.name, l.target });
                return error.LinkCycle;
            }
            const waits = for (links, 0..) |o, j| {
                if (j != i and !done[j] and (under(l.target, o.name) or under(o.name, l.target))) break true;
            } else false;
            if (waits) continue;
            try removeLink(io, dir, l.name);
            const st = dir.statFile(io, l.target, .{}) catch |err| {
                std.debug.print("error: {s}, the target of {s}: {t}\n", .{ l.target, l.name, err });
                return err;
            };
            switch (st.kind) {
                .directory => try copyTree(arena, io, dir, l.target, l.name),
                .file => try dir.copyFile(l.target, dir, l.name, io, .{ .make_path = true }),
                else => {
                    std.debug.print("error: {s}, the target of {s}, is a {t}\n", .{ l.target, l.name, st.kind });
                    return error.UnsupportedLinkTarget;
                },
            }
            done[i] = true;
            left -= 1;
            progressed = true;
        }
        if (!progressed) {
            std.debug.print("error: the symbolic links form a cycle\n", .{});
            return error.LinkCycle;
        }
    }
}

/// Removes the link at `name`, if any: a file link, or a directory link
/// (Windows' kind for a target that is a directory), never what it points
/// to.
fn removeLink(io: Io, dir: Io.Dir, name: []const u8) !void {
    dir.deleteFile(io, name) catch |err| switch (err) {
        error.FileNotFound => {},
        error.IsDir => try dir.deleteDir(io, name),
        else => |e| return e,
    };
}

/// Copies the directory `src` to `dst` (absent), files and directories;
/// a symbolic link in it is an error (the archive's are copies by now).
fn copyTree(arena: std.mem.Allocator, io: Io, dir: Io.Dir, src: []const u8, dst: []const u8) !void {
    var from = try dir.openDir(io, src, .{ .iterate = true });
    defer from.close(io);
    try dir.createDirPath(io, dst);
    var to = try dir.openDir(io, dst, .{});
    defer to.close(io);
    var w = try from.walk(arena);
    defer w.deinit();
    while (try w.next(io)) |e| switch (e.kind) {
        .directory => try to.createDirPath(io, e.path),
        .file => try from.copyFile(e.path, to, e.path, io, .{ .make_path = true }),
        else => {
            std.debug.print("error: {s}/{s} is a {t}, not a file or directory\n", .{ src, e.path, e.kind });
            return error.UnsupportedLinkTarget;
        },
    };
}

/// Whether a path has a `..` component (outside the tree: not ours to touch).
fn hasDotDot(path: []const u8) bool {
    var it = std.mem.splitScalar(u8, path, '/');
    while (it.next()) |c| if (std.mem.eql(u8, c, "..")) return true;
    return false;
}

/// A tar header's octal number field (NUL- or space-terminated).
fn octal(field: []const u8) !u64 {
    const v = std.mem.trim(u8, std.mem.sliceTo(field, 0), " ");
    if (v.len == 0) return 0;
    return std.fmt.parseInt(u64, v, 8);
}

// ---------------------------------------------------------------------------
// `zig test zigbuild/tools/fetch.zig` (rzig's test.sh runs it)

const testing = std.testing;

test "normalize: separators, `.` and `..`; absolute or escaping paths are none" {
    const a = testing.allocator;
    var arena: std.heap.ArenaAllocator = .init(a);
    defer arena.deinit();
    const ar = arena.allocator();
    try testing.expectEqualStrings("R/a/b", (try normalize(ar, "R//a/./b/")).?);
    try testing.expectEqualStrings("R/b", (try normalize(ar, "./R/a/../b")).?);
    try testing.expectEqualStrings("R/a/b", (try normalize(ar, "R\\a\\b")).?);
    try testing.expect((try normalize(ar, "/etc/passwd")) == null);
    try testing.expect((try normalize(ar, "\\x")) == null);
    try testing.expect((try normalize(ar, "C:/x")) == null);
    try testing.expect((try normalize(ar, "R/../..")) == null);
    try testing.expect((try normalize(ar, "./.")) == null);
}

test "proxyRoute: an https url through a proxy is refused; plain http and no_proxy hosts are not (B16-D67)" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    var env: std.process.Environ.Map = .init(arena.allocator());
    const cran = "https://cran.r-project.org/src/base/R-4/R-4.6.2.tar.gz";
    const plain = "http://cran.r-project.org/src/base/R-4/R-4.6.2.tar.gz";
    // Windows' names ignore case: https_proxy finds HTTPS_PROXY there
    const eq = std.ascii.eqlIgnoreCase;
    try testing.expectEqual(Route.direct, proxyRoute(&env, cran));
    try env.put("HTTPS_PROXY", "http://127.0.0.1:3128");
    try testing.expect(eq("HTTPS_PROXY", proxyRoute(&env, cran).https_proxy));
    try testing.expectEqual(Route.direct, proxyRoute(&env, plain));
    try env.put("http_proxy", "http://127.0.0.1:3128");
    try testing.expectEqual(Route.direct, proxyRoute(&env, plain));
    try env.put("NO_PROXY", "localhost, .r-project.org");
    try testing.expectEqual(Route.no_proxy, proxyRoute(&env, cran));
    try testing.expectEqual(Route.no_proxy, proxyRoute(&env, plain));
    try testing.expect(eq("HTTPS_PROXY", proxyRoute(&env, "https://example.org/x").https_proxy));
    if (builtin.os.tag != .windows) {
        // no_proxy before NO_PROXY, as curl; an empty one is unset
        try env.put("no_proxy", "example.org");
        try testing.expectEqualStrings("HTTPS_PROXY", proxyRoute(&env, cran).https_proxy);
        try env.put("no_proxy", "");
        try testing.expectEqual(Route.no_proxy, proxyRoute(&env, cran));
    }
    // ALL_PROXY counts for https too; an empty https_proxy does not
    var env2: std.process.Environ.Map = .init(arena.allocator());
    try env2.put("HTTPS_PROXY", "");
    try env2.put("ALL_PROXY", "http://proxy:8080");
    try testing.expect(eq("ALL_PROXY", proxyRoute(&env2, cran).https_proxy));
    try testing.expectEqual(Route.direct, proxyRoute(&env2, "ftp://cran.r-project.org/x"));
}

test "outcomeOf: getOnce's codes; any other end, a crash, is a try that failed (b20-core B20-D5)" {
    try testing.expectEqual(Outcome.ok, outcomeOf(.{ .exited = exit_ok }));
    try testing.expectEqual(Outcome.client_error, outcomeOf(.{ .exited = exit_client_error }));
    try testing.expectEqual(Outcome.again, outcomeOf(.{ .exited = exit_again }));
    // Windows' abort (a panic), a signal elsewhere, an error return of main
    for ([_]std.process.Child.Term{ .{ .exited = 3 }, .{ .exited = 1 } }) |t|
        try testing.expectEqual(Outcome.crashed, outcomeOf(t));
    if (builtin.os.tag != .windows) try testing.expectEqual(Outcome.crashed, outcomeOf(.{ .signal = .ABRT }));
}

test "noProxyCovers: names, their subdomains, *, wildcards and ports" {
    try testing.expect(noProxyCovers("*", "cran.r-project.org"));
    try testing.expect(noProxyCovers("r-project.org", "cran.r-project.org"));
    try testing.expect(noProxyCovers("x.org,.r-project.org", "cran.r-project.org"));
    try testing.expect(noProxyCovers("*.R-Project.org", "cran.r-project.org"));
    try testing.expect(noProxyCovers("cran.r-project.org:443", "cran.r-project.org"));
    try testing.expect(noProxyCovers("cran.r-project.org", "cran.r-project.org"));
    try testing.expect(!noProxyCovers("project.org", "cran.r-project.org.evil"));
    try testing.expect(!noProxyCovers("-project.org", "cran.r-project.org"));
    try testing.expect(!noProxyCovers("cloud.r-project.org", "cran.r-project.org"));
    try testing.expect(!noProxyCovers("", "cran.r-project.org"));
    try testing.expect(!noProxyCovers(" , ", "cran.r-project.org"));
}

test "resolveLink: against the link's directory, inside the archive's top directory" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const ar = arena.allocator();
    // R-4.6.2.tar.gz's two kinds
    try testing.expectEqualStrings("R-4.6.2/tests/Pkgs/xDir/pkg", (try resolveLink(ar, "R-4.6.2/tests/Pkgs/pkgA", "xDir/pkg")).?);
    try testing.expectEqualStrings("R-4.6.2/src/library/Recommended/MASS_7.3-65.tar.gz", (try resolveLink(ar, "R-4.6.2/src/library/Recommended/MASS.tgz", "MASS_7.3-65.tar.gz")).?);
    try testing.expectEqualStrings("R-4.6.2/doc/x", (try resolveLink(ar, "R-4.6.2/tests/y", "../doc/./x")).?);
    // out of the tree, absolute, the top directory itself, no directory
    try testing.expect((try resolveLink(ar, "R-4.6.2/tests/y", "../../etc")) == null);
    try testing.expect((try resolveLink(ar, "R-4.6.2/tests/y", "../../R-4.6.3/x")) == null);
    try testing.expect((try resolveLink(ar, "R-4.6.2/tests/y", "/etc/passwd")) == null);
    try testing.expect((try resolveLink(ar, "R-4.6.2/tests/y", "C:\\Windows")) == null);
    try testing.expect((try resolveLink(ar, "R-4.6.2/tests/y", "..")) == null);
    try testing.expect((try resolveLink(ar, "y", "x")) == null);
    try testing.expect((try resolveLink(ar, "R-4.6.2/y", "")) == null);
}

test "copyPath: the target and what is under it, not a name that only starts the same" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const ar = arena.allocator();
    const l: Link = .{ .name = "R/t/pkgA", .target = "R/t/xDir/pkg" };
    try testing.expectEqualStrings("R/t/pkgA", (try copyPath(ar, l, "R/t/xDir/pkg")).?);
    try testing.expectEqualStrings("R/t/pkgA/R/f.R", (try copyPath(ar, l, "R/t/xDir/pkg/R/f.R")).?);
    try testing.expect((try copyPath(ar, l, "R/t/xDir/pkg2/f")) == null);
}

/// An archive as R's: a directory link, file links, and a link to a link.
fn testArchive(a: std.mem.Allocator) ![]u8 {
    var buf: Io.Writer.Allocating = .init(a);
    var w: std.tar.Writer = .{ .underlying_writer = &buf.writer };
    const t: std.tar.Writer.Options = .{ .mode = 0o644, .mtime = 1_700_000_000 };
    try w.writeDir("R", t);
    try w.writeDir("R/tests/Pkgs/xDir/pkg/R", t);
    try w.writeFileBytes("R/tests/Pkgs/xDir/pkg/DESCRIPTION", "Package: pkg\n", .{ .mode = 0o644, .mtime = 1_600_000_000 });
    try w.writeFileBytes("R/tests/Pkgs/xDir/pkg/R/f.R", "f <- 1\n", t);
    try w.writeLink("R/tests/Pkgs/pkgA", "xDir/pkg", t);
    try w.writeFileBytes("R/lib/A_1.tar.gz", "gz", .{ .mode = 0o644, .mtime = 1_500_000_000 });
    try w.writeLink("R/lib/A.tgz", "A_1.tar.gz", t);
    try w.writeLink("R/lib/B.tgz", "A.tgz", t);
    try w.finishPedantically();
    return buf.toOwnedSlice();
}

test "materialize: each link becomes a copy of its target, a link std.tar made replaced; copies get their targets' times" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const ar = arena.allocator();
    const io = testing.io;
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const tar = try testArchive(ar);
    var in: Io.Reader = .fixed(tar);
    // std.tar makes the links where it can (here, unless a Windows host
    // without developer mode): materialize replaces them
    var diagnostics: std.tar.Diagnostics = .{ .allocator = ar };
    try std.tar.extract(io, tmp.dir, &in, .{ .diagnostics = &diagnostics });
    const links = try linkEntries(ar, tar);
    try testing.expectEqual(@as(usize, 3), links.len);
    try testing.expectEqualStrings("R/tests/Pkgs/pkgA", links[0].name);
    try testing.expectEqualStrings("R/tests/Pkgs/xDir/pkg", links[0].target);
    try testing.expectEqualStrings("R/lib/A.tgz", links[2].target);
    try materialize(ar, io, tmp.dir, links);
    // real files and directories now, not links
    for ([_][]const u8{ "R/tests/Pkgs/pkgA", "R/lib/A.tgz", "R/lib/B.tgz" }) |p| {
        const st = try tmp.dir.statFile(io, p, .{ .follow_symlinks = false });
        try testing.expect(st.kind != .sym_link);
    }
    try testing.expectEqual(Io.File.Kind.directory, (try tmp.dir.statFile(io, "R/tests/Pkgs/pkgA", .{ .follow_symlinks = false })).kind);
    try testing.expectEqualStrings("Package: pkg\n", try tmp.dir.readFileAlloc(io, "R/tests/Pkgs/pkgA/DESCRIPTION", ar, .limited(100)));
    try testing.expectEqualStrings("f <- 1\n", try tmp.dir.readFileAlloc(io, "R/tests/Pkgs/pkgA/R/f.R", ar, .limited(100)));
    try testing.expectEqualStrings("gz", try tmp.dir.readFileAlloc(io, "R/lib/A.tgz", ar, .limited(100)));
    try testing.expectEqualStrings("gz", try tmp.dir.readFileAlloc(io, "R/lib/B.tgz", ar, .limited(100)));
    // the copies' times: their targets' tar times
    const root = try tmp.dir.realPathFileAlloc(io, ".", ar);
    try setMtimes(ar, io, root, tar, links);
    for ([_]struct { []const u8, i96 }{
        .{ "R/tests/Pkgs/pkgA/DESCRIPTION", 1_600_000_000 },
        .{ "R/tests/Pkgs/pkgA/R/f.R", 1_700_000_000 },
        .{ "R/lib/A.tgz", 1_500_000_000 },
        .{ "R/lib/B.tgz", 1_500_000_000 },
    }) |c| {
        const st = try tmp.dir.statFile(io, c[0], .{});
        try testing.expectEqual(c[1] * std.time.ns_per_s, st.mtime.toNanoseconds());
    }
}

test "materialize: a link into itself is an error" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    try tmp.dir.createDirPath(testing.io, "R/a");
    try testing.expectError(error.LinkCycle, materialize(arena.allocator(), testing.io, tmp.dir, &.{.{ .name = "R/a/self", .target = "R/a" }}));
    try testing.expectError(error.LinkCycle, materialize(arena.allocator(), testing.io, tmp.dir, &.{ .{ .name = "R/x", .target = "R/y" }, .{ .name = "R/y", .target = "R/x" } }));
}

test "checkPin: the pinned sha256 or a mismatch; no file stops, unless --pin writes it" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const ar = arena.allocator();
    const io = testing.io;
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const sum = "c297040f6392b1dac6e5c0eb398422cfdaedf540ae2205edb9ad0d10cb10ee00";
    const other = "0000000000000000000000000000000000000000000000000000000000000000";
    // absent, no --pin: nothing written
    try testing.expectEqual(Pin.missing, try checkPin(ar, io, tmp.dir, "sums/R-9.9.9.sha256", "R-9.9.9.tar.gz", sum, false));
    try testing.expectError(error.FileNotFound, tmp.dir.access(io, "sums/R-9.9.9.sha256", .{}));
    // absent, --pin: written in sha256sum's form, then it holds
    try testing.expectEqual(Pin.pinned, try checkPin(ar, io, tmp.dir, "sums/R-9.9.9.sha256", "R-9.9.9.tar.gz", sum, true));
    try testing.expectEqualStrings(sum ++ "  R-9.9.9.tar.gz\n", try tmp.dir.readFileAlloc(io, "sums/R-9.9.9.sha256", ar, .limited(4096)));
    try testing.expectEqual(Pin.ok, try checkPin(ar, io, tmp.dir, "sums/R-9.9.9.sha256", "R-9.9.9.tar.gz", sum, false));
    // another sha256: a mismatch naming the pinned one; --pin never rewrites
    for ([_]bool{ false, true }) |pin| {
        const r = try checkPin(ar, io, tmp.dir, "sums/R-9.9.9.sha256", "R-9.9.9.tar.gz", other, pin);
        try testing.expectEqualStrings(sum, r.mismatch);
    }
    try testing.expectEqualStrings(sum ++ "  R-9.9.9.tar.gz\n", try tmp.dir.readFileAlloc(io, "sums/R-9.9.9.sha256", ar, .limited(4096)));
}

test "the R source's two pins agree: scripts/checksums/R-<version>.sha256 and recipe/recipe.yaml's sha256" {
    // One release, pinned twice (zig build fetch reads the first, the
    // conda recipe the second): the same sha256, for recipe.yaml's
    // version. Run from zigbuild/tools (rzig/test.sh) or anywhere below
    // the repository's root.
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const ar = arena.allocator();
    const io = testing.io;
    var root: []const u8 = ".";
    var up: usize = 0;
    while (true) : (up += 1) {
        if (Io.Dir.cwd().access(io, try std.fmt.allocPrint(ar, "{s}/recipe/recipe.yaml", .{root}), .{})) |_| break else |_| {}
        if (up == 4) return error.RecipeNotFound;
        root = try std.fmt.allocPrint(ar, "{s}/..", .{root});
    }
    const recipe = try Io.Dir.cwd().readFileAlloc(io, try std.fmt.allocPrint(ar, "{s}/recipe/recipe.yaml", .{root}), ar, .limited(1 << 20));
    // context's `version: "<v>"`, then the sha256 that follows R's url
    var version: ?[]const u8 = null;
    var recipe_sum: ?[]const u8 = null;
    var after_url = false;
    var lines = std.mem.splitScalar(u8, recipe, '\n');
    while (lines.next()) |raw| {
        const line = std.mem.trim(u8, raw, " \t\r");
        if (version == null and std.mem.startsWith(u8, line, "version: \"")) version = std.mem.trim(u8, line["version: ".len..], "\"");
        if (std.mem.endsWith(u8, line, "/src/base/R-4/R-${{ version }}.tar.gz")) after_url = true;
        if (after_url and recipe_sum == null and std.mem.startsWith(u8, line, "sha256: ")) recipe_sum = std.mem.trim(u8, line["sha256: ".len..], " ");
    }
    const v = version orelse return error.NoRecipeVersion;
    const want = recipe_sum orelse return error.NoRecipeSha256;
    const file = try Io.Dir.cwd().readFileAlloc(io, try std.fmt.allocPrint(ar, "{s}/scripts/checksums/R-{s}.sha256", .{ root, v }), ar, .limited(4096));
    var words = std.mem.tokenizeAny(u8, file, " \t\r\n");
    try testing.expectEqualStrings(want, words.next() orelse "");
    try testing.expectEqualStrings(try std.fmt.allocPrint(ar, "R-{s}.tar.gz", .{v}), words.next() orelse "");
}

test {
    _ = rsource;
}

/// `data` in a gzip container, as R's tarball is.
fn testGzip(a: std.mem.Allocator, data: []const u8) ![]u8 {
    // the compressor writes its header into the output's buffer at once
    var out: Io.Writer.Allocating = try .initCapacity(a, 4096);
    var window: [std.compress.flate.max_window_len]u8 = undefined;
    var c: std.compress.flate.Compress = try .init(&out.writer, &window, .gzip, .default);
    try c.writer.writeAll(data);
    try c.finish();
    return out.toOwnedSlice();
}

/// A source tarball and its checksum in `dir`: R-9.9.9/ with configure,
/// a.txt and sub/b.txt.
fn testSource(a: std.mem.Allocator, io: Io, dir: Io.Dir) !void {
    var buf: Io.Writer.Allocating = .init(a);
    var w: std.tar.Writer = .{ .underlying_writer = &buf.writer };
    const t: std.tar.Writer.Options = .{ .mode = 0o644, .mtime = 1_700_000_000 };
    try w.writeDir("R-9.9.9", t);
    try w.writeFileBytes("R-9.9.9/configure", "#!/bin/sh\n", .{ .mode = 0o755, .mtime = 1_700_000_000 });
    try w.writeFileBytes("R-9.9.9/a.txt", "one\ntwo\nthree\n", t);
    try w.writeDir("R-9.9.9/sub", t);
    try w.writeFileBytes("R-9.9.9/sub/b.txt", "alpha\nbeta\n", t);
    try w.finishPedantically();
    const gz = try testGzip(a, buf.written());
    try dir.writeFile(io, .{ .sub_path = "R-9.9.9.tar.gz", .data = gz });
    var d: [Sha256.digest_length]u8 = undefined;
    Sha256.hash(gz, &d, .{});
    try dir.writeFile(io, .{ .sub_path = "R-9.9.9.sha256", .data = try std.fmt.allocPrint(a, "{s}  R-9.9.9.tar.gz\n", .{&std.fmt.bytesToHex(d, .lower)}) });
}

const test_p1 =
    \\Two files, one hunk each.
    \\--- a/a.txt
    \\+++ b/a.txt
    \\@@ -1,3 +1,3 @@
    \\ one
    \\-two
    \\+TWO
    \\ three
    \\--- a/sub/b.txt
    \\+++ b/sub/b.txt
    \\@@ -1,2 +1,3 @@
    \\ alpha
    \\+alpha and a half
    \\ beta
    \\
;
const test_p2 =
    \\The same file again, after the first patch.
    \\--- a/a.txt
    \\+++ b/a.txt
    \\@@ -2,2 +2,2 @@
    \\ TWO
    \\-three
    \\+THREE
    \\
;

test "the series is strict: no hunk applies by fuzz or by the nearest of several matches (G7)" {
    // patch.apply takes no options: nothing in a patch, the series or the
    // environment turns on what the patch applet (zigbuild/patcher/gnu.zig)
    // does, an offset search and fuzz
    comptime std.debug.assert(@typeInfo(@TypeOf(patch.apply)).@"fn".param_types.len == 3);
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const ar = arena.allocator();
    const io = testing.io;
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    try testSource(ar, io, tmp.dir);
    try tmp.dir.createDirPath(io, "patches");
    const root = try tmp.dir.realPathFileAlloc(io, ".", ar);
    const o: Options = .{
        .tarball = try std.fmt.allocPrint(ar, "{s}/R-9.9.9.tar.gz", .{root}),
        .checksum_file = try std.fmt.allocPrint(ar, "{s}/R-9.9.9.sha256", .{root}),
        .src_dir = try std.fmt.allocPrint(ar, "{s}/R-9.9.9", .{root}),
        .patch_dir = try std.fmt.allocPrint(ar, "{s}/patches", .{root}),
        .urls = &.{},
    };
    var env: std.process.Environ.Map = .init(ar);
    // a context line the tree does not have: GNU patch applies it with
    // fuzz 1 (gnu.zig's test of the same hunk)
    try tmp.dir.writeFile(io, .{ .sub_path = "patches/0001-fuzz.patch", .data = test_fuzz });
    try testing.expectEqual(@as(u8, 1), try prepare(ar, io, &env, o));
    try testing.expectError(error.FileNotFound, tmp.dir.access(io, "R-9.9.9/" ++ rsource.stamp_name, .{}));
    // a hunk away from its line whose text is there twice: GNU patch takes
    // the nearer one (offset -1)
    try tmp.dir.deleteFile(io, "patches/0001-fuzz.patch");
    try tmp.dir.writeFile(io, .{ .sub_path = "patches/0001-more.patch", .data = "--- a/a.txt\n+++ b/a.txt\n@@ -3,1 +3,3 @@\n three\n+one\n+two\n" });
    try tmp.dir.writeFile(io, .{ .sub_path = "patches/0002-offset.patch", .data = test_offset });
    try testing.expectEqual(@as(u8, 1), try prepare(ar, io, &env, o));
    try testing.expectError(error.FileNotFound, tmp.dir.access(io, "R-9.9.9/" ++ rsource.stamp_name, .{}));
    // the same at its own line: applied
    try tmp.dir.writeFile(io, .{ .sub_path = "patches/0002-offset.patch", .data = "--- a/a.txt\n+++ b/a.txt\n@@ -2,1 +2,1 @@\n-two\n+TWO\n" });
    try testing.expectEqual(@as(u8, 0), try prepare(ar, io, &env, o));
    try testing.expectEqualStrings("one\nTWO\nthree\none\ntwo\n", try tmp.dir.readFileAlloc(io, "R-9.9.9/a.txt", ar, .limited(100)));
}

/// gnu.zig's tests apply these two with fuzz 1 and at offset -1.
const test_fuzz = "--- a/a.txt\n+++ b/a.txt\n@@ -1,3 +1,3 @@\n ONE\n-two\n+TWO\n three\n";
const test_offset = "--- a/a.txt\n+++ b/a.txt\n@@ -3,1 +3,1 @@\n-two\n+TWO\n";

test "prepare: extracted and patched; applied: untouched; a changed series: extracted again; a failing hunk: no stamp" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const ar = arena.allocator();
    const io = testing.io;
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    try testSource(ar, io, tmp.dir);
    try tmp.dir.createDirPath(io, "patches");
    try tmp.dir.writeFile(io, .{ .sub_path = "patches/0001-two.patch", .data = test_p1 });
    try tmp.dir.writeFile(io, .{ .sub_path = "patches/0002-three.patch", .data = test_p2 });
    const root = try tmp.dir.realPathFileAlloc(io, ".", ar);
    const o: Options = .{
        .tarball = try std.fmt.allocPrint(ar, "{s}/R-9.9.9.tar.gz", .{root}),
        .checksum_file = try std.fmt.allocPrint(ar, "{s}/R-9.9.9.sha256", .{root}),
        .src_dir = try std.fmt.allocPrint(ar, "{s}/R-9.9.9", .{root}),
        .patch_dir = try std.fmt.allocPrint(ar, "{s}/patches", .{root}),
        .urls = &.{},
    };
    var env: std.process.Environ.Map = .init(ar);

    // no tree: extracted, both patches applied in order, the series' stamp
    try testing.expectEqual(@as(u8, 0), try prepare(ar, io, &env, o));
    try testing.expectEqualStrings("one\nTWO\nTHREE\n", try tmp.dir.readFileAlloc(io, "R-9.9.9/a.txt", ar, .limited(100)));
    try testing.expectEqualStrings("alpha\nalpha and a half\nbeta\n", try tmp.dir.readFileAlloc(io, "R-9.9.9/sub/b.txt", ar, .limited(100)));
    const series = try rsource.load(ar, io, o.patch_dir);
    try testing.expectEqualStrings(series.stamp, try tmp.dir.readFileAlloc(io, "R-9.9.9/" ++ rsource.stamp_name, ar, .limited(4096)));

    // applied: nothing done (a file the tree did not have stays, times kept)
    try tmp.dir.writeFile(io, .{ .sub_path = "R-9.9.9/marker", .data = "" });
    const before = (try tmp.dir.statFile(io, "R-9.9.9/a.txt", .{})).mtime;
    try testing.expectEqual(@as(u8, 0), try prepare(ar, io, &env, o));
    try tmp.dir.access(io, "R-9.9.9/marker", .{});
    try testing.expectEqual(before.nanoseconds, (try tmp.dir.statFile(io, "R-9.9.9/a.txt", .{})).mtime.nanoseconds);

    // pristine (the empty stamp, as recipe/build.sh writes it): applied
    // in place, no extraction (the marker stays)
    try tmp.dir.deleteTree(io, "R-9.9.9");
    try testing.expectEqual(@as(u8, 0), try extract(ar, io, &env, o));
    try tmp.dir.writeFile(io, .{ .sub_path = "R-9.9.9/marker", .data = "" });
    try testing.expectEqualStrings("", try tmp.dir.readFileAlloc(io, "R-9.9.9/" ++ rsource.stamp_name, ar, .limited(4096)));
    if (builtin.os.tag != .windows) try tmp.dir.setFilePermissions(io, "R-9.9.9/sub/b.txt", .fromMode(0o640), .{});
    const mode = (try tmp.dir.statFile(io, "R-9.9.9/sub/b.txt", .{})).permissions;
    try testing.expectEqual(@as(u8, 0), try prepare(ar, io, &env, o));
    try tmp.dir.access(io, "R-9.9.9/marker", .{});
    // a patched file keeps its mode
    try testing.expectEqual(mode, (try tmp.dir.statFile(io, "R-9.9.9/sub/b.txt", .{})).permissions);
    try testing.expectEqualStrings("one\nTWO\nTHREE\n", try tmp.dir.readFileAlloc(io, "R-9.9.9/a.txt", ar, .limited(100)));

    // a changed patch: the tree is extracted again (the marker goes), then
    // the new series applied
    try tmp.dir.writeFile(io, .{ .sub_path = "patches/0002-three.patch", .data = test_p2 ++ "--- a/sub/b.txt\n+++ b/sub/b.txt\n@@ -3,1 +3,1 @@\n-beta\n+BETA\n" });
    try testing.expectEqual(@as(u8, 0), try prepare(ar, io, &env, o));
    try testing.expectError(error.FileNotFound, tmp.dir.access(io, "R-9.9.9/marker", .{}));
    try testing.expectEqualStrings("alpha\nalpha and a half\nBETA\n", try tmp.dir.readFileAlloc(io, "R-9.9.9/sub/b.txt", ar, .limited(100)));

    // a hunk that matches nowhere: 1, and no stamp, so the next run
    // extracts again
    try tmp.dir.writeFile(io, .{ .sub_path = "patches/0003-bad.patch", .data = "--- a/a.txt\n+++ b/a.txt\n@@ -1,1 +1,1 @@\n-four\n+FOUR\n" });
    try testing.expectEqual(@as(u8, 1), try prepare(ar, io, &env, o));
    try testing.expectError(error.FileNotFound, tmp.dir.access(io, "R-9.9.9/" ++ rsource.stamp_name, .{}));
    try tmp.dir.deleteFile(io, "patches/0003-bad.patch");
    try tmp.dir.writeFile(io, .{ .sub_path = "R-9.9.9/marker", .data = "" });
    try testing.expectEqual(@as(u8, 0), try prepare(ar, io, &env, o));
    try testing.expectError(error.FileNotFound, tmp.dir.access(io, "R-9.9.9/marker", .{}));
    try testing.expectEqualStrings((try rsource.load(ar, io, o.patch_dir)).stamp, try tmp.dir.readFileAlloc(io, "R-9.9.9/" ++ rsource.stamp_name, ar, .limited(4096)));

    // a patch naming a file outside the tree: refused
    try tmp.dir.writeFile(io, .{ .sub_path = "patches/0003-out.patch", .data = "--- a/../x\n+++ b/../x\n@@ -1,1 +1,1 @@\n-a\n+b\n" });
    try testing.expectEqual(@as(u8, 1), try prepare(ar, io, &env, o));
}
