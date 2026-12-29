//! The sed applet's script parser: the whole script (the -e pieces and
//! -f files joined by newlines) becomes a `Program` before any input is
//! read, or an error that names the piece and the position the way GNU
//! sed does (`-e expression #2, char 7: unterminated `s' command`).
//!
//! What it takes: addresses `N`, `$`, `/RE/` and `\cREc` with the flags
//! `I` and `M`, `first~step`, `addr1,addr2` with a second address of the
//! same kinds or `+N` or `~N`, `0,/RE/`, and `!`; the commands `{ } = a b
//! c d D F g G h H i l n N p P q Q r R s t T v w W x y z : #`, separated
//! by `;` or newlines as GNU takes them. Not taken (exit status 2 with a
//! message, never ignored): the commands `e` and the `s` flag `e`, which
//! run a shell.
//!
//! Layout rules that scripts depend on, all GNU's: a label ends at white
//! space, `;` or `}` (so `{b end}` jumps to `end` and closes the block); a file name
//! (r R w W and the s flag w) runs to the end of the line; the text of a,
//! i and c runs to an unescaped newline, a backslash before a newline
//! continues it, `a text` is GNU's one-line form and `a\` newline text
//! POSIX's; a bracket expression in a regular expression holds the
//! delimiter (`s/[/]/_/`); `\` before the delimiter makes it an ordinary
//! character of the regular expression (`s|a\|b|X|` is the text `a|b`).
const std = @import("std");
const mem = std.mem;
const Allocator = mem.Allocator;
const regex = @import("regex.zig");
const cmd = @import("sed_cmd.zig");
const sre = @import("sed_re.zig");

const Cmd = cmd.Cmd;
const Addr = cmd.Addr;
const Part = cmd.Part;

/// A piece of the joined script: an -e (or the script operand) or a -f.
pub const Chunk = struct {
    start: usize,
    len: usize,
    /// The -f file's name; null for an expression.
    file: ?[]const u8 = null,
    /// For an expression: its number among the expressions, from 1.
    number: usize = 1,
};

pub const Options = struct {
    extended: bool = false,
    sandbox: bool = false,
    /// -z: lines end in NUL.
    null_data: bool = false,
};

pub const Error = error{ BadScript, Unsupported } || Allocator.Error;

