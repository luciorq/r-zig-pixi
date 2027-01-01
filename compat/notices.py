#!/usr/bin/env python3
"""What is inside a binary R package, under which licences, and whether the
whole may be passed on.

  python3 compat/notices.py --bin=DIR --cache=DIR [--manifest=FILE]
          [--out=DIR] [--subdir=linux-64] [--logs=DIR] [--environment=FILE]
          [--sources=FILE] [--sources-url=URL] [--commit=SHA]
          [--allow=PACKAGE=REASON] [PACKAGE ...]

channel.py uses this module for every package it packs. The command line
writes the same files into OUT/<Package>/ (default: notices/ in --bin), to
look at or to keep with the binaries: channel.py takes them from there. And
OUT/notices.tsv, one row a package; exit status 1 when a package is refused.

For each package:
  INSIDE.tsv     its head says what the whole may be passed on under, and
                 why. Then one row for each thing inside: what it is (kind),
                 name, version, licence (SPDX), the file it was taken from
                 with its sha256, the address and sha256 of its source, and
                 where its texts are
  LICENSES/      the texts, by thing. A text that is there already is not
                 written again: the rows name the one that is

  kind                       from
  package                    the CRAN tarball: its licence and notice files
                             with their paths, and the standard texts that
                             its License field names, from the R that built
  static library             a zig-* package on a link line of the build's
                             log, or added to it by its .pc file or by rzig
                             (ADDED): info/licenses/ and the recipe's source,
                             of the .conda that the environment or the
                             manifest names. Or an R package whose own static
                             library is linked
  bundled part               code of others inside one of these: R packages
                             and Rust crates the tarball brings, directories
                             with a licence of their own, files that name
                             another licence, and the parts of a library
                             that licences.tsv lists or that its source
                             files name. The notices that stand in source
                             files only, of a package or of a library, are
                             one text, in-source-files.txt: the binary has no
                             comments. Scripts and fonts that are installed
                             as they are. Or a program of r-zig's build tools
                             that the package has a copy of
  headers of an R package    LinkingTo, in the version of the same build
  compiler runtime           zig's compiler_rt and libc++, flang-rt, Rust's
                             standard library, r-zig's own link objects
  C library start files      glibc's (linux), mingw-w64's (Windows, with the
                             functions that it adds)
A package with no compiled code has the first kind, and the parts in its R
code and in what it installs as it is.

The licence of the whole is worked out by licences.py: its table says for
each licence what may stand over a whole that has a part under it. What all
parts allow is the answer; nothing in common is a refusal. With
--allow=PACKAGE=REASON such a package passes all the same, and its
INSIDE.tsv gives the reason. Refused without that way out: a licence that is
not in the table, a field or a text that nobody has read, a library without
a text, a source without an address, a compiled file or a library of which
the build's log does not show how it came about, an installed file that is not
in the tarball, a font without a row. Nothing is guessed:
licences.tsv holds what was read, and grows by a row.

--sources-url is where our own copies of the sources will be (sources.py makes
them), --commit the commit of r-zig whose scripts built the binaries (default:
what binary.R wrote into build-info.txt). INSIDE.tsv names both; without one of
them channel.py makes no channel for others.

--manifest says which zig-* package has which library; its default is the
copy of R's own that binary.R leaves in --bin (from build 21 on).
--cache holds every file by name: src/ the sources (not for binary.R's --src:
it keeps old versions, and binary.R takes one of each), <subdir>/ the .conda
files. What is not there is fetched (GET), and its sha256 is checked.

The same input gives the same bytes. Python 3.14 or newer, standard library
only. This is the project's reading of the licences, not legal advice.
"""
import argparse, fnmatch, hashlib, io, json, os, re, sys, tarfile, tomllib, urllib.request, zipfile
from compression import zstd
from types import SimpleNamespace

HERE = os.path.dirname(os.path.abspath(__file__))
if HERE not in sys.path:                          # python3 -I leaves it out
    sys.path.insert(0, HERE)
import licences as L
from licences import Unread, dcf

AGENT = "conda-channel-check/1"                   # prefix.dev answers 403 to Python's own
PROJECT = "https://github.com/luciorq/r-zig-pixi"
MANIFEST = "zig-libs-manifest.tsv"                # R's own, which binary.R copies


# ---- files ----------------------------------------------------------------

def sha256(data):
    return hashlib.sha256(data).hexdigest()


def rows_in(lines):
    """The rows of a tab-separated table with a head line; # begins a remark."""
    head, *rows = [x.rstrip("\r\n").split("\t") for x in lines if x.strip() and x[0] != "#"] or [[]]
    return [dict(zip(head, x + [""] * (len(head) - len(x)))) for x in rows]


def table(path):
    try:
        with open(path, encoding="utf-8") as f:
            return rows_in(f)
    except OSError as e:
        sys.exit("%s cannot be read: %s. compat/binary.R writes it beside its binaries" % (path, e.strerror))


class Cache:
    """Files by name below one directory. What is absent is fetched."""
    def __init__(self, root):
        self.root = root

    def get(self, sub, name, sha, urls):
        """Its bytes. sha: its sha256; None: nobody knows it."""
        path, why = os.path.join(self.root, sub, name), "no address is known"
        if os.path.exists(path):
            with open(path, "rb") as f:
                data = f.read()
            if sha and sha256(data) != sha:
                raise Unread("%s/%s in the cache has not the sha256 %s" % (sub, name, sha))
            return data
        for u in filter(None, urls):
            try:
                with urllib.request.urlopen(urllib.request.Request(u, headers={"User-Agent": AGENT}), timeout=120) as r:
                    data = r.read()
            except OSError as e:
                why = "%s: %s" % (u, e)
                continue
            if sha and sha256(data) != sha:
                why = "%s has another sha256" % u
                continue
            os.makedirs(os.path.dirname(path), exist_ok=True)
            with open(path + ".part", "wb") as f:
                f.write(data)
            os.replace(path + ".part", path)
            return data
        raise Unread("%s cannot be had: %s" % (name, why))


def tar_files(raw, want):
    """{path below the tarball's one directory: bytes}, where want(path)."""
    with tarfile.open(fileobj=io.BytesIO(raw)) as t:
        return {p: t.extractfile(m).read() for m in t if m.isreg() and want(p := m.name.removeprefix("./").split("/", 1)[-1])}


def name_of(path):
    """The last part of a path, of Windows or not."""
    return re.split(r"[/\\]", path)[-1]


def conda_files(raw, part, want):
    """{path: bytes} of a .conda's "info" or "pkg" archive, where want(path)."""
    out = {}
    with zipfile.ZipFile(io.BytesIO(raw)) as z:
        for n in z.namelist():
            if n.startswith(part + "-"):
                with tarfile.open(fileobj=io.BytesIO(zstd.decompress(z.read(n)))) as t:
                    out.update((m.name, t.extractfile(m).read()) for m in t if m.isreg() and want(m.name))
    return out


RECIPE = "info/recipe/rendered_recipe.yaml"


def texts_of(info):
    """The texts in a .conda's info/licenses/."""
    return {k[14:]: v for k, v in sorted(info.items()) if k.startswith("info/licenses/")}


def recipe_sources(info):
    """A recipe's sources, the package's own and those of the staged build that
    it is taken from: [(addresses, sha256)]. Read by lines: the block `source:`
    is a list of url (one, or a list), sha256 and others."""
    out = []
    for at, block in re.findall(r"(?ms)^(  |    )source:\n(.*?)(?=^\1\w|^ {0,3}\w|\Z)", info.get(RECIPE, b"").decode()):
        out += [(re.findall(r"(?m)^(?:url:|%s  -) (https?://\S+)" % at, x), m[1])
                for x in re.split(r"(?m)^%s- " % at, block) if (m := re.search(r"(?m)^ *sha256: ([0-9a-f]{64})", x))]
    return out


# What rzig adds to a link of its own accord, with no word in the log (its
# ziglibs.missingArchives and compiler.iconvArchive): known by a piece that
# the library leaves in the binary, unless another library has the same one or
# the package's own source (the second pattern; None: the piece itself).
ADDED = {
    "z": (rb"(?:de|in)flate [0-9.]+ Copyright [0-9-]+ [ -~]*Mark Adler", None),
    "bz2": (rb"bzip2-devel@sourceware\.org", None),
    "zstd": (rb"Operation made no progress over multiple calls, due to output buffer being full", None),
    "iconv": (rb"TCVN5712-1:1993", None),
    "pcre2-8": (rb"alpha\0lower\0upper\0alnum\0ascii\0blank\0cntrl\0digit\0graph\0print\0punct\0space\0word\0xdigit\0",
                rb"posix_names"),
    # the second and third word of crc64's table; the table of offsets of the decoder
    "lzma": (re.escape(b"".join(x.to_bytes(8, "little") for x in (0xB32E4CBE03A75F6F, 0xF4843657A840A05B))),
             rb"(?i)b32e4cbe03a75f6f"),
    "deflate": (re.escape(b"".join((b << 16 | e).to_bytes(4, "little") for b, e in
                                   zip((1, 2, 3, 4, 5, 7, 9, 13, 17, 25, 33, 49), (0, 0, 0, 0, 1, 1, 2, 2, 3, 3, 4, 4)))),
                rb"offset_decode_results")}


def members(data):
    """The names of the files in a static library (ar, in GNU's, BSD's and Windows' form)."""
    out, at, long = set(), 8, b""
    while at + 60 <= len(data):
        name, size = data[at:at + 16].rstrip(), int(data[at + 48:at + 58])
        body = data[at + 60:at + 60 + size]
        if name == b"//":
            long = body
        elif name.startswith(b"#1/"):
            out.add(body[:int(name[3:])].rstrip(b"\0"))
        elif re.fullmatch(rb"/\d+", name):
            out.add(re.split(rb"/?[\n\0]", long[int(name[1:]):], maxsplit=1)[0])
        elif name not in (b"/", b"/SYM64/"):
            out.add(name.rstrip(b"/"))
        at += 60 + size + size % 2
    return {name_of(x.decode("utf-8", "replace")) for x in out if not x.startswith(b"__.SYMDEF")}


