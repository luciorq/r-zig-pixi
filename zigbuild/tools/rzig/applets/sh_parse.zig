//! The shell's parser: POSIX.1-2024 XCU 2.10's grammar (with dash's
//! leniencies) into a syntax tree for the executor, one complete command
//! at a time.
//!
//!     var p = Parser.initString(gpa, text, 1);      // or initReader(gpa, reader, 1)
//!     while (try p.next(arena)) |list| { ... run `list` ... }
//!
//! `next` reads (from a reader: line by line, as needed) up to the end of
//! one complete command: everything to the newline that ends a line of
//! `;`/`&`-separated and-or lists, however many lines a compound command
//! or a here-document needs. A syntax error on line 900 therefore does not
//! hold back lines 1 to 899, and text after an `exit` is never parsed. It
//! returns null at the end of the input. On a syntax error `next` returns
//! `error.Syntax` and `p.err` says where and what (`line`, `msg`:
//! "Syntax error: ..."); the parser is not usable after it. `arena` is
//! where the tree goes; nothing else holds on to it, so the caller may
//! reset it after running the command. `error.ReadFailed` is a failing
//! reader.
//!
//! # The tree
//!
//! Every node has its source `line`; every word has one too.
//!
//!     List     = []Item              ";" "&" and newline separated entries
//!     Item     = { and_or: AndOr, background: bool (the entry ended in "&"), line }
//!     AndOr    = { first: Pipeline, rest: []{ op: .and_if | .or_if, pipeline } }
//!     Pipeline = { negate: bool ("!"), cmds: []*Command, line }
//!     Command  = { line, body: Body, redirs: []Redirect }
//!     Body     = simple { assigns: []Assign, words: []Word }
//!              | group    List                   { ...; }
//!              | subshell List                   ( ... )
//!              | if_cmd   { branches: []{ cond: List, body: List }, else_body: ?List }
//!              | loop     { until: bool, cond: List, body: List }
//!              | for_cmd  { name, words: ?[]Word (null: no "in", so "$@"), body: List }
//!              | case_cmd { word, arms: []{ patterns: []Word, body: List, line } }
//!              | func     { name, body: *Command }   (the redirections after a
//!                          function's body are in body.redirs, not in the
//!                          definition's own `redirs`, which is empty)
//!     Redirect = { fd: ?u32 (written; null: the operator's default, 0 for
//!                  < <& <> <<, 1 for > >| >> >&), op: RedirOp, target: Word,
//!                  doc: ?*HereDoc (for the two here-document operators), line }
//!     Assign   = { name, value: Word, line }     the NAME=value words in front
//!                of a command's name (also in a command with no name); the
//!                words after the name are never assignments (so `export a=b`
//!                has the word "a=b", which the export built-in splits itself)
//!     HereDoc  = { delim, quoted (the delimiter had any quoting: no expansion),
//!                  strip (<<-: the tabs are already removed from the body and
//!                  the delimiter line), body: []Part, line (of its first line) }
//!                An unquoted body is parts as in double quotes; a quoted
//!                one is a single `lit` part (or none when empty).
//!
//! A word is a list of parts, concatenated:
//!
//!     lit      unquoted text: subject to field splitting and pathname
//!              expansion (its `*`, `?`, `[` are active)
//!     squote   '...' text: quoted, as it is; an empty one still counts, so `''` is a field
//!     esc      one byte after a backslash: quoted
//!     dquote   "...": its parts are quoted: `lit` is text, `param`, `cmdsub`,
//!              `backq` and `arith` are expansions that are not split
//!     param    ${...} and $name, $1, $@ ...: { name, op, colon, word }
//!     cmdsub   $(...): { body: List (parsed), raw (the text), line }
//!     backq    `...`: the same; `raw` has the backquote escapes undone
//!     arith    $((...)): { parts (read like a double-quoted text: the
//!              executor expands them, then evaluates), line }
//!     tilde    "~" or "~user": `name` is "" or the user; only at the start of
//!              a word (and after ":" in an assignment's value), followed by
//!              "/" or the end; elsewhere `~` stays in a `lit`
//!
//! A part's quoting is that of its context: the parts of a Word are
//! unquoted, those inside a `dquote` and in a here-document body are
//! quoted, and the `word` of a `param` has the quoting of the part that
//! holds the param (so `"${x:-a b}"` is not split, `${x:-a b}` is, and
//! `${x:-"a b"}` is not).
//!
//! `Param.name` is a variable name, digits ("1", "10"), one of `@ * # ? - $
//! !`, or "" (for `${}`). `Param.op` is `.plain` (${x}), `.length` (${#x}),
//! `.default` `.assign` `.err` `.alt` (the forms `-` `=` `?` `+`; `colon`
//! says `:-` and the like: null counts as unset too), `.suffix` `.suffix_long`
//! (% %%), `.prefix` `.prefix_long` (# ##), bash's forms (below), or `.bad`:
//! something that is neither (`${a b}`, `${}`, `${1x}`, `${x@QQ}`), which the
//! executor rejects when it runs it, with "Bad substitution", as dash does.
//! `Param.word` is the operand (empty parts when there is none), already
//! tilde-processed when it is not in double quotes.
//!
//! # Bash's additions to the tree
//!
//! The grammar of bash is read by every shell (under the name "sh" a command
//! is read with dash's grammar first: see sh.zig's header; `Parser.bash`,
//! `Parser.retried`, `bashGrammar`; under the strict switch of sh.zig `Parser.strict`
//! there is one pass with dash's grammar and none of these nodes is made). New nodes:
//!
//!     Body.dbracket   *Cond      [[ ... ]]: Cond = word | unary { op: letter, arg }
//!                                | binary { op: CondBin, lhs, rhs } | not | both | either
//!                                | group. `==` `=` are `.eq`, `!=` `.ne`, `=~` `.match`;
//!                                the right side of those three keeps its quoting
//!                                (a pattern, a regular expression)
//!     Body.arith_cmd  { parts, line, alt }   (( ... )): `parts` is read like the inside
//!                                of `$(( ))` (double quotes are quotes); `alt`, under the
//!                                name "sh" only, is the same text as `( ( ... ) )`
//!     Body.for_arith  { init, cond, step: []Part, body, line }   for (( ; ; ))
//!     Body.select_cmd For        select NAME in WORDS; do ...; done
//!     Body.coproc     { name: ?[]const u8, body: *Command }
//!     Body.func                  `function NAME`, `function NAME ()` and `NAME ()` all
//!                                make this; names bash has (`a-b`, `a.b`, `1x`) too
//!     Pipeline.timed, time_posix `time [-p] pipeline` (an empty `simple` command when
//!                                nothing follows `time`); `|&` is `2>&1` added to the
//!                                left command's redirections
//!     Arm.end         .stop | .fall | .test_next      `;;` `;&` `;;&`
//!     Redirect.op     .here_string (`<<<`, the target is the word); `Redirect.both`
//!                     (`&>` and `&>>`: op .out or .append); `Redirect.fd_var`
//!                     (`{name}>f`: fd is null)
//!     Assign.index    `a[sub]=v` (the subscript's parts); Assign.append `a+=v`;
//!                     an array literal is a value of the one part `.array`
//!     Part.array      ArrayLit { elems: []ArrayElem { key: ?parts, append, value: Word } }:
//!                     `( a b [k]=v [k]+=v )`, the last part of a word `NAME=`, `NAME+=`
//!                     or `NAME[sub]=`; also in the words of declare, typeset, local,
//!                     export and readonly (`declare -a x=(1 2)`)
//!     Part.procsub    { body, out, raw, line }   `<( )` and `>( )`
//!     Part.extglob    the text of one group, `@(a|b)`, after `shopt -s extglob`
//!                     (`Parser.extglob`, which the executor sets before each command)
//!     Param (bash)    { name, op, colon, word, index, bang, word2, modifier }: `index`
//!                     is the subscript of `${a[sub]}` (a `@` or `*` literal for those);
//!                     `bang` is `${!name...}`; ops `.substr` (`${v:off:len}`: `word` is
//!                     the offset, `word2` the length, `colon` says it is there), `.replace`
//!                     `.replace_all` `.replace_prefix` `.replace_suffix` (`word` the
//!                     pattern, `word2` the string), `.upper_first` `.upper_all`
//!                     `.lower_first` `.lower_all` (`word` the optional pattern),
//!                     `.transform` (`modifier` the letter after `@`), `.names`
//!                     (`${!pre*}`: `name` the prefix, `modifier` `*` or `@`); the
//!                     POSIX ops keep their meaning with `bang` and `index`.
//!     `$'...'`        a `.squote` part: the escapes are done by the parser, a NUL ends
//!                     the string; `$"..."` is a `.dquote` part. Both only in bash's
//!                     grammar (under dash's `$` stays a `$`)
//!
//! (Stage 3 added no node: `Part.procsub` is also an element of an array literal, `a=(<(cmd))`;
//! `select` and `<( )` are run by sh_select.zig and sh_procsub.zig.)
//!
//! `Param.bare` is true for `$name` written without braces (brace expansion needs it:
//! `$v{1,2}` is `$v1 $v2`). In an array literal a blank inside `[key]` belongs to the
//! key (`Parser.sub_blanks`), and so does one inside the subscript of `a[i + 1]=v`;
//! under bash's grammar `$(("1"+"2"))` may have quotes in it (`Parser.arith_quotes`);
//! the right side of `[[ == ]]` reads `@(a|b)` and `!(a)` as extended glob groups
//! whatever `shopt` says (`Parser.cond_rhs`).
//!
//! `SyntaxError.status` is 2, and 1 for an error in an array literal (as bash).
//!
//! What the parser has done for the executor: keywords found only where
//! the grammar has them (`echo if` is two words); `NAME=value` split off
//! as assignments (tildes in the value done); tildes marked in the words
//! of commands, for lists, case words and patterns, redirection targets
//! (not for here-documents) and `${x-word}` operands; IO_NUMBERs attached
//! to their redirection; here-document bodies read, tab-stripped and
//! parsed; backquote bodies unescaped and parsed; `$((` read to its
//! `))`; function names checked (a name, or "Bad function name").
//! Not done, left to the executor: aliases (none in this shell), checking
//! that a `<&` or `>&` target is a number or `-`, `$LINENO` (use the
//! `line` of the command or word), the here-document warning at end of
//! input (a here-document without its terminator gets what was read).
//!
//! Limits: nesting (of constructs and of `$(...)` inside words) is limited
//! to 400 levels ("nesting too deep"), the recursion is on the C stack.
const std = @import("std");
const Io = std.Io;
const Allocator = std.mem.Allocator;
const lex = @import("sh_lex.zig");

pub const Error = error{ Syntax, ReadFailed } || Allocator.Error;

/// `status` is the exit status of the shell that found it (`-n` too): 2, and 1
/// for the errors in an array literal, as bash has them.
pub const SyntaxError = struct {
    line: u32,
    msg: []const u8,
    status: u8 = 2,
    /// bash's words for the same error, when the parser knows them (null: `bashForm` turns `msg`)
    bash: ?*const BashWords = null,
};

/// bash's first line for a syntax error (`syntax error near unexpected token `)'`), the line the error is
/// on (an end of file is on the line after the last one; 0: the error's own), and the text of that line for
/// bash's second line (null when it has none).
pub const BashWords = struct { first: []const u8, line: u32 = 0, text: ?[]const u8 = null };

/// bash's first line for a syntax error that the parser has no words of its own for: the lexer's
/// messages turned (the quote or the brace that was not closed), any other with its text as it is.
pub fn bashForm(msg: []const u8) []const u8 {
    const pre = "Syntax error: ";
    const rest = if (std.mem.startsWith(u8, msg, pre)) msg[pre.len..] else msg;
    if (std.mem.eql(u8, rest, "Missing '}'")) return "unexpected EOF while looking for matching `}'";
    if (std.mem.eql(u8, rest, "EOF in backquote substitution")) return "unexpected EOF while looking for matching ``'";
    if (std.mem.eql(u8, rest, "Unterminated quoted string")) return "unexpected EOF while looking for matching `\"'";
    if (std.mem.startsWith(u8, rest, "unexpected EOF while looking for matching")) return rest;
    return rest;
}

/// A syntax error as bash writes it: `NAME: line N: MESSAGE` for a file, `NAME: -c: line N: MESSAGE` for the text of
/// `-c`, and a second line with the text of the line (`` `echo )' ``) when the error is at a token.
pub fn writeBash(w: *Io.Writer, name0: []const u8, c_string: bool, e: SyntaxError) void {
    const b: BashWords = if (e.bash) |x| x.* else .{ .first = bashForm(e.msg) };
    const line_no = if (b.line != 0) b.line else e.line;
    const dash: []const u8 = if (c_string) "-c: " else "";
    w.print("{s}: {s}line {d}: {s}\n", .{ name0, dash, line_no, b.first }) catch return;
    if (b.text) |t| w.print("{s}: {s}line {d}: `{s}'\n", .{ name0, dash, line_no, t }) catch {};
}

/// The compound commands being read, as an index into `open_words` and the line each began on (kept in the
/// arena: the parser itself stays small, a deep recursion of the shell counts its bytes).
const OpenStack = struct { kw: [24]u8 = undefined, ln: [24]u32 = undefined };

/// The words that open a compound command, for bash's `from `if' command on line N` (static: a recursive
/// function's frame is not the place for a table).
const open_words = [_][]const u8{ "if", "while", "until", "for", "select", "case", "{" };

pub const ParamOp = enum {
    plain,
    length,
    default,
    assign,
    err,
    alt,
    suffix,
    suffix_long,
    prefix,
    prefix_long,
    bad,
    // bash's forms (the tree keeps them; see the header)
    substr,
    replace,
    replace_all,
    replace_prefix,
    replace_suffix,
    upper_first,
    upper_all,
    lower_first,
    lower_all,
    transform,
    names,
};

