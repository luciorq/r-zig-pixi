#!/usr/bin/env python3
"""The release's files, checked before anything is published.

release.yaml's assemble job runs this on what one build-r run made (the
standalone archives with their .sha256, the toolchain groups' archives
and the wheels), so that nothing reaches a GitHub Release or PyPI unless
the whole set is there, every archive matches its .sha256 and every wheel
is one PyPI accepts (.github/devdocs/b15-release/PLAN.md: SR3, SR8, and
the wheel lane's W8 checks):

  release-assets.py --tag v4.6.2-15 --files <dir> --wheels <dir>
                    [--root <checkout>] [--sums <file>]

Every failure is listed before the exit status 1:
- the tag is v<R version>-<build number>, and both equal the checkout's
  (pixi.toml's R_VERSION, recipe/recipe.yaml's one `number:` line);
- the add-ons here (ADDONS) are the checkout's (zigbuild/addons.tsv);
- <files> holds exactly the expected archives and their .sha256 files
  (one line: the archive's sha256 and its name, `*name` on Windows,
  sha256sum's binary mode), nine for each
  platform P with its archive type X (tar.gz; Windows zip):
    R-<v>-P.X                       the base
    R-<v>-P-graphics.X, R-<v>-P-translations.X, R-<v>-P-tcltk.X,
    R-<v>-P-openblas.X
                                    the add-ons, extracted over the base
    R-<v>-P-recommended.X           R's recommended packages
    R-<v>-P-compilers.tar.xz, R-<v>-P-build-tools.X, R-<v>-P-extras.X
  (one R per platform, runtime-capabilities RC-D4; until build 19 a base
  and a recommended archive per flavor, R-<v>-<flavor>-P...);
- <wheels> holds exactly one wheel of each name of --names per platform
  tag (PLATFORMS), each version <R version>.post<build number> (WD1),
  with no build tag and at most 100 MiB (PyPI's default limit per file;
  with --pypi none, no upload to an index, a larger one is a warning);
  each METADATA's Name and Version are the file name's, and each
  Requires-Dist on another of the names pins this version exactly (==);
  when trove-classifiers is importable (release.yaml installs it, pinned,
  with twine) every Classifier is one PyPI knows (--require-trove makes
  its absence an error);
- --sums <file>: writes SHA256SUMS, sha256sum -c's format, over every
  archive and wheel by name.
Standard library only: the runner's python3 runs it.
"""
import argparse
import email.parser
import hashlib
import os
import re
import sys
import zipfile

# The six platforms: the archives' type and the wheels' platform tag. The
# tags carry the floors the release notes state (glibc 2.17, macOS 13):
# make-wheel.py computes them from the binaries, so a raised floor fails
# here until the notes and this table say so.
PLATFORMS = {
    "linux-64": ("tar.gz", "manylinux_2_17_x86_64.manylinux2014_x86_64"),
    "linux-aarch64": ("tar.gz", "manylinux_2_17_aarch64.manylinux2014_aarch64"),
    "osx-64": ("tar.gz", "macosx_13_0_x86_64"),
    "osx-arm64": ("tar.gz", "macosx_13_0_arm64"),
    "win-64": ("zip", "win_amd64"),
    "win-arm64": ("zip", "win_arm64"),
}
GROUPS = ("compilers", "build-tools", "extras")
# The add-ons, each an archive of its own per platform: the names of
# zigbuild/addons.tsv, in its order (checkout_addons holds them to it).
ADDONS = ("graphics", "translations", "tcltk", "openblas")
# PyPI's default upload limit per file.
MAX_WHEEL = 100 * 1024 * 1024
WHEEL_RE = re.compile(
    r"^(?P<name>[A-Za-z0-9_.]+)-(?P<version>[^-]+)(?:-(?P<build>\d[^-]*))?"
    r"-(?P<py>[^-]+)-(?P<abi>[^-]+)-(?P<plat>[^-]+)\.whl$")
REQ_RE = re.compile(r"^\s*([A-Za-z0-9][A-Za-z0-9._-]*)\s*(?:\[[^]]*\])?\s*([^;]*)")

errors = []


def error(msg):
    errors.append(msg)
    prefix = "::error::" if os.environ.get("GITHUB_ACTIONS") == "true" else "error: "
    print(prefix + msg, file=sys.stderr)


def normalize(name):
    """PEP 503's form: r_zig_build_tools and r-zig-build-tools are one name."""
    return re.sub(r"[-_.]+", "-", name).lower()


