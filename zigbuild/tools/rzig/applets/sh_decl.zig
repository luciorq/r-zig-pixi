//! The built-ins of bash that make and show variables with attributes and arrays:
//! `declare` and `typeset`, `local`, `export` and `readonly` in bash's forms,
//! `mapfile` and `readarray`, and the listings (`declare -p`, `export -p`,
//! `readonly -p`, `set` with no arguments) as bash writes them.
//!
//! `declare [-aAfFgilnprtux] [+ilux] [NAME[=VALUE]...]`: `-a` an indexed array,
//! `-A` an associative one, `-i` integer (assignments are arithmetic), `-l` `-u`
//! lower or upper case, `-r` read only, `-x` exported, `-g` global (in a function
//! a name is otherwise local), `-p` print the declarations, `-F` the names of the
//! functions. `NAME=(...)` is an array literal, expanded by the shell before the
//! built-in runs (sh_vars.zig `encodeLiteral`). `-f NAME` writes a function as bash does
//! (sh_print.zig), `-ft NAME` gives it the trace attribute (it inherits the DEBUG and RETURN
//! traps), `-t` on a variable changes nothing. Not there (a message and status 2): `-n`
//! (namerefs), `-I`.
//!
//! `local` is `declare` that needs a function and is always local; in a function
//! it hides the variable it names as bash does (`local x` makes x unset in the
//! function until it is assigned). `export -n NAME` removes the mark; `export -f NAME` sends the
//! function to programs (BASH_FUNC_NAME%%), `export -nf` stops that; `readonly -f` is not there.
//!
//! `mapfile [-d DELIM] [-n COUNT] [-O ORIGIN] [-s COUNT] [-t] [-u FD] [ARRAY]`
//! (and `readarray`): the lines of a descriptor become the elements; `-C` and `-c`
//! (a callback) are not there.
const std = @import("std");
const Allocator = std.mem.Allocator;
const state = @import("sh_state.zig");
const sh_array = @import("sh_array.zig");
const vars = @import("sh_vars.zig");
const expand = @import("sh_expand.zig");
const Shell = state.Shell;
const Array = sh_array.Array;

pub const Mode = enum { declare, local, export_, readonly };

fn needsAnsi(c: u8, utf8: bool) bool {
    return c < 0x20 or c == 0x7f or (c >= 0x80 and !utf8);
}

/// `$'...'` as bash writes a value that has control characters (and, outside a
/// UTF-8 locale, bytes above 127).
fn ansiQuote(arena: Allocator, o: *std.ArrayList(u8), v: []const u8, utf8: bool) Allocator.Error!void {
    try o.appendSlice(arena, "$'");
    for (v) |c| switch (c) {
        '\n' => try o.appendSlice(arena, "\\n"),
        '\t' => try o.appendSlice(arena, "\\t"),
        '\r' => try o.appendSlice(arena, "\\r"),
        7 => try o.appendSlice(arena, "\\a"),
        8 => try o.appendSlice(arena, "\\b"),
        11 => try o.appendSlice(arena, "\\v"),
        12 => try o.appendSlice(arena, "\\f"),
        27 => try o.appendSlice(arena, "\\E"),
        '\\' => try o.appendSlice(arena, "\\\\"),
        '\'' => try o.appendSlice(arena, "\\'"),
        else => if (needsAnsi(c, utf8)) try o.print(arena, "\\{o:0>3}", .{c}) else try o.append(arena, c),
    };
    try o.append(arena, '\'');
}

/// A value as `declare -p` writes it: in double quotes with `\` `"` `$` and the
/// backquote escaped, or `$'...'` when it has control characters.
pub fn dquote(sh: *Shell, o: *std.ArrayList(u8), v: []const u8) Allocator.Error!void {
    const arena = sh.g.arena;
    const utf8 = state.shellUtf8(sh);
    for (v) |c| if (needsAnsi(c, utf8)) return ansiQuote(arena, o, v, utf8);
    try o.append(arena, '"');
    for (v) |c| {
        if (c == '\\' or c == '"' or c == '$' or c == '`') try o.append(arena, '\\');
        try o.append(arena, c);
    }
    try o.append(arena, '"');
}

