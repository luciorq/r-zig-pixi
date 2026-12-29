//! bash's `read`, in the forms dash has not: `read` with no name (the line goes to
//! REPLY, with its blanks), `-a ARRAY`, `-d DELIM` (an empty one is NUL), `-n N`
//! and `-N N` (at most, and exactly, N bytes), `-t TIMEOUT` and `-s` and `-e` and
//! `-i TEXT` (accepted: the shell has no terminal and never waits), `-u FD`, `-p
//! PROMPT` (not shown: nothing is interactive) and `-r`. A name may be an element,
//! `a[i]`. The status is 0 when a delimiter (or N bytes) ended the read, 1 at the
//! end of the input (the text read is still assigned), 2 for a bad option.
//!
//! sh_builtin.zig `read` calls this when the shell is bash, or when the arguments
//! are ones that dash rejects (no names, an option other than `-r` and `-p`).
const std = @import("std");
const Allocator = std.mem.Allocator;
const state = @import("sh_state.zig");
const vars = @import("sh_vars.zig");
const Shell = state.Shell;

fn isIfs(ifs: []const u8, c: u8) bool {
    return std.mem.indexOfScalar(u8, ifs, c) != null;
}

fn isIfsWs(ifs: []const u8, c: u8) bool {
    return (c == ' ' or c == '\t' or c == '\n') and isIfs(ifs, c);
}

/// Whether `args` are a `read` that dash does not have.
pub fn needsBash(args: []const []const u8) bool {
    var i: usize = 0;
    while (i < args.len and args[i].len > 1 and args[i][0] == '-') : (i += 1) {
        if (std.mem.eql(u8, args[i], "--")) {
            i += 1;
            break;
        }
        for (args[i][1..]) |c| if (c != 'r' and c != 'p') return true;
        if (std.mem.indexOfScalar(u8, args[i], 'p') != null) i += 1;
    }
    return i >= args.len;
}

fn bad(sh: *Shell, name: []const u8, comptime fmt: []const u8, args: anytype) u8 {
    sh.say("{s}: " ++ fmt, .{name} ++ args);
    return 2;
}

