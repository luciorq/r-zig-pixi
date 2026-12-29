//! Pathname expansion as a POSIX shell does it (POSIX.1-2024 XCU 2.14.3):
//! a pattern is split at its slashes and each part is matched (with
//! fnmatch.zig) against the names in the directory the earlier parts led
//! to, so that no `*`, `?` or bracket expression matches a `/`.
//!
//! What `expand` does, as the shells do (dash's and bash's `echo PATTERN`
//! were compared on the build host):
//!
//! - The matches are sorted by byte value of the whole path (the C locale):
//!   `a.b/x` comes before `a/x`.
//! - A name that starts with a dot is matched only by a pattern part that
//!   starts with a literal dot (`.*`, `.[a-z]*`), not by `*`, `?` or `[.]`;
//!   `Options.period = false` lifts that (bash's `dotglob`).
//! - `.` and `..` are never matched by a wildcard, not even by `.*` (dash
//!   lists them there; bash 5.2 and later and zsh do not, and `rm -r .*`
//!   is a trap). A part that is just `.` or `..` is literal and works.
//! - A pattern part without wildcards names itself: a path of such parts
//!   is a match when the file exists (a symbolic link that points nowhere
//!   exists); `expand` leaves the quoting backslashes out of the result.
//! - A pattern that ends in a slash keeps only directories (a symbolic
//!   link to one counts) and the results end in the slash.
//! - Slashes and a leading `./` are kept as written (`a//*` gives `a//b`),
//!   so an absolute pattern gives absolute paths and the others relative
//!   ones. On Windows a `\` that is text (the caller hands it over quoted,
//!   `\\`) also separates and is kept as written: `'d\e'/*` gives `d\e/f`,
//!   as MSYS2's bash and busybox for Windows do.
//! - A slash is a separator even when a backslash quotes it (`a\/*`).
//! - A directory that cannot be read gives no matches, silently.
//!
//! `Options.extglob` lets a pattern part have bash's extended groups (`@(a|b)`) and
//! `Options.casefold` makes letters match in either case (`nocaseglob`).
//!
//! `Options.globstar` makes a part that is just `**` match any number of directories (none
//! included; links are not followed; at the end of a pattern every file and directory below).
//!
//! Not done: a pattern's quoting beyond the backslash (the shell has
//! removed the rest before it calls this), a case-insensitive match on
//! Windows, brace expansion.
const std = @import("std");
const builtin = @import("builtin");
const Io = std.Io;
const Allocator = std.mem.Allocator;
const fnmatch = @import("fnmatch.zig");

pub const Options = struct {
    /// The leading-dot rule: a name that starts with a dot is matched only
    /// by a pattern part that starts with a literal dot.
    period: bool = true,
    /// Add a `/` to each match that is a directory (bash's `markdirs`).
    mark_dirs: bool = false,
    /// bash's extended groups (`@(a|b)`) in a pattern part (fnmatch.zig `Flags.extglob`).
    extglob: bool = false,
    /// Letters match in either case (bash's `nocaseglob`): a part without wildcards is then looked up in the directory.
    casefold: bool = false,
    /// bash's `globstar`: a pattern part that is just `**` matches any number of directories
    /// (none included), and at the end of the pattern every file and directory below.
    globstar: bool = false,
};

/// The paths that match `pattern`, relative to `dir` unless the pattern
/// is absolute, sorted by byte value; none when nothing matches (a shell
/// then keeps the pattern as it is). Everything is allocated from `arena`.
pub fn expand(arena: Allocator, io: Io, dir: Io.Dir, pattern: []const u8, opts: Options) ![]const []const u8 {
    var g: Glob = .{ .arena = arena, .io = io, .dir = dir, .opts = opts };
    const parts = try split(arena, pattern, builtin.os.tag == .windows);
    g.comps = parts.comps;
    if (g.comps.len == 0) {
        // Only slashes (or nothing): the root, when there is one.
        if (parts.lead.len > 0 and g.isDir(parts.lead)) try g.out.append(arena, parts.lead);
    } else try g.walk(parts.lead, 0);
    std.mem.sort([]const u8, g.out.items, {}, byteLess);
    return g.out.items;
}

fn byteLess(_: void, a: []const u8, b: []const u8) bool {
    return std.mem.lessThan(u8, a, b);
}

/// A run of separators as the results have it: as written, without the
/// backslash that quoted one (Windows: `\\` in the pattern is one `\`).
fn separators(arena: Allocator, run: []const u8, win: bool) Allocator.Error![]const u8 {
    if (!win or std.mem.indexOfScalar(u8, run, '\\') == null) return run;
    var out: std.ArrayList(u8) = .empty;
    var i: usize = 0;
    while (i < run.len) : (i += 1) {
        if (run[i] == '\\' and i + 1 < run.len) i += 1;
        try out.append(arena, run[i]);
    }
    return out.items;
}

/// The length of the separator at `i`: 1 for a `/`; on Windows 2 for a quoted
/// backslash (`\\`: the caller quotes every backslash that is text, and a
/// backslash that is text separates there); 0 when there is none.
fn sepLen(pattern: []const u8, i: usize, win: bool) usize {
    if (i >= pattern.len) return 0;
    if (pattern[i] == '/') return 1;
    if (win and pattern[i] == '\\' and i + 1 < pattern.len and pattern[i + 1] == '\\') return 2;
    return 0;
}

const Parts = struct { lead: []const u8, comps: []const Comp };

/// The pattern cut at its separators. A backslash quotes the byte after
/// it, except a `/`, which it does not keep from separating. `win` says
/// that a quoted backslash is a separator too (`C:\\x\\*` is what the shell
/// hands over for the word `'C:\x\'*`), kept as `\` in the results.
fn split(arena: Allocator, pattern: []const u8, win: bool) Allocator.Error!Parts {
    var comps: std.ArrayList(Comp) = .empty;
    var i: usize = 0;
    while (sepLen(pattern, i, win) > 0) i += sepLen(pattern, i, win);
    const lead = try separators(arena, pattern[0..i], win);
    while (i < pattern.len) {
        var j = i;
        while (j < pattern.len) {
            const c = pattern[j];
            if (sepLen(pattern, j, win) > 0) break;
            if (c == '\\' and j + 1 < pattern.len) {
                if (pattern[j + 1] == '/') break;
                j += 2;
                continue;
            }
            j += 1;
        }
        const text = pattern[i..j];
        // The backslash that stood before a slash is dropped with it.
        if (j < pattern.len and pattern[j] == '\\' and sepLen(pattern, j, win) == 0) j += 1;
        const s = j;
        while (sepLen(pattern, j, win) > 0) j += sepLen(pattern, j, win);
        try comps.append(arena, .{ .text = text, .sep = try separators(arena, pattern[s..j], win) });
        i = j;
    }
    return .{ .lead = lead, .comps = comps.items };
}

/// A part of the pattern and the separators after it.
const Comp = struct { text: []const u8, sep: []const u8 };

const Glob = struct {
    arena: Allocator,
    io: Io,
    dir: Io.Dir,
    opts: Options,
    comps: []const Comp = &.{},
    out: std.ArrayList([]const u8) = .empty,

    fn cat(g: *Glob, a: []const u8, b: []const u8) Allocator.Error![]u8 {
        const s = try g.arena.alloc(u8, a.len + b.len);
        @memcpy(s[0..a.len], a);
        @memcpy(s[a.len..], b);
        return s;
    }

    fn isDir(g: *Glob, path: []const u8) bool {
        const st = g.dir.statFile(g.io, if (path.len == 0) "." else path, .{}) catch return false;
        return st.kind == .directory;
    }

    /// Whether a directory entry of this kind is a directory, or a link to one.
    fn entryIsDir(g: *Glob, kind: Io.File.Kind, path: []const u8) bool {
        return switch (kind) {
            .directory => true,
            .sym_link, .unknown => g.isDir(path),
            else => false,
        };
    }

    /// The matches below `prefix` (a path that ends in its separators, or
    /// nothing) for the pattern's parts from `i` on.
    fn walk(g: *Glob, prefix: []const u8, i: usize) Allocator.Error!void {
        const c = g.comps[i];
        const last = i + 1 == g.comps.len;
        if (g.opts.globstar and std.mem.eql(u8, c.text, "**")) return g.walkStar(prefix, i, true);
        if (!fnmatch.hasMeta(c.text) and (!g.opts.casefold or std.mem.eql(u8, c.text, ".") or std.mem.eql(u8, c.text, "..")) and !(g.opts.extglob and fnmatch.hasGroup(c.text))) {
            const path = try g.cat(prefix, try fnmatch.unescape(g.arena, c.text));
            if (!last) return g.walk(try g.cat(path, c.sep), i + 1);
            // The pattern's last part names a file: it is a match when it exists.
            const here = if (path.len == 0) "." else path;
            if (c.sep.len > 0) {
                if (!g.isDir(path)) return;
            } else _ = g.dir.statFile(g.io, here, .{ .follow_symlinks = false }) catch return;
            return g.add(path, c.sep, g.opts.mark_dirs and g.isDir(path));
        }
        var d = g.dir.openDir(g.io, if (prefix.len == 0) "." else prefix, .{ .iterate = true }) catch return;
        defer d.close(g.io);
        var it = d.iterate();
        const flags: fnmatch.Flags = .{ .period = g.opts.period, .extglob = g.opts.extglob, .casefold = g.opts.casefold };
        while (it.next(g.io) catch null) |e| {
            if (std.mem.eql(u8, e.name, ".") or std.mem.eql(u8, e.name, "..")) continue;
            if (!fnmatch.match(c.text, e.name, flags)) continue;
            const path = try g.cat(prefix, e.name);
            if (last) {
                const dir_like = (c.sep.len > 0 or g.opts.mark_dirs) and g.entryIsDir(e.kind, path);
                if (c.sep.len > 0 and !dir_like) continue;
                try g.add(path, c.sep, dir_like);
            } else {
                // Only a directory (or a link, which may lead to one) can lead on.
                if (e.kind != .directory and e.kind != .sym_link and e.kind != .unknown) continue;
                try g.walk(try g.cat(path, c.sep), i + 1);
            }
        }
    }

    /// The part `**` (globstar) of the pattern at `i`, in the directory `prefix`: the
    /// pattern goes on from here with no directory taken, and from each directory below
    /// (symbolic links are not followed, names with a leading dot are left out unless
    /// the leading-dot rule is off). `top` is the first call: at the end of a pattern
    /// (`a/**`) the directory itself is a match.
    fn walkStar(g: *Glob, prefix: []const u8, i: usize, top: bool) Allocator.Error!void {
        const c = g.comps[i];
        const last = i + 1 == g.comps.len;
        if (!last) {
            try g.walk(prefix, i + 1);
        } else if (top and prefix.len > 0) {
            try g.add(prefix, "", false);
        }
        var d = g.dir.openDir(g.io, if (prefix.len == 0) "." else prefix, .{ .iterate = true }) catch return;
        defer d.close(g.io);
        var it = d.iterate();
        while (it.next(g.io) catch null) |e| {
            if (std.mem.eql(u8, e.name, ".") or std.mem.eql(u8, e.name, "..")) continue;
            if (g.opts.period and e.name.len > 0 and e.name[0] == '.') continue;
            const path = try g.cat(prefix, e.name);
            const is_dir = e.kind == .directory or (e.kind == .unknown and g.isDir(path));
            if (last) {
                if (c.sep.len > 0) {
                    if (is_dir) try g.add(path, c.sep, false);
                } else try g.add(path, "", g.opts.mark_dirs and is_dir);
            }
            if (is_dir) try g.walkStar(try g.cat(path, "/"), i, false);
        }
    }

    /// A match: the path, its trailing separators, and a `/` for a
    /// directory the pattern did not already end in a separator after.
    fn add(g: *Glob, path: []const u8, sep: []const u8, mark: bool) Allocator.Error!void {
        const full = try g.cat(path, if (sep.len == 0 and mark) "/" else sep);
        try g.out.append(g.arena, full);
    }
};

const testing = std.testing;

/// One entry of the tree the tests make: a directory ("d:"), a file ("f:")
/// or a symbolic link ("l:" with "path>target").
const tree = [_][]const u8{
    "d:a",        "d:a.b",     "d:d/e",            "d:.hid",   "d:sp ace",
    "f:a/x",      "f:a.b/x",   "f:a/.y",           "f:.f",     "f:f",
    "f:ab",       "f:d/e/z",   "f:a/b2",           "f:Q",      "f:sp ace/q r",
    "f:d/e/.dot", "f:d/f.c",   "f:d/g.h",          "f:d/h.cc", "f:UPPER.C",
    "f:.hid/x",   "f:.hid/.z", "f:-dash",          "f:[br",    "f:a*b",
    "f:d/e/z2",   "l:lnk>d",   "l:broken>nowhere", "l:sl>a/x", "l:d/up>..",
};

const on_win = builtin.os.tag == .windows;

