#!/usr/bin/env python3
"""From a channel directory of compat/channel.py to a public channel.

The .conda files and conda's index live at one address (--files-url, a
prefix.dev channel), R's index at another (--site-url, GitHub Pages).
This program checks, writes the site, says what an upload would add and
checks the result. It never uploads: it prints the commands.

  python3 compat/publish.py check  --dir=DIR --sources=FILE
          [--quota=3GB] [--max-file=500MB]
          [--line=r46a1] [--private=FILE] [--allow=TEXT] [--earlier=DIR]
          [--outside=NAME,NAME] [--licences=DIR] [--jobs=4]
  python3 compat/publish.py plan   --dir=DIR --files-url=URL --out=DIR
          [--conda-url=URL] [--quota=3GB] [--upload=COMMAND]
  python3 compat/publish.py site   --dir=DIR --files-url=URL --site-url=URL
          --out=DIR [--conda-url=URL] [--r-channel=URL] [--private=FILE]
  python3 compat/publish.py verify --files-url=URL --site-url=URL
          [--conda-url=URL] [--site=DIR] [--sample=2 | --all] [--private=FILE]

The order of a release: sources.py and the upload of what it made, check,
plan, the upload of the files, site, the site's push, verify. The sources go
first, so nobody can have a binary without them. R's index goes last, so it
never names a file that is not there.

Each finding is one line. "REFUSED <code>: ..." makes the exit status 1;
"read <code>: ..." is for a person. --subdirs=a,b limits every command to
some platforms (default: all in DIR; for verify, the six of r-zig).

check   DIR/SUBDIR/repodata.json, PACKAGES, PACKAGES.gz, the index in
        r/SUBDIR/<build line>/src/contrib and channel-SUBDIR.tsv name the
        same files with the same sha256; every file exists with that sha256 and size, and none is
        there unnamed or outside the platforms; no platform is without
        its index, and none has R's index at the address without the
        build line, where an R of another line would find files that it
        must refuse; a file's name is <name>-<version>-<build>; the record
        inside it (which a channel server reads) is the index's; all
        files are of one build line (--line, default the commonest); no
        file name has two contents, in DIR or against an --earlier copy
        of the channel (it prints how many names were compared); every
        dependency is in the channel or --outside; the total is within
        --quota and each file within --max-file; no file holds a private
        word, and no compiled file a run path to a directory of the build
        machine, where another user of a machine could put a library. A
        private word is this user's name and home directory, and
        each line of --private=FILE; in the indices and other text files
        also any private network address, home directory or e-mail
        address. Inside packages, private network addresses and home
        directories are listed to be read, one line for each package and
        account with the first place (documentation has them as
        examples, and a path like spirit/home/x counts). E-mail addresses
        there are neither refused nor listed, since every package names
        its authors', and neither are the names of the build machines:
        yours are found only when --private names them. Read
        are the files of each package, what is in their gzip, bzip2, xz,
        zstd and zip members, and R's lazy-load databases; not text drawn
        in PDF and image files. check prints the name of a private word,
        never the word. --allow=TEXT (repeatable) is a text that may hold
        one; r-zig's address, which every file's notices name, is allowed.
        Each package has a licence field; those whose field does not clearly
        allow giving out binaries are listed, their licence texts
        written to --licences=DIR. Each file has its notices
        (compat/notices.py), the same in the package and in info/licenses/,
        with every text that they name; the licence of the whole, worked out
        again from their rows, is the one they give and the index's; no two
        licences in it exclude each other (one that was let through by hand
        is listed, with its reason); and --sources, the sources.tsv of
        compat/sources.py, has every source, every recipe and the commit of
        the build scripts that they name. The line of r-zig's own licence that
        names its holder is in every file with compiled code: it is listed
        once, with their number. The archives of scripts and recipes
        in files/ beside it are published too: a private word in them is
        listed, to be read.
plan    GETs CONDA-URL/SUBDIR/repodata.json (404: nothing there yet),
        refuses a file whose name is there with another sha256, and one
        whose sources are not yet at the address that its notices name
        (GETs the sources.tsv there), writes
        OUT/upload-SUBDIR.txt with the files to add and prints the
        commands. The command follows from the address for prefix.dev;
        for another home give --upload ({subdir} is replaced, the file
        names are put behind it).
site    writes OUT/r/SUBDIR/LINE/src/contrib/PACKAGES and PACKAGES.gz with
        each File: a full URL (channel.py's --base-url form), index.html
        and .nojekyll. OUT must be empty or absent. No date is in it: the
        same channel gives the same bytes.
verify  GETs the public index of R and of conda, compares them with each
        other and with --site=DIR: R's index has rows, each is a file of
        conda's, and no package is in conda's alone. A file that only
        conda's names, while R's has another of the same package, is
        listed: an older build, or the site is not pushed yet. Downloads
        --sample files of each platform, the smallest first (--all:
        every file), compares their sha256, and asks for each source
        that their notices name, as a file of its own or as the tar file
        that has it (the answer's head; nothing of it is read). The build
        line is the commonest in conda's index (--line for another).

--conda-url is only for a home whose conda index is not at --files-url.
To move the channel, give other URLs; nothing else changes.

Python 3.14 or newer (compression.zstd), standard library only.
"""
import argparse, bz2, getpass, gzip, hashlib, html, http.client, io, json, lzma, os, re, shlex, struct, sys, tarfile, time, zipfile, zlib
import urllib.error, urllib.request
from collections import Counter, defaultdict
from concurrent.futures import ProcessPoolExecutor
from compression import zstd
from urllib.parse import urlsplit

HERE = os.path.dirname(os.path.abspath(__file__))
if HERE not in sys.path:                          # python3 -I leaves it out
    sys.path.insert(0, HERE)
import licences, notices

SUBDIRS = "linux-64 linux-aarch64 osx-64 osx-arm64 win-64 win-arm64".split()
OUTSIDE = "r-zig-base,r-zig-recommended"          # r-zig's own packages, in --r-channel
AGENT = "conda-channel-check/1"                   # prefix.dev answers 403 to Python's own
FILE = re.compile(r"[A-Za-z0-9_.+!-]+\.conda")    # also safe for a list read by xargs


class Findings:
    def __init__(self):
        self.refused, self.read = [], []
        self.words = []                                # never printed: check's output can be shown

    def refuse(self, code, text):
        text = mask(text, self.words)
        self.refused.append((code, text))
        print("REFUSED %s: %s" % (code, text))

    def note(self, code, text):
        text = mask(text, self.words)
        self.read.append((code, text))
        print("read %s: %s" % (code, text))


def mask(text, words):
    """text with each private word, in any case, replaced by <its name>. The
    longest first: an address goes as a whole, not only the name in it."""
    ws = sorted(words, key=lambda x: -len(x[1]))
    return re.sub("|".join("(%s)" % re.escape(w.decode()) for _, w in ws),
                  lambda m: "<%s>" % ws[m.lastindex - 1][0], text, flags=re.I) if ws else text


# ---- the channel directory ------------------------------------------------

def rows_of(d):
    """All records of a repodata.json by file name. prefix.dev puts records of
    the newer form under v3, by kind, their names without the extension."""
    other = set(d.get("info", {}).get("repodata_revisions", {})) - {"v3"}
    if other:
        raise ValueError("an index with records this program does not know: " + ", ".join(sorted(other)))
    out = dict(d.get("packages", {}))
    out.update(d["packages.conda"])
    for kind, recs in d.get("v3", {}).items():
        for k, r in recs.items():
            out[k if k.endswith("." + kind) else k + "." + kind] = r
    return out


