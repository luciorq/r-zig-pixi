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
#          makes that env with pixi (r-zig-slim, r-zig-toolchain and the
#          sysdeps of the rows the run installs) in the run directory, then
#          runs this script again with that env's R.
#
# Usage: stress.R [options] [target ...]
#   target        a row of packages.tsv (package or package:variant), a group
#                 (g0 to g5), a tag (heavy), or all. Default: all of this OS's rows.
#   --skip=X,Y    leave out these rows, groups or tags (--skip=heavy)
#   --tree        test the R that runs this script (the default)
#   --conda[=CH]  test r-zig-slim + r-zig-toolchain from channel CH: local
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
#                 not run)
#   --rust=DIR    a Rust toolchain's bin directory (cargo, rustc) outside the
#                 libraries env, first on the rows' PATH: the rows tagged
#                 rustup run only with it (Windows on ARM: rustup's
#                 aarch64-pc-windows-gnullvm host, the b15-langs Q3 A probe;
#                 stress.yaml's rustup input)
#   --help        print this
# Environment: STRESS_JOBS (as --jobs), STRESS_TSV (another data file),
# R_ZIG_PKG_BUILDER (auto or make; the report records it).

argv <- commandArgs(trailingOnly = TRUE)
opt <- function(name, default = NULL) {
  hit <- grep(paste0("^--", name, "(=|$)"), argv, value = TRUE)
  if (!length(hit)) return(default)
  v <- sub(paste0("^--", name, "=?"), "", hit[[length(hit)]])
  if (nzchar(v)) v else TRUE
}
flag <- function(name) isTRUE(opt(name))
known <- c("skip", "tree", "conda", "out", "jobs", "resume", "keep-path", "trace", "list",
           "sysdeps", "strict", "help", "libs-smoke", "rust")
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
# zig's triple, the directory below a Windows env's Library/zig-libs that
# the zig-* packages install into (rzig's environment.zig)
zig_triple <- paste0(arch, "-windows-gnu")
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
tsv <- normalizePath(Sys.getenv("STRESS_TSV", file.path(dirname(script), "packages.tsv")), winslash = "/")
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
named <- function(t, sel) vapply(labels(t), function(l) any(l %in% sel), NA)
targets_arg <- argv[!startsWith(argv, "--")]
skip <- if (is.null(opt("skip"))) character() else words(opt("skip"))
unknown <- setdiff(c(targets_arg, skip), c(unlist(labels(tab, any_os = TRUE)), "all"))
if (length(unknown)) stop("not in ", tsv, ": ", paste(unknown, collapse = " "), call. = FALSE)
rows <- tab[vapply(tab$oses, on_this, NA), ]
if (length(targets_arg) && !"all" %in% targets_arg) rows <- rows[named(rows, targets_arg), ]
rows <- rows[!named(rows, skip), ]
# rows tagged rustup build Rust from source with a Rust from outside the
# libraries env (conda-forge's Windows rustc is an MSVC host, b15-langs
# F15): only with --rust
rust_bin <- opt("rust")
if (isTRUE(rust_bin)) stop("--rust needs a directory (--rust=DIR)", call. = FALSE)
if (is.null(rust_bin) && any(named(rows, "rustup"))) {
  message("stress: leaving out the rows tagged rustup (no --rust=DIR): ", paste(rows$package[named(rows, "rustup")], collapse = " "))
  rows <- rows[!named(rows, "rustup"), ]
}
if (!nrow(rows)) stop("no rows of ", tsv, " left for ", os, ": ", paste(argv, collapse = " "), call. = FALSE)
# a smoke `@<file>.R` names stress/smoke/<file>.R: a missing one stops here, not in the row
sm <- sub("^@", "", grep("^@", rows$smoke, value = TRUE))
sm <- sm[!file.exists(file.path(dirname(script), "smoke", sm))]
if (length(sm)) stop("no smoke file ", paste(file.path(dirname(script), "smoke", sm), collapse = " "), call. = FALSE)

# --- what to install, in order ------------------------------------------------
retry <- function(f, tries = 3, wait = c(5, 30)) {
  for (i in seq_len(tries)) {
    r <- tryCatch(f(), error = function(e) e)
    if (!inherits(r, "error")) return(r)
    if (i < tries) Sys.sleep(wait[min(i, length(wait))])
  }
  r
}
options(repos = c(CRAN = "https://cloud.r-project.org"), timeout = 900)
setRepositories(ind = 1:2)                                     # CRAN + BioCsoft for this R (3.23 for R 4.6)
# A run whose targets are all local rows (stress/local/<p>, no CRAN
# dependencies) reads no repository index, so it also runs offline
# (b15-release R-D69): an empty index with the usual columns.
all_local <- all(vapply(rows$tags, function(t) "local" %in% on_os(t), NA))
db <- if (all_local) available.packages(contriburl = character()) else
  retry(function() suppressWarnings(available.packages()))
