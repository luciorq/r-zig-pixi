//! awk's interpreter: runs a parsed program (awk_parse.zig) over the
//! input. Values (awk_val.zig) are reference-counted, so a read of a
//! variable costs no copy and nothing grows without bound however long
//! the program runs. Records are split lazily, a changed field rebuilds
//! `$0` with the OFS of the moment of the change. Output to standard
//! output is buffered here and written to `ctx.out` when it is full, at
//! fflush(), before a command runs, and at the very end after the open
//! pipes are closed, which is the order gawk gives when its output is
//! not a terminal. `for (k in a)` lists the non-integer keys in the
//! order they were made and then the integer keys ascending.
//!
//! Commands, `getline < file` and the main input read through awk_io.zig:
//! a command's whole output is captured when it first runs, and what
//! `print | cmd` wrote is given to the command when it is closed (at
//! close() or at the end).
const std = @import("std");
const Io = std.Io;
const Allocator = std.mem.Allocator;
const applet = @import("applet.zig");
const parse = @import("awk_parse.zig");
const val = @import("awk_val.zig");
const fmt = @import("awk_fmt.zig");
const awk_re = @import("awk_re.zig");
const aio = @import("awk_io.zig");
const lex = @import("awk_lex.zig");
const regex = @import("regex.zig");
const date = @import("date.zig");
const tzinfo = @import("tzinfo.zig");

const V = parse.V;
const Expr = parse.Expr;
const Stmt = parse.Stmt;
const Str = val.Str;
const Val = val.Val;

const Entry = struct { key: *Str, v: Val };

const Array = struct {
    map: std.StringArrayHashMapUnmanaged(Entry) = .empty,
};

const Cell = union(enum) {
    uninit,
    v: Val,
    /// An array this cell made (and frees with its frame).
    arr: *Array,
    /// An array of the caller, shared.
    alias: *Array,
    /// A caller's cell that was not yet anything: a parameter passed
    /// before its use as scalar or array is known.
    ref: *Cell,
};

const Flow = enum { normal, brk, cont, ret };

pub const RunError = error{ Fatal, Exit, Next, NextFile, OutOfMemory, WriteFailed };

/// How much of the native stack a deeply recursive awk function may use:
/// the main thread of Linux and macOS has 8 MB; a Windows executable made by
/// zig reserves 16 MB (SizeOfStackReserve of rzig and rzig-test). Each keeps a
/// margin; 3 MB on Windows was too little for a debug build's frames (the
/// `deep recursion` case, d(200), failed in rzig-test on Windows).
const stack_budget: usize = if (@import("builtin").os.tag == .windows) 12 * 1024 * 1024 else 7 * 1024 * 1024;
const stdout_limit = 4096;

