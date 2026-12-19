# Zig's 0.18.0 milestone: what could affect r-zig

Read on 2026-12-15 through the Forgejo API. Milestone 75630
(<https://codeberg.org/ziglang/zig/milestone/75630>, "0.18.0") is open,
has no due date, and holds 23 open and 132 closed items (154 issues, 1
pull request, dated 2025-12-26 to 2026-12-11). All 155 titles were read,
about 80 bodies with comments, 12 linked pull requests, 3 commits and the
devlog posts since 2026-10-12; 30 milestone items are relevant. Master is
0.18.0-dev with LLVM 23 (`CMakeLists.txt:136`); no 0.18 release notes exist
yet. We pin zig 0.17.1 (clang 22.1.8). **V** marks a fact run here
with upstream zig 0.17.1 (PyPI) on linux-64; **M** a fact read in
master's source on 2026-12-15. The rest comes from the tracker or our
code. Urgent items (#35572, `@C`, Elf2, MachO2, `zig ar`) are in
ZIG_URGENT_MILESTONE.md, not here.

The 0.18-dev that F33 and F48 measured (dev.1452, 2026-12-03; also in
~/rz on omega) predates the biggest breaks: package conflicts and std.tar
(#37435, 12-04), resinator and translate-c removal (#37912, #37933, 12-07),
and ICF on by default (12-08). Breaking pulls and commits outside the
milestone are in the table too.

| Item | Kind | State | Class | Touches in r-zig | Why |
|---|---|---|---|---|---|
| [#31951](https://codeberg.org/ziglang/zig/issues/31951), pulls #37912, #37933 Windows resources leave zig | issue, pulls | closed 12-07 | BREAKS | `build.zig:1695`, `:1732`, `:2938`, `:2978` (`win32_manifest`); `zigbuild/{make,zip}/build.zig`, `toolchain/pkgconf.zig:123`, `busybox/build.zig:131`, `:295`; `rzig/binutils.zig:1439` (windres); libs `toolchain/src/binutils.zig:135`, `main.zig:102`; flang-pixi `packages/flang{,-rt}-zig/recipe/build.bat` (`zig-rc.exe` as `CMAKE_RC_COMPILER`) | **M**: `zig rc` only prints a notice, `addWin32ResourceFile` is a `@compileError`, `win32_manifest` is gone from std.Build. The manifest gives Rterm and Rscript `activeCodePage` UTF-8; without it they fail under non-ASCII paths (`build.zig:2885`). Replacement: the `ziglang/rc` package or resinator. |
| Pull #37912 `addTranslateC` removed | pull | merged 12-07 | BREAKS | `zigbuild/rpkg/rpkg.zig:104` | Tier-2 Zig packages import R's headers with it (**M**: gone). translate-c is an external package now; tier 2 builds offline (`--system`). |
| [#37589](https://codeberg.org/ziglang/zig/issues/37589) Walker frees handles | issue | closed | BREAKS | 13 sites (`build.zig:4813`, `toolchain/build.zig` ×5, `mirror.zig`, `bootgate.zig`, `fetch.zig`, `fsops.zig` ×2, `vendor.zig`, vendored `tree-hash.zig`); libs 2 | `deinit()` → `deinit(io)` (**M**). F33's first error. |
| Pull #37404 (for [#31332](https://codeberg.org/ziglang/zig/issues/31332)) curated CPU features | pull | merged | BREAKS | `rzig/compiler.zig:425-441`, tests `:1781-1809`; libs `toolchain/src/flags.zig:467`, `:508` | **M**: aarch64 feature `v8a` is now `aclass`, with a new CPU model `armv8a`, so our `-march=armv8-a+crc` → `-mcpu=generic+v8a+crc` is refused. The 11 renamed features in our table still exist. |
| Pull #37435 package conflicts; std.tar rework | pull | merged 12-04 | BREAKS | `zigbuild/tools/fetch.zig:232`, `:912` | **M**: `Diagnostics{ .arena }`, and `extract` takes no diagnostics (`extractDiagnostics`, deprecated). Link targets outside the root are refused; ours stay inside (`linkEntries`). |
| Master std (no item) | std.zig | master | BREAKS / CHANGES | `zigbuild/recommended/build.zig:99`, `toolchain/mirror.zig:124`; 61 hash-map uses, libs 3 | **M**: `std.StringArrayHashMapUnmanaged` is gone (`std.array_hash_map.String`). `StringHashMap`, `AutoHashMap` and friends are deprecated "to be removed after 0.18.0". |
| Commit 8541e8559 ICF on by default, after [#37710](https://codeberg.org/ziglang/zig/issues/37710) | commit | 12-08 | CHANGES (risk) | `build.zig:2851` (libR.so and R's linux binaries, ReleaseFast); libs links that pass CFLAGS | **M**: ELF links get `--icf=all` at `-O1`..`-O3`, `-Os`, ReleaseFast/Small, and `--icf=safe` at ReleaseSafe (`Config.zig:221`, `Lld.zig:933`). **V**: 0.17.1 passes none. `--icf=all` folds functions whose address is taken. Its Windows twin (broken `.llvm_addrsig`, chore-release-11 finding 35) is why rzig sets `/OPT:NOICF`. Package links (`SHLIB_LINK`, no `-O`) stay off. `-Wl,--icf=none` works on 0.18, but **V**: 0.17.1 refuses it, and std.Build has no ICF field (**M**). |
| Pull #37269 `lazyDependency` | pull | merged | CHANGES | `zigbuild/{busybox,make,zip}/build.zig` | Deprecated, "to be removed just before tagging 0.18.0". Use `dependencyLazy`, as toolchain/build.zig already does. |
| [#30893](https://codeberg.org/ziglang/zig/issues/30893) LLVM 23 | issue | closed | CHANGES | `build.zig:2272-2298` (COMPILED_BY, CC_VER), `:2824-2851` | clang 23 has the same major as flang, flang-rt and llvm-openmp (23.1.5). R_compiled_by reports clang 23. The Windows ReleaseSafe workaround covers a TLS crash under LLVM 22 that was never root-caused: retest ReleaseFast. |
| [#37444](https://codeberg.org/ziglang/zig/issues/37444) `-mtune` | issue | closed | HELPS | `rzig/compiler.zig:404-420`, libs `flags.zig:97-102` | zig cc now ignores `-mtune` (pull #37490). Our drops are dead code once 0.17 goes. |
| [#37741](https://codeberg.org/ziglang/zig/issues/37741), [#37802](https://codeberg.org/ziglang/zig/issues/37802), [#37094](https://codeberg.org/ziglang/zig/issues/37094) std.tar traversal | issue | closed | HELPS | `fetch.zig` | Symlink, backslash (Windows) and absolute-name escapes are fixed. fetch.zig checks sha256 first, so this is defense in depth. |
| [#36489](https://codeberg.org/ziglang/zig/issues/36489), [#37620](https://codeberg.org/ziglang/zig/issues/37620), [#37586](https://codeberg.org/ziglang/zig/issues/37586) Io.Threaded children | issue | closed | HELPS | `rzig/tier1.zig:178-183`, `Ctx.zig` | A cancelled wait no longer leaves the child unreaped (tier1's comment avoids cancel for this reason). The cached `/dev/null` fd no longer leaks into children. |
| [#37200](https://codeberg.org/ziglang/zig/issues/37200), [#37338](https://codeberg.org/ziglang/zig/issues/37338) Cache misses | issue | closed | HELPS | dev loop, CI caches (F33) | 0.17 recompiles C after a `touch` with the same content; CPU detection varies on big.LITTLE aarch64 linux. |
| [#37250](https://codeberg.org/ziglang/zig/issues/37250), [#37704](https://codeberg.org/ziglang/zig/issues/37704), [#37724](https://codeberg.org/ziglang/zig/issues/37724), [#37764](https://codeberg.org/ziglang/zig/issues/37764), [#37945](https://codeberg.org/ziglang/zig/issues/37945); [#37527](https://codeberg.org/ziglang/zig/issues/37527) x86_64 Debug backend miscompiles | issue | 5 closed, 1 open | HELPS | rzig debug builds and unit tests on linux-64 | Switch and optional-error miscompiles in the backend of F33's 2 s debug loop. |
| [#36098](https://codeberg.org/ziglang/zig/issues/36098), [#36278](https://codeberg.org/ziglang/zig/issues/36278), [#37683](https://codeberg.org/ziglang/zig/issues/37683); [#37195](https://codeberg.org/ziglang/zig/issues/37195) std.http | issue | 3 closed, 1 open | WATCH | `fetch.zig`, `toolchain/mirror.zig`, libs `alignment.zig` | Fixed: TLS CertificateRequest, `resolv.conf` with no final newline, and `connect` ETIMEDOUT (now `ConnectionTimedOut`, the 133 s case of ZIG_STD_HTTP_FAULTS.md; no code of ours names either error). Open: the pool's `HttpConnectionClosing`. |
| [#36473](https://codeberg.org/ziglang/zig/issues/36473), [#37665](https://codeberg.org/ziglang/zig/issues/37665) Package conflicts, `.paths` | issue | closed; open | WATCH | the seven `build.zig.zon` files | Same fingerprint with a different hash is now a hard error. Checked: patcher is reached twice by the same path, and URL dependencies are naked (no fingerprint). Pull #37340 lets naked packages take `.version`/`.paths` (smaller cmake trees), but their hashes change. |
| [#37436](https://codeberg.org/ziglang/zig/issues/37436), [#31865](https://codeberg.org/ziglang/zig/issues/31865) Mach-O GC of asm subsections; aarch64-windows TLS | issue | closed | WATCH | libs `recipes/zig-openssl` (darwin64, asm on); `rzig/crash.zig:35` (`threadlocal`) | Fixed in 0.18. Not in our records; not checked. |

Checked, no effect: #30875 `bitpack` and the operator-precedence change
(no `packed` in our Zig; rzig built on dev.1452, which has both, F33);
#37402, #37901, #37935 and #37924 (zig libc string and ctype are exported
only for musl and wasi: 0.17.1 `lib/c/string.zig:9`, `ctype.zig:6`); #37763,
#37312, #37382, #37341, #36387, #36388, #37985, #37987, #36061, #37279 (no
use); Elf2 items #36934, #37232-#37234, #37453 and #37786 (**M**: C links
stay on LLD; `preferNewLinkerOverLld` is true only for sparc64); #37534
(build.zig sets no dylib version).

## What to do when we move

1. First pick the Windows resource route, because it touches four
   repositories and R's UTF-8 manifest: the `ziglang/rc` package, resinator
   vendored into rzig and libs, or rzig writing the RT_MANIFEST `.res`
   itself. Add a contract check that Rterm.exe and Rscript.exe embed
   `activeCodePage` UTF-8.
2. Port the mechanical changes on one branch: `deinit(io)` ×15, std.tar
   in fetch.zig, `array_hash_map.String`, `dependencyLazy` ×3, the
   hash-map aliases, and `zig fmt --upgrade`. For translate-c in rpkg,
   give tier 2 an offline copy of the package.
3. Map `-march=armv8-a` to `-mcpu=armv8a` (or `generic+aclass`) in rzig
   and libs, gated on the zig version. Run compiler.zig's tests with both
   zigs.
4. ICF on linux: either rzig adds `-Wl,--icf=none` (gated: 0.17.1 refuses
   it) and build.zig finds a route for libR.so, or we keep ICF and test it.
   Add a contract check: two identical exported functions in a `-O2
   -shared` link keep distinct addresses (`nm -D`).
5. With LLVM 23, retest Windows R.dll in ReleaseFast (`build.zig:2824`),
   `tests/lapack.R` and the reg tests, and the COMPILED_BY string.
6. Rerun F33's configure and F48's pixi-build-zig check on a master newer
   than 2026-12-08. dev.1452 does not have the breaks above.
7. When 0.17 is dropped, delete the `-mtune` filters.

## Open questions

- Which Windows resource route? It is a decision for the user (menu).
- std.Build has no ICF field: how can build.zig turn ICF off for libR.so,
  and is R correct under `--icf=all` (function-pointer identity)?
- Does #31865 affect today's rzig.exe on win-arm64 (crash.zig's
  `threadlocal`, LLVM 22)?
- 23 items are open and there is no due date: recheck at release.
