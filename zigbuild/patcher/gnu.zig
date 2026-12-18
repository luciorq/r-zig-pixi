//! GNU patch 2.8's rules for a unified diff, for rzig's `patch` applet
//! (zigbuild/tools/rzig/patch_applet.zig, wave 18 G7): how a patch file
//! is read (names, `-p`, CR LF, `\ No newline at end of file`, hunk
//! counts), where a hunk applies (locate_hunk: an offset, then fuzz),
//! how it is applied (apply_hunk, copy_till), what a reject file holds
//! (abort_hunk_unified) and the text of each message. Each function names
//! the GNU function it follows (src/patch.c, src/pch.c, src/util.c of
//! patch 2.8). No file system here: the applet asks for files and writes
//! them.
//!
//! R's own series (`zig build fetch`) and the tarball patches of the
//! build (zigbuild/busybox, zigbuild/make) do not come here: they use
//! patch.zig's strict apply, which has no offset or fuzz to turn on.
//!
//! Only unified diffs: a context, normal or ed diff is reported as such
//! (`Error.Unsupported`), as are git renames, copies and binary diffs.
const std = @import("std");
const mem = std.mem;
const Allocator = mem.Allocator;

pub const old = 0;
pub const new = 1;
pub const index = 2;

/// A hunk line: ' ', '-' or '+', and its text with its line end as in the
/// patch (none for a line marked `\ No newline at end of file`).
pub const Line = struct { kind: u8, text: []const u8 };

pub const Hunk = struct {
    /// p_first and p_newfirst: the header's start lines, one more when
    /// the count is 0 (an append)
    first: usize,
    new_first: usize,
    /// the pattern (' ' and '-') and the replacement (' ' and '+')
    old: []const Line,
    new: []const Line,
    /// the header's text after `@@`, with its leading space, or ""
    function: []const u8,
    prefix_context: usize,
    suffix_context: usize,

    /// pch_swap: the hunk as it would read with old and new swapped (-R).
    pub fn swapped(h: Hunk, arena: Allocator) Allocator.Error!Hunk {
        return .{
            .first = h.new_first,
            .new_first = h.first,
            .old = try flip(arena, h.new),
            .new = try flip(arena, h.old),
            .function = h.function,
            .prefix_context = h.prefix_context,
            .suffix_context = h.suffix_context,
        };
    }

    fn flip(arena: Allocator, lines: []const Line) Allocator.Error![]const Line {
        const out = try arena.alloc(Line, lines.len);
        for (lines, out) |l, *o| o.* = .{ .kind = switch (l.kind) {
            '-' => '+',
            '+' => '-',
            else => l.kind,
        }, .text = l.text };
        return out;
    }
};

/// One file's part of a patch.
pub const Section = struct {
    /// old, new and Index: names after -p (null: /dev/null, none, or too
    /// few components to strip)
    names: [3]?[]const u8 = .{ null, null, null },
    /// the header's text after each name (its timestamp), for a reject
    times: [2][]const u8 = .{ "", "" },
    /// pch_says_nonexistent: 1 empty, 2 does not exist
    nonexistent: [2]u2 = .{ 0, 0 },
    /// git's file modes (0: none)
    modes: [2]u32 = .{ 0, 0 },
    git: bool = false,
    /// the patch's line ends are CR LF and are read without the CR
    strip_cr: bool = false,
    /// the columns of blanks before the first hunk header (p_indent):
    /// every hunk line loses as many
    indent: usize = 0,
    /// the line of the first hunk's header (p_sline), and the text from
    /// the end of the section before up to it, for "can't find file"
    start_line: usize = 0,
    leading: []const u8 = "",
    hunks: []const Hunk = &.{},
    /// the patch broke inside this section's hunks: after the hunks
    /// read, stop with this message (exit status 2), as GNU does
    fatal: ?[]const u8 = null,
};

pub const Parsed = struct {
    sections: []const Section,
    /// the patch broke between sections (or holds no diff at all)
    fatal: ?[]const u8 = null,
    /// messages printed while reading ("patch unexpectedly ends in
    /// middle of line"), before the first section's
    notes: []const u8 = "",
};

pub const Error = error{ Unsupported, OutOfMemory };

pub const ReadOptions = struct {
    /// -p: components to strip; null strips all but the last (no -p)
    strip: ?usize = null,
    /// --binary: keep the CR of CR LF line ends
    binary: bool = false,
    /// a file was named on the command line: no header is needed
    explicit_file: bool = false,
};

/// The patch's sections (there_is_another_patch, intuit_diff_type,
/// another_hunk). A broken patch gives the sections before it, and the
/// message in `fatal` (of the section it broke in, or of the result).
/// Error.Unsupported: a diff of another format (the message in `why`).
pub fn parse(arena: Allocator, text: []const u8, opts: ReadOptions, why: *[]const u8) Error!Parsed {
    var r: Reader = .{ .text = text, .arena = arena };
    var sections: std.ArrayList(Section) = .empty;
    var base: usize = 0;
    var base_line: usize = 0;
    var need_header = !opts.explicit_file;
    while (true) {
        if (base != 0 and base >= text.len) break;
        r.seek(base, base_line);
        var sec = (try intuit(&r, opts, need_header, why)) orelse {
            if (base == 0 and text.len != 0) return .{ .sections = sections.items, .fatal = "Only garbage was found in the patch input.", .notes = r.notes.items };
            break;
        };
        sec.leading = text[base..r.start];
        if (opts.binary) sec.strip_cr = false;
        // the hunks, from the first header on
        r.seek(r.start, sec.start_line - 1);
        var hunks: std.ArrayList(Hunk) = .empty;
        while (true) {
            const at = r.pos;
            const at_line = r.line;
            const h = hunk(&r, &sec) catch |err| switch (err) {
                error.Malformed => {
                    sec.hunks = hunks.items;
                    sec.fatal = r.fatal;
                    try sections.append(arena, sec);
                    return .{ .sections = sections.items, .notes = r.notes.items };
                },
                else => |e| return e,
            };
            if (h) |x| try hunks.append(arena, x) else {
                base = at;
                base_line = at_line;
                break;
            }
        }
        sec.hunks = hunks.items;
        try sections.append(arena, sec);
        need_header = !opts.explicit_file;
        if (base == 0) break;
    }
    return .{ .sections = sections.items, .notes = r.notes.items };
}

