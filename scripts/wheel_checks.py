#!/usr/bin/env python3
"""The wheel checks both wheel tests run (b15-wheel W2, decision WD2 a).

scripts/wheel-test.sh (unix) runs `python scripts/wheel_checks.py <check>
--python <venv python> --work <dir>`, and scripts/wheel-test-windows.py
imports this module and calls the same functions, so one implementation
holds on every OS. Each check prints `ok: ...` lines and exits non-zero
(SystemExit) at the first failure. Standard library only.

- `finder`: the wheel's r_zig.pth (python/r_zig/_rpy2.py; b14-l5
  D25-D27): fifteen stand-in checks of what rpy2 and setuptools see on
  their first import, with a stand-in rpy2 and setuptools (no network)
  and a stand-in other R (`R` script on unix, `R.bat` on Windows), PATH
  set per check. On Windows a registry R (rpy2's last resort) makes the
  finder step aside where no R is on PATH; the check asks the venv's
  python whether there is one and says which it expected.
- `user-library`: the per-user library (make-wheel.py's Rprofile.site,
  b14-l5 U5): R_LIBS_USER exists after one start, is first in
  .libPaths(), has the documented name (patch 0001: <data home>/R/
  <platform>-zig/<x.y>; Windows %LOCALAPPDATA%\\R\\win-64-zig and, as
  decision WD8 a keeps it, win-aarch64-zig), and an R-only package that
  install.packages() installs with its defaults loads in a new session.
- `frontend`: scripts/frontend-link-check.R with the venv's R: a front end
  embedding R links with `R CMD config` (b15-wheel W1, F46) through rzig,
  through the host's C compiler when one works (unix: the rpy2 API case),
  and through `pkg-config --cflags --libs libR` when pkg-config is on the
  host's PATH (unix, W10).
- `rpy2` (network): `pip install rpy2` (pinned) into a fresh venv holding
  the r-zig wheel, with PATH lacking any R, and a probe with `python -I`
  and nothing set: rpy2 runs ABI on the wheel's R, sum(1:10) is 55, the
  user library is first in .libPaths(), and a package installed through
  rpy2 loads in a new process (b15-wheel W5).
- `rpy2-api` (network and a C compiler; unix): rpy2-rinterface built from
  source in API mode against the wheel's R (`RPY2_CFFI_MODE=API`,
  `R_HOME` the wheel's), then mode API on the wheel's R and memoryview()
  of an R vector (W1, W5). Skipped with a note when no compiler works; an
  error then under CI=true.
"""

from __future__ import annotations

import argparse
import os
import platform
import shutil
import subprocess
import sys
import tempfile
import textwrap

WINDOWS = os.name == "nt"
HERE = os.path.dirname(os.path.abspath(__file__))
# rpy2 as b14-l5 measured it (rpy2-rinterface 3.6.7 from its source on
# every Python newer than its wheels). rpy2 3.6.9 is a metapackage whose
# requirements are open lower bounds (rpy2-rinterface>=3.6.7,
# rpy2-robjects>=3.6.6), so all three are pinned: a new rpy2 release
# cannot change what the checks install or build. Their own requirements
# (cffi, jinja2, tzlocal) and the build's setuptools are not pinned.
RPY2 = ["rpy2==3.6.9", "rpy2-rinterface==3.6.7", "rpy2-robjects==3.6.6"]
SYSROOT = os.environ.get("SYSTEMROOT", r"C:\Windows")


def fail(msg: str, log: str | None = None) -> None:
    if log:
        sys.stderr.write(log.rstrip() + "\n")
    raise SystemExit(f"error: {msg}")


def ok(msg: str) -> None:
    print(f"ok: {msg}", flush=True)


def bin_dir(python: str) -> str:
    """The venv's bin (Scripts on Windows): the python's own directory."""
    return os.path.dirname(os.path.abspath(python))


def host_path() -> list[str]:
    """The host's own programs, nothing of a venv or env."""
    return [os.path.join(SYSROOT, "System32"), SYSROOT] if WINDOWS else ["/usr/bin", "/bin"]


