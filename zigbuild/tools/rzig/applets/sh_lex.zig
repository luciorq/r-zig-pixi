//! The shell's lexer: the source text, the tokens, and the reading of
//! words into the structured parts of sh_parse.zig's tree. The functions
//! work on a `*Parser` (sh_parse.zig), because a word may hold a command
//! substitution, and that is parsed by the parser itself, on the same
//! source, as soon as the lexer meets its `$(`.
//!
//! What this file does, in the order POSIX.1-2024 XCU 2.3 gives:
//!
//! - Tokens: words, IO_NUMBERs (digits right before `<` or `>`), the
//!   operators `; ;; & && | || ( ) < > << >> <& >& <> <<- >|` and newline.
//!   Keywords are not found here: a word is a word, and the parser looks
//!   at its text when a keyword can occur (so `echo if` and `for in in
//!   in` need no special case).
//! - Quoting: `\x`, `'...'`, `"..."` (with `\` before only `$ ` " \` and
//!   newline), a backslash-newline pair vanishes anywhere but inside
//!   single quotes and comments. `$'...'` is not special (dash prints
//!   it as `$` and a quoted string): a `$` before anything that is not a
//!   name, a digit, a special parameter, `{` or `(` is a plain `$`.
//! - `$name`, `$1`, `$@ $* $# $? $- $$ $! $0`, `${...}` with all of
//!   POSIX's forms (a form that is none of them, such as `${x:0:3}` or
//!   `${x/a/b}`, is read as far as its `}` and marked `.bad` for the
//!   executor to reject at run time, as dash does), `$(...)`, backquotes
//!   (their body unescaped, then parsed as a text of its own), and
//!   `$((...))`, which is always arithmetic, as in dash (`$((a)b)` is an
//!   error, `$( (a) )` is a subshell).
//! - Here-documents: the bodies are read at the newline that follows
//!   their `<<WORD`, and stored in the redirection's `HereDoc`: a quoted
//!   delimiter's body line by line as it is, an unquoted one in place like
//!   a double-quoted text (so a `$(` in it may span lines that look like
//!   the delimiter: only a line outside every construct ends the body).
//!
//! Lines are counted on the way: every token and every word knows the
//! line it starts on. The source is read as needed, one line at a time,
//! from a reader (standard input), so a syntax error on line 900 cannot
//! stop line 1 from running, and nothing after an `exit` is ever read.
const std = @import("std");
const crlf = @import("builtin").os.tag == .windows;
const Io = std.Io;
const Allocator = std.mem.Allocator;
const parse = @import("sh_parse.zig");
const Parser = parse.Parser;
const Error = parse.Error;
const Part = parse.Part;
const Word = parse.Word;
const HereDoc = parse.HereDoc;

/// The text being parsed: a string, or a reader that is read one line at
/// a time when the lexer needs more. Positions are offsets into `data()`.
pub const Source = struct {
    gpa: Allocator,
    fixed: []const u8 = "",
    streaming: bool = false,
    buf: std.ArrayList(u8) = .empty,
    reader: ?*Io.Reader = null,
    /// A read error or an allocation failure: the source then ends, and
    /// the parser reports `error.ReadFailed` at its next command.
    failed: bool = false,
    pos: usize = 0,
    /// The line of the byte at `pos`.
    line: u32 = 1,

    pub fn fromString(gpa: Allocator, text: []const u8, line: u32) Source {
        return .{ .gpa = gpa, .fixed = text, .line = line };
    }

    pub fn fromReader(gpa: Allocator, r: *Io.Reader, line: u32) Source {
        return .{ .gpa = gpa, .streaming = true, .reader = r, .line = line };
    }

    pub fn data(s: *const Source) []const u8 {
        return if (s.streaming) s.buf.items else s.fixed;
    }

    /// Reads one more line (or what is left) into the buffer.
    fn fill(s: *Source) bool {
        const r = s.reader orelse return false;
        var got = false;
        while (true) {
            const b = r.takeByte() catch |e| {
                if (e == error.ReadFailed) s.failed = true;
                s.reader = null;
                // Windows: a CR that ends the script is no part of it (sh_state.scriptText)
                if (crlf and got and s.buf.items[s.buf.items.len - 1] == '\r') s.buf.items.len -= 1;
                return got;
            };
            // Windows: CR LF is a line end
            if (crlf and b == '\n' and got and s.buf.items[s.buf.items.len - 1] == '\r') {
                s.buf.items[s.buf.items.len - 1] = '\n';
                return true;
            }
            s.buf.append(s.gpa, b) catch {
                s.failed = true;
                s.reader = null;
                return got;
            };
            got = true;
            if (b == '\n') return true;
        }
    }

    pub fn peekAt(s: *Source, n: usize) ?u8 {
        while (s.pos + n >= s.data().len) {
            if (!s.fill()) return null;
        }
        return s.data()[s.pos + n];
    }

    pub fn peek(s: *Source) ?u8 {
        return s.peekAt(0);
    }

    /// Consumes the byte `peek` returned.
    pub fn adv(s: *Source) void {
        if (s.data()[s.pos] == '\n') s.line += 1;
        s.pos += 1;
    }

    /// Drops what has been read, when a long script is read from a
    /// reader. Only between commands: positions held by the parser
    /// become invalid.
    pub fn compact(s: *Source) void {
        if (!s.streaming or s.pos < (1 << 16)) return;
        const rest = s.buf.items.len - s.pos;
        std.mem.copyForwards(u8, s.buf.items[0..rest], s.buf.items[s.pos..]);
        s.buf.items.len = rest;
        s.pos = 0;
    }
};

pub const Op = enum {
    semi,
    dsemi,
    amp,
    and_if,
    pipe,
    or_if,
    lparen,
    rparen,
    less,
    great,
    dless,
    dgreat,
    lessand,
    greatand,
    lessgreat,
    dlessdash,
    clobber,
    // bash's
    pipe_amp,
    and_great,
    and_dgreat,
    dless3,
    semi_amp,
    dsemi_amp,

    pub fn text(o: Op) []const u8 {
        return switch (o) {
            .semi => ";",
            .dsemi => ";;",
            .amp => "&",
            .and_if => "&&",
            .pipe => "|",
            .or_if => "||",
            .lparen => "(",
            .rparen => ")",
            .less => "<",
            .great => ">",
            .dless => "<<",
            .dgreat => ">>",
            .lessand => "<&",
            .greatand => ">&",
            .lessgreat => "<>",
            .dlessdash => "<<-",
            .clobber => ">|",
            .pipe_amp => "|&",
            .and_great => "&>",
            .and_dgreat => "&>>",
            .dless3 => "<<<",
            .semi_amp => ";&",
            .dsemi_amp => ";;&",
        };
    }

    pub fn isRedirect(o: Op) bool {
        return switch (o) {
            .less, .great, .dless, .dgreat, .lessand, .greatand, .lessgreat, .dlessdash, .clobber, .and_great, .and_dgreat, .dless3 => true,
            else => false,
        };
    }
};