const Reader = struct {
    text: []const u8,
    arena: Allocator,
    pos: usize = 0,
    /// the number of the last line read (p_input_line)
    line: usize = 0,
    /// where intuit found the section (p_start), its first hunk header
    start: usize = 0,
    notes: std.ArrayList(u8) = .empty,
    fatal: []const u8 = "",
    buf: std.ArrayList(u8) = .empty,

    fn seek(r: *Reader, pos: usize, line: usize) void {
        r.pos = pos;
        r.line = line;
    }

    /// pget_line: a line with its '\n', or null at the end. `indent`
    /// columns of blanks and X go first, then `nesting` times "- "; a
    /// trailing CR goes when `strip_cr`; a line starting with '#' is
    /// skipped (a comment). A last line with no '\n' is not a line.
    fn get(r: *Reader, indent: usize, nesting: usize, strip_cr: bool) Allocator.Error!?[]const u8 {
        while (true) {
            if (r.pos >= r.text.len) return null;
            const end = mem.indexOfScalarPos(u8, r.text, r.pos, '\n') orelse {
                try r.notes.appendSlice(r.arena, "patch unexpectedly ends in middle of line\n");
                r.pos = r.text.len;
                return null;
            };
            var s = r.text[r.pos .. end + 1];
            r.pos = end + 1;
            r.line += 1;
            var col: usize = 0;
            var i: usize = 0;
            while (col < indent and i < s.len) : (i += 1) {
                switch (s[i]) {
                    ' ', 'X' => col += 1,
                    '\t' => col = (col + 8) & ~@as(usize, 7),
                    else => {},
                }
            }
            s = s[i..];
            var n = nesting;
            while (n > 0 and mem.startsWith(u8, s, "- ")) : (n -= 1) s = s[2..];
            if (s.len > 0 and s[0] == '#') continue;
            if (strip_cr and s.len >= 2 and s[s.len - 2] == '\r') {
                r.buf = .empty;
                try r.buf.appendSlice(r.arena, s[0 .. s.len - 2]);
                try r.buf.append(r.arena, '\n');
                return r.buf.items;
            }
            return s;
        }
    }

    /// incomplete_line: the next line starts with '\' (a "No newline at
    /// end of file" line): skip it and say so.
    fn incomplete(r: *Reader) bool {
        if (r.pos >= r.text.len or r.text[r.pos] != '\\') return false;
        const end = mem.indexOfScalarPos(u8, r.text, r.pos, '\n') orelse r.text.len - 1;
        r.pos = end + 1;
        r.line += 1;
        return true;
    }
};

fn isBlank(c: u8) bool {
    return c == ' ' or c == '\t';
}

fn isSpace(c: u8) bool {
    return c == ' ' or c == '\t' or c == '\n' or c == '\r' or c == 0x0b or c == 0x0c;
}

/// intuit_diff_type for unified diffs: the next section's names and
/// where its first hunk starts (r.start), or null when there is none.
fn intuit(r: *Reader, opts: ReadOptions, need_header_in: bool, why: *[]const u8) Error!?Section {
    var need_header = need_header_in;
    var sec: Section = .{};
    // epoch timestamps: 0 means "/dev/null" or the epoch (nonexistent)
    var epoch: [2]bool = .{ false, false };
    var extended = false;
    var stars_this_line = false;
    var this_is_a_command = false;
    var rename = false;
    var this_line: usize = r.pos;
    var strip_cr = false;
    while (true) {
        const last_line_was_command = this_is_a_command;
        const stars_last_line = stars_this_line;
        this_line = r.pos;
        const raw = (try r.get(0, 0, false)) orelse {
            if (extended) {
                r.start = this_line;
                sec.start_line = r.line + 1;
                sec.strip_cr = strip_cr;
                return sec;
            }
            return null;
        };
        const line_cr = raw.len >= 2 and raw[raw.len - 2] == '\r';
        var s = raw;
        var indent: usize = 0;
        while (s.len > 0 and (isBlank(s[0]) or s[0] == 'X')) : (s = s[1..]) {
            indent = if (s[0] == '\t') (indent + 8) & ~@as(usize, 7) else indent + 1;
        }
        // (kept from an earlier line when this one is no command, as GNU)
        if (s.len > 0 and std.ascii.isDigit(s[0])) {
            var t: usize = 1;
            while (t < s.len and (std.ascii.isDigit(s[t]) or s[t] == ',')) t += 1;
            if (t < s.len and (s[t] == 'd' or s[t] == 'c' or s[t] == 'a')) {
                t += 1;
                while (t < s.len and (std.ascii.isDigit(s[t]) or s[t] == ',')) t += 1;
                while (t < s.len and isBlank(s[t])) t += 1;
                if (t < s.len and s[t] == '\r') t += 1;
                this_is_a_command = t < s.len and s[t] == '\n';
            }
        }
        if (!stars_last_line and mem.startsWith(u8, s, "***") and s.len > 3 and isBlank(s[3])) {
            need_header = false;
        } else if (mem.startsWith(u8, s, "+++") and s.len > 3 and isBlank(s[3])) {
            // the new name, kept as old until the swap below
            fetchName(r.arena, s[4..], opts.strip, true, &sec.names[old], &sec.times[old], &epoch[old]) catch |e| return e;
            need_header = false;
            strip_cr = line_cr;
        } else if (mem.startsWith(u8, s, "Index:")) {
            var dummy_time: []const u8 = "";
            var dummy_epoch = false;
            try fetchName(r.arena, s[6..], opts.strip, false, &sec.names[index], &dummy_time, &dummy_epoch);
            need_header = false;
            strip_cr = line_cr;
        } else if (mem.startsWith(u8, s, "diff --git ")) {
            if (extended) {
                r.start = this_line;
                sec.start_line = r.line;
                sec.strip_cr = strip_cr;
                return sec;
            }
            sec.names[old] = null;
            sec.names[new] = null;
            var rest: []const u8 = s[11..];
            const a = try parseName(r.arena, &rest, opts.strip);
            const b = if (a != null and rest.len > 0 and isSpace(rest[0])) try parseName(r.arena, &rest, opts.strip) else null;
            if (a != null and b != null and mem.trim(u8, rest, " \t\r\n\x0b\x0c").len == 0) {
                sec.names[old] = a;
                sec.names[new] = b;
            }
            sec.git = true;
            need_header = false;
        } else if (sec.git and mem.startsWith(u8, s, "index ")) {
            const u = skipHex(s, 6);
            if (u) |uu| if (uu + 1 < s.len and s[uu] == '.' and s[uu + 1] == '.') {
                if (skipHex(s, uu + 2)) |v| if (v >= s.len or isSpace(s[v])) {
                    sec.nonexistent[old] = shaNonexistent(s[6..uu]);
                    sec.nonexistent[new] = shaNonexistent(s[uu + 2 .. v]);
                    var w = v;
                    while (w < s.len and isSpace(s[w])) w += 1;
                    if (w < s.len) {
                        const m = fetchMode(s[w..]);
                        sec.modes = .{ m, m };
                    }
                    extended = true;
                };
            };
        } else if (sec.git and mem.startsWith(u8, s, "old mode ")) {
            sec.modes[old] = fetchMode(s[9..]);
            extended = true;
        } else if (sec.git and mem.startsWith(u8, s, "new mode ")) {
            sec.modes[new] = fetchMode(s[9..]);
            extended = true;
        } else if (sec.git and mem.startsWith(u8, s, "deleted file mode ")) {
            sec.modes[old] = fetchMode(s[18..]);
            sec.nonexistent[new] = 2;
            extended = true;
        } else if (sec.git and mem.startsWith(u8, s, "new file mode ")) {
            sec.modes[new] = fetchMode(s[14..]);
            sec.nonexistent[old] = 2;
            extended = true;
        } else if (sec.git and (mem.startsWith(u8, s, "rename from ") or mem.startsWith(u8, s, "rename to ") or
            mem.startsWith(u8, s, "copy from ") or mem.startsWith(u8, s, "copy to ")))
        {
            rename = true;
            extended = true;
        } else if (sec.git and mem.startsWith(u8, s, "GIT binary patch")) {
            why.* = try std.fmt.allocPrint(r.arena, "line {d}: a git binary diff", .{r.line});
            return error.Unsupported;
        } else {
            var t = s;
            while (mem.startsWith(u8, t, "- ")) t = t[2..];
            if (mem.startsWith(u8, t, "---") and t.len > 3 and isBlank(t[3])) {
                var e = false;
                try fetchName(r.arena, t[4..], opts.strip, true, &sec.names[new], &sec.times[new], &e);
                if (e) epoch[new] = true;
                need_header = false;
                strip_cr = line_cr;
            }
        }
        if (need_header) continue;
        if (mem.startsWith(u8, s, "@@ -")) {
            if (rename) {
                why.* = try std.fmt.allocPrint(r.arena, "line {d}: a git rename or copy", .{r.line});
                return error.Unsupported;
            }
            // the names, times and stamps were read backwards: swap them
            mem.swap(?[]const u8, &sec.names[old], &sec.names[new]);
            mem.swap([]const u8, &sec.times[old], &sec.times[new]);
            mem.swap(bool, &epoch[old], &epoch[new]);
            var h = s[4..];
            if (h.len > 1 and h[0] == '0' and !std.ascii.isDigit(h[1])) sec.nonexistent[old] = if (epoch[old]) 2 else 1;
            while (h.len > 0 and h[0] != ' ' and h[0] != '\n') h = h[1..];
            while (h.len > 0 and h[0] == ' ') h = h[1..];
            if (h.len > 2 and h[0] == '+' and h[1] == '0' and !std.ascii.isDigit(h[2])) sec.nonexistent[new] = if (epoch[new]) 2 else 1;
            r.start = this_line;
            sec.start_line = r.line;
            sec.strip_cr = strip_cr;
            sec.indent = indent;
            return sec;
        }
        stars_this_line = mem.startsWith(u8, s, "********");
        if (stars_last_line and mem.startsWith(u8, s, "***") and s.len > 3 and isBlank(s[3])) {
            why.* = try std.fmt.allocPrint(r.arena, "line {d}: a context diff", .{r.line - 1});
            return error.Unsupported;
        }
        if (last_line_was_command and (mem.startsWith(u8, s, "< ") or mem.startsWith(u8, s, "> "))) {
            why.* = try std.fmt.allocPrint(r.arena, "line {d}: a normal diff", .{r.line - 1});
            return error.Unsupported;
        }
    }
}