pub const Param = struct {
    /// Written `$name` with no braces (brace expansion needs to know: `$v{1,2}` is `$v1 $v2`).
    bare: bool = false,
    name: []const u8,
    op: ParamOp,
    colon: bool,
    word: []const Part,
    /// `${a[sub]}`: the subscript's parts (`@` and `*` are a literal of
    /// that one character); null when there is none.
    index: ?[]const Part = null,
    /// `${!name...}`: indirection (or, with an `@`/`*` subscript, the keys
    /// of the array).
    bang: bool = false,
    /// `${v:off:len}`: the length (present when `colon` is true);
    /// `${v/pat/rep}`: the replacement.
    word2: []const Part = &.{},
    /// `${v@Q}`: the letter; `${!pre*}` and `${!pre@}`: that `*` or `@`.
    modifier: u8 = 0,
};

/// `<(...)` and `>(...)`.
pub const ProcSub = struct {
    body: List,
    /// `>(...)`: the command reads what is written to it.
    out: bool,
    raw: []const u8,
    line: u32,
};

/// One element of `NAME=( ... )`: `word`, `[key]=word` or `[key]+=word`.
pub const ArrayElem = struct {
    key: ?[]const Part = null,
    append: bool = false,
    value: Word,
};

pub const ArrayLit = struct {
    elems: []const ArrayElem,
    line: u32,
};

pub const CmdSub = struct {
    body: List,
    raw: []const u8,
    line: u32,
};

pub const Arith = struct {
    parts: []const Part,
    line: u32,
};

pub const Part = union(enum) {
    lit: []const u8,
    squote: []const u8,
    esc: u8,
    dquote: []const Part,
    param: Param,
    cmdsub: CmdSub,
    backq: CmdSub,
    arith: Arith,
    tilde: []const u8,
    /// `<(...)`, `>(...)` (bash).
    procsub: ProcSub,
    /// The `( ... )` of `NAME=( ... )` (bash): always the last part of a
    /// word whose text before it is `NAME=`, `NAME+=` or `NAME[sub]=`.
    array: ArrayLit,
    /// One extended glob group, with its leading `?*+@!` and the closing
    /// `)`, as written (bash with `shopt -s extglob`): `@(a|b)`.
    extglob: []const u8,
};

pub const Word = struct {
    parts: []const Part,
    line: u32,

    /// The text of a word that is one unquoted literal (a keyword, a
    /// name), else null.
    pub fn plain(w: Word) ?[]const u8 {
        if (w.parts.len == 1 and w.parts[0] == .lit) return w.parts[0].lit;
        return null;
    }
};

pub const RedirOp = enum { in, out, append, clobber, rw, dup_in, dup_out, heredoc, heredoc_strip, here_string };

pub const HereDoc = struct {
    delim: []const u8,
    quoted: bool,
    strip: bool,
    body: []const Part = &.{},
    line: u32,
};

pub const Redirect = struct {
    fd: ?u32,
    op: RedirOp,
    target: Word,
    doc: ?*HereDoc = null,
    line: u32,
    /// `&>file` and `&>>file` (op .out / .append): standard error goes
    /// where standard output goes.
    both: bool = false,
    /// `{name}>file`: the descriptor's number is stored in this variable
    /// (`fd` is null then).
    fd_var: ?[]const u8 = null,
};

pub const Assign = struct {
    name: []const u8,
    value: Word,
    line: u32,
    /// `name[sub]=value`: the subscript's parts.
    index: ?[]const Part = null,
    /// `name+=value`. When `value` is one `.array` part: `name=( ... )`.
    append: bool = false,
};

pub const Simple = struct {
    assigns: []const Assign,
    words: []const Word,
};

pub const Branch = struct { cond: List, body: List };

pub const If = struct {
    branches: []const Branch,
    else_body: ?List,
};

pub const Loop = struct {
    until: bool,
    cond: List,
    body: List,
};

pub const For = struct {
    name: []const u8,
    words: ?[]const Word,
    body: List,
};

/// How a `case` arm ends: `;;` (stop), `;&` (run the next arm's body),
/// `;;&` (go on testing the patterns of the next arms).
pub const ArmEnd = enum { stop, fall, test_next };

pub const Arm = struct {
    patterns: []const Word,
    body: List,
    line: u32,
    end: ArmEnd = .stop,
};

pub const Case = struct {
    word: Word,
    arms: []const Arm,
};

pub const Func = struct {
    name: []const u8,
    body: *const Command,
};

pub const CondBin = enum { eq, ne, match, lt, gt, int_eq, int_ne, int_lt, int_le, int_gt, int_ge, nt, ot, ef };

/// `[[ ... ]]`: its own little grammar.
pub const Cond = union(enum) {
    /// `[[ word ]]`: true when the word is not empty.
    word: Word,
    /// `-f word`: `op` is the letter.
    unary: struct { op: u8, arg: Word },
    /// `lhs OP rhs`; for `eq`, `ne` (`==`, `=`, `!=`) and `match` (`=~`)
    /// the right side keeps its quoting (it is a pattern or a regular
    /// expression, quoted parts are literal).
    binary: struct { op: CondBin, lhs: Word, rhs: Word },
    not: *const Cond,
    both: [2]*const Cond,
    either: [2]*const Cond,
    group: *const Cond,
};

/// `(( ... ))`. `alt` (only under the name "sh": the same text read as
/// two nested subshells, `( ( ... ) )`, which is what dash makes of it) is
/// the command to run when its first command exists.
pub const ArithCmd = struct {
    parts: []const Part,
    line: u32,
    alt: ?*const Command = null,
};

/// `for (( init; cond; step )); do body; done`: a missing part is empty.
pub const ForArith = struct {
    init: []const Part,
    cond: []const Part,
    step: []const Part,
    body: List,
    line: u32,
};

pub const Coproc = struct {
    name: ?[]const u8,
    body: *const Command,
};

pub const Body = union(enum) {
    simple: Simple,
    group: List,
    subshell: List,
    if_cmd: If,
    loop: Loop,
    for_cmd: For,
    case_cmd: Case,
    func: Func,
    dbracket: *const Cond,
    arith_cmd: ArithCmd,
    for_arith: ForArith,
    /// `select name in words; do body; done` (the same shape as `for`).
    select_cmd: For,
    coproc: Coproc,
};

pub const Command = struct {
    line: u32,
    body: Body,
    redirs: []const Redirect = &.{},
};

pub const Pipeline = struct {
    negate: bool,
    cmds: []const *const Command,
    line: u32,
    /// `time pipeline` (bash); `time_posix` is `time -p`.
    timed: bool = false,
    time_posix: bool = false,
};

pub const AndOrOp = enum { and_if, or_if };

pub const AndOrTail = struct { op: AndOrOp, pipeline: Pipeline };

pub const AndOr = struct {
    first: Pipeline,
    rest: []const AndOrTail,
};

pub const Item = struct {
    and_or: AndOr,
    background: bool,
    line: u32,
};

pub const List = []const Item;

const max_depth = 400;

fn isKw(t: lex.Token, kw: []const u8) bool {
    if (t.kind != .word) return false;
    const s = t.kind.word.plain() orelse return false;
    return std.mem.eql(u8, s, kw);
}

fn isOp(t: lex.Token, op: lex.Op) bool {
    return t.kind == .op and t.kind.op == op;
}

fn isCloser(s: []const u8) bool {
    const closers = [_][]const u8{ "then", "else", "elif", "fi", "do", "done", "esac", "}", "in" };
    for (closers) |c| if (std.mem.eql(u8, s, c)) return true;
    return false;
}

fn isListEnd(t: lex.Token) bool {
    return switch (t.kind) {
        .eof => true,
        .op => |o| o == .rparen or o == .dsemi or o == .semi_amp or o == .dsemi_amp,
        .word => |w| if (w.plain()) |s| isCloser(s) else false,
        else => false,
    };
}

