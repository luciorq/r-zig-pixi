//! Word expansion (POSIX.1-2024 XCU 2.6), in POSIX's order: tilde, parameter
//! expansion (every `${...}` form), command substitution, arithmetic,
//! field splitting, pathname expansion, quote removal.
//!
//! A word is built in a `Builder`: the field being made (its bytes, and
//! for each byte whether it was quoted) and the fields finished. Literal
//! text and quoted text are added as they are (quoted bytes are never
//! split and never match a pattern character); the text of an unquoted
//! expansion is added through `splittable`, which cuts it at the IFS
//! characters by POSIX's rules: a run of IFS white space (space, tab,
//! newline when they are in IFS) delimits, a non-white IFS character
//! delimits and, with the white space around it, counts as one delimiter,
//! two of them side by side have an empty field between, and a delimiter
//! at the start or the end of the text makes no field out of nothing.
//! An empty quoted string (`""`) is a field of its own; an unquoted
//! expansion that gives nothing is no field; `"$@"` with no parameters is
//! no field and, inside a longer word, adds nothing.
//!
//! The same machinery gives the other forms: `expandString` (no field
//! splitting and no pathname expansion: assignments, redirection targets,
//! a case word, here-documents), `expandPattern` (the same, with the
//! quoted pattern characters escaped for fnmatch.zig, for `case` and for
//! `${x#pat}`). `$@` and `$*` are joined by a space and by the first IFS
//! character there.
//!
//! Errors that end the shell, as dash does when not interactive, say so
//! through `state.fatal`: a bad substitution, `${x?word}`, a variable
//! used with `set -u`, an arithmetic error. `${~user}` forms are resolved
//! from /etc/passwd on unix; an unknown `~user` is left as written.
//!
//! The text of a command substitution comes from `sh_exec.cmdSub`, which
//! runs it on a clone of the shell; the word of a `<( )` or `>( )` is made by
//! sh_procsub.zig (a quoted word: it is never split or matched).
const std = @import("std");
const builtin = @import("builtin");
const Io = std.Io;
const Allocator = std.mem.Allocator;
const parse = @import("sh_parse.zig");
const state = @import("sh_state.zig");
const arith = @import("sh_arith.zig");
const exec = @import("sh_exec.zig");
const vars = @import("sh_vars.zig");
const decl = @import("sh_decl.zig");
const brace = @import("sh_brace.zig");
const glob = @import("glob.zig");
const fnmatch = @import("fnmatch.zig");
const Shell = state.Shell;

pub const Field = struct { bytes: []const u8, q: []const u8 };

const Val = union(enum) { unset, text: []const u8, list: []const []const u8 };

const Builder = struct {
    sh: *Shell,
    arena: Allocator,
    split: bool,
    ifs: []const u8,
    fields: std.ArrayList(Field) = .empty,
    bytes: std.ArrayList(u8) = .empty,
    q: std.ArrayList(u8) = .empty,
    has: bool = false,

    fn init(sh: *Shell, split: bool) Builder {
        return .{ .sh = sh, .arena = sh.g.arena, .split = split, .ifs = sh.getVar("IFS") orelse " \t\n" };
    }

    fn lit(b: *Builder, text: []const u8, quoted: bool) Allocator.Error!void {
        try b.bytes.appendSlice(b.arena, text);
        try b.q.appendNTimes(b.arena, @intFromBool(quoted), text.len);
        if (quoted or text.len > 0) b.has = true;
    }

    /// Pattern text that is passed to fnmatch as written (an extended group): its
    /// bytes are marked 2, neither quoted nor plain.
    fn rawPat(b: *Builder, text: []const u8) Allocator.Error!void {
        try b.bytes.appendSlice(b.arena, text);
        try b.q.appendNTimes(b.arena, 2, text.len);
        b.has = true;
    }

    fn pushField(b: *Builder) Allocator.Error!void {
        if (!b.has) return;
        try b.fields.append(b.arena, .{ .bytes = try b.arena.dupe(u8, b.bytes.items), .q = try b.arena.dupe(u8, b.q.items) });
        b.bytes.clearRetainingCapacity();
        b.q.clearRetainingCapacity();
        b.has = false;
    }

    fn isIfs(b: *const Builder, c: u8) bool {
        return std.mem.indexOfScalar(u8, b.ifs, c) != null;
    }

    fn isIfsWs(b: *const Builder, c: u8) bool {
        return (c == ' ' or c == '\t' or c == '\n') and b.isIfs(c);
    }

    /// The text of an unquoted expansion: cut at the IFS characters.
    fn splittable(b: *Builder, text: []const u8) Allocator.Error!void {
        if (!b.split or b.ifs.len == 0) return b.lit(text, false);
        var i: usize = 0;
        while (i < text.len) {
            const c = text[i];
            if (!b.isIfs(c)) {
                try b.bytes.append(b.arena, c);
                try b.q.append(b.arena, 0);
                b.has = true;
                i += 1;
                continue;
            }
            var seen_ws = false;
            while (i < text.len and b.isIfsWs(text[i])) {
                i += 1;
                seen_ws = true;
            }
            if (i < text.len and b.isIfs(text[i])) {
                // a non-white IFS character: it ends a field, even an empty one
                b.has = true;
                try b.pushField();
                i += 1;
                while (i < text.len and b.isIfsWs(text[i])) i += 1;
            } else if (seen_ws) {
                try b.pushField();
            }
        }
    }

    fn emit(b: *Builder, text: []const u8, quoted: bool) Allocator.Error!void {
        if (quoted) try b.lit(text, true) else try b.splittable(text);
    }

    fn firstIfs(b: *const Builder) []const u8 {
        return if (b.ifs.len > 0) b.ifs[0..1] else "";
    }
};

fn join(arena: Allocator, list: []const []const u8, sep: []const u8) Allocator.Error![]const u8 {
    return std.mem.join(arena, sep, list);
}

fn lookupParam(sh: *Shell, name: []const u8) Allocator.Error!Val {
    if (name.len == 1 and (name[0] == '@' or name[0] == '*')) return .{ .list = sh.params };
    if (try sh.special(name)) |t| return .{ .text = t };
    if (name.len > 0 and std.ascii.isDigit(name[0])) return .unset;
    if (sh.getVar(name)) |v| return .{ .text = v };
    return .unset;
}

fn emitVal(b: *Builder, val: Val, name: []const u8, quoted: bool) Allocator.Error!void {
    switch (val) {
        .unset => {},
        .text => |t| try b.emit(t, quoted),
        .list => |l| {
            const at = name[0] == '@';
            if (!b.split) {
                // dash joins `$@` as it joins `$*` where no field splitting happens; bash joins `$@` by a space
                try b.lit(try join(b.arena, l, if (at and b.sh.bash) " " else b.firstIfs()), quoted);
                return;
            }
            if (!at and quoted) {
                try b.lit(try join(b.arena, l, b.firstIfs()), true);
                return;
            }
            for (l, 0..) |p, i| {
                if (i > 0) try b.pushField();
                try b.emit(p, quoted);
            }
        },
    }
}

fn nounset(sh: *Shell, name: []const u8) error{Exit} {
    // bash: "unbound variable" and status 1; a subscripted name is bash's whatever the shell's name
    if (sh.bash or std.mem.indexOfScalar(u8, name, '[') != null) return state.fatal(sh, if (sh.c_string) 127 else 1, "{s}: unbound variable", .{name});
    return state.fatal(sh, 2, "{s}: parameter not set", .{name});
}

/// A pattern for fnmatch.zig from text with quoting marks: the quoted
/// pattern characters and every backslash are escaped.
fn toPattern(arena: Allocator, bytes: []const u8, q: []const u8) Allocator.Error![]const u8 {
    var out: std.ArrayList(u8) = .empty;
    for (bytes, 0..) |c, i| {
        if (q[i] == 2) {
            try out.append(arena, c);
            continue;
        }
        if (c == '\\' or (q[i] != 0 and std.mem.indexOfScalar(u8, "*?[]!^-@+()|", c) != null)) try out.append(arena, '\\');
        try out.append(arena, c);
    }
    return out.items;
}

