//! find_expr: find's command line read into a program: the options before
//! the paths, the paths, and the expression as a tree of nodes (find.zig
//! walks the file system and evaluates the tree). std only.
//!
//! The expression is GNU find's: primaries, `( )`, `!` `-not`, `-a` `-and`
//! (also by juxtaposition), `-o` `-or`, and `,` (lowest). `!` binds the
//! tightest, then and, then or, then comma. A primary that is not
//! followed by an action gets `-print`: when the expression holds no
//! action at all (`-prune` and `-quit` are not actions), it is read as
//! `( EXPR ) -print`. An empty expression is `-print`.
//!
//! Options before the paths: -H -L -P (the last wins), -Olevel (ignored);
//! -D is status 2. The paths are the arguments before the first one that
//! starts with `-` or is one of `( ) ! ,`; no path is `.`.
//!
//! Global options, accepted anywhere in the expression and always true:
//! -depth (and its old name -d), -maxdepth N, -mindepth N, -xdev and -mount, -follow (as -L),
//! -daystart, -noleaf, -warn, -nowarn, -ignore_readdir_race,
//! -noignore_readdir_race. -regextype is positional (it sets the type of
//! the -regex and -iregex that come after it).
//!
//! The syntax errors, a bad argument, an unknown file: a message and
//! status 1, as GNU find. An unknown predicate or a missing argument is
//! status 2 (r-zig's rule), as is anything find has and this does not:
//! -ok and -okdir (they ask on the terminal), -fstype, -context, -D, -regextype awk, the format directives %F %Z %B, -newerBX.
//!
//! -regextype: `posix-extended` is an ERE; `egrep` and `posix-egrep` are
//! an ERE in which a `*`, `+` or `?` that starts the expression (or follows
//! `(` or `|`) is left out (in `posix-extended` it is an error); `posix-basic`, `ed`, `sed`, `grep` are a
//! BRE with GNU's `\+ \? \|`; `posix-minimal-basic` is a BRE without
//! them (they are the characters).
//! `emacs`, which is GNU's default (also `findutils-default`), is read as
//! a BRE with Emacs's operators: `+` and `?` repeat, `\+` and `\?` are
//! the characters, `\( \) \|` group and alternate, `*` repeats; there are
//! no intervals (`\{` is a brace) and no character classes (`[[:digit:]]` is
//! the set `[:digit` and then a `]`: say `-regextype posix-extended` for
//! classes); the Emacs syntax classes `\sC` and `\cC` are not
//! known (`\s` is white space, as in the C library). `awk` types are
//! status 2.
//!
//! -mtime, -atime, -ctime, -mmin, -amin and -cmin take a number as C's
//! strtod reads it (`1.5`, `0x1p0`, `1e0`, ` 1`, `inf`); -newerXt reads
//! its date as date -d does (`yesterday`, `2 days ago`, `1 Jan 2020`; a
//! date without a zone is in the zone of TZ, UTC when TZ is not set and
//! there is no /etc/localtime).
const std = @import("std");
const Io = std.Io;
const Allocator = std.mem.Allocator;
const applet = @import("applet.zig");
const fsx = @import("fsx.zig");
const fsmode = @import("fsmode.zig");
const regex = @import("regex.zig");
const date = @import("date.zig");
const tzinfo = @import("tzinfo.zig");
const find_fmt = @import("find_fmt.zig");

pub const Cmp = enum { lt, eq, gt };

/// `n`, `+n` or `-n`.
pub const Count = struct { cmp: Cmp = .eq, n: u64 = 0 };

pub const Which = enum { a, c, m };

pub const Pat = struct { text: []const u8, fold: bool };

pub const Test = union(enum) {
    always: bool,
    name: Pat,
    path: Pat,
    lname: Pat,
    regex: *const regex.Regex,
    /// A bit per kind (kindBit); `x` looks at what the other way of
    /// following links gives.
    kind: struct { mask: u8, x: bool },
    size: struct { c: Count, unit: u64 },
    empty,
    newer: struct { which: Which, ref: fsx.Ts },
    /// `x` days or minutes (-mtime, -mmin and the others take a real number, as strtod reads one)
    age: struct { which: Which, minutes: bool, cmp: Cmp, x: f64 },
    perm: struct { how: enum { exact, all, any }, bits: u32 },
    used: Count,
    links: Count,
    inum: Count,
    uid: Count,
    gid: Count,
    nouser,
    nogroup,
    readable,
    writable,
    executable,
    samefile: struct { dev: u64, ino: u64 },
};

pub fn kindBit(k: Io.File.Kind) u8 {
    return switch (k) {
        .file => 1,
        .directory => 2,
        .sym_link => 4,
        .block_device => 8,
        .character_device => 16,
        .named_pipe => 32,
        .unix_domain_socket => 64,
        else => 0,
    };
}

/// An output that is not stdout: a file named by -fprint and the others,
/// or stdout/stderr by the names /dev/stdout and /dev/stderr.
pub const Sink = struct {
    w: *Io.Writer,
    file: ?Io.File = null,
    fw: ?*Io.File.Writer = null,
};

pub const Exec = struct {
    /// The command and its arguments; for `+` without the last `{}`.
    argv: []const []const u8,
    plus: bool,
    /// -execdir: run in the file's directory, with ./NAME for `{}`.
    dir: bool,
    items: std.ArrayList([]const u8) = .empty,
    size: usize = 0,
    cur_dir: ?[]const u8 = null,
};

pub const Action = union(enum) {
    print: struct { nul: bool, sink: ?*Sink },
    printf: struct { fmt: find_fmt.Format, sink: ?*Sink },
    ls: ?*Sink,
    exec: *Exec,
    delete,
    prune,
    quit,
};

pub const Node = union(enum) {
    t: Test,
    action: Action,
    not: *Node,
    and_: [2]*Node,
    or_: [2]*Node,
    comma: [2]*Node,
};

pub const Follow = enum { p, h, l };

pub const Program = struct {
    root: *Node,
    paths: []const []const u8,
    follow: Follow = .p,
    depth_first: bool = false,
    maxdepth: ?u64 = null,
    mindepth: u64 = 0,
    xdev: bool = false,
    daystart: bool = false,
    execs: []const *Exec = &.{},
    sinks: []const *Sink = &.{},
    /// The time find started, ns since 1970 (set by the caller).
    now_ns: i96 = 0,
};

pub const ParseError = error{Bad} || Allocator.Error;