def stanzas(text):
    """The rows of an R index: (the row's text, its fields)."""
    for s in re.split(r"\n\s*\n", text.strip("\n")):
        d, k = {}, None
        for line in s.split("\n"):
            if line[:1] in (" ", "\t") and k:
                d[k] += " " + line.strip()
            elif ":" in line:
                k, v = line.split(":", 1)
                d[k] = v.strip()
        if s.strip():
            yield s, d


def read_repodata(path, twice):
    def pairs(ps):
        n = Counter(k for k, _ in ps)
        twice.extend(k for k in n if n[k] > 1)
        return dict(ps)
    with open(path, encoding="utf-8") as f:
        return sound(rows_of(json.load(f, object_pairs_hook=pairs)))


def sound(recs, **more):
    """The records, when each has the fields this program reads."""
    for fn, r in recs.items():
        for k, t in {"sha256": str, "size": int, "name": str, **more}.items():
            if not isinstance(r.get(k), t):
                raise ValueError("the record of %s has no right %s" % (fn, k))
    return recs


LINE = re.compile(r"r\d+a\d+")                          # r46a1: R 4.6, build line 1


def line_of(recs):
    """The commonest build line of these records."""
    n = Counter(r["build"].rsplit("_", 1)[0] for r in recs)
    return n.most_common(1)[0][0] if n else ""


WRONG = (OSError, ValueError, KeyError, TypeError, AttributeError, EOFError, zlib.error)     # what a wrong index raises


def load(F, a):
    """The indices of --dir: {subdir: {file: (record, R's row as text)}}."""
    def has(*p):
        return os.path.lexists(os.path.join(a.dir, *p))
    subs = a.subdirs or [s for s in SUBDIRS if has(s) or has("r", s) or has("channel-%s.tsv" % s)
                         or has("channel-info-%s.txt" % s)]
    left = [s for s in SUBDIRS if s not in subs and has(s)]
    if left:
        print("note: --subdirs leaves out: " + " ".join(left))
    if not subs:
        sys.exit("%s holds no <subdir>/repodata.json" % a.dir)
    chan = {}
    for s in subs:
        named = {}                                     # index -> {file: sha256}
        rtext = {}
        try:
            twice = []
            recs = sound(read_repodata(os.path.join(a.dir, s, "repodata.json"), twice),
                         version=str, build=str, subdir=str, depends=list)
            for k in twice:
                F.refuse("two-contents", "%s/repodata.json has %s twice" % (s, k))
            named["repodata.json"] = {k: r["sha256"] for k, r in recs.items()}
            if not recs:
                raise ValueError("no index names a file")
            line = line_of(recs.values())
            rdir = "r/%s/%s/src/contrib" % (s, line)
            for x in sorted(set(os.listdir(os.path.join(a.dir, "r", s))) - {line}):
                F.refuse("index-path", "r/%s/%s: R's index belongs in %s only" % (s, x, rdir))
            for d in (s, rdir):
                with open(os.path.join(a.dir, d, "PACKAGES"), "rb") as f:
                    text = f.read()
                with gzip.open(os.path.join(a.dir, d, "PACKAGES.gz")) as f:
                    if f.read() != text:
                        F.refuse("packages-gz", "%s/PACKAGES.gz is not the text of PACKAGES" % d)
                here = named[d + "/PACKAGES"] = {}
                for row, r in stanzas(text.decode("utf-8")):
                    fn = r["File"].rsplit("/", 1)[-1]
                    r["Package"]                       # site needs it
                    if here.setdefault(fn, r["SHA256"]) != r["SHA256"]:
                        F.refuse("two-contents", "%s/PACKAGES names %s twice, with two sha256" % (d, fn))
                    if d == s:
                        rtext[fn] = row
                        good = r["File"] == fn
                    elif "://" in r["File"]:
                        good = r["File"].endswith("/%s/%s" % (s, fn))
                    else:
                        good = os.path.normpath(os.path.join(d, r["File"])) == os.path.join(s, fn)
                    if not good:
                        F.refuse("file-field", "%s/PACKAGES: File: does not lead to %s/%s" % (d, s, fn))
            tsv = os.path.join(a.dir, "channel-%s.tsv" % s)
            if os.path.exists(tsv):
                with open(tsv, encoding="utf-8") as f:
                    head = f.readline().rstrip("\n").split("\t")
                    rows = [dict(zip(head, x.rstrip("\n").split("\t"))) for x in f]
                named["channel-%s.tsv" % s] = {r["file"]: r["sha256"] for r in rows}
            else:
                F.note("no-tsv", "there is no channel-%s.tsv to compare" % s)
        except WRONG as e:
            F.refuse("index", "%s: an index is missing or cannot be read: %s %s" % (s, type(e).__name__, e))
            continue
        for fn in sorted(set().union(*named.values())):
            absent = [i for i, n in named.items() if fn not in n]
            if absent:
                F.refuse("index-rows", "%s/%s is not named by %s" % (s, fn, ", ".join(absent)))
            if len({n[fn] for n in named.values() if fn in n}) > 1:
                F.refuse("two-contents", "%s/%s: the indices give it two sha256" % (s, fn))
        for fn in list(recs):
            r = recs[fn]
            if not FILE.fullmatch(fn) or fn != "%s-%s-%s.conda" % (r.get("name"), r.get("version"), r.get("build")):
                F.refuse("name", "%s/%r is not <name>-<version>-<build>.conda of its record" % (s, fn))
                del recs[fn]
        chan[s] = {fn: (r, rtext.get(fn, "")) for fn, r in sorted(recs.items())}
    return chan


# ---- what is inside a file ------------------------------------------------

# The patterns start with a plain byte: the search is then many times faster.
HOMES = (b"/home/", b"/users/", b"\\users\\", b"\\home\\")
ACCOUNT = re.compile(rb"[\\/]*([a-z0-9_.-]+)")
# https://example.org/home/x is no directory. Nothing else is left out: a byte
# before the path may be a flag's letter (-I/home/x) or, in R's serialized
# data, the text's length.
INURL = re.compile(rb"(?:https?|(?<!s)ftp)://[\w.-]+(?::\d+)?(?:/[\w.~%@+-]*)*\Z")
NET = re.compile(rb"1(?<![\w.]1)(?:0\.\d{1,3}|92\.168|72\.(?:1[6-9]|2\d|3[01])|00\.(?:6[4-9]|[7-9]\d|1[01]\d|12[0-7]))"
                 rb"\.\d{1,3}\.\d{1,3}(?![\w.]*\d)")
TAILNET = re.compile(rb"[a-z0-9-]+\.ts\.net\b")
LOCAL = re.compile(rb"\b127\.0\.0\.1\b|\blocalhost\b|[\w.+-]+@[a-z0-9-]+(?:\.[a-z0-9-]+)*\.[a-z]{2,}")
LIMIT = 1 << 31
OF_MEMBER = " (name, link, owner)"                     # what an archive says of a member, read as text
PACKED = (".conda", ".tar.bz2")                        # conda's two package files


def own_words(path):
    """(a name to print, the word) for each private word."""
    home, user = os.path.expanduser("~"), getpass.getuser()
    out = [("this user's home directory", home)] if len(home) > 5 else []
    # a common account name would be found everywhere; its home directory is enough
    if len(user) > 3 and user.lower() not in ("root", "runner", "admin", "administrator", "user", "ubuntu"):
        out.append(("this user's name", user))
    if path:
        try:
            with open(path, encoding="utf-8") as f:
                words = [x.strip() for x in f if x.strip() and not x.startswith("#")]
        except (OSError, ValueError) as e:
            sys.exit("--private cannot be read: %s" % e)
        if not words:
            sys.exit("--private=%s names no word" % path)
        out += [("word %d of --private" % (i + 1), w) for i, w in enumerate(words)]
    return [(n, w.lower().encode()) for n, w in out]


