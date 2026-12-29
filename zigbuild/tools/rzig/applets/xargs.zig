//! xargs: build command lines from the items of standard input and run
//! them (POSIX.1-2024 xargs, with GNU xargs's extensions).
//!
//!     xargs [OPTION]... [COMMAND [INITIAL-ARGS]...]
//!
//! The command is `echo` by default. The items are separated by blanks
//! (space, tab) and newlines; a backslash makes the next byte ordinary,
//! single and double quotes keep blanks and the other quote in one item
//! (a quote does not span lines; an unmatched one is a message, status 1,
//! after the command has run with the items read so far). Inside quotes a
//! backslash is an ordinary byte. -0 (--null) separates items by NUL and
//! -d DELIM (--delimiter) by that byte (a character, or \a \b \f \n \r
//! \t \v \\ \0 \NNN \xHH): then no byte is special and an item may be
//! empty. Without -0 and -d an item is cut at its first NUL byte (an
//! argument cannot hold one), with a warning, as GNU xargs does. A command
//! is run once with no items when there are none (not with -r,
//! --no-run-if-empty, nor with -I), as GNU xargs does. The whole input is
//! read before the first command runs (xargs does not stream).
//!
//! The options: -n N (--max-args) at most N items per command; -L N
//! (--max-lines, and -l[N]) at most N non-blank lines per command, a line
//! that ends in a blank goes on in the next one; -I STR (-i[STR],
//! --replace[=STR], default {}) one input line per command, the line
//! (blanks inside kept, leading blanks and quotes taken out) put in every
//! argument that holds STR, no items appended; -s N (--max-chars) the
//! size of a command line, counted as GNU does: the lengths of the words
//! plus one each; -E STR (-e[STR], --eof[=STR]) stop at the item STR;
//! -x (--exit) an error when a command line of the given -n, -L or -I
//! size does not fit (-L and -I mean it); -r; -t (--verbose) the command
//! line goes to stderr before it runs; -a FILE (--arg-file) read FILE
//! instead of stdin (`-` is stdin); -P N (--max-procs) is accepted and
//! the commands run one after the other. -n, -L and -I exclude each
//! other: the last one wins, with a warning. The limit of a command line is
//! 128 KiB (32000 bytes on Windows) when -s does not say; a larger -s is cut
//! to it, with a warning. Not here, status 2: -p, -o, --show-limits,
//! --process-slot-var, --help, --version.
//!
//! The commands run through exec.runCommand: an applet inside this
//! process, with no input (GNU gives /dev/null; a program from PATH gets
//! the real stdin), or a program from PATH. The status: 0; 123 when a
//! command exited with a status of 1 to 125 (or 126 or 127 from an applet);
//! 124 when one exited 255 (xargs stops); 125 when a program was killed
//! by a signal (exec.runCommand reports it as 129 to 192 and so cannot be
//! told from a program that exits so: such an exit is read as the signal;
//! xargs stops); 126 and 127 when a program could not be run (as above,
//! exited 126 or 127: xargs stops); 1 for a bad option value, an
//! unmatched quote, a command line too long or an input file that cannot
//! be opened.
const std = @import("std");
const builtin = @import("builtin");
const Io = std.Io;
const applet = @import("applet.zig");
const exec = @import("exec.zig");

const cmd_limit: usize = if (builtin.os.tag == .windows) 32000 else 128 * 1024;

const Kind = enum { none, req, opt };

const Spec = struct { short: u8, long: []const u8 = "", kind: Kind };

const specs = [_]Spec{
    .{ .short = '0', .long = "null", .kind = .none },
    .{ .short = 'r', .long = "no-run-if-empty", .kind = .none },
    .{ .short = 't', .long = "verbose", .kind = .none },
    .{ .short = 'x', .long = "exit", .kind = .none },
    .{ .short = 'p', .long = "interactive", .kind = .none },
    .{ .short = 'o', .long = "open-tty", .kind = .none },
    .{ .short = 'n', .long = "max-args", .kind = .req },
    .{ .short = 'L', .kind = .req },
    .{ .short = 'l', .long = "max-lines", .kind = .opt },
    .{ .short = 'I', .kind = .req },
    .{ .short = 'i', .long = "replace", .kind = .opt },
    .{ .short = 'E', .kind = .req },
    .{ .short = 'e', .long = "eof", .kind = .opt },
    .{ .short = 's', .long = "max-chars", .kind = .req },
    .{ .short = 'a', .long = "arg-file", .kind = .req },
    .{ .short = 'd', .long = "delimiter", .kind = .req },
    .{ .short = 'P', .long = "max-procs", .kind = .req },
    // known and not done
    .{ .short = 1, .long = "show-limits", .kind = .none },
    .{ .short = 2, .long = "help", .kind = .none },
    .{ .short = 3, .long = "version", .kind = .none },
    .{ .short = 4, .long = "process-slot-var", .kind = .req },
};