def sha256(path):
    h = hashlib.sha256()
    with open(path, "rb") as f:
        for block in iter(lambda: f.read(1 << 20), b""):
            h.update(block)
    return h.hexdigest()


def checkout_versions(root):
    """pixi.toml's R_VERSION (its first assignment) and recipe.yaml's build number."""
    with open(os.path.join(root, "pixi.toml"), encoding="utf-8") as f:
        m = re.search(r'^R_VERSION = "([^"]+)"', f.read(), re.M)
    r_version = m.group(1) if m else None
    with open(os.path.join(root, "recipe", "recipe.yaml"), encoding="utf-8") as f:
        numbers = re.findall(r"^  number: (\d+)\s*$", f.read(), re.M)
    if r_version is None:
        error("pixi.toml has no R_VERSION line")
    if len(numbers) != 1:
        error(f"recipe/recipe.yaml has {len(numbers)} `  number:` lines, not one")
    return r_version, (numbers[0] if len(numbers) == 1 else None)


def checkout_addons(root):
    """The add-ons of zigbuild/addons.tsv (its first column, in its order) must be ADDONS."""
    path = os.path.join(root, "zigbuild", "addons.tsv")
    names = []
    try:
        with open(path, encoding="utf-8") as f:
            for line in f:
                fields = line.rstrip("\r\n").split("\t")
                if line.startswith("#") or len(fields) != 4 or fields[0] == "addon":
                    continue
                if fields[0] not in names:
                    names.append(fields[0])
    except OSError as e:
        error(f"cannot read {path}: {e}")
        return
    if tuple(names) != ADDONS:
        error(f"zigbuild/addons.tsv names the add-ons {' '.join(names) or '(none)'}, "
              f"this script expects {' '.join(ADDONS)} (ADDONS)")


def expected_archives(v):
    names = set()
    for p, (ext, _) in PLATFORMS.items():
        names.add(f"R-{v}-{p}.{ext}")
        names.update(f"R-{v}-{p}-{a}.{ext}" for a in ADDONS)
        names.add(f"R-{v}-{p}-recommended.{ext}")
        for g in GROUPS:
            names.add(f"R-{v}-{p}-{g}.{'tar.xz' if g == 'compilers' else ext}")
    return names


def check_archives(files, v):
    present = sorted(n for n in os.listdir(files) if os.path.isfile(os.path.join(files, n)))
    archives = {n for n in present if not n.endswith(".sha256")}
    sums = {n[:-len(".sha256")] for n in present if n.endswith(".sha256")}
    want = expected_archives(v)
    for n in sorted(want - archives):
        error(f"missing archive {n}")
    for n in sorted(archives - want):
        error(f"unexpected file {n} (not an archive this release holds)")
    for n in sorted(sums - archives):
        error(f"{n}.sha256 without its archive")
    for n in sorted(archives & want):
        if n not in sums:
            error(f"{n} has no {n}.sha256")
            continue
        with open(os.path.join(files, n + ".sha256"), encoding="utf-8") as f:
            words = f.read().split()
        # sha256sum's `*name` is its binary mode, which MSYS's writes on
        # Windows (the Windows archives' .sha256)
        if len(words) == 2 and words[1].startswith("*"):
            words[1] = words[1][1:]
        actual = sha256(os.path.join(files, n))
        if words != [actual, n]:
            error(f"{n}.sha256 says {' '.join(words)!r}, the file is {actual}  {n}")
    return sorted(archives & want)


def metadata(path):
    with zipfile.ZipFile(path) as z:
        md = [n for n in z.namelist() if n.count("/") == 1 and n.endswith(".dist-info/METADATA")]
        if len(md) != 1:
            return None
        return email.parser.HeaderParser().parsestr(z.read(md[0]).decode("utf-8"))


