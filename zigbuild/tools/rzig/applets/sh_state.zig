//! The shell's state: everything a command can read or change, as a value
//! that can be cloned. There is no fork in this shell: a subshell, a
//! command substitution and each stage of a pipeline run in this process
//! on a clone (`Shell.clone`), and what the clone changes does not reach
//! the parent.
//!
//! What a clone holds, and how it is kept apart:
//!
//! - Variables and functions are layers (`VarScope`, `FuncScope`): a clone
//!   starts an empty layer on top of its parent's and writes into that, so
//!   cloning costs nothing; the parent is not run while its clone is.
//! - The options, the positional parameters, `$0`, `$?`, the logical
//!   working directory, the traps and the table of file descriptors are
//!   plain values, copied.
//! - The working directory is an open `Io.Dir` with a reference count
//!   (`DirRef`); `cd` makes a new one for the shell that did it. The
//!   process's own directory is never changed.
//! - What is shared (`Global`): the arena, the base streams (`ctx.in`,
//!   `ctx.out`, `ctx.err`), the applet table, the background jobs and the
//!   list of open files (flushed at exit).
//!
//! File descriptors are the table `fds` (numbers 0 to 9) of `Stream`s: the
//! shell's own streams (`.base`), `/dev/null`, an open file, an in-memory
//! buffer (a pipe between pipeline stages, a here-document, a command
//! substitution's output) or closed. `2>&1` is a copy of one table entry
//! into another, so both then share the one stream.
//!
//! The option flags (`set -e`, `set -o noglob`, ...) and the names they go
//! by are first, as the applet's command line (`sh -eu -o noglob`) and the
//! `set` built-in both read them.
//!
//! The name the shell was called by is one flag, `Shell.bash` (see sh.zig's
//! header: bash 5.3 under "bash", dash and bash where dash has an error under
//! "sh"); `shopt` (the `shopt` options: extglob, nullglob, dotglob, nocasematch,
//! nocaseglob, globstar, failglob: `Shopt`, the one place they live),
//! `abort_line` (an error of bash's that ends one command line) and `script_bash`
//! (a script about to run as bash) go with it.
//!
//! A variable (`Var`) may be an array (`arr`, sh_array.zig) and have the attributes
//! `integer`, `lower` and `upper`; a layer owns the arrays it made and a clone copies
//! one before it changes it (`arrayForWrite`, `newArray`; a `local` or a temporary
//! assignment that hides one clears its owner). `getVar` of an array is its element
//! 0. The call stack that FUNCNAME, BASH_SOURCE and BASH_LINENO show is `frames`
//! (`Frame`, pushed by a function call and by `source`), with `base_src` (the
//! script) and the file each function was defined in (`Global.func_src`); sh_vars.zig
//! makes the arrays from them, and PIPESTATUS from `pipe_st`.
//!
//! `Opt` has dash's options first and then the ones only bash has (`errtrace functrace posix
//! braceexpand hashall histexpand history keyword onecmd physical`): the dash listings and letters
//! stop at the first of them, sh_opts.zig has bash's names, letters and listings. `Shopt` has
//! every option of bash 5.3. A shell also holds the traps ERR, DEBUG, RETURN (`ptraps`, a clone has
//! them with `set -E` and `set -T`), BASH_COMMAND (`cur_cmd`, `cur_text`), the directory stack
//! `dirstack` (the entries below the working directory) and, shared (`Global`), the command hash
//! `hashed`, the process substitutions of the command running `procsubs`, the functions with the
//! trace attribute `traced`, the exported functions `exported_funcs` and the completion
//! specifications `specs`.
//!
//! The options and their letters are dash's (`set -o` lists them in this
//! order): errexit -e, noglob -f, ignoreeof -I, interactive -i, monitor
//! -m, noexec -n, stdin -s, xtrace -x, verbose -v, vi -V, emacs -E,
//! noclobber -C, allexport -a, notify -b, nounset -u, privileged -p,
//! nolog and pipefail and debug (no letter). The ones that mean something
//! only to a terminal (ignoreeof, monitor, vi, emacs, notify, nolog,
//! debug, privileged) are stored and listed and have no other effect;
//! `interactive` cannot be switched on (this shell has no interactive
//! mode: the caller reports it).
const std = @import("std");
const builtin = @import("builtin");
const Io = std.Io;
const Allocator = std.mem.Allocator;
const applet = @import("applet.zig");
const parse = @import("sh_parse.zig");
const fsmode = @import("fsmode.zig");
const sh_array = @import("sh_array.zig");
pub const Array = sh_array.Array;

pub const Opt = enum {
    errexit,
    noglob,
    ignoreeof,
    interactive,
    monitor,
    noexec,
    stdin,
    xtrace,
    verbose,
    vi,
    emacs,
    noclobber,
    allexport,
    notify,
    nounset,
    privileged,
    nolog,
    pipefail,
    debug,
    // bash's options that dash has not (after these the listings and letters of dash
    // stop: `count` below): errtrace functrace posix braceexpand hashall histexpand history
    // keyword onecmd physical. sh_opts.zig has their names, letters and listings.
    errtrace,
    functrace,
    posix,
    braceexpand,
    hashall,
    histexpand,
    history,
    keyword,
    onecmd,
    physical,

    /// The option's single letter, 0 when it has none.
    pub fn letter(o: Opt) u8 {
        return switch (o) {
            .errexit => 'e',
            .noglob => 'f',
            .ignoreeof => 'I',
            .interactive => 'i',
            .monitor => 'm',
            .noexec => 'n',
            .stdin => 's',
            .xtrace => 'x',
            .verbose => 'v',
            .vi => 'V',
            .emacs => 'E',
            .noclobber => 'C',
            .allexport => 'a',
            .notify => 'b',
            .nounset => 'u',
            .privileged => 'p',
            .nolog, .pipefail, .debug => 0,
            .errtrace, .functrace, .posix, .braceexpand, .hashall, .histexpand, .history, .keyword, .onecmd, .physical => 0,
        };
    }
};

/// How many options dash has (they come first): the listings and the letters of dash stop here.
const count: usize = @backingInt(Opt.errtrace);

/// The option a `-x` letter names.
pub fn fromLetter(c: u8) ?Opt {
    if (c == 0) return null;
    for (0..count) |i| {
        const o: Opt = @fromBackingInt(@intCast(i));
        if (o.letter() == c) return o;
    }
    return null;
}

/// The option a `-o NAME` name names.
pub fn fromName(name: []const u8) ?Opt {
    return std.meta.stringToEnum(Opt, name);
}

/// `fromName` for the strict switch: only the names dash has.
pub fn fromNameDash(name: []const u8) ?Opt {
    const o = fromName(name) orelse return null;
    return if (@backingInt(o) < count) o else null;
}

/// What a new shell has on: bash's braceexpand and hashall (the third default, interactive-comments, is the shopt option).
const default_bits: u32 = (@as(u32, 1) << @backingInt(Opt.braceexpand)) | (@as(u32, 1) << @backingInt(Opt.hashall));

pub const Options = struct {
    bits: u32 = default_bits,

    pub fn get(o: Options, which: Opt) bool {
        return o.bits & (@as(u32, 1) << @backingInt(which)) != 0;
    }

    pub fn set(o: *Options, which: Opt, on: bool) void {
        const m = @as(u32, 1) << @backingInt(which);
        if (on) o.bits |= m else o.bits &= ~m;
    }

    /// `set -o` (or `sh -o`): "Current option settings", then one line
    /// for each option, its name padded to 16 columns and on or off.
    pub fn listPlain(o: Options, w: *Io.Writer) Io.Writer.Error!void {
        try w.writeAll("Current option settings\n");
        for (0..count) |i| {
            const which: Opt = @fromBackingInt(@intCast(i));
            try w.print("{s:<16}{s}\n", .{ @tagName(which), if (o.get(which)) "on" else "off" });
        }
    }

    /// `set +o`: the commands that would restore the settings.
    pub fn listCommands(o: Options, w: *Io.Writer) Io.Writer.Error!void {
        for (0..count) |i| {
            const which: Opt = @fromBackingInt(@intCast(i));
            try w.print("set {s}o {s}\n", .{ if (o.get(which)) "-" else "+", @tagName(which) });
        }
    }
};

