# b15-native: the native build tools as the default; zip on every OS

Build 15, lane native, implementers 1 and 2, the tester and the review
fixes (2026-11-30). Worktree
wt/b15-native, detached at build14 head 73676a7, pixi.lock 0b512c3435b4
(unchanged by this lane). Specs: b15/scope/native-default.md (items ND-*),
b15/scope/wheel.md WD11, b15/scope/CRITIC.md, b15/DECISIONS.md.
Tags: **V** verified here (code read or command run), **I** inferred,
**A** assumption.

## Goal

The Windows build tools R runs (sh, make, coreutils, zip, pkg-config)
are busybox-w32, GNU make, Info-ZIP zip and pkgconf, built from their
release sources with zig, in `R_HOME/bin/toolchain/usr/bin`, the same
place as on unix: one build-tools group on every OS, no MSYS2 file in a
package, archive or wheel (ND-D1 a). MSYS2 stays one `pixi add` away for
build 15 (r-zig-msys2-tools). (2026-11-30, user: ND-D1 e, MSYS2 removed
now: no r-zig-msys2-tools, R_CUSTOM_TOOLS_PATH for an MSYS2 userland;
see Integration.) Info-ZIP zip joins the unix group too
(WD11 a). And the census of CRAN and Bioconductor Windows build scripts
(ND-6) says which packages need MSYS2.

## The two passes

Implementer 1: ND-1, ND-2, ND-3, ND-8, ND-9, ND-13, ND-14, ND-16, ND-18,
ND-D2, WD11; ND-6's extraction and scan (step 1).

Implementer 2: ND-4 (r-zig's applet launcher: the long tail and `gawk`),
ND-5 (UTF-8 and long-path manifests), ND-6's conclusions (cygpath per
ND-D5 a: a Zig cygpath; a `maps` stress row), ND-7 (stress: native by
default, `--msys-tools` report-only), ND-10 (a patch for lane wheel's
files: N-18), ND-11 and ND-12 (kappa), ND-17 (known limits, no patch),
ND-19 (its code parts), ND-20 (found and fixed), ND-21 (measured; a
user decision, ND-D6), ND-15 (the record; the README, CONVENTIONS,
RELEASE.md and devdocs index texts are in
b15/lanes/native/DOCS-HANDOFF.md for lane docs).

## Decisions

From b15/DECISIONS.md (the user's or the critic's defaults, 2026-11-30),
implemented as written unless a line below says otherwise:

| id | choice | how it is implemented |
|---|---|---|
| ND-D1 a | one build-tools group on every OS; r-zig-msys2-tools as a build-15 opt-in through R's `R_CUSTOM_TOOLS_PATH` and `CMAKE_GENERATOR`; patch 0018 dropped. (2026-11-30, user: ND-D1 e; no r-zig-msys2-tools, see Integration) | zigbuild/toolchain/build.zig, recipe/recipe.yaml, patches 0014 and 0018, build.zig rcmdEnviron |
| ND-D2 | build 14 is published: r-zig-native-tools stays in build 15 as an empty Windows package depending on r-zig-build-tools (exact); build 16 drops it | recipe/recipe.yaml, recipe/test-native-tools.R |
| ND-D4 a | R_ZIG_TOOLCHAIN_ENV's build tools on PATH on every OS, after R's own | Rcmd_environ's third R_ZIG_TOOLS_PATH entry; unix etc/Renviron's third PATH entry with R_ZIG_ENV_ROOT and R_ZIG_TOOLCHAIN_ROOT; Windows sessions: patch 0014's third entry (review R1, N-27) |
| ND-D3 a | a std-only Zig launcher for aliases and MSYS2's long tail; the hot 56 stay busybox copies | zigbuild/busybox/applet.zig (the `applet` artifact of zigbuild/busybox/build.zig), copied by installBusybox under busybox.long_tail (32 names) and busybox.aliases (`gawk`) |
| ND-D5 a | the census decides cygpath | the census has 8 callers, 7 guarded or in a developer branch, smoothbp's unguarded (F12, corrected by F17): a Zig cygpath, zigbuild/busybox/cygpath.zig, in usr/bin (N-15) |
| WD11 a | Info-ZIP zip built with zig for linux and macOS, in usr/bin | zigbuild/zip/build.zig (unix sources and flags), installZip on every OS, the recipe's zip source on every platform |

Defaults of this pass (revisable; who: lane native, 2026-11-30):

