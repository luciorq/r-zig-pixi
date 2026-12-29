//! awk's lexer: program text to tokens. A newline is a token (the
//! grammar uses it as a terminator), a backslash before a newline joins
//! the lines, `#` starts a comment. A `/` is always read as the division
//! operator; the parser, which knows where an expression may start,
//! calls `regexAfter` to read the regular expression that begins at a
//! slash instead. String literals have their escapes processed here
//! (`unescape`); regular expression sources are kept as written, for
//! awk_re.zig. Numbers are decimal, or hex (0x..) or octal (a leading 0
//! and only octal digits) as gawk reads program text. A name followed at
//! once by `(` is a function-call name.
const std = @import("std");
const Allocator = std.mem.Allocator;
const applet = @import("applet.zig");

pub const T = enum {
    eof,
    newline,
    lbrace,
    rbrace,
    lparen,
    rparen,
    lbracket,
    rbracket,
    semi,
    comma,
    plus,
    minus,
    star,
    slash,
    percent,
    caret,
    not,
    gt,
    lt,
    pipe,
    question,
    colon,
    tilde,
    nomatch,
    dollar,
    assign,
    add_assign,
    sub_assign,
    mul_assign,
    div_assign,
    mod_assign,
    pow_assign,
    eq,
    le,
    ge,
    ne,
    incr,
    decr,
    and_and,
    or_or,
    append,
    number,
    string,
    ere,
    name,
    func_name,
    builtin,
    kw_begin,
    kw_end,
    kw_function,
    kw_if,
    kw_else,
    kw_while,
    kw_for,
    kw_do,
    kw_break,
    kw_continue,
    kw_next,
    kw_nextfile,
    kw_exit,
    kw_return,
    kw_delete,
    kw_in,
    kw_getline,
    kw_print,
    kw_printf,
};

pub const Token = struct {
    t: T = .eof,
    /// A name, a built-in's name, or a string literal's bytes (escapes
    /// done), or a regular expression's source.
    text: []const u8 = "",
    num: f64 = 0,
    line: u32 = 1,
    /// Where the token starts in the program text.
    pos: usize = 0,
};

const keywords = std.StaticStringMap(T).initComptime(.{
    .{ "BEGIN", .kw_begin },
    .{ "END", .kw_end },
    .{ "function", .kw_function },
    .{ "func", .kw_function },
    .{ "if", .kw_if },
    .{ "else", .kw_else },
    .{ "while", .kw_while },
    .{ "for", .kw_for },
    .{ "do", .kw_do },
    .{ "break", .kw_break },
    .{ "continue", .kw_continue },
    .{ "next", .kw_next },
    .{ "nextfile", .kw_nextfile },
    .{ "exit", .kw_exit },
    .{ "return", .kw_return },
    .{ "delete", .kw_delete },
    .{ "in", .kw_in },
    .{ "getline", .kw_getline },
    .{ "print", .kw_print },
    .{ "printf", .kw_printf },
});

/// The built-in function names.
pub const builtin_names = [_][]const u8{
    "length", "substr", "index",  "split",   "sub",      "gsub",     "match",  "sprintf", "sin",     "cos",
    "atan2",  "exp",    "log",    "sqrt",    "int",      "rand",     "srand",  "tolower", "toupper", "system",
    "close",  "fflush", "gensub", "systime", "strftime", "strtonum", "and",    "or",      "xor",     "lshift",
    "rshift", "compl",  "mktime", "asort",   "asorti",   "patsplit", "typeof", "isarray",
};

pub const LexError = error{ Syntax, OutOfMemory };

