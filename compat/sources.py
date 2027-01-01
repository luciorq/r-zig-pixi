#!/usr/bin/env python3
"""The sources of everything in a packed channel, for others to download.

  python3 compat/sources.py --channel=DIR [--channel=DIR ...] --out=DIR
          --cache=DIR [--repository=DIR] [--tar-mb=1900] [--jobs=4]

Whoever passes on a binary has to offer its source too, for as long as the
binary can be had. CRAN moves a tarball when the next version comes, and a
project's server can go away: so the channel has copies of its own. --channel
is an output directory of compat/channel.py; give those of all platforms, in
one run or one after the other. Read are the INSIDE.tsv of its .conda files.

Kept are, each once:
  source    what a row names: the tarball of an R package, also of one whose
            headers were compiled in; the source of a library and of the
            compilers' runtime. And every other source in the recipe of a
            zig-* library
  recipe    info/recipe/ of each .conda that a row names, as a .tar.gz: the
            patches and the commands that built the library
  scripts   r-zig itself (compat/binary.R and the R it ran), at the commit that
            INSIDE.tsv names: git's archive, from --repository (default: the
            checkout that this file is in)
Each is checked by its sha256. What cannot be had is listed, the exit status
is 1, and no table is written.

OUT/files/<file>   the files as they are, for a web server
OUT/tars/<tar>     the same files in a few tar files of at most --tar-mb
                   (1 MB is 1,000,000 bytes), for a place that takes few files
                   or has a limit on their size. GitHub Releases: 1,000 files
                   of less than 2 GiB. tars/SHA256SUMS has their sha256
OUT/sources.tsv    one row a file:
  kind       source, recipe or scripts
  named      what an INSIDE.tsv calls it by: the sha256 of the source or of the
             .conda, or the commit
  file       its name in files/ and in the tar
  bytes, sha256  of that file
  tar        the tar file that has it
  source     where it is from
  of         one of the things that it is the source of

To publish: sources.tsv, and the files of files/ or of tars/, all directly
below the address that the notices name (--sources-url of notices.py and
channel.py), before the binaries.

OUT is kept. A later run adds what is new, in tar files of its own, and takes
nothing away: a binary that was published needs its source also when the
channel has a newer one. A file or tar that is gone from OUT is made again.
--cache is that of notices.py, whose files are not fetched again.

The same channels give the same files. Python 3.14 or newer, standard library
only; git for the scripts.
"""
import argparse, glob, gzip, hashlib, io, os, re, subprocess, sys, tarfile
from concurrent.futures import ThreadPoolExecutor
from urllib.parse import unquote

HERE = os.path.dirname(os.path.abspath(__file__))
if HERE not in sys.path:                          # python3 -I leaves it out
    sys.path.insert(0, HERE)
import notices as N

HEAD = "kind named file bytes sha256 tar source of".split()
KINDS = ("source", "recipe", "scripts")
FORGE = "https://conda.anaconda.org/conda-forge/noarch"        # Rust's standard library is from there


def read(path):
    with open(path, "rb") as f:
        return f.read()


def write(path, data):
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with open(path + ".part", "wb") as f:
        f.write(data)
    os.replace(path + ".part", path)


def pack(files):
    """{name: bytes} as a .tar.gz, the same bytes each time."""
    out = io.BytesIO()
    with gzip.GzipFile("", "wb", 9, out, 0) as g, tarfile.open(fileobj=g, mode="w", format=tarfile.PAX_FORMAT) as t:
        for name, data in sorted(files.items()):
            i = tarfile.TarInfo(name)
            i.size = len(data)
            t.addfile(i, io.BytesIO(data))
    return out.getvalue()


def archive(repository, commit):
    """r-zig at a commit, as git packs it: all of it, and not the directory below which git is called."""
    try:
        top = subprocess.run(["git", "-C", repository, "rev-parse", "--show-toplevel"], capture_output=True, text=True).stdout.strip()
        r = subprocess.run(["git", "-C", top or repository, "archive", "--format=tar", "--prefix=r-zig-pixi-%s/" % commit[:12], commit],
                           capture_output=True)
    except OSError as e:
        raise N.Unread("git cannot be run: %s" % e)
    if r.returncode:
        raise N.Unread("%s has not the commit %s (--repository): %s" % (repository, commit, r.stderr.decode("utf-8", "replace").strip()))
    return gzip.compress(r.stdout, 9, mtime=0)


class Wanted(dict):
    """{what an INSIDE.tsv calls it by: (kind, addresses, things it is the source of)}"""
    def need(self, kind, name, urls, of):
        _, known, things = self.setdefault(name, (kind, [], set()))
        known += [u for u in urls if u not in known]
        things.add(of)