pub const Interp = struct {
    ctx: *applet.Ctx,
    pool: *val.Pool,
    gpa: Allocator,
    scratch: std.heap.ArenaAllocator,
    prog: *const parse.Program,
    globals: []Cell,
    gmap: std.StringHashMapUnmanaged(u32) = .empty,
    frame: []Cell = &.{},
    depth: u32 = 0,
    stack_base: usize = 0,
    line: u32 = 0,
    // the record
    rec: *Str = val.empty,
    rec_ok: bool = true,
    fields: std.ArrayList(Val) = .empty,
    nf: usize = 0,
    fields_ok: bool = true,
    split_fs: *Str = val.empty,
    split_para: bool = false,
    rebuild_ofs: *Str = val.empty,
    // streams
    obuf: std.ArrayList(u8) = .empty,
    outs: std.StringHashMapUnmanaged(*aio.Out) = .empty,
    ins: std.StringHashMapUnmanaged(*aio.Src) = .empty,
    stdin_src: ?*aio.Src = null,
    main_src: ?*aio.Src = null,
    argi: usize = 1,
    used_file: bool = false,
    recache: awk_re.Cache,
    // misc
    exit_code: u8 = 0,
    exiting: bool = false,
    retval: Val = .uninit,
    range_on: []bool,
    rng: u64 = 0,
    seed: f64 = 1,
    numbuf: [64]u8 = undefined,
    fmt_aw: Io.Writer.Allocating,
    origin: []const u8 = "cmd. line",
    extra_arg_warned: bool = false,
    zone_cache: ?tzinfo.Zone = null,

    pub fn init(ctx: *applet.Ctx, pool: *val.Pool, prog: *const parse.Program) !Interp {
        const gpa = pool.allocator();
        var it: Interp = .{
            .ctx = ctx,
            .pool = pool,
            .gpa = gpa,
            .scratch = .init(gpa),
            .prog = prog,
            .globals = try gpa.alloc(Cell, prog.global_names.len),
            .recache = .init(gpa),
            .range_on = try gpa.alloc(bool, prog.n_ranges),
            .fmt_aw = .init(gpa),
        };
        @memset(it.globals, .uninit);
        @memset(it.range_on, false);
        for (prog.global_names, 0..) |n, i| try it.gmap.put(gpa, n, @intCast(i));
        it.seedRng(1);
        return it;
    }

    // ---- errors ----

    fn fatal(it: *Interp, comptime f: []const u8, args: anytype) RunError {
        it.ctx.warn("{s}:{d}: fatal: " ++ f, .{ it.origin, it.line } ++ args);
        it.exit_code = 2;
        return error.Fatal;
    }

    fn warn(it: *Interp, comptime f: []const u8, args: anytype) void {
        it.ctx.warn("{s}:{d}: warning: " ++ f, .{ it.origin, it.line } ++ args);
    }

    // ---- small helpers ----

    fn sc(it: *Interp) Allocator {
        return it.scratch.allocator();
    }

    fn cellBytes(it: *Interp, idx: u32) []const u8 {
        switch (it.globals[idx]) {
            .v => |v| switch (v.tag) {
                .str, .strnum => return v.s.bytes(),
                .uninit => return "",
                .num => {
                    var w: Io.Writer = .fixed(&it.numbuf);
                    val.appendNum(&w, it.sc(), "%.6g", v.n) catch return "";
                    return w.buffered();
                },
            },
            else => return "",
        }
    }

    fn convfmt(it: *Interp) []const u8 {
        return it.cellBytes(V.CONVFMT);
    }

    /// A value as a string (one new reference), by CONVFMT.
    fn str(it: *Interp, v: Val) !*Str {
        return val.toStr(it.gpa, it.sc(), it.convfmt(), v);
    }

    /// A value as print writes it: numbers by OFMT.
    fn outStr(it: *Interp, v: Val) !*Str {
        return val.toStr(it.gpa, it.sc(), it.cellBytes(V.OFMT), v);
    }

    fn newStr(it: *Interp, bytes: []const u8) !*Str {
        return val.newStr(it.gpa, bytes);
    }

    fn strVal(it: *Interp, bytes: []const u8) !Val {
        return Val.str(try it.newStr(bytes));
    }

    fn setGlobal(it: *Interp, idx: u32, v: Val) void {
        const c = &it.globals[idx];
        if (c.* == .v) c.v.drop(it.gpa);
        c.* = .{ .v = v };
    }

    pub fn setGlobalStr(it: *Interp, idx: u32, text: []const u8) !void {
        it.setGlobal(idx, try it.strVal(text));
    }

    fn truth(it: *Interp, v: Val) bool {
        _ = it;
        return val.truthy(v);
    }

    // ---- arrays ----

    fn newArray(it: *Interp) !*Array {
        const a = try it.gpa.create(Array);
        a.* = .{};
        return a;
    }

    fn clearArray(it: *Interp, a: *Array) void {
        for (a.map.values()) |e| {
            val.release(it.gpa, e.key);
            e.v.drop(it.gpa);
        }
        a.map.clearRetainingCapacity();
    }

    fn freeArray(it: *Interp, a: *Array) void {
        it.clearArray(a);
        a.map.deinit(it.gpa);
        it.gpa.destroy(a);
    }

    fn deref(c: *Cell) *Cell {
        var x = c;
        while (x.* == .ref) x = x.ref;
        return x;
    }

    fn cellOf(it: *Interp, local: bool, idx: u32) *Cell {
        return if (local) &it.frame[idx] else &it.globals[idx];
    }

    fn arrayAt(it: *Interp, cell: *Cell, name_hint: []const u8) !*Array {
        const c = deref(cell);
        switch (c.*) {
            .arr => |a| return a,
            .alias => |a| return a,
            .uninit => {
                const a = try it.newArray();
                c.* = .{ .arr = a };
                return a;
            },
            .v => return it.fatal("attempt to use scalar `{s}' as an array", .{name_hint}),
            .ref => unreachable,
        }
    }

    fn nameOf(it: *Interp, r: parse.ArrRef) []const u8 {
        if (r.local) return "parameter";
        return it.prog.global_names[r.idx];
    }

    fn getArray(it: *Interp, r: parse.ArrRef) !*Array {
        return it.arrayAt(it.cellOf(r.local, r.idx), it.nameOf(r));
    }

    /// The entry for `key`, made (uninitialised) when absent.
    fn elem(it: *Interp, a: *Array, key: *Str) !*Entry {
        const gop = try a.map.getOrPut(it.gpa, key.bytes());
        if (!gop.found_existing) {
            val.retain(key);
            gop.value_ptr.* = .{ .key = key, .v = .uninit };
        }
        return gop.value_ptr;
    }

    fn arrayDelete(it: *Interp, a: *Array, key: []const u8) void {
        if (a.map.fetchSwapRemove(key)) |kv| {
            val.release(it.gpa, kv.value.key);
            kv.value.v.drop(it.gpa);
        }
    }

    /// The subscript string for `subs`, joined by SUBSEP.
    fn subscript(it: *Interp, subs: []*Expr) !*Str {
        if (subs.len == 1) {
            const v = try it.eval(subs[0]);
            defer v.drop(it.gpa);
            return it.str(v);
        }
        var parts: std.ArrayList(*Str) = .empty;
        defer {
            for (parts.items) |p| val.release(it.gpa, p);
            parts.deinit(it.gpa);
        }
        var total: usize = 0;
        for (subs) |e| {
            const v = try it.eval(e);
            defer v.drop(it.gpa);
            const s = try it.str(v);
            try parts.append(it.gpa, s);
            total += s.len;
        }
        const sep = it.cellBytes(V.SUBSEP);
        total += sep.len * (subs.len - 1);
        const out = try val.newStrUninit(it.gpa, total);
        const dst = @as([*]u8, @ptrCast(out)) + @sizeOf(Str);
        var o: usize = 0;
        for (parts.items, 0..) |p, i| {
            if (i > 0) {
                @memcpy(dst[o .. o + sep.len], sep);
                o += sep.len;
            }
            @memcpy(dst[o .. o + p.len], p.bytes());
            o += p.len;
        }
        return out;
    }

    // ---- the record ----

    fn setRecord(it: *Interp, text: *Str) void {
        val.release(it.gpa, it.rec);
        it.rec = text;
        it.rec_ok = true;
        it.dropFields();
        it.fields_ok = false;
        val.release(it.gpa, it.split_fs);
        const fs = it.globals[V.FS];
        it.split_fs = switch (fs) {
            .v => |v| blk: {
                if (v.tag == .str or v.tag == .strnum) {
                    val.retain(v.s);
                    break :blk v.s;
                }
                break :blk (it.newStr(it.cellBytes(V.FS)) catch val.empty);
            },
            else => blk: {
                break :blk val.empty;
            },
        };
        it.split_para = it.cellBytes(V.RS).len == 0;
    }

    fn dropFields(it: *Interp) void {
        for (it.fields.items) |f| f.drop(it.gpa);
        it.fields.clearRetainingCapacity();
        it.nf = 0;
    }

    const SplitMode = union(enum) { space, char: u8, chars, regex: *const regex.Regex };

    fn modeFor(it: *Interp, fs: []const u8) !SplitMode {
        if (fs.len == 1 and fs[0] == ' ') return .space;
        if (fs.len == 0) return .chars;
        if (fs.len == 1) return .{ .char = fs[0] };
        return .{ .regex = it.recache.get(fs) catch |e| return it.fatal("invalid FS regexp: {s}", .{regex.errorText(e)}) };
    }

    const Span = struct { s: usize, e: usize };

    fn splitSpans(it: *Interp, text: []const u8, mode: SplitMode, para: bool, out: *std.ArrayList(Span)) !void {
        const gpa = it.gpa;
        switch (mode) {
            .space => {
                var i: usize = 0;
                while (true) {
                    while (i < text.len and (text[i] == ' ' or text[i] == '\t' or text[i] == '\n')) i += 1;
                    if (i >= text.len) break;
                    const s = i;
                    while (i < text.len and !(text[i] == ' ' or text[i] == '\t' or text[i] == '\n')) i += 1;
                    try out.append(gpa, .{ .s = s, .e = i });
                }
            },
            .chars => for (0..text.len) |i| try out.append(gpa, .{ .s = i, .e = i + 1 }),
            .char => |c| {
                if (text.len == 0) return;
                var s: usize = 0;
                var i: usize = 0;
                while (i < text.len) : (i += 1) {
                    if (text[i] == c or (para and text[i] == '\n')) {
                        try out.append(gpa, .{ .s = s, .e = i });
                        s = i + 1;
                    }
                }
                try out.append(gpa, .{ .s = s, .e = text.len });
            },
            .regex => |re| {
                if (text.len == 0) return;
                var s: usize = 0;
                var from: usize = 0;
                while (from <= text.len) {
                    const m = try regex.search(re, it.sc(), text, from, .{});
                    var ms: usize = text.len + 1;
                    var me: usize = 0;
                    if (m) |mm| {
                        if (mm.span.end == mm.span.start) {
                            from = mm.span.start + 1;
                            if (!para) continue;
                        } else {
                            ms = mm.span.start;
                            me = mm.span.end;
                        }
                    }
                    if (para) {
                        if (std.mem.indexOfScalarPos(u8, text, s, '\n')) |nl| {
                            if (nl < ms) {
                                try out.append(gpa, .{ .s = s, .e = nl });
                                s = nl + 1;
                                from = @max(from, s);
                                continue;
                            }
                        }
                    }
                    if (ms > text.len) break;
                    try out.append(gpa, .{ .s = s, .e = ms });
                    s = me;
                    from = me;
                }
                try out.append(gpa, .{ .s = s, .e = text.len });
            },
        }
    }

    fn ensureFields(it: *Interp) !void {
        if (it.fields_ok) return;
        it.fields_ok = true;
        const text = it.rec.bytes();
        const mode = try it.modeFor(it.split_fs.bytes());
        var spans: std.ArrayList(Span) = .empty;
        defer spans.deinit(it.gpa);
        try it.splitSpans(text, mode, it.split_para, &spans);
        for (spans.items) |sp| {
            const s = try it.newStr(text[sp.s..sp.e]);
            try it.fields.append(it.gpa, val.strnum(s));
        }
        it.nf = it.fields.items.len;
    }

    fn rebuild(it: *Interp) !void {
        if (it.rec_ok) return;
        var list: std.ArrayList(u8) = .empty;
        defer list.deinit(it.gpa);
        const ofs = it.rebuild_ofs.bytes();
        for (it.fields.items, 0..) |f, i| {
            if (i > 0) try list.appendSlice(it.gpa, ofs);
            const s = try it.str(f);
            defer val.release(it.gpa, s);
            try list.appendSlice(it.gpa, s.bytes());
        }
        const new = try it.newStr(list.items);
        val.release(it.gpa, it.rec);
        it.rec = new;
        it.rec_ok = true;
    }

    fn recStr(it: *Interp) !*Str {
        try it.rebuild();
        return it.rec;
    }

    fn fieldIndex(it: *Interp, v: Val) !usize {
        const n = val.toNum(v);
        if (std.math.isNan(n) or n < 0) return it.fatal("attempt to access field {d}", .{@as(i64, @intFromFloat(std.math.clamp(@trunc(n), -1e15, 1e15)))});
        return @intFromFloat(@min(n, 1e18));
    }

    fn getField(it: *Interp, i: usize) !Val {
        if (i == 0) {
            const r = try it.recStr();
            val.retain(r);
            return val.strnum(r);
        }
        try it.ensureFields();
        if (i > it.nf) return .{ .tag = .str };
        return it.fields.items[i - 1].dup();
    }

    fn noteOfs(it: *Interp) !void {
        val.release(it.gpa, it.rebuild_ofs);
        it.rebuild_ofs = try it.newStr(it.cellBytes(V.OFS));
    }

    /// Takes `v`.
    fn setField(it: *Interp, i: usize, v: Val) !void {
        if (i == 0) {
            defer v.drop(it.gpa);
            const s = try it.str(v);
            it.setRecord(s);
            return;
        }
        try it.ensureFields();
        if (i > 1 << 24) return it.fatal("field index {d} is too large", .{i});
        while (it.fields.items.len < i) try it.fields.append(it.gpa, .{ .tag = .str });
        it.nf = it.fields.items.len;
        const slot = &it.fields.items[i - 1];
        slot.drop(it.gpa);
        slot.* = v;
        it.rec_ok = false;
        try it.noteOfs();
    }

    fn setNF(it: *Interp, v: Val) !void {
        defer v.drop(it.gpa);
        try it.ensureFields();
        const n = val.toNum(v);
        if (std.math.isNan(n) or n < 0) return it.fatal("NF set to negative value", .{});
        if (n > 1 << 24) return it.fatal("NF set to too large a value", .{});
        const want: usize = @intFromFloat(n);
        while (it.fields.items.len > want) it.fields.pop().?.drop(it.gpa);
        while (it.fields.items.len < want) try it.fields.append(it.gpa, .{ .tag = .str });
        it.nf = want;
        it.rec_ok = false;
        try it.noteOfs();
    }

    // ---- variables and lvalues ----

    const Lv = union(enum) {
        cell: *Cell,
        field: usize,
        elem: struct { arr: *Array, key: *Str },
    };

    fn resolveLv(it: *Interp, e: *const Expr) !Lv {
        switch (e.*) {
            .var_g => |i| return .{ .cell = &it.globals[i] },
            .var_l => |i| return .{ .cell = &it.frame[i] },
            .field => |ie| {
                const iv = try it.eval(ie);
                defer iv.drop(it.gpa);
                return .{ .field = try it.fieldIndex(iv) };
            },
            .index => |ix| {
                const a = try it.getArray(ix.arr);
                const key = try it.subscript(ix.subs);
                return .{ .elem = .{ .arr = a, .key = key } };
            },
            else => return it.fatal("assignment to a non-variable", .{}),
        }
    }

    fn lvRelease(it: *Interp, lv: Lv) void {
        if (lv == .elem) val.release(it.gpa, lv.elem.key);
    }

    fn readCell(it: *Interp, cell: *Cell) !Val {
        if (cell == &it.globals[V.NF]) {
            try it.ensureFields();
            return Val.num(@floatFromInt(it.nf));
        }
        const c = deref(cell);
        switch (c.*) {
            .uninit => return .uninit,
            .v => |v| return v.dup(),
            .arr, .alias => return it.fatal("attempt to use array in a scalar context", .{}),
            .ref => unreachable,
        }
    }

    fn lvRead(it: *Interp, lv: Lv) !Val {
        switch (lv) {
            .cell => |c| return it.readCell(c),
            .field => |i| return it.getField(i),
            .elem => |x| {
                const ent = try it.elem(x.arr, x.key);
                return ent.v.dup();
            },
        }
    }

    /// Stores `v` (taken).
    fn lvWrite(it: *Interp, lv: Lv, v: Val) !void {
        switch (lv) {
            .cell => |c| {
                if (c == &it.globals[V.NF]) return it.setNF(v);
                switch (c.*) {
                    .v => |old| old.drop(it.gpa),
                    .arr, .alias => {
                        v.drop(it.gpa);
                        return it.fatal("attempt to use array in a scalar context", .{});
                    },
                    .ref => |r| {
                        // a parameter passed uninitialised, now given a value of its own
                        _ = r;
                    },
                    .uninit => {},
                }
                c.* = .{ .v = v };
            },
            .field => |i| return it.setField(i, v),
            .elem => |x| {
                const ent = try it.elem(x.arr, x.key);
                ent.v.drop(it.gpa);
                ent.v = v;
            },
        }
    }

    noinline fn evalVar(it: *Interp, e: *const Expr) !Val {
        return switch (e.*) {
            .var_g => |i| it.readCell(&it.globals[i]),
            .var_l => |i| it.readCell(&it.frame[i]),
            else => unreachable,
        };
    }

    // ---- evaluation ----

    fn num(n: f64) Val {
        return Val.num(n);
    }

    fn boolVal(b: bool) Val {
        return Val.num(if (b) 1 else 0);
    }

    fn arith(it: *Interp, op: parse.ArOp, a: f64, b: f64) !f64 {
        return val.madeNan(try it.arithRaw(op, a, b), a, b);
    }

    fn arithRaw(it: *Interp, op: parse.ArOp, a: f64, b: f64) !f64 {
        switch (op) {
            .add => return a + b,
            .sub => return a - b,
            .mul => return a * b,
            .div => {
                if (b == 0) return it.divZero("");
                return a / b;
            },
            .mod => {
                if (b == 0) return it.divZero(" in `%'");
                return @rem(a, b);
            },
            .pow => return val.power(a, b),
        }
    }

    fn divZero(it: *Interp, comptime what: []const u8) RunError {
        return it.fatal("division by zero attempted" ++ what, .{});
    }

    pub fn eval(it: *Interp, e: *const Expr) anyerror!Val {
        switch (e.*) {
            .num => |n| return Val.num(n),
            .str => |s| return Val.str(s),
            .regex => |lit| {
                const r = try it.recStr();
                return boolVal(try it.matches(&lit.re, r.bytes()));
            },
            .var_g, .var_l => return it.evalVar(e),
            .field => |ie| {
                const iv = try it.eval(ie);
                defer iv.drop(it.gpa);
                return it.getField(try it.fieldIndex(iv));
            },
            .index => |ix| return it.evalIndex(ix),
            .assign => |a| return it.evalAssign(a),
            .cond => |c| {
                const cv = try it.eval(c.c);
                const t = val.truthy(cv);
                cv.drop(it.gpa);
                return it.eval(if (t) c.t else c.f);
            },
            .and_ => |p| {
                const l = try it.eval(p.l);
                const lt = val.truthy(l);
                l.drop(it.gpa);
                if (!lt) return num(0);
                const r = try it.eval(p.r);
                defer r.drop(it.gpa);
                return boolVal(val.truthy(r));
            },
            .or_ => |p| {
                const l = try it.eval(p.l);
                const lt = val.truthy(l);
                l.drop(it.gpa);
                if (lt) return num(1);
                const r = try it.eval(p.r);
                defer r.drop(it.gpa);
                return boolVal(val.truthy(r));
            },
            .not => |x| {
                const v = try it.eval(x);
                defer v.drop(it.gpa);
                return boolVal(!val.truthy(v));
            },
            .neg => |x| {
                const v = try it.eval(x);
                defer v.drop(it.gpa);
                return num(-val.toNum(v));
            },
            .pos => |x| {
                const v = try it.eval(x);
                defer v.drop(it.gpa);
                return num(val.toNum(v));
            },
            .arith => |a| {
                const l = try it.eval(a.l);
                defer l.drop(it.gpa);
                const r = try it.eval(a.r);
                defer r.drop(it.gpa);
                return num(try it.arith(a.op, val.toNum(l), val.toNum(r)));
            },
            .concat => |p| return it.evalConcat(p),
            .cmp => |c| return it.evalCmp(c),
            .match => |m| return it.evalMatch(m),
            .in_ => |i| return it.evalIn(i),
            .incdec => |x| return it.evalIncDec(x),
            .call => |c| return it.callFunc(c),
            .builtin => |b| return it.builtin(b),
            .getline => |g| return it.getline(g),
            .group => return it.fatal("syntax error: unexpected parenthesised list", .{}),
        }
    }

    /// `x = x expr`, where x holds a string nobody else holds: appended
    /// in place, so a loop that builds a string is not quadratic.
    noinline fn evalConcat(it: *Interp, p: Expr.Pair) !Val {
        const l = try it.eval(p.l);
        defer l.drop(it.gpa);
        const r = try it.eval(p.r);
        defer r.drop(it.gpa);
        const ls = try it.str(l);
        defer val.release(it.gpa, ls);
        const rs = try it.str(r);
        defer val.release(it.gpa, rs);
        if (rs.len == 0) {
            val.retain(ls);
            return Val.str(ls);
        }
        if (ls.len == 0) {
            val.retain(rs);
            return Val.str(rs);
        }
        const out = try val.newStrUninit(it.gpa, ls.len + rs.len);
        const dst = @as([*]u8, @ptrCast(out)) + @sizeOf(Str);
        @memcpy(dst[0..ls.len], ls.bytes());
        @memcpy(dst[ls.len .. ls.len + rs.len], rs.bytes());
        return Val.str(out);
    }

    noinline fn evalIncDec(it: *Interp, x: Expr.IncDec) !Val {
        const lv = try it.resolveLv(x.lhs);
        defer it.lvRelease(lv);
        const old = try it.lvRead(lv);
        const n = val.toNum(old);
        old.drop(it.gpa);
        try it.lvWrite(lv, num(n + x.delta));
        return num(if (x.post) n else n + x.delta);
    }

    noinline fn evalIn(it: *Interp, i: Expr.In) !Val {
        const a = try it.getArray(i.arr);
        const key = try it.subscript(i.subs);
        defer val.release(it.gpa, key);
        return boolVal(a.map.contains(key.bytes()));
    }

    noinline fn evalIndex(it: *Interp, ix: Expr.Index) !Val {
        const a = try it.getArray(ix.arr);
        const key = try it.subscript(ix.subs);
        defer val.release(it.gpa, key);
        const ent = try it.elem(a, key);
        return ent.v.dup();
    }

    noinline fn evalMatch(it: *Interp, m: Expr.Match) !Val {
        const l = try it.eval(m.l);
        defer l.drop(it.gpa);
        const ls = try it.str(l);
        defer val.release(it.gpa, ls);
        const re = try it.regexOf(m.r);
        return boolVal((try it.matches(re, ls.bytes())) != m.negate);
    }

    noinline fn evalCmp(it: *Interp, c: Expr.Cmp) !Val {
        const l = try it.eval(c.l);
        defer l.drop(it.gpa);
        const r = try it.eval(c.r);
        defer r.drop(it.gpa);
        const o = try val.compare(it.gpa, it.sc(), it.convfmt(), l, r);
        return boolVal(switch (c.op) {
            .lt => o == .lt,
            .le => o == .lt or o == .eq,
            .eq => o == .eq,
            .ne => o != .eq,
            .gt => o == .gt,
            .ge => o == .gt or o == .eq,
        });
    }

    noinline fn tryAppend(it: *Interp, a: Expr.Assign) !?Val {
        if (a.rhs.* != .concat) return null;
        // `x = x a b c` is concat(concat(concat(x, a), b), c): collect the
        // operands after the leftmost one, last first
        var ops: [16]*const Expr = undefined;
        var n: usize = 0;
        var left: *const Expr = a.rhs;
        while (left.* == .concat) {
            if (n == ops.len) return null;
            ops[n] = left.concat.r;
            n += 1;
            left = left.concat.l;
        }
        const cell: *Cell = switch (a.lhs.*) {
            .var_g => |i| blk: {
                if (i == V.NF) return null;
                if (left.* != .var_g or left.var_g != i) return null;
                break :blk &it.globals[i];
            },
            .var_l => |i| blk: {
                if (left.* != .var_l or left.var_l != i) return null;
                break :blk &it.frame[i];
            },
            else => return null,
        };
        const c = deref(cell);
        if (c.* != .v or c.v.tag != .str) return null;
        // x's value is read first: hold it while the operands run, so an
        // operand that assigns to x cannot change what is appended to
        const old = c.v.s;
        val.retain(old);
        var old_held = true;
        defer if (old_held) val.release(it.gpa, old);
        var rs: [16]*Str = undefined;
        var got: usize = 0;
        defer for (rs[0..got]) |x| val.release(it.gpa, x);
        var k = n;
        while (k > 0) {
            k -= 1;
            const r = try it.eval(ops[k]);
            defer r.drop(it.gpa);
            rs[got] = try it.str(r);
            got += 1;
        }
        const c2 = deref(cell);
        if (c2.* != .v or c2.v.tag != .str or c2.v.s != old) {
            // an operand changed the variable: join onto the value it had
            var joined = try val.newStr(it.gpa, old.bytes());
            for (rs[0..got]) |x| joined = try val.appendTo(it.gpa, joined, x.bytes());
            return try it.assignVar(a.lhs, Val.str(joined));
        }
        val.release(it.gpa, old);
        old_held = false;
        for (rs[0..got]) |x| c2.v.s = try val.appendTo(it.gpa, c2.v.s, x.bytes());
        return c2.v.dup();
    }

    noinline fn assignVar(it: *Interp, lhs: *const Expr, v: Val) !Val {
        const lv = try it.resolveLv(lhs);
        defer it.lvRelease(lv);
        try it.lvWrite(lv, v.dup());
        return v;
    }

    noinline fn evalAssign(it: *Interp, a: Expr.Assign) !Val {
        if (a.op == null) {
            if (try it.tryAppend(a)) |v| return v;
            const r = try it.eval(a.rhs);
            const lv = try it.resolveLv(a.lhs);
            defer it.lvRelease(lv);
            // a record is not a number: keep what was read from input as it is
            try it.lvWrite(lv, r.dup());
            return r;
        }
        const lv = try it.resolveLv(a.lhs);
        defer it.lvRelease(lv);
        const r = try it.eval(a.rhs);
        defer r.drop(it.gpa);
        const old = try it.lvRead(lv);
        const res = try it.arith(a.op.?, val.toNum(old), val.toNum(r));
        old.drop(it.gpa);
        try it.lvWrite(lv, num(res));
        return num(res);
    }

    fn matches(it: *Interp, re: *const regex.Regex, text: []const u8) !bool {
        defer _ = it.scratch.reset(.retain_capacity);
        return (try regex.search(re, it.sc(), text, 0, .{})) != null;
    }

    /// The regex an expression stands for: a literal, or the value's text
    /// as a regular expression.
    noinline fn regexOf(it: *Interp, e: *const Expr) !*const regex.Regex {
        if (e.* == .regex) return &e.regex.re;
        const v = try it.eval(e);
        defer v.drop(it.gpa);
        const s = try it.str(v);
        defer val.release(it.gpa, s);
        return it.recache.get(s.bytes()) catch |err| return it.fatal("invalid regexp: {s}: /{s}/", .{ regex.errorText(err), s.bytes() });
    }

    // ---- functions ----

    noinline fn callFunc(it: *Interp, c: Expr.Call) !Val {
        const f = &it.prog.funcs[c.func];
        var marker: u8 = 0;
        const here = @intFromPtr(&marker);
        if (it.stack_base == 0) it.stack_base = here;
        if (it.stack_base > here and it.stack_base - here > stack_budget) return it.fatal("function call nesting too deep", .{});
        const nloc = f.nparams;
        const frame = try it.gpa.alloc(Cell, @max(nloc, 1));
        @memset(frame, .uninit);
        defer {
            for (frame[0..nloc]) |*cell| switch (cell.*) {
                .v => |x| x.drop(it.gpa),
                .arr => |a| it.freeArray(a),
                else => {},
            };
            it.gpa.free(frame);
        }
        if (c.args.len > nloc and !it.extra_arg_warned) {
            it.extra_arg_warned = true;
            it.warn("function `{s}' called with more arguments than declared", .{f.name});
        }
        for (c.args, 0..) |arg, i| {
            if (i >= nloc) {
                const v = try it.eval(arg);
                v.drop(it.gpa);
                continue;
            }
            const cellp: ?*Cell = switch (arg.*) {
                .var_g => |gi| if (gi == V.NF) null else &it.globals[gi],
                .var_l => |li| &it.frame[li],
                else => null,
            };
            if (cellp) |cp| {
                const d = deref(cp);
                switch (d.*) {
                    .arr => |a| frame[i] = .{ .alias = a },
                    .alias => |a| frame[i] = .{ .alias = a },
                    .uninit => frame[i] = .{ .ref = d },
                    .v => |x| frame[i] = .{ .v = x.dup() },
                    .ref => unreachable,
                }
            } else {
                frame[i] = .{ .v = try it.eval(arg) };
            }
        }
        const saved = it.frame;
        const saved_line = it.line;
        it.frame = frame;
        it.depth += 1;
        defer {
            it.frame = saved;
            it.depth -= 1;
            it.line = saved_line;
        }
        it.retval = .uninit;
        _ = try it.execStmt(f.body.?);
        const rv = it.retval;
        it.retval = .uninit;
        return rv;
    }

    // ---- statements ----

    fn execBlock(it: *Interp, list: []*Stmt) anyerror!Flow {
        for (list) |s| {
            const f = try it.execStmt(s);
            if (f != .normal) return f;
        }
        return .normal;
    }

    pub fn execStmt(it: *Interp, s: *const Stmt) anyerror!Flow {
        it.line = s.line;
        switch (s.k) {
            .block => |list| return it.execBlock(list),
            .expr => |e| {
                _ = it.scratch.reset(.retain_capacity);
                const v = try it.eval(e);
                v.drop(it.gpa);
            },
            .print => |p| try it.execPrint(p),
            .if_ => |x| {
                _ = it.scratch.reset(.retain_capacity);
                const c = try it.eval(x.c);
                const t = val.truthy(c);
                c.drop(it.gpa);
                if (t) return it.execStmt(x.t);
                if (x.f) |f| return it.execStmt(f);
            },
            .while_ => |w| {
                while (true) {
                    _ = it.scratch.reset(.retain_capacity);
                    const c = try it.eval(w.c);
                    const t = val.truthy(c);
                    c.drop(it.gpa);
                    if (!t) break;
                    const f = try it.execStmt(w.body);
                    if (f == .brk) break;
                    if (f == .ret) return f;
                }
            },
            .do_ => |w| {
                while (true) {
                    const f = try it.execStmt(w.body);
                    if (f == .brk) break;
                    if (f == .ret) return f;
                    _ = it.scratch.reset(.retain_capacity);
                    const c = try it.eval(w.c);
                    const t = val.truthy(c);
                    c.drop(it.gpa);
                    if (!t) break;
                }
            },
            .for_ => |x| {
                if (x.init) |i| _ = try it.execStmt(i);
                while (true) {
                    if (x.c) |ce| {
                        _ = it.scratch.reset(.retain_capacity);
                        const c = try it.eval(ce);
                        const t = val.truthy(c);
                        c.drop(it.gpa);
                        if (!t) break;
                    }
                    const f = try it.execStmt(x.body);
                    if (f == .brk) break;
                    if (f == .ret) return f;
                    if (x.step) |st| _ = try it.execStmt(st);
                }
            },
            .forin => |x| return it.execForIn(x),
            .break_ => return .brk,
            .continue_ => return .cont,
            .next => return error.Next,
            .nextfile => return error.NextFile,
            .exit => |e| return it.execExit(e),
            .ret => |e| {
                if (e) |ex| it.retval = try it.eval(ex);
                return .ret;
            },
            .delete => |d| try it.execDelete(d),
            .nop => {},
        }
        return .normal;
    }

    noinline fn execForIn(it: *Interp, x: Stmt.ForIn) anyerror!Flow {
        const a = try it.getArray(x.arr);
        const keys = try it.snapshotKeys(a);
        defer {
            for (keys) |k| val.release(it.gpa, k);
            it.gpa.free(keys);
        }
        for (keys) |k| {
            if (!a.map.contains(k.bytes())) continue;
            const lv = try it.resolveLv(x.v);
            defer it.lvRelease(lv);
            val.retain(k);
            try it.lvWrite(lv, Val.str(k));
            const f = try it.execStmt(x.body);
            if (f == .brk) break;
            if (f == .ret) return f;
        }
        return .normal;
    }

    noinline fn execExit(it: *Interp, e: ?*Expr) anyerror!Flow {
        if (e) |ex| {
            const v = try it.eval(ex);
            defer v.drop(it.gpa);
            it.exit_code = @truncate(@as(u64, @bitCast(@as(i64, @intFromFloat(std.math.clamp(@trunc(val.toNum(v)), -1e15, 1e15))))));
        }
        it.exiting = true;
        return error.Exit;
    }

    noinline fn execDelete(it: *Interp, d: Stmt.Delete) !void {
        const a = try it.getArray(d.arr);
        if (d.subs) |subs| {
            const key = try it.subscript(subs);
            defer val.release(it.gpa, key);
            it.arrayDelete(a, key.bytes());
        } else it.clearArray(a);
    }

    fn isCanonInt(k: []const u8) bool {
        if (k.len == 0 or k.len > 15) return false;
        if (k.len > 1 and k[0] == '0') return false;
        for (k) |c| if (c < '0' or c > '9') return false;
        return true;
    }

    fn keyLess(_: void, a: *Str, b: *Str) bool {
        const x = a.bytes();
        const y = b.bytes();
        if (x.len != y.len) return x.len < y.len;
        return std.mem.order(u8, x, y) == .lt;
    }

    fn snapshotKeys(it: *Interp, a: *Array) ![]*Str {
        const n = a.map.count();
        const out = try it.gpa.alloc(*Str, n);
        var strs: usize = 0;
        var ints: usize = 0;
        for (a.map.values()) |e| if (!isCanonInt(e.key.bytes())) {
            out[strs] = e.key;
            strs += 1;
        };
        const int_start = strs;
        for (a.map.values()) |e| if (isCanonInt(e.key.bytes())) {
            out[int_start + ints] = e.key;
            ints += 1;
        };
        std.mem.sort(*Str, out[int_start..], {}, keyLess);
        for (out) |k| val.retain(k);
        return out;
    }

    // ---- output ----

    fn flushObuf(it: *Interp) !void {
        if (it.obuf.items.len == 0) return;
        try it.ctx.out.writeAll(it.obuf.items);
        it.obuf.clearRetainingCapacity();
    }

    fn outStdout(it: *Interp, bytes: []const u8) !void {
        try it.obuf.appendSlice(it.gpa, bytes);
        if (it.obuf.items.len >= stdout_limit) try it.flushObuf();
    }

    noinline fn emit(it: *Interp, redir: parse.Redir, name: ?*Str, bytes: []const u8) !void {
        if (redir.kind == .none) return it.outStdout(bytes);
        const nb = name.?.bytes();
        if (nb.len == 0) return it.nullRedirect(if (redir.kind == .append) ">>" else if (redir.kind == .pipe) "|" else ">");
        if (redir.kind != .pipe) {
            // Windows has no /dev/null: the writes go nowhere
            if (@import("builtin").os.tag == .windows and std.mem.eql(u8, nb, "/dev/null")) return;
            if (std.mem.eql(u8, nb, "/dev/stdout") or std.mem.eql(u8, nb, "/dev/fd/1")) return it.outStdout(bytes);
            if (std.mem.eql(u8, nb, "/dev/stderr") or std.mem.eql(u8, nb, "/dev/fd/2")) {
                try it.ctx.err.writeAll(bytes);
                return;
            }
        }
        if (it.outs.get(nb)) |o| {
            o.write(bytes);
            return;
        }
        const key = try it.gpa.dupe(u8, nb);
        var o: *aio.Out = undefined;
        if (redir.kind == .pipe) {
            try it.flushObuf();
            o = try aio.Out.openPipe(it.gpa, key);
        } else {
            o = aio.Out.openFile(it.gpa, it.ctx, nb, redir.kind == .append) catch |err| {
                return it.fatal("can't redirect to `{s}' ({s})", .{ nb, applet.errText(err) });
            };
        }
        try it.outs.put(it.gpa, key, o);
        o.write(bytes);
    }

    noinline fn execPrint(it: *Interp, p: Stmt.Print) !void {
        _ = it.scratch.reset(.retain_capacity);
        var vals: std.ArrayList(Val) = .empty;
        defer {
            for (vals.items) |v| v.drop(it.gpa);
            vals.deinit(it.gpa);
        }
        var tname: ?*Str = null;
        defer if (tname) |t| val.release(it.gpa, t);
        if (p.redir.kind != .none) {
            const tv = try it.eval(p.redir.target.?);
            defer tv.drop(it.gpa);
            tname = try it.str(tv);
        }
        for (p.args) |a| try vals.append(it.gpa, try it.eval(a));
        it.fmt_aw.clearRetainingCapacity();
        const w = &it.fmt_aw.writer;
        if (p.is_printf) {
            const f = try it.str(vals.items[0]);
            defer val.release(it.gpa, f);
            fmt.sprintf(w, it.gpa, it.sc(), it.convfmt(), f.bytes(), vals.items[1..]) catch |e| switch (e) {
                error.NotEnoughArgs => return it.fatal("not enough arguments to satisfy format string `{s}'", .{f.bytes()}),
                else => |x| return x,
            };
        } else {
            if (p.args.len == 0) {
                const r = try it.recStr();
                try w.writeAll(r.bytes());
            } else {
                for (vals.items, 0..) |v, i| {
                    if (i > 0) try w.writeAll(it.cellBytes(V.OFS));
                    const s = try it.outStr(v);
                    defer val.release(it.gpa, s);
                    try w.writeAll(s.bytes());
                }
            }
            try w.writeAll(it.cellBytes(V.ORS));
        }
        try it.emit(p.redir, tname, it.fmt_aw.written());
    }

    // ---- input ----

    fn nullRedirect(it: *Interp, op: []const u8) error{Fatal} {
        it.ctx.warn("fatal: expression for `{s}' redirection has null string value", .{op});
        it.exit_code = 2;
        return error.Fatal;
    }

    fn openIn(it: *Interp, name: []const u8) !?*aio.Src {
        if (name.len == 0) return it.nullRedirect("<");
        if (std.mem.eql(u8, name, "-") or std.mem.eql(u8, name, "/dev/stdin")) return it.getStdin();
        if (it.ins.get(name)) |s| return s;
        const s = aio.Src.openFile(it.gpa, it.ctx, name) catch return null;
        try it.ins.put(it.gpa, try it.gpa.dupe(u8, name), s);
        return s;
    }

    fn getStdin(it: *Interp) !*aio.Src {
        if (it.stdin_src) |s| return s;
        const s = try aio.Src.openStdin(it.gpa, it.ctx);
        it.stdin_src = s;
        return s;
    }

    fn openCmd(it: *Interp, cmd: []const u8) !*aio.Src {
        if (it.ins.get(cmd)) |s| return s;
        try it.flushObuf();
        var cap: std.ArrayList(u8) = .empty;
        const st = try aio.runShell(it.ctx, it.gpa, cmd, null, &cap);
        const s = try aio.Src.fromBytes(it.gpa, cap, st);
        try it.ins.put(it.gpa, try it.gpa.dupe(u8, cmd), s);
        return s;
    }

    fn rsMode(it: *Interp) !aio.RsMode {
        const rs = it.cellBytes(V.RS);
        if (rs.len == 0) return .paragraph;
        if (rs.len == 1) return .{ .char = rs[0] };
        return .{ .regex = it.recache.get(rs) catch |e| return it.fatal("invalid RS regexp: {s}", .{regex.errorText(e)}) };
    }

    fn readFrom(it: *Interp, src: *aio.Src) !?*Str {
        defer _ = it.scratch.reset(.retain_capacity);
        const mode = try it.rsMode();
        const rec = (try src.readRecord(it.sc(), mode)) orelse return null;
        return try it.newStr(rec);
    }

    fn bumpCounters(it: *Interp, which: enum { both, fnr }) void {
        _ = which;
        const nr = val.toNum(if (it.globals[V.NR] == .v) it.globals[V.NR].v else .uninit);
        it.setGlobal(V.NR, num(nr + 1));
        const fnr = val.toNum(if (it.globals[V.FNR] == .v) it.globals[V.FNR].v else .uninit);
        it.setGlobal(V.FNR, num(fnr + 1));
    }

    pub fn isAssignment(arg: []const u8) bool {
        const eq = std.mem.indexOfScalar(u8, arg, '=') orelse return false;
        if (eq == 0) return false;
        if (!(std.ascii.isAlphabetic(arg[0]) or arg[0] == '_')) return false;
        for (arg[1..eq]) |c| if (!(std.ascii.isAlphanumeric(c) or c == '_')) return false;
        return true;
    }

    /// `name=text` from the command line or -v: escapes undone, the value
    /// a numeric string when it looks like a number.
    pub fn assignText(it: *Interp, arg: []const u8) !void {
        const eq = std.mem.indexOfScalar(u8, arg, '=').?;
        const name = arg[0..eq];
        const text = try lex.unescape(it.ctx.arena, arg[eq + 1 ..], it.ctx, "cmd. line", 0);
        const idx = it.gmap.get(name) orelse return;
        const c = &it.globals[idx];
        if (c.* == .arr or c.* == .alias) return it.fatal("attempt to use array `{s}' in a scalar context", .{name});
        const v = val.strnum(try it.newStr(text));
        if (idx == V.NF) return it.setNF(v);
        it.setGlobal(idx, v);
    }

    fn argv(it: *Interp, i: usize) !?*Str {
        const a = switch (deref(&it.globals[V.ARGV]).*) {
            .arr => |x| x,
            .alias => |x| x,
            else => return null,
        };
        var buf: [24]u8 = undefined;
        const key = std.fmt.bufPrint(&buf, "{d}", .{i}) catch return null;
        const e = a.map.get(key) orelse return null;
        return try it.str(e.v);
    }

    /// The next record of the main input, as a new string; null at the
    /// end of all input. Counts NR and FNR.
    fn nextMainRecord(it: *Interp) !?*Str {
        while (true) {
            if (it.main_src == null) {
                const argc: usize = blk: {
                    const n = val.toNum(if (it.globals[V.ARGC] == .v) it.globals[V.ARGC].v else .uninit);
                    break :blk if (n < 0 or std.math.isNan(n)) 0 else @intFromFloat(@min(n, 1e9));
                };
                var opened = false;
                while (it.argi < argc) {
                    const a = (try it.argv(it.argi)) orelse {
                        it.argi += 1;
                        continue;
                    };
                    defer val.release(it.gpa, a);
                    it.argi += 1;
                    const ab = a.bytes();
                    if (ab.len == 0) continue;
                    if (isAssignment(ab)) {
                        try it.assignText(ab);
                        continue;
                    }
                    it.used_file = true;
                    if (std.mem.eql(u8, ab, "-") or std.mem.eql(u8, ab, "/dev/stdin")) {
                        it.main_src = try it.getStdin();
                    } else {
                        it.main_src = aio.Src.openFile(it.gpa, it.ctx, ab) catch |err| {
                            if (err == error.IsDir) {
                                it.ctx.warn("warning: command line argument `{s}' is a directory: skipped", .{ab});
                                continue;
                            }
                            it.ctx.warn("fatal: cannot open file `{s}' for reading: {s}", .{ ab, applet.errText(err) });
                            it.exit_code = 2;
                            return error.Fatal;
                        };
                    }
                    try it.setFilename(ab);
                    opened = true;
                    break;
                }
                if (!opened) {
                    if (it.used_file) return null;
                    it.used_file = true;
                    it.main_src = try it.getStdin();
                    try it.setFilename("-");
                }
                it.setGlobal(V.FNR, num(0));
            }
            const src = it.main_src.?;
            if (try it.readFrom(src)) |r| {
                it.bumpCounters(.both);
                return r;
            }
            if (src != it.stdin_src) src.close(it.ctx);
            it.main_src = null;
        }
    }

    fn setFilename(it: *Interp, name: []const u8) !void {
        try it.setGlobalStr(V.FILENAME, name);
    }

    noinline fn getline(it: *Interp, g: Expr.Getline) !Val {
        var text: *Str = undefined;
        switch (g.kind) {
            .plain => {
                text = (try it.nextMainRecord()) orelse return num(0);
            },
            .file, .cmd => {
                const sv = try it.eval(g.src.?);
                defer sv.drop(it.gpa);
                const name = try it.str(sv);
                defer val.release(it.gpa, name);
                const src: *aio.Src = if (g.kind == .file)
                    (try it.openIn(name.bytes())) orelse return num(-1)
                else
                    try it.openCmd(name.bytes());
                text = (try it.readFrom(src)) orelse {
                    if (src.read_failed) return num(-1);
                    return num(0);
                };
            },
        }
        if (g.lhs) |lhs| {
            const lv = try it.resolveLv(lhs);
            defer it.lvRelease(lv);
            try it.lvWrite(lv, val.strnum(text));
        } else {
            it.setRecord(text);
        }
        return num(1);
    }

    /// close(name): an output file or pipe, or an input file or command.
    noinline fn closeStream(it: *Interp, name: []const u8) !f64 {
        var result: f64 = -1;
        // a name that is both an output and an input closes the output
        // (as gawk); a second close then closes the input
        var closed_out = false;
        if (it.outs.fetchRemove(name)) |kv| {
            closed_out = true;
            const o = kv.value;
            if (o.is_pipe) {
                var cap: std.ArrayList(u8) = .empty;
                defer cap.deinit(it.gpa);
                const st = try aio.runShell(it.ctx, it.gpa, o.cmd, o.data.items, &cap);
                try it.ctx.out.writeAll(cap.items);
                o.data.deinit(it.gpa);
                it.gpa.destroy(o);
                result = @floatFromInt(st);
            } else {
                result = if (o.closeFile(it.ctx)) 0 else -1;
            }
            it.gpa.free(kv.key);
        }
        if (closed_out) return result;
        if (it.ins.fetchRemove(name)) |kv| {
            const s = kv.value;
            result = @floatFromInt(s.status);
            if (it.main_src == s) it.main_src = null;
            s.close(it.ctx);
            it.gpa.free(kv.key);
        }
        return result;
    }

    fn closeAll(it: *Interp) void {
        var names: std.ArrayList([]const u8) = .empty;
        defer names.deinit(it.gpa);
        var oi = it.outs.keyIterator();
        while (oi.next()) |k| names.append(it.gpa, k.*) catch {};
        for (names.items) |n| {
            const copy = it.gpa.dupe(u8, n) catch continue;
            defer it.gpa.free(copy);
            _ = it.closeStream(copy) catch {};
        }
    }

    /// Output files and pipes are closed first, then what is left in the
    /// standard output buffer is written.
    pub fn finish(it: *Interp) void {
        it.closeAll();
        it.flushObuf() catch {};
        it.ctx.out.flush() catch {};
    }

    // ---- built-in functions ----

    fn argStr(it: *Interp, e: *const Expr) !*Str {
        const v = try it.eval(e);
        defer v.drop(it.gpa);
        return it.str(v);
    }

    fn argNum(it: *Interp, e: *const Expr) !f64 {
        const v = try it.eval(e);
        defer v.drop(it.gpa);
        return val.toNum(v);
    }

    fn seedRng(it: *Interp, s: u64) void {
        it.rng = s *% 0x9E3779B97F4A7C15 +% 0x1234567;
        if (it.rng == 0) it.rng = 0x2545F4914F6CDD1D;
    }

    fn nextRand(it: *Interp) f64 {
        var x = it.rng;
        x ^= x >> 12;
        x ^= x << 25;
        x ^= x >> 27;
        it.rng = x;
        const r = x *% 0x2545F4914F6CDD1D;
        return @as(f64, @floatFromInt(r >> 11)) / 9007199254740992.0;
    }

    noinline fn builtin(it: *Interp, b: Expr.BuiltinCall) !Val {
        const args = b.args;
        switch (b.id) {
            .length => {
                if (args.len == 0) {
                    const r = try it.recStr();
                    return num(@floatFromInt(r.len));
                }
                switch (args[0].*) {
                    .var_g, .var_l => {
                        const cell: *Cell = switch (args[0].*) {
                            .var_g => |i| &it.globals[i],
                            .var_l => |i| &it.frame[i],
                            else => unreachable,
                        };
                        const d = deref(cell);
                        switch (d.*) {
                            .arr, .alias => |a| return num(@floatFromInt(a.map.count())),
                            else => {},
                        }
                    },
                    else => {},
                }
                const s = try it.argStr(args[0]);
                defer val.release(it.gpa, s);
                return num(@floatFromInt(s.len));
            },
            .substr => return it.bSubstr(args),
            .index => {
                const s = try it.argStr(args[0]);
                defer val.release(it.gpa, s);
                const t = try it.argStr(args[1]);
                defer val.release(it.gpa, t);
                if (t.len == 0) return num(1);
                const i = std.mem.indexOf(u8, s.bytes(), t.bytes()) orelse return num(0);
                return num(@floatFromInt(i + 1));
            },
            .split => return it.bSplit(b),
            .sub, .gsub => return it.bSub(b.id == .gsub, args),
            .match => {
                const s = try it.argStr(args[0]);
                defer val.release(it.gpa, s);
                const re = try it.regexOf(args[1]);
                defer _ = it.scratch.reset(.retain_capacity);
                const m = try regex.search(re, it.sc(), s.bytes(), 0, .{});
                const arr: ?*Array = if (b.arr) |ar| try it.getArray(ar) else null;
                if (arr) |a| it.clearArray(a);
                if (m) |mm| {
                    it.setGlobal(V.RSTART, num(@floatFromInt(mm.span.start + 1)));
                    it.setGlobal(V.RLENGTH, num(@floatFromInt(mm.span.end - mm.span.start)));
                    if (arr) |a| {
                        try it.matchElem(a, 0, s.bytes(), mm.span);
                        for (mm.groups, 1..) |g, k| if (g) |sp| try it.matchElem(a, k, s.bytes(), sp);
                    }
                    return num(@floatFromInt(mm.span.start + 1));
                }
                it.setGlobal(V.RSTART, num(0));
                it.setGlobal(V.RLENGTH, num(-1));
                return num(0);
            },
            .sprintf => {
                _ = it.scratch.reset(.retain_capacity);
                var vals: std.ArrayList(Val) = .empty;
                defer {
                    for (vals.items) |v| v.drop(it.gpa);
                    vals.deinit(it.gpa);
                }
                for (args) |a| try vals.append(it.gpa, try it.eval(a));
                const f = try it.str(vals.items[0]);
                defer val.release(it.gpa, f);
                var aw: Io.Writer.Allocating = .init(it.gpa);
                defer aw.deinit();
                fmt.sprintf(&aw.writer, it.gpa, it.sc(), it.convfmt(), f.bytes(), vals.items[1..]) catch |e| switch (e) {
                    error.NotEnoughArgs => return it.fatal("not enough arguments to satisfy format string `{s}'", .{f.bytes()}),
                    else => |x| return x,
                };
                return Val.str(try it.newStr(aw.written()));
            },
            .sin => {
                const x = try it.argNum(args[0]);
                return num(val.madeNan(@sin(x), x, x));
            },
            .cos => {
                const x = try it.argNum(args[0]);
                return num(val.madeNan(@cos(x), x, x));
            },
            .atan2 => {
                const y = try it.argNum(args[0]);
                const x = try it.argNum(args[1]);
                return num(std.math.atan2(y, x));
            },
            .exp => {
                const x = try it.argNum(args[0]);
                if (x > 709.782712893384 or x < -745.1332191019411) it.warn("exp: argument {d} is out of range", .{x});
                return num(val.expAccurate(x));
            },
            .log => {
                const x = try it.argNum(args[0]);
                if (x < 0) it.warn("log: received negative argument {d}", .{x});
                return num(val.madeNan(@log(x), x, x));
            },
            .sqrt => {
                const x = try it.argNum(args[0]);
                if (x < 0) it.warn("sqrt: called with negative argument {d}", .{x});
                return num(val.madeNan(@sqrt(x), x, x));
            },
            .int => return num(@trunc(try it.argNum(args[0]))),
            .rand => return num(it.nextRand()),
            .srand => {
                const prev = it.seed;
                var s: f64 = undefined;
                if (args.len == 0) {
                    s = @floatFromInt(Io.Clock.real.now(it.ctx.io).toSeconds());
                } else s = try it.argNum(args[0]);
                it.seed = s;
                it.seedRng(@bitCast(@as(i64, @intFromFloat(std.math.clamp(@trunc(s), -9e18, 9e18)))));
                return num(prev);
            },
            .tolower, .toupper => {
                const s = try it.argStr(args[0]);
                defer val.release(it.gpa, s);
                const out = try val.newStrUninit(it.gpa, s.len);
                if (out.len > 0) {
                    const dst = @as([*]u8, @ptrCast(out)) + @sizeOf(Str);
                    for (s.bytes(), 0..) |c, i| dst[i] = if (b.id == .toupper) std.ascii.toUpper(c) else std.ascii.toLower(c);
                }
                return Val.str(out);
            },
            .system => {
                const c = try it.argStr(args[0]);
                defer val.release(it.gpa, c);
                try it.flushObuf();
                const st = try aio.runShell(it.ctx, it.gpa, c.bytes(), null, null);
                return num(@floatFromInt(st));
            },
            .close => {
                const n = try it.argStr(args[0]);
                defer val.release(it.gpa, n);
                return num(try it.closeStream(n.bytes()));
            },
            .fflush => {
                try it.flushObuf();
                if (args.len == 0) {
                    try it.ctx.out.flush();
                    var itr = it.outs.valueIterator();
                    while (itr.next()) |o| o.*.flush();
                    return num(0);
                }
                const n = try it.argStr(args[0]);
                defer val.release(it.gpa, n);
                if (it.outs.get(n.bytes())) |o| {
                    o.flush();
                    return num(0);
                }
                try it.ctx.out.flush();
                if (std.mem.eql(u8, n.bytes(), "/dev/stdout") or std.mem.eql(u8, n.bytes(), "/dev/stderr")) return num(0);
                it.warn("fflush: `{s}' is not an open file, pipe or co-process", .{n.bytes()});
                return num(-1);
            },
            .systime => return num(@floatFromInt(Io.Clock.real.now(it.ctx.io).toSeconds())),
            .strtonum => {
                const v = try it.eval(args[0]);
                defer v.drop(it.gpa);
                if (v.tag == .num) return v;
                return num(strToNumber(v.s.bytes()));
            },
            .and_, .or_, .xor_ => {
                var acc: u64 = if (b.id == .and_) ~@as(u64, 0) else 0;
                for (args) |a| {
                    const x = try it.argNum(a);
                    const u = toU64(x);
                    acc = switch (b.id) {
                        .and_ => acc & u,
                        .or_ => acc | u,
                        else => acc ^ u,
                    };
                }
                return num(@floatFromInt(acc));
            },
            .lshift, .rshift => {
                const x = toU64(try it.argNum(args[0]));
                const n = toU64(try it.argNum(args[1]));
                if (n >= 64) return num(0);
                const sh: u6 = @intCast(n);
                return num(@floatFromInt(if (b.id == .lshift) x << sh else x >> sh));
            },
            .compl => {
                const x = toU64(try it.argNum(args[0]));
                return num(@floatFromInt(~x & ((1 << 53) - 1)));
            },
            .gensub => return it.bGensub(args),
            .strftime => return it.bStrftime(args),
            .mktime => return it.bMktime(args),
            .asort, .asorti => return it.bAsort(b),
            .isarray, .typeof => return it.bTypeof(b),
        }
    }

    fn toU64(x: f64) u64 {
        if (std.math.isNan(x) or x < 0) return 0;
        if (x >= 1.8446744073709552e19) return std.math.maxInt(u64);
        return @intFromFloat(x);
    }

    /// strtonum: 0x.. hex, 0.. octal, else decimal.
    fn strToNumber(s: []const u8) f64 {
        var i: usize = 0;
        while (i < s.len and val.isBlank(s[i])) i += 1;
        var neg = false;
        var j = i;
        if (j < s.len and (s[j] == '-' or s[j] == '+')) {
            neg = s[j] == '-';
            j += 1;
        }
        var r: f64 = undefined;
        if (j == i and j + 1 < s.len and s[j] == '0' and (s[j + 1] == 'x' or s[j + 1] == 'X')) {
            r = 0;
            var k = j + 2;
            while (k < s.len and std.ascii.isHex(s[k])) : (k += 1) r = r * 16 + @as(f64, @floatFromInt(std.fmt.charToDigit(s[k], 16) catch 0));
        } else if (j == i and j + 1 < s.len and s[j] == '0' and s[j + 1] >= '0' and s[j + 1] <= '7') {
            r = 0;
            var k = j + 1;
            while (k < s.len and s[k] >= '0' and s[k] <= '7') : (k += 1) r = r * 8 + @as(f64, @floatFromInt(s[k] - '0'));
        } else return val.strToNum(s[i..]);
        return if (neg) -r else r;
    }

    noinline fn bSubstr(it: *Interp, args: []*Expr) !Val {
        const s = try it.argStr(args[0]);
        defer val.release(it.gpa, s);
        const m = try it.argNum(args[1]);
        const len: f64 = @floatFromInt(s.len);
        var start = if (std.math.isNan(m)) 1 else @trunc(m);
        if (start < 1) start = 1;
        var count: f64 = len;
        if (args.len > 2) {
            const n = try it.argNum(args[2]);
            count = if (std.math.isNan(n)) 0 else @trunc(n);
        }
        if (count <= 0 or start > len) return it.strVal("");
        const from: usize = @intFromFloat(start - 1);
        const room: f64 = len - (start - 1);
        const take: usize = @intFromFloat(@min(count, room));
        return it.strVal(s.bytes()[from .. from + take]);
    }

    /// match's array: element k is the text of group k, k SUBSEP "start"
    /// and k SUBSEP "length" its place.
    fn matchElem(it: *Interp, a: *Array, k: usize, text: []const u8, sp: regex.Span) !void {
        var kb: [32]u8 = undefined;
        const base = std.fmt.bufPrint(&kb, "{d}", .{k}) catch unreachable;
        const sep = it.cellBytes(V.SUBSEP);
        const parts = [3]struct { suffix: []const u8, v: Val }{
            .{ .suffix = "", .v = val.strnum(try it.newStr(text[sp.start..sp.end])) },
            .{ .suffix = "start", .v = num(@floatFromInt(sp.start + 1)) },
            .{ .suffix = "length", .v = num(@floatFromInt(sp.end - sp.start)) },
        };
        for (parts) |pt| {
            const key = if (pt.suffix.len == 0)
                try it.newStr(base)
            else blk: {
                var kk: std.ArrayList(u8) = .empty;
                defer kk.deinit(it.gpa);
                try kk.appendSlice(it.gpa, base);
                try kk.appendSlice(it.gpa, sep);
                try kk.appendSlice(it.gpa, pt.suffix);
                break :blk try it.newStr(kk.items);
            };
            defer val.release(it.gpa, key);
            const ent = try it.elem(a, key);
            ent.v.drop(it.gpa);
            ent.v = pt.v;
        }
    }

    fn itemLess(_: void, a: Val, b: Val) bool {
        const an = a.tag != .str;
        const bn = b.tag != .str;
        if (an and bn) return a.n < b.n;
        if (an != bn) return an;
        return std.mem.order(u8, a.s.bytes(), b.s.bytes()) == .lt;
    }

    /// asort(src [, dest]) sorts the values (numbers first, by value,
    /// then strings by bytes); asorti sorts the indices as strings. The
    /// result is dest[1..n], or src itself; the count is returned.
    noinline fn bAsort(it: *Interp, b: Expr.BuiltinCall) !Val {
        const src = try it.getArray(b.arr.?);
        const dst = if (b.arr2) |r| try it.getArray(r) else src;
        const keys = try it.snapshotKeys(src);
        defer {
            for (keys) |k| val.release(it.gpa, k);
            it.gpa.free(keys);
        }
        const items = try it.gpa.alloc(Val, keys.len);
        defer it.gpa.free(items);
        for (keys, 0..) |k, i| {
            if (b.id == .asorti) {
                val.retain(k);
                items[i] = Val.str(k);
            } else items[i] = src.map.get(k.bytes()).?.v.dup();
        }
        std.mem.sort(Val, items, {}, itemLess);
        it.clearArray(dst);
        for (items, 0..) |v, i| {
            var kb: [24]u8 = undefined;
            const k = try it.newStr(std.fmt.bufPrint(&kb, "{d}", .{i + 1}) catch unreachable);
            defer val.release(it.gpa, k);
            const ent = try it.elem(dst, k);
            ent.v.drop(it.gpa);
            ent.v = v;
        }
        return num(@floatFromInt(items.len));
    }

    /// isarray(x) and typeof(x): what x is, without using it as a value.
    noinline fn bTypeof(it: *Interp, b: Expr.BuiltinCall) !Val {
        var name: []const u8 = undefined;
        if (b.arr) |r| {
            const c = deref(it.cellOf(r.local, r.idx));
            switch (c.*) {
                .arr, .alias => name = "array",
                .uninit => name = "untyped",
                .v => |v| name = valueType(v),
                .ref => unreachable,
            }
        } else if (b.args[0].* == .field and blk: {
            // a field past NF is unassigned, not an empty string
            const iv = try it.eval(b.args[0].field);
            defer iv.drop(it.gpa);
            const i = try it.fieldIndex(iv);
            try it.ensureFields();
            break :blk i > it.nf;
        }) {
            name = "unassigned";
        } else {
            const v = try it.eval(b.args[0]);
            defer v.drop(it.gpa);
            name = valueType(v);
        }
        if (b.id == .isarray) return num(if (std.mem.eql(u8, name, "array")) 1 else 0);
        return Val.str(try it.newStr(name));
    }

    fn valueType(v: Val) []const u8 {
        return switch (v.tag) {
            .uninit => "unassigned",
            .num => "number",
            .strnum => "strnum",
            .str => "string",
        };
    }

    noinline fn bSplit(it: *Interp, b: Expr.BuiltinCall) !Val {
        const args = b.args;
        const s = try it.argStr(args[0]);
        defer val.release(it.gpa, s);
        var mode: SplitMode = undefined;
        if (args.len > 2) {
            if (args[2].* == .regex) {
                mode = if (args[2].regex.src.len == 0) .chars else .{ .regex = &args[2].regex.re };
            } else {
                const f = try it.argStr(args[2]);
                defer val.release(it.gpa, f);
                mode = try it.modeFor(f.bytes());
            }
        } else mode = try it.modeFor(it.cellBytes(V.FS));
        const a = try it.getArray(b.arr.?);
        it.clearArray(a);
        defer _ = it.scratch.reset(.retain_capacity);
        var spans: std.ArrayList(Span) = .empty;
        defer spans.deinit(it.gpa);
        try it.splitSpans(s.bytes(), mode, false, &spans);
        for (spans.items, 0..) |sp, i| {
            var kb: [24]u8 = undefined;
            const k = try it.newStr(std.fmt.bufPrint(&kb, "{d}", .{i + 1}) catch unreachable);
            defer val.release(it.gpa, k);
            const ent = try it.elem(a, k);
            ent.v.drop(it.gpa);
            ent.v = val.strnum(try it.newStr(s.bytes()[sp.s..sp.e]));
        }
        return num(@floatFromInt(spans.items.len));
    }

    /// `repl` with its & and backslashes expanded for a match of `m`.
    fn appendRepl(it: *Interp, out: *std.ArrayList(u8), repl: []const u8, m: []const u8) !void {
        var i: usize = 0;
        while (i < repl.len) {
            const c = repl[i];
            if (c == '\\') {
                const rest = repl[i..];
                if (std.mem.startsWith(u8, rest, "\\\\\\&")) {
                    try out.appendSlice(it.gpa, "\\&");
                    i += 4;
                } else if (std.mem.startsWith(u8, rest, "\\\\&")) {
                    try out.append(it.gpa, '\\');
                    try out.appendSlice(it.gpa, m);
                    i += 3;
                } else if (std.mem.startsWith(u8, rest, "\\\\\\\\")) {
                    try out.appendSlice(it.gpa, "\\\\");
                    i += 4;
                } else if (rest.len > 1 and rest[1] == '&') {
                    try out.append(it.gpa, '&');
                    i += 2;
                } else {
                    try out.append(it.gpa, '\\');
                    i += 1;
                }
            } else if (c == '&') {
                try out.appendSlice(it.gpa, m);
                i += 1;
            } else {
                try out.append(it.gpa, c);
                i += 1;
            }
        }
    }

    noinline fn bSub(it: *Interp, global: bool, args: []*Expr) !Val {
        // the replacement first, then the target, then the regex: the
        // regex cache must not be used between its lookup and its use
        const repl = try it.argStr(args[1]);
        defer val.release(it.gpa, repl);
        var lv: ?Lv = null;
        defer if (lv) |l| it.lvRelease(l);
        var target: Val = undefined;
        if (args.len > 2) {
            switch (args[2].*) {
                .var_g, .var_l, .field, .index => {
                    lv = try it.resolveLv(args[2]);
                    target = try it.lvRead(lv.?);
                },
                else => target = try it.eval(args[2]),
            }
        } else {
            lv = .{ .field = 0 };
            target = try it.getField(0);
        }
        defer target.drop(it.gpa);
        const text = try it.str(target);
        defer val.release(it.gpa, text);
        const re = try it.regexOf(args[0]);
        const t = text.bytes();
        defer _ = it.scratch.reset(.retain_capacity);
        var out: std.ArrayList(u8) = .empty;
        defer out.deinit(it.gpa);
        var count: usize = 0;
        var last: usize = 0;
        var pos: usize = 0;
        var prev_end: ?usize = null;
        while (pos <= t.len) {
            const m = (try regex.search(re, it.sc(), t, pos, .{})) orelse break;
            const s = m.span.start;
            const e = m.span.end;
            if (s == e and prev_end != null and prev_end.? == s) {
                // an empty match right after a match is not a match
                if (s >= t.len) break;
                pos = s + 1;
                continue;
            }
            try out.appendSlice(it.gpa, t[last..s]);
            try it.appendRepl(&out, repl.bytes(), t[s..e]);
            count += 1;
            last = e;
            if (!global) break;
            if (e == s) {
                if (s >= t.len) break;
                try out.append(it.gpa, t[s]);
                last = s + 1;
                pos = s + 1;
                prev_end = null;
            } else {
                pos = e;
                prev_end = e;
            }
            _ = it.scratch.reset(.retain_capacity);
        }
        if (count == 0) return num(0);
        try out.appendSlice(it.gpa, t[last..]);
        if (lv) |l| try it.lvWrite(l, try it.strVal(out.items));
        return num(@floatFromInt(count));
    }

    /// The local zone, from TZ, read once.
    fn zone(it: *Interp) tzinfo.Zone {
        if (it.zone_cache) |z| return z;
        const z = tzinfo.load(it.ctx.arena, it.ctx.io, it.ctx.cwd, it.ctx.env.get("TZ"));
        it.zone_cache = z;
        return z;
    }

    noinline fn bStrftime(it: *Interp, args: []*Expr) !Val {
        const f = if (args.len > 0) try it.argStr(args[0]) else try it.newStr("%a %b %e %H:%M:%S %Z %Y");
        defer val.release(it.gpa, f);
        var secs: i64 = Io.Clock.real.now(it.ctx.io).toSeconds();
        if (args.len > 1) {
            const t = try it.argNum(args[1]);
            secs = if (std.math.isNan(t)) 0 else @intFromFloat(std.math.clamp(@trunc(t), -1e15, 1e15));
        }
        var utc = false;
        if (args.len > 2) {
            const u = try it.eval(args[2]);
            defer u.drop(it.gpa);
            utc = val.truthy(u);
        }
        const z: tzinfo.Zone = if (utc) .{ .fixed = .{ .offset = 0, .abbr = "GMT" } } else it.zone();
        var out: std.ArrayList(u8) = .empty;
        defer out.deinit(it.gpa);
        try date.strftime(it.gpa, &out, f.bytes(), date.breakdown(z, .{ .secs = secs }));
        return it.strVal(out.items);
    }

    noinline fn bMktime(it: *Interp, args: []*Expr) !Val {
        const spec = try it.argStr(args[0]);
        defer val.release(it.gpa, spec);
        var nums: [7]i64 = undefined;
        var n: usize = 0;
        var parts = std.mem.tokenizeAny(u8, spec.bytes(), " \t\n");
        while (parts.next()) |tok| {
            if (n == 7) return num(-1);
            nums[n] = std.fmt.parseInt(i64, tok, 10) catch return num(-1);
            n += 1;
        }
        if (n < 6) return num(-1);
        var y = nums[0];
        var m = nums[1] - 1;
        y += @divFloor(m, 12);
        m = @mod(m, 12);
        if (y < -100000 or y > 100000) return num(-1);
        const days = tzinfo.daysFromCivil(y, m + 1, 1) + (nums[2] - 1);
        const local = days * 86400 + nums[3] * 3600 + nums[4] * 60 + nums[5];
        const z = if (args.len > 1) blk: {
            const u = try it.eval(args[1]);
            defer u.drop(it.gpa);
            break :blk if (val.truthy(u)) tzinfo.Zone.utc else it.zone();
        } else it.zone();
        return num(@floatFromInt(z.localToUtcForward(local)));
    }

    noinline fn bGensub(it: *Interp, args: []*Expr) !Val {
        const repl = try it.argStr(args[1]);
        defer val.release(it.gpa, repl);
        const how = try it.argStr(args[2]);
        defer val.release(it.gpa, how);
        var which: usize = 1;
        var global = false;
        const hb = how.bytes();
        if (hb.len > 0 and (hb[0] == 'g' or hb[0] == 'G')) {
            global = true;
        } else {
            const n = val.strToNum(hb);
            if (n < 1) {
                it.warn("gensub: third argument `{s}' treated as 1", .{hb});
                which = 1;
            } else which = @intFromFloat(@min(n, 1e9));
        }
        var target: Val = undefined;
        if (args.len > 3) target = try it.eval(args[3]) else target = try it.getField(0);
        defer target.drop(it.gpa);
        const text = try it.str(target);
        defer val.release(it.gpa, text);
        const re = try it.regexOf(args[0]);
        const t = text.bytes();
        defer _ = it.scratch.reset(.retain_capacity);
        var out: std.ArrayList(u8) = .empty;
        defer out.deinit(it.gpa);
        var nth: usize = 0;
        var last: usize = 0;
        var pos: usize = 0;
        var prev_end: ?usize = null;
        while (pos <= t.len) {
            const m = (try regex.search(re, it.sc(), t, pos, .{})) orelse break;
            const s = m.span.start;
            const e = m.span.end;
            if (s == e and prev_end != null and prev_end.? == s) {
                if (s >= t.len) break;
                pos = s + 1;
                continue;
            }
            nth += 1;
            const take = global or nth == which;
            if (take) {
                try out.appendSlice(it.gpa, t[last..s]);
                const r = repl.bytes();
                var i: usize = 0;
                while (i < r.len) : (i += 1) {
                    if (r[i] == '\\' and i + 1 < r.len) {
                        const n = r[i + 1];
                        if (n == '&') {
                            try out.append(it.gpa, '&');
                            i += 1;
                        } else if (n == '0') {
                            try out.appendSlice(it.gpa, t[s..e]);
                            i += 1;
                        } else if (n >= '1' and n <= '9') {
                            const gi: usize = n - '1';
                            if (gi < m.groups.len) if (m.groups[gi]) |g| try out.appendSlice(it.gpa, t[g.start..g.end]);
                            i += 1;
                        } else if (n == '\\') {
                            try out.append(it.gpa, '\\');
                            i += 1;
                        } else try out.append(it.gpa, '\\');
                    } else if (r[i] == '&') {
                        try out.appendSlice(it.gpa, t[s..e]);
                    } else try out.append(it.gpa, r[i]);
                }
                last = e;
                if (!global) break;
            }
            if (e == s) {
                if (s >= t.len) break;
                if (take) try out.append(it.gpa, t[s]);
                if (take) last = s + 1;
                pos = s + 1;
                prev_end = null;
            } else {
                pos = e;
                prev_end = e;
            }
            _ = it.scratch.reset(.retain_capacity);
        }
        try out.appendSlice(it.gpa, t[last..]);
        return it.strVal(out.items);
    }

    // ---- setting up and running ----

    pub fn setup(it: *Interp, argv_list: []const []const u8) !void {
        try it.setGlobalStr(V.FS, " ");
        try it.setGlobalStr(V.OFS, " ");
        try it.setGlobalStr(V.ORS, "\n");
        try it.setGlobalStr(V.RS, "\n");
        try it.setGlobalStr(V.SUBSEP, "\x1c");
        try it.setGlobalStr(V.CONVFMT, "%.6g");
        try it.setGlobalStr(V.OFMT, "%.6g");
        try it.setGlobalStr(V.FILENAME, "");
        it.setGlobal(V.NR, num(0));
        it.setGlobal(V.FNR, num(0));
        it.setGlobal(V.RSTART, num(0));
        it.setGlobal(V.RLENGTH, num(0));
        it.globals[V.NF] = .{ .v = num(0) };
        it.rebuild_ofs = try it.newStr(" ");
        it.split_fs = try it.newStr(" ");
        const env = try it.newArray();
        it.globals[V.ENVIRON] = .{ .arr = env };
        var iter = it.ctx.env.iterator();
        while (iter.next()) |e| {
            const k = try it.newStr(e.key_ptr.*);
            defer val.release(it.gpa, k);
            const ent = try it.elem(env, k);
            ent.v = val.strnum(try it.newStr(e.value_ptr.*));
        }
        const av = try it.newArray();
        it.globals[V.ARGV] = .{ .arr = av };
        for (argv_list, 0..) |a, i| {
            var kb: [24]u8 = undefined;
            const k = try it.newStr(std.fmt.bufPrint(&kb, "{d}", .{i}) catch unreachable);
            defer val.release(it.gpa, k);
            const ent = try it.elem(av, k);
            ent.v = val.strnum(try it.newStr(a));
        }
        it.setGlobal(V.ARGC, num(@floatFromInt(argv_list.len)));
    }

    fn runRule(it: *Interp, r: *const parse.Rule) !void {
        _ = it.scratch.reset(.retain_capacity);
        const hit = switch (r.pattern) {
            .always => true,
            .expr => |e| blk: {
                const v = try it.eval(e);
                defer v.drop(it.gpa);
                break :blk val.truthy(v);
            },
            .range => |rg| blk: {
                const on = &it.range_on[r.range_idx];
                if (!on.*) {
                    const v = try it.eval(rg[0]);
                    const t = val.truthy(v);
                    v.drop(it.gpa);
                    if (!t) break :blk false;
                    on.* = true;
                }
                const v2 = try it.eval(rg[1]);
                const t2 = val.truthy(v2);
                v2.drop(it.gpa);
                if (t2) on.* = false;
                break :blk true;
            },
        };
        if (!hit) return;
        if (r.action) |a| {
            _ = try it.execStmt(a);
        } else {
            const rs = try it.recStr();
            try it.outStdout(rs.bytes());
            try it.outStdout(it.cellBytes(V.ORS));
        }
    }

    /// Runs the whole program; the exit status.
    pub fn runProgram(it: *Interp) !u8 {
        const prog = it.prog;
        var marker: u8 = 0;
        it.stack_base = @intFromPtr(&marker);
        var skip_main = false;
        var in_end = false;
        const body = struct {
            fn go(i: *Interp, p: *const parse.Program, skip: *bool, in_e: *bool) !void {
                for (p.begins) |b| _ = try i.execStmt(b);
                if (p.rules.len == 0 and p.ends.len == 0) {
                    skip.* = true;
                    return;
                }
                if (p.rules.len == 0 and p.ends.len != 0) {
                    // END only: the input is read just to count it
                }
                while (try i.nextMainRecord()) |r| {
                    i.setRecord(r);
                    for (p.rules) |*rule| {
                        i.runRule(rule) catch |e| switch (e) {
                            error.Next => break,
                            error.NextFile => {
                                if (i.main_src) |s| {
                                    if (s != i.stdin_src) s.close(i.ctx);
                                    i.main_src = null;
                                }
                                break;
                            },
                            else => return e,
                        };
                    }
                }
                in_e.* = true;
            }
        };
        body.go(it, prog, &skip_main, &in_end) catch |e| switch (e) {
            error.Exit => {},
            error.Fatal => {
                it.finish();
                return it.exit_code;
            },
            else => {
                it.finish();
                return e;
            },
        };
        // END runs after the input is read, and after an exit in BEGIN or
        // in a rule, but not after an exit in END itself
        for (prog.ends) |b| {
            _ = it.execStmt(b) catch |e| switch (e) {
                error.Exit => break,
                error.Fatal => {
                    it.finish();
                    return it.exit_code;
                },
                else => {
                    it.finish();
                    return e;
                },
            };
        }
        it.finish();
        return it.exit_code;
    }
};

