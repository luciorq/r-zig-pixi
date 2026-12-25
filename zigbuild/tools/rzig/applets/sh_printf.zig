//! bash's `printf`: `printf [-v NAME] FORMAT [ARGUMENT]...`, on top of printf.zig (the
//! applet that does %d %s %b and the rest). What this adds:
//!
//! - `-v NAME` puts the output into the variable (`NAME` may be `a[i]`; an
//!   assignment as `a[i]=value` makes, so an array element, a read-only name and
//!   the `-i` attribute all work) instead of writing it; the variable is set even
//!   when the output is empty.
//! - `%q`: the argument quoted so that the shell reads it back as it was (a
//!   backslash before each special character, `''` for an empty one, `$'...'` when
//!   it has control characters or, outside a UTF-8 locale, bytes above 127), with a
//!   width, `-` and a precision as `%s` has them.
//! - `%(FORMAT)T`: the time of the argument (seconds since the epoch; -1 or none:
//!   now; -2: when the shell started) written by strftime, in the zone TZ names.
//! - An unknown option is a message and status 2.
//!
//! A format that has no `%q` and no `%(` goes to printf.zig as it is. One that has
//! them is cut at its directives: the text between them and every other directive
//! go to printf.zig one at a time with the arguments they use, so what it prints is
//! what printf.zig would have printed, and the passes over the format go on while
//! arguments remain, as printf.zig does. `\c` in such a format stops that piece only.
//!
//! Under the name "sh" dash's printf is the shell's, as it always was; `printf -v`,
//! which dash reports as an illegal option, and a format that has `%q` or `%(`, which
//! it reports as invalid, are bash's.
const std = @import("std");
const Io = std.Io;
const Allocator = std.mem.Allocator;
const applet = @import("applet.zig");
const state = @import("sh_state.zig");
const exec = @import("sh_exec.zig");
const vars = @import("sh_vars.zig");
const printf = @import("printf.zig");
const date = @import("date.zig");
const tzinfo = @import("tzinfo.zig");
const Shell = state.Shell;

/// Whether a format has a directive dash does not know: `%q` or `%(`.
pub fn hasBashDirective(fmt: []const u8) bool {
    var i: usize = 0;
    while (i < fmt.len) : (i += 1) {
        if (fmt[i] != '%') continue;
        i += 1;
        if (i >= fmt.len) break;
        if (fmt[i] == '%') continue;
        // flags, width, precision, length letters
        while (i < fmt.len and std.mem.indexOfScalar(u8, "-+ 0#'*.123456789hlLjzt", fmt[i]) != null) i += 1;
        if (i < fmt.len and (fmt[i] == 'q' or fmt[i] == '(')) return true;
    }
    return false;
}

/// Under "sh": bash's printf is for a format dash would reject.
pub fn wantsBash(sh: *const Shell, args: []const []const u8) bool {
    if (sh.strict) return false;
    if (sh.bash) return true;
    var a = args;
    if (a.len > 0 and std.mem.eql(u8, a[0], "--")) a = a[1..];
    // dash reports an option (`-v`) as illegal: it is bash's then
    if (a.len > 0 and a[0].len >= 2 and a[0][0] == '-' and a[0][1] != '-') return true;
    return a.len > 0 and hasBashDirective(a[0]);
}

fn needsAnsi(c: u8, utf8: bool) bool {
    return c < 0x20 or c == 0x7f or (c >= 0x80 and !utf8);
}

