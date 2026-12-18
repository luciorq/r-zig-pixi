## r-zig-toolchain (r-zig-compilers, r-zig-build-tools and r-zig-extras;
## feat-no-host-paths PLAN.md, phase T; feat-standalone-toolchain B28;
## feat-extras-group): a package with C and C++ code compiles, installs
## and loads. rzig, r-zig-base's, is under CC's name, which the install
## preflight runs (gcc.exe on Windows, B26), in R_HOME/bin/toolchain
## (R.home("bin") is bin/x64 on win-64, bin on win-arm64).
windows <- .Platform$OS.type == "windows"
d <- tempfile("rzig-"); dir.create(d)
## the caller's settings (pixi run, conda run, wheel-test; rattler-build's
## test env on win-64): one reset for every recipe test, test-env.R beside
## this file, which Rscript names as --file=<file> (an R before build 14:
## -f <file>; a space shows as ~+~) (b15-recipe SF2)
source(file.path(dirname(local({a <- commandArgs(FALSE)
    f <- c(sub("^--file=", "", grep("^--file=", a, value = TRUE)), a[which(a == "-f") + 1L])[1L]
    gsub("~+~", " ", f, fixed = TRUE)})), "test-env.R"))
## a user Makevars switches the preflight off. Unset, R_MAKEVARS_USER lets
## R (install.R's makevars_user) and rzig (pkgbuild.zig) fall back to
## ~/.R/Makevars*; naming a file that does not exist means "none" to both
Sys.setenv(R_MAKEVARS_USER = file.path(d, "no-Makevars"))
## zig's cache: shared between the recipe tests when conda-package asks
## (R_ZIG_TEST_ZIG_CACHE), else this test's own; rzig's cache in d
Sys.setenv(ZIG_GLOBAL_CACHE_DIR = Sys.getenv("R_ZIG_TEST_ZIG_CACHE", file.path(d, "zig-cache")),
           XDG_CACHE_HOME = file.path(d, "cache"))
## only this env's programs (Windows: also R.home("bin") and System32);
## env_bin is <prefix>/bin, on Windows <prefix>/Library/bin. With usr_bin
## also the userland R's makefiles run besides make: on Windows the build
## tools' R_HOME/bin/toolchain/usr/bin (busybox-w32's names, before the
## env, as R puts it under R CMD and in sessions; m2's Library\usr\bin
## until build 14, b15 ND-D1 a); on unix the host's /usr/bin and /bin,
## after it (B25), since GNU make runs a recipe line with no shell syntax,
## such as config.mk's `@echo $($(VAR))`, from PATH itself
env_bin <- normalizePath(file.path(R.home(), "..", "..", "bin"))
narrow <- function(usr_bin = FALSE)
    Sys.setenv(PATH = paste(c(if (windows && usr_bin) normalizePath(file.path(R.home(), "bin", "toolchain", "usr", "bin")),
                              env_bin,
                              if (windows) c(R.home("bin"), file.path(Sys.getenv("SystemRoot"), "System32"))
                              else if (usr_bin) c("/usr/bin", "/bin")),
                            collapse = .Platform$path.sep))
## how rzig shows a path (check.zig's display(): `/` only on Windows), and
## a comparison that ignores the drive letter's case there
shown <- function(p) normalizePath(p, winslash = "/", mustWork = FALSE)
same_path <- function(a, b) if (windows) tolower(a) == tolower(b) else a == b
## a command's status and output through a file: a 127 through
## system2(stdout = TRUE) is R's own error (sys-unix.c), not a status;
## through a file R only warns that it is one
run_to <- function(cmd, args) {
    f <- tempfile(tmpdir = d); st <- suppressWarnings(system2(cmd, args, stdout = f, stderr = f))
    list(status = st, out = readLines(f, warn = FALSE))
}

