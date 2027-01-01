# r-zig stress suite (stress/README.md). Installs hard-to-build CRAN and
# Bioconductor packages from source with the R that runs this script, one
# at a time, each with a timeout and a log. Then it loads each target, runs
# one smoke call, unloads the namespace, checks that R exits cleanly, and
# writes report.json and report.md (and the job summary in CI). A
# diagnostic, never a gate: package failures do not change the exit status
# (0), unless --strict. A broken harness exits 2.
#
# Base R only. It needs an R with r-zig's toolchain plus an environment of
# system libraries:
#   tree   the dev tree, with the libraries env that R_ZIG_EXTRA_ENV names
#          (pixi run -e stress stress [args]).
#   conda  R installed in the env that also holds the libraries. --conda
#          makes that env with pixi (r-zig, which is the base and every
#          add-on, r-zig-toolchain and the sysdeps of the rows the run
#          installs; until build 19 r-zig-slim) in the run directory, then
#          runs this script again with that env's R.
#
# Usage: stress.R [options] [target ...]
#   target        a row of packages.tsv (package or package:variant), a group
#                 (g0 to g5), a tag (heavy), or all. Default: all of this OS's rows.
#   --skip=X,Y    leave out these rows, groups or tags (--skip=heavy)
#   --tree        test the R that runs this script (the default)
#   --conda[=CH]  test r-zig + r-zig-toolchain from channel CH: local
#                 (the default: this checkout's dist/conda, made by
#                 `pixi run -e pkg conda-package`), universe (prefix.dev),
#                 or another channel path or URL
#   --out=DIR     run directory (default build/stress/<os>-<arch>-<dist>-<time>)
#   --jobs=N      make -jN and cmake's parallel level (default: cores, max 8)
#   --resume      reuse --out's library: skip what is already installed
#   --keep-path   keep the caller's PATH (default: only the libraries env's
#                 programs and the OS's base directories) and, on macOS,
#                 skip the runner's CMake toolchain file that leaves
#                 Homebrew out (a tree with its own etc/r-zig.cmake gets none)
#   --trace       RZIG_TRACE=1: rzig prints its commands into the logs, and
#                 `rzig build` (patch 0013) its tier; R_ZIG_PKG_BUILDER=make
#                 in the environment makes every install take the make path
#   --libs-smoke[=REF]  after the rows, run libs-zig-pixi's tests/r/smoke.R
#                 (REF: a git ref of github.com/luciorq/libs-zig-pixi, main by
#                 default, or a local file) for those of sf, terra, gdalraster
#                 and s2 that installed and passed here; its log is
#                 logs/libs-smoke.log, its result report.md's libs smoke line.
#                 Opt-in: meant for Windows' zig-libs, runs on any OS
#   --list        print the install plan and stop
#   --sysdeps     print the sysdeps of the rows the run installs on this OS
#                 (the selected ones and their dependencies' rows) and stop
#   --strict      exit 1 when a target's result differs from its expect, or
#                 when --libs-smoke was asked for and did not pass (FAIL, or
#                 not run). A target that failed for the network after its
#                 tries (class network: a source's 5 downloads, an
#                 install's 3 tries; or skipped for dependencies that all
#                 failed so) is a network row, marked (net), not (!): it
#                 fails the run only when there are more network rows than
#                 --network-limit
#   --network-limit=N  the network rows --strict tolerates (default: 2 or
#                 5% of the run's targets, rounded down, whichever is
#                 larger; 0: every network row fails it, as before build 20)
#   --rust=DIR    a Rust toolchain's bin directory (cargo, rustc) outside the
#                 libraries env, first on the rows' PATH: the rows tagged
#                 rustup run only with it (Windows on ARM: rustup's
#                 aarch64-pc-windows-gnullvm host, the b15-langs Q3 A probe;
#                 stress.yaml's rustup input)
#   --tsv=FILE    another data file in packages.tsv's format (compat/lists/...)
#   --cran=X      the CRAN to install from: empty (the default) today's,
#                 https://cloud.r-project.org; a date YYYY-MM-DD, Posit
#                 Package Manager's snapshot of that day (R_ZIG_CRAN's
#                 form); or a URL. Bioconductor stays this R's release
#                 on bioconductor.org (3.23 for R 4.6; b16 T5, B16-D19)
#   --build[=DIR] R CMD INSTALL --build: each CRAN or Bioconductor package
#                 that installs (dependencies too; not local or variant
#                 rows) is also packed as a binary package into DIR
#                 (default <out>/bin) and listed in DIR/MANIFEST.tsv with
#                 its sha256. A packaging failure never changes a row's
#                 result: the install runs again without --build
#   --cache=DIR   a local CRAN-like repository (DIR/src/contrib, made by
#                 --fetch) read before the network: with every planned
#                 package in it the run reads no index and downloads
#                 nothing; what it lacks comes from the network. {cache}
#                 in a row's env is DIR (the entry is dropped when there
#                 is no cache or the path is missing)
#   --fetch[=plan|get]  with --cache, fill the cache and stop: plan adds
#                 the install plan's sources over all OSes (the selected
#                 rows and their hard dependencies, OS_type not applied)
#                 to DIR/manifest.tsv; get downloads what the manifest
#                 names and DIR lacks, removes what it does not name,
#                 writes the index (PACKAGES) and, with arrow, arrow's
#                 third-party sources (DIR/arrow-thirdparty); plain
#                 --fetch does both, with a new manifest. Exit 1 when a
#                 download failed (b16 T6). Its downloads: 2 tries 30 s
#                 apart, and none after 3 sources in a row failed
#                 (B16-D29)
#   --deadline=T  start no row after T, a Unix time in seconds: the rows
#                 left are reported as "not run" (class deadline), so a
#                 leg near its job's time limit ends with a report of what
#                 ran (stress.yaml passes the job's start + its budget;
#                 backlog N15-26). A row started before T keeps its own
#                 timeout
#   --help        print this
# Environment: STRESS_JOBS (as --jobs), STRESS_TSV (as --tsv), STRESS_CRAN
# (as --cran), STRESS_CACHE (as --cache), STRESS_DEADLINE (as --deadline),
# R_ZIG_PKG_BUILDER (auto or make;
# the report records it). An option wins over its variable.
# Downloads of sources: 5 tries, 15, 60, 180 and 300 s apart (B16-D28);
# --fetch's: 2 tries 30 s apart (B16-D29).

argv <- commandArgs(trailingOnly = TRUE)
opt <- function(name, default = NULL) {
  hit <- grep(paste0("^--", name, "(=|$)"), argv, value = TRUE)
  if (!length(hit)) return(default)
  v <- sub(paste0("^--", name, "=?"), "", hit[[length(hit)]])
  if (nzchar(v)) v else TRUE
}
flag <- function(name) isTRUE(opt(name))
known <- c("skip", "tree", "conda", "out", "jobs", "resume", "keep-path", "trace", "list",
           "sysdeps", "strict", "help", "libs-smoke", "rust", "tsv", "cran", "build", "cache", "fetch",
           "deadline", "network-limit")
bad <- setdiff(sub("=.*", "", sub("^--", "", grep("^--", argv, value = TRUE))), known)
if (length(bad)) stop("unknown option: --", paste(bad, collapse = " --"), " (see --help)", call. = FALSE)
ca <- commandArgs()                                             # Rscript passes --file=FILE (r-zig before build 14: -f FILE)
script <- c(sub("^--file=", "", grep("^--file=", ca, value = TRUE)), ca[match("-f", ca) + 1])
script <- normalizePath(script[!is.na(script)][1], winslash = "/")
repo <- dirname(dirname(script))
if (flag("help")) {
  x <- readLines(script)
  i <- grep("^# Usage:", x)
  j <- which(!startsWith(x, "#"))
  writeLines(sub("^# ?", "", x[i:(j[j > i][1] - 1)]))
  quit(status = 0)
}
t_start <- Sys.time()
# --deadline (N15-26): no row starts after it
deadline <- opt("deadline", Sys.getenv("STRESS_DEADLINE"))
deadline <- if (isTRUE(deadline) || !nzchar(deadline)) NULL else {
  if (!grepl("^[0-9]+$", deadline)) stop("--deadline takes a Unix time in seconds, not ", deadline, call. = FALSE)
  as.POSIXct(as.numeric(deadline), origin = "1970-01-01", tz = "UTC")
}
# --network-limit (build 20): how many network rows --strict tolerates;
# NULL: the default, set once the plan is known (info$network_limit)
net_limit <- opt("network-limit")
if (!is.null(net_limit) && (isTRUE(net_limit) || !grepl("^[0-9]+$", net_limit)))
  stop("--network-limit takes a number of rows (0 or more), not ", if (isTRUE(net_limit)) "nothing" else net_limit, call. = FALSE)
words <- function(x) { x <- unlist(strsplit(x, "[[:space:],]+")); x[nzchar(x) & x != "-"] }
# JSON and Markdown table cells, for the reports
js <- function(x) {
  if (is.data.frame(x)) return(paste0("[", paste(vapply(seq_len(nrow(x)), function(i) js(as.list(x[i, ])), ""), collapse = ",\n"), "]"))
  if (is.list(x)) return(paste0("{", paste(sprintf("\"%s\":%s", names(x), vapply(x, js, "")), collapse = ","), "}"))
  if (length(x) != 1 || is.na(x)) return("null")
  if (is.logical(x)) return(tolower(x))
  if (is.numeric(x)) return(format(x))
  paste0("\"", gsub("[\001-\037]", " ", gsub("\"", "\\\\\"", gsub("\\\\", "\\\\\\\\", x))), "\"")
}
cell <- function(x) gsub("|", "\\|", x, fixed = TRUE)

# --- where we are ----------------------------------------------------------
os <- switch(Sys.info()[["sysname"]], Linux = "linux", Darwin = "macos", Windows = "windows", "other")
win <- os == "windows"
arch <- R.version$arch
rhome <- normalizePath(R.home(), winslash = "/")
root <- sub("/(Library/)?lib/R$", "", rhome)                 # R's own environment root
dist <- if (dir.exists(file.path(root, "conda-meta"))) "conda" else "tree"
conda <- opt("conda")
if (flag("tree") && !is.null(conda)) stop("--tree and --conda: choose one", call. = FALSE)
# zig's triple, the directory below an env's zig-libs (Windows:
# Library/zig-libs) that the zig-* packages install into (rzig's
# target.zigLibs; b16 T9: every OS)
zig_triple <- paste0(arch, switch(os, linux = "-linux-gnu", macos = "-macos", "-windows-gnu"))
# R_ZIG_ENV_LIBS (rzig's envlibs.zig, the onoff rule): unix compiles as
# through build 15, no zig-libs, and linux C++ with libstdc++; expect keys
# with +envlibs apply (b16 T9)
on_switch <- function(v) tolower(Sys.getenv(v)) %in% c("1", "true", "yes")
envlibs <- !win && on_switch("R_ZIG_ENV_LIBS")
# conda's name for this R's platform: the --conda env's, and the one the
# libraries env must have
subdir <- switch(paste(os, arch), "linux x86_64" = "linux-64", "linux aarch64" = "linux-aarch64",
                 "macos x86_64" = "osx-64", "macos aarch64" = "osx-arm64", "windows x86_64" = "win-64",
                 "windows aarch64" = "win-arm64", NA_character_)
# the names of a conda env's packages, and its platform (the first
# package that is not noarch says it)
env_pkgs <- function(prefix) sub("-[^-]+-[^-]+\\.json$", "", list.files(file.path(prefix, "conda-meta"), "\\.json$"))
env_subdir <- function(prefix) {
  for (f in list.files(file.path(prefix, "conda-meta"), "\\.json$", full.names = TRUE)) {
    x <- paste(readLines(f, warn = FALSE), collapse = "\n")
    m <- regmatches(x, regexpr("\"subdir\": *\"[^\"]*\"", x))
    s <- sub(".*\"([^\"]*)\"$", "\\1", m)
    if (length(s) && s != "noarch") return(s)
  }
  NA_character_
}

# --- the data file and the selection ----------------------------------------
tsv <- opt("tsv", Sys.getenv("STRESS_TSV", file.path(dirname(script), "packages.tsv")))
if (isTRUE(tsv)) stop("--tsv needs a file", call. = FALSE)
tsv <- normalizePath(tsv, winslash = "/")
default_tsv <- normalizePath(file.path(dirname(script), "packages.tsv"), winslash = "/")
# --fetch: the rows of every OS, as the cache serves all six (b16 T6)
fetch <- opt("fetch")
if (!is.null(fetch) && !isTRUE(fetch) && !fetch %in% c("plan", "get")) stop("--fetch takes plan or get", call. = FALSE)
tab <- read.delim(text = grep("^#", readLines(tsv, warn = FALSE), value = TRUE, invert = TRUE),
                  quote = "", comment.char = "", colClasses = "character", na.strings = character())
