//! Info-ZIP zip 3.0 built with zig (.github/devdocs/b14-l4/PLAN.md, user
//! decision U4; linux and macOS since build 15, b15 decision WD11 a): the
//! `zip` R CMD INSTALL --build and utils::zip() run (R_ZIPCMD, default
//! "zip"), one exe, in the build-tools group on every OS
//! (R_HOME/bin/toolchain/usr/bin, zigbuild/toolchain/zip.zig), so that a
//! host without zip (python:*-slim, a fresh Windows) zips too:
//!
//!   zig build --build-file zigbuild/zip/build.zig [-Dtarget=<triple>] [--prefix <dir>]
//!
//! installs <prefix>/bin/zip (zip.exe on Windows). Its source is
//! build.zig.zon's lazy `zip` (Info-ZIP's release tarball); the conda
//! recipe can pass its own unpacked copy as -Dsource=<dir>. No makefile or
//! configure runs. Windows: the sources and flags are win32/makefile.gcc's
//! for zip.exe (OBJZ and ziprc.o). linux and macOS: unix/Makefile's OBJZ
//! and OBJI with the flags unix/configure gives there (UNIX,
//! UIDGID_NOT_16BIT, LARGE_FILE_SUPPORT, UNICODE_SUPPORT, HAVE_DIRENT_H,
//! HAVE_TERMIOS_H; run with a C89 compiler, as its probes are written:
//! with zig cc's C defaults every function probe fails and it adds NO_RMDIR,
//! NO_ERRNO and the like). Both with -DNO_ASM in place of the x86 assembly
//! (match.S, crc_i386.S: the C versions, which aarch64 needs anyway), and
//! no bzip2 (zbz2err.c is empty without BZIP2_SUPPORT). zipnote, zipsplit
//! and zipcloak are not built.
//!
//! r-zig's patches (patches/*.patch, `patches` below) are applied in Zig
//! (zigbuild/patcher/patch.zig, the path dependency r_zig_patcher, as
//! zigbuild/make's are) for Windows, whose code they change, to copies of
//! the sources they change, which compile in their place; a hunk that does
//! not apply exactly stops the build. They call zigbuild/winpath's
//! longpath.zig (the path dependency r_zig_winpath), which the Windows
//! exe links.
//!
//! The target's default is R's floors, as zigbuild/make's: linux glibc
//! 2.17, macOS 13.0, the GNU ABI on Windows, at the baseline CPU. It links
//! libc only: glibc on linux, libSystem on macOS, and kernel32, user32
//! and advapi32 (makefile.gcc's LIBS) and the UCRT on Windows.
const std = @import("std");
const patch = @import("r_zig_patcher").patch;

pub const version = "3.0";

/// r-zig's patches, applied in this order for Windows (each file's header
/// says what and why; zigbuild/toolchain/zip.zig ships them with zip's
/// licence): paths past MAX_PATH (backlog N15-7).
pub const patches = [_][]const u8{
    "patches/0001-long-paths.patch",
};

/// unix/Makefile's OBJZ (less unix.o and zbz2err.o) and OBJI, which
/// win32/makefile.gcc's OBJZ1 and OBJZ2 also list.
const common_srcs = [_][]const u8{
    "zip.c",  "crypt.c", "ttyio.c",   "zipfile.c", "zipup.c", "fileio.c",
    "util.c", "crc32.c", "globals.c", "deflate.c", "trees.c",
};
/// win32/makefile.gcc's OBJZ2 less OBJA, and OBJZS.
const windows_srcs = [_][]const u8{ "win32/win32.c", "win32/win32zip.c", "win32/win32i64.c", "win32/nt.c" };
/// unix/Makefile's unix.o.
const unix_srcs = [_][]const u8{"unix/unix.c"};