tc <- file.path(R.home(), "bin", "toolchain", if (windows) "gcc.exe" else "zig-cc")
stopifnot(file.exists(tc))
## zig's local cache in d too, as scripts/env.sh puts it in build/: the
## test leaves nothing in the user's caches (%LOCALAPPDATA%\zig and
## \r-zig, ~/.cache/zig and ~/.cache/r-zig)
Sys.setenv(ZIG_LOCAL_CACHE_DIR = file.path(d, "zig-cache"))
## Every install with this env's programs (PHASE4 Cg9), and on unix the
## host's userland after them (B25): a run dependency the groups lack
## fails here, instead of being covered by the caller's tools
## (rattler-build's test env keeps its PATH: the pkg env's zig, flang and
## make; on windows-latest also C:\mingw64\bin and Git's usr\bin). The
## host's readelf and otool, which only inspect what was built, by their
## path, found first.
readelf <- Sys.which("readelf"); otool <- Sys.which("otool")
narrow(usr_bin = TRUE)
lib <- file.path(d, "lib")
p <- file.path(d, "rzigc")
dir.create(lib, recursive = TRUE)
dir.create(file.path(p, "src"), recursive = TRUE)
dir.create(file.path(p, "R"))
writeLines(c("Package: rzigc", "Version: 0.1", "Title: Test",
             "Description: Test package.", "License: MIT",
             "Author: r-zig", "Maintainer: r-zig <r-zig@example.org>"),
           file.path(p, "DESCRIPTION"))
writeLines(c("useDynLib(rzigc)", "export(one, two)"),
           file.path(p, "NAMESPACE"))
writeLines(c('one <- function() .Call("rzig_one")',
             'two <- function() .Call("rzig_two")'),
           file.path(p, "R", "f.R"))
writeLines(c("#include <Rinternals.h>",
             "SEXP rzig_one(void) { return ScalarInteger(1); }"),
           file.path(p, "src", "one.c"))
writeLines(c("#include <Rinternals.h>", "#include <string>",
             'extern "C" SEXP rzig_two(void) { std::string s("ab"); return ScalarInteger((int) s.size()); }'),
           file.path(p, "src", "two.cpp"))
