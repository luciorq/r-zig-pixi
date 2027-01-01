//! download: one file over http(s) for zigbuild's tools, the one copy of
//! the download code zigbuild/tools/fetch.zig (`zig build fetch`, R's
//! source) and zigbuild/toolchain/mirror.zig (release.yaml's source
//! mirror) share. std only.
//!
//! - `download`: each source in turn, its tries each (3 unless the source
//!   says), until one gives the whole file with 200, into <dest>.part,
//!   renamed to <dest> once complete. A 4xx is not retried: next source.
//!   A TLS handshake that failed (TlsInitializationFailed) is retried,
//!   unless `Options.tls_final` (it fails the same way again: mirror.zig,
//!   whose next source is the same file over http). 2, 4, 6, 6, ... s
//!   between tries.
//! - Each try runs in a child process, the program itself with
//!   `--get <url> <part>` (`child` in its main), so a panic in zig's HTTP
//!   client ends that try, not the download: build 17's publish run had
//!   two legs stop at "attempt to use null value" in std.http on the
//!   first try, with no second try or url (b20-core B20-D5).
//! - The client as std.http makes it, with its roots loaded before the
//!   request: the system's, plus SSL_CERT_FILE's when set (the client
//!   loads them itself only for a request that starts on https, and an
//!   http url redirected to https would find none: zig 0.17.1 panics on
//!   client.now there). Proxies from the environment (HTTPS_PROXY,
//!   ALL_PROXY, ...), as zig's fetch, but an https url that would go
//!   through one is not fetched (b16, B16-D67): zig 0.17's std.http
//!   client sends plain HTTP into the proxy's CONNECT tunnel (the proxy
//!   answers 400) and, when the proxy refuses the CONNECT, sends the
//!   request in clear. Plain http through a proxy is allowed.
//!   no_proxy/NO_PROXY (which std.http ignores) is honoured: a host it
//!   covers is fetched directly (`proxyRoute`).
//! - `digests`: a file's sha256 and md5, the checksums the callers check
//!   a download against (`matches`).
//! Unit tests: rzig's test.sh (with fetch.zig's) and `pixi run
//! toolchain-test` (zigbuild/toolchain/build.zig); a local http server,
//! no network.
const std = @import("std");
const builtin = @import("builtin");
const Io = std.Io;
const Sha256 = std.crypto.hash.sha2.Sha256;
const Md5 = std.crypto.hash.Md5;

/// stderr, as std.debug.print, but not in the unit tests, whose runner
/// shows a test's stderr as a failed command's.
fn print(comptime fmt: []const u8, args: anytype) void {
    if (builtin.is_test) return;
    std.debug.print(fmt, args);
}

/// One url, and how many tries it gets.
pub const Source = struct {
    url: []const u8,
    tries: usize = 3,
};

pub const Options = struct {
    /// What to run again after downloading the file by hand (the proxy
    /// message), e.g. "zig build fetch".
    command: []const u8,
    /// A TLS handshake that failed ends that source's tries.
    tls_final: bool = false,
    /// Each try in this process, not a child (the unit tests: their
    /// runner has no `child`).
    in_process: bool = false,
};

/// The program's hidden first argument for one download try (`child`).
pub const get_flag = "--get";

/// `args` (the program's, args[0] its name) as one try's child: its exit
/// code, else null for any other call. A program that downloads calls it
/// first in main.
pub fn child(arena: std.mem.Allocator, io: Io, environ_map: *std.process.Environ.Map, args: []const [:0]const u8) ?u8 {
    if (args.len != 4 or !std.mem.eql(u8, args[1], get_flag)) return null;
    return exitCode(tryOnce(arena, io, environ_map, args[2], args[3]));
}

