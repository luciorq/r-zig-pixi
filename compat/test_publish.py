#!/usr/bin/env python3
"""Tests of publish.py on a channel that channel.py makes of a few small
made-up packages (test_notices.py's), and a web server on 127.0.0.1.

  python3 compat/test_publish.py            the tests
  python3 compat/test_publish.py --mutate   takes out each refusal of publish.py, and
                                     each part named in PARTS, one at a time,
                                     and says whether a test fails

Python 3.14 or newer, standard library only. Nothing leaves this machine.
"""
import bz2, contextlib, gzip, hashlib, http.server, importlib.util, io, json, lzma, os, re, shutil, struct, subprocess, sys, tarfile
import tempfile, threading, time, unittest, zipfile, zlib
from concurrent.futures import ThreadPoolExecutor
from compression import zstd

HERE = os.path.dirname(os.path.abspath(__file__))
TOOL = os.environ.get("PUBLISH", os.path.join(HERE, "publish.py"))
sys.path.insert(0, HERE)
import notices
import test_notices as made
spec = importlib.util.spec_from_file_location("publish", TOOL)
publish = sys.modules["publish"] = importlib.util.module_from_spec(spec)
spec.loader.exec_module(publish)
publish.time.sleep = lambda s: None                    # the pause between tries

L, W = "linux-64", "win-64"
LIB = "lib/R/library/"
PLACE = "https://s.example/v1"                         # where the sources are to be
BASE = ""                                              # the channel that each test gets a copy of


def setUpModule():
    """The channel, five packages for linux and three for Windows, and the
    sources.tsv with its files (made up: what sources.py does is tested in
    test_sources.py)."""
    global BASE
    BASE = tempfile.mkdtemp()
    unittest.addModuleCleanup(shutil.rmtree, BASE)
    table = ["kind\tnamed\tfile\tbytes\tsha256\ttar\tsource\tof"]
    for s in (L, W):
        w = made.World(s)
        w.package("praise", "MIT" if s == L else "GPL-3", compiled=b"x", link="-lbar")
        w.package("pkgconfig", "GPL-3")
        w.package("rematch", "MIT")
        if s == L:
            w.package("rprojroot", "MIT")
            w.package("here", "MIT", more="Imports: rprojroot (>= 1.0)\n", also={"README.md": b"in /home/kirill/x"})
        w.tsv()
        subprocess.run([sys.executable, "-B", "-I", os.path.join(HERE, "channel.py"), "--bin=" + w.at("bin"), "--out=" + BASE + "/chan",
                        "--subdir=" + s, "--abi=1", "--level=1", "--cache=" + w.at("cache"), "--manifest=" + w.at("manifest.tsv"),
                        "--sources-url=" + PLACE, "--commit=" + "c" * 40], check=True, stdout=subprocess.DEVNULL)
        w.dir.cleanup()
    need = set()
    for d, _, files in os.walk(BASE + "/chan"):
        for f in files:
            if f.endswith(".conda"):
                need |= notices.named(notices.inside_of(read(os.path.join(d, f))))
    for x in sorted(need):
        put(BASE + "/src/" + x + ".tar.gz", b"the source " + x.encode())
        table.append("source\t%s\t%s.tar.gz\t%d\t-\tsources-001.tar\t-\t-" % (x, x, 11 + len(x)))
    put(BASE + "/src/sources.tsv", ("\n".join(table) + "\n").encode())


def put(path, data):
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with open(path, "wb") as f:
        f.write(data)


def read(path):
    with open(path, "rb") as f:
        return f.read()


def unpack(path):
    """{archive name: {member: bytes}} of a .conda."""
    out = {}
    with zipfile.ZipFile(path) as z:
        for n in z.namelist():
            if n.endswith(".zst"):
                with tarfile.open(fileobj=io.BytesIO(zstd.decompress(z.read(n)))) as t:
                    out[n[:4]] = {m.name: t.extractfile(m).read() for m in t if m.isreg()}
    return out


def pack(path, parts):
    stem = os.path.basename(path)[:-6]
    with zipfile.ZipFile(path, "w") as z:
        z.writestr("metadata.json", '{"conda_pkg_format_version": 2}')
        for k, members in parts.items():
            b = io.BytesIO()
            with tarfile.open(fileobj=b, mode="w") as t:
                for n, data in members.items():
                    i = tarfile.TarInfo(n)
                    i.size = len(data)
                    t.addfile(i, io.BytesIO(data))
            z.writestr("%s-%s.tar.zst" % ("info" if k == "info" else "pkg", stem), zstd.compress(b.getvalue()))


class Channel:
    """A copy of the channel whose indices can be written again after a change."""

    def __init__(self, d):
        self.d = d
        shutil.copytree(BASE + "/chan", d)

    def path(self, *p):
        return os.path.join(self.d, *p)

    def file(self, pkg, s=L):
        return next(n for n in sorted(os.listdir(self.path(s))) if n.startswith("rz-cran-%s-" % pkg))

    def edit(self, rel, old, new):
        p = self.path(rel)
        b = read(p)
        assert old.encode() in b, (rel, old)
        put(p, b.replace(old.encode(), new.encode(), 1))

    def indices(self, s, recs, rows):
        """Writes every index of one platform. recs: {file: record}; rows: {file: R's row}."""
        d = {"info": {"subdir": s}, "packages": {}, "packages.conda": recs, "repodata_version": 1}
        put(self.path(s, "repodata.json"), json.dumps(d).encode())
        shutil.rmtree(self.path("r", s), ignore_errors=True)
        line = publish.line_of(recs.values()) or "r46a1"
        for where, pre in ((s, ""), ("r/%s/%s/src/contrib" % (s, line), "../../../../../%s/" % s)):
            text = ("\n\n".join(re.sub("(?m)^File: .*", "File: " + pre + fn, r) for fn, r in rows.items()) + "\n").encode()
            put(self.path(where, "PACKAGES"), text)
            put(self.path(where, "PACKAGES.gz"), gzip.compress(text))
        put(self.path("channel-%s.tsv" % s),
            ("file\tsha256\n" + "".join("%s\t%s\n" % (fn, r["sha256"]) for fn, r in recs.items())).encode())

    def state(self, s=L):
        recs = json.loads(read(self.path(s, "repodata.json")))["packages.conda"]
        rows = {r["File"]: t for t, r in publish.stanzas(read(self.path(s, "PACKAGES")).decode())}
        return recs, rows

    def inside(self, pkg, old, new, where=("pkg-", "info"), licence=None):
        """Changes the notices of a file, and the licence of its records."""
        def edit(parts):
            for k in where:
                for n in [n for n in parts[k] if n.endswith("/INSIDE.tsv")]:
                    assert old.encode() in parts[k][n], old
                    parts[k][n] = parts[k][n].replace(old.encode(), new.encode(), 1)
            if licence:
                i = json.loads(parts["info"]["info/index.json"])
                parts["info"]["info/index.json"] = json.dumps(dict(i, license=licence)).encode()
        fn = self.change(pkg, edit)
        if licence:
            recs, rows = self.state()
            recs[fn]["license"] = licence
            self.indices(L, recs, rows)
        return fn

    def drop(self, pkg, s=L):
        recs, rows = self.state(s)
        fn = self.file(pkg, s)
        os.remove(self.path(s, fn))
        del recs[fn], rows[fn]
        self.indices(s, recs, rows)

    def change(self, pkg, edit, s=L, build=None):
        """Changes a file through edit({member: bytes} of its two archives) and
        makes every index right again."""
        recs, rows = self.state(s)
        fn = self.file(pkg, s)
        rec, row = recs.pop(fn), rows.pop(fn)
        parts = unpack(self.path(s, fn))
        os.remove(self.path(s, fn))
        if build:
            idx = json.loads(parts["info"]["info/index.json"])
            idx["build"] = rec["build"] = build
            parts["info"]["info/index.json"] = json.dumps(idx).encode()
            fn = "%s-%s-%s.conda" % (rec["name"], rec["version"], build)
        edit(parts)
        pack(self.path(s, fn), parts)
        b = read(self.path(s, fn))
        rec["sha256"], rec["size"] = hashlib.sha256(b).hexdigest(), len(b)
        recs[fn], rows[fn] = rec, re.sub("(?m)^SHA256: .*", "SHA256: " + rec["sha256"], row)
        rows[fn] = re.sub("(?m)^File: .*", "File: " + fn, rows[fn])
        self.indices(s, recs, rows)
        return fn