## R CMD INSTALL builds a package of this shape through `rzig build`
## (feat-zig-pkg-build, patch 0013, the default R_ZIG_PKG_BUILDER=auto),
## asserted from its kept log (RZIG_TRACE=1: `rzig build: tier 1`); the
## make path, which every package that needs make still takes (rzigar
## below, with its Makevars rule), builds the same shapes once more into a
## second library with R_ZIG_PKG_BUILDER=make (make_ref below).
## (install.packages keeps no output for a local path: R CMD INSTALL run
## directly, its log in install-logs/<name>.log)
outs <- file.path(d, "install-logs")
dir.create(outs)
install_log <- function(pkg_dir, name, to, args = character()) {
    log <- file.path(outs, paste0(name, ".log"))
    r <- file.path(R.home("bin"), if (windows) "Rcmd.exe" else "R")
    st <- system2(r, c(if (!windows) "CMD", "INSTALL", args, "-l", shQuote(to), shQuote(pkg_dir)),
                  stdout = log, stderr = log)
    if (st != 0L) { cat(readLines(log, warn = FALSE), sep = "\n"); stop("R CMD INSTALL of ", name, " failed") }
    readLines(log, warn = FALSE)
}
## A package loads from library `lib` in a fresh R (b15-recipe CT2): `code`
## runs there with `lib` first in .libPaths(), and `pkg`'s namespace must
## come from `lib`. In this session loadNamespace() would return the copy
## already loaded from another library, whatever its lib.loc (namespace.R).
loads_in <- function(lib, pkg, code) {
    f <- tempfile(tmpdir = d, fileext = ".R")
    writeLines(c(sprintf(".libPaths(c(%s, .libPaths()))", deparse(lib)), code,
                 sprintf("stopifnot(identical(normalizePath(getNamespaceInfo(%s, \"path\")), normalizePath(file.path(%s, %s))))",
                         deparse(pkg), deparse(lib), deparse(pkg)),
                 sprintf("cat(%s, \"loaded from\", %s, \"\\n\")", deparse(pkg), deparse(lib))), f)
    r <- run_to(file.path(R.home("bin"), if (windows) "Rscript.exe" else "Rscript"), shQuote(f))
    cat(r$out, sep = "\n")
    if (r$status != 0L) stop(pkg, " does not load from ", lib)
}
Sys.setenv(RZIG_TRACE = "1")
log <- install_log(p, "rzigc", lib)
Sys.unsetenv("RZIG_TRACE")
stopifnot(any(grepl("rzig build: tier 1", log, fixed = TRUE)))
library(rzigc, lib.loc = lib)
stopifnot(one() == 1L, two() == 2L)
## linux: C++ is gcc's libstdc++ (feat-linux-libstdcxx): the package
## needs no libc++, leaves no std::__1 symbol undefined, and needs
## libstdc++.so.6 when it calls into the runtime (an undefined std:: or
## C++ ABI symbol: zig links with --as-needed, so two.cpp's inlined
## std::string may need none; verify-helpers.sh's stdcxx_wrong)
if (!windows && Sys.info()[["sysname"]] != "Darwin" && nzchar(readelf)) {
    so <- file.path(lib, "rzigc", "libs", "rzigc.so")
    dyn <- system2(readelf, c("-d", shQuote(so)), stdout = TRUE)
    und <- grep(" UND ", system2(readelf, c("-W", "--dyn-syms", shQuote(so)), stdout = TRUE), value = TRUE)
    ## glibc's symbols are not the C++ runtime: anything versioned
    ## GLIBC_, and __cxa_finalize, __cxa_atexit, __cxa_thread_atexit_impl
    ## (every shared object may name them; dso_fini.o, unversioned)
    und <- grep("@GLIBC_| __cxa_(finalize|atexit|thread_atexit_impl)(@|$)", und, value = TRUE, invert = TRUE)
    uses <- any(grepl(" (_ZN?K?St|_ZTVN10__cxxabiv|__cxa_|__gxx_personality|_Zn[wa]|_Zd[la])|@(GLIBCXX|CXXABI)_", und))
    stopifnot(!any(grepl("libc\\+\\+", dyn)), !any(grepl("St3__1", und)),
              !uses || any(grepl("NEEDED.*\\[libstdc\\+\\+\\.so\\.6\\]", dyn)))
}
cat("toolchain: C and C++ package compiled (rzig build: tier 1) and loaded: OK\n")
lib_make <- file.path(d, "lib-make")
dir.create(lib_make)
## The make path, asserted from its log [tests-T2]: traced, so that a run
## of rzig build would show (its `rzig build: tier 1` needs RZIG_TRACE), and
## with a compile make echoed (Makeconf's compiler by its path in
## R_HOME/bin/toolchain; rzig's own trace lines start with `zig-cc: `).
made_by_make <- function(log)
    any(grepl("^[^ ]*/bin/toolchain/(zig-cc|zig-cxx|zig-fc|gcc|g\\+\\+)", sub("\r$", "", log)))
make_ref <- function(pkg_dir, name) {
    Sys.setenv(R_ZIG_PKG_BUILDER = "make", RZIG_TRACE = "1")
    on.exit(Sys.unsetenv(c("R_ZIG_PKG_BUILDER", "RZIG_TRACE")))
    log <- install_log(pkg_dir, name, lib_make)
    if (any(grepl("rzig build:", log, fixed = TRUE)) || !made_by_make(log)) {
        cat(log, sep = "\n")
        stop(name, ": R_ZIG_PKG_BUILDER=make did not build it through make")
    }
    name
}
make_ref(p, "rzigc")
loads_in(lib_make, "rzigc", "stopifnot(rzigc::one() == 1L, rzigc::two() == 2L)")
cat("toolchain: the same package through make (R_ZIG_PKG_BUILDER=make), loaded in a fresh R: OK\n")