const Parsed = struct { ch: u8, arg: ?[]const u8 = null };

const ParseOutcome = union(enum) { ok: struct { opts: []const Parsed, rest: []const []const u8 }, status: u8 };

fn parseArgs(ctx: *applet.Ctx, args: []const []const u8) !ParseOutcome {
    var out: std.ArrayList(Parsed) = .empty;
    var i: usize = 0;
    while (i < args.len) {
        const a = args[i];
        if (std.mem.eql(u8, a, "--")) {
            i += 1;
            break;
        }
        if (std.mem.startsWith(u8, a, "--")) {
            const body = a[2..];
            const eq = std.mem.indexOfScalar(u8, body, '=');
            const name = body[0 .. eq orelse body.len];
            var found: ?Spec = null;
            var several = false;
            for (specs) |s| {
                if (s.long.len == 0) continue;
                if (std.mem.eql(u8, s.long, name)) {
                    found = s;
                    several = false;
                    break;
                }
                if (std.mem.startsWith(u8, s.long, name)) {
                    if (found != null) several = true else found = s;
                }
            }
            const s = found orelse return .{ .status = ctx.usage("unknown option --{s}", .{name}) };
            if (several) return .{ .status = ctx.usage("option --{s} is ambiguous", .{name}) };
            i += 1;
            switch (s.kind) {
                .none => {
                    if (eq != null) return .{ .status = ctx.usage("option --{s} takes no argument", .{s.long}) };
                    try out.append(ctx.arena, .{ .ch = s.short });
                },
                .opt => try out.append(ctx.arena, .{ .ch = s.short, .arg = if (eq) |e| body[e + 1 ..] else null }),
                .req => {
                    if (eq) |e| {
                        try out.append(ctx.arena, .{ .ch = s.short, .arg = body[e + 1 ..] });
                    } else if (i < args.len) {
                        try out.append(ctx.arena, .{ .ch = s.short, .arg = args[i] });
                        i += 1;
                    } else return .{ .status = ctx.usage("option --{s} needs an argument", .{s.long}) };
                },
            }
            continue;
        }
        if (a.len < 2 or a[0] != '-') break;
        var pos: usize = 1;
        i += 1;
        while (pos < a.len) {
            const c = a[pos];
            var spec: ?Spec = null;
            for (specs) |s| if (s.short == c and s.short > 4) {
                spec = s;
                break;
            };
            const s = spec orelse return .{ .status = ctx.usage("unknown option -{c}", .{c}) };
            pos += 1;
            switch (s.kind) {
                .none => try out.append(ctx.arena, .{ .ch = c }),
                .opt => {
                    try out.append(ctx.arena, .{ .ch = c, .arg = if (pos < a.len) a[pos..] else null });
                    pos = a.len;
                },
                .req => {
                    if (pos < a.len) {
                        try out.append(ctx.arena, .{ .ch = c, .arg = a[pos..] });
                    } else if (i < args.len) {
                        try out.append(ctx.arena, .{ .ch = c, .arg = args[i] });
                        i += 1;
                    } else return .{ .status = ctx.usage("option -{c} needs an argument", .{c}) };
                    pos = a.len;
                },
            }
        }
    }
    return .{ .ok = .{ .opts = out.items, .rest = args[i..] } };
}

// ---------------------------------------------------------------------
// the items

const Item = struct { text: []const u8, line_end: bool };

const ReadError = error{ UnmatchedSingle, UnmatchedDouble } || std.mem.Allocator.Error;

const Mode = enum { words, lines, delimited };