tab$name <- sub(":.*", "", tab$package)
tab$variant <- ifelse(grepl(":", tab$package), sub(".*:", "", tab$package), "")
# name@os in tags and sysdeps: that OS only (any_os: every OS, to check names)
on_os <- function(x, any_os = FALSE) { d <- words(x); sub("@.*", "", d[any_os | !grepl("@", d) | sub(".*@", "", d) == os]) }
# a row's oses names this platform: all, its os, or its os-arch (R's arch:
# macos-aarch64); every row filter uses it (b14-review D-S1, b15-stress ST10)
on_this <- function(oses) any(words(oses) %in% c("all", os, paste0(os, "-", arch)))
labels <- function(t, any_os = FALSE) lapply(seq_len(nrow(t)), function(i) c(t$package[i], t$group[i], on_os(t$tags[i], any_os)))
named <- function(t, sel) vapply(labels(t, any_os = !is.null(fetch)), function(l) any(l %in% sel), NA)
targets_arg <- argv[!startsWith(argv, "--")]
skip <- if (is.null(opt("skip"))) character() else words(opt("skip"))
unknown <- setdiff(c(targets_arg, skip), c(unlist(labels(tab, any_os = TRUE)), "all"))
if (length(unknown)) stop("not in ", tsv, ": ", paste(unknown, collapse = " "), call. = FALSE)
rows <- tab[!is.null(fetch) | vapply(tab$oses, on_this, NA), ]
if (length(targets_arg) && !"all" %in% targets_arg) rows <- rows[named(rows, targets_arg), ]
rows <- rows[!named(rows, skip), ]
# the list's rows tagged cxx (every row, selected or not): the packages
# cxxmix's smoke loads into one R process (smoke/cxxmix.R; backlog N15-12)
Sys.setenv(STRESS_CXX_PKGS = paste(unique(tab$name[vapply(tab$tags, function(t) "cxx" %in% on_os(t), NA)]), collapse = " "))
# rows tagged rustup build Rust from source with a Rust from outside the
# libraries env (conda-forge's Windows rustc is an MSVC host, b15-langs
# F15): only with --rust
rust_bin <- opt("rust")
if (isTRUE(rust_bin)) stop("--rust needs a directory (--rust=DIR)", call. = FALSE)
if (is.null(rust_bin) && is.null(fetch) && any(named(rows, "rustup"))) {
  message("stress: leaving out the rows tagged rustup (no --rust=DIR): ", paste(rows$package[named(rows, "rustup")], collapse = " "))
  rows <- rows[!named(rows, "rustup"), ]
}
if (!nrow(rows)) stop("no rows of ", tsv, " left for ", os, ": ", paste(argv, collapse = " "), call. = FALSE)
# a smoke `@<file>.R` names stress/smoke/<file>.R: a missing one stops here, not in the row
sm <- sub("^@", "", grep("^@", rows$smoke, value = TRUE))
sm <- sm[!file.exists(file.path(dirname(script), "smoke", sm))]
if (length(sm)) stop("no smoke file ", paste(file.path(dirname(script), "smoke", sm), collapse = " "), call. = FALSE)

# --- what to install, in order ------------------------------------------------
# Downloads of sources: 5 tries, 15, 60, 180 and 300 s apart (b16 T6,
# B16-D28; R-D65's backoff): R4-N2's macOS DNS outages lasted minutes.
# The index keeps 3 tries.
retry <- function(f, tries = 3, wait = c(5, 30)) {
  for (i in seq_len(tries)) {
    r <- tryCatch(f(), error = function(e) e)
    if (!inherits(r, "error")) return(r)
    if (i < tries) Sys.sleep(wait[min(i, length(wait))])
  }
  r
}
backoff <- c(15, 60, 180, 300)
# --fetch (stress.yaml's sources job, which every leg waits for): 2 tries
# 30 s apart, a 300 s limit per download, and no more downloads after 3
# sources in a row failed, so an outage ends the job in minutes and the
# legs start on the network with their own 5 tries (B16-D29: a dispatch
# never worse than today; b16 review 2 #2)
fetch_tries <- 2
fetch_wait <- 30
fetch_give_up <- 3
# --cran (b16 T5, B16-D18): today's CRAN unless asked; a date is Posit
# Package Manager's snapshot of that day, as R_ZIG_CRAN (scripts/env.sh),
# which the stress suite does not read
cran <- opt("cran", Sys.getenv("STRESS_CRAN"))
if (isTRUE(cran)) stop("--cran needs a date (YYYY-MM-DD) or a URL", call. = FALSE)
cran_url <- if (!nzchar(cran)) "https://cloud.r-project.org" else
  if (grepl("^[0-9]{4}-[0-9]{2}-[0-9]{2}$", cran)) paste0("https://packagemanager.posit.co/cran/", cran) else
    if (grepl("^(https?|file)://", cran)) sub("/+$", "", cran) else
      stop("--cran takes a date (YYYY-MM-DD) or a URL, not ", cran, call. = FALSE)
options(repos = c(CRAN = cran_url), timeout = if (is.null(fetch)) 900 else 300)
# CRAN + Bioconductor's software, annotation and experiment repositories
# for this R (3.23 for R 4.6): data packages such as GO.db (GOSemSim's)
# are in data/annotation (b16, B16-D61)
setRepositories(name = c("CRAN", "BioCsoft", "BioCann", "BioCexp"))
repos_net <- getOption("repos")
bioc <- as.character(utils:::.BioC_version_associated_with_R_version())
# --cache (b16 T6): a CRAN-like repository, file:///C:/... on Windows
cache <- opt("cache", Sys.getenv("STRESS_CACHE"))
if (isTRUE(cache)) stop("--cache needs a directory", call. = FALSE)
if (!nzchar(cache)) cache <- NULL else {
  if (!is.null(fetch)) dir.create(cache, recursive = TRUE, showWarnings = FALSE)
  cache <- normalizePath(cache, winslash = "/", mustWork = FALSE)
}
if (!is.null(fetch) && is.null(cache)) stop("--fetch needs --cache=DIR", call. = FALSE)
contrib <- if (!is.null(cache)) file.path(cache, "src", "contrib") else ""
cache_url <- if (!is.null(cache)) paste0("file://", if (!startsWith(cache, "/")) "/", cache) else ""
cache_ok <- !is.null(cache) && file.exists(file.path(contrib, "PACKAGES"))

# --fetch=get: the sources manifest.tsv names (package, version, the
# repository's contrib URL), then the index and arrow's third-party
# sources (nixlibs.R reads them from ARROW_THIRDPARTY_DEPENDENCY_DIR:
# R6-N2's 60 min hang was libarrow's own download). Nothing is kept from
# a failed download, so a leg falls back to the network (B16-D29).
fetch_get <- function() {
  m <- read.delim(file.path(cache, "manifest.tsv"), colClasses = "character")
  dir.create(contrib, recursive = TRUE, showWarnings = FALSE)
  want <- paste0(m$package, "_", m$version, ".tar.gz")
  unlink(file.path(contrib, setdiff(list.files(contrib, "\\.tar\\.gz$"), want)))
  miss <- which(!file.exists(file.path(contrib, want)))
  failed <- character()
  in_row <- 0L                                                 # failures in a row
  for (k in seq_along(miss)) {
    i <- miss[k]
    if (in_row >= fetch_give_up) {
      failed <- c(failed, want[i])
      next
    }
    dest <- file.path(contrib, want[i])
    part <- paste0(dest, ".part")
    r <- retry(function() {
      if (download.file(paste0(m$repository[i], "/", want[i]), part, mode = "wb", quiet = TRUE) != 0) stop("download failed")
    }, fetch_tries, fetch_wait)
    if (inherits(r, "error") || !file.rename(part, dest)) {
      unlink(part)
      failed <- c(failed, want[i])
      in_row <- in_row + 1L
      message("stress fetch: ", want[i], " failed: ", if (inherits(r, "error")) conditionMessage(r) else "rename")
      if (in_row == fetch_give_up && k < length(miss))
        message("stress fetch: ", fetch_give_up, " sources in a row failed: the other ", length(miss) - k, " are not tried")
    } else in_row <- 0L
  }
  unlink(file.path(contrib, c("PACKAGES", "PACKAGES.gz", "PACKAGES.rds")))
  tools::write_PACKAGES(contrib, type = "source")
  tp <- file.path(cache, "arrow-thirdparty")
  av <- m$version[m$package == "arrow"]
  arrow_tgz <- file.path(contrib, paste0("arrow_", av, ".tar.gz"))
  if (!length(av)) unlink(tp, recursive = TRUE) else
    if (!file.exists(file.path(tp, "arrow-version")) || !identical(readLines(file.path(tp, "arrow-version")), av)) {
      unlink(tp, recursive = TRUE)
      x <- tempfile("arrow-tp")
      tpl <- file.path(dirname(cache), "arrow-thirdparty.log")
      # the script downloads with wget (ubuntu-latest has it; macOS not)
      if (!nzchar(Sys.which("wget"))) message("stress fetch: no wget on PATH, which arrow's download_dependencies.sh runs")
      ok <- file.exists(arrow_tgz) && nzchar(Sys.which("wget")) && {
        d <- "arrow/tools/cpp/thirdparty/"
        utils::untar(arrow_tgz, files = paste0(d, c("download_dependencies.sh", "versions.txt")), exdir = x)
        # wget's own retries (20 tries, 900 s read timeout by default)
        # cut to the fetch's: 2 tries, 60 s without data
        rc <- file.path(x, "wgetrc")
        writeLines(c("tries = 2", "waitretry = 30", "timeout = 60"), rc)
        r <- retry(function() {
          if (system2("bash", shQuote(c(file.path(x, d, "download_dependencies.sh"), tp)), stdout = tpl, stderr = tpl,
                      env = paste0("WGETRC=", rc)) != 0)
            stop("arrow's download_dependencies.sh failed (", tpl, ")")
        }, fetch_tries, fetch_wait)
        !inherits(r, "error")
      }
      unlink(x, recursive = TRUE)
      if (ok) writeLines(av, file.path(tp, "arrow-version")) else {
        unlink(tp, recursive = TRUE)
        failed <- c(failed, paste0("arrow ", av, "'s third-party sources"))
      }
    }
  message(sprintf("stress fetch: %s: %d sources, %d downloaded, %d failed%s; arrow third-party: %s", cache, length(want),
                  length(miss) - sum(failed %in% want), length(failed),
                  if (length(failed)) paste0(" (", paste(failed, collapse = " "), ")") else "",
                  if (dir.exists(tp)) av else "none"))
  quit(status = if (length(failed)) 1 else 0)
}
if (identical(fetch, "get")) fetch_get()

# A run whose targets are all local rows (stress/local/<p>, no CRAN
# dependencies) reads no repository index, so it also runs offline
# (b15-release R-D69): an empty index with the usual columns.
all_local <- all(vapply(rows$tags, function(t) "local" %in% on_os(t, !is.null(fetch)), NA))
local_names <- rows$name[vapply(rows$tags, function(t) "local" %in% on_os(t, !is.null(fetch)), NA)]
base <- rownames(installed.packages(lib.loc = .Library, priority = "base"))
hard <- c("Depends", "Imports", "LinkingTo")
# the install order from an index: dependencies first, variants' own
# packages after their dependencies; need: every source the run installs
resolve <- function(db) {
  have_db <- intersect(unique(rows$name), rownames(db))
  closure <- unique(c(rows$name, unlist(tools::package_dependencies(have_db, db = db, which = hard, recursive = TRUE))))
  direct <- tools::package_dependencies(intersect(closure, rownames(db)), db = db, which = hard)
  plan <- seen <- character()
  visit <- function(p) {                                       # dependencies first
    if (p %in% seen || p %in% base) return(invisible())
    seen <<- c(seen, p)
    for (d in direct[[p]]) visit(d)
    plan <<- c(plan, p)
  }
  for (i in seq_len(nrow(rows))) {
    if (nzchar(rows$variant[i])) for (d in direct[[rows$name[i]]]) visit(d) else visit(rows$name[i])
  }
  list(plan = plan, need = setdiff(closure, c(base, local_names)))
}
# The index: with a cache that holds every source the run needs, the
# cache's alone (no network); else the cache's and the network's, the
# cache first (R keeps the newest version, the first of equals). --fetch
# reads the network's for every OS (no OS_type filter). A run of local
# rows only reads none (b16 review 1 #10b).
index_from <- if (all_local) "none" else "network"
db <- if (all_local) available.packages(contriburl = character()) else if (!is.null(fetch))
  retry(function() suppressWarnings(available.packages(filters = c("R_version", "duplicates")))) else {
  dc <- if (cache_ok) tryCatch(suppressWarnings(available.packages(repos = cache_url)), error = function(e) NULL)
  if (!is.null(dc) && all(resolve(dc)$need %in% rownames(dc))) {
    index_from <- "cache"
    dc
  } else {
    if (cache_ok) {
      options(repos = c(cache = cache_url, repos_net))
      index_from <- "cache and network"
    }
    retry(function() suppressWarnings(available.packages()))
  }
}
plan <- character()
if (!inherits(db, "error")) {
  rs <- resolve(db)
  plan <- rs$plan
}
# --fetch, --fetch=plan: the sources of the plan, every OS's, into
# manifest.tsv (plan adds to it: stress.yaml's fetch job runs it once
# per list); its sha256 is the cache's key in CI (b16 T6, B16-D26)
if (!is.null(fetch)) {
  if (inherits(db, "error")) stop("cannot read the repositories: ", conditionMessage(db), call. = FALSE)
  # unreachable repositories give an empty index with warnings
  if (!nrow(db)) stop("cannot read the repositories: no package in their indexes", call. = FALSE)
  mf <- file.path(cache, "manifest.tsv")
  n <- intersect(rs$need, rownames(db))
  m <- data.frame(package = n, version = unname(db[n, "Version"]), repository = unname(db[n, "Repository"]))
  if (identical(fetch, "plan") && file.exists(mf)) m <- rbind(read.delim(mf, colClasses = "character"), m)
  m <- unique(m)
  m <- m[order(m$package, m$version, method = "radix"), ]
  write.table(m, mf, sep = "\t", quote = FALSE, row.names = FALSE)
  message(sprintf("stress fetch: %d sources in %s (%s, %s; Bioconductor %s)", nrow(m), mf, basename(tsv), cran_url, bioc))
  if (isTRUE(fetch)) fetch_get()
  quit(status = 0)
}
items <- rbind(data.frame(package = plan, name = plan, variant = rep("", length(plan)), stringsAsFactors = FALSE),
               rows[nzchar(rows$variant), c("package", "name", "variant")])   # variants last
