# compat/conda-install-test.R: one check of compat/conda-install-test.sh, in
# an R of its own. Base R only.
#
# Usage: Rscript conda-install-test.R CHECK WORK URL SUBDIR
#   CHECK   the check's name (below)
#   WORK    the test's directory: the channels chan1, chanU, chan0, chanT
#           and chanN made by the shell script
#   URL     the http server that serves WORK
#   SUBDIR  this platform's conda subdir
# Prints one line, "ok CHECK: ..." or "FAIL CHECK: ...", and exits 0 or 1.
a <- commandArgs(TRUE)
check <- a[1L]; work <- a[2L]; url <- a[3L]; subdir <- a[4L]
fileurl <- function(p) paste0(if (grepl("^[A-Za-z]:", p)) "file:///" else "file://", p)
lib <- file.path(work, paste0("lib-", check))
unlink(lib, recursive = TRUE); dir.create(lib)
# every package of the good channel
all <- read.dcf(file.path(work, "chan1", subdir, "PACKAGES"), "Package")[, 1L]
one <- if ("jsonlite" %in% all) "jsonlite" else all[1L]
warned <- character()
install <- function(pkgs, ...)
    withCallingHandlers(install.packages(pkgs, lib = lib, quiet = TRUE, ...),
                        warning = function(w) {
                            warned <<- c(warned, conditionMessage(w))
                            invokeRestart("muffleWarning")
                        })
done <- function(ok, text) {
    cat(if (ok) "ok" else "FAIL", " ", check, ": ", text, "\n", sep = "")
    quit(status = if (ok) 0L else 1L)
}
# n packages installed, and each loads in an R of its own
installed <- function() {
    got <- list.files(lib)
    loads <- vapply(got, function(p)
        system2(file.path(R.home("bin"), "Rscript"),
                c("--vanilla", "-e", shQuote(sprintf("library(%s, lib.loc = c(%s, .libPaths()))",
                                                     p, deparse(lib)))),
                stdout = FALSE, stderr = FALSE) == 0L, NA)
    done(length(got) == length(all) && all(loads),
         sprintf("%d of %d installed, %d load", length(got), length(all), sum(loads)))
}
refused <- function(pattern) {
    got <- list.files(lib)
    hit <- any(grepl(pattern, warned))
    done(!length(got) && hit,
         sprintf("%d installed; warning %s", length(got),
                 if (hit) "as expected" else paste0("missing, got: ", paste(warned, collapse = " / "))))
}
switch(check,
    # the index beside the files, bare file names
    "contriburl" = { install(all, contriburl = fileurl(file.path(work, "chan1", subdir)), type = "source"); installed() },
    # options(repos): the index under r/<subdir>/src/contrib, File: a relative path
    "repos-file" = { options(repos = c(rzig = fileurl(file.path(work, "chan1", "r", subdir)))); install(all); installed() },
    "repos-http" = { options(repos = c(rzig = paste0(url, "/chan1/r/", subdir))); install(all); installed() },
    # File: a full URL
    "repos-url" = { options(repos = c(rzig = paste0(url, "/chanU/r/", subdir))); install(all); installed() },
    # one changed byte in a file: the index's SHA256 does not fit
    "sha256-file" = { install(one, contriburl = fileurl(file.path(work, "chanT", subdir)), type = "source"); refused("SHA256 of the index") },
    "sha256-http" = { options(repos = c(rzig = paste0(url, "/chanT/r/", subdir))); install(one); refused("SHA256 of the index") },
    # an index without SHA256
    "no-sha256" = { install(one, contriburl = fileurl(file.path(work, "chanN", subdir)), type = "source"); refused("no SHA256 in the index") },
    # files of another build line
    "build-line" = { install(one, contriburl = fileurl(file.path(work, "chan0", subdir)), type = "source"); refused("non-zero exit status") },
    stop("unknown check ", check))
