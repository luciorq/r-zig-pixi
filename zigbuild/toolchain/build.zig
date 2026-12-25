//! The toolchain tree (feat-standalone-toolchain B30; PHASE3 open point A
//! (a)): the toolchain groups' third-party files, copied unchanged from
//! the env R is built in (CONDA_PREFIX) into
//! <prefix>/lib/R/bin/toolchain/<dir>/ (Windows:
//! <prefix>/Library/lib/R/bin/toolchain/<dir>/), each directory with
//! SOURCES and LICENSES/ (point 3). Its own build root, as rzig's is:
//!   zig build --build-file zigbuild/toolchain/build.zig --prefix <tree> -Dprefix=<tree>
//! needs no R source and runs no R configure. scripts/zig-toolchain.sh
//! (pixi run toolchain) installs dist/toolchain/R-<ver>-zig with it, and
//! package-standalone.sh's toolchain mode archives the groups from there
//! (B17). `test` runs kit.zig's, conda.zig's, wheel.zig's, pkgconf.zig's, make.zig's,
//! busybox.zig's, zip.zig's, cmake.zig's, mirror.zig's and tools/addons.zig's unit tests (pixi run toolchain-test). With -Dbase it writes the R tree's records instead
//! (PHASE8 open points A a, F a; installBase, below):
//!   zig build --build-file zigbuild/toolchain/build.zig --prefix <R tree> -Dprefix=<R tree> -Dbase
//! which scripts/zig-build.sh runs after zig build. zig 0.17's
//! configure step does not see --prefix, so -Dprefix repeats it: this
//! build reads the tree and the env's records at configure time. Each
//! directory's SOURCES is written at make time by sources_tool.zig (a
//! built file's line needs its sha256).
//!
//! What it installs, today's third-party files (phase 3's table, zig/ from
//! phase 5, flang/ from phase 6, usr/'s built tools since build 13-15).
//! Which directories and names each OS has, and which group each is in,
//! is the kit table's (kit.tsv, read by kit.zig; wave 19 G15): this build
//! copies, unpacks and compiles its rows of the build machine's OS
//! (kitDirs, and build()'s loop over the rows it compiles):
//!   zig/       compilers    upstream zig, PyPI's ziglang wheel as
//!                           fetch-zig pins it (B4, phase 5): zig and
//!                           lib/, LICENSES/ziglang/ from the wheel's
//!                           dist-info, SOURCES from its RECORD
//!   flang/     compilers    flang's compile set from the env (B9 a):
//!                           flang-zig's driver as bin/flang (once),
//!                           flang-rt-zig's intrinsic and OpenMP
//!                           modules and its static runtime, by their
//!                           conda-meta records; no cfg, no lld, no
//!                           ISO_Fortran_binding.h (PHASE6 open point V)
//!   openmp/    compilers    llvm-openmp's omp.h and the headers beside it
//!                           (B22); Windows also libomp.lib
//!   libstdcxx/ compilers    linux: libstdcxx-devel_linux-64's (or
//!                           _linux-aarch64's) C++ headers, every file of
//!                           its record under lib/gcc/<triple>/<version>/
//!                           include/c++/, at the same path (rzig's
//!                           libstdcxx.zig takes the highest version
//!                           there; feat-linux-libstdcxx). Not its
//!                           runtime or archives: packages link the
//!                           runtime R loads, the base's lib/. macOS and
//!                           Windows have none (libc++)
//!   usr/       build-tools  the tools R's makefiles and packages' configure
//!                           scripts run, all compiled by this build from
//!                           their release sources, on both channels and
//!                           every OS (one group, b15 decision ND-D1 a):
//!                           GNU make as usr/bin/make (make.zig,
//!                           zigbuild/make/build.zig, installMake; backlog
//!                           L7; on Windows since build 15) and Info-ZIP
//!                           zip as usr/bin/zip (zip.zig, installZip;
//!                           b14-l4 U4, linux and macOS since build 15,
//!                           WD11 a); Windows also rzig as sh.exe and
//!                           bash.exe, its POSIX applets (sed, awk, grep,
//!                           find, coreutils; zigbuild/tools/rzig/applets,
//!                           build 20), r-zig's applet launcher under every
//!                           other applet name, which starts sh.exe
//!                           --rzig-applet NAME, and cygpath.exe
//!                           (zigbuild/busybox/; b15 ND-D3 a, ND-D5 a),
//!                           busybox-w32's busybox.exe under its own name
//!                           (busybox.zig, installBusybox), which the
//!                           launcher starts for tar, gzip, gunzip, zcat,
//!                           uncompress, xz, unzip and patch, pkgconf as
//!                           pkgconf.exe and pkg-config.exe (pkgconf.zig,
//!                           installPkgconf; B43), and rzig as
//!                           dlltool.exe, for rustc (installRzigNames;
//!                           backlog N15-17). No MSYS2 file: until
//!                           build 14 Windows' usr/ held conda-forge's m2
//!                           packages' tools and an etc/fstab, and the
//!                           native set sat in native/ (r-zig-native-tools)
//!   rcmd/      build-tools  linux and macOS: pkgconf as rcmd/pkgconf and
//!                           rcmd/pkg-config (pkgconf.zig,
//!                           installPkgconf; wave 19, W18-MS-D5 a), R
//!                           CMD's own tools, which etc/Rcmd_environ puts
//!                           first on R CMD's PATH and no plain session
//!                           has (W18-MS-D2 b); R's tree adds rcmd/patch
//!                           and rcmd/curl (rzig, R's build.zig)
//!   cmake/     extras       libs-zig-pixi's zig-cmake, CMake's release
//!                           built with zig (feat-extras-group; wave 19
//!                           W19-CM d): bin/cmake and share/cmake-<v>/
//!                           {Modules,Templates}, the env's files under
//!                           zig-libs/<triple>/ (cmakeDir). cmake has
//!                           the zig-* libraries linked in (curl,
//!                           libarchive, libuv ...): SOURCES names each
//!                           of those packages and LICENSES/zig-cmake/
//!                           has their texts, from the package's LINKED
//!                           list (Dir.linked)
//! (Windows' binutils are rzig's own names beside it, R's base, since
//! feat-win-zig-binutils: no binutils/ directory, B24's conda copies gone.)
//! Which group holds which directory: kit.tsv's group column (and
//! scripts/env.sh's group_dirs, which repeats it for the shell scripts).
//!
//! Each file's package is the conda-meta record whose `files` lists its
//! path (conda.zig). SOURCES names the package, its URL and sha256, where
//! its program comes from (its recipe's sources, P3-C) and the feedstock
//! that built it, and each file with the package's sha256 of it;
//! LICENSES/<package>/ is the package's info/licenses/. Both come from the
//! package cache the env was installed from (the record's
//! extracted_package_dir). A package that ships no licence files
//! (libstdcxx-devel here; libgcc, libstdcxx and libfreetype6 in the R
//! tree) has the texts r-zig took by hand from its source archive in
//! licenses/<package>/ beside this file, for the version its VERSION names
//! (PHASE7 open point E a, PHASE8 open point H a; its README says how). A
//! file no record lists, one with a prefix placeholder (conda rewrote it),
//! a package with no licence files (none here either, or for another
//! version), or a GPL one whose recipe lists no source stops this build
//! and names it.
//! R's own build (build.zig) never reads the package cache. zig/'s files
//! are the wheel's, each with the wheel's own sha256 of it (its RECORD,
//! the counterpart of paths_data), in a SOURCES block of the same shape
//! (wheel.zig; PHASE5 open points A, B, C): the wheel's URL and sha256
//! and the source of its zig come from fetch-zig's marker, which
//! scripts/zig-toolchain.sh passes the directory of as -Dziglang=<dir>.
//! cmake/ is a copy directory as flang/ is. Its program is static: the
//! zig-* packages it was linked from are no file of the tree but their
//! code in it, and not in the env either (zig-cmake has no run
//! dependencies, libs D310). zig-cmake ships their list (LINKED) and
//! their licence texts (libs D317), so its block has a `linked:` line per
//! package (name, version, build) and its LICENSES/ has those texts.
//!
//! The conda build (conda-stage, zigbuild/conda/stage.zig) runs this
//! into the env itself (--prefix and -Dprefix are the env): there conda's own packages
//! provide every file where it is looked for: only what this build
//! compiles is installed, which no conda package provides: usr/bin's
//! make and zip, from the recipe's make and zip sources (-Dmake=<dir>,
//! -Dzip=<dir>), pkgconf (Windows usr/bin, unix rcmd/) from the pkgconf
//! source (-Dpkgconf=<dir>), and on Windows also its busybox, from the
//! busybox source (-Dbusybox=<dir>; the
//! standalone build fetches the same tarballs as build.zig.zon's lazy
//! `pkgconf`, `make`, `busybox` and `zip`), and rzig as dlltool.exe,
//! from this repository's rzig sources. No zig/ or flang/ there:
//! conda keeps
//! conda-forge's zig and flang-pixi's flang-zig, through r-zig-compilers
//! (B30), and conda-forge's cmake, through r-zig-extras; the conda build
//! fetches nothing (PHASE5 open point J; zig-toolchain.sh skips fetch-zig
//! by the same test as prefix_is_env below).
const std = @import("std");
const mem = std.mem;
const conda = @import("conda.zig");
const wheel = @import("wheel.zig");
const pkgconf = @import("pkgconf.zig");
const make = @import("make.zig");
const busybox = @import("busybox.zig");
const zip = @import("zip.zig");
const cmake = @import("cmake.zig");
const kit = @import("kit.zig");
const sources_tool = @import("sources_tool.zig");

/// A file a directory copies from the env.
const Copy = struct {
    /// In the env, relative to its prefix: the path in its package.
    from: []const u8,
    /// In the directory.
    to: []const u8,
    /// A missing file stops the build; an optional one is left out.
    required: bool = true,
};

/// Every regular file of `package`'s record under `from` (relative to
/// the env), installed at the same path less a leading `strip`:
/// flang-rt-zig's modules and runtime, whose triple directory differs per
/// platform and whose module set follows LLVM (B9 a; PHASE6 open point A),
/// and libstdcxx-devel's C++ headers. None stops the build. Never
/// installed into the env (the conda build), as no copy is (PHASE6 Cc4).
const Tree = struct {
    package: []const u8,
    from: []const u8,
    /// Only the files of this base name.
    name: ?[]const u8 = null,
    /// Only the files whose path has this directory in it, below `from`:
    /// libstdcxx-devel's include/c++/ under lib/gcc/<triple>/<version>/,
    /// whose version the record gives, not a constant here.
    within: ?[]const u8 = null,
    /// What the copy's path loses: win-64's `Library/` (flang/'s trees).
    strip: []const u8 = "Library/",
};

/// A group directory under R_HOME/bin/toolchain and what it copies: its
/// copies first, then its trees.
const Dir = struct {
    name: []const u8,
    copies: []const Copy,
    trees: []const Tree = &.{},
    /// A static program of the directory, its package and that package's
    /// list of what it links (cmake/).
    linked: ?LinkedInto = null,
    /// More licence texts, which the package installs in the env and its
    /// info/licenses/ lacks (cmake/).
    texts: ?Texts = null,
};

/// A program a directory copies that has static archives of other
/// packages linked in: zig-cmake's cmake, which libs-zig-pixi links from
/// the zig-* archives of its host env. Which archives the linker took is
/// that build's to know, and none of those packages is in this env
/// (zig-cmake has no run dependencies, libs D310), so the package ships
/// the list: `list` (in the env), LINKED, one line per package
/// (cmake.parseLinked), and `licenses`<name>/, each one's licence texts
/// (libs D317). Each package of the list gets a `linked:` line naming
/// `to` in `package`'s block, and its texts reach `package`'s LICENSES/
/// with Dir.texts (`licenses` is below Texts.from). A list that is
/// missing, empty or malformed, or a package with no texts, stops the
/// build. Never when the prefix is the env, as no copy is.
const LinkedInto = struct {
    package: []const u8,
    list: []const u8,
    licenses: []const u8,
    /// The program, in the directory.
    to: []const u8,
};

/// Every file of `package` under `from` (in the env) that its
/// info/licenses/ has not at the same path below it, into
/// LICENSES/<package>/ at that path.
const Texts = struct {
    package: []const u8,
    from: []const u8,
};

/// llvm-openmp's headers: omp.h, which makes rzig add -lomp to a -fopenmp
/// link, and the ones beside it where the env has them (win-64's
/// llvm-openmp ships only omp.h and ompx.h): the list the R trees carried
/// in their include/ until phase 3, now in openmp/include, where rzig
/// looks (B22, B40).
fn ompHeaders(comptime include: []const u8) [4]Copy {
    return .{
        .{ .from = include ++ "omp.h", .to = "include/omp.h" },
        .{ .from = include ++ "ompx.h", .to = "include/ompx.h", .required = false },
        .{ .from = include ++ "omp-tools.h", .to = "include/omp-tools.h", .required = false },
        .{ .from = include ++ "ompt.h", .to = "include/ompt.h", .required = false },
    };
}

/// flang-zig's LLVM major, which names flang-rt-zig's directories
/// (lib/clang/<major>/). It is the pin's (pixi.toml: flang-zig 23.1.5): a
/// new major moves the pin, this constant and SOURCES together. R's
/// build.zig (findFlangRt) and rzig (flang_rt.modulesDir) scan
/// lib/clang/* instead, because they must find whatever flang the env or
/// PATH has; this build copies what the pin says (PHASE6 open point A2).
const llvm_major = "23";

/// flang/ (B9 a; PHASE6 open points A, B, C): flang-zig's driver as
/// bin/flang (`driver`, the real file, not its flang softlink), and
/// flang-rt-zig's every module directory (linux and macOS one, win-64's
/// two twins) and its static runtime, under `prefix` (win-64's
/// `Library/`). No cfg: zig-fc passes the modules path; no lld: zig links.
fn flangDir(comptime prefix: []const u8, comptime driver: []const u8) Dir {
    const exe = if (mem.endsWith(u8, driver, ".exe")) ".exe" else "";
    const clang = prefix ++ "lib/clang/" ++ llvm_major ++ "/";
    return .{ .name = "flang", .copies = &.{.{ .from = driver, .to = "bin/flang" ++ exe }}, .trees = &.{
        .{ .package = "flang-rt-zig", .from = clang ++ "finclude/flang/" },
        .{ .package = "flang-rt-zig", .from = clang ++ "lib/", .name = "libflang_rt.runtime.a" },
    } };
}

