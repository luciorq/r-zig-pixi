//! GNU make 4.4.1 built with zig (backlog L7; feat-standalone-toolchain B7 b),
//! for the build-tools group's usr/bin/make:
//!
//!   zig build --build-file zigbuild/make/build.zig [-Dtarget=<triple>] [--prefix <dir>]
//!
//! installs <prefix>/bin/make (make.exe on Windows). Its source is
//! build.zig.zon's lazy `make` (ftp.gnu.org's release tarball); the conda
//! recipe can pass its own unpacked copy as -Dsource=<dir>. No configure
//! runs: the configuration is the one its configure gave, vendored
//! (config/<os>.h; Windows' is the release's own src/config.h.W32), as R's
//! is (zigbuild/config/). The sources are configure's and build_w32.bat's:
//! make_SRCS, then posixos.c with gnulib's concat-filename and
//! findprog-in on unix (plus fnmatch and glob on macOS, whose libc's are
//! not GNU's), the w32 sources with fnmatch, glob and getloadavg on
//! Windows; remote-stub.c everywhere (no Customs), no Guile, no NLS.
//! r-zig's patches (patches/*.patch, `patches` below) are applied in Zig
//! (zigbuild/patcher/patch.zig, the path dependency r_zig_patcher, as
//! zigbuild/busybox's are) on every OS, to copies of the sources they
//! change, which compile in their place; a hunk that does not apply
//! exactly stops the build.
//!
//! The target's default is R's floors: linux glibc 2.17, macOS 13.0, and
//! the GNU ABI on Windows, at the baseline CPU. It links libc only: glibc
//! on linux (as R's binaries), libSystem on macOS, and kernel32, user32
//! and advapi32 on Windows.
const std = @import("std");
const mem = std.mem;
const patch = @import("r_zig_patcher").patch;

const make_version = "4.4.1";

/// r-zig's patches, applied in this order (each file's header says what
/// and why; zigbuild/toolchain/make.zig ships them with make's licence as
/// part of its source): Windows32's shell lists as unix make's, so make
/// for Windows gives sh the lines MSYS2's make gives it (b15-native
/// CX-J1); paths past MAX_PATH on Windows (backlog N15-7), with
/// dirent.zig and zigbuild/winpath's longpath.zig, which make's Windows
/// build links.
pub const patches = [_][]const u8{
    "patches/0001-unix-shell-lists.patch",
    "patches/0002-long-paths.patch",
};

/// Windows: the UTF-8 code page and long paths (b15-native ND-5),
/// zigbuild/toolchain/pkgconf.zig's manifest (its test checks the copies
/// are the same text). make reads its command line, makefiles and
/// environment with the ANSI API: with it, a path outside the system's
/// code page (a user profile in Chinese, R's own UTF-8 since R 4.2) reaches
/// make and the programs it starts whole, as MSYS2's make got it through
/// its runtime. make 4.4.1's tree has no src/w32/utf8.manifest of its own.
const manifest =
    \\<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
    \\<assembly manifestVersion="1.0" xmlns="urn:schemas-microsoft-com:asm.v1">
    \\  <application>
    \\    <windowsSettings>
    \\      <activeCodePage xmlns="http://schemas.microsoft.com/SMI/2019/WindowsSettings">UTF-8</activeCodePage>
    \\      <longPathAware  xmlns="http://schemas.microsoft.com/SMI/2016/WindowsSettings">true</longPathAware>
    \\    </windowsSettings>
    \\  </application>
    \\</assembly>
    \\
;