class Server:
    """Serves a directory; answers can be replaced (wrong) by path. A .conda is
    answered with a redirect, as prefix.dev does."""

    def __init__(self, root):
        me = self
        self.root, self.wrong, self.asked, self.cut = root, {}, [], {}     # cut: {path: how many answers}

        class H(http.server.BaseHTTPRequestHandler):
            def do_GET(self):
                me.asked.append((self.command, self.path, self.headers["User-Agent"]))
                path, _, query = self.path.partition("?")
                code, data = me.wrong.get(path, (None, b""))
                if code is None:
                    p = os.path.join(me.root, path.lstrip("/"))
                    code, data = (200, read(p)) if os.path.isfile(p) else (404, b"")
                if code == 200 and path.endswith(".conda") and query != "verify=1":
                    self.send_response(303)
                    self.send_header("location", path + "?verify=1")
                    data = b""
                else:
                    self.send_response(code)
                n = me.cut.get(path, 0)
                me.cut[path] = n - 1
                self.send_header("content-length", str(len(data) + (9 if n > 0 else 0)))
                self.end_headers()
                self.wfile.write(data)

            def __getattr__(self, name):
                if name.startswith("do_"):             # any other method: noted, then refused
                    me.asked.append((name[3:], self.path, ""))
                raise AttributeError(name)

            def log_message(self, *a):
                pass

        self.s = http.server.ThreadingHTTPServer(("127.0.0.1", 0), H)
        self.url = "http://127.0.0.1:%d" % self.s.server_port
        threading.Thread(target=self.s.serve_forever, args=(0.02,), daemon=True).start()

    def close(self):
        self.s.shutdown()
        self.s.server_close()


class Case(unittest.TestCase):
    def setUp(self):
        self.tmp = os.path.realpath(tempfile.mkdtemp())
        self.addCleanup(shutil.rmtree, self.tmp)
        self.c = Channel(self.t("chan"))

    def t(self, *p):
        return os.path.join(self.tmp, *p)

    def run_tool(self, *args):
        b = io.StringIO()
        with contextlib.redirect_stdout(b):
            rc = publish.main([str(a) for a in args])
        out = b.getvalue()
        codes = re.findall(r"(?m)^REFUSED ([a-z0-9-]+):", out)
        self.assertEqual(rc, 1 if codes else 0, out)
        return codes, out

    def refused(self, want, codes_out):
        codes, out = codes_out
        self.assertEqual(sorted(set(codes)), sorted(want), out)
        return out

    def check(self, *args):
        return self.run_tool("check", "--dir=" + self.c.d, "--jobs=1", "--sources=" + BASE + "/src/sources.tsv", *args)

    def words(self, *words):
        put(self.t("words"), ("# private\n" + "\n".join(words) + "\n").encode())
        return "--private=" + self.t("words")