/// Whether Windows cannot have a file of this name: a character of `<>:"|?*`
/// or a control character, or a name that ends in a dot or a space (it would
/// be another name). (`.` and `..` are not names.)
fn winBadName(path: []const u8) bool {
    var it = std.mem.tokenizeAny(u8, path, "/");
    while (it.next()) |c| {
        if (std.mem.eql(u8, c, ".") or std.mem.eql(u8, c, "..")) continue;
        if (std.mem.indexOfAny(u8, c, "<>:\"|?*") != null) return true;
        for (c) |ch| if (ch < 0x20) return true;
        if (c[c.len - 1] == '.' or c[c.len - 1] == ' ') return true;
    }
    return false;
}

/// The names of the tree's symbolic links (not made on Windows: they need a
/// privilege most users lack), and so the results that go through them.
const link_names = [_][]const u8{ "lnk", "broken", "sl", "d/up" };

/// Whether a result of the shells' run exists in the tree made on Windows
/// (`./lnk`, `d//up/` and `lnk/e` go through a link or are one).
fn winHas(token: []const u8) bool {
    if (winBadName(token)) return false;
    var buf: [512]u8 = undefined;
    var n: usize = 0;
    var it = std.mem.tokenizeScalar(u8, token, '/');
    while (it.next()) |c| {
        if (std.mem.eql(u8, c, ".")) continue;
        if (n + c.len + 1 > buf.len) return true;
        if (n > 0) {
            buf[n] = '/';
            n += 1;
        }
        @memcpy(buf[n..][0..c.len], c);
        n += c.len;
    }
    const norm = buf[0..n];
    for (link_names) |l| {
        if (std.mem.eql(u8, norm, l) or (std.mem.startsWith(u8, norm, l) and norm.len > l.len and norm[l.len] == '/')) return false;
    }
    return true;
}

/// Expectations (and patterns) that Windows cannot meet, counted for the last test to say.
var win_skipped: usize = 0;

/// The tests compare with a POSIX shell's results in a tree that has
/// symbolic links, names that differ only in case, and names Windows
/// does not allow; on Windows the tree has none of those, and the expected
/// results lose the names that are not there.
fn makeTree(dir: Io.Dir) !void {
    const io = testing.io;
    for (tree) |t| {
        const kind = t[0];
        const rest = t[2..];
        if (on_win and (kind == 'l' or winBadName(rest))) continue;
        switch (kind) {
            'd' => try dir.createDirPath(io, rest),
            'f' => {
                if (std.fs.path.dirname(rest)) |p| try dir.createDirPath(io, p);
                try dir.writeFile(io, .{ .sub_path = rest, .data = "" });
            },
            'l' => {
                const gt = std.mem.indexOfScalar(u8, rest, '>').?;
                try dir.symLink(io, rest[gt + 1 ..], rest[0..gt], .{});
            },
            else => unreachable,
        }
    }
}

fn joined(arena: Allocator, list: []const []const u8) ![]u8 {
    return std.mem.join(arena, "|", list);
}

/// Set by makeTreeMore on a file system that does not tell "Z9" from "z9"
/// (the macOS default, Windows): the fixture then has no "z9", and the
/// expectations lose that name.
var no_lower_z9 = false;

fn expectExpand(dir: Io.Dir, pattern: []const u8, opts: Options, want_all: []const u8) !void {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const a = arena_state.allocator();
    var want = want_all;
    if (on_win) {
        // a backslash that is text (written `\\`) is a separator on Windows: those patterns mean another thing there
        if (std.mem.indexOf(u8, pattern, "\\\\") != null) {
            win_skipped += 1;
            return;
        }
        var keep: std.ArrayList([]const u8) = .empty;
        var it = std.mem.splitScalar(u8, want_all, '|');
        while (it.next()) |tok| if (winHas(std.mem.trimEnd(u8, tok, "/"))) try keep.append(a, tok);
        want = try joined(a, keep.items);
        // a pattern that names a file Windows cannot have, or goes through a link, has no results there
        if (!std.mem.eql(u8, want, want_all)) win_skipped += 1;
    }
    // "D/*" must find nothing, as there is no "D"; where "D" is "d", it finds d's entries
    if (no_lower_z9 and std.mem.eql(u8, pattern, "D/*")) return;
    if (no_lower_z9) {
        var keep: std.ArrayList([]const u8) = .empty;
        var it = std.mem.splitScalar(u8, want, '|');
        while (it.next()) |tok| if (!std.mem.eql(u8, tok, "z9")) try keep.append(a, tok);
        want = try joined(a, keep.items);
    }
    const got = try joined(a, try expand(a, testing.io, dir, pattern, opts));
    if (!std.mem.eql(u8, got, want)) {
        std.debug.print("expand({s}) gave\n  {s}\nwanted\n  {s}\n", .{ pattern, got, want });
        return error.TestUnexpectedResult;
    }
}

// Each case below was run on the build host in the same tree, through
// bash (with nullglob) and dash (a pattern that comes back as it went in
// is no match), and the two agree except where a comment says. The
// results are what `echo PATTERN` prints, joined with `|`.
const Case = struct { []const u8, []const u8 };

const cases = [_]Case{
    .{ "*", "-dash|Q|UPPER.C|[br|a|a*b|a.b|ab|broken|d|f|lnk|sl|sp ace" },
    .{ ".*", ".f|.hid" }, // bash; dash differs
    .{ "*/x", "a.b/x|a/x" },
    .{ "*/", "a.b/|a/|d/|lnk/|sp ace/" },
    .{ "*/*", "a.b/x|a/b2|a/x|d/e|d/f.c|d/g.h|d/h.cc|d/up|lnk/e|lnk/f.c|lnk/g.h|lnk/h.cc|lnk/up|sp ace/q r" },
    .{ ".*/*", ".hid/x" }, // bash; dash differs
    .{ ".*/x", ".hid/x" },
    .{ "*/.*", "a/.y" }, // bash; dash differs
    .{ "*/.*/", "" }, // bash; dash differs
    .{ "a/.*", "a/.y" }, // bash; dash differs
    .{ "a/*", "a/b2|a/x" },
    .{ "a/[.]y", "" },
    .{ "a/?y", "" },
    .{ "a/[!x]*", "a/b2" },
    .{ "lnk/*", "lnk/e|lnk/f.c|lnk/g.h|lnk/h.cc|lnk/up" },
    .{ "lnk*", "lnk" },
    .{ "lnk/e/*", "lnk/e/z|lnk/e/z2" },
    .{ "lnk/e/z*", "lnk/e/z|lnk/e/z2" },
    .{ "broken*", "broken" },
    .{ "nope*", "" },
    .{ "nope/*", "" },
    .{ "./*", "./-dash|./Q|./UPPER.C|./[br|./a|./a*b|./a.b|./ab|./broken|./d|./f|./lnk|./sl|./sp ace" },
    .{ "././a/*", "././a/b2|././a/x" },
    .{ "./a//*", "./a//b2|./a//x" },
    .{ "a//*", "a//b2|a//x" },
    .{ "a/*/", "" },
    .{ "d/*/z", "d/e/z" },
    .{ "d/*/*", "d/e/z|d/e/z2|d/up/-dash|d/up/Q|d/up/UPPER.C|d/up/[br|d/up/a|d/up/a*b|d/up/a.b|d/up/ab|d/up/broken|d/up/d|d/up/f|d/up/lnk|d/up/sl|d/up/sp ace" },
    .{ "d/*/.*", "d/e/.dot|d/up/.f|d/up/.hid" }, // bash; dash differs
    .{ "d/e/*", "d/e/z|d/e/z2" },
    .{ "d/*.c", "d/f.c" },
    .{ "d/*.h", "d/g.h" },
    .{ "d/*.[ch]", "d/f.c|d/g.h" },
    .{ "d/*.[!c]*", "d/g.h" },
    .{ "d/*.*", "d/f.c|d/g.h|d/h.cc" },
    .{ "d/?.?", "d/f.c|d/g.h" },
    .{ "d/f.?", "d/f.c" },
    .{ "*/*/z", "d/e/z|lnk/e/z" },
    .{ "*/*/*", "d/e/z|d/e/z2|d/up/-dash|d/up/Q|d/up/UPPER.C|d/up/[br|d/up/a|d/up/a*b|d/up/a.b|d/up/ab|d/up/broken|d/up/d|d/up/f|d/up/lnk|d/up/sl|d/up/sp ace|lnk/e/z|lnk/e/z2|lnk/up/-dash|lnk/up/Q|lnk/up/UPPER.C|lnk/up/[br|lnk/up/a|lnk/up/a*b|lnk/up/a.b|lnk/up/ab|lnk/up/broken|lnk/up/d|lnk/up/f|lnk/up/lnk|lnk/up/sl|lnk/up/sp ace" },
    .{ "*/e/*", "d/e/z|d/e/z2|lnk/e/z|lnk/e/z2" },
    .{ "*/e/.*", "d/e/.dot|lnk/e/.dot" }, // bash; dash differs
    .{ "[a]/x", "a/x" },
    .{ "[a]*/x", "a.b/x|a/x" },
    .{ "[ab]*", "a|a*b|a.b|ab|broken" },
    .{ "[!a]*", "-dash|Q|UPPER.C|[br|broken|d|f|lnk|sl|sp ace" },
    .{ "[^a]*", "-dash|Q|UPPER.C|[br|broken|d|f|lnk|sl|sp ace" }, // bash; dash differs
    .{ "[A-Z]*", "Q|UPPER.C" },
    .{ "[a-b]*", "a|a*b|a.b|ab|broken" },
    .{ "[[:upper:]]*", "Q|UPPER.C" },
    .{ "[[:lower:]]*", "a|a*b|a.b|ab|broken|d|f|lnk|sl|sp ace" },
    .{ "[[:digit:]]*", "" },
    .{ "[[:alpha:]]", "Q|a|d|f" },
    .{ "[[:alpha:]]?", "ab|sl" },
    .{ "*[[:upper:]]", "Q|UPPER.C" },
    .{ "UPPER.?", "UPPER.C" },
    .{ "UPPER*", "UPPER.C" },
    .{ "upper*", "" },
    .{ "*.C", "UPPER.C" },
    .{ "*.c", "" },
    .{ "*.[cC]", "UPPER.C" },
    .{ ".?*", ".f|.hid" }, // bash; dash differs
    .{ ".[a-z]*", ".f|.hid" },
    .{ ".[!.]*", ".f|.hid" },
    .{ ".h*/*", ".hid/x" },
    .{ ".hid/*", ".hid/x" },
    .{ ".hid/.*", ".hid/.z" }, // bash; dash differs
    .{ ".hid/?", ".hid/x" },
    .{ "*hid*", "" },
    .{ "?hid", "" },
    .{ "[.]f", "" },
    .{ "[.]*", "" },
    .{ ".*f", ".f" },
    .{ "?f", "" },
    .{ "f*", "f" },
    .{ "f?", "" },
    .{ "*f", "f" },
    .{ "*f*", "f" },
    .{ "??", "ab|sl" },
    .{ "???", "[br|a*b|a.b|lnk" },
    .{ "????", "" },
    .{ "?", "Q|a|d|f" },
    .{ "a*", "a|a*b|a.b|ab" },
    .{ "a?", "ab" },
    .{ "a*b", "a*b|a.b|ab" },
    .{ "a?b", "a*b|a.b" },
    .{ "a.b/*", "a.b/x" },
    .{ "a.b*", "a.b" },
    .{ "a.b*/x", "a.b/x" },
    .{ "a*/x", "a.b/x|a/x" },
    .{ "a?/x", "" },
    .{ "*b*/x", "a.b/x" },
    .{ "*.b/*", "a.b/x" },
    .{ "sp*", "sp ace" },
    .{ "sp\\ ace/*", "sp ace/q r" },
    .{ "sp*/*", "sp ace/q r" },
    .{ "sp*/q*", "sp ace/q r" },
    .{ "*ace*", "sp ace" },
    .{ "-*", "-dash" },
    .{ "[-]*", "-dash" },
    .{ "[a-]*", "-dash|a|a*b|a.b|ab" },
    .{ "[[]*", "[br" },
    .{ "\\[*", "[br" },
    .{ "[[]br", "[br" },
    .{ "a\\*b*", "a*b" },
    .{ "a[*]b", "a*b" },
    .{ "a\\**", "a*b" },
    .{ "\\a*", "a|a*b|a.b|ab" },
    .{ "\\a/*", "a/b2|a/x" },
    .{ "a\\/*", "a/b2|a/x" },
    .{ "*\\/", "a.b/|a/|d/|lnk/|sp ace/" },
    .{ "[*]*", "" },
    .{ "**", "-dash|Q|UPPER.C|[br|a|a*b|a.b|ab|broken|d|f|lnk|sl|sp ace" },
    .{ "**/x", "a.b/x|a/x" },
    .{ "*/**", "a.b/x|a/b2|a/x|d/e|d/f.c|d/g.h|d/h.cc|d/up|lnk/e|lnk/f.c|lnk/g.h|lnk/h.cc|lnk/up|sp ace/q r" },
    .{ "**/**", "a.b/x|a/b2|a/x|d/e|d/f.c|d/g.h|d/h.cc|d/up|lnk/e|lnk/f.c|lnk/g.h|lnk/h.cc|lnk/up|sp ace/q r" },
    .{ "*/*/", "d/e/|d/up/|lnk/e/|lnk/up/" },
    .{ "*/e/z", "d/e/z|lnk/e/z" },
    .{ "d/e/z*", "d/e/z|d/e/z2" },
    .{ "d/e/z?", "d/e/z2" },
    .{ "d/e/*/", "" },
    .{ "d/*/", "d/e/|d/up/" },
    .{ "d/*/*/", "d/up/a.b/|d/up/a/|d/up/d/|d/up/lnk/|d/up/sp ace/" },
    .{ "d/e*/", "d/e/" },
    .{ "d/up/*", "d/up/-dash|d/up/Q|d/up/UPPER.C|d/up/[br|d/up/a|d/up/a*b|d/up/a.b|d/up/ab|d/up/broken|d/up/d|d/up/f|d/up/lnk|d/up/sl|d/up/sp ace" },
    .{ "d/up/a/*", "d/up/a/b2|d/up/a/x" },
    .{ "d/up/*/x", "d/up/a.b/x|d/up/a/x" },
    .{ "*/up", "d/up|lnk/up" },
    .{ "*/up/", "d/up/|lnk/up/" },
    .{ "*/up/*", "d/up/-dash|d/up/Q|d/up/UPPER.C|d/up/[br|d/up/a|d/up/a*b|d/up/a.b|d/up/ab|d/up/broken|d/up/d|d/up/f|d/up/lnk|d/up/sl|d/up/sp ace|lnk/up/-dash|lnk/up/Q|lnk/up/UPPER.C|lnk/up/[br|lnk/up/a|lnk/up/a*b|lnk/up/a.b|lnk/up/ab|lnk/up/broken|lnk/up/d|lnk/up/f|lnk/up/lnk|lnk/up/sl|lnk/up/sp ace" },
    .{ "sl*", "sl" },
    .{ "sl/*", "" },
    .{ "[s]l", "sl" },
    .{ "a/b?", "a/b2" },
    .{ "a/b2/*", "" },
    .{ "a/*2", "a/b2" },
    .{ "Q*", "Q" },
    .{ "a*", "a|a*b|a.b|ab" },
    .{ "[Qq]", "Q" },
    .{ "[Qq]*", "Q" },
    .{ "Q?", "" },
    .{ "?b", "ab" },
    .{ "?.?", "a.b" },
    .{ "*.*", "UPPER.C|a.b" },
    .{ "*.*/", "a.b/" },
    .{ "*.*/*", "a.b/x" },
};

