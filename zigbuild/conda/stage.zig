//! conda-stage: what `zig build conda` runs, the conda recipe's one script
//! line (recipe/recipe.yaml, the staging output r-zig-build). rattler-build
//! starts it in its work dir with the host prefix as PREFIX and the build
//! env as BUILD_PREFIX; it builds everything the packages are cut from
//! (the base, the add-ons, the groups, the recommended packages and, on
//! linux-64, r-zig-cross-emscripten-wasm32), in order:
//!   1. R's source: the recipe's R-src becomes build/R-<version>, marked
//!      pristine (an empty patch stamp, rsource.zig), and `zig build fetch`
//!      applies zigbuild/patches/ to it;
//!   2. R itself, `zig build` into PREFIX: the one R of the platform,
//!      whose files the recipe cuts into r-zig-base and the add-ons
//!      (zigbuild/addons.tsv); then the toolchain build's -Dbase records
//!      and the linked zig-libs records for the packages' info/licenses
//!      (licenses/zig-libs, which must name every archive R links);
//!   2b. on linux-64, each cross R (S11-D14, S11-D21): `zig build cross-r`
//!      for each cross subdir build.zig names after the R version, into
//!      PREFIX beside R (lib/R-<subdir>, bin/R-<subdir>), R just built as
//!      its host; r-zig-cross-<subdir>'s files;
//!   3. the toolchain build into PREFIX: usr/bin's make and zip from the
//!      recipe's make-src and zip-src, pkgconf from pkgconf-src (Windows
//!      usr/bin, unix rcmd/), on Windows also busybox-w32 (busybox-src);
//!   4. R's recommended packages, into PREFIX with the R just built;
//!   5. the licence texts the recipe's license_file globs read from the
//!      work dir: zig's (licenses/zig, from the build env's zig package)
//!      with PROVENANCE.txt, which names the zig that built R, and the
//!      recommended packages' (licenses/recommended).
//!
//!   conda-stage <zig> <build root> <R version> [<cross subdir>...]
//!   conda-stage <zig> <build root> <R version> --target=<subdir>
//!
//! The target mode (`zig build conda -Dconda-target=<subdir>`, the script
//! of recipe/emscripten-wasm32: S11-D23, r-zig-base for emscripten-wasm32)
//! builds R for a cross target into PREFIX instead: step 1, then
//! `zig build -Dtarget-platform=<subdir>` with the build env's linux-64
//! r-zig-base as its host R and the host prefix (the target's libraries)
//! as -Dtarget-prefix, its wasm-smoke under the build env's node, step 5's
//! zig texts, and the licence texts of the host prefix's packages and of
//! Emscripten (licenses/target, licenses/emscripten). Its TZDIR and PATH
//! are the build env's: the host prefix has no tzdata and only the
//! target's programs.
//!
//! <zig> is the zig that runs `zig build conda`; ZIG_BIN, when set, names
//! the zig that builds instead (upstream zig, scripts/conda-package.sh),
//! and PROVENANCE.txt records that one. Every `zig build` below is a child
//! process with one environment: the caller's, with TZ=UTC, TZDIR and
//! CONDA_PREFIX in the host prefix, SOURCE_DATE_EPOCH from
//! R_ZIG_SOURCE_DATE_EPOCH when that is set, zig's caches under build/zig-cache
//! keyed by the zig's sha256, no ZIG_LIBCXX (conda-forge zig's activation
//! sets it; R's links take zig's static libc++), and on unix a PATH of
//! the two prefixes, /usr/bin and /bin. std only.
const std = @import("std");
const builtin = @import("builtin");
const Io = std.Io;
const Dir = Io.Dir;
const mem = std.mem;
const path = std.fs.path;

const is_windows = builtin.os.tag == .windows;
const exe_ext = if (is_windows) ".exe" else "";

const Error = error{Stage} || mem.Allocator.Error;

fn fail(comptime fmt: []const u8, args: anytype) error{Stage} {
    std.debug.print("zig build conda: " ++ fmt ++ "\n", args);
    return error.Stage;
}

const Stage = struct {
    arena: mem.Allocator,
    io: Io,
    /// the environment of every child
    env: std.process.Environ.Map,
    /// the zig that builds: ZIG_BIN, else the one that started this
    zig: []const u8,
    /// whether ZIG_BIN named it
    zig_from_env: bool,
    /// the work dir, with `/` on every OS
    root: []const u8,
    prefix: []const u8,
    build_prefix: []const u8,
    r_version: []const u8,

    fn fmt(s: *const Stage, comptime f: []const u8, args: anytype) ![]u8 {
        return std.fmt.allocPrint(s.arena, f, args);
    }

    /// `argv` run with the stage's environment (or `env`); an error unless
    /// it exits 0.
    fn run(s: *Stage, argv_in: []const []const u8, env: ?*const std.process.Environ.Map) Error!void {
        const argv = try systemArgv(s.arena, argv_in, s.root);
        printCommand(argv);
        var child = std.process.spawn(s.io, .{ .argv = argv, .environ_map = env orelse &s.env }) catch |err|
            return fail("cannot run {s} ({t})", .{ argv[0], err });
        const term = child.wait(s.io) catch |err| return fail("waiting for {s}: {t}", .{ argv[0], err });
        if (!term.success()) return fail("{s} failed ({f})", .{ stepName(argv), fmtTerm(term) });
    }

    /// The standard output of `argv`, trimmed; an error unless it exits 0.
    fn capture(s: *Stage, argv: []const []const u8) Error![]const u8 {
        const r = std.process.run(s.arena, s.io, .{ .argv = argv, .environ_map = &s.env }) catch |err|
            return fail("cannot run {s} ({t})", .{ argv[0], err });
        if (!r.term.success()) return fail("{s} failed ({f})", .{ stepName(argv), fmtTerm(r.term) });
        return mem.trim(u8, r.stdout, " \r\n");
    }
};