items$target <- items$package %in% rows$package
# the sysdeps of every row the run installs: the selected rows, and the
# rows among their dependencies (sf installs units and s2, whose rows need
# udunits2, cmake and openssl), as the stress env holds them all
inst <- tab[tab$package %in% c(rows$package, items$package), ]
inst <- inst[vapply(inst$oses, on_this, NA), ]
needed <- sort(unique(unlist(lapply(inst$sysdeps, on_os))))
# under the switch the zig-* libraries are not used (b16 T9)
if (envlibs) needed <- needed[!startsWith(needed, "zig-")]
if (flag("sysdeps")) { writeLines(needed); quit(status = 0) }
if (flag("list")) {
  if (inherits(db, "error")) stop("cannot read the repositories: ", conditionMessage(db), call. = FALSE)
  items$group <- rows$group[match(items$package, rows$package)]
  items$group[is.na(items$group)] <- "(dependency)"
  print(items[, c("package", "group", "variant")], row.names = FALSE)
  r <- getOption("repos")
  message("repositories: ", paste(names(r), r, sep = " ", collapse = ", "), "; index: ", index_from)
  quit(status = 0)
}

# --- the libraries env's platform --------------------------------------------
# The tree's libraries env (R_ZIG_EXTRA_ENV, the stress env; with --conda
# also the list of what that env's platform has) or the conda env R is in.
# Its platform must be this R's: pixi installs an env whose platforms lack
# the runner's for another one, under emulation (win-64 on win-arm64), and
# that env's zig then compiled every package for x64 against an arm64 R
# (stress run 43773932212, chore-release-11 PLAN.md finding 26).
libs <- if (dist == "conda") root else Sys.getenv("R_ZIG_EXTRA_ENV")
if (nzchar(libs) && dir.exists(libs) && !is.na(subdir)) {
  es <- env_subdir(libs)
  if (!is.na(es) && es != subdir)
    stop("the libraries env ", libs, " is ", es, ", this R is ", subdir, " (", os, " ", arch, "): pixi installed the env ",
         "for another platform (emulation); give its feature ", subdir, " in pixi.toml", call. = FALSE)
}

# --- the run directory ----------------------------------------------------------
stamp <- format(Sys.time(), "%Y%m%d-%H%M%S")
out <- opt("out", file.path("build", "stress", paste(os, arch, if (is.null(conda)) dist else "conda", stamp, sep = "-")))
if (isTRUE(out)) stop("--out needs a directory", call. = FALSE)
dir.create(out, recursive = TRUE, showWarnings = FALSE)
out <- normalizePath(out, winslash = "/")
lib <- file.path(out, "lib")
if (!flag("resume") && length(list.files(lib))) stop(lib, " is not empty: use --resume or another --out", call. = FALSE)
# --build (b16 T5): the binary packages, outside the library
bin <- opt("build")
if (!is.null(bin)) {
  bin <- if (isTRUE(bin)) file.path(out, "bin") else bin
  dir.create(bin, recursive = TRUE, showWarnings = FALSE)
  bin <- normalizePath(bin, winslash = "/")
}

# --- the classifier --------------------------------------------------------------
# The class is a suggestion from the failing part of the log; a person
# decides (README). First match wins. toolchain has rzig build's own
# failures, not the line that follows every failed compile (tier 1's
# `<source> failed (N): <command>`, tier 2's `zig build failed (N)`): the
# compiler's lines above it decide, as under make [tests-T4];
# and the install preflight's stops (patch 0009): after rzig's 127, in
# build 8's words (as universe's packages print it until phase 4) and
# today's [tests-T11]; after any other status, "this package cannot be
# built (see above)" (PHASE4 open point J a), which classify sends to
# package for a src/build.zig make cannot build.
# abi's "error: <name>: unrecognized file extension": a bare library name,
# no path and no extension, is MSVC link syntax from a conda .pc file
# (win-64 gdal.pc: `-LIBPATH:<dir> gdal`), as -LIBPATH: and /W3 are; the
# link line with -LIBPATH: comes before the error, outside the text read
# (gdalraster, stress run 43773932212, 2026-11-15). A path that zig cannot
# read stays toolchain (V8's ../.deps/v8_monolith).
patterns <- c(
  network   = "cannot open URL|cannot open the connection to '?https?:|Could not resolve host|Failed to connect|Connection (timed out|refused|reset)|Temporary failure in name resolution|status was '[45][0-9][0-9]|HTTP (error|status) [45][0-9][0-9]|HTTP/[0-9.]+ [45][0-9][0-9]|Timeout of [0-9]+ seconds was reached|curl: \\([0-9]+\\)|download (failed|error)|SSL connect error",
  resource  = "No space left on device|[Cc]annot allocate memory|[Oo]ut of memory|std::bad_alloc|Killed signal terminated|virtual memory exhausted|OutOfMemory",
  abi       = "(undefined (symbol|reference)|[Ss]ymbol not found)[^\n]*(__cxx11|B5cxx11|St3__1|std::__1|__cxa_|__gxx_personality|_Unwind_|\\?[A-Za-z_][A-Za-z0-9_@?$]*@@)|undefined symbol: _Z|could not open 'lib(MSVCRT|OLDNAMES|LIBCMT|msvcprt)\\.a'|-LIBPATH:|Windows Kits/10/Lib|/(W[0-4]|bigobj|wd[0-9]+): unrecognized file extension|(^|\\s)error: [A-Za-z][A-Za-z0-9_+-]*: unrecognized file extension",
  toolchain = "unknown CPU: '|unrecognized file extension|Could NOT find Threads|thread [0-9]+ panic: |/bin/R(term\\.exe|script\\.exe)?: No such file or directory|is not a full path to an existing compiler tool|windres: command not found|Building for: NMake Makefiles|make: invalid option -- \\?|ar(\\.exe)?: [^ ]+\\.o: No such file or directory|unsupported linker arg: |-Werror,-Wdate-time|version script assignment of '[^']+' to symbol '[^']+' failed: symbol not defined|rzig: |(zig-cc|zig-cxx|zig-fc|zig-ar|zig-ranlib): (cannot |waiting for |could not |no flang|warning: no |warning: R_ZIG_EXTRA_ENV)|rzig build: (no zig|cannot |waiting for zig build)|R_HOME/share/zig/rpkg is not installed|r-zig toolchain (is|\\(compiled code or a configure script\\), which is) (incomplete|not installed)|this package cannot be built \\(see above\\)|zig: error|error: unable to (spawn|create|open|load|parse|emit)|LLVM ERROR|PLEASE submit a bug report|unknown target CPU|unsupported option|unsupported argument '[^']*' to option '|unknown argument|compiler cannot create executables|relocation R_[A-Z0-9_]+ .*against|(undefined (symbol|reference)|[Ss]ymbol not found)[^\n]*(__(u)?(div|mod|mul)ti3|___chkstk_ms|__extend|__trunc|__emutls|__guard_(dispatch|check)_icall|__clear_cache)|invalid symbol index in addrsig section",
  crash     = "\\*\\*\\* caught (segfault|bus error|illegal operation) \\*\\*\\*|R is aborting now|An irrecoverable exception occurred",
  upstream  = "Library not loaded: (/opt/homebrew|/usr/local/(opt|Cellar))/|(system library '|cannot find -l|library not found for -l|unable to find library -l)(debug|optimized)\\b|[Tt]he specified procedure could not be found|failed to solve the environment|Cannot solve the request|[Cc]ould not solve for environment specs",
  sysdep    = "(?m)r-zig: package '[^']+' wants a prebuilt library|which zig-[a-z0-9-]+ provides and this R does not find|configure: error|was not found in the pkg-config search path|No package '[^']+' found|fatal error: '?[^ ']+\\.h(pp|xx)?'?( file)? not found|\\.h: No such file|cannot find -l|unable to find (dynamic |static )?system library|library not found for -l|command not found|: not found$|[Cc][Mm]ake.*not found|Could NOT find|The '(rustc|cargo)' (compiler|command) was not found on the PATH")
# sysdep's first two: no-downloads (patch 0029's download.file refusal,
# Makevars.site's missing zig-* module), a library r-zig does not have
# rather than a network failure. Its last: rextendr's msrv.R check
# (clarabel, polyglotSQL) when rustc or cargo is not on PATH, which on
# Windows the stress env has none of (Rust rows there take --rust): a
# missing tool, not the package's code (build 20, build 19's win-64
# tier); with --rust their expect is `?` (below, where rec$expect is set)
# a log's lines as valid UTF-8: one stray byte would stop trimws() and grep()
read_log <- function(log) iconv(tryCatch(readLines(log, warn = FALSE), error = function(e) character()), "", "UTF-8", sub = "?")
first_error <- function(log, after = NULL) {
  x <- read_log(log)
  if (length(after)) x <- tail(x, length(x) - match(after, trimws(x), 0))   # only what came after this line
  strong <- grep("(^|[^A-Za-z])(error|Error|ERROR)(:| in | at |\\[)|undefined (symbol|reference)|[Ss]ymbol not found|cannot find -l|library not found for -l|unable to find (dynamic |static )?system library|Killed signal|No space left|\\*\\*\\* caught [a-z ]+ \\*\\*\\*|thread [0-9]+ panic: |syntax error near unexpected token|windres: command not found|/bin/R(term\\.exe|script\\.exe)?: No such file or directory|ar(\\.exe)?: [^ ]+\\.o: No such file or directory", x)
  weak <- grep("not found|timed out|[Ff]ailed", x)
  hit <- c(strong, weak)[1]
  from <- if (!is.na(hit)) hit else max(1, length(x) - 40)
  line <- if (!is.na(hit)) x[hit] else tail(c("", x[nzchar(trimws(x))]), 1)
  # a load test's "package or namespace load failed" names the symbol (the
  # library, Windows' reason) two lines on
  sym <- grep("undefined symbol: |[Ss]ymbol not found: |Library not loaded: |LoadLibrary failure: ", x)
  sym <- sym[!is.na(hit) & sym > hit & sym <= hit + 3]
  if (length(sym)) line <- sub(".*(undefined symbol: |[Ss]ymbol not found: |Library not loaded: |LoadLibrary failure: )", "\\1", x[sym[1]])
  # no-downloads' refusal (patch 0029's download.file, rzig as curl) comes
  # before the configure's own failure line, which names no cause
  # (redland's anticonf on macOS: "ERROR: configuration failed", build
  # 21's gate): the failing part starts at the refusal, the line shown is
  # it, and classify reads it (sysdep: a library r-zig does not have)
  ref <- grep("r-zig: package '[^']+' wants a prebuilt library", x)
  if (!is.na(hit) && length(ref) && ref[1] < hit) {
    line <- x[ref[1]]
    from <- min(from, ref[1])
  }
  # the install preflight's stops (patch 0009) point "see above": the line
  # is rzig's last one above it, which names what is missing (zig-cc: on
  # every OS, also run as gcc.exe), not the stop itself; the 127 stop's
  # words differ between builds, its end does not [tests-T11]. After any
  # other status the stop is "this package cannot be built (see above)"
  # (PHASE4 open point J a). For a src/build.zig package make cannot build
  # it is the line with rzig's reason, which the line "the r-zig toolchain
  # is complete" follows. The failing part then starts at rzig's line,
  # which classify reads too [code-6]
  if (!is.na(hit) && (grepl("r-zig toolchain", x[hit], fixed = TRUE) && grepl("incomplete (see above)", x[hit], fixed = TRUE) ||
                      grepl("this package cannot be built (see above)", x[hit], fixed = TRUE))) {
    z <- grep("^zig-cc: ", x[seq_len(hit - 1)])
    c1 <- z[grepl("src/build.zig cannot be built by make: ", x[z], fixed = TRUE)]
    if (length(c1)) z <- c1
    if (length(z)) {
      line <- x[tail(z, 1)]
      from <- min(from, tail(z, 1))
    }
  }
  # classify on the failing part only: a benign line earlier in the log
  # (a download that was retried, a configure probe) must not decide it
  list(line = substr(trimws(line), 1, 240), text = paste(x[from:max(from, length(x))], collapse = "\n"))
}
classify <- function(text) {
  # a src/build.zig package make cannot build (rzig's line, from the hook
  # or the preflight, whose stop after it says the package cannot be
  # built): the package's own or a site's settings, not the toolchain
  # [code-6]. Any other preflight stop matches toolchain's pattern
  if (grepl("src/build.zig cannot be built by make: ", text, fixed = TRUE)) return("package")
  for (k in names(patterns)) if (grepl(patterns[[k]], text, perl = TRUE)) return(k)
  "package"
}

