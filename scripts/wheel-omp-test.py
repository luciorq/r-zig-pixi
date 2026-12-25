#!/usr/bin/env python3
"""R's OpenMP runtime beside another one in one Python process.

The r-zig wheel has OpenMP on every OS and carries its runtime, LLVM's
libomp (runtime-capabilities RC-D5, RC-D8). The Python packages people
install beside it bring OpenMP runtimes of their own: torch and
scikit-learn an LLVM libomp on macOS, MKL Intel's libiomp5. Two such
runtimes in one process used to end it: each registers itself for the
process and the second aborts with "OMP: Error #15", and on macOS the
two libomp files also shared C++ symbols and crashed (RC-F10; MKL on
linux-64 and win-64: RC-F11, RC-F13, RC-F21). R's libomp is built
without the registration and exports no C++ symbol, so it lives beside
them (RC-F11).

THIS TEST CAN PASS ONLY WITH flang-pixi's llvm-openmp BUILD `zig_*_6`
OR LATER, AND AN R BUILT WITH IT: the wheel holds a copy of libomp made
when R was built (RC-F21). pixi.lock has had `zig_*_6` or later since
#88 (2026-12-19; build 20 has `zig_*_8`); an R built with the `zig_*_5`
set fails this test, as it must (Error #15).

What it does, as a pip user would (scripts/wheel-test.sh's and
scripts/wheel_checks.py's conventions: a throwaway venv, the pixi env
out of the environment, PATH with no R, pip's cache in the test's
directory): installs the r-zig wheel of dist/wheel, rpy2 (pinned as
wheel_checks.py pins it), numpy and a second OpenMP runtime, then, for
both load orders (R first, the other first), each in fresh child
Python processes:
  - loads both: R through rpy2 (ABI, R_HOME the wheel's), and the
    other;
  - runs a parallel region in each, in turn, --rounds times: R's own
    OpenMP regions, dist() and colSums() with R's math threads set to 4
    (R runs them on one thread unless told: R_num_math_threads, RC-F1),
    checked against the same numbers from BLAS; and the other runtime's
    threaded computation, checked against known numbers;
  - reads the process's loaded images (linux /proc/self/maps; macOS
    _dyld_image_count and _dyld_get_image_name; Windows
    EnumProcessModules and GetModuleFileNameExW, all through ctypes) and
    requires two different OpenMP runtime files: R's libomp from inside
    the installed wheel, byte for byte the wheel's own (its sha256), and
    the other package's. A run with one runtime alone fails: it would
    prove nothing.

The second runtime, by the wheel's platform tag:
  - macOS: torch, whose wheel bundles an LLVM libomp (RC-F10, RC-F11:
    torch 2.15.0 on osx-arm64). Where PyPI has no torch for this Python
    (osx-64 since torch 2.3; a new Python), scikit-learn, which bundles
    one too (RC-F11).
  - linux x86_64: mkl, which brings intel-openmp's libiomp5.so; it is
    loaded as a Python package would load it (RTLD_LOCAL), and a
    threaded cblas_dgemm runs through mkl_rt (RC-F11; the prototype
    two-openmp-linux.py, iomp-local). mkl_rt then loads MKL's threading
    layer into the global scope, libiomp5 with it: an R loaded after
    that has its regions run by libiomp5 (global_openmp below), an R
    loaded before keeps its own libomp. Both orders must run.
  - Windows x64: mkl, libiomp5md.dll through mkl_rt.2.dll. Not torch:
    the evidence is MKL's (RC-F13, RC-F21: 0 of 10 runs beside the
    `zig_*_5` libomp.dll, 10 of 10 without the registration); torch on
    Windows was not run in the prototypes, and mkl shares linux's code
    here.
  - linux aarch64 and Windows ARM64: SKIP, exit 0. MKL has no build for
    them; PyPI's torch and scikit-learn bring GNU libgomp on linux,
    which lives beside libomp and is not this test's subject, and
    RC-F21's Windows ARM64 runs were beside conda-forge's libomp.dll,
    which pip does not install.

Output: a line per load order, `ok: <order>: ...` or `FAIL: <order>:
...` with the failed child's whole output (a crash, a timeout, or an
abort such as "OMP: Error #15" is a failure), and a last line
`wheel-omp-test: PASS ...` or `wheel-omp-test: FAIL ...`. Exit 0 only
when every run of both orders passed.

Needs network (pip: rpy2, numpy, and torch or mkl, some hundred MB;
PIP_FIND_LINKS works as for wheel-test.sh). Standard library only.

    pixi run -e wheel wheel-omp-test [--runs N] [--rounds N] [--wheel FILE]
                                     [--base-python EXE] [--timeout S] [--keep]

Adapted from .github/devdocs/runtime-capabilities/prototypes/tests/
two-openmp-{macos.py,linux.py,windows.sh,windows.R}.
"""