fn skipHex(s: []const u8, from: usize) ?usize {
    var i = from;
    while (i < s.len and (std.ascii.isDigit(s[i]) or (s[i] >= 'a' and s[i] <= 'f'))) i += 1;
    return if (i == from) null else i;
}

/// sha1_says_nonexistent: all zeros 2, the empty blob 1, else 0
fn shaNonexistent(sha: []const u8) u2 {
    for (sha) |c| {
        if (c != '0') break;
    } else return 2;
    const empty = "e69de29bb2d1d6434b8b29ae775ad8c2e48c5391";
    return if (sha.len <= empty.len and mem.eql(u8, sha, empty[0..sha.len])) 1 else 0;
}

/// fetchmode: six octal digits, a regular file or a link, else 0
fn fetchMode(str: []const u8) u32 {
    var s = str;
    while (s.len > 0 and isSpace(s[0])) s = s[1..];
    if (s.len < 7) return 0;
    var mode: u32 = 0;
    for (s[0..6]) |c| {
        if (c < '0' or c > '7') return 0;
        mode = (mode << 3) + (c - '0');
    }
    var rest = s[6..];
    if (rest.len > 0 and rest[0] == '\r') rest = rest[1..];
    if (rest.len == 0 or rest[0] != '\n') return 0;
    return switch (mode >> 9) {
        0o100, 0o120 => mode,
        else => 0,
    };
}

/// fetchname: the name after `--- `, `+++ ` or `Index:` (stripped by
/// -p), and with `stamped` the text after it (its timestamp). A name
/// may hold spaces when a tab separates it from the date. /dev/null is
/// no name, and the epoch.
fn fetchName(arena: Allocator, at_in: []const u8, strip: ?usize, stamped: bool, name: *?[]const u8, time: *[]const u8, epoch: *bool) Allocator.Error!void {
    var at = at_in;
    if (stamped) epoch.* = false;
    while (at.len > 0 and isSpace(at[0])) at = at[1..];
    var raw: []const u8 = undefined;
    var t: usize = 0;
    if (at.len > 0 and at[0] == '"') {
        var rest = at;
        raw = (try cString(arena, &rest)) orelse return;
        t = at.len - rest.len;
    } else {
        while (t < at.len) : (t += 1) {
            if (isSpace(at[t])) {
                var u = t;
                while (at[u] != '\t' and u + 1 < at.len and isSpace(at[u + 1])) u += 1;
                if (at[u] != '\t' and mem.indexOfScalar(u8, at[u + 1 ..], if (stamped) '\t' else '\n') != null) continue;
                break;
            }
        }
        raw = at[0..t];
    }
    if (mem.eql(u8, raw, "/dev/null")) {
        name.* = null;
        epoch.* = true;
        return;
    }
    const stripped = stripLeading(raw, strip) orelse return;
    var tail = at[t..];
    if (mem.endsWith(u8, tail, "\n")) tail = tail[0 .. tail.len - 1];
    if (mem.endsWith(u8, tail, "\r")) tail = tail[0 .. tail.len - 1];
    if (t < at.len and at[t] != '\n') {
        if (!stamped) return;
        // only whether the stamp is the epoch matters (a file that does
        // not exist): diff writes 1970-01-01 (or 1969-12-31 west of UTC)
        const d = mem.trimStart(u8, tail, " \t");
        epoch.* = mem.startsWith(u8, d, "1970-01-01") or mem.startsWith(u8, d, "1969-12-31");
    }
    name.* = try arena.dupe(u8, stripped);
    time.* = tail;
}