pub const Parser = struct {
    /// For the source buffer and the here-documents waiting for their
    /// newline.
    gpa: Allocator,
    /// For the tree: the `arena` of the current `next` call.
    a: Allocator,
    src: lex.Source,
    /// The one token of look-ahead.
    tok: ?lex.Token = null,
    pending: std.ArrayList(*HereDoc) = .empty,
    err: ?SyntaxError = null,
    /// The compound commands being read (`if`, `while`, `{` ...) and the lines they began on: an
    /// end of file inside one is `unexpected end of file from `if' command on line 1` in bash.
    open: ?*OpenStack = null,
    open_n: u8 = 0,
    depth: u32 = 0,
    /// The here-document whose body is being read (sh_lex.zig).
    hd: ?*HereDoc = null,
    /// The shell was called "bash": bash's grammar throughout. Else (the name
    /// "sh") each command is read with dash's grammar first and, when that
    /// is a syntax error, again with bash's (`retried`): see `next`.
    bash: bool = false,
    retried: bool = false,
    in_dash: bool = false,
    /// While reading with dash's grammar: a construct that dash rejects was
    /// met (`<<<`, `[[`, arrays, ...), so the command is read with bash's.
    bash_seen: bool = false,
    /// The strict switch (sh.zig): the grammar is dash's and nothing else, in one pass: no
    /// retry with bash's, and every construct dash does not have is read as dash reads it
    /// (`[[` is a word, `;&` is `;` and `&`, `a=(1)` a syntax error ...).
    strict: bool = false,
    /// `shopt -s extglob` is on: `@(a|b)` and its kin are one word.
    extglob: bool = false,
    /// The word being read may be `NAME=( ... )` (an assignment's place, or
    /// an argument of declare, local, export, readonly and typeset).
    arr_ok: bool = true,
    /// Inside `[[ ... ]]`.
    in_cond: u32 = 0,
    /// Reading the elements of an array literal: a blank inside `[key]` is part of the word.
    sub_blanks: bool = false,
    /// Reading the right side of a `[[` binary operator.
    cond_rhs: bool = false,
    /// Scanning the replacement of `${v/p/r}` in double quotes: `\\\\` stays two bytes.
    keep_bs: bool = false,
    /// Inside `"${v/pat/rep}"` a backslash in the pattern quotes the next character (bash).
    bs_esc: bool = false,
    /// Inside `"${v/pat/rep}"` single quotes quote (bash), in both operands.
    sq_dq: bool = false,
    /// Reading the nested-subshell form of `((` for dash: no `((` is arithmetic.
    no_arith: bool = false,
    /// Double quotes inside `(( ))` and `for (( ))` are quotes (bash).
    arith_quotes: bool = false,
    /// The locale's character set is UTF-8 (`$'\u00e9'` is then two bytes; in
    /// the C locale it stays as written, as bash has it).
    utf8: bool = false,
    /// A function named `time` is (about to be) defined: under dash's grammar the word is then
    /// a command name, not the keyword (set by the shell before each command, and by the
    /// parser on `time() {`).
    time_func: bool = false,
    /// Characters that also end the operand of a `${...}` (sh_lex.zig): `:`
    /// for `${v:off:len}`, `/` for `${v/pat/rep}`, `]` for `${a[sub]}`.
    stop: []const u8 = "",

    pub fn initString(gpa: Allocator, text: []const u8, first_line: u32) Parser {
        return .{ .gpa = gpa, .a = gpa, .src = lex.Source.fromString(gpa, text, first_line) };
    }

    pub fn initReader(gpa: Allocator, r: *Io.Reader, first_line: u32) Parser {
        return .{ .gpa = gpa, .a = gpa, .src = lex.Source.fromReader(gpa, r, first_line) };
    }

    pub fn deinit(p: *Parser) void {
        p.src.buf.deinit(p.gpa);
        p.pending.deinit(p.gpa);
    }

    /// The line the next unread byte is on (for messages after the
    /// parser stopped).
    pub fn line(p: *const Parser) u32 {
        return p.src.line;
    }

    pub fn fail(p: *Parser, at: u32, comptime fmt: []const u8, args: anytype) Error {
        const msg = std.fmt.allocPrint(p.a, fmt, args) catch "Syntax error";
        p.err = .{ .line = at, .msg = msg };
        return error.Syntax;
    }

    /// `fail` with bash's own words for the same error.
    pub fn failBash(p: *Parser, at: u32, bash_text: []const u8, comptime fmt: []const u8, args: anytype) Error {
        const e = p.fail(at, fmt, args);
        const b = p.a.create(BashWords) catch return e;
        b.* = .{ .first = bash_text };
        p.err.?.bash = b;
        return e;
    }

    fn pushOpen(p: *Parser, kw: u8, line_no: u32) void {
        if (p.open == null) p.open = p.a.create(OpenStack) catch return;
        const o = p.open.?;
        if (p.open_n < o.kw.len) {
            o.kw[p.open_n] = kw;
            o.ln[p.open_n] = line_no;
        }
        p.open_n +|= 1;
    }

    /// The line `pos` is on, as bash shows it under its message (without the line end).
    fn textAt(p: *const Parser, pos: usize) ?[]const u8 {
        const data = p.src.data();
        if (pos > data.len) return null;
        const start = if (std.mem.lastIndexOfScalar(u8, data[0..pos], '\n')) |i| i + 1 else 0;
        const end = std.mem.indexOfScalarPos(u8, data, pos, '\n') orelse data.len;
        return data[start..end];
    }

    pub fn enter(p: *Parser) Error!void {
        p.depth += 1;
        if (p.depth > max_depth) return p.fail(p.src.line, "Syntax error: nesting too deep", .{});
    }

    pub fn leave(p: *Parser) void {
        p.depth -= 1;
    }

    /// A construct that dash does not have was read (see `bash_seen`).
    pub fn markBash(p: *Parser) void {
        p.bash_seen = true;
    }

    /// Whether the text is read with bash's grammar (the shell is called
    /// "bash", or dash's grammar has failed on this command).
    pub fn bashGrammar(p: *const Parser) bool {
        return p.bash or p.retried;
    }

    const Snap = struct { pos: usize, line: u32, tok: ?lex.Token, depth: u32 };

    fn snap(p: *const Parser) Snap {
        return .{ .pos = p.src.pos, .line = p.src.line, .tok = p.tok, .depth = p.depth };
    }

    /// Back to a point of this command (the here-documents waiting for
    /// their newline stay).
    fn rewind(p: *Parser, s: Snap) void {
        p.src.pos = s.pos;
        p.src.line = s.line;
        p.tok = s.tok;
        p.depth = s.depth;
    }

    /// Back to the start of a command that is to be read again.
    fn restore(p: *Parser, s: Snap) void {
        p.rewind(s);
        p.pending.clearRetainingCapacity();
        p.hd = null;
        p.arr_ok = true;
        p.in_cond = 0;
    }

    /// The next complete command, or null at the end of the input. Under
    /// the name "sh" a command is read with dash's grammar and, when that
    /// is a syntax error, once more with bash's (the rule: as dash where
    /// dash runs the text, as bash where dash reports an error); when both
    /// fail the error is dash's.
    pub fn next(p: *Parser, a: Allocator) Error!?List {
        if (!p.bash and !p.retried and !p.in_dash and !p.strict) {
            if (p.tok == null) p.src.compact();
            const at = p.snap();
            p.in_dash = true;
            p.bash_seen = false;
            const first = p.next(a);
            p.in_dash = false;
            const again = if (first) |_| p.bash_seen else |_| true;
            if (!again) return first;
            if (first) |_| {} else |e| if (e != error.Syntax) return e;
            const dash_err: ?SyntaxError = if (first) |_| null else |_| p.err;
            p.restore(at);
            p.retried = true;
            defer p.retried = false;
            return p.next(a) catch |e2| {
                if (e2 == error.Syntax and dash_err != null) p.err = dash_err;
                return e2;
            };
        }
        p.a = a;
        p.err = null;
        if (p.tok == null) p.src.compact();
        while (true) {
            const t = try p.peek();
            if (t.kind == .newline) p.tok = null else break;
        }
        const t = try p.peek();
        if (p.src.failed) return error.ReadFailed;
        if (t.kind == .eof) return null;
        const list = try p.parseTop();
        if (p.src.failed) return error.ReadFailed;
        return list;
    }

    /// Every command of a text, as one list (for backquotes).
    pub fn parseText(p: *Parser, text: []const u8, first_line: u32) Error!List {
        var sub = Parser.initString(p.gpa, text, first_line);
        sub.depth = p.depth;
        sub.bash = p.bash;
        sub.strict = p.strict;
        sub.retried = p.retried;
        sub.in_dash = p.in_dash;
        sub.extglob = p.extglob;
        var items: std.ArrayList(Item) = .empty;
        while (true) {
            const l = sub.next(p.a) catch |e| {
                if (e == error.Syntax) p.err = sub.err;
                return e;
            };
            try items.appendSlice(p.a, l orelse break);
        }
        if (sub.bash_seen) p.bash_seen = true;
        return items.toOwnedSlice(p.a);
    }

    pub const SubList = struct { list: List, end: usize };

    /// After `$(`: the commands up to the `)` that closes it, which is
    /// consumed; `end` is where that `)` is in the source.
    pub fn subList(p: *Parser) Error!SubList {
        try p.enter();
        defer p.leave();
        // the commands inside `$( )` start afresh: an array literal can be in them
        const saved_arr = p.arr_ok;
        p.arr_ok = true;
        defer p.arr_ok = saved_arr;
        const list = try p.parseCompoundList();
        const t = try p.peek();
        if (!(t.kind == .op and t.kind.op == .rparen)) return p.unexpected(t, ")");
        p.tok = null;
        return .{ .list = list, .end = t.pos };
    }

    // ---- tokens ----

    fn peek(p: *Parser) Error!lex.Token {
        if (p.tok) |t| return t;
        const t = try lex.nextToken(p);
        p.tok = t;
        return t;
    }

    fn skipNewlines(p: *Parser) Error!void {
        while (true) {
            const t = try p.peek();
            if (t.kind != .newline) return;
            p.tok = null;
        }
    }

    pub fn unexpected(p: *Parser, t: lex.Token, expecting: ?[]const u8) Error {
        const what: []const u8 = switch (t.kind) {
            .eof => "end of file",
            .newline => "newline",
            .io_number, .io_var => "word",
            .op => |o| if (o.isRedirect()) "redirection" else std.fmt.allocPrint(p.a, "\"{s}\"", .{o.text()}) catch "word",
            .word => |w| blk: {
                if (w.plain()) |s| {
                    const keywords = [_][]const u8{ "if", "then", "else", "elif", "fi", "while", "until", "for", "case", "esac", "do", "done", "{", "}", "!", "in" };
                    for (keywords) |k| if (std.mem.eql(u8, s, k)) break :blk std.fmt.allocPrint(p.a, "\"{s}\"", .{s}) catch "word";
                }
                break :blk "word";
            },
        };
        const err = if (expecting) |e| p.fail(t.line, "Syntax error: {s} unexpected (expecting \"{s}\")", .{ what, e }) else p.fail(t.line, "Syntax error: {s} unexpected", .{what});
        p.bashWords(t);
        return err;
    }

    /// Adds bash's words to the error just made for the unexpected token `t`.
    fn bashWords(p: *Parser, t: lex.Token) void {
        const w = p.a.create(BashWords) catch return;
        w.* = .{ .first = "syntax error" };
        p.err.?.bash = w;
        if (t.kind == .eof) {
            // the line after the last one (a text that does not end in a line end has one more, as bash sees it)
            const data = p.src.data();
            if (data.len > 0 and data[data.len - 1] != '\n') w.line = p.err.?.line + 1;
            w.first = "syntax error: unexpected end of file";
            if (p.open_n > 0 and p.open != null) {
                const o = p.open.?;
                const i = @min(p.open_n, o.kw.len) - 1;
                w.first = std.fmt.allocPrint(p.a, "syntax error: unexpected end of file from `{s}' command on line {d}", .{ open_words[o.kw[i]], o.ln[i] }) catch w.first;
            }
            return;
        }
        const tok: []const u8 = switch (t.kind) {
            .newline => "newline",
            .op => |o| o.text(),
            else => blk: {
                const data = p.src.data();
                if (t.pos >= data.len) break :blk "word";
                var end = t.pos;
                while (end < data.len and std.mem.indexOfScalar(u8, " \t\n;&|()<>", data[end]) == null) end += 1;
                break :blk if (end > t.pos) data[t.pos..end] else "word";
            },
        };
        w.first = std.fmt.allocPrint(p.a, "syntax error near unexpected token `{s}'", .{tok}) catch w.first;
        w.text = p.textAt(t.pos);
    }

    fn expectKw(p: *Parser, kw: []const u8) Error!void {
        const t = try p.peek();
        if (!isKw(t, kw)) return p.unexpected(t, kw);
        p.tok = null;
    }

    fn expectOp(p: *Parser, op: lex.Op) Error!void {
        const t = try p.peek();
        if (!isOp(t, op)) return p.unexpected(t, op.text());
        p.tok = null;
    }

    // ---- lists ----

    /// One complete command: and-or lists separated by `;` and `&`, to
    /// the newline (or the end of the input).
    fn parseTop(p: *Parser) Error!List {
        var items: std.ArrayList(Item) = .empty;
        while (true) {
            const at = (try p.peek()).line;
            const ao = try p.parseAndOr();
            var bg = false;
            const t = try p.peek();
            var last = false;
            switch (t.kind) {
                .op => |o| switch (o) {
                    .semi => p.tok = null,
                    .amp => {
                        p.tok = null;
                        bg = true;
                    },
                    else => return p.unexpected(t, null),
                },
                .newline => {
                    p.tok = null;
                    last = true;
                },
                .eof => last = true,
                else => return p.unexpected(t, null),
            }
            try items.append(p.a, .{ .and_or = ao, .background = bg, .line = at });
            if (last) break;
            const t2 = try p.peek();
            if (t2.kind == .newline) {
                p.tok = null;
                break;
            }
            if (t2.kind == .eof) break;
        }
        return items.toOwnedSlice(p.a);
    }

    /// Entries up to a closing keyword, `)` or `;;` (not consumed), over
    /// as many lines as there are. May be empty.
    fn parseCompoundList(p: *Parser) Error!List {
        var items: std.ArrayList(Item) = .empty;
        try p.skipNewlines();
        while (true) {
            const t = try p.peek();
            if (isListEnd(t)) break;
            const ao = try p.parseAndOr();
            var bg = false;
            var more = false;
            const s = try p.peek();
            if (isOp(s, .semi)) {
                p.tok = null;
                more = true;
            } else if (isOp(s, .amp)) {
                p.tok = null;
                bg = true;
                more = true;
            } else if (s.kind == .newline) {
                p.tok = null;
                more = true;
            }
            try items.append(p.a, .{ .and_or = ao, .background = bg, .line = t.line });
            if (!more) break;
            try p.skipNewlines();
        }
        return items.toOwnedSlice(p.a);
    }

    fn parseBody(p: *Parser) Error!List {
        const l = try p.parseCompoundList();
        if (l.len == 0) return p.unexpected(try p.peek(), null);
        return l;
    }

    fn parseAndOr(p: *Parser) Error!AndOr {
        const first = try p.parsePipeline();
        var rest: std.ArrayList(AndOrTail) = .empty;
        while (true) {
            const t = try p.peek();
            const op: AndOrOp = if (isOp(t, .and_if)) .and_if else if (isOp(t, .or_if)) .or_if else break;
            p.tok = null;
            try p.skipNewlines();
            try rest.append(p.a, .{ .op = op, .pipeline = try p.parsePipeline() });
        }
        return .{ .first = first, .rest = try rest.toOwnedSlice(p.a) };
    }

    fn parsePipeline(p: *Parser) Error!Pipeline {
        var t = try p.peek();
        const at = t.line;
        var negate = false;
        var timed = false;
        var posix = false;
        if (try p.timePrefix(&posix)) {
            timed = true;
            t = try p.peek();
        }
        if (isKw(t, "!")) {
            p.tok = null;
            negate = true;
            if (!timed and try p.timePrefix(&posix)) timed = true;
        }
        var cmds: std.ArrayList(*const Command) = .empty;
        if (timed and p.bareTimeEnd(try p.peek())) {
            try cmds.append(p.a, try p.emptyCommand(at));
            return .{ .negate = negate, .cmds = try cmds.toOwnedSlice(p.a), .line = at, .timed = true, .time_posix = posix };
        }
        try cmds.append(p.a, try p.parseCommand());
        while (true) {
            t = try p.peek();
            const err_too = isOp(t, .pipe_amp);
            if (!isOp(t, .pipe) and !err_too) break;
            p.tok = null;
            try p.skipNewlines();
            if (err_too) {
                // `|&` is `2>&1 |`, the redirection made after the command's own
                cmds.items[cmds.items.len - 1] = try p.withErrToOut(cmds.items[cmds.items.len - 1]);
            }
            try cmds.append(p.a, try p.parseCommand());
        }
        return .{ .negate = negate, .cmds = try cmds.toOwnedSlice(p.a), .line = at, .timed = timed, .time_posix = posix };
    }

    // ---- commands ----

    fn parseCommand(p: *Parser) Error!*const Command {
        try p.enter();
        defer p.leave();
        const t = try p.peek();
        var body: Body = undefined;
        const open_before = p.open_n;
        defer p.open_n = open_before;
        switch (t.kind) {
            .word => |w| {
                const kw = w.plain() orelse return p.parseSimple();
                for (open_words, 0..) |c, ci| if (std.mem.eql(u8, kw, c)) p.pushOpen(@intCast(ci), t.line);
                if (std.mem.eql(u8, kw, "if")) {
                    body = .{ .if_cmd = try p.parseIf() };
                } else if (std.mem.eql(u8, kw, "while") or std.mem.eql(u8, kw, "until")) {
                    body = .{ .loop = try p.parseLoop() };
                } else if (std.mem.eql(u8, kw, "for")) {
                    if (!p.strict and p.atArithFor()) {
                        body = .{ .for_arith = try p.parseForArith() };
                    } else body = .{ .for_cmd = try p.parseFor() };
                } else if (!p.strict and std.mem.eql(u8, kw, "[[")) {
                    body = .{ .dbracket = try p.parseCond() };
                } else if (std.mem.eql(u8, kw, "function") and p.atFunctionKw()) {
                    return p.parseFunctionKw();
                } else if (std.mem.eql(u8, kw, "select") and p.atSelectKw()) {
                    p.markBash();
                    body = .{ .select_cmd = try p.parseFor() };
                } else if (std.mem.eql(u8, kw, "coproc") and p.atCoprocKw()) {
                    body = .{ .coproc = try p.parseCoproc() };
                } else if (std.mem.eql(u8, kw, "case")) {
                    body = .{ .case_cmd = try p.parseCase() };
                } else if (std.mem.eql(u8, kw, "{")) {
                    p.tok = null;
                    body = .{ .group = try p.parseBody() };
                    try p.expectKw("}");
                } else if (isCloser(kw) or std.mem.eql(u8, kw, "!")) {
                    return p.unexpected(t, null);
                } else return p.parseSimple();
            },
            .op => |o| {
                if (o == .lparen) {
                    if (!p.no_arith and !p.strict and p.src.peek() == '(') {
                        if (try p.parseArithCmd()) |cmd| return cmd;
                    }
                    p.tok = null;
                    body = .{ .subshell = try p.parseBody() };
                    try p.expectOp(.rparen);
                } else if (o.isRedirect()) {
                    return p.parseSimple();
                } else return p.unexpected(t, null);
            },
            .io_number, .io_var => return p.parseSimple(),
            else => return p.unexpected(t, null),
        }
        const redirs = try p.parseRedirs();
        const cmd = try p.a.create(Command);
        cmd.* = .{ .line = t.line, .body = body, .redirs = redirs };
        return cmd;
    }

    fn parseIf(p: *Parser) Error!If {
        p.tok = null; // "if"
        var branches: std.ArrayList(Branch) = .empty;
        var else_body: ?List = null;
        while (true) {
            const cond = try p.parseBody();
            try p.expectKw("then");
            const body = try p.parseBody();
            try branches.append(p.a, .{ .cond = cond, .body = body });
            const t = try p.peek();
            if (isKw(t, "elif")) {
                p.tok = null;
                continue;
            }
            if (isKw(t, "else")) {
                p.tok = null;
                else_body = try p.parseBody();
            }
            try p.expectKw("fi");
            break;
        }
        return .{ .branches = try branches.toOwnedSlice(p.a), .else_body = else_body };
    }

    fn parseLoop(p: *Parser) Error!Loop {
        const t = try p.peek();
        const until = isKw(t, "until");
        p.tok = null;
        const cond = try p.parseBody();
        try p.expectKw("do");
        const body = try p.parseBody();
        try p.expectKw("done");
        return .{ .until = until, .cond = cond, .body = body };
    }

    fn parseFor(p: *Parser) Error!For {
        p.tok = null; // "for"
        const t = try p.peek();
        if (t.kind != .word) return p.fail(t.line, "Syntax error: Bad for loop variable", .{});
        const name = t.kind.word.plain() orelse "";
        if (!lex.isName(name)) return p.fail(t.line, "Syntax error: Bad for loop variable", .{});
        p.tok = null;
        var words: ?[]const Word = null;
        const t2 = try p.peek();
        if (isOp(t2, .semi)) {
            p.tok = null;
            try p.skipNewlines();
        } else {
            try p.skipNewlines();
            if (isKw(try p.peek(), "in")) {
                p.tok = null;
                var list: std.ArrayList(Word) = .empty;
                while (true) {
                    const w = try p.peek();
                    if (w.kind != .word) break;
                    p.tok = null;
                    try list.append(p.a, try p.finishWord(w.kind.word));
                }
                words = try list.toOwnedSlice(p.a);
                if (isOp(try p.peek(), .semi)) p.tok = null;
                try p.skipNewlines();
            }
        }
        try p.expectKw("do");
        const body = try p.parseBody();
        try p.expectKw("done");
        return .{ .name = name, .words = words, .body = body };
    }

    fn parseCase(p: *Parser) Error!Case {
        p.tok = null; // "case"
        const wt = try p.peek();
        if (wt.kind != .word) return p.unexpected(wt, null);
        p.tok = null;
        const word = try p.finishWord(wt.kind.word);
        try p.skipNewlines();
        try p.expectKw("in");
        var arms: std.ArrayList(Arm) = .empty;
        while (true) {
            try p.skipNewlines();
            var t = try p.peek();
            if (isKw(t, "esac")) {
                p.tok = null;
                break;
            }
            if (t.kind == .eof) return p.unexpected(t, "esac");
            const at = t.line;
            if (isOp(t, .lparen)) p.tok = null;
            var pats: std.ArrayList(Word) = .empty;
            while (true) {
                const w = try p.peek();
                if (w.kind != .word) return p.unexpected(w, ")");
                p.tok = null;
                try pats.append(p.a, try p.finishWord(w.kind.word));
                if (isOp(try p.peek(), .pipe)) {
                    p.tok = null;
                    continue;
                }
                break;
            }
            try p.expectOp(.rparen);
            const body = try p.parseCompoundList();
            try arms.append(p.a, .{ .patterns = try pats.toOwnedSlice(p.a), .body = body, .line = at });
            t = try p.peek();
            if (isOp(t, .dsemi) or isOp(t, .semi_amp) or isOp(t, .dsemi_amp)) {
                p.tok = null;
                arms.items[arms.items.len - 1].end = if (isOp(t, .semi_amp)) .fall else if (isOp(t, .dsemi_amp)) .test_next else .stop;
                continue;
            }
            if (isKw(t, "esac")) {
                p.tok = null;
                break;
            }
            return p.unexpected(t, ";;");
        }
        return .{ .word = word, .arms = try arms.toOwnedSlice(p.a) };
    }

    // ---- bash's constructs: time, [[ ]], (( )), function, select, coproc ----

    fn emptyCommand(p: *Parser, at: u32) Error!*const Command {
        const cmd = try p.a.create(Command);
        cmd.* = .{ .line = at, .body = .{ .simple = .{ .assigns = &.{}, .words = &.{} } } };
        return cmd;
    }

    /// `cmd |& next`: `cmd` with `2>&1` after its own redirections.
    fn withErrToOut(p: *Parser, c: *const Command) Error!*const Command {
        const n = try p.a.create(Command);
        n.* = c.*;
        const redirs = try p.a.alloc(Redirect, c.redirs.len + 1);
        @memcpy(redirs[0..c.redirs.len], c.redirs);
        const one = try p.a.alloc(Part, 1);
        one[0] = .{ .lit = "1" };
        redirs[c.redirs.len] = .{ .fd = 2, .op = .dup_out, .target = .{ .parts = one, .line = c.line }, .line = c.line };
        n.redirs = redirs;
        return n;
    }

    /// `time [-p] [--]` in front of a pipeline: a keyword under both names (dash
    /// has no `time`: it would look for a command of that name, and report an error).
    fn timePrefix(p: *Parser, posix: *bool) Error!bool {
        if (p.strict) return false;
        const t = try p.peek();
        if (!isKw(t, "time")) return false;
        // `time() { ...; }`: dash defines a function of that name (the rule: dash's text stays dash's)
        if (!p.bashGrammar()) {
            if (p.atEmptyParens()) p.time_func = true;
            if (p.time_func) return false;
        }
        p.tok = null;
        if (isKw(try p.peek(), "-p")) {
            p.tok = null;
            posix.* = true;
        }
        if (isKw(try p.peek(), "--")) p.tok = null;
        p.markBash();
        return true;
    }

    /// After `time`: nothing follows (bash times an empty command).
    fn bareTimeEnd(p: *Parser, t: lex.Token) bool {
        _ = p;
        return switch (t.kind) {
            .newline, .eof => true,
            .op => |o| o == .semi or o == .amp or o == .rparen,
            else => false,
        };
    }

    fn blankAt(s: *lex.Source, i: usize) bool {
        const c = s.peekAt(i) orelse return false;
        return c == ' ' or c == '\t';
    }

    fn atArithFor(p: *Parser) bool {
        const s = &p.src;
        var i: usize = 0;
        while (blankAt(s, i)) i += 1;
        return s.peekAt(i) == '(' and s.peekAt(i + 1) == '(';
    }

    fn funcNameChar(c: u8) bool {
        return switch (c) {
            ' ', '\t', '\n', ';', '&', '|', '(', ')', '<', '>', '\'', '"', '\\', '$', '`' => false,
            else => true,
        };
    }

    /// At `function`: a definition when NAME and then `(`, `{` or a line
    /// with `{` follow. (Under bash's grammar `function` is always the
    /// keyword; under dash's, `function NAME` alone runs a command.)
    fn atFunctionKw(p: *Parser) bool {
        if (p.strict) return false;
        if (p.bashGrammar()) return true;
        const s = &p.src;
        var i: usize = 0;
        while (blankAt(s, i)) i += 1;
        const start = i;
        while (s.peekAt(i)) |c| : (i += 1) {
            if (!funcNameChar(c)) break;
        }
        if (i == start) return false;
        while (blankAt(s, i)) i += 1;
        // a name after `function`: the keyword (dash would report "not found")
        return true;
    }

    fn braceEnds(s: *lex.Source, i: usize) bool {
        const n = s.peekAt(i + 1) orelse return true;
        return n == ' ' or n == '\t' or n == '\n';
    }

    fn atSelectKw(p: *Parser) bool {
        if (p.strict) return false;
        if (p.bashGrammar()) return true;
        const s = &p.src;
        var i: usize = 0;
        while (blankAt(s, i)) i += 1;
        const start = i;
        while (s.peekAt(i)) |c| : (i += 1) {
            if (!lex.isNameChar(c)) break;
        }
        if (i == start or std.ascii.isDigit(s.peekAt(start).?)) return false;
        while (blankAt(s, i)) i += 1;
        const c = s.peekAt(i) orelse return false;
        if (c == ';' or c == '\n') return true;
        if (c == 'i' and s.peekAt(i + 1) == 'n') {
            const n = s.peekAt(i + 2) orelse return true;
            return n == ' ' or n == '\t' or n == '\n' or n == ';';
        }
        return false;
    }

    /// The raw text after the token just peeked is `(` blanks `)`: the head of a function definition.
    fn atEmptyParens(p: *Parser) bool {
        const s = &p.src;
        var i: usize = 0;
        while (blankAt(s, i)) i += 1;
        if (s.peekAt(i) != '(') return false;
        i += 1;
        while (blankAt(s, i)) i += 1;
        return s.peekAt(i) == ')';
    }

    fn atCoprocKw(p: *Parser) bool {
        if (p.strict) return false;
        if (p.bashGrammar()) return true;
        if (p.atEmptyParens()) return false;
        const s = &p.src;
        var i: usize = 0;
        while (blankAt(s, i)) i += 1;
        const c = s.peekAt(i) orelse return false;
        return !(c == '\n' or c == ';' or c == '&' or c == '|' or c == ')' or c == '<' or c == '>' or c == '#');
    }

    /// `function NAME [()] command`, at `function`.
    fn parseFunctionKw(p: *Parser) Error!*const Command {
        p.markBash();
        const at = (try p.peek()).line;
        p.tok = null;
        const nt = try p.peek();
        if (nt.kind != .word) return p.unexpected(nt, null);
        const name = nt.kind.word.plain() orelse return p.fail(nt.line, "Syntax error: Bad function name", .{});
        if (!isBashFuncName(name)) return p.fail(nt.line, "Syntax error: Bad function name", .{});
        p.tok = null;
        if (isOp(try p.peek(), .lparen)) {
            // `function f ( ) body`, or `function f ( list )` where the subshell is the body
            var i: usize = 0;
            while (blankAt(&p.src, i)) i += 1;
            if (p.src.peekAt(i) == ')') {
                p.tok = null;
                try p.expectOp(.rparen);
            }
        }
        try p.skipNewlines();
        const body = try p.parseCommand();
        if (body.body == .simple) return p.unexpected(try p.peek(), null);
        const cmd = try p.a.create(Command);
        cmd.* = .{ .line = at, .body = .{ .func = .{ .name = name, .body = body } } };
        return cmd;
    }

    /// `coproc [NAME] command`, at `coproc`.
    fn parseCoproc(p: *Parser) Error!Coproc {
        p.markBash();
        p.tok = null;
        var name: ?[]const u8 = null;
        const t = try p.peek();
        if (t.kind == .word) {
            if (t.kind.word.plain()) |txt| {
                if (lex.isName(txt) and !isCloser(txt)) {
                    const s = &p.src;
                    var i: usize = 0;
                    while (blankAt(s, i)) i += 1;
                    const c = s.peekAt(i) orelse 0;
                    if (c == '{' or c == '(') {
                        name = txt;
                        p.tok = null;
                    }
                }
            }
        }
        return .{ .name = name, .body = try p.parseCommand() };
    }

    /// At a `(` token that has another `(` right behind it: `(( ... ))`,
    /// or null when it is not that (a `)` that is not doubled ends the
    /// text first: two nested subshells then).
    fn parseArithCmd(p: *Parser) Error!?*const Command {
        const t = try p.peek();
        const start = p.snap();
        const at = t.line;
        const s = &p.src;
        p.tok = null;
        s.adv();
        const saved_err = p.err;
        p.arith_quotes = true;
        defer p.arith_quotes = false;
        const parts = lex.scan(p, .arith, true) catch |e| switch (e) {
            error.Syntax => {
                p.err = saved_err;
                p.rewind(start);
                return null;
            },
            else => return e,
        };
        if (s.peek() != ')' or s.peekAt(1) != ')') {
            p.rewind(start);
            return null;
        }
        s.adv();
        s.adv();
        const end = p.snap();
        var alt: ?*const Command = null;
        if (!p.bashGrammar()) {
            // dash reads the same text as a subshell in a subshell
            p.rewind(start);
            p.no_arith = true;
            const waiting = p.pending.items.len;
            const got = p.parseSubshellOnly();
            // (`a <<= 2` there is a here-document: it is not one)
            p.pending.shrinkRetainingCapacity(waiting);
            p.no_arith = false;
            if (got) |c| {
                if (p.src.pos == end.pos) alt = c;
            } else |e| {
                if (e != error.Syntax) return e;
            }
            p.err = saved_err;
            p.rewind(end);
        }
        const redirs = try p.parseRedirs();
        const cmd = try p.a.create(Command);
        cmd.* = .{ .line = at, .body = .{ .arith_cmd = .{ .parts = parts, .line = at, .alt = alt } }, .redirs = redirs };
        return cmd;
    }

    /// `( list )` at its `(` token, with no look at `((`.
    fn parseSubshellOnly(p: *Parser) Error!*const Command {
        const t = try p.peek();
        p.tok = null;
        const body: Body = .{ .subshell = try p.parseBody() };
        try p.expectOp(.rparen);
        const cmd = try p.a.create(Command);
        cmd.* = .{ .line = t.line, .body = body };
        return cmd;
    }

    /// `for (( init; cond; step )); do list; done`, at `for`.
    fn parseForArith(p: *Parser) Error!ForArith {
        p.markBash();
        const at = (try p.peek()).line;
        p.tok = null;
        const s = &p.src;
        while (blankAt(s, 0)) s.adv();
        s.adv();
        s.adv();
        p.arith_quotes = true;
        const parts = lex.scan(p, .arith, true) catch |e| {
            p.arith_quotes = false;
            return e;
        };
        p.arith_quotes = false;
        if (s.peek() != ')' or s.peekAt(1) != ')') return p.fail(at, "Syntax error: Missing '))'", .{});
        s.adv();
        s.adv();
        var secs: [3]std.ArrayList(Part) = .{ .empty, .empty, .empty };
        var k: usize = 0;
        for (parts) |pt| {
            if (pt != .lit) {
                try secs[k].append(p.a, pt);
                continue;
            }
            var rest = pt.lit;
            while (std.mem.indexOfScalar(u8, rest, ';')) |semi| {
                if (semi > 0) try secs[k].append(p.a, .{ .lit = rest[0..semi] });
                k += 1;
                if (k > 2) return p.fail(at, "Syntax error: expecting \"))\"", .{});
                rest = rest[semi + 1 ..];
            }
            if (rest.len > 0) try secs[k].append(p.a, .{ .lit = rest });
        }
        if (k != 2) return p.fail(at, "Syntax error: expecting \";\"", .{});
        if (isOp(try p.peek(), .semi)) p.tok = null;
        try p.skipNewlines();
        var body: List = undefined;
        if (isKw(try p.peek(), "{")) {
            // `for (( ... )) { list; }` (bash)
            p.tok = null;
            body = try p.parseBody();
            try p.expectKw("}");
        } else {
            try p.expectKw("do");
            body = try p.parseBody();
            try p.expectKw("done");
        }
        return .{
            .init = try secs[0].toOwnedSlice(p.a),
            .cond = try secs[1].toOwnedSlice(p.a),
            .step = try secs[2].toOwnedSlice(p.a),
            .body = body,
            .line = at,
        };
    }

    // ---- [[ ... ]] ----

    fn condUnary(txt: []const u8) ?u8 {
        if (txt.len != 2 or txt[0] != '-') return null;
        if (std.mem.indexOfScalar(u8, "abcdefghknoprstuvwxzGLNORS", txt[1]) == null) return null;
        return txt[1];
    }

    fn condBinary(t: lex.Token) ?CondBin {
        switch (t.kind) {
            .op => |o| return switch (o) {
                .less => .lt,
                .great => .gt,
                else => null,
            },
            .word => |w| {
                const txt = w.plain() orelse return null;
                const table = [_]struct { s: []const u8, op: CondBin }{
                    .{ .s = "==", .op = .eq },
                    .{ .s = "=", .op = .eq },
                    .{ .s = "!=", .op = .ne },
                    .{ .s = "=~", .op = .match },
                    .{ .s = "-eq", .op = .int_eq },
                    .{ .s = "-ne", .op = .int_ne },
                    .{ .s = "-lt", .op = .int_lt },
                    .{ .s = "-le", .op = .int_le },
                    .{ .s = "-gt", .op = .int_gt },
                    .{ .s = "-ge", .op = .int_ge },
                    .{ .s = "-nt", .op = .nt },
                    .{ .s = "-ot", .op = .ot },
                    .{ .s = "-ef", .op = .ef },
                };
                for (table) |e| if (std.mem.eql(u8, txt, e.s)) return e.op;
                return null;
            },
            else => return null,
        }
    }

    /// At `[[`: the expression up to and including `]]`.
    fn parseCond(p: *Parser) Error!*const Cond {
        p.markBash();
        p.tok = null;
        p.in_cond += 1;
        defer p.in_cond -= 1;
        const c = try p.condOr();
        try p.skipNewlines();
        const t = try p.peek();
        if (!isKw(t, "]]")) return p.fail(t.line, "Syntax error: conditional expression: expecting \"]]\"", .{});
        p.tok = null;
        return c;
    }

    fn newCond(p: *Parser, c: Cond) Error!*const Cond {
        const n = try p.a.create(Cond);
        n.* = c;
        return n;
    }

    fn condOr(p: *Parser) Error!*const Cond {
        var l = try p.condAnd();
        while (true) {
            try p.skipNewlines();
            if (!isOp(try p.peek(), .or_if)) return l;
            p.tok = null;
            const r = try p.condAnd();
            l = try p.newCond(.{ .either = .{ l, r } });
        }
    }

    fn condAnd(p: *Parser) Error!*const Cond {
        var l = try p.condTerm();
        while (true) {
            try p.skipNewlines();
            if (!isOp(try p.peek(), .and_if)) return l;
            p.tok = null;
            const r = try p.condTerm();
            l = try p.newCond(.{ .both = .{ l, r } });
        }
    }

    fn condTerm(p: *Parser) Error!*const Cond {
        try p.skipNewlines();
        const t = try p.peek();
        if (isKw(t, "!")) {
            p.tok = null;
            return p.newCond(.{ .not = try p.condTerm() });
        }
        if (isOp(t, .lparen)) {
            p.tok = null;
            const inner = try p.condOr();
            try p.skipNewlines();
            try p.expectOp(.rparen);
            return p.newCond(.{ .group = inner });
        }
        if (t.kind != .word or isKw(t, "]]")) return p.fail(t.line, "Syntax error: conditional expression: unexpected token", .{});
        const w = t.kind.word;
        p.tok = null;
        if (w.plain()) |txt| if (condUnary(txt)) |letter| {
            const nt = try p.peek();
            if (nt.kind == .word and !isKw(nt, "]]")) {
                p.tok = null;
                return p.newCond(.{ .unary = .{ .op = letter, .arg = try p.finishWord(nt.kind.word) } });
            }
            return p.fail(nt.line, "Syntax error: conditional expression: unexpected argument to conditional unary operator", .{});
        };
        const lhs = try p.finishWord(w);
        const nt = try p.peek();
        if (condBinary(nt)) |op| {
            p.tok = null;
            if (op == .match) {
                const rhs = try lex.regexWord(p);
                return p.newCond(.{ .binary = .{ .op = op, .lhs = lhs, .rhs = rhs } });
            }
            // after `==` a `!(` is an extended glob group, not a negation
            p.cond_rhs = true;
            const rt = p.peek() catch |e| {
                p.cond_rhs = false;
                return e;
            };
            p.cond_rhs = false;
            if (rt.kind != .word or isKw(rt, "]]")) return p.fail(rt.line, "Syntax error: conditional expression: unexpected argument to conditional binary operator", .{});
            p.tok = null;
            return p.newCond(.{ .binary = .{ .op = op, .lhs = lhs, .rhs = try p.finishWord(rt.kind.word) } });
        }
        return p.newCond(.{ .word = lhs });
    }

    /// `NAME+=value` and `NAME[sub]=value`, `NAME[sub]+=value` (bash), or null.
    fn assignmentBash(p: *Parser, w: Word) Error!?Assign {
        if (p.strict) return p.assignment(w);
        if (try p.assignment(w)) |as| {
            if (as.value.parts.len == 1 and as.value.parts[0] == .array) p.markBash();
            return as;
        }
        if (w.parts.len == 0 or w.parts[0] != .lit) return null;
        const t0 = w.parts[0].lit;
        if (t0.len == 0 or !lex.isNameStart(t0[0])) return null;
        var i: usize = 1;
        while (i < t0.len and lex.isNameChar(t0[i])) i += 1;
        const name = t0[0..i];
        var idx: ?[]const Part = null;
        var vparts: std.ArrayList(Part) = .empty;
        var append = false;
        var tail_part: usize = 1;
        var tail: []const u8 = undefined;
        if (i < t0.len and t0[i] == '[') {
            // the subscript runs to its `]` (it may hold expansions: several parts)
            var sub: std.ArrayList(Part) = .empty;
            var depth: usize = 1;
            var k: usize = 0;
            var from: usize = i + 1;
            var closed = false;
            while (k < w.parts.len and !closed) : (k += 1) {
                const pt = w.parts[k];
                if (pt != .lit) {
                    try sub.append(p.a, pt);
                    from = 0;
                    continue;
                }
                const txt = pt.lit;
                var j: usize = if (k == 0) i + 1 else 0;
                from = j;
                while (j < txt.len) : (j += 1) {
                    if (txt[j] == '[') depth += 1;
                    if (txt[j] == ']') {
                        depth -= 1;
                        if (depth == 0) {
                            if (j > from) try sub.append(p.a, .{ .lit = txt[from..j] });
                            tail_part = k + 1;
                            tail = txt[j + 1 ..];
                            closed = true;
                            break;
                        }
                    }
                }
                if (!closed and txt.len > from) try sub.append(p.a, .{ .lit = txt[from..] });
            }
            if (!closed) return p.fail(w.line, "Syntax error: unexpected EOF while looking for matching `]'", .{});
            if (tail.len > 0 and tail[0] == '+') {
                append = true;
                tail = tail[1..];
            }
            if (tail.len == 0 or tail[0] != '=') return null;
            tail = tail[1..];
            idx = try sub.toOwnedSlice(p.a);
        } else if (i + 1 < t0.len and t0[i] == '+' and t0[i + 1] == '=') {
            append = true;
            tail = t0[i + 2 ..];
        } else return null;
        if (tail.len > 0) try vparts.append(p.a, .{ .lit = tail });
        try vparts.appendSlice(p.a, w.parts[tail_part..]);
        const parts = try p.tildeParts(vparts.items, true);
        p.markBash();
        return .{ .name = name, .value = .{ .parts = parts, .line = w.line }, .line = w.line, .index = idx, .append = append };
    }

    fn parseRedirs(p: *Parser) Error![]const Redirect {
        var list: std.ArrayList(Redirect) = .empty;
        while (true) {
            const t = try p.peek();
            const is_redir = switch (t.kind) {
                .io_number, .io_var => true,
                .op => |o| o.isRedirect(),
                else => false,
            };
            if (!is_redir) break;
            try list.append(p.a, try p.parseRedirect());
        }
        return list.toOwnedSlice(p.a);
    }

    fn parseRedirect(p: *Parser) Error!Redirect {
        var t = try p.peek();
        const at = t.line;
        var fd: ?u32 = null;
        var fd_var: ?[]const u8 = null;
        if (t.kind == .io_number) {
            fd = t.kind.io_number;
            p.tok = null;
            t = try p.peek();
        } else if (t.kind == .io_var) {
            fd_var = t.kind.io_var;
            p.tok = null;
            t = try p.peek();
        }
        const o = switch (t.kind) {
            .op => |o| o,
            else => return p.unexpected(t, null),
        };
        p.tok = null;
        const rop: RedirOp = switch (o) {
            .less => .in,
            .great, .and_great => .out,
            .dgreat, .and_dgreat => .append,
            .dless3 => .here_string,
            .clobber => .clobber,
            .lessgreat => .rw,
            .lessand => .dup_in,
            .greatand => .dup_out,
            .dless => .heredoc,
            .dlessdash => .heredoc_strip,
            else => return p.unexpected(t, null),
        };
        const wt = try p.peek();
        if (wt.kind != .word) return p.unexpected(wt, null);
        p.tok = null;
        var r: Redirect = .{ .fd = fd, .op = rop, .target = wt.kind.word, .line = at, .fd_var = fd_var, .both = o == .and_great or o == .and_dgreat };
        if (rop == .heredoc or rop == .heredoc_strip) {
            var quoted = false;
            for (r.target.parts) |pt| if (pt != .lit) {
                quoted = true;
            };
            var text: std.ArrayList(u8) = .empty;
            try literalText(p.a, r.target.parts, &text);
            const doc = try p.a.create(HereDoc);
            doc.* = .{ .delim = text.items, .quoted = quoted, .strip = rop == .heredoc_strip, .line = at };
            try p.pending.append(p.gpa, doc);
            r.doc = doc;
        } else if (rop != .dup_in and rop != .dup_out) {
            r.target = try p.finishWord(r.target);
        }
        return r;
    }

    fn parseSimple(p: *Parser) Error!*const Command {
        var assigns: std.ArrayList(Assign) = .empty;
        var words: std.ArrayList(Word) = .empty;
        var redirs: std.ArrayList(Redirect) = .empty;
        const start = (try p.peek()).line;
        while (true) {
            const t = try p.peek();
            switch (t.kind) {
                .io_number, .io_var => try redirs.append(p.a, try p.parseRedirect()),
                .op => |o| {
                    if (!o.isRedirect()) break;
                    try redirs.append(p.a, try p.parseRedirect());
                },
                .word => |w| {
                    p.tok = null;
                    if (words.items.len == 0) {
                        if (try p.assignmentBash(w)) |as| {
                            try assigns.append(p.a, as);
                            continue;
                        }
                    }
                    try words.append(p.a, try p.finishWord(w));
                    if (words.items.len == 1) p.arr_ok = isDeclName(w);
                    if (words.items.len == 1 and assigns.items.len == 0 and redirs.items.len == 0 and isOp(try p.peek(), .lparen)) {
                        // the body is a command of its own: an array literal can be in it
                        p.arr_ok = true;
                        return p.parseFunction(w);
                    }
                },
                else => break,
            }
        }
        p.arr_ok = true;
        if (assigns.items.len == 0 and words.items.len == 0 and redirs.items.len == 0) return p.unexpected(try p.peek(), null);
        const cmd = try p.a.create(Command);
        cmd.* = .{
            .line = start,
            .body = .{ .simple = .{ .assigns = try assigns.toOwnedSlice(p.a), .words = try words.toOwnedSlice(p.a) } },
            .redirs = try redirs.toOwnedSlice(p.a),
        };
        return cmd;
    }

    /// After the name of `name ( ) command`, at the `(`.
    fn parseFunction(p: *Parser, w: Word) Error!*const Command {
        const name = w.plain() orelse "";
        if (!lex.isName(name) and !(p.bashGrammar() and isBashFuncName(name))) return p.fail(w.line, "Syntax error: Bad function name", .{});
        p.tok = null; // "("
        try p.expectOp(.rparen);
        try p.skipNewlines();
        const body = try p.parseCommand();
        const cmd = try p.a.create(Command);
        cmd.* = .{ .line = w.line, .body = .{ .func = .{ .name = name, .body = body } } };
        return cmd;
    }

    /// `NAME=value` as an assignment, or null.
    fn assignment(p: *Parser, w: Word) Error!?Assign {
        if (w.parts.len == 0 or w.parts[0] != .lit) return null;
        const text = w.parts[0].lit;
        const eq = std.mem.indexOfScalar(u8, text, '=') orelse return null;
        if (!lex.isName(text[0..eq])) return null;
        var vparts: std.ArrayList(Part) = .empty;
        if (eq + 1 < text.len) try vparts.append(p.a, .{ .lit = text[eq + 1 ..] });
        try vparts.appendSlice(p.a, w.parts[1..]);
        const parts = try p.tildeParts(vparts.items, true);
        return .{ .name = text[0..eq], .value = .{ .parts = parts, .line = w.line }, .line = w.line };
    }

    /// A word of a command, for list or pattern: tildes marked.
    fn finishWord(p: *Parser, w: Word) Error!Word {
        return .{ .parts = try p.tildeParts(w.parts, false), .line = w.line };
    }

    /// Splits the tilde prefixes off the literal parts: at the start of
    /// the word, and in an assignment's value after each `:`. A prefix
    /// runs to the next `/` (or `:` in an assignment) or the end of the
    /// word, and only when all of it is unquoted literal text.
    pub fn tildeParts(p: *Parser, parts: []const Part, assign: bool) Error![]const Part {
        var any = false;
        for (parts, 0..) |pt, i| {
            if (pt != .lit) continue;
            const t = pt.lit;
            if ((i == 0 and t.len > 0 and t[0] == '~') or (assign and std.mem.indexOf(u8, t, ":~") != null)) any = true;
        }
        if (!any) return parts;
        var out: std.ArrayList(Part) = .empty;
        for (parts, 0..) |pt, i| {
            if (pt != .lit) {
                try out.append(p.a, pt);
                continue;
            }
            const t = pt.lit;
            const last = i == parts.len - 1;
            var start: usize = 0;
            var k: usize = 0;
            while (k < t.len) {
                const can = t[k] == '~' and ((i == 0 and k == 0) or (assign and k > 0 and t[k - 1] == ':'));
                if (!can) {
                    k += 1;
                    continue;
                }
                var e = k + 1;
                while (e < t.len and t[e] != '/' and !(assign and t[e] == ':')) e += 1;
                if (e == t.len and !last) {
                    k = e;
                    continue;
                }
                if (k > start) try out.append(p.a, .{ .lit = t[start..k] });
                try out.append(p.a, .{ .tilde = t[k + 1 .. e] });
                start = e;
                k = e;
            }
            if (start < t.len) try out.append(p.a, .{ .lit = t[start..] });
        }
        return out.toOwnedSlice(p.a);
    }
};