/// A child `zig build` line with `--system <root>/zig-pkg` after `build`:
/// zig takes build.zig.zon's packages (zig-toolchain-core) from the
/// recipe's sha256-checked copy there and fetches nothing, so a package
/// the recipe does not give stops the build ("package not found") where
/// it would have gone to the network. Any other line is `argv`.
fn systemArgv(a: mem.Allocator, argv: []const []const u8, root: []const u8) ![]const []const u8 {
    if (argv.len < 2 or !mem.eql(u8, argv[1], "build")) return argv;
    const out = try a.alloc([]const u8, argv.len + 2);
    out[0] = argv[0];
    out[1] = "build";
    out[2] = "--system";
    out[3] = try std.fmt.allocPrint(a, "{s}/zig-pkg", .{root});
    @memcpy(out[4..], argv[2..]);
    return out;
}

fn printCommand(argv: []const []const u8) void {
    std.debug.print("+", .{});
    for (argv) |a| std.debug.print(" {s}", .{a});
    std.debug.print("\n", .{});
}

/// A short name of a `zig build` line for a failure message: its build
/// file's directory, or "zig build".
fn stepName(argv: []const []const u8) []const u8 {
    for (argv, 0..) |a, i| {
        if (mem.eql(u8, a, "--build-file") and i + 1 < argv.len)
            return path.basename(path.dirname(argv[i + 1]) orelse argv[i + 1]);
    }
    return if (argv.len > 1) argv[1] else argv[0];
}

const TermFmt = struct {
    term: std.process.Child.Term,
    pub fn format(self: TermFmt, w: *Io.Writer) Io.Writer.Error!void {
        switch (self.term) {
            .exited => |c| try w.print("exit status {d}", .{c}),
            .signal => |sig| try w.print("signal {d}", .{@backingInt(sig)}),
            .stopped => |sig| try w.print("stopped by signal {d}", .{@backingInt(sig)}),
            .unknown => |st| try w.print("status {d}", .{st}),
        }
    }
};

fn fmtTerm(term: std.process.Child.Term) TermFmt {
    return .{ .term = term };
}

pub fn main(init: std.process.Init) u8 {
    stage(init) catch |err| {
        if (err != error.Stage) std.debug.print("zig build conda: {t}\n", .{err});
        return 1;
    };
    return 0;
}

fn stage(init: std.process.Init) !void {
    const arena = init.arena.allocator();
    const io = init.io;
    const args = try init.minimal.args.toSlice(arena);
    if (args.len < 4) return fail("usage: conda-stage <zig> <build root> <R version> [<cross subdir>... | --target=<subdir>] (zig build conda runs it)", .{});
    const caller = init.environ_map;

    const prefix = nonEmpty(caller, "PREFIX") orelse
        return fail("PREFIX is not set: this is the conda recipe's script (rattler-build build --recipe recipe/recipe.yaml)", .{});
    const build_prefix = nonEmpty(caller, "BUILD_PREFIX") orelse
        return fail("BUILD_PREFIX is not set: this is the conda recipe's script (rattler-build build --recipe recipe/recipe.yaml)", .{});
    const r_version = args[3];
    // A staging output has no PKG_VERSION; the recipe passes R_VERSION.
    if (nonEmpty(caller, "R_VERSION") orelse nonEmpty(caller, "PKG_VERSION")) |v| {
        if (!mem.eql(u8, v, r_version))
            return fail("the recipe's R version {s} is not build.zig's {s}", .{ v, r_version });
    }

    var s: Stage = .{
        .arena = arena,
        .io = io,
        .env = try caller.clone(arena),
        .zig = args[1],
        .zig_from_env = false,
        .root = try slashes(arena, args[2]),
        .prefix = prefix,
        .build_prefix = build_prefix,
        .r_version = r_version,
    };
    std.process.setCurrentPath(io, s.root) catch |err| return fail("cannot enter {s} ({t})", .{ s.root, err });
    // zig's linker opens a few hundred of libR's objects at once (macOS'
    // default limit is 256); the children inherit the limit.
    std.process.raiseFileDescriptorLimit();

    try setEnvironment(&s);
    const version = try s.capture(&.{ s.zig, "version" });
    std.debug.print("r-zig: zig = {s} ({s})\n", .{ s.zig, version });

    // the target mode (recipe/emscripten-wasm32): R for a cross target
    if (args.len == 5 and mem.startsWith(u8, args[4], target_flag)) {
        const sub = args[4][target_flag.len..];
        try targetEnvironment(&s);
        try source(&s);
        try buildTargetR(&s, sub);
        try licences(&s, version);
        try targetLicences(&s);
        return;
    }
    for (args[4..]) |a| if (mem.startsWith(u8, a, "--")) return fail("conda-stage: {s}: {s} comes alone, after the R version", .{ a, target_flag });

    try source(&s);
    try buildR(&s);
    for (args[4..]) |sub| try buildCrossR(&s, sub);
    try buildToolchain(&s);
    try buildRecommended(&s);
    try licences(&s, version);
}

fn nonEmpty(env: *const std.process.Environ.Map, name: []const u8) ?[]const u8 {
    const v = env.get(name) orelse return null;
    return if (v.len == 0) null else v;
}

/// `p` with `/` for every `\` on Windows (the C:/... form zig, make and R
/// all take); `p` elsewhere.
fn slashes(arena: mem.Allocator, p: []const u8) ![]const u8 {
    if (!is_windows) return p;
    return mem.replaceOwned(u8, arena, p, "\\", "/");
}

