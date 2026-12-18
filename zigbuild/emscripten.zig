//! R for emscripten-wasm32, cross-built from linux-64 (wave 19 stage 11;
//! record: .github/devdocs/w19-wasm/PLAN.md). build.zig's build() hands a
//! target whose record says .emscripten here, after it found R's source
//! and the install prefix.
//!
//! - zig compiles R's C, with Emscripten's target features and its
//!   sysroot's headers (S11-D1, S11-F1, S11-F2): each group a static
//!   library, as build.zig's addCGroup groups are modules.
//!   flang-zig-wasm32 compiles R's Fortran.
//! - emcc links, because zig ships no Emscripten libc and no JavaScript
//!   runtime (feat-wasm W-F1): R.js and R.wasm, the main module, hold libR,
//!   LAPACK and the BLAS dispatcher (S11-D5, S11-F6); R's reference BLAS,
//!   the base packages' code and modules/lapack are side modules.
//! - The R-level tree is the host's (S11-D4): -Dhost-r names a linux-64
//!   r-zig of the same R version; wasm-tree (emscripten/tree.zig) copies
//!   all of it but its native files.
//!
//! The build environment (CONDA_PREFIX, linux-64) has emcc (emscripten-
//! forge's emscripten_emscripten-wasm32), wasm32-unknown-emscripten-flang
//! (universe's flang-zig-wasm32) and node. -Dtarget-prefix is an
//! emscripten-wasm32 environment with the libraries R links: zlib, bzip2,
//! xz, PCRE2, libiconv and flang's runtime (emscripten-forge's
//! libflang-rt-static, which also has the Fortran intrinsic modules).
//!
//! R starts under node (`node R.js`, NODERAWFS: node's files are R's). The
//! browser's page is a later step of stage 11.
const std = @import("std");
const rspec = @import("rspec.zig");
const targets = @import("tools/rzig/targets.zig");
const environ = @import("tools/environ.zig");
const floors = @import("tools/rzig/floors.zig");
const rzig_build = @import("tools/rzig/build.zig");
/// rzig's rules for this target: R's own objects get the code generation
/// packages' get from the cross rzig (S11-D15)
// zig-toolchain-core's Emscripten values (rule group E-1: emcc's code
// generation), the ones rzig's compiles get; build.zig.zon names the
// vendored core
const ztc = @import("zig_toolchain_core");
// the kit table: the names rzig is installed under (cross-r)
const kit = @import("toolchain/kit.zig");
const LazyPath = std.Build.LazyPath;

pub const Opts = struct {
    /// R's patched source tree (build/R-<version>), absolute and as a path
    src_abs: []const u8,
    src: LazyPath,
    /// the build environment
    conda: []const u8,
    /// -Dvariant named full or minimal: a wasm target has one set (S11-D8);
    /// slim, the default that scripts/zig-build.sh always passes, is that set
    variant_other: bool,
    /// R's version (build.zig's r_version), which the host tree must have too
    r_version: []const u8,
    /// the repository's root, absolute (build.zig's buildRoot)
    root_abs: []const u8,
    /// the install prefix (-Dprefix, the same as --prefix)
    prefix: []const u8,
};

/// emcc's own flags for every compile, as `emcc --cflags` and `emcc -v`
/// show them for -fwasm-exceptions -sSUPPORT_LONGJMP=wasm (S11-F1): wasm
/// exceptions for C++ and for R's setjmp/longjmp, and the code generation
/// options Emscripten passes to its clang.
const em_cflags = [_][]const u8{"-fvisibility=default"} ++ ztc.emscripten.codegen;
/// emcc's flags for every link: the same exception and longjmp model
const em_link = [_][]const u8{ "-O2", "-fwasm-exceptions", "-sSUPPORT_LONGJMP=wasm" };

