//! rzig: R's compiler toolchain front, one binary for every OS (phase F3
//! of feat-no-host-paths). It replaces the bash shims toolchain/zig-cc,
//! zig-cxx, zig-ar, zig-ranlib and the Windows gcc.exe/g++.exe forwarders
//! (zigbuild/tools/win-exec-forward.c, which ran the shims through bash),
//! and dispatches on its own name, like busybox:
//!
//!   zig-cc, gcc       zig cc   with the shims' argument rewriting
//!   zig-cxx, g++      zig c++  likewise
//!   zig-fc            flang for compiles (macOS: the floor; the
//!                              modules path); every link through zig cc
//!                              as zig-cc, with the static Fortran
//!                              runtime; sources and a link: a flang
//!                              compile each, then that link (F3c,
//!                              fortran.zig)
//!   zig-ar, gcc-ar,   zig ar   (macOS: seeds a missing archive)
//!     ar
//!   zig-ranlib,       zig ranlib
//!     gcc-ranlib, ranlib
//!   nm, objdump,      Windows' binutils, as Makeconf.win, R CMD check
//!     strip, dlltool, and CMake run them (binutils.zig): nm, objdump and
//!     windres, as      strip read and write COFF here; dlltool, windres
//!                      and as run zig dlltool, zig rc and zig cc
//!   rzig <name> ...   the same, naming the tool explicitly
//!   rzig build ...    one package's library with zig build alone
//!                     (pkgbuild.zig; install.R's hook, patch 0013)
//!   rzig def ...      a package DLL's .def from its objects (def.zig)
//!   rzig config ...   R CMD config without make or sh (config.zig;
//!                     R CMD's dispatch, patch 0010)
//!   rzig bindcheck ... Mach-O images' bound pointer slots, as dyld will
//!                     load them (bindcheck.zig, b16 T2)
//!   patch, rzig patch  unified diffs by GNU patch's rules
//!                     (patch_applet.zig; linux and macOS install it for
//!                     R CMD only, wave 18 G7)
//!   curl              the next curl on PATH, but a prebuilt library's
//!                     URL refused while R CMD INSTALL runs
//!                     (curl_applet.zig; linux and macOS install it for
//!                     R CMD only, no-downloads ND-D10)
//!   sh, bash, sed,    the POSIX applets (applets/, MIT, std only): one
//!     awk, grep,      shell and the tools configure scripts and make
//!     find, cat, ...  recipes run, 82 names (applets/table.zig); after
//!                     rzig's own names, which no applet has. Windows'
//!                     build tools have rzig under these names in
//!                     usr/bin (kit.tsv's applets and launcher rows),
//!                     in place of busybox-w32's. `<any name> --rzig-applet NAME
//!                     [args...]` runs the applet NAME, as the shell
//!                     starts itself for a script
//!
//! zig-cc and zig-cxx answer `--print-prog-name=ar` and `=ranlib` with
//! rzig's own archiver beside them, which is how Go finds its archiver,
//! on Windows `=nm` and the other binutils with rzig's, and `=ld` with
//! the bare name (compiler.progName).
//!
//! gcc-ar and gcc-ranlib are the names Makeconf.win's LTO lines use
//! (feat-standalone-toolchain B43); Windows has those copies from phase 3.
//! ar and ranlib are the names CMake looks for beside the C compiler
//! before PATH (CMakeFindBinUtils): Windows has ar.exe and ranlib.exe
//! beside gcc.exe, R CMD config CC, where MinGW's were before phase 3.
//!
//! zig is found by find_zig.zig: ZIG_BIN, R_ZIG_TOOLCHAIN_ENV's bin, the
//! compilers group's zig/ in rzig's own directory, the environment's bin,
//! PATH, python3 -m ziglang (on Windows then python -m ziglang).
//! None: rzig names the compilers group and how to install it (groups.zig)
//! and exits 127. `<name> --rzig-check[=fortran|build-tools|extras|package|libs]`
//! checks a group's tools instead of compiling (check.zig): the install
//! preflight calls `=package` (patch 0009).
//!
//! build.zig installs it under those names into R_HOME/bin/toolchain, the
//! directory Makeconf names (Windows: gcc.exe and g++.exe, Makeconf.win's
//! $(BINPREF)gcc and g++, zig-fc.exe, its FC, zig-ar.exe and
//! zig-ranlib.exe, its AR and RANLIB, gcc-ar.exe and gcc-ranlib.exe, and
//! ar.exe and ranlib.exe for CMake). Windows has one more rzig, the build
//! tools' usr/bin/dlltool.exe, which rustc runs from PATH, built by the
//! toolchain build from these sources (zigbuild/toolchain/build.zig's
//! installDlltool; environment.zig's toolchain: it acts as
//! R_HOME/bin/toolchain's rzig).
//! On unix rzig replaces itself with the program it runs, zig or flang
//! (execve); on Windows it runs it and exits with its exit code. A
//! command of several steps (zig-fc's split) is run step by step on every
//! OS, rzig waiting for each, so it can remove the steps' objects after.
//! A macOS link (zig-cc, zig-cxx, zig-fc's) is waited for too, and its
//! output's binds then checked (bindcheck.zig, b16 T2): an image dyld
//! would load with a wrong pointer fails the link and is removed, as
//! does one that loads a shared libc++ (libcxx_guard.zig, M-16 c). zig
//! never sees ZIG_LIBCXX: rzig removes it from zig's environment
//! (conda-forge's shared libc++ switch, libcxx_guard.zig). Each zig gets
//! ZIG_GLOBAL_CACHE_DIR=<zig's global cache>/rzig-j1, a cache only rzig
//! fills, and a link's compiler_rt is built there single-job first, so
//! its names do not follow the CPU count (zig_cache.zig, M-20 a).
//!
//! The compilers own the compile environment (F3b): zig-cc and zig-cxx
//! add the include/ and lib/ (and, for a conda env on unix, an rpath into
//! lib/) of the environment R is installed in, which rzig finds from its
//! own path, and of R_ZIG_EXTRA_ENV; Makeconf's CPPFLAGS and LDFLAGS are
//! empty (environment.zig, compiler.zig). CONDA_PREFIX is never read.
//!
//! The on/off switches below (`=1`) follow one rule (onoff.zig, as R's
//! tools:::.rzig_on): on for 1, true or yes, in any case; off for unset,
//! empty, 0, false or no; any other value is off, with a warning naming
//! the variable. R_ZIG_ENV_RPATH has values of its own.
//!
//!   R_ZIG_EXTRA_ENV=<root>  one more environment to compile against: a
//!                      conda env's root, as an absolute path (rzig adds
//!                      /Library on Windows).
//!                      pixi.toml sets it to the pixi env for dev and test
//!                      runs; a standalone R plus an env of libraries is
//!                      the other use.
//!   R_ZIG_LIBS=<dir>   Windows (Rcmd_environ sets it: R's env's zig-libs,
//!                      also LOCAL_SOFT's and R_TOOLS_SOFT's default): a
//!                      caller's -I of it or below it becomes -idirafter,
//!                      as each environment's own zig-libs
//!                      (windows.demoteZigLibs): Makeconf.win's
//!                      LOCAL_CPPFLAGS never shadows zig's headers.
//!                      unix etc/Rcmd_environ sets it too (b16 T9); rzig
//!                      does not read it there.
//!   R_ZIG_ENV_LIBS=1   unix (ignored on Windows): compile against the
//!                      environments' libraries as through build 15: no
//!                      zig-libs, no iconv archive, and on linux gcc's
//!                      libstdc++ for C++ (envlibs.zig; b16 T9, B16-X1).
//!                      A library-wide setting (etc/Renviron.site,
//!                      ~/.Renviron).
//!   R_ZIG_TOOLCHAIN_ENV=<root>  the environment that holds the
//!                      toolchain, when it is not R's own (backlog L6): zig
//!                      and flang in its bin/ (Library/bin on Windows),
//!                      before the compilers group's; on linux libstdc++'s
//!                      headers in its lib/gcc. No headers or libraries for
//!                      packages (that is R_ZIG_EXTRA_ENV). make and cmake
//!                      stay PATH's; the check names its bin when they are
//!                      only there.
//!   R_ZIG_ENV_RPATH=0  links get no rpath into a conda env (R's own,
//!                      R_ZIG_EXTRA_ENV's), only its -L. =origin: only
//!                      $ORIGIN (macOS @loader_path) in its place: binaries
//!                      for the package repository, which must not name
//!                      the build machine's env and carry the libraries
//!                      they need beside their .so (repo/build-repo.R;
//!                      b14-l5; experimental).
//!   R_ZIG_MACHO_BINDCHECK=0  macOS: no bind check after a link
//!                      (bindcheck.zig, B16-D6). On when unset.
//!   R_ZIG_SYSTEM_LIBS  gone since build 18 (ENV-1 E3): set, the compilers
//!                      say once per command that it has no effect, and
//!                      name R_ZIG_ENV_LIBS and R_ZIG_EXTRA_ENV
//!                      (envlibs.removedSwitches).
//!   _LINK_             rzig puts /OPT:NOICF first in it for zig on every
//!                      Windows image link (zig-toolchain-core's NOICF
//!                      rule, lld's ICF off, finding 35); the caller's
//!                      words follow.
//!                      RZIG_TRACE shows it before zig's line, as
//!                      `_LINK_=<value> `; RZIG_PRINT_ARGV does not print
//!                      it, so dry runs cannot see it (verify-bundle.sh's
//!                      traced Windows link checks it).
//!   RZIG_TRACE=1       print the command rzig runs to stderr (one line,
//!                      shell-quoted, a response file's words in place of
//!                      its @file), then run it: R CMD INSTALL's log
//!                      then shows every flag rzig added. Not dlltool's,
//!                      whose stderr rustc reads as its failure (traces).
//!                      Under `rzig build`, the compiles and the link are
//!                      rzig's own children (tier1.zig, also tier 2's
//!                      `rzig t1`), so the line shows after the command
//!                      rzig build echoed, as under make. Before it:
//!                      `self <path>`, each
//!                      `environment <dir>` (`(conda)` or `(zig-libs)`
//!                      after it), and `cache <dir>`, rzig's
//!                      cache (cache.zig's root; `(none)` without one),
//!                      where the harnesses look for what it wrote.
//!   RZIG_KEEP_ROOT=1   rzig build: keep the build root (the plan, the
//!                      objects, the library) after the build, whatever
//!                      its exit: <out>/.rzig for a package; for R CMD
//!                      SHLIB a .rzig.<16 hex> beside the output, not in R's
//!                      session directory, which that R removes when it
//!                      exits [shlib-code-1]
//!
//! Test hooks (not for builds):
//!   RZIG_PRINT_ARGV=1  print what would run instead of running it: the
//!                      argv, one per line; for a command of several
//!                      steps each step's so, a line `&&` between two.
//!                      Side effects of preparing the call still happen
//!                      (ar's archive seed, asking flang and xcrun,
//!                      copying an archive to an .a name).
//!   RZIG_OS=linux|macos|windows  with RZIG_PRINT_ARGV only: apply that
//!                      OS's rewriting (what the shims' `uname -s` chose),
//!                      so every OS's branches can be checked from one
//!                      machine: the target's OS and the host's run-time
//!                      conventions (Ctx.native). Ignored otherwise.
//!   RZIG_XCRUN=<path>  with RZIG_PRINT_ARGV only: what to run in place of
//!                      /usr/bin/xcrun for the macOS SDK.
const std = @import("std");
const builtin = @import("builtin");
const mem = std.mem;
const Io = std.Io;
const Ctx = @import("Ctx.zig");
const stdio = @import("stdio.zig");
const compiler = @import("compiler.zig");
const core = @import("zig_toolchain_core");
const fortran = @import("fortran.zig");
const ar = @import("ar.zig");
const find_zig = @import("find_zig.zig");
const environment = @import("environment.zig");
const envlibs = @import("envlibs.zig");
const cache = @import("cache.zig");
const pkgbuild = @import("pkgbuild.zig");
const def = @import("def.zig");
const response = @import("response.zig");
const check = @import("check.zig");
const groups = @import("groups.zig");
const testutil = @import("testutil.zig");
const crash = @import("crash.zig");
const binutils = @import("binutils.zig");
const bindcheck = @import("bindcheck.zig");
const ziglibs = @import("ziglibs.zig");
const libs = @import("libs.zig");
const download = @import("download");
const libcxx_guard = @import("libcxx_guard.zig");
const zig_cache = @import("zig_cache.zig");
const patch_applet = @import("patch_applet.zig");
const curl_applet = @import("curl_applet.zig");
const applets = @import("applets/main.zig");

