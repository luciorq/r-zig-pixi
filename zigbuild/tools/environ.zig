//! The environment r-zig sets and reads: one list (G14 of wave 18's
//! milestones). Two parts:
//!   - `vars`, the register: every R_ZIG_* name the repository's R side
//!     uses, and the other variables of the user-facing list, each with a
//!     class (`Class`). The README's list of variables is generated from
//!     it (`userList`).
//!   - `entries`, the lines r-zig writes into R's environment files, in
//!     file order, each with the scope it belongs to on each system.
//!
//! Two emitters write the files from the entries:
//!   session  every R process: unix etc/Renviron (R's own lines, then
//!            r-zig's); Windows base's Rprofile block (R code, appended to
//!            R's Rprofile.windows) and etc/Renviron.site (the conda
//!            build with tcltk)
//!   rcmd     R CMD only: Windows etc/Rcmd_environ (R's gnuwin32 file,
//!            then r-zig's lines); unix etc/Rcmd_environ (sh, sourced by
//!            bin/Rcmd after etc/Renviron, patch 0008)
//! build.zig calls both; this file holds no build logic.
//!
//! Two readers take the Renviron-syntax lines: R's (Renviron.c) and, on
//! unix, bin/Rcmd's sh. R's reader expands a nested default only when it
//! is one whole ${...} term, hence the R_ZIG_ value holders (`Default`'s
//! `helper`). A default (`${VAR-default}`) keeps a value set in the
//! environment, as upstream's Renviron does. In Windows' Rcmd_environ a
//! default and its value holder are in double quotes: unquoted, R's
//! reader takes each `\` of the expanded value as an escape, and a
//! user's `C:\x\nm.exe` or PKG_CONFIG_PATH arrived as `C:xnm.exe`
//! (kappa, 2026-11-09); R_ZIG_PKG_CONFIG_LIBDIR's zig-libs cache, from
//! LOCALAPPDATA, arrived as `C:Users...` (PR #99's second full-ci).
//!
//! The check (rzig-test, from the repository's root):
//!   zig test zigbuild/tools/environ.zig
//! fails when an R_ZIG_* name in build.zig, zigbuild/, the wheel's
//! scripts/make-wheel.py or README.md is not in the register; when a
//! file that ships with R (rzig, the BLAS dispatcher, the toolchain, the
//! R patches, ...) uses a build-only name; when an emitted line sets an
//! R_ZIG_* name that is neither a value holder nor a user variable; and
//! when the README's list differs from `userList`. After a change to the
//! register:
//!   zig run zigbuild/tools/environ.zig -- README.md
const std = @import("std");
const mem = std.mem;
const Io = std.Io;
const testing = std.testing;
const targets = @import("rzig/targets.zig");

// ----------------------------------------------------------------------
// the register
// ----------------------------------------------------------------------

pub const Class = enum {
    /// set by the user; in the README's first table
    user,
    /// set by the user to see or skip something; the README's second table
    debug,
    /// set by r-zig's own files or code (a value holder, or a value R
    /// passes to rzig); not a switch for the user
    set,
    /// gone; a reader may still warn when it is set
    removed,
    /// read only while R is built or packaged (build.zig, its tools, the
    /// conda build); no file that ships with R reads it
    build,
    /// a C preprocessor name in R's patches, not an environment variable
    macro,
};

pub const Var = struct {
    name: []const u8,
    class: Class,
    /// user and debug: the README's first cell (the row's names, with a
    /// value form); null for a name shown in another row's cell
    shown: ?[]const u8 = null,
    /// user and debug: the README's second cell; the others: who sets or
    /// reads it
    doc: []const u8,
};

/// Every R_ZIG_* name of build.zig, zigbuild/, scripts/make-wheel.py and
/// README.md, and the README list's other names. Users first, in the
/// README's order, then debugging, then the rest.
pub const vars = [_]Var{
    .{ .name = "R_ZIG_EXTRA_ENV", .class = .user, .shown = "`R_ZIG_EXTRA_ENV=<env root>`", .doc = "one more environment of headers and libraries (and its zig-libs), after R's own" },
    .{ .name = "R_ZIG_TOOLCHAIN_ENV", .class = .user, .shown = "`R_ZIG_TOOLCHAIN_ENV=<env root>`", .doc = "the environment that holds zig and flang (and on linux libstdc++'s headers), when it is not R's own" },
    .{ .name = "R_ZIG_ENV_LIBS", .class = .user, .shown = "`R_ZIG_ENV_LIBS=1`", .doc = "unix: compile as build 15 did, no zig-libs; on linux C++ with gcc's libstdc++, for C++ libraries built with it (the section above)" },
    .{ .name = "R_ZIG_PKG_BUILDER", .class = .user, .shown = "`R_ZIG_PKG_BUILDER`", .doc = "`auto` (unset), `make` or `zig`: who builds a package's compiled code" },
    .{ .name = "R_ZIG_JOBS", .class = .user, .shown = "`R_ZIG_JOBS=<n>`", .doc = "`rzig build`'s parallel jobs" },
    .{ .name = "R_ZIG_ALLOW_DOWNLOADS", .class = .user, .shown = "`R_ZIG_ALLOW_DOWNLOADS=1`", .doc = "let a package download a prebuilt library while it installs (patches 0029 and 0032, and on linux and macOS `R CMD`'s curl; r-zig gives it zig-* instead)" },
    .{ .name = "R_ZIG_LIBS_FETCH", .class = .user, .shown = "`R_ZIG_LIBS_FETCH=0`", .doc = "fetch no zig-* library: a package the map says needs one that neither R's environment nor the cache has stops, naming it (libraries on demand, above)" },
    .{ .name = "R_ZIG_LIBS_CHANNEL", .class = .user, .shown = "`R_ZIG_LIBS_CHANNEL=<url or dir>`", .doc = "where the zig-* packages are fetched from: another channel's url, or a directory with the channel's `<subdir>/<file>` layout (offline, or behind a proxy)" },
    .{ .name = "R_ZIG_NO_PREFLIGHT", .class = .user, .shown = "`R_ZIG_NO_PREFLIGHT=1`", .doc = "skip the install preflight and the zig version check" },
    .{ .name = "R_ZIG_BLAS", .class = .user, .shown = "`R_ZIG_BLAS`", .doc = "the BLAS provider (BLAS section)" },
    .{ .name = "R_ZIG_CA_BUNDLE", .class = .user, .shown = "`R_ZIG_CA_BUNDLE`", .doc = "the CA bundle R's libcurl trusts after the user's (set in `etc/Renviron`)" },
    .{ .name = "R_ZIG_SYSTEM_FONTS", .class = .user, .shown = "`R_ZIG_SYSTEM_FONTS=1`", .doc = "upstream R's font families instead of the bundled Liberation fonts" },
    .{ .name = "R_ZIG_CARGO_LINKER", .class = .user, .shown = "`R_ZIG_CARGO_LINKER`, `R_ZIG_CARGO_CC`, `R_ZIG_CARGO_CXX`, `R_ZIG_CARGO_AR`", .doc = "cargo's and cc-rs's tools, when they are not R's" },
    .{ .name = "R_ZIG_CARGO_CC", .class = .user, .doc = "cc-rs's C compiler (R_ZIG_CARGO_LINKER's row)" },
    .{ .name = "R_ZIG_CARGO_CXX", .class = .user, .doc = "cc-rs's C++ compiler (R_ZIG_CARGO_LINKER's row)" },
    .{ .name = "R_ZIG_CARGO_AR", .class = .user, .doc = "cc-rs's archiver (R_ZIG_CARGO_LINKER's row)" },
    .{ .name = "ZIG_BIN", .class = .user, .shown = "`ZIG_BIN`", .doc = "the zig to run" },
    .{ .name = "R_ZIG_ENV_RPATH", .class = .user, .shown = "`R_ZIG_ENV_RPATH`", .doc = "`0` or `origin`: the rpath into a conda environment (experimental, for `repo/`)" },
    .{ .name = "PKG_CONFIG_LIBDIR", .class = .user, .shown = "`PKG_CONFIG_LIBDIR`", .doc = "your own replaces the list `R CMD` sets (below)" },

    .{ .name = "RZIG_TRACE", .class = .debug, .shown = "`RZIG_TRACE=1`", .doc = "print each command rzig runs, and where each `-l` resolves" },
    .{ .name = "RZIG_KEEP_ROOT", .class = .debug, .shown = "`RZIG_KEEP_ROOT=1`", .doc = "`rzig build` keeps its build root" },
    .{ .name = "RZIG_PRINT_ARGV", .class = .debug, .shown = "`RZIG_PRINT_ARGV=1` (`RZIG_OS`, `RZIG_XCRUN`)", .doc = "print what would run instead of running it (as that OS would)" },
    .{ .name = "RZIG_OS", .class = .debug, .doc = "the OS RZIG_PRINT_ARGV prints for (its row)" },
    .{ .name = "RZIG_XCRUN", .class = .debug, .doc = "the xcrun RZIG_PRINT_ARGV prints (its row)" },
    .{ .name = "R_ZIG_BLAS_VERBOSE", .class = .debug, .shown = "`R_ZIG_BLAS_VERBOSE=1`", .doc = "say which BLAS was loaded" },
    .{ .name = "R_ZIG_MACHO_BINDCHECK", .class = .debug, .shown = "`R_ZIG_MACHO_BINDCHECK=0`", .doc = "macOS: skip the bind check after a link" },

    .{ .name = "R_ZIG_LIBS", .class = .set, .doc = "etc/Rcmd_environ: the zig-libs directory of R's env, for rzig and pkg-config" },
    .{ .name = "R_ZIG_LIBS_CACHE", .class = .set, .doc = "etc/Rcmd_environ: the zig-libs cache rzig fetches zig-* packages into (G36, libs.zig), for pkg-config" },
    .{ .name = "R_ZIG_PACKAGE_PATH", .class = .set, .doc = "rzig to R CMD INSTALL (patch 0009): the zig-libs cache's bin, first on PATH for that package's configure and build" },
    .{ .name = "R_ZIG_CONFIGURE", .class = .set, .doc = "R CMD INSTALL (patch 0009) to rzig: whether a configure script runs" },
    .{ .name = "R_ZIG_C_STD", .class = .set, .doc = "R CMD INSTALL (patch 0009) to rzig: the package's C standard" },
    .{ .name = "R_ZIG_CMAKE_TOOLCHAIN_FILE", .class = .set, .doc = "value holder of CMAKE_TOOLCHAIN_FILE's default" },
    .{ .name = "R_ZIG_CC", .class = .set, .doc = "value holder: R's C compiler for cargo and cc-rs" },
    .{ .name = "R_ZIG_CXX", .class = .set, .doc = "value holder: R's C++ compiler for cc-rs" },
    .{ .name = "R_ZIG_AR", .class = .set, .doc = "value holder: R's archiver for cc-rs" },
    .{ .name = "R_ZIG_ENV_ROOT", .class = .set, .doc = "value holder: R's own environment's root" },
    .{ .name = "R_ZIG_TOOLCHAIN_ROOT", .class = .set, .doc = "value holder: R_ZIG_TOOLCHAIN_ENV, else R_ZIG_ENV_ROOT" },
    .{ .name = "R_ZIG_TOOLS_BIN", .class = .set, .doc = "value holder (unix etc/Renviron): the build tools' usr/bin, PATH's fallback" },
    .{ .name = "R_ZIG_TOOLS_PATH", .class = .set, .doc = "value holder (Windows etc/Rcmd_environ): the build tools' PATH" },
    .{ .name = "R_ZIG_RC", .class = .set, .doc = "value holder of RC's default (Windows)" },
    .{ .name = "R_ZIG_NM", .class = .set, .doc = "value holder of UserNM's default (Windows)" },
    .{ .name = "R_ZIG_PKG_CONFIG_PATH", .class = .set, .doc = "value holder of PKG_CONFIG_PATH's default (Windows)" },
    .{ .name = "R_ZIG_PKG_CONFIG_LIBDIR", .class = .set, .doc = "value holder of PKG_CONFIG_LIBDIR's default (Windows)" },
    .{ .name = "R_ZIG_CONFIG_SITE", .class = .set, .doc = "value holder of CONFIG_SITE's default (Windows)" },
    .{ .name = "R_ZIG_TCL_LIBRARY", .class = .set, .doc = "value holder of TCL_LIBRARY's default (unix tree with tcltk)" },
    .{ .name = "R_ZIG_TCLTK", .class = .set, .doc = "value holder of MY_TCLTK's default (Windows conda build with tcltk)" },
    .{ .name = "R_ZIG_ZIGLANG", .class = .set, .doc = "value holder of ZIG_BIN's default (the wheel's Renviron.site, scripts/make-wheel.py)" },

    .{ .name = "R_ZIG_SYSTEM_LIBS", .class = .removed, .doc = "removed in build 18 (W18-E3 a); rzig warns once per command when it is set" },
    .{ .name = "R_ZIG_TOOLCHAIN_HINT", .class = .removed, .doc = "no longer shown by the install preflight (build 18)" },

    .{ .name = "R_ZIG_BOOTGATE_LIST", .class = .build, .doc = "build.zig and bootgate.zig: list the bootstrap's gated steps" },
    .{ .name = "R_ZIG_ERRTRAP_DIR", .class = .build, .doc = "scripts/env.sh's diagnostic; build.zig keeps it out of step keys" },
    .{ .name = "R_ZIG_CRAN", .class = .build, .doc = "the CRAN snapshot of the dev tasks and the conda build's tests" },
    .{ .name = "R_ZIG_SOURCE_DATE_EPOCH", .class = .build, .doc = "the conda build's SOURCE_DATE_EPOCH (zigbuild/conda/stage.zig)" },
    .{ .name = "R_ZIG_LINKED_RECORDS_DIR", .class = .build, .doc = "where the conda build writes zig-libs' linked records" },
    .{ .name = "R_ZIG_RELEASE", .class = .build, .doc = "release.yaml: publish the archives and wheels" },
    .{ .name = "R_ZIG_REPO_PUBLISH", .class = .build, .doc = "repo.yaml: publish the binary package repository" },

    .{ .name = "R_ZIG_FONTS", .class = .macro, .doc = "patches 0021, 0025: the bundled fonts' code" },
    .{ .name = "R_ZIG_FONTCONFIG", .class = .macro, .doc = "patches 0020, 0021, 0025: the tree's fontconfig configuration" },
    .{ .name = "R_ZIG_GDI", .class = .macro, .doc = "patch 0025: Windows cairo without fontconfig" },
    .{ .name = "R_ZIG_PREFIX", .class = .macro, .doc = "patch 0025: the prefix below R_HOME" },
    .{ .name = "R_ZIG_WINCAIRO_INIT", .class = .macro, .doc = "patch 0025: winCairo's fontconfig start" },
    .{ .name = "R_ZIG_CXX_NAMES", .class = .macro, .doc = "patch 0022: the size of the C++ runtime name list" },
};

