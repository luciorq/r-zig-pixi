## r-zig-slim + r-zig-build-tools (feat-standalone-toolchain B28, phase
## 4; b15 decision ND-D1 a): the package's own tools, built from their
## release sources with zig into R_HOME/bin/toolchain/usr/bin on every OS:
## GNU make (backlog L7; Windows since build 15) and Info-ZIP zip (b14-l4
## U4; linux and macOS since build 15, WD11 a); on Windows also
## busybox-w32 (sh, sed, awk, grep and coreutils, one exe with a copy per
## name; b14-l4) and pkgconf as pkgconf and pkg-config (B43), and no
## MSYS2 file (b15 ND-D1 e); on linux and macOS pkgconf as pkgconf and
## pkg-config in R_HOME/bin/toolchain/rcmd, R CMD's own tools (wave 19
## G12).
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
source(file.path(dirname(local({a <- commandArgs(FALSE)
    f <- c(sub("^--file=", "", grep("^--file=", a, value = TRUE)), a[which(a == "-f") + 1L])[1L]
    gsub("~+~", " ", f, fixed = TRUE)})), "test-env.R"))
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
## `@echo $($(VAR))`, from PATH itself (Windows: busybox's names in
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
## usr/SOURCES' block of a package
ub <- file.path(R.home(), "bin", "toolchain", "usr")
sources <- readLines(file.path(ub, "SOURCES"))
block <- function(pkg) {
    i <- match(paste("package:", pkg), sources)
    if (is.na(i)) stop("usr/SOURCES has no block for ", pkg)
    b <- sources[i:length(sources)]
    b[cumsum(b == "") == 0L]
}
## a built file is the one usr/SOURCES records (the package does not
## relink it: patchelf's rewrite crashed make on linux-aarch64,
## b13-make-aarch64 F1)
recorded <- function(pkg, from, to) {
    fl <- block(pkg)
    fl <- fl[startsWith(fl, paste0("file: ", from, " -> ", to, " "))]
    length(fl) == 1L && unname(tools::sha256sum(file.path(ub, to))) == sub("^.* ", "", fl)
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
## line with a metacharacter through busybox's sh, make's batch file). A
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
    ## no binutils/ any more: the binutils are rzig's names, r-zig-slim's
    ## (feat-win-zig-binutils); no etc/ (MSYS's mount table) or native/
    ## (build 14's opt-in) either, and no MSYS DLL in usr/bin
    tcdir <- file.path(R.home(), "bin", "toolchain")
    stopifnot(!dir.exists(file.path(tcdir, "binutils")), !dir.exists(file.path(tcdir, "etc")),
              !dir.exists(file.path(tcdir, "native")),
              length(list.files(make_dir, pattern = "^msys-.*[.]dll$", ignore.case = TRUE)) == 0L)

    ## Makeconf.win names a bare pkg-config (B43): the package's pkgconf,
    ## which the toolchain build compiles from source
    ## (zigbuild/toolchain/pkgconf.zig) into usr/bin as pkgconf.exe and
    ## pkg-config.exe; usr/SOURCES has its block, with each name's sha256,
    ## LICENSES/pkgconf/ its texts, and it runs with System32 alone
    stopifnot(any(grepl("^sha256: [0-9a-f]{64}$", block("pkgconf"))),
              recorded("pkgconf", "pkgconf.exe", "bin/pkgconf.exe"),
              recorded("pkgconf", "pkgconf.exe", "bin/pkg-config.exe"),
              length(list.files(file.path(ub, "LICENSES", "pkgconf"))) >= 2L)
    Sys.setenv(PATH = sys32)
    for (n in c("pkgconf", "pkg-config")) {
        r <- run_to(file.path(ub, "bin", paste0(n, ".exe")), "--version")
        stopifnot(r$status == 0L, length(r$out) > 0L)
    }
    narrow(usr_bin = TRUE)
    cat("build tools: usr/bin's pkgconf", r$out[1L], "under both names, with its SOURCES and LICENSES: OK\n")

    ## busybox-w32 (b14-l4): busybox.exe and its copies sh.exe and bash.exe
    ## (b15 ND-D6 a), as usr/SOURCES records them, its licence, r-zig's
    ## patches and the
    ## SOURCE note in LICENSES/busybox-w32/ (GPL-2.0-only: the complete
    ## source); sh runs with System32 alone and says MINGW64_NT-* as
    ## MSYS2's MINGW64 shell (r-zig's patch 0005; b17 ND-8) and MS/Windows
    ## for -o, which MSYS2's does not (Msys); make says Windows32
    bb <- block("busybox-w32")
    names_bb <- sub("^file: busybox[.]exe -> bin/([^ ]+) .*$", "\\1", bb[startsWith(bb, "file: busybox.exe -> bin/")])
    lic <- file.path(ub, "LICENSES", "busybox-w32")
    stopifnot(setequal(names_bb, c("busybox.exe", "sh.exe", "bash.exe")),
              all(vapply(names_bb, function(n) recorded("busybox-w32", "busybox.exe", paste0("bin/", n)), NA)),
              file.exists(file.path(lic, c("LICENSE", "SOURCE"))),
              length(list.files(file.path(lic, "patches"), pattern = "[.]patch$")) >= 4L)
    Sys.setenv(PATH = sys32)
    r <- run_to(file.path(make_dir, "sh.exe"), c("-c", shQuote("uname -s; uname -o")))
    m <- run_to(file.path(make_dir, "make.exe"), "--version")
    narrow(usr_bin = TRUE)
    cat(r$out, m$out[1:2], sep = "\n")
    stopifnot(r$status == 0L, length(r$out) == 2L, startsWith(r$out[1L], "MINGW64_NT-"),
              identical(r$out[2L], "MS/Windows"),
              m$status == 0L, any(grepl("Windows32", m$out, fixed = TRUE)))
    cat("build tools: busybox-w32 (", length(names_bb), "names), its sh says MINGW64_NT and MS/Windows, make Windows32: OK\n")

    ## busybox's sh started by R from a Windows environment, a mixed-case
    ## ProgramData (R started from PowerShell, cmd or RStudio has one;
    ## busybox-w32's windows_env): it upper-cases the names (the probe's)
    ## and keeps every value as R holds it, a backslash path whole
    ## (r-zig's patch 0001, b15-native ND-J6 a), as under any other parent.
    ## Then ProgramData as R had it: its spelling, or none
    pdn <- grep("^programdata$", names(Sys.getenv()), ignore.case = TRUE, value = TRUE)
    pd <- Sys.getenv("PROGRAMDATA", "C:\\ProgramData")
    Sys.unsetenv("PROGRAMDATA")
    Sys.setenv(ProgramData = pd, rzig_winenv = "1", RZIG_BS = "C:\\a\\b c\\d")
    r <- run_to(file.path(make_dir, "sh.exe"), c("-c", shQuote('echo "$RZIG_WINENV|$RZIG_BS"')))
    Sys.unsetenv(c("ProgramData", "rzig_winenv", "RZIG_BS"))
    if (length(pdn)) do.call(Sys.setenv, structure(list(pd), names = pdn[1L]))
    cat(r$out, sep = "\n")
    stopifnot(r$status == 0L, identical(r$out, "1|C:\\a\\b c\\d"))
    cat("build tools: busybox's sh started from a Windows environment keeps C:\\a\\b c\\d: OK\n")

    ## r-zig's applet launcher under every other busybox name (b15 ND-D3
    ## a, ND-D6 a: the hot names, the long tail and gawk), and cygpath
    ## (ND-D5 a): usr/SOURCES' r-zig block, its MIT
    ## text; each started by R without sh (system2: CreateProcess), the
    ## launcher passing its arguments on unchanged (a separator with a
    ## space, quoted by shQuote) and by its 8.3 short name too (as R's
    ## Sys.which gives it, F-C11)
    rz <- block("r-zig")
    names_l <- sub("^file: applet[.]exe -> bin/([^ ]+) .*$", "\\1", rz[startsWith(rz, "file: applet.exe -> bin/")])
    stopifnot(c("gawk.exe", "seq.exe", "nproc.exe", "stat.exe", "sha384sum.exe", "sha512sum.exe", "sed.exe", "rm.exe") %in% names_l,
              all(vapply(names_l, function(n) recorded("r-zig", "applet.exe", paste0("bin/", n)), NA)),
              recorded("r-zig", "cygpath.exe", "bin/cygpath.exe"),
              file.exists(file.path(ub, "LICENSES", "r-zig", "LICENSE")))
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
    cat("build tools: the launcher's", length(names_l), "names (gawk as awk, seq, nproc, stat, sha384sum by its 8.3 name) and cygpath from R: OK\n")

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
    ## lib/pkgconfig (libs-zig-pixi's zig-* packages, feat-zig-libs) then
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
                 'want <- c(PKG_CONFIG_PATH = paste0(zl, "/lib/pkgconfig;", envpc),',
                 '          PKG_CONFIG_LIBDIR = paste0(zl, "/lib/pkgconfig;", envpc),',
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
    cat("build tools: under R CMD, PKG_CONFIG_PATH is zig-libs' then this env's .pc directories, PKG_CONFIG_LIBDIR, R_TOOLS_SOFT and LOCAL_SOFT their zig-libs defaults",
        if (is.na(pc)) "(this env has no .pc file to look up)" else paste0("and pkg-config finds ", pc),
        ": OK\n")

    ## B39's names, the group's: R's Sys.which looks in System32 before
    ## PATH, so a name System32 has too (find, sort, ...: PHASE7 amendment
    ## Am6) is checked by its file, the rest through Sys.which, the paths
    ## compared normalised (8.3 names). gawk, a name packages' makefiles
    ## use, is busybox's awk (b15 ND-4)
    names <- c("sh", "bash", "make", "sed", "grep", "awk", "which", "find", "xargs", "patch", "tar",
               "basename", "rm", "cp", "mv", "mkdir", "cat", "tr", "sort", "uname", "chmod", "ln",
               "ls", "expr", "touch", "head", "tail", "wc", "env", "printf", "mktemp", "test")
    shadow <- file.exists(file.path(sys32, paste0(names, ".exe")))
    for (n in names[shadow])
        if (!file.exists(file.path(make_dir, paste0(n, ".exe")))) stop(n, ".exe is not in ", make_dir)
    for (n in names[!shadow]) {
        w <- Sys.which(n)
        if (!nzchar(w) || !same_path(shown(dirname(w)), shown(make_dir))) stop("Sys.which(\"", n, "\") is '", w, "', not in ", make_dir)
    }
    cat("build tools: B39's names are the group's (", sum(shadow), "by file, System32 has them:",
        paste(names[shadow], collapse = " "), "): OK\n")

    ## a checksum check as packages run it from R, without sh: arrow's
    ## tools/nixlibs.R runs `sha512sum --status -c FILE` (b14-review F-C9:
    ## busybox's long options, patch 0002), R starting it by its 8.3 name
    ## (F-C11, patch 0003)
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
    stopifnot(length(sums) == 1L, grepl("^[0-9a-f]{128}  sum.txt$", sums), good == 0L, bad == 1L, good256 == 0L,
              file.exists(file.path(make_dir, paste0(c("md5sum", "sha1sum", "sha256sum", "sha512sum"), ".exe"))))
    cat("build tools: sha512sum --status -c from R (as arrow's nixlibs.R): OK\n")

    ## a tree past MAX_PATH (busybox patch 0004, b15-native ND-LP1): a
    ## cargo target directory's depth, as gifski's and tok's makefiles
    ## remove one under R's TMPDIR, made, changed, copied, moved, archived,
    ## listed and removed by the group's busybox through sh, then removed
    ## by its rm started by R (system2, as make starts a recipe line). Each
    ## path is checked by busybox itself, which needs no LongPathsEnabled;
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
    cat("build tools: busybox makes, copies, moves, archives and removes a tree of", nchar(deep) + 6L, "characters: OK\n")
}

