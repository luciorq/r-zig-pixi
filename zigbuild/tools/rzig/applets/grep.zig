//! grep (and egrep = grep -E, fgrep = grep -F): print the lines of files
//! that match a list of patterns (POSIX.1-2024 grep, with GNU grep 3.x's
//! options and output).
//!
//! Patterns: -E (ERE), -F (fixed strings), -G (BRE, the default), -e
//! PATTERN (several), -f FILE (`-` is stdin; an empty file is no pattern,
//! which matches nothing), the operand when there is neither; a pattern
//! list is newline separated; -i / -y (--ignore-case, ASCII), --no-ignore-case,
//! -w (whole words), -x (whole lines), -z (lines end in NUL). The regular
//! expressions are read as GNU grep reads them (regex.zig's `lenient`: `a{1`
//! and `a)` are literal in an ERE, `*x` is `x`, `a**` is fine in a BRE) and
//! a pattern with no special character is searched as a string. Mixing -E,
//! -F and -G is an error as in GNU.
//!
//! Output: -v, -c, -l / -L (the last of them wins), -q / --quiet /
//! --silent, -s, -m NUM (a negative NUM is no limit), -o (each non-empty
//! match), -b, -n, -H, -h, --label=NAME (stdin's name), -Z / --null, -A / -B
//! / -C NUM, -NUM, --group-separator=SEP, --no-group-separator, -U (accepted:
//! nothing to strip), --line-buffered, --color and --colour (accepted, with
//! an optional never/auto/always: nothing is ever coloured), -V and --help.
//! The status is 0 when a line was selected (also for -L), 1 when none was,
//! 2 on an error, except that -q with a selected line is 0 whatever
//! failed, and -q stops reading at the first one.
//!
//! Files: operands and `-` (stdin, called "(standard input)"); with no
//! operand stdin, or with -r the working directory (names without `./`).
//! -r / --recursive and -d recurse walk directories (symbolic links met on
//! the way are skipped), -R / --dereference-recursive follows them; -d read
//! (the default: a directory is an error, "Is a directory", status 2),
//! -d skip; -D read / skip (accepted: devices are read, and skipped in a
//! recursion); --include=GLOB, --exclude=GLOB (also for files named on the
//! command line: the whole name or any part after a `/`), --exclude-from=FILE,
//! --exclude-dir=GLOB; of several, the last one that matches decides, and
//! when none does a file is skipped if the first one given was --include.
//! A directory's entries are visited in the order of their names (GNU's is
//! the file system's). A name is shown when there are several operands,
//! -H, or -r on a directory.
//!
//! Binary files: a file is binary when a block of 96 KiB read has a NUL in
//! it (GNU's rule; none under -z, none with -a). Then NUL ends a line as
//! well as a newline for matching and counting, and the first selected
//! line to print gives `grep: NAME: binary file matches` on stderr and
//! ends the file (-c, -l, -L and -q go on counting as for text);
//! --binary-files=without-match (-I) ignores the rest of such a file,
//! --binary-files=text (-a) treats it as text. Lines before the block that
//! has the NUL are text.
//!
//! -P: Perl expressions, through grep_perl.zig's own matcher (leftmost-first,
//! as Perl: `a|ab` finds `a`): the syntax it reads is listed there; what it
//! does not read is status 2 with "-P: not supported: WHAT". As in GNU, -P
//! takes one pattern, cannot be mixed with -E, -F or -G, -w is
//! `(?<!\w)(?:PATTERN)(?!\w)` and -x `^(?:PATTERN)$`, and a search that
//! backtracks without end stops with "exceeded PCRE's backtracking limit"
//! and status 2.
//!
//! Not implemented, status 2: -T (--initial-tab), -u, and the colouring.
const std = @import("std");
const builtin = @import("builtin");
const mem = std.mem;
const Io = std.Io;
const Allocator = mem.Allocator;
const applet = @import("applet.zig");
const opts = @import("opts.zig");
const t1io = @import("t1io.zig");
const fnmatch = @import("fnmatch.zig");
const gm = @import("grep_match.zig");

const block_size = 96 * 1024;

const ListMode = enum { none, matching, nonmatching };
const BinaryMode = enum { binary, text, without_match };
const DirMode = enum { read, recurse, skip };

const Filter = struct { include: bool, pat: []const u8 };

const Options = struct {
    syntax: gm.Syntax = .basic,
    syntax_set: bool = false,
    icase: bool = false,
    word: bool = false,
    line: bool = false,
    invert: bool = false,
    count: bool = false,
    list: ListMode = .none,
    quiet: bool = false,
    no_messages: bool = false,
    only: bool = false,
    byte_off: bool = false,
    line_no: bool = false,
    with_name: ?bool = null,
    null_data: bool = false,
    null_name: bool = false,
    line_buffered: bool = false,
    max: ?u64 = null,
    before: ?u64 = null,
    after: ?u64 = null,
    context: ?u64 = null,
    binary: BinaryMode = .binary,
    dirs: DirMode = .read,
    deref: bool = false,
    skip_devices: bool = false,
    label: []const u8 = "(standard input)",
    group_sep: ?[]const u8 = "--",
};

const Slot = struct { text: std.ArrayList(u8) = .empty, lineno: u64 = 0, off: u64 = 0 };