## R CMD INSTALL --build (b15-recipe CT1): the binary package R makes
## (install.R: on linux <pkg>_<version>_R_<R_PLATFORM>.tar.gz, on macOS
## <pkg>_<version>.tgz, both by R's internal tar; on Windows
## <pkg>_<version>.zip, by the `zip` on R CMD's PATH, which Rcmd_environ
## makes the build tools' usr/bin/zip.exe), in the working directory,
## holds the package's shared library (--preclean: built afresh, not
## make_ref's objects left in src/); it installs as a binary package into
## a fresh library and loads there in a fresh R.
bin_dir <- file.path(d, "binary"); lib_build <- file.path(d, "lib-build"); lib_bin <- file.path(d, "lib-binary")
for (x in c(bin_dir, lib_build, lib_bin)) dir.create(x)
owd <- setwd(bin_dir)
invisible(install_log(p, "rzigc-build", lib_build, c("--build", "--preclean")))
setwd(owd)
arch <- list.files(bin_dir)
want <- if (windows) "^rzigc_0[.]1[.]zip$" else if (Sys.info()[["sysname"]] == "Darwin") "^rzigc_0[.]1[.]tgz$" else "^rzigc_0[.]1_R_.*[.]tar[.]gz$"
if (length(arch) != 1L || !grepl(want, arch)) stop("R CMD INSTALL --build made ", paste(arch, collapse = ", "), ", not ", want)
a <- file.path(bin_dir, arch)
listed <- if (windows) utils::unzip(a, list = TRUE)$Name else utils::untar(a, list = TRUE, tar = "internal")
so <- paste0("rzigc/libs", if (nzchar(.Platform$r_arch)) paste0("/", .Platform$r_arch), if (windows) "/rzigc.dll" else "/rzigc.so")
stopifnot(c("rzigc/DESCRIPTION", so) %in% listed)
log <- install_log(a, "rzigc-binary", lib_bin)
stopifnot(any(grepl("successfully unpacked and (MD5|SHA256) sums checked", log)),
          windows || any(grepl("installing *binary* package", log, fixed = TRUE)),
          identical(strsplit(packageDescription("rzigc", lib.loc = lib_bin)$Built, "; ", fixed = TRUE)[[1]][2],
                    R.version$platform))
loads_in(lib_bin, "rzigc", "stopifnot(rzigc::one() == 1L, rzigc::two() == 2L)")
if (windows) {
    ## the zip R CMD runs: the build tools' own (b14-l4 U4), first on its PATH
    zs <- file.path(d, "zip.R")
    writeLines('cat("zip: ", Sys.which("zip"), "\\n", sep = "")', zs)
    r <- run_to(file.path(R.home("bin"), "Rcmd.exe"), c("Rscript.exe", "--vanilla", shQuote(zs)))
    cat(r$out, sep = "\n")
    w <- sub("^zip: ", "", grep("^zip: ", r$out, value = TRUE))
    stopifnot(r$status == 0L, length(w) == 1L,
              same_path(shown(w), shown(file.path(R.home(), "bin", "toolchain", "usr", "bin", "zip.exe"))))
}
cat("toolchain: R CMD INSTALL --build made", arch, "; installed from it as a binary package, it loads: OK\n")

## Makeconf in the conda env (feat-no-host-paths F1.5, F3b): FLIBS as the
## bare runtime rzig resolves, and no flags of the environment: CPPFLAGS
## and LDFLAGS are empty, the compilers add them.
.libPaths(c(lib, .libPaths()))
cfg <- function(v) trimws(paste(tools::Rcmd(c("config", "--no-user-files", v), stdout = TRUE), collapse = " "))
stopifnot(grepl("-lflang_rt.runtime", cfg("FLIBS"), fixed = TRUE),
          identical(cfg("CPPFLAGS"), ""), identical(cfg("LDFLAGS"), ""))
cat("toolchain: Makeconf has no environment flags, FLIBS = -lflang_rt.runtime: OK\n")