pub const Kind = union(enum) {
    word: Word,
    /// Digits right before `<` or `>`: the descriptor of the redirection.
    io_number: u32,
    /// `{name}` right before `<` or `>` (bash): the redirection stores the
    /// descriptor it opens in the variable.
    io_var: []const u8,
    op: Op,
    newline,
    eof,
};

pub const Token = struct {
    kind: Kind,
    /// The offset of the token in the source, and its line.
    pos: usize,
    line: u32,
};

pub fn isNameStart(c: u8) bool {
    return std.ascii.isAlphabetic(c) or c == '_';
}

pub fn isNameChar(c: u8) bool {
    return std.ascii.isAlphanumeric(c) or c == '_';
}

pub fn isName(s: []const u8) bool {
    if (s.len == 0 or !isNameStart(s[0])) return false;
    for (s[1..]) |c| if (!isNameChar(c)) return false;
    return true;
}

fn isMeta(c: u8) bool {
    return switch (c) {
        ' ', '\t', '\n', ';', '&', '|', '(', ')', '<', '>' => true,
        else => false,
    };
}

fn isSpecial(c: u8) bool {
    return switch (c) {
        '@', '*', '#', '?', '-', '$', '!' => true,
        else => false,
    };
}

/// Blanks, line continuations and comments (up to, not including, the
/// newline: a comment is not continued by a backslash).
fn skipBlanks(p: *Parser) void {
    const s = &p.src;
    while (s.peek()) |c| {
        if (c == ' ' or c == '\t') {
            s.adv();
        } else if (c == '\\' and s.peekAt(1) == '\n') {
            s.adv();
            s.adv();
        } else if (c == '#') {
            while (s.peek()) |d| {
                if (d == '\n') break;
                s.adv();
            }
        } else break;
    }
}

/// The byte after the operator character just read, a backslash-newline
/// in between being a line continuation (`&\` newline `&` is `&&`).
fn opPeek(s: *Source) ?u8 {
    while (s.peek() == '\\' and s.peekAt(1) == '\n') {
        s.adv();
        s.adv();
    }
    return s.peek();
}

/// The next token. A newline token has read the here-document bodies
/// that were waiting for it.
pub fn nextToken(p: *Parser) Error!Token {
    const s = &p.src;
    skipBlanks(p);
    const pos = s.pos;
    const line = s.line;
    const c = s.peek() orelse {
        try readHeredocs(p);
        return .{ .kind = .eof, .pos = pos, .line = line };
    };
    var op: Op = undefined;
    switch (c) {
        '\n' => {
            s.adv();
            try readHeredocs(p);
            return .{ .kind = .newline, .pos = pos, .line = line };
        },
        ';' => {
            s.adv();
            op = .semi;
            if (opPeek(s) == ';') {
                s.adv();
                op = .dsemi;
                if (opPeek(s) == '&' and !p.strict) {
                    s.adv();
                    op = .dsemi_amp;
                    p.markBash();
                }
            } else if (opPeek(s) == '&' and !p.strict) {
                s.adv();
                op = .semi_amp;
                p.markBash();
            }
        },
        '&' => {
            s.adv();
            op = .amp;
            if (opPeek(s) == '&') {
                s.adv();
                op = .and_if;
            } else if (p.bashGrammar() and opPeek(s) == '>') {
                s.adv();
                op = .and_great;
                if (opPeek(s) == '>') {
                    s.adv();
                    op = .and_dgreat;
                }
            }
        },
        '|' => {
            s.adv();
            op = .pipe;
            if (opPeek(s) == '|') {
                s.adv();
                op = .or_if;
            } else if (opPeek(s) == '&' and !p.strict) {
                s.adv();
                op = .pipe_amp;
                p.markBash();
            }
        },
        '(' => {
            s.adv();
            op = .lparen;
        },
        ')' => {
            s.adv();
            op = .rparen;
        },
        '<' => {
            s.adv();
            op = .less;
            switch (opPeek(s) orelse 0) {
                '<' => {
                    s.adv();
                    op = .dless;
                    if (opPeek(s) == '-') {
                        s.adv();
                        op = .dlessdash;
                    } else if (opPeek(s) == '<' and !p.strict) {
                        s.adv();
                        op = .dless3;
                        p.markBash();
                    }
                },
                '&' => {
                    s.adv();
                    op = .lessand;
                },
                '>' => {
                    s.adv();
                    op = .lessgreat;
                },
                '(' => if (!p.strict) return procSub(p, false, pos, line),
                else => {},
            }
        },
        '>' => {
            s.adv();
            op = .great;
            switch (opPeek(s) orelse 0) {
                '>' => {
                    s.adv();
                    op = .dgreat;
                },
                '&' => {
                    s.adv();
                    op = .greatand;
                },
                '|' => {
                    s.adv();
                    op = .clobber;
                },
                '(' => if (!p.strict) return procSub(p, true, pos, line),
                else => {},
            }
        },
        else => {
            const parts = try scan(p, .word, false);
            const w: Word = .{ .parts = parts, .line = line };
            if (parts.len == 1 and parts[0] == .lit) {
                const t = parts[0].lit;
                const nx = s.peek() orelse 0;
                if ((nx == '<' or nx == '>') and allDigits(t)) {
                    if (std.fmt.parseInt(u32, t, 10)) |n| {
                        return .{ .kind = .{ .io_number = n }, .pos = pos, .line = line };
                    } else |_| {}
                }
                if ((nx == '<' or nx == '>') and p.bashGrammar() and t.len > 2 and t[0] == '{' and t[t.len - 1] == '}' and isName(t[1 .. t.len - 1])) {
                    return .{ .kind = .{ .io_var = t[1 .. t.len - 1] }, .pos = pos, .line = line };
                }
            }
            return .{ .kind = .{ .word = w }, .pos = pos, .line = line };
        },
    }
    return .{ .kind = .{ .op = op }, .pos = pos, .line = line };
}