def env_for(home: str, path: list[str], **extra: str) -> dict[str, str]:
    """A reduced environment (as `env -i`): HOME, the temp dir, PATH as
    given; on Windows what a process there needs to start. pip's own
    settings and proxies pass through (PIP_FIND_LINKS, PIP_INDEX_URL)."""
    tmp = os.environ.get("TMPDIR") or tempfile.gettempdir()
    env = {"HOME": home, "PATH": os.pathsep.join(path), "TMPDIR": tmp, "LANG": "C.UTF-8"}
    if WINDOWS:
        local = os.path.join(home, "AppData", "Local")
        os.makedirs(local, exist_ok=True)
        env.update(SYSTEMROOT=SYSROOT, WINDIR=SYSROOT, USERPROFILE=home, LOCALAPPDATA=local, TEMP=tmp, TMP=tmp,
                   PATHEXT=os.environ.get("PATHEXT", ".COM;.EXE;.BAT;.CMD"))
    for k, v in os.environ.items():
        if k.startswith("PIP_") or k.lower() in ("http_proxy", "https_proxy", "no_proxy", "ssl_cert_file"):
            env[k] = v
    env.update(extra)
    return env


def run(args: list[str], env: dict[str, str], cwd: str | None = None) -> tuple[int, str]:
    """stdout and stderr together; a program that does not start is 127."""
    try:
        p = subprocess.run(args, env=env, cwd=cwd, stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
                           text=True, errors="replace")
    except OSError as e:
        return 127, str(e)
    return p.returncode, p.stdout


def must(args: list[str], env: dict[str, str], what: str, cwd: str | None = None) -> str:
    rc, out = run(args, env, cwd)
    if rc != 0:
        fail(f"{what}: exit {rc}", out)
    return out


def write(path: str, text: str) -> None:
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with open(path, "w", encoding="utf-8", newline="\n") as f:
        f.write(text)


def rstr(p: str) -> str:
    """A path as an R string literal's content."""
    return p.replace("\\", "/")


def r_only_package(dest: str, name: str) -> str:
    write(os.path.join(dest, "DESCRIPTION"), f"Package: {name}\nVersion: 0.1\nTitle: t\nDescription: t.\n"
          "License: MIT\nAuthor: t\nMaintainer: t <t@t.org>\n")
    write(os.path.join(dest, "NAMESPACE"), "export(hi)\n")
    write(os.path.join(dest, "R", "hi.R"), 'hi <- function() "hi"\n')
    return dest


# --------------------------------------------------------------------------
# finder
# --------------------------------------------------------------------------