pub const Lexer = struct {
    src: []const u8,
    pos: usize = 0,
    line: u32 = 1,
    arena: Allocator,
    ctx: *applet.Ctx,
    /// What error messages call the program: "cmd. line" or a file name.
    origin: []const u8 = "cmd. line",
    /// The last message, for the caller to report.
    err_line: u32 = 0,

    pub fn fail(lx: *Lexer, line: u32, comptime fmt: []const u8, args: anytype) LexError {
        lx.ctx.warn("{s}:{d}: " ++ fmt, .{ lx.origin, line } ++ args);
        return error.Syntax;
    }

    fn peekc(lx: *Lexer, off: usize) u8 {
        return if (lx.pos + off < lx.src.len) lx.src[lx.pos + off] else 0;
    }

    /// The next token.
    pub fn next(lx: *Lexer) LexError!Token {
        while (true) {
            if (lx.pos >= lx.src.len) return .{ .t = .eof, .line = lx.line, .pos = lx.pos };
            const c = lx.src[lx.pos];
            if (c == ' ' or c == '\t' or c == '\r') {
                lx.pos += 1;
            } else if (c == '\\' and lx.peekc(1) == '\n') {
                lx.pos += 2;
                lx.line += 1;
            } else if (c == '\\' and lx.peekc(1) == '\r' and lx.peekc(2) == '\n') {
                lx.pos += 3;
                lx.line += 1;
            } else if (c == '#') {
                while (lx.pos < lx.src.len and lx.src[lx.pos] != '\n') lx.pos += 1;
            } else break;
        }
        const start = lx.pos;
        const line = lx.line;
        const c = lx.src[start];
        var tok: Token = .{ .line = line, .pos = start };
        if (c == '\n') {
            lx.pos += 1;
            lx.line += 1;
            tok.t = .newline;
            return tok;
        }
        if (std.ascii.isAlphabetic(c) or c == '_') {
            var e = start + 1;
            while (e < lx.src.len and (std.ascii.isAlphanumeric(lx.src[e]) or lx.src[e] == '_')) e += 1;
            const word = lx.src[start..e];
            lx.pos = e;
            tok.text = word;
            if (keywords.get(word)) |k| {
                tok.t = k;
                return tok;
            }
            for (builtin_names) |b| if (std.mem.eql(u8, b, word)) {
                tok.t = .builtin;
                return tok;
            };
            tok.t = if (lx.pos < lx.src.len and lx.src[lx.pos] == '(') .func_name else .name;
            return tok;
        }
        if (std.ascii.isDigit(c) or (c == '.' and std.ascii.isDigit(lx.peekc(1)))) return lx.number(tok);
        if (c == '"') return lx.string(tok);
        lx.pos += 1;
        const n = lx.peekc(0);
        tok.t = switch (c) {
            '{' => .lbrace,
            '}' => .rbrace,
            '(' => .lparen,
            ')' => .rparen,
            '[' => .lbracket,
            ']' => .rbracket,
            ';' => .semi,
            ',' => .comma,
            '+' => if (n == '+') blk: {
                lx.pos += 1;
                break :blk .incr;
            } else if (n == '=') blk: {
                lx.pos += 1;
                break :blk .add_assign;
            } else .plus,
            '-' => if (n == '-') blk: {
                lx.pos += 1;
                break :blk .decr;
            } else if (n == '=') blk: {
                lx.pos += 1;
                break :blk .sub_assign;
            } else .minus,
            '*' => if (n == '*') blk: {
                lx.pos += 1;
                if (lx.peekc(0) == '=') {
                    lx.pos += 1;
                    break :blk .pow_assign;
                }
                break :blk .caret;
            } else if (n == '=') blk: {
                lx.pos += 1;
                break :blk .mul_assign;
            } else .star,
            '/' => if (n == '=') blk: {
                lx.pos += 1;
                break :blk .div_assign;
            } else .slash,
            '%' => if (n == '=') blk: {
                lx.pos += 1;
                break :blk .mod_assign;
            } else .percent,
            '^' => if (n == '=') blk: {
                lx.pos += 1;
                break :blk .pow_assign;
            } else .caret,
            '!' => if (n == '=') blk: {
                lx.pos += 1;
                break :blk .ne;
            } else if (n == '~') blk: {
                lx.pos += 1;
                break :blk .nomatch;
            } else .not,
            '>' => if (n == '=') blk: {
                lx.pos += 1;
                break :blk .ge;
            } else if (n == '>') blk: {
                lx.pos += 1;
                break :blk .append;
            } else .gt,
            '<' => if (n == '=') blk: {
                lx.pos += 1;
                break :blk .le;
            } else .lt,
            '|' => if (n == '|') blk: {
                lx.pos += 1;
                break :blk .or_or;
            } else .pipe,
            '&' => if (n == '&') blk: {
                lx.pos += 1;
                break :blk .and_and;
            } else return lx.fail(line, "syntax error: unexpected '&'", .{}),
            '?' => .question,
            ':' => .colon,
            '~' => .tilde,
            '$' => .dollar,
            '=' => if (n == '=') blk: {
                lx.pos += 1;
                break :blk .eq;
            } else .assign,
            else => return lx.fail(line, "syntax error: invalid character '{c}'", .{c}),
        };
        return tok;
    }

    fn number(lx: *Lexer, tok_in: Token) LexError!Token {
        var tok = tok_in;
        const s = lx.src;
        var e = lx.pos;
        tok.t = .number;
        if (s[e] == '0' and e + 2 < s.len + 0 and (s[e + 1] == 'x' or s[e + 1] == 'X') and std.ascii.isHex(s[e + 2])) {
            e += 2;
            var v: f64 = 0;
            while (e < s.len and std.ascii.isHex(s[e])) : (e += 1) v = v * 16 + @as(f64, @floatFromInt(std.fmt.charToDigit(s[e], 16) catch 0));
            lx.pos = e;
            tok.num = v;
            return tok;
        }
        while (e < s.len and std.ascii.isDigit(s[e])) e += 1;
        var plain_int = true;
        if (e < s.len and s[e] == '.') {
            plain_int = false;
            e += 1;
            while (e < s.len and std.ascii.isDigit(s[e])) e += 1;
        }
        if (e < s.len and (s[e] == 'e' or s[e] == 'E')) {
            var j = e + 1;
            if (j < s.len and (s[j] == '+' or s[j] == '-')) j += 1;
            if (j < s.len and std.ascii.isDigit(s[j])) {
                plain_int = false;
                while (j < s.len and std.ascii.isDigit(s[j])) j += 1;
                e = j;
            }
        }
        const text = s[lx.pos..e];
        lx.pos = e;
        if (plain_int and text.len > 1 and text[0] == '0') {
            var octal = true;
            for (text) |ch| if (ch > '7') {
                octal = false;
                break;
            };
            if (octal) {
                var v: f64 = 0;
                for (text) |ch| v = v * 8 + @as(f64, @floatFromInt(ch - '0'));
                tok.num = v;
                return tok;
            }
        }
        tok.num = std.fmt.parseFloat(f64, text) catch 0;
        return tok;
    }

    fn string(lx: *Lexer, tok_in: Token) LexError!Token {
        var tok = tok_in;
        const s = lx.src;
        var e = lx.pos + 1;
        while (true) {
            if (e >= s.len or s[e] == '\n') return lx.fail(tok.line, "unterminated string", .{});
            if (s[e] == '\\' and e + 1 < s.len) {
                if (s[e + 1] == '\n') lx.line += 1;
                e += 2;
                continue;
            }
            if (s[e] == '"') break;
            e += 1;
        }
        tok.t = .string;
        tok.text = try unescape(lx.arena, s[lx.pos + 1 .. e], lx.ctx, lx.origin, tok.line);
        lx.pos = e + 1;
        return tok;
    }

    /// The regular expression that starts at the `/` of `slash` (a `/`
    /// or `/=` token): its source, up to the closing `/` (a `/` inside
    /// brackets or after a backslash does not close it).
    pub fn regexAfter(lx: *Lexer, slash: Token) LexError!Token {
        const s = lx.src;
        var e = slash.pos + 1;
        var in_br = false;
        var br_start: usize = 0;
        while (true) {
            if (e >= s.len or s[e] == '\n') return lx.fail(slash.line, "unterminated regexp", .{});
            const c = s[e];
            if (c == '\\' and e + 1 < s.len and s[e + 1] != '\n') {
                e += 2;
                continue;
            }
            if (in_br) {
                if (c == '[' and e + 1 < s.len and (s[e + 1] == ':' or s[e + 1] == '.' or s[e + 1] == '=')) {
                    const close = s[e + 1];
                    var j = e + 2;
                    while (j + 1 < s.len and s[j] != '\n' and !(s[j] == close and s[j + 1] == ']')) j += 1;
                    if (j + 1 < s.len and s[j] == close and s[j + 1] == ']') {
                        e = j + 2;
                        continue;
                    }
                }
                if (c == ']' and e > br_start) in_br = false;
            } else if (c == '[') {
                in_br = true;
                br_start = e + 1;
                if (br_start < s.len and s[br_start] == '^') br_start += 1;
                e = br_start;
                continue;
            } else if (c == '/') break;
            e += 1;
        }
        lx.pos = e + 1;
        return .{ .t = .ere, .text = s[slash.pos + 1 .. e], .line = slash.line, .pos = slash.pos };
    }
};