/// The children's environment (the doc comment's list).
fn setEnvironment(s: *Stage) !void {
    const env = &s.env;
    // the build runner's progress pipe is not the children's
    _ = env.swapRemove("ZIG_PROGRESS");
    _ = env.swapRemove("ZIG_LIBCXX");
    try env.put("PIXI_PROJECT_ROOT", s.root);
    try env.put("R_VERSION", s.r_version);
    // R's internal tzcode reads the host prefix's tzdata; TZ fixed so the
    // documentation's times do not follow the build machine's zone
    try env.put("TZDIR", try s.fmt("{s}/share/zoneinfo", .{s.prefix}));
    try env.put("TZ", "UTC");
    try env.put("R_INSTALL_PREFIX", s.prefix);
    // the build files find headers, libraries and the Fortran runtime
    // through CONDA_PREFIX: the host prefix here
    try env.put("CONDA_PREFIX", s.prefix);
    try env.put("R_ZIG_LINKED_RECORDS_DIR", try s.fmt("{s}/licenses/zig-libs", .{s.root}));
    // The run's epoch (scripts/conda-package.sh), for the times R writes
    // into its library. Under its own name: rattler-build exports a
    // SOURCE_DATE_EPOCH of its own, the time it started, after the
    // recipe's secrets, so a secret of that name never reaches the script.
    if (nonEmpty(env, "R_ZIG_SOURCE_DATE_EPOCH")) |value| {
        const epoch = try s.arena.dupe(u8, value);
        _ = std.fmt.parseInt(u64, epoch, 10) catch return fail("R_ZIG_SOURCE_DATE_EPOCH={s} is not a number of seconds", .{epoch});
        try env.put("SOURCE_DATE_EPOCH", epoch);
    }
    if (nonEmpty(env, "R_ZIG_CRAN") == null) try env.put("R_ZIG_CRAN", "https://packagemanager.posit.co/cran/2026-12-16");

    if (!is_windows) {
        // Not the caller's PATH: the two prefixes and the system's base
        // directories, with zig-libs' bin (zig-xz's xz) after the host
        // prefix's.
        var p: std.ArrayList(u8) = .empty;
        try p.print(s.arena, "{s}/bin", .{s.prefix});
        if (try zigLibsBin(s)) |zl| try p.print(s.arena, ":{s}", .{zl});
        try p.print(s.arena, ":{s}/bin:/usr/bin:/bin", .{s.build_prefix});
        try env.put("PATH", p.items);
    }

    if (nonEmpty(env, "ZIG_BIN")) |value| {
        // a copy: the put below frees the map's own
        const zb = try s.arena.dupe(u8, value);
        var zig: []const u8 = zb;
        if (mem.findAny(u8, zb, "/\\") == null) {
            zig = try findOnPath(s, zb) orelse return fail("ZIG_BIN={s} names no program on PATH", .{zb});
        } else if (!path.isAbsolute(zb)) {
            zig = try path.resolve(s.arena, &.{ s.root, zb });
        }
        s.zig = try slashes(s.arena, zig);
        s.zig_from_env = true;
        try env.put("ZIG_BIN", s.zig);
    }

    // zig's caches in the work dir, one pair per zig binary
    const key = (try sha256File(s, s.zig))[0..16];
    try env.put("ZIG_GLOBAL_CACHE_DIR", try s.fmt("{s}/build/zig-cache/zig-{s}/global", .{ s.root, key }));
    try env.put("ZIG_LOCAL_CACHE_DIR", try s.fmt("{s}/build/zig-cache/zig-{s}/local", .{ s.root, key }));
    // build.zig.zon's packages (zig-toolchain-core) for a `zig build`
    // that a child starts itself: the recipe puts the release in the work
    // dir's zig-pkg/, where the root build found it. The stage's own
    // children also take `--system` there (systemArgv), which never
    // fetches.
    if (nonEmpty(env, "ZIG_LOCAL_PKG_DIR") == null)
        try env.put("ZIG_LOCAL_PKG_DIR", try s.fmt("{s}/zig-pkg", .{s.root}));
}

/// <host prefix>/zig-libs/<triple>/bin when it holds xz, the first by name.
fn zigLibsBin(s: *Stage) !?[]const u8 {
    const base = try s.fmt("{s}/zig-libs", .{s.prefix});
    var d = Dir.cwd().openDir(s.io, base, .{ .iterate = true }) catch return null;
    defer d.close(s.io);
    var names: std.ArrayList([]const u8) = .empty;
    var it = d.iterate();
    while (it.next(s.io) catch return null) |e| try names.append(s.arena, try s.arena.dupe(u8, e.name));
    mem.sort([]const u8, names.items, {}, lessThan);
    for (names.items) |n| {
        const bin = try s.fmt("{s}/{s}/bin", .{ base, n });
        Dir.cwd().access(s.io, try s.fmt("{s}/xz", .{bin}), .{}) catch continue;
        return bin;
    }
    return null;
}

fn lessThan(_: void, x: []const u8, y: []const u8) bool {
    return mem.lessThan(u8, x, y);
}

/// `name` in the caller's PATH (ZIG_BIN given as a bare name).
fn findOnPath(s: *Stage, name: []const u8) !?[]const u8 {
    const p = s.env.get("PATH") orelse return null;
    var it = mem.tokenizeScalar(u8, p, path.delimiter);
    while (it.next()) |dir| {
        for ([_][]const u8{ "", exe_ext }) |ext| {
            const cand = try s.fmt("{s}{c}{s}{s}", .{ dir, path.sep, name, ext });
            const st = Dir.cwd().statFile(s.io, cand, .{}) catch continue;
            if (st.kind == .file) return cand;
        }
    }
    return null;
}