/// A copy directory of kit.tsv (source conda) on `os` and `arch`: what
/// it copies from the env. flang/ and openmp/ on every OS, libstdcxx/ on
/// linux; which directory each OS has is the kit's.
fn copyDir(tool: []const u8, os: kit.Os, arch: std.Target.Cpu.Arch) ?Dir {
    const win = os == .windows;
    if (mem.eql(u8, tool, "flang"))
        return if (win) comptime flangDir("Library/", "Library/bin/flang.exe") else comptime flangDir("", "bin/flang-" ++ llvm_major);
    if (mem.eql(u8, tool, "openmp"))
        return if (win) comptime .{ .name = "openmp", .copies = &(ompHeaders("Library/include/") ++ [_]Copy{
            .{ .from = "Library/lib/libomp.lib", .to = "lib/libomp.lib" },
        }) } else comptime .{ .name = "openmp", .copies = &ompHeaders("include/") };
    if (mem.eql(u8, tool, "libstdcxx") and os == .linux)
        return if (arch == .aarch64) comptime libstdcxxDir("aarch64") else comptime libstdcxxDir("x86_64");
    if (mem.eql(u8, tool, "cmake")) return switch (os) {
        .linux => if (arch == .aarch64) comptime cmakeDir("zig-libs/aarch64-linux-gnu/", "") else comptime cmakeDir("zig-libs/x86_64-linux-gnu/", ""),
        .macos => if (arch == .aarch64) comptime cmakeDir("zig-libs/aarch64-macos/", "") else comptime cmakeDir("zig-libs/x86_64-macos/", ""),
        .windows => if (arch == .aarch64) comptime cmakeDir("Library/zig-libs/aarch64-windows-gnu/", ".exe") else comptime cmakeDir("Library/zig-libs/x86_64-windows-gnu/", ".exe"),
    };
    return null;
}

/// cmake/ (the extras group; wave 19 W19-CM d): zig-cmake's program and
/// its modules and templates, the package's files under its zig-libs
/// sub-prefix `sub` (libs-zig-pixi's CONTRACT.md: zig-libs/<triple>/,
/// Windows under Library/; the triples are zig-toolchain-core's
/// zig_libs), at the same paths below cmake/: bin/cmake finds its modules
/// at ../share/cmake-<major>.<minor> from its own place. Not the package's
/// licenses/ and provenance/ beside them: the texts go to LICENSES/
/// (Dir.texts), as every package's do.
fn cmakeDir(comptime sub: []const u8, comptime exe: []const u8) Dir {
    return .{
        .name = "cmake",
        .copies = &.{},
        .trees = &.{
            .{ .package = cmake.package, .from = sub ++ "bin/", .name = "cmake" ++ exe, .strip = sub },
            .{ .package = cmake.package, .from = sub ++ cmake.data_dir ++ "/", .strip = sub },
        },
        .linked = .{ .package = cmake.package, .list = sub ++ cmake.linked_list, .licenses = sub ++ cmake.linked_licenses, .to = "bin/cmake" ++ exe },
        .texts = .{ .package = cmake.package, .from = sub ++ "licenses/cmake/" },
    };
}

/// linux: libstdc++'s C++ headers (the compilers group), from the
/// libstdcxx-devel package of the build machine's arch: every file under
/// lib/gcc/<triple>/<version>/include/c++/, at its path in the env.
fn libstdcxxDir(comptime arch: []const u8) Dir {
    return .{ .name = "libstdcxx", .copies = &.{}, .trees = &.{.{
        .package = "libstdcxx-devel_linux-" ++ (if (mem.eql(u8, arch, "x86_64")) "64" else arch),
        .from = "lib/gcc/" ++ arch ++ "-conda-linux-gnu/",
        .within = "/include/c++/",
        .strip = "",
    }} };
}

/// Whether kit.tsv has the tool on `os` (zig/).
fn kitHas(os: kit.Os, tool: []const u8) bool {
    for (kit.rows) |*r| if (r.on(os) and mem.eql(u8, r.tool, tool)) return true;
    return false;
}

/// The group directories of this OS, in kit.tsv's order: its copy
/// directories (copyDir) and the directories of what this build compiles
/// (usr/ on every OS: make and zip; Windows also rzig as sh, bash and
/// dlltool, the applet launcher, cygpath, busybox-w32 and pkgconf; linux and macOS rcmd/:
/// pkgconf, R CMD's own tools beside the base's rzig as patch and curl), whose
/// built files the build adds (BuiltDir). zig/ has its own step
/// (installZig).
fn kitDirs(b: *std.Build, os: kit.Os, arch: std.Target.Cpu.Arch) ![]const Dir {
    var dirs: std.ArrayList(Dir) = .empty;
    for (kit.rows) |*r| {
        if (!r.on(os)) continue;
        const d: Dir = switch (r.source) {
            .conda => copyDir(r.tool, os, arch) orelse
                return fail("kit.tsv: the toolchain build has no copy list for {s} on {t}", .{ r.tool, os }),
            .built, .own, .rzig => if (r.toolchainBuilt()) .{ .name = r.top(), .copies = &.{} } else continue,
            // installZig
            .wheel => if (mem.eql(u8, r.tool, "zig")) continue else return fail("kit.tsv: the toolchain build does not unpack {s} ({t})", .{ r.tool, r.source }),
            .host, .gone => continue,
        };
        if (!mem.eql(u8, d.name, r.top()))
            return fail("kit.tsv: {s} is in {s}/, its copy list in {s}/", .{ r.tool, r.top(), d.name });
        for (dirs.items) |x| {
            if (mem.eql(u8, x.name, d.name)) break;
        } else try dirs.append(b.allocator, d);
    }
    return dirs.items;
}

pub fn build(b: *std.Build) !void {
    const arena = b.allocator;
    const io = b.graph.io;

    const test_step = b.step("test", "Run the conda-meta and wheel readers', SOURCES writer's and pkgconf's and cmake's pins' unit tests");
    // the pin tests read the recipe (paths)
    const root_abs = try buildRoot(b, io);
    const paths = b.addOptions();
    paths.addOption([]const u8, "recipe", b.fmt("{s}/../../recipe/recipe.yaml", .{root_abs}));
    // kit.zig's test: the README's tool table (wave 19 G15)
    paths.addOption([]const u8, "readme", b.fmt("{s}/../../README.md", .{root_abs}));
    // cmake.zig's test: the zig-cmake pin
    paths.addOption([]const u8, "pixi_toml", b.fmt("{s}/../../pixi.toml", .{root_abs}));
    paths.addOption([]const u8, "busybox", b.fmt("{s}/../busybox/build.zig", .{root_abs}));
    paths.addOption([]const u8, "busybox_zon", b.fmt("{s}/../busybox/build.zig.zon", .{root_abs}));
    paths.addOption([]const u8, "zip_zon", b.fmt("{s}/../zip/build.zig.zon", .{root_abs}));
    paths.addOption([]const u8, "make_build", b.fmt("{s}/../make/build.zig", .{root_abs}));
    paths.addOption([]const u8, "zip_build", b.fmt("{s}/../zip/build.zig", .{root_abs}));
    // b17: the build tools' source packages and the script that unpacks them
    paths.addOption([]const u8, "recipe_sources", b.fmt("{s}/../../recipe-sources/recipe.yaml", .{root_abs}));
    paths.addOption([]const u8, "toolchain_sh", b.fmt("{s}/../../scripts/zig-toolchain.sh", .{root_abs}));
    // the download code mirror.zig shares with zigbuild/tools/fetch.zig
    const download_zig = b.graph.cwdRelativePath(b.fmt("{s}/../tools/download.zig", .{root_abs}));
    const download_mod = b.createModule(.{ .root_source_file = download_zig });
    for ([_]std.Build.LazyPath{
        b.path("conda.zig"),
        b.path("wheel.zig"),
        // the kit table, the recipe's lists and the README's table (wave
        // 19 G15)
        b.path("kit.zig"),
        // the openblas-zen-check task's tool (b15-blas OB-1), run by `zig run`
        b.graph.cwdRelativePath(b.fmt("{s}/../tools/openblas_zen_check.zig", .{root_abs})),
        // the Windows zips' DOS times (package-standalone.sh; b15
        // decision CX-F5 d), run by `zig run`
        b.graph.cwdRelativePath(b.fmt("{s}/../tools/ziptime.zig", .{root_abs})),
        // the add-on table's reader (zigbuild/addons.tsv; scripts/env.sh's
        // addon_files and addon_check), run by `zig run`
        b.graph.cwdRelativePath(b.fmt("{s}/../tools/addons.zig", .{root_abs})),
        b.path("pkgconf.zig"),
        b.path("make.zig"),
        b.path("busybox.zig"),
        b.path("zip.zig"),
        b.path("cmake.zig"),
        // release.yaml's source mirror (b15-release SR4), run by `zig run`,
        // and its downloads
        b.path("mirror.zig"),
        download_zig,
        // the patch applier zigbuild/busybox/build.zig and
        // zigbuild/make/build.zig use (zigbuild/patcher), busybox's usage
        // header writer, and r-zig's launcher and cygpath it builds (their
        // host-testable parts)
        b.graph.cwdRelativePath(b.fmt("{s}/../patcher/patch.zig", .{root_abs})),
        b.graph.cwdRelativePath(b.fmt("{s}/../busybox/usage_h.zig", .{root_abs})),
        b.graph.cwdRelativePath(b.fmt("{s}/../busybox/applet.zig", .{root_abs})),
        b.graph.cwdRelativePath(b.fmt("{s}/../busybox/cygpath.zig", .{root_abs})),
    }) |root| {
        const mod = b.createModule(.{
            .root_source_file = root,
            .target = b.graph.host,
        });
        mod.addOptions("paths", paths);
        mod.addImport("download", download_mod);
        test_step.dependOn(&b.addRunArtifact(b.addTest(.{ .root_module = mod })).step);
    }
    const ziglang = b.option([]const u8, "ziglang", "PyPI's ziglang wheel, unpacked (scripts/fetch-zig.sh's directory): the compilers group's zig/");
    const pkgconf_dir = b.option([]const u8, "pkgconf", "pkgconf's source tarball, unpacked (the conda build's; else build.zig.zon's pkgconf): Windows' usr/bin/pkgconf.exe, unix rcmd/pkgconf");
    const make_dir = b.option([]const u8, "make", "GNU make's source tarball, unpacked (the conda build's; else build.zig.zon's make): usr/bin/make (Windows make.exe)");
    const busybox_dir = b.option([]const u8, "busybox", "busybox-w32's source tarball, unpacked (the conda build's; else build.zig.zon's busybox): Windows usr/bin/busybox.exe");
    const zip_dir = b.option([]const u8, "zip", "Info-ZIP zip's source tarball, unpacked (the conda build's; else build.zig.zon's zip): usr/bin/zip (Windows zip.exe)");
    const r_version = b.option([]const u8, "r-version", "R's version, which rzig names in the text for a missing toolchain group: Windows' usr/bin/dlltool.exe (scripts/zig-toolchain.sh passes R_VERSION)");
    const base = b.option(bool, "base", "Write the records of the R tree at --prefix (its files from the env) instead of the toolchain tree") orelse false;
    const linked_records = b.option(bool, "linked-records", "With -Dbase and -Dprefix the env (the conda build): write the records of the zig-libs archives R's binaries link (SOURCES, the packages' licence texts) into --prefix, the work dir recipe.yaml's license_file reads, and remove R's build's list from the env") orelse false;
    // zig 0.17's configure step does not see --prefix (the maker installs
    // there): -Dprefix names the same directory, which the toolchain tree's
    // copies, records and prefix_is_env read now. scripts/zig-toolchain.sh
    // and zig-build.sh pass both; for `test` zig-toolchain.sh leaves it
    // out, so only the unit tests run and nothing is fetched (offline).
    const prefix_opt = b.option([]const u8, "prefix", "The same directory as --prefix (zig 0.17's configure step does not see --prefix): the toolchain tree, or with -Dbase the R tree");

    // This configure step reads the env's conda-meta, the package cache and
    // the tree at -Dprefix: nothing zig's configure cache can track.
    b.graph.poisonCache();
    const env = b.graph.environ_map.get("CONDA_PREFIX") orelse
        return fail("CONDA_PREFIX is not set: run through pixi (pixi run toolchain)", .{});
    const os = b.graph.host.result.os.tag;
    const prefix = try mem.replaceOwned(u8, arena, prefix_opt orelse {
        b.getInstallStep().dependOn(&b.addFail("pass -Dprefix=<dir>, the same directory as --prefix (scripts/zig-toolchain.sh and zig-build.sh do)").step);
        return;
    }, "\\", "/");
    const prefix_is_env = samePhysicalDir(io, arena, prefix, env);
    if (base) return installBase(b, io, env, prefix, prefix_is_env, os, linked_records);
    const tc = if (os == .windows) "Library/lib/R/bin/toolchain" else "lib/R/bin/toolchain";
    const kit_os = kit.osOf(os) orelse return fail("the toolchain tree is built on linux, macOS or Windows, not {t} (kit.tsv)", .{os});
    const dirs = try kitDirs(b, kit_os, b.graph.host.result.cpu.arch);

    const records = try readRecords(b, io, env, try dirNeedles(b, dirs));
    var summary: std.ArrayList(u8) = .empty;
    // What this build compiles, kit.tsv's rows of this OS that are a
    // group's program (Row.toolchainBuilt), each into its directory under
    // its names: usr/bin's make (installMake) and zip (installZip), and on
    // Windows busybox-w32 (installBusybox), r-zig's launcher
    // (installLauncher) and cygpath (installCygpath), pkgconf
    // (installPkgconf) and rzig as sh.exe, bash.exe and dlltool.exe
    // (installRzigNames, one rzig for its rows): on both
    // channels, one directory on every OS (ND-D1 a); linux and macOS:
    // pkgconf in rcmd/, R CMD's own tools (W18-MS-D2 b, W18-MS-D5 a).
    // error.LazyDependencyNeeded, returned from here, makes zig fetch
    // build.zig.zon's make, zip, busybox or pkgconf and run this configure
    // step again.
    var built: std.ArrayList(BuiltDir) = .empty;
    var own: ?Own = null;
    var busybox_dep: ?Busybox = null;
    var rzig_bin: ?std.Build.LazyPath = null;
    for (kit.rows) |*r| {
        if (!r.on(kit_os) or !r.toolchainBuilt()) continue;
        const files: []const BuiltFile = if (mem.eql(u8, r.tool, "make"))
            try installMake(b, io, tc, make_dir, r)
        else if (mem.eql(u8, r.tool, "zip"))
            try installZip(b, io, tc, zip_dir, r)
        else if (mem.eql(u8, r.tool, "pkgconf"))
            try installPkgconf(b, io, tc, pkgconf_dir, r)
        else if (mem.eql(u8, r.tool, "busybox-w32"))
            try installBusybox(b, io, tc, try busyboxDep(b, io, busybox_dir, &busybox_dep), r)
        else if (mem.eql(u8, r.tool, "launcher") or mem.eql(u8, r.tool, "archivers"))
            try installLauncher(b, tc, try busyboxDep(b, io, busybox_dir, &busybox_dep), try ownRecord(b, io, tc, r, &own), r)
        else if (mem.eql(u8, r.tool, "cygpath"))
            try installCygpath(b, tc, try busyboxDep(b, io, busybox_dir, &busybox_dep), try ownRecord(b, io, tc, r, &own), r)
        else if (r.source == .rzig)
            try installRzigNames(b, io, tc, r_version, try ownRecord(b, io, tc, r, &own), r, &rzig_bin)
        else
            return fail("kit.tsv: the toolchain build does not build {s} ({t}, {s}/)", .{ r.tool, r.source, r.dir });
        for (built.items) |*bd| {
            if (mem.eql(u8, bd.dir, r.top())) {
                bd.files = try mem.concat(arena, BuiltFile, &.{ bd.files, files });
                break;
            }
        } else try built.append(arena, .{ .dir = r.top(), .files = files });
    }
    // SOURCES' writer, run when a directory's files are made
    // (sources_tool.zig).
    const tool = b.addExecutable(.{ .name = "sources_tool", .root_module = b.createModule(.{
        .root_source_file = b.path("sources_tool.zig"),
        .target = b.graph.host,
    }) });
    for (dirs) |d| {
        const dest: std.Build.InstallDir = .{ .custom = b.fmt("{s}/{s}", .{ tc, d.name }) };
        var copies: std.ArrayList(conda.Copy) = .empty;
        for (d.copies) |c| {
            // the env's own packages provide every copy where it is
            // looked for (the conda build; B41's binutils were the one
            // exception until feat-win-zig-binutils)
            if (prefix_is_env) continue;
            const src = b.fmt("{s}/{s}", .{ env, c.from });
            if (!pathExists(io, src)) {
                if (!c.required) continue;
                return fail("{s} is missing from the env {s}: the toolchain tree's {s}/ copies it", .{ c.from, env, d.name });
            }
            try copies.append(arena, try copyOf(b, records, src, c.from, c.to, dest));
        }
        // Trees are the standalone tree's only: skipped when the prefix is
        // the env, as copies are, before their files are
        // listed or an empty one stops the build (PHASE6 Cc4).
        for (d.trees) |t| {
            if (prefix_is_env) continue;
            var n: usize = 0;
            for (try conda.under(arena, records, t.package, t.from)) |from| {
                const file_name = from[mem.lastIndexOfScalar(u8, from, '/').? + 1 ..];
                if (t.name) |name| {
                    if (!mem.eql(u8, file_name, name)) continue;
                }
                if (t.within) |w| {
                    if (mem.indexOf(u8, from[t.from.len..], w) == null) continue;
                }
                const src = b.fmt("{s}/{s}", .{ env, from });
                if (!pathExists(io, src))
                    return fail("{s} is missing from the env {s}, though {s}'s record lists it: the toolchain tree's {s}/ copies it", .{ from, env, t.package, d.name });
                try copies.append(arena, try copyOf(b, records, src, from, conda.inDir(from, t.strip), dest));
                n += 1;
            }
            if (n == 0) return fail("{s}'s record lists no {s} under {s} in the env {s}: the toolchain tree's {s}/ copies {s}", .{
                t.package, t.name orelse "file", t.from, env, d.name, if (t.name == null) "every file there" else "it",
            });
        }
        // The packages linked into the directory's static program
        // (Dir.linked): after its copies, so only where it is copied.
        if (d.linked) |l| if (copies.items.len > 0) try copies.appendSlice(arena, try linkedPackages(b, io, env, records, d.name, l));
        const own_files: []const BuiltFile = for (built.items) |bd| {
            if (mem.eql(u8, d.name, bd.dir)) break bd.files;
        } else &.{};
        if (copies.items.len == 0 and own_files.len == 0) continue;
        for (records) |*r| {
            if (r.upstream != null) continue;
            for (copies.items) |c| {
                if (c.record == r) {
                    r.upstream = try readUpstream(b, io, r);
                    break;
                }
            }
        }

        try installSources(b, tool, copies.items, own_files, dest);

        try summary.print(arena, "{s}{s}/ (", .{ if (summary.items.len == 0) "" else ", ", d.name });
        var packages: std.ArrayList(*const conda.Record) = .empty;
        for (copies.items) |c| {
            if (mem.indexOfScalar(*const conda.Record, packages.items, c.record) != null) continue;
            if (packages.items.len > 0) try summary.appendSlice(arena, ", ");
            try installLicenses(b, io, c.record, dest, b.fmt("LICENSES/{s}", .{c.record.name}));
            if (d.texts) |t| if (mem.eql(u8, t.package, c.record.name)) try installEnvTexts(b, io, env, records, c.record, t, dest);
            try summary.appendSlice(arena, c.record.name);
            try packages.append(arena, c.record);
        }
        var built_names: std.ArrayList(*const conda.Record) = .empty;
        for (own_files) |f| {
            if (mem.indexOfScalar(*const conda.Record, built_names.items, f.record) != null) continue;
            try summary.print(arena, "{s}{s} (built)", .{ if (packages.items.len + built_names.items.len > 0) ", " else "", f.record.name });
            try built_names.append(arena, f.record);
        }
        try summary.appendSlice(arena, ")");
    }
    // The compilers group's zig/ (B4): never into the env (B30, open point
    // J). A failing step, not a configure error, when the wheel is not
    // given, so that `test` (toolchain-test) runs without it.
    if (!prefix_is_env and kitHas(kit_os, "zig")) {
        if (ziglang) |dir| {
            try installZig(b, io, try mem.replaceOwned(u8, arena, dir, "\\", "/"), tc, os);
            try summary.print(arena, "{s}zig/ (ziglang)", .{if (summary.items.len == 0) "" else ", "});
        } else {
            b.getInstallStep().dependOn(&b.addFail("the toolchain tree's zig/ comes from PyPI's ziglang wheel: run pixi run toolchain (scripts/zig-toolchain.sh runs fetch-zig and passes -Dziglang=<dir>)").step);
        }
    }
    std.debug.print("r-zig: toolchain tree {s}: {s}{s}\n", .{
        prefix,
        if (summary.items.len == 0) "nothing to install" else summary.items,
        if (prefix_is_env) " (the prefix is the env)" else "",
    });
}

