//! The arrays of the shell (bash's indexed and associative arrays) as a data
//! structure that knows nothing of the shell: the variable table of sh_state.zig
//! holds a pointer to one in a `Var`, sh_vars.zig and sh_expand.zig use it.
//!
//! An indexed array is sparse: a list of (index, value) kept sorted by index
//! (any non-negative index; the shell resolves a negative subscript before it
//! asks). An associative array maps byte strings to values and keeps the order
//! the keys were first set in (bash's own order is that of its hash table and
//! is not reproduced).
//!
//! No fork, so no sharing problem between processes, but the shell's clones
//! (a subshell, `$( )`, a pipeline stage) see their parent's variables through
//! layers (sh_state.zig `VarScope`) and must not change the parent's array:
//! an array has an `owner`, the layer that may change it in place. Any other
//! layer copies it first (`clone`) and becomes the owner of the copy. A
//! `local` or a temporary assignment that hides an array clears the owner of
//! the one it saved, so that the saved array is never changed.
const std = @import("std");
const Allocator = std.mem.Allocator;

pub const Item = struct { idx: i64, val: []const u8 };

pub const Array = struct {
    assoc: bool = false,
    /// The layer (`*const VarScope`, kept untyped here) that may change this
    /// array in place; null: nobody (copy before writing).
    owner: ?*const anyopaque = null,
    /// Indexed: sorted by `idx`.
    items: std.ArrayList(Item) = .empty,
    /// Associative: key -> value, in the order the keys were first set.
    map: std.StringArrayHashMapUnmanaged([]const u8) = .empty,
    /// Declared (`declare -a x`) and never assigned: `declare -p` shows no value.
    bare: bool = false,

    pub fn count(a: *const Array) usize {
        return if (a.assoc) a.map.count() else a.items.items.len;
    }

    pub fn clone(a: *const Array, arena: Allocator) Allocator.Error!*Array {
        const c = try arena.create(Array);
        c.* = .{ .assoc = a.assoc, .bare = a.bare };
        if (a.assoc) {
            try c.map.ensureTotalCapacity(arena, a.map.count());
            var it = a.map.iterator();
            while (it.next()) |kv| c.map.putAssumeCapacity(kv.key_ptr.*, kv.value_ptr.*);
        } else {
            try c.items.appendSlice(arena, a.items.items);
        }
        return c;
    }

    /// Where `idx` is, or would be inserted, in the sorted list.
    fn lower(a: *const Array, idx: i64) usize {
        var lo: usize = 0;
        var hi: usize = a.items.items.len;
        while (lo < hi) {
            const mid = lo + (hi - lo) / 2;
            if (a.items.items[mid].idx < idx) lo = mid + 1 else hi = mid;
        }
        return lo;
    }

    pub fn getIdx(a: *const Array, idx: i64) ?[]const u8 {
        const p = a.lower(idx);
        if (p < a.items.items.len and a.items.items[p].idx == idx) return a.items.items[p].val;
        return null;
    }

    pub fn setIdx(a: *Array, arena: Allocator, idx: i64, val: []const u8) Allocator.Error!void {
        a.bare = false;
        const p = a.lower(idx);
        if (p < a.items.items.len and a.items.items[p].idx == idx) {
            a.items.items[p].val = val;
            return;
        }
        try a.items.insert(arena, p, .{ .idx = idx, .val = val });
    }

    pub fn unsetIdx(a: *Array, idx: i64) void {
        const p = a.lower(idx);
        if (p < a.items.items.len and a.items.items[p].idx == idx) _ = a.items.orderedRemove(p);
    }

    pub fn getKey(a: *const Array, key: []const u8) ?[]const u8 {
        return a.map.get(key);
    }

    pub fn setKey(a: *Array, arena: Allocator, key: []const u8, val: []const u8) Allocator.Error!void {
        a.bare = false;
        const gop = try a.map.getOrPut(arena, key);
        gop.value_ptr.* = val;
    }

    pub fn unsetKey(a: *Array, key: []const u8) void {
        _ = a.map.orderedRemove(key);
    }

    /// The largest index plus one (0 for an empty array): where `a+=(x)` puts x.
    pub fn nextIndex(a: *const Array) i64 {
        if (a.assoc or a.items.items.len == 0) return 0;
        return a.items.items[a.items.items.len - 1].idx + 1;
    }

    pub fn clear(a: *Array) void {
        a.items.clearRetainingCapacity();
        a.map.clearRetainingCapacity();
    }

    /// Element 0 of an indexed array, element "0" of an associative one.
    pub fn elem0(a: *const Array) ?[]const u8 {
        return if (a.assoc) a.map.get("0") else a.getIdx(0);
    }

    pub fn values(a: *const Array, arena: Allocator) Allocator.Error![]const []const u8 {
        const out = try arena.alloc([]const u8, a.count());
        if (a.assoc) {
            for (a.map.values(), 0..) |v, i| out[i] = v;
        } else {
            for (a.items.items, 0..) |it, i| out[i] = it.val;
        }
        return out;
    }

    /// The subscripts as text: decimal numbers, or the keys.
    pub fn keys(a: *const Array, arena: Allocator) Allocator.Error![]const []const u8 {
        const out = try arena.alloc([]const u8, a.count());
        if (a.assoc) {
            for (a.map.keys(), 0..) |k, i| out[i] = k;
        } else {
            for (a.items.items, 0..) |it, i| out[i] = try std.fmt.allocPrint(arena, "{d}", .{it.idx});
        }
        return out;
    }
};

/// A new empty array.
pub fn create(arena: Allocator, assoc: bool, owner: ?*const anyopaque) Allocator.Error!*Array {
    const a = try arena.create(Array);
    a.* = .{ .assoc = assoc, .owner = owner };
    return a;
}

test "indexed: sparse, sorted, replace, unset" {
    var arena_state: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const a = try create(arena, false, null);
    try a.setIdx(arena, 5, "five");
    try a.setIdx(arena, 1, "one");
    try a.setIdx(arena, 9, "nine");
    try a.setIdx(arena, 5, "FIVE");
    try std.testing.expectEqual(@as(usize, 3), a.count());
    try std.testing.expectEqualStrings("FIVE", a.getIdx(5).?);
    try std.testing.expect(a.getIdx(2) == null);
    try std.testing.expectEqual(@as(i64, 10), a.nextIndex());
    const ks = try a.keys(arena);
    try std.testing.expectEqualStrings("1", ks[0]);
    try std.testing.expectEqualStrings("9", ks[2]);
    a.unsetIdx(5);
    try std.testing.expectEqual(@as(usize, 2), a.count());
    const c = try a.clone(arena);
    try c.setIdx(arena, 1, "uno");
    try std.testing.expectEqualStrings("one", a.getIdx(1).?);
}

test "associative: insertion order, unset" {
    var arena_state: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const a = try create(arena, true, null);
    try a.setKey(arena, "b", "2");
    try a.setKey(arena, "a", "1");
    try a.setKey(arena, "b", "3");
    const ks = try a.keys(arena);
    try std.testing.expectEqualStrings("b", ks[0]);
    try std.testing.expectEqualStrings("3", a.getKey("b").?);
    a.unsetKey("b");
    try std.testing.expectEqual(@as(usize, 1), a.count());
    try std.testing.expect(a.getKey("b") == null);
}
