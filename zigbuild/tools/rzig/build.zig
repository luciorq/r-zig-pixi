//! rzig on its own: `zig build --build-file zigbuild/tools/rzig/build.zig`
//! needs no pixi env, R source or vendored config, and cross-builds with
//! -Dtarget (check-test.sh and smoke-test.sh use it). The repo's build.zig
//! reuses `add` to build the rzig it installs into R_HOME/bin/toolchain,
//! for R's own target, and for its `rzig`/`rzig-test` steps. Both install
//! rzig's link object beside it (`linkObject`), and on linux the C++
//! runtime marker (`markerObject`) and the libstdc++ shim headers (`shim`).
const std = @import("std");
const floors = @import("floors.zig");

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.option(std.lang.Optimize, "optimize", "Default: " ++ @tagName(default_optimize)) orelse default_optimize;
    // the repo's build.zig passes R's own; a test build has none
    const r_version = b.option([]const u8, "r-version", "R's version, for the text that names a missing toolchain group (default: dev)") orelse "dev";
    const steps = add(b, b.path("."), target, optimize, r_version, "");
    b.getInstallStep().dependOn(&b.addInstallBinFile(steps.bin, if (target.result.os.tag == .windows) "rzig.exe" else "rzig").step);
    if (steps.object) |o| b.getInstallStep().dependOn(&b.addInstallBinFile(o.file, o.name).step);
    if (steps.marker) |o| b.getInstallStep().dependOn(&b.addInstallBinFile(o.file, o.name).step);
    // the link object alone, for -Dtarget: link-objects-test.sh's Windows
    // links (a cross-build of rzig itself takes minutes)
    const ob = b.step("object", "Install rzig's link object for -Dtarget, without rzig");
    if (steps.object) |o| ob.dependOn(&b.addInstallBinFile(o.file, o.name).step);
    if (steps.marker) |o| ob.dependOn(&b.addInstallBinFile(o.file, o.name).step);
    if (steps.shim) |d| b.getInstallStep().dependOn(&b.addInstallDirectory(.{ .source_dir = d, .install_dir = .bin, .install_subdir = shim_dir }).step);
    const t = b.step("test", "Run rzig's unit tests");
    t.dependOn(&b.addRunArtifact(steps.tests).step);
    // the unit tests as a program for -Dtarget, to copy to and run on
    // another OS (kappa, omicron): bin/rzig-test
    const tb = b.step("test-bin", "Install rzig's unit tests for -Dtarget as bin/rzig-test");
    tb.dependOn(&b.addInstallArtifact(addTests(b, b.path("."), target, r_version), .{}).step);
}

pub const Artifacts = struct {
    exe: *std.Build.Step.Compile,
    /// What to install: exe's binary, re-signed on a macOS host (see add).
    bin: std.Build.LazyPath,
    tests: *std.Build.Step.Compile,
    /// What to install beside it: the object rzig adds to links
    /// (`linkObject`); none on macOS.
    object: ?LinkObject,
    /// What to install beside it on linux: the C++ runtime marker rzig
    /// adds to C++ packages' links with zig's libc++ (`markerObject`).
    marker: ?LinkObject,
    /// What to install beside it as `shim_dir`: on linux the two headers
    /// libstdc++'s need with zig's glibc headers (libstdcxx.zig); none
    /// on macOS and Windows.
    shim: ?std.Build.LazyPath,
};

/// The shims' directory name beside rzig, which libstdcxx.zig looks for.
pub const shim_dir = "libstdcxx-shim";

pub const LinkObject = struct { name: []const u8, file: std.Build.LazyPath };

/// Safety checks stay on: a bounds error in an argument rewrite should stop
/// the compile, not pass zig a wrong command line.
pub const default_optimize: std.lang.Optimize = .safe;