fn isDeclName(w: Word) bool {
    const s = w.plain() orelse return false;
    for ([_][]const u8{ "declare", "typeset", "local", "export", "readonly" }) |n| if (std.mem.eql(u8, s, n)) return true;
    return false;
}

/// A function name bash takes and dash does not: plain text that is not an
/// assignment (`foo-bar`, `a.b`, `a:b`).
fn isBashFuncName(name: []const u8) bool {
    if (name.len == 0) return false;
    for (name) |c| switch (c) {
        '$', '=', '`', '"', '\'', '\\', '{', '}', '[', ']', '*', '?' => return false,
        else => {},
    };
    return true;
}

/// A word's text with the quoting removed (a here-document's delimiter).
fn literalText(a: Allocator, parts: []const Part, out: *std.ArrayList(u8)) Allocator.Error!void {
    for (parts) |pt| switch (pt) {
        .lit, .squote => |t| try out.appendSlice(a, t),
        .esc => |c| try out.append(a, c),
        .dquote => |inner| try literalText(a, inner, out),
        .param => |q| {
            try out.append(a, '$');
            try out.appendSlice(a, q.name);
        },
        .cmdsub, .backq => |c| {
            try out.appendSlice(a, c.raw);
        },
        .arith => try out.appendSlice(a, "$(())"),
        .tilde => |t| {
            try out.append(a, '~');
            try out.appendSlice(a, t);
        },
        .procsub => |c| {
            try out.appendSlice(a, if (c.out) ">(" else "<(");
            try out.appendSlice(a, c.raw);
            try out.append(a, ')');
        },
        .array => try out.appendSlice(a, "()"),
        .extglob => |t| try out.appendSlice(a, t),
    };
}