pub fn find(name: []const u8) ?*const Var {
    for (&vars) |*v| if (mem.eql(u8, v.name, name)) return v;
    return null;
}

// ----------------------------------------------------------------------
// the lines
// ----------------------------------------------------------------------

pub const Scope = enum { session, rcmd };

/// The scope of an entry on unix (linux, macOS) and on Windows; null:
/// not on that system.
pub const Where = struct {
    unix: ?Scope = null,
    windows: ?Scope = null,
};

const U: Where = .{ .unix = .session };
const UR: Where = .{ .unix = .rcmd };
const W: Where = .{ .windows = .rcmd };
const WS: Where = .{ .windows = .session };
/// unix's every process, Windows' R CMD: unix has no R CMD-only file for
/// these (bin/Rcmd sources etc/Renviron too), Windows sessions do not
/// read Rcmd_environ
const UW: Where = .{ .unix = .session, .windows = .rcmd };

pub const When = enum {
    always,
    /// a target with Rust host triples (all six today)
    rust,
    /// macOS, with Rust host triples
    rust_macos,
    /// a unix tree that ships Tcl (prefix not the env)
    tcl_tree,
    /// the Windows conda build with tcltk (prefix is the env)
    tcl_env,
};

/// NAME=value; `quote`: in double quotes in Windows' Rcmd_environ
pub const Set = struct { name: []const u8, value: []const u8, quote: bool = false };

/// NAME=${NAME-value}, after `helper=value` when there is a helper (then
/// the default is ${helper}); both in double quotes in Windows'
/// Rcmd_environ (the helper expands its terms when R reads it)
pub const Default = struct { name: []const u8, value: []const u8, helper: ?[]const u8 = null };

pub const Form = union(enum) {
    /// a comment line: "## " and the text
    note: []const u8,
    set: Set,
    default: Default,
    /// R's own line of this name (unix etc/Renviron), replaced in place
    r_line: Default,
    /// per Rust host triple of the target: CARGO_TARGET_<T>_LINKER and
    /// cc-rs's CC_<t>, CXX_<t>, AR_<t>
    rust_triples,
    /// sh, as is (unix etc/Rcmd_environ)
    sh: []const u8,
    /// R code, as is (Windows' base Rprofile)
    r: []const u8,
};

pub const Entry = struct { where: Where, when: When = .always, form: Form };

/// The directories of the build tools, first on PATH: unix etc/Renviron
/// (every process), Windows Rcmd_environ (R CMD) and base's Rprofile
/// (sessions), and unix Rcmd_environ's test of etc/Renviron's PATH. The
/// build-tools group's usr/bin (feat-standalone-toolchain B25: sh, make
/// and the rest R's makefiles run; busybox-w32, GNU make, zip and pkgconf
/// on Windows, built with zig, b15 ND-D1 a), the extras group's cmake/bin
/// (feat-extras-group: a package's configure or makefile runs plain
/// `cmake`; a conda env has its own on PATH), then the same usr/bin of the
/// env R_ZIG_TOOLCHAIN_ENV names (its r-zig-build-tools'; unset or empty:
/// R's own env's, R_ZIG_ENV_ROOT; b15 ND-D4 a), so a base-only env whose
/// toolchain is another env's finds that env's make. A missing directory
/// is harmless: a tree without the group keeps the tools already on PATH.
pub const ToolDir = struct { root: enum { r_home, toolchain_env }, sub: []const u8 };
pub const tools_path = [_]ToolDir{
    .{ .root = .r_home, .sub = "bin/toolchain/usr/bin" },
    .{ .root = .r_home, .sub = "bin/toolchain/cmake/bin" },
    .{ .root = .toolchain_env, .sub = "bin/toolchain/usr/bin" },
};

/// R's tools for Rust under R CMD, as named in R_HOME/bin/toolchain
const rust_tools = [_]struct { env: []const u8, unix: []const u8, windows: []const u8 }{
    .{ .env = "CC", .unix = "zig-cc", .windows = "gcc.exe" },
    .{ .env = "CXX", .unix = "zig-cxx", .windows = "g++.exe" },
    .{ .env = "AR", .unix = "zig-ar", .windows = "ar.exe" },
};