/// The sources in turn (see the file's header) until one gives the whole
/// file `dest` (a path); false, with the reasons on stderr, when none
/// does.
pub fn download(arena: std.mem.Allocator, io: Io, environ_map: *std.process.Environ.Map, dest: []const u8, sources: []const Source, o: Options) !bool {
    // which proxy variables are set, as std.http reads them; each try
    // makes its own client (tryOnce)
    var probe: std.http.Client = .{ .allocator = arena, .io = io };
    defer probe.deinit();
    try probe.initDefaultProxies(arena, environ_map);
    const https_proxy = probe.https_proxy != null;
    var refused = false;

    const self = if (o.in_process) "" else try std.process.executablePathAlloc(io, arena);
    const part = try std.fmt.allocPrint(arena, "{s}.part", .{dest});
    const cwd = Io.Dir.cwd();
    defer cwd.deleteFile(io, part) catch {};
    for (sources) |s| {
        // b16, B16-D67: an https url that would go through a proxy
        switch (proxyRoute(environ_map, s.url)) {
            .direct, .no_proxy => {},
            .https_proxy => |name| if (https_proxy) {
                if (!refused) print(
                    \\error: {s} is set: {s} would go through that proxy, and Zig's HTTP
                    \\  client cannot tunnel https through a proxy yet (b16, B16-D67).
                    \\  For `{s}`, either unset it (every one of https_proxy, HTTPS_PROXY,
                    \\  all_proxy, ALL_PROXY that is set), or add the host to no_proxy if it is reachable
                    \\  directly, or download the file yourself (curl, a browser) to
                    \\    {s}
                    \\  and run `{s}` again: it checks the file's sha256 and goes on.
                    \\
                , .{ name, s.url, o.command, dest, o.command }) else print("error: {s} would go through {s}'s proxy too: skipped (B16-D67)\n", .{ s.url, name });
                refused = true;
                continue;
            },
        }
        var attempt: usize = 1;
        while (attempt <= s.tries) : (attempt += 1) {
            print("Downloading {s} (try {d})\n", .{ s.url, attempt });
            const outcome = if (o.in_process) tryOnce(arena, io, environ_map, s.url, part) else tryInChild(io, self, s.url, part);
            switch (next(outcome, o.tls_final)) {
                .done => {
                    try cwd.rename(part, cwd, dest, io);
                    return true;
                },
                .next_source => {
                    cwd.deleteFile(io, part) catch {};
                    break;
                },
                .again => {},
            }
            cwd.deleteFile(io, part) catch {};
            if (attempt < s.tries) io.sleep(.fromSeconds(@intCast(pauseSeconds(attempt))), .awake) catch {};
        }
    }
    return false;
}

/// The pause after failed try `attempt` (from 1): 2, 4, 6 s, then 6 s.
/// The product is an i64's: `@min(attempt, 3)` alone is a u2, in which
/// 2 * 2 overflowed, so a third try ended in a panic, not in the tries'
/// reasons (the just-works lane's win-arm64 fetch test, 2027-01-01).
fn pauseSeconds(attempt: usize) i64 {
    return 2 * @as(i64, @min(attempt, 3));
}

/// An https url's http twin (the same file over http, for a file whose
/// checksum, not its transport, proves it: mirror.zig); null for any
/// other url.
pub fn httpFallback(arena: std.mem.Allocator, url: []const u8) !?[]const u8 {
    if (!std.mem.startsWith(u8, url, "https://")) return null;
    return try std.fmt.allocPrint(arena, "http://{s}", .{url["https://".len..]});
}

/// One try's result: the file is complete (200), the server answered 4xx
/// (no retry helps), the TLS handshake failed, another failure (try
/// again), or the child ended any other way (a panic).
pub const Outcome = enum { ok, client_error, tls_failed, again, crashed };

const Step = enum { done, next_source, again };

/// What `download` does after a try.
fn next(outcome: Outcome, tls_final: bool) Step {
    return switch (outcome) {
        .ok => .done,
        .client_error => .next_source,
        .tls_failed => if (tls_final) .next_source else .again,
        .again, .crashed => .again,
    };
}

/// The child's exit codes, one per Outcome but `crashed`: codes no other
/// way of ending gives (a crash exits 3 on Windows, std's abort, or ends
/// by a signal elsewhere; an error out of main exits 1).
const exit_ok = 0;
const exit_client_error = 10;
const exit_again = 11;
const exit_tls_failed = 12;

fn exitCode(outcome: Outcome) u8 {
    return switch (outcome) {
        .ok => exit_ok,
        .client_error => exit_client_error,
        .tls_failed => exit_tls_failed,
        .again, .crashed => exit_again,
    };
}

/// What a child's end means for `download`.
fn outcomeOf(term: std.process.Child.Term) Outcome {
    return switch (term) {
        .exited => |code| switch (code) {
            exit_ok => .ok,
            exit_client_error => .client_error,
            exit_again => .again,
            exit_tls_failed => .tls_failed,
            else => .crashed,
        },
        else => .crashed,
    };
}