fn operandBuilder(sh: *Shell, parts: []const parse.Part, quoted: bool) anyerror!Builder {
    var b = Builder.init(sh, false);
    for (parts) |p| try part(&b, p, quoted, true);
    return b;
}

fn operandString(sh: *Shell, parts: []const parse.Part, quoted: bool) anyerror![]const u8 {
    const b = try operandBuilder(sh, parts, quoted);
    return b.bytes.items;
}

fn operandPattern(sh: *Shell, parts: []const parse.Part) anyerror![]const u8 {
    const b = try operandBuilder(sh, parts, false);
    return toPattern(sh.g.arena, b.bytes.items, b.q.items);
}

fn param(b: *Builder, pr: parse.Param, quoted: bool) anyerror!void {
    const sh = b.sh;
    if (isBashParam(pr)) return paramBash(b, pr, quoted);
    if (pr.op == .bad) return state.fatal(sh, 2, "Bad substitution", .{});
    // bash: `${@-w}` `${@#p}` and the like work on each parameter, an empty `$@` is unset
    if (sh.bash and pr.name.len == 1 and (pr.name[0] == '@' or pr.name[0] == '*') and pr.op != .plain and pr.op != .length) return paramBash(b, pr, quoted);
    return paramVal(b, pr, quoted, try lookupParam(sh, pr.name), pr.name);
}

/// The POSIX forms of `${...}` on a value that is looked up already: `name` is
/// what messages call it; `@` or `*` (and a list) for a list of values.
fn paramVal(b: *Builder, pr: parse.Param, quoted: bool, val: Val, name: []const u8) anyerror!void {
    const sh = b.sh;
    const is_list = name.len == 1 and (name[0] == '@' or name[0] == '*');
    const colon = pr.colon;
    switch (pr.op) {
        .plain => {
            if (val == .unset) {
                if (sh.opts.get(.nounset) and !is_list) return nounset(sh, name);
                if (quoted and !(name.len == 1 and name[0] == '@')) b.has = true;
                return;
            }
            try emitVal(b, val, name, quoted);
        },
        .length => {
            if (val == .unset and sh.opts.get(.nounset) and !is_list) return nounset(sh, name);
            const n: usize = switch (val) {
                .unset => 0,
                .text => |t| t.len,
                // bash: `${#@}` and `${#*}` are the number of parameters; dash's is the length of the joined text
                .list => |l| if (sh.bash) l.len else (try join(b.arena, l, " ")).len,
            };
            try b.emit(try std.fmt.allocPrint(b.arena, "{d}", .{n}), quoted);
        },
        .default, .assign, .err, .alt => {
            const missing = switch (val) {
                .unset => true,
                .text => |t| colon and t.len == 0,
                .list => |l| colon and (try join(b.arena, l, " ")).len == 0,
            };
            switch (pr.op) {
                .default => if (missing) try operand(b, pr.word, quoted) else try emitVal(b, val, name, quoted),
                .alt => if (!missing) try operand(b, pr.word, quoted),
                .assign => if (missing) {
                    if (std.mem.indexOfScalar(u8, name, '[') != null) {
                        // ${a[i]:=word}: the element
                        const r = vars.splitRef(name) orelse return state.fatal(sh, 2, "{s}: cannot assign in this way", .{name});
                        const v = try operandString(sh, pr.word, quoted);
                        try vars.assignTo(sh, r.name, r.sub, v, false);
                        try b.emit(v, quoted);
                    } else {
                        if (!state.isName(name)) return state.fatal(sh, 2, "{s}: cannot assign in this way", .{name});
                        const v = try operandString(sh, pr.word, quoted);
                        sh.setVar(name, v) catch |e| switch (e) {
                            error.ReadOnly => return state.fatal(sh, 2, "{s}: is read only", .{name}),
                            else => |other| return other,
                        };
                        try b.emit(v, quoted);
                    }
                } else try emitVal(b, val, name, quoted),
                .err => if (missing) {
                    const msg = try operandString(sh, pr.word, quoted);
                    // bash ends the shell with 1 (127 for `-c`); dash with 2
                    const st: u8 = if (sh.bash or std.mem.indexOfScalar(u8, name, '[') != null) (if (sh.c_string) 127 else 1) else 2;
                    if (msg.len == 0) {
                        return state.fatal(sh, st, "{s}: parameter {s}", .{ name, if (!colon) "not set" else if (st == 2) "not set or null" else "null or not set" });
                    }
                    return state.fatal(sh, st, "{s}: {s}", .{ name, msg });
                } else try emitVal(b, val, name, quoted),
                else => unreachable,
            }
        },
        .suffix, .suffix_long, .prefix, .prefix_long => {
            if (val == .unset) {
                if (sh.opts.get(.nounset) and !is_list) return nounset(sh, name);
                if (quoted) b.has = true;
                return;
            }
            const text: []const u8 = switch (val) {
                .text => |t| t,
                .list => |l| try join(b.arena, l, if (name[0] == '@') " " else b.firstIfs()),
                .unset => unreachable,
            };
            const pat = try operandPattern(sh, pr.word);
            try b.emit(trim(text, pat, pr.op, patFlags(sh)), quoted);
        },
        .bad, .substr, .replace, .replace_all, .replace_prefix, .replace_suffix, .upper_first, .upper_all, .lower_first, .lower_all, .transform, .names => unreachable,
    }
    if (quoted and !(pr.op == .plain and name.len == 1 and name[0] == '@')) b.has = true;
}

/// `text` without its shortest/longest prefix/suffix that `pat` matches.
fn trim(text: []const u8, pat: []const u8, op: parse.ParamOp, flags: fnmatch.Flags) []const u8 {
    switch (op) {
        .prefix => {
            var j: usize = 0;
            while (j <= text.len) : (j += 1) if (fnmatch.match(pat, text[0..j], flags)) return text[j..];
        },
        .prefix_long => {
            var j: usize = text.len + 1;
            while (j > 0) {
                j -= 1;
                if (fnmatch.match(pat, text[0..j], flags)) return text[j..];
            }
        },
        .suffix => {
            var i: usize = text.len + 1;
            while (i > 0) {
                i -= 1;
                if (fnmatch.match(pat, text[i..], flags)) return text[0..i];
            }
        },
        .suffix_long => {
            var i: usize = 0;
            while (i <= text.len) : (i += 1) if (fnmatch.match(pat, text[i..], flags)) return text[0..i];
        },
        else => {},
    }
    return text;
}

fn operand(b: *Builder, parts: []const parse.Part, quoted: bool) anyerror!void {
    for (parts) |p| try part(b, p, quoted, true);
}

fn arithEval(sh: *Shell, text: []const u8) anyerror!i64 {
    return arithEvalMode(sh, text, sh.bash);
}

/// An arithmetic expression as bash evaluates it, whatever the shell's name
/// (array subscripts, `${v:o:l}`).
pub fn arithBash(sh: *Shell, text: []const u8) anyerror!i64 {
    return arithEvalMode(sh, text, true);
}