fn sha256File(s: *Stage, file: []const u8) Error![]const u8 {
    const data = Dir.cwd().readFileAlloc(s.io, file, s.arena, .limited(1 << 30)) catch |err|
        return fail("cannot read {s} ({t})", .{ file, err });
    var sha: [32]u8 = undefined;
    std.crypto.hash.sha2.Sha256.hash(data, &sha, .{});
    return s.fmt("{x}", .{&sha});
}

/// Step 1: R-src, as rattler-build extracted it, becomes build/R-<version>
/// with an empty patch stamp, so `zig build fetch` applies the series to
/// it and downloads nothing.
fn source(s: *Stage) !void {
    const cwd = Dir.cwd();
    const tree = try s.fmt("build/R-{s}", .{s.r_version});
    if (cwd.access(s.io, "R-src", .{})) |_| {
        cwd.createDirPath(s.io, "build") catch |err| return fail("cannot create build/ ({t})", .{err});
        cwd.rename("R-src", cwd, tree, s.io) catch |err| return fail("cannot move R-src to {s} ({t})", .{ tree, err });
        cwd.writeFile(s.io, .{ .sub_path = try s.fmt("{s}/.r-zig-patches", .{tree}), .data = "" }) catch |err|
            return fail("cannot write {s}/.r-zig-patches ({t})", .{ tree, err });
    } else |_| {
        cwd.access(s.io, try s.fmt("{s}/VERSION", .{tree}), .{}) catch
            return fail("no R-src and no {s} in {s}: the recipe's R source (target_directory: R-src)", .{ tree, s.root });
    }
    try s.run(&.{ s.zig, "build", "fetch", "-Dfetch-only" }, null);
}

/// Step 2: R into the host prefix, then the records.
fn buildR(s: *Stage) !void {
    const dprefix = try s.fmt("-Dprefix={s}", .{s.prefix});
    // -Dprefix repeats --prefix, which zig 0.17's configure step does not see
    try s.run(&.{ s.zig, "build", "--prefix", s.prefix, dprefix }, null);

    const toolchain = try s.fmt("{s}/zigbuild/toolchain/build.zig", .{s.root});
    // Nothing for a prefix that is the env (its packages keep their own
    // records); the step that checks it is the env.
    try s.run(&.{ s.zig, "build", "--build-file", toolchain, "--prefix", s.prefix, dprefix, "-Dbase" }, null);
    // The zig-libs archives R's binaries link: SOURCES' linked: lines and
    // each package's licence texts, for the packages' info/licenses; it
    // takes build.zig's list out of the prefix.
    const records = s.env.get("R_ZIG_LINKED_RECORDS_DIR").?;
    try s.run(&.{ s.zig, "build", "--build-file", toolchain, "--prefix", records, dprefix, "-Dbase", "-Dlinked-records" }, null);
    try checkLinkedRecords(s, records);
}

/// The target mode's argument: `--target=<subdir>`
const target_flag = "--target=";

/// The target mode's environment: the build env's R is the host R, so its
/// tzdata (the host prefix holds the target's libraries, no tzdata), and
/// PATH without the host prefix's bin (the target's programs)
fn targetEnvironment(s: *Stage) !void {
    try s.env.put("TZDIR", try s.fmt("{s}/share/zoneinfo", .{s.build_prefix}));
    if (!is_windows) try s.env.put("PATH", try s.fmt("{s}/bin:/usr/bin:/bin", .{s.build_prefix}));
}

/// The target mode's build: R for conda subdir `sub` into the host prefix,
/// with the build env's r-zig-base (linux-64) as its host R and the host
/// prefix's libraries (the target's) as -Dtarget-prefix (S11-D23 a:
/// r-zig-base for emscripten-wasm32, recipe/emscripten-wasm32), then its
/// smoke test under the build env's node
fn buildTargetR(s: *Stage, sub: []const u8) !void {
    const args = [_][]const u8{
        try s.fmt("-Dtarget-platform={s}", .{sub}),
        try s.fmt("-Dhost-r={s}/lib/R", .{s.build_prefix}),
        try s.fmt("-Dtarget-prefix={s}", .{s.prefix}),
        try s.fmt("-Dprefix={s}", .{s.prefix}),
    };
    try s.run(&.{ s.zig, "build", "--prefix", s.prefix, args[0], args[1], args[2], args[3] }, null);
    try s.run(&.{ s.zig, "build", "--prefix", s.prefix, args[0], args[1], args[2], args[3], "wasm-smoke" }, null);
}

/// The target mode's licence texts: each host prefix package's (the
/// target's libraries, which R.wasm links statically) into
/// licenses/target/<name>, and Emscripten's (its libc, libc++ and
/// runtime, linked into R.wasm and R.js) into licenses/emscripten, from
/// their packages in the package cache (conda-meta's
/// extracted_package_dir)
fn targetLicences(s: *Stage) !void {
    const Want = struct { prefix: []const u8, name: ?[]const u8, into: []const u8 };
    for ([_]Want{
        .{ .prefix = s.prefix, .name = null, .into = "licenses/target" },
        .{ .prefix = s.build_prefix, .name = "emscripten-core", .into = "licenses/emscripten" },
    }) |w| {
        const meta = try s.fmt("{s}/conda-meta", .{w.prefix});
        var d = Dir.cwd().openDir(s.io, meta, .{ .iterate = true }) catch |err| return fail("cannot open {s} ({t})", .{ meta, err });
        defer d.close(s.io);
        var found = false;
        var it = d.iterate();
        while (it.next(s.io) catch |err| return fail("cannot read {s} ({t})", .{ meta, err })) |e| {
            if (!mem.endsWith(u8, e.name, ".json")) continue;
            const text = d.readFileAlloc(s.io, e.name, s.arena, .limited(64 << 20)) catch |err|
                return fail("cannot read {s}/{s} ({t})", .{ meta, e.name, err });
            const Record = struct { name: []const u8 = "", extracted_package_dir: []const u8 = "" };
            const rec = std.json.parseFromSliceLeaky(Record, s.arena, text, .{ .ignore_unknown_fields = true }) catch |err|
                return fail("{s}/{s} is not a conda-meta record ({t})", .{ meta, e.name, err });
            if (w.name) |n| if (!mem.eql(u8, rec.name, n)) continue;
            if (rec.extracted_package_dir.len == 0) return fail("{s}/{s} names no extracted_package_dir", .{ meta, e.name });
            const texts = try s.fmt("{s}/info/licenses", .{rec.extracted_package_dir});
            Dir.cwd().access(s.io, texts, .{}) catch continue;
            const to = if (w.name == null) try s.fmt("{s}/{s}", .{ w.into, rec.name }) else w.into;
            Dir.cwd().createDirPath(s.io, to) catch |err| return fail("cannot create {s} ({t})", .{ to, err });
            copyTree(s, texts, to) catch |err| return fail("cannot copy {s} ({t})", .{ texts, err });
            found = true;
        }
        if (!found) return fail("no licence texts in {s}'s packages (info/licenses)", .{w.prefix});
    }
}