test "patterns the host's shells agree on" {
    var tmp = testing.tmpDir(.{ .iterate = true });
    defer tmp.cleanup();
    try makeTree(tmp.dir);
    for (cases) |c| try expectExpand(tmp.dir, c[0], .{}, c[1]);
    try testing.expect(cases.len >= 100);
}

const dotcases = [_]Case{
    .{ "*", "-dash|.f|.hid|Q|UPPER.C|[br|a|a*b|a.b|ab|broken|d|f|lnk|sl|sp ace" },
    .{ ".*", ".f|.hid" },
    .{ "*/x", ".hid/x|a.b/x|a/x" },
    .{ "*/", ".hid/|a.b/|a/|d/|lnk/|sp ace/" },
    .{ "*/*", ".hid/.z|.hid/x|a.b/x|a/.y|a/b2|a/x|d/e|d/f.c|d/g.h|d/h.cc|d/up|lnk/e|lnk/f.c|lnk/g.h|lnk/h.cc|lnk/up|sp ace/q r" },
    .{ ".*/*", ".hid/.z|.hid/x" },
    .{ ".*/x", ".hid/x" },
    .{ "*/.*", ".hid/.z|a/.y" },
    .{ "*/.*/", "" },
    .{ "a/.*", "a/.y" },
    .{ "a/*", "a/.y|a/b2|a/x" },
    .{ "a/[.]y", "a/.y" },
    .{ "a/?y", "a/.y" },
    .{ "a/[!x]*", "a/.y|a/b2" },
    .{ "lnk/*", "lnk/e|lnk/f.c|lnk/g.h|lnk/h.cc|lnk/up" },
    .{ "lnk*", "lnk" },
    .{ "lnk/e/*", "lnk/e/.dot|lnk/e/z|lnk/e/z2" },
    .{ "lnk/e/z*", "lnk/e/z|lnk/e/z2" },
    .{ "broken*", "broken" },
    .{ "nope*", "" },
    .{ "nope/*", "" },
    .{ "./*", "./-dash|./.f|./.hid|./Q|./UPPER.C|./[br|./a|./a*b|./a.b|./ab|./broken|./d|./f|./lnk|./sl|./sp ace" },
    .{ "././a/*", "././a/.y|././a/b2|././a/x" },
    .{ "./a//*", "./a//.y|./a//b2|./a//x" },
    .{ "a//*", "a//.y|a//b2|a//x" },
    .{ "a/*/", "" },
    .{ "d/*/z", "d/e/z" },
    .{ "d/*/*", "d/e/.dot|d/e/z|d/e/z2|d/up/-dash|d/up/.f|d/up/.hid|d/up/Q|d/up/UPPER.C|d/up/[br|d/up/a|d/up/a*b|d/up/a.b|d/up/ab|d/up/broken|d/up/d|d/up/f|d/up/lnk|d/up/sl|d/up/sp ace" },
    .{ "d/*/.*", "d/e/.dot|d/up/.f|d/up/.hid" },
    .{ "d/e/*", "d/e/.dot|d/e/z|d/e/z2" },
    .{ "d/*.c", "d/f.c" },
    .{ "d/*.h", "d/g.h" },
    .{ "d/*.[ch]", "d/f.c|d/g.h" },
    .{ "d/*.[!c]*", "d/g.h" },
    .{ "d/*.*", "d/f.c|d/g.h|d/h.cc" },
    .{ "d/?.?", "d/f.c|d/g.h" },
    .{ "d/f.?", "d/f.c" },
    .{ "*/*/z", "d/e/z|lnk/e/z" },
    .{ "*/*/*", "d/e/.dot|d/e/z|d/e/z2|d/up/-dash|d/up/.f|d/up/.hid|d/up/Q|d/up/UPPER.C|d/up/[br|d/up/a|d/up/a*b|d/up/a.b|d/up/ab|d/up/broken|d/up/d|d/up/f|d/up/lnk|d/up/sl|d/up/sp ace|lnk/e/.dot|lnk/e/z|lnk/e/z2|lnk/up/-dash|lnk/up/.f|lnk/up/.hid|lnk/up/Q|lnk/up/UPPER.C|lnk/up/[br|lnk/up/a|lnk/up/a*b|lnk/up/a.b|lnk/up/ab|lnk/up/broken|lnk/up/d|lnk/up/f|lnk/up/lnk|lnk/up/sl|lnk/up/sp ace" },
    .{ "*/e/*", "d/e/.dot|d/e/z|d/e/z2|lnk/e/.dot|lnk/e/z|lnk/e/z2" },
    .{ "*/e/.*", "d/e/.dot|lnk/e/.dot" },
    .{ "[a]/x", "a/x" },
    .{ "[a]*/x", "a.b/x|a/x" },
    .{ "[ab]*", "a|a*b|a.b|ab|broken" },
    .{ "[!a]*", "-dash|.f|.hid|Q|UPPER.C|[br|broken|d|f|lnk|sl|sp ace" },
    .{ "[^a]*", "-dash|.f|.hid|Q|UPPER.C|[br|broken|d|f|lnk|sl|sp ace" },
    .{ "[A-Z]*", "Q|UPPER.C" },
    .{ "[a-b]*", "a|a*b|a.b|ab|broken" },
    .{ "[[:upper:]]*", "Q|UPPER.C" },
    .{ "[[:lower:]]*", "a|a*b|a.b|ab|broken|d|f|lnk|sl|sp ace" },
    .{ "[[:digit:]]*", "" },
    .{ "[[:alpha:]]", "Q|a|d|f" },
    .{ "[[:alpha:]]?", "ab|sl" },
    .{ "*[[:upper:]]", "Q|UPPER.C" },
    .{ "UPPER.?", "UPPER.C" },
    .{ "UPPER*", "UPPER.C" },
    .{ "upper*", "" },
    .{ "*.C", "UPPER.C" },
    .{ "*.c", "" },
    .{ "*.[cC]", "UPPER.C" },
    .{ ".?*", ".f|.hid" },
    .{ ".[a-z]*", ".f|.hid" },
    .{ ".[!.]*", ".f|.hid" },
    .{ ".h*/*", ".hid/.z|.hid/x" },
    .{ ".hid/*", ".hid/.z|.hid/x" },
    .{ ".hid/.*", ".hid/.z" },
    .{ ".hid/?", ".hid/x" },
    .{ "*hid*", ".hid" },
    .{ "?hid", ".hid" },
    .{ "[.]f", ".f" },
    .{ "[.]*", ".f|.hid" },
    .{ ".*f", ".f" },
    .{ "?f", ".f" },
    .{ "f*", "f" },
    .{ "f?", "" },
    .{ "*f", ".f|f" },
    .{ "*f*", ".f|f" },
    .{ "??", ".f|ab|sl" },
    .{ "???", "[br|a*b|a.b|lnk" },
    .{ "????", ".hid" },
    .{ "?", "Q|a|d|f" },
    .{ "a*", "a|a*b|a.b|ab" },
    .{ "a?", "ab" },
    .{ "a*b", "a*b|a.b|ab" },
    .{ "a?b", "a*b|a.b" },
    .{ "a.b/*", "a.b/x" },
    .{ "a.b*", "a.b" },
    .{ "a.b*/x", "a.b/x" },
    .{ "a*/x", "a.b/x|a/x" },
    .{ "a?/x", "" },
    .{ "*b*/x", "a.b/x" },
    .{ "*.b/*", "a.b/x" },
    .{ "sp*", "sp ace" },
    .{ "sp\\ ace/*", "sp ace/q r" },
    .{ "sp*/*", "sp ace/q r" },
    .{ "sp*/q*", "sp ace/q r" },
    .{ "*ace*", "sp ace" },
    .{ "-*", "-dash" },
    .{ "[-]*", "-dash" },
    .{ "[a-]*", "-dash|a|a*b|a.b|ab" },
    .{ "[[]*", "[br" },
    .{ "\\[*", "[br" },
    .{ "[[]br", "[br" },
    .{ "a\\*b*", "a*b" },
    .{ "a[*]b", "a*b" },
    .{ "a\\**", "a*b" },
    .{ "\\a*", "a|a*b|a.b|ab" },
    .{ "\\a/*", "a/.y|a/b2|a/x" },
    .{ "a\\/*", "a/.y|a/b2|a/x" },
    .{ "*\\/", ".hid/|a.b/|a/|d/|lnk/|sp ace/" },
    .{ "[*]*", "" },
    .{ "**", "-dash|.f|.hid|Q|UPPER.C|[br|a|a*b|a.b|ab|broken|d|f|lnk|sl|sp ace" },
    .{ "**/x", ".hid/x|a.b/x|a/x" },
    .{ "*/**", ".hid/.z|.hid/x|a.b/x|a/.y|a/b2|a/x|d/e|d/f.c|d/g.h|d/h.cc|d/up|lnk/e|lnk/f.c|lnk/g.h|lnk/h.cc|lnk/up|sp ace/q r" },
    .{ "**/**", ".hid/.z|.hid/x|a.b/x|a/.y|a/b2|a/x|d/e|d/f.c|d/g.h|d/h.cc|d/up|lnk/e|lnk/f.c|lnk/g.h|lnk/h.cc|lnk/up|sp ace/q r" },
    .{ "*/*/", "d/e/|d/up/|lnk/e/|lnk/up/" },
    .{ "*/e/z", "d/e/z|lnk/e/z" },
    .{ "d/e/z*", "d/e/z|d/e/z2" },
    .{ "d/e/z?", "d/e/z2" },
    .{ "d/e/*/", "" },
    .{ "d/*/", "d/e/|d/up/" },
    .{ "d/*/*/", "d/up/.hid/|d/up/a.b/|d/up/a/|d/up/d/|d/up/lnk/|d/up/sp ace/" },
    .{ "d/e*/", "d/e/" },
    .{ "d/up/*", "d/up/-dash|d/up/.f|d/up/.hid|d/up/Q|d/up/UPPER.C|d/up/[br|d/up/a|d/up/a*b|d/up/a.b|d/up/ab|d/up/broken|d/up/d|d/up/f|d/up/lnk|d/up/sl|d/up/sp ace" },
    .{ "d/up/a/*", "d/up/a/.y|d/up/a/b2|d/up/a/x" },
    .{ "d/up/*/x", "d/up/.hid/x|d/up/a.b/x|d/up/a/x" },
    .{ "*/up", "d/up|lnk/up" },
    .{ "*/up/", "d/up/|lnk/up/" },
    .{ "*/up/*", "d/up/-dash|d/up/.f|d/up/.hid|d/up/Q|d/up/UPPER.C|d/up/[br|d/up/a|d/up/a*b|d/up/a.b|d/up/ab|d/up/broken|d/up/d|d/up/f|d/up/lnk|d/up/sl|d/up/sp ace|lnk/up/-dash|lnk/up/.f|lnk/up/.hid|lnk/up/Q|lnk/up/UPPER.C|lnk/up/[br|lnk/up/a|lnk/up/a*b|lnk/up/a.b|lnk/up/ab|lnk/up/broken|lnk/up/d|lnk/up/f|lnk/up/lnk|lnk/up/sl|lnk/up/sp ace" },
    .{ "sl*", "sl" },
    .{ "sl/*", "" },
    .{ "[s]l", "sl" },
    .{ "a/b?", "a/b2" },
    .{ "a/b2/*", "" },
    .{ "a/*2", "a/b2" },
    .{ "Q*", "Q" },
    .{ "a*", "a|a*b|a.b|ab" },
    .{ "[Qq]", "Q" },
    .{ "[Qq]*", "Q" },
    .{ "Q?", "" },
    .{ "?b", "ab" },
    .{ "?.?", "a.b" },
    .{ "*.*", ".f|.hid|UPPER.C|a.b" },
    .{ "*.*/", ".hid/|a.b/" },
    .{ "*.*/*", ".hid/.z|.hid/x|a.b/x" },
};