const Prim = enum {
    // tests with an argument
    name,
    iname,
    path,
    ipath,
    lname,
    ilname,
    regex,
    iregex,
    type_,
    xtype,
    size,
    newer,
    anewer,
    cnewer,
    mtime,
    atime,
    ctime,
    mmin,
    amin,
    cmin,
    used,
    perm,
    links,
    inum,
    uid,
    gid,
    user,
    group,
    samefile,
    // tests
    empty,
    true_,
    false_,
    nouser,
    nogroup,
    readable,
    writable,
    executable,
    // options
    regextype,
    depth,
    maxdepth,
    mindepth,
    xdev,
    follow,
    daystart,
    ignored,
    // actions
    print,
    print0,
    printf,
    fprint,
    fprint0,
    fprintf,
    ls,
    fls,
    exec,
    execdir,
    ok,
    prune,
    quit,
    delete,
};

const prims = std.StaticStringMap(Prim).initComptime(.{
    .{ "-name", .name },
    .{ "-iname", .iname },
    .{ "-path", .path },
    .{ "-wholename", .path },
    .{ "-ipath", .ipath },
    .{ "-iwholename", .ipath },
    .{ "-lname", .lname },
    .{ "-ilname", .ilname },
    .{ "-regex", .regex },
    .{ "-iregex", .iregex },
    .{ "-type", .type_ },
    .{ "-xtype", .xtype },
    .{ "-size", .size },
    .{ "-newer", .newer },
    .{ "-anewer", .anewer },
    .{ "-cnewer", .cnewer },
    .{ "-mtime", .mtime },
    .{ "-atime", .atime },
    .{ "-ctime", .ctime },
    .{ "-mmin", .mmin },
    .{ "-amin", .amin },
    .{ "-cmin", .cmin },
    .{ "-used", .used },
    .{ "-perm", .perm },
    .{ "-links", .links },
    .{ "-inum", .inum },
    .{ "-uid", .uid },
    .{ "-gid", .gid },
    .{ "-user", .user },
    .{ "-group", .group },
    .{ "-samefile", .samefile },
    .{ "-empty", .empty },
    .{ "-true", .true_ },
    .{ "-false", .false_ },
    .{ "-nouser", .nouser },
    .{ "-nogroup", .nogroup },
    .{ "-readable", .readable },
    .{ "-writable", .writable },
    .{ "-executable", .executable },
    .{ "-regextype", .regextype },
    .{ "-depth", .depth },
    .{ "-d", .depth },
    .{ "-maxdepth", .maxdepth },
    .{ "-mindepth", .mindepth },
    .{ "-xdev", .xdev },
    .{ "-mount", .xdev },
    .{ "-follow", .follow },
    .{ "-daystart", .daystart },
    .{ "-noleaf", .ignored },
    .{ "-warn", .ignored },
    .{ "-nowarn", .ignored },
    .{ "-ignore_readdir_race", .ignored },
    .{ "-noignore_readdir_race", .ignored },
    .{ "-print", .print },
    .{ "-print0", .print0 },
    .{ "-printf", .printf },
    .{ "-fprint", .fprint },
    .{ "-fprint0", .fprint0 },
    .{ "-fprintf", .fprintf },
    .{ "-ls", .ls },
    .{ "-fls", .fls },
    .{ "-exec", .exec },
    .{ "-execdir", .execdir },
    .{ "-ok", .ok },
    .{ "-okdir", .ok },
    .{ "-prune", .prune },
    .{ "-quit", .quit },
    .{ "-delete", .delete },
});

const RegexType = enum { emacs, basic, minimal, extended, egrep };

const SinkName = struct { name: []const u8, sink: *Sink };