/// parse_name: one word (or a quoted name) of `diff --git a/x b/x`.
fn parseName(arena: Allocator, s: *[]const u8, strip: ?usize) Allocator.Error!?[]const u8 {
    while (s.len > 0 and isSpace(s.*[0])) s.* = s.*[1..];
    var raw: []const u8 = undefined;
    if (s.len > 0 and s.*[0] == '"') {
        raw = (try cString(arena, s)) orelse return null;
    } else {
        var t: usize = 0;
        while (t < s.len and !isSpace(s.*[t])) t += 1;
        raw = s.*[0..t];
        s.* = s.*[t..];
    }
    const n = stripLeading(raw, strip) orelse return null;
    return try arena.dupe(u8, n);
}

/// parse_c_string: a name in double quotes with C escapes; `s` moves past it.
fn cString(arena: Allocator, s: *[]const u8) Allocator.Error!?[]const u8 {
    var out: std.ArrayList(u8) = .empty;
    var i: usize = 1;
    while (i < s.len) : (i += 1) {
        const c = s.*[i];
        if (c == '"') {
            s.* = s.*[i + 1 ..];
            return out.items;
        }
        if (c == '\n') return null;
        if (c != '\\') {
            try out.append(arena, c);
            continue;
        }
        i += 1;
        if (i >= s.len) return null;
        const e = s.*[i];
        switch (e) {
            'a' => try out.append(arena, 7),
            'b' => try out.append(arena, 8),
            'f' => try out.append(arena, 12),
            'n' => try out.append(arena, '\n'),
            'r' => try out.append(arena, '\r'),
            't' => try out.append(arena, '\t'),
            'v' => try out.append(arena, 11),
            '\\', '"' => try out.append(arena, e),
            '0'...'7' => {
                var v: u32 = e - '0';
                var k: usize = 0;
                while (k < 2 and i + 1 < s.len and s.*[i + 1] >= '0' and s.*[i + 1] <= '7') : (k += 1) {
                    i += 1;
                    v = v * 8 + (s.*[i] - '0');
                }
                if (v > 255) return null;
                try out.append(arena, @intCast(v));
            },
            else => return null,
        }
    }
    return null;
}

/// strip_leading_slashes: `name` without its first `strip` components
/// (null: all but the last); null when it has too few.
pub fn stripLeading(name: []const u8, strip: ?usize) ?[]const u8 {
    var s: isize = if (strip) |p| @intCast(p) else -1;
    var n: usize = 0;
    var p: usize = 0;
    while (p < name.len) : (p += 1) {
        if (name[p] == '/') {
            while (p + 1 < name.len and name[p + 1] == '/') p += 1;
            if (strip == null) {
                n = p + 1;
            } else {
                s -= 1;
                if (s >= 0) n = p + 1;
            }
        }
    }
    if ((strip == null or s <= 0) and n < name.len) return name[n..];
    return null;
}

/// another_hunk for a unified diff: the next hunk, or null when the next
/// line is not a hunk header (r is left before it).
fn hunk(r: *Reader, sec: *const Section) (Allocator.Error || error{Malformed})!?Hunk {
    const indent = sec.indent;
    const line = (try r.get(indent, 0, sec.strip_cr)) orelse return null;
    if (line.len <= 4 or !mem.startsWith(u8, line, "@@ -")) return null;
    var s = line[4..];
    const first_raw = try lineNumber(r, &s, line);
    var ptrn: usize = 1;
    if (s.len > 0 and s[0] == ',') {
        s = s[1..];
        ptrn = try lineNumber(r, &s, line);
    }
    if (s.len > 0 and s[0] == ' ') s = s[1..];
    if (s.len == 0 or s[0] != '+') return malformed(r, line);
    s = s[1..];
    const newfirst_raw = try lineNumber(r, &s, line);
    var repl: usize = 1;
    if (s.len > 0 and s[0] == ',') {
        s = s[1..];
        repl = try lineNumber(r, &s, line);
    }
    if (s.len > 0 and s[0] == ' ') s = s[1..];
    if (s.len == 0 or s[0] != '@') return malformed(r, line);
    s = s[1..];
    var function: []const u8 = "";
    if (s.len > 0 and s[0] == '@') {
        s = s[1..];
        if (s.len > 0 and s[0] == ' ') function = try r.arena.dupe(u8, mem.trimEnd(u8, s, "\n"));
    }
    var h: Hunk = .{
        .first = if (ptrn == 0) first_raw + 1 else first_raw,
        .new_first = if (repl == 0) newfirst_raw + 1 else newfirst_raw,
        .old = &.{},
        .new = &.{},
        .function = function,
        .prefix_context = 0,
        .suffix_context = 0,
    };
    var olds: std.ArrayList(Line) = .empty;
    var news: std.ArrayList(Line) = .empty;
    var prefix: ?usize = null;
    var context: usize = 0;
    while (olds.items.len < ptrn or news.items.len < repl) {
        var got = try r.get(indent, 0, sec.strip_cr);
        if (got == null) {
            // p_max - filldst < 3: "assume blank lines got chopped"
            if (@as(isize, @intCast(repl)) - 1 - @as(isize, @intCast(news.items.len)) < 3) {
                got = " \n";
            } else {
                r.fatal = "unexpected end of file in patch";
                return error.Malformed;
            }
        }
        const l = got.?;
        var ch: u8 = undefined;
        var body: []const u8 = undefined;
        if (l[0] == '\t' or l[0] == '\n') {
            ch = ' ';
            body = l;
        } else {
            ch = l[0];
            body = l[1..];
        }
        body = try r.arena.dupe(u8, body);
        var chars = body.len;
        switch (ch) {
            '-' => {
                if (olds.items.len >= ptrn) return malformed(r, l);
                if (olds.items.len + 1 == ptrn and r.incomplete()) chars -|= 1;
                try olds.append(r.arena, .{ .kind = '-', .text = body[0..chars] });
            },
            ' ', '=', '+' => {
                if (ch != '+') {
                    ch = ' ';
                    if (olds.items.len >= ptrn) return malformed(r, l);
                    context += 1;
                    if (olds.items.len + 1 == ptrn and r.incomplete()) chars -|= 1;
                    try olds.append(r.arena, .{ .kind = ' ', .text = body[0..chars] });
                }
                if (news.items.len >= repl) return malformed(r, l);
                if (news.items.len + 1 == repl and r.incomplete()) chars -|= 1;
                try news.append(r.arena, .{ .kind = ch, .text = body[0..chars] });
            },
            else => return malformed(r, l),
        }
        if (ch != ' ') {
            if (prefix == null) prefix = context;
            context = 0;
        }
    }
    h.prefix_context = prefix orelse return malformed(r, line);
    h.suffix_context = context;
    h.old = olds.items;
    h.new = news.items;
    return h;
}

fn malformed(r: *Reader, line: []const u8) error{ Malformed, OutOfMemory } {
    r.fatal = std.fmt.allocPrint(r.arena, "malformed patch at line {d}: {s}", .{ r.line, line }) catch return error.OutOfMemory;
    return error.Malformed;
}