class Library:
    """A zig-* package: its licence and texts, the sources of its recipe, the
    version of Rust that it names, its .pc files ({module: (-l names, modules it
    requires)}), the pieces of ADDED in its archives, the names of the object
    files in them, and the sha256 of every file."""
    def __init__(self, name, row, raw):
        info = conda_files(raw, "info", lambda p: p.startswith("info/licenses/") or p in ("info/index.json", RECIPE))
        self.name, self.row, self.licence = name, row, json.loads(info["info/index.json"]).get("license", "")
        self.texts, self.sources = texts_of(info), recipe_sources(info)
        self.rust = m[1].decode() if (m := re.search(rb"(?m)^ *RUST_VERSION: [\"']?([\d.]+)", info.get(RECIPE, b""))) else ""
        self.pc, self.holds, self.objects, self.hashes = {}, {k: set() for k in ADDED}, set(), set()
        for p, b in conda_files(raw, "pkg", lambda p: True).items():
            self.hashes.add(sha256(b))
            if p.endswith(".a"):
                self.objects |= members(b)
                for k, (t, _) in ADDED.items():
                    self.holds[k] |= {m[0] for m in re.finditer(t, b)}
            elif p.endswith(".pc"):
                get = lambda k: " ".join(re.findall(r"(?m)^%s(?:\.private)?:(.*)$" % k, b.decode("utf-8", "replace")))
                self.pc[p.rsplit("/", 1)[-1][:-3]] = (
                    re.findall(r"(?:^|\s)-l(\S+)", get("Libs")),
                    re.findall(r"[A-Za-z][\w.+-]*", re.sub(r"[<>=!]+\s*\S+", " ", get("Requires"))))


NOTICE = re.compile(
    r"(?i)(un)?licen[cs]es?([-_. ].*)?"
    r"|(copying|copyrights?|copyleft|notices?|authors|patents|credits|legal|third[-_ ]?party.*|acknowledge?ments?"
    r"|contributors)([-_. ].*)?"
    r"|.*[-_.](licen[cs]es?|copying|copyrights?|notices?)(\.\w+)?|(mackinnon|hdf5).*(licen[cs]e|copy).*")
NO_TEXT = re.compile(r"(?i)\.(r|rd|rmd|c|cc|cpp|h|hpp|hh|py|cmake|js|css|png|svg|json|ya?ml|sh|java|gz|pdf|rda|rds|in|xml)$")
PEOPLE = re.compile(r"(?i)(.*/)?(authors|contributors|credits|acknowledge?ments?|patents)([-_. ].*)?")     # names, no terms
CODE = re.compile(r"(?i).*\.(c|cc|cpp|cxx|c\+\+|h|hh|hpp|hxx|f|f9[05]|f03|f77|for|m|mm|inc|inl|ipp|tpp|tcc|rs|asm|s|y|l|cu|cl)")
COMPILED = ("src/", "inst/include/", "tools/")    # the code that can get into a compiled file
R_CODE = re.compile(r"(src/(.+/)?)?R/((unix|windows)/)?[^/]+\.[RrSsq]")
MAKE = re.compile(r"(?i)makevars([-_.].*)?|(gnu)?makefile([-_.].*)?")
ASIDE = re.compile(r"(?i)(tests|vignettes|man|data|build|docs?|\.[^/]+|inst/(tests?|docs?|tinytest|unitTests|examples?))/"
                   r"|(.*/)?\._")
HEADER = re.compile(r"(?i).*\.(h|hh|hpp|hxx|inc|inl|ipp|tpp|tcc)")
ASIDE_IN_CODE = re.compile(r"(?i).+/(tests?|docs?|examples?)/")
# Of the files that a package installs as they are: program text that can name a licence, and fonts
ASSET = re.compile(r"(?i).*\.(m?js|ts|css|s[ac]ss|less|html?|svg|lua|tex|sty|cls|py|java|map|xsl)")
FONT = re.compile(r"(?i).*\.(woff2?|[to]tf|ttc|eot|pf[ab])")
ENCODED = re.compile(rb"[A-Za-z0-9+/=]{200,}")    # a font or an image in a style sheet: its letters can spell a licence
# What R makes, in a package or in one inside it
OF_R = re.compile(r"((.*/)?library/[^/]+/)?((R|help|html|Meta)/.*|data/Rdata\.rd[bsx]|doc/index\.html|libs/(.*/)?symbols\.rds"
                  r"|INDEX|DESCRIPTION|NAMESPACE|MD5|SHA256)")
VIGNETTE = re.compile(r"((.*/)?library/[^/]+/)?doc/")
# A file that leaves its terms to another: "See file LICENSE". Boost's are known without
ELSEWHERE = re.compile(rb"(?:found in|[Ss]ee|in)[\s*/#]+(?:the[\s*/#]+)?(?:accompanying[\s*/#]+)?(?:file[\s*/#]+)?(LICEN[CS]E|COPYING)"
                       rb"(?![\w-]*_\d_0|[ \w]* BLOCK)")
NOT_THERE = "? a licence file that is not there"
NOT_SHIPPED = "? a licence file that the library does not ship"
ONLY_A_PATH = re.compile(rb"\s*(?:\.{0,2}[\w.-]*[/\\])+[\w.-]+\s*")
ARCHIVE = re.compile(r"(?i).*\.(tar(\.\w+)?|tgz)")


class Source:
    """An R package's source: its DESCRIPTION, its licence and notice files,
    the licences its code names ({licence: paths}) and the notices that stand
    in it ({text: paths}), what it has under a permissive licence that is only
    named (named, as code), the R packages and Rust crates in it, its make
    files, and the sha256 of every file. An archive below src/ is opened too;
    one below tools/ is only noted (built: names that a build's log must not
    have)."""
    def __init__(self, package):
        self.package, self.field, self.description, self.makes = package, "", {}, b""
        self.notices, self.code, self.heads, self.packages, self.crates, self.own, self.built = {}, {}, {}, [], {}, set(), []
        self.hashes, self.points, self.named, self.short = set(), {}, {}, {}

    def read(self, raw):
        with tarfile.open(fileobj=io.BytesIO(raw)) as t:
            self._read(t, "")
        # a link that was packed as its path: the text is there under its own name
        for k in [k for k, v in self.notices.items() if ONLY_A_PATH.fullmatch(v)]:
            if os.path.normpath(os.path.join(os.path.dirname(k), self.notices[k].decode().strip())) in self.notices:
                del self.notices[k]
        # a file that points to a licence file: it is in its directory or one above, or the package's own says more
        # than year and holder
        at = [(k.rsplit("/", 1)[0] + "/" if k.startswith(COMPILED) else "", name_of(k).upper()) for k, v in self.notices.items()
              if not PEOPLE.fullmatch(k) and (k.startswith(COMPILED) or L.text_licence(v) != "")]
        if lost := [x for x, file in self.points.items() if not any(x.startswith(d) and k.startswith(file) for d, k in at)]:
            self.code[NOT_THERE] = lost
        # a crate's texts are its own: only those of the crates that are compiled count
        inside = tuple(d + "/" for d, _ in self.crates.values()) or ("\0",)
        self.crate_notices = {k: v for k, v in sorted(self.notices.items()) if k.startswith(inside)}
        self.notices = {k: v for k, v in sorted(self.notices.items()) if not k.startswith(inside)}
        self.short = {k: v for k, v in sorted(self.short.items()) if not k.startswith(inside)}
        for d in (self.code, self.heads):
            both = {s: sorted(x for x in v if not x.startswith(inside)) for s, v in sorted(d.items())}
            d.clear()
            d.update((s, v) for s, v in both.items() if v)
        return self

    def _read(self, t, at):
        for m in t:
            rel = at + (m.name.removeprefix("./") if at else m.name.split("/", 1)[-1])
            name = rel.rsplit("/", 1)[-1]
            if not m.isreg():
                continue
            b = t.extractfile(m).read()
            self.hashes.add(sha256(b))
            if ASIDE.match(rel):
                continue
            compiled = rel.startswith(COMPILED)
            if ARCHIVE.fullmatch(name) and compiled and "/inst/" not in rel:
                if rel.startswith("tools/"):
                    self.built.append(re.sub(r"(?i)\.(tar(\.\w+)?|tgz)$", "", name))
                    continue
                try:
                    with tarfile.open(fileobj=io.BytesIO(b)) as inner:
                        self._read(inner, rel + "/")
                except tarfile.TarError as e:
                    raise Unread("%s of %s cannot be opened: %s" % (rel, self.package, e))
            elif name == "DESCRIPTION" and (compiled or "/" not in rel):
                d = dcf(b.decode("utf-8", "replace"))
                if "/" not in rel:
                    self.description = d
                elif "Package" in d and "License" in d:
                    self.packages.append((rel[:-12], d))
            elif name == "Cargo.toml" and "vendor/" in rel:
                c = tomllib.loads(b.decode("utf-8", "replace")).get("package", {})
                if isinstance(c.get("version"), str):
                    self.crates[c["name"], c["version"]] = rel[:-11], c
            elif (NOTICE.fullmatch(name) or re.search(r"(?i)(^|/)licen[cs]es?/[^/]+$", rel)) and not NO_TEXT.search(name):
                self.notices[rel] = b
            elif rel.startswith("src/") and MAKE.fullmatch(name):
                self.makes += b + b"\n"
            elif compiled and CODE.fullmatch(name) or R_CODE.fullmatch(rel):
                heads = L.conditions(b)
                if compiled and (m := ELSEWHERE.search(b)):
                    self.points[rel] = m[1].decode()[:5]
                self.brief(rel, b)
                for c in heads:
                    self.heads.setdefault(c, []).append(rel)
                for s in L.statements(b) | set(filter(None, map(L.text_licence, heads))):
                    self.code.setdefault(s, []).append(rel)
                self.own |= {k for k, (piece, code) in ADDED.items() if re.search(code or piece, b)}

    def brief(self, rel, b):
        """Notes a file that names a permissive licence without its terms, for credit()."""
        names, text = L.by_name(b)
        if names:
            self.short[rel] = names, text

    def credit(self, texts, into):
        """The notices of those files: for a licence that wants its notice passed on they go into heads, and the licences into
        `into` ({licence: paths}). Not for a file of which `texts` name each holder; nor for what is under the licence of the
        whole and names no holder, or asks for nothing. A file that points to a licence file has its row by that. BSD alone is
        the one that the whole is under; else that of three clauses, which has all that the one of two asks for."""
        have, own = " %s " % L.plain(L.words(texts)), [x for a in L.parse(self.field) for x in a]
        which = next((x for x in own if x.startswith("BSD-")), "BSD-3-Clause")
        for rel, (names, text) in sorted(self.short.items()):
            who = L.credits(text)
            if who and all(x and " %s " % x in have for x in who):
                continue
            names = [which if x == "BSD" else x for x in sorted(names)]
            asks = {x for x in names if not any(set(a) <= SILENT for a in L.parse(x))}
            other = {x for x in names if not any(L.covers(self.field, " AND ".join(a)) for a in L.parse(x))}
            if asks and (who or asks & other):
                self.heads.setdefault(text, []).append(rel)
            for x in names if rel not in self.points else ():
                if x in other or who and x in asks:
                    into.setdefault(x, []).append(rel)