/// After `<` or `>` with a `(` behind it: `<( ... )` and `>( ... )` as a word.
fn procSub(p: *Parser, out: bool, pos: usize, line: u32) Error!Token {
    p.markBash();
    p.src.adv();
    const sub = try cmdSub(p, line);
    const parts = try p.a.alloc(Part, 1);
    parts[0] = .{ .procsub = .{ .body = sub.body, .out = out, .raw = sub.raw, .line = line } };
    return .{ .kind = .{ .word = .{ .parts = parts, .line = line } }, .pos = pos, .line = line };
}

fn allDigits(t: []const u8) bool {
    if (t.len == 0) return false;
    for (t) |c| if (!std.ascii.isDigit(c)) return false;
    return true;
}

const Mode = enum {
    /// An unquoted word: ends at a metacharacter.
    word,
    /// Inside "...": ends at the closing `"`.
    dquote,
    /// A here-document body: like dquote, to the end, and `"` is plain.
    heredoc,
    /// The word of `${x op word}`: ends at the closing `}`.
    param,
    /// Inside `$((...))`: ends at the `)` that closes it.
    arith,
    /// The right side of `=~` in `[[ ]]`: ends at a blank outside parentheses.
    regex,
};

fn flush(a: Allocator, parts: *std.ArrayList(Part), lit: *std.ArrayList(u8)) Allocator.Error!void {
    if (lit.items.len == 0) return;
    try parts.append(a, .{ .lit = try lit.toOwnedSlice(a) });
}

/// Reads parts until the mode's end (which it leaves unread).
/// `in_dq`: a `param` word inside double quotes (single quotes are then
/// plain, and a backslash takes only the characters it takes in
/// double quotes and `}`).
pub fn scan(p: *Parser, mode: Mode, in_dq: bool) Error![]const Part {
    const a = p.a;
    const s = &p.src;
    try p.enter();
    defer p.leave();
    var parts: std.ArrayList(Part) = .empty;
    var lit: std.ArrayList(u8) = .empty;
    var depth: usize = 0;
    const quoted = in_dq or mode == .dquote or mode == .heredoc or mode == .arith;
    var bol = mode == .heredoc and p.hd != null;
    while (s.peek()) |c| {
        if (bol) {
            bol = false;
            const doc = p.hd.?;
            if (doc.strip) {
                while (s.peek() == '\t') s.adv();
            }
            if (atDelimiter(s, doc.delim)) {
                for (doc.delim) |_| s.adv();
                if (s.peek() != null) s.adv();
                break;
            }
            if (s.peek() == null) break;
            continue;
        }
        if ((p.extglob or p.in_cond > 0) and isExtChar(c) and (mode == .word or (mode == .param and !in_dq)) and s.peekAt(1) == '(' and
            !(c == '!' and p.in_cond > 0 and !p.cond_rhs and parts.items.len == 0 and lit.items.len == 0))
        {
            try flush(a, &parts, &lit);
            try parts.append(a, .{ .extglob = try extGroup(p) });
            continue;
        }
        switch (mode) {
            .word => if (isMeta(c)) {
                if (c == '(' and p.arr_ok and !p.strict and try arrayLiteral(p, &parts, &lit)) continue;
                // a blank inside the subscript of `a[i + 1]=v` or of `[k v]=x` in an array literal
                if ((c == ' ' or c == '\t') and !p.strict and (p.arr_ok or p.sub_blanks) and inSubscript(parts.items, lit.items, p.sub_blanks)) {
                    try lit.append(a, c);
                    s.adv();
                    continue;
                }
                break;
            },
            .dquote => if (c == '"') break,
            .param => if (c == '}' or (depth == 0 and p.stop.len > 0 and std.mem.indexOfScalar(u8, p.stop, c) != null)) break,
            .arith => if (c == ')' and depth == 0) break,
            .regex => if (depth == 0 and (c == ' ' or c == '\t' or c == '\n' or c == ')')) break,
            .heredoc => {},
        }
        if (c == '\\') {
            const n = s.peekAt(1) orelse {
                try lit.append(a, '\\');
                s.adv();
                continue;
            };
            if (n == '\n') {
                s.adv();
                s.adv();
            } else if (n == '\\' and p.keep_bs and (mode == .param and in_dq)) {
                // `\\` stays a pair for the replacement of `${v/p/r}` to read
                try lit.appendSlice(a, "\\\\");
                s.adv();
                s.adv();
            } else if (mode == .word or mode == .regex or (mode == .param and !in_dq)) {
                try flush(a, &parts, &lit);
                try parts.append(a, .{ .esc = n });
                s.adv();
                s.adv();
            } else if (p.bs_esc and mode == .param and in_dq and n != '$' and n != '`' and n != '"' and n != '}' and n != '\\') {
                // bash: in `"${v/pat/rep}"` a backslash quotes the next character in both operands
                try flush(a, &parts, &lit);
                try parts.append(a, .{ .esc = n });
                s.adv();
                s.adv();
            } else {
                const takes = switch (n) {
                    '$', '`' => true,
                    '\\' => !p.keep_bs,
                    '"' => mode != .heredoc,
                    '}' => mode == .param,
                    else => false,
                };
                if (takes) {
                    try lit.append(a, n);
                    s.adv();
                    s.adv();
                } else {
                    try lit.append(a, '\\');
                    s.adv();
                }
            }
        } else if (c == '\'' and (mode == .word or mode == .regex or (mode == .param and (!in_dq or p.sq_dq)))) {
            try flush(a, &parts, &lit);
            const line = s.line;
            s.adv();
            var sq: std.ArrayList(u8) = .empty;
            while (true) {
                const d = s.peek() orelse return p.failBash(line, "unexpected EOF while looking for matching `''", "Syntax error: Unterminated quoted string", .{});
                s.adv();
                if (d == '\'') break;
                try sq.append(a, d);
            }
            try parts.append(a, .{ .squote = try sq.toOwnedSlice(a) });
        } else if (c == '"' and (mode == .word or mode == .regex or mode == .param or (mode == .arith and p.arith_quotes))) {
            try flush(a, &parts, &lit);
            const line = s.line;
            s.adv();
            const inner = try scan(p, .dquote, true);
            if (s.peek() != '"') return p.fail(line, "Syntax error: Unterminated quoted string", .{});
            s.adv();
            try parts.append(a, .{ .dquote = inner });
        } else if (c == '$') {
            try dollar(p, quoted, &parts, &lit);
        } else if (c == '`') {
            try flush(a, &parts, &lit);
            try parts.append(a, try backquote(p, quoted));
        } else {
            if (mode == .arith or mode == .regex) {
                if (c == '(') depth += 1;
                if (c == ')') depth -= 1;
            }
            if (mode == .param and p.stop.len == 1 and p.stop[0] == ']') {
                if (c == '[') depth += 1;
                if (c == ']') depth -= 1;
            }
            try lit.append(a, c);
            s.adv();
            if (c == '\n' and mode == .heredoc and p.hd != null) bol = true;
        }
    }
    try flush(a, &parts, &lit);
    return parts.toOwnedSlice(a);
}