/// scan_linenum
fn lineNumber(r: *Reader, s: *[]const u8, line: []const u8) error{ Malformed, OutOfMemory }!usize {
    while (s.len > 0 and isBlank(s.*[0])) s.* = s.*[1..];
    var i: usize = 0;
    var n: usize = 0;
    while (i < s.len and std.ascii.isDigit(s.*[i])) : (i += 1) {
        n = std.math.mul(usize, n, 10) catch return malformed(r, line);
        n = std.math.add(usize, n, s.*[i] - '0') catch return malformed(r, line);
    }
    if (i == 0) {
        r.fatal = std.fmt.allocPrint(r.arena, "missing line number at line {d}: {s}", .{ r.line, line }) catch return error.OutOfMemory;
        return error.Malformed;
    }
    s.* = s.*[i..];
    while (s.len > 0 and isBlank(s.*[0])) s.* = s.*[1..];
    return n;
}

/// The lines of a file, each with its '\n' (the last may have none).
pub fn splitLines(arena: Allocator, data: []const u8) Allocator.Error![]const []const u8 {
    var lines: std.ArrayList([]const u8) = .empty;
    var start: usize = 0;
    while (start < data.len) {
        const end = if (mem.indexOfScalarPos(u8, data, start, '\n')) |e| e + 1 else data.len;
        try lines.append(arena, data[start..end]);
        start = end;
    }
    return lines.items;
}

pub const Verbosity = enum { silent, normal, verbose };

pub const Options = struct {
    max_fuzz: usize = 2,
    force: bool = false,
    batch: bool = false,
    /// -N
    forward: bool = false,
    /// -R given
    reverse: bool = false,
    verbosity: Verbosity = .normal,
    /// -l
    ignore_whitespace: bool = false,
};

/// What applying one section to one file gives (the loop body of main).
pub const Applied = struct {
    output: std.ArrayList(u8) = .empty,
    /// nothing was written (outstate.zero_output)
    zero_output: bool = true,
    hunks: usize = 0,
    failed: usize = 0,
    mismatch: bool = false,
    /// the reject text (unified, its headers once)
    rej: std.ArrayList(u8) = .empty,
};

/// The state apply keeps across a section (per file: GNU's globals).
pub const State = struct {
    reverse: bool,
    skip_rest: bool = false,
    input: []const []const u8,
    /// the input's size, for "creates a file that has content"
    input_size: usize,
    last_frozen: usize = 0,
    in_offset: isize = 0,
    out_offset: isize = 0,
    after_newline: bool = true,
};

/// Applies the section's hunks to `st.input` (main's hunk loop and
/// spew_output); messages go to `msgs`.
pub fn apply(arena: Allocator, msgs: *std.ArrayList(u8), sec: Section, st: *State, opts: Options, out: *Applied) Allocator.Error!void {
    var apply_anyway = false;
    for (sec.hunks, 1..) |orig_hunk, number| {
        var h = if (st.reverse) try orig_hunk.swapped(arena) else orig_hunk;
        const mymaxfuzz = @min(opts.max_fuzz, @max(h.prefix_context, h.suffix_context));
        out.hunks = number;
        var where: usize = 0;
        var fuzz: usize = 0;
        if (!st.skip_rest) {
            while (true) {
                var incr: usize = 1;
                where = locate(st, h, fuzz, opts);
                if (where == 0 or fuzz != 0 or st.in_offset != 0) out.mismatch = true;
                if (number == 1 and where == 0 and !(opts.force or apply_anyway) and st.reverse == opts.reverse) {
                    // dwim for a reversed patch
                    const sw = try h.swapped(arena);
                    where = locate(st, sw, fuzz, opts);
                    if (where != 0 and try okToReverse(arena, msgs, st, opts, if (st.reverse) "Unreversed patch detected!" else "Reversed (or previously applied) patch detected!")) {
                        st.reverse = !st.reverse;
                        h = sw;
                    } else if (where != 0) {
                        apply_anyway = true;
                        incr = 0;
                        where = 0;
                    }
                }
                if (st.skip_rest or where != 0) break;
                fuzz += incr;
                if (fuzz > mymaxfuzz) break;
            }
        }
        const newwhere: isize = @as(isize, @intCast(if (where != 0) where else h.first)) + st.out_offset;
        const creates_over = where == 1 and sec.nonexistent[@intFromBool(st.reverse)] == 2 and st.input_size != 0;
        if (st.skip_rest or creates_over or where == 0 or !try applyHunk(arena, st, h, where, out, msgs)) {
            try rejectHunk(arena, &out.rej, sec, h, out.failed == 0, st);
            out.failed += 1;
            if (opts.verbosity == .verbose or (!st.skip_rest and opts.verbosity != .silent)) {
                const endings = !st.skip_rest and lineEndingsDiffer(st, h, newwhere);
                try printTo(arena, msgs, "Hunk #{d} {s} at {d}{s}.\n", .{ number, if (st.skip_rest) "ignored" else "FAILED", newwhere, if (endings) " (different line endings)" else "" });
            }
        } else if (opts.verbosity == .verbose or (opts.verbosity != .silent and (fuzz != 0 or st.in_offset != 0))) {
            try printTo(arena, msgs, "Hunk #{d} succeeded at {d}", .{ number, newwhere });
            if (fuzz != 0) try printTo(arena, msgs, " with fuzz {d}", .{fuzz});
            if (st.in_offset != 0) try printTo(arena, msgs, " (offset {d} line{s})", .{ st.in_offset, if (st.in_offset == 1) "" else "s" });
            try msgs.appendSlice(arena, ".\n");
        }
    }
    if (!st.skip_rest) {
        if (!try copyTill(arena, st, st.input.len, out, msgs)) {
            try msgs.appendSlice(arena, "Skipping patch.\n");
            st.skip_rest = true;
        }
    }
}

/// ok_to_reverse with no terminal (GNU's answer when stdout is not a
/// tty): -N skips, -f applies anyway, -t reverses, else "no" twice.
pub fn okToReverse(arena: Allocator, msgs: *std.ArrayList(u8), st: *State, opts: Options, what: []const u8) Allocator.Error!bool {
    if (opts.forward or !(opts.force and opts.verbosity == .silent)) try msgs.appendSlice(arena, what);
    if (opts.forward) {
        try msgs.appendSlice(arena, "  Skipping patch.\n");
        st.skip_rest = true;
        return false;
    }
    if (opts.force) {
        if (opts.verbosity != .silent) try msgs.appendSlice(arena, "  Applying it anyway.\n");
        return false;
    }
    if (opts.batch) {
        try msgs.appendSlice(arena, if (st.reverse) "  Ignoring -R.\n" else "  Assuming -R.\n");
        return true;
    }
    try msgs.appendSlice(arena, if (st.reverse) "  Ignore -R? [n] \n" else "  Assume -R? [n] \n");
    try msgs.appendSlice(arena, "Apply anyway? [n] \n");
    if (opts.verbosity != .silent) try msgs.appendSlice(arena, "Skipping patch.\n");
    st.skip_rest = true;
    return false;
}