def compiled_from(files, objects):
    """Of a library's source ({path: bytes}) the files that its object files
    were made from, and all that these include. An object file has the name of
    its source, often with that of the library or a directory before it
    (libx_la-a.o, sub_a.c.o). Of several files with the name all count, but for
    those of tests and examples when there is another."""
    by, base, main = {}, {}, lambda ps: [p for p in ps if not ASIDE_IN_CODE.match("x/" + p)] or ps
    for p in files:
        base.setdefault(p.rsplit("/", 1)[-1], []).append(p)
        if not HEADER.fullmatch(p):
            by.setdefault(p.rsplit("/", 1)[-1].rsplit(".", 1)[0], []).append(p)
    todo = []
    for o in objects:
        s = re.sub(r"\.(a?o|obj|lo)$", "", o)
        s = s.rsplit(".", 1)[0] if CODE.fullmatch(s) else s
        while s and s not in by:
            s = s[m.end():] if (m := re.search(r"[-_.]", s)) else ""
        todo += main(by.get(s, []))
    out = set()
    while todo:
        p = todo.pop()
        if p in out:
            continue
        out.add(p)
        for x in re.findall(rb"(?m)^[ \t]*#[ \t]*include[ \t]*[\"<]([^\">\n]+)[\">]", files[p]):
            x = x.decode("utf-8", "replace")
            beside = os.path.normpath(os.path.join(os.path.dirname(p), x))
            end = "/" + re.sub(r"^(\.\.?/)+", "", x)
            found = [beside] if beside in files else [q for q in base.get(name_of(x), ()) if ("/" + q).endswith(end)]
            near = lambda q: len(os.path.commonpath(["/" + p, "/" + q]))
            todo += [q for q in main(found) if near(q) == max(map(near, main(found)))]
    return out


# ---- a package ------------------------------------------------------------

def commands(log):
    """The words of each line of a build's log. A command that goes on in the next line ends in a backslash."""
    lines = iter(log.split("\n"))
    for line in lines:
        while line.endswith("\\"):
            line = line[:-1] + " " + next(lines, "")
        yield re.sub(r"[\"']", "", line).split()


def links(log):
    """Those of the commands that link a library or a program."""
    for w in commands(log):
        if "-o" in w[:-1] and "-c" not in w and "-E" not in w and not any("conftest" in x for x in w) and \
                re.search(r"(^|[/\\])(zig-(cc|cxx|fc)|gcc|g\+\+|clang(\+\+)?)(\.exe)?$", w[0]):
            yield w


def archives(log):
    """The static libraries that the log shows being made: by cargo, cmake or an archiver, and from object files only."""
    out = {"lib%s.a" % x.replace("-", "_") for x in re.findall(r"(?m)^\s*Compiling ([\w-]+) v\S+ \(", log)}
    for w in commands(log):
        if {"Linking", "static"} <= set(w):
            out.add(name_of(w[-1]))
        for i, x in enumerate(w[:-1]):
            if re.search(r"(^|[/\\])(zig-|gcc-|llvm-)?(ar|ranlib)(\.exe)?$", x):
                mine = [name_of(x) for x in w[i + 1:] if x.endswith(".a")]
                if len(mine) > 1 or mine and re.fullmatch("-?[a-zA-Z]*x[a-zA-Z]*", w[i + 1]):
                    raise Unread("its log has an archiver that takes code from %s" % mine[-1])
                out.update(mine)
    return out


def one_text(heads):
    """Notices that stand in source files, {text: paths}, as one text."""
    return b"\n".join(sorted(b"==== %s%s\n\n%s\n" % (
        rels[0].encode(), b", and %d files more" % (len(rels) - 1) if len(rels) > 1 else b"", text) for text, rels in heads.items()))


# Names on a link line, in lower case, that are no library of ours: of the C and C++ runtimes, R's own, and the system's
SYSTEM = set("""m c dl pthread rt util resolv nsl crypt gcc gcc_s stdc++ c++ c++abi unwind r rblas rlapack rgraphapp riconv
    omp gomp atomic system objc kernel32 user32 gdi32 gdiplus advapi32 shell32 shlwapi ole32 oleaut32 uuid ws2_32 wsock32
    mswsock winmm wininet winhttp wldap32 crypt32 bcrypt ncrypt secur32 iphlpapi psapi dbghelp userenv version normaliz
    rpcrt4 comctl32 comdlg32 imm32 msimg32 dwrite d2d1 windowscodecs usp10 opengl32 glu32 setupapi ntdll synchronization
    mingw32 mingwex moldname msvcrt ucrt ssp quadmath odbc32 odbccp32 winspool runtimeobject pdh powrprof propsys credui
    netapi32 urlmon rstrtmgr""".split())
FORTRAN = {"flang_rt.runtime", "FortranRuntime", "FortranDecimal"}
RECOMMENDED = set("""KernSmooth MASS Matrix boot class cluster codetools foreign lattice mgcv nlme nnet rpart spatial
    survival""".split())
# Licences that do not ask for their text beside a binary
SILENT = {"BSL-1.0", "CC0-1.0", "Unlicense", "0BSD", "MIT-0", "WTFPL", "LicenseRef-Unlimited", "LicenseRef-Public-Domain"}
HEAD = "kind name version licence file file_sha256 source source_sha256 texts".split()
# Lines of INSIDE.tsv's head that are read back
WHOLE, ITS_TEXT, ALLOWED = "licence of the whole: ", "its text: ", "let through by hand: "
REFUSED, FROM = "REFUSED: ", "Made from: "
NONE = "it has no notices"
COPIES, AT_COMMIT, RECIPES = "Copies of the sources: ", "r-zig's build scripts: commit ", "at: "
COMMIT = re.compile("[0-9a-f]{40}")
OF_COMPILERS = ("compiler runtime", "C library start files")      # these have no say in the licence of the whole
NOT_LINKED = " (not linked)"


def inside(data):
    """An INSIDE.tsv, read back: what its head says, and its rows by column."""
    lines = data.decode("utf-8", "replace").split("\n")
    get = lambda what: [x.partition(what)[2] for x in lines if x.startswith("# " + what)]
    one = lambda what: (get(what) or [""])[0]
    return SimpleNamespace(
        platform=(re.findall(r"(?m)^# What is in this binary of .* \(([\w-]+)\), and under", "\n".join(lines[:1])) or [""])[0],
        licence=one(WHOLE), its_text=one(ITS_TEXT).split(), allowed=one(ALLOWED), refused=get(REFUSED), made_from=one(FROM),
        copies=one(COPIES), commit=one(AT_COMMIT), recipes=one(RECIPES).removesuffix("/<file>"),
        rows=rows_in(lines))


def inside_of(raw):
    """The INSIDE.tsv of a packed .conda, or None."""
    at = "info/licenses/INSIDE.tsv"
    data = conda_files(raw, "info", lambda p: p == at).get(at)
    return inside(data) if data else None


def named(i):
    """What a list of sources (sources.py) has to have for these notices: the
    sha256 of each source and of each .conda, whose recipe it is, and the commit."""
    return ({r["source_sha256"] for r in i.rows} | {r["file_sha256"] for r in i.rows if r["file"].endswith(".conda")} | {i.commit}) - {""}


def whole_of(i):
    """The licence of the whole, worked out again from the rows; Conflict or Unread when there is none."""
    things = [(r["name"], r["licence"]) for r in i.rows if r["kind"] not in OF_COMPILERS and not r["name"].endswith(NOT_LINKED)]
    if not things:
        raise Unread("its INSIDE.tsv names nothing")
    try:
        return L.whole(things)[0]
    except L.Conflict:
        if not i.allowed:
            raise
        return L.together([x for _, x in things])


