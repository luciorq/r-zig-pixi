//! rzig's C++ runtime marker for linux (../build.zig's markerObject; b16
//! T9, design F b): rzig adds this object to a linux C++ package's shared
//! link when its C++ links zig's libc++ (compiler.zig's cxx_marker), never
//! under R_ZIG_ENV_LIBS (gcc's libstdc++, the commands of build 15). R's
//! dynamic loader looks the symbol up in each library it loads (patch
//! 0022, cxx-runtime-check) and warns when one session has C++ packages
//! of both runtimes; a C++ package without it that needs libstdc++.so.6
//! counts as libstdc++'s. Data only: no code, no constructor.

/// The runtime's name, a C string; exported, so in the library's dynamic
/// symbol table (unless the package's own version script hides it). Not
/// libR's R_zig_cxx_runtime (zigbuild/cxx_runtime.zig): a lookup in a
/// package's handle searches libR too.
export const R_zig_cxx_stdlib: [6:0]u8 = "libc++".*;
