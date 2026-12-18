#!/usr/bin/env python3
"""The Windows half of the wheel test (scripts/wheel-test.sh is unix's).

Installs the six r-zig wheels for win-64 or win-arm64 (make-wheel.py,
b13-env-ci L2; b15-wheel W4, W6) the way a pip user would, into fresh
venvs, and uses them
with the pixi env out of the picture: every R command runs with a
reduced environment (SYSTEMROOT, WINDIR, the temp, home and
LOCALAPPDATA dirs) and
PATH = the venv's Scripts plus System32 and Windows, so no host or env
make, sh or zig is reachable. The scenarios follow wheel-test.sh's, one
wheel at a time, and the checks both tests share are
scripts/wheel_checks.py's (b15-wheel W2):
  - r-zig alone (no ziglang): the R/Rscript console scripts and
    `python -m r_zig` run R; R_HOME is r_zig/R/lib/R; the one profile
    of every OS (the base and graphics, RC-D8: png, jpeg, tiff, cairo,
    NLS, ICU, libcurl and iconv, and png(), jpeg(), tiff() and svg()
    each draw a file; no tcltk, no library/translations and no
    R_HOME/Tcl; OpenMP: libomp.dll beside R.dll, and R's own regions
    right on four threads; until build 19 the Windows wheel had no
    cairo, ICU or OpenMP); rzig under its Windows names in
    R_HOME/bin/toolchain, no usr/; the per-user library and the 15
    checks of r_zig.pth's finder (wheel_checks.py; a registry R named);
    an HTTPS request through R's libcurl (a certificate error fails, an
    offline host skips); then recipe/test-preflight.R, r-zig-base's own
    test, with this R;
  - r-zig-recommended: recipe/test-recommended.R, then uninstalled
    (R_HOME/library holds the base packages alone again; W6);
  - + r-zig-compilers (brings ziglang, no make): a front end embedding R
    links with `R CMD config` through rzig and runs (wheel_checks.py
    frontend; W1); zig-fc with no flang stops with exit 127 and the
    compilers group's text; rzig ignores CONDA_PREFIX (its argv); R CMD
    INSTALL of a C and C++ package that calls BLAS goes through `rzig
    build` (RZIG_TRACE=1: `rzig build: tier 1`), loads, and a C++
    exception reaches R as an error; a package built with
    $(SHLIB_OPENMP_CFLAGS) runs 4 OpenMP threads (r-zig-compilers'
    omp.h and libomp.lib, r-zig's libomp.dll; RC-D5); the same C and
    C++ package with ZIG_BIN pointing
    nowhere and no zig on PATH (`python -m ziglang`, the venv's python;
    W12); a package with a Makevars rule stops in the preflight naming
    r-zig-build-tools and installs nothing; R CMD SHLIB with no make
    builds through rzig build, and of a Makevars rule stops with rzig's
    reason and the build tools' pip line;
  - + r-zig-build-tools: make is R_HOME/bin/toolchain/usr/bin/make.exe
    (Rcmd_environ's PATH); zip.exe is in the wheel, under Info-ZIP's
    licence, and `R CMD INSTALL --build` and utils::zip() use it (W3);
    the Makevars-rule package builds with it, and the C/C++ package
    through R_HOME/bin/R.exe with ZIG_BIN unset (Renviron.site finds
    ziglang next door) and R_ZIG_PKG_BUILDER=make;
  - + r-zig-toolchain, which brings r-zig-extras and PyPI's cmake: R with
    PATH = System32 finds that cmake through Rprofile.site, rzig's extras
    check passes and a configure.win that runs cmake installs (W4);
    r-zig-extras and r-zig-toolchain hold their .dist-info alone, and
    r-zig-compilers llvm-openmp's headers and libomp.lib
    (R_HOME/bin/toolchain/openmp/) too; a second venv gets the other
    four from dist/wheel with no index (ziglang and cmake first, from
    PyPI);
  - rpy2 from PyPI beside a fresh r-zig, venv not activated (W5);
  - uninstalling the four groups leaves R_HOME/bin/toolchain with
    rzig's names and its link object alone, and the C package still
    builds (ziglang stays); with ziglang uninstalled too,
    recipe/test-preflight.R again.
pip fetches ziglang, cmake and rpy2 from PyPI, so this needs network
(PIP_FIND_LINKS works as for wheel-test.sh). Run as `pixi run -e wheel
wheel-test` on Windows.
"""

from __future__ import annotations

import glob
import os
import shutil
import subprocess
import sys
import tempfile
import textwrap
import zipfile

ROOT = os.environ.get("PIXI_PROJECT_ROOT") or os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(0, os.path.join(ROOT, "scripts"))
import wheel_checks  # noqa: E402  (scripts/wheel_checks.py: the checks both wheel tests share)
R_VERSION = os.environ.get("R_VERSION") or sys.exit("wheel-test-windows: R_VERSION not set: run through `pixi run -e wheel wheel-test`")
RZIG_NAMES = ["gcc.exe", "g++.exe", "zig-fc.exe", "zig-ar.exe", "zig-ranlib.exe", "gcc-ar.exe", "gcc-ranlib.exe",
              "ar.exe", "ranlib.exe", "nm.exe", "objdump.exe", "strip.exe", "dlltool.exe", "windres.exe", "as.exe",
              "rzig.exe"]


def die(msg: str, log: str | None = None) -> None:
    if log:
        sys.stderr.write(log + "\n")
    sys.exit(f"error: {msg}")


def step(msg: str) -> None:
    print(f"== {msg}", flush=True)


def wheel_of(name: str, version: str) -> str:
    found = glob.glob(os.path.join(ROOT, "dist", "wheel", f"{name}-{version}-*-win_*.whl"))
    if len(found) != 1:
        die(f"expected exactly one {name}-{version} Windows wheel in dist/wheel, found {len(found)}: run `pixi run -e wheel wheel`")
    return found[0]


def version_of_wheels() -> str:
    """r-zig's version, <R version>.post<build> (b15-wheel W9), from its
    one Windows wheel's file name; every other name has the same."""
    found = [f for f in glob.glob(os.path.join(ROOT, "dist", "wheel", "r_zig-*-win_*.whl"))
             if os.path.basename(f).split("-")[1] == R_VERSION or os.path.basename(f).split("-")[1].startswith(R_VERSION + ".post")]
    if len(found) != 1:
        die(f"expected exactly one r_zig-{R_VERSION} Windows wheel in dist/wheel, found {len(found)}: run `pixi run -e wheel wheel`")
    return os.path.basename(found[0]).split("-")[1]