// ---- a readable form of the tree, for tests and for the executor's debugging ----

fn dumpParts(w: *Io.Writer, parts: []const Part) Io.Writer.Error!void {
    for (parts) |pt| switch (pt) {
        .lit => |t| try w.writeAll(t),
        .squote => |t| try w.print("'{s}'", .{t}),
        .esc => |c| try w.print("\\{c}", .{c}),
        .dquote => |inner| {
            try w.writeAll("\"");
            try dumpParts(w, inner);
            try w.writeAll("\"");
        },
        .param => |q| {
            if (q.bang or q.index != null or q.op == .substr or q.op == .names or @backingInt(q.op) >= @backingInt(ParamOp.replace)) {
                try dumpBashParam(w, q);
                continue;
            }
            const colon: []const u8 = if (q.colon) ":" else "";
            switch (q.op) {
                .plain => if (lex.isName(q.name)) try w.print("${s}", .{q.name}) else try w.print("${{{s}}}", .{q.name}),
                .length => try w.print("${{#{s}}}", .{q.name}),
                else => {
                    const sym: []const u8 = switch (q.op) {
                        .default => "-",
                        .assign => "=",
                        .err => "?",
                        .alt => "+",
                        .suffix => "%",
                        .suffix_long => "%%",
                        .prefix => "#",
                        .prefix_long => "##",
                        else => "!BAD!",
                    };
                    try w.print("${{{s}{s}{s}", .{ q.name, colon, sym });
                    try dumpParts(w, q.word);
                    try w.writeAll("}");
                },
            }
        },
        .cmdsub => |c| {
            try w.writeAll("$(");
            try dumpList(w, c.body);
            try w.writeAll(")");
        },
        .backq => |c| {
            try w.writeAll("`");
            try dumpList(w, c.body);
            try w.writeAll("`");
        },
        .arith => |c| {
            try w.writeAll("$[[");
            try dumpParts(w, c.parts);
            try w.writeAll("]]");
        },
        .tilde => |t| try w.print("~{s}", .{t}),
        .procsub => |c| {
            try w.writeAll(if (c.out) ">(" else "<(");
            try dumpList(w, c.body);
            try w.writeAll(")");
        },
        .array => |a| {
            try w.writeAll("(");
            for (a.elems, 0..) |e, n| {
                if (n > 0) try w.writeAll(" ");
                if (e.key) |k| {
                    try w.writeAll("[");
                    try dumpParts(w, k);
                    try w.writeAll(if (e.append) "]+=" else "]=");
                }
                try dumpWord(w, e.value);
            }
            try w.writeAll(")");
        },
        .extglob => |t| try w.print("<{s}>", .{t}),
    };
}