/// A value as `set` lists it: bare when it has only safe characters, else single
/// quotes (or `$'...'`).
fn setQuote(sh: *Shell, o: *std.ArrayList(u8), v: []const u8) Allocator.Error!void {
    const arena = sh.g.arena;
    const utf8 = state.shellUtf8(sh);
    var ansi = false;
    var safe = true;
    for (v, 0..) |c, i| {
        if (needsAnsi(c, utf8)) ansi = true;
        if (!(std.ascii.isAlphanumeric(c) or std.mem.indexOfScalar(u8, "/.-_:,+=@%~#", c) != null)) safe = false;
        if (i == 0 and (c == '~' or c == '#')) safe = false;
    }
    if (ansi) return ansiQuote(arena, o, v, utf8);
    if (safe) return o.appendSlice(arena, v);
    try o.append(arena, '\'');
    for (v) |c| {
        if (c == '\'') try o.appendSlice(arena, "'\\''") else try o.append(arena, c);
    }
    try o.append(arena, '\'');
}

/// The key of an associative element: bare when it is a simple word, else in double quotes.
fn keyText(sh: *Shell, o: *std.ArrayList(u8), k: []const u8) Allocator.Error!void {
    var simple = k.len > 0;
    for (k) |c| if (!(std.ascii.isAlphanumeric(c) or c == '_' or c == '-' or c == '.' or c == '/' or c == ':')) {
        simple = false;
    };
    if (simple) return o.appendSlice(sh.g.arena, k);
    try dquote(sh, o, k);
}

/// `([0]="a" [1]="b")`, and for an associative array `([k]="v" [j]="w" )`.
pub fn writeArrayValue(sh: *Shell, o: *std.ArrayList(u8), a: *const Array) Allocator.Error!void {
    const arena = sh.g.arena;
    try o.append(arena, '(');
    var first = true;
    if (a.assoc) {
        var it = a.map.iterator();
        while (it.next()) |kv| {
            if (!first) try o.append(arena, ' ');
            first = false;
            try o.append(arena, '[');
            try keyText(sh, o, kv.key_ptr.*);
            try o.appendSlice(arena, "]=");
            try dquote(sh, o, kv.value_ptr.*);
        }
        if (!first) try o.append(arena, ' ');
    } else {
        for (a.items.items) |it| {
            if (!first) try o.append(arena, ' ');
            first = false;
            try o.print(arena, "[{d}]=", .{it.idx});
            try dquote(sh, o, it.val);
        }
    }
    try o.append(arena, ')');
}

/// `declare -FLAGS name=value` for one variable.
fn writeDecl(sh: *Shell, o: *std.ArrayList(u8), e: state.Entry) Allocator.Error!void {
    const arena = sh.g.arena;
    const letters = try expand.attrLetters(arena, e.v);
    try o.print(arena, "declare -{s} {s}", .{ if (letters.len == 0) "-" else letters, e.name });
    if (e.v.arr) |a| {
        if (!a.bare) {
            try o.append(arena, '=');
            try writeArrayValue(sh, o, a);
        }
    } else if (e.v.value) |v| {
        try o.append(arena, '=');
        try dquote(sh, o, v);
    }
    try o.append(arena, '\n');
}

/// `set` with no arguments under bash: `name=value` for every variable, sorted.
pub fn setListing(sh: *Shell) anyerror!void {
    const arena = sh.g.arena;
    var o: std.ArrayList(u8) = .empty;
    for (try sh.allVars()) |e| {
        if (e.v.arr == null and e.v.value == null) continue;
        if (e.v.arr) |a| if (a.bare) continue;
        try o.print(arena, "{s}=", .{e.name});
        if (e.v.arr) |a| try writeArrayValue(sh, &o, a) else try setQuote(sh, &o, e.v.value.?);
        try o.append(arena, '\n');
    }
    try sh.writer(1).writeAll(o.items);
}

const Flags = struct {
    a: bool = false,
    A: bool = false,
    g: bool = false,
    p: bool = false,
    f: bool = false,
    F: bool = false,
    i: ?bool = null,
    l: ?bool = null,
    u: ?bool = null,
    r: ?bool = null,
    x: ?bool = null,
    /// `export -n`
    n: bool = false,
};

fn say(sh: *Shell, name: []const u8, comptime fmt: []const u8, args: anytype) void {
    sh.say("{s}: " ++ fmt, .{name} ++ args);
}