# --- --conda: make the env, then run this script again with its R ---------------
ws <- file.path(out, "conda")
ws_env <- file.path(ws, ".pixi", "envs", "default")
in_ws <- dist == "conda" && dir.exists(ws_env) && tolower(normalizePath(ws_env, winslash = "/")) == tolower(root)
if (!is.null(conda) && !in_ws) {
  channel <- if (isTRUE(conda) || identical(conda, "local")) file.path(repo, "dist", "conda") else
    if (identical(conda, "universe")) "https://prefix.dev/universe" else conda
  if (!grepl("^[a-z]+://", channel)) {
    if (!dir.exists(channel)) stop("no conda channel at ", channel, ": run `pixi run -e pkg conda-package`, or use --conda=universe", call. = FALSE)
    channel <- normalizePath(channel, winslash = "/")
  }
  # universe before conda-forge, as pixi.toml and README: under strict
  # channel priority flang-rt-zig's llvm-openmp (zig_*) is only visible
  # when universe comes first (2026-11-12, chore-release-11 PLAN.md)
  # (libs-zig-pixi's zig-* packages are on universe too)
  channels <- unique(c(if (channel != "https://prefix.dev/universe") channel, "https://prefix.dev/universe", "conda-forge"))
  if (is.na(subdir)) stop("no conda subdir for ", os, " ", arch, call. = FALSE)
  # the installed rows' sysdeps only, as a user installs what they need: a
  # conflict in one row's libraries then does not block the other rows.
  # Not those the stress env lacks on this platform: pixi.toml leaves out
  # what conda-forge has no build of for it (win-arm64: glpk, libgdal-core,
  # ...), which would fail the whole solve; the run with the conda env's R
  # reports them as sysdeps missing from the env, as the tree's run does.
  # Only when the libraries env is the stress env: another env does not
  # say what conda-forge has for the platform, so all sysdeps stay.
  # zig-* packages stay whatever the stress env has: they come from
  # universe, which this env lists, and the stress env has them on every
  # OS (pixi.toml; linux and macOS since wave 19, W19-ZL)
  absent <- if (nzchar(libs) && dir.exists(libs) && basename(libs) == "stress") setdiff(needed, env_pkgs(libs)) else character()
  absent <- absent[!startsWith(absent, "zig-")]
  if (length(absent)) message("stress: not in the stress env (", libs, ") for ", subdir, ", so not in the conda env: ",
                              paste(absent, collapse = " "))
  deps <- unique(c("r-zig", "r-zig-toolchain", "pkg-config",
                   setdiff(needed, absent)))
  q <- function(x) paste0("\"", x, "\"", collapse = ", ")
  # a sysdep's spec, as pixi.toml's stress feature has it: go's nocgo
  # builds (the cgo builds bring conda's gcc runtime libraries, on win-64
  # a shared libstdc++; b15-stress F33); any version of the others
  spec <- c(go = "{ version = \"*\", build = \"nocgo*\" }")
  for (d in c(ws, file.path(out, "logs"))) dir.create(d, showWarnings = FALSE)
  writeLines(c("# written by stress/stress.R --conda", "[workspace]", "name = \"stress-conda\"",
               sprintf("channels = [%s]", q(channels)), sprintf("platforms = [%s]", q(subdir)), "",
               "[dependencies]", sprintf("%s = %s", deps, ifelse(deps %in% names(spec), spec[deps], "\"*\""))),
             file.path(ws, "pixi.toml"))
  pixi <- Sys.getenv("PIXI_EXE", Sys.which("pixi"))
  if (!nzchar(pixi)) stop("--conda needs pixi on PATH", call. = FALSE)
  # the caller's own pixi workspace (pixi run -e stress) must not leak in
  Sys.unsetenv(c("PIXI_PROJECT_MANIFEST", "PIXI_PROJECT_ROOT", "PIXI_PROJECT_NAME", "PIXI_PROJECT_VERSION",
                 "PIXI_ENVIRONMENT_NAME", "PIXI_ENVIRONMENT_PLATFORMS", "PIXI_IN_SHELL", "PIXI_PROMPT", "R_ZIG_EXTRA_ENV"))
  # nor what this R's etc/Renviron set for itself (its CA bundle and its
  # CMake toolchain file): the conda R keeps a value that is set, and its
  # children would use this R's files, not its own. Rust's lines need no
  # unset: R's reader sets them whatever the environment holds (b15-langs
  # Q1 A), so the conda R's name its own rzig (b15-stress F32 is moot)
  mine <- c("CMAKE_TOOLCHAIN_FILE", "R_ZIG_CMAKE_TOOLCHAIN_FILE", "R_ZIG_CA_BUNDLE")
  Sys.unsetenv(mine[startsWith(chartr("\\", "/", Sys.getenv(mine)), paste0(rhome, "/"))])
  # nor any variable that names the caller's conda env (its activation's:
  # CONDA_PREFIX, PKG_CONFIG_PATH, a package's own), PATH excepted, which
  # pixi run puts the new env first on: a row's configure took the
  # caller's libraries from them (K2, s2 on win-64)
  cp <- chartr("\\", "/", Sys.getenv("CONDA_PREFIX"))
  if (nzchar(cp)) {
    e <- Sys.getenv()
    Sys.unsetenv(setdiff(names(e)[grepl(cp, chartr("\\", "/", e), fixed = TRUE)], c("PATH", "Path")))
  }
  Sys.setenv(STRESS_CHANNEL = channel)
  mf <- shQuote(file.path(ws, "pixi.toml"))
  elog <- file.path(out, "logs", "conda-env.log")
  message("stress: making the conda env in ", ws, " (", paste(channels, collapse = ", "), ")")
  st <- system2(pixi, c("install", "--manifest-path", mf), stdout = elog, stderr = elog)
  if (st != 0) {
    # a result too (the realistic target cannot be installed): report it
    why <- grep("[[:alnum:]]", readLines(elog, warn = FALSE), value = TRUE)
    msg <- sprintf("pixi install failed (%s) for r-zig + r-zig-toolchain + %s from %s",
                   st, paste(setdiff(needed, absent), collapse = " "), paste(channels, collapse = ", "))
    cls <- classify(first_error(elog)$text)                   # upstream: the channels' packages conflict (U4)
    md <- c(sprintf("## r-zig stress: %s %s, conda", os, arch), "", sprintf("**The conda env could not be made** (class %s): %s.", cls, msg),
            "", "Its log (`logs/conda-env.log`) ends:", "", "```", tail(why, 40), "```")
    writeLines(md, file.path(out, "report.md"))
    writeLines(js(list(info = list(os = os, arch = arch, dist = "conda", channel = channel, out = out,
                                   args = paste(argv, collapse = " "), finished = TRUE, error = msg, class = cls),
                       results = data.frame())), file.path(out, "report.json"))
    if (nzchar(Sys.getenv("GITHUB_STEP_SUMMARY"))) cat(md, file = Sys.getenv("GITHUB_STEP_SUMMARY"), sep = "\n", append = TRUE)
    writeLines(md)
    quit(status = 2)
  }
  # win-64 has R's programs in bin/x64, win-arm64 in bin
  rscript <- if (win) Filter(file.exists, file.path(ws_env, "Library/lib/R/bin", c("x64/Rscript.exe", "Rscript.exe")))[1] else file.path(ws_env, "bin/Rscript")
  args <- c(grep("^--out(=|$)", argv, value = TRUE, invert = TRUE), paste0("--out=", out))
  st <- system2(pixi, c("run", "--manifest-path", mf, shQuote(rscript), shQuote(script), shQuote(args)))
  quit(status = st)
}

# --- the libraries env, and the children's environment ----------------------
if (dist == "conda") Sys.unsetenv("R_ZIG_EXTRA_ENV")          # rzig finds R's own env itself
sysroot <- if (dist == "conda") root else Sys.getenv("R_ZIG_EXTRA_ENV")
if (nzchar(sysroot) && dir.exists(sysroot)) sysroot <- normalizePath(sysroot, winslash = "/") else {
  message("warning: no libraries env (R_ZIG_EXTRA_ENV): rows with sysdeps will fail")
  sysroot <- ""
}
envdir <- if (win && nzchar(sysroot)) file.path(sysroot, "Library") else sysroot
meta <- function(pattern) sub("\\.json$", "", list.files(file.path(sysroot, "conda-meta"), pattern))
have <- env_pkgs(sysroot)
sysdeps_missing <- if (nzchar(sysroot)) setdiff(needed, have) else needed
# unix: a zig-* sysdep the env has no conda-meta record of is no failure:
# the conda library the row also names is used, as through build 15 (b16
# T9); listed apart. An env whose zig-libs/<triple> holds files without
# records (libs' local packages copied in, a dev run) links from them
# where they have the library: the zig-libs column's -l list says which
# (review 2 finding 7)
zig_fallback <- if (!win) sysdeps_missing[startsWith(sysdeps_missing, "zig-")] else character()
sysdeps_missing <- setdiff(sysdeps_missing, zig_fallback)
zig_unrecorded <- !win && !envlibs && nzchar(envdir) && length(list.files(file.path(envdir, "zig-libs", zig_triple, "lib"))) > 0
zig_fallback_says <- if (zig_unrecorded) sprintf("no conda-meta record; zig-libs/%s holds files without records, which the rows link where they have the library, else conda's", zig_triple) else
  "not in the env: conda's libraries used"
if (length(sysdeps_missing)) message("warning: sysdeps not in the env: ", paste(sysdeps_missing, collapse = " "))
if (length(zig_fallback)) message("stress: zig-* sysdeps (", zig_fallback_says, "): ", paste(zig_fallback, collapse = " "))

for (d in c("lib", "logs", "smoke", "src", "tmp")) dir.create(file.path(out, d), showWarnings = FALSE)
jobs <- Sys.getenv("STRESS_JOBS")                              # empty counts as unset (CI passes an empty input)
jobs <- as.integer(opt("jobs", if (nzchar(jobs)) jobs else min(parallel::detectCores(), 8L, na.rm = TRUE)))
if (is.na(jobs) || jobs < 1) stop("--jobs needs a positive number", call. = FALSE)
git <- Sys.which("git")
commit <- Sys.getenv("GITHUB_SHA")
if (!nzchar(commit) && nzchar(git)) commit <- tryCatch({
  sha <- system2(git, c("-C", shQuote(repo), "rev-parse", "HEAD"), stdout = TRUE, stderr = FALSE)[1]
  dirty <- system2(git, c("-C", shQuote(repo), "status", "--porcelain", "--untracked-files=no"), stdout = TRUE, stderr = FALSE)
  paste0(sha, if (length(dirty)) " (modified)" else "")
}, error = function(e) "", warning = function(w) "")
empty <- file.path(out, "empty"); invisible(file.create(empty))
tmp <- file.path(out, "tmp")
Sys.setenv(
  R_LIBS = lib, R_LIBS_USER = lib, R_LIBS_SITE = lib,           # nothing from other libraries
  R_MAKEVARS_USER = empty, R_ENVIRON_USER = empty, R_PROFILE_USER = empty,
  MAKEFLAGS = paste0("-j", jobs), CMAKE_BUILD_PARALLEL_LEVEL = jobs,
  TMPDIR = tmp, NOT_CRAN = "", R_INSTALL_STAGED = "true")
