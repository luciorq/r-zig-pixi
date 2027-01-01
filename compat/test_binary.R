# Tests of binary.R with small made-up packages, on linux or macOS:
#
#   Rscript --vanilla compat/test_binary.R
#
# Run it with an R that is not below a home directory (binary.R stops for one
# that is), in the environment that R compiles in. No network. About a minute.
# One line a test, "ok ..." or "FAIL ..."; exit status 1 when one failed.
here <- dirname(normalizePath(sub("^--file=", "", grep("^--file=", commandArgs(), value = TRUE)[1L])))
top <- "/tmp/rz-test-binary"
unlink(top, recursive = TRUE); dir.create(file.path(top, "src"), recursive = TRUE)
link <- file.path(top, "link")
inhome <- path.expand("~/.rz-test-binary")
fails <- 0L
ok <- function(what, good, log) {
  cat(if (good) "ok " else "FAIL ", what, "\n", sep = "")
  if (!good) { fails <<- fails + 1L; cat(paste0("    ", utils::tail(log, 12L), "\n"), sep = "") }
}
# a tarball in src/, as R CMD build makes one
package <- function(name, files = list()) {
  d <- file.path(top, name)
  files <- c(list(DESCRIPTION = c(paste("Package:", name), "Version: 1.0", "Title: A Test", "Description: A test.", "License: MIT",
                                  "Author: R. Test", "Maintainer: R. Test <test@example.org>", "Packaged: 2026-01-01 00:00:00 UTC; x",
                                  if (any(startsWith(names(files), "src/"))) "NeedsCompilation: yes")), NAMESPACE = "", files)
  for (f in names(files)) { dir.create(dirname(file.path(d, f)), recursive = TRUE, showWarnings = FALSE); writeLines(files[[f]], file.path(d, f)) }
  if (!is.null(files$configure)) Sys.chmod(file.path(d, "configure"), "0755")
  owd <- setwd(top); on.exit(setwd(owd))
  utils::tar(file.path("src", paste0(name, "_1.0.tar.gz")), name, "gzip", tar = "internal")
}
run <- function(..., path = Sys.getenv("PATH"), work = file.path(top, "work")) {
  out <- file.path(top, "out"); unlink(out, recursive = TRUE)
  old <- Sys.getenv("PATH"); on.exit(Sys.setenv(PATH = old)); Sys.setenv(PATH = path)
  log <- suppressWarnings(system2(file.path(R.home("bin"), "Rscript"), c("--vanilla", file.path(here, "binary.R"), paste0("--src=", top, "/src"),
                                  paste0("--out=", out), paste0("--work=", work), "--jobs=2", ...), stdout = TRUE, stderr = TRUE))
  info <- file.path(out, "build-info.txt")
  list(log = log, rc = c(attr(log, "status"), 0L)[1L], info = if (file.exists(info)) readLines(info) else "",
       has = function(f, p) { x <- file.path(top, "x"); unlink(x, recursive = TRUE); b <- Sys.glob(file.path(out, paste0(p, "_*gz")))
         length(b) == 1L && { utils::untar(b, exdir = x); file.exists(file.path(x, p, f)) } })
}
says <- function(r, text) any(grepl(text, r$log, fixed = TRUE))

package("plain", list("R/a.R" = "a <- function() 1"))
writeBin(charToRaw("no tarball"), file.path(top, "src", "40b1ea0453e0309f-x265_4.2.tar.gz"))      # as the cache of notices.py names them
writeBin(charToRaw("no tarball"), file.path(top, "src", "f456cec2fdc0db52-REL_16_16.tar.gz"))
r <- run("plain")
ok("the source of a library in --src is left alone", r$rc == 0L && says(r, "1 of 1 built"), r$log)
ok("no file holds a path", sum(grepl("^files with .*: none$", r$info)) == 3L, r$info)

# a download, as openssl's configure does it; from a file, so that only binary.R can be the reason that it fails
writeLines("a list", file.path(top, "list.pem"))
get <- c("dir.create('inst', showWarnings = FALSE)", sprintf("tryCatch(download.file('file://%s/list.pem', 'inst/list.pem'), error = function(e) cat('no download\\n'))", top))
package("fetches", list(configure = c("#!/bin/sh", "\"${R_HOME}/bin/Rscript\" tools/get.R"), "tools/get.R" = get, "R/a.R" = "a <- 1"))
r <- run("fetches")
ok("download.file() fails in an Rscript that a configure script runs", r$rc == 0L && r$has("DESCRIPTION", "fetches") && !r$has("list.pem", "fetches"), r$log)

