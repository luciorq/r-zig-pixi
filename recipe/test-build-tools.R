## r-zig-base + r-zig-build-tools (feat-standalone-toolchain B28, phase
## 4; b15 decision ND-D1 a): the package's own tools, built from their
## release sources with zig into R_HOME/bin/toolchain/usr/bin on every OS:
## GNU make (backlog L7; Windows since build 15) and Info-ZIP zip (b14-l4
## U4; linux and macOS since build 15, WD11 a); on Windows also rzig's
## applets (sh, sed, awk, grep, find and coreutils: rzig as sh and bash,
## r-zig's launcher under the other names; build 20), busybox-w32 for
## tar, gzip, unzip, xz and patch (b14-l4), and pkgconf as pkgconf and
## pkg-config (B43), and no
## MSYS2 file (b15 ND-D1 e); on linux and macOS pkgconf as pkgconf and
## pkg-config in R_HOME/bin/toolchain/rcmd, R CMD's own tools (wave 19
## G12).
## Which tools, in which directory under which names, on which OS: the
## kit table's (zigbuild/toolchain/kit.tsv; wave 19 G15), which this test
## reads, so it holds no list of its own per OS.
## rzig's check finds make (Windows: also sh) there, names
## r-zig-compilers for what is missing, and says when the tools are R's
## own but not on PATH; R puts that directory first on PATH itself
## (etc/Renviron; Windows etc/Rcmd_environ and base's Rprofile). R CMD config
## (rzig's, no make) reads Makeconf. No compilers here: a package built
## through these tools is test-toolchain.R's.
windows <- .Platform$OS.type == "windows"
exe <- if (windows) ".exe" else ""
d <- tempfile("rzig-"); dir.create(d)
## the caller's settings (pixi run, conda run, wheel-test; rattler-build's
## test env on win-64): one reset for every recipe test, test-env.R beside
## this file, which Rscript names as --file=<file> (an R before build 14:
## -f <file>; a space shows as ~+~) (b15-recipe SF2)
here <- dirname(local({a <- commandArgs(FALSE)
    f <- c(sub("^--file=", "", grep("^--file=", a, value = TRUE)), a[which(a == "-f") + 1L])[1L]
    gsub("~+~", " ", f, fixed = TRUE)}))
source(file.path(here, "test-env.R"))
## the kit table: in rattler-build's test dir at the source's path
## (recipe.yaml's test files), else the repository's (pixi run,
## conda-consume). Its rows of this OS: tool, source, os, scope, group,
## dir (under R_HOME/bin/toolchain), names (comma list; @busybox.zig is
## busybox.zig's, read here from SOURCES), note
kit_file <- file.path(c(file.path(here, "zigbuild", "toolchain"), file.path(here, "..", "zigbuild", "toolchain")), "kit.tsv")
kit_file <- kit_file[file.exists(kit_file)][1L]
if (is.na(kit_file)) stop("kit.tsv is not in ", here, "/zigbuild/toolchain or ", here, "/../zigbuild/toolchain")
kit <- read.delim(kit_file, comment.char = "#", quote = "", colClasses = "character", na.strings = character())
this_os <- switch(Sys.info()[["sysname"]], Windows = "windows", Darwin = "macos", "linux")
kit <- kit[kit$os == "*" | vapply(strsplit(kit$os, ",", fixed = TRUE), function(x) this_os %in% x, NA), ]
stopifnot(nrow(kit) > 0L, all(c("tool", "source", "group", "dir", "names") %in% names(kit)))
## a row of this OS by tool; its group directory (usr for usr/bin) and the
## rest of its dir
kit_row <- function(tool) { r <- kit[kit$tool == tool, ]; if (nrow(r) != 1L) stop("kit.tsv has ", nrow(r), " rows ", tool, " on ", this_os); r }
kit_top <- function(r) sub("/.*$", "", r$dir)
kit_sub <- function(r) if (grepl("/", r$dir, fixed = TRUE)) sub("^[^/]*/", "", r$dir) else ""
## a user Makevars switches the preflight off. Unset, R_MAKEVARS_USER lets
## R (install.R's makevars_user) and rzig (pkgbuild.zig) fall back to
## ~/.R/Makevars*; naming a file that does not exist means "none" to both
Sys.setenv(R_MAKEVARS_USER = file.path(d, "no-Makevars"))
## zig's cache: shared between the recipe tests when conda-package asks
## (R_ZIG_TEST_ZIG_CACHE), else this test's own; rzig's cache in d
Sys.setenv(ZIG_GLOBAL_CACHE_DIR = Sys.getenv("R_ZIG_TEST_ZIG_CACHE", file.path(d, "zig-cache")),
           XDG_CACHE_HOME = file.path(d, "cache"))