const Ctx = struct {
    b: *std.Build,
    t: *const targets.Target,
    target: std.Build.ResolvedTarget,
    o: Opts,
    target_prefix: []const u8,
    host_r: []const u8,
    emcc: []const u8,
    flang: []const u8,
    /// Fortran's intrinsic modules for the target (flang-rt's)
    finclude: []const u8,
    /// the flags every C group has: R's (addCGroup's), emcc's, the sysroot's
    /// headers in Emscripten's order
    cflags: []const []const u8,
    geninc: *std.Build.Step.WriteFile,

    fn path(c: *const Ctx, sub: []const u8) LazyPath {
        return c.o.src.path(c.b, sub);
    }

    /// One C group into `mod`, as build.zig's addCGroup: R's flags, then
    /// the group's own (`%S`: R's source tree).
    fn cGroup(c: *const Ctx, mod: *std.Build.Module, dir: []const u8, files: []const []const u8, extra: []const []const u8) void {
        const b = c.b;
        var flags = std.ArrayList([]const u8).empty;
        flags.appendSlice(b.allocator, c.cflags) catch @panic("OOM");
        for (extra) |f| flags.append(b.allocator, std.mem.replaceOwned(u8, b.allocator, f, "%S", c.o.src_abs) catch @panic("OOM")) catch @panic("OOM");
        mod.addCSourceFiles(.{ .root = c.path(dir), .files = files, .flags = flags.items });
    }

    /// A module for C groups: no libc of zig's (Emscripten's comes at the
    /// link), R's generated headers first.
    fn cMod(c: *const Ctx) *std.Build.Module {
        const m = c.b.createModule(.{
            .target = c.target,
            .optimize = .ReleaseFast,
            .link_libc = false,
            .pic = true,
            .sanitize_c = .off,
            .strip = true,
        });
        m.addIncludePath(c.geninc.getDirectory());
        m.addIncludePath(c.path("src/include"));
        return m;
    }

    /// The module's C as a static library for emcc. (zig's addObject of
    /// several C files gives an object emcc cannot link.)
    fn archive(c: *const Ctx, name: []const u8, mod: *std.Build.Module) LazyPath {
        return c.b.addLibrary(.{ .name = name, .linkage = .static, .root_module = mod }).getEmittedBin();
    }

    /// A Zig file as one wasm object (stubs.zig, the BLAS dispatcher)
    fn zigObject(c: *const Ctx, name: []const u8, root: LazyPath) LazyPath {
        const m = c.b.createModule(.{
            .root_source_file = root,
            .target = c.target,
            .optimize = .ReleaseFast,
            .link_libc = false,
            .pic = true,
            .strip = true,
        });
        return c.b.addObject(.{ .name = name, .root_module = m }).getEmittedBin();
    }

    /// One Fortran file, as build.zig's fortranOne: -O2, position
    /// independent, its modules into a directory of their own.
    fn fortranOne(c: *const Ctx, dir: []const u8, file: []const u8, mod_deps: []const LazyPath) struct { obj: LazyPath, mods: LazyPath } {
        const b = c.b;
        const run = b.addSystemCommand(&.{ c.flang, "--target=wasm32-unknown-emscripten", "-O2", "-fPIC", "-fintrinsic-modules-path", c.finclude, "-c" });
        run.setName(b.fmt("flang wasm32 {s}/{s}", .{ dir, file }));
        run.addFileArg(c.path(b.fmt("{s}/{s}", .{ dir, file })));
        run.addArg("-o");
        const stem = file[0..std.mem.lastIndexOfScalar(u8, file, '.').?];
        const obj = run.addOutputFileArg(b.fmt("{s}.o", .{stem}));
        run.addArg("-module-dir");
        const mods = run.addOutputDirectoryArg("mods");
        for (mod_deps) |d| run.addPrefixedDirectoryArg("-I", d);
        return .{ .obj = obj, .mods = mods };
    }

    fn fortranGroup(c: *const Ctx, dir: []const u8, files: []const []const u8) []LazyPath {
        const out = c.b.allocator.alloc(LazyPath, files.len) catch @panic("OOM");
        for (files, out) |f, *o| o.* = c.fortranOne(dir, f, &.{}).obj;
        return out;
    }

    /// emcc linking `archives` whole, `objs`, then `libs` (-l names from
    /// the target prefix) into `out_name`; the output file. A main module
    /// (-sMAIN_MODULE=1) gets no --whole-archive of its own: emcc links
    /// every input of it whole already, libc and flang's runtime included,
    /// so that side modules find them in R.wasm; a --no-whole-archive here
    /// would end that for every library after it (S11-F8).
    fn emLink(c: *const Ctx, what: []const u8, flags: []const []const u8, archives: []const LazyPath, objs: []const LazyPath, libs: []const []const u8, out_name: []const u8) LazyPath {
        const b = c.b;
        const run = b.addSystemCommand(&.{c.emcc});
        run.setName(b.fmt("emcc {s}", .{what}));
        run.addArgs(&em_link);
        run.addArgs(flags);
        const main = for (flags) |f| {
            if (std.mem.eql(u8, f, "-sMAIN_MODULE=1")) break true;
        } else false;
        if (main) {
            for (archives) |a| run.addFileArg(a);
        } else if (archives.len > 0) {
            run.addArg("-Wl,--whole-archive");
            for (archives) |a| run.addFileArg(a);
            run.addArg("-Wl,--no-whole-archive");
        }
        for (objs) |o| run.addFileArg(o);
        if (libs.len > 0) run.addArg(b.fmt("-L{s}/lib", .{c.target_prefix}));
        run.addArgs(libs);
        run.addArg("-o");
        return run.addOutputFileArg(out_name);
    }
};