class Notices:
    """What is known of one package. files: {path: bytes}, to be put into the
    package and into the .conda; licence: of the whole; refused: why not.
    made_from: the binary's file name and sha256."""
    def __init__(self, package, version, made_from):
        self.package, self.version, self.made_from, self.rows, self.files = package, version, made_from, [], {}
        self.licence, self.refused, self.why, self.its_text, self.allowed, self._texts = "", [], [], [], "", {}

    def __enter__(self):
        pass

    def __exit__(self, kind, e, _):
        """`with n:` keeps what cannot be read for the list of refusals, and goes on."""
        if isinstance(e, Unread) and str(e) not in self.refused:
            self.refused.append(str(e))
        return isinstance(e, Unread)

    def text(self, thing, rel, data):
        """Puts a text below LICENSES/, unless the same one is there; its path.
        A path leaves no directory, has no character that a file system or the
        list of texts cannot have, and differs from others in more than case."""
        if ONLY_A_PATH.fullmatch(data):
            raise Unread("%s/%s is no text, only the path %s. Write a row into licences.tsv that brings the text: file, %s, %s"
                         % (thing, rel, data.decode().strip(), thing, rel))
        if data not in self._texts:
            path = re.sub(r"(?a)[^\w./+()@=,~-]", "_", "LICENSES/%s/%s" % (thing, rel))
            path = re.sub(r"(?<=/)\.{0,2}(?=/)", "_", path)
            while path.lower() in map(str.lower, self.files):
                path += "_"
            self._texts[data], self.files[path] = path, data
        return self._texts[data]

    def add(self, kind, name, version, licence, file, source, texts):
        """file and source are pairs: a name or an address, and its sha256."""
        self.rows.append((kind, name, version, licence, *file, *source, " ".join(sorted(set(texts)))))

    def finish(self, subdir, channel, built_by, copies, commit, others=()):
        """others: {file: its address} of the .conda files that are not in the channel."""
        say = [v for k, v in L.SAY.items() if any(k in re.split(r"[\s()]+", r[3]) for r in self.rows)]
        head = ["What is in this binary of %s %s (%s), and under which licences." % (self.package, self.version, subdir),
                WHOLE + (self.licence or "none; it cannot be passed on")]
        head += [ITS_TEXT + " ".join(self.its_text)] if self.its_text else []
        head += self.why + ([ALLOWED + self.allowed] if self.allowed else []) + [REFUSED + x for x in self.refused]
        head += say + [
            "",
            "A row names a thing inside, the file it was taken from, the address of its source, and its",
            "texts, beside this file. The sources are unchanged. The patches to a zig-* library or to flang-rt,",
            "and the commands that built it, are in info/recipe/ of its file,",
            RECIPES + "%s/%s/<file>" % (channel, subdir),
            *("but %s: %s" % (x, dict(others)[x]) for x in sorted({r[4] for r in self.rows} & set(others))),
            "Built by compat/binary.R of %s, with %s." % (PROJECT, built_by)]
        head += [AT_COMMIT + commit] if commit else []
        head += [COPIES + copies, "The file sources.tsv there says which file has what: a source by its sha256 below, the recipe of a",
                 ".conda by the .conda's sha256, r-zig's build scripts by the commit."] if copies else []
        head += [FROM + "%s, sha256 %s" % self.made_from]
        lines = ["# " + x if x else "#" for x in head] + ["\t".join(HEAD)]
        lines += ["\t".join(re.sub(r"[\t\n\r]+", " ", x) for x in r) for r in self.rows]
        self.files["INSIDE.tsv"] = ("\n".join(lines) + "\n").encode()
        self.files = dict(sorted(self.files.items()))
        return self


def load(root, package, made_from):
    """The notices that the command line wrote into ROOT/<Package>/, when they
    are for this binary: INSIDE.tsv and the texts that it names."""
    n = Notices(package, "", made_from)

    def read(rel):
        with open(os.path.join(root, package, *rel.split("/")), "rb") as f:
            n.files[rel] = f.read()
    try:
        read("INSIDE.tsv")
        i = inside(n.files["INSIDE.tsv"])
        if i.made_from != "%s, sha256 %s" % made_from:
            raise OSError("they are for another binary")
        n.licence, n.allowed, n.refused = i.licence, i.allowed, i.refused
        for rel in sorted({t for r in i.rows for t in r["texts"].split()} | set(i.its_text)):
            read(rel)
    except OSError as e:
        n.refused = [NONE + " made from %s, sha256 %s: %s" % (*made_from, e.strerror or e)]
    return n


def commit_of(bin):
    """The commit that binary.R wrote into build-info.txt, or ""."""
    try:
        with open(os.path.join(bin, "build-info.txt"), encoding="utf-8", errors="replace") as f:
            return next((m[1] for x in f if (m := re.fullmatch(r"commit: (%s)\s*" % COMMIT.pattern, x))), "")
    except OSError:
        return ""


def also_at(url):
    """Where CRAN has the file when the next version has come."""
    return re.sub(r"(//[^/]+/src/contrib/)([^/_]+)(_[^/]+)$", r"\1Archive/\2/\2\3", url)


def source_name(url, sha):
    """A source's name in the cache: an R package's own, others with the
    begin of their sha256, since "v1.2.tar.gz" is the name of many."""
    name = url.rsplit("/", 1)[-1]
    return name if re.search(r"/src/contrib/(Archive/[^/]+/)?[^/_]+_[^/]+\.tar\.gz$", url) else "%s-%s" % (sha[:16], name)