## only this env's programs (Windows: also R.home("bin") and System32);
## env_bin is <prefix>/bin, on Windows <prefix>/Library/bin. With usr_bin
## the group's R_HOME/bin/toolchain/usr/bin (make_dir) first, as R puts it;
## on unix also the host's /usr/bin and /bin, after the env (B25), since
## GNU make runs a recipe line with no shell syntax, such as config.mk's
## `@echo $($(VAR))`, from PATH itself (Windows: the applets' names in
## make_dir, which make searches first)
env_bin <- normalizePath(file.path(R.home(), "..", "..", "bin"))
make_dir <- normalizePath(file.path(R.home(), "bin", "toolchain", "usr", "bin"))
sys32 <- file.path(Sys.getenv("SystemRoot"), "System32")
narrow <- function(usr_bin = FALSE)
    Sys.setenv(PATH = paste(c(if (usr_bin) make_dir,
                              env_bin,
                              if (windows) c(R.home("bin"), sys32)
                              else if (usr_bin) c("/usr/bin", "/bin")),
                            collapse = .Platform$path.sep))
## how rzig shows a path (check.zig's display(): `/` only on Windows), and
## a comparison that ignores the drive letter's case there
shown <- function(p) normalizePath(p, winslash = "/", mustWork = FALSE)
same_path <- function(a, b) if (windows) tolower(a) == tolower(b) else a == b
## a command's status and output through a file: a 127 through
## system2(stdout = TRUE) is R's own error (sys-unix.c), not a status;
## through a file R only warns that it is one
run_to <- function(cmd, args) {
    f <- tempfile(tmpdir = d); st <- suppressWarnings(system2(cmd, args, stdout = f, stderr = f))
    list(status = st, out = readLines(f, warn = FALSE))
}
## a group directory's SOURCES block of a package (usr/ by default)
tc_dir <- file.path(R.home(), "bin", "toolchain")
ub <- file.path(tc_dir, "usr")
block <- function(pkg, top = "usr") {
    sources <- readLines(file.path(tc_dir, top, "SOURCES"))
    i <- match(paste("package:", pkg), sources)
    if (is.na(i)) stop(top, "/SOURCES has no block for ", pkg)
    b <- sources[i:length(sources)]
    b[cumsum(b == "") == 0L]
}
## a built file is the one its SOURCES records (the package does not
## relink it: patchelf's rewrite crashed make on linux-aarch64,
## b13-make-aarch64 F1); `from` NULL: any file of the package
recorded <- function(pkg, from, to, top = "usr") {
    fl <- block(pkg, top)
    fl <- fl[startsWith(fl, "file: ") & grepl(paste0(" -> ", to, " "), fl, fixed = TRUE)]
    if (!is.null(from)) fl <- fl[startsWith(fl, paste0("file: ", from, " -> "))]
    length(fl) == 1L && unname(tools::sha256sum(file.path(tc_dir, top, to))) == sub("^.* ", "", fl)
}

narrow(usr_bin = TRUE)
cc <- file.path(R.home(), "bin", "toolchain", if (windows) "gcc.exe" else "zig-cc")
tc <- shown(file.path(R.home(), "bin", "toolchain"))
## the build tools: the group's make (Windows: and sh) in make_dir
r <- run_to(cc, "--rzig-check=build-tools"); cat(r$out, sep = "\n")
ok <- r$out[1L]
field <- function(name) sub(paste0("^.*", name, " at ([^;]*).*$"), "\\1", ok)
stopifnot(r$status == 0L, startsWith(ok, "zig-cc: build-tools ok: make at "),
          same_path(shown(dirname(field("make"))), shown(make_dir)))
if (windows)
    stopifnot(grepl("; sh at ", ok, fixed = TRUE), same_path(shown(dirname(field("sh"))), shown(make_dir)))
cat("build tools: the check finds the group's make", if (windows) "and sh", ": OK\n")