def wanted(channels):
    """What the notices of these channels name; the sha256 of the .conda files of libraries; how many packages."""
    out, libraries, packages = Wanted(), set(), 0
    for d in channels:
        files = sorted(glob.glob(os.path.join(glob.escape(d), "*", "*.conda")))
        if not files:
            sys.exit("%s holds no <subdir>/*.conda" % d)
        for path in files:
            i, packages = N.inside_of(read(path)), packages + 1
            if not i or not i.rows or not i.commit:
                sys.exit("%s has no notices, or they name no commit: packed with --private-test?" % path)
            out.need("scripts", i.commit, [N.PROJECT], "r-zig")
            for r in i.rows:
                if r["source_sha256"]:
                    out.need("source", r["source_sha256"], [r["source"]], r["name"])
                elif r["source"] != N.PROJECT:
                    sys.exit("%s: no sha256 for the source of %s" % (path, r["name"]))
                if r["file"].endswith(".conda"):
                    at = FORGE if r["file"].startswith("rust-std-") else i.recipes
                    out.need("recipe", r["file_sha256"], ["%s/%s" % (at, r["file"])], r["file"])
                    if r["kind"] == "static library":
                        libraries.add(r["file_sha256"])
    return out, libraries, packages


class Store:
    """OUT, with its table. rows: {named: row}."""
    def __init__(self, out, cache, repository):
        self.out, self.cache, self.repository = out, N.Cache(cache), repository
        table = os.path.join(out, "sources.tsv")
        self.rows = {r["named"]: r for r in N.table(table)} if os.path.exists(table) else {}
        self.taken = {r["file"].lower() for r in self.rows.values()}

    def path(self, row):
        return os.path.join(self.out, "files", row["file"])

    def file_name(self, kind, name, urls):
        """Its name in files/. The second of two with one name gets its sha256 before it."""
        if kind == "scripts":
            f = "r-zig-pixi-%s.tar.gz" % name[:12]
        elif kind == "recipe":
            f = "-".join(urls[0].split("/")[-2:]).removesuffix(".conda") + "-recipe.tar.gz"
        else:                                # a web server and GitHub keep such a name as it is
            f = re.sub(r"(?a)[^\w.+-]", "_", unquote(N.source_name(min(urls), name)))
        if f.lower() in self.taken:
            f = "%s-%s" % (name[:16], f)
        self.taken.add(f.lower())
        return f

    def fetch(self, kind, name, urls):
        """The bytes to keep."""
        if kind == "scripts":
            return archive(self.repository, name)
        if kind == "recipe":
            sub, file = urls[0].split("/")[-2:]
            files = N.conda_files(self.cache.get(sub, file, name, urls), "info", lambda p: p.startswith("info/recipe/"))
            if not files:
                raise N.Unread("%s has no recipe inside" % file)
            return pack({file.removesuffix(".conda") + k.removeprefix("info/recipe"): v for k, v in files.items()})
        # the cache's name is made from the first address that the recipe had
        names = [N.source_name(u, name) for u in urls]
        cached = next((x for x in names if os.path.exists(os.path.join(self.cache.root, "src", x))), names[0])
        return self.cache.get("src", cached, name, list(dict.fromkeys(urls + [N.also_at(u) for u in urls])))

    def take(self, want, jobs):
        """Each thing in files/, and its row in rows; why not for those that cannot be had."""
        want = sorted((n, *x) for n, x in want.items())
        files = {n: self.file_name(k, n, urls) for n, k, urls, _ in want if n not in self.rows}

        def one(item):
            name, kind, urls, things = item
            row, of = self.rows.get(name), min(things, key=lambda x: (len(x), x))
            try:
                if row and os.path.exists(self.path(row)) and N.sha256(read(self.path(row))) == row["sha256"]:
                    return None
                data = self.fetch(kind, name, urls)
                if row and N.sha256(data) != row["sha256"]:
                    return "%s comes out with other bytes than sources.tsv says" % row["file"]
                row = row or dict(kind=kind, named=name, file=files[name], bytes=str(len(data)), sha256=N.sha256(data), tar="",
                                  source=min(urls), of=of)
                write(self.path(row), data)
                self.rows[name] = row
            except (N.Unread, OSError) as e:
                return "%s (%s): %s" % (of, name[:16], e)
        with ThreadPoolExecutor(jobs) as ex:
            return [x for x in ex.map(one, want) if x]