def finder(python: str, r_home: str, work: str) -> None:
    """The fifteen checks of r_zig.pth's finder (b14-l5 F49's list)."""
    home = os.path.join(work, "home")
    os.makedirs(home, exist_ok=True)
    see = 'import os; print(os.environ.get("R_HOME", "-"), os.environ.get("RPY2_CFFI_MODE", "-"))'
    for d in ("fake-rpy2/rpy2", "fake-st/setuptools"):
        write(os.path.join(work, d, "__init__.py"), see + "\n")
    write(os.path.join(work, "rpy2-src", "src", "rpy2", "rinterface_lib", "_rinterface_cffi_build.py"), "")
    other_src, no_r, other_r = (os.path.join(work, d) for d in ("other-src", "no-r", "other-r"))
    for d in (other_src, no_r, other_r):
        os.makedirs(d, exist_ok=True)
    # another R: what rpy2 would run as `R RHOME` (found through PATHEXT on Windows)
    if WINDOWS:
        write(os.path.join(other_r, "R.bat"), "@echo /other/R\r\n")
    else:
        write(os.path.join(other_r, "R"), "#!/bin/sh\necho /other/R\n")
        os.chmod(os.path.join(other_r, "R"), 0o755)
    venv_bin = bin_dir(python)
    pythonpath = os.pathsep.join([os.path.join(work, "fake-rpy2"), os.path.join(work, "fake-st")])
    # Windows: a registry R is rpy2's last resort, and then the finder
    # leaves every case with no R on PATH alone (_rpy2.py's _no_other_r)
    reg = False
    if WINDOWS:
        out = must([python, "-c", "import r_zig._rpy2 as m; print(m._registry_r())"],
                   env_for(home, [no_r]), "r_zig._rpy2._registry_r()")
        reg = out.strip().endswith("True")
    this = f"{r_home} ABI"
    no_r_acts = "- -" if reg else this

    def check(label: str, want: str, code: str, path: list[str], cwd: str | None = None, **extra: str) -> None:
        rc, got = run([python, "-c", code], env_for(home, path, PYTHONPATH=pythonpath, **extra), cwd)
        got = got.strip()
        if got != want:
            fail(f"r_zig.pth: {label}", f"got:  {got}\nwant: {want}")
        ok(f"{label}: {' '.join(got.splitlines())}")

    check("plain start untouched", "- -", see, [no_r])
    check("import rpy2, no R on PATH: R_HOME and ABI" + (" (a registry R: untouched)" if reg else ""),
          no_r_acts, "import rpy2", [no_r])
    check("import rpy2, the venv's R on PATH (activated): R_HOME and ABI", this, "import rpy2", [venv_bin, other_r])
    check("import rpy2, another R first on PATH: untouched", "- -", "import rpy2", [other_r, venv_bin])
    check("a set R_HOME is kept, mode untouched", "/elsewhere -", "import rpy2", [no_r], R_HOME="/elsewhere")
    check("R_HOME set to this R: ABI", this, "import rpy2", [no_r], R_HOME=r_home)
    check("a set RPY2_CFFI_MODE is kept", "- API" if reg else f"{r_home} API", "import rpy2", [no_r], RPY2_CFFI_MODE="API")
    rpy2_src = os.path.join(work, "rpy2-src")
    check("setuptools in an rpy2 source tree, no R: ABI, no R_HOME", "- -" if reg else "- ABI",
          "import setuptools", [no_r], cwd=rpy2_src)
    check("setuptools in an rpy2 source tree, another R on PATH: untouched", "- -", "import setuptools", [other_r], cwd=rpy2_src)
    check("setuptools elsewhere untouched", "- -", "import setuptools", [no_r], cwd=other_src)
    check("setuptools: a set RPY2_CFFI_MODE is kept", "- API", "import setuptools", [no_r], cwd=rpy2_src, RPY2_CFFI_MODE="API")
    check("setuptools: a set R_HOME leaves the mode alone", "/elsewhere -", "import setuptools", [no_r], cwd=rpy2_src,
          R_HOME="/elsewhere")
    check("setuptools: R_HOME set to this R: ABI", this, "import setuptools", [no_r], cwd=rpy2_src, R_HOME=r_home)
    check("setuptools then rpy2: both fire", f"- -\n{no_r_acts}", "import setuptools, rpy2", [no_r], cwd=other_src)
    check("the finder leaves once both fired", f"{no_r_acts}\n{no_r_acts}\nFalse",
          'import sys, rpy2, setuptools; print(any(getattr(f, "__name__", "") == "_Rpy2Finder" for f in sys.meta_path))', [no_r])


# --------------------------------------------------------------------------
# user library
# --------------------------------------------------------------------------

def user_platform() -> str:
    """patch 0001's <platform>-zig for this machine."""
    m = platform.machine().lower()
    if WINDOWS:
        # R's machine on Windows ARM is "aarch64" (extra.c): WD8 a keeps it
        return "win-64-zig" if m in ("amd64", "x86_64") else "win-aarch64-zig"
    if sys.platform == "darwin":
        return "osx-arm64-zig" if m == "arm64" else "osx-64-zig"
    return "linux-64-zig" if m == "x86_64" else f"linux-{m}-zig"


def rscript_of(python: str) -> str:
    return os.path.join(bin_dir(python), "Rscript.exe" if WINDOWS else "Rscript")