## What the compilers (rzig) add: the include/ and lib/ of the env R is
## installed in (on Windows <prefix>/Library, headers by -idirafter), and
## on unix an rpath into its lib/, a conda env; nothing from a CONDA_PREFIX
## naming another env. A decoy env with a poisoned zlib.h stands in for
## one, here and in the zlib package's build below.
envdir <- normalizePath(file.path(R.home(), "..", ".."), winslash = "/")
decoy <- file.path(d, "decoy")
for (s in c("conda-meta", "include", "lib", "Library/include", "Library/lib"))
    dir.create(file.path(decoy, s), recursive = TRUE)
for (h in file.path(decoy, c("include", "Library/include"), "zlib.h"))
    writeLines("#error decoy CONDA_PREFIX", h)
with_env <- function(vars, expr) {
    old <- Sys.getenv(names(vars), unset = NA, names = TRUE)
    on.exit(for (v in names(old)) if (is.na(old[[v]])) Sys.unsetenv(v) else do.call(Sys.setenv, as.list(old[v])))
    do.call(Sys.setenv, as.list(vars))
    expr
}
argv <- with_env(c(RZIG_PRINT_ARGV = "1", CONDA_PREFIX = decoy),
                 system2(tc, c("-shared", "-o", "x.so", "x.o", "-lz"), stdout = TRUE))
cat(argv, sep = "\n")
has <- function(x) if (windows) tolower(x) %in% tolower(argv) else x %in% argv
stopifnot(has(paste0("-L", envdir, "/lib")),
          !any(grepl("decoy", argv, fixed = TRUE)))
if (windows) {
    stopifnot(!any(grepl("rpath", argv, fixed = TRUE)))
    if (dir.exists(file.path(envdir, "include")))
        stopifnot(has("-idirafter"), has(paste0(envdir, "/include")))
} else {
    stopifnot(has(paste0("-Wl,-rpath,", envdir, "/lib")), has(paste0("-I", envdir, "/include")))
}
cat("toolchain: the compilers add this env's -I/-L", if (!windows) "and rpath", "and ignore CONDA_PREFIX: OK\n")

## A package that links an env library with no flags of its own: zlib's
## header and library come from the env the compilers are installed in,
## built with the decoy as CONDA_PREFIX (its zlib.h is an #error).
mkpkg <- function(name, src, makevars = NULL) {
    q <- file.path(d, name)
    dir.create(file.path(q, "src"), recursive = TRUE)
    dir.create(file.path(q, "R"))
    writeLines(c(paste("Package:", name), "Version: 0.1", "Title: Test",
                 "Description: Test package.", "License: MIT", "Author: r-zig",
                 "Maintainer: r-zig <r-zig@example.org>"), file.path(q, "DESCRIPTION"))
    writeLines(c(paste0("useDynLib(", name, ")"), "export(f)"), file.path(q, "NAMESPACE"))
    writeLines(src$R, file.path(q, "R", "f.R"))
    writeLines(src$code, file.path(q, "src", src$file))
    if (!is.null(makevars)) writeLines(makevars, file.path(q, "src", "Makevars"))
    q
}
pz <- mkpkg("rzigz", list(file = "z.c",
    code = c("#include <zlib.h>", "#include <Rinternals.h>",
             "SEXP rzig_zv(void) { return mkString(zlibVersion()); }"),
    R = 'f <- function() .Call("rzig_zv")'), "PKG_LIBS = -lz")
with_env(c(CONDA_PREFIX = decoy), install.packages(pz, repos = NULL, type = "source", lib = lib))
stopifnot(nzchar(rzigz::f()))
cat("toolchain: package linking the env's zlib: OK (zlib", rzigz::f(), ")\n")
with_env(c(CONDA_PREFIX = decoy), make_ref(pz, "rzigz"))
loads_in(lib_make, "rzigz", "stopifnot(nzchar(rzigz::f()))")
cat("toolchain: the zlib package through make too: OK\n")