/// A string's escapes undone, as awk reads a string literal, a `-v`
/// value or a command-line assignment: \" \\ \/ \a \b \f \n \r \t \v,
/// \ddd (octal, up to three digits), \xH or \xHH; a backslash before a
/// newline vanishes; any other backslash is dropped with a warning.
pub fn unescape(arena: Allocator, raw: []const u8, ctx: *applet.Ctx, origin: []const u8, line: u32) Allocator.Error![]u8 {
    var out: std.ArrayList(u8) = .empty;
    var i: usize = 0;
    while (i < raw.len) : (i += 1) {
        const c = raw[i];
        if (c != '\\' or i + 1 >= raw.len) {
            try out.append(arena, c);
            continue;
        }
        i += 1;
        const e = raw[i];
        switch (e) {
            '"' => try out.append(arena, '"'),
            '\\' => try out.append(arena, '\\'),
            'a' => try out.append(arena, 7),
            'b' => try out.append(arena, 8),
            'f' => try out.append(arena, 12),
            'n' => try out.append(arena, '\n'),
            'r' => try out.append(arena, '\r'),
            't' => try out.append(arena, '\t'),
            'v' => try out.append(arena, 11),
            '\n' => {},
            '0'...'7' => {
                var v: u32 = 0;
                var k: usize = 0;
                while (k < 3 and i < raw.len and raw[i] >= '0' and raw[i] <= '7') : (k += 1) {
                    v = v * 8 + (raw[i] - '0');
                    i += 1;
                }
                i -= 1;
                try out.append(arena, @truncate(v));
            },
            'x' => {
                var v: u32 = 0;
                var k: usize = 0;
                var j = i + 1;
                while (k < 2 and j < raw.len and std.ascii.isHex(raw[j])) : (k += 1) {
                    v = v * 16 + (std.fmt.charToDigit(raw[j], 16) catch 0);
                    j += 1;
                }
                if (k == 0) {
                    try out.append(arena, 'x');
                } else {
                    try out.append(arena, @truncate(v));
                    i = j - 1;
                }
            },
            else => {
                ctx.warn("{s}:{d}: warning: escape sequence `\\{c}' treated as plain `{c}'", .{ origin, line, e, e });
                try out.append(arena, e);
            },
        }
    }
    return out.items;
}