const Parser = struct {
    ctx: *applet.Ctx,
    args: []const []const u8,
    i: usize = 0,
    status: *u8,
    follow: Follow = .p,
    rtype: RegexType = .emacs,
    depth_first: bool = false,
    explicit_depth: bool = false,
    maxdepth: ?u64 = null,
    mindepth: u64 = 0,
    xdev: bool = false,
    daystart: bool = false,
    has_action: bool = false,
    has_prune: bool = false,
    has_delete: bool = false,
    now_ns: i96,
    execs: std.ArrayList(*Exec) = .empty,
    sinks: std.ArrayList(*Sink) = .empty,
    sink_names: std.ArrayList(SinkName) = .empty,

    fn bad(p: *Parser, comptime fmt: []const u8, args: anytype) error{Bad} {
        p.ctx.warn(fmt, args);
        p.status.* = 1;
        return error.Bad;
    }

    fn usage(p: *Parser, comptime fmt: []const u8, args: anytype) error{Bad} {
        p.ctx.warn(fmt, args);
        p.status.* = 2;
        return error.Bad;
    }

    fn mk(p: *Parser, n: Node) Allocator.Error!*Node {
        const ptr = try p.ctx.arena.create(Node);
        ptr.* = n;
        return ptr;
    }

    fn peek(p: *const Parser) ?[]const u8 {
        return if (p.i < p.args.len) p.args[p.i] else null;
    }

    fn peekIs(p: *const Parser, text: []const u8) bool {
        return if (p.peek()) |a| std.mem.eql(u8, a, text) else false;
    }

    /// The argument of the predicate just read.
    fn arg(p: *Parser, name: []const u8) ParseError![]const u8 {
        if (p.i >= p.args.len) return p.usage("missing argument to `{s}'", .{name});
        const a = p.args[p.i];
        p.i += 1;
        return a;
    }

    // ---- the grammar

    fn expr(p: *Parser) ParseError!*Node {
        var l = try p.orExpr();
        while (p.peekIs(",")) {
            p.i += 1;
            const r = try p.orExpr();
            l = try p.mk(.{ .comma = .{ l, r } });
        }
        return l;
    }

    fn orExpr(p: *Parser) ParseError!*Node {
        var l = try p.andExpr();
        while (p.peekIs("-o") or p.peekIs("-or")) {
            const op = p.args[p.i];
            p.i += 1;
            if (!p.startsPrimary()) return p.bad("expected an expression after '{s}'", .{op});
            const r = try p.andExpr();
            l = try p.mk(.{ .or_ = .{ l, r } });
        }
        return l;
    }

    /// Whether the next argument can begin an operand.
    fn startsPrimary(p: *const Parser) bool {
        const a = p.peek() orelse return false;
        for ([_][]const u8{ ")", "-o", "-or", ",", "-a", "-and" }) |t| if (std.mem.eql(u8, a, t)) return false;
        return true;
    }

    fn andExpr(p: *Parser) ParseError!*Node {
        var l = try p.unary();
        while (true) {
            if (p.peekIs("-a") or p.peekIs("-and")) {
                const op = p.args[p.i];
                p.i += 1;
                if (!p.startsPrimary()) return p.bad("expected an expression after '{s}'", .{op});
            } else if (!p.startsPrimary()) break;
            const r = try p.unary();
            l = try p.mk(.{ .and_ = .{ l, r } });
        }
        return l;
    }

    fn unary(p: *Parser) ParseError!*Node {
        const a = p.peek() orelse return p.bad("invalid expression", .{});
        if (std.mem.eql(u8, a, "!") or std.mem.eql(u8, a, "-not")) {
            p.i += 1;
            if (!p.startsPrimary()) return p.bad("expected an expression after '{s}'", .{a});
            return p.mk(.{ .not = try p.unary() });
        }
        if (std.mem.eql(u8, a, "(")) {
            p.i += 1;
            if (p.peekIs(")")) return p.bad("invalid expression; empty parentheses are not allowed.", .{});
            if (!p.startsPrimary()) return p.bad("invalid expression; I was expecting to find a ')' somewhere but did not see one.", .{});
            const inner = try p.expr();
            if (!p.peekIs(")")) return p.bad("invalid expression; I was expecting to find a ')' somewhere but did not see one.", .{});
            p.i += 1;
            return inner;
        }
        if (std.mem.eql(u8, a, ")")) return p.bad("invalid expression; you have too many ')'", .{});
        if (std.mem.eql(u8, a, "-o") or std.mem.eql(u8, a, "-or") or std.mem.eql(u8, a, ",") or std.mem.eql(u8, a, "-a") or std.mem.eql(u8, a, "-and"))
            return p.bad("invalid expression; expected an expression before '{s}'", .{a});
        return p.primary();
    }

    fn test_(p: *Parser, t: Test) ParseError!*Node {
        return p.mk(.{ .t = t });
    }

    fn act(p: *Parser, a: Action) ParseError!*Node {
        p.has_action = true;
        return p.mk(.{ .action = a });
    }

    fn primary(p: *Parser) ParseError!*Node {
        const tok = p.args[p.i];
        p.i += 1;
        const which = prims.get(tok) orelse {
            if (std.mem.startsWith(u8, tok, "-newer") and tok.len == 8) return p.newerXY(tok);
            if (tok.len == 0 or tok[0] != '-') return p.bad("paths must precede expression: `{s}'", .{tok});
            return p.usage("unknown predicate `{s}'", .{tok});
        };
        switch (which) {
            .name, .iname => return p.test_(.{ .name = .{ .text = try p.arg(tok), .fold = which == .iname } }),
            .path, .ipath => {
                const text = try p.arg(tok);
                if (text.len > 0 and text[text.len - 1] == '/')
                    p.ctx.warn("warning: {s} {s} will not match anything because it ends with /.", .{ tok, text });
                return p.test_(.{ .path = .{ .text = text, .fold = which == .ipath } });
            },
            .lname, .ilname => return p.test_(.{ .lname = .{ .text = try p.arg(tok), .fold = which == .ilname } }),
            .regex, .iregex => return p.regexTest(try p.arg(tok), which == .iregex),
            .type_, .xtype => return p.typeTest(try p.arg(tok), which == .xtype),
            .size => return p.sizeTest(try p.arg(tok)),
            .newer => return p.newerFile(.m, .m, try p.arg(tok)),
            .anewer => return p.newerFile(.a, .m, try p.arg(tok)),
            .cnewer => return p.newerFile(.c, .m, try p.arg(tok)),
            .mtime, .atime, .ctime, .mmin, .amin, .cmin => {
                const text = try p.arg(tok);
                const c = parseReal(text) orelse return p.bad("invalid argument `{s}' to `{s}'", .{ text, tok });
                const w: Which = switch (which) {
                    .mtime, .mmin => .m,
                    .atime, .amin => .a,
                    else => .c,
                };
                const minutes = which == .mmin or which == .amin or which == .cmin;
                return p.test_(.{ .age = .{ .which = w, .minutes = minutes, .cmp = c.cmp, .x = c.x } });
            },
            .used => {
                const text = try p.arg(tok);
                return p.test_(.{ .used = parseCount(text) orelse return p.bad("invalid argument `{s}' to `{s}'", .{ text, tok }) });
            },
            .perm => return p.permTest(try p.arg(tok)),
            .links => {
                const text = try p.arg(tok);
                return p.test_(.{ .links = parseCount(text) orelse return p.bad("invalid argument `{s}' to `{s}'", .{ text, tok }) });
            },
            .inum => {
                const text = try p.arg(tok);
                return p.test_(.{ .inum = parseCount(text) orelse return p.bad("non-numeric argument to -inum: '{s}'", .{text}) });
            },
            .uid, .gid => {
                const text = try p.arg(tok);
                const c = parseCount(text) orelse return p.bad("invalid argument `{s}' to `{s}'", .{ text, tok });
                return p.test_(if (which == .uid) .{ .uid = c } else .{ .gid = c });
            },
            .user, .group => {
                const text = try p.arg(tok);
                const file: []const u8 = if (which == .user) "/etc/passwd" else "/etc/group";
                const id = lookupId(p.ctx, file, text) orelse
                    return p.bad("invalid {s} name or {s} argument to {s}: '{s}'", .{ if (which == .user) "user" else "group", if (which == .user) "UID" else "GID", tok, text });
                const c: Count = .{ .n = id };
                return p.test_(if (which == .user) .{ .uid = c } else .{ .gid = c });
            },
            .samefile => {
                const text = try p.arg(tok);
                const info = fsx.stat(p.ctx.io, p.ctx.arena, p.ctx.cwd, p.ctx.exe(text), p.follow == .l) catch |e|
                    return p.bad("'{s}': {s}", .{ text, applet.errText(e) });
                return p.test_(.{ .samefile = .{ .dev = info.dev, .ino = info.ino } });
            },
            .empty => return p.test_(.empty),
            .true_ => return p.test_(.{ .always = true }),
            .false_ => return p.test_(.{ .always = false }),
            .nouser => return p.test_(.nouser),
            .nogroup => return p.test_(.nogroup),
            .readable => return p.test_(.readable),
            .writable => return p.test_(.writable),
            .executable => return p.test_(.executable),
            .regextype => {
                const t = try p.arg(tok);
                const eq = std.mem.eql;
                if (eq(u8, t, "emacs") or eq(u8, t, "findutils-default")) {
                    p.rtype = .emacs;
                } else if (eq(u8, t, "posix-basic") or eq(u8, t, "ed") or eq(u8, t, "sed") or eq(u8, t, "grep")) {
                    p.rtype = .basic;
                } else if (eq(u8, t, "posix-minimal-basic")) {
                    p.rtype = .minimal;
                } else if (eq(u8, t, "posix-extended")) {
                    p.rtype = .extended;
                } else if (eq(u8, t, "egrep") or eq(u8, t, "posix-egrep")) {
                    p.rtype = .egrep;
                } else if (eq(u8, t, "awk") or eq(u8, t, "posix-awk") or eq(u8, t, "gnu-awk")) {
                    return p.usage("regular expression type '{s}' is not implemented", .{t});
                } else return p.bad("Unknown regular expression type '{s}'", .{t});
                return p.test_(.{ .always = true });
            },
            .depth => {
                p.depth_first = true;
                p.explicit_depth = true;
                return p.test_(.{ .always = true });
            },
            .maxdepth, .mindepth => {
                const text = try p.arg(tok);
                const n = std.fmt.parseInt(u64, text, 10) catch
                    return p.bad("Expected a positive decimal integer argument to {s}, but got '{s}'", .{ tok, text });
                if (which == .maxdepth) p.maxdepth = n else p.mindepth = n;
                return p.test_(.{ .always = true });
            },
            .xdev => {
                p.xdev = true;
                return p.test_(.{ .always = true });
            },
            .follow => {
                p.follow = .l;
                return p.test_(.{ .always = true });
            },
            .daystart => {
                p.daystart = true;
                return p.test_(.{ .always = true });
            },
            .ignored => return p.test_(.{ .always = true }),
            .print, .print0 => return p.act(.{ .print = .{ .nul = which == .print0, .sink = null } }),
            .printf => {
                const text = try p.arg(tok);
                const f = find_fmt.compile(p.ctx, text) catch |e| switch (e) {
                    error.BadFormat => {
                        p.status.* = 2;
                        return error.Bad;
                    },
                    error.FormatSyntax => {
                        p.status.* = 1;
                        return error.Bad;
                    },
                    else => |o| return o,
                };
                return p.act(.{ .printf = .{ .fmt = f, .sink = null } });
            },
            .fprint, .fprint0 => {
                const name = try p.arg(tok);
                const s = try p.sink(name);
                return p.act(.{ .print = .{ .nul = which == .fprint0, .sink = s } });
            },
            .fprintf => {
                const name = try p.arg(tok);
                const text = try p.arg(tok);
                const f = find_fmt.compile(p.ctx, text) catch |e| switch (e) {
                    error.BadFormat => {
                        p.status.* = 2;
                        return error.Bad;
                    },
                    error.FormatSyntax => {
                        p.status.* = 1;
                        return error.Bad;
                    },
                    else => |o| return o,
                };
                const s = try p.sink(name);
                return p.act(.{ .printf = .{ .fmt = f, .sink = s } });
            },
            .ls => return p.act(.{ .ls = null }),
            .fls => {
                const name = try p.arg(tok);
                return p.act(.{ .ls = try p.sink(name) });
            },
            .exec, .execdir => return p.execAction(tok, which == .execdir),
            .ok => return p.usage("{s} is not implemented: it asks on the terminal", .{tok}),
            .prune => {
                p.has_prune = true;
                return p.mk(.{ .action = .prune });
            },
            .quit => return p.mk(.{ .action = .quit }),
            .delete => {
                p.has_delete = true;
                p.depth_first = true;
                return p.act(.delete);
            },
        }
    }

    fn execAction(p: *Parser, tok: []const u8, dir: bool) ParseError!*Node {
        var argv: std.ArrayList([]const u8) = .empty;
        var plus = false;
        while (true) {
            const a = p.peek() orelse return p.usage("missing argument to `{s}'", .{tok});
            p.i += 1;
            if (std.mem.eql(u8, a, ";")) break;
            if (std.mem.eql(u8, a, "+") and argv.items.len > 0) {
                const last = argv.items[argv.items.len - 1];
                if (std.mem.eql(u8, last, "{}")) {
                    _ = argv.pop();
                    plus = true;
                    break;
                }
                if (std.mem.indexOf(u8, last, "{}") != null)
                    return p.bad("In '{s} ... {{}} +' the '{{}}' must appear by itself, but you specified '{s}'", .{ tok, last });
            }
            try argv.append(p.ctx.arena, a);
        }
        if (argv.items.len == 0) return p.usage("missing argument to `{s}'", .{tok});
        if (plus) for (argv.items) |a| if (std.mem.indexOf(u8, a, "{}") != null)
            return p.bad("Only one instance of {{}} is supported with -exec ... +", .{});
        const e = try p.ctx.arena.create(Exec);
        e.* = .{ .argv = argv.items, .plus = plus, .dir = dir };
        try p.execs.append(p.ctx.arena, e);
        return p.act(.{ .exec = e });
    }

    /// The writer of a named output, made (or truncated) once however
    /// many actions name it.
    fn sink(p: *Parser, name: []const u8) ParseError!*Sink {
        const arena = p.ctx.arena;
        for (p.sink_names.items) |sn| if (std.mem.eql(u8, sn.name, name)) return sn.sink;
        const s = try arena.create(Sink);
        if (std.mem.eql(u8, name, "/dev/stdout")) {
            s.* = .{ .w = p.ctx.out };
        } else if (std.mem.eql(u8, name, "/dev/stderr")) {
            s.* = .{ .w = p.ctx.err };
        } else {
            const file = p.ctx.cwd.createFile(p.ctx.io, p.ctx.operand(name), .{}) catch |e|
                return p.bad("{s}: {s}", .{ name, applet.errText(e) });
            const fw = try arena.create(Io.File.Writer);
            const buf = try arena.alloc(u8, 4096);
            fw.* = file.writerStreaming(p.ctx.io, buf);
            s.* = .{ .w = &fw.interface, .file = file, .fw = fw };
            try p.sinks.append(arena, s);
        }
        try p.sink_names.append(arena, .{ .name = name, .sink = s });
        return s;
    }

    fn regexTest(p: *Parser, pattern: []const u8, fold: bool) ParseError!*Node {
        const arena = p.ctx.arena;
        const text = switch (p.rtype) {
            .emacs => try emacsToBre(arena, pattern),
            .minimal => try minimalBre(arena, pattern),
            .egrep => try egrepFix(arena, pattern),
            .basic, .extended => pattern,
        };
        const re = try arena.create(regex.Regex);
        re.* = regex.compile(arena, text, .{ .extended = p.rtype == .extended or p.rtype == .egrep, .icase = fold }) catch |e| switch (e) {
            error.OutOfMemory => return error.OutOfMemory,
            else => |ce| return p.bad("failed to compile regular expression '{s}': {s}", .{ pattern, regex.errorText(ce) }),
        };
        return p.test_(.{ .regex = re });
    }

    fn typeTest(p: *Parser, text: []const u8, x: bool) ParseError!*Node {
        if (text.len == 0) return p.bad("Arguments to -type should contain at least one letter", .{});
        var mask: u8 = 0;
        var parts = std.mem.splitScalar(u8, text, ',');
        while (parts.next()) |part| {
            if (part.len == 0) return p.bad("Last file type in list argument to -type is missing, i.e., list is ending on: ','", .{});
            if (part.len != 1) return p.bad("Must separate multiple arguments to -type using: ','", .{});
            const bit: u8 = switch (part[0]) {
                'f' => kindBit(.file),
                'd' => kindBit(.directory),
                'l' => kindBit(.sym_link),
                'b' => kindBit(.block_device),
                'c' => kindBit(.character_device),
                'p' => kindBit(.named_pipe),
                's' => kindBit(.unix_domain_socket),
                else => return p.bad("Unknown argument to -type: {c}", .{part[0]}),
            };
            if (mask & bit != 0) return p.bad("Duplicate file type '{c}' in the argument list to -type.", .{part[0]});
            mask |= bit;
        }
        return p.test_(.{ .kind = .{ .mask = mask, .x = x } });
    }

    fn sizeTest(p: *Parser, text: []const u8) ParseError!*Node {
        if (text.len == 0) return p.bad("invalid null argument to -size", .{});
        var t = text;
        var cmp: Cmp = .eq;
        if (t[0] == '+') {
            cmp = .gt;
            t = t[1..];
        } else if (t[0] == '-') {
            cmp = .lt;
            t = t[1..];
        }
        var digits: usize = 0;
        while (digits < t.len and std.ascii.isDigit(t[digits])) digits += 1;
        if (digits == 0) return p.bad("Invalid argument `{s}' to -size", .{text});
        const n = std.fmt.parseInt(u64, t[0..digits], 10) catch return p.bad("Invalid argument `{s}' to -size", .{text});
        var unit: u64 = 512;
        if (digits < t.len) {
            if (t.len - digits != 1) return p.bad("Invalid argument `{s}' to -size", .{text});
            unit = switch (t[digits]) {
                'b' => 512,
                'c' => 1,
                'w' => 2,
                'k' => 1024,
                'M' => 1 << 20,
                'G' => 1 << 30,
                else => return p.bad("invalid -size type `{c}'", .{t[digits]}),
            };
        }
        return p.test_(.{ .size = .{ .c = .{ .cmp = cmp, .n = n }, .unit = unit } });
    }

    fn permTest(p: *Parser, text: []const u8) ParseError!*Node {
        var t = text;
        var how: @FieldType(@FieldType(Test, "perm"), "how") = .exact;
        if (t.len > 0 and t[0] == '-') {
            how = .all;
            t = t[1..];
        } else if (t.len > 0 and t[0] == '/') {
            how = .any;
            t = t[1..];
        }
        const spec = fsmode.parse(p.ctx.arena, t) catch |e| switch (e) {
            error.OutOfMemory => return error.OutOfMemory,
            error.InvalidMode => return p.bad("invalid mode '{s}'", .{text}),
        };
        const bits = fsmode.apply(spec, 0, false, 0) & 0o7777;
        if (how == .any and bits == 0)
            p.ctx.warn("warning: you have specified a mode pattern {s} (which is equivalent to /000). The meaning of -perm /000 has now been changed to be consistent with -perm -000; that is, while it used to match no files, it now matches all files.", .{text});
        return p.test_(.{ .perm = .{ .how = how, .bits = bits } });
    }

    fn timeRef(p: *Parser, y: u8, text: []const u8) ParseError!fsx.Ts {
        if (y == 't') {
            const per_s: i96 = 1_000_000_000;
            // date -d's reader (words, `2 days ago`, `1 Jan 2020`, zones; local
            // time by TZ), the one GNU find uses
            const zone = tzinfo.load(p.ctx.arena, p.ctx.io, p.ctx.cwd, p.ctx.env.get("TZ"));
            const now: date.Instant = .{ .secs = @intCast(@divFloor(p.now_ns, per_s)), .nsec = @intCast(@mod(p.now_ns, per_s)) };
            const t = date.parseDate(text, zone, now) orelse
                return p.bad("I cannot figure out how to interpret '{s}' as a date or time", .{text});
            return .{ .sec = t.secs, .nsec = t.nsec };
        }
        const info = fsx.stat(p.ctx.io, p.ctx.arena, p.ctx.cwd, p.ctx.exe(text), p.follow == .l) catch |e|
            return p.bad("'{s}': {s}", .{ text, applet.errText(e) });
        return switch (y) {
            'a' => info.atime,
            'c' => info.ctime,
            else => info.mtime,
        };
    }

    fn newerFile(p: *Parser, x: Which, y: Which, text: []const u8) ParseError!*Node {
        const ref = try p.timeRef(switch (y) {
            .a => 'a',
            .c => 'c',
            .m => 'm',
        }, text);
        return p.test_(.{ .newer = .{ .which = x, .ref = ref } });
    }

    fn newerXY(p: *Parser, tok: []const u8) ParseError!*Node {
        const x: Which = switch (tok[6]) {
            'a' => .a,
            'c' => .c,
            'm' => .m,
            'B' => return p.usage("{s}: the birth time is not implemented", .{tok}),
            else => return p.usage("unknown predicate `{s}'", .{tok}),
        };
        const y = tok[7];
        if (y == 'B') return p.usage("{s}: the birth time is not implemented", .{tok});
        if (y != 'a' and y != 'c' and y != 'm' and y != 't') return p.usage("unknown predicate `{s}'", .{tok});
        const text = try p.arg(tok);
        const ref = try p.timeRef(y, text);
        return p.test_(.{ .newer = .{ .which = x, .ref = ref } });
    }
};