test "letters and names" {
    try std.testing.expectEqual(Opt.errexit, fromLetter('e').?);
    try std.testing.expectEqual(Opt.noexec, fromLetter('n').?);
    try std.testing.expect(fromLetter('Z') == null);
    try std.testing.expect(fromLetter(0) == null);
    try std.testing.expectEqual(Opt.pipefail, fromName("pipefail").?);
    try std.testing.expect(fromName("nonesuch") == null);
}

test "set, get, listings" {
    var o: Options = .{};
    try std.testing.expect(!o.get(.nounset));
    o.set(.nounset, true);
    o.set(.xtrace, true);
    o.set(.xtrace, false);
    try std.testing.expect(o.get(.nounset));
    try std.testing.expect(!o.get(.xtrace));
    var buf: [1024]u8 = undefined;
    var w: Io.Writer = .fixed(&buf);
    try o.listPlain(&w);
    try std.testing.expect(std.mem.indexOf(u8, w.buffered(), "nounset         on\n") != null);
    try std.testing.expect(std.mem.indexOf(u8, w.buffered(), "errexit         off\n") != null);
    var w2: Io.Writer = .fixed(&buf);
    try o.listCommands(&w2);
    try std.testing.expect(std.mem.indexOf(u8, w2.buffered(), "set -o nounset\n") != null);
    try std.testing.expect(std.mem.indexOf(u8, w2.buffered(), "set +o errexit\n") != null);
}

// ---------------------------------------------------------------------
// the shell's state

pub const is_windows = builtin.os.tag == .windows;

/// The text of a script as the shell reads it. On Windows a CR before a line
/// feed, and one at the very end, is not part of the script: GNU make for
/// Windows hands its recipes over with CR LF line ends (a temporary `.sh` file,
/// or the text of `-c`), and so does any script an editor there saved. The
/// project's busybox shell read them so; without it `cc -c a.c -o a.o` got the
/// output name `a.o` plus a CR, and `{ ...; }` no closing brace (the Windows
/// acceptance run of 2026-12-20). Any other CR stays. Elsewhere (linux, macOS)
/// the text is as it is: dash and bash take a CR for a character there.
pub fn scriptText(arena: std.mem.Allocator, text: []const u8) std.mem.Allocator.Error![]const u8 {
    return scriptTextOs(arena, text, is_windows);
}

/// `scriptText` for either kind of system, so that every OS tests the rule.
pub fn scriptTextOs(arena: std.mem.Allocator, text: []const u8, windows: bool) std.mem.Allocator.Error![]const u8 {
    if (!windows or std.mem.indexOfScalar(u8, text, '\r') == null) return text;
    const out = try arena.alloc(u8, text.len);
    var n: usize = 0;
    for (text, 0..) |c, i| {
        if (c == '\r' and (i + 1 == text.len or text[i + 1] == '\n')) continue;
        out[n] = c;
        n += 1;
    }
    return out[0..n];
}