pub fn build(b: *std.Build, io: std.Io, t: *const targets.Target, o: Opts) !void {
    const host_r = b.option([]const u8, "host-r", "R_HOME of a linux-64 r-zig of the same R version: the wasm R's R-level tree, and the cross R (a wasm target only)") orelse {
        std.debug.print("error: {s} needs -Dhost-r=<R_HOME of a linux-64 r-zig {s}>\n", .{ t.subdir, o.r_version });
        return error.MissingHostR;
    };
    const target_prefix_opt = b.option([]const u8, "target-prefix", "The emscripten-wasm32 environment of the libraries R links (a wasm target's R; `zig build cross-r` needs none)");
    if (o.variant_other) {
        std.debug.print("error: {s} has one configuration (zigbuild/config/{s}): no -Dvariant=full or minimal\n", .{ t.subdir, t.config });
        return error.NoVariants;
    }
    try checkHostR(b, io, host_r, o.r_version);

    const config_dir = b.fmt("zigbuild/config/{s}", .{t.config});
    // the R-level tree's program: the host's files, without its native ones
    const tree_exe = b.addExecutable(.{ .name = "wasm-tree", .root_module = b.createModule(.{
        .root_source_file = b.path("zigbuild/emscripten/tree.zig"),
        .target = b.graph.host,
        .optimize = .ReleaseSafe,
    }) });
    // the Built rewrite, rzig's (cross-install's too, S11-D16)
    tree_exe.root_module.addImport("rzig_built", b.createModule(.{ .root_source_file = b.path("zigbuild/tools/rzig/built.zig") }));
    try crossR(b, t, o, host_r, tree_exe, config_dir);

    // The wasm R itself needs the target's libraries; without them only
    // cross-r is defined (the cross R's conda build has no wasm
    // environment), and the default step says what is missing.
    const target_prefix = target_prefix_opt orelse {
        const msg = b.fmt("{s}'s R needs -Dtarget-prefix=<an {s} environment with zlib, bzip2, xz, PCRE2, libiconv and libflang-rt>; `zig build cross-r` needs none", .{ t.subdir, t.subdir });
        b.getInstallStep().dependOn(&b.addFail(msg).step);
        b.step("wasm-smoke", "Run the installed wasm R under node (needs -Dtarget-prefix)").dependOn(&b.addFail(msg).step);
        return;
    };

    const emcc = b.fmt("{s}/bin/emcc", .{o.conda});
    std.Io.Dir.cwd().access(io, emcc, .{}) catch {
        std.debug.print("error: no {s}: the wasm build needs emscripten-forge's emscripten_emscripten-wasm32 in the build environment\n", .{emcc});
        return error.MissingEmcc;
    };
    const flang = b.fmt("{s}/bin/wasm32-unknown-emscripten-flang", .{o.conda});
    std.Io.Dir.cwd().access(io, flang, .{}) catch {
        std.debug.print("error: no {s}: the wasm build needs universe's flang-zig-wasm32 in the build environment\n", .{flang});
        return error.MissingFlang;
    };
    const sysroot = try emSysroot(b, emcc);
    const finclude = try fortranIncludes(b, io, target_prefix);

    var cflags = std.ArrayList([]const u8).empty;
    try cflags.appendSlice(b.allocator, &.{ "-std=gnu23", "-O2", "-fpic", "-DHAVE_CONFIG_H" });
    // R compares x == (R_xlen_t) x, undefined when x overflows a 32-bit
    // R_xlen_t; this keeps clang from folding it to "equal" (W-F20)
    try cflags.append(b.allocator, "-fno-strict-float-cast-overflow");
    try cflags.appendSlice(b.allocator, &em_cflags);
    try cflags.appendSlice(b.allocator, &.{
        b.fmt("-ffile-prefix-map={s}/=", .{o.src_abs}),
        b.fmt("--sysroot={s}", .{sysroot}),
        // zig puts its own clang headers before every -isystem directory,
        // so Emscripten's overrides of them come in with -I (S11-F2)
        b.fmt("-I{s}/include/fakesdl", .{sysroot}),
        b.fmt("-I{s}/include/compat", .{sysroot}),
        "-isystem",
        b.fmt("{s}/include", .{sysroot}),
        b.fmt("-I{s}/include", .{target_prefix}),
    });

    const geninc = b.addWriteFiles();
    {
        const raw = try std.Io.Dir.cwd().readFileAlloc(io, b.fmt("{s}/{s}/config.h", .{ o.root_abs, config_dir }), b.allocator, .limited(4 * 1024 * 1024));
        const cc_ver = std.mem.trim(u8, b.run(&.{ b.graph.zig_exe, "cc", "-target", "wasm32-emscripten", "--version" }), " \t\r\n");
        const fc_ver = std.mem.trim(u8, b.run(&.{ flang, "--version" }), " \t\r\n");
        const first = struct {
            fn f(s: []const u8) []const u8 {
                return s[0 .. std.mem.indexOfScalar(u8, s, '\n') orelse s.len];
            }
        }.f;
        _ = geninc.add("config.h", try setDefine(b, try setDefine(b, raw, "CC_VER", first(cc_ver)), "FC_VER", first(fc_ver)));
        _ = geninc.addCopyFile(b.path(b.fmt("{s}/Rconfig.h", .{config_dir})), "Rconfig.h");
        // generated from R's version and Rmath.h0: the host's, the same R
        for ([_][]const u8{ "Rversion.h", "Rmath.h" }) |h|
            _ = geninc.addCopyFile(.{ .cwd_relative = b.fmt("{s}/include/{s}", .{ host_r, h }) }, h);
    }

    const target = b.resolveTargetQuery(t.query);
    const c = Ctx{
        .b = b,
        .t = t,
        .target = target,
        .o = o,
        .target_prefix = target_prefix,
        .host_r = host_r,
        .emcc = emcc,
        .flang = flang,
        .finclude = finclude,
        .cflags = cflags.items,
        .geninc = geninc,
    };
    const vis: []const u8 = "-fvisibility=hidden"; // C_VISIBILITY

    // libR's C, as build.zig's libR_mod
    const core = c.cMod();
    c.cGroup(core, "src/main", &rspec.main_c, &.{ "-I%S/src/extra", "-I%S/src/extra/xdr", "-I%S/src/nmath" });
    c.cGroup(core, "src/appl", &rspec.appl_c, &.{});
    c.cGroup(core, "src/nmath", &rspec.nmath_c, &.{});
    c.cGroup(core, "src/extra/tre", &rspec.tre_c, &.{ vis, "-I%S/src/extra" });
    c.cGroup(core, "src/extra/tzone", &rspec.tzone_c, &.{ vis, "-I%S/src/extra/tzone", "-I%S/src/main" });
    c.cGroup(core, "src/extra/xdr", &rspec.xdr_c, &.{ vis, "-I%S/src/extra/xdr" });
    c.cGroup(core, "src/unix", &rspec.unix_c, &.{});
    const core_a = c.archive("R", core);

    // Fortran: libR's, LAPACK's (modules in order), the reference BLAS
    var main_f = std.ArrayList(LazyPath).empty;
    try main_f.appendSlice(b.allocator, c.fortranGroup("src/appl", &rspec.appl_f));
    try main_f.appendSlice(b.allocator, c.fortranGroup("src/main", &.{"xxxpr.f"}));
    var lapack_mods = std.ArrayList(LazyPath).empty;
    for (rspec.rlapack_f90_ordered) |f| {
        const r = c.fortranOne("src/modules/lapack", f, lapack_mods.items);
        try main_f.append(b.allocator, r.obj);
        try lapack_mods.append(b.allocator, r.mods);
    }
    for (rspec.rlapack_f) |f| try main_f.append(b.allocator, c.fortranOne("src/modules/lapack", f, lapack_mods.items).obj);
    var blas_f = std.ArrayList(LazyPath).empty;
    try blas_f.appendSlice(b.allocator, c.fortranGroup("src/extra/blas", &rspec.blas_f));
    try blas_f.appendSlice(b.allocator, c.fortranGroup("src/extra/blas", &rspec.blas_f90));
    const stats_f = c.fortranGroup("src/library/stats/src", &rspec.stats_f);

    // the main module: R's entry point and stubs, the BLAS dispatcher,
    // libR, LAPACK and the libraries
    const stubs = c.zigObject("stubs", b.path("zigbuild/emscripten/stubs.zig"));
    const dispatch = c.zigObject("Rblas", b.path("zigbuild/rblas/dispatch.zig"));
    var main_objs = std.ArrayList(LazyPath).empty;
    try main_objs.appendSlice(b.allocator, &.{ stubs, dispatch });
    try main_objs.appendSlice(b.allocator, main_f.items);
    const r_js = c.emLink("R.js", &.{
        "-sMAIN_MODULE=1",
        "-sALLOW_MEMORY_GROWTH=1",
        "-sSTACK_SIZE=5MB",
        "-sNODERAWFS=1",
        "-sEXIT_RUNTIME=1",
        "-sEXPORTED_RUNTIME_METHODS=callMain,FS,ENV",
        "-lc++",
        "-lc++abi",
    }, &.{core_a}, main_objs.items, &.{ "-lpcre2-8", "-llzma", "-lbz2", "-lz", "-liconv", "-lflang_rt.runtime" }, "R.js");

    const side = [_][]const u8{"-sSIDE_MODULE=1"};
    const rhome = t.rhome;
    const inst = struct {
        fn f(bb: *std.Build, file: LazyPath, sub: []const u8) void {
            bb.getInstallStep().dependOn(&bb.addInstallFileWithDir(file, .prefix, sub).step);
        }
    }.f;
    inst(b, r_js, b.fmt("{s}/bin/exec/R.js", .{rhome}));
    inst(b, r_js.dirname().path(b, "R.wasm"), b.fmt("{s}/bin/exec/R.wasm", .{rhome}));
    // PCRE2 is a side module in emscripten-forge (no static library); R.js
    // loads the libraries it needs from its own directory
    inst(b, .{ .cwd_relative = b.fmt("{s}/lib/libpcre2-8.so", .{target_prefix}) }, b.fmt("{s}/bin/exec/libpcre2-8.so", .{rhome}));

    // R's reference BLAS: the dispatcher's default provider
    inst(b, c.emLink("libRblas-ref.so", &side, &.{}, blas_f.items, &.{}, "libRblas-ref.so"), b.fmt("{s}/lib/libRblas-ref.so", .{rhome}));
    // empty libR, libRblas and libRlapack: emscripten-forge's packages
    // name them as needed libraries; what they import is in R.wasm (W-F23)
    {
        const empty = b.addWriteFiles().add("empty.c", "");
        for ([_][]const u8{ "libR.so", "libRblas.so", "libRlapack.so" }) |n| {
            const m = c.cMod();
            m.addCSourceFile(.{ .file = empty, .flags = c.cflags });
            inst(b, c.emLink(n, &side, &.{c.archive(b.fmt("empty_{s}", .{n[3 .. n.len - 3]}), m)}, &.{}, &.{}, n), b.fmt("{s}/lib/{s}", .{ rhome, n }));
        }
    }
    // modules/lapack.so
    {
        const m = c.cMod();
        c.cGroup(m, "src/modules/lapack", &.{"Lapack.c"}, &.{});
        c.cGroup(m, "src/main", &.{"flexiblas.c"}, &.{});
        inst(b, c.emLink("modules/lapack.so", &side, &.{c.archive("mod_lapack", m)}, &.{}, &.{}, "lapack.so"), b.fmt("{s}/modules/lapack.so", .{rhome}));
    }
    // the base packages' code, with build.zig's flags for each
    const Pkg = struct { name: []const u8, dir: []const u8, files: []const []const []const u8, extra: []const []const u8, libs: []const []const u8 };
    const pkgs = [_]Pkg{
        .{ .name = "stats", .dir = "stats", .files = &.{&rspec.stats_c}, .extra = &.{vis}, .libs = &.{} },
        .{ .name = "graphics", .dir = "graphics", .files = &.{&rspec.graphics_c}, .extra = &.{ vis, "-I%S/src/main" }, .libs = &.{} },
        // devCairo.c is the loader of the cairo module, on every OS
        .{ .name = "grDevices", .dir = "grDevices", .files = &.{ &rspec.grdevices_shared_c, &rspec.grdevices_cairo_c }, .extra = &.{}, .libs = &.{"-lz"} },
        .{ .name = "grid", .dir = "grid", .files = &.{&rspec.grid_c}, .extra = &.{vis}, .libs = &.{} },
        .{ .name = "methods", .dir = "methods", .files = &.{&rspec.methods_c}, .extra = &.{vis}, .libs = &.{} },
        .{ .name = "parallel", .dir = "parallel", .files = &.{&rspec.parallel_c}, .extra = &.{vis}, .libs = &.{} },
        .{ .name = "splines", .dir = "splines", .files = &.{&rspec.splines_c}, .extra = &.{vis}, .libs = &.{} },
        .{ .name = "tools", .dir = "tools", .files = &.{&rspec.tools_c}, .extra = &.{ vis, "-I%S/src/main" }, .libs = &.{} },
        .{ .name = "utils", .dir = "utils", .files = &.{&rspec.utils_c}, .extra = &.{ vis, "-I%S/src/main" }, .libs = &.{"-llzma"} },
    };
    for (pkgs) |p| {
        const m = c.cMod();
        for (p.files) |fs| c.cGroup(m, b.fmt("src/library/{s}/src", .{p.dir}), fs, p.extra);
        const objs: []const LazyPath = if (std.mem.eql(u8, p.name, "stats")) stats_f else &.{};
        const so = c.emLink(b.fmt("{s}.so", .{p.name}), &side, &.{c.archive(b.fmt("pkg_{s}", .{p.name}), m)}, objs, p.libs, b.fmt("{s}.so", .{p.name}));
        inst(b, so, b.fmt("{s}/library/{s}/libs/{s}.so", .{ rhome, p.name, p.name }));
    }

    // the R-level tree: the host's, without its native files
    const tree = b.addRunArtifact(tree_exe);
    tree.setName("wasm-tree (the host's R-level files)");
    tree.addArg("target");
    tree.addDirectoryArg(.{ .cwd_relative = host_r });
    const tree_out = tree.addOutputDirectoryArg("R");
    tree.addArgs(&.{ b.fmt("{s}/bin/Rscript", .{host_r}), "wasm32-unknown-emscripten" });
    // R's own packages: the base ones and translations
    tree.addArgs(&rspec.pkgs_base);
    tree.addArg("translations");
    // Its input is a directory outside the build, which zig's cache knows
    // by its path only: a new host R at the same path must give a new tree
    tree.has_side_effects = true;
    b.getInstallStep().dependOn(&b.addInstallDirectory(.{ .source_dir = tree_out, .install_dir = .prefix, .install_subdir = rhome }).step);
    // the target's Rconfig.h (wasm-tree leaves the host's out): packages
    // compiled for this R see its 32-bit size_t
    inst(b, b.path(b.fmt("{s}/Rconfig.h", .{config_dir})), b.fmt("{s}/include/Rconfig.h", .{rhome}));

    // zig build wasm-smoke: the installed R under node
    {
        const node = b.fmt("{s}/bin/node", .{o.conda});
        const run = b.addSystemCommand(&.{ node, "--stack-size=8000", b.fmt("{s}/{s}/bin/exec/R.js", .{ o.prefix, rhome }), "--vanilla", "--no-echo", "-e" });
        run.addArg("x <- sessionInfo(); cat(R.version$platform, '\\n'); m <- matrix(c(2,1,1,3),2); print(round(solve(m) %*% m, 10)); print(summary(lm(dist ~ speed, cars))$r.squared)");
        run.setEnvironmentVariable("R_HOME", b.fmt("{s}/{s}", .{ o.prefix, rhome }));
        run.setEnvironmentVariable("TZ", "UTC");
        run.has_side_effects = true;
        run.expectStdOutEqual("wasm32-unknown-emscripten \n     [,1] [,2]\n[1,]    1    0\n[2,]    0    1\n[1] 0.6510794\n");
        run.step.dependOn(b.getInstallStep());
        b.step("wasm-smoke", "Run the installed wasm R under node: its platform, solve() through the BLAS dispatcher, lm()").dependOn(&run.step);
    }

    // zig build wasm-page (R8 of the release work plan; feat-wasm W-F22):
    // the same objects linked for a browser page into <prefix>/web, apart
    // from the default install. Not node's file system (NODERAWFS) but
    // Emscripten's in-memory one, with the installed R_HOME preloaded at
    // /R (R.data, without bin/exec, the manuals and the HTML pages) and,
    // with -Dpage-library, a package library at /lib (a cross R's, from
    // rzig cross-install); index.html runs the code of its ?e= query and
    // prints RDONE rc=<status>. scripts/wasm-page.sh serves it to a
    // headless Firefox.
    {
        const page = b.step("wasm-page", "Link the wasm R for a browser page, R_HOME preloaded, into <prefix>/web (scripts/wasm-page.sh opens it)");
        const page_lib = b.option([]const u8, "page-library", "wasm-page: a package library for wasm32 to preload at /lib (rzig cross-install's --library)");
        const home = b.fmt("{s}/{s}", .{ o.prefix, rhome });
        const run = b.addSystemCommand(&.{c.emcc});
        run.setName("emcc R.js (web)");
        run.addArgs(&em_link);
        run.addArgs(&.{
            "-sMAIN_MODULE=1",
            "-sALLOW_MEMORY_GROWTH=1",
            "-sSTACK_SIZE=5MB",
            "-sENVIRONMENT=web",
            "-sEXIT_RUNTIME=1",
            "-sINVOKE_RUN=0",
            "-sEXPORTED_RUNTIME_METHODS=callMain,FS,ENV",
            "-lc++",
            "-lc++abi",
        });
        run.addFileArg(core_a);
        for (main_objs.items) |obj| run.addFileArg(obj);
        run.addArgs(&.{ b.fmt("-L{s}/lib", .{target_prefix}), "-lpcre2-8", "-llzma", "-lbz2", "-lz", "-liconv", "-lflang_rt.runtime" });
        run.addArgs(&.{ "--preload-file", b.fmt("{s}@/R", .{home}) });
        for ([_][]const u8{ "*/bin/exec", "*/bin/exec/*", "*/doc", "*/doc/*", "*/html", "*/html/*" }) |x| run.addArgs(&.{ "--exclude-file", x });
        if (page_lib) |l| run.addArgs(&.{ "--preload-file", b.fmt("{s}@/lib", .{l}) });
        run.addArg("-o");
        const js = run.addOutputFileArg("R.js");
        // its input is the installed tree (and the library), which zig's
        // cache does not see
        run.has_side_effects = true;
        run.step.dependOn(b.getInstallStep());
        for ([_][]const u8{ "R.js", "R.wasm", "R.data" }) |n| {
            page.dependOn(&b.addInstallFileWithDir(if (std.mem.eql(u8, n, "R.js")) js else js.dirname().path(b, n), .prefix, b.fmt("web/{s}", .{n})).step);
        }
        page.dependOn(&b.addInstallFileWithDir(.{ .cwd_relative = b.fmt("{s}/lib/libpcre2-8.so", .{target_prefix}) }, .prefix, "web/libpcre2-8.so").step);
        page.dependOn(&b.addInstallFileWithDir(b.path("zigbuild/emscripten/index.html"), .prefix, "web/index.html").step);
    }
}