/// Windows: the UTF-8 code page and long paths (b15-native ND-5),
/// zigbuild/toolchain/pkgconf.zig's manifest (its test checks the copies
/// are the same text). zip takes its arguments with the ANSI API: with
/// it, R CMD INSTALL --build's archive path and utils::zip()'s names
/// (R's own code page is UTF-8 since R 4.2) reach zip whole, also outside
/// the system's code page. win32/zip.rc has no manifest of its own.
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
    const supported_os = t.os.tag == .windows or t.os.tag == .linux or t.os.tag == .macos;
    if (!supported_os or (t.cpu.arch != .x86_64 and t.cpu.arch != .aarch64)) {
        std.debug.print("error: zip is built for x86_64 and aarch64 linux, macOS and windows-gnu, not {t}-{t}\n", .{ t.cpu.arch, t.os.tag });
        b.getInstallStep().dependOn(&b.addFail("unsupported target").step);
        return;
    }
    const windows = t.os.tag == .windows;
    const source = b.option([]const u8, "source", "zip " ++ version ++ "'s source, unpacked (the conda build's; else build.zig.zon's zip)");

    const raw_dir: []const u8 = if (source) |s| s else blk: {
        const dep = b.lazyDependency("zip", .{}) orelse return;
        break :blk dep.builder.root.root_dir.path orelse ".";
    };
    // absolute: every compile maps it away (-ffile-prefix-map)
    const src_dir = std.Io.Dir.cwd().realPathFileAlloc(b.graph.io, raw_dir, b.allocator) catch |err| {
        std.debug.print("error: zip: cannot resolve its source {s} ({t})\n", .{ raw_dir, err });
        b.getInstallStep().dependOn(&b.addFail("zip's source").step);
        return;
    };
    const src: std.Build.LazyPath = .{ .cwd_relative = src_dir };

    const mod = b.createModule(.{
        .target = target,
        .optimize = .ReleaseSmall,
        .link_libc = true,
        .strip = true,
        // 1990s C: the makefiles build it without sanitizers
        .sanitize_c = .off,
    });
    mod.addIncludePath(src);
    mod.addIncludePath(src.path(b, if (windows) "win32" else "unix"));

    var flags: std.ArrayList([]const u8) = .empty;
    flags.appendSlice(b.allocator, &.{
        // makefile.gcc's -O2 (unix/configure says -O3; Debian builds the
        // unix zip with -O2)
        "-O2",
        "-DNO_ASM",
        // K&R definitions and implicit declarations: C89 as zip was written
        "-std=gnu89",
        "-Wno-deprecated-non-prototype",
        "-Wno-implicit-function-declaration",
        "-Wno-int-conversion",
        "-Wno-incompatible-pointer-types",
        // reproducible: no build date in `zip -v` (win32.c's and unix.c's
        // COMPILE_DATE is empty without __DATE__)
        "-U__DATE__",
        "-Wno-builtin-macro-redefined",
        b.fmt("-ffile-prefix-map={s}/=", .{src_dir}),
    }) catch @panic("OOM");
    if (windows) {
        // makefile.gcc's CFLAGS and LOC
        flags.appendSlice(b.allocator, &.{ "-DWIN32", "-DFORCE_WIN32_OVER_UNIX" }) catch @panic("OOM");
        // zip.h's `#define CR 13` breaks mingw-w64's winnt.h (a struct
        // member named CR, IMAGE_ARM64_RUNTIME_FUNCTION_ENTRY_XDATA) in the
        // sources that include <windows.h> after it: each object is
        // compiled from a wrapper that includes <windows.h> first and then
        // the source by its absolute path (its own "..." includes still
        // start from its directory), as zigbuild/busybox's autoconf.h
        // wrappers.
        const src_fwd = std.mem.replaceOwned(u8, b.allocator, src_dir, "\\", "/") catch @panic("OOM");
        // A patched source is its own wrapper: <windows.h>, then its text
        // after `#line 1 "<path>"`, so __FILE__ is the tarball's path, as
        // -ffile-prefix-map makes it for the others; its "..." includes
        // start from its own directory in the tree (-iquote).
        const patched = applyPatches(b, src_dir) orelse return;
        const gen = b.addWriteFiles();
        for (common_srcs ++ windows_srcs) |f| {
            if (patched.get(f)) |text| {
                _ = gen.add(f, b.fmt("#include <windows.h>\n#line 1 \"{s}\"\n{s}", .{ f, text }));
                const dir = f[0 .. std.mem.lastIndexOfScalar(u8, f, '/') orelse 0];
                const own = std.mem.concat(b.allocator, []const u8, &.{ flags.items, &.{ "-iquote", b.fmt("{s}/{s}", .{ src_dir, dir }) } }) catch @panic("OOM");
                mod.addCSourceFiles(.{ .root = gen.getDirectory(), .files = &.{f}, .flags = own });
            } else {
                _ = gen.add(f, b.fmt("#include <windows.h>\n#include \"{s}/{s}\"\n", .{ src_fwd, f }));
                mod.addCSourceFiles(.{ .root = gen.getDirectory(), .files = &.{f}, .flags = flags.items });
            }
        }
        // longpath.zig's functions, which the patches call
        const longpath = b.createModule(.{
            .root_source_file = b.dependency("r_zig_winpath", .{}).path("longpath.zig"),
            .target = target,
            .optimize = .ReleaseSmall,
            .link_libc = true,
            .strip = true,
        });
        mod.addObject(b.addObject(.{ .name = "longpath", .root_module = longpath }));
        // ziprc.o: the version resource
        mod.addWin32ResourceFile(.{ .file = src.path(b, "win32/zip.rc"), .include_paths = &.{src.path(b, "win32")} });
        for ([_][]const u8{ "user32", "advapi32" }) |l| mod.linkSystemLibrary(l, .{});
    } else {
        // unix/configure's CFLAGS on linux and macOS (above)
        flags.appendSlice(b.allocator, &.{
            "-DUNIX",
            "-DUIDGID_NOT_16BIT",
            "-DLARGE_FILE_SUPPORT",
            "-DUNICODE_SUPPORT",
            "-DHAVE_DIRENT_H",
            "-DHAVE_TERMIOS_H",
        }) catch @panic("OOM");
        mod.addCSourceFiles(.{ .root = src, .files = &(common_srcs ++ unix_srcs), .flags = flags.items });
    }
    const exe = b.addExecutable(.{
        .name = "zip",
        .root_module = mod,
        .win32_manifest = if (windows) b.addWriteFiles().add("zip.manifest", manifest) else null,
    });
    b.installArtifact(exe);

    // `zig build test`: the built zip stores a file and lists it back
    // (`-sf`, its own reader of the archive; host targets only).
    const t_step = b.step("test", "Run the built zip on a small file (native target only)");
    if (b.graph.host.result.os.tag == t.os.tag and b.graph.host.result.cpu.arch == t.cpu.arch) {
        const wf = b.addWriteFiles();
        _ = wf.add("hello.txt", "hello from zip\n");
        const zip = b.addRunArtifact(exe);
        zip.setCwd(wf.getDirectory());
        zip.addArgs(&.{ "-q", "-X" });
        const archive = zip.addOutputFileArg("t.zip");
        zip.addArg("hello.txt");
        const list = b.addRunArtifact(exe);
        list.addArg("-sf");
        list.addFileArg(archive);
        list.addCheck(.{ .expect_stdout_match = "  hello.txt\n" });
        list.addCheck(.{ .expect_stdout_match = "Total 1 entries" });
        t_step.dependOn(&list.step);
    }
}