/// A number with an optional sign: `+n` is greater, `-n` less.
pub fn parseCount(text: []const u8) ?Count {
    var t = text;
    var cmp: Cmp = .eq;
    if (t.len > 0 and t[0] == '+') {
        cmp = .gt;
        t = t[1..];
    } else if (t.len > 0 and t[0] == '-') {
        cmp = .lt;
        t = t[1..];
    }
    if (t.len == 0) return null;
    for (t) |c| if (!std.ascii.isDigit(c)) return null;
    const n = std.fmt.parseInt(u64, t, 10) catch return null;
    return .{ .cmp = cmp, .n = n };
}

/// `n`, `+n` or `-n` where n is a number as C's strtod reads it (white
/// space first, a sign, decimal digits with a fraction and an exponent, a
/// hexadecimal float, `inf` and `infinity`); `nan`, text left over and a
/// value too large for a double are errors. Only the first byte is the
/// comparison's sign, so `--1` is "less than -1" and `+-1` "more than -1".
pub fn parseReal(text: []const u8) ?struct { cmp: Cmp, x: f64 } {
    var t = text;
    var cmp: Cmp = .eq;
    if (t.len > 0 and t[0] == '+') {
        cmp = .gt;
        t = t[1..];
    } else if (t.len > 0 and t[0] == '-') {
        cmp = .lt;
        t = t[1..];
    }
    t = std.mem.trimStart(u8, t, " \t\n\x0b\x0c\r");
    var body = t;
    if (body.len > 0 and (body[0] == '+' or body[0] == '-')) body = body[1..];
    if (body.len == 0) return null;
    var finite = true;
    if (std.ascii.eqlIgnoreCase(body, "inf") or std.ascii.eqlIgnoreCase(body, "infinity")) {
        finite = false;
    } else if (std.ascii.eqlIgnoreCase(body, "nan")) {
        return null;
    } else {
        // the grammar, checked here: parseFloat is more generous (underscores)
        var i: usize = 0;
        var digits: usize = 0;
        const hex = body.len > 2 and body[0] == '0' and (body[1] == 'x' or body[1] == 'X');
        if (hex) i = 2;
        const isDigit = struct {
            fn f(c: u8, h: bool) bool {
                return if (h) std.ascii.isHex(c) else std.ascii.isDigit(c);
            }
        }.f;
        while (i < body.len and isDigit(body[i], hex)) : (i += 1) digits += 1;
        if (i < body.len and body[i] == '.') {
            i += 1;
            while (i < body.len and isDigit(body[i], hex)) : (i += 1) digits += 1;
        }
        if (digits == 0) return null;
        if (i < body.len and ((!hex and (body[i] == 'e' or body[i] == 'E')) or (hex and (body[i] == 'p' or body[i] == 'P')))) {
            i += 1;
            if (i < body.len and (body[i] == '+' or body[i] == '-')) i += 1;
            const from = i;
            while (i < body.len and std.ascii.isDigit(body[i])) i += 1;
            if (i == from) return null;
        }
        if (i != body.len) return null;
    }
    const x = std.fmt.parseFloat(f64, t) catch return null;
    if (finite and std.math.isInf(x)) return null;
    return .{ .cmp = cmp, .x = x };
}