/// The lines before a selected line that may be shown as its context.
const Pending = struct {
    q: std.ArrayList(Slot) = .empty,
    free: std.ArrayList(Slot) = .empty,
    start: usize = 0,

    fn count(p: *const Pending) usize {
        return p.q.items.len - p.start;
    }

    fn push(p: *Pending, a: Allocator, text: []const u8, lineno: u64, off: u64, cap: u64) Allocator.Error!void {
        var slot: Slot = p.free.pop() orelse .{};
        slot.text.clearRetainingCapacity();
        try slot.text.appendSlice(a, text);
        slot.lineno = lineno;
        slot.off = off;
        try p.q.append(a, slot);
        if (p.count() > cap) {
            try p.free.append(a, p.q.items[p.start]);
            p.start += 1;
        }
        if (p.start >= 1024 and p.start * 2 >= p.q.items.len) {
            const n = p.q.items.len - p.start;
            @memmove(p.q.items[0..n], p.q.items[p.start..]);
            p.q.shrinkRetainingCapacity(n);
            p.start = 0;
        }
    }

    fn clear(p: *Pending, a: Allocator) Allocator.Error!void {
        for (p.q.items[p.start..]) |s| try p.free.append(a, s);
        p.q.clearRetainingCapacity();
        p.start = 0;
    }
};