class Check(Case):
    def test_good(self):
        out = self.refused([], self.check())
        self.assertRegex(out, r"all +8 files .* build line r46a1")
        self.assertIn("here/README.md holds a home directory of 'kirill'", out)       # the author's own, to be read

    def test_good_in_processes(self):
        r = subprocess.run([sys.executable, "-B", TOOL, "check", "--dir=" + self.c.d, "--jobs=2", "--sources=" + BASE + "/src/sources.tsv"], capture_output=True, text=True)
        self.assertEqual(r.returncode, 0, r.stdout + r.stderr)

    def test_missing(self):
        os.remove(self.c.path(L, self.c.file("praise")))
        self.refused(["missing"], self.check())

    def test_unnamed(self):
        shutil.copy(self.c.path(L, self.c.file("praise")), self.c.path(L, "rz-cran-other-1-r46a1_0.conda"))
        self.refused(["unnamed"], self.check())

    def test_sha256(self):
        p = self.c.path(L, self.c.file("praise"))
        b = bytearray(read(p))
        b[b.index(b"PK\1\2") + 14] ^= 1                # a zip entry's date: the file can still be read
        put(p, bytes(b))
        self.refused(["sha256"], self.check())

    def test_size(self):
        recs, rows = self.c.state()
        recs[self.c.file("praise")]["size"] += 1
        self.c.indices(L, recs, rows)
        self.refused(["size"], self.check())

    def test_max_file(self):
        self.refused(["max-file"], self.check("--max-file=1kB"))

    def test_quota(self):
        out = self.refused(["quota"], self.check("--quota=1kB"))
        self.assertIn("of 0.0 MB", out)

    def test_unreadable(self):
        recs, rows = self.c.state()
        fn = self.c.file("praise")
        put(self.c.path(L, fn), b"not a package")
        recs[fn]["sha256"], recs[fn]["size"] = hashlib.sha256(b"not a package").hexdigest(), 13
        rows[fn] = re.sub("SHA256: .*", "SHA256: " + recs[fn]["sha256"], rows[fn])
        self.c.indices(L, recs, rows)
        self.refused(["unreadable"], self.check())

    def test_inside(self):
        recs, rows = self.c.state()
        recs[self.c.file("here")]["depends"].append("r-zig-recommended")
        self.c.indices(L, recs, rows)
        self.assertIn("the index's: depends", self.refused(["inside"], self.check()))

    def test_name(self):
        recs, rows = self.c.state()
        fn = self.c.file("praise")
        recs[fn]["version"] = "9"
        self.c.indices(L, recs, rows)
        codes, out = self.check()
        self.assertEqual(sorted(codes), ["name", "unnamed"], out)

    def test_build_line_of_one_file(self):
        self.c.change("praise", lambda p: None, build="r46a2_0")
        self.refused(["build-line"], self.check())

    def test_no_build_line(self):
        for s, n in ((L, ("praise", "pkgconfig", "rematch", "here", "rprojroot")), (W, ("praise", "pkgconfig", "rematch"))):
            for pkg in n:
                self.c.change(pkg, lambda p: None, s, build="r46_0")
        self.refused(["build-line"], self.check())

    def test_line_given(self):
        self.refused(["build-line"], self.check("--line=r46a2"))

    def test_built_by_another_r(self):
        def old(p):
            k = LIB + "praise/DESCRIPTION"
            p["pkg-"][k] = re.sub(rb"Built: R 4\.\d", b"Built: R 4.5", p["pkg-"][k])
        self.c.change("praise", old)
        self.refused(["build-line"], self.check())

    def test_two_contents_between_indices(self):
        self.c.edit("channel-%s.tsv" % L, self.c.state()[0][self.c.file("praise")]["sha256"], "0" * 64)
        self.refused(["two-contents"], self.check())

    def test_two_contents_twice_in_repodata(self):
        fn = self.c.file("praise")
        row = json.dumps(self.c.state()[0][fn])
        self.c.edit(L + "/repodata.json", '"packages.conda": {', '"packages.conda": {"%s": %s,' % (fn, row))
        self.refused(["two-contents"], self.check())

    def test_two_contents_twice_in_packages(self):
        p = self.c.path("r", L, "r46a1/src/contrib/PACKAGES")
        row = next(t for t, r in publish.stanzas(read(p).decode()) if r["Package"] == "praise")
        text = read(p) + b"\n" + re.sub("SHA256: .*", "SHA256: " + "0" * 64, row).encode() + b"\n"
        put(p, text)
        put(p + ".gz", gzip.compress(text))
        self.refused(["two-contents"], self.check())

    def test_two_contents_earlier(self):
        before = Channel(self.t("before"))
        self.refused([], self.check("--earlier=" + before.d))
        self.c.change("praise", lambda p: p["pkg-"].update({LIB + "praise/more": b"1"}))
        self.refused(["two-contents"], self.check("--earlier=" + before.d))

    def test_earlier_says_what_was_compared(self):
        before = Channel(self.t("before"))
        out = self.refused([], self.check("--earlier=" + before.d))
        self.assertRegex(out, "linux-64 +compared with the earlier copy: 5 names of its 5")
        shutil.rmtree(before.path(L))
        out = self.refused([], self.check("--earlier=" + before.d))
        self.assertRegex(out, "linux-64 +compared with the earlier copy: nothing")
        self.assertRegex(out, "win-64 +compared with the earlier copy: 3 names of its 3")

    def test_earlier_absent(self):
        os.makedirs(self.t("empty"))
        for d in ("nope", "empty"):
            self.assertIn("nothing was compared", self.refused(["earlier"], self.check("--earlier=" + self.t(d))))

    def test_earlier_cannot_be_read(self):
        before = Channel(self.t("before"))
        put(before.path(L, "repodata.json"), b"<html>")
        self.refused(["earlier"], self.check("--earlier=" + before.d))

    def test_platform_without_index(self):
        os.remove(self.c.path(W, "repodata.json"))
        self.assertIn("win-64: an index is missing", self.refused(["index"], self.check()))
        # any one trace of a platform is enough
        rest = ["r/" + W, "channel-%s.tsv" % W, "channel-info-%s.txt" % W, W]
        for keep in rest:
            c = self.c = Channel(self.t("only-" + keep.replace("/", "-")))
            for p in map(c.path, set(rest) - {keep}):
                shutil.rmtree(p) if os.path.isdir(p) else os.remove(p)
            codes, out = self.check()
            self.assertEqual(codes, ["index"], out)
            self.assertIn("win-64: an index is missing", out)
            p = c.path(keep)
            shutil.rmtree(p) if os.path.isdir(p) else os.remove(p)
            self.refused([], self.check())

    def test_empty_platform(self):
        self.c.indices(W, {}, {})
        for n in os.listdir(self.c.path(W)):
            if n.endswith(".conda"):
                os.remove(self.c.path(W, n))
        self.assertIn("no index names a file", self.refused(["index"], self.check()))

    def test_subdirs_are_named_when_left_out(self):
        self.assertIn("leaves out: " + W, self.refused([], self.check("--subdirs=" + L)))

    def test_file_outside_the_platforms(self):
        for p in ("noarch/a-1-0.conda", "a-1-0.conda", "other/a-1-0.conda", L + "/more/a-1-0.conda", "other/a-1-0.tar.bz2",
                  "linux-riscv64/repodata.json"):
            put(self.c.path(p), b"junk")
            self.assertIn(p + " is in no platform's directory", self.refused(["not-checked"], self.check()))
            os.remove(self.c.path(p))

    def test_noarch_names_files(self):
        put(self.c.path("noarch/repodata.json"), b'{"packages.conda": {"a-1-0.conda": {"name": "a", "sha256": "0", "size": 1}}}')
        self.refused(["noarch"], self.check())

    def test_link(self):
        os.makedirs(self.t("behind"))
        os.symlink(self.t("behind"), self.c.path("more"))
        self.assertIn("more is a link", self.refused(["link"], self.check()))

    def test_dangling_link(self):
        os.symlink(self.t("nothing"), self.c.path("note.txt"))
        self.assertIn("note.txt", self.refused(["unreadable"], self.check()))
        os.remove(self.c.path("note.txt"))
        p = self.c.path(L, self.c.file("praise"))
        os.remove(p)
        os.symlink(self.t("nothing"), p)
        self.assertIn("praise", self.refused(["unreadable"], self.check()))

    def test_record_without_a_size(self):
        recs, rows = self.c.state()
        recs[self.c.file("praise")]["size"] = None
        self.c.indices(L, recs, rows)
        self.assertIn("no right size", self.refused(["index"], self.check()))

    def test_no_tsv_is_said(self):
        os.remove(self.c.path("channel-%s.tsv" % L))
        self.assertIn("read no-tsv:", self.refused([], self.check()))

    def test_index_rows(self):
        recs, rows = self.c.state()
        text = ("\n\n".join(r for f, r in rows.items() if "praise" not in f) + "\n").encode()
        put(self.c.path(L, "PACKAGES"), text)
        put(self.c.path(L, "PACKAGES.gz"), gzip.compress(text))
        self.assertIn("not named by %s/PACKAGES" % L, self.refused(["index-rows"], self.check()))

    def test_packages_gz(self):
        put(self.c.path("r", L, "r46a1/src/contrib/PACKAGES.gz"), gzip.compress(b"Package: old\n"))
        self.refused(["packages-gz"], self.check())

    def test_file_field(self):
        p = "r/%s/r46a1/src/contrib/PACKAGES" % L
        self.c.edit(p, "File: ../../../../../%s/" % L, "File: ../../../../../%s/" % W)
        put(self.c.path(p + ".gz"), gzip.compress(read(self.c.path(p))))
        self.refused(["file-field"], self.check())

    def test_index_path(self):
        shutil.copytree(self.c.path("r", L, "r46a1/src"), self.c.path("r", L, "src"))
        self.assertIn("r/linux-64/src: R's index belongs in r/linux-64/r46a1/src/contrib only", self.refused(["index-path"], self.check()))
        shutil.rmtree(self.c.path("r", L, "r46a1"))
        self.refused(["index", "index-path"], self.check())

    def test_index(self):
        os.remove(self.c.path(W, "PACKAGES.gz"))
        self.refused(["index"], self.check())

    def test_depends(self):
        self.c.drop("rprojroot")
        self.assertIn("rz-cran-rprojroot", self.refused(["depends"], self.check()))

    def test_licence_absent(self):
        k = LIB + "praise/DESCRIPTION"
        self.c.change("praise", lambda p: p["pkg-"].update({k: re.sub(rb"License: .*\n", b"", p["pkg-"][k])}))
        self.refused(["licence"], self.check())

    def test_licence_list(self):
        k = LIB + "praise/DESCRIPTION"

        def own(p):
            p["pkg-"][k] = re.sub(rb"License: .*", b"License: file LICENSE", p["pkg-"][k])
            p["pkg-"][LIB + "praise/LICENSE"] = b"For reading only."
            p["pkg-"][LIB + "praise/library/inner/DESCRIPTION"] = b"Package: inner\nLicense: MIT + file LICENSE\n"
        self.c.change("praise", own)
        out = self.refused([], self.check("--licences=" + self.t("lic")))
        self.assertIn("read licence: praise: file LICENSE: terms only in the package's own file (linux-64)", out)
        self.assertIn("the copy of inner in it): MIT + file LICENSE: the file LICENSE is not in the package", out)
        self.assertIn(b"For reading only.", read(self.t("lic", "praise.txt")))

    def test_licence_fields(self):
        for good in ("GPL-2 | GPL-3", "GPL (>= 2)", "MIT + file LICENSE", "file LICENSE | LGPL-3", "Apache License (== 2.0)",
                     "BSD_3_clause + file LICENCE", "Artistic-2.0", "MPL-2.0 | file LICENSE", "CC0", "AGPL-3", "BSL-1.0"):
            self.assertIsNone(publish.licence_doubt(good), good)
        for bad in ("file LICENSE", "MIT", "GPL-3 + file LICENSE", "CC BY-NC 4.0", "BSL", "ACM", "Free for academic use", "GPL-ish"):
            self.assertTrue(publish.licence_doubt(bad), bad)


