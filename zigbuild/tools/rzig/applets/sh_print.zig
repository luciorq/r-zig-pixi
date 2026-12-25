//! The syntax tree written out as text, the way bash writes a command: for
//! `declare -f NAME`, `type NAME` of a function, `export -f` and BASH_COMMAND.
//!
//! The words come back as they were written (quotes, `$(...)`, backquotes and
//! `${...}` forms are kept; `$'...'` comes back as the string it made), the layout
//! is bash's: a function is `NAME () ` and `{ ` on lines of their own, the body
//! indented by four spaces with `;` after every command but the last of a body,
//! `if COND; then`, `for NAME in WORDS;` then `do` on its own line, `while COND; do`,
//! `case WORD in ` with each arm's patterns joined by ` | ` and `;;` on a line of its
//! own, a redirection as `> file` and `2>&1`. An `elif` comes back as an `else` with an
//! `if` in it (bash's tree has no elif). What is not reproduced: comments (bash drops
//! them too), the here-document of a command inside `$( )`, the spacing of an
//! arithmetic expression (kept as written), and `coproc`.
//!
//! BASH_COMMAND is the one command's text: a simple command in full, a compound command
//! by its first line (`for i in 1 2`, `case x in`, `[[ ... ]]`, `(( ... ))`).
const std = @import("std");
const Allocator = std.mem.Allocator;
const parse = @import("sh_parse.zig");