if (win) Sys.setenv(TMP = tmp, TEMP = tmp)
# cargo's linker and cc-rs's compilers are R's whatever the libraries
# env's activation set (conda-forge rust's CARGO_TARGET_<T>_LINKER, conda's
# gcc on linux): R's etc/Renviron replaces them (b15-langs Q1 A), so the
# Rust rows test what R gives a user's cargo with nothing unset here
# zig caches every object it compiles: in the run directory, whatever the
# caller set (as scripts/env.sh does for the build). --resume reuses it.
# ZIG_LOCAL_CACHE_DIR is the same directory: without it zig cc looks up
# from the package's build directory for a build.zig and, as the run
# directory is in this checkout by default, makes a .zig-cache next to
# r-zig's own build.zig (N6). A user's install has no build.zig above it,
# so zig cc's local cache is its global one there too. Tier 2's zig build
# takes ZIG_LOCAL_CACHE_DIR as --cache-dir (pkgbuild.zig), so its cache is
# the run's as well, not one per build root (N3); tier 1 runs no zig build.
Sys.setenv(ZIG_GLOBAL_CACHE_DIR = file.path(out, "zig-cache"),
           ZIG_LOCAL_CACHE_DIR = file.path(out, "zig-cache"))
# cargo's home in the run directory as well, whatever the caller set: the
# crates the rows tagged rustup fetch from crates.io (svtpl's savvy, syn)
# and cargo's .global-cache go there, not to the user's ~/.cargo, which
# the run would otherwise grow. --resume reuses it. A package that sets
# its own CARGO_HOME in its Makevars (tok's src/.cargo) keeps it.
Sys.setenv(CARGO_HOME = file.path(out, "cargo-home"))
# rzig's own cache is outside the run directory, where cache.zig puts it
# (an empty variable counts as unset; with no cache home, zig's global
# cache). The run removes at its end what it added there (V8's archive
# copy on macOS), never an older entry.
cache_home <- c(Sys.getenv("XDG_CACHE_HOME"), if (win) Sys.getenv("LOCALAPPDATA"),
                if (nzchar(Sys.getenv("HOME"))) file.path(Sys.getenv("HOME"), ".cache"), Sys.getenv("ZIG_GLOBAL_CACHE_DIR"))
rzig_cache <- file.path(chartr("\\", "/", cache_home[nzchar(cache_home)][1]), "r-zig")
rzig_cache_had <- dir.exists(rzig_cache)
rzig_cache_old <- list.files(rzig_cache, all.files = TRUE, no.. = TRUE)
# zig-libs: the env's libs-zig-pixi zig-* static libraries (rzig's
# environment.zig puts them first; Rcmd_environ R_ZIG_LIBS). R_TOOLS_SOFT,
# Rtools' place for libraries (sf, terra and gdalraster copy its share/gdal
# and share/proj): zig-libs when there, so the PROJ and GDAL data match
# zig-proj's and zig-gdal's libraries, else the env's Library. A tree's
# Rcmd_environ knows only R's own env's zig-libs, not R_ZIG_EXTRA_ENV's:
# here that env's .pc files go first on PKG_CONFIG_PATH and PKG_CONFIG_LIBDIR
# unix (b16 T9): the env's <env>/zig-libs/<triple>, unless the switch;
# R's own tree's are its Rcmd_environ's (R_ZIG_LIBS)
zig_libs <- if (nzchar(envdir) && !envlibs) file.path(envdir, "zig-libs", zig_triple) else ""
if (!nzchar(zig_libs) || !dir.exists(zig_libs)) zig_libs <- ""
own_zig_libs <- file.path(if (win) file.path(root, "Library") else root, "zig-libs", zig_triple)
if (envlibs || !dir.exists(own_zig_libs)) own_zig_libs <- ""
if (win && nzchar(envdir)) Sys.setenv(R_TOOLS_SOFT = if (nzchar(zig_libs)) zig_libs else envdir)
# LOCAL_SOFT (jpeg's configure.win reads it): the env's zig-libs, as
# Rcmd_environ's default is R's own (b13-fixes). Only zig-libs: rzig turns
# its -I (Makeconf.win's LOCAL_CPPFLAGS) into -idirafter, which it does
# not for another directory (a MinGW sysroot such as Rtools45's would
# shadow zig's headers: feat-winarm-gaps finding 22)
if (nzchar(zig_libs) && win) Sys.setenv(LOCAL_SOFT = zig_libs)
if (nzchar(zig_libs) && dist == "tree" && !win) {
  # unix: R CMD's etc/Rcmd_environ puts R's own zig-libs' .pc files first
  # and keeps this order after them (":"); PKG_CONFIG_LIBDIR is
  # Rcmd_environ's (R's prefix and R_ZIG_EXTRA_ENV's, w18 M3), not set here
  pcp <- Sys.getenv("PKG_CONFIG_PATH")
  Sys.setenv(PKG_CONFIG_PATH = paste(c(file.path(zig_libs, "lib/pkgconfig"), if (nzchar(pcp)) pcp), collapse = ":"))
}
if (nzchar(zig_libs) && dist == "tree" && win) {
  pcp <- Sys.getenv("PKG_CONFIG_PATH")
  pcp <- if (nzchar(pcp)) strsplit(pcp, ";", fixed = TRUE)[[1]] else file.path(envdir, c("lib/pkgconfig", "share/pkgconfig"))
  zpc <- file.path(zig_libs, "lib/pkgconfig")
  Sys.setenv(PKG_CONFIG_PATH = paste(unique(c(zpc, pcp)), collapse = ";"),
             PKG_CONFIG_LIBDIR = paste(c(zpc, file.path(envdir, c("lib/pkgconfig", "share/pkgconfig"))), collapse = ";"))
}
if (flag("trace")) Sys.setenv(RZIG_TRACE = "1")
# CMake searches Homebrew whatever PATH says: its Platform/Darwin.cmake adds
# `brew --prefix`, or /opt/homebrew on arm64 when brew is not on PATH, before
# the env's prefix (round 2: arrow's libarrow linked /opt/homebrew/lib/libsnappy.a).
# A toolchain file from the environment (CMake >= 3.21) leaves Homebrew's
# prefixes out of every find_*; a package's own -DCMAKE_TOOLCHAIN_FILE wins.
# Only for a tree without its own: build 7 on ships etc/r-zig.cmake, which
# its etc/Renviron sets, and the run then tests that one.
if (os == "macos" && !flag("keep-path") && nzchar(sysroot) && !file.exists(file.path(rhome, "etc", "r-zig.cmake"))) {
  tc <- file.path(out, "no-homebrew.cmake")
  writeLines("set(CMAKE_SYSTEM_IGNORE_PREFIX_PATH /opt/homebrew /usr/local)", tc)
  Sys.setenv(CMAKE_TOOLCHAIN_FILE = tc)
}
# PATH: the libraries env's programs (cmake, pkg-config, make, zig, flang)
# first, then the OS's base directories, nothing else (no Homebrew, no
# Rtools or Strawberry gcc). On Linux and macOS this is scripts/env.sh's
# rule; env.sh keeps PATH on Windows, so the Windows list is this script's.
# Windows: the env's Library/usr/bin and Library/mingw-w64/bin (the
# repository scripts' m2 userland, pixi.toml's toolchain feature) stay off
# PATH, so the build tools (busybox-w32, GNU make, zip, pkgconf in
# R_HOME/bin/toolchain/usr/bin, which R puts first; b15 decision ND-D1)
# answer alone and a tool they lack fails its row, the env keeping cmake
# and the libraries (b15 ND-D1 e: no MSYS2 path for R's builds).
# zig-libs/<triple>/bin (protoc from zig-protobuf, for protolite): a
# tree's Rcmd_environ puts only its own env's zig-libs bin on R CMD's
# PATH, not the stress env's (R_ZIG_EXTRA_ENV); b14-rhtslib F28.
if (!flag("keep-path") && nzchar(sysroot)) Sys.setenv(PATH = paste(if (win) c(
  file.path(rhome, "bin/x64"), sysroot, if (nzchar(zig_libs)) file.path(zig_libs, "bin"),
  file.path(sysroot, c("Library/bin", "Scripts", "bin")),
  file.path(Sys.getenv("SystemRoot", "C:/Windows"), c("System32", ""))) else c(file.path(sysroot, "bin"), "/usr/bin", "/bin",
  if (nzchar(zig_libs)) file.path(zig_libs, "bin")),
  collapse = .Platform$path.sep))
# --rust's cargo and rustc before any other (the rows tagged rustup), and
# what it is, for the report
rust <- ""
if (!is.null(rust_bin)) {
  rust_bin <- normalizePath(rust_bin, winslash = "/", mustWork = TRUE)
  Sys.setenv(PATH = paste(c(rust_bin, Sys.getenv("PATH")), collapse = .Platform$path.sep))
  vv <- tryCatch(suppressWarnings(system2(file.path(rust_bin, "rustc"), "-vV", stdout = TRUE, stderr = FALSE)), error = function(e) character())
  rust <- paste(c(sub("^release: ", "rustc ", grep("^release: ", vv, value = TRUE)), sub("^host: ", "host ", grep("^host: ", vv, value = TRUE))), collapse = ", ")
}
# R's C compiler (rzig), and the zig it runs: find_zig.zig's order
# (ZIG_BIN, R_ZIG_TOOLCHAIN_ENV's, the compilers group's, R's env's, PATH),
# from rzig's dry run (RZIG_PRINT_ARGV: the command, one word per line, the
# zig first: one path, or find_zig's `python3 -m ziglang`, three words).
# Both zigs are 0.17.1, so the report names the binary (b15-stress ST10,
# F34). Without an answer: ZIG_BIN, else the zig on PATH.
cc <- tryCatch(system2(file.path(R.home("bin"), "R"), c("CMD", "config", "--no-user-files", "CC"), stdout = TRUE)[1],
               error = function(e) "")
cc_prog <- if (file.exists(cc)) cc else sub(" .*", "", cc)
zig <- local({
  prog <- cc_prog
  old <- Sys.getenv("RZIG_PRINT_ARGV", unset = NA)
  Sys.setenv(RZIG_PRINT_ARGV = "1")
  x <- tryCatch(suppressWarnings(system2(prog, "--version", stdout = TRUE, stderr = FALSE)), error = function(e) character())
  if (is.na(old)) Sys.unsetenv("RZIG_PRINT_ARGV") else Sys.setenv(RZIG_PRINT_ARGV = old)
  if (length(x) >= 3 && identical(x[2:3], c("-m", "ziglang"))) x[1:3] else
    if (length(x) && !is.na(x[1]) && nzchar(x[1])) x[1] else Sys.getenv("ZIG_BIN", Sys.which("zig"))
})
# what a package's build asks about R's platform, which Rust packages
# take their --target from (b15-langs F21, F27): R.version$arch,
# R_ARCH, Makeconf's WIN (Windows), R_COMPILED_BY and CC -dumpmachine
platform_facts <- local({
  mk <- file.path(R.home(), "etc", sub("^/", "", Sys.getenv("R_ARCH")), "Makeconf")
  w <- if (win && file.exists(mk)) sub("^WIN *= *", "", grep("^WIN *=", readLines(mk, warn = FALSE), value = TRUE)[1]) else NA
  dm <- tryCatch(suppressWarnings(system2(cc_prog, "-dumpmachine", stdout = TRUE, stderr = FALSE))[1], error = function(e) NA)
  sprintf("R arch `%s`, R_ARCH `%s`%s, R_COMPILED_BY `%s`, CC -dumpmachine `%s`", R.version$arch, Sys.getenv("R_ARCH"),
          if (win) sprintf(", WIN `%s`", w) else "", Sys.getenv("R_COMPILED_BY"), dm)
})
# the builder R CMD INSTALL takes (patch 0013), as the hook reads it
builder <- Sys.getenv("R_ZIG_PKG_BUILDER")
if (!nzchar(builder)) builder <- "auto"
info <- list(
  date = format(t_start, "%Y-%m-%d %H:%M %Z", tz = "UTC"), r = R.version.string, os = os, arch = arch, dist = dist,
  channel = Sys.getenv("STRESS_CHANNEL"), r_zig = paste(meta("^r-zig-(base|toolchain)-.*\\.json$"), collapse = " "),
  zig_libs = paste(c(own_zig_libs, zig_libs)[nzchar(c(own_zig_libs, zig_libs))], collapse = " "),
  envlibs = envlibs,
  zig_pkgs = paste(meta("^zig-[a-z].*\\.json$"), collapse = " "),
  r_home = rhome, libraries_env = sysroot, commit = commit, jobs = jobs, path = if (flag("keep-path")) "kept" else "narrowed",
  # what sh, make and the tools R's makefiles run are: r-zig's build
  # tools (Windows: busybox-w32, make, zip, pkgconf; elsewhere make and zip)
  build_tools = "r-zig",
  zig = if (nzchar(zig[1])) tryCatch(system2(zig[1], c(zig[-1], "version"), stdout = TRUE, stderr = FALSE)[1], error = function(e) "") else "",
  zig_path = paste(zig, collapse = " "),
  cc = cc,
  # the cmake a package's configure runs under R CMD: a tree's extras group
  # (R_HOME/bin/toolchain/cmake/bin, which R puts before this PATH's
  # entries, feat-extras-group) when it has one, else the env's
  # ("none" when there is none: command -v exits 1, system2 then returns
  # character(0) with a warning, not an error)
  cmake = local({
    x <- tryCatch(suppressWarnings(system2(file.path(R.home("bin"), "R"), c("CMD", "sh", "-c", shQuote("command -v cmake")),
                                           stdout = TRUE)), error = function(e) character())
    if (length(x) && !is.na(x[1]) && nzchar(x[1])) x[1] else "none"
  }),
  builder = builder,
  platform = platform_facts, rust = rust,
  sysdeps_missing = paste(sysdeps_missing, collapse = " "), tsv = tsv, out = out, rzig_cache = rzig_cache,
  rzig_cache_removed = "", libs_smoke = "", args = paste(argv, collapse = " "), minutes = 0, finished = FALSE,
  not_run = "", error = "",
  deadline = if (is.null(deadline)) "" else format(deadline, "%Y-%m-%d %H:%M:%S %Z", tz = "UTC"),
  # where the sources came from (b16 T5/T6): CRAN (--cran), this R's
  # Bioconductor, the cache (--cache) and the index's source; --build's
  # directory
  cran = cran_url, bioc = bioc, repos = paste(c(if (startsWith(index_from, "cache")) cache_url, repos_net), collapse = " "),
  cache = if (is.null(cache)) "" else cache, index = index_from, bin = if (is.null(bin)) "" else bin)