/// zig build cross-r (S11-D14, S11-D21): the R that builds packages for
/// this target, on linux-64, installed beside the prefix's own R, as the
/// linux-64 conda package r-zig-cross-<subdir> has it: R_HOME
/// lib/R-<subdir> (targets.crossRhome) and the launchers bin/R-<subdir>
/// and bin/Rscript-<subdir>, so one environment holds both R's a package
/// build runs (rzig cross-install). A package of its own, so not part of
/// the default install. The host R in wasm-tree's cross mode, then the
/// target's facts: an rzig that runs on linux-64 and compiles for this
/// target (its own target, S11-D15), under the names Makeconf uses; the
/// target's Rconfig.h; etc/Rcmd_environ from this record (environ.zig:
/// the target's zig-libs directory, its Rust triple). It needs no
/// Emscripten and no target libraries: those are the package build's.
/// The cross R's base packages: R's, without tcltk. The cross R loads no
/// package's code while it builds one (`--libs-only --no-test-load`);
/// tcltk's library links Tcl/Tk, which r-zig-slim does not bring (it is
/// r-zig-tcltk's), and the host's tcltk.so is in the conda build's prefix
/// when the cross R is installed (S11-F34).
const cross_pkgs = blk: {
    var out: [rspec.pkgs_base.len - 1][]const u8 = undefined;
    var n: usize = 0;
    for (rspec.pkgs_base) |p| {
        if (std.mem.eql(u8, p, "tcltk")) continue;
        out[n] = p;
        n += 1;
    }
    if (n != out.len) @compileError("rspec.pkgs_base has no tcltk");
    break :blk out;
};