/// Step 2b: the cross R for conda subdir `sub`, the R of step 2 its host
/// (-Dhost-r), beside that R in the host prefix
fn buildCrossR(s: *Stage, sub: []const u8) !void {
    try s.run(&.{
        s.zig,                                      "build",                                      "cross-r",
        try s.fmt("-Dtarget-platform={s}", .{sub}), try s.fmt("-Dhost-r={s}/lib/R", .{s.prefix}), "--prefix",
        s.prefix,                                   try s.fmt("-Dprefix={s}", .{s.prefix}),
    }, null);
}

fn checkLinkedRecords(s: *Stage, records: []const u8) !void {
    const cwd = Dir.cwd();
    const sources = cwd.readFileAlloc(s.io, try s.fmt("{s}/SOURCES", .{records}), s.arena, .limited(16 << 20)) catch "";
    var linked = false;
    var lines = mem.splitScalar(u8, sources, '\n');
    while (lines.next()) |raw| {
        const line = mem.trimEnd(u8, raw, "\r");
        if (mem.startsWith(u8, line, "linked: ")) linked = true;
        if (!mem.startsWith(u8, line, "package: ")) continue;
        const pkg = line["package: ".len..];
        if (!try hasFile(s, try s.fmt("{s}/{s}", .{ records, pkg })))
            return fail("licenses/zig-libs/{s}/ has no licence text", .{pkg});
    }
    if (!linked) return fail("licenses/zig-libs/SOURCES has no linked: line (the toolchain build's -Dlinked-records)", .{});
    for ([_][]const u8{ "share/licenses/zig-libs.linked", "Library/share/licenses/zig-libs.linked" }) |m| {
        cwd.access(s.io, try s.fmt("{s}/{s}", .{ s.prefix, m }), .{}) catch continue;
        return fail("R's build's list {s} is still in the env (it must not ship)", .{m});
    }
}

/// Whether `dir` holds a file at any depth.
fn hasFile(s: *Stage, dir: []const u8) !bool {
    var d = Dir.cwd().openDir(s.io, dir, .{ .iterate = true }) catch return false;
    defer d.close(s.io);
    var w = try d.walk(s.arena);
    defer w.deinit();
    while (w.next(s.io) catch return false) |e| {
        if (e.kind == .file) return true;
    }
    return false;
}

/// Step 3: the toolchain build into the env. Conda's own packages provide
/// the groups' other files, so it installs only what it builds from the
/// recipe's sources.
fn buildToolchain(s: *Stage) !void {
    var argv: std.ArrayList([]const u8) = .empty;
    try argv.appendSlice(s.arena, &.{
        s.zig,                                                    "build",    "--build-file",
        try s.fmt("{s}/zigbuild/toolchain/build.zig", .{s.root}), "--prefix", s.prefix,
        try s.fmt("-Dprefix={s}", .{s.prefix}),
    });
    // R's version, which Windows' usr/bin/dlltool.exe (rzig) names in its
    // texts (scripts/zig-toolchain.sh passes it too); the build stops
    // there without it
    try argv.append(s.arena, try s.fmt("-Dr-version={s}", .{s.r_version}));
    for ([_][]const u8{ "pkgconf", "make", "busybox", "zip" }) |name| {
        const dir = try s.fmt("{s}/{s}-src", .{ s.root, name });
        const st = Dir.cwd().statFile(s.io, dir, .{}) catch continue;
        if (st.kind != .directory) continue;
        try argv.append(s.arena, try s.fmt("-D{s}={s}", .{ name, dir }));
    }
    const toolchain_argv = try systemArgv(s.arena, argv.items, s.root);
    // Up to three tries when zig's fetch of a build.zig.zon dependency
    // fails (a source the recipe did not pass), 30 s then 60 s apart; any
    // other failure, and a hash mismatch, ends the build at once.
    var attempt: u32 = 1;
    while (true) : (attempt += 1) {
        printCommand(toolchain_argv);
        const r = try runWatched(s, toolchain_argv);
        if (r.term.success()) return;
        if (attempt >= 3 or !r.fetch_failed or r.hash_mismatch)
            return fail("the toolchain build failed ({f})", .{fmtTerm(r.term)});
        std.debug.print("r-zig: zig's fetch of a build.zig.zon dependency failed (try {d} of 3); trying again in {d} s\n", .{ attempt, 30 * attempt });
        s.io.sleep(.fromSeconds(30 * attempt), .awake) catch {};
    }
}

const Watched = struct {
    term: std.process.Child.Term,
    fetch_failed: bool = false,
    hash_mismatch: bool = false,
};

