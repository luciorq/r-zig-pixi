//! libRblas (Rblas.dll): R's BLAS as a dispatcher (b16 T7, B16-D35; menu
//! 32-38 a). Every name of names.zig is a typed wrapper that tail-calls its
//! slot (no assembly, one source for six targets, menu 34 a). The first
//! BLAS call of the process, from whichever thread, fills every slot once:
//! never in a constructor or DllMain, so R has read Renviron.site and
//! ~/.Renviron by then (b15-blas F41) and Windows never loads a library
//! under the loader lock. A slot holds the name from the provider that
//! R_ZIG_BLAS names (a keyword or a file); with R_ZIG_BLAS not set, from
//! the OpenBLAS add-on when its file is beside this library
//! (r-zig-openblas: a file R finds when it is installed, as the cairo
//! module; runtime-capabilities RC-D12); else R's reference BLAS beside
//! this library (libRblas-ref.so/.dylib, Rblas-ref.dll), FlexiBLAS's per-name
//! fallback. r_zig_blas_provider() says which file serves, for
//! sessionInfo() (patch 0019) and the smoke test.
const std = @import("std");
const builtin = @import("builtin");
const names = @import("names.zig");

pub const panic = std.debug.no_panic;

const os = builtin.os.tag;
const n_names = names.list.len;
const path_max = 4096;

/// The reference BLAS's file, in this library's directory.
const ref_file = switch (os) {
    .windows => "Rblas-ref.dll",
    .macos => "libRblas-ref.dylib",
    else => "libRblas-ref.so",
};
/// The OpenBLAS add-on's file, in this library's directory
/// (r-zig-openblas): the provider while R_ZIG_BLAS is not set.
const addon_file = switch (os) {
    .windows => "libopenblas_zig.dll",
    .macos => "libopenblas_zig.0.dylib",
    else => "libopenblas_zig.so.0",
};
const sep: u8 = if (os == .windows) '\\' else '/';
/// Apple's BLAS (the dyld cache serves it; no file on disk since macOS 11).
const accelerate_path = "/System/Library/Frameworks/Accelerate.framework/Versions/A/Frameworks/vecLib.framework/Versions/A/libBLAS.dylib";
const accelerate_dir = "/System/Library/Frameworks/Accelerate.framework/";

// ---------------------------------------------------------------------
// The wrappers
// ---------------------------------------------------------------------

const unset = 0;
const filling = 1;
const ready = 2;
var state = std.atomic.Value(u32).init(unset);
/// The thread that fills (re-entry check; no threadlocal).
var filler = std.atomic.Value(usize).init(0);
/// One function pointer per name of names.list, written once by fill()
/// before `state` becomes `ready` (release), read after (acquire).
var slots: [n_names]*const anyopaque = @splat(@ptrCast(&unfilled));
fn unfilled() callconv(.c) void {}

inline fn slot(comptime i: usize, comptime F: type) *const F {
    return @ptrCast(@alignCast(slots[i]));
}

fn P(comptime F: type, comptime k: usize) type {
    return @typeInfo(F).@"fn".param_types[k].?;
}

