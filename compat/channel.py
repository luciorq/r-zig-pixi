#!/usr/bin/env python3
"""Binary R packages as a conda channel directory.

  python3 compat/channel.py --bin=DIR[=N] [--bin=DIR=N ...] --out=DIR
          --subdir=linux-64
          (--cache=DIR --sources-url=URL [--manifest=FILE]
           [--allow=PACKAGE=REASON] [...]
           | --notices=DIR | --private-test) [--leave-out-refused]
          [--only=FILE] [--build-number=N] [--abi=N] [--base-url=URL]
          [--r-dep=SPEC] [--bioc=FILE] [--level=19] [--jobs=4]

--bin is an output directory of compat/binary.R (binaries.tsv and the
.tar.gz files it names, .zip for Windows). Each package with state "ok"
becomes OUT/SUBDIR/rz-<source>-<package>-<version>-r<XY>_<N>.conda with
the payload lib/R/library/<Package>/ (Library/lib/R/library/<Package>/
on Windows). <source> is cran, or bioc for the names in --bioc=FILE;
<package> is in lower case; <version> has "." for "-"; <XY> is the R
series in the binary's Built field; <N> is --build-number (default 0).
Several --bin make one channel, each with the build number behind its "=";
no package may be in two of them.
With --abi=A the build string is r<XY>a<A>_<N>: A is a number, the build
line of the R that built the binaries, which r-zig's R checks before it
installs the file. OUT/SUBDIR must hold no .conda file at the start.

A file that others download needs notices: what is inside, under which
licences, with their texts and the addresses of the sources. compat/notices.py
makes them from --bin's logs, sources.tsv and environment.tsv, the manifest
of the zig-* libraries and a cache of sources (its options: see there). Or it
made them before, for binaries of several builds: then they are in --notices
(default: notices/ in --bin). They name the place of our own copies of the
sources (--sources-url, see compat/sources.py) and the commit of the build
scripts; a channel for others is not made without. They go into the package,
where R's library has them (<Package>/rzig-notices/, and in R's list of the
package's files, <Package>/SHA256; a Windows binary has the list MD5 instead,
which stays as it is, so R does not check them there), and into the file's
info/licenses/. The license field is that of the whole binary, in SPDX form,
not that of the R package alone. A package that cannot be passed on stops the
run, before anything is written; with --leave-out-refused it is left out, with
the packages that need it, and OUT/refused-<subdir>.tsv says why.
--private-test makes a channel without notices, for a test on your own
machines: channel-info says so, and it must not be published.

Also written:
  OUT/SUBDIR/repodata.json and OUT/noarch/repodata.json for conda
  clients;
  OUT/SUBDIR/PACKAGES and PACKAGES.gz for R (contriburl is the channel's
  URL and SUBDIR; File: names the .conda beside it, since R joins the
  two);
  OUT/r/SUBDIR/r<XY>a<A>/src/contrib/PACKAGES and PACKAGES.gz, the same index
  where `options(repos = "<channel>/r/SUBDIR/r<XY>a<A>")` looks for it (File:
  is the path back to the .conda, ../../../../../SUBDIR/<file>, or with
  --base-url=URL the full URL/SUBDIR/<file>). An R of another build line finds
  nothing there, and not files it must refuse. Without --abi, and also with
  --private-test, it is in OUT/r/SUBDIR/src/contrib;
  OUT/channel-<subdir>.tsv (each file's sha256 and the binary it came from),
  OUT/sources-<subdir>.tsv (the address and sha256 of every source of what is in
  the files: what has to stay available) and
  OUT/channel-info-<subdir>.txt (the zstd version and level, the Python version,
  the build numbers, --r-dep, --abi, whether the files have notices, where the
  copies of the sources are).
Every index row has the file's SHA256.

Dependencies are the package's Depends and Imports with their version
bounds, without base R's packages and without LinkingTo. --r-dep=SPEC
adds one conda spec to every package. R's 15 recommended packages are
left out: r-zig-recommended owns them, and a dependency on one names
that package, without a version bound. --only names a file of package
names: the others are left out; a name that is not built stops the run.
So does a dependency that is not in the channel (but not for --private-test
without --only).

The same input gives the same bytes: nothing is unpacked to disk, so no
owner, time or order of this machine gets in; every time is the
package's own (the binary's Built field); zstd runs at --level (default
19) with four worker threads, the shared packer's mode
(zig-toolchain-core's canonicalize-conda; any count of one or more gives
the same bytes, none differs above one zstd job, about 32 MiB at level
19: register ZT-119, wave18 W18-U4). The count is fixed in compress();
--jobs (default 4) is the number of packages packed at once and does not
change the bytes. The zstd library's version is part of the result and
is in channel-info-<subdir>.txt.

Python 3.14 or newer (compression.zstd), standard library only.
"""
import argparse, gzip, hashlib, io, json, os, re, sys, tarfile, zipfile, zlib
from calendar import timegm
from concurrent.futures import ThreadPoolExecutor
from time import strptime, gmtime
from compression import zstd

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))      # python3 -I leaves it out
import notices
from licences import dcf

