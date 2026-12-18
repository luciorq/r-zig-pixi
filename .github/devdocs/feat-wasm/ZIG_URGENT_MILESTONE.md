# Zig's "Urgent" milestone: what could affect r-zig

Read on 2026-12-15 through the Forgejo API. Milestone 32349
(<https://codeberg.org/ziglang/zig/milestone/32349>) is not a version. It
is **"Urgent"**: work done next and solved as far as possible for the
upcoming release (0.18.0), but not blocking it. It is open, has no due
date, and holds 220 open issues, 0 closed, and no pull requests (items
dated 2025-11-28 to 2026-12-15). The 0.18.0 milestone (75630: 23 open, 132
closed) is separate and was not read. All 220 titles were read, 100 bodies
with comments were read, and 48 items are relevant. We pin zig 0.17.1.
**V** marks a fact run here with upstream zig 0.17.1 (PyPI) on linux-64.
The rest comes from the tracker or our code.

Since ZIG_IO.md and ZIG_STD_HTTP_FAULTS.md: the Zig libc ABI (35379) is now
in Urgent. The proxy and timeout faults (35294, 31305, 31410) are not. The
new std.http items are security reports.

| Item | Kind | State | Class | Touches in r-zig | Why |
|---|---|---|---|---|---|
| [#35572](https://codeberg.org/ziglang/zig/issues/35572) Eliminate global assembly | issue | open, accepted | BREAKS | `zigbuild/tools/rzig/objects/cfguard.zig`, `clear_cache.zig` | Both write `-exclude-symbols:` into `.drectve` with global `asm`. No replacement is named. |
| [#35571](https://codeberg.org/ziglang/zig/issues/35571) `asm fn` replaces `callconv(.naked)` | issue | open, accepted | BREAKS | `objects/cfguard.zig:11` | A naked function. |
| [#36082](https://codeberg.org/ziglang/zig/issues/36082) `@C` replaces `c_*` types | issue | open, accepted | BREAKS | `zigbuild/rblas/names.zig` (73 uses), `rblas/dispatch.zig` (10), `busybox/applet.zig` (1), vendored zig-toolchain-core `canonicalize-conda/zstd.zig` (4) | `c_int` and the rest go away. The vendored file changes upstream first. |
| [#32029](https://codeberg.org/ziglang/zig/issues/32029) `@field` → `@member` | issue | open, accepted | BREAKS | `zigbuild/busybox/build.zig:391` | One line. |
| [#37375](https://codeberg.org/ziglang/zig/issues/37375) Fields at the top | issue | open, accepted | BREAKS | structs with decls before fields | `zig fmt` fixes it, per the issue. |
| [#37373](https://codeberg.org/ziglang/zig/issues/37373) File namespace kind | issue | open, accepted | WATCH | 101 files that start with `//!` | Optional. Its aim is to delete `//!` (#30132, not in Urgent). |
| [#32099](https://codeberg.org/ziglang/zig/issues/32099), [#30873](https://codeberg.org/ziglang/zig/issues/30873) Remove `@TypeOf`/`anytype`; remove `extern`/`export` decls | issue | open | WATCH | `rzig/stdio.zig:42`, libs-zig-pixi `toolchain/src/configure.zig:111`, ~29 `anytype`, ~41 `extern`/`export fn` | Not accepted. Mechanical if they land. |
| [#31694](https://codeberg.org/ziglang/zig/issues/31694), [#31193](https://codeberg.org/ziglang/zig/issues/31193), [#31098](https://codeberg.org/ziglang/zig/issues/31098) No std.posix; `maxInt` rename; `concurrent` timeout | issue | open | CHANGES | `rzig/testdata/fake_cc.zig:115`, 6 `maxInt` uses, `rzig/tier1.zig:198` | Small renames. |
| [#36373](https://codeberg.org/ziglang/zig/issues/36373) CLI renames | issue | open, not accepted | WATCH | `rzig/pkgbuild.zig:546`, every `--build-file`, `zigbuild/rpkg/rpkg.zig` | `build.zig` → `package.zig`, `build-exe/lib/obj` → `compile --fmt=`. |
| [#35603](https://codeberg.org/ziglang/zig/issues/35603) Windows write: `unreachable` on STATUS_PENDING | issue | open | HELPS | `zigbuild/tools/rzig/stdio.zig` | Our NtWriteFile wait works around this bug (MSYS2 overlapped pipes). zig build's runner panics the same way. |
| [#36296](https://codeberg.org/ziglang/zig/issues/36296), [#37616](https://codeberg.org/ziglang/zig/issues/37616) `fetch`: "attempt to use null value" | issue | open | HELPS | `zigbuild/tools/fetch.zig` (child per try, B20-D5); `toolchain/mirror.zig`, libs-zig-pixi `toolchain/src/alignment.zig` | fetch.zig isolates this panic. mirror.zig and alignment.zig do not. |
| [#35877](https://codeberg.org/ziglang/zig/issues/35877), [#37810](https://codeberg.org/ziglang/zig/issues/37810), [#37829](https://codeberg.org/ziglang/zig/issues/37829), [#37851](https://codeberg.org/ziglang/zig/issues/37851) TLS cA bit, chunk overflow, Authorization on redirect, DER over-read | issue | open | WATCH | the same three files | fetch.zig and mirror.zig check sha256, so a MITM cannot change their files. alignment.zig reads `repodata.json` unhashed. We send no Authorization. |
| [#36842](https://codeberg.org/ziglang/zig/issues/36842), [#31956](https://codeberg.org/ziglang/zig/issues/31956) Windows: `zig fetch` TLS failure; unmapped NTSTATUS | issue | open | WATCH | fetch.zig on win-64/win-arm64 | Not reproduced by a maintainer or in our records. |
| [#36560](https://codeberg.org/ziglang/zig/issues/36560), [#37553](https://codeberg.org/ziglang/zig/issues/37553), [#31277](https://codeberg.org/ziglang/zig/issues/31277), [#36152](https://codeberg.org/ziglang/zig/issues/36152) Old ELF linker removal; Elf2 ignores version and linker scripts, links whole archives only | issue | open | WATCH | `build.zig:3602`, `:4123` (`version_script`), `:4143` (`setLinkerScript`); `rzig/compiler.zig`, `rzig/ziglibs.zig` | Today C links use LLD and honour a version script (**V**). If C links move to Elf2 (LLD removal is planned too), symbol hiding stops silently. A core developer prefers `sym@@VER` names to version scripts. |
| [#37522](https://codeberg.org/ziglang/zig/issues/37522), [#37292](https://codeberg.org/ziglang/zig/issues/37292), [#37294](https://codeberg.org/ziglang/zig/issues/37294), [#37297](https://codeberg.org/ziglang/zig/issues/37297), [#37298](https://codeberg.org/ziglang/zig/issues/37298), [#36555](https://codeberg.org/ziglang/zig/issues/36555) MachO2 replaces the Mach-O linker | issue | open | WATCH | `zigbuild/tools/macho_exports.zig` (B16-D64) | macOS has no LLD fallback. MachO2 lacks exports, signing, dylib and .tbd inputs. macho_exports.zig cuts the export trie and re-signs; 36555 may stop the `__mh_dylib_header` export it removes. |
| [#31189](https://codeberg.org/ziglang/zig/issues/31189) `zig cc` segfaults linking for macOS | issue | open | WATCH | rzig macOS links, configure probes, libs-zig-pixi | **V**: crashes (aarch64, x86_64, `-O2`) only when a `-shared` dylib exports nothing. Packages export `R_init_<pkg>`. |
| [#31844](https://codeberg.org/ziglang/zig/issues/31844) Darwin compiler-rt not weak | issue | open | WATCH | osx links with flang-rt | Strong copies can clash. Not checked on 0.17.1. |
| [#36880](https://codeberg.org/ziglang/zig/issues/36880) `zig ar` in Zig | issue | open | WATCH | `rzig/main.zig` (zig-ar, ranlib, macOS seed), `rzig/binutils.zig:499`, `:1240`, libs-zig-pixi `toolchain/src/main.zig` | The lead maintainer asked (2026-12-11) to replace `zig_llvm-ar.cpp`. Flags and format may change; it may fix osx-64 archive creation. |
| [#30659](https://codeberg.org/ziglang/zig/issues/30659), [#35379](https://codeberg.org/ziglang/zig/issues/35379) compiler-rt libc math; Zig libc ABI | issue | open | WATCH | Windows R numerics (`tests/lapack.R`, reg tests) | Inferred: MinGW math moves to Zig code, so last bits may change. The `-zig` ABI is opt-in; we stay on `-gnu`. |
| [#36946](https://codeberg.org/ziglang/zig/issues/36946), [#37696](https://codeberg.org/ziglang/zig/issues/37696), [#36334](https://codeberg.org/ziglang/zig/issues/36334), [#31001](https://codeberg.org/ziglang/zig/issues/31001) Link order, `__anon_N` names, ASLR in debug info, debug-prefix-map | issue | open | WATCH | b17-repro, `feat-just-works/REPRODUCIBLE_BUILDS.md` | Each can make two builds differ. None is in our evidence yet. Fixes help. |
| [#37280](https://codeberg.org/ziglang/zig/issues/37280), [#32034](https://codeberg.org/ziglang/zig/issues/32034), [#36922](https://codeberg.org/ziglang/zig/issues/36922) Path dependencies: cache misses on macOS, path conflicts, absolute cache paths | issue | open | WATCH | `zigbuild/toolchain/build.zig.zon` → make, busybox → `../patcher` | A dep-of-dep with paths may rebuild every time on macOS (not checked). Both spell `../patcher`, so 32034 does not hit. |
| [#32173](https://codeberg.org/ziglang/zig/issues/32173) `-D` file-path options | issue | open | WATCH | `zigbuild/rpkg/rpkg.zig:43` (`-Dplan`) | The configure cache could follow the plan's contents. |
| [#31703](https://codeberg.org/ziglang/zig/issues/31703), [#36104](https://codeberg.org/ziglang/zig/issues/36104), [#36986](https://codeberg.org/ziglang/zig/issues/36986), [#35646](https://codeberg.org/ziglang/zig/issues/35646) wasm and WASI | issue | open | WATCH (low) | `.github/devdocs/feat-wasm/PLAN.md` | No effect: emcc links, zig compiles with LLVM (W-F3), WASI is out (W-F2). |

Checked, no effect: #30572 (**V**: static archives for linux-musl, macOS
and windows-gnu have even member offsets); #36103 (we use `statFile`);
#36504 (we link libzstd); #37808 (the `-flto` crash needs Zig sources);
#30144 (no duplicate `addExecutable` names).

## What to do when we move

1. Add contract checks run on each new zig. Linux: a `-shared` link with
   `-Wl,--version-script` hides `local:` names (`nm -D`), and
   `.text.zig_libs` is still placed. macOS: the 31189 reproduction as a
   probe.
2. Port the accepted language changes on one branch: `@C` (rblas, busybox,
   zig-toolchain-core upstream, then re-vendor), `@member`, `zig fmt`,
   `asm fn`.
3. Prototype a `.drectve` replacement before 35572 lands. Untested
   candidates: an exported constant in `linksection(".drectve")`, or
   `-exclude-symbols` passed at link time by rzig.
4. After a fix ships, re-test on win-64 and win-arm64, then drop
   stdio.zig's NtWriteFile path (35603). Keep fetch.zig's child per try:
   it also contains 37810.
5. Read each release's notes for LLD removal, MachO2 as default, and the
   `zig ar` rewrite (then rerun rzig's binutils tests and osx-64 archive
   creation).
6. When compiler-rt takes over libc math, rerun `tests/lapack.R` with
   `Rdiff` and the reg tests on Windows.
7. If 36373 lands, rename `--build-file` paths, rpkg's `build.zig`, docs
   and pixi tasks in one change.

## Open questions

- Read the 0.18.0 milestone (75630) the same way? It gates the 0.18 wave
  (P30; F33: build.zig does not configure on 0.18-dev).
- 31844 and 37280 are not checked against our tree.
- Which `.drectve` replacement does Zig intend? 35572 names none.