test "period = false is bash's dotglob" {
    var tmp = testing.tmpDir(.{ .iterate = true });
    defer tmp.cleanup();
    try makeTree(tmp.dir);
    for (dotcases) |c| try expectExpand(tmp.dir, c[0], .{ .period = false }, c[1]);
}

const markcases = [_]Case{
    .{ "*", "-dash|Q|UPPER.C|[br|a*b|a.b/|a/|ab|broken|d/|f|lnk/|sl|sp ace/" },
    .{ ".*", ".f|.hid/" },
    .{ "*/x", "a.b/x|a/x" },
    .{ "*/", "a.b/|a/|d/|lnk/|sp ace/" },
    .{ "*/*", "a.b/x|a/b2|a/x|d/e/|d/f.c|d/g.h|d/h.cc|d/up/|lnk/e/|lnk/f.c|lnk/g.h|lnk/h.cc|lnk/up/|sp ace/q r" },
    .{ ".*/*", ".hid/x" },
    .{ ".*/x", ".hid/x" },
    .{ "*/.*", "a/.y" },
    .{ "*/.*/", "" },
    .{ "a/.*", "a/.y" },
    .{ "a/*", "a/b2|a/x" },
    .{ "a/[.]y", "" },
    .{ "a/?y", "" },
    .{ "a/[!x]*", "a/b2" },
    .{ "lnk/*", "lnk/e/|lnk/f.c|lnk/g.h|lnk/h.cc|lnk/up/" },
    .{ "lnk*", "lnk/" },
    .{ "lnk/e/*", "lnk/e/z|lnk/e/z2" },
    .{ "lnk/e/z*", "lnk/e/z|lnk/e/z2" },
    .{ "broken*", "broken" },
    .{ "nope*", "" },
    .{ "nope/*", "" },
    .{ "./*", "./-dash|./Q|./UPPER.C|./[br|./a*b|./a.b/|./a/|./ab|./broken|./d/|./f|./lnk/|./sl|./sp ace/" },
    .{ "././a/*", "././a/b2|././a/x" },
    .{ "./a//*", "./a//b2|./a//x" },
    .{ "a//*", "a//b2|a//x" },
    .{ "a/*/", "" },
    .{ "d/*/z", "d/e/z" },
    .{ "d/*/*", "d/e/z|d/e/z2|d/up/-dash|d/up/Q|d/up/UPPER.C|d/up/[br|d/up/a*b|d/up/a.b/|d/up/a/|d/up/ab|d/up/broken|d/up/d/|d/up/f|d/up/lnk/|d/up/sl|d/up/sp ace/" },
    .{ "d/*/.*", "d/e/.dot|d/up/.f|d/up/.hid/" },
    .{ "d/e/*", "d/e/z|d/e/z2" },
    .{ "d/*.c", "d/f.c" },
    .{ "d/*.h", "d/g.h" },
    .{ "d/*.[ch]", "d/f.c|d/g.h" },
    .{ "d/*.[!c]*", "d/g.h" },
    .{ "d/*.*", "d/f.c|d/g.h|d/h.cc" },
    .{ "d/?.?", "d/f.c|d/g.h" },
    .{ "d/f.?", "d/f.c" },
    .{ "*/*/z", "d/e/z|lnk/e/z" },
    .{ "*/*/*", "d/e/z|d/e/z2|d/up/-dash|d/up/Q|d/up/UPPER.C|d/up/[br|d/up/a*b|d/up/a.b/|d/up/a/|d/up/ab|d/up/broken|d/up/d/|d/up/f|d/up/lnk/|d/up/sl|d/up/sp ace/|lnk/e/z|lnk/e/z2|lnk/up/-dash|lnk/up/Q|lnk/up/UPPER.C|lnk/up/[br|lnk/up/a*b|lnk/up/a.b/|lnk/up/a/|lnk/up/ab|lnk/up/broken|lnk/up/d/|lnk/up/f|lnk/up/lnk/|lnk/up/sl|lnk/up/sp ace/" },
    .{ "*/e/*", "d/e/z|d/e/z2|lnk/e/z|lnk/e/z2" },
    .{ "*/e/.*", "d/e/.dot|lnk/e/.dot" },
    .{ "[a]/x", "a/x" },
    .{ "[a]*/x", "a.b/x|a/x" },
    .{ "[ab]*", "a*b|a.b/|a/|ab|broken" },
    .{ "[!a]*", "-dash|Q|UPPER.C|[br|broken|d/|f|lnk/|sl|sp ace/" },
    .{ "[^a]*", "-dash|Q|UPPER.C|[br|broken|d/|f|lnk/|sl|sp ace/" },
    .{ "[A-Z]*", "Q|UPPER.C" },
    .{ "[a-b]*", "a*b|a.b/|a/|ab|broken" },
    .{ "[[:upper:]]*", "Q|UPPER.C" },
    .{ "[[:lower:]]*", "a*b|a.b/|a/|ab|broken|d/|f|lnk/|sl|sp ace/" },
    .{ "[[:digit:]]*", "" },
    .{ "[[:alpha:]]", "Q|a/|d/|f" },
    .{ "[[:alpha:]]?", "ab|sl" },
    .{ "*[[:upper:]]", "Q|UPPER.C" },
    .{ "UPPER.?", "UPPER.C" },
    .{ "UPPER*", "UPPER.C" },
    .{ "upper*", "" },
    .{ "*.C", "UPPER.C" },
    .{ "*.c", "" },
    .{ "*.[cC]", "UPPER.C" },
    .{ ".?*", ".f|.hid/" },
    .{ ".[a-z]*", ".f|.hid/" },
    .{ ".[!.]*", ".f|.hid/" },
    .{ ".h*/*", ".hid/x" },
    .{ ".hid/*", ".hid/x" },
    .{ ".hid/.*", ".hid/.z" },
    .{ ".hid/?", ".hid/x" },
    .{ "*hid*", "" },
    .{ "?hid", "" },
    .{ "[.]f", "" },
    .{ "[.]*", "" },
    .{ ".*f", ".f" },
    .{ "?f", "" },
    .{ "f*", "f" },
    .{ "f?", "" },
    .{ "*f", "f" },
    .{ "*f*", "f" },
    .{ "??", "ab|sl" },
    .{ "???", "[br|a*b|a.b/|lnk/" },
    .{ "????", "" },
    .{ "?", "Q|a/|d/|f" },
    .{ "a*", "a*b|a.b/|a/|ab" },
    .{ "a?", "ab" },
    .{ "a*b", "a*b|a.b/|ab" },
    .{ "a?b", "a*b|a.b/" },
    .{ "a.b/*", "a.b/x" },
    .{ "a.b*", "a.b/" },
    .{ "a.b*/x", "a.b/x" },
    .{ "a*/x", "a.b/x|a/x" },
    .{ "a?/x", "" },
    .{ "*b*/x", "a.b/x" },
    .{ "*.b/*", "a.b/x" },
    .{ "sp*", "sp ace/" },
    .{ "sp\\ ace/*", "sp ace/q r" },
    .{ "sp*/*", "sp ace/q r" },
    .{ "sp*/q*", "sp ace/q r" },
    .{ "*ace*", "sp ace/" },
    .{ "-*", "-dash" },
    .{ "[-]*", "-dash" },
    .{ "[a-]*", "-dash|a*b|a.b/|a/|ab" },
    .{ "[[]*", "[br" },
    .{ "\\[*", "[br" },
    .{ "[[]br", "[br" },
    .{ "a\\*b*", "a*b" },
    .{ "a[*]b", "a*b" },
    .{ "a\\**", "a*b" },
    .{ "\\a*", "a*b|a.b/|a/|ab" },
    .{ "\\a/*", "a/b2|a/x" },
    .{ "a\\/*", "a/b2|a/x" },
    .{ "*\\/", "a.b/|a/|d/|lnk/|sp ace/" },
    .{ "[*]*", "" },
    .{ "**", "-dash|Q|UPPER.C|[br|a*b|a.b/|a/|ab|broken|d/|f|lnk/|sl|sp ace/" },
    .{ "**/x", "a.b/x|a/x" },
    .{ "*/**", "a.b/x|a/b2|a/x|d/e/|d/f.c|d/g.h|d/h.cc|d/up/|lnk/e/|lnk/f.c|lnk/g.h|lnk/h.cc|lnk/up/|sp ace/q r" },
    .{ "**/**", "a.b/x|a/b2|a/x|d/e/|d/f.c|d/g.h|d/h.cc|d/up/|lnk/e/|lnk/f.c|lnk/g.h|lnk/h.cc|lnk/up/|sp ace/q r" },
    .{ "*/*/", "d/e/|d/up/|lnk/e/|lnk/up/" },
    .{ "*/e/z", "d/e/z|lnk/e/z" },
    .{ "d/e/z*", "d/e/z|d/e/z2" },
    .{ "d/e/z?", "d/e/z2" },
    .{ "d/e/*/", "" },
    .{ "d/*/", "d/e/|d/up/" },
    .{ "d/*/*/", "d/up/a.b/|d/up/a/|d/up/d/|d/up/lnk/|d/up/sp ace/" },
    .{ "d/e*/", "d/e/" },
    .{ "d/up/*", "d/up/-dash|d/up/Q|d/up/UPPER.C|d/up/[br|d/up/a*b|d/up/a.b/|d/up/a/|d/up/ab|d/up/broken|d/up/d/|d/up/f|d/up/lnk/|d/up/sl|d/up/sp ace/" },
    .{ "d/up/a/*", "d/up/a/b2|d/up/a/x" },
    .{ "d/up/*/x", "d/up/a.b/x|d/up/a/x" },
    .{ "*/up", "d/up/|lnk/up/" },
    .{ "*/up/", "d/up/|lnk/up/" },
    .{ "*/up/*", "d/up/-dash|d/up/Q|d/up/UPPER.C|d/up/[br|d/up/a*b|d/up/a.b/|d/up/a/|d/up/ab|d/up/broken|d/up/d/|d/up/f|d/up/lnk/|d/up/sl|d/up/sp ace/|lnk/up/-dash|lnk/up/Q|lnk/up/UPPER.C|lnk/up/[br|lnk/up/a*b|lnk/up/a.b/|lnk/up/a/|lnk/up/ab|lnk/up/broken|lnk/up/d/|lnk/up/f|lnk/up/lnk/|lnk/up/sl|lnk/up/sp ace/" },
    .{ "sl*", "sl" },
    .{ "sl/*", "" },
    .{ "[s]l", "sl" },
    .{ "a/b?", "a/b2" },
    .{ "a/b2/*", "" },
    .{ "a/*2", "a/b2" },
    .{ "Q*", "Q" },
    .{ "a*", "a*b|a.b/|a/|ab" },
    .{ "[Qq]", "Q" },
    .{ "[Qq]*", "Q" },
    .{ "Q?", "" },
    .{ "?b", "ab" },
    .{ "?.?", "a.b/" },
    .{ "*.*", "UPPER.C|a.b/" },
    .{ "*.*/", "a.b/" },
    .{ "*.*/*", "a.b/x" },
};