/// The entries in file order. Placeholders (`@name@`): triple, the
/// target's zig-libs directory (libs-zig-pixi's <env>/zig-libs/<triple>);
/// tools_path, tools_bin and tools_path_r, `tools_path` written out;
/// rcmd_tools, R CMD's own tools (unix); macos_floor; cc, cxx, ar,
/// `rust_tools`.
pub const entries = [_]Entry{
    // R's own unix lines, replaced: untar() and unzip() use R's internal
    // code (installing a package without compiling runs no tar or unzip),
    // printing goes to a bare `lpr` (phase A4, F1.4). etc/Makeconf's TAR
    // gives package recipes `tar` (build.zig, b15-langs F12).
    .{ .where = U, .form = .{ .r_line = .{ .name = "TAR", .value = "'internal'" } } },
    .{ .where = U, .form = .{ .r_line = .{ .name = "R_UNZIPCMD", .value = "'internal'" } } },
    .{ .where = U, .form = .{ .r_line = .{ .name = "R_PRINTCMD", .value = "'lpr'" } } },

    // zig-libs (libs-zig-pixi DESIGN 7, item 2): libs-zig-pixi's zig-*
    // conda packages (zig-gdal, zig-proj, zig-abseil, ...) install static
    // libraries into <env>/Library/zig-libs/<triple>, R_ZIG_LIBS. On unix
    // Rcmd_environ's sh sets it (below).
    .{ .where = W, .form = .{ .note = "r-zig: libs-zig-pixi's zig-* static libraries (zig-libs), when installed." } },
    .{ .where = W, .form = .{ .set = .{ .name = "R_ZIG_LIBS", .value = "${R_HOME}/../../zig-libs/@triple@" } } },
    // the zig-libs cache rzig fetches into (G36, libs.zig; cache.zig's
    // root on Windows: XDG_CACHE_HOME, else LOCALAPPDATA), for pkgconf
    // below; it may not exist yet when R CMD starts, and pkgconf skips a
    // missing directory.
    .{ .where = W, .form = .{ .note = "r-zig: the zig-libs cache, where rzig fetches the zig-* packages a package needs (libraries on demand)." } },
    .{ .where = W, .form = .{ .set = .{ .name = "R_ZIG_LIBS_CACHE", .value = "${XDG_CACHE_HOME:-${LOCALAPPDATA}}/r-zig/zig-libs/@triple@", .quote = true } } },
    // PATH under Windows' R CMD: R's own installer line, which R's file
    // ships commented out with Rtools' directories (R_RTOOLS45_PATH),
    // with `tools_path` in Rtools' place, unless R_CUSTOM_TOOLS_PATH names
    // others, as R intends: another userland, such as Rtools45's or Git
    // for Windows' usr\bin (r-zig ships no MSYS2 path since build 15, b15
    // ND-D1 e). rcmdfn.c then puts R_HOME/bin$(R_ARCH) before it. One line
    // on every channel: a conda env's r-zig-build-tools, the standalone
    // build-tools archive and the r-zig-build-tools wheel all put the
    // tools in R_HOME/bin/toolchain/usr/bin. R_ZIG_TOOLCHAIN_ROOT's
    // default is R's own env, R_ZIG_ENV_ROOT (R_HOME/../../..):
    // Renviron.c's subterm gives "" for an unset variable without a
    // default, and the entry was then a directory at the root of the
    // current drive (chore-review-consistency B2). Both are quoted, so a
    // Windows path with backslashes in R_ZIG_TOOLCHAIN_ENV keeps them.
    // Last R_HOME/bin/toolchain itself (b16, B16-D57), as Rtools puts its
    // compiler dir on PATH: a package's bundled makefile that runs gcc or
    // ar by name (rhdf5filters' streamvbyte: CC99:=gcc) finds rzig's. Its
    // names (ar, as, dlltool, gcc, g++, nm, objdump, ranlib, strip,
    // windres, rzig, zig-*) shadow nothing: only dlltool is also in
    // usr/bin, which comes first. R_CUSTOM_TOOLS_PATH replaces all four;
    // the default names R_HOME, which would stay unexpanded inside a
    // default, hence R_ZIG_TOOLS_PATH. Until build 14 the MSYS2 tools were
    // the default, and the line also named R's env's own MSYS dir (PHASE7
    // F2 b). The native tools need no such entry: GNU make for Windows
    // starts a recipe's program from its own directory first, and
    // rzig's sh runs its applets itself (busybox's until build 19). Then zig-libs' bin
    // (zig-protobuf's protoc, which protolite calls by name; b14 libs
    // request).
    .{ .where = W, .form = .{ .note = "r-zig: the build tools first on PATH (feat-standalone-toolchain B25): R's" } },
    .{ .where = W, .form = .{ .note = "installer line, with the build-tools group's usr/bin in Rtools' place" } },
    .{ .where = W, .form = .{ .note = "(rzig's sh and applets, GNU make, zip, pkgconf), then the extras group's cmake," } },
    .{ .where = W, .form = .{ .note = "then the build tools of the env R_ZIG_TOOLCHAIN_ENV names (unset or empty:" } },
    .{ .where = W, .form = .{ .note = "R's own env's, R_ZIG_ENV_ROOT); R_CUSTOM_TOOLS_PATH replaces the three (an" } },
    .{ .where = W, .form = .{ .note = "MSYS2 userland)." } },
    .{ .where = W, .form = .{ .note = "Then zig-libs' bin (zig-protobuf's protoc, which protolite calls by name;" } },
    .{ .where = W, .form = .{ .note = "b14 libs request)." } },
    .{ .where = W, .form = .{ .set = .{ .name = "R_ZIG_ENV_ROOT", .value = "${R_HOME}/../../.." } } },
    .{ .where = W, .form = .{ .set = .{ .name = "R_ZIG_TOOLCHAIN_ROOT", .value = "${R_ZIG_TOOLCHAIN_ENV:-${R_ZIG_ENV_ROOT}}", .quote = true } } },
    .{ .where = W, .form = .{ .note = "Last bin/toolchain itself (gcc, g++, ar, ...), as Rtools' compiler dir: a" } },
    .{ .where = W, .form = .{ .note = "package's own makefile that runs gcc or ar by name finds them (b16, B16-D57)." } },
    .{ .where = W, .form = .{ .set = .{ .name = "R_ZIG_TOOLS_PATH", .value = "@tools_path@;${R_HOME}/bin/toolchain", .quote = true } } },
    .{ .where = W, .form = .{ .set = .{ .name = "PATH", .value = "${R_CUSTOM_TOOLS_PATH:-${R_ZIG_TOOLS_PATH}};${R_ZIG_LIBS}/bin;${PATH}/", .quote = true } } },
    // BB_OVERRIDE_APPLETS (build 20: rzig's sh has no ar applet and
    // ignores it; kept for a tree that still runs busybox's sh): busybox's sh runs an applet before a program of
    // the same name on PATH, and its ar applet knows x, p, t and r only,
    // so a makefile line through sh (`cd d && ar rcs x.a x.o`) failed on
    // `rcs` with bin/toolchain on PATH too. busybox-w32 reads the variable
    // as names before a ';' always overridden and names after it
    // overridden when a program of that name is on PATH (libbb/
    // appletlib.c, prefer_applet): ";ar" yields to bin/toolchain's ar.exe
    // and keeps the applet where PATH has no ar (R_CUSTOM_TOOLS_PATH
    // without it). ar is the only applet name among bin/toolchain's (b16,
    // B16-D57b). A value in the environment is kept, ";ar" appended (an
    // unset one expands to ""); a nested R CMD appends it again, which
    // changes nothing. Only "-" and "+" alone lose their meaning.
    .{ .where = W, .form = .{ .note = "r-zig: busybox's sh runs its own ar applet (x, p, t, r only) before an ar.exe" } },
    .{ .where = W, .form = .{ .note = "on PATH; after the ';' an applet yields to a program of its name on PATH" } },
    .{ .where = W, .form = .{ .note = "(bin/toolchain's ar.exe), else stays. A value set in the environment is kept" } },
    .{ .where = W, .form = .{ .note = "(b16, B16-D57b)." } },
    .{ .where = W, .form = .{ .set = .{ .name = "BB_OVERRIDE_APPLETS", .value = "${BB_OVERRIDE_APPLETS};ar", .quote = true } } },
    // CMAKE_GENERATOR: CMake builds of a package's bundled library
    // (RcppParallel's TBB, Rhdf5lib's HDF5 through biocmake) pass no -G,
    // and conda-forge's cmake then picks NMake Makefiles ("make: invalid
    // option -- ?"). Unix Makefiles are makefiles for make and sh, with
    // C:/ paths, which GNU make for Windows reads (b14-l4 D4, F17); MSYS
    // Makefiles, the default until build 14, write /C/ paths for MSYS2's
    // make. Tested with values in the environment in stress round 1 on
    // kappa (feat-stress-suite stress/results/2026-10-08.md, T3), as
    // CONFIG_SHELL and RC.
    .{ .where = W, .form = .{ .note = "r-zig: CMake for packages that build a bundled library with it: makefiles for" } },
    .{ .where = W, .form = .{ .note = "the build tools' make and sh (an MSYS2 userland wants MSYS Makefiles)." } },
    .{ .where = W, .form = .{ .default = .{ .name = "CMAKE_GENERATOR", .value = "Unix Makefiles" } } },
    // CONFIG_SHELL: sh, the build tools' (rzig's; busybox's until build 19), for autoconf
    // configure scripts that look for a better shell (b14-l4 D5).
    .{ .where = W, .form = .{ .note = "r-zig: the build tools' sh for autoconf scripts that look for a better shell." } },
    .{ .where = W, .form = .{ .default = .{ .name = "CONFIG_SHELL", .value = "sh" } } },
    // RC: CMake compiles a .rc file (TBB's) with RC, else a windres on
    // PATH, where there is none; R's is rzig's windres.exe beside gcc.exe
    // (binutils.zig: zig rc, which preprocesses itself).
    .{ .where = W, .form = .{ .default = .{ .name = "RC", .helper = "R_ZIG_RC", .value = "${R_HOME}/bin/toolchain/windres.exe" } } },
    // UserNM: R CMD check reads compiled objects' symbol tables with
    // UserNM, else an nm on PATH (tools' sotools.R), and PATH has none;
    // rzig's nm.exe (feat-standalone-toolchain PHASE7 open point H a).
    .{ .where = W, .form = .{ .note = "r-zig: R CMD check reads objects' symbols with UserNM, else nm on PATH." } },
    .{ .where = W, .form = .{ .default = .{ .name = "UserNM", .helper = "R_ZIG_NM", .value = "${R_HOME}/bin/toolchain/nm.exe" } } },
    // PKG_CONFIG_PATH: the build-tools group's pkg-config is pkgconf,
    // built from source (zigbuild/toolchain/pkgconf.zig), whose own search
    // path is beside it (usr/lib/pkgconfig, empty). zig-libs' lib/pkgconfig
    // leads whatever the environment set (stress.R sets one), so a
    // package's pkg-config finds the zig-built gdal.pc before conda-forge's
    // MSVC one; rzig's environment.zig puts its include/ and lib/ first
    // too. The default is R's env's Library/lib/pkgconfig and
    // Library/share/pkgconfig (R_HOME/../..): conda-forge's pkg-config is
    // no longer a dependency (AMENDMENTS Am2, Am3 b). In the standalone
    // tree it names <top>/Library/lib/pkgconfig, which does not exist.
    .{ .where = W, .form = .{ .note = "r-zig: pkgconf's search path: zig-libs' .pc files first, always; then the" } },
    .{ .where = W, .form = .{ .note = "one set in the environment, else R's env's .pc files." } },
    .{ .where = W, .form = .{ .set = .{ .name = "R_ZIG_PKG_CONFIG_PATH", .value = "${R_HOME}/../../lib/pkgconfig;${R_HOME}/../../share/pkgconfig" } } },
    .{ .where = W, .form = .{ .set = .{ .name = "PKG_CONFIG_PATH", .value = "${R_ZIG_LIBS}/lib/pkgconfig;${R_ZIG_LIBS_CACHE}/lib/pkgconfig;${PKG_CONFIG_PATH-${R_ZIG_PKG_CONFIG_PATH}}", .quote = true } } },
    // PKG_CONFIG_LIBDIR, searched after PKG_CONFIG_PATH: s2's Makevars.win
    // runs pkg-config with PKG_CONFIG_PATH set to its own tools/pkgconfig,
    // whose absl_s2.pc then finds zig-abseil's absl_*.pc there.
    .{ .where = W, .form = .{ .note = "r-zig: pkgconf's default path, unless set: zig-libs', then R's env's (what a" } },
    .{ .where = W, .form = .{ .note = "package that sets PKG_CONFIG_PATH itself still finds: s2's Makevars.win)." } },
    .{ .where = W, .form = .{ .default = .{ .name = "PKG_CONFIG_LIBDIR", .helper = "R_ZIG_PKG_CONFIG_LIBDIR", .value = "${R_ZIG_LIBS}/lib/pkgconfig;${R_ZIG_LIBS_CACHE}/lib/pkgconfig;${R_ZIG_PKG_CONFIG_PATH}" } } },
    // R_TOOLS_SOFT: Makeconf.win has `R_TOOLS_SOFT ?= $(LOCAL_SOFT)`
    // (empty), so the environment's value wins, and sf, terra and
    // gdalraster copy $(R_TOOLS_SOFT)/share/gdal and share/proj, which
    // zig-gdal and zig-proj ship. Without zig-* packages the directory
    // does not exist: pkgconf skips a missing directory, and R_TOOLS_SOFT
    // was empty before. A package whose zig-* libraries come from the
    // zig-libs cache gets the cache instead, for its build only, while
    // the value is still this default (rzig's libs.toolsSoft, patch 0009).
    .{ .where = W, .form = .{ .note = "r-zig: Makeconf's R_TOOLS_SOFT (?= LOCAL_SOFT), unless set: zig-libs" } },
    .{ .where = W, .form = .{ .note = "(sf, terra and gdalraster copy its share/gdal and share/proj)." } },
    .{ .where = W, .form = .{ .default = .{ .name = "R_TOOLS_SOFT", .value = "${R_ZIG_LIBS}" } } },
    // LOCAL_SOFT, as on CRAN, where it names the library tree (Rtools45's
    // x86_64-w64-mingw32.static.posix) and packages read it: jpeg
    // 0.1-11's configure.win asks `make -f Makeconf print VAR=LOCAL_SOFT`
    // and fails on the empty value (r-zig build 12, win-64). Makeconf.win
    // turns it into LOCAL_CPPFLAGS=-I"$(LOCAL_SOFT)/include" and
    // LOCAL_LIBS=-L"$(LOCAL_SOFT)/lib": rzig turns an -I under zig-libs
    // into -idirafter and drops LOCAL_LIBS' missing lib/x64
    // (windows.demoteZigLibs), and none of the published zig-* packages'
    // headers has a name of zig's MinGW or libc++ headers (b13-fixes F7).
    // A nested R CMD prepends the directory once more, which only repeats
    // a search.
    .{ .where = W, .form = .{ .note = "r-zig: Makeconf's LOCAL_SOFT (?= empty), unless set: zig-libs, CRAN's meaning" } },
    .{ .where = W, .form = .{ .note = "(the library tree; jpeg's configure.win reads it). rzig turns its -I into" } },
    .{ .where = W, .form = .{ .note = "-idirafter, so its headers never shadow zig's MinGW and libc++ ones." } },
    .{ .where = W, .form = .{ .default = .{ .name = "LOCAL_SOFT", .value = "${R_ZIG_LIBS}" } } },
    // CMAKE_TOOLCHAIN_FILE: etc/r-zig.cmake (build.zig cmakeToolchain):
    // CMake searches R's env (<env>/Library on Windows) and
    // R_ZIG_EXTRA_ENV's first. The extras group's cmake does not search
    // them by itself (chore-release-11 finding 28: Rhdf5lib found no
    // OpenSSL). Unix: R reads etc/Renviron at startup and R CMD sources
    // it, so package builds get it either way; the conda build too.
    .{ .where = W, .form = .{ .note = "r-zig: CMake's default toolchain file: it searches R's env and R_ZIG_EXTRA_ENV's first." } },
    .{ .where = U, .form = .{ .note = "r-zig: CMake searches R's environment and R_ZIG_EXTRA_ENV's first (macOS: not Homebrew's, Fink's or MacPorts')." } },
    .{ .where = UW, .form = .{ .default = .{ .name = "CMAKE_TOOLCHAIN_FILE", .helper = "R_ZIG_CMAKE_TOOLCHAIN_FILE", .value = "${R_HOME}/etc/r-zig.cmake" } } },
    // CONFIG_SITE: autoconf's site file (build.zig configSite; b17, ND-8),
    // unless one is set. PATH_SEPARATOR: the Windows one, which autoconf
    // would otherwise take as ':'.
    .{ .where = W, .form = .{ .note = "r-zig: autoconf's site file, unless one is set: the build type, .exe programs," } },
    .{ .where = W, .form = .{ .note = "lld as a GNU ld and the toolchain's ar (etc/config.site; b17, ND-8). And the" } },
    .{ .where = W, .form = .{ .note = "Windows PATH separator autoconf would otherwise take as ':'." } },
    .{ .where = W, .form = .{ .default = .{ .name = "CONFIG_SITE", .helper = "R_ZIG_CONFIG_SITE", .value = "${R_HOME}/etc/config.site" } } },
    .{ .where = W, .form = .{ .default = .{ .name = "PATH_SEPARATOR", .value = ";" } } },

    // Rust under R CMD (b15-langs, decisions Q1 A, Q2 A, Q3 A; first form
    // b15-stress ST4): rzig cargo is the linker for R's platform
    // (CARGO_TARGET_<TRIPLE>_LINKER: build scripts, proc-macros, a cdylib)
    // and R's tools are cc-rs's C and C++ compilers and archiver
    // (CC_<triple>, CXX_<triple>, AR_<triple>, which cc-rs reads before
    // CC, CXX and AR), so every link and every C and C++ compile of a
    // package's cargo build is R's; rzig's rust.zig takes rustc's and
    // cc-rs's words. Per Rust host triple of the target record's `rust`:
    //   CARGO_TARGET_<T>_LINKER=${R_ZIG_CARGO_LINKER-${R_ZIG_CC}}
    //   CC_<t>=${R_ZIG_CARGO_CC-${R_ZIG_CC}}, CXX_<t>, AR_<t> likewise
    // Unconditional: R's reader assigns every line (Renviron.c's setenv
    // with overwrite), so a CARGO_TARGET_<T>_LINKER that conda-forge
    // rust's activation set (x86_64-conda-linux-gnu-cc) or a user set
    // before R started is replaced (R1, F1). The opt-out is
    // R_ZIG_CARGO_LINKER, R_ZIG_CARGO_CC, R_ZIG_CARGO_CXX and
    // R_ZIG_CARGO_AR, each naming the tool to use instead, one tool at a
    // time (F8): unset, R's tool; set to a command, that command. Never
    // empty, on any OS: unix's bin/Rcmd sources etc/Renviron with sh first
    // (patch 0008), which exports the variable empty, and R's reader then
    // skips the line, so cargo or cc-rs gets an empty name under R CMD:
    // cargo passes rustc `-C linker=` with no name and every link stops
    // ("couldn't extract file stem from specified linker"), and cc-rs
    // takes an empty name as unset and runs its own default (cc, c++, ar);
    // Windows' Rcmd_environ line is quoted, so R's reader writes `""`, and
    // Rcmd's putenv with an empty value removes the variable (R 4.6.1
    // src/main/Renviron.c's Putenv, under RENVIRON_WIN32_STANDALONE;
    // src/gnuwin32/fixed/h/config.h's HAVE_PUTENV_UNSET2), so cargo or
    // cc-rs falls back to its own default, not to the value set before R
    // CMD started. R's reader has no conditional, so no 0/1 switch can
    // choose between R's value and the environment's: a user who wants
    // conda's linker names it (R_ZIG_CARGO_LINKER=$CARGO_TARGET_..._LINKER
    // before R starts). cc-rs reads <TOOL>_<triple> before <TOOL>_<triple
    // with _ for ->; only the second is set: GNU make (4.4.1, R CMD
    // INSTALL's) does not pass a variable whose name has a `-` to its
    // recipes, and bin/Rcmd's sh takes such a line of etc/Renviron for a
    // command ("not found" on every R CMD; F9). Windows' line reaches R
    // CMD only, so a cargo an R session starts on Windows (rextendr's
    // rust_source()) keeps cargo's own linker (b15-langs F23): under
    // rustup's gnu host rust-mingw's gcc, whose images import msvcrt.dll,
    // not R's UCRT (F18). etc/x64/Makevars.site's CARGO_LINKER takes
    // R_ZIG_CARGO_LINKER too (build.zig installWindowsCompilerContract).
    .{ .where = UW, .when = .rust, .form = .{ .note = "r-zig: Rust. cargo links build scripts, proc-macros and cdylibs with R's C compiler, and cc-rs compiles a crate's C and C++ with R's compilers and archiver; R_ZIG_CARGO_LINKER, R_ZIG_CARGO_CC, R_ZIG_CARGO_CXX and R_ZIG_CARGO_AR name other tools (unset: R's; not empty)." } },
    .{ .where = UW, .when = .rust, .form = .{ .set = .{ .name = "R_ZIG_CC", .value = "${R_HOME}/bin/toolchain/@cc@" } } },
    .{ .where = UW, .when = .rust, .form = .{ .set = .{ .name = "R_ZIG_CXX", .value = "${R_HOME}/bin/toolchain/@cxx@" } } },
    .{ .where = UW, .when = .rust, .form = .{ .set = .{ .name = "R_ZIG_AR", .value = "${R_HOME}/bin/toolchain/@ar@" } } },
    .{ .where = UW, .when = .rust, .form = .rust_triples },
    // macOS: R's floor (floors.macos), which rzig's -target says for every
    // object it makes already; rustc builds its own objects for it, cc-rs
    // passes the same -mmacosx-version-min (its default is 11.0 on arm64,
    // 10.7 on x86_64), and CMake takes it as its deployment target (F6).
    .{ .where = U, .when = .rust_macos, .form = .{ .note = "r-zig: R's macOS floor for rustc's objects, cc-rs's flags and CMake's deployment target." } },
    .{ .where = U, .when = .rust_macos, .form = .{ .set = .{ .name = "MACOSX_DEPLOYMENT_TARGET", .value = "@macos_floor@" } } },

    // TLS trust (build.zig installEnvRuntime): etc/Renviron, not
    // Renviron.site: `R --vanilla` implies --no-environ, which skips
    // Renviron.site but still reads this file. R_ZIG_CA_BUNDLE, not
    // CURL_CA_BUNDLE: Renviron exports to every program R starts, and curl
    // or Python's requests would drop their own trust for this frozen
    // copy. The file is outside R_HOME (<prefix>/lib/R), in conda's place
    // under <prefix> (B27 a). Every unix build, the conda one too (b16 T9
    // H a, B16-D50): R's own env's bundle (ca-certificates' file in a
    // conda env) before the system's, as zig-openssl's default (libs
    // D187); a missing file falls to the system's, and the system's
    // certificate directory is trusted beside either (patch 0011; w18 D8
    // c). No fontconfig variable: R's cairo module loads the tree's
    // etc/fonts itself (patch 0020), so programs R starts keep their own
    // fontconfig configuration (b15-release F76, R-D63).
    .{ .where = U, .form = .{ .note = "r-zig: R's environment's trust anchors, before the system's bundle; the system's certificate directory too (read by the patched libcurl.c)." } },
    .{ .where = U, .form = .{ .set = .{ .name = "R_ZIG_CA_BUNDLE", .value = "${R_HOME}/../../ssl/cacert.pem" } } },
    // tcltk: Tcl's script library, which installEnvRuntime installs as
    // <prefix>/lib/tcl8.6 (R_HOME is <prefix>/lib/R); the vendored libtcl
    // names only the build env's. A Tcl that R starts gets this too, and
    // skips it when its version differs (init.tcl requires its exact
    // patchlevel, and Tcl moves on to its own).
    .{ .where = U, .when = .tcl_tree, .form = .{ .note = "r-zig: Tcl's script library, shipped in the tree (tcltk)." } },
    .{ .where = U, .when = .tcl_tree, .form = .{ .default = .{ .name = "TCL_LIBRARY", .helper = "R_ZIG_TCL_LIBRARY", .value = "${R_HOME}/../tcl8.6" } } },
    // Every tree, the conda build's too: `tools_path` first on PATH,
    // while MAKE stays R's `make`. R's reader expands the ${...} terms,
    // and bin/Rcmd sources this file with sh and exports PATH (patch
    // 0008), so package builds and system("make") see it. Each nested R
    // prepends it again, harmless. R_ZIG_ENV_ROOT = R_HOME/../.., which
    // repeats the first entry. An unset or empty PATH (env -i) gives the
    // group's usr/bin once more, not an empty last element, which a
    // command search reads as the current directory (SEC-1).
    .{ .where = U, .form = .{ .note = "r-zig: the build-tools group's usr/bin, then the extras group's cmake/bin, then the build tools of the env R_ZIG_TOOLCHAIN_ENV names (unset or empty: R's own env's), first on PATH (feat-standalone-toolchain B25; b15 ND-D4 a); no empty element (SEC-1)." } },
    .{ .where = U, .form = .{ .set = .{ .name = "R_ZIG_ENV_ROOT", .value = "${R_HOME}/../.." } } },
    .{ .where = U, .form = .{ .set = .{ .name = "R_ZIG_TOOLCHAIN_ROOT", .value = "${R_ZIG_TOOLCHAIN_ENV:-${R_ZIG_ENV_ROOT}}" } } },
    .{ .where = U, .form = .{ .set = .{ .name = "R_ZIG_TOOLS_BIN", .value = "@tools_bin@" } } },
    .{ .where = U, .form = .{ .set = .{ .name = "PATH", .value = "@tools_path@:${PATH:-${R_ZIG_TOOLS_BIN}}" } } },

    // unix etc/Rcmd_environ (b16 T9, B16-D49, B16-D56): R CMD's own
    // settings, which bin/Rcmd sources with sh after etc/Renviron (patch
    // 0008), for every R CMD subcommand and so every process an R CMD
    // starts (BATCH, check's example and test runs), as Windows'
    // Rcmd_environ; not plain R sessions (B16-D56, recorded against
    // R-D62). Not etc/Renviron: every R session and every program R starts
    // would get PKG_CONFIG_PATH (R-D62/R-D63), and R's reader cannot test
    // the switch. zig-libs for package builds: R_ZIG_LIBS, their .pc files
    // first on PKG_CONFIG_PATH (rzig puts their include/ and lib/ first,
    // environment.zig item 4) and their bin/ after PATH (it may hold
    // programs such as protoc; never before the build tools). Not with
    // R_ZIG_ENV_LIBS on (rzig's envlibs.zig, the onoff rule), which keeps
    // build 15's builds, its tools included (protolite's configure took
    // zig-libs' protoc 29.5 against conda's libprotobuf 36 headers: w18 M1
    // F3); R_ZIG_LIBS is set either way. Each directory only when it
    // exists (review finding 3): without zig-* packages R CMD's
    // environment is build 15's plus R_ZIG_LIBS, exported always.
    .{ .where = UR, .form = .{ .note = "r-zig: R CMD's settings, sourced by bin/Rcmd after etc/Renviron for every R CMD (as Windows' Rcmd_environ); not plain R sessions." } },
    .{ .where = UR, .form = .{ .note = "zig-* static libraries (zig-libs) first, unless R_ZIG_ENV_LIBS is on (b16 T9, B16-D49)." } },
    // The zig-libs cache (G36, libs.zig): cache.zig's root, the same
    // rule (XDG_CACHE_HOME, else HOME/.cache, else ZIG_GLOBAL_CACHE_DIR;
    // empty is unset), and its lib/pkgconfig right after R's own
    // zig-libs', whether or not it exists yet: rzig fetches into it in
    // the install preflight, after this file was read (pkgconf skips a
    // missing directory).
    .{ .where = UR, .form = .{ .note = "the zig-libs cache, where rzig fetches the zig-* packages a package needs (libraries on demand), right after them." } },
    .{ .where = UR, .form = .{ .sh =
    \\R_ZIG_LIBS="${R_HOME}/../../zig-libs/@triple@"
    \\if test -n "${XDG_CACHE_HOME}"; then _rz_c="${XDG_CACHE_HOME}/r-zig"
    \\elif test -n "${HOME}"; then _rz_c="${HOME}/.cache/r-zig"
    \\elif test -n "${ZIG_GLOBAL_CACHE_DIR}"; then _rz_c="${ZIG_GLOBAL_CACHE_DIR}/r-zig"
    \\else _rz_c=; fi
    \\R_ZIG_LIBS_CACHE="${_rz_c:+${_rz_c}/zig-libs/@triple@}"
    \\_rz_on=
    \\for _rz_v in "${R_ZIG_ENV_LIBS}"; do
    \\  case "${_rz_v}" in 1|[Tt][Rr][Uu][Ee]|[Yy][Ee][Ss]) _rz_on=1 ;; esac
    \\done
    \\if test -z "${_rz_on}"; then
    \\  _rz_x="${R_ZIG_LIBS_CACHE:+${R_ZIG_LIBS_CACHE}/lib/pkgconfig}"
    \\  test -d "${R_ZIG_LIBS}/lib/pkgconfig" && _rz_x="${R_ZIG_LIBS}/lib/pkgconfig${_rz_x:+:${_rz_x}}"
    \\  if test -n "${_rz_x}"; then
    \\    PKG_CONFIG_PATH="${_rz_x}${PKG_CONFIG_PATH:+:${PKG_CONFIG_PATH}}"
    \\    export PKG_CONFIG_PATH
    \\  fi
    \\fi
    \\
    } },
    // R_ZIG_EXTRA_ENV's zig-libs are rzig's -I/-L; their .pc files after
    // R's own (stress.R adds its .pc files for its leg).
    .{ .where = UR, .form = .{ .note = "and R_ZIG_EXTRA_ENV's zig-libs .pc files after R's own, as rzig searches that environment after R's (wave 17)." } },
    .{ .where = UR, .form = .{ .sh =
    \\_rz_x="${R_ZIG_EXTRA_ENV:+${R_ZIG_EXTRA_ENV}/zig-libs/@triple@/lib/pkgconfig}"
    \\if test -z "${_rz_on}" && test -n "${_rz_x}" && test -d "${_rz_x}"; then
    \\  case ":${PKG_CONFIG_PATH}:" in *":${_rz_x}:"*) ;; *) PKG_CONFIG_PATH="${PKG_CONFIG_PATH:+${PKG_CONFIG_PATH}:}${_rz_x}"; export PKG_CONFIG_PATH ;; esac
    \\fi
    \\
    } },
    .{ .where = UR, .form = .{ .note = "the switch on: zlib stays zig-zlib's (D9), so pkg-config finds its zlib.pc first, alone (rzig zlib-pc; D10)." } },
    .{ .where = UR, .form = .{ .sh =
    \\if test -n "${_rz_on}" && test -x "${R_HOME}/bin/toolchain/rzig"; then
    \\  _rz_x=$("${R_HOME}/bin/toolchain/rzig" zlib-pc 2>/dev/null)
    \\  if test -n "${_rz_x}" && test -d "${_rz_x}"; then
    \\    case ":${PKG_CONFIG_PATH}:" in *":${_rz_x}:"*) ;; *) PKG_CONFIG_PATH="${_rz_x}${PKG_CONFIG_PATH:+:${PKG_CONFIG_PATH}}"; export PKG_CONFIG_PATH ;; esac
    \\  fi
    \\fi
    \\
    } },
    // PKG_CONFIG_LIBDIR (w18 M3 a): the .pc directories of zig-libs, R's
    // own prefix (the env R is in, or a standalone tree) and
    // R_ZIG_EXTRA_ENV's, never the host's (a standalone R on a host with
    // pkg-config linked /usr's openblas, a binding no rpath names, M3);
    // under the switch the environments' alone. A user's own
    // PKG_CONFIG_LIBDIR wins: that is how a standalone or wheel R takes a
    // distribution's libraries. pkgconf has no default search path of its
    // own on unix (pkgconf.zig): PKG_CONFIG_PATH and PKG_CONFIG_LIBDIR
    // here are its whole path, so a host's /usr/lib/pkgconfig is searched
    // only when the user's PKG_CONFIG_LIBDIR or PKG_CONFIG_PATH names it.
    .{ .where = UR, .form = .{ .note = "pkg-config's default path: zig-libs' .pc files, R's own prefix's and R_ZIG_EXTRA_ENV's, never the host's (w18 M3 a); the switch on: the environments' alone. A PKG_CONFIG_LIBDIR of the user's own wins (a distribution's libraries for a standalone R)." } },
    .{ .where = UR, .form = .{ .sh =
    \\if test -z "${PKG_CONFIG_LIBDIR+x}"; then
    \\  _rz_x="${R_HOME}/../../lib/pkgconfig:${R_HOME}/../../share/pkgconfig${R_ZIG_EXTRA_ENV:+:${R_ZIG_EXTRA_ENV}/lib/pkgconfig:${R_ZIG_EXTRA_ENV}/share/pkgconfig}"
    \\  test -n "${_rz_on}" || _rz_x="${R_ZIG_LIBS}/lib/pkgconfig${R_ZIG_LIBS_CACHE:+:${R_ZIG_LIBS_CACHE}/lib/pkgconfig}${R_ZIG_EXTRA_ENV:+:${R_ZIG_EXTRA_ENV}/zig-libs/@triple@/lib/pkgconfig}:${_rz_x}"
    \\  PKG_CONFIG_LIBDIR="${_rz_x}"
    \\  export PKG_CONFIG_LIBDIR
    \\fi
    \\
    } },
    // zig-libs' bin after etc/Renviron's `tools_path` (_rz_t: that PATH's
    // head, which this test matches), with the <name>-config shims
    // (B16-D69; build.zig config_shims) right after it, so zig-libs'
    // library wins over a host's <name>-config (macOS's /usr/bin/xml2-config
    // sent xml2 to autobrew's download, build 20); a shim whose module
    // zig-libs lacks runs the next <name>-config on PATH.
    .{ .where = UR, .form = .{ .note = "zig-libs' tools (xz, which GNU tar runs for a .tar.xz; macOS has none; protoc), R's env's then R_ZIG_EXTRA_ENV's, then the <name>-config shims (share/zig-config: libpng, gdal, geos, xml2, freetype from zig-libs' .pc files; a module zig-libs lacks runs the next <name>-config on PATH), each once, after R's own tools (etc/Renviron's) and before the rest of PATH; not under the switch, whose tools are the environments' (w18 M1 F3; as Windows' Rcmd_environ; wave 17, M2 b, D2)." } },
    .{ .where = UR, .form = .{ .sh =
    \\_rz_b=
    \\for _rz_x in "${R_ZIG_LIBS}/bin" "${R_ZIG_EXTRA_ENV:+${R_ZIG_EXTRA_ENV}/zig-libs/@triple@/bin}" "${R_HOME}/share/zig-config"; do
    \\  if test -z "${_rz_on}" && test -n "${_rz_x}" && test -d "${_rz_x}"; then
    \\    case ":${PATH}:${_rz_b}" in *":${_rz_x}:"*) ;; *) _rz_b="${_rz_b}${_rz_x}:" ;; esac
    \\  fi
    \\done
    \\_rz_t="@tools_path@"
    \\if test -n "${_rz_b}"; then
    \\  case "${PATH}" in
    \\    "") PATH="${_rz_b%:}" ;;
    \\    "${_rz_t}") PATH="${_rz_t}:${_rz_b%:}" ;;
    \\    "${_rz_t}:"*) PATH="${_rz_t}:${_rz_b}${PATH#"${_rz_t}:"}" ;;
    \\    *) PATH="${_rz_b}${PATH}" ;;
    \\  esac
    \\  export PATH
    \\fi
    \\
    } },
    // Last, R CMD's own tools (rzig as patch and as curl, ND-D10; pkgconf
    // as pkgconf and pkg-config), then the same directory of the env
    // R_ZIG_TOOLCHAIN_ENV names (a base-only env whose build tools are
    // another env's, as etc/Renviron's usr/bin), first on PATH (wave 18
    // G7, D2 b; wave 19 G12).
    // share/zig-fallback (build.zig fallback_tools) goes after all of
    // PATH: a host's own ar, which and find win, and a tree without the
    // directory (wasm's) keeps its PATH.
    .{ .where = UR, .form = .{ .note = "R CMD's own tools (rzig as patch and as curl, which refuses prebuilt libraries' URLs while a package installs, no-downloads ND-D10; the build-tools group's pkgconf as pkgconf and pkg-config), then those of the env R_ZIG_TOOLCHAIN_ENV names, first on PATH, also in an R CMD that an R CMD starts (etc/Renviron puts R's tools before them again); plain R sessions do not have them (wave 18 G7, decision D2 b; wave 19 G12). Last on PATH, after the host's: R's own ar, ranlib, which and find (share/zig-fallback), for a package that runs one by name where the host has none." } },
    .{ .where = UR, .form = .{ .sh =
    \\_rz_x="${R_HOME}/@rcmd_tools@${R_ZIG_TOOLCHAIN_ENV:+:${R_ZIG_TOOLCHAIN_ENV}/lib/R/@rcmd_tools@}"
    \\case "${PATH}" in "${_rz_x}"|"${_rz_x}:"*) ;; *) PATH="${_rz_x}${PATH:+:${PATH}}"; export PATH ;; esac
    \\_rz_x="${R_HOME}/share/zig-fallback"
    \\if test -d "${_rz_x}"; then
    \\  case ":${PATH}:" in *":${_rz_x}:"*) ;; *) PATH="${PATH}:${_rz_x}"; export PATH ;; esac
    \\fi
    \\unset _rz_on _rz_v _rz_x _rz_b _rz_t _rz_c
    \\export R_ZIG_LIBS R_ZIG_LIBS_CACHE
    \\
    } },

    // Windows sessions (patch 0014 until build 19; feat-standalone-
    // toolchain B25, PHASE7 open point I a, amendment Am4): R's
    // Rprofile.windows, then this block, as base's Rprofile.
    // install.packages() asks Sys.which("make") before it takes its
    // parallel make, and whether it may compile from source;
    // system("sh ...") and Sys.which("pkg-config") ask the session's PATH.
    // R's disabled Rtools block is left as it is. R's own env is spelled
    // without "..": R's command search (run.c's expandcmd, Sys.which)
    // rejects a match in a PATH entry whose ".." segments shorten it by
    // more than ten characters (kappa 2026-10-21).
    .{ .where = WS, .form = .{ .r =
    \\## r-zig: the build-tools group's usr/bin first on PATH in R sessions, as
    \\## etc/Rcmd_environ puts it under R CMD (feat-standalone-toolchain B25,
    \\## PHASE7 open point I): R's installer line above, with
    \\## R_HOME/bin/toolchain/usr/bin in Rtools' place (busybox-w32, GNU make,
    \\## zip and pkgconf, built with zig), then the extras group's cmake/bin,
    \\## then the build tools of the env R_ZIG_TOOLCHAIN_ENV names (unset or
    \\## empty: R's own env's, R_HOME's great-grandparent, spelled without "..",
    \\## which R's own command search rejects; b15 decision ND-D4 a); an empty
    \\## R_CUSTOM_TOOLS_PATH read as unset, as Rcmd_environ's ":-" reads it (a
    \\## set one, such as an MSYS2 userland, replaces all three). A missing
    \\## directory (no build-tools group) is harmless; no empty PATH element (SEC-1).
    \\local({
    \\    path <- Sys.getenv("R_CUSTOM_TOOLS_PATH")
    \\    if (!nzchar(path)) {
    \\        tc <- Sys.getenv("R_ZIG_TOOLCHAIN_ENV")
    \\        if (!nzchar(tc)) tc <- dirname(dirname(dirname(R.home())))
    \\        path <- paste(@tools_path_r@, sep = ";")
    \\    }
    \\    Sys.setenv(PATH = if (nzchar(old <- Sys.getenv("PATH"))) paste0(path, ";", old) else path)
    \\})
    \\
    } },
    // MY_TCLTK (etc/Renviron.site, the conda build with tcltk): tcltk's
    // .onLoad (src/library/tcltk/R/windows/zzz.R) stops with "Tcl/Tk
    // support files were not installed" unless R_HOME/Tcl/bin exists or
    // MY_TCLTK names the directory of the Tcl/Tk DLLs, which in a conda
    // env is the tk package's Library/bin (R_HOME/../../bin). `R
    // --vanilla` skips Renviron.site, so there library(tcltk) needs
    // MY_TCLTK set by hand.
    .{ .where = WS, .when = .tcl_env, .form = .{ .default = .{ .name = "MY_TCLTK", .helper = "R_ZIG_TCLTK", .value = "${R_HOME}/../../bin" } } },
};