from __future__ import annotations

import argparse
import glob
import hashlib
import os
import re
import shutil
import signal
import subprocess
import sys
import tempfile
import zipfile

ROOT = os.environ.get("PIXI_PROJECT_ROOT") or os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
WINDOWS = os.name == "nt"
ORDERS = ("r-first", "other-first")
# R's own OpenMP regions run on this many threads (the child sets R's
# math threads), and the other runtime gets as many (OMP_NUM_THREADS)
THREADS = 4
# The second runtimes: what pip installs, and the base name of the
# OpenMP runtime file the process must then hold, outside the wheel's R
SECOND = {
    "torch": {"pip": ["torch"], "file": re.compile(r"^libomp[\w.-]*\.dylib$")},
    "scikit-learn": {"pip": ["scikit-learn"], "file": re.compile(r"^libomp[\w.-]*\.dylib$")},
    "mkl": {"pip": ["mkl"], "file": re.compile(r"^libiomp5(md\.dll|\.so)$", re.I)},
}
# R's libomp inside the wheel: r_zig/R/lib/libomp.so (macOS
# libomp.dylib); Windows libomp.dll beside R.dll
R_LIBOMP = re.compile(r"^libomp\.(so|dylib|dll)$", re.I)
R_LIBOMP_MEMBER = re.compile(r"^r_zig/R/lib/(libomp\.(so|dylib)|R/bin/(x64/)?libomp\.dll)$")
# any OpenMP runtime file, for the RUNTIMES line
ANY_OMP = re.compile(r"^(lib(i?omp|gomp)|vcomp)[\w.-]*\.(so|dylib|dll)[\d.]*$", re.I)


# --------------------------------------------------------------------------
# the child: one process, both runtimes
# --------------------------------------------------------------------------

def child_fail(msg: str) -> None:
    print(f"error: {msg}", flush=True)
    raise SystemExit(1)


def stage(msg: str) -> None:
    print(f"STAGE {msg}", flush=True)


def real(path: str) -> str:
    return os.path.normcase(os.path.realpath(path))


