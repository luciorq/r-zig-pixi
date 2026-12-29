//! ls: list directory contents (POSIX.1-2024 ls and GNU's common extensions).
//! Output is always as for a file, never a terminal: one name a line, no
//! columns, no colour. Operands that are files are listed first, then each
//! directory (with a `name:` header and a blank line before it when there
//! is more than one operand or -R). Entries are sorted by the bytes of their
//! names (the C locale) unless an option says otherwise.
//!
//! Options (also clustered): -a (--all), -A (--almost-all: no . and ..),
//! -d (--directory), -l (long format), -1 (one a line, the default), -m
//! (commas, wrapped at 80 columns or -w N / --width=N), -F (--classify:
//! `/` for directories, `*` for executables, `@` links, `|` fifos, `=`
//! sockets), -p (`/` after directories), --file-type (-F without `*`),
//! --indicator-style=none|slash|file-type|classify, -R (--recursive), -r
//! (--reverse), -t (newest first), -S (largest first), -v (version
//! order: digit runs as numbers), -X (by extension), -U (directory
//! order), -f (-a -U), --sort=none|size|time|version|extension|name,
//! --group-directories-first, -u and -c (access and change time instead
//! of modification time: shown with -l, and used for sorting with -t or
//! when no other sort is given), --time=atime|access|use|ctime|status|
//! mtime|modification, -i (--inode), -s (--size: blocks of 1024 bytes,
//! with a `total` line), -k (accepted, 1024 is the unit), -h
//! (--human-readable) and --si (powers of 1024 and of 1000 for sizes), -n
//! (--numeric-uid-gid, implies -l), -o (-l without the group), -g (-l
//! without the owner), -G (--no-group), -q (--hide-control-chars: `?` for
//! bytes that are not printable ASCII), -b (--escape: C escapes, `\ ` for
//! a blank), -Q (--quote-name: "name" with C escapes), -N (--literal),
//! --show-control-chars (the default), -L (--dereference), -H
//! (--dereference-command-line), --time-style=full-iso|long-iso|iso|
//! locale, --full-time (-l --time-style=full-iso), --format=single-column|
//! long|verbose|commas, --color=never|auto|none. Not here, exit status 2
//! (the option is unknown to the parser): -C and -x (columns), -T, -I,
//! -B, -D, -Z, --hide, --quoting-style, --author, --color without a
//! value, --color=always, --time-style=+FORMAT and the rest.
//!
//! The long format is: [inode] [blocks] mode links owner group size
//! date name [-> target], the columns aligned (links, size and inode to
//! the right, owner and group to the left). Owner and group are names
//! when /etc/passwd and /etc/group give them, else numbers. A device
//! file has `major, minor` for its size. The date is `Dec  3 12:34` for
//! a file changed within six months and `Dec  3  2023` otherwise (or in
//! the future), in UTC: there is no time zone database here.
//!
//! A symbolic link operand is followed when it names a directory and the
//! listing is not -l, -F, or -d (as POSIX and GNU do); -H follows every
//! one, -L every one everywhere. Status: 2 for an operand that cannot be
//! examined or opened, 1 for a directory below one (-R) that cannot be
//! read, 0 otherwise. On Windows modes, owners and links are what fsx.zig
//! can tell (owner and group are 0).
//!
//! Windows, MSYS2's `.exe` rule (fsmode.exeFile, one function for every applet): `ls prog` and `ls -l
//!   prog` list `prog.exe` under the name `prog`; a directory lists its files' own names. Linux and macOS:
//!   `prog` is never `prog.exe`.
const std = @import("std");
const builtin = @import("builtin");
const Io = std.Io;
const Allocator = std.mem.Allocator;
const applet = @import("applet.zig");
const opts = @import("opts.zig");
const fsx = @import("fsx.zig");

const SortKey = enum { name, time, size, version, extension, none };
const Format = enum { single, long, commas };
const Indicator = enum { none, slash, file_type, classify };
const Quote = enum { raw, escape, quote };
const TimeKind = enum { mtime, atime, ctime };
const TimeStyle = enum { default, full_iso, long_iso, iso };
const Deref = enum { auto, args, all };

const Entry = struct {
    /// What is printed (a name, or the operand as typed).
    name: []const u8,
    /// What is looked at.
    path: []const u8,
    info: fsx.Info,
    target: ?[]const u8 = null,
    target_kind: ?std.Io.File.Kind = null,
    target_exec: bool = false,
    /// -L met a link that leads nowhere and the format needs its status: listed with `?` fields.
    broken: bool = false,
};

