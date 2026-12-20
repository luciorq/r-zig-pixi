//! rustc's, cargo's and cc-rs's words (register M-22): what a wrapper
//! that is cargo's linker and cc-rs's C and C++ compiler takes off or
//! rewrites before zig sees them. From r-zig-pixi's rzig (rust.zig,
//! b15-langs; evidence ids below are its PLAN.md's) for libs-zig-pixi's
//! cargo builds too.
//!
//! It is not a step of `rewrite`. The wrapper calls these functions
//! before `rewrite`, because:
//!   - what to do with a target word is each wrapper's policy (r-zig-pixi
//!     stops at another platform, libs-zig-pixi accepts its target and
//!     the build host); core only parses (`classify`, `matches`);
//!   - a wrapper may map -lstdc++ another way (r-zig-pixi's gcc
//!     libstdc++ mode), so `libcxxWords` is called only when it wants
//!     zig's libc++;
//!   - rustc's response file is read before any rule and written after
//!     every rule, both by the wrapper;
//!   - `linkWords` drops words such as -nolibc that only rustc's links
//!     have been seen to need.
//!
//! Every function here is pure: no I/O, no environment. Words that do
//! not change are the caller's own, and the caller's slice itself is
//! returned when no word changes. The only error is `Allocator.Error`.
//!
//! Target words. cc-rs gives a compiler it detects as clang (zig cc is
//! one to it) `--target=<LLVM triple>` from its own table:
//! x86_64-unknown-linux-gnu, arm64-apple-macosx, x86_64-pc-windows-gnu
//! (gnullvm's too). zig reads the triple as its own <arch>-<os>-<abi>
//! and stops: "unable to parse target query 'x86_64-unknown-linux-gnu':
//! UnknownOperatingSystem", "unknown architecture: 'arm64'". A wrapper
//! that puts its own -target first drops a triple that names its
//! platform (`matches`); what it does with another one is its own
//! choice. A triple of four words is LLVM's whatever its vendor
//! (conda-forge's x86_64-conda-linux-gnu, a distribution's
//! x86_64-redhat-linux-gnu): no zig target query has four. The words
//! after -Xlinker, -Xclang and the other -X<tool> options are that
//! tool's, never the driver's -target or -arch (RZ-3, RZ-6). zig's own
//! queries (x86_64-windows-msvc, native) are the caller's. A floor
//! (x86_64-linux-gnu.2.17, arm64-apple-macosx11.0.0) does not change
//! the OS or the arch.
//!
//! macOS: rustc links with `-arch <arm64|x86_64>`. zig ignores it on a
//! link, but on a compile clang's driver lets -arch override the
//! target's arch, so a wrapper drops an -arch of its arch (`archOf`).
//!
//! Link words (`linkWords`):
//!   - `-Wl,-O<n>` (rustc at opt-level 2 and 3): zig takes it and warns
//!     "ignoring deprecated linker optimization setting", which rustc
//!     shows as a warning; dropped, as cargo-zigbuild does. Every target.
//!   - linux-aarch64: rustc passes `-Wl,--fix-cortex-a53-843419` on every
//!     link it makes. zig's linker refuses it ("unsupported linker arg",
//!     both zigs, b15-langs) and has no such fix. Dropped on every
//!     command and target (RZ-5).
//!   - Windows, rustc's windows-gnu and gnullvm link lines (rustc 1.100.0
//!     spec/base/windows_gnu.rs and windows_gnullvm.rs; b15-langs F16,
//!     F17):
//!     - `-lmsvcrt`: dropped. zig's MinGW uses UCRT; upstream zig has no
//!       msvcrt.def ("unable to find dynamic system library"),
//!       conda-forge's has one and would import msvcrt.dll beside UCRT.
//!       cargo-zigbuild drops it too.
//!     - `-l:libpthread.a`: dropped. zig serves no such file; it came
//!       with libgcc_eh's thread model, which zig's libunwind does not
//!       need.
//!     - `-lgcc_eh`, `-lgcc_s`, `-l:libunwind.a` and gnullvm's
//!       `--unwindlib=libunwind`: one `-lunwind` at the first one's place
//!       (zig's LLVM libunwind, which has `_GCC_specific_handler` for
//!       SEH). zig 0.17.1 reads -lgcc_eh and -lgcc_s as its libunwind,
//!       but ignores `--unwindlib=` on a link, so a gnullvm link got no
//!       unwinder. The caller's own -lunwind counts as one. `-lgcc`
//!       stays: both zigs read it as compiler_rt.
//!     - gnullvm's `-nolibc`: dropped. zig reads it as -nostdlib, which
//!       drops its compiler_rt; without it zig links its MinGW libc and
//!       compiler_rt, and rustc names mingw32, mingwex, kernel32 and
//!       user32 itself.
//!     - `-Wl,--disable-auto-image-base`: dropped. zig warns
//!       "auto-image-base options are unimplemented and ignored" on every
//!       windows-gnu link (both zigs).
//!     - `-Wl,<tmp>/list.def` (a proc-macro's or cdylib's export list):
//!       the .def file as an input. zig says "unsupported linker arg"
//!       for it in -Wl,.
//!   `-lsynchronization` is lib_words' rule (M-5), which `rewrite` runs
//!   after these.
//!
//! The C++ runtime (`libcxxWords`): a crate's C++ built by cc-rs is zig
//! c++'s (libc++, std::__1), and rustc's native-static-libs name
//! -lstdc++ (tok's esaxx-rs: "undefined symbol:
//! std::bad_array_new_length::..." against MinGW gcc's libstdc++,
//! b15-langs F16). So -lstdc++ is zig's -lc++, once; -lstdc++fs and
//! -lstdc++exp are dropped (libc++ has std::filesystem) and so is
//! -static-libstdc++ (zig's libc++ is static).
//!
//! rustc's native-static-libs (`nativeStaticLibs`): a crate built as a
//! staticlib prints, with `--print native-static-libs`, the libraries a
//! link of it needs; a pkg-config Libs line of the library carries them.
//! zig takes three kinds of them another way (libs-zig-pixi, gifski
//! 1.32.0's staticlib built and linked on the six platforms, rustc
//! 1.100.1):
//!   - the unwinder names linkWords knows (-lgcc_s on linux, -lgcc_eh,
//!     -l:libunwind.a) are one -lunwind, zig's libunwind, at the end. A
//!     Windows note (gnullvm's) names no unwinder, yet the library needs
//!     _Unwind_* and _GCC_specific_handler, so a Windows target always
//!     gets the -lunwind;
//!   - -lc and -lSystem are dropped: zig adds its libc on every link,
//!     and macOS' libSystem is that libc;
//!   - -lsynchronization is lib_words' API set name (M-5).
//! Every other word stays, in order. linux:
//! `-lgcc_s -lutil -lrt -lpthread -lm -ldl -lc` is
//! `-lutil -lrt -lpthread -lm -ldl -lunwind`; macOS: `-lSystem -lc -lm`
//! is `-lm`; Windows: `-lkernel32 ... -ldbghelp -lsynchronization` is
//! `-lkernel32 ... -ldbghelp -lapi-ms-win-core-synch-l1-2-0 -lunwind`.
//!
//! `--print-prog-name=<tool>`: Go asks so for the archiver of a
//! -buildmode=c-archive build, libtool's configure for ld. clang would
//! print a path it finds (conda-forge's zig finds the build env's
//! x86_64-conda-linux-gnu-ld, w18 N15-14). `progName` answers from the
//! names the wrapper passes.
//!
//! rustc's response file (`@<tmpdir>/linker-arguments`, when the link
//! line is too long to start): one argument per line, `\` and space
//! escaped with `\`. zig reads response files with Windows' rules, so
//! `C:\\x` stays doubled and an escaped space splits a word, and no rule
//! sees the words inside. The wrapper reads it, gives the words to
//! `responseWords`, applies the rules and writes zig's own response file
//! (b15-langs F25).
const std = @import("std");
const mem = std.mem;
const Allocator = mem.Allocator;
const lib_words = @import("lib_words.zig");
const query_words = @import("query_words.zig");
const link_rules = @import("link_rules.zig");