class Notices(Case):
    def test_none(self):
        def edit(parts):
            for k in parts:
                parts[k] = {n: b for n, b in parts[k].items() if "licenses/" not in n and "rzig-notices/" not in n}
        self.c.change("praise", edit)
        self.assertIn("has no notices", self.refused(["notices"], self.check()))

    def test_not_the_same_twice(self):
        self.c.inside("praise", "# A row names", "# A Row names", where=("pkg-",))
        self.assertIn("has other notices in the package", self.refused(["notices"], self.check()))

    def test_a_text_is_absent(self):
        def edit(parts):
            for k in parts:
                parts[k] = {n: b for n, b in parts[k].items() if not n.endswith("LICENSES/zig-bar/COPYING")}
        self.c.change("praise", edit)
        self.assertIn("lacks texts that its notices name: LICENSES/zig-bar/COPYING", self.refused(["notices"], self.check()))

    def test_of_another_package(self):
        self.c.inside("praise", "package\tpraise\t1.0", "package\tpraise\t0.9")
        self.assertIn("has the notices of praise 0.9", self.refused(["notices"], self.check()))

    def test_of_another_platform(self):
        fn = self.c.inside("praise", "(%s), and under" % L, "(%s), and under" % W)
        self.assertIn("%s/%s has the notices of praise 1.0 for win-64" % (L, fn), self.refused(["notices"], self.check()))

    def test_combination(self):
        whole = "licence of the whole: MIT AND Apache-2.0"
        self.c.inside("praise", "praise\t1.0\tMIT", "praise\t1.0\tGPL-2.0-only")
        out = self.refused(["combination"], self.check())
        self.assertIn("praise (GPL-2.0-only) and zig-bar (Apache-2.0) cannot go into one binary", out)
        both = "GPL-2.0-only AND Apache-2.0"
        self.c.inside("praise", whole, "licence of the whole: %s\n# let through by hand: The reason given: allowed" % both, licence=both)
        self.assertRegex(self.refused([], self.check()), r"read let-through: linux-64/rz-cran-praise-.*: The reason given: allowed")

    def test_a_licence_nobody_has_read(self):
        self.c.inside("praise", "praise\t1.0\tMIT", "praise\t1.0\tMy-Own")
        self.assertIn("'My-Own' is not in the table", self.refused(["combination"], self.check()))

    def test_refused(self):
        self.c.inside("praise", "# A row names", "# REFUSED: nobody has read it\n# A row names")
        self.assertIn("must not be passed on: nobody has read it", self.refused(["combination"], self.check()))

    def test_the_whole(self):
        self.c.inside("praise", "whole: MIT AND Apache-2.0", "whole: MIT")
        self.assertIn("is MIT AND Apache-2.0 by its rows, MIT by the head", self.refused(["whole"], self.check()))
        self.c.inside("praise", "whole: MIT", "whole: MIT AND Apache-2.0", licence="MIT")
        self.assertIn("head of its notices, MIT in the index", self.refused(["whole"], self.check()))

    def test_where_the_sources_are(self):
        for line in ("# Copies of the sources: " + PLACE, "# r-zig's build scripts: commit " + "c" * 40):
            self.c = Channel(self.t(str(len(line))))
            self.c.inside("praise", line, "#")
            self.assertIn("does not say where its sources are", self.refused(["sources"], self.check()))

    def test_a_source_without_sha256(self):
        self.c.inside("praise", "\t" + made.SOURCE_SHA, "\t")
        self.assertIn("has no sha256 for the source of zig-bar", self.refused(["sources"], self.check()))

    def test_sources_tsv(self):
        table = read(BASE + "/src/sources.tsv").decode()
        rows = table.splitlines(True)
        for gone, what in ((made.SOURCE_SHA, "zig-bar (%s)" % made.SOURCE_SHA[:16]), ("c" * 40, "the build scripts (cccccccccccccccc)")):
            put(self.t("s.tsv"), "".join(x for x in rows if gone not in x).encode())
            self.assertIn(what, self.refused(["sources"], self.check("--sources=" + self.t("s.tsv"))))
        for wrong in (b"", b"<html>", rows[0].encode(), table.replace("sources-001.tar", "", 1).encode()):
            put(self.t("s.tsv"), wrong)
            self.assertEqual(self.check("--sources=" + self.t("s.tsv"))[0], ["sources"])        # said once, not for each file
        self.assertEqual(self.check("--sources=")[0], ["sources"])
        put(self.t("s.tsv"), (table + "x\tx\tx\t1\tx\tx\t/home/bob/x\tx\n").encode())
        self.assertIn("sources.tsv holds a home directory", self.refused(["private"], self.check("--sources=" + self.t("s.tsv"))))


