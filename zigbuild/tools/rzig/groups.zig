//! The toolchain's groups and the text that names a missing one
//! (feat-standalone-toolchain B35, B38). Four groups: compilers (zig,
//! flang, the OpenMP files), build-tools (make; on Windows also sh and
//! the other tools R's makefiles run), extras (cmake, for packages that
//! build a bundled library with it; feat-extras-group) and, for a cross
//! R's target, emscripten (emcc and the target's flang; wave 19 S11-D18:
//! a cross rzig, build option own_target, compiles for emscripten-wasm32,
//! emscripten.zig). rzig prints a group's
//! text when a compile finds no zig, when zig-fc finds no flang, when
//! `rzig build` finds no zig (pkgbuild.zig), and from its check mode
//! (check.zig), which the install preflight (patch 0009,
//! `--rzig-check=package`) calls (B26 a) and shows. R CMD config needs no
//! group since it is rzig's own (config.zig, patch 0010). The extras'
//! text is a note of the install preflight, never a stop: whether a
//! package's build runs cmake is not known before it runs (check.zig).
//!
//! One text per group, the same on every channel. It is built from R's
//! version (build.zig passes it, a build option) and the platform rzig is
//! built for, which is R's. Its first line says what is missing; the rest
//! says how to install the group on each channel.
//!
//! The text names what installs a group on the day it is printed, and this
//! file is the one place it lives, so each later phase edits only these
//! lines:
//! - conda and pip: since phase 4 the group's own package or wheel,
//!   r-zig-compilers or r-zig-build-tools (B28, B29), and r-zig-toolchain,
//!   which installs every group (PHASE4 open point H a). PyPI has no
//!   Fortran compiler, and the pip compilers line says so (PHASE4 Cg3).
//! - standalone: from phase 3 each group has an archive (B17), extracted
//!   where R was: R-<ver>-<plat>-compilers.tar.xz on every platform since
//!   phase 6 (archiveExt), R-<ver>-<plat>-build-tools.tar.gz (.zip on
//!   Windows). The text names it for what it holds and the tools
//!   themselves for the rest. build-tools holds make and zip, and on
//!   Windows also sh and the tools R's makefiles run (usr/bin, phase 7;
//!   all built with zig since build 15: busybox-w32, GNU make, Info-ZIP
//!   zip, pkgconf; b15 decision ND-D1 a); the
//!   binutils are rzig's own names since feat-win-zig-binutils (B24's
//!   copies gone). compilers holds zig (from phase 5, PyPI's ziglang
//!   wheel, B4), flang (from phase 6, flang-pixi's flang-zig and
//!   flang-rt-zig, B9), the OpenMP files (C19) and on linux libstdc++'s
//!   headers (feat-linux-libstdcxx: linux C++ compiles with
//!   R_ZIG_ENV_LIBS on use them since b16 T9, B16-D54, libstdcxx.zig;
//!   conda's r-zig-compilers depends on
//!   libstdcxx-devel_linux-*, the pip wheel and the archive carry them
//!   in libstdcxx/). extras holds cmake
//!   (libs-zig-pixi's zig-cmake), R-<ver>-<plat>-extras.tar.gz (.zip on
//!   Windows); conda's r-zig-extras depends on conda-forge's cmake, and
//!   the r-zig-extras wheel, which holds no file, on PyPI's cmake
//!   (b15-wheel W4).

const std = @import("std");
const builtin = @import("builtin");
const mem = std.mem;
const Ctx = @import("Ctx.zig");
const floors = @import("floors.zig");
const rzig_target = @import("target.zig");

pub const Group = enum {
    compilers,
    build_tools,
    extras,
    /// a wasm target's: Emscripten and the target's flang (emscripten.zig)
    emscripten,

    /// The group's name in archives and packages (B38).
    pub fn name(g: Group) []const u8 {
        return switch (g) {
            .compilers => "compilers",
            .build_tools => "build-tools",
            .extras => "extras",
            .emscripten => "emscripten",
        };
    }
};

/// What a text is built from.
pub const Platform = struct {
    /// R's version.
    r: []const u8,
    /// conda's name for the platform, as the archives use it (B17).
    name: []const u8,
    /// A Windows host: the archives are zip files.
    windows: bool,
    /// A linux target: the compilers group has libstdc++'s headers too.
    linux: bool,
    /// R's zig, major.minor: the zig that built rzig built R.
    zig: []const u8,
    /// The target's conda subdir, for the emscripten group's text (report
    /// fills it from rzig's target: emscripten-wasm32); "" otherwise.
    target: []const u8 = "",
};