pub fn run(sh: *Shell, args: []const []const u8, name: []const u8) anyerror!u8 {
    const arena = sh.g.arena;
    var raw = false;
    var delim: ?u8 = '\n';
    var max: usize = 0;
    var exact = false;
    var fd: usize = 0;
    var array: ?[]const u8 = null;
    var timeout0 = false;
    var i: usize = 0;
    while (i < args.len and args[i].len > 1 and args[i][0] == '-') : (i += 1) {
        const a = args[i];
        if (std.mem.eql(u8, a, "--")) {
            i += 1;
            break;
        }
        var k: usize = 1;
        while (k < a.len) : (k += 1) {
            const c = a[k];
            switch (c) {
                'r' => raw = true,
                's', 'e' => {},
                'a', 'd', 'n', 'N', 'p', 't', 'u', 'i' => {
                    var optarg: []const u8 = a[k + 1 ..];
                    if (optarg.len == 0) {
                        i += 1;
                        if (i >= args.len) return bad(sh, name, "-{c}: option requires an argument", .{c});
                        optarg = args[i];
                    }
                    k = a.len;
                    switch (c) {
                        'a' => {
                            if (!state.isName(optarg)) {
                                sh.say("{s}: `{s}': not a valid identifier", .{ name, optarg });
                                return 1;
                            }
                            array = optarg;
                        },
                        'd' => delim = if (optarg.len > 0) optarg[0] else 0,
                        'n', 'N' => {
                            max = std.fmt.parseInt(usize, optarg, 10) catch return bad(sh, name, "{s}: invalid number", .{optarg});
                            exact = c == 'N';
                        },
                        'u' => {
                            fd = std.fmt.parseInt(usize, optarg, 10) catch 99;
                            if (fd > 9) return bad(sh, name, "{s}: invalid file descriptor specification", .{optarg});
                        },
                        't' => {
                            const secs = std.fmt.parseFloat(f64, optarg) catch return bad(sh, name, "{s}: invalid timeout specification", .{optarg});
                            if (secs == 0) timeout0 = true;
                        },
                        else => {},
                    }
                },
                else => return bad(sh, name, "-{c}: invalid option", .{c}),
            }
        }
    }
    const names = args[i..];
    for (names) |n| {
        const ref = vars.splitRef(n) orelse {
            sh.say("{s}: `{s}': not a valid identifier", .{ name, n });
            return 1;
        };
        if (sh.varEntry(ref.name)) |e| if (e.v.readonly) {
            sh.say("{s}: {s}: readonly variable", .{ name, ref.name });
            return 1;
        };
    }
    if (array) |an| if (sh.varEntry(an)) |e| if (e.v.readonly) {
        sh.say("{s}: {s}: readonly variable", .{ name, an });
        return 1;
    };
    // `-t 0` asks whether input could be read: the shell never waits, so it can
    if (timeout0) return 0;
    const r = sh.reader(fd);
    var bytes: std.ArrayList(u8) = .empty;
    var esc: std.ArrayList(u8) = .empty;
    var got_delim = false;
    var reached = false;
    while (true) {
        const c = r.takeByte() catch break;
        if (!exact and delim != null and c == delim.?) {
            got_delim = true;
            break;
        }
        if (c == '\\' and !raw) {
            const d = r.takeByte() catch break;
            if (d == '\n') continue;
            try bytes.append(arena, d);
            try esc.append(arena, 1);
        } else {
            try bytes.append(arena, c);
            try esc.append(arena, 0);
        }
        if (max > 0 and bytes.items.len >= max) {
            reached = true;
            break;
        }
    }
    const ok = got_delim or reached;
    const line = bytes.items;
    const q = esc.items;
    if (array == null and names.len == 0) {
        try vars.assignTo(sh, "REPLY", null, line, false);
        return if (ok) 0 else 1;
    }
    if (exact and array == null) {
        // -N: the bytes as they are, no splitting
        for (names, 0..) |n, k| {
            const ref = vars.splitRef(n).?;
            try vars.assignTo(sh, ref.name, ref.sub, if (k == 0) line else "", false);
        }
        return if (ok) 0 else 1;
    }
    const ifs = sh.getVar("IFS") orelse " \t\n";
    var pos: usize = 0;
    while (pos < line.len and q[pos] == 0 and isIfsWs(ifs, line[pos])) pos += 1;
    if (array) |an| {
        var fields: std.ArrayList([]const u8) = .empty;
        while (pos < line.len) {
            var j = pos;
            while (j < line.len and !(q[j] == 0 and isIfs(ifs, line[j]))) j += 1;
            try fields.append(arena, line[pos..j]);
            pos = j;
            while (pos < line.len and q[pos] == 0 and isIfsWs(ifs, line[pos])) pos += 1;
            if (pos < line.len and q[pos] == 0 and isIfs(ifs, line[pos]) and !isIfsWs(ifs, line[pos])) {
                pos += 1;
                while (pos < line.len and q[pos] == 0 and isIfsWs(ifs, line[pos])) pos += 1;
            }
        }
        const ref = vars.splitRef(an).?;
        try vars.setList(sh, ref.name, fields.items);
        return if (ok) 0 else 1;
    }
    for (names, 0..) |n, k| {
        var value: []const u8 = "";
        if (k == names.len - 1) {
            var end = line.len;
            while (end > pos and q[end - 1] == 0 and isIfsWs(ifs, line[end - 1])) end -= 1;
            value = line[pos..end];
            // one field and its delimiter, the delimiter ending the line: the delimiter goes
            var j = pos;
            while (j < line.len and !(q[j] == 0 and isIfs(ifs, line[j]))) j += 1;
            if (j < line.len) {
                var e = j;
                while (e < line.len and q[e] == 0 and isIfsWs(ifs, line[e])) e += 1;
                if (e < line.len and q[e] == 0 and isIfs(ifs, line[e])) {
                    e += 1;
                    while (e < line.len and q[e] == 0 and isIfsWs(ifs, line[e])) e += 1;
                }
                if (e == line.len) value = line[pos..j];
            }
            pos = line.len;
        } else if (pos < line.len) {
            var j = pos;
            while (j < line.len and !(q[j] == 0 and isIfs(ifs, line[j]))) j += 1;
            value = line[pos..j];
            pos = j;
            if (pos < line.len) {
                while (pos < line.len and q[pos] == 0 and isIfsWs(ifs, line[pos])) pos += 1;
                if (pos < line.len and q[pos] == 0 and isIfs(ifs, line[pos]) and !isIfsWs(ifs, line[pos])) {
                    pos += 1;
                    while (pos < line.len and q[pos] == 0 and isIfsWs(ifs, line[pos])) pos += 1;
                }
            }
        }
        const ref = vars.splitRef(n).?;
        try vars.assignTo(sh, ref.name, ref.sub, value, false);
    }
    return if (ok) 0 else 1;
}
