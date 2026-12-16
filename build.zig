//! Build R with `zig build` — no autoconf, no make (Milestone 5).
//!
//! The build graph replicates what R 4.6.2's configure+make pipeline does
//! (Windows: gnuwin32's make), on linux, macOS and Windows, x86_64 and
//! arm64 (history: .github/devdocs/feat-zig-build/FINALIZATION.md):
//!   1. configure results are replayed from a vendored per-(platform,variant)
//!      config (zigbuild/config/<plat>-<variant>/: config.h, Rconfig.h,
//!      subst.txt — the S-table dumped from a known-good config.status run;
//!      slim and full are separate dirs since capabilities are compile-time),
//!   2. C compiles natively through zig's Compile steps (zig cc semantics:
//!      -fno-sanitize=undefined, -std=gnu23), Fortran through Run steps
//!      (flang, flang-pixi's flang-zig on every platform — zig has no
//!      Fortran frontend of its own),
//!   3. the R-level base-package bootstrap (share/make/basepkg.mk logic)
//!      runs as a sequenced chain of Run steps invoking the freshly built R.
//!
//! `platform`/`os`/`dylib_ext` are resolved at build-script-execution time
//! from the target (see `Os` below) — nothing here is hardcoded to linux.
//!
//! One build option selects the profile:
//!   -Dvariant=slim|full|minimal  (default slim) — tcltk/readline/NLS/
//!      jpeg/tiff for full; minimal (the Python-wheel profile)
//!      additionally drops cairo/png, ICU, OpenMP and libdeflate. One
//!      table (variantFeatures) holds for every OS, Windows included
//!      (readline is unix's only). Each is a real configure profile (own
//!      vendored config dir, checked against the table by
//!      checkVariantConfig), not a flag toggle, since these are
//!      compile-time capabilities in R.
//! The BLAS is chosen when R runs, not when it is built: libRblas
//! (Rblas.dll) is a dispatcher, R_ZIG_BLAS its setting (rblasDispatcher;
//! b16 T7, B16-D35 removed the -Dblas=openblas flavor).
//!
//! Prerequisites: run inside the pixi env (`pixi run build`, or
//! `pixi run -e full build` for the other profiles) with the R
//! source tree fetched at build/R-<version> with r-zig's patch series
//! applied (`zig build fetch`, which scripts/zig-build.sh runs: CRAN's
//! tarball, sha256-checked against scripts/checksums/, and
//! zigbuild/patches/R-<version>/, zigbuild/tools/fetch.zig). A tree whose
//! stamp does not name the series builds nothing (rsource.zig).
//!
//! Everything installs directly into the final prefix (zig build --prefix):
//! <prefix>/lib/R is R_HOME, <prefix>/bin holds the launchers — the same
//! layout make install produces. That tree is the one that ships
//! (feat-no-host-paths F1, F1.7): the build adds the env's shared
//! libraries after the bootstrap (vendorSteps, zigbuild/tools/vendor.zig),
//! and package-standalone.sh only archives it.

const std = @import("std");
const rspec = @import("zigbuild/rspec.zig");
// rzig, the compiler front installed as R_HOME/bin/toolchain/zig-cc etc.
// (feat-no-host-paths F3), and the floors it shares with R's own build.
const rzig_build = @import("zigbuild/tools/rzig/build.zig");
const macho_exports = @import("zigbuild/tools/macho_exports.zig");
const rzig_target = @import("zigbuild/tools/rzig/target.zig");
const rzig_ctx_os = @import("zigbuild/tools/rzig/Ctx.zig").Os;
const floors = @import("zigbuild/tools/rzig/floors.zig");
// The on/off rule for R_ZIG_* switches (R_ZIG_BOOTGATE_LIST here).
const onoff = @import("zigbuild/tools/rzig/onoff.zig");
// R's source tree against its patch series (the fetch step's stamp).
const rsource = @import("zigbuild/tools/rsource.zig");
// The file ops bootgate runs for the bootstrap and the check (isOp).
const fsops = @import("zigbuild/tools/fsops.zig");

pub const r_version = "4.6.2";

/// macOS deployment target of everything this build links, and of the
/// packages compiled through rzig (which spells it "<arch>-native.13.0"):
/// one definition, zigbuild/tools/rzig/floors.zig. See the target comment
/// in build().
const macos_min: std.SemanticVersion = floors.macos;

/// F5/F6: linux is ELF (.so/DT_NEEDED/RUNPATH); macOS is Mach-O
/// (.dylib/install_name/@rpath); windows is MinGW PE/COFF (.dll, no "lib"
/// prefix on R's own core libs — see FINALIZATION.md F6.0/F6.1a for the
/// CLI-only scoping decision: no Rgui.exe, just R.dll+Rblas.dll+
/// Rlapack.dll+Rgraphapp.dll+Riconv.dll and the console front-ends). The
/// Fortran compiler is flang on all three (fortranOne).
const Os = enum { linux, macos, windows };

/// CPU architecture, orthogonal to `Os`: the
/// `zigbuild/config/<platform>-<variant>/` directory names, and on
/// Windows R_ARCH (Ctx.r_arch: x64 on x86_64, none on aarch64).
const Arch = enum {
    x86_64,
    aarch64,

    /// The exact strings already baked into every existing
    /// zigbuild/config/ directory name — "arm64", not "aarch64", even on
    /// Linux (pre-existing convention, unchanged by introducing this
    /// enum).
    fn condaForgeSuffix(arch: Arch) []const u8 {
        return switch (arch) {
            .x86_64 => "x86_64",
            .aarch64 => "arm64",
        };
    }
};

/// Capabilities (tcltk/readline/NLS/jpeg/tiff) are compile-time in R, so
/// slim vs full is a genuine second configure profile — its own vendored
/// config.h/Rconfig.h/subst.txt under zigbuild/config/<plat>-<variant>/,
/// not a flag toggle (see FINALIZATION.md F3.1). `minimal` is smaller than
/// slim (no cairo/png, ICU, OpenMP or libdeflate; pixi.toml's
/// [feature.minimal] has the rationale) and is what the r-zig Python wheel
/// wraps. Which pieces of the compile graph it drops is not decided here
/// but read from its vendored config (Ctx.openmp/Ctx.devcairo), the same
/// way configure's own Makefiles decide; checkVariantConfig stops the build
/// when that config disagrees with variantFeatures.
const Variant = enum { slim, full, minimal };

/// What a variant has: one table for every OS (the user, 2026-11-14:
/// Windows stops being "always full"; chore-release-11 PLAN.md finding 23).
/// The vendored config dir says the same, define by define and key by key,
/// and checkVariantConfig compares the two on every build.
const Features = struct {
    nls: bool, // ENABLE_NLS: translated messages
    tcltk: bool, // HAVE_TCLTK, TCLTK_LIBS: the tcltk package's DLL
    jpeg: bool, // HAVE_JPEG, -ljpeg in BITMAP_LIBS
    tiff: bool, // HAVE_TIFF, -ltiff in BITMAP_LIBS
    png: bool, // HAVE_PNG
    cairo: bool, // BUILD_DEVCAIRO_TRUE "": cairo.so, winCairo.dll
    icu: bool, // USE_ICU (Windows: ICU_LIBS)
    libdeflate: bool, // USE_LIBDEFLATE (Windows: LIBDEFLATE_LIBS)
    // OpenMP for packages: SHLIB_OPENMP_CFLAGS (Makeconf), and with it
    // libomp in the base
    openmp_pkgs: bool,
    // OpenMP inside R: SUPPORT_OPENMP, HAVE_OPENMP_SIMDRED,
    // R_OPENMP_CFLAGS; R's own C is compiled with -fopenmp and libR links
    // libomp. On Windows too, unlike upstream, whose config.h leaves it
    // off because MinGW's libgomp was "too slow to be usable"
    // (gnuwin32/fixed/h/config.h, main/Makefile.win's array-CPPFLAGS);
    // r-zig links LLVM's libomp there, as on unix.
    openmp_r: bool,
    // OS-inherent, not the variant's choice:
    readline: bool, // HAVE_LIBREADLINE: unix full only (Windows has getline)
    memory_profiling: bool, // R_MEMORY_PROFILING: upstream's default per OS (Windows on, unix off)
};

/// Public, with r_version, for zigbuild/config/contract.zig, which holds
/// every vendored config directory to this table.
pub fn variantFeatures(variant: Variant, os: Os) Features {
    const slim = Features{
        .nls = false,
        .tcltk = false,
        .jpeg = false,
        .tiff = false,
        .png = true,
        .cairo = true,
        .icu = true,
        .libdeflate = true,
        .openmp_pkgs = true,
        .openmp_r = true,
        .readline = false,
        .memory_profiling = os == .windows,
    };
    return switch (variant) {
        .slim => slim,
        .full => blk: {
            var f = slim;
            f.nls = true;
            f.tcltk = true;
            f.jpeg = true;
            f.tiff = true;
            f.readline = os != .windows;
            break :blk f;
        },
        .minimal => blk: {
            var f = slim;
            f.png = false;
            f.cairo = false;
            f.icu = false;
            f.libdeflate = false;
            f.openmp_pkgs = false;
            f.openmp_r = false;
            break :blk f;
        },
    };
}

/// The names libRblas exports (zigbuild/rblas/names.zig): Rblas.def's and
/// dsdot_, for the dispatcher's and libRblas-ref's export lists.
const rblas_names = @import("zigbuild/rblas/names.zig");

const Ctx = struct {
    b: *std.Build,
    target: std.Build.ResolvedTarget,
    os: Os,
    dylib_ext: []const u8, // ".so" (linux) or ".dylib" (macOS) — R_DYLIB_EXT;
    // only libR/libRblas/libRlapack use this. Packages/modules always use
    // SHLIB_EXT, which is ".so" on every platform R supports.
    variant: Variant,
    feat: Features, // variantFeatures(variant, os); tcltk also with -Dtcltk (addTcltk)
    tcltk_addon: bool, // -Dtcltk: Tcl/Tk on top of the variant (addTcltk)
    conda: []const u8,
    src_abs: []const u8, // absolute path of R source tree
    src: std.Build.LazyPath,
    prefix: []const u8, // absolute install prefix
    rhome: []const u8, // prefix ++ "/lib/R"
    config_dir: []const u8, // "zigbuild/config/<platform>-<variant>" (Windows: win-<variant>) — vendored config.h/Rconfig.h/subst.txt
    // R's R_ARCH without its slash: "x64" on x86_64 Windows (gnuwin32's
    // WIN = 64: bin/x64, etc/x64, modules/x64, library/<pkg>/libs/x64),
    // "" on aarch64 Windows and off Windows. R's aarch64 Windows build
    // runs with WIN= (MkRules.rules: no sub-architecture, Rgui.exe and
    // the rest directly in bin/), so CRAN's aarch64 R has bin/Rscript.exe,
    // etc/Makeconf and libs/<pkg>.dll (archDir, archSub).
    r_arch: []const u8,
    // From the vendored S-table (applyVariantConfig, every OS): OpenMP
    // compile/link flags for R's own C only when configure found them
    // (R_OPENMP_CFLAGS non-empty), and grDevices' cairo.so (Windows:
    // winCairo.dll) only when configure would have built it
    // (BUILD_DEVCAIRO_TRUE is "" — src/library/grDevices/src/
    // Makefile.in's `@BUILD_DEVCAIRO_TRUE@ cairodevice`). Both false for
    // minimal only. Packages' OpenMP (SHLIB_OPENMP_CFLAGS; Windows'
    // etc/x64/Makeconf @OPENMP@) is the S-table's alone, checked against
    // the variant table (checkVariantConfig).
    openmp: bool,
    devcairo: bool,
    flangrt_dir: []const u8, // conda clang resource dir holding libflang_rt.runtime.a (findFlangRt)
    flang: []const u8, // the flang build() located (BUILD_PREFIX's or the env's); fortranOne runs it
    // config.h's CC_VER and FC_VER, which R_compiled_by() returns: what
    // the compilers of this build say (versionLine), on every OS
    cc_ver: []const u8,
    fc_ver: []const u8,
    sdk: []const u8, // macOS: the installed SDK's root (xcrun); "" elsewhere
    prefix_is_env: bool, // the install prefix is the env R is built in (the conda build): samePhysicalDir
    // linux and macOS: <env>/zig-libs/<triple> when the env has it
    // (libs-zig-pixi's static zig-* packages; wave 17, "one R, no
    // conda-forge library"): R's own compiles search its include/ before
    // the env's, and an -l of a subst.txt link list that names one of its
    // archives links that archive by path (applyLinkFlags), so R's
    // binaries need no conda-forge shared library for it. null on
    // Windows and without the directory.
    ziglibs: ?[]const u8 = null,
    /// macOS with NLS (full) and zig-libs: a directory holding only the
    /// env's gettext libintl.h, searched before zig-libs' include, where
    /// zig-glib's proxy-libintl header would make R call g_libintl_*
    /// names that gettext's libintl.8.dylib does not define (setNlsInclude)
    nls_include: ?[]const u8 = null,
    // Every C compile of R's own starts with these (addCGroup, the cairo
    // module): no directory of the build machine in __FILE__, the debug
    // info or the OpenMP source locations (filePathFlags).
    path_flags: []const []const u8,
    subst: std.StringHashMap([]const u8),
    // Makeconf's own values for the keys that name the build environment
    // (loadSubstFile, makeconfValue): substituted over `subst` into
    // etc/Makeconf only.
    mk_subst: std.StringHashMap([]const u8),
    geninc: std.Build.LazyPath, // generated headers dir (config.h, Rconfig.h, ...)
    libR: *std.Build.Step.Compile,
    // libRblas (Rblas.dll): the BLAS dispatcher (rblasDispatcher);
    // libRlapack (Rlapack.dll): R's LAPACK
    rblas: ?*std.Build.Step.Compile,
    rlapack: ?*std.Build.Step.Compile,
    // rzig for R's target: the compilers Makeconf names (installRzig)
    rzig: std.Build.LazyPath, // rzig_build.Artifacts.bin
    rzig_object: ?rzig_build.LinkObject, // installed beside it (installRzig)
    rzig_marker: ?rzig_build.LinkObject, // linux: beside it too (installRzig; b16 T9)
    rzig_shim: ?std.Build.LazyPath, // linux: libstdcxx-shim/ beside it (installRzig)
    // macOS: the step every image's `rzig bindcheck` run joins
    // (macBindCheck, b16 T2); null where none runs
    macho_bindcheck: ?*std.Build.Step = null,
    // bootgate (zigbuild/tools/bootgate.zig), built once for the
    // bootstrap's gate and the file ops of the bootstrap and the check
    // (fsops.zig): bootgateExe
    bootgate: ?*std.Build.Step.Compile = null,

    /// Link a library this build makes (libR, libRblas, libRlapack). Off
    /// Windows by its file: `linkLibrary` would also add the library's
    /// zig-cache directory as an rpath (std.Build does that for every
    /// linked dynamic artifact), a build-machine path in what ships.
    /// Windows links the import library and has no rpaths. macOS: the
    /// copy hideZigLibs cut (installedBin), so a module that calls zlib
    /// (grDevices) takes its own archive's copy, not libR's hidden one,
    /// which the linked file still exports (wave 17, decision A).
    fn linkSibling(ctx: *const Ctx, mod: *std.Build.Module, lib: *std.Build.Step.Compile) void {
        if (ctx.os == .windows) mod.linkLibrary(lib) else mod.addObjectFile(installedBin(lib));
    }

    /// Where an artifact is installed, for its rpaths.
    const RDir = enum { rlib, modules, exec, pkglibs };

    /// The rpaths of an artifact: R_HOME/lib and <prefix>/lib, relative to
    /// its own directory ($ORIGIN on ELF, @loader_path on Mach-O). conda
    /// and the standalone tree share that layout (<prefix>/lib/R and
    /// <prefix>/lib), so these are final: nothing rewrites them after the
    /// build (feat-no-host-paths PLAN.md, F1.2). No absolute rpath is
    /// added anywhere; the R this build runs finds the env's libraries
    /// through buildLdPath. No-op on Windows.
    fn relRPaths(ctx: *const Ctx, mod: *std.Build.Module, where: RDir) void {
        const origin = switch (ctx.os) {
            .linux => "$ORIGIN",
            .macos => "@loader_path",
            .windows => return,
        };
        const rel: [2][]const u8 = switch (where) {
            .rlib => .{ "", "/../.." },
            .modules => .{ "/../lib", "/../.." },
            .exec => .{ "/../../lib", "/../../.." },
            .pkglibs => .{ "/../../../lib", "/../../../.." },
        };
        for (rel) |r| mod.addRPathSpecial(ctx.b.fmt("{s}{s}", .{ origin, r }));
    }

    /// Link libRblas, the dispatcher (rblasDispatcher).
    fn linkBlas(ctx: *const Ctx, mod: *std.Build.Module) void {
        ctx.linkSibling(mod, ctx.rblas.?);
    }

    fn path(ctx: *const Ctx, sub: []const u8) std.Build.LazyPath {
        return ctx.src.path(ctx.b, sub);
    }
    fn absSub(ctx: *const Ctx, comptime fmt: []const u8, args: anytype) []const u8 {
        return ctx.b.fmt(fmt, args);
    }

    /// conda-forge's own real packaging convention: non-Python Windows
    /// content lives under Library/{bin,lib,include}, unix content lives
    /// flat under {bin,lib,include} — not artificial, but re-derived as
    /// an inline ternary independently at many call sites before this
    /// helper existed. `sub` is a comptime path fragment, e.g. "lib" or
    /// "include".
    fn condaDir(ctx: *const Ctx, comptime sub: []const u8) []const u8 {
        return switch (ctx.os) {
            .windows => ctx.absSub("{s}/Library/" ++ sub, .{ctx.conda}),
            else => ctx.absSub("{s}/" ++ sub, .{ctx.conda}),
        };
    }

    /// Library search path for the R this build runs (bootstrap, `verify
    /// Rscript`, `zig build check`), set as R_LD_LIBRARY_PATH, which the
    /// installed etc/ldpaths honours and turns into LD_LIBRARY_PATH or
    /// DYLD_FALLBACK_LIBRARY_PATH inside bin/R (after macOS's SIP has
    /// dropped DYLD_* from the environment of the /bin/sh it runs under).
    /// The env's lib dir is a build-time need only: nothing installed
    /// records it (feat-no-host-paths PLAN.md, F1.1). Null on Windows,
    /// which finds DLLs through PATH and the exe's directory.
    fn buildLdPath(ctx: *const Ctx) ?[]const u8 {
        if (ctx.os == .windows) return null;
        return ctx.absSub("{s}/lib:{s}", .{ ctx.rhome, ctx.condaDir("lib") });
    }

    /// Add {conda}/lib (Library/lib on Windows) as a library search path
    /// and, on unix/macOS only — rpath is a real ELF/Mach-O concept with
    /// no Windows/PE analogue (PE's DLL search is PATH/same-directory
    /// based instead) — pair it with the identical rpath entry. Every
    /// call site used to do this by hand; this removes the "did I
    /// remember the rpath pairing" question.
    fn addCondaLibPath(ctx: *const Ctx, mod: *std.Build.Module) void {
        const lib_dir = ctx.condaDir("lib");
        mod.addLibraryPath(.{ .cwd_relative = lib_dir });
    }

    /// macOS: the two SDK search dirs a deployment-target link leaves out
    /// (see the target comment in build()): -F for -framework, and usr/lib
    /// for the SDK-only libraries (libresolv, libobjc's dependencies). Call
    /// it last on a module, once every other -L is in: zig searches library
    /// dirs in the order they were added, and the SDK's usr/lib also has
    /// .tbd stubs for libz, libiconv and libcurl, so ahead of conda's lib
    /// dir those -l flags would bind the SDK's older libraries without a
    /// word. No-op off macOS.
    fn addSdkPaths(ctx: *const Ctx, mod: *std.Build.Module) void {
        if (ctx.sdk.len == 0) return;
        mod.addFrameworkPath(.{ .cwd_relative = ctx.absSub("{s}/System/Library/Frameworks", .{ctx.sdk}) });
        mod.addLibraryPath(.{ .cwd_relative = ctx.absSub("{s}/usr/lib", .{ctx.sdk}) });
    }

    /// R_HOME install-dir for `sub` — "Library/lib/R/<sub>" on Windows
    /// (must match ctx.rhome; see the NTFS Lib/ case-fold note at this
    /// struct's rhome-computation call site), "lib/R/<sub>" elsewhere.
    /// `sub` is a comptime path fragment; pass "" for R_HOME itself.
    fn rhomeInstallDir(ctx: *const Ctx, comptime sub: []const u8) std.Build.InstallDir {
        return .{ .custom = switch (ctx.os) {
            .windows => "Library/lib/R/" ++ sub,
            else => "lib/R/" ++ sub,
        } };
    }

    /// `base` with R_ARCH appended, as gnuwin32's `$(base)$(R_ARCH)`:
    /// "bin/x64" on x86_64 Windows, "bin" on aarch64 Windows.
    fn archSub(ctx: *const Ctx, base: []const u8) []const u8 {
        if (ctx.r_arch.len == 0) return base;
        return ctx.b.fmt("{s}/{s}", .{ base, ctx.r_arch });
    }

    /// R_HOME install-dir for `base` with R_ARCH appended (archSub):
    /// Library/lib/R/bin/x64 on x86_64 Windows, Library/lib/R/bin on
    /// aarch64 Windows.
    fn archDir(ctx: *const Ctx, base: []const u8) std.Build.InstallDir {
        return .{ .custom = ctx.b.fmt("{s}{s}", .{ if (ctx.os == .windows) "Library/lib/R/" else "lib/R/", ctx.archSub(base) }) };
    }

    /// -DR_ARCH="<r_arch>", gnuwin32's arch_DEFS (MkRules.rules): "x64"
    /// on x86_64 Windows, "" on aarch64 Windows.
    fn archDefine(ctx: *const Ctx) []const u8 {
        return ctx.b.fmt("-DR_ARCH=\"{s}\"", .{ctx.r_arch});
    }
};

pub fn build(b: *std.Build) !void {
    const arena = b.allocator;
    const io = b.graph.io;

    // `zig build fetch` (backlog M-20, b15-rzig RV5): R's source tarball
    // from CRAN, then its CDN, its sha256 checked against
    // scripts/checksums/, extracted to build/R-<ver>, and the patch series
    // zigbuild/patches/R-<ver>/ applied (zigbuild/tools/fetch.zig, with
    // zigbuild/patcher/patch.zig; the tree's stamp, rsource.zig, says what
    // it carries). Before everything else: the rest of this configure step
    // reads that tree, so with no tree, or one without the series, only
    // this step (and the error below) exists. -Dfetch-only stops here in
    // any case (scripts/zig-build.sh), so a fetch never configures the
    // whole build for nothing.
    const fetch_step = b.step("fetch", "Download R's source (CRAN, then its CDN), check its sha256, extract it to build/R-" ++ r_version ++ " and apply zigbuild/patches/R-" ++ r_version);
    // Without a checksum file fetch stops (b15-rzig RV2); this writes it
    // from the download, for a new R version whose sha256 was checked
    // against R's announcement and recipe.yaml's.
    const pin_r_checksum = b.option(bool, "pin-r-checksum", "zig build fetch: write scripts/checksums/R-" ++ r_version ++ ".sha256 from the downloaded tarball when it is missing (a new R version)") orelse false;
    const fetch_only = b.option(bool, "fetch-only", "Define the fetch step only (scripts/zig-build.sh: `zig build fetch -Dfetch-only`)") orelse false;
    const patch_dir = "zigbuild/patches/R-" ++ r_version;
    {
        const fetch_mod = b.createModule(.{
            .root_source_file = b.path("zigbuild/tools/fetch.zig"),
            .target = b.graph.host,
            .optimize = .ReleaseSafe,
        });
        fetch_mod.addImport("patch", b.createModule(.{ .root_source_file = b.path("zigbuild/patcher/patch.zig") }));
        const fetch_exe = b.addExecutable(.{ .name = "fetch", .root_module = fetch_mod });
        const run = b.addRunArtifact(fetch_exe);
        run.setName("fetch R " ++ r_version);
        run.has_side_effects = true;
        const tar_name = "R-" ++ r_version ++ ".tar.gz";
        if (pin_r_checksum) run.addArg("--pin");
        run.addArgs(&.{
            rootPath(b, "build/" ++ tar_name),
            rootPath(b, "scripts/checksums/R-" ++ r_version ++ ".sha256"),
            rootPath(b, "build/R-" ++ r_version),
            rootPath(b, patch_dir),
            "https://cran.r-project.org/src/base/R-4/" ++ tar_name,
            "https://cloud.r-project.org/src/base/R-4/" ++ tar_name,
        });
        fetch_step.dependOn(&run.step);
    }
    // `zig build conda`: the conda recipe's one script line
    // (recipe/recipe.yaml). It runs conda-stage
    // (zigbuild/conda/stage.zig), which starts with the recipe's pristine
    // R-src and runs the fetch above, this build, the toolchain build and
    // the recommended packages' as child `zig build`s. Defined here, with
    // fetch, before the configure step reads R's tree: the recipe's work
    // dir has none yet. Its children take ZIG_BIN's zig when set, else
    // the zig that runs this step.
    {
        const conda_step = b.step("conda", "The conda recipe's build: R, the toolchain's build tools and the recommended packages into $PREFIX (rattler-build runs it)");
        const stage_exe = b.addExecutable(.{ .name = "conda-stage", .root_module = b.createModule(.{
            .root_source_file = b.path("zigbuild/conda/stage.zig"),
            .target = b.graph.host,
            .optimize = .ReleaseSafe,
        }) });
        const run = b.addRunArtifact(stage_exe);
        run.setName("conda stage");
        run.has_side_effects = true;
        run.stdio = .inherit;
        run.addArgs(&.{ b.graph.zig_exe, try buildRoot(b, io), r_version });
        conda_step.dependOn(&run.step);
    }
    // The BLAS dispatcher's unit tests (zigbuild/rblas/dispatch.zig: its
    // names, the setting, the per-name fallback, 32 threads on the first
    // call) and macho-exports' (exportList's macOS half), on the build
    // machine; R's source is not needed.
    {
        const t = b.addTest(.{ .root_module = b.createModule(.{
            .root_source_file = b.path("zigbuild/rblas/dispatch.zig"),
            .target = b.graph.host,
            .link_libc = true,
        }) });
        t.use_llvm = true;
        const step = b.step("rblas-test", "Run the unit tests of the BLAS dispatcher and of macho-exports");
        step.dependOn(&b.addRunArtifact(t).step);
        // macOS export lists (exportList, B16-D64): zig-linked fixtures
        const me = b.addTest(.{ .root_module = b.createModule(.{
            .root_source_file = b.path("zigbuild/tools/macho_exports.zig"),
            .target = b.graph.host,
        }) });
        step.dependOn(&b.addRunArtifact(me).step);
    }
    const have_src = if (std.Io.Dir.cwd().access(io, rootPath(b, "build/R-" ++ r_version ++ "/VERSION"), .{})) |_| true else |_| false;
    // What the tree carries (rsource.zig): only a tree with this series
    // builds, so `zig build` alone never builds an unpatched R.
    const src_state: rsource.State = if (have_src) blk: {
        const series = rsource.load(arena, io, rootPath(b, patch_dir)) catch |err| {
            std.debug.print("error: cannot read the patch series {s}: {t}\n", .{ patch_dir, err });
            return error.PatchSeries;
        };
        break :blk try rsource.state(arena, io, rootPath(b, "build/R-" ++ r_version), series.stamp);
    } else .other;
    if (fetch_only or src_state != .applied) {
        // Only `zig build fetch` can succeed; any other step says why.
        if (!fetch_only) {
            // This graph depends on the tree, which zig's configure cache
            // does not see (its key is the -D options and the build files):
            // a cached refusal would outlive the `zig build fetch` it asks
            // for. -Dfetch-only's graph does not depend on the tree.
            b.graph.poisonCache();
            const fail = b.addFail(if (!have_src)
                "R source tree not found at build/R-" ++ r_version ++ ": run `zig build fetch` first (scripts/zig-build.sh does)"
            else
                "build/R-" ++ r_version ++ " does not carry the patch series " ++ patch_dir ++ " (its stamp, .r-zig-patches): run `zig build fetch`, which applies it (scripts/zig-build.sh does)");
            b.getInstallStep().dependOn(&fail.step);
        }
        _ = b.option([]const u8, "prefix", "The same directory as --prefix (zig 0.17's configure step does not see --prefix): R's install tree");
        _ = b.option(Variant, "variant", "R build variant: slim (default), full, or minimal");
        return;
    }

    const conda = b.graph.environ_map.get("CONDA_PREFIX") orelse {
        std.debug.print("error: CONDA_PREFIX not set — run through pixi (`pixi run build`)\n", .{});
        return error.MissingCondaPrefix;
    };
    // conda-forge's macOS zig links a shared libc++ in place of its own
    // static one when ZIG_LIBCXX=shared (its activation sets it under
    // CONDA_BUILD; register ZT-060, M-16 c), and libR links zig's libc++
    // through ICU (zig-libs): with it set, libR loaded @rpath/libc++.1.dylib
    // (omicron, 2026-12-14). zig build's compiles inherit this environment
    // and the configure step cannot change theirs, so scripts/zig-build.sh
    // unsets it and a build that still has it stops here. It replaces the
    // libc++ mirror R's links got as their zig lib dir until wave 18.
    if (b.graph.environ_map.get("ZIG_LIBCXX")) |v| {
        std.debug.print("error: ZIG_LIBCXX={s} is set: conda-forge's zig would link a shared libc++ into R; unset it (scripts/zig-build.sh does)\n", .{v});
        return error.ZigLibcxxSet;
    }

    // zig 0.17's configure step does not see --prefix, and reads nothing it
    // can track: R's sources, the vendored config, the env. -Dprefix repeats
    // --prefix (scripts/zig-build.sh passes both).
    b.graph.poisonCache();
    const prefix_opt = b.option([]const u8, "prefix", "The same directory as --prefix (zig 0.17's configure step does not see --prefix): R's install tree");
    const root_abs = try buildRoot(b, io);
    const src_rel = "build/R-" ++ r_version;
    // b.pathFromRoot resolves using the OS-native separator (backslash on
    // Windows) — harmless for compile-flag/file-path use (zig cc/clang and
    // Windows APIs both accept forward slashes just fine either way), but
    // this same string also gets interpolated directly into R code string
    // literals throughout bootstrap()/stageLibraryPayload() (e.g.
    // "tools:::sysdata2LazyLoadDB(\"{s}/...\", ...)"), where R's parser
    // reads a literal backslash as the start of an escape sequence —
    // `C:\Users\...` breaks specifically on the "\U" in "Users", which R
    // parses as (and rejects) a malformed `\Uxxxxxxxx` Unicode escape.
    // Found via a real bootstrap parse error ("'\U' used without hex
    // digits") that only surfaced once the R_HOME/dirstrip fix let R
    // actually start up far enough to parse the piped code at all.
    // Normalize once here so every downstream use — compile flags AND R
    // code strings — is uniformly forward-slash, matching ctx.rhome/
    // ctx.prefix (already forward-slash, since Windows' own --prefix
    // argument is passed that way); a no-op on unix, which has no
    // backslashes to replace.
    const src_abs = std.mem.replaceOwned(u8, b.allocator, b.fmt("{s}/{s}", .{ root_abs, src_rel }), "\\", "/") catch @panic("OOM");

    const variant = b.option(Variant, "variant", "R build variant: slim (default), full, or minimal") orelse .slim;
    // The conda build's add-on r-zig-tcltk (recipe/recipe.yaml): the
    // variant's R with Tcl/Tk on top (HAVE_TCLTK, the tcltk package's DLL
    // and its real R code), from the full config's Tcl/Tk keys
    // (addTcltk). The full variant has it already.
    const tcltk = b.option(bool, "tcltk", "Tcl/Tk on top of the variant (the conda build's r-zig-tcltk add-on)") orelse false;

    // R's platform is the native one of the zig that runs this build,
    // which is the platform pixi installed the environment for (env.sh
    // stops when that is not the platform its shell runs on: an emulated
    // environment, chore-release-11 finding 29). It must be: R links that
    // environment's conda libraries, so a -Dtarget naming another arch
    // could only fail at the link. build.zig takes no -Dtarget, and
    // makes the rest of the query explicit below. Packages are compiled
    // for R's platform by rzig, which is built for it and names it on
    // every command (zigbuild/tools/rzig/target.zig).
    const native = b.resolveTargetQuery(.{});
    const os: Os = switch (native.result.os.tag) {
        .linux => .linux,
        .macos => .macos,
        .windows => .windows,
        else => {
            std.debug.print("error: unsupported target OS '{s}' (only linux, macos, and windows are supported so far)\n", .{@tagName(native.result.os.tag)});
            return error.UnsupportedOS;
        },
    };
    // On real Windows hardware, native target resolution defaults to the
    // MSVC ABI — this whole toolchain (flang-zig's MinGW target,
    // MinGW .dll.a import libraries, rzig's GNU-style binutils) is built on
    // the GNU/MinGW ABI instead (what `zig cc` itself defaults to there,
    // and so what rzig's gcc.exe compiles packages for), so re-resolve
    // explicitly.
    //
    // On Linux, pin the glibc floor to 2.17 (RHEL/CentOS 7 era, ~2013) —
    // zig cross-links against its own bundled old-glibc stubs for this,
    // no old build machine/container needed. glibc's own ABI guarantee is
    // strictly backward compatible (a 2.17-targeted binary runs unchanged
    // on any newer glibc), so this is a strict compatibility win with no
    // downside, not a separate build variant: requested for older HPC
    // servers still on glibc 2.17, but there's no reason every other
    // Linux target shouldn't get the same floor for free. Verified this
    // is not just theoretical: conda-forge's own linux-64 packages
    // (libcurl.so.4 checked directly via `objdump -T`) already cap out at
    // GLIBC_2.17 themselves — conda-forge deliberately builds against an
    // old sysroot for exactly this reason, so the non-zig-compiled
    // dependencies (conda libs) were already
    // compatible; only this project's own zig-compiled code defaulted to
    // the host's (much newer) native glibc before this.
    // .cpu_model = .baseline everywhere (not native): these artifacts
    // ship to arbitrary consumer machines through the conda channel, so
    // native-CPU codegen was always wrong for them — same portability
    // argument as the glibc floor above, and conda-forge's own packages
    // are baseline-ISA for the same reason. (Introduced while chasing a
    // SIGILL in R's bootstrap on GitHub's ubuntu-24.04-arm runners, which
    // it did not fix — that crash was unrelated to codegen: gfortran's
    // implicit search dirs put conda's aarch64 *sysroot* lib64, which
    // ships its own libc.so.6/ld-linux, on R_LD_LIBRARY_PATH, so every
    // R process loaded a foreign glibc under the host ld.so and died in
    // startup with SIGILL or SIGSEGV. No platform uses gfortran any more.
    // Baseline stays on its own merits.)
    //
    // macOS: the same floor idea as glibc 2.17, as a deployment target
    // (macos_min, 13.0). A native macOS query makes zig stamp every
    // binary's LC_BUILD_VERSION minos with the *build host's* version, so
    // a tree built on macOS 26 claims to need 26 (and make-wheel.py derives
    // the wheel tag from exactly that). 13.0 was zig 0.16's own supported
    // floor; zig 0.17 runs on macOS 15 and later but still builds for 13.0
    // (floors.zig). The query names no OS tag, only
    // os_version_min (the "<arch>-native.13.0" rzig passes): zig then
    // treats the OS as non-native, so it stamps 13.0 and records no rpath
    // per -L directory, while the ABI still counts as native, so headers
    // and libSystem come from the installed SDK (std.Target.Query's
    // isNativeOs requires os_version_min == null; LibCDirs.detect looks
    // for the SDK when isNativeAbi). The non-native link searches neither
    // the SDK's frameworks nor its usr/lib, so ctx.addSdkPaths adds both
    // back. "<arch>-macos.13.0" (an explicit OS tag) would lose the SDK
    // altogether. Verified on omicron 2026-10-01 for every Mach-O under
    // lib/R (feat-no-host-paths PLAN.md, "macOS deployment target").
    const target = if (os == .windows)
        b.resolveTargetQuery(.{ .abi = .gnu, .cpu_model = .baseline })
    else if (os == .linux)
        b.resolveTargetQuery(.{ .abi = .gnu, .glibc_version = floors.glibc, .cpu_model = .baseline })
    else
        b.resolveTargetQuery(.{ .cpu_model = .baseline, .os_version_min = .{ .semver = macos_min } });
    // The installed SDK, asked the way zig itself asks
    // (std.zig.system.darwin.getSdk); "" off macOS.
    const sdk: []const u8 = if (os == .macos)
        std.mem.trim(u8, b.run(&.{ "/usr/bin/xcrun", "--sdk", "macosx", "--show-sdk-path" }), " \t\r\n")
    else
        "";
    const arch: Arch = switch (target.result.cpu.arch) {
        .x86_64 => .x86_64,
        .aarch64 => .aarch64,
        else => {
            std.debug.print("error: unsupported target arch '{s}'\n", .{@tagName(target.result.cpu.arch)});
            return error.UnsupportedArch;
        },
    };
    const arch_str = arch.condaForgeSuffix();
    const platform = switch (os) {
        .linux => b.fmt("linux-{s}", .{arch_str}),
        .macos => b.fmt("osx-{s}", .{arch_str}),
        .windows => b.fmt("win-{s}", .{arch_str}),
    };
    const dylib_ext = switch (os) {
        .linux => ".so",
        .macos => ".dylib",
        .windows => ".dll",
    };
    // Windows: one directory per variant for both arches,
    // zigbuild/config/win-{slim,full,minimal} (and win-common's
    // Makeconf.win, which all three share). gnuwin32's config.h is R's own
    // fixed one, which picks R_CPU and R_PLATFORM by __aarch64__ and
    // takes R_ARCH from the command line (ctx.r_arch), so nothing in it is
    // the arch's. Each dir is that file with the variant table's flips
    // (its PROVENANCE).
    const config_dir = if (os == .windows)
        b.fmt("zigbuild/config/win-{s}", .{@tagName(variant)})
    else
        b.fmt("zigbuild/config/{s}-{s}", .{ platform, @tagName(variant) });

    // R_HOME: <prefix>/lib/R on unix. On Windows this MUST NOT be "lib/R"
    // — NTFS case-folds it into a conda/pixi env's own "Lib" (Python's
    // stdlib), silently dumping R's tree inside site-packages and off
    // PATH entirely (same bug class scripts/env.sh already works around
    // for the autoconf/gnuwin32 path — see FINALIZATION.md F6.2).
    // b.install_prefix carries the OS-native separator too, same as
    // b.pathFromRoot (see src_abs above) — normally harmless, but
    // ctx.prefix/ctx.rhome (derived from it) get interpolated into R
    // code strings throughout bootstrap()/stageLibraryPayload() just
    // like src_abs does. Never hit before by coincidence: a conda-
    // sandbox build with a short `--output-dir` (fixing an unrelated
    // dlltool path-length limit) produced a host-env directory literally
    // named "h_env", and "\h" is not a valid R escape sequence at all
    // ('\h' is an unrecognized escape...) — surfacing a latent bug that,
    // for OTHER letters forming a *valid* (but wrong) R escape (`\n`,
    // `\t`, `\r`, ...), could have been silently corrupting the path
    // instead of erroring. Normalize once here, matching src_abs exactly.
    const install_prefix = std.mem.replaceOwned(u8, arena, prefix_opt orelse {
        std.debug.print("error: pass -Dprefix=<dir>, the same directory as --prefix (scripts/zig-build.sh does)\n", .{});
        return error.MissingPrefix;
    }, "\\", "/") catch @panic("OOM");
    const rhome = switch (os) {
        .windows => b.fmt("{s}/Library/lib/R", .{install_prefix}),
        else => b.fmt("{s}/lib/R", .{install_prefix}),
    };

    // R's Fortran compiler is flang, flang-pixi's zig-built flang-zig, on
    // every platform (pixi.toml, recipe.yaml; consolidation/PLAN.md Phase
    // 2, gfortran gone since 2026-10-03). Looked for on disk, in the env
    // and, in a rattler-build sandbox, in $BUILD_PREFIX, where the
    // compilers (build: deps) live while $CONDA_PREFIX is the host env
    // with only the runtime (flang-rt-zig); never on PATH, so a host
    // flang is never mistaken for it. fortranOne runs this file (ctx.flang),
    // not `flang` by name from PATH. Printed once, so a build log always says which flang
    // built R's Fortran. Without one the build stops here, with one error.
    const flang_bin: []const u8 = blk: {
        var probed = std.ArrayList(u8).empty;
        const prefixes = [_]?[]const u8{ b.graph.environ_map.get("BUILD_PREFIX"), conda };
        for (prefixes) |maybe| {
            const pfx = maybe orelse continue;
            const cand = switch (os) {
                .windows => b.fmt("{s}/Library/bin/flang.exe", .{pfx}),
                else => b.fmt("{s}/bin/flang", .{pfx}),
            };
            std.Io.Dir.cwd().access(io, cand, .{}) catch {
                try probed.appendSlice(arena, b.fmt(" {s}", .{cand}));
                continue;
            };
            break :blk cand;
        }
        std.debug.print("error: no flang in this environment (looked for{s}): R's Fortran needs flang-pixi's flang-zig, a dependency in pixi.toml and recipe/recipe.yaml\n", .{probed.items});
        return error.MissingFlang;
    };
    std.debug.print("r-zig: Fortran compiler = flang ({s}; {s})\n", .{ flang_bin, platform });

    var ctx = Ctx{
        .b = b,
        .target = target,
        .os = os,
        .dylib_ext = dylib_ext,
        .variant = variant,
        .feat = variantFeatures(variant, os),
        .tcltk_addon = tcltk,
        .conda = conda,
        .src_abs = src_abs,
        .src = b.path(src_rel),
        .prefix = install_prefix,
        .rhome = rhome,
        .config_dir = config_dir,
        .r_arch = if (os == .windows and arch == .x86_64) "x64" else "",
        .sdk = sdk,
        .prefix_is_env = samePhysicalDir(io, arena, install_prefix, conda),
        // From subst.txt, once it is loaded: applyVariantConfig.
        .openmp = false,
        .devcairo = false,
        .flangrt_dir = try findFlangRt(b, io, conda, os),
        .flang = flang_bin,
        .cc_ver = versionLine(b, &.{ b.graph.zig_exe, "cc", "-target", version_probe_target, "--version" }),
        .fc_ver = versionLine(b, &.{ flang_bin, "--version" }),
        .path_flags = &.{},
        .subst = std.StringHashMap([]const u8).init(arena),
        .mk_subst = std.StringHashMap([]const u8).init(arena),
        .geninc = undefined,
        .libR = undefined,
        .rblas = undefined,
        .rlapack = undefined,
        .rzig = undefined,
        .rzig_object = null,
        .rzig_marker = null,
        .rzig_shim = null,
    };
    ctx.path_flags = try filePathFlags(&ctx, io);
    {
        // Windows: <env>/Library/zig-libs/<triple> (libs CONTRACT §6; one R
        // on Windows, wave 18)
        const d = b.fmt("{s}/{s}zig-libs/{s}", .{ conda, if (os == .windows) "Library/" else "", zigLibsTriple(os, target.result.cpu.arch) });
        if (pathExists(io, d)) ctx.ziglibs = d;
    }

    // rzig (zigbuild/tools/rzig/main.zig): the compiler front Makeconf
    // names, for R's own target (glibc floor, deployment target,
    // windows-gnu), installed under the toolchain names by installRzig.
    // R's version goes into the text rzig prints for a missing toolchain
    // group (groups.zig); the platform there is this target's.
    // `zig build rzig-test` runs its unit tests on the build machine.
    {
        const rz = rzig_build.add(b, b.path("zigbuild/tools/rzig"), target, rzig_build.default_optimize, r_version);
        ctx.addSdkPaths(rz.exe.root_module);
        ctx.rzig = rz.bin;
        ctx.rzig_object = rz.object;
        ctx.rzig_marker = rz.marker;
        ctx.rzig_shim = rz.shim;
        // macOS: R's own images checked as rzig checks a package's link
        // (macBindCheck, b16 T2, B16-D7)
        if (macBindCheckWanted(&ctx)) ctx.macho_bindcheck = b.step("macho-bindcheck", "Check the binds of R's own Mach-O images with rzig (F-macho-addend)");
        const inst = installRzig(&ctx);
        b.getInstallStep().dependOn(inst);
        b.step("rzig", "Build rzig and install it as the compilers in R_HOME/bin/toolchain").dependOn(inst);
        const rzt = b.step("rzig-test", "Run rzig's unit tests");
        rzt.dependOn(&b.addRunArtifact(rz.tests).step);
    }

    try checkConfigFreshness(b, io, config_dir);

    // Windows (F6): gnuwin32's build is structurally different enough
    // (no config.status, no shell launchers, mutual-DLL linking) that it
    // has its own implementation, buildWindows — see FINALIZATION.md F6
    // for the ground-truth extraction. It builds R.dll, Rblas.dll,
    // Rlapack.dll, Rgraphapp.dll, Riconv.dll and the console front-ends
    // (Rscript.exe, Rterm.exe, R.exe, Rcmd.exe; bin/'s R.exe and
    // Rscript.exe), no Rgui.exe (F6.0's CLI-only scope).
    if (os == .windows) return buildWindows(&ctx, io);

    try loadSubstTable(&ctx, io, config_dir);
    // Makeconf's CPPFLAGS and LDFLAGS are empty in every distribution
    // (feat-no-host-paths F3b): the compilers, rzig, add the environment's
    // -I and -L, and for a conda env the rpath into its lib dir
    // (zigbuild/tools/rzig/environment.zig). An empty assignment still
    // overrides a CPPFLAGS or LDFLAGS in the environment, as R's own did.
    // R's own build keeps the absolute values (ctx.subst).
    try ctx.mk_subst.put("CPPFLAGS", "");
    try ctx.mk_subst.put("LDFLAGS", "");
    // Makeconf's LIBS (`R CMD config --ldflags`, which a front end such as
    // rpy2's API mode, littler or RInside links with) keeps only the C
    // library's own -lm -ldl -lrt -lpthread on every channel (b15-wheel
    // W1, F46; decision WD5 a): libR names its own libraries (DT_NEEDED,
    // LC_LOAD_DYLIB) and its rpath finds them, so a front end needs -lR
    // alone, and the standalone tree and the wheel hold the env's
    // libraries under their soname only (no libpcre2-8.so for
    // -lpcre2-8). R's configure strips the static ones on darwin for the
    // same reason (configure.ac: "not part of a binary distribution").
    // R's own link keeps the S-table's LIBS (ctx.subst).
    try ctx.mk_subst.put("LIBS_PKGS", try makeconfLibs(b.allocator, try substKey(&ctx, "LIBS_PKGS")));
    // Makeconf's BLAS_LIBS `-lRblas` and LAPACK_LIBS `-lRlapack` from the
    // S-table: libRblas is the dispatcher in every tree (b16 T7), so a
    // package links the same two names whichever BLAS serves at run time.
    try applyVariantConfig(&ctx, io);
    try setNlsInclude(&ctx, io);
    // FC is the toolchain's Fortran front, rzig's zig-fc (feat-no-host-
    // paths F3c, zigbuild/tools/rzig/fortran.zig), as CC and CXX are its
    // zig-cc and zig-cxx: it runs the flang rzig finds (the toolchain's
    // flang/, the environment's bin, PATH), on macOS with the floor
    // packages' Fortran objects get (floors.zig, as fortranOne's; FC
    // carried it before), and links a USE_FC_TO_LINK package
    // (SHLIB_FCLD = $(FC)) through zig with the static runtime, which
    // flang's own driver cannot find. Makeconf only: R's own build runs
    // flang itself (fortranOne).
    try ctx.mk_subst.put("FC", "$(R_HOME)/bin/toolchain/zig-fc");

    // ------------------------------------------------------------------
    // Generated headers (what config.status + src/include/Makefile make)
    // ------------------------------------------------------------------
    const geninc = b.addWriteFiles();
    {
        // The vendored config.h, with its two compiler lines (CC_VER and
        // FC_VER, placeholders there) naming this build's (setDefine).
        const raw = try std.Io.Dir.cwd().readFileAlloc(io, rootPath(b, b.fmt("{s}/config.h", .{config_dir})), b.allocator, .limited(4 * 1024 * 1024));
        _ = geninc.add("config.h", try setDefine(b, try setDefine(b, try tcltkConfigH(&ctx, raw), "CC_VER", ctx.cc_ver), "FC_VER", ctx.fc_ver));
    }
    _ = geninc.addCopyFile(b.path(b.fmt("{s}/Rconfig.h", .{config_dir})), "Rconfig.h");
    _ = geninc.add("Rversion.h", try genRversionH(&ctx, io));
    _ = geninc.add("Rmath.h", try substFile(&ctx, io, "src/include/Rmath.h0.in"));
    ctx.geninc = geninc.getDirectory();

    // ------------------------------------------------------------------
    // Fortran objects (flang Run steps; zig has no Fortran frontend)
    // ------------------------------------------------------------------
    const appl_f = fortranGroup(&ctx, "src/appl", &rspec.appl_f, &.{});
    const xxxpr = fortranGroup(&ctx, "src/main", &.{"xxxpr.f"}, &.{});
    const stats_f = fortranGroup(&ctx, "src/library/stats/src", &rspec.stats_f, &.{});

    // ------------------------------------------------------------------
    // libRblas.so: the BLAS dispatcher (b16 T7, rblasDispatcher), which
    // serves each BLAS name from the provider R_ZIG_BLAS names or from
    // libRblas-ref.so, R's reference BLAS beside it. libRlapack.so: R's
    // LAPACK, linked to libRblas. Each exports its list only (b16 T3,
    // exportList).
    // ------------------------------------------------------------------
    const blas_fixed = fortranGroup(&ctx, "src/extra/blas", &rspec.blas_f, &.{});
    const blas_free = fortranGroup(&ctx, "src/extra/blas", &rspec.blas_f90, &.{});

    // libRlapack's f90 files have real module dependencies:
    // la_constants then la_xisnan must be compiled before their users
    // (-I their .mod dirs).
    var lapack_objs = std.ArrayList(std.Build.LazyPath).empty;
    var lapack_mods = std.ArrayList(std.Build.LazyPath).empty;
    for (rspec.rlapack_f90_ordered) |f| {
        const r = fortranOne(&ctx, "src/modules/lapack", f, lapack_mods.items);
        try lapack_objs.append(arena, r.obj);
        try lapack_mods.append(arena, r.mods);
    }
    for (rspec.rlapack_f) |f| {
        const r = fortranOne(&ctx, "src/modules/lapack", f, lapack_mods.items);
        try lapack_objs.append(arena, r.obj);
    }

    const ref_mod = newCMod(&ctx);
    for (blas_fixed) |o| ref_mod.addObjectFile(o);
    for (blas_free) |o| ref_mod.addObjectFile(o);
    linkFortranRt(&ctx, ref_mod);
    ctx.relRPaths(ref_mod, .rlib);
    const rblas_ref = addSharedLib(&ctx, "Rblas-ref", ref_mod);
    const rblas_ref_bin = try exportList(&ctx, rblas_ref, "Rblas-ref.dll", &rblasNames(false));

    const dispatcher = try rblasDispatcher(&ctx, io);
    ctx.rblas = dispatcher.lib;

    const rlapack_mod = newCMod(&ctx);
    for (lapack_objs.items) |o| rlapack_mod.addObjectFile(o);
    ctx.linkSibling(rlapack_mod, ctx.rblas.?);
    linkFortranRt(&ctx, rlapack_mod);
    ctx.relRPaths(rlapack_mod, .rlib);
    ctx.rlapack = addSharedLib(&ctx, "Rlapack", rlapack_mod);
    const rlapack_bin = try exportList(&ctx, ctx.rlapack.?, "Rlapack.dll", &rspec.rlapack_names);
    ctx.rlapack.?.step.dependOn(lapackNamesCheck(&ctx));

    // ------------------------------------------------------------------
    // libR.so — src/main + appl/nmath/tre/tzone/xdr/unix, all one link
    // (make links the constituent .o files directly, never archives, so
    // every symbol stays exported for packages to resolve against)
    // ------------------------------------------------------------------
    const libR_mod = newCMod(&ctx);
    libR_mod.addIncludePath(ctx.geninc);
    libR_mod.addIncludePath(ctx.path("src/include"));
    addCGroup(&ctx, libR_mod, "src/main", &rspec.main_c, .{
        .openmp = true,
        .extra = &.{ "-I%S/src/extra", "-I%S/src/extra/xdr", "-I%S/src/nmath" },
    });
    addCGroup(&ctx, libR_mod, "src/appl", &rspec.appl_c, .{ .openmp = true });
    addCGroup(&ctx, libR_mod, "src/nmath", &rspec.nmath_c, .{ .openmp = true });
    addCGroup(&ctx, libR_mod, "src/extra/tre", &rspec.tre_c, .{
        .visibility = true,
        .openmp = true,
        .extra = &.{"-I%S/src/extra"},
    });
    addCGroup(&ctx, libR_mod, "src/extra/tzone", &rspec.tzone_c, .{
        .visibility = true,
        .extra = &.{ "-I%S/src/extra/tzone", "-I%S/src/main" },
    });
    addCGroup(&ctx, libR_mod, "src/extra/xdr", &rspec.xdr_c, .{
        .visibility = true,
        .openmp = true,
        .extra = &.{"-I%S/src/extra/xdr"},
    });
    addCGroup(&ctx, libR_mod, "src/unix", &rspec.unix_c, .{ .openmp = true });
    for (appl_f) |o| libR_mod.addObjectFile(o);
    for (xxxpr) |o| libR_mod.addObjectFile(o);
    ctx.linkBlas(libR_mod);
    linkFortranRt(&ctx, libR_mod);
    linkCoreLibs(&ctx, libR_mod);
    linkCxxRuntime(&ctx, libR_mod);
    ctx.relRPaths(libR_mod, .rlib);
    ctx.libR = addSharedLib(&ctx, "R", libR_mod);
    // libR exports R's own API only (wave 17, decision A): the static
    // libraries of LIBS (zlib, bzip2, xz, zstd, libdeflate, PCRE2,
    // iconv, ICU) and zig's libc++ stay private, as CRAN's Windows R.dll
    // exports only R's own objects' names (src/gnuwin32/Makefile's R.def).
    // A base package that calls one of them links it itself (utils:
    // -llzma, as its Makefile.win does; grDevices: -lz).
    try hideZigLibs(&ctx, io, ctx.libR, ctx.subst.get("LIBS").?);
    // libRblas-ref needs libR (xerbla_): the dispatcher loads it
    // RTLD_LOCAL, and a program that loaded libR RTLD_LOCAL itself
    // (Python's ctypes, rpy2's ABI mode) has no libR in the global scope
    // (b16 review1 finding 1; scripts/embed-test.py). Windows'
    // Rblas-ref.dll imports R.dll by name already.
    ctx.linkSibling(ref_mod, ctx.libR);

    // ------------------------------------------------------------------
    // Executables: bin/exec/R (Rmain.c) and bin/Rscript
    // ------------------------------------------------------------------
    const rbin_mod = newCMod(&ctx);
    rbin_mod.addIncludePath(ctx.geninc);
    rbin_mod.addIncludePath(ctx.path("src/include"));
    addCGroup(&ctx, rbin_mod, "src/main", &.{"Rmain.c"}, .{ .openmp = true });
    ctx.linkSibling(rbin_mod, ctx.libR);
    ctx.linkBlas(rbin_mod);
    linkOmp(&ctx, rbin_mod);
    ctx.relRPaths(rbin_mod, .exec);
    ctx.addSdkPaths(rbin_mod); // last: see addSdkPaths
    const rbin = b.addExecutable(.{ .name = "R.bin", .root_module = rbin_mod });
    rbin.rdynamic = true; // MAIN_LDFLAGS = -Wl,--export-dynamic
    rbin.each_lib_rpath = false; // see addSharedLib
    macHeaderpad(&ctx, rbin);
    macBindCheck(&ctx, rbin);

    // ------------------------------------------------------------------
    // Loadable modules: modules/lapack.so, modules/internet.so
    // ------------------------------------------------------------------
    const lapmod = newCMod(&ctx);
    lapmod.addIncludePath(ctx.geninc);
    lapmod.addIncludePath(ctx.path("src/include"));
    addCGroup(&ctx, lapmod, "src/modules/lapack", &.{"Lapack.c"}, .{ .openmp = true });
    addCGroup(&ctx, lapmod, "src/main", &.{"flexiblas.c"}, .{ .openmp = true });
    ctx.linkSibling(lapmod, ctx.rlapack.?);
    ctx.linkSibling(lapmod, ctx.rblas.?);
    ctx.linkSibling(lapmod, ctx.libR);
    linkFortranRt(&ctx, lapmod);
    linkOmp(&ctx, lapmod);
    ctx.relRPaths(lapmod, .modules);
    const mod_lapack = addSharedLib(&ctx, "mod_lapack", lapmod);

    const inetmod = newCMod(&ctx);
    inetmod.addIncludePath(ctx.geninc);
    inetmod.addIncludePath(ctx.path("src/include"));
    addCGroup(&ctx, inetmod, "src/modules/internet", &rspec.internet_c, .{ .openmp = true, .visibility = true });
    ctx.linkSibling(inetmod, ctx.libR);
    // CURL_LIBS: -lcurl, or zig-libs' libcurl.a and its closure
    applyLinkFlags(&ctx, inetmod, ctx.subst.get("CURL_LIBS").?);
    ctx.relRPaths(inetmod, .modules);
    const mod_internet = addSharedLib(&ctx, "mod_internet", inetmod);
    try hideZigLibs(&ctx, io, mod_internet, ctx.subst.get("CURL_LIBS").?);

    // ------------------------------------------------------------------
    // Base-package shared libs (library/<pkg>/libs/<pkg>.so)
    // ------------------------------------------------------------------
    const PkgLib = struct { pkg: []const u8, lib: *std.Build.Step.Compile };
    var pkg_libs = std.ArrayList(PkgLib).empty;

    {
        const m = newPkgMod(&ctx, "src/library/stats/src", &rspec.stats_c, .{
            .visibility = true,
            .openmp = true,
            .extra = &.{"-DHAVE_CONFIG_H"},
        });
        for (stats_f) |o| m.addObjectFile(o);
        ctx.linkSibling(m, ctx.rlapack.?);
        ctx.linkSibling(m, ctx.rblas.?);
        linkFortranRt(&ctx, m);
        linkOmp(&ctx, m);
        try pkg_libs.append(arena, .{ .pkg = "stats", .lib = addSharedLib(&ctx, "pkg_stats", m) });
    }
    {
        const m = newPkgMod(&ctx, "src/library/graphics/src", &rspec.graphics_c, .{
            .visibility = true,
            .extra = &.{ "-DHAVE_CONFIG_H", "-I%S/src/main" },
        });
        try pkg_libs.append(arena, .{ .pkg = "graphics", .lib = addSharedLib(&ctx, "pkg_graphics", m) });
    }
    {
        const m = newPkgMod(&ctx, "src/library/grDevices/src", &rspec.grdevices_shared_c, .{
            .extra = &.{"-DHAVE_CONFIG_H"},
        });
        addCGroup(&ctx, m, "src/library/grDevices/src", &rspec.grdevices_cairo_c, .{
            .extra = &.{"-DHAVE_CONFIG_H"},
        });
        applyLinkFlags(&ctx, m, "-lz");
        const gd = addSharedLib(&ctx, "pkg_grDevices", m);
        try hideZigLibs(&ctx, io, gd, "-lz");
        try pkg_libs.append(arena, .{ .pkg = "grDevices", .lib = gd });
    }
    {
        const m = newPkgMod(&ctx, "src/library/grid/src", &rspec.grid_c, .{ .visibility = true });
        try pkg_libs.append(arena, .{ .pkg = "grid", .lib = addSharedLib(&ctx, "pkg_grid", m) });
    }
    {
        const m = newPkgMod(&ctx, "src/library/methods/src", &rspec.methods_c, .{
            .visibility = true,
            .extra = &.{"-DHAVE_CONFIG_H"},
        });
        try pkg_libs.append(arena, .{ .pkg = "methods", .lib = addSharedLib(&ctx, "pkg_methods", m) });
    }
    {
        const m = newPkgMod(&ctx, "src/library/parallel/src", &rspec.parallel_c, .{
            .visibility = true,
            .extra = &.{"-DHAVE_CONFIG_H"},
        });
        try pkg_libs.append(arena, .{ .pkg = "parallel", .lib = addSharedLib(&ctx, "pkg_parallel", m) });
    }
    {
        const m = newPkgMod(&ctx, "src/library/splines/src", &rspec.splines_c, .{ .visibility = true });
        try pkg_libs.append(arena, .{ .pkg = "splines", .lib = addSharedLib(&ctx, "pkg_splines", m) });
    }
    {
        const m = newPkgMod(&ctx, "src/library/tools/src", &rspec.tools_c, .{
            .visibility = true,
            .extra = &.{ "-DHAVE_CONFIG_H", "-I%S/src/main" },
        });
        try pkg_libs.append(arena, .{ .pkg = "tools", .lib = addSharedLib(&ctx, "pkg_tools", m) });
    }
    {
        const m = newPkgMod(&ctx, "src/library/utils/src", &rspec.utils_c, .{
            .visibility = true,
            .extra = &.{ "-DHAVE_CONFIG_H", "-I%S/src/main" },
        });
        // lzma_crc64 (utils.c's crc64): its own liblzma, as
        // src/library/utils/src/Makefile.win links -llzma; libR no
        // longer exports it (decision A)
        applyLinkFlags(&ctx, m, "-llzma");
        const ut = addSharedLib(&ctx, "pkg_utils", m);
        try hideZigLibs(&ctx, io, ut, "-llzma");
        try pkg_libs.append(arena, .{ .pkg = "utils", .lib = ut });
    }
    if (ctx.feat.tcltk) {
        // tcltk (library/tcltk/libs/tcltk.so): real Tk bindings, only
        // built for full — slim ships a stub .onLoad that errors out and
        // no compiled code at all (see the R-code side in
        // installStaticTree). PKG_CPPFLAGS/PKG_LIBS from
        // src/library/tcltk/src/Makefile.in: `-I../../../include
        // -I$(top_srcdir)/src/include -DHAVE_CONFIG_H @TCLTK_CPPFLAGS@`
        // and `@TCLTK_LIBS@ @LIBM@` — geninc/src/include are the zig
        // equivalent of the first two -I's.
        const m = newCMod(&ctx);
        // library/tcltk/libs/tcltk.so, as newPkgMod's: R_HOME/lib and
        // <prefix>/lib, where vendorSteps puts libtcl and libtk.
        ctx.relRPaths(m, .pkglibs);
        ctx.linkSibling(m, ctx.libR); // as newPkgMod's
        m.addIncludePath(ctx.geninc);
        m.addIncludePath(ctx.path("src/include"));
        var extra = std.ArrayList([]const u8).empty;
        try extra.append(arena, "-DHAVE_CONFIG_H");
        var it = std.mem.tokenizeScalar(u8, ctx.subst.get("TCLTK_CPPFLAGS").?, ' ');
        while (it.next()) |tok| try extra.append(arena, tok);
        addCGroup(&ctx, m, "src/library/tcltk/src", &rspec.tcltk_c, .{ .visibility = true, .extra = extra.items });
        // linux: conda-forge's libtcl8.6.so and libtk8.6.so carry no
        // DT_SONAME, and for such a library lld records in DT_NEEDED the
        // path it was given, which zig makes the env's absolute one. So
        // tcltk.so named the build machine, the vendor walk (by name) never
        // copied the two, and anywhere else library(tcltk)
        // failed in dyn.load. The link takes zig-built stand-ins for the
        // two instead (soStub, used for this link only, never installed):
        // tcltk.so then needs them by name, through its relative rpath in
        // <prefix>/lib, where vendorSteps copies the env's, and its
        // Tcl and Tk references, left undefined by the link, bind to those
        // at load time. (Until build 15 a patchelf copy of each with its
        // file name as DT_SONAME, b15-rzig RV8. macOS: their install names
        // are @rpath/..., nothing to do.)
        var libs = std.ArrayList(u8).empty;
        var lt = std.mem.tokenizeScalar(u8, ctx.subst.get("TCLTK_LIBS").?, ' ');
        while (lt.next()) |tok| {
            if (ctx.os == .linux and std.mem.eql(u8, tok, "-ltcl8.6")) {
                m.addObjectFile(soStub(&ctx, "tcl8.6", "Tcl_CreateInterp"));
            } else if (ctx.os == .linux and std.mem.eql(u8, tok, "-ltk8.6")) {
                m.addObjectFile(soStub(&ctx, "tk8.6", "Tk_Init"));
            } else if (ctx.os == .linux and std.mem.eql(u8, tok, "-lX11")) {
                // libtk's own dependency (tk's package brings it), which
                // the loader finds through libtk: tcltk.so needs no
                // libX11.so of its own at link time. With zig-libs the
                // env has no X11 development files (conda-forge's cairo
                // brought them before wave 17; the conda build, D4).
                continue;
            } else {
                try libs.appendSlice(arena, tok);
                try libs.append(arena, ' ');
            }
        }
        applyLinkFlags(&ctx, m, libs.items);
        applyLinkFlags(&ctx, m, ctx.subst.get("LIBM").?);
        try pkg_libs.append(arena, .{ .pkg = "tcltk", .lib = addSharedLib(&ctx, "pkg_tcltk", m) });
    }

    // grDevices cairo module (library/grDevices/libs/cairo.so): cairoBM.c +
    // rbitmap.o from src/modules/X11 (built there even with --with-x=no).
    // Not built at all without cairo (minimal): devCairo.c, always in
    // grDevices.so, then reports cairo as unavailable instead of trying
    // to load it.
    const mod_cairo: ?*std.Build.Step.Compile = if (ctx.devcairo) blk: {
        const cairo_mod = newCMod(&ctx);
        cairo_mod.addIncludePath(ctx.geninc);
        cairo_mod.addIncludePath(ctx.path("src/include"));
        {
            var flags = std.ArrayList([]const u8).empty;
            try flags.appendSlice(arena, ctx.path_flags);
            try flags.appendSlice(arena, &.{ "-std=gnu23", "-fno-sanitize=undefined", "-O2", "-DHAVE_CONFIG_H" });
            if (ctx.openmp) try flags.append(arena, "-fopenmp");
            // the tree's fontconfig configuration, loaded by the module
            // itself (patch 0020; b15-release R-D63)
            if (shipsFonts(&ctx, io)) try flags.append(arena, "-DR_ZIG_FONTCONFIG");
            // R's generic families in the bundled Liberation fonts
            // (patch 0021; b16 T8)
            if (bundlesFonts(&ctx)) try flags.append(arena, "-DR_ZIG_FONTS");
            var it = std.mem.tokenizeScalar(u8, ctx.subst.get("CAIRO_CPPFLAGS").?, ' ');
            while (it.next()) |tok| try flags.append(arena, tok);
            try flags.append(arena, ctx.absSub("-I{s}/include/libpng16", .{conda}));
            try flags.append(arena, ctx.absSub("-I{s}/src/modules/X11", .{src_abs}));
            try flags.append(arena, ctx.absSub("-I{s}/src/library/grDevices/src/cairo", .{src_abs}));
            try flags.append(arena, ctx.absSub("-I{s}/include", .{conda}));
            cairo_mod.addCSourceFiles(.{
                .root = ctx.path("src/library/grDevices/src/cairo"),
                .files = &.{"cairoBM.c"},
                .flags = flags.items,
            });
            cairo_mod.addCSourceFiles(.{
                .root = ctx.path("src/modules/X11"),
                .files = &.{"rbitmap.c"},
                .flags = flags.items,
            });
        }
        ctx.linkSibling(cairo_mod, ctx.libR);
        ctx.relRPaths(cairo_mod, .pkglibs);
        applyLinkFlags(&ctx, cairo_mod, ctx.subst.get("CAIRO_LIBS").?);
        // patches 0020 and 0021 call fontconfig themselves (linux's
        // CAIRO_LIBS names it not, macOS's does)
        if (shipsFonts(&ctx, io) or bundlesFonts(&ctx)) applyLinkFlags(&ctx, cairo_mod, "-lfontconfig");
        // full only: rbitmap.c's HAVE_JPEG/HAVE_TIFF branches (from the
        // per-variant config.h) need libjpeg/libtiff — CAIRO_LIBS doesn't
        // carry them (only -lpng16), BITMAP_LIBS does (slim's BITMAP_LIBS is
        // just -lpng16 too, already covered via CAIRO_LIBS, so apply it only
        // for full to avoid a harmless but pointless double -lpng16 on slim).
        if (ctx.variant == .full) applyLinkFlags(&ctx, cairo_mod, ctx.subst.get("BITMAP_LIBS").?);
        linkOmp(&ctx, cairo_mod);
        const cm = addSharedLib(&ctx, "pkg_cairo", cairo_mod);
        try hideZigLibs(&ctx, io, cm, ctx.subst.get("CAIRO_LIBS").?);
        break :blk cm;
    } else null;

    // ------------------------------------------------------------------
    // Install: binaries into the R_HOME layout
    // ------------------------------------------------------------------
    const lib_dir: std.Build.InstallDir = .{ .custom = "lib/R/lib" };
    const modules_dir: std.Build.InstallDir = .{ .custom = "lib/R/modules" };
    // libR/libRblas/libRlapack use R_DYLIB_EXT (.dylib on macOS, .so on
    // linux); packages and modules (lapack.so/internet.so below) always
    // use SHLIB_EXT, which is ".so" on every platform R supports.
    const libR_name = ctx.absSub("libR{s}", .{ctx.dylib_ext});
    const libRblas_name = ctx.absSub("libRblas{s}", .{ctx.dylib_ext});
    const libRlapack_name = ctx.absSub("libRlapack{s}", .{ctx.dylib_ext});
    b.getInstallStep().dependOn(&b.addInstallFileWithDir(installedBin(ctx.libR), lib_dir, libR_name).step);
    // (macOS: the copies exportList cut to their lists)
    b.getInstallStep().dependOn(&b.addInstallFileWithDir(dispatcher.bin, lib_dir, libRblas_name).step);
    b.getInstallStep().dependOn(&b.addInstallFileWithDir(rblas_ref_bin, lib_dir, ctx.absSub("libRblas-ref{s}", .{ctx.dylib_ext})).step);
    b.getInstallStep().dependOn(&b.addInstallFileWithDir(rlapack_bin, lib_dir, libRlapack_name).step);
    b.getInstallStep().dependOn(&b.addInstallFileWithDir(macShlib(&ctx, mod_lapack, "lapack.so").getEmittedBin(), modules_dir, "lapack.so").step);
    b.getInstallStep().dependOn(&b.addInstallFileWithDir(installedBin(macShlib(&ctx, mod_internet, "internet.so")), modules_dir, "internet.so").step);
    b.getInstallStep().dependOn(&b.addInstallFileWithDir(rbin.getEmittedBin(), .{ .custom = "lib/R/bin/exec" }, "R").step);
    // Rscript: the POSIX sh emulator, not the compiled Rscript, which
    // embeds R_HOME as a build path (F1.4). bin/R likewise is a
    // trampoline into lib/R/bin/R.
    b.getInstallStep().dependOn(&b.addInstallFileWithDir(b.path("zigbuild/launchers/Rscript"), .{ .custom = "lib/R/bin" }, "Rscript").step);
    b.getInstallStep().dependOn(&b.addInstallFileWithDir(b.path("zigbuild/launchers/Rscript"), .{ .custom = "bin" }, "Rscript").step);
    b.getInstallStep().dependOn(&b.addInstallFileWithDir(b.path("zigbuild/launchers/R"), .{ .custom = "bin" }, "R").step);
    // R_HOME/bin/toolchain holds rzig and its link object only
    // (installRzig, from build(); feat-standalone-toolchain B19, B30). GNU
    // make is the build-tools group's, TC/usr/bin/make (B7, B23), and the
    // compile-time OpenMP files are the compilers group's, TC/openmp/
    // (B22): both come from the toolchain tree zigbuild/toolchain/build.zig
    // installs, not from this build. libomp itself stays in the base
    // (B21): libR links it where R has OpenMP, and vendorSteps copies it
    // into <prefix>/lib.
    // The env's runtime data, for a tree that is not the env: the CA
    // bundle (etc/Renviron names it, finalRenviron), fontconfig's
    // configuration, the bundled fonts, and in full Tcl/Tk's script
    // libraries.
    try installEnvRuntime(&ctx, io);
    // ------------------------------------------------------------------
    // Static R_HOME payload: headers, etc/, bin scripts, share/, doc/,
    // and every base package's R code / DESCRIPTION / NAMESPACE / data.
    // ------------------------------------------------------------------
    const libstage = try installStaticTree(&ctx, io);
    for (pkg_libs.items) |pl| {
        _ = libstage.addCopyFile(installedBin(macShlib(&ctx, pl.lib, b.fmt("{s}.so", .{pl.pkg}))), ctx.absSub("{s}/libs/{s}.so", .{ pl.pkg, pl.pkg }));
    }
    if (mod_cairo) |mc| _ = libstage.addCopyFile(installedBin(macShlib(&ctx, mc, "cairo.so")), "grDevices/libs/cairo.so");
    // the tree's records of the zig-libs archives in R's binaries (F8)
    noteLinked(&ctx, ctx.libR, b.fmt("lib/R/lib/{s}", .{libR_name}));
    noteLinked(&ctx, mod_internet, "lib/R/modules/internet.so");
    for (pkg_libs.items) |pl| noteLinked(&ctx, pl.lib, b.fmt("lib/R/library/{s}/libs/{s}.so", .{ pl.pkg, pl.pkg }));
    if (mod_cairo) |mc| noteLinked(&ctx, mc, "lib/R/library/grDevices/libs/cairo.so");
    installLinkedManifest(&ctx);

    // b16 T2: no image is installed or run before rzig has checked it
    if (ctx.macho_bindcheck) |s| {
        b.getInstallStep().dependOn(s);
        libstage.step.dependOn(s);
    }
    // ------------------------------------------------------------------
    // Bootstrap: sequenced R runs (the R-level half make used to drive)
    // ------------------------------------------------------------------
    const final = try bootstrap(&ctx, io, libstage.getDirectory());

    const top = b.step("r", "Build a complete, bootstrapped R in the install prefix");
    top.dependOn(final);
    b.default_step = top;

    try addCheckStep(&ctx, io, top);
}

// ----------------------------------------------------------------------
// Windows (F6): R.dll + Rblas.dll + Rlapack.dll + Rgraphapp.dll +
// Riconv.dll and the console front-ends, no Rgui.exe — see
// FINALIZATION.md F6.0 (scoping decision) and F6.1a (ground-truth file
// lists, extracted from kappa's own already-built gnuwin32 objdir, not
// guessed from Makefiles).
// ----------------------------------------------------------------------

fn buildWindows(ctx: *Ctx, io: std.Io) !void {
    const b = ctx.b;
    const arena = b.allocator;

    // No config.status on Windows — gnuwin32 ships static, ready-made
    // config.h/Rconfig.h (not autoconf templates), so most of unix's
    // loadSubstTable (config.status template-var defaults, AC_SUBST_FILE
    // rules_frag content) doesn't apply here. But the same vendored-
    // subst.txt *mechanism* still does: this config dir's own subst.txt
    // (hand-populated — no config.status to capture it from — with the
    // library lists every Windows-only DLL link below used to hardcode
    // individually) is loaded through the exact same parser unix uses,
    // so every one of those hardcodes becomes a normal
    // `applyLinkFlags(ctx, mod, ctx.subst.get("KEY").?)` call — see
    // .github/devdocs/feat-cross-platform-standardization/PLAN.md
    // Phase 4.
    try loadSubstFile(ctx, io, ctx.config_dir);
    // The variant's switches (ctx.openmp, ctx.devcairo),
    // and the config dir checked against the variant table, as on unix.
    try applyVariantConfig(ctx, io);
    // Only a handful of @VAR@ tokens exist at all (found by grepping the
    // vendored file directly, not assumed): CC_VER/FC_VER/VERSION in
    // config.h, PACKAGE_VERSION/RMATH_HAVE_WORKING_LOG1P in Rmath.h0.in.
    // CC_VER and FC_VER: applyVariantConfig, as on unix.
    try ctx.subst.put("VERSION", r_version);
    try ctx.subst.put("PACKAGE_VERSION", r_version);
    try ctx.subst.put("RMATH_HAVE_WORKING_LOG1P", "# define HAVE_WORKING_LOG1P 1");
    // libgnuintl.h.in's 4 tokens — gnuwin32's own Makefile.win generates
    // libgnuintl.h from this .in via the exact same 4 sed substitutions
    // (src/extra/intl/Makefile.win), not real configure output.
    try ctx.subst.put("HAVE_POSIX_PRINTF", "1");
    try ctx.subst.put("HAVE_ASPRINTF", "0");
    try ctx.subst.put("HAVE_SNPRINTF", "1");
    try ctx.subst.put("HAVE_WPRINTF", "0");

    const geninc = b.addWriteFiles();
    {
        const raw = try std.Io.Dir.cwd().readFileAlloc(io, rootPath(b, b.fmt("{s}/config.h", .{ctx.config_dir})), b.allocator, .limited(4 * 1024 * 1024));
        _ = geninc.add("config.h", try substitute(ctx, try tcltkConfigH(ctx, raw)));
    }
    _ = geninc.addCopyFile(b.path(b.fmt("{s}/Rconfig.h", .{ctx.config_dir})), "Rconfig.h");
    _ = geninc.add("Rversion.h", try genRversionH(ctx, io));
    _ = geninc.add("Rmath.h", try substFile(ctx, io, "src/include/Rmath.h0.in"));
    // intl's own Makefile.win does `cp libgnuintl.h libintl.h` — client code
    // (win-nls.h etc.) includes <libintl.h>, not <libgnuintl.h>. Without our
    // own copy on the include path, conda-forge's REAL gettext package
    // (Library/include/libintl.h, a completely different implementation)
    // gets picked up instead for angle-bracket includes, silently
    // redefining fprintf/vfprintf/setlocale to libintl_* names that our own
    // compiled intl sources (built against R's config.h, HAVE_POSIX_PRINTF=1)
    // never define — found via real undefined-symbol link errors.
    const libgnuintl_h = try substFile(ctx, io, "src/extra/intl/libgnuintl.h.in");
    _ = geninc.add("libgnuintl.h", libgnuintl_h);
    _ = geninc.add("libintl.h", libgnuintl_h);
    ctx.geninc = geninc.getDirectory();

    // ------------------------------------------------------------------
    // Fortran: R's reference BLAS (Rblas-ref.dll, which the dispatcher
    // Rblas.dll loads) and LAPACK (dlapack.f is one
    // aggregated file, unlike unix's per-routine split; the
    // la_constants->la_xisnan module chain is the one place Windows'
    // LAPACK layout still matches unix's shape).
    // ------------------------------------------------------------------
    const blas_f = fortranGroup(ctx, "src/extra/blas", &rspec.blas_f, &.{});
    const blas_f90 = fortranGroup(ctx, "src/extra/blas", &rspec.blas_f90, &.{});

    var lapack_mods = std.ArrayList(std.Build.LazyPath).empty;
    var lapack_objs = std.ArrayList(std.Build.LazyPath).empty;
    for (rspec.win_lapack_f90_ordered) |f| {
        const r = fortranOne(ctx, "src/modules/lapack", f, lapack_mods.items);
        try lapack_objs.append(arena, r.obj);
        try lapack_mods.append(arena, r.mods);
    }
    for (rspec.win_lapack_f) |f| {
        const r = fortranOne(ctx, "src/modules/lapack", f, lapack_mods.items);
        try lapack_objs.append(arena, r.obj);
    }
    const r_appl_f = fortranGroup(ctx, "src/appl", &rspec.appl_f, &.{});
    const r_xxxpr_f = fortranGroup(ctx, "src/main", &.{"xxxpr.f"}, &.{});

    // ------------------------------------------------------------------
    // R.dll's core object set: reused unix groups (main/appl/nmath/xdr/
    // tzone/tre — identical sources, just compiled for the MinGW target)
    // plus the Windows-only groups (F6.0: required, not prunable —
    // gnuwin32 built R.dll as one monolithic library with the console/
    // GUI plumbing and NLS baked in as required compile units).
    // ------------------------------------------------------------------
    const r_core_mod = newCMod(ctx);
    r_core_mod.addIncludePath(ctx.geninc);
    r_core_mod.addIncludePath(ctx.path("src/include"));
    // src/gnuwin32/fixed/h/ also ships psignal.h and trioremap.h — plain,
    // static headers (unlike config.h/Rconfig.h there, which are handled via
    // ctx.geninc's substituted copies instead) that R's own main/*.c sources
    // include unconditionally on Windows. Found via real compile errors
    // ('psignal.h' / 'trioremap.h' file not found).
    r_core_mod.addIncludePath(ctx.path("src/gnuwin32/fixed/h"));
    const dll_build = "-DR_DLL_BUILD";
    // OpenMP (ctx.openmp, slim and full) on the groups unix compiles with
    // it: main, appl, nmath, tre, xdr, and gnuwin32 in unix's place.
    addCGroup(ctx, r_core_mod, "src/main", &rspec.main_c, .{
        .openmp = true,
        // -I%S/src/gnuwin32: builtin.c/printutils.c (`rgui_UTF8.h`),
        // edit.c (`run.h`), platform.c/sysutils.c (`dos_wglob.h`) all pull
        // headers straight from gnuwin32's own dir (found via real compile
        // errors — file not found).
        //
        // -DR_ARCH (archDefine: "x64" on x86_64, "" on aarch64, as
        // gnuwin32's arch_DEFS): platform.c's do_Platform() populates R-level
        // `.Platform$r_arch` from this same macro (`#ifdef R_ARCH
        // SET_VECTOR_ELT(value, 7, mkString(R_ARCH))`) — without it,
        // `.Platform$r_arch` is empty, so `library.dynam()`'s own R-level
        // path construction looks for `libs/<pkg>.dll` instead of
        // `libs/x64/<pkg>.dll`, failing with "DLL not found: maybe not
        // installed for this architecture?" even though the compiled DLL
        // is right there in libs/x64/. Same macro as system.c's dirstrip
        // fix, just needed again here since platform.c is a different
        // compile group (found via a real bootstrap failure — the very
        // first R invocation, "tools sysdata", needs `tools:::` namespace
        // access, which triggers `library.dynam("tools", ...)`).
        .extra = &.{ "-I%S/src/extra", "-I%S/src/extra/xdr", "-I%S/src/nmath", "-I%S/src/gnuwin32", ctx.archDefine(), dll_build },
    });
    // mkdtemp.c: Windows-only POSIX mkdtemp() substitute, not part of
    // unix's main_c list (found via a real undefined-symbol link error).
    addCGroup(ctx, r_core_mod, "src/main", &rspec.win_mkdtemp_c, .{
        .extra = &.{ "-I%S/src/extra", "-I%S/src/extra/xdr", "-I%S/src/nmath", "-I%S/src/gnuwin32", dll_build },
    });
    addCGroup(ctx, r_core_mod, "src/appl", &rspec.appl_c, .{ .openmp = true, .extra = &.{dll_build} });
    addCGroup(ctx, r_core_mod, "src/nmath", &rspec.nmath_c, .{ .openmp = true, .extra = &.{dll_build} });
    addCGroup(ctx, r_core_mod, "src/extra/tre", &rspec.tre_c, .{
        .openmp = true,
        .extra = &.{ "-I%S/src/extra", dll_build },
    });
    addCGroup(ctx, r_core_mod, "src/extra/tzone", &rspec.tzone_c, .{
        .extra = &.{ "-I%S/src/extra/tzone", "-I%S/src/main", dll_build },
    });
    // registryTZ.c: Windows-only registry-based TZ lookup, added on top of
    // unix's tzone_c list (real Makefile.win: `CSOURCES = localtime.c
    // registryTZ.c strftime.c`); getTZinfo was undefined without it (real
    // link error).
    addCGroup(ctx, r_core_mod, "src/extra/tzone", &rspec.win_tzone_c, .{
        .extra = &.{ "-I%S/src/extra/tzone", "-I%S/src/main", dll_build },
    });
    addCGroup(ctx, r_core_mod, "src/extra/xdr", &rspec.xdr_c, .{
        .openmp = true,
        .extra = &.{ "-I%S/src/extra/xdr", dll_build },
    });
    addCGroup(ctx, r_core_mod, "src/gnuwin32", &rspec.win_gnuwin32_c, .{
        .openmp = true,
        // gnuwin32's own Makefile carries `extra-CPPFLAGS = -I../library/
        // grDevices/src` specifically for extra.c's `devWindows.h` include
        // (found via a real compile error).
        //
        // -DR_ARCH (archDefine): system.c's cmdlineoptions() computes R_HOME by
        // taking Rterm.exe's own module path (GetModuleFileName) and
        // stripping `dirstrip` trailing path components — `dirstrip = 2`
        // by default, `+1` only `if (strlen(R_ARCH) > 0)`. Real gnuwin32
        // installs front-ends at <RHOME>/bin/<R_ARCH>/*.exe (3 levels:
        // exe/x64/bin) and gets R_ARCH="/x64" injected externally at build
        // time for exactly this; we install at bin/x64/ too (matching
        // smoke-test.sh's existing lookup) but never defined R_ARCH, so
        // dirstrip stayed at 2 — one level short — computing R_HOME as
        // ".../bin" instead of the real R_HOME, and every subsequent
        // R_Home-relative lookup (starting with R_OpenLibraryFile("base"))
        // silently pointed one directory too high. Found via a real
        // bootstrap failure ("unable to open the base package") traced all
        // the way through main.c's R_OpenLibraryFile down to this exact
        // strip-count computation in system.c. On aarch64 R_ARCH is "" and
        // the front-ends are in bin/ (2 levels), as in CRAN's aarch64 R.
        // -DloadRconsole=Rwin_loadRconsole: preferences.c's internal
        // `int loadRconsole(Gui, const char *)` (GUI-preferences loading,
        // called from rui.c/extra.c) collides by NAME ONLY with utils.dll's
        // own, unrelated, intentionally-exported `SEXP loadRconsole(SEXP)`
        // (utils/src/stubs.c, a .Call entry point) — two coincidentally
        // same-named, unrelated functions, one per DLL, that a real
        // gnuwin32 build never conflates since each DLL only exports what
        // its own hand-curated `Rdll.hide` list allows (which we don't
        // replicate). Since utils.dll links against R.dll (needed for its
        // OTHER R API calls), zig/lld-link's default "export everything
        // public" DLL policy surfaces the clash as a real duplicate-symbol
        // link error. A blanket textual rename via -D (applied to this
        // whole compile group; harmless for the 16 other files that never
        // reference the identifier at all) sidesteps it without patching
        // R's own source. Found via a real link error compiling utils.dll.
        .extra = &.{ "-I%S/src/gnuwin32", "-I%S/src/extra", "-I%S/src/library/grDevices/src", ctx.archDefine(), "-DloadRconsole=Rwin_loadRconsole", dll_build },
    });
    // src/gnuwin32/getline/*.c (gl.a in the real build) — console.c calls
    // wgl_hist_next/prev/histadd from wc_history.c (found via a real
    // undefined-symbol link error).
    addCGroup(ctx, r_core_mod, "src/gnuwin32/getline", &rspec.win_getline_c, .{
        .extra = &.{ "-DWin32", dll_build },
    });
    addCGroup(ctx, r_core_mod, "src/extra/intl", &rspec.win_intl_c, .{
        .extra = &.{ "-DIN_LIBINTL", "-DLOCALEDIR=\"\"" },
    });
    addCGroup(ctx, r_core_mod, "src/extra/trio", &rspec.win_trio_c, .{
        .extra = &.{ "-I%S/src/main", "-DTRIO_FEATURE_WIDECHAR=1" },
    });
    for (r_appl_f) |o| r_core_mod.addObjectFile(o);
    for (r_xxxpr_f) |o| r_core_mod.addObjectFile(o);

    // Break the R.dll<->Rblas-ref.dll/Rgraphapp.dll mutual dependency the way
    // gnuwin32's own make build does — a `.dll.a` import stub generated
    // *before* R.dll itself is linked. Unlike gnuwin32 (which derives the
    // stub from R.dll's real, fully-compiled objects), ours is a small,
    // hand-written, independent stub: zig's COFF backend can't merge many
    // objects into one the way `nm $(LIBOBJECTS)` needs (`error: coff
    // does not support linking multiple objects into one`, found from a
    // real build attempt), so compiling R's actual ~150 source files just
    // to extract a symbol list isn't viable. Instead: the exact symbol
    // set was read directly off kappa's own working reference DLLs via
    // `objdump -p` (not guessed) — Rblas.dll (now Rblas-ref.dll, b16 T7) imports only `fprintf`/
    // `vfprintf`/`xerbla_` from R.dll; Rgraphapp.dll imports
    // R_ContinueUnwind/R_MakeUnwindCont/R_NilValue/R_ShowMessage/
    // R_UnwindProtect/Rf_mbrtowc/Rf_protect/Rf_strchr/Rf_unprotect/
    // Rf_utf8towcs/libintl_dgettext/libintl_gettext/localeCP. The stub's
    // bodies are never actually executed: Windows' loader binds against
    // whatever DLL genuinely exports each name at load time (the real
    // R.dll, built last, below) — this stub only needs to exist long
    // enough to satisfy the *linker* when Rblas-ref.dll/Rgraphapp.dll are
    // built, matching name-for-name, not by real implementation.
    const r_stub_mod = newCMod(ctx);
    const stub_wf = b.addWriteFiles();
    const stub_c = stub_wf.add("r_stub.c",
        \\typedef struct SEXPREC *SEXP;
        \\int fprintf(void *stream, const char *fmt, ...) { return 0; }
        \\int vfprintf(void *stream, const char *fmt, void *ap) { return 0; }
        \\void xerbla_(const char *srname, int *info) {}
        \\void *R_ContinueUnwind(void *cont) { return 0; }
        \\void *R_MakeUnwindCont(void) { return 0; }
        \\SEXP R_NilValue;
        \\void R_ShowMessage(const char *s) {}
        \\void *R_UnwindProtect(void *fun, void *data, void *cleanfun, void *cleandata, void *cont) { return 0; }
        \\unsigned long Rf_mbrtowc(void *wc, const char *s, unsigned long n, void *ps) { return 0; }
        \\SEXP Rf_protect(SEXP x) { return x; }
        \\char *Rf_strchr(const char *s, int c) { return 0; }
        \\void Rf_unprotect(int n) {}
        \\unsigned long Rf_utf8towcs(void *wc, const char *s, unsigned long n) { return 0; }
        \\char *libintl_dgettext(const char *domainname, const char *msgid) { return (char *)msgid; }
        \\char *libintl_gettext(const char *msgid) { return (char *)msgid; }
        \\unsigned int localeCP(void) { return 0; }
        \\
    );
    r_stub_mod.addCSourceFile(.{ .file = stub_c, .flags = &.{"-std=gnu23"} });
    const r_stub_obj = b.addObject(.{ .name = "R_stub", .root_module = r_stub_mod });
    const r_stub = winMakeImportStub(ctx, r_stub_obj.getEmittedBin(), "R.dll", "R_stub_lib");

    // ------------------------------------------------------------------
    // Rblas-ref.dll, R's reference BLAS — links against the R.dll stub for
    // `xerbla_`/fprintf/vfprintf. unix/macOS never need this because
    // ELF/Mach-O tolerate the symbol staying unresolved until runtime,
    // when libR is already loaded; PE/COFF does not. Rblas.dll, the
    // dispatcher (b16 T7), loads it by its path and imports nothing of
    // R.dll, so it has no stub.
    // ------------------------------------------------------------------
    const ref_mod = newCMod(ctx);
    for (blas_f) |o| ref_mod.addObjectFile(o);
    for (blas_f90) |o| ref_mod.addObjectFile(o);
    ref_mod.addObjectFile(r_stub);
    linkFortranRt(ctx, ref_mod);
    const rblas_ref = addSharedLib(ctx, "Rblas-ref", ref_mod);
    _ = try exportList(ctx, rblas_ref, "Rblas-ref.dll", &rblasNames(false));
    const rblas = (try rblasDispatcher(ctx, io)).lib;

    // ------------------------------------------------------------------
    // Rlapack.dll — one-directional (needs R.dll + Rblas.dll, but R.dll
    // does not link Rlapack back), so it also needs the stub (for the
    // same fprintf/vfprintf/xerbla_ trio, transitively via R.dll's ABI).
    // ------------------------------------------------------------------
    const rlapack_mod = newCMod(ctx);
    for (lapack_objs.items) |o| rlapack_mod.addObjectFile(o);
    rlapack_mod.addObjectFile(r_stub);
    rlapack_mod.linkLibrary(rblas);
    linkFortranRt(ctx, rlapack_mod);
    const rlapack = addSharedLib(ctx, "Rlapack", rlapack_mod);
    _ = try exportList(ctx, rlapack, "Rlapack.dll", &rspec.rlapack_names);
    rlapack.step.dependOn(lapackNamesCheck(ctx));

    // ------------------------------------------------------------------
    // Rgraphapp.dll — full Win32 GUI-widget toolkit, required link-time
    // dependency of R.dll (F6.0), not exercised at runtime by Rscript.exe.
    // Also needs the R.dll stub (mutual dependency, same as Rblas-ref.dll).
    // ------------------------------------------------------------------
    const graphapp_mod = newCMod(ctx);
    // graphapp's own internal.h must resolve before R's src/include/
    // internal.h (a same-named but unrelated file). Module-level
    // addIncludePath entries precede per-source-file "extra" cflags in the
    // actual compile invocation, so reordering only within addCGroup's
    // `extra` list (tried first) had no effect — graphapp's own dir has to
    // be added as a module include path here, before src/include, to
    // actually win the search order. Found via a real build error: gif.c's
    // `#include <internal.h>` was silently resolving to the wrong file.
    graphapp_mod.addIncludePath(ctx.path("src/extra/graphapp"));
    graphapp_mod.addIncludePath(ctx.geninc);
    graphapp_mod.addIncludePath(ctx.path("src/include"));
    addCGroup(ctx, graphapp_mod, "src/extra/graphapp", &rspec.win_graphapp_c, .{
        .extra = &.{ "-I%S/src/gnuwin32", "-DGA_DLL_BUILD", "-DENABLE_NLS=1" },
    });
    graphapp_mod.addObjectFile(r_stub);
    // gnuwin32's own Makefile.win link line is just
    // `-lR -lole32 -luuid -lcomctl32 -limm32 -lmsimg32` — it never mentions
    // gdi32/user32/comdlg32 because gcc's `-mwindows` implicitly pulls those
    // in via its default MinGW subsystem spec. zig cc/lld does not replicate
    // that implicit linking, so they must be listed explicitly here (found
    // via real link errors: gdi32 for CreateBitmap/SelectObject/etc.,
    // comdlg32 for the common-dialog APIs in dialogs.c/printer.c/init.c
    // — GetOpenFileNameA, PrintDlgA, FindTextA, GetFileTitleA, ...).
    applyLinkFlags(ctx, graphapp_mod, ctx.subst.get("WIN_RGRAPHAPP_LIBS").?);
    const rgraphapp = addSharedLib(ctx, "Rgraphapp", graphapp_mod);

    // ------------------------------------------------------------------
    // Riconv.dll — R's iconv (independent, no R.dll dependency at all).
    // One R on Windows (wave 18, WIN-1 b): GNU libiconv 1.18, libs-zig-pixi's
    // zig-libiconv (the same build as unix's: 672 names, CP1250-1258,
    // CP932/936/949/950, CP65001, UTF-16*, ...), in place of R's
    // src/extra/win_iconv. R.dll imports the same five names from it as
    // from win_iconv (src/gnuwin32/fixed/h/iconv.h: libiconv_open,
    // libiconv, libiconv_close, libiconvlist; libiconvctl too), so R's
    // C code is unchanged but for patch 0026 (sysutils.c: "utf8"). The
    // DLL is the archive and an -export directive for those names, which
    // also keeps libiconv's other names unexported.
    // ------------------------------------------------------------------
    const iconv_mod = newCMod(ctx);
    const libiconv_a = b.fmt("{s}/lib/libiconv.a", .{winZigLibs(ctx)});
    if (!pathExists(io, libiconv_a)) {
        std.debug.print("error: {s} is missing: Riconv.dll is zig-libiconv's (pixi.toml)\n", .{libiconv_a});
        return error.MissingZigLibs;
    }
    iconv_mod.addObjectFile(.{ .cwd_relative = libiconv_a });
    noteZigArchive(ctx, iconv_mod, libiconv_a);
    iconv_mod.addCSourceFile(.{ .file = b.addWriteFiles().add("riconv_exports.c",
        \\__asm__(".section .drectve,\"yni\"\n\t.ascii \" -export:libiconv_open -export:libiconv -export:libiconv_close -export:libiconvlist -export:libiconvctl -export:_libiconv_version,DATA\"\n\t.text");
        \\
    ), .flags = &.{} });
    const riconv = addSharedLib(ctx, "Riconv", iconv_mod);
    noteLinked(ctx, riconv, b.fmt("Library/lib/R/{s}/Riconv.dll", .{ctx.archSub("bin")}));

    // ------------------------------------------------------------------
    // The real R.dll: r_core_mod's sources, linked for real against
    // Rblas.dll/Rgraphapp.dll/Riconv.dll (R-DLLLIBS from
    // src/gnuwin32/Makefile) — no stub involved here, this is the DLL
    // that actually gets loaded at runtime and genuinely exports every
    // symbol the stub only pretended to.
    // ------------------------------------------------------------------
    const r_final_mod = r_core_mod;
    r_final_mod.linkLibrary(rblas);
    r_final_mod.linkLibrary(rgraphapp);
    r_final_mod.linkLibrary(riconv);
    // gdi32/user32 not in gnuwin32's own R-DLLLIBS either, for the same
    // implicit-gcc-`-mwindows`-linking reason as Rgraphapp.dll above — R.dll's
    // own gnuwin32 sources (console.c, rui.c, run.c, ...) call Win32 GUI APIs
    // directly and need them listed explicitly under zig cc/lld.
    // "libbz2" not "bz2": conda-forge's Windows import lib is named
    // libbz2.lib (matching its unix lib*.a convention) rather than bz2.lib,
    // so zig's dynamic-lookup naming (which tries {name}.lib, not
    // lib{name}.lib) misses it under the plain "bz2" name — found via a real
    // link error.
    // ICU_LIBS (icuin/icuuc/icudt) where the variant has ICU (USE_ICU in
    // the vendored config.h, see its own comment): platform.c/util.c/
    // registryTZ.c's ICU collation code needs them at link time.
    // conda-forge's Windows ICU import libs use ICU4C's short Windows
    // component names (icuin = i18n, not icui18n like unix) with no
    // lib-prefix quirk this time (plain icuin.lib/icuuc.lib/icudt.lib,
    // verified present in the pixi env's Library/lib). LIBDEFLATE_LIBS
    // (-ldeflate) where it has libdeflate (USE_LIBDEFLATE). Both empty for
    // minimal.
    applyLinkFlags(ctx, r_final_mod, ctx.subst.get("WIN_R_DLL_LIBS").?);
    applyLinkFlags(ctx, r_final_mod, ctx.subst.get("ICU_LIBS").?);
    applyLinkFlags(ctx, r_final_mod, ctx.subst.get("LIBDEFLATE_LIBS").?);
    linkFortranRt(ctx, r_final_mod);
    // OpenMP inside R, as on unix (Features.openmp_r; slim and full): the
    // groups above compile with -fopenmp and R.dll links libomp
    // (linkOmp). Upstream's Windows R does not: its config.h leaves
    // HAVE_OPENMP off ("has it, but it is too slow to be usable", said of
    // GCC's libgomp under MinGW-w64; main/Makefile.win's array-CPPFLAGS
    // likewise). r-zig's is LLVM's libomp (llvm-openmp, the zig_* build of
    // the universe channel on win-64 and win-arm64, the release unix uses;
    // the user, 2026-11-14). R's own OpenMP threads (R_num_math_threads)
    // default to 1 on every platform. Packages get OpenMP where Makeconf
    // offers SHLIB_OPENMP_*FLAGS = -fopenmp (the S-table's), and rzig
    // links them against the same libomp: libomp.dll in the base
    // (vendorSteps), omp.h and libomp.lib in the compilers group's
    // TC/openmp/ (zigbuild/toolchain/build.zig). minimal: none of it.
    linkOmp(ctx, r_final_mod);
    const libR = addSharedLib(ctx, "R", r_final_mod);
    // one R on Windows: the archives' names stay out of R.dll's exports
    // (MinGW auto-export), as unix's libR (decision A); their records
    try hideZigLibs(ctx, io, libR, b.fmt("{s} {s} {s}", .{ ctx.subst.get("WIN_R_DLL_LIBS").?, ctx.subst.get("ICU_LIBS").?, ctx.subst.get("LIBDEFLATE_LIBS").? }));
    noteLinked(ctx, libR, b.fmt("Library/lib/R/{s}/R.dll", .{ctx.archSub("bin")}));
    ctx.libR = libR;
    ctx.rblas = rblas;
    ctx.rlapack = rlapack;

    // modules/lapack.dll (the loadable module, unix's mod_lapack
    // equivalent) — just Lapack.c; "flexiblas not supported on Windows"
    // per Makefile.win, so no flexiblas.c counterpart here. Unlike
    // Rblas.dll/Rlapack.dll/Rgraphapp.dll, this is a runtime-loaded module
    // (like a base package), not part of R.dll's own circular link-time
    // dependency — it needs the REAL libR (built above), not the r_stub,
    // for the R API calls (Rf_getAttrib, R_PPStack, R_chk_calloc, ...) its
    // own Lapack.c makes (found via real undefined-symbol link errors; the
    // unix build's mod_lapack already does `linkLibrary(ctx.libR)` for the
    // same reason — this was simply missing here).
    const lapmod = newCMod(ctx);
    lapmod.addIncludePath(ctx.geninc);
    lapmod.addIncludePath(ctx.path("src/include"));
    addCGroup(ctx, lapmod, "src/modules/lapack", &rspec.win_lapack_module_c, .{ .openmp = true });
    lapmod.linkLibrary(rlapack);
    lapmod.linkLibrary(rblas);
    lapmod.linkLibrary(libR);
    linkFortranRt(ctx, lapmod);
    linkOmp(ctx, lapmod);
    const mod_lapack = addSharedLib(ctx, "mod_lapack", lapmod);

    // modules/internet.dll (unix's mod_internet equivalent, same source
    // list — rspec.internet_c) — capabilities()$libcurl/http-ftp were
    // FALSE (this module simply didn't exist on Windows yet, found via a
    // real capabilities() check on kappa, not anticipated in F6.1/F6.2's
    // own spec). Ground truth from src/modules/internet/Makefile.win: same
    // 6 sources as unix, links -lR -lRgraphapp plus -lwininet -lws2_32
    // (gnuwin32's own EXTRA_LIBS) and libcurl itself.
    const inetmod = newCMod(ctx);
    inetmod.addIncludePath(ctx.geninc);
    inetmod.addIncludePath(ctx.path("src/include"));
    // Same psignal.h/trioremap.h need as r_core_mod/rscript_mod/rterm_mod
    // above (Defn.h pulls psignal.h in unconditionally) — found via a real
    // compile error.
    inetmod.addIncludePath(ctx.path("src/gnuwin32/fixed/h"));
    addCGroup(ctx, inetmod, "src/modules/internet", &rspec.internet_c, .{
        .openmp = true,
        // -DHAVE_CURL_CURL_H/-DHAVE_LIBCURL: Makefile.win's own
        // libcurl-CPPFLAGS, gating libcurl.c's real (non-stub) code path.
        .extra = &.{ "-I%S/src/extra/graphapp", "-DHAVE_CURL_CURL_H", "-DHAVE_LIBCURL" },
    });
    inetmod.linkLibrary(libR);
    inetmod.linkLibrary(rgraphapp);
    // "libcurl" not "curl": same lib-prefix naming quirk as libbz2/libpng
    // above (conda-forge's Windows import lib is libcurl.lib).
    applyLinkFlags(ctx, inetmod, ctx.subst.get("WIN_INTERNET_LIBS").?);
    linkOmp(ctx, inetmod);
    const mod_internet = addSharedLib(ctx, "mod_internet", inetmod);
    try hideZigLibs(ctx, io, mod_internet, ctx.subst.get("WIN_INTERNET_LIBS").?);
    noteLinked(ctx, mod_internet, b.fmt("Library/lib/R/{s}/internet.dll", .{ctx.archSub("modules")}));

    // (The package-compilation contract's gcc.exe and g++.exe are rzig,
    // installed from build() by installRzig.)

    // ------------------------------------------------------------------
    // Rscript.exe: the same unix/Rscript.c linux/macOS use, linked
    // against R.dll/Rgraphapp.dll/shlwapi. (F6.0 built it alone; Rterm.exe,
    // R.exe, Rcmd.exe and bin/'s R.exe and Rscript.exe follow below.)
    // ------------------------------------------------------------------
    const rscript_mod = newCMod(ctx);
    rscript_mod.addIncludePath(ctx.geninc);
    rscript_mod.addIncludePath(ctx.path("src/include"));
    // Same psignal.h/trioremap.h need as r_core_mod above (found via a real
    // compile error).
    rscript_mod.addIncludePath(ctx.path("src/gnuwin32/fixed/h"));
    addCGroup(ctx, rscript_mod, "src/unix", &.{"Rscript.c"}, .{
        // On Windows, Rscript.c's own source directly `#include "rterm.c"`
        // (with FOR_Rscript defined) as its Windows entry-point
        // implementation — not an artifact of building Rterm.exe (built
        // separately below), genuinely required for Rscript.exe
        // itself to compile here (found via a real compile error). No
        // -DR_HOME: Rscript.c reads it only outside _WIN32; on Windows it
        // runs the Rterm.exe beside itself (GetModuleFileName), or RHOME's.
        .extra = &.{"-I%S/src/gnuwin32/front-ends"},
    });
    rscript_mod.linkLibrary(libR);
    rscript_mod.linkLibrary(rgraphapp);
    rscript_mod.linkSystemLibrary("shlwapi", .{ .use_pkg_config = .no });
    const rscript = b.addExecutable(.{
        .name = "Rscript",
        .root_module = rscript_mod,
        .win32_manifest = winManifest(ctx, "Rscript64.exe.manifest"),
    });

    // ------------------------------------------------------------------
    // Rterm.exe — NOT a droppable GUI front-end (F6.0's original read on
    // this was wrong): on Windows, Rscript.c's own main() handles only
    // `--version`/`--help` directly — every other invocation constructs
    // `<RHOME>\bin\x64\Rterm.exe` and re-execs it (`Rscript-LIBS`/the
    // `RHOME`-relative `Rterm.exe` path built in Rscript.c, mirroring
    // exactly how unix's Rscript re-execs `bin/R`, which is why unix
    // already builds a full `bin/exec/R` binary alongside it). Without
    // Rterm.exe actually present, every real Rscript.exe invocation beyond
    // --version/--help fails with "unable to open the base package" —
    // found via a real bootstrap failure, traced through Rscript.c's own
    // source (its Windows branch builds `cmd = "<RHOME>\\bin\\x64\\
    // Rterm.exe"` and directly re-execs it). Same gnuwin32 Makefile
    // (front-ends/Makefile) builds it from graphappmain.c (WinMain, calls
    // GA_startgraphapp then AppMain) + rterm.c (defines AppMain — the
    // console-mode R engine loop); R's manifest (winManifest), no icon
    // resource (not needed for our CLI-only build).
    const rterm_mod = newCMod(ctx);
    rterm_mod.addIncludePath(ctx.geninc);
    rterm_mod.addIncludePath(ctx.path("src/include"));
    rterm_mod.addIncludePath(ctx.path("src/gnuwin32/fixed/h"));
    addCGroup(ctx, rterm_mod, "src/gnuwin32/front-ends", &.{ "graphappmain.c", "rterm.c" }, .{
        // -DWin32: R's own legacy macro (distinct from the compiler's
        // built-in _WIN32) gating `R_ext/RStartup.h`'s UImode/RGui/RTerm
        // enum — front-ends/Makefile's own `rterm-CPPFLAGS = -DWin32` does
        // the same (found via a real compile error: unknown type 'UImode').
        .extra = &.{ "-I%S/src/gnuwin32", "-DWin32" },
    });
    rterm_mod.linkLibrary(libR);
    rterm_mod.linkLibrary(rgraphapp);
    rterm_mod.linkSystemLibrary("shlwapi", .{ .use_pkg_config = .no });
    const rterm = b.addExecutable(.{
        .name = "Rterm",
        .root_module = rterm_mod,
        .win32_manifest = winManifest(ctx, "Rterm64.manifest"),
    });
    // Rterm-LINKFLAGS in front-ends/Makefile: a much larger default stack
    // than MinGW's 2MB default, for R's own deep-recursion interpreter loop.
    rterm.stack_size = 0x4000000;

    // ------------------------------------------------------------------
    // R.exe: the "R CMD <subcommand>" dispatcher — genuinely required for
    // `install.packages(type="source")` to work at all, not optional the
    // way Rgui.exe/R.exe's OWN interactive use is (F6.0's original "no
    // R.exe" call only ever checked whether smoke/contract *invoked* it
    // directly, not whether R's own package-installer code shells out to
    // it internally). Found via a real contract-test failure: `utils::
    // install.packages()` hardcodes `cmd0 <- file.path(R.home("bin"), "R")`
    // (src/library/utils/R/packages2.R) unconditionally — both the serial
    // AND the Ncpus>1 parallel-Makefile install paths — so without a real
    // `bin/x64/R.exe`, package installation fails immediately with "No
    // such file or directory", regardless of how the C/C++/Fortran
    // toolchain itself is wired.
    //
    // Rather than reimplement rcmdfn.c's ~15-subcommand CMD dispatch
    // logic (INSTALL/SHLIB/REMOVE/build/check/Rprof/Rdiff/...) from
    // scratch, compile the REAL gnuwin32 sources — R.exe's own real
    // recipe (front-ends/Makefile: `R.exe: R.o ../rhome.o ../shext.o
    // rcico.o rcmdfn.o Renviron.o`), with rcico.o's manifest but not its
    // icon and version resource (cosmetic, same "no icon resource"
    // precedent as Rterm.exe above). Every subcommand rcmdfn.c dispatches
    // to is itself just a templated `Rterm.exe -e tools:::.foo() ...
    // --args ...` string it re-execs (verified by reading rcmdfn.c
    // directly) — the real logic lives in R code this build already has,
    // not in C we'd be duplicating.
    //
    // Rcmd.exe (front-ends/Makefile: `Rcmd.exe: rcmd.o ../rhome.o
    // ../shext.o rcico.o rcmdfn.o Renviron.o`, the exact same recipe with
    // rcmd.c swapped for R.c) shares this whole compile+link shape — its
    // own main() is just `exit(rcmdfn(1, argc, argv))` (rcmd.c, verified
    // directly: no "-h"/"CMD"-token dispatch logic at all, cmdarg is
    // hardcoded to 1, so `Rcmd INSTALL` behaves like `R CMD INSTALL`
    // without needing the literal "CMD" argument). Genuinely required,
    // not just a nicety: many CRAN source packages with compiled code
    // call `system2(file.path(R.home("bin"), "Rcmd.exe"), c("config",
    // ...))` directly to query compiler settings (found via a real
    // `install.packages("pak")` failure — R.exe alone wasn't enough).
    const win_rcmd = winCmdFrontend(ctx, libR, rgraphapp, "R.c", "R");
    const win_rcmd_cmd = winCmdFrontend(ctx, libR, rgraphapp, "rcmd.c", "Rcmd");

    // ------------------------------------------------------------------
    // R_HOME/bin/R.exe and R_HOME/bin/Rscript.exe: CRAN's layout. Packages
    // run R by these paths: Rmpfr's configure `${R_HOME}/bin/R CMD config
    // CC`, rstan's Makevars.win `${R_HOME}/bin/Rscript`, s2's bundled
    // abseil (stress round 1: Rmpfr stopped at "no acceptable C
    // compiler" without them). gnuwin32 builds them as one program,
    // Rfe.exe (front-ends/Makefile: `Rfe.exe: Rfe.o ../rhome.o ../shext.o
    // rcico.o rcmdfn.o Renviron.o`, copied to bin/R.exe and
    // bin/Rscript.exe), which runs bin/x64's R.exe or Rscript.exe, by the
    // name it was started as, with the same arguments. See winRfe. Only
    // with an R_ARCH (x86_64), as front-ends/Makefile's `ifneq
    // "$(R_ARCH)" ""`: on aarch64 R.exe and Rscript.exe themselves are in
    // bin/, CRAN's aarch64 layout.
    const win_rfe: ?*std.Build.Step.Compile = if (ctx.r_arch.len > 0) winRfe(ctx) else null;

    // ------------------------------------------------------------------
    // Install: bin$(R_ARCH), gnuwin32's own arch-specific binary dir
    // convention: bin/x64 on x86_64, bin on aarch64 (ctx.r_arch).
    // "Library/lib/R", not "lib/R" — must match ctx.rhome (NTFS is
    // case-insensitive and collides with Python's "Lib" otherwise), as
    // conda's Windows R layout has it.
    // ------------------------------------------------------------------
    const bin_dir: std.Build.InstallDir = ctx.archDir("bin");
    // modules$(R_ARCH) (modules/x64 on x86_64) — R's module loader is just as
    // R_ARCH-aware as library.dynam() (see the platform.c/.Platform$r_arch
    // fix above); once R_ARCH was actually set correctly, R started
    // looking for "modules/x64/lapack.dll" specifically and failed to find
    // it at the (correctly-built, but wrongly-located) "modules/lapack.dll"
    // — found via a real "LoadLibrary failure: module not found" error for
    // a file that verifiably existed.
    const modules_dir: std.Build.InstallDir = ctx.archDir("modules");
    b.getInstallStep().dependOn(&b.addInstallFileWithDir(libR.getEmittedBin(), bin_dir, "R.dll").step);
    b.getInstallStep().dependOn(&b.addInstallFileWithDir(rblas.getEmittedBin(), bin_dir, "Rblas.dll").step);
    b.getInstallStep().dependOn(&b.addInstallFileWithDir(rblas_ref.getEmittedBin(), bin_dir, "Rblas-ref.dll").step);
    b.getInstallStep().dependOn(&b.addInstallFileWithDir(rlapack.getEmittedBin(), bin_dir, "Rlapack.dll").step);
    b.getInstallStep().dependOn(&b.addInstallFileWithDir(rgraphapp.getEmittedBin(), bin_dir, "Rgraphapp.dll").step);
    b.getInstallStep().dependOn(&b.addInstallFileWithDir(riconv.getEmittedBin(), bin_dir, "Riconv.dll").step);
    b.getInstallStep().dependOn(&b.addInstallFileWithDir(mod_lapack.getEmittedBin(), modules_dir, "lapack.dll").step);
    b.getInstallStep().dependOn(&b.addInstallFileWithDir(mod_internet.getEmittedBin(), modules_dir, "internet.dll").step);
    b.getInstallStep().dependOn(&b.addInstallFileWithDir(rscript.getEmittedBin(), bin_dir, "Rscript.exe").step);
    b.getInstallStep().dependOn(&b.addInstallFileWithDir(rterm.getEmittedBin(), bin_dir, "Rterm.exe").step);
    b.getInstallStep().dependOn(&b.addInstallFileWithDir(win_rcmd.getEmittedBin(), bin_dir, "R.exe").step);
    b.getInstallStep().dependOn(&b.addInstallFileWithDir(win_rcmd_cmd.getEmittedBin(), bin_dir, "Rcmd.exe").step);
    // R_HOME/bin, not bin/x64: Rfe under both names (above), x86_64 only.
    if (win_rfe) |rfe| {
        for ([_][]const u8{ "R.exe", "Rscript.exe" }) |n| {
            b.getInstallStep().dependOn(&b.addInstallFileWithDir(rfe.getEmittedBin(), ctx.rhomeInstallDir("bin"), n).step);
        }
    }
    // No bin/config.sh: rcmdfn.c runs R_HOME/bin/toolchain/rzig.exe for
    // `R CMD config` (patch 0010, feat-config-rzig PLAN.md), with no sh
    // and no make. Packages' configure scripts and CMake call it
    // (`R CMD config CC`); pak's install was the first to need it.
    // etc/Rcmd_environ: rcmdfn.c's own `process_Renviron(RHome/etc/
    // Rcmd_environ)` call (right before dispatching to a subcommand) —
    // sets R_OSTYPE=windows among other defaults (R_SHARE_DIR/R_GZIPCMD/
    // etc), which R CMD's commands read (R CMD config, rzig's config.zig,
    // takes Windows' variables and help text by it). A real, static
    // gnuwin32 file (src/gnuwin32/fixed/etc/Rcmd_environ) already exists
    // for exactly this — same "vendor gnuwin32's own ready-made file"
    // pattern as config.h/Rconsole. RHome/etc/ directly, no bin/x64 arch
    // subdir (rcmdfn.c's literal string-concat: RHome +
    // "/etc/Rcmd_environ"). r-zig's lines follow R's (rcmdEnviron).
    const rcmd_env_wf = b.addWriteFiles();
    const rcmd_env = rcmd_env_wf.add("Rcmd_environ", try rcmdEnviron(ctx, io));
    b.getInstallStep().dependOn(&b.addInstallFileWithDir(rcmd_env, ctx.rhomeInstallDir("etc"), "Rcmd_environ").step);
    // etc/r-zig.cmake: CMake's default toolchain file, as on unix
    // (cmakeToolchain); etc/Rcmd_environ names it.
    const cmake_tc = rcmd_env_wf.add("r-zig.cmake", cmakeToolchain(.windows, ctx.target.result.cpu.arch));
    b.getInstallStep().dependOn(&b.addInstallFileWithDir(cmake_tc, ctx.rhomeInstallDir("etc"), "r-zig.cmake").step);
    // etc/config.site: autoconf's site file, which etc/Rcmd_environ names
    // as CONFIG_SITE (configSite; b17, ND-8).
    const site = rcmd_env_wf.add("config.site", configSite(ctx.target.result.cpu.arch));
    b.getInstallStep().dependOn(&b.addInstallFileWithDir(site, ctx.rhomeInstallDir("etc"), "config.site").step);

    try installWindowsCompilerContract(ctx, io);
    // The env's runtime data, for a tree that is not the env (the
    // bundled fonts, Tcl/Tk with its headers), and etc/Renviron.site (in
    // the conda build: MY_TCLTK, the env's Tcl/Tk).
    try installEnvRuntime(ctx, io);

    // ------------------------------------------------------------------
    // Base-package shared libs (library/<pkg>/libs/x64/<pkg>.dll — R's
    // Windows `library.dynam()` looks in `libs$(R_ARCH)`, an arch-specific
    // `libs/x64/` subdir on x86_64, unlike unix's flat `libs/<pkg>.so`;
    // flat libs/ on aarch64). Bootstrap's per-package
    // `tools:::makeLazyLoading(pkg)`/mklazycomp steps need the compiled
    // library loadable already for any base package that has one — found
    // via a real bootstrap failure ("DLL 'tools' not found") once the
    // R_HOME/backslash fixes let bootstrap actually reach that far.
    // Starting with the packages needed for bootstrap to progress; extend
    // as later steps reveal more (same iterative approach as the rest of
    // this build.zig).
    var win_pkg_libs = std.ArrayList(WinPkgLib).empty;
    // Set inside the grDevices block below; winCairo.dll links against it
    // (gnuwin32's own cairo/Makefile.win: `PKG_LIBS = $(CAIRO_LIBS) -L.. -lgrDevices`).
    var grdevices_lib: ?*std.Build.Step.Compile = null;
    // The bitmap formats winbitmap.c compiles, from the variant table:
    // upstream's grDevices/src/Makefile.win passes all three always
    // (winbitmap-CPPFLAGS); winbitmap.c does not include config.h, so these
    // flags are its only switch, and they follow the same table config.h's
    // HAVE_PNG/HAVE_JPEG/HAVE_TIFF do (checkVariantConfig). For a format
    // that is off, patch 0015 (zigbuild/patches) gives a stub that warns
    // and fails, as unix's rbitmap.c does: devWindows.c and cairoBM.c call
    // all three unconditionally.
    var win_grdevices_extra = std.ArrayList([]const u8).empty;
    try win_grdevices_extra.appendSlice(b.allocator, &.{ "-I%S/src/gnuwin32", "-I%S/src/extra", ctx.archDefine() });
    if (ctx.feat.png) try win_grdevices_extra.append(b.allocator, "-DHAVE_PNG");
    if (ctx.feat.jpeg) try win_grdevices_extra.append(b.allocator, "-DHAVE_JPEG");
    if (ctx.feat.tiff) try win_grdevices_extra.append(b.allocator, "-DHAVE_TIFF");
    // the bundled Liberation fonts for the GDI devices (patch 0021; b16 T8)
    if (bundlesFonts(ctx)) try win_grdevices_extra.append(b.allocator, "-DR_ZIG_FONTS");
    {
        const m = newPkgMod(ctx, "src/library/tools/src", &rspec.tools_c, .{
            .extra = &.{"-I%S/src/main"},
        });
        // newPkgMod links libR off Windows only; PE/COFF needs every
        // base-package DLL to link libR explicitly for its R API calls
        // (same reason mod_lapack needed it — found via a real link
        // error, ~100 undefined Rf_*/R_* symbols).
        m.linkLibrary(libR);
        try win_pkg_libs.append(b.allocator, .{ .pkg = "tools", .lib = addSharedLib(ctx, "pkg_tools", m) });
    }
    {
        // grDevices needs its own DLL earlier than most base packages:
        // `tools:::makeLazyLoading("grDevices")` itself fails without it
        // (found via a real bootstrap failure), unlike e.g. utils/methods/
        // parallel/splines/graphics/stats, whose own mklazycomp steps
        // succeeded fine without their compiled libs existing yet — their
        // compiled code is only actually touched once something really
        // attaches the namespace via library(), not during bootstrap.
        // devWindows.c needs opt.h/console.h/rui.h/graphapp headers
        // (gnuwin32, extra) plus R_ARCH for its own .Platform$r_arch-style
        // path logic; winbitmap.c needs the bitmap format #defines — both
        // straight from grDevices/src/Makefile.win's own per-file
        // CPPFLAGS (the bitmap -D flags: win_grdevices_extra above).
        // Applied to the whole module (including the 12 files shared with
        // unix, grdevices_shared_c) rather than splitting per-file flags
        // further — harmless on files that don't reference them.
        const m = newPkgMod(ctx, "src/library/grDevices/src", &rspec.grdevices_shared_c, .{
            .extra = win_grdevices_extra.items,
        });
        addCGroup(ctx, m, "src/library/grDevices/src", &rspec.win_grdevices_c, .{
            .extra = win_grdevices_extra.items,
        });
        m.linkLibrary(libR);
        m.linkLibrary(rgraphapp);
        // BITMAP_LIBS: grDevices/src/Makefile.win's own PKG_LIBS (-lpng
        // -ltiff -ljpeg -lzstd -lz -lwebp -llzma), per variant: full all,
        // slim libpng only, minimal none (skipping the optional LIBLERC/
        // LIBDEFLATE/LIBSHARPYUV extras unless a real link error needs one).
        // "libpng" not "png": conda-forge's Windows import lib is named
        // libpng.lib, not png.lib (same lib{name}.lib naming quirk as
        // libbz2 earlier — found via a real link error). webp dropped
        // entirely: conda-forge's Windows env doesn't ship it at all here
        // (no webp/libwebp lib file anywhere in Library/lib).
        applyLinkFlags(ctx, m, ctx.subst.get("BITMAP_LIBS").?);
        // zlib on every variant: devPS.c calls compress() for PDF
        // streams, and a PE DLL does not reach zlib through R.dll's imports
        // (minimal's BITMAP_LIBS is empty).
        applyLinkFlags(ctx, m, "-lz");
        // AddFontResourceExW, the bundled fonts (patch 0021)
        if (bundlesFonts(ctx)) m.linkSystemLibrary("gdi32", .{});
        // Named grDevices, not pkg_grDevices as the other package DLLs
        // are: winCairo.dll imports it, and a PE import names the DLL by
        // the file name it was linked as; the loader then matches it
        // against the installed grDevices.dll's name. With the pkg_ name,
        // winCairo.dll never loaded ("unable to load winCairo.dll" from
        // svg(), cairo_pdf() and png(type = "cairo"), while
        // capabilities("cairo") said TRUE); found by verify-tree.sh's DLL
        // closure check (F1.7).
        grdevices_lib = addSharedLib(ctx, "grDevices", m);
        try hideZigLibs(ctx, io, grdevices_lib.?, b.fmt("{s} -lz", .{ctx.subst.get("BITMAP_LIBS").?}));
        noteLinked(ctx, grdevices_lib.?, b.fmt("Library/lib/R/{s}/grDevices.dll", .{ctx.archSub("library/grDevices/libs")}));
        try win_pkg_libs.append(b.allocator, .{ .pkg = "grDevices", .lib = grdevices_lib.? });
    }

    // grDevices/libs/x64/winCairo.dll: a SEPARATE device DLL from
    // grDevices.dll itself (distinct from grDevices' own devWindows.c
    // device) — capabilities()$cairo was FALSE without it (a real gap
    // found via kappa's capabilities() check, not just F6.2's already-
    // documented "still deferred" note). Ground truth from gnuwin32's real
    // src/library/grDevices/src/cairo/Makefile.win: one source (cairoBM.c),
    // linked against grDevices.dll itself (-lgrDevices) plus cairo
    // (CAIRO_LIBS/CAIRO_CPPFLAGS). One cairo device on every OS (wave 18,
    // W18-U1 a): cairoFns.c's pango branch, text through pango and
    // fontconfig as on unix (patch 0025), against libs-zig-pixi's static
    // zig-cairo, zig-pango and their closure (linkWinZigCairo), on both
    // Windows arches. Not built without cairo (minimal, ctx.devcairo
    // false): capabilities("cairo") then reads FALSE, as it stats this file
    // (platform.c), and grDevices' cairo devices say so.
    const win_cairo: ?*std.Build.Step.Compile = if (ctx.devcairo) blk: {
        const m = newCMod(ctx);
        m.addIncludePath(ctx.geninc);
        m.addIncludePath(ctx.path("src/include"));
        var extra = std.ArrayList([]const u8).empty;
        try extra.appendSlice(b.allocator, &.{
            "-I%S/src/library/grDevices/src/cairo",
            "-I%S/src/library/grDevices/src",
            // the bundled Liberation fonts (patch 0021; b16 T8): every
            // variant with cairo bundles them (bundlesFonts)
            "-DR_ZIG_FONTS",
        });
        // the tree's fontconfig configuration, loaded by the module
        // itself (patches 0020, 0025), as unix's cairo.so
        if (shipsFonts(ctx, io)) try extra.append(b.allocator, "-DR_ZIG_FONTCONFIG");
        try linkWinZigCairo(ctx, io, m, &extra);
        addCGroup(ctx, m, "src/library/grDevices/src/cairo", &.{"cairoBM.c"}, .{ .extra = extra.items });
        // cairoBM.c/cairoFns.c call R API + graphics-engine functions
        // (Rf_cons, R_GlobalEnv, GEcurrentDevice, ...) directly, not just
        // through grDevices.dll — gnuwin32's real Makefile.win link line
        // (`-lgrDevices` only) relies on gcc's transitive DLL relinking,
        // which lld-link does not replicate; needs libR explicitly too
        // (found via a real ~80-symbol undefined-symbol link error).
        m.linkLibrary(libR);
        m.linkLibrary(grdevices_lib.?);
        // The DLL exports the four functions devWindows.c looks up
        // (GetProcAddress in Load_Rcairo_Dll) and nothing else: an
        // -export directive turns LLD's MinGW auto-export off, which would
        // otherwise export every global symbol of the archives (cairo,
        // pango, glib, harfbuzz, FreeType, ...: 5543 names; wave 18).
        // zig 0.17 takes no --exclude-libs.
        m.addCSourceFile(.{ .file = b.addWriteFiles().add("wincairo_exports.c",
            \\__asm__(".section .drectve,\"yni\"\n\t.ascii \" -export:in_Cairo -export:in_CairoVersion -export:in_PangoVersion -export:in_CairoFT\"\n\t.text");
            \\
        ), .flags = &.{} });
        const wc = addSharedLib(ctx, "winCairo", m);
        noteLinked(ctx, wc, b.fmt("Library/lib/R/{s}/winCairo.dll", .{ctx.archSub("library/grDevices/libs")}));
        break :blk wc;
    } else null;
    {
        // grDevices' own bootstrap step (`tools:::makeLazyLoading
        // ("grDevices")`) transitively loadNamespace()s utils (a NAMESPACE
        // import) — found via a real bootstrap failure once grDevices'
        // own DLL was in place.
        const m = newPkgMod(ctx, "src/library/utils/src", &rspec.utils_c, .{
            .extra = &.{ "-I%S/src/main", "-I%S/src/gnuwin32", "-I%S/src/extra", "-I%S/src/library/grDevices/src" },
        });
        // windows/*.c (dataentry/dialogs/registry/util/widgets) — a second
        // source group on the same module, per Makefile.win's SOURCES_C.
        addCGroup(ctx, m, "src/library/utils/src/windows", &rspec.win_utils_windows_c, .{
            .extra = &.{ "-DNDEBUG", "-I%S/src/main", "-I%S/src/gnuwin32", "-I%S/src/extra", "-I%S/src/library/grDevices/src" },
        });
        m.linkLibrary(libR);
        m.linkLibrary(rgraphapp);
        m.linkSystemLibrary("version", .{ .use_pkg_config = .no });
        applyLinkFlags(ctx, m, "-llzma");
        const ul = addSharedLib(ctx, "pkg_utils", m);
        try hideZigLibs(ctx, io, ul, "-llzma");
        noteLinked(ctx, ul, b.fmt("Library/lib/R/{s}/utils.dll", .{ctx.archSub("library/utils/libs")}));
        try win_pkg_libs.append(b.allocator, .{ .pkg = "utils", .lib = ul });
    }
    {
        // stats' bootstrap step namespace-imports graphics — found via a
        // real bootstrap failure. Windows source list is identical to
        // unix's graphics_c (graphics/src/Makefile.win's own SOURCES_C).
        const m = newPkgMod(ctx, "src/library/graphics/src", &rspec.graphics_c, .{
            .extra = &.{"-I%S/src/main"},
        });
        m.linkLibrary(libR);
        try win_pkg_libs.append(b.allocator, .{ .pkg = "graphics", .lib = addSharedLib(ctx, "pkg_graphics", m) });
    }
    {
        // datasets' bootstrap step namespace-imports stats — found via a
        // real bootstrap failure. Windows source list is identical to
        // unix's stats_c/stats_f (stats/src/Makefile.win's own SOURCES_C/
        // SOURCES_F); needs LAPACK_LIBS/BLAS_LIBS/FLIBS, same as Rblas.dll/
        // Rlapack.dll themselves.
        // OpenMP as unix's stats (distance.c), ctx.openmp.
        const stats_f_win = fortranGroup(ctx, "src/library/stats/src", &rspec.stats_f, &.{});
        const m = newPkgMod(ctx, "src/library/stats/src", &rspec.stats_c, .{ .openmp = true });
        for (stats_f_win) |o| m.addObjectFile(o);
        m.linkLibrary(libR);
        m.linkLibrary(rlapack);
        m.linkLibrary(rblas);
        linkFortranRt(ctx, m);
        linkOmp(ctx, m);
        try win_pkg_libs.append(b.allocator, .{ .pkg = "stats", .lib = addSharedLib(ctx, "pkg_stats", m) });
    }
    {
        // methods RfilesLazy needs its own DLL — same source list as unix
        // (methods/src/Makefile.win's own SOURCES_C).
        const m = newPkgMod(ctx, "src/library/methods/src", &rspec.methods_c, .{});
        m.linkLibrary(libR);
        try win_pkg_libs.append(b.allocator, .{ .pkg = "methods", .lib = addSharedLib(ctx, "pkg_methods", m) });
    }
    {
        // Same source list as unix (grid/src/Makefile.win's own SOURCES_C).
        const m = newPkgMod(ctx, "src/library/grid/src", &rspec.grid_c, .{});
        m.linkLibrary(libR);
        try win_pkg_libs.append(b.allocator, .{ .pkg = "grid", .lib = addSharedLib(ctx, "pkg_grid", m) });
    }
    {
        // Same source list as unix (splines/src/Makefile.win's own SOURCES_C).
        const m = newPkgMod(ctx, "src/library/splines/src", &rspec.splines_c, .{});
        m.linkLibrary(libR);
        try win_pkg_libs.append(b.allocator, .{ .pkg = "splines", .lib = addSharedLib(ctx, "pkg_splines", m) });
    }
    {
        // Windows source list drops fork.c (no fork() on Windows) for
        // ncpus.c (Windows CPU-count detection) instead — parallel/src/
        // Makefile.win's own SOURCES_C: `init.c rngstream.c ncpus.c`.
        const m = newPkgMod(ctx, "src/library/parallel/src", &.{ "init.c", "rngstream.c", "ncpus.c" }, .{});
        m.linkLibrary(libR);
        try win_pkg_libs.append(b.allocator, .{ .pkg = "parallel", .lib = addSharedLib(ctx, "pkg_parallel", m) });
    }
    // tcltk.dll only where the variant has tcltk (full); elsewhere the
    // package is the stub (stageLibraryPayload), as on unix.
    if (ctx.feat.tcltk) try win_pkg_libs.append(b.allocator, .{ .pkg = "tcltk", .lib = winTcltkLib(ctx, libR) });

    // ------------------------------------------------------------------
    // library/ + share/ + doc/ + bootstrap: without this, Rscript.exe can
    // link/load fine but can't evaluate any real code (no base package to
    // find) — `Rscript.exe --version` works either way (doesn't touch
    // R_HOME's tree at all), but `-e` needs the full bootstrap below.
    // ------------------------------------------------------------------
    // the records of every zig-libs archive in R's binaries (F8)
    installLinkedManifest(ctx);
    const libstage_dir = try installLibraryWindows(ctx, io, win_pkg_libs.items, win_cairo);
    const boot_step = try bootstrap(ctx, io, libstage_dir.getDirectory());

    const top = b.step("r", "Build a complete, bootstrapped R in the install prefix (Windows: no Rgui.exe)");
    top.dependOn(boot_step);
    b.default_step = top;
    addCheckStepWindows(ctx, top);
}

/// library/tcltk/libs/x64/tcltk.dll, from src/library/tcltk/src/
/// Makefile.win: its three sources, -DWin32, Tcl/Tk 8.6 from the env
/// (conda-forge's is the threaded build, tcl86t/tk86t: TCLTK_LIBS,
/// which also names user32 for tcltk_win.c's foreground-window calls).
/// Built where the variant has tcltk (full: capabilities("tcltk") is
/// TRUE and the package's R code is installed), so without the DLL
/// library(tcltk) failed with "DLL 'tcltk' not found"; make check's
/// tcltk examples found it (addCheckStepWindows).
fn winTcltkLib(ctx: *Ctx, libR: *std.Build.Step.Compile) *std.Build.Step.Compile {
    const m = newPkgMod(ctx, "src/library/tcltk/src", &rspec.win_tcltk_c, .{ .extra = &.{"-DWin32"} });
    m.linkLibrary(libR);
    applyLinkFlags(ctx, m, ctx.subst.get("TCLTK_LIBS").?);
    return addSharedLib(ctx, "pkg_tcltk", m);
}

const WinPkgLib = struct { pkg: []const u8, lib: *std.Build.Step.Compile };

/// Package-compilation contract on Windows: installs etc$(R_ARCH)/Makeconf
/// (etc/x64/Makeconf on x86_64, etc/Makeconf on aarch64)
/// (subst of the vendored gnuwin32 Makeconf.win) with BINPREF pointed at
/// Library/lib/R/bin/toolchain/, where installRzig puts rzig (gcc.exe,
/// g++.exe, zig-ar.exe, ...) — so `$(BINPREF)$(CCBASE)` etc. resolve to
/// real, absolute, working paths rather than a bare name that Windows
/// would resolve to whatever unrelated compiler happens to be on PATH.
/// The binutils (nm, dlltool, as, strip, windres, objdump) are rzig's own
/// names in the same directory (binutils.zig; feat-win-zig-binutils),
/// which Makeconf.win names through BINPREF, as R's own Makeconf.win does
/// for MinGW's. flang is not built here: FC is
/// rzig's zig-fc.exe, which runs the flang rzig finds (the toolchain's
/// flang/, the environment's bin, PATH). The compilers group's flang/ is a
/// copy that works (feat-standalone-toolchain phase 6, B9): its resource
/// directory follows the binary, and zig-fc passes the intrinsic modules'
/// path; conda's flang is the environment's (flang-zig).
fn installWindowsCompilerContract(ctx: *Ctx, io: std.Io) !void {
    const b = ctx.b;

    // etc/x64/Makeconf: subst of the vendored gnuwin32 Makeconf.win.
    // Real values for the handful of @VAR@ placeholders it carries
    // (gnuwin32's own fixed/Makefile substitutes these; captured from a
    // real generated Makeconf on kappa's milestone-3 gnuwin32 objdir,
    // same vendoring discipline as config.h/Rconfig.h) — none are
    // @ZR_CONDA@/config.status-style (that's unix's subst.txt mechanism,
    // sourced from a real captured config.status this file has no
    // equivalent of), but as of the cross-platform-standardization
    // milestone this file's own @VAR@ tokens ARE processed through the
    // same generic `substitute()`/`ctx.subst` mechanism unix uses for
    // its own templates, not a bespoke replaceOwned loop — the same
    // unification Phase 4 already did for this file's link-flag
    // siblings (CAIRO_LIBS etc., loaded via loadSubstFile above).
    // The four values that would name a place (feat-no-host-paths F1.5), as
    // unix's Makeconf writes them (makeconfValue): R_HOME-relative, bare or empty,
    // never the build machine's paths, so the Windows zip and the conda
    // package carry the same file. They go into etc/x64/Makeconf only
    // (`mk`), not ctx.subst.
    var mk = std.StringHashMap([]const u8).init(b.allocator);
    try mk.put("BINPREF", "$(R_HOME)/bin/toolchain/");
    // IMPDIR = bin$(R_ARCH): bin/x64 on x86_64, not the vendored
    // template's bare "bin" — real
    // gnuwin32 value (`bin$(R_ARCH)`, confirmed against a real generated
    // Makeconf on kappa) — LIBR/BLAS_LIBS/LAPACK_LIBS all key off it to
    // find R.dll/Rblas.dll/Rlapack.dll, which live in the arch subdir,
    // not directly under bin/ (found via a real "unable to find dynamic
    // system library 'R'" link error).
    try ctx.subst.put("IMPDIR", ctx.archSub("bin"));
    // R_ARCH = /x64, as gnuwin32's fixed/Makefile writes it (CRAN R's
    // etc/x64/Makeconf). Packages and R's own make files name the arch
    // directories with it: winshlib.mk's symbols.rds step runs
    // $(R_HOME)/bin$(R_ARCH)/Rterm.exe (igraph, duckdb: "bin/Rterm.exe: No
    // such file or directory" while it was empty), and arrow links its
    // prebuilt -L.../lib$(R_ARCH)$(CRT), lib/x64-ucrt (stress round 1,
    // kappa, 2026-10-08). IMPDIR above is its literal form, bin/x64. On
    // aarch64 R_ARCH is empty, as MkRules.rules sets it for WIN=.
    try mk.put("R_ARCH", if (ctx.r_arch.len > 0) b.fmt("/{s}", .{ctx.r_arch}) else "");
    // COMPILED_BY, gnuwin32's `$(CCBASE)-<version>` (MkRules.rules; on CRAN
    // gcc-<version>): clang-<version> of the zig that builds R (compiledBy).
    try mk.put("COMPILED_BY", try compiledBy(b));
    // LDFLAGS: empty, as in the vendored template and a real generated
    // Makeconf (gnuwin32 provides external-library search paths via
    // MkRules.local's LOCAL_SOFT, sourced only at R's OWN build time).
    // CRAN packages routinely link bare "-lz"/"-lpng" etc. expecting
    // *some* global search path to exist (data.table: "unable to find
    // dynamic system library 'z'"): rzig (gcc.exe) adds the environment's
    // -L<prefix>/Library/lib and -idirafter <prefix>/Library/include, as
    // on unix (zigbuild/tools/rzig/environment.zig, F3b). Token-anchored
    // (@LDFLAGS@), unlike an earlier bare "LDFLAGS =" substring replace
    // that also matched DYLIB_LDFLAGS, SHLIB_LDFLAGS and ten more.
    try mk.put("LDFLAGS", "");
    // FC: rzig's zig-fc.exe (installRzig; MSYS make and sh find it by the
    // name without .exe), as on unix (F3c): it runs the flang rzig finds
    // (the toolchain's flang/, the environment's Library/bin, PATH) and
    // links a USE_FC_TO_LINK package through zig with the static runtime.
    // The standalone flang is the compilers group's bin/toolchain/flang/
    // (phase 6, B9), conda's the environment's. Fortran that calls into R
    // under USE_FC_TO_LINK needs $(LIBR) in PKG_LIBS (install.R drops it
    // from that link), as with upstream's gfortran.
    try mk.put("FC", "$(R_HOME)/bin/toolchain/zig-fc");
    // FLIBS: what R CMD SHLIB appends to every package link that has
    // Fortran sources (tools:::.SHLIB → shlib_libadd "$(FLIBS)"); the
    // link itself goes through SHLIB_LD = gcc.exe (rzig), not the Fortran
    // driver, so the runtime must be spelled out here: flang's runtime,
    // which rzig resolves to the archive of the flang zig-fc runs (as on
    // unix). No -lc++: flang-rt-zig 10's archives reference no C++
    // runtime symbol on any OS (feat-standalone-toolchain phase 6, open
    // point K), and PE would refuse one left unresolved.
    try mk.put("FLIBS", "-lflang_rt.runtime");
    // (SAFE_FFLAGS, what CRAN Fortran packages such as quadprog put in
    // PKG_FFLAGS, is a plain -O2 in the vendored Makeconf.win: gnuwin32
    // adds gfortran's x87-avoidance switches `-msse2 -mfpmath=sse` unless
    // USE_LLVM, and flang, which defaults to SSE2 on x86_64, rejects them
    // ("flang: error: unknown argument: '-msse2'"). Our build is not
    // USE_LLVM, which also switches CC to clang.)
    try ctx.subst.put("CSTD", "-std=gnu2x");
    try ctx.subst.put("EOPTS", "");
    try ctx.subst.put("SANOPTS", "");
    // SHLIB_OPENMP_*FLAGS. Where it offers OpenMP (the variant table's
    // openmp_pkgs, which checkVariantConfig holds it to), the base gets
    // libomp.dll (vendorSteps), and rzig then counts the
    // compilers group's TC/openmp/ (feat-standalone-toolchain B40).
    try ctx.subst.put("OPENMP", ctx.subst.get("SHLIB_OPENMP_CFLAGS").?);
    try ctx.subst.put("PTHREAD", "-pthread");
    try ctx.subst.put("SYMPAT", "'s/^.* [BCDRT] / /p'");
    // NM_FILTER: MkRules.rules' default, which gnuwin32's fixed/Makefile
    // writes into etc/x64/Makeconf (`s@NM_FILTER =@NM_FILTER =
    // $(NM_FILTER)@`; make expands its $(SED) to sed there, as Makeconf's
    // own SED = sed does here). winshlib.mk pipes the .def's symbol list
    // through it after SYMPAT, which drops the compiler's .refptr.<name>
    // and .weak.<name>.default.* globals, so a CRAN package DLL exports
    // neither. The vendored template's `NM_FILTER =` had stayed empty, and
    // r-zig's DLLs exported them; `rzig def`, the zig path's .def, drops
    // them too, so both paths match CRAN (PR #25 review records-REC-3,
    // the user's menu 4 a).
    try mk.put("NM_FILTER", "| $(SED) -e '/[.]refptr[.]/d' -e '/[.]weak[.]/d'");
    // TCLTK_CPPFLAGS and TCLTK_LIBS: upstream's values where the variant
    // has tcltk (full), else empty, as unix's slim Makeconf writes them.
    // Upstream keeps them fixed with BUILD_TCLTK=no too; the template
    // records this deviation.
    try mk.put("MK_TCLTK_CPPFLAGS", if (ctx.feat.tcltk) "-I \"$(TCL_HOME)/include\" -DWin32" else "");
    try mk.put("MK_TCLTK_LIBS", if (ctx.feat.tcltk) "-L\"$(TCL_HOME)/bin\" -ltcl$(TCL_VERSION) -ltk$(TCL_VERSION)" else "");

    // One template for every variant, zigbuild/config/win-common (it has
    // no variant content but the @MK_TCLTK_*@ tokens above), as unix
    // substitutes one etc/Makeconf.in.
    const raw = try std.Io.Dir.cwd().readFileAlloc(io, rootPath(b, "zigbuild/config/win-common/Makeconf.win"), b.allocator, .limited(1024 * 1024));
    // WIN = 64 on x86_64, WIN = on aarch64: fixed/Makefile's own sed
    // (`s/WIN = 64/WIN = $(WIN)/`), which MINGW_PREFIX follows
    const mkc_win = if (ctx.r_arch.len > 0) raw else try std.mem.replaceOwned(u8, b.allocator, raw, "\nWIN = 64\n", "\nWIN = \n");
    const mkc = try gnuwin32O3ToO2(b, try substituteWith(ctx, mkc_win, &mk));
    // The template's (upstream's) TCL_HOME = $(R_HOME)/Tcl is where the
    // standalone tree has Tcl/Tk's headers and libraries (installEnvRuntime
    // installs R_HOME/Tcl: include, bin, lib); inside a conda env it is
    // unused. TCL_VERSION is the vendored file's 86t, the names of
    // conda-forge's threaded Tcl/Tk (tcl86t.dll, a conda env's
    // tcl86t.lib), which TCLTK_LIBS links (verify-tree.sh checks them
    // against R_HOME/Tcl/bin).
    try assertNoBuildPath(ctx, b.fmt("{s}/Makeconf", .{ctx.archSub("etc")}), raw, mkc);
    const mkc_wf = b.addWriteFiles();
    const mkc_out = mkc_wf.add("Makeconf", mkc);
    b.getInstallStep().dependOn(&b.addInstallFileWithDir(mkc_out, ctx.archDir("etc"), "Makeconf").step);
    // etc$(R_ARCH)/Makevars.site (b15-langs Q2 A, F17): cargo's linker for a
    // package whose Makevars.win exports its own CARGO_LINKER to cargo
    // (savvy's template and string2path: `CARGO_LINKER =
    // x86_64-w64-mingw32.static.posix-gcc.exe`, Rtools' name, which r-zig
    // has not): R_ZIG_CARGO_LINKER when set and not empty, as for
    // Rcmd_environ's CARGO_TARGET_<T>_LINKER (rustEnv), else R's gcc.exe,
    // rzig. R CMD INSTALL runs make with `-f Makevars.win -f Makeconf -f
    // Makevars.site -f winshlib.mk` then the user's Makevars, so this
    // assignment wins over the package's and a user Makevars' over it;
    // R_MAKEVARS_SITE names another file (or, set empty, none) instead.
    // $(R_HOME), so the tree stays relocatable. rzig build (tier 1) reads
    // it as make would (pkgplan.zig; makefile.zig has $(or)), an
    // assignment of a variable no compile line names.
    const site_wf = b.addWriteFiles();
    const site = site_wf.add("Makevars.site",
        \\## r-zig: cargo's linker for packages whose Makevars.win exports CARGO_LINKER (Rtools' gcc there): R_ZIG_CARGO_LINKER, else R's C compiler.
        \\CARGO_LINKER = $(or $(R_ZIG_CARGO_LINKER),$(R_HOME)/bin/toolchain/gcc.exe)
        \\
    );
    b.getInstallStep().dependOn(&b.addInstallFileWithDir(site, ctx.archDir("etc"), "Makevars.site").step);

    // Library/bin/R.bat and Rscript.bat: a conda env's activation puts
    // Library/bin on PATH, never Library/lib/R/bin/x64, so without these
    // `R`/`Rscript` are not found in an installed env. They start
    // bin$(R_ARCH)'s programs: bin\x64 on x86_64, bin on aarch64.
    const bat_wf = b.addWriteFiles();
    const bat_bin = if (ctx.r_arch.len > 0) b.fmt("bin\\{s}", .{ctx.r_arch}) else "bin";
    for ([_][]const u8{ "R", "Rscript" }) |exe| {
        _ = bat_wf.add(b.fmt("{s}.bat", .{exe}), b.fmt("@echo off\r\n\"%~dp0..\\lib\\R\\{s}\\{s}.exe\" %*\r\n", .{ bat_bin, exe }));
    }
    b.getInstallStep().dependOn(&b.addInstallDirectory(.{
        .source_dir = bat_wf.getDirectory(),
        .install_dir = .{ .custom = "Library/bin" },
        .install_subdir = "",
    }).step);
    // (etc/Renviron.site: installEnvRuntime)
}

/// Makeconf's COMPILED_BY on Windows: clang-<version> of the zig that
/// builds R, in gnuwin32's `$(CCBASE)-<version>` form. zig cc is clang, and
/// this is the version R reports at run time in R_COMPILED_BY ("clang
/// 22.1.8" with zig 0.17: system.c, from the same compiler's __clang_*__
/// macros).
/// Packages' winlibs.R read R_COMPILED_BY to download the r-windows
/// bundles built with clang against libc++, zig's C++ runtime (curl,
/// magick and V8 load and pass: stress round 1). Their Makevars name
/// `lib$(subst gcc,,$(COMPILED_BY))$(R_ARCH)` first, a directory no bundle
/// has, then the bundle's lib, as with CRAN's gcc-<version>. Not
/// zig-<version>: no package looks for zig, and the code is clang's.
/// `zig cc --version` starts "clang version 22.1.8 (...)" with zig 0.17,
/// conda-forge's and upstream's.
/// The target `zig cc --version` is asked about: any fixed one. Its
/// first line ("clang version ...") does not depend on it, and without a
/// -target zig cc looks for the host's C compiler (it ran /usr/bin/cc and
/// gcc on linux: wave 18 census G1).
const version_probe_target = "x86_64-linux-musl";

fn compiledBy(b: *std.Build) ![]const u8 {
    const out = b.run(&.{ b.graph.zig_exe, "cc", "-target", version_probe_target, "--version" });
    const tag = "clang version ";
    const i = std.mem.indexOf(u8, out, tag) orelse {
        std.debug.print("error: no '{s}' in `zig cc --version`:\n{s}\n", .{ tag, out });
        return error.NoClangVersion;
    };
    const v = out[i + tag.len ..];
    return b.fmt("clang-{s}", .{v[0 .. std.mem.indexOfAny(u8, v, " \r\n") orelse v.len]});
}

/// The first line of `<compiler> --version`, as R's configure reads CC_VER
/// and FC_VER (R_compiled_by()'s two strings): "clang version 22.1.8 (...)"
/// from zig 0.17's `zig cc`, "flang version 23.1.5" from flang. Read from
/// the compilers of this build on every OS: no vendored config.h names
/// one (checkCompilerPlaceholders).
fn versionLine(b: *std.Build, argv: []const []const u8) []const u8 {
    const out = b.run(argv);
    return std.mem.trim(u8, out[0 .. std.mem.indexOfAny(u8, out, "\r\n") orelse out.len], " \t");
}

/// `text` (a config.h) with its `#define <name> ...` line defining `name`
/// as the C string `value`. An error when it has no such line: a config.h
/// without it would keep no compiler at all.
fn setDefine(b: *std.Build, text: []const u8, name: []const u8, value: []const u8) ![]u8 {
    const key = b.fmt("#define {s} ", .{name});
    const at = std.mem.indexOf(u8, text, key) orelse {
        std.debug.print("error: no '{s}' line in config.h\n", .{key});
        return error.NoSuchDefine;
    };
    const end = std.mem.indexOfScalarPos(u8, text, at, '\n') orelse text.len;
    var quoted = std.ArrayList(u8).empty;
    for (value) |c| {
        if (c == '"' or c == '\\') try quoted.append(b.allocator, '\\');
        try quoted.append(b.allocator, c);
    }
    return std.mem.concat(b.allocator, u8, &.{ text[0..at], key, "\"", quoted.items, "\"", text[end..] });
}

/// gnuwin32's src/gnuwin32/fixed/Makefile installs etc/Makeconf through
/// a sed that also runs `s/-O3/-O2/` — first match per line, no /g — so a
/// real Windows R compiles packages at -O2, not the -O3 the Makeconf.win
/// template spells out (its own header says so: "Things which are
/// substituted by fixed/Makefile (and also -O3 -> -O2)"). Replaying only
/// the @VAR@ substitutions left CFLAGS/C*FLAGS/FFLAGS/FCFLAGS at -O3 for
/// every package built through this R; FFLAGS' -O3 even came last on the
/// command line and overrode a package's `PKG_FFLAGS = $(SAFE_FFLAGS)`
/// -O2 (quadprog). Same first-occurrence-per-line semantics as the sed.
fn gnuwin32O3ToO2(b: *std.Build, text: []const u8) ![]u8 {
    var out = std.ArrayList(u8).empty;
    var lines = std.mem.splitScalar(u8, text, '\n');
    var first = true;
    while (lines.next()) |line| {
        if (!first) try out.append(b.allocator, '\n');
        first = false;
        if (std.mem.indexOf(u8, line, "-O3")) |i| {
            try out.appendSlice(b.allocator, line[0..i]);
            try out.appendSlice(b.allocator, "-O2");
            try out.appendSlice(b.allocator, line[i + 3 ..]);
        } else {
            try out.appendSlice(b.allocator, line);
        }
    }
    return out.items;
}

/// Windows equivalent of installStaticTree: stages library/ (via the shared
/// stageLibraryPayload), share/, doc/, and include/ under ctx.rhome
/// (Library/lib/R/...). No bin/R script, no etc/{Renviron,ldpaths,
/// javaconf}: the front ends are .exe files (buildWindows; bin/R.exe and
/// bin/Rscript.exe are winRfe's); Makeconf is installed separately by
/// installWindowsCompilerContract, above.
/// share/ and doc/ wholesale from the source tree into R_HOME — identical
/// mechanism on every platform (same source dirs, same exclusions),
/// parameterized only by `rhomeInstallDir`'s install-dir split. Was two
/// independent, byte-for-byte-identical-except-for-install_dir copies in
/// `installLibraryWindows`/`installStaticTree` before this helper existed
/// — unlike the header/R_ext staging nearby (deliberately NOT folded in
/// here: unix stages those into the same WriteFiles tree as everything
/// else in `stage`/`installStaticTree`, bulk-installed together later,
/// while Windows installs them directly via their own addInstallDirectory
/// calls with no WriteFiles intermediary at all — a genuine mechanism
/// difference, not just a parameterization, so forcing one shape onto the
/// other belongs in its own reviewed change, not this "zero behavior
/// change" pass).
fn installCommonPayload(ctx: *Ctx) void {
    const b = ctx.b;
    const inst = b.getInstallStep();
    inst.dependOn(&b.addInstallDirectory(.{
        .source_dir = ctx.path("share"),
        .install_dir = ctx.rhomeInstallDir("share"),
        .install_subdir = "",
        .exclude_extensions = &.{"Makefile.in"},
    }).step);
    inst.dependOn(&b.addInstallDirectory(.{
        .source_dir = ctx.path("doc"),
        .install_dir = ctx.rhomeInstallDir("doc"),
        .install_subdir = "",
        // NEWS and html/NEWS.html: the bootstrap writes them (doc NEWS);
        // installed too, they would replace its copies on every build,
        // and so run it again (bootgate, M-19). "NEWS.html", not
        // "html/NEWS.html": the walker's path has '\\' on Windows.
        .exclude_extensions = &.{ "Makefile.in", ".texi", "R.aux", "Rscript.aux", "NEWS", "NEWS.html" },
    }).step);
}

/// winCairo.dll's link list is the vendored subst.txt's CAIRO_LIBS: the
/// closure of libs-zig-pixi's pangocairo.pc, pangoft2.pc and
/// fontconfig.pc (`pkg-config --static --libs`), as unix's cairo.so has
/// it; each -l of an archive in <env>/Library/zig-libs/<triple>/lib is
/// linked by its path (no conda-forge import library can bind instead)
/// and recorded for the tree's licences (noteZigArchive, noteLinked;
/// wave 17 F8), -lc++ (cairo's DirectWrite backend is C++) is zig's
/// static libc++, the rest are Windows' libraries. zig-cairo's font
/// backends are FreeType, fontconfig, Win32 and DirectWrite (libs
/// CONTRACT.md): pango draws through FreeType and fontconfig (patch
/// 0025).
/// The .pc files' include directories (under zig-libs/<triple>).
const win_zig_cairo_inc = [_][]const u8{
    "include/pango-1.0", "include/glib-2.0",  "lib/glib-2.0/include", "include/harfbuzz", "include/fribidi",
    "include/cairo",     "include/freetype2", "include/pixman-1",     "include",
};
/// The .pc files' defines (static archives: no dllimport), and R's own
/// switches: cairoBM.c's Win32 block leaves HAVE_PANGOCAIRO commented
/// out, so it takes cairoFns.c's pango text functions (PangoCairo_*)
/// from here, and USE_FC its UTF-8 symbol font (wantSymbolUTF8 TRUE, as
/// unix); patch 0025 does the rest.
const win_zig_cairo_def = [_][]const u8{
    "-DG_INTL_STATIC_COMPILATION", "-DPCRE2_STATIC", "-DFRIBIDI_LIB_STATIC", "-mms-bitfields",
    "-DCAIRO_WIN32_STATIC_BUILD",  "-DXML_STATIC",   "-DHAVE_PANGOCAIRO",    "-DUSE_FC",
};

/// <env>/Library/zig-libs/<triple>, libs-zig-pixi's static archives on
/// Windows (R's own links take the env's conda-forge libraries; only
/// winCairo.dll links these).
fn winZigLibs(ctx: *const Ctx) []const u8 {
    return ctx.ziglibs orelse ctx.absSub("{s}/Library/zig-libs/{s}", .{ ctx.conda, zigLibsTriple(ctx.os, ctx.target.result.cpu.arch) });
}

fn linkWinZigCairo(ctx: *const Ctx, io: std.Io, m: *std.Build.Module, extra: *std.ArrayList([]const u8)) !void {
    const b = ctx.b;
    const z = winZigLibs(ctx);
    if (!pathExists(io, b.fmt("{s}/lib/libcairo.a", .{z}))) {
        std.debug.print("error: {s}/lib/libcairo.a is missing: winCairo.dll needs zig-cairo, zig-pango and their dependencies in the env (pixi.toml)\n", .{z});
        return error.MissingZigLibs;
    }
    var it = std.mem.tokenizeScalar(u8, ctx.subst.get("CAIRO_LIBS").?, ' ');
    while (it.next()) |tok| {
        if (!std.mem.startsWith(u8, tok, "-l")) continue;
        const name = tok[2..];
        const a = b.fmt("{s}/lib/lib{s}.a", .{ z, name });
        if (pathExists(io, a)) {
            m.addObjectFile(.{ .cwd_relative = a });
            noteZigArchive(ctx, m, a);
        } else if (std.mem.eql(u8, name, "c++")) {
            m.link_libcpp = true;
        } else {
            m.linkSystemLibrary(b.dupe(name), .{ .use_pkg_config = .no });
        }
    }
    for (win_zig_cairo_inc) |d| try extra.append(b.allocator, b.fmt("-I{s}/{s}", .{ z, d }));
    try extra.appendSlice(b.allocator, &win_zig_cairo_def);
}

fn installLibraryWindows(ctx: *Ctx, io: std.Io, pkg_libs: []const WinPkgLib, win_cairo: ?*std.Build.Step.Compile) !*std.Build.Step.WriteFile {
    const b = ctx.b;
    const inst = b.getInstallStep();
    const libstage = b.addWriteFiles();

    try stageLibraryPayload(ctx, io, libstage, "windows", "windows");
    // library/<pkg>/libs/x64/<pkg>.dll — gnuwin32's own arch-specific
    // `libs$(R_ARCH)` convention (found via a real "DLL not found: maybe
    // not installed for this architecture?" error); libs/<pkg>.dll on
    // aarch64, whose R_ARCH is empty.
    const libs = ctx.archSub("libs");
    for (pkg_libs) |pl| {
        _ = libstage.addCopyFile(pl.lib.getEmittedBin(), b.fmt("{s}/{s}/{s}.dll", .{ pl.pkg, libs, pl.pkg }));
    }
    // winCairo.dll: NOT a package DLL (no R-level package named "winCairo"),
    // it's an extra file dropped into grDevices' own libs dir — ground
    // truth from gnuwin32's real installed tree
    // (library/grDevices/libs/x64/winCairo.dll). None without cairo.
    if (win_cairo) |wc| _ = libstage.addCopyFile(wc.getEmittedBin(), b.fmt("grDevices/{s}/winCairo.dll", .{libs}));

    // include/ (public headers), which packages compile against
    // (Makeconf's -I"$(R_INCLUDE_DIR)").
    const inc_wf = b.addWriteFiles();
    // CRAN's set (src/include/Makefile.win): no Rinterface.h, which is
    // unix-only; gnuwin32's iconv.h (Riconv.dll's libiconv_* names) and
    // graphapp's graphapp.h and ga.h (Rgraphapp.dll's API).
    for (rspec.public_headers) |h| {
        if (std.mem.eql(u8, h, "Rinterface.h")) continue;
        _ = inc_wf.addCopyFile(ctx.path(b.fmt("src/include/{s}", .{h})), h);
    }
    _ = inc_wf.addCopyFile(ctx.path("src/gnuwin32/fixed/h/iconv.h"), "iconv.h");
    _ = inc_wf.addCopyFile(ctx.path("src/extra/graphapp/graphapp.h"), "graphapp.h");
    _ = inc_wf.addCopyFile(ctx.path("src/extra/graphapp/ga.h"), "ga.h");
    _ = inc_wf.addCopyFile(ctx.geninc.path(b, "Rconfig.h"), "Rconfig.h");
    _ = inc_wf.addCopyFile(ctx.geninc.path(b, "Rversion.h"), "Rversion.h");
    _ = inc_wf.addCopyFile(ctx.geninc.path(b, "Rmath.h"), "Rmath.h");
    // libintl.h with NLS (full), as upstream's src/extra/intl/Makefile.win
    // copies it to R_HOME/include: with ENABLE_NLS in Rconfig.h, packages'
    // `#ifdef ENABLE_NLS #include <libintl.h>` (Matrix, nlme, cluster,
    // foreign, rpart) need it. It is R's libgnuintl.h (geninc above), whose
    // libintl_* names R.dll exports; Makeconf's -I"$(R_INCLUDE_DIR)" puts it
    // ahead of an environment's libintl.h, which rzig adds after
    // (-idirafter). Without NLS, Rconfig.h has no ENABLE_NLS and nothing
    // includes it, as upstream with NLS off.
    if (ctx.feat.nls) _ = inc_wf.addCopyFile(ctx.geninc.path(b, "libintl.h"), "libintl.h");
    inst.dependOn(&b.addInstallDirectory(.{
        .source_dir = inc_wf.getDirectory(),
        .install_dir = ctx.rhomeInstallDir("include"),
        .install_subdir = "",
    }).step);
    inst.dependOn(&b.addInstallDirectory(.{
        .source_dir = ctx.path("src/include/R_ext"),
        .install_dir = ctx.rhomeInstallDir("include/R_ext"),
        .install_subdir = "",
        .include_extensions = &.{".h"},
    }).step);

    // etc/repositories: R reads this at startup for install.packages()'s
    // default CRAN-mirror-style repo list (found via a real bootstrap
    // warning). Windows has no etc/Renviron, ldpaths or javaconf, as
    // upstream; etc/x64/Makeconf and etc/Rcmd_environ are buildWindows'.
    inst.dependOn(&b.addInstallFileWithDir(ctx.path("etc/repositories"), ctx.rhomeInstallDir("etc"), "repositories").step);
    // etc/Rconsole: rterm.c's AppMain() unconditionally calls
    // readconsolecfg() on startup, which R_Suicide()s with exit(10) and
    // ZERO output if it can't find *either* $R_USER/Rconsole or
    // $R_HOME/etc/Rconsole — this is what was silently killing every
    // `Rscript.exe -e`/non-`--vanilla` Rterm.exe invocation (found by
    // testing Rterm.exe directly with `--vanilla` — which works — vs. its
    // documented individual-flag expansion — which still failed the same
    // way, then tracing exit code 10 to this exact R_Suicide call). gnuwin32
    // ships a static, ready-to-use etc/Rconsole (like config.h/Rconsole.h);
    // vendor it as-is rather than reverse-engineering a `--vanilla`-only
    // workaround.
    inst.dependOn(&b.addInstallFileWithDir(ctx.path("src/gnuwin32/fixed/etc/Rconsole"), ctx.rhomeInstallDir("etc"), "Rconsole").step);
    // The rest of gnuwin32's fixed/Makefile (fixetc, fixhtml, fixdoc) and
    // its installer's ETC_FILES (chore-review-consistency B3): etc/Rdevga,
    // the windows() device's font table (devWindows.c's RFontInit reads
    // it, else R_USER's), and etc/rgb.txt, the colour names Rconsole's
    // comments point to; html/rwin.html as doc/html/index.html, the page
    // help.start() opens (unix installs index-default.html there,
    // installStaticTree), which also links html/CHANGES.html (bootstrap's
    // doc NEWS step); the Windows port's CHANGES0-2 in doc/. Not
    // Rprofile.site, which only sets options(help_type = "html"), nor
    // rwin.html's rw-FAQ.html, which needs makeinfo, as R's manuals do on
    // every OS.
    for ([_][]const u8{ "Rdevga", "rgb.txt" }) |f| {
        inst.dependOn(&b.addInstallFileWithDir(ctx.path(b.fmt("src/gnuwin32/fixed/etc/{s}", .{f})), ctx.rhomeInstallDir("etc"), f).step);
    }
    inst.dependOn(&b.addInstallFileWithDir(ctx.path("src/gnuwin32/fixed/html/rwin.html"), ctx.rhomeInstallDir("doc/html"), "index.html").step);
    for ([_][]const u8{ "CHANGES0", "CHANGES1", "CHANGES2" }) |f| {
        inst.dependOn(&b.addInstallFileWithDir(ctx.path(b.fmt("src/gnuwin32/{s}", .{f})), ctx.rhomeInstallDir("doc"), f).step);
    }

    // share/ and doc/ wholesale from the source tree — same content as
    // unix, installed under the Windows R_HOME layout.
    installCommonPayload(ctx);

    // No utils/iconvlist, as on unix (installStaticTree says why);
    // upstream's utils/Makefile.win has no iconvlist target either.

    return libstage;
}

/// PE/COFF (unlike ELF/Mach-O) refuses to link a DLL with unresolved
/// symbols, so R.dll's mutual dependency with Rblas.dll/Rgraphapp.dll
/// needs breaking the same way gnuwin32's own make build does: derive an
/// import library from the *object file's* exported symbols before the
/// real DLL exists, as gnuwin32's R0.def (`nm | sed -n $(SYMPAT) | sort |
/// uniq $(NM_FILTER)`) and `dlltool` do. Here rzig does both, for R's own
/// target (feat-win-zig-binutils): `rzig def`, the same symbol set from
/// the object's COFF symbol table (def.zig, which tier 1 uses for
/// packages), then its dlltool name, `zig dlltool` with the machine of
/// rzig's target. No shell, no pipe and no MinGW binutils: the MSYS fork
/// flakes this step once met on GitHub's windows-latest (an empty .def,
/// then "lld-link: undefined symbol: xerbla_" 80 steps later) have no
/// place to happen, and the same step serves aarch64. rzig def fails on an
/// object it cannot read; an object with no export gives a .def that
/// dlltool turns into an empty import library, which the link then
/// reports by symbol.
fn winMakeImportStub(ctx: *const Ctx, obj: std.Build.LazyPath, dllname: []const u8, out_stem: []const u8) std.Build.LazyPath {
    const b = ctx.b;
    const def_run = b.addRunFile(ctx.rzig);
    def_run.setName(b.fmt("win import stub .def for {s}", .{dllname}));
    def_run.addArgs(&.{ "def", "-o" });
    const def = def_run.addOutputFileArg(b.fmt("{s}.def", .{out_stem}));
    def_run.addFileArg(obj);
    return winDlltool(ctx, def, dllname, out_stem);
}

/// The import library of `dllname` for the names in `def`, by rzig's
/// dlltool (`zig dlltool` with the machine of rzig's target).
fn winDlltool(ctx: *const Ctx, def: std.Build.LazyPath, dllname: []const u8, out_stem: []const u8) std.Build.LazyPath {
    const b = ctx.b;
    const lib_run = b.addRunFile(ctx.rzig);
    lib_run.setName(b.fmt("win import library for {s}", .{dllname}));
    // the zig that runs this build: rzig's dlltool runs `zig dlltool`
    lib_run.setEnvironmentVariable("ZIG_BIN", b.graph.zig_exe);
    // the step now holds the whole environment, its key too: without
    // pixi's and cmd's per-run values it stays cached, so R's DLLs and the
    // bootstrap after them are not made again on every build (b15-release
    // F41: a rebuilt Windows base was another zip each time)
    dropVolatileEnv(lib_run);
    lib_run.addArgs(&.{ "dlltool", "--dllname", dllname, "--input-def" });
    lib_run.addFileArg(def);
    lib_run.addArg("--output-lib");
    return lib_run.addOutputFileArg(b.fmt("{s}.dll.a", .{out_stem}));
}

// ----------------------------------------------------------------------
// `zig build check`: R's own regression suite (make check), replayed
// against the zig-built R the same way `make check` runs it against an
// autoconf objdir — see FINALIZATION.md phase F1.1.
// ----------------------------------------------------------------------

/// Runs the base-package Examples + Specific + Reg subsets of R's `make
/// check` (skips Internet — needs network, already `-@`-guarded upstream;
/// skips Packages/recommended — not built here; skips Embedding/Standalone
/// — separate opt-in targets, not part of plain `check`).
fn addCheckStep(ctx: *Ctx, io: std.Io, r_top: *std.Build.Step) !void {
    const b = ctx.b;

    const wf = b.addWriteFiles();
    // Fake "top_builddir" for the test Makefiles: bin/R + a top-level
    // Makeconf (config.status's *other* Makeconf.in — distinct from
    // etc/Makeconf.in — is what tests/Makefile's `include .../Makeconf`
    // wants). config.status itself is stubbed: tests/Makefile's `Makefile:
    // ... $(top_builddir)/config.status` rule only re-fires if this file
    // is missing or newer than the Makefile, so an empty stub that predates
    // our generated Makefile (WriteFiles are all written together) is
    // enough to keep `make` from trying to regenerate anything.
    _ = wf.add("bin/R", b.fmt("#!/bin/sh\nexec \"{s}/bin/R\" \"$@\"\n", .{ctx.rhome}));
    _ = wf.add("Makeconf", try substFile(ctx, io, "Makeconf.in"));
    _ = wf.add("config.status", "#!/bin/sh\nexit 0\n");
    _ = wf.add("tests/Makefile", try substFileTests(ctx, io, "tests/Makefile.in", ctx.b.fmt("{s}/tests", .{ctx.src_abs})));
    _ = wf.addCopyFile(ctx.path("tests/Makefile.common"), "tests/Makefile.common");
    _ = wf.add("tests/Examples/Makefile", try substFileTests(ctx, io, "tests/Examples/Makefile.in", ctx.b.fmt("{s}/tests/Examples", .{ctx.src_abs})));

    const dir = wf.getDirectory();

    // bootgate's ops (fsops.zig), not chmod (b15-rzig RV6)
    const chmod = fileOp(ctx, "chmod +x check bin/R", &.{"@executable"});
    chmod.addFileArg(dir.path(b, "bin/R"));
    chmod.step.dependOn(&wf.step);
    chmod.step.dependOn(r_top);

    // zig cache artifacts can be read-only; make needs to write .Rout files
    // (and directories to create Examples/*.Rd, .Rin etc) under this tree.
    const chmod_w = fileOp(ctx, "chmod -R u+w check tree", &.{"@writable"});
    chmod_w.addDirectoryArg(dir);
    chmod_w.step.dependOn(&chmod.step);

    const check = b.step("check", "Run R's regression suite (Examples/Specific/Reg) against the zig-built R");
    for ([_][]const u8{ "test-Examples", "test-Specific", "test-Reg" }) |target| {
        const run = b.addSystemCommand(&.{ "make", "-C" });
        run.setName(b.fmt("make check: {s}", .{target}));
        run.addDirectoryArg(dir.path(b, "tests"));
        run.addArg(target);
        run.setEnvironmentVariable("TZ", "UTC");
        if (ctx.buildLdPath()) |p| run.setEnvironmentVariable("R_LD_LIBRARY_PATH", p);
        run.has_side_effects = true;
        run.step.dependOn(&chmod_w.step);
        check.dependOn(&run.step);
    }
}

/// Windows: the same three targets through R's own tests/Makefile.win,
/// as src/gnuwin32/Makefile's `check` runs it (`make -C ../../tests -f
/// Makefile.win check`, i.e. these three plus Internet, left out as on
/// unix: it needs the network, and upstream ignores its failures).
///
/// Makefile.win expects to sit in R_HOME/tests, because R builds in
/// place on Windows: it sets R_HOME = .., includes ../src/gnuwin32/
/// MkRules and ../share/make/vars.mk, and runs $(R_HOME)/$(BINDIR)/Rterm
/// (BINDIR = bin/x64; with WIN= on aarch64, bin); tests/Examples/Makefile.win includes $(R_HOME)/
/// src/gnuwin32/MkRules. So the check runs in a stand-in for that tree,
/// as addCheckStep writes a top_builddir with a bin/R wrapper: R's
/// tests directory, src/gnuwin32/MkRules (MkRules.rules alone, which is
/// what src/gnuwin32/Makefile makes it from when there is no
/// MkRules.local), share/make/vars.mk, and bin$(R_ARCH)/Rterm, R and Rcmd,
/// scripts that run the installed tree's .exe of that name (MSYS sh
/// finds the script first and honours its #!). The Makefiles then run
/// unmodified. Setting R_HOME on make's command line instead does not
/// work: it reaches the Examples sub-make through MAKEFLAGS, whose
/// include then looks for src/gnuwin32/MkRules in the installed tree.
///
/// The stand-in is made fresh on every run, in the output directory of
/// a first step (removed, then copied again, by bootgate's @fresh-tree,
/// fsops.zig: no sh, rm or cp from PATH; b15-rzig RV6): the files written here
/// (a WriteFiles in the zig cache, which make never writes to) plus R's
/// tests directory, copied from the R source. make writes into that
/// copy, so each run starts from R's own files and nothing an earlier
/// run wrote; the copy stays after the run, for reading a failed test's
/// .Rout.fail. make must not run in the WriteFiles directory itself:
/// zig does not look at it again on a cache hit, so its outputs would
/// stay there for every later run, and would even count as up to date
/// (the .R files keep the tarball's dates), skipping those tests.
/// (b.tmpPath would also give a fresh directory, but zig 0.16's build
/// runner never deletes those, so each run would leave a copy behind.)
/// If an earlier run's Rterm.exe is still running and holds a file in
/// the copy, the first step fails until that process ends.
///
/// Two make variables say what unix's tests/Makefile gets from configure
/// when the recommended packages are not installed (they are not built
/// here) and Makefile.win always assumes they are: test-src-sloppy-b
/// empty (eval-etc-2.R, which needs Matrix) and test-src-reg3 =
/// reg-plot-latin1.R (reg-tests-3.R and reg-examples3.R need MASS,
/// survival and Matrix).
///
/// test-Examples compares each base package's example output with R's
/// <pkg>-Ex.Rout.save, as unix's tests/Examples/Makefile does with
/// srcdir=$(srcdir). Upstream finds them in R_HOME/tests/Examples
/// (testInstalledPackages' default srcdir), the directory make runs the
/// examples in; the installed tree has no tests directory, as on unix.
/// tests/Examples/Makefile.win has no srcdir to set; TEST_DONTTEST is
/// the one variable it puts into its R call, so it carries the argument:
/// `FALSE,srcdir=getwd()`, that same directory, here the fresh copy of
/// R's tests/Examples (unix's Makefile, too, passes srcdir only while
/// TEST_DONTTEST is FALSE, its default). No path is spelled out: the
/// MSYS runtime takes quotes, single ones too, out of make's Windows
/// command line, and R needs a path quoted. A difference prints a NOTE
/// with the diff, as on unix; only R_STRICT_PACKAGE_CHECK=TRUE makes it
/// fail.
///
/// The environment is pixi's, as for the build, and the tree is the one
/// that ships (F1.7): R.dll's DLLs are in bin/x64, which Windows searches
/// before PATH (vendorSteps copies them after the bootstrap, which the
/// check follows), and Tcl/Tk in R_HOME/Tcl (installEnvRuntime). MY_TCLTK and
/// TCL_LIBRARY are removed, as a user's would be absent: with MY_TCLTK
/// set, tcltk's .onLoad (src/library/tcltk/R/windows/zzz.R) never looks
/// at R_HOME/Tcl, and TCL_LIBRARY would point Tcl at other scripts. So
/// the tcltk examples load the tree's own Tcl/Tk.
///
/// No TZ, as in upstream's tests/Makefile.win: Sys.timezone() then asks
/// Windows (registryTZ.c, built for Windows only), which test-TimeZone's
/// timezone.R checks; with TZ set it only returns TZ. (Unix sets
/// TZ=UTC.)
///
/// The targets run one after another, as test-all-basics runs them,
/// since they share the tests directory; stdin is empty, so nothing in
/// them can wait for input.
fn addCheckStepWindows(ctx: *Ctx, r_top: *std.Build.Step) void {
    const b = ctx.b;

    const wf = b.addWriteFiles();
    _ = wf.addCopyFile(ctx.path("src/gnuwin32/MkRules.rules"), "src/gnuwin32/MkRules");
    _ = wf.addCopyFile(ctx.path("share/make/vars.mk"), "share/make/vars.mk");
    const bindir = ctx.archSub("bin");
    for ([_][]const u8{ "Rterm", "R", "Rcmd" }) |exe| {
        _ = wf.add(b.fmt("{s}/{s}", .{ bindir, exe }), b.fmt("#!/bin/sh\nexec \"{s}/{s}/{s}.exe\" \"$@\"\n", .{ ctx.rhome, bindir, exe }));
    }

    const fresh = fileOp(ctx, "check: fresh tests tree", &.{"@fresh-tree"});
    const tests = fresh.addOutputDirectoryArg("check").path(b, "tests");
    fresh.addDirectoryArg(wf.getDirectory());
    fresh.addPrefixedDirectoryArg("tests=", ctx.path("tests"));
    fresh.step.dependOn(r_top);

    const check = b.step("check", "Run R's regression suite (Examples/Specific/Reg) against the zig-built R");
    var last = &fresh.step;
    for ([_][]const u8{ "test-Examples", "test-Specific", "test-Reg" }) |target| {
        const run = b.addSystemCommand(&.{ "make", "-f", "Makefile.win", "test-src-sloppy-b=", "test-src-reg3=reg-plot-latin1.R" });
        // WIN= on aarch64: MkRules' R_ARCH and BINDIR (bin), as R's own
        // aarch64 build runs make
        if (ctx.r_arch.len == 0) run.addArg("WIN=");
        if (std.mem.eql(u8, target, "test-Examples")) {
            run.addArg("TEST_DONTTEST=FALSE,srcdir=getwd()");
        }
        run.addArg(target);
        run.setName(b.fmt("make check: {s}", .{target}));
        run.setCwd(tests);
        run.setStdIn(.{ .bytes = "" });
        run.removeEnvironmentVariable("MY_TCLTK");
        run.removeEnvironmentVariable("TCL_LIBRARY");
        run.has_side_effects = true;
        run.step.dependOn(last);
        last = &run.step;
    }
    check.dependOn(last);
}

/// Like substFile, but with a caller-supplied `srcdir` (each generated
/// subdirectory Makefile needs its own — config.status computes these
/// per-output-file; we only ever generate two, so just override directly).
fn substFileTests(ctx: *Ctx, io: std.Io, rel: []const u8, srcdir_val: []const u8) ![]u8 {
    const old = ctx.subst.get("srcdir").?;
    try ctx.subst.put("srcdir", srcdir_val);
    const out = try substFile(ctx, io, rel);
    try ctx.subst.put("srcdir", old);
    return out;
}

// ----------------------------------------------------------------------
// helpers
// ----------------------------------------------------------------------

/// Locate the directory holding libflang_rt.runtime.a: the clang resource
/// dir, `$CONDA/lib/clang/<major>/lib/<subdir>/` (`$CONDA/Library/lib/
/// clang/...` on Windows). `<subdir>` is an LLVM triple on linux
/// (`x86_64-unknown-linux-gnu`) but plain `darwin` on macOS (verified by
/// listing flang-pixi's osx-arm64 flang-rt-zig package), so this globs
/// both levels — the same `lib/clang/*/lib/*/libflang_rt.runtime.a`
/// search zigbuild/tools/configure-only.sh uses for FLIBS — instead of
/// deriving a triple per platform. flang-pixi's docs/11 contract #2: the
/// runtime stays in the resource dir on every platform (its `$CONDA/lib`
/// copy is a convenience only), so this is the one place to look.
fn findFlangRt(b: *std.Build, io: std.Io, conda: []const u8, os: Os) ![]const u8 {
    const clang_root = switch (os) {
        .windows => b.fmt("{s}/Library/lib/clang", .{conda}),
        else => b.fmt("{s}/lib/clang", .{conda}),
    };
    var dir = std.Io.Dir.cwd().openDir(io, clang_root, .{ .iterate = true }) catch {
        return error.FlangRtNotFound;
    };
    defer dir.close(io);
    var it = dir.iterate();
    while (try it.next(io)) |ver| {
        if (ver.kind != .directory) continue;
        const lib_root = b.fmt("{s}/{s}/lib", .{ clang_root, ver.name });
        var lib_dir = std.Io.Dir.cwd().openDir(io, lib_root, .{ .iterate = true }) catch continue;
        defer lib_dir.close(io);
        var lit = lib_dir.iterate();
        while (try lit.next(io)) |sub| {
            if (sub.kind != .directory) continue;
            const cand = b.fmt("{s}/{s}", .{ lib_root, sub.name });
            std.Io.Dir.cwd().access(io, b.fmt("{s}/libflang_rt.runtime.a", .{cand}), .{}) catch continue;
            return cand;
        }
    }
    std.debug.print("error: libflang_rt.runtime.a not found under {s}/*/lib/* — is flang-rt-zig installed?\n", .{clang_root});
    return error.FlangRtNotFound;
}

fn newCMod(ctx: *const Ctx) *std.Build.Module {
    const m = ctx.b.createModule(.{
        .target = ctx.target,
        // Windows-only: .ReleaseSafe instead of .ReleaseFast (F7.1,
        // 2026-07-29 — real fix, not a diagnostic toggle). A genuine,
        // 100%-reproducible access violation (0xC0000005 in R.dll,
        // consistent fault offset across 5 separate reproductions) hits
        // every recursive front-end invocation on Windows (R CMD INSTALL
        // -> Rterm.exe -> a package's own configure script -> R.exe ->
        // another Rterm.exe — a real, common pattern: e.g. pak's
        // configure re-invokes R directly). Root-caused via Windows'
        // own crash log (Get-WinEvent) plus raw disassembly
        // (x86_64-w64-mingw32-objdump — R.dll ships with no symbol table
        // in ReleaseFast) to a null-pointer dereference immediately after
        // a call into a small local helper, in a pattern consistent with
        // an inlined TLS-access fast path (R.dll does import a real
        // native Windows TLS directory + TlsGetValue). Bisected by
        // optimize level rather than guessing further: .Debug and
        // .ReleaseSafe BOTH make the crash vanish entirely (0/1
        // reproductions each, tested with a real `install.packages
        // ("pak")` run) — pak's build gets all the way past the
        // recursive invocation and fails later on a real, unrelated
        // mbedtls/Windows-platform-detection compile error in its own
        // bundled zip library, identically under both. .Debug is too
        // slow/heavy to ship; .ReleaseSafe keeps optimizations and is a
        // real, shippable fix without needing to fully root-cause Zig's
        // exact ReleaseFast TLS-lowering behavior on the windows-gnu
        // target. Linux/macOS keep .ReleaseFast — this crash was never
        // observed there, and there's no reason to pay ReleaseSafe's
        // (bounds-checking, etc.) runtime cost where nothing is broken.
        .optimize = if (ctx.os == .windows) .ReleaseSafe else .ReleaseFast,
        .link_libc = true,
        .pic = true,
        .sanitize_c = .off,
        // No debug info in R's binaries, on every OS and in every
        // variant (the user, 2026-10-08: "D1: Strip Linux debug info";
        // fix-no-build-leftovers PLAN.md). R's own DWARF names no build
        // path (filePathFlags), but zig builds its runtime libraries
        // (compiler_rt, libc_nonshared, libc++) with the root module's
        // strip, and their DWARF names zig's lib dir and global cache. On
        // macOS the DWARF of R's code stays in the object files in zig's
        // cache, and the binary names those files (N_OSO entries,
        // absolute paths that zig's Mach-O linker writes as they are).
        // Size: ReleaseFast carries full DWARF otherwise (linux libR.so
        // 11.3 MiB, 3.3 MiB without). Windows too since b15-release F69:
        // with debug info, zig 0.17 links each DLL and EXE with -DEBUG
        // -PDB:<its zig cache dir>\<name>.pdb -BREPRO; the .pdb holds the
        // objects' random temporary names in zig's cache and the cache
        // directories of the output and the import libraries, lld's GUID
        // for it is a hash of it, and -BREPRO's PE timestamp a hash of the
        // binary with that GUID. So a relink into another cache directory
        // (zig's cache does that at random, F69) gave 20 other bytes, as
        // two builds in fresh caches did (I: the PE part of N15-4).
        // Stripped, a binary has no CodeView record and its timestamp is
        // the hash of its code alone. The .pdb was never installed.
        .strip = true,
    });
    // LDFLAGS from Makeconf: -L$CONDA/lib -Wl,-rpath,$CONDA/lib on every
    // link (addCondaLibPath skips the rpath half on Windows — see its
    // own doc comment).
    ctx.addCondaLibPath(m);
    return m;
}

/// R's application manifest for a Windows front-end, the source tree's
/// own file. gnuwin32 embeds one in every program it builds from
/// front-ends/: each .rc there names its manifest as resource 1 of type
/// RT_MANIFEST (CREATEPROCESS_MANIFEST_RESOURCE_ID), and with WIN=64
/// front-ends/Makefile picks rtico.o: Rterm64.manifest, rsico.o:
/// Rscript64.exe.manifest and rcico.o: Rcmd64.exe.manifest, which R.exe,
/// Rcmd.exe and Rfe.exe (bin/R.exe, bin/Rscript.exe) link. All three say
/// activeCodePage UTF-8 (R >= 4.2), longPathAware and SegmentHeap; Rterm's
/// and Rscript's also name common controls 6 and supportedOS. The code
/// page is what matters: without it a process's ANSI code page is the
/// system's (1252 on kappa), R's char file names are in it, and under a
/// path with a character outside it (kappa: C:\...\r ü中\) Rterm and
/// Rscript stop with "Fatal error: unable to open the base package"
/// (phase 7a's non-ASCII twin of the space path). zig embeds the file as
/// that same resource (Compile's win32_manifest), so no .rc is compiled
/// and the .rc files' icon and version resource stay out (cosmetic).
/// The 64 files' amd64 is the only Windows target's, x86_64.
fn winManifest(ctx: *const Ctx, name: []const u8) std.Build.LazyPath {
    return ctx.path(ctx.b.fmt("src/gnuwin32/front-ends/{s}", .{name}));
}

/// A "CMD dispatcher" front-end (R.exe or Rcmd.exe): both share the exact
/// same real gnuwin32 recipe (front-ends/Makefile: `<name>.o ../rhome.o
/// ../shext.o rcico.o rcmdfn.o Renviron.o`, rcico.o's manifest only, see
/// winManifest) — only the top-level `main()` differs (`front_c`: "R.c"
/// reads -h/--help/looks-for-a-"CMD"-token before falling into rcmdfn.c's
/// dispatch; "rcmd.c" is a one-liner that always dispatches straight in).
/// rhome.c/shext.c are NOT recompiled here — see the caller's own comment
/// on why (duplicate-symbol against libR's own exports).
fn winCmdFrontend(ctx: *Ctx, libR: *std.Build.Step.Compile, rgraphapp: *std.Build.Step.Compile, front_c: []const u8, name: []const u8) *std.Build.Step.Compile {
    const b = ctx.b;
    const mod = newCMod(ctx);
    mod.addIncludePath(ctx.geninc);
    mod.addIncludePath(ctx.path("src/include"));
    mod.addIncludePath(ctx.path("src/gnuwin32/fixed/h"));
    addCGroup(ctx, mod, "src/gnuwin32/front-ends", &.{front_c}, .{
        .extra = &.{"-I%S/src/gnuwin32"},
    });
    addCGroup(ctx, mod, "src/gnuwin32/front-ends", &.{"rcmdfn.c"}, .{
        // BINDIR = bin$(R_ARCH) (bin/x64 on x86_64, bin on aarch64) and
        // R_ARCH, as gnuwin32's front-ends: see the caller's own comment
        // (found via a real "system cannot find the path specified"
        // failure tracing rcmdfn.c's own Rterm.exe-launch path).
        .extra = &.{ "-I%S/src/gnuwin32", b.fmt("-DBINDIR=\"{s}\"", .{ctx.archSub("bin")}), ctx.archDefine() },
    });
    addCGroup(ctx, mod, "src/main", &.{"Renviron.c"}, .{
        .extra = &.{"-DRENVIRON_WIN32_STANDALONE"},
    });
    mod.linkLibrary(libR);
    mod.linkLibrary(rgraphapp);
    mod.linkSystemLibrary("shlwapi", .{ .use_pkg_config = .no });
    return b.addExecutable(.{
        .name = name,
        .root_module = mod,
        .win32_manifest = winManifest(ctx, "Rcmd64.exe.manifest"),
    });
}

/// Rfe.exe, installed as R_HOME/bin/R.exe and R_HOME/bin/Rscript.exe
/// (gnuwin32's front-ends/Makefile: `Rfe.exe: Rfe.o ../rhome.o ../shext.o
/// rcico.o rcmdfn.o Renviron.o`, `Rfe-LIBS = -lole32 -luuid`; rcico.o's
/// manifest only, as above). It runs bin\x64\Rscript.exe when its own name
/// ends in Rscript.exe or Rscript, else bin\x64\R.exe, with its arguments
/// (R_ARCH or --arch picks another arch directory). Unlike R.exe and
/// Rcmd.exe it does not link R.dll, which is in bin/x64, where the loader
/// does not look for a program in bin. So rhome.c and shext.c are compiled
/// in, as gnuwin32 does, and the Windows libraries are named here:
/// advapi32 (rhome.c's registry lookup), shell32 (shext.c's Documents
/// folder), user32 (MessageBox), ole32 and uuid. In a conda environment
/// that is not activated, R.dll's DLLs (<env>\Library\bin) are not on
/// PATH, so Rfe puts that directory on PATH first (patch 0016; b13-hosts
/// PLAN.md decision 4b): R.exe and Rscript.exe here start with no
/// activation, bin/x64's programs do not.
fn winRfe(ctx: *Ctx) *std.Build.Step.Compile {
    const b = ctx.b;
    const mod = newCMod(ctx);
    mod.addIncludePath(ctx.geninc);
    mod.addIncludePath(ctx.path("src/include"));
    mod.addIncludePath(ctx.path("src/gnuwin32/fixed/h"));
    // R_ARCH="x64": Rfe.c's default arch directory, bin\x64 (Rfe is built
    // on x86_64 only, as gnuwin32 builds it only with an R_ARCH). rcmdfn.c as
    // in winCmdFrontend; Rfe calls only its argument quoting.
    addCGroup(ctx, mod, "src/gnuwin32/front-ends", &.{ "Rfe.c", "rcmdfn.c" }, .{
        .extra = &.{ "-I%S/src/gnuwin32", b.fmt("-DBINDIR=\"{s}\"", .{ctx.archSub("bin")}), ctx.archDefine() },
    });
    addCGroup(ctx, mod, "src/gnuwin32", &.{ "rhome.c", "shext.c" }, .{});
    addCGroup(ctx, mod, "src/main", &.{"Renviron.c"}, .{
        .extra = &.{"-DRENVIRON_WIN32_STANDALONE"},
    });
    for ([_][]const u8{ "advapi32", "shell32", "user32", "ole32", "uuid" }) |l| {
        mod.linkSystemLibrary(l, .{ .use_pkg_config = .no });
    }
    return b.addExecutable(.{
        .name = "Rfe",
        .root_module = mod,
        .win32_manifest = winManifest(ctx, "Rcmd64.exe.manifest"),
    });
}

/// etc/Rcmd_environ on Windows: gnuwin32's file, then r-zig's lines. R
/// CMD (rcmdfn.c) reads it before every subcommand, so what it sets is in
/// the environment of package builds (R CMD INSTALL, install.packages())
/// and nowhere else. Renviron expands a nested default only when it is a
/// whole ${...} term, hence the R_ZIG_ helpers, as in etc/Renviron.
///   - PATH: R's own installer line, which R's file ships commented out
///     with Rtools' directories (R_RTOOLS45_PATH), with the build-tools
///     group's usr/bin in Rtools' place (feat-standalone-toolchain B25):
///     the sh, make and the rest R's makefiles run (busybox-w32, GNU make,
///     zip and pkgconf, built with zig; b15 decision ND-D1 a) come first,
///     unless R_CUSTOM_TOOLS_PATH names others, as R intends: another
///     userland, such as Rtools45's or Git for Windows' usr\bin (r-zig
///     ships no MSYS2 path since build 15, b15 ND-D1 e). rcmdfn.c then puts
///     R_HOME/bin$(R_ARCH) before it. One line on every channel: a conda env's
///     r-zig-build-tools, the standalone build-tools archive and the
///     r-zig-build-tools wheel all put the tools in R_HOME/bin/toolchain/usr/bin.
///     A missing directory is harmless: a tree without the group keeps the
///     tools already on PATH (Rtools). After it the extras group's
///     cmake/bin (feat-extras-group): a package's configure or makefile
///     runs plain `cmake`; absent in a conda env, whose own cmake
///     (r-zig-extras' dependency, Library/bin) is on PATH already. Last the
///     build tools of the env R_ZIG_TOOLCHAIN_ENV names (build 13; its
///     r-zig-build-tools' since build 15, ND-D4 a, as etc/Renviron on
///     unix and base's Rprofile in sessions, patch 0014), through
///     R_ZIG_TOOLCHAIN_ROOT, whose default is R's own env,
///     R_ZIG_ENV_ROOT (R_HOME/../../..): Renviron.c's subterm gives "" for
///     an unset variable without a default, and the entry was then a
///     directory at the root of the current drive
///     (chore-review-consistency B2). Both are quoted, so a Windows path
///     with backslashes in R_ZIG_TOOLCHAIN_ENV keeps them.
///     Last R_HOME/bin/toolchain itself (b16, B16-D57), as Rtools puts
///     its compiler dir on PATH: a package's bundled makefile that runs
///     gcc or ar by name (rhdf5filters' streamvbyte: CC99:=gcc) finds
///     rzig's. Its names (ar, as, dlltool, gcc, g++, nm, objdump, ranlib,
///     strip, windres, rzig, zig-*) shadow nothing: only dlltool is also
///     in usr/bin, which comes first.
///     R_CUSTOM_TOOLS_PATH replaces all four. B25's line names R_HOME
///     inside the default, which would stay unexpanded, hence
///     R_ZIG_TOOLS_PATH. Until build 14 the MSYS2 tools were the default,
///     and the line also named R's env's own MSYS dir, R_HOME/../../usr/bin
///     (<env>/Library/usr/bin, the m2 packages'), right after the group's,
///     so that Git for Windows' MSYS tools earlier on PATH could not
///     shadow them (PHASE7 F2 b). The native tools need no such entry:
///     GNU make for Windows starts a recipe's program from its own
///     directory first, and busybox's sh runs its applets itself.
///   - BB_OVERRIDE_APPLETS: busybox's sh runs an applet before a program
///     of the same name on PATH, and its ar applet knows x, p, t and r
///     only, so a makefile line through sh (`cd d && ar rcs x.a x.o`)
///     failed on `rcs` with bin/toolchain on PATH too. busybox-w32 reads
///     the variable as names before a ';' always overridden and names
///     after it overridden when a program of that name is on PATH
///     (libbb/appletlib.c, prefer_applet): ";ar" yields to
///     bin/toolchain's ar.exe and keeps the applet where PATH has no ar
///     (R_CUSTOM_TOOLS_PATH without it). ar is the only applet name among
///     bin/toolchain's (b16, B16-D57b). A value in the environment is
///     kept, ";ar" appended (an unset one expands to ""); a nested R CMD
///     appends it again, which changes nothing. Only "-" and "+" alone
///     lose their meaning (they must be the whole value).
///   - CMAKE_GENERATOR: CMake builds of a package's bundled library
///     (RcppParallel's TBB, Rhdf5lib's HDF5 through biocmake) pass no -G,
///     and conda-forge's cmake then picks NMake Makefiles ("make: invalid
///     option -- ?"). Unix Makefiles are makefiles for make and sh, which
///     R runs packages' own makefiles with, with C:/ paths, which GNU make
///     for Windows reads (b14-l4 D4, F17); MSYS Makefiles, the default
///     until build 14, write /C/ paths for MSYS2's make (an MSYS2 userland
///     in R_CUSTOM_TOOLS_PATH wants CMAKE_GENERATOR="MSYS Makefiles").
///   - CONFIG_SHELL: sh, the build tools' (busybox's), for autoconf
///     configure scripts that look for a better shell (b14-l4 D5, patch
///     0018's opt-in in build 14).
///   - RC: CMake compiles a .rc file (TBB's) with RC, else a windres on
///     PATH, where there is none; R's is rzig's windres.exe beside gcc.exe
///     (binutils.zig: zig rc, which preprocesses itself, so no RCFLAGS
///     names a preprocessor any more; until feat-win-zig-binutils GNU
///     windres, which looked for gcc by name, and RCFLAGS named rzig's).
///   - UserNM: R CMD check reads compiled objects' symbol tables with
///     UserNM, else an nm on PATH (tools' sotools.R), and PATH has none;
///     rzig's nm.exe, as RC names its windres (feat-standalone-toolchain
///     PHASE7 open point H a).
///   - PKG_CONFIG_PATH: the build-tools group's pkg-config is pkgconf,
///     built from source (zigbuild/toolchain/pkgconf.zig), whose own
///     search path is beside it (usr/lib/pkgconfig, empty). The default
///     is R's env's Library/lib/pkgconfig and Library/share/pkgconfig
///     (R_HOME/../..), where a conda env's libraries put their .pc files:
///     conda-forge's pkg-config, whose activation set PKG_CONFIG_PATH, is
///     no longer a dependency (AMENDMENTS Am2, Am3 b). pkgconf derives
///     each package's prefix from its .pc file's place. In the standalone
///     tree it names <top>/Library/lib/pkgconfig, which does not exist.
///   - CMAKE_TOOLCHAIN_FILE: etc/r-zig.cmake (cmakeToolchain), as
///     etc/Renviron sets it on unix: CMake searches R's env (<env>/Library)
///     and R_ZIG_EXTRA_ENV's <root>/Library first. The extras group's
///     cmake.exe does not search them by itself (chore-release-11 finding
///     28: Rhdf5lib found no OpenSSL).
///   - zig-libs (libs-zig-pixi DESIGN 7, item 2): libs-zig-pixi's zig-*
///     conda packages (zig-gdal, zig-proj, zig-abseil, ...) install static
///     libraries into <env>/Library/zig-libs/<triple> (zigLibsTriple),
///     R_ZIG_LIBS. Its lib/pkgconfig leads PKG_CONFIG_PATH whatever the
///     environment set (stress.R sets one), so a package's pkg-config
///     finds the zig-built gdal.pc before conda-forge's MSVC one; rzig's
///     environment.zig puts its include/ and lib/ first too. It also leads
///     the PKG_CONFIG_LIBDIR default, which is searched after
///     PKG_CONFIG_PATH: s2's Makevars.win runs pkg-config with
///     PKG_CONFIG_PATH set to its own tools/pkgconfig, whose absl_s2.pc
///     then finds zig-abseil's absl_*.pc there. R_TOOLS_SOFT defaults to
///     it: Makeconf.win has `R_TOOLS_SOFT ?= $(LOCAL_SOFT)` (empty), so
///     the environment's value wins, and sf, terra and gdalraster copy
///     $(R_TOOLS_SOFT)/share/gdal and share/proj, which zig-gdal and
///     zig-proj ship. Without zig-* packages the directory does not exist:
///     pkgconf skips a missing directory, and R_TOOLS_SOFT was empty
///     before. LOCAL_SOFT defaults to it too, as on CRAN, where it
///     names the library tree (Rtools45's x86_64-w64-mingw32.static.posix)
///     and packages read it: jpeg 0.1-11's configure.win asks
///     `make -f Makeconf print VAR=LOCAL_SOFT` for its include and lib
///     directories and fails on the empty value (r-zig build 12, win-64;
///     libs-zig-pixi's zig-libjpeg). Makeconf.win turns it into
///     LOCAL_CPPFLAGS=-I"$(LOCAL_SOFT)/include" on every compile and
///     LOCAL_LIBS=-L"$(LOCAL_SOFT)/lib": rzig turns an -I under zig-libs
///     into -idirafter and drops LOCAL_LIBS' missing lib/x64
///     (windows.demoteZigLibs), where its environment
///     flags already put zig-libs' include/, and none of the published
///     zig-* packages' headers has a name of zig's MinGW or libc++ headers
///     (b13-fixes finding F7). It was empty only to keep CRAN's Rtools45
///     sysroot out of the -I (feat-winarm-gaps W5, finding 22), a tree
///     stress.R used until build 14 (b14-rhtslib). A nested R CMD reads the file again and prepends the
///     directory once more, which only repeats a search. Renviron expands
///     a nested default only when it is one whole ${...} term, hence
///     R_ZIG_PKG_CONFIG_LIBDIR.
/// CMAKE_GENERATOR, CONFIG_SHELL, RC, UserNM, PKG_CONFIG_PATH's tail,
/// PKG_CONFIG_LIBDIR, R_TOOLS_SOFT, LOCAL_SOFT and CMAKE_TOOLCHAIN_FILE
/// are defaults:
/// one set in the environment wins (`${VAR-default}`), in double quotes:
/// unquoted, R's environ reader (Renviron.c) takes each `\` of the
/// expanded value as an escape, and a user's `C:\x\nm.exe` or
/// PKG_CONFIG_PATH arrived as `C:xnm.exe` (kappa, 2026-11-09). The first three were tested in
/// stress round 1 on kappa with these values in the environment
/// (feat-stress-suite stress/results/2026-10-08.md, T3).
fn rcmdEnviron(ctx: *const Ctx, io: std.Io) ![]u8 {
    const b = ctx.b;
    const src = try readSrcFile(ctx, io, "src/gnuwin32/fixed/etc/Rcmd_environ");
    // R's file has CRLF line ends; ours follow it.
    const eol = if (std.mem.indexOf(u8, src, "\r\n") != null) "\r\n" else "\n";
    var out = std.ArrayList(u8).empty;
    try out.appendSlice(b.allocator, src);
    const zig_libs = zigLibsTriple(.windows, ctx.target.result.cpu.arch);
    for ([_][]const u8{
        "## r-zig: libs-zig-pixi's zig-* static libraries (zig-libs), when installed.",
        b.fmt("R_ZIG_LIBS=${{R_HOME}}/../../zig-libs/{s}", .{zig_libs}),
        "## r-zig: the build tools first on PATH (feat-standalone-toolchain B25): R's",
        "## installer line, with the build-tools group's usr/bin in Rtools' place",
        "## (busybox-w32, GNU make, zip, pkgconf), then the extras group's cmake, then the",
        "## build tools of the env R_ZIG_TOOLCHAIN_ENV names (unset or empty: R's own env's,",
        "## R_ZIG_ENV_ROOT); R_CUSTOM_TOOLS_PATH replaces the three (an MSYS2 userland).",
        "## Then zig-libs' bin (zig-protobuf's protoc, which protolite calls by name;",
        "## b14 libs request).",
        "R_ZIG_ENV_ROOT=${R_HOME}/../../..",
        "R_ZIG_TOOLCHAIN_ROOT=\"${R_ZIG_TOOLCHAIN_ENV:-${R_ZIG_ENV_ROOT}}\"",
        "## Last bin/toolchain itself (gcc, g++, ar, ...), as Rtools' compiler dir: a",
        "## package's own makefile that runs gcc or ar by name finds them (b16, B16-D57).",
        "R_ZIG_TOOLS_PATH=\"${R_HOME}/bin/toolchain/usr/bin;${R_HOME}/bin/toolchain/cmake/bin;${R_ZIG_TOOLCHAIN_ROOT}/Library/lib/R/bin/toolchain/usr/bin;${R_HOME}/bin/toolchain\"",
        "PATH=\"${R_CUSTOM_TOOLS_PATH:-${R_ZIG_TOOLS_PATH}};${R_ZIG_LIBS}/bin;${PATH}/\"",
        "## r-zig: busybox's sh runs its own ar applet (x, p, t, r only) before an ar.exe",
        "## on PATH; after the ';' an applet yields to a program of its name on PATH",
        "## (bin/toolchain's ar.exe), else stays. A value set in the environment is kept",
        "## (b16, B16-D57b).",
        "BB_OVERRIDE_APPLETS=\"${BB_OVERRIDE_APPLETS};ar\"",
        "## r-zig: CMake for packages that build a bundled library with it: makefiles for",
        "## the build tools' make and sh (an MSYS2 userland wants MSYS Makefiles).",
        "CMAKE_GENERATOR=\"${CMAKE_GENERATOR-Unix Makefiles}\"",
        "## r-zig: the build tools' sh for autoconf scripts that look for a better shell.",
        "CONFIG_SHELL=\"${CONFIG_SHELL-sh}\"",
        "R_ZIG_RC=${R_HOME}/bin/toolchain/windres.exe",
        "RC=\"${RC-${R_ZIG_RC}}\"",
        "## r-zig: R CMD check reads objects' symbols with UserNM, else nm on PATH.",
        "R_ZIG_NM=${R_HOME}/bin/toolchain/nm.exe",
        "UserNM=\"${UserNM-${R_ZIG_NM}}\"",
        "## r-zig: pkgconf's search path: zig-libs' .pc files first, always; then the",
        "## one set in the environment, else R's env's .pc files.",
        "R_ZIG_PKG_CONFIG_PATH=${R_HOME}/../../lib/pkgconfig;${R_HOME}/../../share/pkgconfig",
        "PKG_CONFIG_PATH=\"${R_ZIG_LIBS}/lib/pkgconfig;${PKG_CONFIG_PATH-${R_ZIG_PKG_CONFIG_PATH}}\"",
        "## r-zig: pkgconf's default path, unless set: zig-libs', then R's env's (what a",
        "## package that sets PKG_CONFIG_PATH itself still finds: s2's Makevars.win).",
        "R_ZIG_PKG_CONFIG_LIBDIR=${R_ZIG_LIBS}/lib/pkgconfig;${R_ZIG_PKG_CONFIG_PATH}",
        "PKG_CONFIG_LIBDIR=\"${PKG_CONFIG_LIBDIR-${R_ZIG_PKG_CONFIG_LIBDIR}}\"",
        "## r-zig: Makeconf's R_TOOLS_SOFT (?= LOCAL_SOFT), unless set: zig-libs",
        "## (sf, terra and gdalraster copy its share/gdal and share/proj).",
        "R_TOOLS_SOFT=\"${R_TOOLS_SOFT-${R_ZIG_LIBS}}\"",
        "## r-zig: Makeconf's LOCAL_SOFT (?= empty), unless set: zig-libs, CRAN's meaning",
        "## (the library tree; jpeg's configure.win reads it). rzig turns its -I into",
        "## -idirafter, so its headers never shadow zig's MinGW and libc++ ones.",
        "LOCAL_SOFT=\"${LOCAL_SOFT-${R_ZIG_LIBS}}\"",
        "## r-zig: CMake's default toolchain file: it searches R's env and R_ZIG_EXTRA_ENV's first.",
        "R_ZIG_CMAKE_TOOLCHAIN_FILE=${R_HOME}/etc/r-zig.cmake",
        "CMAKE_TOOLCHAIN_FILE=\"${CMAKE_TOOLCHAIN_FILE-${R_ZIG_CMAKE_TOOLCHAIN_FILE}}\"",
        "## r-zig: autoconf's site file, unless one is set: the build type, .exe programs,",
        "## lld as a GNU ld and the toolchain's ar (etc/config.site; b17, ND-8). And the",
        "## Windows PATH separator autoconf would otherwise take as ':'.",
        "R_ZIG_CONFIG_SITE=${R_HOME}/etc/config.site",
        "CONFIG_SITE=\"${CONFIG_SITE-${R_ZIG_CONFIG_SITE}}\"",
        "PATH_SEPARATOR=\"${PATH_SEPARATOR-;}\"",
    }) |line| {
        try out.appendSlice(b.allocator, line);
        try out.appendSlice(b.allocator, eol);
    }
    try rustEnv(ctx, &out, eol);
    return out.items;
}

/// autoconf's site file for R CMD on Windows (etc/config.site, named by
/// etc/Rcmd_environ's CONFIG_SITE; b17, ND-8; the just-works lane's F59 and
/// F61): what a configure under busybox's sh cannot find out. The build
/// type, which config.guess would take from uname (now MINGW64_NT, as
/// MSYS2's: busybox patch 0005), here also for a configure that runs no
/// config.guess; .exe as the programs' extension (the shell's file test
/// does not see grep.exe as grep); lld as a GNU ld for libtool; and the
/// toolchain's ar, before busybox's ar applet. Each only when the package
/// or the user has not set it. In Rgraphviz's bundled Graphviz this is
/// what five hand steps did; Rmpfr, the other autoconf configure among
/// the top CRAN packages, loads it harmlessly (F61).
fn configSite(arch: std.Target.Cpu.Arch) []const u8 {
    return switch (arch) {
        .aarch64 => configSiteFor("aarch64-w64-mingw32"),
        else => configSiteFor("x86_64-w64-mingw32"),
    };
}

fn configSiteFor(comptime build_triple: []const u8) []const u8 {
    return "# r-zig: autoconf's site file for R CMD on Windows (etc/Rcmd_environ's CONFIG_SITE)\n" ++
        "ac_executable_extensions=.exe\n" ++
        "test -n \"$build_alias\" || ac_cv_build=" ++ build_triple ++ "\n" ++
        "lt_cv_prog_gnu_ld=yes\n" ++
        "test -n \"$AR\" || AR=\"$R_HOME/bin/toolchain/ar.exe\"\n";
}

/// Rust's names for R's platform, the host triples of a rustc that builds
/// R's packages (rustEnv). Windows: x86_64-pc-windows-gnu and
/// x86_64-pc-windows-gnullvm, rustup's two MinGW hosts and the two a
/// package asks for with --target (rextendr's template and gifski: gnullvm
/// when R_COMPILED_BY says clang, as r-zig's does; savvy's template, tok
/// and string2path: gnu; b15-langs F21); aarch64-pc-windows-gnullvm,
/// Rust's only MinGW target on ARM64 (F26). Never *-pc-windows-msvc,
/// conda-forge's Windows rustc: rzig is no MSVC-flavor linker and zig ships
/// no MSVC libraries, so an MSVC host keeps its own linker (F15).
fn rustTargets(os: std.Target.Os.Tag, arch: std.Target.Cpu.Arch) []const []const u8 {
    const a64 = arch == .aarch64;
    return switch (os) {
        .linux => if (a64) &.{"aarch64-unknown-linux-gnu"} else &.{"x86_64-unknown-linux-gnu"},
        .macos => if (a64) &.{"aarch64-apple-darwin"} else &.{"x86_64-apple-darwin"},
        .windows => if (a64) &.{"aarch64-pc-windows-gnullvm"} else &.{ "x86_64-pc-windows-gnu", "x86_64-pc-windows-gnullvm" },
        else => &.{},
    };
}

/// Rust under R CMD (b15-langs, decisions Q1 A, Q2 A, Q3 A; first form
/// b15-stress ST4): etc/Renviron's (unix, finalRenviron) and
/// etc/Rcmd_environ's (Windows, rcmdEnviron) lines that make rzig cargo's
/// linker for R's platform (CARGO_TARGET_<TRIPLE>_LINKER: build scripts,
/// proc-macros, a cdylib) and cc-rs's C and C++ compilers and archiver
/// (CC_<triple>, CXX_<triple>, AR_<triple>, which cc-rs reads before CC,
/// CXX and AR), so every link and every C and C++ compile of a package's
/// cargo build is R's; rzig's rust.zig takes rustc's and cc-rs's words.
/// Per Rust host triple of R's platform (rustTargets):
///   R_ZIG_CC, R_ZIG_CXX, R_ZIG_AR       R's tools (zig-cc, zig-cxx,
///                                       zig-ar; Windows gcc.exe, g++.exe,
///                                       ar.exe), helpers: R's reader
///                                       expands a nested default only as
///                                       one whole ${...} term
///   CARGO_TARGET_<T>_LINKER=${R_ZIG_CARGO_LINKER-${R_ZIG_CC}}
///   CC_<t>=${R_ZIG_CARGO_CC-${R_ZIG_CC}}, CXX_<t>, AR_<t> likewise
///   MACOSX_DEPLOYMENT_TARGET=13.0       macOS: R's floor (floors.macos),
///                                       which rzig's -target says for
///                                       every object it makes already;
///                                       rustc builds its own objects for
///                                       it, cc-rs passes the same
///                                       -mmacosx-version-min (its default
///                                       is 11.0 on arm64, 10.7 on
///                                       x86_64), and CMake takes it as
///                                       its deployment target (F6)
/// Unconditional: R's reader assigns every line (Renviron.c's setenv with
/// overwrite), so a CARGO_TARGET_<T>_LINKER that conda-forge rust's
/// activation set (x86_64-conda-linux-gnu-cc) or a user set before R
/// started is replaced (R1, F1). The opt-out is R_ZIG_CARGO_LINKER,
/// R_ZIG_CARGO_CC, R_ZIG_CARGO_CXX and R_ZIG_CARGO_AR, each naming the tool
/// to use instead, one tool at a time (F8): unset, R's tool; set to a
/// command, that command. Never empty, on any OS: unix's bin/Rcmd sources
/// etc/Renviron with sh first (patch 0008), which exports the variable
/// empty, and R's reader then skips the line, so cargo or cc-rs gets an
/// empty name under R CMD (in a plain R session the line is skipped and the
/// earlier value stays): cargo passes rustc `-C linker=` with no name and
/// every link stops ("couldn't extract file stem from specified linker"),
/// and cc-rs takes an empty name as unset and runs its own default (cc,
/// c++, ar); Windows' Rcmd_environ line is quoted, so R's
/// reader writes `""`, and Rcmd's putenv with an empty value removes the
/// variable (R 4.6.1 src/main/Renviron.c's Putenv, under
/// RENVIRON_WIN32_STANDALONE; src/gnuwin32/fixed/h/config.h's
/// HAVE_PUTENV_UNSET2), so cargo or cc-rs falls back to its own default,
/// not to the value set before R CMD started. R's reader has no
/// conditional, so no 0/1 switch can choose between R's value and the
/// environment's: a user who wants conda's linker names it
/// (R_ZIG_CARGO_LINKER=$CARGO_TARGET_..._LINKER before R starts). cc-rs
/// reads <TOOL>_<triple> before <TOOL>_<triple with _ for ->; only the
/// second is set: GNU make (4.4.1, R CMD INSTALL's) does not pass a
/// variable whose name has a `-` to its recipes, so the first never reaches
/// a cargo a Makevars runs, whoever set it, and bin/Rcmd's sh takes such a
/// line of etc/Renviron for a command ("not found" on every R CMD; F9).
/// Rcmd_environ quotes a value with a default, as rcmdEnviron does; it
/// reaches R CMD only, so a cargo an R session starts on Windows
/// (rextendr's rust_source()) keeps cargo's own linker (b15-langs F23):
/// under rustup's gnu host rust-mingw's gcc, whose images import
/// msvcrt.dll, not R's UCRT (F18). etc/x64/Makevars.site's CARGO_LINKER
/// takes R_ZIG_CARGO_LINKER too (installWindowsCompilerContract).
fn rustEnv(ctx: *const Ctx, out: *std.ArrayList(u8), eol: []const u8) !void {
    const b = ctx.b;
    const t = ctx.target.result;
    const win = t.os.tag == .windows;
    const targets = rustTargets(t.os.tag, t.cpu.arch);
    if (targets.len == 0) return;
    const q = if (win) "\"" else "";
    const tools = [_]struct { env: []const u8, name: []const u8 }{
        .{ .env = "CC", .name = if (win) "gcc.exe" else "zig-cc" },
        .{ .env = "CXX", .name = if (win) "g++.exe" else "zig-cxx" },
        .{ .env = "AR", .name = if (win) "ar.exe" else "zig-ar" },
    };
    try out.appendSlice(b.allocator, b.fmt("## r-zig: Rust. cargo links build scripts, proc-macros and cdylibs with R's C compiler, and cc-rs compiles a crate's C and C++ with R's compilers and archiver; R_ZIG_CARGO_LINKER, R_ZIG_CARGO_CC, R_ZIG_CARGO_CXX and R_ZIG_CARGO_AR name other tools (unset: R's; not empty).{s}", .{eol}));
    for (tools) |tool| {
        try out.appendSlice(b.allocator, b.fmt("R_ZIG_{s}=${{R_HOME}}/bin/toolchain/{s}{s}", .{ tool.env, tool.name, eol }));
    }
    for (targets) |name| {
        const lower = try b.allocator.dupe(u8, name);
        std.mem.replaceScalar(u8, lower, '-', '_');
        const upper = try std.ascii.allocUpperString(b.allocator, lower);
        try out.appendSlice(b.allocator, b.fmt("CARGO_TARGET_{s}_LINKER={s}${{R_ZIG_CARGO_LINKER-${{R_ZIG_CC}}}}{s}{s}", .{ upper, q, q, eol }));
        for (tools) |tool| {
            try out.appendSlice(b.allocator, b.fmt("{s}_{s}={s}${{R_ZIG_CARGO_{s}-${{R_ZIG_{s}}}}}{s}{s}", .{ tool.env, lower, q, tool.env, tool.env, q, eol }));
        }
    }
    if (t.os.tag == .macos) {
        try out.appendSlice(b.allocator, b.fmt("## r-zig: R's macOS floor for rustc's objects, cc-rs's flags and CMake's deployment target.{s}", .{eol}));
        try out.appendSlice(b.allocator, b.fmt("MACOSX_DEPLOYMENT_TARGET={s}{s}", .{ floors.majorMinor(floors.macos), eol }));
    }
}

/// The directory below <env>/zig-libs (Windows: <env>/Library/zig-libs)
/// that libs-zig-pixi's zig-* packages install into for `os` on `arch`:
/// rzig's target.zigLibs, the one table (b16 T9; libs D181-D190).
fn zigLibsTriple(os: Os, arch: std.Target.Cpu.Arch) []const u8 {
    const o: rzig_ctx_os = switch (os) {
        .linux => .linux,
        .macos => .macos,
        .windows => .windows,
    };
    return rzig_target.zigLibs(o, if (arch == .aarch64) .aarch64 else .x86_64).?;
}

/// rzig into R_HOME/bin/toolchain under the names Makeconf uses
/// (feat-no-host-paths F3): one binary, a copy per name, dispatching on
/// the name it was started as, and beside them the object rzig adds to
/// links (rzig_build.linkObject: linux's dso_fini.o, Windows' cfguard.o
/// on x86_64 and clear_cache.o on aarch64, where CFG needs no stub;
/// feat-r-home-link-objects). They are the only files directly in that
/// directory: the toolchain groups' files sit in its subdirectories
/// (feat-standalone-toolchain B19, B30). On linux the base also has
/// libstdcxx-shim/, the two headers libstdc++ needs with zig's glibc
/// headers (rzig's libstdcxx.zig; feat-linux-libstdcxx) and cxx_libcxx.o, the
/// C++ runtime marker (rzig's build.zig markerObject; b16 T9). The base carries them on every
/// channel: the base archive, r-zig-slim and the r-zig wheel (B19). The
/// groups' packages hold only subdirectories (B28, B29). The compile
/// preflight (patch 0009, install.R) runs its check mode by the name of
/// CC, zig-cc on unix and gcc.exe on Windows (B26 a). R CMD runs rzig
/// itself for `R CMD config` (patch 0010, feat-config-rzig).
///   unix:    zig-cc, zig-cxx (CC/CXX/OBJC/OBJCXX), zig-fc (FC), zig-ar,
///            zig-ranlib, and rzig itself (`rzig build`, `rzig def`:
///            feat-zig-pkg-build; `rzig config`)
///   Windows: gcc.exe, g++.exe (Makeconf.win's $(BINPREF)gcc.exe and
///            g++.exe: CMake takes R CMD config CC only when it names an
///            existing file, stress round 1's RcppParallel and Rhdf5lib),
///            zig-fc.exe (FC, which names it without .exe), zig-ar.exe and
///            zig-ranlib.exe (AR and RANLIB, through rzig as on unix, B43),
///            gcc-ar.exe and gcc-ranlib.exe (the AR and RANLIB of
///            Makeconf.win's LTO block, B43; rzig's name map serves them
///            as zig-ar and zig-ranlib), ar.exe and ranlib.exe (served
///            the same way: CMake looks for ar and ranlib in the C
///            compiler's directory before PATH, and packages hand it R
///            CMD config CC, gcc.exe here; without them a CMake-built
///            static library has no archiver, CMAKE_AR-NOTFOUND, where
///            MinGW's ar.exe was before phase 3). No extensionless zig-cc
///            or zig-cxx (B26 a): the preflight looked for zig-cc on every
///            OS until it ran the check mode, which gcc.exe takes. A real
///            PE executable is what R's Windows system() can run: it
///            resolves a bare command name by appending ".exe" only, never
///            through PATHEXT (found on kappa: `system("gcc --version")`
///            reached an unrelated gcc.exe on PATH). nm.exe, objdump.exe,
///            strip.exe, dlltool.exe, windres.exe and as.exe: the binutils
///            Makeconf.win names through $(BINPREF) (NM, OBJDUMP, STRIP_*,
///            DLLTOOL, RESCOMP), Rcmd_environ's UserNM and RC, and what
///            CMake finds beside gcc.exe, rzig's own (binutils.zig; until
///            feat-win-zig-binutils conda-forge's MinGW binutils in the
///            build-tools group's bin/toolchain/binutils/, B24).
/// rustc's dlltool.exe in the build-tools group's usr/bin (Rcmd_environ's
/// PATH; b15-langs Q2 A) is rzig too, which the toolchain build compiles
/// and installs (zigbuild/toolchain/build.zig's installDlltool; backlog
/// N15-17): the R tree has no usr/.
/// Before rzig these were bash scripts (toolchain/), and on Windows a C
/// forwarder that ran them through the env's bash; rzig needs neither
/// bash nor CONDA_PREFIX to compile.
/// R CMD's own tools on linux and macOS, under R_HOME: reduced or
/// r-zig-specific programs that R CMD's processes find first on PATH
/// (etc/Rcmd_environ, unixRcmdEnvironText) and plain R sessions do not
/// (wave 18 decision D2 b): rzig as patch, and the build-tools group's
/// pkgconf as pkgconf and pkg-config, which the toolchain build compiles
/// and installs beside it (zigbuild/toolchain/pkgconf.zig; wave 19 G12,
/// W18-MS-D5 a).
const rcmd_tools_dir = "bin/toolchain/rcmd";

fn installRzig(ctx: *const Ctx) *std.Build.Step {
    const b = ctx.b;
    const step = b.step("install-rzig", "Install rzig into R_HOME/bin/toolchain");
    const names: []const []const u8 = switch (ctx.os) {
        // nm.exe ... as.exe: Windows' binutils, rzig's own names
        // (binutils.zig; feat-win-zig-binutils), which Makeconf.win's
        // $(BINPREF) names and CMake finds beside gcc.exe
        .windows => &.{ "gcc.exe", "g++.exe", "zig-fc.exe", "zig-ar.exe", "zig-ranlib.exe", "gcc-ar.exe", "gcc-ranlib.exe", "ar.exe", "ranlib.exe", "nm.exe", "objdump.exe", "strip.exe", "dlltool.exe", "windres.exe", "as.exe", "rzig.exe" },
        else => &.{ "zig-cc", "zig-cxx", "zig-fc", "zig-ar", "zig-ranlib", "rzig" },
    };
    for (names) |n| {
        step.dependOn(&b.addInstallFileWithDir(ctx.rzig, ctx.rhomeInstallDir("bin/toolchain"), n).step);
    }
    // linux and macOS: rzig as patch (patch_applet.zig, wave 18 G7) in
    // bin/toolchain/rcmd, R CMD's own tools, which etc/Rcmd_environ puts
    // first on its PATH and no plain session has (decision D2 b);
    // Windows keeps busybox's patch
    if (ctx.os != .windows) step.dependOn(&b.addInstallFileWithDir(ctx.rzig, ctx.rhomeInstallDir(rcmd_tools_dir), "patch").step);
    if (ctx.rzig_object) |o| step.dependOn(&b.addInstallFileWithDir(o.file, ctx.rhomeInstallDir("bin/toolchain"), o.name).step);
    // linux: the C++ runtime marker rzig adds to libc++ C++ links (rzig's
    // build.zig markerObject; b16 T9, B16-D54)
    if (ctx.rzig_marker) |o| step.dependOn(&b.addInstallFileWithDir(o.file, ctx.rhomeInstallDir("bin/toolchain"), o.name).step);
    // linux: libstdc++'s two shim headers (libstdcxx.zig), R's base
    if (ctx.rzig_shim) |d| step.dependOn(&b.addInstallDirectory(.{ .source_dir = d, .install_dir = ctx.rhomeInstallDir("bin/toolchain"), .install_subdir = rzig_build.shim_dir }).step);
    // `rzig build`'s tier-2 root (feat-zig-pkg-build): build_t2.zig adds a
    // package's own src/build.zig, and rpkg.zig is the helper its rbuild
    // receives. Tier 1 has no root: rzig builds it (tier1.zig).
    for ([_][]const u8{ "build_t2.zig", "rpkg.zig" }) |n| {
        step.dependOn(&b.addInstallFileWithDir(b.path(b.fmt("zigbuild/rpkg/{s}", .{n})), ctx.rhomeInstallDir("share/zig/rpkg"), n).step);
    }
    return step;
}

/// Every shared lib/module/package .so in this build (base packages and
/// modules link libR, as R's shlib.mk does: newPkgMod, wave2-compat M-14;
/// other undefined symbols still resolve at runtime, "zig allows
/// undefined symbols in shared libs" on ELF/linux, verified). Mach-O's
/// lld backend does NOT tolerate that by default (link fails with "undefined symbol" on every
/// R API call packages make) — the real macOS make build's Makeconf
/// carries `-undefined dynamic_lookup` on every SHLIB_LDFLAGS/DYLIB_LDFLAGS
/// for exactly this; `linker_allow_shlib_undefined` is zig's equivalent
/// knob (found via FINALIZATION.md F5.1's first real build attempt, not
/// anticipated in the spec).
fn addSharedLib(ctx: *const Ctx, name: []const u8, mod: *std.Build.Module) *std.Build.Step.Compile {
    ctx.addSdkPaths(mod); // last: every caller has added its -L dirs by now
    // Windows: a DLL without a .def file exports every global symbol (LLD's MinGW
    // auto-export) except the C runtime's, which LLD knows by their GNU
    // object names (dllcrt2.o), not zig's (dllcrt2.obj). So the DLL's own
    // atexit (mingw's crtdll.c) is exported too, and an exe that calls
    // atexit and links the DLL's import library fails with "atexit was
    // replaced" (zig 0.17; 0.16: "duplicate symbol: atexit") against its
    // own CRT object's (crtexe.c): Rterm.exe
    // and Rscript.exe (rterm.c's atexit(restore_cp)) with Rgraphapp's.
    // -exclude-symbols in the object's .drectve section is the directive
    // gcc and clang emit for a hidden symbol on MinGW. Both zigs need it
    // since 0.17 (conda-forge's 0.16 hid atexit by accident, through its
    // feedstock's patches; its 0.17.0 exports it too). Packages
    // are not affected: R links them with a .def file of their own.
    // (feat-no-host-paths PLAN.md, F4: the upstream report's draft.)
    if (ctx.os == .windows) {
        const wf = ctx.b.addWriteFiles();
        mod.addCSourceFile(.{ .file = wf.add("no_crt_exports.c",
            \\__asm__(".section .drectve,\"yni\"\n\t.ascii \" -exclude-symbols:atexit\"\n\t.text");
            \\
        ), .flags = &.{} });
    }
    const lib = ctx.b.addLibrary(.{ .linkage = .dynamic, .name = name, .root_module = mod });
    if (ctx.os == .macos) lib.linker_allow_shlib_undefined = true;
    // A native target would otherwise turn every -L directory (the env's
    // lib dir, flang's) into an absolute rpath; relRPaths sets the ones
    // that ship. Redundant with macOS's deployment-target query (a
    // non-native OS gets no implicit rpaths), kept so a target change
    // can't bring them back.
    lib.each_lib_rpath = false;
    macHeaderpad(ctx, lib);
    macBindCheck(ctx, lib);
    return lib;
}

/// macOS: one of R's package or module objects (library/<pkg>/libs/<pkg>.so,
/// modules/<mod>.so, grDevices' cairo.so), which R loads and nothing links,
/// installed as `file`. Its install name is that file name, as ld64 writes
/// for R's own `-dynamiclib -o <pkg>.so` and for rzig's package links,
/// in place of zig's default, @rpath/lib<name>.dylib, a file no package
/// has; and it names only the dylibs it uses (-dead_strip_dylibs):
/// cairo.so named the dylibs of cairo's and pango's own link lines too
/// (libffi, fribidi, graphite2, libintl, pixman), which r-zig-slim does not
/// depend on. rattler-build's linking check warned on both (b15-recipe SF6,
/// SF7). libR, libRblas and libRlapack keep @rpath/lib*.dylib: packages
/// link them (verify-tree.sh checks libR's).
fn macShlib(ctx: *const Ctx, lib: *std.Build.Step.Compile, file: []const u8) *std.Build.Step.Compile {
    if (ctx.os == .macos) {
        lib.install_name = file;
        lib.dead_strip_dylibs = true;
    }
    return lib;
}

/// A link-time stand-in for the env's lib<name>.so (linux): a shared
/// library zig builds with DT_SONAME lib<name>.so and one function,
/// `symbol`, which the library linked against it calls (tcltk.c calls
/// Tcl_CreateInterp and Tk_Init). Zig links shared libraries
/// --as-needed, so a stub with no symbol the link uses would leave no
/// DT_NEEDED at all; with it, lld records lib<name>.so by name. The
/// link's other references to the real library stay undefined (a shared
/// library may leave them so) and bind to it at load time. Never
/// installed or loaded (b15-rzig RV8).
fn soStub(ctx: *const Ctx, name: []const u8, symbol: []const u8) std.Build.LazyPath {
    const b = ctx.b;
    const mod = b.createModule(.{
        .target = ctx.target,
        .optimize = .ReleaseSmall,
        .strip = true,
        .root_source_file = b.addWriteFiles().add(b.fmt("{s}_stub.zig", .{name}), b.fmt(
            \\//! lib{s}.so for a link only (build.zig, soStub): its name and
            \\//! one function the linked library calls.
            \\export fn {s}() callconv(.c) void {{}}
            \\
        , .{ name, symbol })),
    });
    return b.addLibrary(.{ .linkage = .dynamic, .name = name, .root_module = mod }).getEmittedBin();
}

/// libRblas (Rblas.dll): the BLAS dispatcher (b16 T7, B16-D35; menu 32-38
/// a), zigbuild/rblas/dispatch.zig, the same Zig on every target. It
/// exports Rblas.def's names and dsdot_ (rblas_names), each a typed
/// wrapper that tail-calls its slot, and r_zig_blas_provider() for
/// sessionInfo() (patch 0019). The first BLAS call fills the slots from
/// the provider R_ZIG_BLAS names (`r`, `openblas`, `accelerate` or a
/// file), and every name it lacks from R's reference BLAS, libRblas-ref
/// (Rblas-ref.dll) in the same directory. It links nothing of R's, so
/// Windows' R.dll<->Rblas.dll cycle is Rblas-ref.dll's alone. Packages
/// keep linking -lRblas -lRlapack (Makeconf), the same file and the same
/// names as builds 11-15 (menu 11 a), so their binaries load unchanged.
/// LLVM for `.always_tail` (zig's own x86_64 backend has no tail calls);
/// libdl for glibc 2.17's dlopen.
fn rblasDispatcher(ctx: *const Ctx, io: std.Io) !struct { lib: *std.Build.Step.Compile, bin: std.Build.LazyPath } {
    try checkRblasDef(ctx, io);
    const b = ctx.b;
    const mod = b.createModule(.{
        .root_source_file = b.path("zigbuild/rblas/dispatch.zig"),
        .target = ctx.target,
        .optimize = .ReleaseFast,
        .link_libc = true,
        .pic = true,
        .strip = true,
    });
    if (ctx.os == .linux) mod.linkSystemLibrary("dl", .{ .use_pkg_config = .no });
    const lib = addSharedLib(ctx, "Rblas", mod);
    lib.use_llvm = true;
    return .{ .lib = lib, .bin = try exportList(ctx, lib, "Rblas.dll", &rblasNames(true)) };
}

/// rblas_names' names, and with `provider` the dispatcher's query too.
fn rblasNames(comptime provider: bool) [rblas_names.list.len + @intFromBool(provider)][]const u8 {
    var out: [rblas_names.list.len + @intFromBool(provider)][]const u8 = undefined;
    inline for (rblas_names.list, 0..) |e, i| out[i] = e.name;
    if (provider) out[out.len - 1] = rblas_names.provider_fn;
    return out;
}

/// names.zig against R's src/extra/blas/Rblas.def, the names packages
/// import from Rblas.dll: the same set plus dsdot_ (menu 11 a). An R
/// version whose Rblas.def changes stops here.
fn checkRblasDef(ctx: *const Ctx, io: std.Io) !void {
    const b = ctx.b;
    const def = try std.Io.Dir.cwd().readFileAlloc(io, b.fmt("{s}/src/extra/blas/Rblas.def", .{ctx.src_abs}), b.allocator, .limited(64 * 1024));
    var want = std.StringHashMap(void).init(b.allocator);
    var lines = std.mem.tokenizeAny(u8, def, "\r\n");
    while (lines.next()) |line| {
        const name = std.mem.trim(u8, line, " \t");
        if (name.len == 0 or std.mem.startsWith(u8, name, "LIBRARY") or std.mem.eql(u8, name, "EXPORTS") or name[0] == ';') continue;
        try want.put(name, {});
    }
    try want.put("dsdot_", {});
    var ok = want.count() == rblas_names.list.len;
    inline for (rblas_names.list) |e| {
        if (!want.contains(e.name)) {
            std.debug.print("error: zigbuild/rblas/names.zig has {s}, which R's Rblas.def does not\n", .{e.name});
            ok = false;
        }
    }
    if (!ok) {
        std.debug.print("error: zigbuild/rblas/names.zig is not R's Rblas.def plus dsdot_ ({d} names there, {d} here)\n", .{ want.count(), rblas_names.list.len });
        return error.RblasNames;
    }
}

/// A library's export list, so it exports its routines only (b16 T3, menu
/// 10 a): a version script on linux, a module definition on Windows (the
/// linker writes the import library from it; R's own DLLs link that).
/// Without one, lld's MinGW auto-export exported every global (Rlapack.dll
/// 1,252 names: flang's _QQcl literals, _QM module data, the CRT's
/// _CRT_INIT), and ELF every default-visible symbol (libRlapack.so 1,258,
/// b15-blas F24). A listed name the library does not define fails the
/// link on both. macOS: zig 0.17.1 ignores `-exported_symbols_list` and
/// its Compile step has no such field, so the dylib zig links exports
/// every global (libRlapack.dylib 1,258, and the linker's own
/// __mh_dylib_header and ___dso_handle): zigbuild/tools/macho_exports.zig
/// cuts a copy's export trie and symbol table to the list after the link
/// and re-hashes its ad-hoc signature (B16-D64); a listed name the dylib
/// does not export fails there. The file to install: the linked one, on
/// macOS the cut copy.
fn exportList(ctx: *const Ctx, lib: *std.Build.Step.Compile, dll: []const u8, syms: []const []const u8) !std.Build.LazyPath {
    const b = ctx.b;
    var text: std.ArrayList(u8) = .empty;
    switch (ctx.os) {
        .linux => {
            try text.appendSlice(b.allocator, "{\n  global:\n");
            for (syms) |n| try text.print(b.allocator, "    {s};\n", .{n});
            try text.appendSlice(b.allocator, "  local: *;\n};\n");
            const map = b.addWriteFiles().add(b.fmt("{s}.map", .{lib.name}), text.items);
            lib.version_script = map;
            // zig 0.17.1's Compile does not depend on its version script
            // (a generated one panics the build runner: null path)
            map.addStepDependencies(&lib.step);
        },
        .windows => {
            try text.print(b.allocator, "LIBRARY {s}\nEXPORTS\n", .{dll});
            for (syms) |n| try text.print(b.allocator, " {s}\n", .{n});
            const def_file = b.addWriteFiles().add(b.fmt("{s}.def", .{lib.name}), text.items);
            lib.win32_module_definition = def_file;
            def_file.addStepDependencies(&lib.step);
        },
        .macos => {
            for (syms) |n| try text.print(b.allocator, "{s}\n", .{n});
            const list = b.addWriteFiles().add(b.fmt("{s}.exports", .{lib.name}), text.items);
            const run = b.addRunArtifact(machoExportsExe(b));
            run.setName(b.fmt("macho-exports {s}", .{lib.name}));
            run.addFileArg(lib.getEmittedBin());
            run.addFileArg(list);
            const out = run.addOutputFileArg(b.fmt("lib{s}.dylib", .{lib.name}));
            run.expectExitCode(0);
            return out;
        },
    }
    return lib.getEmittedBin();
}

/// zigbuild/tools/macho_exports.zig for the build machine, once.
var macho_exports_exe: ?*std.Build.Step.Compile = null;
fn machoExportsExe(b: *std.Build) *std.Build.Step.Compile {
    if (macho_exports_exe) |e| return e;
    const e = b.addExecutable(.{ .name = "macho-exports", .root_module = b.createModule(.{
        .root_source_file = b.path("zigbuild/tools/macho_exports.zig"),
        .target = b.graph.host,
        .optimize = .ReleaseSafe,
    }) });
    macho_exports_exe = e;
    return e;
}

/// rspec.rlapack_names against Rlapack's Fortran sources: `vendor
/// lapack-names --expect` (zigbuild/tools/vendor.zig; b16 T3, menu 13 a)
/// reads the external SUBROUTINE and FUNCTION names of the files Rlapack
/// compiles and fails unless they are the list's exactly. Rlapack links
/// after it.
fn lapackNamesCheck(ctx: *const Ctx) *std.Build.Step {
    const b = ctx.b;
    const exe = b.addExecutable(.{ .name = "vendor", .root_module = b.createModule(.{
        .root_source_file = b.path("zigbuild/tools/vendor.zig"),
        .target = b.graph.host,
        .optimize = .ReleaseSafe,
    }) });
    const run = b.addRunArtifact(exe);
    run.setName("Rlapack's names: rspec.rlapack_names");
    run.addArgs(&.{ "lapack-names", "--expect" });
    run.addFileArg(b.addWriteFiles().add("rlapack_names.txt", b.fmt("{s}\n", .{joinLines(b, &rspec.rlapack_names)})));
    for (rspec.rlapack_f90_ordered ++ rspec.rlapack_f) |f| run.addArg(b.fmt("{s}/src/modules/lapack/{s}", .{ ctx.src_abs, f }));
    run.expectExitCode(0);
    return &run.step;
}

fn joinLines(b: *std.Build, items: []const []const u8) []const u8 {
    return std.mem.join(b.allocator, "\n", items) catch @panic("OOM");
}

/// macOS: reserve load-command headroom (`-headerpad_max_install_names`,
/// what R's own Makeconf passes for every package .so and what every
/// conda-forge macOS build does). Without it, zig's Mach-O linker on
/// x86_64 starts the first __TEXT section at exactly mach_header +
/// sizeofcmds — zero slack — so no `install_name_tool -add_rpath`/`-id`/
/// `-change` can ever grow the load commands: Apple's tool says "larger
/// updated load commands do not fit", conda's older cctools reports the
/// same file as "malformed object (offset field of section 0 in
/// LC_SEGMENT command 0 not past the headers)". That killed the osx-64
/// conda package in rattler-build's relink pass on every zig-linked
/// binary (lapack.so, stats.so, cairo.so, bin/exec/R, ...) and would kill
/// stage.sh's own `-add_rpath` the same way. osx-arm64 never noticed: its
/// 16 KiB page alignment leaves ~15 KiB of slack by accident. Reproduced
/// and verified on omicron under Rosetta 2026-09-19 with conda's
/// install_name_tool running rattler's exact delete/add/id/change
/// sequence. No-op on the other OSes.
fn macHeaderpad(ctx: *const Ctx, c: *std.Build.Step.Compile) void {
    if (ctx.os == .macos) c.headerpad_max_install_names = true;
}

/// macOS: whether R's own images get `rzig bindcheck` (macBindCheck): a
/// macOS build machine that runs the rzig built for R's target (a
/// cross-build cannot), unless R_ZIG_MACHO_BINDCHECK is off (onoff.zig;
/// on when unset, as rzig's own link check reads it).
fn macBindCheckWanted(ctx: *const Ctx) bool {
    const b = ctx.b;
    if (ctx.os != .macos) return false;
    const host = b.graph.host.result;
    if (host.os.tag != .macos or host.cpu.arch != ctx.target.result.cpu.arch) return false;
    const v = b.graph.environ_map.get("R_ZIG_MACHO_BINDCHECK") orelse return true;
    return switch (onoff.parse(v)) {
        .on => true,
        .off => false,
        .other => blk: {
            std.debug.print("warning: " ++ onoff.message ++ "\n", .{ "R_ZIG_MACHO_BINDCHECK", v });
            break :blk false;
        },
    };
}

/// macOS: `rzig bindcheck <image>` after the link of one of R's own
/// images (b16 T2, B16-D7). zig 0.17.1's Mach-O linker drops bind
/// addends (F-macho-addend): a data pointer dyld would load wrong makes
/// rzig exit 1 and fails the build here, as rzig fails a package's link
/// (B16-D6). A slot it cannot classify is a warning (B16-D8). Turned off
/// with rzig's check, by an explicit change at the zig bump (B16-D9).
fn macBindCheck(ctx: *const Ctx, c: *std.Build.Step.Compile) void {
    const all = ctx.macho_bindcheck orelse return;
    const b = ctx.b;
    const run = std.Build.Step.Run.create(b, b.fmt("rzig bindcheck {s}", .{c.name}));
    run.addFileArg(ctx.rzig);
    run.addArg("bindcheck");
    run.addFileArg(c.getEmittedBin());
    run.expectExitCode(0);
    all.dependOn(&run.step);
}

/// The flags that keep the build machine's directories out of what R's C
/// compiles record (feat-no-host-paths PLAN.md, Goal 1): __FILE__, which
/// R's own error messages print ("long vectors not supported yet:
/// src/main/character.c:1806", where upstream's make build prints
/// "character.c:1806"), the OpenMP runtime's source locations, and the
/// debug info's file names and compilation directory (R builds without
/// debug info on every OS, newCMod; they matter to a debug build). clang's
/// -ffile-prefix-map (both -fmacro-prefix-map and -fdebug-prefix-map)
/// rewrites a path that starts with OLD; the compilation directory is
/// "." (-ffile-compilation-dir, not clang's getcwd, which a symlinked
/// checkout would not match):
///   the checkout                    -> ""           (relative to ".")
///   R's source tree                 -> ""           (src/main/array.c)
///   the env (CONDA_PREFIX; the
///   conda build's host prefix)      -> conda-env/   (its include/)
///   zig's local cache               -> zig-cache/   (config.h, Rconfig.h, ...)
///   zig's lib dir                   -> zig-lib/     (libc and clang headers)
/// The R source tree, the cache and conda's env are inside the checkout
/// in a pixi build, while rattler-build's host and build envs (where its
/// zig lives) are not. Each directory is mapped as it is given (std.Build
/// names the caches and zig's lib dir relative to the checkout) and as it
/// resolves. The longest OLD a path starts with wins: clang tries the
/// macro map's entries longest first and the debug map's last flag
/// first, so the flags go in order of length. The separator after OLD
/// keeps /x/env from matching /x/env2; on a Windows host clang matches
/// either separator and any case. flang has no such flag; R's Fortran
/// objects record no path (no debug info, and no statement whose runtime
/// call carries the file name).
fn filePathFlags(ctx: *const Ctx, io: std.Io) ![]const []const u8 {
    const b = ctx.b;
    const a = b.allocator;
    const Map = struct {
        old: []const u8,
        new: []const u8,
        fn shorter(_: void, x: @This(), y: @This()) bool {
            return x.old.len < y.old.len;
        }
    };
    var maps = std.ArrayList(Map).empty;
    const dirs = [_]struct { ?[]const u8, []const u8 }{
        .{ try buildRoot(b, io), "" },
        .{ ctx.src_abs, "" },
        .{ ctx.conda, "conda-env/" },
        .{ try localCacheDir(b, io), "zig-cache/" },
        .{ try zigLibDir(b, io), "zig-lib/" },
    };
    for (dirs) |d| {
        const dir = d[0] orelse continue;
        const real = std.Io.Dir.cwd().realPathFileAlloc(io, dir, a) catch dir;
        for ([_][]const u8{ dir, real }) |form| {
            const trimmed = std.mem.trimEnd(u8, form, "/\\");
            if (trimmed.len == 0 or std.mem.eql(u8, trimmed, ".")) continue;
            try maps.append(a, .{ .old = b.fmt("{s}/", .{trimmed}), .new = d[1] });
        }
    }
    std.mem.sort(Map, maps.items, {}, Map.shorter);
    var flags = std.ArrayList([]const u8).empty;
    try flags.append(a, "-ffile-compilation-dir=.");
    for (maps.items) |m| try flags.append(a, b.fmt("-ffile-prefix-map={s}={s}", .{ m.old, m.new }));
    return flags.items;
}

const CGroupOpts = struct {
    openmp: bool = false,
    // R's makefile for this directory compiles with $(C_VISIBILITY)
    // (-fvisibility=hidden where configure found it: unix; subst.txt):
    // src/extra's tre, tzone and xdr, the internet module and eight base
    // packages, whose symbols then leave libR and the package libraries
    // only where the source says attribute_visible.
    visibility: bool = false,
    extra: []const []const u8 = &.{}, // %S → srcdir
};

fn addCGroup(ctx: *const Ctx, mod: *std.Build.Module, dir: []const u8, files: []const []const u8, opts: CGroupOpts) void {
    const b = ctx.b;
    var flags = std.ArrayList([]const u8).empty;
    flags.appendSlice(b.allocator, ctx.path_flags) catch @panic("OOM");
    flags.appendSlice(b.allocator, &.{ "-std=gnu23", "-fno-sanitize=undefined", "-O2", "-fpic", "-DHAVE_CONFIG_H" }) catch @panic("OOM");
    if (opts.openmp and ctx.openmp) flags.append(b.allocator, "-fopenmp") catch @panic("OOM");
    if (opts.visibility) if (ctx.subst.get("C_VISIBILITY")) |v| {
        if (v.len > 0) flags.append(b.allocator, v) catch @panic("OOM");
    };
    for (opts.extra) |f| {
        const f1 = std.mem.replaceOwned(u8, b.allocator, f, "%S", ctx.src_abs) catch @panic("OOM");
        flags.append(b.allocator, f1) catch @panic("OOM");
    }
    if (ctx.nls_include) |d| flags.append(b.allocator, b.fmt("-I{s}", .{d})) catch @panic("OOM");
    if (ctx.ziglibs) |z| {
        flags.append(b.allocator, b.fmt("-I{s}/include", .{z})) catch @panic("OOM");
        // Windows: the archives are static, so their headers must not
        // declare dllimport (the .pc files' Cflags; one R on Windows)
        if (ctx.os == .windows) flags.appendSlice(b.allocator, &win_zig_static_defs) catch @panic("OOM");
    }
    flags.append(b.allocator, b.fmt("-I{s}", .{ctx.condaDir("include")})) catch @panic("OOM");
    mod.addCSourceFiles(.{ .root = ctx.path(dir), .files = files, .flags = flags.items });
}

/// The static-library defines of the zig-libs .pc files R's own code
/// includes on Windows (liblzma.pc, libpcre2-8.pc, libcurl.pc, icu-uc.pc;
/// libxml-2.0.pc and the cairo stack's are winCairo.dll's alone).
const win_zig_static_defs = [_][]const u8{ "-DLZMA_API_STATIC", "-DPCRE2_STATIC", "-DCURL_STATICLIB", "-DU_STATIC_IMPLEMENTATION" };

/// ctx.nls_include: macOS, NLS (full) and zig-libs, whose include/ has
/// zig-glib's proxy-libintl libintl.h (it renames gettext's API to
/// g_libintl_*, and its libintl.a translates nothing; cairo.so's glib
/// takes those): a directory in the local cache with only the env's
/// gettext libintl.h, which R's C code (addCGroup) then sees first, so
/// that it calls libintl_* as gettext's libintl.8.dylib, which libR
/// links (LIBINTL), defines. Without it libR's bindtextdomain was a
/// flat lookup that found nothing: R crashed at startup (Rf_BindDomain).
fn setNlsInclude(ctx: *Ctx, io: std.Io) !void {
    if (ctx.os != .macos or !ctx.feat.nls or ctx.ziglibs == null) return;
    const b = ctx.b;
    const src = ctx.condaDir("include/libintl.h");
    const data = std.Io.Dir.cwd().readFileAlloc(io, src, b.allocator, .limited(1 << 20)) catch |err| {
        std.log.err("NLS (full): cannot read gettext's {s} ({t})", .{ src, err });
        return error.MissingLibintl;
    };
    const dir = b.fmt("{s}/r-zig-nls-include/{x}", .{ try localCacheDir(b, io), std.hash.Wyhash.hash(0, data) });
    try std.Io.Dir.cwd().createDirPath(io, dir);
    try std.Io.Dir.cwd().writeFile(io, .{ .sub_path = b.fmt("{s}/libintl.h", .{dir}), .data = data });
    ctx.nls_include = dir;
}

/// Package src modules share the pattern: -DNDEBUG, geninc+src/include.
fn newPkgMod(ctx: *const Ctx, dir: []const u8, files: []const []const u8, opts: CGroupOpts) *std.Build.Module {
    const b = ctx.b;
    const m = newCMod(ctx);
    ctx.relRPaths(m, .pkglibs); // library/<pkg>/libs/<pkg>.so
    // DT_NEEDED libR, as R's own shlib.mk links them ($(LIBR)): an
    // embedder (rpy2) loads libR without RTLD_GLOBAL, and methods.so then
    // failed with "undefined symbol: R_NilValue" (wave2-compat M-14).
    // Windows links its package DLLs to R.dll itself (buildWindows).
    if (ctx.os != .windows) ctx.linkSibling(m, ctx.libR);
    m.addIncludePath(ctx.geninc);
    m.addIncludePath(ctx.path("src/include"));
    // Same psignal.h/trioremap.h need as r_core_mod/rscript_mod — any base
    // package's C source including <Defn.h> hits this too (found via a
    // real compile error compiling pkg_tools, the first package DLL built
    // for Windows).
    if (ctx.os == .windows) m.addIncludePath(ctx.path("src/gnuwin32/fixed/h"));
    var extra = std.ArrayList([]const u8).empty;
    extra.append(b.allocator, "-DNDEBUG") catch @panic("OOM");
    extra.appendSlice(b.allocator, opts.extra) catch @panic("OOM");
    addCGroup(ctx, m, dir, files, .{ .openmp = opts.openmp, .visibility = opts.visibility, .extra = extra.items });
    return m;
}

fn linkCoreLibs(ctx: *const Ctx, mod: *std.Build.Module) void {
    // LIBS from the vendored S-table: pcre2, compression stack, dl/m,
    // iconv, ICU — pulled from subst.txt (not hand-listed) specifically so
    // platform differences (e.g. linux's "-lrt" for POSIX realtime timers,
    // which doesn't exist as a separate lib on macOS — those symbols are
    // in libSystem there) come from the real configure capture, not a
    // hardcoded list that would silently omit the macOS port's needs.
    ctx.addCondaLibPath(mod);
    applyLinkFlags(ctx, mod, ctx.subst.get("LIBS").?);
    // full only: src/unix/sys-std.c + sys-unix.c + src/main/platform.c
    // already compile their HAVE_LIBREADLINE branch correctly (it comes
    // from the per-variant vendored config.h); just needs -lreadline.
    if (ctx.feat.readline) mod.linkSystemLibrary("readline", .{ .use_pkg_config = .no });
    // LIBINTL: empty on linux (glibc provides gettext() natively) but a
    // REAL value on macOS full (`-lintl -framework CoreFoundation` —
    // macOS's libc has no gettext at all, unlike glibc). Found the hard
    // way: omitting this let `-undefined dynamic_lookup` (needed for the
    // base-package link, addSharedLib) mask the missing gettext symbols at
    // link time, then crash with SIGSEGV at a null function pointer the
    // instant R's startup code called _() (gettext) for the first time —
    // slim never hit it (NLS off, LIBINTL empty there too).
    // gettext's libintl from the env, never a zig-libs archive of that
    // name (macOS: zig-glib's proxy-libintl stub, which cairo.so takes
    // for glib and which translates nothing)
    var env_ctx = ctx.*;
    env_ctx.ziglibs = null;
    applyLinkFlags(&env_ctx, mod, ctx.subst.get("LIBINTL").?);
    linkOmp(ctx, mod);
}

/// linux: libR needs gcc's C++ runtime, the env's libstdc++.so.6 and
/// libgcc_s.so.1, linked by path (DT_NEEDED is the soname), with one
/// reference each from zigbuild/cxx_runtime.zig, without which zig's
/// --as-needed drops them. libR's RUNPATH then loads the tree's (or the
/// env's) runtime before any package, in every variant: packages' C++
/// is libstdc++ on linux and links against this runtime (rzig's
/// libstdcxx.zig; feat-linux-libstdcxx). vendorSteps copies both into
/// the tree's lib/ with libR's closure. macOS and Windows: none.
/// With zig-libs (wave 17, decision C): none either. libR's ICU is
/// zig's libc++ and libc++abi, statically and hidden (hideZigLibs); with
/// libstdc++.so.6 on the link, lld bound ICU's C++ ABI (__cxa_*,
/// operator new/delete, _Unwind_*) to it instead of libc++abi's members
/// (F5). Packages' C++ is zig's static libc++ there too (rzig's only
/// linux build since build 18); gcc's libstdc++ is only R_ZIG_ENV_LIBS's (rzig links
/// it into those packages by path, libstdcxx.zig).
fn linkCxxRuntime(ctx: *const Ctx, mod: *std.Build.Module) void {
    if (ctx.os != .linux or ctx.ziglibs != null) return;
    const b = ctx.b;
    mod.addObject(b.addObject(.{ .name = "cxx_runtime", .root_module = b.createModule(.{
        .root_source_file = b.path("zigbuild/cxx_runtime.zig"),
        .target = ctx.target,
        .optimize = .ReleaseSmall,
        .strip = true,
        .pic = true,
    }) }));
    mod.addObjectFile(.{ .cwd_relative = ctx.condaDir("lib/libstdc++.so.6") });
    mod.addObjectFile(.{ .cwd_relative = ctx.condaDir("lib/libgcc_s.so.1") });
}

fn linkOmp(ctx: *const Ctx, mod: *std.Build.Module) void {
    // No OpenMP in this configure profile (minimal): nothing was compiled
    // with -fopenmp (addCGroup), so there is nothing for libomp to satisfy.
    if (!ctx.openmp) return;
    // zig cc does -fopenmp codegen but ships no libomp — conda-forge's.
    ctx.addCondaLibPath(mod);
    // Windows: llvm-openmp's import library is Library/lib/libomp.lib,
    // which zig's -l lookup finds only by its whole name (as libpng,
    // libbz2 and libcurl in the subst.txt link lists); win-64's and
    // win-arm64's zig_* builds both ship it (and libomp.dll).
    mod.linkSystemLibrary(if (ctx.os == .windows) "libomp" else "omp", .{ .use_pkg_config = .no });
}

/// Link the Fortran runtime: flang's, one runtime archive on every
/// platform (flang-pixi docs/11 contract #2), in the clang resource dir
/// findFlangRt found, linked *statically*, explicitly: flang-rt-zig >= 9
/// ships no shared runtime, but a flang-rt that does (older flang-rt-zig
/// on macOS, conda-forge's) must not hand every standalone bundle an
/// rpath dependency to vendor. No libc++: flang-rt-zig 10's archives
/// reference no C++ runtime symbol on any OS (their sole C++-ABI
/// reference, __cxa_atexit, is libc's on linux and libSystem's on macOS;
/// feat-standalone-toolchain phase 6, open point K), so libR, libRblas
/// and libRlapack link the runtime alone, as on linux.
fn linkFortranRt(ctx: *const Ctx, mod: *std.Build.Module) void {
    mod.addLibraryPath(.{ .cwd_relative = ctx.flangrt_dir });
    mod.linkSystemLibrary("flang_rt.runtime", .{ .use_pkg_config = .no, .preferred_link_mode = .static });
    mod.linkSystemLibrary("m", .{ .use_pkg_config = .no });
}

/// Tokenize a "-L/x -lfoo ..." string into module link calls.
fn applyLinkFlags(ctx: *const Ctx, mod: *std.Build.Module, flags: []const u8) void {
    var it = std.mem.tokenizeScalar(u8, flags, ' ');
    while (it.next()) |tok| {
        if (std.mem.startsWith(u8, tok, "-L")) {
            mod.addLibraryPath(.{ .cwd_relative = ctx.b.dupe(tok[2..]) });
        } else if (std.mem.startsWith(u8, tok, "-l")) {
            const name = tok[2..];
            if (ctx.ziglibs) |_| {
                // zig-libs: the archive by path, so no search order can
                // bind the env's shared library of the same name; -lc++
                // (ICU) is zig's own libc++, statically; -latomic (glib's
                // .pc) is zig's compiler-rt, never gcc's libatomic.so
                if (zigArchive(ctx, name)) |a| {
                    mod.addObjectFile(.{ .cwd_relative = a });
                    noteZigArchive(ctx, mod, a);
                    continue;
                }
                if (std.mem.eql(u8, name, "c++")) {
                    mod.link_libcpp = true;
                    continue;
                }
                if (std.mem.eql(u8, name, "atomic")) continue;
            }
            mod.linkSystemLibrary(ctx.b.dupe(name), .{ .use_pkg_config = .no });
        } else if (std.mem.eql(u8, tok, "-framework")) {
            // macOS only (e.g. CAIRO_LIBS/LIBINTL carry "-framework X" as
            // two tokens) — silently dropped before this fix, since
            // neither "-framework" nor the framework name matched -L/-l;
            // harmless on linux (this token never appears there).
            if (it.next()) |name| mod.linkFramework(ctx.b.dupe(name), .{});
        }
    }
}

/// The zig-libs archive an -l<name> binds (applyLinkFlags, hideZigLibs):
/// <zig-libs>/lib/lib<name>.a, or null. -licudata takes
/// libicudata-coll.a when zig-icu ships it (wave 17, decision C: libR's
/// ICU is its collator, R's only use of ICU, so libR carries the
/// collation data, not the 33 MB of every locale's; private to R, as
/// Makeconf's LIBS names no ICU: stringi and other packages link the
/// full data through icu-*.pc).
fn zigArchive(ctx: *const Ctx, name: []const u8) ?[]const u8 {
    const z = ctx.ziglibs orelse return null;
    const io = ctx.b.graph.io;
    if (std.mem.eql(u8, name, "icudata")) {
        const coll = ctx.b.fmt("{s}/lib/libicudata-coll.a", .{z});
        if (pathExists(io, coll)) return coll;
    }
    const a = ctx.b.fmt("{s}/lib/lib{s}.a", .{ z, name });
    return if (pathExists(io, a)) a else null;
}

/// The zig-libs archives each module links (applyLinkFlags), by module,
/// for the tree's records: noteLinked names them with the installed file.
var zig_archives: std.AutoHashMapUnmanaged(*std.Build.Module, std.ArrayList([]const u8)) = .empty;

fn noteZigArchive(ctx: *const Ctx, mod: *std.Build.Module, archive: []const u8) void {
    const a = ctx.b.allocator;
    const gop = zig_archives.getOrPut(a, mod) catch @panic("OOM");
    if (!gop.found_existing) gop.value_ptr.* = .empty;
    for (gop.value_ptr.items) |x| if (std.mem.eql(u8, x, archive)) return;
    gop.value_ptr.append(a, archive) catch @panic("OOM");
}

/// `<archive> <installed file>` per zig-libs archive linked into one of
/// R's binaries: the archive relative to the env
/// (zig-libs/<triple>/lib/lib<name>.a), the file relative to the tree's
/// top. installLinkedManifest writes them for the tree's records.
var zig_linked: std.ArrayList([]const u8) = .empty;

/// The zig-libs archives `lib` linked, as installed at `to` (relative to
/// the prefix), for the tree's records (F8). No-op without zig-libs.
fn noteLinked(ctx: *const Ctx, lib: *std.Build.Step.Compile, to: []const u8) void {
    const list = zig_archives.get(lib.root_module) orelse return;
    const b = ctx.b;
    for (list.items) |archive| {
        const rel = if (std.mem.startsWith(u8, archive, ctx.conda) and archive.len > ctx.conda.len and archive[ctx.conda.len] == '/')
            archive[ctx.conda.len + 1 ..]
        else
            @panic(b.fmt("zig-libs archive {s} is outside the env {s}", .{ archive, ctx.conda }));
        zig_linked.append(b.allocator, b.fmt("{s} {s}", .{ rel, to })) catch @panic("OOM");
    }
}

/// The name of the list of zig-libs archives in R's binaries, under
/// share/licenses: written here, read and removed by
/// zigbuild/toolchain/build.zig's installBase (zig-build.sh runs it right
/// after this build), which records each archive's package, its licence
/// texts and the binaries that link it in SOURCES (`linked:` lines).
/// Windows: under Library/, as the tree's records (installBase).
const linked_manifest = "share/licenses/zig-libs.linked";

/// Install noteLinked's list (sorted, one line each), when R links any
/// zig-libs archive (F8: the static libraries' licences).
fn installLinkedManifest(ctx: *const Ctx) void {
    if (zig_linked.items.len == 0) return;
    const b = ctx.b;
    std.mem.sort([]const u8, zig_linked.items, {}, strLessThan);
    var text: std.ArrayList(u8) = .empty;
    var last: []const u8 = "";
    for (zig_linked.items) |l| {
        if (std.mem.eql(u8, l, last)) continue;
        text.print(b.allocator, "{s}\n", .{l}) catch @panic("OOM");
        last = l;
    }
    const f = b.addWriteFiles().add("zig-libs.linked", text.items);
    b.getInstallStep().dependOn(&b.addInstallFileWithDir(f, .prefix, if (ctx.os == .windows) "Library/" ++ linked_manifest else linked_manifest).step);
}

/// The symbols of the zig-libs archives a link list names stay local to
/// `lib`, and so do zig's static libc++'s when the list takes it (ICU):
/// packages never bind R's private copies of zlib, PCRE2, ICU, libcurl,
/// OpenSSL, cairo or fontconfig, and R's own references to them are not
/// preemptible. linux: an anonymous version script of `local:` names,
/// which leaves every other symbol exported (b16-t9 T9-F6, zig takes no
/// --exclude-libs); names a member defines that the link did not pull in
/// are allowed (linker_allow_undefined_version). macOS: zig ignores
/// -exported_symbols_list and -unexported_symbols_list (exportList), so
/// macho-exports --drop cuts the same names (and the libc++ patterns)
/// from a copy's export trie after the link, which `installedBin` then
/// installs; within the image the calls are bound at link time (two-level
/// namespace, no interposition), so nothing else changes. No-op without
/// zig-libs.
fn hideZigLibs(ctx: *const Ctx, io: std.Io, lib: *std.Build.Step.Compile, flags: []const u8) !void {
    if (ctx.ziglibs == null) return;
    const b = ctx.b;
    const a = b.allocator;
    var seen = std.StringHashMap(void).init(a);
    var names: std.ArrayList([]const u8) = .empty;
    var cxx = false;
    var it = std.mem.tokenizeScalar(u8, flags, ' ');
    while (it.next()) |tok| {
        if (!std.mem.startsWith(u8, tok, "-l")) continue;
        if (std.mem.eql(u8, tok, "-lc++")) cxx = true;
        const path = zigArchive(ctx, tok[2..]) orelse continue;
        const raw = std.Io.Dir.cwd().readFileAlloc(io, path, a, .limited(512 * 1024 * 1024)) catch continue;
        for (try arSymbols(a, raw)) |s| {
            if ((try seen.getOrPut(s)).found_existing) continue;
            try names.append(a, s);
        }
    }
    if (names.items.len == 0 and !cxx) return;
    std.mem.sort([]const u8, names.items, {}, strLessThan);
    if (ctx.os == .windows) {
        // one R on Windows (wave 18): a DLL without a .def exports every
        // global name (LLD's MinGW auto-export); -exclude-symbols in a
        // .drectve section takes the archives' names out (what gcc and
        // clang emit for a hidden symbol; zig 0.17 takes no
        // --exclude-libs). zig's static libc++ is in LLD's own
        // auto-export exclusions (libc++.a, libc++abi.a, libunwind.a).
        var text: std.ArrayList(u8) = .empty;
        try text.appendSlice(a, "/* zig-libs archives' names, not exported (build.zig hideZigLibs) */\n__asm__(\".section .drectve,\\\"yni\\\"\\n\"\n");
        var i: usize = 0;
        while (i < names.items.len) : (i += 64) {
            const chunk = names.items[i..@min(i + 64, names.items.len)];
            try text.appendSlice(a, "        \"\\t.ascii \\\" -exclude-symbols:");
            for (chunk, 0..) |n, j| try text.print(a, "{s}{s}", .{ if (j == 0) "" else ",", n });
            try text.appendSlice(a, "\\\"\\n\"\n");
        }
        try text.appendSlice(a, "        \"\\t.text\");\n");
        lib.root_module.addCSourceFile(.{ .file = b.addWriteFiles().add(b.fmt("{s}_hidden.c", .{lib.name}), text.items), .flags = &.{} });
        return;
    }
    if (ctx.os == .macos) {
        var list: std.ArrayList(u8) = .empty;
        for (names.items) |s| try list.print(a, "{s}\n", .{s});
        if (cxx) for (cxx_hidden) |p| try list.print(a, "{s}\n", .{p});
        const run = b.addRunArtifact(machoExportsExe(b));
        run.setName(b.fmt("macho-exports --drop {s}", .{lib.name}));
        run.addArg("--drop");
        run.addFileArg(lib.getEmittedBin());
        run.addFileArg(b.addWriteFiles().add(b.fmt("{s}.ziglibs.drop", .{lib.name}), list.items));
        const out = run.addOutputFileArg(std.fs.path.basename(lib.out_filename));
        run.expectExitCode(0);
        try mac_cut.put(a, lib, out);
        return;
    }
    var text: std.ArrayList(u8) = .empty;
    try text.appendSlice(a, "/* zig-libs archives' symbols, not exported (build.zig hideZigLibs) */\n{\n  local:\n");
    // quoted: an exact name, not a pattern (as rzig's hideScript)
    for (names.items) |s| try text.print(a, "    \"{s}\";\n", .{s});
    // zig's libc++ and libc++abi (std::__1, the C++ ABI, operator new and
    // delete): R's copy, never another library's
    if (cxx) for (cxx_hidden) |p| try text.print(a, "    {s};\n", .{p});
    try text.appendSlice(a, "};\n");
    const map = b.addWriteFiles().add(b.fmt("{s}.ziglibs.map", .{lib.name}), text.items);
    lib.version_script = map;
    lib.linker_allow_undefined_version = true;
    map.addStepDependencies(&lib.step);
    // and the archives' code in an output section of its own,
    // .text.zig_libs, after .text (an lld script that only INSERTs, so
    // the default layout stays): verify-tree's x86-64 baseline check
    // exempts that section, the libraries' run-time CPU dispatch
    // (libdeflate, zstd, xz's CRC, OpenSSL, pixman), and still reads
    // every instruction of R's own code, which stays in .text. R's
    // binaries are stripped, so no symbol of the archives' says where
    // their code is.
    const script = b.addWriteFiles().add(b.fmt("{s}.ziglibs.ld", .{lib.name}),
        \\/* zig-libs archives' code (build.zig hideZigLibs) */
        \\SECTIONS
        \\{
        \\  .text.zig_libs : { */zig-libs/*:*(.text .text.*) }
        \\}
        \\INSERT AFTER .text;
        \\
    );
    lib.setLinkerScript(script);
}

/// zig's libc++ and libc++abi names (macho_exports.zig's list, which
/// rzig's macOS package links take too): R's copy, never another
/// library's (hideZigLibs, on both OSes).
const cxx_hidden = macho_exports.libcxx_patterns;

/// macOS: the copies hideZigLibs cut (macho-exports --drop), by the
/// library they were cut from; `installedBin` installs them.
var mac_cut: std.AutoHashMapUnmanaged(*std.Build.Step.Compile, std.Build.LazyPath) = .empty;

/// The file to install for one of R's libraries: on macOS the copy
/// hideZigLibs cut when it cut one, else the linked file.
fn installedBin(lib: *std.Build.Step.Compile) std.Build.LazyPath {
    return mac_cut.get(lib) orelse lib.getEmittedBin();
}

/// The global names an ar archive's symbol table defines: System V/GNU
/// `/` and `/SYM64/` (zig-libs' linux archives), BSD `__.SYMDEF`
/// (`__.SYMDEF SORTED`, `__.SYMDEF_64`; macOS's, by a `#1/<n>` long name
/// or in the header), whose Mach-O names lose their leading `_` (C names,
/// as macho-exports takes them). Another first member: none.
fn arSymbols(a: std.mem.Allocator, raw: []const u8) ![]const []const u8 {
    var out: std.ArrayList([]const u8) = .empty;
    if (!std.mem.startsWith(u8, raw, "!<arch>\n") or raw.len < 8 + 60) return out.items;
    const hdr = raw[8 .. 8 + 60];
    const name = std.mem.trimEnd(u8, hdr[0..16], " ");
    const wide = std.mem.eql(u8, name, "/SYM64/");
    const size = std.fmt.parseInt(usize, std.mem.trim(u8, hdr[48..58], " "), 10) catch return out.items;
    if (8 + 60 + size > raw.len) return out.items;
    if (!wide and !std.mem.eql(u8, name, "/")) {
        var body = raw[8 + 60 .. 8 + 60 + size];
        var mname = name;
        if (std.mem.startsWith(u8, name, "#1/")) {
            const nl = std.fmt.parseInt(usize, name[3..], 10) catch return out.items;
            if (nl > body.len) return out.items;
            mname = std.mem.sliceTo(body[0..nl], 0);
            body = body[nl..];
        }
        if (!std.mem.startsWith(u8, mname, "__.SYMDEF")) return out.items;
        // ranlib: { strx, off } (u32 each, or u64 each in _64), little-endian
        const w: usize = if (std.mem.startsWith(u8, mname, "__.SYMDEF_64")) 8 else 4;
        if (body.len < w) return out.items;
        const rsize: usize = @intCast(if (w == 8) std.mem.readInt(u64, body[0..8], .little) else std.mem.readInt(u32, body[0..4], .little));
        if (w + rsize + w > body.len) return out.items;
        const ssize: usize = @intCast(if (w == 8) std.mem.readInt(u64, body[w + rsize ..][0..8], .little) else std.mem.readInt(u32, body[w + rsize ..][0..4], .little));
        const strs = body[w + rsize + w ..];
        if (ssize > strs.len) return out.items;
        var i: usize = 0;
        while (i + 2 * w <= rsize) : (i += 2 * w) {
            const e = body[w + i ..];
            const strx: usize = @intCast(if (w == 8) std.mem.readInt(u64, e[0..8], .little) else std.mem.readInt(u32, e[0..4], .little));
            if (strx >= ssize) continue;
            const s = std.mem.sliceTo(strs[strx..ssize], 0);
            if (s.len > 1 and s[0] == '_') try out.append(a, s[1..]);
        }
        return out.items;
    }
    const body = raw[8 + 60 .. 8 + 60 + size];
    const w: usize = if (wide) 8 else 4;
    if (body.len < w) return out.items;
    const n: usize = if (wide) @intCast(std.mem.readInt(u64, body[0..8], .big)) else std.mem.readInt(u32, body[0..4], .big);
    var at = w + n * w;
    var i: usize = 0;
    while (i < n and at < body.len) : (i += 1) {
        const end = std.mem.indexOfScalarPos(u8, body, at, 0) orelse break;
        try out.append(a, body[at..end]);
        at = end + 1;
    }
    return out.items;
}

const FortranOut = struct { obj: std.Build.LazyPath, mods: std.Build.LazyPath };

fn fortranOne(ctx: *const Ctx, dir: []const u8, file: []const u8, mod_deps: []const std.Build.LazyPath) FortranOut {
    const b = ctx.b;
    // flang (ctx.flang, found in build()), -O2 on every platform, as configure-only.sh
    // captures it; -module-dir sets and searches the module output dir.
    // Windows' own Makeconf.win default is -O3; -O2 there too (R's check
    // passes with it, -O3 was never tried). (gfortran, which flang
    // replaced everywhere, had to be capped at -O1 on macOS: it silently
    // miscompiled R's complex LAPACK, zgesdd, at -O2.)
    // -fpic is meaningless on Windows (PE has no PIC distinction; flang
    // reports it as an unused argument on every file) — omit it there.
    const run = b.addSystemCommand(&.{ ctx.flang, "-O2", "-c" });
    if (ctx.os != .windows) run.addArg("-fpic");
    // macOS: flang stamps its objects with the host SDK's version (minos
    // 26.0 on a macOS 26 machine) unless given the floor, and zig's link
    // relabels them 13.0 without a word. The flag rather than
    // MACOSX_DEPLOYMENT_TARGET: flang lets the flag win over the variable.
    if (ctx.os == .macos) run.addArg(floors.macos_min_flag);
    run.setName(b.fmt("flang {s}/{s}", .{ dir, file }));
    run.addFileArg(ctx.path(b.fmt("{s}/{s}", .{ dir, file })));
    run.addArg("-o");
    const stem = file[0..std.mem.lastIndexOfScalar(u8, file, '.').?];
    const obj = run.addOutputFileArg(b.fmt("{s}.o", .{stem}));
    run.addArg("-module-dir");
    const mods = run.addOutputDirectoryArg("mods");
    for (mod_deps) |d| run.addPrefixedDirectoryArg("-I", d);
    return .{ .obj = obj, .mods = mods };
}

fn fortranGroup(ctx: *const Ctx, dir: []const u8, files: []const []const u8, mod_deps: []const std.Build.LazyPath) []std.Build.LazyPath {
    const b = ctx.b;
    var objs = std.ArrayList(std.Build.LazyPath).empty;
    for (files) |f| {
        const r = fortranOne(ctx, dir, f, mod_deps);
        objs.append(b.allocator, r.obj) catch @panic("OOM");
    }
    return objs.items;
}

// ----------------------------------------------------------------------
// configure replay: substitution table + template processing
// ----------------------------------------------------------------------

/// The vendored config.h/Rconfig.h/subst.txt are a pure function of
/// (platform, pixi.lock, R version) — see FINALIZATION.md F2.1. An R
/// version bump would silently build with stale feature flags if nothing
/// checked this, so GENERATED_FROM records the version they were captured
/// from and every build compares it against r_version.
fn checkConfigFreshness(b: *std.Build, io: std.Io, config_dir: []const u8) !void {
    const path = rootPath(b, b.fmt("{s}/GENERATED_FROM", .{config_dir}));
    const raw = std.Io.Dir.cwd().readFileAlloc(io, path, b.allocator, .limited(256)) catch {
        // No dir at all is the normal state of a (platform, variant) pair
        // nobody has captured yet — e.g. minimal before its first
        // gen-config.yaml run on that platform — not a corrupted checkout.
        std.Io.Dir.cwd().access(io, rootPath(b, config_dir), .{}) catch {
            std.debug.print("error: no vendored config for this platform/variant yet ({s}) — capture one with `pixi run -e <env> configure` + `pixi run -e <env> bash zigbuild/tools/gen-subst.sh` on that platform (or the gen-config workflow), see .github/devdocs/feat-zig-build/PLAN.md's \"Regenerating the vendored config\"\n", .{config_dir});
            return error.MissingVendoredConfig;
        };
        std.debug.print("error: {s} not found — the vendored config dir is missing its GENERATED_FROM marker\n", .{path});
        return error.MissingGeneratedFromMarker;
    };
    const generated_from = std.mem.trim(u8, raw, " \n\r\t");
    if (!std.mem.eql(u8, generated_from, r_version)) {
        std.debug.print(
            \\error: {s} was generated from R {s}, but build.zig
            \\targets R {s}. The vendored config.h/Rconfig.h/subst.txt are a pure
            \\function of (platform, variant, pixi.lock, R version) and must be
            \\regenerated, on that platform (or by the gen-config workflow):
            \\  1. pixi run configure   (writes build/obj-{s}-<variant>/config.status;
            \\     use `pixi run -e full configure` / `-e minimal` for those variants)
            \\  2. pixi run bash zigbuild/tools/gen-subst.sh   (writes subst.txt,
            \\     config.h, Rconfig.h and GENERATED_FROM into {s}/;
            \\     `pixi run -e full|minimal bash zigbuild/tools/gen-subst.sh` for those)
            \\Windows has no configure: the win-* dirs are R's src/gnuwin32/fixed/h
            \\files with the edits their PROVENANCE lists.
            \\See .github/devdocs/feat-zig-build/PLAN.md's "Regenerating the vendored
            \\config" section.
            \\
        , .{ config_dir, generated_from, r_version, r_version, config_dir });
        return error.StaleVendoredConfig;
    }
}

/// The S-table's feature switches into ctx (every OS, once subst.txt is
/// loaded), then checkVariantConfig. ctx.openmp: R's own C compiles with
/// -fopenmp and links libomp; ctx.devcairo: grDevices' cairo device is
/// built. (Packages' OpenMP is Makeconf's, from the S-table, which
/// checkVariantConfig holds to the variant table.)
fn applyVariantConfig(ctx: *Ctx, io: std.Io) !void {
    ctx.openmp = (try substKey(ctx, "R_OPENMP_CFLAGS")).len > 0;
    ctx.devcairo = (try substKey(ctx, "BUILD_DEVCAIRO_TRUE")).len == 0;
    try checkVariantConfig(ctx, io);
    try checkCompilerPlaceholders(ctx, io);
    // CC_VER and FC_VER, R_compiled_by()'s two strings: this build's
    // compilers (versionLine), on every OS. Windows' config.h takes them
    // through substitute(); unix's through setDefine, and no unix file
    // reads the S-table's two (R's only @CC_VER@ users are gnuwin32's
    // config.h and src/include/Makefile.win), one rule all the same.
    try ctx.subst.put("CC_VER", ctx.cc_ver);
    try ctx.subst.put("FC_VER", ctx.fc_ver);
    if (ctx.tcltk_addon and !ctx.feat.tcltk) try addTcltk(ctx, io);
}

/// The vendored config names no compiler (b15-rzig RV3, chore-review-
/// consistency N9): config.h's CC_VER and FC_VER are "@CC_VER@" and
/// "@FC_VER@" on every OS, as gnuwin32's config.h has them, and so are a
/// unix subst.txt's (Windows' has neither key). build.zig writes this
/// build's compilers there (applyVariantConfig), so a capture's names
/// would change no output, but they would mislead a reader and make every
/// new capture differ from the vendored dir. A capture (gen-subst.sh)
/// records configure's compilers: these four lines are put back by hand
/// before it is vendored, and this stops the build until they are.
fn checkCompilerPlaceholders(ctx: *const Ctx, io: std.Io) !void {
    const b = ctx.b;
    const config_h = try std.Io.Dir.cwd().readFileAlloc(io, rootPath(b, b.fmt("{s}/config.h", .{ctx.config_dir})), b.allocator, .limited(4 * 1024 * 1024));
    var bad: usize = 0;
    inline for (.{ "CC_VER", "FC_VER" }) |name| {
        const want = "@" ++ name ++ "@";
        const have = defineValue(config_h, name) orelse "(no such line)";
        if (!std.mem.eql(u8, have, "\"" ++ want ++ "\"")) {
            std.debug.print("error: {s}/config.h: #define {s} {s}, not \"{s}\"\n", .{ ctx.config_dir, name, have, want });
            bad += 1;
        }
        if (ctx.subst.get(name)) |v| if (!std.mem.eql(u8, v, want)) {
            std.debug.print("error: {s}/subst.txt: S[\"{s}\"]=\"{s}\", not \"{s}\"\n", .{ ctx.config_dir, name, v, want });
            bad += 1;
        };
    }
    if (bad > 0) {
        std.debug.print("error: {s} names a compiler in CC_VER/FC_VER: write the placeholders there (config.h `#define CC_VER \"@CC_VER@\"`, subst.txt `S[\"CC_VER\"]=\"@CC_VER@\"`, the same for FC_VER); build.zig fills them from this build's compilers\n", .{ctx.config_dir});
        return error.VendoredCompilerName;
    }
}

/// -Dtcltk: the variant (slim) with Tcl/Tk on top, for the conda build's
/// r-zig-tcltk add-on. The Tcl/Tk keys of the same platform's full config
/// (use_tcltk, TCL_CONFIG, TK_CONFIG, TCLTK_CPPFLAGS, TCLTK_LIBS; Windows'
/// subst.txt has TCLTK_LIBS only) replace the variant's empty ones, and
/// config.h defines HAVE_TCLTK (tcltkConfigH); Makeconf takes their
/// env-relative form (makeconfValue). Everything else follows
/// ctx.feat.tcltk, as for full. Run after checkVariantConfig, which
/// compares the vendored dir with the variant itself.
fn addTcltk(ctx: *Ctx, io: std.Io) !void {
    const b = ctx.b;
    const dash = std.mem.lastIndexOfScalar(u8, ctx.config_dir, '-').?;
    const full_dir = b.fmt("{s}-full", .{ctx.config_dir[0..dash]});
    const raw = try std.Io.Dir.cwd().readFileAlloc(io, rootPath(b, b.fmt("{s}/subst.txt", .{full_dir})), b.allocator, .limited(4 * 1024 * 1024));
    var lines = std.mem.splitScalar(u8, raw, '\n');
    while (lines.next()) |raw_line| {
        const line = std.mem.trimEnd(u8, raw_line, "\r");
        inline for (.{ "use_tcltk", "TCL_CONFIG", "TK_CONFIG", "TCLTK_CPPFLAGS", "TCLTK_LIBS" }) |key| {
            const head = "S[\"" ++ key ++ "\"]=\"";
            if (std.mem.startsWith(u8, line, head) and std.mem.endsWith(u8, line, "\"")) {
                const val = line[head.len .. line.len - 1];
                try ctx.subst.put(key, try std.mem.replaceOwned(u8, b.allocator, val, "@ZR_CONDA@", ctx.conda));
                // Makeconf's form, as loadSubstFile's: $(R_HOME)/../.. for the env
                if (std.mem.indexOf(u8, val, "@ZR_CONDA@") != null) try ctx.mk_subst.put(key, try makeconfValue(ctx, val));
            }
        }
    }
    if (std.mem.trim(u8, ctx.subst.get("TCLTK_LIBS") orelse "", " ").len == 0) {
        std.debug.print("error: -Dtcltk: {s}/subst.txt has no TCLTK_LIBS\n", .{full_dir});
        return error.MissingSubstKey;
    }
    ctx.feat.tcltk = true;
}

/// config.h with HAVE_TCLTK defined when -Dtcltk added Tcl/Tk (addTcltk):
/// capabilities("tcltk") and R --gui=Tk, as full's.
fn tcltkConfigH(ctx: *const Ctx, raw: []const u8) ![]const u8 {
    if (!ctx.tcltk_addon or !ctx.feat.tcltk or hasDefine(raw, "HAVE_TCLTK")) return raw;
    const undef = "/* #undef HAVE_TCLTK */";
    if (std.mem.indexOf(u8, raw, undef) == null) {
        std.debug.print("error: -Dtcltk: no '{s}' line in {s}/config.h\n", .{ undef, ctx.config_dir });
        return error.NoSuchDefine;
    }
    return std.mem.replaceOwned(u8, ctx.b.allocator, raw, undef, "#define HAVE_TCLTK 1");
}

/// A key subst.txt must have; a missing one stops the build by name
/// (ctx.subst.get(key).? would panic with no word of which).
fn substKey(ctx: *const Ctx, key: []const u8) ![]const u8 {
    return ctx.subst.get(key) orelse {
        std.debug.print("error: {s}/subst.txt has no {s}\n", .{ ctx.config_dir, key });
        return error.MissingSubstKey;
    };
}

/// Whether `text` (a config.h) has a `#define <name>` line; `/* #undef
/// <name> */` and a commented-out `// #define` are not one.
fn hasDefine(text: []const u8, name: []const u8) bool {
    return defineValue(text, name) != null;
}

/// The value of `text`'s (a config.h) `#define <name> <value>` line, the
/// rest of the line trimmed ("" for a bare `#define <name>`); null when
/// it has none.
fn defineValue(text: []const u8, name: []const u8) ?[]const u8 {
    var lines = std.mem.splitScalar(u8, text, '\n');
    while (lines.next()) |raw| {
        const line = std.mem.trimEnd(u8, raw, "\r");
        const rest = if (std.mem.startsWith(u8, line, "#define ")) line["#define ".len..] else continue;
        const end = std.mem.indexOfAny(u8, rest, " \t") orelse rest.len;
        if (std.mem.eql(u8, rest[0..end], name)) return std.mem.trim(u8, rest[end..], " \t");
    }
    return null;
}

fn hasToken(text: []const u8, tok: []const u8) bool {
    var it = std.mem.tokenizeAny(u8, text, " \t");
    while (it.next()) |t| if (std.mem.eql(u8, t, tok)) return true;
    return false;
}

/// The vendored config dir against the variant table (variantFeatures),
/// on every OS: a hand edit of a win-* dir, or a unix capture that does
/// not match its variant, stops the build here, with one line per
/// disagreement, instead of building something between two variants
/// (2026-11-14, chore-release-11 PLAN.md finding 23). It only reads:
/// nothing it checks changes what is built.
fn checkVariantConfig(ctx: *const Ctx, io: std.Io) !void {
    const b = ctx.b;
    const f = ctx.feat;
    const config_h = try std.Io.Dir.cwd().readFileAlloc(io, rootPath(b, b.fmt("{s}/config.h", .{ctx.config_dir})), b.allocator, .limited(4 * 1024 * 1024));
    const rconfig_h = try std.Io.Dir.cwd().readFileAlloc(io, rootPath(b, b.fmt("{s}/Rconfig.h", .{ctx.config_dir})), b.allocator, .limited(1024 * 1024));
    const Row = struct { file: []const u8, what: []const u8, want: bool, have: bool };
    var rows = std.ArrayList(Row).empty;
    const defines = [_]struct { []const u8, bool }{
        .{ "ENABLE_NLS", f.nls },
        .{ "HAVE_TCLTK", f.tcltk },
        .{ "HAVE_JPEG", f.jpeg },
        .{ "HAVE_TIFF", f.tiff },
        .{ "HAVE_PNG", f.png },
        .{ "USE_ICU", f.icu },
        .{ "USE_LIBDEFLATE", f.libdeflate },
        .{ "SUPPORT_OPENMP", f.openmp_r },
        .{ "HAVE_OPENMP_SIMDRED", f.openmp_r },
        .{ "HAVE_LIBREADLINE", f.readline },
        .{ "R_MEMORY_PROFILING", f.memory_profiling },
        // every variant, every OS: iconvlist() takes the linked converter's
        // own list, and no utils/iconvlist ships (installStaticTree)
        .{ "HAVE_ICONVLIST", true },
    };
    for (defines) |d| try rows.append(b.allocator, .{ .file = "config.h", .what = d[0], .want = d[1], .have = hasDefine(config_h, d[0]) });
    // unix configure defines HAVE_OPENMP whenever the compiler has it,
    // --disable-openmp (minimal) included; Windows' fixed config.h is the
    // switch itself
    if (ctx.os == .windows) try rows.append(b.allocator, .{ .file = "config.h", .what = "HAVE_OPENMP", .want = f.openmp_r, .have = hasDefine(config_h, "HAVE_OPENMP") });
    try rows.append(b.allocator, .{ .file = "Rconfig.h", .what = "ENABLE_NLS", .want = f.nls, .have = hasDefine(rconfig_h, "ENABLE_NLS") });
    const bitmap = try substKey(ctx, "BITMAP_LIBS");
    const keys = [_]struct { []const u8, bool, bool }{
        .{ "R_OPENMP_CFLAGS non-empty", f.openmp_r, (try substKey(ctx, "R_OPENMP_CFLAGS")).len > 0 },
        .{ "SHLIB_OPENMP_CFLAGS non-empty", f.openmp_pkgs, (try substKey(ctx, "SHLIB_OPENMP_CFLAGS")).len > 0 },
        .{ "BUILD_DEVCAIRO_TRUE empty", f.cairo, (try substKey(ctx, "BUILD_DEVCAIRO_TRUE")).len == 0 },
        .{ "TCLTK_LIBS non-empty", f.tcltk, std.mem.trim(u8, try substKey(ctx, "TCLTK_LIBS"), " ").len > 0 },
        .{ "BITMAP_LIBS non-empty", f.png or f.jpeg or f.tiff, std.mem.trim(u8, bitmap, " ").len > 0 },
        .{ "-ljpeg in BITMAP_LIBS", f.jpeg, hasToken(bitmap, "-ljpeg") },
        .{ "-ltiff in BITMAP_LIBS", f.tiff, hasToken(bitmap, "-ltiff") },
    };
    for (keys) |k| try rows.append(b.allocator, .{ .file = "subst.txt", .what = k[0], .want = k[1], .have = k[2] });
    if (ctx.os == .windows) {
        // Windows-only keys (MkRules.rules' names): unix carries ICU and
        // libdeflate inside LIBS, which config.h's USE_* already cover
        try rows.append(b.allocator, .{ .file = "subst.txt", .what = "ICU_LIBS non-empty", .want = f.icu, .have = (try substKey(ctx, "ICU_LIBS")).len > 0 });
        try rows.append(b.allocator, .{ .file = "subst.txt", .what = "LIBDEFLATE_LIBS non-empty", .want = f.libdeflate, .have = (try substKey(ctx, "LIBDEFLATE_LIBS")).len > 0 });
    } else {
        try rows.append(b.allocator, .{ .file = "subst.txt", .what = "USE_NLS yes", .want = f.nls, .have = std.mem.eql(u8, try substKey(ctx, "USE_NLS"), "yes") });
    }
    var bad: usize = 0;
    for (rows.items) |r| {
        if (r.want == r.have) continue;
        bad += 1;
        std.debug.print("error: {s}/{s}: {s} is {s}, but the variant table (variantFeatures, {s} on {s}) says {s}\n", .{
            ctx.config_dir,                  r.file,                r.what,
            if (r.have) "true" else "false", @tagName(ctx.variant), @tagName(ctx.os),
            if (r.want) "true" else "false",
        });
    }
    if (bad > 0) {
        std.debug.print("error: {d} disagreement(s) between {s} and the variant table in build.zig; fix the config dir (or the table, for a deliberate change)\n", .{ bad, ctx.config_dir });
        return error.VariantConfigMismatch;
    }
}

/// Parses a vendored `zigbuild/config/<platform>-<variant>/subst.txt`
/// (`S["KEY"]="VALUE"` lines, `@ZR_*@` machine-path placeholders) into
/// `ctx.subst`. Generic across every platform that has a subst.txt at
/// all — unix's has one because it's a real captured `config.status`
/// S-table; Windows' is hand-populated (gnuwin32 has no config.status to
/// replay — see gen-subst.sh's own permanent Windows refusal) but is the
/// exact same file format, read by this exact same parser, so the same
/// `applyLinkFlags(ctx, mod, ctx.subst.get("KEY").?)` call shape works
/// identically on every platform. `loadSubstTable` below wraps this with
/// unix-only template-var extras that Windows' Makeconf.win has no
/// equivalent need for (it's substituted via its own separate
/// find/replace list, not `ctx.subst`/`substitute()` — see buildWindows's
/// own Makeconf.win handling).
fn loadSubstFile(ctx: *Ctx, io: std.Io, config_dir: []const u8) !void {
    const b = ctx.b;
    const raw = try std.Io.Dir.cwd().readFileAlloc(io, rootPath(b, b.fmt("{s}/subst.txt", .{config_dir})), b.allocator, .limited(4 * 1024 * 1024));
    var lines = std.mem.splitScalar(u8, raw, '\n');
    while (lines.next()) |raw_line| {
        // Tolerate CRLF: a checkout with core.autocrlf=true (how GitHub's
        // windows-latest runners ship Git) hands us `S["KEY"]="VALUE"\r`,
        // and without this the trailing `"\r` survived into every value —
        // WIN_RGRAPHAPP_LIBS's last token became `-lmsimg32"\r`, a name
        // zig's mingw import-lib existence check could not even stat
        // ("failed to check zig installation for DLL import libs:
        // Unexpected" — Win32 ERROR_INVALID_NAME has no zig error mapping).
        // .gitattributes now forces LF on checkout too; this is the belt
        // to those braces, for any local clone with autocrlf on.
        const line = std.mem.trimEnd(u8, raw_line, "\r");
        // format: S["KEY"]="VALUE"
        if (!std.mem.startsWith(u8, line, "S[\"")) continue;
        const key_end = std.mem.indexOf(u8, line, "\"]=\"") orelse continue;
        const key = line[3..key_end];
        var val: []const u8 = line[key_end + 4 ..];
        if (val.len > 0 and val[val.len - 1] == '"') val = val[0 .. val.len - 1];
        // Tools configure found in the env become bare names, looked up on
        // PATH when used (phase A5); the compilers (rzig) are
        // R_HOME/bin/toolchain, where build.zig installs them (F1.4, F3).
        // Neither records a path of the build machine.
        var v = try std.mem.replaceOwned(u8, b.allocator, val, "@ZR_CONDA@/bin/", "");
        v = try std.mem.replaceOwned(u8, b.allocator, v, "@ZR_CONDA@", ctx.conda);
        v = try std.mem.replaceOwned(u8, b.allocator, v, "@ZR_SRC@", ctx.src_abs);
        v = try std.mem.replaceOwned(u8, b.allocator, v, "@ZR_OBJ@", ctx.rhome);
        v = try std.mem.replaceOwned(u8, b.allocator, v, "@ZR_PREFIX@", ctx.prefix);
        v = try std.mem.replaceOwned(u8, b.allocator, v, "@ZR_TOOLCHAIN@", "$(R_HOME)/bin/toolchain");
        v = try std.mem.replaceOwned(u8, b.allocator, v, "@ZR_ROOT@", rootPath(b, "."));
        // flang's runtime dir (see gen-subst.sh): resolved by findFlangRt at
        // build time so the LLVM major never gets baked into Makeconf.
        if (std.mem.indexOf(u8, v, "@ZR_FLANGRT_DIR@") != null) {
            // FLIBS/FLIBS_IN_SO name the static archive, not `-L<dir>
            // -lflang_rt.runtime`: the dir also holds the shared runtime,
            // which a native macOS link prefers (linux's pinned target
            // already took the .a). libR links it statically too, and a
            // compiled Fortran package has to load without the toolchain,
            // so no rpath into it can be relied on (feat-no-host-paths).
            v = try std.mem.replaceOwned(u8, b.allocator, v, "-L@ZR_FLANGRT_DIR@ -lflang_rt.runtime", "@ZR_FLANGRT_DIR@/libflang_rt.runtime.a");
            v = try std.mem.replaceOwned(u8, b.allocator, v, "@ZR_FLANGRT_DIR@", ctx.flangrt_dir);
        }
        // config.status escapes for awk: \$ → $ and \" → " (checked: no
        // vendored value contains a literal \\, so unescape order is safe)
        v = try std.mem.replaceOwned(u8, b.allocator, v, "\\$", "$");
        v = try std.mem.replaceOwned(u8, b.allocator, v, "\\\"", "\"");
        try ctx.subst.put(try b.allocator.dupe(u8, key), v);
        // Makeconf's form of a value that names the build environment
        // (CPPFLAGS, LDFLAGS, LIBS_PKGS, FLIBS_IN_SO, TCLTK_*, the
        // R_CONFIG_ARGS comment): see makeconfValue.
        for ([_][]const u8{ "@ZR_CONDA@", "@ZR_PREFIX@", "@ZR_FLANGRT_DIR@" }) |ph| {
            if (std.mem.indexOf(u8, val, ph) != null) {
                try ctx.mk_subst.put(try b.allocator.dupe(u8, key), try makeconfValue(ctx, val));
                break;
            }
        }
    }
}

/// etc/Makeconf's form of a subst.txt value (feat-no-host-paths F1.5): the
/// tree that ships carries no path of the machine that built it. The
/// environment is written $(R_HOME)/../.., which make expands where it
/// runs: the conda env, the standalone prefix, the wheel's r_zig/R (on
/// Windows R_HOME is <prefix>/Library/lib/R, so it is <prefix>/Library).
/// The flang runtime is -lflang_rt.runtime, which rzig (zig-cc and
/// zig-cxx) turns into the static archive of the flang zig-fc runs,
/// whatever its LLVM major. R's own build keeps the absolute values in
/// ctx.subst.
fn makeconfValue(ctx: *const Ctx, raw: []const u8) ![]const u8 {
    const a = ctx.b.allocator;
    var v = try std.mem.replaceOwned(u8, a, raw, "@ZR_CONDA@/bin/", "");
    // No rpath into the environment, and no CPPFLAGS/LDFLAGS (set empty in
    // build()): rzig adds them, the rpath for a conda env only
    // (zigbuild/tools/rzig/environment.zig, F3b). So the `# configure`
    // comment line (R_CONFIG_ARGS) loses its 'CPPFLAGS=…' and 'LDFLAGS=…'
    // words too, which would name flags the file does not use; the file is
    // the same in the conda package, the standalone tree and the wheel.
    v = try std.mem.replaceOwned(u8, a, v, " -Wl,-rpath,@ZR_CONDA@/lib", "");
    for ([_][]const u8{ " 'CPPFLAGS=", " 'LDFLAGS=" }) |word| {
        const i = std.mem.indexOf(u8, v, word) orelse continue;
        const end = std.mem.indexOfScalarPos(u8, v, i + word.len, '\'') orelse continue;
        v = try std.mem.concat(a, u8, &.{ v[0..i], v[end + 1 ..] });
    }
    v = try std.mem.replaceOwned(u8, a, v, "-L@ZR_FLANGRT_DIR@ -lflang_rt.runtime", "-lflang_rt.runtime");
    v = try std.mem.replaceOwned(u8, a, v, "@ZR_CONDA@", "$(R_HOME)/../..");
    v = try std.mem.replaceOwned(u8, a, v, "@ZR_PREFIX@", "$(R_HOME)/../..");
    v = try std.mem.replaceOwned(u8, a, v, "@ZR_TOOLCHAIN@", "$(R_HOME)/bin/toolchain");
    v = try std.mem.replaceOwned(u8, a, v, "\\$", "$");
    v = try std.mem.replaceOwned(u8, a, v, "\\\"", "\"");
    return v;
}

/// Makeconf's LIBS from the S-table's LIBS_PKGS: its -lm, -ldl, -lrt and
/// -lpthread words, in their order, and nothing else (no -L, no other
/// library). linux minimal: `-lrt -ldl -lm`; macOS: `-ldl -lm`.
fn makeconfLibs(a: std.mem.Allocator, raw: []const u8) ![]const u8 {
    var kept: std.ArrayList([]const u8) = .empty;
    var words = std.mem.tokenizeAny(u8, raw, " \t");
    while (words.next()) |w| {
        for ([_][]const u8{ "-lm", "-ldl", "-lrt", "-lpthread" }) |sys| {
            if (std.mem.eql(u8, w, sys)) {
                try kept.append(a, w);
                break;
            }
        }
    }
    return std.mem.join(a, " ", kept.items);
}

/// Whether two paths name the same directory, by real path (what
/// env.sh's same_dir compares with `pwd -P`). One that does not resolve, such as
/// an install prefix not made yet, names another.
fn samePhysicalDir(io: std.Io, a: std.mem.Allocator, x: []const u8, y: []const u8) bool {
    const rx = std.Io.Dir.cwd().realPathFileAlloc(io, x, a) catch return false;
    const ry = std.Io.Dir.cwd().realPathFileAlloc(io, y, a) catch return false;
    return std.mem.eql(u8, rx, ry);
}

fn pathExists(io: std.Io, p: []const u8) bool {
    std.Io.Dir.cwd().access(io, p, .{}) catch return false;
    return true;
}

/// The runtime data a tree that is not the env R is built in needs from
/// that env, installed with the tree (feat-no-host-paths F1.7: the
/// installed tree is the shipped tree on every OS, and
/// package-standalone.sh only archives it). The env's shared libraries
/// come after the bootstrap instead (vendorSteps), since which ones is a
/// walk over what the built binaries need. The conda build
/// (ctx.prefix_is_env) gets none of it:
/// the env's own packages (ca-certificates, a unix run dependency of
/// r-zig-slim; fontconfig, tk) provide it where conda-forge's libraries
/// look for it. Windows' tcltk is the one
/// exception, below.
///   - every OS, every variant but minimal: the bundled Liberation fonts
///     as <prefix>/fonts/liberation (installBundledFonts; patch 0021).
///   - unix: the env's CA bundle as <prefix>/ssl/cacert.pem, conda's
///     place for it (feat-standalone-toolchain B27 a), which etc/Renviron
///     names (finalRenviron); the build fails without it. fontconfig's
///     configuration as <prefix>/etc/fonts, without the env's own
///     directories (installFontconfig), when the env has one (minimal has
///     no fontconfig); R's cairo module loads it (patch 0020). full (the variant that builds
///     tcltk): Tcl's and Tk's script libraries and Tcl's modules as
///     <prefix>/lib/{tcl8.6,tk8.6,tcl8}, beside the libtcl and libtk
///     vendorSteps copies, the layout of a Tcl install; etc/Renviron
///     points TCL_LIBRARY at the first (finalRenviron).
///   - Windows, where the variant has tcltk (full; nothing at all
///     otherwise): the Tcl/Tk runtime in R_HOME/Tcl, where tcltk's .onLoad
///     loads it from (Tcl/bin as library.dynam's DLLpath, Tcl/lib as
///     TCLLIBPATH); the build fails without it. Also Tcl/Tk's headers in R_HOME/Tcl/include, for packages
///     that compile against Tcl/Tk (tkrplot): compile-time files, kept
///     in the base by T1 (feat-standalone-toolchain PLAN.md; below).
///     fontconfig's configuration as <prefix>/etc/fonts, written
///     (installWrittenFontconfig), for winCairo.dll's pango text (wave
///     18; patch 0025), which links zig-fontconfig. etc/Renviron.site
///     is written here for the conda build (Windows R reads Renviron.site,
///     not etc/Renviron, which finalRenviron writes for unix): it carries
///     MY_TCLTK: tcltk's .onLoad
///     (src/library/tcltk/R/windows/zzz.R) stops with "Tcl/Tk support
///     files were not installed" unless R_HOME/Tcl/bin exists or MY_TCLTK
///     names the directory of the Tcl/Tk DLLs, which in a conda env is the
///     tk package's Library/bin (tcl86t.dll finds its scripts in
///     Library/lib relative to itself).
///     `R --vanilla` skips Renviron.site, and on Windows no other file R
///     reads at startup, so there library(tcltk) needs MY_TCLTK set by
///     hand.
fn installEnvRuntime(ctx: *const Ctx, io: std.Io) !void {
    const b = ctx.b;
    try installBundledFonts(ctx, io);
    if (ctx.os != .windows) {
        if (ctx.prefix_is_env) return;
        // TLS trust. The vendored libcurl and OpenSSL are conda-forge's,
        // built with this env's paths compiled in (libcurl's default CA
        // file is <env>/ssl/cacert.pem, OpenSSL's directory <env>/ssl):
        // outside this machine every HTTPS request failed with "libcurl
        // error code 77: error adding trust anchors from file" (found
        // 2026-09-28; the wheel, built from this tree, had the same). Ship
        // the env's Mozilla bundle and set R_ZIG_CA_BUNDLE: R's libcurl.c,
        // patched (zigbuild/patches/), then takes CURL_CA_BUNDLE if the
        // user set one, else SSL_CERT_FILE, else this file, else the
        // system's bundle (b16 T9, B16-D50: env first), and passes it to
        // curl as CURLOPT_CAINFO, so the compiled-in path is never used,
        // with SSL_CERT_DIR or the system's certificate directory as
        // CURLOPT_CAPATH beside it (w18 D8 c). Not CURL_CA_BUNDLE itself:
        // Renviron exports to every program R starts, and curl or Python's
        // requests would drop their own trust for this frozen copy.
        // Packages never bind this libcurl, so it is R's module's alone:
        // on linux the vendored TLS stack has private sonames (vendorSteps,
        // libcurl.rz.4), on macOS the two-level namespace binds each
        // image to the library it names (b15-release F77, F80, R-D63).
        // Interim fix: the per-platform curl in
        // .github/devdocs/feat-no-host-paths/PLAN.md ("libcurl") replaces
        // it. Windows needs none of this: conda-forge's curl there uses
        // Schannel, the Windows certificate store.
        const ca = ctx.condaDir("ssl/cacert.pem");
        const ca_size = if (std.Io.Dir.cwd().statFile(io, ca, .{})) |st| st.size else |_| 0;
        if (ca_size == 0) {
            std.debug.print("error: {s} is missing or empty (ca-certificates not in the env?); the tree ships it as ssl/cacert.pem\n", .{ca});
            return error.MissingCaBundle;
        }
        b.getInstallStep().dependOn(&b.addInstallFileWithDir(.{ .cwd_relative = ca }, .{ .custom = "ssl" }, "cacert.pem").step);
        if (writesFonts(ctx, io)) {
            try installWrittenFontconfig(ctx, io);
        } else if (shipsFonts(ctx, io)) {
            try installFontconfig(ctx, io, .{ .custom = "etc/fonts" });
        }
        // tcltk (full). conda-forge's libtcl has the env's lib/tcl8.6
        // compiled in as its script library, and R starts Tcl with no
        // executable name to search from (Tcl_FindExecutable(NULL)), so
        // off this machine Tcl_Init found no init.tcl and library(tcltk)
        // failed. Tk's library and the modules (tcl8: msgcat, which
        // `clock` needs, http, ...) are found beside Tcl's: Tcl's auto_path
        // and module roots include [file dirname [info library]].
        if (ctx.feat.tcltk) {
            inline for (.{ "tcl8.6", "tk8.6", "tcl8" }) |d| {
                if (!pathExists(io, ctx.condaDir("lib/" ++ d))) {
                    std.debug.print("error: {s} is missing (tk not in the env?); the tree ships it as lib/{s}\n", .{ ctx.condaDir("lib/" ++ d), d });
                    return error.MissingTclTk;
                }
                try installEnvDir(ctx, io, ctx.condaDir("lib/" ++ d), .{ .custom = "lib/" ++ d }, &.{});
            }
        }
        return;
    }
    // fontconfig's configuration for winCairo.dll's pango text, as unix's
    // (wave 18; patches 0020, 0025)
    if (writesFonts(ctx, io)) try installWrittenFontconfig(ctx, io);
    // the env's zig-libs/<triple> (headers, archives, .pc files, tools) as
    // <prefix>/Library/zig-libs/<triple>, where etc/Rcmd_environ's
    // R_ZIG_LIBS (R_HOME/../../zig-libs) and rzig look: packages built
    // from source with the tree link the same static libraries as R
    // (one R on Windows, wave 18, WIN-2 a). The conda build's prefix is
    // the env, which has them.
    if (!ctx.prefix_is_env) if (ctx.ziglibs) |z|
        try installEnvDir(ctx, io, z, .{ .custom = b.fmt("Library/zig-libs/{s}", .{zigLibsTriple(ctx.os, ctx.target.result.cpu.arch)}) }, &.{});
    var site = std.ArrayList(u8).empty;
    // Windows' other runtime data is all Tcl/Tk's: none without tcltk
    // (slim, minimal), whose tcltk is the stub.
    if (!ctx.feat.tcltk) {
        // nothing
    } else if (ctx.prefix_is_env) {
        // R_HOME is <env>/Library/lib/R, so this is <env>/Library/bin.
        // Renviron expands a nested default only when it is a whole ${...}
        // term, hence the helper variable (as finalRenviron's R_ZIG_ ones).
        try site.appendSlice(b.allocator, "R_ZIG_TCLTK=${R_HOME}/../../bin\nMY_TCLTK=${MY_TCLTK-${R_ZIG_TCLTK}}\n");
    } else {
        inline for (.{ "bin/tcl86t.dll", "bin/tk86t.dll", "lib/tcl8.6", "lib/tk8.6", "lib/tcl8" }) |sub| {
            if (!pathExists(io, ctx.condaDir(sub))) {
                std.debug.print("error: {s} is missing (tk not in the env?); the tree ships Tcl/Tk in R_HOME/Tcl\n", .{ctx.condaDir(sub)});
                return error.MissingTclTk;
            }
        }
        // The DLLs only in Tcl/bin, CRAN's layout: a copy in bin/x64 wins
        // the search order and then looks for init.tcl relative to itself
        // (vendor.zig keeps them out of bin/x64).
        inline for (.{ "tcl86t.dll", "tk86t.dll" }) |dll| {
            b.getInstallStep().dependOn(&b.addInstallFileWithDir(.{ .cwd_relative = ctx.condaDir("bin/" ++ dll) }, ctx.rhomeInstallDir("Tcl/bin"), dll).step);
        }
        // tcl8 holds Tcl's modules (msgcat, which `clock` needs, http,
        // platform, tcltest); Tcl looks for them under the parent of its
        // script library, Tcl/lib.
        inline for (.{ "tcl8.6", "tk8.6", "tcl8" }) |d| {
            try installEnvDir(ctx, io, ctx.condaDir("lib/" ++ d), ctx.rhomeInstallDir("Tcl/lib/" ++ d), &.{});
        }
        // Tcl/Tk's headers in Tcl/include, where Makeconf's TCLTK_CPPFLAGS
        // (-I "$(TCL_HOME)/include") and packages' Makevars.win look, as
        // in CRAN's R_HOME/Tcl. They are compile-time files, the one
        // exception to "compile-time files go in the toolchain"
        // (feat-standalone-toolchain PLAN.md, T1). Without them a tree
        // used alone compiled no Tcl/Tk C code: tkrplot stopped at
        // "'tk.h' file not found". The set is tcl.h, tk.h and
        // tkPlatDecls.h (Tk_GetHWND and the rest) with what they include,
        // from conda-forge's win-64 tk; tk.h includes X11/Xlib.h, Tk's own
        // stand-in for Xlib on Windows. Left out: tk's other 15 headers
        // (tclOO, tclTomMath, itcl, tdbc, and the X11 headers none of
        // these include).
        inline for (.{
            "tcl.h",            "tclDecls.h",  "tclPlatDecls.h",
            "tk.h",             "tkDecls.h",   "tkPlatDecls.h",
            "tkIntXlibDecls.h", "X11/X.h",     "X11/Xfuncproto.h",
            "X11/Xlib.h",       "X11/Xutil.h", "X11/keysym.h",
            "X11/keysymdef.h",
        }) |h| {
            if (!pathExists(io, ctx.condaDir("include/" ++ h))) {
                std.debug.print("error: {s} is missing (tk not in the env?); the tree ships Tcl/Tk's headers in R_HOME/Tcl/include\n", .{ctx.condaDir("include/" ++ h)});
                return error.MissingTclTk;
            }
            b.getInstallStep().dependOn(&b.addInstallFileWithDir(.{ .cwd_relative = ctx.condaDir("include/" ++ h) }, ctx.rhomeInstallDir("Tcl/include"), h).step);
        }
    }
    if (site.items.len > 0) {
        const site_wf = b.addWriteFiles();
        const f = site_wf.add("Renviron.site", site.items);
        b.getInstallStep().dependOn(&b.addInstallFileWithDir(f, ctx.rhomeInstallDir("etc"), "Renviron.site").step);
    }
}

/// Install every file under `src`, a directory of the env, into `dest`,
/// following symlinks: conda-forge's fontconfig links etc/fonts/conf.d/
/// *.conf to ../../../share/fontconfig/conf.avail, which a tree outside
/// the env does not have, and std.Build's InstallDir skips symlinks
/// altogether; so each arrives as the file it names. A link to nothing,
/// or to a directory, is left out, and so are the paths in `except`
/// (relative to `src`, `/`-separated).
fn installEnvDir(ctx: *const Ctx, io: std.Io, src: []const u8, dest: std.Build.InstallDir, except: []const []const u8) !void {
    const b = ctx.b;
    var dir = try std.Io.Dir.cwd().openDir(io, src, .{ .iterate = true });
    defer dir.close(io);
    var it = try dir.walk(b.allocator);
    defer it.deinit();
    walk: while (try it.next(io)) |e| {
        const rel = try std.mem.replaceOwned(u8, b.allocator, e.path, "\\", "/");
        for (except) |x| if (std.mem.eql(u8, rel, x)) continue :walk;
        const from = b.fmt("{s}/{s}", .{ src, e.path });
        switch (e.kind) {
            .file => {},
            .sym_link => {
                const st = std.Io.Dir.cwd().statFile(io, from, .{}) catch continue;
                if (st.kind != .file) continue;
            },
            else => continue,
        }
        b.getInstallStep().dependOn(&b.addInstallFileWithDir(.{ .cwd_relative = from }, dest, b.dupe(e.path)).step);
    }
}

/// Whether R's generic families are the bundled Liberation fonts (patch
/// 0021; b16 T8, N15-33): every variant but minimal (B16-D43), on every
/// OS, the conda build too, whose fonts are its zig-font-ttf-liberation
/// dependency's (recipe/recipe.yaml).
fn bundlesFonts(ctx: *const Ctx) bool {
    return ctx.variant != .minimal;
}

/// The bundled fonts, for a tree that is not the env (installEnvRuntime;
/// patch 0021; b16 T8): zig-font-ttf-liberation's (libs-zig-pixi) files,
/// the env's fonts/liberation/*.ttf, at the same place in the tree,
/// <prefix>/fonts/liberation on every OS (Windows too: not Library/,
/// as the package has them), where R's devices find them from R_HOME;
/// in the base archive, as the devices need them. Its licence (the SIL
/// Open Font License) in R_HOME/share/licenses/zig-font-ttf-liberation,
/// as cairo's on Windows. unix trees also get the package's alias
/// snippet, etc/fonts/conf.avail/30-zig-liberation-aliases.conf, with
/// the env's etc/fonts (installFontconfig), which R's cairo module loads
/// before conf.d. The build fails without them: slim and full have the
/// package in every env (pixi.toml).
fn installBundledFonts(ctx: *const Ctx, io: std.Io) !void {
    const b = ctx.b;
    if (ctx.prefix_is_env or !bundlesFonts(ctx)) return;
    const src = ctx.absSub("{s}/fonts/liberation", .{ctx.conda});
    const license = ctx.absSub("{s}/share/licenses/zig-font-ttf-liberation/LICENSE", .{ctx.conda});
    var dir = std.Io.Dir.cwd().openDir(io, src, .{ .iterate = true }) catch |err| {
        std.debug.print("error: {s}: {t} (zig-font-ttf-liberation not in the env?); the tree ships the bundled fonts as fonts/liberation\n", .{ src, err });
        return error.MissingFonts;
    };
    defer dir.close(io);
    var n: usize = 0;
    var it = dir.iterate();
    while (try it.next(io)) |e| {
        if (e.kind != .file or !std.mem.endsWith(u8, e.name, ".ttf")) continue;
        b.getInstallStep().dependOn(&b.addInstallFileWithDir(.{ .cwd_relative = b.fmt("{s}/{s}", .{ src, e.name }) }, .{ .custom = "fonts/liberation" }, b.dupe(e.name)).step);
        n += 1;
    }
    if (n == 0 or !pathExists(io, b.fmt("{s}/LiberationSans-Regular.ttf", .{src})) or !pathExists(io, license)) {
        std.debug.print("error: {s} has no LiberationSans-Regular.ttf, or {s} is missing (zig-font-ttf-liberation)\n", .{ src, license });
        return error.MissingFonts;
    }
    b.getInstallStep().dependOn(&b.addInstallFileWithDir(.{ .cwd_relative = license }, ctx.rhomeInstallDir("share/licenses/zig-font-ttf-liberation"), "LICENSE").step);
}

/// Whether the tree ships fontconfig's configuration, etc/fonts, which
/// R's cairo module loads (patch 0020, R_ZIG_FONTCONFIG): a unix tree
/// that is not the env, from an env that has one (installFontconfig), or
/// whose fontconfig is zig-fontconfig's archive (writesFonts).
fn shipsFonts(ctx: *const Ctx, io: std.Io) bool {
    if (ctx.prefix_is_env) return false;
    if (ctx.os == .windows) return writesFonts(ctx, io);
    return pathExists(io, ctx.condaDir("etc/fonts/fonts.conf")) or writesFonts(ctx, io);
}

/// Whether build.zig writes the tree's fontconfig configuration
/// (installWrittenFontconfig; wave 17, decision D): a unix tree that is
/// not the env, R's cairo module linking zig-fontconfig's archive
/// (zig-libs' libfontconfig.a), which ships no fonts.conf (its
/// configuration is compiled in: libs CONTRACT.md, D185/D197), with the
/// bundled fonts (bundlesFonts).
fn writesFonts(ctx: *const Ctx, io: std.Io) bool {
    if (ctx.prefix_is_env or !bundlesFonts(ctx)) return false;
    // Windows: winCairo.dll links zig-fontconfig (linkWinZigCairo; wave 18)
    if (ctx.os == .windows) return pathExists(io, ctx.b.fmt("{s}/lib/libfontconfig.a", .{winZigLibs(ctx)}));
    const z = ctx.ziglibs orelse return false;
    if (pathExists(io, ctx.condaDir("etc/fonts/fonts.conf"))) return false;
    return pathExists(io, ctx.b.fmt("{s}/lib/libfontconfig.a", .{z}));
}

/// The tree's etc/fonts for zig-fontconfig (writesFonts): fonts.conf
/// (fontsConf), r-zig's own file (no package's: the records leave it
/// out), and conf.avail/30-zig-liberation-aliases.conf, the bundled
/// fonts' alias rules (zig-font-ttf-liberation's file, at its place in
/// the package). R's cairo module loads fonts.conf (patch 0020), then
/// that snippet (patch 0021), then conf.d when there is one (none here):
/// fontconfig resolves a relative <include> against FONTCONFIG_PATH or
/// its compiled-in directory, never the including file's (fcxml.c
/// FcParseInclude takes prefix="xdg" only), so fonts.conf cannot include
/// the snippet itself. No file names a build path.
fn installWrittenFontconfig(ctx: *const Ctx, io: std.Io) !void {
    const b = ctx.b;
    // the package's place on every OS (Windows too: not Library/)
    const alias = ctx.absSub("{s}/etc/fonts/conf.avail/30-zig-liberation-aliases.conf", .{ctx.conda});
    if (!pathExists(io, alias)) {
        std.debug.print("error: {s} is missing (zig-font-ttf-liberation): the tree's fontconfig configuration needs its alias rules\n", .{alias});
        return error.MissingFonts;
    }
    const wf = b.addWriteFiles();
    const conf = wf.add("fonts.conf", fontsConf(ctx.os));
    b.getInstallStep().dependOn(&b.addInstallFileWithDir(conf, .{ .custom = "etc/fonts" }, "fonts.conf").step);
    b.getInstallStep().dependOn(&b.addInstallFileWithDir(.{ .cwd_relative = alias }, .{ .custom = "etc/fonts/conf.avail" }, "30-zig-liberation-aliases.conf").step);
}

/// fonts.conf for zig-fontconfig (installWrittenFontconfig): R's bundled
/// Liberation fonts, <prefix>/fonts/liberation, relative to this file
/// (prefix="relative": <prefix>/etc/fonts/../../fonts/liberation), then
/// the system's and the user's font directories and caches, the ones
/// zig-fontconfig's compiled-in configuration has (libs CONTRACT.md,
/// D185/D197) and conda-forge's fonts.conf had without the env's: linux
/// /usr/share/fonts, /usr/local/share/fonts, the XDG data fonts and
/// ~/.fonts, the cache in the XDG cache directory; macOS the system's,
/// the local and the user's Library/Fonts and Apple's downloadable
/// font assets, the cache in ~/Library/Caches/fontconfig; Windows
/// %WINDIR%\Fonts and the user's fonts, the cache in
/// %LOCALAPPDATA%\fontconfig\cache (fontconfig's own names for them,
/// as zig-fontconfig's compiled-in Windows configuration; wave 18),
/// and R's symbol font in Liberation Sans first, as on linux.
fn fontsConf(os: Os) []const u8 {
    const head =
        \\<?xml version="1.0"?>
        \\<!DOCTYPE fontconfig SYSTEM "urn:fontconfig:fonts.dtd">
        \\<!-- r-zig: R's cairo module loads this file, then conf.avail/30-zig-liberation-aliases.conf (patches 0020, 0021); nothing else reads it. -->
        \\<fontconfig>
        \\  <description>r-zig: R's bundled fonts, then the system's and the user's</description>
        \\  <dir prefix="relative">../../fonts/liberation</dir>
        \\
    ;
    const tail =
        \\  <config>
        \\    <rescan><int>30</int></rescan>
        \\  </config>
        \\</fontconfig>
        \\
    ;
    return switch (os) {
        .macos => head ++
            \\  <dir>/System/Library/Fonts</dir>
            \\  <dir>/Library/Fonts</dir>
            \\  <dir>~/Library/Fonts</dir>
            \\  <dir>/System/Library/Assets/com_apple_MobileAsset_Font3</dir>
            \\  <dir>/System/Library/Assets/com_apple_MobileAsset_Font4</dir>
            \\  <dir>/System/Library/AssetsV2/com_apple_MobileAsset_Font7</dir>
            \\  <cachedir>~/Library/Caches/fontconfig</cachedir>
            \\
        ++ tail,
        .windows => head ++
            \\  <dir>WINDOWSFONTDIR</dir>
            \\  <dir>WINDOWSUSERFONTDIR</dir>
            \\  <cachedir>LOCAL_APPDATA_FONTCONFIG_CACHE</cachedir>
            \\  <!-- R's symbol font ("Symbol", cairoSymbolFont's default) in Liberation Sans first, as on linux, which has no Symbol: Windows' symbol.ttf is symbol-encoded, and pango falls back from it per glyph -->
            \\  <alias binding="same">
            \\    <family>Symbol</family>
            \\    <prefer><family>Liberation Sans</family></prefer>
            \\  </alias>
            \\
        ++ tail,
        else => head ++
            \\  <dir>/usr/share/fonts</dir>
            \\  <dir>/usr/local/share/fonts</dir>
            \\  <dir prefix="xdg">fonts</dir>
            \\  <dir>~/.fonts</dir>
            \\  <cachedir prefix="xdg">fontconfig</cachedir>
            \\  <cachedir>~/.fontconfig</cachedir>
            \\
        ++ tail,
    };
}

/// fontconfig's configuration, for a unix tree that is not the env
/// (installEnvRuntime): the env's etc/fonts, without the env. conda-forge
/// builds fontconfig with the env as its prefix, so its fonts.conf names
/// <env>/share/fonts and <env>/fonts as font directories and
/// <env>/var/cache/fontconfig as the first cache (linux; macOS only the
/// cache), and conf.d/README says the
/// env's share/fontconfig/conf.avail holds the conf.d files. fonts.conf is
/// installed without those lines (fontsConfWithoutEnv), README not at all
/// (fontconfig reads only conf.d's *.conf files, and this tree's are
/// copies, not links into conf.avail). What remains are the system's and
/// the user's font directories and caches: /usr/share/fonts on linux,
/// /System/Library/Fonts and the rest on macOS, then the XDG ones and
/// ~/.fonts; the cache in the XDG cache directory (~/.cache/fontconfig)
/// and ~/.fontconfig. R's cairo module makes it fontconfig's current
/// configuration when it loads (patch 0020), since the vendored
/// libfontconfig names only the build env's etc/fonts; nothing is
/// exported to the environment (b15-release F76, R-D63).
fn installFontconfig(ctx: *const Ctx, io: std.Io, dest: std.Build.InstallDir) !void {
    const b = ctx.b;
    const src = ctx.condaDir("etc/fonts");
    try installEnvDir(ctx, io, src, dest, &.{ "fonts.conf", "conf.d/README" });
    const raw = try std.Io.Dir.cwd().readFileAlloc(io, b.fmt("{s}/fonts.conf", .{src}), b.allocator, .limited(1024 * 1024));
    const wf = b.addWriteFiles();
    const conf = wf.add("fonts.conf", try fontsConfWithoutEnv(ctx, io, raw));
    b.getInstallStep().dependOn(&b.addInstallFileWithDir(conf, dest, "fonts.conf").step);
}

/// `raw`, an env's fonts.conf, without the lines that name the env (as
/// written, or resolved, with either separator). Each is one <dir> or
/// <cachedir> element on a line of its own, as fontconfig writes the file
/// (fonts.conf.in); a line naming the env that is not one of those stops
/// the build, so a change in fontconfig's format cannot ship the env's
/// path or a broken file. Also without its `<include ...>conf.d</include>`
/// line, which names the env too: fontconfig looks a relative include up
/// in FONTCONFIG_PATH, else in its compiled-in directory, the build env's
/// etc/fonts. R's cairo module loads the tree's conf.d after this file
/// instead (patch 0020; b15-release R-D63); a fonts.conf without that line
/// stops the build.
fn fontsConfWithoutEnv(ctx: *const Ctx, io: std.Io, raw: []const u8) ![]u8 {
    const b = ctx.b;
    const a = b.allocator;
    var forms = std.ArrayList([]const u8).empty;
    const real = std.Io.Dir.cwd().realPathFileAlloc(io, ctx.conda, a) catch ctx.conda;
    for ([_][]const u8{ ctx.conda, real }) |p| {
        try forms.append(a, p);
        try forms.append(a, try std.mem.replaceOwned(u8, a, p, "\\", "/"));
        try forms.append(a, try std.mem.replaceOwned(u8, a, p, "/", "\\"));
    }
    var out = std.ArrayList(u8).empty;
    var lines = std.mem.splitScalar(u8, raw, '\n');
    var first = true;
    var conf_d = false;
    while (lines.next()) |line| {
        if (std.mem.eql(u8, std.mem.trim(u8, line, " \t\r"), "<include ignore_missing=\"yes\">conf.d</include>")) {
            conf_d = true;
            if (!first) try out.append(a, '\n');
            first = false;
            try out.appendSlice(a, "\t<!-- r-zig: conf.d is loaded after this file by R's cairo module (patch 0020) -->");
            continue;
        }
        const names_env = for (forms.items) |f| {
            if (std.mem.indexOf(u8, line, f) != null) break true;
        } else false;
        if (names_env) {
            const t = std.mem.trim(u8, line, " \t\r");
            const element = (std.mem.startsWith(u8, t, "<dir") and std.mem.endsWith(u8, t, "</dir>")) or
                (std.mem.startsWith(u8, t, "<cachedir") and std.mem.endsWith(u8, t, "</cachedir>"));
            if (!element) {
                std.debug.print("error: the env's fonts.conf names it outside a <dir> or <cachedir> line of its own:\n  {s}\n", .{line});
                return error.FontconfigNamesEnv;
            }
            continue;
        }
        if (!first) try out.append(a, '\n');
        first = false;
        try out.appendSlice(a, line);
    }
    if (!conf_d) {
        std.debug.print("error: the env's fonts.conf has no <include ignore_missing=\"yes\">conf.d</include> line, which R's cairo module replaces (patch 0020)\n", .{});
        return error.FontconfigNoConfD;
    }
    return out.items;
}

/// Fail the build when an installed text file (etc/Makeconf, libR.pc)
/// names the machine that built it: the conda env, the install prefix,
/// the R source, this checkout, rattler-build's build prefix, or a
/// subst.txt placeholder nothing replaced. Comment lines count: R CMD
/// config and humans read them too. Measured against the template the
/// text came from: only what substitution added counts, so a prefix of
/// /usr/local does not trip over Makeconf.in's own "/usr/local/lib"
/// comment (no rule about the characters around a match could tell that
/// from a leaked <prefix>/lib).
fn assertNoBuildPath(ctx: *const Ctx, name: []const u8, template: []const u8, text: []const u8) !void {
    const b = ctx.b;
    var needles = std.ArrayList([]const u8).empty;
    for ([_][]const u8{ ctx.conda, ctx.prefix, ctx.src_abs, rootPath(b, "."), b.graph.environ_map.get("BUILD_PREFIX") orelse "" }) |p| {
        if (p.len == 0) continue;
        try needles.append(b.allocator, p);
        // Windows paths appear with either separator
        try needles.append(b.allocator, try std.mem.replaceOwned(u8, b.allocator, p, "\\", "/"));
    }
    try needles.append(b.allocator, "@ZR_");
    for (needles.items) |n| {
        if (std.mem.count(u8, text, n) <= std.mem.count(u8, template, n)) continue;
        var lines = std.mem.splitScalar(u8, text, '\n');
        while (lines.next()) |line| {
            if (std.mem.indexOf(u8, line, n) != null) {
                std.debug.print("error: {s} names a build path ({s}):\n  {s}\n", .{ name, n, line });
                break;
            }
        }
        return error.BuildPathInInstalledFile;
    }
}

fn loadSubstTable(ctx: *Ctx, io: std.Io, config_dir: []const u8) !void {
    try loadSubstFile(ctx, io, config_dir);
    // template vars that are config.status *defaults*, not S-table entries
    try ctx.subst.put("abs_top_builddir", ctx.rhome);
    try ctx.subst.put("abs_top_srcdir", ctx.src_abs);
    try ctx.subst.put("top_srcdir", ctx.src_abs);
    try ctx.subst.put("srcdir", ctx.src_abs);
    try ctx.subst.put("VERSION", r_version);
    try ctx.subst.put("PACKAGE", "R");

    // r_c{c,xx}_rules_frag / r_objc_rules_frag: configure's AC_SUBST_FILE
    // vars, which config.status inlines file *contents* for (not looked up
    // in the S-table, so they're missing from subst.txt entirely). The
    // content is fixed shell heredoc text from configure (search
    // "r_cc_rules_frag=Makefrag.cc"); zig cc/zig c++ both support -M, so
    // use the dependency-generating branch (verified: `zig-cc -M`/`zig-cxx
    // -M` on a conftest both emit a correct "conftest.o: conftest.c" line).
    try ctx.subst.put("r_cc_rules_frag", ".c.o:\n" ++
        "\t$(CC) $(ALL_CPPFLAGS) $(ALL_CFLAGS) -c $< -o $@\n" ++
        ".c.d:\n" ++
        "\t@echo \"making $@ from $<\"\n" ++
        "\t@$(CC) -M $(ALL_CPPFLAGS) $< > $@\n");
    try ctx.subst.put("r_cxx_rules_frag", ".cc.o:\n" ++
        "\t$(CXX) $(ALL_CPPFLAGS) $(ALL_CXXFLAGS) -c $< -o $@\n" ++
        ".cpp.o:\n" ++
        "\t$(CXX) $(ALL_CPPFLAGS) $(ALL_CXXFLAGS) -c $< -o $@\n" ++
        ".cc.d:\n" ++
        "\t@echo \"making $@ from $<\"\n" ++
        "\t@$(CXX) -M $(ALL_CPPFLAGS) $< > $@\n" ++
        ".cpp.d:\n" ++
        "\t@echo \"making $@ from $<\"\n" ++
        "\t@$(CXX) -M $(ALL_CPPFLAGS) $< > $@\n");
    // No ObjC sources are built on linux; keep this syntactically valid.
    try ctx.subst.put("r_objc_rules_frag", ".m.o:\n" ++
        "\t$(OBJC) $(ALL_CPPFLAGS) $(ALL_OBJCFLAGS) -c $< -o $@\n" ++
        ".m.d:\n" ++
        "\t@echo > $@\n");
}

/// config.status-style substitution: replace @KEY@ tokens found in the map,
/// leave unknown tokens untouched.
fn substitute(ctx: *const Ctx, content: []const u8) ![]u8 {
    return substituteWith(ctx, content, null);
}

/// substitute(), looking keys up in `overlay` first (etc/Makeconf: ctx.mk_subst).
fn substituteWith(ctx: *const Ctx, content: []const u8, overlay: ?*const std.StringHashMap([]const u8)) ![]u8 {
    const b = ctx.b;
    var out = std.ArrayList(u8).empty;
    var i: usize = 0;
    while (i < content.len) {
        if (content[i] == '@') {
            if (std.mem.indexOfScalarPos(u8, content, i + 1, '@')) |j| {
                const key = content[i + 1 .. j];
                if (key.len > 0 and key.len < 64 and isVarName(key)) {
                    if ((if (overlay) |o| o.get(key) else null) orelse ctx.subst.get(key)) |val| {
                        try out.appendSlice(b.allocator, val);
                        i = j + 1;
                        continue;
                    }
                }
            }
        }
        try out.append(b.allocator, content[i]);
        i += 1;
    }
    return out.items;
}

fn isVarName(s: []const u8) bool {
    for (s) |c| {
        if (!(std.ascii.isAlphanumeric(c) or c == '_')) return false;
    }
    return true;
}

fn readSrcFile(ctx: *const Ctx, io: std.Io, rel: []const u8) ![]u8 {
    return std.Io.Dir.cwd().readFileAlloc(io, ctx.b.fmt("{s}/{s}", .{ ctx.src_abs, rel }), ctx.b.allocator, .limited(64 * 1024 * 1024));
}

fn substFile(ctx: *const Ctx, io: std.Io, rel: []const u8) ![]u8 {
    return substitute(ctx, try readSrcFile(ctx, io, rel));
}

/// Replicates tools/GETVERSION (Rversion.h) without the shell.
fn genRversionH(ctx: *const Ctx, io: std.Io) ![]u8 {
    const b = ctx.b;
    const ver = std.mem.trim(u8, try readSrcFile(ctx, io, "VERSION"), " \n");
    const nick = std.mem.trim(u8, try readSrcFile(ctx, io, "VERSION-NICK"), " \n");
    const svnrev_file = try readSrcFile(ctx, io, "SVN-REVISION");

    var ver_status: []const u8 = "";
    var ver_num = ver;
    if (std.mem.indexOfScalar(u8, ver, ' ')) |sp| {
        ver_num = ver[0..sp];
        ver_status = ver[sp + 1 ..];
    }
    var parts = std.mem.splitScalar(u8, ver_num, '.');
    const maj = parts.next().?;
    const pl = parts.next().?;
    const sl = parts.next() orelse "0";
    const minor = b.fmt("{s}.{s}", .{ pl, sl });
    const vnum = (try std.fmt.parseInt(u32, maj, 10)) * 65536 +
        (try std.fmt.parseInt(u32, pl, 10)) * 256 +
        (try std.fmt.parseInt(u32, sl, 10));

    var svn_rev: []const u8 = "unknown";
    var date_y: []const u8 = "2006";
    var date_m: []const u8 = "01";
    var date_d: []const u8 = "01";
    var lines = std.mem.splitScalar(u8, svnrev_file, '\n');
    while (lines.next()) |line| {
        if (std.mem.startsWith(u8, line, "Revision: ")) svn_rev = std.mem.trim(u8, line[10..], " \r");
        if (std.mem.startsWith(u8, line, "Last Changed Date: ")) {
            const d = std.mem.trim(u8, line[19..], " \r");
            var dp = std.mem.splitScalar(u8, d, '-');
            date_y = dp.next() orelse date_y;
            date_m = dp.next() orelse date_m;
            date_d = dp.next() orelse date_d;
        }
    }
    const svn_rev16 = (std.fmt.parseInt(u32, svn_rev, 10) catch 0) % 65536;

    return b.fmt(
        \\/* Rversion.h.  Generated automatically. */
        \\#ifndef R_VERSION_H
        \\#define R_VERSION_H
        \\
        \\#ifdef __cplusplus
        \\extern "C" {{
        \\#endif
        \\
        \\#define R_VERSION {d}
        \\#define R_NICK "{s}"
        \\#define R_Version(v,p,s) (((v) * 65536) + ((p) * 256) + (s))
        \\#define R_MAJOR  "{s}"
        \\#define R_MINOR  "{s}"
        \\#define R_STATUS "{s}"
        \\#define R_YEAR   "{s}"
        \\#define R_MONTH  "{s}"
        \\#define R_DAY    "{s}"
        \\#define R_SVN_REVISION {s}
        \\#ifdef __llvm__
        \\# define R_FILEVERSION    {s},{s}{s},{d},0
        \\#else
        \\# define R_FILEVERSION    {s},{s}{s},{s},0
        \\#endif
        \\
        \\#ifdef __cplusplus
        \\}}
        \\#endif
        \\
        \\#endif /* not R_VERSION_H */
        \\
    , .{ vnum, nick, maj, minor, ver_status, date_y, date_m, date_d, svn_rev, maj, pl, sl, svn_rev16, maj, pl, sl, svn_rev });
}

// ----------------------------------------------------------------------
// static R_HOME payload + library/ package sources
// ----------------------------------------------------------------------

/// The per-package library/ payload (basepkg.mk's mkR1/mkR2/mkRbase, plus
/// the fixed set of per-package extras) — identical logic on every OS,
/// parameterized only by which R/<os_subdir>/*.R directory basepkg.mk (or
/// its Windows counterpart, src/library/Makefile.win's `R_OSTYPE`) appends,
/// and the OS name recorded in each package's `Built:` DESCRIPTION stamp.
/// Shared by installStaticTree (unix/macOS, os_subdir="unix") and
/// installLibraryWindows (os_subdir="windows").
fn stageLibraryPayload(ctx: *const Ctx, io: std.Io, libstage: *std.Build.Step.WriteFile, os_subdir: []const u8, os_stamp: []const u8) !void {
    const b = ctx.b;

    // profile: library/base/R/Rprofile = Common.R + Rprofile.<os_subdir>
    {
        const common = try readSrcFile(ctx, io, "src/library/profile/Common.R");
        const osp = try readSrcFile(ctx, io, b.fmt("src/library/profile/Rprofile.{s}", .{os_subdir}));
        _ = libstage.add("base/R/Rprofile", b.fmt("{s}{s}", .{ common, osp }));
    }

    const built_stamp = b.fmt("Built: R {s}; ; {s}; {s}\n", .{ r_version, stagedBuiltTime(b), os_stamp });

    for (rspec.pkgs_base) |pkg| {
        const pkg_src = b.fmt("src/library/{s}", .{pkg});

        // R code concatenation (basepkg.mk mkR1/mkR2/mkRbase)
        if (std.mem.eql(u8, pkg, "datasets")) {
            // no R code, data only
        } else if (std.mem.eql(u8, pkg, "tcltk") and !ctx.feat.tcltk) {
            // slim/minimal: use_tcltk=no → stub only, none of the top-level
            // R/*.R. R/unix/zzzstub.R on every OS: R has no windows/ copy,
            // and upstream's tcltk/Makefile.win takes the unix one too.
            _ = libstage.addCopyFile(ctx.path(b.fmt("{s}/R/unix/zzzstub.R", .{pkg_src})), b.fmt("{s}/R/{s}", .{ pkg, pkg }));
        } else if (std.mem.eql(u8, pkg, "tcltk")) {
            // full: real R/*.R + R/<os_subdir>/zzz.R (not zzzstub.R)
            const all_r = try concatRSourcesEx(ctx, io, b.fmt("{s}/R", .{pkg_src}), os_subdir, null, &.{"zzzstub.R"});
            _ = libstage.add(b.fmt("{s}/R/{s}", .{ pkg, pkg }), all_r);
        } else {
            const s4 = std.mem.eql(u8, pkg, "methods") or std.mem.eql(u8, pkg, "stats4");
            const with_os = std.mem.eql(u8, pkg, "base") or std.mem.eql(u8, pkg, "utils") or
                std.mem.eql(u8, pkg, "grDevices") or std.mem.eql(u8, pkg, "parallel");
            // (base: mkRbase's one substitution, configure's @WHICH@ in
            // R/unix/system.unix.R, is gone with patch 0002's Sys.which.)
            const all_r = try concatRSources(ctx, io, b.fmt("{s}/R", .{pkg_src}), if (with_os) os_subdir else null, if (s4) pkg else null);
            _ = libstage.add(b.fmt("{s}/R/{s}", .{ pkg, pkg }), all_r);
        }

        // NAMESPACE (base has none)
        if (!std.mem.eql(u8, pkg, "base")) {
            _ = libstage.addCopyFile(ctx.path(b.fmt("{s}/NAMESPACE", .{pkg_src})), b.fmt("{s}/NAMESPACE", .{pkg}));
        }

        // DESCRIPTION: base and tools get the file + Built stamp directly
        // (mkdesc2); the rest are installed by R during bootstrap (mkdesc).
        if (std.mem.eql(u8, pkg, "base") or std.mem.eql(u8, pkg, "tools")) {
            const desc = try substFile(ctx, io, b.fmt("{s}/DESCRIPTION.in", .{pkg_src}));
            _ = libstage.add(b.fmt("{s}/DESCRIPTION", .{pkg}), b.fmt("{s}{s}", .{ desc, built_stamp }));
        }
    }

    // package-specific extras
    _ = libstage.addCopyFile(ctx.path("src/library/base/inst/CITATION"), "base/CITATION");
    _ = libstage.addCopyDirectory(ctx.path("src/library/base/demo"), "base/demo", .{ .exclude_extensions = &.{"00Index"} });
    // No tools/misc/top.txt: R's make writes the source tree's absolute
    // path there (tools/Makefile.in, `$(ECHO) $(abs_top_srcdir)`;
    // Makefile.win `pwd -W`) and make install ships it, a path of the
    // build machine. Its one reader, tools:::.R_top_srcdir() (utils.R),
    // locates R's sources for R-core's maintenance helpers (aspell over
    // R's manuals and dictionaries, R-exts' DESCRIPTION fields), and reads
    // a missing file as "" (`if(nzchar(system.file(...)))`), the answer
    // for a tree without R's sources; _R_TOP_SRCDIR_ names them for
    // whoever has a copy. The value is read once, when tools' code is
    // lazy-loaded during the bootstrap, so it is "" in tools.rdb too.
    _ = libstage.add("tools/misc/wre.txt", try makeWreTxt(ctx, io));
    _ = libstage.addCopyDirectory(ctx.path("src/library/utils/inst/Sweave"), "utils/Sweave", .{});
    _ = libstage.addCopyDirectory(ctx.path("src/library/utils/inst/doc"), "utils/doc", .{});
    _ = libstage.addCopyDirectory(ctx.path("src/library/utils/inst/misc"), "utils/misc", .{});
    for ([_][]const u8{ "afm", "enc", "fonts/Roboto", "fonts/Montserrat/static", "icc" }) |d| {
        _ = libstage.addCopyDirectory(ctx.path(b.fmt("src/library/grDevices/inst/{s}", .{d})), b.fmt("grDevices/{s}", .{d}), .{});
    }
    _ = libstage.addCopyDirectory(ctx.path("src/library/graphics/man/figures"), "graphics/help/figures", .{});
    _ = libstage.addCopyFile(ctx.path("src/library/stats/COPYRIGHTS.modreg"), "stats/COPYRIGHTS.modreg");
    _ = libstage.addCopyFile(ctx.path("src/library/stats/SOURCES.ts"), "stats/SOURCES.ts");
    _ = libstage.addCopyDirectory(ctx.path("src/library/stats/inst/doc"), "stats/doc", .{});
    _ = libstage.addCopyDirectory(ctx.path("src/library/grid/inst/doc"), "grid/doc", .{});
    _ = libstage.addCopyDirectory(ctx.path("src/library/parallel/inst/doc"), "parallel/doc", .{});
    _ = libstage.addCopyDirectory(ctx.path("src/library/datasets/data"), "datasets/data", .{});
    _ = libstage.addCopyDirectory(ctx.path("src/library/tcltk/exec"), "tcltk/exec", .{});
    // Translation catalogs: with NLS off (slim and minimal) R never opens
    // them, but upstream's make install copies them regardless, and slim
    // keeps that parity. minimal drops them (10 MiB): the wheel it feeds
    // is size-driven. bootstrap() still creates the package dir itself.
    if (ctx.variant != .minimal) {
        _ = libstage.addCopyDirectory(ctx.path("src/library/translations/inst"), "translations", .{});
    }
}

fn installStaticTree(ctx: *Ctx, io: std.Io) !*std.Build.Step.WriteFile {
    const b = ctx.b;
    const inst = b.getInstallStep();
    const stage = b.addWriteFiles();
    // library/ is staged separately: R mutates it during bootstrap, so the
    // bootstrap chain resets it from this pristine copy on every build
    // instead of trusting install-step caching.
    const libstage = b.addWriteFiles();

    // --- top-level files ---
    _ = stage.addCopyFile(ctx.path("COPYING"), "COPYING");
    _ = stage.addCopyFile(ctx.path("SVN-REVISION"), "SVN-REVISION");

    // lib/pkgconfig/libR.pc (src/unix/Makefile.in install-pc; sed-style
    // tokens, not @VAR@ substitution)
    {
        // Relative to the .pc file (pkg-config's ${pcfiledir}), as
        // Makeconf is to R_HOME: <prefix>/lib/pkgconfig/../R is R_HOME.
        // @others is upstream's $(MAIN_LDFLAGS) $(LDFLAGS) minus LDFLAGS,
        // the build env's -L/-rpath (libR is in ${rlibdir}, which no env
        // rpath ever covered).
        const pc_in = try readSrcFile(ctx, io, "src/unix/libR.pc.in");
        var pc = pc_in;
        pc = try std.mem.replaceOwned(u8, b.allocator, pc, "@rhome", "${pcfiledir}/../R");
        pc = try std.mem.replaceOwned(u8, b.allocator, pc, "@rincludedir", "${rhome}/include");
        pc = try std.mem.replaceOwned(u8, b.allocator, pc, "@rarch", "");
        pc = try std.mem.replaceOwned(u8, b.allocator, pc, "@libsprivate", "");
        pc = try std.mem.replaceOwned(u8, b.allocator, pc, "@others", std.mem.trim(u8, ctx.subst.get("MAIN_LDFLAGS") orelse "", " "));
        pc = try std.mem.replaceOwned(u8, b.allocator, pc, "@VERSION", r_version);
        try assertNoBuildPath(ctx, "lib/pkgconfig/libR.pc", pc_in, pc);
        const pc_wf = b.addWriteFiles();
        _ = pc_wf.add("libR.pc", pc);
        inst.dependOn(&b.addInstallDirectory(.{
            .source_dir = pc_wf.getDirectory(),
            .install_dir = .{ .custom = "lib/pkgconfig" },
            .install_subdir = "",
        }).step);
    }

    // doc/html/index.html is a rename of index-default.html (doc/html/Makefile)
    _ = stage.addCopyFile(ctx.path("doc/html/index-default.html"), "doc/html/index.html");

    // --- etc/ ---
    _ = stage.add("etc/Renviron", try finalRenviron(ctx, try substFile(ctx, io, "etc/Renviron.in")));
    _ = stage.add("etc/Rcmd_environ", unixRcmdEnviron(ctx.os, ctx.target.result.cpu.arch));
    // generic *-config shims over zig-libs' .pc files (B16-D69; wave 17),
    // on R CMD's PATH after everything else (Rcmd_environ)
    for (config_shims) |name| _ = stage.add(b.fmt("share/zig-config/{s}-config", .{name}), config_shim);
    _ = stage.add("etc/ldpaths", ldpaths(ctx));
    const makeconf_in = try readSrcFile(ctx, io, "etc/Makeconf.in");
    const makeconf = try substituteWith(ctx, makeconf_in, &ctx.mk_subst);
    try assertNoBuildPath(ctx, "etc/Makeconf", makeconf_in, makeconf);
    _ = stage.add("etc/Makeconf", try std.mem.concat(b.allocator, u8, &.{ makeconf, makeconf_tar }));
    _ = stage.add("etc/javaconf", try substFile(ctx, io, "etc/javaconf.in"));
    _ = stage.addCopyFile(ctx.path("etc/repositories"), "etc/repositories");
    _ = stage.add("etc/r-zig.cmake", cmakeToolchain(ctx.os, ctx.target.result.cpu.arch));

    // --- include/ (public headers) ---
    for (rspec.public_headers) |h| {
        _ = stage.addCopyFile(ctx.path(b.fmt("src/include/{s}", .{h})), b.fmt("include/{s}", .{h}));
    }
    _ = stage.addCopyFile(ctx.geninc.path(b, "Rconfig.h"), "include/Rconfig.h");
    _ = stage.addCopyFile(ctx.geninc.path(b, "Rversion.h"), "include/Rversion.h");
    _ = stage.addCopyFile(ctx.geninc.path(b, "Rmath.h"), "include/Rmath.h");
    _ = stage.addCopyDirectory(ctx.path("src/include/R_ext"), "include/R_ext", .{ .include_extensions = &.{".h"} });
    // libintl.h with NLS on macOS (full), as the Windows tree carries R's
    // own (above) and CRAN's macOS toolchain has it in /opt/R/<arch>/include:
    // with ENABLE_NLS in Rconfig.h, packages' `#ifdef ENABLE_NLS #include
    // <libintl.h>` (Matrix, nlme, cluster, foreign, rpart) need it, and
    // Makeconf's CPPFLAGS name no env. It is the env's (libintl-devel), the
    // header of the libintl.8.dylib libR loads (build.zig's vendor step,
    // zigbuild/tools/vendor.zig), whose libintl_* names packages resolve
    // at load (-undefined dynamic_lookup); installBase records it. linux:
    // glibc's own <libintl.h> (b15-release).
    if (ctx.feat.nls and ctx.os == .macos)
        _ = stage.addCopyFile(.{ .cwd_relative = ctx.condaDir("include/libintl.h") }, "include/libintl.h");

    // --- bin/ scripts ---
    for (rspec.scripts_s) |s| {
        _ = stage.addCopyFile(ctx.path(b.fmt("src/scripts/{s}", .{s})), b.fmt("bin/{s}", .{s}));
    }
    for (rspec.scripts_b) |s| {
        _ = stage.add(b.fmt("bin/{s}", .{s}), try substFile(ctx, io, b.fmt("src/scripts/{s}.in", .{s})));
    }
    const r_front = try makeRFrontScript(ctx, io);
    _ = stage.add("bin/R", r_front);

    // --- library/: per-package static payload ---
    try stageLibraryPayload(ctx, io, libstage, "unix", "unix");

    const stage_install = b.addInstallDirectory(.{
        .source_dir = stage.getDirectory(),
        .install_dir = .{ .custom = "lib/R" },
        .install_subdir = "",
    });
    inst.dependOn(&stage_install.step);

    // share/ and doc/ wholesale from the source tree
    installCommonPayload(ctx);

    // No utils/iconvlist, on any OS: every vendored config.h defines
    // HAVE_ICONVLIST (checkVariantConfig stops the build otherwise), so
    // iconvlist() returns the list of the converter R links (libiconv,
    // Riconv.dll) and reads the file only when that list is empty (base's
    // New-Internal.R). Upstream's unix Makefile wrote the build machine's
    // `iconv -l`, another converter's list and the only host program
    // R's build ran on linux (b15-hostleaks-small HL1, D-I1 a; Windows
    // since b13-leftovers L1). verify-tree.sh checks there is none.

    return libstage;
}

/// bin/R: R.sh.in substituted, with the lines make install rewrites set
/// to the values that ship (F1.4): R_HOME_DIR found from the script's own
/// location (one symlink hop at a time with plain `readlink`, POSIX sh,
/// see zigbuild/launchers/R), R_SHARE_DIR/R_INCLUDE_DIR/R_DOC_DIR under it,
/// and R.sh.in's lib64 probe (`if test "${R_HOME_DIR}" = "<prefix>/lib/R"`,
/// which runs `uname -m`) dropped: a self-located R_HOME_DIR matches it on
/// the build machine only. R.sh.in warns "ignoring environment value of
/// R_HOME" when R_HOME is a different string from R_HOME_DIR; R_HOME_DIR
/// is physical here, so the test also compares R_HOME's physical path
/// (`cd -P`, as zigbuild/launchers/Rscript does): an R_HOME naming this
/// tree through a symlink, with a trailing "/" or as bin/.. does not
/// warn, any other R_HOME (another tree, a missing directory) still does
/// (b14-review, track launcher-front).
fn makeRFrontScript(ctx: *const Ctx, io: std.Io) ![]u8 {
    const b = ctx.b;
    const raw = try substFile(ctx, io, "src/scripts/R.sh.in");
    const home_line =
        \\R_HOME_DIR=$(_s="$0"; while [ -h "$_s" ]; do case "$_s" in (*/*) _d="${_s%/*}" ;; (*) _d=. ;; esac; _d=$(cd -P "${_d:-/}" && pwd); _s=$(readlink "$_s"); case "$_s" in (/*) ;; (*) _s="$_d/$_s" ;; esac; done; case "$_s" in (*/*) _d="${_s%/*}" ;; (*) _d=. ;; esac; cd -P "${_d:-/}/.." && pwd)
    ;
    var out = std.ArrayList(u8).empty;
    var lines = std.mem.splitScalar(u8, raw, '\n');
    const warn_test = "   test \"${R_HOME}\" != \"${R_HOME_DIR}\"; then";
    const warn_phys =
        \\   test "${R_HOME}" != "${R_HOME_DIR}" && \
        \\   test "$(cd -P "${R_HOME}" 2>/dev/null && pwd)" != "${R_HOME_DIR}"; then
    ;
    var home_done = false;
    var warn_done = false;
    var in_probe = false;
    var first = true;
    while (lines.next()) |line| {
        if (in_probe) {
            if (std.mem.eql(u8, line, "fi")) in_probe = false;
            continue;
        }
        if (std.mem.startsWith(u8, line, "if test \"${R_HOME_DIR}\" = \"")) {
            in_probe = true;
            continue;
        }
        if (!first) try out.append(b.allocator, '\n');
        first = false;
        if (!home_done and std.mem.indexOf(u8, line, "R_HOME_DIR=") != null) {
            try out.appendSlice(b.allocator, home_line);
            home_done = true;
        } else if (!warn_done and std.mem.eql(u8, line, warn_test)) {
            try out.appendSlice(b.allocator, warn_phys);
            warn_done = true;
        } else if (std.mem.startsWith(u8, line, "R_SHARE_DIR=")) {
            try out.appendSlice(b.allocator, "R_SHARE_DIR=\"${R_HOME_DIR}/share\"");
        } else if (std.mem.startsWith(u8, line, "R_INCLUDE_DIR=")) {
            try out.appendSlice(b.allocator, "R_INCLUDE_DIR=\"${R_HOME_DIR}/include\"");
        } else if (std.mem.startsWith(u8, line, "R_DOC_DIR=")) {
            try out.appendSlice(b.allocator, "R_DOC_DIR=\"${R_HOME_DIR}/doc\"");
        } else {
            try out.appendSlice(b.allocator, line);
        }
    }
    if (!warn_done) {
        std.debug.print("error: no '{s}' line in src/scripts/R.sh.in\n", .{warn_test});
        return error.RShInChanged;
    }
    return out.items;
}

/// etc/ldpaths: R_HOME/lib only (the env's or a vendored lib dir is found
/// through the binaries' relative rpaths). DYLD_FALLBACK_LIBRARY_PATH on
/// macOS, LD_LIBRARY_PATH elsewhere. R_LD_LIBRARY_PATH from the
/// environment wins, which is how this build runs its own R
/// (Ctx.buildLdPath); set but empty it counts as unset (beyond R's own
/// ldpaths.in). No empty element, as R's own ldpaths.in: glibc
/// reads one as the current directory, searched before RUNPATH, so an R
/// started where a library R needs lies loaded it: in a standalone tree
/// (RUNPATH) in place of the prefix's own, in a conda env (DT_RPATH
/// first) one the env lacks (SEC-1; linux since 182d313: "R_HOME/lib:").
fn ldpaths(ctx: *const Ctx) []const u8 {
    return switch (ctx.os) {
        .macos =>
        \\: "${R_LD_LIBRARY_PATH:=${R_HOME}/lib}"
        \\if [ -z "${DYLD_FALLBACK_LIBRARY_PATH}" ]; then
        \\  DYLD_FALLBACK_LIBRARY_PATH="${R_LD_LIBRARY_PATH}"
        \\else
        \\  DYLD_FALLBACK_LIBRARY_PATH="${R_LD_LIBRARY_PATH}:${DYLD_FALLBACK_LIBRARY_PATH}"
        \\fi
        \\export DYLD_FALLBACK_LIBRARY_PATH
        \\
        ,
        else =>
        \\: "${R_LD_LIBRARY_PATH:=${R_HOME}/lib}"
        \\if [ -z "${LD_LIBRARY_PATH}" ]; then
        \\  LD_LIBRARY_PATH="${R_LD_LIBRARY_PATH}"
        \\else
        \\  LD_LIBRARY_PATH="${R_LD_LIBRARY_PATH}:${LD_LIBRARY_PATH}"
        \\fi
        \\export LD_LIBRARY_PATH
        \\
        ,
    };
}

/// etc/r-zig.cmake, in every tree on every OS (the conda build's too): a
/// CMake toolchain file that makes CMake search the environments rzig
/// compiles packages against, and on macOS not the host's package
/// managers. etc/Renviron (unix, finalRenviron) and etc/Rcmd_environ
/// (Windows, rcmdEnviron) make it CMAKE_TOOLCHAIN_FILE's default, which
/// CMake (>= 3.21) reads from the environment when the command line names
/// no toolchain file: a package's own -DCMAKE_TOOLCHAIN_FILE wins, and so
/// does the variable when it is set already, an empty one included (CMake
/// then uses none).
///   - The environments (chore-release-11 finding 28): rzig compiles
///     against R's own environment and R_ZIG_EXTRA_ENV's
///     (zigbuild/tools/rzig/environment.zig); the file puts both first in
///     CMAKE_SYSTEM_PREFIX_PATH, in that order, before the prefixes the
///     platform files append (UnixPaths.cmake: /usr/local, /usr, /, ...;
///     WindowsPaths.cmake: Program Files, ...). R's own is <dir> for the
///     file's <dir>/lib/R/etc: the conda env, or <env>/Library on Windows
///     (R_HOME is <env>/Library/lib/R), or the standalone prefix.
///     R_ZIG_EXTRA_ENV names a root, and its <root>/Library on Windows, as
///     for rzig. Why: CMake searches a conda env's lib/ and include/ for
///     find_library and find_path only as one of its prefixes. Conda's
///     cmake (<env>/bin/cmake) adds its own install prefix, the env, after
///     /usr; the extras group's Kitware cmake (R_HOME/bin/toolchain/cmake/
///     bin, first on PATH under R CMD, feat-extras-group) adds its own
///     directory, so the env was not searched at all: PATH's <env>/bin
///     reaches find_package's config files only, and a find module with a
///     pkg-config hint (FindCURL; FindOpenSSL on unix only). Stress run
///     43773932212, tree legs: Rhdf5lib's HDF5 found no ZLIB_LIBRARY on
///     linux and no OpenSSL on Windows. Conda's cmake, after /usr, took the
///     runner's /usr/include/zlib.h with the env's libz.so (stress run
///     38569895172: ZLIB "1.3"); the env first fixes that too.
///   - macOS: CMake's Platform/Darwin.cmake puts Homebrew's prefix (`brew
///     --prefix`, else /opt/homebrew on arm64 and /usr/local on Intel)
///     first in CMAKE_SYSTEM_PREFIX_PATH, before the environment's, and
///     Fink's /sw and MacPorts' /opt/local last, whatever PATH says.
///     Packages then link the host's libraries (stress round 2, H2: arrow
///     linked /opt/homebrew/lib/libsnappy.a; feat-stress-suite
///     stress/results/2026-10-08-round2.md). The four are the prefixes
///     Darwin.cmake adds for a package manager, and $HOMEBREW_PREFIX
///     (`brew shellenv` sets it) is Homebrew's when it lives elsewhere
///     (`brew --prefix`); unset, it adds nothing.
///     CMAKE_SYSTEM_IGNORE_PREFIX_PATH (CMake >= 3.23; older ones skip it)
///     drops exactly these prefixes from every find_* search: the
///     system's, PATH's (find_package's <prefix> for each <prefix>/bin)
///     and CMAKE_PREFIX_PATH's. A prefix below one of them (a conda env in
///     /opt/homebrew/Caskroom) is kept, and so is a program found on PATH.
///     The variable without SYSTEM stays the project's. The SDK's usr
///     stays first (Darwin.cmake inserts it at 0): zlib from the SDK.
///   - CMake reads a toolchain file more than once per configure; each
///     read appends the two prefixes again, which only repeats a search.
///   - R's compilers (b15-stress F25): a build that names no C or C++
///     compiler (no -DCMAKE_<LANG>_COMPILER, CC or CXX unset or empty)
///     gets R_HOME/bin/toolchain's zig-cc and zig-cxx (Windows: gcc.exe
///     and g++.exe), when they exist, not CMake's search of PATH: nloptr
///     2.2.1 reads `R CMD config CXX11`, defunct (empty) in R 4.6, so its
///     NLopt took the host's c++ (AppleClang on macOS) or stopped where
///     PATH has none ("No CMAKE_CXX_COMPILER could be found"). A compiler
///     the build or the environment names wins.
///   - No target (chore-release-11 finding 29): rzig names R's on every
///     command CMake's compiler runs, so CMAKE_<LANG>_COMPILER_TARGET would
///     only add a second one, and CMAKE_SYSTEM_NAME or
///     CMAKE_SYSTEM_PROCESSOR would switch CMake to cross-compiling
///     (CMAKE_CROSSCOMPILING: no try_run, find_* rerooted).
///   - Windows: each environment's zig-libs/<triple> (libs-zig-pixi's zig-*
///     static libraries, rcmdEnviron; rzig's environment.zig item 4), when
///     it exists at configure time (DESIGN 7, item 3), on CMAKE_PREFIX_PATH,
///     not CMAKE_SYSTEM_PREFIX_PATH: find_package (all hosts) and, on
///     Windows, find_library and find_path search the prefixes PATH gives
///     (<prefix>/bin on PATH: <prefix>) before CMAKE_SYSTEM_PREFIX_PATH,
///     and a conda env's Library/bin is on PATH, so its conda-forge config
///     or library would win (feat-zig-libs finding 14). CMAKE_PREFIX_PATH
///     comes before PATH; list(APPEND) keeps a package's -DCMAKE_PREFIX_PATH
///     first. R's own env's zig-libs before R_ZIG_EXTRA_ENV's. unix (b16
///     T9, B16-D49): the same <dir>/zig-libs/<triple> (zigLibsTriple),
///     unless R_ZIG_ENV_LIBS is on at configure time, as rzig and
///     etc/Rcmd_environ.
fn cmakeToolchain(os: Os, arch: std.Target.Cpu.Arch) []const u8 {
    const head =
        \\# r-zig: CMake's default toolchain file for package builds.
        \\# etc/Renviron (Windows: etc/Rcmd_environ) sets CMAKE_TOOLCHAIN_FILE to
        \\# it; a CMAKE_TOOLCHAIN_FILE already set (empty: none) or a package's
        \\# -DCMAKE_TOOLCHAIN_FILE wins.
        \\# CMake searches first the environments rzig compiles packages against:
        \\# R's own (this file is in <dir>/lib/R/etc) and R_ZIG_EXTRA_ENV's.
        \\get_filename_component(_r_zig_env "${CMAKE_CURRENT_LIST_DIR}/../../.." ABSOLUTE)
        \\
    ;
    const own_env =
        \\list(APPEND CMAKE_SYSTEM_PREFIX_PATH "${_r_zig_env}")
        \\if(NOT "$ENV{R_ZIG_EXTRA_ENV}" STREQUAL "")
        \\  file(TO_CMAKE_PATH "$ENV{R_ZIG_EXTRA_ENV}" _r_zig_env)
        \\
    ;
    const tail =
        \\endif()
        \\unset(_r_zig_env)
        \\
    ;
    const unix_extra =
        \\  list(APPEND CMAKE_SYSTEM_PREFIX_PATH "${_r_zig_env}")
        \\
    ;
    const windows_extra =
        \\  list(APPEND CMAKE_SYSTEM_PREFIX_PATH "${_r_zig_env}/Library")
        \\
    ;
    // zig-libs (libs-zig-pixi's zig-* packages, rcmdEnviron) on
    // CMAKE_PREFIX_PATH, searched before PATH's prefixes and every
    // environment, when installed: <dir>/zig-libs/<triple>, as rzig's -L.
    const zig_libs_own = struct {
        fn f(comptime triple: []const u8) []const u8 {
            return "# libs-zig-pixi's zig-* static libraries (zig-libs) before every other prefix.\n" ++
                "if(EXISTS \"${_r_zig_env}/zig-libs/" ++ triple ++ "\")\n" ++
                "  list(APPEND CMAKE_PREFIX_PATH \"${_r_zig_env}/zig-libs/" ++ triple ++ "\")\n" ++
                "endif()\n";
        }
    }.f;
    const zig_libs_extra = struct {
        fn f(comptime triple: []const u8) []const u8 {
            return "  if(EXISTS \"${_r_zig_env}/Library/zig-libs/" ++ triple ++ "\")\n" ++
                "    list(APPEND CMAKE_PREFIX_PATH \"${_r_zig_env}/Library/zig-libs/" ++ triple ++ "\")\n" ++
                "  endif()\n";
        }
    }.f;
    const macos_ignore =
        \\# CMake searches Homebrew's, Fink's and MacPorts' prefixes whatever
        \\# PATH says. This leaves them out of every find_* search (CMake >= 3.23),
        \\# so packages link their environment's libraries, not the host's.
        \\set(CMAKE_SYSTEM_IGNORE_PREFIX_PATH /opt/homebrew /usr/local /opt/local /sw $ENV{HOMEBREW_PREFIX})
        \\
    ;
    const compilers = struct {
        fn f(comptime cc: []const u8, comptime cxx: []const u8) []const u8 {
            return "# R's C and C++ compilers (R_HOME/bin/toolchain) where the build names none:\n" ++
                "# no -DCMAKE_<LANG>_COMPILER and CC or CXX unset or empty. Not one from PATH.\n" ++
                "get_filename_component(_r_zig_tc \"${CMAKE_CURRENT_LIST_DIR}/../bin/toolchain\" ABSOLUTE)\n" ++
                "if(NOT DEFINED CMAKE_C_COMPILER AND \"$ENV{CC}\" STREQUAL \"\" AND EXISTS \"${_r_zig_tc}/" ++ cc ++ "\")\n" ++
                "  set(CMAKE_C_COMPILER \"${_r_zig_tc}/" ++ cc ++ "\")\n" ++
                "endif()\n" ++
                "if(NOT DEFINED CMAKE_CXX_COMPILER AND \"$ENV{CXX}\" STREQUAL \"\" AND EXISTS \"${_r_zig_tc}/" ++ cxx ++ "\")\n" ++
                "  set(CMAKE_CXX_COMPILER \"${_r_zig_tc}/" ++ cxx ++ "\")\n" ++
                "endif()\n" ++
                "unset(_r_zig_tc)\n";
        }
    }.f;
    // unix (b16 T9, B16-D49): the same, unless R_ZIG_ENV_LIBS is on, the
    // onoff rule (rzig's envlibs.zig)
    const unix_switch = "# libs-zig-pixi's zig-* static libraries (zig-libs) first, unless R_ZIG_ENV_LIBS is on.\n" ++
        "if(NOT \"$ENV{R_ZIG_ENV_LIBS}\" MATCHES \"^(1|[Tt][Rr][Uu][Ee]|[Yy][Ee][Ss])$\")\n" ++
        "  set(_r_zig_libs ON)\n" ++
        "endif()\n";
    const unix_own = struct {
        fn f(comptime triple: []const u8) []const u8 {
            return "if(_r_zig_libs AND EXISTS \"${_r_zig_env}/zig-libs/" ++ triple ++ "\")\n" ++
                "  list(APPEND CMAKE_PREFIX_PATH \"${_r_zig_env}/zig-libs/" ++ triple ++ "\")\n" ++
                "endif()\n";
        }
    }.f;
    const unix_extra_libs = struct {
        fn f(comptime triple: []const u8) []const u8 {
            return "  if(_r_zig_libs AND EXISTS \"${_r_zig_env}/zig-libs/" ++ triple ++ "\")\n" ++
                "    list(APPEND CMAKE_PREFIX_PATH \"${_r_zig_env}/zig-libs/" ++ triple ++ "\")\n" ++
                "  endif()\n";
        }
    }.f;
    const unix_tail = "unset(_r_zig_libs)\n";
    const windows_x64 = comptime head ++ zig_libs_own("x86_64-windows-gnu") ++ own_env ++ zig_libs_extra("x86_64-windows-gnu") ++ windows_extra ++ tail ++ compilers("gcc.exe", "g++.exe");
    const windows_a64 = comptime head ++ zig_libs_own("aarch64-windows-gnu") ++ own_env ++ zig_libs_extra("aarch64-windows-gnu") ++ windows_extra ++ tail ++ compilers("gcc.exe", "g++.exe");
    const macos_file = struct {
        fn f(comptime triple: []const u8) []const u8 {
            return head ++ unix_switch ++ unix_own(triple) ++ own_env ++ unix_extra_libs(triple) ++ unix_extra ++ tail ++ unix_tail ++ macos_ignore ++ compilers("zig-cc", "zig-cxx");
        }
    }.f;
    const linux_file = struct {
        fn f(comptime triple: []const u8) []const u8 {
            return head ++ unix_switch ++ unix_own(triple) ++ own_env ++ unix_extra_libs(triple) ++ unix_extra ++ tail ++ unix_tail ++ compilers("zig-cc", "zig-cxx");
        }
    }.f;
    return switch (os) {
        .windows => if (arch == .aarch64) windows_a64 else windows_x64,
        .macos => if (arch == .aarch64) comptime macos_file("aarch64-macos") else comptime macos_file("x86_64-macos"),
        .linux => if (arch == .aarch64) comptime linux_file("aarch64-linux-gnu") else comptime linux_file("x86_64-linux-gnu"),
    };
}

/// etc/Makeconf's last lines, unix (b15-langs M1, F12): make's $(TAR) is
/// `tar` when it would be `internal`. etc/Renviron sets
/// TAR=${TAR-'internal'} (finalRenviron), so that R's untar() uses its own
/// code where a machine has no tar, and make imports it: a package recipe
/// that runs `$(TAR) --extract ...` (Rust packages unpacking vendored
/// crates: string2path, rsamplr, sezgi, clarabel, WebGestaltR,
/// gglinedensity, prqlr) ran `internal` ("internal: not found"). Make
/// passes the new value to the recipes, as it does a variable from the
/// environment a makefile assigns, so an R a recipe starts keeps `tar`.
/// A TAR naming a program stays. R's own sessions keep `internal`
/// (Renviron is not changed). Measured on delta (b15-langs F12): rsamplr
/// installs, and R6 still installs in a container without tar.
const makeconf_tar =
    \\
    \\## r-zig: a package recipe's $(TAR) is tar, unless TAR names another tar (R itself keeps TAR=internal for untar()).
    \\ifeq ($(TAR),internal)
    \\TAR = tar
    \\endif
    \\
;

/// etc/Rcmd_environ on unix (b16 T9, B16-D49, B16-D56; Windows':
/// rcmdEnviron): R CMD's own settings, which bin/Rcmd sources with sh
/// after etc/Renviron (patch 0008), for every R CMD subcommand and so
/// every process an R CMD starts (BATCH, check's example and test runs),
/// as Windows' Rcmd_environ; not plain R sessions (B16-D56, recorded
/// against R-D62). libs-zig-pixi's zig-* static libraries
/// (<env>/zig-libs/<triple>, zigLibsTriple) for package builds: R_ZIG_LIBS,
/// their .pc files first on PKG_CONFIG_PATH (rzig puts their include/ and
/// lib/ first, environment.zig item 4) and their bin/ after PATH (it may
/// hold programs such as protoc; never before the build tools). Not with
/// R_ZIG_ENV_LIBS on (rzig's envlibs.zig, the onoff rule), which keeps
/// build 15's builds, its tools included (protolite's configure took
/// zig-libs' protoc 29.5 against conda's libprotobuf 36 headers: w18 M1
/// F3); R_ZIG_LIBS is set either way. PKG_CONFIG_LIBDIR (w18 M3 a): the
/// .pc directories of zig-libs, R's own prefix (the env R is in, or a
/// standalone tree) and R_ZIG_EXTRA_ENV's, never the host's (a standalone
/// R on a host with pkg-config linked /usr's openblas, a binding no rpath
/// names, M3); under the switch the environments' alone. A user's own
/// PKG_CONFIG_LIBDIR wins: that is how a standalone or wheel R takes a
/// distribution's libraries.
/// Not etc/Renviron: every R session and every program R starts would get
/// PKG_CONFIG_PATH (R-D62/R-D63), and R's reader cannot test the switch.
/// R_ZIG_EXTRA_ENV's zig-libs are rzig's -I/-L only (stress.R adds its
/// .pc files for its leg). Last, R CMD's own tools (rcmd_tools_dir: rzig
/// as patch, pkgconf as pkgconf and pkg-config), then the same directory
/// of the env R_ZIG_TOOLCHAIN_ENV names (a base-only env whose build tools
/// are another env's, as etc/Renviron's usr/bin), go first on PATH (wave
/// 18 G7, decision D2 b; wave 19 G12). pkgconf has no default search path
/// of its own on unix (pkgconf.zig): PKG_CONFIG_PATH and PKG_CONFIG_LIBDIR
/// here are its whole path, so a host's /usr/lib/pkgconfig is searched
/// only when the user's PKG_CONFIG_LIBDIR or PKG_CONFIG_PATH names it.
/// Each directory only when it exists (review
/// finding 3): without zig-* packages R CMD's environment is build 15's
/// plus R_ZIG_LIBS, exported always.
/// The unix tree's <name>-config shims (B16-D69, decided 2026-12-06;
/// wave 17 needs libpng-config: CRAN png's Makevars calls it, and
/// zig-libpng ships none): R_HOME/share/zig-config/<name>-config, one
/// script (config_shim) under each name, on R CMD's PATH after
/// everything else (etc/Rcmd_environ), so a real one on PATH wins.
const config_shims = [_][]const u8{ "libpng", "gdal", "geos", "xml2", "freetype" };

/// A <name>-config that answers from pkg-config over zig-libs' .pc files
/// (Rcmd_environ puts them first on PKG_CONFIG_PATH): the module is the
/// name (libpng, gdal, geos), xml2 libxml-2.0, freetype freetype2.
/// --cflags/--cppflags/--I_opts, --libs/--ldflags/--static/--L_opts,
/// --version/--modversion, --prefix/--exec-prefix/--libdir/--includedir/
/// --datadir (the .pc variables), several at once, one line, as
/// libpng-config and gdal-config print; anything else: usage, 1.
/// geos-config's and gdal-config's other link options answer as --libs:
/// --clibs, --cclibs and --static-clibs (GEOS's C API, which sf's, terra's
/// and lwgeom's configure link: w18 M1 F1, they failed on initGEOS_r while
/// the shim refused --clibs), --static-libs and --dep-libs (sf's and
/// terra's gdal-config calls). zig-libs' .pc files are closed static link
/// lines (zig-geos: -lgeos_c -lgeos -lc++ -lm), so one answer fits all of
/// them. --includes (geos-config: the include directory) is includedir.
const config_shim =
    \\#!/bin/sh
    \\# r-zig: <name>-config from pkg-config over zig-libs' .pc files (B16-D69); see R_HOME/etc/Rcmd_environ
    \\n=${0##*/}; n=${n%-config}
    \\case "$n" in xml2) m=libxml-2.0 ;; freetype) m=freetype2 ;; *) m=$n ;; esac
    \\pc=${PKG_CONFIG:-pkg-config}
    \\if ! $pc --exists "$m"; then echo "$n-config: pkg-config finds no $m (PKG_CONFIG_PATH: ${PKG_CONFIG_PATH-unset})" >&2; exit 1; fi
    \\test $# -gt 0 || set -- --help
    \\out=
    \\for a in "$@"; do
    \\  case "$a" in
    \\    --cflags|--cppflags|--I_opts) v=$($pc --cflags "$m") ;;
    \\    --libs|--ldflags|--static|--L_opts|--libs-only-l|--clibs|--cclibs|--static-clibs|--static-cclibs|--static-libs|--dep-libs) v=$($pc --libs "$m") ;;
    \\    --version|--modversion) v=$($pc --modversion "$m") ;;
    \\    --prefix|--exec-prefix|--exec_prefix) v=$($pc --variable=prefix "$m") ;;
    \\    --libdir|--includedir|--datadir) v=$($pc --variable="${a#--}" "$m") ;;
    \\    --includes) v=$($pc --variable=includedir "$m") ;;
    \\    *) echo "usage: $n-config [--cflags] [--libs] [--clibs] [--static-clibs] [--dep-libs] [--ldflags] [--version] [--prefix] [--libdir] [--includedir] [--includes] [--datadir] (r-zig: from pkg-config's $m)" >&2; exit 1 ;;
    \\  esac || exit 1
    \\  out="${out:+$out }$v"
    \\done
    \\echo "$out"
    \\
;

fn unixRcmdEnviron(os: Os, arch: std.Target.Cpu.Arch) []const u8 {
    return switch (os) {
        .linux => switch (arch) {
            .aarch64 => comptime unixRcmdEnvironText("aarch64-linux-gnu"),
            else => comptime unixRcmdEnvironText("x86_64-linux-gnu"),
        },
        .macos => switch (arch) {
            .aarch64 => comptime unixRcmdEnvironText("aarch64-macos"),
            else => comptime unixRcmdEnvironText("x86_64-macos"),
        },
        .windows => unreachable,
    };
}

fn unixRcmdEnvironText(comptime triple: []const u8) []const u8 {
    return
    \\## r-zig: R CMD's settings, sourced by bin/Rcmd after etc/Renviron for every R CMD (as Windows' Rcmd_environ); not plain R sessions.
    \\
    ++ "## zig-* static libraries (zig-libs) first, unless R_ZIG_ENV_LIBS is on (b16 T9, B16-D49).\n" ++
        "R_ZIG_LIBS=\"${R_HOME}/../../zig-libs/" ++ triple ++ "\"\n" ++
        "_rz_on=\n" ++
        "for _rz_v in \"${R_ZIG_ENV_LIBS}\"; do\n" ++
        \\  case "${_rz_v}" in 1|[Tt][Rr][Uu][Ee]|[Yy][Ee][Ss]) _rz_on=1 ;; esac
        \\done
        \\if test -z "${_rz_on}" && test -d "${R_ZIG_LIBS}/lib/pkgconfig"; then
        \\  PKG_CONFIG_PATH="${R_ZIG_LIBS}/lib/pkgconfig${PKG_CONFIG_PATH:+:${PKG_CONFIG_PATH}}"
        \\  export PKG_CONFIG_PATH
        \\fi
        \\
    ++ "## and R_ZIG_EXTRA_ENV's zig-libs .pc files after R's own, as rzig searches that environment after R's (wave 17).\n" ++
        "_rz_x=\"${R_ZIG_EXTRA_ENV:+${R_ZIG_EXTRA_ENV}/zig-libs/" ++ triple ++ "/lib/pkgconfig}\"\n" ++
        \\if test -z "${_rz_on}" && test -n "${_rz_x}" && test -d "${_rz_x}"; then
        \\  case ":${PKG_CONFIG_PATH}:" in *":${_rz_x}:"*) ;; *) PKG_CONFIG_PATH="${PKG_CONFIG_PATH:+${PKG_CONFIG_PATH}:}${_rz_x}"; export PKG_CONFIG_PATH ;; esac
        \\fi
        \\
    ++ "## the switch on: zlib stays zig-zlib's (D9), so pkg-config finds its zlib.pc first, alone (rzig zlib-pc; D10).\n" ++
        \\if test -n "${_rz_on}" && test -x "${R_HOME}/bin/toolchain/rzig"; then
        \\  _rz_x=$("${R_HOME}/bin/toolchain/rzig" zlib-pc 2>/dev/null)
        \\  if test -n "${_rz_x}" && test -d "${_rz_x}"; then
        \\    case ":${PKG_CONFIG_PATH}:" in *":${_rz_x}:"*) ;; *) PKG_CONFIG_PATH="${_rz_x}${PKG_CONFIG_PATH:+:${PKG_CONFIG_PATH}}"; export PKG_CONFIG_PATH ;; esac
        \\  fi
        \\fi
        \\
    ++ "## pkg-config's default path: zig-libs' .pc files, R's own prefix's and R_ZIG_EXTRA_ENV's, never the host's (w18 M3 a); the switch on: the environments' alone. A PKG_CONFIG_LIBDIR of the user's own wins (a distribution's libraries for a standalone R).\n" ++
        "if test -z \"${PKG_CONFIG_LIBDIR+x}\"; then\n" ++
        "  _rz_x=\"${R_HOME}/../../lib/pkgconfig:${R_HOME}/../../share/pkgconfig${R_ZIG_EXTRA_ENV:+:${R_ZIG_EXTRA_ENV}/lib/pkgconfig:${R_ZIG_EXTRA_ENV}/share/pkgconfig}\"\n" ++
        "  test -n \"${_rz_on}\" || _rz_x=\"${R_ZIG_LIBS}/lib/pkgconfig${R_ZIG_EXTRA_ENV:+:${R_ZIG_EXTRA_ENV}/zig-libs/" ++ triple ++ "/lib/pkgconfig}:${_rz_x}\"\n" ++
        "  PKG_CONFIG_LIBDIR=\"${_rz_x}\"\n" ++
        \\  export PKG_CONFIG_LIBDIR
        \\fi
        \\
    ++ "## zig-libs' tools (xz, which GNU tar runs for a .tar.xz; macOS has none; protoc), R's env's then R_ZIG_EXTRA_ENV's, each once, after R's own tools (etc/Renviron's) and before the rest of PATH; not under the switch, whose tools are the environments' (w18 M1 F3; as Windows' Rcmd_environ; wave 17, M2 b, D2).\n" ++
        "_rz_b=\n" ++
        "for _rz_x in \"${R_ZIG_LIBS}/bin\" \"${R_ZIG_EXTRA_ENV:+${R_ZIG_EXTRA_ENV}/zig-libs/" ++ triple ++ "/bin}\"; do\n" ++
        \\  if test -z "${_rz_on}" && test -n "${_rz_x}" && test -d "${_rz_x}"; then
        \\    case ":${PATH}:${_rz_b}" in *":${_rz_x}:"*) ;; *) _rz_b="${_rz_b}${_rz_x}:" ;; esac
        \\  fi
        \\done
        \\_rz_t="${R_HOME}/bin/toolchain/usr/bin:${R_HOME}/bin/toolchain/cmake/bin:${R_ZIG_TOOLCHAIN_ROOT}/lib/R/bin/toolchain/usr/bin"
        \\if test -n "${_rz_b}"; then
        \\  case "${PATH}" in
        \\    "") PATH="${_rz_b%:}" ;;
        \\    "${_rz_t}") PATH="${_rz_t}:${_rz_b%:}" ;;
        \\    "${_rz_t}:"*) PATH="${_rz_t}:${_rz_b}${PATH#"${_rz_t}:"}" ;;
        \\    *) PATH="${_rz_b}${PATH}" ;;
        \\  esac
        \\  export PATH
        \\fi
        \\if test -z "${_rz_on}" && test -d "${R_HOME}/share/zig-config"; then
        \\  PATH="${PATH:+${PATH}:}${R_HOME}/share/zig-config"
        \\  export PATH
        \\fi
        \\
    ++ "## R CMD's own tools (rzig as patch, the build-tools group's pkgconf as pkgconf and pkg-config), then those of the env R_ZIG_TOOLCHAIN_ENV names, first on PATH, also in an R CMD that an R CMD starts (etc/Renviron puts R's tools before them again); plain R sessions do not have them (wave 18 G7, decision D2 b; wave 19 G12).\n" ++
        "_rz_x=\"${R_HOME}/" ++ rcmd_tools_dir ++ "${R_ZIG_TOOLCHAIN_ENV:+:${R_ZIG_TOOLCHAIN_ENV}/lib/R/" ++ rcmd_tools_dir ++ "}\"\n" ++
        \\case "${PATH}" in "${_rz_x}"|"${_rz_x}:"*) ;; *) PATH="${_rz_x}${PATH:+:${PATH}}"; export PATH ;; esac
        \\unset _rz_on _rz_v _rz_x _rz_b _rz_t
        \\export R_ZIG_LIBS
        \\
    ;
}

/// etc/Renviron as it ships (phase A4, F1.4), unix only (Windows R reads
/// etc/Rcmd_environ, rcmdEnviron, and etc/Renviron.site,
/// installEnvRuntime): untar() and unzip() use R's internal code
/// (installing a package without compiling runs no tar or unzip),
/// printing goes to a bare `lpr`, MAKE is R's `make` in every flavor and
/// the build-tools group's usr/bin leads PATH (feat-standalone-toolchain
/// B25), CMake's default toolchain file is etc/r-zig.cmake
/// (cmakeToolchain), every build names R's env's CA bundle (b16 T9), and
/// a tree that is not the env, in full, Tcl's script library
/// (installEnvRuntime).
/// `${X-default}` keeps a value set in the environment, as upstream's
/// Renviron does; Renviron expands a nested default only when it is a
/// whole ${...} term, hence the R_ZIG_ helper variables below. The tool
/// defaults PAGER/R_BROWSER/... come from the normalized configure table
/// (zigbuild/tools/normalize-subst.sh).
fn finalRenviron(ctx: *const Ctx, raw: []const u8) ![]u8 {
    const b = ctx.b;
    var out = std.ArrayList(u8).empty;
    var lines = std.mem.splitScalar(u8, std.mem.trimEnd(u8, raw, "\n"), '\n');
    while (lines.next()) |line| {
        if (std.mem.startsWith(u8, line, "TAR=")) {
            try out.appendSlice(b.allocator, "TAR=${TAR-'internal'}");
        } else if (std.mem.startsWith(u8, line, "R_UNZIPCMD=")) {
            try out.appendSlice(b.allocator, "R_UNZIPCMD=${R_UNZIPCMD-'internal'}");
        } else if (std.mem.startsWith(u8, line, "R_PRINTCMD=")) {
            try out.appendSlice(b.allocator, "R_PRINTCMD=${R_PRINTCMD-'lpr'}");
        } else {
            try out.appendSlice(b.allocator, line);
        }
        try out.append(b.allocator, '\n');
    }
    // CMake's default toolchain file (cmakeToolchain), in the conda build
    // too. R reads this file at startup and R CMD sources it, so package
    // builds get it either way.
    try out.appendSlice(b.allocator,
        \\## r-zig: CMake searches R's environment and R_ZIG_EXTRA_ENV's first (macOS: not Homebrew's, Fink's or MacPorts').
        \\R_ZIG_CMAKE_TOOLCHAIN_FILE=${R_HOME}/etc/r-zig.cmake
        \\CMAKE_TOOLCHAIN_FILE=${CMAKE_TOOLCHAIN_FILE-${R_ZIG_CMAKE_TOOLCHAIN_FILE}}
        \\
    );
    // Rust's cc-rs and cargo with R's compilers (rustEnv)
    try rustEnv(ctx, &out, "\n");
    // etc/Renviron, not Renviron.site: `R --vanilla`/`Rscript --vanilla`
    // imply --no-environ, which skips Renviron.site but still reads this
    // file. Why R_ZIG_CA_BUNDLE and not CURL_CA_BUNDLE: installEnvRuntime.
    // Both files are outside R_HOME (<prefix>/lib/R), in conda's places
    // under <prefix> (B27 a). Every unix build, the conda one too (b16
    // T9 H a, B16-D50): R's own env's bundle (ca-certificates' file in a
    // conda env) before the system's, as zig-openssl's default (libs
    // D187); a missing file falls to the system's, and the system's
    // certificate directory is trusted beside either (patch 0011; w18 D8 c).
    try out.appendSlice(b.allocator,
        \\## r-zig: R's environment's trust anchors, before the system's bundle; the system's certificate directory too (read by the patched libcurl.c).
        \\R_ZIG_CA_BUNDLE=${R_HOME}/../../ssl/cacert.pem
        \\
    );
    // No fontconfig variable: R's cairo module loads the tree's
    // etc/fonts itself (patch 0020), so programs R starts keep their own
    // fontconfig configuration (b15-release F76, R-D63; until build 15
    // FONTCONFIG_PATH and FONTCONFIG_FILE were set here).
    // full: Tcl's script library, which installEnvRuntime installs as
    // <prefix>/lib/tcl8.6 (R_HOME is <prefix>/lib/R); the vendored libtcl
    // names only the build env's. A Tcl that R starts gets this too, and
    // skips it when its version differs (init.tcl requires its exact
    // patchlevel, and Tcl moves on to its own).
    if (!ctx.prefix_is_env and ctx.feat.tcltk) {
        try out.appendSlice(b.allocator,
            \\## r-zig: Tcl's script library, shipped in the tree (tcltk).
            \\R_ZIG_TCL_LIBRARY=${R_HOME}/../tcl8.6
            \\TCL_LIBRARY=${TCL_LIBRARY-${R_ZIG_TCL_LIBRARY}}
            \\
        );
    }
    // Every flavor, the conda build's too: GNU make and the build tools
    // from the build-tools group's TC/usr/bin (feat-standalone-toolchain
    // B23, B25), while MAKE stays R's `make`. R's reader expands both
    // ${...} terms here, and bin/Rcmd sources this file with sh and
    // exports PATH (patch 0008), so package builds and system("make") see
    // it. A missing directory is harmless: a tree without the group, or a
    // conda env, keeps the make already on PATH. Each nested R prepends it
    // again, also harmless. After it the extras group's cmake/bin
    // (feat-extras-group), by the same rule: a package's configure or
    // makefile runs plain `cmake`; a conda env has its own cmake on PATH.
    // Last the build tools of the env R_ZIG_TOOLCHAIN_ENV names (its
    // r-zig-build-tools' lib/R/bin/toolchain/usr/bin; unset or empty: R's
    // own env's, R_ZIG_ENV_ROOT = R_HOME/../.., which repeats the first
    // entry), as Windows' Rcmd_environ (b15 decision ND-D4 a): a base-only
    // env whose toolchain is another env's finds that env's make. Both
    // readers take these lines: R's (Renviron.c, a nested default only
    // as a whole ${...} term, hence the helpers) and bin/Rcmd's sh. An
    // unset or empty PATH (env -i) gives the group's usr/bin once more,
    // not an empty last element, which a command search reads as the
    // current directory (SEC-1).
    try out.appendSlice(b.allocator,
        \\## r-zig: the build-tools group's usr/bin, then the extras group's cmake/bin, then the build tools of the env R_ZIG_TOOLCHAIN_ENV names (unset or empty: R's own env's), first on PATH (feat-standalone-toolchain B25; b15 ND-D4 a); no empty element (SEC-1).
        \\R_ZIG_ENV_ROOT=${R_HOME}/../..
        \\R_ZIG_TOOLCHAIN_ROOT=${R_ZIG_TOOLCHAIN_ENV:-${R_ZIG_ENV_ROOT}}
        \\R_ZIG_TOOLS_BIN=${R_HOME}/bin/toolchain/usr/bin
        \\PATH=${R_HOME}/bin/toolchain/usr/bin:${R_HOME}/bin/toolchain/cmake/bin:${R_ZIG_TOOLCHAIN_ROOT}/lib/R/bin/toolchain/usr/bin:${PATH:-${R_ZIG_TOOLS_BIN}}
        \\
    );
    return out.items;
}

/// tools' wre.txt: grep -E '^@(api|eapi|emb|for)(fun|var|hdr)' R-exts.texi
fn makeWreTxt(ctx: *const Ctx, io: std.Io) ![]u8 {
    const b = ctx.b;
    const texi = try readSrcFile(ctx, io, "doc/manual/R-exts.texi");
    var out = std.ArrayList(u8).empty;
    var lines = std.mem.splitScalar(u8, texi, '\n');
    while (lines.next()) |line| {
        for ([_][]const u8{ "@apifun", "@apivar", "@apihdr", "@eapifun", "@eapivar", "@eapihdr", "@embfun", "@embvar", "@embhdr", "@forfun", "@forvar", "@forhdr" }) |p| {
            if (std.mem.startsWith(u8, line, p)) {
                try out.appendSlice(b.allocator, line);
                try out.append(b.allocator, '\n');
                break;
            }
        }
    }
    return out.items;
}

/// Concatenate a package's R sources the way basepkg.mk does:
/// LC_COLLATE=C sorted R/*.R (+ R/<os_subdir>/*.R), S4 packages prefixed
/// with `.packageName <- "pkg"`. `os_subdir` is `"unix"` on linux/macOS,
/// `"windows"` on Windows (`src/library/Makefile.win`'s own `R_OSTYPE =
/// windows; RSRC = ... $(srcdir)/R/$(R_OSTYPE)/*.R` — the same per-OS-
/// subdir convention as unix's basepkg.mk, just a different directory
/// name), or `null` for packages with no OS-specific R code at all.
fn concatRSources(ctx: *const Ctx, io: std.Io, rdir_rel: []const u8, os_subdir: ?[]const u8, s4_pkgname: ?[]const u8) ![]u8 {
    return concatRSourcesEx(ctx, io, rdir_rel, os_subdir, s4_pkgname, &.{});
}

/// Like concatRSources, but skips any filename in `exclude` — tcltk's
/// R/unix/ has both zzz.R (real, full only) and zzzstub.R (slim's
/// no-op .onLoad); alphabetical sort would concatenate both.
fn concatRSourcesEx(ctx: *const Ctx, io: std.Io, rdir_rel: []const u8, os_subdir: ?[]const u8, s4_pkgname: ?[]const u8, exclude: []const []const u8) ![]u8 {
    const b = ctx.b;
    var out = std.ArrayList(u8).empty;
    if (s4_pkgname) |p| try out.appendSlice(b.allocator, b.fmt(".packageName <- \"{s}\"\n", .{p}));

    const dirs: []const []const u8 = if (os_subdir) |sub|
        &.{ rdir_rel, b.fmt("{s}/{s}", .{ rdir_rel, sub }) }
    else
        &.{rdir_rel};

    for (dirs) |drel| {
        var names = std.ArrayList([]const u8).empty;
        const dabs = b.fmt("{s}/{s}", .{ ctx.src_abs, drel });
        var dir = try std.Io.Dir.cwd().openDir(io, dabs, .{ .iterate = true });
        defer dir.close(io);
        var it = dir.iterate();
        while (try it.next(io)) |ent| {
            if (ent.kind != .file) continue;
            if (!std.mem.endsWith(u8, ent.name, ".R")) continue;
            var skip = false;
            for (exclude) |e| {
                if (std.mem.eql(u8, ent.name, e)) {
                    skip = true;
                    break;
                }
            }
            if (skip) continue;
            try names.append(b.allocator, try b.allocator.dupe(u8, ent.name));
        }
        std.mem.sort([]const u8, names.items, {}, strLessThan);
        for (names.items) |n| {
            const content = try readSrcFile(ctx, io, b.fmt("{s}/{s}", .{ drel, n }));
            try out.appendSlice(b.allocator, content);
        }
    }
    return out.items;
}

fn strLessThan(_: void, a: []const u8, b_: []const u8) bool {
    return std.mem.lessThan(u8, a, b_);
}

/// The `Built:` time in the staged base and tools DESCRIPTIONs, which the
/// bootstrap reads (loadNamespace checks their R version) and then writes
/// again with its own time (mkdesc, bootgate's decision). SOURCE_DATE_EPOCH
/// (https://reproducible-builds.org/specs/source-date-epoch/; F2.2) when
/// set, else the epoch: never the wall clock, which would change the
/// staged payload, and so run the bootstrap, on every build (M-19).
fn stagedBuiltTime(b: *std.Build) []const u8 {
    const secs: u64 = if (b.graph.environ_map.get("SOURCE_DATE_EPOCH")) |sde|
        std.fmt.parseInt(u64, std.mem.trim(u8, sde, " \n\r\t"), 10) catch @panic("invalid SOURCE_DATE_EPOCH (must be an integer unix timestamp)")
    else
        0;
    const es = std.time.epoch.EpochSeconds{ .secs = secs };
    const yd = es.getEpochDay().calculateYearDay();
    const md = yd.calculateMonthDay();
    const ds = es.getDaySeconds();
    return b.fmt("{d:0>4}-{d:0>2}-{d:0>2} {d:0>2}:{d:0>2}:{d:0>2} UTC", .{
        yd.year,              md.month.numeric(),      md.day_index + 1,
        ds.getHoursIntoDay(), ds.getMinutesIntoHour(), ds.getSecondsIntoMinute(),
    });
}

// ----------------------------------------------------------------------
// bootstrap: the R-level package installation, as sequenced Run steps
// ----------------------------------------------------------------------

/// Variables that differ between two shells (an SSH client's port, a
/// terminal's session) or two `pixi run`s (INIT_CWD, the directory a task
/// was started from), and that no step reads; R_ZIG_BOOTGATE_LIST,
/// which only build.zig and bootgate's check read, from their own
/// environment (final review BLD-1, BLD-4); and R_ZIG_ERRTRAP_DIR, which
/// only scripts/env.sh reads, a diagnostic that CI's windows-11-arm legs
/// set (b15-release F72). A Run step that sets a
/// variable holds a copy of the whole environment, and zig hashes every
/// entry into the step's key (and bootgate's key has each gated step's
/// environment), so with them the step would run again on every build.
const volatile_env = [_][]const u8{
    "SSH_CLIENT", "SSH_CONNECTION",      "SSH_TTY",           "SSH_AUTH_SOCK", "OLDPWD", "SHLVL",          "_",
    "WINDOWID",   "TERM_SESSION_ID",     "TMUX",              "TMUX_PANE",     "STY",    "XDG_SESSION_ID", "GPG_TTY",
    "INIT_CWD",   "R_ZIG_BOOTGATE_LIST", "R_ZIG_ERRTRAP_DIR",
};
/// The same, by prefix: pixi's own (e.g. PIXI_ENVIRONMENT_PLATFORMS, in
/// no fixed order) and GitHub Actions'. The runner gives every step of a
/// job new values of some of its names (GITHUB_ACTION and its file
/// commands' paths: GITHUB_ENV to GITHUB_STEP_SUMMARY, and since runner
/// 2.336 GITHUB_ARTIFACTS and GITHUB_ARTIFACTS_LIST), and it exports each
/// name of its `github` context as GITHUB_<NAME>, so a file command it
/// adds later is one too. With the two newer ones in their environment,
/// CI's check and verify-package ran R's bootstrap again (b15-release
/// CX-F2, F65, R-D53). No step reads one (F66), and a caller's
/// GITHUB_TOKEN stays out of the R steps and of the key's list.
const volatile_env_prefixes = [_][]const u8{ "PIXI_", "GITHUB_" };

/// Leaves volatile_env, every name with a volatile_env_prefixes prefix
/// and every name that starts with "=" or "!" out of `run`'s environment:
/// the bootstrap's gated steps and winDlltool's step. The last are
/// cmd.exe's hidden =ExitCode (the exit code of the program cmd ran last)
/// and =C: (a drive's directory), which zig keeps, and which Cygwin's bash
/// passes on as !EXITCODE and !C:. The others keep their order: zig's key
/// of winDlltool's step takes the entries in the map's order, and
/// removeEnvironmentVariable's swapRemove moves the last entry into the
/// gap, so the order, and so the key, would depend on which of these were
/// set (b15 CX-F2: a build with GitHub's variables set after one without
/// ran R's bootstrap again). bootgate's key sorts them (Boot.keyDigest).
fn dropVolatileEnv(run: *std.Build.Step.Run) void {
    const env = run.getEnvMap();
    for (volatile_env) |k| _ = env.orderedRemove(k);
    var i: usize = 0;
    while (i < env.keys().len) {
        const k = env.keys()[i];
        if (hasVolatilePrefix(k) or (k.len > 0 and (k[0] == '=' or k[0] == '!'))) {
            _ = env.orderedRemove(k);
        } else i += 1;
    }
}

fn hasVolatilePrefix(name: []const u8) bool {
    for (volatile_env_prefixes) |p| if (std.mem.startsWith(u8, name, p)) return true;
    return false;
}

const Boot = struct {
    ctx: *const Ctx,
    last: *std.Build.Step,
    /// bootgate (zigbuild/tools/bootgate.zig), which runs every gated
    /// step's command, or not, as its decision says.
    exe: *std.Build.Step.Compile,
    /// bootgate's decision: "run" or "skip" for every gated step alike,
    /// then the bootstrap's `Built:` time.
    decision: std.Build.LazyPath,
    /// Each gated step's command, stdin, environment and working
    /// directory: part of bootgate's key, so that a change to any step
    /// runs them all.
    key: std.crypto.hash.sha2.Sha256 = .init(.{}),
    runs: std.ArrayList(*std.Build.Step.Run) = .empty,
    /// The key's text, when R_ZIG_BOOTGATE_LIST is on (bootgate's list:
    /// bootstrap() writes it beside the stamp, as <stamp>.key.list).
    list: ?*std.ArrayList(u8) = null,

    fn feed(self: *Boot, bytes: []const u8) void {
        self.key.update(bytes);
        if (self.list) |l| l.appendSlice(self.ctx.b.allocator, bytes) catch @panic("OOM");
    }

    /// `bootgate run <decision> -- <argv>`, next in the chain. Every gated
    /// step runs on every build, as all of them did before (has_side_
    /// effects), and bootgate runs its command, or exits at once, for all
    /// of them alike: never zig's cache, whose hit or miss is per step,
    /// and which takes an input file rewritten unchanged for a change.
    fn gate(self: *Boot, name: []const u8, argv: []const []const u8) *std.Build.Step.Run {
        const run = self.ctx.b.addRunArtifact(self.exe);
        run.setName(name);
        run.addArg("run");
        run.addFileArg(self.decision);
        run.addArg("--");
        run.addArgs(argv);
        // stdin a pipe, empty unless r() gives the code: bootgate reads it
        // to the end on a skip, and the build's own stdin is not for it
        run.setStdIn(.{ .bytes = "" });
        run.has_side_effects = true;
        run.step.dependOn(self.last);
        self.last = &run.step;
        self.feed(name);
        self.feed("\x00");
        for (argv) |a| {
            self.feed(a);
            self.feed("\x00");
        }
        self.runs.append(self.ctx.b.allocator, run) catch @panic("OOM");
        return run;
    }

    /// Run `bin/R --vanilla --no-echo` with `code` on stdin (unix/macOS), or
    /// `bin/x64/Rterm.exe --vanilla --no-echo` with `code` on stdin
    /// (Windows) — exactly gnuwin32's own bootstrap mechanism
    /// (`src/gnuwin32/fixed/Makeconf`: `R_EXE = ... Rterm.exe --vanilla
    /// --no-echo`, fed via `cat file | $(R_EXE)`), NOT Rscript.exe: on
    /// Windows, Rscript.c's own main() only handles `--version`/`--help`
    /// directly — anything else gets re-exec'd to `<RHOME>\bin\x64\
    /// Rterm.exe` internally, so bootstrapping straight against Rterm.exe
    /// is both more direct and the one path gnuwin32 actually exercises
    /// (found the hard way: an earlier Rscript.exe+tempfile version of this
    /// function got every bootstrap step to report success, but silently
    /// never produced a working base package, since Rscript.exe's own
    /// startup for anything beyond --version/--help depends on a real,
    /// already-installed Rterm.exe existing).
    /// `--args <decision>` follows, so the code can read the bootstrap's
    /// `Built:` time, the decision's second line (commandArgs(TRUE)[1]).
    fn r(self: *Boot, name: []const u8, code: []const u8) *std.Build.Step.Run {
        const b = self.ctx.b;
        const rbin = switch (self.ctx.os) {
            .windows => b.fmt("{s}/{s}/Rterm.exe", .{ self.ctx.rhome, self.ctx.archSub("bin") }),
            else => b.fmt("{s}/bin/R", .{self.ctx.rhome}),
        };
        const run = self.gate(b.fmt("R bootstrap: {s}", .{name}), &.{ rbin, "--vanilla", "--no-echo", "--args" });
        run.addFileArg(self.decision);
        run.setStdIn(.{ .bytes = b.dupe(code) });
        self.feed(code);
        run.setEnvironmentVariable("TZ", "UTC");
        run.setEnvironmentVariable("LC_ALL", "C");
        run.setEnvironmentVariable("R_DEFAULT_PACKAGES", "NULL");
        run.setEnvironmentVariable("R_ENABLE_JIT", "0");
        // base packages keep no source, whatever the caller's environment
        // says (R_KEEP_PKG_SOURCE=yes would put each package's source, as
        // R_HOME/library/<pkg>/R/<pkg>, in its code database)
        run.setEnvironmentVariable("R_KEEP_PKG_SOURCE", "no");
        // tcltk loads without starting Tk (unix; the rewrite step loads it
        // in full): no display is opened, and none is warned about
        run.setEnvironmentVariable("R_DONT_USE_TK", "1");
        // .libPaths() holds R's own library only: base's code database
        // keeps the list the bootstrap ran with, and the R_HOME step below
        // makes only R_HOME's entries relative. A user library that
        // exists on the build machine (patch 0001's XDG one, from
        // etc/Renviron's R_LIBS_USER default) or the caller's R_LIBS or
        // R_LIBS_SITE would ship in base.rdx (b15-rzig F-RZ25).
        run.setEnvironmentVariable("R_LIBS_USER", b.fmt("{s}/library", .{self.ctx.rhome}));
        run.removeEnvironmentVariable("R_LIBS");
        run.removeEnvironmentVariable("R_LIBS_SITE");
        if (self.ctx.buildLdPath()) |p| run.setEnvironmentVariable("R_LD_LIBRARY_PATH", p);
        dropVolatileEnv(run);
        return run;
    }

    fn cmd(self: *Boot, name: []const u8, argv: []const []const u8) *std.Build.Step.Run {
        return self.gate(name, argv);
    }

    /// A step that runs on every build, after the gated ones before it.
    /// A command that starts with an op (`@executable`, fsops.zig) is
    /// that op, run by bootgate.
    fn always(self: *Boot, name: []const u8, argv: []const []const u8) *std.Build.Step.Run {
        const run = if (fsops.isOp(argv[0])) blk: {
            const op = self.ctx.b.addRunArtifact(self.exe);
            op.addArg("op");
            op.addArgs(argv);
            break :blk op;
        } else self.ctx.b.addSystemCommand(argv);
        run.setName(name);
        run.has_side_effects = true;
        run.step.dependOn(self.last);
        self.last = &run.step;
        return run;
    }

    /// The key's last part, once every gated step exists: each one's
    /// environment (null: the build's own, whose changes do not reach the
    /// bootstrap's results), by name, and working directory. By name, not
    /// in the map's order, which depends on what the caller had set: r()'s
    /// removeEnvironmentVariable is the map's swapRemove, and its
    /// setEnvironmentVariable appends a name the caller had not set, so a
    /// shell with R_LIBS, LC_ALL or TZ set and one without gave the same
    /// variables in another order and ran the bootstrap again (final
    /// review BLD-2; b15-release R-D44 c).
    fn keyDigest(self: *Boot) []const u8 {
        for (self.runs.items) |run| {
            const env = run.environ_map orelse continue;
            const keys = env.keys();
            const order = self.ctx.b.allocator.alloc(usize, keys.len) catch @panic("OOM");
            for (order, 0..) |*o, i| o.* = i;
            std.mem.sort(usize, order, keys, struct {
                fn lessThan(ks: [][]const u8, x: usize, y: usize) bool {
                    return std.mem.lessThan(u8, ks[x], ks[y]);
                }
            }.lessThan);
            for (order) |i| {
                self.feed(keys[i]);
                self.feed("=");
                self.feed(env.values()[i]);
                self.feed("\x00");
            }
            if (run.cwd) |c| switch (c) {
                .cwd_relative => |p| self.feed(p),
                else => {}, // mkdesc's: its DESCRIPTION is in the key
            };
            self.feed("\x01");
        }
        var out: [std.crypto.hash.sha2.Sha256.digest_length]u8 = undefined;
        self.key.final(&out);
        return self.ctx.b.fmt("{x}", .{&out});
    }
};

/// bootgate for the build machine, built once: the bootstrap's gate, and
/// the runner of the file ops (zigbuild/tools/fsops.zig) of the bootstrap
/// and of `zig build check`, so neither starts rm, cp, chmod, mkdir,
/// unzip, gzip or sh (b15-rzig RV6).
fn bootgateExe(ctx: *Ctx) *std.Build.Step.Compile {
    if (ctx.bootgate) |exe| return exe;
    const b = ctx.b;
    const exe = b.addExecutable(.{ .name = "bootgate", .root_module = b.createModule(.{
        .root_source_file = b.path("zigbuild/tools/bootgate.zig"),
        .target = b.graph.host,
        .optimize = .ReleaseSafe,
    }) });
    ctx.bootgate = exe;
    return exe;
}

/// `bootgate op <argv>`: one file op (fsops.zig), run on every build.
fn fileOp(ctx: *Ctx, name: []const u8, argv: []const []const u8) *std.Build.Step.Run {
    const run = ctx.b.addRunArtifact(bootgateExe(ctx));
    run.setName(name);
    run.addArg("op");
    run.addArgs(argv);
    run.has_side_effects = true;
    return run;
}

fn bootstrap(ctx: *Ctx, io: std.Io, libstage_dir: std.Build.LazyPath) !*std.Build.Step {
    const b = ctx.b;
    const rhome = ctx.rhome;
    const lib = b.fmt("{s}/library", .{rhome});
    const srclib = b.fmt("{s}/src/library", .{ctx.src_abs});

    // The gate (zigbuild/tools/bootgate.zig), after the install step: the
    // tree and source state it compares is the one the bootstrap would
    // start from. One stamp per prefix, in zig's local cache, beside the
    // results of the steps it lets zig's cache skip, with bootgate's cache
    // of the files' digests (<stamp>.digests).
    const gate_exe = bootgateExe(ctx);
    const stamp = b.fmt("{s}/r-zig-bootstrap/{x}.stamp", .{
        try localCacheDir(b, io), std.hash.Wyhash.hash(0, ctx.prefix),
    });
    const check = b.addRunArtifact(gate_exe);
    check.setName("bootstrap gate");
    check.has_side_effects = true;
    check.step.dependOn(b.getInstallStep());
    // The env's libraries an earlier build copied into the tree go first
    // (vendorSteps): R runs from the tree here, and a stale copy there
    // would come before the env's.
    const vendor = vendorSteps(ctx);
    if (vendor) |v| {
        v.remove.step.dependOn(b.getInstallStep());
        check.step.dependOn(&v.remove.step);
    }
    check.addArgs(&.{ "check", stamp });
    const decision = check.addOutputFileArg("decision");

    var boot = Boot{ .ctx = ctx, .last = &check.step, .exe = gate_exe, .decision = decision };
    const list_var = b.graph.environ_map.get("R_ZIG_BOOTGATE_LIST");
    const want_list = switch (onoff.parse(list_var)) {
        .on => true,
        .off => false,
        .other => blk: {
            std.debug.print("warning: " ++ onoff.message ++ "\n", .{ "R_ZIG_BOOTGATE_LIST", list_var.? });
            break :blk false;
        },
    };
    if (want_list) {
        boot.list = try b.allocator.create(std.ArrayList(u8));
        boot.list.?.* = .empty;
        try std.Io.Dir.cwd().createDirPath(io, std.fs.path.dirname(stamp).?);
    }

    // Reset library/ to the pristine staged payload: the bootstrap mutates
    // it in place (lazyload DBs, Meta/, baseloader), so an interrupted or
    // repeated build must never start from half-bootstrapped state. The
    // copy's files are user-writable, as R must write there (zig cache
    // artifacts can carry read-only modes). The file steps of the
    // bootstrap are bootgate's ops (fsops.zig): no rm, cp, chmod, mkdir,
    // unzip or gzip from PATH (b15-rzig RV6).
    {
        const run = boot.cmd("reset library", &.{ "@fresh-tree", lib });
        run.addDirectoryArg(libstage_dir);
    }

    // executable bits: WriteFiles/InstallDir produce 0644 files. Windows has
    // neither a bin/R wrapper script nor the unix scripts_s/scripts_b shell
    // scripts (Rscript.exe *is* the front end, and .exe files need no
    // execute bit on NTFS) — skip entirely there. On every build, gated or
    // not: the install step gives these files their 0644 back each time.
    if (ctx.os != .windows) {
        var argv = std.ArrayList([]const u8).empty;
        try argv.append(b.allocator, "@executable");
        try argv.append(b.allocator, b.fmt("{s}/bin/R", .{ctx.prefix}));
        try argv.append(b.allocator, b.fmt("{s}/bin/Rscript", .{ctx.prefix}));
        try argv.append(b.allocator, b.fmt("{s}/bin/R", .{rhome}));
        try argv.append(b.allocator, b.fmt("{s}/bin/Rscript", .{rhome}));
        for (rspec.scripts_s) |s| try argv.append(b.allocator, b.fmt("{s}/bin/{s}", .{ rhome, s }));
        for (rspec.scripts_b) |s| try argv.append(b.allocator, b.fmt("{s}/bin/{s}", .{ rhome, s }));
        for (config_shims) |s| try argv.append(b.allocator, b.fmt("{s}/share/zig-config/{s}-config", .{ rhome, s }));
        _ = boot.always("chmod scripts", argv.items);
    }

    // share/zoneinfo (internal tzcode database)
    _ = boot.cmd("unzip zoneinfo", &.{
        "@unzip",
        b.fmt("{s}/src/extra/tzone/zoneinfo.zip", .{ctx.src_abs}),
        b.fmt("{s}/share", .{rhome}),
    });

    // tools sysdata (needs only base+tools R sources, both installed as text)
    _ = boot.r("tools sysdata", b.fmt(
        "tools:::sysdata2LazyLoadDB(\"{s}/tools/R/sysdata.rda\",\"{s}/tools/R\")",
        .{ srclib, lib },
    ));

    // per-package DESCRIPTION install runs R in a dir containing DESCRIPTION
    // (basepkg.mk mkdesc): stage each substituted DESCRIPTION in a wf dir.
    const mkdesc = struct {
        fn add(bt: *Boot, ctx2: *const Ctx, io2: std.Io, pkg: []const u8) !void {
            const b2 = ctx2.b;
            const wf = b2.addWriteFiles();
            const desc = try substFile(ctx2, io2, b2.fmt("src/library/{s}/DESCRIPTION.in", .{pkg}));
            _ = wf.add("DESCRIPTION", desc);
            // builtStamp: tools:::.install_package_description() defaults
            // to Sys.time() when omitted (which ignores SOURCE_DATE_EPOCH)
            // — R has a builtStamp param "some build systems want to
            // supply a package-build timestamp for reproducibility"
            // exactly for this; use it: the decision's time, which bootgate
            // takes from SOURCE_DATE_EPOCH when set, and which stays the
            // same while the bootstrap is skipped.
            const run = bt.r(b2.fmt("{s} mkdesc", .{pkg}), b2.fmt(
                "tools:::.install_package_description('.', '{s}/library/{s}', readLines(commandArgs(TRUE)[1L])[2L])",
                .{ ctx2.rhome, pkg },
            ));
            bt.feed(desc);
            run.setCwd(wf.getDirectory());
        }
    }.add;

    // compiler: description, then byte-compile itself (mklazycomp)
    try mkdesc(&boot, ctx, io, "compiler");
    {
        const run = boot.r("compiler mklazycomp", "tools:::makeLazyLoading(\"compiler\")");
        run.setEnvironmentVariable("_R_COMPILE_PKGS_", "1");
        run.setEnvironmentVariable("R_COMPILER_SUPPRESS_ALL", "1");
    }

    // translations (minimal stages no catalogs, see stageLibraryPayload —
    // but .install_package_description writes into the package dir, so
    // it has to exist)
    if (ctx.variant == .minimal) {
        _ = boot.cmd("mkdir translations", &.{ "@mkdir", b.fmt("{s}/translations", .{lib}) });
    }
    try mkdesc(&boot, ctx, io, "translations");

    // base: makebasedb.R builds base.rdb/rdx, then baseloader takes over R/base
    {
        const code = try readSrcFile(ctx, io, "src/library/base/makebasedb.R");
        const run = boot.r("base mklazycomp", code);
        run.setEnvironmentVariable("_R_COMPILE_PKGS_", "1");
        run.setEnvironmentVariable("R_COMPILER_SUPPRESS_ALL", "1");
    }
    _ = boot.cmd("install baseloader", &.{
        "@copy-file", b.fmt("{s}/base/baseloader.R", .{srclib}), b.fmt("{s}/base/R/base", .{lib}),
    });

    // tools: its own makeLazyLoad.R + makeLazyLoading (needs R_SYSTEM_ABI)
    {
        const mk = try readSrcFile(ctx, io, "src/library/tools/R/makeLazyLoad.R");
        const code = b.fmt("{s}\nmakeLazyLoading(\"tools\")\n", .{mk});
        const run = boot.r("tools mklazycomp", code);
        run.setEnvironmentVariable("_R_COMPILE_PKGS_", "1");
        run.setEnvironmentVariable("R_COMPILER_SUPPRESS_ALL", "1");
        // R_SYSTEM_ABI: configure's case-statement has no mingw/Windows
        // branch at all (falls through to "?"), and there's no real
        // config.status to capture on Windows anyway (F6.1) — only read by
        // tools/R/sotools.R (informational ABI-compatibility string for
        // compiled-package loading, not load-bearing for base bootstrap).
        // Shape matches configure's own pattern ("<os>,<cc>,<cxx>,<fc>,
        // <fc>"): zig's clang is GCC-compatible, as unix's captures say
        // (gcc,gxx), and the Fortran compiler is flang, spelled as
        // tools/Makefile.win spells it for an LLVM build.
        run.setEnvironmentVariable("R_SYSTEM_ABI", ctx.subst.get("R_SYSTEM_ABI") orelse "windows,gcc,gxx,flang,flang");
    }
    // tools/Makefile.in's `all` ends with .install_package_description —
    // unlike other mkdesc2 users this is not optional: it writes
    // Meta/features.rds (internalsID), without which loadNamespace refuses
    // any package that has a libs/ dir once Meta/ exists.
    try mkdesc(&boot, ctx, io, "tools");

    // remaining base packages, R_PKGS_BASE1 order
    const base1 = [_][]const u8{ "utils", "grDevices", "graphics", "stats", "datasets", "methods", "grid", "splines", "stats4", "tcltk", "parallel" };
    for (base1) |pkg| {
        try mkdesc(&boot, ctx, io, pkg);

        if (std.mem.eql(u8, pkg, "utils")) {
            _ = boot.r("utils sysdata", b.fmt(
                "tools:::sysdata2LazyLoadDB(\"{s}/utils/R/sysdata.rda\",\"{s}/utils/R\")",
                .{ srclib, lib },
            ));
        }
        if (std.mem.eql(u8, pkg, "grDevices")) {
            _ = boot.r("grDevices mkdemos", b.fmt(
                "tools:::.install_package_demos('{s}/grDevices', '{s}/grDevices')",
                .{ srclib, lib },
            ));
            const afms = try listFiles(ctx, io, "src/library/grDevices/inst/afm", ".afm");
            var argv = std.ArrayList([]const u8).empty;
            // gzip -9fn: no name and no time in the gzip header, which
            // would otherwise hold the compression's wall-clock time and
            // break reproducibility (F2.2) even with identical input bytes
            // and a fixed SOURCE_DATE_EPOCH.
            try argv.append(b.allocator, "@gzip");
            for (afms) |f| try argv.append(b.allocator, b.fmt("{s}/grDevices/afm/{s}", .{ lib, f }));
            _ = boot.cmd("gzip grDevices afm", argv.items);
        }
        if (std.mem.eql(u8, pkg, "graphics")) {
            _ = boot.r("graphics mkdemos", b.fmt(
                "tools:::.install_package_demos('{s}/graphics', '{s}/graphics')",
                .{ srclib, lib },
            ));
        }
        if (std.mem.eql(u8, pkg, "stats")) {
            _ = boot.r("stats mkdemos", b.fmt(
                "tools:::.install_package_demos('{s}/stats', '{s}/stats')",
                .{ srclib, lib },
            ));
        }
        if (std.mem.eql(u8, pkg, "tcltk")) {
            _ = boot.r("tcltk mkdemos", b.fmt(
                "tools:::.install_package_demos('{s}/tcltk', '{s}/tcltk')",
                .{ srclib, lib },
            ));
            if (!ctx.feat.tcltk) continue; // stub: no real R code to lazycomp
        }
        if (std.mem.eql(u8, pkg, "datasets")) {
            _ = boot.r("datasets data db", "tools:::data2LazyLoadDB(\"datasets\", compress=3)");
            _ = boot.cmd("restore morley.tab", &.{
                "@copy-file", b.fmt("{s}/datasets/data/morley.tab", .{srclib}), b.fmt("{s}/datasets/data/", .{lib}),
            });
            continue; // no R code
        }

        if (std.mem.eql(u8, pkg, "methods")) {
            // methods bootstraps itself via loadNamespace, then nspackloader
            const run = boot.r("methods RfilesLazy", "invisible(loadNamespace(\"methods\"))");
            run.setEnvironmentVariable("_R_COMPILE_PKGS_", "1");
            run.setEnvironmentVariable("R_COMPILER_SUPPRESS_ALL", "1");
            _ = boot.cmd("install methods nspackloader", &.{
                "@copy-file", b.fmt("{s}/share/R/nspackloader.R", .{ctx.src_abs}), b.fmt("{s}/methods/R/methods", .{lib}),
            });
        } else {
            const run = boot.r(b.fmt("{s} mklazycomp", .{pkg}), b.fmt("tools:::makeLazyLoading(\"{s}\")", .{pkg}));
            run.setEnvironmentVariable("_R_COMPILE_PKGS_", "1");
            run.setEnvironmentVariable("R_COMPILER_SUPPRESS_ALL", "1");
        }
    }

    // base DESCRIPTION refresh (src/library/Makefile: cd base && make mkdesc)
    try mkdesc(&boot, ctx, io, "base");

    // metadata caches. src/library/Makefile's
    // .vinstall_package_descriptions_as_RDS is not run: every base package's
    // mkdesc above already wrote Meta/package.rds, and that function
    // rewrites one only when package.rds is not newer than DESCRIPTION, so
    // its effect followed the file clock. On linux the two writes are
    // milliseconds apart and it kept mkdesc's file; on Windows, whose file
    // times often tie, it rewrote methods' from the installed DESCRIPTION,
    // whose References field wraps differently, in some builds only.
    _ = boot.cmd("rm nsInfo cache", &.{ "@rm-file", b.fmt("{s}/tools/Meta/nsInfo.rds", .{lib}) });
    {
        const run = boot.r("namespaces as RDS", b.fmt(
            "tools:::.vinstall_package_namespaces_as_RDS(\"{s}\", \"{s}\")",
            .{ lib, joinSpace(b, &rspec.pkgs_base) },
        ));
        run.setEnvironmentVariable("R_DEFAULT_PACKAGES", "tools");
    }
    {
        const run = boot.r("R bibliographies", b.fmt(
            "tools:::.install_R_bibliographies_as_RDS(\"{s}/share/bibliographies\")",
            .{rhome},
        ));
        run.setEnvironmentVariable("R_DEFAULT_PACKAGES", "tools,utils");
    }
    {
        const run = boot.r("R dictionaries", b.fmt(
            "tools:::.install_R_dictionaries_as_RDS(\"{s}/share/dictionaries\")",
            .{rhome},
        ));
        run.setEnvironmentVariable("R_DEFAULT_PACKAGES", "tools");
    }

    // docs: parsed Rd DBs, package metadata, help indices.
    // The parsed Rd DBs take tools:::.install_package_Rd_objects' steps,
    // run in R's source tree with names relative to it. That function
    // names each Rd file by its absolute path (each Rd object's srcref
    // and Rdfile, help/paths.rds), and each srcfile keeps R's working
    // directory: the source tree and the checkout. Here an Rd object
    // names src/library/base/man/abbreviate.Rd, as __FILE__ names
    // src/main/character.c (filePathFlags), and its working directory is
    // ".". R uses these names only for the file's name (help's messages,
    // paths.rds' "first"). Its up-to-date test is left out: library/ is
    // new on every build.
    {
        const run = boot.r("install parsed Rd", b.fmt(
            \\options(warn=2)
            \\for (p in strsplit("{s}", " ")[[1]]) {{
            \\    man <- file.path("src/library", p, "man")
            \\    db <- tools:::.build_Rd_db(dirname(man), tools:::list_files_with_type(man, "docs"))
            \\    for (rd in db) assign("wd", ".", envir = attr(attr(rd, "srcref"), "srcfile"))
            \\    help <- file.path("{s}", p, "help")
            \\    dir.create(help, FALSE)
            \\    saveRDS(structure(names(db), first = nchar(man) + 2L), file.path(help, "paths.rds"))
            \\    names(db) <- sub("[.][Rr]d$", "", basename(names(db)))
            \\    tools:::makeLazyLoadDB(db, file.path(help, p))
            \\}}
        , .{ joinSpace(b, &rspec.pkgs_base), lib }));
        run.setCwd(.{ .cwd_relative = ctx.src_abs });
    }
    {
        const run = boot.r("package metadata", b.fmt(
            "tools:::.vinstall_package_indices(\"{s}\", \"{s}\", \"{s}\")",
            .{ srclib, lib, joinSpace(b, &rspec.pkgs_base) },
        ));
        run.setEnvironmentVariable("R_DEFAULT_PACKAGES", "tools");
    }
    {
        const run = boot.r("help indices", b.fmt(
            \\for (p in strsplit("{s}", " ")[[1]])
            \\    tools:::.writePkgIndices(file.path("{s}", p), file.path("{s}", p))
        , .{ joinSpace(b, &rspec.pkgs_base), srclib, lib }));
        run.setEnvironmentVariable("R_DEFAULT_PACKAGES", "utils");
    }

    // doc/NEWS artifacts (doc/Makefile docs target, sans pdflatex/help2man),
    // parsed as the Rd DBs are: in R's source tree, as doc/NEWS.Rd, with
    // "." as the working directory.
    {
        // Windows: the port's CHANGES too (doc/Makefile.win), whose
        // html/CHANGES.html rwin.html (doc/html/index.html) links.
        const changes = if (ctx.os == .windows)
            \\saveRDS(news("../src/gnuwin32/CHANGES.Rd"), file.path(doc, "CHANGES.rds"))
            \\tools:::Rd2txt_NEWS_in_Rd(file.path(doc, "CHANGES.rds"), file.path(doc, "CHANGES"), outputEncoding = "ASCII//TRANSLIT")
            \\tools:::Rd2HTML_NEWS_in_Rd(file.path(doc, "CHANGES.rds"), file.path(doc, "html/CHANGES.html"))
        else
            "";
        const run = boot.r("doc NEWS", b.fmt(
            \\options(warn=1)
            \\news <- function(f) {{
            \\    rd <- tools::parse_Rd(file.path("doc", f))
            \\    assign("wd", ".", envir = attr(attr(rd, "srcref"), "srcfile"))
            \\    tools:::prepare_Rd(rd, stages = 'install', warningCalls = FALSE)
            \\}}
            \\doc <- "{s}/doc"
            \\saveRDS(news("NEWS.Rd"), file.path(doc, "NEWS.rds"))
            \\tools:::Rd2txt_NEWS_in_Rd(file.path(doc, "NEWS.rds"), file.path(doc, "NEWS"))
            \\tools:::Rd2HTML_NEWS_in_Rd(file.path(doc, "NEWS.rds"), file.path(doc, "html/NEWS.html"))
            \\saveRDS(news("NEWS.2.Rd"), file.path(doc, "NEWS.2.rds"))
            \\saveRDS(news("NEWS.3.Rd"), file.path(doc, "NEWS.3.rds"))
            \\{s}
        , .{ rhome, changes }));
        run.setEnvironmentVariable("R_DEFAULT_PACKAGES", "");
        run.setCwd(.{ .cwd_relative = ctx.src_abs });
    }

    // R_HOME in the code databases, made relative to R_HOME. R records
    // where the bootstrap ran it: base's .Library, .popath and
    // .libPaths(), each namespace's path, methods' DLL path, and the frame
    // of methods' start-up, which envRefClass's methods keep (libname,
    // dbbase). R sets the first ones again when it starts and never reads
    // the namespace paths back (nspackloader.R). No prefix R runs from is
    // neutral, since R resolves R_HOME to its real path, and R's own
    // set.install.dir covers only a namespace's path. So this step writes
    // each entry that names R_HOME again, with library/stats for
    // <R_HOME>/library/stats (a forced promise becomes its value), and
    // copies every other entry byte for byte. The new files replace the
    // old ones at the end: R reads its namespaces' code from them while
    // it runs. (Reading tcltk's entries loads tcltk, which warns without
    // a display.)
    _ = boot.r("relative R_HOME in code DBs", b.fmt(
        \\home <- unique(c("{s}", R.home(), normalizePath(R.home(), "/")))
        \\rel <- function(x) {{
        \\    if (typeof(x) == "promise") x <- eval(x)
        \\    if (is.character(x)) {{
        \\        for (h in home) {{
        \\            i <- which(x == h | startsWith(x, paste0(h, "/")))
        \\            x[i] <- ifelse(x[i] == h, ".", substring(x[i], nchar(h) + 2L))
        \\        }}
        \\    }} else if (is.list(x)) {{
        \\        for (i in seq_along(x)) if (!is.null(x[[i]])) x[[i]] <- rel(x[[i]])
        \\    }}
        \\    for (a in setdiff(names(attributes(x)), "class")) attr(x, a) <- rel(attr(x, a))
        \\    x
        \\}}
        \\named <- function(x) {{
        \\    r <- serialize(x, NULL)
        \\    any(vapply(home, function(h) length(grepRaw(h, r, fixed = TRUE)) > 0L, NA))
        \\}}
        \\ref <- function(n) structure(new.env(parent = emptyenv()), ref = n)
        \\done <- character()
        \\for (rdx in list.files("{s}", "[.]rdx$", recursive = TRUE, full.names = TRUE)) {{
        \\    rdb <- sub("x$", "b", rdx)
        \\    idx <- readRDS(rdx)
        \\    keys <- c(idx$variables, idx$references)
        \\    vals <- suppressWarnings(lapply(keys, lazyLoadDBfetch, rdb, idx$compressed, ref))
        \\    hit <- vapply(vals, named, NA)
        \\    if (!any(hit)) next
        \\    old <- readBin(rdb, "raw", file.size(rdb))
        \\    out <- paste0(rdb, ".new")
        \\    close(file(out, "wb"))
        \\    for (i in seq_along(keys)) keys[[i]] <- if (hit[i]) {{
        \\        x <- rel(vals[[i]])
        \\        if (named(x)) stop(rdx, ": ", names(keys)[i], " still names R_HOME")
        \\        .Internal(lazyLoadDBinsertValue(x, out, FALSE, idx$compressed, function(e) attr(e, "ref")))
        \\    }} else {{
        \\        k <- keys[[i]]
        \\        at <- file.size(out)
        \\        con <- file(out, "ab"); writeBin(old[k[1L] + seq_len(k[2L])], con); close(con)
        \\        c(as.integer(at), k[2L])
        \\    }}
        \\    nv <- length(idx$variables)
        \\    saveRDS(list(variables = keys[seq_len(nv)], references = keys[nv + seq_along(idx$references)], compressed = idx$compressed), paste0(rdx, ".new"))
        \\    done <- c(done, rdx, rdb)
        \\}}
        \\stopifnot(file.rename(paste0(done, ".new"), done))
    , .{ rhome, lib }));

    // The stamp: the tree as the bootstrap left it, and its time. Then
    // what the gate digests, for check and stamp alike: the steps' digest
    // (a key, as text); the staged library payload and bootgate itself
    // (paths, which bootgate hashes by their contents, not their zig
    // cache paths: zig's cache can put the same bytes in another o/<hash>,
    // b15-release F69); and the trees the bootstrap reads and writes, each
    // file by its bytes (dirs): R_HOME, the launchers in <prefix>/bin, R's
    // sources.
    const stamp_run = b.addRunArtifact(gate_exe);
    stamp_run.setName("bootstrap stamp");
    stamp_run.has_side_effects = true;
    stamp_run.step.dependOn(boot.last);
    stamp_run.addArgs(&.{ "stamp", stamp });
    stamp_run.addFileArg(decision);
    boot.last = &stamp_run.step;
    const key = boot.keyDigest();
    if (boot.list) |l| try std.Io.Dir.cwd().writeFile(io, .{ .sub_path = b.fmt("{s}.key.list", .{stamp}), .data = l.items });
    for ([_]*std.Build.Step.Run{ check, stamp_run }) |run| {
        run.addArgs(&.{ key, "--" });
        run.addDirectoryArg(libstage_dir);
        // bootgate itself, by its contents: its file ops (fsops.zig) are
        // bootstrap steps, so a change to one runs the bootstrap again
        run.addArtifactArg(gate_exe);
        run.addArgs(&.{ "--", rhome, b.fmt("{s}/bin", .{ctx.prefix}), ctx.src_abs });
    }

    // sanity: the built product answers from its own launchers. Windows has
    // no top-level {prefix}/bin/Rscript convenience copy (F6.0: no unix-style
    // bin/ front-end layer at all) — verify against the real installed
    // Rscript.exe directly instead.
    {
        const rscript_path = switch (ctx.os) {
            .windows => b.fmt("{s}/{s}/Rscript.exe", .{ rhome, ctx.archSub("bin") }),
            else => b.fmt("{s}/bin/Rscript", .{ctx.prefix}),
        };
        const run = boot.always("verify Rscript", &.{
            rscript_path,
            "-e",
            "set.seed(1); m <- matrix(rnorm(64), 8); s <- svd(m); stopifnot(max(abs(s$u %*% diag(s$d) %*% t(s$v) - m)) < 1e-9); cat('zig-built R OK:', R.version.string, '\\n')",
        });
        run.setEnvironmentVariable("TZ", "UTC");
        if (ctx.buildLdPath()) |p| run.setEnvironmentVariable("R_LD_LIBRARY_PATH", p);
    }

    // Then the env's libraries the tree's binaries need, copied into it.
    if (vendor) |v| {
        v.copy.step.dependOn(boot.last);
        boot.last = &v.copy.step;
    }
    if (condaOmpStep(ctx)) |r| {
        r.step.dependOn(boot.last);
        boot.last = &r.step;
    }

    return boot.last;
}

/// The tree runs on its own and is the tree that ships (F1.3, F1.7): the
/// env's shared libraries R's binaries need go into it, <prefix>/lib on
/// unix (R's rpaths are relative, relRPaths), R_HOME/bin/x64 on Windows.
/// zigbuild/tools/vendor.zig (b15-rzig RV7, which replaced
/// scripts/vendor-libs.sh): `remove` takes out what an earlier build
/// copied, before the bootstrap runs R from the tree; `copy` copies what
/// the tree's binaries need now, after it. linux strips the copies' debug
/// info with the env's binutils strip (by its path: zig 0.17.1's objcopy
/// has no --strip-debug for them); macOS points a copy's env-absolute
/// library names at @loader_path with /usr/bin/install_name_tool and
/// signs it again with /usr/bin/codesign (the stated macOS exception, as
/// xcrun; b15 D3 a); Windows copies libomp.dll where packages get OpenMP
/// (the variant table's openmp_pkgs). linux then gives the copies only
/// R's internet module needs (libcurl, OpenSSL and the rest of its own
/// closure), and libfontconfig, private sonames (libcurl.rz.4), so that
/// packages linked to the system's libraries of those names never bind
/// the tree's copies, which carry the build env's paths, nor R's module
/// the system's (b15-release F77, F80, R-D62, R-D63). Null for the conda
/// build, whose prefix is the env: its packages provide the libraries
/// (aarch64 Windows' libomp.dll aside: condaOmpStep).
fn vendorSteps(ctx: *Ctx) ?struct { remove: *std.Build.Step.Run, copy: *std.Build.Step.Run } {
    if (ctx.prefix_is_env) return null;
    const b = ctx.b;
    const exe = vendorExe(ctx);
    const remove = b.addRunArtifact(exe);
    remove.setName("unvendor: the env libraries an earlier build copied");
    remove.addArgs(&.{ "remove", ctx.prefix, ctx.conda });
    remove.has_side_effects = true;
    const copy = b.addRunArtifact(exe);
    copy.setName("vendor: the env libraries the tree needs");
    copy.addArgs(&.{ "copy", ctx.prefix, ctx.conda });
    if (ctx.os == .linux) copy.addArgs(&.{ "--strip", b.fmt("{s}/bin/strip", .{ctx.conda}) });
    if (ctx.os == .windows and ctx.feat.openmp_pkgs) copy.addArg("--omp");
    // aarch64 Windows: R_HOME/bin, no sub-architecture (ctx.r_arch)
    if (ctx.os == .windows and ctx.r_arch.len == 0) for ([_]*std.Build.Step.Run{ remove, copy }) |r| r.addArgs(&.{ "--r-arch", "none" });
    copy.has_side_effects = true;
    return .{ .remove = remove, .copy = copy };
}

fn vendorExe(ctx: *Ctx) *std.Build.Step.Compile {
    const b = ctx.b;
    return b.addExecutable(.{ .name = "vendor", .root_module = b.createModule(.{
        .root_source_file = b.path("zigbuild/tools/vendor.zig"),
        .target = b.graph.host,
        .optimize = .ReleaseSafe,
    }) });
}

/// The conda build on aarch64 Windows (W19-OMP b): libomp.dll copied
/// from Library/bin into R_HOME/bin, beside R.dll, which imports it where
/// R has OpenMP. CRAN's bin/R.exe adds nothing to PATH, so without the
/// copy R does not start from an env that is not activated (0xC0000135),
/// which works today through Rfe; the standalone tree has the copy from
/// vendorSteps. win-64 keeps Rfe, which puts Library/bin on PATH. The
/// file is then the package's (rattler-build packs new files in the
/// prefix). Null elsewhere.
fn condaOmpStep(ctx: *Ctx) ?*std.Build.Step.Run {
    if (!ctx.prefix_is_env or ctx.os != .windows or ctx.r_arch.len != 0 or !ctx.openmp) return null;
    const run = ctx.b.addRunArtifact(vendorExe(ctx));
    run.setName("vendor omp: libomp.dll into R_HOME/bin (aarch64 Windows conda build)");
    run.addArgs(&.{ "omp", ctx.prefix, ctx.conda, "--os", "windows", "--r-arch", "none" });
    run.has_side_effects = true;
    return run;
}

fn joinSpace(b: *std.Build, items: []const []const u8) []const u8 {
    return std.mem.join(b.allocator, " ", items) catch @panic("OOM");
}

fn listFiles(ctx: *const Ctx, io: std.Io, rel: []const u8, suffix: []const u8) ![]const []const u8 {
    const b = ctx.b;
    var names = std.ArrayList([]const u8).empty;
    var dir = try std.Io.Dir.cwd().openDir(io, b.fmt("{s}/{s}", .{ ctx.src_abs, rel }), .{ .iterate = true });
    defer dir.close(io);
    var it = dir.iterate();
    while (try it.next(io)) |ent| {
        if (ent.kind != .file) continue;
        if (!std.mem.endsWith(u8, ent.name, suffix)) continue;
        try names.append(b.allocator, try b.allocator.dupe(u8, ent.name));
    }
    std.mem.sort([]const u8, names.items, {}, strLessThan);
    return names.items;
}

/// The build root, absolute, with `/` (zig 0.17: b.root is a Cache.Path,
/// and b.pathFromRoot is gone).
fn buildRoot(b: *std.Build, io: std.Io) ![]const u8 {
    const p = b.root.root_dir.path orelse ".";
    const real = std.Io.Dir.cwd().realPathFileAlloc(io, p, b.allocator) catch |err| {
        std.debug.print("error: cannot resolve the build root {s} ({t})\n", .{ p, err });
        return error.BuildRoot;
    };
    return std.mem.replaceOwned(u8, b.allocator, real, "\\", "/");
}

/// `sub` under the build root (b.pathFromRoot before zig 0.17).
fn rootPath(b: *std.Build, sub: []const u8) []const u8 {
    const io = b.graph.io;
    const r = buildRoot(b, io) catch @panic("build root");
    return b.fmt("{s}/{s}", .{ r, sub });
}

/// The running zig's lib dir, absolute (zig 0.17's configure step has no
/// b.graph.zig_lib_directory): `zig env`'s .lib_dir, which conda-forge's
/// zig gives relative to the working directory.
fn zigLibDir(b: *std.Build, io: std.Io) ![]const u8 {
    const out = b.run(&.{ b.graph.zig_exe, "env" });
    const key = ".lib_dir = \"";
    const at = std.mem.indexOf(u8, out, key) orelse {
        std.debug.print("error: `zig env` names no .lib_dir:\n{s}\n", .{out});
        return error.ZigLibDir;
    };
    const rest = out[at + key.len ..];
    const p = rest[0 .. std.mem.indexOfScalar(u8, rest, '"') orelse return error.ZigLibDir];
    const real = std.Io.Dir.cwd().realPathFileAlloc(io, p, b.allocator) catch |err| {
        std.debug.print("error: cannot resolve zig's lib dir {s} ({t})\n", .{ p, err });
        return error.ZigLibDir;
    };
    return std.mem.replaceOwned(u8, b.allocator, real, "\\", "/");
}

/// zig's local cache, absolute: ZIG_LOCAL_CACHE_DIR, which scripts/env.sh
/// always sets (zig 0.17's maker reads it too), else <build root>/.zig-cache.
/// Created if missing.
fn localCacheDir(b: *std.Build, io: std.Io) ![]const u8 {
    const p = b.graph.environ_map.get("ZIG_LOCAL_CACHE_DIR") orelse rootPath(b, ".zig-cache");
    std.Io.Dir.cwd().createDirPath(io, p) catch {};
    const real = std.Io.Dir.cwd().realPathFileAlloc(io, p, b.allocator) catch |err| {
        std.debug.print("error: cannot resolve zig's local cache {s} ({t})\n", .{ p, err });
        return error.LocalCache;
    };
    return std.mem.replaceOwned(u8, b.allocator, real, "\\", "/");
}