/// The platform rzig is built for, R's. The groups hold programs for the
/// host (zig, flang, make, cmake), so the name and the archive kind are
/// the host's; libstdc++'s headers follow the target.
pub const this: Platform = .{
    .r = @import("build_options").r_version,
    .name = platformName(builtin.cpu.arch, builtin.os.tag),
    .windows = builtin.os.tag == .windows,
    .linux = rzig_target.Target.own.os == .linux,
    .zig = floors.majorMinor(builtin.zig_version),
};

/// conda's subdir names: linux-64, linux-aarch64, osx-64, osx-arm64,
/// win-64, win-arm64. Any other: <os>-<arch>.
pub fn platformName(comptime arch: std.Target.Cpu.Arch, comptime os: std.Target.Os.Tag) []const u8 {
    return switch (os) {
        .linux => switch (arch) {
            .x86_64 => "linux-64",
            .aarch64 => "linux-aarch64",
            else => "linux-" ++ @tagName(arch),
        },
        .macos => switch (arch) {
            .x86_64 => "osx-64",
            .aarch64 => "osx-arm64",
            else => "osx-" ++ @tagName(arch),
        },
        .windows => switch (arch) {
            .x86_64 => "win-64",
            .aarch64 => "win-arm64",
            else => "win-" ++ @tagName(arch),
        },
        else => @tagName(os) ++ "-" ++ @tagName(arch),
    };
}

/// The extension of the group's archive (B17). The compilers group's is
/// tar.xz on every platform since phase 6 (B13: with zig and flang its
/// .tar.gz was over 150 MB; PHASE6 open point L), a rule per group, never
/// per OS; build-tools and extras keep tar.gz, zip on Windows. env.sh's group_ext,
/// which names the archives the scripts make and read, follows this one
/// (B35), and verify-bundle.sh checks that they agree.
pub fn archiveExt(g: Group, p: Platform) []const u8 {
    return switch (g) {
        .compilers => "tar.xz",
        // emscripten: no archive yet (its text names none)
        .build_tools, .extras, .emscripten => if (p.windows) "zip" else "tar.gz",
    };
}