test "mark_dirs is bash's markdirs" {
    var tmp = testing.tmpDir(.{ .iterate = true });
    defer tmp.cleanup();
    try makeTree(tmp.dir);
    for (markcases) |c| try expectExpand(tmp.dir, c[0], .{ .mark_dirs = true }, c[1]);
}

test "an absolute pattern gives absolute paths" {
    var tmp = testing.tmpDir(.{ .iterate = true });
    defer tmp.cleanup();
    try makeTree(tmp.dir);
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const a = arena_state.allocator();
    const root_native = try tmp.dir.realPathFileAlloc(testing.io, ".", a);
    // (on Windows the path has backslashes: text, so the pattern has each one quoted, and the results keep them)
    const root = root_native;
    const pat_root = if (on_win) try std.mem.replaceOwned(u8, a, root_native, "\\", "\\\\") else root_native;
    // Another directory is the starting one: the result does not depend on it.
    var other = testing.tmpDir(.{ .iterate = true });
    defer other.cleanup();
    const pat = try std.fmt.allocPrint(a, "{s}/a/*", .{pat_root});
    const got = try expand(a, testing.io, other.dir, pat, .{});
    try testing.expectEqual(@as(usize, 2), got.len);
    try testing.expectEqualStrings(try std.fmt.allocPrint(a, "{s}/a/b2", .{root}), got[0]);
    try testing.expectEqualStrings(try std.fmt.allocPrint(a, "{s}/a/x", .{root}), got[1]);
    const lit = try expand(a, testing.io, other.dir, try std.fmt.allocPrint(a, "{s}/ab", .{pat_root}), .{});
    try testing.expectEqual(@as(usize, 1), lit.len);
    const none = try expand(a, testing.io, tmp.dir, try std.fmt.allocPrint(a, "{s}/nope*", .{pat_root}), .{});
    try testing.expectEqual(@as(usize, 0), none.len);
    // The root, and a pattern in it.
    const r = try expand(a, testing.io, other.dir, "/", .{});
    try testing.expectEqual(@as(usize, 1), r.len);
    try testing.expectEqualStrings("/", r[0]);
    if (!on_win) { // ("//" begins a share name on Windows)
        const rr = try expand(a, testing.io, other.dir, "//", .{});
        try testing.expectEqualStrings("//", rr[0]);
    }
}

test "Windows: both separators in a pattern, a drive, a quoted character" {
    if (!on_win) return error.SkipZigTest;
    var tmp = testing.tmpDir(.{ .iterate = true });
    defer tmp.cleanup();
    try makeTree(tmp.dir);
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const a = arena_state.allocator();
    try expectExpand(tmp.dir, "a/*", .{}, "a/b2|a/x");
    // a backslash that is text (the shell hands it over quoted) separates, and stays as written
    const got = try joined(a, try expand(a, testing.io, tmp.dir, "a\\\\*", .{}));
    try testing.expectEqualStrings("a\\b2|a\\x", got);
    try testing.expectEqualStrings("d\\e/z|d\\e/z2", try joined(a, try expand(a, testing.io, tmp.dir, "d\\\\e/z*", .{})));
    try testing.expectEqualStrings("d\\e/|d\\f.c|d\\g.h|d\\h.cc", try joined(a, try expand(a, testing.io, tmp.dir, "d\\\\*", .{ .mark_dirs = true })));
    try testing.expectEqualStrings("a.b\\|a\\|d\\|sp ace\\", try joined(a, try expand(a, testing.io, tmp.dir, "[ads]*\\\\", .{})));
    // a separator written twice is kept as written
    try testing.expectEqualStrings("a//b2|a//x", try joined(a, try expand(a, testing.io, tmp.dir, "a//*", .{})));
    // a quoted character is itself, as elsewhere: the shell quotes `-`, `!`, `(` ... of a quoted word
    try testing.expectEqualStrings("-dash", try joined(a, try expand(a, testing.io, tmp.dir, "\\-d*", .{})));
    try testing.expectEqualStrings("a.b/x", try joined(a, try expand(a, testing.io, tmp.dir, "a\\.b/*", .{})));
    try testing.expectEqualStrings("", try joined(a, try expand(a, testing.io, tmp.dir, "a\\*", .{})));
    // a pattern with a drive: the results start with it, written as the pattern has it
    const real = try tmp.dir.realPathFileAlloc(testing.io, ".", a);
    try testing.expect(real.len > 3 and real[1] == ':');
    var quoted: std.ArrayList(u8) = .empty;
    for (real) |c| {
        if (c == '\\' or c == '-' or c == '(' or c == ')' or c == '!' or c == '+' or c == '@') try quoted.append(a, '\\');
        try quoted.append(a, c);
    }
    const drive_pat = try std.fmt.allocPrint(a, "{s}\\\\a/x*", .{quoted.items});
    const via = try expand(a, testing.io, tmp.dir, drive_pat, .{});
    try testing.expectEqual(@as(usize, 1), via.len);
    try testing.expectEqualStrings(try std.fmt.allocPrint(a, "{s}\\a/x", .{real}), via[0]);
    // the root of the drive of the pattern
    const root = try std.fmt.allocPrint(a, "{c}:\\\\", .{real[0]});
    const rr = try expand(a, testing.io, tmp.dir, root, .{});
    try testing.expectEqual(@as(usize, 1), rr.len);
    try testing.expectEqualStrings(try std.fmt.allocPrint(a, "{c}:\\", .{real[0]}), rr[0]);
    const root2 = try std.fmt.allocPrint(a, "{c}:/", .{real[0]});
    const rr2 = try expand(a, testing.io, tmp.dir, root2, .{});
    try testing.expectEqual(@as(usize, 1), rr2.len);
    try testing.expectEqualStrings(root2, rr2[0]);
}

/// What the second pass adds to `tree`: a deeper chain, an empty directory,
/// names with dots, case, spaces and the punctuation a shell treats alone.
const tree_more = [_][]const u8{
    "d:empty",
    "f:e/f/g/h/leaf",
    "f:x.y.z",
    "f:.a.b",
    "f:Z9",
    "f:z9",
    "f:a b c",
    "f:~tilde",
    "f:#hash",
    "f:%pc",
    "f:=eq",
    "f:\"q",
    "f:d/h.c1",
    "f:d/e/z9",
    "f:a/b3",
    "f:a/x1",
    "f:d/..x",
    "f:d/f..",
    "f:e/f/g/k",
};

fn makeTreeMore(dir: Io.Dir) !void {
    try makeTree(dir);
    const io = testing.io;
    no_lower_z9 = false;
    for (tree_more) |t| {
        const rest = t[2..];
        if (on_win and winBadName(rest)) continue;
        if (std.mem.eql(u8, rest, "z9")) {
            // "Z9" was made just before: the same file here, or another one
            if (dir.access(io, "z9", .{})) |_| {
                no_lower_z9 = true;
                continue;
            } else |_| {}
        }
        switch (t[0]) {
            'd' => try dir.createDirPath(io, rest),
            else => {
                if (std.fs.path.dirname(rest)) |p| try dir.createDirPath(io, p);
                try dir.writeFile(io, .{ .sub_path = rest, .data = "" });
            },
        }
    }
}