/// The env's file `src`, `from` in its package, installed as `to` in the
/// directory `dest`: its owner and sha256 by path (conda.find), or the
/// reason it cannot be copied, which stops the build.
fn copyOf(b: *std.Build, records: []const conda.Record, src: []const u8, from: []const u8, to: []const u8, dest: std.Build.InstallDir) !conda.Copy {
    const copy = conda.find(records, from, to) catch |err| {
        const name = if (conda.owner(records, from)) |r| r.name else "";
        return switch (err) {
            error.NoOwner => fail("{s}: no package of the env lists it in conda-meta, so its source and licence are unknown", .{from}),
            error.TwoOwners => fail("{s}: two packages of the env list it (a clobber), so which one installed it is unknown", .{from}),
            error.NotInPathsData, error.NoSha256 => fail("{s}: {s}'s conda-meta record has no sha256 for it (paths_data)", .{ from, name }),
            error.PrefixPlaceholder => fail("{s}: conda rewrote it at install ({s} has a prefix placeholder in it), so the env's file names the env and is not the package's", .{ from, name }),
        };
    };
    b.getInstallStep().dependOn(&b.addInstallFileWithDir(b.graph.cwdRelativePath(src), dest, to).step);
    return copy;
}

/// What the toolchain build compiles itself for a group directory, not a
/// copy from the env: its files and their record.
const BuiltDir = struct {
    /// The group directory.
    dir: []const u8,
    files: []const BuiltFile,
};

/// A file the toolchain build compiles, as SOURCES lists it.
const BuiltFile = struct {
    record: *const conda.Record,
    from: []const u8,
    to: []const u8,
    file: std.Build.LazyPath,
};

/// pkgconf, one exe (pkgconf.zig) under two names, for this machine, on
/// both channels: Windows' usr/bin/pkgconf.exe and pkg-config.exe, with
/// LICENSES/pkgconf/, its COPYING and the mingw-w64 CRT's (zig links its
/// CRT startup into every exe); linux's and macOS' rcmd/pkgconf and
/// rcmd/pkg-config, R CMD's own tools (W18-MS-D2 b), with
/// rcmd/LICENSES/pkgconf/COPYING; and the record SOURCES (usr/SOURCES,
/// rcmd/SOURCES) writes for it: the tarball's URL and
/// sha256 (pkgconf.zig's, which the recipe and build.zig.zon pin), the
/// zig that built it in place of a conda build string, and this repository
/// as its recipe. The source: `dir` (-Dpkgconf, the conda build's
/// unpacked source), else build.zig.zon's lazy `pkgconf`, which zig
/// fetches into zigbuild/toolchain/zig-pkg/.
fn installPkgconf(b: *std.Build, io: std.Io, tc: []const u8, dir: ?[]const u8, row: *const kit.Row) ![]const BuiltFile {
    const arena = b.allocator;
    const src = if (dir) |d| d else blk: {
        // Not yet fetched: zig fetches it and runs this configure step
        // again (std.Build.dependencyLazy).
        const dep = try b.dependencyLazy("pkgconf", .{});
        break :blk dep.builder.root.root_dir.path orelse ".";
    };
    const abs = try realPath(b, io, src);
    const host = b.graph.host.result;
    const win = host.os.tag == .windows;
    const exe = pkgconf.add(b, host.os.tag, host.cpu.arch, abs) catch return error.ToolchainBuild;
    const dest = groupDir(b, tc, row);
    const bin = exe.getEmittedBin();
    const copying = b.fmt("{s}/COPYING", .{abs});
    if (!pathExists(io, copying)) return fail("pkgconf: {s} is missing (LICENSES/pkgconf/COPYING)", .{copying});
    b.getInstallStep().dependOn(&b.addInstallFileWithDir(b.graph.cwdRelativePath(copying), dest, "LICENSES/pkgconf/COPYING").step);
    if (win) b.getInstallStep().dependOn(&b.addInstallFileWithDir(std.Build.LazyPath.zig_lib.path(b, "libc/mingw/COPYING"), dest, "LICENSES/pkgconf/mingw-w64-crt-COPYING").step);
    const record = try arena.create(conda.Record);
    record.* = .{
        .name = "pkgconf",
        .version = pkgconf.version,
        .build = b.fmt("zig{s}_{t}-{t}{s}", .{ @import("builtin").zig_version_string, host.cpu.arch, host.os.tag, if (win) "-gnu" else "" }),
        .url = pkgconf.url,
        .sha256 = pkgconf.sha256,
        .license = pkgconf.license,
        .upstream = .{
            .sources = try arena.dupe(conda.Source, &.{.{ .url = pkgconf.url, .sha256 = pkgconf.sha256 }}),
            .feedstock = "https://github.com/luciorq/r-zig-pixi",
            .commit = "zigbuild/toolchain/pkgconf.zig",
        },
    };
    return installNames(b, row, record, if (win) "pkgconf.exe" else "pkgconf", bin, dest);
}

/// GNU make (make.zig), compiled by zigbuild/make/build.zig (the
/// r_zig_make path dependency) for this machine at R's floors (glibc
/// 2.17, macOS 13.0, baseline CPU; Windows: the GNU ABI), on both
/// channels, as usr/bin/make (backlog L7; Windows make.exe, since build 15:
/// m2-make until then, b13-build D12); LICENSES/make/: COPYING (Windows
/// also the mingw-w64 CRT's, which zig links into every exe, and r-zig's
/// Zig sources make.exe links, zig/), r-zig's
/// patches (patches/, make.patches) and SOURCE, where its source is
/// (GPL-3.0-or-later: the exact tarball, which SOURCES names with its
/// sha256, and those patches are the complete source), as
/// installBusybox's; and the record SOURCES writes for it, as
/// installPkgconf's. The source: `dir` (-Dmake, the conda build's
/// unpacked source), else build.zig.zon's lazy `make`.
fn installMake(b: *std.Build, io: std.Io, tc: []const u8, dir: ?[]const u8, row: *const kit.Row) ![]const BuiltFile {
    const arena = b.allocator;
    const src = if (dir) |d| d else blk: {
        const dep = try b.dependencyLazy("make", .{});
        break :blk dep.builder.root.root_dir.path orelse ".";
    };
    const abs = try realPath(b, io, src);
    const exe = b.dependency("r_zig_make", .{ .source = abs }).artifact("make");
    const dest = groupDir(b, tc, row);
    const bin = exe.getEmittedBin();
    const host = b.graph.host.result;
    const name = if (host.os.tag == .windows) "make.exe" else "make";
    const copying = b.fmt("{s}/COPYING", .{abs});
    if (!pathExists(io, copying)) return fail("make: {s} is missing (LICENSES/make/COPYING)", .{copying});
    b.getInstallStep().dependOn(&b.addInstallFileWithDir(b.graph.cwdRelativePath(copying), dest, "LICENSES/make/COPYING").step);
    if (host.os.tag == .windows)
        b.getInstallStep().dependOn(&b.addInstallFileWithDir(std.Build.LazyPath.zig_lib.path(b, "libc/mingw/COPYING"), dest, "LICENSES/make/mingw-w64-crt-COPYING").step);
    const source_note = b.addWriteFiles().add("SOURCE", b.fmt(
        \\{s} in bin/, which SOURCES (beside LICENSES/) lists under make,
        \\is GNU make {s}, licensed GPL-3.0-or-later (COPYING), modified and
        \\built with zig by r-zig's zigbuild/make/build.zig. Its complete
        \\source is this release tarball
        \\  {s}
        \\  sha256 {s}
        \\with r-zig's patches in patches/ beside this file applied in name
        \\order (make for Windows' shell lists as unix make's; paths past
        \\MAX_PATH on Windows; each says what it changes and why), and on
        \\Windows r-zig's Zig sources in zig/ beside it, which make.exe
        \\links (opendir and readdir, and the \\?\ form of a long path).
        \\The configuration (zigbuild/make/config/; Windows: the tarball's
        \\src/config.h.W32) and the build script are in r-zig's repository
        \\and its conda recipe's source:
        \\  {s}
        \\
    , .{ name, make.version, make.url, make.sha256, "https://github.com/luciorq/r-zig-pixi" }));
    b.getInstallStep().dependOn(&b.addInstallFileWithDir(source_note, dest, "LICENSES/make/SOURCE").step);
    // r-zig's patches to make, part of its source (SOURCE)
    const patch_dir = b.fmt("{s}/../make", .{try buildRoot(b, io)});
    for (make.patches) |p| {
        const file = b.fmt("{s}/{s}", .{ patch_dir, p });
        if (!pathExists(io, file)) return fail("make: {s} is missing (LICENSES/make/{s})", .{ file, p });
        b.getInstallStep().dependOn(&b.addInstallFileWithDir(b.graph.cwdRelativePath(file), dest, b.fmt("LICENSES/make/{s}", .{p})).step);
    }
    // Windows: r-zig's Zig sources make.exe links, part of its source
    if (host.os.tag == .windows) for (make.windows_zig) |z| {
        const file = b.fmt("{s}/{s}", .{ patch_dir, z });
        if (!pathExists(io, file)) return fail("make: {s} is missing (LICENSES/make/zig/)", .{file});
        b.getInstallStep().dependOn(&b.addInstallFileWithDir(b.graph.cwdRelativePath(file), dest, b.fmt("LICENSES/make/zig/{s}", .{std.fs.path.basename(z)})).step);
    };
    const record = try arena.create(conda.Record);
    record.* = .{
        .name = "make",
        .version = make.version,
        .build = b.fmt("zig{s}_{t}-{t}{s}", .{ @import("builtin").zig_version_string, host.cpu.arch, host.os.tag, if (host.os.tag == .windows) "-gnu" else "" }),
        .url = make.url,
        .sha256 = make.sha256,
        .license = make.license,
        .upstream = .{
            .sources = try arena.dupe(conda.Source, &.{.{ .url = make.url, .sha256 = make.sha256 }}),
            .feedstock = "https://github.com/luciorq/r-zig-pixi",
            .commit = "zigbuild/make/build.zig",
        },
    };
    return installNames(b, row, record, name, bin, dest);
}