/// `argv` with its standard error passed on line by line and read for
/// zig's two fetch messages.
fn runWatched(s: *Stage, argv: []const []const u8) Error!Watched {
    var child = std.process.spawn(s.io, .{ .argv = argv, .environ_map = &s.env, .stderr = .pipe }) catch |err|
        return fail("cannot run {s} ({t})", .{ argv[0], err });
    var out: Watched = .{ .term = .{ .exited = 1 } };
    const buf = try s.arena.alloc(u8, 1 << 16);
    var r = child.stderr.?.readerStreaming(s.io, buf);
    const stderr = Io.File.stderr();
    while (true) {
        const line = r.interface.takeDelimiterInclusive('\n') catch |err| switch (err) {
            error.StreamTooLong => blk: {
                const part = r.interface.buffered();
                r.interface.tossBuffered();
                break :blk part;
            },
            error.EndOfStream => {
                stderr.writeStreamingAll(s.io, r.interface.buffered()) catch {};
                break;
            },
            error.ReadFailed => break,
        };
        if (isFetchError(line)) out.fetch_failed = true;
        if (mem.find(u8, line, "hash mismatch") != null) out.hash_mismatch = true;
        stderr.writeStreamingAll(s.io, line) catch {};
    }
    out.term = child.wait(s.io) catch |err| return fail("waiting for {s}: {t}", .{ argv[0], err });
    return out;
}

/// zig's report of a failed fetch: `build.zig.zon:<line>:<column>: error:`.
fn isFetchError(line: []const u8) bool {
    const tag = "build.zig.zon:";
    var rest = line[(mem.find(u8, line, tag) orelse return false) + tag.len ..];
    for (0..2) |_| {
        var n: usize = 0;
        while (n < rest.len and std.ascii.isDigit(rest[n])) n += 1;
        if (n == 0 or n == rest.len or rest[n] != ':') return false;
        rest = rest[n + 1 ..];
    }
    return mem.startsWith(u8, rest, " error:");
}

/// Step 4: the recommended packages, with the env's R. zig cc's objects
/// stay in the stage's global cache; rzig's own cache is build/rzig-cache
/// (XDG_CACHE_HOME), not under HOME, and this build's cache is --cache-dir
/// (a ZIG_LOCAL_CACHE_DIR in rzig's environment would be zig cc's).
fn buildRecommended(s: *Stage) !void {
    var env = try s.env.clone(s.arena);
    const local = try s.arena.dupe(u8, env.get("ZIG_LOCAL_CACHE_DIR").?);
    _ = env.swapRemove("ZIG_LOCAL_CACHE_DIR");
    const cache = try s.fmt("{s}/build/rzig-cache", .{s.root});
    try env.put("XDG_CACHE_HOME", if (is_windows) try mem.replaceOwned(u8, s.arena, cache, "/", "\\") else cache);
    const prefix = try slashes(s.arena, s.prefix);
    try s.run(&.{
        s.zig,                                                      "build",                         "--build-file",
        try s.fmt("{s}/zigbuild/recommended/build.zig", .{s.root}), "--cache-dir",                   local,
        try s.fmt("-Dprefix={s}", .{prefix}),                       try s.fmt("-Dr={s}", .{prefix}), try s.fmt("-Dsrc={s}/build/R-{s}", .{ s.root, s.r_version }),
    }, &env);
}