class Build:
    """An output directory of binary.R, with what else has to be known."""
    def __init__(self, bin, manifest, cache, subdir, logs="", environment="", sources="", allow=(), copies="", commit="", read=""):
        self.bin, self.cache, self.subdir, self.allow, self.copies = bin, Cache(cache), subdir, dict(allow), copies
        self.commit = commit or commit_of(bin)
        self.logs = logs or os.path.join(bin, "logs")
        self.rows = {r["package"]: r for r in table(os.path.join(bin, "binaries.tsv"))}
        self.addresses = {(r["package"], r["version"]): r for r in table(sources or os.path.join(bin, "sources.tsv"))}
        self.environment = {r["package"]: r for r in table(environment or os.path.join(bin, "environment.tsv"))}
        self.channel, self.libs, self.lib_of, self.pc_of = "https://prefix.dev/universe", {}, {}, {}
        with open(manifest, encoding="utf-8") as f:
            for c in (x.rstrip("\r\n").split("\t") for x in f):
                if c[0] == "#rzlibs-manifest":
                    self.channel = c[4]
                    if c[2] != subdir:
                        sys.exit("%s is for %s, not for %s" % (manifest, c[2], subdir))
                elif c[0] == "pkg":
                    self.libs[c[1]] = dict(zip(("name", "version", "build", "file", "sha256"), c[1:]))
                elif c[0] in ("lib", "pc"):
                    (self.lib_of if c[0] == "lib" else self.pc_of).setdefault(c[1], c[2])
        self.known = {"text": {}, "file": {}, "part": {}, "made": {}}      # licences.tsv: {kind: {in: rows}}
        for r in table(read or os.path.join(HERE, "licences.tsv")):
            self.known[r["kind"]].setdefault(r["in"], []).append(r)
        self._seen = {}

    def _once(self, key, make):
        if key not in self._seen:
            self._seen[key] = make()
        return self._seen[key]

    # -- where things are from

    def conda(self, name):
        """(the file's name and sha256, its bytes) of a package of the environment."""
        r = self.environment.get(name)
        if not r:
            raise Unread("environment.tsv names no %s" % name)
        sub = "noarch" if re.search(r"/noarch/[^/]+$", r["url"]) else self.subdir
        urls = [r["url"] if r["url"].startswith("https:") else "", "%s/%s/%s" % (self.channel, sub, r["file"])]
        return (r["file"], r["sha256"]), self._once(("conda", name), lambda: self.cache.get(sub, r["file"], r["sha256"], urls))

    def r(self):
        """What r-zig-base has: R's licence texts and its table of them, zig's texts, version and source, r-zig's own text,
        and the objects that rzig adds to links."""
        def make():
            file, raw = self.conda("r-zig-base")
            pkg = conda_files(raw, "pkg", lambda p: "/R/share/licenses/" in p or re.search(r"/bin/toolchain/[^/]+\.o$", p))
            texts = {name_of(k): v for k, v in pkg.items() if "/licenses/" in k}
            info = conda_files(raw, "info", lambda p: "/licenses/zig/" in p or p.endswith("/licenses/r-zig/LICENSE"))
            zig = {k.split("/licenses/zig/", 1)[1]: v for k, v in info.items() if "/licenses/zig/" in k}
            p = dcf(zig.get("PROVENANCE.txt", b"").decode())
            return SimpleNamespace(
                file=file, texts=texts, table=L.r_table(texts["license.db"].decode()), zig=zig, version=p.get("zig-version", ""),
                source=tuple((p.get("zig-source", "") + " sha256:").split(" sha256:")[:2]),
                own=next((v for k, v in info.items() if k.endswith("/r-zig/LICENSE")), b""),
                objects=sorted(name_of(k) for k in pkg if k.endswith(".o")))
        return self._once("r", make)

    def mingw(self):
        """The notices that stand in the source files of mingw-w64's library only (winpthreads, gdtoa, getopt and others),
        from zig's source: zig has no file with them."""
        def make():
            url, sha = self.r().source
            heads, at = {}, "lib/libc/mingw/"
            for k, b in sorted(tar_files(self.library_source([url], sha), lambda p: p.startswith(at) and CODE.fullmatch(p)).items()):
                for c in L.conditions(b):
                    heads.setdefault(c, []).append(k.removeprefix(at))
            return one_text(heads)
        return self._once("mingw", make)

    def tools(self):
        """r-zig's programs for Windows, of which a package can have a copy (zip of zip.exe): {sha256: (its record in SOURCES,
        what is shipped beside it: licences, r-zig's patches, a word on what was altered)}."""
        def make():
            _, raw = self.conda("r-zig-build-tools")
            got, out = conda_files(raw, "pkg", lambda p: re.search(r"/toolchain/usr/(SOURCES$|LICENSES/)", p)), {}
            for record in next((v for k, v in got.items() if k.endswith("/SOURCES")), b"").decode().split("\n\n"):
                d = dcf(record)
                at = "/LICENSES/%s/" % d.get("package")
                texts = {k.split(at, 1)[1]: v for k, v in sorted(got.items()) if at in k}
                out.update((x, (d, texts)) for x in re.findall(r"(?m)^file: .* ([0-9a-f]{64})$", record))
            return out
        return self._once("tools", make) if "r-zig-build-tools" in self.environment else {}

    def library(self, name):
        """A zig-* package: the one of the environment, which was linked; else
        (rzig fetched it) the manifest's."""
        row = self.environment.get(name) or self.libs[name]
        urls = [x for x in (row.get("url", ""), "%s/%s/%s" % (self.channel, self.subdir, row["file"])) if x.startswith("https:")]
        return self._once(("lib", name), lambda: Library(name, row, self.cache.get(self.subdir, row["file"], row["sha256"], urls)))

    def source(self, package):
        """A package's tarball, in the version of this build."""
        def make():
            s = self.addresses.get((package, self.rows[package]["version"])) if package in self.rows else None
            if not s or not s["url"] or not s["sha256"]:
                raise Unread("no address and sha256 is known for the source of %s" % package)
            f = "%s_%s.tar.gz" % (package, s["version"])
            out = Source(package).read(self.cache.get("src", f, s["sha256"], [s["url"], also_at(s["url"])]))
            out.version, out.file, out.address = s["version"], (f, s["sha256"]), (s["url"], s["sha256"])
            out.field = self.field(out, out.description)
            out.credit(b"\n".join(out.notices.values()), out.named)
            return out
        return self._once(("source", package), make)

    def recommended(self, name):
        """One of R's recommended packages: as installed, in r-zig-recommended.
        Its source is R's own tarball."""
        def make():
            (file, raw), at = self.conda("r-zig-recommended"), "/library/%s/" % name
            got = {k.split(at, 1)[1]: v for k, v in conda_files(raw, "pkg", lambda p: at in p).items()
                   if k.endswith("/DESCRIPTION") or NOTICE.fullmatch(k.rsplit("/", 1)[-1])}
            out = Source(name)
            out.description = dcf(got.pop("DESCRIPTION").decode("utf-8", "replace"))
            out.notices, out.version, out.file = dict(sorted(got.items())), out.description["Version"], file
            recipe = recipe_sources(conda_files(raw, "info", lambda p: p == RECIPE))
            out.address = next(((u[0], s) for u, s in recipe if u and re.search(r"/R-[\d.]+\.tar\.\w+$", u[0])), None)
            if not out.address:
                raise Unread("the recipe in %s does not name R's source" % file[0])
            out.field = self.field(out, out.description)
            return out
        return self._once(("recommended", name), make)

    def library_source(self, urls, sha):
        """A source of a recipe, by its address and sha256."""
        return self.cache.get("src", source_name(urls[0], sha), sha, urls)

    def part_rows(self, lib):
        """licences.tsv's rows on the parts of a library: (row, the source's name, the paths in it)."""
        return [(r, *r["texts"].partition("!")[::2]) for r in self.known["part"].get(lib.name, ())
                if not r["when"] or fnmatch.fnmatchcase(self.subdir, r["when"])]

    def source_hashes(self, lib):
        """The sha256 of every file in a library's sources, without the crates."""
        def make():
            out = set()
            for urls, sha in lib.sources:
                if "//static.crates.io/" not in urls[0] and re.search(r"\.(tar\.\w+|tgz)$", urls[0]):
                    out |= {sha256(b) for b in tar_files(self.library_source(urls, sha), lambda p: True).values()}
            return out
        return self._once(("hashes", lib.name), make)

    def in_sources(self, lib):
        """What stands in the files that a library was compiled from, a Source for each tarball of its recipe: the licences that
        they name, beyond that of the library and of its part rows, and the notices that its texts do not have. Not for a crate,
        which has its texts, nor for a source that a part row names as a whole."""
        def make():
            out, at, files, shipped, rows = [], [], {}, L.words(b"\n".join(lib.texts.values())), self.part_rows(lib)
            out_of_it = lambda p: (self.file_row(lib.name, p, ()) or {"licence": ""})["licence"] == "-"
            for urls, sha in lib.sources:
                name = urls[0].rsplit("/", 1)[-1]
                if "//static.crates.io/" in urls[0] or name.startswith("rust-std-") or \
                        any(fnmatch.fnmatchcase(name, glob) and not paths for _, glob, paths in rows):
                    continue
                text = lambda p: not CODE.fullmatch(p) and NOTICE.fullmatch(name_of(p))
                try:
                    got = tar_files(self.library_source(urls, sha), lambda p: text(p) or CODE.fullmatch(p) and not out_of_it(p))
                except tarfile.TarError as e:
                    raise Unread("%s, a source of %s, cannot be opened: %s" % (name, lib.name, e))
                # the licence files of the source; shipped: by the library or by a part row
                mine = [p.rstrip("#") for _, glob, ps in rows if fnmatch.fnmatchcase(name, glob) for p in ps.split(",")]
                at.append({p: L.words(b) in shipped or any(fnmatch.fnmatchcase(p, x) for x in mine) for p, b in got.items() if text(p)})
                files.update(("%d/%s" % (len(out), p), b) for p, b in got.items() if not text(p))
                src = Source(lib.name)
                src.field = L.all_of([lib.licence, *(r["licence"] for r, *_ in rows if r["licence"] not in "-=")])
                src.file, src.address = (lib.row["file"], lib.row["sha256"]), (urls[0], sha)
                out.append(src)
            for p in sorted(compiled_from(files, lib.objects)):      # all at once: one can include the headers of another
                (i, rel), b = p.split("/", 1), files[p]
                src, names = out[int(i)], L.beyond(lib.licence, L.statements(b))
                if m := ELSEWHERE.search(b):                           # the nearest file of that name, in its directory or above
                    src.points[rel] = m[1].decode()[:5]
                    near = [k for k in at[int(i)] if name_of(k).upper().startswith(src.points[rel]) and rel.startswith(k[:-len(name_of(k))])]
                    near = [k for k in near if k.count("/") == max(x.count("/") for x in near)]
                    names |= set() if any(at[int(i)][k] for k in near) else {NOT_SHIPPED if near else NOT_THERE}
                said = {s: self.row_of(src, rel, (s,)) for s in names}
                said = {s: x or s for s, x in said.items() if x != ""}
                for s in said:
                    src.code.setdefault(s, []).append(rel)
                src.brief(rel, b)
                # x is s, or what a row says in its place
                other = any(x[0] != "?" and (not L.covers(src.field, x) if x == s else L.permissive(x.lstrip("+"))) for s, x in said.items())
                for c in dict.fromkeys(L.conditions(b) + (L.conditions(b, L.NOTICE) if other else [])):
                    if L.words(c) not in shipped:
                        src.heads.setdefault(c, []).append(rel)
            for src in out:
                src.credit(b"\n".join(lib.texts.values()), src.code)
            return out
        return self._once(("in sources", lib.name), make)

    # -- what a licence is

    def row_of(self, src, rel, when):
        """What licences.tsv says of a path of a package: a licence, "" when
        there is nothing to say, None without a row. when: the licence that the
        file names, or the libraries that are linked: some rows hold for one only."""
        r = self.file_row(src.package, rel, when)
        return r and r["licence"].strip("-")

    def file_row(self, package, rel, when):
        return next((r for r in self.known["file"].get(package, ())
                     if fnmatch.fnmatchcase(rel, r["what"]) and (not r["when"] or r["when"] in when)), None)

    def kept(self, r):
        """{name: bytes}: the texts that a row brings, from licences/ beside this file."""
        out = {}
        for x in filter(None, r["texts"].split(",")):
            with open(os.path.join(HERE, "licences", x), "rb") as f:
                out[x] = f.read()
        return out

    def read(self, src, rel, libs=(), field=""):
        """The licence in a notice file: by its path, or by its text, in
        licences.tsv; else what is known by heart. "" when it says nothing."""
        got, data = self.row_of(src, rel, libs), src.notices[rel]
        if got is None:
            key = L.text_key(data)
            row = self.known["text"].get(key)
            got = row[0]["licence"].strip("-") if row else L.text_licence(data) if key else ""
        if got is None:
            raise Unread("%s/%s has not been read. Read it, and write a row into licences.tsv: text, %s, what it is, "
                         "its licence (- when it says nothing)" % (src.package, rel, key))
        if not re.fullmatch(r"[AL]?GPL-\d\.\d", got):
            return got
        # The text of a GNU licence does not say whether later versions may be used: the field or the code does
        said = {x for e in (field or src.field, *src.code) if e and e[0] != "?" for a in L.parse(e) for x in a}
        return max((x for x in said if x.startswith(got[:-3]) and x.endswith("-or-later") and L.base(x) <= got),
                   default=got + "-only")

    def field(self, src, d, at=""):
        """The licence in a DESCRIPTION, of the package or of one inside it."""
        def own_file(name, expr):
            rel = next((x for x in (at + name, at + "inst/" + name) if x in src.notices), None)
            if not rel:
                raise Unread("%s/%s%s is not in the tarball" % (src.package, at, name))
            got = self.read(src, rel, field=expr).lstrip("+")
            if expr and (not got or L.covers(expr, got)):
                return expr
            if not got:
                raise Unread("%s/%s says nothing of a licence" % (src.package, rel))
            return got
        if d.get("License_restricts_use", "").lower() == "yes" or d.get("License_is_FOSS", "").lower() == "no":
            raise Unread("the DESCRIPTION of %s says that its licence restricts use, or is not free"
                         % (at.rstrip("/") or src.package))
        return L.field_licence(d.get("License", ""), self.r().table, own_file)

    def standard(self, n, expr, texts):
        """texts (paths of n.files), and the standard text of each licence in
        expr that is not among them. Of a choice, one has to be complete."""
        have, out, complete = {L.text_licence(n.files[t]) for t in texts}, list(texts), False
        rows = [r for t in texts for r in self.known["text"].get(L.text_key(n.files[t]), ()) if r["licence"] not in "-"]
        read = {L.base(x) for r in rows for a in L.parse(r["licence"].lstrip("+")) for x in a}
        for a in L.parse(expr):
            absent = []
            for b in dict.fromkeys(c for x in a for c in ([L.base(x), "GPL-3.0"] if L.base(x) == "LGPL-3.0" else [L.base(x)])):
                if b in have:
                    continue
                if data := self.text_of(b):
                    out.append(n.text("standard", b, data))
                elif b not in read and (b in L.WHOLE_TEXT or not texts and b not in SILENT):
                    absent.append(b)
            complete |= not absent
        if not complete:
            raise Unread("there is no text of %s" % ", ".join(absent))
        return out

    def text_of(self, licence):
        """A licence's standard text, from R's share/licenses or from licences/ beside this file."""
        r = self.r()
        name = next((name_of(x["File"]) for x in r.table if L.base(x["SPDX"]) == licence and "File" in x), "")
        own = os.path.join(HERE, "licences", licence + ".txt")
        if name not in r.texts and os.path.exists(own):
            with open(own, "rb") as f:
                return f.read()
        return r.texts.get(name)

    # -- what is inside

    def installs(self, package):
        """The names of the files that a package of this build installs."""
        def make():
            path = os.path.join(self.bin, self.rows[package]["file"])
            with zipfile.ZipFile(path) if path.endswith(".zip") else tarfile.open(path) as f:
                return {x.rsplit("/", 1)[-1] for x in (f.namelist() if path.endswith(".zip") else f.getnames())}
        return self._once(("installs", package), make)

    def made(self, src, what, log):
        """Does licences.tsv say, for a build with this log, that the package makes this file itself?"""
        return any(fnmatch.fnmatchcase(what, r["what"]) and r["when"] in log for r in self.known["made"].get(src.package, ()))

    def linked(self, src, log, objects):
        """(the zig-* packages in a package's compiled files, the R packages
        whose static libraries are, whether C++ was linked, whether Fortran,
        the names of the files that were linked). objects: the files' bytes."""
        named, others, cxx, fortran, done, built = set(), set(), False, False, set(), archives(log)

        def own(file, dirs):
            """Does the package make this library itself? The log shows it; or a make file names it (the archiver's line can be
            silent) and the log has objects that were compiled into the same directory; or somebody looked."""
            return file in built or self.made(src, file, log) or any(
                re.search(rb"(?<![\w./-])%s/%s\b" % (re.escape(d).encode(), re.escape(file).encode()), src.makes)
                and re.search(r"\s-o\s+(\./)?%s/\S+\.o\b" % re.escape(d), log) for d in dirs)
        # the libraries that the compiled files load name themselves in them
        loads = lambda l: any(re.search(rb"(?i)(?<![a-z0-9_])(lib)?%s([-.]?\d+)*\.(dll|so|dylib)" % re.escape(l.encode()), b)
                              for b in objects)
        for w in links(log):
            done.add(name_of(w[w.index("-o") + 1]).removesuffix(".exe"))
            cxx |= bool(re.search(r"(cxx|\+\+)(\.exe)?$", w[0])) or bool({"-lc++", "-lstdc++"} & set(w))
            # RcppParallel builds its own TBB; a package that links it names
            # RcppParallel's directory (or the build's) before zig-libs'
            tbb = any(re.match(r"(-Wl,)?-L(tbb/|.*RcppParallel/lib)", x) for x in w)
            # the directories of the package's own, and of other packages of this build: <library>/<package>/lib
            dirs = [re.sub(r"^\./|/+$", "", x[2:]) for x in w if re.match(r"-L(?!/|[A-Za-z]:)\w", x)]
            at = {p for x in w if x.startswith("-L") or x.endswith(".a") for p in re.split(r"[/\\]", x)
                  if p in self.rows and p != src.package}
            for i, x in enumerate(w):
                # a file with more words; rzig's own has objects only
                if re.match(r"@(?!rpath|(loader|executable)_path)", x) and not re.search(r"[/\\]\.rzig[^/\\]*[/\\]objects\.rsp$", x):
                    raise Unread("it links what %s lists, which its log does not show" % name_of(x))
                if x.endswith((".a", ".lib")):
                    *way, file = re.split(r"[/\\,]+", x)
                    if has := at & set(way):
                        others |= has
                    elif "zig-libs" in way and file in self.lib_of:
                        named.add(file[3:-2])
                    elif not own(file, ["/".join(way).removeprefix("./")]):
                        raise Unread("it links %s, which is in no zig-* package, and its log does not show that it makes it" % file)
                l = x[2:] if x.startswith("-l") and len(x) > 2 else w[i + 1] if x == "-l" and i + 1 < len(w) else ""
                file = "lib%s.a" % l
                fortran |= l in FORTRAN
                if not l or l in FORTRAN or file in built or l.lower() in SYSTEM or \
                        tbb and re.fullmatch("tbb(12|malloc|malloc_proxy)?", l):
                    continue
                if has := {p for p in at if file in self.installs(p)}:
                    others |= has
                elif any({l + ".dll", "lib%s.so" % l, "lib%s.dylib" % l} & self.installs(p) for p in at):
                    continue                 # loaded, not inside
                elif file in self.lib_of:
                    named.add(l)
                elif not own(file, dirs) and not loads(l):
                    raise Unread("it links -l%s, which is no zig-* library, none of the system's and none it builds itself" % l)
        if not done:
            raise Unread("it has compiled files, and no link line in %s.log" % src.package)
        libs, taken, todo = set(), set(), sorted(named)
        while todo:                          # as rzig: the library's own .pc file, and those that it requires
            l = todo.pop()
            if l in taken or "lib%s.a" % l not in self.lib_of:
                continue
            taken.add(l)
            lib = self.library(self.lib_of["lib%s.a" % l])
            libs.add(lib.name)
            pc = min(((len(v[0]), k) for k, v in lib.pc.items() if v[0][:1] == [l]), default=None)
            mods, seen = [pc[1]] if pc else [], set()
            while mods:
                m = mods.pop()
                if m not in seen and m in self.pc_of:
                    seen.add(m)
                    ls, requires = self.library(self.pc_of[m]).pc.get(m, ((), ()))
                    todo += ls
                    mods += requires
        for l in ADDED if self.subdir.startswith(("linux", "osx")) else ():
            owner = self.lib_of.get("lib%s.a" % l)
            if not owner or owner in libs or l in src.own:
                continue
            pieces = self.library(owner).holds[l]
            if not pieces:
                raise Unread("%s has nothing that lib%s.a is known by (ADDED)" % (owner, l))
            known = set().union(*(self.library(x).holds[l] for x in libs))
            if any(p in b for p in pieces - known for b in objects):
                libs.add(owner)
        return sorted(libs), sorted(others), cxx, fortran, done

    def of_package(self, package, files):
        """The notices of a package with these installed files ({path: bytes})."""
        row = self.rows[package]
        n = Notices(package, row["version"], (row["file"], row["sha256"]))
        with n:
            self._fill(n, package, files)
        by = self.environment.get("r-zig-base", {}).get("file", "an unknown r-zig")
        others = {r["file"]: r["url"] for r in self.environment.values()
                  if r["url"].startswith("https:") and not r["url"].startswith("%s/%s/" % (self.channel, self.subdir))}
        return n.finish(self.subdir, self.channel, by.removesuffix(".conda"), self.copies, self.commit, others)

    def _fill(self, n, package, files):
        src, things = self.source(package), []

        def part(name, version, licence, file, source, texts, kind="bundled part"):
            beside = licence[:1] == "+"      # a font, another program: it has no say in the licence of the whole
            if beside:
                name, licence = name + NOT_LINKED, licence[1:]
            with n:
                try:
                    L.parse(licence)
                    things.extend([] if beside else [(name, licence)])
                    texts = self.standard(n, licence, texts)
                except Unread as e:
                    raise Unread("%s: %s" % (name, e))
            n.add(kind, name, version, licence, file, source, texts)

        # how the compiled files of linux, macOS (for one and for several processors) and Windows begin
        linked = {k.removeprefix(package + "/"): b for k, b in files.items()
                  if b.startswith((b"\x7fELF", b"\xcf\xfa\xed\xfe", b"\xca\xfe\xba\xbe", b"MZ"))}
        static = {k.removeprefix(package + "/"): b for k, b in files.items() if k.endswith((".a", ".lib"))}
        compiled = linked or static          # StanHeaders has only a static library
        log, libs, others, cxx, fortran, done = "", [], [], False, False, None
        if compiled:
            with n:
                try:
                    with open(os.path.join(self.logs, package + ".log"), encoding="utf-8", errors="replace") as f:
                        log = f.read()
                except OSError:
                    raise Unread("there is no build log of it")
                if linked:
                    libs, others, cxx, fortran, done = self.linked(src, log, linked.values())
                done = (done or set()) | archives(log)
        heads = self._heads(n, src, (*COMPILED, "R/") if compiled else ("R/", "inst/include/"), libs)
        part(package, src.version, src.field, src.file, src.address,
             [n.text(package, k, v) for k, v in src.notices.items()] + heads, "package")
        for path, b in (linked | static).items() if done is not None else ():
            if name_of(path).removesuffix(".exe") not in done and not self.made(src, path, log):
                with n:
                    self._copy(n, src, path, b, part)
        if not compiled:                     # what is below src/ and tools/ is not in the binary
            own = self._named(src.description)
            self._parts(n, src, part, lambda rel: rel not in own and not rel.startswith(("src/", "tools/")), heads)
        else:
            self._inside(n, src, log, libs, heads, part)
            d = dcf(files[package + "/DESCRIPTION"].decode("utf-8", "replace"))
            for x in sorted(set(re.findall(r"([A-Za-z][\w.]*)\s*(?:\([^)]*\))?\s*(?:,|$)", d.get("LinkingTo", "")))):
                with n:
                    self._package(n, x, part, "headers of an R package", ("inst/include/",))
            for x in others:
                with n:
                    self._package(n, x, part, "static library", COMPILED)
        # the files that are installed as they are
        self._installed(n, src, {k.removeprefix(package + "/"): b for k, b in files.items()
                                 if b and k.removeprefix(package + "/") not in linked | static}, libs, log, part)
        if linked:
            for name in libs:
                with n:
                    self._library(n, self.library(name), part)
            with n:
                self._runtime(n, log, cxx, fortran)
        if not things:
            return
        try:
            n.licence, n.why = L.whole(things)
        except L.Conflict as e:
            if package in self.allow:
                n.allowed = "%s. The reason given: %s" % ("; ".join(e.args), self.allow[package])
                n.licence = L.together([x for _, x in things])
            else:
                n.refused += e.args
        if n.why:                            # one licence over all: its text
            self.standard(n, n.licence, list(n.files))
            known = {L.text_licence(v): k for k, v in sorted(n.files.items(), reverse=True)}
            n.its_text = sorted({known[L.base(x)] for a in L.parse(n.licence) for x in a if L.base(x) in known})

    def _heads(self, n, src, below, libs=()):
        """The notices that stand in source files only, as one text."""
        out = {text: [x for x in rels if x.startswith(below) and self.row_of(src, x, libs) != ""] for text, rels in src.heads.items()}
        out = {text: rels for text, rels in out.items() if rels}
        return [n.text(src.package, "in-source-files.txt", one_text(out))] if out else []

    def _copy(self, n, src, path, data, part):
        """A compiled file that the build's log does not link: one of r-zig's programs, or nobody knows."""
        d, texts = self.tools().get(sha256(data), ({}, {}))
        if not d.get("license"):
            raise Unread("its log does not show how %s was made. Look, and when the package makes it from its own source, "
                         "write a row into licences.tsv: made, %s, the path" % (path, src.package))
        part("%s: %s" % (src.package, path), d["version"], "+" + d["license"], self.conda("r-zig-build-tools")[0], (d["url"], d["sha256"]),
             [n.text("r-zig-build-tools/" + d["package"], k, v) for k, v in texts.items()])

    def _installed(self, n, src, files, libs, log, part):
        """The files that are in the binary as they are. Each has to be one of the tarball's or of a library's that is linked (of
        its package, or of its source), or made by R, or known to be made by the package: else the build fetched it, or nobody
        knows. Fonts, and the licences that scripts and style sheets name. In licences.tsv such a file has the path inst/..., also
        when it is from elsewhere."""
        files = {rel: b for rel, b in sorted(files.items()) if not OF_R.fullmatch(rel)}
        strange = {rel: sha256(b) for rel, b in files.items() if not self.made(src, rel, log)}
        with n:
            for known in (lambda: src.hashes, *(lambda x=x: self.library(x).hashes for x in libs),
                          *(lambda x=x: self.source_hashes(self.library(x)) for x in libs)):
                if strange:                  # the sources are read for this only
                    has = known()
                    strange = {rel: h for rel, h in strange.items() if h not in has}
        code = {}
        for rel, b in files.items():
            if rel in strange or VIGNETTE.match(rel):
                continue
            if FONT.fullmatch(rel):
                code.setdefault("? no licence, and it is a font", []).append("inst/" + rel)
            elif ASSET.fullmatch(rel):
                for s in L.statements(ENCODED.sub(b" ", b)):
                    code.setdefault(s, []).append("inst/" + rel)
        with n:
            if strange:
                raise Unread("it installs %s%s, not in its tarball: fetched, or made, while it was built. Look, and when the "
                             "package makes it from its own source, write a row into licences.tsv: made, %s, the path"
                             % (min(strange), " and %d files more" % (len(strange) - 1) if len(strange) > 1 else "", src.package))
        self._said(n, src, code, lambda rel: True, [], (), part)

    def _inside(self, n, src, log, libs, heads, part):
        """The parts of others in a package's own tarball."""
        for x in src.built:
            if x in log:
                with n:
                    raise Unread("its log names %s, an archive in tools/: what is built from it has not been looked at" % x)
        crates = sorted(set(re.findall(r"(?m)^\s*Compiling ([\w-]+) v(\S+)(?: \((.*)\))?\s*$", log)))
        if not crates and re.search(r"\bcargo(\.exe)?\s.*\b(build|rustc)\b", log):
            with n:
                raise Unread("cargo ran, and its log does not show which crates it compiled")
        for name, version, at in crates:
            with n:
                if at and "://" not in at and (name, version) not in src.crates:        # the package's own, by its path
                    continue
                if (name, version) not in src.crates:
                    raise Unread("the crate %s %s was compiled, and is not in the tarball" % (name, version))
                at, c = src.crates[name, version]
                texts = {k[len(at) + 1:]: v for k, v in src.crate_notices.items() if k.startswith(at + "/")}
                self._crate(n, src.package, c, texts, src.file, src.address, part)
        names = self._named(src.description)
        for at, d in ((at + "/", d) for at, d in sorted(src.packages, key=lambda x: x[0])):
            names |= self._named(d, at)
            with n:
                part("%s: %s" % (src.package, at[:-1]), d.get("Version", ""), self.field(src, d, at), src.file, src.address,
                     [n.text(src.package, k, v) for k, v in src.notices.items() if k.startswith(at)])
        self._parts(n, src, part, lambda rel: rel not in names, heads, libs)

    def _named(self, d, at=""):
        """The files that a License field names: the field has their say."""
        return {at + sub + x for x in re.findall(r"file (\S+)", d.get("License", "")) for sub in ("", "inst/")}

    def _parts(self, n, src, part, want, heads, libs=()):
        """What the notices and the code of a tarball say beside its License
        field: one part for each directory with notices, one for each licence
        that code names."""
        by = {}
        for rel, data in src.notices.items():
            if want(rel) and not PEOPLE.fullmatch(rel) and not ASIDE_IN_CODE.match(rel):
                with n:
                    got = self.read(src, rel, libs)
                    # a directory with a licence file of its own is a part, also when it has the package's licence
                    below = rel.startswith(COMPILED) and rel.rsplit("/", 1)[0] + "/" not in COMPILED
                    if got and (got[0] == "+" or below or not L.covers(src.field, got)):
                        at = rel.rsplit("/", 1)[0] if rel.startswith(COMPILED) else rel, got[0] == "+"
                        by.setdefault(at, {}).setdefault(got.lstrip("+"), []).append(n.text(src.package, rel, data))
        for (at, beside), got in sorted(by.items()):
            part("%s: %s" % (src.package, at), "", "+" * beside + L.all_of(got), src.file, src.address, sum(got.values(), []))
        self._said(n, src, src.code, want, heads, libs, part)

    def _said(self, n, src, code, want, heads, libs, part):
        """One part for each licence that files name ({licence: paths}), or that licences.tsv has for them. Code of others under
        the licence of the whole has one too (src.named), when nothing but its files tells of it."""
        said, texts, unread = {}, {}, {}
        for s, rels, always in [(s, rels, False) for s, rels in code.items()] + [(s, rels, True) for s, rels in src.named.items() if code is src.code]:
            for rel in filter(want, rels):
                row = self.file_row(src.package, rel, (s, *libs))
                got = row["licence"].strip("-") if row else s
                if got[:1] == "?":
                    unread.setdefault(s, []).append(rel)
                    continue
                brought = self.kept(row) if row else {}
                with n:
                    if got and (always or got[0] == "+" or brought or not L.covers(src.field, got)):
                        said.setdefault((got, tuple(brought)), []).append(rel)
                        texts.update(brought)
        for s, rels in unread.items():
            with n:
                raise Unread("%s/%s%s names %s. Read it, and write a row into licences.tsv: file, %s, the path, its licence "
                             "(- when it says nothing)" % (src.package, rels[0], " and %d files more" % (len(rels) - 1) if len(rels) > 1 else "",
                                                           s[2:], src.package))
        for (s, brought), rels in sorted(said.items()):
            rels = sorted(set(rels))
            at = rels[0] if len(rels) == 1 else ("%d files in %s" % (len(rels), os.path.commonpath(rels))).removesuffix(" in ")
            mine = [n.text("kept", x, texts[x]) for x in brought]
            if L.permissive(s.lstrip("+")) or src.package in self.libs:
                mine = mine or heads
            part("%s: %s" % (src.package, at), "", s, src.file, src.address, mine)

    def _crate(self, n, of, c, texts, file, source, part):
        """A Rust crate, by its Cargo.toml."""
        name = "%s-%s" % (c["name"], c["version"])
        for k in [k for k, v in texts.items() if ONLY_A_PATH.fullmatch(v)]:
            if row := self.file_row("crate " + c["name"], k, ()):
                texts = {x: v for x, v in texts.items() if x != k} | self.kept(row)
        part("%s: crate %s" % (of, c["name"]), c["version"], re.sub(r"\s*/\s*", " OR ", c.get("license", "")), file, source,
             [n.text("crates/" + name, k, v) for k, v in texts.items()])

    def _package(self, n, name, part, kind, below):
        """Another R package, of whose code that below these directories is
        inside: its headers (LinkingTo), or all when its static library is linked."""
        src = (self.recommended if name in RECOMMENDED else self.source)(name)
        heads = self._heads(n, src, below)
        texts = [n.text(name, k, v) for k, v in src.notices.items() if k.startswith(below) or not k.startswith(COMPILED)]
        part(name, src.version, src.field, src.file, src.address, texts + heads, kind)
        self._parts(n, src, part, lambda rel: rel.startswith(below), heads)

    def _library(self, n, lib, part):
        file, texts = (lib.row["file"], lib.row["sha256"]), [n.text(lib.name, k, v) for k, v in lib.texts.items()]
        if not texts:
            raise Unread("%s ships no licence text" % lib.name)
        if not lib.sources or not all(urls for urls, _ in lib.sources):
            raise Unread("the recipe in %s names no source, or one without an address" % file[0])
        (urls, sha), *_ = lib.sources
        rows = self.part_rows(lib)
        scans = []
        with n:
            scans = [(src, self._heads(n, src, ("",))) for src in self.in_sources(lib)]
        part(lib.name, lib.row["version"], lib.licence, file, (urls[0], sha), sum((heads for _, heads in scans), texts), "static library")
        names = [urls[0].rsplit("/", 1)[-1] for urls, _ in lib.sources]
        if stray := [glob for _, glob, _ in rows if not fnmatch.filter(names, glob)]:
            raise Unread("licences.tsv: no source of %s is %s" % (lib.name, ", ".join(stray)))
        for i, (name, (urls, sha)) in enumerate(zip(names, lib.sources)):
            with n:
                mine = [(r, [p for p in paths.split(",") if p]) for r, glob, paths in rows if fnmatch.fnmatchcase(name, glob)]
                if "//static.crates.io/" in urls[0]:
                    want = lambda p: p == "Cargo.toml" or \
                        NOTICE.fullmatch(p.rsplit("/", 1)[-1]) and not NO_TEXT.search(p) and p.count("/") < 2
                    got = self._once(("crate", sha), lambda: tar_files(self.library_source(urls, sha), want))
                    got = dict(sorted(got.items()))
                    c = tomllib.loads(got.pop("Cargo.toml").decode("utf-8", "replace"))["package"]
                    self._crate(n, lib.name, c, got, file, (urls[0], sha), part)
                elif i and not mine and not name.startswith("rust-std-"):
                    raise Unread("%s is made from %s too, and licences.tsv has no part row for it" % (lib.name, name))
                globs = {p.rstrip("#") for _, ps in mine for p in ps}
                want = lambda p: any(fnmatch.fnmatchcase(p, g) for g in globs)
                got = self._once(("texts", sha), lambda: tar_files(self.library_source(urls, sha), want)) if globs else {}
                for r, paths in mine:
                    if r["licence"] == "-":                                  # not in the binary
                        continue
                    own = r["licence"] == "="                                # as the library itself
                    part("%s: %s" % (lib.name, r["what"]), "", lib.licence if own else r["licence"], file, (urls[0], sha),
                         texts if own else sum((self._texts_at(n, lib, r["what"], got, p) for p in paths), []))

        for src, heads in scans:
            self._said(n, src, src.code, lambda rel: True, heads, (), part)
        if any("//static.crates.io/" in urls[0] for urls, _ in lib.sources):
            self._rust(n, lib.rust, file, [])

    def _rust(self, n, version, file, texts):
        """Rust's standard library, which is in everything made from crates."""
        if not version:
            raise Unread("%s is made from Rust crates, and its recipe names no RUST_VERSION" % file[0])
        url = "https://static.rust-lang.org/dist/rustc-%s-src.tar.xz" % version       # its sha256 is beside it
        said = self.cache.get("src", "rustc-%s-src.tar.xz.sha256" % version, None, [url + ".sha256"]).decode().split(" ")[0]
        licence = "MIT OR Apache-2.0"
        n.add("compiler runtime", "Rust's standard library", version, licence, file, (url, said),
              self.standard(n, licence, texts))

    def _texts_at(self, n, lib, what, got, path):
        """The texts at a path (a glob) of a library's source; with # at its
        end, only the comment with the terms that the file begins with."""
        out = []
        for k in sorted(k for k in got if fnmatch.fnmatchcase(k, path.rstrip("#"))):
            data = got[k]
            if path.endswith("#"):
                m = re.search(rb"(?is)/\*(?:(?!\*/).)*?(?:permission|redistribut|licen[sc]e)(?:(?!\*/).)*\*/", data)
                data = m[0] + b"\n" if m else b""
            if data:
                out.append(n.text(lib.name, "%s/%s" % (what, k), data))
        if not out:
            raise Unread("licences.tsv: %s is not in the source of %s" % (path, lib.name))
        return out

    def _runtime(self, n, log, cxx, fortran):
        """The code the compilers put into every file. It lays nothing on the
        whole: MIT, or an exception that lifts the licence for such code."""
        r, LLVM = self.r(), "Apache-2.0 WITH LLVM-exception"
        z = lambda *ps: [n.text("zig", p, r.zig[p]) for p in ps]
        add = lambda kind, name, licence, texts: n.add(kind, name, r.version, licence, r.file, r.source, texts)
        add("compiler runtime", "compiler_rt (zig)", "MIT", z("zig-source/LICENSE"))
        if cxx or re.search(r"\s-lunwind\b", log):
            add("compiler runtime", "libc++, libc++abi, libunwind (zig)", LLVM,
                z(*("zig-source/lib/%s/LICENSE.TXT" % x for x in ("libcxx", "libcxxabi", "libunwind"))))
        # without a word in the log: dso_fini.o on linux, cfguard.o or clear_cache.o on Windows; cxx_libcxx.o with C++
        if own := [x for x in r.objects if cxx or not x.startswith("cxx")]:
            n.add("compiler runtime", "r-zig's link objects (%s)" % ", ".join(own), self.environment["r-zig-base"]["version"], "MIT",
                  r.file, (PROJECT, ""), [n.text("r-zig", "LICENSE", r.own)])
        if fortran:
            f, raw = self.conda("flang-rt-zig")
            info = conda_files(raw, "info", lambda p: p.startswith("info/licenses/") or p == RECIPE)
            source, texts = [(u[0], sha) for u, sha in recipe_sources(info) if u][:1], texts_of(info)
            if not source or not texts:
                raise Unread("%s ships no licence text, or its recipe names no source" % f[0])
            n.add("compiler runtime", "flang-rt", self.environment["flang-rt-zig"]["version"], LLVM, f, source[0],
                  [n.text("flang-rt", k, v) for k, v in texts.items()])
        if re.search(r"(?m)^\s*Compiling [\w-]+ v", log):
            name = next((x for x in self.environment if x.startswith("rust-std-")), "rust-std")
            f, raw = self.conda(name)
            texts = texts_of(conda_files(raw, "info", lambda p: p.startswith("info/licenses/LICENSE")))
            self._rust(n, self.environment[name]["version"], f, [n.text("rust", k, x) for k, x in texts.items()])
        if self.subdir.startswith("linux"):
            add("C library start files", "glibc (zig)", "LGPL-2.1-or-later WITH GCC-exception-2.0-note",
                z("zig-source/lib/libc/glibc/LICENSES") + self.standard(n, "LGPL-2.1-or-later", []))
        if self.subdir.startswith("win"):
            add("C library start files", "mingw-w64 (zig)", "ZPL-2.1 AND MIT AND SMLNJ AND BSD-2-Clause AND ISC",
                z("zig-source/lib/libc/mingw/COPYING", "building/mingw-defs/DISCLAIMER.PD")
                + [n.text("zig", "mingw-w64/in-source-files.txt", self.mingw())])