const Ls = struct {
    ctx: *applet.Ctx,
    names: fsx.Names = .{},
    all: enum { no, almost, yes } = .no,
    dir_only: bool = false,
    format: Format = .single,
    indicator: Indicator = .none,
    recursive: bool = false,
    reverse: bool = false,
    sort: SortKey = .name,
    sort_explicit: bool = false,
    group_dirs: bool = false,
    time_kind: TimeKind = .mtime,
    time_style: TimeStyle = .default,
    inode: bool = false,
    blocks: bool = false,
    human: bool = false,
    si: bool = false,
    numeric: bool = false,
    no_owner: bool = false,
    no_group: bool = false,
    quote: Quote = .raw,
    /// -q: `?` for unprintable bytes; it only works on names that are not otherwise quoted
    hide: bool = false,
    deref: Deref = .auto,
    width: usize = 80,
    now: i64 = 0,
    status: u8 = 0,
    printed_dir: bool = false,
    ancestors: std.ArrayList(struct { dev: u64, ino: u64 }) = .empty,

    // ---- names

    fn printable(c: u8) bool {
        return c >= 0x20 and c < 0x7f;
    }

    /// `name` as the quoting option wants it written.
    fn quoted(ls: *Ls, name: []const u8) ![]const u8 {
        switch (ls.quote) {
            .raw => {
                if (!ls.hide) return name;
                var clean = true;
                for (name) |c| if (!printable(c)) {
                    clean = false;
                };
                if (clean) return name;
                const out = try ls.ctx.arena.dupe(u8, name);
                for (out) |*c| if (!printable(c.*)) {
                    c.* = '?';
                };
                return out;
            },
            .escape, .quote => {
                var out: std.ArrayList(u8) = .empty;
                const a = ls.ctx.arena;
                if (ls.quote == .quote) try out.append(a, '"');
                for (name) |c| {
                    switch (c) {
                        '\\' => try out.appendSlice(a, "\\\\"),
                        '"' => if (ls.quote == .quote) try out.appendSlice(a, "\\\"") else try out.append(a, c),
                        ' ' => if (ls.quote == .escape) try out.appendSlice(a, "\\ ") else try out.append(a, c),
                        7 => try out.appendSlice(a, "\\a"),
                        8 => try out.appendSlice(a, "\\b"),
                        9 => try out.appendSlice(a, "\\t"),
                        10 => try out.appendSlice(a, "\\n"),
                        11 => try out.appendSlice(a, "\\v"),
                        12 => try out.appendSlice(a, "\\f"),
                        13 => try out.appendSlice(a, "\\r"),
                        else => if (printable(c)) try out.append(a, c) else try out.print(a, "\\{o:0>3}", .{c}),
                    }
                }
                if (ls.quote == .quote) try out.append(a, '"');
                return out.items;
            },
        }
    }

    fn indicatorChar(ls: *const Ls, kind: std.Io.File.Kind, mode: u32, exec: bool) ?u8 {
        _ = mode;
        if (ls.indicator == .none) return null;
        switch (kind) {
            .directory => return '/',
            else => {},
        }
        if (ls.indicator == .slash) return null;
        return switch (kind) {
            .sym_link => '@',
            .named_pipe => '|',
            .unix_domain_socket => '=',
            .file => if (ls.indicator == .classify and exec) @as(?u8, '*') else null,
            else => null,
        };
    }

    fn isExec(i: fsx.Info) bool {
        return i.kind == .file and i.mode & 0o111 != 0;
    }

    /// The name as listed in a short format: quoted, with its indicator.
    fn shown(ls: *Ls, e: Entry) ![]const u8 {
        const q = try ls.quoted(e.name);
        if (ls.indicatorChar(e.info.kind, e.info.mode, isExec(e.info))) |c| return std.fmt.allocPrint(ls.ctx.arena, "{s}{c}", .{ q, c });
        return q;
    }

    /// For the long format: the name, and `-> target` for a link.
    fn shownLong(ls: *Ls, e: Entry) ![]const u8 {
        // a link has no indicator of its own in the long format: the target has
        const t = e.target orelse return ls.shown(e);
        const base = try ls.quoted(e.name);
        var tq = try ls.quoted(t);
        if (ls.indicator == .classify) if (e.target_kind) |k| {
            if (ls.indicatorChar(k, 0, e.target_exec)) |c| tq = try std.fmt.allocPrint(ls.ctx.arena, "{s}{c}", .{ tq, c });
        };
        return std.fmt.allocPrint(ls.ctx.arena, "{s} -> {s}", .{ base, tq });
    }

    // ---- looking at files

    fn follow(ls: *const Ls, operand: bool) bool {
        return switch (ls.deref) {
            .all => true,
            .args => operand,
            .auto => false,
        };
    }

    fn entryOf(ls: *Ls, name: []const u8, given: []const u8, operand: bool) !?Entry {
        const ctx = ls.ctx;
        // Windows: an operand `prog` that is not there is `prog.exe`, listed under the name given
        const path = if (operand) ctx.exe(given) else given;
        var follow_it = ls.follow(operand);
        var info = fsx.stat(ctx.io, ctx.arena, ctx.cwd, path, follow_it) catch |err| {
            if (follow_it and !operand and (err == error.FileNotFound or err == error.SymLinkLoop or err == error.NotDir)) {
                // a link that leads nowhere is listed as the link
                follow_it = false;
                const l = fsx.stat(ctx.io, ctx.arena, ctx.cwd, path, false) catch |e2| {
                    ctx.warn("cannot access '{s}': {s}", .{ path, applet.errText(e2) });
                    ls.status = @max(ls.status, 1);
                    return null;
                };
                var e = try ls.finish(name, path, l);
                // the fields of -l, -s, -i and the sorts by time and size need the target's status
                if (ls.format == .long or ls.blocks or ls.inode or ls.sort == .time or ls.sort == .size) {
                    ctx.warn("cannot access '{s}': {s}", .{ path, applet.errText(err) });
                    ls.status = @max(ls.status, 1);
                    e.broken = true;
                }
                return e;
            }
            ctx.warn("cannot access '{s}': {s}", .{ path, applet.errText(err) });
            ls.status = @max(ls.status, if (operand) @as(u8, 2) else 1);
            return null;
        };
        // an operand that is a link to a directory is listed as the directory,
        // unless the format looks at the link (-l, -F, -d)
        if (operand and ls.deref == .auto and !ls.dir_only and ls.format != .long and ls.indicator != .classify) {
            const l = fsx.stat(ctx.io, ctx.arena, ctx.cwd, path, false) catch info;
            if (l.kind == .sym_link) {
                if (fsx.stat(ctx.io, ctx.arena, ctx.cwd, path, true)) |t| {
                    if (t.kind == .directory) info = t else info = l;
                } else |_| info = l;
            } else info = l;
        }
        return try ls.finish(name, path, info);
    }

    fn finish(ls: *Ls, name: []const u8, path: []const u8, info: fsx.Info) !Entry {
        const ctx = ls.ctx;
        var e: Entry = .{ .name = name, .path = path, .info = info };
        if (info.kind != .sym_link) return e;
        // what a link points to: for the arrow of the long format, for -F, and for grouping directories
        if (ls.format == .long or ls.indicator == .classify) {
            var buf: [Io.Dir.max_path_bytes]u8 = undefined;
            if (ctx.cwd.readLink(ctx.io, path, &buf)) |n| e.target = try ctx.arena.dupe(u8, buf[0..n]) else |_| {}
        }
        if (e.target != null or ls.group_dirs) {
            if (fsx.stat(ctx.io, ctx.arena, ctx.cwd, path, true)) |t| {
                e.target_kind = t.kind;
                e.target_exec = isExec(t);
            } else |_| {}
        }
        return e;
    }

    // ---- sorting

    fn timeOf(ls: *const Ls, i: fsx.Info) fsx.Ts {
        return switch (ls.time_kind) {
            .mtime => i.mtime,
            .atime => i.atime,
            .ctime => i.ctime,
        };
    }

    fn extension(name: []const u8) []const u8 {
        const dot = std.mem.lastIndexOfScalar(u8, name, '.') orelse return "";
        if (dot == 0) return "";
        return name[dot + 1 ..];
    }

    /// The order of two entries: directories first when asked (-r does not
    /// move them), then the sort key, ties by name; -r turns the key and the
    /// names round together. With no sort (-U, -f) the order is the directory's.
    fn lessThan(ls: *const Ls, a: Entry, b: Entry) bool {
        if (ls.group_dirs) {
            // a link to a directory counts as one
            const ad = a.info.kind == .directory or a.target_kind == .directory;
            const bd = b.info.kind == .directory or b.target_kind == .directory;
            if (ad != bd) return ad;
        }
        const by_name = std.mem.order(u8, a.name, b.name);
        var o: std.math.Order = switch (ls.sort) {
            .none => .eq,
            .name => by_name,
            .size => blk: {
                if (a.info.size != b.info.size) break :blk if (a.info.size > b.info.size) .lt else .gt;
                break :blk by_name;
            },
            .time => blk: {
                const ta = ls.timeOf(a.info);
                const tb = ls.timeOf(b.info);
                if (ta.sec != tb.sec) break :blk if (ta.sec > tb.sec) .lt else .gt;
                if (ta.nsec != tb.nsec) break :blk if (ta.nsec > tb.nsec) .lt else .gt;
                break :blk by_name;
            },
            .version => blk: {
                const v = versionOrder(a.name, b.name);
                break :blk if (v == .eq) by_name else v;
            },
            .extension => blk: {
                const x = std.mem.order(u8, extension(a.name), extension(b.name));
                break :blk if (x == .eq) by_name else x;
            },
        };
        if (ls.reverse and ls.sort != .none) o = o.invert();
        return o == .lt;
    }

    fn sortEntries(ls: *Ls, items: []Entry) void {
        // unsorted, -r still turns the directory's own order round (before directories are grouped)
        if (ls.sort == .none and ls.reverse) std.mem.reverse(Entry, items);
        if (ls.sort == .none and !ls.group_dirs) return;
        const Ctx = struct {
            ls: *const Ls,
            fn less(c: @This(), a: Entry, b: Entry) bool {
                return c.ls.lessThan(a, b);
            }
        };
        std.mem.sort(Entry, items, Ctx{ .ls = ls }, Ctx.less);
    }

    // ---- printing

    fn writePadded(w: *Io.Writer, text: []const u8, width: usize, left: bool) !void {
        const pad = if (width > text.len) width - text.len else 0;
        if (!left) try w.splatByteAll(' ', pad);
        try w.writeAll(text);
        if (left) try w.splatByteAll(' ', pad);
    }

    fn sizeText(ls: *Ls, bytes: u128) ![]const u8 {
        var buf: [32]u8 = undefined;
        return ls.ctx.arena.dupe(u8, fsx.human(&buf, bytes, if (ls.si) 1000 else 1024));
    }

    fn blocksText(ls: *Ls, i: fsx.Info) ![]const u8 {
        const bytes: u128 = @as(u128, i.blocks) * 512;
        if (ls.human or ls.si) return ls.sizeText(bytes);
        return std.fmt.allocPrint(ls.ctx.arena, "{d}", .{(bytes + 1023) / 1024});
    }

    fn timeText(ls: *Ls, i: fsx.Info) ![]const u8 {
        const t = ls.timeOf(i);
        const c = fsx.civil(t.sec);
        const a = ls.ctx.arena;
        const year: u32 = @intCast(@max(c.year, 0));
        const recent = t.sec <= ls.now and t.sec > ls.now - 15778476;
        return switch (ls.time_style) {
            .full_iso => std.fmt.allocPrint(a, "{d:0>4}-{d:0>2}-{d:0>2} {d:0>2}:{d:0>2}:{d:0>2}.{d:0>9} +0000", .{ year, c.month, c.day, c.hour, c.min, c.sec, t.nsec }),
            .long_iso => std.fmt.allocPrint(a, "{d:0>4}-{d:0>2}-{d:0>2} {d:0>2}:{d:0>2}", .{ year, c.month, c.day, c.hour, c.min }),
            .iso => if (recent)
                std.fmt.allocPrint(a, "{d:0>2}-{d:0>2} {d:0>2}:{d:0>2}", .{ c.month, c.day, c.hour, c.min })
            else
                std.fmt.allocPrint(a, "{d:0>4}-{d:0>2}-{d:0>2} ", .{ year, c.month, c.day }),
            .default => if (recent)
                std.fmt.allocPrint(a, "{s} {d: >2} {d:0>2}:{d:0>2}", .{ fsx.month_names[c.month - 1], c.day, c.hour, c.min })
            else
                std.fmt.allocPrint(a, "{s} {d: >2}  {d}", .{ fsx.month_names[c.month - 1], c.day, year }),
        };
    }

    const Row = struct {
        inode: []const u8 = "",
        blocks: []const u8 = "",
        mode: []const u8 = "",
        nlink: []const u8 = "",
        owner: []const u8 = "",
        group: []const u8 = "",
        size: []const u8 = "",
        major: []const u8 = "",
        minor: []const u8 = "",
        device: bool = false,
        time: []const u8 = "",
        name: []const u8 = "",
    };

    fn numberText(ls: *Ls, n: anytype) ![]const u8 {
        return std.fmt.allocPrint(ls.ctx.arena, "{d}", .{n});
    }

    fn row(ls: *Ls, e: Entry) !Row {
        const i = e.info;
        var r: Row = .{};
        if (e.broken) {
            if (ls.inode) r.inode = "?";
            if (ls.blocks) r.blocks = "?";
            if (ls.format == .long) {
                r.mode = "l?????????";
                r.nlink = "?";
                if (!ls.no_owner) r.owner = "?";
                if (!ls.no_group) r.group = "?";
                r.size = "?";
                r.time = "?";
                r.name = try ls.shown(e);
            } else r.name = try ls.shown(e);
            return r;
        }
        if (ls.inode) r.inode = try ls.numberText(i.ino);
        if (ls.blocks) r.blocks = try ls.blocksText(i);
        if (ls.format == .long) {
            r.mode = try ls.ctx.arena.dupe(u8, &fsx.modeString(i.mode));
            r.nlink = try ls.numberText(i.nlink);
            if (!ls.no_owner) r.owner = if (ls.numeric) try ls.numberText(i.uid) else (ls.names.user(ls.ctx, i.uid) orelse try ls.numberText(i.uid));
            if (!ls.no_group) r.group = if (ls.numeric) try ls.numberText(i.gid) else (ls.names.groupName(ls.ctx, i.gid) orelse try ls.numberText(i.gid));
            if (i.kind == .character_device or i.kind == .block_device) {
                r.device = true;
                r.major = try ls.numberText(fsx.devMajor(i.rdev));
                r.minor = try ls.numberText(fsx.devMinor(i.rdev));
            } else if (ls.human or ls.si) {
                r.size = try ls.sizeText(i.size);
            } else r.size = try ls.numberText(i.size);
            r.time = try ls.timeText(i);
        }
        r.name = if (ls.format == .long) try ls.shownLong(e) else try ls.shown(e);
        return r;
    }

    /// `items` as lines. `total_line` says whether a `total N` line comes
    /// first (a directory's listing, in -l or -s).
    fn printEntries(ls: *Ls, items: []const Entry, total_line: bool) !void {
        const w = ls.ctx.out;
        if (total_line and (ls.format == .long or ls.blocks)) {
            var sum: u128 = 0;
            for (items) |e| {
                if (!e.broken) sum += @as(u128, e.info.blocks) * 512;
            }
            if (ls.human or ls.si) {
                try w.print("total {s}\n", .{try ls.sizeText(sum)});
            } else try w.print("total {d}\n", .{(sum + 1023) / 1024});
        }
        if (ls.format == .commas) return ls.printCommas(items);
        const rows = try ls.ctx.arena.alloc(Row, items.len);
        var wi: usize = 0;
        var wb: usize = 0;
        var wn: usize = 0;
        var wo: usize = 0;
        var wg: usize = 0;
        var ws: usize = 0;
        var wmaj: usize = 0;
        var wmin: usize = 0;
        // the width of a date, so that `?` for a link that leads nowhere lines up
        var wt: usize = switch (ls.time_style) {
            .default => 12,
            .long_iso => 16,
            .iso => 11,
            .full_iso => 35,
        };
        for (items, 0..) |e, k| {
            const r = try ls.row(e);
            rows[k] = r;
            wi = @max(wi, r.inode.len);
            wb = @max(wb, r.blocks.len);
            wn = @max(wn, r.nlink.len);
            wo = @max(wo, r.owner.len);
            wg = @max(wg, r.group.len);
            if (!e.broken) wt = @max(wt, r.time.len);
            if (r.device) {
                wmaj = @max(wmaj, r.major.len);
                wmin = @max(wmin, r.minor.len);
            } else ws = @max(ws, r.size.len);
        }
        if (wmaj + wmin > 0) ws = @max(ws, wmaj + 2 + wmin);
        for (rows) |r| {
            if (ls.inode) {
                try writePadded(w, r.inode, wi, false);
                try w.writeByte(' ');
            }
            if (ls.blocks) {
                try writePadded(w, r.blocks, wb, false);
                try w.writeByte(' ');
            }
            if (ls.format == .long) {
                try w.writeAll(r.mode);
                try w.writeByte(' ');
                try writePadded(w, r.nlink, wn, false);
                try w.writeByte(' ');
                if (!ls.no_owner) {
                    try writePadded(w, r.owner, wo, true);
                    try w.writeByte(' ');
                }
                if (!ls.no_group) {
                    try writePadded(w, r.group, wg, true);
                    try w.writeByte(' ');
                }
                if (r.device) {
                    const used = wmaj + 2 + wmin;
                    try w.splatByteAll(' ', ws - used);
                    try writePadded(w, r.major, wmaj, false);
                    try w.writeAll(", ");
                    try writePadded(w, r.minor, wmin, false);
                } else try writePadded(w, r.size, ws, false);
                try w.writeByte(' ');
                try writePadded(w, r.time, wt, false);
                try w.writeByte(' ');
            }
            try w.writeAll(r.name);
            try w.writeByte('\n');
        }
    }

    fn printCommas(ls: *Ls, items: []const Entry) !void {
        const w = ls.ctx.out;
        var pos: usize = 0;
        for (items, 0..) |e, k| {
            const r = try ls.row(e);
            var text: std.ArrayList(u8) = .empty;
            if (ls.inode) try text.print(ls.ctx.arena, "{s} ", .{r.inode});
            if (ls.blocks) try text.print(ls.ctx.arena, "{s} ", .{r.blocks});
            try text.appendSlice(ls.ctx.arena, r.name);
            if (k > 0) {
                // a name goes on the line when the line, with the comma after it, stays below the width
                if (ls.width != 0 and pos + text.items.len + 2 >= ls.width) {
                    try w.writeAll(",\n");
                    pos = 0;
                } else {
                    try w.writeAll(", ");
                    pos += 2;
                }
            }
            try w.writeAll(text.items);
            pos += text.items.len;
        }
        if (items.len > 0) try w.writeByte('\n');
    }

    // ---- directories

    fn listDir(ls: *Ls, path: []const u8, header: ?[]const u8, operand: bool, info: fsx.Info) anyerror!void {
        const ctx = ls.ctx;
        const key = .{ .dev = info.dev, .ino = info.ino };
        for (ls.ancestors.items) |a| if (a.dev == key.dev and a.ino == key.ino) {
            ctx.warn("{s}: not listing already-listed directory", .{path});
            ls.status = 2;
            return;
        };
        var items: std.ArrayList(Entry) = .empty;
        var names: std.ArrayList([]const u8) = .empty;
        if (ctx.cwd.openDir(ctx.io, path, .{ .iterate = true })) |opened| {
            var dir = opened;
            defer dir.close(ctx.io);
            // the header comes once the directory is open: one that cannot be opened has none
            if (ls.printed_dir) try ctx.out.writeByte('\n');
            ls.printed_dir = true;
            if (header) |h| try ctx.out.print("{s}:\n", .{try ls.quoted(h)});
            var it = dir.iterate();
            while (it.next(ctx.io)) |maybe| {
                const e = maybe orelse break;
                if (e.name.len > 0 and e.name[0] == '.' and ls.all == .no) continue;
                try names.append(ctx.arena, try ctx.arena.dupe(u8, e.name));
            } else |err| {
                ctx.warn("cannot read directory '{s}': {s}", .{ path, applet.errText(err) });
                ls.status = @max(ls.status, if (operand) @as(u8, 2) else 1);
            }
        } else |err| {
            ctx.warn("cannot open directory '{s}': {s}", .{ path, applet.errText(err) });
            ls.status = @max(ls.status, if (operand) @as(u8, 2) else 1);
            return;
        }
        const sep: []const u8 = if (path.len > 0 and path[path.len - 1] == '/') "" else "/";
        if (ls.all == .yes) {
            // first, where the file system lists them, which shows in -U and -f
            try names.insert(ctx.arena, 0, "..");
            try names.insert(ctx.arena, 0, ".");
        }
        for (names.items) |n| {
            const child = try std.fmt.allocPrint(ctx.arena, "{s}{s}{s}", .{ path, sep, n });
            if (try ls.entryOf(n, child, false)) |e| try items.append(ctx.arena, e);
        }
        ls.sortEntries(items.items);
        try ls.printEntries(items.items, true);
        if (!ls.recursive) return;
        try ls.ancestors.append(ctx.arena, .{ .dev = info.dev, .ino = info.ino });
        defer _ = ls.ancestors.pop();
        for (items.items) |e| {
            if (e.info.kind != .directory) continue;
            if (std.mem.eql(u8, e.name, ".") or std.mem.eql(u8, e.name, "..")) continue;
            try ls.listDir(e.path, e.path, false, e.info);
        }
    }
};