if (!windows) {
    ## Its rpath: exactly this env's lib dir (RUNPATH, LC_RPATH), so the
    ## env's libz loads in any process, an embedding one too (glibc applies
    ## only the executable's own DT_RPATH to a dlopened library's
    ## dependencies).
    so <- file.path(lib, "rzigz", "libs", "rzigz.so")
    if (Sys.info()[["sysname"]] == "Darwin") {
        ol <- system2(otool, c("-l", shQuote(so)), stdout = TRUE)
        rp <- sub("^ *path (.*) \\(offset [0-9]+\\)$", "\\1", ol[grep("cmd LC_RPATH", ol) + 2L])
    } else if (nzchar(readelf)) {
        dyn <- system2(readelf, c("-d", shQuote(so)), stdout = TRUE)
        stopifnot(!any(grepl("(RPATH)", dyn, fixed = TRUE)))
        rp <- unlist(strsplit(sub(".*\\[(.*)\\].*", "\\1", grep("(RUNPATH)", dyn, fixed = TRUE, value = TRUE)), ":"))
    } else {
        ## no readelf here: the rpath string, NUL-terminated, in the file
        bytes <- readBin(so, "raw", file.size(so))
        rp <- if (length(grepRaw(c(charToRaw(paste0(envdir, "/lib")), as.raw(0)), bytes, fixed = TRUE)))
            paste0(envdir, "/lib") else character()
        cat("toolchain: no readelf; the rpath checked as a string in the file\n")
    }
    cat("toolchain: rzigz.so rpath:", rp, "\n")
    stopifnot(identical(rp, paste0(envdir, "/lib")))
    cat("toolchain: rzigz.so's rpath is this env's lib: OK\n")

}

## A package that builds a static library with $(AR) and $(RANLIB) and
## links it into its shared library, as packages with a bundled C library
## do. Both are rzig (zig ar, zig ranlib) on every OS; on Windows since
## feat-standalone-toolchain phase 3 (B43: zig-ar.exe and zig-ranlib.exe,
## where MinGW's ar and ranlib were), and whether zig ar's archives link
## there is B43's risk. The library's source is in a subdirectory, outside
## the package's OBJECTS, so its symbol comes from the archive alone.
for (v in c("AR", "RANLIB")) {
    tool <- cfg(v)
    stopifnot(basename(dirname(tool)) == "toolchain",
              basename(tool) == paste0("zig-", tolower(v), if (windows) ".exe"))
}
pa <- mkpkg("rzigar", list(file = "f.c",
    code = c("#include <Rinternals.h>", "int rzig_foo(void);",
             "SEXP rzig_ar(void) { return ScalarInteger(rzig_foo()); }"),
    R = 'f <- function() .Call("rzig_ar")'),
    c("PKG_LIBS = foo/libfoo.a",
      "$(SHLIB): foo/libfoo.a",
      "foo/libfoo.a: foo/foo.o",
      "\t$(AR) cr $@ foo/foo.o",
      "\t$(RANLIB) $@"))
dir.create(file.path(pa, "src", "foo"))
writeLines("int rzig_foo(void) { return 42; }", file.path(pa, "src", "foo", "foo.c"))
## a Makevars rule: rzig build hands it to make, and says why (a line it
## prints with or without RZIG_TRACE) [tests-T2]
log <- install_log(pa, "rzigar", lib)
stopifnot(any(grepl("rzig build: rzigar needs make: ", log, fixed = TRUE)), made_by_make(log))
stopifnot(rzigar::f() == 42L)
cat("toolchain: AR and RANLIB are rzig; a static library built with them (make: a Makevars rule) links and loads: OK\n")