fn matches(f: Flags, e: state.Entry) bool {
    if (f.a and !(e.v.arr != null and !e.v.arr.?.assoc)) return false;
    if (f.A and !(e.v.arr != null and e.v.arr.?.assoc)) return false;
    if (f.i) |_| if (!e.v.integer) return false;
    if (f.l) |_| if (!e.v.lower) return false;
    if (f.u) |_| if (!e.v.upper) return false;
    if (f.r) |_| if (!e.v.readonly) return false;
    if (f.x) |_| if (!e.v.exported) return false;
    return true;
}

/// The names of the functions, sorted.
pub fn functionNames(sh: *Shell) Allocator.Error![]const []const u8 {
    const arena = sh.g.arena;
    var layers: std.ArrayList(*const state.FuncScope) = .empty;
    var s: ?*const state.FuncScope = sh.funcs;
    while (s) |sc| : (s = sc.parent) try layers.append(arena, sc);
    var seen: std.StringHashMapUnmanaged(bool) = .empty;
    var i = layers.items.len;
    while (i > 0) {
        i -= 1;
        var it = layers.items[i].map.iterator();
        while (it.next()) |kv| try seen.put(arena, kv.key_ptr.*, kv.value_ptr.* != null);
    }
    var names: std.ArrayList([]const u8) = .empty;
    var it = seen.iterator();
    while (it.next()) |kv| if (kv.value_ptr.*) try names.append(arena, kv.key_ptr.*);
    std.mem.sortUnstable([]const u8, names.items, {}, struct {
        fn less(_: void, a: []const u8, b: []const u8) bool {
            return std.mem.lessThan(u8, a, b);
        }
    }.less);
    return names.items;
}

/// `declare -f [NAME...]` (the text of the functions, all of them with no name), `declare
/// -ft NAME` (the trace attribute: the function inherits the DEBUG and RETURN traps),
/// `export -f NAME` (the function goes to the environment of programs as BASH_FUNC_NAME%%,
/// which a bash reads back). `readonly -f` is not there.
fn functionsMode(sh: *Shell, names: []const []const u8, name: []const u8, mode: Mode, trace: ?bool, unexport: bool) anyerror!u8 {
    const g = sh.g;
    if (mode == .readonly) return state.notYet(sh, "readonly -f (a read-only function)");
    var st: u8 = 0;
    if (mode == .export_) {
        for (names) |n| {
            if (unexport) {
                _ = g.exported_funcs.remove(n);
                sh.env_cache = null;
                continue;
            }
            if (sh.findFunc(n) == null) {
                say(sh, name, "{s}: not a function", .{n});
                st = 1;
                continue;
            }
            try g.exported_funcs.put(g.arena, try g.arena.dupe(u8, n), {});
            sh.env_cache = null;
        }
        return st;
    }
    const w = sh.writer(1);
    if (trace) |on| {
        for (names) |n| {
            if (sh.findFunc(n) == null) {
                st = 1;
                continue;
            }
            // bash keeps the attribute of a function on `declare +ft` (it only clears it for variables)
            if (on) try g.traced.put(g.arena, try g.arena.dupe(u8, n), {});
        }
        return st;
    }
    if (names.len == 0) {
        for (try functionNames(sh)) |n| {
            if (sh.findFunc(n)) |body| try w.print("{s}\n", .{try @import("sh_print.zig").funcText(g.arena, n, body)});
        }
        return 0;
    }
    for (names) |n| {
        if (sh.findFunc(n)) |body| try w.print("{s}\n", .{try @import("sh_print.zig").funcText(g.arena, n, body)}) else st = 1;
    }
    return st;
}