const Grep = struct {
    ctx: *applet.Ctx,
    o: Options,
    m: gm.Matcher,
    eol: u8,
    out_lines: bool,
    ctx_on: bool,
    before: u64,
    after: u64,
    filters: std.ArrayList(Filter) = .empty,
    exclude_dirs: std.ArrayList([]const u8) = .empty,
    rbuf: []u8,
    data: std.ArrayList(u8) = .empty,
    pend: Pending = .{},
    any_selected: bool = false,
    error_seen: bool = false,
    printed_any: bool = false,
    quit: bool = false,

    fn err(g: *Grep, comptime fmt: []const u8, args: anytype) void {
        g.error_seen = true;
        if (!g.o.no_messages) g.ctx.warn(fmt, args);
    }

    // ------------------------------------------------------------ filters

    fn globMatch(pat: []const u8, name: []const u8, cmdline: bool) bool {
        if (fnmatch.match(pat, name, .{})) return true;
        if (!cmdline) return false;
        var i: usize = 0;
        while (i < name.len) : (i += 1) {
            const c = name[i];
            if ((c == '/' or (builtin.os.tag == .windows and c == '\\')) and fnmatch.match(pat, name[i + 1 ..], .{})) return true;
        }
        return false;
    }

    /// Whether --include / --exclude say to skip the file `name` (a base name
    /// in a recursion, as given on the command line otherwise).
    fn fileSkipped(g: *Grep, name: []const u8, cmdline: bool) bool {
        const fs = g.filters.items;
        if (fs.len == 0) return false;
        var i = fs.len;
        while (i > 0) {
            i -= 1;
            if (globMatch(fs[i].pat, name, cmdline)) return !fs[i].include;
        }
        return fs[0].include;
    }

    fn dirSkipped(g: *Grep, name: []const u8, cmdline: bool) bool {
        var n = name;
        if (cmdline) {
            while (n.len > 1 and (n[n.len - 1] == '/' or (builtin.os.tag == .windows and n[n.len - 1] == '\\'))) n = n[0 .. n.len - 1];
        }
        for (g.exclude_dirs.items) |p| if (globMatch(p, n, cmdline)) return true;
        return false;
    }

    // ------------------------------------------------------------- output

    fn prefix(g: *Grep, name: []const u8, show_name: bool, lineno: u64, off: u64, sep: u8) !void {
        const out = g.ctx.out;
        if (show_name) {
            try out.writeAll(name);
            try out.writeByte(if (g.o.null_name) 0 else sep);
        }
        if (g.o.line_no) {
            try out.print("{d}", .{lineno});
            try out.writeByte(sep);
        }
        if (g.o.byte_off) {
            try out.print("{d}", .{off});
            try out.writeByte(sep);
        }
    }

    fn emit(g: *Grep, name: []const u8, show_name: bool, text: []const u8, lineno: u64, off: u64, sep: u8) !void {
        try g.prefix(name, show_name, lineno, off, sep);
        try g.ctx.out.writeAll(text);
        try g.ctx.out.writeByte(g.eol);
        if (g.o.line_buffered) try g.ctx.out.flush();
    }

    // -------------------------------------------------------- one stream

    const Scan = struct {
        g: *Grep,
        name: []const u8,
        show_name: bool,
        lineno: u64 = 0,
        nsel: u64 = 0,
        last_out: u64 = 0,
        after_left: u64 = 0,
        binary: bool = false,
        stop: bool = false,
        trailing: bool = false,

        fn group(s: *Scan, first_lineno: u64) !void {
            const g = s.g;
            if (g.ctx_on and g.printed_any and (s.last_out == 0 or first_lineno != s.last_out + 1)) {
                if (g.o.group_sep) |sep| {
                    try g.ctx.out.writeAll(sep);
                    try g.ctx.out.writeByte('\n');
                }
            }
            g.printed_any = true;
        }

        fn line(s: *Scan, text: []const u8, off: u64) !void {
            const g = s.g;
            const a = g.ctx.arena;
            s.lineno += 1;
            if (s.trailing) {
                if (s.after_left > 0) {
                    try s.context(text, s.lineno, off);
                    s.after_left -= 1;
                    s.last_out = s.lineno;
                }
                if (s.after_left == 0) s.stop = true;
                return;
            }
            const hit = try g.m.any(text);
            if (hit != g.o.invert) {
                s.nsel += 1;
                g.any_selected = true;
                const max_hit = g.o.max != null and s.nsel >= g.o.max.?;
                if (g.o.quiet) {
                    // GNU: with -m, only a file that reaches the count ends the run
                    if (g.o.max == null or max_hit) {
                        g.quit = true;
                        s.stop = true;
                    }
                    return;
                }
                if (g.o.list != .none) {
                    // GNU says so with -m, and only then
                    if (s.binary and g.o.max != null) g.ctx.warn("{s}: binary file matches", .{s.name});
                    s.stop = true;
                    return;
                }
                if (g.o.count) {
                    if (max_hit) s.stop = true;
                    return;
                }
                if (s.binary) {
                    g.printed_any = true;
                    g.ctx.warn("{s}: binary file matches", .{s.name});
                    s.stop = true;
                    return;
                }
                const first = if (g.pend.count() > 0) g.pend.q.items[g.pend.start].lineno else s.lineno;
                try s.group(first);
                for (g.pend.q.items[g.pend.start..]) |p| try s.context(p.text.items, p.lineno, p.off);
                try g.pend.clear(a);
                if (g.o.only) {
                    if (!g.o.invert) try s.onlyMatching(text, off, s.lineno, ':');
                } else try g.emit(s.name, s.show_name, text, s.lineno, off, ':');
                s.last_out = s.lineno;
                s.after_left = g.after;
                if (max_hit) {
                    if (s.after_left == 0) s.stop = true else s.trailing = true;
                }
            } else if (g.out_lines) {
                if (s.after_left > 0) {
                    try s.context(text, s.lineno, off);
                    s.after_left -= 1;
                    s.last_out = s.lineno;
                } else if (g.before > 0) {
                    try g.pend.push(a, text, s.lineno, off, g.before);
                }
            }
        }

        /// A context line: shown as it is; with -o only its matches, and only
        /// under -v (where the context lines are the ones that match).
        fn context(s: *Scan, text: []const u8, lineno: u64, off: u64) !void {
            if (!s.g.o.only) return s.g.emit(s.name, s.show_name, text, lineno, off, '-');
            if (s.g.o.invert) try s.onlyMatching(text, off, lineno, '-');
        }

        fn onlyMatching(s: *Scan, text: []const u8, off: u64, lineno: u64, sep: u8) !void {
            const g = s.g;
            var from: usize = 0;
            while (from <= text.len) {
                const sp = (try g.m.find(text, from)) orelse break;
                if (sp.end == sp.start) {
                    from = sp.start + 1;
                    continue;
                }
                try g.emit(s.name, s.show_name, text[sp.start..sp.end], lineno, off + sp.start, sep);
                from = sp.end;
            }
        }
    };

    /// Search one open input. `name` is how the messages and the output
    /// call it.
    fn scan(g: *Grep, src: *t1io.Source, name: []const u8, show_name: bool) !void {
        const a = g.ctx.arena;
        var s: Scan = .{ .g = g, .name = name, .show_name = show_name };
        g.pend.clear(a) catch {};
        g.data.clearRetainingCapacity();
        if (g.o.max != null and g.o.max.? == 0) s.stop = true;
        var consumed: usize = 0;
        var base: u64 = 0;
        // bytes after `consumed` already known to hold no line end, so a line
        // that takes many blocks is not searched again from its start
        var known: usize = 0;
        const text_mode = g.o.binary == .text or g.o.null_data;
        while (!s.stop) {
            const b = t1io.chunk(src.r) catch {
                g.err("{s}: {s}", .{ name, applet.errText(src.readError()) });
                break;
            } orelse break;
            if (!text_mode and !s.binary and mem.indexOfScalar(u8, b, 0) != null) {
                if (g.o.binary == .without_match) {
                    s.stop = true;
                    break;
                }
                s.binary = true;
                known = 0;
            }
            try g.data.appendSlice(a, b);
            src.r.toss(b.len);
            while (!s.stop) {
                const rest = g.data.items[consumed..];
                const tail = rest[known..];
                const at = (if (s.binary) mem.indexOfAny(u8, tail, "\n\x00") else mem.indexOfScalar(u8, tail, g.eol)) orelse {
                    known = rest.len;
                    break;
                };
                const idx = known + at;
                // Windows: a line that ended in CR LF is matched and printed without the CR
                // (text, as MSYS2's grep and busybox's); not with -z, not in a binary file
                const ln = if (!s.binary and g.eol == '\n') @import("winpath.zig").textLine(rest[0..idx]) else rest[0..idx];
                try s.line(ln, base + consumed);
                consumed += idx + 1;
                known = 0;
            }
            if (consumed > 0) {
                const remaining = g.data.items.len - consumed;
                @memmove(g.data.items[0..remaining], g.data.items[consumed..]);
                g.data.shrinkRetainingCapacity(remaining);
                base += consumed;
                consumed = 0;
            }
        }
        if (!s.stop and g.data.items.len > consumed) try s.line(g.data.items[consumed..], base + consumed);
        try g.finish(&s);
    }

    /// What a file's end prints: its count, or its name for -l / -L.
    fn finish(g: *Grep, s: *Scan) !void {
        const out = g.ctx.out;
        if (g.o.quiet) return;
        switch (g.o.list) {
            .matching, .nonmatching => {
                if ((g.o.list == .matching) == (s.nsel > 0)) {
                    try out.writeAll(s.name);
                    try out.writeByte(if (g.o.null_name) 0 else '\n');
                    if (g.o.line_buffered) try out.flush();
                }
                return;
            },
            .none => {},
        }
        if (g.o.count) {
            if (s.show_name) {
                try out.writeAll(s.name);
                try out.writeByte(if (g.o.null_name) 0 else ':');
            }
            try out.print("{d}\n", .{s.nsel});
            if (g.o.line_buffered) try out.flush();
        }
    }

    /// A file that is not read (a directory without -r): what grep prints
    /// for a file with no line.
    fn nothing(g: *Grep, name: []const u8, show_name: bool) !void {
        var s: Scan = .{ .g = g, .name = name, .show_name = show_name };
        try g.finish(&s);
    }

    // ------------------------------------------------------------- files

    fn searchFile(g: *Grep, path: []const u8, name: []const u8, show_name: bool) !void {
        const ctx = g.ctx;
        var src: t1io.Source = .{};
        src.open(ctx, path, g.rbuf) catch |e| {
            g.err("{s}: {s}", .{ name, applet.errText(e) });
            return;
        };
        defer src.close(ctx);
        try g.scan(&src, name, show_name);
    }

    fn childPath(g: *Grep, dir: []const u8, name: []const u8, implicit: bool) ![]const u8 {
        if (implicit) return name;
        // Several trailing slashes count as one ("d//" shows "d/a").
        var end = dir.len;
        while (end > 1 and isSep(dir[end - 1]) and isSep(dir[end - 2])) end -= 1;
        const d = dir[0..end];
        const last = if (d.len > 0) d[d.len - 1] else 0;
        const sep: []const u8 = if (last == '/' or (builtin.os.tag == .windows and last == '\\')) "" else "/";
        return std.fmt.allocPrint(g.ctx.arena, "{s}{s}{s}", .{ d, sep, name });
    }

    fn isSep(c: u8) bool {
        return c == '/' or (builtin.os.tag == .windows and c == '\\');
    }

    fn nameLess(_: void, x: Io.Dir.Entry, y: Io.Dir.Entry) bool {
        return mem.lessThan(u8, x.name, y.name);
    }

    fn walk(g: *Grep, dir_path: []const u8, implicit: bool, depth: usize) !void {
        const ctx = g.ctx;
        if (depth > 64) {
            g.err("{s}: warning: recursive directory loop", .{dir_path});
            return;
        }
        var entries: std.ArrayList(Io.Dir.Entry) = .empty;
        {
            var d = ctx.cwd.openDir(ctx.io, if (implicit) "." else dir_path, .{ .iterate = true }) catch |e| {
                g.err("{s}: {s}", .{ dir_path, applet.errText(e) });
                return;
            };
            defer d.close(ctx.io);
            var it = d.iterate();
            while (true) {
                const e = (it.next(ctx.io) catch |er| {
                    g.err("{s}: {s}", .{ dir_path, applet.errText(er) });
                    break;
                }) orelse break;
                try entries.append(ctx.arena, .{ .name = try ctx.arena.dupe(u8, e.name), .kind = e.kind, .inode = e.inode });
            }
        }
        mem.sort(Io.Dir.Entry, entries.items, {}, nameLess);
        for (entries.items) |e| {
            if (g.quit) return;
            const child = try g.childPath(dir_path, e.name, implicit);
            var kind = e.kind;
            if (kind == .sym_link) {
                if (!g.o.deref) continue;
                const st = ctx.cwd.statFile(ctx.io, child, .{}) catch |er| {
                    g.err("{s}: {s}", .{ child, applet.errText(er) });
                    continue;
                };
                kind = st.kind;
            }
            switch (kind) {
                .directory => {
                    if (g.dirSkipped(e.name, false)) continue;
                    try g.walk(child, false, depth + 1);
                },
                .file => {
                    if (g.fileSkipped(e.name, false)) continue;
                    try g.searchFile(child, child, g.o.with_name orelse true);
                },
                else => {},
            }
        }
    }

    /// Every operand (or the default one) in turn.
    fn searchAll(g: *Grep, operands: []const []const u8, recursive: bool) !void {
        if (operands.len == 0) {
            if (recursive) try g.searchOperand(".", true, 1) else try g.searchOperand("-", false, 1);
        } else for (operands) |path| {
            try g.searchOperand(path, false, operands.len);
            if (g.quit) break;
        }
    }

    fn searchOperand(g: *Grep, path: []const u8, implicit_dot: bool, n_operands: usize) !void {
        const ctx = g.ctx;
        if (mem.eql(u8, path, "-")) {
            var src: t1io.Source = .{};
            src.open(ctx, "-", g.rbuf) catch |e| {
                g.err("{s}: {s}", .{ g.o.label, applet.errText(e) });
                return;
            };
            const show = g.o.with_name orelse (n_operands > 1);
            try g.scan(&src, g.o.label, show);
            return;
        }
        const st = ctx.cwd.statFile(ctx.io, ctx.exe(path), .{}) catch |e| {
            g.err("{s}: {s}", .{ path, applet.errText(e) });
            return;
        };
        if (st.kind == .directory) {
            switch (g.o.dirs) {
                .skip => return,
                .read => {
                    g.err("{s}: Is a directory", .{path});
                    try g.nothing(path, g.o.with_name orelse (n_operands > 1));
                },
                .recurse => {
                    if (!implicit_dot and g.dirSkipped(path, true)) return;
                    try g.walk(path, implicit_dot, 0);
                },
            }
            return;
        }
        if (g.fileSkipped(path, true)) return;
        if (g.o.skip_devices and st.kind != .file) return;
        const show = g.o.with_name orelse (n_operands > 1);
        try g.searchFile(path, path, show);
    }
};