/// gnulib's `order` of one byte in a version string: digits 0, letters
/// themselves, `~` before everything (even the end), anything else after the letters.
fn verOrder(c: ?u8) i32 {
    const ch = c orelse return 0;
    if (std.ascii.isDigit(ch)) return 0;
    if (std.ascii.isAlphabetic(ch)) return ch;
    if (ch == '~') return -1;
    return @as(i32, ch) + 256;
}

/// Debian's verrevcmp over two strings: alternating runs of non-digits (by
/// `verOrder`) and of digits (as numbers, leading zeros not counting).
fn verrevcmp(a: []const u8, b: []const u8) std.math.Order {
    var i: usize = 0;
    var j: usize = 0;
    while (i < a.len or j < b.len) {
        while ((i < a.len and !std.ascii.isDigit(a[i])) or (j < b.len and !std.ascii.isDigit(b[j]))) {
            const ca: ?u8 = if (i < a.len) a[i] else null;
            const cb: ?u8 = if (j < b.len) b[j] else null;
            const oa = verOrder(ca);
            const ob = verOrder(cb);
            if (oa != ob) return if (oa < ob) .lt else .gt;
            if (ca != null) i += 1;
            if (cb != null) j += 1;
        }
        while (i < a.len and a[i] == '0') i += 1;
        while (j < b.len and b[j] == '0') j += 1;
        var first: i32 = 0;
        while (i < a.len and j < b.len and std.ascii.isDigit(a[i]) and std.ascii.isDigit(b[j])) {
            if (first == 0) first = @as(i32, a[i]) - @as(i32, b[j]);
            i += 1;
            j += 1;
        }
        if (i < a.len and std.ascii.isDigit(a[i])) return .gt;
        if (j < b.len and std.ascii.isDigit(b[j])) return .lt;
        if (first != 0) return if (first < 0) .lt else .gt;
    }
    return .eq;
}