const Items = struct {
    data: []const u8,
    pos: usize = 0,
    mode: Mode,
    delim: u8 = 0,
    eof: ?[]const u8 = null,
    done: bool = false,
    /// Set when an item held a NUL byte (it is cut there: an argument
    /// cannot carry one).
    nul_seen: bool = false,

    /// The item without what follows its first NUL byte.
    fn cut(it: *Items, text: []const u8) []const u8 {
        const z = std.mem.indexOfScalar(u8, text, 0) orelse return text;
        it.nul_seen = true;
        return text[0..z];
    }

    fn isBlank(c: u8) bool {
        return c == ' ' or c == '\t';
    }

    /// Takes a quoted part or a backslash escape at `pos` into `buf`.
    fn quoted(it: *Items, arena: std.mem.Allocator, buf: *std.ArrayList(u8)) ReadError!void {
        const d = it.data;
        const c = d[it.pos];
        if (c == '\\') {
            it.pos += 1;
            if (it.pos < d.len) {
                try buf.append(arena, d[it.pos]);
                it.pos += 1;
            }
            return;
        }
        var q = it.pos + 1;
        while (q < d.len and d[q] != c and d[q] != '\n') q += 1;
        if (q >= d.len or d[q] == '\n') return if (c == '\'') error.UnmatchedSingle else error.UnmatchedDouble;
        try buf.appendSlice(arena, d[it.pos + 1 .. q]);
        it.pos = q + 1;
    }

    fn next(it: *Items, arena: std.mem.Allocator) ReadError!?Item {
        if (it.done) return null;
        const d = it.data;
        switch (it.mode) {
            .delimited => {
                if (it.pos >= d.len) return null;
                const end = std.mem.indexOfScalarPos(u8, d, it.pos, it.delim) orelse d.len;
                const text = d[it.pos..end];
                it.pos = if (end < d.len) end + 1 else end;
                return .{ .text = text, .line_end = true };
            },
            .words => {
                while (it.pos < d.len and (isBlank(d[it.pos]) or d[it.pos] == '\n')) it.pos += 1;
                if (it.pos >= d.len) return null;
                var buf: std.ArrayList(u8) = .empty;
                while (it.pos < d.len) {
                    const c = d[it.pos];
                    if (isBlank(c) or c == '\n') break;
                    if (c == '\\' or c == '\'' or c == '"') {
                        try it.quoted(arena, &buf);
                    } else {
                        try buf.append(arena, c);
                        it.pos += 1;
                    }
                }
                var q = it.pos;
                const blank = q < d.len and isBlank(d[q]);
                while (q < d.len and isBlank(d[q])) q += 1;
                const line_end = q >= d.len or (d[q] == '\n' and !blank);
                if (it.eof) |e| if (std.mem.eql(u8, buf.items, e)) {
                    it.done = true;
                    return null;
                };
                return .{ .text = it.cut(buf.items), .line_end = line_end };
            },
            .lines => {
                // a line is an item: blank lines are none, leading blanks go
                while (true) {
                    while (it.pos < d.len and isBlank(d[it.pos])) it.pos += 1;
                    if (it.pos < d.len and d[it.pos] == '\n') {
                        it.pos += 1;
                        continue;
                    }
                    break;
                }
                if (it.pos >= d.len) return null;
                var buf: std.ArrayList(u8) = .empty;
                while (it.pos < d.len and d[it.pos] != '\n') {
                    const c = d[it.pos];
                    if (c == '\\' or c == '\'' or c == '"') {
                        try it.quoted(arena, &buf);
                    } else {
                        try buf.append(arena, c);
                        it.pos += 1;
                    }
                }
                if (it.pos < d.len) it.pos += 1;
                if (it.eof) |e| if (std.mem.eql(u8, buf.items, e)) {
                    it.done = true;
                    return null;
                };
                return .{ .text = it.cut(buf.items), .line_end = true };
            },
        }
    }
};

// ---------------------------------------------------------------------
// running

const Config = struct {
    max_args: ?usize = null,
    max_lines: ?usize = null,
    replace: ?[]const u8 = null,
    eof: ?[]const u8 = null,
    delim: ?u8 = null,
    limit: usize = cmd_limit,
    no_run_empty: bool = false,
    verbose: bool = false,
    exit_flag: bool = false,
    arg_file: ?[]const u8 = null,
};

/// A word as a shell would need it written, for -t.
fn shellWord(w: *Io.Writer, s: []const u8) !void {
    var plain = s.len > 0;
    for (s) |c| if (!(std.ascii.isAlphanumeric(c) or std.mem.indexOfScalar(u8, "_@%+=:,./-", c) != null)) {
        plain = false;
        break;
    };
    if (plain) return w.writeAll(s);
    try w.writeByte('\'');
    for (s) |c| {
        if (c == '\'') try w.writeAll("'\\''") else try w.writeByte(c);
    }
    try w.writeByte('\'');
}

