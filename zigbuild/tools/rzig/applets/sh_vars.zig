//! Variables beyond the plain scalar (bash): arrays and their subscripts, the
//! attributes `declare -i -l -u` give, assignments of every form (`a=v`,
//! `a+=v`, `a[i]=v`, `a[i]+=v`, `a=(...)`, `a+=(...)`), `unset` of an element,
//! and the variables the shell itself keeps when it is called "bash" (RANDOM,
//! SECONDS, EPOCHSECONDS, EPOCHREALTIME, BASHPID, SRANDOM, SHELLOPTS, BASHOPTS
//! and the call stack FUNCNAME, BASH_SOURCE, BASH_LINENO, and PIPESTATUS).
//!
//! The data structure is sh_array.zig's; the variable table holds a pointer to
//! one in each array variable (sh_state.zig `Var.arr`), copied when a layer that
//! does not own it changes it. `$a` is `${a[0]}`; a scalar is an array of one
//! element for `${a[0]}`.
//!
//! A subscript of an indexed array is an arithmetic expression (a negative one
//! counts from the largest index plus one); of an associative one a string. The
//! subscript is passed here as text, already expanded.
//!
//! Values assigned to a variable with an attribute: `-i` evaluates the text as
//! an arithmetic expression (`+=` then adds), `-l` and `-u` change the case.
//!
//! The shell's own arrays (FUNCNAME and the others) are made on demand from
//! `Shell.frames`, `Shell.base_src` and `Shell.pipe_st`; they cannot be
//! assigned. SECONDS can (it counts from the value); RANDOM can be assigned
//! and then goes on with its own sequence (bash's seeding is not reproduced).
const std = @import("std");
const builtin = @import("builtin");
const Io = std.Io;
const Allocator = std.mem.Allocator;
const parse = @import("sh_parse.zig");
const state = @import("sh_state.zig");
const sh_array = @import("sh_array.zig");
const expand = @import("sh_expand.zig");
const Shell = state.Shell;
const Array = sh_array.Array;

// ---------------------------------------------------------------------
// references: name and name[subscript]

pub const Ref = struct { name: []const u8, sub: ?[]const u8 };

/// `a` or `a[subscript]` (a name, and a non-empty subscript up to the last
/// `]`); null for anything else.
pub fn splitRef(text: []const u8) ?Ref {
    const lb = std.mem.indexOfScalar(u8, text, '[') orelse return if (state.isName(text)) .{ .name = text, .sub = null } else null;
    if (text.len < lb + 3 or text[text.len - 1] != ']') return null;
    const name = text[0..lb];
    if (!state.isName(name)) return null;
    return .{ .name = name, .sub = text[lb + 1 .. text.len - 1] };
}

/// The text of a subscript written as parts (`${a[i]}`, `a[i]=v`): expanded,
/// no splitting.
pub fn subText(sh: *Shell, parts: []const parse.Part) anyerror![]const u8 {
    return expand.arithParts(sh, parts);
}

pub fn isAtStar(sub: []const u8) bool {
    return sub.len == 1 and (sub[0] == '@' or sub[0] == '*');
}

/// The value of an indexed array's subscript: an arithmetic expression.
fn indexValue(sh: *Shell, text: []const u8) anyerror!i64 {
    if (std.mem.trim(u8, text, " \t\n").len == 0) return error.BadSubscript;
    return expand.arithBash(sh, text);
}

fn resolveIdx(a: ?*const Array, idx: i64) ?i64 {
    if (idx >= 0) return idx;
    const n: i64 = if (a) |x| x.nextIndex() else 0;
    const r = idx +% n;
    return if (r < 0) null else r;
}

/// The array behind `name`: a real one, or one the shell keeps (FUNCNAME,
/// BASH_SOURCE, BASH_LINENO, PIPESTATUS under "bash"). Null for a scalar or
/// an unset name.
pub fn lookupArray(sh: *Shell, name: []const u8) Allocator.Error!?*const Array {
    if (sh.bash) if (try dynArray(sh, name)) |a| return a;
    if (sh.varEntry(name)) |e| if (e.v.arr) |a| return a;
    return null;
}