def user_library(python: str, work: str) -> None:
    home = os.path.join(work, "home-userlib")
    os.makedirs(home, exist_ok=True)
    env = env_for(home, [bin_dir(python)] + host_path())
    pkg = r_only_package(os.path.join(work, "userlib-pkg"), "rzigUserLib")
    data_home = os.path.join(home, "AppData", "Local") if WINDOWS else os.path.join(home, ".local", "share")
    want = os.path.join(data_home, "R", user_platform())
    code = os.path.join(work, "userlib.R")
    write(code, textwrap.dedent(f"""\
        u <- Sys.getenv("R_LIBS_USER")
        cat("R_LIBS_USER:", u, "\\n")
        np <- function(p) normalizePath(p, winslash = "/", mustWork = FALSE)
        # R builds the default from normalizePath("~"): on macOS TMPDIR is
        # under /var, a link to /private/var (b14-review F-C2)
        stopifnot(dir.exists(u), .libPaths()[1] == np(u),
                  np(dirname(u)) == np("{rstr(want)}"), basename(u) == sub("^(\\\\d+[.]\\\\d+).*", "\\\\1", getRversion()))
        install.packages("{rstr(pkg)}", repos = NULL, type = "source", quiet = TRUE)
        """))
    out = must([rscript_of(python), code], env, "the per-user library: not created, not first, not the documented name, or the install failed")
    print(out.rstrip())
    out = must([rscript_of(python), "-e", 'stopifnot(rzigUserLib::hi() == "hi", dirname(find.package("rzigUserLib")) == .libPaths()[1]); '
                'cat(find.package("rzigUserLib"), "\\n")'], env, "the package install.packages() installed is not found by a new session")
    ok(f"the per-user library {user_platform()}: created at the first start, first in .libPaths(); a new session loads "
       f"{out.strip()}")


# --------------------------------------------------------------------------
# front ends (W1, W10)
# --------------------------------------------------------------------------

def host_cc() -> str | None:
    """A C compiler of the host that works (unix): cc, gcc or clang on
    /usr/bin:/bin (macOS' /usr/bin/cc is a shim that fails without the
    command line tools)."""
    if WINDOWS:
        return None
    for cc in ("cc", "gcc", "clang"):
        exe = shutil.which(cc, path=os.pathsep.join(host_path()))
        if exe and run([exe, "--version"], env_for(os.environ.get("HOME", "/"), host_path()))[0] == 0:
            return exe
    return None


def frontend(python: str, work: str, host: bool = True) -> None:
    home = os.path.join(work, "home-frontend")
    os.makedirs(home, exist_ok=True)
    env = env_for(home, [bin_dir(python)] + host_path())
    script = os.path.join(HERE, "frontend-link-check.R")
    out = must([rscript_of(python), script], env, "a front end linked with R CMD config through rzig")
    print(out.rstrip().splitlines()[-1])
    if not host:
        return
    cc = host_cc()
    if cc:
        out = must([rscript_of(python), script, cc], env, f"a front end linked with R CMD config through {cc}")
        print(out.rstrip().splitlines()[-1])
    else:
        print("note: no working C compiler on the host's PATH; the front end through a host compiler not linked")
    pc = None if WINDOWS else (shutil.which("pkg-config", path=os.pathsep.join(host_path()))
                               or shutil.which("pkgconf", path=os.pathsep.join(host_path())))
    if pc and cc:
        out = must([rscript_of(python), script, f"--pkg-config={pc}", cc], env,
                   "a front end linked with pkg-config's libR")
        print(out.rstrip().splitlines()[-1])
    elif not WINDOWS:
        print("note: no pkg-config (or no C compiler) on the host's PATH; libR.pc's flags not linked")


# --------------------------------------------------------------------------
# rpy2 (W5) and its API mode (W1)
# --------------------------------------------------------------------------

