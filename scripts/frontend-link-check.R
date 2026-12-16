## A front end that embeds R, linked with this R's own flags and run
## (b15-wheel W1, F46): what littler, RInside, Rserve and rpy2's API mode
## do. The flags are `R CMD config --cppflags` and `--ldflags`, or with
## --pkg-config=<program> that program's `--cflags --libs libR` against
## this R's lib/pkgconfig (unix: libR.pc, b15-wheel W10). The compiler is
## the arguments' words (a host compiler: `gcc`, `clang`), else
## `R CMD config CC` (rzig). On unix the link adds -Wl,-rpath,<R_HOME>/lib,
## as RInside's users do, and libR's own rpath finds the libraries it
## names; on Windows R.home("bin") (R.dll; bin/x64 on win-64, bin on
## win-arm64) goes first on PATH. No LD_LIBRARY_PATH from R's launcher
## reaches the compiler or the program.
## The program starts R (Rf_initEmbeddedR), evaluates sum(1:10) and prints
## it: anything but 55 fails.
##   Rscript frontend-link-check.R [--pkg-config=<program>] [compiler words]

args <- commandArgs(TRUE)
pc <- sub("^--pkg-config=", "", grep("^--pkg-config=", args, value = TRUE))
cc <- grep("^--pkg-config=", args, value = TRUE, invert = TRUE)
win <- .Platform$OS.type == "windows"
Sys.unsetenv(c("LD_LIBRARY_PATH", "DYLD_LIBRARY_PATH", "DYLD_FALLBACK_LIBRARY_PATH"))

run <- function(cmd, args) {
  out <- suppressWarnings(system2(cmd, args, stdout = TRUE, stderr = TRUE))
  status <- attr(out, "status")
  if (!is.null(status) && status != 0L)
    stop(sprintf("%s %s exited %d:\n%s", cmd, paste(args, collapse = " "), status,
                 paste(out, collapse = "\n")), call. = FALSE)
  out
}
words <- function(x) {
  w <- strsplit(trimws(paste(x, collapse = " ")), "[[:space:]]+")[[1L]]
  w[nzchar(w)]
}
rcmd <- file.path(R.home("bin"), if (win) "R.exe" else "R")
config <- function(...) words(run(rcmd, c("CMD", "config", ...)))

if (!length(cc)) cc <- config("CC")
if (length(pc)) {
  Sys.setenv(PKG_CONFIG_PATH = normalizePath(file.path(R.home(), "..", "pkgconfig"), mustWork = TRUE))
  flags <- words(run(pc, c("--cflags", "--libs", "libR")))
  how <- paste(pc, "--cflags --libs libR")
} else {
  flags <- c(config("--cppflags"), config("--ldflags"))
  how <- "R CMD config --cppflags --ldflags"
}

dir <- tempfile("frontend-")
dir.create(dir)
src <- file.path(dir, "embed.c")
exe <- file.path(dir, if (win) "embed.exe" else "embed")
writeLines(c(
  "#include <stdio.h>",
  "#include <Rembedded.h>",
  "#include <Rinternals.h>",
  "#include <R_ext/Parse.h>",
  "",
  "int main(void)",
  "{",
  "    char *argv[] = {\"embed\", \"--vanilla\", \"--silent\", \"--no-echo\"};",
  "    int err = 0;",
  "    ParseStatus status;",
  "    Rf_initEmbeddedR(4, argv);",
  "    SEXP expr = PROTECT(R_ParseVector(PROTECT(Rf_mkString(\"sum(1:10)\")), -1, &status, R_NilValue));",
  "    SEXP val = status == PARSE_OK ? R_tryEval(VECTOR_ELT(expr, 0), R_GlobalEnv, &err) : R_NilValue;",
  "    if (status == PARSE_OK && !err) printf(\"%d\\n\", Rf_asInteger(val));",
  "    fflush(stdout);",
  "    UNPROTECT(2);",
  "    Rf_endEmbeddedR(0);",
  "    return status != PARSE_OK || err;",
  "}"), src)

rpath <- if (win) character() else paste0("-Wl,-rpath,", normalizePath(file.path(R.home(), "lib")))
cmd <- c(cc[-1L], src, "-o", exe, flags, rpath)
cat("frontend-link-check:", cc[1L], paste(cmd, collapse = " "), "\n")
invisible(run(cc[1L], cmd))
if (win) Sys.setenv(PATH = paste(normalizePath(R.home("bin")), Sys.getenv("PATH"), sep = ";"))
out <- run(exe, character())
if (!identical(tail(out, 1L), "55"))
  stop("the front end printed '", paste(out, collapse = "\\n"), "', not 55", call. = FALSE)
cat("ok: a front end linked with", how, "and", cc[1L], "embeds R", R.home(), "and prints 55\n")