/// A command line, without the program's name.
pub const Args = lib_words.Args;

// --- target classification ---------------------------------------------

/// What kind of target word a word is.
pub const Kind = enum {
    /// LLVM's or Rust's arch-vendor-os[-env]: four words, any vendor; or
    /// three words with vendor unknown, pc, apple or w64.
    llvm,
    /// A zig target query: `native`, or <arch>[-<os>[-<abi>]] whose first
    /// word is a zig CPU arch.
    zig,
    /// Neither.
    none,
};

/// The ABI words the rules tell apart. `none`: no fourth word (Apple's
/// triples, a zig query without an ABI). `other`: any word not listed.
pub const Abi = enum { gnu, gnullvm, musl, msvc, none, other };

/// A classified target word.
pub const Triple = struct {
    kind: Kind,
    /// null: an OS the rules do not name (wasm32-unknown-unknown's
    /// "unknown", darwin without vendor apple), or none given.
    os: ?std.Target.Os.Tag,
    /// null: an arch with no zig name, or `native`. arm64 is .aarch64,
    /// i386 to i686 are .x86, x86_64h is .x86_64.
    arch: ?std.Target.Cpu.Arch,
    abi: Abi,
};

/// The vendors of LLVM's and Rust's three-word triples
/// (aarch64-apple-darwin, x86_64-w64-mingw32), which no zig target query
/// has in its second place.
const vendors = std.StaticStringMap(void).initComptime(.{ .{"unknown"}, .{"pc"}, .{"apple"}, .{"w64"} });

/// Classify a target word. A floor is ignored: x86_64-linux-gnu.2.17 is
/// a zig query for linux, x86_64, gnu; arm64-apple-macosx11.0.0 an LLVM
/// triple for macos, aarch64.
pub fn classify(word: []const u8) Triple {
    const none: Triple = .{ .kind = .none, .os = null, .arch = null, .abi = .none };
    if (word.len == 0) return none;
    var w: [5][]const u8 = undefined;
    var n: usize = 0;
    var it = mem.splitScalar(u8, word, '-');
    while (it.next()) |p| : (n += 1) {
        if (n == w.len) return none;
        w[n] = p;
    }
    if (n == 4 or (n == 3 and vendors.has(w[1]))) {
        const vendor = w[1];
        const os = w[2];
        const env = if (n == 4) beforeDot(w[3]) else "";
        const apple = mem.eql(u8, vendor, "apple");
        const t_os: ?std.Target.Os.Tag = if (mem.eql(u8, os, "mingw32"))
            .windows
        else if (mem.startsWith(u8, os, "darwin") or mem.startsWith(u8, os, "macos"))
            (if (apple) .macos else null)
        else if (mem.eql(u8, os, "unknown"))
            null
        else
            std.meta.stringToEnum(std.Target.Os.Tag, withoutVersion(os));
        const abi: Abi = if (env.len == 0 and mem.eql(u8, os, "mingw32")) .gnu else abiOf(env);
        return .{ .kind = .llvm, .os = t_os, .arch = llvmArch(w[0]), .abi = abi };
    }
    if (n > 3) return none;
    if (mem.eql(u8, w[0], "native")) {
        return .{ .kind = .zig, .os = if (n > 1) zigOs(w[1]) else null, .arch = null, .abi = if (n > 2) abiOf(beforeDot(w[2])) else .none };
    }
    const arch = std.meta.stringToEnum(std.Target.Cpu.Arch, w[0]) orelse return none;
    return .{ .kind = .zig, .os = if (n > 1) zigOs(w[1]) else null, .arch = arch, .abi = if (n > 2) abiOf(beforeDot(w[2])) else .none };
}

/// Whether `t` is an LLVM triple of zig's <arch>-<os> target, for os
/// linux (abi gnu), windows (abi gnu or gnullvm) or macos (no abi).
/// false for any other OS and for a zig query or no triple. A wrapper
/// that accepts two platforms calls it twice.
pub fn matches(t: Triple, os: std.Target.Os.Tag, arch: std.Target.Cpu.Arch) bool {
    if (t.kind != .llvm or t.os != os or t.arch != arch) return false;
    return switch (os) {
        .linux => t.abi == .gnu,
        .windows => t.abi == .gnu or t.abi == .gnullvm,
        .macos => t.abi == .none,
        else => false,
    };
}

/// The arch macOS' `-arch <name>` names: arm64 and aarch64 are .aarch64,
/// x86_64 and x86_64h .x86_64; another zig CPU arch name is that arch;
/// else null (arm64e is no zig arch).
pub fn archOf(name: []const u8) ?std.Target.Cpu.Arch {
    if (mem.eql(u8, name, "arm64")) return .aarch64;
    if (mem.eql(u8, name, "x86_64h")) return .x86_64;
    return std.meta.stringToEnum(std.Target.Cpu.Arch, name);
}

fn llvmArch(w: []const u8) ?std.Target.Cpu.Arch {
    if (mem.eql(u8, w, "i386") or mem.eql(u8, w, "i486") or mem.eql(u8, w, "i586") or mem.eql(u8, w, "i686")) return .x86;
    return archOf(w);
}

fn zigOs(w: []const u8) ?std.Target.Os.Tag {
    return std.meta.stringToEnum(std.Target.Os.Tag, beforeDot(w));
}

fn abiOf(env: []const u8) Abi {
    if (env.len == 0) return .none;
    return std.meta.stringToEnum(Abi, env) orelse .other;
}

/// `w` up to its first `.`.
fn beforeDot(w: []const u8) []const u8 {
    return w[0 .. mem.findScalar(u8, w, '.') orelse w.len];
}

/// `w` up to its first digit (freebsd13.0: freebsd).
fn withoutVersion(w: []const u8) []const u8 {
    for (w, 0..) |c, i| if (std.ascii.isDigit(c)) return w[0..i];
    return w;
}

// --- target and -arch words --------------------------------------------

/// One target or -arch word of a command.
pub const PlatformWord = struct {
    /// where it starts in the command
    index: usize,
    /// 1 for --target=<t>; 2 for `--target <t>`, `-target <t>`, `-arch <a>`
    len: u2,
    what: enum { target, arch },
    /// the triple or the arch name, as given
    value: []const u8,
    /// classify(value) for .target; for .arch: kind .llvm, os null,
    /// arch archOf(value), abi .none
    triple: Triple,
};