## the kit table's programs of this OS (wave 19 G15): each name of a
## build-tools row is a file in its directory, the one its group
## directory's SOURCES records under the row's package (a release
## source's own, else r-zig's), with LICENSES/<package>/ beside; the
## launcher's names (@busybox.zig) are the files SOURCES records for r-zig
## in that directory that no other row names. A base row's names in a
## directory it shares with the group (rcmd/patch) are r-zig-base's
## files; a gone row's directory is absent
bt <- kit[kit$group == "build-tools" & kit$source != "gone", ]
shared <- unique(kit_top(kit[kit$group == "base", ]))
shared <- shared[shared %in% kit_top(bt)]
kit_names <- list()
for (i in seq_len(nrow(bt))) {
    r <- bt[i, ]; top <- kit_top(r); sd <- kit_sub(r)
    pkg <- if (r$source == "built") r$tool else "r-zig"
    if (r$names == "@busybox.zig") {
        fl <- block(pkg, top)
        to <- sub("^file: [^ ]+ -> ([^ ]+) .*$", "\\1", fl[startsWith(fl, "file: ")])
        to <- to[dirname(to) == if (nzchar(sd)) sd else "."]
        n <- if (windows) sub("[.]exe$", "", basename(to)) else basename(to)
        other <- unlist(strsplit(bt$names[bt$dir == r$dir & bt$names != "@busybox.zig"], ",", fixed = TRUE))
        n <- setdiff(n, other)
    } else n <- strsplit(r$names, ",", fixed = TRUE)[[1L]]
    to <- paste0(if (nzchar(sd)) paste0(sd, "/"), n, exe)
    ok_rec <- vapply(to, function(t) recorded(pkg, NULL, t, top), NA)
    if (length(n) == 0L || !all(ok_rec))
        stop("kit.tsv's ", r$tool, ": ", top, "/SOURCES does not record ", pkg, "'s ", paste(to[!ok_rec], collapse = " "), if (length(n) == 0L) "(no names)")
    if (length(list.files(file.path(tc_dir, top, "LICENSES", pkg), recursive = TRUE)) == 0L)
        stop("kit.tsv's ", r$tool, ": ", top, "/LICENSES/", pkg, "/ is empty or missing")
    kit_names[[r$tool]] <- n
}
for (i in which(kit$group == "base" & kit_top(kit) %in% shared)) {
    r <- kit[i, ]
    f <- file.path(tc_dir, r$dir, paste0(strsplit(r$names, ",", fixed = TRUE)[[1L]], exe))
    if (!all(file.exists(f))) stop("kit.tsv's ", r$tool, ": no ", paste(f[!file.exists(f)], collapse = " "))
}
for (i in which(kit$source == "gone"))
    if (dir.exists(file.path(tc_dir, kit$dir[i]))) stop("kit.tsv's gone ", kit$tool[i], "/ is in ", tc_dir)
cat("build tools: the kit table's", nrow(bt), "build-tools rows,", length(unlist(kit_names)),
    "names, each SOURCES' file with its LICENSES:", paste(names(kit_names), collapse = " "), ": OK\n")

## each usr/bin name of the kit's build-tools rows is found on R's PATH in
## usr/bin (make_dir). R's Sys.which looks in System32 before PATH on
## Windows, so a name System32 has too (find, sort, ...: PHASE7 amendment
## Am6) is checked by its file, as is one that starts with no letter or
## digit ([); the paths compared normalised (8.3 names). gawk, a name
## packages' makefiles use, is rzig's applet of that name (b15 ND-4)
on_path <- unlist(kit_names[bt$tool[bt$dir == "usr/bin"]])
by_file <- (windows & file.exists(file.path(sys32, paste0(on_path, ".exe")))) | !grepl("^[A-Za-z0-9]", on_path)
for (n in on_path[by_file])
    if (!file.exists(file.path(make_dir, paste0(n, exe)))) stop(n, exe, " is not in ", make_dir)
for (n in on_path[!by_file]) {
    w <- Sys.which(n)
    if (!nzchar(w) || !same_path(shown(dirname(w)), shown(make_dir))) stop("Sys.which(\"", n, "\") is '", w, "', not in ", make_dir)
}
cat("build tools: the kit's", length(on_path), "usr/bin names are the group's on R's PATH (", sum(by_file), "by file:",
    paste(on_path[by_file], collapse = " "), "): OK\n")

## a name of a row in rcmd/ (R CMD's own tools: the group's pkgconf, the
## base's rzig as patch; W18-MS-D2 b) is first on R CMD's PATH and on no
## plain session's
rc <- kit[kit$dir == "rcmd" & kit$source != "gone", ]
if (nrow(rc) > 0L) {
    rb <- file.path(tc_dir, "rcmd")
    rn <- unlist(strsplit(rc$names, ",", fixed = TRUE))
    r <- run_to(file.path(R.home("bin"), "R"), c("CMD", "sh", "-c", shQuote(paste0("for n in ", paste(rn, collapse = " "), "; do command -v $n; done"))))
    stopifnot(r$status == 0L, length(r$out) == length(rn),
              normalizePath(r$out) == normalizePath(file.path(rb, rn)))
    for (n in rn) stopifnot(!startsWith(normalizePath(Sys.which(n), mustWork = FALSE), normalizePath(rb)))
    cat("build tools: rcmd's", paste(rn, collapse = " "), "first on R CMD's PATH only: OK\n")
}

## no compilers: the check names r-zig-compilers (127, through a file),
## with this env's programs alone, so no host zig is reached
narrow()
r <- run_to(cc, "--rzig-check"); cat(r$out, sep = "\n")
narrow(usr_bin = TRUE)
stopifnot(r$status == 127L, any(grepl("pixi add r-zig-compilers", r$out, fixed = TRUE)))
cat("build tools: no zig, the check names r-zig-compilers: OK\n")