/// Whether the unread text is the delimiter alone on its line.
fn atDelimiter(s: *Source, delim: []const u8) bool {
    for (delim, 0..) |d, i| {
        if (s.peekAt(i) != d) return false;
    }
    const after = s.peekAt(delim.len);
    return after == null or after.? == '\n';
}

/// Bytes while `pred` holds, copied.
fn takeWhile(p: *Parser, comptime pred: fn (u8) bool) Error![]const u8 {
    var out: std.ArrayList(u8) = .empty;
    while (p.src.peek()) |c| {
        if (!pred(c)) break;
        try out.append(p.a, c);
        p.src.adv();
    }
    return out.toOwnedSlice(p.a);
}

fn one(p: *Parser) Error![]const u8 {
    const c = p.src.peek().?;
    p.src.adv();
    return p.a.dupe(u8, &.{c});
}

fn plainParam(name: []const u8) Part {
    return .{ .param = .{ .name = name, .op = .plain, .colon = false, .word = &.{}, .bare = true } };
}

/// At a `$`.
fn dollar(p: *Parser, quoted: bool, parts: *std.ArrayList(Part), lit: *std.ArrayList(u8)) Error!void {
    const a = p.a;
    const s = &p.src;
    const line = s.line;
    const n = s.peekAt(1) orelse {
        try lit.append(a, '$');
        s.adv();
        return;
    };
    if (n == '{') {
        try flush(a, parts, lit);
        s.adv();
        s.adv();
        try parts.append(a, try braceParam(p, quoted, line));
    } else if (n == '(') {
        try flush(a, parts, lit);
        if (s.peekAt(2) == '(') {
            s.adv();
            s.adv();
            s.adv();
            // bash lets quotes into the expression (`$(("1"+"2"))`)
            const saved_q = p.arith_quotes;
            p.arith_quotes = p.bash;
            const inner = scan(p, .arith, true) catch |e| {
                p.arith_quotes = saved_q;
                return e;
            };
            p.arith_quotes = saved_q;
            if (s.peek() != ')') return p.fail(line, "Syntax error: Missing '))'", .{});
            s.adv();
            if (s.peek() != ')') return p.fail(line, "Syntax error: Missing '))'", .{});
            s.adv();
            try parts.append(a, .{ .arith = .{ .parts = inner, .line = line } });
        } else {
            s.adv();
            s.adv();
            try parts.append(a, .{ .cmdsub = try cmdSub(p, line) });
        }
    } else if (n == '\'' and (!quoted or p.sq_dq) and p.bashGrammar()) {
        try flush(a, parts, lit);
        s.adv();
        s.adv();
        try parts.append(a, .{ .squote = try ansiC(p, line) });
    } else if (n == '"' and !quoted and p.bashGrammar()) {
        try flush(a, parts, lit);
        s.adv();
        s.adv();
        const inner = try scan(p, .dquote, true);
        if (s.peek() != '"') return p.fail(line, "Syntax error: Unterminated quoted string", .{});
        s.adv();
        try parts.append(a, .{ .dquote = inner });
    } else if (isNameStart(n)) {
        try flush(a, parts, lit);
        s.adv();
        try parts.append(a, plainParam(try takeWhile(p, isNameChar)));
    } else if (std.ascii.isDigit(n) or isSpecial(n)) {
        try flush(a, parts, lit);
        s.adv();
        try parts.append(a, plainParam(try one(p)));
    } else {
        try lit.append(a, '$');
        s.adv();
    }
}

/// After `$(`: the commands up to the matching `)`.
fn cmdSub(p: *Parser, line: u32) Error!parse.CmdSub {
    const start = p.src.pos;
    const sub = try p.subList();
    const raw = try p.a.dupe(u8, p.src.data()[start..sub.end]);
    return .{ .body = sub.list, .raw = raw, .line = line };
}

/// After the backquote: its body, with the escapes of the backquote
/// notation undone, parsed as a text of its own.
fn backquote(p: *Parser, quoted: bool) Error!Part {
    const a = p.a;
    const s = &p.src;
    const line = s.line;
    s.adv();
    var raw: std.ArrayList(u8) = .empty;
    while (true) {
        const c = s.peek() orelse return p.fail(line, "Syntax error: EOF in backquote substitution", .{});
        if (c == '`') {
            s.adv();
            break;
        }
        if (c == '\\') {
            const n = s.peekAt(1);
            if (n) |nc| {
                if (nc == '$' or nc == '`' or nc == '\\' or (quoted and nc == '"')) {
                    try raw.append(a, nc);
                    s.adv();
                    s.adv();
                    continue;
                }
                if (nc == '\n') {
                    s.adv();
                    s.adv();
                    continue;
                }
            }
        }
        try raw.append(a, c);
        s.adv();
    }
    const text = try raw.toOwnedSlice(a);
    const body = try p.parseText(text, line);
    return .{ .backq = .{ .body = body, .raw = text, .line = line } };
}

