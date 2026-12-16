//! A fixed address space for zig when the build asks for a reproducible
//! result (libs-zig-pixi slice8 S8-F59, D270).
//!
//! zig 0.17.1's clang picks registers in an order that depends on memory
//! addresses for some inputs: libssh's kex.c at -O3 for x86_64 gives one
//! of two objects (the same SSE sequence with xmm registers swapped), in
//! about 1 compile of 6 with ASLR, and 30 of 30 identical with ASLR off
//! (omega, 2026-12-15, `setarch -R`). The rule: when SOURCE_DATE_EPOCH is
//! set and not empty (the reproducible-builds signal; release builds set
//! it, everyday builds do not), the wrapper turns ASLR off for itself
//! with personality(ADDR_NO_RANDOMIZE) just before it replaces itself
//! with zig. The flag survives execve, so zig and every program it runs
//! get it; nothing the build produces changes (ASLR is a property of a
//! running process, not of a file).
//!
//! Linux only: macOS and Windows have no such switch for a running
//! process. A refusal (Docker's default seccomp profile allows only a
//! few personality values) leaves ASLR on and the build goes on.
//! Same input and environment give the same bytes on one host; another
//! host's layout (environment size, kernel) can still pick the other
//! variant.
const std = @import("std");
const builtin = @import("builtin");

/// Linux's personality flag that turns address randomization off.
pub const ADDR_NO_RANDOMIZE: u32 = 0x0040000;

/// What `apply` did.
pub const Outcome = enum {
    /// SOURCE_DATE_EPOCH unset or empty: ASLR stays as it is
    not_wanted,
    /// not a linux host: nothing to do
    unsupported,
    /// the flag is set (it was, or now is)
    set,
    /// the kernel refused the call (seccomp); ASLR stays on
    refused,
};

/// Whether the build asks for a fixed address space: `source_date_epoch`
/// is SOURCE_DATE_EPOCH's value, null when unset.
pub fn wanted(source_date_epoch: ?[]const u8) bool {
    const v = source_date_epoch orelse return false;
    return v.len > 0;
}

/// Turns ASLR off for the programs this process execs next, when
/// `wanted`. Call it right before execve; a spawned child (Windows) is
/// not covered, and there `apply` returns `unsupported` anyway.
pub fn apply(source_date_epoch: ?[]const u8) Outcome {
    if (!wanted(source_date_epoch)) return .not_wanted;
    if (builtin.os.tag != .linux) return .unsupported;
    const linux = std.os.linux;
    // 0xffffffff queries the current persona without changing it
    const cur = linux.syscall1(.personality, 0xffffffff);
    if (linux.errno(cur) != .SUCCESS) return .refused;
    const persona: u32 = @truncate(cur);
    if (persona & ADDR_NO_RANDOMIZE != 0) return .set;
    const r = linux.syscall1(.personality, persona | ADDR_NO_RANDOMIZE);
    if (linux.errno(r) != .SUCCESS) return .refused;
    const now = linux.syscall1(.personality, 0xffffffff);
    if (linux.errno(now) != .SUCCESS) return .refused;
    return if (@as(u32, @truncate(now)) & ADDR_NO_RANDOMIZE != 0) .set else .refused;
}

const testing = std.testing;

test "wanted: SOURCE_DATE_EPOCH set and not empty" {
    try testing.expect(!wanted(null));
    try testing.expect(!wanted(""));
    try testing.expect(wanted("0"));
    try testing.expect(wanted("1796822005"));
}

test "apply: nothing without SOURCE_DATE_EPOCH" {
    try testing.expectEqual(Outcome.not_wanted, apply(null));
    try testing.expectEqual(Outcome.not_wanted, apply(""));
}

test "apply: the flag on linux (or a refusal), unsupported elsewhere" {
    const linux = builtin.os.tag == .linux;
    const before: u32 = if (linux) @truncate(std.os.linux.syscall1(.personality, 0xffffffff)) else 0;
    const out = apply("1");
    if (!linux) return testing.expectEqual(Outcome.unsupported, out);
    // put the test process back as it was (the flag only matters at execve)
    defer _ = std.os.linux.syscall1(.personality, before);
    try testing.expect(out == .set or out == .refused);
    const now: u32 = @truncate(std.os.linux.syscall1(.personality, 0xffffffff));
    if (out == .set) try testing.expect(now & ADDR_NO_RANDOMIZE != 0);
    // a second call finds it set and changes nothing
    if (out == .set) try testing.expectEqual(Outcome.set, apply("1"));
}