const Runner = struct {
    ctx: *applet.Ctx,
    cfg: Config,
    /// The command and the initial arguments.
    base: []const []const u8,
    child_failed: bool = false,
    /// Set when xargs must stop: the exit status.
    stop: ?u8 = null,

    fn baseSize(r: *const Runner) usize {
        var n: usize = 0;
        for (r.base) |a| n += a.len + 1;
        return n;
    }

    fn runArgv(r: *Runner, argv: []const []const u8) !void {
        const ctx = r.ctx;
        if (r.cfg.verbose) {
            for (argv, 0..) |a, i| {
                if (i > 0) try ctx.err.writeByte(' ');
                try shellWord(ctx.err, a);
            }
            try ctx.err.writeByte('\n');
        }
        var sub = ctx.*;
        var empty: Io.Reader = .fixed("");
        sub.in = &empty;
        const st: u8 = if (argv[0].len == 0) blk: {
            ctx.warn("'': No such file or directory", .{});
            break :blk 127;
        } else try exec.runCommand(&sub, argv, null);
        const is_applet = ctx.find(argv[0]) != null;
        if (!is_applet and (st == 126 or st == 127)) {
            r.stop = st;
        } else if (st == 255) {
            ctx.warn("{s}: exited with status 255; aborting", .{argv[0]});
            r.stop = 124;
        } else if (!is_applet and st > 128 and st <= 192) {
            ctx.warn("{s}: terminated by signal {d}", .{ argv[0], st - 128 });
            r.stop = 125;
        } else if (st != 0) {
            r.child_failed = true;
        }
    }

    fn runItems(r: *Runner, items: []const []const u8) !void {
        const arena = r.ctx.arena;
        const argv = try arena.alloc([]const u8, r.base.len + items.len);
        @memcpy(argv[0..r.base.len], r.base);
        @memcpy(argv[r.base.len..], items);
        try r.runArgv(argv);
    }

    fn runReplaced(r: *Runner, item: []const u8) !bool {
        const ctx = r.ctx;
        const arena = ctx.arena;
        const rs = r.cfg.replace.?;
        const argv = try arena.alloc([]const u8, r.base.len);
        var size: usize = 0;
        for (r.base, 0..) |a, i| {
            // the command's own name is never replaced
            argv[i] = if (i > 0 and rs.len > 0 and std.mem.indexOf(u8, a, rs) != null) try std.mem.replaceOwned(u8, arena, a, rs, item) else a;
            size += argv[i].len + 1;
        }
        if (size > r.cfg.limit) {
            ctx.warn("argument list too long", .{});
            return false;
        }
        try r.runArgv(argv);
        return true;
    }
};

fn parseNumber(ctx: *applet.Ctx, whole: []const u8, opt: []const u8, min: i64) ?usize {
    // strtol skips leading white space
    const text = std.mem.trimStart(u8, whole, " \t\n\x0b\x0c\r");
    const v = std.fmt.parseInt(i64, text, 10) catch |e| blk: {
        // too many digits is a very large number, not a bad one
        if (e == error.Overflow and text.len > 0 and text[0] != '-') break :blk std.math.maxInt(i64);
        ctx.warn("invalid number \"{s}\" for -{s} option", .{ whole, opt });
        return null;
    };
    if (v < min) {
        ctx.warn("value {d} for -{s} option should be >= {d}", .{ v, opt, min });
        return null;
    }
    return @intCast(v);
}

/// The byte a -d argument stands for.
fn parseDelimiter(text: []const u8) ?u8 {
    if (text.len == 1 and text[0] != '\\') return text[0];
    if (text.len < 2 or text[0] != '\\') return null;
    if (text.len == 2) return switch (text[1]) {
        'a' => 7,
        'b' => 8,
        'f' => 12,
        'n' => '\n',
        'r' => '\r',
        't' => '\t',
        'v' => 11,
        '\\' => '\\',
        '0' => 0,
        else => null,
    };
    if (text[1] == 'x') {
        if (text.len > 4) return null;
        return std.fmt.parseInt(u8, text[2..], 16) catch null;
    }
    const v = std.fmt.parseInt(u32, text[1..], 8) catch return null;
    if (text.len > 4 or v > 255) return null;
    return @intCast(v);
}