// ----------------------------------------------------------------------
// the emitters
// ----------------------------------------------------------------------

/// What differs between targets and builds.
pub const In = struct {
    t: *const targets.Target,
    /// the target's zig-libs directory name (rzig's target.zigLibs)
    zig_libs: []const u8,
    /// R CMD's own tools below R_HOME (unix)
    rcmd_tools: []const u8,
    macos_floor: []const u8,
    tcl_tree: bool = false,
    tcl_env: bool = false,
};

pub const Session = struct {
    /// unix: etc/Renviron; Windows: etc/Renviron.site's lines (empty: no file)
    renviron: []const u8,
    /// Windows: the block after R's Rprofile.windows (base's Rprofile)
    rprofile: []const u8,
};

/// Every R process. `r_own`: R's own etc/Renviron (unix; configure's
/// values substituted), whose lines come first; ignored on Windows.
pub fn session(a: mem.Allocator, in: In, r_own: []const u8) !Session {
    var env: std.ArrayList(u8) = .empty;
    var prof: std.ArrayList(u8) = .empty;
    if (in.t.os != .windows) {
        var lines = mem.splitScalar(u8, mem.trimEnd(u8, r_own, "\n"), '\n');
        while (lines.next()) |line| {
            const repl = for (entries) |e| switch (e.form) {
                .r_line => |d| if (e.where.unix == .session and line.len > d.name.len and
                    mem.startsWith(u8, line, d.name) and line[d.name.len] == '=') break d,
                else => {},
            } else null;
            if (repl) |d| {
                try env.print(a, "{s}=${{{s}-{s}}}", .{ d.name, d.name, d.value });
            } else try env.appendSlice(a, line);
            try env.append(a, '\n');
        }
    }
    for (entries) |e| {
        if (!applies(e, in, .session) or e.form == .r_line) continue;
        if (e.form == .r) {
            try prof.append(a, '\n');
            try prof.appendSlice(a, try subst(a, in, e.form.r));
        } else try emitLine(a, &env, in, .session, e, "\n");
    }
    return .{ .renviron = env.items, .rprofile = prof.items };
}