/// After `${`.
fn braceParam(p: *Parser, quoted: bool, line: u32) Error!Part {
    if (try braceParamBash(p, quoted, line)) |part| return part;
    const s = &p.src;
    var name: []const u8 = "";
    var op: parse.ParamOp = .plain;
    var colon = false;
    var length = false;
    const c0 = s.peek() orelse return p.fail(line, "Syntax error: Missing '}}'", .{});
    if (c0 == '#') {
        // ${#} is $#; ${#x} is the length of x; ${#-} is the length of $-,
        // ${#-x} is $# with the operator -.
        const n1 = s.peekAt(1) orelse return p.fail(line, "Syntax error: Missing '}}'", .{});
        if (n1 == '}') {
            s.adv();
            name = "#";
        } else if (isNameStart(n1) or std.ascii.isDigit(n1)) {
            s.adv();
            name = try paramName(p);
            length = true;
        } else if (isSpecial(n1) and s.peekAt(2) == '}') {
            s.adv();
            name = try one(p);
            length = true;
        } else {
            s.adv();
            name = "#";
        }
    } else {
        name = try paramName(p);
    }
    const c = s.peek() orelse return p.fail(line, "Syntax error: Missing '}}'", .{});
    if (name.len == 0 and c != '}') {
        op = .bad;
    } else if (length) {
        op = .length;
        if (c == '}') {
            s.adv();
            return .{ .param = .{ .name = name, .op = .length, .colon = false, .word = &.{} } };
        }
        op = .bad;
    } else switch (c) {
        '}' => {
            s.adv();
            return .{ .param = .{ .name = name, .op = if (name.len == 0) .bad else .plain, .colon = false, .word = &.{} } };
        },
        ':' => {
            const n = s.peekAt(1);
            const o: ?parse.ParamOp = switch (n orelse 0) {
                '-' => .default,
                '=' => .assign,
                '?' => .err,
                '+' => .alt,
                else => null,
            };
            if (o) |x| {
                op = x;
                colon = true;
                s.adv();
                s.adv();
            } else if (n == '}' or n == null) {
                return p.fail(line, "Syntax error: Missing '}}'", .{});
            } else {
                op = .bad;
            }
        },
        '-', '=', '?', '+' => {
            op = switch (c) {
                '-' => .default,
                '=' => .assign,
                '?' => .err,
                else => .alt,
            };
            s.adv();
        },
        '%', '#' => {
            s.adv();
            const long = s.peek() == c;
            if (long) s.adv();
            op = if (c == '%') (if (long) .suffix_long else .suffix) else (if (long) .prefix_long else .prefix);
        },
        else => op = .bad,
    }
    var word = try scanWord(p, quoted, "");
    if (s.peek() != '}') return p.fail(line, "Syntax error: Missing '}}'", .{});
    s.adv();
    if (!quoted) word = try p.tildeParts(word, false);
    return .{ .param = .{ .name = name, .op = op, .colon = colon, .word = word } };
}

/// The operand of a `${...}`, ending at `}` or at one of `stop`.
fn scanWord(p: *Parser, quoted: bool, stop: []const u8) Error![]const Part {
    const saved = p.stop;
    p.stop = stop;
    defer p.stop = saved;
    return scan(p, .param, quoted);
}

fn isExtChar(c: u8) bool {
    return c == '?' or c == '*' or c == '+' or c == '@' or c == '!';
}

/// At `?(`, `*(`, `+(`, `@(` or `!(`: the whole group, to its `)`.
fn extGroup(p: *Parser) Error![]const u8 {
    const s = &p.src;
    const a = p.a;
    const line = s.line;
    var out: std.ArrayList(u8) = .empty;
    try out.append(a, s.peek().?);
    s.adv();
    var depth: usize = 0;
    while (s.peek()) |c| {
        try out.append(a, c);
        s.adv();
        switch (c) {
            '(' => depth += 1,
            ')' => {
                depth -= 1;
                if (depth == 0) return out.items;
            },
            '\\' => if (s.peek()) |d| {
                try out.append(a, d);
                s.adv();
            },
            '\'' => while (s.peek()) |d| {
                try out.append(a, d);
                s.adv();
                if (d == '\'') break;
            },
            '"' => while (s.peek()) |d| {
                try out.append(a, d);
                s.adv();
                if (d == '\\') {
                    if (s.peek()) |e| {
                        try out.append(a, e);
                        s.adv();
                    }
                } else if (d == '"') break;
            },
            else => {},
        }
    }
    return p.fail(line, "Syntax error: unexpected EOF while looking for matching `)'", .{});
}

/// Whether the text read so far is `NAME=`, `NAME+=`, `NAME[sub]=` or `NAME[sub]+=`.
/// Whether the text read so far of a word is `NAME[` (or `[` for an element of an
/// array literal) and the bracket is still open: a blank then belongs to the subscript.
fn inSubscript(parts: []const Part, lit: []const u8, elem: bool) bool {
    const first: []const u8 = if (parts.len == 0) lit else if (parts[0] == .lit) parts[0].lit else return false;
    const b = std.mem.indexOfScalar(u8, first, '[') orelse return false;
    if (elem) {
        if (b != 0) return false;
    } else if (b == 0 or !isName(first[0..b])) return false;
    var depth: i32 = 0;
    for (parts) |pt| if (pt == .lit) {
        for (pt.lit) |ch| {
            if (ch == '[') depth += 1;
            if (ch == ']') depth -= 1;
        }
    };
    for (lit) |ch| {
        if (ch == '[') depth += 1;
        if (ch == ']') depth -= 1;
    }
    return depth > 0;
}

fn assignPrefix(parts: []const Part, lit: []const u8) bool {
    if (lit.len == 0 or lit[lit.len - 1] != '=') return false;
    var t = lit[0 .. lit.len - 1];
    if (t.len > 0 and t[t.len - 1] == '+') t = t[0 .. t.len - 1];
    if (parts.len == 0) {
        if (isName(t)) return true;
        if (std.mem.indexOfScalar(u8, t, '[')) |b| return b > 0 and isName(t[0..b]) and t.len > b + 1 and t[t.len - 1] == ']';
        return false;
    }
    if (parts[0] != .lit) return false;
    const f = parts[0].lit;
    const b = std.mem.indexOfScalar(u8, f, '[') orelse return false;
    return b > 0 and isName(f[0..b]) and t.len > 0 and t[t.len - 1] == ']';
}

/// A syntax error in an array literal: bash exits with status 1 for it.
fn failArray(p: *Parser, at: u32, comptime fmt: []const u8, args: anytype) Error {
    const e = p.fail(at, fmt, args);
    p.err.?.status = 1;
    return e;
}