/// Every target and -arch word of `args`, in order, on every OS (-arch
/// too: what a wrapper does with it is its own choice). The word after
/// another option that takes a value (`takesValue`: -o, -Xlinker,
/// -Xclang, the other -X<tool> options, -Xarch_<arch>) is that option's
/// and is skipped. A -target, --target or -arch with no next word is no
/// platform word. Allocates the list only.
pub fn platformWords(a: Allocator, args: Args) Allocator.Error![]const PlatformWord {
    var out: std.ArrayList(PlatformWord) = .empty;
    var i: usize = 0;
    while (i < args.len) : (i += 1) {
        const x = args[i];
        if (mem.startsWith(u8, x, "--target=")) {
            const v = x["--target=".len..];
            try out.append(a, .{ .index = i, .len = 1, .what = .target, .value = v, .triple = classify(v) });
            continue;
        }
        const target = mem.eql(u8, x, "--target") or mem.eql(u8, x, "-target");
        const arch = mem.eql(u8, x, "-arch");
        if (i + 1 >= args.len) continue;
        const v = args[i + 1];
        if (target) {
            try out.append(a, .{ .index = i, .len = 2, .what = .target, .value = v, .triple = classify(v) });
        } else if (arch) {
            try out.append(a, .{ .index = i, .len = 2, .what = .arch, .value = v, .triple = .{ .kind = .llvm, .os = null, .arch = archOf(v), .abi = .none } });
        }
        // a platform word's value, or another option's
        if (target or arch or takesValue(x)) i += 1;
    }
    return out.items;
}

/// `args` without the words of `drop`, a subset of platformWords(args)
/// in order. `args` itself when `drop` is empty.
pub fn without(a: Allocator, args: Args, drop: []const PlatformWord) Allocator.Error!Args {
    if (drop.len == 0) return args;
    var out: std.ArrayList([]const u8) = .empty;
    var start: usize = 0;
    for (drop) |d| {
        try out.appendSlice(a, args[start..d.index]);
        start = d.index + d.len;
    }
    try out.appendSlice(a, args[start..]);
    return out.items;
}

/// Whether the next word is `x`'s value, never a word of its own:
/// `x` is in lib_words.takes_value (-o, -Xlinker, -Xclang, -MF ...) or
/// is -Xarch_<arch>, whose value is an option for that arch only (clang's
/// driver reads it; abseil's CMake: `-Xarch_arm64 -march=armv8-a+crypto`).
pub fn takesValue(x: []const u8) bool {
    return lib_words.takes_value.has(x) or (x.len > "-Xarch_".len and mem.startsWith(u8, x, "-Xarch_"));
}

// --- link words --------------------------------------------------------

/// The unwinder names of rustc's Windows link lines, which become one
/// -lunwind; the caller's own -lunwind counts as one.
const unwinders = std.StaticStringMap(void).initComptime(.{
    .{"-lgcc_eh"}, .{"-lgcc_s"}, .{"-l:libunwind.a"}, .{"--unwindlib=libunwind"}, .{"-lunwind"},
});

/// Words of rustc's Windows link lines that are dropped.
const windows_dropped = std.StaticStringMap(void).initComptime(.{
    .{"-lmsvcrt"}, .{"-l:libpthread.a"}, .{"-nolibc"}, .{"-Wl,--disable-auto-image-base"},
});

const cortex = "-Wl,--fix-cortex-a53-843419";

/// `args` for `target` (a zig triple) with rustc's words zig cannot
/// take rewritten (see the file's doc): on every command
/// -Wl,--fix-cortex-a53-843419 dropped; on a link (no -c, -S, -E, -M or
/// -MM, and no query) -Wl,-O<digits> dropped, and on a Windows target
/// -lmsvcrt, -l:libpthread.a, -nolibc and -Wl,--disable-auto-image-base
/// dropped, the unwinder names as one -lunwind, and -Wl,<file>.def as
/// the input <file>.def. The word after an option that takes a value
/// (`takesValue`) is left as it is.
pub fn linkWords(a: Allocator, target: []const u8, args: Args) Allocator.Error!Args {
    const linking = isLink(args);
    const windows = linking and link_rules.osOf(target) == .windows;
    var out: std.ArrayList([]const u8) = .empty;
    var changed = false;
    var unwind = false;
    var i: usize = 0;
    while (i < args.len) : (i += 1) {
        const x = args[i];
        if (takesValue(x)) {
            try out.appendSlice(a, args[i..@min(i + 2, args.len)]);
            i += 1;
            continue;
        }
        if (mem.eql(u8, x, cortex) or (linking and wlOptLevel(x)) or (windows and windows_dropped.has(x))) {
            changed = true;
            continue;
        }
        if (windows and unwinders.has(x)) {
            if (!unwind) try out.append(a, "-lunwind");
            if (unwind or !mem.eql(u8, x, "-lunwind")) changed = true;
            unwind = true;
            continue;
        }
        if (windows) {
            if (wlDefFile(x)) |d| {
                try out.append(a, d);
                changed = true;
                continue;
            }
        }
        try out.append(a, x);
    }
    return if (changed) out.items else args;
}

/// Whether `args` link: no -c, -S, -E, -M or -MM, and no query
/// (query_words.isQuery).
fn isLink(args: Args) bool {
    for (args) |x| {
        for ([_][]const u8{ "-c", "-S", "-E", "-M", "-MM" }) |f| if (mem.eql(u8, x, f)) return false;
    }
    return !query_words.isQuery(args);
}

/// `x` after `prefix`, when it is longer than `prefix`.
fn after(x: []const u8, comptime prefix: []const u8) ?[]const u8 {
    return if (x.len > prefix.len and mem.startsWith(u8, x, prefix)) x[prefix.len..] else null;
}

/// `-Wl,<file>.def`, one -Wl, item not starting with `-`, `.def` in any
/// case: the file.
fn wlDefFile(x: []const u8) ?[]const u8 {
    const v = after(x, "-Wl,") orelse return null;
    if (mem.findScalar(u8, v, ',') != null or v[0] == '-') return null;
    if (v.len < 5 or !std.ascii.eqlIgnoreCase(v[v.len - 4 ..], ".def")) return null;
    return v;
}

/// `-Wl,-O<digits>`, rustc's linker optimization level.
fn wlOptLevel(x: []const u8) bool {
    const v = after(x, "-Wl,-O") orelse return false;
    for (v) |c| if (!std.ascii.isDigit(c)) return false;
    return true;
}

// --- the C++ runtime ---------------------------------------------------

/// On a link (as linkWords), `args` with -lstdc++, `-l stdc++`,
/// -l:libstdc++.so* and -lc++ (`-l c++`) as one -lc++, zig's libc++, at
/// the first one's place; -lstdc++fs, -lstdc++exp and -static-libstdc++
/// dropped. On every target: the wrapper decides when to call it.
/// -lsupc++ and -lgcc_s are left. The word after another option that
/// takes a value (`takesValue`) is left as it is.
pub fn libcxxWords(a: Allocator, args: Args) Allocator.Error!Args {
    if (!isLink(args)) return args;
    var out: std.ArrayList([]const u8) = .empty;
    var changed = false;
    var libcxx = false;
    var i: usize = 0;
    while (i < args.len) : (i += 1) {
        const x = args[i];
        const two = mem.eql(u8, x, "-l") and i + 1 < args.len;
        if (!two and takesValue(x)) {
            try out.appendSlice(a, args[i..@min(i + 2, args.len)]);
            i += 1;
            continue;
        }
        const name = if (two) args[i + 1] else after(x, "-l") orelse "";
        if (mem.eql(u8, name, "stdc++") or mem.eql(u8, name, "c++") or mem.startsWith(u8, name, ":libstdc++.so")) {
            if (!libcxx) try out.append(a, "-lc++");
            if (two or libcxx or !mem.eql(u8, x, "-lc++")) changed = true;
            libcxx = true;
        } else if (mem.eql(u8, name, "stdc++fs") or mem.eql(u8, name, "stdc++exp") or mem.eql(u8, x, "-static-libstdc++")) {
            changed = true;
        } else {
            try out.appendSlice(a, args[i .. i + @as(usize, if (two) 2 else 1)]);
        }
        if (two) i += 1;
    }
    return if (changed) out.items else args;
}