/// `${name[sub]}`: the element's value; null when it is unset (a bad subscript
/// says so and is unset too).
pub fn elem(sh: *Shell, name: []const u8, sub: []const u8) anyerror!?[]const u8 {
    if (try lookupArray(sh, name)) |a| {
        if (a.assoc) return a.getKey(sub);
        const idx = indexValue(sh, sub) catch |e| switch (e) {
            error.BadSubscript => {
                sh.say("{s}[{s}]: bad array subscript", .{ name, sub });
                return null;
            },
            else => return e,
        };
        const r = resolveIdx(a, idx) orelse {
            sh.say("{s}: bad array subscript", .{name});
            return null;
        };
        return a.getIdx(r);
    }
    const v = sh.getVar(name) orelse return null;
    const idx = indexValue(sh, sub) catch |e| switch (e) {
        error.BadSubscript => return null,
        else => return e,
    };
    return if (idx == 0) v else null;
}

/// The values of `name[@]`: the elements of the array, one for a scalar,
/// none when it is unset.
pub fn allValues(sh: *Shell, name: []const u8) Allocator.Error![]const []const u8 {
    if (try lookupArray(sh, name)) |a| return a.values(sh.g.arena);
    if (sh.getVar(name)) |v| {
        const one = try sh.g.arena.alloc([]const u8, 1);
        one[0] = v;
        return one;
    }
    return &.{};
}

pub fn allKeys(sh: *Shell, name: []const u8) Allocator.Error![]const []const u8 {
    if (try lookupArray(sh, name)) |a| return a.keys(sh.g.arena);
    if (sh.getVar(name) != null) {
        const one = try sh.g.arena.alloc([]const u8, 1);
        one[0] = "0";
        return one;
    }
    return &.{};
}

/// Whether `name` is set at all (a scalar, an array with elements, or a variable
/// that was declared).
pub fn isSet(sh: *Shell, name: []const u8) bool {
    return sh.varEntry(name) != null;
}

// ---------------------------------------------------------------------
// the callbacks of the arithmetic evaluator: `a[i]` is one name there

pub fn arithGet(sh: *Shell, ref: []const u8) ?[]const u8 {
    const r = splitRef(ref) orelse {
        if (sh.special(ref) catch null) |t| return t;
        return sh.getVar(ref);
    };
    if (r.sub) |sub| {
        return elem(sh, r.name, sub) catch {
            sh.abort_line = false;
            return null;
        };
    }
    if (sh.special(r.name) catch null) |t| return t;
    return sh.getVar(r.name);
}

pub fn arithSet(sh: *Shell, ref: []const u8, v: i64) bool {
    const text = std.fmt.allocPrint(sh.g.arena, "{d}", .{v}) catch return false;
    const r = splitRef(ref) orelse {
        sh.setVar(ref, text) catch return false;
        return true;
    };
    if (r.sub == null) {
        if (r.name.len == 7 and std.mem.eql(u8, r.name, "SECONDS") and sh.bash) {
            setSeconds(sh, v);
            return true;
        }
        if (sh.varEntry(r.name)) |e| if (e.v.readonly) return false;
        assignTo(sh, r.name, null, text, false) catch {
            sh.abort_line = false;
            return false;
        };
        return true;
    }
    if (sh.varEntry(r.name)) |e| if (e.v.readonly) return false;
    assignTo(sh, r.name, r.sub, text, false) catch {
        sh.abort_line = false;
        return false;
    };
    return true;
}

// ---------------------------------------------------------------------
// assignment

/// Everything in this file is bash's (an array, an attribute, a subscript): the
/// error is bash's whatever the shell's name.
fn failReadonly(sh: *Shell, name: []const u8) error{Exit} {
    return state.abortLine(sh, 1, "{s}: readonly variable", .{name});
}

fn parseInt(text: ?[]const u8) i64 {
    const t = std.mem.trim(u8, text orelse return 0, " \t\n");
    return std.fmt.parseInt(i64, t, 10) catch 0;
}