/// The exported function of names.list[i]: its exact signature (so the tail
/// call forwards stack arguments in place), the fill on the first call.
fn Thunk(comptime i: usize) type {
    const F = names.list[i].F;
    const fi = @typeInfo(F).@"fn";
    const R = fi.return_type.?;
    // zdotc_/zdotu_: zig lowers the {f64, f64} return by repacking it after
    // the call, which LLVM's musttail forbids ("musttail call must precede
    // a ret"): a plain call there, one frame (b16 T7). wasm: a plain call
    // everywhere, since a tail call needs wasm's tail-call feature, which
    // Emscripten's targets leave off (stage 11, S11-F6).
    const how: std.builtin.CallModifier = if (R == names.Complex or builtin.cpu.arch.isWasm()) .auto else .always_tail;
    return switch (fi.param_types.len) {
        1 => struct {
            fn f(a0: P(F, 0)) callconv(.c) R {
                if (state.load(.acquire) != ready) ensure();
                return @call(how, slot(i, F), .{a0});
            }
        },
        2 => struct {
            fn f(a0: P(F, 0), a1: P(F, 1)) callconv(.c) R {
                if (state.load(.acquire) != ready) ensure();
                return @call(how, slot(i, F), .{ a0, a1 });
            }
        },
        3 => struct {
            fn f(a0: P(F, 0), a1: P(F, 1), a2: P(F, 2)) callconv(.c) R {
                if (state.load(.acquire) != ready) ensure();
                return @call(how, slot(i, F), .{ a0, a1, a2 });
            }
        },
        4 => struct {
            fn f(a0: P(F, 0), a1: P(F, 1), a2: P(F, 2), a3: P(F, 3)) callconv(.c) R {
                if (state.load(.acquire) != ready) ensure();
                return @call(how, slot(i, F), .{ a0, a1, a2, a3 });
            }
        },
        5 => struct {
            fn f(a0: P(F, 0), a1: P(F, 1), a2: P(F, 2), a3: P(F, 3), a4: P(F, 4)) callconv(.c) R {
                if (state.load(.acquire) != ready) ensure();
                return @call(how, slot(i, F), .{ a0, a1, a2, a3, a4 });
            }
        },
        6 => struct {
            fn f(a0: P(F, 0), a1: P(F, 1), a2: P(F, 2), a3: P(F, 3), a4: P(F, 4), a5: P(F, 5)) callconv(.c) R {
                if (state.load(.acquire) != ready) ensure();
                return @call(how, slot(i, F), .{ a0, a1, a2, a3, a4, a5 });
            }
        },
        7 => struct {
            fn f(a0: P(F, 0), a1: P(F, 1), a2: P(F, 2), a3: P(F, 3), a4: P(F, 4), a5: P(F, 5), a6: P(F, 6)) callconv(.c) R {
                if (state.load(.acquire) != ready) ensure();
                return @call(how, slot(i, F), .{ a0, a1, a2, a3, a4, a5, a6 });
            }
        },
        8 => struct {
            fn f(a0: P(F, 0), a1: P(F, 1), a2: P(F, 2), a3: P(F, 3), a4: P(F, 4), a5: P(F, 5), a6: P(F, 6), a7: P(F, 7)) callconv(.c) R {
                if (state.load(.acquire) != ready) ensure();
                return @call(how, slot(i, F), .{ a0, a1, a2, a3, a4, a5, a6, a7 });
            }
        },
        9 => struct {
            fn f(a0: P(F, 0), a1: P(F, 1), a2: P(F, 2), a3: P(F, 3), a4: P(F, 4), a5: P(F, 5), a6: P(F, 6), a7: P(F, 7), a8: P(F, 8)) callconv(.c) R {
                if (state.load(.acquire) != ready) ensure();
                return @call(how, slot(i, F), .{ a0, a1, a2, a3, a4, a5, a6, a7, a8 });
            }
        },
        10 => struct {
            fn f(a0: P(F, 0), a1: P(F, 1), a2: P(F, 2), a3: P(F, 3), a4: P(F, 4), a5: P(F, 5), a6: P(F, 6), a7: P(F, 7), a8: P(F, 8), a9: P(F, 9)) callconv(.c) R {
                if (state.load(.acquire) != ready) ensure();
                return @call(how, slot(i, F), .{ a0, a1, a2, a3, a4, a5, a6, a7, a8, a9 });
            }
        },
        11 => struct {
            fn f(a0: P(F, 0), a1: P(F, 1), a2: P(F, 2), a3: P(F, 3), a4: P(F, 4), a5: P(F, 5), a6: P(F, 6), a7: P(F, 7), a8: P(F, 8), a9: P(F, 9), a10: P(F, 10)) callconv(.c) R {
                if (state.load(.acquire) != ready) ensure();
                return @call(how, slot(i, F), .{ a0, a1, a2, a3, a4, a5, a6, a7, a8, a9, a10 });
            }
        },
        12 => struct {
            fn f(a0: P(F, 0), a1: P(F, 1), a2: P(F, 2), a3: P(F, 3), a4: P(F, 4), a5: P(F, 5), a6: P(F, 6), a7: P(F, 7), a8: P(F, 8), a9: P(F, 9), a10: P(F, 10), a11: P(F, 11)) callconv(.c) R {
                if (state.load(.acquire) != ready) ensure();
                return @call(how, slot(i, F), .{ a0, a1, a2, a3, a4, a5, a6, a7, a8, a9, a10, a11 });
            }
        },
        13 => struct {
            fn f(a0: P(F, 0), a1: P(F, 1), a2: P(F, 2), a3: P(F, 3), a4: P(F, 4), a5: P(F, 5), a6: P(F, 6), a7: P(F, 7), a8: P(F, 8), a9: P(F, 9), a10: P(F, 10), a11: P(F, 11), a12: P(F, 12)) callconv(.c) R {
                if (state.load(.acquire) != ready) ensure();
                return @call(how, slot(i, F), .{ a0, a1, a2, a3, a4, a5, a6, a7, a8, a9, a10, a11, a12 });
            }
        },
        14 => struct {
            fn f(a0: P(F, 0), a1: P(F, 1), a2: P(F, 2), a3: P(F, 3), a4: P(F, 4), a5: P(F, 5), a6: P(F, 6), a7: P(F, 7), a8: P(F, 8), a9: P(F, 9), a10: P(F, 10), a11: P(F, 11), a12: P(F, 12), a13: P(F, 13)) callconv(.c) R {
                if (state.load(.acquire) != ready) ensure();
                return @call(how, slot(i, F), .{ a0, a1, a2, a3, a4, a5, a6, a7, a8, a9, a10, a11, a12, a13 });
            }
        },
        15 => struct {
            fn f(a0: P(F, 0), a1: P(F, 1), a2: P(F, 2), a3: P(F, 3), a4: P(F, 4), a5: P(F, 5), a6: P(F, 6), a7: P(F, 7), a8: P(F, 8), a9: P(F, 9), a10: P(F, 10), a11: P(F, 11), a12: P(F, 12), a13: P(F, 13), a14: P(F, 14)) callconv(.c) R {
                if (state.load(.acquire) != ready) ensure();
                return @call(how, slot(i, F), .{ a0, a1, a2, a3, a4, a5, a6, a7, a8, a9, a10, a11, a12, a13, a14 });
            }
        },
        16 => struct {
            fn f(a0: P(F, 0), a1: P(F, 1), a2: P(F, 2), a3: P(F, 3), a4: P(F, 4), a5: P(F, 5), a6: P(F, 6), a7: P(F, 7), a8: P(F, 8), a9: P(F, 9), a10: P(F, 10), a11: P(F, 11), a12: P(F, 12), a13: P(F, 13), a14: P(F, 14), a15: P(F, 15)) callconv(.c) R {
                if (state.load(.acquire) != ready) ensure();
                return @call(how, slot(i, F), .{ a0, a1, a2, a3, a4, a5, a6, a7, a8, a9, a10, a11, a12, a13, a14, a15 });
            }
        },
        else => @compileError("names.zig: arity above 16"),
    };
}

comptime {
    for (names.list, 0..) |e, i| @export(&Thunk(i).f, .{ .name = e.name });
}

/// What serves the BLAS: the file of the provider's dgemm_ (UTF-8, `/` on
/// Windows too), and how many names came from R's own when a provider is
/// in use (menu 37 a). With no provider, libRblas-ref's file.
export fn r_zig_blas_provider() callconv(.c) [*:0]const u8 {
    if (state.load(.acquire) != ready) ensure();
    return &desc;
}

var desc: [path_max + 128:0]u8 = @splat(0);

noinline fn ensure() void {
    const me = host.threadId();
    if (state.cmpxchgStrong(unset, filling, .acquire, .acquire) == null) {
        filler.store(me, .release);
        fill();
        state.store(ready, .release);
        return;
    }
    while (state.load(.acquire) != ready) {
        // A provider's constructor calling BLAS while it loads.
        if (filler.load(.acquire) == me) fatal("a BLAS call while the BLAS loads (R_ZIG_BLAS's library calls BLAS from its initialisation)", .{});
        host.yield();
    }
}

