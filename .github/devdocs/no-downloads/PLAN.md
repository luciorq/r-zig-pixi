# No prebuilt downloads in R

The user, 2026-12-19: "Do not download pre build, we want to get rid of
that behavior in R"; "If a binary does not exist it should be provided
by zig-* libraries".

## What downloads (inventory, 2026-12-19)

From the build files of the 145 CRAN packages a full stress run installs
(their configure, tools/*.R and src/Makevars* grepped for downloads):

| package | OS | how |
|---|---|---|
| curl, gert, magick, V8 | Windows | Makevars.ucrt's order-only `$(RWINLIB)` target runs tools/winlibs.R, which downloads an r-windows bundle; no pkg-config path |
| gifski | Windows | with FORCE_STATIC_GIFSKI (no gnu Rust host there), winlibs.R's bundle |
| V8 | linux, macOS | configure downloads jeroen/build-v8-static (curl::curl_download) or autobrew (shell curl) |
| arrow | linux, macOS | libarrow binary unless LIBARROW_BINARY=false |

13 Windows packages already take zig-* through a pkg-config branch of
their Makevars.ucrt (hdf5r, lwgeom, ncdf4, openssl, protolite, ragg,
RPostgres, RProtoBuf, s2, sf, systemfonts, textshaping, xml2); units and
nloptr link by name on R >= 4.2. Linux and macOS packages download only
when pkg-config finds nothing, and they find zig-* now.

## Design (approved 2026-12-19)

One table, `zigbuild/tools/downloads.zig`, the only place that names
packages. build.zig writes three files from it:

- Windows `etc$(R_ARCH)/Makevars.site`: per package (`ifeq
  ($(R_PACKAGE_NAME),<pkg>)`), the package's own `$(RWINLIB):` target
  gets `@mkdir -p $@` as its recipe (make takes the later recipe;
  install.R reads Makevars.ucrt, Makeconf, Makevars.site, winshlib.mk),
  so winlibs.R never runs and the package's `cleanup` (`rm -Rf
  $(RWINLIB)`) removes an empty directory; `PKG_CPPFLAGS +=` pkg-config
  cflags, `PKG_LIBS =` pkg-config --static libs plus the package's
  Windows system libraries; `$(error ...)` names the zig-* package when
  pkg-config has not got the module. RWINLIB itself is not assigned:
  the package's prerequisite lines were expanded when its Makevars was
  read. `$(shell)` makes rzig's tier 1 decline these packages; R's make
  path builds them.
- `etc/r-zig-packages.tsv`: package, variable, value; install.R (patch
  0029) sets them for that package's install only, a variable already
  set wins. arrow LIBARROW_BINARY/LIBARROW_BUILD=false (unix); V8
  INCLUDE_DIR/LIB_DIR=`@zig_libs@` (unix), which its configure takes
  before it downloads.
- `etc/r-zig-downloads.txt`: URL prefixes; download.file() refuses them
  while R CMD INSTALL runs (patch 0029; R_PACKAGE_NAME set), with an
  error; R_ZIG_ALLOW_DOWNLOADS lets one through. It cannot see shell
  curl: those packages get table variables. The curl R package's
  download functions refuse the same URLs (patch 0032, ND-D11).

## Decisions

| ID | decision | options | why | who, date |
|---|---|---|---|---|
| ND-D1 | a zig-* library that is not installed | (a) stop with one line naming it, on-demand fetch in the next PR (feat-just-works Move 1); (b) fetch now; (c) add to the Windows base | (a) | user, 2026-12-19 |
| ND-D2 | upstream issues to the packages' maintainer | (a) yes; (b) no, r-zig's table only | (b) | user, 2026-12-19 |
| ND-D3 | where the Windows override lives | (a) Makevars.site per package, redefining the bundle target; (b) assign RWINLIB (does not work: prerequisites expand early, and cleanup would delete zig-libs) | (a) | session, 2026-12-19 |
| ND-D4 | how per-package variables are set | (a) install.R patch from a table file, one package at a time; (b) etc/Rcmd_environ (global: INCLUDE_DIR/LIB_DIR are read by other packages) | (a) | session, 2026-12-19 |
| ND-D5 | zip's prebuilt tools/zip.exe (rwinlib, tools/getzipexe.R), which the refusal stopped (gert and many others depend on zip) | (a) Makevars.site gives that target the build tools' own zig-built zip; (b) let zip download | (a) | session, 2026-12-19 |
| ND-D6 | magick's Windows smoke required rsvg (the bundle's librsvg); zig-imagemagick has none by design (libs: --without-rsvg, librsvg is Rust) | (a) check the SVG's size only (ImageMagick's MSVG coder reads it); (b) ask libs for zig-librsvg first | (a); libs agrees | session, 2026-12-19 |
| ND-D8 | Windows packages that always download and whose library zig-* has (the just-works lane's inventory of every compiled CRAN package, 2026-12-19): ssh, redux, tfevents | (a) table rows; redux and tfevents use a phony `winlibs` target with fixed paths, so the row gets a target, extra recipe lines (tfevents' protoc), make lines (tfevents: `.NOTPARALLEL:`, since its objects come from sources winlibs generates and `all: clean winlibs` works only in order) and extra flags (redux's include/hiredis); (b) leave them refused. RDieHarder is not such a package: on R >= 4.2 its configure.win runs ./configure, which needs gsl-config (Rtools has one; zig-gsl's is linux and macOS only, asked of libs) | (a): the refusal would otherwise break packages that install with Rtools (CRAN compatibility first) | session, 2026-12-19 (user away: decide on evidence) |
| ND-D9 | URL prefixes the inventory found beyond the first four | autobrew's bundler releases, TileDB's and Bloomberg's prebuilt libraries, RcppCWB's static glib, and the linux scripts of gert, magick and curl join r-zig-downloads.txt | | session, 2026-12-19 |
| ND-D10 | macOS packages that fetch an autobrew bundle with the shell's curl (about 37), and curl::curl_download | not seen by the download.file refusal; a refusing curl/wget on R CMD's PATH would cover them all; after build 19 | build 20: rzig as `curl` in R_HOME/bin/toolchain/rcmd on linux and macOS (kit.tsv; rzig/curl_applet.zig): during an install it refuses a URL of etc/r-zig-downloads.txt with download.file()'s message, exit status 1, R_ZIG_ALLOW_DOWNLOADS lets it through; every other call runs the next curl on PATH outside any bin/toolchain/rcmd (no rzig-to-rzig loop), none: 127. No wget: no inventoried package fetches a prebuilt library with wget, and a wget there would change `command -v wget` on a host without one (sd2R picks its downloader that way). Windows: none (no rcmd/; its bundles come through winlibs.R, download.file()). curl::curl_download stays unseen | session, 2026-12-19; build 20, 2026-12-24 |
| ND-D11 | the curl R package's downloads, which download.file()'s refusal does not see (gert's linux configure: `R -s -e 'curl::curl_download("https://r-lib.github.io/gert/get-libgit2-linux.sh", ...)'`, then sources the script, which fetches a static libgit2; on linux x86_64 when libgit2.pc is missing or too old, and always on Ubuntu 22.04) | (a) R's system profile (Common.R, patch 0032) hooks curl's onLoad while R CMD INSTALL runs and puts utils' 0029 check first in curl_download, curl_fetch_memory/disk/stream/multi, multi_download and curl(); (b) the same hook from utils' .onLoad (utils need not be loaded: R_DEFAULT_PACKAGES=NULL; curl does not import it); (c) rzig as `curl` on PATH only (does not see libcurl in the R process) | (a): every R start reads the system profile, --vanilla too, on every OS; one list reader and one message (0029's); a refused fetch makes gert take zig-libgit2 by pkg-config, or stop with its own message | session, 2026-12-24 (build 21) |
| ND-D7 | `$(shell)` in Makevars.site | only in recursive PKG_* assignments and recipes: rzig's `R CMD config`, which install.R runs on Windows for every package, reads the site file without make and refuses an expanded `$(shell)` (run nd1: curl's install stopped) | | session, 2026-12-19 |

## Open

- V8 and gifski: no zig-* library; fail-sysdep on Windows (and V8
  everywhere) until libs-zig-pixi ships them (sizing asked 2026-12-19).
## Checks

- omega linux-64: build with patch 0029, verify-tree, toolchain,
  rzig-test (downloads.zig 3/3); the refusal (during an install; not
  outside one; R_ZIG_ALLOW_DOWNLOADS lets it through); stress --strict
  g0 curl gert magick V8 gifski arrow: 10 targets, 0 unexpected (V8
  fail-sysdep through INCLUDE_DIR, no download; arrow with the table's
  variables).
- delta win2025 (run nd3): curl, gert and magick ok on zig-libcurl,
  zig-libgit2 and zig-imagemagick, no winlibs.R run for them; zip took
  the build tools' zip; V8 and gifski fail-sysdep with the refusal.
  Runs nd1 and nd2 found ND-D7, ND-D5 and ND-D6.
- omega linux-64, build 21 (patch 0032, curl 8.3.0 from CRAN): fetch
  applied the 28 patches; build, verify-tree, rzig-test (72 passed);
  a configure's `R -s -e 'curl::curl_download(<gert's script>)'` under
  R CMD INSTALL: the refusal, rc 1, no file; a 127.0.0.1 URL: 20 bytes;
  with R_ZIG_ALLOW_DOWNLOADS=1: 1390 bytes; outside R CMD INSTALL no
  hook and nothing wrapped; --vanilla, R_DEFAULT_PACKAGES=NULL and
  `R -s -e` refuse too. gert 2.5.0 in the default env (no zig-libgit2):
  the refusal line, then its ANTICONF message, no static libgit2; the
  stress row gert (zig-libgit2): ok, smoke 1.9.2.
