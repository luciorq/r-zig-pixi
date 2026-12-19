"""R, built with zig by r-zig-pixi, as an installable wheel.

The wheel carries a relocatable R installation under ``r_zig/R``: R's
base and its graphics (the PNG, JPEG, TIFF and cairo devices, with their
fonts), ICU, libcurl and OpenMP, on every OS; Tcl/Tk and the
translations of R's messages are not in it, and there is no X11. The
``R`` and ``Rscript`` console scripts run it, and
``r_home()``/``environ()`` hand it to embedders such as rpy2.

Packages without compiled code install with this wheel alone. It carries
rzig, the compiler front R's Makeconf names, in ``R_HOME/bin/toolchain``;
the compiler and the build tools come in their own wheels. To compile
packages, ``pip install r-zig-toolchain`` (r-zig-compilers, which brings
the PyPI ``ziglang`` package as the C/C++ compiler; r-zig-build-tools,
which brings GNU make; r-zig-extras, which brings the PyPI ``cmake``
package). r-zig-compilers alone installs packages that have no configure
script and no make rules. Without a group, R CMD INSTALL stops and names
the wheel to add. rzig runs ``$ZIG_BIN``: the console scripts and
``environ()`` set it from the importable ``ziglang``, and when R is
started some other way ``R_HOME/etc/Renviron.site`` points it at a
``ziglang`` installed in the same site-packages directory, and
``R_HOME/etc/Rprofile.site`` puts the ``cmake`` installed there first on
``PATH``. PyPI has no Fortran
compiler: packages with Fortran sources need LLVM flang on PATH
(feat-standalone-toolchain B29). R's 15 recommended packages are the
r-zig-recommended wheel. Every r-zig wheel of one build has the same
version, ``<R version>.post<build>``, and requires the others exactly.
"""

from __future__ import annotations

import os
import sys

__all__ = ["R_VERSION", "prefix", "r_home", "zig_bin", "environ", "main", "main_rscript"]

# Filled in by scripts/make-wheel.py when the wheel is assembled.
R_VERSION = "@R_VERSION@"
__version__ = "@WHEEL_VERSION@"

_HERE = os.path.dirname(os.path.abspath(__file__))


def prefix() -> str:
    """The installation prefix: ``bin/R``, ``bin/Rscript``, ``lib/``
    (Windows: ``bin/R.bat``, ``lib/R/bin/R.exe``)."""
    return os.path.join(_HERE, "R")


def r_home() -> str:
    """R_HOME of the bundled R (what ``R.home()`` reports)."""
    return os.path.join(_HERE, "R", "lib", "R")


def zig_bin() -> str | None:
    """Path of the zig binary shipped by the ``ziglang`` package, if importable."""
    try:
        import ziglang
    except ImportError:
        return None
    exe = os.path.join(os.path.dirname(ziglang.__file__), "zig.exe" if os.name == "nt" else "zig")
    return exe if os.path.isfile(exe) else None


def environ(base: dict[str, str] | None = None) -> dict[str, str]:
    """A copy of ``base`` (default: ``os.environ``) set up to run this R.

    Sets ``R_HOME`` (what embedders like rpy2 read) and, unless already
    set, ``ZIG_BIN`` (the zig R's compilers run).
    """
    env = dict(os.environ if base is None else base)
    env["R_HOME"] = r_home()
    zig = env.get("ZIG_BIN") or zig_bin()
    if zig:
        # forward slashes on Windows, for a user's ZIG_BIN too (b14-review
        # B8): R reads ZIG_BIN again through R_HOME/etc/Renviron.site's
        # ${ZIG_BIN-...}, which takes a backslash as an escape and drops it
        env["ZIG_BIN"] = zig.replace("\\", "/") if os.name == "nt" else zig
    return env


def _exec(name: str, args: list[str]) -> None:
    env = environ()
    # R derives R_HOME from its own location and, on unix, warns
    # ("ignoring environment value of R_HOME") whenever the environment
    # disagrees, e.g. a system R's R_HOME left in the shell. Let it derive.
    del env["R_HOME"]
    if os.name == "nt":
        # Windows: R_HOME/bin's R.exe and Rscript.exe, on win-64 front
        # ends that start R_HOME/bin/x64's, on win-arm64 the programs
        # themselves (no sub-architecture). No exec there: os.execve starts a new
        # process and returns to the console at once, so wait for it.
        import subprocess

        exe = os.path.join(r_home(), "bin", name + ".exe")
        raise SystemExit(subprocess.call([exe, *args], env=env))
    exe = os.path.join(prefix(), "bin", name)
    os.execve(exe, [exe, *args], env)


def main(argv: list[str] | None = None) -> None:
    """Console script ``R`` (and ``python -m r_zig``)."""
    _exec("R", sys.argv[1:] if argv is None else argv)


def main_rscript(argv: list[str] | None = None) -> None:
    """Console script ``Rscript``."""
    _exec("Rscript", sys.argv[1:] if argv is None else argv)