if (!windows) {
    ## pkgconf, R CMD's own tool on linux and macOS (wave 19 G12,
    ## W18-MS-D2 b, W18-MS-D5 a): the package's rcmd/pkgconf and
    ## rcmd/pkg-config, one exe as rcmd/SOURCES records it, its licence
    ## beside; R CMD finds it first on PATH, a plain session does not; it
    ## has no default search path, and --libs leaves out Libs.private
    rb <- file.path(R.home(), "bin", "toolchain", "rcmd")
    rs <- readLines(file.path(rb, "SOURCES"))
    i <- match("package: pkgconf", rs)
    stopifnot(!is.na(i))
    rs <- rs[i:length(rs)]
    rs <- rs[cumsum(rs == "") == 0L]
    for (n in c("pkgconf", "pkg-config")) {
        l <- rs[startsWith(rs, paste0("file: pkgconf -> ", n, " "))]
        stopifnot(length(l) == 1L, unname(tools::sha256sum(file.path(rb, n))) == sub("^.* ", "", l))
    }
    stopifnot(file.exists(file.path(rb, "LICENSES", "pkgconf", "COPYING")))
    r <- run_to(file.path(R.home("bin"), "R"), c("CMD", "sh", "-c", shQuote("command -v pkg-config")))
    stopifnot(r$status == 0L, length(r$out) == 1L,
              normalizePath(r$out) == normalizePath(file.path(rb, "pkg-config")))
    stopifnot(!startsWith(normalizePath(Sys.which("pkg-config"), mustWork = FALSE), normalizePath(rb)))
    r <- run_to(file.path(rb, "pkgconf"), c("--variable", "pc_path", "pkg-config"))
    stopifnot(r$status == 0L, all(r$out == ""))
    pcd <- file.path(d, "pc"); dir.create(pcd)
    writeLines(c("prefix=/p", "Name: t", "Description: t", "Version: 1", "Libs: -L${prefix}/lib -lt",
                 "Libs.private: -lm", "Cflags: -I${prefix}/include"), file.path(pcd, "t.pc"))
    Sys.setenv(PKG_CONFIG_LIBDIR = pcd)
    r <- run_to(file.path(rb, "pkg-config"), c("--libs", "t"))
    rst <- run_to(file.path(rb, "pkg-config"), c("--static", "--libs", "t"))
    Sys.unsetenv("PKG_CONFIG_LIBDIR")
    stopifnot(identical(trimws(r$out), "-L/p/lib -lt"), identical(trimws(rst$out), "-L/p/lib -lt -lm"))
    cat("build tools: rcmd's pkgconf, R CMD's pkg-config only, no default path, --libs without Libs.private: OK\n")
}