fn dumpBashParam(w: *Io.Writer, q: Param) Io.Writer.Error!void {
    try w.writeAll("${");
    if (q.bang) try w.writeAll("!");
    if (q.op == .length) try w.writeAll("#");
    try w.writeAll(q.name);
    if (q.index) |ix| {
        try w.writeAll("[");
        try dumpParts(w, ix);
        try w.writeAll("]");
    }
    switch (q.op) {
        .plain, .length => {},
        .substr => {
            try w.writeAll(":");
            try dumpParts(w, q.word);
            if (q.colon) {
                try w.writeAll(":");
                try dumpParts(w, q.word2);
            }
        },
        .replace, .replace_all, .replace_prefix, .replace_suffix => {
            try w.writeAll(switch (q.op) {
                .replace => "/",
                .replace_all => "//",
                .replace_prefix => "/#",
                else => "/%",
            });
            try dumpParts(w, q.word);
            try w.writeAll("/");
            try dumpParts(w, q.word2);
        },
        .upper_first, .upper_all, .lower_first, .lower_all => {
            try w.writeAll(switch (q.op) {
                .upper_first => "^",
                .upper_all => "^^",
                .lower_first => ",",
                else => ",,",
            });
            try dumpParts(w, q.word);
        },
        .transform => try w.print("@{c}", .{q.modifier}),
        .names => try w.print("{c}", .{q.modifier}),
        else => {
            try w.writeAll(if (q.colon) ":-" else "-");
            try dumpParts(w, q.word);
        },
    }
    try w.writeAll("}");
}

fn dumpWord(w: *Io.Writer, word: Word) Io.Writer.Error!void {
    if (word.parts.len == 0) try w.writeAll("''") else try dumpParts(w, word.parts);
}

fn dumpRedirs(w: *Io.Writer, redirs: []const Redirect) Io.Writer.Error!void {
    for (redirs) |r| {
        try w.writeAll(" ");
        if (r.fd) |n| try w.print("{d}", .{n});
        const sym: []const u8 = switch (r.op) {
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
        };
        if (r.both) try w.writeAll("&");
        if (r.fd_var) |v| try w.print("{{{s}}}", .{v});
        try w.writeAll(sym);
        if (r.doc) |d| {
            try w.print("{s}{s}{s}{{", .{ if (d.quoted) "'" else "", d.delim, if (d.quoted) "'" else "" });
            try dumpParts(w, d.body);
            try w.writeAll("}");
        } else try dumpWord(w, r.target);
    }
}

fn dumpCommand(w: *Io.Writer, c: *const Command) Io.Writer.Error!void {
    switch (c.body) {
        .simple => |s| {
            var first = true;
            for (s.assigns) |as| {
                if (!first) try w.writeAll(" ");
                first = false;
                try w.writeAll(as.name);
                if (as.index) |ix| {
                    try w.writeAll("[");
                    try dumpParts(w, ix);
                    try w.writeAll("]");
                }
                try w.writeAll(if (as.append) "+=" else "=");
                try dumpParts(w, as.value.parts);
            }
            for (s.words) |word| {
                if (!first) try w.writeAll(" ");
                first = false;
                try dumpWord(w, word);
            }
        },
        .group => |l| {
            try w.writeAll("{ ");
            try dumpList(w, l);
            try w.writeAll("; }");
        },
        .subshell => |l| {
            try w.writeAll("( ");
            try dumpList(w, l);
            try w.writeAll(" )");
        },
        .if_cmd => |i| {
            for (i.branches, 0..) |b, n| {
                try w.writeAll(if (n == 0) "if " else "; elif ");
                try dumpList(w, b.cond);
                try w.writeAll("; then ");
                try dumpList(w, b.body);
            }
            if (i.else_body) |e| {
                try w.writeAll("; else ");
                try dumpList(w, e);
            }
            try w.writeAll("; fi");
        },
        .loop => |l| {
            try w.writeAll(if (l.until) "until " else "while ");
            try dumpList(w, l.cond);
            try w.writeAll("; do ");
            try dumpList(w, l.body);
            try w.writeAll("; done");
        },
        .for_cmd => |f| {
            try w.print("for {s}", .{f.name});
            if (f.words) |ws| {
                try w.writeAll(" in");
                for (ws) |word| {
                    try w.writeAll(" ");
                    try dumpWord(w, word);
                }
            }
            try w.writeAll("; do ");
            try dumpList(w, f.body);
            try w.writeAll("; done");
        },
        .case_cmd => |cs| {
            try w.writeAll("case ");
            try dumpWord(w, cs.word);
            try w.writeAll(" in");
            for (cs.arms) |arm| {
                try w.writeAll(" (");
                for (arm.patterns, 0..) |pat, n| {
                    if (n > 0) try w.writeAll("|");
                    try dumpWord(w, pat);
                }
                try w.writeAll(") ");
                try dumpList(w, arm.body);
                try w.writeAll(switch (arm.end) {
                    .stop => ";;",
                    .fall => ";&",
                    .test_next => ";;&",
                });
            }
            try w.writeAll(" esac");
        },
        .func => |f| {
            try w.print("{s}() ", .{f.name});
            try dumpCommand(w, f.body);
        },
        .dbracket => |cd| {
            try w.writeAll("[[ ");
            try dumpCond(w, cd);
            try w.writeAll(" ]]");
        },
        .arith_cmd => |a| {
            try w.writeAll("((");
            try dumpParts(w, a.parts);
            try w.writeAll("))");
            if (a.alt != null) try w.writeAll("?");
        },
        .for_arith => |f| {
            try w.writeAll("for ((");
            try dumpParts(w, f.init);
            try w.writeAll(";");
            try dumpParts(w, f.cond);
            try w.writeAll(";");
            try dumpParts(w, f.step);
            try w.writeAll(")); do ");
            try dumpList(w, f.body);
            try w.writeAll("; done");
        },
        .select_cmd => |f| {
            try w.print("select {s}", .{f.name});
            if (f.words) |ws| {
                try w.writeAll(" in");
                for (ws) |word| {
                    try w.writeAll(" ");
                    try dumpWord(w, word);
                }
            }
            try w.writeAll("; do ");
            try dumpList(w, f.body);
            try w.writeAll("; done");
        },
        .coproc => |cp| {
            try w.print("coproc {s} ", .{cp.name orelse "-"});
            try dumpCommand(w, cp.body);
        },
    }
    try dumpRedirs(w, c.redirs);
}

fn dumpCond(w: *Io.Writer, c: *const Cond) Io.Writer.Error!void {
    switch (c.*) {
        .word => |x| try dumpWord(w, x),
        .unary => |u| {
            try w.print("-{c} ", .{u.op});
            try dumpWord(w, u.arg);
        },
        .binary => |b| {
            try dumpWord(w, b.lhs);
            try w.print(" {s} ", .{@tagName(b.op)});
            try dumpWord(w, b.rhs);
        },
        .not => |x| {
            try w.writeAll("! ");
            try dumpCond(w, x);
        },
        .both => |x| {
            try dumpCond(w, x[0]);
            try w.writeAll(" && ");
            try dumpCond(w, x[1]);
        },
        .either => |x| {
            try dumpCond(w, x[0]);
            try w.writeAll(" || ");
            try dumpCond(w, x[1]);
        },
        .group => |x| {
            try w.writeAll("( ");
            try dumpCond(w, x);
            try w.writeAll(" )");
        },
    }
}

pub fn dumpList(w: *Io.Writer, list: List) Io.Writer.Error!void {
    for (list, 0..) |item, n| {
        if (n > 0) try w.writeAll("; ");
        try dumpAndOr(w, item.and_or);
        if (item.background) try w.writeAll(" &");
    }
}

fn dumpPipeline(w: *Io.Writer, pl: Pipeline) Io.Writer.Error!void {
    if (pl.timed) try w.writeAll(if (pl.time_posix) "time -p " else "time ");
    if (pl.negate) try w.writeAll("! ");
    for (pl.cmds, 0..) |c, n| {
        if (n > 0) try w.writeAll(" | ");
        try dumpCommand(w, c);
    }
}

fn dumpAndOr(w: *Io.Writer, ao: AndOr) Io.Writer.Error!void {
    try dumpPipeline(w, ao.first);
    for (ao.rest) |t| {
        try w.writeAll(if (t.op == .and_if) " && " else " || ");
        try dumpPipeline(w, t.pipeline);
    }
}

// ---- tests ----

const testing = std.testing;

/// Every command of `text`, each in readable form, separated by " | NL | ".
fn parseDump(arena: Allocator, text: []const u8) ![]const u8 {
    var p = Parser.initString(arena, text, 1);
    var out: Io.Writer.Allocating = .init(arena);
    var n: usize = 0;
    while (try p.next(arena)) |list| {
        if (n > 0) try out.writer.writeAll(" ## ");
        n += 1;
        try dumpList(&out.writer, list);
    }
    return out.written();
}

fn expectParse(want: []const u8, text: []const u8) !void {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const got = parseDump(arena_state.allocator(), text) catch |e| {
        std.debug.print("parsing {s}: {t}\n", .{ text, e });
        return e;
    };
    try testing.expectEqualStrings(want, got);
}