/// R CMD only. `r_own`: R's gnuwin32 etc/Rcmd_environ (Windows), whose
/// lines come first and whose line ends r-zig's follow; "" on unix.
pub fn rcmd(a: mem.Allocator, in: In, r_own: []const u8) ![]u8 {
    var out: std.ArrayList(u8) = .empty;
    try out.appendSlice(a, r_own);
    const eol = if (mem.indexOf(u8, r_own, "\r\n") != null) "\r\n" else "\n";
    for (entries) |e| if (applies(e, in, .rcmd)) try emitLine(a, &out, in, .rcmd, e, eol);
    return out.items;
}

fn applies(e: Entry, in: In, scope: Scope) bool {
    const s = if (in.t.os == .windows) e.where.windows else e.where.unix;
    if (s != scope) return false;
    return switch (e.when) {
        .always => true,
        .rust => in.t.rust.len > 0,
        .rust_macos => in.t.rust.len > 0 and in.t.os == .macos,
        .tcl_tree => in.tcl_tree,
        .tcl_env => in.tcl_env,
    };
}

fn emitLine(a: mem.Allocator, out: *std.ArrayList(u8), in: In, scope: Scope, e: Entry, eol: []const u8) !void {
    const win = in.t.os == .windows;
    // Windows' Rcmd_environ quotes its defaults (the module comment)
    const q = if (win and scope == .rcmd) "\"" else "";
    switch (e.form) {
        .note => |n| try out.print(a, "## {s}{s}", .{ n, eol }),
        .set => |s| {
            const sq = if (s.quote) q else "";
            try out.print(a, "{s}={s}{s}{s}{s}", .{ s.name, sq, try subst(a, in, s.value), sq, eol });
        },
        .default => |d| {
            const v = if (d.helper) |h| blk: {
                try out.print(a, "{s}={s}{s}{s}{s}", .{ h, q, try subst(a, in, d.value), q, eol });
                break :blk try std.fmt.allocPrint(a, "${{{s}}}", .{h});
            } else try subst(a, in, d.value);
            try out.print(a, "{s}={s}${{{s}-{s}}}{s}{s}", .{ d.name, q, d.name, v, q, eol });
        },
        .rust_triples => for (in.t.rust) |name| {
            const lower = try a.dupe(u8, name);
            mem.replaceScalar(u8, lower, '-', '_');
            const upper = try std.ascii.allocUpperString(a, lower);
            try out.print(a, "CARGO_TARGET_{s}_LINKER={s}${{R_ZIG_CARGO_LINKER-${{R_ZIG_CC}}}}{s}{s}", .{ upper, q, q, eol });
            for (rust_tools) |tool| {
                try out.print(a, "{s}_{s}={s}${{R_ZIG_CARGO_{s}-${{R_ZIG_{s}}}}}{s}{s}", .{ tool.env, lower, q, tool.env, tool.env, q, eol });
            }
        },
        .sh => |text| try out.appendSlice(a, try subst(a, in, text)),
        .r_line, .r => unreachable,
    }
}