// ---------------------------------------------------------------------
// The fill
// ---------------------------------------------------------------------

const Kind = enum { r, openblas, accelerate, file };

/// R_ZIG_BLAS's value: a keyword (ASCII, any case), else a file.
fn classify(v: []const u8) Kind {
    if (v.len == 0 or std.ascii.eqlIgnoreCase(v, "r")) return .r;
    if (std.ascii.eqlIgnoreCase(v, "openblas")) return .openblas;
    if (std.ascii.eqlIgnoreCase(v, "accelerate")) return .accelerate;
    return .file;
}

const all_names: [n_names][:0]const u8 = blk: {
    var a: [n_names][:0]const u8 = undefined;
    for (names.list, 0..) |e, k| a[k] = e.name;
    break :blk a;
};

fn indexOf(comptime name: []const u8) usize {
    return comptime blk: {
        for (all_names, 0..) |n, k| if (std.mem.eql(u8, n, name)) break :blk k;
        @compileError("not in names.zig: " ++ name);
    };
}

fn fill() void {
    var self_buf: [path_max]u8 = undefined;
    const self = host.image(@ptrCast(&fill), &self_buf) orelse fatal("cannot find the file of libRblas itself", .{});
    const dir = dirName(self);
    var ref_buf: [path_max]u8 = undefined;
    const ref_path = join(&ref_buf, &.{ dir, &.{sep}, ref_file }) orelse fatal("path too long: {s}", .{dir});

    var val_buf: [path_max]u8 = undefined;
    const set = host.setting("R_ZIG_BLAS", &val_buf);
    const value = set orelse "";
    var accelerate = false;
    var addon_buf: [path_max]u8 = undefined;
    var prov: ?*anyopaque = if (set == null) addon: {
        // Not set: the add-on beside this library serves when it is
        // installed (a file R finds, as the cairo module); no message
        // when it is not. R_ZIG_BLAS=r keeps R's own BLAS beside it.
        const p = join(&addon_buf, &.{ dir, &.{sep}, addon_file }) orelse break :addon null;
        break :addon host.open(p, false);
    } else switch (classify(value)) {
        .r => null,
        .openblas => openOpenblas(value, dir),
        .accelerate => if (os == .macos) blk: {
            accelerate = true;
            break :blk openOrSay(value, accelerate_path);
        } else blk: {
            say(value, "Accelerate is Apple's, macOS only", .{});
            break :blk null;
        },
        .file => if (os == .macos and std.mem.indexOfScalar(u8, value, '/') == null) blk: {
            // dyld searches the current directory for a name without a
            // slash (b16 review1 finding 2)
            say(value, "a file name without its directory: give the library's full path", .{});
            break :blk null;
        } else openOrSay(value, value),
    };
    if (prov) |p| if (host.sym(p, names.provider_fn) != null) {
        say(value, "names r-zig's own BLAS dispatcher", .{});
        prov = null;
    };
    var prov_file_buf: [path_max]u8 = undefined;
    var prov_file: []const u8 = value;
    if (prov) |p| {
        if (host.sym(p, "dgemm_")) |f| if (host.image(f, &prov_file_buf)) |file| {
            prov_file = file;
            if (std.mem.startsWith(u8, file, accelerate_dir)) accelerate = true;
        };
    }

    var ref: ?*anyopaque = null;
    var from_ref: usize = 0;
    for (all_names, 0..) |name, k| {
        var f: ?*const anyopaque = if (prov) |p| host.sym(p, name) else null;
        // Accelerate's zdotc_/zdotu_ return through a hidden argument, not
        // as flang's COMPLEX(8) does: R's own (menu 36 a; R's own
        // newAccelerate build keeps the reference ones too).
        if (accelerate and (k == indexOf("zdotc_") or k == indexOf("zdotu_"))) f = null;
        if (f == null) {
            if (ref == null) ref = host.open(ref_path, false) orelse {
                var eb: [512]u8 = undefined;
                fatal("cannot load R's reference BLAS {s}: {s}", .{ ref_path, host.lastError(&eb) });
            };
            f = host.sym(ref.?, name) orelse fatal("{s} has no {s}", .{ ref_path, name });
            if (prov != null) from_ref += 1;
        }
        slots[k] = f.?;
    }

    var out: []const u8 = undefined;
    var img_buf: [path_max]u8 = undefined;
    if (prov == null) {
        out = host.image(slots[indexOf("dgemm_")], &img_buf) orelse ref_path;
    } else out = prov_file;
    const d = std.fmt.bufPrint(desc[0 .. desc.len - 1], "{s}", .{out}) catch desc[0..0];
    if (os == .windows) std.mem.replaceScalar(u8, d, '\\', '/');
    var len = d.len;
    if (prov != null and from_ref > 0) {
        const more = std.fmt.bufPrint(desc[len .. desc.len - 1], "; {d} of {d} names from R's own BLAS", .{ from_ref, n_names }) catch desc[len..len];
        len += more.len;
    }
    desc[len] = 0;
    var vb: [16]u8 = undefined;
    if (host.setting("R_ZIG_BLAS_VERBOSE", &vb)) |v| if (v.len > 0) host.err(&.{ "r-zig: BLAS ", desc[0..len], "\n" });
}

/// `openblas`: the add-on beside this library (r-zig-openblas), the
/// tree's or the conda prefix's libopenblas, then (linux) the loader's
/// own search, (macOS) Homebrew's.
/// Windows ARM64: the add-on only (zig-openblas reads the CPU id from
/// the registry and takes that core's kernels; conda-forge's OpenBLAS
/// 0.3.34 gives every CPU the generic ARMV8 ones, with which R's make
/// check fails, backlog N15-21).
fn openOpenblas(value: []const u8, dir: []const u8) ?*anyopaque {
    var ab: [path_max]u8 = undefined;
    if (join(&ab, &.{ dir, &.{sep}, addon_file })) |p| if (host.open(p, false)) |h| return h;
    if (os == .windows and builtin.cpu.arch == .aarch64) {
        say(value, "no libopenblas_zig.dll beside R (the r-zig-openblas add-on); no other OpenBLAS is taken on Windows ARM64 (conda-forge's cannot tell the CPU there)", .{});
        return null;
    }
    var cb: [path_max]u8 = undefined;
    const conda = host.setting("CONDA_PREFIX", &cb);
    const c = &fill_candidates;
    c.* = .{};
    openblasCandidates(os, dir, conda, c);
    for (c.path[0..c.n], c.bare[0..c.n]) |p, bare| if (host.open(p, bare)) |h| return h;
    const L = Layout.of(os);
    say(value, "no {s} beside R, in {s}{s}, {s}{s}{s}{s}{s}", .{ L.files[0], parent(dir, L.up) orelse "?", L.up_sub, if (conda) |cp| cp else "$CONDA_PREFIX", L.conda_sub, if (L.dirs.len > 0) ", " else "", L.dirs_text, if (L.bare) " or the loader's search path" else "" });
    return null;
}