fn expectSyntax(line: u32, text: []const u8) !void {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var p = Parser.initString(arena, text, 1);
    while (p.next(arena)) |l| {
        if (l == null) {
            std.debug.print("expected a syntax error in: {s}\n", .{text});
            return error.TestUnexpectedResult;
        }
    } else |e| {
        if (e != error.Syntax) return e;
        try testing.expectEqual(line, p.err.?.line);
        try testing.expect(std.mem.startsWith(u8, p.err.?.msg, "Syntax error: "));
    }
}

test "simple commands, assignments, redirections" {
    try expectParse("echo a b", "echo a b");
    try expectParse("x=1 y=2 echo", "x=1 y=2 echo");
    try expectParse("x=1 y=", "x=1 y=");
    try expectParse("echo a=b", "echo a=b");
    try expectParse("echo >f", "echo >f");
    try expectParse("echo 2>f", "echo 2>f");
    try expectParse("echo a2 >g", "echo a2>g");
    try expectParse(" >f", ">f");
    try expectParse(" >f", ">f ");
    try expectParse("a=1 >f", "a=1 >f");
    try expectParse("echo >&2 2>&1 <&- >>f >|g <>h", "echo >&2 2>&1 <&- >>f >|g <>h");
    try expectParse("echo >a >b", ">a echo >b");
    try expectParse("echo then if fi", "echo then if fi");
    try expectParse("a=1 if", "a=1 if");
    try expectParse("echo a ## echo b", "echo a\necho b");
    try expectParse("echo a; echo b", "echo a; echo b");
    try expectParse("echo a &; echo b", "echo a & echo b");
}

test "and-or lists, pipelines, negation, separators" {
    try expectParse("a && b || c", "a && b || c");
    try expectParse("a && b", "a &&\n\nb");
    try expectParse("a | b | c", "a | b |\n c");
    try expectParse("! a | b", "! a | b");
    try expectParse("a && ! b", "a && ! b");
    try expectParse("a &; b", "a & b");
    try expectParse("a &", "a &");
    try expectParse("a; b &; c", "a; b & c");
    try expectParse("echo !", "echo !");
    try expectParse("a ## b", "a;\nb");
    try expectParse("a ## b", "a # one\n# two\n\nb # three");
}

test "compound commands" {
    try expectParse("{ a; b; }", "{ a; b; }");
    try expectParse("{ a; b; } >f 2>&1", "{ a\nb\n} >f 2>&1");
    try expectParse("( a; b )", "(a; b)");
    try expectParse("((a))?", "((a))");
    try expectParse("if a; then b; fi", "if a; then b; fi");
    try expectParse("if a; then b; elif c; then d; else e; fi", "if a\nthen b\nelif c\nthen d\nelse e\nfi");
    try expectParse("if a; then b; fi >f", "if a; then b; fi >f");
    try expectParse("while a; do b; done", "while a; do b; done");
    try expectParse("until a; do b; done | c", "until a; do b; done | c");
    try expectParse("for x in a b c; do echo; done", "for x in a b c; do echo; done");
    try expectParse("for x in a b; do echo; done", "for x in a b\ndo echo\ndone");
    try expectParse("for x; do echo; done", "for x; do echo; done");
    try expectParse("for x; do echo; done", "for x do echo; done");
    try expectParse("for x; do echo; done", "for x\ndo echo; done");
    try expectParse("for x in; do echo; done", "for x in; do echo; done");
    try expectParse("for x in a; do echo; done", "for x\nin a; do echo; done");
    try expectParse("for in in in in; do echo; done", "for in in in in; do echo; done");
    try expectParse("for if in do; do echo; done", "for if in do; do echo; done");
}

test "functions" {
    try expectParse("f() { a; }", "f() { a; }");
    try expectParse("f() { a; }", "f ( ) { a; }");
    try expectParse("f() { a; }", "f()\n{ a; }");
    try expectParse("f() ( a )", "f() (a)");
    try expectParse("f() { a; } >x", "f() { a; } >x");
    try expectParse("f() echo", "f() echo");
    try expectParse("f() if a; then b; fi", "f() if a; then b; fi");
    try expectParse("f() { a; } && g", "f() { a; } && g");
    try expectSyntax(1, "f$x() { a; }");
    try expectSyntax(1, "a b() { :; }");
    try expectParse("f() { :; }", "function f { :; }");
}

test "case" {
    try expectParse("case $x in (a) b;; (c|d) e;; esac", "case $x in a) b;; c|d) e;; esac");
    try expectParse("case x in (a) b;; (c) d;; esac", "case x in (a) b;; (c) d\nesac");
    try expectParse("case x in esac", "case x in esac");
    try expectParse("case x in esac", "case x\nin\nesac");
    try expectParse("case x in (a) ;; esac", "case x in a) ;; esac");
    try expectParse("case in in (in) echo in;; esac", "case in in in) echo in;; esac");
    try expectParse("case x in (a\\ b) echo;; esac", "case x in a\\ b) echo;; esac");
    try expectParse("case x in (\"a b\"|'c') :;; esac", "case x in (\"a b\"|'c') :;; esac");
    try expectParse("case x in (*) echo esac;; esac", "case x in *) echo esac;; esac");
    try expectParse("case x in (a) ( echo );; esac", "case x in a) (echo);; esac");
    try expectParse("case x in (a) echo;; esac | cat", "case x in a) echo;; esac | cat");
    try expectParse("case x in (a) b; c;; esac", "case x in\na)\nb\nc\n;;\nesac");
    try expectSyntax(1, "case x in a) :;; ;; esac");
    try expectSyntax(1, "case x in a|) :;; esac");
    try expectSyntax(1, "case x in a) :;; b) : esac");
    try expectSyntax(1, "case x in a)");
}

test "case patterns with parentheses and quotes" {
    try expectParse("case x in (a|\"b c\"|'d)'|\\)) :;; esac", "case x in (a|\"b c\"|'d)'|\\)) :;; esac");
    try expectParse("case $(echo \"a)\") in (\"a)\") :;; esac", "case $(echo \"a)\") in \"a)\") :;; esac");
    try expectParse("case x in ($(echo a)) :;; esac", "case x in $(echo a)) :;; esac");
    try expectParse("case x in (`a`|${y:-)}) :;; esac", "case x in `a`|${y:-)}) :;; esac");
}

test "words: quotes and escapes" {
    try expectParse("echo a'b c'\"d $x\"\\e", "echo a'b c'\"d $x\"\\e");
    try expectParse("echo ''", "echo ''");
    try expectParse("echo \"\"", "echo \"\"");
    try expectParse("echo ab", "echo a\\\nb");
    try expectParse("echo \"ab\"", "echo \"a\\\nb\"");
    try expectParse("echo 'a\\\nb'", "echo 'a\\\nb'");
    try expectParse("echo \"$ ` \\ a\\b\"", "echo \"\\$ \\` \\\\ a\\b\"");
    try expectParse("echo a#b", "echo a#b");
    try expectParse("echo $a$'b'", "echo $a$'b'");
    try expectParse("echo $", "echo $");
    try expectParse("echo ${$}${?}${#}${@}${*}${-}${!}${0}${9}", "echo $$$?$#$@$*$-$!$0$9");
    try expectParse("echo ${1}0", "echo $10");
    try expectParse("echo a=b | cat", "echo a=b | cat");
}

test "words: parameter expansions" {
    try expectParse("echo $x", "echo ${x}");
    try expectParse("echo ${x:-w} ${x-w} ${x:=w} ${x=w} ${x:?w} ${x?w} ${x:+w} ${x+w}", "echo ${x:-w} ${x-w} ${x:=w} ${x=w} ${x:?w} ${x?w} ${x:+w} ${x+w}");
    try expectParse("echo ${#x} ${x%p} ${x%%p} ${x#p} ${x##p}", "echo ${#x} ${x%p} ${x%%p} ${x#p} ${x##p}");
    try expectParse("echo ${x-}${x:-}", "echo ${x-}${x:-}");
    try expectParse("echo ${#}${#1}${#@}${##}${#?}", "echo ${#}${#1}${#@}${##}${#?}");
    try expectParse("echo ${#-x}", "echo ${#-x}");
    try expectParse("echo ${#-}", "echo ${#-}");
    try expectParse("echo ${x:-$(cmd \"a b\")}", "echo ${x:-$(cmd \"a b\")}");
    try expectParse("echo \"${x:-$(cmd \"a b\")}\"", "echo \"${x:-$(cmd \"a b\")}\"");
    try expectParse("echo ${x:-${y:-z}}", "echo ${x:-${y:-z}}");
    try expectParse("echo ${x%\"$y\"*}", "echo ${x%\"$y\"*}");
    try expectParse("echo ${x:-a b}", "echo ${x:-a b}");
    try expectParse("echo ${x:-}}", "echo ${x:-}}");
    try expectParse("echo ${x:-\\}}", "echo ${x:-\\}}");
    try expectParse("echo ${x:-'}'}", "echo ${x:-'}'}");
    try expectParse("echo ${x:-\"}\"}", "echo ${x:-\"}\"}");
    try expectParse("echo \"${x:-\"a b\"}\"", "echo \"${x:-\"a b\"}\"");
    try expectParse("echo \"${x:-'a'}\"", "echo \"${x:-'a'}\"");
    try expectParse("echo \"${x:-}}\"", "echo \"${x:-\\}}\"");
    try expectParse("echo ${10}", "echo ${10}");
    try expectParse("echo ${@:-a}", "echo ${@:-a}");
    try expectParse("echo ${x:0:3}", "echo ${x:0:3}");
    try expectSyntax(1, "echo ${x");
    try expectSyntax(1, "echo ${x:}");
    try expectSyntax(1, "echo ${x:-$(echo a})");
}

test "words: bad substitutions are kept for the executor" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    for ([_][]const u8{ "echo ${a b}", "echo ${}", "echo ${1x}" }) |text| {
        var p = Parser.initString(arena, text, 1);
        const list = (try p.next(arena)).?;
        const w = list[0].and_or.first.cmds[0].body.simple.words[1];
        try testing.expectEqual(ParamOp.bad, w.parts[0].param.op);
    }
}

test "tilde" {
    try expectParse("echo ~ ~/x ~root ~root/x", "echo ~ ~/x ~root ~root/x");
    try expectParse("echo ~ ~a$x \"~\" a~ \\~ '~'", "echo ~ ~a$x \"~\" a~ \\~ '~'");
    try expectParse("a=~ b=x:~/y:~ c=~:~", "a=~ b=x:~/y:~ c=~:~");
    try expectParse("echo a=~ --x=~/y", "echo a=~ --x=~/y");
    try expectParse("echo ${x:-~}", "echo ${x:-~}");
    try expectParse("echo \"${x:-~}\"", "echo \"${x:-~}\"");
    try expectParse("echo ${x:-~}", "echo ${x:-~}");
    try expectParse("for x in ~ ~/a; do :; done", "for x in ~ ~/a; do :; done");
    try expectParse("case ~ in (~/a) :;; esac", "case ~ in ~/a) :;; esac");
    try expectParse("cat <~/x >~", "cat <~/x >~");
}

test "command substitution, backquotes, arithmetic" {
    try expectParse("echo $(a; b)", "echo $(a; b)");
    try expectParse("echo $()", "echo $()");
    try expectParse("echo $(a | b)", "echo $(a | b)");
    try expectParse("echo $(( a ))", "echo $( (a) )");
    try expectParse("echo $(echo $(echo a))", "echo $(echo $(echo a))");
    try expectParse("echo \"$(echo \"a b\")\"", "echo \"$(echo \"a b\")\"");
    try expectParse("echo $(case x in (a) b;; esac)", "echo $(case x in a) b;; esac)");
    try expectParse("echo $(a)b", "echo $(a)b");
    try expectParse("echo $(a)", "echo $(a # c )\n)");
    try expectParse("echo `a`", "echo `a`");
    try expectParse("echo `a; b`", "echo `a; b`");
    try expectParse("echo \"`echo \"a\"`\"", "echo \"`echo \\\"a\\\"`\"");
    try expectParse("echo `echo `a``", "echo `echo \\`a\\``");
    try expectParse("echo `echo $a`", "echo `echo \\$a`");
    try expectParse("echo $[[1+2]]", "echo $((1+2))");
    try expectParse("echo $[[a+(b*c)]]", "echo $((a+(b*c)))");
    try expectParse("echo $[[ (1+2)*3 ]]", "echo $(( (1+2)*3 ))");
    try expectParse("echo $[[$x+$(y)]]", "echo $(($x+$(y)))");
    try expectParse("echo $[[${x:-3}+1]]", "echo $((${x:-3}+1))");
    try expectParse("echo $[[`a`]]", "echo $((`a`))");
    try expectParse("echo \"$[[1+2]]\"", "echo \"$((1+2))\"");
    try expectSyntax(1, "echo $((1+2");
    try expectSyntax(1, "echo $((a)b)");
    try expectSyntax(1, "echo $(a");
    try expectSyntax(1, "echo $(a))");
    try expectSyntax(1, "echo `a");
    try expectSyntax(1, "echo $((echo a); echo b)");
}

