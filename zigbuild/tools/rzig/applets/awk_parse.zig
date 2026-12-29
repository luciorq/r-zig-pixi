//! awk's parser: tokens (awk_lex.zig) to a syntax tree that awk_run.zig
//! walks. The grammar is POSIX.1-2024's with gawk's reading of its
//! ambiguities: `print > expr` takes the target as a concatenation;
//! `a < b < c` is a syntax error; `cmd | getline` binds below
//! concatenation and above the comparisons; `getline < file` takes a
//! primary; `$` binds tighter than `++`; unary minus is below `^`; a
//! newline may follow `{ && || , do else ;` and the `)` of if, for and
//! while. Names are resolved here: a global is an index into the global
//! table (the special variables come first, see `V`), a parameter of
//! the function being parsed an index into the call's frame, a user
//! function an index into the function table. Anything gawk has that
//! this awk lacks (a function such as strftime, split's fourth
//! argument) is a syntax error that says so.
const std = @import("std");
const Allocator = std.mem.Allocator;
const applet = @import("applet.zig");
const lex = @import("awk_lex.zig");
const awk_re = @import("awk_re.zig");
const val = @import("awk_val.zig");
const T = lex.T;

/// Indices of the special variables in the global table.
pub const V = struct {
    pub const NF = 0;
    pub const NR = 1;
    pub const FNR = 2;
    pub const FS = 3;
    pub const OFS = 4;
    pub const ORS = 5;
    pub const RS = 6;
    pub const SUBSEP = 7;
    pub const CONVFMT = 8;
    pub const OFMT = 9;
    pub const FILENAME = 10;
    pub const RSTART = 11;
    pub const RLENGTH = 12;
    pub const ENVIRON = 13;
    pub const ARGC = 14;
    pub const ARGV = 15;
    pub const names = [_][]const u8{ "NF", "NR", "FNR", "FS", "OFS", "ORS", "RS", "SUBSEP", "CONVFMT", "OFMT", "FILENAME", "RSTART", "RLENGTH", "ENVIRON", "ARGC", "ARGV" };
};

pub const ArrRef = struct { local: bool, idx: u32 };
pub const ArOp = enum { add, sub, mul, div, mod, pow };
pub const CmpOp = enum { lt, le, eq, ne, gt, ge };
pub const GetKind = enum { plain, file, cmd };

pub const Builtin = enum {
    length,
    substr,
    index,
    split,
    sub,
    gsub,
    match,
    sprintf,
    sin,
    cos,
    atan2,
    exp,
    log,
    sqrt,
    int,
    rand,
    srand,
    tolower,
    toupper,
    system,
    close,
    fflush,
    gensub,
    systime,
    strtonum,
    and_,
    or_,
    xor_,
    lshift,
    rshift,
    compl,
    strftime,
    mktime,
    asort,
    asorti,
    isarray,
    typeof,
};

pub const RegexLit = struct { src: []const u8, re: awk_re.Regex };

pub const Expr = union(enum) {
    num: f64,
    str: *val.Str,
    regex: *RegexLit,
    var_g: u32,
    var_l: u32,
    field: *Expr,
    index: Index,
    assign: Assign,
    cond: Cond,
    and_: Pair,
    or_: Pair,
    not: *Expr,
    neg: *Expr,
    pos: *Expr,
    arith: Arith,
    concat: Pair,
    cmp: Cmp,
    match: Match,
    in_: In,
    incdec: IncDec,
    call: Call,
    builtin: BuiltinCall,
    getline: Getline,
    group: []*Expr,

    pub const Index = struct { arr: ArrRef, subs: []*Expr };
    pub const Assign = struct { lhs: *Expr, op: ?ArOp, rhs: *Expr };
    pub const Cond = struct { c: *Expr, t: *Expr, f: *Expr };
    pub const Pair = struct { l: *Expr, r: *Expr };
    pub const Arith = struct { op: ArOp, l: *Expr, r: *Expr };
    pub const Cmp = struct { op: CmpOp, l: *Expr, r: *Expr };
    pub const Match = struct { negate: bool, l: *Expr, r: *Expr };
    pub const In = struct { subs: []*Expr, arr: ArrRef };
    pub const IncDec = struct { lhs: *Expr, delta: f64, post: bool };
    pub const Call = struct { func: u32, args: []*Expr };
    pub const BuiltinCall = struct { id: Builtin, args: []*Expr, arr: ?ArrRef = null, arr2: ?ArrRef = null };
    pub const Getline = struct { kind: GetKind, lhs: ?*Expr, src: ?*Expr };
};

pub const Redir = struct {
    kind: enum { none, file, append, pipe } = .none,
    target: ?*Expr = null,
};

pub const Stmt = struct {
    line: u32,
    k: Kind,

    pub const Kind = union(enum) {
        block: []*Stmt,
        expr: *Expr,
        print: Print,
        if_: If,
        while_: While,
        do_: While,
        for_: For,
        forin: ForIn,
        break_,
        continue_,
        next,
        nextfile,
        exit: ?*Expr,
        ret: ?*Expr,
        delete: Delete,
        nop,
    };
    pub const Print = struct { is_printf: bool, args: []*Expr, redir: Redir };
    pub const If = struct { c: *Expr, t: *Stmt, f: ?*Stmt };
    pub const While = struct { c: *Expr, body: *Stmt };
    pub const For = struct { init: ?*Stmt, c: ?*Expr, step: ?*Stmt, body: *Stmt };
    pub const ForIn = struct { v: *Expr, arr: ArrRef, body: *Stmt };
    pub const Delete = struct { arr: ArrRef, subs: ?[]*Expr };
};

pub const Func = struct {
    name: []const u8,
    nparams: u32 = 0,
    body: ?*Stmt = null,
    defined: bool = false,
    line: u32 = 0,
};

pub const Rule = struct {
    pattern: union(enum) { always, expr: *Expr, range: [2]*Expr },
    /// null: print $0
    action: ?*Stmt,
    range_idx: u32 = 0,
};