## not on PATH (a check run outside R: R puts make_dir on PATH in R and
## under R CMD): the check names the group's make as R's own and the
## directory to put on PATH (b13-leftovers item 2; on Windows too since
## build 15, ND-3), then the text
empty <- file.path(d, "empty"); dir.create(empty)
Sys.setenv(PATH = paste(c(empty, if (windows) sys32), collapse = .Platform$path.sep))
r <- run_to(cc, "--rzig-check=build-tools"); cat(r$out, sep = "\n")
narrow(usr_bin = TRUE)
## (unix: "no make on PATH (MAKE=make); ...", R's Renviron sets MAKE)
line <- r$out[startsWith(r$out, "zig-cc: no make on PATH")]
own <- " is R's own, on PATH in R and under R CMD only: outside R, put "
stopifnot(r$status == 127L, length(line) == 1L, grepl(own, line, fixed = TRUE),
          same_path(shown(sub("^zig-cc: no make on PATH[^;]*; (.*) is R's own, .*$", "\\1", line)),
                    shown(file.path(make_dir, paste0("make", exe)))),
          same_path(shown(sub("^.* outside R, put (.*) on PATH$", "\\1", line)), shown(make_dir)),
          any(startsWith(r$out, "Building packages needs the r-zig build tools for R ")))
cat("build tools: make off PATH is named as R's own: OK\n")

## R's own sessions find the group's make with a PATH that lacks it
## (etc/Renviron; Windows' base Rprofile, zigbuild/tools/environ.zig)
Sys.setenv(PATH = paste(c(env_bin, if (windows) sys32 else c("/usr/bin", "/bin")), collapse = .Platform$path.sep))
## (its own line: R's startup warnings share the output, as in
## rattler-build's Windows test env, whose LC_* = C.UTF-8 R cannot set)
r <- run_to(file.path(R.home("bin"), paste0("Rscript", exe)), c("--vanilla", "-e", shQuote('writeLines(paste("make:", Sys.which("make")))')))
narrow(usr_bin = TRUE)
cat(r$out, sep = "\n")
w <- trimws(sub("^make: ", "", grep("^make: ", r$out, value = TRUE)))
stopifnot(r$status == 0L, length(w) == 1L, same_path(shown(dirname(w)), shown(make_dir)))
cat("build tools: R's session finds the group's make: OK\n")

## the group's make is SOURCES' file, with its licence, r-zig's patch and
## the SOURCE note in LICENSES/make/ (GPL-3.0-or-later: the complete
## source), and runs a makefile with $(shell) and a recipe (Windows: a
## line with a metacharacter through the group's sh, make's batch file). A
## line with none and no shell builtin first make starts itself, echo's
## too, so on Windows echo gets a backslash path whole, as from MSYS2's
## make (Rtools', build 14's), where unix make reads the backslashes as
## escapes, as sh does; a line with `~` (an 8.3 name) and one that starts
## with `unset` go to sh on every OS, as under MSYS2's make (patch 0001,
## b15-native CX-J1)
ver <- sub("^version: ", "", grep("^version: ", block("make"), value = TRUE))
mk <- file.path(ub, "bin", paste0("make", exe))
lic <- file.path(ub, "LICENSES", "make")
stopifnot(length(ver) == 1L, recorded("make", paste0("make", exe), paste0("bin/make", exe)),
          file.exists(file.path(lic, c("COPYING", "SOURCE"))),
          length(list.files(file.path(lic, "patches"), pattern = "[.]patch$")) >= 1L)
mf <- file.path(d, "Makefile.t")
writeLines(c("x := $(patsubst %.c,%.o,a.c b.c) $(shell echo s)",
             "all: ; @echo \"make $(MAKE_VERSION) $(x)\"",
             "\t@echo C:\\a\\b c\\d",
             "\t@echo C:\\PROGRA~1\\x",
             "\t@unset R_ZIG_NOPE"), mf)
r <- run_to(mk, c("-f", mf))
cat(r$out, sep = "\n")
stopifnot(r$status == 0L, identical(r$out, c(paste("make", ver, "a.o b.o s"),
                                             if (windows) "C:\\a\\b c\\d" else "C:ab cd",
                                             "C:PROGRA~1x")))
cat(paste0("build tools: the group's make is SOURCES' file with its source note and runs a makefile",
           if (windows) " (echo keeps C:\\a\\b)", ": OK\n"))

## zip (R CMD INSTALL --build, utils::zip; b14-l4 U4, WD11 a): SOURCES'
## file, and utils::zip() with R_ZIPCMD unset runs "zip" from PATH, the
## group's, on a host that may have none (python:*-slim)
stopifnot(recorded("zip", paste0("zip", exe), paste0("bin/zip", exe)),
          same_path(shown(dirname(Sys.which("zip"))), shown(make_dir)))
dir.create(file.path(d, "zipme"))
writeLines("r-zig", file.path(d, "zipme", "a.txt"))
owd <- setwd(d)
st <- utils::zip("z.zip", "zipme")
setwd(owd)
stopifnot(st == 0L, "zipme/a.txt" %in% utils::unzip(file.path(d, "z.zip"), list = TRUE)$Name)
cat("build tools: the group's zip is SOURCES' file and utils::zip() runs it: OK\n")