def words_in(data, words, allow):
    """The names of the private words in data (any case; UTF-16 too)."""
    low = data.lower()
    for t in allow:
        low = low.replace(t.lower().encode(), b"")
    flat = low.replace(b"\0", b"")                     # UTF-16's zero bytes
    return [n for n, w in words if w in flat], low


def around(low, words):
    """The text around the first private word, the words replaced by <their names>."""
    at = min((i for i in (low.find(w) for _, w in words) if i >= 0), default=-1)
    if at < 0:
        return ""
    a = re.search(rb"[!-~]*\Z", low[max(0, at - 80):at])[0].decode()
    most = max(len(w) for _, w in words)
    text = low[at:at + 160 + most].decode("latin-1")
    # the words go before the text is cut at a space: a word may have one (here U+E000)
    text = mask(text, [(n.replace(" ", "\ue000"), w.decode("latin-1").encode()) for n, w in words])
    if len(low) > at + 160 + most:
        text = text[:-most]                            # its end may be a part of a word
    return ": " + a + re.match("[!-~\ue000]*", text)[0].replace("\ue000", " ")


def places_in(low, strict):
    """Home directories and private addresses, shortened for printing."""
    out = Counter()
    for h in HOMES:
        i = low.find(h)
        while i >= 0:
            m = ACCOUNT.match(low, i + len(h))
            if m and not INURL.search(low[max(0, i - 300):i]):
                out["a home directory of '%s'" % m[1].decode()] += 1
            i = low.find(h, i + 1)
    out.update("a private address (%s...)" % m[0].split(b".")[0].decode() for m in NET.finditer(low))
    if b".ts.net" in low:
        out.update("a tailnet name" for m in TAILNET.finditer(low))
    if strict:
        out.update("an e-mail address" if b"@" in m[0] else "this machine's address" for m in LOCAL.finditer(low))
    return out


def private_in(data, words, allow, strict):
    """(the names of the private words in data, places_in's that hold none, data in lower case)."""
    found, low = words_in(data, words, allow)
    return found, [p for p in sorted(places_in(low, strict)) if not words_in(p.encode(), words, [])[0]], low


def lazy_load(data):
    """The values of an R lazy-load database (.rdb): each is its length in
    four bytes and a zlib stream, or a letter and a bzip2 or xz stream."""
    i = 0
    while i < len(data):
        kind = data[i + 4:i + 5]
        if kind == b"0":
            n = int.from_bytes(data[i:i + 4])
            yield data[i + 5:i + 5 + n]
            i += 5 + n
            continue
        if kind == b"2":
            d = bz2.BZ2Decompressor()
        elif kind == b"Z":
            d = lzma.LZMADecompressor(lzma.FORMAT_RAW, filters=[{"id": lzma.FILTER_LZMA2, "preset": 6}])
        else:
            d = zlib.decompressobj()
        i += 5 if kind in (b"2", b"Z") else 4
        while not d.eof:                               # in pieces: a value's packed length is not written
            if i >= len(data):
                raise EOFError("a value with no end")
            yield d.decompress(data[i:i + 65536])
            i += 65536
        i = min(i, len(data)) - len(d.unused_data)


def layers(name, data, depth=0):
    """data and all that is packed in it: (name, bytes), or (name, None) for
    a part that could not be unpacked."""
    yield name, data
    if depth > 3:
        return
    try:
        if name.endswith(".rdb"):
            yield name + " (values)", b"".join(lazy_load(data))
            return
        head, more = data[:6], None
        if head[:2] == b"\x1f\x8b":
            more = gzip.GzipFile(fileobj=io.BytesIO(data)).read(LIMIT)
        elif head[:3] == b"BZh":
            more = bz2.BZ2File(io.BytesIO(data)).read(LIMIT)
        elif head == b"\xfd7zXZ\0":
            more = lzma.LZMAFile(io.BytesIO(data)).read(LIMIT)
        elif head[:4] == b"\x28\xb5\x2f\xfd":
            more = zstd.ZstdFile(io.BytesIO(data)).read(LIMIT)
        elif head[:4] == b"PK\3\4":
            with zipfile.ZipFile(io.BytesIO(data)) as z:
                parts = [(i.filename, z.read(i)) for i in z.infolist() if not i.is_dir()]
            for n, b in parts:
                yield from layers(name + "/" + n, b, depth + 1)
        if more is not None:
            yield from layers(name + " (unpacked)", more, depth + 1)
    except Exception:                                  # damaged on purpose in some test data
        yield name, None


def run_paths(data):
    """The run paths of a 64-bit ELF or Mach-O file, where the loader looks for libraries: those that are no part of the
    package. An empty one is the working directory."""
    text = lambda at: data[at:data.index(b"\0", at)].decode("utf-8", "replace")
    out = []
    try:
        if data[:5] == b"\x7fELF\2":                    # the dynamic section: DT_RPATH 15, DT_RUNPATH 29
            at, size, n = *struct.unpack_from("<Q", data, 40), *struct.unpack_from("<HH", data, 58)
            heads = [struct.unpack_from("<IIQQQQI", data, at + size * i) for i in range(n)]      # [1] type, [4] offset, [5] size, [6] link
            for h in heads:
                for d in range(h[4], h[4] + h[5], 16) if h[1] == 6 else ():
                    tag, value = struct.unpack_from("<QQ", data, d)
                    if tag in (15, 29):
                        out += text(heads[h[6]][4] + value).split(":")
        elif data[:4] == b"\xcf\xfa\xed\xfe":             # LC_RPATH
            at = 32
            for _ in range(struct.unpack_from("<I", data, 16)[0]):
                cmd, size, name = struct.unpack_from("<III", data, at)
                if cmd == 0x8000001C:
                    out.append(text(at + name))
                at += size
    except (struct.error, ValueError, IndexError):
        return []
    return [x for x in out if x[:1] in ("", "/") and not x.startswith(("/usr/lib", "/System/"))]


def inspect(job):
    """Reads one .conda file; everything is read in memory, nothing is unpacked to disk."""
    path, words, allow = job
    out = {"private": [], "places": [], "unread": [], "run": [], "index": None, "descriptions": {}, "texts": {}, "files": set(),
           "inside": None, "licenses": {}, "notices": {}, "holder": ""}
    try:
        with open(path, "rb") as f:
            raw = f.read()
        out["sha256"], out["size"] = hashlib.sha256(raw).hexdigest(), len(raw)
        with zipfile.ZipFile(io.BytesIO(raw)) as z:
            tars = [(n, zstd.decompress(z.read(n))) for n in z.namelist() if n.endswith(".tar.zst")]
        members = []
        for n, data in tars:
            with tarfile.open(fileobj=io.BytesIO(data)) as t:
                for m in t:
                    members.append((m.name + OF_MEMBER,
                                    "\n".join((m.name, m.linkname, m.uname, m.gname)).encode()))
                    if m.isreg():
                        members.append((m.name, t.extractfile(m).read()))
        for name, data in members:
            out["files"].add(name)
            if name == "info/index.json":
                out["index"] = json.loads(data)
            m = re.fullmatch(r"info/licenses/(.+)|(?:Library/)?lib/R/library/[^/]+/rzig-notices/(.+)", name)
            if m and not name.endswith(OF_MEMBER):
                out["licenses" if m[1] else "notices"][m[1] or m[2]] = hashlib.sha256(data).hexdigest()
                if m[1] == "INSIDE.tsv":
                    out["inside"] = notices.inside(data)
                elif m[1] == "LICENSES/r-zig/LICENSE":
                    out["holder"] = next((x.strip() for x in data.decode("utf-8", "replace").split("\n") if "opyright" in x), "")
            at, _, base = name.rpartition("/")
            if re.fullmatch(r"(?:Library/)?lib/R/library/[^/]+(?:/(?:.*/)?library/[^/]+)?", at):
                if base == "DESCRIPTION":              # the package's, and those of packages in it (pak has 19)
                    out["descriptions"][at] = data.decode("utf-8", "replace")
                elif re.match(r"(?i)licen[cs]e|copying|copyright", base):
                    out["texts"][name] = data.decode("utf-8", "replace")
            out["run"] += ["%s: %s" % (name, p or "the working directory") for p in run_paths(data)]
            for part, b in layers(name, data):
                if b is None:
                    out["unread"].append(part)
                    continue
                found, places, low = private_in(b, words, allow, False)
                if found:
                    out["private"].append("%s holds %s%s" % (part, ", ".join(found), around(low, words)))
                out["places"] += [(part, p) for p in places]
        if not isinstance(out["index"], dict) or not out["descriptions"]:
            raise ValueError("no info/index.json or no R package in it")
    except Exception as e:
        out["broken"] = "%s %s" % (type(e).__name__, e)
    return out