class Private(Case):
    """Each place a private word can be in. The word is made up."""
    WORD = b"/home/someone-private/build/lib"

    def found(self, member, data, where):
        fn = self.c.change("praise", lambda p: p["pkg-"].update({LIB + "praise/" + member: data}))
        out = self.refused(["private"], self.check(self.words("someone-private")))
        self.assertIn("%s: %spraise/%s holds word 1 of --private" % (fn, LIB, where), out)
        self.assertNotIn("someone-private", out)       # never printed
        return out

    def test_binary(self):
        out = self.found("libs/praise.so", b"\x7fELF\0" + self.WORD + b"\0", "libs/praise.so")
        self.assertIn(": /home/<word 1 of --private>/build/lib", out)

    def test_other_case(self):
        self.found("x", b"C:\\Users\\Someone-Private\\x", "x")

    def test_utf16(self):
        self.found("x.pdb", self.WORD.decode().encode("utf-16-le"), "x.pdb")

    def test_gzip(self):
        self.found("x.rds", gzip.compress(b"RDX3" + self.WORD), "x.rds (unpacked)")

    def test_other_packings(self):
        for pack in (bz2.compress, lzma.compress, zstd.compress):
            # after this text no packer leaves the word as it is
            self.found("x.rda", pack(b"RDX3" + b"some one pri vate " * 20 + self.WORD), "x.rda (unpacked)")
            self.c = Channel(self.t("again-" + pack.__module__.replace("/", "")))

    def test_zip_in_it(self):
        b = io.BytesIO()
        with zipfile.ZipFile(b, "w", zipfile.ZIP_DEFLATED) as z:
            z.writestr("a/b.xml", self.WORD)
        self.found("x.xlsx", b.getvalue(), "x.xlsx/a/b.xml")

    def test_lazy_load(self):
        one = lambda b: len(b).to_bytes(4) + zlib.compress(b)
        big = os.urandom(200000)                       # longer than one piece
        self.found("R/p.rdb", one(b"a") + one(big) + one(self.WORD) + one(b"b"), "R/p.rdb (values)")

    def test_member_name(self):
        # in a name of each finding that prints one: a private word, a place, a part that is not unpacked
        self.c.change("praise", lambda p: p["pkg-"].update({
            LIB + "praise/Someone-Private.txt": b"", LIB + "praise/someone-private/x": b"/home/bob/x",
            LIB + "praise/someone-private.gz": b"\x1f\x8b broken"}))
        put(self.c.path("someone-private.txt"), b"")
        out = self.refused(["private"], self.check(self.words("someone-private")))
        self.assertNotIn("someone-private", out.lower())
        self.assertIn("praise/<word 1 of --private>/x holds a home directory of 'bob'", out)
        self.assertIn("the name <word 1 of --private>.txt holds", out)
        self.assertIn("read not-unpacked:", out)

    def test_words_in_words(self):
        self.c.change("praise", lambda p: p["pkg-"].update({LIB + "praise/x": b"by some.one@mail.example, Some One, some.one@mail.example"}))
        for words in (("some.one", "some.one@mail.example", "some one"), ("some one", "mail.example", "some.one")):
            out = self.refused(["private"], self.check(self.words(*words)))
            self.assertNotRegex(out.lower(), "some.one|mail.example")

    def test_word_cut_at_the_end(self):
        for n in range(140, 176):
            text = publish.around(b"someone-private/".ljust(n, b"x") + b"someone-private" + b"y" * 99, [("w", b"someone-private")])
            self.assertNotRegex(text, "xs|some")

    def test_private_file(self):
        with self.assertRaisesRegex(SystemExit, "cannot be read"):
            self.check("--private=" + self.t("nope"))
        with self.assertRaisesRegex(SystemExit, "names no word"):
            self.check(self.words())
        self.assertIn("note: no --private", self.check()[1])

    def test_home_directories(self):
        for text, who in ((b"gcc -I/home/bob/inc", "bob"), (b"-L/Users/al/lib", "al"), (b"-IC:\\Users\\eve\\x", "eve"),
                          (b"D:\\\\Users\\\\eve", "eve"), (b"E:\\home\\eve\\x", "eve"), (b"file:///home/bob/x", "bob"),
                          (b"https://example.org/?d=/home/bob", "bob"), (b"https://example.org,/home/bob", "bob"),
                          (b"sftp://box/home/bob/x", "bob")):
            put(self.c.path("README.md"), text)
            self.assertIn("README.md holds a home directory of '%s'" % who, self.refused(["private"], self.check()))
        for text in (b"https://example.org/home/x", b"see http://a.example:8080/~b/c%20d/home/x", b"https://api.example.org/users/x"):
            put(self.c.path("README.md"), text)
            self.refused([], self.check())

    def test_home_directories_in_serialized_text(self):
        # the byte before the text is its length, here every printable one
        lens = range(33, 127)
        one = lambda n: n.to_bytes(4) + (b"/home/u%d/" % n).ljust(n, b"x")
        self.c.change("praise", lambda p: p["pkg-"].update({LIB + "praise/R/praise.rdb": b"".join(
            len(z).to_bytes(4) + z for z in (len(one(n)).to_bytes(4) + zlib.compress(one(n)) for n in lens)) and b"".join(
            (len(one(n))).to_bytes(4) + zlib.compress(one(n)) for n in lens)}))
        out = self.refused([], self.check())
        for n in lens:
            self.assertIn("(values) holds a home directory of 'u%d'" % n, out)

    def test_many_places_are_one_line(self):
        self.c.change("praise", lambda p: p["pkg-"].update({LIB + "praise/%d" % i: b"/home/bob/x" for i in range(3)}))
        self.assertIn("praise/0 holds a home directory of 'bob' (and 2 more places) (linux-64)", self.refused([], self.check()))

    def test_mail_in_a_package_is_not_listed(self):
        self.c.change("praise", lambda p: p["pkg-"].update({LIB + "praise/x": b"someone@example.org"}))
        self.assertNotIn("praise/x", self.refused([], self.check()))               # as the text at the top says
        self.refused(["private"], self.check(self.words("someone@example.org")))

    def test_allow(self):
        self.c.change("praise", lambda p: p["pkg-"].update({LIB + "praise/x": b"https://example.org/someone-private"}))
        self.refused([], self.check(self.words("someone-private"), "--allow=example.org/someone-private"))

    def test_places_are_listed(self):
        self.c.change("praise", lambda p: p["pkg-"].update({
            LIB + "praise/x": b"http://10.1.2.3/ https://example.org/home/page a 10.1.2.3.4 b 110.1.2.3"}))
        out = self.refused([], self.check())
        self.assertIn("praise/x holds a private address (10...)", out)
        self.assertNotIn("'page'", out)

    def test_lazy_load_bzip2_and_xz(self):
        xz = [{"id": lzma.FILTER_LZMA2, "preset": 6}]
        for kind, pack in ((b"2", bz2.compress), (b"Z", lambda b: lzma.compress(b, lzma.FORMAT_RAW, filters=xz)), (b"0", bytes)):
            b = len(self.WORD).to_bytes(4) + kind + pack(self.WORD)
            if kind == b"0":
                b = b[:4] + b"0" + self.WORD
            self.assertIn(self.WORD, b"".join(publish.lazy_load(b)))

    def test_networks(self):
        for a in ("10.1.2.3", "192.168.1.2", "172.16.0.1", "172.31.0.1", "100.64.0.1", "100.101.1.1", "100.127.1.1", "127.0.0.1"):
            put(self.c.path("README.md"), b"at %s:80" % a.encode())
            self.assertIn("README.md holds", self.refused(["private"], self.check()))
        for a in ("172.15.0.1", "172.32.0.1", "100.63.0.1", "100.128.0.1", "8.8.8.8", "1.10.1.2.3"):
            put(self.c.path("README.md"), b"at %s:80" % a.encode())
            self.refused([], self.check())

    def test_damaged_part_is_listed(self):
        self.c.change("praise", lambda p: p["pkg-"].update({LIB + "praise/x.gz": b"\x1f\x8b broken"}))
        self.assertIn("read not-unpacked:", self.refused([], self.check()))

    def test_the_holder_of_our_own_licence(self):
        for pkg in ("praise", "here"):
            self.c.change(pkg, lambda p: [d.update({(k + n): b"MIT License\n\nCopyright (c) 2026 A. Maintainer\n" for n in ["LICENSES/r-zig/LICENSE"]})
                                          for d, k in ((p["info"], "info/licenses/"), (p["pkg-"], LIB + pkg + "/rzig-notices/"))])
        self.assertIn("read names-us: 2 files have r-zig's own licence, with the line: Copyright (c) 2026 A. Maintainer\n", self.refused([], self.check()))

    def test_in_our_own_archives_of_sources(self):
        """r-zig at the commit, and the recipes, are published too. What they hold is for a person to read."""
        put(self.t("s/sources.tsv"), read(BASE + "/src/sources.tsv") + b"scripts\tx\tr-zig.tar.gz\t1\t-\tt\t-\t-\nrecipe\ty\tgone.tar.gz\t1\t-\tt\t-\t-\n")
        put(self.t("s/files/r-zig.tar.gz"), made.tar({"r-zig-1/pixi.toml": b"by SECRETWORD", "r-zig-1/a/b": b"secretword", "r-zig-1/c": b"x"}, "w:gz"))
        out = self.refused([], self.run_tool("check", "--dir=" + self.c.d, "--jobs=1", "--sources=" + self.t("s/sources.tsv"), self.words("secretword")))
        self.assertIn("read in-sources: r-zig.tar.gz: a/b holds word 1 of --private (and 1 files more)\n", out)
        self.assertIn("note: 1 of the 2 archives of scripts and recipes are not in", out)

    def test_in_an_index_or_text(self):
        for text in ("at http://192.168.7.7/", "http://box.some-net.ts.net", "me@example.org", "/Users/somebody/x", "localhost"):
            put(self.c.path("README.md"), text.encode())
            self.assertIn("README.md holds", self.refused(["private"], self.check()))

    def test_own_words(self):
        names = [n for n, _ in publish.own_words("")]
        self.assertIn("this user's home directory", names)