| id | question | options (chosen ★) | reason |
|---|---|---|---|
| N-1 | r-zig-msys2-tools' run deps | (a) ★ r-zig-build-tools (exact) + the eleven m2 packages; (b) r-zig-slim + the m2 packages (the spec's text) | MSYS2's set has no pkg-config and no zip (build 14's group had pkgconf and zip beside the m2 tools); the documented `R_CUSTOM_TOOLS_PATH` lists the env's Library/usr/bin, then the build tools' usr/bin, so both must be installed |
| N-2 | CONFIG_SHELL's default | (a) ★ `CONFIG_SHELL="${CONFIG_SHELL-sh}"`; (b) a helper R_ZIG_CONFIG_SHELL | a literal default needs no helper (Renviron's helper rule is for a default that holds a variable), as CMAKE_GENERATOR's literal default |
| N-3 | the m2 code in the toolchain build | ★ removed: usrBin, m2Tool, m2_exclude, Tree.exclude, the fstab constant and etc/'s writer, installNative, BuiltDir.license | no user left; installBusybox installs busybox into usr/ |
| N-4 | zip's unix flags | ★ unix/configure's set (UNIX, UIDGID_NOT_16BIT, LARGE_FILE_SUPPORT, UNICODE_SUPPORT, HAVE_DIRENT_H, HAVE_TERMIOS_H), NO_ASM, -O2 | configure itself cannot run with zig cc's defaults (F2); -O2 is makefile.gcc's and Debian's; the same flag list as Windows otherwise |
| N-5 | verify-toolchain's Windows names | ★ each name an .exe in usr/bin, run from cmd.exe with System32 only (`--help` for busybox's names: only exit 127 or "applet not found" fails; `--version` for make, zip, pkgconf); `[` and `gawk` left out of the list (implementer 2: they and the rest of the long tail are checked from SOURCES' launcher block, N-21) | busybox applets have no `--version`; `[` and `gawk` are ND-4's names |
| N-6 | verify-bundle btTools' `gawk` step | ★ kept; uname -s must now say Windows_NT | the spec (ND-8): gawk comes through ND-4's alias. Until ND-4 lands, verify-package on Windows fails at btTools' gawk step, as a user's `gawk` call would (maps, mapdata: F12). ND-4 landed (implementer 2): usr/bin/gawk.exe is the launcher |
| N-7 | verify-bundle btMix's diff check | ★ accept unified output (`-a`, `+b`) beside the normal one | busybox's sh runs its own diff applet, which prints unified diffs only (I: busybox's diff has no normal format) |
| N-8 | test-native-tools.R's blocks (ND-9) | ★ test-build-tools.R gets what needs no compiler (sh says Windows_NT, make Windows32, busybox's names and copies, SOURCES, zip and utils::zip on every OS, `sha512sum --status -c` from R, R CMD's sh/make/CONFIG_SHELL/CMAKE_GENERATOR, no MSYS DLL on R_ZIG_TOOLS_PATH); a package through make with C++ stays test-toolchain.R's (make_ref), R CMD INSTALL --build CT1's (lane recipe) | test-build-tools.R asserts that no compiler is there (its r-zig-compilers check) |
| N-9 | README | ★ only the build-tools, r-zig-msys2-tools and r-zig-native-tools bullets, the Windows Rtools bullet and the on/off list (ND-13, ND-16, ND-D2) | the rest (standalone build-tools paragraph, win-arm64 emulation note, Git Bash note, consume-test text) is ND-15's |
| N-10 | busybox patch 0003's header ("native/bin's sha512sum.exe") | ★ unchanged | it records where the failure was (b14-review F-C11); changing a shipped patch text changes the corresponding source for no behaviour |
| N-11 | test-compilers.R and test-preflight.R | ★ their narrow()'s Windows usr_bin entry and their "no build tools" boundary look at R_HOME/bin/toolchain/usr/bin as well as m2's Library/usr/bin | the build tools' new place; lane recipe's SF2 later moves these helpers into test-env.R |

Defaults of implementer 2 (revisable; who: lane native, 2026-11-30):

| id | question | options (chosen ★) | reason |
|---|---|---|---|
| N-12 | SOURCES for r-zig's own launcher and cygpath | ★ their own block: `package: r-zig`, `version: 1` (busybox.zig's own_version, raised with a change to either), the zig build, `url:` this repository, `license: MIT`, `source:` the repository, `feedstock:` the repository and the two files; LICENSES/r-zig/LICENSE, the checkout's LICENSE or, in the conda build's work directory, recipe.yaml's licenses/r-zig/LICENSE; (b) put them in busybox-w32's block | they are not busybox's code or licence; verify-toolchain wants a block and LICENSES/ per package; every file line still has its sha256 |
| N-13 | the long tail | ★ the names MSYS2's usr/bin had at 73676a7 (the CI build-tools zip, 120 files) that busybox builds on both arches and that are not in the 56: `[ base64 cksum comm dd du expand fold id join link nl nproc paste printenv readlink realpath seq sha384sum split stat sum tac timeout truncate tsort unexpand unlink whoami yes uncompress zcat` (32), alias `gawk` -> `awk`; MSYS2 names busybox lacks stay absent (arch, csplit, fmt, mkfifo, mknod, nice, nohup, pr, sha224sum, gkill, gzip's z* scripts but zcat; hostname is System32's) | parity with build 14's default set where busybox can answer (ND-4); a unit test checks each name's CONFIG_ symbol in both configs and that no name is rzig's or `strings` |
| N-14 | the launcher's behaviour | ★ its long module name (GetLongPathNameW: R starts by the 8.3 name), `"<dir>\busybox.exe" <applet> <its command line after argv[0], unchanged>`, standard handles inherited, Ctrl+C ignored (busybox gets it), busybox in a job object with KILL_ON_JOB_CLOSE and SILENT_BREAKAWAY_OK (as distlib's and uv's launchers), exit with busybox's code; 127 and a message when busybox.exe cannot start | no re-quoting, so busybox parses the same arguments; a killed launcher leaves no busybox (F21) |
| N-15 | cygpath's `-u` | ★ `C:/dir`, the form busybox's sh and pwd use; (b) MSYS2's `/c/dir` | busybox's applets take no `/c/dir` (patch 0001: applet arguments unchanged), so delta.sharing's guarded `cygpath -u` would hand cp a path it cannot read; with `C:/dir` every census caller gets a path both sh and native programs read. `-p` lists come back `;`-separated (busybox's PATH separator) |
| N-16 | where the manifests live | ★ the same 10-line text in zigbuild/make/build.zig, zigbuild/zip/build.zig and zigbuild/busybox/build.zig (launcher and cygpath), a toolchain-test test (pkgconf.zig) that each holds pkgconf.zig's literal | three build roots cannot share a file (the spec's ND-5 design) |
| N-17 | ND-7's flags | ★ `--native-tools` and `--msys-from-tree` removed (an unknown option is an error); on Windows the env's Library/usr/bin and Library/mingw-w64/bin are always off PATH; `--msys-tools`: R_CUSTOM_TOOLS_PATH = the libraries env's Library/usr/bin, the build tools' usr/bin, the extras' cmake/bin (N-1's user setup), CMAKE_GENERATOR=MSYS Makefiles, the env's directories on PATH, conda legs add r-zig-msys2-tools; report.json `build_tools` (r-zig or msys2) in place of msys_from_tree/native_tools; stress.yaml input `msys_tools` (12 inputs, 13 with lane stress's strict) | the spec's ND-7; the MSYS2 dir first and the build tools after it gives the pkg-config and zip MSYS2's set lacks |
| N-18 | ND-10 in make-wheel.py and wheel-test-windows.py | ★ a patch against lane wheel's files (b15/lanes/native/ND-10-wheel.patch: `git apply --check` clean on wt/b15-wheel), not an edit here; (b) edit this worktree's 73676a7 copy | lane wheel owns both files (CRITIC 1.3, its HANDOFFS §1); this worktree's copy is far behind theirs, an edit here would only conflict |
| N-19 | ND-20's cause in busybox's usage text | ★ usage_h.zig drops the `\r` a Windows host's text-mode stdout adds before each `\n` (no usage text has its own); (b) a busybox patch for binary stdout in applets/usage.c | ours, Zig, no new patch to busybox (F18) |
| N-20 | ND-17 | ★ record the limits (DOCS-HANDOFF §2), no busybox patch | the census has one applet file argument with `/c/` (Rtinycc's `find /c/Windows/System32`, its own warning when empty) and two `$(wildcard /c/...)` in make (RoBMA, BayesTools: GNU make's, not busybox's; they need JAGS, absent either way); no case a busybox patch would fix for a package that otherwise builds |
| N-21 | ND-19's code part | ★ verify-toolchain.sh checks `uname -m` (x86_64 or aarch64 by PLAT) and every usr/bin exe's PE machine; the ND-10 patch's wheel-test-windows.py checks `uname -m` and windows_tags dies on a mixed machine; build.yaml's emulation timeouts unchanged | no CI timing with the native tools on windows-11-arm yet (the spec: no timeout change without that evidence) |
| N-22 | ND-6 step 3 | ★ one stress row, `maps` (all OSes): its Makefile.win's `AWK = gawk` makes the world2 database, which the smoke reads | the census's one package that fails without the gawk alias and builds with no SDK; smoothbp (cygpath) needs Rust on Windows, absent from the stress env (U-S1) |
| N-23 | pixi.toml's MSYS2 comments | ★ rewritten (comments only): the m2 packages serve the repository's bash scripts and the stress `--msys-tools` leg; R's group copies none | they said the build-tools group copies the m2 trees; no lock change |

Defaults of the review stage (revisable; who: lane native, 2026-11-30;
the review's items R1-R8 are under "Review stage" below):

| id | question | options (chosen ★) | reason |
|---|---|---|---|
| N-24 | R7: the stress `--msys-tools` tree legs put the stress env's Library/usr/bin first, which has m2-zip, m2-unzip and m2-diffutils beyond r-zig-msys2-tools' eleven | (a) ★ say so: stress.R's comment, the report's "Build tools: MSYS2" line on tree legs, stress/README.md; (b) a directory with r-zig-msys2-tools' files alone for tree legs; (c) the build tools' usr/bin before the MSYS2 dir on tree legs | report-only leg, removed in build 16; (b) is new code for it and (c) is not the documented user setup; the conda legs are exact; pixi.lock (the env's m2 set) is not this lane's |
| N-25 | R8: the commit split | (a) ★ the toolchain layout, R's PATH and defaults (build.zig, patches) and the recipe with its tests in one feat commit; the verify scripts a test commit in the same PR; the record states what holds per commit; (b) the verify scripts in the feat commit too (no test commit); (c) keep the split, drop the claim | (a) makes every claim true: the feat commit builds and its recipe tests pass alone; the repository's history splits feat and test (c56fa96, 41e75f5); CI runs once per PR (Velocity rule) |
| N-26 | R2: make-wheel.py's unix texts after WD11 | (a) ★ ND-10-wheel.patch (lane wheel's files) gains WD11's unix texts and lane wheel's pixi.toml wheel comment; (b) edit this tree's make-wheel.py | N-18: lane wheel owns the files; this tree's copy is 73676a7's, and lane wheel's W3 already takes the licence from usr/SOURCES |
| N-27 | R1: Windows R sessions and R_ZIG_TOOLCHAIN_ENV | (a) ★ patch 0014's session line gains the third entry, as Rcmd_environ (R_ZIG_TOOLCHAIN_ENV's Library/lib/R/bin/toolchain/usr/bin; unset or empty: R's own env's, R_HOME's great-grandparent, spelled without ".."); (b) a recorded deferral (a user decision) | ND-D4 a says every OS, and unix's Renviron gives it to sessions too; five lines of R, no helper |
| N-28 | R3: the launcher's Ctrl+C | (a) ★ a console handler that returns TRUE; (b) NULL (ignore), as before | a NULL handler's ignore flag is inherited by busybox, which then ignores Ctrl+C (F44); Python's py launcher and uv's trampoline use a handler |

## Decision for the user (ND-21: the hot list's size)

Measured (F23, F24): the Windows build-tools archive shrinks from build
14's 35.4 MB (MSYS2's usr/ 10.5 MB + native/ 24.8 MB, compressed) to
about 25.8 MB (win-64) and 23.2 MB (win-arm64), but it is 2.4 times
build 14's default MSYS2 usr/ (10.5 MB). On disk 45.1 MB and 38.6 MB:
busybox.exe and its 56 copies are 42 MB of it. A .conda stores the
copies once (b14-l4 F9), a .zip and a wheel compress each copy again.
With BATCH_MODE_ONLY_SHELL make runs every recipe through sh, and inside
sh every applet runs in the process; a copy matters only for a program
started directly (R's system2(), CMake's execute_process, xargs' and
find's children), where the launcher costs one more process start.

- ND-D6 (a) ★ busybox copies for sh and bash only (make's every recipe,
  CONFIG_SHELL, R's `R CMD sh`), the launcher for the other 54 hot names
  too: 8.2 MB on disk and a 4.4 MB .zip on win-64 (busybox.exe 0.74 MB x
  3 + 87 launchers x 55 KB), 3.7 MB and 2.0 MB on win-arm64 (11 KB
  launchers) (F24). The 8.3-name patch 0003 then matters only for sh and
  bash.
- (b) keep the 56 copies (this tree; 25.8/23.2 MB archives, 25 MB
  build-tools wheels).
- (c) copies for a short hot set measured on kappa (the names R's own
  makefiles and configure scripts start directly), the launcher for the
  rest.

Not implemented by the lane: the spec makes it the user's call. The
user chose (a), "if there are no major problems to that approach"
(2026-11-30); the integration implemented and checked it (section
"Integration", ND-D6).

## Findings

| id | tag | finding and evidence |
|---|---|---|
| F1 | V | zigbuild/zip builds for x86_64/aarch64 linux-gnu (glibc 2.17 floor), macOS (13.0) and windows-gnu with conda-forge's and upstream's zig 0.17.1 (delta, `bin/zip-matrix.sh`): 12/12 ok, 2-11 s each, no build path in any exe (grep count 0); windows x86_64 byte-identical from both zigs (2d3eead0efcc), linux 180,720/180,440 B (cf/upstream); `zig build test` (the host zip stores a file and lists it back with `-sf`) ok with both |
| F2 | V | Info-ZIP's unix/configure cannot be run with zig cc: its probes (`main(){ rmdir(); }`) fail under C99's implicit-function errors and it adds NO_RMDIR, NO_STRCHR, NO_ERRNO, NO_DIR and more. With a C89 wrapper (`-std=gnu89 -Wno-implicit-int ...`) it gives `-DUNIX -O3 -DUIDGID_NOT_16BIT -DLARGE_FILE_SUPPORT -DUNICODE_SUPPORT -DHAVE_DIRENT_H -DHAVE_TERMIOS_H`, OBJA empty (delta, ~/rz/b15-native/zipcfg) |
| F3 | V | the linux zips run on a host with no zip: python:3.12-slim (amd64) and its linux/arm64 image under qemu, both zigs' builds: `zip -v` "This is Zip 3.0", `zip -qr` of a tree with a UTF-8 file name, Python's zipfile lists it, testzip() None; `command -v zip` empty in the image |
| F4 | V | `zig build --build-file zigbuild/toolchain/build.zig test` with both zigs: 20/20 steps (CONDA_PREFIX the base env); `zig fmt --check` of zigbuild/toolchain, zigbuild/zip, zigbuild/busybox/build.zig, rzig's check.zig and groups.zig clean |
| F5 | V | `pixi run --locked rzig-test` on delta: conda-forge zig 250/250 tests, check-test 67 passed, link-objects ok; upstream zig (ZIG_BIN) 250/250, 67 passed, link-objects ok |
| F6 | V | the R patch series (17 patches, 0018 gone) applies to a pristine R 4.6.2 with `patch -p1 -f -F0` with no offset, fuzz or .rej (`bin/patch-series.sh`); install.R, Rprofile.windows and Common.R parse |
| F7 | V | `rattler-build 0.80.1 build --render-only` for all six subdirs: linux-64, linux-aarch64, osx-64, osx-arm64 7 outputs (slim, compilers, build-tools, extras, toolchain, tcltk, recommended), win-64 9 (+ native-tools, msys2-tools), win-arm64 8 (no tcltk: lane recipe's gap 2.1 makes it 9). r-zig-build-tools' licence: unix `GPL-3.0-or-later AND Info-ZIP`, Windows `GPL-2.0-only AND GPL-3.0-or-later AND Info-ZIP AND ISC AND ZPL-2.1`; make-src and zip-src are sources on every subdir |
| F8 | V | shellcheck 0.11.0 `-S warning -x` on the seven changed shell scripts: 16 findings, 17 at 73676a7; the one gone is an SC1011 in verify-bundle.sh (an apostrophe in a message this lane rewrote); no new one |
| F9 | V | every recipe/test-*.R parses (R 4.6.2 on delta) |
| F10 | V | the census (ND-6 step 1, b15/cran-scan/): CRAN's and Bioconductor 3.23's PACKAGES (2026-11-30): 5,722 + 524 = 6,246 NeedsCompilation packages, all downloaded and read; 24 are OS_type unix. 2,625 have a Windows build file: configure.win 526, configure.ucrt 5, cleanup.win 161, cleanup.ucrt 3, src/Makevars.win 2,333, src/Makevars.ucrt 114, src/Makevars.win.in 119, src/Makefile.win 18; 560 run a Windows script (configure or cleanup .win/.ucrt); 240 have a unix configure and no Windows one |
| F11 | V | busybox ash (upstream busybox 1.37's, ASH_BASH_COMPAT, the same ash code; busybox-w32's config has ASH_BASH_COMPAT=y too) rejects bash arrays (`A=(x y)`, `${A[@]}`), `declare -A`, `local -a`, `mapfile`, `read -a`, here-strings `<<<`, `${!x}`, `${v^^}`, `${v,,}`, `|&`, `select`, `[[ -v`; `${BASH_SOURCE[0]}` prints "bad substitution" and expands to nothing without stopping the script. It accepts `[[ == MINGW* ]]`, `[[ =~ ]]`, `sort -V`, `<(...)`, `function f()`, `source`, `$'..'`, `pipefail`, `${v//a/b}`, `${v:1:2}`; brace expansion stays literal (bin/ash-probe*.sh in docker on delta) |
| F12 | V | census scan (windows-scan.tsv, 446 lines; the table below): 9 packages fail with busybox's sh and GNU make for Windows where MSYS2's set built them; cygpath is called by 7 packages, every call guarded (`command -v cygpath`, `|| echo`) or in a developer branch (arrow's ARROW_HOME), so no package needs a cygpath. **Corrected by F17** (8 packages, smoothbp's unguarded) |
| F13 | V | busybox-w32's configuration has these long-tail applets (they run inside its sh): nproc, paste, readlink, realpath, seq, stat, tac, base64, rev, dd, bzip2, bunzip2, wget, id; not hostname (System32's hostname.exe answers) (zigbuild/busybox/config/x86_64.config) |
| F14 | V | make-wheel.py takes the build-tools group by prefix (`bt_dirs`), so a tree without etc/ only drops etc/ from the Windows wheel; but its unix licence is hard-coded to make's (`MAKE_LICENSE`, LICENSES/make/COPYING only, :694-699): with WD11 the unix r-zig-build-tools wheel would carry zip without its licence until the wheel lane's W3 refactor (licences from usr/SOURCES on every OS) lands |
| F15 | V | implementer 2, delta, `bin/win-matrix.sh` (logs/win-matrix-1.log): zigbuild/busybox (busybox.exe, applet.exe, cygpath.exe), zigbuild/make and zigbuild/zip for x86_64- and aarch64-windows-gnu with conda-forge's and upstream's zig 0.17.1: 12/12 ok, no build path in any exe. The launcher is 56,320 B on x86_64 (38 KB of .text: zig's x86_64 Windows start code; std.debug.no_panic changes nothing) and 11,264 B on aarch64; cygpath 65,024 and 18,944 B; both byte-equal from either zig. PE machines 0x8664 and 0xaa64 |
| F16 | V | the manifests (ND-5): make.exe, zip.exe, applet.exe and cygpath.exe hold pkgconf.zig's manifest text (activeCodePage UTF-8 and longPathAware, grep of each exe, F15's builds); busybox.exe holds its own (activeCodePage, no longPathAware: busybox's resources.rc). zip's win32/zip.rc has no manifest (no duplicate resource). toolchain-test checks the four literals equal |
| F17 | V | census correction to F12: smoothbp 0.2.8's src/Makevars.win.in:18 `VENDOR_PATH = $(shell cygpath -m "$(CURDIR)")/vendor` is not guarded. Without a cygpath it is `/vendor`, the directory its cargo config then names for its vendored crates (I: cargo fails or goes to the network). So ND-D5 a's rule ("if any script calls it") ships one (N-15). The other 7: fastPLS, highs, QCA, r2sbml (-m, guarded; r2sbml's only inside `MINGW*|MSYS*|CYGWIN*`), koopman.dmd (-m, `|| echo`), delta.sharing (-u, guarded, CARGO_TARGET_DIR only), arrow (ARROW_HOME, developer) |
| F18 | V | ND-20, cause 1 (b14-l4 F35): busybox's usage texts. applets/usage.c write()s them to stdout, which on a Windows host is the C runtime's text mode: each `\n` became `\r\n` in the output usage_h.zig embedded. 73676a7's CI busybox.exe (upstream zig, windows-latest, a native build) has 1,401 `\r\n` in .rdata, delta's cross build 36; .rdata 165,224 against 163,864 B (1,360), the same strings and imports otherwise (scratch nd20, Python PE reader). Fixed in usage_h.zig (N-19); delta's cross builds are byte-equal before and after the fix (both zigs, both arches) |
| F19 | V | ND-20, cause 2: conda-forge's win-64 zig (zig_impl_win-64 0.17.1 66d57dd_0, the lock's) ships modified mingw-w64 files: crt/gccmain.c (zig-feedstock's guard against a malformed `__CTOR_LIST__` from flexlink, which prints `[W7R] gccmain refuse:...` on stderr then and is silent otherwise), crt/crtexe.c, two .def.in files, and std/posix.zig, std/debug/SelfInfo/Windows.zig, std/Build/Cache/DepTokenizer.zig; linux-64's conda-forge zig differs from upstream in setjmp.h. Every Windows exe linked by conda-forge's win-64 zig has the guard: 73676a7's CI busybox (conda-forge zig) holds both `[W7R]` strings, upstream's none; delta's cross build with that lib dir (ZIG_LIB_DIR) holds them too (59b4683ab138 with conda-forge's linux zig, d4279f7911d3 with upstream's). Not a defect: a conda-forge quirk, recorded (both zigs rule: no workaround needed) |
| F20 | V | delta: conda-forge's and upstream's zig 0.17.1 (linux-64 hosts) give different bytes for busybox.exe (both arches) and for make.exe and zip.exe on aarch64; equal for make.exe and zip.exe on x86_64, applet.exe and cygpath.exe (F15). Each SOURCES records its own sha256 |
| F21 | V | kappa (win-64, ACP 1252), delta's x86_64 cross builds (conda-forge zig; the launcher e4031edd3952, before its overlap-safe copy of its own path, the only change since: the final cc3d44e82a45 ran in F29 and F32) in a bin/ with PATH = bin + System32, from cmd.exe (logs/kappa-probe/probe.log, kill.log): `seq -s ", " 1 3` gives `1, 2, 3`; `gawk "BEGIN { print 6 * 7 }"` 42, piped stdin `b`, `\"q\"` gives q, `exit 3` gives errorlevel 3; nproc 12; `stat -c %s` 7; `[ 1 -eq 1 ]` 0 and `[ 1 -eq 2 ]` 1; sha384sum started by its 8.3 name SHA384~1.EXE hashes the file; a launcher without busybox.exe beside it: `r-zig applet launcher: cannot start busybox.exe beside it (Windows error 2)`, exit 127; a launcher under a name busybox lacks: `applet not found`, 127; cygpath `-m "/c/r z/x"` C:/r z/x, `-w C:/r/x` C:\r\x, `-u C:\r\x` C:/r/x, `-w -p /c/a:/d/b` C:\a;D:\b, `-am sub\..\t.txt` the absolute path, `-l` an error, exit 1; make (with the manifest) runs a recipe `seq 2 && gawk ... && nproc > /dev/null && echo mk-ok`. A running launcher (`yes`) killed by taskkill: its busybox.exe is gone 2 s later (1 before, 0 after; the job object) |
| F22 | V | ND-5 on kappa (ACP 1252), the same probe, a directory `u-ü中`: 73676a7's make.exe (no manifest) `make -C <dir>`: `*** C:\...\u-�?: Invalid argument.  Stop.`, exit 2; the new make.exe: `made in u-ü中`, exit 0. 73676a7's zip.exe `-r9Xq <dir>\a-old.zip d`: `zip I/O error: Invalid argument`, `Could not create output file (.../u-�?/a-old.zip)`, exit 15; the new zip.exe writes a-new.zip, busybox's unzip lists d/ and d/f.txt. The test bites: without the manifest a path outside the system code page breaks both |
| F23 | V | ND-21, delta (bin/size-estimate.sh: usr/ laid out as the toolchain build does from F15's exes and 73676a7's pkgconf, `zip -qr` as package-standalone.sh; licences left out): win-64 95 files, 45.1 MB on disk, 25.8 MB zip (both zigs within 6 KB); win-arm64 38.6 MB, 23.2 MB. 73676a7's CI archive: 35.4 MB (win-64; usr/ MSYS2 22.5 MB on disk, 10.5 MB compressed; native/ 43.3 and 24.8 MB), 33.5 MB (win-arm64). The launchers add 1.9 MB on disk on win-64 (33 x 56 KB), 0.4 MB on win-arm64 |
| F24 | V | ND-D6 (a)'s layout, the same way: busybox copies for sh and bash only, the launcher for the other 87 names: win-64 8.2 MB on disk, 4.4 MB zip; win-arm64 3.7 MB, 2.0 MB |
| F25 | V | omicron (osx-arm64, conda-forge zig, this worktree, 2026-11-30; logs/omicron/): `build` 114 s, `verify-tree` ("etc/Renviron puts bin/toolchain/usr/bin, cmake/bin and R_ZIG_TOOLCHAIN_ENV's build tools first on PATH"), `toolchain` (`usr/ (make (built), zip (built))`, zip built natively on macOS), `verify-toolchain` ("6 Mach-O files ... minos <= 13.0"; "usr/bin/make 4.4.1 and usr/bin/zip 3.0, the versions SOURCES records; zip writes an archive it lists"), `toolchain-test`, `rzig-test` (250/250 unit tests, fetch tests 5/5), ND-18 (`R CMD sh` and a session with R_ZIG_TOOLCHAIN_ENV=dist/toolchain name its usr/bin's make and zip; the base alone finds macOS's /usr/bin/make and zip; R_ZIG_TOOLCHAIN_ENV empty is unset), compile-tree + recipe/test-build-tools.R with the compile tree's Rscript: every unix block ok (zip is SOURCES' file and utils::zip() runs it). Closes implementer 1's macOS Not verified for osx-arm64. zig's lazy fetches (make, zip, cmake) were seeded into the env's zig cache: LuLu holds the build runner's own fetch (the rules' note) |
| F26 | V | omicron-rosetta (osx-64 under Rosetta: a copy with pixi.toml platforms = osx-64, `--frozen`, its own detached envs; logs/omicron-x64/): `build` 526 s, `verify-tree` (the Renviron line), `toolchain` (`usr/ (make (built), zip (built))`, zip a Mach-O x86_64 built natively), `verify-toolchain` (closures minos <= 13.0; make 4.4.1 and zip 3.0 as SOURCES records; zip writes an archive), `toolchain-test`, `rzig-test` (250/250), ND-18 and test-build-tools.R (every unix block ok) |
| F27 | V | ND-20 after the fix, kappa (win-64), PyPI's upstream zig 0.17.1 (win_amd64 wheel, fetch-zig's sha256 69c3dfc3...), `zig build` in zigbuild/busybox (logs/kappa-nd20/): applet.exe (cc3d44e82a45) and cygpath.exe (7e5845030eb7) byte-equal to delta's cross builds; busybox.exe 9e4a469ad472 against delta's c58db483d3cc: .text, .data, .pdata, .rsrc, .reloc equal, .rdata the same size with the same 36 `\r\n` (F18's 1,360 bytes gone), 4 bytes differ: two 80-bit x87 constants of sqrt(2) whose mantissa ends `...f9de6800` on the Windows host and `...f9de6484` on linux (the Windows-hosted build has them at double precision), and .buildid (its hash). An explained difference (I: LLVM folds the libm calls of zig's mingw-w64 math sources, which zig compiles on the build host, with the host's libm, whose long double is double on Windows); not a path or a time, so nothing to fix in zigbuild/busybox |
| F28 | V | ND-20 with conda-forge's zig: kappa's toolchain build (`pixi run toolchain`, the env's conda-forge win-64 zig, this worktree) gives busybox.exe 59b4683ab138, byte-equal to delta's cross build with conda-forge's linux zig and the win-64 package's lib dir (F19); the launcher cc3d44e82a45 and cygpath 7e5845030eb7 byte-equal to delta's. So with usage_h.zig's fix a native build is the cross build, given the same zig lib dir (b14-l4 F35 closed) |
| F29 | V | kappa chain 1 (win-64, this worktree, the heavy lock 02:11-, logs/kappa-chain1/): `build` ok (10 min), `toolchain` ok (`usr/ (busybox-w32 (built), r-zig (built), make (built), zip (built), pkgconf (built))`; SOURCES' r-zig block: `license: MIT`, `feedstock: https://github.com/luciorq/r-zig-pixi zigbuild/busybox/applet.zig zigbuild/busybox/cygpath.zig`, `file: applet.exe -> bin/gawk.exe cc3d44e8...`; LICENSES/{busybox-w32,make,pkgconf,r-zig,zip}; 95 exes in usr/bin), `verify-toolchain` ok after a fix of its own cygpath comparison (the expected text's trailing space): "69 tools run with PATH = System32; busybox.exe and 56 copies, 33 launcher names; every exe win-64's; sh says Windows_NT x86_64; make 4.4.1; zip 3.0, an archive unzip lists; cygpath; pkgconf; no MSYS DLL", `toolchain-test` ok, `compile-tree` ok, and recipe/test-build-tools.R with the compile tree's Rscript (PATH = System32 alone): every block ok, among them the session's make (patch 0014), R CMD's sh, make, CONFIG_SHELL sh and CMAKE_GENERATOR Unix Makefiles and R_ZIG_TOOLS_PATH's three entries (Rcmd_environ), busybox's 57 names, "the launcher's 33 names (gawk as awk, seq, nproc, stat, sha384sum by its 8.3 name) and cygpath from R", B39's names, `sha512sum --status -c` from R; `package-toolchain`: R-4.6.2-win-64-build-tools.zip 25,828,285 B (F23's estimate 25.8 MB; 73676a7's 35,388,050), compilers 94,417,976, extras 8,150,073; `verify-package` ok (rc 0, 2:34-2:50), both passes (TC/zig 344 s, ZIG_BIN 379 s), all four scenarios: R CMD's PATH (bin\x64, usr/bin, cmake/bin, R_ZIG_TOOLCHAIN_ENV's), btTools' 22 steps through the group's sh with gawk (the launcher), btPc, UserNM, and with Git for Windows' MSYS first (MSYSTEM=MINGW64) and after: the packages build, R CMD sh says Windows_NT, btMix's diff and cygpath (`cygpath -m /: /`, the group's) run from the group's sh, no MSYS failure. Closes implementer 1's Windows Not verified for the toolchain build, Rcmd_environ, patch 0014, test-build-tools.R and verify-toolchain's and verify-bundle's Windows blocks (win-64) |
| F30 | V | kappa's `verify-tree` failed on one file: `Library/lib/R/library/base/R/base.rdx (its objects, uncompressed): C:/Users/admin/AppData/Local/R/win-64-zig/4.6`. That directory (R_LIBS_USER's default, patch 0001) exists on kappa, empty, made 2026-11-29 23:02 by another lane's run; the R session that writes base's lazy-load database keeps `.libPaths()`'s state, which then holds it (I). A host leak of R's build whenever the builder's default user library exists (CI's fresh runners have none), not of this lane's change; verify-tree catches it. Lane recipe or rzig: build R with R_LIBS_USER pointing at no directory (X-9) |
| F31 | V | ND-12, R's recommended packages through the build tools (kappa chain 2, the compile tree, 3:32-3:37, logs/kappa-chain2/): `pixi run recommended` installs R's 15 into dist/recommended (rc 0, under 5 min); Matrix goes to make ("rzig build: Matrix needs make: src/Makevars has a rule or target line") and its SuiteSparse sub-makes run as `.../bin/TOOLCH~1/usr/bin/make.exe clean all ...` (the build tools' GNU make, by its 8.3 path), the rest through rzig build; `verify-recommended` ok: the 15 packages only, 13 binaries each loading the base's or the system's DLLs, no build path |
| F32 | V | ND-7 on kappa (chain 2, the compile tree, the stress env, STRESS_TSV of 12 rows: curl, openssl, xml2, Rmpfr, nloptr, Rcpp, s2, igraph, Rhdf5lib, zigcmake, maps, RcppParallel; `--jobs=4`; logs/kappa-chain2/report-*.md, *.json): the default leg says "Build tools: r-zig (busybox-w32, GNU make, zip, pkgconf; no MSYS2 on PATH)", report.json `build_tools: r-zig`, 12 ok, 0 unexpected, 17 dependencies ok, 21.1 min; `--msys-tools` says "Build tools: MSYS2 (opt-in: ...)", `build_tools: msys2`, cmake found as `/c/Users/...` (MSYS2's sh answers `command -v`), 12 ok, 0 unexpected, 21.1 min. Row for row equal: igraph 3.56/3.58 min, Rhdf5lib 4.89/5.01, RcppParallel 1.45/1.45, zigcmake (Unix Makefiles / MSYS Makefiles) ok on both, maps ok on both (the default through usr/bin/gawk.exe). A first attempt of both legs stopped at once on this lane's own TSV (it lacked the header row: "replacement has 0 rows"), not the harness |
| F33 | V | ND-12's probes on kappa (the compile tree's Rscript, PATH = R's toolchain usr/bin and cmake/bin, then System32: Rprofile's session line; ZIG_BIN the toolchain tree's zig; logs/kappa-chain2/probes2.log): Sys.which finds sh, make, zip, gawk, cygpath and pkg-config in R's usr/bin; `install.packages(c("ps", "processx"), type = "source", Ncpus = 2)` ok (106 s); pkgbuild, Rcpp from source ok; `pkgbuild::has_rtools(debug = TRUE)` TRUE ("Found in Rtools 4.5 installation folder": kappa has Rtools45 installed, so this says nothing about a machine without it); `pkgbuild::check_build_tools(debug = TRUE)` compiles foo.c through R CMD SHLIB and says "Your system is ready to build packages!"; `Rcpp::sourceCpp` ok; a local package whose configure.win runs uname, gawk and cygpath ("probepkg: uname Windows_NT x86_64; gawk 2; cygpath C:/Users/admin/AppData/Local/Temp/.../probepkg") and whose Makevars.win has a sed rule: `R CMD INSTALL --build` ok and writes its zip, `R CMD build` + `R CMD check --no-manual` with its tests ok; `utils::zip` ok. pak from source failed outside the build tools: its embedded zip package downloads rwinlib's zip.exe from GitHub, which answered HTTP 503 then (fail-network); so `pak::pkg_install()` was not probed. The first probe run had no zig (this lane's ZIG_BIN lookup named a zig.exe the env does not have: rzig's "no zig" text, as it should) |

### The census table (ND-6, F12)

Windows build files of the 6,246 packages and the scripts they name,
checked against busybox's sh, GNU make for Windows and the 56 busybox
names (F11, F13). "native": with this lane's default; "MSYS2": with
build 14's set (r-zig-msys2-tools).

| package | file | construct | native | MSYS2 | note |
|---|---|---|---|---|---|
| Rduckhts | configure.win:115-121 | `case $(uname -s) in *MINGW*\|*MSYS*\|*CYGWIN*) ;; *) exit 1` | fails ("Unsupported Windows build shell: Windows_NT") | builds | needs MSYS2 or a package change |
| maps, mapdata | src/Makefile.win:3-4 | `AWK = gawk` | builds since implementer 2 (I): usr/bin/gawk.exe, the launcher (F21); before: fails (no gawk) | builds | stress row `maps` (N-22) |
| smoothbp | src/Makevars.win.in:18 | `VENDOR_PATH = $(shell cygpath -m "$(CURDIR)")/vendor`, unguarded (F17) | builds its vendor path since implementer 2 (I): usr/bin/cygpath.exe; before: `/vendor` | builds | needs Rust on Windows (cargo), not in the stress env |
| abess | configure.win:3 | `$(cd $(dirname ${BASH_SOURCE[0]}); pwd)` | fails (I): bad substitution, SCRIPT_DIR = $HOME, then `Rcpp::compileAttributes()` there | builds | |
| glmbayes, glmbayesCore, nmathopencl, opencltools | configure.win | arrays, `declare -A`, `read -a`, `<<<`, `${!x}` | fails (syntax error) | builds | OpenCL SDK packages |
| RoBMA, BayesTools | src/Makevars.win(.common), .ucrt | `$(wildcard /c/progra~1/JAGS/JAGS-*)` | JAGS not found unless JAGS_ROOT is set (GNU make for Windows reads no /c/ path) | finds it | stop with their own message |
| rlibkriging | tools/build.sh, src/Makevars.win | uname MINGW/MSYS branches, `[[ ]]`, a bash script from `$(shell)` | other branch (unix include paths, no CRLF fix) (I) | builds | risk, not a sure failure |
| Rtinycc | configure.win:114 | `find /c/Windows/System32 ...` | finds nothing (busybox applets get /c/ arguments unchanged, patch 0001) | finds | its own warning, a later step may fail (I) |
| fastPLS, QCA | configure.win | glob over /c/... (CUDA, gurobi) | optional SDK not found | found if installed | degraded, not a failure |
| ceres, talib | configure.win | `-G "MSYS Makefiles"` | expected to build (I): busybox patch 0001, as RcppParallel's stress row | builds | |
| highs, openfhe.R, scip, Uno, tfevents | configure.win, Makevars.win | `bash <script>` | expected to build (I): busybox's bash; their scripts use no construct of F11 | builds | |
| r2sbml | tools/cmake_call.sh | perl | fails | fails | no perl in either set: not a change |
| Rblpapi, cgvR, sd2R | configure.win, Makevars.win | curl (wget after) | System32's curl.exe | MSYS2 has none either | unchanged |
| ggmlR, randompack, talib, Rbowtie, RsimdDispatch | configure.win, Makefile.win | `uname -m` | win-arm64: aarch64 (MSYS2's emulated tools said x86_64) | x86_64 | arm64 paths change, I |
| 34 packages | various | Rtools paths (`$(MINGW_PREFIX)`, RTOOLS45_HOME, x86_64-w64-mingw32.static.posix) | as with MSYS2 | as native | Rtools' library tree, absent either way |

The installs of these packages on kappa in both sets (ND-6 step 2) and
new stress rows (step 3) are implementer 2's. Data, scripts and the
column layout: b15/cran-scan/ (LAYOUT.txt); lane rzig reads its
Makevars files and index.tsv for RV9.

## What changed (files)

- zigbuild/toolchain/build.zig: Windows usr/ = busybox (installBusybox) +
  make + zip + pkgconf, no copies; unix usr/ = make + zip; native/,
  etc/fstab and the m2 copy code gone; header doc.
- zigbuild/zip/build.zig: linux and macOS targets (unix/unix.c,
  configure's flags), R's floors as zigbuild/make's, a host `test` step.
- zigbuild/toolchain/{busybox,make,zip}.zig, build.zig.zon,
  zigbuild/busybox/build.zig: doc comments; zip.zig's recipe test name.
- zigbuild/toolchain/licenses/: the 20 m2-* directories and take-m2.py
  deleted (ND-14); README rewritten.
- build.zig: rcmdEnviron (R_ZIG_TOOLS_PATH without the env's MSYS dir,
  R_ZIG_TOOLCHAIN_ENV's r-zig-build-tools path, CMAKE_GENERATOR Unix
  Makefiles, CONFIG_SHELL sh); finalRenviron (R_ZIG_ENV_ROOT,
  R_ZIG_TOOLCHAIN_ROOT, the third PATH entry).
- zigbuild/patches/R-4.6.2/: 0014 (session PATH: usr/bin and cmake/bin),
  0018 deleted, 0009 and 0017 words (same line counts).
- zigbuild/tools/rzig/check.zig (usr_bin = lib/R/bin/toolchain/usr/bin on
  every OS, doc, tests), groups.zig (doc only; texts byte-equal).
- recipe/recipe.yaml: sources (zip everywhere), r-zig-build-tools (no m2
  deps, tests, licence), r-zig-native-tools (transitional),
  r-zig-msys2-tools (new), comments; recipe/build.sh (-Dzip on unix);
  recipe tests: test-build-tools.R (rewritten), test-native-tools.R
  (reduced), test-msys2-tools.R (new), test-toolchain.R,
  test-compilers.R, test-preflight.R (N-11).
- scripts: env.sh (group_dirs build-tools = usr), verify-toolchain.sh,
  verify-tree.sh, verify-bundle.sh, compile-tree.sh, conda-consume.sh.
- README.md (N-9).

Implementer 2:

- zigbuild/busybox/applet.zig (new): the launcher (N-14), its pure parts
  tested on any host; zigbuild/busybox/cygpath.zig (new): cygpath (N-15);
  zigbuild/busybox/build.zig: both built for the busybox exe's target
  with the manifest (N-16), before busybox's lazy fetch;
  build.zig.zon's paths; usage_h.zig: the text-mode `\r` dropped (N-19).
- zigbuild/toolchain/busybox.zig: `long_tail`, `aliases`, own_package,
  own_version, own_license, and tests (each name once and none of rzig's;
  each long-tail name and alias target built on both arches; the
  launcher's alias table equal); build.zig: installBusybox installs the
  launcher copies, cygpath.exe and LICENSES/r-zig/ with an r-zig SOURCES
  block (N-12), the test step runs applet.zig's, cygpath.zig's and
  usage_h.zig's tests and has the make and zip build files' paths;
  pkgconf.zig: the manifest test (N-16).
- zigbuild/make/build.zig, zigbuild/zip/build.zig: the Windows manifest
  (ND-5).
- recipe/recipe.yaml: r-zig-build-tools' contents (gawk.exe, seq.exe,
  cygpath.exe, LICENSES/r-zig/LICENSE), Windows licence `... AND MIT
  ...`, summary; recipe/test-build-tools.R: the launcher's names and
  cygpath from R (system2, an 8.3 name).
- scripts/verify-toolchain.sh: the Windows usr/ block (busybox and
  launcher copies from SOURCES, every exe's PE machine, uname -s and -m,
  gawk as awk, cygpath); scripts/verify-bundle.sh: btTools' and btMix's
  texts (gawk through the launcher, the group's cygpath).
- stress/stress.R, stress/README.md, .github/workflows/stress.yaml:
  ND-7 (N-17); stress/packages.tsv: the `maps` row (N-22);
  stress/local/zigcmake/configure.win: its comment (Unix Makefiles).
- pixi.toml: the MSYS2 comments (N-23).
- Not in this tree: b15/lanes/native/ND-10-wheel.patch (lane wheel's
  files, N-18) and b15/lanes/native/DOCS-HANDOFF.md (ND-15, lane docs).

Test stage:

- recipe/test-build-tools.R: the session-make block reads its own
  `make: <path>` line, not the run's first line (F38).
- recipe/test-msys2-tools.R: the MAKE_HOST check reads the host field
  alone (F39).
- scripts/config-parity.sh: the Windows `$(SHELL)` case left out, with
  the reason (F40).
- b15/lanes/native/DOCS-HANDOFF.md §2 (not in this tree): the ND-17
  sentence says make's own starts and the half-converted path list (F37).

Review stage (R1-R8, "Review stage" below):

- zigbuild/patches/R-4.6.2/0014-rprofile-windows-tools-path.patch: the
  session's third entry, R_ZIG_TOOLCHAIN_ENV's build tools (R1, N-27);
  build.zig's rcmdEnviron doc and check.zig's notOnPath doc name it.
- scripts/verify-bundle.sh: path.R and session-path.R expect the third
  entry in a session too and run a fourth case, R_ZIG_TOOLCHAIN_ENV set,
  under R CMD and in a session (R1).
- zigbuild/busybox/applet.zig: Ctrl+C ignored with a handler that
  returns TRUE, not NULL (R3, N-28).
- scripts/verify-toolchain.sh: the hard build-path check covers
  cygpath.exe and the launcher (gawk.exe) (R5).
- zigbuild/toolchain/build.zig: LICENSES/busybox-w32/SOURCE names
  busybox's copies by SOURCES' busybox-w32 block and the launcher's
  names as r-zig's (R6).
- stress/stress.R, stress/README.md: the `--msys-tools` tree legs' extra
  m2 tools, in the comment, the report line and the README (R7, N-24);
  stress/packages.tsv: zigcmake's note says Unix Makefiles (R4).
- README.md: the R_ZIG_TOOLCHAIN_ENV paragraph (R4); pixi.toml: the
  toolchain tree's comment (usr/ on every OS, no etc/).
- Outside this tree: b15/lanes/native/ND-10-wheel.patch gains WD11's
  unix texts and lane wheel's pixi.toml comment (R2, N-26); the commit
  split (R8, N-25) here and in b15/lanes/native/COMMITS.md.

## Tests

| host | what | result |
|---|---|---|
| delta | zigbuild/zip, 6 targets x 2 zigs, `zig build test` x 2 | 12/12 + 2/2 ok (F1) |
| delta (docker) | zip in python:3.12-slim amd64 and arm64 (qemu), both zigs | ok (F3) |
| delta | toolchain-test (zig build test) both zigs; zig fmt --check | 20/20 each; clean (F4) |
| delta | rzig-test both zigs | 250/250, 67 check-test, link-objects ok (F5) |
| delta | R patch series -F0 on pristine R 4.6.2; parse() | clean (F6) |
| delta | rattler-build --render-only, 6 subdirs | outputs and licences as F7 |
| delta | shellcheck -S warning, before/after | no new warning (F8) |
| delta | parse() of recipe/test-*.R | ok (F9) |
| delta | `bash -n` of every changed script; `py_compile` of the census scripts | ok |
| delta | linux chain: build, verify-tree, toolchain, verify-toolchain, toolchain-test, ND-18, test-build-tools.R on the compile tree, verify-package | see "Linux chain" below |
| delta | census extraction and scan | F10-F13 |
| kappa, omicron, omicron-rosetta | none | not run by implementer 1 |
| delta (impl. 2) | `zig fmt --check zigbuild/ build.zig`; toolchain-test (`zig build --build-file zigbuild/toolchain/build.zig test`) with conda-forge's and upstream's zig | clean; 26/26 steps, 70/70 tests (upstream's run uncached; conda-forge's after its earlier full run) |
| delta (impl. 2) | win-matrix: busybox (with the launcher and cygpath), make, zip for both Windows arches with both zigs; the same after the usage_h fix | 12/12 ok, no build path, manifests (F15, F16); busybox byte-equal before and after (F18) |
| delta (impl. 2) | busybox cross-built with conda-forge's win-64 zig lib dir | the `[W7R]` guard in it (F19) |
| delta (impl. 2) | rattler-build 0.80.1 `--render-only`, 6 subdirs | ok: r-zig-build-tools on Windows `GPL-2.0-only AND GPL-3.0-or-later AND Info-ZIP AND ISC AND MIT AND ZPL-2.1`; outputs as F7 |
| delta (impl. 2) | shellcheck 0.11.0 `-S warning -x` verify-toolchain.sh, verify-bundle.sh, zigcmake's configure.win, against 73676a7's | 1 warning (SC2100, verify-bundle.sh, at 73676a7 too), 73676a7 had 2 (SC1011 gone, F8); `bash -n` ok |
| delta (impl. 2) | `parse()` of stress/stress.R and every recipe/test-*.R (R 4.5 via pixi exec); actionlint stress.yaml; `stress.R --list --msys-tools g3`, `--list maps`, `--native-tools` | ok; actionlint 0; the lists print, `--native-tools` is "unknown option" |
| delta (impl. 2) | `python -I -m py_compile` of the ND-10 patch's make-wheel.py and wheel-test-windows.py; `git apply --check` on wt/b15-wheel | ok, applies |
| delta (impl. 2) | ND-21 sizes (size-estimate.sh) | F23, F24 |
| kappa (impl. 2) | the launcher, cygpath, make and zip (delta's cross builds) from cmd.exe: probe.bat, kill.bat | F21, F22 |
| omicron (impl. 2) | build, verify-tree, toolchain, verify-toolchain, toolchain-test, rzig-test, ND-18, test-build-tools.R (osx-arm64) | all ok (F25) |
| omicron-rosetta (impl. 2) | the same for osx-64 | all ok (F26) |
| kappa (impl. 2) | upstream zig 0.17.1 (PyPI) build of zigbuild/busybox | F27 |
| kappa (impl. 2) | chain 1: build, verify-tree, toolchain, verify-toolchain, toolchain-test, compile-tree, test-build-tools.R, package-toolchain, verify-package | all ok but verify-tree (F30, a host leak not of this lane) and verify-toolchain's first run (its own comparison, fixed, then ok) (F28, F29) |
| kappa (impl. 2) | chain 2: recommended + verify-recommended; stress default and `--msys-tools` over 12 rows; ND-12 probes | ok (F31); 12/12 ok on both legs (F32); all probes ok but pak (network) (F33) |

### Linux chain (delta, linux-64, conda-forge zig, 2026-11-30)

| step | result |
|---|---|
| `pixi run --locked build` (slim) | ok, 231 s (zig build prints "failed command:" for dlamch.f's -Wfolding-exception warning on stderr; not a failure, fix-stress-round1 note) |
| `verify-tree` | ok: "etc/Renviron puts bin/toolchain/usr/bin, cmake/bin and R_ZIG_TOOLCHAIN_ENV's build tools first on PATH" (the three new lines exact) |
| `toolchain` | ok: `usr/ (make (built), zip (built))` beside flang/, openmp/, libstdcxx/, zig/, cmake/ |
| `verify-toolchain` | ok: layout {zig,flang,openmp,libstdcxx,usr,cmake}; 5 ELF files glibc at most 2.17; "usr/bin/make 4.4.1 and usr/bin/zip 3.0, the versions SOURCES records; zip writes an archive it lists" |
| `toolchain-test` | ok (36/36 tests with both zigs after the last edit) |
| ND-18 (`R CMD sh`, a session) | base tree alone, PATH=/usr/bin:/bin: no make, no zip; with R_ZIG_TOOLCHAIN_ENV=dist/toolchain/R-4.6.2-zig: `command -v make`, `zip`, `Sys.which("make")`, `Sys.which("zip")` all name its lib/R/bin/toolchain/usr/bin; R_ZIG_TOOLCHAIN_ENV empty: the third entry is R_HOME/../../lib/R/bin/toolchain/usr/bin (unset) |
| `compile-tree` + recipe/test-build-tools.R with the compile tree's Rscript (env -i, PATH = its bin + /usr/bin:/bin) | ok, every unix block: the check finds the group's make; no zig names r-zig-compilers; make off PATH named as R's own (unix line "no make on PATH (MAKE=make); ..."); the session finds the group's make; make is SOURCES' file and runs a makefile; zip is SOURCES' file and utils::zip() runs it; R CMD config CC |
| `package-toolchain` + `verify-package` | ok, 221 s, both passes (TC/zig and ZIG_BIN), all four scenarios: "PATH in R and under R CMD starts with R_HOME/bin/toolchain/usr/bin, then R_HOME/bin/toolchain/cmake/bin and R_ZIG_TOOLCHAIN_ENV's (here R's own env's) build tools"; scenario 3 through the group's make (GNU Make 4.4.1, the only make that ran). The linux build-tools archive is 221,090 B (make + zip) |

## Test stage (2026-11-30, lock 0b512c3435b4 on every host)

The tester's pass over implementer 2's final worktree: every done
item's tests on its hosts, fresh scratch on each. Three defects found
on kappa were fixed here and rerun (F38, F39, F40: recipe/test-build-tools.R,
recipe/test-msys2-tools.R, scripts/config-parity.sh; the README text
of DOCS-HANDOFF §2, F37). Scripts and logs:
b15/lanes/native/test/{scripts,logs}/. Unchanged lock on every host
(sha256 of pixi.lock checked at each chain's start and end).

### Results

| host | command | result |
|---|---|---|
| delta | `zig fmt --check zigbuild/ build.zig`; `bash -n` of every scripts/, recipe/, zigbuild/tools/, stress/ script and zigcmake's configure.win | clean; ok |
| delta | shellcheck 0.11.0 `-S warning -x` on the 7 changed shell scripts and zigcmake's configure.win, the same files at 73676a7 (`git show`) | 16 findings against 17; finding by finding the only difference is 73676a7's SC1011 gone: no new warning (F8 holds) |
| delta | actionlint 1.7.12 `.github/workflows/stress.yaml` | ok |
| delta | the R patch series (17) on the fetched pristine R 4.6.2, `patch -p1 -f -F0` | applies, no offset, fuzz or .rej |
| delta | rattler-build `--render-only`, six subdirs | unix 7 outputs, win-64 9 (+ native-tools, msys2-tools), win-arm64 8; r-zig-build-tools unix `GPL-3.0-or-later AND Info-ZIP`, Windows `GPL-2.0-only AND GPL-3.0-or-later AND Info-ZIP AND ISC AND MIT AND ZPL-2.1`; r-zig-msys2-tools runs on r-zig-build-tools (exact) + the eleven m2 packages; r-zig-native-tools on r-zig-build-tools (exact) |
| delta | `toolchain-test` with conda-forge's zig and with upstream zig 0.17.1 (ZIG_BIN) | 26/26 steps each |
| delta | `rzig-test` with both zigs | 250/250 unit tests, fetch 5/5, check-test 67 passed, link-objects ok, each |
| delta | win-matrix (lane script): zigbuild/busybox (busybox, launcher, cygpath), make, zip for x86_64/aarch64-windows-gnu, both zigs | 20 exes ok; PE machine 0x8664/0xaa64; manifest text (activeCodePage + longPathAware) in make, zip, launcher and cygpath, busybox its own; no build path; the hashes F15/F18 name (launcher cc3d44e82a45, cygpath 7e5845030eb7 from either zig; busybox upstream c58db483d3cc) |
| delta | zip-matrix (WD11): zigbuild/zip for 6 targets x 2 zigs, `zig build test` | 12/12 ok, no build path, host test ok with both zigs |
| delta | linux chain: `build`, `verify-tree` | build ok; verify-tree FAILS on F30's leak, here on linux (F34); with `R_LIBS_USER` naming a missing directory for the build: verify-tree ok to "installed tree verified" (the three Renviron PATH lines, build paths, records, OpenMP, glibc 2.17, rpaths, C++ runtime) |
| delta | `toolchain`, `verify-toolchain`, `compile-tree` | ok: `usr/ (make (built), zip (built))`; "usr/bin/make 4.4.1 and usr/bin/zip 3.0, the versions SOURCES records; zip writes an archive it lists" |
| delta | ND-18: R CMD sh and a session, `env -i PATH=/usr/bin:/bin` | base alone: no make, no zip (`Sys.which` empty); R_ZIG_TOOLCHAIN_ENV=dist/toolchain: both from its lib/R/bin/toolchain/usr/bin in R CMD and in the session; empty = unset (R_HOME/../../lib/R/bin/toolchain/usr/bin) |
| delta | recipe/test-build-tools.R with the compile tree's Rscript (env -i); `parse()` of recipe/test-*.R, stress/stress.R, scripts/*.R | every unix block OK (make and zip SOURCES' files, utils::zip()); all parse |
| delta | `stress.R --list maps`, `--list --msys-tools g3`, `--native-tools`, `--msys-from-tree` | the plans print; the two old flags stop: "unknown option" (rc 1) |
| delta | `package`, `package-toolchain`, `verify-package` | build-tools archive 221,090 B: usr/bin/{make,zip}, usr/LICENSES/{make,zip}, usr/SOURCES; verify-package ok, both passes, four scenarios, scenario 3 through the group's make |
| delta | `hermetic`, `contract`, `pkg-parity`, `recommended`, `verify-recommended` | all ok ("Contract test passed (slim/linux)"; pkg-parity verified; 15 recommended installed and loaded) |
| delta | `conda-package` (-e pkg), `conda-consume` | 7 outputs, 7 "all tests passed" (520 s); r-zig-build-tools linux-64 holds usr/bin/make, usr/bin/zip, their LICENSES and SOURCES; conda-consume ok |
| delta, docker linux/arm64 (qemu) | `build`, `verify-tree`, `toolchain`, `verify-toolchain`, `toolchain-test`, `compile-tree`, ND-18, test-build-tools.R, `rzig-test`, `package-toolchain`, `verify-package` | all ok (build 65 min under qemu); verify-tree "installed tree verified" (no user library in the container's HOME); verify-toolchain "usr/bin/make 4.4.1 and usr/bin/zip 3.0", closures glibc <= 2.28; ND-18 as linux-64, `uname -m` aarch64; test-build-tools.R every unix block OK; rzig-test 250/250, check-test 67; build-tools archive 212,384 B (make, zip, licences, SOURCES); verify-package both passes, four scenarios (scenario 3: GNU Make 4.4.1) |
| omicron (osx-arm64) | `build`, `verify-tree`, `toolchain`, `verify-toolchain`, `toolchain-test`, `rzig-test`, `compile-tree`, ND-18, test-build-tools.R, `package`, `package-toolchain`, `verify-package` | all ok; zip a Mach-O arm64 built on the host; base alone finds /usr/bin/make and zip, R_ZIG_TOOLCHAIN_ENV its usr/bin's; build-tools archive 226,308 B (make, zip, licences, SOURCES); verify-package both passes, four scenarios (scenario 3: GNU Make 4.4.1) |
| omicron (osx-arm64) | `conda-package`, `conda-consume` | 7 outputs, 7 "all tests passed"; conda-consume ok (test-build-tools.R's blocks OK in the consume env) |
| omicron-rosetta (osx-64) | the same chain as osx-arm64 to `verify-package` (a copy with platforms = ["osx-64"], `--frozen`) | all ok; zip a Mach-O x86_64; verify-package both passes (670 s) |
| kappa (win-64), lock window 1 | `build` (R_LIBS_USER naming a missing directory: F30), `verify-tree` | ok; verify-tree in full for the first time on Windows with this lane's Rcmd_environ: "etc/Rcmd_environ puts bin/toolchain/usr/bin, cmake/bin and R_ZIG_TOOLCHAIN_ENV's build tools first on PATH, CMAKE_GENERATOR Unix Makefiles, CONFIG_SHELL sh", build paths, records, OpenMP, baseline CPU, DLL closure: "installed tree verified (windows/slim)" |
| kappa | `toolchain`, `verify-toolchain`, `toolchain-test`, `compile-tree` | ok: `usr/ (busybox-w32 (built), r-zig (built), make (built), zip (built), pkgconf (built))`; "69 tools run with PATH = System32; busybox.exe and 56 copies, 33 launcher names; every exe win-64's; sh says Windows_NT x86_64; make 4.4.1; zip 3.0, an archive unzip lists; cygpath; pkgconf; no MSYS DLL" |
| kappa | recipe/test-build-tools.R with the compile tree's Rscript, PATH = System32 | every block OK (session make by patch 0014, R CMD's sh/make/CONFIG_SHELL/CMAKE_GENERATOR/R_ZIG_TOOLS_PATH, busybox's 57 names, the launcher's 33 names and cygpath from R incl. an 8.3 name, pkgconf, B39's names, `sha512sum --status -c`) |
| kappa | ND-4/ND-5 probe (probe.bat, kill.bat) on a copy of the toolchain tree's usr/bin, cmd.exe, PATH = it + System32, ACP 1252 | as F21/F22 with the toolchain build's own exes: launcher args with spaces and quotes (`[ "a b" = "a b" ]` 0, `"a  b"` 1, realpath/readlink/paste/base64 on a directory with spaces), exit codes, the 8.3 name, 127 with no busybox beside it and for an unknown name, cygpath, a make recipe running launcher names; the job object: 1 busybox before taskkill, 0 after; 73676a7's make.exe and zip.exe fail under `u-ü中` (exit 2, 15), the new ones work |
| kappa | ND-20: sha256 of the toolchain tree's exes (conda-forge win-64 zig) | busybox 59b4683ab138 (= F28), launcher cc3d44e82a45 and cygpath 7e5845030eb7 (= delta's cross builds); make 8777a36a5152 and zip 1b5e27eeec4d differ from delta's: F36 |
| kappa | ND-17: t.sh and conv.mk with the toolchain tree's busybox and make (printargs.exe for a native program) | b14-l4 F42's table holds with the build-15 busybox: `cmd //c` and `cmd /c` ok; `/c/x`, `-I/c/y`, `--dir=`, `-Wl,...,`, `X=`, `@` converted; bare `/c`, `//c`, `/y`, quoted globs, `/usr/bin`, `C:/k`, `s/a/b/` unchanged; MSYS_NO_PATHCONV=1 unchanged; `cd /c/Windows`, `cd /c`; applet arguments, environment values and a redirection unchanged or failing as documented; two details for the docs: F37 |
| kappa | `conda-package` (-e pkg) | FAILED: r-zig-build-tools' test, test-build-tools.R's session-make block (F38); fixed in the worktree, the fixed file passes in rattler-build's kept test env (its conda_build.bat: every block OK); the rerun is lock window 2 below |
| kappa, lock window 2 | `conda-package` with the F38 fix | ok: 9 win-64 outputs (slim, compilers, build-tools, native-tools, msys2-tools, extras, toolchain, tcltk, recommended), 9 "all tests passed"; r-zig-build-tools' test every block OK in the conda env; r-zig-native-tools: "brings r-zig-build-tools' busybox-w32, make, zip and pkg-config in usr/bin, no native/"; r-zig-msys2-tools: configure.win `uname MSYS_NT-10.0-22621`, MSYS2's make (`MAKE_HOST x86_64-pc-cygwin`, F39), C++, MSYS Makefiles, and `R CMD INSTALL --build` with the build tools' zip |
| kappa | `conda-consume` | ok: default, compilers, build-tools, extras, toolchain, recommended, tcltk, native-tools and msys2-tools envs, each its recipe test, through pixi's activation |
| kappa, lock window 3 | `conda-consume` with F39's fix | ok; msys2-tools env: `MAKE_HOST x86_64-pc-cygwin` passes the host-field check |
| kappa | `package`, `package-toolchain`, `verify-package`, `hermetic` | ok: R-4.6.2-win-64-build-tools.zip 25,828,285 B (= F29); verify-package both passes (TC/zig 340 s, ZIG_BIN 239 s), four scenarios; scenario 3: btA through rzig build, btLib and btRc through make, btTools, btPc, fcconf, btMix; Git for Windows' MSYS (msys-2.0.dll 3.6.5) first (MSYSTEM=MINGW64) and after: Sys.which and the check name the group's sh, make, sed, pkg-config, R CMD sh says Windows_NT; hermetic tier 0/1 ok |
| kappa | ND-13 (nd13.R, the compile tree's R, ZIG_BIN the toolchain's zig): a configure.win + Makevars.win rule + C++ package, `R CMD INSTALL --build`, with no variable, with `R_CUSTOM_TOOLS_PATH` = Rtools45's usr\bin (+ the build tools' usr/bin and cmake/bin) and `CMAKE_GENERATOR=MSYS Makefiles`, and the same with Git for Windows' usr\bin | all three install, build their zip and load: default `uname Windows_NT`, `MAKE_HOST Windows32`, Unix Makefiles; Rtools45 `MSYS_NT-10.0-22621`, Rtools45's make (`x86_64-pc-msys`) and zip, the build tools' pkg-config; Git: Git's sh (`MSYS_NT`), the build tools' make (Git has none: `Windows32`) and zip |
| kappa | ND-5 from R (nd5.R): a package with configure.win and a Makevars.win rule under `rp5\u-ü中-R`, `R CMD INSTALL --build` there | ok: configure.win's pwd and make's CURDIR name the CJK path, the zip is written and lists DESCRIPTION, the DLL loads (the first run's error was the script's own `::` on an unexported function) |
| kappa | ND-12 probes (probes.R, the compile tree's R, PATH = System32) | all ok, pak too this time: install.packages(ps, processx; source, Ncpus 2) 70 s; pkgbuild, pak, Rcpp from source; `has_rtools(debug = TRUE)` TRUE (kappa has Rtools45: F33); `check_build_tools()` "ready to build packages"; `Rcpp::sourceCpp`; `pak::pkg_install("local::<ps tarball>")` ok (21 s); probepkg's configure.win (uname Windows_NT, gawk, cygpath) + Makevars rule: `R CMD INSTALL --build`, `R CMD build` + `R CMD check --no-manual`; `utils::zip` |
| kappa | `recommended`, `verify-recommended` | ok: the 15 through the build tools' make (Matrix's sub-makes), "recommended packages verified (windows/slim)" |
| kappa | ND-7: `stress` default and `--msys-tools` over 6 rows (xml2, s2, igraph, zigcmake, maps, RcppParallel; STRESS_TSV with the header row), `--jobs=4` | default: "Build tools: r-zig (busybox-w32, GNU make, zip, pkgconf; no MSYS2 on PATH)", report.json `build_tools: r-zig`, 6 ok, 0 unexpected, 12 dependencies ok, 14.8 min; `--msys-tools`: "Build tools: MSYS2 (opt-in: ...)", `build_tools: msys2`, 6 ok, 0 unexpected, 14.6 min; row for row equal (igraph 3.48/3.51 min, s2 2.31/2.27, zigcmake 1.41/1.34, maps ok on both) |
| kappa | test-build-tools.R (F38's fix) on the compile tree again; `contract`; `pkg-parity` | test-build-tools.R: every block OK; contract FAILED in config-parity.sh, 1 of 309 cases (F40, fixed in the test; rerun: lock window 4); pkg-parity ok: "pkg-parity verified (windows/slim)", quadprog on the base alone with no make on PATH |
| kappa, lock window 4 | `contract` with F40's fix | ok: config-parity 309 cases (3 SHELL cases left out on Windows), Rcpp's evalCpp, data.table and minqa through the build tools' make, quadprog through rzig build, BLAS_LIBS, pak, ps; with no make on PATH Rcpp's cppFunction, cpp11's SHLIB call, pak's probe and a C package install, a tier-2 package: "Contract test passed (slim/windows)" |
| gamma | ND-10: b15/lanes/native/ND-10-wheel.patch on the current wt/b15-wheel (`git apply --check`; patched copy `python -I -m py_compile`); its `windows_tags()` loaded from the patched make-wheel.py over 73676a7's minimal Windows archives and delta's cross-built build tools | applies (offsets 3-7 lines: lane wheel moved on), compiles; win-64 R + x86_64 tools: `win_amd64`; win-arm64 R + aarch64 tools: `win_arm64`; win-arm64 R + x86_64 tools: dies naming the x86_64 file |

### Findings of the test stage

| id | tag | finding and evidence |
|---|---|---|
| F34 | V | F30 is not Windows-only and not this lane's: on delta `verify-tree` failed on `lib/R/library/base/R/base.rdx (its objects, uncompressed): /home/luciorq/.local/share/R/linux-64-zig/4.6`, a directory another lane's run made on 2026-11-29 22:46 (after implementer 1's linux chain, which passed). 73676a7 built from `git archive` in its own copy on delta fails the same way (logs/delta/old-verify-tree.log). This tree built with `R_LIBS_USER` naming a missing directory under $HOME passes verify-tree in full. The R build takes the builder's default user library into base's lazy-load database whenever that directory exists: X-9 (lane recipe or rzig), not a blocker for this lane |
| F35 | I | omicron's LuLu blocks zig's own fetches, so the build roots' packages were seeded from delta. Seeding zig's global `p/<hash>.tar.gz` (from `zig fetch` on delta, or on omicron from the upstream tarballs) failed on macOS with "hash mismatch" when the build extracted them into the build root's `zig-pkg/`; seeding `zigbuild/toolchain/zig-pkg/<hash>/` directories made by a fetch-only build root on delta worked. A test-host workaround only, no repository change |
| F36 | V | ND-20 for make and zip: kappa's toolchain build (conda-forge's win-64 zig) gives make.exe and zip.exe other bytes than delta's cross builds with conda-forge's linux zig, as busybox did before F28's lib-dir match. The cause is F19's: kappa's make, zip, busybox and pkgconf hold conda-forge's `[W7R]` mingw start-file guard (findstr), delta's cross-built make and zip do not (grep: 0); the launcher and cygpath (std-only Zig start code, no mingw start files) have none and are byte-equal on both hosts. An explained difference |
| F37 | V | ND-17's limits, two details the README text lacked (kappa, logs/kappa/nd17*.log): (1) a make recipe line with no shell metacharacter is started by make itself (b14-l4 F19), so `./printargs.exe /c/x -I/c/y X=/c/v` gets its arguments unchanged; only a recipe that names its program by a `/c/` path falls back to sh and is converted (b14-l4 F43); (2) a path list is not left alone but half converted: `/c/a:/c/b` becomes `c:/a:/c/b` (its first entry only). No census package needs either (N-20). DOCS-HANDOFF §2's sentence now says both |
| F38 | V | Defect of this lane, found and fixed: rattler-build's Windows test env sets `LC_*` to `C.UTF-8`, which R on Windows cannot set, so every R start there prints "During startup - Warning messages" to stderr. test-build-tools.R's session-make block (unix-only at 73676a7, on every OS since this lane) read the first line of a run whose stdout and stderr share one file, got the warning header, and r-zig-build-tools' conda test failed on kappa (logs/kappa/conda-package.log.gz). Fix: the child prints `make: <path>` and the test takes that line (as the pkg-config block does). Checked: the compile trees of delta (normally and with an unsettable locale, the warnings), linux-aarch64 (docker), omicron and omicron-rosetta: every unix block OK; kappa, the fixed file in rattler-build's kept test env through its conda_build.bat: every block OK; the full conda-package rerun: lock window 2. CI's win-64 conda-package leg would have failed the same way (I) |
| F39 | V | test-msys2-tools.R's MAKE_HOST check was weaker than it reads: on kappa (conda-package, r-zig-msys2-tools' test) MSYS2's make says `MAKE_HOST x86_64-pc-cygwin`, and `grepl("msys", host)` passed only on the same line's `CMAKE_GENERATOR MSYS Makefiles`, so the build tools' make (`Windows32`) would have passed too. Now the host field alone must say msys or cygwin (checked against the three strings; parse ok); the configure.win line said `uname MSYS_NT-10.0-22621, sh /usr/bin/sh` as the test wants. Closes the Not verified item on MSYS2's MAKE_HOST and uname |
| F40 | V | Defect of this lane's default, found on kappa and fixed in the test: `contract` stopped in config-parity.sh, 1 of 309 cases: `CFLAGS = $(SHELL) $(.SHELLFLAGS) $(MAKECMDGOALS)`, R's own config script through make gives `C:/Users/.../usr/bin/sh.exe -c print`, rzig's R CMD config `/bin/sh -c print` (logs/kappa/contract.log). GNU make for Windows sets SHELL to the sh.exe it finds on PATH (make 4.4.1 main.c find_and_set_default_shell, `w32ify`), MSYS2's make (73676a7's default) said /bin/sh, as rzig (makefile.zig seedMakeVariables) does. Users see rzig's answer (R CMD config is rzig's, patch 0010) and `/bin/sh` is what busybox's and MSYS2's sh run. Fix in this lane: config-parity.sh's Windows case leaves `$(SHELL)` out, as it already left `$$SHELL` out, with the reason; delta's config-parity run: 306 cases ok (shellcheck: no new finding); kappa's `contract` rerun: config-parity 309 cases ok ("3 SHELL cases left out on Windows"), "Contract test passed (slim/windows)". Whether rzig should say the found sh.exe on Windows is lane rzig's call (X-10) |

## Review stage (2026-11-30, lock 0b512c3435b4 on every host)

An independent review of the worktree (the diff against 73676a7 and the
untracked files) reported R1-R8, none of high severity. Each was checked
against the code here; the confirmed ones are fixed and rerun on their
hosts. Scripts and logs: b15/lanes/native/review/{scripts,kappa,ctrlc,logs}/.
pixi.lock's sha256 was 0b512c3435b4 at the start and end of every
chain (delta: summary.txt's lock lines; kappa: r1.status). This stage's
remote scratch is deleted (delta ~/rz/b15-native and its /tmp/bbsrc,
kappa C:\Users\admin\rz-b15-native); omicron was not used (its lane
scratch checked absent), and no docker container is left.

| id | severity | verdict (checked here) | done |
|---|---|---|---|
| R1 | medium | **V, confirmed.** ND-D4 a says every OS. On Windows only Rcmd_environ had R_ZIG_TOOLCHAIN_ENV's build tools (build.zig rcmdEnviron); patch 0014's session line had usr/bin and cmake/bin only, while unix's etc/Renviron gives the third entry to sessions too. verify-bundle's session-path.R pinned the two entries. The record had it as an open item with no decision | fixed (N-27): patch 0014's session line gains the third entry; verify-bundle's path.R and session-path.R expect it and run a fourth case, R_ZIG_TOOLCHAIN_ENV set, under R CMD and in a session; ND-18 on kappa (F41) |
| R2 | medium | **V, partly.** The evidence is this tree's 73676a7 copy of make-wheel.py, which lane wheel owns (N-18). Lane wheel's make-wheel.py (wt/b15-wheel) already takes r-zig-build-tools' licence and dist-info texts from usr/SOURCES and usr/LICENSES/ on every OS (W3), so the licence metadata comes out right; its unix texts (docstring, comments, the description, the summary, r-zig-toolchain's description) and its pixi.toml wheel comment still said GNU make alone | ND-10-wheel.patch gains WD11's unix texts and the pixi.toml comment (N-26): `git apply --check` clean on wt/b15-wheel (no offsets), `py_compile` ok; end to end on delta (F42). X-1: it lands with commit 1 |
| R3 | low | **V, confirmed** on kappa (F44): through the launcher, busybox ignored Ctrl+C | fixed (N-28): `ignoreCtrl`, a handler that returns TRUE |
| R4 | low | **V, confirmed.** (2) README's R_ZIG_TOOLCHAIN_ENV paragraph said make stays PATH's; stress/packages.tsv's zigcmake note said Rcmd_environ's default is MSYS Makefiles. (1) README:561-578 (the standalone build-tools paragraph) is lane docs': DOCS-HANDOFF §3 has its exact new text (N-9, X-6) | (2) fixed in README.md and packages.tsv; (1) left to lane docs |
| R5 | low | **V, confirmed**: the hard build-path list had make, zip, busybox and pkgconf only | verify-toolchain.sh adds cygpath.exe and gawk.exe (the launcher; its other 32 names are the same file, which the Windows usr/ block compares) |
| R6 | low | **V, confirmed**: LICENSES/busybox-w32/SOURCE said every applet name in bin/ is busybox-w32 | fixed: busybox.exe and its copies that SOURCES lists under busybox-w32; the other names are r-zig's launcher (MIT, LICENSES/r-zig/) |
| R7 | low | **V, confirmed**: pixi.toml:376,384,385 put m2-diffutils, m2-unzip and m2-zip in the toolchain feature, which the stress env includes; r-zig-msys2-tools' run deps lack them; the conda legs' env has r-zig-msys2-tools' set alone (stress.R:328) | documented (N-24): stress.R's comment and its report line on tree legs, stress/README.md |
| R8 | low | **V, confirmed**: the old commit 1 held recipe/test-build-tools.R, whose Windows blocks need the old commit 2's Rcmd_environ, and removed native/ while 0018 went in commit 2 | the split is rewritten (N-25, "Proposed commits"); its consistency statement says what holds |

### Results of the review stage

| host | command | result |
|---|---|---|
| delta | `pixi lock --check`; `zig fmt --check zigbuild/ build.zig`; `bash -n` of every script; shellcheck 0.11.0 `-S warning -x` on the 8 changed scripts and zigcmake's configure.win against 73676a7's | lock up to date; clean; ok; 17 findings against 18, the only difference 73676a7's SC1011 gone (the earlier F8 count plus config-parity.sh's one, at 73676a7 too) |
| delta | the R patch series on pristine R 4.6.2, `patch -p1 -f -F0`; `parse()` of the patched Rprofile.windows, recipe/test-*.R, stress/stress.R, scripts/*.R | 17 applied, no offset, fuzz or .rej; all parse |
| delta | `toolchain-test` and `rzig-test` with conda-forge's and upstream zig 0.17.1 | ok each: 250/250 unit tests, fetch 5/5, check-test 67, link-objects ok |
| delta | zigbuild/busybox for x86_64- and aarch64-windows-gnu with both zigs | launcher 56,320 B `6afcabb13af0` (x86_64) and 11,264 B `2a6f0d323b94` (aarch64), byte-equal from both zigs; cygpath unchanged (`7e5845030eb7`, `7b96e48e0c46`); busybox upstream x86_64 `c58db483d3cc` (= F15); PE machines right; no build path; the launcher rebuilt from the pre-fix source gives F15's `cc3d44e82a45` |
| delta | linux-64: `build` (R_LIBS_USER a missing directory, F34), `verify-tree`, `toolchain`, `verify-toolchain`; `stress.R --list --msys-tools g3`, `--list maps` | all ok ("installed tree verified (linux/slim)"; "usr/bin/make 4.4.1 and usr/bin/zip 3.0 ... zip writes an archive it lists", the build-path check with the new list) |
| delta | R2: this tree with lane wheel's make-wheel.py (wt/b15-wheel + ND-10-wheel.patch) and python/r_zig/: `-e minimal` build, toolchain, recommended, then make-wheel.py | six linux-64 wheels; F42 |
| kappa | Ctrl+C harness (review/scripts/ctrlc.zig) on delta's cross builds (conda-forge zig), before and after the fix | F44 |
| kappa (win-64), lock window | `build` (R_LIBS_USER a missing directory), `verify-tree`, `toolchain`, `verify-toolchain`, `toolchain-test` | all ok: "installed tree verified (windows/slim)" with Rcmd_environ's three entries; "69 tools run with PATH = System32; busybox.exe and 56 copies, 33 launcher names; ...; no MSYS DLL"; "build paths verified" with cygpath.exe and gawk.exe in the hard list |
| kappa | LICENSES/busybox-w32/SOURCE of the toolchain tree; sha256 of its usr/bin exes | the R6 text; launcher (yes, seq, gawk) `6afcabb13af0` = delta's cross builds (F28's rule holds), busybox `59b4683ab138` (= F28), cygpath `7e5845030eb7`, make `8777a36a5152` and zip `1b5e27eeec4d` (= F36) |
| kappa | Ctrl+C through the toolchain tree's own launcher (yes, seq) | both "exited 0xC000013A" (F44) |
| kappa | ND-18 on Windows (review/scripts/nd18.R): the base tree dist\slim (no build tools), PATH = System32, R_ZIG_TOOLCHAIN_ENV = the toolchain tree | F41 |
| kappa | `compile-tree`; recipe/test-build-tools.R with its Rscript, PATH = System32 | ok; every block OK (the session's make, R CMD's sh/make/CONFIG_SHELL/CMAKE_GENERATOR, busybox's 57 names, the launcher's 33 and cygpath, B39's names, `sha512sum --status -c`) |
| kappa | `package`, `package-toolchain`, `verify-package` (session-path.R's and path.R's four cases) | ok (rc 0, 11:15-11:30), both passes (TC/zig 340 s, ZIG_BIN 298 s), four scenarios, Git for Windows' MSYS first and after; R-4.6.2-win-64-build-tools.zip 25,828,134 B (151 B less than the test stage's: the SOURCE note and the launcher). Under R CMD the entries after bin\x64 and in a session the first entries: unset and empty, usr/bin, cmake/bin, R's own env's usr/bin (the session's without ".."); `R_CUSTOM_TOOLS_PATH=C:/r-zig-custom-tools` alone; `R_ZIG_TOOLCHAIN_ENV=C:/r-zig-toolchain-env`: usr/bin, cmake/bin, `C:/r-zig-toolchain-env/Library/lib/R/bin/toolchain/usr/bin` in both |
| kappa | the lock: sha256 of pixi.lock at the window's start and end; the heavy lock | 0b512c3435b4 both; taken 10:47, released 11:30 by the script's owner check |

### Findings of the review stage

| id | tag | finding and evidence |
|---|---|---|
| F41 | V | R1 on kappa (logs/kappa/nd18*.log): the base tree's session with R_ZIG_TOOLCHAIN_ENV = the toolchain tree and PATH = System32 has PATH's entries base usr/bin, base cmake/bin, `<toolchain tree>/Library/lib/R/bin/toolchain/usr/bin`, System32; `Sys.which()` finds make, sh, zip, pkg-config, gawk and cygpath there (R gives their 8.3 names); a child session without the variable finds no make, one with it finds its make; under R CMD `command -v make` and `zip` name it; `R CMD INSTALL --build` of a package with a Makevars.win rule runs its make (`MAKE_HOST Windows32 <toolchain tree>/.../usr/bin/make.exe`), writes nd18pkg_0.1.zip and loads. Before the fix the session had no third entry (patch 0014 at the test stage; verify-bundle's session-path.R expected two). The first run's two FAILED lines were the script's own comparison of R's 8.3 names with long names, fixed with normalizePath: the rerun (nd18-2.log, after the window, the trees unchanged) says every check OK. A rerun started while `package` was running stopped at R's start ("package 'methods' in options(\"defaultPackages\") was not found"): the package step rewrites the tree under it (I), not a defect of the change |
| F42 | V | R2 on delta (logs/delta-wheel/): with lane wheel's W3 and the extended ND-10 patch, r_zig_build_tools-4.6.2.post14 (linux-64) holds usr/bin/make and usr/bin/zip, usr/LICENSES/{make/COPYING,zip/LICENSE} and SOURCES; METADATA `License: GPL-3.0-or-later AND Info-ZIP`, `Summary: The r-zig build tools for R 4.6.2: GNU make and zip`, the description names Info-ZIP zip and its licence, no MSYS2; dist-info/licenses/ has make/COPYING and zip/LICENSE beside r-zig's and zig's (W11). The compound licence has no trove classifier (LICENSE_CLASSIFIERS keys single expressions; the Windows wheel had none either) (I: lane wheel's call) |
| F43 | V | The first Ctrl+C harness (FreeConsole + AllocConsole, then CTRL_C_EVENT to the new console) did not isolate the test over kappa's ssh session: cmd.exe running the .bat got the event ("Terminate batch job (Y/N)?") and the harness exited 0xC000013A in all four cases. The harness now starts the command with CREATE_NEW_CONSOLE and attaches to that console before the event (review/ctrlc/ctrlc-kappa.log). A test-harness detail, no repository change |
| F44 | V | R3 on kappa (ACP 1252; delta's x86_64 cross builds with conda-forge's zig, busybox `d0ab938a0f27`): busybox.exe started directly as `yes`: CTRL_C_EVENT ends it, 0xC000013A (the harness works); the launcher before the fix (`cc3d44e82a45`, NULL handler) as yes.exe: 3 processes on the console, still running 5 s after Ctrl+C, terminated by the harness (busybox gone with the job: 0 left); after the fix (`6afcabb13af0`) as yes.exe and as `seq.exe 1 999999999`: exited 0xC000013A, busybox's code passed on. The toolchain tree's own launcher (kappa's native build) the same (yes, seq). Matches SetConsoleCtrlHandler's documented inheritance of the NULL-handler flag; busybox-w32's `yes` and `seq` install no handler of their own (its source: only ash, xargs, bc, drop and win32/process.c's wait_for_child do) |

## Not verified

After the test and review stages (2026-11-30); the implementers' list
it replaces is closed where a row of "Test stage" or "Review stage"
says so.

- win-arm64: nothing ran on a host (none): the build tools as aarch64
  exes (delta cross-built them, F15), the launcher and cygpath there,
  verify-toolchain's `uname -m` aarch64 check, conda-package and
  conda-consume for win-arm64: CI's windows-11-arm legs.
- CI-only (dispatches are the user's): ND-0 (read before the lanes,
  DECISIONS.md); the stress suite on both Windows arches with both zigs,
  default and `msys_tools=true` (kappa ran 12 rows (F32) and 6 rows in
  the test stage, x64 with conda-forge's zig only); ND-19's timings on
  windows-11-arm; real linux-aarch64 (here qemu); conda-package on
  osx-64 and linux-aarch64 (osx-arm64 and linux-64 ran here).
- `R CMD sh` (Rcmd.exe running sh with R's environment) is relied on by
  test-build-tools.R as b14-l4 F11 used it; Rcmd.exe's quoting of an
  argument with spaces is from rcmdfn.c's reading (I); the test's
  script has none, and it passed on kappa in the compile tree and in
  conda's test and consume envs.
- ND-10: of the patched make-wheel.py, `windows_tags()` ran (test
  stage) and the whole linux-64 run (review stage, F42); a Windows
  make-wheel run and wheel-test-windows.py on a Windows minimal tree,
  and wheel-test.sh on the zip-carrying unix wheels, are lane wheel's,
  after the patch is applied.
- The review fixes were not rerun through conda-package, conda-consume,
  contract, pkg-parity, recommended or stress (the test stage ran them
  on the tree before R1-R7): the recipe and its tests are unchanged;
  patch 0014's third session entry is in r-zig-slim, but for a conda
  env with R_ZIG_TOOLCHAIN_ENV unset it repeats the first entry (R's
  own env's usr/bin), and verify-package, test-build-tools.R and nd18.R
  ran it on kappa; R3's launcher change is in r-zig-build-tools' 33
  names, whose test runs them (test-build-tools.R, verify-toolchain).
  osx and linux-aarch64 were not rerun: R1, R3 and R6 are Windows-only,
  and R5's shared lines ran on linux-64 and win-64.
- pkgbuild's `has_rtools()` on a machine without Rtools45 (kappa has it,
  F33); the census packages beyond maps installed in both sets (ND-6
  step 2); the cygpath stub on smoothbp itself (Rust is not in the
  stress env). The launcher's Ctrl+C is verified since the review stage
  (F44), on win-64 with a generated CTRL_C_EVENT, not a keyboard;
  Ctrl+Break and a console's close are not tested.
- R5's check biting: the hard build-path list's loop is unchanged and
  ran clean with the two new names; no tree with a planted path in
  cygpath.exe or the launcher was tried (I).

## Cross-lane notes

- X-1 wheel lane (W3, ND-10): make-wheel.py's unix build-tools licence
  must come from usr/SOURCES (F14) before WD11's zip ships in a unix
  wheel (lane wheel's W3 did this); ND-10 is b15/lanes/native/ND-10-wheel.patch
  against wt/b15-wheel (N-18): TOOLCHAIN_ETC gone, bt_dirs usr/ alone,
  windows_tags over the R tree and the build tools, the Windows texts,
  and wheel-test-windows.py's `R CMD sh` uname -s/-m and gawk check and
  no MSYS DLL in any wheel. The build tools' SOURCES now has an r-zig
  block (`license: MIT`), so the Windows build-tools wheel's licence
  gains MIT by lane wheel's W3 rule, and LICENSES/r-zig/LICENSE beside
  W11's r-zig/LICENSE (the same text). Since the review (R2, N-26) the
  patch also rewrites WD11's unix texts (docstring, comments, the unix
  description, summary "GNU make and zip", r-zig-toolchain's
  description, the r-zig base text) and lane wheel's pixi.toml wheel
  comment; it applies to wt/b15-wheel with no offset (F42). Integration
  order: lane wheel's W3 and this patch land with this lane's commit 1;
  without them a unix wheel built from commit 1 ships zip under
  make's licence metadata (this tree's 73676a7 make-wheel.py).
- X-2 blas lane: patch 0018 is gone; 0019 must be made on the series
  0001-0017 (0018 touched install.R and Rprofile.windows; 0014's hunk is
  now 3 lines shorter at Rprofile.windows:85).
- X-3 recipe lane: SF2's test-env.R must list test-msys2-tools.R and
  test-native-tools.R in their outputs' `files: recipe:`; the unset lists
  in the new tests follow the current files.
- X-4 stress lane / ND-7: done by implementer 2 (N-17): `--msys-tools`
  and stress.yaml's `msys_tools` replace `--native-tools`/`native_tools`
  and `--msys-from-tree`/`msys_from_tree` (old flags are an error);
  report.json `info$build_tools`; a `maps` row (N-22). Lane stress's
  ST2-ST9 kappa plans read "default and --msys-tools"; ST6's gate reads
  "the default Windows legs plus one `msys_tools=true` report-only leg".
- X-5 rzig lane: check.zig's usr_bin changed (ND-3) beside RV4's texts;
  b15/cran-scan/ is ready for RV9.
- X-6 docs lane: b15/lanes/native/DOCS-HANDOFF.md has the exact texts:
  README's win-arm64 emulation note, the build-tools bullet's launcher,
  cygpath and path-limit sentences (ND-17), the standalone build-tools
  paragraph with ND-21's sizes, the Git Bash bullet, the conda-package
  lists, CONVENTIONS' two bullets, RELEASE.md's build-15 counts and the
  devdocs index row.
- X-7 integration: the recipe's 14 -> 15 build-number paragraph should
  say: Windows' r-zig-build-tools is the native set (busybox-w32, GNU
  make, zip, pkgconf built with zig) in R_HOME/bin/toolchain/usr/, no m2
  run deps; r-zig-native-tools is an empty transitional package;
  r-zig-msys2-tools (new, Windows, build 15 only) brings the m2 packages;
  Info-ZIP zip in the unix build-tools group too; patch 0018 dropped;
  CMAKE_GENERATOR defaults to Unix Makefiles; R_ZIG_TOOLCHAIN_ENV's build
  tools on PATH on every OS.

- X-9 recipe or rzig lane (F30): R's base lazy-load database keeps the
  builder's default user library when that directory exists (kappa:
  C:/Users/admin/AppData/Local/R/win-64-zig/4.6, made by another lane);
  build R with R_LIBS_USER naming no directory, or keep it out of
  .libPaths() during the base build; verify-tree already fails on it.
- X-10 rzig lane (F40): on Windows rzig's R CMD config says `$(SHELL)` =
  `/bin/sh` while the build tools' GNU make says the sh.exe it found on
  PATH (forward slashes); config-parity.sh leaves that case out on
  Windows now. If rzig should match make, makefile.zig's
  seedMakeVariables would take PATH's sh.exe on a Windows host (and
  `sh.exe` when there is none, make's own default), and the case returns.
- X-8 recipe lane: test-build-tools.R reads usr/SOURCES' `r-zig` block
  and runs seq, gawk, nproc, stat, sha384sum and cygpath from R on
  Windows; SF2's test-env.R moves its unset list, not these checks.

## Open items

- ND-D6 (the hot list's size, F23, F24): (a), the user's answer,
  implemented at integration (section "Integration").

- Build 16: remove r-zig-msys2-tools, r-zig-native-tools and
  test-msys2-tools.R/test-native-tools.R (ND-D1 a, ND-D2). Folded into
  build 15 for MSYS2 (user, 2026-11-30: ND-D1 e; section "Integration",
  the fold); r-zig-native-tools stays for the next release (ND-D2).
- The Windows session's R_ZIG_TOOLCHAIN_ENV entry, open here until the
  review, is closed by R1 (N-27, F41).
- Next wave (ND-LP2): make.exe's directory reading past MAX_PATH (F54:
  an opendir/readdir for make's Windows build in place of mingw-w64's)
  and, with the setting off, its stat; zip.exe leaving out files past
  MAX_PATH (F55). busybox: `cd` past MAX_PATH, link(), symlink(),
  readlink() and realpath() (patch 0004's header); upstream's
  FEATURE_LONG_PATHS if it is merged (F51).
- Lane docs: LICENSE's busybox-w32 note (UD-3 a) covers patches 0001 to
  0004.

## Integration (2026-11-30)

The build-15 integration (b15/integration, MERGE-LOG.md section
merge-native) put this lane third in the series, after lanes rzig
(series 002-013) and recipe (014-019). Series 020-024 are this lane's
five commits, one each, with COMMITS.md's messages.

- **V (gamma).** COMMITS.md's staging commands, run into a lane index
  from 73676a7 (no commit), give five trees; the last equals the
  worktree's files. No pixi.lock change in the lane (0b512c3435b4).
- **V (gamma).** Commit 1 met lanes rzig and recipe in five files (four
  conflicts, and recipe.yaml, which git's merge driver merged); each
  resolution keeps both:
  - pixi.toml's `m2-patch` line: rzig's (R's patch series is applied in
    Zig; `patch` for packages' configure scripts) and this lane's (R's
    build-tools group copies no m2 file, so no "TC/usr/bin's patch"):
    `# packages' configure scripts that run patch (stress)`; the MSYS2
    block's comment says the same, not "patch: zigbuild/patches/".
  - recipe/test-build-tools.R: lane recipe's one `source()` of
    test-env.R replaces this lane's unset list. Of the four names this
    lane added, R_CUSTOM_TOOLS_PATH, CMAKE_GENERATOR and CONFIG_SHELL
    were in test-env.R already; `R_ZIPCMD` ("names another zip") is
    added to test-env.R's list (lane recipe's R6 hand-off).
  - recipe/test-env.R: `R_ZIG_NATIVE_TOOLS` and its header line dropped
    (patch 0018 is gone; no reader is left, grep); the header names
    test-msys2-tools.R among the tests that source it.
  - recipe/test-native-tools.R: this lane's reduced test (no files, the
    build tools in usr/bin, no native/) with lane recipe's `source()`
    line; recipe.yaml keeps test-env.R in r-zig-native-tools'
    `files: recipe:`.
  - recipe/test-msys2-tools.R: its own unset list became the `source()`
    line (its R_CUSTOM_TOOLS_PATH and CMAKE_GENERATOR are set after it);
    test-env.R is in its output's `files: recipe:`.
  - scripts/conda-consume.sh: the header names both: r-zig-tcltk on
    win-arm64 since build 15 (lane recipe) and the native-tools and
    msys2-tools environments (this lane).
  - recipe/recipe.yaml merged in the three-way apply (git's merge
    driver): its changed lines equal this lane's (diff of the +/- lines
    of both diffs: none). r-zig-build-tools keeps lane recipe's
    `dynamic_linking` (binary_relocation false, overlinking_behavior
    error, glibc's seven names); r-zig-native-tools and
    r-zig-msys2-tools ship no file and take the top level's.
  Commits 2 to 5 applied with no conflict (scripts/verify-tree.sh keeps
  lane rzig's iconvlist check).
- **V (delta, lock 0b512c3435b4 before and after).** On the merged tree:
  `pixi install --frozen` (default, pkg); `zig fmt --check` of the 17
  changed .zig and .zon files (0.17.1); `bash -n` of the 9 changed
  shell scripts; shellcheck 0.11.0 `-S warning -x`: 17 findings against
  series 019's 18, the only difference the SC1011 this lane's rewrite
  removed (F8); stress.yaml and recipe.yaml parse, actionlint 1.7.12
  clean; the 10 changed or sourced .R files parse; `pixi run fetch`:
  "Applied the 17 patches"; `zig build -l` for slim (8 steps, check
  among them); `rzig-test` (252/252, fetch 12/12, bootgate 5/5, vendor
  4/4, check-test.sh 68 passed 0 failed); `toolchain-test` exit 0.
  `--render-only` of the six subdirs against series 019: linux and
  macOS the same 7 outputs and build strings; win-64 and win-arm64 9
  outputs (r-zig-msys2-tools added; win-arm64 with lane recipe's
  r-zig-tcltk); r-zig-build-tools without the eleven m2 run deps;
  r-zig-native-tools on r-zig-build-tools (exact), with
  r-zig-msys2-tools' build string, as in this lane's own render; every
  output `overlinking_behavior: error`.
- **V (delta, linux-64).** `build`, `verify-tree` ("installed tree
  verified", the three Renviron PATH entries) with
  ~/.local/share/R/linux-64-zig/4.6 present: lane rzig's series 008
  closes F30/F34 (X-9) without R_LIBS_USER. `toolchain` (`usr/ (make
  (built), zip (built))`), `verify-toolchain` (make 4.4.1, zip 3.0, an
  archive it lists), `compile-tree`, ND-18 (R CMD sh and a session with
  R_ZIG_TOOLCHAIN_ENV name its make and zip), recipe/test-build-tools.R
  on the compile tree (every unix block OK), and again with
  `R_ZIPCMD=/nonexistent/zip`, `R_CUSTOM_TOOLS_PATH` and `CONFIG_SHELL`
  set (the same output: test-env.R unsets them); `stress.R --list
  maps`, `--list --msys-tools g3`, `--native-tools` ("unknown option",
  rc 1); `package`, `package-toolchain` (the build-tools archive
  221,090 B, as the test stage's linux-64 row), `verify-package`.
- **V (delta).** `pixi run -e pkg conda-package` (linux-64), a private
  rattler cache (merge-recipe MF1: every test collected from a fresh
  extraction): exit 0, seven outputs, "all tests passed" seven times,
  0 "Overlinking against", 0 "linking check error"; 71 allow-list skips
  (merge-recipe's 70 plus libc.so.6 for usr/bin/zip, WD11);
  r-zig-build-tools' test runs test-build-tools.R with test-env.R (every
  block OK, zip included). `pixi run -e pkg conda-consume`: exit 0, seven
  environments.
- Not run here: Windows (kappa) and macOS hosts. The merge's Windows
  lines (test-native-tools.R's and test-msys2-tools.R's `source()`, the
  test-env.R names) run first in conda-package on win-64 (the test
  stage after integration, or CI).
- The lane's hand-offs (X-1 ND-10, X-2, X-4, X-6, X-7, X-10, the
  build-16 fold of ND-D1 to (e)) are in MERGE-LOG.md, "Deferred to
  Fixups" (merge-native), with their owners. X-3, X-5, X-8 and X-9 are
  closed by this merge (rows above).
- **X-1 closed (merge-wheel, series 030).** b15/lanes/native/ND-10-wheel.patch
  lands right after lane wheel's commits 1 to 5 (series 025-029), whose
  make-wheel.py and wheel-test-windows.py it edits: made a git patch on
  lane wheel's last tree, then applied three-way, with no conflict (lane
  rzig's make-wheel.py docstring line, build.zig's vendor step, kept). The
  same commit adds lane wheel's HANDOFFS.md §2 check to wheel-test.sh
  (utils::zip() runs usr/bin/zip with PATH = the venv alone). Checks:
  b15/integration/MERGE-LOG.md, section merge-wheel.
- **The build-16 fold: ND-D1 a becomes e (fixups; user, 2026-11-30).**
  MSYS2 is removed for users in build 15: no r-zig-msys2-tools output
  and no recipe/test-msys2-tools.R (N-1's run deps and ND-13's opt-in
  are gone with it), no stress `--msys-tools` flag or `msys_tools`
  input (N-17, N-24: stress.yaml has 12 inputs; `--msys-tools` is an
  unknown option now, as `--native-tools`), conda-consume.sh without the
  msys2-tools environment, and the texts that named the opt-in (recipe
  comments, build.zig's rcmdEnviron doc, pixi.toml's MSYS2 comment,
  test-env.R's and test-build-tools.R's headers). R's own
  `R_CUSTOM_TOOLS_PATH` stays documented for another userland (Rtools45's
  or Git for Windows' usr\bin). r-zig-native-tools stays, empty, depending
  on r-zig-build-tools (exact) (ND-D2, the user's answer). The recipe's
  staging build keeps its Windows m2 packages at build time only (m2-bash
  runs build.sh and the repository's scripts; no output depends on one).
  X-7's changelog line for r-zig-msys2-tools goes (the Bump agent). The
  checks are in MERGE-LOG.md, section "fixups".
- **ND-D6 (a), implemented at integration (fixups; user, 2026-11-30).**
  busybox.exe has two copies, sh.exe and bash.exe (busybox.zig's new
  `copies`); the other 54 hot names (`applets`) are copies of the
  launcher, as the long tail and gawk are: 87 launcher names.
  installBusybox, verify-toolchain.sh's and test-build-tools.R's texts
  and checks (busybox-w32 has exactly busybox.exe, sh.exe and bash.exe;
  the launcher list has sha512sum, sed and rm), applet.zig's and
  busybox/build.zig's docs follow. toolchain-test checks that both
  configurations build each launcher name's applet (V, delta, both
  zigs: 30/30 steps, 98/98 tests). The user's check, on kappa (win-64,
  conda-forge zig, the merged tree with every fixup, heavy lock held):
  - **V correctness.** verify-toolchain: "123 tools run with PATH =
    System32; busybox.exe and 2 copies, 87 launcher names". recipe/
    test-build-tools.R with the compile tree's R and PATH = System32:
    every block OK (busybox-w32 3 names; the launcher's 87 names: seq's
    quoted separator, gawk as awk, nproc, stat, sha384sum by its 8.3
    name; `sha512sum --status -c` from R, as arrow's nixlibs.R, through
    the launcher; exit codes 0 and 1). verify-package (verify-bundle.sh,
    both passes, scenario 5 in `rzü中`, btTools' 22 tool steps through
    sh, Git for Windows' MSYS first and after on PATH), recommended and
    verify-recommended, hermetic: all pass.
  - **V Ctrl+C.** Lane native's ctrlc.exe (CTRL_C_EVENT to the
    command's own console): `sleep.exe 1000` and `tail.exe -f` (hot
    names, now the launcher) and `yes.exe` exit 0xC000013A, as
    `busybox.exe sleep 1000` does; no busybox process left.
  - **V cost (b15/integration/fixups/kappa/nd6time.R).** The same
    compile tree, usr/bin's 54 hot names swapped between the launcher
    (a) and busybox.exe (b), one warm-up of each, then a b a b a b, the
    zig cache warm; medians of 3: a direct start of `sed.exe` from R
    17.1 ms (a) against 9.9 ms (b), from GNU make (`@touch $@`, 200
    recipes) 16.4 against 9.8 ms; R CMD INSTALL of Matrix (make,
    SuiteSparse's sub-makes) 232.7 against 233.9 s (a/b 0.995), of an
    autoconf configure package (59 checks) 21.9 against 21.4 s (1.023,
    within the runs' spread, 21.1-22.6 s), of nd6conf, a synthetic
    worst case of 500 one-command recipe lines that make starts itself
    plus 100 rounds of pipelines in configure.win, 20.6 against 16.9 s
    (1.218); the three together 275.2 against 272.2 s (1.011).
  - **V sizes.** usr/bin 95 files, 8,193,536 B on disk (F24's
    estimate: 8.2 MB); R-4.6.2-win-64-build-tools.zip 4,412,282 B
    (F24: 4.4 MB; F23's (b): 25.8 MB), the same sha256 when packaged
    twice (SR11).
  - **Decision (integration, by default): (a) stays.** The user's
    fallback rule is a failure or a build slower by more than about
    10%: nothing failed, and the real builds (Matrix, the autoconf
    package) are within 2.3%. Only the synthetic package, which is
    nothing but direct starts, is 22% slower: about 7 ms per program
    that make or R starts by name. If the user weighs that case, (c)
    (busybox copies for the names makefiles start most, such as rm, cp,
    mkdir, touch, sed; the launcher for the rest) costs 0.74 MB per name
    and needs no other change than busybox.zig's two lists.
  - Not run: win-arm64 (CI's windows-11-arm legs; the launcher is
    11 KB there, F15).
- **Bump (integration, 2026-11-30).** X-7's paragraph is in recipe.yaml's
  `14 → 15` entry with the fixups' changes: no r-zig-msys2-tools and no
  package depending on an m2 package (ND-D1 e), busybox copies for sh
  and bash only (ND-D6 a), r-zig-native-tools empty and exact (ND-D2).

## Long paths (build-15 final wave, 2026-12-01)

The blocker langs' kappa round 1 found (b15/integration/MERGE-LOG.md,
"Open for the final workflow"): since ND-D1 e busybox-w32 is the only rm
under R CMD, and its `rm -Rf` could not remove a path past MAX_PATH (260
characters), although kappa has LongPathsEnabled=1; build 14's MSYS2 rm
could. gifski's Makevars.ucrt and tok's rust_clean failed after a good
cargo build. Evidence and scripts: b15/final/longpath/ (ev/, kt/,
kstage/, logs/). Series tree 20e3cb20 plus this section's commit; lock
1cf4c9cd521a on gamma, delta and kappa.

### Decisions

| id | question | options (chosen ★) | reason |
|---|---|---|---|
| ND-LP1 | busybox-w32 and paths past MAX_PATH | (a) longPathAware in busybox.exe's manifest (upstream's long_paths line); (b) ★ r-zig patch 0004-long-paths: busybox's file calls take a long path in its `\\?\` form (GetFullPathNameW's absolute path), as MSYS2 and Git for Windows (core.longpaths) do; (c) both | (b) works with the system setting off, Windows' default, and on; (a) only with it on (F46): CI's runners and kappa have it on (F50), a user's machine mostly not, so (a) would pass CI and fail users. (a) also keeps opendir's own 257-character limit (F48: ls, find, cp -R and rm -Rf of a deeper tree fail). (c) adds to (b) only `cd` into a directory past MAX_PATH, where Windows then starts no program (F49), and needs the toolchain build to patch a .rc file. (b) is the smallest: 154 lines added and 22 removed in two .c files, nothing in the build, +1.5 KB per exe. Upstream's maintainer prefers (a) behind a FEATURE_LONG_PATHS option, off by default and not merged; a `\\?\` PR (#564) is open (F51). If upstream ships FEATURE_LONG_PATHS, r-zig can turn it on and keep 0004 for machines with the setting off |
| ND-LP2 | make.exe and zip.exe, which have their own limits (F54, F55) | (a) ★ record them; the next wave fixes make's directory reading (an opendir/readdir for its Windows build in place of mingw-w64's, which reads a directory past MAX_PATH from an unset buffer) and decides zip; (b) fix make here | the blocker's cells pass with 0004 alone (F57): a package's makefile names cargo's library (gifski's, 130-odd characters under R's TMPDIR), not the build scripts' directories, and R CMD INSTALL --build zips the installed package, whose paths are short (I). pkgconf, rzig and R itself take a long path with the setting on (F56); with it off, R fails as R does without r-zig (its front ends are longPathAware only, F52) |
| ND-LP3 | where the check lives | ★ recipe/test-build-tools.R's Windows block: a tree of 287 characters made, changed, copied, moved, archived, listed and removed by busybox through sh, then removed by rm started from R; each path checked by busybox | it runs in conda-package (r-zig-build-tools' test), CI's windows-latest and windows-11-arm legs, and kappa; busybox.exe is not longPathAware, so 0004's code runs there as on a machine with the setting off. It fails with the series' busybox (F58) |
| ND-LP4 | busybox's `link` (the launcher's link.exe) under R CMD comes before MSVC's link.exe | ★ keep | Rtools45's usr/bin and Git for Windows' have a link.exe too (GNU coreutils 8.32's), as build 14's MSYS2 set had: a package meets the same name under Rtools45. Only an MSVC-host rustc (conda-forge's) starts a bare `link.exe` from PATH, when it finds no Visual C++ tools itself (F53); that host builds none of R's Rust packages with or without the name (b15-langs F15, R7) |

Who: lane native's default for the final wave (2026-12-01); the user
may override ND-LP1 (to (c)) and ND-LP2 (to (b)).

### Findings

| id | tag | finding and evidence |
|---|---|---|
| F45 | V | reproduced, kappa (LongPathsEnabled=1): the series' busybox (patches 0001-0003, delta's cross build `d0ab938a0f27`) fails every operation on a tree with a 276-character directory and files of 280 and 350 characters, under its sh with PATH = System32 (mkdir -p, redirection, touch, cat, test, ls, find, chmod, sed -i, mv, cp -R, tar c and x, rm -Rf, rmdir; du exits 0 counting 4 of the tree's 24 KB; ev/deep-kappa.tsv, column v0; "can't remove '...out': Directory not empty" in ev/deep-kappa-stderr.log), and so does its rm.exe started from cmd. Under R CMD sh in the compile tree (logs/kappa/B-deep-rcmd-series.tsv) the same rows fail, and gifski's and tok's cells fail at their `rm -Rf` again (logs/rust-cells.tsv, series-* rows; logs/collect/series-*/install.log: Makevars.ucrt:14, Makevars.win:36) |
| F46 | V | Windows' file calls and a path past MAX_PATH (kappa, Windows 11 Pro 22621; ev/probe-kappa.txt, ev/lpprobe.c.txt): without longPathAware (RtlAreLongPathsEnabled() = 0) the ANSI calls (CreateDirectoryA, CreateFileA, GetFileAttributesExA, FindFirstFileExA, MoveFileExA, DeleteFileA, RemoveDirectoryA), the wide ones and the UCRT's narrow ones (_mkdir, _open, _stat64, rename, _unlink, _rmdir) fail on plain paths of 300, 1000 and 2000 characters (error 3) and succeed on their `\\?\` form; with longPathAware (RtlAreLongPathsEnabled() = 1, the setting on) both forms succeed. So busybox's ANSI calls take the `\\?\` form with no change to wide calls. Windows needs the program's longPathAware and the system's LongPathsEnabled together (Microsoft's "Maximum Path Length Limitation"; A for the setting-off case, which kappa cannot show: a program without longPathAware behaves the same) |
| F47 | V | busybox-w32's causes (FRP-6354-g5f09fb446): busybox.exe's manifest (win32/resources/resources.rc) has no longPathAware (F16); its file calls are ANSI or the C runtime's, with the path as given (win32/mingw.c); opendir() (win32/dirent.c) returns ENAMETOOLONG for a name of 258 characters or more; mkstemp() (sed -i's temp file) opens with the C runtime's open, not the wrapper |
| F48 | V | four busybox builds on that tree, kappa, the setting on (ev/deep-kappa.tsv; kt/deep.sh, kt/deep.bat; delta's cross builds, conda-forge zig): v0 (the series') fails 25 of 26 rows; vA (the manifest only, upstream's line) fails ls, find, cp -R and rm -Rf by absolute paths (opendir's limit; du counts 12 KB) and passes the rest, relative paths under 258 characters included; vB (patch 0004 only) passes all but `cd` into the 276-character directory; vC (both) passes all 26. rm.exe (the launcher) started from cmd: v0 fails, vA, vB and vC pass. vB is not longPathAware, so its column is (b)'s result with the setting off as well as on (F46) |
| F49 | V | a current directory past MAX_PATH (kappa, ev/cwd-kappa.txt): vC's sh changes into a 277-character directory and runs `pwd` and an applet in its own process there, but starts no program: vB's and vC's busybox.exe and System32's cmd.exe all fail with "Invalid argument" (CreateProcess) |
| F50 | V | GitHub's Windows runners set LongPathsEnabled=1: actions/runner-images' Configure-BaseImage.ps1 ("Enable long path behavior", `Set-ItemProperty ... LongPathsEnabled -Value 1`) is in build.windows-2025.pkr.hcl (windows-latest) and build.windows-11-arm64.pkr.hcl (windows-11-arm) (ev/github-runners-and-upstream.txt, read 2026-12-01; I: the runs use these images). Windows' default is 0 (A) |
| F51 | V | upstream busybox-w32: issue #562 and PR #564 (`\\?\` and wide calls; open; the maintainer prefers the manifest), branch long_paths commit ed525e2 (FEATURE_LONG_PATHS, default n: longPathAware and wide calls in opendir, readdir and get_file_attr; needs LongPathsEnabled), in neither master nor FRP-6354 (ev/upstream-ed525e2.patch.txt) |
| F52 | V | R 4.6.2's front ends are longPathAware only (src/gnuwin32/front-ends/*.manifest; build.zig's manifest for them, line 2802): R takes a long path with the setting on, as F56 shows |
| F53 | V | Rtools45 on kappa: C:\rtools45\usr\bin\link.exe is "link (GNU coreutils) 8.32"; Git for Windows has usr\bin\link.exe. langs round 1's conda-forge rust (MSVC host) ran a bare `link.exe` and got busybox's ("Usage: link FILE LINK", b15/lanes/langs/ev/test-kappa-r1/B/raw/runs/cfrust-rxtpl/install.log); kappa has Visual Studio 2022 Build Tools without the VC tools. rustc runs the link.exe of Visual C++ tools it finds itself before trying PATH (I) |
| F54 | V | make.exe (GNU make 4.4.1 built with zig, longPathAware), kappa, the setting on (kstage/lp-tools.R, logs/kappa/lp-tools-tree-0004.tsv): a target in a 279-character directory stops make with "make: *** readdir <dir>: Illegal byte sequence.  Stop.", for the build, an up-to-date run and `$(wildcard)`; `make -C` into it: "getcwd: Result too large". make's Windows build uses mingw-w64's opendir (zig's lib/libc/mingw/misc/dirent.c), which copies `_tfullpath(szFullPath, szPath, MAX_PATH)`'s result unchecked: past MAX_PATH the buffer is unset |
| F55 | V | zip.exe (Info-ZIP 3.0 built with zig, longPathAware), the same tree and setting: `zip -r -q t.zip target` exits 0 with the 2 files under 260 characters and without the one under the 279-character directory (busybox's unzip lists 2) |
| F56 | V | the same tree and setting: pkgconf finds a .pc in the 279-character directory through PKG_CONFIG_PATH; rzig's gcc.exe compiles a source there with an include from there into an object there, with conda-forge's and upstream zig; R's dir.create(recursive), writeLines, file.exists, readLines, list.files(recursive), file.copy, file.rename and unlink(recursive) on 288 to 294 characters all work (logs/kappa/lp-tools-tree-0004.tsv) |
| F57 | V | the blocker's cells, kappa, the compile tree with patch 0004 (busybox `865ac04bfba0`), test-kappa-r1's driver at its path lengths (runs-lp1 for runs) and R's default TMPDIR under it: cf-gnu-gifski-gnu, cf-gnullvm-gifski-gnu, up-gnu-gifski-gnu, up-gnullvm-gifski-gnu, cf-gnullvm-tok, up-gnullvm-tok and cf-gnu-tok install, load and pass their smoke, with UCRT, kernel32 and synch imports, nothing in HOME or rzig's cache (logs/rust-cells.tsv; the `rm -Rf ... ./rust/target` lines and "DONE" in logs/collect/*/install.log). With the series' busybox put back in usr/bin, cf-gnullvm-gifski-gnu and cf-gnullvm-tok fail at their rm again (F45) |
| F58 | V | recipe/test-build-tools.R with the compile tree's Rscript and PATH = System32 (kappa, logs/kappa/A-test-build-tools.log): every block OK, the new one "busybox makes, copies, moves, archives and removes a tree of 287 characters"; test-native-tools.R OK; verify-toolchain: "123 tools run with PATH = System32; busybox.exe and 2 copies, 87 launcher names". The new block fails with the series' busybox ("Kappa checks") |

### Kappa checks (2026-12-01, the heavy lock 14:47-15:24, 15:46 and 15:47)

| what | result |
|---|---|
| `pixi run package-toolchain` (busybox with 0004 built by the toolchain build, conda-forge's win-64 zig), `verify-toolchain`, `build`, `compile-tree` | ok; R-4.6.2-win-64-build-tools.zip 4,418,792 B (4,412,282 before, ND-D6's measure); usr/LICENSES/busybox-w32/patches/ has 0001-0004 |
| recipe/test-build-tools.R, test-native-tools.R | ok (F58) |
| kt/deep.sh under `Rcmd.exe sh`, the tree's busybox and the series' (logs/deep-rcmd.tsv) | 0004: 24 of 25 rows ok, `cd` into 277 characters fails as designed (F49); series: 24 of 25 fail, du exits 0 (F45) |
| lp-tools.R: make, zip, pkgconf, rzig with both zigs, R | F54, F55, F56 |
| the Rust cells | F57: 7 of 7 ok with 0004; 2 of 2 fail with the series' busybox |
| the check bites (kstage/C.bat, D.bat) | test-build-tools.R with the series' busybox in usr/bin stops earlier, at the busybox block (that exe is not SOURCES' file); its deep-tree block alone (kstage/lp-block.R, the block's text verbatim): mkdir fails with the series' busybox, OK with 0004's (286 characters); test-build-tools.R with 0004's back: every block OK (logs/kappa/C-*.log, D-*.log) |

### Not verified

- The system setting off on a real machine: kappa keeps it on (no
  registry change); vB, which is not longPathAware, stands for it (F46,
  F48), as does CI's runners' busybox (setting on, no manifest).
- win-arm64 on hardware: 0004 builds for aarch64-windows-gnu with both
  zigs (delta, ev/bb-matrix.tsv); CI's windows-11-arm legs run the new
  check.
- Upstream zig's busybox on Windows hosts: delta's cross builds with
  upstream zig (ev/bb-matrix.tsv); kappa built with conda-forge's.
- Paths with non-ASCII names past MAX_PATH (a 255-character component in
  UTF-8 can pass find data's 260 bytes; upstream's wide readdir is for
  that).

### Commits (the user commits; b15/final/longpath/)

1. `fix: busybox-w32 takes paths past MAX_PATH in their \\?\ form, so a package's rm -Rf of a cargo target directory works on Windows (b15-native ND-LP1)`:
   zigbuild/busybox/patches/0004-long-paths.patch (new),
   zigbuild/busybox/build.zig, zigbuild/toolchain/busybox.zig (the
   patch lists, and the manifest note), recipe/test-build-tools.R
   (ND-LP3), recipe/recipe.yaml (r-zig-build-tools' file list and the
   14 → 15 entry).
2. `docs: the b15-native record of long paths: busybox's patch 0004, make, zip and R, GitHub's runners and the link applet (ND-LP1 to ND-LP4)`:
   this section and the open items.

## Proposed commits (the user commits)

Five commits, one per topic, in this order (review R8, N-25; also in
b15/lanes/native/COMMITS.md with the git commands). What holds per
commit: commit 1 builds, and the recipe's tests it carries pass with it
alone (the toolchain layout, R's PATH and defaults in build.zig and the
patches, and the recipe that packages and tests them move together).
Commit 2 passes rzig-test alone. Commit 3 holds the verify scripts for
commit 1's layout: between commits 1 and 3, 73676a7's verify scripts
would fail on Windows (they look for native/, etc/fstab and MSYS2's
tools), so commits 1 to 3 go in one PR, whose CI runs once, on its
head. Commits 4 and 5 need commit 1.

1. `feat: one build-tools group on every OS: busybox-w32 with r-zig's applet launcher and cygpath, make, zip and pkgconf built with zig on Windows, zip on linux and macOS, R's PATH and defaults for them, no MSYS2 file; patch 0018 dropped (ND-1, ND-2, ND-4, ND-5, ND-9, ND-13, ND-14, ND-16, ND-18, ND-20, ND-D1 to ND-D5, WD11)`
   zigbuild/toolchain/ (build.zig, build.zig.zon, busybox.zig, conda.zig,
   make.zig, pkgconf.zig, zip.zig, licenses/README.md; licenses/m2-*/ and
   licenses/take-m2.py deleted), zigbuild/zip/build.zig,
   zigbuild/make/build.zig, zigbuild/busybox/ (build.zig, build.zig.zon,
   usage_h.zig; new applet.zig, cygpath.zig), build.zig,
   zigbuild/patches/R-4.6.2/ (0009, 0014, 0017; 0018 deleted),
   recipe/ (recipe.yaml, build.sh, test-build-tools.R,
   test-native-tools.R, test-toolchain.R, test-compilers.R,
   test-preflight.R; new test-msys2-tools.R), scripts/env.sh,
   scripts/compile-tree.sh, scripts/conda-consume.sh, pixi.toml
   (comments)
2. `fix: rzig names R's own build tools on every OS (ND-3)`
   zigbuild/tools/rzig/check.zig, zigbuild/tools/rzig/groups.zig
3. `test: the verify scripts for the native build tools, the launcher, cygpath and zip, and R's PATH with R_ZIG_TOOLCHAIN_ENV (ND-8, ND-19)`
   scripts/verify-toolchain.sh, scripts/verify-tree.sh,
   scripts/verify-bundle.sh, scripts/config-parity.sh
4. `chore: the stress suite's Windows legs on the build tools, --msys-tools report-only, a maps row (ND-7, ND-6)`
   stress/stress.R, stress/README.md, stress/packages.tsv,
   stress/local/zigcmake/configure.win, .github/workflows/stress.yaml
5. `docs: the build tools, r-zig-msys2-tools and R_ZIG_TOOLCHAIN_ENV's build tools in the README, and the b15-native record`
   README.md, .github/devdocs/b15-native/PLAN.md

Outside this tree: b15/lanes/native/ND-10-wheel.patch (lane wheel's
files; lands with commit 1, X-1), b15/lanes/native/DOCS-HANDOFF.md (lane
docs, X-6), the recipe's 14 -> 15 paragraph (integration, X-7).

## Final review (2026-12-01)

The final review of the build-15 series (b15/final/review-windows,
review-packaging; confirmed in b15/final/refute-rev, V) found these in
this lane's applet launcher (series 020, its reach widened by 054,
ND-D6 a). Fixed in series 086 (the user commits; scratch and evidence
b15/final/rfix/):

| id | what was wrong | fix |
|---|---|---|
| W2 | the launcher built busybox.exe's path from its own long name (GetLongPathNameW), not from the path it was started by. R starts the tools by 8.3 paths when R_HOME has spaces, and where the long form of `<dir>\busybox.exe` passes MAX_PATH and the short one does not, CreateProcessW failed and every rm, cp or sed exited 127 ("cannot start busybox.exe beside it", Windows error 3) on a machine with LongPathsEnabled off. V: kappa, the launcher without longPathAware, busybox.exe's long form 351-353 characters (refute-rev/logs/probe-kappa.log 57-59). Build 14's busybox copies had no such step | busyboxPath: busybox.exe beside the path GetModuleFileNameW gives (the one it was started by); the long name is read for the applet's name only. Test "busyboxPath: ..." |
| W6 | tail() found argv[0]'s end only by a leading quote; the C runtime turns quoting on and off at every `"` inside argv[0] too, so for `C:\a"b c"\seq.exe 3` busybox got `c"\seq.exe 3` as arguments (no known caller writes that form) | tail() reads argv[0] as the C runtime does; three cases join its test |
| W7 | Ctrl+C reaching busybox (a handler, not NULL) and the job ending busybox with the launcher have no automated check; both were verified once by hand (fixups FX-6, lane native's ctrlc.exe: 0xC000013A, 0 processes left) | not automated (nit): a check needs a console process group and a Ctrl+Break sender on the runner. Recorded here as a manual check: after any change to SetConsoleCtrlHandler or the job's flags in applet.zig, run FX-6's check again on kappa (b15/integration/fixups) |

PKG-6 (series 081 left it; fixed in series 087): installBusybox's
SOURCE note, shipped as usr/LICENSES/busybox-w32/SOURCE in
r-zig-build-tools on Windows, the build-tools zip and wheel, named only
"MSYS2-style drive paths, make's flags" for r-zig's patches; it now
names all four (0001 drive paths and make's flags, 0002 the checksum
applets' long options, 0003 an applet started by its 8.3 name, 0004
paths past MAX_PATH), each still saying what it changes and why.

Checks (V, lock 1cf4c9cd521a): toolchain-test with conda-forge zig and
upstream zig on delta, 32/32 steps, 109/109 tests (the busyboxPath test
the one more than 082; b15/final/rfix/logs/delta1/20-, 21-*.log); the
launcher cross-built for x86_64- and aarch64-windows-gnu with both zigs
(05-launcher.log). kappa (win-64, heavy lock 2026-12-01 17:21-18:17,
b15/final/rfix/kappa/logs/): toolchain-test 32/32 steps, 109/109
tests; refute-rev's W2 probe with the fixed launcher (probe.log):
started by an 8.3 path whose long form puts busybox.exe at about 355
characters, both the launcher and its variant without longPathAware
start busybox (rc 42; the variant gave 127 before the fix), and at 150
and 250 characters too; W6, a real busybox under the name echo.exe
started as `sh" "ort\echo.exe a b`, prints `a b` (before the fix busybox
got `ort\echo.exe a b`). package-toolchain, verify-toolchain ("usr/
verified: 123 tools run with PATH = System32; busybox.exe and 2 copies,
87 launcher names") and verify-package (both passes, scenarios 1 to 5)
pass with the new launcher in the build-tools archive.