# ---- licences -------------------------------------------------------------

# Names of R's own licence table (share/licenses/license.db) whose text
# allows giving out binaries. Not here, so listed: "BSL" alone (Boost or
# Business Source), a non-commercial licence, "file LICENSE" alone.
CLEAR = re.compile(r"""(?:
    (?:A|L)?GPL(?:-[0-9.]+)? | GNU\ (?:Affero\ |Lesser\ |Library\ )?General\ Public\ License
  | Apache\ License(?:\ (?:Version\ )?2(?:\.0)?)? | Apache-2\.0
  | Artistic(?:-|\ License\ )2\.0 | BSL-1\.0 | Boost\ Software\ License(?:\ 1\.0)?
  | CC0(?:-1\.0)? | CC\ BY(?:-SA)?\ 4\.0 | CeCILL(?:-[0-9.]+)?
  | Common\ Public\ License\ Version\ 1\.0 | CPL-1\.0 | EPL(?:-[0-9.]+)? | EUPL(?:-[0-9.]+)?
  | MPL(?:-[0-9.]+)? | Mozilla\ Public\ License(?:\ [0-9.]+)? | Unlimited
)(?:\ \([^)]*\))?""", re.X)
FORMS = re.compile(r"MIT|BSD_[23]_clause")            # a form: the file holds year and holder


def licence_doubt(field):
    """None when one of the field's choices clearly allows binaries, else why not."""
    why = []
    for choice in field.split("|"):
        parts = [" ".join(p.split()) for p in choice.split("+")]
        extra = [p for p in parts[1:] if p]
        if FORMS.fullmatch(parts[0]):
            if any(re.fullmatch(r"file \S+", p) for p in extra):
                return None
            why.append("%s without the file that names its holder" % parts[0])
        elif CLEAR.fullmatch(parts[0]):
            if not extra:
                return None
            why.append("a clear licence and a file that may add terms")
        elif re.fullmatch(r"file \S+", parts[0]):
            why.append("terms only in the package's own file")
        else:
            why.append("%r is not a name this program knows" % parts[0])
    return "; ".join(dict.fromkeys(why))


# ---- notices and sources --------------------------------------------------

def check_notices(F, where, o, d, licence, have):
    """A file's notices. o: what inspect() found; d: its DESCRIPTION; licence:
    the index's; have: what sources.tsv names (None: it cannot be read, which
    was said once)."""
    i = o["inside"]
    if not i or not i.rows:
        F.refuse("notices", "%s has no notices: packed with channel.py --private-test?" % where)
        return
    if o["licenses"] != o["notices"]:
        F.refuse("notices", "%s has other notices in the package than in info/licenses/" % where)
    if gone := sorted({t for r in i.rows for t in r["texts"].split()}.union(i.its_text) - set(o["licenses"])):
        F.refuse("notices", "%s lacks texts that its notices name: %s" % (where, ", ".join(gone)))
    of = (i.rows[0]["name"], i.rows[0]["version"], i.platform)
    if of != (d["Package"], d.get("Version"), where.split("/")[0]):
        F.refuse("notices", "%s has the notices of %s %s for %s" % (where, *of))
    if i.refused:
        F.refuse("combination", "%s must not be passed on: %s" % (where, "; ".join(i.refused)))
    try:
        whole = notices.whole_of(i)
        if not whole == i.licence == licence:
            F.refuse("whole", "%s is %s by its rows, %s by the head of its notices, %s in the index"
                     % (where, whole, i.licence or "nothing", licence))
        elif i.allowed:
            F.note("let-through", "%s: %s" % (where, i.allowed))
    except (licences.Conflict, licences.Unread) as e:
        F.refuse("combination", "%s must not be passed on: %s" % (where, "; ".join(e.args)))
    if not i.copies or not i.commit:
        F.refuse("sources", "%s does not say where its sources are, or of which commit its build scripts" % where)
    if bad := [r["name"] for r in i.rows if not r["source_sha256"] and r["source"] != notices.PROJECT]:
        F.refuse("sources", "%s has no sha256 for the source of %s" % (where, ", ".join(bad)))
    if have is not None and (gone := without_source(i, have)):
        F.refuse("sources", "%s has things whose source is not in sources.tsv: %s" % (where, gone))


def without_source(i, have):
    """The things in these notices that are not in have, for printing."""
    by = {r[k]: r["name"] for r in i.rows for k in ("file_sha256", "source_sha256")}
    return ", ".join("%s (%s)" % (by.get(x, "the build scripts"), x[:16]) for x in sorted(notices.named(i) - set(have)))


def names_of_sources(data):
    """What a sources.tsv has: {what an INSIDE.tsv calls it by: its row}."""
    rows = notices.rows_in(data.decode("utf-8").split("\n"))
    for r in rows:
        if not all(r.get(k) for k in ("named", "file", "bytes", "tar")):
            raise ValueError("a row without named, file, bytes or tar")
    if not rows:
        raise ValueError("it names nothing")
    return {r["named"]: r for r in rows}


def in_archives(F, have, files, words, allow):
    """The private words in the archives that the project makes itself, the recipes and r-zig's own files at the commit: to be
    read, since those of a public commit are public already."""
    ours = sorted({r["file"] for r in have.values() if r.get("kind") in ("scripts", "recipe")})
    there = [f for f in ours if os.path.exists(os.path.join(files, f))]
    if len(there) < len(ours):
        print("note: %d of the %d archives of scripts and recipes are not in %s: nothing looked for a private word in them"
              % (len(ours) - len(there), len(ours), files))
    for f in there:
        with open(os.path.join(files, f), "rb") as x:
            members = notices.tar_files(x.read(), lambda p: True)
        for name in [n for n, _ in words]:
            at = sorted(p for p, b in members.items() if name in words_in(p.encode() + b"\n" + b, words, allow)[0])
            if at:
                F.note("in-sources", "%s: %s holds %s%s" % (f, at[0], name, " (and %d files more)" % (len(at) - 1) if at[1:] else ""))


# ---- check ----------------------------------------------------------------

def size_arg(s):
    m = re.fullmatch(r"([0-9.]+)\s*([kMGT]?)(i?)B?", s)
    if not m:
        raise argparse.ArgumentTypeError("a size is written 3GB, 500MB or 2GiB")
    n = int(float(m[1]) * (1024 if m[3] else 1000) ** " kMGT".index(m[2] or " "))
    if not n:
        raise argparse.ArgumentTypeError("a size is more than 0")
    return n