BASE = set("R base compiler datasets graphics grDevices grid methods parallel "
           "splines stats stats4 tcltk tools utils".split())
# R's 15 recommended packages: r-zig-recommended owns them (one owner of
# each library directory; feat-just-works F80 (5), wave18 W18-U2 a). They
# are left out of the channel, and a dependency on one names that package,
# without a version (its own number is r-zig's).
RECOMMENDED = notices.RECOMMENDED
RECOMMENDED_NAME = "r-zig-recommended"
ARCH = {"linux-64": ("linux", "x86_64"), "linux-aarch64": ("linux", "aarch64"),
        "osx-64": ("osx", "x86_64"), "osx-arm64": ("osx", "arm64"),
        "win-64": ("win", "x86_64"), "win-arm64": ("win", "arm64")}
PREFIX = {"win": "Library/lib/R/library/"}


def conda_version(v):
    return v.replace("-", ".")


def deps_of(d, name_of):
    """Depends and Imports as conda specs: run dependencies only, no LinkingTo."""
    out = {}
    for field in ("Depends", "Imports"):
        for item in d.get(field, "").split(","):
            m = re.match(r"\s*([A-Za-z][A-Za-z0-9.]*)\s*(?:\(\s*([<>=!]+)\s*([^)\s]+)\s*\))?\s*$", item)
            if not m:
                if item.strip():
                    sys.exit("cannot read the dependency %r of %s" % (item, d.get("Package")))
                continue
            pkg, op, ver = m.groups()
            if pkg in BASE:
                continue
            spec = out.setdefault(name_of(pkg), [])
            if op and pkg not in RECOMMENDED:
                spec.append(op + conda_version(ver))
    return sorted(k + (" " + ",".join(sorted(set(v))) if v else "") for k, v in out.items())


def tar_bytes(members):
    """members: (name, mode, mtime, link target or None, data or None), in order."""
    f = io.BytesIO()
    with tarfile.open(fileobj=f, mode="w", format=tarfile.PAX_FORMAT) as t:
        for name, mode, mtime, link, data in members:
            i = tarfile.TarInfo(name)
            i.mode, i.mtime, i.uid, i.gid, i.uname, i.gname = mode, mtime, 0, 0, "", ""
            if link is not None:
                i.type, i.linkname = tarfile.SYMTYPE, link
                t.addfile(i)
            elif data is None:
                i.type = tarfile.DIRTYPE
                t.addfile(i)
            else:
                i.size = len(data)
                t.addfile(i, io.BytesIO(data))
    return f.getvalue()


def compress(b, level):
    p = zstd.CompressionParameter
    return zstd.compress(b, options={p.compression_level: level, p.checksum_flag: 1,
                                     p.content_size_flag: 1, p.nb_workers: 4})