fn crossR(b: *std.Build, t: *const targets.Target, o: Opts, host_r: []const u8, tree_exe: *std.Build.Step.Compile, config_dir: []const u8) !void {
    const step = b.step("cross-r", "Install the cross R: linux-64's R with an rzig and the facts of this target, beside the prefix's R, to build packages for the target");
    const xhome = b.fmt("{s}{s}", .{ targets.cross_rhome_prefix, t.subdir });
    const cinst = struct {
        fn f(bb: *std.Build, st: *std.Build.Step, file: LazyPath, sub: []const u8) void {
            st.dependOn(&bb.addInstallFileWithDir(file, .prefix, sub).step);
        }
    }.f;
    const cross = b.addRunArtifact(tree_exe);
    cross.setName("wasm-tree (the cross R)");
    cross.addArg("cross");
    cross.addDirectoryArg(.{ .cwd_relative = host_r });
    const cross_out = cross.addOutputDirectoryArg("R");
    const cross_bin = cross.addOutputDirectoryArg("bin");
    cross.addDirectoryArg(b.path("zigbuild/launchers"));
    cross.addArgs(&.{ xhome, t.subdir, "wasm32-unknown-emscripten" });
    cross.addArgs(&cross_pkgs);
    cross.addArg("translations");
    cross.has_side_effects = true;
    step.dependOn(&b.addInstallDirectory(.{ .source_dir = cross_out, .install_dir = .prefix, .install_subdir = xhome }).step);
    step.dependOn(&b.addInstallDirectory(.{ .source_dir = cross_bin, .install_dir = .prefix, .install_subdir = "bin" }).step);
    cinst(b, step, b.path(b.fmt("{s}/Rconfig.h", .{config_dir})), b.fmt("{s}/include/Rconfig.h", .{xhome}));
    const host_row = targets.findSubdir(targets.cross_host).?;
    const rz = rzig_build.add(b, b.path("zigbuild/tools/rzig"), b.resolveTargetQuery(host_row.query), rzig_build.default_optimize, o.r_version, t.subdir);
    // rzig under the names of the kit table's base rzig rows for the
    // host's OS (zigbuild/toolchain/kit.tsv), as build.zig's installRzig
    // installs a native R's: the compiler front ends, the binutils
    // names, patch in bin/toolchain/rcmd (S11-D18)
    inline for (kit.rows) |*r| {
        if (comptime (r.source != .rzig or r.group != .base)) continue;
        const sub = comptime if (std.mem.eql(u8, r.dir, ".")) "bin/toolchain" else "bin/toolchain/" ++ r.dir;
        if (r.on(comptime @field(kit.Os, @tagName(targets.findSubdir(targets.cross_host).?.os)))) for (r.names) |n| cinst(b, step, rz.bin, b.fmt("{s}/{s}/{s}", .{ xhome, sub, n }));
    }
    const wf = b.addWriteFiles();
    cinst(b, step, wf.add("r-zig.cmake", cmakeToolchain(b, t)), b.fmt("{s}/etc/r-zig.cmake", .{xhome}));
    const rcmd = try environ.rcmd(b.allocator, .{ .t = t, .zig_libs = t.zig_libs, .rcmd_tools = "bin/toolchain/rcmd", .macos_floor = floors.majorMinor(floors.macos) }, "");
    cinst(b, step, wf.add("Rcmd_environ", rcmd), b.fmt("{s}/etc/Rcmd_environ", .{xhome}));
}

