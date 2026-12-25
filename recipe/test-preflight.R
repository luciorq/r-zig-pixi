## r-zig-base alone (the r-zig wheel alone too, wheel-test.sh): rzig is
## in the base (feat-standalone-toolchain B19, phase 4). An R-only package installs; one with
## compiled code stops in the preflight (patch 0009) with rzig's text,
## which names r-zig-compilers, and installs nothing; R CMD SHLIB stops
## with that text too, and of a Makevars rule with both groups' texts
## (feat-shlib-rzig-build); one with a configure
## script gets both groups' texts in that stop; a zig that is not R's
## stops as a package that cannot be built.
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
## tools' R_HOME/bin/toolchain/usr/bin, before the env (m2's
## Library\usr\bin until build 14, b15 ND-D1 a); on unix the host's
## /usr/bin and /bin, after it (B25), since GNU make runs a recipe line
## with no shell syntax, such as config.mk's `@echo $($(VAR))`, from PATH
## itself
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

narrow()
## the base's boundary, as test-compilers.R's: a run dependency that
## brought make would show here (Sys.which scans PATH in R, patch 0002).
## On Windows the build tools' make and sh install into
## R_HOME/bin/toolchain/usr/bin (m2's into Library\usr\bin until build
## 14), which narrow() leaves off PATH, so those directories are looked at
## themselves
tool_dirs <- c(file.path(R.home(), "bin", "toolchain", "usr", "bin"), file.path(env_bin, "..", "usr", "bin"))
mk <- c(Sys.which("make"),
        if (windows) Filter(file.exists, outer(tool_dirs, c("make.exe", "sh.exe"), file.path)))
mk <- mk[nzchar(mk)]
if (length(mk)) stop("build tools in an env without r-zig-build-tools: ", paste(mk, collapse = ", "))
tc <- file.path(R.home(), "bin", "toolchain")
stopifnot(file.exists(file.path(tc, if (windows) c("gcc.exe", "rzig.exe") else c("zig-cc", "rzig"))),
          file.exists(file.path(R.home(), "share", "zig", "rpkg", "build_t2.zig")),
          !dir.exists(file.path(tc, "binutils")), !dir.exists(file.path(tc, "usr")))
## rzig's link object beside it (feat-r-home-link-objects): linux's
## dso_fini.o, x86_64 Windows' cfguard.o (cfguard.zig), aarch64
## Windows' clear_cache.o (clear_cache.zig), none on macOS
linux <- Sys.info()[["sysname"]] == "Linux"
lo <- if (windows) { if (R.version$arch == "x86_64") "cfguard.o" else "clear_cache.o" } else if (linux) "dso_fini.o"
stopifnot(is.null(lo) || file.exists(file.path(tc, lo)))
## linux: libstdc++'s two shims beside rzig, the base's (rzig's
## libstdcxx.zig; verify-helpers.sh's base_extra_files), and not the
## compilers group's headers (libstdcxx/)
if (linux)
    stopifnot(file.exists(file.path(tc, "libstdcxx-shim", c("bits/c++config.h", "sys/single_threaded.h"))),
              !dir.exists(file.path(tc, "libstdcxx")))
cat("base: rzig, ", if (is.null(lo)) "no link object on this platform" else paste("its link object", lo),
    ", rpkg, no group's directory: OK\n", sep = "")

lib <- file.path(d, "lib")
dir.create(lib)
mkpkg <- function(name, src = FALSE) {
    p <- file.path(d, name)
    dir.create(file.path(p, "R"), recursive = TRUE)
    writeLines(c(paste("Package:", name), "Version: 0.1", "Title: Test",
                 "Description: Test package.", "License: MIT",
                 "Author: r-zig", "Maintainer: r-zig <r-zig@example.org>"),
               file.path(p, "DESCRIPTION"))
    writeLines("export(hi)", file.path(p, "NAMESPACE"))
    writeLines('hi <- function() "hi"', file.path(p, "R", "hi.R"))
    if (src) {
        dir.create(file.path(p, "src"))
        writeLines("int rzig_one(void) { return 1; }", file.path(p, "src", "one.c"))
    }
    p
}
install.packages(mkpkg("rzigronly"), repos = NULL, type = "source", lib = lib)
stopifnot(requireNamespace("rzigronly", lib.loc = lib))
cat("base: an R-only package installs: OK\n")

