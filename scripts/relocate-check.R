## The standalone archives where a user puts them, and moved after
## (b15-release SR5): run by the R under test, the one extracted into
## <root> with the extractors users have, under a clean environment
## (verify-bundle.sh's scenario 5; release-check.yaml on a release's
## assets), with the compilers and build-tools groups extracted too:
##
##   Rscript relocate-check.R <root> install [nofortran]  (then the caller moves <root>)
##   Rscript relocate-check.R <root> moved [nofortran]    (<root> is the new place)
##
## install: R.home() lies under <root>; R CMD config CC answers; into
##   the library <root>/relocate-lib, rlA (C, no Makevars) through rzig
##   build's tier 1 (its log's "rzig build: tier 1"), and rlB, whose
##   Makevars rule writes one of its C files (only make runs it: the
##   build tools), install; R CMD SHLIB compiles a Fortran file into
##   <root>/relocate-shlib; all three load and return their values.
## moved: R.home() lies under the new <root>; rlA, rlB and the Fortran
##   library load from there as installed before the move; rlC compiles
##   and loads; R CMD config CC answers again.
## nofortran: no Fortran library (the wheels, whose compilers are zig
##   alone). release-check.yaml also runs `install` on a conda env and a
##   venv of the wheels, with <root> their prefix.
## <root> may hold non-ASCII characters (the callers use one); a space is
## R's own documented limit (R-admin: "installing R into a directory
## whose path contains spaces is not supported"), not this check's case.
args <- commandArgs(trailingOnly = TRUE)
if (!length(args) %in% 2:3 || !args[2L] %in% c("install", "moved") ||
    (length(args) == 3L && args[3L] != "nofortran"))
    stop("usage: Rscript relocate-check.R <root> install|moved [nofortran]")
with_fortran <- length(args) == 2L
root <- normalizePath(args[1L], winslash = "/", mustWork = TRUE)
phase <- args[2L]
win <- .Platform$OS.type == "windows"
say <- function(...) cat("relocate-check:", ..., "\n")

## R.home() under <root>: the tree found itself where it now is
same_start <- function(path, dir) {
    p <- normalizePath(path, winslash = "/")
    if (win) { p <- tolower(p); dir <- tolower(dir) }
    startsWith(p, paste0(dir, "/"))
}
if (!same_start(R.home(), root))
    stop("R.home() is ", R.home(), ", not under ", root)
say("R.home() is under", root)

rcmd <- file.path(R.home("bin"), if (win) "R.exe" else "R")
## system2() quotes the command itself; the arguments are ours to quote
q <- function(x) shQuote(x, type = if (win) "cmd" else "sh")
## R CMD <args>, its output; a failure stops with it
run <- function(..., what) {
    out <- suppressWarnings(system2(rcmd, c("CMD", ...), stdout = TRUE, stderr = TRUE))
    status <- attr(out, "status")
    if (!is.null(status) && status != 0L) {
        cat(out, sep = "\n")
        stop(what, " failed (exit ", status, ")")
    }
    out
}
config_cc <- function() {
    cc <- run("config", "CC", what = "R CMD config CC")
    cc <- trimws(cc[nzchar(cc)][1L])
    if (is.na(cc) || !nzchar(cc)) stop("R CMD config CC printed nothing")
    say("R CMD config CC:", cc)
}

## a package whose f() returns <value>; rule: src/Makevars has a rule that
## writes gen.c, which f.c calls
mkpkg <- function(dir, name, value, rule = FALSE) {
    d <- file.path(dir, name)
    dir.create(file.path(d, "R"), recursive = TRUE)
    dir.create(file.path(d, "src"))
    writeLines(c(paste("Package:", name), "Version: 0.1", "Title: Relocate Check",
                 "Description: A package the relocation check builds.", "License: MIT",
                 "Author: r-zig", "Maintainer: r-zig <r-zig@example.org>"),
               file.path(d, "DESCRIPTION"))
    writeLines(c(sprintf("useDynLib(%s)", name), "export(f)"), file.path(d, "NAMESPACE"))
    writeLines(sprintf('f <- function() .Call("%s_f", PACKAGE = "%s")', name, name), file.path(d, "R", "f.R"))
    writeLines(c("#include <Rinternals.h>", sprintf("int %s_val(void);", name),
                 sprintf("SEXP %s_f(void) { return ScalarInteger(%s_val()); }", name, name)),
               file.path(d, "src", "f.c"))
    if (rule) {
        ## all first: a Makevars rule is otherwise make's default goal (R-exts)
        writeLines(c("OBJECTS = f.o gen.o", "all: $(SHLIB)", "gen.c:",
                     sprintf("\tprintf 'int %s_val(void) { return %d; }\\n' > gen.c", name, value)),
                   file.path(d, "src", "Makevars"))
    } else {
        writeLines(sprintf("int %s_val(void) { return %d; }", name, value), file.path(d, "src", "val.c"))
    }
    d
}
lib <- file.path(root, "relocate-lib")
## installs <pkg> into lib; tier1: its log must say rzig build's tier 1
install <- function(pkg, tier1) {
    Sys.setenv(RZIG_TRACE = "1")
    on.exit(Sys.unsetenv("RZIG_TRACE"))
    log <- run("INSTALL", "-l", q(lib), q(pkg), what = paste("R CMD INSTALL", basename(pkg)))
    if (tier1 && !any(startsWith(log, "rzig build: tier 1"))) {
        cat(log, sep = "\n")
        stop(basename(pkg), " did not build through rzig build's tier 1")
    }
}
loads <- function(name, value) {
    v <- getExportedValue(loadNamespace(name, lib.loc = lib), "f")()
    if (!identical(v, as.integer(value))) stop(name, "::f() is ", v, ", not ", value)
}
shlib <- file.path(root, "relocate-shlib")
fortran <- function() {
    if (!with_fortran) return(invisible())
    so <- file.path(shlib, paste0("rlf", .Platform$dynlib.ext))
    dyn.load(so)
    v <- .Fortran("rlfv", n = 0L, PACKAGE = "rlf")$n
    if (!identical(v, 11L)) stop("rlf's rlfv gives ", v, ", not 11")
}

src <- file.path(tempdir(), "relocate-src")
dir.create(src, showWarnings = FALSE)
if (phase == "install") {
    config_cc()
    dir.create(lib, showWarnings = FALSE)
    install(mkpkg(src, "rlA", 21L), tier1 = TRUE)
    install(mkpkg(src, "rlB", 22L, rule = TRUE), tier1 = FALSE)
    if (with_fortran) {
        dir.create(shlib, showWarnings = FALSE)
        writeLines(c("subroutine rlfv(n)", "  integer, intent(out) :: n", "  n = 11", "end subroutine rlfv"),
                   file.path(shlib, "rlf.f90"))
        owd <- setwd(shlib)
        run("SHLIB", "-o", paste0("rlf", .Platform$dynlib.ext), "rlf.f90", what = "R CMD SHLIB rlf.f90")
        setwd(owd)
    }
    loads("rlA", 21L)
    loads("rlB", 22L)
    fortran()
    say("rlA (rzig build), rlB (a Makevars rule, make)", if (with_fortran) "and a Fortran library (R CMD SHLIB)", "built and loaded")
} else {
    loads("rlA", 21L)
    loads("rlB", 22L)
    fortran()
    say("after the move, the packages", if (with_fortran) "and the Fortran library", "built before it load")
    install(mkpkg(src, "rlC", 23L), tier1 = TRUE)
    loads("rlC", 23L)
    config_cc()
    say("after the move, rlC builds and loads")
}
say(phase, "OK")