fn run(sh: *Shell, args: []const []const u8, name: []const u8, mode: Mode) anyerror!u8 {
    const arena = sh.g.arena;
    var f: Flags = .{};
    var trace: ?bool = null;
    var i: usize = 0;
    while (i < args.len and args[i].len > 1 and (args[i][0] == '-' or args[i][0] == '+')) : (i += 1) {
        const a = args[i];
        if (std.mem.eql(u8, a, "--")) {
            i += 1;
            break;
        }
        if (mode == .local and std.mem.eql(u8, a, "-")) break;
        const on = a[0] == '-';
        for (a[1..]) |c| switch (c) {
            'a' => f.a = true,
            'A' => f.A = true,
            'g' => f.g = true,
            'p' => f.p = true,
            'f' => f.f = true,
            'F' => f.F = true,
            'i' => f.i = on,
            'l' => f.l = on,
            'u' => f.u = on,
            'r' => f.r = on,
            'x' => f.x = on,
            't' => trace = on,
            'n' => {
                if (mode != .export_) return state.notYet(sh, "declare -n (namerefs)");
                f.n = true;
            },
            else => {
                say(sh, name, "{c}{c}: invalid option", .{ a[0], c });
                return 2;
            },
        };
    }
    if (f.f) return functionsMode(sh, args[i..], name, mode, trace, f.n);
    if (mode == .export_) {
        if (f.n) f.x = false else f.x = true;
    }
    if (mode == .readonly) f.r = true;
    const names = args[i..];
    if (f.F and mode == .declare) {
        var o: std.ArrayList(u8) = .empty;
        var st: u8 = 0;
        if (names.len == 0) {
            for (try functionNames(sh)) |n| try o.print(arena, "declare -f {s}\n", .{n});
        } else for (names) |n| {
            if (sh.findFunc(n) != null) try o.print(arena, "{s}\n", .{n}) else st = 1;
        }
        try sh.writer(1).writeAll(o.items);
        return st;
    }
    // listings
    const any_attr = f.a or f.A or f.i != null or f.l != null or f.u != null or f.r != null or f.x != null;
    if (names.len == 0 and mode != .local) {
        const listing = f.p or mode == .export_ or mode == .readonly or any_attr;
        if (!listing) {
            try setListing(sh);
            return 0;
        }
        var o: std.ArrayList(u8) = .empty;
        var lf = f;
        if (mode == .export_) lf.x = true;
        if (mode == .readonly) lf.r = true;
        for (try sh.allVars()) |e| {
            if (!matches(lf, e)) continue;
            try writeDecl(sh, &o, e);
        }
        try sh.writer(1).writeAll(o.items);
        return 0;
    }
    if (names.len == 0 and mode == .local) {
        // the function's own variables, as `set` lists them
        if (sh.in_function == 0) {
            say(sh, name, "can only be used in a function", .{});
            return 1;
        }
        var o: std.ArrayList(u8) = .empty;
        for (try sh.allVars()) |e| {
            if (!sh.isLocalHere(e.name)) continue;
            try writeDecl(sh, &o, e);
        }
        try sh.writer(1).writeAll(o.items);
        return 0;
    }
    var status: u8 = 0;
    if (mode == .local and sh.in_function == 0) {
        say(sh, name, "can only be used in a function", .{});
        return 1;
    }
    if (f.p) {
        var o: std.ArrayList(u8) = .empty;
        for (names) |n| {
            const r = vars.splitRef(n) orelse {
                say(sh, name, "{s}: not found", .{n});
                status = 1;
                continue;
            };
            if (sh.varEntry(r.name)) |e| try writeDecl(sh, &o, e) else {
                say(sh, name, "{s}: not found", .{n});
                status = 1;
            }
        }
        try sh.writer(1).writeAll(o.items);
        return status;
    }
    const is_local = mode == .local or (mode == .declare and sh.in_function > 0 and !f.g);
    for (names) |arg| {
        if (mode == .local and std.mem.eql(u8, arg, "-")) {
            try sh.makeLocalOptions();
            continue;
        }
        var nm: []const u8 = arg;
        var value: ?[]const u8 = null;
        var append = false;
        var literal: ?[]const vars.Pending = null;
        if (vars.isEncoded(arg)) {
            const d = try vars.decodeLiteral(arena, arg);
            var head = d.prefix;
            if (head.len > 0 and head[head.len - 1] == '=') head = head[0 .. head.len - 1];
            if (head.len > 0 and head[head.len - 1] == '+') {
                append = true;
                head = head[0 .. head.len - 1];
            }
            nm = head;
            literal = d.list;
        } else if (std.mem.indexOfScalar(u8, arg, '=')) |eq| {
            nm = arg[0..eq];
            value = arg[eq + 1 ..];
            if (nm.len > 0 and nm[nm.len - 1] == '+') {
                append = true;
                nm = nm[0 .. nm.len - 1];
            }
        }
        const r = vars.splitRef(nm) orelse {
            say(sh, name, "`{s}': not a valid identifier", .{if (vars.isEncoded(arg)) nm else arg});
            status = 1;
            continue;
        };
        if (r.sub != null) {
            // declare a[1]=x: an element
            if (value) |v| try vars.assignTo(sh, r.name, r.sub, v, append);
            continue;
        }
        const n = r.name;
        // `export -n NAME` of a name that is not there makes nothing
        if (mode == .export_ and f.n and sh.varEntry(n) == null and value == null and literal == null) continue;
        if (is_local) {
            const fresh = !sh.isLocalHere(n);
            try sh.makeLocal(n);
            if (fresh) try sh.putEntry(n, .{ .name = n, .v = .{} });
        }
        const readonly_now = if (sh.varEntry(n)) |e| e.v.readonly else false;
        if (readonly_now and f.r != null and !f.r.?) {
            say(sh, n, "readonly variable", .{});
            status = 1;
            continue;
        }
        if (readonly_now and (value != null or literal != null or f.a or f.A)) {
            say(sh, n, "readonly variable", .{});
            status = 1;
            continue;
        }
        // the kind first: an array, or a scalar that becomes one
        const cur = sh.varEntry(n);
        if (f.A and !(cur != null and cur.?.v.arr != null and cur.?.v.arr.?.assoc)) {
            if (cur != null and cur.?.v.arr != null) {
                say(sh, name, "{s}: cannot convert indexed to associative array", .{n});
                status = 1;
                continue;
            }
            const old = if (cur) |e| e.v.value else null;
            const a = try sh.newArray(n, true);
            a.bare = true;
            if (old) |o| try a.setKey(arena, "0", o);
            a.bare = old == null;
        } else if (f.a and cur != null and cur.?.v.arr != null and cur.?.v.arr.?.assoc) {
            say(sh, name, "{s}: cannot convert associative to indexed array", .{n});
            status = 1;
            continue;
        } else if (f.a and !(cur != null and cur.?.v.arr != null)) {
            const old = if (cur) |e| e.v.value else null;
            const a = try sh.newArray(n, false);
            if (old) |o| try a.setIdx(arena, 0, o);
            a.bare = old == null;
        }
        // the marks (not read only: that comes after the value)
        var e = sh.varEntry(n) orelse state.Entry{ .name = n, .v = .{} };
        if (f.i) |on| e.v.integer = on;
        if (f.l) |on| {
            e.v.lower = on;
            if (on) e.v.upper = false;
        }
        if (f.u) |on| {
            e.v.upper = on;
            if (on) e.v.lower = false;
        }
        if (f.x) |on| e.v.exported = on;
        try sh.putEntry(n, e);
        if (literal) |l| {
            try vars.applyPending(sh, n, l, append, if (f.A) .assoc else if (f.a) .indexed else .auto);
        } else if (value) |v| {
            try vars.assignTo(sh, n, null, v, append);
        }
        if (f.r) |on| if (on) try sh.setReadonly(n);
    }
    return status;
}

