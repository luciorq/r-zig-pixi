//! Root of the shared Zig code. The wrapper core and the linker table
//! (register M-1, M-2) land here; each repo vendors this tree (D247 S-2).
const std = @import("std");

test {
    std.testing.refAllDecls(@This());
}