def read_zip(path, package):
    """The same for a Windows binary. A zip's times are local times and it
    holds no modes: the caller gives every member the package's time."""
    files, dirs = {}, set()
    with zipfile.ZipFile(path) as z:
        for i in z.infolist():
            name = i.filename.rstrip("/")
            if name != package and not name.startswith(package + "/") or ".." in name.split("/"):
                sys.exit("%s: a member outside %s/: %s" % (path, package, name))
            if i.is_dir():
                dirs.add(name)
            else:
                mode = 0o755 if name.lower().endswith((".dll", ".exe")) else 0o644
                files[name] = (mode, None, None, z.read(i))
    parents = {n.rsplit("/", 1)[0] for n in files} | {n.rsplit("/", 1)[0] for n in dirs if "/" in n}
    return files, sorted(dirs - parents - {package})


def read_binary(path, package):
    """The members of a binary package: files, links and empty directories, by name."""
    try:
        return read_zip(path, package) if path.endswith(".zip") else read_tar(path, package)
    except (OSError, EOFError, KeyError, ValueError, tarfile.TarError, zipfile.BadZipFile, zlib.error) as e:
        sys.exit("%s cannot be read: %s" % (path, e))


def read_tar(path, package):
    files, dirs = {}, set()
    with tarfile.open(path, "r:*") as t:
        ms = t.getmembers()
        by = {m.name.rstrip("/"): m for m in ms}
        for m in ms:
            name = m.name.rstrip("/")
            if name != package and not name.startswith(package + "/"):
                sys.exit("%s: a member outside %s/: %s" % (path, package, name))
            if ".." in name.split("/"):
                sys.exit("%s: a member with ..: %s" % (path, name))
            if m.isdir():
                dirs.add(name)
            elif m.issym():
                files[name] = (0o777, m.mtime, m.linkname, None)
            elif m.isreg() or m.islnk():
                src = m if m.isreg() else by[m.linkname.rstrip("/")]
                mode = 0o755 if src.mode & 0o111 else 0o644
                files[name] = (mode, m.mtime, None, t.extractfile(src).read())
            else:
                sys.exit("%s: a member that is no file, link or directory: %s" % (path, name))
    parents = {n.rsplit("/", 1)[0] for n in files} | {n.rsplit("/", 1)[0] for n in dirs if "/" in n}
    empty = sorted(dirs - parents)
    return files, empty


def find_notices(a, rows):
    """{package: its Notices}, made now or read from --notices; nothing for a private test."""
    if a.private_test:
        return {}
    found = {}
    for d in dict.fromkeys(r["dir"] for r in rows):
        mine, kept = [r for r in rows if r["dir"] == d], a.notices or os.path.join(d, "notices")
        if not a.cache and os.path.isdir(kept):
            if more := [x for x in ("allow", "sources_url", "commit") if getattr(a, x)]:
                sys.exit("%s was made before: give --%s to compat/notices.py" % (kept, more[0].replace("_", "-")))
            got = {r["package"]: notices.load(kept, r["package"], (r["file"], r["sha256"])) for r in mine}
            # no reason to leave a package out: they have to be made
            if none := ["%s: %s" % (p, n.refused[0]) for p, n in got.items() if n.refused[:1] and n.refused[0].startswith(notices.NONE)]:
                sys.exit("make the notices first (compat/notices.py): " + "; ".join(none))
            found.update(got)
            continue
        if not a.cache:
            sys.exit("a channel that others can download needs notices: give --cache (see compat/notices.py), or run "
                     "compat/notices.py before. --private-test makes a channel for your own machines without them")
        b = notices.build_of(argparse.Namespace(**{**vars(a), "bin": d}))
        found.update((p, b.of_package(p, {k: v[3] or b"" for k, v in read_binary(os.path.join(d, r["file"]), p)[0].items()}))
                     for p, r in ((r["package"], r) for r in mine))
    for what, option in (("copies", "--sources-url: where our copies of the sources will be (compat/sources.py)"),
                         ("commit", "--commit: the commit of r-zig whose scripts built the binaries")):
        if none := [p for p, n in found.items() if "INSIDE.tsv" in n.files and not getattr(notices.inside(n.files["INSIDE.tsv"]), what)]:
            sys.exit("the notices of %s%s lack %s" % (none[0], " and %d more" % (len(none) - 1) if none[1:] else "", option))
    return found


