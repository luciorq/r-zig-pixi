# compat/run.R: runs the lists of compat/make-list.R through
# stress/stress.R, several at once (compat/README.md). Base R only.
#
# Usage: Rscript compat/run.R --lists=DIR --out=DIR [options] [-- stress.R options]
#   --lists=DIR    a directory of compat/make-list.R (core.tsv, rest-NN.tsv)
#   --out=DIR      the run directory: one stress run directory per list
#                  below it (core/, rest-01/, ...), and run.log
#   --only=A,B     these lists only (core, rest-01, ...); default all
#   --parallel=N   lists run at once (default 4)
#   --jobs=N       stress.R's --jobs for each (default 4)
#   --no-seed      do not start the rest lists from core's library: every
#                  list builds its own dependencies, and core runs beside
#                  the others, not before them
#   --dry          print the commands and stop
#   after --       passed to every stress.R as they are (--trace, ...)
#
# Order: core first, alone. Then every rest list starts from a copy of
# core's library with stress.R's --resume, so the packages core installed
# are not built again (their rows say "resumed", and aggregate.R takes
# core's results for them). A list whose run directory has a finished
# report.json is left as it is; one with an unfinished report continues
# (--resume).
#
# Run it with the R to test, in the environment stress.R needs (see
# stress/README.md, "Run it locally"); for the tree:
#   pixi run -e stress bash -c 'build/compile-tree/R-$R_VERSION-zig/bin/Rscript \
#     compat/run.R --lists=compat/lists/<date> --out=<dir>'

argv <- commandArgs(trailingOnly = TRUE)
sep <- match("--", argv)
pass <- if (is.na(sep)) character() else argv[-seq_len(sep)]
if (!is.na(sep)) argv <- argv[seq_len(sep - 1)]
opt <- function(name, default = NULL) {
  hit <- grep(paste0("^--", name, "(=|$)"), argv, value = TRUE)
  if (!length(hit)) return(default)
  v <- sub(paste0("^--", name, "=?"), "", hit[[length(hit)]])
  if (nzchar(v)) v else TRUE
}
known <- c("lists", "out", "only", "parallel", "jobs", "no-seed", "dry")
bad <- setdiff(sub("=.*", "", sub("^--", "", argv)), known)
if (length(bad)) stop("unknown option: ", paste(bad, collapse = " "), call. = FALSE)
lists <- opt("lists"); out <- opt("out")
if (!is.character(lists) || !is.character(out)) stop("usage: run.R --lists=DIR --out=DIR [options] [-- stress.R options]", call. = FALSE)
ca <- commandArgs()
script <- normalizePath(sub("^--file=", "", grep("^--file=", ca, value = TRUE))[1], winslash = "/")
repo <- dirname(dirname(script))
stress <- file.path(repo, "stress", "stress.R")
lists <- normalizePath(lists, winslash = "/")
dir.create(out, recursive = TRUE, showWarnings = FALSE); out <- normalizePath(out, winslash = "/")
names_all <- sub("\\.tsv$", "", sort(list.files(lists, "^(core|rest-[0-9]+)\\.tsv$")))
only <- opt("only")
todo <- if (is.character(only)) intersect(names_all, strsplit(only, ",")[[1]]) else names_all
if (!length(todo)) stop("no lists in ", lists, call. = FALSE)
par <- as.integer(opt("parallel", "4")); jobs <- opt("jobs", "4")
seed <- !isTRUE(opt("no-seed")); dry <- isTRUE(opt("dry"))
rscript <- file.path(R.home("bin"), if (.Platform$OS.type == "windows") "Rscript.exe" else "Rscript")
logf <- file.path(out, "run.log")
say <- function(...) {
  msg <- paste0(...)                                            # first: an argument may be a whole run
  line <- paste0(format(Sys.time(), "%Y-%m-%d %H:%M:%S", tz = "UTC"), " ", msg)
  message(line); if (!dry) cat(line, "\n", sep = "", file = logf, append = TRUE)
}
# a finished report: stress.R writes "finished":true into its last one
finished <- function(d) {
  f <- file.path(d, "report.json")
  file.exists(f) && any(grepl("\"finished\":true", readLines(f, n = 5, warn = FALSE), fixed = TRUE))
}
one <- function(name) {
  d <- file.path(out, name)
  args <- c("--vanilla", stress, paste0("--out=", d), paste0("--jobs=", jobs),
            if (length(list.files(file.path(d, "lib")))) "--resume", pass, "all")
  # A cache home per list: stress.R removes at its end what was added to
  # rzig's per-user cache since its start, and with one cache for all
  # lists that would be the other lists' entries while they link.
  list(name = name, dir = d, args = args,
       env = c(paste0("STRESS_TSV=", file.path(lists, paste0(name, ".tsv"))),
               paste0("XDG_CACHE_HOME=", file.path(d, "cache"))))
}
run <- function(job) {
  if (finished(job$dir)) return(sprintf("%s: already finished", job$name))
  dir.create(job$dir, recursive = TRUE, showWarnings = FALSE)
  so <- file.path(job$dir, "stress.out")
  if (.Platform$OS.type == "windows") {
    # Windows' system2 writes env onto the command line, where Rscript takes
    # the first NAME=value for its script (exit 5, nothing run): the
    # variables are set in this process, which runs one list at a time.
    v <- as.list(sub("^[^=]*=", "", job$env)); names(v) <- sub("=.*$", "", job$env)
    do.call(Sys.setenv, v)
    rc <- system2(job$rscript, job$args, stdout = so, stderr = so)
  } else rc <- system2(job$rscript, job$args, env = job$env, stdout = so, stderr = so)
  sprintf("%s: stress.R exit %s", job$name, rc)
}
if (dry) {
  for (n in todo) { j <- one(n); cat(j$env, rscript, j$args, "\n") }
  quit(status = 0)
}
say("lists ", lists, "; out ", out, "; R ", R.home(), "; ", length(todo), " list(s), ", par, " at once, --jobs=", jobs)
if (seed && "core" %in% todo) {
  j <- one("core"); j$rscript <- rscript
  say("core: start"); say(run(j))
}
rest <- if (seed) setdiff(todo, "core") else todo               # unseeded, core is a list like the others
if (length(rest)) {
  core_lib <- file.path(out, "core", "lib")
  for (n in rest) {
    lib <- file.path(out, n, "lib")
    if (seed && dir.exists(core_lib) && !length(list.files(lib))) {
      dir.create(lib, recursive = TRUE, showWarnings = FALSE)
      ok <- file.copy(list.files(core_lib, full.names = TRUE), lib, recursive = TRUE, copy.date = TRUE)
      say(n, ": library seeded from core, ", sum(ok), " packages")
    }
  }
  js <- lapply(rest, function(n) { j <- one(n); j$rscript <- rscript; j })
  say(if (seed) "rest: " else "unseeded: ", length(js), " lists, ", par, " at once")
  cl <- parallel::makeCluster(min(par, length(js)))
  parallel::clusterExport(cl, "finished", envir = environment())
  res <- parallel::clusterApplyLB(cl, js, run)
  parallel::stopCluster(cl)
  for (r in res) say(r)
}
say("done: ", sum(vapply(file.path(out, todo), finished, NA)), " of ", length(todo), " lists have a finished report")
