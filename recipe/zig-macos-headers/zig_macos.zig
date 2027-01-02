//! zig_macos: the linker stubs of zig-macos/, the files of the conda package
//! zig-macos-headers (share/zig-macos): a <X>.framework/<X>.tbd per
//! framework and a lib<n>.tbd per library of /usr/lib that packages link.
//! std only. Run from this directory.
//!
//! A stub says what dyld knows the library as (it is on every Mac, in
//! dyld's shared cache; no file is there), for both architectures, and the
//! names a link may bind to it: the functions and variables that the open
//! headers beside the stubs (zig-macos/include) declare. So no name is
//! copied from Apple's SDK, and a header and its stub agree. A stub with
//! no header is for packages that only link the framework.
//!
//! Write the stubs, when a header or the table below changed ($ZIG: any
//! zig, it preprocesses the headers):
//!
//!   zig run zig_macos.zig -- "$ZIG" zig-macos
//!
//! With --check first it only compares them with what the headers give: 1,
//! naming the stub, when one differs (the recipe's build does this). `zig
//! test zig_macos.zig` also holds the directory to its table of origins,
//! SOURCES.tsv: a row per header, and the sha256 of each that is its
//! origin's file unchanged; the licences to the recipe's `license` and to
//! licenses/; and the names to both kinds of file system.
const std = @import("std");
const mem = std.mem;
const Io = std.Io;

pub const Stub = struct {
    /// The files, below the directory: one, or a second name of the same
    /// (libobjc.A.tbd, which a re-export is looked up as)
    paths: []const []const u8,
    /// What dyld knows the library as
    install_name: []const u8,
    /// Libraries whose names a link may bind to this one: dyld looks a name
    /// up in the library the link bound it to, and then in those alone.
    /// As `dyld_info -linked_dylibs` says on a Mac, and each has a stub
    /// here, where zig's linker looks for it by its base name.
    reexports: []const []const u8 = &.{},
    /// The headers it exports the declarations of, as an #include names them
    headers: []const []const u8 = &.{},
    /// Of those, the declarations in files below these directories of
    /// include/, or in these files
    of: []const []const u8 = &.{},
    /// Exported names that no header here declares
    extra: []const []const u8 = &.{},
    /// Names a header declares and the library does not export (`dyld_info
    /// -exports`, macOS 26.6 on x86_64 and 26.4 on arm64)
    absent: []const []const u8 = &.{},
    /// Its Objective-C classes
    classes: []const []const u8 = &.{},
};

fn tbd(comptime name: []const u8) []const []const u8 {
    return &.{"Frameworks/" ++ name ++ ".framework/" ++ name ++ ".tbd"};
}

fn installed(comptime name: []const u8, comptime version: []const u8) []const u8 {
    return "/System/Library/Frameworks/" ++ name ++ ".framework/Versions/" ++ version ++ "/" ++ name;
}

const libobjc = "/usr/lib/libobjc.A.dylib";