/// The text to store for `value` in a variable with these attributes, given
/// the text it had (for `+=`).
fn newText(sh: *Shell, v: state.Var, old: ?[]const u8, value: []const u8, append: bool) anyerror![]const u8 {
    if (v.integer) {
        const n = try expand.arithBash(sh, value);
        const r = if (append) parseInt(old) +% n else n;
        return std.fmt.allocPrint(sh.g.arena, "{d}", .{r});
    }
    const joined = if (append) try std.mem.concat(sh.g.arena, u8, &.{ old orelse "", value }) else value;
    return sh.caseAttr(v, joined);
}

/// `name=value`, `name+=value`, `name[sub]=value`, `name[sub]+=value`; `sub`
/// is the subscript's text, already expanded. A plain variable keeps what the
/// shell did before; with a subscript (or on an array) the element is set.
pub fn assignTo(sh: *Shell, name: []const u8, sub: ?[]const u8, value: []const u8, append: bool) anyerror!void {
    const arena = sh.g.arena;
    const cur = sh.varEntry(name);
    if (cur) |e| if (e.v.readonly) return failReadonly(sh, name);
    const is_arr = cur != null and cur.?.v.arr != null;
    if (sub == null and !is_arr) {
        const v: state.Var = if (cur) |e| e.v else .{};
        if (sh.bash and name.len == 7 and std.mem.eql(u8, name, "SECONDS")) {
            setSeconds(sh, parseInt(value));
            return;
        }
        const text = try newText(sh, v, if (cur) |e| e.v.value else null, value, append);
        sh.setVar(name, text) catch |e| switch (e) {
            error.ReadOnly => return failReadonly(sh, name),
            else => |other| return other,
        };
        return;
    }
    if (!is_arr) {
        // a scalar (or nothing) becomes an array whose element 0 is the old value
        const old = if (cur) |e| e.v.value else null;
        const a = try sh.newArray(name, false);
        if (old) |o| try a.setIdx(arena, 0, o);
    }
    const a = (try sh.arrayForWrite(name)).?;
    const v = sh.varEntry(name).?.v;
    const key = sub orelse "0";
    if (a.assoc) {
        if (key.len == 0) return state.abortLine(sh, 1, "{s}[]: bad array subscript", .{name});
        const old = a.getKey(key);
        try a.setKey(arena, try arena.dupe(u8, key), try newText(sh, v, old, value, append));
        return;
    }
    const idx0 = indexValue(sh, key) catch |e| switch (e) {
        error.BadSubscript => return state.abortLine(sh, 1, "{s}[{s}]: bad array subscript", .{ name, key }),
        else => return e,
    };
    const idx = resolveIdx(a, idx0) orelse return state.abortLine(sh, 1, "{s}[{d}]: bad array subscript", .{ name, idx0 });
    const old = a.getIdx(idx);
    try a.setIdx(arena, idx, try newText(sh, v, old, value, append));
}

/// What `NAME[sub]=value` of the tree says: expands the subscript and runs
/// `assignTo`.
pub fn assignTree(sh: *Shell, name: []const u8, index: ?[]const parse.Part, value: []const u8, append: bool) anyerror!void {
    const sub: ?[]const u8 = if (index) |ix| try subText(sh, ix) else null;
    return assignTo(sh, name, sub, value, append);
}

pub const Kind = enum { auto, indexed, assoc };

/// One element of an array literal after its words are expanded: `key` is null
/// for a plain word (each field of the word is one element).
pub const Pending = struct { key: ?[]const u8, append: bool, val: []const u8 };

/// The elements of `( ... )` expanded (they may read the array that is about to
/// be replaced): plain words with field splitting and pathname expansion,
/// `[key]=value` with the value as one string.
pub fn evalLiteral(sh: *Shell, lit: parse.ArrayLit) anyerror![]const Pending {
    const arena = sh.g.arena;
    var list: std.ArrayList(Pending) = .empty;
    for (lit.elems) |el| {
        if (el.key) |kp| {
            const ktext = try subText(sh, kp);
            const val = try expand.expandString(sh, el.value);
            try list.append(arena, .{ .key = ktext, .append = el.append, .val = val });
        } else {
            var fields: std.ArrayList([]const u8) = .empty;
            try expand.expandFields(sh, el.value, &fields);
            for (fields.items) |f| try list.append(arena, .{ .key = null, .append = false, .val = f });
        }
    }
    return list.items;
}