base <- rownames(installed.packages(lib.loc = .Library, priority = "base"))
hard <- c("Depends", "Imports", "LinkingTo")
plan <- character()
if (!inherits(db, "error")) {
  have_db <- intersect(unique(rows$name), rownames(db))
  closure <- unique(c(rows$name, unlist(tools::package_dependencies(have_db, db = db, which = hard, recursive = TRUE))))
  direct <- tools::package_dependencies(intersect(closure, rownames(db)), db = db, which = hard)
  seen <- character()
  visit <- function(p) {                                       # dependencies first
    if (p %in% seen || p %in% base) return(invisible())
    seen <<- c(seen, p)
    for (d in direct[[p]]) visit(d)
    plan <<- c(plan, p)
  }
  for (i in seq_len(nrow(rows))) {
    if (nzchar(rows$variant[i])) for (d in direct[[rows$name[i]]]) visit(d) else visit(rows$name[i])
  }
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
if (flag("sysdeps")) { writeLines(needed); quit(status = 0) }
if (flag("list")) {
  if (inherits(db, "error")) stop("cannot read the repositories: ", conditionMessage(db), call. = FALSE)
  items$group <- rows$group[match(items$package, rows$package)]
  items$group[is.na(items$group)] <- "(dependency)"
  print(items[, c("package", "group", "variant")], row.names = FALSE)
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
  sysdep    = "(?m)configure: error|was not found in the pkg-config search path|No package '[^']+' found|fatal error: '?[^ ']+\\.h(pp|xx)?'?( file)? not found|\\.h: No such file|cannot find -l|unable to find (dynamic |static )?system library|library not found for -l|command not found|: not found$|[Cc][Mm]ake.*not found|Could NOT find")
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
  absent <- if (nzchar(libs) && dir.exists(libs) && basename(libs) == "stress") setdiff(needed, env_pkgs(libs)) else character()
  if (length(absent)) message("stress: not in the stress env (", libs, ") for ", subdir, ", so not in the conda env: ",
                              paste(absent, collapse = " "))
  deps <- unique(c("r-zig-slim", "r-zig-toolchain", "pkg-config",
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
    msg <- sprintf("pixi install failed (%s) for r-zig-slim + r-zig-toolchain + %s from %s",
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
  rscript <- file.path(ws_env, if (win) "Library/lib/R/bin/x64/Rscript.exe" else "bin/Rscript")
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
if (length(sysdeps_missing)) message("warning: sysdeps not in the env: ", paste(sysdeps_missing, collapse = " "))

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
# copy on macOS, a libc++ mirror per zig), never an older entry.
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
zig_libs <- if (win && nzchar(envdir)) file.path(envdir, "zig-libs", zig_triple) else ""
if (!nzchar(zig_libs) || !dir.exists(zig_libs)) zig_libs <- ""
if (win && nzchar(envdir)) Sys.setenv(R_TOOLS_SOFT = if (nzchar(zig_libs)) zig_libs else envdir)
# LOCAL_SOFT (jpeg's configure.win reads it): the env's zig-libs, as
# Rcmd_environ's default is R's own (b13-fixes). Only zig-libs: rzig turns
# its -I (Makeconf.win's LOCAL_CPPFLAGS) into -idirafter, which it does
# not for another directory (a MinGW sysroot such as Rtools45's would
# shadow zig's headers: feat-winarm-gaps finding 22)
if (nzchar(zig_libs)) Sys.setenv(LOCAL_SOFT = zig_libs)
if (nzchar(zig_libs) && dist == "tree") {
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
  file.path(Sys.getenv("SystemRoot", "C:/Windows"), c("System32", ""))) else c(file.path(sysroot, "bin"), "/usr/bin", "/bin"),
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
  x <- x[!startsWith(x, "ZIG_LIB_DIR=")]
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
  channel = Sys.getenv("STRESS_CHANNEL"), r_zig = paste(meta("^r-zig-(slim|toolchain)-.*\\.json$"), collapse = " "),
  zig_libs = zig_libs,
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
  not_run = "", error = "")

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
write_report <- function(final = FALSE) {
  info$minutes <- round(as.numeric(difftime(Sys.time(), t_start, units = "mins")), 1)
  info$finished <- final
  # a report written during the run names the items still to run, in
  # order: a run stopped there never finished them (b15-stress F35)
  left <- if (final) character() else items$package[seq_len(nrow(items)) > length(results)]
  info$not_run <- paste(left, collapse = " ")
  res <- if (length(results)) do.call(rbind, lapply(results, as.data.frame, stringsAsFactors = FALSE)) else
    data.frame(package = character(), role = character(), group = character(), status = character(), class = character(),
               expect = character(), minutes = numeric(), size_mb = numeric(), first_error = character(), zig_libs = character())
  res$unexpected <- res$role == "target" & res$expect != "?" &
    ifelse(res$expect == "ok", res$status != "ok", res$status == "ok" | sub("^fail-", "", res$expect) != res$class)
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
          # R_HOME names the tree, so the variant stress.yaml built (b13-leftovers CI5)
          sprintf("Builder %s (R_ZIG_PKG_BUILDER); R_HOME `%s`.", builder, rhome),
          sprintf("%s%s.", info$platform, if (nzchar(info$rust)) sprintf("; Rust (--rust) %s", info$rust) else ""),
          if (win) "Build tools: r-zig (busybox-w32, GNU make, zip, pkgconf; no MSYS2 on PATH).",
          if (win)
            sprintf("zig-libs `%s` (%s).", if (nzchar(info$zig_libs)) info$zig_libs else "none",
                    if (nzchar(info$zig_pkgs)) info$zig_pkgs else "no zig-* package"),
          if (length(sysdeps_missing)) sprintf("Sysdeps missing from the env: %s.", info$sysdeps_missing),
          if (nzchar(info$rzig_cache_removed)) sprintf("The run added to rzig's cache `%s`, and removed at its end: %s.",
                                                       info$rzig_cache, info$rzig_cache_removed),
          if (nzchar(info$libs_smoke)) sprintf("libs smoke (`logs/libs-smoke.log`): %s.", info$libs_smoke),
          if (nzchar(info$error)) c("", sprintf("**The harness stopped: %s**", cell(info$error))), "",
          sprintf("Targets: %s. Unexpected (!): %d. Dependencies: %s.", count(tg$status), sum(tg$unexpected), count(deps$status)),
          if (length(left)) c("", sprintf("Still to run: %d of %d items, in order: %s.", length(left), nrow(items), info$not_run)))
  # the zig-libs column on Windows only (the zig-* packages are Windows')
  if (nrow(tg)) md <- c(md, "", if (win) "| package | group | status | class | expect | min | MB | zig-libs | first error |" else
    "| package | group | status | class | expect | min | MB | first error |",
    if (win) "|---|---|---|---|---|---|---|---|---|" else "|---|---|---|---|---|---|---|---|",
    sprintf("| %s%s | %s | %s | %s | %s | %s | %s |%s %s |", tg$package, ifelse(tg$unexpected, " (!)", ""), tg$group, tg$status,
            tg$class, tg$expect, tg$minutes, ifelse(is.na(tg$size_mb), "", tg$size_mb),
            if (win) paste0(" ", cell(tg$zig_libs), " |") else "", cell(tg$first_error)))
  bad <- deps[deps$status != "ok", , drop = FALSE]
  if (nrow(bad)) md <- c(md, "", "Dependencies that failed:", "",
    sprintf("- %s: %s, %s: %s", bad$package, bad$status, bad$class, cell(bad$first_error)))
  md <- c(md, "", "Logs: `logs/<package>.log` (install) and `logs/<package>-smoke.log` in the run directory.")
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
run <- function(args, log, minutes, env = character()) {
  old <- Sys.getenv(names(env), unset = NA, names = TRUE)
  if (length(env)) do.call(Sys.setenv, as.list(env))
  on.exit(for (n in names(old)) if (is.na(old[[n]])) Sys.unsetenv(n) else do.call(Sys.setenv, as.list(old[n])))
  t0 <- Sys.time()
  # timeout: unix kills the child's process group, Windows its job object;
  # both return 124 (system2's env= is ignored on Windows, hence Sys.setenv)
  st <- suppressWarnings(system2(file.path(R.home("bin"), "R"), args, stdout = log, stderr = log, timeout = round(60 * minutes)))
  list(status = st, minutes = round(as.numeric(difftime(Sys.time(), t0, units = "mins")), 2))
}
row_env <- function(x) {
  kv <- unlist(strsplit(x, ";")); kv <- trimws(kv[nzchar(kv) & kv != "-"])
  if (!length(kv)) return(character())
  setNames(gsub("{env}", envdir, sub("^[^=]*=", "", kv), fixed = TRUE), sub("=.*", "", kv))
}
# the most specific key wins: os-arch= (R's arch: windows-aarch64=), then
# os=, then a bare value, the default for every other platform
expected <- function(e) {
  e <- words(e)
  if (!length(e)) return("?")
  for (k in c(paste0(os, "-", arch), os)) {
    hit <- e[startsWith(e, paste0(k, "="))]
    if (length(hit)) return(sub(".*=", "", hit[1]))
  }
  bare <- e[!grepl("=", e)]
  if (length(bare)) bare[1] else "?"
}
tarball <- function(p) {
  f <- list.files(file.path(out, "src"), paste0("^", p, "_.*\\.tar\\.gz$"), full.names = TRUE)
  if (length(f)) return(f[1])
  r <- retry(function() download.packages(p, file.path(out, "src"), available = db, type = "source", quiet = TRUE))
  if (inherits(r, "error") || !NROW(r)) return(NA_character_)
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
# "missing"; then, from a --trace log (rzig's `lib -l<n> <file>` lines,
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
    if (length(m)) sub("^(.*)-([^-]+)-([^-]+)$", "\\1 \\2 \\3", m[1]) else paste(n, "missing")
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
              loads = NA, zig_libs = "")
  rz <- if (it$target) row_zig(it$name) else character()
  if (length(intersect(rz, sysdeps_missing))) rec$expect <- "?"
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
    if (installed) {
      rec$class <- "resumed"
    } else if (!local_row && !it$name %in% rownames(db)) {
      rec$status <- "unavailable"; rec$class <- "network"; rec$first_error <- "not in CRAN or Bioconductor for this R"
    } else if (length(bad_deps)) {
      rec$status <- "skipped"; rec$class <- "dependency"; rec$first_error <- paste("failed dependency:", paste(bad_deps, collapse = " "))
    } else if (is.na(src <- if (local_row) local_pkg(it$name) else tarball(it$name))) {
      rec$status <- "download-failed"; rec$class <- "network"; rec$first_error <- "download.packages failed 3 times"
    } else {
      reps <- if (local_row && "STRESS_REPEAT" %in% names(env)) as.integer(env[["STRESS_REPEAT"]]) else 1L
      took <- 0
      for (k in seq_len(reps)) {                               # until the first failure
        if (k > 1) local_pkg(it$name)
        for (attempt in 1:3) {                                 # more tries only for a network failure
          r <- run(c("CMD", "INSTALL", shQuote(paste0("--library=", vlib)), shQuote(src)), log, minutes, env)
          fe <- first_error(log)
          if (r$status == 0 || r$status == 124 || attempt == 3 || classify(fe$text) != "network") break
          file.rename(log, sub("\\.log$", paste0("-attempt", attempt, ".log"), log))
          Sys.sleep(c(30, 90)[attempt])
        }
        took <- took + r$minutes
        if (r$status != 0) break
      }
      unlink(Sys.glob(file.path(vlib, "00LOCK-*")), recursive = TRUE)   # left by a killed install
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
      if (s$status == 0 && all(seen)) rec$status <- "ok" else {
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
  if (rec$status != "ok" && !nzchar(it$variant) && !isTRUE(rec$loads)) failed <- c(failed, it$name)
  message(sprintf("[%d/%d] %s: %s%s (%s min)", i, nrow(items), it$package, rec$status,
                  if (nzchar(rec$class) && rec$status != "ok") paste0(", ", rec$class) else "", rec$minutes))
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
  ok <- vapply(results, function(r) if (r$status == "ok") r$package else "", "")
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
# it; unlink() removes a symlink (the libc++ mirror's), not what it points to
added <- setdiff(list.files(rzig_cache, all.files = TRUE, no.. = TRUE), rzig_cache_old)
unlink(c(file.path(rzig_cache, added), if (!rzig_cache_had) rzig_cache), recursive = TRUE)
info$rzig_cache_removed <- paste(added, collapse = " ")
res <- write_report(final = TRUE)
writeLines(readLines(file.path(out, "report.md")))
message("report: ", file.path(out, "report.md"))
# --strict: a row against its expect, and an asked-for libs smoke that did
# not pass (b14-review B8)
smoke_bad <- !is.null(ls_ref) && !startsWith(info$libs_smoke, "pass")
if (flag("strict") && smoke_bad) message("strict: libs smoke ", info$libs_smoke)
quit(status = if (flag("strict") && (any(res$unexpected) || smoke_bad)) 1 else 0)