pub fn declareCmd(sh: *Shell, args: []const []const u8, name: []const u8) anyerror!u8 {
    return run(sh, args, name, .declare);
}

pub fn localCmd(sh: *Shell, args: []const []const u8, name: []const u8) anyerror!u8 {
    return run(sh, args, name, .local);
}

pub fn exportCmd(sh: *Shell, args: []const []const u8, name: []const u8) anyerror!u8 {
    return run(sh, args, name, .export_);
}

pub fn readonlyCmd(sh: *Shell, args: []const []const u8, name: []const u8) anyerror!u8 {
    return run(sh, args, name, .readonly);
}

/// Whether a `local`, `export` or `readonly` call needs this file: an option
/// dash does not have (`export -n`, `local -a`), an array literal, or the shell is bash.
pub fn wantsBash(sh: *const Shell, args: []const []const u8, name: []const u8) bool {
    if (sh.strict) return false;
    if (sh.bash) return true;
    // the options bash has for each (dash has only `-p` for export and readonly); any other
    // letter is an error in both shells and stays dash's
    const letters: []const u8 = if (std.mem.eql(u8, name, "local")) "aAilnrtuxgp" else if (std.mem.eql(u8, name, "export")) "nfp" else "aAfp";
    const allow_p = !std.mem.eql(u8, name, "local");
    for (args) |a| {
        if (vars.isEncoded(a)) return true;
        if (a.len > 1 and a[0] == '-' and !std.mem.eql(u8, a, "--")) {
            if (allow_p and std.mem.eql(u8, a, "-p")) continue;
            for (a[1..]) |c| if (std.mem.indexOfScalar(u8, letters, c) == null) return false;
            return true;
        }
        if (!(a.len > 0 and a[0] == '-')) break;
    }
    return false;
}