/// The length of a name without its file suffix: gnulib strips
/// `(\.[A-Za-z~][A-Za-z0-9~]*)*` from the end (so "a.tar.gz" is "a") before comparing.
fn prefixLen(name: []const u8) usize {
    if (name.len == 0) return 0;
    // a leading dot is part of the name; the earliest dot from which only suffixes follow
    var i: usize = 1;
    var k = name.len;
    while (i < name.len) : (i += 1) {
        if (name[i] != '.') continue;
        var ok = true;
        var p = i;
        while (p < name.len) {
            if (name[p] != '.') {
                ok = false;
                break;
            }
            p += 1;
            if (p >= name.len or !(std.ascii.isAlphabetic(name[p]) or name[p] == '~')) {
                ok = false;
                break;
            }
            p += 1;
            while (p < name.len and (std.ascii.isAlphanumeric(name[p]) or name[p] == '~')) p += 1;
        }
        if (ok) {
            k = i;
            break;
        }
    }
    return k;
}

/// Version order, as gnulib's filevercmp does for ls -v: "." and ".." first,
/// then the names without their suffixes by `verrevcmp`, then whole.
fn versionOrder(a: []const u8, b: []const u8) std.math.Order {
    const sa = std.mem.eql(u8, a, ".") or std.mem.eql(u8, a, "..") or a.len == 0;
    const sb = std.mem.eql(u8, b, ".") or std.mem.eql(u8, b, "..") or b.len == 0;
    if (sa or sb) {
        if (sa and sb) return std.mem.order(u8, a, b);
        return if (sa) .lt else .gt;
    }
    // hidden files first (a leading dot is otherwise compared as a byte)
    if ((a[0] == '.') != (b[0] == '.')) return if (a[0] == '.') .lt else .gt;
    const pa = prefixLen(a);
    const pb = prefixLen(b);
    const o = verrevcmp(a[0..pa], b[0..pb]);
    if (o != .eq) return o;
    return verrevcmp(a, b);
}

