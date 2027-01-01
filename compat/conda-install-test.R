# compat/conda-install-test.R: one check of compat/conda-install-test.sh, in
# an R of its own. Base R only.
#
# Usage: Rscript conda-install-test.R CHECK WORK URL SUBDIR
#   CHECK   the check's name: one of the names in the switch at the end
#   WORK    the test's directory: the channels chan1, chanU, chan0, chanT
#           and chanN made by the shell script (its chanM is not used
#           here); the library lib-CHECK is made in it, emptied first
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
# where options(repos) finds this R's index in a channel
place <- file.path("r", subdir, tools:::.rzig_conda_line())
# a library with R's recommended packages, for an R that has none
more <- Sys.getenv("RECOMMENDED"); more <- more[nzchar(more)]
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
# Every package installed, and each loads in an R of its own. One that does
# not load only because this R has none of R's recommended packages (a build
# tree without them) is counted apart; any other is named with its error.
# The first way (contriburl) loads them; the others must give the same files.
installed <- function() {
    got <- list.files(lib)
    first <- file.path(work, "lib-contriburl")
    if (check != "contriburl" && dir.exists(first)) {
        sums <- function(d) { f <- list.files(d, recursive = TRUE, all.files = TRUE); m <- tools::md5sum(file.path(d, f)); names(m) <- f; m }
        a <- sums(first); b <- sums(lib)
        done(length(got) == length(all) && identical(a, b),
             sprintf("%d of %d installed, %s", length(got), length(all),
                     if (identical(a, b)) sprintf("the same %d files as contriburl's", length(b))
                     else paste("not contriburl's files:", paste(utils::head(union(setdiff(names(a), names(b)), names(b)[is.na(a[names(b)]) | a[names(b)] != b]), 5L), collapse = " "))))
    }
    err <- vapply(got, function(p) {
        o <- suppressWarnings(system2(file.path(R.home("bin"), "Rscript"),
                c("--vanilla", "-e", shQuote(sprintf(".libPaths(c(%s, .libPaths())); library(%s)",
                                                     paste(vapply(c(lib, more), deparse, ""), collapse = ", "), p))),
                stdout = TRUE, stderr = TRUE))
        if (is.null(attr(o, "status"))) return("")
        o <- grep("^(Execution halted|In addition|Calls:|Warning|Loading required|[[:space:]]*$)", o, value = TRUE, invert = TRUE)
        paste(trimws(c(o, "no message")[seq_len(max(1L, min(4L, length(o))))]), collapse = " ")
    }, "")
    recommended <- c("MASS", "lattice", "Matrix", "nlme", "survival", "boot", "cluster",
                     "codetools", "foreign", "KernSmooth", "rpart", "class", "nnet", "spatial", "mgcv")
    absent <- setdiff(recommended, rownames(installed.packages(c(.Library, more))))
    apart <- vapply(err, function(e) nzchar(e) && any(vapply(absent, function(r)
        grepl(paste0("(package|namespace) .{1,3}", r, "\\b.{0,3}|called .{1,3}", r, "\\b"), e), NA)), NA)
    bad <- names(err)[nzchar(err) & !apart]
    for (p in bad) cat("    ", p, ": ", substr(err[[p]], 1L, 200L), "\n", sep = "")
    done(length(got) == length(all) && !length(bad),
         paste0(sprintf("%d of %d installed, %d load", length(got), length(all), sum(!nzchar(err))),
                if (any(apart)) sprintf(", %d need a recommended package this R does not have", sum(apart)),
                if (length(bad)) sprintf(", %d do not load: %s", length(bad), paste(bad, collapse = " "))))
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
    # options(repos): the index under r/<subdir>/<line>/src/contrib, File: a relative path
    "repos-file" = { options(repos = c(rzig = fileurl(file.path(work, "chan1", place)))); install(all); installed() },
    "repos-http" = { options(repos = c(rzig = paste0(url, "/chan1/", place))); install(all); installed() },
    # the index where it was before it had the line in its path
    "repos-old" = { options(repos = c(rzig = paste0(url, "/chan1/r/", subdir))); install(all); installed() },
    # File: a full URL
    "repos-url" = { options(repos = c(rzig = paste0(url, "/chanU/", place))); install(all); installed() },
    # the same index read from a directory: the files still come from the server
    "file-index-url" = { options(repos = c(rzig = fileurl(file.path(work, "chanU", place)))); install(all); installed() },
    # one changed byte in a file: the index's SHA256 does not fit
    "sha256-file" = { install(one, contriburl = fileurl(file.path(work, "chanT", subdir)), type = "source"); refused("SHA256 of the index") },
    "sha256-http" = { options(repos = c(rzig = paste0(url, "/chanT/", place))); install(one); refused("SHA256 of the index") },
    # an index without SHA256
    "no-sha256" = { install(one, contriburl = fileurl(file.path(work, "chanN", subdir)), type = "source"); refused("no SHA256 in the index") },
    # the notices of every package, in the library of the first way: the texts that INSIDE.tsv names are there
    "notices" = {
        f <- file.path(work, "lib-contriburl", all, "rzig-notices", "INSIDE.tsv")
        rows <- function(x) read.delim(text = grep("^#", readLines(x), value = TRUE, invert = TRUE), quote = "")
        t <- lapply(f[file.exists(f)], function(x) file.path(dirname(x), unique(unlist(strsplit(rows(x)$texts, " ")))))
        gone <- unlist(t)[!file.exists(unlist(t))]
        done(all(file.exists(f)) && !length(gone),
             sprintf("%d of %d packages have them, with %d texts, %d missing", sum(file.exists(f)), length(f), length(unlist(t)), length(gone)))
    },
    # files of another build line
    "build-line" = { install(one, contriburl = fileurl(file.path(work, "chan0", subdir)), type = "source"); refused("non-zero exit status") },
    # the check R CMD INSTALL makes, called with this R's line, with the next
    # line and with another platform: the same good file each time
    "line-arg" = {
        f <- list.files(file.path(work, "chan1", subdir), pattern = "[.]conda$", full.names = TRUE)[1L]
        x <- tempfile("index"); dir.create(x)
        z <- utils::unzip(f, exdir = x, unzip = "internal")
        utils::untar(z[grepl("^info-", basename(z))], exdir = x, tar = "internal")
        ix <- paste(readLines(file.path(x, "info", "index.json"), warn = FALSE), collapse = " ")
        here <- tools:::.rzig_conda_check(ix, basename(f))
        nxt <- tools:::.rzig_conda_check(ix, basename(f), line = tools:::.rzig_conda_line(base:::.rzig_build_line() + 1L))
        oth <- tools:::.rzig_conda_check(ix, basename(f), subdir = "no-such-platform")
        done(is.null(here) && is.character(nxt) && grepl("is of build line", nxt) &&
             is.character(oth) && grepl("is for ", oth),
             sprintf("this line: %s; the next line: %s; another platform: %s",
                     if (is.null(here)) "accepted" else here,
                     if (is.null(nxt)) "accepted" else "refused",
                     if (is.null(oth)) "accepted" else "refused"))
    },
    stop("unknown check ", check))