// --- rustc's native-static-libs ----------------------------------------

/// What rustc's `--print native-static-libs` note names that a zig link
/// of the static library takes another way, and is dropped: zig adds its
/// libc on every link, and macOS' libSystem is that libc.
const native_dropped = std.StaticStringMap(void).initComptime(.{ .{"-lc"}, .{"-lSystem"} });

/// The words a zig link of a Rust static library needs, for a pkg-config
/// Libs line, from `words`, rustc's `--print native-static-libs` note,
/// for `target` (a zig triple): the unwinder names (`unwinders`, as
/// linkWords knows them) as one -lunwind at the end, also on a Windows
/// target that names none; -lc and -lSystem dropped; -lsynchronization
/// lib_words' Windows name (M-5, `lib_words.rewrite`); every other word
/// kept in order. `words` itself when no word changes.
pub fn nativeStaticLibs(a: Allocator, target: []const u8, words: Args) Allocator.Error!Args {
    var out: std.ArrayList([]const u8) = .empty;
    var unwind = link_rules.osOf(target) == .windows;
    for (words) |x| {
        if (native_dropped.has(x)) continue;
        if (unwinders.has(x)) {
            unwind = true;
            continue;
        }
        try out.append(a, x);
    }
    if (unwind) try out.append(a, "-lunwind");
    const same = out.items.len == words.len and for (out.items, words) |o, w| {
        if (!mem.eql(u8, o, w)) break false;
    } else true;
    return lib_words.rewrite(a, target, if (same) words else out.items);
}

// --- --print-prog-name -------------------------------------------------

/// The tool `args` ask for with --print-prog-name=<t> or
/// -print-prog-name=<t>, or either with <t> as the next word; the first
/// such word decides. null: no question.
pub fn progNameAsked(args: Args) ?[]const u8 {
    var i: usize = 0;
    while (i < args.len) : (i += 1) {
        const x = args[i];
        if (after(x, "--print-prog-name=")) |t| return t;
        if (after(x, "-print-prog-name=")) |t| return t;
        if ((mem.eql(u8, x, "--print-prog-name") or mem.eql(u8, x, "-print-prog-name")) and i + 1 < args.len) return args[i + 1];
    }
    return null;
}

/// The answers a wrapper gives to --print-prog-name. null leaves a tool
/// to zig, which prints the bare name or a path it found.
pub const ProgTools = struct {
    ar: ?[]const u8 = null,
    ranlib: ?[]const u8 = null,
    /// The bare name by default: zig's clang would name an ld it finds
    /// (conda-forge's zig: the build env's x86_64-conda-linux-gnu-ld).
    ld: ?[]const u8 = "ld",
    /// Other tools, as name and answer.
    other: []const [2][]const u8 = &.{},
};

/// The answer to `args`' --print-prog-name question from `tools`, or
/// null: no question, or a tool `tools` does not answer. The wrapper
/// passes only tools whose files exist; a compile or link in the same
/// command does not run (clang prints and stops there too).
pub fn progName(args: Args, tools: ProgTools) ?[]const u8 {
    const t = progNameAsked(args) orelse return null;
    if (mem.eql(u8, t, "ar")) return tools.ar;
    if (mem.eql(u8, t, "ranlib")) return tools.ranlib;
    if (mem.eql(u8, t, "ld")) return tools.ld;
    for (tools.other) |o| if (mem.eql(u8, o[0], t)) return o[1];
    return null;
}

// --- rustc's response file ---------------------------------------------

/// The base name of rustc's response file, in its temporary directory.
const response_name = "linker-arguments";

/// The path in `word` when it is `@<dir>/linker-arguments` (the base
/// name after the last `/` or `\`): rustc's response file. null
/// otherwise. The wrapper reads the file.
pub fn responsePath(word: []const u8) ?[]const u8 {
    if (word.len < 2 or word[0] != '@') return null;
    const path = word[1..];
    const base = path[if (mem.findLastAny(u8, path, "/\\")) |s| s + 1 else 0..];
    return if (mem.eql(u8, base, response_name)) path else null;
}

/// The words of rustc's response file `text`: one per line, empty lines
/// skipped, a `\` before any character taking that character (rustc
/// escapes `\` and space); a `\` at the end of a line stays. Only for
/// the file responsePath names: these rules would eat the single
/// backslashes of a Windows path in any other file.
pub fn responseWords(a: Allocator, text: []const u8) Allocator.Error!Args {
    var out: std.ArrayList([]const u8) = .empty;
    var lines = mem.splitScalar(u8, text, '\n');
    while (lines.next()) |line| {
        if (line.len == 0) continue;
        var w: std.ArrayList(u8) = try .initCapacity(a, line.len);
        var j: usize = 0;
        while (j < line.len) : (j += 1) {
            if (line[j] == '\\' and j + 1 < line.len) j += 1;
            w.appendAssumeCapacity(line[j]);
        }
        try out.append(a, w.items);
    }
    return out.items;
}

// ---------------------------------------------------------------------------

const testing = std.testing;

fn expectArgs(expected: Args, actual: Args) !void {
    errdefer {
        std.debug.print("expected:", .{});
        for (expected) |x| std.debug.print(" [{s}]", .{x});
        std.debug.print("\nactual:  ", .{});
        for (actual) |x| std.debug.print(" [{s}]", .{x});
        std.debug.print("\n", .{});
    }
    try testing.expectEqual(expected.len, actual.len);
    for (expected, actual) |e, x| try testing.expectEqualStrings(e, x);
}

/// The platform words of `args` that name `os` and `arch` removed, every
/// other word kept: an LLVM triple that `matches`, an -arch whose
/// `archOf` is `arch`. No policy (what a wrapper does with the words that
/// stay is its own); it checks platformWords, classify, matches, archOf
/// and without together.
fn withoutMatching(a: Allocator, os: std.Target.Os.Tag, arch: std.Target.Cpu.Arch, args: Args) !Args {
    var drop: std.ArrayList(PlatformWord) = .empty;
    for (try platformWords(a, args)) |p| {
        const named = switch (p.what) {
            .target => matches(p.triple, os, arch),
            .arch => archOf(p.value) == arch,
        };
        if (named) try drop.append(a, p);
    }
    return without(a, args, drop.items);
}

const Platform = struct { os: std.Target.Os.Tag, arch: std.Target.Cpu.Arch, triples: []const []const u8 };

const own_triples = [_]Platform{
    // any vendor's four words (RZ-6): a distribution's, conda-forge's
    .{ .os = .linux, .arch = .x86_64, .triples = &.{ "x86_64-unknown-linux-gnu", "x86_64-pc-linux-gnu", "x86_64-conda-linux-gnu", "x86_64-redhat-linux-gnu", "x86_64-unknown-linux-gnu.2.17" } },
    .{ .os = .linux, .arch = .aarch64, .triples = &.{ "aarch64-unknown-linux-gnu", "aarch64-conda-linux-gnu" } },
    .{ .os = .macos, .arch = .x86_64, .triples = &.{ "x86_64-apple-macosx", "x86_64-apple-darwin", "x86_64-apple-macosx10.13.0" } },
    .{ .os = .macos, .arch = .aarch64, .triples = &.{ "arm64-apple-macosx", "aarch64-apple-darwin", "arm64-apple-macosx11.0.0" } },
    .{ .os = .windows, .arch = .x86_64, .triples = &.{ "x86_64-pc-windows-gnu", "x86_64-pc-windows-gnullvm", "x86_64-w64-mingw32", "x86_64-w64-windows-gnu" } },
    .{ .os = .windows, .arch = .aarch64, .triples = &.{ "aarch64-pc-windows-gnu", "aarch64-pc-windows-gnullvm", "aarch64-w64-mingw32", "aarch64-w64-windows-gnu" } },
};