/// `bash`: bash's arithmetic whatever the shell's name (the construct is
/// bash's own: `${v:off:len}`).
fn arithEvalMode(sh: *Shell, text: []const u8, bash: bool) anyerror!i64 {
    if (sh.strict and !bash) return arithDash(sh, text);
    const cb = struct {
        fn get(ptr: *anyopaque, name: []const u8) ?[]const u8 {
            const s: *Shell = @ptrCast(@alignCast(ptr));
            return vars.arithGet(s, name);
        }
        fn set(ptr: *anyopaque, name: []const u8, v: i64) bool {
            const s: *Shell = @ptrCast(@alignCast(ptr));
            return vars.arithSet(s, name, v);
        }
    };
    var msg: []const u8 = "";
    return arith.evalExt(sh.g.arena, .{ .ptr = sh, .get = cb.get, .set = cb.set }, text, &msg, bash) catch |e| switch (e) {
        error.Arith => return if (bash) state.abortLine(sh, 1, "{s}", .{msg}) else state.fatal(sh, 2, "{s}", .{msg}),
        else => |other| return other,
    };
}

/// `$(( ))` under the strict switch: dash's arithmetic and nothing else (no `++`, `,`, `**`,
/// bases, arrays), on plain variables.
fn arithDash(sh: *Shell, text: []const u8) anyerror!i64 {
    const cb = struct {
        fn get(ptr: *anyopaque, name: []const u8) ?[]const u8 {
            const s: *Shell = @ptrCast(@alignCast(ptr));
            if (s.special(name) catch null) |t| return t;
            return s.getVar(name);
        }
        fn set(ptr: *anyopaque, name: []const u8, v: i64) bool {
            const s: *Shell = @ptrCast(@alignCast(ptr));
            const t = std.fmt.allocPrint(s.g.arena, "{d}", .{v}) catch return false;
            s.setVar(name, t) catch return false;
            return true;
        }
    };
    var msg: []const u8 = "";
    return arith.eval(sh.g.arena, .{ .ptr = sh, .get = cb.get, .set = cb.set }, text, &msg) catch |e| switch (e) {
        error.Arith => return state.fatal(sh, 2, "{s}", .{msg}),
        else => |other| return other,
    };
}

/// The home directory of `user` from /etc/passwd, null when there is no
/// such user (or no passwd file).
fn homeOf(sh: *Shell, user: []const u8) ?[]const u8 {
    if (builtin.os.tag == .windows or builtin.os.tag == .wasi) return null;
    if (fileHome(sh, user)) |h| return h;
    return @import("fsmode.zig").osHome(sh.g.arena, user);
}

fn fileHome(sh: *Shell, user: []const u8) ?[]const u8 {
    const f = Io.Dir.openFileAbsolute(sh.g.io, "/etc/passwd", .{}) catch return null;
    defer f.close(sh.g.io);
    var buf: [4096]u8 = undefined;
    var r = f.readerStreaming(sh.g.io, &buf);
    const text = r.interface.allocRemaining(sh.g.arena, .limited(1 << 22)) catch return null;
    var lines = std.mem.splitScalar(u8, text, '\n');
    while (lines.next()) |l| {
        var it = std.mem.splitScalar(u8, l, ':');
        const n = it.next() orelse continue;
        if (!std.mem.eql(u8, n, user)) continue;
        _ = it.next();
        _ = it.next();
        _ = it.next();
        _ = it.next();
        return it.next();
    }
    return null;
}

fn part(b: *Builder, p: parse.Part, quoted: bool, in_operand: bool) anyerror!void {
    const sh = b.sh;
    switch (p) {
        .lit => |t| {
            if (quoted) {
                try b.lit(t, true);
            } else if (in_operand) {
                try b.splittable(t);
            } else {
                try b.lit(t, false);
            }
        },
        .squote => |t| try b.lit(t, true),
        .esc => |c| try b.lit(&.{c}, true),
        .dquote => |ps| {
            if (ps.len == 0) b.has = true;
            for (ps) |x| try part(b, x, true, in_operand);
        },
        .param => |pr| try param(b, pr, quoted),
        .cmdsub, .backq => |cs| {
            const out = try exec.cmdSub(sh, cs.body);
            // bash: `$?` after a substitution in the same command is its status (dash keeps the old one)
            if (sh.bash) sh.status = sh.cmdsub_status orelse 0;
            try b.emit(out, quoted);
            if (quoted) b.has = true;
        },
        .arith => |ar| {
            var sb = Builder.init(sh, false);
            for (ar.parts) |x| try part(&sb, x, true, false);
            const saved = sh.lineno;
            if (ar.line != 0) sh.lineno = ar.line;
            const v = try arithEval(sh, sb.bytes.items);
            sh.lineno = saved;
            try b.emit(try std.fmt.allocPrint(b.arena, "{d}", .{v}), quoted);
            if (quoted) b.has = true;
        },
        .procsub => |ps| try b.lit(try @import("sh_procsub.zig").make(sh, ps), true),
        .array => return state.notYet(sh, "an array literal in this place"),
        .extglob => |raw| try b.rawPat(try extPattern(sh, raw)),
        .tilde => |user| {
            if (user.len == 0) {
                if (sh.getVar("HOME")) |h| {
                    if (h.len > 0) try b.lit(h, true);
                    return;
                }
                try b.lit("~", false);
            } else if (homeOf(sh, user)) |h| {
                try b.lit(h, true);
            } else {
                try b.lit("~", false);
                try b.lit(user, false);
            }
        },
    }
}

fn hasMeta(f: Field) bool {
    for (f.bytes, 0..) |c, i| if (f.q[i] == 2 or (f.q[i] == 0 and (c == '*' or c == '?' or c == '['))) return true;
    return false;
}

/// The options of pathname expansion that bash's `shopt` sets.
pub fn globOptions(sh: *const Shell) glob.Options {
    return .{ .period = !sh.shopt.dotglob, .extglob = sh.shopt.extglob, .casefold = sh.shopt.nocaseglob, .globstar = sh.shopt.globstar };
}

/// The fields a word expands to, appended to `out`. Under the name bash the
/// word's brace expansion comes first: each word it makes is expanded as any.
pub fn expandFields(sh: *Shell, word: parse.Word, out: *std.ArrayList([]const u8)) anyerror!void {
    if (sh.bash and sh.opts.get(.braceexpand) and brace.has(word.parts)) {
        for (try brace.expand(sh.g.arena, word.parts)) |parts| try expandWordFields(sh, .{ .parts = parts, .line = word.line }, out);
        return;
    }
    return expandWordFields(sh, word, out);
}

/// A word that has no brace expansion left: its fields.
fn expandWordFields(sh: *Shell, word: parse.Word, out: *std.ArrayList([]const u8)) anyerror!void {
    var b = Builder.init(sh, true);
    for (word.parts) |p| try part(&b, p, false, false);
    try b.pushField();
    const arena = sh.g.arena;
    for (b.fields.items) |f| {
        if (sh.opts.get(.noglob) or !hasMeta(f)) {
            try out.append(arena, f.bytes);
            continue;
        }
        const pat = try toPattern(arena, f.bytes, f.q);
        const matches = glob.expand(arena, sh.g.io, sh.cwd.dir, pat, globOptions(sh)) catch &.{};
        if (matches.len == 0) {
            if (sh.shopt.failglob) return state.abortLine(sh, 1, "no match: {s}", .{f.bytes});
            if (!sh.shopt.nullglob) try out.append(arena, f.bytes);
        } else for (matches) |m| try out.append(arena, m);
    }
}

/// The fields of several words (a command's arguments, a `for` list).
pub fn expandArgs(sh: *Shell, words: []const parse.Word) anyerror![]const []const u8 {
    var out: std.ArrayList([]const u8) = .empty;
    for (words) |w| {
        if (w.line != 0) sh.lineno = w.line;
        try expandFields(sh, w, &out);
    }
    return out.items;
}