# ---- the command line -----------------------------------------------------

def options(ap):
    """The options that channel.py has too."""
    add = lambda name, text, **more: ap.add_argument(name, default="", help=text, **more)
    add("--manifest", "the zig-* packages and their libraries, such as zigbuild/libs/manifest-<subdir>.tsv "
                      "(default: %s in --bin)" % MANIFEST)
    add("--cache", "a directory for the sources and the .conda files that the notices are read from")
    add("--logs", "the build logs (default: logs/ in --bin)")
    add("--environment", "the conda packages of the build environment (default: environment.tsv in --bin)")
    add("--sources", "the tarballs' addresses and sha256 (default: sources.tsv in --bin)")
    add("--sources-url", "where the files of compat/sources.py will be: INSIDE.tsv says so; a public channel needs it", metavar="URL")
    add("--commit", "the commit of r-zig whose scripts built the binaries (default: the one in --bin's build-info.txt)", metavar="SHA")
    ap.add_argument("--allow", action="append", default=[], metavar="PACKAGE=REASON",
                    help="let a package through whose licences do not go together")


def check_allow(a, packages):
    """Each --allow has a reason, and is for one of the packages: a name that is misspelt would be lost without a word."""
    for p, _, reason in (x.partition("=") for x in a.allow):
        if not p or not reason.strip():
            sys.exit("--allow is PACKAGE=REASON")
        if p not in packages:
            sys.exit("--allow names %s, and there is no binary of it" % p)