test "classify: LLVM triples of the six platforms match their own, and only it" {
    for (own_triples) |k| for (k.triples) |t| {
        const c = classify(t);
        try testing.expectEqual(Kind.llvm, c.kind);
        try testing.expectEqual(k.os, c.os.?);
        try testing.expectEqual(k.arch, c.arch.?);
        for (own_triples) |o| {
            try testing.expectEqual(o.os == k.os and o.arch == k.arch, matches(c, o.os, o.arch));
        }
    };
}

test "classify: other LLVM triples, zig queries, floors and non-triples" {
    const cases = [_]struct { word: []const u8, want: Triple }{
        .{ .word = "x86_64-unknown-linux-musl", .want = .{ .kind = .llvm, .os = .linux, .arch = .x86_64, .abi = .musl } },
        .{ .word = "x86_64-pc-windows-msvc", .want = .{ .kind = .llvm, .os = .windows, .arch = .x86_64, .abi = .msvc } },
        .{ .word = "x86_64-w64-mingw32", .want = .{ .kind = .llvm, .os = .windows, .arch = .x86_64, .abi = .gnu } },
        .{ .word = "wasm32-unknown-unknown", .want = .{ .kind = .llvm, .os = null, .arch = .wasm32, .abi = .none } },
        .{ .word = "i686-unknown-linux-gnu", .want = .{ .kind = .llvm, .os = .linux, .arch = .x86, .abi = .gnu } },
        .{ .word = "x86_64-unknown-freebsd13.0", .want = .{ .kind = .llvm, .os = .freebsd, .arch = .x86_64, .abi = .none } },
        .{ .word = "x86_64-conda-linux-musl", .want = .{ .kind = .llvm, .os = .linux, .arch = .x86_64, .abi = .musl } },
        .{ .word = "x86_64-unknown-linux-gnu.2.17", .want = .{ .kind = .llvm, .os = .linux, .arch = .x86_64, .abi = .gnu } },
        .{ .word = "arm64e-apple-darwin", .want = .{ .kind = .llvm, .os = .macos, .arch = null, .abi = .none } },
        .{ .word = "x86_64-pc-darwin", .want = .{ .kind = .llvm, .os = null, .arch = .x86_64, .abi = .none } },
        .{ .word = "x86_64-linux-gnu.2.17", .want = .{ .kind = .zig, .os = .linux, .arch = .x86_64, .abi = .gnu } },
        .{ .word = "x86_64-macos.13.0", .want = .{ .kind = .zig, .os = .macos, .arch = .x86_64, .abi = .none } },
        .{ .word = "aarch64-macos.13.0-none", .want = .{ .kind = .zig, .os = .macos, .arch = .aarch64, .abi = .none } },
        .{ .word = "x86_64-windows-msvc", .want = .{ .kind = .zig, .os = .windows, .arch = .x86_64, .abi = .msvc } },
        .{ .word = "aarch64-linux-gnu", .want = .{ .kind = .zig, .os = .linux, .arch = .aarch64, .abi = .gnu } },
        .{ .word = "x86_64", .want = .{ .kind = .zig, .os = null, .arch = .x86_64, .abi = .none } },
        .{ .word = "native", .want = .{ .kind = .zig, .os = null, .arch = null, .abi = .none } },
        .{ .word = "native-linux-musl", .want = .{ .kind = .zig, .os = .linux, .arch = null, .abi = .musl } },
        .{ .word = "", .want = .{ .kind = .none, .os = null, .arch = null, .abi = .none } },
        .{ .word = "foo-bar", .want = .{ .kind = .none, .os = null, .arch = null, .abi = .none } },
        .{ .word = "arm64-macos", .want = .{ .kind = .none, .os = null, .arch = null, .abi = .none } },
        .{ .word = "a-b-c-d-e", .want = .{ .kind = .none, .os = null, .arch = null, .abi = .none } },
    };
    for (cases) |k| {
        errdefer std.debug.print("word: {s}\n", .{k.word});
        try testing.expectEqual(k.want, classify(k.word));
    }
    // a zig query, a musl, msvc or wasm triple never matches
    for ([_][]const u8{ "x86_64-linux-gnu", "x86_64-linux-gnu.2.17", "x86_64-unknown-linux-musl", "native" }) |w|
        try testing.expect(!matches(classify(w), .linux, .x86_64));
    try testing.expect(!matches(classify("x86_64-pc-windows-msvc"), .windows, .x86_64));
    try testing.expect(!matches(classify("wasm32-unknown-emscripten"), .emscripten, .wasm32));
    // a floor on the LLVM triple is ignored too
    try testing.expect(matches(classify("x86_64-unknown-linux-gnu.2.17"), .linux, .x86_64));
}

test archOf {
    try testing.expectEqual(.aarch64, archOf("arm64").?);
    try testing.expectEqual(.aarch64, archOf("aarch64").?);
    try testing.expectEqual(.x86_64, archOf("x86_64").?);
    try testing.expectEqual(.x86_64, archOf("x86_64h").?);
    try testing.expect(archOf("arm64e") == null);
    try testing.expect(archOf("i386") == null);
}

test "platform words: cc-rs's --target of a platform, every form, removed by its own; another's kept" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    for (own_triples) |k| for (k.triples) |t| {
        // cc-rs's compile (esaxx's, tok), and the split forms
        try expectArgs(
            &.{ "-O3", "-ffunction-sections", "-fPIC", "-std=c++11", "-c", "esaxx.cpp", "-o", "esaxx.o" },
            try withoutMatching(a, k.os, k.arch, &.{ "-O3", "-ffunction-sections", "-fPIC", try std.fmt.allocPrint(a, "--target={s}", .{t}), "-std=c++11", "-c", "esaxx.cpp", "-o", "esaxx.o" }),
        );
        try expectArgs(&.{ "-c", "a.c" }, try withoutMatching(a, k.os, k.arch, &.{ "-target", t, "-c", "a.c" }));
        try expectArgs(&.{ "-c", "a.c" }, try withoutMatching(a, k.os, k.arch, &.{ "-c", "a.c", "--target", t }));
    };
    // another platform's triple is a platform word that names no other
    // platform's (os, arch): it stays, the wrapper decides
    for ([_][]const u8{ "aarch64-unknown-linux-gnu", "x86_64-unknown-linux-musl", "x86_64-pc-windows-gnu", "wasm32-unknown-unknown", "i686-unknown-linux-gnu", "x86_64-apple-darwin", "aarch64-conda-linux-gnu", "x86_64-conda-linux-musl" }) |t| {
        const args: Args = &.{ try std.fmt.allocPrint(a, "--target={s}", .{t}), "-c", "a.c" };
        try testing.expectEqual(1, (try platformWords(a, args)).len);
        try testing.expectEqual(args.ptr, (try withoutMatching(a, .linux, .x86_64, args)).ptr);
    }
    // Windows on ARM: an x86_64 triple (b15-langs F29, SR-49)
    const x64: Args = &.{ "--target=x86_64-pc-windows-gnu", "-c", "a.c" };
    try testing.expectEqual(x64.ptr, (try withoutMatching(a, .windows, .aarch64, x64)).ptr);
}