class RunPaths(Case):
    def elf(self, path):
        """The part of a shared object that names its run path: a section of strings, and the dynamic one."""
        names = b"\0" + path + b"\0"
        dynamic = struct.pack("<QQQQ", 29, 1, 0, 0)
        at = 64 + len(names) + len(dynamic)
        head = lambda kind, offset, size, link: struct.pack("<IIQQQQIIQQ", 0, kind, 0, 0, offset, size, link, 0, 0, 0)
        return b"\x7fELF\2\1\1".ljust(40, b"\0") + struct.pack("<Q", at) + b"\0" * 10 + struct.pack("<HHH", 64, 2, 0) + names + dynamic \
            + head(3, 64, len(names), 0) + head(6, 64 + len(names), len(dynamic), 0)

    def macho(self, path):
        other = struct.pack("<II", 2, 16) + b"\0" * 8
        return b"\xcf\xfa\xed\xfe".ljust(16, b"\0") + struct.pack("<I", 2) + b"\0" * 12 + other \
            + struct.pack("<III", 0x8000001C, 12 + len(path) + 1, 12) + path + b"\0"

    def test_run_paths(self):
        for data, bad in ((self.elf(b"$ORIGIN/../lib"), ""), (self.elf(b"$ORIGIN:/tmp/rz-bin/src/a"), "/tmp/rz-bin/src/a"),
                          (self.elf(b"$ORIGIN:"), "the working directory"), (self.macho(b"@loader_path/../lib"), ""), (self.macho(b"/usr/lib/swift"), ""),
                          (self.macho(b"/tmp/rz-bin/lib/RcppParallel/lib"), "/tmp/rz-bin/lib/RcppParallel/lib"), (b"\x7fELF\2 cut", "")):
            def edit(parts):
                parts["pkg-"]["lib/R/library/praise/libs/praise.so"] = data
            self.c.change("praise", edit)
            out = self.refused(["run-path"] if bad else [], self.check())
            self.assertIn("praise/libs/praise.so: " + bad if bad else "", out)