pub fn run(ctx: *applet.Ctx, args: []const []const u8) anyerror!u8 {
    const parsed = try parseArgs(ctx, args);
    const po = switch (parsed) {
        .status => |s| return s,
        .ok => |o| o,
    };
    var cfg: Config = .{};
    for (po.opts) |o| switch (o.ch) {
        '0' => cfg.delim = 0,
        'r' => cfg.no_run_empty = true,
        't' => cfg.verbose = true,
        'x' => cfg.exit_flag = true,
        'p', 'o' => return ctx.usage("-{c} is not implemented: it needs a terminal", .{o.ch}),
        1, 2, 3, 4 => return ctx.usage("that option is not implemented", .{}),
        'n' => {
            const n = parseNumber(ctx, o.arg.?, "n", 1) orelse return 1;
            // -I already means one item per command: -n 1 is no conflict
            if (cfg.replace != null and n == 1) continue;
            if (cfg.replace != null) {
                ctx.warn("options --replace and --max-args/-n are mutually exclusive, ignoring previous --replace value", .{});
                cfg.replace = null;
            }
            if (cfg.max_lines != null) {
                ctx.warn("options --max-lines and --max-args/-n are mutually exclusive, ignoring previous --max-lines value", .{});
                cfg.max_lines = null;
            }
            cfg.max_args = n;
        },
        'L', 'l' => {
            const n = if (o.arg) |t| (if (t.len == 0) 1 else parseNumber(ctx, t, if (o.ch == 'L') "L" else "l", 1) orelse return 1) else 1;
            if (cfg.max_args != null) {
                ctx.warn("options --max-args and -L are mutually exclusive, ignoring previous --max-args value", .{});
                cfg.max_args = null;
            }
            if (cfg.replace != null) {
                ctx.warn("options --replace and --max-lines are mutually exclusive, ignoring previous --replace value", .{});
                cfg.replace = null;
            }
            cfg.max_lines = n;
        },
        'I', 'i' => {
            const rs: []const u8 = o.arg orelse "{}";
            if (rs.len == 0) {
                ctx.warn("the replacement string must not be empty", .{});
                return 1;
            }
            if (cfg.max_args != null) {
                ctx.warn("options --max-args and --replace/-I/-i are mutually exclusive, ignoring previous --max-args value", .{});
                cfg.max_args = null;
            }
            if (cfg.max_lines != null) {
                ctx.warn("options --max-lines and --replace/-I/-i are mutually exclusive, ignoring previous --max-lines value", .{});
                cfg.max_lines = null;
            }
            cfg.replace = rs;
        },
        'E', 'e' => cfg.eof = if (o.arg) |t| (if (t.len == 0) null else t) else null,
        's' => {
            const n = parseNumber(ctx, o.arg.?, "s", 1) orelse return 1;
            if (n > cmd_limit) {
                ctx.warn("value {d} for -s option should be <= {d}", .{ n, cmd_limit });
                cfg.limit = cmd_limit;
            } else cfg.limit = n;
        },
        'a' => cfg.arg_file = o.arg.?,
        'd' => cfg.delim = parseDelimiter(o.arg.?) orelse {
            ctx.warn("Invalid input delimiter specification {s}: the delimiter must be either a single character or an escape sequence starting with \\.", .{o.arg.?});
            return 1;
        },
        'P' => _ = parseNumber(ctx, o.arg.?, "P", 0) orelse return 1,
        else => unreachable,
    };
    if (cfg.delim != null and cfg.eof != null) {
        ctx.warn("warning: the -E option has no effect if -0 or -d is used.", .{});
        cfg.eof = null;
    }

    const base: []const []const u8 = if (po.rest.len == 0) &.{"echo"} else po.rest;
    var r: Runner = .{ .ctx = ctx, .cfg = cfg, .base = base };

    const data = blk: {
        if (cfg.arg_file) |f| {
            if (!std.mem.eql(u8, f, "-")) {
                break :blk ctx.cwd.readFileAlloc(ctx.io, ctx.operand(f), ctx.arena, .unlimited) catch |e| {
                    ctx.warn("Cannot open input file '{s}': {s}", .{ f, applet.errText(e) });
                    return 1;
                };
            }
        }
        break :blk try ctx.in.allocRemaining(ctx.arena, .unlimited);
    };
    var items: Items = .{
        .data = data,
        .mode = if (cfg.delim != null) .delimited else if (cfg.replace != null) .lines else .words,
        .delim = cfg.delim orelse 0,
        .eof = cfg.eof,
    };

    const arena = ctx.arena;
    var batch: std.ArrayList([]const u8) = .empty;
    var size = r.baseSize();
    var lines: usize = 0;
    var total: usize = 0;
    var failure: u8 = 0;
    // -L and -I mean -x
    const strict = cfg.exit_flag and (cfg.max_args != null or cfg.max_lines != null or cfg.replace != null);
    const implied = cfg.max_lines != null or cfg.replace != null;

    var run_pending = true;
    var nul_warned = false;
    while (r.stop == null) {
        const maybe = items.next(arena) catch |e| {
            ctx.warn("unmatched {s} quote; by default quotes are special to xargs unless you use the -0 option", .{if (e == error.UnmatchedSingle) "single" else "double"});
            failure = 1;
            break;
        };
        const item = maybe orelse break;
        if (items.nul_seen and !nul_warned) {
            nul_warned = true;
            ctx.warn("WARNING: a NUL character occurred in the input.  It cannot be passed through in the argument list.  Did you mean to use the --null option?", .{});
        }
        total += 1;
        if (cfg.replace != null) {
            if (!(try r.runReplaced(item.text))) {
                failure = 1;
                run_pending = false;
                break;
            }
            continue;
        }
        const need = item.text.len + 1;
        if (batch.items.len > 0 and size + need > cfg.limit) {
            if (strict or implied) {
                ctx.warn("argument list too long", .{});
                failure = 1;
                run_pending = false;
                break;
            }
            try r.runItems(batch.items);
            batch = .empty;
            size = r.baseSize();
            lines = 0;
            if (r.stop != null) break;
        }
        if (batch.items.len == 0 and size + need > cfg.limit) {
            ctx.warn("argument line too long", .{});
            failure = 1;
            run_pending = false;
            break;
        }
        try batch.append(arena, item.text);
        size += need;
        var full = false;
        if (cfg.max_args) |n| {
            if (batch.items.len >= n) full = true;
        }
        if (cfg.max_lines) |n| if (item.line_end) {
            lines += 1;
            if (lines >= n) full = true;
        };
        if (full) {
            try r.runItems(batch.items);
            batch = .empty;
            size = r.baseSize();
            lines = 0;
        }
    }
    if (r.stop == null and run_pending and batch.items.len > 0) try r.runItems(batch.items);
    // no input at all: the command runs once, unless told not to
    if (r.stop == null and failure == 0 and total == 0 and !cfg.no_run_empty and cfg.replace == null) try r.runItems(&.{});
    if (r.stop) |s| return s;
    if (failure != 0) return failure;
    return if (r.child_failed) 123 else 0;
}