test "platform words: -arch, and the value of an option that takes one skipped" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    for ([_]struct { arch: std.Target.Cpu.Arch, own: []const []const u8, other: []const u8 }{
        .{ .arch = .aarch64, .own = &.{ "arm64", "aarch64" }, .other = "x86_64" },
        .{ .arch = .x86_64, .own = &.{ "x86_64", "x86_64h" }, .other = "arm64" },
    }) |k| {
        for (k.own) |ar| {
            // rustc's link of a build script (b15-stress F3)
            try expectArgs(
                &.{ "/t/symbols.o", "-mmacosx-version-min=11.0.0", "-o", "build_script_build", "-Wl,-dead_strip", "-nodefaultlibs", "-lSystem", "-lm" },
                try withoutMatching(a, .macos, k.arch, &.{ "/t/symbols.o", "-arch", ar, "-mmacosx-version-min=11.0.0", "-o", "build_script_build", "-Wl,-dead_strip", "-nodefaultlibs", "-lSystem", "-lm" }),
            );
            try expectArgs(&.{ "-c", "a.c" }, try withoutMatching(a, .macos, k.arch, &.{ "-arch", ar, "-c", "a.c" }));
        }
        // another arch stays; a universal build loses only its own
        const other: Args = &.{ "-arch", k.other, "-c", "a.c" };
        try testing.expectEqual(other.ptr, (try withoutMatching(a, .macos, k.arch, other)).ptr);
        try expectArgs(&.{ "-arch", k.other, "-c", "a.c" }, try withoutMatching(a, .macos, k.arch, &.{ "-arch", k.own[0], "-arch", k.other, "-c", "a.c" }));
        for ([_][]const u8{ k.own[0], k.other }) |ar| for ([_][]const u8{ "-Xlinker", "-Xclang", "-Xpreprocessor", "-Xassembler", "-Xarch_arm64", "-o" }) |xt| {
            const xs: Args = &.{ "a.o", xt, "-arch", xt, ar };
            try testing.expectEqual(0, (try platformWords(a, xs)).len);
            const xtarget: Args = &.{ "-c", "a.c", xt, "-target", xt, "x86_64-unknown-linux-gnu", xt, "--target=x86_64-pc-windows-gnu" };
            try testing.expectEqual(0, (try platformWords(a, xtarget)).len);
        };
        // the driver's word after an -X<tool> pair is the driver's
        try expectArgs(&.{ "-Xlinker", "-dead_strip", "-c", "a.c" }, try withoutMatching(a, .macos, k.arch, &.{ "-Xlinker", "-dead_strip", "-arch", k.own[0], "-c", "a.c" }));
    }
    // -arch is a platform word on every OS, its value taken; a dangling
    // -arch is none
    for ([_]std.Target.Os.Tag{ .linux, .windows }) |os| {
        const ws = try platformWords(a, &.{ "-arch", "-target", "-c", "a.c" });
        try testing.expectEqual(1, ws.len);
        try testing.expectEqualStrings("-target", ws[0].value);
        try expectArgs(&.{ "-c", "a.c" }, try withoutMatching(a, os, .x86_64, &.{ "-arch", "x86_64", "-c", "a.c" }));
    }
    try testing.expectEqual(0, (try platformWords(a, &.{ "-c", "a.c", "-arch" })).len);
}

test "platform words: what they report, and zig's own queries" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const ws = try platformWords(a, &.{ "--target=x86_64-unknown-linux-gnu", "-c", "-target", "native", "a.c", "-arch", "arm64", "--target", "" });
    try testing.expectEqual(4, ws.len);
    try testing.expectEqual(0, ws[0].index);
    try testing.expectEqual(1, ws[0].len);
    try testing.expectEqualStrings("x86_64-unknown-linux-gnu", ws[0].value);
    try testing.expectEqual(Kind.llvm, ws[0].triple.kind);
    try testing.expectEqual(2, ws[1].index);
    try testing.expectEqual(2, ws[1].len);
    try testing.expectEqual(Kind.zig, ws[1].triple.kind);
    try testing.expect(ws[2].what == .arch);
    try testing.expectEqual(.aarch64, ws[2].triple.arch.?);
    try testing.expectEqual(Kind.none, ws[3].triple.kind);
    try expectArgs(&.{ "-c", "a.c" }, try without(a, &.{ "--target=x86_64-unknown-linux-gnu", "-c", "-target", "native", "a.c", "-arch", "arm64", "--target", "" }, ws));
    // a zig query never matches, its own target's neither: the caller's
    for ([_]Args{
        &.{ "-target", "x86_64-windows-msvc", "-c", "a.c" },
        &.{ "--target=aarch64-linux-gnu", "-c", "a.c" },
        &.{ "--target=x86_64-macos.13.0", "-c", "a.c" },
        &.{ "-target", "native", "-c", "a.c" },
        &.{ "-c", "a.c", "-target" },
        &.{ "-Xlinker", "--target=x", "-o", "a.out" },
    }) |args| {
        const r = try withoutMatching(a, .macos, .x86_64, args);
        try testing.expectEqual(args.ptr, r.ptr);
    }
}

test "linkWords: rustc's windows-gnu build-script link" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    // rustc 1.100.0's x86_64-pc-windows-gnu executable, static std
    const rustc: Args = &.{
        "-fno-use-linker-plugin", "-Wl,--dynamicbase",                                                            "-Wl,--disable-auto-image-base", "-m64",                                          "-Wl,--high-entropy-va",
        "C:/t/rustc1/symbols.o",  "C:/p/target/release/build/x/build_script_build-1.build_script_build.0.rcgu.o", "-L",                            "C:/rust/lib/rustlib/x86_64-pc-windows-gnu/lib", "C:/rust/lib/rustlib/x86_64-pc-windows-gnu/lib/libstd-1.rlib",
        "-lkernel32",             "-lsynchronization",                                                            "-lntdll",                       "-luserenv",                                     "-lws2_32",
        "-ldbghelp",              "-lgcc_eh",                                                                     "-l:libpthread.a",               "-lmsvcrt",                                      "-lmingwex",
        "-lmingw32",              "-lgcc",                                                                        "-lmsvcrt",                      "-lmingwex",                                     "-luser32",
        "-lkernel32",             "-Wl,--nxcompat",                                                               "-nodefaultlibs",                "-o",                                            "C:/p/target/release/build/x/build_script_build-1.exe",
        "-Wl,--gc-sections",      "-Wl,-O1",
    };
    try expectArgs(&.{
        "-fno-use-linker-plugin",                                      "-Wl,--dynamicbase",                                                            "-m64",              "-Wl,--high-entropy-va",
        "C:/t/rustc1/symbols.o",                                       "C:/p/target/release/build/x/build_script_build-1.build_script_build.0.rcgu.o", "-L",                "C:/rust/lib/rustlib/x86_64-pc-windows-gnu/lib",
        "C:/rust/lib/rustlib/x86_64-pc-windows-gnu/lib/libstd-1.rlib", "-lkernel32",                                                                   "-lsynchronization", "-lntdll",
        "-luserenv",                                                   "-lws2_32",                                                                     "-ldbghelp",         "-lunwind",
        "-lmingwex",                                                   "-lmingw32",                                                                    "-lgcc",             "-lmingwex",
        "-luser32",                                                    "-lkernel32",                                                                   "-Wl,--nxcompat",    "-nodefaultlibs",
        "-o",                                                          "C:/p/target/release/build/x/build_script_build-1.exe",                         "-Wl,--gc-sections",
    }, try linkWords(a, "x86_64-windows-gnu", rustc));
}

