# b16 T9: unix zig-libs, the linux C++ runtime switch, CA order, iconv

Build 16 workstream B16-D52 (B16-X1, B16-D49, D50, D51; libs D181-D190).
Base 12792de. Lands as build 16's last stacked PR if libs' unix zig-*
packages are on universe by then, else build 17's first.

## What changes

- rzig (environment.zig item 4): `<env>/zig-libs/<triple>` on every OS
  (target.zigLibs: x86_64-linux-gnu, aarch64-linux-gnu, x86_64-macos,
  aarch64-macos, <arch>-windows-gnu), right before its environment, as
  plain -I/-L on unix, never an rpath, never OpenMP's provider.
- R_ZIG_ENV_LIBS=1 (envlibs.zig, onoff rule; unix; Windows ignores it):
  compile as through build 15: no zig-libs anywhere, no iconv archive,
  linux C++ with gcc's libstdc++. R_ZIG_SYSTEM_LIBS implies it on linux.
  rzig also drops a caller's zig-libs -I/-L/archive words under it.
- linux C++ runtime (B16-D54): zig's libc++, statically, as macOS and
  Windows (rzig/build.zig `linux_libcxx_default = true`; repo option
  `-Drzig-linux-libcxx=false` builds the old default): no libstdc++
  flags, -lstdc++ is -lc++, a C shared link gets -lc++, the C++
  preflight needs no libstdc++ headers. R_ZIG_ENV_LIBS=1 gives
  libstdc++ exactly as before (T-A1).
- linux C++ shared links with libc++: rzig warns when the link's own
  objects or archives use the C++ API of a library built with libstdc++
  (a .so whose version needs name libstdc++.so, an archive outside
  zig-libs with std::__cxx11 names): an undefined C++ name of theirs and
  a C++ name the library's .dynsym (an archive's symbol table) defines
  share their first component (namespace, class or free function:
  icu_78, OGRGeometryFactory, v8; std's, operators and special names
  never count). It names the library, that component and
  R_ZIG_ENV_LIBS=1 (ziglibs.libstdcxxLibrary; headers, symbol and string
  tables only). Not for a C API alone, nor an executable (T9-F9).
- linux C++ shared links with libc++ also take cxx_libcxx.o (rzig's
  objects/cxx_libcxx.zig, installed beside rzig: R_zig_cxx_stdlib =
  "libc++"); patch 0022 (cxx-runtime-check) reads it in AddDLL and warns
  when one session loads C++ packages of both runtimes (no marker and
  DT_NEEDED libstdc++.so: libstdc++), naming the packages to reinstall
  (design F b).
- linux shared links: zig-libs archives' symbols stay local (a version
  script in rzig's cache from their symbol tables, plus
  -Wl,--undefined-version; none with the caller's own version script):
  zig takes no --exclude-libs (ziglibs.hideScript).
- linux and macOS links: zig-libs' lib/libiconv.a by path, last (D51).
- unix etc/Rcmd_environ (build.zig unixRcmdEnviron), sourced by bin/Rcmd
  (patch 0008) for every R CMD subcommand and so every process an R CMD
  starts, as Windows' Rcmd_environ; not plain R sessions (B16-D56,
  recorded against R-D62): R_ZIG_LIBS, zig-libs' .pc files first on
  PKG_CONFIG_PATH and its bin after PATH, each only when the directory
  exists, unless the switch.
- etc/r-zig.cmake (unix): the environments' zig-libs on
  CMAKE_PREFIX_PATH, unless the switch.
- patch 0011 (D50, B16-D55): R_ZIG_CA_BUNDLE unset or empty: upstream
  exactly. Set (every unix etc/Renviron, conda too: R's environment's
  ssl/cacert.pem, never CONDA_PREFIX): CURL_CA_BUNDLE, SSL_CERT_FILE,
  SSL_CERT_DIR (CAPATH), R_ZIG_CA_BUNDLE, then the system bundles.
- Release note: a certificate added with update-ca-certificates (a
  TLS-inspecting proxy's) is no longer trusted by default (the system
  bundle comes after R's environment's); set SSL_CERT_FILE to the
  system bundle, or empty R_ZIG_CA_BUNDLE. R_ZIG_ENV_LIBS does not
  change it (README).
- Release note: C++ packages on linux link zig's libc++; sf, terra,
  gdalraster, lwgeom, magick, protolite, RProtoBuf and V8 need
  R_ZIG_ENV_LIBS=1 on linux until libs ships their libraries as zig-*
  packages; libraries built with build 15 or earlier are libstdc++ and
  R warns when both meet in a session (README).