# --strict's network rows (build 20): a run tolerates up to this many
# targets that failed for the network after their tries (the hosted
# macOS runners' DNS and SSL outages outlast the 5 tries at times; runs
# 46824336896, 47328502384, 47328506721, 47471312904, 47471315907): 2,
# or 5% of the targets when that is more, unless --network-limit says
info$network_limit <- if (!is.null(net_limit)) as.integer(net_limit) else max(2L, as.integer(floor(0.05 * sum(items$target))))

# --- the report (written after every package, so a killed run keeps one) ------
# Each file whole or not at all: written beside itself, then renamed over
# the old one, so a run stopped at any moment (the job's timeout, a cancel
# or a crash) leaves the last complete report.json and report.md, and an
# upload while this R still runs (on linux and macOS a cancel stops the
# step's shell only) reads whole files. The name matches no upload
# pattern (report.*).
put <- function(x, f) {
  part <- file.path(dirname(f), paste0(".", basename(f), ".part"))
  writeLines(x, part)
  if (!suppressWarnings(file.rename(part, f))) { writeLines(x, f); unlink(part) }
}
results <- list()
# bin/MANIFEST.tsv (b16 T5, B16-D21): one row per binary package, with
# where and how it was built, for the just-works lane's channel
bins <- list()
write_manifest <- function() {
  m <- do.call(rbind, lapply(bins, function(b) as.data.frame(as.list(b), stringsAsFactors = FALSE)))
  m <- cbind(m, r = paste(R.version$major, R.version$minor, sep = "."), platform = R.version$platform, subdir = subdir,
             dist = dist, commit = commit, r_zig = info$r_zig, cran = cran_url, bioc = bioc, zig = info$zig)
  put(c(paste(names(m), collapse = "\t"), do.call(paste, c(lapply(m, function(x) gsub("[\t\r\n]", " ", x)), sep = "\t"))),
      file.path(bin, "MANIFEST.tsv"))
}
oks <- c("ok", "ok (serial)")                                # B16-D53: the serial retry's success is a status of its own
write_report <- function(final = FALSE) {
  info$minutes <- round(as.numeric(difftime(Sys.time(), t_start, units = "mins")), 1)
  info$finished <- final
  # a report written during the run names the items still to run, in
  # order: a run stopped there never finished them (b15-stress F35)
  left <- if (final) character() else items$package[seq_len(nrow(items)) > length(results)]
  info$not_run <- paste(left, collapse = " ")
  res <- if (length(results)) do.call(rbind, lapply(results, as.data.frame, stringsAsFactors = FALSE)) else
    data.frame(package = character(), role = character(), group = character(), status = character(), class = character(),
               expect = character(), minutes = numeric(), size_mb = numeric(), first_error = character(), zig_libs = character(),
               network = logical())
  ok <- res$status %in% oks                                   # "ok (serial)" is ok against the expect (B16-D53)
  res$unexpected <- res$role == "target" & res$expect != "?" &
    ifelse(res$expect == "ok", !ok, ok | sub("^fail-", "", res$expect) != res$class)
  # of those, the network rows (build 20): counted against
  # info$network_limit under --strict, not as unexpected
  res$network <- res$unexpected & res$network
  put(js(list(info = info, results = res)), file.path(out, "report.json"))
  tg <- res[res$role == "target", , drop = FALSE]
  deps <- res[res$role == "dependency", , drop = FALSE]
  count <- function(s) if (length(s)) paste(sprintf("%d %s", table(s), names(table(s))), collapse = ", ") else "none"
  md <- c(sprintf("## r-zig stress: %s %s, %s%s", os, arch, dist, if (final) "" else " (running)"), "",
          sprintf("%s. %s, commit %s. %s min, jobs %d, PATH %s.", info$date, info$r,
                  if (nzchar(commit)) sub("^([0-9a-f]{12})[0-9a-f]+", "\\1", commit) else "unknown",
                  info$minutes, jobs, info$path),
          sprintf("zig %s (`%s`); CC `%s`; cmake `%s`; libraries env `%s`%s.", info$zig, info$zig_path, info$cc, info$cmake, sysroot,
                  if (dist == "conda") sprintf(" (%s from %s)", info$r_zig, info$channel) else ""),
          # R_HOME names the tree stress.yaml built (b13-leftovers CI5)
          sprintf("Builder %s (R_ZIG_PKG_BUILDER); R_HOME `%s`.", builder, rhome),
          sprintf("%s%s.", info$platform, if (nzchar(info$rust)) sprintf("; Rust (--rust) %s", info$rust) else ""),
          if (win) "Build tools: r-zig (busybox-w32, GNU make, zip, pkgconf; no MSYS2 on PATH).",
          sprintf("zig-libs `%s` (%s)%s.", if (nzchar(info$zig_libs)) info$zig_libs else "none",
                  if (nzchar(info$zig_pkgs)) info$zig_pkgs else "no zig-* package",
                  if (envlibs) "; R_ZIG_ENV_LIBS on: the environment's libraries, as through build 15 (+envlibs expects)" else ""),
          if (length(zig_fallback)) sprintf("zig-* sysdeps (%s): %s.", zig_fallback_says, paste(zig_fallback, collapse = " ")),
          if (length(sysdeps_missing)) sprintf("Sysdeps missing from the env: %s.", info$sysdeps_missing),
          # b16 T5/T6: lines only for what a default run does not do
          if (tsv != default_tsv) sprintf("List `%s`.", tsv),
          if (cran_url != "https://cloud.r-project.org") sprintf("CRAN `%s` (--cran); Bioconductor %s.", cran_url, bioc),
          if (!is.null(cache)) {
            src <- if (!is.null(res$source)) res$source else character()
            sprintf("Sources (--cache `%s`): index %s; %d from the cache, %d downloaded, %d reused.", cache,
                    index_from, sum(src == "cache"), sum(src == "download"), sum(src == "reused"))
          },
          if (!is.null(bin)) {
            nb <- if (!is.null(res$binary)) res$binary else character()
            nf <- res$package[startsWith(nb, "failed")]
            sprintf("Binary packages (--build): %d in `%s` (MANIFEST.tsv)%s.", length(bins), bin,
                    if (length(nf)) sprintf("; not packed: %s", paste(nf, collapse = " ")) else "")
          },
          if (nzchar(info$rzig_cache_removed)) sprintf("The run added to rzig's cache `%s`, and removed at its end: %s.",
                                                       info$rzig_cache, info$rzig_cache_removed),
          if (nzchar(info$libs_smoke)) sprintf("libs smoke (`logs/libs-smoke.log`): %s.", info$libs_smoke),
          if (nzchar(info$error)) c("", sprintf("**The harness stopped: %s**", cell(info$error))), "",
          sprintf("Targets: %s. Unexpected (!): %d. Network (net): %d, --strict allows %d. Dependencies: %s.", count(tg$status),
                  sum(tg$unexpected & !tg$network), sum(tg$network), info$network_limit, count(deps$status)),
          if (length(left)) c("", sprintf("Still to run: %d of %d items, in order: %s.", length(left), nrow(items), info$not_run)),
          if (any(res$class == "deadline")) c("", sprintf("Not run (the deadline %s passed, --deadline): %d of %d items: %s.", info$deadline,
                                                         sum(res$class == "deadline"), nrow(items),
                                                         paste(res$package[res$class == "deadline"], collapse = " "))))
  # the zig-libs column on every OS (b16 T9: unix zig-libs)
  if (nrow(tg)) md <- c(md, "", "| package | group | status | class | expect | min | MB | zig-libs | first error |",
    "|---|---|---|---|---|---|---|---|---|",
    sprintf("| %s%s | %s | %s | %s | %s | %s | %s | %s | %s |", tg$package, ifelse(tg$network, " (net)", ifelse(tg$unexpected, " (!)", "")),
            tg$group, tg$status, tg$class, tg$expect, tg$minutes, ifelse(is.na(tg$size_mb), "", tg$size_mb),
            cell(tg$zig_libs), cell(tg$first_error)))
  # the network rows on their own (build 20): --strict fails on more
  # than info$network_limit of them, and on any (!) row
  nt <- tg[tg$network, , drop = FALSE]
  if (nrow(nt)) md <- c(md, "", sprintf("Network failures after their tries: %d, --strict allows %d (--network-limit)%s.",
                                        nrow(nt), info$network_limit, if (nrow(nt) > info$network_limit) ", so a strict run fails" else ""),
    "", "| package | group | status | first error |", "|---|---|---|---|",
    sprintf("| %s | %s | %s | %s |", nt$package, nt$group, nt$status, cell(nt$first_error)))
  bad <- deps[!deps$status %in% oks, , drop = FALSE]
  if (nrow(bad)) md <- c(md, "", "Dependencies that failed:", "",
    sprintf("- %s: %s, %s: %s", bad$package, bad$status, bad$class, cell(bad$first_error)))
  md <- c(md, "", paste("Logs: `logs/<package>.log` (install) and `logs/<package>-smoke.log` in the run directory;",
                         "after the serial retry `logs/<package>-parallel.log` (the -jN install of an \"ok (serial)\" row)",
                         "or `logs/<package>-serial.log` (a retry that failed too); `logs/<package>-build.log` a failed",
                         "--build packing, `logs/<package>-attempt<n>.log` a network failure's earlier tries."))
  put(md, file.path(out, "report.md"))
  if (final && nzchar(Sys.getenv("GITHUB_STEP_SUMMARY"))) cat(md, file = Sys.getenv("GITHUB_STEP_SUMMARY"), sep = "\n", append = TRUE)
  invisible(res)
}
harness_error <- function(msg) {
  info$error <<- msg
  write_report(final = TRUE)
  message("stress: ", msg, "\nreport: ", file.path(out, "report.md"))
  quit(status = 2)
}
if (inherits(db, "error")) harness_error(paste("cannot read the repositories:", conditionMessage(db)))