def mb(n):
    return "%.1f MB" % (n / 1e6)


def dep_name(spec):
    return re.split(r"[ \[<>=!]", spec, maxsplit=1)[0]


def check(F, a):
    words = F.words = own_words(a.private)
    a.allow.append(notices.PROJECT)                    # a public address, in the notices of every file
    if not a.private:
        print("note: no --private: in the packages only this user's name and home directory are refused, no e-mail address, "
              "and neither the name nor an address of the machine that built them")
    chan = load(F, a)
    have = None
    try:
        with open(a.sources, "rb") as f:
            data = f.read()
        have = names_of_sources(data)
        found, places, _ = private_in(data, words, a.allow, True)
        for w in found + places:
            F.refuse("private", "sources.tsv holds %s" % w)
        in_archives(F, have, os.path.join(os.path.dirname(a.sources), "files"), words, a.allow)
    except WRONG as e:
        F.refuse("sources", "--sources cannot be read: %s %s" % (type(e).__name__, e))

    # every file of the directory: a package is in a platform's directory and
    # is read below, all else is text a home would serve
    for top, dirs, files in os.walk(a.dir):
        dirs.sort()
        at = os.path.relpath(top, a.dir)
        for n in dirs:
            if os.path.islink(os.path.join(top, n)):
                F.refuse("link", "%s is a link to a directory: what is behind it is not checked" % os.path.normpath(os.path.join(at, n)))
        for n in sorted(files):
            p = os.path.normpath(os.path.join(at, n))
            # a platform that is not in chan was refused by load or left out by --subdirs
            if at not in chan and at not in SUBDIRS and (n.endswith(PACKED) or n == "repodata.json" and at != "noarch"):
                F.refuse("not-checked", "%s is in no platform's directory" % p)
            if n.endswith(PACKED):
                continue
            found = words_in(p.encode("utf-8", "replace"), words, a.allow)[0]
            if found:
                F.refuse("private", "the name %s holds %s" % (p, ", ".join(found)))
            try:
                with open(os.path.join(top, n), "rb") as f:
                    data = f.read()
            except OSError as e:
                F.refuse("unreadable", "%s: %s" % (p, e.strerror))
                continue
            for part, b in layers(p, data):
                if b is None:
                    F.note("not-unpacked", part)
                    continue
                found, places, _ = private_in(b, words, a.allow, True)
                for w in found + places:
                    F.refuse("private", "%s holds %s" % (part, w))
    p = os.path.join(a.dir, "noarch", "repodata.json")
    if os.path.lexists(p):
        try:
            if read_repodata(p, []):
                raise ValueError("it names files, and this program checks none there")
        except WRONG as e:
            F.refuse("noarch", "noarch/repodata.json: %s %s" % (type(e).__name__, e))

    jobs = []
    for s, recs in chan.items():
        there = {n for n in os.listdir(os.path.join(a.dir, s)) if n.endswith(PACKED)}
        for fn in sorted(there - set(recs)):
            F.refuse("unnamed", "%s/%s is there and no index names it" % (s, fn))
        for fn in recs:
            if fn in there:
                jobs.append((s, fn))
            else:
                F.refuse("missing", "%s/%s is named by the indices and not there" % (s, fn))
    work = [(os.path.join(a.dir, s, fn), words, a.allow) for s, fn in jobs]
    if a.jobs > 1:
        with ProcessPoolExecutor(a.jobs) as ex:
            seen = list(ex.map(inspect, work, chunksize=4))
    else:
        seen = [inspect(w) for w in work]

    line = a.line or line_of(r for recs in chan.values() for r, _ in recs.values())
    doubts, places, total, holders = defaultdict(set), defaultdict(lambda: defaultdict(set)), Counter(), Counter()
    texts = {}
    for (s, fn), o in zip(jobs, seen):
        r = chan[s][fn][0]
        where = "%s/%s" % (s, fn)
        if "size" not in o:
            F.refuse("unreadable", "%s: %s" % (where, o["broken"]))
            continue
        total[s] += o["size"]
        if o["sha256"] != r["sha256"]:
            F.refuse("sha256", "%s does not have the sha256 of the index" % where)
        if o["size"] != r["size"]:
            F.refuse("size", "%s has %d bytes, the index says %d" % (where, o["size"], r["size"]))
        if o["size"] > a.max_file:
            F.refuse("max-file", "%s is %s, over %s" % (where, mb(o["size"]), mb(a.max_file)))
        if "broken" in o:
            F.refuse("unreadable", "%s cannot be read as a conda package of an R package: %s" % (where, o["broken"]))
            continue
        ours = {k: v for k, v in r.items() if k not in ("md5", "sha256", "size")}
        diff = sorted(k for k in set(ours) | set(o["index"]) if ours.get(k) != o["index"].get(k))
        if diff or r["subdir"] != s:
            F.refuse("inside", "%s: the record in the file is not the index's: %s" % (where, ", ".join(diff) or "subdir"))
        inner = {at: {"Package": at.rpartition("/")[2], **next(stanzas(x), ("", {}))[1]} for at, x in o["descriptions"].items()}
        root = min(inner, key=len)
        d = inner[root]
        rv = re.match(r"R (\d+)\.(\d+)\.", d.get("Built", ""))
        built = "r%s%s" % rv.groups() if rv else "no R"
        if not LINE.fullmatch(line) or not re.fullmatch(re.escape(line) + r"_\d+", r["build"]) \
                or line.split("a")[0] != built:
            F.refuse("build-line", "%s: build %s, built by %s; the channel's line is %s" % (where, r["build"], built, line))
        if o["private"]:
            more = len(o["private"]) - 1
            F.refuse("private", "%s: %s%s" % (where, o["private"][0], " (and %d more places)" % more if more else ""))
        if o["run"]:
            F.refuse("run-path", "%s: %s%s" % (where, o["run"][0], " (and %d more)" % (len(o["run"]) - 1) if o["run"][1:] else ""))
        for part, p in o["places"]:
            places[(d["Package"], p)][part.split("/library/")[-1]].add(s)
        for part in sorted(set(o["unread"])):
            F.note("not-unpacked", "%s: %s" % (where, part))
        if not d.get("License") or not r.get("license"):
            F.refuse("licence", "%s has no licence field" % where)
        check_notices(F, where, o, d, r.get("license"), have)
        holders.update([o["holder"]] if o["holder"] else [])
        for at, x in inner.items():
            lic = x.get("License", "")
            why = [licence_doubt(lic)] if lic else ["no licence field"]
            if x.get("License_restricts_use") == "yes" or x.get("License_is_FOSS") == "no":
                why.append("its DESCRIPTION says that the licence restricts use or is not free")
            why += ["the file %s is not in the package" % f for f in re.findall(r"file (\S+)", lic)
                    if "%s/%s" % (at, f) not in o["files"]]
            why = "; ".join(w for w in why if w)
            if why:
                name = d["Package"] + ("" if at == root else " (the copy of %s in it)" % x["Package"])
                doubts[(name, lic, why)].add(s)
                texts[name] = "License: %s\n\n%s" % (lic, "\n\n".join(
                    "== %s\n%s" % y for y in sorted(o["texts"].items()) if y[0].rpartition("/")[0] == at))

    for s, recs in chan.items():
        have = {r["name"] for r, _ in recs.values()} | set(a.outside.split(","))
        for fn, (r, _) in recs.items():
            gone = sorted({dep_name(x) for x in r["depends"]} - have)
            if gone:
                F.refuse("depends", "%s/%s needs what the channel does not have: %s" % (s, fn, ", ".join(gone)))
    for old in a.earlier:
        if not any(os.path.exists(os.path.join(old, s, "repodata.json")) for s in chan):
            F.refuse("earlier", "%s holds no repodata.json of these platforms: nothing was compared" % old)
            continue
        for s, recs in chan.items():
            p = os.path.join(old, s, "repodata.json")
            try:
                before = read_repodata(p, [])
            except FileNotFoundError:
                print("%-14s compared with the earlier copy: nothing, it has no such platform" % s)
                continue
            except WRONG as e:
                F.refuse("earlier", "%s cannot be read: %s %s" % (p, type(e).__name__, e))
                continue
            print("%-14s compared with the earlier copy: %d names of its %d" % (s, len(set(before) & set(recs)), len(before)))
            for fn in sorted(set(before) & set(recs)):
                if before[fn]["sha256"] != recs[fn][0]["sha256"]:
                    F.refuse("two-contents", "%s/%s had another sha256 in %s" % (s, fn, old))

    for (pkg, p), parts in sorted(places.items()):
        F.note("place", "%s: %s holds %s%s (%s)" % (pkg, min(parts), p, " (and %d more places)" % (len(parts) - 1)
               if len(parts) > 1 else "", " ".join(sorted(set().union(*parts.values())))))
    for x, n in sorted(holders.items()):
        F.note("names-us", "%d files have r-zig's own licence, with the line: %s" % (n, x))
    for (pkg, lic, why), ss in sorted(doubts.items(), key=lambda x: (x[0][2], x[0][0].lower())):
        F.note("licence", "%s: %s: %s (%s)" % (pkg, lic, why, " ".join(sorted(ss))))
    if a.licences:
        os.makedirs(a.licences, exist_ok=True)
        for pkg, t in texts.items():
            with open(os.path.join(a.licences, pkg + ".txt"), "w", encoding="utf-8", newline="\n") as f:
                f.write(t)
    for s in chan:
        print("%-14s %5d files %10s" % (s, len(chan[s]), mb(total[s])))
    n = sum(total.values())
    print("%-14s %5d files %10s of %s (%.0f%%), build line %s"
          % ("all", sum(map(len, chan.values())), mb(n), mb(a.quota), 100 * n / a.quota, line))
    if n > a.quota:
        F.refuse("quota", "%s is over the quota of %s" % (mb(n), mb(a.quota)))