pub fn run(ctx: *applet.Ctx, args: []const []const u8) anyerror!u8 {
    var p: opts.Parser = .{
        .args = args,
        .shorts = "1aAdlmFpRrtSsihnqbQNLHUfvXcukogGw:",
        .longs = &.{
            .{ .name = "all", .short = 'a' },
            .{ .name = "almost-all", .short = 'A' },
            .{ .name = "directory", .short = 'd' },
            .{ .name = "classify", .short = 'F' },
            .{ .name = "file-type" },
            .{ .name = "indicator-style", .arg = true },
            .{ .name = "recursive", .short = 'R' },
            .{ .name = "reverse", .short = 'r' },
            .{ .name = "size", .short = 's' },
            .{ .name = "inode", .short = 'i' },
            .{ .name = "human-readable", .short = 'h' },
            .{ .name = "si" },
            .{ .name = "numeric-uid-gid", .short = 'n' },
            .{ .name = "no-group", .short = 'G' },
            .{ .name = "hide-control-chars", .short = 'q' },
            .{ .name = "show-control-chars" },
            .{ .name = "escape", .short = 'b' },
            .{ .name = "quote-name", .short = 'Q' },
            .{ .name = "literal", .short = 'N' },
            .{ .name = "dereference", .short = 'L' },
            .{ .name = "dereference-command-line", .short = 'H' },
            .{ .name = "kibibytes", .short = 'k' },
            .{ .name = "sort", .arg = true },
            .{ .name = "time", .arg = true },
            .{ .name = "time-style", .arg = true },
            .{ .name = "full-time" },
            .{ .name = "group-directories-first" },
            .{ .name = "format", .arg = true },
            .{ .name = "width", .arg = true, .short = 'w' },
            .{ .name = "color", .arg = true },
        },
        .permute = true,
    };
    var ls: Ls = .{ .ctx = ctx };
    ls.now = Io.Timestamp.now(ctx.io, .real).toSeconds();
    if (ctx.env.get("COLUMNS")) |c| if (std.fmt.parseInt(usize, c, 10)) |n| {
        if (n > 0) ls.width = n;
    } else |_| {};
    const bad = struct {
        fn f(c: *applet.Ctx, comptime what: []const u8, v: []const u8) u8 {
            return c.usage("invalid argument '{s}' for " ++ what, .{v});
        }
    }.f;
    while (p.next(ctx.arena) catch |e| return p.report(ctx, e)) |o| {
        switch (o.short) {
            '1' => ls.format = .single,
            'a' => ls.all = .yes,
            'A' => ls.all = .almost,
            'd' => ls.dir_only = true,
            'l' => ls.format = .long,
            'm' => ls.format = .commas,
            'F' => ls.indicator = .classify,
            'p' => ls.indicator = .slash,
            'R' => ls.recursive = true,
            'r' => ls.reverse = true,
            't' => {
                ls.sort = .time;
                ls.sort_explicit = true;
            },
            'S' => {
                ls.sort = .size;
                ls.sort_explicit = true;
            },
            'v' => {
                ls.sort = .version;
                ls.sort_explicit = true;
            },
            'X' => {
                ls.sort = .extension;
                ls.sort_explicit = true;
            },
            'U' => {
                ls.sort = .none;
                ls.sort_explicit = true;
            },
            'f' => {
                ls.sort = .none;
                ls.sort_explicit = true;
                ls.all = .yes;
            },
            's' => ls.blocks = true,
            'i' => ls.inode = true,
            'h' => {
                ls.human = true;
                ls.si = false;
            },
            'n' => {
                ls.format = .long;
                ls.numeric = true;
            },
            'o' => {
                ls.format = .long;
                ls.no_group = true;
            },
            'g' => {
                ls.format = .long;
                ls.no_owner = true;
            },
            'G' => ls.no_group = true,
            'q' => ls.hide = true,
            'b' => ls.quote = .escape,
            'Q' => ls.quote = .quote,
            'N' => ls.quote = .raw,
            'L' => ls.deref = .all,
            'H' => {
                if (ls.deref != .all) ls.deref = .args;
            },
            'k' => {},
            'u' => ls.time_kind = .atime,
            'c' => ls.time_kind = .ctime,
            'w' => ls.width = std.fmt.parseInt(usize, o.arg.?, 10) catch return ctx.usage("invalid line width: '{s}'", .{o.arg.?}),
            0 => {
                const n = o.long;
                const v = o.arg orelse "";
                if (std.mem.eql(u8, n, "file-type")) {
                    ls.indicator = .file_type;
                } else if (std.mem.eql(u8, n, "indicator-style")) {
                    ls.indicator = if (std.mem.eql(u8, v, "none")) .none else if (std.mem.eql(u8, v, "slash")) .slash else if (std.mem.eql(u8, v, "file-type")) .file_type else if (std.mem.eql(u8, v, "classify")) .classify else return bad(ctx, "--indicator-style", v);
                } else if (std.mem.eql(u8, n, "si")) {
                    ls.si = true;
                    ls.human = false;
                } else if (std.mem.eql(u8, n, "show-control-chars")) {
                    ls.hide = false;
                } else if (std.mem.eql(u8, n, "sort")) {
                    ls.sort_explicit = true;
                    ls.sort = if (std.mem.eql(u8, v, "none")) .none else if (std.mem.eql(u8, v, "size")) .size else if (std.mem.eql(u8, v, "time")) .time else if (std.mem.eql(u8, v, "version")) .version else if (std.mem.eql(u8, v, "extension")) .extension else if (std.mem.eql(u8, v, "name")) .name else return bad(ctx, "--sort", v);
                } else if (std.mem.eql(u8, n, "time")) {
                    if (std.mem.eql(u8, v, "atime") or std.mem.eql(u8, v, "access") or std.mem.eql(u8, v, "use")) {
                        ls.time_kind = .atime;
                    } else if (std.mem.eql(u8, v, "ctime") or std.mem.eql(u8, v, "status")) {
                        ls.time_kind = .ctime;
                    } else if (std.mem.eql(u8, v, "mtime") or std.mem.eql(u8, v, "modification")) {
                        ls.time_kind = .mtime;
                    } else return bad(ctx, "--time", v);
                } else if (std.mem.eql(u8, n, "time-style")) {
                    ls.time_style = if (std.mem.eql(u8, v, "full-iso")) .full_iso else if (std.mem.eql(u8, v, "long-iso")) .long_iso else if (std.mem.eql(u8, v, "iso")) .iso else if (std.mem.eql(u8, v, "locale") or std.mem.eql(u8, v, "posix-locale") or std.mem.eql(u8, v, "posix-default")) .default else return bad(ctx, "--time-style", v);
                } else if (std.mem.eql(u8, n, "full-time")) {
                    ls.format = .long;
                    ls.time_style = .full_iso;
                } else if (std.mem.eql(u8, n, "group-directories-first")) {
                    ls.group_dirs = true;
                } else if (std.mem.eql(u8, n, "format")) {
                    ls.format = if (std.mem.eql(u8, v, "single-column")) .single else if (std.mem.eql(u8, v, "long") or std.mem.eql(u8, v, "verbose")) .long else if (std.mem.eql(u8, v, "commas")) .commas else return bad(ctx, "--format", v);
                } else if (std.mem.eql(u8, n, "color")) {
                    if (!(std.mem.eql(u8, v, "never") or std.mem.eql(u8, v, "no") or std.mem.eql(u8, v, "none") or std.mem.eql(u8, v, "auto") or std.mem.eql(u8, v, "tty") or std.mem.eql(u8, v, "if-tty")))
                        return ctx.usage("--color={s} is not supported (output is never coloured)", .{v});
                }
            },
            else => unreachable,
        }
    }
    if ((ls.time_kind != .mtime) and ls.format != .long and !ls.sort_explicit) ls.sort = .time;

    const operands: []const []const u8 = if (p.rest().len == 0) &.{"."} else p.rest();

    var files: std.ArrayList(Entry) = .empty;
    var dirs: std.ArrayList(Entry) = .empty;
    for (operands) |name| {
        const e = (try ls.entryOf(name, name, true)) orelse continue;
        if (e.info.kind == .directory and !ls.dir_only) try dirs.append(ctx.arena, e) else try files.append(ctx.arena, e);
    }
    ls.sortEntries(files.items);
    ls.sortEntries(dirs.items);
    try ls.printEntries(files.items, false);
    if (files.items.len > 0 and dirs.items.len > 0) ls.printed_dir = true;
    const header = operands.len > 1 or ls.recursive;
    for (dirs.items) |e| try ls.listDir(e.path, if (header) e.name else null, true, e.info);
    return ls.status;
}

const testing = std.testing;

test "version order" {
    try testing.expectEqual(std.math.Order.lt, versionOrder("a9", "a10"));
    try testing.expectEqual(std.math.Order.gt, versionOrder("a10", "a9"));
    try testing.expectEqual(std.math.Order.lt, versionOrder("9", "10"));
    try testing.expectEqual(std.math.Order.eq, versionOrder("abc", "abc"));
    try testing.expectEqual(std.math.Order.lt, versionOrder("a", "ab"));
    try testing.expectEqual(std.math.Order.lt, versionOrder("a1b", "a1c"));
    try testing.expectEqual(std.math.Order.eq, versionOrder("a01", "a1"));
    try testing.expectEqual(std.math.Order.lt, versionOrder("a2", "a10x"));
    try testing.expectEqual(std.math.Order.lt, versionOrder("B", "a"));
}

test "extension" {
    try testing.expectEqualStrings("txt", Ls.extension("a.txt"));
    try testing.expectEqualStrings("gz", Ls.extension("a.tar.gz"));
    try testing.expectEqualStrings("", Ls.extension(".bashrc"));
    try testing.expectEqualStrings("", Ls.extension("noext"));
    try testing.expectEqualStrings("", Ls.extension("trail."));
}