class Web(Case):
    def setUp(self):
        super().setUp()
        self.s = Server(self.t("www"))
        self.addCleanup(self.s.close)
        os.makedirs(self.t("www"))
        shutil.copytree(BASE + "/src", self.t("www/src"))
        real = publish.get                             # the address in the notices is this server's src/
        publish.get = lambda url, **more: real(url.replace(PLACE, self.s.url + "/src"), **more)
        self.addCleanup(setattr, publish, "get", real)
        self.urls = ["--files-url=" + self.s.url + "/files", "--site-url=" + self.s.url + "/site"]

    def plan(self, *args, upload=True):
        cp = ["--upload=cp -t " + self.t("www/files/{subdir}")] if upload else []
        return self.run_tool("plan", "--dir=" + self.c.d, self.urls[0], "--out=" + self.t("plan"), *cp, *args)

    def site(self, *args, out="www/site"):
        return self.run_tool("site", "--dir=" + self.c.d, *self.urls, "--out=" + self.t(out), *args)

    def verify(self, *args):
        return self.run_tool("verify", *self.urls, "--subdirs=%s,%s" % (L, W), *args)

    def upload(self):
        """Does what the printed commands say, and the server's part: its index."""
        out = self.refused([], self.plan())
        for s in (L, W):
            os.makedirs(self.t("www/files", s), exist_ok=True)
        cmds = [x for x in out.split("\n") if x.startswith(("cd ", "xargs "))]
        subprocess.run(["sh", "-ec", "\n".join(cmds)], check=True)
        for s in (L, W):
            recs = self.c.state(s)[0]
            have = {fn: r for fn, r in recs.items() if os.path.exists(self.t("www/files", s, fn))}
            self.live(s, have)
        self.live("noarch", {})
        return cmds

    def live(self, s, recs, **more):
        put(self.t("www/files", s, "repodata.json"),
            json.dumps({"info": {"subdir": s}, "packages": {}, "packages.conda": recs, **more}).encode())

    def rows(self, s=L):
        return json.loads(read(self.t("www/files", s, "repodata.json")))["packages.conda"]

    def up(self):
        self.upload()
        self.refused([], self.site())

    # ---- the whole way

    def test_release(self):
        self.refused([], self.check())
        self.assertEqual(len(self.upload()), 3)        # cd, and a line for each platform
        self.assertIn("nothing to upload", self.refused([], self.plan()))
        self.refused([], self.site())
        out = self.refused([], self.verify("--all", "--site=" + self.t("www/site")))
        self.assertIn("downloaded 5, right 5", out)
        self.assertEqual({m for m, _, _ in self.s.asked}, {"GET"})
        self.assertFalse([a for _, _, a in self.s.asked if "urllib" in a])

    def test_second_release_adds_only_what_is_new(self):
        self.upload()
        recs, rows = self.c.state()
        new = self.c.change("praise", lambda p: None, build="r46a1_1")
        self.assertRegex(self.refused([], self.plan()), r"linux-64 +to add +1 .* there already 4, only in the live channel 1")
        self.assertEqual(read(self.t("plan", "upload-%s.txt" % L)).decode(), "%s/%s\n" % (L, new))
        self.assertFalse(os.path.exists(self.t("plan", "upload-%s.txt" % W)))      # an old list is taken away

    # ---- plan

    def test_command_for_prefix_dev(self):
        out = self.refused([], self.run_tool("plan", "--dir=" + self.c.d, "--files-url=https://prefix.dev/some-channel/",
                                             "--conda-url=" + self.s.url, "--out=" + self.t("plan")))
        self.assertIn("xargs -n 40 pixi upload prefix --channel some-channel < %s" % self.t("plan", "upload-linux-64.txt"), out)
        self.assertNotIn("--force", out)
        self.assertNotIn("--skip-existing", out)

    def test_taken(self):
        self.upload()
        recs = self.rows()
        recs[self.c.file("praise")]["sha256"] = "0" * 64
        self.live(L, recs)
        self.refused(["taken"], self.plan())
        self.assertNotIn("xargs", self.plan()[1])

    def test_taken_in_the_newer_records(self):
        fn = self.c.file("praise")
        self.live(L, {}, v3={"conda": {fn[:-6]: {"name": "rz-cran-praise", "sha256": "0" * 64, "size": 1}}})
        self.refused(["taken"], self.plan())

    def test_unknown_home(self):
        self.refused(["upload"], self.plan(upload=False))

    def test_plan_reads_the_files(self):
        put(self.c.path(L, self.c.file("praise")), b"another")
        self.refused(["sha256"], self.plan())
        os.remove(self.c.path(L, self.c.file("praise")))
        self.refused(["sha256"], self.plan())

    def test_sources_first(self):
        fn, src = self.c.file("praise"), self.t("www/src/sources.tsv")
        table = read(src)
        put(src, b"".join(x for x in table.splitlines(True) if made.SOURCE_SHA.encode() not in x))
        out = self.refused(["sources"], self.plan())
        self.assertIn("%s/%s: not yet at %s: zig-bar" % (L, fn, PLACE), out)
        self.assertNotIn("xargs", out)
        os.remove(src)
        self.assertIn("The sources go there first", self.refused(["sources"], self.plan()))
        put(src, table)
        self.upload()
        os.remove(src)
        self.refused([], self.plan())                  # nothing is added
        self.c.inside("praise", "# Copies of the sources: ", "# ")
        self.live(L, {})
        put(src, table)
        self.assertIn("does not say where its sources are", self.refused(["sources"], self.plan()))

    def test_plan_quota(self):
        self.live("noarch", {"x-1-0.conda": {"name": "x", "sha256": "0", "size": 10**9}})
        self.refused([], self.plan("--quota=3GB"))
        self.refused(["quota"], self.plan("--quota=1GB"))

    def test_live_cannot_be_read(self):
        p = "/files/%s/repodata.json" % L
        for wrong in ((403, b""), (500, b""), (200, b"<html>"), (200, b"{}"), (200, b"[]"),
                      (200, b'{"info": {"repodata_revisions": {"v4": {}}}, "packages.conda": {}}'),
                      (200, b'{"packages.conda": {"a-1-0.conda": {}}}'),
                      (200, b'{"packages.conda": {"a-1-0.conda": {"name": "a", "sha256": "0", "size": null}}}')):
            self.s.wrong[p] = wrong
            self.refused(["live"], self.plan())

    # ---- site

    def test_site(self):
        self.refused([], self.site(out="a"))
        self.refused([], self.site(out="b"))
        for s in (L, W):
            p = "r/%s/r46a1/src/contrib/PACKAGES" % s
            want = read(self.c.path(p)).replace(b"../../../../../", self.s.url.encode() + b"/files/")
            self.assertEqual(read(self.t("a", p)), want)                           # channel.py's --base-url form
            self.assertEqual(gzip.decompress(read(self.t("a", p + ".gz"))), want)
            self.assertEqual(read(self.t("a", p + ".gz")), read(self.t("b", p + ".gz")))
        page = read(self.t("a/index.html")).decode()
        self.assertEqual(read(self.t("a/index.html")), read(self.t("b/index.html")))
        self.assertIn('repos = c(rzig = "%s/site/r/linux-64/r46a1"' % self.s.url, page)
        self.assertIn("<code>%s/site/r/win-64/r46a1</code>" % self.s.url, page)
        self.assertIn('<a href="%s/sources.tsv">' % PLACE, page)
        self.assertIn("build line <code>r46a1</code>", page)                       # what .rzig_conda_line() prints
        self.assertNotRegex(page, r"@[A-Z]+@")
        self.assertEqual(read(self.t("a/.nojekyll")), b"")

    def test_site_out(self):
        put(self.t("www/site/mine.txt"), b"1")
        self.refused(["out"], self.site())
        self.assertEqual(os.listdir(self.t("www/site")), ["mine.txt"])

    def test_site_two_lines(self):
        self.c.change("praise", lambda p: None, build="r46a2_0")
        self.refused(["build-line"], self.site())
        self.assertFalse(os.path.exists(self.t("www/site")))

    def test_site_without_sources(self):
        self.c.edit("channel-info-%s.txt" % W, "sources: ", "no: ")
        self.assertIn("channel-info-win-64.txt does not say", self.refused(["sources"], self.site()))
        os.remove(self.c.path("channel-info-%s.txt" % W))
        self.refused(["sources"], self.site())

    def test_site_private(self):
        self.refused(["private"], self.site(self.words("rprojroot")))
        self.assertFalse(os.path.exists(self.t("www/site")))

    def test_url(self):
        for u in ("http://example.org/c", "https://10.0.0.5/c", "https://box.some-net.ts.net/c", "https://me:pw@example.org/c",
                  "https://example.org/c?token=1", "https://example.org/c d"):
            codes, out = self.run_tool("site", "--dir=" + self.c.d, "--files-url=" + u, "--site-url=https://example.org", "--out=" + self.t("s"))
            self.refused(["url"], (codes, out))

    # ---- verify

    def test_verify_absent(self):
        self.up()
        os.remove(self.t("www/site/index.html"))
        self.refused(["get"], self.verify())

    def test_verify_empty_index(self):
        self.up()
        p = self.t("www/site/r/%s/r46a1/src/contrib/PACKAGES" % L)
        put(p, b"\n")
        put(p + ".gz", gzip.compress(b"\n"))
        self.refused(["empty"], self.verify("--all"))

    def test_verify_cut_index(self):
        self.up()
        p = self.t("www/site/r/%s/r46a1/src/contrib/PACKAGES" % L)
        text = next(t for t, _ in publish.stanzas(read(p).decode())).encode() + b"\n"
        put(p, text)
        put(p + ".gz", gzip.compress(text))
        codes, out = self.verify("--all")
        self.assertEqual(codes, ["not-in-r"] * 4, out)

    def test_verify_older_build(self):
        self.up()
        recs = self.rows()
        fn = self.c.file("praise")
        recs[fn.replace("r46a1_0", "r46a1_7")] = recs[fn]
        self.live(L, recs)
        out = self.refused([], self.verify())
        self.assertIn("read only-in-conda: %s/%s: R's index has %s" % (L, fn.replace("r46a1_0", "r46a1_7"), fn), out)

    def test_verify_answer_cut_off(self):
        self.up()
        p = "/site/r/%s/r46a1/src/contrib/PACKAGES" % L
        self.s.cut[p] = 2
        self.refused([], self.verify())                # the third try is whole
        self.s.cut[p] = 3
        self.assertIn("no whole answer", self.refused(["get"], self.verify()))

    def test_verify_noarch(self):
        self.up()
        os.remove(self.t("www/files/noarch/repodata.json"))
        self.refused(["noarch"], self.verify())

    def test_verify_other_site(self):
        self.up()
        shutil.copytree(self.t("www/site"), self.t("mine"))
        put(self.t("mine/index.html"), b"newer")
        self.refused(["other-site"], self.verify("--site=" + self.t("mine")))
        put(self.t("mine/index.html"), read(self.t("www/site/index.html")))
        shutil.rmtree(self.t("mine/r", W))
        self.assertIn("cannot be compared", self.refused(["other-site"], self.verify("--site=" + self.t("mine"))))

    def test_verify_gz(self):
        self.up()
        for b in (gzip.compress(b"old"), b"not gzip"):
            put(self.t("www/site/r/%s/r46a1/src/contrib/PACKAGES.gz" % L), b)
            self.refused(["packages-gz"], self.verify())

    def test_verify_private(self):
        self.up()
        self.refused(["private"], self.verify(self.words("rprojroot")))

    def test_verify_rds(self):
        self.up()
        self.s.wrong["/site/r/%s/r46a1/src/contrib/PACKAGES.rds" % L] = (200, b"<html>")
        self.refused(["rds"], self.verify())

    def index(self, old, new):
        p = self.t("www/site/r/%s/r46a1/src/contrib/PACKAGES" % L)
        text = read(p).replace(old.encode(), new.encode(), 1)
        self.assertNotEqual(text, read(p))
        put(p, text)
        put(p + ".gz", gzip.compress(text))

    def test_verify_file_field(self):
        self.up()
        self.index("/files/%s/" % L, "/files/%s/" % W)
        self.refused(["file-field"], self.verify())

    def test_verify_not_in_conda(self):
        self.up()
        recs = self.rows()
        del recs[self.c.file("praise")]
        self.live(L, recs)
        self.refused(["not-in-conda"], self.verify())

    def test_verify_two_contents(self):
        self.up()
        recs = self.rows()
        recs[self.c.file("praise")]["sha256"] = "0" * 64
        self.live(L, recs)
        self.refused(["two-contents"], self.verify())

    def test_verify_file_gone(self):
        self.up()
        os.remove(self.t("www/files", L, self.c.file("praise")))
        self.refused(["get"], self.verify("--all"))

    def test_verify_file_changed(self):
        self.up()
        put(self.t("www/files", L, self.c.file("praise")), b"another")
        self.refused(["sha256"], self.verify("--all"))


    def test_verify_line(self):
        self.up()
        self.refused(["get"], self.verify("--line=r46a2"))
        recs = self.rows()
        self.live(L, {k.replace("r46a1", "r46"): dict(r, build="r46_0") for k, r in recs.items()})
        self.assertIn("linux-64: conda's index has no file with a build line", self.refused(["empty"], self.verify()))

    def test_verify_sources(self):
        self.up()
        src, seven = self.t("www/src"), made.SOURCE_SHA + ".tar.gz"
        table = read(src + "/sources.tsv")
        os.remove(os.path.join(src, seven))
        self.assertIn("neither %s (75 bytes) nor sources-001.tar is at %s" % (seven, PLACE), self.refused(["sources"], self.verify("--all")))
        put(src + "/sources-001.tar", b"short")
        self.refused(["sources"], self.verify("--all"))
        put(src + "/sources-001.tar", b"x" * 76)
        self.refused([], self.verify("--all"))         # the tar that has it is enough
        put(os.path.join(src, seven), b"another")
        self.refused([], self.verify("--all"))
        put(src + "/sources.tsv", b"".join(x for x in table.splitlines(True) if made.SOURCE_SHA.encode() not in x))
        self.assertIn("not at %s: zig-bar" % PLACE, self.refused(["sources"], self.verify("--all")))
        os.remove(src + "/sources.tsv")
        self.refused(["sources"], self.verify("--all"))

    def test_verify_a_file_that_names_no_sources(self):
        self.upload()
        self.c.inside("praise", "# Copies of the sources: ", "# ")
        shutil.copytree(self.c.path(L), self.t("www/files", L), dirs_exist_ok=True)
        self.refused([], self.site())
        self.assertIn("does not say where its sources are", self.refused(["sources"], self.verify("--all")))