# ---- the web --------------------------------------------------------------

def get(url, whole=True):
    """(status, bytes) of a GET; redirects are followed. Three tries when the
    server is busy or the network fails. whole=False: nothing is read, and the
    length that the server names stands for the bytes."""
    for last in (False, False, True):
        try:
            with urllib.request.urlopen(urllib.request.Request(url, headers={"User-Agent": AGENT}), timeout=60) as r:
                return r.status, r.read() if whole else int(r.headers.get("content-length") or 0)
        except urllib.error.HTTPError as e:
            e.close()
            if last or e.code not in (429, 500, 502, 503, 504):
                return e.code, b""
        except (OSError, http.client.HTTPException) as e:          # the second: an answer that was cut off
            if last:
                return "no whole answer (%s)" % (str(e) or type(e).__name__), b""
        time.sleep(1)


def urls(F, a):
    """The given addresses without a last slash; https, or this machine for a test."""
    for k in ("files_url", "conda_url", "site_url", "r_channel"):
        u = getattr(a, k, None)
        if not u:
            continue
        setattr(a, k, u.rstrip("/"))
        p = urlsplit(u)
        if p.scheme == "http" and p.hostname == "127.0.0.1":
            print("note: --%s is this machine: a test, not a channel" % k.replace("_", "-"))
        elif p.scheme != "https" or not p.hostname or "@" in p.netloc or p.query or p.fragment \
                or not re.fullmatch(r"[\w.:/~%+-]+", u) or places_in(u.lower().encode(), True):
            F.refuse("url", "--%s is not a public https address" % k.replace("_", "-"))
    a.conda_url = a.conda_url or a.files_url
    return not F.refused


def live(F, a, s):
    url = "%s/%s/repodata.json" % (a.conda_url, s)
    code, data = get(url)
    if code == 404:
        return {}
    try:
        if code != 200:
            raise ValueError("got %s" % code)
        return sound(rows_of(json.loads(data)))
    except WRONG as e:
        F.refuse("live", "%s cannot be read, so nothing can be said about it: %s %s" % (url, type(e).__name__, e))


def live_sources(F, url):
    """The sources.tsv at the address that notices name, or None."""
    code, data = get(url + "/sources.tsv")
    try:
        if code != 200:
            raise ValueError("got %s" % code)
        return names_of_sources(data)
    except WRONG as e:
        F.refuse("sources", "%s/sources.tsv cannot be read: %s %s. The sources go there first (compat/sources.py)"
                 % (url, type(e).__name__, e))


def plan(F, a):
    if not urls(F, a):
        return
    chan = load(F, a)
    p = urlsplit(a.files_url)
    command = a.upload or ("pixi upload prefix --channel " + p.path.strip("/") if p.hostname == "prefix.dev" else "")
    if not command:
        F.refuse("upload", "no upload command is known for %s: give --upload" % p.hostname)
    add, size, places = {}, 0, {}
    for s in list(chan) + ["noarch"]:
        there = live(F, a, s)
        if there is None:
            continue
        size += sum(r["size"] for r in there.values())
        recs, add[s] = chan.get(s, {}), []
        for fn, (r, _) in recs.items():
            path = os.path.join(a.dir, s, fn)
            try:
                with open(path, "rb") as f:
                    raw = f.read()
                sha = hashlib.sha256(raw).hexdigest()
            except OSError:
                sha = None
            if sha != r["sha256"]:
                F.refuse("sha256", "%s/%s is not the file of the index, or not there: run check" % (s, fn))
            elif fn not in there:
                add[s].append(fn)
                size += r["size"]
                i = notices.inside_of(raw)
                if not i or not i.copies:
                    F.refuse("sources", "%s/%s does not say where its sources are: run check" % (s, fn))
                    continue
                if i.copies not in places:
                    places[i.copies] = live_sources(F, i.copies)
                if places[i.copies] is not None and (gone := without_source(i, places[i.copies])):
                    F.refuse("sources", "%s/%s: not yet at %s: %s" % (s, fn, i.copies, gone))
            elif there[fn]["sha256"] != sha:
                F.refuse("taken", "%s/%s is in the live channel with another sha256: a name keeps its content; "
                         "give the new file a higher build number" % (s, fn))
        if recs or there:
            print("%-14s to add %5d (%s), there already %d, only in the live channel %d"
                  % (s, len(add[s]), mb(sum(recs[fn][0]["size"] for fn in add[s])),
                     len(set(there) & set(recs)), len(set(there) - set(recs))))
    if any(c == "live" for c, _ in F.refused):
        return
    print("the channel after the upload: %s of %s (%.0f%%)" % (mb(size), mb(a.quota), 100 * size / a.quota))
    if size > a.quota:
        F.refuse("quota", "%s after the upload is over the quota of %s" % (mb(size), mb(a.quota)))
    if F.refused:
        return
    os.makedirs(a.out, exist_ok=True)
    cmds = []
    for s, fns in add.items():
        lst = os.path.join(os.path.abspath(a.out), "upload-%s.txt" % s)
        if os.path.exists(lst):
            os.remove(lst)                             # an earlier plan's
        if fns:
            with open(lst, "w", encoding="utf-8", newline="\n") as f:
                f.write("".join("%s/%s\n" % (s, fn) for fn in fns))
            cmds.append("xargs -n 40 %s < %s" % (command.replace("{subdir}", s), shlex.quote(lst)))
    if not cmds:
        print("\nnothing to upload")
        return
    print("\nTo upload, when check refuses nothing (nothing was sent by this program). A run that stops half way: run plan again, it lists the rest.\n")
    print("\n".join(["cd " + shlex.quote(os.path.abspath(a.dir))] + cmds))
    print("\nThen write and push the site (site), then verify.")