// ---------------------------------------------------------------------
// mapfile

pub fn mapfileCmd(sh: *Shell, args: []const []const u8, name: []const u8) anyerror!u8 {
    const arena = sh.g.arena;
    var delim: u8 = '\n';
    var strip = false;
    var max: usize = 0;
    var skip: usize = 0;
    var origin: ?i64 = null;
    var fd: usize = 0;
    var i: usize = 0;
    while (i < args.len and args[i].len > 1 and args[i][0] == '-') : (i += 1) {
        const a = args[i];
        if (std.mem.eql(u8, a, "--")) {
            i += 1;
            break;
        }
        var k: usize = 1;
        while (k < a.len) : (k += 1) {
            const c = a[k];
            switch (c) {
                't' => strip = true,
                'd', 'n', 's', 'O', 'u', 'C', 'c' => {
                    var optarg: []const u8 = a[k + 1 ..];
                    if (optarg.len == 0) {
                        i += 1;
                        if (i >= args.len) {
                            say(sh, name, "-{c}: option requires an argument", .{c});
                            return 2;
                        }
                        optarg = args[i];
                    }
                    k = a.len;
                    switch (c) {
                        'd' => delim = if (optarg.len > 0) optarg[0] else 0,
                        'n' => max = std.fmt.parseInt(usize, optarg, 10) catch {
                            say(sh, name, "{s}: invalid line count", .{optarg});
                            return 1;
                        },
                        's' => skip = std.fmt.parseInt(usize, optarg, 10) catch {
                            say(sh, name, "{s}: invalid line count", .{optarg});
                            return 1;
                        },
                        'O' => origin = std.fmt.parseInt(i64, optarg, 10) catch {
                            say(sh, name, "{s}: invalid array origin", .{optarg});
                            return 1;
                        },
                        'u' => {
                            fd = std.fmt.parseInt(usize, optarg, 10) catch 99;
                            if (fd > 9) {
                                say(sh, name, "{s}: invalid file descriptor specification", .{optarg});
                                return 1;
                            }
                        },
                        else => return state.notYet(sh, "mapfile -C and -c (a callback)"),
                    }
                },
                else => {
                    say(sh, name, "-{c}: invalid option", .{c});
                    return 2;
                },
            }
        }
    }
    const target: []const u8 = if (i < args.len) args[i] else "MAPFILE";
    if (!state.isName(target)) {
        say(sh, name, "{s}: invalid variable name for array", .{target});
        return 1;
    }
    if (sh.varEntry(target)) |e| if (e.v.readonly) {
        say(sh, name, "{s}: readonly variable", .{target});
        return 1;
    };
    const r = sh.reader(fd);
    var items: std.ArrayList([]const u8) = .empty;
    var seen: usize = 0;
    while (true) {
        var buf: std.ArrayList(u8) = .empty;
        var got = false;
        while (true) {
            const c = r.takeByte() catch break;
            if (c == delim) {
                got = true;
                break;
            }
            try buf.append(arena, c);
        }
        if (!got and buf.items.len == 0) break;
        seen += 1;
        if (seen > skip) {
            if (got and !strip) try buf.append(arena, delim);
            try items.append(arena, buf.items);
            if (max > 0 and items.items.len >= max) break;
        }
        if (!got) break;
    }
    if (origin) |o| {
        if (sh.varEntry(target)) |e| if (e.v.readonly) {
            say(sh, name, "{s}: readonly variable", .{target});
            return 1;
        };
        const have = sh.varEntry(target) != null and sh.varEntry(target).?.v.arr != null;
        if (!have) _ = try sh.newArray(target, false);
        const a = (try sh.arrayForWrite(target)).?;
        for (items.items, 0..) |it, k| try a.setIdx(arena, o + @as(i64, @intCast(k)), it);
        return 0;
    }
    try vars.setList(sh, target, items.items);
    return 0;
}