pub const stubs = [_]Stub{
    .{
        .paths = tbd("CoreFoundation"),
        .install_name = installed("CoreFoundation", "A"),
        .reexports = &.{libobjc},
        .headers = &.{"CoreFoundation/CoreFoundation.h"},
        .of = &.{"CoreFoundation"},
        // what CFSTR("...") compiles to
        .extra = &.{"___CFConstantStringClassReference"},
    },
    .{
        .paths = tbd("CoreServices"),
        .install_name = installed("CoreServices", "A"),
        .reexports = &.{installed("CoreFoundation", "A")},
        .headers = &.{"CoreServices/CoreServices.h"},
        .of = &.{"CoreServices"},
    },
    .{
        .paths = tbd("Security"),
        .install_name = installed("Security", "A"),
        .headers = &.{ "Security/Security.h", "Security/SecureTransport.h" },
        .of = &.{"Security"},
    },
    .{
        .paths = tbd("IOKit"),
        .install_name = installed("IOKit", "A"),
        .headers = &.{ "IOKit/IOKitLib.h", "IOKit/ps/IOPowerSources.h" },
        .of = &.{"IOKit"},
    },
    .{
        .paths = tbd("AppKit"),
        .install_name = installed("AppKit", "C"),
        .reexports = &.{installed("Foundation", "C")},
        .classes = &.{ "NSRunningApplication", "NSWorkspace" },
    },
    // packages only link these
    .{
        .paths = tbd("Foundation"),
        .install_name = installed("Foundation", "C"),
        .reexports = &.{ libobjc, installed("CoreFoundation", "A") },
    },
    .{ .paths = tbd("SystemConfiguration"), .install_name = installed("SystemConfiguration", "A") },
    .{
        .paths = tbd("ApplicationServices"),
        .install_name = installed("ApplicationServices", "A"),
        .reexports = &.{installed("CoreServices", "A")},
    },
    .{
        .paths = tbd("Carbon"),
        .install_name = installed("Carbon", "A"),
        .reexports = &.{installed("ApplicationServices", "A")},
    },
    // packages link it for a few routines they declare themselves; these names
    // (vForce's vvexp; of the reference BLAS and LAPACK those that CMake's
    // FindBLAS and FindLAPACK, and CBLAS users, ask for) let a test program link
    .{
        .paths = tbd("Accelerate"),
        .install_name = installed("Accelerate", "A"),
        .extra = &.{ "_cblas_dgemm", "_cblas_sgemm", "_cheev_", "_dgemm_", "_sgemm_", "_vvexp" },
    },
    .{
        .paths = &.{ "lib/libobjc.tbd", "lib/libobjc.A.tbd" },
        .install_name = libobjc,
        // what the compiler refers to for Objective-C code (objc4's
        // runtime/objc-abi.h and objc-exception.mm)
        .extra = &.{
            "_OBJC_EHTYPE_id",              "_objc_ehtype_vtable",
            "___objc_personality_v0",       "__objc_empty_cache",
            "_objc_alloc",                  "_objc_allocWithZone",
            "_objc_alloc_init",             "_objc_autorelease",
            "_objc_autoreleasePoolPop",     "_objc_autoreleasePoolPush",
            "_objc_autoreleaseReturnValue", "_objc_begin_catch",
            "_objc_copyStruct",             "_objc_end_catch",
            "_objc_enumerationMutation",    "_objc_exception_rethrow",
            "_objc_exception_throw",        "_objc_getClass",
            "_objc_getProperty",            "_objc_lookUpClass",
            "_objc_msgSend",                "_objc_msgSendSuper",
            "_objc_msgSendSuper2",          "_objc_opt_class",
            "_objc_opt_isKindOfClass",      "_objc_opt_new",
            "_objc_opt_respondsToSelector", "_objc_opt_self",
            "_objc_release",                "_objc_retain",
            "_objc_retainAutorelease",      "_objc_retainAutoreleasedReturnValue",
            "_objc_setProperty",            "_objc_storeStrong",
            "_objc_sync_enter",             "_objc_sync_exit",
            "_objc_terminate",              "_sel_registerName",
        },
        .classes = &.{"NSObject"},
    },
    .{
        .paths = &.{"lib/libresolv.tbd"},
        .install_name = "/usr/lib/libresolv.9.dylib",
        .headers = &.{"resolv.h"},
        .of = &.{ "resolv.h", "arpa/nameser.h" },
        .absent = &.{"__res"},
    },
    .{
        .paths = &.{"lib/libsasl2.tbd"},
        .install_name = "/usr/lib/libsasl2.2.dylib",
        .headers = &.{ "sasl/sasl.h", "sasl/saslutil.h" },
        .of = &.{"sasl"},
        .absent = &.{"_sasl_strlower"},
    },
};

/// The architectures R is built for on macOS: zig's name, and a stub's.
/// arm64e is how Apple's own stubs spell arm64 since Xcode 26.4, and zig's
/// linker takes either.
const arches = [_]struct { zig: []const u8, tbd: []const u8 }{
    .{ .zig = "x86_64", .tbd = "x86_64-macos" },
    .{ .zig = "aarch64", .tbd = "arm64-macos, arm64e-macos" },
};

const Names = std.StringArrayHashMapUnmanaged(void);

/// A C token of a preprocessed file: an identifier or number, a string (with
/// its quotes) or one character.
const Token = struct { text: []const u8, file: []const u8 };

/// The tokens of `text`, clang's -E output, each with the file the last
/// line marker (`# 12 "path" 1 3`) named. Pragmas are left out.
fn tokens(a: mem.Allocator, text: []const u8) ![]const Token {
    var out: std.ArrayList(Token) = .empty;
    var file: []const u8 = "";
    var i: usize = 0;
    var line_start = true;
    while (i < text.len) {
        const c = text[i];
        if (c == '\n') {
            line_start = true;
            i += 1;
        } else if (std.ascii.isWhitespace(c)) {
            i += 1;
        } else if (c == '#' and line_start) {
            const end = mem.findScalarPos(u8, text, i, '\n') orelse text.len;
            const line = text[i..end];
            if (mem.findScalar(u8, line, '"')) |q| {
                const rest = line[q + 1 ..];
                if (line.len > 2 and std.ascii.isDigit(line[2])) file = rest[0 .. mem.findScalarLast(u8, rest, '"') orelse rest.len];
            }
            i = end;
        } else {
            line_start = false;
            const from = i;
            if (c == '"' or c == '\'') {
                i += 1;
                while (i < text.len and text[i] != c) i += if (text[i] == '\\') 2 else 1;
                i = @min(i + 1, text.len);
            } else if (std.ascii.isAlphanumeric(c) or c == '_' or c == '$') {
                while (i < text.len and (std.ascii.isAlphanumeric(text[i]) or text[i] == '_' or text[i] == '$')) i += 1;
            } else i += 1;
            try out.append(a, .{ .text = text[from..i], .file = file });
        }
    }
    return out.items;
}