/// locate_hunk: the input line (1-based) where `h` applies with `fuzz`,
/// or 0; moves st.in_offset when it applies elsewhere than its header.
fn locate(st: *State, h: Hunk, fuzz: usize, opts: Options) usize {
    const input_lines: isize = @intCast(st.input.len);
    const first_guess: isize = @as(isize, @intCast(h.first)) + st.in_offset;
    const pat_lines: isize = @intCast(h.old.len);
    const prefix_context: isize = @intCast(h.prefix_context);
    const suffix_context: isize = @intCast(h.suffix_context);
    const context = @max(prefix_context, suffix_context);
    var prefix_fuzz: isize = @as(isize, @intCast(fuzz)) + prefix_context - context;
    const suffix_fuzz: isize = @as(isize, @intCast(fuzz)) + suffix_context - context;
    const max_where = input_lines - (pat_lines - suffix_fuzz) + 1;
    const min_where: isize = @as(isize, @intCast(st.last_frozen)) + 1;
    const max_pos_offset = max_where - first_guess;
    var max_neg_offset = first_guess - min_where;
    const max_offset = @max(max_pos_offset, max_neg_offset);
    const last_frozen: isize = @intCast(st.last_frozen);

    if (pat_lines == 0) return @intCast(@max(first_guess, 0));
    if (first_guess <= max_neg_offset) max_neg_offset = first_guess - 1;

    if (prefix_fuzz < 0 and h.first <= 1) {
        // can only match the start of the file
        if (suffix_fuzz < 0) {
            // can only match the entire file
            if (pat_lines != input_lines or prefix_context < last_frozen) return 0;
        }
        const offset = 1 - first_guess;
        if (last_frozen <= prefix_context and offset <= max_pos_offset and match(st, h, first_guess, offset, 0, @max(suffix_fuzz, 0), opts)) {
            st.in_offset += offset;
            return @intCast(first_guess + offset);
        }
        return 0;
    } else if (prefix_fuzz < 0) prefix_fuzz = 0;

    if (suffix_fuzz < 0) {
        // can only match the end of the file
        const offset = first_guess - (input_lines - pat_lines + 1);
        if (offset <= max_neg_offset and match(st, h, first_guess, -offset, prefix_fuzz, 0, opts)) {
            st.in_offset -= offset;
            return @intCast(first_guess - offset);
        }
        return 0;
    }

    const min_offset: isize = if (max_pos_offset < 0) first_guess - max_where else if (max_neg_offset < 0) first_guess - min_where else 0;
    var offset = min_offset;
    while (offset <= max_offset) : (offset += 1) {
        if (offset <= max_pos_offset and match(st, h, first_guess, offset, prefix_fuzz, suffix_fuzz, opts)) {
            st.in_offset += offset;
            return @intCast(first_guess + offset);
        }
        if (offset <= max_neg_offset and match(st, h, first_guess, -offset, prefix_fuzz, suffix_fuzz, opts)) {
            st.in_offset -= offset;
            return @intCast(first_guess - offset);
        }
    }
    return 0;
}

/// patch_match
fn match(st: *const State, h: Hunk, base: isize, offset: isize, prefix_fuzz: isize, suffix_fuzz: isize, opts: Options) bool {
    const pat_lines: isize = @as(isize, @intCast(h.old.len)) - suffix_fuzz;
    var pline: isize = 1 + prefix_fuzz;
    while (pline <= pat_lines) : (pline += 1) {
        const at = pline - 1 + base + offset;
        const line: []const u8 = if (at >= 1 and at <= st.input.len) st.input[@intCast(at - 1)] else "";
        const pat = h.old[@intCast(pline - 1)].text;
        if (opts.ignore_whitespace) {
            if (!similar(line, pat)) return false;
        } else if (!mem.eql(u8, line, pat)) return false;
    }
    return true;
}

/// similar: equal but for runs of blanks (-l); a trailing '\n' on either
/// side does not count.
fn similar(a_in: []const u8, b_in: []const u8) bool {
    var a = if (mem.endsWith(u8, a_in, "\n")) a_in[0 .. a_in.len - 1] else a_in;
    var b = if (mem.endsWith(u8, b_in, "\n")) b_in[0 .. b_in.len - 1] else b_in;
    while (true) {
        if (b.len == 0 or isBlank(b[0])) {
            while (b.len > 0 and isBlank(b[0])) b = b[1..];
            if (a.len > 0) {
                if (!isBlank(a[0])) return false;
                while (a.len > 0 and isBlank(a[0])) a = a[1..];
            }
            if (a.len == 0 or b.len == 0) return a.len == b.len;
        } else if (a.len == 0 or a[0] != b[0]) {
            return false;
        } else {
            a = a[1..];
            b = b[1..];
        }
    }
}

/// check_line_endings
fn lineEndingsDiffer(st: *const State, h: Hunk, where_in: isize) bool {
    if (h.old.len == 0) return false;
    const p = h.old[0].text;
    if (p.len == 0) return false;
    const patch_crlf = mem.endsWith(u8, p, "\r\n");
    if (st.input.len == 0) return false;
    const where: usize = @intCast(std.math.clamp(where_in, 1, @as(isize, @intCast(st.input.len))));
    const line = st.input[where - 1];
    if (line.len == 0) return false;
    return patch_crlf != mem.endsWith(u8, line, "\r\n");
}

/// copy_till: the input's lines up to `last` (1-based) to the output.
fn copyTill(arena: Allocator, st: *State, last: usize, out: *Applied, msgs: *std.ArrayList(u8)) Allocator.Error!bool {
    if (st.last_frozen > last) {
        try msgs.appendSlice(arena, "misordered hunks! output would be garbled\n");
        return false;
    }
    while (st.last_frozen < last) {
        st.last_frozen += 1;
        const line = st.input[st.last_frozen - 1];
        if (line.len > 0) {
            if (!st.after_newline) try out.output.append(arena, '\n');
            try out.output.appendSlice(arena, line);
            st.after_newline = line[line.len - 1] == '\n';
            out.zero_output = false;
        }
    }
    return true;
}

fn writeLine(arena: Allocator, st: *State, out: *Applied, text: []const u8) Allocator.Error!void {
    try out.output.appendSlice(arena, text);
    st.after_newline = text.len > 0 and text[text.len - 1] == '\n';
    out.zero_output = false;
}