pub const Program = struct {
    begins: []*Stmt,
    ends: []*Stmt,
    rules: []Rule,
    funcs: []Func,
    global_names: []const []const u8,
    n_ranges: u32,
};

pub const ParseError = error{ Syntax, OutOfMemory };

pub const Parser = struct {
    lx: lex.Lexer,
    tok: lex.Token = .{},
    arena: Allocator,
    ctx: *applet.Ctx,
    globals: std.StringHashMapUnmanaged(u32) = .empty,
    global_names: std.ArrayList([]const u8) = .empty,
    funcs: std.ArrayList(Func) = .empty,
    func_ids: std.StringHashMapUnmanaged(u32) = .empty,
    params: []const []const u8 = &.{},
    in_func: bool = false,
    in_begin_end: bool = false,
    loops: u32 = 0,
    no_gt: bool = false,
    n_ranges: u32 = 0,
    /// How deep the text nests (parentheses, blocks, unary chains): bounded,
    /// so a hostile program cannot use up the stack.
    depth: u32 = 0,

    pub fn init(arena: Allocator, ctx: *applet.Ctx, src: []const u8, origin: []const u8) ParseError!Parser {
        var p: Parser = .{ .lx = .{ .src = src, .arena = arena, .ctx = ctx, .origin = origin }, .arena = arena, .ctx = ctx };
        for (V.names) |n| _ = try p.global(n);
        p.tok = try p.lx.next();
        return p;
    }

    fn fail(p: *Parser, comptime fmt: []const u8, args: anytype) ParseError {
        return p.lx.fail(p.tok.line, fmt, args);
    }

    fn syntax(p: *Parser) ParseError {
        return switch (p.tok.t) {
            .eof => p.fail("syntax error: unexpected end of program", .{}),
            .newline => p.fail("syntax error: unexpected newline", .{}),
            else => p.fail("syntax error near `{s}'", .{p.tokText()}),
        };
    }

    fn tokText(p: *Parser) []const u8 {
        const t = p.tok;
        if (t.t == .name or t.t == .func_name or t.t == .builtin or t.t == .ere) return t.text;
        const end = @min(p.lx.pos, p.lx.src.len);
        if (t.pos < end) return std.mem.trim(u8, p.lx.src[t.pos..end], " \t\r\n");
        return "";
    }

    /// gawk's variables that change what a program means; using one is a
    /// syntax error here, not a variable that silently does nothing.
    const gawk_only = [_][]const u8{ "IGNORECASE", "FPAT", "FIELDWIDTHS", "RT", "PROCINFO", "ERRNO", "BEGINFILE", "ENDFILE", "FUNCTAB", "SYMTAB" };

    pub fn global(p: *Parser, name: []const u8) ParseError!u32 {
        if (p.globals.get(name)) |i| return i;
        for (gawk_only) |g| if (std.mem.eql(u8, g, name)) return p.fail("`{s}' is a gawk extension that this awk does not have", .{name});
        const i: u32 = @intCast(p.global_names.items.len);
        try p.global_names.append(p.arena, name);
        try p.globals.put(p.arena, name, i);
        return i;
    }

    fn advance(p: *Parser) ParseError!void {
        p.tok = try p.lx.next();
    }

    fn peek(p: *Parser) ParseError!lex.Token {
        const save_pos = p.lx.pos;
        const save_line = p.lx.line;
        defer {
            p.lx.pos = save_pos;
            p.lx.line = save_line;
        }
        return p.lx.next();
    }

    fn expect(p: *Parser, t: T) ParseError!void {
        if (p.tok.t != t) return p.syntax();
        try p.advance();
    }

    fn skipNewlines(p: *Parser) ParseError!void {
        while (p.tok.t == .newline) try p.advance();
    }

    fn skipTerms(p: *Parser) ParseError!void {
        while (p.tok.t == .newline or p.tok.t == .semi) try p.advance();
    }

    fn node(p: *Parser, e: Expr) ParseError!*Expr {
        const n = try p.arena.create(Expr);
        n.* = e;
        return n;
    }

    fn stmt(p: *Parser, line: u32, k: Stmt.Kind) ParseError!*Stmt {
        const n = try p.arena.create(Stmt);
        n.* = .{ .line = line, .k = k };
        return n;
    }

    fn funcId(p: *Parser, name: []const u8) ParseError!u32 {
        if (p.func_ids.get(name)) |i| return i;
        const i: u32 = @intCast(p.funcs.items.len);
        try p.funcs.append(p.arena, .{ .name = name });
        try p.func_ids.put(p.arena, name, i);
        return i;
    }

    fn arrRef(p: *Parser, name: []const u8) ParseError!ArrRef {
        for (p.params, 0..) |pn, i| if (std.mem.eql(u8, pn, name)) return .{ .local = true, .idx = @intCast(i) };
        return .{ .local = false, .idx = try p.global(name) };
    }

    fn varNode(p: *Parser, name: []const u8) ParseError!*Expr {
        const r = try p.arrRef(name);
        return p.node(if (r.local) .{ .var_l = r.idx } else .{ .var_g = r.idx });
    }

    // ---- program ----

    pub fn parseProgram(p: *Parser) ParseError!Program {
        var begins: std.ArrayList(*Stmt) = .empty;
        var ends: std.ArrayList(*Stmt) = .empty;
        var rules: std.ArrayList(Rule) = .empty;
        try p.skipNewlines();
        while (p.tok.t != .eof) {
            var braced = true;
            switch (p.tok.t) {
                .kw_function => try p.parseFunction(),
                .kw_begin => {
                    try p.advance();
                    if (p.tok.t != .lbrace) return p.syntax();
                    p.in_begin_end = true;
                    defer p.in_begin_end = false;
                    const body = try p.parseBlock();
                    try begins.append(p.arena, body);
                },
                .kw_end => {
                    try p.advance();
                    if (p.tok.t != .lbrace) return p.syntax();
                    p.in_begin_end = true;
                    defer p.in_begin_end = false;
                    const body = try p.parseBlock();
                    try ends.append(p.arena, body);
                },
                .lbrace => {
                    const body = try p.parseBlock();
                    try rules.append(p.arena, .{ .pattern = .always, .action = body });
                },
                else => {
                    const a = try p.parseExpr();
                    var rule: Rule = .{ .pattern = .{ .expr = a }, .action = null };
                    if (p.tok.t == .comma) {
                        try p.advance();
                        try p.skipNewlines();
                        const b = try p.parseExpr();
                        rule.pattern = .{ .range = .{ a, b } };
                        rule.range_idx = p.n_ranges;
                        p.n_ranges += 1;
                    }
                    if (p.tok.t == .lbrace) {
                        rule.action = try p.parseBlock();
                    } else if (p.tok.t != .newline and p.tok.t != .semi and p.tok.t != .eof) {
                        return p.syntax();
                    } else braced = false;
                    try rules.append(p.arena, rule);
                },
            }
            // an item may follow another on the same line only after a `}`
            if (!braced and p.tok.t != .newline and p.tok.t != .semi and p.tok.t != .eof) return p.syntax();
            // newlines, and one semicolon, between items
            try p.skipNewlines();
            if (p.tok.t == .semi) {
                try p.advance();
                try p.skipNewlines();
            }
        }
        for (p.funcs.items) |f| {
            if (!f.defined) return p.lx.fail(1, "function `{s}' not defined", .{f.name});
            if (p.globals.contains(f.name)) return p.lx.fail(f.line, "function name `{s}' previously used as a variable", .{f.name});
        }
        return .{
            .begins = begins.items,
            .ends = ends.items,
            .rules = rules.items,
            .funcs = p.funcs.items,
            .global_names = p.global_names.items,
            .n_ranges = p.n_ranges,
        };
    }

    fn parseFunction(p: *Parser) ParseError!void {
        const line = p.tok.line;
        try p.advance();
        if (p.tok.t != .name and p.tok.t != .func_name) return p.syntax();
        const name = p.tok.text;
        try p.advance();
        const id = try p.funcId(name);
        if (p.funcs.items[id].defined) return p.fail("function `{s}' previously defined", .{name});
        try p.expect(.lparen);
        var params: std.ArrayList([]const u8) = .empty;
        try p.skipNewlines();
        while (p.tok.t != .rparen) {
            if (p.tok.t != .name) return p.syntax();
            if (std.mem.eql(u8, p.tok.text, name)) return p.fail("function `{s}': cannot use function name as parameter name", .{name});
            for (params.items) |q| if (std.mem.eql(u8, q, p.tok.text)) return p.fail("duplicate parameter `{s}'", .{q});
            try params.append(p.arena, p.tok.text);
            try p.advance();
            try p.skipNewlines();
            if (p.tok.t == .comma) {
                try p.advance();
                try p.skipNewlines();
            } else if (p.tok.t != .rparen) return p.syntax();
        }
        try p.advance();
        try p.skipNewlines();
        if (p.tok.t != .lbrace) return p.syntax();
        p.params = params.items;
        p.in_func = true;
        defer {
            p.params = &.{};
            p.in_func = false;
        }
        p.funcs.items[id].nparams = @intCast(params.items.len);
        p.funcs.items[id].defined = true;
        p.funcs.items[id].line = line;
        const body = try p.parseBlock();
        p.funcs.items[id].body = body;
    }

    // ---- statements ----

    fn parseBlock(p: *Parser) ParseError!*Stmt {
        const line = p.tok.line;
        try p.expect(.lbrace);
        var list: std.ArrayList(*Stmt) = .empty;
        try p.skipTerms();
        while (p.tok.t != .rbrace) {
            if (p.tok.t == .eof) return p.syntax();
            try list.append(p.arena, try p.parseStmt());
            try p.skipTerms();
        }
        try p.advance();
        return p.stmt(line, .{ .block = list.items });
    }

    fn atTerm(p: *Parser) bool {
        return p.tok.t == .semi or p.tok.t == .newline or p.tok.t == .rbrace or p.tok.t == .eof;
    }

    fn endSimple(p: *Parser) ParseError!void {
        if (p.tok.t == .semi or p.tok.t == .newline) {
            try p.advance();
            return;
        }
        if (p.tok.t == .rbrace or p.tok.t == .eof) return;
        return p.syntax();
    }

    fn parseStmt(p: *Parser) ParseError!*Stmt {
        try p.enter();
        defer p.depth -= 1;
        const line = p.tok.line;
        switch (p.tok.t) {
            .lbrace => return p.parseBlock(),
            .semi => {
                try p.advance();
                return p.stmt(line, .nop);
            },
            .kw_if => {
                try p.advance();
                try p.expect(.lparen);
                const c = try p.parseExpr();
                try p.expect(.rparen);
                try p.skipNewlines();
                const t = try p.parseStmt();
                // `else` may follow after newlines and a `;`
                const save_pos = p.lx.pos;
                const save_line = p.lx.line;
                const save_tok = p.tok;
                try p.skipTerms();
                if (p.tok.t == .kw_else) {
                    try p.advance();
                    try p.skipNewlines();
                    const f = try p.parseStmt();
                    return p.stmt(line, .{ .if_ = .{ .c = c, .t = t, .f = f } });
                }
                p.lx.pos = save_pos;
                p.lx.line = save_line;
                p.tok = save_tok;
                return p.stmt(line, .{ .if_ = .{ .c = c, .t = t, .f = null } });
            },
            .kw_while => {
                try p.advance();
                try p.expect(.lparen);
                const c = try p.parseExpr();
                try p.expect(.rparen);
                if (p.tok.t == .semi) {
                    try p.advance();
                    return p.stmt(line, .{ .while_ = .{ .c = c, .body = try p.stmt(line, .nop) } });
                }
                try p.skipNewlines();
                p.loops += 1;
                defer p.loops -= 1;
                const body = try p.parseStmt();
                return p.stmt(line, .{ .while_ = .{ .c = c, .body = body } });
            },
            .kw_do => {
                try p.advance();
                try p.skipNewlines();
                p.loops += 1;
                const body = try p.parseStmt();
                p.loops -= 1;
                try p.skipTerms();
                if (p.tok.t != .kw_while) return p.syntax();
                try p.advance();
                try p.expect(.lparen);
                const c = try p.parseExpr();
                try p.expect(.rparen);
                try p.endSimple();
                return p.stmt(line, .{ .do_ = .{ .c = c, .body = body } });
            },
            .kw_for => return p.parseFor(),
            else => {},
        }
        const s = try p.parseSimple();
        try p.endSimple();
        return s;
    }

    fn parseFor(p: *Parser) ParseError!*Stmt {
        const line = p.tok.line;
        try p.advance();
        try p.expect(.lparen);
        if (p.tok.t == .name) {
            // for (name in array)
            const save_pos = p.lx.pos;
            const save_line = p.lx.line;
            const save_tok = p.tok;
            const target = try p.parsePrimary();
            if ((target.* == .var_g or target.* == .var_l) and p.tok.t == .kw_in) {
                try p.advance();
                if (p.tok.t == .name) {
                    const aname = p.tok.text;
                    try p.advance();
                    if (p.tok.t == .rparen) {
                        try p.advance();
                        try p.skipNewlines();
                        p.loops += 1;
                        defer p.loops -= 1;
                        const body = try p.parseStmt();
                        return p.stmt(line, .{ .forin = .{ .v = target, .arr = try p.arrRef(aname), .body = body } });
                    }
                }
            }
            p.lx.pos = save_pos;
            p.lx.line = save_line;
            p.tok = save_tok;
        }
        var init_s: ?*Stmt = null;
        var cond: ?*Expr = null;
        var step: ?*Stmt = null;
        if (p.tok.t != .semi) init_s = try p.parseSimple();
        try p.expect(.semi);
        try p.skipNewlines();
        if (p.tok.t != .semi) cond = try p.parseExpr();
        try p.expect(.semi);
        try p.skipNewlines();
        if (p.tok.t != .rparen) step = try p.parseSimple();
        try p.expect(.rparen);
        if (p.tok.t == .semi) {
            try p.advance();
            return p.stmt(line, .{ .for_ = .{ .init = init_s, .c = cond, .step = step, .body = try p.stmt(line, .nop) } });
        }
        try p.skipNewlines();
        p.loops += 1;
        defer p.loops -= 1;
        const body = try p.parseStmt();
        return p.stmt(line, .{ .for_ = .{ .init = init_s, .c = cond, .step = step, .body = body } });
    }

    fn parseSimple(p: *Parser) ParseError!*Stmt {
        const line = p.tok.line;
        switch (p.tok.t) {
            .kw_print, .kw_printf => return p.parsePrint(),
            .kw_break => {
                if (p.loops == 0) return p.fail("`break' is not allowed outside a loop", .{});
                try p.advance();
                return p.stmt(line, .break_);
            },
            .kw_continue => {
                if (p.loops == 0) return p.fail("`continue' is not allowed outside a loop", .{});
                try p.advance();
                return p.stmt(line, .continue_);
            },
            .kw_next, .kw_nextfile => {
                const is_next = p.tok.t == .kw_next;
                if (p.in_begin_end) return p.fail("`{s}' used in BEGIN or END action", .{if (is_next) "next" else "nextfile"});
                try p.advance();
                return p.stmt(line, if (is_next) .next else .nextfile);
            },
            .kw_exit => {
                try p.advance();
                var e: ?*Expr = null;
                if (!p.atTerm()) e = try p.parseExpr();
                return p.stmt(line, .{ .exit = e });
            },
            .kw_return => {
                if (!p.in_func) return p.fail("`return' used outside function context", .{});
                try p.advance();
                var e: ?*Expr = null;
                if (!p.atTerm()) e = try p.parseExpr();
                return p.stmt(line, .{ .ret = e });
            },
            .kw_delete => {
                try p.advance();
                if (p.tok.t != .name) return p.syntax();
                const name = p.tok.text;
                try p.advance();
                const arr = try p.arrRef(name);
                if (p.tok.t == .lbracket) {
                    try p.advance();
                    const subs = try p.parseSubs();
                    return p.stmt(line, .{ .delete = .{ .arr = arr, .subs = subs } });
                }
                return p.stmt(line, .{ .delete = .{ .arr = arr, .subs = null } });
            },
            else => {
                const e = try p.parseExpr();
                return p.stmt(line, .{ .expr = e });
            },
        }
    }

    /// The subscripts after `[`, up to and including `]`.
    fn parseSubs(p: *Parser) ParseError![]*Expr {
        const save = p.no_gt;
        p.no_gt = false;
        defer p.no_gt = save;
        var subs: std.ArrayList(*Expr) = .empty;
        while (true) {
            try subs.append(p.arena, try p.parseExpr());
            if (p.tok.t == .comma) {
                try p.advance();
                try p.skipNewlines();
                continue;
            }
            break;
        }
        try p.expect(.rbracket);
        return subs.items;
    }

    fn parsePrint(p: *Parser) ParseError!*Stmt {
        const line = p.tok.line;
        const is_printf = p.tok.t == .kw_printf;
        try p.advance();
        var args: std.ArrayList(*Expr) = .empty;
        if (!p.atTerm() and p.tok.t != .gt and p.tok.t != .append and p.tok.t != .pipe) {
            const save = p.no_gt;
            p.no_gt = true;
            defer p.no_gt = save;
            while (true) {
                try args.append(p.arena, try p.parseExpr());
                if (p.tok.t == .comma) {
                    try p.advance();
                    try p.skipNewlines();
                    continue;
                }
                break;
            }
            if (args.items.len == 1 and args.items[0].* == .group) {
                const g = args.items[0].group;
                args.clearRetainingCapacity();
                try args.appendSlice(p.arena, g);
            }
        }
        if (is_printf and args.items.len == 0) return p.syntax();
        var redir: Redir = .{};
        const rk: ?@TypeOf(redir.kind) = switch (p.tok.t) {
            .gt => .file,
            .append => .append,
            .pipe => .pipe,
            else => null,
        };
        if (rk) |k| {
            try p.advance();
            const save = p.no_gt;
            p.no_gt = true;
            defer p.no_gt = save;
            redir = .{ .kind = k, .target = try p.parseConcat() };
        }
        return p.stmt(line, .{ .print = .{ .is_printf = is_printf, .args = args.items, .redir = redir } });
    }

    // ---- expressions ----

    fn enter(p: *Parser) ParseError!void {
        if (p.depth >= 300) return p.fail("program nested too deeply", .{});
        p.depth += 1;
    }

    pub fn parseExpr(p: *Parser) ParseError!*Expr {
        try p.enter();
        defer p.depth -= 1;
        const lhs = try p.parseTernary();
        var op: ?ArOp = null;
        switch (p.tok.t) {
            .assign => {},
            .add_assign => op = .add,
            .sub_assign => op = .sub,
            .mul_assign => op = .mul,
            .div_assign => op = .div,
            .mod_assign => op = .mod,
            .pow_assign => op = .pow,
            else => return lhs,
        }
        if (!isLvalue(lhs)) return p.syntax();
        try p.advance();
        try p.skipNewlines();
        const rhs = try p.parseExpr();
        return p.node(.{ .assign = .{ .lhs = lhs, .op = op, .rhs = rhs } });
    }

    fn isLvalue(e: *Expr) bool {
        return switch (e.*) {
            .var_g, .var_l, .field, .index => true,
            else => false,
        };
    }

    fn parseTernary(p: *Parser) ParseError!*Expr {
        const c = try p.parseOr();
        if (p.tok.t != .question) return c;
        try p.advance();
        try p.skipNewlines();
        const t = try p.parseExpr();
        try p.skipNewlines();
        try p.expect(.colon);
        try p.skipNewlines();
        const f = try p.parseExpr();
        return p.node(.{ .cond = .{ .c = c, .t = t, .f = f } });
    }

    fn parseOr(p: *Parser) ParseError!*Expr {
        var l = try p.parseAnd();
        while (p.tok.t == .or_or) {
            try p.advance();
            try p.skipNewlines();
            const r = try p.parseAnd();
            l = try p.node(.{ .or_ = .{ .l = l, .r = r } });
        }
        return l;
    }

    fn parseAnd(p: *Parser) ParseError!*Expr {
        var l = try p.parseIn();
        while (p.tok.t == .and_and) {
            try p.advance();
            try p.skipNewlines();
            const r = try p.parseIn();
            l = try p.node(.{ .and_ = .{ .l = l, .r = r } });
        }
        return l;
    }

    fn parseIn(p: *Parser) ParseError!*Expr {
        var l = try p.parseMatch();
        while (p.tok.t == .kw_in) {
            try p.advance();
            if (p.tok.t != .name) return p.syntax();
            const arr = try p.arrRef(p.tok.text);
            try p.advance();
            const subs: []*Expr = if (l.* == .group) l.group else blk: {
                const one = try p.arena.alloc(*Expr, 1);
                one[0] = l;
                break :blk one;
            };
            l = try p.node(.{ .in_ = .{ .subs = subs, .arr = arr } });
            // gawk reads `k in a == 1` as `(k in a) == 1`
            if (p.cmpOp()) |op| {
                try p.advance();
                const r = try p.parseConcat();
                l = try p.node(.{ .cmp = .{ .op = op, .l = l, .r = r } });
            }
        }
        return l;
    }

    fn parseMatch(p: *Parser) ParseError!*Expr {
        var l = try p.parseCmp();
        while (p.tok.t == .tilde or p.tok.t == .nomatch) {
            const negate = p.tok.t == .nomatch;
            try p.advance();
            const r = try p.parseCmp();
            l = try p.node(.{ .match = .{ .negate = negate, .l = l, .r = r } });
        }
        return l;
    }

    fn cmpOp(p: *Parser) ?CmpOp {
        return switch (p.tok.t) {
            .lt => .lt,
            .le => .le,
            .eq => .eq,
            .ne => .ne,
            .ge => .ge,
            .gt => if (p.no_gt) null else .gt,
            else => null,
        };
    }

    fn parseCmp(p: *Parser) ParseError!*Expr {
        const l = try p.parseConcat();
        if (p.cmpOp()) |op| {
            try p.advance();
            const r = try p.parseConcat();
            if (p.cmpOp() != null) return p.syntax();
            return p.node(.{ .cmp = .{ .op = op, .l = l, .r = r } });
        }
        return l;
    }

    fn startsOperand(p: *Parser) bool {
        return switch (p.tok.t) {
            .number, .string, .name, .func_name, .builtin, .dollar, .lparen, .incr, .decr, .not => true,
            else => false,
        };
    }

    pub fn parseConcat(p: *Parser) ParseError!*Expr {
        var l = try p.parseAdd();
        while (true) {
            while (p.startsOperand()) {
                const r = try p.parseAdd();
                l = try p.node(.{ .concat = .{ .l = l, .r = r } });
            }
            if (p.tok.t == .pipe) {
                const n = try p.peek();
                if (n.t == .kw_getline) {
                    try p.advance();
                    try p.advance();
                    const lhs = try p.getlineTarget();
                    l = try p.node(.{ .getline = .{ .kind = .cmd, .lhs = lhs, .src = l } });
                    continue;
                }
            }
            return l;
        }
    }

    fn parseAdd(p: *Parser) ParseError!*Expr {
        var l = try p.parseMul();
        while (p.tok.t == .plus or p.tok.t == .minus) {
            const op: ArOp = if (p.tok.t == .plus) .add else .sub;
            try p.advance();
            const r = try p.parseMul();
            l = try p.node(.{ .arith = .{ .op = op, .l = l, .r = r } });
        }
        return l;
    }

    fn parseMul(p: *Parser) ParseError!*Expr {
        var l = try p.parseUnary();
        while (p.tok.t == .star or p.tok.t == .slash or p.tok.t == .percent) {
            const op: ArOp = switch (p.tok.t) {
                .star => .mul,
                .slash => .div,
                else => .mod,
            };
            const line = p.tok.line;
            try p.advance();
            const r = try p.parseUnary();
            if (op != .mul and constValue(l) != null and constValue(r) != null and constValue(r).? == 0) {
                return p.lx.fail(line, "error: division by zero attempted", .{});
            }
            l = try p.node(.{ .arith = .{ .op = op, .l = l, .r = r } });
        }
        return l;
    }

    /// The value of an expression made of numbers only, as gawk folds
    /// it while reading the program.
    fn constValue(e: *Expr) ?f64 {
        return switch (e.*) {
            .num => |n| n,
            .neg => |x| if (constValue(x)) |v| -v else null,
            .pos => |x| constValue(x),
            .arith => |a| blk: {
                const l = constValue(a.l) orelse break :blk null;
                const r = constValue(a.r) orelse break :blk null;
                break :blk switch (a.op) {
                    .add => l + r,
                    .sub => l - r,
                    .mul => l * r,
                    .div => if (r == 0) null else l / r,
                    .mod => if (r == 0) null else @rem(l, r),
                    .pow => val.power(l, r),
                };
            },
            else => null,
        };
    }

    fn parseUnary(p: *Parser) ParseError!*Expr {
        try p.enter();
        defer p.depth -= 1;
        switch (p.tok.t) {
            .not => {
                try p.advance();
                return p.node(.{ .not = try p.parseUnary() });
            },
            .minus => {
                try p.advance();
                return p.node(.{ .neg = try p.parseUnary() });
            },
            .plus => {
                try p.advance();
                return p.node(.{ .pos = try p.parseUnary() });
            },
            else => return p.parsePow(),
        }
    }

    fn parsePow(p: *Parser) ParseError!*Expr {
        const base = try p.parsePostfix();
        if (p.tok.t == .caret) {
            try p.advance();
            const e = try p.parseUnary();
            return p.node(.{ .arith = .{ .op = .pow, .l = base, .r = e } });
        }
        return base;
    }

    fn parsePostfix(p: *Parser) ParseError!*Expr {
        const e = try p.parsePrimary();
        if (isLvalue(e) and (p.tok.t == .incr or p.tok.t == .decr)) {
            const delta: f64 = if (p.tok.t == .incr) 1 else -1;
            try p.advance();
            return p.node(.{ .incdec = .{ .lhs = e, .delta = delta, .post = true } });
        }
        return e;
    }

    fn parseArgs(p: *Parser) ParseError![]*Expr {
        // after `(`, up to and including `)`
        const save = p.no_gt;
        p.no_gt = false;
        defer p.no_gt = save;
        var args: std.ArrayList(*Expr) = .empty;
        try p.skipNewlines();
        if (p.tok.t == .rparen) {
            try p.advance();
            return args.items;
        }
        while (true) {
            try args.append(p.arena, try p.parseExpr());
            try p.skipNewlines();
            if (p.tok.t == .comma) {
                try p.advance();
                try p.skipNewlines();
                continue;
            }
            break;
        }
        try p.expect(.rparen);
        return args.items;
    }

    /// After `getline`: an optional variable to read into.
    fn getlineTarget(p: *Parser) ParseError!?*Expr {
        switch (p.tok.t) {
            .dollar => return try p.parsePrimary(),
            .name => return try p.parsePrimary(),
            else => return null,
        }
    }

    fn regexNode(p: *Parser, src: []const u8, line: u32) ParseError!*Expr {
        const re = awk_re.compile(p.arena, src) catch |e| {
            return p.lx.fail(line, "{s}: /{s}/", .{ @import("regex.zig").errorText(e), src });
        };
        const lit = try p.arena.create(RegexLit);
        lit.* = .{ .src = src, .re = re };
        return p.node(.{ .regex = lit });
    }

    fn parsePrimary(p: *Parser) ParseError!*Expr {
        const t = p.tok;
        switch (t.t) {
            .number => {
                try p.advance();
                return p.node(.{ .num = t.num });
            },
            .string => {
                try p.advance();
                return p.node(.{ .str = try val.literalStr(p.arena, t.text) });
            },
            .slash, .div_assign => {
                const r = try p.lx.regexAfter(t);
                try p.advance();
                return p.regexNode(r.text, t.line);
            },
            .lparen => {
                try p.advance();
                const save = p.no_gt;
                p.no_gt = false;
                defer p.no_gt = save;
                try p.skipNewlines();
                const first = try p.parseExpr();
                try p.skipNewlines();
                if (p.tok.t == .comma) {
                    var list: std.ArrayList(*Expr) = .empty;
                    try list.append(p.arena, first);
                    while (p.tok.t == .comma) {
                        try p.advance();
                        try p.skipNewlines();
                        try list.append(p.arena, try p.parseExpr());
                        try p.skipNewlines();
                    }
                    try p.expect(.rparen);
                    return p.node(.{ .group = list.items });
                }
                try p.expect(.rparen);
                return first;
            },
            .dollar => {
                try p.advance();
                switch (p.tok.t) {
                    .incr, .decr => {
                        const inner = try p.parsePrimary();
                        return p.node(.{ .field = inner });
                    },
                    .minus => {
                        try p.advance();
                        const inner = try p.parsePrimary();
                        return p.node(.{ .field = try p.node(.{ .neg = inner }) });
                    },
                    .plus => {
                        try p.advance();
                        return p.node(.{ .field = try p.parsePrimary() });
                    },
                    .not => {
                        try p.advance();
                        const inner = try p.parsePrimary();
                        return p.node(.{ .field = try p.node(.{ .not = inner }) });
                    },
                    else => return p.node(.{ .field = try p.parsePrimary() }),
                }
            },
            .incr, .decr => {
                const delta: f64 = if (t.t == .incr) 1 else -1;
                try p.advance();
                const target = try p.parsePrimary();
                if (!isLvalue(target)) return p.syntax();
                return p.node(.{ .incdec = .{ .lhs = target, .delta = delta, .post = false } });
            },
            .name => {
                try p.advance();
                if (p.tok.t == .lbracket) {
                    try p.advance();
                    const subs = try p.parseSubs();
                    return p.node(.{ .index = .{ .arr = try p.arrRef(t.text), .subs = subs } });
                }
                return p.varNode(t.text);
            },
            .func_name => {
                try p.advance();
                try p.expect(.lparen);
                const args = try p.parseArgs();
                for (args) |a| if (a.* == .regex) p.ctx.warn("{s}:{d}: warning: regexp constant `/{s}/' as function argument; it is evaluated as a match against $0", .{ p.lx.origin, t.line, a.regex.src });
                const id = try p.funcId(t.text);
                return p.node(.{ .call = .{ .func = id, .args = args } });
            },
            .builtin => return p.parseBuiltin(),
            .kw_getline => {
                try p.advance();
                const lhs = try p.getlineTarget();
                if (p.tok.t == .lt) {
                    try p.advance();
                    const src = try p.parsePrimary();
                    return p.node(.{ .getline = .{ .kind = .file, .lhs = lhs, .src = src } });
                }
                return p.node(.{ .getline = .{ .kind = .plain, .lhs = lhs, .src = null } });
            },
            else => return p.syntax(),
        }
    }

    const Arity = struct { id: Builtin, min: usize, max: usize };

    fn builtinInfo(name: []const u8) ?Arity {
        const table = [_]struct { []const u8, Arity }{
            .{ "length", .{ .id = .length, .min = 0, .max = 1 } },
            .{ "substr", .{ .id = .substr, .min = 2, .max = 3 } },
            .{ "index", .{ .id = .index, .min = 2, .max = 2 } },
            .{ "split", .{ .id = .split, .min = 2, .max = 3 } },
            .{ "sub", .{ .id = .sub, .min = 2, .max = 3 } },
            .{ "gsub", .{ .id = .gsub, .min = 2, .max = 3 } },
            .{ "match", .{ .id = .match, .min = 2, .max = 3 } },
            .{ "sprintf", .{ .id = .sprintf, .min = 1, .max = 1 << 20 } },
            .{ "sin", .{ .id = .sin, .min = 1, .max = 1 } },
            .{ "cos", .{ .id = .cos, .min = 1, .max = 1 } },
            .{ "atan2", .{ .id = .atan2, .min = 2, .max = 2 } },
            .{ "exp", .{ .id = .exp, .min = 1, .max = 1 } },
            .{ "log", .{ .id = .log, .min = 1, .max = 1 } },
            .{ "sqrt", .{ .id = .sqrt, .min = 1, .max = 1 } },
            .{ "int", .{ .id = .int, .min = 1, .max = 1 } },
            .{ "rand", .{ .id = .rand, .min = 0, .max = 0 } },
            .{ "srand", .{ .id = .srand, .min = 0, .max = 1 } },
            .{ "tolower", .{ .id = .tolower, .min = 1, .max = 1 } },
            .{ "toupper", .{ .id = .toupper, .min = 1, .max = 1 } },
            .{ "system", .{ .id = .system, .min = 1, .max = 1 } },
            .{ "close", .{ .id = .close, .min = 1, .max = 1 } },
            .{ "fflush", .{ .id = .fflush, .min = 0, .max = 1 } },
            .{ "gensub", .{ .id = .gensub, .min = 3, .max = 4 } },
            .{ "systime", .{ .id = .systime, .min = 0, .max = 0 } },
            .{ "strtonum", .{ .id = .strtonum, .min = 1, .max = 1 } },
            .{ "and", .{ .id = .and_, .min = 2, .max = 1 << 20 } },
            .{ "or", .{ .id = .or_, .min = 2, .max = 1 << 20 } },
            .{ "xor", .{ .id = .xor_, .min = 2, .max = 1 << 20 } },
            .{ "lshift", .{ .id = .lshift, .min = 2, .max = 2 } },
            .{ "rshift", .{ .id = .rshift, .min = 2, .max = 2 } },
            .{ "compl", .{ .id = .compl, .min = 1, .max = 1 } },
            .{ "strftime", .{ .id = .strftime, .min = 0, .max = 3 } },
            .{ "mktime", .{ .id = .mktime, .min = 1, .max = 2 } },
            .{ "asort", .{ .id = .asort, .min = 1, .max = 3 } },
            .{ "asorti", .{ .id = .asorti, .min = 1, .max = 3 } },
            .{ "isarray", .{ .id = .isarray, .min = 1, .max = 1 } },
            .{ "typeof", .{ .id = .typeof, .min = 1, .max = 1 } },
        };
        for (table) |e| if (std.mem.eql(u8, e[0], name)) return e[1];
        return null;
    }

    fn refOf(e: *const Expr) ?ArrRef {
        return switch (e.*) {
            .var_g => |i| .{ .local = false, .idx = i },
            .var_l => |i| .{ .local = true, .idx = i },
            else => null,
        };
    }

    fn parseBuiltin(p: *Parser) ParseError!*Expr {
        const t = p.tok;
        const info = builtinInfo(t.text) orelse
            return p.fail("function `{s}' is a gawk extension that this awk does not have", .{t.text});
        try p.advance();
        var args: []*Expr = &.{};
        if (p.tok.t == .lparen) {
            try p.advance();
            args = try p.parseArgs();
        } else if (info.id != .length) {
            return p.syntax();
        }
        if (args.len < info.min or args.len > info.max) {
            return p.lx.fail(t.line, "function `{s}' called with {d} arguments", .{ t.text, args.len });
        }
        var arr: ?ArrRef = null;
        var arr2: ?ArrRef = null;
        if (info.id == .asort or info.id == .asorti) {
            if (args.len == 3) return p.lx.fail(t.line, "{s}: the third argument (a sorting rule) is not supported by this awk", .{t.text});
            arr = refOf(args[0]) orelse return p.lx.fail(t.line, "{s}: first argument must be an array", .{t.text});
            if (args.len > 1) arr2 = refOf(args[1]) orelse return p.lx.fail(t.line, "{s}: second argument must be an array", .{t.text});
        }
        if (info.id == .isarray or info.id == .typeof) arr = refOf(args[0]);
        if (info.id == .match and args.len == 3) {
            switch (args[2].*) {
                .var_g => |i| arr = .{ .local = false, .idx = i },
                .var_l => |i| arr = .{ .local = true, .idx = i },
                else => return p.lx.fail(t.line, "match: third argument must be an array", .{}),
            }
        }
        if (info.id == .split) {
            switch (args[1].*) {
                .var_g => |i| arr = .{ .local = false, .idx = i },
                .var_l => |i| arr = .{ .local = true, .idx = i },
                else => return p.lx.fail(t.line, "split: second argument must be an array", .{}),
            }
        }
        return p.node(.{ .builtin = .{ .id = info.id, .args = args, .arr = arr, .arr2 = arr2 } });
    }
};