## R CMD INSTALL, its output kept (Rcmd.exe on Windows, as
## test-toolchain.R)
inst <- function(pkg) run_to(file.path(R.home("bin"), if (windows) "Rcmd.exe" else "R"),
                             c(if (!windows) "CMD", "INSTALL", "-l", shQuote(lib), shQuote(pkg)))
r <- inst(mkpkg("rzigsrc", src = TRUE)); cat(r$out, sep = "\n")
pip <- if (linux) "  pip:         pip install r-zig-compilers (zig and libstdc++'s headers: PyPI has no Fortran compiler); r-zig-toolchain installs every group" else "  pip:         pip install r-zig-compilers (zig only: PyPI has no Fortran compiler); r-zig-toolchain installs every group"
stopifnot(r$status != 0L,
          ## no zig is reachable: ZIG_BIN unset, no TC/zig, none in the
          ## env's bin or on this PATH, no python3 with ziglang (PHASE4
          ## Cc8); rzig says `zig-cc:` on Windows too (main.zig: gcc is .cc)
          any(startsWith(r$out, "zig-cc: no zig (")),
          any(startsWith(r$out, "Compiling needs the r-zig compilers for R ")),
          any(startsWith(r$out, "  conda, pixi: pixi add r-zig-compilers (or conda install r-zig-compilers); r-zig-toolchain installs every group")),
          any(startsWith(r$out, pip)),
          any(grepl("which is incomplete (see above)", r$out, fixed = TRUE)),
          !dir.exists(file.path(lib, "rzigsrc")))
cat("base: a compiled package stops in the preflight, naming r-zig-compilers: OK\n")

## R CMD SHLIB (feat-shlib-rzig-build Cg5, Cg13): R asks rzig build first
## (patch 0013's one hook), which stops with the compilers' text, the
## text pkgbuild's check_build_tools(debug = TRUE) shows for its probe,
## and builds nothing; with a Makevars rule as well, both groups' texts,
## the compilers' first, then rzig's reason and the build tools'
ext <- .Platform$dynlib.ext
shlib <- function(dir, args) {
    owd <- setwd(dir); on.exit(setwd(owd))
    run_to(file.path(R.home("bin"), if (windows) "Rcmd.exe" else "R"), c(if (!windows) "CMD", "SHLIB", args))
}
p <- file.path(d, "shlib-probe"); dir.create(p)
writeLines("void foo(int *bar) { *bar = 1; }", file.path(p, "foo.c"))
r <- shlib(p, "foo.c"); cat(r$out, sep = "\n")
stopifnot(r$status != 0L,
          any(startsWith(r$out, "rzig build: no zig (")),
          any(startsWith(r$out, "Compiling needs the r-zig compilers for R ")),
          any(startsWith(r$out, "  conda, pixi: pixi add r-zig-compilers (or conda install r-zig-compilers); r-zig-toolchain installs every group")),
          any(startsWith(r$out, pip)),
          !file.exists(file.path(p, c("foo.o", paste0("foo", ext)))))
cat("base: R CMD SHLIB foo.c stops with the compilers' text, nothing built: OK\n")
p <- file.path(d, "shlib-rule"); dir.create(p)
writeLines("void x(int *n) { *n = 1; }", file.path(p, "x.c"))
writeLines(c("all: $(SHLIB) extra", "extra:", "\t@echo extra"), file.path(p, "Makevars"))
r <- shlib(p, "x.c"); cat(r$out, sep = "\n")
comp <- which(startsWith(r$out, "Compiling needs the r-zig compilers for R "))
why <- which(grepl(paste0("x", ext, " needs make: Makevars has a rule or target line"), r$out, fixed = TRUE))
bt <- which(startsWith(r$out, "Building packages needs the r-zig build tools for R "))
stopifnot(r$status != 0L, length(comp) == 1L, length(why) == 1L, length(bt) == 1L, comp < why, why < bt,
          any(startsWith(r$out, "  conda, pixi: pixi add r-zig-build-tools (or conda install r-zig-build-tools); r-zig-toolchain installs every group")),
          !file.exists(file.path(p, c("x.o", paste0("x", ext)))))
cat("base: R CMD SHLIB of a Makevars rule stops with both groups' texts, the compilers' first: OK\n")