// A second pass in the extended tree, each pattern run on the build host
// through bash (nullglob) in the same tree, in plain mode, with dotglob
// (period = false) and with the directories marked (bash has no markdirs:
// the plain output marked with `[ -d ]` and sorted in C order). dash agrees
// with bash unless a comment says; for `*//`, `*///x` and `*/e//` bash
// collapses the extra slashes and dash, like this file, keeps them as
// written. The patterns without a wildcard are not run by the shells
// against the file system, so those four results are by hand.
const cases2 = [_]Case{
    .{ "[a-b]/*", "a/b2|a/b3|a/x|a/x1" },
    .{ "[!a]/*", "d/e|d/f..|d/f.c|d/g.h|d/h.c1|d/h.cc|d/up|e/f" },
    .{ "[^a]/*", "d/e|d/f..|d/f.c|d/g.h|d/h.c1|d/h.cc|d/up|e/f" }, // bash; dash differs
    .{ "[[:lower:]]/", "a/|d/|e/" },
    .{ "[ad]/[ex]*", "a/x|a/x1|d/e" },
    .{ "*[xy]", "empty" },
    .{ "*/[xy]", "a.b/x|a/x" },
    .{ "*/[xy]*", "a.b/x|a/x|a/x1" },
    .{ "a/[!.]*", "a/b2|a/b3|a/x|a/x1" },
    .{ "a/[^.]*", "a/b2|a/b3|a/x|a/x1" }, // bash; dash differs
    .{ "a/.[a-z]", "a/.y" },
    .{ ".[!a-z]*", "" }, // bash; dash differs
    .{ ".[^a-z]*", "" }, // bash; dash differs
    .{ "d/*.[!h]", "d/f..|d/f.c" },
    .{ "d/[fg].?", "d/f..|d/f.c|d/g.h" },
    .{ "d/*[.]c", "d/f.c" },
    .{ "d/*\\.c", "d/f.c" },
    .{ "d/\\*", "" },
    .{ "??/*", "" },
    .{ "?/*", "a/b2|a/b3|a/x|a/x1|d/e|d/f..|d/f.c|d/g.h|d/h.c1|d/h.cc|d/up|e/f" },
    .{ "???/*", "a.b/x|lnk/e|lnk/f..|lnk/f.c|lnk/g.h|lnk/h.c1|lnk/h.cc|lnk/up" },
    .{ "[[:alnum:]]/x", "a/x" },
    .{ "[[:punct:]]*", "\"q|#hash|%pc|-dash|=eq|[br|~tilde" },
    .{ "[[:punct:]]?", "\"q" },
    .{ "\\\\*", "" },
    .{ "*//", "a.b//|a//|d//|e//|empty//|lnk//|sp ace//" }, // as written; bash collapses the slashes, dash keeps them
    .{ "a///*", "a///b2|a///b3|a///x|a///x1" },
    .{ "*///x", "a.b///x|a///x" }, // as written; bash collapses the slashes, dash keeps them
    .{ "./*/", "./a.b/|./a/|./d/|./e/|./empty/|./lnk/|./sp ace/" },
    .{ "./*/x", "./a.b/x|./a/x" },
    .{ "././*/", "././a.b/|././a/|././d/|././e/|././empty/|././lnk/|././sp ace/" },
    .{ "d/e/../g.*", "d/e/../g.h" },
    .{ "d/e/../*.[ch]", "d/e/../f.c|d/e/../g.h" },
    .{ "./d/./e/z*", "./d/./e/z|./d/./e/z2|./d/./e/z9" },
    .{ "d/./e/./z*", "d/./e/./z|d/./e/./z2|d/./e/./z9" },
    .{ "d//e//z*", "d//e//z|d//e//z2|d//e//z9" },
    .{ "d/e/./*", "d/e/./z|d/e/./z2|d/e/./z9" },
    .{ "*/./x", "a.b/./x|a/./x" },
    .{ "*/../x", "" },
    .{ "a/b*/", "" },
    .{ "a/x*/", "" },
    .{ "*/e/", "d/e/|lnk/e/" },
    .{ "*/e//", "d/e//|lnk/e//" }, // as written; bash collapses the slashes, dash keeps them
    .{ "*/e/z/", "" },
    .{ "*/*/z/", "" },
    .{ "*/*/z*/", "" },
    .{ "lnk/*/", "lnk/e/|lnk/up/" },
    .{ "lnk/e/*/", "" },
    .{ "lnk/up/a/*", "lnk/up/a/b2|lnk/up/a/b3|lnk/up/a/x|lnk/up/a/x1" },
    .{ "l*/e/*", "lnk/e/z|lnk/e/z2|lnk/e/z9" },
    .{ "l*k/*", "lnk/e|lnk/f..|lnk/f.c|lnk/g.h|lnk/h.c1|lnk/h.cc|lnk/up" },
    .{ "?nk/*", "lnk/e|lnk/f..|lnk/f.c|lnk/g.h|lnk/h.c1|lnk/h.cc|lnk/up" },
    .{ "[l]nk/*", "lnk/e|lnk/f..|lnk/f.c|lnk/g.h|lnk/h.c1|lnk/h.cc|lnk/up" },
    .{ "[lm]nk/e/z?", "lnk/e/z2|lnk/e/z9" },
    .{ "broken/*", "" },
    .{ "broken*/", "" },
    .{ "br*", "broken" },
    .{ "bro*n", "broken" },
    .{ "b?oken", "broken" },
    .{ "*r*k*", "broken" },
    .{ "*o*e*", "broken" },
    .{ "?r????", "broken" },
    .{ "s?", "sl" },
    .{ "?l", "sl" },
    .{ "*l", "sl" },
    .{ "s*l", "sl" },
    .{ "sl*", "sl" },
    .{ "[a-z][a-z]", "ab|sl" },
    .{ "[a-z][a-z][a-z]", "lnk" },
    .{ "[A-Za-z]", "Q|a|d|e|f" },
    .{ "[0-9]*", "" },
    .{ "[!0-9]?", "\"q|Z9|ab|sl|z9" },
    .{ "x.y.z", "x.y.z" },
    .{ "x.*", "x.y.z" },
    .{ "x.*.z", "x.y.z" },
    .{ "x.?.z", "x.y.z" },
    .{ "*.y.*", "x.y.z" },
    .{ "*.*.*", "x.y.z" },
    .{ ".a.*", ".a.b" },
    .{ ".a*", ".a.b" },
    .{ ".?.b", ".a.b" },
    .{ ".*.b", ".a.b" },
    .{ "?a.b", "" },
    .{ ".?.?", ".a.b" },
    .{ ".*.*", ".a.b" }, // bash; dash differs
    .{ "*.*.*/", "" },
    .{ "Z*", "Z9" },
    .{ "z*", "z9" },
    .{ "[Zz]9", "Z9|z9" },
    .{ "[Zz]?", "Z9|z9" },
    .{ "*9", "Z9|z9" },
    .{ "?9", "Z9|z9" },
    .{ "a?b?c", "a b c" },
    .{ "a*b*c", "a b c" },
    .{ "a b*", "a b c" },
    .{ "a?b*", "a b c|a*b|a.b" },
    .{ "a\\ b*", "a b c" },
    .{ "a\\ b\\ c", "a b c" },
    .{ "\"*", "\"q" },
    .{ "~*", "~tilde" },
    .{ "\\~*", "~tilde" },
    .{ "#*", "#hash" },
    .{ "%*", "%pc" },
    .{ "=*", "=eq" },
    .{ "*=", "" },
    .{ "*#", "" },
    .{ "*%", "" },
    .{ "[~#%=]*", "#hash|%pc|=eq|~tilde" },
    .{ "e/*", "e/f" },
    .{ "e/*/", "e/f/" },
    .{ "e/*/*", "e/f/g" },
    .{ "e/f/*", "e/f/g" },
    .{ "e/f/*/*", "e/f/g/h|e/f/g/k" },
    .{ "e/*/*/*/", "e/f/g/h/" },
    .{ "e/*/*/*/*", "e/f/g/h/leaf" },
    .{ "e/f/g/h/*", "e/f/g/h/leaf" },
    .{ "e/f/g/*/le*", "e/f/g/h/leaf" },
    .{ "e/*/g/h/l*", "e/f/g/h/leaf" },
    .{ "e/?/?/?/leaf", "e/f/g/h/leaf" },
    .{ "*/*/*/*/leaf", "e/f/g/h/leaf" },
    .{ "empty*", "empty" },
    .{ "empty/*", "" },
    .{ "empty/", "empty/" },
    .{ "emp*/", "empty/" },
    .{ "*/empty", "" },
    .{ "?mpty", "empty" },
    .{ "[e]mpty/*", "" },
    .{ "e*", "e|empty" },
    .{ "e?", "" },
    .{ "e?/", "" },
    .{ "?/", "a/|d/|e/" },
    .{ "??/", "" },
    .{ "*/*/*/*/", "d/up/d/e/|d/up/d/up/|d/up/e/f/|d/up/lnk/e/|d/up/lnk/up/|e/f/g/h/|lnk/up/d/e/|lnk/up/d/up/|lnk/up/e/f/|lnk/up/lnk/e/|lnk/up/lnk/up/" },
    .{ "d/*/*/*", "d/up/a.b/x|d/up/a/b2|d/up/a/b3|d/up/a/x|d/up/a/x1|d/up/d/e|d/up/d/f..|d/up/d/f.c|d/up/d/g.h|d/up/d/h.c1|d/up/d/h.cc|d/up/d/up|d/up/e/f|d/up/lnk/e|d/up/lnk/f..|d/up/lnk/f.c|d/up/lnk/g.h|d/up/lnk/h.c1|d/up/lnk/h.cc|d/up/lnk/up|d/up/sp ace/q r" },
    .{ "d/e*/*", "d/e/z|d/e/z2|d/e/z9" },
    .{ "d/e/z[0-9]", "d/e/z2|d/e/z9" },
    .{ "d/e/z[!0-9]", "" },
    .{ "d/e/z[1-3]", "d/e/z2" },
    .{ "d/e/z[2-3]", "d/e/z2" },
    .{ "d/[e]*", "d/e" },
    .{ "d/[!e]*", "d/f..|d/f.c|d/g.h|d/h.c1|d/h.cc|d/up" },
    .{ "d/[e-g]*", "d/e|d/f..|d/f.c|d/g.h" },
    .{ "d/[!e-g]*", "d/h.c1|d/h.cc|d/up" },
    .{ "d/h*", "d/h.c1|d/h.cc" },
    .{ "d/h.*", "d/h.c1|d/h.cc" },
    .{ "d/h.c?", "d/h.c1|d/h.cc" },
    .{ "d/h.?", "" },
    .{ "d/h.??", "d/h.c1|d/h.cc" },
    .{ "d/*.c*", "d/f.c|d/h.c1|d/h.cc" },
    .{ "d/*.cc", "d/h.cc" },
    .{ "d/*c*c", "d/h.cc" },
    .{ "d/*..", "d/f.." },
    .{ "d/*.*.*", "d/f.." },
    .{ "D/*", "" },
    .{ "d/E*", "" },
    .{ "a/[bx]*", "a/b2|a/b3|a/x|a/x1" },
    .{ "a/[xb]2", "a/b2" },
    .{ "a/[!b]*", "a/x|a/x1" },
    .{ "a/*[0-9]", "a/b2|a/b3|a/x1" },
    .{ "a/*[!0-9]", "a/x" },
    .{ "a/b[2-9]", "a/b2|a/b3" },
    .{ "a/b[!2-9]", "" },
    .{ ".hid/*", ".hid/x" },
    .{ ".hid/?", ".hid/x" },
    .{ ".hid/[!.]", ".hid/x" },
    .{ ".hid/[.]*", "" },
    .{ ".hid/.*", ".hid/.z" }, // bash; dash differs
    .{ ".hid*/", ".hid/" },
    .{ ".h*d/x", ".hid/x" },
    .{ ".hid/x*", ".hid/x" },
    .{ ".[h]id", ".hid" },
    .{ ".[h]id/*", ".hid/x" },
    .{ ".?id/*", ".hid/x" },
};

const dotcases2 = [_]Case{
    .{ "[a-b]/*", "a/.y|a/b2|a/b3|a/x|a/x1" },
    .{ "[!a]/*", "d/..x|d/e|d/f..|d/f.c|d/g.h|d/h.c1|d/h.cc|d/up|e/f" },
    .{ "[^a]/*", "d/..x|d/e|d/f..|d/f.c|d/g.h|d/h.c1|d/h.cc|d/up|e/f" }, // bash; dash differs
    .{ "[[:lower:]]/", "a/|d/|e/" },
    .{ "[ad]/[ex]*", "a/x|a/x1|d/e" },
    .{ "*[xy]", "empty" },
    .{ "*/[xy]", ".hid/x|a.b/x|a/x" },
    .{ "*/[xy]*", ".hid/x|a.b/x|a/x|a/x1" },
    .{ "a/[!.]*", "a/b2|a/b3|a/x|a/x1" },
    .{ "a/[^.]*", "a/b2|a/b3|a/x|a/x1" }, // bash; dash differs
    .{ "a/.[a-z]", "a/.y" },
    .{ ".[!a-z]*", "" }, // bash; dash differs
    .{ ".[^a-z]*", "" }, // bash; dash differs
    .{ "d/*.[!h]", "d/..x|d/f..|d/f.c" },
    .{ "d/[fg].?", "d/f..|d/f.c|d/g.h" },
    .{ "d/*[.]c", "d/f.c" },
    .{ "d/*\\.c", "d/f.c" },
    .{ "d/\\*", "" },
    .{ "??/*", "" },
    .{ "?/*", "a/.y|a/b2|a/b3|a/x|a/x1|d/..x|d/e|d/f..|d/f.c|d/g.h|d/h.c1|d/h.cc|d/up|e/f" },
    .{ "???/*", "a.b/x|lnk/..x|lnk/e|lnk/f..|lnk/f.c|lnk/g.h|lnk/h.c1|lnk/h.cc|lnk/up" },
    .{ "[[:alnum:]]/x", "a/x" },
    .{ "[[:punct:]]*", "\"q|#hash|%pc|-dash|.a.b|.f|.hid|=eq|[br|~tilde" },
    .{ "[[:punct:]]?", "\"q|.f" },
    .{ "\\\\*", "" },
    .{ "*//", ".hid//|a.b//|a//|d//|e//|empty//|lnk//|sp ace//" }, // as written; bash collapses the slashes, dash keeps them
    .{ "a///*", "a///.y|a///b2|a///b3|a///x|a///x1" },
    .{ "*///x", ".hid///x|a.b///x|a///x" }, // as written; bash collapses the slashes, dash keeps them
    .{ "./*/", "./.hid/|./a.b/|./a/|./d/|./e/|./empty/|./lnk/|./sp ace/" },
    .{ "./*/x", "./.hid/x|./a.b/x|./a/x" },
    .{ "././*/", "././.hid/|././a.b/|././a/|././d/|././e/|././empty/|././lnk/|././sp ace/" },
    .{ "d/e/../g.*", "d/e/../g.h" },
    .{ "d/e/../*.[ch]", "d/e/../f.c|d/e/../g.h" },
    .{ "./d/./e/z*", "./d/./e/z|./d/./e/z2|./d/./e/z9" },
    .{ "d/./e/./z*", "d/./e/./z|d/./e/./z2|d/./e/./z9" },
    .{ "d//e//z*", "d//e//z|d//e//z2|d//e//z9" },
    .{ "d/e/./*", "d/e/./.dot|d/e/./z|d/e/./z2|d/e/./z9" },
    .{ "*/./x", ".hid/./x|a.b/./x|a/./x" },
    .{ "*/../x", "" },
    .{ "a/b*/", "" },
    .{ "a/x*/", "" },
    .{ "*/e/", "d/e/|lnk/e/" },
    .{ "*/e//", "d/e//|lnk/e//" }, // as written; bash collapses the slashes, dash keeps them
    .{ "*/e/z/", "" },
    .{ "*/*/z/", "" },
    .{ "*/*/z*/", "" },
    .{ "lnk/*/", "lnk/e/|lnk/up/" },
    .{ "lnk/e/*/", "" },
    .{ "lnk/up/a/*", "lnk/up/a/.y|lnk/up/a/b2|lnk/up/a/b3|lnk/up/a/x|lnk/up/a/x1" },
    .{ "l*/e/*", "lnk/e/.dot|lnk/e/z|lnk/e/z2|lnk/e/z9" },
    .{ "l*k/*", "lnk/..x|lnk/e|lnk/f..|lnk/f.c|lnk/g.h|lnk/h.c1|lnk/h.cc|lnk/up" },
    .{ "?nk/*", "lnk/..x|lnk/e|lnk/f..|lnk/f.c|lnk/g.h|lnk/h.c1|lnk/h.cc|lnk/up" },
    .{ "[l]nk/*", "lnk/..x|lnk/e|lnk/f..|lnk/f.c|lnk/g.h|lnk/h.c1|lnk/h.cc|lnk/up" },
    .{ "[lm]nk/e/z?", "lnk/e/z2|lnk/e/z9" },
    .{ "broken/*", "" },
    .{ "broken*/", "" },
    .{ "br*", "broken" },
    .{ "bro*n", "broken" },
    .{ "b?oken", "broken" },
    .{ "*r*k*", "broken" },
    .{ "*o*e*", "broken" },
    .{ "?r????", "broken" },
    .{ "s?", "sl" },
    .{ "?l", "sl" },
    .{ "*l", "sl" },
    .{ "s*l", "sl" },
    .{ "sl*", "sl" },
    .{ "[a-z][a-z]", "ab|sl" },
    .{ "[a-z][a-z][a-z]", "lnk" },
    .{ "[A-Za-z]", "Q|a|d|e|f" },
    .{ "[0-9]*", "" },
    .{ "[!0-9]?", "\"q|.f|Z9|ab|sl|z9" },
    .{ "x.y.z", "x.y.z" },
    .{ "x.*", "x.y.z" },
    .{ "x.*.z", "x.y.z" },
    .{ "x.?.z", "x.y.z" },
    .{ "*.y.*", "x.y.z" },
    .{ "*.*.*", ".a.b|x.y.z" },
    .{ ".a.*", ".a.b" },
    .{ ".a*", ".a.b" },
    .{ ".?.b", ".a.b" },
    .{ ".*.b", ".a.b" },
    .{ "?a.b", ".a.b" },
    .{ ".?.?", ".a.b" },
    .{ ".*.*", ".a.b" }, // bash; dash differs
    .{ "*.*.*/", "" },
    .{ "Z*", "Z9" },
    .{ "z*", "z9" },
    .{ "[Zz]9", "Z9|z9" },
    .{ "[Zz]?", "Z9|z9" },
    .{ "*9", "Z9|z9" },
    .{ "?9", "Z9|z9" },
    .{ "a?b?c", "a b c" },
    .{ "a*b*c", "a b c" },
    .{ "a b*", "a b c" },
    .{ "a?b*", "a b c|a*b|a.b" },
    .{ "a\\ b*", "a b c" },
    .{ "a\\ b\\ c", "a b c" },
    .{ "\"*", "\"q" },
    .{ "~*", "~tilde" },
    .{ "\\~*", "~tilde" },
    .{ "#*", "#hash" },
    .{ "%*", "%pc" },
    .{ "=*", "=eq" },
    .{ "*=", "" },
    .{ "*#", "" },
    .{ "*%", "" },
    .{ "[~#%=]*", "#hash|%pc|=eq|~tilde" },
    .{ "e/*", "e/f" },
    .{ "e/*/", "e/f/" },
    .{ "e/*/*", "e/f/g" },
    .{ "e/f/*", "e/f/g" },
    .{ "e/f/*/*", "e/f/g/h|e/f/g/k" },
    .{ "e/*/*/*/", "e/f/g/h/" },
    .{ "e/*/*/*/*", "e/f/g/h/leaf" },
    .{ "e/f/g/h/*", "e/f/g/h/leaf" },
    .{ "e/f/g/*/le*", "e/f/g/h/leaf" },
    .{ "e/*/g/h/l*", "e/f/g/h/leaf" },
    .{ "e/?/?/?/leaf", "e/f/g/h/leaf" },
    .{ "*/*/*/*/leaf", "e/f/g/h/leaf" },
    .{ "empty*", "empty" },
    .{ "empty/*", "" },
    .{ "empty/", "empty/" },
    .{ "emp*/", "empty/" },
    .{ "*/empty", "" },
    .{ "?mpty", "empty" },
    .{ "[e]mpty/*", "" },
    .{ "e*", "e|empty" },
    .{ "e?", "" },
    .{ "e?/", "" },
    .{ "?/", "a/|d/|e/" },
    .{ "??/", "" },
    .{ "*/*/*/*/", "d/up/d/e/|d/up/d/up/|d/up/e/f/|d/up/lnk/e/|d/up/lnk/up/|e/f/g/h/|lnk/up/d/e/|lnk/up/d/up/|lnk/up/e/f/|lnk/up/lnk/e/|lnk/up/lnk/up/" },
    .{ "d/*/*/*", "d/up/.hid/.z|d/up/.hid/x|d/up/a.b/x|d/up/a/.y|d/up/a/b2|d/up/a/b3|d/up/a/x|d/up/a/x1|d/up/d/..x|d/up/d/e|d/up/d/f..|d/up/d/f.c|d/up/d/g.h|d/up/d/h.c1|d/up/d/h.cc|d/up/d/up|d/up/e/f|d/up/lnk/..x|d/up/lnk/e|d/up/lnk/f..|d/up/lnk/f.c|d/up/lnk/g.h|d/up/lnk/h.c1|d/up/lnk/h.cc|d/up/lnk/up|d/up/sp ace/q r" },
    .{ "d/e*/*", "d/e/.dot|d/e/z|d/e/z2|d/e/z9" },
    .{ "d/e/z[0-9]", "d/e/z2|d/e/z9" },
    .{ "d/e/z[!0-9]", "" },
    .{ "d/e/z[1-3]", "d/e/z2" },
    .{ "d/e/z[2-3]", "d/e/z2" },
    .{ "d/[e]*", "d/e" },
    .{ "d/[!e]*", "d/..x|d/f..|d/f.c|d/g.h|d/h.c1|d/h.cc|d/up" },
    .{ "d/[e-g]*", "d/e|d/f..|d/f.c|d/g.h" },
    .{ "d/[!e-g]*", "d/..x|d/h.c1|d/h.cc|d/up" },
    .{ "d/h*", "d/h.c1|d/h.cc" },
    .{ "d/h.*", "d/h.c1|d/h.cc" },
    .{ "d/h.c?", "d/h.c1|d/h.cc" },
    .{ "d/h.?", "" },
    .{ "d/h.??", "d/h.c1|d/h.cc" },
    .{ "d/*.c*", "d/f.c|d/h.c1|d/h.cc" },
    .{ "d/*.cc", "d/h.cc" },
    .{ "d/*c*c", "d/h.cc" },
    .{ "d/*..", "d/f.." },
    .{ "d/*.*.*", "d/..x|d/f.." },
    .{ "D/*", "" },
    .{ "d/E*", "" },
    .{ "a/[bx]*", "a/b2|a/b3|a/x|a/x1" },
    .{ "a/[xb]2", "a/b2" },
    .{ "a/[!b]*", "a/.y|a/x|a/x1" },
    .{ "a/*[0-9]", "a/b2|a/b3|a/x1" },
    .{ "a/*[!0-9]", "a/.y|a/x" },
    .{ "a/b[2-9]", "a/b2|a/b3" },
    .{ "a/b[!2-9]", "" },
    .{ ".hid/*", ".hid/.z|.hid/x" },
    .{ ".hid/?", ".hid/x" },
    .{ ".hid/[!.]", ".hid/x" },
    .{ ".hid/[.]*", ".hid/.z" },
    .{ ".hid/.*", ".hid/.z" }, // bash; dash differs
    .{ ".hid*/", ".hid/" },
    .{ ".h*d/x", ".hid/x" },
    .{ ".hid/x*", ".hid/x" },
    .{ ".[h]id", ".hid" },
    .{ ".[h]id/*", ".hid/.z|.hid/x" },
    .{ ".?id/*", ".hid/.z|.hid/x" },
};