/// The number of a user or group: digits, or a name in /etc/passwd or
/// /etc/group (read through the context's directory; nothing on Windows).
pub fn lookupId(ctx: *applet.Ctx, file: []const u8, name: []const u8) ?u32 {
    if (name.len == 0) return null;
    if (std.fmt.parseInt(u32, name, 10)) |n| return n else |_| {}
    const data = ctx.cwd.readFileAlloc(ctx.io, file, ctx.arena, .limited(16 << 20)) catch "";
    if (fileId(data, name)) |n| return n;
    return if (std.mem.eql(u8, file, "/etc/passwd")) fsmode.osUserId(ctx.arena, name) else fsmode.osGroupId(ctx.arena, name);
}

fn fileId(data: []const u8, name: []const u8) ?u32 {
    var lines = std.mem.splitScalar(u8, data, '\n');
    while (lines.next()) |line| {
        var f = std.mem.splitScalar(u8, line, ':');
        const n = f.next() orelse continue;
        _ = f.next() orelse continue;
        const num = f.next() orelse continue;
        if (n.len == 0 or n[0] == '#') continue;
        if (std.mem.eql(u8, n, name)) return std.fmt.parseInt(u32, num, 10) catch continue;
    }
    return null;
}

/// An Emacs-syntax regular expression as a GNU BRE (see the header).
pub fn emacsToBre(arena: Allocator, pat: []const u8) Allocator.Error![]const u8 {
    var out: std.ArrayList(u8) = .empty;
    var start = true;
    var i: usize = 0;
    while (i < pat.len) {
        const c = pat[i];
        switch (c) {
            '\\' => {
                if (i + 1 >= pat.len) {
                    try out.append(arena, '\\');
                    i += 1;
                    continue;
                }
                const d = pat[i + 1];
                i += 2;
                switch (d) {
                    '+', '?' => {
                        try out.append(arena, d);
                        start = false;
                    },
                    '(', '|' => {
                        try out.appendSlice(arena, &.{ '\\', d });
                        start = true;
                    },
                    '{', '}' => {
                        // Emacs has no intervals: the braces are characters
                        try out.append(arena, d);
                        start = false;
                    },
                    else => {
                        try out.appendSlice(arena, &.{ '\\', d });
                        start = false;
                    },
                }
            },
            '+', '?' => {
                if (start) {
                    try out.append(arena, c);
                } else try out.appendSlice(arena, &.{ '\\', c });
                start = false;
                i += 1;
            },
            '[' => {
                // Emacs's brackets have no classes: `[[:digit:]]` is the set
                // `[:digit` and then a `]`. The BRE reader would see a class, so
                // a `[` that would start one goes to the end of the set.
                var j = i + 1;
                if (j < pat.len and pat[j] == '^') j += 1;
                const members = j;
                if (j < pat.len and pat[j] == ']') j += 1;
                while (j < pat.len and pat[j] != ']') j += 1;
                if (j >= pat.len) {
                    try out.appendSlice(arena, pat[i..]);
                    i = pat.len;
                } else {
                    try out.appendSlice(arena, pat[i..members]);
                    var moved = false;
                    for (pat[members..j], 0..) |m, k| {
                        const at = members + k;
                        if (m == '[' and at + 1 < j and (pat[at + 1] == ':' or pat[at + 1] == '.' or pat[at + 1] == '=')) {
                            moved = true;
                        } else try out.append(arena, m);
                    }
                    if (moved) try out.append(arena, '[');
                    try out.append(arena, ']');
                    i = j + 1;
                }
                start = false;
            },
            '*' => {
                // a `*` that starts the expression is a character: the BRE reader knows
                try out.append(arena, '*');
                i += 1;
                start = false;
            },
            else => {
                try out.append(arena, c);
                i += 1;
                start = false;
            },
        }
    }
    return out.items;
}