/// Step 5: licenses/zig (the build env's zig package's texts and
/// PROVENANCE.txt), licenses/openblas (the host env's zig-openblas' texts
/// and provenance, r-zig-openblas') and licenses/recommended (the LICENCE files R CMD
/// INSTALL put in the packages' directories).
fn licences(s: *Stage, zig_version: []const u8) !void {
    const cwd = Dir.cwd();
    const zig_pkg = try zigPackageDir(s);
    const texts = try s.fmt("{s}/info/licenses", .{zig_pkg});
    cwd.createDirPath(s.io, "licenses/zig") catch |err| return fail("cannot create licenses/zig ({t})", .{err});
    cwd.createDirPath(s.io, "licenses/recommended") catch |err| return fail("cannot create licenses/recommended ({t})", .{err});
    copyTree(s, texts, "licenses/zig") catch |err|
        return fail("no zig licences in the package cache ('{s}': {t})", .{ zig_pkg, err });

    const marker_path = try s.fmt("{s}/.complete", .{path.dirname(path.dirname(s.zig) orelse ".") orelse "."});
    const marker: ?[]const u8 = if (s.zig_from_env) cwd.readFileAlloc(s.io, marker_path, s.arena, .limited(1 << 20)) catch null else null;
    const core = cwd.readFileAlloc(s.io, "build.zig.zon", s.arena, .limited(1 << 20)) catch |err|
        return fail("cannot read build.zig.zon ({t})", .{err});
    const text = try provenance(s.arena, .{
        .zig_version = zig_version,
        .zig_sha256 = try sha256File(s, s.zig),
        .from_env = s.zig_from_env,
        .marker = marker,
        .zig_package = path.basename(zig_pkg),
        .core_record = core,
    });
    cwd.writeFile(s.io, .{ .sub_path = "licenses/zig/PROVENANCE.txt", .data = text }) catch |err|
        return fail("cannot write licenses/zig/PROVENANCE.txt ({t})", .{err});
    std.debug.print("{s}", .{text});

    // licenses/openblas: OpenBLAS' text and zig-openblas' provenance, for
    // r-zig-openblas (its one file is zig-openblas' shared library, which
    // build.zig copied beside libRblas). From the host env's
    // zig-libs/<triple>; without the package no directory is made, and
    // r-zig-openblas' license_file then stops the build.
    for ([_][]const u8{ "zig-libs", "Library/zig-libs" }) |sub| {
        const base = try s.fmt("{s}/{s}", .{ s.prefix, sub });
        var zl = cwd.openDir(s.io, base, .{ .iterate = true }) catch continue;
        defer zl.close(s.io);
        var it = zl.iterate();
        while (try it.next(s.io)) |e| {
            if (e.kind != .directory) continue;
            const texts_dir = try s.fmt("{s}/{s}/licenses/openblas", .{ base, e.name });
            cwd.access(s.io, texts_dir, .{}) catch continue;
            cwd.createDirPath(s.io, "licenses/openblas") catch |err| return fail("cannot create licenses/openblas ({t})", .{err});
            copyTree(s, texts_dir, "licenses/openblas") catch |err|
                return fail("cannot copy OpenBLAS' licence texts ('{s}': {t})", .{ texts_dir, err });
            const prov = try s.fmt("{s}/{s}/provenance/zig-openblas.txt", .{ base, e.name });
            if (cwd.readFileAlloc(s.io, prov, s.arena, .limited(1 << 20))) |data| {
                cwd.writeFile(s.io, .{ .sub_path = "licenses/openblas/PROVENANCE.txt", .data = data }) catch |err|
                    return fail("cannot write licenses/openblas/PROVENANCE.txt ({t})", .{err});
            } else |_| {}
        }
    }

    for ([_][]const u8{ "lib/R/library", "Library/lib/R/library" }) |sub| {
        const lib_path = try s.fmt("{s}/{s}", .{ s.prefix, sub });
        var lib = cwd.openDir(s.io, lib_path, .{ .iterate = true }) catch continue;
        defer lib.close(s.io);
        var it = lib.iterate();
        while (try it.next(s.io)) |pkg| {
            var d = lib.openDir(s.io, pkg.name, .{ .iterate = true }) catch continue;
            defer d.close(s.io);
            var files = d.iterate();
            while (try files.next(s.io)) |f| {
                if (!mem.startsWith(u8, f.name, "LICENCE") and !mem.startsWith(u8, f.name, "LICENSE")) continue;
                const st = d.statFile(s.io, f.name, .{}) catch continue;
                if (st.kind != .file) continue;
                const to = try s.fmt("licenses/recommended/{s}/{s}", .{ pkg.name, f.name });
                d.copyFile(f.name, cwd, to, s.io, .{ .make_path = true }) catch |err|
                    return fail("cannot copy {s}/{s}/{s} ({t})", .{ lib_path, pkg.name, f.name, err });
            }
        }
    }
}

/// The package cache directory of the build env's zig, from its conda-meta
/// record (zig-<version>-<build>.json, "extracted_package_dir").
fn zigPackageDir(s: *Stage) Error![]const u8 {
    const meta = try s.fmt("{s}/conda-meta", .{s.build_prefix});
    var d = Dir.cwd().openDir(s.io, meta, .{ .iterate = true }) catch |err| return fail("cannot open {s} ({t})", .{ meta, err });
    defer d.close(s.io);
    var it = d.iterate();
    while (it.next(s.io) catch |err| return fail("cannot read {s} ({t})", .{ meta, err })) |e| {
        if (!isZigRecord(e.name)) continue;
        const text = d.readFileAlloc(s.io, e.name, s.arena, .limited(64 << 20)) catch |err|
            return fail("cannot read {s}/{s} ({t})", .{ meta, e.name, err });
        const Record = struct { extracted_package_dir: []const u8 = "" };
        const rec = std.json.parseFromSliceLeaky(Record, s.arena, text, .{ .ignore_unknown_fields = true }) catch |err|
            return fail("{s}/{s} is not a conda-meta record ({t})", .{ meta, e.name, err });
        if (rec.extracted_package_dir.len == 0) return fail("{s}/{s} names no extracted_package_dir", .{ meta, e.name });
        return slashes(s.arena, rec.extracted_package_dir);
    }
    return fail("no zig package in the build env ({s}/zig-<version>-*.json)", .{meta});
}

/// zig-[0-9]*.json: the zig package's record, not zig-zlib's.
fn isZigRecord(name: []const u8) bool {
    return mem.startsWith(u8, name, "zig-") and name.len > "zig-.json".len and
        std.ascii.isDigit(name[4]) and mem.endsWith(u8, name, ".json");
}

/// Every file below `src` to the same name below `dst`.
fn copyTree(s: *Stage, src: []const u8, dst: []const u8) !void {
    const cwd = Dir.cwd();
    var from = try cwd.openDir(s.io, src, .{ .iterate = true });
    defer from.close(s.io);
    var to = try cwd.openDir(s.io, dst, .{});
    defer to.close(s.io);
    var w = try from.walk(s.arena);
    defer w.deinit();
    while (try w.next(s.io)) |e| switch (e.kind) {
        .directory => try to.createDirPath(s.io, e.path),
        else => try e.dir.copyFile(e.basename, to, e.path, s.io, .{ .make_path = true }),
    };
}

const Provenance = struct {
    zig_version: []const u8,
    zig_sha256: []const u8,
    /// ZIG_BIN named the zig
    from_env: bool,
    /// scripts/fetch-zig.sh's marker beside an upstream zig (its url and
    /// sha256 lines), when there is one
    marker: ?[]const u8,
    /// the build env's zig package, <name>-<version>-<build>
    zig_package: []const u8,
    /// build.zig.zon, whose zig_toolchain_core entry names core's release
    core_record: []const u8,
};