/// configure's make_SRCS (Makefile.am), less headers.
const common_srcs = [_][]const u8{
    "src/ar.c",          "src/arscan.c",   "src/commands.c", "src/default.c",
    "src/dir.c",         "src/expand.c",   "src/file.c",     "src/function.c",
    "src/getopt.c",      "src/getopt1.c",  "src/guile.c",    "src/hash.c",
    "src/implicit.c",    "src/job.c",      "src/load.c",     "src/loadapi.c",
    "src/main.c",        "src/misc.c",     "src/output.c",   "src/read.c",
    "src/remake.c",      "src/rule.c",     "src/shuffle.c",  "src/signame.c",
    "src/strcache.c",    "src/variable.c", "src/version.c",  "src/vpath.c",
    "src/remote-stub.c",
};
/// unix: posixos.c and gnulib's libgnu.a as configure chose it on linux
/// (glibc has GNU glob and fnmatch, and getloadavg).
const unix_srcs = [_][]const u8{ "src/posixos.c", "lib/concat-filename.c", "lib/findprog-in.c" };
/// macOS: configure's make_cv_sys_gnu_glob=no adds gnulib's glob.
const macos_srcs = [_][]const u8{ "lib/fnmatch.c", "lib/glob.c" };
/// build_w32.bat's list (gcc: no compat/dirent.c, MinGW has dirent; r-zig
/// links dirent.zig's in place of mingw-w64's, below).
const windows_srcs = [_][]const u8{
    "src/w32/pathstuff.c",    "src/w32/w32os.c",            "src/w32/compat/posixfcn.c",
    "src/w32/subproc/misc.c", "src/w32/subproc/sub_proc.c", "src/w32/subproc/w32err.c",
    "lib/fnmatch.c",          "lib/glob.c",                 "lib/getloadavg.c",
};