# ---- the site -------------------------------------------------------------

PAGE = """<!doctype html>
<html lang="en">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>R packages for r-zig</title>
<style>
:root { color-scheme: light dark; }
body { font: 1rem/1.5 system-ui, sans-serif; max-width: 46rem; margin: 2rem auto; padding: 0 1rem; }
pre { overflow-x: auto; padding: .75rem; border: 1px solid; border-radius: .25rem; }
table { border-collapse: collapse; } th, td { text-align: left; padding: .25rem 1rem .25rem 0; }
.wide { overflow-x: auto; }
</style>
</head>
<body>
<h1>R packages for r-zig</h1>
<p>Compiled R packages for <a href="@HOME@">r-zig</a>, the R built with Zig. The
packages are built from @FROM@ sources; this is not a CRAN service. The same
files serve R and conda clients such as pixi.</p>
<p>They are for R @SERIES@ of r-zig with the build line <code>@LINE@</code>. In R,
<code>tools:::.rzig_conda_line()</code> prints its build line: an R that prints
another one, or an error, cannot install from here.</p>
<h2>In R</h2>
<pre>options(repos = c(rzig = "@SITE@/r/@SUB@/@LINE@",
                  CRAN = "https://cloud.r-project.org"))
install.packages("@PKG@")</pre>
<p>Put your platform's address from the table in place of the first line's. A
package that is not here, or is newer on CRAN, is compiled from CRAN's source.
R checks the SHA256 of every file it takes from here.</p>
<div class="wide"><table>
<thead><tr><th>Platform</th><th>Packages</th><th>Size</th><th>Address for <code>repos</code></th></tr></thead>
<tbody>
@ROWS@
</tbody>
</table></div>
<h2>With pixi</h2>
<pre>[workspace]
channels = ["@CONDA@", "@RCHANNEL@", "conda-forge"]

[dependencies]
r-zig = "*"
"@CONDAPKG@" = "*"</pre>
<p>A package's conda name is <code>rz-cran-</code> (from Bioconductor:
<code>rz-bioc-</code>) and its name in lower case.</p>
<h2>Licences</h2>
<p>Each package keeps its own licence. A file here can be under another one as a
whole, because libraries are inside it: its conda record names that licence, and
the package says what is inside and has the texts:</p>
<pre>read.delim(system.file("rzig-notices", "INSIDE.tsv", package = "@PKG@"), comment.char = "#")</pre>
<p>The sources of all of it, the patches and the build scripts: @SOURCES@.</p>
</body>
</html>
"""


def site(F, a):
    if not urls(F, a):
        return
    chan = load(F, a)
    if os.path.isdir(a.out) and os.listdir(a.out):
        F.refuse("out", "%s is not empty" % a.out)
    if F.refused:
        return
    sources = set()
    for s in chan:
        try:
            with open(os.path.join(a.dir, "channel-info-%s.txt" % s), encoding="utf-8") as f:
                there = {x[9:].strip() for x in f if x.startswith("sources: ")}
        except OSError:
            there = set()
        if not there:
            F.refuse("sources", "channel-info-%s.txt does not say where the sources are" % s)
        sources |= there
    if F.refused:
        return
    out, rows, names = {".nojekyll": b""}, [], {}
    builds = {r["build"].rsplit("_", 1)[0] for recs in chan.values() for r, _ in recs.values()}
    m = re.fullmatch(r"r(\d)(\d+)a\d+", builds.pop()) if len(builds) == 1 else None
    if not m:
        F.refuse("build-line", "the files are not of one build line: run check")
        return
    for s, recs in chan.items():
        text = []
        # in the order of the channel's own index
        for row, r in sorted(((t, next(stanzas(t))[1]) for _, t in recs.values()), key=lambda x: x[1]["Package"]):
            fn = r["File"]
            text.append(re.sub(r"(?m)^File: .*$", lambda _: "File: %s/%s/%s" % (a.files_url, s, fn), row))
            names[r["Package"]] = recs[fn][0]["name"]
        data = ("\n\n".join(text) + "\n").encode()
        z = io.BytesIO()
        with gzip.GzipFile(filename="", mode="wb", compresslevel=9, fileobj=z, mtime=0) as g:
            g.write(data)
        at = "r/%s/%s" % (s, m[0])
        out[at + "/src/contrib/PACKAGES"], out[at + "/src/contrib/PACKAGES.gz"] = data, z.getvalue()
        rows.append("<tr><td>%s</td><td>%d</td><td>%.0f MB</td><td><code>%s/%s</code></td></tr>"
                    % (s, len(recs), sum(r["size"] for r, _ in recs.values()) / 1e6, html.escape(a.site_url), at))
    pkg = "tibble" if "tibble" in names else sorted(names)[0]
    page = PAGE.replace("@ROWS@", "\n".join(rows)).replace("@SOURCES@", ", ".join(
        '<a href="%s/sources.tsv">%s</a>' % (html.escape(x), html.escape(x)) for x in sorted(sources)))
    for k, v in {"HOME": a.home, "SERIES": "%s.%s" % m.group(1, 2), "LINE": m[0], "SITE": a.site_url,
                 "SUB": next(iter(chan)), "PKG": pkg, "CONDAPKG": names[pkg], "CONDA": a.conda_url,
                 "FROM": "CRAN's and Bioconductor's" if any(n.startswith("rz-bioc-") for n in names.values()) else "CRAN's",
                 "RCHANNEL": a.r_channel}.items():
        page = page.replace("@%s@" % k, html.escape(v))
    out["index.html"] = page.encode()
    words = own_words(a.private)
    ours = [a.files_url, a.conda_url, a.site_url, a.r_channel, a.home, *sources] + a.allow
    for n, data in out.items():
        found, places, _ = private_in(gzip.decompress(data) if n.endswith(".gz") else data, words, ours, True)
        for w in found + places:
            F.refuse("private", "%s would hold %s" % (n, w))
    if F.refused:
        return
    for n, data in out.items():
        p = os.path.join(a.out, n)
        os.makedirs(os.path.dirname(p), exist_ok=True)
        with open(p, "wb") as f:
            f.write(data)
    print("%s: %d files, %s, for %d platforms" % (a.out, len(out), mb(sum(map(len, out.values()))), len(chan)))
    p = urlsplit(a.site_url)
    if p.hostname.endswith(".github.io"):
        owner, repo = p.hostname.removesuffix(".github.io"), p.path.strip("/") or p.hostname
        q = shlex.quote(os.path.abspath(a.out) + "/")
        print("""
To publish (nothing was sent by this program), after the upload of the files,
in an empty directory; the repository's Pages source is its gh-pages branch:

git clone --depth 1 --branch gh-pages https://github.com/%s/%s.git pages
# the first time, with no gh-pages branch yet, instead:
#   git init -b gh-pages pages && git -C pages remote add origin https://github.com/%s/%s.git
# (--delete also takes away R's index of an older build line: leave it out to keep that one)
rsync -a --delete --exclude=.git %s pages/
git -C pages add -A
git -C pages commit -m "chore: R index"
git -C pages push origin gh-pages

Then verify, ten minutes later: Pages lets a copy live that long.""" % (owner, repo, owner, repo, q))
    else:
        print("\nTo publish: put the files of %s at %s" % (a.out, a.site_url))