def loaded_images() -> list[str]:
    """The files this process has loaded, from the OS."""
    if sys.platform.startswith("linux"):
        out = set()
        with open("/proc/self/maps", encoding="utf-8", errors="replace") as f:
            for line in f:
                parts = line.rstrip("\n").split(None, 5)
                if len(parts) == 6 and parts[5].startswith("/"):
                    out.add(parts[5])
        return sorted(out)
    import ctypes
    if sys.platform == "darwin":
        lib = ctypes.CDLL(None)
        lib._dyld_image_count.restype = ctypes.c_uint32
        lib._dyld_image_count.argtypes = []
        lib._dyld_get_image_name.restype = ctypes.c_char_p
        lib._dyld_get_image_name.argtypes = [ctypes.c_uint32]
        names = (lib._dyld_get_image_name(i) for i in range(lib._dyld_image_count()))
        return sorted({os.fsdecode(n) for n in names if n})
    if WINDOWS:
        from ctypes import wintypes
        kernel32 = ctypes.WinDLL("kernel32", use_last_error=True)
        psapi = ctypes.WinDLL("psapi", use_last_error=True)
        kernel32.GetCurrentProcess.restype = wintypes.HANDLE
        kernel32.GetCurrentProcess.argtypes = []
        psapi.EnumProcessModules.restype = wintypes.BOOL
        psapi.EnumProcessModules.argtypes = [wintypes.HANDLE, ctypes.POINTER(wintypes.HMODULE), wintypes.DWORD,
                                             ctypes.POINTER(wintypes.DWORD)]
        psapi.GetModuleFileNameExW.restype = wintypes.DWORD
        psapi.GetModuleFileNameExW.argtypes = [wintypes.HANDLE, wintypes.HMODULE, wintypes.LPWSTR, wintypes.DWORD]
        proc = kernel32.GetCurrentProcess()
        n = 1024
        while True:
            mods = (wintypes.HMODULE * n)()
            needed = wintypes.DWORD(0)
            if not psapi.EnumProcessModules(proc, mods, ctypes.sizeof(mods), ctypes.byref(needed)):
                raise ctypes.WinError(ctypes.get_last_error())
            count = needed.value // ctypes.sizeof(wintypes.HMODULE)
            if count <= n:
                break
            n = count + 64
        buf = ctypes.create_unicode_buffer(32768)
        out = set()
        for mod in mods[:count]:
            if mod and psapi.GetModuleFileNameExW(proc, mod, buf, len(buf)):
                out.add(buf.value)
        return sorted(out)
    child_fail(f"no reader of the loaded images for {sys.platform}")
    return []


def thread_count() -> int | None:
    """This process's threads, where the OS says it simply (linux)."""
    try:
        return len(os.listdir("/proc/self/task"))
    except OSError:
        return None


def global_openmp() -> bool:
    """linux: an OpenMP runtime's entry point is in the process's global
    symbol scope. A library loaded after that has its own calls of that
    name bound there, whatever library it names itself (ELF's lookup
    order): R, loaded after MKL has run, has its regions run by
    libiomp5, which mkl_rt loads into the global scope (RC-F11's
    iomp-global; LD_DEBUG=bindings shows libR.so and stats.so bound to
    libiomp5.so, runtime-capabilities RC-I26). macOS and Windows bind a
    library's calls to the library it names: False there."""
    if not sys.platform.startswith("linux"):
        return False
    import ctypes
    return hasattr(ctypes.CDLL(None), "__kmpc_fork_call")


def threaded(what: str, before: int | None, shared: bool = False) -> None:
    """After the first run of a runtime: it started threads of its own
    (checked where thread_count() can say: linux). `shared`: its calls
    are bound to a runtime that ran before it (global_openmp), whose
    threads run its regions, so no thread is new."""
    after = thread_count()
    if before is None or after is None:
        return
    if after <= before and shared:
        print(f"THREADS {what}: {before} -> {after}, on the runtime that was in the global scope before {what} loaded", flush=True)
        return
    if after <= before:
        child_fail(f"{what} ran its region and the process still has {after} threads: no parallel region ran")
    print(f"THREADS {what}: {before} -> {after}", flush=True)


def r_runtime():
    """R through rpy2, its own OpenMP regions on THREADS threads."""
    import r_zig
    import rpy2.robjects as ro
    home = ro.r("R.home()")[0]
    if real(home) != real(r_zig.r_home()):
        child_fail(f"rpy2 runs the R at {home}, not the wheel's at {r_zig.r_home()}")
    # dist() (stats, distance.c) and colSums() (libR, array.c) are R's two
    # OpenMP loops; both take R_num_math_threads, which only these
    # .Internal() calls raise above 1 (RC-F1). The references come from
    # BLAS (tcrossprod, %*%), not from those loops.
    ro.r(f"""
        invisible(.Internal(setMaxNumMathThreads({THREADS}L))); invisible(.Internal(setNumMathThreads({THREADS}L)))
        set.seed(1); rz_x <- matrix(runif(800 * 60), 800)
        rz_g <- tcrossprod(rz_x); rz_s <- diag(rz_g)
        rz_ref_d <- sqrt(outer(rz_s, rz_s, "+") - 2 * rz_g)[lower.tri(rz_g)]
        rz_ref_c <- as.vector(rep(1, 800) %*% rz_x)
        rz_f <- function()
          isTRUE(max(abs(as.vector(dist(rz_x)) - rz_ref_d)) < 1e-8) &&
            isTRUE(max(abs(colSums(rz_x) - rz_ref_c)) < 1e-8) &&
            identical(.Internal(setNumMathThreads({THREADS}L)), {THREADS}L)
    """)
    got = int(ro.r(f".Internal(setNumMathThreads({THREADS}L))")[0])
    if got != THREADS:
        child_fail(f"R's math threads are {got}, not {THREADS}: its OpenMP regions would run on one thread")

    def run() -> bool:
        return ro.r("rz_f()")[0] is True
    return run