/// The group's text after its first line: what the group holds, then one
/// line per channel.
pub fn text(a: mem.Allocator, g: Group, p: Platform) ![]const u8 {
    // a cross R's target group: conda alone. Its packages are named until
    // the cross R's own (r-zig-cross-<target>, S11-D14) is published, which
    // will depend on them; PyPI has neither
    if (g == .emscripten) return std.fmt.allocPrint(a, "Compiling for {s} needs Emscripten and flang for {s} in R's environment, beside zig {s}.\n" ++
        "  conda, pixi: pixi add emscripten_emscripten-wasm32 (channel https://prefix.dev/emscripten-forge/6x) flang-zig-wasm32 (channel https://prefix.dev/universe)\n" ++
        "  pip:         none (PyPI has no Emscripten)\n", .{ p.target, p.target, p.zig });
    // the group's own package (B28), and the metapackage that installs
    // every group, so a user who meets one stop can avoid the next
    // (PHASE4 open point H a)
    const pkg = try std.fmt.allocPrint(a, "r-zig-{s}", .{g.name()});
    const all = "; r-zig-toolchain installs every group";
    const conda = try std.fmt.allocPrint(a, "  conda, pixi: pixi add {s} (or conda install {s}){s}\n", .{ pkg, pkg, all });
    // the compilers wheel brings zig (on linux with libstdc++'s headers)
    // alone: say what pip cannot give (PHASE4 Cg3)
    const pip = switch (g) {
        .compilers => if (p.linux)
            "  pip:         pip install r-zig-compilers (zig and libstdc++'s headers: PyPI has no Fortran compiler)" ++ all ++ "\n"
        else
            "  pip:         pip install r-zig-compilers (zig only: PyPI has no Fortran compiler)" ++ all ++ "\n",
        .build_tools => "  pip:         pip install r-zig-build-tools" ++ all ++ "\n",
        // the r-zig-extras wheel holds no file: it requires PyPI's cmake,
        // which R_HOME/etc/Rprofile.site puts on PATH (b15-wheel W4, D7)
        .extras => "  pip:         pip install r-zig-extras" ++ all ++ "\n",
        .emscripten => unreachable,
    };
    // the group's archive (B17), which the standalone line names
    const archive = try std.fmt.allocPrint(a, "R-{s}-{s}-{s}.{s}", .{ p.r, p.name, g.name(), archiveExt(g, p) });
    const head = switch (g) {
        .compilers => if (p.linux)
            try std.fmt.allocPrint(a, "Compiling needs the r-zig compilers for R {s} on {s}: zig {s}, and flang for Fortran; with R_ZIG_ENV_LIBS, libstdc++'s headers for C++.\n" ++
                "  standalone:  extract {s} where you extracted R (zig {s}, libstdc++'s headers, flang and the OpenMP files)\n", .{ p.r, p.name, p.zig, archive, p.zig })
        else
            try std.fmt.allocPrint(a, "Compiling needs the r-zig compilers for R {s} on {s}: zig {s}, and flang for Fortran.\n" ++
                "  standalone:  extract {s} where you extracted R (zig {s}, flang and the OpenMP files)\n", .{ p.r, p.name, p.zig, archive, p.zig }),
        .build_tools => if (p.windows)
            try std.fmt.allocPrint(a, "Building packages needs the r-zig build tools for R {s} on {s}: sh, make and the tools R's makefiles run.\n" ++
                "  standalone:  extract {s} where you extracted R\n", .{ p.r, p.name, archive })
        else
            try std.fmt.allocPrint(a, "Building packages needs the r-zig build tools for R {s} on {s}: make.\n" ++
                "  standalone:  extract {s} where you extracted R, or put GNU make on PATH\n", .{ p.r, p.name, archive }),
        .extras => try std.fmt.allocPrint(a, "Packages that build a bundled library with CMake need the r-zig extras for R {s} on {s}: cmake.\n" ++
            "  standalone:  extract {s} where you extracted R, or put cmake on PATH\n", .{ p.r, p.name, archive }),
        .emscripten => unreachable,
    };
    return mem.concat(a, u8, &.{ head, conda, pip });
}

/// `what`, the first line (what is missing, or a zig that is not R's),
/// then the group's text, on stderr.
pub fn report(ctx: *const Ctx, what: []const u8, g: Group) !void {
    // ctx.warn adds the newline
    var p = this;
    if (g == .emscripten) p.target = rzig_target.subdir(ctx.target.os, ctx.target.arch) orelse "";
    const t = try text(ctx.arena, g, p);
    ctx.warn("{s}\n{s}", .{ what, t[0 .. t.len - 1] });
}

/// What a compile says when it finds no zig: every place find_zig.zig
/// looks, in its order (on Windows it asks `python` after `python3`, as
/// a venv there has no python3.exe: b15-wheel W12, D15). This and
/// no_flang, after `zig-cc: `, are what verify-bundle.sh asserts.
pub const no_zig = "no zig (ZIG_BIN, R_ZIG_TOOLCHAIN_ENV's bin, R_HOME/bin/toolchain/zig, the environment's bin, PATH, " ++
    (if (builtin.os.tag == .windows) "python3 or python" else "python3") ++ " -m ziglang)";
/// What zig-fc says when it finds no flang: every place flang_rt.flang
/// looks, in its order.
pub const no_flang = "no flang (R_ZIG_TOOLCHAIN_ENV's bin, R_HOME/bin/toolchain/flang/bin, the environment's bin, PATH)";
/// What a cross rzig says when its target's Emscripten or flang is not in
/// R's environments (emscripten.zig looks there alone).
pub const no_emscripten = "no Emscripten (bin/emcc and opt/emsdk in R's environments)";
pub const no_target_flang = "no flang for the target (bin/<target triple>-flang in R's environments)";

// ---------------------------------------------------------------------------

const testing = std.testing;