/// Info-ZIP zip (zip.zig), compiled by zigbuild/zip/build.zig (the
/// r_zig_zip path dependency) for this machine at R's floors, as make's,
/// on both channels, as usr/bin/zip (Windows zip.exe, b14-l4 U4; linux
/// and macOS since build 15, WD11 a); LICENSES/zip/: its LICENSE (Windows
/// also the mingw-w64 CRT's, r-zig's patches (patches/, zip.patches), the
/// Zig source they call (zig/) and SOURCE, which says so); and the record
/// SOURCES writes for it, as installMake's. The source: `dir` (-Dzip, the conda build's unpacked
/// source), else build.zig.zon's lazy `zip`.
fn installZip(b: *std.Build, io: std.Io, tc: []const u8, dir: ?[]const u8, row: *const kit.Row) ![]const BuiltFile {
    const arena = b.allocator;
    const src = if (dir) |d| d else blk: {
        const dep = try b.dependencyLazy("zip", .{});
        break :blk dep.builder.root.root_dir.path orelse ".";
    };
    const abs = try realPath(b, io, src);
    const exe = b.dependency("r_zig_zip", .{ .source = abs }).artifact("zip");
    const dest = groupDir(b, tc, row);
    const bin = exe.getEmittedBin();
    const host = b.graph.host.result;
    const name = if (host.os.tag == .windows) "zip.exe" else "zip";
    const license = b.fmt("{s}/LICENSE", .{abs});
    if (!pathExists(io, license)) return fail("zip: {s} is missing (LICENSES/zip/LICENSE)", .{license});
    b.getInstallStep().dependOn(&b.addInstallFileWithDir(b.graph.cwdRelativePath(license), dest, "LICENSES/zip/LICENSE").step);
    if (host.os.tag == .windows) {
        b.getInstallStep().dependOn(&b.addInstallFileWithDir(std.Build.LazyPath.zig_lib.path(b, "libc/mingw/COPYING"), dest, "LICENSES/zip/mingw-w64-crt-COPYING").step);
        // r-zig's patches to zip for Windows and the Zig source they call
        // (zip.patches, zip.windows_zig), and SOURCE, which says so: the
        // license asks that an altered version be marked as one
        const zip_dir = b.fmt("{s}/../zip", .{try buildRoot(b, io)});
        for (zip.patches ++ zip.windows_zig) |p| {
            const file = b.fmt("{s}/{s}", .{ zip_dir, p });
            if (!pathExists(io, file)) return fail("zip: {s} is missing (LICENSES/zip/)", .{file});
            const to = if (mem.endsWith(u8, p, ".zig")) b.fmt("zig/{s}", .{std.fs.path.basename(p)}) else p;
            b.getInstallStep().dependOn(&b.addInstallFileWithDir(b.graph.cwdRelativePath(file), dest, b.fmt("LICENSES/zip/{s}", .{to})).step);
        }
        const source_note = b.addWriteFiles().add("SOURCE", b.fmt(
            \\{s} in bin/, which SOURCES (beside LICENSES/) lists under zip,
            \\is Info-ZIP zip {s} (LICENSE), altered and built with zig by
            \\r-zig's zigbuild/zip/build.zig: not the original from Info-ZIP.
            \\Its source is this release tarball
            \\  {s}
            \\  sha256 {s}
            \\with r-zig's patches in patches/ beside this file applied in name
            \\order (paths past MAX_PATH; each says what it changes and why),
            \\and r-zig's Zig source in zig/ beside it, which zip.exe links.
            \\The build script is in r-zig's repository and its conda recipe's
            \\source:
            \\  {s}
            \\
        , .{ name, zip.version, zip.url, zip.sha256, "https://github.com/luciorq/r-zig-pixi" }));
        b.getInstallStep().dependOn(&b.addInstallFileWithDir(source_note, dest, "LICENSES/zip/SOURCE").step);
    }
    const record = try arena.create(conda.Record);
    record.* = .{
        .name = "zip",
        .version = zip.version,
        .build = b.fmt("zig{s}_{t}-{t}{s}", .{ @import("builtin").zig_version_string, host.cpu.arch, host.os.tag, if (host.os.tag == .windows) "-gnu" else "" }),
        .url = zip.url,
        .sha256 = zip.sha256,
        .license = zip.license,
        .upstream = .{
            .sources = try arena.dupe(conda.Source, &.{.{ .url = zip.url, .sha256 = zip.sha256 }}),
            .feedstock = "https://github.com/luciorq/r-zig-pixi",
            .commit = "zigbuild/zip/build.zig",
        },
    };
    return installNames(b, row, record, name, bin, dest);
}

/// A row's group directory under R_HOME/bin/toolchain (usr/ for
/// usr/bin), where its files, SOURCES and LICENSES/ go.
fn groupDir(b: *std.Build, tc: []const u8, row: *const kit.Row) std.Build.InstallDir {
    return .{ .custom = b.fmt("{s}/{s}", .{ tc, row.top() }) };
}

/// A name of a row as a path in its group directory: bin/make.exe in
/// usr/ for usr/bin's make on Windows, pkgconf in rcmd/.
fn namePath(b: *std.Build, row: *const kit.Row, name: []const u8) []const u8 {
    const ext = kit.exe(kit.osOf(b.graph.host.result.os.tag).?);
    const sub = row.sub();
    return if (sub.len == 0) b.fmt("{s}{s}", .{ name, ext }) else b.fmt("{s}/{s}{s}", .{ sub, name, ext });
}

/// The built file `bin` installed under each of the row's names in
/// `dest`, its group directory, as SOURCES lists them (`from`, the file's
/// own name, under `record`).
fn installNames(b: *std.Build, row: *const kit.Row, record: *const conda.Record, from: []const u8, bin: std.Build.LazyPath, dest: std.Build.InstallDir) ![]const BuiltFile {
    const files = try b.allocator.alloc(BuiltFile, row.names.len);
    for (row.names, files) |n, *f| {
        f.* = .{ .record = record, .from = from, .to = namePath(b, row, n), .file = bin };
        b.getInstallStep().dependOn(&b.addInstallFileWithDir(bin, dest, f.to).step);
    }
    return files;
}

/// zigbuild/busybox/build.zig (the r_zig_busybox path dependency) for
/// busybox-w32's source: `dir` (-Dbusybox, the conda build's unpacked
/// source), else build.zig.zon's lazy `busybox`. One for busybox, r-zig's
/// launcher and cygpath, which it builds beside busybox.
const Busybox = struct { dep: *std.Build.Dependency, abs: []const u8 };

fn busyboxDep(b: *std.Build, io: std.Io, dir: ?[]const u8, memo: *?Busybox) !Busybox {
    if (memo.*) |m| return m;
    const src = if (dir) |d| d else blk: {
        const dep = try b.dependencyLazy("busybox", .{});
        break :blk dep.builder.root.root_dir.path orelse ".";
    };
    const abs = try realPath(b, io, src);
    memo.* = .{ .dep = b.dependency("r_zig_busybox", .{ .source = abs }), .abs = abs };
    return memo.*.?;
}

/// Windows' busybox-w32 in usr/ (b14-l4 PLAN.md; the build tools' sh,
/// sed, awk, grep and coreutils since build 15, ND-D1 a; native/ of the
/// opt-in r-zig-native-tools in build 14): busybox.zig, compiled by
/// zigbuild/busybox/build.zig (busyboxDep), as bin/busybox.exe and a copy
/// under each other name of kit.tsv's busybox-w32 row (sh and bash, b15
/// ND-D6 a). LICENSES/busybox-w32/: its LICENSE, the mingw-w64 CRT's,
/// r-zig's patches (patches/, busybox.patches), and SOURCE, where its
/// source is (GPL-2.0-only: the exact tarball, which SOURCES names with
/// its sha256, and those patches are the complete source).
fn installBusybox(b: *std.Build, io: std.Io, tc: []const u8, bb: Busybox, row: *const kit.Row) ![]const BuiltFile {
    const arena = b.allocator;
    const abs = bb.abs;
    const dest = groupDir(b, tc, row);
    const bin = bb.dep.artifact("busybox").getEmittedBin();
    const arch = b.graph.host.result.cpu.arch;
    const record = try arena.create(conda.Record);
    record.* = .{
        .name = "busybox-w32",
        .version = busybox.version,
        .build = b.fmt("zig{s}_{t}-windows-gnu", .{ @import("builtin").zig_version_string, arch }),
        .url = busybox.url,
        .sha256 = busybox.sha256,
        .license = busybox.license,
        .upstream = .{
            .sources = try arena.dupe(conda.Source, &.{.{ .url = busybox.url, .sha256 = busybox.sha256 }}),
            .feedstock = "https://github.com/luciorq/r-zig-pixi",
            .commit = "zigbuild/busybox/build.zig",
        },
    };
    const files = try installNames(b, row, record, "busybox.exe", bin, dest);
    const license = b.fmt("{s}/LICENSE", .{abs});
    if (!pathExists(io, license)) return fail("busybox: {s} is missing (LICENSES/busybox-w32/LICENSE)", .{license});
    const crt = std.Build.LazyPath.zig_lib.path(b, "libc/mingw/COPYING");
    const wf = b.addWriteFiles();
    const source_note = wf.add("SOURCE", b.fmt(
        \\bin/busybox.exe, which SOURCES (beside LICENSES/) lists under
        \\busybox-w32 (`file: busybox.exe -> bin/busybox.exe`), is
        \\busybox-w32 {s}, licensed GPL-2.0-only (LICENSE), modified and built
        \\with zig by r-zig's zigbuild/busybox/build.zig. The shell and tools
        \\in bin/ are r-zig's own (MIT, LICENSES/r-zig/), which SOURCES lists
        \\under r-zig: rzig as sh.exe and bash.exe (`file: rzig.exe -> ...`)
        \\and its applet launcher (`file: applet.exe -> ...`), which starts
        \\busybox.exe for tar, gzip, gunzip, zcat, uncompress, xz, unzip and
        \\patch. busybox-w32's complete
        \\source is this release tarball
        \\  {s}
        \\  sha256 {s}
        \\with r-zig's patches in patches/ beside this file applied in name
        \\order (MSYS2-style drive paths and the shell's imported values as
        \\they are, the checksum applets' long options, an applet started by
        \\its 8.3 name, paths past MAX_PATH; each says what it changes and
        \\why). The configuration (zigbuild/busybox/config/) and the build
        \\script are in r-zig's repository, {s}, and its conda recipe's
        \\source.
        \\
    , .{ busybox.version, busybox.url, busybox.sha256, "https://github.com/luciorq/r-zig-pixi" }));
    for ([_]struct { std.Build.LazyPath, []const u8 }{
        .{ b.graph.cwdRelativePath(license), "busybox-w32/LICENSE" },
        .{ crt, "busybox-w32/mingw-w64-crt-COPYING" },
        .{ source_note, "busybox-w32/SOURCE" },
    }) |l| b.getInstallStep().dependOn(&b.addInstallFileWithDir(l[0], dest, b.fmt("LICENSES/{s}", .{l[1]})).step);
    // r-zig's patches to busybox-w32, part of its source (SOURCE)
    const patch_dir = b.fmt("{s}/../busybox", .{try buildRoot(b, io)});
    for (busybox.patches) |p| {
        const file = b.fmt("{s}/{s}", .{ patch_dir, p });
        if (!pathExists(io, file)) return fail("busybox: {s} is missing (LICENSES/busybox-w32/{s})", .{ file, p });
        b.getInstallStep().dependOn(&b.addInstallFileWithDir(b.graph.cwdRelativePath(file), dest, b.fmt("LICENSES/busybox-w32/{s}", .{p})).step);
    }
    return files;
}

/// r-zig's launcher (zigbuild/busybox/applet.zig, built beside busybox by
/// busyboxDep) under each name of kit.tsv's launcher row, rzig's applets
/// but sh and bash (b15 ND-D3 a, ND-D6 a; build 20), and of its archivers
/// row, as bin/<name>.exe: it starts sh.exe, rzig, as `sh.exe
/// --rzig-applet NAME`, or for an archivers name busybox.exe as
/// `busybox.exe NAME` (applet.zig's busybox_tools). Its record is r-zig's
/// own (`own`, ownRecord).
fn installLauncher(b: *std.Build, tc: []const u8, bb: Busybox, own: *const conda.Record, row: *const kit.Row) ![]const BuiltFile {
    const launcher = bb.dep.artifact("applet").getEmittedBin();
    const dest = groupDir(b, tc, row);
    const names = if (row.busybox_names) try busybox.launcherNames(b.allocator) else row.names;
    const files = try b.allocator.alloc(BuiltFile, names.len);
    for (names, files) |n, *f| {
        f.* = .{ .record = own, .from = "applet.exe", .to = namePath(b, row, n), .file = launcher };
        b.getInstallStep().dependOn(&b.addInstallFileWithDir(launcher, dest, f.to).step);
    }
    return files;
}

/// r-zig's cygpath (zigbuild/busybox/cygpath.zig, built beside busybox
/// by busyboxDep; b15 ND-D5 a) as bin/cygpath.exe, under r-zig's own
/// record (`own`, ownRecord).
fn installCygpath(b: *std.Build, tc: []const u8, bb: Busybox, own: *const conda.Record, row: *const kit.Row) ![]const BuiltFile {
    return installNames(b, row, own, "cygpath.exe", bb.dep.artifact("cygpath").getEmittedBin(), groupDir(b, tc, row));
}

/// The record of r-zig's own programs in Windows' usr/bin (busybox's
/// launcher and cygpath, rzig as dlltool.exe): this repository's, MIT
/// (busybox.own_package, own_version, own_license), with LICENSES/r-zig/
/// its MIT text (ownLicense) in the group directory of the first row that
/// asks for it (`memo`); r-zig's programs in two directories would need
/// the text in both, which this build refuses.
const Own = struct { record: *const conda.Record, top: []const u8 };

fn ownRecord(b: *std.Build, io: std.Io, tc: []const u8, row: *const kit.Row, memo: *?Own) !*const conda.Record {
    const arena = b.allocator;
    if (memo.*) |m| {
        if (!mem.eql(u8, m.top, row.top()))
            return fail("kit.tsv: r-zig's programs in {s}/ and {s}/ (LICENSES/r-zig/ is written in one)", .{ m.top, row.top() });
        return m.record;
    }
    const dest = groupDir(b, tc, row);
    const own_license = try ownLicense(b, io, "LICENSES/r-zig/LICENSE");
    b.getInstallStep().dependOn(&b.addInstallFileWithDir(b.graph.cwdRelativePath(own_license), dest, "LICENSES/r-zig/LICENSE").step);
    const own = try arena.create(conda.Record);
    own.* = .{
        .name = busybox.own_package,
        .version = busybox.own_version,
        .build = b.fmt("zig{s}_{t}-windows-gnu", .{ @import("builtin").zig_version_string, b.graph.host.result.cpu.arch }),
        .url = "https://github.com/luciorq/r-zig-pixi",
        .license = busybox.own_license,
        .upstream = .{
            .sources = try arena.dupe(conda.Source, &.{.{ .git = "https://github.com/luciorq/r-zig-pixi" }}),
            .feedstock = "https://github.com/luciorq/r-zig-pixi",
            .commit = "zigbuild/busybox/applet.zig zigbuild/busybox/cygpath.zig zigbuild/tools/rzig",
        },
    };
    memo.* = .{ .record = own, .top = row.top() };
    return own;
}