test "linkWords: rustc's gnullvm proc-macro link, both arches" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    for ([_][]const u8{ "x86_64-windows-gnu", "aarch64-windows-gnu" }) |t| {
        // base/windows_gnullvm.rs: -nolibc --unwindlib=libunwind
        // -static-libgcc, the export list, the import library
        try expectArgs(
            &.{ "-lunwind", "-static-libgcc", "C:/t/rustc2/symbols.o", "C:/p/target/release/deps/serde_derive-1.serde_derive.0.rcgu.o", "C:/t/rustc2/list.def", "-lkernel32", "-lmingw32", "-lmingwex", "-luser32", "-shared", "-Wl,--out-implib=C:/p/target/release/deps/libserde_derive-1.dll.a", "-o", "C:/p/target/release/deps/serde_derive-1.dll" },
            try linkWords(a, t, &.{ "-nolibc", "--unwindlib=libunwind", "-static-libgcc", "C:/t/rustc2/symbols.o", "C:/p/target/release/deps/serde_derive-1.serde_derive.0.rcgu.o", "-Wl,C:/t/rustc2/list.def", "-lkernel32", "-lmingw32", "-lmingwex", "-lmsvcrt", "-luser32", "-shared", "-Wl,--out-implib=C:/p/target/release/deps/libserde_derive-1.dll.a", "-o", "C:/p/target/release/deps/serde_derive-1.dll" }),
        );
        // the unwinder once, where the first of its names was
        try expectArgs(&.{ "-o", "x.exe", "-lunwind", "a.o" }, try linkWords(a, t, &.{ "-o", "x.exe", "--unwindlib=libunwind", "a.o", "-l:libunwind.a", "-lunwind", "-lgcc_s" }));
        // the caller's own -lunwind alone: no change
        const own: Args = &.{ "-o", "x.exe", "a.o", "-lunwind" };
        try testing.expectEqual(own.ptr, (try linkWords(a, t, own)).ptr);
    }
}

test "linkWords: compiles, other words and other OSes unchanged; -Wl,-O<n> and the cortex word dropped" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    for ([_][]const u8{ "x86_64-linux-gnu", "aarch64-linux-gnu", "aarch64-macos-none", "x86_64-windows-gnu" }) |t| {
        const compile: Args = &.{ "-c", "a.c", "-o", "a.o", "-lmsvcrt", "-nolibc", "-Wl,-O1" };
        try testing.expectEqual(compile.ptr, (try linkWords(a, t, compile)).ptr);
        try expectArgs(&.{ "-shared", "-o", "p", "a.o", "-Wl,-O", "-Wl,-Ox", "-Wl,-O1,--as-needed" }, try linkWords(a, t, &.{ "-shared", "-o", "p", "a.o", "-Wl,-O1", "-Wl,-O", "-Wl,-Ox", "-Wl,-O2", "-Wl,-O1,--as-needed" }));
        // the cortex word on every command (gifski's rayon-core build
        // script, docker linux/arm64)
        try expectArgs(
            &.{ "/t/symbols.o", "-Wl,--as-needed", "-lgcc_s", "-o", "build_script_build", "-Wl,--gc-sections", "-pie", "-nodefaultlibs" },
            try linkWords(a, "aarch64-linux-gnu", &.{ "-Wl,--fix-cortex-a53-843419", "/t/symbols.o", "-Wl,--as-needed", "-lgcc_s", "-o", "build_script_build", "-Wl,--gc-sections", "-pie", "-nodefaultlibs" }),
        );
        try expectArgs(&.{ "-c", "a.c" }, try linkWords(a, t, &.{ "-c", "a.c", "-Wl,--fix-cortex-a53-843419" }));
        // a query is no link
        const q: Args = &.{ "-v", "-Wl,-O1" };
        try testing.expectEqual(q.ptr, (try linkWords(a, t, q)).ptr);
    }
    for ([_][]const u8{ "x86_64-linux-gnu", "aarch64-macos-none" }) |t| {
        const l: Args = &.{ "-m64", "-fuse-ld=lld", "-B/rust/lib/rustlib/x86_64-unknown-linux-gnu/bin/gcc-ld", "a.o", "-lgcc_s", "-lgcc_eh", "-lmsvcrt", "-nolibc", "-l:libpthread.a", "-Wl,x.def", "-o", "p" };
        try testing.expectEqual(l.ptr, (try linkWords(a, t, l)).ptr);
    }
    // Windows: a .def that is no single -Wl, item, options, and a value
    // of another option, kept
    const w: Args = &.{ "-Wl,--output-def,x.def", "-Wl,-s", "-Wl,", "tmp.def", "-Wl,.def", "-lgcc", "-o", "p.dll", "-shared", "-l", "msvcrt", "-Xlinker", "-nolibc" };
    try testing.expectEqual(w.ptr, (try linkWords(a, "x86_64-windows-gnu", w)).ptr);
    try expectArgs(&.{ "-shared", "-o", "m.dll", "a.o", "x.DEF" }, try linkWords(a, "x86_64-windows-gnu", &.{ "-shared", "-o", "m.dll", "a.o", "-Wl,x.DEF" }));
}

test "the value of -Xarch_<arch> is skipped as platformWords skips it: linkWords and libcxxWords leave it" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    try testing.expect(takesValue("-Xarch_x86_64") and takesValue("-Xlinker") and takesValue("-o"));
    try testing.expect(!takesValue("-Xarch_") and !takesValue("-lc++") and !takesValue("--target=x"));
    for ([_][]const u8{ "-Xarch_x86_64", "-Xarch_arm64" }) |xa| {
        const w: Args = &.{ "-shared", "-o", "p.dll", "a.o", xa, "-lmsvcrt", xa, "-Wl,-O1", xa, "-lgcc_eh", xa, "-Wl,x.def" };
        try testing.expectEqual(w.ptr, (try linkWords(a, "x86_64-windows-gnu", w)).ptr);
        const l: Args = &.{ xa, "-Wl,--fix-cortex-a53-843419", "-c", "a.c" };
        try testing.expectEqual(l.ptr, (try linkWords(a, "aarch64-linux-gnu", l)).ptr);
        const cxx: Args = &.{ "-o", "m", "m.o", xa, "-lstdc++", xa, "-static-libstdc++" };
        try testing.expectEqual(cxx.ptr, (try libcxxWords(a, cxx)).ptr);
        // ... and the words after it are the driver's again
        try expectArgs(&.{ "-o", "m", "m.o", xa, "-lstdc++", "-lc++" }, try libcxxWords(a, &.{ "-o", "m", "m.o", xa, "-lstdc++", "-lstdc++" }));
        try testing.expectEqual(0, (try platformWords(a, &.{ "-c", "a.c", xa, "-arch", xa, "--target=x86_64-unknown-linux-gnu" })).len);
    }
}

test "libcxxWords: the C++ runtime is zig's libc++, once" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    try expectArgs(&.{ "-o", "m", "m.o", "-lc++", "-lm" }, try libcxxWords(a, &.{ "-o", "m", "m.o", "-lstdc++", "-lm" }));
    try expectArgs(&.{ "-o", "m", "m.o", "-lc++" }, try libcxxWords(a, &.{ "-o", "m", "m.o", "-l", "stdc++" }));
    try expectArgs(&.{ "-o", "m", "m.o", "-lc++" }, try libcxxWords(a, &.{ "-o", "m", "m.o", "-l:libstdc++.so.6" }));
    try expectArgs(&.{ "-o", "m", "m.o", "-lc++" }, try libcxxWords(a, &.{ "-o", "m", "m.o", "-lc++", "-lstdc++", "-l", "c++" }));
    try expectArgs(&.{ "-o", "m", "m.o", "-lc++" }, try libcxxWords(a, &.{ "-o", "m", "m.o", "-l", "c++" }));
    try expectArgs(&.{ "-o", "m", "m.o" }, try libcxxWords(a, &.{ "-static-libstdc++", "-o", "m", "m.o", "-lstdc++fs", "-lstdc++exp" }));
    for ([_]Args{
        &.{ "-o", "m", "m.o", "-lc++" },
        &.{ "-o", "m", "m.o", "-lsupc++", "-lgcc_s", "-l" },
        &.{ "-c", "a.cpp", "-o", "a.o", "-lstdc++" },
        &.{ "-print-file-name=libstdc++.so", "-lstdc++" },
        &.{ "-o", "m", "m.o", "-Xlinker", "-lstdc++" },
    }) |same| try testing.expectEqual(same.ptr, (try libcxxWords(a, same)).ptr);
}