PROBE = r'''
import os, sys
want = sys.argv[1]
# nothing set before rpy2's import (but the mode the API check asks for,
# and R_HOME where a registry R makes the test choose this R)
assert "R_HOME" not in os.environ or os.environ.get("RZIG_PROBE_R_HOME"), "R_HOME set before rpy2"
assert os.environ.get("RPY2_CFFI_MODE") == ("API" if want == "api" else None), os.environ.get("RPY2_CFFI_MODE")
import r_zig
import rpy2.robjects as ro
from rpy2.rinterface_lib import openrlib
mode = openrlib._rinterface_cffi.__name__
home = ro.r("R.home()")[0]
s = ro.r("sum(1:10)")[0]
lib1 = ro.r(".libPaths()[1]")[0]
user = ro.r('normalizePath(Sys.getenv("R_LIBS_USER"), winslash = "/", mustWork = FALSE)')[0]
same = lambda a, b: os.path.normcase(os.path.realpath(a)) == os.path.normcase(os.path.realpath(b))
print("mode:", mode, "R.home():", home, "sum(1:10):", s, ".libPaths()[1]:", lib1)
assert mode == "_rinterface_cffi_" + want, mode
assert same(home, r_zig.r_home()), (home, r_zig.r_home())
assert s == 55 and same(lib1, user), (s, lib1, user)
if want == "api":
    mv = ro.vectors.IntVector([1, 2, 3]).memoryview().tolist()
    assert mv == [1, 2, 3], mv
    print("memoryview:", mv)
if len(sys.argv) > 2:
    ro.r(f'install.packages("{sys.argv[2]}", repos = NULL, type = "source", quiet = TRUE)')
'''
LOAD = r'''
import rpy2.robjects as ro
print("rpy2 loads", ro.r('rzigRpy2::hi(); find.package("rzigRpy2")')[0])
'''


def rpy2_venv(base_python: str, wheel: str, work: str, name: str, home: str) -> str:
    venv = os.path.join(work, name)
    must([base_python, "-m", "venv", venv], env_for(home, host_path()), f"python -m venv {venv}")
    py = os.path.join(venv, "Scripts", "python.exe") if WINDOWS else os.path.join(venv, "bin", "python")
    must([py, "-m", "pip", "--disable-pip-version-check", "install", "--quiet", wheel], env_for(home, host_path()),
         f"pip install {os.path.basename(wheel)}")
    return py


def rpy2(base_python: str, wheel: str, work: str) -> None:
    """Two commands, venv not activated: r-zig, then rpy2."""
    home = os.path.join(work, "home-rpy2")
    no_r = os.path.join(work, "no-r-rpy2")
    os.makedirs(no_r, exist_ok=True)
    py = rpy2_venv(base_python, wheel, work, "venv-rpy2", home)
    # PATH: no R and no venv bin (a venv that is not activated); Windows'
    # System32 so that pip and the probe start
    path = [no_r] + ([os.path.join(SYSROOT, "System32")] if WINDOWS else [])
    log = must([py, "-m", "pip", "--disable-pip-version-check", "install", "-v", "--no-cache-dir", *RPY2],
               env_for(home, path), f"pip install {' '.join(RPY2)} with no R on PATH")
    if "Building wheel for rpy2-rinterface" in log or "Building wheel for rpy2_rinterface" in log:
        if "ABI mode interface built." not in log:
            fail("rpy2-rinterface was built from source, but not in ABI mode", log)
        built = "built from its source in ABI mode (r_zig.pth's build trigger)"
    else:
        built = "a binary wheel of rpy2-rinterface"
    ok(f"pip install {' '.join(RPY2)}, venv not activated: {built}")
    reg = WINDOWS and must([py, "-c", "import r_zig._rpy2 as m; print(m._registry_r())"], env_for(home, path),
                           "r_zig._rpy2._registry_r()").strip().endswith("True")
    extra = {}
    if reg:
        # a registry R: rpy2 would find it, so the finder steps aside;
        # R_HOME chooses this R (the documented way)
        extra = {"R_HOME": must([py, "-c", "import r_zig; print(r_zig.r_home())"], env_for(home, path), "r_zig.r_home()").strip(),
                 "RZIG_PROBE_R_HOME": "1"}
    probe = os.path.join(work, "rpy2-probe.py")
    write(probe, PROBE)
    pkg = r_only_package(os.path.join(work, "rpy2-pkg"), "rzigRpy2")
    out = must([py, "-I", probe, "abi", rstr(pkg)], env_for(home, path, **extra), "rpy2 on the wheel's R (ABI)")
    print(out.rstrip())
    load = os.path.join(work, "rpy2-load.py")
    write(load, LOAD)
    out = must([py, "-I", load], env_for(home, path, **extra), "a package installed through rpy2, in a new process")
    ok(f"rpy2 runs ABI on the wheel's R{' (R_HOME set: a registry R)' if reg else ', nothing set'}; {out.strip()}")


