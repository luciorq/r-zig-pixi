#!/usr/bin/env python3
"""Tests of sources.py, on channels that channel.py makes of small made-up
packages (test_notices.py's). No network; git is used when there is a checkout.

  python3 compat/test_sources.py

Python 3.14 or newer, standard library only."""
import contextlib, gzip, io, os, re, shutil, subprocess, sys, tarfile, tempfile, unittest

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import notices as N
import sources
import test_notices as made
from test_notices import sha, write

COMMIT = "c" * 40


class Sources(unittest.TestCase):
    def setUp(self):
        t = tempfile.TemporaryDirectory()
        self.addCleanup(t.cleanup)
        self.at = lambda *p: os.path.join(t.name, *p)
        self.asked = []

        def no_network(request, **_):
            self.asked.append(request.full_url)
            raise OSError("there is no network here")
        git = lambda repository, commit: b"r-zig at " + commit.encode()
        for of, name, new in ((N.urllib.request, "urlopen", no_network), (sources, "archive", git)):
            self.addCleanup(setattr, of, name, getattr(of, name))
            setattr(of, name, new)
        self.w = made.World()
        self.addCleanup(self.w.dir.cleanup)
        self.lib, self.extra = made.tar({"lib-1/a.c": b"int a;" * 99}, "w"), b"more of it"
        for name, b in (("lib-1.tar.gz", self.lib), ("v1.0.tar.gz", self.extra)):
            write(self.w.at("cache", "src", "%s-%s" % (sha(b)[:16], name)), b)
        self.w.library("zig-lib", "MIT", {"liblib.a": b""}, {}, sources=[
            ("https://l.example/lib-1.tar.gz", sha(self.lib)), ("https://l.example/v1.0.tar.gz", sha(self.extra)),
            ("https://l.example/rust-std-1-x.tar.gz", "8" * 64)])
        self.w.read.append("part\tzig-lib\tmore\t-\t\tv1.0.tar.gz\t")          # needed for the build, not in the binary
        self.w.package("heads", "MIT")
        self.w.package("links", "MIT", compiled=b"x", link="-llib", linking="heads")
        self.channel("chan")

    def channel(self, out):
        self.w.tsv()
        for p in [r["package"] for r in N.table(self.w.at("bin", "binaries.tsv"))]:
            n = self.w.notices(p, copies="https://s.example", commit=COMMIT)
            self.assertEqual(n.refused, [])
            for rel, data in n.files.items():
                write(self.w.at("bin", "notices", p, rel), data)
        subprocess.run([sys.executable, "-B", "-I", os.path.join(HERE, "channel.py"), "--bin=" + self.w.at("bin"), "--out=" + self.at(out),
                        "--subdir=linux-64", "--abi=1", "--level=1"], check=True, stdout=subprocess.DEVNULL)

    def make(self, out="out", channels=("chan",), *more, rc=0):
        b = io.StringIO()
        with contextlib.redirect_stdout(b):
            got = sources.main(["--out=" + self.at(out), "--cache=" + self.w.at("cache"), *("--channel=" + self.at(c) for c in channels), *more])
        self.assertEqual(got, rc, b.getvalue())
        return b.getvalue()

    def rows(self, out="out"):
        return {r["file"]: r for r in N.table(self.at(out, "sources.tsv"))}

    def tree(self, out):
        return {os.path.relpath(os.path.join(d, f), self.at(out)): sources.read(os.path.join(d, f))
                for d, _, fs in os.walk(self.at(out)) for f in fs}

    def test_all_of_it(self):
        self.assertIn("for 2 packages; in 1 tar files", self.make())
        rows, files = self.rows(), self.tree("out")
        lib = "%s-lib-1.tar.gz" % sha(self.lib)[:16]
        self.assertEqual(sorted(re.sub("^[0-9a-f]{16}-", "", f) for f in rows), [
            "heads_1.0.tar.gz", "lib-1.tar.gz", "links_1.0.tar.gz", "linux-64-r-zig-base-4.6.2-h1_20-recipe.tar.gz",
            "linux-64-zig-lib-1-zig_0-recipe.tar.gz", "r-zig-pixi-cccccccccccc.tar.gz", "v1.0.tar.gz", "zig.tar.xz"])
        self.assertEqual(files["files/" + lib], self.lib)
        self.assertIn("files/%s-v1.0.tar.gz" % sha(self.extra)[:16], files)    # no INSIDE.tsv names it: the recipe does
        self.assertFalse([f for f in rows if "rust-std" in f])
        for f, r in rows.items():
            self.assertEqual((r["sha256"], int(r["bytes"])), (sha(files["files/" + f]), len(files["files/" + f])))
            self.assertEqual(r["tar"], "sources-001.tar")
        with tarfile.open(self.at("out/tars/sources-001.tar")) as t:
            self.assertEqual({m.name: t.extractfile(m).read() for m in t}, {f: files["files/" + f] for f in rows})
        self.assertEqual(files["tars/SHA256SUMS"].decode(), "%s  sources-001.tar\n" % sha(files["tars/sources-001.tar"]))
        # everything that the notices name has a row
        i = N.inside_of(sources.read(self.at("chan/linux-64/rz-cran-links-1.0-r46a1_0.conda")))
        named = {r["named"] for r in rows.values()}
        self.assertLessEqual(N.named(i), named)
        self.assertIn(COMMIT, named)
        with tarfile.open(self.at("out/files/linux-64-zig-lib-1-zig_0-recipe.tar.gz")) as t:
            self.assertEqual(t.getnames(), ["zig-lib-1-zig_0/rendered_recipe.yaml"])
        self.assertEqual(rows["linux-64-zig-lib-1-zig_0-recipe.tar.gz"]["source"], "https://channel.example/linux-64/zig-lib-1-zig_0.conda")

    def test_same_input_same_bytes(self):
        self.make("a")
        self.make("b")
        self.assertEqual(self.tree("a"), self.tree("b"))
        self.make("a")
        self.assertEqual(self.tree("a"), self.tree("b"))
        os.remove(self.at("a/tars/sources-001.tar"))                           # what is gone is made again
        write(self.at("a/files/heads_1.0.tar.gz"), b"damaged")
        os.remove(self.at("a/files/linux-64-zig-lib-1-zig_0-recipe.tar.gz"))
        self.make("a")
        self.assertEqual(self.tree("a"), self.tree("b"))

    def test_a_run_that_is_broken_off(self):
        self.make("whole")
        real = sources.write_tars

        def broken(out, rows):
            real(out, rows)
            os.remove(self.at("a/tars/SHA256SUMS"))
            os.rename(self.at("a/tars/sources-001.tar"), self.at("a/tars/sources-001.tar.part"))
            raise KeyboardInterrupt
        sources.write_tars = broken
        try:
            with self.assertRaises(KeyboardInterrupt):
                self.make("a")
        finally:
            sources.write_tars = real
        self.assertEqual(len(self.rows("a")), len(self.rows("whole")))
        self.make("a")
        self.assertEqual(self.tree("a"), self.tree("whole"))

    def test_an_update_adds(self):
        self.make()
        before = self.tree("out")
        self.w.package("later", "MIT")
        self.channel("chan2")
        for f in os.listdir(self.at("chan2/linux-64")):                        # the channel has only the new one now
            if f.endswith(".conda") and "later" not in f:
                os.remove(self.at("chan2/linux-64", f))
        self.assertIn(" 1 new, for 1 packages; in 2 tar files", self.make(channels=["chan2"]))
        after, rows = self.tree("out"), self.rows()
        self.assertEqual({k: v for k, v in after.items() if k in before and k not in ("sources.tsv", "tars/SHA256SUMS")},
                         {k: v for k, v in before.items() if k not in ("sources.tsv", "tars/SHA256SUMS")})
        os.remove(self.at("out/files/heads_1.0.tar.gz"))                       # no longer in the channel, and made again all the same
        self.make(channels=["chan2"])
        self.assertEqual(self.tree("out"), after)
        self.assertEqual(rows["later_1.0.tar.gz"]["tar"], "sources-002.tar")
        self.assertEqual(rows["links_1.0.tar.gz"]["tar"], "sources-001.tar")

    def test_what_cannot_be_had(self):
        os.remove(self.w.at("cache", "src", "heads_1.0.tar.gz"))
        out = self.make(rc=1)
        self.assertIn("NOT THERE heads (", out)
        self.assertFalse(os.path.exists(self.at("out/sources.tsv")))
        self.assertEqual(self.asked, ["https://cran.example/src/contrib/heads_1.0.tar.gz",
                                      "https://cran.example/src/contrib/Archive/heads/heads_1.0.tar.gz"])
        write(self.w.at("cache", "src", "heads_1.0.tar.gz"), b"other bytes")
        self.assertIn("has not the sha256", self.make(rc=1))

    def test_the_size_of_a_tar(self):
        rows = [dict(kind="source", file="f%d" % i, bytes=str(400000), tar="") for i in range(5)]
        sources.into_tars(rows, 1000000)
        self.assertEqual([r["tar"][8:11] for r in rows], ["001", "001", "002", "002", "003"])
        with self.assertRaisesRegex(SystemExit, "larger than a tar file may be"):
            sources.into_tars([dict(kind="source", file="f", bytes="2000000", tar="")], 1000000)
        for r in rows:
            r["sha256"] = "-"
            write(self.at("size/files", r["file"]), b"x" * 400000)
        self.assertEqual(sources.write_tars(self.at("size"), rows)[0], 3)
        self.assertLessEqual(max(os.path.getsize(self.at("size/tars", r["tar"])) for r in rows), 1000000)

    def test_other_bytes(self):
        """What the table says of a file holds: nobody else's bytes get its name."""
        self.make()
        sources.archive = lambda repository, commit: b"packed by another git"
        os.remove(self.at("out/files/r-zig-pixi-cccccccccccc.tar.gz"))
        self.assertIn("r-zig-pixi-cccccccccccc.tar.gz comes out with other bytes", self.make(rc=1))

    def test_no_time_in_an_archive(self):
        self.assertEqual(sources.pack({"a": b"x"})[4:8], bytes(4))

    def test_a_conda_without_a_recipe(self):
        raw = self.w.conda("zig-x", "1", {}, {"info/index.json": b"{}"})
        s = sources.Store(self.at("none"), self.w.at("cache"), HERE)
        with self.assertRaisesRegex(N.Unread, "has no recipe inside"):
            s.fetch("recipe", sha(raw[1]), ["https://channel.example/linux-64/" + raw[0]])

    def test_what_rows_name(self):
        def notices(*rows):
            n = N.Notices("p", "1", ("p.tar.gz", "0"))
            for kind, file, source in rows:
                n.add(kind, kind, "1", "MIT", file, source, [])
            n.finish("linux-64", "https://channel.example", "r-zig", "https://s.example", COMMIT)
            info = {"info/licenses/INSIDE.tsv": n.files["INSIDE.tsv"]}
            file, raw = self.w.conda("rz-cran-p", "1", {}, info)
            write(self.at("made/linux-64", file), raw)
            return sources.wanted([self.at("made")])
        rust = ("rust-std-x-1.conda", "5" * 64)
        want, libraries, _ = notices(("compiler runtime", rust, ("https://r.example/r.tar.xz", "6" * 64)))
        self.assertEqual(want["5" * 64][1], [sources.FORGE + "/rust-std-x-1.conda"])
        self.assertEqual(libraries, set())                                     # a compiler's recipe is not looked into
        with self.assertRaisesRegex(SystemExit, "no sha256 for the source of package"):
            notices(("package", ("p.tar.gz", "1"), ("https://r.example/p.tar.gz", "")))

    def test_two_of_one_name(self):
        s = sources.Store(self.at("none"), self.w.at("cache"), HERE)
        url = "https://cran.example/src/contrib/a_1.0.tar.gz"
        self.assertEqual(s.file_name("source", "1" * 64, [url]), "a_1.0.tar.gz")
        self.assertEqual(s.file_name("source", "2" * 64, [url.replace("a_", "A_")]), "2" * 16 + "-A_1.0.tar.gz")
        self.assertEqual(s.file_name("source", "3" * 64, ["https://x.example/Zip%203.x/a%20b.zip"]), "3" * 16 + "-a_b.zip")

    def test_no_notices(self):
        subprocess.run([sys.executable, "-B", "-I", os.path.join(HERE, "channel.py"), "--bin=" + self.w.at("bin"), "--out=" + self.at("p"),
                        "--subdir=linux-64", "--abi=1", "--level=1", "--private-test"], check=True, stdout=subprocess.DEVNULL)
        with self.assertRaisesRegex(SystemExit, "has no notices"):
            self.make(channels=["p"])
        os.makedirs(self.at("empty"))
        with self.assertRaisesRegex(SystemExit, "holds no <subdir>"):
            self.make(channels=["empty"])


class Git(unittest.TestCase):
    def test_the_scripts(self):
        r = subprocess.run(["git", "-C", HERE, "rev-parse", "HEAD"], capture_output=True, text=True) if shutil.which("git") else None
        if not r or r.returncode:
            self.skipTest("not in a git checkout")
        commit = r.stdout.strip()
        a = sources.archive(HERE, commit)
        self.assertEqual(a, sources.archive(HERE, commit))
        self.assertEqual(a[4:8], bytes(4))             # no time in it
        with tarfile.open(fileobj=io.BytesIO(gzip.decompress(a))) as t:
            self.assertTrue({"r-zig-pixi-%s/%s" % (commit[:12], x) for x in ("compat/binary.R", "build.zig")} <= set(t.getnames()))
        with self.assertRaisesRegex(N.Unread, "has not the commit"):
            sources.archive(HERE, "0" * 40)


if __name__ == "__main__":
    unittest.main()