/// Where a bracket expression that starts at `i` (a `[`) ends: the index
/// after its `]`, or the end of the pattern when it is not closed.
fn bracketEnd(pat: []const u8, i: usize) usize {
    var j = i + 1;
    if (j < pat.len and pat[j] == '^') j += 1;
    if (j < pat.len and pat[j] == ']') j += 1;
    while (j < pat.len and pat[j] != ']') {
        if (pat[j] == '[' and j + 1 < pat.len and (pat[j + 1] == ':' or pat[j + 1] == '.' or pat[j + 1] == '=')) {
            const close = pat[j + 1];
            j += 2;
            while (j + 1 < pat.len and !(pat[j] == close and pat[j + 1] == ']')) j += 1;
            j += 2;
        } else j += 1;
    }
    return @min(j + 1, pat.len);
}

/// A POSIX minimal BRE: GNU's `\+`, `\?` and `\|` are plain characters.
pub fn minimalBre(arena: Allocator, pat: []const u8) Allocator.Error![]const u8 {
    var out: std.ArrayList(u8) = .empty;
    var i: usize = 0;
    while (i < pat.len) {
        const c = pat[i];
        if (c == '[') {
            const end = bracketEnd(pat, i);
            try out.appendSlice(arena, pat[i..end]);
            i = end;
        } else if (c == '\\' and i + 1 < pat.len) {
            const d = pat[i + 1];
            if (d == '+' or d == '?' or d == '|') {
                try out.append(arena, d);
            } else try out.appendSlice(arena, pat[i .. i + 2]);
            i += 2;
        } else {
            try out.append(arena, c);
            i += 1;
        }
    }
    return out.items;
}

