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
pub const Run = entry.Run;

/// The targets the repositories build for, one record per conda subdir
/// (no dependency on the rules; build scripts import it through the
/// core's build.zig too).
pub const targets = @import("targets.zig");

/// Rule group E-1: an Emscripten target's compile and link words.
pub const emscripten = @import("emscripten.zig");

/// Rule group D-23: `-E` with `-c` (see rewrite.zig).
pub const mode_words = @import("mode_words.zig");

/// Rule group M-2: linker options zig cc cannot take.
pub const linker_args = @import("linker_args.zig");

/// Rule group M-5: the driver's -l words (one spelling; Windows names).
pub const lib_words = @import("lib_words.zig");

/// Rule groups M-6 and D-10: strip, NOICF and -Brepro on links.
pub const link_rules = @import("link_rules.zig");

/// Whether a link's input objects have debug info, for
/// `Facts.debug_inputs`.
pub const debug_info = @import("debug_info.zig");

/// A fixed address space for zig when SOURCE_DATE_EPOCH is set (S8-F59).
pub const address_space = @import("address_space.zig");

pub const query_words = @import("query_words.zig");

/// Rule group M-22: rustc's, cargo's and cc-rs's words, before `rewrite`.
pub const rust_words = @import("rust_words.zig");

test {
    std.testing.refAllDecls(@This());
    _ = entry;
}