def find_lib(pattern: str) -> str:
    """A library of the venv (sys.prefix), by its file name pattern."""
    found = sorted(glob.glob(os.path.join(glob.escape(sys.prefix), "**", pattern), recursive=True), key=lambda p: (len(p), p))
    if not found:
        child_fail(f"no {pattern} under {sys.prefix}")
    return found[0]


def mkl_runtime():
    """MKL's libiomp5 (Windows: libiomp5md.dll), a threaded dgemm through
    mkl_rt: PyPI's mkl and intel-openmp put them in <venv>/lib
    (Windows: <venv>\\Library\\bin)."""
    import ctypes
    if WINDOWS:
        iomp_path, rt_path = find_lib("libiomp5md.dll"), find_lib("mkl_rt*.dll")
        # mkl_rt loads its other DLLs by name when the first call runs
        for d in dict.fromkeys(os.path.dirname(p) for p in (rt_path, iomp_path)):
            os.environ["PATH"] = d + os.pathsep + os.environ.get("PATH", "")
            os.add_dll_directory(d)
    else:
        iomp_path, rt_path = find_lib("libiomp5.so"), find_lib("libmkl_rt.so*")
    # ctypes' default mode (linux: RTLD_LOCAL), as a Python package loads it
    iomp = ctypes.CDLL(iomp_path)
    rt = ctypes.CDLL(rt_path)
    iomp.omp_get_max_threads.restype = ctypes.c_int
    iomp.omp_get_max_threads.argtypes = []
    nt = iomp.omp_get_max_threads()
    if nt <= 1:
        child_fail(f"{iomp_path}: omp_get_max_threads() is {nt} (OMP_NUM_THREADS={os.environ.get('OMP_NUM_THREADS')})")
    n = 1500
    a = (ctypes.c_double * (n * n))(*([1.0] * (n * n)))
    c = (ctypes.c_double * (n * n))()
    # cblas_dgemm(CblasRowMajor, CblasNoTrans, CblasNoTrans, m, n, k, alpha, a, lda, b, ldb, beta, c, ldc), LP64
    rt.cblas_dgemm.restype = None
    rt.cblas_dgemm.argtypes = [ctypes.c_int] * 6 + [ctypes.c_double, ctypes.c_void_p, ctypes.c_int, ctypes.c_void_p,
                                                    ctypes.c_int, ctypes.c_double, ctypes.c_void_p, ctypes.c_int]
    probes = (0, n * n // 2 + 7, n * n - 1)

    def run() -> bool:
        for i in probes:
            c[i] = -1.0
        rt.cblas_dgemm(101, 111, 111, n, n, n, 1.0, a, n, a, n, 0.0, c, n)
        return all(c[i] == float(n) for i in probes)
    print(f"OTHER mkl: {rt_path}, {iomp_path}, omp_get_max_threads() {nt}", flush=True)
    return run


def torch_runtime():
    """torch, whose macOS wheel bundles an LLVM libomp: exp() of 4e6
    numbers runs in its OpenMP threads; each row's sum is known."""
    import math
    import torch
    nt = torch.get_num_threads()
    if nt <= 1:
        child_fail(f"torch.get_num_threads() is {nt} (OMP_NUM_THREADS={os.environ.get('OMP_NUM_THREADS')})")
    n = 2000
    h = 1.0 / (n * n)
    a = torch.arange(n * n, dtype=torch.float64).reshape(n, n) * h
    # row r is exp((r n + k) h), k = 0..n-1: a geometric series
    want = [math.exp(r * n * h) * math.expm1(n * h) / math.expm1(h) for r in range(n)]

    def run() -> bool:
        got = a.exp().sum(dim=1).tolist()
        return len(got) == n and all(abs(g - w) <= 1e-9 * w for g, w in zip(got, want))
    print(f"OTHER torch {torch.__version__}: {nt} threads", flush=True)
    return run


def sklearn_runtime():
    """scikit-learn, whose macOS wheel bundles an LLVM libomp: KMeans'
    OpenMP loops split two well separated clouds exactly. The clouds'
    centres are 6 apart in each of 8 dimensions, 17 standard deviations:
    no point of 60000 is nearer the other centre. At 3 apart (8.5) one
    was, with numpy 2.5.5's stream, and KMeans rightly gave 29999 and
    30001 with no R loaded (osx-64 and osx-arm64, 2026-12-18)."""
    import numpy
    import sklearn
    from sklearn.cluster import KMeans
    rng = numpy.random.default_rng(0)
    x = rng.normal(size=(60000, 8))
    x[:30000] += 6

    def run() -> bool:
        labels = KMeans(n_clusters=2, n_init=2, random_state=0).fit(x).labels_
        return sorted(numpy.bincount(labels).tolist()) == [30000, 30000] and len(set(labels[:30000].tolist())) == 1
    print(f"OTHER scikit-learn {sklearn.__version__}", flush=True)
    return run


def child(kind: str, order: str, rounds: int, libomp_sha256: str) -> None:
    import faulthandler
    faulthandler.enable()
    if os.environ.get("KMP_DUPLICATE_LIB_OK"):
        child_fail("KMP_DUPLICATE_LIB_OK is set: the test must run without it")
    import r_zig
    loaders = {"r": r_runtime, "other": {"mkl": mkl_runtime, "torch": torch_runtime, "scikit-learn": sklearn_runtime}[kind]}
    names = ("r", "other") if order == "r-first" else ("other", "r")
    runs = []
    for name in names:
        what = "R" if name == "r" else kind
        stage(f"load {what}")
        # the threads before the runtime's first region: R's are counted
        # once R is up (its regions are the test's own calls), the other's
        # before its package loads (a package may run regions as it sets up)
        before = thread_count()
        shared = name == "r" and global_openmp()
        run = loaders[name]()
        if name == "r":
            before = thread_count()
        stage(f"first region in {what}")
        if run() is not True:
            child_fail(f"wrong result from {what} at its first run")
        threaded(what, before, shared)
        runs.append((what, run))
    stage(f"{rounds} rounds, each runtime in turn")
    for i in range(rounds):
        for what, run in runs:
            if run() is not True:
                child_fail(f"wrong result from {what} in round {i + 1}")
    stage("loaded images")
    prefix = real(r_zig.prefix()) + os.sep
    omp = [p for p in loaded_images() if ANY_OMP.match(os.path.basename(p))]
    print("RUNTIMES " + " | ".join(omp), flush=True)
    own = sorted({real(p) for p in omp if real(p).startswith(prefix) and R_LIBOMP.match(os.path.basename(p))})
    other = sorted({real(p) for p in omp if not real(p).startswith(prefix) and SECOND[kind]["file"].match(os.path.basename(p))})
    if len(own) != 1:
        child_fail(f"the process holds {len(own)} libomp files from inside the wheel's R ({prefix}), not one: {own}")
    with open(own[0], "rb") as f:
        sha = hashlib.sha256(f.read()).hexdigest()
    if sha != libomp_sha256:
        child_fail(f"{own[0]} is not the wheel's libomp (sha256 {sha}, the wheel's {libomp_sha256}): another r-zig is installed")
    if not other:
        child_fail(f"only one OpenMP runtime is loaded: no file of {kind}'s outside the wheel's R, so this run proves nothing")
    if set(own) & set(other):
        child_fail(f"R's and {kind}'s OpenMP runtime are one file: {own[0]}")
    print(f"TWO {own[0]} | {' | '.join(other)}", flush=True)
    print("RESULT ok", flush=True)
    # and the process ends as any Python process does: a crash while the
    # two runtimes and R shut down gives a non-zero exit, a failure


# --------------------------------------------------------------------------
# the driver
# --------------------------------------------------------------------------

def die(msg: str, log: str | None = None) -> None:
    if log:
        sys.stderr.write(log.rstrip() + "\n")
    sys.exit(f"wheel-omp-test: error: {msg}")


def step(msg: str) -> None:
    print(f"== {msg}", flush=True)


def rzig_wheel(r_version: str) -> str:
    """The one r-zig wheel of this R in dist/wheel (make-wheel.py), of
    this OS: its version is <R version>.post<build> (b15-wheel W9)."""
    def version(f: str) -> str:
        return os.path.basename(f).split("-")[1]
    found = sorted(f for f in glob.glob(os.path.join(ROOT, "dist", "wheel", "r_zig-*.whl"))
                   if (version(f) == r_version or version(f).startswith(r_version + ".post"))
                   and ("-win_" in os.path.basename(f)) == WINDOWS)
    if len(found) != 1:
        die(f"expected exactly one r_zig-{r_version} wheel in dist/wheel, found {len(found)}: run `pixi run -e wheel wheel`")
    return found[0]


def second_runtimes(wheel: str) -> tuple[list[str], str]:
    """The second runtimes to try, in order, for the wheel's platform
    tag; none, and why, where pip installs no LLVM or Intel one."""
    tag = os.path.basename(wheel)[:-len(".whl")].split("-")[-1]
    if "macosx" in tag:
        return ["torch", "scikit-learn"], ""
    if tag == "win_amd64" or (tag.startswith(("manylinux", "linux")) and tag.endswith("x86_64")):
        return ["mkl"], ""
    if tag == "win_arm64":
        return [], ("pip installs no second LLVM or Intel OpenMP runtime on Windows ARM64 (MKL has no build for it; "
                    "RC-F21 ran there beside conda-forge's libomp.dll)")
    if tag.endswith("aarch64"):
        return [], ("pip installs no second LLVM or Intel OpenMP runtime on linux aarch64 (MKL has no build for it; "
                    "PyPI's torch and scikit-learn bring GNU libgomp there)")
    die(f"no second OpenMP runtime known for the platform tag {tag} of {os.path.basename(wheel)}")
    return [], ""


def wheel_libomp(wheel: str) -> tuple[str, str]:
    """The wheel's libomp member and its sha256."""
    with zipfile.ZipFile(wheel) as z:
        members = [n for n in z.namelist() if R_LIBOMP_MEMBER.match(n)]
        if len(members) != 1:
            die(f"{os.path.basename(wheel)} holds {len(members)} libomp files, not one (r_zig/R/lib/libomp.*; Windows: "
                "beside R.dll): not a wheel of the one R, which has OpenMP on every OS (RC-D5)")
        return members[0], hashlib.sha256(z.read(members[0])).hexdigest()


def exit_text(rc: int | None) -> str:
    if rc is None:
        return "timed out"
    if rc < 0:
        try:
            return f"killed by {signal.Signals(-rc).name}"
        except ValueError:
            return f"killed by signal {-rc}"
    return f"exit {rc}" + (f" (0x{rc & 0xFFFFFFFF:08X})" if rc > 255 else "")


def run_child(args: list[str], env: dict[str, str], timeout: int) -> tuple[int | None, str]:
    """stdout and stderr together; None for a child that ran out of time."""
    try:
        p = subprocess.run(args, env=env, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True,
                           errors="replace", timeout=timeout)
    except subprocess.TimeoutExpired as e:
        out = e.stdout or ""
        return None, out.decode("utf-8", "replace") if isinstance(out, bytes) else out
    return p.returncode, p.stdout


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__.split("\n\n")[0])
    ap.add_argument("--runs", type=int, default=3, help="child processes per load order (default: %(default)s)")
    ap.add_argument("--rounds", type=int, default=20, help="rounds in a child, each runtime in turn (default: %(default)s)")
    ap.add_argument("--wheel", help="the r-zig wheel (default: the one of this R in dist/wheel)")
    ap.add_argument("--base-python", default=sys.executable, help="the python the venv is made from (default: this one)")
    ap.add_argument("--timeout", type=int, default=900, help="seconds a child may take (default: %(default)s)")
    ap.add_argument("--keep", action="store_true", help="keep the work directory")
    ap.add_argument("--child", nargs=2, metavar=("RUNTIME", "ORDER"), help=argparse.SUPPRESS)
    ap.add_argument("--libomp-sha256", default="", help=argparse.SUPPRESS)
    a = ap.parse_args()
    if a.child:
        if a.child[0] not in SECOND or a.child[1] not in ORDERS:
            die(f"--child takes one of {', '.join(SECOND)} and one of {', '.join(ORDERS)}")
        child(a.child[0], a.child[1], a.rounds, a.libomp_sha256)
        return 0
    if a.runs < 1 or a.rounds < 1:
        die("--runs and --rounds must be at least 1")

    # scripts/wheel_checks.py: the reduced environment, the venv and the
    # rpy2 pins the wheel tests use (the driver alone; a child imports
    # nothing of this repository)
    sys.path.insert(0, os.path.join(ROOT, "scripts"))
    import wheel_checks

    if a.wheel:
        wheel = os.path.abspath(a.wheel)
        if not os.path.isfile(wheel):
            die(f"no wheel {wheel}")
    else:
        r_version = os.environ.get("R_VERSION") or die("R_VERSION not set: run through `pixi run -e wheel wheel-omp-test`")
        wheel = rzig_wheel(r_version)
    kinds, why = second_runtimes(wheel)
    if not kinds:
        print(f"SKIP: wheel-omp-test: {why}", flush=True)
        return 0
    member, libomp_sha256 = wheel_libomp(wheel)

    work = tempfile.mkdtemp(prefix="wheel-omp-test-")
    try:
        return drive(a, wheel_checks, wheel, kinds, member, libomp_sha256, work)
    finally:
        if a.keep:
            print(f"wheel-omp-test: kept {work}", flush=True)
        else:
            shutil.rmtree(work, ignore_errors=True)


