# b17-oner: one R, no conda-forge library in R's binaries (linux, macOS)

Until build 16, R on linux and macOS linked conda-forge's shared
libraries (zlib, xz, ICU, libcurl and OpenSSL, cairo, pango, glib,
fontconfig, ...), and the standalone tree carried copies of them. Build
17 links libs-zig-pixi's static zig-* archives (universe,
`<env>/zig-libs/<triple>`) instead: R's binaries need no conda-forge
library but libomp (flang-pixi's, universe). Windows is unchanged in
this record (conda-forge's DLLs; see "Windows" below).

## Change

- pixi.toml: unix's r-libs and slim features take zig-zlib, zig-bzip2,
  zig-xz, zig-zstd, zig-pcre2, zig-libiconv, zig-libcurl, zig-icu,
  zig-libdeflate, zig-libpng, zig-cairo, zig-pango, zig-harfbuzz,
  zig-fontconfig, zig-freetype and zig-glib (their closure comes as
  their dependencies), and, for packages only, zig-libxml2 and
  zig-libuv. Windows keeps conda-forge's.
- zigbuild/config/{linux-x86_64,linux-arm64,osx-arm64,osx-x86_64}-
  {slim,full,minimal}/subst.txt: LIBS, CURL_LIBS, CAIRO_LIBS,
  BITMAP_LIBS at zig-libs (the archives' static closures, flattened);
  full's libtiff and libjpeg stay conda-forge's, minimal has no cairo or
  ICU. LIBINTL (macOS full) is gettext's from the env, and R's C code
  sees gettext's libintl.h before zig-libs' include (setNlsInclude).
- build.zig:
  - applyLinkFlags links each zig-libs archive by path (zigArchive);
    -licudata takes libicudata-coll.a (collation-only data) when zig-icu
    ships it: libR uses ICU for its collator only.
  - hideZigLibs: libR exports R's API only (OJ-A): the archives'
    symbols and zig's libc++ are local (linux: a version script; macOS:
    macho-exports --drop on a copy, which the install and R's own links
    take). utils.so links -llzma and grDevices.so -lz themselves.
    The archives' code goes to `.text.zig_libs` on linux (an lld INSERT
    script), which verify-tree's CPU baseline check counts apart.
  - linkCxxRuntime: with zig-libs, libR links no libstdc++.so.6 or
    libgcc_s.so.1 (ICU's C++ ABI is zig's static libc++abi).
  - r-zig's own etc/fonts/fonts.conf for zig-fontconfig (which ships
    none), the bundled Liberation fonts relative to it.
  - R_HOME/share/zig-config: libpng-, gdal-, geos-, xml2- and
    freetype-config shims over pkg-config (B16-D69), last on R CMD's
    PATH.
  - etc/Rcmd_environ: R_ZIG_EXTRA_ENV's zig-libs .pc files after R's
    own; zig-libs' bin (tools: xz), then R_ZIG_EXTRA_ENV's, after
    R's own tools and before the rest of PATH, with R_ZIG_ENV_LIBS on
    or off (as Windows').
  - The list of zig-libs archives each binary links
    (share/licenses/zig-libs.linked) for the records below.
  - linux tcltk.so links no -lX11 (libtk's own dependency).
- rzig (zigbuild/tools/rzig/ziglibs.zig, compiler.zig, main.zig):
  - closure: a bare -l that binds a zig-libs archive gets that
    archive's .pc closure (pak's bundled curl: `-lcurl` alone); the
    owning .pc is the one with the fewest own libraries (icu-i18n.pc,
    never icu-coll.pc).
  - missingArchives: a shared link whose code uses zlib, bzip2, xz,
    zstd, libdeflate or PCRE2 that nothing on its line defines gets
    the archive (httpuv on linux relied on libR's zlib); under
    R_ZIG_ENV_LIBS, missingEnvLibs adds the environment's shared
    library instead.
  - macOS: a package image that took zig-libs archives loses their
    names from its exports (hideMachoExports, macho_exports.drop).
- zigbuild/tools/macho_exports.zig: a `--drop` mode.
- Licence records: zigbuild/toolchain/build.zig (installBase) writes a
  `linked: <archive> -> <binary> <sha256>` line per archive and binary
  in share/licenses/SOURCES with the package's record and licence
  texts; conda.zig writes and reads the lines. The conda build
  (`-Dlinked-records`, recipe/build.sh) writes the same records into
  r-zig-slim's info/licenses/licenses/zig-libs/.
- recipe/recipe.yaml: unix host and r-zig-slim's run dependencies the
  zig-* packages; linux host xorg-libx11 and xorg-xorgproto (tk.h);
  `licenses/zig-libs/**` in license_file.
- Checks: scripts/verify-tree.sh (records against the subst.txt
  closures, the CPU baseline with the archives' code apart, the C++
  runtime, r-zig's fonts.conf, Rcmd_environ's lines and cases, the
  shims), scripts/conda-consume.sh (the conda records), unit tests in
  conda.zig, ziglibs.zig and macho_exports.zig.

## Measured (rounds 7 to 13, b17-oner2 on #75, universe lock d969c757)

| check | host | result |
|---|---|---|
| toolchain-test, rzig-test (305 unit, 70 check), build, toolchain, compile-tree | omega linux-64 | V |
| verify-tree, nothing disabled (records 46 linked lines, 36 archives of 27 packages; CPU baseline: 0 in R's code, 125659 instructions of the archives' run-time dispatch apart; C++ runtime: libR needs no libstdc++) | omega linux-64 | V |
| smoke, contract, audit (libR.so 10,286,344 B, 1257 exports, none third-party) | omega linux-64 | V |
| ICU collation (sv, root, de, ja, zh pinyin), capabilities, https, cairo fonts | omega linux-64 | V |
| from source: data.table, curl, openssl, xml2 (zig-libxml2), httpuv, fs (zig-libuv, no USE_BUNDLED_LIBUV), stringi (full ICU data), png, RCurl | omega linux-64 | V |
| R_ZIG_ENV_LIBS=1: data.table, curl, Rcpp, minqa | omega linux-64 | V |
| two builds at one path | omega linux-64, omicron osx-arm64 | V 2236 / 2229 entries, none differs |
| conda build (all 7 outputs, every recipe test) and conda-consume (every group's test; r-zig-slim's info/licenses has 46 linked lines, each archive the env's package's) | omega linux-64 | V |
| the same list (but conda) | omicron osx-arm64 | V; xml2 takes its autobrew libxml2 (xz now on PATH); fs takes zig-libuv; R_ZIG_ENV_LIBS=1 curl unpacks its .tar.xz with zig-xz's xz |
| no image references pipe2 or strchrnul; minos 13.0 | omicron osx-arm64, osx-64 | V (zig-glib 1, zig-libidn2 2) |
| build, verify-tree incl. the CPU baseline (archives' functions apart) | omicron osx-64 (Rosetta) | V |
| toolchain, build, verify-tree, smoke; data.table, curl, xml2, stringi from source | delta win2025 VM | V (Windows unchanged: conda-forge DLLs) |
| fs from source with zig-libuv | delta win2025 VM | V |
| full: build, toolchain, verify-tree, smoke, contract; https; png, jpeg, tiff, bmp devices; tcltk loads | omega linux-64, omicron osx-arm64 | V |
| minimal: build, toolchain, verify-tree, smoke, contract; libcurl https | omega linux-64, omicron osx-arm64 | V |
| an httpuv-style SHLIB under R_ZIG_ENV_LIBS=1 (missingEnvLibs) | omega linux-64, omicron osx-arm64 | V (libz.so.1, libz.1.dylib) |
| R_ZIG_ENV_LIBS=1 (D9, D10): httpuv (zig-zlib's libz.a), data.table (zlib.pc found, gzip fwrite), curl; plain mode the same three | omega linux-64, omicron osx-arm64 | V |
| the baseline check with a planted AVX2 image named as a libdeflate helper | omicron osx-64 | V caught |
| (round 13, PR #76's CI sequence) toolchain job (toolchain-test, package-toolchain, verify-toolchain), then default and minimal: unpack-toolchain, rzig-test, rblas-test, build, verify-tree, smoke, contract, pkg-parity, check, recommended(-test), verify-recommended, package-recommended, hermetic, verify-package (verify-bundle's tls-bind: orders A and B OK, R's libcurl 8.18.0 (OpenSSL/3.6.0) in internet.so); minimal also wheel, wheel-test | omega linux-64 | V (minimal's wheel after OF30's fix; lock d969c757) |
| (round 13) xz on env.sh's PATH = zig-libs' bin/xz (XZ Utils 5.8.2); toolchain job as linux; default: unpack-toolchain through verify-package as linux but pkg-parity and check (tls-bind: orders A and B OK, internet.so, system libcurl 8.7.1 SecureTransport) | omicron osx-arm64 | V |

## Findings

| id | tag | finding |
|---|---|---|
| OF1 | V | Hiding all LIBS archives in libR broke utils.so (lzma_crc64 through libR's DT_NEEDED liblzma); utils.so links -llzma itself, as Makefile.win does. |
| OF2 | V | The zig-libs archives' run-time CPU dispatch (libdeflate, zstd, xz CRC, OpenSSL, pixman) sits in R's binaries; on linux it goes to `.text.zig_libs`, on macOS the check reads the archives' function names (Mach-O keeps local symbols). |
| OF3 | V | With libstdc++.so.6 on libR's link, lld bound ICU's C++ ABI to it instead of libc++abi's members; libR now links no C++ runtime. |
| OF4 | V | httpuv on linux links no -lz and relied on libR's zlib; rzig's missingArchives adds the archive. |
| OF5 | V | pak's bundled curl links a bare -lcurl; rzig adds libcurl.pc's closure. |
| OF6 | V | macOS: the hide must precede R's own links of libR (grDevices.so bound _deflate to the uncut libR). |
| OF7 | V | rzig's closure took icu-coll.pc for -licui18n (first by name): stringi linked the collation-only data and failed to load on macOS; the owner is now the .pc with the fewest own libraries. |
| OF8 | V | zig-libs' bin was on R CMD's PATH only with the switch off and only for R's env: R_ZIG_ENV_LIBS=1 curl on macOS could not unpack its .tar.xz. |
| OF9 | V | The conda build lost X11's headers and link name (conda-forge's cairo brought them): tk.h's X11/Xlib.h and tcltk.so's -lX11. |
| OF10 | V | rzig's macOS cut wrote with Permissions.fromMode, which zig 0.17.1 does not have on Windows: the Windows build of rzig failed until the call was split by OS. |
| OF11 | V | libR.so: 39.7 MB with the full ICU data and libstdc++ (round 4), 10.3 MB with libicudata-coll.a; libR.dylib 40.1 MB to 10.3 MB. |
| OF12 | V | (review R1, real) zigbuild/config/linux-arm64-slim/subst.txt kept conda-forge's link lists while the linux-aarch64 env has the zig-* packages: ICU without its data and libc++, a bare libcurl.a, no pango include paths. Converted as linux-x86_64-slim. Not built here (build.zig has no cross target; CI's arm64 leg tests it). |
| OF13 | V | (review R2, real) no full or minimal unix config was converted, while the full and minimal envs take the zig-* packages too. All eight converted from the slim ones: minimal keeps no cairo, ICU or libdeflate; full keeps conda-forge's libtiff and libjpeg (img-formats), readline, gettext and Tk. linux full also needs X11's headers for tk.h (xorg-libx11, xorg-xorgproto in the tcltk feature). |
| OF14 | V | macOS full crashed at R's first start (SIGSEGV in Rf_BindDomain): R's C code included zig-glib's proxy-libintl libintl.h from zig-libs' include, which renames gettext's API to g_libintl_*, which gettext's libintl.8.dylib does not define, so the calls were flat lookups that found nothing. R's C compiles now see the env's gettext libintl.h first (build.zig setNlsInclude), and LIBINTL never binds a zig-libs archive. |
| OF15 | V | (review R3, partly real) Under R_ZIG_ENV_LIBS=1 a package that used libR's zlib, xz, ... exports now fails to load. rzig's missingEnvLibs (the opt-out's counterpart of missingArchives) adds the environment's shared library (-l<name>, or libz.so.1 by path): an httpuv-style SHLIB links libz.so.1 (linux) and libz.1.dylib (macOS) and runs. CRAN httpuv under the switch: macOS V (its Makevars links -lz, the system's); linux F before linking: the env has no zlib.h since conda-forge's zlib left R's env. |
| OF16 | V | (review R4, real) The macOS baseline exemption read every archive's local names. Exempting only external names is not enough (libdeflate's deflate_decompress_bmi2 is static: osx-64 failed); a label is now exempt only when an archive that image links (its records' linked: lines) defines it. A planted image (a static AVX2 function named as libdeflate's adler32_x86_avx2, in a library that links no archive) fails the check; the real osx-64 tree passes. |
| OF17 | V | (review R5, not real today) zig-libs/<triple>/bin holds glib-genmarshal, glib-mkenums and xz (linux-64 and osx-arm64; default, full, minimal): no *-config script that could shadow the env's or the system's. |
| OF18 | V | (review R6, real, small) rzig's closure now reads @response files; build.zig's version script quotes names (patterns stay unquoted); Rcmd_environ's PATH handles PATH equal to R's tools and an empty PATH with no empty element; verify-tree's linux libcurl.rz.4 check is back for trees built without zig-libs (not exercised: no such tree built). |
| OF19 | V | (D8) Windows: CRAN fs builds against zig-libuv and works; its configure.win's pkg-config does not find libuv.pc (Windows' Rcmd_environ adds no zig-libs .pc directory), it falls back to -luv, which rzig's zig-libs -I/-L serve. |
| OF20 | V | macOS full: extSoftVersion()'s iconv names /usr/lib/libiconv.2.dylib, as main's full does (279b91f): the name of the image that exports `iconv` in the process (the system's, which CoreFoundation loads), not the one R calls. R calls its own libiconv in both: libR's libiconv_open is a local of the static zig-libiconv in one R (slim and full: no iconv bind in dyld_info), and main's libR binds conda-forge's libiconv.2.dylib (lazy-bind libiconv/_libiconv_open). Not a regression of full. |
| OF21 | V | (D9) Under R_ZIG_ENV_LIBS=1 zlib stays zig-zlib's: rzig (ziglibs.zigZlib, envZlib) puts a directory in its cache with zig-zlib's zlib.h and zconf.h alone on the compile line, before the environments' -I, and binds -lz to zig-zlib's libz.a; missingEnvLibs takes libz.a for zlib names. CRAN httpuv under the switch builds, loads and serves on linux-64 (libz.a added for deflateInit2_) and osx-arm64; without the switch httpuv, data.table (gzip fwrite) and curl too. |
| OF22 | V | One R changed R's libiconv: main linked conda-forge's libiconv 1.18 (shared, iconvlist() 672 names), one R links zig-libiconv 1.17 statically (347): the 325 missing are libiconv's --enable-extra-encodings ones (CP437, CP852, ATARI, BIG5-2003, the EBCDIC CCSIDs, ...). Same in slim and full, linux and macOS. libs' build option; not changed here. |
| OF23 | V | German translations (LANGUAGE=de and Sys.setLanguage("de")) work in full on linux-64 and osx-arm64 ("NaNs wurden erzeugt"), as in main's full (279b91f) on both. |
| OF24 | V | Under R_ZIG_ENV_LIBS=1 data.table still builds without zlib: its configure asks pkg-config for zlib, and the switch puts no zig-libs .pc directory on PKG_CONFIG_PATH; D9 covers the compile and link lines, not pkg-config. |
| OF26 | V | (D10) Under the switch R CMD's PKG_CONFIG_PATH starts with `rzig zlib-pc`'s directory: zig-zlib's zlib.pc alone (includedir: D9's two-header directory, Libs -lz, zig-zlib's version), from etc/Rcmd_environ, which runs that rzig command only under the switch; no other zig-libs .pc is visible. Under the switch data.table's configure says "zlib 1.3.1 is available ok" and fwrite(..., compress = "gzip") writes gzip; httpuv and curl too; plain mode unchanged (linux-64, osx-arm64). |
| OF27 | V | (D11, D12) zig-libiconv 1.18 build 0 (universe; libs' --enable-extra-encodings and conda-forge's UTF-8-MAC patch, with the encoder's double-increment fixed after a first local build wrote garbage): the lock moves only zig-libiconv, 1.17 _1 -> 1.18 _0 on all six subdirs. iconvlist() 672 again (linux-64, osx-arm64; osx-64 on the dev build); CP437, IBM037, CP852 round-trip; "café" -> UTF-8-MAC 63 61 66 65 cc 81 and back, from R and from C against libiconv.a. Windows R keeps its own Riconv.dll (win_iconv). |
| OF25 | V | Windows ships no zig-materialized CRT (no compiler_rt.lib, zigc.lib, libcompiler_rt.a, crtbegin.o/crtend.o or a zig-built mingw-w64 archive): the toolchain's zig/ group is the zig package (its lib/ sources), the only .lib copied is conda-forge's libomp.lib (zigbuild/toolchain/build.zig), and the zig-built files R_HOME/bin/toolchain ships are rzig's own one-object link stubs (cfguard.o, clear_cache.o; linux dso_fini.o, cxx_libcxx.o). zig links its CRT into each output at link time. |
| OF28 | V | (PR #76 CI, all 14 macOS jobs) package-toolchain failed with "xz: command not found": one R moved conda-forge's xz to the Windows env, macOS has no xz, and linux passed only through the runner's /usr/bin/xz. scripts/env.sh puts zig-libs' bin (zig-xz's xz) after the env's bin and before the system's; no package added and nothing new in R's link inputs (libR already links zig-xz's liblzma archive). The other xz users (verify-helpers.sh's `xz -dc`) go through env.sh too; release.yaml's `tar -xJf` runs on the runners, not in an env. |
| OF29 | V | (PR #76 CI, linux default, full and minimal, both zigs, x86_64 and arm64) verify-bundle's TLS binding check (tls-bind.R) required the tree's libcurl image (lib/libcurl.rz.4; macOS lib/libcurl.4.dylib), which one R has no more: zig-libcurl's archive is inside modules/internet.so. When the tree's records name zig-libcurl, verify-bundle.sh checks that internet.so and libR need no libcurl and passes the records' versions; tls-bind.R then requires libcurlVersion() = "8.18.0 OpenSSL/3.6.0", no loaded tree image named libcurl.*, internet.so loaded, the system probe bound to the system's libcurl, both HTTPS requests verified, in orders A and B. Trees without zig-libs and Windows keep the old check. macOS's jobs stopped before it (OF28); its tree has no lib/libcurl.4.dylib either. |
| OF30 | V | (found running PR #76's CI sequence; CI's minimal legs stopped before it) make-wheel.py's check that the tree was built looked for vendored conda libraries in lib/; one R's minimal vendors none on linux (lib/ holds only R/ and pkgconfig/), so the wheel step stopped with "no vendored libraries". A unix tree whose records (share/licenses/SOURCES) name zig-zlib passes the check; Windows keeps its zlib.dll check. Then wheel and wheel-test pass on linux-64 minimal (r_zig 3.0 MiB wheel). macOS minimal not run here. |

## Decisions

| id | question | options | chosen | who |
|---|---|---|---|---|
| OJ-A | libR's exports | a R's API only; b also the static libraries' | a | user, 2026-12-08 |
| OJ-B | a bare -l of a zig-libs archive | a rzig adds its .pc closure; b leave it | a | user, 2026-12-08 |
| OJ-C | ICU in libR | a collation-only data, no libstdc++ in libR; b full data | a | user, 2026-12-08 |
| OJ-D | fonts with zig-fontconfig | a r-zig's fonts.conf; b fontconfig's compiled-in config | a | user, 2026-12-08 |
| M1 | osx-64 CPU baseline with the archives' dispatch | a exempt the archives' functions; b relink with a renamed section; c keep failing | a | user, 2026-12-08 |
| M2 | an xz tool on macOS | a conda-forge xz-tools; b libs ships xz in zig-xz; c leave it | b | user, 2026-12-08 |
| M3 | macOS packages' exports of archive names | a leave; b rzig cuts them | b | user, 2026-12-08 |
| D1 | fs on linux | a libs ships zig-libuv; b USE_BUNDLED_LIBUV by default; c leave | a | user, 2026-12-09 |
| D2 | zig-libs' bin on R CMD's PATH under R_ZIG_ENV_LIBS | a keep it on PATH (tools only); b hide it | a | user, 2026-12-09 |
| D3 | libstdc++ for R_ZIG_ENV_LIBS=1 packages | a their own, through their rpath; b ship it in the tree | a | user, 2026-12-09 |
| D4 | the static libraries' licences in the conda packages | a this PR; b later | a | user, 2026-12-09 |
| D5 | zig-xz 2 and zig-libuv on universe | a relock and add zig-libuv; b zig-xz only | a | user, 2026-12-09 |
| D6 | where zig-libs' bin goes | a after R's own tools, as Windows; b first | a | user, 2026-12-09 |
| D7 | macOS and Windows conda builds | a full-ci; b omicron first | a | user, 2026-12-09 |
| OJ-W1 | the owner .pc when two own an -l | a fewest own libraries; b by name | a | implementer default, 2026-12-09 |
| D8 | zig-libuv on Windows | a next wave; b this PR; c leave | b | user, 2026-12-10 |
| D9 | zlib under R_ZIG_ENV_LIBS=1 | a conda-forge's zlib in R's env; b leave it to the env; c zig-zlib, as without the switch | c ("We should have a zig-zlib package that provides it") | user, 2026-12-10 |
| D10 | pkg-config's zlib under R_ZIG_ENV_LIBS=1 | a a directory with zig-zlib's zlib.pc alone first on R CMD's PKG_CONFIG_PATH; b D9's compile and link lines only | a | user, 2026-12-10 |
| D11 | iconv's encodings (OF22) | a libs builds zig-libiconv with the extra encodings, one R ships after a relock shows iconvlist() at 672; b accept 347 | a (done: zig-libiconv 1.18 _0 on universe, OF27) | user, 2026-12-10 |
| D12 | zig-libiconv 1.18's broken UTF-8-MAC encoder (local build) | a libs fixes it before publishing; b publish and track | a | user, 2026-12-11 |
| OJ-W2 | the macOS baseline exemption | a names of the archives the image links (records); b external names of all archives; c every name of all archives | a | implementer default, 2026-12-10 (b fails osx-64, c exempts a planted function) |
| OJ-W3 | libtiff and libjpeg in full | a conda-forge's (img-formats), as before; b zig-libtiff, zig-libjpeg | a | implementer default, 2026-12-10 |

## Open

- Windows: no one R yet (conda-forge's DLLs, 29 vendored).
- linux-aarch64: converted, not built here (CI's arm64 leg).
- Windows R's iconvlist() count was never measured (test-win.R checks
  > 100).
- macOS xml2 uses its own downloaded libxml2, not zig-libxml2.
- macOS minimal's wheel step after OF30's fix: not run here (CI's minimal leg).