/// An egrep-style ERE: a `*`, `+` or `?` with nothing before it is left out.
pub fn egrepFix(arena: Allocator, pat: []const u8) Allocator.Error![]const u8 {
    var out: std.ArrayList(u8) = .empty;
    var start = true;
    var i: usize = 0;
    while (i < pat.len) {
        const c = pat[i];
        if (c == '[') {
            const end = bracketEnd(pat, i);
            try out.appendSlice(arena, pat[i..end]);
            i = end;
            start = false;
        } else if (c == '\\' and i + 1 < pat.len) {
            try out.appendSlice(arena, pat[i .. i + 2]);
            i += 2;
            start = false;
        } else if ((c == '*' or c == '+' or c == '?') and start) {
            // nothing to repeat: GNU's egrep syntax leaves it out
            i += 1;
        } else {
            try out.append(arena, c);
            i += 1;
            start = c == '(' or c == '|';
        }
    }
    return out.items;
}

fn isLevel(a: []const u8) bool {
    if (!std.mem.startsWith(u8, a, "-O") or a.len < 3) return false;
    for (a[2..]) |c| if (!std.ascii.isDigit(c)) return false;
    return true;
}

/// Reads the command line. On failure the message has been written and
/// `status` is the exit status to give.
pub fn parse(ctx: *applet.Ctx, args: []const []const u8, now_ns: i96, status: *u8) ParseError!Program {
    var p: Parser = .{ .ctx = ctx, .args = args, .status = status, .now_ns = now_ns };
    // the options before the paths
    while (p.i < args.len) {
        const a = args[p.i];
        if (a.len == 2 and a[0] == '-' and (a[1] == 'H' or a[1] == 'L' or a[1] == 'P')) {
            p.follow = switch (a[1]) {
                'H' => .h,
                'L' => .l,
                else => .p,
            };
        } else if (isLevel(a)) {
            // -O0 to -O3: the optimiser's level, nothing to do here
        } else if (std.mem.startsWith(u8, a, "-D")) {
            return p.usage("the -D option is not implemented", .{});
        } else break;
        p.i += 1;
    }
    if (p.i < args.len and std.mem.eql(u8, args[p.i], "--")) p.i += 1;
    var paths: std.ArrayList([]const u8) = .empty;
    while (p.i < args.len) {
        const a = args[p.i];
        if ((a.len > 0 and a[0] == '-') or std.mem.eql(u8, a, "(") or std.mem.eql(u8, a, ")") or std.mem.eql(u8, a, "!") or std.mem.eql(u8, a, ",")) break;
        try paths.append(ctx.arena, a);
        p.i += 1;
    }
    if (paths.items.len == 0) try paths.append(ctx.arena, ".");
    const print = try p.mk(.{ .action = .{ .print = .{ .nul = false, .sink = null } } });
    var root: *Node = undefined;
    if (p.i >= args.len) {
        root = print;
    } else {
        root = try p.expr();
        if (p.i < args.len) {
            if (std.mem.eql(u8, args[p.i], ")")) return p.bad("invalid expression; you have too many ')'", .{});
            return p.bad("invalid expression", .{});
        }
        if (!p.has_action) root = try p.mk(.{ .and_ = .{ root, print } });
    }
    if (p.has_delete and p.has_prune and !p.explicit_depth)
        return p.bad("The -delete action automatically turns on -depth, but -prune does nothing when -depth is in effect.  If you want to carry on anyway, just explicitly use the -depth option.", .{});
    return .{
        .root = root,
        .paths = paths.items,
        .follow = p.follow,
        .depth_first = p.depth_first,
        .maxdepth = p.maxdepth,
        .mindepth = p.mindepth,
        .xdev = p.xdev,
        .daystart = p.daystart,
        .execs = p.execs.items,
        .sinks = p.sinks.items,
        .now_ns = now_ns,
    };
}

// ---------------------------------------------------------------------
// tests

const testing = std.testing;

fn parseText(arena: Allocator, line: []const u8, status: *u8, err: *Io.Writer.Allocating) !?Program {
    const casetest = @import("casetest.zig");
    const words = try casetest.words(arena, line);
    var env: std.process.Environ.Map = .init(arena);
    var in: Io.Reader = .fixed("");
    var out: Io.Writer.Allocating = .init(arena);
    const ctx = try arena.create(applet.Ctx);
    ctx.* = .{ .io = testing.io, .arena = arena, .env = &env, .name = "find", .in = &in, .out = &out.writer, .err = &err.writer, .cwd = Io.Dir.cwd() };
    status.* = 0;
    return parse(ctx, words, 0, status) catch |e| switch (e) {
        error.Bad => return null,
        else => return e,
    };
}

test "emacs syntax becomes a BRE" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const a = arena_state.allocator();
    try testing.expectEqualStrings("a\\+b\\?", try emacsToBre(a, "a+b?"));
    try testing.expectEqualStrings("a+b?", try emacsToBre(a, "a\\+b\\?"));
    try testing.expectEqualStrings("+a", try emacsToBre(a, "+a"));
    try testing.expectEqualStrings("\\(a\\|b\\)\\+", try emacsToBre(a, "\\(a\\|b\\)+"));
    try testing.expectEqualStrings("[+?]\\+", try emacsToBre(a, "[+?]+"));
    // no classes in Emacs brackets: the `[` that would start one moves to the end
    try testing.expectEqualStrings("[:alpha:[]\\+]x", try emacsToBre(a, "[[:alpha:]+]x"));
    try testing.expectEqualStrings("[^:d:[]]", try emacsToBre(a, "[^[:d:]]"));
    try testing.expectEqualStrings("[]a]", try emacsToBre(a, "[]a]"));
    try testing.expectEqualStrings("[a-c]", try emacsToBre(a, "[a-c]"));
    try testing.expectEqualStrings("a{2}", try emacsToBre(a, "a{2}"));
    try testing.expectEqualStrings("a{2}", try emacsToBre(a, "a\\{2\\}"));
    try testing.expectEqualStrings("a+b?|c", try minimalBre(a, "a\\+b\\?\\|c"));
    try testing.expectEqualStrings("[\\+]x", try minimalBre(a, "[\\+]x"));
    try testing.expectEqualStrings("a(b|c)d*", try egrepFix(a, "*a(+b|?c)d*"));
    try testing.expectEqualStrings("a*[*]\\+", try egrepFix(a, "a*[*]\\+"));
}