/// A crash never exits 3, rzig build's "needs make" (crash.zig).
pub const panic = crash.panic;
pub const debug = crash.debug;

const Tool = enum {
    cc,
    cxx,
    fc,
    ar,
    ranlib,
    nm,
    objdump,
    strip,
    dlltool,
    windres,
    as,

    fn fromName(name: []const u8) ?Tool {
        const map = std.StaticStringMap(Tool).initComptime(.{
            .{ "zig-cc", .cc },         .{ "gcc", .cc },
            .{ "zig-cxx", .cxx },       .{ "g++", .cxx },
            .{ "zig-fc", .fc },         .{ "zig-ar", .ar },
            .{ "zig-ranlib", .ranlib }, .{ "gcc-ar", .ar },
            .{ "gcc-ranlib", .ranlib }, .{ "ar", .ar },
            .{ "ranlib", .ranlib },     .{ "nm", .nm },
            .{ "objdump", .objdump },   .{ "strip", .strip },
            .{ "dlltool", .dlltool },   .{ "windres", .windres },
            .{ "as", .as },
        });
        return map.get(name);
    }

    /// The shim it stands for, in messages (zig-fc has no bash shim).
    fn shimName(t: Tool) []const u8 {
        return switch (t) {
            .cc => "zig-cc",
            .cxx => "zig-cxx",
            .fc => "zig-fc",
            .ar => "zig-ar",
            .ranlib => "zig-ranlib",
            .nm => "nm",
            .objdump => "objdump",
            .strip => "strip",
            .dlltool => "dlltool",
            .windres => "windres",
            .as => "as",
        };
    }
};

/// rzig's own commands, when it is started as itself (`rzig build`): never
/// through a compiler's name, where `build` could be a source file.
const Subcommand = enum {
    build,
    def,
    t1,
    config,
    bindcheck,
    @"zlib-pc",
    libs,
    patch,
    @"cross-install",

    fn fromName(name: []const u8) ?Subcommand {
        return std.meta.stringToEnum(Subcommand, name);
    }
};