/// `name=( ... )` and `name+=( ... )` with the elements already expanded: the
/// array is replaced (or added to). For an associative array the plain words are
/// pairs, key then value.
pub fn applyPending(sh: *Shell, name: []const u8, list: []const Pending, append: bool, kind: Kind) anyerror!void {
    const arena = sh.g.arena;
    const cur = sh.varEntry(name);
    if (cur) |e| if (e.v.readonly) return failReadonly(sh, name);
    const assoc = kind == .assoc or (cur != null and cur.?.v.arr != null and cur.?.v.arr.?.assoc);
    const was_arr = cur != null and cur.?.v.arr != null;
    var a: *Array = undefined;
    if (append and was_arr) {
        a = (try sh.arrayForWrite(name)).?;
    } else {
        const old = if (cur) |e| e.v.value else null;
        a = try sh.newArray(name, assoc);
        if (append and old != null and !assoc) try a.setIdx(arena, 0, old.?);
    }
    a.bare = false;
    const v = sh.varEntry(name).?.v;
    var next: i64 = if (append) a.nextIndex() else 0;
    var pending_key: ?[]const u8 = null;
    for (list) |p| {
        if (a.assoc) {
            var key: []const u8 = undefined;
            var val: []const u8 = undefined;
            var app = false;
            if (p.key) |k| {
                if (pending_key) |pk| {
                    const old = a.getKey(pk);
                    try a.setKey(arena, try arena.dupe(u8, pk), try newText(sh, v, old, "", false));
                    pending_key = null;
                }
                key = k;
                val = p.val;
                app = p.append;
            } else if (pending_key) |pk| {
                key = pk;
                val = p.val;
                pending_key = null;
            } else {
                pending_key = p.val;
                continue;
            }
            const k = try arena.dupe(u8, key);
            try a.setKey(arena, k, try newText(sh, v, a.getKey(k), val, app));
            continue;
        }
        var idx: i64 = next;
        if (p.key) |k| {
            const ix0 = indexValue(sh, k) catch |e| switch (e) {
                error.BadSubscript => return state.abortLine(sh, 1, "{s}[{s}]: bad array subscript", .{ name, k }),
                else => return e,
            };
            idx = resolveIdx(a, ix0) orelse return state.abortLine(sh, 1, "{s}[{d}]: bad array subscript", .{ name, ix0 });
        }
        const old = a.getIdx(idx);
        try a.setIdx(arena, idx, try newText(sh, v, if (p.key != null) old else null, p.val, p.append));
        next = idx + 1;
    }
    if (pending_key) |pk| try a.setKey(arena, try arena.dupe(u8, pk), try newText(sh, v, null, "", false));
}

pub fn assignLiteral(sh: *Shell, name: []const u8, lit: parse.ArrayLit, append: bool, kind: Kind) anyerror!void {
    return applyPending(sh, name, try evalLiteral(sh, lit), append, kind);
}

/// The elements as one string for a built-in's argument (`declare -a x=(1 2)`
/// is a word of the command, whose value reaches `declare` as text): the
/// text before the `(`, then for each element a NUL and a tag (`v` a plain
/// value, `k` a key and a value with a byte 1 between them, `a` the same for
/// `+=`). A shell string never holds a NUL, so the text cannot be mistaken
/// for an ordinary one (`isEncoded`).
pub fn encodeLiteral(sh: *Shell, prefix: []const u8, lit: parse.ArrayLit) anyerror![]const u8 {
    const arena = sh.g.arena;
    var out: std.ArrayList(u8) = .empty;
    try out.appendSlice(arena, prefix);
    for (try evalLiteral(sh, lit)) |p| {
        try out.append(arena, 0);
        if (p.key) |k| {
            try out.append(arena, if (p.append) 'a' else 'k');
            try out.appendSlice(arena, k);
            try out.append(arena, 1);
        } else try out.append(arena, 'v');
        try out.appendSlice(arena, p.val);
    }
    // an empty literal still marks the argument as one
    try out.append(arena, 0);
    try out.append(arena, 'e');
    return out.items;
}