- RZIG_TRACE: unix links print `lib -l<n> <file>`; stress.R's zig-libs
  column on every OS, expect keys `<os>+envlibs=` under the switch.

## Decisions

| id | question | chosen | by, date |
|---|---|---|---|
| T9-A | switches | (a) one switch: two broken states of four avoided | implementer default (pending the user's menu), 2026-12-06 |
| T9-B | name | (a) R_ZIG_ENV_LIBS | implementer default (pending the user's menu), 2026-12-06 |
| T9-C | when libc++ is linux's default | (a) now with T9 (B16-D54; rejected: libstdc++ with C++ zig-* skipped; T9 to build 17): the 7 rows below need R_ZIG_ENV_LIBS=1 on linux | user, 2026-12-06 |
| T9-D | where R CMD gets zig-libs' pkg-config path | (a) unix etc/Rcmd_environ, every R CMD subcommand as Windows (B16-D56; rejected: INSTALL/SHLIB/build/check only); missing directories not added | user, 2026-12-06 |
| T9-E | C links of C++ objects under libc++ | (a) -lc++ on every C shared link (measured: no size change for C packages) | implementer default (pending the user's menu), 2026-12-06 |
| T9-F | libraries built before the flip | (b) a marker in libc++ C++ packages (cxx_libcxx.o: R_zig_cxx_stdlib), patch 0022 warns at load, after the library's init routine; libstdc++ builds unchanged (T-A1), a missing marker with NEEDED libstdc++.so counts as libstdc++. Marker as a link object: zig takes no --defsym. The menu's other options (design question F): (a) document "reinstall C++ packages"; (c) an ABI tag in the default user library path (a fresh library after the flip) | implementer default (pending the user's menu), 2026-12-06 |
| T9-G | R_ZIG_SYSTEM_LIBS | (a) implies the switch | implementer default (pending the user's menu), 2026-12-06 |
| T9-H | CA rule scope | (a) every unix build, R's own env's bundle, never CONDA_PREFIX (B16-D55, refines D50) | user, 2026-12-06 |
| T9-I | SSL_CERT_DIR | (a) honoured as CAPATH before R's environment's file; R_ZIG_CA_BUNDLE unset: upstream exactly (B16-D55) | user, 2026-12-06 |
| T9-J | zig-libs' symbols in package exports (review 4) | a version script from the archives' symbol tables (zig has no --exclude-libs); macOS none: zig's Mach-O link takes no -hidden-l, -load_hidden or -unexported_symbols_list, and the package's calls bind its own copies there anyway (T9-F7) | implementer default (pending the user's menu), 2026-12-06 |
| T9-K | archives in the iconv test (review 9) | each member's symbol string table, not the archive symbol table alone (which lists defined names only and misses an archive over iconv, libxml2.a); a plain ELF or Mach-O object the same way, not its whole bytes (review 2 finding 6) | implementer default (pending the user's menu), 2026-12-06 |
| T9-L | when the libstdc++ hint fires (review 2 finding 1) | (b) C++ shared links whose objects use a C++ scope the library defines (T9-F9). Rejected: (a) every link that takes such a library (false alarms: xml2, igraph, V8's configure); (c) a reworded hint on every such link ("if this package then fails at load") | implementer default (pending the user's menu), 2026-12-06 |

## Findings

- T9-F1: zig-icu (libs' second batch) is the first linux zig-* library
  that needs libc++ (icu-uc.pc: -lc++). With libstdc++ kept (C b) a
  package over it links both runtimes into one .so and runs (a simple
  icu::UnicodeString use); a C++ zig-* API that passes std types (a
  fixture std::string function) does not load ("undefined symbol
  ...std::__cxx11..."). The C b condition for the flip is met when
  zig-icu reaches universe.
- T9-F2: mixing settings crashes: Rcpp built under R_ZIG_ENV_LIBS=1
  (libstdc++) and a cppFunction compiled without it by a linux-libcxx
  rzig abort R at the first exception (contract's no-make run before
  contract-test.sh passed the switch on). The switch is library-wide.
- T9-F3: a small C package over zlib and iconv is 1.0 MB with zig-libs'
  static libz and libiconv (GNU libiconv's tables), 4.5 KB with the
  env's shared ones (switch on); no NEEDED libz or libiconv.
- T9-F4: lld takes an archive's members for a shared library's undefined
  symbols too: with zig-libs' libiconv.a on every link, libR.so's
  libiconv_* pulled iconv.o (0.9 MB, exported) into every package
  (foldconst.so 3.9 KB -> 932 KB, stress leg 2). rzig now adds the
  archive only when the link's own objects, archives or a source
  compiled in the same command name libiconv (a byte search); the rows
  again: C packages back to leg 1's sizes.
- T9-F5: with libstdc++ kept, zig-icu's `-lc++` (icu-uc.pc) breaks a
  configure probe that compiles and links in one command: zig adds its
  libc++ headers beside libstdc++'s ("declaration conflicts with target
  of using declaration", cstdlib, std_abs.h). stringi's system-ICU probe
  then fails and it builds its bundled ICU 74 (stress leg 2: smoke
  "ICU.system FALSE"). With libc++ (linux-libcxx) the probe links and
  runs, and stringi uses zig-icu 78.3. A separate compile and link
  works under libstdc++ (both runtimes in one .so).

- T9-F6: zig 0.17.1 (conda-forge's and upstream's) rejects
  -Wl,--exclude-libs (any form), -Wl,--defsym, -Wl,-Bsymbolic-functions
  and -Wl,--export-dynamic-symbol on linux ("unsupported linker arg"),
  and keeps only the last of two --version-script; an anonymous version
  script with only `local:` names leaves every other symbol exported
  (omega, flags.sh, flags2.sh).
- T9-F7: macOS: a package keeps exporting the zig-libs archive symbols it
  links (zlt: 38 by nm -gU) but calls them directly (otool -Iv: no stub
  for _libiconv_open or _compress), so nothing to fix for binding; zig's
  Mach-O link takes none of ld64's hiding options (omicron, machide.sh).
- T9-F8: linux before the fix: zltx (zlt with a caller's `global: *`
  version script, rzig then adds none) exports 40 zlib/iconv names and
  LD_DEBUG=bindings shows its libiconv_open, libiconv, compress and
  uncompress bound to the tree's conda libiconv.so.2 and libz.so.1
  (libR's), not its static copies; zlt (rzig's version script): 0
  exported, no binding (internal calls), loads and runs.

- T9-F9 (review 2 finding 1): the libstdc++ hint fired where no C++ API
  is shared: xml2 and igraph (ok rows) take the env's libicuuc.so, a
  libstdc++ build, through libxml2's .pc file and use only libxml2's C
  API; V8's log had it four times, its configure executables' links.
  Following it would have moved a whole library back to libstdc++ and
  dropped zig-libs. Now: shared links only, and only when a C++ name the
  link's objects use and one the library defines share their first
  component. Exact names cannot be matched: the two runtimes' std types
  mangle differently (forceTo's std::__1::unique_ptr against
  std::unique_ptr), which is the failure the hint is about.
- T9-F10 (review 2 finding 2): patch 0022 warned between R_RegisterDLL
  and R_init_<pkg>. With options(warn = 2) the error left the library in
  LoadedDLL uninitialised, a retry took AddDLL's already-loaded branch
  (no init, no registered routines), and each retry added the name to
  the runtime's list again. Now the check runs after the init block, and
  a name is listed once (an unload and a load again).
- T9-F11 (open): a package whose own version script has `local: *`
  (and no R_zig_cxx_stdlib in `global:`) hides the marker; patch 0022
  then reads it as no marker: libstdc++ when it needs libstdc++.so, else
  no runtime, so a missed warning, never a wrong one.
- T9-F12 (open): rzig's zig-libs version script stops a package that
  re-exports a zig-libs symbol on purpose; such a package passes its own
  version script, and rzig then adds none (ziglibs.hideScript).
- T9-F13 (open): C shared links of C++ objects (`-lc++` appended, T9-E
  a: tok's cc-rs objects, CMake C targets) get no marker, so patch 0022
  cannot see their runtime (no NEEDED libstdc++.so either: no runtime).
- T9-F14 (review 2 finding 7): the default leg's report said "zig-*
  sysdeps not in the env (conda's libraries used)" and its rows
  "zig-openssl missing", but stress.sh had copied libs' local zig-libs
  into the env without conda-meta, and those rows linked from it (their
  -l from zig-libs lists). stress.R now says "no conda-meta record" and
  that zig-libs holds files without records when it does.
- T9-F15: rzig's smoke-test.sh (rzig-test <tree>) printed the trace
  lines through `sed | head -8`; under pipefail sed's SIGPIPE (141)
  stopped it when head closed first: 2 of 4 default runs on omega in
  round 3 (the line predates T9). Now `sed -n '1,8s/^/   /p'`: 4 of 4.

## Tests (b16 T9, omega linux-64 and omicron osx-arm64)

The first T9 table claimed more than ran (review finding 2): its
"smoke" was scripts/smoke-test.sh (base R); rzig's smoke-test.sh with a
tree (rzig-test <prefix>) and wheel-test.sh had not run, and the whole
stress legs 2 and 3 ran on the rzig before T9-F4's fix. After B16-D54
and the review fixes (2026-12-06):

| test | where | result |
|---|---|---|
| rzig unit tests | omega, both zigs; omicron | pass |
| rzig-test (unit, check-test.sh, link-objects-test.sh) | omega, both zigs | pass |
| T-A1: 12792de's commands vs R_ZIG_ENV_LIBS=1 (default and -Dlinux-libcxx=false builds), and vs no zig-libs with libstdc++ (linux) / default (macos) | omega | identical, 0 fails |
| tree: build, verify-tree, smoke, toolchain, compile-tree, contract | omega | pass; contract: static libc++ in Rcpp and minqa |
| contract, R_ZIG_ENV_LIBS=1 | omega | pass, libstdc++ in every C++ package |
| rzig-test <tree>, default and R_ZIG_ENV_LIBS=1 | omega | pass (libc++: marker in the C++ library, none in the C one; libstdc++: NEEDED libstdc++.so.6) |
| verify-bundle (standalone archives) | omega | pass (static libc++, TLS order) |
| wheels and wheel-test.sh | omega | pass (static libc++; the C/C++ package builds without r-zig-compilers) |
| zig-libs exports (zlt), runtime check at load (cxa, cxb, cxc), libstdc++ hint (hintp, hintc) | omega | T9-F8; warnings as designed; hint once, not for C or under the switch |
| stress, whole packages.tsv, R_ZIG_ENV_LIBS=1 | omega | 54/54 ok, 127 deps ok; every row as the first T9 leg 1 |
| stress, whole packages.tsv, default (libc++) | omega | 46 ok, 7 install-failed abi (magick, sf, terra, gdalraster, protolite, RProtoBuf, V8: expects now fail-abi), lwgeom skipped (sf); 0 unexpected; statuses as the first T9 leg 3; sizes -0.9 MB per package (T9-F4's fix), each fail-abi row's log has rzig's R_ZIG_ENV_LIBS hint |
| build, verify-tree, smoke, compile-tree, zig-libs packages (zlt, zla, cxlt, icut), tls-check | omicron osx-arm64 | pass (T9-F7) |

Round 3 (review 2's findings, 2026-12-06), omega linux-64 unless noted:

| test | where | result |
|---|---|---|
| rzig unit tests, final sources | omega both zigs; omicron osx-arm64 both zigs | 289/289 each |
| rzig-test (unit, check-test.sh, link-objects-test.sh) | omega, both zigs | pass |
| tree: build, verify-tree, smoke, toolchain, compile-tree, contract, contract with R_ZIG_ENV_LIBS=1 | omega | pass |
| rzig-test <tree>, default | omega | 141 twice in 4 runs before T9-F15's fix; 3 of 3 after |
| rzig-test <tree>, R_ZIG_ENV_LIBS=1 | omega | pass (twice) |
| stress rows xml2, igraph, V8, magick, default leg | omega | xml2, igraph ok, no hint (round 2: one each); magick fail-abi, one hint (libMagick++, Magick); V8 fail-abi, one hint (libv8_monolith.a, v8; round 2: four); 13 deps ok, 0 unexpected |
| stress row openssl, default leg | omega | ok; header and column say "no record" (T9-F14) |
| hintp (C++ over libicuuc.so) / hintc (C over it) / hintp with R_ZIG_ENV_LIBS=1 | omega | one hint (icu_78) / none / none |
| patch 0022 under options(warn = 2) (cxd with R_init_cxd) | omega | the error leaves cxd loaded with its routine registered; the retry loads it and .Call works; after dyn.unload and dyn.load the list names cxd once |

Not run: linux-aarch64, osx-64, Windows, the conda recipe.

**Bump (2026-12-07).** The zig-libs order, the linux C++ runtime,
R_ZIG_ENV_LIBS, patch 0022's warning and patch 0011's CA order are in
recipe.yaml's `15 → 16` entry.

## Note, 2026-12-14: the user's menu

Wave 18 reviewed these defaults against the design where every library
comes from libs-zig-pixi first (wave18 W18-E1 to W18-E6):
- T9-A and T9-B: kept, one switch named R_ZIG_ENV_LIBS (W18-E1); on
  macOS too (W18-E2).
- T9-G: R_ZIG_SYSTEM_LIBS is removed in build 18; setting it prints a
  warning (W18-E3).
- T9-E, T9-F, T9-J, T9-K, T9-L: kept as recorded; their messages name
  the opt-in (W18-E4).
- R_ZIG_ENV_RPATH: kept until repo/ is kept or retired (W18-E5).
- rzig's linux libc++ build option: removed, libc++ is the only linux
  build (W18-E6).