// ---------------------------------------------------------------------
// tests

const testing = std.testing;
const casetest = @import("casetest.zig");

const test_table = [_]applet.Entry{
    .{ .name = "echo", .run = &@import("echo.zig").run },
    .{ .name = "cat", .run = &@import("cat.zig").run },
    .{ .name = "printf", .run = &@import("printf.zig").run },
    .{ .name = "true", .run = &@import("true.zig").run },
    .{ .name = "false", .run = &@import("true.zig").runFalse },
    .{ .name = "rm", .run = &@import("rm.zig").run },
    .{ .name = "touch", .run = &@import("touch.zig").run },
    .{ .name = "chmod", .run = &@import("chmod.zig").run },
    .{ .name = "pwd", .run = &@import("pwd.zig").run },
    .{ .name = "basename", .run = &@import("basename.zig").run },
    .{ .name = "dirname", .run = &@import("dirname.zig").run },
    .{ .name = "wc", .run = &@import("wc.zig").run },
    .{ .name = "head", .run = &@import("head.zig").run },
    .{ .name = "tail", .run = &@import("tail.zig").run },
    .{ .name = "ls", .run = &@import("ls.zig").run },
    .{ .name = "seq", .run = &@import("seq.zig").run },
    .{ .name = "cp", .run = &@import("cp.zig").run },
    .{ .name = "mv", .run = &@import("mv.zig").run },
    .{ .name = "mkdir", .run = &@import("mkdir.zig").run },
    .{ .name = "rmdir", .run = &@import("rmdir.zig").run },
    .{ .name = "ln", .run = &@import("ln.zig").run },
    .{ .name = "sort", .run = &@import("sort.zig").run },
    .{ .name = "tr", .run = &@import("tr.zig").run },
    .{ .name = "test", .run = &@import("test.zig").run },
    .{ .name = "[", .run = &@import("test.zig").runBracket },
    .{ .name = "stat", .run = &@import("stat.zig").run },
};

fn collect(arena: std.mem.Allocator, mode: Mode, text: []const u8, eof: ?[]const u8) ![]const u8 {
    var it: Items = .{ .data = text, .mode = mode, .eof = eof, .delim = 0 };
    var out: std.ArrayList(u8) = .empty;
    while (try it.next(arena)) |item| {
        try out.append(arena, '[');
        try out.appendSlice(arena, item.text);
        try out.append(arena, if (item.line_end) '|' else ']');
        if (item.line_end) try out.append(arena, ']');
    }
    return out.items;
}

