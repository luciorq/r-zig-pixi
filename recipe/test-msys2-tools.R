## r-zig-slim + r-zig-compilers + r-zig-msys2-tools, Windows, build 15
## only (b15 decision ND-D1 a): MSYS2's userland from conda-forge's m2
## packages, in this env's Library/usr/bin, as an opt-in in place of the
## build tools (busybox-w32, GNU make for Windows, zip and pkgconf, built
## with zig; r-zig-build-tools). R takes it only through its own
## R_CUSTOM_TOOLS_PATH: this env's Library/usr/bin, then the build tools'
## R_HOME/bin/toolchain/usr/bin for pkg-config and zip, which MSYS2's set
## lacks; and CMAKE_GENERATOR="MSYS Makefiles", whose /c/ paths MSYS2's
## make reads. With both, R CMD INSTALL builds a package whose
## configure.win runs under MSYS2's sh and whose Makevars.win rule makes
## MSYS2's make build it, C++ included (patch 0017's double quotes, which
## MSYS2's make splits as sh does).
stopifnot(.Platform$OS.type == "windows")
d <- tempfile("msys2-"); dir.create(d)
## the caller's settings (pixi run, conda run, wheel-test; rattler-build's
## test env on win-64): one reset for every recipe test, test-env.R beside
## this file, which Rscript names as --file=<file> (an R before build 14:
## -f <file>; a space shows as ~+~) (b15-recipe SF2); R_CUSTOM_TOOLS_PATH
## and CMAKE_GENERATOR are set below
source(file.path(dirname(local({a <- commandArgs(FALSE)
    f <- c(sub("^--file=", "", grep("^--file=", a, value = TRUE)), a[which(a == "-f") + 1L])[1L]
    gsub("~+~", " ", f, fixed = TRUE)})), "test-env.R"))
Sys.setenv(R_MAKEVARS_USER = file.path(d, "no-Makevars"),
           ZIG_GLOBAL_CACHE_DIR = Sys.getenv("R_ZIG_TEST_ZIG_CACHE", file.path(d, "zig-cache")),
           XDG_CACHE_HOME = file.path(d, "cache"))
env <- dirname(dirname(R.home()))   # <prefix>/Library
msys <- file.path(env, "usr", "bin")
tools <- file.path(R.home(), "bin", "toolchain", "usr", "bin")
stopifnot(file.exists(file.path(msys, c("sh.exe", "make.exe", "msys-2.0.dll"))),
          file.exists(file.path(tools, c("pkg-config.exe", "zip.exe"))))
## only this env's programs, R's and System32: MSYS2's tools through R
Sys.setenv(PATH = paste(c(file.path(env, "bin"), R.home("bin"), file.path(Sys.getenv("SystemRoot"), "System32")),
                        collapse = ";"),
           R_CUSTOM_TOOLS_PATH = paste(msys, tools, sep = ";"),
           CMAKE_GENERATOR = "MSYS Makefiles")
run <- function(args) {
    f <- tempfile(tmpdir = d)
    st <- suppressWarnings(system2(file.path(R.home("bin"), "R.exe"), args, stdout = f, stderr = f))
    list(status = st, out = readLines(f, warn = FALSE))
}

## R CMD INSTALL: configure.win reports its system and sh, a Makevars.win
## rule makes make build the package (rzig build declines a rule) and
## report its host and CMake's generator
pkg <- file.path(d, "msystools")
dir.create(file.path(pkg, "src"), recursive = TRUE); dir.create(file.path(pkg, "R"))
writeLines(c("Package: msystools", "Version: 0.1", "Title: MSYS2 Tools Test", "Description: Test package.",
             "License: GPL-2", "Author: r-zig", "Maintainer: r-zig <r-zig@example.org>"), file.path(pkg, "DESCRIPTION"))
writeLines("useDynLib(msystools)", file.path(pkg, "NAMESPACE"))
writeLines("twice <- function(x) .Call(\"twice\", x)", file.path(pkg, "R", "twice.R"))
writeLines(c("#!/bin/sh", "echo \"configure.win: uname $(uname -s), sh $(command -v sh)\""), file.path(pkg, "configure.win"))
writeLines(c("#include <Rinternals.h>",
             "extern \"C\" SEXP twice(SEXP x) { return Rf_ScalarInteger(2 * Rf_asInteger(x)); }"),
           file.path(pkg, "src", "twice.cpp"))
writeLines(c("all: $(SHLIB) host", "host: ; @echo \"make: MAKE_HOST $(MAKE_HOST); CMAKE_GENERATOR $$CMAKE_GENERATOR\""),
           file.path(pkg, "src", "Makevars.win"))
lib <- file.path(d, "lib"); dir.create(lib)
r <- run(c("CMD", "INSTALL", "--no-test-load", paste0("--library=", lib), pkg))
writeLines(r$out)
conf <- grep("^configure.win: ", r$out, value = TRUE)
host <- grep("^make: MAKE_HOST ", r$out, value = TRUE)
stopifnot(r$status == 0L, length(conf) == 1L, length(host) == 1L,
          grepl("^configure.win: uname (MSYS|MINGW)", conf),
          ## MSYS2's make says x86_64-pc-cygwin (kappa, 2026-11-30), the
          ## build tools' GNU make Windows32: the host field alone
          grepl("^make: MAKE_HOST [^;]*(msys|cygwin)", host, ignore.case = TRUE),
          endsWith(host, "CMAKE_GENERATOR MSYS Makefiles"))
.libPaths(c(lib, .libPaths()))
stopifnot(msystools:::twice(21L) == 42L)
cat("msys2 tools: configure.win under MSYS2's sh, MSYS2's make, C++ through it, MSYS Makefiles: ok\n")

## R CMD INSTALL --build: the zip from the build tools, after MSYS2's
## directory in R_CUSTOM_TOOLS_PATH
lib2 <- file.path(d, "lib2"); dir.create(lib2)
owd <- setwd(d)
r <- run(c("CMD", "INSTALL", "--build", "--no-test-load", paste0("--library=", lib2), pkg))
setwd(owd)
writeLines(r$out)
zipped <- file.path(d, "msystools_0.1.zip")
stopifnot(r$status == 0L, file.exists(zipped),
          "msystools/DESCRIPTION" %in% utils::unzip(zipped, list = TRUE)$Name)
cat("msys2 tools: R CMD INSTALL --build with the build tools' zip: ok\n")