const testing = std.testing;

test "integer keys come after the others, ascending" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    var env: std.process.Environ.Map = .init(arena_state.allocator());
    var in: Io.Reader = .fixed("");
    var out: Io.Writer.Allocating = .init(arena_state.allocator());
    var err: Io.Writer.Allocating = .init(arena_state.allocator());
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    var ctx: applet.Ctx = .{ .io = testing.io, .arena = arena_state.allocator(), .env = &env, .name = "awk", .in = &in, .out = &out.writer, .err = &err.writer, .cwd = tmp.dir };
    const prog = try parse.parse(ctx.arena, &ctx, "BEGIN { }", "cmd. line");
    var pool: val.Pool = .init(ctx.arena);
    var it = try Interp.init(&ctx, &pool, &prog);
    const a = try it.newArray();
    for ([_][]const u8{ "10", "b", "9", "a", "100", "01" }) |k| {
        const ks = try it.newStr(k);
        defer val.release(it.gpa, ks);
        _ = try it.elem(a, ks);
    }
    const keys = try it.snapshotKeys(a);
    var joined: std.ArrayList(u8) = .empty;
    for (keys) |k| {
        try joined.appendSlice(ctx.arena, k.bytes());
        try joined.append(ctx.arena, ' ');
    }
    try testing.expectEqualStrings("b a 01 9 10 100 ", joined.items);
}