pub fn isEncoded(arg: []const u8) bool {
    return std.mem.indexOfScalar(u8, arg, 0) != null;
}

/// The part of an encoded argument before its elements, and the elements.
pub fn decodeLiteral(arena: Allocator, arg: []const u8) Allocator.Error!struct { prefix: []const u8, list: []const Pending } {
    const z = std.mem.indexOfScalar(u8, arg, 0).?;
    var list: std.ArrayList(Pending) = .empty;
    var it = std.mem.splitScalar(u8, arg[z + 1 ..], 0);
    while (it.next()) |rec| {
        if (rec.len == 0) continue;
        switch (rec[0]) {
            'v' => try list.append(arena, .{ .key = null, .append = false, .val = rec[1..] }),
            'k', 'a' => {
                const sep = std.mem.indexOfScalar(u8, rec, 1) orelse rec.len - 1;
                try list.append(arena, .{ .key = rec[1..sep], .append = rec[0] == 'a', .val = if (sep + 1 <= rec.len) rec[sep + 1 ..] else "" });
            },
            else => {},
        }
    }
    return .{ .prefix = arg[0..z], .list = list.items };
}

/// A new indexed array `name` holding `items` (read -a, mapfile, BASH_REMATCH).
pub fn setList(sh: *Shell, name: []const u8, items: []const []const u8) anyerror!void {
    if (sh.varEntry(name)) |e| if (e.v.readonly) return failReadonly(sh, name);
    const a = try sh.newArray(name, false);
    for (items, 0..) |it, i| try a.setIdx(sh.g.arena, @intCast(i), it);
}

/// `unset name` or `unset name[sub]`; false (after a message) when the name is
/// not valid or the variable is read only.
pub fn unsetRef(sh: *Shell, text: []const u8) anyerror!bool {
    const r = splitRef(text) orelse return false;
    if (sh.varEntry(r.name)) |e| if (e.v.readonly) {
        sh.say("unset: {s}: cannot unset: readonly variable", .{r.name});
        return false;
    };
    const sub = r.sub orelse {
        sh.unsetVar(r.name) catch {};
        return true;
    };
    const e = sh.varEntry(r.name) orelse return true;
    if (e.v.arr == null) {
        if (isAtStar(sub) or ((indexValue(sh, sub) catch 1) == 0)) sh.unsetVar(r.name) catch {};
        return true;
    }
    const a = (try sh.arrayForWrite(r.name)).?;
    if (isAtStar(sub)) {
        a.clear();
        return true;
    }
    if (a.assoc) {
        a.unsetKey(sub);
        return true;
    }
    const ix0 = indexValue(sh, sub) catch |er| switch (er) {
        error.BadSubscript => {
            sh.say("unset: {s}: bad array subscript", .{text});
            return false;
        },
        else => return er,
    };
    if (resolveIdx(a, ix0)) |i| a.unsetIdx(i) else {
        sh.say("unset: {s}: bad array subscript", .{text});
        return false;
    }
    return true;
}

// ---------------------------------------------------------------------
// the variables bash keeps itself

pub fn setSeconds(sh: *Shell, v: i64) void {
    const g = sh.g;
    const now = Io.Clock.awake.now(g.io);
    const since: i64 = @intCast(@divTrunc(now.nanoseconds - g.start_ns, std.time.ns_per_s));
    g.seconds_offset = v - since;
}

fn nextRandom(sh: *Shell) u64 {
    const g = sh.g;
    if (g.random == 0) {
        const t = Io.Clock.real.now(g.io).nanoseconds;
        g.random = (@as(u64, @truncate(@as(u96, @bitCast(t)))) ^ (@as(u64, @intCast(g.pid)) << 17)) | 1;
    }
    // xorshift64*
    var x = g.random;
    x ^= x >> 12;
    x ^= x << 25;
    x ^= x >> 27;
    g.random = x;
    return x *% 0x2545F4914F6CDD1D;
}

fn num(sh: *Shell, v: anytype) Allocator.Error![]const u8 {
    return std.fmt.allocPrint(sh.g.arena, "{d}", .{v});
}