/// Where `openblas` looks, per OS: R_HOME's library directory (unix
/// R_HOME/lib, Windows R_HOME\bin\x64: x86_64 only, as openOpenblas
/// offers none on Windows ARM64), the prefix's (unix <prefix>/lib,
/// R_HOME = <prefix>/lib/R; Windows <prefix>\Library\bin, R_HOME =
/// <prefix>\Library\lib\R, the tree's and conda's), $CONDA_PREFIX's,
/// then:
///   - linux: the loader's own search by file name (a system OpenBLAS:
///     LD_LIBRARY_PATH, the caller's RUNPATH, ld.so.cache and the
///     default directories; glibc never searches the current directory
///     for a name without a slash, unless LD_LIBRARY_PATH names it);
///   - macOS: Homebrew's (arm64 and x86_64), by full path only: dyld
///     searches the current directory for a name without a slash, so
///     a planted library there would load (b16 review1 finding 2);
///   - Windows: nothing more (never PATH or the current directory).
const Layout = struct {
    files: []const []const u8,
    up: usize,
    up_sub: []const u8,
    conda_sub: []const u8,
    /// absolute directories tried last
    dirs: []const []const u8 = &.{},
    dirs_text: []const u8 = "",
    /// the loader's search by file name, last
    bare: bool = false,
    fn of(comptime o: std.Target.Os.Tag) Layout {
        return switch (o) {
            .windows => .{ .files = &.{ "openblas.dll", "libopenblas.dll" }, .up = 4, .up_sub = "\\bin", .conda_sub = "\\Library\\bin" },
            .macos => .{
                .files = &.{"libopenblas.0.dylib"},
                .up = 2,
                .up_sub = "",
                .conda_sub = "/lib",
                .dirs = &.{ "/opt/homebrew/opt/openblas/lib", "/usr/local/opt/openblas/lib" },
                .dirs_text = "/opt/homebrew/opt/openblas/lib or /usr/local/opt/openblas/lib",
            },
            else => .{ .files = &.{"libopenblas.so.0"}, .up = 2, .up_sub = "", .conda_sub = "/lib", .bare = true },
        };
    }
};

/// Static: the first BLAS call may come from a thread with a small stack;
/// only the filling thread uses it.
var fill_candidates: Candidates = .{};

const Candidates = struct {
    buf: [8][path_max]u8 = undefined,
    path: [8][:0]u8 = undefined,
    bare: [8]bool = undefined,
    n: usize = 0,
    fn add(c: *Candidates, parts: []const []const u8, bare: bool) void {
        if (c.n == c.path.len) return;
        const p = join(&c.buf[c.n], parts) orelse return;
        c.path[c.n] = p;
        c.bare[c.n] = bare;
        c.n += 1;
    }
};

fn openblasCandidates(comptime o: std.Target.Os.Tag, dir: []const u8, conda: ?[]const u8, c: *Candidates) void {
    const L = Layout.of(o);
    const s: []const u8 = if (o == .windows) "\\" else "/";
    const up = parent(dir, L.up);
    for (L.files) |file| {
        c.add(&.{ dir, s, file }, false);
        if (up) |u| c.add(&.{ u, L.up_sub, s, file }, false);
        if (conda) |cp| if (cp.len > 0) c.add(&.{ cp, L.conda_sub, s, file }, false);
        for (L.dirs) |d| c.add(&.{ d, s, file }, false);
        if (L.bare) c.add(&.{file}, true);
    }
}

fn openOrSay(value: []const u8, path: []const u8) ?*anyopaque {
    var pb: [path_max]u8 = undefined;
    const p = join(&pb, &.{path}) orelse {
        say(value, "path too long", .{});
        return null;
    };
    const bare = std.mem.indexOfAny(u8, path, "/\\") == null;
    if (host.open(p, bare)) |h| return h;
    var eb: [512]u8 = undefined;
    say(value, "{s}", .{host.lastError(&eb)});
    return null;
}

/// One stderr line: the provider is not used.
fn say(value: []const u8, comptime fmt: []const u8, args: anytype) void {
    var b: [path_max + 256]u8 = undefined;
    const why = std.fmt.bufPrint(&b, fmt, args) catch "(message too long)";
    host.err(&.{ "r-zig: R_ZIG_BLAS=", value, ": ", why, "; R's own BLAS instead\n" });
}

fn fatal(comptime fmt: []const u8, args: anytype) noreturn {
    var b: [path_max + 256]u8 = undefined;
    const msg = std.fmt.bufPrint(&b, fmt, args) catch "(message too long)";
    host.err(&.{ "r-zig: libRblas: ", msg, "\n" });
    host.abort();
}

fn dirName(p: []const u8) []const u8 {
    const k = std.mem.lastIndexOfAny(u8, p, "/\\") orelse return ".";
    return p[0..k];
}

/// `p` without its last `n` components, or null.
fn parent(p: []const u8, n: usize) ?[]const u8 {
    var q = p;
    for (0..n) |_| {
        const k = std.mem.lastIndexOfAny(u8, q, "/\\") orelse return null;
        if (k == 0) return null;
        q = q[0..k];
    }
    return q;
}