/// One try of `url` into `part` in a child process (`self --get url
/// part`, which runs `child`).
fn tryInChild(io: Io, self: []const u8, url: []const u8, part: []const u8) Outcome {
    var term: std.process.Child.Term = .{ .exited = exit_again };
    if (std.process.spawn(io, .{ .argv = &.{ self, get_flag, url, part } })) |c| {
        var ch = c;
        term = ch.wait(io) catch |err| blk: {
            print("  failed: {t}\n", .{err});
            break :blk .{ .exited = exit_again };
        };
    } else |err| print("  failed: cannot start {s}: {t}\n", .{ self, err });
    const outcome = outcomeOf(term);
    // a panic (its message above), or an error out of the child's main
    if (outcome == .crashed) print("  failed: the try ended abnormally ({any})\n", .{term});
    return outcome;
}

/// One try of `url` into `part` (a path): the client as the file's header
/// says, its answer on stderr.
fn tryOnce(arena: std.mem.Allocator, io: Io, environ_map: *std.process.Environ.Map, url: []const u8, part: []const u8) Outcome {
    var client: std.http.Client = .{ .allocator = arena, .io = io };
    defer client.deinit();
    client.initDefaultProxies(arena, environ_map) catch |err| {
        print("  failed: the proxy variables: {t}\n", .{err});
        return .again;
    };
    {
        // The system's roots (what the client would scan itself), then
        // the file's; client.now set marks the bundle as loaded.
        const now = Io.Clock.real.now(io);
        client.ca_bundle.rescan(arena, io, now) catch |err|
            print("warning: the system's certificates: {t}\n", .{err});
        if (environ_map.get("SSL_CERT_FILE")) |extra| if (extra.len > 0) {
            client.ca_bundle.addCertsFromFilePath(arena, io, now, Io.Dir.cwd(), extra) catch |err|
                print("warning: SSL_CERT_FILE={s}: {t}\n", .{ extra, err });
        };
        client.now = now;
    }
    // the url's route (proxyRoute): `download` has refused an https url
    // through a proxy already
    if (proxyRoute(environ_map, url) == .no_proxy) {
        client.http_proxy = null;
        client.https_proxy = null;
    }
    const status = get(&client, io, url, part) catch |err| {
        print("  failed: {t}\n", .{err});
        return if (err == error.TlsInitializationFailed) .tls_failed else .again;
    };
    if (status == .ok) return .ok;
    print("  {d} {s}\n", .{ @backingInt(status), status.phrase() orelse "" });
    return if (@backingInt(status) >= 400 and @backingInt(status) < 500) .client_error else .again;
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

/// How `url` is fetched (b16, B16-D67): `.https_proxy` names the variable
/// that gives an https url its proxy, as std.http's initDefaultProxies
/// reads them (the first set and non-empty of https_proxy, HTTPS_PROXY,
/// all_proxy, ALL_PROXY; http_proxy, HTTP_PROXY, all_proxy, ALL_PROXY for
/// http); `.no_proxy` a proxy variable is set but no_proxy (else NO_PROXY)
/// covers the host; `.direct` otherwise, plain http through its proxy
/// included, and a url that does not parse (the client reports it).
pub const Route = union(enum) { direct, no_proxy, https_proxy: []const u8 };

pub fn proxyRoute(environ_map: *const std.process.Environ.Map, url: []const u8) Route {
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

pub const Digests = struct {
    /// lower-case hex
    sha256: [2 * Sha256.digest_length]u8,
    md5: [2 * Md5.digest_length]u8,
    size: u64,
};

/// A file's sha256 and md5, and its size.
pub fn digests(io: Io, dir: Io.Dir, name: []const u8) !Digests {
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
    return .{ .sha256 = std.fmt.bytesToHex(sd, .lower), .md5 = std.fmt.bytesToHex(md, .lower), .size = size };
}

/// Whether `d` is the recorded checksum: the sha256 when one is recorded,
/// else the md5, else any (case aside).
pub fn matches(d: *const Digests, sha256: []const u8, md5: []const u8) bool {
    if (sha256.len > 0) return std.ascii.eqlIgnoreCase(sha256, &d.sha256);
    if (md5.len > 0) return std.ascii.eqlIgnoreCase(md5, &d.md5);
    return true;
}

const testing = std.testing;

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

test "outcomeOf: the child's codes, exitCode's inverse; any other end, a crash, is a try that failed (b20-core B20-D5)" {
    for ([_]Outcome{ .ok, .client_error, .tls_failed, .again }) |o|
        try testing.expectEqual(o, outcomeOf(.{ .exited = exitCode(o) }));
    try testing.expectEqual(Outcome.again, outcomeOf(.{ .exited = exitCode(.crashed) }));
    // Windows' abort (a panic), a signal elsewhere, an error return of main
    for ([_]std.process.Child.Term{ .{ .exited = 3 }, .{ .exited = 1 } }) |t|
        try testing.expectEqual(Outcome.crashed, outcomeOf(t));
    if (builtin.os.tag != .windows) try testing.expectEqual(Outcome.crashed, outcomeOf(.{ .signal = .ABRT }));
}

test "next: 200 done; 4xx next source; a failed TLS handshake next source only when final; the rest again" {
    try testing.expectEqual(Step.done, next(.ok, false));
    try testing.expectEqual(Step.next_source, next(.client_error, false));
    try testing.expectEqual(Step.again, next(.tls_failed, false));
    try testing.expectEqual(Step.next_source, next(.tls_failed, true));
    try testing.expectEqual(Step.again, next(.again, true));
    try testing.expectEqual(Step.again, next(.crashed, true));
}

test pauseSeconds {
    try testing.expectEqual(@as(i64, 2), pauseSeconds(1));
    try testing.expectEqual(@as(i64, 4), pauseSeconds(2));
    try testing.expectEqual(@as(i64, 6), pauseSeconds(3));
    try testing.expectEqual(@as(i64, 6), pauseSeconds(4));
    try testing.expectEqual(@as(i64, 6), pauseSeconds(1000));
}

test "child: only `<prog> --get <url> <part>`" {
    var env: std.process.Environ.Map = .init(testing.allocator);
    defer env.deinit();
    try testing.expectEqual(@as(?u8, null), child(testing.allocator, testing.io, &env, &.{ "fetch", "a", "b", "c" }));
    try testing.expectEqual(@as(?u8, null), child(testing.allocator, testing.io, &env, &.{ "fetch", get_flag, "u" }));
}

test "httpFallback: https only" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    try testing.expectEqualStrings("http://ftp.gnu.org/gnu/make/make-4.4.1.tar.gz", (try httpFallback(arena.allocator(), "https://ftp.gnu.org/gnu/make/make-4.4.1.tar.gz")).?);
    try testing.expect(try httpFallback(arena.allocator(), "http://x.org/a") == null);
    try testing.expect(try httpFallback(arena.allocator(), "ftp://x.org/a") == null);
}

test "digests and matches: sha256 first, else md5, else any" {
    const io = testing.io;
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    try tmp.dir.writeFile(io, .{ .sub_path = "abc", .data = "abc" });
    const d = try digests(io, tmp.dir, "abc");
    const sha = "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad";
    const md5 = "900150983cd24fb0d6963f7d28e17f72";
    try testing.expectEqualStrings(sha, &d.sha256);
    try testing.expectEqualStrings(md5, &d.md5);
    try testing.expectEqual(@as(u64, 3), d.size);
    try testing.expect(matches(&d, "BA7816BF8F01CFEA414140DE5DAE2223B00361A396177A9CB410FF61F20015AD", ""));
    try testing.expect(!matches(&d, "00", md5));
    try testing.expect(matches(&d, "", md5));
    try testing.expect(!matches(&d, "", "00"));
    try testing.expect(matches(&d, "", ""));
}

/// A local http server for the tests, on 127.0.0.1: /ok answers 200
/// "hello", /missing 404, /error 500, /flaky 500 the first time and 200
/// after, /stop 200 and ends it. It keeps each path it was asked for.
const TestServer = struct {
    server: std.Io.net.Server,
    port: u16,
    seen: std.ArrayList([]const u8) = .empty,
    flaky: usize = 0,
    thread: std.Thread = undefined,

    fn start(s: *TestServer) !void {
        const addr: std.Io.net.IpAddress = .{ .ip4 = .loopback(0) };
        s.* = .{ .server = try addr.listen(testing.io, .{}), .port = 0 };
        s.port = s.server.socket.address.getPort();
        s.thread = try std.Thread.spawn(.{}, run, .{s});
    }

    fn stop(s: *TestServer) !void {
        var arena: std.heap.ArenaAllocator = .init(testing.allocator);
        defer arena.deinit();
        var client: std.http.Client = .{ .allocator = arena.allocator(), .io = testing.io };
        defer client.deinit();
        _ = try client.fetch(.{ .location = .{ .url = try std.fmt.allocPrint(arena.allocator(), "http://127.0.0.1:{d}/stop", .{s.port}) } });
        s.thread.join();
        s.server.deinit(testing.io);
    }

    fn deinit(s: *TestServer) void {
        for (s.seen.items) |p| testing.allocator.free(p);
        s.seen.deinit(testing.allocator);
    }

    fn run(s: *TestServer) void {
        while (true) {
            const stream = s.server.accept(testing.io) catch return;
            defer stream.close(testing.io);
            var in_buf: [4096]u8 = undefined;
            var out_buf: [4096]u8 = undefined;
            var in = stream.reader(testing.io, &in_buf);
            var out = stream.writer(testing.io, &out_buf);
            var http: std.http.Server = .init(&in.interface, &out.interface);
            var req = http.receiveHead() catch continue;
            const target = req.head.target;
            s.seen.append(testing.allocator, testing.allocator.dupe(u8, target) catch return) catch return;
            const status: std.http.Status = if (std.mem.eql(u8, target, "/ok") or std.mem.eql(u8, target, "/stop"))
                .ok
            else if (std.mem.eql(u8, target, "/missing"))
                .not_found
            else if (std.mem.eql(u8, target, "/flaky")) flaky: {
                s.flaky += 1;
                break :flaky if (s.flaky == 1) .internal_server_error else .ok;
            } else .internal_server_error;
            req.respond(if (status == .ok) "hello" else "no", .{ .status = status, .keep_alive = false }) catch {};
            if (std.mem.eql(u8, target, "/stop")) return;
        }
    }

    fn url(s: *TestServer, arena: std.mem.Allocator, path: []const u8) ![]const u8 {
        return std.fmt.allocPrint(arena, "http://127.0.0.1:{d}{s}", .{ s.port, path });
    }
};

test "download: 200 renamed into place; a 4xx not retried, next source; a 5xx retried; none: false, no file left; an https url through a proxy not fetched" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const ar = arena.allocator();
    const io = testing.io;
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const root = try tmp.dir.realPathFileAlloc(io, ".", ar);
    const dest = try std.fmt.allocPrint(ar, "{s}/f.tar.gz", .{root});
    var env: std.process.Environ.Map = .init(ar);
    const o: Options = .{ .command = "test", .in_process = true };
    var s: TestServer = undefined;
    try s.start();
    defer s.deinit();
    var stopped = false;
    defer if (!stopped) s.stop() catch {};

    // the 404 once, then the next source
    try testing.expect(try download(ar, io, &env, dest, &.{ .{ .url = try s.url(ar, "/missing") }, .{ .url = try s.url(ar, "/ok") } }, o));
    try testing.expectEqualStrings("hello", try tmp.dir.readFileAlloc(io, "f.tar.gz", ar, .limited(100)));
    try testing.expectError(error.FileNotFound, tmp.dir.access(io, "f.tar.gz.part", .{}));
    try tmp.dir.deleteFile(io, "f.tar.gz");

    // a 500, then 200 on the second try
    try testing.expect(try download(ar, io, &env, dest, &.{.{ .url = try s.url(ar, "/flaky") }}, o));
    try testing.expectEqualStrings("hello", try tmp.dir.readFileAlloc(io, "f.tar.gz", ar, .limited(100)));
    try tmp.dir.deleteFile(io, "f.tar.gz");

    // every try fails: false, neither the file nor its .part
    try testing.expect(!try download(ar, io, &env, dest, &.{.{ .url = try s.url(ar, "/error"), .tries = 2 }}, o));
    try testing.expectError(error.FileNotFound, tmp.dir.access(io, "f.tar.gz", .{}));
    try testing.expectError(error.FileNotFound, tmp.dir.access(io, "f.tar.gz.part", .{}));

    // an https proxy: the https source is skipped with no connection, the
    // plain http one fetched directly (no http proxy is set)
    try env.put("HTTPS_PROXY", "http://127.0.0.1:1");
    const https = try std.fmt.allocPrint(ar, "https://127.0.0.1:{d}/ok", .{s.port});
    try testing.expect(try download(ar, io, &env, dest, &.{ .{ .url = https }, .{ .url = try s.url(ar, "/ok") } }, o));

    stopped = true;
    try s.stop();
    const want = [_][]const u8{ "/missing", "/ok", "/flaky", "/flaky", "/error", "/error", "/ok", "/stop" };
    try testing.expectEqual(want.len, s.seen.items.len);
    for (want, s.seen.items) |w, p| try testing.expectEqualStrings(w, p);
}
