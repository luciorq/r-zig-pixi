//! rzig as `curl` (no-downloads ND-D10): while R CMD INSTALL installs a
//! package (R_PACKAGE_NAME set, also in what its configure runs), a URL
//! that starts with a line of R_HOME/etc/r-zig-downloads.txt
//! (zigbuild/tools/downloads.zig's `prebuilt`) is refused, exit status
//! 1, with download.file()'s message (patch 0029) and the same escape,
//! R_ZIG_ALLOW_DOWNLOADS (not empty). Every other call runs the next curl
//! on PATH with the same arguments.
//!
//! macOS packages fetch an autobrew script and its bottles with the
//! shell's curl when pkg-config finds nothing (about 37 of CRAN's, the
//! just-works inventory of 2026-12-19), and RQuantLib a bundle from
//! autobrew's bundler releases; download.file()'s refusal does not see
//! a shell command. curl is the program they run. There is no wget: no
//! inventoried package fetches a prebuilt library with wget, and a
//! `wget` here would answer `command -v wget` on a host that has none
//! (sd2R's configure picks its downloader that way).
//!
//! linux and macOS only: build.zig installs it as R_HOME/bin/toolchain/
//! rcmd/curl (zigbuild/toolchain/kit.tsv), the directory
//! etc/Rcmd_environ puts first on R CMD's PATH and no plain R session
//! sees (wave 18 decision D2 b). The curl it runs is the first one on
//! PATH outside every bin/toolchain/rcmd directory (this R's, and that of
//! the env R_ZIG_TOOLCHAIN_ENV names), so two rzigs never run each
//! other; with none, exit status 127, as the shell's for a missing
//! command. Windows has no rcmd/ directory and no rzig as curl (its
//! packages fetch bundles through tools/winlibs.R, download.file()).
const std = @import("std");
const builtin = @import("builtin");
const mem = std.mem;
const Io = std.Io;
const Allocator = mem.Allocator;
const stdio = @import("stdio.zig");

/// The PATH directory whose curl is never run: R CMD's own tools
/// (build.zig's rcmd_tools_dir), this R's or another one's.
const rcmd_tools_dir = "/bin/toolchain/rcmd";

/// main's dispatch calls it for argv[0] `curl`, on linux and macOS.
pub fn run(io: Io, arena: Allocator, env: *const std.process.Environ.Map, args: []const []const u8) !u8 {
    if (builtin.os.tag == .windows) @compileError("rzig as curl is linux and macOS only");
    const pkg = env.get("R_PACKAGE_NAME") orelse "";
    const allow = env.get("R_ZIG_ALLOW_DOWNLOADS") orelse "";
    if (pkg.len > 0 and allow.len == 0) {
        if (try prefixes(io, arena, env)) |text| {
            if (refused(text, args)) |url| {
                const msg = try std.fmt.allocPrint(arena, "r-zig: package '{s}' wants a prebuilt library ({s}); r-zig gives packages zig-* libraries and downloads no prebuilt ones (R_ZIG_ALLOW_DOWNLOADS=1 allows it)\n", .{ pkg, url });
                stdio.writeAll(io, .stderr(), msg) catch {};
                return 1;
            }
        }
    }
    const real = try next(io, arena, env.get("PATH") orelse "") orelse {
        stdio.writeAll(io, .stderr(), "curl: not found: r-zig's curl runs the next curl on PATH outside bin/toolchain/rcmd, and there is none\n") catch {};
        return 127;
    };
    const argv = try arena.alloc([]const u8, args.len + 1);
    argv[0] = real;
    @memcpy(argv[1..], args);
    const err = std.process.replace(io, .{ .argv = argv, .environ_map = env });
    const msg = try std.fmt.allocPrint(arena, "curl: cannot run {s}: {t}\n", .{ real, err });
    stdio.writeAll(io, .stderr(), msg) catch {};
    return 126;
}

