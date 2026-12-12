//! Root of the shared Zig code. The wrapper core and the linker table
//! (register M-1, M-2) land here; each repo vendors this tree (D247 S-2).
//!
//! `rewrite` is the entry point the shared test table tests
//! (tests/table/README.md); the rule groups are its steps.
const std = @import("std");
const entry = @import("rewrite.zig");

pub const rewrite = entry.rewrite;
pub const Tool = entry.Tool;
pub const Env = entry.Env;
pub const getEnv = entry.getEnv;
pub const Facts = entry.Facts;
pub const Out = entry.Out;
pub const Result = entry.Result;

/// Rule group M-2: linker options zig cc cannot take.
pub const linker_args = @import("linker_args.zig");

/// Rule groups M-6 and D-10: strip, NOICF and -Brepro on links.
pub const link_rules = @import("link_rules.zig");

/// Whether a link's input objects have debug info, for
/// `Facts.debug_inputs`.
pub const debug_info = @import("debug_info.zig");

test {
    std.testing.refAllDecls(@This());
    _ = entry;
}