## R CMD config (rzig's, patch 0010; no make involved) reads Makeconf: CC
## is rzig's name, with -std=gnu23 after it on unix and $(M_ARCH) on
## Windows (PHASE4 Cc1)
r <- run_to(file.path(R.home("bin"), if (windows) "Rcmd.exe" else "R"), c(if (!windows) "CMD", "config", "CC"))
cat(r$out, sep = "\n")
cfg_cc <- strsplit(trimws(paste(r$out, collapse = " ")), " +")[[1]][1]
stopifnot(r$status == 0L, basename(dirname(cfg_cc)) == "toolchain",
          basename(cfg_cc) == if (windows) "gcc.exe" else "zig-cc")
cat("build tools: R CMD config CC is", cfg_cc, ": OK\n")

if (windows) {
    ## no MSYS DLL in usr/bin (binutils/, etc/ and native/ are the kit
    ## table's gone rows, checked above)
    stopifnot(length(list.files(make_dir, pattern = "^msys-.*[.]dll$", ignore.case = TRUE)) == 0L)

    ## busybox-w32 (b14-l4): busybox.exe under its own name alone (build
    ## 20: the shell and tools are rzig's applets; busybox keeps tar, gzip,
    ## unzip, xz and patch through the launcher), as usr/SOURCES records
    ## it, its licence, r-zig's patches and the SOURCE note in
    ## LICENSES/busybox-w32/ (GPL-2.0-only: the complete source); rzig as
    ## sh runs with System32 alone and says MINGW64_NT-* and Msys as
    ## MSYS2's MINGW64 shell (busybox's said MS/Windows, b17 ND-8); make
    ## says Windows32
    bb <- block("busybox-w32")
    names_bb <- sub("^file: busybox[.]exe -> bin/([^ ]+) .*$", "\\1", bb[startsWith(bb, "file: busybox.exe -> bin/")])
    lic <- file.path(ub, "LICENSES", "busybox-w32")
    stopifnot(setequal(names_bb, paste0(kit_names[["busybox-w32"]], exe)),
              file.exists(file.path(lic, c("LICENSE", "SOURCE"))),
              length(list.files(file.path(lic, "patches"), pattern = "[.]patch$")) >= 4L)
    Sys.setenv(PATH = sys32)
    r <- run_to(file.path(make_dir, "sh.exe"), c("-c", shQuote("uname -s; uname -o")))
    m <- run_to(file.path(make_dir, "make.exe"), "--version")
    narrow(usr_bin = TRUE)
    cat(r$out, m$out[1:2], sep = "\n")
    stopifnot(r$status == 0L, length(r$out) == 2L, startsWith(r$out[1L], "MINGW64_NT-"),
              identical(r$out[2L], "Msys"),
              m$status == 0L, any(grepl("Windows32", m$out, fixed = TRUE)))
    cat("build tools: busybox-w32 (", length(names_bb), "name), rzig's sh says MINGW64_NT and Msys, make Windows32: OK\n")

    ## the group's sh started by R from a Windows environment, a mixed-case
    ## ProgramData (R started from PowerShell, cmd or RStudio has one):
    ## rzig's sh keeps a name's spelling, as MSYS2's (busybox-w32's
    ## windows_env upper-cased every name until build 20; the applets'
    ## README, "On Windows"), and every value as R holds it, a backslash
    ## path whole (b15-native ND-J6 a), as under any other parent.
    ## Then ProgramData as R had it: its spelling, or none
    pdn <- grep("^programdata$", names(Sys.getenv()), ignore.case = TRUE, value = TRUE)
    pd <- Sys.getenv("PROGRAMDATA", "C:\\ProgramData")
    Sys.unsetenv("PROGRAMDATA")
    Sys.setenv(ProgramData = pd, rzig_winenv = "1", RZIG_BS = "C:\\a\\b c\\d")
    r <- run_to(file.path(make_dir, "sh.exe"), c("-c", shQuote('echo "$rzig_winenv|$RZIG_BS"')))
    Sys.unsetenv(c("ProgramData", "rzig_winenv", "RZIG_BS"))
    if (length(pdn)) do.call(Sys.setenv, structure(list(pd), names = pdn[1L]))
    cat(r$out, sep = "\n")
    stopifnot(r$status == 0L, identical(r$out, "1|C:\\a\\b c\\d"))
    cat("build tools: the group's sh started from a Windows environment keeps C:\\a\\b c\\d: OK\n")

    ## r-zig's applet launcher under every other applet name (b15 ND-D3
    ## a, ND-D6 a; build 20: it starts sh.exe --rzig-applet NAME) and the
    ## archivers' names (it starts busybox.exe NAME), and cygpath
    ## (ND-D5 a): usr/SOURCES' r-zig block (checked against the kit
    ## above), its MIT text; each started by R without sh (system2: CreateProcess), the
    ## launcher passing its arguments on unchanged (a separator with a
    ## space, quoted by shQuote) and by its 8.3 short name too (as R's
    ## Sys.which gives it, F-C11)
    names_l <- c(kit_names[["launcher"]], kit_names[["archivers"]])
    stopifnot(file.exists(file.path(ub, "LICENSES", "r-zig", "LICENSE")))
    owd <- setwd(d)
    writeBin(charToRaw("r-zig\n"), "ltail.txt")
    seq3 <- system2("seq", c("-s", shQuote(", "), "1", "3"), stdout = TRUE)
    awk <- system2("gawk", shQuote("BEGIN { print 6 * 7 }"), stdout = TRUE)
    np <- as.integer(system2("nproc", stdout = TRUE))
    sz <- system2("stat", c("-c", "%s", "ltail.txt"), stdout = TRUE)
    s384 <- system2(utils::shortPathName(file.path(make_dir, "sha384sum.exe")), "ltail.txt", stdout = TRUE)
    cyg <- c(system2("cygpath", c("-m", shQuote("/c/r z/x")), stdout = TRUE),
             system2("cygpath", c("-w", "C:/r/x"), stdout = TRUE),
             system2("cygpath", c("-u", "C:\\r\\x"), stdout = TRUE))
    setwd(owd)
    stopifnot(identical(seq3, "1, 2, 3"), identical(awk, "42"), length(np) == 1L, np >= 1L,
              identical(sz, "6"), length(s384) == 1L, grepl("^[0-9a-f]{96}  ltail.txt$", s384),
              identical(cyg, c("C:/r z/x", "C:\\r\\x", "C:/r/x")))
    cat("build tools: the launcher's", length(names_l), "names (gawk, seq, nproc, stat, sha384sum by its 8.3 name) and cygpath from R: OK\n")

    ## under R CMD (Rcmd_environ): the group's sh and make first on PATH,
    ## CONFIG_SHELL sh and CMAKE_GENERATOR Unix Makefiles (their defaults,
    ## unset here), and no MSYS DLL in a directory of R_ZIG_TOOLS_PATH
    ## (its four entries: the group's usr/bin and cmake/bin,
    ## R_ZIG_TOOLCHAIN_ENV's build tools, here R's own env's, then
    ## R_HOME/bin/toolchain, b16 B16-D57), and the
    ## dlltool rustc runs from PATH is rzig's in the group's usr/bin
    ## (b15-langs Q2 A). Rcmd.exe quotes an argument with a space without
    ## escaping a quote in it: the script has none
    Sys.setenv(PATH = paste(c(env_bin, sys32), collapse = ";"))
    r <- run_to(file.path(R.home("bin"), "Rcmd.exe"),
                c("sh", "-c", shQuote("uname -s; command -v sh; command -v make; echo $CONFIG_SHELL; echo $CMAKE_GENERATOR; echo $R_ZIG_TOOLS_PATH; command -v dlltool")))
    narrow(usr_bin = TRUE)
    cat(r$out, sep = "\n")
    fwd <- function(p) tolower(gsub("\\\\", "/", p))
    tools_path <- strsplit(r$out[6L], ";", fixed = TRUE)[[1]]
    stopifnot(r$status == 0L, length(r$out) == 7L, startsWith(r$out[1L], "MINGW64_NT-"),
              grepl("usr/bin/sh", fwd(r$out[2L]), fixed = TRUE),
              grepl("usr/bin/make", fwd(r$out[3L]), fixed = TRUE),
              r$out[4L] == "sh", r$out[5L] == "Unix Makefiles", length(tools_path) == 4L,
              !any(file.exists(file.path(tools_path, "msys-2.0.dll"))),
              grepl("bin/toolchain/usr/bin/dlltool", fwd(r$out[7L]), fixed = TRUE))
    cat("build tools: under R CMD, sh, make and dlltool are the group's, CONFIG_SHELL sh, CMAKE_GENERATOR Unix Makefiles, no MSYS DLL: OK\n")

    ## under R CMD (Rcmd_environ): PKG_CONFIG_PATH, unset, zig-libs'
    ## lib/pkgconfig (libs-zig-pixi's zig-* packages, feat-zig-libs), the
    ## zig-libs cache's (G36: R_ZIG_LIBS_CACHE, XDG_CACHE_HOME else
    ## LOCALAPPDATA, then r-zig/zig-libs/<triple>), then
    ## this env's Library/lib/pkgconfig and Library/share/pkgconfig, where
    ## pkg-config finds this env's .pc files (conda-forge's pkg-config,
    ## whose activation set it, is no longer a dependency);
    ## PKG_CONFIG_LIBDIR, R_TOOLS_SOFT and LOCAL_SOFT, unset, their zig-libs
    ## defaults (as scripts/verify-bundle.sh's pcpath.R); the group's
    ## pkg-config first on PATH
    pcs <- sub("[.]pc$", "", list.files(file.path(env_bin, "..", "lib", "pkgconfig"), pattern = "[.]pc$"))
    pc <- if ("zlib" %in% pcs) "zlib" else pcs[1L]
    rs <- file.path(d, "pc.R")
    writeLines(c('rh <- Sys.getenv("R_HOME")',
                 'zl <- paste0(rh, "/../../zig-libs/", R.version$arch, "-windows-gnu")',
                 'envpc <- paste0(rh, "/../../lib/pkgconfig;", rh, "/../../share/pkgconfig")',
                 'xc <- Sys.getenv("XDG_CACHE_HOME")',
                 'zc <- paste0(if (nzchar(xc)) xc else Sys.getenv("LOCALAPPDATA"), "/r-zig/zig-libs/", R.version$arch, "-windows-gnu")',
                 'zpc <- paste0(zl, "/lib/pkgconfig;", zc, "/lib/pkgconfig;")',
                 'want <- c(R_ZIG_LIBS_CACHE = zc,',
                 '          PKG_CONFIG_PATH = paste0(zpc, envpc),',
                 '          PKG_CONFIG_LIBDIR = paste0(zpc, envpc),',
                 '          R_TOOLS_SOFT = zl, LOCAL_SOFT = zl)',
                 'for (v in names(want)) { p <- Sys.getenv(v, NA); if (is.na(p) || p != want[[v]]) stop(v, " is \'", p, "\', not ", want[[v]]) }',
                 'cat("pkg-config:", Sys.which("pkg-config"), "\\n")',
                 'a <- commandArgs(TRUE)',
                 'if (length(a) && !is.na(a[1L])) quit(status = system2("pkg-config", c("--exists", "--print-errors", a[1L])))'), rs)
    vs <- c("PKG_CONFIG_PATH", "PKG_CONFIG_LIBDIR", "R_TOOLS_SOFT", "LOCAL_SOFT")
    old <- Sys.getenv(vs, NA, names = TRUE)
    Sys.unsetenv(vs)
    r <- run_to(file.path(R.home("bin"), "Rcmd.exe"), c("Rscript.exe", "--vanilla", shQuote(rs), if (!is.na(pc)) pc))
    for (v in vs) if (!is.na(old[[v]])) do.call(Sys.setenv, as.list(old[v]))
    cat(r$out, sep = "\n")
    w <- sub("^pkg-config: ", "", grep("^pkg-config: ", r$out, value = TRUE))
    stopifnot(r$status == 0L, length(w) == 1L, same_path(shown(dirname(w)), shown(make_dir)))
    cat("build tools: under R CMD, PKG_CONFIG_PATH is zig-libs', the zig-libs cache's, then this env's .pc directories, PKG_CONFIG_LIBDIR, R_TOOLS_SOFT and LOCAL_SOFT their zig-libs defaults",
        if (is.na(pc)) "(this env has no .pc file to look up)" else paste0("and pkg-config finds ", pc),
        ": OK\n")

    ## a checksum check as packages run it from R, without sh: arrow's
    ## tools/nixlibs.R runs `sha512sum --status -c FILE` (b14-review F-C9:
    ## long options), R starting it by its 8.3 name (F-C11; rzig's
    ## applet.nameFor and the launcher's long name)
    lf <- function(x, path) writeBin(charToRaw(paste0(x, "\n", collapse = "")), path)   # LF, as arrow ships them
    owd <- setwd(d)
    lf("r-zig", "sum.txt")
    sums <- system2("sha512sum", "sum.txt", stdout = TRUE)
    lf(sums, "good.sha512")
    lf(sub("^.", if (startsWith(sums, "0")) "1" else "0", sums), "bad.sha512")
    lf(system2("sha256sum", "sum.txt", stdout = TRUE), "good.sha256")
    good <- suppressWarnings(system2("sha512sum", c("--status", "-c", "good.sha512")))
    bad <- suppressWarnings(system2("sha512sum", c("--status", "-c", "bad.sha512"), stdout = FALSE, stderr = FALSE))
    good256 <- suppressWarnings(system2("sha256sum", c("--check", "--status", "good.sha256")))
    setwd(owd)
    stopifnot(length(sums) == 1L, grepl("^[0-9a-f]{128}  sum.txt$", sums), good == 0L, bad == 1L, good256 == 0L)
    cat("build tools: sha512sum --status -c from R (as arrow's nixlibs.R): OK\n")

    ## a tree past MAX_PATH (b15-native ND-LP1; rzig's applets, and
    ## busybox's tar through the launcher, patch 0004): a
    ## cargo target directory's depth, as gifski's and tok's makefiles
    ## remove one under R's TMPDIR, made, changed, copied, moved, archived,
    ## listed and removed by the group's tools through sh, then removed
    ## by its rm started by R (system2, as make starts a recipe line). Each
    ## path is checked by those tools, which need no LongPathsEnabled;
    ## R's file functions would (R is longPathAware only).
    top <- file.path(shown(d), "lp")
    deep <- file.path(top, "target/x86_64-pc-windows-gnu/release/build/winapi-x86_64-pc-windows-gnu/e56ace1753eaea47/out")
    while (nchar(deep) < 280L) deep <- file.path(deep, strrep("d", 40L))
    Sys.setenv(LP_TOP = top, LP_DEEP = deep)
    script <- c('set -e', 'mkdir -p "$LP_DEEP"', 'echo r-zig > "$LP_DEEP/f.txt"', 'touch "$LP_DEEP/g.o"',
                'sed -i s/r-zig/zig/ "$LP_DEEP/f.txt"', 'test "$(cat "$LP_DEEP/f.txt")" = zig',
                'cp -R "$LP_TOP/target" "$LP_TOP/copy"', 'mv "$LP_TOP/copy" "$LP_TOP/moved"',
                'cd "$LP_TOP"', 'tar -cf t.tar target', 'mkdir x', 'tar -xf t.tar -C x',
                'echo "files $(find . -type f | wc -l)"', 'rm -Rf moved', 'find x -name "*.o" -delete',
                'echo "left $(find x -type f | wc -l)"', 'rm -Rf x', 'ls "$LP_DEEP"')
    writeLines(script, file.path(d, "lp.sh"))
    r <- run_to(file.path(make_dir, "sh.exe"), shQuote(file.path(shown(d), "lp.sh")))
    cat(r$out, sep = "\n")
    stopifnot(nchar(deep) + nchar("/f.txt") > 260L, r$status == 0L,
              identical(r$out, c("files 7", "left 1", "f.txt", "g.o")))
    rm_st <- system2("rm", c("-Rf", shQuote(file.path(top, "target"))))
    r <- run_to(file.path(make_dir, "sh.exe"), c("-c", shQuote('test ! -e "$LP_TOP/target" && find "$LP_TOP" | wc -l')))
    Sys.unsetenv(c("LP_TOP", "LP_DEEP"))
    stopifnot(rm_st == 0L, r$status == 0L, identical(r$out, "2"))
    cat("build tools: the group's tools make, copy, move, archive and remove a tree of", nchar(deep) + 6L, "characters: OK\n")
}