## a configure script R runs needs both groups: both texts in one stop,
## the compilers' first, and the script does not run (PHASE4 open point
## H a, Cg1). R-only; R runs configure.win on Windows
mkpkg_conf <- function(name) {
    p <- mkpkg(name)
    conf <- file.path(p, if (windows) "configure.win" else "configure")
    writeLines(c("#!/bin/sh", paste0("touch '", shown(file.path(d, paste0(name, "-ran"))), "'")), conf)
    Sys.chmod(conf, "755")
    p
}
r <- inst(mkpkg_conf("rzigconf")); cat(r$out, sep = "\n")
comp <- which(startsWith(r$out, "Compiling needs the r-zig compilers for R "))
bt <- which(startsWith(r$out, "Building packages needs the r-zig build tools for R "))
stopifnot(r$status != 0L, length(comp) == 1L, length(bt) == 1L, comp < bt,
          any(startsWith(r$out, "zig-cc: rzigconf needs make: a configure script R runs; ")),
          any(startsWith(r$out, "  conda, pixi: pixi add r-zig-build-tools (or conda install r-zig-build-tools); r-zig-toolchain installs every group")),
          any(grepl("which is incomplete (see above)", r$out, fixed = TRUE)),
          ## no make where r-zig-build-tools would put it (open point I a)
          !any(grepl("is installed in R's environment", r$out, fixed = TRUE)),
          !file.exists(file.path(d, "rzigconf-ran")),
          !dir.exists(file.path(lib, "rzigconf")))
cat("base: a configure script stops in the preflight with both groups' texts, and does not run: OK\n")

## the on/off rule of every r-zig switch (b14-review B17; patch 0009's
## .rzig_on, rzig's onoff.zig): 1, true, yes in any case are on; unset,
## empty, 0, false, no are off; anything else is off with one warning
## naming the variable. R_ZIG_NO_PREFLIGHT=false keeps the preflight, and
## so does a value that is neither, with R's warning
on <- function(v) {
    Sys.setenv(RZIG_TEST_SWITCH = v); w <- character()
    r <- withCallingHandlers(tools:::.rzig_on("RZIG_TEST_SWITCH"), warning = function(c) {
        w <<- c(w, conditionMessage(c)); invokeRestart("muffleWarning") })
    list(on = r, warnings = w)
}
for (v in c("1", "true", "TRUE", "yes", "Yes")) stopifnot(identical(on(v), list(on = TRUE, warnings = character())))
for (v in c("", "0", "false", "FALSE", "no")) stopifnot(identical(on(v), list(on = FALSE, warnings = character())))
Sys.unsetenv("RZIG_TEST_SWITCH")
stopifnot(identical(tools:::.rzig_on("RZIG_TEST_SWITCH"), FALSE))
msg <- "RZIG_TEST_SWITCH='maybe' is neither on (1, true, yes) nor off (0, false, no, empty): taken as off"
stopifnot(identical(on("maybe"), list(on = FALSE, warnings = msg)),
          identical(on("maybe"), list(on = FALSE, warnings = character())))
Sys.unsetenv("RZIG_TEST_SWITCH")
for (v in c("false", "maybe")) {
    Sys.setenv(R_ZIG_NO_PREFLIGHT = v)
    r <- inst(file.path(d, "rzigsrc"))
    Sys.unsetenv("R_ZIG_NO_PREFLIGHT")
    cat(r$out, sep = "\n")
    stopifnot(r$status != 0L, any(grepl("which is incomplete (see above)", r$out, fixed = TRUE)),
              v == "false" || any(grepl("R_ZIG_NO_PREFLIGHT='maybe' is neither on (1, true, yes) nor off", r$out, fixed = TRUE)),
              !dir.exists(file.path(lib, "rzigsrc")))
}
cat("base: the on/off rule (.rzig_on); R_ZIG_NO_PREFLIGHT=false and =maybe keep the preflight, maybe with a warning: OK\n")

## R CMD config with no build tools in this env: rzig answers it, no make
## and no sh (patch 0010, feat-config-rzig), on every OS; on Windows
## through rcmdfn.c, so cmd.exe has no sh to miss
r <- run_to(file.path(R.home("bin"), "R"), c("CMD", "config", "CC")); cat(r$out, sep = "\n")
stopifnot(r$status == 0L, length(r$out) == 1L,
          grepl("/bin/toolchain/(zig-cc|gcc[.]exe)( |$)", r$out))
r <- run_to(file.path(R.home("bin"), "R"), c("CMD", "config", "--all"))
stopifnot(r$status == 0L, any(startsWith(r$out, "CXX17STD = ")),
          "## The following variables are defunct" %in% r$out)