/// The names of the variables the shell computes (for `${!prefix*}`).
pub const dynamic_names = [_][]const u8{
    "BASHOPTS", "BASHPID",    "BASH_COMMAND", "BASH_LINENO", "BASH_SOURCE", "DIRSTACK", "EPOCHREALTIME", "EPOCHSECONDS",
    "FUNCNAME", "PIPESTATUS", "RANDOM",       "SECONDS",     "SHELLOPTS",   "SRANDOM",
};

/// The value of a variable the shell computes (bash only), null for any other.
pub fn dynamic(sh: *Shell, name: []const u8) Allocator.Error!?[]const u8 {
    if (name.len < 6) return null;
    switch (name[0]) {
        'R' => if (std.mem.eql(u8, name, "RANDOM")) return try num(sh, (nextRandom(sh) >> 33) & 0x7fff),
        'S' => {
            if (std.mem.eql(u8, name, "SECONDS")) {
                const now = Io.Clock.awake.now(sh.g.io);
                const since: i64 = @intCast(@divTrunc(now.nanoseconds - sh.g.start_ns, std.time.ns_per_s));
                return try num(sh, since + sh.g.seconds_offset);
            }
            if (std.mem.eql(u8, name, "SRANDOM")) return try num(sh, nextRandom(sh) >> 32);
            if (std.mem.eql(u8, name, "SHELLOPTS")) return try shellopts(sh);
        },
        'E' => {
            if (std.mem.eql(u8, name, "EPOCHSECONDS")) {
                const t = Io.Clock.real.now(sh.g.io).nanoseconds;
                return try num(sh, @divTrunc(t, std.time.ns_per_s));
            }
            if (std.mem.eql(u8, name, "EPOCHREALTIME")) {
                const t = Io.Clock.real.now(sh.g.io).nanoseconds;
                const us = @divTrunc(t, 1000);
                return try std.fmt.allocPrint(sh.g.arena, "{d}.{d:0>6}", .{ @as(u64, @intCast(@divTrunc(us, 1_000_000))), @as(u64, @intCast(@mod(us, 1_000_000))) });
            }
        },
        'B' => {
            if (std.mem.eql(u8, name, "BASH_COMMAND")) {
                if (sh.cur_text) |t| return t;
                return if (sh.cur_cmd) |c| try @import("sh_print.zig").commandText(sh.g.arena, c) else "";
            }
            if (std.mem.eql(u8, name, "BASHPID")) return try num(sh, sh.g.pid);
            if (std.mem.eql(u8, name, "BASHOPTS")) return try bashopts(sh);
            if (std.mem.eql(u8, name, "BASH_SOURCE") or std.mem.eql(u8, name, "BASH_LINENO")) {
                const a = (try dynArray(sh, name)).?;
                return a.getIdx(0);
            }
        },
        'D' => if (std.mem.eql(u8, name, "DIRSTACK")) return sh.pwd,
        'F' => if (std.mem.eql(u8, name, "FUNCNAME")) {
            const a = (try dynArray(sh, name)).?;
            return a.getIdx(0);
        },
        'P' => if (std.mem.eql(u8, name, "PIPESTATUS")) {
            const a = (try dynArray(sh, name)).?;
            return a.getIdx(0);
        },
        else => {},
    }
    return null;
}

/// SHELLOPTS: the `set -o` options that are on, in `set -o`'s order.
pub fn shellopts(sh: *Shell) Allocator.Error![]const u8 {
    return @import("sh_opts.zig").shelloptsText(sh);
}

/// BASHOPTS: the `shopt` options that are on, sorted.
pub fn bashopts(sh: *Shell) Allocator.Error![]const u8 {
    return @import("sh_opts.zig").bashoptsText(sh);
}