fn isIdent(t: []const u8) bool {
    return std.ascii.isAlphabetic(t[0]) or t[0] == '_';
}

/// A type's words, which a declared name never is
const words = std.StaticStringMap(void).initComptime(.{
    .{"const"},             .{"volatile"},         .{"restrict"},      .{"__restrict"},
    .{"unsigned"},          .{"signed"},           .{"int"},           .{"char"},
    .{"short"},             .{"long"},             .{"float"},         .{"double"},
    .{"void"},              .{"_Bool"},            .{"_Nullable"},     .{"_Nonnull"},
    .{"_Null_unspecified"}, .{"_Nullable_result"}, .{"__extension__"}, .{"extern"},
});

/// The index after the group that opens at `i` (`(`, `[` or `{`).
fn skipGroup(ts: []const Token, i: usize) usize {
    var depth: usize = 0;
    var k = i;
    while (k < ts.len) : (k += 1) {
        switch (ts[k].text[0]) {
            '(', '[', '{' => depth += 1,
            ')', ']', '}' => {
                depth -= 1;
                if (depth == 0) return k + 1;
            },
            else => {},
        }
    }
    return ts.len;
}

/// Adds the names that the declaration `ts` (without its `;`) makes a link
/// bind, as the linker spells them: a function's, or those of `extern`
/// variables. None for a typedef, a static or inline definition, a tag's
/// declaration, or one that macOS does not have (API_UNAVAILABLE(macos)).
fn declared(a: mem.Allocator, all: []const Token, names: *Names) !void {
    // attributes and the assembler name out of the way
    var ts: std.ArrayList(Token) = .empty;
    var label: ?[]const u8 = null;
    var i: usize = 0;
    while (i < all.len) {
        const t = all[i].text;
        const attribute = mem.eql(u8, t, "__attribute__");
        if ((attribute or mem.eql(u8, t, "__asm") or mem.eql(u8, t, "__asm__")) and i + 1 < all.len and all[i + 1].text[0] == '(') {
            const end = skipGroup(all, i + 1);
            if (attribute) {
                for (all[i..end], i..) |x, k| {
                    if (mem.eql(u8, x.text, "macos") and mem.eql(u8, all[k - 2].text, "availability") and mem.eql(u8, all[k + 2].text, "unavailable")) return;
                }
            } else {
                var s: std.ArrayList(u8) = .empty;
                for (all[i..end]) |x| if (x.text[0] == '"') try s.appendSlice(a, x.text[1 .. x.text.len - 1]);
                label = s.items;
            }
            i = end;
            continue;
        }
        if (mem.eql(u8, t, "typedef") or mem.eql(u8, t, "static") or mem.eql(u8, t, "_Static_assert")) return;
        try ts.append(a, all[i]);
        i += 1;
    }
    const d = ts.items;
    if (d.len < 2) return;
    // each declarator, up to a comma outside every group: the name is the
    // identifier before the first `(` or `[`, `(*name` inside a group that
    // starts with a star, or the last one
    var external = false;
    var tag = false;
    var start: usize = 0;
    i = 0;
    while (start < d.len) {
        var name: ?[]const u8 = null;
        var function = false;
        var idents: usize = 0;
        i = start;
        while (i < d.len and d[i].text[0] != ',') {
            const t = d[i].text;
            if (mem.eql(u8, t, "extern")) external = true;
            if (start == 0 and (mem.eql(u8, t, "struct") or mem.eql(u8, t, "union") or mem.eql(u8, t, "enum"))) {
                // the tag is not a declared name
                tag = true;
                i += 1;
                if (i < d.len and isIdent(d[i].text)) i += 1;
                if (i < d.len and d[i].text[0] == '{') i = skipGroup(d, i);
                idents += 1;
                continue;
            }
            if (isIdent(t)) {
                if (!words.has(t)) {
                    if (!function) name = t;
                }
                idents += 1;
            } else if (t[0] == '(' and !function) {
                if (i + 1 < d.len and (d[i + 1].text[0] == '*' or d[i + 1].text[0] == '^')) {
                    var k = i + 2;
                    while (k < d.len and (!isIdent(d[k].text) or words.has(d[k].text))) k += 1;
                    name = if (k < d.len) d[k].text else null;
                    // `void (*f(int))(int)`: a function that returns one
                    function = true;
                    if (k + 1 < d.len and d[k + 1].text[0] != '(' and !external) name = null;
                } else {
                    function = name != null;
                    if (function and idents < 2) name = null;
                }
                i = skipGroup(d, i);
                continue;
            } else if (t[0] == '[' or t[0] == '{') {
                i = skipGroup(d, i);
                continue;
            } else if (t[0] == '=') return;
            i += 1;
        }
        // a variable is another file's only with `extern`; `struct x` alone
        // declares a tag
        const variable = !function and external and (idents >= 2 or start > 0);
        if (name) |n| if (function or variable) {
            const symbol = label orelse try std.fmt.allocPrint(a, "_{s}", .{n});
            try names.put(a, symbol, {});
        };
        start = i + 1;
    }
}