pub const Parser = struct {
    arena: Allocator,
    src: []const u8,
    chunks: []const Chunk,
    opts: Options,
    pos: usize = 0,
    cmds: std.ArrayList(Cmd) = .empty,
    outs: std.ArrayList([]const u8) = .empty,
    open: std.ArrayList(usize) = .empty,
    /// After an error: what is wrong and where (a byte offset into `src`).
    msg: []const u8 = "",
    at: usize = 0,
    no_pos: bool = false,
    /// The exit status of the error: 1, or 4 for a label that is not there.
    status: u8 = 1,

    pub fn init(arena: Allocator, src: []const u8, chunks: []const Chunk, opts: Options) Parser {
        return .{ .arena = arena, .src = src, .chunks = chunks, .opts = opts };
    }

    fn fail(p: *Parser, msg: []const u8) Error {
        p.msg = msg;
        p.at = p.pos;
        return error.BadScript;
    }

    /// An error at the byte just read (GNU counts the offending character).
    fn failRead(p: *Parser, msg: []const u8) Error {
        p.msg = msg;
        p.at = @min(p.pos + 1, p.src.len);
        return error.BadScript;
    }

    /// The error as GNU words it, in `arena`.
    pub fn describe(p: *const Parser, arena: Allocator) Allocator.Error![]const u8 {
        if (p.no_pos) return p.msg;
        var chunk: Chunk = .{ .start = 0, .len = p.src.len };
        for (p.chunks) |c| {
            chunk = c;
            if (p.at <= c.start + c.len) break;
        }
        const local = if (p.at > chunk.start) @min(p.at - chunk.start, chunk.len) else 0;
        if (chunk.file) |f| {
            const upto = p.src[chunk.start .. chunk.start + local];
            const line = 1 + mem.count(u8, upto, "\n") - @as(usize, if (local > 0 and upto[upto.len - 1] == '\n') 1 else 0);
            return std.fmt.allocPrint(arena, "file {s} line {d}: {s}", .{ f, line, p.msg });
        }
        return std.fmt.allocPrint(arena, "-e expression #{d}, char {d}: {s}", .{ chunk.number, local, p.msg });
    }

    fn peek(p: *const Parser) ?u8 {
        return if (p.pos < p.src.len) p.src[p.pos] else null;
    }

    fn blanks(p: *Parser) void {
        while (p.pos < p.src.len and (p.src[p.pos] == ' ' or p.src[p.pos] == '\t')) p.pos += 1;
    }

    fn number(p: *Parser) ?u64 {
        const start = p.pos;
        var v: u64 = 0;
        while (p.pos < p.src.len and std.ascii.isDigit(p.src[p.pos])) : (p.pos += 1) {
            // like GNU, a number too big for 64 bits wraps around
            v = v *% 10 +% (p.src[p.pos] - '0');
        }
        return if (p.pos == start) null else v;
    }

    /// What may follow a command: blanks, then `;`, a newline or the end
    /// (taken), or `}` or `#` (left for the next round).
    fn readEnd(p: *Parser) Error!void {
        p.blanks();
        const c = p.peek() orelse return;
        switch (c) {
            ';', '\n' => p.pos += 1,
            '}', '#' => {},
            else => return p.failRead("extra characters after command"),
        }
    }

    /// Text up to the delimiter, the way GNU's script reader gathers the
    /// parts of `s`, `y` and the address regexes: `\` before the
    /// delimiter drops its backslash, `\n` in a regex is a newline, a
    /// backslash before a newline drops the backslash, a bracket
    /// expression holds the delimiter (regexes only). Null: not ended.
    fn matchSlash(p: *Parser, delim: u8, is_regex: bool) Error!?[]const u8 {
        var out: std.ArrayList(u8) = .empty;
        const s = p.src;
        while (p.pos < s.len) {
            const c = s[p.pos];
            if (c == delim) {
                p.pos += 1;
                return out.items;
            }
            if (c == '\n') return null;
            if (c == '\\') {
                p.pos += 1;
                if (p.pos >= s.len) return null;
                const n = s[p.pos];
                if (n == 'n' and is_regex) {
                    try out.append(p.arena, '\n');
                } else if (n == '\n') {
                    try out.append(p.arena, '\n');
                } else if (n == delim and !(!is_regex and n == '&')) {
                    try out.append(p.arena, n);
                } else {
                    try out.append(p.arena, '\\');
                    try out.append(p.arena, n);
                }
                p.pos += 1;
                continue;
            }
            if (is_regex and c == '[') {
                const end = sre.bracketEnd(s, p.pos);
                try out.appendSlice(p.arena, s[p.pos..end]);
                p.pos = end;
                continue;
            }
            try out.append(p.arena, c);
            p.pos += 1;
        }
        return null;
    }

    /// A regular expression made from the gathered text; null for the
    /// empty one (the last regex used, found when the script runs).
    fn compileRe(p: *Parser, raw: []const u8, icase: bool, mline: bool) Error!?*cmd.Re {
        if (raw.len == 0) {
            if (icase or mline) return p.fail("cannot specify modifiers on empty regexp");
            return null;
        }
        const swap = mline and p.opts.null_data;
        const pat = try sre.translate(p.arena, raw);
        if (swap) for (pat) |*b| {
            if (b.* == 0) b.* = '\n' else if (b.* == '\n') b.* = 0;
        };
        const r = regex.compile(p.arena, pat, .{ .extended = p.opts.extended, .icase = icase, .newline = mline }) catch |e| switch (e) {
            error.OutOfMemory => return error.OutOfMemory,
            else => |ce| return p.fail(regex.errorText(ce)),
        };
        const holder = try p.arena.create(cmd.Re);
        holder.* = .{ .re = r, .nsub = r.nsub, .swap = swap };
        return holder;
    }

    fn address(p: *Parser, second: bool) Error!?Addr {
        const c = p.peek() orelse return null;
        if (std.ascii.isDigit(c)) {
            const n = p.number().?;
            if (p.peek() == '~') {
                p.pos += 1;
                const step = p.number() orelse 0;
                if (n == 0 and step == 0) return p.fail("invalid usage of line address 0");
                return .{ .kind = .step, .n = n, .step = step };
            }
            if (n == 0 and !second) return .{ .kind = .zero };
            return .{ .kind = .line, .n = n };
        }
        switch (c) {
            '$' => {
                p.pos += 1;
                return .{ .kind = .last };
            },
            '/', '\\' => {
                p.pos += 1;
                var delim: u8 = '/';
                if (c == '\\') {
                    delim = p.peek() orelse return p.fail("unterminated address regex");
                    if (delim == '\n' or delim == '\\') return p.fail("unterminated address regex");
                    p.pos += 1;
                }
                const raw = (try p.matchSlash(delim, true)) orelse return p.fail("unterminated address regex");
                var icase = false;
                var mline = false;
                // GNU takes blanks between the regex and its flags
                while (true) {
                    p.blanks();
                    const f = p.peek() orelse break;
                    if (f == 'I') icase = true else if (f == 'M') mline = true else break;
                    p.pos += 1;
                }
                return .{ .kind = .re, .re = try p.compileRe(raw, icase, mline) };
            },
            '+', '~' => {
                if (!second) {
                    p.pos += 1;
                    return p.fail("invalid usage of +N or ~N as first address");
                }
                p.pos += 1;
                const n = p.number() orelse 0;
                return .{ .kind = if (c == '+') .plus else .mult, .n = n };
            },
            else => return null,
        }
    }

    fn outIndex(p: *Parser, name: []const u8) Allocator.Error!usize {
        for (p.outs.items, 0..) |o, i| if (mem.eql(u8, o, name)) return i;
        try p.outs.append(p.arena, name);
        return p.outs.items.len - 1;
    }

    /// A file name: the rest of the line.
    fn filename(p: *Parser) Error![]const u8 {
        p.blanks();
        const start = p.pos;
        while (p.pos < p.src.len and p.src[p.pos] != '\n') p.pos += 1;
        const name = p.src[start..p.pos];
        if (p.pos < p.src.len) p.pos += 1;
        if (name.len == 0) return p.fail("missing filename in r/R/w/W commands");
        return name;
    }

    /// A label: up to white space, `;` or `}`.
    fn label(p: *Parser) []const u8 {
        p.blanks();
        const start = p.pos;
        while (p.pos < p.src.len) : (p.pos += 1) {
            const c = p.src[p.pos];
            if (c == ' ' or c == '\t' or c == '\n' or c == ';' or c == '}') break;
        }
        return p.src[start..p.pos];
    }

    /// The text of a, i and c.
    fn text(p: *Parser) Error![]const u8 {
        p.blanks();
        if (p.pos >= p.src.len) return p.fail("expected \\ after `a', `c' or `i'");
        if (p.src[p.pos] == '\\') {
            p.pos += 1;
            const save = p.pos;
            p.blanks();
            if (p.pos >= p.src.len) return "";
            if (p.src[p.pos] == '\n') p.pos += 1 else p.pos = save;
        }
        var out: std.ArrayList(u8) = .empty;
        const s = p.src;
        const start = p.pos;
        // GNU does not undo the escapes of a text that ends at the end of
        // the script just after a lone backslash: it is taken as it stands
        var raw_tail = false;
        while (p.pos < s.len) {
            const c = s[p.pos];
            if (c == '\n') {
                p.pos += 1;
                break;
            }
            if (c != '\\') {
                try out.append(p.arena, c);
                p.pos += 1;
                continue;
            }
            p.pos += 1;
            if (p.pos >= s.len) {
                raw_tail = true;
                break;
            }
            const n = s[p.pos];
            if (n == '\n' or n == 'n') {
                try out.append(p.arena, '\n');
                p.pos += 1;
            } else if (sre.escape(s, p.pos)) |e| {
                try out.append(p.arena, e.byte);
                p.pos += e.len;
            } else {
                try out.append(p.arena, n);
                p.pos += 1;
            }
        }
        if (raw_tail) {
            out.clearRetainingCapacity();
            try out.appendSlice(p.arena, s[start .. s.len - 1]);
        }
        try out.append(p.arena, '\n');
        return out.items;
    }

    /// The replacement of `s`, from the text gathered by `matchSlash`.
    fn replacement(p: *Parser, raw: []const u8) Error![]const Part {
        var parts: std.ArrayList(Part) = .empty;
        var lit: std.ArrayList(u8) = .empty;
        var i: usize = 0;
        while (i < raw.len) {
            const c = raw[i];
            var part: ?Part = null;
            if (c == '\\' and i + 1 < raw.len) {
                const n = raw[i + 1];
                i += 2;
                switch (n) {
                    '0'...'9' => part = .{ .group = n - '0' },
                    'n' => try lit.append(p.arena, '\n'),
                    'U' => part = .{ .case = .upper },
                    'L' => part = .{ .case = .lower },
                    'u' => part = .{ .case = .upper_one },
                    'l' => part = .{ .case = .lower_one },
                    'E' => part = .{ .case = .end },
                    else => if (sre.escape(raw, i - 1)) |e| {
                        try lit.append(p.arena, e.byte);
                        i += e.len - 1;
                    } else try lit.append(p.arena, n),
                }
            } else if (c == '&') {
                i += 1;
                part = .{ .group = 0 };
            } else {
                try lit.append(p.arena, c);
                i += 1;
            }
            if (part) |pt| {
                if (lit.items.len != 0) {
                    try parts.append(p.arena, .{ .lit = try lit.toOwnedSlice(p.arena) });
                    lit = .empty;
                }
                try parts.append(p.arena, pt);
            }
        }
        if (lit.items.len != 0) try parts.append(p.arena, .{ .lit = lit.items });
        return parts.items;
    }

    fn subst(p: *Parser, c: *Cmd) Error!void {
        const delim = p.peek() orelse return p.fail("unterminated `s' command");
        if (delim == '\n' or delim == '\\') return p.fail("unterminated `s' command");
        p.pos += 1;
        const re_raw = (try p.matchSlash(delim, true)) orelse return p.fail("unterminated `s' command");
        const rep_raw = (try p.matchSlash(delim, false)) orelse return p.fail("unterminated `s' command");
        var s: cmd.Subst = .{ .re = undefined, .parts = undefined };
        var icase = false;
        var mline = false;
        var have_n = false;
        var have_p = false;
        flags: while (true) {
            const f = p.peek() orelse break;
            switch (f) {
                'g' => {
                    if (s.global) return p.failRead("multiple `g' options to `s' command");
                    s.global = true;
                    p.pos += 1;
                },
                'p' => {
                    if (have_p) return p.failRead("multiple `p' options to `s' command");
                    have_p = true;
                    s.print = true;
                    p.pos += 1;
                },
                'i', 'I' => {
                    icase = true;
                    p.pos += 1;
                },
                'm', 'M' => {
                    mline = true;
                    p.pos += 1;
                },
                'e' => {
                    p.pos += 1;
                    p.msg = "the s flag e (run the result as a command) is not supported";
                    p.at = p.pos;
                    return error.Unsupported;
                },
                '0'...'9' => {
                    if (have_n) return p.failRead("multiple number options to `s' command");
                    const n = p.number().?;
                    if (n == 0) return p.fail("number option to `s' command may not be zero");
                    have_n = true;
                    s.nth = std.math.cast(usize, n) orelse std.math.maxInt(usize);
                },
                'w' => {
                    p.pos += 1;
                    if (p.opts.sandbox) return p.fail("e/r/w commands disabled in sandbox mode");
                    s.out = try p.outIndex(try p.filename());
                    break :flags;
                },
                ' ', '\t' => p.pos += 1,
                '\r' => {
                    // a script file with DOS line ends
                    p.pos += 1;
                    if (p.peek() != null and p.peek() != '\n') return p.failRead("unknown option to `s'");
                },
                ';', '\n' => {
                    p.pos += 1;
                    break :flags;
                },
                '}', '#' => break :flags,
                else => return p.failRead("unknown option to `s'"),
            }
        }
        s.re = try p.compileRe(re_raw, icase, mline);
        s.parts = try p.replacement(rep_raw);
        if (s.re) |r| for (s.parts) |pt| switch (pt) {
            .group => |g| if (g > r.nsub) {
                p.msg = try std.fmt.allocPrint(p.arena, "invalid reference \\{d} on `s' command's RHS", .{g});
                p.at = p.pos;
                return error.BadScript;
            },
            else => {},
        };
        const holder = try p.arena.create(cmd.Subst);
        holder.* = s;
        c.sub = holder;
    }

    /// The characters of y's strings with their escapes made bytes.
    fn yString(p: *Parser, raw: []const u8) Allocator.Error![]const u8 {
        var out: std.ArrayList(u8) = .empty;
        var i: usize = 0;
        while (i < raw.len) {
            if (raw[i] == '\\' and i + 1 < raw.len) {
                const n = raw[i + 1];
                if (n == 'n') {
                    try out.append(p.arena, '\n');
                    i += 2;
                } else if (sre.escape(raw, i + 1)) |e| {
                    try out.append(p.arena, e.byte);
                    i += 1 + e.len;
                } else {
                    try out.append(p.arena, n);
                    i += 2;
                }
            } else {
                try out.append(p.arena, raw[i]);
                i += 1;
            }
        }
        return out.items;
    }

    fn translit(p: *Parser, c: *Cmd) Error!void {
        const delim = p.peek() orelse return p.fail("unterminated `y' command");
        if (delim == '\n' or delim == '\\') return p.fail("unterminated `y' command");
        p.pos += 1;
        const a_raw = (try p.matchSlash(delim, false)) orelse return p.fail("unterminated `y' command");
        const b_raw = (try p.matchSlash(delim, false)) orelse return p.fail("unterminated `y' command");
        const a = try p.yString(a_raw);
        const b = try p.yString(b_raw);
        if (a.len != b.len) return p.fail("strings for `y' command are different lengths");
        const map = try p.arena.create([256]u8);
        for (map, 0..) |*m, i| m.* = @intCast(i);
        for (a, b) |from, to| map[from] = to;
        c.map = map;
        try p.readEnd();
    }

    fn command(p: *Parser) Error!void {
        var c: Cmd = .{ .op = 0 };
        c.a1 = try p.address(false);
        if (c.a1 != null) {
            p.blanks();
            if (p.peek() == ',') {
                p.pos += 1;
                p.blanks();
                c.a2 = (try p.address(true)) orelse return p.failRead("unexpected `,'");
            }
            if (c.a1.?.kind == .zero) {
                if (c.a2 == null or c.a2.?.kind != .re) return p.failRead("invalid usage of line address 0");
            }
        }
        p.blanks();
        while (p.peek() == '!') {
            if (c.negate) return p.failRead("multiple `!'s");
            c.negate = true;
            p.pos += 1;
            p.blanks();
        }
        const op = p.peek() orelse return p.fail("missing command");
        if (op == '\n' or op == ';') return p.failRead("missing command");
        p.pos += 1;
        c.op = op;
        const has_addr = c.a1 != null;
        switch (op) {
            '#' => {
                if (has_addr) return p.fail("comments don't accept any addresses");
                while (p.pos < p.src.len and p.src[p.pos] != '\n') p.pos += 1;
                return;
            },
            '{' => {
                try p.open.append(p.arena, p.cmds.items.len);
            },
            '}' => {
                if (has_addr) return p.fail("} doesn't want any addresses");
                const o = p.open.pop() orelse return p.fail("unexpected `}'");
                p.cmds.items[o].target = p.cmds.items.len;
                try p.readEnd();
            },
            '=', 'd', 'D', 'F', 'g', 'G', 'h', 'H', 'n', 'N', 'p', 'P', 'x', 'z' => try p.readEnd(),
            'a', 'i', 'c' => c.text = try p.text(),
            ':' => {
                if (has_addr) return p.fail(": doesn't want any addresses");
                c.text = p.label();
                if (c.text.len == 0) return p.fail("\":\" lacks a label");
            },
            'b', 't', 'T' => c.text = p.label(),
            'v' => {
                const want = p.label();
                if (versionAfter(want)) return p.fail("expected newer version of sed");
            },
            'r', 'R', 'w', 'W' => {
                if (p.opts.sandbox) return p.fail("e/r/w commands disabled in sandbox mode");
                c.text = try p.filename();
                if (op == 'w' or op == 'W') c.out = try p.outIndex(c.text);
            },
            'q', 'Q' => {
                if (c.a2 != null) return p.fail("command only uses one address");
                p.blanks();
                c.num = p.number() orelse 0;
                try p.readEnd();
            },
            'l' => {
                p.blanks();
                c.num = p.number();
                try p.readEnd();
            },
            's' => {
                try p.subst(&c);
            },
            'y' => try p.translit(&c),
            'e' => {
                p.msg = "the e command (run a command) is not supported";
                p.at = p.pos;
                return error.Unsupported;
            },
            else => {
                p.msg = try std.fmt.allocPrint(p.arena, "unknown command: `{c}'", .{op});
                p.at = p.pos;
                return error.BadScript;
            },
        }
        try p.cmds.append(p.arena, c);
    }

    /// The program of the whole script.
    pub fn parse(p: *Parser) Error!cmd.Program {
        while (true) {
            while (p.pos < p.src.len) : (p.pos += 1) {
                switch (p.src[p.pos]) {
                    ' ', '\t', '\n', ';', '\r' => {},
                    else => break,
                }
            }
            if (p.pos >= p.src.len) break;
            try p.command();
        }
        if (p.open.items.len != 0) {
            p.msg = "unmatched `{'";
            p.at = 0;
            p.no_pos = false;
            return error.BadScript;
        }
        const cmds = p.cmds.items;
        for (cmds) |*c| switch (c.op) {
            'b', 't', 'T' => {
                if (c.text.len == 0) {
                    c.target = cmds.len;
                    continue;
                }
                var found = false;
                for (cmds, 0..) |d, i| if (d.op == ':' and mem.eql(u8, d.text, c.text)) {
                    c.target = i;
                    found = true;
                    break;
                };
                if (!found) {
                    p.msg = try std.fmt.allocPrint(p.arena, "can't find label for jump to `{s}'", .{c.text});
                    p.no_pos = true;
                    p.status = 4;
                    return error.BadScript;
                }
            },
            else => {},
        };
        return .{ .cmds = cmds, .outs = p.outs.items, .quiet = mem.startsWith(u8, p.src, "#n") };
    }
};