test platformName {
    try testing.expectEqualStrings("linux-64", platformName(.x86_64, .linux));
    try testing.expectEqualStrings("linux-aarch64", platformName(.aarch64, .linux));
    try testing.expectEqualStrings("osx-64", platformName(.x86_64, .macos));
    try testing.expectEqualStrings("osx-arm64", platformName(.aarch64, .macos));
    try testing.expectEqualStrings("win-64", platformName(.x86_64, .windows));
    try testing.expectEqualStrings("win-arm64", platformName(.aarch64, .windows));
    // R's own: what rzig is built for; its zig is the one that built it
    try testing.expectEqualStrings(platformName(builtin.cpu.arch, builtin.os.tag), this.name);
    try testing.expect(this.r.len > 0);
    try testing.expectEqualStrings(std.fmt.comptimePrint("{d}.{d}", .{ builtin.zig_version.major, builtin.zig_version.minor }), this.zig);
    try testing.expectEqualStrings("build-tools", Group.build_tools.name());
    try testing.expectEqualStrings("extras", Group.extras.name());
    try testing.expectEqualStrings("emscripten", Group.emscripten.name());
}

test "a cross R's target group: conda alone" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const cross: Platform = .{ .r = "4.6.2", .name = "linux-64", .windows = false, .linux = false, .zig = "0.17", .target = "emscripten-wasm32" };
    try testing.expectEqualStrings(
        \\Compiling for emscripten-wasm32 needs Emscripten and flang for emscripten-wasm32 in R's environment, beside zig 0.17.
        \\  conda, pixi: pixi add emscripten_emscripten-wasm32 (channel https://prefix.dev/emscripten-forge/6x) flang-zig-wasm32 (channel https://prefix.dev/universe)
        \\  pip:         none (PyPI has no Emscripten)
        \\
    , try text(arena.allocator(), .emscripten, cross));
}

test archiveExt {
    const linux: Platform = .{ .r = "4.6.2", .name = "linux-64", .windows = false, .linux = true, .zig = "0.17" };
    const win: Platform = .{ .r = "4.6.2", .name = "win-64", .windows = true, .linux = false, .zig = "0.17" };
    // the compilers' rule is per group: no OS changes it (PHASE6 Cg2, Cg11)
    try testing.expectEqualStrings("tar.xz", archiveExt(.compilers, linux));
    try testing.expectEqualStrings("tar.xz", archiveExt(.compilers, win));
    try testing.expectEqualStrings("tar.gz", archiveExt(.build_tools, linux));
    try testing.expectEqualStrings("zip", archiveExt(.build_tools, win));
    try testing.expectEqualStrings("tar.gz", archiveExt(.extras, linux));
    try testing.expectEqualStrings("zip", archiveExt(.extras, win));
}