/// The rzig executable and its tests, from the sources in `dir`. No libc
/// on linux: a static binary that runs on any kernel, whatever glibc the
/// machine has (macOS links libSystem, Windows kernel32/ntdll, as every
/// program there does). Stripped in release modes: it ships as several
/// copies (a wheel has no symlinks, Windows needs gcc.exe and g++.exe).
/// `r_version` is R's: the text that names a missing toolchain group says
/// which R it is for (groups.zig); the platform there is the target's.
pub fn add(b: *std.Build, dir: std.Build.LazyPath, target: std.Build.ResolvedTarget, optimize: std.lang.Optimize, r_version: []const u8, own_target: []const u8) Artifacts {
    const options = b.addOptions();
    options.addOption([]const u8, "r_version", r_version);
    // the conda subdir of a cross target rzig compiles for (target.zig's
    // Target.own; S11-D14), "" for the platform it is built for
    options.addOption([]const u8, "own_target", own_target);
    const mod = b.createModule(.{
        .root_source_file = dir.path(b, "main.zig"),
        .target = target,
        .optimize = optimize,
        .strip = optimize != .debug,
    });
    mod.addOptions("build_options", options);
    addMachoExports(b, dir, mod);
    addCore(b, mod);
    addPatcher(b, dir, mod);
    addDownload(b, dir, mod);
    const exe = b.addExecutable(.{ .name = "rzig", .root_module = mod });
    var bin = exe.getEmittedBin();
    if (target.result.os.tag == .macos) {
        // Header room for install_name_tool, as R's own Mach-O files get
        // (build.zig macHeaderpad): rattler-build relinks every Mach-O it
        // packages and failed on rzig without it ("larger updated load
        // commands do not fit", osx-arm64 r-zig-toolchain, 2026-10-02).
        exe.headerpad_max_install_names = true;
        // A full ad-hoc signature from codesign, on a macOS host (always
        // there, as xcrun is; a cross-build from linux keeps zig's own).
        // zig only writes a linker signature (adhoc,linker-signed), and
        // only on arm64. On omicron (2026-10-02) CrowdStrike Falcon's
        // static analysis quarantined the x86_64 rzig within seconds of
        // it being written, unsigned or linker-signed alike, and left the
        // same binary signed by codesign alone: Intel Macs with such an
        // agent would lose the compiler. XProtect's YARA rules do not
        // match it (scanned).
        // The copy and the signature are adhoc_sign.zig's, a tool built for
        // this machine (no sh, cp or chmod; backlog N15-6).
        if (b.graph.host.result.os.tag == .macos) {
            const tool = b.addExecutable(.{ .name = "adhoc-sign", .root_module = b.createModule(.{
                .root_source_file = dir.path(b, "adhoc_sign.zig"),
                .target = b.graph.host,
            }) });
            const sign = b.addRunArtifact(tool);
            sign.setName("rzig-codesign");
            sign.addFileArg(exe.getEmittedBin());
            bin = sign.addOutputFileArg("rzig");
        }
    }
    return .{
        .exe = exe,
        .bin = bin,
        .tests = addTests(b, dir, b.graph.host, r_version),
        .object = linkObject(b, dir, target),
        .marker = markerObject(b, dir, target),
        .shim = if (target.result.os.tag == .linux) dir.path(b, "include/" ++ shim_dir) else null,
    };
}

/// The object rzig adds to every link of its kind, for `target`, which
/// rzig finds in its own directory (compiler.zig's linkObject), so both
/// build.zigs install it beside rzig: on linux dso_fini.o, the
/// finalization object of shared libraries (dso_fini.zig), on x86_64
/// Windows cfguard.o, the Control Flow Guard stub (cfguard.zig), and on
/// aarch64 Windows clear_cache.o, the instruction-cache flush
/// (clear_cache.zig). aarch64 Windows needs no CFG object: clang's ARM64
/// CFG calls only __guard_check_icall_fptr, and zig's libmingw32 defines
/// it there (link-objects-test.sh). None on macOS, which needs none. Each is compiled
/// from objects/<name>.zig (dso_fini.o from zig-toolchain-core's
/// src/shim/dso_fini.zig, `dso_fini_shim`) with the zig that runs this build, for the
/// baseline CPU, ReleaseSmall and stripped: no debug information, so no
/// build path (C compiled for Windows carries CodeView's object-name
/// record, the build machine's path, even at -g0; chore-release-11).
/// zig-toolchain-core's release (build.zig.zon's zig_toolchain_core: the
/// manifest of the project that runs this build names it by url and
/// hash): a file of its source.
pub fn core(b: *std.Build, sub_path: []const u8) std.Build.LazyPath {
    return b.dependency("zig_toolchain_core", .{}).path(sub_path);
}