/// Whether a `v` argument names a version after the 4.9 this sed follows.
fn versionAfter(v: []const u8) bool {
    const have = [3]u64{ 4, 9, 0 };
    var it = mem.splitScalar(u8, v, '.');
    for (have) |h| {
        const part = it.next() orelse return false;
        const n = std.fmt.parseInt(u64, part, 10) catch return false;
        if (n != h) return n > h;
    }
    return false;
}

const testing = std.testing;

fn parseOne(arena: Allocator, src: []const u8, ext: bool) !cmd.Program {
    const chunks = [_]Chunk{.{ .start = 0, .len = src.len }};
    var p = Parser.init(arena, src, &chunks, .{ .extended = ext });
    return p.parse();
}

fn parseMsg(arena: Allocator, src: []const u8) ![]const u8 {
    const chunks = [_]Chunk{.{ .start = 0, .len = src.len }};
    var p = Parser.init(arena, src, &chunks, .{});
    if (p.parse()) |_| return "ok" else |_| return p.describe(arena);
}

test "commands, addresses and flags parse" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const a = arena_state.allocator();
    const prog = try parseOne(a, "1,/x/!{s/a\\(b\\)/[\\1&]/2gp;y/ab/cd/};$d;:l\nb l;a hi\\tthere\n2~3p;0,/z/Ip", false);
    const cs = prog.cmds;
    try testing.expectEqual(@as(usize, 10), cs.len);
    try testing.expect(cs[0].negate and cs[0].op == '{' and cs[0].target == 3);
    try testing.expectEqual(@as(usize, 2), cs[1].sub.?.nth);
    try testing.expect(cs[1].sub.?.global and cs[1].sub.?.print);
    try testing.expectEqual(@as(u8, 'd'), cs[2].map.?['b']);
    try testing.expectEqual(@as(usize, 5), cs[6].target);
    try testing.expectEqualStrings("hi\tthere\n", cs[7].text);
    try testing.expectEqual(cmd.AddrKind.step, cs[8].a1.?.kind);
    try testing.expectEqual(cmd.AddrKind.zero, cs[9].a1.?.kind);
}

