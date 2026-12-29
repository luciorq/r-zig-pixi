//! tsort: topological sort (POSIX.1-2024 tsort). The input is pairs of
//! names separated by blanks or newlines; a pair `a b` says a comes
//! before b. One operand (a file; `-` or none is stdin); no options.
//!
//! POSIX leaves the order of unrelated nodes open; this follows the
//! reference tool, found by experiment:
//!   * the nodes without predecessors start a queue, in byte order;
//!   * the first node of the queue is written, and each of its successors
//!     (in the reverse of the order their edges were read; a repeated pair
//!     is a repeated edge) loses one predecessor and joins the end of the
//!     queue when it has none left;
//!   * a name paired with itself is a node and no edge.
//! When the queue is empty and nodes are left, the input has a loop: the
//! nodes not yet written are searched depth first, in byte order, edges
//! in input order, until an edge goes back to a node of the current path;
//! that cycle is named on stderr (`tsort: FILE: input contains a loop:`
//! and a line `tsort: NAME` for each), that edge is dropped, and the
//! sort goes on. The status is then 1, the output still has every node.
//! An odd number of names is an error (status 1) before any output.
const std = @import("std");
const mem = std.mem;
const applet = @import("applet.zig");
const opts = @import("opts.zig");

fn isSpace(c: u8) bool {
    return c == ' ' or (c >= '\t' and c <= '\r');
}

fn byName(names: []const []const u8, a: u32, b: u32) bool {
    return mem.order(u8, names[a], names[b]) == .lt;
}

pub fn run(ctx: *applet.Ctx, args: []const []const u8) anyerror!u8 {
    var p: opts.Parser = .{ .args = args };
    while (p.next(ctx.arena) catch |e| return p.report(ctx, e)) |_| {}
    const operands = p.rest();
    if (operands.len > 1) return ctx.usage("extra operand '{s}'", .{operands[1]});
    const file: []const u8 = if (operands.len == 1) operands[0] else "-";
    const data = ctx.readAll(file) catch |err| return ctx.fail("{s}: {s}", .{ file, applet.errText(err) });

    var ids: std.StringHashMapUnmanaged(u32) = .empty;
    var names: std.ArrayList([]const u8) = .empty;
    var succ: std.ArrayList(std.ArrayList(u32)) = .empty;
    var indeg: std.ArrayList(u32) = .empty;
    var pending: ?u32 = null;
    var tokens: usize = 0;
    var i: usize = 0;
    while (i < data.len) {
        while (i < data.len and isSpace(data[i])) i += 1;
        if (i == data.len) break;
        const start = i;
        while (i < data.len and !isSpace(data[i])) i += 1;
        const name = data[start..i];
        tokens += 1;
        const gop = try ids.getOrPut(ctx.arena, name);
        if (!gop.found_existing) {
            gop.value_ptr.* = @intCast(names.items.len);
            try names.append(ctx.arena, name);
            try succ.append(ctx.arena, .empty);
            try indeg.append(ctx.arena, 0);
        }
        const id = gop.value_ptr.*;
        if (pending) |from| {
            if (from != id) {
                try succ.items[from].append(ctx.arena, id);
                indeg.items[id] += 1;
            }
            pending = null;
        } else pending = id;
    }
    if (tokens % 2 != 0) return ctx.fail("{s}: input contains an odd number of tokens", .{file});

    const n = names.items.len;
    const sorted = try ctx.arena.alloc(u32, n);
    for (sorted, 0..) |*s, k| s.* = @intCast(k);
    mem.sort(u32, sorted, names.items, byName);

    var queue: std.ArrayList(u32) = .empty;
    for (sorted) |v| if (indeg.items[v] == 0) try queue.append(ctx.arena, v);
    var head: usize = 0;
    const done = try ctx.arena.alloc(bool, n);
    @memset(done, false);
    const color = try ctx.arena.alloc(u8, n);
    var stack: std.ArrayList(struct { node: u32, next: usize }) = .empty;
    var status: u8 = 0;
    var written: usize = 0;
    while (true) {
        while (head < queue.items.len) {
            const v = queue.items[head];
            head += 1;
            done[v] = true;
            written += 1;
            try ctx.out.writeAll(names.items[v]);
            try ctx.out.writeByte('\n');
            var k = succ.items[v].items.len;
            while (k > 0) {
                k -= 1;
                const w = succ.items[v].items[k];
                indeg.items[w] -= 1;
                if (indeg.items[w] == 0) try queue.append(ctx.arena, w);
            }
        }
        if (written == n) break;
        // Stuck: find a cycle among the nodes not yet written.
        status = 1;
        @memset(color, 0);
        var found = false;
        search: for (sorted) |s| {
            if (done[s] or color[s] != 0) continue;
            stack.clearRetainingCapacity();
            try stack.append(ctx.arena, .{ .node = s, .next = 0 });
            color[s] = 1;
            while (stack.items.len > 0) {
                const top = &stack.items[stack.items.len - 1];
                const edges = succ.items[top.node].items;
                if (top.next >= edges.len) {
                    color[top.node] = 2;
                    _ = stack.pop();
                    continue;
                }
                const w = edges[top.next];
                top.next += 1;
                if (done[w] or color[w] == 2) continue;
                if (color[w] == 0) {
                    color[w] = 1;
                    try stack.append(ctx.arena, .{ .node = w, .next = 0 });
                    continue;
                }
                // w is on the path: a cycle from w to the top.
                ctx.warn("{s}: input contains a loop:", .{file});
                var at: usize = stack.items.len;
                while (stack.items[at - 1].node != w) at -= 1;
                for (stack.items[at - 1 ..]) |e| ctx.warn("{s}", .{names.items[e.node]});
                _ = succ.items[top.node].orderedRemove(top.next - 1);
                indeg.items[w] -= 1;
                if (indeg.items[w] == 0) try queue.append(ctx.arena, w);
                found = true;
                break :search;
            }
        }
        if (!found) {
            // Cannot happen: every node left has a predecessor left.
            for (sorted) |v| if (!done[v]) {
                try ctx.out.print("{s}\n", .{names.items[v]});
            };
            break;
        }
    }
    return status;
}

test "tsort's cases" {
    try @import("casetest.zig").run(@embedFile("testdata/tsort.cases"), &run);
}