/// Windows' usr/bin rzig rows (kit.tsv's source rzig there), one rzig
/// under each row's names (`memo`: built once): dlltool.exe (backlog
/// N15-17), which rustc runs
/// from Rcmd_environ's PATH for a windows-gnu crate's raw-dylib import
/// libraries (windows-targets', string2path's; b15-langs Q2 A, F16, F17)
/// and which runs `zig dlltool` when started as dlltool (binutils.zig),
/// and sh.exe and bash.exe, the POSIX applets' shell (applets/, build
/// 20), which the launcher's names start too.
/// Built here from rzig's sources (zigbuild/tools/rzig) as R's build.zig
/// builds the rzig in R_HOME/bin/toolchain (rzig's build.zig `add`, for
/// build.zig's Windows target): the GNU ABI, the baseline CPU,
/// ReleaseSafe, stripped, and R's version (`r_version`, -Dr-version) in
/// its texts. So the build-tools group has it on every channel (the
/// standalone archive, r-zig-build-tools, the wheel), from this build
/// alone. rzig's build.zig is outside this build root, which cannot import
/// it, so its module setup is repeated: main.zig with build_options'
/// r_version and own_target (empty: native) and the macho_exports,
/// zig_toolchain_core, patcher_gnu (zigbuild/patcher/gnu.zig, the patch
/// applet's) and download (zigbuild/tools/download.zig, the zig-libs
/// cache's fetches, libs.zig, G36) modules. Its
/// record is r-zig's own (`own`, ownRecord).
fn installRzigNames(b: *std.Build, io: std.Io, tc: []const u8, r_version: ?[]const u8, own: *const conda.Record, row: *const kit.Row, memo: *?std.Build.LazyPath) ![]const BuiltFile {
    if (memo.*) |bin| return installNames(b, row, own, "rzig.exe", bin, groupDir(b, tc, row));
    const version = r_version orelse {
        b.getInstallStep().dependOn(&b.addFail("pass -Dr-version=<R's version> (scripts/zig-toolchain.sh passes R_VERSION): usr/bin's dlltool.exe, sh.exe and bash.exe are rzig, whose texts name it").step);
        return &.{};
    };
    const rzig_dir = b.fmt("{s}/../tools/rzig", .{try buildRoot(b, io)});
    const options = b.addOptions();
    options.addOption([]const u8, "r_version", version);
    // a native rzig: its own target is the one it runs on (rzig's
    // build.zig passes a conda subdir only for a cross R's, S11-D15)
    options.addOption([]const u8, "own_target", "");
    const mod = b.createModule(.{
        .root_source_file = b.graph.cwdRelativePath(b.fmt("{s}/main.zig", .{rzig_dir})),
        .target = b.resolveTargetQuery(.{ .abi = .gnu, .cpu_model = .baseline }),
        .optimize = .safe,
        .strip = true,
    });
    mod.addOptions("build_options", options);
    mod.addAnonymousImport("macho_exports", .{ .root_source_file = b.graph.cwdRelativePath(b.fmt("{s}/../macho_exports.zig", .{rzig_dir})) });
    mod.addAnonymousImport("zig_toolchain_core", .{ .root_source_file = b.dependency("zig_toolchain_core", .{}).path("src/root.zig") });
    mod.addAnonymousImport("patcher_gnu", .{ .root_source_file = b.graph.cwdRelativePath(b.fmt("{s}/../../patcher/gnu.zig", .{rzig_dir})) });
    mod.addAnonymousImport("download", .{ .root_source_file = b.graph.cwdRelativePath(b.fmt("{s}/../download.zig", .{rzig_dir})) });
    const bin = b.addExecutable(.{ .name = "rzig", .root_module = mod }).getEmittedBin();
    memo.* = bin;
    return installNames(b, row, own, "rzig.exe", bin, groupDir(b, tc, row));
}

/// A group directory's SOURCES: conda.zig's writer, run by sources_tool
/// when the directory's files are made, from a spec written now (the
/// copies' lines are known at configure time, a built file's sha256 only
/// once it is built; zig 0.17 has no custom steps).
fn installSources(b: *std.Build, tool: *std.Build.Step.Compile, copies: []const conda.Copy, built: []const BuiltFile, dest: std.Build.InstallDir) !void {
    const arena = b.allocator;
    var records: std.ArrayList(conda.Record) = .empty;
    var ptrs: std.ArrayList(*const conda.Record) = .empty;
    const index = struct {
        fn of(a: mem.Allocator, rs: *std.ArrayList(conda.Record), ps: *std.ArrayList(*const conda.Record), r: *const conda.Record) !u32 {
            if (mem.indexOfScalar(*const conda.Record, ps.items, r)) |i| return @intCast(i);
            // only what SOURCES writes: no files, paths_data or cache path
            try rs.append(a, .{ .name = r.name, .version = r.version, .build = r.build, .url = r.url, .sha256 = r.sha256, .license = r.license, .upstream = r.upstream });
            try ps.append(a, r);
            return @intCast(ps.items.len - 1);
        }
    }.of;
    var spec_copies: std.ArrayList(sources_tool.Spec.Copy) = .empty;
    for (copies) |c| try spec_copies.append(arena, .{
        .record = try index(arena, &records, &ptrs, c.record),
        .from = c.from,
        .to = c.to,
        .sha256 = c.sha256,
        .changed = c.changed,
        .linked = c.linked,
        .package = c.package,
    });
    for (built, 0..) |f, i| try spec_copies.append(arena, .{
        .record = try index(arena, &records, &ptrs, f.record),
        .from = f.from,
        .to = f.to,
        .built = @intCast(i),
    });
    const spec: sources_tool.Spec = .{ .records = records.items, .copies = spec_copies.items };
    const json = try std.json.Stringify.valueAlloc(arena, spec, .{});
    const run = b.addRunArtifact(tool);
    run.addFileArg(b.addWriteFiles().add("spec.json", json));
    const out = run.addOutputFileArg("SOURCES");
    for (built) |f| run.addFileArg(f.file);
    b.getInstallStep().dependOn(&b.addInstallFileWithDir(out, dest, "SOURCES").step);
}

/// A directory of the R tree whose files came from the env (PHASE8 open
/// point F a): every file under `to` (relative to the tree's top), from
/// the same path under the env's `from`; or, `vendored`, the R build's vendor step's
/// copies, the files directly in `to` whose name the env's `from` has
/// (verify-helpers.sh's vendored_files rule), on Windows only its DLLs.
const BaseDir = struct {
    to: []const u8,
    from: []const u8,
    vendored: bool = false,
    /// What may change a copy here, for its `changed:` line. A copy that
    /// differs from the env's file where this is null stops the build.
    how: ?[]const u8 = null,
};

/// The env's name of a copy the R build's vendor step gave a private
/// name (linux): its first `.rz.`, or a final `.rz`, as `.so.`/`.so`
/// (libcurl.rz.4 -> libcurl.so.4); any other name as it is. The rule of
/// zigbuild/tools/vendor.zig's envFileName, which this build cannot
/// import (outside its module path) (b15-release F77, F80).
fn envFileName(arena: std.mem.Allocator, name: []const u8) ![]const u8 {
    var i: usize = 0;
    while (std.mem.indexOfPos(u8, name, i, ".rz")) |k| : (i = k + 1) {
        if (k + 3 == name.len or name[k + 3] == '.') {
            const out = try arena.dupe(u8, name);
            @memcpy(out[k..][0..3], ".so");
            return out;
        }
    }
    return name;
}

/// The directory under <env>/zig-libs of this machine's zig-* packages on
/// linux and macOS, where zig-openblas' shared library is (rzig's
/// target.zigLibs names; Windows' are windowsBaseDirs' callers').
fn openblasTriple(os: std.Target.Os.Tag, arch: std.Target.Cpu.Arch) []const u8 {
    return switch (os) {
        .macos => if (arch == .aarch64) "aarch64-macos" else "x86_64-macos",
        else => if (arch == .aarch64) "aarch64-linux-gnu" else "x86_64-linux-gnu",
    };
}

/// The Windows tree's directories from the env (installBase). `bin` is
/// R_HOME/bin$(R_ARCH), where the vendor step copies the env's DLLs:
/// Library/lib/R/bin/x64 on x86_64, Library/lib/R/bin on aarch64 (no
/// sub-architecture, as CRAN's aarch64 R).
fn windowsBaseDirs(comptime bin: []const u8, comptime triple: []const u8) []const BaseDir {
    return &.{
        .{ .to = bin, .from = "Library/bin", .vendored = true },
        // the OpenBLAS add-on's file beside Rblas.dll (build.zig's
        // installOpenblasAddon): zig-openblas' libopenblas_zig.dll
        .{ .to = bin, .from = "Library/zig-libs/" ++ triple ++ "/lib", .vendored = true },
        .{ .to = "Library/lib/R/Tcl/bin", .from = "Library/bin" },
        .{ .to = "Library/lib/R/Tcl/lib", .from = "Library/lib" },
        .{ .to = "Library/lib/R/Tcl/include", .from = "Library/include" },
        // the bundled fonts (zig-font-ttf-liberation; b16 T8, review 1 #3)
        .{ .to = "fonts", .from = "fonts" },
        // winCairo.dll's fontconfig alias snippet (wave 18)
        .{ .to = "etc/fonts", .from = "etc/fonts" },
        // zig-libs for packages built with the tree (one R on Windows,
        // wave 18, WIN-2 a)
        .{ .to = "Library/zig-libs", .from = "Library/zig-libs" },
    };
}