BUILT = re.compile(r"R \d+\.\d+\.[^;]*;[^;]*; \d{4}-\d\d-\d\d \d\d:\d\d:\d\d UTC;.*")


def names_in(path):
    """The names in a file, one a line or with spaces between them."""
    try:
        with open(path, encoding="utf-8") as f:
            return set(f.read().split())
    except (OSError, ValueError) as e:
        sys.exit("%s cannot be read: %s" % (path, getattr(e, "strerror", None) or e))


def look(rows):
    """Each binary's DESCRIPTION into its row, before anything is written: it is the file that binaries.tsv names, and all are of
    one series of R."""
    for r in rows:
        path = os.path.join(r["dir"], r["file"])
        files, _ = read_binary(path, r["package"])
        with open(path, "rb") as f:
            if hashlib.file_digest(f, "sha256").hexdigest() != r["sha256"]:
                sys.exit("%s is not the file binaries.tsv names (sha256)" % path)
        if (at := r["package"] + "/DESCRIPTION") not in files:
            sys.exit("%s has no DESCRIPTION" % path)
        r["d"] = dcf(files[at][3].decode("utf-8", "replace"))
        if not BUILT.fullmatch(r["d"].get("Built", "")):
            sys.exit("%s is no binary package: its DESCRIPTION has no Built field as R writes it" % path)
    if len(of := sorted({re.match(r"R (\d+\.\d+)|", r["d"].get("Built", ""))[0] for r in rows})) > 1:
        sys.exit("the binaries are of more than one R: " + ", ".join(of))


def leave_out(a, rows, found):
    """The rows that can be passed on, and why not the others: {package: reasons}."""
    refused = {p: n.refused for p, n in found.items() if n.refused}
    if refused and not a.leave_out_refused:
        for p, why in sorted(refused.items()):
            for x in why:
                print("REFUSED %s: %s" % (p, x))
        sys.exit("%d of %d packages cannot be passed on (--allow=PACKAGE=REASON, or --leave-out-refused)"
                 % (len(refused), len(rows)))
    if refused:
        needs = {r["package"]: deps_of(r["d"], lambda p: p) for r in rows}
        while more := {p: ["it needs %s, which is left out" % x] for p, xs in needs.items() if p not in refused
                       for x in (x.split(" ")[0] for x in xs) if x in refused}:
            refused.update(more)
    return [r for r in rows if r["package"] not in refused], refused