pub fn build(b: *std.Build) void {
    var query = b.standardTargetOptionsQueryOnly(.{});
    // R's floors when -Dtarget leaves the OS's version or ABI to the host.
    const os_tag = query.os_tag orelse b.graph.host.result.os.tag;
    switch (os_tag) {
        .linux => {
            if (query.abi == null) query.abi = .gnu;
            if (query.glibc_version == null) query.glibc_version = .{ .major = 2, .minor = 17, .patch = 0 };
        },
        .macos => {
            if (query.os_version_min == null) query.os_version_min = .{ .semver = .{ .major = 13, .minor = 0, .patch = 0 } };
            // macOS by name: a query with neither an OS tag nor an ABI
            // counts its ABI as native (std.Target.Query.isNativeAbi), so
            // zig compiled and linked against the SDK xcrun finds and
            // wrote that SDK's version into LC_BUILD_VERSION: the bytes
            // depended on the build machine's Xcode or Command Line Tools
            // (b15-release F71). Named, zig uses its own macOS headers and
            // libSystem stubs on every host; minos stays the floor above.
            query.os_tag = .macos;
        },
        .windows => {
            if (query.abi == null) query.abi = .gnu;
        },
        else => {},
    }
    if (query.cpu_model == .determined_by_arch_os) query.cpu_model = .baseline;
    const target = b.resolveTargetQuery(query);
    const t = target.result;
    const optimize = b.option(std.lang.Optimize, "optimize", "Default: fast") orelse .fast;
    const source = b.option([]const u8, "source", "make-" ++ make_version ++ "'s source, unpacked (the conda build's; else build.zig.zon's make)");

    // The source directory, absolute: every compile maps it away
    // (-ffile-prefix-map, below), so __FILE__ (job.c's assert) is the path
    // in the tarball, not the build machine's.
    const raw_dir: []const u8 = if (source) |s| s else blk: {
        const dep = b.lazyDependency("make", .{}) orelse return;
        break :blk dep.builder.root.root_dir.path orelse ".";
    };
    const src_dir = std.Io.Dir.cwd().realPathFileAlloc(b.graph.io, raw_dir, b.allocator) catch |err| {
        std.debug.print("error: make: cannot resolve its source {s} ({t})\n", .{ raw_dir, err });
        b.getInstallStep().dependOn(&b.addFail("make's source").step);
        return;
    };
    const src: std.Build.LazyPath = .{ .cwd_relative = src_dir };
    // The patches read the source tree, which zig's configure cache does
    // not track.
    b.graph.poisonCache();

    // The generated headers: config.h, and gnulib's as its build makes
    // them (glob.h and fnmatch.h are copies; alloca.h substitutes
    // @HAVE_ALLOCA_H@).
    const gen = b.addWriteFiles();
    switch (t.os.tag) {
        .linux => _ = gen.addCopyFile(b.path("config/linux.h"), "config.h"),
        .macos => _ = gen.addCopyFile(b.path("config/macos.h"), "config.h"),
        .windows => _ = gen.addCopyFile(src.path(b, "src/config.h.W32"), "config.h"),
        else => {
            std.debug.print("error: make for {t}: no configuration (linux, macos, windows)\n", .{t.os.tag});
            b.getInstallStep().dependOn(&b.addFail("unsupported OS").step);
            return;
        },
    }
    _ = gen.addCopyFile(src.path(b, "lib/glob.in.h"), "glob.h");
    _ = gen.addCopyFile(src.path(b, "lib/fnmatch.in.h"), "fnmatch.h");
    const alloca_h = b.addConfigHeader(.{ .style = .{ .autoconf_at = src.path(b, "lib/alloca.in.h") }, .include_path = "alloca.h" }, .{ .HAVE_ALLOCA_H = 1 });

    // r-zig's patches: each changed source (a compiled .c file, so a
    // patch cannot change a header), patched now, as gen's
    // patched/<path>. Its first line, `#line 1 "<path>"`, keeps __FILE__
    // (job.c's assert) the tarball's path, as -ffile-prefix-map does for
    // the others, and __LINE__ the patched source's own.
    var patched: std.StringHashMapUnmanaged(void) = .empty;
    for (patches) |pp| {
        const text = std.Io.Dir.cwd().readFileAlloc(b.graph.io, b.root.joinString(b.allocator, pp) catch @panic("OOM"), b.allocator, .limited(1 << 20)) catch |err|
            return fail(b, "make: cannot read {s} ({t})", .{ pp, err });
        const files = patch.parse(b.allocator, text) catch |err| return fail(b, "make: {s} ({t})", .{ pp, err });
        for (files) |f| {
            if (patched.contains(f.path)) return fail(b, "make: {s} changes {s} again", .{ pp, f.path });
            if (!compiled(f.path)) return fail(b, "make: {s} changes {s}, which this build does not compile", .{ pp, f.path });
            const original = std.Io.Dir.cwd().readFileAlloc(b.graph.io, b.fmt("{s}/{s}", .{ src_dir, f.path }), b.allocator, .limited(16 << 20)) catch |err|
                return fail(b, "make: cannot read {s}/{s} ({t})", .{ src_dir, f.path, err });
            const out = patch.apply(b.allocator, original, f) catch |err|
                return fail(b, "make: {s} does not apply to {s} ({t})", .{ pp, f.path, err });
            _ = gen.add(b.fmt("patched/{s}", .{f.path}), b.fmt("#line 1 \"{s}\"\n{s}", .{ f.path, out }));
            patched.put(b.allocator, f.path, {}) catch @panic("OOM");
        }
    }
    const sources: Sources = .{ .src = src, .src_dir = src_dir, .patched_root = gen.getDirectory().path(b, "patched"), .patched = &patched };

    const mod = b.createModule(.{
        .target = target,
        .optimize = optimize,
        .link_libc = true,
        .strip = true,
        // make's C has its own idea of overflow and alignment (hash.c,
        // strcache.c); configure builds it without sanitizers.
        .sanitize_c = .off,
    });
    mod.addIncludePath(gen.getDirectory());
    mod.addConfigHeader(alloca_h);
    mod.addIncludePath(src.path(b, "src"));
    mod.addIncludePath(src.path(b, "lib"));
    if (t.os.tag == .windows) mod.addIncludePath(src.path(b, "src/w32/include"));

    var flags: std.ArrayList([]const u8) = .empty;
    flags.appendSlice(b.allocator, &.{ "-DHAVE_CONFIG_H", "-std=gnu99", b.fmt("-ffile-prefix-map={s}/=", .{src_dir}) }) catch @panic("OOM");
    if (t.os.tag != .windows) {
        // configure's defaults for a /usr/local prefix: the directories a
        // makefile's `include` and `load` search last; nothing from the build.
        flags.appendSlice(b.allocator, &.{
            "-DLIBDIR=\"/usr/local/lib\"",
            "-DINCLUDEDIR=\"/usr/local/include\"",
            "-DLOCALEDIR=\"/usr/local/share/locale\"",
            b.fmt("-DMAKE_HOST=\"{s}\"", .{makeHost(t)}),
        }) catch @panic("OOM");
    }
    // Windows: a recipe line make gives to sh (one with a shell
    // metacharacter, or a shell builtin first) goes to a temporary batch
    // file that sh runs (main.c), not to CreateProcess's command line,
    // whose 32k limit igraph's DLL link passes under the native tools
    // (b14-l4 F39, M4 a). A line with neither make starts itself, as
    // MSYS2's make does. In job.c the macro also made `echo` a builtin,
    // so every echo line went to sh, which read its backslashes as
    // escapes; patch 0001 gives job.c unix make's lists instead
    // (b15-native CX-J1).
    if (t.os.tag == .windows) flags.append(b.allocator, "-DBATCH_MODE_ONLY_SHELL") catch @panic("OOM");
    sources.add(b, mod, &common_srcs, flags.items);
    switch (t.os.tag) {
        .linux => sources.add(b, mod, &unix_srcs, flags.items),
        .macos => {
            sources.add(b, mod, &unix_srcs, flags.items);
            sources.add(b, mod, &macos_srcs, flags.items);
        },
        .windows => {
            sources.add(b, mod, &windows_srcs, flags.items);
            for ([_][]const u8{ "kernel32", "user32", "advapi32" }) |l| mod.linkSystemLibrary(l, .{});
            // opendir, readdir and closedir past MAX_PATH (dirent.zig), and
            // longpath.zig's functions, which patch 0002 calls
            const dirent = b.createModule(.{
                .root_source_file = b.path("dirent.zig"),
                .target = target,
                .optimize = optimize,
                .link_libc = true,
                .strip = true,
            });
            dirent.addImport("longpath", b.dependency("r_zig_winpath", .{}).module("longpath"));
            mod.addObject(b.addObject(.{ .name = "dirent", .root_module = dirent }));
        },
        else => unreachable,
    }

    const exe = b.addExecutable(.{
        .name = "make",
        .root_module = mod,
        .win32_manifest = if (t.os.tag == .windows) b.addWriteFiles().add("make.manifest", manifest) else null,
    });
    // A `load`ed object calls make's gmk_* API (gnumake.h): its symbols
    // stay in the dynamic table, as configure's -Wl,--export-dynamic.
    if (t.os.tag == .linux) exe.rdynamic = true;
    b.installArtifact(exe);

    // `zig build test`: the built make runs a makefile (host targets only).
    const t_step = b.step("test", "Run the built make on a small makefile (native target only)");
    if (b.graph.host.result.os.tag == t.os.tag and b.graph.host.result.cpu.arch == t.cpu.arch) {
        const wf = b.addWriteFiles();
        const run = b.addRunArtifact(exe);
        run.addArg("-f");
        if (t.os.tag != .windows) {
            run.addFileArg(wf.add("Makefile",
                \\x := $(patsubst %.c,%.o,a.c b.c)
                \\all: ; @echo "make $(MAKE_VERSION) $(x) $(words $(MAKEFLAGS))"
                \\
            ));
            run.expectStdOutEqual("make " ++ make_version ++ " a.o b.o 0\n");
        } else {
            // Windows: stand-ins for echo.exe and sh.exe in T, which the
            // makefile puts first on PATH and names as SHELL (a makefile
            // SHELL make finds is its default shell). Patch 0001: a line
            // with no metacharacter and no builtin first is make's, echo's
            // too, so echo.exe gets C:\a\b whole; one with `;`, `~` or `!`,
            // or `unset` or `type` first, goes to a temporary file that sh
            // runs (batch mode, F39), as under MSYS2's make (CX-J1).
            const tools = b.addWriteFiles();
            for ([_][2][]const u8{ .{ "echo", stand_in_echo }, .{ "sh", stand_in_sh } }) |s| {
                const tool = b.addExecutable(.{ .name = s[0], .root_module = b.createModule(.{
                    .root_source_file = b.addWriteFiles().add(b.fmt("{s}.zig", .{s[0]}), s[1]),
                    .target = target,
                }) });
                _ = tools.addCopyFile(tool.getEmittedBin(), b.fmt("{s}.exe", .{s[0]}));
            }
            run.addFileArg(wf.add("Makefile",
                \\override T := $(abspath $(T))
                \\SHELL := $(T)/sh.exe
                \\export PATH := $(T);$(PATH)
                \\x := $(patsubst %.c,%.o,a.c b.c)
                \\.RECIPEPREFIX = >
                \\all:
                \\>@echo make $(MAKE_VERSION) $(x) C:\a\b c\d
                \\>@echo C:\a\b;
                \\>@echo C:\PROGRA~1\x
                \\>@echo a!b
                \\>@unset FOO
                \\>@type sh
                \\
            ));
            run.addPrefixedDirectoryArg("T=", tools.getDirectory());
            run.expectStdOutEqual("echo: make " ++ make_version ++ " a.o b.o C:\\a\\b c\\d\n" ++
                "sh: echo C:\\a\\b;\nsh: echo C:\\PROGRA~1\\x\nsh: echo a!b\nsh: unset FOO\nsh: type sh\n");
        }
        t_step.dependOn(&run.step);
    }
}