test "here-documents" {
    try expectParse("cat <<EOF{a\nb\n}", "cat <<EOF\na\nb\nEOF\n");
    try expectParse("cat <<EOF{}", "cat <<EOF\nEOF\n");
    try expectParse("cat <<EOF{a\n}", "cat <<EOF\na\n");
    try expectParse("cat <<EOF{}", "cat <<EOF");
    try expectParse("cat <<EOF{a\n} ## echo b", "cat <<EOF\na\nEOF\necho b");
    try expectParse("cat <<EOF{a\n} | cat ## echo", "cat <<EOF | cat\na\nEOF\necho");
    try expectParse("cat <<EOF{a $x\n}; echo b", "cat <<EOF; echo b\na $x\nEOF");
    try expectParse("cat <<-EOF{a\nb\n}", "cat <<-EOF\n\ta\n\t\tb\n\tEOF\n");
    try expectParse("cat <<'EOF'{$x `y`\n}", "cat <<'EOF'\n$x `y`\nEOF\n");
    try expectParse("cat <<'EOF'{$x `y`\n}", "cat <<\"EOF\"\n$x `y`\nEOF\n");
    try expectParse("cat <<'EOF'{a\\\nb\n}", "cat <<\\EOF\na\\\nb\nEOF\n");
    try expectParse("cat <<'EOF'{x\n}", "cat <<E\"O\"F\nx\nEOF\n");
    try expectParse("cat <<EOF{ab\n}", "cat <<EOF\na\\\nb\nEOF\n");
    try expectParse("cat <<EOF{$ ` \\ \\a \"q\" 's'\n}", "cat <<EOF\n\\$ \\` \\\\ \\a \"q\" 's'\nEOF\n");
    try expectParse("cat <<EOF{${x:-\"q\"} $[[x+1]] `y`\n}", "cat <<EOF\n${x:-\"q\"} $((x+1)) `y`\nEOF\n");
    try expectParse("cat <<EOF{$(a; b)\n}", "cat <<EOF\n$(a\nb)\nEOF\n");
    try expectParse("cat <<EOF{ EOF\n}", "cat <<EOF\n EOF\nEOF\n");
    try expectParse("cat <<A{a\n} <<B{b\n}", "cat <<A <<B\na\nA\nb\nB\n");
    try expectParse("cat <<EOF{a\n} ## echo", "cat <<EOF\na\nEOF\n\necho");
    try expectParse("echo $(cat <<EOF{x\n})", "echo $(cat <<EOF\nx\nEOF\n)");
    try expectParse("echo $(cat <<EOF{)\n})", "echo $(cat <<EOF\n)\nEOF\n)");
    try expectParse("while read x; do echo $x; done <<EOF{1\n2\n}", "while read x; do echo $x; done <<EOF\n1\n2\nEOF\n");
    try expectParse("cat 3<<EOF{a\n}", "cat 3<<EOF\na\nEOF\n");
    try expectSyntax(4, "echo a <<EOF\n$(\nEOF\n");
    try expectSyntax(1, "cat <<");
}

test "syntax errors and their lines" {
    try expectSyntax(1, "if");
    try expectSyntax(1, "if true; then fi");
    try expectSyntax(1, "fi");
    try expectSyntax(1, "done");
    try expectSyntax(1, "esac");
    try expectSyntax(1, "}");
    try expectSyntax(1, ")");
    try expectSyntax(1, "then");
    try expectSyntax(1, ";");
    try expectSyntax(1, "& ");
    try expectSyntax(1, "a & ; b");
    try expectSyntax(1, "a ;; b");
    try expectSyntax(1, "echo; ; echo");
    try expectSyntax(1, "{ echo a }");
    try expectSyntax(1, "{ }");
    try expectSyntax(1, "( )");
    try expectSyntax(1, "if ; then :; fi");
    try expectSyntax(1, "echo a |& |");
    try expectSyntax(1, "echo a | | cat");
    try expectSyntax(2, "echo a\n&& cat");
    try expectSyntax(1, "echo a | ! b");
    try expectSyntax(1, "! ! a");
    try expectSyntax(1, "!");
    try expectSyntax(1, "echo (a)");
    try expectSyntax(1, "echo a (b)");
    try expectSyntax(1, "echo >");
    try expectSyntax(1, "echo <<<");
    try expectSyntax(1, "echo \"x");
    try expectSyntax(1, "echo 'x");
    try expectSyntax(3, "echo a\necho b\nfi");
    try expectSyntax(1, "for ((i=0;i<3;i++)) :; done");
    try expectSyntax(1, "for 1x in a; do :; done");
    try expectSyntax(1, "for x in a b do echo; done");
    try expectSyntax(1, "if :; then :; else; fi");
    try expectSyntax(1, "if :; then :; else :; elif :; then :; fi");
    try expectSyntax(1, "while do :; done");
    try expectSyntax(1, "if :; then :; fi fi");
    try expectSyntax(1, "(echo a);;");
}

test "line numbers" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var p = Parser.initString(arena, "a\n\nif b\nthen\n  c d\n  e \"x\ny\" z\nfi\nf() {\n g\n}\ncat <<E\nbody\nE\nlast $(\nx) h\n", 1);
    const l1 = (try p.next(arena)).?;
    try testing.expectEqual(@as(u32, 1), l1[0].line);
    const l2 = (try p.next(arena)).?;
    const c2 = l2[0].and_or.first.cmds[0];
    try testing.expectEqual(@as(u32, 3), c2.line);
    const ifc = c2.body.if_cmd;
    try testing.expectEqual(@as(u32, 3), ifc.branches[0].cond[0].line);
    try testing.expectEqual(@as(u32, 5), ifc.branches[0].body[0].line);
    const e = ifc.branches[0].body[1].and_or.first.cmds[0].body.simple;
    try testing.expectEqual(@as(u32, 6), e.words[0].line);
    try testing.expectEqual(@as(u32, 6), e.words[1].line);
    try testing.expectEqual(@as(u32, 7), e.words[2].line);
    const l3 = (try p.next(arena)).?;
    try testing.expectEqual(@as(u32, 9), l3[0].line);
    const f = l3[0].and_or.first.cmds[0].body.func;
    try testing.expectEqual(@as(u32, 10), f.body.body.group[0].line);
    const l4 = (try p.next(arena)).?;
    try testing.expectEqual(@as(u32, 12), l4[0].line);
    const hd = l4[0].and_or.first.cmds[0].redirs[0].doc.?;
    try testing.expectEqual(@as(u32, 13), hd.line);
    const l5 = (try p.next(arena)).?;
    try testing.expectEqual(@as(u32, 15), l5[0].line);
    const w5 = l5[0].and_or.first.cmds[0].body.simple.words;
    try testing.expectEqual(@as(u32, 15), w5[1].line);
    try testing.expectEqual(@as(u32, 16), w5[2].line);
    try testing.expect((try p.next(arena)) == null);
}

test "one command at a time: later text is not parsed" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var p = Parser.initString(arena, "echo a\nexit 3\nfi fi (\n", 1);
    try testing.expect((try p.next(arena)) != null);
    try testing.expect((try p.next(arena)) != null);
    try testing.expectError(error.Syntax, p.next(arena));
    try testing.expectEqual(@as(u32, 3), p.err.?.line);
}

test "read from a reader as needed" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var r: Io.Reader = .fixed("echo a\ncat <<E\nx\nE\nif :; then\n  :\nfi\nlast");
    var p = Parser.initReader(arena, &r, 1);
    const l1 = (try p.next(arena)).?;
    try testing.expectEqual(@as(usize, 1), l1.len);
    // only the first line has been read
    try testing.expectEqual(@as(usize, 7), p.src.buf.items.len);
    _ = (try p.next(arena)).?;
    _ = (try p.next(arena)).?;
    const l4 = (try p.next(arena)).?;
    try testing.expectEqualStrings("last", l4[0].and_or.first.cmds[0].body.simple.words[0].parts[0].lit);
    try testing.expect((try p.next(arena)) == null);
}

test "deep nesting is an error, not a crash" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const text = try arena.alloc(u8, 2000);
    @memset(text, '(');
    try expectSyntax(1, text);
}

test "a long script from a reader" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var text: std.ArrayList(u8) = .empty;
    for (0..5000) |i| try text.print(arena, "echo $((a+b)) \"x\" | cat <<EOF\nline {d}\nEOF\n", .{i});
    try text.appendSlice(arena, "echo ");
    try text.appendNTimes(arena, 'w', 200_000);
    try text.append(arena, '\n');
    var r: Io.Reader = .fixed(text.items);
    var p = Parser.initReader(arena, &r, 1);
    var n: usize = 0;
    var last_line: u32 = 0;
    while (try p.next(arena)) |l| {
        n += 1;
        last_line = l[0].line;
    }
    try testing.expectEqual(@as(usize, 5001), n);
    try testing.expectEqual(@as(u32, 15001), last_line);
    // what was parsed has been dropped from the buffer
    try testing.expect(p.src.buf.items.len < text.items.len);
}

fn expectParseBash(want: []const u8, text: []const u8) !void {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var p = Parser.initString(arena, text, 1);
    p.bash = true;
    var out: Io.Writer.Allocating = .init(arena);
    var n: usize = 0;
    while (try p.next(arena)) |list| {
        if (n > 0) try out.writer.writeAll(" ## ");
        n += 1;
        try dumpList(&out.writer, list);
    }
    try testing.expectEqualStrings(want, out.written());
}

test "bash: [[ ]], (( )), for (( )), function, case terminators" {
    try expectParseBash("[[ a eq b* && ! -f x ]]", "[[ a == b* && ! -f x ]]");
    try expectParseBash("[[ ( a ne b ) || -n c ]]", "[[ ( a != b ) || -n c ]]");
    try expectParseBash("[[ x match ^a(b|c)+$ ]]", "[[ x =~ ^a(b|c)+$ ]]");
    try expectParseBash("(( i++ ))", "(( i++ ))");
    try expectParseBash("( ( a ) )", "((a) )");
    try expectParseBash("for ((i=0;i<3;i++)); do :; done", "for ((i=0;i<3;i++)); do :; done");
    try expectParseBash("for ((;;)); do :; done", "for ((;;)) { :; }");
    try expectParseBash("f() { :; }", "function f { :; }");
    try expectParseBash("f() { :; }", "function f() { :; }");
    try expectParseBash("a-b() { :; }", "a-b() { :; }");
    try expectParseBash("case x in (a) :;& (b) :;;& (c) :;; esac", "case x in a) :;& b) :;;& c) :;; esac");
    try expectParseBash("time -p a | b", "time -p a | b");
    try expectParseBash("time ! a", "! time a");
    try expectParseBash("select x in a b; do :; done", "select x in a b; do :; done");
}

test "bash: redirections, assignments, expansions" {
    try expectParseBash("cat <<<hi", "cat <<< hi");
    try expectParseBash("echo &>f", "echo &>f");
    try expectParseBash("echo &>>f", "echo &>> f");
    try expectParseBash("a 2>&1 | b", "a |& b");
    try expectParseBash("a+=b", "a+=b");
    try expectParseBash("a[1]=x", "a[1]=x");
    try expectParseBash("a[$i]+=x", "a[$i]+=x");
    try expectParseBash("a=(1 [k]=v [j]+=w)", "a=( 1\n [k]=v [j]+=w )");
    try expectParseBash("declare -a x=(1 2)", "declare -a x=(1 2)");
    try expectParseBash("echo ${x:1:2} ${x/a/b} ${x//a/b} ${!x} ${x^^} ${x@Q} ${#a[@]} ${a[1]}", "echo ${x:1:2} ${x/a/b} ${x//a/b} ${!x} ${x^^} ${x@Q} ${#a[@]} ${a[1]}");
    try expectParseBash("echo ${x/#a/b} ${x/%a/b} ${x,,} ${x:-d} ${!p*}", "echo ${x/#a/b} ${x/%a/b} ${x,,} ${x:-d} ${!p*}");
    try expectParseBash("cat <(a) >(b)", "cat <(a) >(b)");
    try expectParseBash("echo 'a\tb' 'x'", "echo $'a\\tb' $'x'");
    try expectParseBash("echo \"a b\"", "echo $\"a b\"");
}

test "bash under the name sh: what dash reads stays dash's, the rest is bash's" {
    // `$'a'` is `$` and a quoted string for dash; with `<<<` in the command it is bash's
    try expectParse("echo $'a'", "echo $'a'");
    try expectParse("cat <<<'a'", "cat <<< $'a'");
    // `&>f` is `&` and `>f` for dash
    try expectParse("echo &;  >f", "echo &>f");
    // `(( ))`: arithmetic, and dash's reading to choose from at run time
    try expectParse("((a))?", "((a))");
}

fn strictDump(arena: Allocator, text: []const u8) ![]const u8 {
    var p = Parser.initString(arena, text, 1);
    p.strict = true;
    var out: Io.Writer.Allocating = .init(arena);
    var n: usize = 0;
    while (try p.next(arena)) |list| {
        if (n > 0) try out.writer.writeAll(" ## ");
        n += 1;
        try dumpList(&out.writer, list);
    }
    return out.written();
}

fn expectStrict(want: []const u8, text: []const u8) !void {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    try testing.expectEqualStrings(want, try strictDump(arena_state.allocator(), text));
}

fn expectStrictSyntax(msg: []const u8, text: []const u8) !void {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var p = Parser.initString(arena, text, 1);
    p.strict = true;
    while (p.next(arena)) |l| {
        if (l == null) {
            std.debug.print("expected a syntax error in: {s}\n", .{text});
            return error.TestUnexpectedResult;
        }
    } else |e| {
        if (e != error.Syntax) return e;
        try testing.expectEqualStrings(msg, p.err.?.msg);
    }
}

test "strict: dash's grammar and nothing else, in one pass" {
    // what the lenient rule reads as bash's is dash's reading here: a word, a `$`, two tokens
    try expectStrict("[[ a ]]", "[[ a ]]");
    try expectStrict("echo $'a'", "echo $'a'");
    try expectStrict("echo &;  >f", "echo &>f");
    // (a `${ }` of bash's is a bad substitution, which the executor reports)
    try expectStrict("echo ${x!BAD!:0:3}", "echo ${x:0:3}");
    try expectStrict("echo ${x!BAD!/a/b}", "echo ${x/a/b}");
    try expectStrict("echo ${!!BAD!x}", "echo ${!x}");
    try expectStrict("x+=1", "x+=1");
    try expectStrict("a[1]=x", "a[1]=x");
    try expectStrict("function f", "function f");
    try expectStrict("time a", "time a");
    try expectStrict("select x", "select x");
    try expectStrict("coproc a", "coproc a");
    try expectStrict("( ( 1 ) )", "((1))");
    // what dash rejects, with dash's message
    try expectStrictSyntax("Syntax error: \"(\" unexpected", "a=(1 2)");
    try expectStrictSyntax("Syntax error: \"&\" unexpected", "echo a |& b");
    try expectStrictSyntax("Syntax error: redirection unexpected", "cat <<< x");
    try expectStrictSyntax("Syntax error: \"&\" unexpected", "case x in a) :;& b) :;; esac");
    try expectStrictSyntax("Syntax error: \"(\" unexpected", "cat <(a)");
    try expectStrictSyntax("Syntax error: Bad for loop variable", "for ((i=0;i<3;i++)); do :; done");
    try expectStrictSyntax("Syntax error: \"}\" unexpected", "function f { :; }");
    try expectStrictSyntax("Syntax error: Bad function name", "f-g() { :; }");
    try expectStrictSyntax("Syntax error: Bad function name", "1f() { :; }");
}