/// At the `(` of `NAME=( ... )` (when the text before it is an assignment's
/// start): reads the elements into an `.array` part. False when it is not.
fn arrayLiteral(p: *Parser, parts: *std.ArrayList(Part), lit: *std.ArrayList(u8)) Error!bool {
    if (!assignPrefix(parts.items, lit.items)) return false;
    p.markBash();
    const a = p.a;
    const s = &p.src;
    const line = s.line;
    try flush(a, parts, lit);
    s.adv();
    const saved_ok = p.arr_ok;
    p.arr_ok = false;
    const saved_blanks = p.sub_blanks;
    p.sub_blanks = true;
    defer {
        p.arr_ok = saved_ok;
        p.sub_blanks = saved_blanks;
    }
    var elems: std.ArrayList(parse.ArrayElem) = .empty;
    while (true) {
        while (s.peek()) |c| {
            if (c == ' ' or c == '\t' or c == '\n') {
                s.adv();
            } else if (c == '\\' and s.peekAt(1) == '\n') {
                s.adv();
                s.adv();
            } else if (c == '#') {
                while (s.peek()) |d| {
                    if (d == '\n') break;
                    s.adv();
                }
            } else break;
        }
        const c = s.peek() orelse return failArray(p, line, "Syntax error: unexpected EOF while looking for matching `)'", .{});
        if (c == ')') {
            s.adv();
            break;
        }
        const eline = s.line;
        // `<(cmd)` and `>(cmd)` are words here too
        const wparts = if ((c == '<' or c == '>') and s.peekAt(1) == '(') blk: {
            s.adv();
            const tok = try procSub(p, c == '>', s.pos, eline);
            break :blk tok.kind.word.parts;
        } else try scan(p, .word, false);
        if (wparts.len == 0) return failArray(p, eline, "Syntax error: \"{c}\" unexpected", .{c});
        try elems.append(a, try arrayElem(p, wparts, eline));
    }
    try parts.append(a, .{ .array = .{ .elems = try elems.toOwnedSlice(a), .line = line } });
    return true;
}

/// One word of an array literal: `[key]=value`, `[key]+=value` or a value.
fn arrayElem(p: *Parser, parts: []const Part, line: u32) Error!parse.ArrayElem {
    const a = p.a;
    if (parts[0] == .lit and parts[0].lit.len > 0 and parts[0].lit[0] == '[') {
        var sub: std.ArrayList(Part) = .empty;
        var depth: usize = 1;
        var k: usize = 0;
        var closed = false;
        var tail: []const u8 = "";
        var tail_part: usize = 0;
        while (k < parts.len and !closed) : (k += 1) {
            const pt = parts[k];
            if (pt != .lit) {
                try sub.append(a, pt);
                continue;
            }
            const txt = pt.lit;
            const from: usize = if (k == 0) 1 else 0;
            var j = from;
            while (j < txt.len) : (j += 1) {
                if (txt[j] == '[') depth += 1;
                if (txt[j] == ']') {
                    depth -= 1;
                    if (depth == 0) {
                        if (j > from) try sub.append(a, .{ .lit = txt[from..j] });
                        tail = txt[j + 1 ..];
                        tail_part = k + 1;
                        closed = true;
                        break;
                    }
                }
            }
            if (!closed and txt.len > from) try sub.append(a, .{ .lit = txt[from..] });
        }
        if (closed) {
            var append = false;
            if (tail.len > 0 and tail[0] == '+') {
                append = true;
                tail = tail[1..];
            }
            if (tail.len > 0 and tail[0] == '=') {
                tail = tail[1..];
                var v: std.ArrayList(Part) = .empty;
                if (tail.len > 0) try v.append(a, .{ .lit = tail });
                try v.appendSlice(a, parts[tail_part..]);
                return .{ .key = try sub.toOwnedSlice(a), .append = append, .value = .{ .parts = try p.tildeParts(v.items, true), .line = line } };
            }
        }
    }
    return .{ .value = .{ .parts = try p.tildeParts(parts, false), .line = line } };
}

/// After `$'`: the text of an ANSI-C quoted string, to its closing quote,
/// the escapes done; a NUL ends it.
fn ansiC(p: *Parser, line: u32) Error![]const u8 {
    const s = &p.src;
    const a = p.a;
    var out: std.ArrayList(u8) = .empty;
    while (true) {
        const c = s.peek() orelse return p.failBash(line, "unexpected EOF while looking for matching `''", "Syntax error: Unterminated quoted string", .{});
        s.adv();
        if (c == '\'') break;
        if (c != '\\') {
            try out.append(a, c);
            continue;
        }
        const e = s.peek() orelse return p.failBash(line, "unexpected EOF while looking for matching `''", "Syntax error: Unterminated quoted string", .{});
        s.adv();
        switch (e) {
            'a' => try out.append(a, 7),
            'b' => try out.append(a, 8),
            'e', 'E' => try out.append(a, 27),
            'f' => try out.append(a, 12),
            'n' => try out.append(a, '\n'),
            'r' => try out.append(a, '\r'),
            't' => try out.append(a, '\t'),
            'v' => try out.append(a, 11),
            '\\', '\'', '"', '?' => try out.append(a, e),
            '0'...'7' => {
                var v: u32 = e - '0';
                var n: usize = 1;
                while (n < 3) : (n += 1) {
                    const d = s.peek() orelse break;
                    if (d < '0' or d > '7') break;
                    v = v * 8 + (d - '0');
                    s.adv();
                }
                try out.append(a, @truncate(v));
            },
            'x', 'u', 'U' => {
                const max: usize = switch (e) {
                    'x' => 2,
                    'u' => 4,
                    else => 8,
                };
                var v: u32 = 0;
                var n: usize = 0;
                while (n < max) : (n += 1) {
                    const d = s.peek() orelse break;
                    const dv = std.fmt.charToDigit(d, 16) catch break;
                    v = v *% 16 +% dv;
                    s.adv();
                }
                if (n == 0) {
                    try out.append(a, '\\');
                    try out.append(a, e);
                } else if (e == 'x') {
                    try out.append(a, @truncate(v));
                } else if (v < 0x80) {
                    try out.append(a, @truncate(v));
                } else if (p.utf8 and v <= 0x10FFFF and !(v >= 0xD800 and v <= 0xDFFF)) {
                    var buf: [4]u8 = undefined;
                    const len = std.unicode.utf8Encode(@intCast(v), &buf) catch 0;
                    try out.appendSlice(a, buf[0..len]);
                } else if (e == 'u') {
                    // not UTF-8: as bash leaves it in the C locale
                    try out.print(a, "\\u{X:0>4}", .{v});
                } else {
                    try out.print(a, "\\U{X:0>8}", .{v});
                }
            },
            'c' => {
                const d = s.peek() orelse {
                    try out.appendSlice(a, "\\c");
                    continue;
                };
                s.adv();
                try out.append(a, if (d == '?') 127 else d & 0x1f);
            },
            else => {
                try out.append(a, '\\');
                try out.append(a, e);
            },
        }
    }
    if (std.mem.indexOfScalar(u8, out.items, 0)) |z| return out.items[0..z];
    return out.items;
}