/// `text` with its @name@ placeholders filled in for `in`.
fn subst(a: mem.Allocator, in: In, text: []const u8) ![]const u8 {
    if (mem.indexOfScalar(u8, text, '@') == null) return text;
    const win = in.t.os == .windows;
    var out: std.ArrayList(u8) = .empty;
    var rest = text;
    while (mem.indexOfScalar(u8, rest, '@')) |i| {
        try out.appendSlice(a, rest[0..i]);
        const j = mem.indexOfScalarPos(u8, rest, i + 1, '@') orelse return error.UnclosedPlaceholder;
        const name = rest[i + 1 .. j];
        if (mem.eql(u8, name, "triple")) {
            try out.appendSlice(a, in.zig_libs);
        } else if (mem.eql(u8, name, "tools_path")) {
            for (tools_path, 0..) |d, k| {
                if (k > 0) try out.append(a, if (win) ';' else ':');
                switch (d.root) {
                    .r_home => try out.print(a, "${{R_HOME}}/{s}", .{d.sub}),
                    .toolchain_env => try out.print(a, "${{R_ZIG_TOOLCHAIN_ROOT}}/{s}/{s}", .{ in.t.rhome, d.sub }),
                }
            }
        } else if (mem.eql(u8, name, "tools_bin")) {
            try out.print(a, "${{R_HOME}}/{s}", .{tools_path[0].sub});
        } else if (mem.eql(u8, name, "tools_path_r")) {
            // file.path(R.home(), "bin", ...), one per line; the toolchain
            // env's below `tc`, R's code's name for it
            for (tools_path, 0..) |d, k| {
                if (k > 0) try out.appendSlice(a, ",\n" ++ "                      ");
                try out.appendSlice(a, switch (d.root) {
                    .r_home => "file.path(R.home()",
                    .toolchain_env => "file.path(tc",
                });
                if (d.root == .toolchain_env) {
                    var it = mem.splitScalar(u8, in.t.rhome, '/');
                    while (it.next()) |p| try out.print(a, ", \"{s}\"", .{p});
                }
                var it = mem.splitScalar(u8, d.sub, '/');
                while (it.next()) |p| try out.print(a, ", \"{s}\"", .{p});
                try out.append(a, ')');
            }
        } else if (mem.eql(u8, name, "rcmd_tools")) {
            try out.appendSlice(a, in.rcmd_tools);
        } else if (mem.eql(u8, name, "macos_floor")) {
            try out.appendSlice(a, in.macos_floor);
        } else if (rustTool(name)) |tool| {
            try out.appendSlice(a, if (win) tool.windows else tool.unix);
        } else return error.UnknownPlaceholder;
        rest = rest[j + 1 ..];
    }
    try out.appendSlice(a, rest);
    return out.items;
}