const markcases2 = [_]Case{
    .{ "[a-b]/*", "a/b2|a/b3|a/x|a/x1" },
    .{ "[!a]/*", "d/e/|d/f..|d/f.c|d/g.h|d/h.c1|d/h.cc|d/up/|e/f/" },
    .{ "[^a]/*", "d/e/|d/f..|d/f.c|d/g.h|d/h.c1|d/h.cc|d/up/|e/f/" }, // bash; dash differs
    .{ "[[:lower:]]/", "a/|d/|e/" },
    .{ "[ad]/[ex]*", "a/x|a/x1|d/e/" },
    .{ "*[xy]", "empty/" },
    .{ "*/[xy]", "a.b/x|a/x" },
    .{ "*/[xy]*", "a.b/x|a/x|a/x1" },
    .{ "a/[!.]*", "a/b2|a/b3|a/x|a/x1" },
    .{ "a/[^.]*", "a/b2|a/b3|a/x|a/x1" }, // bash; dash differs
    .{ "a/.[a-z]", "a/.y" },
    .{ ".[!a-z]*", "" }, // bash; dash differs
    .{ ".[^a-z]*", "" }, // bash; dash differs
    .{ "d/*.[!h]", "d/f..|d/f.c" },
    .{ "d/[fg].?", "d/f..|d/f.c|d/g.h" },
    .{ "d/*[.]c", "d/f.c" },
    .{ "d/*\\.c", "d/f.c" },
    .{ "d/\\*", "" },
    .{ "??/*", "" },
    .{ "?/*", "a/b2|a/b3|a/x|a/x1|d/e/|d/f..|d/f.c|d/g.h|d/h.c1|d/h.cc|d/up/|e/f/" },
    .{ "???/*", "a.b/x|lnk/e/|lnk/f..|lnk/f.c|lnk/g.h|lnk/h.c1|lnk/h.cc|lnk/up/" },
    .{ "[[:alnum:]]/x", "a/x" },
    .{ "[[:punct:]]*", "\"q|#hash|%pc|-dash|=eq|[br|~tilde" },
    .{ "[[:punct:]]?", "\"q" },
    .{ "\\\\*", "" },
    .{ "*//", "a.b//|a//|d//|e//|empty//|lnk//|sp ace//" }, // as written; bash collapses the slashes, dash keeps them
    .{ "a///*", "a///b2|a///b3|a///x|a///x1" },
    .{ "*///x", "a.b///x|a///x" }, // as written; bash collapses the slashes, dash keeps them
    .{ "./*/", "./a.b/|./a/|./d/|./e/|./empty/|./lnk/|./sp ace/" },
    .{ "./*/x", "./a.b/x|./a/x" },
    .{ "././*/", "././a.b/|././a/|././d/|././e/|././empty/|././lnk/|././sp ace/" },
    .{ "d/e/../g.*", "d/e/../g.h" },
    .{ "d/e/../*.[ch]", "d/e/../f.c|d/e/../g.h" },
    .{ "./d/./e/z*", "./d/./e/z|./d/./e/z2|./d/./e/z9" },
    .{ "d/./e/./z*", "d/./e/./z|d/./e/./z2|d/./e/./z9" },
    .{ "d//e//z*", "d//e//z|d//e//z2|d//e//z9" },
    .{ "d/e/./*", "d/e/./z|d/e/./z2|d/e/./z9" },
    .{ "*/./x", "a.b/./x|a/./x" },
    .{ "*/../x", "" },
    .{ "a/b*/", "" },
    .{ "a/x*/", "" },
    .{ "*/e/", "d/e/|lnk/e/" },
    .{ "*/e//", "d/e//|lnk/e//" }, // as written; bash collapses the slashes, dash keeps them
    .{ "*/e/z/", "" },
    .{ "*/*/z/", "" },
    .{ "*/*/z*/", "" },
    .{ "lnk/*/", "lnk/e/|lnk/up/" },
    .{ "lnk/e/*/", "" },
    .{ "lnk/up/a/*", "lnk/up/a/b2|lnk/up/a/b3|lnk/up/a/x|lnk/up/a/x1" },
    .{ "l*/e/*", "lnk/e/z|lnk/e/z2|lnk/e/z9" },
    .{ "l*k/*", "lnk/e/|lnk/f..|lnk/f.c|lnk/g.h|lnk/h.c1|lnk/h.cc|lnk/up/" },
    .{ "?nk/*", "lnk/e/|lnk/f..|lnk/f.c|lnk/g.h|lnk/h.c1|lnk/h.cc|lnk/up/" },
    .{ "[l]nk/*", "lnk/e/|lnk/f..|lnk/f.c|lnk/g.h|lnk/h.c1|lnk/h.cc|lnk/up/" },
    .{ "[lm]nk/e/z?", "lnk/e/z2|lnk/e/z9" },
    .{ "broken/*", "" },
    .{ "broken*/", "" },
    .{ "br*", "broken" },
    .{ "bro*n", "broken" },
    .{ "b?oken", "broken" },
    .{ "*r*k*", "broken" },
    .{ "*o*e*", "broken" },
    .{ "?r????", "broken" },
    .{ "s?", "sl" },
    .{ "?l", "sl" },
    .{ "*l", "sl" },
    .{ "s*l", "sl" },
    .{ "sl*", "sl" },
    .{ "[a-z][a-z]", "ab|sl" },
    .{ "[a-z][a-z][a-z]", "lnk/" },
    .{ "[A-Za-z]", "Q|a/|d/|e/|f" },
    .{ "[0-9]*", "" },
    .{ "[!0-9]?", "\"q|Z9|ab|sl|z9" },
    .{ "x.y.z", "x.y.z" },
    .{ "x.*", "x.y.z" },
    .{ "x.*.z", "x.y.z" },
    .{ "x.?.z", "x.y.z" },
    .{ "*.y.*", "x.y.z" },
    .{ "*.*.*", "x.y.z" },
    .{ ".a.*", ".a.b" },
    .{ ".a*", ".a.b" },
    .{ ".?.b", ".a.b" },
    .{ ".*.b", ".a.b" },
    .{ "?a.b", "" },
    .{ ".?.?", ".a.b" },
    .{ ".*.*", ".a.b" }, // bash; dash differs
    .{ "*.*.*/", "" },
    .{ "Z*", "Z9" },
    .{ "z*", "z9" },
    .{ "[Zz]9", "Z9|z9" },
    .{ "[Zz]?", "Z9|z9" },
    .{ "*9", "Z9|z9" },
    .{ "?9", "Z9|z9" },
    .{ "a?b?c", "a b c" },
    .{ "a*b*c", "a b c" },
    .{ "a b*", "a b c" },
    .{ "a?b*", "a b c|a*b|a.b/" },
    .{ "a\\ b*", "a b c" },
    .{ "a\\ b\\ c", "a b c" },
    .{ "\"*", "\"q" },
    .{ "~*", "~tilde" },
    .{ "\\~*", "~tilde" },
    .{ "#*", "#hash" },
    .{ "%*", "%pc" },
    .{ "=*", "=eq" },
    .{ "*=", "" },
    .{ "*#", "" },
    .{ "*%", "" },
    .{ "[~#%=]*", "#hash|%pc|=eq|~tilde" },
    .{ "e/*", "e/f/" },
    .{ "e/*/", "e/f/" },
    .{ "e/*/*", "e/f/g/" },
    .{ "e/f/*", "e/f/g/" },
    .{ "e/f/*/*", "e/f/g/h/|e/f/g/k" },
    .{ "e/*/*/*/", "e/f/g/h/" },
    .{ "e/*/*/*/*", "e/f/g/h/leaf" },
    .{ "e/f/g/h/*", "e/f/g/h/leaf" },
    .{ "e/f/g/*/le*", "e/f/g/h/leaf" },
    .{ "e/*/g/h/l*", "e/f/g/h/leaf" },
    .{ "e/?/?/?/leaf", "e/f/g/h/leaf" },
    .{ "*/*/*/*/leaf", "e/f/g/h/leaf" },
    .{ "empty*", "empty/" },
    .{ "empty/*", "" },
    .{ "empty/", "empty/" },
    .{ "emp*/", "empty/" },
    .{ "*/empty", "" },
    .{ "?mpty", "empty/" },
    .{ "[e]mpty/*", "" },
    .{ "e*", "e/|empty/" },
    .{ "e?", "" },
    .{ "e?/", "" },
    .{ "?/", "a/|d/|e/" },
    .{ "??/", "" },
    .{ "*/*/*/*/", "d/up/d/e/|d/up/d/up/|d/up/e/f/|d/up/lnk/e/|d/up/lnk/up/|e/f/g/h/|lnk/up/d/e/|lnk/up/d/up/|lnk/up/e/f/|lnk/up/lnk/e/|lnk/up/lnk/up/" },
    .{ "d/*/*/*", "d/up/a.b/x|d/up/a/b2|d/up/a/b3|d/up/a/x|d/up/a/x1|d/up/d/e/|d/up/d/f..|d/up/d/f.c|d/up/d/g.h|d/up/d/h.c1|d/up/d/h.cc|d/up/d/up/|d/up/e/f/|d/up/lnk/e/|d/up/lnk/f..|d/up/lnk/f.c|d/up/lnk/g.h|d/up/lnk/h.c1|d/up/lnk/h.cc|d/up/lnk/up/|d/up/sp ace/q r" },
    .{ "d/e*/*", "d/e/z|d/e/z2|d/e/z9" },
    .{ "d/e/z[0-9]", "d/e/z2|d/e/z9" },
    .{ "d/e/z[!0-9]", "" },
    .{ "d/e/z[1-3]", "d/e/z2" },
    .{ "d/e/z[2-3]", "d/e/z2" },
    .{ "d/[e]*", "d/e/" },
    .{ "d/[!e]*", "d/f..|d/f.c|d/g.h|d/h.c1|d/h.cc|d/up/" },
    .{ "d/[e-g]*", "d/e/|d/f..|d/f.c|d/g.h" },
    .{ "d/[!e-g]*", "d/h.c1|d/h.cc|d/up/" },
    .{ "d/h*", "d/h.c1|d/h.cc" },
    .{ "d/h.*", "d/h.c1|d/h.cc" },
    .{ "d/h.c?", "d/h.c1|d/h.cc" },
    .{ "d/h.?", "" },
    .{ "d/h.??", "d/h.c1|d/h.cc" },
    .{ "d/*.c*", "d/f.c|d/h.c1|d/h.cc" },
    .{ "d/*.cc", "d/h.cc" },
    .{ "d/*c*c", "d/h.cc" },
    .{ "d/*..", "d/f.." },
    .{ "d/*.*.*", "d/f.." },
    .{ "D/*", "" },
    .{ "d/E*", "" },
    .{ "a/[bx]*", "a/b2|a/b3|a/x|a/x1" },
    .{ "a/[xb]2", "a/b2" },
    .{ "a/[!b]*", "a/x|a/x1" },
    .{ "a/*[0-9]", "a/b2|a/b3|a/x1" },
    .{ "a/*[!0-9]", "a/x" },
    .{ "a/b[2-9]", "a/b2|a/b3" },
    .{ "a/b[!2-9]", "" },
    .{ ".hid/*", ".hid/x" },
    .{ ".hid/?", ".hid/x" },
    .{ ".hid/[!.]", ".hid/x" },
    .{ ".hid/[.]*", "" },
    .{ ".hid/.*", ".hid/.z" }, // bash; dash differs
    .{ ".hid*/", ".hid/" },
    .{ ".h*d/x", ".hid/x" },
    .{ ".hid/x*", ".hid/x" },
    .{ ".[h]id", ".hid/" },
    .{ ".[h]id/*", ".hid/x" },
    .{ ".?id/*", ".hid/x" },
};

