//! The sed applet's compiled script: what sed_parse.zig makes and
//! sed_exec.zig runs. Plain data; the only behaviour here is the
//! regular-expression holder.
const regex = @import("regex.zig");

/// A compiled regular expression and its number of groups.
pub const Re = struct {
    re: regex.Regex,
    nsub: usize,
    /// -z with the M flag: the lines of the buffer end at NUL, not at
    /// newline. regex.zig knows newline only, so the regex is compiled
    /// with the bytes 0 and 10 exchanged and searches an exchanged copy
    /// of the text.
    swap: bool = false,
};

pub const AddrKind = enum {
    /// `N`
    line,
    /// `$`
    last,
    /// `/RE/` (and `\cREc`); `re` null is the empty regex: the last one used
    re,
    /// `first~step`
    step,
    /// `0` of `0,/RE/`
    zero,
    /// second address only: `+N`
    plus,
    /// second address only: `~N`
    mult,
};

pub const Addr = struct {
    kind: AddrKind,
    n: u64 = 0,
    step: u64 = 0,
    re: ?*Re = null,
};

/// The case conversions of a replacement (`\U \L \u \l \E`).
pub const CaseOp = enum { upper, lower, upper_one, lower_one, end };

/// One piece of a replacement.
pub const Part = union(enum) {
    lit: []const u8,
    /// A group; 0 is the whole match (`&`, `\0`).
    group: u8,
    case: CaseOp,
};

pub const Subst = struct {
    /// Null: the last regex used.
    re: ?*Re,
    parts: []const Part,
    global: bool = false,
    print: bool = false,
    /// Replace the nth match (and, with `global`, the ones after).
    nth: usize = 1,
    /// An index into `Program.outs`: `s///w FILE`.
    out: ?usize = null,
};

pub const Cmd = struct {
    a1: ?Addr = null,
    a2: ?Addr = null,
    negate: bool = false,
    op: u8,
    /// The text of `a i c`, a file name of `r R w W`, a label until resolved.
    text: []const u8 = "",
    /// The exit status of `q Q`; the width of `l` (null: the default).
    num: ?u64 = null,
    /// `b t T`: the index to go to (`cmds.len`: the end of the script);
    /// `{`: the index of its `}`.
    target: usize = 0,
    sub: ?*const Subst = null,
    map: ?*const [256]u8 = null,
    /// `w W`: an index into `Program.outs`.
    out: usize = 0,
    /// Range state: running, and for `addr,+N` and `addr,~N` where it ends.
    active: bool = false,
    end_line: u64 = 0,
};

pub const Program = struct {
    cmds: []Cmd,
    /// The files `w W s///w` write, each once, in order of appearance.
    outs: []const []const u8,
    /// The script began with `#n`.
    quiet: bool,
};