const P = struct {
    arena: Allocator,
    o: std.ArrayList(u8) = .empty,

    fn w(p: *P, s: []const u8) Allocator.Error!void {
        try p.o.appendSlice(p.arena, s);
    }

    fn ind(p: *P, n: usize) Allocator.Error!void {
        try p.o.appendNTimes(p.arena, ' ', n);
    }

    // ---- words ----

    fn parts(p: *P, ps: []const parse.Part) Allocator.Error!void {
        for (ps) |x| try p.part(x);
    }

    fn part(p: *P, x: parse.Part) Allocator.Error!void {
        switch (x) {
            .lit => |t| try p.w(t),
            .squote => |t| {
                try p.w("'");
                try p.w(t);
                try p.w("'");
            },
            .esc => |c| {
                try p.w("\\");
                try p.o.append(p.arena, c);
            },
            .dquote => |ps| {
                try p.w("\"");
                for (ps) |y| switch (y) {
                    // the characters that a backslash kept as text in double quotes
                    .lit => |t| for (t) |c| {
                        if (c == '\\' or c == '"' or c == '$' or c == '`') try p.o.append(p.arena, '\\');
                        try p.o.append(p.arena, c);
                    },
                    else => try p.part(y),
                };
                try p.w("\"");
            },
            .param => |pr| try p.param(pr),
            .cmdsub => |c| {
                try p.w("$(");
                try p.w(c.raw);
                try p.w(")");
            },
            .backq => |c| {
                try p.w("`");
                try p.w(c.raw);
                try p.w("`");
            },
            .arith => |a| {
                try p.w("$((");
                try p.parts(a.parts);
                try p.w("))");
            },
            .tilde => |u| {
                try p.w("~");
                try p.w(u);
            },
            .procsub => |ps| {
                try p.w(if (ps.out) ">(" else "<(");
                try p.w(ps.raw);
                try p.w(")");
            },
            .array => |lit| {
                try p.w("(");
                for (lit.elems, 0..) |e, i| {
                    if (i > 0) try p.w(" ");
                    if (e.key) |k| {
                        try p.w("[");
                        try p.parts(k);
                        try p.w(if (e.append) "]+=" else "]=");
                    }
                    try p.parts(e.value.parts);
                }
                try p.w(")");
            },
            .extglob => |t| try p.w(t),
        }
    }

    fn param(p: *P, pr: parse.Param) Allocator.Error!void {
        if (pr.op == .plain and pr.bare and !pr.bang and pr.index == null) {
            try p.w("$");
            try p.w(pr.name);
            return;
        }
        try p.w("${");
        if (pr.bang) try p.w("!");
        if (pr.op == .length) try p.w("#");
        try p.w(pr.name);
        if (pr.op == .names) {
            try p.o.append(p.arena, pr.modifier);
            try p.w("}");
            return;
        }
        if (pr.index) |ix| {
            try p.w("[");
            try p.parts(ix);
            try p.w("]");
        }
        const colon: []const u8 = if (pr.colon) ":" else "";
        switch (pr.op) {
            .plain, .length, .bad, .names => {},
            .default => {
                try p.w(colon);
                try p.w("-");
                try p.parts(pr.word);
            },
            .assign => {
                try p.w(colon);
                try p.w("=");
                try p.parts(pr.word);
            },
            .err => {
                try p.w(colon);
                try p.w("?");
                try p.parts(pr.word);
            },
            .alt => {
                try p.w(colon);
                try p.w("+");
                try p.parts(pr.word);
            },
            .suffix => {
                try p.w("%");
                try p.parts(pr.word);
            },
            .suffix_long => {
                try p.w("%%");
                try p.parts(pr.word);
            },
            .prefix => {
                try p.w("#");
                try p.parts(pr.word);
            },
            .prefix_long => {
                try p.w("##");
                try p.parts(pr.word);
            },
            .substr => {
                try p.w(":");
                try p.parts(pr.word);
                if (pr.colon) {
                    try p.w(":");
                    try p.parts(pr.word2);
                }
            },
            .replace, .replace_all, .replace_prefix, .replace_suffix => {
                try p.w(switch (pr.op) {
                    .replace => "/",
                    .replace_all => "//",
                    .replace_prefix => "/#",
                    else => "/%",
                });
                try p.parts(pr.word);
                try p.w("/");
                try p.parts(pr.word2);
            },
            .upper_first, .upper_all, .lower_first, .lower_all => {
                try p.w(switch (pr.op) {
                    .upper_first => "^",
                    .upper_all => "^^",
                    .lower_first => ",",
                    else => ",,",
                });
                try p.parts(pr.word);
            },
            .transform => {
                try p.w("@");
                try p.o.append(p.arena, pr.modifier);
            },
        }
        try p.w("}");
    }

    fn word(p: *P, wd: parse.Word) Allocator.Error!void {
        try p.parts(wd.parts);
    }

    // ---- simple commands and redirections ----

    fn redir(p: *P, r: parse.Redirect) Allocator.Error!void {
        if (r.fd_var) |v| {
            try p.w("{");
            try p.w(v);
            try p.w("}");
        } else if (r.fd) |fd| try p.o.print(p.arena, "{d}", .{fd});
        if (r.both) {
            try p.w(if (r.op == .append) "&>>" else "&>");
        } else try p.w(switch (r.op) {
            .in => "<",
            .out => ">",
            .append => ">>",
            .clobber => ">|",
            .rw => "<>",
            .dup_in => "<&",
            .dup_out => ">&",
            .heredoc => "<<",
            .heredoc_strip => "<<-",
            .here_string => "<<<",
        });
        switch (r.op) {
            .dup_in, .dup_out => {},
            .heredoc, .heredoc_strip => {
                if (r.doc) |d| try p.w(d.delim);
                return;
            },
            else => try p.w(" "),
        }
        try p.word(r.target);
    }

    fn redirs(p: *P, rs: []const parse.Redirect) Allocator.Error!void {
        for (rs) |r| {
            try p.w(" ");
            try p.redir(r);
        }
    }

    fn assign(p: *P, a: parse.Assign) Allocator.Error!void {
        try p.w(a.name);
        if (a.index) |ix| {
            try p.w("[");
            try p.parts(ix);
            try p.w("]");
        }
        try p.w(if (a.append) "+=" else "=");
        try p.word(a.value);
    }

    fn simple(p: *P, s: parse.Simple, rs: []const parse.Redirect) Allocator.Error!void {
        var first = true;
        for (s.assigns) |a| {
            if (!first) try p.w(" ");
            first = false;
            try p.assign(a);
        }
        for (s.words) |wd| {
            if (!first) try p.w(" ");
            first = false;
            try p.word(wd);
        }
        try p.redirs(rs);
    }

    /// The bodies of the here-documents of a command, printed after it.
    fn heredocs(p: *P, rs: []const parse.Redirect) Allocator.Error!bool {
        var any = false;
        for (rs) |r| if ((r.op == .heredoc or r.op == .heredoc_strip)) if (r.doc) |d| {
            any = true;
            try p.w("\n");
            try p.parts(d.body);
            try p.w(d.delim);
        };
        return any;
    }

    // ---- conditions of [[ ]] ----

    fn cond(p: *P, c: *const parse.Cond) Allocator.Error!void {
        switch (c.*) {
            .word => |wd| try p.word(wd),
            .unary => |u| {
                try p.o.append(p.arena, '-');
                try p.o.append(p.arena, u.op);
                try p.w(" ");
                try p.word(u.arg);
            },
            .binary => |b| {
                try p.word(b.lhs);
                try p.w(switch (b.op) {
                    .eq => " == ",
                    .ne => " != ",
                    .match => " =~ ",
                    .lt => " < ",
                    .gt => " > ",
                    .int_eq => " -eq ",
                    .int_ne => " -ne ",
                    .int_lt => " -lt ",
                    .int_le => " -le ",
                    .int_gt => " -gt ",
                    .int_ge => " -ge ",
                    .nt => " -nt ",
                    .ot => " -ot ",
                    .ef => " -ef ",
                });
                try p.word(b.rhs);
            },
            .not => |n| {
                try p.w("! ");
                try p.cond(n);
            },
            .both => |b| {
                try p.cond(b[0]);
                try p.w(" && ");
                try p.cond(b[1]);
            },
            .either => |b| {
                try p.cond(b[0]);
                try p.w(" || ");
                try p.cond(b[1]);
            },
            .group => |g| {
                try p.w("( ");
                try p.cond(g);
                try p.w(" )");
            },
        }
    }

    // ---- lists and compound commands ----

    fn pipeline(p: *P, pl: parse.Pipeline, n: usize) anyerror!void {
        if (pl.timed) try p.w(if (pl.time_posix) "time -p " else "time ");
        if (pl.negate) try p.w("! ");
        for (pl.cmds, 0..) |c, i| {
            if (i > 0) try p.w(" | ");
            try p.command(c, n);
        }
    }

    fn andOr(p: *P, ao: parse.AndOr, n: usize) anyerror!void {
        try p.pipeline(ao.first, n);
        for (ao.rest) |t| {
            try p.w(if (t.op == .and_if) " && " else " || ");
            try p.pipeline(t.pipeline, n);
        }
    }

    /// The items on one line, `; ` between (a condition).
    fn inline_list(p: *P, l: parse.List, n: usize) anyerror!void {
        for (l, 0..) |it, i| {
            if (i > 0) try p.w("; ");
            try p.andOr(it.and_or, n);
            if (it.background) try p.w(" &");
        }
    }

    /// The items of a body, a line each at indent `n`; every item ends with `;` but the
    /// last, which does when `trailing`. Each line ends with a newline.
    fn lines(p: *P, l: parse.List, n: usize, trailing: bool) anyerror!void {
        var after_bg = false;
        for (l, 0..) |it, i| {
            const last = i + 1 == l.len;
            if (after_bg) try p.w(" ") else try p.ind(n);
            after_bg = false;
            try p.andOr(it.and_or, n);
            if (it.background) {
                try p.w(" &");
                if (!last) {
                    // bash puts the next command on the same line
                    after_bg = true;
                    continue;
                }
            }
            const has_doc = blk: {
                var any = false;
                for (it.and_or.first.cmds) |c| for (c.redirs) |r| if (r.op == .heredoc or r.op == .heredoc_strip) {
                    any = true;
                };
                break :blk any;
            };
            if (has_doc) {
                for (it.and_or.first.cmds) |c| _ = try p.heredocs(c.redirs);
                try p.w("\n\n");
                continue;
            }
            if (!last or trailing) try p.w(";");
            try p.w("\n");
        }
    }

    fn command(p: *P, c: *const parse.Command, n: usize) anyerror!void {
        switch (c.body) {
            .simple => |s| try p.simple(s, c.redirs),
            .group => |l| {
                try p.w("{ \n");
                try p.lines(l, n + 4, false);
                try p.ind(n);
                try p.w("}");
                try p.redirs(c.redirs);
            },
            .subshell => |l| {
                try p.w("( ");
                for (l, 0..) |it, i| {
                    if (i > 0) {
                        try p.w(";\n");
                        try p.ind(n);
                    }
                    try p.andOr(it.and_or, n);
                    if (it.background) try p.w(" &");
                }
                try p.w(" )");
                try p.redirs(c.redirs);
            },
            .if_cmd => |c2| {
                try p.ifChain(c2.branches, c2.else_body, n);
                try p.redirs(c.redirs);
            },
            .loop => |lp| {
                try p.w(if (lp.until) "until " else "while ");
                try p.inline_list(lp.cond, n);
                try p.w("; do\n");
                try p.lines(lp.body, n + 4, true);
                try p.ind(n);
                try p.w("done");
                try p.redirs(c.redirs);
            },
            .for_cmd => |f| {
                try p.forHead("for", f);
                try p.w(";\n");
                try p.ind(n);
                try p.w("do\n");
                try p.lines(f.body, n + 4, true);
                try p.ind(n);
                try p.w("done");
                try p.redirs(c.redirs);
            },
            .select_cmd => |f| {
                try p.forHead("select", f);
                try p.w(";\n");
                try p.ind(n);
                try p.w("do\n");
                try p.lines(f.body, n + 4, true);
                try p.ind(n);
                try p.w("done");
                try p.redirs(c.redirs);
            },
            .case_cmd => |cs| {
                try p.w("case ");
                try p.word(cs.word);
                try p.w(" in \n");
                for (cs.arms) |arm| {
                    try p.ind(n + 4);
                    for (arm.patterns, 0..) |pw, i| {
                        if (i > 0) try p.w(" | ");
                        try p.word(pw);
                    }
                    try p.w(")\n");
                    if (arm.body.len == 0) try p.w("\n") else try p.lines(arm.body, n + 8, false);
                    try p.ind(n + 4);
                    try p.w(switch (arm.end) {
                        .stop => ";;\n",
                        .fall => ";&\n",
                        .test_next => ";;&\n",
                    });
                }
                try p.ind(n);
                try p.w("esac");
                try p.redirs(c.redirs);
            },
            .func => |f| {
                try p.w("function ");
                try p.w(f.name);
                try p.w(" () \n");
                try p.ind(n);
                try p.command(f.body, n);
            },
            .dbracket => |cd| {
                try p.w("[[ ");
                try p.cond(cd);
                try p.w(" ]]");
                try p.redirs(c.redirs);
            },
            .arith_cmd => |a| {
                try p.w("((");
                try p.parts(a.parts);
                try p.w("))");
                try p.redirs(c.redirs);
            },
            .for_arith => |f| {
                try p.w("for ((");
                try p.parts(f.init);
                try p.w("; ");
                try p.parts(f.cond);
                try p.w("; ");
                try p.parts(f.step);
                try p.w("))\n");
                try p.ind(n);
                try p.w("do\n");
                try p.lines(f.body, n + 4, true);
                try p.ind(n);
                try p.w("done");
                try p.redirs(c.redirs);
            },
            .coproc => |cp| {
                try p.w("coproc ");
                if (cp.name) |nm| {
                    try p.w(nm);
                    try p.w(" ");
                }
                try p.command(cp.body, n);
            },
        }
    }

    fn forHead(p: *P, kw: []const u8, f: parse.For) Allocator.Error!void {
        try p.w(kw);
        try p.w(" ");
        try p.w(f.name);
        try p.w(" in ");
        if (f.words) |ws| {
            for (ws, 0..) |wd, i| {
                if (i > 0) try p.w(" ");
                try p.word(wd);
            }
        } else try p.w("\"$@\"");
    }

    fn ifChain(p: *P, branches: []const parse.Branch, else_body: ?parse.List, n: usize) anyerror!void {
        try p.w("if ");
        try p.inline_list(branches[0].cond, n);
        try p.w("; then\n");
        try p.lines(branches[0].body, n + 4, true);
        if (branches.len > 1) {
            // an elif is an else with an if inside
            try p.ind(n);
            try p.w("else\n");
            try p.ind(n + 4);
            try p.ifChain(branches[1..], else_body, n + 4);
            try p.w(";\n");
        } else if (else_body) |eb| {
            try p.ind(n);
            try p.w("else\n");
            try p.lines(eb, n + 4, true);
        }
        try p.ind(n);
        try p.w("fi");
    }
};