test "second pass: the extended tree, plain, dotglob and markdirs" {
    var tmp = testing.tmpDir(.{ .iterate = true });
    defer tmp.cleanup();
    try makeTreeMore(tmp.dir);
    for (cases2) |c| try expectExpand(tmp.dir, c[0], .{}, c[1]);
    for (dotcases2) |c| try expectExpand(tmp.dir, c[0], .{ .period = false }, c[1]);
    for (markcases2) |c| try expectExpand(tmp.dir, c[0], .{ .mark_dirs = true }, c[1]);
    try testing.expect(cases2.len >= 80);
}

fn expectSplit(win: bool, pattern: []const u8, want: []const u8) !void {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const a = arena_state.allocator();
    const p = try split(a, pattern, win);
    // lead, then each part as text and the separators after it, joined with |
    var out: std.ArrayList(u8) = .empty;
    try out.appendSlice(a, p.lead);
    for (p.comps) |c| {
        try out.append(a, '|');
        try out.appendSlice(a, c.text);
        try out.append(a, '|');
        try out.appendSlice(a, c.sep);
    }
    try testing.expectEqualStrings(want, out.items);
}

// The Windows rules are tested here as the text they cut, on any host:
// the file system part of them runs on Windows only.
test "the pattern's parts on Windows and elsewhere" {
    try expectSplit(true, "a\\\\*\\\\c*.h", "|a|\\|*|\\|c*.h|");
    try expectSplit(true, "a/*\\\\c", "|a|/|*|\\|c|");
    try expectSplit(true, "C:\\\\x\\\\*", "|C:|\\|x|\\|*|");
    try expectSplit(true, "\\\\\\\\srv\\\\sh\\\\*", "\\\\|srv|\\|sh|\\|*|");
    try expectSplit(true, "\\\\a\\\\/b\\\\", "\\|a|\\/|b|\\");
    try expectSplit(true, "*\\\\", "|*|\\");
    try expectSplit(true, "", "");
    try expectSplit(true, "\\\\", "\\");
    // A backslash quotes there as elsewhere: the byte after it is text.
    try expectSplit(true, "a\\[b]", "|a\\[b]|");
    try expectSplit(true, "r\\-zig/*", "|r\\-zig|/|*|");
    try expectSplit(true, "a\\*\\\\c", "|a\\*|\\|c|");
    try expectSplit(true, "a\\/b", "|a|/|b|");
    // Elsewhere a backslash quotes, and before a slash it is dropped.
    try expectSplit(false, "a\\*\\c", "|a\\*\\c|");
    try expectSplit(false, "a\\/b", "|a|/|b|");
    try expectSplit(false, "a\\\\/b", "|a\\\\|/|b|");
    try expectSplit(false, "/a//b/", "/|a|//|b|/");
    try expectSplit(false, "//a", "//|a|");
    try expectSplit(false, "a\\", "|a\\|");
    try expectSplit(false, "", "");
}

test "edge patterns" {
    var tmp = testing.tmpDir(.{ .iterate = true });
    defer tmp.cleanup();
    try makeTree(tmp.dir);
    try expectExpand(tmp.dir, "", .{}, "");
    try expectExpand(tmp.dir, "ab", .{}, "ab");
    try expectExpand(tmp.dir, "nope", .{}, "");
    try expectExpand(tmp.dir, "nope/*", .{}, "");
    try expectExpand(tmp.dir, "ab/*", .{}, "");
    try expectExpand(tmp.dir, "ab/", .{}, "");
    try expectExpand(tmp.dir, "a/", .{}, "a/");
    try expectExpand(tmp.dir, "a//", .{}, "a//");
    try expectExpand(tmp.dir, ".", .{}, ".");
    try expectExpand(tmp.dir, "..", .{}, "..");
    try expectExpand(tmp.dir, "./", .{}, "./");
    try expectExpand(tmp.dir, "d/e/..", .{}, "d/e/..");
    try expectExpand(tmp.dir, "d/e/../*.c", .{}, "d/e/../f.c");
    try expectExpand(tmp.dir, "./*.c", .{}, "");
    try expectExpand(tmp.dir, "d/./f.*", .{}, "d/./f.c");
    try expectExpand(tmp.dir, "broken", .{}, "broken");
    try expectExpand(tmp.dir, "broken/", .{}, "");
    try expectExpand(tmp.dir, "sl/", .{}, "");
    try expectExpand(tmp.dir, "sl*", .{}, "sl");
    try expectExpand(tmp.dir, "lnk/e/z", .{}, "lnk/e/z");
    try expectExpand(tmp.dir, "lnk/e/z/", .{}, "");
    try expectExpand(tmp.dir, "d/up/d/*.c", .{}, "d/up/d/f.c");
    try expectExpand(tmp.dir, "d/up/*/x", .{}, "d/up/a.b/x|d/up/a/x");
    // A name with a bracket or an asterisk in it, and the patterns for them.
    try expectExpand(tmp.dir, "\\[br", .{}, "[br");
    try expectExpand(tmp.dir, "[[]br", .{}, "[br");
    try expectExpand(tmp.dir, "a\\*b", .{}, "a*b");
    try expectExpand(tmp.dir, "a\\*b*", .{}, "a*b");
    try expectExpand(tmp.dir, "a[*]b", .{}, "a*b");
    try expectExpand(tmp.dir, "a?b", .{}, "a*b|a.b");
    try expectExpand(tmp.dir, "[a]\\*b", .{}, "a*b");
    try expectExpand(tmp.dir, "sp ace/q*", .{}, "sp ace/q r");
    try expectExpand(tmp.dir, "sp*/q?r", .{}, "sp ace/q r");
    try expectExpand(tmp.dir, "sp\\ ace/*", .{}, "sp ace/q r");
    try expectExpand(tmp.dir, "-*", .{}, "-dash");
    // A backslash before a slash does not quote it.
    {
        try expectExpand(tmp.dir, "a\\/*", .{}, "a/b2|a/x");
        try expectExpand(tmp.dir, "\\a/*", .{}, "a/b2|a/x");
        try expectExpand(tmp.dir, "*\\/", .{}, "a.b/|a/|d/|lnk/|sp ace/");
    }
}

test "many files, sorted by bytes" {
    // Names that differ only in case, and a name that is not in Unicode's
    // normal form, cannot all be made on the macOS and Windows file systems.
    if (builtin.os.tag == .windows or builtin.os.tag == .macos) return error.SkipZigTest;
    var tmp = testing.tmpDir(.{ .iterate = true });
    defer tmp.cleanup();
    const names = [_][]const u8{ "b", "a", "B", "A", "a1", "a10", "a2", "_", "-", "z", "Z", "\xc3\xa9", "e", "E", "a.b", "a_b", "a-b", "a b" };
    for (names) |n| try tmp.dir.writeFile(testing.io, .{ .sub_path = n, .data = "" });
    try expectExpand(tmp.dir, "*", .{}, "-|A|B|E|Z|_|a|a b|a-b|a.b|a1|a10|a2|a_b|b|e|z|\xc3\xa9");
}

test "a directory of two thousand files, and a pattern that backtracks" {
    var tmp = testing.tmpDir(.{ .iterate = true });
    defer tmp.cleanup();
    var buf: [32]u8 = undefined;
    var n: usize = 0;
    while (n < 2000) : (n += 1) {
        const name = try std.fmt.bufPrint(&buf, "f{d:0>4}.txt", .{n});
        try tmp.dir.writeFile(testing.io, .{ .sub_path = name, .data = "" });
    }
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const a = arena_state.allocator();
    const all = try expand(a, testing.io, tmp.dir, "*", .{});
    try testing.expectEqual(@as(usize, 2000), all.len);
    try testing.expectEqualStrings("f0000.txt", all[0]);
    try testing.expectEqualStrings("f1999.txt", all[1999]);
    for (all[1..], 0..) |name, i| try testing.expect(std.mem.lessThan(u8, all[i], name));
    const some = try expand(a, testing.io, tmp.dir, "f1?9?.t*t", .{});
    try testing.expectEqual(@as(usize, 100), some.len);
    const none = try expand(a, testing.io, tmp.dir, "*0*0*0*0*0*0*0*0*0*0*x", .{});
    try testing.expectEqual(@as(usize, 0), none.len);
    const one = try expand(a, testing.io, tmp.dir, "f[0-1]0[0-9]9.txt", .{});
    try testing.expectEqual(@as(usize, 20), one.len);
}

test "Windows: how many expectations of the shells' results were not run or were cut" {
    if (!on_win) return error.SkipZigTest;
    std.debug.print("glob: {d} expectations left out on Windows (backslash patterns, links, names it cannot have)\n", .{win_skipped});
}
