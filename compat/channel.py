#!/usr/bin/env python3
"""Binary R packages as a conda channel directory.

  python3 compat/channel.py --bin=DIR --out=DIR --subdir=linux-64
          [--only=FILE] [--build-number=N] [--abi=N] [--base-url=URL]
          [--r-dep=SPEC] [--bioc=FILE] [--level=19] [--jobs=4]

--bin is an output directory of compat/binary.R (binaries.tsv and the
.tar.gz files it names, .zip for Windows). Each package with state "ok"
becomes OUT/SUBDIR/rz-<source>-<package>-<version>-r<XY>_<N>.conda with
the payload lib/R/library/<Package>/ (Library/lib/R/library/<Package>/
on Windows). <source> is cran, or bioc for the names in --bioc=FILE;
<package> is in lower case; <version> has "." for "-"; <XY> is the R
series in the binary's Built field; <N> is --build-number (default 0).
With --abi=A the build string is r<XY>a<A>_<N>: A is a number, the build
line of the R that built the binaries, which r-zig's R checks before it
installs the file. OUT/SUBDIR must hold no .conda file at the start.

Also written:
  OUT/SUBDIR/repodata.json and OUT/noarch/repodata.json for conda
  clients;
  OUT/SUBDIR/PACKAGES and PACKAGES.gz for R (contriburl is the channel's
  URL and SUBDIR; File: names the .conda beside it, since R joins the
  two);
  OUT/r/SUBDIR/src/contrib/PACKAGES and PACKAGES.gz, the same index where
  `options(repos = "<channel>/r/SUBDIR")` looks for it (File: is the path
  back to the .conda, ../../../../SUBDIR/<file>, or with --base-url=URL
  the full URL/SUBDIR/<file>);
  OUT/channel-<subdir>.tsv (each file's sha256 and the binary it came from) and
  OUT/channel-info-<subdir>.txt (the zstd version and level, the Python version,
  the build number, --r-dep and --abi).
Every index row has the file's SHA256.

Dependencies are the package's Depends and Imports with their version
bounds, without base R's packages and without LinkingTo. --r-dep=SPEC
adds one conda spec to every package. R's 15 recommended packages are
left out: r-zig-recommended owns them, and a dependency on one names
that package, without a version bound. --only names a file of package
names: the others are left out; a name that is not built stops the run,
and so does a dependency that is left out.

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
import argparse, gzip, hashlib, io, json, os, re, sys, tarfile, zipfile
from calendar import timegm
from concurrent.futures import ThreadPoolExecutor
from time import strptime, gmtime
from compression import zstd

BASE = set("R base compiler datasets graphics grDevices grid methods parallel "
           "splines stats stats4 tcltk tools utils".split())
# R's 15 recommended packages: r-zig-recommended owns them (one owner of
# each library directory; feat-just-works F80 (5), wave18 W18-U2 a). They
# are left out of the channel, and a dependency on one names that package,
# without a version (its own number is r-zig's).
RECOMMENDED = set("KernSmooth MASS Matrix boot class cluster codetools foreign lattice "
                  "mgcv nlme nnet rpart spatial survival".split())
RECOMMENDED_NAME = "r-zig-recommended"
ARCH = {"linux-64": ("linux", "x86_64"), "linux-aarch64": ("linux", "aarch64"),
        "osx-64": ("osx", "x86_64"), "osx-arm64": ("osx", "arm64"),
        "win-64": ("win", "x86_64"), "win-arm64": ("win", "arm64")}
PREFIX = {"win": "Library/lib/R/library/"}


def dcf(text):
    d, k = {}, None
    for line in text.split("\n"):
        if line[:1] in (" ", "\t") and k:
            d[k] += " " + line.strip()
        elif ":" in line:
            k, v = line.split(":", 1)
            d[k] = v.strip()
    return d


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
    if path.endswith(".zip"):
        return read_zip(path, package)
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


def one(job):
    a, row = job["args"], job["row"]
    path = os.path.join(a.bin, row["file"])
    raw = open(path, "rb").read()
    if hashlib.sha256(raw).hexdigest() != row["sha256"]:
        sys.exit("%s is not the file binaries.tsv names (sha256)" % path)
    pkg = row["package"]
    files, empty = read_binary(path, pkg)
    d = dcf(files[pkg + "/DESCRIPTION"][3].decode("utf-8", "replace"))
    built = [x.strip() for x in d["Built"].split(";")]
    rmm = re.match(r"R (\d+)\.(\d+)\.", built[0])
    stamp = timegm(strptime(built[2], "%Y-%m-%d %H:%M:%S UTC"))
    name, ver = job["name_of"](pkg), conda_version(d["Version"])
    build = "r%s%s%s_%d" % (rmm.group(1), rmm.group(2), "a" + a.abi if a.abi else "", a.build_number)
    stem = "%s-%s-%s" % (name, ver, build)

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
    index = {"arch": arch, "build": build, "build_number": a.build_number, "depends": depends,
             "license": d.get("License", ""), "name": name, "platform": plat, "subdir": a.subdir,
             "timestamp": stamp * 1000, "version": ver}
    about = {"home": d.get("URL", "").split(",")[0].strip(), "license": d.get("License", ""),
             "summary": d.get("Title", "")}
    js = lambda o: (json.dumps(o, indent=2, sort_keys=True, ensure_ascii=False) + "\n").encode()
    info = [("info/about.json", 0o644, stamp, None, js(about)),
            ("info/files", 0o644, stamp, None,
             ("\n".join(p["_path"] for p in paths if p["path_type"] != "directory") + "\n").encode()),
            ("info/index.json", 0o644, stamp, None, js(index)),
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
            "source": row["sha256"], "files": len(files)}


def main():
    ap = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    ap.add_argument("--bin", required=True)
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
    a = ap.parse_args()
    if a.abi and not re.fullmatch(r"[0-9]+", a.abi):
        sys.exit("--abi is a number")
    bioc = set(open(a.bioc).read().split()) if a.bioc else set()
    name_of = lambda p: (RECOMMENDED_NAME if p in RECOMMENDED
                         else "rz-%s-%s" % ("bioc" if p in bioc else "cran", p.lower()))

    rows = []
    with open(os.path.join(a.bin, "binaries.tsv"), encoding="utf-8") as f:
        head = f.readline().rstrip("\n").split("\t")
        for line in f:
            row = dict(zip(head, line.rstrip("\n").split("\t")))
            if row["state"] == "ok":
                rows.append(row)
    left = sorted(r["package"] for r in rows if r["package"] in RECOMMENDED)
    if left:
        print("left out, %s owns them: %s" % (RECOMMENDED_NAME, " ".join(left)))
        rows = [r for r in rows if r["package"] not in RECOMMENDED]
    if a.only:
        only = set(open(a.only).read().split())
        absent = sorted(only - RECOMMENDED - {r["package"] for r in rows})
        if absent:
            sys.exit("named by --only and not built: " + " ".join(absent))
        rows = [r for r in rows if r["package"] in only]
    if not rows:
        sys.exit("no package to pack")
    for sub in (a.subdir, "noarch"):
        os.makedirs(os.path.join(a.out, sub), exist_ok=True)
    old = [x for x in os.listdir(os.path.join(a.out, a.subdir)) if x.endswith(".conda")]
    if old:
        sys.exit("%s holds .conda files already; give an empty directory" % os.path.join(a.out, a.subdir))

    jobs = [{"args": a, "row": r, "name_of": name_of} for r in sorted(rows, key=lambda r: r["package"])]
    with ThreadPoolExecutor(a.jobs) as ex:
        res = list(ex.map(one, jobs))

    if a.only:
        have = {x["name"] for x in res}
        # a dependency's name: the spec up to a space or a bracket (`name[build_number=">=16"]`)
        name = lambda s: re.split(r"[ \[]", s, maxsplit=1)[0]
        gone = sorted({name(s) for x in res for s in x["rec"]["depends"]} - have - {RECOMMENDED_NAME, name(a.r_dep) if a.r_dep else ""})
        if gone:
            sys.exit("dependencies that --only leaves out: " + " ".join(gone))

    def dump(path, obj):
        with open(path, "w", encoding="utf-8", newline="\n") as f:
            json.dump(obj, f, indent=1, sort_keys=True, ensure_ascii=False)
            f.write("\n")
    dump(os.path.join(a.out, a.subdir, "repodata.json"),
         {"info": {"subdir": a.subdir}, "packages": {}, "packages.conda": {x["fn"]: x["rec"] for x in res},
          "repodata_version": 1})
    dump(os.path.join(a.out, "noarch", "repodata.json"),
         {"info": {"subdir": "noarch"}, "packages": {}, "packages.conda": {}, "repodata_version": 1})
    # R's index twice: beside the files (File: the bare name), and where
    # options(repos) looks, <channel>/r/SUBDIR/src/contrib (File: the way back
    # to the file, or its full URL)
    back = (a.base_url.rstrip("/") + "/" if a.base_url else "../../../../") + a.subdir + "/"
    for rdir, prefix in ((os.path.join(a.out, a.subdir), ""),
                         (os.path.join(a.out, "r", a.subdir, "src", "contrib"), back)):
        os.makedirs(rdir, exist_ok=True)
        text = ("\n\n".join(x["r"].replace("File: @FILE@", "File: " + prefix + x["fn"]) for x in res) + "\n").encode()
        with open(os.path.join(rdir, "PACKAGES"), "wb") as f:
            f.write(text)
        with open(os.path.join(rdir, "PACKAGES.gz"), "wb") as f:
            with gzip.GzipFile(filename="", mode="wb", compresslevel=9, fileobj=f, mtime=0) as g:
                g.write(text)
    with open(os.path.join(a.out, "channel-%s.tsv" % a.subdir), "w", encoding="utf-8", newline="\n") as f:
        f.write("package\tversion\tname\tfile\tbytes\tsha256\tfrom_sha256\n")
        for x in res:
            f.write("\t".join([x["pkg"], x["version"], x["name"], x["fn"], str(x["rec"]["size"]),
                               x["rec"]["sha256"], x["source"]]) + "\n")
    with open(os.path.join(a.out, "channel-info-%s.txt" % a.subdir), "w", encoding="utf-8", newline="\n") as f:
        f.write("subdir: %s\nzstd: %s, level %d, four workers\npython: %s\nbuild number: %d\nR dependency: %s\nR build line: %s\n"
                % (a.subdir, ".".join(map(str, zstd.zstd_version_info)), a.level, sys.version.split()[0],
                   a.build_number, a.r_dep or "none", a.abi or "none"))
    print("%d packages, %d files, %d bytes" % (len(res), sum(x["files"] for x in res),
                                               sum(x["rec"]["size"] for x in res)))


if __name__ == "__main__":
    main()