# --- one child process per step -------------------------------------------------
run <- function(args, log, minutes, env = character(), wd = NULL) {
  if (!is.null(wd)) { owd <- setwd(wd); on.exit(setwd(owd), add = TRUE) }   # --build writes into R CMD INSTALL's cwd
  old <- Sys.getenv(names(env), unset = NA, names = TRUE)
  if (any(!is.na(env))) do.call(Sys.setenv, as.list(env[!is.na(env)]))   # NA: unset (B16-D53's serial retry)
  if (anyNA(env)) Sys.unsetenv(names(env)[is.na(env)])
  on.exit(for (n in names(old)) if (is.na(old[[n]])) Sys.unsetenv(n) else do.call(Sys.setenv, as.list(old[n])), add = TRUE)
  t0 <- Sys.time()
  # timeout: unix kills the child's process group, Windows its job object;
  # both return 124 (system2's env= is ignored on Windows, hence Sys.setenv)
  st <- suppressWarnings(system2(file.path(R.home("bin"), "R"), args, stdout = log, stderr = log, timeout = round(60 * minutes)))
  list(status = st, minutes = round(as.numeric(difftime(Sys.time(), t0, units = "mins")), 2))
}
# {zig_libs}: the env's zig-libs/<triple> (empty under R_ZIG_ENV_LIBS).
# {cache}: --cache's directory; an entry with it is left out when there
# is no cache or the path is not there (b16 T6: arrow's third-party
# sources), so the row runs as without a cache. NAME@os=VALUE: on that OS
# only, as sysdeps' name@os (b16, B16-D62: arrow's ARROW_USE_PKG_CONFIG)
row_env <- function(x) {
  kv <- unlist(strsplit(x, ";")); kv <- trimws(kv[nzchar(kv) & kv != "-"])
  k <- sub("=.*", "", kv)
  kv <- kv[!grepl("@", k) | sub(".*@", "", k) == os]
  kv <- sub("^([^=@]*)@[^=]*=", "\\1=", kv)
  if (!length(kv)) return(character())
  v <- gsub("{env}", envdir, sub("^[^=]*=", "", kv), fixed = TRUE)
  v <- gsub("{zig_libs}", zig_libs, v, fixed = TRUE)
  hc <- grepl("{cache}", v, fixed = TRUE)
  v <- gsub("{cache}", if (is.null(cache)) "" else cache, v, fixed = TRUE)
  setNames(v, sub("=.*", "", kv))[!hc | (!is.null(cache) & file.exists(v))]
}
# the most specific key wins: os-arch= (R's arch: windows-aarch64=), then
# os=, then a bare value, the default for every other platform; under
# R_ZIG_ENV_LIBS a key with +envlibs (linux+envlibs=ok) before the same
# key without it (b16 T9)
expected <- function(e) {
  e <- words(e)
  if (!length(e)) return("?")
  e <- if (envlibs) e else e[!grepl("+envlibs=", e, fixed = TRUE)]
  keys <- c(paste0(os, "-", arch), os)
  if (envlibs) keys <- c(rbind(paste0(keys, "+envlibs"), keys))
  for (k in keys) {
    hit <- e[startsWith(e, paste0(k, "="))]
    if (length(hit)) return(sub(".*=", "", hit[1]))
  }
  bare <- e[!grepl("=", e)]
  if (length(bare)) bare[1] else "?"
}
# A package's source: the index's version, already in <out>/src (reused),
# from the cache (a path in it, not a copy) or downloaded; src_from says
# which. A file the cache's index names but lacks comes from the network.
src_from <- ""
net_db <- NULL
tarball <- function(p) {
  f <- file.path(out, "src", paste0(p, "_", db[p, "Version"], ".tar.gz"))
  if (file.exists(f)) { src_from <<- "reused"; return(f) }
  a <- db
  if (startsWith(db[p, "Repository"], "file:") && !file.exists(file.path(contrib, paste0(p, "_", db[p, "Version"], ".tar.gz")))) {
    if (is.null(net_db)) net_db <<- retry(function() suppressWarnings(available.packages(repos = repos_net)))
    if (inherits(net_db, "error") || !p %in% rownames(net_db)) return(NA_character_)
    a <- net_db
  }
  r <- retry(function() {
    r <- download.packages(p, file.path(out, "src"), available = a, type = "source", quiet = TRUE)
    if (!NROW(r)) stop("no file")
    r
  }, 5, backoff)
  if (inherits(r, "error")) return(NA_character_)
  src_from <<- if (nzchar(contrib) && startsWith(r[1, 2], paste0(contrib, "/"))) "cache" else "download"
  r[1, 2]
}
# A row tagged local is no CRAN package: stress.R writes it, a fresh copy
# before each of its STRESS_REPEAT installs (the row's env, default 1), as
# R unpacks a tarball for each. A package with a directory stress/local/<p>
# is a copy of it; tinyjobs is written here: 64 one-line C files, built at
# the row's -j: tier1.zig's pool starts and ends many quick jobs, install
# after install, which guards its lifetime rule, `defer
# sel.cancelDiscard()` (feat-tier1-engine).
local_pkg <- function(p, n = 64L) {
  d <- file.path(out, "src", p)
  unlink(d, recursive = TRUE)
  from <- file.path(dirname(script), "local", p)
  if (dir.exists(from)) {
    if (!all(file.copy(from, dirname(d), recursive = TRUE))) stop("could not copy ", from)
    return(d)
  }
  dir.create(file.path(d, "src"), recursive = TRUE)
  writeLines(c(paste("Package:", p), "Version: 0.1", "Title: Many Tiny Compiles", "Description: Written by stress.R.",
               "License: GPL-3", "Author: r-zig", "Maintainer: r-zig <r-zig@example.invalid>"), file.path(d, "DESCRIPTION"))
  writeLines(sprintf("useDynLib(%s)", p), file.path(d, "NAMESPACE"))
  for (k in seq_len(n)) writeLines(c("#include <Rinternals.h>", sprintf("SEXP f%d(void) { return ScalarInteger(%d); }", k, k)),
                                   file.path(d, "src", sprintf("f%d.c", k)))
  d
}

# The report's zig-libs column (libs-zig-pixi DESIGN 7, item 8): a target's
# zig-* sysdeps, its row's and its dependencies' rows' (sf: s2's
# zig-abseil), each with its version and build from conda-meta, or
# "missing" ("no record": zig-libs holds files without conda-meta
# records, zig_unrecorded); then, from a --trace log (rzig's `lib -l<n> <file>` lines,
# windows.zig), the -l names that resolved into zig-libs, those rzig
# dropped (`(dropped: Rtools curl closure)`, b14-rhtslib U2), and the
# libraries the log's links took from more than one directory (copies:
# a -l name's file, and an archive a command names by path, lib<n>.a, by
# its <n>; M-10's single copy per library). A target whose zig-* sysdeps
# are missing gets the expect ?: its packages.tsv expect assumes them (an
# env made without them).
row_zig <- function(name) {
  d <- c(name, if (name %in% rownames(db)) unlist(tools::package_dependencies(name, db = db, which = hard, recursive = TRUE)))
  r <- tab[tab$name %in% d & vapply(tab$oses, on_this, NA), ]
  z <- unique(unlist(lapply(r$sysdeps, on_os)))
  sort(z[startsWith(z, "zig-")])
}
zig_column <- function(z, log) {
  if (!length(z)) return("")
  b <- vapply(z, function(n) {
    m <- meta(paste0("^", gsub(".", "\\.", n, fixed = TRUE), "-[^-]+-[^-]+\\.json$"))
    if (length(m)) sub("^(.*)-([^-]+)-([^-]+)$", "\\1 \\2 \\3", m[1]) else paste(n, if (zig_unrecorded) "no record" else "missing")
  }, "")
  if (!file.exists(log)) return(paste(b, collapse = ", "))      # not installed (skipped, unavailable)
  x <- grep(": lib -l[^ ]+ ", read_log(log), value = TRUE)
  lib <- sub(".*: lib -l([^ ]+) .*", "\\1", x)
  file <- chartr("\\", "/", sub(".*: lib -l[^ ]+ ", "", x))
  zl <- unique(lib[grepl("/zig-libs/", file, fixed = TRUE)])
  dr <- unique(lib[startsWith(file, "(dropped")])
  paste0(paste(b, collapse = ", "),
         if (!length(x)) "; -l: no trace" else sprintf("; -l from zig-libs: %s; dropped: %s; copies: %s",
                                                       if (length(zl)) paste(zl, collapse = " ") else "none",
                                                       if (length(dr)) paste(dr, collapse = " ") else "none",
                                                       copies(log, lib, file)))
}
# the libraries a log's links took from more than one directory: each -l
# name's file (rzig's trace; `(none)`, zig's own, is no file) and each
# lib<n>.a a zig command names by an absolute path, by <n>
copies <- function(log, lib, file) {
  ok <- grepl("^([A-Za-z]:)?/", file)
  cmd <- grep("^zig-c(c|xx): .* -shared", read_log(log), value = TRUE)
  arc <- chartr("\\", "/", unlist(regmatches(cmd, gregexpr("([A-Za-z]:)?/[^ '\"]*/lib[^ /'\"]+\\.a\\b", cmd))))
  n <- c(lib[ok], sub("^lib(.*)\\.a$", "\\1", basename(arc)))
  if (!length(n)) return("none")
  d <- tolower(normalizePath(dirname(c(file[ok], arc)), winslash = "/", mustWork = FALSE))  # one spelling per directory
  many <- tapply(d, n, function(v) length(unique(v)) > 1)
  many <- names(many)[many]
  if (!length(many)) return("none")
  paste(vapply(many, function(m) sprintf("%s (%s)", m, paste(unique(d[n == m]), collapse = ", ")), ""), collapse = "; ")
}