/// The text of `%q` for `s`.
pub fn quoteQ(arena: Allocator, s: []const u8, utf8: bool) Allocator.Error![]const u8 {
    var o: std.ArrayList(u8) = .empty;
    if (s.len == 0) return "''";
    var ansi = false;
    for (s) |c| if (needsAnsi(c, utf8)) {
        ansi = true;
    };
    if (ansi) {
        try o.appendSlice(arena, "$'");
        for (s) |c| switch (c) {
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
        return o.items;
    }
    for (s, 0..) |c, i| {
        const special = std.mem.indexOfScalar(u8, " !\"$&'()*,;<>?[\\]^`{|}", c) != null or (i == 0 and (c == '#' or c == '~'));
        if (special) try o.append(arena, '\\');
        try o.append(arena, c);
    }
    return o.items;
}

fn padTo(w: *Io.Writer, body: []const u8, width: usize, left: bool) Io.Writer.Error!void {
    const fill = if (width > body.len) width - body.len else 0;
    if (!left) try w.splatByteAll(' ', fill);
    try w.writeAll(body);
    if (left) try w.splatByteAll(' ', fill);
}

/// The statuses and state of one run.
const Run = struct {
    sh: *Shell,
    ctx: *applet.Ctx,
    ops: []const []const u8,
    idx: usize = 0,
    status: u8 = 0,

    fn next(r: *Run) ?[]const u8 {
        if (r.idx >= r.ops.len) return null;
        r.idx += 1;
        return r.ops[r.idx - 1];
    }

    /// printf.zig on one piece of the format and the arguments it uses.
    fn piece(r: *Run, fmt: []const u8, nargs: usize) anyerror!void {
        const take = @min(nargs, r.ops.len - r.idx);
        var av: std.ArrayList([]const u8) = .empty;
        try av.append(r.ctx.arena, fmt);
        try av.appendSlice(r.ctx.arena, r.ops[r.idx .. r.idx + take]);
        r.idx += take;
        const st = try printf.run(r.ctx, av.items);
        if (st != 0) r.status = st;
    }

    fn timeZone(r: *Run) tzinfo.Zone {
        return tzinfo.load(r.ctx.arena, r.sh.g.io, r.sh.cwd.dir, r.sh.getVar("TZ"));
    }

    fn timeText(r: *Run, fmt: []const u8, arg: ?[]const u8) anyerror![]const u8 {
        const arena = r.ctx.arena;
        var secs: i64 = undefined;
        var nsec: u32 = 0;
        const now = Io.Clock.real.now(r.sh.g.io).nanoseconds;
        const a = std.mem.trim(u8, arg orelse "-1", " \t");
        const n: i64 = if (a.len == 0) -1 else std.fmt.parseInt(i64, a, 10) catch blk: {
            r.ctx.warn("printf: `{s}': invalid number", .{a});
            r.status = 1;
            break :blk 0;
        };
        if (n == -1) {
            secs = @intCast(@divFloor(now, std.time.ns_per_s));
            nsec = @intCast(@mod(now, std.time.ns_per_s));
        } else if (n == -2) {
            const start = r.sh.g.start_ns;
            // the shell's own start, on the real clock: now less what the monotonic clock says it ran
            const up = Io.Clock.awake.now(r.sh.g.io).nanoseconds - start;
            secs = @intCast(@divFloor(now - up, std.time.ns_per_s));
        } else secs = n;
        const tm = date.breakdown(r.timeZone(), .{ .secs = secs, .nsec = nsec });
        var out: std.ArrayList(u8) = .empty;
        try date.strftime(arena, &out, fmt, tm);
        return out.items;
    }

    /// One pass over the format.
    fn pass(r: *Run, fmt: []const u8) anyerror!void {
        const w = r.ctx.out;
        const utf8 = state.shellUtf8(r.sh);
        var i: usize = 0;
        while (i < fmt.len) {
            // literal text: up to the next directive (a doubled % belongs to it)
            var j = i;
            while (j < fmt.len) {
                if (fmt[j] == '\\' and j + 1 < fmt.len) {
                    j += 2;
                    continue;
                }
                if (fmt[j] == '%') {
                    if (j + 1 < fmt.len and fmt[j + 1] == '%') {
                        j += 2;
                        continue;
                    }
                    break;
                }
                j += 1;
            }
            if (j > i) try r.piece(fmt[i..j], 0);
            if (j >= fmt.len) return;
            // the directive at fmt[j] == '%'
            var k = j + 1;
            var left = false;
            while (k < fmt.len and std.mem.indexOfScalar(u8, "-+ 0#'", fmt[k]) != null) : (k += 1) {
                if (fmt[k] == '-') left = true;
            }
            var width: usize = 0;
            var star_width: ?i64 = null;
            if (k < fmt.len and fmt[k] == '*') {
                k += 1;
                const a = r.next() orelse "0";
                star_width = std.fmt.parseInt(i64, std.mem.trim(u8, a, " "), 10) catch 0;
            } else while (k < fmt.len and std.ascii.isDigit(fmt[k])) : (k += 1) width = width *| 10 +| (fmt[k] - '0');
            if (star_width) |sw| {
                if (sw < 0) left = true;
                width = @intCast(@min(@abs(sw), 1 << 20));
            }
            var prec: ?usize = null;
            if (k < fmt.len and fmt[k] == '.') {
                k += 1;
                prec = 0;
                if (k < fmt.len and fmt[k] == '*') {
                    k += 1;
                    const a = r.next() orelse "0";
                    const pv = std.fmt.parseInt(i64, std.mem.trim(u8, a, " "), 10) catch 0;
                    prec = if (pv < 0) null else @intCast(@min(pv, 1 << 20));
                } else while (k < fmt.len and std.ascii.isDigit(fmt[k])) : (k += 1) prec = prec.? *| 10 +| (fmt[k] - '0');
            }
            while (k < fmt.len and std.mem.indexOfScalar(u8, "hlLjzt", fmt[k]) != null) k += 1;
            if (k >= fmt.len) {
                r.ctx.warn("printf: `{s}': missing format character", .{fmt[j..]});
                r.status = 1;
                return;
            }
            const conv = fmt[k];
            if (conv == 'q') {
                const a = r.next() orelse "";
                var body = try quoteQ(r.ctx.arena, a, utf8);
                if (prec) |p| body = body[0..@min(p, body.len)];
                try padTo(w, body, width, left);
                i = k + 1;
                continue;
            }
            if (conv == '(') {
                const close = std.mem.indexOfScalarPos(u8, fmt, k + 1, ')') orelse {
                    r.ctx.warn("printf: `{s}': missing format character", .{fmt[j..]});
                    r.status = 1;
                    return;
                };
                if (close + 1 >= fmt.len or fmt[close + 1] != 'T') {
                    r.ctx.warn("printf: `{s}': invalid format character", .{fmt[j .. close + 1]});
                    r.status = 1;
                    return;
                }
                const a = r.next();
                var body = try r.timeText(fmt[k + 1 .. close], a);
                if (prec) |p| body = body[0..@min(p, body.len)];
                try padTo(w, body, width, left);
                i = close + 2;
                continue;
            }
            // any other directive: printf.zig does it with the arguments it takes; the `*`
            // arguments were read above, so the directive goes along with their numbers
            var spec: std.ArrayList(u8) = .empty;
            try spec.append(r.ctx.arena, '%');
            var f = j + 1;
            while (f < k and std.mem.indexOfScalar(u8, "-+ 0#'", fmt[f]) != null) : (f += 1) try spec.append(r.ctx.arena, fmt[f]);
            if (star_width != null and left and std.mem.indexOfScalar(u8, spec.items, '-') == null) try spec.append(r.ctx.arena, '-');
            if (width > 0) try spec.print(r.ctx.arena, "{d}", .{width});
            if (prec) |p| try spec.print(r.ctx.arena, ".{d}", .{p});
            try spec.append(r.ctx.arena, conv);
            try r.piece(spec.items, if (conv == '%') 0 else 1);
            i = k + 1;
        }
    }
};

/// `printf` under bash. Returns the status.
pub fn run(sh: *Shell, args: []const []const u8, name: []const u8) anyerror!u8 {
    var rest = args;
    var vname: ?[]const u8 = null;
    while (rest.len > 0) {
        const a = rest[0];
        if (std.mem.eql(u8, a, "--")) {
            rest = rest[1..];
            break;
        }
        if (a.len > 1 and a[0] == '-' and a[1] == 'v') {
            if (a.len > 2) {
                vname = a[2..];
                rest = rest[1..];
            } else if (rest.len > 1) {
                vname = rest[1];
                rest = rest[2..];
            } else {
                sh.say("{s}: -v: option requires an argument", .{name});
                sh.writer(2).print("{s}: usage: printf [-v var] format [arguments]\n", .{name}) catch {};
                return 2;
            }
            continue;
        }
        if (a.len > 1 and a[0] == '-' and !(a.len > 1 and a[1] == '-')) {
            // bash has no other options (`printf -x`): an error, not a format
            if (!std.ascii.isDigit(a[1]) and vname == null and rest.len > 0) {
                sh.say("{s}: {s}: invalid option", .{ name, a });
                sh.writer(2).print("{s}: usage: printf [-v var] format [arguments]\n", .{name}) catch {};
                return 2;
            }
        }
        break;
    }
    if (rest.len == 0) {
        sh.say("{s}: usage: printf [-v var] format [arguments]", .{name});
        return 2;
    }
    if (vname) |vn| if (vn.len == 0 or (!state.isName(vn) and vars.splitRef(vn) == null)) {
        sh.say("{s}: `{s}': not a valid identifier", .{ name, vn });
        return 2;
    };
    const env = try sh.envMap();
    var ctx = exec.makeCtx(sh, name, env);
    var scratch: std.heap.ArenaAllocator = .init(std.heap.page_allocator);
    defer scratch.deinit();
    ctx.arena = scratch.allocator();
    var buf: Io.Writer.Allocating = .init(ctx.arena);
    if (vname != null) ctx.out = &buf.writer;
    var st: u8 = 0;
    if (!hasBashDirective(rest[0])) {
        st = try printf.run(&ctx, rest);
    } else {
        var r: Run = .{ .sh = sh, .ctx = &ctx, .ops = rest[1..] };
        const fmt = rest[0];
        while (true) {
            const before = r.idx;
            try r.pass(fmt);
            if (r.idx >= r.ops.len) break;
            if (r.idx == before) {
                ctx.warn("warning: ignoring excess arguments, starting with '{s}'", .{r.ops[r.idx]});
                break;
            }
        }
        st = r.status;
    }
    if (vname) |vn| {
        const text = try sh.g.arena.dupe(u8, buf.written());
        if (vars.splitRef(vn)) |ref| {
            vars.assignTo(sh, ref.name, ref.sub, text, false) catch |e| switch (e) {
                error.Exit => {
                    if (!sh.abort_line) return e;
                    sh.abort_line = false;
                    return 1;
                },
                else => return e,
            };
        }
    }
    return st;
}