pub fn linkObject(b: *std.Build, dir: std.Build.LazyPath, target: std.Build.ResolvedTarget) ?LinkObject {
    const t = target.result;
    const stem: []const u8, const triple: []const u8 = switch (t.os.tag) {
        // compiler.zig's linux_target: the glibc floor packages link for
        .linux => .{ "dso_fini", b.fmt("{t}-linux-gnu." ++ floors.majorMinor(floors.glibc), .{t.cpu.arch}) },
        .windows => switch (t.cpu.arch) {
            .x86_64 => .{ "cfguard", "x86_64-windows-gnu" },
            .aarch64 => .{ "clear_cache", "aarch64-windows-gnu" },
            else => return null,
        },
        else => return null,
    };
    const query = std.Target.Query.parse(.{ .arch_os_abi = triple, .cpu_features = "baseline" }) catch |e|
        std.debug.panic("rzig: link object target {s}: {t}", .{ triple, e });
    const resolved = b.resolveTargetQuery(query);
    const mod = b.createModule(.{
        .root_source_file = if (t.os.tag == .linux) core(b, "src/shim/dso_fini.zig") else dir.path(b, b.fmt("objects/{s}.zig", .{stem})),
        .target = resolved,
        .optimize = .ReleaseSmall,
        .strip = true,
        // linux: the object goes into shared libraries
        .pic = if (t.os.tag == .linux) true else null,
    });
    // x86_64 Windows: cfguard.o also carries zig-toolchain-core's setjmp
    // shim (objects/cfguard.zig, register M-3), from core's release
    if (t.os.tag == .windows and t.cpu.arch == .x86_64) mod.addImport("setjmp_shim", b.createModule(.{
        .root_source_file = core(b, "src/shim/setjmp.zig"),
        .target = resolved,
        .optimize = .ReleaseSmall,
        .strip = true,
    }));
    const obj = b.addObject(.{ .name = stem, .root_module = mod });
    return .{ .name = b.fmt("{s}.o", .{stem}), .file = obj.getEmittedBin() };
}

/// linux's C++ runtime marker (b16 T9, design F b): objects/cxx_libcxx.zig,
/// built as `linkObject`'s, which rzig adds to a linux C++ package's
/// shared link when C++ links zig's libc++ (compiler.zig, cxx_marker):
/// R's dynamic loader reads its symbol (patch 0022) and warns when one
/// session loads C++ packages of both runtimes. None off linux, where C++
/// is always zig's libc++.
pub fn markerObject(b: *std.Build, dir: std.Build.LazyPath, target: std.Build.ResolvedTarget) ?LinkObject {
    const t = target.result;
    if (t.os.tag != .linux) return null;
    const triple = b.fmt("{t}-linux-gnu." ++ floors.majorMinor(floors.glibc), .{t.cpu.arch});
    const query = std.Target.Query.parse(.{ .arch_os_abi = triple, .cpu_features = "baseline" }) catch |e|
        std.debug.panic("rzig: marker object target {s}: {t}", .{ triple, e });
    const obj = b.addObject(.{
        .name = marker_stem,
        .root_module = b.createModule(.{
            .root_source_file = dir.path(b, "objects/" ++ marker_stem ++ ".zig"),
            .target = b.resolveTargetQuery(query),
            .optimize = .ReleaseSmall,
            .strip = true,
            .pic = true,
        }),
    });
    return .{ .name = marker_stem ++ ".o", .file = obj.getEmittedBin() };
}

/// zigbuild/tools/macho_exports.zig, beside rzig's directory, as the
/// module `macho_exports`: its --drop cut of a Mach-O export trie, which
/// rzig applies to macOS package links (ziglibs.hideMachoExports; wave
/// 17, M3 b).
fn addMachoExports(b: *std.Build, dir: std.Build.LazyPath, mod: *std.Build.Module) void {
    mod.addAnonymousImport("macho_exports", .{ .root_source_file = dir.path(b, "../macho_exports.zig") });
}