const usage =
    \\usage: zig-cc|zig-cxx|zig-fc|zig-ar|zig-ranlib|gcc|g++|gcc-ar|gcc-ranlib|ar|ranlib [args...]
    \\       nm|objdump|strip|dlltool|windres|as [args...]   (Windows' binutils)
    \\       <one of those names> --rzig-check[=fortran|build-tools|extras|package|libs]
    \\       rzig <one of those names> [args...]
    \\       rzig build --pkg <dir> --out <dir> [options]   (rzig build --help)
    \\       rzig build --shlib --output <lib> [options] -- <file>...
    \\       rzig def -o <file>.def <object>|@<file>...
    \\       rzig config [options] [VAR]   (R CMD config)
    \\       rzig bindcheck [--tsv|--rows|--all] <file|dir>...   (Mach-O binds)
    \\       rzig zlib-pc   (zig-zlib's zlib.pc alone, for R_ZIG_ENV_LIBS: its directory)
    \\       rzig libs want|need|list|dir [...]   (the zig-libs cache: zig-* packages on demand, libs.zig)
    \\       patch|rzig patch [options] [file [patchfile]]   (patch --help)
    \\       curl [args...]   (linux, macOS: the next curl on PATH; prebuilt libraries refused in R CMD INSTALL)
    \\       sh|sed|awk|grep|find|cat|... [args...]   (the POSIX applets, applets/table.zig)
    \\       rzig --rzig-applet <applet> [args...]
    \\       rzig t1 --plan <plan.zon> --root <dir> --out <lib> [--object <o>]... [--c|--cxx <source>]... [-j N]
    \\       rzig cross-install --library=DIR [--native-library=DIR] <package>...   (a cross R's rzig)
    \\
;

pub fn main(init: std.process.Init) !u8 {
    const arena = init.arena.allocator();
    const io = init.io;
    const argv = try init.minimal.args.toSlice(arena);
    // one try of a download of the zig-libs cache (libs.zig), in a child
    // process of rzig itself (download.zig's `child`: a panic in zig's
    // HTTP client ends that try, not the install): `<rzig> --get <url>
    // <part>`, under rzig's own name or a tool's (gcc.exe on Windows),
    // never an applet's (whose arguments are a user's)
    if (argv.len > 0 and (Tool.fromName(toolName(argv[0])) != null or mem.eql(u8, toolName(argv[0]), "rzig")))
        if (download.child(arena, io, init.environ_map, argv)) |code| return code;
    var args: []const []const u8 = argv;
    if (args.len == 0) {
        std.debug.print("{s}", .{usage});
        return 2;
    }

    const arg0 = args[0];
    // A fixed address space for zig when the build asks for reproducible
    // output, SOURCE_DATE_EPOCH set and not empty (release builds set it,
    // everyday builds do not): zig-toolchain-core's address_space (libs
    // S8-F59, W19-ASLR2). zig 0.17.1's register choice depends on
    // addresses for some inputs. Linux only; the flag passes to every
    // program rzig execs or spawns, zig and flang, in every mode
    // (`rzig build` too). A refusal (seccomp) leaves ASLR on.
    _ = core.address_space.apply(init.environ_map.get("SOURCE_DATE_EPOCH"));
    // `PROGRAM --rzig-applet NAME [ARG]...`: the POSIX applet NAME, whatever
    // this program is called (applets/main.zig; the applets' shell starts
    // itself so for a script that is a command, Ctx.self)
    if (args.len >= 2 and mem.eql(u8, args[1], applets.flag)) return (try applets.runNamed(init, args)).?;
    // patch: the applet by its name (patch_applet.zig)
    if (mem.eql(u8, toolName(arg0), "patch")) return patch_applet.run(io, arena, init.environ_map, arg0, args[1..]);
    // curl, linux and macOS: the refusing one by its name (curl_applet.zig)
    if (builtin.os.tag != .windows and mem.eql(u8, toolName(arg0), "curl")) return curl_applet.run(io, arena, init.environ_map, args[1..]);
    // the name without directory or extension (gcc.exe is gcc)
    var tool = Tool.fromName(toolName(args[0]));
    // R on Windows starts programs by the 8.3 short form of their path
    // (system(), system2()), and g++.exe has a short name of its own
    // (G__~1.EXE: + is no 8.3 character), so argv[0] names no tool there:
    // R CMD INSTALL's `g++ --version` printed this usage and every C++ log
    // said `using C++ compiler: 'NA'` (stress round 1, R1). The long form
    // of this binary's path names it (zig-ranlib.exe's ZIG-RA~1.EXE too).
    if (tool == null and builtin.os.tag == .windows) {
        if (selfExe(io, arena, arg0)) |p| tool = Tool.fromName(toolName(p));
    }
    // rzig's own names first, then the POSIX applets' (sh, sed, awk, grep,
    // find, coreutils: applets/, Windows' build tools usr/bin): no applet
    // has a name of rzig's, and patch and curl stay their own files. On
    // Windows without case or .exe, an 8.3 name as its long form
    // (applet.nameFor).
    if (tool == null) if (try applets.runNamed(init, args)) |status| return status;
    if (tool == null and args.len > 1) {
        if (Subcommand.fromName(args[1])) |sub| {
            var ctx: Ctx = .{
                .io = io,
                .arena = arena,
                .env = init.environ_map,
                .name = "rzig",
                .self_exe = selfExe(io, arena, arg0),
            };
            return switch (sub) {
                .build => pkgbuild.run(&ctx, args[2..]),
                .def => def.run(&ctx, args[2..]),
                .t1 => @import("tier1.zig").run(&ctx, args[2..]),
                .config => @import("config.zig").run(&ctx, args[2..]),
                .bindcheck => bindcheck.run(&ctx, args[2..]),
                .@"zlib-pc" => ziglibs.zlibPcRun(&ctx),
                .libs => libs.run(&ctx, args[2..]),
                .patch => patch_applet.run(io, arena, init.environ_map, "patch", args[2..]),
                .@"cross-install" => @import("cross_install.zig").run(&ctx, args[2..]),
            };
        }
        tool = Tool.fromName(toolName(args[1]));
        args = args[1..];
    }
    const t = tool orelse {
        std.debug.print("{s}", .{usage});
        return 2;
    };

    const env = init.environ_map;
    var ctx: Ctx = .{
        .io = io,
        .arena = arena,
        .env = env,
        .name = t.shimName(),
        .self_exe = selfExe(io, arena, arg0),
        .quiet = quiet(t),
    };
    const dry_run = ctx.on("RZIG_PRINT_ARGV");
    ctx.dry_run = dry_run;
    if (dry_run) {
        // the target's OS, and the host's with it: rzig built on and for
        // that OS, as on the six platforms (Ctx.native)
        if (env.get("RZIG_OS")) |v| ctx.native(std.meta.stringToEnum(Ctx.Os, v) orelse {
            std.debug.print("rzig: RZIG_OS must be linux, macos or windows, not '{s}'\n", .{v});
            return 2;
        });
        if (env.get("RZIG_XCRUN")) |v| ctx.xcrun = v;
    }
    // a variable rzig no longer reads, set: what replaces it, once
    // (envlibs.removedSwitches; ENV-1 E3)
    if (t == .cc or t == .cxx or t == .fc) envlibs.removedSwitches(&ctx);

    const caller = args[1..];
    if (caller.len == 1) {
        const kind = check.parse(caller[0], t == .fc) catch {
            std.debug.print("{s}: {s} checks the compilers (no value), fortran, build-tools, extras, package or libs, not '{s}'\n", .{ ctx.name, check.flag, caller[0] });
            return 2;
        };
        if (kind) |k| {
            const r = try check.run(&ctx, k);
            if (r.code == 0) try printLine(io, .stdout(), ctx.name, r.line);
            if (r.code == 0) if (r.path) |p| stdio.writeAll(io, .stdout(), try ctx.fmt(libs.path_line ++ "{s}\n", .{p})) catch return 1;
            if (r.code == 0) if (r.tools_soft) |p| stdio.writeAll(io, .stdout(), try ctx.fmt(libs.tools_soft_line ++ "{s}\n", .{p})) catch return 1;
            return r.code;
        }
    }
    // `--print-prog-name=ar|ranlib|ld|...`, Go's question: rzig's own archiver,
    // before any zig run or trace line, as Go reads stderr too
    // (compiler.progName)
    if (t == .cc or t == .cxx) if (try compiler.progName(&ctx, caller)) |p| {
        stdio.writeAll(io, .stdout(), try ctx.fmt("{s}\n", .{p})) catch return 1;
        return 0;
    };
    // zig, found first. zig-fc's compiles run flang alone, so a missing
    // zig stops only a command that runs zig (below).
    ctx.zig = if (try find_zig.find(&ctx)) |z| z.argv else null;
    // nm, objdump and strip run here; strip's archives through zig ar.
    // The binutils take `@file` for the words in it, as GNU's (libiberty's
    // expandargv) do; a file that cannot be read stays a word.
    const bu_args: []const []const u8 = switch (t) {
        .nm, .objdump, .strip, .dlltool, .windres, .as => try response.expand(&ctx, caller),
        else => caller,
    };
    switch (t) {
        .nm, .objdump => {
            var out: std.ArrayList(u8) = .empty;
            const code = if (t == .nm) try binutils.nm(&ctx, bu_args, &out) else try binutils.objdump(&ctx, bu_args, &out);
            stdio.writeAll(io, .stdout(), out.items) catch return 1;
            return code;
        },
        .strip => return binutils.strip(&ctx, bu_args),
        else => {},
    }
    // windres' depfile (meson asks for one), written from zig rc's list
    // once zig rc has run (binutils.Depfile)
    var depfile: ?binutils.Depfile = null;
    const cmd: Ctx.Command = switch (t) {
        // linux C++ with no libstdc++ headers or runtime: 127, after the
        // compilers group's text (libstdcxx.zig); a caller's target of
        // another platform: 1, after its message (rust.zig)
        // a wasm target with no Emscripten: 127, after emscripten.zig's text
        .cc, .cxx => compiler.command(&ctx, if (t == .cc) .c else .cxx, caller) catch |err| switch (err) {
            error.NoLibstdcxx, error.NoEmscripten => return 127,
            error.OtherPlatform => return 1,
            else => |e| return e,
        },
        // no flang: 127, as a shell gives for a command it cannot find
        .fc => fortran.command(&ctx, caller) catch |err| switch (err) {
            error.NoFlang, error.NoLibstdcxx, error.NoEmscripten => return 127,
            error.OtherPlatform => return 1,
            else => |e| return e,
        },
        .ar => .{ .zig = try ar.argv(&ctx, caller) },
        .ranlib => .{ .zig = try mem.concat(arena, []const u8, &.{ &.{"ranlib"}, caller }) },
        .dlltool, .windres, .as => .{
            .zig = (switch (t) {
                .dlltool => binutils.dlltoolArgv(&ctx, bu_args),
                .windres => if (binutils.windres(&ctx, bu_args)) |w| blk: {
                    depfile = w.depfile;
                    break :blk w.argv;
                } else |err| err,
                else => binutils.asArgv(&ctx, bu_args),
            }) catch |err| switch (err) {
                // --version printed its line; anything else, why it stopped
                error.Usage => return if (bu_args.len == 1 and mem.eql(u8, bu_args[0], "--version")) 0 else 1,
                else => |e| return e,
            },
        },
        .nm, .objdump, .strip => unreachable,
    };
    // zig, when the command is zig's (a flang command needs none)
    var blocks: std.ArrayList(Block) = .empty;
    switch (cmd) {
        .program => |p| try blocks.append(arena, .{ .argv = p, .zig = false }),
        .zig => |z| try blocks.append(arena, .{ .argv = z, .zig = true }),
        .steps => |st| for (st.steps) |step| try blocks.append(arena, switch (step) {
            .program => |p| .{ .argv = p, .zig = false },
            .zig => |z| .{ .argv = z, .zig = true },
        }),
    }
    var prepared = false;
    // conda-forge's ZIG_LIBCXX never reaches zig (libcxx_guard.zig;
    // register M-16 c)
    var libcxx_unset = false;
    // and every zig its own global cache, keyed by single job
    // (zig_cache.zig; register M-20 a)
    var zig_cache_dir: ?[]const u8 = null;
    for (blocks.items) |*b| {
        if (!b.zig) continue;
        // no zig: 127, as a shell gives for a command it cannot find,
        // before any step runs
        const zig = ctx.zig orelse {
            try groups.report(&ctx, groups.no_zig, .compilers);
            return 127;
        };
        if (!prepared) {
            libcxx_unset = libcxx_guard.unset(&ctx);
            zig_cache_dir = try zig_cache.apply(&ctx);
        }
        prepared = true;
        b.argv = try mem.concat(arena, []const u8, &.{ zig, b.argv });
    }

    if (dry_run) return printArgv(io, .stdout(), blocks.items);
    if (traces(&ctx, t)) {
        // what the environment rule saw: this binary's path, and the
        // environments it chose (environment.zig)
        ctx.warn("self {s}", .{ctx.self_exe orelse "(unknown)"});
        for (try environment.list(&ctx)) |e| ctx.warn("environment {s}{s}", .{ e.dir, if (e.conda) " (conda)" else if (e.zig_libs) " (zig-libs)" else "" });
        // the switch (envlibs.zig), when it changes anything (b16 T9)
        if (envlibs.on(&ctx)) ctx.warn("note: {s} on: no zig-libs{s}", .{ envlibs.variable, if (ctx.target.os == .linux) ", C++ with libstdc++" else "" });
        if (ctx.target.os == .windows and ctx.on(envlibs.variable)) ctx.warn("note: {s} is ignored on Windows", .{envlibs.variable});
        // and its cache: an empty cache where a harness looks says
        // nothing unless this is the directory (verify-helpers.sh's
        // rzig_cache_odd)
        const cache_root = cache.root(&ctx) catch |err| switch (err) {
            error.NoCacheHome => "(none)",
            else => |e| return e,
        };
        ctx.warn("cache {s}", .{cache_root});
        if (libcxx_unset) ctx.warn("note: {s} unset for zig (register M-16)", .{libcxx_guard.variable});
        for (blocks.items) |b| {
            // the variables rzig set for zig (the core's _LINK_, compiler.sharedRules)
            var set: []const u8 = "";
            if (b.zig) for (ctx.env_set.items) |n| {
                set = try ctx.fmt("{s}{s}={f} ", .{ set, n, shellQuoted(env.get(n) orelse "") });
            };
            // a response file's words in its place, as zig reads it: rzig
            // build's links name their objects in one (response.zig), and
            // the line shows them as make's link does
            ctx.warn("{s}{f}", .{ set, shellCommand(try response.expand(&ctx, b.argv)) });
        }
    }
    // a link's compiler_rt, built single-job into that cache first
    if (zig_cache_dir) |d| if (t == .cc or t == .cxx or t == .fc) {
        const words: ?[]const []const u8 = switch (cmd) {
            .zig => |z| z,
            .steps => |st| lastZig(st.steps),
            .program => null,
        };
        if (words) |w| zig_cache.prewarm(&ctx, ctx.zig.?, w, d, traces(&ctx, t));
    };
    const zig_env = libcxx_unset or ctx.env_set.items.len > 0;
    if (depfile) |d| {
        // spawned, not exec'd: the rule is written after
        const code = spawnWait(&ctx, blocks.items[0].argv, if (zig_env) env else null);
        if (code != 0) {
            Io.Dir.cwd().deleteFile(io, d.json) catch {};
            return code;
        }
        return binutils.writeDepfile(&ctx, d);
    }
    // macOS: a link spawned and waited for, then its output's binds
    // checked (bindcheck.zig, b16 T2): exec would leave no one to check
    if (ctx.target.os == .macos and (t == .cc or t == .cxx or t == .fc)) {
        const words: ?[]const []const u8 = switch (cmd) {
            .zig => |z| z,
            .steps => |st| lastZig(st.steps),
            .program => null,
        };
        // and a package link that took zig-libs archives: their names cut
        // from its exports (ziglibs.hideMachoExports; wave 17, M3 b), as
        // linux's version script keeps them local, before the check.
        // Every link is waited for: an image that loads a shared libc++
        // fails it (libcxx_guard.afterLink, M-16 c), the bind check or not.
        if (words) |w| if (try bindcheck.linkOutput(&ctx, w)) |out| {
            const drop = if (envlibs.on(&ctx)) null else try ziglibs.machoDropList(&ctx, w[1..]);
            const checked = bindcheck.enabled(&ctx);
            const code = switch (cmd) {
                .steps => |st| runSteps(&ctx, blocks.items, st.tmp, if (zig_env) env else null),
                else => spawnWait(&ctx, blocks.items[0].argv, if (zig_env) env else null),
            };
            if (code != 0) return code;
            if (libcxx_guard.afterLink(&ctx, out) != 0) return 1;
            if (drop) |d| if (ziglibs.hideMachoExports(&ctx, out, d, traces(&ctx, t)) != 0) return 1;
            return if (checked) bindcheck.afterLink(&ctx, out, traces(&ctx, t)) else 0;
        };
    }
    return switch (cmd) {
        .steps => |st| runSteps(&ctx, blocks.items, st.tmp, if (zig_env) env else null),
        else => run(&ctx, blocks.items[0].argv, if (zig_env) env else null),
    };
}

/// zig's arguments of the last zig step: a split's link.
fn lastZig(steps: []const Ctx.Step) ?[]const []const u8 {
    var i = steps.len;
    while (i > 0) {
        i -= 1;
        switch (steps[i]) {
            .zig => |z| return z,
            .program => {},
        }
    }
    return null;
}

/// Whether rzig writes nothing to stderr for `t` but what stops the
/// command: dlltool's. rustc takes any stderr of dlltool as its failure
/// ("dlltool returns '0' on failure, so check for error output instead",
/// rustc's archive.rs), so a line there stops every raw-dylib import
/// library of a windows-gnu crate: RZIG_TRACE's (b15-langs Q2 A, F16),
/// and the warning of an R_ZIG_TOOLCHAIN_ENV that names no directory
/// (find_zig asks for it before every command; final review RZ-1), which
/// a C compile only prints. ctx.quiet keeps those warnings to itself.
fn quiet(t: Tool) bool {
    return t == .dlltool;
}

/// Whether RZIG_TRACE prints the command `t` runs: not for a quiet one.
fn traces(ctx: *Ctx, t: Tool) bool {
    return !quiet(t) and ctx.on("RZIG_TRACE");
}

/// One command rzig runs or prints: its argv, and whether it is zig's,
/// the only kind the variables rzig sets for zig are for.
const Block = struct { argv: []const []const u8, zig: bool };

/// `argv` as one shell command line, for RZIG_TRACE.
fn shellCommand(argv: []const []const u8) std.fmt.Alt([]const []const u8, struct {
    fn f(xs: []const []const u8, w: *Io.Writer) Io.Writer.Error!void {
        for (xs, 0..) |x, i| try w.print("{s}{f}", .{ if (i == 0) "" else " ", shellQuoted(x) });
    }
}.f) {
    return .{ .data = argv };
}

/// One word for a POSIX shell: as is when it needs no quoting, else in
/// single quotes (a quote inside as '\'').
fn shellQuoted(x: []const u8) std.fmt.Alt([]const u8, struct {
    fn f(s: []const u8, w: *Io.Writer) Io.Writer.Error!void {
        const plain = s.len > 0 and for (s) |c| {
            if (!(std.ascii.isAlphanumeric(c) or mem.findScalar(u8, "%+,-./:=@_", c) != null)) break false;
        } else true;
        if (plain) return w.writeAll(s);
        try w.writeByte('\'');
        for (s) |c| if (c == '\'') try w.writeAll("'\\''") else try w.writeByte(c);
        try w.writeByte('\'');
    }
}.f) {
    return .{ .data = x };
}

/// A tool name from argv[0] (or rzig's first argument): the base name,
/// without `.exe`.
fn toolName(arg: []const u8) []const u8 {
    const base = std.fs.path.basename(arg);
    if (base.len > 4 and std.ascii.eqlIgnoreCase(base[base.len - 4 ..], ".exe")) return base[0 .. base.len - 4];
    return base;
}

/// This binary's path, for environment.zig: the OS's answer (symlinks
/// resolved), else argv[0] when it is a path. `/` separators throughout,
/// as the shims' `${BASH_SOURCE[0]//\\//}`.
fn selfExe(io: Io, arena: mem.Allocator, arg0: []const u8) ?[]const u8 {
    const p: []const u8 = std.process.executablePathAlloc(io, arena) catch blk: {
        if (mem.findAny(u8, arg0, if (builtin.os.tag == .windows) "/\\" else "/") == null) return null;
        break :blk arg0;
    };
    if (builtin.os.tag != .windows) return p;
    // R starts programs on Windows by the 8.3 short form of the whole path
    // (system()/system2(): .../lib/R/bin/TOOLCH~1/gcc.exe), which the
    // environment rule's /lib/R/bin/toolchain suffix would not match:
    // expand it to the long form first (found on kappa, 2026-10-02: the
    // conda package's test called gcc.exe that way; Zig's realpath keeps
    // the short names).
    const long = longPathName(arena, p) orelse p;
    return mem.replaceOwned(u8, arena, long, "\\", "/") catch null;
}

extern "kernel32" fn GetLongPathNameW(short: [*:0]const u16, long: [*]u16, len: u32) callconv(.winapi) u32;

/// Windows: `p` with every 8.3 short component in its long form, or null.
fn longPathName(arena: mem.Allocator, p: []const u8) ?[]const u8 {
    const w = std.unicode.utf8ToUtf16LeAllocZ(arena, p) catch return null;
    const buf = arena.alloc(u16, 32768) catch return null;
    const n = GetLongPathNameW(w.ptr, buf.ptr, @intCast(buf.len));
    if (n == 0 or n > buf.len) return null;
    return std.unicode.utf16LeToUtf8Alloc(arena, buf[0..n]) catch null;
}

/// RZIG_PRINT_ARGV's output, to `out_file` (main's: stdout). Through a
/// streaming writer, which writes at the file's own offset, as `echo`
/// does: the positional one (File.writer) writes from offset 0 of a
/// regular file, over whatever the shell had written to it before, as in
/// `{ echo x; zig-cc ...; } > file` (E4, fix-rzig-baseline-cpu's
/// follow-ups). On Windows that write also left the shared handle's file
/// pointer after the argv, so later output to the same redirect
/// overwrote what followed (kappa, 2026-10-08).
/// Each block's argv, one per line, a line `&&` between two blocks (the
/// shell's "then", which no argument rzig prints alone can be).
fn printArgv(io: Io, out_file: Io.File, blocks: []const Block) !u8 {
    var buf: [4096]u8 = undefined;
    var w: stdio.Writer = .init(io, out_file, &buf);
    const out = &w.interface;
    for (blocks, 0..) |b, i| {
        if (i > 0) try out.writeAll("&&\n");
        for (b.argv) |x| try out.print("{s}\n", .{x});
    }
    try out.flush();
    return 0;
}

/// The check mode's line: `<name>: <line>`, on stdout (main's).
fn printLine(io: Io, out_file: Io.File, name: []const u8, line: []const u8) !void {
    var buf: [4096]u8 = undefined;
    var w: stdio.Writer = .init(io, out_file, &buf);
    try w.interface.print("{s}: {s}\n", .{ name, line });
    try w.interface.flush();
}

/// Exit codes as the shell gives for a command it cannot run: 127 not
/// found, 126 found but not runnable.
fn run(ctx: *Ctx, argv: []const []const u8, env: ?*const std.process.Environ.Map) u8 {
    if (builtin.os.tag == .windows) {
        // No exec on Windows: run zig (or flang) with our standard handles
        // and pass its exit code on, as the forwarder did. The command
        // line is quoted by std (Microsoft's argv rules), so arguments
        // with embedded quotes, -DX='"a.h"', arrive intact (F7.7).
        var child = std.process.spawn(ctx.io, .{ .argv = argv, .environ_map = env }) catch |err| return cannotRun(ctx, argv[0], err);
        // what it wrote that nobody keeps (windows.implib), once it is done
        defer for (ctx.discard.items) |p| Io.Dir.cwd().deleteFile(ctx.io, p) catch {};
        const term = child.wait(ctx.io) catch |err| {
            ctx.warn("waiting for {s}: {t}", .{ argv[0], err });
            return 1;
        };
        return switch (term) {
            .exited => |code| code,
            else => 1,
        };
    }
    const err = std.process.replace(ctx.io, .{ .argv = argv, .environ_map = env });
    return cannotRun(ctx, argv[0], err);
}

/// A command of several steps (zig-fc's split): `tmp` created, then each
/// step spawned and waited for, on unix too (exec would leave no one to
/// remove the objects), until one fails; then `tmp` and ctx.discard
/// removed, whatever happened. The exit code is the failing step's: its
/// own, 128+n for one killed by signal n on unix (the shell's, and what a
/// single exec'd command gives; Cc15), 1 for another end on Windows, as
/// run has it; cannotRun's for a step that would not start. `env` is for
/// zig's steps only (the variables rzig sets for zig).
fn runSteps(ctx: *Ctx, blocks: []const Block, tmp: []const u8, env: ?*const std.process.Environ.Map) u8 {
    defer for (ctx.discard.items) |p| Io.Dir.cwd().deleteFile(ctx.io, p) catch {};
    Io.Dir.cwd().createDirPath(ctx.io, tmp) catch |err| {
        ctx.warn("cannot create {s}: {t}", .{ tmp, err });
        return 1;
    };
    defer Io.Dir.cwd().deleteTree(ctx.io, tmp) catch |err| ctx.warn("cannot remove {s}: {t}", .{ tmp, err });
    for (blocks) |b| {
        const code = spawnWait(ctx, b.argv, if (b.zig) env else null);
        if (code != 0) return code;
    }
    return 0;
}

/// `argv` spawned and waited for: its exit code, 128+n for one killed by
/// signal n on unix, 1 for another end; cannotRun's when it would not
/// start.
fn spawnWait(ctx: *Ctx, argv: []const []const u8, env: ?*const std.process.Environ.Map) u8 {
    var child = std.process.spawn(ctx.io, .{ .argv = argv, .environ_map = env }) catch |err| return cannotRun(ctx, argv[0], err);
    const term = child.wait(ctx.io) catch |err| {
        ctx.warn("waiting for {s}: {t}", .{ argv[0], err });
        return 1;
    };
    return switch (term) {
        .exited => |c| c,
        .signal => |sig| if (builtin.os.tag == .windows) 1 else 128 +| @as(u8, @truncate(@backingInt(sig))),
        else => 1,
    };
}

fn cannotRun(ctx: *Ctx, cmd: []const u8, err: anyerror) u8 {
    ctx.warn("cannot run {s}: {t}", .{ cmd, err });
    return switch (err) {
        error.FileNotFound, error.NotDir => 127,
        else => 126,
    };
}

test toolName {
    try std.testing.expectEqualStrings("gcc", toolName("C:/env/Library/lib/R/bin/toolchain/gcc.exe"));
    try std.testing.expectEqualStrings("g++", toolName("g++.EXE"));
    try std.testing.expectEqualStrings("zig-cc", toolName("/p/lib/R/bin/toolchain/zig-cc"));
    try std.testing.expectEqualStrings("zig-cc.sh", toolName("zig-cc.sh"));
    try std.testing.expect(Tool.fromName(toolName("x/g++.exe")) == .cxx);
    try std.testing.expect(Tool.fromName(toolName("rzig")) == null);
    // every name build.zig installs (installRzig)
    for ([_][]const u8{ "zig-cc", "gcc.exe" }) |n| try std.testing.expect(Tool.fromName(toolName(n)) == .cc);
    for ([_][]const u8{ "zig-cxx", "g++.exe" }) |n| try std.testing.expect(Tool.fromName(toolName(n)) == .cxx);
    for ([_][]const u8{ "zig-fc", "zig-fc.exe", "C:/env/Library/lib/R/bin/toolchain/zig-fc.EXE" }) |n| try std.testing.expect(Tool.fromName(toolName(n)) == .fc);
    // Makeconf.win's AR and RANLIB (B43): zig-ar.exe and zig-ranlib.exe
    for ([_][]const u8{ "zig-ar", "zig-ar.exe", "C:/env/Library/lib/R/bin/toolchain/zig-ar.exe" }) |n| try std.testing.expect(Tool.fromName(toolName(n)) == .ar);
    for ([_][]const u8{ "zig-ranlib", "zig-ranlib.exe", "C:/env/Library/lib/R/bin/toolchain/zig-ranlib.EXE" }) |n| try std.testing.expect(Tool.fromName(toolName(n)) == .ranlib);
    // Makeconf.win's LTO names (B43): zig-ar and zig-ranlib, in messages too
    for ([_][]const u8{ "gcc-ar", "gcc-ar.exe", "C:/env/Library/lib/R/bin/toolchain/gcc-ar.EXE" }) |n| try std.testing.expect(Tool.fromName(toolName(n)) == .ar);
    for ([_][]const u8{ "gcc-ranlib", "gcc-ranlib.exe" }) |n| try std.testing.expect(Tool.fromName(toolName(n)) == .ranlib);
    try std.testing.expectEqualStrings("zig-ar", Tool.fromName("gcc-ar").?.shimName());
    try std.testing.expectEqualStrings("zig-ranlib", Tool.fromName("gcc-ranlib").?.shimName());
    // ar.exe and ranlib.exe, what CMake finds beside gcc.exe: zig-ar and zig-ranlib too
    for ([_][]const u8{ "ar.exe", "C:/env/Library/lib/R/bin/toolchain/ar.EXE" }) |n| try std.testing.expect(Tool.fromName(toolName(n)) == .ar);
    for ([_][]const u8{ "ranlib.exe", "C:/env/Library/lib/R/bin/toolchain/ranlib.exe" }) |n| try std.testing.expect(Tool.fromName(toolName(n)) == .ranlib);
    // gcc-nm is not (B43-2): the LTO block's name for a file that does
    // not ship; nm and the other binutils are rzig's (binutils.zig)
    for ([_][]const u8{ "gcc-nm", "gcc-nm.exe" }) |n| try std.testing.expect(Tool.fromName(toolName(n)) == null);
    for ([_][]const u8{ "nm", "nm.exe", "objdump.exe", "strip.exe", "dlltool.exe", "windres.exe", "as.exe" }, [_]Tool{ .nm, .nm, .objdump, .strip, .dlltool, .windres, .as }) |n, want| try std.testing.expect(Tool.fromName(toolName(n)) == want);
    // no other Fortran name: FC is zig-fc, flang and gfortran stay themselves
    for ([_][]const u8{ "flang", "gfortran.exe", "zig-f77" }) |n| try std.testing.expect(Tool.fromName(toolName(n)) == null);
    // 8.3 short names name no tool; the long path does (R1, Windows only)
    for ([_][]const u8{ "C:/env/Library/lib/R/bin/TOOLCH~1/G__~1.EXE", "GCC~1.EXE", "ZIG-RA~1.EXE" }) |n| try std.testing.expect(Tool.fromName(toolName(n)) == null);
}

test printArgv {
    const io = std.testing.io;
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    // `{ echo first; RZIG_PRINT_ARGV=1 zig-cc -c a.c; } > out`: one open
    // file, its offset past what the shell wrote
    const file = try tmp.dir.createFile(io, "out", .{});
    defer file.close(io);
    var w = file.writerStreaming(io, &.{});
    try w.interface.writeAll("first\n");
    try std.testing.expectEqual(0, try printArgv(io, file, &.{.{ .argv = &.{ "/z/zig", "cc", "-c", "a.c" }, .zig = true }}));
    try std.testing.expectEqual(0, try printArgv(io, file, &.{.{ .argv = &.{"ranlib"}, .zig = false }}));
    const got = try tmp.dir.readFileAlloc(io, "out", arena.allocator(), .limited(4096));
    try std.testing.expectEqualStrings(
        "first\n/z/zig\ncc\n-c\na.c\nranlib\n",
        got,
    );
}

test "printArgv: a split's steps, `&&` between them (Cc6)" {
    const io = std.testing.io;
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const blocks = [_]Block{
        .{ .argv = &.{ "/tc/flang/bin/flang", "-c", "a.f90", "-o", "/t/rzig-fc-dryrun/0-a.o" }, .zig = false },
        .{ .argv = &.{ "/tc/flang/bin/flang", "-c", "b.f90", "-o", "/t/rzig-fc-dryrun/1-b.o" }, .zig = false },
        .{ .argv = &.{ "/z/zig", "cc", "-o", "p", "/t/rzig-fc-dryrun/0-a.o", "/t/rzig-fc-dryrun/1-b.o" }, .zig = true },
    };
    {
        const file = try tmp.dir.createFile(io, "plain", .{});
        defer file.close(io);
        _ = try printArgv(io, file, &blocks);
    }
    const flang_part = "/tc/flang/bin/flang\n-c\na.f90\n-o\n/t/rzig-fc-dryrun/0-a.o\n&&\n/tc/flang/bin/flang\n-c\nb.f90\n-o\n/t/rzig-fc-dryrun/1-b.o\n&&\n";
    const zig_part = "/z/zig\ncc\n-o\np\n/t/rzig-fc-dryrun/0-a.o\n/t/rzig-fc-dryrun/1-b.o\n";
    try std.testing.expectEqualStrings(flang_part ++ zig_part, try tmp.dir.readFileAlloc(io, "plain", arena.allocator(), .limited(4096)));
}

test "runSteps: the first failing step's code, 128+n for a signal, no later step, tmp removed" {
    if (builtin.os.tag == .windows) return error.SkipZigTest; // /bin/sh stand-ins
    var f: testutil.Fixture = undefined;
    try f.init(.linux);
    defer f.deinit();
    const c = &f.ctx;
    const later = f.path("later-ran");
    const touch_later: Block = .{ .argv = &.{ "/bin/sh", "-c", f.fmt(": > '{s}'", .{later}) }, .zig = false };
    const cases = [_]struct { first: Block, code: u8 }{
        .{ .first = .{ .argv = &.{ "/bin/sh", "-c", "exit 0" }, .zig = false }, .code = 0 },
        .{ .first = .{ .argv = &.{ "/bin/sh", "-c", "exit 3" }, .zig = false }, .code = 3 },
        .{ .first = .{ .argv = &.{ "/bin/sh", "-c", "kill -TERM $$" }, .zig = false }, .code = 143 },
        .{ .first = .{ .argv = &.{f.path("no-such-program")}, .zig = false }, .code = 127 },
    };
    for (cases) |case| {
        const tmp = f.path("t/rzig-fc-x");
        // the step sees its directory, and leaves an object in it
        const in_tmp: Block = .{ .argv = &.{ "/bin/sh", "-c", f.fmt("test -d '{s}' && : > '{s}/0-a.o'", .{ tmp, tmp }) }, .zig = false };
        try std.testing.expectEqual(case.code, runSteps(c, &.{ in_tmp, case.first, touch_later }, tmp, null));
        try std.testing.expect(!c.exists(tmp));
        try std.testing.expectEqual(case.code == 0, c.exists(later));
        Io.Dir.cwd().deleteFile(c.io, later) catch {};
    }
    _ = f.takeWarnings();
    // ctx.discard is removed after the steps too
    try f.touch("x.rzig.lib");
    try c.discard.append(c.arena, f.path("x.rzig.lib"));
    try std.testing.expectEqual(0, runSteps(c, &.{touch_later}, f.path("t/rzig-fc-y"), null));
    try std.testing.expect(!c.exists(f.path("x.rzig.lib")));
}

test shellCommand {
    var buf: [256]u8 = undefined;
    const s = try std.fmt.bufPrint(&buf, "{f}", .{shellCommand(&.{ "/z/zig", "cc", "-DX=\"a b\"", "it's", "", "-I/a b", "-Wl,-rpath,/e/lib" })});
    try std.testing.expectEqualStrings("/z/zig cc '-DX=\"a b\"' 'it'\\''s' '' '-I/a b' -Wl,-rpath,/e/lib", s);
}

test {
    _ = @import("cmdline.zig");
    _ = @import("emscripten.zig");
    _ = @import("targets.zig");
    // the build's macOS signing tool (build.zig), tested here
    _ = @import("adhoc_sign.zig");
    _ = binutils;
    _ = @import("cache.zig");
    _ = @import("archives.zig");
    _ = @import("dso_fini.zig");
    _ = @import("cfguard.zig");
    _ = @import("clear_cache.zig");
    _ = @import("darwin.zig");
    _ = @import("target.zig");
    _ = @import("windows.zig");
    _ = @import("environment.zig");
    _ = @import("prefix_map.zig");
    _ = @import("flang_rt.zig");
    _ = @import("makefile.zig");
    _ = @import("shellwords.zig");
    _ = response;
    _ = @import("pkgplan.zig");
    _ = pkgbuild;
    _ = @import("tier1.zig");
    _ = @import("config.zig");
    _ = stdio;
    _ = def;
    _ = check;
    _ = groups;
    _ = compiler;
    _ = fortran;
    _ = ar;
    _ = find_zig;
    _ = @import("libstdcxx.zig");
    _ = @import("rust.zig");
    _ = Ctx;
    _ = @import("onoff.zig");
    _ = bindcheck;
    _ = envlibs;
    _ = @import("ziglibs.zig");
    _ = @import("libs.zig");
    _ = @import("conda.zig");
    _ = @import("libs_tables.zig");
    _ = libcxx_guard;
    _ = zig_cache;
    _ = patch_applet;
    _ = curl_applet;
    _ = @import("cross_install.zig");
    _ = @import("built.zig");
}

test "no applet has a name of rzig's: rzig's names come first, then the applets'" {
    const table = @import("applets/table.zig");
    for (table.entries) |e| {
        try std.testing.expect(Tool.fromName(e.name) == null);
        try std.testing.expect(Subcommand.fromName(e.name) == null);
        try std.testing.expect(!mem.eql(u8, e.name, "patch"));
        try std.testing.expect(!mem.eql(u8, e.name, "curl"));
    }
    // and what the build tools keep elsewhere: busybox-w32's archivers
    // and patch (kit.tsv's archivers row), make and cygpath
    for ([_][]const u8{ "tar", "gzip", "gunzip", "zcat", "uncompress", "xz", "unzip", "patch", "cygpath", "make" }) |n|
        try std.testing.expect(table.find(n) == null);
    try std.testing.expect(table.find("sh") != null);
}

test "Windows' usr/bin has every applet: rzig as sh and bash, the launcher under the rest (kit.tsv)" {
    const table = @import("applets/table.zig");
    const a = std.testing.allocator;
    var names: std.ArrayList([]const u8) = .empty;
    defer names.deinit(a);
    var lines = mem.splitScalar(u8, @embedFile("kit_tsv"), '\n');
    while (lines.next()) |line| {
        var f = mem.splitScalar(u8, line, '\t');
        const tool = f.first();
        const source = f.next() orelse continue;
        const os = f.next() orelse continue;
        _ = f.next(); // scope
        _ = f.next(); // group
        const dir = f.next() orelse continue;
        const list = f.next() orelse continue;
        if (!mem.eql(u8, dir, "usr/bin") or !mem.eql(u8, os, "windows")) continue;
        const want = if (mem.eql(u8, tool, "applets")) "rzig" else if (mem.eql(u8, tool, "launcher")) "own" else continue;
        try std.testing.expectEqualStrings(want, source);
        var it = mem.splitScalar(u8, list, ',');
        while (it.next()) |n| try names.append(a, n);
    }
    try std.testing.expectEqual(table.entries.len, names.items.len);
    for (table.entries) |e| {
        var n: usize = 0;
        for (names.items) |x| n += @intFromBool(mem.eql(u8, x, e.name));
        if (n != 1) std.debug.print("kit.tsv: the applet {s} is in Windows' usr/bin {d} times\n", .{ e.name, n });
        try std.testing.expectEqual(@as(usize, 1), n);
    }
}

test "rzig bindcheck is a subcommand; lastZig is a split's link (b16 T2)" {
    try std.testing.expectEqual(Subcommand.bindcheck, Subcommand.fromName("bindcheck").?);
    const steps = [_]Ctx.Step{
        .{ .program = &.{ "flang", "-c", "a.f90" } },
        .{ .zig = &.{ "cc", "-o", "p", "a.o" } },
    };
    try std.testing.expectEqualStrings("p", lastZig(&steps).?[2]);
    try std.testing.expectEqual(null, lastZig(steps[0..1]));
}

test "rzig's root panic and debug are crash.zig's (K4)" {
    // rzig-test's root is zig's test runner, so tier1.zig's crash test
    // runs testdata/crash.zig's decls, never these
    comptime std.debug.assert(panic == crash.panic and debug == crash.debug);
}

test "RZIG_TRACE: every command but dlltool's, whose stderr rustc reads as a failure (b15-langs)" {
    var f: testutil.Fixture = undefined;
    try f.init(.windows);
    defer f.deinit();
    try std.testing.expect(!traces(&f.ctx, .cc));
    try f.env.put("RZIG_TRACE", "1");
    for ([_]Tool{ .cc, .cxx, .fc, .ar, .ranlib, .nm, .windres, .as }) |t| try std.testing.expect(traces(&f.ctx, t));
    try std.testing.expect(!traces(&f.ctx, .dlltool));
}

test "dlltool is quiet: an R_ZIG_TOOLCHAIN_ENV that names no directory, or a switch that is neither on nor off, writes nothing (final review RZ-1)" {
    var f: testutil.Fixture = undefined;
    try f.init(.windows);
    defer f.deinit();
    for (std.enums.values(Tool)) |t| try std.testing.expectEqual(t == .dlltool, quiet(t));
    // what main does for dlltool: find_zig, then RZIG_PRINT_ARGV's switch
    f.ctx.quiet = quiet(.dlltool);
    try f.env.put("R_ZIG_TOOLCHAIN_ENV", f.path("removed-env"));
    try f.env.put("RZIG_PRINT_ARGV", "maybe");
    _ = try find_zig.find(&f.ctx);
    try std.testing.expect(!f.ctx.on("RZIG_PRINT_ARGV"));
    try std.testing.expectEqualStrings("", f.takeWarnings());
    // any other tool says both
    var g: testutil.Fixture = undefined;
    try g.init(.windows);
    defer g.deinit();
    g.ctx.quiet = quiet(.cc);
    try g.env.put("R_ZIG_TOOLCHAIN_ENV", g.path("removed-env"));
    try g.env.put("RZIG_PRINT_ARGV", "maybe");
    _ = try find_zig.find(&g.ctx);
    _ = g.ctx.on("RZIG_PRINT_ARGV");
    const w = g.takeWarnings();
    try std.testing.expect(mem.find(u8, w, "warning: R_ZIG_TOOLCHAIN_ENV=") != null);
    try std.testing.expect(mem.find(u8, w, "RZIG_PRINT_ARGV='maybe'") != null);
}