fn rustTool(name: []const u8) ?@TypeOf(rust_tools[0]) {
    for (rust_tools) |tool| {
        var buf: [8]u8 = undefined;
        if (tool.env.len <= buf.len and mem.eql(u8, name, std.ascii.lowerString(buf[0..tool.env.len], tool.env))) return tool;
    }
    return null;
}

// ----------------------------------------------------------------------
// the user-facing list (README.md)
// ----------------------------------------------------------------------

pub const list_begin = "<!-- the list below is zigbuild/tools/environ.zig's register: zig run zigbuild/tools/environ.zig -- README.md -->";
pub const list_end = "<!-- end of environ.zig's list -->";

/// The README's two tables, users' and debugging's, from the register.
pub fn userList(a: mem.Allocator) ![]u8 {
    var out: std.ArrayList(u8) = .empty;
    for ([_]Class{ .user, .debug }) |c| {
        if (c == .debug) try out.appendSlice(a, "\nFor debugging:\n\n");
        try out.appendSlice(a, "| variable | what it does |\n|---|---|\n");
        for (vars) |v| if (v.class == c) if (v.shown) |cell| try out.print(a, "| {s} | {s} |\n", .{ cell, v.doc });
    }
    return out.items;
}

/// `readme` with the text between the list's markers replaced by
/// `userList`; error.NoList without both markers.
pub fn withList(a: mem.Allocator, readme: []const u8) ![]u8 {
    const b = mem.indexOf(u8, readme, list_begin ++ "\n") orelse return error.NoList;
    const head = b + list_begin.len + 1;
    const e = mem.indexOfPos(u8, readme, head, list_end) orelse return error.NoList;
    return mem.concat(a, u8, &.{ readme[0..head], "\n", try userList(a), "\n", readme[e..] });
}

/// `zig run zigbuild/tools/environ.zig -- README.md`: write the list.
pub fn main(init: std.process.Init) !u8 {
    const a = init.arena.allocator();
    const io = init.io;
    const args = try init.minimal.args.toSlice(a);
    if (args.len != 2) {
        std.debug.print("usage: zig run zigbuild/tools/environ.zig -- README.md\n", .{});
        return 2;
    }
    const old = try Io.Dir.cwd().readFileAlloc(io, args[1], a, .limited(4 << 20));
    const new = withList(a, old) catch |err| {
        std.debug.print("error: {s}: {t} (the markers: {s} ... {s})\n", .{ args[1], err, list_begin, list_end });
        return 1;
    };
    if (!mem.eql(u8, old, new)) try Io.Dir.cwd().writeFile(io, .{ .sub_path = args[1], .data = new });
    return 0;
}

// ----------------------------------------------------------------------
// the check
// ----------------------------------------------------------------------

/// The files the check reads, from the repository's root: these, and
/// every text file under `scan_dirs`.
const scan_files = [_][]const u8{ "build.zig", "README.md", "scripts/make-wheel.py" };
const scan_dirs = [_][]const u8{"zigbuild"};
/// Files that ship with R or build what ships (R's patches, rzig, the
/// BLAS dispatcher, the toolchain's and launchers' sources, the vendored
/// libraries): a build-only name there is a mistake.
const shipped = [_][]const u8{
    "zigbuild/patches/",   "zigbuild/tools/rzig/",  "zigbuild/rblas/", "zigbuild/toolchain/",
    "zigbuild/launchers/", "zigbuild/busybox/",     "zigbuild/make/",  "zigbuild/winpath/",
    "zigbuild/zip/",       "scripts/make-wheel.py",
};
const self_path = "zigbuild/tools/environ.zig";

/// Each R_ZIG_* name in `text` (a name ending in `_` is a prefix, as in a
/// format string's `R_ZIG_{s}`).
fn names(a: mem.Allocator, text: []const u8) ![]const []const u8 {
    var out: std.ArrayList([]const u8) = .empty;
    var i: usize = 0;
    while (mem.indexOfPos(u8, text, i, "R_ZIG_")) |s| {
        var e = s + "R_ZIG_".len;
        while (e < text.len and (std.ascii.isUpper(text[e]) or std.ascii.isDigit(text[e]) or text[e] == '_')) e += 1;
        const before_ok = s == 0 or !(std.ascii.isAlphanumeric(text[s - 1]) or text[s - 1] == '_');
        if (before_ok) try out.append(a, text[s..e]);
        i = e;
    }
    return out.items;
}