/// zigbuild/patcher/gnu.zig (with the patch.zig beside it) as the module
/// `patcher_gnu`: GNU patch's rules, for the patch applet
/// (patch_applet.zig, wave 18 G7).
fn addPatcher(b: *std.Build, dir: std.Build.LazyPath, mod: *std.Build.Module) void {
    mod.addAnonymousImport("patcher_gnu", .{ .root_source_file = dir.path(b, "../../patcher/gnu.zig") });
}

/// zigbuild/tools/download.zig as the module `download`: the one download
/// code of zigbuild's tools (tries, a child process per try, proxy
/// rules), which the zig-libs cache fetches with (libs.zig, G36).
fn addDownload(b: *std.Build, dir: std.Build.LazyPath, mod: *std.Build.Module) void {
    mod.addAnonymousImport("download", .{ .root_source_file = dir.path(b, "../download.zig") });
}

/// zig-toolchain-core (its release, register S-2) as the module
/// `zig_toolchain_core`: the shared rules compiler.zig applies to every
/// compile and link (compiler.sharedRules, Z-1).
fn addCore(b: *std.Build, mod: *std.Build.Module) void {
    mod.addAnonymousImport("zig_toolchain_core", .{ .root_source_file = core(b, "src/root.zig") });
}

/// The marker object's name (compiler.zig's cxx_marker).
pub const marker_stem = "cxx_libcxx";

/// rzig's unit tests for `target`: the host's, to run here (`add`), or
/// another's, to run on that machine (test-bin).
pub fn addTests(b: *std.Build, dir: std.Build.LazyPath, target: std.Build.ResolvedTarget, r_version: []const u8) *std.Build.Step.Compile {
    const options = b.addOptions();
    options.addOption([]const u8, "r_version", r_version);
    options.addOption([]const u8, "own_target", "");
    const mod = b.createModule(.{
        .root_source_file = dir.path(b, "main.zig"),
        .target = target,
        .optimize = .debug,
    });
    mod.addOptions("build_options", options);
    addMachoExports(b, dir, mod);
    addCore(b, mod);
    addPatcher(b, dir, mod);
    addDownload(b, dir, mod);
    // config.zig's tests read R's Windows Makeconf template as build.zig
    // installs it (its LOCAL_SOFT and R_TOOLS_SOFT lines)
    mod.addAnonymousImport("makeconf_win", .{ .root_source_file = dir.path(b, "../../config/win-common/Makeconf.win") });
    // main.zig's test holds the kit table's Windows applet rows (usr/bin's
    // sh and bash, and the launcher's names) to the applets' table
    mod.addAnonymousImport("kit_tsv", .{ .root_source_file = dir.path(b, "../../toolchain/kit.tsv") });
    // tier1.zig's scheduler tests run this compiler and linker stand-in
    // (testdata/fake_cc.zig), embedded: a program, not a shell script, so
    // they run on Windows too, and wherever the test binary is copied
    const fake_cc = b.addExecutable(.{ .name = "fake-cc", .root_module = b.createModule(.{
        .root_source_file = dir.path(b, "testdata/fake_cc.zig"),
        .target = target,
        .optimize = .safe,
        .strip = true,
    }) });
    mod.addAnonymousImport("fake_cc", .{ .root_source_file = fake_cc.getEmittedBin() });
    // and this program, which crashes with rzig's crash handling
    // (testdata/crash.zig, crash.zig), built as rzig is
    const crash_mod = b.createModule(.{
        .root_source_file = dir.path(b, "testdata/crash.zig"),
        .target = target,
        .optimize = default_optimize,
        .strip = true,
    });
    crash_mod.addAnonymousImport("crash", .{ .root_source_file = dir.path(b, "crash.zig") });
    const crash = b.addExecutable(.{ .name = "crash", .root_module = crash_mod });
    mod.addAnonymousImport("crash_program", .{ .root_source_file = crash.getEmittedBin() });
    return b.addTest(.{ .name = "rzig-test", .root_module = mod });
}