/// Parses `src`; the tree lives in `arena`. A syntax error is reported
/// on `ctx.err` and is `error.Syntax`.
pub fn parse(arena: Allocator, ctx: *applet.Ctx, src: []const u8, origin: []const u8) ParseError!Program {
    var p = try Parser.init(arena, ctx, src, origin);
    return p.parseProgram();
}

const testing = std.testing;

fn testCtx(arena: Allocator, tmp: *testing.TmpDir, out: *std.Io.Writer.Allocating, err: *std.Io.Writer.Allocating, env: *std.process.Environ.Map, in: *std.Io.Reader) applet.Ctx {
    return .{ .io = testing.io, .arena = arena, .env = env, .name = "awk", .in = in, .out = &out.writer, .err = &err.writer, .cwd = tmp.dir };
}

test "a program's items, functions and ranges" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var env: std.process.Environ.Map = .init(arena);
    var in: std.Io.Reader = .fixed("");
    var out: std.Io.Writer.Allocating = .init(arena);
    var err: std.Io.Writer.Allocating = .init(arena);
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    var ctx = testCtx(arena, &tmp, &out, &err, &env, &in);
    const prog = try parse(arena, &ctx, "BEGIN { x = 1 }\nfunction f(a, b) { return a + b }\n/a/,/b/ { print f(1, 2) }\nEND { print x }\n$1 > 2\n", "cmd. line");
    try testing.expectEqual(@as(usize, 1), prog.begins.len);
    try testing.expectEqual(@as(usize, 1), prog.ends.len);
    try testing.expectEqual(@as(usize, 2), prog.rules.len);
    try testing.expectEqual(@as(u32, 2), prog.funcs[0].nparams);
    try testing.expectEqual(@as(u32, 1), prog.n_ranges);
    try testing.expect(prog.rules[0].pattern == .range);
    try testing.expect(prog.rules[1].action == null);
}