/// The parts, NUL-terminated, in `out`; null when too long.
fn join(out: []u8, parts: []const []const u8) ?[:0]u8 {
    var len: usize = 0;
    for (parts) |s| {
        if (len + s.len + 1 > out.len) return null;
        @memcpy(out[len..][0..s.len], s);
        len += s.len;
    }
    out[len] = 0;
    return out[0..len :0];
}

// ---------------------------------------------------------------------
// The OS
// ---------------------------------------------------------------------

const Host = struct {
    /// `bare`: a file name for the loader's own search, not a path.
    open: *const fn (path: [:0]const u8, bare: bool) ?*anyopaque,
    sym: *const fn (lib: *anyopaque, name: [:0]const u8) ?*const anyopaque,
    /// The file that holds `addr`.
    image: *const fn (addr: *const anyopaque, out: []u8) ?[]const u8,
    setting: *const fn (name: [:0]const u8, out: []u8) ?[]const u8,
    lastError: *const fn (out: []u8) []const u8,
    err: *const fn (parts: []const []const u8) void,
    abort: *const fn () noreturn,
    threadId: *const fn () usize,
    yield: *const fn () void,
};

var host: Host = if (os == .windows) win.host else posix.host;

const posix = struct {
    const RTLD_NOW = 2;
    const RTLD_LOCAL = if (os == .macos) 4 else 0;
    const DlInfo = extern struct { fname: ?[*:0]const u8, fbase: ?*anyopaque, sname: ?[*:0]const u8, saddr: ?*anyopaque };
    extern "c" fn dlopen(path: [*:0]const u8, mode: c_int) ?*anyopaque;
    extern "c" fn dlsym(lib: ?*anyopaque, name: [*:0]const u8) ?*anyopaque;
    extern "c" fn dlerror() ?[*:0]const u8;
    extern "c" fn dladdr(addr: ?*const anyopaque, info: *DlInfo) c_int;
    extern "c" fn getenv(name: [*:0]const u8) ?[*:0]const u8;
    extern "c" fn write(fd: c_int, buf: [*]const u8, n: usize) isize;
    extern "c" fn abort() noreturn;
    extern "c" fn pthread_self() usize;
    extern "c" fn sched_yield() c_int;

    const host: Host = .{
        .open = open,
        .sym = sym,
        .image = image,
        .setting = setting,
        .lastError = lastError,
        .err = err,
        .abort = abortNow,
        .threadId = threadId,
        .yield = yield,
    };
    fn abortNow() noreturn {
        abort();
    }
    fn threadId() usize {
        return pthread_self();
    }
    fn open(path: [:0]const u8, bare: bool) ?*anyopaque {
        _ = bare;
        return dlopen(path.ptr, RTLD_NOW | RTLD_LOCAL);
    }
    fn sym(lib: *anyopaque, name: [:0]const u8) ?*const anyopaque {
        return dlsym(lib, name.ptr);
    }
    fn image(addr: *const anyopaque, out: []u8) ?[]const u8 {
        // wasm: the dispatcher is in R's main module (R.wasm), and
        // Emscripten's dladdr names no module's file; the providers are in
        // R_HOME/lib, so the dispatcher answers as R_HOME/lib/libRblas.so
        // (stage 11, S11-F6)
        if (comptime builtin.cpu.arch.isWasm()) {
            const home = std.mem.span(getenv("R_HOME") orelse return null);
            const tail = "/lib/libRblas.so";
            if (home.len + tail.len > out.len) return null;
            @memcpy(out[0..home.len], home);
            @memcpy(out[home.len..][0..tail.len], tail);
            return out[0 .. home.len + tail.len];
        }
        var info: DlInfo = undefined;
        if (dladdr(addr, &info) == 0) return null;
        const f = std.mem.span(info.fname orelse return null);
        if (f.len > out.len) return null;
        @memcpy(out[0..f.len], f);
        return out[0..f.len];
    }
    fn setting(name: [:0]const u8, out: []u8) ?[]const u8 {
        const v = std.mem.span(getenv(name.ptr) orelse return null);
        if (v.len > out.len) return null;
        @memcpy(out[0..v.len], v);
        return out[0..v.len];
    }
    fn lastError(out: []u8) []const u8 {
        _ = out;
        return std.mem.span(dlerror() orelse return "unknown error");
    }
    fn err(parts: []const []const u8) void {
        for (parts) |s| _ = write(2, s.ptr, s.len);
    }
    fn yield() void {
        _ = sched_yield();
    }
};