def of_recipes(store, want, libraries):
    """Adds the sources in the recipes of libraries: INSIDE.tsv names those that are in the binary, and the build can need more. Not
    those in a compiler's recipe, which are programs beside its source, nor Rust's built standard library (rust-std-*): its source
    has a row of its own."""
    for name in sorted(libraries & set(store.rows)):
        row = store.rows[name]
        recipe = {"info/recipe/" + k: v for k, v in N.tar_files(read(store.path(row)), lambda p: True).items()}
        for urls, sha in N.recipe_sources(recipe):
            if not urls:
                sys.exit("%s names a source without an address" % row["file"])
            if not N.name_of(urls[0]).startswith("rust-std-"):
                want.need("source", sha, urls, N.name_of(row["source"]).rsplit("-", 2)[0])


def into_tars(rows, limit):
    """Gives each new row a tar file: those that there are stay as they are."""
    size = lambda r: 2048 + -(-int(r["bytes"]) // 512) * 512      # with the heads, of a long name too
    n, room = max([int(re.sub(r"\D", "", r["tar"])) for r in rows if r["tar"]], default=0), 0
    for r in sorted((r for r in rows if not r["tar"]), key=lambda r: (KINDS.index(r["kind"]), r["file"])):
        if size(r) + 10240 > limit:
            sys.exit("%s is larger than a tar file may be (--tar-mb)" % r["file"])
        if size(r) > room:
            n, room = n + 1, limit - 10240
        r["tar"], room = "sources-%03d.tar" % n, room - size(r)


def write_tars(out, rows):
    """tars/, as the table says, where a tar is not there; and SHA256SUMS."""
    os.makedirs(os.path.join(out, "tars"), exist_ok=True)
    sums, total = [], 0
    for tar in sorted({r["tar"] for r in rows}):
        path = os.path.join(out, "tars", tar)
        if not os.path.exists(path):
            with tarfile.open(path + ".part", "w", format=tarfile.PAX_FORMAT) as t:
                for r in sorted((r for r in rows if r["tar"] == tar), key=lambda r: r["file"]):
                    i = tarfile.TarInfo(r["file"])
                    i.size = int(r["bytes"])
                    with open(os.path.join(out, "files", r["file"]), "rb") as f:
                        t.addfile(i, f)
            os.replace(path + ".part", path)
        with open(path, "rb") as f:
            sums.append("%s  %s\n" % (hashlib.file_digest(f, "sha256").hexdigest(), tar))
        total += os.path.getsize(path)
    write(os.path.join(out, "tars", "SHA256SUMS"), "".join(sums).encode())
    return len(sums), total


def main(argv=None):
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--channel", action="append", required=True)
    ap.add_argument("--out", required=True)
    ap.add_argument("--cache", required=True)
    ap.add_argument("--repository", default=HERE)
    ap.add_argument("--tar-mb", type=int, default=1900)
    ap.add_argument("--jobs", type=int, default=4)
    a = ap.parse_args(argv)
    want, libraries, packages = wanted(a.channel)
    store = Store(a.out, a.cache, a.repository)
    # also what was kept before and nothing names now: its file has to be there
    for name, r in store.rows.items():
        want.need(r["kind"], name, [r["source"]], r["of"])
    bad = store.take({k: v for k, v in want.items() if v[0] == "recipe"}, a.jobs)
    of_recipes(store, want, libraries)
    bad += store.take({k: v for k, v in want.items() if v[0] != "recipe"}, a.jobs)
    if bad:
        for x in bad:
            print("NOT THERE " + x)
        print("%d of %d cannot be had; no table was written" % (len(bad), len(want)))
        return 1
    rows = sorted(store.rows.values(), key=lambda r: (KINDS.index(r["kind"]), r["file"].lower(), r["file"]))
    new = sum(not r["tar"] for r in rows)
    into_tars(rows, a.tar_mb * 1000000)
    # the table first: a run that is broken off leaves no tar file that the table does not know
    write(os.path.join(a.out, "sources.tsv"), "".join("\t".join(r) + "\n" for r in [HEAD, *([x[k] for k in HEAD] for x in rows)]).encode())
    tars, total = write_tars(a.out, rows)
    mb = lambda rs: sum(int(r["bytes"]) for r in rs) / 1e6
    for k in KINDS:
        rs = [r for r in rows if r["kind"] == k]
        print("%-8s %5d files %9.1f MB" % (k, len(rs), mb(rs)))
    print("%-8s %5d files %9.1f MB, %d new, for %d packages; in %d tar files of %.1f MB in all"
          % ("all", len(rows), mb(rows), new, packages, tars, total / 1e6))
    print("the largest: " + ", ".join("%s %.0f MB" % (r["file"], int(r["bytes"]) / 1e6) for r in sorted(rows, key=lambda r: -int(r["bytes"]))[:5]))
    return 0


if __name__ == "__main__":
    sys.exit(main())