def build_of(a):
    """The Build that the options name."""
    manifest = a.manifest or os.path.join(a.bin, MANIFEST)
    if not a.cache:
        sys.exit("--cache is needed")
    if not os.path.isfile(manifest):
        sys.exit("--manifest: no such file: " + manifest if a.manifest else "--manifest is needed, since --bin has no " + MANIFEST)
    allow = [x.partition("=")[::2] for x in a.allow]
    if a.sources_url and not re.fullmatch(r"https://[\w.:/~%+-]+|http://127\.0\.0\.1:[\w./-]+", a.sources_url):
        sys.exit("--sources-url is an https address")
    if a.commit and not COMMIT.fullmatch(a.commit):
        sys.exit("--commit is a whole commit id, 40 digits")
    return Build(a.bin, manifest, a.cache, a.subdir, a.logs, a.environment, a.sources, allow, a.sources_url.rstrip("/"), a.commit)


def main():
    import channel
    ap = argparse.ArgumentParser(description=__doc__.split("\n\n")[0])
    ap.add_argument("--bin", required=True)
    ap.add_argument("--out", default="", help="default: notices/ in --bin")
    ap.add_argument("--subdir", default="linux-64", choices=sorted(channel.ARCH))
    options(ap)
    ap.add_argument("package", nargs="*")
    a = ap.parse_args()
    b, out = build_of(a), a.out or os.path.join(a.bin, "notices")
    if gone := [p for p in a.package if b.rows.get(p, {}).get("state") != "ok"]:
        sys.exit("binaries.tsv names no binary of " + " ".join(gone))
    check_allow(a, b.rows)
    names = a.package or [p for p, r in b.rows.items() if r["state"] == "ok" and p not in RECOMMENDED]
    os.makedirs(out, exist_ok=True)
    bad = 0
    with open(os.path.join(out, "notices.tsv"), "w", encoding="utf-8", newline="\n") as f:
        f.write("package\tversion\tlicence\tthings\ttexts\tbytes\trefused\n")
        for p in names:
            files, _ = channel.read_binary(os.path.join(a.bin, b.rows[p]["file"]), p)
            n = b.of_package(p, {k: v[3] or b"" for k, v in files.items()})
            for rel, data in n.files.items():
                path = os.path.join(out, p, rel)
                os.makedirs(os.path.dirname(path), exist_ok=True)
                with open(path, "wb") as g:
                    g.write(data)
            bad += bool(n.refused)
            f.write("\t".join([p, n.version, n.licence, str(len(n.rows)), str(len(n.files) - 1),
                               str(sum(map(len, n.files.values()))), "; ".join(n.refused)]) + "\n")
            print("%s %s: %s" % (p, n.version, "REFUSED: " + "; ".join(n.refused) if n.refused else n.licence))
    print("%d packages, %d refused" % (len(names), bad))
    for what, has in (("--sources-url", b.copies), ("--commit", b.commit)):
        if not has:
            print("without %s: channel.py takes these for no public channel" % what)
    sys.exit(1 if bad else 0)


if __name__ == "__main__":
    main()