fn parseNum(text: []const u8) ?u64 {
    if (text.len == 0) return null;
    var n: u64 = 0;
    for (text) |c| {
        if (c < '0' or c > '9') return null;
        n = std.math.mul(u64, n, 10) catch return std.math.maxInt(u64);
        n = std.math.add(u64, n, c - '0') catch return std.math.maxInt(u64);
    }
    return n;
}

/// The lines of a pattern text: split at newlines (a trailing newline
/// gives an empty last pattern).
fn splitPatterns(a: Allocator, list: *std.ArrayList([]const u8), text: []const u8) !void {
    var it = mem.splitScalar(u8, text, '\n');
    while (it.next()) |p| try list.append(a, p);
}

/// The lines of a pattern file: one trailing newline is not a pattern.
fn splitFile(a: Allocator, list: *std.ArrayList([]const u8), text: []const u8) !void {
    if (text.len == 0) return;
    const body = if (text[text.len - 1] == '\n') text[0 .. text.len - 1] else text;
    try splitPatterns(a, list, body);
}

fn isColorArg(arg: []const u8) bool {
    return mem.eql(u8, arg, "--color") or mem.eql(u8, arg, "--colour") or mem.startsWith(u8, arg, "--color=") or mem.startsWith(u8, arg, "--colour=");
}