# --- the run -----------------------------------------------------------------------
message(sprintf("stress: %s %s, %s, %d items, jobs %d, run directory %s", os, arch, dist, nrow(items), jobs, out))
failed <- character()
failed_net <- character()                                     # those that failed for the network (build 20)
for (i in seq_len(nrow(items))) {
  it <- items[i, ]
  row <- rows[rows$package == it$package, ]
  id <- gsub(":", "-", it$package)
  log <- file.path(out, "logs", paste0(id, ".log"))
  rec <- list(package = it$package, role = if (it$target) "target" else "dependency",
              group = if (nrow(row)) row$group else "", os = os, arch = arch, dist = dist,
              version = if (it$name %in% rownames(db)) unname(db[it$name, "Version"]) else "",
              expect = if (nrow(row)) expected(row$expect) else "ok",
              status = "", class = "", minutes = 0, size_mb = NA, first_error = "", log = paste0("logs/", id, ".log"),
              loads = NA, zig_libs = "", network = FALSE)
  serial <- FALSE                                             # B16-D53: set when only the serial retry installed it
  if (!is.null(cache)) rec$source <- ""                       # b16 T6: cache, download, reused or local
  if (!is.null(bin)) rec$binary <- ""                         # b16 T5: the file, or why there is none
  if (!is.null(deadline) && Sys.time() >= deadline) {           # N15-26: the rest is reported, not started
    rec$status <- "not run"; rec$class <- "deadline"
    rec$first_error <- sprintf("not started: the run's deadline (--deadline) %s passed", info$deadline)
    message(sprintf("[%d/%d] %s: not run (deadline)", i, nrow(items), it$package))
    results[[i]] <- rec
    write_report()
    next
  }
  rz <- if (it$target && !envlibs) row_zig(it$name) else character()
  if (length(intersect(rz, sysdeps_missing))) rec$expect <- "?"
  # clarabel, polyglotSQL: windows' fail-sysdep is rextendr's "rustc not
  # found", which --rust's rustc on PATH removes; their result with a Rust
  # is unmeasured, so a run with --rust expects nothing of them
  if (it$target && !is.null(rust_bin) && nrow(row) && identical(row$group, "g5") && identical(rec$expect, "fail-sysdep")) rec$expect <- "?"
  rec <- tryCatch({
    vlib <- if (nzchar(it$variant)) file.path(out, paste0("lib-", it$variant)) else lib
    dir.create(vlib, showWarnings = FALSE)
    env <- c(R_LIBS = paste(unique(c(vlib, lib)), collapse = .Platform$path.sep), if (nrow(row)) row_env(row$env))
    minutes <- if (nrow(row)) as.numeric(row$timeout_min) else 30
    bad_deps <- if (it$name %in% rownames(db)) intersect(unlist(tools::package_dependencies(it$name, db = db, which = hard, recursive = TRUE)), failed) else character()
    message(sprintf("[%d/%d] %s ...", i, nrow(items), it$package))
    installed <- flag("resume") && file.exists(file.path(vlib, it$name, "DESCRIPTION"))
    local_row <- nrow(row) && "local" %in% on_os(row$tags)
    src <- NA_character_
    pack <- !is.null(bin) && !local_row && !nzchar(it$variant)
    if (installed) {
      rec$class <- "resumed"
    } else if (!local_row && !it$name %in% rownames(db)) {
      rec$status <- "unavailable"; rec$class <- "network"; rec$first_error <- "not in CRAN or Bioconductor for this R"
    } else if (length(bad_deps)) {
      rec$status <- "skipped"; rec$class <- "dependency"; rec$first_error <- paste("failed dependency:", paste(bad_deps, collapse = " "))
      rec$network <- all(bad_deps %in% failed_net)             # skipped only for the network: a network row
    } else if (is.na(src <- if (local_row) local_pkg(it$name) else tarball(it$name))) {
      rec$status <- "download-failed"; rec$class <- "network"
      rec$first_error <- "download failed (5 tries, 15, 60, 180, 300 s apart; or no index for a source the cache lacks)"
    } else {
      if (!is.null(cache)) rec$source <- if (local_row) "local" else src_from
      reps <- if (local_row && "STRESS_REPEAT" %in% names(env)) as.integer(env[["STRESS_REPEAT"]]) else 1L
      took <- 0
      install <- function(build, e = env) run(c("CMD", "INSTALL", if (build) "--build", shQuote(paste0("--library=", vlib)), shQuote(src)),
                                              log, minutes, e, if (build) bin)
      # unix: packing comes after the install ("* creating tarball"), and
      # its failure (tar's status, or an R error such as an unwritable
      # directory) stops INSTALL, which then removes the package; the
      # row's result is then a plain install's (logs/<p>-build.log keeps
      # the first). Once packing failed, later installs (a network retry,
      # B16-D53's serial retry) are plain ones (b16 wave B review low).
      install_row <- function(e = env) {
        b <- pack && !startsWith(rec$binary, "failed")
        r <- install(b, e)
        if (b && r$status != 0 && r$status != 124 && "* creating tarball" %in% trimws(read_log(log))) {
          rec$binary <<- paste("failed:", first_error(log, after = "* creating tarball")$line)
          file.rename(log, sub("\\.log$", "-build.log", log))
          r <- install(FALSE, e)
        }
        r
      }
      for (k in seq_len(reps)) {                               # until the first failure
        if (k > 1) local_pkg(it$name)
        for (attempt in 1:3) {                                 # more tries only for a network failure
          r <- install_row()
          fe <- first_error(log)
          if (r$status == 0 || r$status == 124 || attempt == 3 || classify(fe$text) != "network") break
          file.rename(log, sub("\\.log$", paste0("-attempt", attempt, ".log"), log))
          Sys.sleep(c(30, 90)[attempt])
        }
        took <- took + r$minutes
        if (r$status != 0) break
      }
      unlink(Sys.glob(file.path(vlib, "00LOCK-*")), recursive = TRUE)   # left by a killed install
      # B16-D53: a failed install under stress.R's own make -jN gets one
      # more with MAKEFLAGS unset (serial, as CRAN and Rtools build): a
      # Makevars whose rules race under -jN (FNN's Makevars.win, `all:
      # $(SHLIB) clean`). Not a row that sets MAKEFLAGS (tinyjobs' -j32
      # tests -j itself), nor a timeout. Its success is "ok (serial)", the
      # first log kept as <p>-parallel.log; its failure keeps the first
      # failure (row, class, logs/<p>.log; the retry's is <p>-serial.log).
      # Not a network failure either: its 3 tries are behind it (b16 wave
      # B review low).
      if (r$status != 0 && r$status != 124 && reps == 1L && jobs > 1L && !"MAKEFLAGS" %in% names(env) &&
          classify(fe$text) != "network") {
        plog <- sub("\\.log$", "-parallel.log", log)
        file.rename(log, plog)
        if (local_row) local_pkg(it$name)                      # a fresh copy: the first build's objects stay in a local row's tree
        message(sprintf("[%d/%d] %s: install failed under -j%d, once more with MAKEFLAGS unset", i, nrow(items), it$package, jobs))
        r2 <- install_row(c(env, MAKEFLAGS = NA))
        unlink(Sys.glob(file.path(vlib, "00LOCK-*")), recursive = TRUE)
        took <- took + r2$minutes
        if (r2$status == 0) {
          serial <- TRUE; r <- r2
          rec$first_error <- sprintf("with -j%d: %s (logs/%s-parallel.log)", jobs,
                                     if (nzchar(fe$line)) fe$line else "install failed", id)
        } else {
          file.rename(log, sub("\\.log$", "-serial.log", log))
          file.rename(plog, log)
        }
      }
      rec$minutes <- took
      if (reps > 1 && r$status != 0) fe$line <- sprintf("install %d of %d: %s", k, reps, fe$line)
      if (r$status == 124) {
        rec$status <- "timeout"; rec$class <- "timeout"
        rec$first_error <- sprintf("timed out after %s min; last line: %s", minutes, fe$line)
      } else if (r$status != 0) {
        rec$status <- "install-failed"; rec$class <- classify(fe$text)
        rec$first_error <- if (nzchar(fe$line)) fe$line else paste("exit status", r$status)
      } else installed <- TRUE
    }
    # the binary --build made: <p>_<v>_R_<platform>.tar.gz (linux),
    # <p>_<v>.tgz (macOS), <p>_<v>.zip (Windows, where a failed zip is a
    # message only); a resumed package's from an earlier run, if there
    if (pack && installed && !nzchar(rec$binary)) {
      bf <- list.files(bin, paste0("^", gsub(".", "\\.", paste0(it$name, "_", rec$version), fixed = TRUE),
                                   "(_R_.*\\.tar\\.gz|\\.tgz|\\.zip)$"))
      zf <- grep("running 'zip' failed", read_log(log), value = TRUE, fixed = TRUE)
      rec$binary <- if (length(bf) == 1 && !length(zf)) bf else
        if (length(zf)) "failed: running 'zip' failed" else if (rec$class == "resumed") "resumed" else
          sprintf("failed: %d files", length(bf))
      if (length(bf) == 1 && !length(zf)) {
        bins[[it$name]] <- c(package = it$name, version = rec$version, file = bf, size = file.size(file.path(bin, bf)),
                              sha256 = unname(tools::sha256sum(file.path(bin, bf))))
        write_manifest()
      }
    }
    if (installed) {
      files <- list.files(file.path(vlib, it$name), recursive = TRUE, full.names = TRUE)
      rec$size_mb <- round(sum(file.info(files)$size) / 2^20, 1)
      # load every package; targets also run their smoke call. Then unload
      # it, as R CMD check does (here a warning, such as a failed .onUnload,
      # is an error), and let R exit: a crash in either is how Z9 shows on
      # linux (results/2026-10-08.md). gc() before the unload: the smoke
      # call's objects run their finalizers while the package's code is
      # still loaded, not after its .onUnload unloaded the DLL (a false
      # crash). The markers (stderr, unbuffered) tell which step failed. In
      # a file: no quoting issues on any OS. A smoke `@<file>.R` is the
      # file stress/smoke/<file>.R, its last value the result, copied into
      # the run's smoke file (a smoke that needs more than one line).
      smoke <- if (nrow(row) && nzchar(row$smoke) && row$smoke != "-") row$smoke else "TRUE"
      if (startsWith(smoke, "@")) smoke <- paste(c("{", readLines(file.path(dirname(script), "smoke", substring(smoke, 2))), "}"),
                                                 collapse = "\n")
      marks <- paste("stress:", c("loaded", "smoke ok", "unloaded"))
      sf <- file.path(out, "smoke", paste0(id, ".R"))
      writeLines(c(sprintf("suppressPackageStartupMessages(library(%s))", it$name), sprintf("message(\"%s\")", marks[1]),
                   sprintf("res <- local(%s)", smoke), "print(res)", "if (isFALSE(res)) stop(\"the smoke call returned FALSE\")",
                   "rm(res); invisible(gc())", sprintf("message(\"%s\")", marks[2]), "options(warn = 2)",
                   sprintf("unloadNamespace(\"%s\")", it$name), sprintf("message(\"%s\")", marks[3])), sf)
      slog <- sub("\\.log$", "-smoke.log", log)
      # 10 min: rstan's smoke call compiles a Stan model (1.5 min on linux in round 1)
      s <- run(c("--vanilla", "--no-echo", shQuote(paste0("--file=", sf))), slog, 10, env)
      seen <- marks %in% trimws(read_log(slog))
      if (s$status == 0 && all(seen)) rec$status <- if (serial) "ok (serial)" else "ok" else {
        step <- if (!seen[2]) "smoke" else if (!seen[3]) "unload" else "exit"
        fe <- first_error(slog, after = switch(step, unload = marks[2], exit = marks[3]))
        rec$status <- if (step == "smoke" && s$status == 124) "timeout" else paste0(step, "-failed")
        # a signal (unix: 128 + its number) or a Windows exception code (< 0)
        rec$class <- if (s$status == 124) "timeout" else if (s$status >= 128 || s$status < 0) "crash" else classify(fe$text)
        rec$first_error <- if (nzchar(fe$line)) fe$line else sprintf("R exited with status %s", s$status)
        # it loaded, and the smoke call, the unload or the exit failed: its dependents still install
        rec$loads <- seen[1]
      }
    }
    rec$zig_libs <- zig_column(rz, log)
    rec
  }, error = function(e) { rec$status <- "error"; rec$class <- "harness"; rec$first_error <- conditionMessage(e); rec })
  # anything but ok skips the package's dependents, except a package that
  # loaded (its smoke call, unload or exit failed); variants live in their
  # own library: nothing depends on them
  if (!rec$status %in% oks && !nzchar(it$variant) && !isTRUE(rec$loads)) failed <- c(failed, it$name)
  # a network row (build 20): class network after its tries (a source's 5
  # downloads, an install's 3), or skipped for network failures only. Not
  # "unavailable": a package the index lacks was never downloaded
  rec$network <- !rec$status %in% oks && (isTRUE(rec$network) || rec$class == "network" && rec$status != "unavailable")
  if (rec$network) failed_net <- c(failed_net, it$name)
  message(sprintf("[%d/%d] %s: %s%s (%s min)", i, nrow(items), it$package, rec$status,
                  if (nzchar(rec$class) && !rec$status %in% oks) paste0(", ", rec$class) else "", rec$minutes))
  results[[i]] <- rec
  write_report()
  # what a build left in TMPDIR (s2's abseil prefix, a killed build's tree)
  unlink(list.files(tmp, full.names = TRUE, all.files = TRUE, no.. = TRUE), recursive = TRUE)
}

# --libs-smoke: libs-zig-pixi's own smoke test of the R packages that link
# its zig-* libraries (its tests/r/smoke.R: sf, terra, gdalraster, s2;
# W9), with this run's library, for those that installed and passed here.
# REF is a git ref of the public repo (raw.githubusercontent.com) or a
# local file. One line in report.md; a diagnostic like the rows.
ls_ref <- opt("libs-smoke")
if (!is.null(ls_ref)) info$libs_smoke <- tryCatch({
  if (isTRUE(ls_ref)) ls_ref <- "main"
  if (!is.null(deadline) && Sys.time() >= deadline) stop("the run's deadline (--deadline) passed")
  ok <- vapply(results, function(r) if (r$status %in% oks) r$package else "", "")
  pk <- intersect(c("sf", "terra", "gdalraster", "s2"), ok)
  if (!length(pk)) stop("none of sf, terra, gdalraster, s2 installed and passed in this run")
  f <- file.path(out, "smoke", "libs-smoke.R")
  if (file.exists(ls_ref)) file.copy(ls_ref, f, overwrite = TRUE) else
    download.file(sprintf("https://raw.githubusercontent.com/luciorq/libs-zig-pixi/%s/tests/r/smoke.R", ls_ref), f, quiet = TRUE)
  s <- run(c("--vanilla", "--no-echo", shQuote(paste0("--file=", f)), "--args", pk),
           file.path(out, "logs", "libs-smoke.log"), 15, c(R_LIBS = lib))
  x <- read_log(file.path(out, "logs", "libs-smoke.log"))
  fails <- gsub(" +", " ", sub("^SMOKE +", "", grep("^SMOKE .* (FAIL|ERROR)", x, value = TRUE)))
  sprintf("%s (%s, %s; %d checks, exit %s)%s", if (s$status == 0 && any(grepl("^ALL_PASS: TRUE", x))) "pass" else "FAIL",
          ls_ref, paste(pk, collapse = " "), length(grep("^SMOKE ", x)), s$status,
          if (length(fails)) paste0(": ", cell(paste(substr(fails, 1, 120), collapse = "; "))) else "")
}, error = function(e) paste("not run:", conditionMessage(e)))

# what the run added to rzig's cache, and the cache itself if the run made
# it
added <- setdiff(list.files(rzig_cache, all.files = TRUE, no.. = TRUE), rzig_cache_old)
unlink(c(file.path(rzig_cache, added), if (!rzig_cache_had) rzig_cache), recursive = TRUE)
info$rzig_cache_removed <- paste(added, collapse = " ")
res <- write_report(final = TRUE)
writeLines(readLines(file.path(out, "report.md")))
message("report: ", file.path(out, "report.md"))
# --strict: a row against its expect, and an asked-for libs smoke that did
# not pass (b14-review B8). Network rows fail it only above
# info$network_limit (build 20). Exit 1 for any of these, 0 otherwise;
# 2 stays the harness's own failure
smoke_bad <- !is.null(ls_ref) && !startsWith(info$libs_smoke, "pass")
hard <- res$unexpected & !res$network
net_over <- sum(res$network) > info$network_limit
if (flag("strict")) {
  if (smoke_bad) message("strict: libs smoke ", info$libs_smoke)
  if (any(hard)) message(sprintf("strict: %d target(s) differ from their expect: %s", sum(hard), paste(res$package[hard], collapse = " ")))
  if (any(res$network)) message(sprintf("strict: %d network row(s), %s the limit %d (--network-limit): %s", sum(res$network),
                                        if (net_over) "above" else "within", info$network_limit, paste(res$package[res$network], collapse = " ")))
}
quit(status = if (flag("strict") && (any(hard) || net_over || smoke_bad)) 1 else 0)