test "nativeStaticLibs: gifski 1.32.0's notes (rustc 1.100.1) as zig's Libs words, six platforms" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    for ([_][]const u8{ "x86_64-linux-gnu", "aarch64-linux-gnu" }) |t| {
        try expectArgs(
            &.{ "-lutil", "-lrt", "-lpthread", "-lm", "-ldl", "-lunwind" },
            try nativeStaticLibs(a, t, &.{ "-lgcc_s", "-lutil", "-lrt", "-lpthread", "-lm", "-ldl", "-lc" }),
        );
        // every unwinder name, once, at the end
        try expectArgs(&.{ "-lm", "-lunwind" }, try nativeStaticLibs(a, t, &.{ "-lgcc_eh", "-l:libunwind.a", "-lm", "-lunwind", "-lgcc_s" }));
        // no unwinder named: none added; -lsynchronization stays
        const plain: Args = &.{ "-lm", "-lsynchronization" };
        try testing.expectEqual(plain.ptr, (try nativeStaticLibs(a, t, plain)).ptr);
    }
    for ([_][]const u8{ "x86_64-macos-none", "aarch64-macos-none" }) |t| {
        try expectArgs(&.{"-lm"}, try nativeStaticLibs(a, t, &.{ "-lSystem", "-lc", "-lm" }));
        const fw: Args = &.{ "-framework", "Security", "-liconv" };
        try testing.expectEqual(fw.ptr, (try nativeStaticLibs(a, t, fw)).ptr);
    }
    for ([_][]const u8{ "x86_64-windows-gnu", "aarch64-windows-gnu" }) |t| {
        // gnullvm's note names no unwinder; the link needs _Unwind_* and
        // _GCC_specific_handler
        try expectArgs(
            &.{ "-lkernel32", "-lntdll", "-luserenv", "-lws2_32", "-ldbghelp", "-lapi-ms-win-core-synch-l1-2-0", "-lunwind" },
            try nativeStaticLibs(a, t, &.{ "-lkernel32", "-lntdll", "-luserenv", "-lws2_32", "-ldbghelp", "-lsynchronization" }),
        );
        try expectArgs(&.{ "-lws2_32", "-lunwind" }, try nativeStaticLibs(a, t, &.{ "-lgcc_eh", "-lws2_32" }));
        const done: Args = &.{ "-lws2_32", "-lunwind" };
        try testing.expectEqual(done.ptr, (try nativeStaticLibs(a, t, done)).ptr);
        try expectArgs(&.{"-lunwind"}, try nativeStaticLibs(a, t, &.{}));
    }
}

test "progName: the wrapper's answers; ld the bare name; the first question decides" {
    const tools: ProgTools = .{ .ar = "/tc/zig-ar", .ranlib = "/tc/zig-ranlib", .other = &.{.{ "nm", "/tc/nm.exe" }} };
    try testing.expectEqualStrings("/tc/zig-ar", progName(&.{"--print-prog-name=ar"}, tools).?);
    // Go's linkerFlagSupported probe: the flag among a link's words
    try testing.expectEqualStrings("/tc/zig-ar", progName(&.{ "-m64", "-o", "/t/a.out", "--print-prog-name=ar", "/t/trivial.c" }, tools).?);
    // Go's findExtLinkTool: the name as the next word, after -arch
    try testing.expectEqualStrings("/tc/zig-ar", progName(&.{ "-arch", "arm64", "--print-prog-name", "ar" }, tools).?);
    try testing.expectEqualStrings("/tc/zig-ranlib", progName(&.{"-print-prog-name=ranlib"}, tools).?);
    try testing.expectEqualStrings("/tc/nm.exe", progName(&.{"--print-prog-name=nm"}, tools).?);
    try testing.expectEqualStrings("ld", progName(&.{"--print-prog-name=ld"}, tools).?);
    try testing.expectEqualStrings("ld", progName(&.{ "-print-prog-name", "ld" }, .{}).?);
    try testing.expect(progName(&.{"--print-prog-name=ld"}, .{ .ld = null }) == null);
    try testing.expect(progName(&.{"--print-prog-name=ar"}, .{}) == null);
    try testing.expect(progName(&.{"--print-prog-name=objdump"}, tools) == null);
    for ([_]Args{ &.{"--print-prog-name"}, &.{ "-c", "a.c" }, &.{"-print-prog-name=ld.lld"}, &.{"--print-file-name=ar"}, &.{"--print-prog-name="} }) |args|
        try testing.expect(progName(args, tools) == null);
    try testing.expectEqualStrings("nm", progNameAsked(&.{ "-print-prog-name=nm", "--print-prog-name=ar" }).?);
    try testing.expect(progNameAsked(&.{"--print-file-name=ar"}) == null);
}

test "rustc's response file: its path, and its words read with GNU rules" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    try testing.expectEqualStrings("/t/rustcX/linker-arguments", responsePath("@/t/rustcX/linker-arguments").?);
    try testing.expectEqualStrings("C:\\t\\rustcX\\linker-arguments", responsePath("@C:\\t\\rustcX\\linker-arguments").?);
    try testing.expectEqualStrings("linker-arguments", responsePath("@linker-arguments").?);
    for ([_][]const u8{ "@", "@x/objects.rsp", "/t/linker-arguments", "@x/linker-arguments.txt", "" }) |w|
        try testing.expect(responsePath(w) == null);
    // rustc's Escape (link.rs): `\` and space escaped, one argument per line
    const text =
        \\-nolibc
        \\C:\\Users\\R\ user\\t\\symbols.o
        \\-Wl,C:\\Users\\R\ user\\t\\list.def
        \\-lmsvcrt
        \\
        \\--unwindlib=libunwind
        \\-o
        \\C:\\p\\target\\release\\deps\\m-1.dll
        \\trailing\
        \\
    ;
    try expectArgs(&.{ "-nolibc", "C:\\Users\\R user\\t\\symbols.o", "-Wl,C:\\Users\\R user\\t\\list.def", "-lmsvcrt", "--unwindlib=libunwind", "-o", "C:\\p\\target\\release\\deps\\m-1.dll", "trailing\\" }, try responseWords(a, text));
    try testing.expectEqual(0, (try responseWords(a, "")).len);
    // rustc escapes no `"` (gnu flavor: `\` and space only): a quote is
    // the word's own character, also after an escaped space or a `\`
    const quoted =
        \\-DNAME="a\ b"
        \\-Wl,--version-script="C:\\t\\v.map"
        \\say"hi
        \\\"
        \\
    ;
    try expectArgs(&.{ "-DNAME=\"a b\"", "-Wl,--version-script=\"C:\\t\\v.map\"", "say\"hi", "\"" }, try responseWords(a, quoted));
}