const Fixture = struct {
    arena_state: std.heap.ArenaAllocator,
    tmp: testing.TmpDir,
    env: std.process.Environ.Map,
    in: Io.Reader,
    out: Io.Writer.Allocating,
    err: Io.Writer.Allocating,
    ctx: applet.Ctx,

    fn init(f: *Fixture) !void {
        f.arena_state = .init(testing.allocator);
        const arena = f.arena_state.allocator();
        f.tmp = testing.tmpDir(.{ .iterate = true });
        f.env = .init(arena);
        f.in = .fixed("");
        f.out = .init(arena);
        f.err = .init(arena);
        f.ctx = .{ .io = testing.io, .arena = arena, .env = &f.env, .name = "ls", .in = &f.in, .out = &f.out.writer, .err = &f.err.writer, .cwd = f.tmp.dir };
    }

    fn deinit(f: *Fixture) void {
        f.tmp.cleanup();
        f.arena_state.deinit();
    }

    fn go(f: *Fixture, status: u8, args: []const []const u8) ![]const u8 {
        f.out.writer.end = 0;
        f.err.writer.end = 0;
        try testing.expectEqual(status, try run(&f.ctx, args));
        return try f.ctx.arena.dupe(u8, f.out.written());
    }

    fn file(f: *Fixture, path: []const u8, n: usize) !void {
        if (std.fs.path.dirname(path)) |dn| try f.tmp.dir.createDirPath(testing.io, dn);
        const data = try f.ctx.arena.alloc(u8, n);
        @memset(data, 'x');
        try f.tmp.dir.writeFile(testing.io, .{ .sub_path = path, .data = data });
    }

    /// Both times of `path`, in seconds since 1970.
    fn times(f: *Fixture, path: []const u8, sec: i64) !void {
        const t: Io.Timestamp = .{ .nanoseconds = @as(i96, sec) * std.time.ns_per_s };
        try @import("fsmode.zig").setTimes(&f.ctx, path, .{ .new = t }, .{ .new = t }, true);
    }
};

test "long format: the fields, on files with known times, sizes, modes" {
    const builtin_ = @import("builtin");
    if (builtin_.os.tag == .windows) return error.SkipZigTest;
    var f: Fixture = undefined;
    try f.init();
    defer f.deinit();
    const io = testing.io;
    try f.file("a", 3);
    try f.file("bigger", 123456);
    try f.times("a", 1709212455); // 2024-02-29 13:14:15 UTC
    try f.times("bigger", 951868800); // 2000-03-01
    {
        const fh = try f.tmp.dir.openFile(io, "a", .{});
        defer fh.close(io);
        try fh.setPermissions(io, @import("fsmode.zig").perms(0o754));
    }
    {
        const fh = try f.tmp.dir.openFile(io, "bigger", .{});
        defer fh.close(io);
        try fh.setPermissions(io, @import("fsmode.zig").perms(0o640));
    }
    try f.tmp.dir.symLink(io, "a", "lnk", .{});
    const arena = f.ctx.arena;
    const st = try fsx.stat(io, arena, f.tmp.dir, "a", true);
    var names: fsx.Names = .{};
    const owner = names.user(&f.ctx, st.uid) orelse try std.fmt.allocPrint(arena, "{d}", .{st.uid});
    const group = names.groupName(&f.ctx, st.gid) orelse try std.fmt.allocPrint(arena, "{d}", .{st.gid});
    // both old (the year is shown) whatever today's date
    const out = try f.go(0, &.{ "-l", "a", "bigger" });
    var lines = std.mem.splitScalar(u8, out, '\n');
    const l1 = lines.next().?;
    const l2 = lines.next().?;
    try testing.expect(lines.next().?.len == 0);
    const want1 = try std.fmt.allocPrint(arena, "-rwxr-xr-- 1 {s} {s}      3 Feb 29  2024 a", .{ owner, group });
    const want2 = try std.fmt.allocPrint(arena, "-rw-r----- 1 {s} {s} 123456 Mar  1  2000 bigger", .{ owner, group });
    try testing.expectEqualStrings(want1, l1);
    try testing.expectEqualStrings(want2, l2);
    // -n: numbers
    const nn = try f.go(0, &.{ "-n", "a" });
    try testing.expectEqualStrings(try std.fmt.allocPrint(arena, "-rwxr-xr-- 1 {d} {d} 3 Feb 29  2024 a\n", .{ st.uid, st.gid }), nn);
    // -o and -g
    try testing.expectEqualStrings(try std.fmt.allocPrint(arena, "-rwxr-xr-- 1 {s} 3 Feb 29  2024 a\n", .{owner}), try f.go(0, &.{ "-o", "a" }));
    try testing.expectEqualStrings(try std.fmt.allocPrint(arena, "-rwxr-xr-- 1 {s} 3 Feb 29  2024 a\n", .{group}), try f.go(0, &.{ "-g", "a" }));
    try testing.expectEqualStrings(try std.fmt.allocPrint(arena, "-rwxr-xr-- 1 {s} 3 Feb 29  2024 a\n", .{owner}), try f.go(0, &.{ "-lG", "a" }));
    // -h, --si
    try testing.expectEqualStrings(try std.fmt.allocPrint(arena, "-rw-r----- 1 {s} {s} 121K Mar  1  2000 bigger\n", .{ owner, group }), try f.go(0, &.{ "-lh", "bigger" }));
    try testing.expectEqualStrings(try std.fmt.allocPrint(arena, "-rw-r----- 1 {s} {s} 124k Mar  1  2000 bigger\n", .{ owner, group }), try f.go(0, &.{ "-l", "--si", "bigger" }));
    // time styles and --time
    try testing.expectEqualStrings(try std.fmt.allocPrint(arena, "-rwxr-xr-- 1 {s} {s} 3 2024-02-29 13:14:15.000000000 +0000 a\n", .{ owner, group }), try f.go(0, &.{ "--full-time", "a" }));
    try testing.expectEqualStrings(try std.fmt.allocPrint(arena, "-rwxr-xr-- 1 {s} {s} 3 2024-02-29 13:14 a\n", .{ owner, group }), try f.go(0, &.{ "-l", "--time-style=long-iso", "a" }));
    try testing.expectEqualStrings(try std.fmt.allocPrint(arena, "-rwxr-xr-- 1 {s} {s} 3 2024-02-29  a\n", .{ owner, group }), try f.go(0, &.{ "-l", "--time-style=iso", "a" }));
    try testing.expectEqualStrings(try std.fmt.allocPrint(arena, "-rwxr-xr-- 1 {s} {s} 3 Feb 29  2024 a\n", .{ owner, group }), try f.go(0, &.{ "-l", "--time=atime", "a" }));
    // a link: its own mode and length, the target after the arrow; -L looks through
    const link = try f.go(0, &.{ "-l", "lnk" });
    try testing.expect(std.mem.startsWith(u8, link, if (builtin_.os.tag == .linux) "lrwxrwxrwx 1 " else "l"));
    try testing.expect(std.mem.endsWith(u8, link, " lnk -> a\n"));
    const through = try f.go(0, &.{ "-lL", "lnk" });
    try testing.expect(std.mem.startsWith(u8, through, "-rwxr-xr-- 1 "));
    try testing.expect(std.mem.endsWith(u8, through, " 3 Feb 29  2024 lnk\n"));
    try testing.expect(std.mem.endsWith(u8, try f.go(0, &.{ "-lF", "lnk" }), " lnk -> a*\n"));
    try testing.expect(std.mem.endsWith(u8, try f.go(0, &.{ "-lp", "lnk" }), " lnk -> a\n"));
}