/// The words of a command. When the command is `export`, `readonly` or
/// `local` (found after expanding the first word), the arguments that look
/// like assignments (`NAME=value`) are expanded as assignments are, to one
/// string each (no field splitting, no pathname expansion), so that
/// `export CFLAGS=$(cmd printing "-g -O2")` is one argument.
pub fn expandCommand(sh: *Shell, words: []const parse.Word) anyerror![]const []const u8 {
    var out: std.ArrayList([]const u8) = .empty;
    if (words.len == 0) return out.items;
    if (words[0].line != 0) sh.lineno = words[0].line;
    try expandFields(sh, words[0], &out);
    const first: []const u8 = if (out.items.len > 0) out.items[0] else "";
    const decl_cmd = std.mem.eql(u8, first, "export") or std.mem.eql(u8, first, "readonly") or std.mem.eql(u8, first, "local") or
        std.mem.eql(u8, first, "declare") or std.mem.eql(u8, first, "typeset");
    for (words[1..]) |w| {
        if (w.line != 0) sh.lineno = w.line;
        if (decl_cmd and w.parts.len > 0 and w.parts[w.parts.len - 1] == .array) {
            // `declare -a x=(1 2)`: the elements are expanded here and travel as one argument
            const lit = w.parts[w.parts.len - 1].array;
            const prefix = try expandString(sh, .{ .parts = w.parts[0 .. w.parts.len - 1], .line = w.line });
            try out.append(sh.g.arena, try vars.encodeLiteral(sh, prefix, lit));
        } else if (decl_cmd and looksLikeAssignment(w)) {
            try out.append(sh.g.arena, try expandString(sh, w));
        } else try expandFields(sh, w, &out);
    }
    return out.items;
}

fn looksLikeAssignment(w: parse.Word) bool {
    if (w.parts.len == 0 or w.parts[0] != .lit) return false;
    const t = w.parts[0].lit;
    const eq = std.mem.indexOfScalar(u8, t, '=') orelse return false;
    return state.isName(t[0..eq]);
}

/// One string: no field splitting, no pathname expansion.
pub fn expandString(sh: *Shell, word: parse.Word) anyerror![]const u8 {
    var b = Builder.init(sh, false);
    for (word.parts) |p| try part(&b, p, false, false);
    return b.bytes.items;
}

/// The target of a redirection: one string. In bash a word with a brace expression
/// that makes more than one word is an "ambiguous redirect".
pub fn expandTarget(sh: *Shell, word: parse.Word) anyerror![]const u8 {
    if (sh.bash and sh.opts.get(.braceexpand) and brace.has(word.parts)) {
        const ws = try brace.expand(sh.g.arena, word.parts);
        if (ws.len != 1) return error.AmbiguousRedirect;
        return expandString(sh, .{ .parts = ws[0], .line = word.line });
    }
    return expandString(sh, word);
}

/// One string with, for each byte, whether it was quoted (the right side of
/// `=~`: quoted text is literal in the regular expression).
pub fn expandMarked(sh: *Shell, word: parse.Word) anyerror!Field {
    var b = Builder.init(sh, false);
    for (word.parts) |p| try part(&b, p, false, false);
    return .{ .bytes = b.bytes.items, .q = b.q.items };
}

/// A pattern (for `case` and the like): quoted pattern characters escaped.
pub fn expandPattern(sh: *Shell, word: parse.Word) anyerror![]const u8 {
    var b = Builder.init(sh, false);
    for (word.parts) |p| try part(&b, p, false, false);
    return toPattern(sh.g.arena, b.bytes.items, b.q.items);
}

/// The text of a here-document.
pub fn expandHeredoc(sh: *Shell, doc: *const parse.HereDoc) anyerror![]const u8 {
    var b = Builder.init(sh, false);
    for (doc.body) |p| try part(&b, p, true, false);
    return b.bytes.items;
}

/// `$*` as the shell joins it: by the first character of IFS.
pub fn joinParams(sh: *Shell) Allocator.Error![]const u8 {
    const ifs = sh.getVar("IFS") orelse " \t\n";
    return std.mem.join(sh.g.arena, if (ifs.len > 0) ifs[0..1] else "", sh.params);
}

// ---------------------------------------------------------------------
// bash: what the tree holds and the shell runs only in part (see sh.zig)

/// The text of an extended glob group as pattern text: what is quoted inside it is
/// escaped, `$name` and `${name}` are replaced by the variable's value (a pattern
/// itself, as an unquoted expansion is); any other expansion in it is not
/// implemented (a message and status 2).
fn extPattern(sh: *Shell, raw: []const u8) anyerror![]const u8 {
    const arena = sh.g.arena;
    var out: std.ArrayList(u8) = .empty;
    var i: usize = 0;
    while (i < raw.len) {
        const c = raw[i];
        switch (c) {
            '\\' => {
                try out.append(arena, '\\');
                if (i + 1 < raw.len) try out.append(arena, raw[i + 1]);
                i += 2;
            },
            '\'' => {
                const j = std.mem.indexOfScalarPos(u8, raw, i + 1, '\'') orelse raw.len;
                try escapePattern(arena, &out, raw[i + 1 .. j]);
                i = j + 1;
            },
            '"' => {
                i += 1;
                while (i < raw.len and raw[i] != '"') {
                    if (raw[i] == '\\' and i + 1 < raw.len) {
                        const d = raw[i + 1];
                        if (d == '$' or d == '`' or d == '"' or d == '\\') {
                            try escapePattern(arena, &out, raw[i + 1 .. i + 2]);
                            i += 2;
                            continue;
                        }
                    }
                    if (raw[i] == '$') {
                        const v = try simpleVar(sh, raw, &i);
                        try escapePattern(arena, &out, v);
                        continue;
                    }
                    try escapePattern(arena, &out, raw[i .. i + 1]);
                    i += 1;
                }
                i += 1;
            },
            '$' => try out.appendSlice(arena, try simpleVar(sh, raw, &i)),
            '`' => return state.notYet(sh, "a command substitution inside an extglob group"),
            else => {
                try out.append(arena, c);
                i += 1;
            },
        }
    }
    return out.items;
}

fn escapePattern(arena: Allocator, out: *std.ArrayList(u8), bytes: []const u8) Allocator.Error!void {
    for (bytes) |c| {
        if (!std.ascii.isAlphanumeric(c) and c < 0x80) try out.append(arena, '\\');
        try out.append(arena, c);
    }
}

/// `$name` or `${name}` at raw[i.*] (the `$`): the value; i.* moves past it.
fn simpleVar(sh: *Shell, raw: []const u8, i: *usize) anyerror![]const u8 {
    var j = i.* + 1;
    var name: []const u8 = "";
    if (j < raw.len and raw[j] == '{') {
        const close = std.mem.indexOfScalarPos(u8, raw, j, '}') orelse return state.notYet(sh, "an expansion inside an extglob group");
        name = raw[j + 1 .. close];
        j = close + 1;
    } else {
        const st = j;
        while (j < raw.len and (std.ascii.isAlphanumeric(raw[j]) or raw[j] == '_')) j += 1;
        name = raw[st..j];
        if (name.len == 0) {
            // a lone `$`
            i.* += 1;
            return "$";
        }
    }
    if (!state.isName(name) and !(name.len > 0 and std.ascii.isDigit(name[0]))) return state.notYet(sh, "an expansion inside an extglob group");
    i.* = j;
    return switch (try lookupParam(sh, name)) {
        .text => |t| t,
        .list => |l| try join(sh.g.arena, l, " "),
        .unset => "",
    };
}

fn isBashParam(pr: parse.Param) bool {
    if (pr.index != null or pr.bang) return true;
    return switch (pr.op) {
        .substr, .replace, .replace_all, .replace_prefix, .replace_suffix, .upper_first, .upper_all, .lower_first, .lower_all, .transform, .names => true,
        else => false,
    };
}

fn validRef(s: []const u8) bool {
    if (state.isName(s)) return true;
    if (s.len == 0) return false;
    var digits = true;
    for (s) |c| if (!std.ascii.isDigit(c)) {
        digits = false;
    };
    if (digits) return true;
    return s.len == 1 and std.mem.indexOfScalar(u8, "@*#?-$!", s[0]) != null;
}