/// The names that clang's -E output `text` declares in the files `of`
/// (Stub.of) of the directory `include`.
pub fn exported(a: mem.Allocator, text: []const u8, include: []const u8, of: []const []const u8) !Names {
    var names: Names = .empty;
    const ts = try tokens(a, text);
    var start: usize = 0;
    var i: usize = 0;
    while (i < ts.len) {
        const c = ts[i].text[0];
        if (c == '(' or c == '[') {
            i = skipGroup(ts, i);
            continue;
        }
        if (c == '{') {
            // a function's body ends the declaration, with no `;`
            const body = i > start and ts[i - 1].text[0] == ')' and !mem.eql(u8, ts[start].text, "typedef");
            i = skipGroup(ts, i);
            if (body) start = i;
            continue;
        }
        if (c == ';') {
            const d = ts[start..i];
            if (d.len > 0 and mine(d[0].file, include, of)) try declared(a, d, &names);
            start = i + 1;
        }
        i += 1;
    }
    return names;
}

fn mine(file: []const u8, include: []const u8, of: []const []const u8) bool {
    if (!mem.startsWith(u8, file, include) or file.len <= include.len + 1) return false;
    const sub = file[include.len + 1 ..];
    for (of) |o| {
        if (mem.startsWith(u8, sub, o) and (sub.len == o.len or sub[o.len] == '/')) return true;
    }
    return false;
}

fn less(_: void, x: []const u8, y: []const u8) bool {
    return mem.lessThan(u8, x, y);
}

/// The words of a YAML flow list that starts in column 21, in lines of at
/// most 100 columns.
fn list(w: *Io.Writer, xs: []const []const u8) !void {
    const indent: [23]u8 = @splat(' ');
    try w.writeAll("[ ");
    var col: usize = indent.len;
    for (xs, 0..) |x, i| {
        const last = i + 1 == xs.len;
        if (col > indent.len and col + x.len + 2 > 100) {
            try w.print("\n{s}", .{indent});
            col = indent.len;
        } else if (i > 0) try w.writeAll(" ");
        try w.print("{s}{s}", .{ x, if (last) "" else "," });
        col += x.len + 2;
    }
    try w.writeAll(" ]\n");
}

/// The text of `s`, version 4 of Apple's format; `names`: what each of
/// `arches` exports.
pub fn render(a: mem.Allocator, s: Stub, names: [arches.len]Names) ![]u8 {
    var out: Io.Writer.Allocating = .init(a);
    const w = &out.writer;
    const all = arches[0].tbd ++ ", " ++ arches[1].tbd;
    try w.print(
        \\--- !tapi-tbd
        \\tbd-version:     4
        \\targets:         [ {s} ]
        \\install-name:    '{s}'
        \\
    , .{ all, s.install_name });
    if (s.reexports.len > 0) {
        var quoted: std.ArrayList([]const u8) = .empty;
        for (s.reexports) |r| try quoted.append(a, try std.fmt.allocPrint(a, "'{s}'", .{r}));
        try w.print("reexported-libraries:\n  - targets:         [ {s} ]\n    libraries:       ", .{all});
        try list(w, quoted.items);
    }
    // a name of every architecture once, then each one's own
    var both: std.ArrayList([]const u8) = .empty;
    var own: [arches.len]std.ArrayList([]const u8) = @splat(.empty);
    for (names, 0..) |n, i| for (n.keys()) |x| {
        for (s.absent) |y| {
            if (mem.eql(u8, x, y)) break;
        } else if (!names[1 - i].contains(x)) {
            try own[i].append(a, x);
        } else if (i == 0) try both.append(a, x);
    };
    try both.appendSlice(a, s.extra);
    var any = false;
    for ([_][]const u8{ all, arches[0].tbd, arches[1].tbd }, [_][]const []const u8{ both.items, own[0].items, own[1].items }, 0..) |t, xs, i| {
        const classes: []const []const u8 = if (i == 0) s.classes else &.{};
        if (xs.len == 0 and classes.len == 0) continue;
        if (!any) try w.writeAll("exports:\n");
        any = true;
        try w.print("  - targets:         [ {s} ]\n", .{t});
        const sorted = try a.dupe([]const u8, xs);
        mem.sort([]const u8, sorted, {}, less);
        if (sorted.len > 0) {
            try w.writeAll("    symbols:         ");
            try list(w, sorted);
        }
        if (classes.len > 0) {
            try w.writeAll("    objc-classes:    ");
            try list(w, classes);
        }
    }
    try w.writeAll("...\n");
    return out.written();
}