test "precedence: unary minus below power, concatenation below addition, not above match" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var env: std.process.Environ.Map = .init(arena);
    var in: std.Io.Reader = .fixed("");
    var out: std.Io.Writer.Allocating = .init(arena);
    var err: std.Io.Writer.Allocating = .init(arena);
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    var ctx = testCtx(arena, &tmp, &out, &err, &env, &in);
    var p = try Parser.init(arena, &ctx, "-2 ^ 2", "cmd. line");
    const e1 = try p.parseExpr();
    try testing.expect(e1.* == .neg);
    try testing.expect(e1.neg.* == .arith);
    var q = try Parser.init(arena, &ctx, "1 2 + 3", "cmd. line");
    const e2 = try q.parseExpr();
    try testing.expect(e2.* == .concat);
    try testing.expect(e2.concat.r.* == .arith);
    var r = try Parser.init(arena, &ctx, "!x ~ y", "cmd. line");
    const e3 = try r.parseExpr();
    try testing.expect(e3.* == .match);
    try testing.expect(e3.match.l.* == .not);
}

test "syntax errors name the line" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var env: std.process.Environ.Map = .init(arena);
    var in: std.Io.Reader = .fixed("");
    var out: std.Io.Writer.Allocating = .init(arena);
    var err: std.Io.Writer.Allocating = .init(arena);
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    var ctx = testCtx(arena, &tmp, &out, &err, &env, &in);
    try testing.expectError(error.Syntax, parse(arena, &ctx, "BEGIN {\n  x = \n}\n", "cmd. line"));
    try testing.expect(std.mem.indexOf(u8, err.written(), "cmd. line:3") != null);
    try testing.expectError(error.Syntax, parse(arena, &ctx, "BEGIN { break }", "cmd. line"));
    try testing.expectError(error.Syntax, parse(arena, &ctx, "BEGIN { print strftime2(1) }", "cmd. line"));
    try testing.expectError(error.Syntax, parse(arena, &ctx, "BEGIN { x = 1 / 0 }", "cmd. line"));
    try testing.expectError(error.Syntax, parse(arena, &ctx, "{ print RT }", "cmd. line"));
    var deep: std.ArrayList(u8) = .empty;
    try deep.appendSlice(arena, "BEGIN { x = ");
    try deep.appendNTimes(arena, '(', 400);
    try deep.append(arena, '1');
    try deep.appendNTimes(arena, ')', 400);
    try deep.appendSlice(arena, " }");
    try testing.expectError(error.Syntax, parse(arena, &ctx, deep.items, "cmd. line"));
    var chain: std.ArrayList(u8) = .empty;
    try chain.appendSlice(arena, "BEGIN { x = ");
    for (0..400) |_| try chain.appendSlice(arena, "- ");
    try chain.appendSlice(arena, "1 }");
    try testing.expectError(error.Syntax, parse(arena, &ctx, chain.items, "cmd. line"));
}