def drive(a: argparse.Namespace, wc, wheel: str, kinds: list[str], member: str, libomp_sha256: str, work: str) -> int:
    # pip's cache in the test's directory (b15-wheel F44); a caller's
    # PIP_CACHE_DIR is kept. env_for passes pip's settings through.
    os.environ.setdefault("PIP_CACHE_DIR", os.path.join(work, "pip-cache"))
    home = os.path.join(work, "home")
    no_r = os.path.join(work, "no-r")
    for d in (home, no_r):
        os.makedirs(d)
    # PATH: no R and no venv bin (a venv that is not activated; NOTES.md:
    # rpy2 takes the first R on PATH); Windows' System32 so that
    # processes start
    path = [no_r] + ([os.path.join(wc.SYSROOT, "System32")] if WINDOWS else [])
    pip = ["-m", "pip", "--disable-pip-version-check"]

    step(f"installing {os.path.basename(wheel)} into a fresh venv")
    py = wc.rpy2_venv(a.base_python, wheel, work, "venv", home)
    # rpy2 in ABI mode by the variable, which needs no R to build and
    # which r_zig.pth leaves alone: this test is not of the finder
    step(f"+ {' '.join(wc.RPY2)} and numpy")
    wc.must([py, *pip, "install", "--quiet", *wc.RPY2, "numpy"], wc.env_for(home, path, RPY2_CFFI_MODE="ABI"),
            f"pip install {' '.join(wc.RPY2)} numpy")
    kind = None
    for k in kinds:
        req = SECOND[k]["pip"]
        step(f"+ {' '.join(req)}: the second OpenMP runtime")
        rc, out = wc.run([py, *pip, "install", "--quiet", "--only-binary", ":all:", *req], wc.env_for(home, path))
        if rc == 0:
            kind = k
            break
        if "No matching distribution found" in out or "Could not find a version that satisfies" in out:
            last = next((line.strip() for line in reversed(out.splitlines()) if line.strip()), "")
            print(f"note: pip cannot install {' '.join(req)} for this Python and platform ({last})", flush=True)
            continue
        die(f"pip install {' '.join(req)}: exit {rc}", out)
    if kind is None:
        v = wc.must([py, "-c", "import sys; print('%d.%d' % sys.version_info[:2])"], wc.env_for(home, path), "python's version").strip()
        die(f"pip installs none of {', '.join(kinds)} for Python {v} on this platform, so there is no second OpenMP "
            "runtime to test beside: make the venv from another Python (--base-python)")
    listed = wc.must([py, *pip, "list"], wc.env_for(home, path), "pip list")
    want = re.compile(r"^(r-zig|rpy2[\w-]*|numpy|torch|scikit-learn|mkl|intel-openmp)\s", re.I)
    print("\n".join(line for line in listed.splitlines() if want.match(line)), flush=True)

    r_home = wc.must([py, "-c", "import r_zig; print(r_zig.r_home())"], wc.env_for(home, path), "r_zig.r_home()").strip()
    # The children's environment: nothing of the pixi env, no
    # LD_LIBRARY_PATH or DYLD_* and no KMP_DUPLICATE_LIB_OK (env_for builds
    # it from nothing). R_HOME names the wheel's R to rpy2, also where a
    # registry R (Windows) would make r_zig.pth step aside. Every runtime
    # gets THREADS threads, and MKL may not go below them on a small
    # machine (MKL_DYNAMIC).
    env = wc.env_for(home, path, R_HOME=r_home, RPY2_CFFI_MODE="ABI", OMP_NUM_THREADS=str(THREADS), MKL_DYNAMIC="FALSE")
    env.pop("KMP_DUPLICATE_LIB_OK", None)
    print(f"R's OpenMP runtime: {member} of the wheel, sha256 {libomp_sha256}", flush=True)

    step(f"R's libomp beside {kind}'s OpenMP runtime: {a.runs} runs per load order, {a.rounds} rounds each")
    passed = 0
    for order in ORDERS:
        bad = None
        two = ""
        for i in range(a.runs):
            rc, out = run_child([py, "-I", os.path.abspath(__file__), "--child", kind, order, "--rounds", str(a.rounds),
                                 "--libomp-sha256", libomp_sha256], env, a.timeout)
            lines = [line for line in out.splitlines() if line.strip()]
            two = next((line[len("TWO "):] for line in lines if line.startswith("TWO ")), "")
            if rc != 0 or not lines or lines[-1] != "RESULT ok" or not two:
                bad = (i + 1, rc, out)
                break
        if bad is None:
            passed += 1
            print(f"ok: {order}: {a.runs} of {a.runs} runs; two OpenMP runtimes: {two}", flush=True)
        else:
            i, rc, out = bad
            why = exit_text(rc) if rc != 0 else "exit 0, but its output has no `TWO` line or does not end with `RESULT ok`"
            if "OMP: Error #15" in out:
                why += "; OMP: Error #15, the two runtimes refuse each other (an R built with llvm-openmp before zig_*_6?)"
            print(f"FAIL: {order}: run {i} of {a.runs}: {why}. The child's output:", flush=True)
            print("\n".join("    " + line for line in out.rstrip().splitlines()) or "    (none)", flush=True)
    if passed == len(ORDERS):
        print(f"wheel-omp-test: PASS: R's libomp and {kind}'s OpenMP runtime in one process, {passed} of {len(ORDERS)} "
              f"load orders, {a.runs} runs each ({os.path.basename(wheel)})", flush=True)
        return 0
    print(f"wheel-omp-test: FAIL: {passed} of {len(ORDERS)} load orders passed beside {kind}'s OpenMP runtime "
          f"({os.path.basename(wheel)})", flush=True)
    return 1


if __name__ == "__main__":
    sys.exit(main())