/// The R tree's records (PHASE8 open points A a, B a, C a, F a; B33 a):
/// <top>/share/licenses/ (Windows: <top>/Library/share/licenses/) gets
/// SOURCES, written by conda.zig's writer as the groups' is, with a
/// `file:` line per file the tree has from the env (each `to` path
/// relative to the tree's top), and <package>/, each package's licence
/// texts (installLicenses). The files: the libraries the R build's vendor
/// step copied (zigbuild/tools/vendor.zig), which runs before this, and what build.zig's
/// installEnvRuntime installs, the CA bundle, fontconfig's configuration
/// and Tcl/Tk's runtime, and installBundledFonts' fonts/ (BaseDir). A
/// file the env has as a link (the soname links in lib/, conf.d's links
/// into conf.avail) is recorded as
/// the package's file it names. A copy that is not the package's file has
/// a `changed:` line (conda rewrote it at install, the vendor step stripped
/// or re-linked it, build.zig took the env's directories out of
/// fonts.conf), with the copy's sha256, which verify-tree.sh checks. The
/// zig-libs archives R's build linked into its binaries (wave 17 F8:
/// zlib, OpenSSL, ICU, curl, cairo ... in libR, internet.so, cairo.so),
/// as build.zig's share/licenses/zig-libs.linked lists them, are no file
/// of the tree but the package's code in it: each its package's block,
/// with the package's licence texts, and a `linked:` line per binary
/// (the archive, the binary, the package's sha256 of the archive). Then
/// what built the tree's binaries, which is no file from the env (b15 W11,
/// decision 4 a): r-zig/LICENSE, this repository's MIT text (rzig, in
/// bin/, and the build), and zig/, the texts of the zig that built R
/// (installZigTexts), each with a SOURCES block of its own that has no
/// `file:` line, last. An earlier run's records go first, as the vendor
/// step's copies do. The conda build (the prefix is the env) has none:
/// conda keeps every package's licences in its info/ (conda-stage
/// puts r-zig's and zig's there).
fn installBase(b: *std.Build, io: std.Io, env: []const u8, prefix: []const u8, prefix_is_env: bool, os: std.Target.Os.Tag, linked_records: bool) !void {
    const arena = b.allocator;
    // R's build's list of the zig-libs archives in R's binaries (build.zig
    // installLinkedManifest; wave 17 F8): read, then removed with the
    // directory (the conda build: by the -Dlinked-records run)
    // (Windows: winCairo.dll's, under Library/ as the records; wave 18)
    const manifest = b.fmt("{s}/{s}share/licenses/zig-libs.linked", .{ prefix, if (os == .windows) "Library/" else "" });
    const linked_text: []const u8 = std.Io.Dir.cwd().readFileAlloc(io, manifest, arena, .limited(1 << 20)) catch |err| switch (err) {
        error.FileNotFound => "",
        else => return fail("cannot read {s} ({t})", .{ manifest, err }),
    };
    if (prefix_is_env) {
        if (!linked_records) {
            std.debug.print("r-zig: the R tree's records: none (the prefix is the env, whose packages keep their own; the zig-libs archives' by -Dlinked-records)\n", .{});
            return;
        }
        // the conda build (conda-stage): the zig-libs archives' records
        // alone, into --prefix (the work dir recipe.yaml's license_file
        // reads into r-zig-base's info/licenses/zig-libs/); the env's own
        // packages keep the rest
        if (linked_text.len == 0) return fail("{s}: missing or empty: R's build linked no zig-libs archive (is the host env's zig-* missing?), so -Dlinked-records has nothing to record", .{manifest});
        const env_real = try realPath(b, io, env);
        const linked = try readLinked(b, io, env, env_real, prefix, manifest, linked_text);
        var wanted: std.StringHashMapUnmanaged(void) = .empty;
        for (linked) |l| try wanted.put(arena, l.archive, {});
        var records: std.ArrayList(conda.Record) = .empty;
        for (try readRecords(b, io, env, null)) |r| {
            for (r.files) |f| {
                if (!wanted.contains(try mem.replaceOwned(u8, arena, f, "\\", "/"))) continue;
                try records.append(arena, r);
                break;
            }
        }
        var copies: std.ArrayList(conda.Copy) = .empty;
        for (linked) |l| try copies.append(arena, try linkedCopy(b, io, env, records.items, l));
        var packages: std.ArrayList(*const conda.Record) = .empty;
        for (copies.items) |c| {
            if (mem.indexOfScalar(*const conda.Record, packages.items, c.record) == null) try packages.append(arena, c.record);
        }
        for (records.items) |*r| {
            if (mem.indexOfScalar(*const conda.Record, packages.items, r) == null) continue;
            r.upstream = try readUpstream(b, io, r);
            try installLicenses(b, io, r, .prefix, r.name);
        }
        var sources: std.Io.Writer.Allocating = .init(arena);
        try conda.writeSources(arena, &sources.writer, copies.items);
        const wf = b.addWriteFiles();
        b.getInstallStep().dependOn(&b.addInstallFileWithDir(wf.add("SOURCES", sources.written()), .prefix, "SOURCES").step);
        if (linked_text.len > 0) std.Io.Dir.cwd().deleteFile(io, manifest) catch |err|
            return fail("cannot remove {s} ({t})", .{ manifest, err });
        std.debug.print("r-zig: the zig-libs archives' records: {d} linked into R's binaries, {d} packages, into --prefix\n", .{ copies.items.len, packages.items.len });
        return;
    }
    const share = if (os == .windows) "Library/share/licenses" else "share/licenses";
    std.Io.Dir.cwd().deleteTree(io, b.fmt("{s}/{s}", .{ prefix, share })) catch |err|
        return fail("cannot remove {s}/{s}, an earlier run's records ({t})", .{ prefix, share, err });
    const lib_how: ?[]const u8 = switch (os) {
        .linux => "strip --strip-debug, private names for some (vendor.zig's privatize; build.zig's vendor step)",
        .macos => "install_name_tool -change, codesign (build.zig's vendor step)",
        else => null,
    };
    // R_HOME/bin$(R_ARCH): bin/x64 on x86_64, bin on aarch64
    const dirs: []const BaseDir = if (os == .windows) switch (b.graph.host.result.cpu.arch) {
        .aarch64 => windowsBaseDirs("Library/lib/R/bin", "aarch64-windows-gnu"),
        else => windowsBaseDirs("Library/lib/R/bin/x64", "x86_64-windows-gnu"),
    } else &.{
        .{ .to = "lib", .from = "lib", .vendored = true, .how = lib_how },
        // the OpenBLAS add-on's file beside libRblas (build.zig's
        // installOpenblasAddon): zig-openblas' libopenblas_zig, as the
        // package has it
        .{ .to = "lib/R/lib", .from = b.fmt("zig-libs/{s}/lib", .{openblasTriple(os, b.graph.host.result.cpu.arch)}), .vendored = true },
        .{ .to = "ssl", .from = "ssl" },
        .{ .to = "etc/fonts", .from = "etc/fonts", .how = "fonts.conf without the env's directories and its conf.d include (build.zig, installFontconfig)" },
        .{ .to = "lib/tcl8.6", .from = "lib/tcl8.6" },
        .{ .to = "lib/tk8.6", .from = "lib/tk8.6" },
        .{ .to = "lib/tcl8", .from = "lib/tcl8" },
        .{ .to = "fonts", .from = "fonts" },
    };
    const env_real = try realPath(b, io, env);

    // Each file: its path here, its package's path (the env's link
    // followed) and which directory it is in.
    const File = struct { to: []const u8, from: []const u8, dir: *const BaseDir };
    // linux: a copy the vendor step gave a private name (libcurl.rz.4)
    // is the env's file of the original name (libcurl.so.4: envFileName)
    var files: std.ArrayList(File) = .empty;
    var wanted: std.StringHashMapUnmanaged(void) = .empty;
    for (dirs) |*d| {
        const top = b.fmt("{s}/{s}", .{ prefix, d.to });
        var dir = std.Io.Dir.cwd().openDir(io, top, .{ .iterate = true }) catch |err| switch (err) {
            error.FileNotFound => continue, // not this variant's (fonts, Tcl/Tk)
            else => return fail("cannot read {s} ({t})", .{ top, err }),
        };
        defer dir.close(io);
        var rels: std.ArrayList([]const u8) = .empty;
        // each rel's name in the env (rels' own but for private names)
        var env_rels: std.ArrayList([]const u8) = .empty;
        if (d.vendored) {
            var it = dir.iterate();
            while (try it.next(io)) |e| {
                // links name a copy (the vendor step makes none since b13-build N7)
                if (e.kind != .file) continue;
                if (os == .windows and !std.ascii.endsWithIgnoreCase(e.name, ".dll")) continue;
                const env_name = if (os == .linux) try envFileName(arena, e.name) else e.name;
                if (!pathExists(io, b.fmt("{s}/{s}/{s}", .{ env, d.from, env_name }))) continue;
                try rels.append(arena, b.dupe(e.name));
                try env_rels.append(arena, b.dupe(env_name));
            }
        } else {
            var it = try dir.walk(arena);
            defer it.deinit();
            while (try it.next(io)) |e| {
                if (e.kind != .file) continue;
                const rel = try mem.replaceOwned(u8, arena, e.path, "\\", "/");
                try rels.append(arena, rel);
                try env_rels.append(arena, rel);
            }
        }
        for (rels.items, env_rels.items) |rel, env_rel| {
            // r-zig's own fonts.conf (build.zig's installWrittenFontconfig,
            // for zig-fontconfig, whose package has none): no file of
            // the env, so no record
            if (mem.eql(u8, d.to, "etc/fonts") and mem.eql(u8, rel, "fonts.conf") and
                !pathExists(io, b.fmt("{s}/{s}/{s}", .{ env, d.from, env_rel }))) continue;
            const real = try realPath(b, io, b.fmt("{s}/{s}/{s}", .{ env, d.from, env_rel }));
            if (!mem.startsWith(u8, real, env_real) or real.len <= env_real.len or real[env_real.len] != '/')
                return fail("{s}/{s}: the env's {s}/{s} is {s}, outside the env {s}", .{ d.to, rel, d.from, rel, real, env_real });
            const from = real[env_real.len + 1 ..];
            try files.append(arena, .{ .to = b.fmt("{s}/{s}", .{ d.to, rel }), .from = from, .dir = d });
            try wanted.put(arena, from, {});
        }
    }

    // The zig-libs archives linked into R's binaries (wave 17 F8): no
    // file of the tree, but code of the package's in R's binaries, so
    // its record and licence texts too, a `linked:` line per binary.
    const linked = try readLinked(b, io, env, env_real, prefix, manifest, linked_text);
    for (linked) |l| try wanted.put(arena, l.archive, {});

    // The records that list one of those paths: findInEnv then sees every
    // owner of each (a clobber stops the build), and reads no other.
    const env_records = try readRecords(b, io, env, null);
    var records: std.ArrayList(conda.Record) = .empty;
    for (env_records) |r| {
        for (r.files) |f| {
            const path = try mem.replaceOwned(u8, arena, f, "\\", "/");
            if (!wanted.contains(path)) continue;
            try records.append(arena, r);
            break;
        }
    }

    var copies: std.ArrayList(conda.Copy) = .empty;
    var n_changed: usize = 0;
    for (files.items) |f| {
        const found = conda.findInEnv(records.items, f.from, f.to) catch |err| {
            const name = if (conda.owner(records.items, f.from)) |r| r.name else "";
            return switch (err) {
                error.NoOwner => fail("{s} (the env's {s}): no package of the env lists it in conda-meta, so its source and licence are unknown", .{ f.to, f.from }),
                error.TwoOwners => fail("{s} (the env's {s}): two packages of the env list it (a clobber), so which one installed it is unknown", .{ f.to, f.from }),
                error.NotInPathsData, error.NoSha256 => fail("{s} (the env's {s}): {s}'s conda-meta record has no sha256 for it (paths_data)", .{ f.to, f.from, name }),
                error.PrefixPlaceholder => unreachable,
            };
        };
        var copy = found.copy;
        const here = try sha256Hex(b, io, b.fmt("{s}/{s}", .{ prefix, f.to }));
        if (!mem.eql(u8, &here, copy.sha256)) {
            const in_env = try sha256Hex(b, io, b.fmt("{s}/{s}", .{ env, f.from }));
            var how: std.ArrayList(u8) = .empty;
            if (found.rewritten) {
                try how.appendSlice(arena, "conda's prefix at install");
            } else if (!mem.eql(u8, &in_env, copy.sha256)) {
                return fail("{s}: the env's file is not {s}'s (its sha256 differs, and conda does not rewrite it): reinstall the env (pixi reinstall)", .{ f.from, copy.record.name });
            }
            if (!mem.eql(u8, &here, &in_env)) {
                const by = f.dir.how orelse
                    return fail("{s}: not the env's {s}, and nothing that puts it in the tree changes it: rebuild the tree", .{ f.to, f.from });
                try how.print(arena, "{s}{s}", .{ if (how.items.len == 0) "" else "; ", by });
            }
            copy.changed = .{ .how = how.items, .sha256 = b.dupe(&here) };
            n_changed += 1;
        }
        try copies.append(arena, copy);
    }
    if (copies.items.len == 0) return fail("{s}: no file from the env in the tree (run pixi run build first)", .{prefix});
    for (linked) |l| try copies.append(arena, try linkedCopy(b, io, env, records.items, l));

    const dest: std.Build.InstallDir = .{ .custom = share };
    var packages: std.ArrayList(*const conda.Record) = .empty;
    for (copies.items) |c| {
        if (mem.indexOfScalar(*const conda.Record, packages.items, c.record) != null) continue;
        try packages.append(arena, c.record);
    }
    for (records.items) |*r| {
        if (mem.indexOfScalar(*const conda.Record, packages.items, r) == null) continue;
        r.upstream = try readUpstream(b, io, r);
        try installLicenses(b, io, r, dest, r.name);
    }

    // What built the binaries (b15 W11): r-zig, whose block names this
    // repository and the build's files, and the zig that built R. Its
    // build ends in r-zig's build number (the recipe's, as the wheels'
    // .postN and the release tag's -N), and in CI its source names the
    // commit built (GITHUB_SHA; a local build names none), so SOURCES says
    // which build and commit made the binaries (final review PKG-8,
    // b15-release R-D42's amendment).
    const r_version = b.graph.environ_map.get("R_VERSION") orelse
        return fail("R_VERSION is not set: run through pixi (pixi run build)", .{});
    const build_number = try recipeBuildNumber(b, io);
    const commit = b.graph.environ_map.get("GITHUB_SHA") orelse "";
    b.getInstallStep().dependOn(&b.addInstallFileWithDir(b.graph.cwdRelativePath(try ownLicense(b, io, b.fmt("{s}/r-zig/LICENSE", .{share}))), dest, "r-zig/LICENSE").step);
    const own: conda.Record = .{
        .name = "r-zig",
        .version = r_version,
        .build = b.fmt("zig{s}_{t}-{t}_{s}", .{ @import("builtin").zig_version_string, b.graph.host.result.cpu.arch, os, build_number }),
        .url = "https://github.com/luciorq/r-zig-pixi",
        .license = "MIT",
        .upstream = .{
            .sources = try arena.dupe(conda.Source, &.{.{ .git = "https://github.com/luciorq/r-zig-pixi", .rev = commit }}),
            .feedstock = "https://github.com/luciorq/r-zig-pixi",
            .commit = "build.zig zigbuild/",
        },
    };
    const zig = try installZigTexts(b, io, env_real, env_records, dest);

    var sources: std.Io.Writer.Allocating = .init(arena);
    try conda.writeSources(arena, &sources.writer, copies.items);
    // the blocks with no file: line, last (verify-tree.sh's records check)
    for ([_]*const conda.Record{ &own, zig }) |r| {
        try sources.writer.writeByte('\n');
        try conda.writeRecord(&sources.writer, r);
    }
    const wf = b.addWriteFiles();
    b.getInstallStep().dependOn(&b.addInstallFileWithDir(wf.add("SOURCES", sources.written()), dest, "SOURCES").step);
    std.debug.print("r-zig: the R tree's records {s}/{s}: {d} files from the env ({d} changed), {d} zig-libs archives linked into R's binaries, {d} packages; r-zig's and zig's texts ({s} {s} {s})\n", .{
        prefix, share, copies.items.len - linked.len, n_changed, linked.len, packages.items.len, zig.name, zig.version, zig.build,
    });
}

/// One zig-libs archive R's build linked into one of R's binaries
/// (build.zig installLinkedManifest): the archive relative to the env
/// (its real path), the binary relative to the prefix.
const Linked = struct { archive: []const u8, to: []const u8 };

/// R's build's list (`text`, read from `manifest`): each binary must be
/// in the tree at `prefix`, each archive in the env.
fn readLinked(b: *std.Build, io: std.Io, env: []const u8, env_real: []const u8, prefix: []const u8, manifest: []const u8, text: []const u8) ![]const Linked {
    var linked: std.ArrayList(Linked) = .empty;
    var lines = mem.tokenizeScalar(u8, text, '\n');
    while (lines.next()) |l| {
        const sp = mem.indexOfScalar(u8, l, ' ') orelse return fail("{s}: a line with no binary: {s}", .{ manifest, l });
        const archive = l[0..sp];
        const to = l[sp + 1 ..];
        if (!pathExists(io, b.fmt("{s}/{s}", .{ prefix, to }))) return fail("{s}: {s} links {s}, and the tree has no {s}", .{ manifest, to, archive, to });
        const real = try realPath(b, io, b.fmt("{s}/{s}", .{ env, archive }));
        if (!mem.startsWith(u8, real, env_real) or real.len <= env_real.len or real[env_real.len] != '/')
            return fail("{s}: the env's {s} is {s}, outside the env {s}", .{ manifest, archive, real, env_real });
        try linked.append(b.allocator, .{ .archive = real[env_real.len + 1 ..], .to = to });
    }
    return linked.items;
}

/// `l`'s record: its package (by path in conda-meta), whose sha256 the
/// env's archive must have, as a `linked:` line (conda.Copy.linked).
fn linkedCopy(b: *std.Build, io: std.Io, env: []const u8, records: []const conda.Record, l: Linked) !conda.Copy {
    const found = conda.findInEnv(records, l.archive, l.to) catch |err| {
        const name = if (conda.owner(records, l.archive)) |r| r.name else "";
        return switch (err) {
            error.NoOwner => fail("{s} links the env's {s}, which no package of the env lists in conda-meta, so its source and licence are unknown", .{ l.to, l.archive }),
            error.TwoOwners => fail("{s} links the env's {s}, which two packages of the env list (a clobber)", .{ l.to, l.archive }),
            error.NotInPathsData, error.NoSha256 => fail("{s} links the env's {s}: {s}'s conda-meta record has no sha256 for it (paths_data)", .{ l.to, l.archive, name }),
            error.PrefixPlaceholder => unreachable,
        };
    };
    const in_env = try sha256Hex(b, io, b.fmt("{s}/{s}", .{ env, l.archive }));
    if (found.rewritten or !mem.eql(u8, &in_env, found.copy.sha256))
        return fail("{s}: the env's archive is not {s}'s (its sha256 differs): reinstall the env (pixi reinstall)", .{ l.archive, found.copy.record.name });
    var copy = found.copy;
    copy.linked = true;
    return copy;
}