const win = struct {
    const HMODULE = ?*anyopaque;
    const FROM_ADDRESS = 0x4;
    const UNCHANGED_REFCOUNT = 0x2;
    const SEARCH_DLL_LOAD_DIR = 0x100;
    const SEARCH_DEFAULT_DIRS = 0x1000;
    const STD_ERROR_HANDLE: u32 = @bitCast(@as(i32, -12));
    extern "kernel32" fn LoadLibraryExW(name: [*:0]const u16, file: ?*anyopaque, flags: u32) callconv(.winapi) HMODULE;
    extern "kernel32" fn GetProcAddress(lib: HMODULE, name: [*:0]const u8) callconv(.winapi) ?*anyopaque;
    extern "kernel32" fn GetModuleHandleExW(flags: u32, addr: ?*const anyopaque, out: *HMODULE) callconv(.winapi) c_int;
    extern "kernel32" fn GetModuleFileNameW(lib: HMODULE, buf: [*]u16, n: u32) callconv(.winapi) u32;
    extern "kernel32" fn GetEnvironmentVariableW(name: [*:0]const u16, buf: [*]u16, n: u32) callconv(.winapi) u32;
    extern "kernel32" fn GetLastError() callconv(.winapi) u32;
    extern "kernel32" fn GetStdHandle(which: u32) callconv(.winapi) ?*anyopaque;
    extern "kernel32" fn WriteFile(h: ?*anyopaque, buf: [*]const u8, n: u32, written: ?*u32, ov: ?*anyopaque) callconv(.winapi) c_int;
    extern "kernel32" fn GetCurrentThreadId() callconv(.winapi) u32;
    extern "kernel32" fn SwitchToThread() callconv(.winapi) c_int;
    // UCRT's environment: R's Renviron sets it with putenv, Sys.setenv()
    // with _wputenv (b15-blas F41).
    extern "c" fn _wgetenv(name: [*:0]const u16) ?[*:0]const u16;
    extern "c" fn getenv(name: [*:0]const u8) ?[*:0]const u8;
    extern "c" fn abort() noreturn;

    const host: Host = .{
        .open = open,
        .sym = sym,
        .image = image,
        .setting = setting,
        .lastError = lastError,
        .err = err,
        .abort = abortNow,
        .threadId = threadId,
        .yield = yield,
    };
    fn abortNow() noreturn {
        abort();
    }
    fn open(path: [:0]const u8, bare: bool) ?*anyopaque {
        var w: [path_max:0]u16 = undefined;
        const n = std.unicode.utf8ToUtf16Le(&w, path) catch return null;
        w[n] = 0;
        // LOAD_LIBRARY_SEARCH_DLL_LOAD_DIR wants a path with backslashes
        std.mem.replaceScalar(u16, w[0..n], '/', '\\');
        // A path: its own directory for its dependencies, then the
        // application's and System32; never PATH or the current directory.
        const flags: u32 = if (bare) SEARCH_DEFAULT_DIRS else SEARCH_DLL_LOAD_DIR | SEARCH_DEFAULT_DIRS;
        return LoadLibraryExW(w[0..n :0], null, flags);
    }
    fn sym(lib: *anyopaque, name: [:0]const u8) ?*const anyopaque {
        return GetProcAddress(lib, name.ptr);
    }
    fn image(addr: *const anyopaque, out: []u8) ?[]const u8 {
        var m: HMODULE = null;
        if (GetModuleHandleExW(FROM_ADDRESS | UNCHANGED_REFCOUNT, addr, &m) == 0) return null;
        var w: [path_max]u16 = undefined;
        const n = GetModuleFileNameW(m, &w, w.len);
        if (n == 0 or n >= w.len) return null;
        const k = std.unicode.utf16LeToUtf8(out, w[0..n]) catch return null;
        return out[0..k];
    }
    fn setting(name: [:0]const u8, out: []u8) ?[]const u8 {
        var wn: [64:0]u16 = undefined;
        const nn = std.unicode.utf8ToUtf16Le(&wn, name) catch return null;
        wn[nn] = 0;
        if (_wgetenv(wn[0..nn :0])) |v| {
            const k = std.unicode.utf16LeToUtf8(out, std.mem.span(v)) catch return null;
            return out[0..k];
        }
        if (getenv(name.ptr)) |v| {
            const s = std.mem.span(v);
            if (s.len > out.len) return null;
            @memcpy(out[0..s.len], s);
            return out[0..s.len];
        }
        var w: [path_max]u16 = undefined;
        const n = GetEnvironmentVariableW(wn[0..nn :0], &w, w.len);
        if (n == 0 or n >= w.len) return null;
        const k = std.unicode.utf16LeToUtf8(out, w[0..n]) catch return null;
        return out[0..k];
    }
    fn lastError(out: []u8) []const u8 {
        return std.fmt.bufPrint(out, "Windows error {d}", .{GetLastError()}) catch "Windows error";
    }
    fn err(parts: []const []const u8) void {
        const h = GetStdHandle(STD_ERROR_HANDLE);
        for (parts) |s| _ = WriteFile(h, s.ptr, @intCast(s.len), null, null);
    }
    fn threadId() usize {
        return GetCurrentThreadId();
    }
    fn yield() void {
        _ = SwitchToThread();
    }
};

// ---------------------------------------------------------------------
// Tests (zig build rblas-test): a fake host, no shared library
// ---------------------------------------------------------------------

const testing = std.testing;

const fake = struct {
    var prov_open: bool = true;
    var addon_there: bool = false;
    var prov_is_dispatcher = false;
    var prov_dir: []const u8 = "/t/conda/lib/";
    var setting_value: ?[]const u8 = null;
    var opens = std.atomic.Value(u32).init(0);
    var fills = std.atomic.Value(u32).init(0);
    var said: [512]u8 = undefined;
    var said_len: usize = 0;
    const missing = [_][]const u8{ "dgemmtr_", "zgemmtr_" };
    var prov_tag: u8 = 'p';
    var ref_tag: u8 = 'r';

    fn provDdot(n: *const c_int, x: [*]const f64, ix: *const c_int, y: [*]const f64, iy: *const c_int) callconv(.c) f64 {
        _ = .{ n, x, ix, y, iy };
        return 1.0;
    }
    fn refDdot(n: *const c_int, x: [*]const f64, ix: *const c_int, y: [*]const f64, iy: *const c_int) callconv(.c) f64 {
        _ = .{ n, x, ix, y, iy };
        return 2.0;
    }
    fn provAny() callconv(.c) void {}
    fn refAny() callconv(.c) void {}
    fn selfMarker() callconv(.c) void {}

    fn open(path: [:0]const u8, bare: bool) ?*anyopaque {
        _ = bare;
        if (std.mem.endsWith(u8, path, ref_file)) return &ref_tag;
        if (std.mem.endsWith(u8, path, addon_file)) return if (addon_there and std.mem.startsWith(u8, path, "/t/R/lib")) &prov_tag else null;
        if (!prov_open) return null;
        if (std.mem.indexOf(u8, path, "conda") != null or std.mem.startsWith(u8, path, accelerate_path)) {
            _ = opens.fetchAdd(1, .monotonic);
            // widen the window for the threads that wait
            var k: usize = 0;
            while (k < 2_000_000) : (k += 1) std.atomic.spinLoopHint();
            return &prov_tag;
        }
        return null;
    }
    fn sym(lib: *anyopaque, name: [:0]const u8) ?*const anyopaque {
        if (lib == @as(*anyopaque, &ref_tag)) {
            if (std.mem.eql(u8, name, "ddot_")) return @ptrCast(&refDdot);
            if (std.mem.eql(u8, name, names.provider_fn)) return null;
            return @ptrCast(&refAny);
        }
        if (std.mem.eql(u8, name, names.provider_fn)) return if (prov_is_dispatcher) @ptrCast(&provAny) else null;
        for (missing) |m| if (std.mem.eql(u8, name, m)) return null;
        if (std.mem.eql(u8, name, "ddot_")) return @ptrCast(&provDdot);
        return @ptrCast(&provAny);
    }
    fn image(addr: *const anyopaque, out: []u8) ?[]const u8 {
        const s: []const u8 = if (addr == @as(*const anyopaque, @ptrCast(&fill)))
            "/t/R/lib/libRblas.so"
        else if (addr == @as(*const anyopaque, @ptrCast(&refDdot)) or addr == @as(*const anyopaque, @ptrCast(&refAny)))
            "/t/R/lib/" ++ ref_file
        else if (std.mem.eql(u8, prov_dir, accelerate_dir))
            accelerate_path
        else
            "/t/conda/lib/libopenblas.so.0";
        @memcpy(out[0..s.len], s);
        return out[0..s.len];
    }
    fn setting(name: [:0]const u8, out: []u8) ?[]const u8 {
        if (std.mem.eql(u8, name, "CONDA_PREFIX")) return "/t/conda";
        if (!std.mem.eql(u8, name, "R_ZIG_BLAS")) return null;
        _ = out;
        if (setting_value != null) _ = fills.fetchAdd(1, .monotonic);
        return setting_value;
    }
    fn lastError(out: []u8) []const u8 {
        _ = out;
        return "not found";
    }
    fn err(parts: []const []const u8) void {
        for (parts) |s| {
            const n = @min(s.len, said.len - said_len);
            @memcpy(said[said_len..][0..n], s[0..n]);
            said_len += n;
        }
    }
    fn abort() noreturn {
        @panic("abort");
    }
    fn threadId() usize {
        return @intFromPtr(&said) ^ @as(usize, @intCast(std.Thread.getCurrentId()));
    }
    fn yield() void {
        std.atomic.spinLoopHint();
    }
    const host: Host = .{ .open = open, .sym = sym, .image = image, .setting = setting, .lastError = lastError, .err = err, .abort = abort, .threadId = threadId, .yield = yield };

    fn reset(value: ?[]const u8) void {
        state.store(unset, .monotonic);
        filler.store(0, .monotonic);
        slots = @splat(@ptrCast(&unfilled));
        desc = @splat(0);
        setting_value = value;
        prov_open = true;
        addon_there = false;
        prov_is_dispatcher = false;
        prov_dir = "/t/conda/lib/";
        opens.store(0, .monotonic);
        fills.store(0, .monotonic);
        said_len = 0;
    }
    fn saidText() []const u8 {
        return said[0..said_len];
    }
};