/// `patches` applied to the sources they change: path -> patched text, or
/// null (the build fails) when one does not apply.
fn applyPatches(b: *std.Build, src_dir: []const u8) ?std.StringHashMapUnmanaged([]const u8) {
    // The patches read the source tree, which zig's configure cache does
    // not track.
    b.graph.poisonCache();
    var out: std.StringHashMapUnmanaged([]const u8) = .empty;
    for (patches) |pp| {
        const text = std.Io.Dir.cwd().readFileAlloc(b.graph.io, b.root.joinString(b.allocator, pp) catch @panic("OOM"), b.allocator, .limited(1 << 20)) catch |err|
            return fail(b, "zip: cannot read {s} ({t})", .{ pp, err });
        const files = patch.parse(b.allocator, text) catch |err| return fail(b, "zip: {s} ({t})", .{ pp, err });
        for (files) |f| {
            if (out.contains(f.path)) return fail(b, "zip: {s} changes {s} again", .{ pp, f.path });
            if (!compiledOnWindows(f.path)) return fail(b, "zip: {s} changes {s}, which zip for Windows does not compile", .{ pp, f.path });
            const original = std.Io.Dir.cwd().readFileAlloc(b.graph.io, b.fmt("{s}/{s}", .{ src_dir, f.path }), b.allocator, .limited(16 << 20)) catch |err|
                return fail(b, "zip: cannot read {s}/{s} ({t})", .{ src_dir, f.path, err });
            const patched = patch.apply(b.allocator, original, f) catch |err|
                return fail(b, "zip: {s} does not apply to {s} ({t})", .{ pp, f.path, err });
            out.put(b.allocator, f.path, patched) catch @panic("OOM");
        }
    }
    return out;
}

fn compiledOnWindows(path: []const u8) bool {
    for (common_srcs ++ windows_srcs) |f| if (std.mem.eql(u8, f, path)) return true;
    return false;
}

fn fail(b: *std.Build, comptime fmt: []const u8, args: anytype) ?std.StringHashMapUnmanaged([]const u8) {
    std.debug.print("error: " ++ fmt ++ "\n", args);
    b.getInstallStep().dependOn(&b.addFail("zip's patches").step);
    return null;
}