## pkgconf, built from source (zigbuild/toolchain/pkgconf.zig) under the
## kit row's names in its directory: Windows' usr/bin, where Makeconf.win
## names a bare pkg-config (B43); linux's and macOS' rcmd/, R CMD's own
## tools (wave 19 G12, W18-MS-D2 b, W18-MS-D5 a). Its SOURCES block has the
## tarball's sha256, and each name runs with no PATH but System32 on
## Windows. In rcmd/ it has no default search path, and --libs leaves out
## Libs.private (on Windows pkgconf's default is beside the exe,
## personality.c)
pc <- kit_row("pkgconf")
pcd <- file.path(tc_dir, pc$dir)
stopifnot(any(grepl("^sha256: [0-9a-f]{64}$", block("pkgconf", kit_top(pc)))))
old_path <- Sys.getenv("PATH")
if (windows) Sys.setenv(PATH = sys32)
for (n in kit_names[["pkgconf"]]) {
    r <- run_to(file.path(pcd, paste0(n, exe)), "--version")
    stopifnot(r$status == 0L, length(r$out) > 0L)
}
Sys.setenv(PATH = old_path)
if (pc$dir == "rcmd") {
    r <- run_to(file.path(pcd, paste0("pkgconf", exe)), c("--variable", "pc_path", "pkg-config"))
    stopifnot(r$status == 0L, all(r$out == ""))
    pcdir <- file.path(d, "pc"); dir.create(pcdir)
    writeLines(c("prefix=/p", "Name: t", "Description: t", "Version: 1", "Libs: -L${prefix}/lib -lt",
                 "Libs.private: -lm", "Cflags: -I${prefix}/include"), file.path(pcdir, "t.pc"))
    Sys.setenv(PKG_CONFIG_LIBDIR = pcdir)
    r <- run_to(file.path(pcd, paste0("pkg-config", exe)), c("--libs", "t"))
    rst <- run_to(file.path(pcd, paste0("pkg-config", exe)), c("--static", "--libs", "t"))
    Sys.unsetenv("PKG_CONFIG_LIBDIR")
    stopifnot(identical(trimws(r$out), "-L/p/lib -lt"), identical(trimws(rst$out), "-L/p/lib -lt -lm"))
}
cat("build tools: pkgconf in", pc$dir, "as", paste(kit_names[["pkgconf"]], collapse = " "),
    if (pc$dir == "rcmd") "(R CMD's own, no default path, --libs without Libs.private)", ": OK\n")