T = tempfile.mkdtemp(prefix="wheel-test-")
HOME = os.path.join(T, "home")
TMP = os.path.join(T, "tmp")
LOCALAPPDATA = os.path.join(HOME, "AppData", "Local")
for d in (HOME, TMP, LOCALAPPDATA):
    os.makedirs(d)
# pip's cache in the test's directory, removed with it: pip() runs with
# this environment, and its default is the user's %LOCALAPPDATA%\pip\Cache
# (b15-wheel F44). A caller's PIP_CACHE_DIR is kept.
os.environ.setdefault("PIP_CACHE_DIR", os.path.join(T, "pip-cache"))
SYSROOT = os.environ.get("SYSTEMROOT", r"C:\Windows")


def venv_scripts(venv: str) -> str:
    return os.path.join(venv, "Scripts")


def base_env(venv: str, **extra: str) -> dict[str, str]:
    """The reduced environment: no CONDA_PREFIX, no pixi PATH."""
    env = {
        # LOCALAPPDATA: zig's global cache directory (every Windows user
        # has one; hermetic-check.sh keeps it too)
        "SYSTEMROOT": SYSROOT, "WINDIR": SYSROOT, "USERPROFILE": HOME, "HOME": HOME, "LOCALAPPDATA": LOCALAPPDATA,
        "TEMP": TMP, "TMP": TMP, "TMPDIR": TMP, "LANG": "C.UTF-8",
        "PATH": os.pathsep.join([venv_scripts(venv), os.path.join(SYSROOT, "System32"), SYSROOT]),
    }
    env.update(extra)
    return env


def run(venv: str, args: list[str], ok: bool = True, cwd: str | None = None, **extra: str) -> tuple[int, str]:
    """args[0] is a console script of the venv or a path; output is
    returned (stdout and stderr together)."""
    exe = args[0]
    if not os.path.isabs(exe):
        cand = [os.path.join(venv_scripts(venv), exe + ext) for ext in (".exe", "")]
        exe = next((c for c in cand if os.path.isfile(c)), exe)
    p = subprocess.run([exe, *args[1:]], env=base_env(venv, **extra), cwd=cwd,
                       stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True, errors="replace")
    if ok and p.returncode != 0:
        die(f"{' '.join(args)} exited {p.returncode}", p.stdout)
    return p.returncode, p.stdout


def rscript(venv: str, code: str, **extra: str) -> str:
    f = os.path.join(T, "snippet.R")
    with open(f, "w", encoding="utf-8") as fh:
        fh.write(textwrap.dedent(code))
    _, out = run(venv, ["Rscript", f], **extra)
    print(out.rstrip())
    return out


def pip(venv: str, *args: str) -> str:
    p = subprocess.run([os.path.join(venv_scripts(venv), "python.exe"), "-m", "pip", "--disable-pip-version-check", *args],
                       stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True, errors="replace")
    if p.returncode != 0:
        die(f"pip {' '.join(args)} exited {p.returncode}", p.stdout)
    return p.stdout


def installed(venv: str, name: str) -> bool:
    return subprocess.run([os.path.join(venv_scripts(venv), "python.exe"), "-m", "pip", "show", name],
                          stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL).returncode == 0


def write(path: str, text: str) -> None:
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with open(path, "w", encoding="utf-8", newline="\n") as fh:
        fh.write(text)


def rpath(p: str) -> str:
    """A path as R reads it in a string literal."""
    return p.replace("\\", "/")