cat("base: R CMD config answers without the build tools: OK\n")

## a zig that is not R's (a user's zig 0.17 in ZIG_BIN or on PATH): rzig's
## check exits 1, not 127, so 0009 says the package cannot be built, not
## that the toolchain is incomplete (PHASE4 open point J a). Unix: the
## stand-in zig is a shell script
if (!windows) {
    fz <- file.path(d, "fakezig", "zig")
    dir.create(dirname(fz))
    writeLines(c("#!/bin/sh", "echo 0.99.0"), fz)
    Sys.chmod(fz, "755")
    Sys.setenv(ZIG_BIN = fz)
    r <- inst(file.path(d, "rzigsrc")); cat(r$out, sep = "\n")
    Sys.unsetenv("ZIG_BIN")
    stopifnot(r$status != 0L,
              any(startsWith(r$out, "zig-cc: ") & grepl("is zig 0.99.0, not R's zig", r$out, fixed = TRUE)),
              any(grepl("this package cannot be built (see above)", r$out, fixed = TRUE)),
              !any(grepl("which is incomplete (see above)", r$out, fixed = TRUE)),
              !dir.exists(file.path(lib, "rzigsrc")))
    cat("base: a zig that is not R's stops as a package that cannot be built: OK\n")
}
## rzig as patch (wave 18 G7, decision D2 b): R CMD finds it first on its
## PATH (etc/Rcmd_environ), in R_HOME/bin/toolchain/rcmd, and it applies a
## unified diff; an R session started from here has no such directory on
## its PATH (etc/Renviron)
if (!windows) {
    rcmd <- normalizePath(file.path(tc, "rcmd"))
    stopifnot(file.exists(file.path(rcmd, "patch")))
    narrow(usr_bin = TRUE)
    r <- run_to(file.path(R.home("bin"), "R"), c("CMD", "patch", "--version"))
    stopifnot(r$status == 0L, startsWith(r$out[1L], "patch (r-zig rzig)"))
    pd <- file.path(d, "patchme"); dir.create(pd)
    writeLines(c("one", "two", "three"), file.path(pd, "f.txt"))
    writeLines(c("--- a/f.txt", "+++ b/f.txt", "@@ -1,3 +1,3 @@", " one", "-two", "+TWO", " three"),
               file.path(d, "f.diff"))
    r <- run_to(file.path(R.home("bin"), "R"),
                c("CMD", "patch", "-p1", "-d", shQuote(pd), "-i", shQuote(file.path(d, "f.diff"))))
    stopifnot(r$status == 0L, identical(readLines(file.path(pd, "f.txt")), c("one", "TWO", "three")))
    r <- run_to(file.path(R.home("bin"), "Rscript"), c("-e", shQuote("cat(Sys.getenv('PATH'))")))
    stopifnot(r$status == 0L,
              !(rcmd %in% normalizePath(strsplit(paste(r$out, collapse = ""), ":", fixed = TRUE)[[1L]], mustWork = FALSE)))
    narrow()
    cat("base: rzig as patch, on R CMD's PATH only: OK\n")
}
## rzig as curl (no-downloads ND-D10): R CMD's curl, beside its patch,
## refuses a URL of etc/r-zig-downloads.txt while a package installs
## (R_PACKAGE_NAME), with download.file()'s message and status 1, before
## any network; with a host curl, every other call reaches it
if (!windows) {
    stopifnot(file.exists(file.path(rcmd, "curl")))
    narrow(usr_bin = TRUE)
    u <- "https://autobrew.github.io/scripts/r-zig-test"
    r <- run_to(file.path(R.home("bin"), "R"),
                c("CMD", "sh", "-c", shQuote(paste("R_PACKAGE_NAME=rzigtest R_ZIG_ALLOW_DOWNLOADS= curl -sfL", u))))
    stopifnot(r$status == 1L,
              identical(r$out, sprintf("r-zig: package 'rzigtest' wants a prebuilt library (%s); r-zig gives packages zig-* libraries and downloads no prebuilt ones (R_ZIG_ALLOW_DOWNLOADS=1 allows it)", u)))
    if (nzchar(Sys.which("curl"))) {
        r <- run_to(file.path(R.home("bin"), "R"), c("CMD", "curl", "--version"))
        stopifnot(r$status == 0L, startsWith(r$out[1L], "curl "))
    }
    narrow()
    cat("base: rzig as curl refuses a prebuilt library's URL during an install: OK\n")
}