test "long format on Windows: the mode is the read-only attribute, a directory is d" {
    if (@import("builtin").os.tag != .windows) return error.SkipZigTest;
    var f: Fixture = undefined;
    try f.init();
    defer f.deinit();
    try f.file("a", 3);
    try f.file("ro", 3);
    try f.tmp.dir.createDirPath(testing.io, "dir");
    try f.times("a", 1709212455); // 2024-02-29 13:14:15 UTC
    try f.times("ro", 1709212455);
    try @import("fsmode.zig").setMode(&f.ctx, "ro", 0o444);
    const out = try f.go(0, &.{ "-l", "a", "ro" });
    var lines = std.mem.splitScalar(u8, out, '\n');
    const l1 = lines.next().?;
    const l2 = lines.next().?;
    try testing.expect(std.mem.startsWith(u8, l1, "-rw-rw-rw- 1 "));
    try testing.expect(std.mem.endsWith(u8, l1, " 3 Feb 29  2024 a"));
    try testing.expect(std.mem.startsWith(u8, l2, "-r--r--r-- 1 "));
    try testing.expect(std.mem.endsWith(u8, l2, " 3 Feb 29  2024 ro"));
    try testing.expect(std.mem.startsWith(u8, try f.go(0, &.{ "-ld", "dir" }), "drwxrwxrwx "));
    // the read-only file can be removed again by the fixture's cleanup
    try @import("fsmode.zig").setMode(&f.ctx, "ro", 0o666);
}

test "a recent file shows the time of day; a file in the future shows the year" {
    var f: Fixture = undefined;
    try f.init();
    defer f.deinit();
    try f.file("now", 1);
    try f.file("future", 1);
    try f.file("old", 1);
    const now = Io.Timestamp.now(testing.io, .real).toSeconds();
    try f.times("now", now - 3600);
    try f.times("future", now + 10 * 86400);
    try f.times("old", now - 200 * 86400);
    const out = try f.go(0, &.{ "-l", "now", "future", "old" });
    var it = std.mem.splitScalar(u8, out, '\n');
    const c1 = fsx.civil(now - 3600);
    const c2 = fsx.civil(now + 10 * 86400);
    const c3 = fsx.civil(now - 200 * 86400);
    const arena = f.ctx.arena;
    var lines: [3][]const u8 = undefined;
    for (&lines) |*l| l.* = it.next().?;
    // sorted by name: future, now, old
    try testing.expect(std.mem.endsWith(u8, lines[0], try std.fmt.allocPrint(arena, " {s} {d: >2}  {d} future", .{ fsx.month_names[c2.month - 1], c2.day, c2.year })));
    try testing.expect(std.mem.endsWith(u8, lines[1], try std.fmt.allocPrint(arena, " {s} {d: >2} {d:0>2}:{d:0>2} now", .{ fsx.month_names[c1.month - 1], c1.day, c1.hour, c1.min })));
    // 200 days is older than six months
    try testing.expect(std.mem.endsWith(u8, lines[2], try std.fmt.allocPrint(arena, " {s} {d: >2}  {d} old", .{ fsx.month_names[c3.month - 1], c3.day, c3.year })));
}

test "sorting by time, size, extension, version; reverse; ties by name" {
    var f: Fixture = undefined;
    try f.init();
    defer f.deinit();
    try f.file("d/a.txt", 5);
    try f.file("d/b.c", 50);
    try f.file("d/c", 500);
    try f.file("d/d.txt", 5);
    try f.file("d/f9", 1);
    try f.file("d/f10", 1);
    try f.times("d/a.txt", 3000);
    try f.times("d/b.c", 1000);
    try f.times("d/c", 2000);
    try f.times("d/d.txt", 3000);
    try f.times("d/f9", 100);
    try f.times("d/f10", 100);
    try testing.expectEqualStrings("a.txt\nb.c\nc\nd.txt\nf10\nf9\n", try f.go(0, &.{"d"}));
    try testing.expectEqualStrings("a.txt\nd.txt\nc\nb.c\nf10\nf9\n", try f.go(0, &.{ "-t", "d" }));
    try testing.expectEqualStrings("f9\nf10\nb.c\nc\nd.txt\na.txt\n", try f.go(0, &.{ "-tr", "d" }));
    try testing.expectEqualStrings("c\nb.c\na.txt\nd.txt\nf10\nf9\n", try f.go(0, &.{ "-S", "d" }));
    try testing.expectEqualStrings("f9\nf10\nd.txt\na.txt\nb.c\nc\n", try f.go(0, &.{ "-Sr", "d" }));
    try testing.expectEqualStrings("a.txt\nb.c\nc\nd.txt\nf9\nf10\n", try f.go(0, &.{ "-v", "d" }));
    try testing.expectEqualStrings("c\nf10\nf9\nb.c\na.txt\nd.txt\n", try f.go(0, &.{ "-X", "d" }));
    try testing.expectEqualStrings("c\nf10\nf9\nb.c\na.txt\nd.txt\n", try f.go(0, &.{ "--sort=extension", "d" }));
    try testing.expectEqualStrings("a.txt\nd.txt\nc\nb.c\nf10\nf9\n", try f.go(0, &.{ "--sort=time", "d" }));
    try testing.expectEqualStrings("f9\nf10\nd.txt\nc\nb.c\na.txt\n", try f.go(0, &.{ "-r", "d" }));
    try testing.expectEqualStrings("f9\nf10\nb.c\nc\nd.txt\na.txt\n", try f.go(0, &.{ "-r", "--sort=time", "d" }));
    // -u and -c without -l and without another sort: sort by that time (atime was set with mtime)
    try testing.expectEqualStrings("a.txt\nd.txt\nc\nb.c\nf10\nf9\n", try f.go(0, &.{ "-u", "d" }));
    // -l with -u keeps the name order
    try testing.expect(std.mem.indexOf(u8, try f.go(0, &.{ "-lu", "d" }), "a.txt\n") != null);
    // sizes: -S ties by name
    _ = try f.go(0, &.{ "--sort=none", "d" });
}