/// The cross R's etc/r-zig.cmake, CMake's default toolchain file under it
/// (etc/Renviron's CMAKE_TOOLCHAIN_FILE, as a native R's; R4 of the release
/// work plan): CMake's own Emscripten platform (CMake >= 4.2: EMSCRIPTEN
/// and UNIX set, .wasm shared libraries), the cross R's compilers and
/// archiver, and the target's libraries searched in R_ZIG_EXTRA_ENV's
/// environment only (S11-D19), never the host's; programs from the host.
/// Compiler checks build static libraries: the target's executables do
/// not run here.
fn cmakeToolchain(b: *std.Build, t: *const targets.Target) []const u8 {
    return b.fmt(
        \\# r-zig: CMake's default toolchain file for package builds by the cross R
        \\# for {[subdir]s}. etc/Renviron sets CMAKE_TOOLCHAIN_FILE to it; a
        \\# CMAKE_TOOLCHAIN_FILE already set (empty: none) or a package's
        \\# -DCMAKE_TOOLCHAIN_FILE wins.
        \\if(CMAKE_VERSION VERSION_LESS "4.2")
        \\  message(FATAL_ERROR "r-zig: building for {[subdir]s} needs CMake 4.2 or later (its Emscripten platform); this is CMake ${{CMAKE_VERSION}}")
        \\endif()
        \\set(CMAKE_SYSTEM_NAME Emscripten)
        \\set(CMAKE_SYSTEM_PROCESSOR {[arch]s})
        \\# the cross R's compilers and archiver (R_HOME/bin/toolchain) where the
        \\# build names none: no -DCMAKE_<LANG>_COMPILER. Not CC or CXX: those
        \\# name the host's.
        \\get_filename_component(_r_zig_tc "${{CMAKE_CURRENT_LIST_DIR}}/../bin/toolchain" ABSOLUTE)
        \\if(NOT DEFINED CMAKE_C_COMPILER)
        \\  set(CMAKE_C_COMPILER "${{_r_zig_tc}}/zig-cc")
        \\endif()
        \\if(NOT DEFINED CMAKE_CXX_COMPILER)
        \\  set(CMAKE_CXX_COMPILER "${{_r_zig_tc}}/zig-cxx")
        \\endif()
        \\set(CMAKE_AR "${{_r_zig_tc}}/zig-ar" CACHE FILEPATH "r-zig's archiver")
        \\set(CMAKE_RANLIB "${{_r_zig_tc}}/zig-ranlib" CACHE FILEPATH "r-zig's ranlib")
        \\unset(_r_zig_tc)
        \\# the target's executables do not run here
        \\set(CMAKE_TRY_COMPILE_TARGET_TYPE STATIC_LIBRARY)
        \\# the target's libraries: R_ZIG_EXTRA_ENV's environment only (its lib,
        \\# include, lib/cmake), never the host's; programs: the host's
        \\if(NOT "$ENV{{R_ZIG_EXTRA_ENV}}" STREQUAL "")
        \\  file(TO_CMAKE_PATH "$ENV{{R_ZIG_EXTRA_ENV}}" _r_zig_env)
        \\  list(APPEND CMAKE_FIND_ROOT_PATH "${{_r_zig_env}}")
        \\  unset(_r_zig_env)
        \\endif()
        \\list(APPEND CMAKE_SYSTEM_PREFIX_PATH "/")
        \\set(CMAKE_FIND_ROOT_PATH_MODE_PROGRAM NEVER)
        \\set(CMAKE_FIND_ROOT_PATH_MODE_LIBRARY ONLY)
        \\set(CMAKE_FIND_ROOT_PATH_MODE_INCLUDE ONLY)
        \\set(CMAKE_FIND_ROOT_PATH_MODE_PACKAGE ONLY)
        \\
    , .{ .subdir = t.subdir, .arch = @tagName(t.cpu) });
}