/// The test's echo.exe (Windows): its arguments, as it got them.
const stand_in_echo =
    \\const std = @import("std");
    \\pub fn main(init: std.process.Init) !void {
    \\    const a = init.arena.allocator();
    \\    var out: std.ArrayList(u8) = .empty;
    \\    try out.appendSlice(a, "echo:");
    \\    for ((try init.minimal.args.toSlice(a))[1..]) |arg| try out.print(a, " {s}", .{arg});
    \\    try out.append(a, '\n');
    \\    try std.Io.File.stdout().writeStreamingAll(init.io, out.items);
    \\}
    \\
;

/// The test's sh.exe (Windows): the script make wrote, which make passes
/// as its one argument.
const stand_in_sh =
    \\const std = @import("std");
    \\pub fn main(init: std.process.Init) !void {
    \\    const a = init.arena.allocator();
    \\    const args = try init.minimal.args.toSlice(a);
    \\    const text = try std.Io.Dir.cwd().readFileAlloc(init.io, args[1], a, .limited(1 << 16));
    \\    const out = try std.fmt.allocPrint(a, "sh: {s}\n", .{std.mem.trimEnd(u8, text, "\r\n")});
    \\    try std.Io.File.stdout().writeStreamingAll(init.io, out);
    \\}
    \\