fn callDdot() f64 {
    const n: c_int = 1;
    const x = [_]f64{1};
    return Thunk(indexOf("ddot_")).f(&n, &x, &n, &x, &n);
}
fn provider() []const u8 {
    return std.mem.span(r_zig_blas_provider());
}

test "the names: Rblas.def's 76 and dsdot_, sorted, one complex return each for zdotc_ and zdotu_" {
    try testing.expectEqual(@as(usize, 77), n_names);
    for (all_names[1..], all_names[0 .. n_names - 1]) |b, a| try testing.expect(std.mem.lessThan(u8, a, b));
    for (all_names) |n| try testing.expect(n[n.len - 1] == '_');
    var complex: usize = 0;
    inline for (names.list) |e| {
        const fi = @typeInfo(e.F).@"fn";
        try testing.expect(fi.param_types.len >= 1 and fi.param_types.len <= 16);
        if (fi.return_type.? == names.Complex) complex += 1;
    }
    try testing.expectEqual(@as(usize, 2), complex);
    _ = indexOf("dsdot_");
}

test "the setting: keywords in any case, else a file" {
    try testing.expectEqual(Kind.r, classify(""));
    try testing.expectEqual(Kind.r, classify("R"));
    try testing.expectEqual(Kind.openblas, classify("OpenBLAS"));
    try testing.expectEqual(Kind.accelerate, classify("accelerate"));
    try testing.expectEqual(Kind.file, classify("/opt/intel/libmkl_rt.so.2"));
    try testing.expectEqual(Kind.file, classify("libblis.so.4"));
    try testing.expectEqualStrings("/a/b", parent("/a/b/c/d", 2).?);
    try testing.expectEqual(@as(?[]const u8, null), parent("/a", 2));
    try testing.expectEqualStrings("C:\\R\\bin", dirName("C:\\R\\bin\\Rblas.dll"));
}

test "no setting: every name from R's own, sessionInfo names libRblas-ref" {
    host = fake.host;
    fake.reset(null);
    try testing.expectEqual(@as(f64, 2.0), callDdot());
    try testing.expectEqualStrings("/t/R/lib/" ++ ref_file, provider());
    try testing.expectEqual(@as(u32, 0), fake.opens.load(.monotonic));
}

test "a provider without dgemmtr_ and zgemmtr_: those two from R's own, counted" {
    // Windows ARM64 refuses the openblas keyword (the next test but one).
    if (os == .windows and builtin.cpu.arch == .aarch64) return error.SkipZigTest;
    host = fake.host;
    fake.reset("openblas");
    try testing.expectEqual(@as(f64, 1.0), callDdot());
    try testing.expectEqualStrings("/t/conda/lib/libopenblas.so.0; 2 of 77 names from R's own BLAS", provider());
    try testing.expect(slots[indexOf("dgemmtr_")] == @as(*const anyopaque, @ptrCast(&fake.refAny)));
    try testing.expect(slots[indexOf("dgemm_")] == @as(*const anyopaque, @ptrCast(&fake.provAny)));
    try testing.expectEqualStrings("", fake.saidText());
}

test "openblas on Windows ARM64: refused, one message, R's own" {
    if (!(os == .windows and builtin.cpu.arch == .aarch64)) return error.SkipZigTest;
    host = fake.host;
    fake.reset("openblas");
    try testing.expectEqual(@as(f64, 2.0), callDdot());
    try testing.expect(std.mem.indexOf(u8, fake.saidText(), "no other OpenBLAS is taken on Windows ARM64") != null);
    try testing.expectEqual(@as(u32, 0), fake.opens.load(.monotonic));
    try testing.expectEqualStrings("/t/R/lib/" ++ ref_file, provider());
}