test "items: blanks, quotes, backslashes, line ends" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const a = arena_state.allocator();
    try testing.expectEqualStrings("[a][b|][c|]", try collect(a, .words, "a b\n c\n\n", null));
    try testing.expectEqualStrings("[a b|]", try collect(a, .words, "'a b'", null));
    try testing.expectEqualStrings("[a\\b|]", try collect(a, .words, "\"a\\b\"", null));
    try testing.expectEqualStrings("[e f][g\"h|]", try collect(a, .words, "e\\ f g\\\"h", null));
    try testing.expectEqualStrings("[a\\nb|]", try collect(a, .words, "\"a\\nb\"", null));
    // a trailing blank continues the line
    try testing.expectEqualStrings("[a][b][c|]", try collect(a, .words, "a b \nc", null));
    try testing.expectEqualStrings("[a|][b|]", try collect(a, .words, "a\nb", null));
    // vertical tab, form feed and CR are ordinary
    try testing.expectEqualStrings("[a\x0bb\x0cc\rd|]", try collect(a, .words, "a\x0bb\x0cc\rd", null));
    try testing.expectEqualStrings("[a][b]", try collect(a, .words, "a b STOP c", "STOP"));
    try testing.expectError(error.UnmatchedSingle, collect(a, .words, "'abc\n", null));
    try testing.expectError(error.UnmatchedDouble, collect(a, .words, "a \"b\nc\"", null));
    // lines
    try testing.expectEqualStrings("[a b  |][c|]", try collect(a, .lines, "  a b  \n\n\tc", null));
    try testing.expectEqualStrings("[a b c d e|]", try collect(a, .lines, "'a b' \"c\" d\\ e\n", null));
    try testing.expectEqualStrings("[a|]", try collect(a, .lines, "a\nSTOP\nb", "STOP"));
    // delimited
    var it: Items = .{ .data = "a\x00\x00b", .mode = .delimited, .delim = 0 };
    try testing.expectEqualStrings("a", (try it.next(a)).?.text);
    try testing.expectEqualStrings("", (try it.next(a)).?.text);
    try testing.expectEqualStrings("b", (try it.next(a)).?.text);
    try testing.expect((try it.next(a)) == null);
}

test "delimiter texts" {
    try testing.expectEqual(@as(?u8, ','), parseDelimiter(","));
    try testing.expectEqual(@as(?u8, '\n'), parseDelimiter("\\n"));
    try testing.expectEqual(@as(?u8, 0), parseDelimiter("\\0"));
    try testing.expectEqual(@as(?u8, 0x3b), parseDelimiter("\\x3b"));
    try testing.expectEqual(@as(?u8, 0o73), parseDelimiter("\\073"));
    try testing.expectEqual(@as(?u8, '\\'), parseDelimiter("\\\\"));
    try testing.expectEqual(@as(?u8, null), parseDelimiter(""));
    try testing.expectEqual(@as(?u8, null), parseDelimiter("ab"));
    try testing.expectEqual(@as(?u8, null), parseDelimiter("\\q"));
    try testing.expectEqual(@as(?u8, null), parseDelimiter("\\400"));
}

test "shellWord" {
    var buf: [64]u8 = undefined;
    var w: Io.Writer = .fixed(&buf);
    try shellWord(&w, "a/b-c.d");
    try w.writeByte(' ');
    try shellWord(&w, "a b");
    try w.writeByte(' ');
    try shellWord(&w, "it's");
    try w.writeByte(' ');
    try shellWord(&w, "");
    try testing.expectEqualStrings("a/b-c.d 'a b' 'it'\\''s' ''", w.buffered());
}

fn runX(arena: std.mem.Allocator, input: []const u8, args: []const []const u8) !struct { status: u8, out: []const u8, err: []const u8 } {
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const env = try arena.create(std.process.Environ.Map);
    env.* = .init(arena);
    var in: Io.Reader = .fixed(input);
    const out = try arena.create(Io.Writer.Allocating);
    out.* = .init(arena);
    const err = try arena.create(Io.Writer.Allocating);
    err.* = .init(arena);
    var ctx: applet.Ctx = .{ .io = testing.io, .arena = arena, .env = env, .name = "xargs", .in = &in, .out = &out.writer, .err = &err.writer, .cwd = tmp.dir, .table = &test_table };
    const status = run(&ctx, args) catch |e| blk: {
        err.writer.print("xargs: error {t}\n", .{e}) catch {};
        break :blk 125;
    };
    return .{ .status = status, .out = out.written(), .err = err.written() };
}