/// The text of an operand with its parts expanded, the quoting marks kept.
fn operandText(sh: *Shell, parts: []const parse.Part, quoted: bool) anyerror!Builder {
    return operandBuilder(sh, parts, quoted);
}

fn caseMod(arena: Allocator, text: []const u8, pat: []const u8, upper: bool, all: bool) Allocator.Error![]const u8 {
    const out = try arena.dupe(u8, text);
    for (out, 0..) |*c, i| {
        if (!all and i > 0) break;
        if (pat.len > 0 and !fnmatch.match(pat, &.{c.*}, .{})) continue;
        c.* = if (upper) std.ascii.toUpper(c.*) else std.ascii.toLower(c.*);
    }
    return out;
}

/// `${v@Q}`: the value quoted so that the shell reads it back.
pub fn quoteValue(arena: Allocator, s: []const u8) Allocator.Error![]const u8 {
    var plain = true;
    for (s) |c| if (c < 0x20 or c == 0x7f) {
        plain = false;
    };
    var o: std.ArrayList(u8) = .empty;
    if (plain) {
        try o.append(arena, '\'');
        for (s) |c| {
            if (c == '\'') try o.appendSlice(arena, "'\\''") else try o.append(arena, c);
        }
        try o.append(arena, '\'');
        return o.items;
    }
    try o.appendSlice(arena, "$'");
    for (s) |c| switch (c) {
        '\n' => try o.appendSlice(arena, "\\n"),
        '\t' => try o.appendSlice(arena, "\\t"),
        '\r' => try o.appendSlice(arena, "\\r"),
        27 => try o.appendSlice(arena, "\\E"),
        '\\' => try o.appendSlice(arena, "\\\\"),
        '\'' => try o.appendSlice(arena, "\\'"),
        else => if (c < 0x20 or c == 0x7f) try o.print(arena, "\\{o:0>3}", .{c}) else try o.append(arena, c),
    };
    try o.append(arena, '\'');
    return o.items;
}

/// The flags `fnmatch` gets for a pattern of `${v#p}`, `case`, `[[ ]]`: bash's
/// extended groups when `shopt -s extglob`.
pub fn patFlags(sh: *const Shell) fnmatch.Flags {
    return .{ .extglob = sh.shopt.extglob };
}

/// The same with `nocasematch` (`case`, `[[ ]]`, `${v/p/r}`).
pub fn caseFlags(sh: *const Shell) fnmatch.Flags {
    return .{ .extglob = sh.shopt.extglob, .casefold = sh.shopt.nocasematch };
}

/// What `${name[sub]}` names: the value, what to call it in a message (`@` or `*`
/// for a list), and for a list the array it came from.
const RefVal = struct {
    val: Val,
    nm: []const u8,
    /// The variable (`a` of `${a[@]}`), "" for the positional parameters.
    base: []const u8 = "",
    array: ?*const state.Array = null,
    /// `$@` and `$*`: a list of the positional parameters.
    params: bool = false,
};

fn refVal(sh: *Shell, name: []const u8, sub: ?[]const u8) anyerror!RefVal {
    const s = sub orelse {
        const is_params = name.len == 1 and (name[0] == '@' or name[0] == '*');
        return .{ .val = try lookupParam(sh, name), .nm = name, .base = if (is_params) "" else name, .params = is_params };
    };
    if (vars.isAtStar(s)) {
        return .{ .val = .{ .list = try vars.allValues(sh, name) }, .nm = s, .base = name, .array = try vars.lookupArray(sh, name) };
    }
    const nm = try std.fmt.allocPrint(sh.g.arena, "{s}[{s}]", .{ name, s });
    if (try vars.elem(sh, name, s)) |t| return .{ .val = .{ .text = t }, .nm = nm, .base = name };
    return .{ .val = .unset, .nm = nm, .base = name };
}

/// `${!prefix*}` and `${!prefix@}`: the names of the variables that start with
/// the prefix, sorted.
fn namesOf(b: *Builder, pr: parse.Param, quoted: bool) anyerror!void {
    const sh = b.sh;
    var names: std.ArrayList([]const u8) = .empty;
    for (try sh.allVars()) |e| if (std.mem.startsWith(u8, e.name, pr.name)) try names.append(b.arena, e.name);
    if (sh.bash) for (vars.dynamic_names) |dn| {
        if (!std.mem.startsWith(u8, dn, pr.name)) continue;
        var have = false;
        for (names.items) |x| if (std.mem.eql(u8, x, dn)) {
            have = true;
        };
        if (!have) try names.append(b.arena, dn);
    };
    std.mem.sortUnstable([]const u8, names.items, {}, struct {
        fn less(_: void, x: []const u8, y: []const u8) bool {
            return std.mem.lessThan(u8, x, y);
        }
    }.less);
    const nm: []const u8 = if (pr.modifier == '*') "*" else "@";
    try emitVal(b, .{ .list = names.items }, nm, quoted);
}

/// The forms of `${...}` that are bash's, and the POSIX ones on subscripted names
/// and on indirection: `${a[i]}` `${a[@]}` `${#a[@]}` `${!a[@]}` `${!ref}`
/// `${!prefix*}`, `${v:o:l}` `${v/p/r}` the case changes and `${v@Q}` on a scalar, on
/// an element, on each element of an array and on `$@`.
fn paramBash(b: *Builder, pr: parse.Param, quoted: bool) anyerror!void {
    const sh = b.sh;
    if (pr.op == .bad) return state.fatal(sh, 2, "Bad substitution", .{});
    if (pr.op == .names) return namesOf(b, pr, quoted);
    var name = pr.name;
    var sub: ?[]const u8 = if (pr.index) |ix| try vars.subText(sh, ix) else null;
    var pr2 = pr;
    if (pr.bang) {
        if (sub) |s| if (vars.isAtStar(s)) {
            // ${!a[@]}: the subscripts
            return emitVal(b, .{ .list = try vars.allKeys(sh, name) }, s, quoted);
        };
        const r0 = try refVal(sh, name, sub);
        const target: []const u8 = switch (r0.val) {
            .text => |t| t,
            .unset => return state.abortLine(sh, 1, "{s}: invalid indirect expansion", .{name}),
            .list => return state.notYet(sh, "indirection through $@"),
        };
        if (vars.splitRef(target)) |r| {
            name = r.name;
            sub = r.sub;
        } else if (validRef(target)) {
            name = target;
            sub = null;
        } else return state.abortLine(sh, 1, "{s}: invalid variable name", .{target});
        pr2.bang = false;
        pr2.index = null;
        pr2.name = name;
    }
    const r = try refVal(sh, name, sub);
    switch (pr2.op) {
        .substr, .replace, .replace_all, .replace_prefix, .replace_suffix, .upper_first, .upper_all, .lower_first, .lower_all, .transform => return textOps(b, pr2, quoted, r),
        .prefix, .prefix_long, .suffix, .suffix_long => if (r.val == .list) return textOps(b, pr2, quoted, r),
        .length => if (r.val == .list and !r.params) {
            // ${#a[@]}: the number of elements
            try b.emit(try std.fmt.allocPrint(b.arena, "{d}", .{r.val.list.len}), quoted);
            if (quoted) b.has = true;
            return;
        },
        .default, .assign, .err, .alt => if (r.val == .list and r.val.list.len == 0) {
            // an empty array (and, in bash, an empty `$@`) is unset
            return paramVal(b, pr2, quoted, .unset, r.nm);
        },
        else => {},
    }
    return paramVal(b, pr2, quoted, r.val, r.nm);
}