/// Whether option word `arg` leaves its argument to the next word.
fn wantsNext(arg: []const u8) bool {
    if (arg.len < 2 or arg[0] != '-' or arg[1] == '-') return false;
    var i: usize = 1;
    while (i < arg.len) : (i += 1) {
        if (mem.indexOfScalar(u8, "efmABCdD", arg[i]) != null) return i + 1 == arg.len;
    }
    return false;
}

const usage_text =
    \\Usage: grep [OPTION]... PATTERNS [FILE]...
    \\Search for PATTERNS in each FILE.
    \\Example: grep -i 'hello world' menu.h main.c
    \\PATTERNS can contain multiple patterns separated by newlines.
    \\
    \\Pattern selection and interpretation:
    \\  -E, -F, -G            PATTERNS are extended, fixed or basic (default) expressions
    \\  -e PATTERNS, -f FILE  patterns from the option or a file
    \\  -i, -w, -x, -z       ignore case, whole words, whole lines, NUL-terminated lines
    \\Output: -v -c -l -L -q -s -m NUM -o -b -n -H -h -Z --label=L -A/-B/-C NUM
    \\        --group-separator=S --no-group-separator --line-buffered --color
    \\Files: -r -R -d ACTION -D ACTION --include=G --exclude=G --exclude-dir=G
    \\       --exclude-from=FILE -a -I --binary-files=TYPE -U
    \\
;