test "scriptText: CR LF line ends of a script on Windows, nothing elsewhere" {
    const t = std.testing;
    var arena_state: std.heap.ArenaAllocator = .init(t.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const table = [_][2][]const u8{
        .{ "echo a\r\necho b\r\n", "echo a\necho b\n" },
        .{ "cc -c a.c -o a.o\r", "cc -c a.c -o a.o" },
        .{ "{ echo a; }\r\n", "{ echo a; }\n" },
        .{ "cat <<E\r\nh\r\nE\r\n", "cat <<E\nh\nE\n" },
        .{ "a\rb\n", "a\rb\n" },
        .{ "a\r\r\nb", "a\r\nb" },
        .{ "\r\n", "\n" },
        .{ "\r", "" },
        .{ "", "" },
        .{ "echo a\necho b\n", "echo a\necho b\n" },
    };
    for (table) |c| {
        try t.expectEqualStrings(c[1], try scriptTextOs(arena, c[0], true));
        try t.expectEqualStrings(c[0], try scriptTextOs(arena, c[0], false));
    }
    // text without a CR is the same slice
    const plain: []const u8 = "echo a\n";
    try t.expectEqual(plain.ptr, (try scriptTextOs(arena, plain, true)).ptr);
}

/// The letters of `$-` for the options that are on, in dash's order.
pub fn flagString(o: Options, arena: Allocator) Allocator.Error![]const u8 {
    var buf: std.ArrayList(u8) = .empty;
    for ("pubaCEVvxsnmiIfe") |c| if (fromLetter(c)) |opt| if (o.get(opt)) try buf.append(arena, c);
    return buf.items;
}

/// A shell variable name: a letter or `_`, then letters, digits and `_`.
pub fn isName(s: []const u8) bool {
    if (s.len == 0 or std.ascii.isDigit(s[0])) return false;
    for (s) |c| if (!(std.ascii.isAlphanumeric(c) or c == '_')) return false;
    return true;
}

pub const sig_names = [_][]const u8{
    "EXIT", "HUP",  "INT",  "QUIT", "ILL",    "TRAP",   "ABRT",  "BUS",  "FPE",  "KILL", "USR1",
    "SEGV", "USR2", "PIPE", "ALRM", "TERM",   "STKFLT", "CHLD",  "CONT", "STOP", "TSTP", "TTIN",
    "TTOU", "URG",  "XCPU", "XFSZ", "VTALRM", "PROF",   "WINCH", "IO",   "PWR",  "SYS",
};
pub const nsig = sig_names.len;

/// The signal number (0 for EXIT) a trap or kill operand names: a number,
/// or a name with or without `SIG`.
pub fn sigNumber(name: []const u8) ?usize {
    if (name.len > 0 and std.ascii.isDigit(name[0])) {
        const n = std.fmt.parseInt(usize, name, 10) catch return null;
        return if (n < nsig) n else null;
    }
    var n = name;
    if (std.ascii.startsWithIgnoreCase(n, "SIG")) n = n[3..];
    for (sig_names, 0..) |s, i| if (std.ascii.eqlIgnoreCase(s, n)) return i;
    return null;
}

/// `sigNumber` as dash reads a signal: a number or a bare name (`INT`, never `SIGINT`).
pub fn sigNumberDash(name: []const u8) ?usize {
    if (name.len > 0 and std.ascii.isDigit(name[0])) return sigNumber(name);
    for (sig_names, 0..) |s, i| if (std.ascii.eqlIgnoreCase(s, name)) return i;
    return null;
}

pub const Trap = union(enum) { default, ignore, cmd: []const u8 };
pub const TrapTable = [nsig]Trap;
/// What a shell with no traps points to: shared, never written.
const no_traps: TrapTable = @splat(.default);

/// The one stream of an open file: a reader and a writer on the same
/// descriptor, both unbuffered-by-the-OS but buffered here and flushed
/// after every command, before a program is started and at exit.
pub const FileStream = struct {
    file: Io.File,
    readable: bool,
    writable: bool,
    closed: bool = false,
    r: Io.File.Reader,
    w: Io.File.Writer,

    pub fn flush(fs: *FileStream) void {
        if (fs.closed or !fs.writable) return;
        fs.w.interface.flush() catch {};
    }
};

pub const InBuf = struct { data: []const u8, r: Io.Reader };
pub const OutBuf = struct { w: Io.Writer.Allocating };

pub const Stream = union(enum) {
    closed,
    /// The shell's own stdin, stdout or stderr (what `ctx` was given).
    base: u8,
    null_dev,
    file: *FileStream,
    inbuf: *InBuf,
    outbuf: *OutBuf,

    pub fn same(a: Stream, b: Stream) bool {
        if (std.meta.activeTag(a) != std.meta.activeTag(b)) return false;
        return switch (a) {
            .closed, .null_dev => true,
            .base => |x| x == b.base,
            .file => |p| p == b.file,
            .inbuf => |p| p == b.inbuf,
            .outbuf => |p| p == b.outbuf,
        };
    }
};

/// The writer of a descriptor that is closed (or not open for writing):
/// it takes what is written into a small buffer, and the error comes when
/// the buffer is flushed or full (`Shell.checkClosed` flushes it after each
/// command), so that a command that writes nothing is not in error.
pub const ClosedWriter = struct {
    buf: [4096]u8 = undefined,
    writer: Io.Writer = undefined,

    fn init(c: *ClosedWriter) void {
        c.writer = .{ .vtable = &vtable, .buffer = &c.buf };
    }

    const vtable: Io.Writer.VTable = .{ .drain = drain };

    fn drain(w: *Io.Writer, data: []const []const u8, splat: usize) Io.Writer.Error!usize {
        _ = w;
        _ = data;
        _ = splat;
        return error.WriteFailed;
    }
};

/// A background job: an external program not yet waited for, or a
/// command that ran to its end already (the limit that `&` has here).
pub const Job = struct {
    pid: i64,
    child: ?std.process.Child = null,
    status: ?u8 = null,
    /// `wait` has reported it (`wait -n` takes the next one that has not been).
    reaped: bool = false,
    /// The command as `jobs` shows it.
    text: []const u8 = "",
};

/// The buffer of the /dev/null writer: a writer with no buffer at all makes
/// `Reader.streamRemaining` assert when an applet copies a file into it.
var null_storage: [4096]u8 = undefined;

pub const Hashed = struct { path: []const u8, hits: u32 = 0 };

/// A process substitution of the command being run: the temporary file, and for
/// `>( )` the command that reads it once the command that used it has ended.
pub const ProcSub = struct {
    path: []const u8,
    body: ?parse.List = null,
    /// The stream a redirection opened on the file of a `>( )`: closing it (`exec 3>&-`)
    /// is when the command of a substitution that outlives its command gets its input.
    fs: ?*FileStream = null,
};

/// What every clone shares.
pub const Global = struct {
    arena: Allocator,
    io: Io,
    ctx: *applet.Ctx,
    jobs: std.ArrayList(*Job) = .empty,
    next_pid: i64 = 40000,
    /// The background program the last `&` started (taken by the shell that asked).
    pending_job: ?*Job = null,
    files: std.ArrayList(*FileStream) = .empty,
    tmp_count: u32 = 0,
    null_w: Io.Writer.Discarding = .init(&null_storage),
    closed_w: ClosedWriter = .{},
    closed_ready: bool = false,
    pid: i64 = 1,
    ppid: i64 = 0,
    aliases: std.StringArrayHashMapUnmanaged([]const u8) = .empty,
    /// The file each function was defined in (BASH_SOURCE), by its body.
    func_src: std.AutoHashMapUnmanaged(*const parse.Command, []const u8) = .empty,
    /// When the shell started, and the offset `SECONDS=n` sets (bash).
    start_ns: i96 = 0,
    seconds_offset: i64 = 0,
    /// The state of RANDOM.
    random: u64 = 0,
    /// The command hash table of `hash` (name to path, and how often it was used).
    hashed: std.StringArrayHashMapUnmanaged(Hashed) = .empty,
    /// Process substitutions made by the command that is running, to be undone (sh_procsub.zig).
    procsubs: std.ArrayList(ProcSub) = .empty,
    /// `exec > >(cmd)`: the substitutions that outlive the command, run when the shell ends.
    ps_persist: std.ArrayList(ProcSub) = .empty,
    /// The command running is an `exec` with redirections only: its substitutions stay.
    keep_ps: bool = false,
    /// The functions that have the trace attribute (`declare -ft`): they inherit the DEBUG and RETURN traps.
    traced: std.StringHashMapUnmanaged(void) = .empty,
    /// The functions marked for export (`export -f`).
    exported_funcs: std.StringHashMapUnmanaged(void) = .empty,
    /// The builtins `enable -n` switched off (none can be: the table stays empty).
    disabled: std.StringHashMapUnmanaged(void) = .empty,
    /// The completion specifications `complete` stored (command name to its options).
    specs: std.StringArrayHashMapUnmanaged([]const u8) = .empty,

    /// Makes the stream of an open file.
    pub fn newFile(g: *Global, file: Io.File, readable: bool, writable: bool) Allocator.Error!*FileStream {
        const fs = try g.arena.create(FileStream);
        const rb: []u8 = if (readable) try g.arena.alloc(u8, 4096) else &.{};
        const wb: []u8 = if (writable) try g.arena.alloc(u8, 4096) else &.{};
        fs.* = .{
            .file = file,
            .readable = readable,
            .writable = writable,
            .r = file.readerStreaming(g.io, rb),
            .w = file.writerStreaming(g.io, wb),
        };
        try g.files.append(g.arena, fs);
        return fs;
    }

    pub fn newInBuf(g: *Global, data: []const u8) Allocator.Error!*InBuf {
        const b = try g.arena.create(InBuf);
        b.* = .{ .data = data, .r = .fixed(data) };
        return b;
    }

    pub fn newOutBuf(g: *Global) Allocator.Error!*OutBuf {
        const b = try g.arena.create(OutBuf);
        b.* = .{ .w = .init(g.arena) };
        return b;
    }

    /// Writes out what is buffered: the open files, and the shell's own stdout and
    /// stderr, so that what the shell prints and what programs print (and what
    /// goes to stdout and to stderr when both are one file) keep their order.
    pub fn flushAll(g: *Global) void {
        for (g.files.items) |fs| fs.flush();
        g.ctx.out.flush() catch {};
        g.ctx.err.flush() catch {};
    }

    pub fn closeFile(g: *Global, fs: *FileStream) void {
        if (fs.closed) return;
        fs.flush();
        fs.file.close(g.io);
        fs.closed = true;
        for (g.files.items, 0..) |f, i| if (f == fs) {
            _ = g.files.swapRemove(i);
            break;
        };
    }

    /// Flushes and closes every file that is still open (at exit).
    pub fn closeAll(g: *Global) void {
        while (g.files.items.len > 0) g.closeFile(g.files.items[g.files.items.len - 1]);
    }
};

pub const DirRef = struct {
    dir: Io.Dir,
    refs: u32 = 1,
    owned: bool = false,

    pub fn release(r: *DirRef, io: Io) void {
        r.refs -= 1;
        if (r.refs == 0 and r.owned) r.dir.close(io);
    }
};

pub const Var = struct {
    value: ?[]const u8 = null,
    exported: bool = false,
    readonly: bool = false,
    /// An array (bash): `value` is null then; `$a` is element 0.
    arr: ?*Array = null,
    /// `declare -i`: assignments are arithmetic expressions.
    integer: bool = false,
    /// `declare -l` and `declare -u`: the value is lower- or upper-cased when assigned.
    lower: bool = false,
    upper: bool = false,
};

/// `shopt` options: the one place they live (sh_builtin.zig `shopt` sets them).
/// The ones the shell honours: extglob (the parser, `fnmatch`'s groups),
/// nullglob, dotglob, nocaseglob, failglob (pathname expansion), nocasematch
/// (`case`, `[[ ]]`, `${v/p/r}`). globstar (glob.zig `walkStar`), lastpipe, inherit_errexit, xpg_echo and sourcepath
/// are honoured too (sh_opts.zig says where); the rest are stored.
pub const Shopt = struct {
    extglob: bool = false,
    nullglob: bool = false,
    dotglob: bool = false,
    nocasematch: bool = false,
    nocaseglob: bool = false,
    globstar: bool = false,
    failglob: bool = false,
    // the other options of bash 5.3, stored, and honoured where sh_opts.zig says
    array_expand_once: bool = false,
    assoc_expand_once: bool = false,
    autocd: bool = false,
    bash_source_fullpath: bool = false,
    cdable_vars: bool = false,
    cdspell: bool = false,
    checkhash: bool = false,
    checkjobs: bool = false,
    checkwinsize: bool = true,
    cmdhist: bool = true,
    compat31: bool = false,
    compat32: bool = false,
    compat40: bool = false,
    compat41: bool = false,
    compat42: bool = false,
    compat43: bool = false,
    compat44: bool = false,
    complete_fullquote: bool = true,
    direxpand: bool = false,
    dirspell: bool = false,
    execfail: bool = false,
    expand_aliases: bool = false,
    extdebug: bool = false,
    extquote: bool = true,
    force_fignore: bool = true,
    globasciiranges: bool = true,
    globskipdots: bool = true,
    gnu_errfmt: bool = false,
    histappend: bool = false,
    histreedit: bool = false,
    histverify: bool = false,
    hostcomplete: bool = true,
    huponexit: bool = false,
    inherit_errexit: bool = false,
    interactive_comments: bool = true,
    lastpipe: bool = false,
    lithist: bool = false,
    localvar_inherit: bool = false,
    localvar_unset: bool = false,
    login_shell: bool = false,
    mailwarn: bool = false,
    no_empty_cmd_completion: bool = false,
    noexpand_translation: bool = false,
    patsub_replacement: bool = true,
    progcomp: bool = true,
    progcomp_alias: bool = false,
    promptvars: bool = true,
    restricted_shell: bool = false,
    shift_verbose: bool = false,
    sourcepath: bool = true,
    varredir_close: bool = false,
    xpg_echo: bool = false,
};

/// One level of the call stack that FUNCNAME, BASH_SOURCE and BASH_LINENO
/// show: a function call or a sourced file.
pub const Frame = struct {
    /// The function's name, or "source".
    name: []const u8,
    is_func: bool,
    /// BASH_SOURCE: the file the function was defined in, or the sourced file.
    src: []const u8,
    /// BASH_LINENO: the line of the caller.
    call_line: u32,
    prev: ?*const Frame = null,
};

pub const Entry = struct {
    name: []const u8,
    v: Var,
    removed: bool = false,
};

/// A layer of variables; a clone's layer sits on its parent's.
pub const VarScope = struct {
    parent: ?*const VarScope = null,
    map: std.StringArrayHashMapUnmanaged(Entry) = .empty,
};

pub const FuncScope = struct {
    parent: ?*const FuncScope = null,
    /// null: the function was unset in this layer.
    map: std.StringHashMapUnmanaged(?*const parse.Command) = .empty,
};

const SavedLocal = struct { name: []const u8, entry: ?Entry };

pub const LocalFrame = struct {
    saved: std.ArrayList(SavedLocal) = .empty,
    prev: ?*LocalFrame = null,
    /// `local -`: the options as the function found them.
    opts: ?Options = null,
};

/// Control flow that unwinds the executor: `exit` (the status is in
/// `Shell.exit_status`), `break` and `continue` (levels in
/// `Shell.flow_n`), `return`.
pub const Flow = error{ Exit, Break, Continue, Return };

pub const Shell = struct {
    g: *Global,
    vars: *VarScope,
    funcs: *FuncScope,
    opts: Options = .{},
    params: []const []const u8 = &.{},
    name0: []const u8 = "sh",
    cwd: *DirRef,
    /// The logical working directory.
    pwd: []const u8 = "",
    fds: [10]Stream = .{ .{ .base = 0 }, .{ .base = 1 }, .{ .base = 2 }, .closed, .closed, .closed, .closed, .closed, .closed, .closed },
    /// `$?`.
    status: u8 = 0,
    /// `$!`.
    last_bg: ?i64 = null,
    /// Shared between a shell and its clones until one of them sets a trap
    /// (`setTrap` then makes a table of its own).
    traps: *const TrapTable = &no_traps,
    /// bash: `trap` in a subshell lists the parent's traps until the subshell sets one.
    shown_traps: ?*const TrapTable = null,
    lineno: u32 = 0,
    loop_depth: u32 = 0,
    /// Levels left for a `break` or `continue` that is unwinding.
    flow_n: u32 = 0,
    in_function: u32 = 0,
    locals: ?*LocalFrame = null,
    /// The status `exit` (or a fatal error) ends this shell with.
    exit_status: u8 = 0,
    /// Above 0: `set -e` does not apply (a condition, the left of && or
    /// ||, a negated pipeline).
    no_errexit: u32 = 0,
    /// The environment for programs, rebuilt when an exported variable
    /// changes.
    env_cache: ?*std.process.Environ.Map = null,
    /// getopts: the position inside a cluster of options and the OPTIND
    /// the shell itself last stored.
    optpos: usize = 0,
    optind_set: []const u8 = "",
    /// The last EXIT trap has run (it runs once).
    exit_trap_done: bool = false,
    /// The status of the last command substitution of the command being
    /// expanded (the status of a command that is only assignments).
    cmdsub_status: ?u8 = null,
    /// The next simple command is a background job: a program is started
    /// and not waited for.
    bg_spawn: bool = false,
    /// The last simple command was a function call (`set -e` has looked
    /// at what ran inside it).
    last_was_func: bool = false,
    /// Inside a script run by `.`: `return` ends it.
    in_dot: u32 = 0,
    /// While a trap action runs: the status the shell had when it began (what
    /// `exit` and `return` without a number use).
    trap_status: ?u8 = null,
    /// The file creation mask this shell has set, and the one of the shell it was
    /// cloned from: the mask belongs to the process, so a clone puts the parent's
    /// back when it ends.
    umask_cur: u32 = 0,
    umask_parent: u32 = 0,
    /// The shell was called "bash" (or started as `bash` by a script's `#!`
    /// line, or as a command): bash's behaviour throughout. Else it is "sh":
    /// dash's, and bash's where dash reports an error. A clone has its
    /// parent's.
    bash: bool = false,
    /// RZIG_SH_STRICT was "1" in the environment this shell started with and the name
    /// is not bash: the shell is dash and nothing else (sh.zig, "The strict switch").
    /// Read once, never changed; a clone has its parent's.
    strict: bool = false,
    /// The `shopt` options (`extglob`: the parser reads `@(a|b)` as one word).
    shopt: Shopt = .{},
    /// The shell runs the text of `-c`: bash ends it with 127 (not 1) on an unbound variable.
    c_string: bool = false,
    /// The call stack for FUNCNAME, BASH_SOURCE, BASH_LINENO (innermost first).
    frames: ?*const Frame = null,
    /// The script file this shell runs (BASH_SOURCE's last element, `main` in
    /// FUNCNAME); null for `-c` and for a script read from standard input.
    base_src: ?[]const u8 = null,
    /// The file the commands being run come from (`source`d file, script), for
    /// the functions defined now (BASH_SOURCE of a call); null: `$0`.
    cur_src: ?[]const u8 = null,
    /// The statuses of the last foreground pipeline (PIPESTATUS).
    pipe_st: []const u8 = &.{},
    /// The name of the function about to be called (for the call stack).
    call_name: []const u8 = "",
    /// An error of bash's ends the command line being run (not the shell): the
    /// shell reading commands goes on with the next line (`state.abortLine`).
    abort_line: bool = false,
    /// Set by the caller of a script that is to run as bash (`#!/bin/bash`),
    /// read by `runShellScript` and put back at once.
    script_bash: bool = false,
    /// The directory stack of `pushd` (the entries below the working directory).
    dirstack: []const []const u8 = &.{},
    /// The traps ERR, DEBUG and RETURN (indexes `sh_trap.ERR` and so on).
    ptraps: [3]Trap = .{ .default, .default, .default },
    /// BASH_COMMAND: the command being run (its text is made when asked, sh_print.zig);
    /// not changed while a trap runs.
    cur_cmd: ?*const parse.Command = null,
    /// BASH_COMMAND when it is not a command's text (a section of `for ((;;))`); null otherwise.
    cur_text: ?[]const u8 = null,
    /// `$?` as it was when `return` ran: the status a RETURN trap sees (null: none returned).
    ret_status: ?u8 = null,
    /// A DEBUG, ERR or RETURN trap is running: it does not trigger itself.
    in_ptrap: bool = false,

    /// `NAME: LINE: message` on this shell's stderr.
    pub noinline fn say(sh: *Shell, comptime fmt: []const u8, args: anytype) void {
        const w = sh.writer(2);
        // bash writes `NAME: line N: message`, dash `NAME: N: message`
        if (sh.bash) return w.print("{s}: line {d}: " ++ fmt ++ "\n", .{ sh.name0, sh.lineno } ++ args) catch {};
        w.print("{s}: {d}: " ++ fmt ++ "\n", .{ sh.name0, sh.lineno } ++ args) catch {};
    }

    // ---- variables ----

    /// The name a variable is kept under: as it is, on every OS (the shell's
    /// names are case sensitive; on Windows only the environment it hands to
    /// programs is not, see `envMap` and `newWith`).
    fn key(sh: *const Shell, name: []const u8, buf: []u8) []const u8 {
        _ = sh;
        _ = buf;
        return name;
    }

    /// The variable `name` as the innermost layer that has it says; null
    /// when it is unset (or was never there).
    pub fn varEntry(sh: *const Shell, name: []const u8) ?Entry {
        var buf: [128]u8 = undefined;
        const k = sh.key(name, &buf);
        var s: ?*const VarScope = sh.vars;
        while (s) |sc| : (s = sc.parent) {
            if (sc.map.get(k)) |e| return if (e.removed) null else e;
        }
        return null;
    }

    /// The value of a plain variable, null when unset.
    pub fn getVar(sh: *const Shell, name: []const u8) ?[]const u8 {
        const e = sh.varEntry(name) orelse return null;
        if (e.v.arr) |a| return a.elem0();
        return e.v.value;
    }

    pub fn putEntry(sh: *Shell, name: []const u8, e: Entry) Allocator.Error!void {
        var buf: [128]u8 = undefined;
        const k = sh.key(name, &buf);
        const old = sh.varEntry(name);
        if ((old != null and old.?.v.exported) or (!e.removed and e.v.exported)) sh.env_cache = null;
        const gop = try sh.vars.map.getOrPut(sh.g.arena, k);
        if (!gop.found_existing) gop.key_ptr.* = try sh.g.arena.dupe(u8, k);
        gop.value_ptr.* = e;
    }

    pub const SetError = error{ReadOnly} || Allocator.Error;

    /// Assigns `name`; `error.ReadOnly` for a read-only variable.
    pub fn setVar(sh: *Shell, name: []const u8, value0: []const u8) SetError!void {
        // Windows: PATH written with colons (`PATH="$HOME/.cargo/bin:$PATH"`) is kept with `;`
        const value = if (is_windows and name.len == 4 and std.mem.eql(u8, name, "PATH")) try @import("winpath.zig").pathList(sh.g.arena, value0) else value0;
        // bash: SECONDS=n counts from n
        if (sh.bash and name.len == 7 and std.mem.eql(u8, name, "SECONDS"))
            @import("sh_vars.zig").setSeconds(sh, std.fmt.parseInt(i64, std.mem.trim(u8, value, " \t\n"), 10) catch 0);
        const cur = sh.varEntry(name);
        if (cur) |e| if (e.v.readonly) return error.ReadOnly;
        if (cur) |e| if (e.v.arr != null) {
            // `a=x` on an array sets element 0
            const a = (try sh.arrayForWrite(name)).?;
            if (a.assoc) try a.setKey(sh.g.arena, "0", try sh.caseAttr(e.v, value)) else try a.setIdx(sh.g.arena, 0, try sh.caseAttr(e.v, value));
            return;
        };
        var v: Var = if (cur) |e| e.v else .{};
        // names and values are arena strings that nothing changes: no copy
        v.value = try sh.caseAttr(v, value);
        if (sh.opts.get(.allexport)) v.exported = true;
        try sh.putEntry(name, .{ .name = name, .v = v });
    }

    /// `value` with the case attribute of `v` (declare -l, -u) applied.
    pub fn caseAttr(sh: *Shell, v: Var, value: []const u8) Allocator.Error![]const u8 {
        if (v.lower) return std.ascii.allocLowerString(sh.g.arena, value);
        if (v.upper) return std.ascii.allocUpperString(sh.g.arena, value);
        return value;
    }

    /// The array of `name` as this shell may change it: the array itself when
    /// this layer owns it, else a copy that this layer now owns. Null when the
    /// variable is not an array.
    pub fn arrayForWrite(sh: *Shell, name: []const u8) Allocator.Error!?*Array {
        const e = sh.varEntry(name) orelse return null;
        const a = e.v.arr orelse return null;
        if (a.owner == @as(?*const anyopaque, sh.vars)) return a;
        const c = try a.clone(sh.g.arena);
        c.owner = sh.vars;
        var ne = e;
        ne.v.arr = c;
        try sh.putEntry(name, ne);
        return c;
    }

    /// Makes `name` an (empty) array of the given kind, replacing what it was
    /// and keeping its marks; the result is owned by this layer.
    pub fn newArray(sh: *Shell, name: []const u8, assoc: bool) Allocator.Error!*Array {
        var v: Var = if (sh.varEntry(name)) |e| e.v else .{};
        const a = try sh_array.create(sh.g.arena, assoc, sh.vars);
        v.arr = a;
        v.value = null;
        try sh.putEntry(name, .{ .name = name, .v = v });
        return a;
    }

    pub fn unsetVar(sh: *Shell, name: []const u8) SetError!void {
        const cur = sh.varEntry(name) orelse return;
        if (cur.v.readonly) return error.ReadOnly;
        // bash: unsetting a variable that an outer function made local removes that local, and the
        // value it hid shows through (dynamic scope); in the function that made it, it stays local
        if (sh.bash and !sh.isLocalHere(name)) {
            var f: ?*LocalFrame = if (sh.locals) |l| l.prev else null;
            while (f) |fr| : (f = fr.prev) {
                for (fr.saved.items, 0..) |sv, i| if (std.mem.eql(u8, sv.name, name)) {
                    _ = fr.saved.orderedRemove(i);
                    sh.restoreEntry(name, sv.entry);
                    return;
                };
            }
        }
        if (sh.vars.parent == null) {
            var buf: [128]u8 = undefined;
            const k = sh.key(name, &buf);
            if (cur.v.exported) sh.env_cache = null;
            _ = sh.vars.map.orderedRemove(k);
            return;
        }
        try sh.putEntry(name, .{ .name = name, .v = .{}, .removed = true });
    }

    /// Removes a variable whatever its marks (undoing a temporary assignment).
    pub fn forceUnset(sh: *Shell, name: []const u8) void {
        if (sh.vars.parent == null) {
            var buf: [128]u8 = undefined;
            const k = sh.key(name, &buf);
            if (sh.vars.map.get(k)) |e| if (e.v.exported) {
                sh.env_cache = null;
            };
            _ = sh.vars.map.orderedRemove(k);
            return;
        }
        sh.putEntry(name, .{ .name = name, .v = .{}, .removed = true }) catch {};
    }

    /// Puts a variable back as `e` says (null: unset).
    pub fn restoreEntry(sh: *Shell, name: []const u8, e: ?Entry) void {
        if (e) |x| sh.putEntry(name, x) catch {} else sh.forceUnset(name);
    }

    /// Marks `name` exported (creating it unset when it has no value).
    pub fn setExport(sh: *Shell, name: []const u8, on: bool) Allocator.Error!void {
        var v: Var = if (sh.varEntry(name)) |e| e.v else .{};
        v.exported = on;
        try sh.putEntry(name, .{ .name = name, .v = v });
    }

    pub fn setReadonly(sh: *Shell, name: []const u8) Allocator.Error!void {
        var v: Var = if (sh.varEntry(name)) |e| e.v else .{};
        v.readonly = true;
        try sh.putEntry(name, .{ .name = name, .v = v });
    }

    /// Every variable as it stands (the layers merged), sorted by name;
    /// variables that are only marked (no value) are in it too.
    pub fn allVars(sh: *const Shell) Allocator.Error![]const Entry {
        const arena = sh.g.arena;
        var layers: std.ArrayList(*const VarScope) = .empty;
        var s: ?*const VarScope = sh.vars;
        while (s) |sc| : (s = sc.parent) try layers.append(arena, sc);
        var merged: std.StringArrayHashMapUnmanaged(Entry) = .empty;
        var i = layers.items.len;
        while (i > 0) {
            i -= 1;
            var it = layers.items[i].map.iterator();
            while (it.next()) |kv| try merged.put(arena, kv.key_ptr.*, kv.value_ptr.*);
        }
        var out: std.ArrayList(Entry) = .empty;
        for (merged.values()) |e| if (!e.removed) try out.append(arena, e);
        std.mem.sortUnstable(Entry, out.items, {}, struct {
            fn less(_: void, a: Entry, b: Entry) bool {
                return std.mem.lessThan(u8, a.name, b.name);
            }
        }.less);
        return out.items;
    }

    /// The environment a program gets: the exported variables that have a
    /// value.
    pub fn envMap(sh: *Shell) Allocator.Error!*const std.process.Environ.Map {
        if (sh.env_cache) |m| return m;
        const m = try sh.g.arena.create(std.process.Environ.Map);
        m.* = .init(sh.g.arena);
        // Windows: the environment's names are case-insensitive (PATH and Path
        // are one variable), the shell's are not. Two exported names that
        // differ only in case collide there: the one written in upper case
        // (PATH) wins, else the later in byte order. So the spellings that are
        // not all upper case go in first.
        const passes: usize = if (is_windows) 2 else 1;
        for (0..passes) |pass| {
            for (try sh.allVars()) |e| {
                if (!e.v.exported) continue;
                const val = e.v.value orelse continue;
                if (!std.process.Environ.Map.validateKeyForPut(e.name)) continue;
                if (is_windows and (pass == 1) != isUpperName(e.name)) continue;
                try m.put(e.name, val);
            }
        }
        // `export -f`: an exported function travels as BASH_FUNC_name%% (a bash reads it back)
        var fit = sh.g.exported_funcs.keyIterator();
        while (fit.next()) |k| if (sh.findFunc(k.*)) |body| {
            const fkey = try std.mem.concat(sh.g.arena, u8, &.{ "BASH_FUNC_", k.*, "%%" });
            try m.put(fkey, try @import("sh_print.zig").exportText(sh.g.arena, body));
        };
        sh.env_cache = m;
        return m;
    }

    // ---- local variables ----

    pub fn makeLocal(sh: *Shell, name: []const u8) Allocator.Error!void {
        const frame = sh.locals orelse blk: {
            const f = try sh.g.arena.create(LocalFrame);
            f.* = .{};
            sh.locals = f;
            break :blk f;
        };
        for (frame.saved.items) |sv| if (std.mem.eql(u8, sv.name, name)) return;
        // the array that is hidden must never be changed in place
        if (sh.varEntry(name)) |e| if (e.v.arr) |a| {
            a.owner = null;
        };
        // as dash does, the local starts out with the value the variable had
        try frame.saved.append(sh.g.arena, .{ .name = try sh.g.arena.dupe(u8, name), .entry = sh.varEntry(name) });
    }

    /// Whether `name` was made local by the function running now.
    pub fn isLocalHere(sh: *const Shell, name: []const u8) bool {
        const frame = sh.locals orelse return false;
        for (frame.saved.items) |sv| if (std.mem.eql(u8, sv.name, name)) return true;
        return false;
    }

    /// Puts back what a function's `local`s hid.
    pub fn restoreLocals(sh: *Shell, frame: *LocalFrame) void {
        var i = frame.saved.items.len;
        while (i > 0) {
            i -= 1;
            const sv = frame.saved.items[i];
            sh.restoreEntry(sv.name, sv.entry);
        }
        if (frame.opts) |o| sh.opts = o;
    }

    /// `local -`: the options go back to what they are now when the
    /// function ends.
    pub fn makeLocalOptions(sh: *Shell) Allocator.Error!void {
        const frame = sh.locals orelse blk: {
            const f = try sh.g.arena.create(LocalFrame);
            f.* = .{};
            sh.locals = f;
            break :blk f;
        };
        if (frame.opts == null) frame.opts = sh.opts;
    }

    // ---- functions ----

    pub fn findFunc(sh: *const Shell, name: []const u8) ?*const parse.Command {
        var s: ?*const FuncScope = sh.funcs;
        while (s) |sc| : (s = sc.parent) {
            if (sc.map.get(name)) |f| return f;
        }
        return null;
    }

    pub fn defineFunc(sh: *Shell, name: []const u8, body: ?*const parse.Command) Allocator.Error!void {
        try sh.funcs.map.put(sh.g.arena, try sh.g.arena.dupe(u8, name), body);
        if (body) |b| try sh.g.func_src.put(sh.g.arena, b, sh.cur_src orelse sh.name0);
    }

    // ---- clones ----

    /// A copy for a subshell, a command substitution or a pipeline stage:
    /// changes to variables, functions, options, parameters, traps,
    /// descriptors and the working directory stay in the copy. End its
    /// use with `release`.
    pub fn clone(sh: *Shell) Allocator.Error!*Shell {
        const g = sh.g;
        const c = try g.arena.create(Shell);
        c.* = sh.*;
        const vs = try g.arena.create(VarScope);
        vs.* = .{ .parent = sh.vars };
        c.vars = vs;
        const fs = try g.arena.create(FuncScope);
        fs.* = .{ .parent = sh.funcs };
        c.funcs = fs;
        sh.cwd.refs += 1;
        // a subshell has no traps of its parent's to run; ignored signals stay ignored
        for (sh.traps) |t| if (t == .cmd) {
            const own = try g.arena.create(TrapTable);
            own.* = sh.traps.*;
            for (own) |*x| if (x.* == .cmd) {
                x.* = .default;
            };
            c.traps = own;
            if (sh.bash) c.shown_traps = sh.shown_traps orelse sh.traps;
            break;
        };
        // ERR is inherited by a subshell with `set -E`, DEBUG and RETURN with `set -T`
        if (!sh.opts.get(.errtrace)) c.ptraps[0] = .default;
        if (!sh.opts.get(.functrace)) {
            c.ptraps[1] = .default;
            c.ptraps[2] = .default;
        }
        c.umask_parent = sh.umask_cur;
        c.locals = null;
        c.bg_spawn = false;
        c.cmdsub_status = null;
        c.exit_trap_done = false;
        c.flow_n = 0;
        c.exit_status = 0;
        return c;
    }

    pub fn setTrap(sh: *Shell, n: usize, t: Trap) Allocator.Error!void {
        const own = try sh.g.arena.create(TrapTable);
        own.* = sh.traps.*;
        own[n] = t;
        sh.traps = own;
        sh.shown_traps = null;
    }

    pub fn release(sh: *Shell) void {
        sh.cwd.release(sh.g.io);
        if (sh.umask_cur != sh.umask_parent) _ = fsmode.setUmask(sh.umask_parent);
    }

    // ---- streams ----

    pub fn reader(sh: *Shell, fd: usize) *Io.Reader {
        return switch (sh.fds[fd]) {
            .base => |n| if (n == 0) sh.g.ctx.in else Io.Reader.ending,
            .file => |f| if (f.readable and !f.closed) &f.r.interface else Io.Reader.ending,
            .inbuf => |b| &b.r,
            .closed, .null_dev, .outbuf => Io.Reader.ending,
        };
    }

    fn closedWriter(sh: *Shell) *Io.Writer {
        if (!sh.g.closed_ready) {
            sh.g.closed_w.init();
            sh.g.closed_ready = true;
        }
        return &sh.g.closed_w.writer;
    }

    /// After a command: whether it wrote into a closed descriptor.
    pub fn checkClosed(sh: *Shell) bool {
        const g = sh.g;
        if (!g.closed_ready) return true;
        const w = &g.closed_w.writer;
        if (w.end == 0) return true;
        w.end = 0;
        return false;
    }

    pub fn writer(sh: *Shell, fd: usize) *Io.Writer {
        return switch (sh.fds[fd]) {
            .base => |n| switch (n) {
                1 => sh.g.ctx.out,
                2 => sh.g.ctx.err,
                else => sh.closedWriter(),
            },
            .null_dev => &sh.g.null_w.writer,
            .file => |f| if (f.writable and !f.closed) &f.w.interface else sh.closedWriter(),
            .outbuf => |b| &b.w.writer,
            .closed, .inbuf => sh.closedWriter(),
        };
    }

    // ---- parameters ----

    /// The value of a special or positional parameter that has one single
    /// value: `$?` `$$` `$!` `$#` `$-` `$0` `$1`... and LINENO; null for
    /// anything else (and for an unset positional parameter).
    pub fn special(sh: *Shell, name: []const u8) Allocator.Error!?[]const u8 {
        const arena = sh.g.arena;
        if (name.len == 0) return null;
        if (std.ascii.isDigit(name[0])) {
            const n = std.fmt.parseInt(usize, name, 10) catch return null;
            if (n == 0) return sh.name0;
            if (n > sh.params.len) return null;
            return sh.params[n - 1];
        }
        if (name.len == 1) switch (name[0]) {
            '?' => return try std.fmt.allocPrint(arena, "{d}", .{sh.status}),
            '$' => return try std.fmt.allocPrint(arena, "{d}", .{sh.g.pid}),
            '!' => return if (sh.last_bg) |p| try std.fmt.allocPrint(arena, "{d}", .{p}) else "",
            '#' => return try std.fmt.allocPrint(arena, "{d}", .{sh.params.len}),
            '-' => return if (sh.bash) try @import("sh_opts.zig").bashFlags(sh) else try flagString(sh.opts, arena),
            else => return null,
        };
        if (std.mem.eql(u8, name, "LINENO")) return try std.fmt.allocPrint(arena, "{d}", .{sh.lineno});
        if (sh.bash) return try @import("sh_vars.zig").dynamic(sh, name);
        return null;
    }
};

/// Whether the locale named by LC_ALL, else LC_CTYPE, else LANG is a UTF-8 one.
pub fn utf8Locale(lc_all: ?[]const u8, lc_ctype: ?[]const u8, lang: ?[]const u8) bool {
    const v = for ([_]?[]const u8{ lc_all, lc_ctype, lang }) |x| {
        if (x) |t| if (t.len > 0) break t;
    } else return false;
    return std.ascii.findIgnoreCase(v, "utf-8") != null or std.ascii.findIgnoreCase(v, "utf8") != null;
}

/// The same for a shell's variables.
pub fn shellUtf8(sh: *const Shell) bool {
    return utf8Locale(sh.getVar("LC_ALL"), sh.getVar("LC_CTYPE"), sh.getVar("LANG"));
}

/// What bash 5.3 says about itself (the shell called "bash").
pub const bash_version = "5.3.0(1)-release";

/// `$BASH_VERSINFO[0..5]` of bash 5.3: major, minor, patch, build, status,
/// and the machine type.
pub fn bashVersinfo() [6][]const u8 {
    return .{ "5", "3", "0", "1", "release", bashMachine() };
}

/// The Darwin release the system says ("24.5.0"), the one bash puts in
/// OSTYPE (its major number) and in MACHTYPE (all of it). Kept in a static
/// buffer: the answer cannot change while the process runs.
var rel_buf: [64]u8 = undefined;
var rel_len: usize = 0;
var mach_buf: [128]u8 = undefined;

fn darwinRelease() []const u8 {
    if (comptime !builtin.os.tag.isDarwin()) return "";
    if (rel_len == 0) {
        var len: usize = rel_buf.len;
        if (std.c.sysctlbyname("kern.osrelease", &rel_buf, &len, null, 0) == 0 and len > 1) {
            rel_len = len - 1;
        } else {
            @memcpy(rel_buf[0..5], "0.0.0");
            rel_len = 5;
        }
    }
    return rel_buf[0..rel_len];
}

/// HOSTTYPE: the CPU as bash's configure names it (macOS says arm64 for aarch64).
pub fn bashHostType() []const u8 {
    if (comptime builtin.os.tag.isDarwin() and builtin.cpu.arch == .aarch64) return "arm64";
    return comptime @tagName(builtin.cpu.arch);
}

/// OSTYPE: linux-gnu, darwin and its major release (darwin24), msys on Windows.
pub fn bashOsType() []const u8 {
    switch (builtin.os.tag) {
        .linux => return "linux-gnu",
        .windows => return "msys",
        .macos => {
            const rel = darwinRelease();
            const dot = std.mem.indexOfScalar(u8, rel, '.') orelse rel.len;
            return std.fmt.bufPrint(mach_buf[96..], "darwin{s}", .{rel[0..dot]}) catch "darwin";
        },
        else => return @tagName(builtin.os.tag),
    }
}

/// MACHTYPE (the last element of BASH_VERSINFO): cpu-vendor-os.
pub fn bashMachine() []const u8 {
    const arch = comptime @tagName(builtin.cpu.arch);
    return switch (builtin.os.tag) {
        .linux => arch ++ "-pc-linux-gnu",
        .macos => std.fmt.bufPrint(mach_buf[0..96], "{s}-apple-darwin{s}", .{ bashHostType(), darwinRelease() }) catch "arm64-apple-darwin",
        .windows => arch ++ "-pc-msys",
        else => arch ++ "-unknown-" ++ @tagName(builtin.os.tag),
    };
}

/// The variables a shell called "bash" has: BASH (the path that started it),
/// BASH_VERSION and BASH_VERSINFO (an array: `bashVersinfo` has the elements),
/// and what sh_vars.zig `initBash` sets (HOSTNAME, OSTYPE, UID, SHLVL, ...).
pub fn setBashVars(sh: *Shell, path: []const u8) !void {
    try sh.setVar("BASH", path);
    try sh.setVar("BASH_VERSION", bash_version);
    try @import("sh_vars.zig").initBash(sh);
}

pub fn processId() i64 {
    if (builtin.os.tag == .linux) return std.os.linux.getpid();
    if (builtin.os.tag == .windows) return std.os.windows.GetCurrentProcessId();
    if (builtin.link_libc or builtin.os.tag.isDarwin()) return std.c.getpid();
    return 1;
}

pub fn parentProcessId() i64 {
    if (builtin.os.tag == .linux) return std.os.linux.getppid();
    if (builtin.os.tag == .windows) {
        // the process that created this one (it may be gone: the number is still its)
        var info: std.os.windows.PROCESS.BASIC_INFORMATION = undefined;
        const rc = std.os.windows.ntdll.NtQueryInformationProcess(std.os.windows.GetCurrentProcess(), .BasicInformation, &info, @sizeOf(std.os.windows.PROCESS.BASIC_INFORMATION), null);
        return if (rc == .SUCCESS) @intCast(info.InheritedFromUniqueProcessId) else 0;
    }
    if (builtin.link_libc or builtin.os.tag.isDarwin()) return std.c.getppid();
    return 0;
}

/// A shell that starts from nothing but an environment and a working
/// directory, as a program started by the shell would: the environment's
/// variables (exported), the defaults the shell sets, `dir` (a reference
/// taken by the caller) and its logical name, from PWD when that names the
/// directory, else the real path.
pub fn newWith(g: *Global, name0: []const u8, env: *const std.process.Environ.Map, dir: *DirRef) !*Shell {
    const arena = g.arena;
    const vs = try arena.create(VarScope);
    vs.* = .{};
    const fs = try arena.create(FuncScope);
    fs.* = .{};
    const sh = try arena.create(Shell);
    sh.* = .{ .g = g, .vars = vs, .funcs = fs, .cwd = dir, .name0 = name0, .strict = strictEnv(env) };
    sh.umask_cur = fsmode.umask() & 0o777;
    sh.umask_parent = sh.umask_cur;
    var it = env.iterator();
    while (it.next()) |kv| {
        const v: Var = .{ .value = try arena.dupe(u8, kv.value_ptr.*), .exported = true };
        var nm = kv.key_ptr.*;
        // Windows writes the search path as "Path", the system's directory as
        // "SystemRoot": scripts say PATH, SYSTEMROOT ... (the names MSYS2's
        // bash upper-cases, winpath.envName; the other names stay as they are)
        if (is_windows) nm = @import("winpath.zig").envName(nm);
        const name = try arena.dupe(u8, nm);
        try sh.putEntry(name, .{ .name = name, .v = v });
    }
    try sh.setVar("IFS", " \t\n");
    try sh.setVar("PS1", "$ ");
    try sh.setVar("PS2", "> ");
    try sh.setVar("PS4", "+ ");
    try sh.setVar("OPTIND", "1");
    sh.optind_set = "1";
    try sh.setVar("PPID", try std.fmt.allocPrint(arena, "{d}", .{g.ppid}));
    const real = try arena.alloc(u8, Io.Dir.max_path_bytes);
    const n = dir.dir.realPath(g.io, real) catch 0;
    var pwd: []const u8 = try slashes(arena, real[0..n]);
    if (env.get("PWD")) |p| {
        if (std.fs.path.isAbsolute(p)) {
            const rb = try arena.alloc(u8, Io.Dir.max_path_bytes);
            if (Io.Dir.realPathFileAbsolute(g.io, p, rb)) |m| {
                if (std.mem.eql(u8, try slashes(arena, rb[0..m]), pwd)) pwd = try slashes(arena, p);
            } else |_| {}
        }
    }
    sh.pwd = pwd;
    try sh.setVar("PWD", pwd);
    try sh.setExport("PWD", true);
    return sh;
}

/// Windows: the shell's working directory is written with "/" (`C:/Users/x`),
/// so that `${PWD##*/}`, `case $PWD in */x)` and the like mean what they mean
/// elsewhere, and the system takes it as well as the "\\" form. Other
/// systems keep the text as it is.
pub fn slashes(arena: Allocator, path: []const u8) Allocator.Error![]const u8 {
    if (!is_windows) return path;
    const out = try arena.dupe(u8, path);
    std.mem.replaceScalar(u8, out, '\\', '/');
    return out;
}

/// Whether the name has no lower-case letter.
fn isUpperName(name: []const u8) bool {
    for (name) |c| if (std.ascii.isLower(c)) return false;
    return true;
}

/// The root shell of an applet run: the context's environment and
/// directory.
pub fn newRoot(g: *Global, name0: []const u8) !*Shell {
    const dr = try g.arena.create(DirRef);
    dr.* = .{ .dir = g.ctx.cwd, .owned = false };
    return newWith(g, name0, g.ctx.env, dr);
}

// ---------------------------------------------------------------------
// messages

pub fn say(sh: *Shell, comptime fmt: []const u8, args: anytype) void {
    sh.say(fmt, args);
}

/// A message and the end of this shell (`error.Exit` with `status`): the
/// errors that end a non-interactive shell (a bad substitution, `${x?}`,
/// an arithmetic error, a special built-in's failure).
pub fn fatal(sh: *Shell, status: u8, comptime fmt: []const u8, args: anytype) error{Exit} {
    sh.say(fmt, args);
    sh.exit_status = status;
    return error.Exit;
}

/// What bash does for an error in an expansion (a substring expression below
/// 0, a bad indirect expansion, an arithmetic error): a message, and the
/// command line that is running ends with `status`; the shell goes on with the
/// next line when it reads a script (a function or a loop that was in the line
/// ends too). A shell that is run inside a `$( )`, a subshell or a pipeline
/// stage ends there as it does for `fatal`.
pub fn abortLine(sh: *Shell, status: u8, comptime fmt: []const u8, args: anytype) error{Exit} {
    sh.say(fmt, args);
    sh.exit_status = status;
    sh.abort_line = true;
    return error.Exit;
}

/// A construct that parses and has no execution yet: a message naming it
/// and the end of this shell with status 2 (stage 1 of the bash work; see
/// sh.zig's header for the list).
pub fn notYet(sh: *Shell, what: []const u8) error{Exit} {
    return fatal(sh, 2, "not implemented yet: {s}", .{what});
}

/// Whether a name (a path, `.exe` too) is bash's.
/// The strict switch: the variable RZIG_SH_STRICT is exactly "1" in the environment
/// the shell was given (whether the shell is called bash is the caller's to decide).
pub fn strictEnv(env: *const std.process.Environ.Map) bool {
    const v = env.get("RZIG_SH_STRICT") orelse return false;
    return std.mem.eql(u8, v, "1");
}

pub fn isBashName(name: []const u8) bool {
    return std.mem.eql(u8, applet.toolName(name), "bash");
}

// ---------------------------------------------------------------------
// tests

test "flags, names, signals" {
    var o: Options = .{};
    o.set(.errexit, true);
    o.set(.nounset, true);
    o.set(.noglob, true);
    var arena_state: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena_state.deinit();
    const s = try flagString(o, arena_state.allocator());
    try std.testing.expectEqualStrings("ufe", s);
    try std.testing.expect(isName("a_1") and !isName("1a") and !isName("") and !isName("a-b"));
    try std.testing.expectEqual(@as(?usize, 0), sigNumber("EXIT"));
    try std.testing.expectEqual(@as(?usize, 2), sigNumber("SIGINT"));
    try std.testing.expectEqual(@as(?usize, 15), sigNumber("15"));
    try std.testing.expectEqual(@as(?usize, null), sigNumber("99"));
    try std.testing.expectEqual(@as(?usize, null), sigNumber("FOO"));
}

fn testShell(arena: Allocator, g: *Global, ctx: *applet.Ctx, tmp: *std.testing.TmpDir) !*Shell {
    _ = tmp;
    g.* = .{ .arena = arena, .io = std.testing.io, .ctx = ctx };
    return newRoot(g, "sh");
}

test "variables: layers, export, readonly, unset, locals" {
    var arena_state: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    var env: std.process.Environ.Map = .init(arena);
    try env.put("FROM_ENV", "e");
    var in: Io.Reader = .fixed("");
    var out: Io.Writer.Allocating = .init(arena);
    var ctx: applet.Ctx = .{ .io = std.testing.io, .arena = arena, .env = &env, .name = "sh", .in = &in, .out = &out.writer, .err = &out.writer, .cwd = tmp.dir };
    var g: Global = undefined;
    const sh = try testShell(arena, &g, &ctx, &tmp);
    try std.testing.expectEqualStrings("e", sh.getVar("FROM_ENV").?);
    try std.testing.expect(sh.varEntry("FROM_ENV").?.v.exported);
    try sh.setVar("a", "1");
    try std.testing.expect(!sh.varEntry("a").?.v.exported);
    const c = try sh.clone();
    defer c.release();
    try c.setVar("a", "2");
    try c.setVar("b", "3");
    try c.unsetVar("FROM_ENV");
    try std.testing.expectEqualStrings("2", c.getVar("a").?);
    try std.testing.expect(c.getVar("FROM_ENV") == null);
    try std.testing.expectEqualStrings("1", sh.getVar("a").?);
    try std.testing.expect(sh.getVar("b") == null);
    try std.testing.expectEqualStrings("e", sh.getVar("FROM_ENV").?);
    // read-only
    try sh.setVar("r", "x");
    try sh.setReadonly("r");
    try std.testing.expectError(error.ReadOnly, sh.setVar("r", "y"));
    try std.testing.expectError(error.ReadOnly, sh.unsetVar("r"));
    // the environment of programs: exported with a value only
    try sh.setExport("a", true);
    try sh.setExport("never_set", true);
    const m = try sh.envMap();
    try std.testing.expectEqualStrings("1", m.get("a").?);
    try std.testing.expect(m.get("never_set") == null);
    try std.testing.expect(m.get("r") == null);
    // all variables, sorted
    const all = try sh.allVars();
    for (all[1..], 0..) |e, i| try std.testing.expect(std.mem.lessThan(u8, all[i].name, e.name));
    // locals come back
    var frame: LocalFrame = .{};
    sh.locals = &frame;
    try sh.makeLocal("a");
    try sh.setVar("a", "local");
    try sh.makeLocal("fresh");
    try sh.setVar("fresh", "f");
    sh.restoreLocals(&frame);
    try std.testing.expectEqualStrings("1", sh.getVar("a").?);
    try std.testing.expect(sh.getVar("fresh") == null);
}

test "file descriptor table: streams are shared by copies" {
    var arena_state: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    var env: std.process.Environ.Map = .init(arena);
    var in: Io.Reader = .fixed("");
    var out: Io.Writer.Allocating = .init(arena);
    var ctx: applet.Ctx = .{ .io = std.testing.io, .arena = arena, .env = &env, .name = "sh", .in = &in, .out = &out.writer, .err = &out.writer, .cwd = tmp.dir };
    var g: Global = undefined;
    const sh = try testShell(arena, &g, &ctx, &tmp);
    const ob = try g.newOutBuf();
    sh.fds[1] = .{ .outbuf = ob };
    sh.fds[2] = sh.fds[1];
    try std.testing.expect(sh.fds[1].same(sh.fds[2]));
    try sh.writer(1).writeAll("a");
    try sh.writer(2).writeAll("b");
    try std.testing.expectEqualStrings("ab", ob.w.written());
    const ib = try g.newInBuf("xy\nz");
    sh.fds[0] = .{ .inbuf = ib };
    try std.testing.expectEqualStrings("xy", (try sh.reader(0).takeDelimiter('\n')).?);
    try std.testing.expectEqualStrings("z", (try sh.reader(0).takeDelimiter('\n')).?);
    sh.fds[1] = .closed;
    try std.testing.expect(sh.checkClosed());
    try sh.writer(1).writeAll("x");
    try std.testing.expect(!sh.checkClosed());
    try std.testing.expect(sh.checkClosed());
    sh.fds[1] = .null_dev;
    try sh.writer(1).writeAll("discarded");
}