def one(job):
    a, row = job["args"], job["row"]
    pkg, d = row["package"], row["d"]
    files, empty = read_binary(os.path.join(row["dir"], row["file"]), pkg)
    built = [x.strip() for x in d["Built"].split(";")]
    rmm = re.match(r"R (\d+)\.(\d+)\.", built[0])
    stamp = timegm(strptime(built[2], "%Y-%m-%d %H:%M:%S UTC"))
    name, ver, n = job["name_of"](pkg), conda_version(d["Version"]), job["notices"]
    build = "r%s%s%s_%d" % (rmm.group(1), rmm.group(2), "a" + a.abi if a.abi else "", row["n"])
    stem = "%s-%s-%s" % (name, ver, build)

    texts = n.files if n else {}
    files.update(("%s/rzig-notices/%s" % (pkg, k), (0o644, None, None, v)) for k, v in texts.items())
    # R's own list of a package's files, which it checks at the installation (tools::checkSHA256sums). A Windows
    # binary has MD5 in its place; R does not ask for files that this one lacks
    if texts and (sums := "%s/SHA256" % pkg) in files:
        mode, mtime, link, b = files[sums]
        files[sums] = (mode, mtime, link, b + "".join("%s %d rzig-notices/%s\n" % (hashlib.sha256(v).hexdigest(), len(v), k)
                                                      for k, v in sorted(texts.items())).encode())
    licence = n.licence if n else d.get("License", "")
    members, paths = [], []
    prefix = PREFIX.get(ARCH[a.subdir][0], "lib/R/library/")
    for n in sorted(set(files) | set(empty)):
        rel = prefix + n
        if n in files:
            mode, mtime, link, data = files[n]
            members.append((rel, mode, stamp if mtime is None else mtime, link, data))
            if link is not None:
                paths.append({"_path": rel, "path_type": "softlink"})
            else:
                paths.append({"_path": rel, "path_type": "hardlink",
                              "sha256": hashlib.sha256(data).hexdigest(), "size_in_bytes": len(data)})
        else:
            members.append((rel, 0o755, stamp, None, None))
            paths.append({"_path": rel, "path_type": "directory"})

    depends = deps_of(d, job["name_of"])
    if a.r_dep:
        depends = [a.r_dep] + depends
    plat, arch = ARCH[a.subdir]
    index = {"arch": arch, "build": build, "build_number": row["n"], "depends": depends,
             "license": licence, "name": name, "platform": plat, "subdir": a.subdir,
             "timestamp": stamp * 1000, "version": ver}
    about = {"home": d.get("URL", "").split(",")[0].strip(), "license": licence,
             "summary": d.get("Title", "")}
    js = lambda o: (json.dumps(o, indent=2, sort_keys=True, ensure_ascii=False) + "\n").encode()
    info = [("info/about.json", 0o644, stamp, None, js(about)),
            ("info/files", 0o644, stamp, None,
             ("\n".join(p["_path"] for p in paths if p["path_type"] != "directory") + "\n").encode()),
            ("info/index.json", 0o644, stamp, None, js(index)),
            *(("info/licenses/" + k, 0o644, stamp, None, v) for k, v in sorted(texts.items())),
            ("info/paths.json", 0o644, stamp, None, js({"paths": paths, "paths_version": 1}))]

    out = io.BytesIO()
    when = gmtime(max(stamp, 315532800))[:6]          # a zip holds no time before 1980
    with zipfile.ZipFile(out, "w", zipfile.ZIP_STORED) as z:
        for mname, data in (("metadata.json", b'{"conda_pkg_format_version": 2}'),
                            ("pkg-%s.tar.zst" % stem, compress(tar_bytes(members), a.level)),
                            ("info-%s.tar.zst" % stem, compress(tar_bytes(info), a.level))):
            zi = zipfile.ZipInfo(mname, when)
            zi.create_system, zi.external_attr, zi.compress_type = 3, 0o644 << 16, zipfile.ZIP_STORED
            z.writestr(zi, data)
    b = out.getvalue()
    fn = stem + ".conda"
    with open(os.path.join(a.out, a.subdir, fn), "wb") as f:
        f.write(b)
    rec = dict(index, md5=hashlib.md5(b).hexdigest(), sha256=hashlib.sha256(b).hexdigest(), size=len(b))
    r = ["Package: " + pkg, "Version: " + d["Version"]] + \
        ["%s: %s" % (k, d[k]) for k in ("Depends", "Imports") if k in d] + \
        ["File: @FILE@", "SHA256: " + rec["sha256"], "Built: " + d["Built"]]
    return {"fn": fn, "rec": rec, "r": "\n".join(r), "pkg": pkg, "version": d["Version"], "name": name,
            "source": row["sha256"], "files": len(files), "line": build.rsplit("_", 1)[0]}


def sources_of(found):
    """The sources of all things in the files: {(address, sha256): the shortest of their names}."""
    out = {}
    for n in found:
        for r in notices.inside(n.files["INSIDE.tsv"]).rows:
            if r["source_sha256"]:           # r-zig's own objects name its repository only
                out.setdefault((r["source"], r["source_sha256"]), set()).add(r["name"])
    return {k: min(v, key=lambda x: (len(x), x)) for k, v in sorted(out.items())}