def main() -> None:
    ver = version_of_wheels()
    wheel, cc_wheel, bt_wheel, ex_wheel, tc_wheel, rec_wheel = (wheel_of(n, ver) for n in (
        "r_zig", "r_zig_compilers", "r_zig_build_tools", "r_zig_extras", "r_zig_toolchain", "r_zig_recommended"))
    venv = os.path.join(T, "venv")
    py = os.path.join(venv_scripts(venv), "python.exe")
    step(f"installing {os.path.basename(wheel)} alone into a fresh venv")
    subprocess.run([sys.executable, "-m", "venv", venv], check=True)
    pip(venv, "install", "--quiet", wheel)
    if installed(venv, "ziglang"):
        die("r-zig alone pulled in ziglang")

    # the test packages (wheel-test.sh's): C + C++ with BLAS; a Makevars
    # rule (a static library through $(AR)); C alone
    P = os.path.join(T, "src", "rzigwheeltest")
    write(os.path.join(P, "DESCRIPTION"), "Package: rzigwheeltest\nVersion: 0.1\nTitle: r-zig Wheel Contract Test\n"
          "Description: Compiled-code smoke test for the r-zig wheel.\nLicense: GPL-2\n"
          'Authors@R: person("r-zig-pixi", role = c("aut", "cre"), email = "noreply@example.com")\n')
    write(os.path.join(P, "NAMESPACE"), "useDynLib(rzigwheeltest, .registration = TRUE)\nexport(dot, cxx_sum, cxx_throw)\n")
    write(os.path.join(P, "R", "fns.R"), "dot <- function(x, y) .Call(C_dot, as.double(x), as.double(y))\n"
          "cxx_sum <- function(x) .Call(C_cxx_sum, as.double(x))\ncxx_throw <- function(x) .Call(C_cxx_throw, as.character(x))\n")
    write(os.path.join(P, "src", "dot.c"), textwrap.dedent("""\
        #include <R.h>
        #include <Rinternals.h>
        #include <R_ext/BLAS.h>
        #include <R_ext/Rdynload.h>
        SEXP cxx_sum(SEXP x);
        SEXP cxx_throw(SEXP x);
        static SEXP dot(SEXP x, SEXP y) {
            int n = LENGTH(x), one = 1;
            return ScalarReal(F77_CALL(ddot)(&n, REAL(x), &one, REAL(y), &one));
        }
        static const R_CallMethodDef calls[] = {
            {"C_dot", (DL_FUNC) &dot, 2}, {"C_cxx_sum", (DL_FUNC) &cxx_sum, 1},
            {"C_cxx_throw", (DL_FUNC) &cxx_throw, 1}, {NULL, NULL, 0}
        };
        void R_init_rzigwheeltest(DllInfo *dll) {
            R_registerRoutines(dll, NULL, calls, NULL, NULL);
            R_useDynamicSymbols(dll, FALSE);
        }
        """))
    write(os.path.join(P, "src", "sum.cpp"), textwrap.dedent("""\
        #include <cstdio>
        #include <numeric>
        #include <stdexcept>
        #include <string>
        #include <vector>
        #include <Rinternals.h>
        extern "C" SEXP cxx_sum(SEXP x) {
            std::vector<double> v(REAL(x), REAL(x) + LENGTH(x));
            return Rf_ScalarReal(std::accumulate(v.begin(), v.end(), 0.0));
        }
        static void thrower(const std::string &s) { throw std::runtime_error("cxx: " + s); }
        extern "C" SEXP cxx_throw(SEXP x) {
            char msg[256] = "";
            try { thrower(CHAR(STRING_ELT(x, 0))); } catch (const std::exception &e) { std::snprintf(msg, sizeof msg, "%s", e.what()); }
            Rf_error("%s", msg);
            return R_NilValue;
        }
        """))
    write(os.path.join(P, "src", "Makevars.win"), "PKG_LIBS = $(BLAS_LIBS) $(FLIBS)\n")
    A = os.path.join(T, "src", "rzigwheelar")
    write(os.path.join(A, "DESCRIPTION"), "Package: rzigwheelar\nVersion: 0.1\nTitle: Test\nDescription: Test package.\n"
          "License: MIT\nAuthor: r-zig\nMaintainer: r-zig <r-zig@example.org>\n")
    write(os.path.join(A, "NAMESPACE"), "useDynLib(rzigwheelar)\nexport(f)\n")
    write(os.path.join(A, "R", "f.R"), 'f <- function() .Call("rzigwheelar_f")\n')
    write(os.path.join(A, "src", "f.c"), "#include <Rinternals.h>\nint rzigwheelar_foo(void);\n"
          "SEXP rzigwheelar_f(void) { return ScalarInteger(rzigwheelar_foo()); }\n")
    write(os.path.join(A, "src", "foo", "foo.c"), "int rzigwheelar_foo(void) { return 42; }\n")
    write(os.path.join(A, "src", "Makevars.win"), "PKG_LIBS = foo/libfoo.a\n$(SHLIB): foo/libfoo.a\nfoo/libfoo.a: foo/foo.o\n"
          "\t$(AR) cr $@ foo/foo.o\n\t$(RANLIB) $@\n")
    PC = os.path.join(T, "src", "rzigwheelc")
    write(os.path.join(PC, "DESCRIPTION"), "Package: rzigwheelc\nVersion: 0.1\nTitle: r-zig Wheel C Test\nDescription: C only.\n"
          'License: GPL-2\nAuthors@R: person("r-zig-pixi", role = c("aut", "cre"), email = "noreply@example.com")\n')
    write(os.path.join(PC, "NAMESPACE"), "useDynLib(rzigwheelc, .registration = TRUE)\nexport(twice)\n")
    write(os.path.join(PC, "R", "fns.R"), "twice <- function(x) .Call(C_twice, as.double(x))\n")
    write(os.path.join(PC, "src", "twice.c"), "#include <R.h>\n#include <Rinternals.h>\n#include <R_ext/Rdynload.h>\n"
          "static SEXP twice(SEXP x) { return ScalarReal(2 * REAL(x)[0]); }\n"
          'static const R_CallMethodDef calls[] = {{"C_twice", (DL_FUNC) &twice, 1}, {NULL, NULL, 0}};\n'
          "void R_init_rzigwheelc(DllInfo *dll) { R_registerRoutines(dll, NULL, calls, NULL, NULL); R_useDynamicSymbols(dll, FALSE); }\n")
    # OpenMP through R's own flags (wheel-test.sh's rzigwheelomp): the
    # threads of a 4-thread team, and a sum
    PO = os.path.join(T, "src", "rzigwheelomp")
    write(os.path.join(PO, "DESCRIPTION"), "Package: rzigwheelomp\nVersion: 0.1\nTitle: r-zig Wheel OpenMP Test\n"
          "Description: OpenMP smoke test for the r-zig wheel.\nLicense: GPL-2\n"
          'Authors@R: person("r-zig-pixi", role = c("aut", "cre"), email = "noreply@example.com")\n')
    write(os.path.join(PO, "NAMESPACE"), "useDynLib(rzigwheelomp, .registration = TRUE)\n")
    write(os.path.join(PO, "src", "omp.c"), textwrap.dedent("""\
        /* omp.h first: Rinternals.h's `match` macro breaks its declare variant */
        #ifdef _OPENMP
        #include <omp.h>
        #endif
        #include <R.h>
        #include <Rinternals.h>
        #include <R_ext/Rdynload.h>
        /* c(threads in a 4-thread team (0: no OpenMP), sum of 0..n-1) */
        static SEXP omp_probe(SEXP n) {
            int N = asInteger(n), threads = 0;
            double s = 0;
        #ifdef _OPENMP
        #pragma omp parallel num_threads(4)
            {
        #pragma omp single
                threads = omp_get_num_threads();
            }
        #pragma omp parallel for num_threads(4) reduction(+:s)
        #endif
            for (int i = 0; i < N; i++) s += i;
            SEXP r = PROTECT(allocVector(REALSXP, 2));
            REAL(r)[0] = threads; REAL(r)[1] = s;
            UNPROTECT(1);
            return r;
        }
        static const R_CallMethodDef calls[] = {{"omp_probe", (DL_FUNC) &omp_probe, 1}, {NULL, NULL, 0}};
        void R_init_rzigwheelomp(DllInfo *dll) { R_registerRoutines(dll, NULL, calls, NULL, NULL); R_useDynamicSymbols(dll, FALSE); }
        """))
    write(os.path.join(PO, "src", "Makevars.win"), "PKG_CFLAGS = $(SHLIB_OPENMP_CFLAGS)\nPKG_LIBS = $(SHLIB_OPENMP_CFLAGS)\n")
    libs = {n: os.path.join(T, n) for n in ("lib1", "lib2", "lib3", "lib6", "lib7", "libx", "libz")}
    for d in libs.values():
        os.makedirs(d)

    step("console scripts")
    print(run(venv, ["R", "--version"])[1].splitlines()[0])
    print(run(venv, ["python", "-m", "r_zig", "--version"])[1].splitlines()[0])
    r_home = run(venv, ["python", "-c", "import r_zig; print(r_zig.r_home())"])[1].strip()
    tc = os.path.join(r_home, "bin", "toolchain")
    print("r_home:", r_home)

    # One profile on every OS (wheel-test.sh's): the wheel is the base and
    # the graphics add-on (RC-D8), without the translations and tcltk
    # add-ons' files. Until build 19 the Windows wheel wrapped the minimal
    # variant (no cairo, no ICU, no OpenMP). png, jpeg and tiff are
    # grDevices.dll's on Windows (RC-D9), cairo winCairo.dll's.
    step("capability profile, and rzig in the base")
    rscript(venv, f"""
        caps <- capabilities()
        want <- c("png", "jpeg", "tiff", "cairo", "NLS", "ICU", "libcurl", "iconv")
        if (!all(caps[want])) stop("capabilities() FALSE: ", paste(want[!caps[want]], collapse = " "))
        stopifnot(!caps[["tcltk"]], inherits(try(suppressWarnings(library(tcltk)), silent = TRUE), "try-error"))
        stopifnot(!dir.exists(file.path(R.home(), "library", "tcltk")), !dir.exists(file.path(R.home(), "library", "translations")),
                  !dir.exists(file.path(R.home(), "Tcl")))
        stopifnot(grepl("/r_zig/R/lib/R$", R.home()))
        tc <- file.path(R.home(), "bin", "toolchain")
        stopifnot(file.exists(file.path(tc, c({", ".join(repr(n) for n in RZIG_NAMES)}))), !dir.exists(file.path(tc, "usr")))
        # R's PATH keeps the backslashes of the one it started with (an
        # unquoted PATH expansion in Renviron.site dropped them: b15-wheel F20)
        stopifnot(nzchar(Sys.which("cmd")))
        set.seed(1); m <- matrix(rnorm(64), 8)
        stopifnot(max(abs(solve(m) %*% m - diag(8))) < 1e-9)
        cat("profile OK\\n")
    """)

    # Each bitmap device and svg() (cairo) draws a file that starts as its
    # format does; and OpenMP: libomp.dll is beside R.dll, which imports
    # it, and R's own regions (colSums(), dist()), one thread unless R is
    # told (R_num_math_threads, RC-F1), are right on four, against the
    # same numbers from BLAS
    step("the devices draw; OpenMP in R (libomp.dll beside R.dll)")
    rscript(venv, """
        d <- tempfile("dev"); dir.create(d)
        starts <- list(png = as.raw(c(0x89, 0x50, 0x4e, 0x47)), jpeg = as.raw(c(0xff, 0xd8, 0xff)),
                       tiff = list(as.raw(c(0x49, 0x49, 0x2a, 0x00)), as.raw(c(0x4d, 0x4d, 0x00, 0x2a))), svg = charToRaw("<?xml"))
        for (dev in names(starts)) {
          f <- file.path(d, paste0("plot.", dev))
          get(dev)(f); plot(1:10, main = "r-zig"); invisible(dev.off())
          if (!file.exists(f) || file.size(f) < 1000) stop(dev, "() drew no file")
          b <- readBin(f, "raw", 8L)
          if (!any(vapply(if (is.list(starts[[dev]])) starts[[dev]] else list(starts[[dev]]),
                          function(s) identical(b[seq_along(s)], s), NA)))
            stop(dev, "() wrote a file that does not start as its format does")
          cat(dev, "() drew ", file.size(f), " bytes\\n", sep = "")
        }
        omp <- file.path(R.home("bin"), "libomp.dll")
        if (!file.exists(omp)) stop("no ", omp, " (OpenMP on every OS, RC-D5)")
        invisible(.Internal(setMaxNumMathThreads(4L))); invisible(.Internal(setNumMathThreads(4L)))
        stopifnot(.Internal(setNumMathThreads(4L)) == 4L)
        set.seed(2); x <- matrix(runif(600 * 40), 600)
        g <- tcrossprod(x); s <- diag(g)
        ref <- sqrt(outer(s, s, "+") - 2 * g)[lower.tri(g)]
        stopifnot(max(abs(as.vector(dist(x)) - ref)) < 1e-8, max(abs(colSums(x) - as.vector(rep(1, 600) %*% x))) < 1e-8)
        cat("ok: OpenMP on,", normalizePath(omp), "; the OpenMP regions of R itself right on 4 threads\\n")
    """)

    step("the per-user library: created at the first start, used by install.packages() (b14-l5 U5; wheel_checks.py)")
    wheel_checks.user_library(py, os.path.join(T, "checks"))
    step("rpy2 finds this R when it would find no other (r_zig.pth; b14-l5 D25-D27; wheel_checks.py)")
    wheel_checks.finder(py, r_home, os.path.join(T, "finder"))

    step("TLS: an HTTPS request through R's libcurl (no CA bundle in the Windows tree)")
    rscript(venv, """
        r <- tryCatch({ curlGetHeaders("https://cloud.r-project.org/", timeout = 20L); "ok" },
                      error = function(e) conditionMessage(e))
        if (identical(r, "ok")) cat("TLS: requests OK\\n") else
          if (grepl("certificate|SSL|schannel", r, ignore.case = TRUE)) stop("TLS: ", r) else cat("TLS: skipped (offline?):", r, "\\n")
    """)

    step("r-zig alone: r-zig-base's own test (recipe/test-preflight.R)")
    print(run(venv, ["Rscript", os.path.join(ROOT, "recipe", "test-preflight.R")])[1].rstrip())

    step(f"+ {os.path.basename(rec_wheel)}: r-zig-recommended's own test (recipe/test-recommended.R), then uninstalled (b15-wheel W6)")
    lib_dir = os.path.join(r_home, "library")

    def lib_pkgs() -> list[str]:
        # (pip may leave a package's empty directories, C32)
        return sorted(d for d in os.listdir(lib_dir) if any(fs for _, _, fs in os.walk(os.path.join(lib_dir, d))))
    base_pkgs = lib_pkgs()
    pip(venv, "install", "--quiet", rec_wheel)
    print(run(venv, ["Rscript", os.path.join(ROOT, "recipe", "test-recommended.R")])[1].rstrip())
    pip(venv, "uninstall", "--quiet", "-y", "r-zig-recommended")
    if lib_pkgs() != base_pkgs:
        die(f"R_HOME/library after uninstalling r-zig-recommended holds {lib_pkgs()}, not the base's {base_pkgs}")
    print("ok: r-zig-recommended installed, tested and uninstalled; R_HOME/library holds the base packages alone again")

    step(f"+ {os.path.basename(cc_wheel)} (+ ziglang from PyPI)")
    pip(venv, "install", "--quiet", cc_wheel)
    if not installed(venv, "ziglang"):
        die("r-zig-compilers did not bring ziglang")
    if os.path.exists(os.path.join(tc, "usr")):
        die(f"r-zig-compilers brought {tc}\\usr")
    zig = run(venv, ["python", "-c", "import r_zig; print(r_zig.zig_bin())"])[1].strip()

    step("a front end that embeds R, linked with R CMD config (b15-wheel W1, F46; wheel_checks.py)")
    wheel_checks.frontend(py, os.path.join(T, "frontend"), host=False)

    # wheel-test.sh's: zig-fc is the base's rzig, and with no flang (none
    # on PyPI, none on this PATH) a Fortran compile stops at once, exit
    # 127, with rzig's compilers text, whose pip line says PyPI has none
    step("zig-fc: the base's, and with no flang it stops naming flang")
    with open(os.path.join(tc, "zig-fc.exe"), "rb") as a, open(os.path.join(tc, "gcc.exe"), "rb") as b:
        if a.read() != b.read():
            die(f"{tc}\\zig-fc.exe is not the same rzig as gcc.exe")
    write(os.path.join(T, "nofc.f"), "      end\n")
    rc, log = run(venv, [os.path.join(tc, "zig-fc.exe"), "-c", "nofc.f", "-o", "nofc.o"], ok=False, cwd=T, ZIG_BIN=zig)
    if (rc != 127 or not log.startswith(("zig-fc: no flang (", "zig-fc.exe: no flang (")) or "flang and the OpenMP files" not in log
            or "pip install r-zig-compilers (zig only: PyPI has no Fortran compiler)" not in log):
        die(f"zig-fc with no flang: exit {rc}, or not the compilers group's text (flang and the OpenMP files; pip: no Fortran compiler)", log)
    print(f"ok: exit 127: {log.splitlines()[0]}")

    # wheel-test.sh's decoy, its argv part (feat-no-host-paths F3b): an
    # activated env R is not installed in adds nothing to rzig's commands
    step("CONDA_PREFIX ignored by the compilers (rzig, feat-no-host-paths F3b): rzig's link line")
    decoy = os.path.join(T, "decoy")
    for d in ("conda-meta", "include", "lib", os.path.join("Library", "include"), os.path.join("Library", "lib")):
        os.makedirs(os.path.join(decoy, d), exist_ok=True)
    _, argv = run(venv, [os.path.join(tc, "gcc.exe"), "-shared", "-o", "x.dll", "x.o", "-lz"], ok=False, cwd=T,
                  CONDA_PREFIX=decoy, RZIG_PRINT_ARGV="1", ZIG_BIN=zig)
    if not argv.strip() or decoy.lower() in argv.lower() or rpath(decoy).lower() in argv.lower() or "-rpath" in argv:
        die("rzig's link line names CONDA_PREFIX, or an rpath, or is empty", argv)
    print("ok: rzig's link line names no CONDA_PREFIX and no rpath")

    step("R CMD INSTALL via the console script (ZIG_BIN from import ziglang), no make on PATH: rzig build")
    _, log = run(venv, ["R", "CMD", "INSTALL", "--preclean", "-l", libs["lib1"], P], RZIG_TRACE="1")
    if "rzig build: tier 1" not in log:
        die("the console-script install did not build through rzig build (no 'rzig build: tier 1' in its log)", log)
    rscript(venv, f"""
        library(rzigwheeltest, lib.loc = '{rpath(libs["lib1"])}')
        stopifnot(dot(1:3, 4:6) == 32, cxx_sum(1:10) == 55)
        e <- tryCatch(cxx_throw('boom'), error = conditionMessage)
        stopifnot(identical(e, 'cxx: boom'))
        cat('compiled package OK (console script; a C++ exception caught)\\n')
    """)

    # wheel-test.sh's: $(SHLIB_OPENMP_CFLAGS), a Makevars.win that only
    # sets variables (rzig build, no make): 4 threads in the wheel's
    # libomp.dll, with r-zig-compilers' omp.h and libomp.lib (RC-D5)
    step("a package built with $(SHLIB_OPENMP_CFLAGS): 4 OpenMP threads")
    run(venv, ["R", "CMD", "INSTALL", "--preclean", "-l", libs["lib1"], PO])
    rscript(venv, f"""
        invisible(loadNamespace('rzigwheelomp', lib.loc = '{rpath(libs["lib1"])}'))
        r <- .Call(getNativeSymbolInfo('omp_probe', 'rzigwheelomp'), 100000L)
        stopifnot(r[2] == 4999950000)
        if (r[1] != 4) stop('OpenMP threads: ', r[1], ', want 4')
        cat('ok: OpenMP package', r[1], 'threads\\n')
    """)

    # rzig's last resort, a python with ziglang on PATH: a Windows venv
    # has python.exe and no python3.exe (b15-wheel W12)
    step("R CMD INSTALL with ZIG_BIN pointing nowhere and no zig on PATH (python -m ziglang, the venv's python): rzig build")
    # the zig found is that one, not an earlier lookup's (find_zig.zig)
    _, log = run(venv, [os.path.join(tc, "gcc.exe"), "--rzig-check"], ZIG_BIN="C:/nonexistent/zig.exe")
    want = (os.path.join(venv_scripts(venv), "python.exe") + " -m ziglang").replace("\\", "/").lower()
    if want not in log.replace("\\", "/").lower():
        die(f"rzig's compilers check did not find zig as {want}", log)
    print(f"ok: {log.strip().splitlines()[0]}")
    _, log = run(venv, [os.path.join(r_home, "bin", "R.exe"), "CMD", "INSTALL", "--preclean", "-l", libs["lib3"], P],
                 ZIG_BIN="C:/nonexistent/zig.exe", RZIG_TRACE="1")
    if "rzig build: tier 1" not in log:
        die("the python -m ziglang install did not build through rzig build (no 'rzig build: tier 1' in its log)", log)
    rscript(venv, f"library(rzigwheeltest, lib.loc = '{rpath(libs['lib3'])}'); stopifnot(dot(1:3, 4:6) == 32, cxx_sum(1:10) == 55); "
                  "cat('compiled package OK (python -m ziglang fallback)\\n')")

    step("a package that needs make (a Makevars rule), with no build tools: the preflight stops")
    rc, log = run(venv, ["R", "CMD", "INSTALL", "-l", libs["lib6"], A], ok=False)
    if rc == 0:
        die("the Makevars-rule package installed with no make", log)
    # rzig's reason, the build-tools group's text with its pip line, and
    # 0009's stop [tests-T11]; nothing installed
    if ("rzigwheelar needs make" not in log or "  pip:         pip install r-zig-build-tools" not in log
            or "which is incomplete (see above)" not in log or os.path.exists(os.path.join(libs["lib6"], "rzigwheelar"))):
        die("the Makevars-rule package did not stop in the preflight naming r-zig-build-tools", log)
    print("ok: stops naming r-zig-build-tools")

    # wheel-test.sh's R CMD SHLIB with no make (feat-shlib-rzig-build):
    # pkgbuild's probe shape and a C++ file build through rzig build and
    # load; a Makevars rule stops with rzig's reason, "no make on PATH"
    # and the build tools' pip line, and builds nothing
    step("R CMD SHLIB with no make on PATH: rzig build")
    S = os.path.join(T, "shlib")
    write(os.path.join(S, "probe", "foo.c"), "void foo(int *bar) { *bar = 1; }\n")
    write(os.path.join(S, "probe", "junk.c"), "this is not C (\n")
    write(os.path.join(S, "cx", "cx.cpp"), '#include <string>\n#include <R.h>\n#include <Rinternals.h>\n'
          'extern "C" SEXP cx(void) { std::string s("r-zig"); return ScalarInteger((int) s.size()); }\n')
    write(os.path.join(S, "rule", "x.c"), "void x(int *n) { *n = 1; }\n")
    write(os.path.join(S, "rule", "Makevars"), "all: $(SHLIB) extra\nextra:\n\t@echo extra\n")
    for d, args in (("probe", ["foo.c"]), ("cx", ["-o", "cx.dll", "cx.cpp"])):
        _, log = run(venv, ["R", "CMD", "SHLIB", *args], cwd=os.path.join(S, d), RZIG_TRACE="1")
        if "rzig build: R CMD SHLIB, tier 1" not in log:
            die(f"R CMD SHLIB ({d}) did not build through rzig build", log)
    if os.path.exists(os.path.join(S, "probe", "foo.o")) or os.path.exists(os.path.join(S, "cx", "cx.o")):
        die("R CMD SHLIB through rzig build left an object beside its sources")
    rscript(venv, f"""
        dyn.load('{rpath(os.path.join(S, "probe", "foo.dll"))}'); dyn.load('{rpath(os.path.join(S, "cx", "cx.dll"))}')
        stopifnot(.C('foo', 0L)[[1]] == 1L, .Call('cx') == 5L)
        cat('R CMD SHLIB libraries load\\n')
    """)
    rc, log = run(venv, ["R", "CMD", "SHLIB", "x.c"], ok=False, cwd=os.path.join(S, "rule"))
    if (rc == 0 or "x.dll needs make: Makevars has a rule or target line" not in log or "no make on PATH" not in log
            or "  pip:         pip install r-zig-build-tools; r-zig-toolchain installs every group" not in log
            or os.path.exists(os.path.join(S, "rule", "x.dll")) or os.path.exists(os.path.join(S, "rule", "x.o"))):
        die("R CMD SHLIB of a Makevars rule did not stop with rzig's reason and the build tools' pip line, or built something", log)
    print("ok: foo.c and a C++ file build through rzig build and load; a Makevars rule stops naming r-zig-build-tools")

    step(f"+ {os.path.basename(bt_wheel)}")
    pip(venv, "install", "--quiet", bt_wheel)
    rscript(venv, """
        mk <- Sys.which("make")
        stopifnot(nzchar(mk), file.exists(mk),
                  endsWith(tolower(normalizePath(mk, winslash = "/")), "/bin/toolchain/usr/bin/make.exe"))
        cat("make =", mk, "\\n")
    """)

    # Rust on Windows (b15-langs Q2 A, L4): rzig as rustc's dlltool, which
    # the wheels ship with the build tools (the toolchain build's, backlog
    # N15-17): installed, its --version is rzig's, the same as the r-zig
    # wheel's R_HOME/bin/toolchain/dlltool.exe (rzig and the zig that built
    # it); and R's etc/x64/Makevars.site (win-arm64: etc/Makevars.site, R
    # has no sub-architecture there), CARGO_LINKER for packages whose
    # Makevars.win exports it to cargo, in the r-zig wheel. The arch is the
    # wheel's tag, not the host Python's (an x64 Python runs on arm64).
    rarch = "" if wheel.endswith("win_arm64.whl") else "/x64"
    step(f"Rust: r-zig-build-tools' usr/bin/dlltool.exe is rzig; r-zig has etc{rarch}/Makevars.site")
    site = f"r_zig/R/lib/R/etc{rarch}/Makevars.site"
    with zipfile.ZipFile(wheel) as z:
        site_lines = z.read(site).decode().splitlines() if site in z.namelist() else []
    dt = rscript(venv, """
        tc <- file.path(R.home(), "bin", "toolchain")
        v <- function(f) if (file.exists(f)) system2(f, "--version", stdout = TRUE) else "(missing)"
        got <- v(file.path(tc, "usr", "bin", "dlltool.exe"))
        want <- v(file.path(tc, "dlltool.exe"))
        if (!startsWith(got[1], "GNU-compatible dlltool (rzig, ") || !identical(got, want))
            stop("usr/bin/dlltool.exe --version says '", got[1], "', R's rzig '", want[1], "'")
        cat(got[1], "\n")
    """).strip()
    if "CARGO_LINKER = $(or $(R_ZIG_CARGO_LINKER),$(R_HOME)/bin/toolchain/gcc.exe)" not in site_lines:
        die(f"r-zig has no {site} with R's CARGO_LINKER line: {site_lines}")
    print(f"ok: dlltool.exe is rzig ({dt}), Makevars.site sets CARGO_LINKER")

    # zip (Info-ZIP, built with zig) is the build-tools group's on Windows
    # (b14-l4 U4): in the wheel's RECORD, under its licence, and what R CMD
    # INSTALL --build and utils::zip() run (b15-wheel W3)
    step("zip: in r-zig-build-tools under Info-ZIP's licence; R CMD INSTALL --build and utils::zip() use it")
    with zipfile.ZipFile(bt_wheel) as z:
        names = z.namelist()
        meta = z.read(next(n for n in names if n.endswith(".dist-info/METADATA"))).decode()
    lic = next((line for line in meta.splitlines() if line.startswith("License: ")), "")
    if ("r_zig/R/lib/R/bin/toolchain/usr/bin/zip.exe" not in names or "Info-ZIP" not in lic
            or not any(n.endswith(".dist-info/licenses/zip/LICENSE") for n in names)):
        die(f"r-zig-build-tools has no usr/bin/zip.exe, no Info-ZIP in its License ({lic}), or no licenses/zip/LICENSE")
    build_dir = os.path.join(T, "build")
    os.makedirs(build_dir)
    run(venv, ["R", "CMD", "INSTALL", "--build", "-l", libs["libz"], PC], cwd=build_dir)
    with zipfile.ZipFile(os.path.join(build_dir, "rzigwheelc_0.1.zip")) as z:
        built = z.namelist()
    if "rzigwheelc/DESCRIPTION" not in built or f"rzigwheelc/libs{rarch}/rzigwheelc.dll" not in built:
        die(f"rzigwheelc_0.1.zip lacks rzigwheelc/DESCRIPTION or rzigwheelc/libs{rarch}/rzigwheelc.dll: {built}")
    rscript(venv, f"""
        setwd('{rpath(build_dir)}'); dir.create('zd'); writeLines('x', 'zd/a.txt')
        stopifnot(utils::zip('z.zip', 'zd', flags = '-r9Xq') == 0L, 'zd/a.txt' %in% utils::unzip('z.zip', list = TRUE)$Name)
        cat('utils::zip():', Sys.which('zip'), '\\n')
    """)
    print("ok: zip.exe in the wheel (License: Info-ZIP); R CMD INSTALL --build wrote rzigwheelc_0.1.zip; utils::zip() works")

    # the build tools are busybox-w32's sh and the rest, built with zig for
    # this platform, no MSYS2 file (b15-native ND-10, ND-D1 a): R CMD's sh
    # says MINGW64_NT-* (busybox patch 0005, b17 ND-8), MS/Windows (not
    # MSYS2's Msys) and this machine's arch, gawk is busybox's awk through
    # r-zig's applet launcher, and no installed wheel's RECORD names an
    # MSYS DLL
    step("the build tools: busybox-w32's sh (MINGW64_NT, MS/Windows), gawk, no MSYS DLL in any wheel")
    _, out = run(venv, ["R", "CMD", "sh", "-c", "uname -s; uname -o; uname -m; echo 'a b' | gawk '{ print $2 }'"])
    want_m = "aarch64" if "arm64" in os.path.basename(bt_wheel) else "x86_64"
    got = out.replace("\r", "").split()
    if len(got) != 4 or not got[0].startswith("MINGW64_NT-") or got[1:] != ["MS/Windows", want_m, "b"]:
        die(f"R CMD sh says {out!r}, not MINGW64_NT-*, MS/Windows, {want_m} and gawk's b")
    msys = []
    for w in (wheel, cc_wheel, bt_wheel, ex_wheel, tc_wheel, rec_wheel):
        with zipfile.ZipFile(w) as z:
            msys += [f"{os.path.basename(w)}: {n}" for n in z.namelist()
                     if os.path.basename(n).lower().startswith("msys-") and n.lower().endswith(".dll")]
    if msys:
        die("an MSYS DLL in the wheels: " + ", ".join(msys))
    print(f"ok: R CMD sh says {got[0]} MS/Windows {want_m}; gawk answers; no MSYS DLL in the wheels")

    step("the Makevars-rule package, built by the wheel's make")
    _, log = run(venv, ["R", "CMD", "INSTALL", "-l", libs["lib6"], A], RZIG_TRACE="1")
    if "rzig build: rzigwheelar needs make" not in log:
        die("the Makevars-rule package did not go to make with rzig build's reason", log)
    rscript(venv, f"library(rzigwheelar, lib.loc = '{rpath(libs['lib6'])}'); stopifnot(f() == 42L); cat('needs-make package OK\\n')")

    step("R CMD INSTALL via R_HOME/bin/R.exe, ZIG_BIN unset (Renviron.site -> sibling ziglang), R_ZIG_PKG_BUILDER=make")
    _, log = run(venv, [os.path.join(r_home, "bin", "R.exe"), "CMD", "INSTALL", "--preclean", "-l", libs["lib2"], P],
                 R_ZIG_PKG_BUILDER="make", RZIG_TRACE="1")
    if "rzig build:" in log:
        die("R_ZIG_PKG_BUILDER=make still ran rzig build", log)
    _, out = run(venv, [os.path.join(r_home, "bin", "Rscript.exe"), "-e",
                        "stopifnot(nzchar(Sys.getenv('ZIG_BIN')), file.exists(Sys.getenv('ZIG_BIN'))); "
                        f"library(rzigwheeltest, lib.loc = '{rpath(libs['lib2'])}'); "
                        "stopifnot(dot(1:3, 4:6) == 32, cxx_sum(1:10) == 55); "
                        "cat('ZIG_BIN =', normalizePath(Sys.getenv('ZIG_BIN')), '\\ncompiled package OK (R_HOME/bin/R.exe)\\n')"])
    print(out.rstrip())

    step(f"+ {os.path.basename(tc_wheel)}: resolves from the installed groups and r-zig-extras (+ cmake from PyPI)")
    pip(venv, "install", "--quiet", tc_wheel, ex_wheel)
    if not installed(venv, "cmake"):
        die("r-zig-extras did not bring cmake")

    # R started with PATH = System32 alone, a venv that is not activated
    # (R_HOME/bin's Rscript.exe and R.exe, not the console scripts; the
    # venv's Scripts has PyPI cmake's own cmake.exe): Rprofile.site puts
    # <site-packages>/cmake/data/bin first on PATH, where a configure.win
    # and rzig's extras check find it
    step("the extras group: PyPI's cmake, found through Rprofile.site with no setup (b15-wheel W4)")
    cm_dir = rpath(os.path.realpath(os.path.join(r_home, "..", "..", "..", "..", "cmake", "data", "bin")))
    system_only = os.pathsep.join([os.path.join(SYSROOT, "System32"), SYSROOT])
    # (a file: Rscript.exe -e runs a one-line expression only)
    snippet = os.path.join(T, "extras.R")
    write(snippet, textwrap.dedent(f"""\
        w <- Sys.which('cmake')
        np <- function(p) tolower(normalizePath(p, winslash = '/'))
        stopifnot(nzchar(w), np(dirname(w)) == tolower('{cm_dir}'))
        v <- system2('cmake', '--version', stdout = TRUE)[1]
        stopifnot(grepl('^cmake version 4[.]4[.]', v))
        out <- suppressWarnings(system2(file.path(R.home(), 'bin', 'toolchain', 'gcc.exe'), '--rzig-check=extras', stdout = TRUE, stderr = TRUE))
        cat(out, sep = '\\n')
        stopifnot(is.null(attr(out, 'status')), grepl('^[^:]+: extras ok: cmake at ', out[1]),
                  np(dirname(sub('^.*cmake at ', '', out[1]))) == tolower('{cm_dir}'))
        cat('cmake:', v, 'at', w, '\\n')
        """))
    _, out = run(venv, [os.path.join(r_home, "bin", "Rscript.exe"), snippet], PATH=system_only)
    if "cmake: cmake version 4.4." not in out:
        die("the extras check printed no cmake line", out)
    print(out.rstrip())
    X = os.path.join(T, "src", "rzigwheelcmake")
    write(os.path.join(X, "DESCRIPTION"), "Package: rzigwheelcmake\nVersion: 0.1\nTitle: Test\nDescription: Test package.\n"
          "License: MIT\nAuthor: r-zig\nMaintainer: r-zig <r-zig@example.org>\n")
    write(os.path.join(X, "NAMESPACE"), "export(v)\n")
    write(os.path.join(X, "configure.win"), "#!/bin/sh\nmkdir -p inst\ncmake --version > cmv || exit 1\nhead -1 cmv > inst/cmake_version\n")
    write(os.path.join(X, "R", "v.R"), 'v <- function() readLines(system.file("cmake_version", package = "rzigwheelcmake"))\n')
    run(venv, [os.path.join(r_home, "bin", "R.exe"), "CMD", "INSTALL", "-l", libs["libx"], X], PATH=system_only)
    rscript(venv, f"library(rzigwheelcmake, lib.loc = '{rpath(libs['libx'])}'); stopifnot(grepl('^cmake version 4[.]4[.]', v())); "
                  "cat('ok: its configure.win ran', v(), '\\n')")

    # The wheels of requirements alone hold their .dist-info and nothing
    # else; r-zig-compilers also llvm-openmp's headers and import library
    # (make-wheel.py; every OS since build 19, RC-D5), with its licence
    # in the dist-info
    omp_dir = "r_zig/R/lib/R/bin/toolchain/openmp/"
    for d in ("r-zig-compilers", "r-zig-extras", "r-zig-toolchain"):
        di = f"{d.replace('-', '_')}-{ver}.dist-info/"
        files = [f.replace("\\", "/") for f in pip(venv, "show", "-f", d).split("Files:", 1)[1].split()]
        own = (di, omp_dir) if d == "r-zig-compilers" else (di,)
        other = [f for f in files if not f.startswith(own)]
        if f"{di}METADATA" not in files or other:
            die(f"{d}'s files are not its {' and '.join(own)} alone: {other}")
        if d == "r-zig-compilers":
            for f in (omp_dir + "include/omp.h", omp_dir + "lib/libomp.lib"):
                if f not in files:
                    die(f"{d} holds no {f}")
            if not any(f.startswith(di + "licenses/openmp/") for f in files):
                die(f"{d}'s dist-info holds no llvm-openmp licence (licenses/openmp/)")
    print("ok: r-zig-extras and r-zig-toolchain hold their .dist-info alone, and r-zig-compilers llvm-openmp's headers and libomp.lib too")

    step("a second venv: r-zig-toolchain from dist/wheel, no index, brings the other four")
    venv2 = os.path.join(T, "venv2")
    subprocess.run([sys.executable, "-m", "venv", venv2], check=True)

    def version(name: str) -> str:
        return [line.split(": ", 1)[1] for line in pip(venv, "show", name).splitlines() if line.startswith("Version: ")][0]
    pip(venv2, "install", "--quiet", f"ziglang=={version('ziglang')}", f"cmake=={version('cmake')}")
    pip(venv2, "install", "--quiet", "--no-index", "--find-links", os.path.join(ROOT, "dist", "wheel"), f"r-zig-toolchain=={ver}")
    for n in ("r-zig", "r-zig-compilers", "r-zig-build-tools", "r-zig-extras", "r-zig-toolchain", "ziglang", "cmake"):
        if not installed(venv2, n):
            die(f"the second venv has no {n}")
    rscript(venv2, """
        mk <- Sys.which("make")
        stopifnot(nzchar(mk), identical(normalizePath(mk), normalizePath(file.path(R.home(), "bin", "toolchain", "usr", "bin", "make.exe"))))
        cat("second venv: make =", mk, "\\n")
    """)

    step("rpy2 from PyPI beside a fresh r-zig, venv not activated (b15-wheel W5; wheel_checks.py)")
    wheel_checks.rpy2(sys.executable, wheel, os.path.join(T, "rpy2"))
    wheel_checks.rpy2_api(sys.executable, wheel, os.path.join(T, "rpy2"))

    step("uninstalling the four group wheels leaves r-zig whole")
    pip(venv, "uninstall", "--quiet", "-y", "r-zig-toolchain", "r-zig-extras", "r-zig-build-tools", "r-zig-compilers")
    left = sorted(os.path.relpath(os.path.join(dp, f), tc).replace("\\", "/") for dp, _, fs in os.walk(tc) for f in fs)
    link_object = [f for f in ("cfguard.o", "clear_cache.o") if f in left]
    if left != sorted(RZIG_NAMES + link_object) or len(link_object) != 1:
        die(f"R_HOME/bin/toolchain after uninstalling the groups holds {left}, not rzig's names and one link object")
    _, log = run(venv, [os.path.join(r_home, "bin", "R.exe"), "CMD", "INSTALL", "-l", libs["lib7"], PC], RZIG_TRACE="1")
    if "rzig build: tier 1" not in log:
        die("with the groups uninstalled, the C package did not build through rzig build", log)
    rscript(venv, f"library(rzigwheelc, lib.loc = '{rpath(libs['lib7'])}'); stopifnot(twice(21) == 42); "
                  "cat('r-zig without the groups OK; ziglang still compiles\\n')")

    step("and with ziglang uninstalled too: r-zig alone again (recipe/test-preflight.R)")
    pip(venv, "uninstall", "--quiet", "-y", "ziglang")
    print(run(venv, ["Rscript", os.path.join(ROOT, "recipe", "test-preflight.R")])[1].rstrip())
    step(f"wheel test passed ({', '.join(os.path.basename(w) for w in (wheel, cc_wheel, bt_wheel, ex_wheel, tc_wheel, rec_wheel))})")


if __name__ == "__main__":
    if os.name != "nt":
        sys.exit("wheel-test-windows: Windows only (scripts/wheel-test.sh is the unix test)")
    try:
        main()
    finally:
        shutil.rmtree(T, ignore_errors=True)