pub fn main(init: std.process.Init) !u8 {
    const a = init.arena.allocator();
    const io = init.io;
    const argv = try init.minimal.args.toSlice(a);
    var args: []const []const u8 = argv[1..];
    const check = args.len > 0 and mem.eql(u8, args[0], "--check");
    if (check) args = args[1..];
    if (args.len != 2) {
        std.debug.print("usage: zig run zig_macos.zig -- [--check] <zig> <zig-macos>\n", .{});
        return 2;
    }
    const zig, const dir = args[0..2].*;
    const include = try std.fmt.allocPrint(a, "{s}/include", .{mem.trimEnd(u8, dir, "/")});
    var stale: usize = 0;
    for (stubs) |s| {
        var names: [arches.len]Names = @splat(.empty);
        if (s.headers.len > 0) for (arches, &names) |arch, *n| {
            var cmd: std.ArrayList([]const u8) = .empty;
            // -idirafter, as the README has it: zig's own headers first
            try cmd.appendSlice(a, &.{ zig, "cc", "-target", try std.fmt.allocPrint(a, "{s}-macos.13.0", .{arch.zig}), "-E", "-x", "c", "-idirafter", include });
            for (s.headers) |h| try cmd.appendSlice(a, &.{ "-include", h });
            try cmd.append(a, if (@import("builtin").os.tag == .windows) "NUL" else "/dev/null");
            const r = try std.process.run(a, io, .{ .argv = cmd.items });
            if (r.term != .exited or r.term.exited != 0) {
                std.debug.print("{s}: {s} could not preprocess its headers:\n{s}\n", .{ s.paths[0], zig, r.stderr });
                return 1;
            }
            n.* = try exported(a, r.stdout, include, s.of);
        };
        const text = try render(a, s, names);
        for (s.paths) |p| {
            const file = try std.fmt.allocPrint(a, "{s}/{s}", .{ dir, p });
            if (check) {
                const have = Io.Dir.cwd().readFileAlloc(io, file, a, .limited(16 << 20)) catch "";
                if (mem.eql(u8, have, text)) continue;
                std.debug.print("{s} is not what its headers give: run zig_macos.zig without --check\n", .{file});
                stale += 1;
                continue;
            }
            try Io.Dir.cwd().createDirPath(io, std.fs.path.dirname(file).?);
            try Io.Dir.cwd().writeFile(io, .{ .sub_path = file, .data = text });
            std.debug.print("{s}: {d} names\n", .{ p, names[0].count() + s.extra.len + s.classes.len });
        }
    }
    return if (stale > 0) 1 else 0;
}

// ---------------------------------------------------------------------------

const testing = std.testing;

fn expectNames(expected: []const []const u8, text: []const u8) !void {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const got = try exported(arena.allocator(), text, "/i", &.{ "A", "b.h" });
    errdefer for (got.keys()) |k| std.debug.print("got: {s}\n", .{k});
    try testing.expectEqual(expected.len, got.count());
    for (expected, got.keys()) |e, g| try testing.expectEqualStrings(e, g);
}

test "exported: functions and extern variables, as the linker spells them" {
    try expectNames(&.{ "_CFGetTypeID", "_f", "_kA", "_kB", "_g", "_cb", "_signal", "_table", "_res", "_mk" },
        \\# 1 "/i/A/a.h" 1 3
        \\extern CFTypeID CFGetTypeID(CFTypeRef cf);
        \\int f(void) __attribute__((availability(macos,introduced=10.7))) __attribute__((cf_returns_retained));
        \\extern const CFStringRef kA __attribute__((availability(macos,introduced=10.7))), kB;
        \\struct s * _Nullable g(int (*callback)(void *info), const char *const names[], void (^b)(int));
        \\extern void (*cb)(int, const char *);
        \\void (*signal(int, void (*)(int)))(int);
        \\extern const struct res_sym table[];
        \\extern struct __res_state res;
        \\enum kind mk(enum kind k);
        \\
    );
}