/// apply_hunk at input line `where` (1-based)
fn applyHunk(arena: Allocator, st: *State, h: Hunk, where_in: usize, out: *Applied, msgs: *std.ArrayList(u8)) Allocator.Error!bool {
    const where = where_in - 1;
    var o: usize = 0;
    var n: usize = 0;
    while (o < h.old.len) {
        if (h.old[o].kind == '-') {
            if (!try copyTill(arena, st, where + o, out, msgs)) return false;
            st.last_frozen += 1;
            o += 1;
        } else if (n >= h.new.len) {
            break;
        } else if (h.new[n].kind == '+') {
            if (!try copyTill(arena, st, where + o, out, msgs)) return false;
            try writeLine(arena, st, out, h.new[n].text);
            n += 1;
        } else {
            o += 1;
            n += 1;
        }
    }
    if (n < h.new.len and h.new[n].kind == '+') {
        if (!try copyTill(arena, st, where + o, out, msgs)) return false;
        while (n < h.new.len and h.new[n].kind == '+') : (n += 1) {
            if (!st.after_newline) try out.output.append(arena, '\n');
            try writeLine(arena, st, out, h.new[n].text);
        }
    }
    st.out_offset += @as(isize, @intCast(h.new.len)) - @as(isize, @intCast(h.old.len));
    return true;
}

/// abort_hunk_unified: the hunk in the reject text, with the file's
/// header lines before the first.
fn rejectHunk(arena: Allocator, rej: *std.ArrayList(u8), sec: Section, h: Hunk, header: bool, st: *const State) Allocator.Error!void {
    if (header) {
        const r = @intFromBool(st.reverse);
        if (sec.names[index]) |ix| try printTo(arena, rej, "Index: {s}\n", .{ix});
        try printTo(arena, rej, "--- {s}{s}\n", .{ sec.names[r] orelse "/dev/null", sec.times[r] });
        try printTo(arena, rej, "+++ {s}{s}\n", .{ sec.names[1 - r] orelse "/dev/null", sec.times[1 - r] });
    }
    try rej.appendSlice(arena, "@@ -");
    try range(arena, rej, @as(isize, @intCast(h.first)) + st.out_offset, h.old.len);
    try rej.appendSlice(arena, " +");
    try range(arena, rej, @as(isize, @intCast(h.new_first)) + st.out_offset, h.new.len);
    try printTo(arena, rej, " @@{s}\n", .{h.function});
    var o: usize = 0;
    var n: usize = 0;
    while (true) {
        while (o < h.old.len and h.old[o].kind == '-') : (o += 1) {
            try rej.append(arena, '-');
            try rej.appendSlice(arena, h.old[o].text);
        }
        while (n < h.new.len and h.new[n].kind == '+') : (n += 1) {
            try rej.append(arena, '+');
            try rej.appendSlice(arena, h.new[n].text);
        }
        if (o >= h.old.len) break;
        try rej.append(arena, ' ');
        try rej.appendSlice(arena, h.old[o].text);
        o += 1;
        n += 1;
    }
}

/// print_unidiff_range
fn range(arena: Allocator, out: *std.ArrayList(u8), start: isize, count: usize) Allocator.Error!void {
    switch (count) {
        0 => try printTo(arena, out, "{d},0", .{start - 1}),
        1 => try printTo(arena, out, "{d}", .{start}),
        else => try printTo(arena, out, "{d},{d}", .{ start, count }),
    }
}

pub fn printTo(arena: Allocator, out: *std.ArrayList(u8), comptime fmt: []const u8, args: anytype) Allocator.Error!void {
    try out.appendSlice(arena, try std.fmt.allocPrint(arena, fmt, args));
}

/// prefix_components: the slashes in `name` (runs as one).
pub fn components(name: []const u8) usize {
    var count: usize = 0;
    var i: usize = 1;
    while (i < name.len) : (i += 1) {
        if (name[i] == '/' and name[i - 1] != '/') count += 1;
    }
    return count;
}

/// best_name: of the names not ignored, the one with the fewest
/// components, then the shortest base name, then the shortest; the
/// first such. null when every name is ignored.
pub fn bestName(names: [3]?[]const u8, ignore: [3]bool) ?usize {
    var comps: [3]usize = undefined;
    var base: [3]usize = undefined;
    var len: [3]usize = undefined;
    var comps_min: usize = std.math.maxInt(usize);
    var base_min: usize = std.math.maxInt(usize);
    var len_min: usize = std.math.maxInt(usize);
    for (0..3) |i| {
        const n = names[i] orelse continue;
        if (ignore[i]) continue;
        comps[i] = components(n);
        if (comps_min < comps[i]) continue;
        comps_min = comps[i];
        base[i] = std.fs.path.basenamePosix(n).len;
        if (base_min < base[i]) continue;
        base_min = base[i];
        len[i] = n.len;
        if (len_min < len[i]) continue;
        len_min = len[i];
    }
    for (0..3) |i| {
        const n = names[i] orelse continue;
        _ = n;
        if (ignore[i]) continue;
        if (comps[i] == comps_min and base[i] == base_min and len[i] == len_min) return i;
    }
    return null;
}

const testing = std.testing;
const strict = @import("patch.zig");

fn testParse(arena: Allocator, text: []const u8, opts: ReadOptions) !Parsed {
    var why: []const u8 = "";
    return parse(arena, text, opts, &why);
}

fn testApply(arena: Allocator, text: []const u8, input: []const u8, opts: Options) !struct { out: []const u8, msgs: []const u8, rej: []const u8, failed: usize } {
    const p = try testParse(arena, text, .{ .strip = 1 });
    var msgs: std.ArrayList(u8) = .empty;
    var st: State = .{ .reverse = opts.reverse, .input = try splitLines(arena, input), .input_size = input.len };
    var out: Applied = .{};
    try apply(arena, &msgs, p.sections[0], &st, opts, &out);
    return .{ .out = out.output.items, .msgs = msgs.items, .rej = out.rej.items, .failed = out.failed };
}

test "a hunk applies at an offset, the nearest first; the message says so" {
    var a = std.heap.ArenaAllocator.init(testing.allocator);
    defer a.deinit();
    const p =
        \\--- a/f
        \\+++ b/f
        \\@@ -4,3 +4,3 @@
        \\ a
        \\-b
        \\+B
        \\ c
        \\
    ;
    const r = try testApply(a.allocator(), p, "x\na\nb\nc\nx\nx\nx\na\nb\nc\n", .{});
    try testing.expectEqualStrings("x\na\nB\nc\nx\nx\nx\na\nb\nc\n", r.out);
    try testing.expectEqualStrings("Hunk #1 succeeded at 2 (offset -2 lines).\n", r.msgs);
}