/// The number of bytes every match of `pat` has, or null when it can vary (`*`, an extended
/// group): `?`, a bracket expression, an escaped or a plain byte each take one.
fn fixedPatternLen(pat: []const u8, extglob: bool) ?usize {
    var n: usize = 0;
    var i: usize = 0;
    while (i < pat.len) : (n += 1) {
        const c = pat[i];
        if (c == '*') return null;
        if (extglob and i + 1 < pat.len and pat[i + 1] == '(' and std.mem.indexOfScalar(u8, "?*+@!", c) != null) return null;
        if (c == '\\' and i + 1 < pat.len) {
            i += 2;
        } else if (c == '[') {
            // up to the closing `]` (a first `]` after `[`, `[!` or `[^` belongs to the set); no closing one: a plain `[`
            var k = i + 1;
            if (k < pat.len and (pat[k] == '!' or pat[k] == '^')) k += 1;
            if (k < pat.len and pat[k] == ']') k += 1;
            var close: ?usize = null;
            while (k < pat.len) : (k += 1) {
                if (pat[k] == '[' and k + 1 < pat.len and (pat[k + 1] == ':' or pat[k + 1] == '.' or pat[k + 1] == '=')) {
                    const e = std.mem.indexOfPos(u8, pat, k + 2, &.{ pat[k + 1], ']' }) orelse return null;
                    k = e + 1;
                    continue;
                }
                if (pat[k] == ']') {
                    close = k;
                    break;
                }
            }
            i = if (close) |cl| cl + 1 else i + 1;
        } else i += 1;
    }
    return n;
}

/// The replacement string of `${v/pat/rep}` with `&` taken as the matched text
/// (`matched`).
fn expandReplacement(rt: []const u8, matched: []const u8, quoted: bool, q: []const u8, arena: Allocator) Allocator.Error![]const u8 {
    var out: std.ArrayList(u8) = .empty;
    var k: usize = 0;
    while (k < rt.len) : (k += 1) {
        const c = rt[k];
        if (c == '\\' and quoted and k + 1 < rt.len and rt[k + 1] == '&') {
            try out.append(arena, '&');
            k += 1;
        } else if (c == '\\' and quoted and k + 1 < rt.len and rt[k + 1] == '\\') {
            try out.append(arena, '\\');
            k += 1;
        } else if (c == '\\' and quoted and k + 1 < rt.len) {
            // quote removal: a backslash in front of any other byte goes
            try out.append(arena, rt[k + 1]);
            k += 1;
        } else if (c == '&' and (quoted or q[k] == 0)) {
            try out.appendSlice(arena, matched);
        } else try out.append(arena, c);
    }
    return out.items;
}

/// `${v@E}`: the backslash escapes of `$'...'` undone.
fn unescapeText(sh: *Shell, text: []const u8) Allocator.Error![]const u8 {
    const arena = sh.g.arena;
    var o: std.ArrayList(u8) = .empty;
    var i: usize = 0;
    while (i < text.len) : (i += 1) {
        const c = text[i];
        if (c != '\\' or i + 1 >= text.len) {
            try o.append(arena, c);
            continue;
        }
        i += 1;
        switch (text[i]) {
            'a' => try o.append(arena, 7),
            'b' => try o.append(arena, 8),
            'e', 'E' => try o.append(arena, 27),
            'f' => try o.append(arena, 12),
            'n' => try o.append(arena, '\n'),
            'r' => try o.append(arena, '\r'),
            't' => try o.append(arena, '\t'),
            'v' => try o.append(arena, 11),
            '\\' => try o.append(arena, '\\'),
            '\'' => try o.append(arena, '\''),
            '"' => try o.append(arena, '"'),
            '?' => try o.append(arena, '?'),
            '0'...'7' => {
                var v: u32 = 0;
                var n: usize = 0;
                while (n < 3 and i < text.len and text[i] >= '0' and text[i] <= '7') : (n += 1) {
                    v = v * 8 + (text[i] - '0');
                    i += 1;
                }
                i -= 1;
                try o.append(arena, @truncate(v));
            },
            'x' => {
                var v: u32 = 0;
                var n: usize = 0;
                while (n < 2 and i + 1 < text.len and std.ascii.isHex(text[i + 1])) : (n += 1) {
                    v = v * 16 + (std.fmt.charToDigit(text[i + 1], 16) catch 0);
                    i += 1;
                }
                if (n == 0) try o.appendSlice(arena, "\\x") else try o.append(arena, @truncate(v));
            },
            'u', 'U' => {
                const max: usize = if (text[i] == 'u') 4 else 8;
                var v: u32 = 0;
                var n: usize = 0;
                const kind = text[i];
                while (n < max and i + 1 < text.len and std.ascii.isHex(text[i + 1])) : (n += 1) {
                    v = v * 16 + (std.fmt.charToDigit(text[i + 1], 16) catch 0);
                    i += 1;
                }
                if (n == 0) {
                    try o.append(arena, '\\');
                    try o.append(arena, kind);
                } else if (v < 0x80) {
                    try o.append(arena, @truncate(v));
                } else if (state.shellUtf8(sh) and v <= 0x10ffff) {
                    var buf: [4]u8 = undefined;
                    const len = std.unicode.utf8Encode(@intCast(v), &buf) catch 0;
                    try o.appendSlice(arena, buf[0..len]);
                } else if (kind == 'u') try o.print(arena, "\\u{X:0>4}", .{v}) else try o.print(arena, "\\U{X:0>8}", .{v});
            },
            'c' => {
                if (i + 1 < text.len) {
                    i += 1;
                    try o.append(arena, text[i] & 0x1f);
                }
            },
            else => {
                try o.append(arena, '\\');
                try o.append(arena, text[i]);
            },
        }
    }
    return o.items;
}

/// The attribute letters of a variable, as `${v@a}` and `declare -p` write them.
pub fn attrLetters(arena: Allocator, v: state.Var) Allocator.Error![]const u8 {
    var o: std.ArrayList(u8) = .empty;
    if (v.arr) |a| try o.append(arena, if (a.assoc) 'A' else 'a');
    if (v.integer) try o.append(arena, 'i');
    if (v.readonly) try o.append(arena, 'r');
    if (v.exported) try o.append(arena, 'x');
    if (v.lower) try o.append(arena, 'l');
    if (v.upper) try o.append(arena, 'u');
    return o.items;
}

/// `${v@A}`: the declaration that would recreate the variable. `full` for a whole
/// array (`${a[@]@A}`); `${a@A}` is the declaration of element 0, with the array's flags.
fn assignForm(sh: *Shell, name: []const u8, val: Val, full: bool) anyerror![]const u8 {
    const arena = sh.g.arena;
    const e = sh.varEntry(name) orelse return "";
    if (e.v.arr == null and val == .unset) return "";
    const letters = try attrLetters(arena, e.v);
    var o: std.ArrayList(u8) = .empty;
    if (e.v.arr) |a| if (full) {
        try o.print(arena, "declare -{s} {s}=", .{ letters, name });
        try decl.writeArrayValue(sh, &o, a);
        return o.items;
    };
    if (val == .unset) return std.fmt.allocPrint(arena, "declare -{s} {s}", .{ letters, name });
    const text: []const u8 = switch (val) {
        .text => |t| t,
        else => "",
    };
    if (letters.len == 0) {
        try o.print(arena, "{s}={s}", .{ name, try quoteValue(arena, text) });
    } else try o.print(arena, "declare -{s} {s}={s}", .{ letters, name, try quoteValue(arena, text) });
    return o.items;
}