;

/// The sources and their patched copies.
const Sources = struct {
    src: std.Build.LazyPath,
    src_dir: []const u8,
    /// gen's patched/
    patched_root: std.Build.LazyPath,
    patched: *const std.StringHashMapUnmanaged(void),

    /// `files` from the source, each patched one from patched/ in its
    /// place, so the link order stays the release's; a patched one with
    /// -iquote its own source directory, where its "..." includes start.
    fn add(s: Sources, b: *std.Build, mod: *std.Build.Module, files: []const []const u8, flags: []const []const u8) void {
        var start: usize = 0;
        for (files, 0..) |f, i| {
            if (!s.patched.contains(f)) continue;
            if (i > start) mod.addCSourceFiles(.{ .root = s.src, .files = files[start..i], .flags = flags });
            const dir = f[0 .. mem.lastIndexOfScalar(u8, f, '/') orelse 0];
            const own = mem.concat(b.allocator, []const u8, &.{ flags, &.{ "-iquote", b.fmt("{s}/{s}", .{ s.src_dir, dir }) } }) catch @panic("OOM");
            mod.addCSourceFiles(.{ .root = s.patched_root, .files = files[i..][0..1], .flags = own });
            start = i + 1;
        }
        if (start < files.len) mod.addCSourceFiles(.{ .root = s.src, .files = files[start..], .flags = flags });
    }
};

/// Whether a target's build compiles `path`.
fn compiled(path: []const u8) bool {
    for ([_][]const []const u8{ &common_srcs, &unix_srcs, &macos_srcs, &windows_srcs }) |list| {
        for (list) |f| if (mem.eql(u8, f, path)) return true;
    }
    return false;
}

fn fail(b: *std.Build, comptime fmt: []const u8, args: anytype) void {
    std.debug.print("error: " ++ fmt ++ "\n", args);
    b.getInstallStep().dependOn(&b.addFail("make's patches").step);
}

/// configure's MAKE_HOST (config.guess' triple) for the target.
fn makeHost(t: std.Target) []const u8 {
    return switch (t.os.tag) {
        .macos => switch (t.cpu.arch) {
            .aarch64 => "aarch64-apple-darwin",
            else => "x86_64-apple-darwin",
        },
        else => switch (t.cpu.arch) {
            .aarch64 => "aarch64-unknown-linux-gnu",
            else => "x86_64-pc-linux-gnu",
        },
    };
}