def main():
    ap = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    ap.add_argument("--bin", required=True, action="append", metavar="DIR[=N]", help="N: the build number of its packages")
    ap.add_argument("--out", required=True)
    ap.add_argument("--subdir", required=True, choices=sorted(ARCH))
    ap.add_argument("--only", default="", help="a file of package names; the others are left out")
    ap.add_argument("--build-number", type=int, default=0)
    ap.add_argument("--abi", default="", help="the build line of the R that built the binaries (a number); part of the build string")
    ap.add_argument("--base-url", default="", help="the channel's URL: the index under r/ then names each file by its full URL")
    ap.add_argument("--r-dep", default="", help="a conda spec every package depends on (the R it was built by)")
    ap.add_argument("--bioc", default="", help="a file of Bioconductor package names (rz-bioc-<pkg>)")
    ap.add_argument("--level", type=int, default=19)
    ap.add_argument("--jobs", type=int, default=4)
    notices.options(ap)
    ap.add_argument("--notices", default="",
                    help="what compat/notices.py made before for these binaries (default: notices/ in --bin)")
    ap.add_argument("--leave-out-refused", action="store_true", help="leave out what cannot be passed on, and what needs it")
    ap.add_argument("--private-test", action="store_true", help="no notices: for your own machines, not for publication")
    a = ap.parse_args()
    if a.abi and not re.fullmatch(r"[0-9]+", a.abi):
        sys.exit("--abi is a number")
    if a.jobs < 1:
        sys.exit("--jobs is 1 or more")
    bioc = names_in(a.bioc) if a.bioc else set()
    name_of = lambda p: (RECOMMENDED_NAME if p in RECOMMENDED
                         else "rz-%s-%s" % ("bioc" if p in bioc else "cran", p.lower()))

    rows = []
    for d, n in (re.fullmatch(r"(.*?)(?:=(\d+))?", x).groups() for x in a.bin):
        for row in notices.table(os.path.join(d, "binaries.tsv")):
            if row["state"] == "ok":
                rows.append(dict(row, dir=d, n=a.build_number if n is None else int(n)))
    names = [r["package"] for r in rows]
    if twice := sorted({x for x in names if names.count(x) > 1}):
        sys.exit("in two --bin directories: " + " ".join(twice))
    left = sorted(r["package"] for r in rows if r["package"] in RECOMMENDED)
    if left:
        print("left out, %s owns them: %s" % (RECOMMENDED_NAME, " ".join(left)))
        rows = [r for r in rows if r["package"] not in RECOMMENDED]
    if a.only:
        only = names_in(a.only)
        absent = sorted(only - RECOMMENDED - {r["package"] for r in rows})
        if absent:
            sys.exit("named by --only and not built: " + " ".join(absent))
        rows = [r for r in rows if r["package"] in only]
    notices.check_allow(a, names)
    files = os.path.join(a.out, a.subdir)
    if os.path.isdir(files) and any(x.endswith(".conda") for x in os.listdir(files)):
        sys.exit("%s holds .conda files already; give an empty directory" % files)
    look(rows)
    found = find_notices(a, rows)
    version = {r["package"]: r["version"] for r in rows}
    rows, refused = leave_out(a, rows, found)
    if not rows:
        sys.exit("no package to pack")
    if a.only or not a.private_test:
        # a dependency's name: the spec up to a space or a bracket (`name[build_number=">=16"]`)
        name = lambda s: re.split(r"[ \[]", s, maxsplit=1)[0]
        have = {name_of(r["package"]) for r in rows} | {RECOMMENDED_NAME}
        gone = sorted({"%s needs %s" % (r["package"], name(s)) for r in rows for s in deps_of(r["d"], name_of) if name(s) not in have})
        if gone:
            sys.exit("not in the channel: " + "; ".join(gone))
    for sub in (a.subdir, "noarch"):
        os.makedirs(os.path.join(a.out, sub), exist_ok=True)

    jobs = [{"args": a, "row": r, "name_of": name_of, "notices": found.get(r["package"])}
            for r in sorted(rows, key=lambda r: r["package"])]
    with ThreadPoolExecutor(a.jobs) as ex:
        res = list(ex.map(one, jobs))

    def dump(path, obj):
        with open(path, "w", encoding="utf-8", newline="\n") as f:
            json.dump(obj, f, indent=1, sort_keys=True, ensure_ascii=False)
            f.write("\n")
    dump(os.path.join(a.out, a.subdir, "repodata.json"),
         {"info": {"subdir": a.subdir}, "packages": {}, "packages.conda": {x["fn"]: x["rec"] for x in res},
          "repodata_version": 1})
    dump(os.path.join(a.out, "noarch", "repodata.json"),
         {"info": {"subdir": "noarch"}, "packages": {}, "packages.conda": {}, "repodata_version": 1})
    # R's index beside the files (File: the bare name), and where options(repos)
    # looks, <channel>/r/SUBDIR/<line>/src/contrib (File: the way back to the
    # file, or its full URL)
    places = ["r/%s/%s/src/contrib" % (a.subdir, res[0]["line"])] if a.abi else []
    if not a.abi or a.private_test:
        places.append("r/%s/src/contrib" % a.subdir)
    back = lambda p: (a.base_url.rstrip("/") + "/" if a.base_url else "../" * (p.count("/") + 1)) + a.subdir + "/"
    for place, prefix in [(a.subdir, "")] + [(p, back(p)) for p in places]:
        rdir = os.path.join(a.out, *place.split("/"))
        os.makedirs(rdir, exist_ok=True)
        text = ("\n\n".join(x["r"].replace("File: @FILE@", "File: " + prefix + x["fn"]) for x in res) + "\n").encode()
        with open(os.path.join(rdir, "PACKAGES"), "wb") as f:
            f.write(text)
        with open(os.path.join(rdir, "PACKAGES.gz"), "wb") as f:
            with gzip.GzipFile(filename="", mode="wb", compresslevel=9, fileobj=f, mtime=0) as g:
                g.write(text)
    def tsv(name, head, rows):
        with open(os.path.join(a.out, "%s-%s.tsv" % (name, a.subdir)), "w", encoding="utf-8", newline="\n") as f:
            f.write("".join("\t".join(r) + "\n" for r in [head.split(), *rows]))
    tsv("channel", "package version name file bytes sha256 from_sha256",
        ([x["pkg"], x["version"], x["name"], x["fn"], str(x["rec"]["size"]), x["rec"]["sha256"], x["source"]] for x in res))
    if found:
        tsv("sources", "source sha256 of", ((*k, v) for k, v in sources_of(found[x["pkg"]] for x in res).items()))
    if refused:
        tsv("refused", "package version reason", ((p, version[p], "; ".join(why)) for p, why in sorted(refused.items())))
        print("left out, cannot be passed on or need one that cannot: " + " ".join(sorted(refused)))
    with open(os.path.join(a.out, "channel-info-%s.txt" % a.subdir), "w", encoding="utf-8", newline="\n") as f:
        f.write("subdir: %s\nzstd: %s, level %d, four workers\npython: %s\nbuild number: %s\nR dependency: %s\n"
                "R build line: %s\nnotices: %s\n"
                % (a.subdir, ".".join(map(str, zstd.zstd_version_info)), a.level, sys.version.split()[0],
                   ", ".join(map(str, sorted({r["n"] for r in rows}))), a.r_dep or "none", a.abi or "none",
                   "in each file" if found else "NONE (--private-test): not for publication"))
        if found:
            f.writelines("sources: %s\n" % x
                         for x in sorted({notices.inside(found[x["pkg"]].files["INSIDE.tsv"]).copies for x in res}))
        f.writelines("let through by hand: %s: %s\n" % (x["pkg"], found[x["pkg"]].allowed)
                     for x in res if found and found[x["pkg"]].allowed)
    print("%d packages, %d files, %d bytes" % (len(res), sum(x["files"] for x in res),
                                               sum(x["rec"]["size"] for x in res)))


if __name__ == "__main__":
    main()