test "the text of a, i, c" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const a = arena_state.allocator();
    const prog = try parseOne(a, "a\\\n  two\\\nlines\ni  x\na\\  y\n$!a z; p\na\\", false);
    try testing.expectEqualStrings("  two\nlines\n", prog.cmds[0].text);
    try testing.expectEqualStrings("x\n", prog.cmds[1].text);
    try testing.expectEqualStrings("  y\n", prog.cmds[2].text);
    try testing.expectEqualStrings("z; p\n", prog.cmds[3].text);
    try testing.expectEqualStrings("", prog.cmds[4].text);
}

test "a text that ends in a lone backslash is raw; v checks the version" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const a = arena_state.allocator();
    const prog = try parseOne(a, "a foo\\tbar\\", false);
    try testing.expectEqualStrings("foo\\tbar\n", prog.cmds[0].text);
    _ = try parseOne(a, "v 4.2", false);
    _ = try parseOne(a, "v 4.9.0", false);
    try testing.expectEqualStrings("-e expression #1, char 6: expected newer version of sed", try parseMsg(a, "v 4.10"));
    try testing.expect(versionAfter("5"));
    try testing.expect(!versionAfter("4.9"));
    try testing.expect(!versionAfter(""));
}

test "the delimiter and brackets" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const a = arena_state.allocator();
    const prog = try parseOne(a, "s/[/]/X/;s|a\\|b|Y|;\\,x\\,y,p", false);
    try testing.expectEqual(@as(usize, 3), prog.cmds.len);
}