# ---- verify ---------------------------------------------------------------

def there_too(F, url, i, places, answered):
    """Can the sources of a downloaded file be had? i: its notices; places: the
    sources.tsv by address, answered: what each of its files answers, both kept
    from file to file. Returns the address."""
    if not i or not i.copies:
        F.refuse("sources", "%s does not say where its sources are" % url)
        return []
    if i.copies not in places:
        places[i.copies] = live_sources(F, i.copies)
    have = places[i.copies]
    if have is None:
        return [i.copies]
    if gone := without_source(i, have):
        F.refuse("sources", "%s: not at %s: %s" % (url, i.copies, gone))

    def good(name, size):
        address = "%s/%s" % (i.copies, name)
        if address not in answered:
            answered[address] = get(address, whole=False)
        return answered[address][0] == 200 and size(answered[address][1])
    for r in (have[x] for x in sorted(notices.named(i) & set(have))):
        n = int(r["bytes"])
        if not good(r["file"], lambda x: x == n) and not good(r["tar"], lambda x: x > n):
            F.refuse("sources", "%s: neither %s (%d bytes) nor %s is at %s" % (url, r["file"], n, r["tar"], i.copies))
    return [i.copies]


def verify(F, a):
    if not urls(F, a):
        return
    words = own_words(a.private)
    ours = [a.files_url, a.conda_url, a.site_url, a.r_channel, a.home] + a.allow

    def text(path):
        url = "%s/%s" % (a.site_url, path)
        code, data = get(url)
        if code != 200:
            F.refuse("get", "%s: got %s" % (url, code))
            return None
        if a.site:
            try:
                with open(os.path.join(a.site, path), "rb") as f:
                    mine = f.read()
            except OSError as e:
                F.refuse("other-site", "%s cannot be compared with %s: %s" % (url, a.site, e.strerror))
                return data
            if mine != data:
                F.refuse("other-site", "%s is not the file in %s (a copy up to ten minutes old?)" % (url, a.site))
        return data

    def private(path, data):
        found, places, _ = private_in(data, words, ours, True)
        for w in found + places:
            F.refuse("private", "%s/%s holds %s" % (a.site_url, path, w))

    # pixi refuses a channel without this file, even when nothing is in it
    code = get(a.conda_url + "/noarch/repodata.json")[0]
    if code != 200:
        F.refuse("noarch", "%s/noarch/repodata.json: got %s: pixi cannot use the channel" % (a.conda_url, code))
    page = text("index.html")
    places, answered = {}, {}                          # for there_too()
    for s in a.subdirs or SUBDIRS:
        there = live(F, a, s)
        if there is None:
            continue
        line = a.line or line_of(r for r in there.values() if isinstance(r.get("build"), str))
        if not LINE.fullmatch(line):
            F.refuse("empty", "%s: conda's index has no file with a build line" % s)
            continue
        base = "r/%s/%s/src/contrib/PACKAGES" % (s, line)
        index, packed = text(base), text(base + ".gz")
        if index is None or packed is None:
            continue
        try:
            same = gzip.decompress(packed) == index
        except (OSError, EOFError, zlib.error):
            same = False
        if not same:
            F.refuse("packages-gz", "%s/%s.gz is not the text of PACKAGES" % (a.site_url, base))
        private(base, index)
        # R asks for this one first and would take a page of any kind for an index
        if get("%s/%s.rds" % (a.site_url, base))[0] == 200:
            F.refuse("rds", "%s/%s.rds answers, and this program writes none" % (a.site_url, base))
        rows, named = [], {}                           # named: conda name -> the files R's index has of it
        for _, r in stanzas(index.decode("utf-8", "replace")):
            url, fn = r.get("File", ""), r.get("File", "").rsplit("/", 1)[-1]
            if fn in there:
                named.setdefault(there[fn]["name"], []).append(fn)
            if url != "%s/%s/%s" % (a.files_url, s, fn):
                F.refuse("file-field", "%s: File: of %s is not in %s/%s" % (s, r.get("Package"), a.files_url, s))
            elif fn not in there:
                F.refuse("not-in-conda", "%s/%s is in R's index and not in conda's" % (s, fn))
            elif there[fn]["sha256"] != r.get("SHA256"):
                F.refuse("two-contents", "%s/%s has one sha256 in R's index and another in conda's" % (s, fn))
            else:
                rows.append((there[fn]["size"], url, r["SHA256"]))
        if not named:
            F.refuse("empty", "%s: R's index names no file of conda's" % s)
        for fn, r in sorted(there.items() if named else ()):
            if r["name"] not in named:
                F.refuse("not-in-r", "%s/%s is in conda's index, and R's has no file of this package" % (s, fn))
            elif fn not in named[r["name"]]:
                F.note("only-in-conda", "%s/%s: R's index has %s" % (s, fn, ", ".join(named[r["name"]])))
        rows.sort()
        todo = rows if a.all else rows[:a.sample]
        good = 0
        for size, url, sha in todo:
            code, data = get(url)
            if code != 200:
                F.refuse("get", "%s: got %s" % (url, code))
            elif hashlib.sha256(data).hexdigest() != sha:
                F.refuse("sha256", "%s does not have the sha256 of the indices" % url)
            else:
                good += 1
                ours += there_too(F, url, notices.inside_of(data), places, answered)
        print("%-14s R's index %d files, conda's %d; downloaded %d, right %d" % (s, len(rows), len(there), len(todo), good))
    private("index.html", page or b"")


# ---- the command line -----------------------------------------------------

def main(argv=None):
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    sub = ap.add_subparsers(dest="command", required=True)
    for name, fn in (("check", check), ("plan", plan), ("site", site), ("verify", verify)):
        p = sub.add_parser(name)
        p.set_defaults(run=fn)
        p.add_argument("--subdirs", type=lambda s: s.split(","), default=[])
        if name != "verify":
            p.add_argument("--dir", required=True)
        if name != "check":
            p.add_argument("--files-url", required=True)
            p.add_argument("--conda-url", default="")
        if name in ("site", "verify"):
            p.add_argument("--site-url", required=True)
            p.add_argument("--r-channel", default="https://prefix.dev/universe", help="the conda channel of r-zig itself")
            p.add_argument("--home", default="https://github.com/luciorq/r-zig-pixi", help="r-zig's page")
        if name in ("plan", "site"):
            p.add_argument("--out", required=True)
        if name in ("check", "plan"):
            p.add_argument("--quota", type=size_arg, default=size_arg("3GB"))
        if name != "plan":
            p.add_argument("--private", default="", help="a file of private words, one a line")
            p.add_argument("--allow", action="append", default=[])
    p = sub.choices["check"]
    p.add_argument("--sources", default="", help="the sources.tsv that compat/sources.py wrote")
    p.add_argument("--max-file", type=size_arg, default=size_arg("500MB"))
    p.add_argument("--line", default="")
    p.add_argument("--earlier", action="append", default=[])
    p.add_argument("--outside", default=OUTSIDE)
    p.add_argument("--licences", default="")
    p.add_argument("--jobs", type=int, default=4)
    sub.choices["plan"].add_argument("--upload", default="")
    p = sub.choices["verify"]
    p.add_argument("--site", default="")
    p.add_argument("--line", default="")
    p.add_argument("--sample", type=int, default=2)
    p.add_argument("--all", action="store_true")
    a = ap.parse_args(argv)
    F = Findings()
    a.run(F, a)
    print("\n%s: %d refused, %d to read" % (a.command, len(F.refused), len(F.read)))
    return 1 if F.refused else 0


if __name__ == "__main__":
    sys.exit(main())