/// The zig running this build, the one that built R (zig-build.sh runs
/// both with $ZIG), in the R tree's records (b15 W11, decision 4 a): its
/// texts in `dest`/zig/ at their path in zig's source tree, LICENSE
/// (compiler_rt's) and lib/'s of what it links (lib/libunwind/,
/// lib/libcxx/, lib/libcxxabi/, the libc start files' lib/libc/glibc/ and
/// lib/libc/mingw/) and of the rest of lib/, as the wheels' dist-info
/// zig/ has them (make-wheel.py, b15-wheel D6); and its SOURCES block,
/// named zig, which has no `file:` line. R builds with two zigs
/// (feat-no-host-paths F4):
/// - fetch-zig's PyPI ziglang (ZIG_BIN), ziglang/zig in the unpacked
///   wheel: the wheel's record as the toolchain tree's zig/SOURCES has it
///   (readZiglang), and its dist-info licenses/ziglang/;
/// - conda-forge's, the env's: the env's zig record, its source zig's
///   release tarball alone (its recipe also fetches a bootstrap zig, no
///   source of lib/), and its info/licenses/, where zig's texts are under
///   zig-source/ (its recipe's target directory) and conda-forge's
///   building/mingw-defs/'s beside them: conda-stage copies the same
///   directory into the conda packages' info/licenses/zig/.
/// The two have the same texts (V, 2026-12-01, the six platforms of the
/// lock), but for ziglang's lib/libtsan/ and conda-forge's mingw-defs.
/// Any other zig stops the build: its texts and source are unknown.
fn installZigTexts(b: *std.Build, io: std.Io, env_real: []const u8, env_records: []conda.Record, dest: std.Build.InstallDir) !*const conda.Record {
    const arena = b.allocator;
    const exe = try realPath(b, io, b.graph.zig_exe);
    const exe_dir = exe[0 .. mem.lastIndexOfScalar(u8, exe, '/') orelse 0];
    if (mem.startsWith(u8, exe, env_real) and exe.len > env_real.len and exe[env_real.len] == '/') {
        const r = for (env_records) |*r| {
            if (mem.eql(u8, r.name, "zig")) break r;
        } else return fail("zig {s} is the env's, and the env has no zig package (conda-meta/zig-*.json): its licence texts are unknown", .{exe});
        var u = try readUpstream(b, io, r);
        u.sources = try conda.sourcesNamed(arena, u.sources, b.fmt("zig-{s}.tar.xz", .{r.version}));
        r.upstream = u;
        const src = b.fmt("{s}/info/licenses", .{r.extracted_package_dir});
        if (try installTexts(b, io, "zig", cache_how, src, "zig-source/", &.{}, dest, "zig") == 0)
            return fail("zig: no licence files in {s}; {s}", .{ src, cache_how });
        return r;
    }
    if (mem.endsWith(u8, exe_dir, "/ziglang")) {
        const dir = exe_dir[0 .. exe_dir.len - "/ziglang".len];
        const how = b.fmt("remove {s} and run pixi run fetch-zig, which unpacks the wheel again", .{dir});
        const zl = try readZiglang(b, io, dir, how);
        const src = b.fmt("{s}/licenses/ziglang", .{zl.info});
        if (try installTexts(b, io, "ziglang", how, src, "", &.{}, dest, "zig") == 0)
            return fail("ziglang: no licence files in {s}; {s}", .{ src, how });
        const r = try arena.create(conda.Record);
        r.* = zl.record.*;
        r.name = "zig";
        return r;
    }
    return fail("zig {s} is neither the env's (conda-forge's) nor fetch-zig's PyPI ziglang (ZIG_BIN=\"$(pixi run fetch-zig)\"): the R tree's records cannot name its licence texts and source", .{exe});
}

/// r-zig's MIT text, for a record that names this repository (`place`,
/// where it goes, for the error): the checkout's LICENSE, or in the conda
/// build's work directory the copy recipe.yaml puts in licenses/r-zig/
/// (it has no ../LICENSE).
fn ownLicense(b: *std.Build, io: std.Io, place: []const u8) ![]const u8 {
    const root = try buildRoot(b, io);
    for ([_][]const u8{ "LICENSE", "licenses/r-zig/LICENSE" }) |rel| {
        const p = b.fmt("{s}/../../{s}", .{ root, rel });
        if (pathExists(io, p)) return p;
    }
    return fail("r-zig's LICENSE is missing ({s}/../../LICENSE, or licenses/r-zig/LICENSE in the conda build): {s}", .{ root, place });
}

fn realPath(b: *std.Build, io: std.Io, p: []const u8) ![]const u8 {
    const real = std.Io.Dir.cwd().realPathFileAlloc(io, p, b.allocator) catch |err|
        return fail("cannot resolve {s} ({t})", .{ p, err });
    return mem.replaceOwned(u8, b.allocator, real, "\\", "/");
}

fn sha256Hex(b: *std.Build, io: std.Io, p: []const u8) ![64]u8 {
    const data = std.Io.Dir.cwd().readFileAlloc(io, p, b.allocator, .limited(1024 * 1024 * 1024)) catch |err|
        return fail("cannot read {s} ({t})", .{ p, err });
    defer b.allocator.free(data);
    var sha: [32]u8 = undefined;
    std.crypto.hash.sha2.Sha256.hash(data, &sha, .{});
    return std.fmt.bytesToHex(sha, .lower);
}

/// zig/ from the wheel fetch-zig unpacked into `dir` (B4; PHASE5 open
/// points A, B, C): ziglang/zig (zig.exe) and ziglang/lib as the wheel has
/// them, the wheel's dist-info licences as LICENSES/ziglang/, and SOURCES,
/// one block in the shape of conda's (one writer, one checker): the
/// wheel's record (readZiglang) and a file line per copy with the
/// wheel's sha256 of it (its RECORD). Left out: ziglang/'s Python files,
/// README.md and LICENSE, which LICENSES/ziglang/ has.
fn installZig(b: *std.Build, io: std.Io, dir: []const u8, tc: []const u8, os: std.Target.Os.Tag) !void {
    const arena = b.allocator;
    const dest: std.Build.InstallDir = .{ .custom = b.fmt("{s}/zig", .{tc}) };
    const fetch_how = b.fmt("remove {s} and run pixi run toolchain, whose fetch-zig unpacks the wheel again", .{dir});
    const zl = try readZiglang(b, io, dir, fetch_how);
    const info = zl.info;

    const record_path = b.fmt("{s}/RECORD", .{info});
    const exe = if (os == .windows) "zig.exe" else "zig";
    const entries = wheel.parseRecord(arena, try readWheelFile(b, io, record_path), exe) catch |err|
        return fail("{s}: not the wheel's RECORD of ziglang/{s} and lib/ ({t})", .{ record_path, exe, err });

    // Every file RECORD lists is there (an unpack that went wrong stops
    // here); one that is there and not listed, verify-toolchain.sh names.
    for (entries) |e| {
        if (!pathExists(io, b.fmt("{s}/{s}", .{ dir, e.from })))
            return fail("{s}/{s} is missing, though the wheel's RECORD lists it; {s}", .{ dir, e.from, fetch_how });
    }

    // zig keeps its mode, as usr/bin/make does; lib/ is one step for its
    // 19,541 files, not one each.
    b.getInstallStep().dependOn(&b.addInstallFileWithDir(b.graph.cwdRelativePath(b.fmt("{s}/ziglang/{s}", .{ dir, exe })), dest, exe).step);
    b.getInstallStep().dependOn(&b.addInstallDirectory(.{
        .source_dir = b.graph.cwdRelativePath(b.fmt("{s}/ziglang/lib", .{dir})),
        .install_dir = dest,
        .install_subdir = "lib",
    }).step);

    // LICENSES/ziglang/: the wheel's dist-info licences, zig's LICENSE and
    // those of the libraries lib/ bundles (libc++, libc++abi, libunwind,
    // the libcs), as upstream ships them (open point C). None stops the
    // build, as installLicenses does.
    const licenses = b.fmt("{s}/licenses/ziglang", .{info});
    var n: usize = 0;
    {
        var d = std.Io.Dir.cwd().openDir(io, licenses, .{ .iterate = true }) catch |err|
            return fail("ziglang: cannot read {s} ({t}); {s}", .{ licenses, err, fetch_how });
        defer d.close(io);
        var walker = try d.walk(arena);
        defer walker.deinit();
        while (try walker.next(io)) |e| {
            if (e.kind == .file) n += 1;
        }
    }
    if (n == 0) return fail("ziglang: no licence files in {s}; {s}", .{ licenses, fetch_how });
    b.getInstallStep().dependOn(&b.addInstallDirectory(.{
        .source_dir = b.graph.cwdRelativePath(licenses),
        .install_dir = dest,
        .install_subdir = "LICENSES/ziglang",
    }).step);

    // SOURCES from the wheel's record, by conda.zig's one writer.
    const record = zl.record;
    const copies = try arena.alloc(conda.Copy, entries.len);
    for (entries, copies) |e, *c| c.* = .{ .record = record, .from = e.from, .to = e.to, .sha256 = e.sha256 };
    var sources: std.Io.Writer.Allocating = .init(arena);
    conda.writeSources(arena, &sources.writer, copies) catch |err|
        return fail("ziglang: cannot write zig/SOURCES ({t})", .{err});
    const wf = b.addWriteFiles();
    b.getInstallStep().dependOn(&b.addInstallFileWithDir(wf.add("SOURCES", sources.written()), dest, "SOURCES").step);
}

/// The wheel fetch-zig unpacked into `dir`: its one dist-info directory,
/// and its record for SOURCES, named ziglang: the wheel's URL and sha256
/// (fetch-zig's marker), its tag as the build, the version, licence and
/// source repository (`feedstock:`) of its METADATA, and the source of its
/// zig (the marker). installZig's zig/ and the R tree's zig texts
/// (installZigTexts) read it; `how` says how to unpack it again.
const Ziglang = struct { info: []const u8, record: *const conda.Record };

fn readZiglang(b: *std.Build, io: std.Io, dir: []const u8, how: []const u8) !Ziglang {
    const arena = b.allocator;
    var missing: []const u8 = "";
    const marker_path = b.fmt("{s}/.complete", .{dir});
    const marker = wheel.parseMarker(try readWheelFile(b, io, marker_path), &missing) catch |err| return switch (err) {
        error.MissingField => fail("{s} has no `{s}:` line (fetch-zig.sh writes url, sha256 and source): {s}", .{ marker_path, missing, how }),
        else => fail("{s}: {t}", .{ marker_path, err }),
    };
    const tag = wheel.tag(marker.url[if (mem.lastIndexOfScalar(u8, marker.url, '/')) |i| i + 1 else 0..]) catch
        return fail("{s}: its url names no wheel ({s})", .{ marker_path, marker.url });

    // The wheel's one dist-info directory.
    var dist_info: ?[]const u8 = null;
    {
        var d = std.Io.Dir.cwd().openDir(io, dir, .{ .iterate = true }) catch |err|
            return fail("cannot read {s} ({t}): fetch-zig.sh's unpacked wheel", .{ dir, err });
        defer d.close(io);
        var it = d.iterate();
        while (try it.next(io)) |e| {
            if (e.kind != .directory or !mem.startsWith(u8, e.name, "ziglang-") or !mem.endsWith(u8, e.name, ".dist-info")) continue;
            if (dist_info != null) return fail("{s}: two ziglang-*.dist-info directories; {s}", .{ dir, how });
            dist_info = b.fmt("{s}/{s}", .{ dir, e.name });
        }
    }
    const info = dist_info orelse return fail("{s}: no ziglang-*.dist-info directory; {s}", .{ dir, how });

    const metadata_path = b.fmt("{s}/METADATA", .{info});
    const metadata = wheel.parseMetadata(try readWheelFile(b, io, metadata_path), &missing) catch |err| return switch (err) {
        error.MissingField => fail("{s} has no {s} header", .{ metadata_path, missing }),
        else => fail("{s}: {t}", .{ metadata_path, err }),
    };
    const record = try arena.create(conda.Record);
    record.* = .{
        .name = "ziglang",
        .version = metadata.version,
        .build = tag,
        .url = marker.url,
        .sha256 = marker.sha256,
        .license = metadata.license,
        .upstream = .{ .sources = try arena.dupe(conda.Source, &.{marker.source}), .feedstock = metadata.source_code },
    };
    return .{ .info = info, .record = record };
}

/// Dir.linked: `l.package`'s list of the packages its static program
/// `l.to` links (`l.list` in the env, which its record must list), each
/// as a `linked:` line in its block: `linked: <name> <version> <build>
/// -> <to>` (conda.Copy.package: a package of the list has no archive in
/// the env, so the line names the package, not a file). Each needs
/// files under `l.licenses`<name>/ in `l.package`'s record, which
/// Dir.texts copies.
fn linkedPackages(b: *std.Build, io: std.Io, env: []const u8, records: []const conda.Record, dir: []const u8, l: LinkedInto) ![]const conda.Copy {
    const arena = b.allocator;
    const r: *const conda.Record = for (records) |*r| {
        if (mem.eql(u8, r.name, l.package)) break r;
    } else return fail("{s} is not in the env (conda-meta): the toolchain tree's {s}/ copies {s} from it", .{ l.package, dir, l.to });
    const how = b.fmt("{s}/{s} is {s}'s static program, and {s} lists the zig-* packages it links (libs-zig-pixi D317: zig-cmake build 2 or later; cmake.zig's pin)", .{ dir, l.to, l.package, l.list });
    const listed = for (try conda.under(arena, records, l.package, l.list)) |p| {
        if (mem.eql(u8, p, l.list)) break true;
    } else false;
    if (!listed) return fail("{s}'s record lists no {s}: {s}", .{ l.package, l.list, how });
    const path = b.fmt("{s}/{s}", .{ env, l.list });
    const text = std.Io.Dir.cwd().readFileAlloc(io, path, arena, .limited(1 << 20)) catch |err|
        return fail("cannot read {s} ({t}): {s}", .{ path, err, how });
    var line: usize = 0;
    const linked = cmake.parseLinked(arena, text, &line) catch |err| return switch (err) {
        error.OutOfMemory => error.OutOfMemory,
        error.Empty => fail("{s}: empty: {s}", .{ path, how }),
        error.NoTrailingNewline => fail("{s}:{d}: no newline at its end (a cut file?): {s}", .{ path, line, how }),
        error.FieldCount => fail("{s}:{d}: not three tab-separated fields (name, version, build): {s}", .{ path, line, how }),
        error.BadField => fail("{s}:{d}: an empty field, a blank in one, or a / in the name: {s}", .{ path, line, how }),
        error.Unsorted => fail("{s}:{d}: before the line above it (the list is sorted by name): {s}", .{ path, line, how }),
        error.Duplicate => fail("{s}:{d}: the name of the line above it again: {s}", .{ path, line, how }),
    };
    var copies: std.ArrayList(conda.Copy) = .empty;
    for (linked) |p| {
        const texts = b.fmt("{s}{s}/", .{ l.licenses, p.name });
        if ((try conda.under(arena, records, l.package, texts)).len == 0)
            return fail("{s} links {s} {s} {s} ({s}), and {s}'s record lists no licence text of it under {s}", .{ l.to, p.name, p.version, p.build, l.list, l.package, texts });
        try copies.append(arena, .{
            .record = r,
            .from = p.name,
            .to = l.to,
            .sha256 = "",
            .linked = true,
            .package = .{ .version = p.version, .build = p.build },
        });
    }
    return copies.items;
}

/// Dir.texts: the licence texts `r` installs in the env under `t.from`,
/// into `dest`/LICENSES/<package>/ at their path below it; one that
/// info/licenses/ has at that path is installLicenses'.
fn installEnvTexts(b: *std.Build, io: std.Io, env: []const u8, records: []const conda.Record, r: *const conda.Record, t: Texts, dest: std.Build.InstallDir) !void {
    for (try conda.under(b.allocator, records, t.package, t.from)) |from| {
        const rel = from[t.from.len..];
        if (pathExists(io, b.fmt("{s}/info/licenses/{s}", .{ r.extracted_package_dir, rel }))) continue;
        const src = b.fmt("{s}/{s}", .{ env, from });
        if (!pathExists(io, src))
            return fail("{s} is missing from the env {s}, though {s}'s record lists it", .{ from, env, t.package });
        b.getInstallStep().dependOn(&b.addInstallFileWithDir(b.graph.cwdRelativePath(src), dest, b.fmt("LICENSES/{s}/{s}", .{ t.package, rel })).step);
    }
}