test "R_ZIG_BLAS not set: the add-on beside libRblas when it is installed, R's own when not or when r is asked" {
    host = fake.host;
    fake.reset(null);
    try testing.expectEqual(@as(f64, 2.0), callDdot());
    try testing.expectEqualStrings("/t/R/lib/" ++ ref_file, provider());
    fake.reset(null);
    fake.addon_there = true;
    try testing.expectEqual(@as(f64, 1.0), callDdot());
    try testing.expect(slots[indexOf("dgemm_")] == @as(*const anyopaque, @ptrCast(&fake.provAny)));
    try testing.expect(!std.mem.startsWith(u8, provider(), "/t/R/lib/" ++ ref_file));
    for ([_][]const u8{ "r", "" }) |v| {
        fake.reset(v);
        fake.addon_there = true;
        try testing.expectEqual(@as(f64, 2.0), callDdot());
        try testing.expectEqualStrings("/t/R/lib/" ++ ref_file, provider());
    }
    try testing.expectEqualStrings("", fake.saidText());
    // `openblas` takes the add-on before any other OpenBLAS
    fake.reset("openblas");
    fake.addon_there = true;
    try testing.expectEqual(@as(f64, 1.0), callDdot());
    try testing.expectEqual(@as(u32, 0), fake.opens.load(.monotonic));
    try testing.expectEqualStrings("", fake.saidText());
}

test "a provider that does not load: one message, R's own" {
    host = fake.host;
    fake.reset("/nowhere/libblas.so");
    try testing.expectEqual(@as(f64, 2.0), callDdot());
    try testing.expectEqualStrings("r-zig: R_ZIG_BLAS=/nowhere/libblas.so: not found; R's own BLAS instead\n", fake.saidText());
    try testing.expectEqualStrings("/t/R/lib/" ++ ref_file, provider());
}

test "the dispatcher named as its own provider: refused" {
    host = fake.host;
    fake.reset("/t/conda/lib/libRblas.so");
    fake.prov_is_dispatcher = true;
    try testing.expectEqual(@as(f64, 2.0), callDdot());
    try testing.expect(std.mem.indexOf(u8, fake.saidText(), "own BLAS dispatcher") != null);
}

test "Accelerate: zdotc_ and zdotu_ from R's own" {
    host = fake.host;
    fake.reset(accelerate_path);
    fake.prov_dir = accelerate_dir;
    _ = callDdot();
    try testing.expect(slots[indexOf("zdotc_")] == @as(*const anyopaque, @ptrCast(&fake.refAny)));
    try testing.expect(slots[indexOf("zdotu_")] == @as(*const anyopaque, @ptrCast(&fake.refAny)));
    try testing.expect(slots[indexOf("zgemm_")] == @as(*const anyopaque, @ptrCast(&fake.provAny)));
    try testing.expectEqualStrings(accelerate_path ++ "; 4 of 77 names from R's own BLAS", provider());
}

test "openblas: where it looks, per OS" {
    var c: Candidates = .{};
    openblasCandidates(.linux, "/t/R-zig/lib/R/lib", "/t/env", &c);
    try testing.expectEqual(@as(usize, 4), c.n);
    try testing.expectEqualStrings("/t/R-zig/lib/R/lib/libopenblas.so.0", c.path[0]);
    try testing.expectEqualStrings("/t/R-zig/lib/libopenblas.so.0", c.path[1]);
    try testing.expectEqualStrings("/t/env/lib/libopenblas.so.0", c.path[2]);
    try testing.expectEqualStrings("libopenblas.so.0", c.path[3]);
    try testing.expect(c.bare[3] and !c.bare[0]);
    c = .{};
    openblasCandidates(.windows, "C:\\px\\Library\\lib\\R\\bin\\x64", null, &c);
    try testing.expectEqual(@as(usize, 4), c.n);
    try testing.expectEqualStrings("C:\\px\\Library\\lib\\R\\bin\\x64\\openblas.dll", c.path[0]);
    try testing.expectEqualStrings("C:\\px\\Library\\bin\\openblas.dll", c.path[1]);
    try testing.expectEqualStrings("C:\\px\\Library\\bin\\libopenblas.dll", c.path[3]);
    c = .{};
    openblasCandidates(.macos, "/t/lib/R/lib", "", &c);
    try testing.expectEqual(@as(usize, 4), c.n);
    try testing.expectEqualStrings("/t/lib/R/lib/libopenblas.0.dylib", c.path[0]);
    try testing.expectEqualStrings("/t/lib/libopenblas.0.dylib", c.path[1]);
    try testing.expectEqualStrings("/opt/homebrew/opt/openblas/lib/libopenblas.0.dylib", c.path[2]);
    try testing.expectEqualStrings("/usr/local/opt/openblas/lib/libopenblas.0.dylib", c.path[3]);
    // macOS: a full path every time (dyld searches the current directory)
    for (c.path[0..c.n], c.bare[0..c.n]) |p, bare| try testing.expect(!bare and p[0] == '/');
}

test "32 threads make the first call at once: one fill, every thread the provider's" {
    host = fake.host;
    // A provider file rather than the openblas keyword, which Windows
    // ARM64 refuses: the test is about the first call, on every OS.
    fake.reset("/t/conda/lib/libopenblas.so.0");
    const nt = 32;
    var go = std.atomic.Value(u32).init(0);
    var results: [nt]f64 = @splat(0);
    const W = struct {
        fn run(g: *std.atomic.Value(u32), r: *f64) void {
            _ = g.fetchAdd(1, .acq_rel);
            while (g.load(.acquire) < nt) std.atomic.spinLoopHint();
            r.* = callDdot();
        }
    };
    var ts: [nt]std.Thread = undefined;
    for (&ts, &results) |*t, *r| t.* = try std.Thread.spawn(.{}, W.run, .{ &go, r });
    for (ts) |t| t.join();
    for (results) |r| try testing.expectEqual(@as(f64, 1.0), r);
    try testing.expectEqual(@as(u32, 1), fake.opens.load(.monotonic));
    try testing.expectEqual(@as(u32, 1), fake.fills.load(.monotonic));
}