/// One value through a text operation of bash: `${v:o:l}` is not here (it needs the
/// whole list), the others are. Null: the operation makes nothing (`${v@Q}` of an
/// unset variable).
fn textOp(sh: *Shell, pr: parse.Param, text: []const u8, set: bool, quoted: bool, r: RefVal) anyerror!?[]const u8 {
    const arena = sh.g.arena;
    switch (pr.op) {
        .replace, .replace_all, .replace_prefix, .replace_suffix => {
            const pat = try operandPattern(sh, pr.word);
            const rb = try operandBuilder(sh, pr.word2, quoted);
            const flags = caseFlags(sh);
            var out: std.ArrayList(u8) = .empty;
            var i: usize = 0;
            var done = false;
            if (pat.len == 0) {
                // an empty pattern matches nothing, except at the anchored ends
                const rep = try expandReplacement(rb.bytes.items, text, quoted, rb.q.items, arena);
                return switch (pr.op) {
                    .replace_prefix => try std.mem.concat(arena, u8, &.{ rep, text }),
                    .replace_suffix => try std.mem.concat(arena, u8, &.{ text, rep }),
                    else => text,
                };
            }
            // the cheap cases of a long text: a pattern that always matches the same number of bytes, and
            // one that starts with a plain byte (tried only where that byte is)
            const fixed = fixedPatternLen(pat, flags.extglob);
            const first: ?u8 = if (!flags.casefold and pat.len > 0 and std.mem.indexOfScalar(u8, "*?[\\+@!(", pat[0]) == null) pat[0] else null;
            while (i <= text.len) {
                var mend: ?usize = null;
                if (!done or pr.op == .replace_all) {
                    if (pr.op == .replace_suffix) {
                        // the longest suffix: the first start from the left that reaches the end
                        if (fixed != null and text.len - i != fixed.?) {} else if (fnmatch.match(pat, text[i..], flags)) mend = text.len;
                    } else if (pr.op != .replace_prefix or i == 0) {
                        if (fixed) |f| {
                            if (i + f <= text.len and fnmatch.match(pat, text[i .. i + f], flags)) mend = i + f;
                        } else if (first != null and (i >= text.len or text[i] != first.?)) {} else {
                            var j: usize = text.len + 1;
                            while (j > i) {
                                j -= 1;
                                if (fnmatch.match(pat, text[i..j], flags)) {
                                    mend = j;
                                    break;
                                }
                            }
                        }
                    }
                }
                if (mend) |e| {
                    // `&` in the replacement is the matched text (bash 5.2's patsub_replacement)
                    try out.appendSlice(arena, try expandReplacement(rb.bytes.items, text[i..e], quoted, rb.q.items, arena));
                    done = true;
                    // a match that took the rest of the text ends a `//` (`${v//*/X}` is one X)
                    if (e > i and e == text.len and pr.op == .replace_all) break;
                    if (e == i) {
                        if (i < text.len) try out.append(arena, text[i]);
                        i += 1;
                    } else i = e;
                    if (pr.op != .replace_all) {
                        if (i <= text.len) try out.appendSlice(arena, text[@min(i, text.len)..]);
                        break;
                    }
                    continue;
                }
                if (i < text.len) try out.append(arena, text[i]);
                i += 1;
                if (pr.op == .replace_prefix) {
                    if (i <= text.len) try out.appendSlice(arena, text[@min(i, text.len)..]);
                    break;
                }
            }
            return out.items;
        },
        .upper_first, .upper_all, .lower_first, .lower_all => {
            const pat = try operandPattern(sh, pr.word);
            const up = pr.op == .upper_first or pr.op == .upper_all;
            const all = pr.op == .upper_all or pr.op == .lower_all;
            return try caseMod(arena, text, pat, up, all);
        },
        .prefix, .prefix_long, .suffix, .suffix_long => {
            const pat = try operandPattern(sh, pr.word);
            return trim(text, pat, pr.op, patFlags(sh));
        },
        .transform => switch (pr.modifier) {
            'Q' => return if (set) try quoteValue(arena, text) else null,
            'U' => return try caseMod(arena, text, "", true, true),
            'L' => return try caseMod(arena, text, "", false, true),
            'u' => return try caseMod(arena, text, "", true, false),
            'E' => return try unescapeText(sh, text),
            'a' => {
                const e = sh.varEntry(r.base) orelse return "";
                return try attrLetters(arena, e.v);
            },
            'A' => return try assignForm(sh, r.base, if (set) Val{ .text = text } else .unset, false),
            'P', 'K', 'k' => return state.fatal(sh, 2, "not implemented yet: ${{v@{c}}}", .{pr.modifier}),
            else => {
                if (sh.bash) return state.abortLine(sh, 1, "${{{s}@{c}}}: bad substitution", .{ r.nm, pr.modifier });
                return state.fatal(sh, 2, "${{{s}@{c}}}: bad substitution", .{ r.nm, pr.modifier });
            },
        },
        else => unreachable,
    }
}

/// `${v:o:l}` on a list: positional parameters count from `$0` for offset 0; an
/// array's offset is a subscript (the elements from that index on).
fn substrList(b: *Builder, pr: parse.Param, quoted: bool, r: RefVal, off0: i64, len: ?i64) anyerror!void {
    const sh = b.sh;
    const arena = b.arena;
    var off = off0;
    if (r.params) {
        // $0 comes first for offset 0; a negative offset counts from the last parameter
        const n: i64 = @intCast(sh.params.len);
        if (off < 0) off += n + 1;
        if (off < 0) return emitVal(b, .{ .list = &.{} }, r.nm, quoted);
        var all: std.ArrayList([]const u8) = .empty;
        try all.append(arena, sh.name0);
        try all.appendSlice(arena, sh.params);
        const start: usize = @intCast(@min(off, n + 1));
        var end: usize = all.items.len;
        if (len) |l| {
            if (l < 0) return state.abortLine(sh, 1, "{d}: substring expression < 0", .{l});
            end = @min(end, start + @as(usize, @intCast(l)));
        }
        return emitVal(b, .{ .list = all.items[start..end] }, r.nm, quoted);
    }
    _ = pr;
    var out: std.ArrayList([]const u8) = .empty;
    if (len) |l| if (l < 0) return state.abortLine(sh, 1, "{d}: substring expression < 0", .{l});
    const limit: usize = if (len) |l| @intCast(l) else std.math.maxInt(usize);
    if (r.array) |a| {
        if (a.assoc) {
            // by position, the order the keys are listed in
            const vals = try a.values(arena);
            const n: i64 = @intCast(vals.len);
            if (off < 0) off += n;
            if (off >= 0 and off <= n) {
                const start: usize = @intCast(off);
                const end = @min(vals.len, start +| limit);
                try out.appendSlice(arena, vals[start..end]);
            }
        } else {
            if (off < 0) off += a.nextIndex();
            if (off >= 0) {
                for (a.items.items) |it| {
                    if (it.idx < off) continue;
                    if (out.items.len >= limit) break;
                    try out.append(arena, it.val);
                }
            }
        }
    } else if (r.val == .list and r.val.list.len > 0) {
        // a scalar is an array of one element, index 0
        if (off <= 0 and limit > 0) try out.append(arena, r.val.list[0]);
    }
    return emitVal(b, .{ .list = out.items }, r.nm, quoted);
}

/// `${v:o:l}` of a scalar.
fn substrText(b: *Builder, quoted: bool, r: RefVal, off: i64, len: ?i64) anyerror!void {
    const sh = b.sh;
    const text: []const u8 = switch (r.val) {
        .text => |t| t,
        else => "",
    };
    const n: i64 = @intCast(text.len);
    var o = off;
    if (o < 0) o += n;
    var out: []const u8 = "";
    if (o >= 0 and o <= n) {
        var end: i64 = n;
        if (len) |l| end = if (l < 0) n + l else @min(n, o + l);
        if (end < o) return state.abortLine(sh, 1, "{d}: substring expression < 0", .{len.?});
        out = text[@intCast(o)..@intCast(end)];
    }
    try b.emit(out, quoted);
    if (quoted) b.has = true;
}

