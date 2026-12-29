//! `select NAME in WORDS; do ...; done` of bash: the words are numbered in a menu on
//! standard error, PS3 (default `#? `) is the prompt, one line is read from standard
//! input (the shell's descriptor 0) and becomes REPLY; a number from 1 to the count
//! sets NAME to that word and runs the body, any other reply sets NAME to nothing and
//! runs the body anyway (bash does), an empty reply shows the menu again and asks
//! again. The loop ends at `break` (status 0 as `break` gives) or at the end of the
//! input (a newline on standard error, status 1). With no `in` the words are `"$@"`; no
//! words at all end the loop at once.
//!
//! The menu is laid out as bash does: COLUMNS (default 80) divided by the width of the
//! longest entry plus its number and four gives the columns, filled down the rows, the numbers
//! right-aligned, the columns apart by tabs and spaces. A reply is read to its newline
//! (no escapes); standard input being a buffer (here-document, pipe) or a file makes
//! no difference, there is no terminal to wait for. DEBUG runs before each prompt.
const std = @import("std");
const Io = std.Io;
const parse = @import("sh_parse.zig");
const state = @import("sh_state.zig");
const exec = @import("sh_exec.zig");
const expand = @import("sh_expand.zig");
const strap = @import("sh_trap.zig");
const Shell = state.Shell;

fn digits(n: usize) usize {
    var d: usize = 1;
    var v = n;
    while (v >= 10) : (v /= 10) d += 1;
    return d;
}

fn pad(w: *Io.Writer, from: usize, to: usize) anyerror!void {
    var pos = from;
    while ((pos / 8 + 1) * 8 <= to) {
        try w.writeByte('\t');
        pos = (pos / 8 + 1) * 8;
    }
    while (pos < to) : (pos += 1) try w.writeByte(' ');
}

/// The menu on standard error.
pub fn menu(sh: *Shell, items: []const []const u8) anyerror!void {
    const w = sh.writer(2);
    const count = items.len;
    var longest: usize = 0;
    for (items) |it| longest = @max(longest, it.len);
    const idx_len = digits(count);
    const max_elem = longest + idx_len + 2;
    const columns: usize = if (sh.getVar("COLUMNS")) |c| (std.fmt.parseInt(usize, std.mem.trim(u8, c, " "), 10) catch 80) else 80;
    const col_width = max_elem + 2;
    var cols = @max(1, columns / col_width);
    var rows = (count + cols - 1) / cols;
    cols = (count + rows - 1) / rows;
    if (rows == 1) {
        rows = cols;
        cols = 1;
    }
    const first_len = digits(rows);
    var row: usize = 0;
    while (row < rows) : (row += 1) {
        var pos: usize = 0;
        var col: usize = 0;
        while (col < cols) : (col += 1) {
            const idx = row + col * rows;
            if (idx >= count) break;
            const width = if (col == 0) first_len else idx_len;
            const ns = try std.fmt.allocPrint(sh.g.arena, "{d}", .{idx + 1});
            const fill = if (width > ns.len) width - ns.len else 0;
            try w.splatByteAll(' ', fill);
            try w.writeAll(ns);
            try w.writeAll(") ");
            try w.writeAll(items[idx]);
            pos += fill + ns.len + 2 + items[idx].len;
            if (row + (col + 1) * rows >= count) break;
            try pad(w, pos, (col + 1) * col_width);
            pos = (col + 1) * col_width;
        }
        try w.writeByte('\n');
    }
}

pub fn run(sh: *Shell, cmd: *const parse.Command, f: parse.For) anyerror!u8 {
    const items: []const []const u8 = if (f.words) |ws| try expand.expandArgs(sh, ws) else sh.params;
    sh.lineno = cmd.line;
    if (items.len == 0) {
        sh.status = 0;
        return 0;
    }
    sh.loop_depth += 1;
    defer sh.loop_depth -= 1;
    var show = true;
    while (true) {
        try strap.debug(sh, cmd);
        if (show) try menu(sh, items);
        show = false;
        const prompt = sh.getVar("PS3") orelse "#? ";
        const err = sh.writer(2);
        try err.writeAll(prompt);
        sh.g.flushAll();
        const line_opt = sh.reader(0).takeDelimiter('\n') catch null;
        const line = line_opt orelse {
            // bash writes the newline that ends the prompt line to standard output
            try sh.writer(1).writeByte('\n');
            sh.status = 1;
            return 1;
        };
        const reply = try sh.g.arena.dupe(u8, line);
        sh.setVar("REPLY", reply) catch {};
        if (reply.len == 0) {
            show = true;
            continue;
        }
        var chosen: []const u8 = "";
        const t = std.mem.trim(u8, reply, " \t");
        if (std.fmt.parseInt(usize, t, 10)) |n| {
            if (n >= 1 and n <= items.len) chosen = items[n - 1];
        } else |_| {}
        sh.setVar(f.name, chosen) catch {};
        _ = exec.runList(sh, f.body) catch |e| switch (try exec.loopFlow(sh, e)) {
            .brk => return 0,
            .cont => continue,
        };
    }
}