fn readWheelFile(b: *std.Build, io: std.Io, path: []const u8) ![]const u8 {
    return std.Io.Dir.cwd().readFileAlloc(io, path, b.allocator, .limited(64 * 1024 * 1024)) catch |err|
        return fail("cannot read {s} ({t}): fetch-zig's unpacked wheel", .{ path, err });
}

/// Prints a configure error of this build and returns the error that
/// stops it.
fn fail(comptime fmt: []const u8, args: anytype) error{ToolchainBuild} {
    std.debug.print("error: " ++ fmt ++ "\n", args);
    return error.ToolchainBuild;
}

/// What readRecords looks for in the records, for the directories' files:
/// each file's name, quoted, at the end of a path, or for a tree its
/// `name` so, else the last component of its `from` anywhere (`flang`:
/// every record listing a file under it). No needle holds a separator, so
/// they match Windows' `\` paths and any JSON spacing, and every record
/// that lists a tree's file is read, so conda.find sees a second owner of
/// it (PHASE6 open point W, Cc10).
fn dirNeedles(b: *std.Build, dirs: []const Dir) ![]const []const u8 {
    const arena = b.allocator;
    var needles: std.ArrayList([]const u8) = .empty;
    for (dirs) |d| {
        for (d.copies) |c| {
            const base = c.from[if (mem.lastIndexOfScalar(u8, c.from, '/')) |i| i + 1 else 0..];
            try needles.append(arena, b.fmt("{s}\"", .{base}));
        }
        for (d.trees) |t| {
            if (t.name) |name| {
                try needles.append(arena, b.fmt("{s}\"", .{name}));
            } else {
                const from = mem.trimEnd(u8, t.from, "/");
                try needles.append(arena, from[if (mem.lastIndexOfScalar(u8, from, '/')) |i| i + 1 else 0..]);
            }
        }
    }
    return needles.items;
}

/// The env's conda-meta records whose JSON has one of `needles`, or every
/// record when `needles` is null. Reading only those keeps the toolchain
/// tree's configure step quick (zig's own record alone lists 19,546
/// files); conda.find then matches whole paths.
fn readRecords(b: *std.Build, io: std.Io, env: []const u8, needles: ?[]const []const u8) ![]conda.Record {
    const arena = b.allocator;
    const meta = b.fmt("{s}/conda-meta", .{env});
    var dir = std.Io.Dir.cwd().openDir(io, meta, .{ .iterate = true }) catch |err|
        return fail("cannot read {s} ({t}): the toolchain tree's records come from the env's conda-meta", .{ meta, err });
    defer dir.close(io);
    var records: std.ArrayList(conda.Record) = .empty;
    var it = dir.iterate();
    while (try it.next(io)) |e| {
        if (e.kind != .file or !mem.endsWith(u8, e.name, ".json")) continue;
        const json = try dir.readFileAlloc(io, e.name, arena, .limited(256 * 1024 * 1024));
        const wanted = if (needles) |ns| for (ns) |n| {
            if (mem.indexOf(u8, json, n) != null) break true;
        } else false else true;
        if (!wanted) continue;
        const r = conda.parse(arena, json) catch |err|
            return fail("{s}/{s}: not a conda-meta record ({t})", .{ meta, e.name, err });
        try records.append(arena, r);
    }
    return records.items;
}

const cache_how = "the toolchain tree copies the licence files and sources from the package cache the env was installed from: reinstall the env (pixi reinstall; in CI, setup-pixi with cache: false)";

/// Where the package's program comes from, as SOURCES says it (P3-C):
/// its recipe's sources, from the rendered recipe in the package cache
/// (rattler-build's info/recipe/rendered_recipe.yaml, else conda-build's
/// info/recipe/meta.yaml), and its feedstock, from info/about.json. A
/// rattler-build output built from a staging output has its sources under
/// finalized_cache_sources, its finalized_sources empty (libglib, which
/// conda-forge's pkg-config loaded until build 10). A GPL package (GPL, LGPL,
/// AGPL) whose recipe lists no source stops the build: its binaries ship
/// only with a pointer to their source.
fn readUpstream(b: *std.Build, io: std.Io, r: *const conda.Record) !conda.Upstream {
    const arena = b.allocator;
    if (r.extracted_package_dir.len == 0)
        return fail("{s}: its conda-meta record names no extracted_package_dir; {s}", .{ r.name, cache_how });
    const info = b.fmt("{s}/info", .{r.extracted_package_dir});
    const about_path = b.fmt("{s}/about.json", .{info});
    const about = std.Io.Dir.cwd().readFileAlloc(io, about_path, arena, .limited(16 * 1024 * 1024)) catch |err|
        return fail("{s}: cannot read {s} ({t}); {s}", .{ r.name, about_path, err, cache_how });
    var u = conda.parseAbout(arena, about) catch |err|
        return fail("{s}: {s} is not an about.json ({t})", .{ r.name, about_path, err });
    for ([_][]const u8{ "rendered_recipe.yaml", "meta.yaml" }) |f| {
        const yaml = std.Io.Dir.cwd().readFileAlloc(io, b.fmt("{s}/recipe/{s}", .{ info, f }), arena, .limited(64 * 1024 * 1024)) catch |err| switch (err) {
            error.FileNotFound => continue,
            else => return fail("{s}: cannot read {s}/recipe/{s} ({t})", .{ r.name, info, f, err }),
        };
        if (mem.eql(u8, f, "meta.yaml")) {
            u.sources = try conda.recipeSources(arena, yaml, "source");
        } else {
            u.sources = try conda.recipeSources(arena, yaml, "finalized_sources");
            if (u.sources.len == 0) u.sources = try conda.recipeSources(arena, yaml, "finalized_cache_sources");
        }
        break;
    }
    if (u.sources.len == 0 and mem.indexOf(u8, r.license, "GPL") != null)
        return fail("{s} ({s}): its recipe in {s}/recipe lists no source, and SOURCES must name the source of a GPL package's binaries", .{ r.name, r.license, info });
    if (!try hasLicenseFiles(b, io, r))
        u.licenses_from = try ownLicenses(b, io, r);
    return u;
}

/// Whether the package's info/licenses/ in the package cache holds a licence
/// file (conda-forge's recipe-scripts-license.txt does not count).
fn hasLicenseFiles(b: *std.Build, io: std.Io, r: *const conda.Record) !bool {
    const src = b.fmt("{s}/info/licenses", .{r.extracted_package_dir});
    var dir = std.Io.Dir.cwd().openDir(io, src, .{ .iterate = true }) catch |err| switch (err) {
        error.FileNotFound => return false,
        else => return fail("{s}: cannot read {s} ({t}); {s}", .{ r.name, src, err, cache_how }),
    };
    defer dir.close(io);
    var walker = try dir.walk(b.allocator);
    defer walker.deinit();
    while (try walker.next(io)) |e| {
        if (e.kind == .directory) continue;
        // conda-forge's licence for its own recipe scripts, which every
        // m2-* package carries (the build-tools group copied them until
        // build 14); not the program's licence (b14-review M1).
        if (std.mem.eql(u8, e.basename, "recipe-scripts-license.txt")) continue;
        return true;
    }
    return false;
}

/// The licence texts of a package that ships none, r-zig's (PHASE7 open
/// point E a, PHASE8 open point H a): licenses/<name>/ beside this file,
/// taken by hand from the package's source archive for the version its
/// VERSION names: `<version> <build>` (a package whose release is in the
/// build, as the m2 packages' MSYS2 release was until build 14), or
/// `<version>` alone where the build differs per platform and the source
/// does not (libgcc, libstdcxx, libfreetype6).
/// Returns the archive's URL, ORIGIN's `source:`, which SOURCES names as
/// where the texts come from. No such directory, or one for another
/// version (a re-lock moved the pin), stops the build.
fn ownLicenses(b: *std.Build, io: std.Io, r: *const conda.Record) ![]const u8 {
    const arena = b.allocator;
    const dir = licensesDir(b, r);
    const how = "its README says how to take them from the package's source archive";
    const version = std.Io.Dir.cwd().readFileAlloc(io, b.fmt("{s}/VERSION", .{dir}), arena, .limited(4096)) catch
        return fail("{s} {s} {s} ships no licence file, and zigbuild/toolchain/licenses/{s}/ does not hold its texts ({s})", .{ r.name, r.version, r.build, r.name, how });
    const got = mem.trim(u8, version, " \t\r\n");
    if (!mem.eql(u8, got, b.fmt("{s} {s}", .{ r.version, r.build })) and !mem.eql(u8, got, r.version))
        return fail("{s} {s} {s} ships no licence file, and zigbuild/toolchain/licenses/{s}/ does not hold its texts: its VERSION is {s} ({s})", .{ r.name, r.version, r.build, r.name, got, how });
    const origin = std.Io.Dir.cwd().readFileAlloc(io, b.fmt("{s}/ORIGIN", .{dir}), arena, .limited(64 * 1024)) catch |err|
        return fail("{s}: cannot read zigbuild/toolchain/licenses/{s}/ORIGIN ({t}); {s}", .{ r.name, r.name, err, how });
    var lines = mem.splitScalar(u8, origin, '\n');
    while (lines.next()) |raw| {
        const l = mem.trimEnd(u8, raw, " \r");
        if (!mem.startsWith(u8, l, "source: ")) continue;
        var words = mem.tokenizeScalar(u8, l["source: ".len..], ' ');
        if (words.next()) |url| return url;
    }
    return fail("{s}: zigbuild/toolchain/licenses/{s}/ORIGIN has no source: line; {s}", .{ r.name, r.name, how });
}

fn licensesDir(b: *std.Build, r: *const conda.Record) []const u8 {
    const root = buildRoot(b, b.graph.io) catch @panic("cannot resolve the build root");
    return b.fmt("{s}/licenses/{s}", .{ root, r.name });
}

/// r-zig's build number: recipe/recipe.yaml's one `  number: N` line, as
/// scripts/make-wheel.py reads it for the wheels' .postN (b15-wheel W9).
fn recipeBuildNumber(b: *std.Build, io: std.Io) ![]const u8 {
    const path = b.fmt("{s}/../../recipe/recipe.yaml", .{try buildRoot(b, io)});
    const yaml = std.Io.Dir.cwd().readFileAlloc(io, path, b.allocator, .limited(4 * 1024 * 1024)) catch |err|
        return fail("cannot read {s} ({t})", .{ path, err });
    var found: ?[]const u8 = null;
    var n: usize = 0;
    var it = mem.splitScalar(u8, yaml, '\n');
    while (it.next()) |line| {
        const l = mem.trimEnd(u8, line, " \t\r");
        if (!mem.startsWith(u8, l, "  number: ")) continue;
        const v = l["  number: ".len..];
        const digits = for (v) |c| {
            if (!std.ascii.isDigit(c)) break false;
        } else v.len > 0;
        if (!digits) continue;
        found = v;
        n += 1;
    }
    if (n != 1) return fail("{s}: expected one `  number: N` line (r-zig's build number), found {d}", .{ path, n });
    return found.?;
}

/// This build file's directory, absolute, with `/`: zig 0.17's configure
/// step gets it relative to its own working directory (b.root).
fn buildRoot(b: *std.Build, io: std.Io) ![]const u8 {
    return realPath(b, io, b.root.root_dir.path orelse ".");
}

/// `sub` (LICENSES/<package> in a group directory, <package> in the R
/// tree's share/licenses): every file of the package's info/licenses/ in
/// the package cache, subdirectories kept (a link to a file arrives as
/// that file), or for a package that ships none r-zig's texts of it
/// (readUpstream set licenses_from): every file of licenses/<name>/ but
/// its VERSION and ORIGIN. None stops the build: pixi keeps the cache, but
/// an env restored from a CI cache (setup-pixi's `cache: true`) has a
/// record whose directory does not exist (PHASE3 C33, risk 2).
fn installLicenses(b: *std.Build, io: std.Io, r: *const conda.Record, dest: std.Build.InstallDir, sub: []const u8) !void {
    if (r.extracted_package_dir.len == 0)
        return fail("{s}: its conda-meta record names no extracted_package_dir; {s}", .{ r.name, cache_how });
    const own = if (r.upstream) |u| u.licenses_from != null else false;
    const src = if (own) licensesDir(b, r) else b.fmt("{s}/info/licenses", .{r.extracted_package_dir});
    const skip: []const []const u8 = if (own) &.{ "VERSION", "ORIGIN" } else &.{};
    if (try installTexts(b, io, r.name, cache_how, src, "", skip, dest, sub) == 0)
        return fail("{s}: no licence files in {s}; {s}", .{ r.name, src, cache_how });
}

/// Every file under `src` (a link to a file arrives as that file), but
/// those `skip` names, into `dest`/`sub`/ at its path under `src` less a
/// leading `strip`. Returns how many. `what` and `how` are for the error:
/// whose texts, and how to get them again.
fn installTexts(b: *std.Build, io: std.Io, what: []const u8, how: []const u8, src: []const u8, strip: []const u8, skip: []const []const u8, dest: std.Build.InstallDir, sub: []const u8) !usize {
    const arena = b.allocator;
    var dir = std.Io.Dir.cwd().openDir(io, src, .{ .iterate = true }) catch |err|
        return fail("{s}: cannot read {s} ({t}); {s}", .{ what, src, err, how });
    defer dir.close(io);
    var walker = try dir.walk(arena);
    defer walker.deinit();
    var n: usize = 0;
    walk: while (try walker.next(io)) |e| {
        const from = b.fmt("{s}/{s}", .{ src, e.path });
        switch (e.kind) {
            .file => {},
            .sym_link => {
                const st = std.Io.Dir.cwd().statFile(io, from, .{}) catch continue;
                if (st.kind != .file) continue;
            },
            else => continue,
        }
        var rel = try mem.replaceOwned(u8, arena, e.path, "\\", "/");
        for (skip) |k| if (mem.eql(u8, rel, k)) continue :walk;
        if (strip.len > 0 and mem.startsWith(u8, rel, strip)) rel = rel[strip.len..];
        b.getInstallStep().dependOn(&b.addInstallFileWithDir(b.graph.cwdRelativePath(from), dest, b.fmt("{s}/{s}", .{ sub, rel })).step);
        n += 1;
    }
    return n;
}

/// Whether two paths name the same directory, by real path (build.zig's
/// samePhysicalDir; env.sh's same_dir, which zig-toolchain.sh's fetch
/// tests with, must agree). One that does not resolve, such as a prefix
/// not made yet, names another.
fn samePhysicalDir(io: std.Io, a: mem.Allocator, x: []const u8, y: []const u8) bool {
    const rx = std.Io.Dir.cwd().realPathFileAlloc(io, x, a) catch return false;
    const ry = std.Io.Dir.cwd().realPathFileAlloc(io, y, a) catch return false;
    return mem.eql(u8, rx, ry);
}

fn pathExists(io: std.Io, p: []const u8) bool {
    std.Io.Dir.cwd().access(io, p, .{}) catch return false;
    return true;
}