test "errors name the piece and the position" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const a = arena_state.allocator();
    try testing.expectEqualStrings("-e expression #1, char 3: unterminated `s' command", try parseMsg(a, "s/a"));
    try testing.expectEqualStrings("-e expression #1, char 2: extra characters after command", try parseMsg(a, "pp"));
    try testing.expectEqualStrings("-e expression #1, char 1: unknown command: `k'", try parseMsg(a, "k"));
    try testing.expectEqualStrings("-e expression #1, char 0: unmatched `{'", try parseMsg(a, "{p"));
    try testing.expectEqualStrings("can't find label for jump to `x'", try parseMsg(a, "b x"));
    try testing.expectEqualStrings("-e expression #1, char 7: strings for `y' command are different lengths", try parseMsg(a, "y/a/bc/"));
    try testing.expectEqualStrings("-e expression #1, char 7: invalid reference \\1 on `s' command's RHS", try parseMsg(a, "s/a/\\1/"));
    try testing.expectEqualStrings("-e expression #1, char 2: invalid usage of line address 0", try parseMsg(a, "0p"));
}

test "describe: a second expression and a file" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const a = arena_state.allocator();
    const src = "p\ns/a\nq\nk";
    const chunks = [_]Chunk{
        .{ .start = 0, .len = 1, .number = 1 },
        .{ .start = 2, .len = 3, .number = 2 },
        .{ .start = 6, .len = 3, .file = "f.sed" },
    };
    var p = Parser.init(a, src, &chunks, .{});
    try testing.expectError(error.BadScript, p.parse());
    try testing.expectEqualStrings("-e expression #2, char 3: unterminated `s' command", try p.describe(a));
}