test "exported: no typedef, tag, static or inline definition, nor what macOS lacks" {
    try expectNames(&.{"_last"},
        \\# 1 "/i/b.h" 1 3
        \\typedef struct { int a; void (*f)(void); } T;
        \\typedef int __CF_ENUM_x; enum x : int; typedef enum x x; enum x : int { one, two = (1 << 3) };
        \\struct tag { int a; };
        \\struct other;
        \\static __inline__ int h(int a) { if (a) { return f(a); } return 0; }
        \\static const long kNotFound = -1;
        \\#pragma clang assume_nonnull begin
        \\extern const T ios __attribute__((availability(ios,introduced=2))) __attribute__((availability(macos,unavailable)));
        \\extern void phone(void) __attribute__((availability(macos,unavailable)));
        \\extern int last(void) __attribute__((availability(ios,unavailable)));
        \\
    );
}

test "exported: only the asked files' declarations; an assembler name is the name" {
    try expectNames(&.{ "_mine", "_Copy$LEGACYMAC" },
        \\# 1 "/usr/A/a.h" 1 3
        \\int other(void);
        \\# 1 "/i/Abc/a.h" 1 3
        \\int notA(void);
        \\# 5 "/i/A/sub/a.h" 2 3
        \\int mine(void);
        \\int Copy(int a) __asm("_" "Copy" "$LEGACYMAC") __attribute__((availability(macos,introduced=10.3)));
        \\# 9 "/i/c.h" 2 3
        \\int more(void);
        \\
    );
}

test "render: both architectures, each one's own names apart, absent ones out" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var names: [arches.len]Names = @splat(.empty);
    for ([_][]const u8{ "_b", "_a", "_gone" }) |n| for (&names) |*x| try x.put(a, n, {});
    try names[1].put(a, "_c$LEGACYMAC", {});
    try testing.expectEqualStrings(
        \\--- !tapi-tbd
        \\tbd-version:     4
        \\targets:         [ x86_64-macos, arm64-macos, arm64e-macos ]
        \\install-name:    '/usr/lib/libx.1.dylib'
        \\reexported-libraries:
        \\  - targets:         [ x86_64-macos, arm64-macos, arm64e-macos ]
        \\    libraries:       [ '/usr/lib/libobjc.A.dylib' ]
        \\exports:
        \\  - targets:         [ x86_64-macos, arm64-macos, arm64e-macos ]
        \\    symbols:         [ __hidden, _a, _b ]
        \\    objc-classes:    [ K ]
        \\  - targets:         [ arm64-macos, arm64e-macos ]
        \\    symbols:         [ _c$LEGACYMAC ]
        \\...
        \\
    , try render(a, .{
        .paths = &.{"lib/libx.tbd"},
        .install_name = "/usr/lib/libx.1.dylib",
        .reexports = &.{libobjc},
        .extra = &.{"__hidden"},
        .absent = &.{"_gone"},
        .classes = &.{"K"},
    }, names));
    // a library packages only link
    try testing.expectEqualStrings(
        \\--- !tapi-tbd
        \\tbd-version:     4
        \\targets:         [ x86_64-macos, arm64-macos, arm64e-macos ]
        \\install-name:    '/System/Library/Frameworks/Carbon.framework/Versions/A/Carbon'
        \\...
        \\
    , try render(a, .{ .paths = tbd("Carbon"), .install_name = installed("Carbon", "A") }, @splat(.empty)));
}

test "every re-export has a stub where zig looks for it" {
    for (stubs) |s| for (s.reexports) |r| {
        const base = std.fs.path.basename(r);
        for (stubs) |x| {
            if (!mem.eql(u8, x.install_name, r)) continue;
            // a framework by its name, a library without its .dylib
            const stem = if (mem.endsWith(u8, base, ".dylib")) base[0 .. base.len - ".dylib".len] else base;
            for (x.paths) |p| {
                if (mem.eql(u8, std.fs.path.stem(p), stem)) break;
            } else return error.NoStubByThatName;
            break;
        } else return error.NoStub;
    };
}

/// The package's files, as `zig test` from this directory sees them
const tree = "zig-macos";