/// The text of one command for BASH_COMMAND.
pub fn commandText(arena: Allocator, c: *const parse.Command) Allocator.Error![]const u8 {
    var p: P = .{ .arena = arena };
    switch (c.body) {
        .simple => |s| p.simple(s, c.redirs) catch return error.OutOfMemory,
        .for_cmd => |f| p.forHead("for", f) catch return error.OutOfMemory,
        .select_cmd => |f| p.forHead("select", f) catch return error.OutOfMemory,
        .case_cmd => |cs| {
            try p.w("case ");
            try p.word(cs.word);
            try p.w(" in ");
        },
        .for_arith => |f| {
            try p.w("for ((");
            try p.parts(f.init);
            try p.w("; ");
            try p.parts(f.cond);
            try p.w("; ");
            try p.parts(f.step);
            try p.w("))");
        },
        else => p.command(c, 0) catch return error.OutOfMemory,
    }
    return p.o.items;
}

/// A function as `declare -f` writes it (`name () `, `{ `, the body, `}`), with no
/// trailing newline.
pub fn funcText(arena: Allocator, name: []const u8, body: *const parse.Command) Allocator.Error![]const u8 {
    var p: P = .{ .arena = arena };
    try p.w(name);
    try p.w(" () \n");
    p.command(body, 0) catch return error.OutOfMemory;
    return p.o.items;
}

/// The value of the environment variable that carries an exported function to
/// another bash: `() {  body` and a closing brace.
pub fn exportText(arena: Allocator, body: *const parse.Command) Allocator.Error![]const u8 {
    var p: P = .{ .arena = arena };
    try p.w("() ");
    switch (body.body) {
        .group => |l| {
            try p.w("{  ");
            for (l, 0..) |it, i| {
                if (i > 0) try p.w(";\n");
                p.andOr(it.and_or, 0) catch return error.OutOfMemory;
                if (it.background) try p.w(" &");
            }
            try p.w("\n}");
        },
        else => p.command(body, 0) catch return error.OutOfMemory,
    }
    return p.o.items;
}

/// A job's command as `jobs` shows it: the and-or list.
pub fn andOrText(arena: Allocator, ao: parse.AndOr) Allocator.Error![]const u8 {
    var p: P = .{ .arena = arena };
    p.andOr(ao, 0) catch return error.OutOfMemory;
    return p.o.items;
}

/// The text of parts as written (a section of an arithmetic for).
pub fn partsText(arena: Allocator, ps: []const parse.Part) Allocator.Error![]const u8 {
    var p: P = .{ .arena = arena };
    try p.parts(ps);
    return p.o.items;
}