/// PROVENANCE.txt: the zig that built R (register M-17) and the
/// zig-toolchain-core release rzig is built with (build.zig.zon's url and
/// hash). No path and no time: the same
/// text on every host.
fn provenance(arena: mem.Allocator, p: Provenance) ![]const u8 {
    var out: std.ArrayList(u8) = .empty;
    try out.print(arena, "zig-version: {s}\nzig-binary-sha256: {s}\n", .{ p.zig_version, p.zig_sha256 });
    const marker = if (p.marker) |m| (if (m.len > 0) m else null) else null;
    if (p.from_env) {
        if (marker) |m| {
            try out.appendSlice(arena, "zig-from: upstream (ziglang.org release, PyPI ziglang wheel)\n");
            var lines = mem.splitScalar(u8, mem.trimEnd(u8, m, "\n"), '\n');
            while (lines.next()) |line| try out.print(arena, "zig-{s}\n", .{mem.trimEnd(u8, line, "\r")});
        } else try out.appendSlice(arena, "zig-from: ZIG_BIN, with no fetch-zig.sh marker beside it\n");
    } else try out.print(arena, "zig-from: conda-forge {s}\n", .{p.zig_package});
    if (mem.indexOf(u8, p.core_record, ".zig_toolchain_core = .{")) |at| {
        const entry = p.core_record[at..];
        const end = mem.indexOf(u8, entry, "}") orelse entry.len;
        for ([_][]const u8{ "url", "hash" }) |field| {
            if (zonString(entry[0..end], field)) |value|
                try out.print(arena, "zig-toolchain-core-{s}: {s}\n", .{ field, value });
        }
    }
    return out.items;
}

/// The string after `.<field> = "` in one build.zig.zon entry.
fn zonString(entry: []const u8, field: []const u8) ?[]const u8 {
    var key_buf: [32]u8 = undefined;
    const key = std.fmt.bufPrint(&key_buf, ".{s} = \"", .{field}) catch return null;
    const at = mem.indexOf(u8, entry, key) orelse return null;
    const rest = entry[at + key.len ..];
    const end = mem.indexOfScalar(u8, rest, '"') orelse return null;
    return rest[0..end];
}

const testing = std.testing;

test "provenance: upstream zig with a marker, ZIG_BIN without one, the env's zig" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const core =
        \\.{
        \\    .dependencies = .{
        \\        .zig_toolchain_core = .{
        \\            .url = "https://example.org/core-v0.3.1.tar.gz",
        \\            .hash = "zig_toolchain_core-0.3.1-AAAA",
        \\        },
        \\    },
        \\}
    ;
    try testing.expectEqualStrings(
        \\zig-version: 0.17.1
        \\zig-binary-sha256: aa
        \\zig-from: upstream (ziglang.org release, PyPI ziglang wheel)
        \\zig-url: https://example.org/ziglang.whl
        \\zig-sha256: bb
        \\zig-toolchain-core-url: https://example.org/core-v0.3.1.tar.gz
        \\zig-toolchain-core-hash: zig_toolchain_core-0.3.1-AAAA
        \\
    , try provenance(arena, .{ .zig_version = "0.17.1", .zig_sha256 = "aa", .from_env = true, .marker = "url: https://example.org/ziglang.whl\nsha256: bb\n", .zig_package = "zig-0.17.1-h1_0", .core_record = core }));
    try testing.expectEqualStrings(
        \\zig-version: 0.17.1
        \\zig-binary-sha256: aa
        \\zig-from: ZIG_BIN, with no fetch-zig.sh marker beside it
        \\zig-toolchain-core-url: https://example.org/core-v0.3.1.tar.gz
        \\zig-toolchain-core-hash: zig_toolchain_core-0.3.1-AAAA
        \\
    , try provenance(arena, .{ .zig_version = "0.17.1", .zig_sha256 = "aa", .from_env = true, .marker = "", .zig_package = "zig-0.17.1-h1_0", .core_record = core }));
    try testing.expectEqualStrings(
        \\zig-version: 0.17.1
        \\zig-binary-sha256: aa
        \\zig-from: conda-forge zig-0.17.1-h1_0
        \\zig-toolchain-core-url: https://example.org/core-v0.3.1.tar.gz
        \\zig-toolchain-core-hash: zig_toolchain_core-0.3.1-AAAA
        \\
    , try provenance(arena, .{ .zig_version = "0.17.1", .zig_sha256 = "aa", .from_env = false, .marker = "url: x\n", .zig_package = "zig-0.17.1-h1_0", .core_record = core }));
}

test "systemArgv: --system <root>/zig-pkg after build, nothing else changed" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const got = try systemArgv(a, &.{ "zig", "build", "--prefix", "/p" }, "/w");
    const want = [_][]const u8{ "zig", "build", "--system", "/w/zig-pkg", "--prefix", "/p" };
    try testing.expectEqual(want.len, got.len);
    for (want, got) |w, g| try testing.expectEqualStrings(w, g);
    const other = [_][]const u8{ "zig", "version" };
    try testing.expectEqual(@as(usize, 2), (try systemArgv(a, &other, "/w")).len);
}

test "isFetchError: zig's build.zig.zon fetch report only" {
    try testing.expect(isFetchError("/w/zigbuild/toolchain/build.zig.zon:18:20: error: server connection failed: Timeout\n"));
    try testing.expect(!isFetchError("build.zig:18:20: error: x\n"));
    try testing.expect(!isFetchError("build.zig.zon:18: error: x\n"));
    try testing.expect(!isFetchError("build.zig.zon:18:20: note: x\n"));
    try testing.expect(!isFetchError("build.zig.zon:"));
}

test "isZigRecord: the zig package, not a zig-* library" {
    try testing.expect(isZigRecord("zig-0.17.1-h5c1b4a3_3.json"));
    try testing.expect(!isZigRecord("zig-zlib-1.3.1-zig_1.json"));
    try testing.expect(!isZigRecord("zig-0.17.1-h5c1b4a3_3"));
    try testing.expect(!isZigRecord("flang-zig-23.1.5-h1_3.json"));
}