pub fn run(ctx: *applet.Ctx, args: []const []const u8) anyerror!u8 {
    const a = ctx.arena;
    var o: Options = .{};
    if (mem.eql(u8, ctx.name, "egrep")) {
        o.syntax = .extended;
        o.syntax_set = true;
    } else if (mem.eql(u8, ctx.name, "fgrep")) {
        o.syntax = .fixed;
        o.syntax_set = true;
    }

    // --color[=WHEN] has an optional argument, which the option parser has no
    // notion of: take those words out first.
    var words: std.ArrayList([]const u8) = .empty;
    {
        var i: usize = 0;
        var after_dd = false;
        var skip_next = false;
        while (i < args.len) : (i += 1) {
            const w = args[i];
            if (after_dd or skip_next) {
                skip_next = false;
                try words.append(a, w);
                continue;
            }
            if (mem.eql(u8, w, "--")) {
                after_dd = true;
            } else if (isColorArg(w)) {
                if (mem.indexOfScalar(u8, w, '=')) |eq| {
                    const v = w[eq + 1 ..];
                    const ok = for ([_][]const u8{ "always", "yes", "force", "never", "no", "none", "auto", "tty", "if-tty" }) |k| {
                        if (mem.eql(u8, v, k)) break true;
                    } else false;
                    if (!ok) return ctx.usage("invalid argument '{s}' for '--color'", .{v});
                }
                continue;
            } else skip_next = wantsNext(w);
            try words.append(a, w);
        }
    }

    const longs = [_]opts.Long{
        .{ .name = "extended-regexp", .short = 'E' },
        .{ .name = "fixed-strings", .short = 'F' },
        .{ .name = "basic-regexp", .short = 'G' },
        .{ .name = "perl-regexp", .short = 'P' },
        .{ .name = "regexp", .arg = true, .short = 'e' },
        .{ .name = "file", .arg = true, .short = 'f' },
        .{ .name = "ignore-case", .short = 'i' },
        .{ .name = "no-ignore-case" },
        .{ .name = "word-regexp", .short = 'w' },
        .{ .name = "line-regexp", .short = 'x' },
        .{ .name = "null-data", .short = 'z' },
        .{ .name = "no-messages", .short = 's' },
        .{ .name = "invert-match", .short = 'v' },
        .{ .name = "version", .short = 'V' },
        .{ .name = "help" },
        .{ .name = "max-count", .arg = true, .short = 'm' },
        .{ .name = "byte-offset", .short = 'b' },
        .{ .name = "line-number", .short = 'n' },
        .{ .name = "line-buffered" },
        .{ .name = "with-filename", .short = 'H' },
        .{ .name = "no-filename", .short = 'h' },
        .{ .name = "label", .arg = true },
        .{ .name = "only-matching", .short = 'o' },
        .{ .name = "quiet", .short = 'q' },
        .{ .name = "silent", .short = 'q' },
        .{ .name = "binary-files", .arg = true },
        .{ .name = "text", .short = 'a' },
        .{ .name = "directories", .arg = true, .short = 'd' },
        .{ .name = "devices", .arg = true, .short = 'D' },
        .{ .name = "recursive", .short = 'r' },
        .{ .name = "dereference-recursive", .short = 'R' },
        .{ .name = "include", .arg = true },
        .{ .name = "exclude", .arg = true },
        .{ .name = "exclude-from", .arg = true },
        .{ .name = "exclude-dir", .arg = true },
        .{ .name = "files-without-match", .short = 'L' },
        .{ .name = "files-with-matches", .short = 'l' },
        .{ .name = "count", .short = 'c' },
        .{ .name = "initial-tab", .short = 'T' },
        .{ .name = "null", .short = 'Z' },
        .{ .name = "before-context", .arg = true, .short = 'B' },
        .{ .name = "after-context", .arg = true, .short = 'A' },
        .{ .name = "context", .arg = true, .short = 'C' },
        .{ .name = "group-separator", .arg = true },
        .{ .name = "no-group-separator" },
        .{ .name = "binary", .short = 'U' },
    };
    var p: opts.Parser = .{ .args = words.items, .shorts = "EFGPe:f:iyvwxzsVm:bnHhoqaId:D:rRLlcTZB:A:C:U0123456789", .longs = &longs, .permute = true };
    var pats: std.ArrayList([]const u8) = .empty;
    var have_pat = false;
    var filters: std.ArrayList(Filter) = .empty;
    var exclude_dirs: std.ArrayList([]const u8) = .empty;
    var digits: std.ArrayList(u8) = .empty;
    var digit_open = false;
    var recursive = false;
    while (p.next(a) catch |e| return p.report(ctx, e)) |op| {
        const is_digit = op.short >= '0' and op.short <= '9' and op.long.len == 0;
        if (is_digit) {
            if (!digit_open) digits.clearRetainingCapacity();
            try digits.append(a, op.short);
            o.context = parseNum(digits.items);
            digit_open = p.pos != 0;
            continue;
        }
        digit_open = false;
        switch (op.short) {
            'E', 'F', 'G', 'P' => {
                const want: gm.Syntax = switch (op.short) {
                    'E' => .extended,
                    'F' => .fixed,
                    'P' => .perl,
                    else => .basic,
                };
                if (o.syntax_set and o.syntax != want) return ctx.usage("conflicting matchers specified", .{});
                o.syntax = want;
                o.syntax_set = true;
            },
            'e' => {
                try splitPatterns(a, &pats, op.arg.?);
                have_pat = true;
            },
            'f' => {
                const text = ctx.readAll(op.arg.?) catch |e| return ctx.usage("{s}: {s}", .{ op.arg.?, applet.errText(e) });
                try splitFile(a, &pats, text);
                have_pat = true;
            },
            'i', 'y' => o.icase = true,
            'w' => o.word = true,
            'x' => o.line = true,
            'z' => o.null_data = true,
            's' => o.no_messages = true,
            'v' => o.invert = true,
            'V' => {
                try ctx.out.writeAll("grep (rzig applets) 3.12 compatible\n");
                return 0;
            },
            'm' => {
                const t = op.arg.?;
                if (t.len > 1 and t[0] == '-' and parseNum(t[1..]) != null) {
                    o.max = null;
                } else o.max = parseNum(t) orelse return ctx.usage("invalid max count", .{});
            },
            'b' => o.byte_off = true,
            'n' => o.line_no = true,
            'H' => o.with_name = true,
            'h' => o.with_name = false,
            'o' => o.only = true,
            'q' => o.quiet = true,
            'a' => o.binary = .text,
            'I' => o.binary = .without_match,
            'd' => {
                const t = op.arg.?;
                if (mem.eql(u8, t, "read")) o.dirs = .read else if (mem.eql(u8, t, "recurse")) {
                    o.dirs = .recurse;
                    recursive = true;
                } else if (mem.eql(u8, t, "skip")) o.dirs = .skip else return ctx.usage("invalid argument '{s}' for '--directories'", .{t});
            },
            'D' => {
                const t = op.arg.?;
                if (mem.eql(u8, t, "read")) o.skip_devices = false else if (mem.eql(u8, t, "skip")) o.skip_devices = true else return ctx.usage("unknown devices method", .{});
            },
            'r' => {
                o.dirs = .recurse;
                recursive = true;
            },
            'R' => {
                o.dirs = .recurse;
                o.deref = true;
                recursive = true;
            },
            'L' => o.list = .nonmatching,
            'l' => o.list = .matching,
            'c' => o.count = true,
            'T' => return ctx.usage("option -T (--initial-tab) is not supported", .{}),
            'Z' => o.null_name = true,
            'U' => {},
            'A', 'B', 'C' => {
                const t = op.arg.?;
                const n = parseNum(t) orelse return ctx.usage("{s}: invalid context length argument", .{t});
                switch (op.short) {
                    'A' => o.after = n,
                    'B' => o.before = n,
                    else => o.context = n,
                }
            },
            else => {
                const l = op.long;
                if (mem.eql(u8, l, "no-ignore-case")) {
                    o.icase = false;
                } else if (mem.eql(u8, l, "help")) {
                    try ctx.out.writeAll(usage_text);
                    return 0;
                } else if (mem.eql(u8, l, "line-buffered")) {
                    o.line_buffered = true;
                } else if (mem.eql(u8, l, "label")) {
                    o.label = op.arg.?;
                } else if (mem.eql(u8, l, "binary-files")) {
                    const t = op.arg.?;
                    if (mem.eql(u8, t, "binary")) o.binary = .binary else if (mem.eql(u8, t, "text")) o.binary = .text else if (mem.eql(u8, t, "without-match")) o.binary = .without_match else return ctx.usage("unknown binary-files type", .{});
                } else if (mem.eql(u8, l, "include") or mem.eql(u8, l, "exclude")) {
                    try filters.append(a, .{ .include = l[0] == 'i', .pat = op.arg.? });
                } else if (mem.eql(u8, l, "exclude-from")) {
                    const text = ctx.readAll(op.arg.?) catch |e| return ctx.usage("{s}: {s}", .{ op.arg.?, applet.errText(e) });
                    var it = mem.splitScalar(u8, text, '\n');
                    while (it.next()) |ln| {
                        if (ln.len > 0) try filters.append(a, .{ .include = false, .pat = ln });
                    }
                } else if (mem.eql(u8, l, "exclude-dir")) {
                    var pat = op.arg.?;
                    while (pat.len > 1 and pat[pat.len - 1] == '/') pat = pat[0 .. pat.len - 1];
                    try exclude_dirs.append(a, pat);
                } else if (mem.eql(u8, l, "group-separator")) {
                    o.group_sep = op.arg.?;
                } else if (mem.eql(u8, l, "no-group-separator")) {
                    o.group_sep = null;
                } else unreachable;
            },
        }
    }
    var operands = p.rest();
    if (!have_pat) {
        if (operands.len == 0) {
            ctx.err.writeAll("Usage: grep [OPTION]... PATTERNS [FILE]...\nTry 'grep --help' for more information.\n") catch {};
            return 2;
        }
        try splitPatterns(a, &pats, operands[0]);
        operands = operands[1..];
    }

    // GNU: -v with the one empty pattern selects nothing, and says nothing
    // (not even -c's 0) unless -L asks for the names
    if (o.invert and pats.items.len == 1 and pats.items[0].len == 0 and !o.line and !o.word and o.list != .nonmatching) return 1;

    var diag: []const u8 = "";
    const m = gm.Matcher.compile(a, pats.items, .{ .syntax = o.syntax, .icase = o.icase, .word = o.word, .line = o.line }, &diag) catch |e| switch (e) {
        error.BadPattern => return ctx.usage("{s}", .{diag}),
        error.OutOfMemory => return e,
    };
    for (m.warnings) |w| ctx.warn("warning: {s}", .{w});

    const ctx_n = o.context;
    var g: Grep = .{
        .ctx = ctx,
        .o = o,
        .m = m,
        .eol = if (o.null_data) 0 else '\n',
        .out_lines = !(o.count or o.list != .none or o.quiet),
        .ctx_on = o.before != null or o.after != null or ctx_n != null,
        .before = o.before orelse ctx_n orelse 0,
        .after = o.after orelse ctx_n orelse 0,
        .rbuf = try a.alloc(u8, block_size),
        .filters = filters,
        .exclude_dirs = exclude_dirs,
    };
    if (g.o.max != null and g.o.max.? == 0 and !g.o.count and g.o.list == .none) return 1;

    g.searchAll(operands, recursive) catch |e| {
        // -P's work limit is fatal, as in GNU grep
        if (e != error.PerlLimit) return e;
        ctx.out.flush() catch {};
        return ctx.usage("exceeded PCRE's backtracking limit", .{});
    };
    try ctx.out.flush();
    if (g.quit) return 0;
    if (g.error_seen) return 2;
    return if (g.any_selected) 0 else 1;
}