# Parts of the patterns and conditions: (the text, what is put for it).
PARTS = [
    ('b"/home/", b"/users/"', 'b"/users/"'), ('b"/users/", b"', 'b"'), (', b"\\\\users\\\\"', ''), (', b"\\\\home\\\\"', ''),
    ('INURL.search(low[max(0, i - 300):i])', 're.search(rb"[a-z0-9_]$", low[:i])'),        # the fault of the first version
    ('INURL.search(low[max(0, i - 300):i])', 'False'),
    ("0\\.\\d{1,3}|", ""), ("|92\\.168", ""), ("|72\\.(?:1[6-9]|2\\d|3[01])", ""), ("|00\\.(?:6[4-9]|[7-9]\\d|1[01]\\d|12[0-7])", ""),
    ('if b".ts.net" in low:', "if False:"), ("    if strict:\n", "    if False:\n"),
    ("\\b127\\.0\\.0\\.1\\b|", ""), ("\\blocalhost\\b|", ""), ('flat = low.replace(b"\\0", b"")', "flat = low"),
    ('if head[:2] == b"\\x1f\\x8b":', "if False:"), ('elif head[:3] == b"BZh":', "elif False:"),
    ('elif head == b"\\xfd7zXZ\\0":', "elif False:"), ('elif head[:4] == b"\\x28\\xb5\\x2f\\xfd":', "elif False:"),
    ('elif head[:4] == b"PK\\3\\4":', "elif False:"), ('if name.endswith(".rdb"):', "if False:"),
    ("        text = mask(text, self.words)\n        self.refused", "        self.refused"),
    ("        text = mask(text, self.words)\n        self.read", "        self.read"),
    ("key=lambda x: -len(x[1])", "key=lambda x: len(x[1])"), ("text = text[:-most]", "pass"),
    ("if has(s) or ", "if "), (' or has("r", s)', ""), (' or has("channel-%s.tsv" % s)', ""), ('\n                         or has("channel-info-%s.txt" % s)', ""),
    (', ".tar.bz2")', ",)"), (' or n == "repodata.json" and at != "noarch"', ""),
    (", http.client.HTTPException)", ",)"), ("if not recs:", "if False:"), ('"size": int, ', ""),
]


def mutate():
    """One copy of publish.py for each refusal and each of PARTS, without it."""
    src = read(os.path.join(HERE, "publish.py")).decode()
    jobs = []
    for m in re.finditer(r"F\.refuse\(", src):
        at = m.start()
        jobs.append((at, re.match(r'F\.refuse\("([a-z0-9-]+)"', src[at:])[1], src[:at] + "(lambda *_: None)(" + src[at + 9:]))
    n = len(jobs)
    for old, new in PARTS:
        assert src.count(old) == 1, (src.count(old), old)
        jobs.append((src.index(old), "part " + repr(old), src.replace(old, new)))
    tmp = tempfile.mkdtemp()

    def one(i):
        at, what, text = jobs[i]
        compile(text, "publish.py", "exec")            # a copy that does not run would fail every test
        d = os.path.join(tmp, str(i))
        put(os.path.join(d, "publish.py"), text.encode())
        for n in ("notices.py", "licences.py"):
            shutil.copy(os.path.join(HERE, n), d)
        r = subprocess.run([sys.executable, "-B", os.path.abspath(__file__)], capture_output=True, text=True,
                           env=dict(os.environ, PUBLISH=os.path.join(d, "publish.py")))
        failed = re.findall(r"(?m)^(?:FAIL|ERROR): (\w+)", r.stderr)
        return src.count("\n", 0, at) + 1, what, sorted(set(failed))
    with ThreadPoolExecutor(4) as ex:
        rows = list(ex.map(one, range(len(jobs))))
    shutil.rmtree(tmp)
    for line, code, failed in rows:
        print("line %d %-13s %s" % (line, code, ("caught by " + ", ".join(failed)) if failed else "NO TEST FAILS"))
    bad = sum(not f for _, _, f in rows)
    print("%d refusals and %d parts, %d without a test" % (n, len(rows) - n, bad))
    return 1 if bad else 0


if __name__ == "__main__":
    if sys.argv[1:] == ["--mutate"]:
        sys.exit(mutate())
    unittest.main()