const testing = std.testing;

fn lexAll(arena: Allocator, ctx: *applet.Ctx, src: []const u8) ![]Token {
    var lx: Lexer = .{ .src = src, .arena = arena, .ctx = ctx };
    var out: std.ArrayList(Token) = .empty;
    while (true) {
        var t = try lx.next();
        if (t.t == .slash) t = try lx.regexAfter(t);
        try out.append(arena, t);
        if (t.t == .eof) break;
    }
    return out.items;
}

test "tokens: operators, numbers, strings, names" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var env: std.process.Environ.Map = .init(arena);
    var in: std.Io.Reader = .fixed("");
    var out: std.Io.Writer.Allocating = .init(arena);
    var err: std.Io.Writer.Allocating = .init(arena);
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    var ctx: applet.Ctx = .{ .io = testing.io, .arena = arena, .env = &env, .name = "awk", .in = &in, .out = &out.writer, .err = &err.writer, .cwd = tmp.dir };
    const toks = try lexAll(arena, &ctx, "BEGIN { x += 0x1F + 011 + 1.5e2; s = \"a\\tb\\101\" } # c\n/a\\/b[/]c/ f(1) length");
    try testing.expectEqual(T.kw_begin, toks[0].t);
    try testing.expectEqual(T.add_assign, toks[3].t);
    try testing.expectEqual(@as(f64, 31), toks[4].num);
    try testing.expectEqual(@as(f64, 9), toks[6].num);
    try testing.expectEqual(@as(f64, 150), toks[8].num);
    try testing.expectEqualStrings("a\tbA", toks[12].text);
    try testing.expectEqual(T.newline, toks[14].t);
    try testing.expectEqual(T.ere, toks[15].t);
    try testing.expectEqualStrings("a\\/b[/]c", toks[15].text);
    try testing.expectEqual(T.func_name, toks[16].t);
    try testing.expectEqual(T.builtin, toks[20].t);
}