/// The right side of `=~`: a word that may hold unquoted parentheses and
/// `|`, and ends at a blank outside them.
pub fn regexWord(p: *Parser) Error!Word {
    const s = &p.src;
    while (s.peek()) |c| {
        if (c == ' ' or c == '\t') {
            s.adv();
        } else if (c == '\\' and s.peekAt(1) == '\n') {
            s.adv();
            s.adv();
        } else break;
    }
    const line = s.line;
    const parts = try scan(p, .regex, false);
    if (parts.len == 0) return p.fail(line, "Syntax error: conditional expression: expecting a regular expression", .{});
    return .{ .parts = parts, .line = line };
}

/// `${...}` in bash's forms that are not POSIX's, or null (nothing consumed)
/// when it is one of POSIX's: `${v:o:l}`, `${v/p/r}`, `${v^^}`, `${v@Q}`,
/// `${!v}`, `${!pre*}`, `${a[sub]}`, `${#a[@]}`, `${@:2}`.
fn braceParamBash(p: *Parser, quoted: bool, line: u32) Error!?Part {
    if (p.strict) return null;
    const s = &p.src;
    var i: usize = 0;
    var bang = false;
    var hash = false;
    const first = s.peekAt(0) orelse return null;
    if (first == '!' or first == '#') {
        const n = s.peekAt(1) orelse return null;
        if (!isNameStart(n)) return null;
        bang = first == '!';
        hash = first == '#';
        i = 1;
    }
    const c0 = s.peekAt(i) orelse return null;
    const is_var = isNameStart(c0);
    if (is_var) {
        while (s.peekAt(i)) |c| : (i += 1) {
            if (!isNameChar(c)) break;
        }
    } else if (std.ascii.isDigit(c0)) {
        while (s.peekAt(i)) |c| : (i += 1) {
            if (!std.ascii.isDigit(c)) break;
        }
    } else if (c0 == '@' or c0 == '*' or c0 == '-' or c0 == '?' or c0 == '$') {
        i += 1;
    } else return null;
    const c = s.peekAt(i) orelse return null;
    const n1 = s.peekAt(i + 1) orelse 0;
    var bashy = false;
    if (bang) {
        bashy = true;
    } else if (hash) {
        bashy = c == '[';
    } else switch (c) {
        '[' => bashy = is_var,
        ':' => bashy = n1 != '-' and n1 != '=' and n1 != '?' and n1 != '+' and n1 != '}',
        '/', '^', ',' => bashy = true,
        '@' => bashy = std.ascii.isAlphabetic(n1) and s.peekAt(i + 2) == '}',
        else => {},
    }
    if (!bashy) return null;
    p.markBash();
    // from here on it is read for real
    if (bang or hash) s.adv();
    const name: []const u8 = if (is_var) try takeWhile(p, isNameChar) else if (std.ascii.isDigit(c0)) try takeWhile(p, std.ascii.isDigit) else try one(p);
    var index: ?[]const Part = null;
    var op: parse.ParamOp = .plain;
    var colon = false;
    var word: []const Part = &.{};
    var word2: []const Part = &.{};
    var modifier: u8 = 0;
    if (s.peek() == '[' and is_var) {
        s.adv();
        index = try scanWord(p, false, "]");
        if (s.peek() != ']') return p.fail(line, "Syntax error: Missing ']'", .{});
        s.adv();
    }
    if (hash) {
        if (s.peek() != '}') return p.fail(line, "Syntax error: Bad substitution", .{});
        s.adv();
        return .{ .param = .{ .name = name, .op = .length, .colon = false, .word = &.{}, .index = index } };
    }
    const c2 = s.peek() orelse return p.fail(line, "Syntax error: Missing '}}'", .{});
    if (bang and index == null and (c2 == '*' or c2 == '@') and s.peekAt(1) == '}') {
        s.adv();
        s.adv();
        return .{ .param = .{ .name = name, .op = .names, .colon = false, .word = &.{}, .bang = true, .modifier = c2 } };
    }
    switch (c2) {
        '}' => {},
        ':' => {
            const n = s.peekAt(1) orelse 0;
            const o: ?parse.ParamOp = switch (n) {
                '-' => .default,
                '=' => .assign,
                '?' => .err,
                '+' => .alt,
                else => null,
            };
            if (o) |x| {
                op = x;
                colon = true;
                s.adv();
                s.adv();
                word = try scanWord(p, quoted, "");
                if (!quoted) word = try p.tildeParts(word, false);
            } else {
                s.adv();
                op = .substr;
                word = try scanWord(p, quoted, ":");
                if (s.peek() == ':') {
                    s.adv();
                    colon = true;
                    word2 = try scanWord(p, quoted, "");
                }
            }
        },
        '-', '=', '?', '+' => {
            op = switch (c2) {
                '-' => .default,
                '=' => .assign,
                '?' => .err,
                else => .alt,
            };
            s.adv();
            word = try scanWord(p, quoted, "");
            if (!quoted) word = try p.tildeParts(word, false);
        },
        '%', '#' => {
            s.adv();
            const long = s.peek() == c2;
            if (long) s.adv();
            op = if (c2 == '%') (if (long) .suffix_long else .suffix) else (if (long) .prefix_long else .prefix);
            word = try scanWord(p, quoted, "");
            if (!quoted) word = try p.tildeParts(word, false);
        },
        '/' => {
            s.adv();
            op = .replace;
            switch (s.peek() orelse 0) {
                '/' => {
                    s.adv();
                    op = .replace_all;
                },
                '#' => {
                    s.adv();
                    op = .replace_prefix;
                },
                '%' => {
                    s.adv();
                    op = .replace_suffix;
                },
                else => {},
            }
            const saved_sq = p.sq_dq;
            p.sq_dq = quoted;
            defer p.sq_dq = saved_sq;
            const saved_esc = p.bs_esc;
            p.bs_esc = quoted;
            word = try scanWord(p, quoted, "/");
            p.bs_esc = saved_esc;
            if (s.peek() == '/') {
                s.adv();
                // inside double quotes the replacement keeps its `\\` for the substitution to read
                const saved_bs = p.keep_bs;
                p.keep_bs = quoted;
                defer p.keep_bs = saved_bs;
                word2 = try scanWord(p, quoted, "");
            }
        },
        '^', ',' => {
            s.adv();
            const long = s.peek() == c2;
            if (long) s.adv();
            op = if (c2 == '^') (if (long) .upper_all else .upper_first) else (if (long) .lower_all else .lower_first);
            word = try scanWord(p, quoted, "");
        },
        '@' => {
            s.adv();
            op = .transform;
            modifier = s.peek() orelse 0;
            s.adv();
        },
        else => {
            op = .bad;
            word = try scanWord(p, quoted, "");
        },
    }
    if (s.peek() != '}') return p.fail(line, "Syntax error: Missing '}}'", .{});
    s.adv();
    return .{ .param = .{ .name = name, .op = op, .colon = colon, .word = word, .index = index, .bang = bang, .word2 = word2, .modifier = modifier } };
}