def check_wheels(wheels, version, names, require_trove, pypi):
    try:
        from trove_classifiers import classifiers as known
    except ImportError:
        known = None
        if require_trove:
            error("trove-classifiers is not importable (--require-trove)")
    want = {normalize(n) for n in names}
    tags = {tag for _, tag in PLATFORMS.values()}
    seen = {}
    found = []
    for f in sorted(os.listdir(wheels)):
        path = os.path.join(wheels, f)
        if not f.endswith(".whl"):
            error(f"unexpected file {f} among the wheels")
            continue
        m = WHEEL_RE.match(f)
        if not m:
            error(f"{f} is not a wheel file name")
            continue
        name = normalize(m["name"])
        if name not in want:
            error(f"{f}: {name} is not one of the names ({' '.join(sorted(want))})")
            continue
        if m["version"] != version:
            error(f"{f}: version {m['version']}, not {version}")
        if m["build"]:
            error(f"{f}: a build tag ({m['build']}): one version per build, no build tags (WD1)")
        if (m["py"], m["abi"]) != ("py3", "none"):
            error(f"{f}: tags {m['py']}-{m['abi']}, not py3-none")
        if m["plat"] not in tags:
            error(f"{f}: platform tag {m['plat']} is none of the six ({' '.join(sorted(tags))})")
        seen.setdefault((m["plat"], name), []).append(f)
        size = os.path.getsize(path)
        if size > MAX_WHEEL:
            msg = f"{f}: {size} bytes, over PyPI's {MAX_WHEEL}"
            if pypi == "none":
                print(f"::warning::{msg}: this release cannot go to PyPI as it is", file=sys.stderr)
            else:
                error(msg)
        md = metadata(path)
        if md is None:
            error(f"{f}: no single <name>.dist-info/METADATA")
            continue
        if normalize(md.get("Name", "")) != name or md.get("Version") != m["version"]:
            error(f"{f}: METADATA says {md.get('Name')} {md.get('Version')}")
        for req in md.get_all("Requires-Dist") or []:
            r = REQ_RE.match(req)
            if r and normalize(r[1]) in want and r[2].strip() != f"=={version}":
                error(f"{f}: Requires-Dist {req!r} does not pin =={version}")
        if known is not None:
            for c in md.get_all("Classifier") or []:
                if c not in known:
                    error(f"{f}: Classifier {c!r} is not one of PyPI's (trove-classifiers)")
        found.append(f)
    for tag in sorted(tags):
        for name in sorted(want):
            n = len(seen.get((tag, name), []))
            if n != 1:
                error(f"{n} wheels of {name} for {tag}, not one")
    return found


def main():
    ap = argparse.ArgumentParser(description=__doc__.split("\n\n")[0])
    ap.add_argument("--tag", required=True, help="v<R version>-<build number>")
    ap.add_argument("--root", default=".", help="the checkout (pixi.toml, recipe/recipe.yaml)")
    ap.add_argument("--files", required=True, help="the archives and their .sha256")
    ap.add_argument("--wheels", required=True, help="the wheels")
    ap.add_argument("--names", default="r-zig r-zig-compilers r-zig-build-tools r-zig-extras r-zig-recommended r-zig-toolchain",
                    help="the PyPI names, one wheel each per platform")
    ap.add_argument("--require-trove", action="store_true", help="fail without trove-classifiers")
    ap.add_argument("--pypi", choices=("none", "testpypi", "pypi"), default="pypi",
                    help="where the wheels go after this; none: PyPI's size limit only warns")
    ap.add_argument("--sums", help="write SHA256SUMS over every archive and wheel here")
    args = ap.parse_args()

    m = re.fullmatch(r"v(\d+\.\d+\.\d+)-(\d+)", args.tag)
    if not m:
        error(f"tag {args.tag} is not v<R version>-<build number>")
        return 1
    v, number = m[1], m[2]
    r_version, recipe_number = checkout_versions(args.root)
    if r_version is not None and r_version != v:
        error(f"tag {args.tag}: R {v}, the checkout's R_VERSION is {r_version}")
    if recipe_number is not None and recipe_number != number:
        error(f"tag {args.tag}: build {number}, the checkout's recipe number is {recipe_number}")
    version = f"{v}.post{number}"
    checkout_addons(args.root)

    archives = check_archives(args.files, v)
    wheels = check_wheels(args.wheels, version, args.names.split(), args.require_trove, args.pypi)
    print(f"{len(archives)} archives, {len(wheels)} wheels (version {version}) for {len(PLATFORMS)} platforms")
    if errors:
        print(f"{len(errors)} problem(s): nothing may be published", file=sys.stderr)
        return 1
    if args.sums:
        lines = [f"{sha256(os.path.join(args.files, n))}  {n}\n" for n in archives]
        lines += [f"{sha256(os.path.join(args.wheels, n))}  {n}\n" for n in wheels]
        lines.sort(key=lambda l: l.split("  ", 1)[1])
        with open(args.sums, "w", encoding="utf-8", newline="\n") as f:
            f.writelines(lines)
        print(f"{args.sums}: {len(lines)} files")
    return 0


if __name__ == "__main__":
    sys.exit(main())