/// etc/r-zig-downloads.txt of R_HOME (R CMD sets it), else of the R this
/// rzig is in (R_HOME/bin/toolchain/rcmd/curl); null when neither has
/// the file (then nothing is refused, as download.file() does).
fn prefixes(io: Io, arena: Allocator, env: *const std.process.Environ.Map) !?[]const u8 {
    var homes: [2]?[]const u8 = .{ env.get("R_HOME"), null };
    if (std.process.executablePathAlloc(io, arena)) |self| {
        var d: ?[]const u8 = self;
        for (0..4) |_| d = if (d) |x| std.fs.path.dirname(x) else null;
        homes[1] = d;
    } else |_| {}
    for (homes) |h| {
        const home = h orelse continue;
        if (home.len == 0) continue;
        const f = try std.fs.path.join(arena, &.{ home, "etc", "r-zig-downloads.txt" });
        return Io.Dir.cwd().readFileAlloc(io, f, arena, .limited(1 << 20)) catch continue;
    }
    return null;
}

/// The first argument that starts with one of `text`'s prefixes (one a
/// line; empty lines and `#` comments skipped, as download.file()'s
/// check), where curl takes a URL: an operand, or --url's value
/// (`--url=<url>` too).
pub fn refused(text: []const u8, args: []const []const u8) ?[]const u8 {
    for (args) |a0| {
        const a = if (mem.startsWith(u8, a0, "--url=")) a0["--url=".len..] else a0;
        var lines = mem.splitScalar(u8, text, '\n');
        while (lines.next()) |l0| {
            const l = mem.trimEnd(u8, l0, "\r");
            if (l.len == 0 or l[0] == '#') continue;
            if (mem.startsWith(u8, a, l)) return a;
        }
    }
    return null;
}

/// Whether a PATH entry is R CMD's own tools (rcmd_tools_dir at its end,
/// a trailing `/` aside).
pub fn isRcmdTools(entry: []const u8) bool {
    return mem.endsWith(u8, mem.trimEnd(u8, entry, "/"), rcmd_tools_dir);
}

/// The first curl on `path` outside every rcmd_tools_dir, an executable
/// file; an empty entry is the current directory.
fn next(io: Io, arena: Allocator, path: []const u8) !?[]const u8 {
    var it = mem.splitScalar(u8, path, ':');
    while (it.next()) |e| {
        const dir = if (e.len == 0) "." else e;
        if (isRcmdTools(dir)) continue;
        const cand = try std.fs.path.join(arena, &.{ dir, "curl" });
        const st = Io.Dir.cwd().statFile(io, cand, .{}) catch continue;
        if (st.kind != .file) continue;
        Io.Dir.cwd().access(io, cand, .{ .execute = true }) catch continue;
        return cand;
    }
    return null;
}

const testing = std.testing;

test "refused: an operand or --url's value that starts with a listed prefix" {
    const text = "# r-zig: these are refused\nhttps://autobrew.github.io/\r\n\nhttps://github.com/autobrew/bundler/releases/download/\n";
    try testing.expectEqualStrings("https://autobrew.github.io/scripts/jq", refused(text, &.{ "-sfL", "https://autobrew.github.io/scripts/jq" }).?);
    try testing.expectEqualStrings("https://github.com/autobrew/bundler/releases/download/quantlib-1.31.1/q.tar.xz", refused(text, &.{ "-L", "--url=https://github.com/autobrew/bundler/releases/download/quantlib-1.31.1/q.tar.xz", "-o", "q.tar.xz" }).?);
    try testing.expectEqual(null, refused(text, &.{ "-sfL", "https://cloud.r-project.org/src/contrib/PACKAGES" }));
    // a prefix is a prefix: the host alone is not refused, nor a comment
    try testing.expectEqual(null, refused(text, &.{"https://github.com/autobrew/other"}));
    try testing.expectEqual(null, refused(text, &.{"# r-zig: these are refused, and more"}));
    try testing.expectEqual(null, refused("", &.{"https://autobrew.github.io/scripts/jq"}));
}

test "isRcmdTools: R's and another env's rcmd directory, not their neighbours" {
    try testing.expect(isRcmdTools("/env/lib/R/bin/toolchain/rcmd"));
    try testing.expect(isRcmdTools("/other/lib/R/bin/toolchain/rcmd/"));
    try testing.expect(!isRcmdTools("/env/lib/R/bin/toolchain/usr/bin"));
    try testing.expect(!isRcmdTools("/usr/bin"));
    try testing.expect(!isRcmdTools("/x/rcmd"));
}