fn paramName(p: *Parser) Error![]const u8 {
    const c = p.src.peek() orelse return "";
    if (isNameStart(c)) return takeWhile(p, isNameChar);
    if (std.ascii.isDigit(c)) return takeWhile(p, std.ascii.isDigit);
    if (isSpecial(c)) return one(p);
    return "";
}

/// Reads the bodies of the here-documents that wait for their newline.
fn readHeredocs(p: *Parser) Error!void {
    const s = &p.src;
    if (p.pending.items.len == 0) return;
    const a = p.a;
    const docs = try p.pending.toOwnedSlice(p.gpa);
    defer p.gpa.free(docs);
    for (docs) |doc| {
        doc.line = s.line;
        if (!doc.quoted) {
            // The body is read like a double-quoted text, in place: a
            // `$(...)` in it may span lines that look like the delimiter,
            // and only a line outside every construct ends the body.
            const saved = p.hd;
            p.hd = doc;
            defer p.hd = saved;
            doc.body = try scan(p, .heredoc, true);
            continue;
        }
        var body: std.ArrayList(u8) = .empty;
        while (s.peek() != null) {
            var text: std.ArrayList(u8) = .empty;
            while (s.peek()) |c| {
                s.adv();
                if (c == '\n') break;
                try text.append(a, c);
            }
            var content: []const u8 = text.items;
            if (doc.strip) content = std.mem.trimStart(u8, content, "\t");
            if (std.mem.eql(u8, content, doc.delim)) break;
            try body.appendSlice(a, content);
            try body.append(a, '\n');
        }
        if (body.items.len == 0) {
            doc.body = &.{};
        } else {
            const parts = try a.alloc(Part, 1);
            parts[0] = .{ .lit = body.items };
            doc.body = parts;
        }
    }
}

const testing = std.testing;

fn lexAll(arena: Allocator, text: []const u8) ![]const u8 {
    var p = Parser.initString(arena, text, 1);
    var out: std.ArrayList(u8) = .empty;
    while (true) {
        const t = try nextToken(&p);
        switch (t.kind) {
            .eof => break,
            .newline => try out.appendSlice(arena, "NL "),
            .op => |o| try out.print(arena, "{s} ", .{o.text()}),
            .io_number => |n| try out.print(arena, "#{d} ", .{n}),
            .io_var => |n| try out.print(arena, "{{{s}}} ", .{n}),
            .word => |w| {
                try out.print(arena, "<{d}:", .{w.line});
                for (w.parts) |pt| switch (pt) {
                    .lit => |l| try out.print(arena, "{s}", .{l}),
                    .squote => |l| try out.print(arena, "'{s}'", .{l}),
                    .esc => |c| try out.print(arena, "\\{c}", .{c}),
                    .dquote => try out.appendSlice(arena, "\"..\""),
                    .param => |q| try out.print(arena, "${{{s}}}", .{q.name}),
                    .cmdsub => try out.appendSlice(arena, "$(..)"),
                    .backq => try out.appendSlice(arena, "`..`"),
                    .arith => try out.appendSlice(arena, "$((..))"),
                    .tilde => try out.appendSlice(arena, "~"),
                    .procsub => try out.appendSlice(arena, "<(..)"),
                    .array => try out.appendSlice(arena, "(..)"),
                    .extglob => |l| try out.print(arena, "<{s}>", .{l}),
                };
                try out.appendSlice(arena, "> ");
            },
        }
    }
    return std.mem.trimEnd(u8, out.items, " ");
}

test "operators, io numbers, comments, continuations" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    try testing.expectEqualStrings("<1:a> ; <1:b> && <1:c> || <1:d> | <1:e> & NL", try lexAll(arena, "a;b&&c||d|e&\n"));
    try testing.expectEqualStrings("<1:cat> < <1:f> > <1:g> >> <1:h> >| <1:i> <> <1:j> <& <1:0> >& <1:2>", try lexAll(arena, "cat <f >g >>h >|i <>j <&0 >&2"));
    try testing.expectEqualStrings("<1:echo> #2 > <1:f> <1:a2> > <1:g> <1:12> <1:x>", try lexAll(arena, "echo 2>f a2>g 12 x"));
    try testing.expectEqualStrings("<1:a> NL <2:b>", try lexAll(arena, "a # comment \\\nb"));
    try testing.expectEqualStrings("<1:ab>", try lexAll(arena, "a\\\nb"));
    try testing.expectEqualStrings("<1:a#b>", try lexAll(arena, "a#b"));
    try testing.expectEqualStrings(";; ( ) <<- <<", try lexAll(arena, ";;()<<-<<"));
}

test "quoting makes parts" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    try testing.expectEqualStrings("<1:a'b c'\"..\"\\d${x}${1}${@}$(..)`..`$((..))> <1:$>", try lexAll(arena, "a'b c'\"x\"\\d$x$1$@$(echo)`echo`$((1)) $"));
    try testing.expectEqualStrings("<1:${$}a'x'>", try lexAll(arena, "$$a'x'"));
}