test "size limits: the words and a byte each" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const a = arena_state.allocator();
    // "echo aaa bbb" is 4 + 1 + 3 + 1 + 3 + 1 = 13
    var r = try runX(a, "aaa bbb ccc ddd\n", &.{ "-s", "13", "echo" });
    try testing.expectEqualStrings("aaa bbb\nccc ddd\n", r.out);
    r = try runX(a, "aaa bbb ccc ddd\n", &.{ "-s", "12", "echo" });
    try testing.expectEqualStrings("aaa\nbbb\nccc\nddd\n", r.out);
    r = try runX(a, "aaaa\n", &.{ "-s", "9", "echo" });
    try testing.expectEqual(@as(u8, 1), r.status);
    try testing.expectEqualStrings("", r.out);
    // -x with -n: the batch of n must fit
    r = try runX(a, "a b c d\n", &.{ "-x", "-n2", "-s", "7", "echo" });
    try testing.expectEqual(@as(u8, 1), r.status);
    r = try runX(a, "a b c d\n", &.{ "-x", "-n2", "-s", "9", "echo" });
    try testing.expectEqualStrings("a b\nc d\n", r.out);
    // -n alone makes smaller batches when it must
    r = try runX(a, "a b c d\n", &.{ "-n3", "-s", "9", "echo" });
    try testing.expectEqualStrings("a b\nc d\n", r.out);
}

test "exit statuses" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const a = arena_state.allocator();
    var r = try runX(a, "a\nb\n", &.{ "-n1", "cat", "nonexistent" });
    try testing.expectEqual(@as(u8, 123), r.status);
    r = try runX(a, "a\n", &.{"true"});
    try testing.expectEqual(@as(u8, 0), r.status);
    r = try runX(a, "a\n", &.{"no-such-program-rzig-xargs"});
    try testing.expectEqual(@as(u8, 127), r.status);
    // an unmatched quote: the items before it run, status 1
    r = try runX(a, "a b \"c", &.{ "-n5", "echo" });
    try testing.expectEqual(@as(u8, 1), r.status);
    try testing.expectEqualStrings("a b\n", r.out);
    // a bad option value
    r = try runX(a, "", &.{ "-n", "0", "echo" });
    try testing.expectEqual(@as(u8, 1), r.status);
    r = try runX(a, "", &.{ "-z", "echo" });
    try testing.expectEqual(@as(u8, 2), r.status);
    r = try runX(a, "", &.{"-n"});
    try testing.expectEqual(@as(u8, 2), r.status);
}

test "xargs where the reference differs, written by hand" {
    try casetest.runTable(@embedFile("testdata/xargs_hand.cases"), &run, &test_table);
}

fn exit255(ctx: *applet.Ctx, args: []const []const u8) anyerror!u8 {
    _ = ctx;
    _ = args;
    return 255;
}

fn exitWith(ctx: *applet.Ctx, args: []const []const u8) anyerror!u8 {
    _ = ctx;
    return std.fmt.parseInt(u8, args[0], 10) catch 0;
}

test "a command's status: 123 for 1 to 254, 124 and a stop for 255" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const a = arena_state.allocator();
    const table = [_]applet.Entry{
        .{ .name = "exit255", .run = &exit255 },
        .{ .name = "exitwith", .run = &exitWith },
        .{ .name = "echo", .run = &@import("echo.zig").run },
    };
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const cases = [_]struct { args: []const []const u8, input: []const u8, status: u8, out: []const u8 }{
        .{ .args = &.{ "-n1", "exit255" }, .input = "a b", .status = 124, .out = "" },
        .{ .args = &.{ "-n1", "exitwith" }, .input = "3 0", .status = 123, .out = "" },
        // 126, 127 and 130 from an applet are the command's own status
        .{ .args = &.{ "-n1", "exitwith" }, .input = "127 126 130", .status = 123, .out = "" },
        .{ .args = &.{ "-n1", "exitwith" }, .input = "0 0", .status = 0, .out = "" },
    };
    for (cases) |c| {
        const env = try a.create(std.process.Environ.Map);
        env.* = .init(a);
        var in: Io.Reader = .fixed(c.input);
        var out: Io.Writer.Allocating = .init(a);
        var err: Io.Writer.Allocating = .init(a);
        var ctx: applet.Ctx = .{ .io = testing.io, .arena = a, .env = env, .name = "xargs", .in = &in, .out = &out.writer, .err = &err.writer, .cwd = tmp.dir, .table = &table };
        try testing.expectEqual(c.status, try run(&ctx, c.args));
        try testing.expectEqualStrings(c.out, out.written());
    }
}

test "xargs's cases" {
    try casetest.runTable(@embedFile("testdata/xargs.cases"), &run, &test_table);
}
