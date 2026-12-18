# r-zig-cross-emscripten-wasm32's test (recipe/recipe.yaml; conda-consume
# runs it too): the cross R beside the environment's R (S11-D21), and
# `rzig cross-install` (S11-D22) of a package with C and Fortran code,
# written here: the environment's R installs it, the cross R compiles its
# native code for WebAssembly, the Built field names the wasm platform.
# Run by the environment's own Rscript.
fail <- function(...) stop(..., call. = FALSE)
env <- normalizePath(file.path(R.home(), "..", ".."))
xhome <- file.path(env, "lib", "R-emscripten-wasm32")
rzig <- file.path(xhome, "bin", "toolchain", "rzig")
for (f in c(rzig, file.path(env, "bin", c("R-emscripten-wasm32", "Rscript-emscripten-wasm32"))))
  if (!file.exists(f)) fail("no ", f)

# the launchers: the cross R's home and platform. Not this R's R_HOME in
# their environment: R's launchers warn on stdout of an R_HOME that is
# not theirs (WARNING: ignoring environment value of R_HOME), as any R
# started from another R does; rzig cross-install clears it for its own
# children
Sys.unsetenv("R_HOME")
out <- system2(file.path(env, "bin", "Rscript-emscripten-wasm32"),
               c("-e", shQuote('cat(R.home(), Sys.getenv("R_PLATFORM"), sep = "\\n")')), stdout = TRUE)
if (!identical(normalizePath(out[1]), normalizePath(xhome)) || !identical(out[2], "wasm32-unknown-emscripten"))
  fail("Rscript-emscripten-wasm32 says ", paste(out, collapse = " | "))
cc <- system2(file.path(env, "bin", "R-emscripten-wasm32"), c("CMD", "config", "CC"), stdout = TRUE)
if (!startsWith(cc, file.path(xhome, "bin", "toolchain", "zig-cc")))
  fail("the cross R's CC is ", cc)

# a package with C and Fortran code
tmp <- tempfile("rzcross"); pkg <- file.path(tmp, "rzcross")
dir.create(file.path(pkg, "R"), recursive = TRUE); dir.create(file.path(pkg, "src"))
writeLines(c("Package: rzcross", "Version: 1.0", "Title: Cross Test", "Description: A test.",
             "License: GPL-2", "Author: r-zig", "Maintainer: r-zig <r-zig@example.org>",
             "NeedsCompilation: yes"), file.path(pkg, "DESCRIPTION"))
writeLines(c("useDynLib(rzcross)", "export(twice, add1)"), file.path(pkg, "NAMESPACE"))
writeLines(c('twice <- function(x) .Call("rz_twice", as.numeric(x))',
             'add1 <- function(x) .Fortran("rzadd1", x = as.numeric(x), n = length(x))$x'),
           file.path(pkg, "R", "f.R"))
writeLines(c("#include <Rinternals.h>",
             "SEXP rz_twice(SEXP x) {",
             "  SEXP r = PROTECT(Rf_duplicate(x));",
             "  for (R_xlen_t i = 0; i < XLENGTH(r); i++) REAL(r)[i] *= 2;",
             "  UNPROTECT(1);",
             "  return r;",
             "}"), file.path(pkg, "src", "twice.c"))
writeLines(c("      subroutine rzadd1(x, n)",
             "      integer n, i",
             "      double precision x(n)",
             "      do 10 i = 1, n",
             "        x(i) = x(i) + 1d0",
             "   10 continue",
             "      end"), file.path(pkg, "src", "add1.f"))

lib <- file.path(tmp, "lib")
st <- system2(rzig, c("cross-install", paste0("--library=", lib), pkg))
if (st != 0) fail("rzig cross-install exited ", st)

magic <- function(f) readBin(f, "raw", 4L)
so <- file.path(lib, "rzcross", "libs", "rzcross.so")
if (!identical(magic(so), as.raw(c(0x00, 0x61, 0x73, 0x6d)))) fail(so, " is not WebAssembly")
nso <- file.path(paste0(lib, ".native"), "rzcross", "libs", "rzcross.so")
if (!identical(magic(nso), as.raw(c(0x7f, 0x45, 0x4c, 0x46)))) fail(nso, " is not the native (ELF) library")
built <- read.dcf(file.path(lib, "rzcross", "DESCRIPTION"), "Built")[1, 1]
if (!grepl("; wasm32-unknown-emscripten; ", built, fixed = TRUE)) fail("Built: ", built)
meta <- readRDS(file.path(lib, "rzcross", "Meta", "package.rds"))$Built$Platform
if (!identical(meta, "wasm32-unknown-emscripten")) fail("Meta/package.rds Built$Platform: ", meta)
# the native copy works natively
library(rzcross, lib.loc = paste0(lib, ".native"))
if (!identical(twice(1:3), c(2, 4, 6)) || !identical(add1(c(1, 2)), c(2, 3))) fail("the native rzcross computes wrongly")
cat("r-zig-cross-emscripten-wasm32: cross-install built rzcross for wasm32-unknown-emscripten (C and Fortran)\n")