# two versions of one package, as the cache of notices.py has them after an update: no mix of both
invisible(file.copy(file.path(top, "src", "plain_1.0.tar.gz"), file.path(top, "src", "plain_0.9.tar.gz")))
r <- run("plain")
ok("two versions of a package in --src stop it", r$rc != 0L && says(r, "more than one version of a package") && says(r, "plain_0.9.tar.gz plain_1.0.tar.gz") &&
   !file.exists(file.path(top, "out", "binaries.tsv")), r$log)
unlink(file.path(top, "src", "plain_0.9.tar.gz"))

# a run path into the build path, as the flags of RcppParallel give one on macOS: to its library. (One to the package's own
# source, rzig turns into $ORIGIN from build 21 on)
package("runs", list("src/a.c" = "int rz_a(void) { return 1; }", "src/Makevars" = paste0("PKG_LIBS = -Wl,-rpath,", top, "/work/lib"), "R/a.R" = "a <- 1",
                     NAMESPACE = "useDynLib(runs)"))
r <- run("runs")
ok("a run path into the build path is named, and is an error", r$rc == 2L && says(r, "THESE MUST NOT BE PUBLISHED: runs/libs/runs.so"), r$log)

# a build path below a link that leads into the home directory
unlink(inhome, recursive = TRUE); dir.create(inhome); invisible(file.symlink(inhome, link))
r <- run("plain", work = file.path(link, "work"))
ok("a link into a home directory stops it", r$rc != 0L && says(r, "leads into a home directory") && !length(dir(inhome)), r$log)
unlink(link); unlink(inhome, recursive = TRUE)

# rzig's cache of fetched libraries: refused in a home directory when it holds one, and its path is looked for
target <- paste0(R.version$arch, if (Sys.info()[["sysname"]] == "Darwin") "-macos" else "-linux-gnu")
old <- Sys.getenv("XDG_CACHE_HOME", NA)
for (d in c(inhome, file.path(top, "cache"))) {
  libs <- file.path(d, "r-zig", "zig-libs", target); dir.create(file.path(libs, ".rzlibs"), recursive = TRUE); dir.create(file.path(libs, "include"))
  writeLines("zig-made-1-zig_0.conda\t0", file.path(libs, ".rzlibs", "zig-made.rec"))
  writeLines("static inline const char *rzt(void) { return __FILE__; }", file.path(libs, "include", "rzt.h"))
  package("header", list("src/a.c" = c("#include <rzt.h>", "const char *rz_b(void) { return rzt(); }"), "R/a.R" = "a <- 1", NAMESPACE = "useDynLib(header)",
                         "src/Makevars" = paste0("PKG_CPPFLAGS = -I", file.path(libs, "include"))))
  Sys.setenv(XDG_CACHE_HOME = d); r <- run("header")
  if (d == inhome) ok("a cache of libraries in a home directory stops it", r$rc != 0L && says(r, "set XDG_CACHE_HOME"), r$log)
  else ok("a path of the cache in a binary is named", any(grepl("^files with the path of R or its environment: header/libs/header.so$", r$info)), c(r$log, r$info))
}
if (is.na(old)) Sys.unsetenv("XDG_CACHE_HOME") else Sys.setenv(XDG_CACHE_HOME = old)
unlink(inhome, recursive = TRUE)

# a cmake that knows neither of the two variables
dir.create(file.path(top, "bin"))
for (v in c("3.5.0", "3.22.1")) {
  writeLines(c("#!/bin/sh", paste("echo cmake version", v)), file.path(top, "bin", "cmake")); Sys.chmod(file.path(top, "bin", "cmake"), "0755")
  r <- run("plain", path = paste(file.path(top, "bin"), Sys.getenv("PATH"), sep = ":"))
  ok(paste("cmake", v), if (v == "3.5.0") r$rc != 0L && says(r, "is too old") else r$rc == 0L, r$log)
}
unlink(top, recursive = TRUE)
quit(status = if (fails) 1L else 0L)