def rpy2_api(base_python: str, wheel: str, work: str) -> None:
    """rpy2-rinterface's API mode built against the wheel's R (W1)."""
    cc = host_cc()
    if WINDOWS or not cc:
        why = "Windows (rpy2's API mode needs MSVC and an R.lib there)" if WINDOWS else "no working C compiler on the host"
        if os.environ.get("CI") == "true" and not WINDOWS:
            fail(f"rpy2's API mode not checked: {why}")
        print(f"note: rpy2's API mode not checked: {why}")
        return
    home = os.path.join(work, "home-rpy2-api")
    no_r = os.path.join(work, "no-r-rpy2-api")
    os.makedirs(no_r, exist_ok=True)
    py = rpy2_venv(base_python, wheel, work, "venv-rpy2-api", home)
    r_home = must([py, "-c", "import r_zig; print(r_zig.r_home())"], env_for(home, host_path()), "r_zig.r_home()").strip()
    # The venv is not activated (no R on PATH) and r_zig.pth leaves a mode
    # that is set alone: R_HOME names R, as the r-zig wheel's description
    # tells API users (b15-wheel R5), whose bin/R rpy2's build runs for
    # `R CMD config`. CC: the compiler found, not the one
    # the python's sysconfig names (a conda python's may not be there)
    log = must([py, "-m", "pip", "--disable-pip-version-check", "install", "-v", "--no-cache-dir",
                "--no-binary", "rpy2-rinterface", *RPY2],
               env_for(home, host_path(), R_HOME=r_home, RPY2_CFFI_MODE="API", CC=cc),
               f"RPY2_CFFI_MODE=API pip install {' '.join(RPY2)} against the wheel's R")
    if "API mode interface built." not in log:
        fail("rpy2-rinterface's API module was not built", log)
    ok(f"rpy2-rinterface built in API mode against the wheel's R with {cc}")
    probe = os.path.join(work, "rpy2-probe.py")
    write(probe, PROBE)
    out = must([py, "-I", probe, "api"], env_for(home, [no_r], RPY2_CFFI_MODE="API"), "rpy2 on the wheel's R (API)")
    print(out.rstrip())
    ok("rpy2 runs API on the wheel's R, memoryview() of an R vector works")


def main() -> None:
    ap = argparse.ArgumentParser(description=__doc__.split("\n\n")[0])
    ap.add_argument("check", choices=["finder", "user-library", "frontend", "rpy2", "rpy2-api"])
    ap.add_argument("--python", help="the venv's python, which has the r-zig wheel (finder, user-library, frontend)")
    ap.add_argument("--r-home", help="that wheel's R_HOME (finder)")
    ap.add_argument("--wheel", help="the r-zig wheel (rpy2, rpy2-api)")
    ap.add_argument("--base-python", default=sys.executable, help="the python the rpy2 venvs are made from")
    ap.add_argument("--work", required=True, help="a scratch directory")
    ap.add_argument("--no-host", action="store_true", help="frontend: rzig only")
    a = ap.parse_args()
    os.makedirs(a.work, exist_ok=True)
    if a.check == "finder":
        finder(a.python, a.r_home, a.work)
    elif a.check == "user-library":
        user_library(a.python, a.work)
    elif a.check == "frontend":
        frontend(a.python, a.work, not a.no_host)
    elif a.check == "rpy2":
        rpy2(a.base_python, a.wheel, a.work)
    else:
        rpy2_api(a.base_python, a.wheel, a.work)


if __name__ == "__main__":
    main()