test "replacement text: ampersand and backslash rules" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    var env: std.process.Environ.Map = .init(arena_state.allocator());
    var in: Io.Reader = .fixed("");
    var out: Io.Writer.Allocating = .init(arena_state.allocator());
    var err: Io.Writer.Allocating = .init(arena_state.allocator());
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    var ctx: applet.Ctx = .{ .io = testing.io, .arena = arena_state.allocator(), .env = &env, .name = "awk", .in = &in, .out = &out.writer, .err = &err.writer, .cwd = tmp.dir };
    const prog = try parse.parse(ctx.arena, &ctx, "BEGIN { }", "cmd. line");
    var pool: val.Pool = .init(ctx.arena);
    var it = try Interp.init(&ctx, &pool, &prog);
    const cases = [_][2][]const u8{
        .{ "[&]", "[MATCH]" },
        .{ "\\&", "&" },
        .{ "\\\\&", "\\MATCH" },
        .{ "\\\\\\&", "\\&" },
        .{ "\\\\\\\\", "\\\\" },
        .{ "\\q", "\\q" },
        .{ "a\\", "a\\" },
    };
    for (cases) |c| {
        var o: std.ArrayList(u8) = .empty;
        try it.appendRepl(&o, c[0], "MATCH");
        try testing.expectEqualStrings(c[1], o.items);
    }
}

test "strtonum reads hex, octal and decimal" {
    try testing.expectEqual(@as(f64, 31), Interp.strToNumber("0x1F"));
    try testing.expectEqual(@as(f64, 15), Interp.strToNumber("017"));
    try testing.expectEqual(@as(f64, 12), Interp.strToNumber("12abc"));
    try testing.expectEqual(@as(f64, 0), Interp.strToNumber("-0x10"));
}