if (windows) {
    ## The binutils Makeconf.win names (NM, DLLTOOL, RESCOMP, OBJDUMP,
    ## STRIP_*) are rzig's names beside gcc.exe in R_HOME/bin/toolchain
    ## (binutils.zig; feat-win-zig-binutils).
    nm <- cfg("NM")
    stopifnot(basename(nm) == "nm.exe", basename(dirname(nm)) == "toolchain", file.exists(nm))
    out <- system2(nm, "--version", stdout = TRUE)
    stopifnot(grepl("GNU-compatible nm (rzig", out[1L], fixed = TRUE))
    cat("toolchain: NM is", nm, ": OK\n")
    ## R CMD check's DLL check reads OBJDUMP as sotools.R's
    ## read_symbols_from_dll does: R CMD config's value, kept only when it
    ## plus ".exe" is a file (Makeconf.win names objdump without .exe).
    od <- cfg("OBJDUMP")
    stopifnot(basename(od) == "objdump", basename(dirname(od)) == "toolchain",
              file.exists(paste0(od, ".exe")),
              length(tools:::read_symbols_from_dll(file.path(R.home("bin"), "R.dll"))) > 0L)
    used <- get0("DLL_nm", envir = tools:::read_symbols_from_dll_state, inherits = FALSE)
    stopifnot(!is.null(used), normalizePath(paste0(trimws(used), ".exe")) == normalizePath(paste0(od, ".exe")))
    ## CMake looks for ar and ranlib beside the C compiler before PATH
    ## (CMakeFindBinUtils): rzig's ar.exe and ranlib.exe beside gcc.exe.
    stopifnot(file.exists(file.path(dirname(cfg("CC")), c("ar.exe", "ranlib.exe"))))
    cat("toolchain: R CMD check reads R.dll's imports with OBJDUMP,", od, "; ar.exe and ranlib.exe beside CC: OK\n")
}

## Fortran. Internal formatted I/O needs the runtime (_FortranAio*): a
## dropped -lflang_rt.runtime fails the package's load.
fw <- list(file = "s.f",
    code = c("      subroutine fw(n, r)", "      integer n, r",
             "      character(len=12) buf", "      write(buf,'(i0)') n",
             "      read(buf,'(i12)') r", "      end"),
    R = 'f <- function(n) .Fortran("fw", as.integer(n), r = 0L)$r')
if (!windows) {
    ## through FLIBS (-lflang_rt.runtime, resolved by rzig to the static
    ## archive of the env's flang)
    pf <- mkpkg("rzigf", fw)
    install.packages(pf, repos = NULL, type = "source", lib = lib)
    stopifnot(rzigf::f(42L) == 42L)
    make_ref(pf, "rzigf")
    loads_in(lib_make, "rzigf", "stopifnot(rzigf::f(42L) == 42L)")
    cat("toolchain: Fortran package through FLIBS (rzig build, and make): OK\n")
}
## FC is the toolchain's zig-fc (feat-no-host-paths F3c; zig-fc.exe on
## Windows, named without .exe), which runs the env's flang. Under
## USE_FC_TO_LINK, R links with SHLIB_FCLD = $(FC) and leaves $(FLIBS)
## off: zig-fc links the objects through zig, as zig-cc (gcc.exe) links,
## with the static runtime of that flang (flang's own driver: "cannot find
## -lflang_rt.runtime").
fc <- strsplit(cfg("FC"), " +")[[1]][1]
stopifnot(basename(dirname(fc)) == "toolchain", sub("[.]exe$", "", basename(fc)) == "zig-fc")
pfl <- mkpkg("rzigfl", fw, "USE_FC_TO_LINK =")
install.packages(pfl, repos = NULL, type = "source", lib = lib)
stopifnot(rzigfl::f(42L) == 42L)
make_ref(pfl, "rzigfl")
loads_in(lib_make, "rzigfl", "stopifnot(rzigfl::f(42L) == 42L)")
if (!windows && Sys.info()[["sysname"]] != "Darwin" && nzchar(readelf)) {
    for (l in c(lib, lib_make)) {
        dyn <- system2(readelf, c("-d", shQuote(file.path(l, "rzigfl", "libs", "rzigfl.so"))), stdout = TRUE)
        stopifnot(!any(grepl("flang_rt", dyn, fixed = TRUE)))
    }
}
cat("toolchain: FC is", fc, "and a USE_FC_TO_LINK Fortran package links and loads (rzig build, and make): OK\n")