test "one text per group, the same on every channel" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const linux: Platform = .{ .r = "4.6.2", .name = "linux-64", .windows = false, .linux = true, .zig = "0.17" };
    const mac: Platform = .{ .r = "4.6.2", .name = "osx-arm64", .windows = false, .linux = false, .zig = "0.17" };
    const win: Platform = .{ .r = "4.6.2", .name = "win-64", .windows = true, .linux = false, .zig = "0.17" };
    // other scripts grep these: verify-bundle.sh and hermetic-check.sh the
    // first lines' beginnings, verify-bundle.sh the compilers' standalone
    // line up to the archive it extracts, wheel-test.sh "flang and the
    // OpenMP files" and the pip line, check-test.sh the first lines and
    // unix's standalone lines
    try testing.expectEqualStrings(
        \\Compiling needs the r-zig compilers for R 4.6.2 on linux-64: zig 0.17, and flang for Fortran; with R_ZIG_ENV_LIBS, libstdc++'s headers for C++.
        \\  standalone:  extract R-4.6.2-linux-64-compilers.tar.xz where you extracted R (zig 0.17, libstdc++'s headers, flang and the OpenMP files)
        \\  conda, pixi: pixi add r-zig-compilers (or conda install r-zig-compilers); r-zig-toolchain installs every group
        \\  pip:         pip install r-zig-compilers (zig and libstdc++'s headers: PyPI has no Fortran compiler); r-zig-toolchain installs every group
        \\
    , try text(a, .compilers, linux));
    // macOS: no libstdc++ (libc++ is the platform's)
    try testing.expectEqualStrings(
        \\Compiling needs the r-zig compilers for R 4.6.2 on osx-arm64: zig 0.17, and flang for Fortran.
        \\  standalone:  extract R-4.6.2-osx-arm64-compilers.tar.xz where you extracted R (zig 0.17, flang and the OpenMP files)
        \\  conda, pixi: pixi add r-zig-compilers (or conda install r-zig-compilers); r-zig-toolchain installs every group
        \\  pip:         pip install r-zig-compilers (zig only: PyPI has no Fortran compiler); r-zig-toolchain installs every group
        \\
    , try text(a, .compilers, mac));
    try testing.expectEqualStrings(
        \\Compiling needs the r-zig compilers for R 4.6.2 on win-64: zig 0.17, and flang for Fortran.
        \\  standalone:  extract R-4.6.2-win-64-compilers.tar.xz where you extracted R (zig 0.17, flang and the OpenMP files)
        \\  conda, pixi: pixi add r-zig-compilers (or conda install r-zig-compilers); r-zig-toolchain installs every group
        \\  pip:         pip install r-zig-compilers (zig only: PyPI has no Fortran compiler); r-zig-toolchain installs every group
        \\
    , try text(a, .compilers, win));
    try testing.expectEqualStrings(
        \\Building packages needs the r-zig build tools for R 4.6.2 on linux-64: make.
        \\  standalone:  extract R-4.6.2-linux-64-build-tools.tar.gz where you extracted R, or put GNU make on PATH
        \\  conda, pixi: pixi add r-zig-build-tools (or conda install r-zig-build-tools); r-zig-toolchain installs every group
        \\  pip:         pip install r-zig-build-tools; r-zig-toolchain installs every group
        \\
    , try text(a, .build_tools, linux));
    try testing.expectEqualStrings(
        \\Building packages needs the r-zig build tools for R 4.6.2 on osx-arm64: make.
        \\  standalone:  extract R-4.6.2-osx-arm64-build-tools.tar.gz where you extracted R, or put GNU make on PATH
        \\  conda, pixi: pixi add r-zig-build-tools (or conda install r-zig-build-tools); r-zig-toolchain installs every group
        \\  pip:         pip install r-zig-build-tools; r-zig-toolchain installs every group
        \\
    , try text(a, .build_tools, mac));
    try testing.expectEqualStrings(
        \\Building packages needs the r-zig build tools for R 4.6.2 on win-64: sh, make and the tools R's makefiles run.
        \\  standalone:  extract R-4.6.2-win-64-build-tools.zip where you extracted R
        \\  conda, pixi: pixi add r-zig-build-tools (or conda install r-zig-build-tools); r-zig-toolchain installs every group
        \\  pip:         pip install r-zig-build-tools; r-zig-toolchain installs every group
        \\
    , try text(a, .build_tools, win));
    try testing.expectEqualStrings(
        \\Packages that build a bundled library with CMake need the r-zig extras for R 4.6.2 on linux-64: cmake.
        \\  standalone:  extract R-4.6.2-linux-64-extras.tar.gz where you extracted R, or put cmake on PATH
        \\  conda, pixi: pixi add r-zig-extras (or conda install r-zig-extras); r-zig-toolchain installs every group
        \\  pip:         pip install r-zig-extras; r-zig-toolchain installs every group
        \\
    , try text(a, .extras, linux));
    try testing.expectEqualStrings(
        \\Packages that build a bundled library with CMake need the r-zig extras for R 4.6.2 on win-64: cmake.
        \\  standalone:  extract R-4.6.2-win-64-extras.zip where you extracted R, or put cmake on PATH
        \\  conda, pixi: pixi add r-zig-extras (or conda install r-zig-extras); r-zig-toolchain installs every group
        \\  pip:         pip install r-zig-extras; r-zig-toolchain installs every group
        \\
    , try text(a, .extras, win));
}

test report {
    var f: @import("testutil.zig").Fixture = undefined;
    try f.init(.linux);
    defer f.deinit();
    try report(&f.ctx, no_zig, .compilers);
    const w = f.takeWarnings();
    const pythons = if (builtin.os.tag == .windows) "python3 or python" else "python3";
    try testing.expect(mem.startsWith(u8, w, "rzig-test: no zig (ZIG_BIN, R_ZIG_TOOLCHAIN_ENV's bin, R_HOME/bin/toolchain/zig, the environment's bin, PATH, " ++ pythons ++ " -m ziglang)\nCompiling needs the r-zig compilers for R "));
    const pip = if (this.linux) "pip install r-zig-compilers (zig and libstdc++'s headers: PyPI has no Fortran compiler); r-zig-toolchain installs every group" else "pip install r-zig-compilers (zig only: PyPI has no Fortran compiler); r-zig-toolchain installs every group";
    try testing.expect(mem.endsWith(u8, w, "\n  pip:         " ++ pip ++ "\n"));
}