test "-a -A -d -F -p -R -r -i -s and quoting on a tree" {
    const builtin_ = @import("builtin");
    var f: Fixture = undefined;
    try f.init();
    defer f.deinit();
    const io = testing.io;
    try f.file("d/b", 0);
    try f.file("d/.hidden", 0);
    try f.file("d/sub/x", 0);
    try f.file("d/sub/.y", 0);
    try f.file("d/sp ace", 0);
    if (builtin_.os.tag != .windows) try f.file("d/tab\tx", 0); // a tab is not allowed in a Windows name
    try f.file("d/\xc3\xa9", 0);
    try f.tmp.dir.createDirPath(io, "d/Zdir");
    if (builtin_.os.tag != .windows) {
        try f.tmp.dir.symLink(io, "b", "d/lnk", .{});
        try f.tmp.dir.symLink(io, "sub", "d/lsub", .{});
        const fh = try f.tmp.dir.openFile(io, "d/b", .{});
        defer fh.close(io);
        try fh.setPermissions(io, @import("fsmode.zig").perms(0o755));
    }
    if (builtin_.os.tag == .windows) {
        // no links, no tab in a name; the executable bit is a unix thing
        try testing.expectEqualStrings("Zdir\nb\nsp ace\nsub\n\xc3\xa9\n", try f.go(0, &.{"d"}));
        try testing.expectEqualStrings(".\n..\n.hidden\nZdir\nb\nsp ace\nsub\n\xc3\xa9\n", try f.go(0, &.{ "-a", "d" }));
        try testing.expectEqualStrings(".hidden\nZdir\nb\nsp ace\nsub\n\xc3\xa9\n", try f.go(0, &.{ "-A", "d" }));
        try testing.expectEqualStrings("d\n", try f.go(0, &.{ "-d", "d" }));
        try testing.expectEqualStrings("Zdir/\nb\nsp ace\nsub/\n\xc3\xa9\n", try f.go(0, &.{ "-p", "d" }));
        try testing.expectEqualStrings("Zdir\nb\nsp\\ ace\nsub\n\\303\\251\n", try f.go(0, &.{ "-b", "d" }));
        try testing.expectEqualStrings("d:\nZdir\nb\nsp ace\nsub\n\xc3\xa9\n\nd/Zdir:\n\nd/sub:\nx\n", try f.go(0, &.{ "-R", "d" }));
        // both separators name the same directory; the names are shown as given
        try testing.expectEqualStrings("d\\sub/x\n", try f.go(0, &.{ "-d", "d\\sub/x" }));
        try testing.expectEqualStrings("x\n", try f.go(0, &.{"d\\sub"}));
        try testing.expectEqualStrings("Zdir, b, sp ace, sub, \xc3\xa9\n", try f.go(0, &.{ "-m", "d" }));
        try testing.expectEqualStrings("total 0\n", try f.go(0, &.{ "-l", "d/Zdir" }));
        return;
    }
    try testing.expectEqualStrings("Zdir\nb\nlnk\nlsub\nsp ace\nsub\ntab\tx\n\xc3\xa9\n", try f.go(0, &.{"d"}));
    try testing.expectEqualStrings(".\n..\n.hidden\nZdir\nb\nlnk\nlsub\nsp ace\nsub\ntab\tx\n\xc3\xa9\n", try f.go(0, &.{ "-a", "d" }));
    try testing.expectEqualStrings(".hidden\nZdir\nb\nlnk\nlsub\nsp ace\nsub\ntab\tx\n\xc3\xa9\n", try f.go(0, &.{ "-A", "d" }));
    try testing.expectEqualStrings("d\n", try f.go(0, &.{ "-d", "d" }));
    try testing.expectEqualStrings("Zdir/\nb*\nlnk@\nlsub@\nsp ace\nsub/\ntab\tx\n\xc3\xa9\n", try f.go(0, &.{ "-F", "d" }));
    try testing.expectEqualStrings("Zdir/\nb\nlnk\nlsub\nsp ace\nsub/\ntab\tx\n\xc3\xa9\n", try f.go(0, &.{ "-p", "d" }));
    try testing.expectEqualStrings("Zdir/\nb\nlnk@\nlsub@\nsp ace\nsub/\ntab\tx\n\xc3\xa9\n", try f.go(0, &.{ "--file-type", "d" }));
    try testing.expectEqualStrings("Zdir/\nb*\nlnk@\nlsub@\nsp ace\nsub/\ntab\tx\n\xc3\xa9\n", try f.go(0, &.{ "--indicator-style=classify", "d" }));
    try testing.expectEqualStrings("Zdir\nb\nlnk\nlsub\nsp ace\nsub\ntab\tx\n\xc3\xa9\n", try f.go(0, &.{ "-F", "--indicator-style=none", "d" }));
    // quoting
    try testing.expectEqualStrings("Zdir\nb\nlnk\nlsub\nsp ace\nsub\ntab?x\n??\n", try f.go(0, &.{ "-q", "d" }));
    try testing.expectEqualStrings("Zdir\nb\nlnk\nlsub\nsp\\ ace\nsub\ntab\\tx\n\\303\\251\n", try f.go(0, &.{ "-b", "d" }));
    try testing.expectEqualStrings("\"Zdir\"\n\"b\"\n\"lnk\"\n\"lsub\"\n\"sp ace\"\n\"sub\"\n\"tab\\tx\"\n\"\\303\\251\"\n", try f.go(0, &.{ "-Q", "d" }));
    try testing.expectEqualStrings("d/tab\tx\n", try f.go(0, &.{ "-bN", "d/tab\tx" }));
    // an operand that is a link to a directory is listed through, unless -l -F -d
    try testing.expectEqualStrings("x\n", try f.go(0, &.{"d/lsub"}));
    try testing.expectEqualStrings("d/lsub@\n", try f.go(0, &.{ "-F", "d/lsub" }));
    try testing.expectEqualStrings("d/lsub\n", try f.go(0, &.{ "-d", "d/lsub" }));
    try testing.expectEqualStrings("x\n", try f.go(0, &.{ "-H", "d/lsub" }));
    try testing.expectEqualStrings("d/lnk\n", try f.go(0, &.{"d/lnk"}));
    try testing.expectEqualStrings("d/lsub/:\nx\n", try f.go(0, &.{ "-R", "d/lsub/" }));
    // -R, headers, blank lines; -r reverses the directories too
    try testing.expectEqualStrings("d:\nZdir\nb\nlnk\nlsub\nsp ace\nsub\ntab\tx\n\xc3\xa9\n\nd/Zdir:\n\nd/sub:\nx\n", try f.go(0, &.{ "-R", "d" }));
    try testing.expectEqualStrings("d:\n\xc3\xa9\ntab\tx\nsub\nsp ace\nlsub\nlnk\nb\nZdir\n\nd/sub:\nx\n\nd/Zdir:\n", try f.go(0, &.{ "-Rr", "d" }));
    try testing.expectEqualStrings("d\n", try f.go(0, &.{ "-Rd", "d" }));
    // several operands: files first, then the directories with headers
    try testing.expectEqualStrings("d/b\n\nd/Zdir:\n\nd/sub:\nx\n", try f.go(0, &.{ "d/sub", "d/b", "d/Zdir" }));
    // a missing operand: 2, the others are listed
    try testing.expectEqualStrings("d/b\n", try f.go(2, &.{ "d/nope", "d/b" }));
    try testing.expect(std.mem.indexOf(u8, f.err.written(), "cannot access 'd/nope'") != null);
    // -s and -i: widths, and the total line
    const si = try f.go(0, &.{ "-si", "d/sub" });
    try testing.expect(std.mem.startsWith(u8, si, "total "));
    const li = try f.go(0, &.{ "-i", "d/sub/x" });
    try testing.expect(li.len > 3 and li[li.len - 1] == '\n' and std.mem.endsWith(u8, li, " d/sub/x\n"));
    // -m
    try testing.expectEqualStrings("Zdir, b, lnk, lsub, sp ace, sub, tab\tx, \xc3\xa9\n", try f.go(0, &.{ "-m", "d" }));
    try testing.expectEqualStrings("Zdir, b, lnk,\nlsub, sp ace,\nsub, tab\tx, \xc3\xa9\n", try f.go(0, &.{ "-m", "-w", "16", "d" }));
    try testing.expectEqualStrings("Zdir,\nb,\nlnk,\nlsub,\nsp ace,\nsub,\ntab\tx,\n\xc3\xa9\n", try f.go(0, &.{ "-m", "-w", "1", "d" }));
    try testing.expectEqualStrings("Zdir, b, lnk, lsub, sp ace, sub, tab\tx, \xc3\xa9\n", try f.go(0, &.{ "-m", "-w", "0", "d" }));
    // an empty directory
    try testing.expectEqualStrings("", try f.go(0, &.{"d/Zdir"}));
    try testing.expectEqualStrings(".\n..\n", try f.go(0, &.{ "-a", "d/Zdir" }));
    try testing.expectEqualStrings("total 0\n", try f.go(0, &.{ "-l", "d/Zdir" }));
    // group directories first
    try testing.expectEqualStrings("Zdir\nlsub\nsub\nb\nlnk\nsp ace\ntab\tx\n\xc3\xa9\n", try f.go(0, &.{ "--group-directories-first", "d" }));
}

test "the command line" {
    var f: Fixture = undefined;
    try f.init();
    defer f.deinit();
    try f.file("a", 0);
    _ = try f.go(2, &.{ "-C", "a" });
    _ = try f.go(2, &.{ "-x", "a" });
    _ = try f.go(2, &.{ "-Z", "a" });
    _ = try f.go(2, &.{ "--color", "a" });
    _ = try f.go(2, &.{ "--color=always", "a" });
    _ = try f.go(2, &.{ "--time-style=+%Y", "a" });
    _ = try f.go(2, &.{ "--sort=bogus", "a" });
    _ = try f.go(2, &.{ "--bogus", "a" });
    _ = try f.go(2, &.{"-w"});
    try testing.expectEqualStrings("a\n", try f.go(0, &.{ "--color=never", "a" }));
    try testing.expectEqualStrings("a\n", try f.go(0, &.{ "-1", "--", "a" }));
    try testing.expectEqualStrings("a\n", try f.go(0, &.{ "a", "-1" }));
    try testing.expectEqualStrings("a\n", try f.go(0, &.{ "-fkU", "a" }));
    // with no operand: the current directory
    try testing.expectEqualStrings("a\n", try f.go(0, &.{}));
}

test "ls's cases" {
    try @import("casetest.zig").run(@embedFile("testdata/ls.cases"), &run);
}