test "options, paths, expression shapes" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const a = arena_state.allocator();
    var err: Io.Writer.Allocating = .init(a);
    var st: u8 = 0;
    const p1 = (try parseText(a, "-L x y -name a -o -name b", &st, &err)).?;
    try testing.expectEqual(Follow.l, p1.follow);
    try testing.expectEqual(@as(usize, 2), p1.paths.len);
    // no action: ( EXPR ) -print
    try testing.expect(p1.root.* == .and_);
    const p2 = (try parseText(a, "-P -H", &st, &err)).?;
    try testing.expectEqual(Follow.h, p2.follow);
    try testing.expectEqualStrings(".", p2.paths[0]);
    try testing.expect(p2.root.* == .action);
    const p3 = (try parseText(a, ". -depth -maxdepth 2 -mindepth 1 -xdev -print", &st, &err)).?;
    try testing.expect(p3.depth_first and p3.xdev);
    try testing.expectEqual(@as(?u64, 2), p3.maxdepth);
    try testing.expectEqual(@as(u64, 1), p3.mindepth);
    // an action of its own: no -print added
    const p4 = (try parseText(a, ". -name x -print0", &st, &err)).?;
    try testing.expect(p4.root.* == .and_);
    try testing.expect(p4.root.and_[1].* == .action);
    try testing.expect(p4.root.and_[0].* == .t);
    // -prune alone does not stop the -print
    const p5 = (try parseText(a, ". -prune", &st, &err)).?;
    try testing.expect(p5.root.and_[1].action == .print);
    // delete turns -depth on
    const p6 = (try parseText(a, ". -delete", &st, &err)).?;
    try testing.expect(p6.depth_first);
    // precedence: a -o b , c  is ((a -o b) , c); ! binds tightest
    const p7 = (try parseText(a, ". -true -o -false , -true -a ! -false -print", &st, &err)).?;
    try testing.expect(p7.root.* == .comma);
    try testing.expect(p7.root.comma[0].* == .or_);
    try testing.expect(p7.root.comma[1].* == .and_);
}

test "errors and their statuses" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const a = arena_state.allocator();
    var st: u8 = 0;
    const cases = [_]struct { line: []const u8, status: u8 }{
        .{ .line = ". -foo", .status = 2 },
        .{ .line = ". -name", .status = 2 },
        .{ .line = ". -ok echo {} ;", .status = 2 },
        .{ .line = ". -exec echo {}", .status = 2 },
        .{ .line = ". ( -name x", .status = 1 },
        .{ .line = ". ( )", .status = 1 },
        .{ .line = ". -name x -o", .status = 1 },
        .{ .line = ". !", .status = 1 },
        .{ .line = ". -true )", .status = 1 },
        .{ .line = ". -true , ", .status = 1 },
        .{ .line = ". -type x", .status = 1 },
        .{ .line = ". -type f,f", .status = 1 },
        .{ .line = ". -type ,", .status = 1 },
        .{ .line = ". -size 1x", .status = 1 },
        .{ .line = ". -size +", .status = 1 },
        .{ .line = ". -perm abc", .status = 1 },
        .{ .line = ". -mtime x", .status = 1 },
        .{ .line = ". -maxdepth -1", .status = 1 },
        .{ .line = ". -regextype foo", .status = 1 },
        .{ .line = ". -regextype awk", .status = 2 },
        .{ .line = ". -regex [", .status = 1 },
        .{ .line = ". -user nonexistentuserxx", .status = 1 },
        .{ .line = ". -newer nonexistent-file", .status = 1 },
        .{ .line = ". -printf %F", .status = 2 },
        .{ .line = ". -prune -delete", .status = 1 },
        .{ .line = ". -name a b", .status = 1 },
        .{ .line = "-D tree .", .status = 2 },
        .{ .line = ". -newerBm x", .status = 2 },
        .{ .line = ". -exec echo a{} +", .status = 1 },
        .{ .line = ". -exec echo {} {} +", .status = 1 },
    };
    for (cases) |c| {
        var err: Io.Writer.Allocating = .init(a);
        const r = try parseText(a, c.line, &st, &err);
        if (r != null or st != c.status or err.written().len == 0) {
            std.debug.print("{s}: got status {d}, message '{s}'\n", .{ c.line, st, err.written() });
            return error.TestUnexpectedResult;
        }
    }
    // the same with -depth given: -prune and -delete may meet
    var err: Io.Writer.Allocating = .init(a);
    try testing.expect((try parseText(a, ". -depth -prune -delete", &st, &err)) != null);
}

test "counts and sizes" {
    // the real numbers of -mtime and the others
    try testing.expectEqual(@as(f64, 1.5), parseReal("1.5").?.x);
    try testing.expectEqual(Cmp.gt, parseReal("+0.5").?.cmp);
    try testing.expectEqual(@as(f64, 2), parseReal("-0x1p1").?.x);
    try testing.expectEqual(Cmp.lt, parseReal("-0x1p1").?.cmp);
    try testing.expectEqual(Cmp.eq, parseReal(" 1").?.cmp);
    try testing.expectEqual(@as(f64, -1), parseReal("--1").?.x);
    try testing.expectEqual(Cmp.gt, parseReal("+-1").?.cmp);
    try testing.expectEqual(@as(f64, 0.5), parseReal(".5").?.x);
    try testing.expectEqual(@as(f64, 1), parseReal("1.").?.x);
    try testing.expectEqual(@as(f64, 100), parseReal("1e2").?.x);
    try testing.expect(std.math.isInf(parseReal("inf").?.x));
    try testing.expect(parseReal("1e-400").?.x == 0);
    for ([_][]const u8{ "", "+", "-", "1e", ".", "+.", "nan", "1e400", "1 ", "1 2", "0x", "1_0", "1,5", "1d", "1.5.5" }) |bad|
        try testing.expect(parseReal(bad) == null);
    try testing.expectEqual(Count{ .cmp = .gt, .n = 5 }, parseCount("+5").?);
    try testing.expectEqual(Count{ .cmp = .lt, .n = 0 }, parseCount("-0").?);
    try testing.expectEqual(Count{ .cmp = .eq, .n = 12 }, parseCount("12").?);
    try testing.expect(parseCount("") == null);
    try testing.expect(parseCount("+") == null);
    try testing.expect(parseCount("1.5") == null);
    try testing.expect(parseCount("x") == null);
}