/// -Dhost-r must be an R_HOME of R `r_version`
fn checkHostR(b: *std.Build, io: std.Io, host_r: []const u8, r_version: []const u8) !void {
    const p = b.fmt("{s}/include/Rversion.h", .{host_r});
    const raw = std.Io.Dir.cwd().readFileAlloc(io, p, b.allocator, .limited(64 * 1024)) catch {
        std.debug.print("error: -Dhost-r={s}: no {s}, not an R_HOME\n", .{ host_r, p });
        return error.BadHostR;
    };
    const dot = std.mem.indexOfScalar(u8, r_version, '.').?;
    const major = b.fmt("#define R_MAJOR  \"{s}\"", .{r_version[0..dot]});
    const minor = b.fmt("#define R_MINOR  \"{s}\"", .{r_version[dot + 1 ..]});
    if (std.mem.indexOf(u8, raw, major) == null or std.mem.indexOf(u8, raw, minor) == null) {
        std.debug.print("error: -Dhost-r={s} is not R {s} (its include/Rversion.h)\n", .{ host_r, r_version });
        return error.BadHostR;
    }
}

/// Emscripten's sysroot, from `emcc --cflags`
fn emSysroot(b: *std.Build, emcc: []const u8) ![]const u8 {
    var it = std.mem.tokenizeAny(u8, b.run(&.{ emcc, "--cflags" }), " \t\r\n");
    while (it.next()) |a| if (std.mem.startsWith(u8, a, "--sysroot=")) return a["--sysroot=".len..];
    std.debug.print("error: `{s} --cflags` names no --sysroot\n", .{emcc});
    return error.NoEmSysroot;
}