/// `${v:o:l}`, `${v/p/r}`, the case changes and `${v@X}` on a value (a scalar, an
/// element, or every element of a list).
fn textOps(b: *Builder, pr: parse.Param, quoted: bool, r: RefVal) anyerror!void {
    const sh = b.sh;
    const arena = b.arena;
    if (r.val == .unset and sh.opts.get(.nounset)) return nounset(sh, r.nm);
    if (pr.op == .substr) {
        const off_text = try operandString(sh, pr.word, false);
        const off: i64 = if (std.mem.trim(u8, off_text, " \t\n").len == 0) 0 else try arithEvalMode(sh, off_text, true);
        var len: ?i64 = null;
        if (pr.colon) {
            const len_text = try operandString(sh, pr.word2, false);
            len = if (std.mem.trim(u8, len_text, " \t\n").len == 0) 0 else try arithEvalMode(sh, len_text, true);
        }
        if (r.val == .list and r.array == null and !r.params and r.val.list.len == 1) {
            // `${s[@]:o:l}` of a scalar is the substring of its value
            var r2 = r;
            r2.val = .{ .text = r.val.list[0] };
            return substrText(b, quoted, r2, off, len);
        }
        if (r.val == .list) return substrList(b, pr, quoted, r, off, len);
        return substrText(b, quoted, r, off, len);
    }
    if (pr.op == .transform and pr.modifier == 'A' and r.val == .list) {
        // `${a[@]@A}`: one declaration for the whole array
        try b.emit(try assignForm(sh, r.base, .{ .text = "" }, true), quoted);
        if (quoted) b.has = true;
        return;
    }
    switch (r.val) {
        .list => |l| {
            var res: std.ArrayList([]const u8) = .empty;
            for (l) |t| if (try textOp(sh, pr, t, true, quoted, r)) |x| try res.append(arena, x);
            try emitVal(b, .{ .list = res.items }, r.nm, quoted);
        },
        else => {
            const set = r.val != .unset;
            const text: []const u8 = switch (r.val) {
                .text => |t| t,
                else => "",
            };
            if (try textOp(sh, pr, text, set, quoted, r)) |x| try b.emit(x, quoted);
            if (quoted) b.has = true;
        },
    }
}

/// The text of the parts of a `(( ))`, `for (( ))` section: expanded like the
/// inside of a `$(( ))`.
pub fn arithParts(sh: *Shell, parts: []const parse.Part) anyerror![]const u8 {
    var sb = Builder.init(sh, false);
    for (parts) |x| try part(&sb, x, true, false);
    return sb.bytes.items;
}

/// The value of an arithmetic expression; an error ends the shell, as in `$(( ))`.
pub fn arithValue(sh: *Shell, text: []const u8) anyerror!i64 {
    return arithEval(sh, text);
}

/// The same, but an error is a message (after `prefix`) and null: the
/// command that holds the expression fails with status 1 and the shell goes on
/// (bash's `(( ))`).
pub fn arithSoft(sh: *Shell, text: []const u8, prefix: []const u8) anyerror!?i64 {
    const cb = struct {
        fn get(ptr: *anyopaque, name: []const u8) ?[]const u8 {
            const s: *Shell = @ptrCast(@alignCast(ptr));
            return vars.arithGet(s, name);
        }
        fn set(ptr: *anyopaque, name: []const u8, v: i64) bool {
            const s: *Shell = @ptrCast(@alignCast(ptr));
            return vars.arithSet(s, name, v);
        }
    };
    var msg: []const u8 = "";
    return arith.evalExt(sh.g.arena, .{ .ptr = sh, .get = cb.get, .set = cb.set }, text, &msg, true) catch |e| switch (e) {
        error.Arith => {
            sh.say("{s}: {s}", .{ prefix, msg });
            return null;
        },
        else => |other| return other,
    };
}

// ---------------------------------------------------------------------
// tests (the bulk is testdata/sh_expand.in, checked against dash)

const tu = @import("sh_testutil.zig");

test "field splitting by IFS: white space, other characters, empty fields" {
    const p = "p() { for a; do printf '[%s]' \"$a\"; done; echo; }; ";
    try tu.expectOut(p ++ "x=' a  b '; p $x", "[a][b]\n");
    try tu.expectOut(p ++ "IFS=:; x=':a::b:'; p $x", "[][a][][b]\n");
    try tu.expectOut(p ++ "IFS=': '; x=' a : b :: c '; p $x", "[a][b][][c]\n");
    try tu.expectOut(p ++ "IFS=; x='a b'; p $x", "[a b]\n");
    try tu.expectOut(p ++ "x='a b'; p \"$x\" '$x' $x", "[a b][$x][a][b]\n");
    try tu.expectOut(p ++ "e=; p $e '' \"$e\" a$e", "[][][a]\n");
}

test "\"$@\" and \"$*\"" {
    const p = "p() { for a; do printf '[%s]' \"$a\"; done; echo; }; ";
    try tu.expectOut(p ++ "set -- 'a b' c; p \"$@\"; p \"$*\"; p $@", "[a b][c]\n[a b c]\n[a][b][c]\n");
    try tu.expectOut(p ++ "set --; p \"$@\" x; p a\"$@\"b", "[x]\n[ab]\n");
    try tu.expectOut(p ++ "set -- 1 2; p \"a$@\" \"$@b\"", "[a1][2][1][2b]\n");
    try tu.expectOut(p ++ "set -- a b; IFS=:; p \"$*\"", "[a:b]\n");
}

test "parameter expansion forms" {
    try tu.expectOut("x=abc; echo ${x#a} ${x%c} ${x##*b} ${x%%b*} ${#x} ${x:-d} ${y:-d} ${y+z} ${x:+z}", "bc ab c a 3 abc d z\n");
    try tu.expectOut("echo ${y:=5} $y ${z=} [${z-q}]", "5 5 []\n");
    try tu.expectStatus("echo ${u?missing}; echo no", "", 2);
    // bash's ${x:0:2} (dash: "Bad substitution"), which the shell runs under both names
    try tu.expectStatus("echo ${x:0:2}; echo no", "\nno\n", 0);
    try tu.expectStatus("set -u; echo $nothing; echo no", "", 2);
}

test "pattern quoting in ${x#pat} and case" {
    try tu.expectOut("x='a*b'; echo ${x#\"a*\"} ${x#a*} ${x%\\*b}", "b *b a\n");
    try tu.expectOut("p='[ab]'; case a in $p) echo glob;; esac; case a in \"$p\") echo lit;; *) echo no;; esac", "glob\nno\n");
}

test "command substitution strips trailing newlines and runs on a copy" {
    try tu.expectOut("x=$(printf 'a\\n\\n\\n'); echo \"[$x]\"; y=1; echo $(y=2) $y", "[a]\n1\n");
    try tu.expectOut("echo `echo \\`echo nested\\``; echo \"$(echo 'a  b')\"", "nested\na  b\n");
}

test "arithmetic expansion: values, errors end the shell" {
    try tu.expectOut("echo $((1+2*3)) $((x=4)) $x $((x<<2)) $((07+0x10))", "7 4 4 16 23\n");
    try tu.expectStatus("echo $((1/0)); echo no", "", 2);
    // bash's ** (dash: an error), which the shell runs under both names
    try tu.expectStatus("echo $((2**3)); echo no", "8\nno\n", 0);
}

test "tilde expansion" {
    try tu.expectOut("HOME=/h; echo ~ ~/x a:~ \"~\" x=~; y=a:~:b; echo $y", "/h /h/x a:~ ~ x=~\na:/h:b\n");
    try tu.expectOut("HOME=; echo ~/x", "/x\n");
    try tu.expectOut("unset HOME; echo ~", "~\n");
}

test "pathname expansion" {
    try tu.expectOut("touch b a .h; echo * ; echo [ab]; echo \"*\" \\*; echo nomatch*; set -f; echo *", "a b\na b\n* *\nnomatch*\n*\n");
    try tu.expectOut("mkdir d; touch d/x; echo */ d/* */x", "d/ d/x d/x\n");
}