test "SOURCES.tsv: a row per header, unchanged files with their origin's sha256" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const io = testing.io;
    const cwd = Io.Dir.cwd();
    const text = try cwd.readFileAlloc(io, tree ++ "/SOURCES.tsv", a, .limited(1 << 20));
    var rows: std.StringArrayHashMapUnmanaged(void) = .empty;
    var lines = mem.splitScalar(u8, mem.trimEnd(u8, text, "\n"), '\n');
    try testing.expectEqualStrings("file\torigin\ttag\tsha256 of the origin\tlicence\tnote", lines.first());
    while (lines.next()) |line| {
        errdefer std.debug.print("SOURCES.tsv: {s}\n", .{line});
        var cells = mem.splitScalar(u8, line, '\t');
        const file = cells.first();
        const origin = cells.next().?;
        const tag = cells.next().?;
        const sha = cells.next().?;
        const licence = cells.next().?;
        const note = cells.next().?;
        try testing.expect(cells.next() == null and licence.len > 0);
        try rows.put(a, file, {});
        const data = try cwd.readFileAlloc(io, try std.fmt.allocPrint(a, tree ++ "/include/{s}", .{file}), a, .limited(1 << 20));
        if (!mem.eql(u8, note, "-")) continue; // changed or made here: the note says how
        try testing.expect(mem.startsWith(u8, origin, "https://github.com/") and mem.find(u8, origin, tag) != null);
        var d: [std.crypto.hash.sha2.Sha256.digest_length]u8 = undefined;
        std.crypto.hash.sha2.Sha256.hash(data, &d, .{});
        try testing.expectEqualStrings(sha, &std.fmt.bytesToHex(d, .lower));
    }
    var dir = try cwd.openDir(io, tree ++ "/include", .{ .iterate = true });
    defer dir.close(io);
    var it = try dir.walk(a);
    defer it.deinit();
    var n: usize = 0;
    while (try it.next(io)) |e| if (e.kind == .file) {
        const sub = try mem.replaceOwned(u8, a, e.path, "\\", "/");
        errdefer std.debug.print("no row in SOURCES.tsv: {s}\n", .{sub});
        try testing.expect(rows.contains(sub));
        n += 1;
    };
    try testing.expectEqual(rows.count(), n);
}

/// Adds the files below `dir_path` to `files`, by their paths there with `/`.
fn eachFile(a: mem.Allocator, dir_path: []const u8, files: *std.ArrayList([]const u8)) !void {
    var dir = try Io.Dir.cwd().openDir(testing.io, dir_path, .{ .iterate = true });
    defer dir.close(testing.io);
    var it = try dir.walk(a);
    defer it.deinit();
    while (try it.next(testing.io)) |e| if (e.kind == .file) try files.append(a, try mem.replaceOwned(u8, a, e.path, "\\", "/"));
}

test "licences: SOURCES.tsv's, licenses/'s and the recipe's `license` are the same" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var used: std.StringArrayHashMapUnmanaged(void) = .empty;
    const text = try Io.Dir.cwd().readFileAlloc(testing.io, tree ++ "/SOURCES.tsv", a, .limited(1 << 20));
    var lines = mem.splitScalar(u8, mem.trimEnd(u8, text, "\n"), '\n');
    _ = lines.first();
    while (lines.next()) |line| {
        var cells = mem.splitScalar(u8, line, '\t');
        for (0..4) |_| _ = cells.next();
        var parts = mem.splitSequence(u8, cells.next().?, " AND ");
        while (parts.next()) |p| try used.put(a, p, {});
    }
    const recipe = try Io.Dir.cwd().readFileAlloc(testing.io, "recipe.yaml", a, .limited(1 << 20));
    const key = "\n  license: ";
    const from = mem.indexOf(u8, recipe, key).? + key.len;
    var stated: usize = 0;
    var parts = mem.splitSequence(u8, recipe[from..mem.indexOfScalarPos(u8, recipe, from, '\n').?], " AND ");
    while (parts.next()) |p| : (stated += 1) {
        errdefer std.debug.print("recipe.yaml's license, not in SOURCES.tsv: {s}\n", .{p});
        try testing.expect(used.contains(p));
    }
    try testing.expectEqual(used.count(), stated);
    var files: std.ArrayList([]const u8) = .empty;
    try eachFile(a, tree ++ "/licenses", &files);
    try testing.expectEqual(used.count(), files.items.len);
    for (used.keys()) |k| {
        const name = try mem.replaceOwned(u8, a, k, " ", "-");
        errdefer std.debug.print("no text: licenses/{s}\n", .{name});
        for (files.items) |f| {
            if (mem.eql(u8, f, name)) break;
        } else return error.NoLicenceText;
    }
}