/// Whether `name` is in the register; a prefix when some name starts with it.
fn known(name: []const u8) ?Class {
    if (mem.endsWith(u8, name, "_")) {
        for (vars) |v| if (mem.startsWith(u8, v.name, name)) return v.class;
        return null;
    }
    return if (find(name)) |v| v.class else null;
}

/// The problems in `text`, the file `path`.
fn checkText(a: mem.Allocator, path: []const u8, text: []const u8, problems: *std.ArrayList([]const u8)) !void {
    const ships = for (shipped) |p| {
        if (mem.startsWith(u8, path, p)) break true;
    } else false;
    for (try names(a, text)) |n| {
        if (known(n) == null)
            try problems.append(a, try std.fmt.allocPrint(a, "{s}: {s} is not in environ.zig's register", .{ path, n }));
    }
    if (!ships) return;
    for (try names(a, try code(a, path, text))) |n| {
        if (known(n) == .build)
            try problems.append(a, try std.fmt.allocPrint(a, "{s}: {s} is a build-only name, in a file that ships with R", .{ path, n }));
    }
}

/// The code of `text`, for the build-only rule: a patch's added lines, a
/// Zig file without its comments (a doc comment may name who else reads
/// a variable), any other file whole.
fn code(a: mem.Allocator, path: []const u8, text: []const u8) ![]const u8 {
    const patch = mem.endsWith(u8, path, ".patch");
    if (!patch and !mem.endsWith(u8, path, ".zig")) return text;
    var out: std.ArrayList(u8) = .empty;
    var lines = mem.splitScalar(u8, text, '\n');
    while (lines.next()) |line| {
        if (patch) {
            if (mem.startsWith(u8, line, "+") and !mem.startsWith(u8, line, "+++")) try out.appendSlice(a, line);
        } else try out.appendSlice(a, line[0 .. mem.indexOf(u8, line, "//") orelse line.len]);
        try out.append(a, '\n');
    }
    return out.items;
}

/// Every problem the check finds in the repository (run from its root).
pub fn check(a: mem.Allocator, io: Io) ![]const []const u8 {
    var problems: std.ArrayList([]const u8) = .empty;
    for (scan_files) |f| try checkText(a, f, try Io.Dir.cwd().readFileAlloc(io, f, a, .limited(16 << 20)), &problems);
    for (scan_dirs) |d| {
        var dir = try Io.Dir.cwd().openDir(io, d, .{ .iterate = true });
        defer dir.close(io);
        var walker = try dir.walk(a);
        defer walker.deinit();
        while (try walker.next(io)) |ent| {
            if (ent.kind != .file) continue;
            const path = try std.fmt.allocPrint(a, "{s}/{s}", .{ d, ent.path });
            mem.replaceScalar(u8, path, '\\', '/');
            if (mem.eql(u8, path, self_path)) continue;
            const text = try dir.readFileAlloc(io, ent.path, a, .limited(64 << 20));
            if (mem.indexOfScalar(u8, text[0..@min(text.len, 8192)], 0) != null) continue;
            try checkText(a, path, text, &problems);
        }
    }
    // the emitted files, for every target, with every condition on
    for (&targets.table) |*t| {
        const in: In = .{ .t = t, .zig_libs = "TRIPLE", .rcmd_tools = "bin/toolchain/rcmd", .macos_floor = "13.0", .tcl_tree = true, .tcl_env = true };
        const s = try session(a, in, "");
        const r = try rcmd(a, in, "");
        for ([_][]const u8{ s.renviron, s.rprofile, r }) |text| {
            try checkText(a, t.subdir, text, &problems);
            try checkSets(a, t.subdir, text, &problems);
        }
    }
    // the README's list
    const readme = try Io.Dir.cwd().readFileAlloc(io, "README.md", a, .limited(16 << 20));
    if (withList(a, readme)) |want| {
        if (!mem.eql(u8, readme, want)) try problems.append(a, "README.md: the list of variables differs from environ.zig's register; run zig run zigbuild/tools/environ.zig -- README.md");
    } else |_| try problems.append(a, "README.md: no list markers (" ++ list_begin ++ ")");
    return problems.items;
}

/// An emitted line that sets an R_ZIG_* name sets a value holder or a
/// user's variable (R_ZIG_CA_BUNDLE), nothing else.
fn checkSets(a: mem.Allocator, what: []const u8, text: []const u8, problems: *std.ArrayList([]const u8)) !void {
    var lines = mem.splitScalar(u8, text, '\n');
    while (lines.next()) |line| {
        if (!mem.startsWith(u8, line, "R_ZIG_")) continue;
        const eq = mem.indexOfScalar(u8, line, '=') orelse continue;
        const c = known(line[0..eq]) orelse continue; // checkText reports it
        if (c != .set and c != .user)
            try problems.append(a, try std.fmt.allocPrint(a, "{s}: an emitted line sets {s}, a {t} name", .{ what, line[0..eq], c }));
    }
}

test "every R_ZIG_* name is in the register, the emitted lines set only value holders, the README's list is the register's" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const found = try check(arena.allocator(), testing.io);
    for (found) |p| std.debug.print("environ: error: {s}\n", .{p});
    try testing.expectEqual(@as(usize, 0), found.len);
}

/// Whether `v`'s name is one of the names (in backquotes, before a `=`)
/// of a README cell of its class.
fn inCell(v: Var) bool {
    for (vars) |w| {
        const cell = w.shown orelse continue;
        if (w.class != v.class) continue;
        var it = mem.splitScalar(u8, cell, '`');
        while (it.next()) |part| {
            const n = part[0 .. mem.indexOfScalar(u8, part, '=') orelse part.len];
            if (mem.eql(u8, n, v.name)) return true;
        }
    }
    return false;
}

test "the register: one entry per name; every user and debug name in a README cell" {
    for (vars, 0..) |v, i| {
        for (vars[i + 1 ..]) |w| try testing.expect(!mem.eql(u8, v.name, w.name));
        if (v.class != .user and v.class != .debug) {
            try testing.expect(v.shown == null);
            continue;
        }
        const in_cell = inCell(v);
        if (!in_cell) std.debug.print("environ: {s} is in no README cell\n", .{v.name});
        try testing.expect(in_cell);
    }
}

test "the emitters: every placeholder known, every scope's text for every target" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    for (&targets.table) |*t| {
        const in: In = .{ .t = t, .zig_libs = "TRIPLE", .rcmd_tools = "bin/toolchain/rcmd", .macos_floor = "13.0", .tcl_tree = true, .tcl_env = true };
        const s = try session(a, in, "TAR=tar\nR_UNZIPCMD=/usr/bin/unzip\nR_PAPERSIZE=a4\n");
        const r = try rcmd(a, in, "");
        try testing.expect(mem.indexOfScalar(u8, s.renviron, '@') == null);
        try testing.expect(mem.indexOfScalar(u8, s.rprofile, '@') == null);
        try testing.expect(mem.indexOfScalar(u8, r, '@') == null);
        if (t.os == .windows) {
            try testing.expect(mem.indexOf(u8, s.renviron, "MY_TCLTK=${MY_TCLTK-${R_ZIG_TCLTK}}\n") != null);
            try testing.expect(mem.indexOf(u8, s.rprofile, "file.path(tc, \"Library\", \"lib\", \"R\", \"bin\", \"toolchain\", \"usr\", \"bin\"), sep = \";\")") != null);
            try testing.expect(mem.indexOf(u8, r, "CMAKE_TOOLCHAIN_FILE=\"${CMAKE_TOOLCHAIN_FILE-${R_ZIG_CMAKE_TOOLCHAIN_FILE}}\"\n") != null);
            // a line that expands more than R_HOME is in double quotes:
            // R's reader takes an unquoted value's `\` as an escape
            var it = mem.splitScalar(u8, r, '\n');
            while (it.next()) |l| {
                if (l.len == 0 or l[0] == '#') continue;
                const eq = mem.indexOfScalar(u8, l, '=') orelse continue;
                const v = l[eq + 1 ..];
                var rest = v;
                var others = false;
                while (mem.indexOf(u8, rest, "${")) |i| {
                    if (!mem.startsWith(u8, rest[i..], "${R_HOME}")) others = true;
                    rest = rest[i + 2 ..];
                }
                if (others and !(v.len >= 2 and v[0] == '"' and v[v.len - 1] == '"')) {
                    std.debug.print("unquoted in Windows' Rcmd_environ: {s}\n", .{l});
                    return error.TestUnexpectedResult;
                }
            }
        } else {
            try testing.expect(mem.startsWith(u8, s.renviron, "TAR=${TAR-'internal'}\nR_UNZIPCMD=${R_UNZIPCMD-'internal'}\nR_PAPERSIZE=a4\n"));
            try testing.expect(mem.indexOf(u8, s.renviron, "PATH=${R_HOME}/bin/toolchain/usr/bin:${R_HOME}/bin/toolchain/cmake/bin:${R_ZIG_TOOLCHAIN_ROOT}/lib/R/bin/toolchain/usr/bin:${PATH:-${R_ZIG_TOOLS_BIN}}\n") != null);
            try testing.expect(mem.indexOf(u8, r, "_rz_t=\"${R_HOME}/bin/toolchain/usr/bin:${R_HOME}/bin/toolchain/cmake/bin:${R_ZIG_TOOLCHAIN_ROOT}/lib/R/bin/toolchain/usr/bin\"\n") != null);
            try testing.expectEqual(t.os == .macos, mem.indexOf(u8, s.renviron, "MACOSX_DEPLOYMENT_TARGET=13.0\n") != null);
        }
    }
}

test "names: whole names, prefixes" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const got = try names(arena.allocator(), "x R_ZIG_LIBS=${R_ZIG_CC} XR_ZIG_NO \"R_ZIG_CARGO_{s}\" R_zig_cxx");
    try testing.expectEqual(@as(usize, 3), got.len);
    try testing.expectEqualStrings("R_ZIG_LIBS", got[0]);
    try testing.expectEqualStrings("R_ZIG_CC", got[1]);
    try testing.expectEqualStrings("R_ZIG_CARGO_", got[2]);
    try testing.expectEqual(Class.user, known("R_ZIG_CARGO_").?);
    try testing.expect(known("R_ZIG_PLANTED") == null);
}