test "grep's cases" {
    try @import("casetest.zig").run(@embedFile("testdata/grep.cases"), &run);
}

test "grep -P's cases" {
    try @import("casetest.zig").run(@embedFile("testdata/grep_perl.cases"), &run);
}

test "grep -P against the reference on generated patterns" {
    try @import("casetest.zig").run(@embedFile("testdata/grep_perl_fuzz.cases"), &run);
}

test "grep -P against the reference, with look-around and back-references" {
    try @import("casetest.zig").run(@embedFile("testdata/grep_perl_fuzz2.cases"), &run);
}

test "grep -P's refusals and limit" {
    try @import("casetest.zig").run(@embedFile("testdata/grep_perl_hand.cases"), &run);
}

test "grep -P cases: the review's second set against GNU grep" {
    try @import("casetest.zig").run(@embedFile("testdata/grep_perl_adv.cases"), &run);
}

test "grep's hand-written cases" {
    try @import("casetest.zig").run(@embedFile("testdata/grep_hand.cases"), &run);
}

test "egrep's and fgrep's cases" {
    try @import("casetest.zig").run(@embedFile("testdata/egrep.cases"), &run);
}

const testing = std.testing;

const Ran = struct { out: []const u8, err: []const u8, status: u8 };

const TestFile = struct { name: []const u8, data: []const u8 };