test "licences: what a header says of its own is in its row of SOURCES.tsv" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const text = try Io.Dir.cwd().readFileAlloc(testing.io, tree ++ "/SOURCES.tsv", a, .limited(1 << 20));
    var lines = mem.splitScalar(u8, mem.trimEnd(u8, text, "\n"), '\n');
    _ = lines.first();
    while (lines.next()) |line| {
        errdefer std.debug.print("SOURCES.tsv: {s}\n", .{line});
        var cells = mem.splitScalar(u8, line, '\t');
        const file = cells.first();
        for (0..3) |_| _ = cells.next();
        const licence = cells.next().?;
        const data = try Io.Dir.cwd().readFileAlloc(testing.io, try mem.concat(a, u8, &.{ tree, "/include/", file }), a, .limited(1 << 20));
        for ([_][2][]const u8{
            .{ "Apple Public Source License", "APSL-2.0" },
            .{ "Apache License", "Apache-2.0 WITH Swift-exception" },
            .{ "Mozilla Public", "MPL-1.1" },
            .{ "All advertising materials", "BSD-4-Clause-UC" },
            .{ "SPDX-License-Identifier: (ISC AND BSD-3-Clause)", "ISC AND BSD-3-Clause" },
        }) |w| if (mem.find(u8, data, w[0]) != null) try testing.expect(mem.find(u8, licence, w[1]) != null);
    }
}

test "names: no two that differ in case alone, and each #include spells its file's as it is" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var files: std.ArrayList([]const u8) = .empty;
    try eachFile(a, tree, &files);
    // every file and directory, by its name in lower case
    var lower: std.StringHashMapUnmanaged([]const u8) = .empty;
    for (files.items) |f| {
        var end: usize = 0;
        while (mem.indexOfScalarPos(u8, f, end, '/')) |i| : (end = i + 1) try unlike(a, &lower, f[0..i]);
        try unlike(a, &lower, f);
    }
    for (files.items) |f| if (mem.startsWith(u8, f, "include/")) {
        const data = try Io.Dir.cwd().readFileAlloc(testing.io, try mem.concat(a, u8, &.{ tree, "/", f }), a, .limited(1 << 20));
        var lines = mem.splitScalar(u8, data, '\n');
        while (lines.next()) |line| {
            const name = included(line) orelse continue;
            // beside the file that names it, and from include/
            for ([_][]const u8{ std.fs.path.dirnamePosix(f).?, "include" }) |d| {
                const p = try std.fs.path.resolvePosix(a, &.{ d, name });
                const have = lower.get(try std.ascii.allocLowerString(a, p)) orelse continue;
                errdefer std.debug.print("{s}: {s}\n", .{ f, line });
                try testing.expectEqualStrings(have, p);
            }
        }
    };
}

/// Adds `name` to `lower`; an error when another name there differs in case
/// alone.
fn unlike(a: mem.Allocator, lower: *std.StringHashMapUnmanaged([]const u8), name: []const u8) !void {
    const got = try lower.getOrPut(a, try std.ascii.allocLowerString(a, name));
    if (got.found_existing) return testing.expectEqualStrings(got.value_ptr.*, name);
    got.value_ptr.* = name;
}

/// The file an #include or #import line names, or null.
fn included(line: []const u8) ?[]const u8 {
    var rest = mem.trimStart(u8, line, " \t");
    if (!mem.startsWith(u8, rest, "#")) return null;
    rest = mem.trimStart(u8, rest[1..], " \t");
    for ([_][]const u8{ "include", "import" }) |w| {
        if (!mem.startsWith(u8, rest, w)) continue;
        rest = mem.trimStart(u8, rest[w.len..], " \t");
        if (rest.len == 0 or (rest[0] != '<' and rest[0] != '"')) return null;
        const close: u8 = if (rest[0] == '<') '>' else '"';
        return rest[1 .. mem.indexOfScalarPos(u8, rest, 1, close) orelse return null];
    }
    return null;
}

test "frameworks.txt: a name a line, sorted, and every framework that has a stub or a header here" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const text = try Io.Dir.cwd().readFileAlloc(testing.io, tree ++ "/frameworks.txt", a, .limited(1 << 20));
    var names: std.StringHashMapUnmanaged(void) = .empty;
    var last: []const u8 = "";
    var lines = mem.splitScalar(u8, mem.trimEnd(u8, text, "\n"), '\n');
    while (lines.next()) |l| {
        if (l[0] == '#') continue;
        try testing.expect(mem.lessThan(u8, last, l));
        for (l) |c| try testing.expect(std.ascii.isAlphanumeric(c));
        try names.put(a, l, {});
        last = l;
    }
    for (stubs) |s| for (s.paths) |p| if (mem.startsWith(u8, p, "Frameworks/")) try testing.expect(names.contains(std.fs.path.stem(p)));
}