test "fuzz drops context lines; -F0 keeps them; a failed hunk goes to the reject text" {
    var a = std.heap.ArenaAllocator.init(testing.allocator);
    defer a.deinit();
    const p =
        \\--- a/f
        \\+++ b/f
        \\@@ -1,5 +1,5 @@
        \\ one
        \\ two
        \\-three
        \\+THREE
        \\ four
        \\ five
        \\
    ;
    const in = "ONE\ntwo\nthree\nfour\nfive\n";
    const r = try testApply(a.allocator(), p, in, .{});
    try testing.expectEqualStrings("ONE\ntwo\nTHREE\nfour\nfive\n", r.out);
    try testing.expectEqualStrings("Hunk #1 succeeded at 1 with fuzz 1.\n", r.msgs);
    const r0 = try testApply(a.allocator(), p, in, .{ .max_fuzz = 0 });
    try testing.expectEqual(@as(usize, 1), r0.failed);
    try testing.expectEqualStrings(in, r0.out);
    try testing.expectEqualStrings("--- f\n+++ f\n@@ -1,5 +1,5 @@\n one\n two\n-three\n+THREE\n four\n five\n", r0.rej);
}

test "what R's series refuses (fetch.zig's strict test) applies here: fuzz 1, offset -1" {
    var a = std.heap.ArenaAllocator.init(testing.allocator);
    defer a.deinit();
    const ar = a.allocator();
    // the same hunks as zigbuild/tools/fetch.zig's test_fuzz and test_offset
    const fuzz = "--- a/a.txt\n+++ b/a.txt\n@@ -1,3 +1,3 @@\n ONE\n-two\n+TWO\n three\n";
    const offset = "--- a/a.txt\n+++ b/a.txt\n@@ -3,1 +3,1 @@\n-two\n+TWO\n";
    try testing.expectError(error.HunkFailed, strict.apply(ar, "one\ntwo\nthree\n", (try strict.parse(ar, fuzz))[0]));
    const f = try testApply(ar, fuzz, "one\ntwo\nthree\n", .{});
    try testing.expectEqualStrings("one\nTWO\nthree\n", f.out);
    try testing.expectEqualStrings("Hunk #1 succeeded at 1 with fuzz 1.\n", f.msgs);
    const twice = "one\ntwo\nthree\none\ntwo\n";
    try testing.expectError(error.HunkFailed, strict.apply(ar, twice, (try strict.parse(ar, offset))[0]));
    const o = try testApply(ar, offset, twice, .{});
    try testing.expectEqualStrings("one\nTWO\nthree\none\ntwo\n", o.out);
    try testing.expectEqualStrings("Hunk #1 succeeded at 2 (offset -1 lines).\n", o.msgs);
}

test "No newline at end of file, on either side" {
    var a = std.heap.ArenaAllocator.init(testing.allocator);
    defer a.deinit();
    const add =
        \\--- a/f
        \\+++ b/f
        \\@@ -1,2 +1,2 @@
        \\ one
        \\-two
        \\\ No newline at end of file
        \\+two
        \\
    ;
    try testing.expectEqualStrings("one\ntwo\n", (try testApply(a.allocator(), add, "one\ntwo", .{})).out);
    const rm =
        \\--- a/f
        \\+++ b/f
        \\@@ -1,2 +1,2 @@
        \\ one
        \\-two
        \\+two
        \\\ No newline at end of file
        \\
    ;
    try testing.expectEqualStrings("one\ntwo", (try testApply(a.allocator(), rm, "one\ntwo\n", .{})).out);
}

test "CR LF: the patch's CRs go when its headers have them, so a CR LF file needs --binary" {
    var a = std.heap.ArenaAllocator.init(testing.allocator);
    defer a.deinit();
    const ar = a.allocator();
    const p = "--- a/w\r\n+++ b/w\r\n@@ -1,2 +1,2 @@\r\n a\r\n-b\r\n+B\r\n";
    const sec = (try testParse(ar, p, .{ .strip = 1 })).sections[0];
    try testing.expect(sec.strip_cr);
    try testing.expectEqualStrings("a\n", sec.hunks[0].old[0].text);
    const bin = (try testParse(ar, p, .{ .strip = 1, .binary = true })).sections[0];
    try testing.expect(!bin.strip_cr);
    try testing.expectEqualStrings("a\r\n", bin.hunks[0].old[0].text);
    const r = try testApply(ar, p, "a\r\nb\r\n", .{ .max_fuzz = 0 });
    try testing.expectEqual(@as(usize, 1), r.failed);
    try testing.expectEqualStrings("Hunk #1 FAILED at 1 (different line endings).\n", r.msgs);
}

test "names: -p, no -p, /dev/null, a tab before the date" {
    try testing.expectEqualStrings("x/y.c", stripLeading("a/x/y.c", 1).?);
    try testing.expectEqualStrings("y.c", stripLeading("a/x/y.c", null).?);
    try testing.expectEqualStrings("a/x/y.c", stripLeading("a/x/y.c", 0).?);
    try testing.expect(stripLeading("a/x/y.c", 3) == null);
    try testing.expectEqualStrings("y.c", stripLeading("a//x/y.c", 2).?);
    var a = std.heap.ArenaAllocator.init(testing.allocator);
    defer a.deinit();
    const p = try testParse(a.allocator(), "--- /dev/null\n+++ b/new dir/n.txt\t2024-01-01 00:00:00 +0000\n@@ -0,0 +1 @@\n+n\n", .{ .strip = 1 });
    const s = p.sections[0];
    try testing.expect(s.names[old] == null);
    try testing.expectEqualStrings("new dir/n.txt", s.names[new].?);
    try testing.expectEqualStrings("\t2024-01-01 00:00:00 +0000", s.times[new]);
    try testing.expectEqual(@as(u2, 2), s.nonexistent[old]);
    try testing.expectEqual(@as(u2, 0), s.nonexistent[new]);
}

test "only garbage, a malformed hunk, an unsupported format" {
    var a = std.heap.ArenaAllocator.init(testing.allocator);
    defer a.deinit();
    const ar = a.allocator();
    try testing.expectEqualStrings("Only garbage was found in the patch input.", (try testParse(ar, "not a patch\n", .{})).fatal.?);
    try testing.expectEqual(@as(usize, 0), (try testParse(ar, "", .{})).sections.len);
    const m = try testParse(ar, "--- a/f\n+++ b/f\n@@ -1,2 +1,2 @@\n a\n?b\n", .{ .strip = 1 });
    try testing.expectEqualStrings("malformed patch at line 5: ?b\n", m.sections[0].fatal.?);
    var why: []const u8 = "";
    try testing.expectError(error.Unsupported, parse(ar, "*** a/f\n--- b/f\n***************\n*** 1 ****\n", .{}, &why));
    try testing.expectError(error.Unsupported, parse(ar, "1c1\n< a\n---\n> b\n", .{ .explicit_file = true }, &why));
}

test "best name: fewest components, then shortest base name" {
    try testing.expectEqual(@as(?usize, 1), bestName(.{ "a/b/c.txt", "b/c.txt", null }, .{ false, false, false }));
    try testing.expectEqual(@as(?usize, 0), bestName(.{ "c.txt", "c.txt", null }, .{ false, false, false }));
    try testing.expectEqual(@as(?usize, null), bestName(.{ "c.txt", null, null }, .{ true, false, false }));
}