/// FUNCNAME, BASH_SOURCE, BASH_LINENO and PIPESTATUS, made from the call stack.
pub fn dynArray(sh: *Shell, name: []const u8) Allocator.Error!?*const Array {
    if (name.len < 8) return null;
    const arena = sh.g.arena;
    if (std.mem.eql(u8, name, "FUNCNAME")) {
        const a = try sh_array.create(arena, false, null);
        var any_func = false;
        var f = sh.frames;
        while (f) |fr| : (f = fr.prev) if (fr.is_func) {
            any_func = true;
        };
        if (!any_func) return a;
        var i: i64 = 0;
        f = sh.frames;
        while (f) |fr| : (f = fr.prev) {
            try a.setIdx(arena, i, fr.name);
            i += 1;
        }
        if (sh.base_src != null) try a.setIdx(arena, i, "main");
        return a;
    }
    if (std.mem.eql(u8, name, "BASH_SOURCE") or std.mem.eql(u8, name, "BASH_LINENO")) {
        const a = try sh_array.create(arena, false, null);
        const lineno = name[5] == 'L';
        var i: i64 = 0;
        var f = sh.frames;
        while (f) |fr| : (f = fr.prev) {
            try a.setIdx(arena, i, if (lineno) try num(sh, fr.call_line) else fr.src);
            i += 1;
        }
        if (sh.base_src) |b| try a.setIdx(arena, i, if (lineno) "0" else b);
        return a;
    }
    if (std.mem.eql(u8, name, "DIRSTACK")) {
        const a = try sh_array.create(arena, false, null);
        try a.setIdx(arena, 0, sh.pwd);
        for (sh.dirstack, 0..) |d, i| try a.setIdx(arena, @intCast(i + 1), d);
        return a;
    }
    if (std.mem.eql(u8, name, "PIPESTATUS")) {
        const a = try sh_array.create(arena, false, null);
        if (sh.pipe_st.len == 0) {
            try a.setIdx(arena, 0, "0");
        } else for (sh.pipe_st, 0..) |s, i| try a.setIdx(arena, @intCast(i), try num(sh, s));
        return a;
    }
    return null;
}

/// What a shell called "bash" sets when it starts: BASH_VERSINFO (an array),
/// HOSTNAME, HOSTTYPE, OSTYPE, MACHTYPE, UID, EUID, SHLVL.
pub fn initBash(sh: *Shell) anyerror!void {
    const g = sh.g;
    g.start_ns = Io.Clock.awake.now(g.io).nanoseconds;
    const vi = state.bashVersinfo();
    const a = try sh.newArray("BASH_VERSINFO", false);
    for (vi, 0..) |s, i| try a.setIdx(g.arena, @intCast(i), s);
    try sh.setReadonly("BASH_VERSINFO");
    if (sh.getVar("HOSTNAME") == null) {
        var buf: [256]u8 = undefined;
        const host: []const u8 = if (builtin.os.tag == .windows or builtin.os.tag == .wasi) (sh.getVar("COMPUTERNAME") orelse "localhost") else blk: {
            const h = std.posix.gethostname(@ptrCast(&buf)) catch break :blk "localhost";
            break :blk try g.arena.dupe(u8, h);
        };
        try sh.setVar("HOSTNAME", host);
    }
    try sh.setVar("HOSTTYPE", state.bashHostType());
    try sh.setVar("OSTYPE", state.bashOsType());
    try sh.setVar("MACHTYPE", state.bashMachine());
    const uid: u32 = switch (builtin.os.tag) {
        .linux => std.os.linux.getuid(),
        .windows, .wasi => 1000,
        else => std.c.getuid(),
    };
    const euid: u32 = switch (builtin.os.tag) {
        .linux => std.os.linux.geteuid(),
        .windows, .wasi => 1000,
        else => std.c.geteuid(),
    };
    try sh.setVar("UID", try num(sh, uid));
    try sh.setVar("EUID", try num(sh, euid));
    const lvl: u64 = if (sh.getVar("SHLVL")) |s| (std.fmt.parseInt(u64, s, 10) catch 0) else 0;
    try sh.setVar("SHLVL", try num(sh, lvl + 1));
    try sh.setExport("SHLVL", true);
}

test "splitRef" {
    const r = splitRef("a[1+2]").?;
    try std.testing.expectEqualStrings("a", r.name);
    try std.testing.expectEqualStrings("1+2", r.sub.?);
    try std.testing.expect(splitRef("a").?.sub == null);
    try std.testing.expect(splitRef("a[]") == null);
    try std.testing.expect(splitRef("1a[1]") == null);
    try std.testing.expect(splitRef("a[1") == null);
}