/// <target prefix>/lib/clang/<version>/finclude/flang/wasm32-unknown-emscripten
fn fortranIncludes(b: *std.Build, io: std.Io, target_prefix: []const u8) ![]const u8 {
    const root = b.fmt("{s}/lib/clang", .{target_prefix});
    var dir = std.Io.Dir.cwd().openDir(io, root, .{ .iterate = true }) catch {
        std.debug.print("error: no {s}: -Dtarget-prefix needs libflang-rt-static (its Fortran intrinsic modules)\n", .{root});
        return error.MissingFlangRt;
    };
    defer dir.close(io);
    var it = dir.iterate();
    while (try it.next(io)) |v| {
        if (v.kind != .directory) continue;
        const cand = b.fmt("{s}/{s}/finclude/flang/wasm32-unknown-emscripten", .{ root, v.name });
        std.Io.Dir.cwd().access(io, cand, .{}) catch continue;
        return cand;
    }
    std.debug.print("error: no {s}/*/finclude/flang/wasm32-unknown-emscripten: -Dtarget-prefix needs libflang-rt-static\n", .{root});
    return error.MissingFlangRt;
}

/// config.h with `#define <name> "<value>"`, as build.zig's setDefine
fn setDefine(b: *std.Build, text: []const u8, name: []const u8, value: []const u8) ![]const u8 {
    const key = b.fmt("#define {s} ", .{name});
    const i = std.mem.indexOf(u8, text, key) orelse return text;
    const end = std.mem.indexOfScalarPos(u8, text, i, '\n') orelse text.len;
    return b.fmt("{s}{s}\"{s}\"{s}", .{ text[0..i], key, value, text[end..] });
}