fn runWith(arena: Allocator, files: []const TestFile, args: []const []const u8, stdin: []const u8) !Ran {
    var env: std.process.Environ.Map = .init(arena);
    var in: Io.Reader = .fixed(stdin);
    var out: Io.Writer.Allocating = .init(arena);
    var err: Io.Writer.Allocating = .init(arena);
    var tmp = testing.tmpDir(.{ .iterate = true });
    defer tmp.cleanup();
    for (files) |f| try tmp.dir.writeFile(testing.io, .{ .sub_path = f.name, .data = f.data });
    var ctx: applet.Ctx = .{ .io = testing.io, .arena = arena, .env = &env, .name = "grep", .in = &in, .out = &out.writer, .err = &err.writer, .cwd = tmp.dir };
    const status = try run(&ctx, args);
    return .{ .out = out.written(), .err = err.written(), .status = status };
}

test "a pattern argument with newlines is several patterns" {
    var st: std.heap.ArenaAllocator = .init(testing.allocator);
    defer st.deinit();
    const r = try runWith(st.allocator(), &.{}, &.{ "-e", "a\nb" }, "a\nb\nc\n");
    try testing.expectEqualStrings("a\nb\n", r.out);
    const r2 = try runWith(st.allocator(), &.{}, &.{"a\nb"}, "a\nb\nc\n");
    try testing.expectEqualStrings("a\nb\n", r2.out);
    // a trailing newline gives an empty pattern, which matches every line
    const r3 = try runWith(st.allocator(), &.{}, &.{ "-c", "a\n" }, "a\nb\nc\n");
    try testing.expectEqualStrings("3\n", r3.out);
}

test "a line much longer than a block, found and printed whole" {
    var st: std.heap.ArenaAllocator = .init(testing.allocator);
    defer st.deinit();
    const a = st.allocator();
    const big = try a.alloc(u8, 3 * 1024 * 1024);
    @memset(big, 'x');
    @memcpy(big[2_000_000..][0..6], "needle");
    const text = try std.fmt.allocPrint(a, "{s}\nshort\n", .{big});
    const r = try runWith(a, &.{.{ .name = "f", .data = text }}, &.{ "-bo", "needle", "f" }, "");
    try testing.expectEqualStrings("2000000:needle\n", r.out);
    const r2 = try runWith(a, &.{.{ .name = "f", .data = text }}, &.{ "-c", "x$", "f" }, "");
    try testing.expectEqualStrings("1\n", r2.out);
    const r3 = try runWith(a, &.{.{ .name = "f", .data = text }}, &.{ "-n", "short", "f" }, "");
    try testing.expectEqualStrings("2:short\n", r3.out);
}

test "a NUL in a later block makes the rest of the file binary, the lines before stay text" {
    var st: std.heap.ArenaAllocator = .init(testing.allocator);
    defer st.deinit();
    const a = st.allocator();
    var data: std.ArrayList(u8) = .empty;
    var k: usize = 1;
    while (k <= 40000) : (k += 1) try data.print(a, "{d}\n", .{k});
    try data.appendSlice(a, "x\x00y\n5\n");
    const files = [_]TestFile{.{ .name = "f", .data = data.items }};
    const r = try runWith(a, &files, &.{ "-n", "^5$", "f" }, "");
    // the first 5 is in a text block; the second is after the NUL
    try testing.expectEqualStrings("5:5\n", r.out);
    try testing.expect(r.err.len != 0);
    try testing.expectEqual(@as(u8, 0), r.status);
    const r2 = try runWith(a, &files, &.{ "-c", "^5$", "f" }, "");
    try testing.expectEqualStrings("2\n", r2.out);
    const r3 = try runWith(a, &files, &.{ "-a", "-c", "^5$", "f" }, "");
    try testing.expectEqualStrings("2\n", r3.out);
}

test "many lines of before-context are kept and dropped in order" {
    var st: std.heap.ArenaAllocator = .init(testing.allocator);
    defer st.deinit();
    const a = st.allocator();
    var data: std.ArrayList(u8) = .empty;
    var k: usize = 1;
    while (k <= 5000) : (k += 1) try data.print(a, "line {d}\n", .{k});
    const files = [_]TestFile{.{ .name = "f", .data = data.items }};
    const r = try runWith(a, &files, &.{ "-B3", "-n", "line 4000$", "f" }, "");
    try testing.expectEqualStrings("3997-line 3997\n3998-line 3998\n3999-line 3999\n4000:line 4000\n", r.out);
    const r2 = try runWith(a, &files, &.{ "-B2", "-c", "line 1$", "f" }, "");
    try testing.expectEqualStrings("1\n", r2.out);
    const r3 = try runWith(a, &files, &.{ "-B100000", "-c", "line 5000$", "f" }, "");
    try testing.expectEqualStrings("1\n", r3.out);
}

test "a bad option, a missing pattern, -f of a missing file" {
    var st: std.heap.ArenaAllocator = .init(testing.allocator);
    defer st.deinit();
    const a = st.allocator();
    try testing.expectEqual(@as(u8, 2), (try runWith(a, &.{}, &.{"--bogus"}, "")).status);
    try testing.expectEqual(@as(u8, 2), (try runWith(a, &.{}, &.{}, "")).status);
    try testing.expectEqual(@as(u8, 2), (try runWith(a, &.{}, &.{ "-f", "nope", "x" }, "")).status);
    try testing.expectEqual(@as(u8, 2), (try runWith(a, &.{}, &.{ "-m", "x", "a" }, "")).status);
    try testing.expectEqual(@as(u8, 1), (try runWith(a, &.{}, &.{ "-m", "0", "a" }, "a\n")).status);
}
