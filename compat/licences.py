"""What licences say, and which may go into one binary. notices.py uses this.

  TERMS, whole()        the table of what goes together, and its use
  field_licence()       R's License field as an SPDX expression
  text_licence()        the licence that a text is, when it is a known one
  statements()          the licences that a source file names
  conditions()          the notices that stand in a source file
  by_name(), credits()  the permissive licences that it only names, and who is named there

What is not known here raises Unread, so that a person reads it; nothing is
guessed. No file is opened here. Python 3.14 or newer, standard library only.
This is the project's reading of the licences, not legal advice.
"""
import hashlib, re


class Unread(ValueError):
    """Something that a person has to read, or to supply, first."""


class Conflict(ValueError):
    """Licences that do not go together: one sentence for each pair."""


# ---- what goes together ---------------------------------------------------

# What may stand over a whole that has a part under a licence:
#   -  nothing: each part keeps its own licence, and the whole has them all
#   2  version 2 of the GPL     3  version 3     4  any later one
#   A  version 3 of the AGPL    B  any later one
# From the licences themselves and from the FSF's list, read on 2026-12-31
# (https://www.gnu.org/licenses/license-list.html). Conservative: what the FSF
# does not call compatible is not.
# - Licences that only ask for their notice go with everything.
# - LGPL 2 and 2.1 can be turned into the GPL, version 2 or a later one (their
#   section 3). MPL 2.0 and the Artistic licence 2.0 allow the GPL themselves.
# - Apache-2.0, FTL: with version 3, "not with version 2". LGPL 3 is version 3
#   with permissions added. UCAR is not in the list: it ends for a user who
#   sues over a patent, as Apache-2.0 does, and that is one of the two terms
#   that keep Apache-2.0 from version 2. ImageMagick's says "GPL V3" itself.
# - GPL 3 and AGPL 3 may be linked, the whole then follows the AGPL (section 13
#   of both). The EUPL names the versions of the GPL that it can be turned into.
ALL = "-234AB"
PERMISSIVE = set("""MIT MIT-0 X11 ISC 0BSD BSD-2-Clause BSD-2-Clause-Views BSD-3-Clause BSL-1.0 Zlib curl ICU HPND HPND-sell-variant
    Libpng libpng-2.0 libtiff IJG bzip2-1.0.6 blessing PostgreSQL NCSA SunPro HDF5 HTMLTIDY NetCDF BSD-3-Clause-LBNL Unlicense
    CC0-1.0 WTFPL Unicode-3.0 Unicode-DFS-2015 Unicode-DFS-2016 Unicode-TOU Qhull ZPL-2.1 SMLNJ
    W3C SGI-B-2.0 LicenseRef-Unlimited LicenseRef-Public-Domain LicenseRef-libgeotiff LicenseRef-Veness""".split())
TERMS = {
    **dict.fromkeys(PERMISSIVE, ALL),
    **dict.fromkeys("""MPL-2.0 Artistic-2.0 CC-BY-4.0
        LGPL-2.0-only LGPL-2.0-or-later LGPL-2.1-only LGPL-2.1-or-later""".split(), ALL),
    **dict.fromkeys("Apache-2.0 FTL ImageMagick UCAR LGPL-3.0-or-later".split(), "-34AB"),
    **dict.fromkeys("LGPL-3.0-only CC-BY-SA-4.0".split(), "-3A"),
    **dict.fromkeys("GPL-2.0-or-later CECILL-2.1".split(), "234AB"),
    "CECILL-2.0": "234",
    "GPL-2.0-only": "2", "GPL-3.0-only": "3A", "GPL-3.0-or-later": "34AB",
    "AGPL-3.0-only": "A", "AGPL-3.0-or-later": "AB", "EUPL-1.1": "-2", "EUPL-1.2": "-23",
    # free, and not to be put under the GPL
    **dict.fromkeys("""BSD-4-Clause Apache-1.1 MPL-1.0 MPL-1.1 CDDL-1.0 CPL-1.0 EPL-1.0 EPL-2.0 LPL-1.02 CECILL-B
        CECILL-C OFL-1.1 Ubuntu-font-1.0 Bitstream-Vera CC-BY-SA-3.0 Info-ZIP Minpack LicenseRef-ColorBrewer""".split(), "-"),
}
# Exceptions that lift a licence's conditions for what it is linked into
LIFTED = set("""LLVM-exception GCC-exception-2.0 GCC-exception-2.0-note GCC-exception-3.1 Bison-exception-2.2
    Autoconf-exception-2.0 Autoconf-exception-3.0 PCRE2-exception Classpath-exception-2.0""".split())
# What a licence wants said in the documentation of a binary
SAY = {"IJG": "This software is based in part on the work of the Independent JPEG Group.",
       "FTL": "This software is based in part on the work of the FreeType Team, https://www.freetype.org.",
       "Minpack": "This product includes software developed by the University of Chicago, as Operator of Argonne National Laboratory.",
       "ImageMagick": "This software includes ImageMagick, copyright ImageMagick Studio LLC, https://imagemagick.org."}


def parse(expr):
    """An SPDX expression as its alternatives, each a tuple of licences that
    hold together: "(A OR B) AND C" is [(A, C), (B, C)]."""
    words = re.findall(r"[()]|[^\s()]+", expr)
    bad = Unread("%r is not a whole licence expression" % expr)

    def one():
        w = words.pop(0) if words else ")"
        if w == "(":
            out = either()
            if not words or words.pop(0) != ")":
                raise bad
            return out
        if w in (")", "AND", "OR", "WITH"):
            raise bad
        lifted = ""
        if words and words[0] == "WITH":
            lifted = words[1] if len(words) > 1 else "no exception"
            del words[:2]
        if w not in TERMS or lifted and lifted not in LIFTED:
            raise Unread("the licence %r is not in the table (TERMS)" % (w + (" WITH " + lifted if lifted else "")))
        return [(w + (" WITH " + lifted if lifted else ""),)]

    def both():
        out = one()
        while words and words[0] == "AND":
            words.pop(0)
            more = one()
            out = [a + tuple(x for x in b if x not in a) for a in out for b in more]
        return out

    def either():
        out = both()
        while words and words[0] == "OR":
            words.pop(0)
            out += both()
        return out
    out = either()
    if words:
        raise bad
    return list(dict.fromkeys(out))


def stands(alternative):
    """What may stand over a whole with a part under all of these licences."""
    return set.intersection(*(set(ALL if " WITH " in x else TERMS[x]) for x in alternative))


def allowed(expr):
    return set.union(*map(stands, parse(expr)))


def permissive(expr):
    return any(all(x in PERMISSIVE or " WITH " in x for x in a) for a in parse(expr))


def base(licence):
    """"GPL-2.0" of "GPL-2.0-or-later": the licence whose text it is."""
    return re.sub(r"-(only|or-later)$", "", licence.partition(" WITH ")[0])


def covers(field, expr):
    """Is expr what field says already: the same licences, those of GNU in the
    same versions or in more?"""
    family = lambda e: {re.sub(r"(GPL)-.*", r"\1", x) for a in parse(e) for x in a}
    return family(expr) <= family(field) and allowed(expr) >= allowed(field)


def beyond(own, said):
    """Of the licences that a file names, those that are not its library's own choice: a library under one or another licence names
    both in each file."""
    choice = parse(own)
    if len(choice) > 1 and all(set(a) & said for a in choice):
        return said - {x for a in choice for x in a}
    return said


def all_of(exprs):
    """Several expressions that hold together, as one."""
    exprs = sorted(set(exprs))
    return " AND ".join("(%s)" % x if " OR " in x else x for x in exprs) if len(exprs) > 1 else exprs[0]


def together(exprs):
    """The licences of several things, for a whole that has none of its own.
    Of a choice, those that need nothing over the whole, if there are any;
    none when one of them is there already."""
    choices = [[a for a in parse(x) if "-" in stands(a)] or parse(x) for x in exprs]
    out = dict.fromkeys(x for c in choices if len(c) == 1 for x in c[0])
    for c in choices:
        if not any(set(a) <= set(out) for a in c):
            out["(%s)" % " OR ".join("(%s)" % " AND ".join(a) if len(a) > 1 else a[0] for a in c)] = None
    first, *more = out
    if not more:
        return re.sub(r"^\((.*)\)$", r"\1", first)
    return " AND ".join([first, *sorted(more, key=lambda x: x.strip("(").lower())])


def whole(things):
    """(the licence of the whole, lines that say why). things are (name,
    licence), the package first. Conflict when nothing may stand over all: it
    names each thing that cannot go with one before it."""
    things = list(dict.fromkeys(things))
    named = lambda ts: ", ".join("%s (%s)" % t for t in ts)
    may = set.intersection(*(allowed(x) for _, x in things))
    if not may:
        pairs = [next((a, b) for a in things[:i] if not allowed(a[1]) & allowed(b[1])) for i, b in enumerate(things)
                 if any(not allowed(a[1]) & allowed(b[1]) for a in things[:i])]
        raise Conflict(*["%s (%s) and %s (%s) cannot go into one binary" % (a + b) for a, b in pairs] or
                       ["no licence can stand over all of: " + named(t for t in things if allowed(t[1]) != set(ALL))])
    if "-" in may:
        return (things[0][1] if len(things) == 1 else together(x for _, x in things)), []
    strong = [t for t in things if "-" not in allowed(t[1])]
    why = ["because of: " + named(strong)]
    if len({x for _, x in strong}) == 1 and " AND " not in strong[0][1] and allowed(strong[0][1]) == may:
        return strong[0][1], why
    if "2" not in may and any("2" in allowed(x) for _, x in strong):
        why.append("and not under version 2, because of: " + named(t for t in things if "2" not in allowed(t[1])))
    return {"234": "GPL-2.0-or-later", "23": "GPL-2.0-only OR GPL-3.0-only", "2": "GPL-2.0-only",
            "34": "GPL-3.0-or-later", "3": "GPL-3.0-only",
            "": "AGPL-3.0-or-later" if "B" in may else "AGPL-3.0-only"}["".join(sorted(may & set("234")))], why


# ---- R's License field ----------------------------------------------------

def dcf(text):
    """One record of a DESCRIPTION, of license.db and the like."""
    d, k = {}, None
    for line in text.split("\n"):
        if line[:1] in (" ", "\t") and k:
            d[k] += " " + line.strip()
        elif ":" in line:
            k, v = line.split(":", 1)
            d[k] = v.strip()
    return d


def r_table(text):
    """R's own table of licences: share/licenses/license.db of R 4.6, with SPDX
    names, one of which SPDX has given up."""
    return [d for d in map(dcf, re.split(r"\n\s*\n", text.replace("BSD-2-Clause-FreeBSD", "BSD-2-Clause"))) if "SPDX" in d]


def field_licence(field, db, own_file):
    """R's License field as an SPDX expression, by R's table. own_file(name,
    expr) gives the licence in a file of the package, which comes with expr
    ("" when the file is all there is). Of several choices those that can be
    read are taken, since anyone may choose."""
    num = lambda v: [int(x) for x in (re.findall(r"\d+", v) + ["0", "0"])[:2]]
    test = {">=": lambda a, b: a >= b, ">": lambda a, b: a > b, "<=": lambda a, b: a <= b,
            "<": lambda a, b: a < b, "==": lambda a, b: a == b}
    by = lambda name: [x for x in db if name in (x["Name"], x.get("Abbrev"))]
    out, why = [], []
    for choice in field.split("|"):
        name, *files = [" ".join(x.split()) for x in choice.split("+")]
        try:
            if m := re.fullmatch(r"file (\S+)", name):
                out.append(own_file(m[1], ""))
                continue
            exact = [x for x in db if x.get("SSS") == name]
            rows = [{"SPDX": "LicenseRef-Unlimited"}] if name == "Unlimited" else exact or by(name)
            # a name, and a version or a range of them: "GPL (>= 2)", "MPL-2.0", "Apache License Version 2.0"
            m = re.fullmatch(r"(.*?)(?:,? \((.*)\)|,?(?: [Vv]ersion | |-)(\d[\d.]*))?", name)
            spec = re.findall(r"([<>=]+) ?([\d.]+)", m[2] or "") or ([("==", m[3])] if m[3] else [])
            if not rows:
                rows = [x for x in by(m[1]) if all(o in test and test[o](num(x.get("Version", "")), num(v)) for o, v in spec)]
            if rows and not exact and rows[0]["SPDX"].endswith("-only") and all(o in (">", ">=") for o, _ in spec):
                # also the versions to come; a name alone is any version
                rows = [dict(rows[0], SPDX=rows[0]["SPDX"].replace("-only", "-or-later"))]
            if not rows:
                raise Unread("%r is no licence of R's table" % name)
            expr = " OR ".join(dict.fromkeys(x["SPDX"] for x in rows))
            parse(expr)
            for f in files:
                if not (m := re.fullmatch(r"file (\S+)", f)):
                    raise Unread("%r is not in R's form" % choice.strip())
                expr = own_file(m[1], expr)
            out.append(expr)
        except Unread as e:
            why.append(str(e))
    if not out:
        raise Unread("its License field %r cannot be read: %s" % (field, "; ".join(why)))
    out = list(dict.fromkeys(out))
    return " OR ".join("(%s)" % x if " AND " in x and len(out) > 1 else x for x in out)


# ---- what a text is -------------------------------------------------------

def words(data):
    """A text's words in lower case: what two copies of a licence share."""
    return " ".join(re.findall(r"[a-z0-9]+", data.decode("utf-8", "replace").lower()))


def text_key(data):
    """A text's name in licences.tsv: 16 digits of the sha256 of its words,
    without numbers and without the lines that name year and holder. "" when
    nothing is left."""
    s = re.sub(r"(?m)^\W*(copyright|\(c\)|©|all rights reserved).*$", "", data.decode("utf-8", "replace").lower())
    s = " ".join(re.findall(r"[a-z]+", s))
    return hashlib.sha256(s.encode()).hexdigest()[:16] if s else ""


# The texts known by heart, as words(); @ is a name
MIT = """permission is hereby granted free of charge to any person obtaining a copy of this software and associated
    documentation files the software to deal in the software without restriction including without limitation the rights
    to use copy modify merge publish distribute sublicense and or sell copies of the software and to permit persons to
    whom the software is furnished to do so subject to the following conditions the above copyright notice and this
    permission notice(?: including the next paragraph)? shall be included in all copies or substantial portions of the
    software the software is provided as is without warranty of any kind express or implied including but not limited to
    the warranties of merchantability fitness for a particular purpose and non ?infringement in no event shall@ be liable
    for any claim damages or other liability whether in an action of contract tort or otherwise arising from out of or in
    connection with the software or the use or other dealings in the software"""
BSD = """redistribution and use in source and binary forms with or without modification are permitted provided that the
    following conditions are met(?: [1ao])? redistributions of source code must retain the above copyright notice this
    list of conditions and the following disclaimer(?: [2bo])? redistributions in binary form must reproduce the above
    copyright notice this list of conditions and the following disclaimer in the documentation and or other materials
    provided with the distribution %sthis software is provided by@ as is and any express or implied warranties including
    but not limited to the implied warranties of merchantability and fitness for a particular purpose are disclaimed in
    no event shall@ be liable for any direct indirect incidental special exemplary or consequential damages including but
    not limited to procurement of substitute goods or services loss of use data or profits or business interruption
    however caused and on any theory of liability whether in contract strict liability or tort including negligence or
    otherwise arising in any way out of the use of this software even if advised of the possibility of such damage"""
NO_NAME = """(?:[3co] )?(?:neither the names?@ may be used|the names?@ may not be used) to endorse or promote products
    derived from this software without(?: specific)? prior written permission """
ISC = """permission to use copy modify and(?: or)? distribute this software for any purpose with or without fee is hereby
    granted%s the software is provided as is and@ disclaims all warranties with regard to this software including all
    implied warranties of merchantability and fitness in no event shall@ be liable for any special direct indirect or
    consequential damages or any damages whatsoever resulting from loss of use data or profits whether in an action of
    contract negligence or other tortious action arising out of or in connection with the use or performance of this
    software"""
ZLIB = """this software is provided as is without any express or implied warranty in no event will the authors? be held
    liable for any damages arising from the use of this software permission is granted to anyone to use this software for
    any purpose including commercial applications and to alter it and redistribute it freely subject to the following
    restrictions(?: 1)? the origin of this software must not be misrepresented you must not claim that you wrote the
    original software if you use this software in a product an acknowledge?ment in the product documentation would be
    appreciated but is not required(?: 2)? altered source versions must be plainly marked as such and must not be
    misrepresented as being the original software(?: 3)? this notice may not be removed or altered from any source
    distribution"""
KNOWN = [(n, re.compile(re.sub(r"\s+", " ", t).replace("@", r"(?: [a-z0-9]+){0,40}?"))) for n, t in (
    ("MIT", MIT), ("BSD-2-Clause", BSD % ""), ("BSD-3-Clause", BSD % NO_NAME), ("Zlib", ZLIB), ("0BSD", ISC % ""),
    ("ISC", ISC % " provided that the above copyright notice and this permission notice appear in all copies"))]
# Whole licences: how they begin, and between how many words they have (measured on SPDX's copies)
FULL = [(n, re.compile(t), a, b) for n, t, a, b in (
    ("GPL-2.0", "gnu general public license version 2 june 1991", 2900, 3050),
    ("GPL-3.0", "gnu general public license version 3 29 june 2007", 5600, 5800),
    ("AGPL-3.0", "gnu affero general public license version 3 19 november 2007", 5450, 5700),
    ("LGPL-2.0", "gnu library general public license version 2 june 1991", 4100, 4300),
    ("LGPL-2.1", "gnu lesser general public license version 2 1 february 1999", 4300, 4500),
    ("LGPL-3.0", "gnu lesser general public license version 3 29 june 2007", 1100, 1250),
    ("MPL-2.0", "mozilla public license version 2 0", 2350, 2500),
    ("Apache-2.0", "apache license version 2 0 january 2004", 1350, 1750),
    ("Artistic-2.0", "the artistic license 2 0", 1300, 1500),
    ("MPL-1.0", "mozilla public license version 1 0", 2800, 3100), ("MPL-1.1", "mozilla public license version 1 1", 3600, 4000),
    ("CDDL-1.0", "common development and distribution license (?:cddl )?version 1 0", 2500, 2800),
    ("CPL-1.0", "common public license version 1 0", 1650, 1850), ("LPL-1.02", "lucent public license version 1 02", 1650, 1900),
    ("EPL-1.0", "eclipse public license v 1 0", 1600, 1850), ("EPL-2.0", "eclipse public license v 2 0", 2050, 2350),
    ("EUPL-1.1", "european union public licence v 1 1", 2050, 2300), ("EUPL-1.2", "european union public licence v 1 2", 2100, 2400),
    ("CECILL-2.0", "cecill free software license agreement notice", 3200, 3600),
    ("CECILL-2.1", "cecill free software license agreement version 2 1", 3300, 3700),
    ("CECILL-B", "cecill b free software license agreement", 3200, 3600), ("CECILL-C", "cecill c free software license agreement", 3300, 3700),
    ("OFL-1.1", "sil open font license version 1 1 26 february 2007", 600, 800),
    ("BSL-1.0", "boost software license version 1 0 august 17th 2003", 200, 235),
    ("CC0-1.0", "creative commons legal code cc0 1 0 universal", 1050, 1120),
    ("Unlicense", "this is free and unencumbered software released into the public domain", 185, 220))]
WHOLE_TEXT = {n for n, *_ in FULL} - {"BSL-1.0", "CC0-1.0", "Unlicense"}   # these ask for a copy of themselves


def text_licence(data):
    """The licence a text is ("GPL-2.0" for the GPL's: it does not say itself
    whether later versions may be used); "" for the lines with year and holder
    that CRAN wants in LICENSE, and for no words at all; None when it is not
    known by heart, or holds more."""
    w = words(data)
    n = len(w.split())
    if re.fullmatch(r"(?:year [0-9 ]+ ?)?(?:copyright holders? .*)?", w) and n < 150:
        return ""
    for name, begin, a, b in FULL:
        if begin.search(w[:600]) and a <= n <= b:
            return name
    for name, t in KNOWN:
        if m := t.search(w):
            rest = w[:m.start()] + w[m.end():]
            more = re.search(r"licen[sc]ed? under|gpl|apache|commercial", rest)
            return None if more or len(rest.split()) >= 60 else name


# ---- what source code names -----------------------------------------------

GNU = re.compile(r"(?:gnu )?(affero |lesser |library |lesser \(library\) |library \(lesser\) )?general public licen[sc]e")
SHORT = re.compile(r"(?<![a-z0-9])(a|l)?gpl(?: \(?>= ?(\d(?:\.\d)?)\)?|(?:[ -]?\(?v(?:er\w+ ?|\.)? ?|[ -]?)(\d(?:\.\d)?)"
                   r"(\+|,?[ -]or[ -](?:any[ -])?(?:later|newer|greater))?)(?![a-z0-9])")
# The short name alone: "released under the GPL". It is any version then (section 9 of the GPL 2, 14 of the GPL 3)
NAMED = re.compile(r"(?:licen[sc]ed?|released|distributed|available|covered)(?: terms)?(?::| under| by)?(?: the)?"
                   r"(?: terms of the)?(?: gnu)? (a|l)?gpl(?![a-z0-9]|[ -](?:\(?v|\(?>|\d|compat))")
# The end of GNU's notice, often of another licence than its begin. It counts when nothing else names one
TAIL = (re.compile(r"received (?:a copy|copies) of [^.]*$"), re.compile(r" for more details"))
VERSION = r"(?<![,\w])(?:version|v\.?) ?([123](?:\.[01])?)(?!\.?\d)"
# A notice with an exception of bison, autoconf, TBB or the GCC runtime, which
# lifts the GPL for what the file becomes a part of: from its last "is free
# software" on
MADE = re.compile(r"is free software(?:(?!is free software).){0,1600}?(?:gcc runtime library exception.{0,300}"
                  r"|(?:special exception|in addition to the permissions in the gnu)(?:(?!is free software).){0,900}?"
                  r"(?:\bbison|configur|autoconf|does not by itself cause|into combinations with other programs)"
                  r"(?:(?!is free software|copyright|spdx).){0,650})")
# zstd's files: under its BSD licence, or the GPL, as one likes
DUAL = re.compile(r"licensed under both the bsd-style license.{0,200}?gplv2.{0,120}?you may select, at your option, one of")
# jQuery's and others: MIT or the GPL, as one likes
WEB = re.compile(r"\bmit ?/ ?gpl ?v?\d? licen[sc]ed|dual(?:ly)?[- ]licen[sc]ed under the mit (?:licen[sc]e )?(?:or|and) (?:the )?gpl ?v?\d?(?: licen[sc]es?)?")
# Apache-2.0 or MIT, as one likes
EITHER = re.compile(r"(?:apache[^;]{0,80}?\bor\b[^;]{0,40}?\bmit\b|\bmit\b[^;]{0,60}?\bor\b[^;]{0,60}?apache)[^;]{0,60}?at your option"
                    r"|dual-licen[sc]ed under apache-2\.0 and mit")
# Mozilla's block of three licences, as one likes
THREE = re.compile(r"version: mpl 1\.1/gpl 2\.0/lgpl 2\.1.{0,4000}?any one of the mpl, the gpl or the lgpl")
OTHERS = [(n, re.compile(t)) for n, t in (
    ("Apache-2.0", r"apache(?: software)? licen[sc]e[^.;]{0,30}2|apache-2\.0"),
    ("MPL-2.0", r"mozilla public licen[sc]e[^.]{0,20} v?\.? ?2|\bmpl[ -]2"),
    ("MPL-1.1", r"mozilla public licen[sc]e[^.]{0,20}1\.1|\bmpl[ -]1\.1"),
    ("CDDL-1.0", r"common development and distribution licen[sc]e|\bcddl\b"),
    ("EPL-1.0", r"eclipse public licen[sc]e"), ("CPL-1.0", r"common public licen[sc]e"),
    ("CC-BY-4.0", r"creative commons attribution 4\.0|\bcc[ -]by(?: https?://\S*/by/|[ -])4\.0"),
    ("? the SIL Open Font License", r"\bsil (?:open font|ofl)|\bofl[ -]1\.1"),
    ("CECILL-B", "cecill-b"), ("CECILL-C", "cecill-c"), ("BSD-4-Clause", "all advertising materials mentioning"),
    ("? a limit to non-commercial use", r"(?<!commercial or )(?<!commercial and )"
     r"non-?commercial (?:use|purpose|research|basis|application)|(?:academic|research) (?:use|purposes) only"
     r"|not for commercial use"),
    ("? a Creative Commons licence", r"creative commons attribution(?! 4\.0)|\bcc[ -]by\b(?!(?: https?://\S*/by/|[ -])4\.0)"),
    ("? the PHP License", r"\bphp licen[sc]e"),
    ("Artistic-2.0", r"\bartistic[ -](?:licen[sc]e,? (?:version )?)?2\b"),
    ("? the Artistic License", r"\bartistic licen[sc]e(?!,? (?:version )?2\b)"),
    # code of R itself in a package: R's files say version 2 or later
    ("GPL-2.0-or-later", r"\b(?:copied|copy|taken|borrowed|lifted|adapted|ported)\b[^.;]{0,50}? from (?:the )?(?:(?:[^ ]+ ){0,3}?[^ ]*"
     r"(?:wch/r-source|\bsrc/(?:main|nmath|appl)/|\br(?:'s)? sources?\b|\bbase r\b)|base::|base(?:[,.;)]|$))"),
    ("? the clause against evil", "shall be used for good, not evil"))]
# "subject to version 3.01 of the PHP license": a licence by a name that nothing here knows
UNDER = re.compile(r"\b(?:under|subject to|governed by|covered by)((?: (?:[a-z0-9,'/+()-]|\.(?=\d))+){1,7}?) licen[sc]e\b(?! agreement| file| key)")
HEARD_OF = re.compile(r"\bgnu\b|general public|\b[al]?gpl|apache|mozilla|\bmpl|\bmit\b|x11|\bbsd|boost|zlib|\bisc\b|\bcurl\b|libpng|unlicense|artistic"
                      r"|creative|\bcc|cddl|common (?:public|development)|eclipse|\bepl|cecill|unicode|expat|php|freetype|open font"
                      r"|^(?: (?:the|a|an|this|that|its|same|following|terms|of|and|conditions|above|original|another|free|open|source|permissive"
                      r"|software|main|your|our|their|respective|either|version|[\d.]+|some|any|provisions|one|more|or))*$")
SPDX = r"SPDX-License-Identifier:[ \t]*([^\n]*)"
HINT = re.compile(rb"licen[sc]e|gpl|cecill|commercial|advertising|for good, not|creative commons|cc[ -]by|academic|research|\bofl\b"
                  rb"|\bbase::|\bbase r\b|from base\b|r-source|src/main/|src/nmath/|\br(?:'s)? source")


# The conditions of MIT, BSD, ISC, Zlib and their like, which want to be passed on with a binary
CONDITIONS = re.compile(rb"(?i)redistribution\s+and\s+use\s+in|permission\s+is\s+hereby\s+granted|permission\s+to\s+use,\s+copy"
                        rb"|permission\s+is\s+granted\s+to|provided\s+['\"]as[- ]is['\"]")
COMMENT = re.compile(rb"(?s)/\*.*?\*/|(?m:(?:^[ \t]*(?://|!|#|;|[cC*](?=[ \t\r\n]))[^\n]*\n?)+)")


# A notice that names a licence and a holder, with the terms elsewhere (the Apache licence's)
NOTICE = re.compile(rb"(?is)copyright.*licen[cs]e|licen[cs]e.*copyright")


def conditions(data, what=CONDITIONS):
    """The comments of a source file that hold such conditions in full,
    without the signs of a comment."""
    if b"\0" in data[:4096] or not what.search(data):
        return []
    return [uncomment(c[0]) for c in COMMENT.finditer(data) if what.search(c[0])]


def uncomment(c):
    """A comment without its signs."""
    return re.sub(rb"(?m)^[ \t]*(?:/\*+|\*+/|\*+|//+|!+|#+'?|;+|[cC](?=[ \t\r\n]))?|[ \t*/#\r]+$", b"", c).strip(b"\n")


def tagged(line):
    """The licence of an SPDX line, as far as its words are licences. What
    follows OR or WITH and is not known can be left out: it only allows more."""
    by, out = {x.lower(): x for x in [*TERMS, *LIFTED, "AND", "OR", "WITH", "(", ")"]}, []
    # SPDX's older names: GPL-2.0, GPL-2.0+
    by.update({base(x).lower() + ("+" if x.endswith("-or-later") else ""): x for x in TERMS if base(x) != x})
    for w in re.findall(r"[()]|[A-Za-z0-9](?:[\w.+-]*[\w+])?", line):
        if w.lower() not in by:
            break
        out.append(by[w.lower()])
    expr = re.sub(r"(?: (?:OR|WITH))+$", "", " ".join(out))
    try:
        parse(expr)
        return expr.replace("( ", "(").replace(" )", ")")
    except Unread:
        return "? an SPDX line that says %r" % line.strip(" */")[:60]


def statements(data):
    """The licences that a source file names, without the permissive ones, as
    SPDX expressions: what its SPDX lines say, and what the rest of it names.
    "? ..." is something a person has to read. What else the file names counts
    too: a part of it can be from elsewhere."""
    if b"\0" in data[:4096]:
        return set()
    near, end = [], 0                     # only what is near one of the words: some files have megabytes
    for m in HINT.finditer(data.lower()):
        if m.start() >= end:
            begin = max(end, m.start() - 600)
            near += [b"\n" if begin > end else b"", data[begin:m.start() + 1000]]
            end = m.start() + 1000
    s = b"".join(near).decode("utf-8", "replace")
    tags = {tagged(x) for x in re.findall(SPDX, s)}
    s = re.sub(SPDX, " ", s)
    # without the signs of comments, on one line
    s = re.sub(r"(?m)^[\s*/#!;%|<>'-]*(?:dnl |rem |c )?[\s*/#!;%|<>'-]*", " ", s.lower())
    s = WEB.sub(" ", DUAL.sub(" ", MADE.sub(" ", re.sub(r"\s+", " ", s))))
    out = {"MPL-1.1 OR GPL-2.0-or-later OR LGPL-2.1-or-later"} if THREE.search(s) else set()
    s, seen, tails = THREE.sub(" ", s), {}, {}
    for m in GNU.finditer(s):
        kind = {"affero ": "AGPL", None: "GPL"}.get(m[1], "LGPL")
        before, after = s[max(0, m.start() - 60):m.start()], s[m.end():m.end() + 200]
        v = re.search(VERSION + r"[^.]{0,20}$", before) or re.search(VERSION, after)
        later = re.search(r"(?:any|or) (?:later|newer)|or \(at your option\) any|\d\+", before + " " + after)
        tail = TAIL[0].search(s[max(0, m.start() - 120):m.start()]) or TAIL[1].match(after)
        (tails if tail else seen).setdefault(kind, set()).add((v[1] if v else "", bool(later)))
        if re.search(r"version 2 (?:or|and) (?:version )?3\b", after):
            (tails if tail else seen)[kind].add(("3", False))
    addresses = {}                        # ".../Licenses/GPL-2": counts when nothing else names the licence
    for m in SHORT.finditer(s):
        where = addresses if re.search(r"https?:\S*$", s[max(0, m.start() - 80):m.start()]) else seen
        where.setdefault({"a": "AGPL", "l": "LGPL", None: "GPL"}[m[1]], set()).add((m[2] or m[3], bool(m[2] or m[4])))
    for m in NAMED.finditer(s):
        seen.setdefault({"a": "AGPL", "l": "LGPL", None: "GPL"}[m[1]], {("3" if m[1] == "a" else "2", True)})
    seen = {**addresses, **seen} or tails
    for kind, got in seen.items():
        # a mention without a version ("see the GNU General Public License") counts when there is no other
        names = sorted({"%s-%s-%s" % (kind, v if "." in v else v + ".0", "or-later" if later else "only")
                        for v, later in {x for x in got if x[0]} or got})
        if any(x not in TERMS for x in names):
            out.add("? the GNU %s, of no version that is known" % kind)
        elif set.intersection(*map(allowed, names)):
            out |= set(names)
        else:                             # "GPL v2 or GPL v3": a choice
            out.add(" OR ".join(names))
    out |= {n for n, t in OTHERS if t.search(s) and not (n == "Apache-2.0" and ("llvm exception" in s or EITHER.search(s)))}
    out |= {"? the licence '%s'" % m[1].strip() for m in UNDER.finditer(s) if not HEARD_OF.search(m[1])}
    # the text beside an SPDX line that names the same licences says nothing new
    same = {base(x) for t in tags if t[0] != "?" for a in parse(t) for x in a}
    kinds = {x.partition("-")[0] for x in same}
    new = lambda x: not any(x.startswith("? the GNU %s," % k) for k in kinds) if x[0] == "?" else \
        not {base(y) for a in parse(x) for y in a} <= same
    return {t for t in tags if t[0] == "?" or not permissive(t)} | {x for x in out if new(x)}


# ---- permissive licences that are only named ------------------------------

# In words without the signs of comments, in lower case. BSD alone: nobody says which one
CALLED = [(n, re.compile(t)) for n, t in (
    ("0BSD", r"(?:zero|0)[- ]clause bsd|bsd (?:zero|0)[- ]clause|\b0bsd\b"),
    ("BSD-2-Clause", r"(?:2|two)[- ]clause (?:simplified )?bsd|\bbsd[- ](?:2|two)[- ]clause|simplified bsd"),
    ("BSD-3-Clause", r"(?:3|three)[- ]clause (?:modified )?bsd|\bbsd[- ](?:3|three)[- ]clause"),
    ("BSD", r"(?<!0)\bbsd\b[^.;]{0,30}?licen[sc]|licen[sc]e(?::|d under)(?: the| a)? bsd\b|provided under bsd\b"),
    ("MIT", r"\bmit\b(?:[/ ](?:x11|expat))?(?:[- ]style)?(?: software)? licen[sc]|licen[sc]e(?::|d under)(?: the)? mit\b|licenses/mit\b|\bexpat licen[sc]"),
    ("X11", r"(?<!/)\bx11 licen[sc]"), ("curl", r"\bcurl licen[sc]"),
    ("ISC", r"\bisc licen[sc]|licen[sc]e(?::|d under)(?: the)? isc\b"), ("Zlib", r"\bzlib licen[sc]"), ("libpng-2.0", r"\blibpng licen[sc]"),
    ("BSL-1.0", r"boost software licen[sc]e|boost\.org/licen[sc]e"), ("blessing", r"in place of a legal notice, here is a blessing"))]
PERHAPS = re.compile(rb"licen[sc]e|a legal notice, here is|copyright|\(c\)|\xa9")
HOLDER = re.compile(r"(?i)copyright|\(c\) ?\d{4}|\u00a9")


def by_name(data):
    """(the permissive licences that a source file names, without their terms, as SPDX expressions, or "BSD" alone; the
    paragraphs of its comments that name one of them, or a holder of the copyright). The comments with the terms are left to
    conditions()."""
    if b"\0" in data[:4096]:
        return set(), b""
    names, kept = set(), []
    for c in (uncomment(c[0]) for c in COMMENT.finditer(data) if PERHAPS.search(c[0].lower()) and not CONDITIONS.search(c[0])):
        for p in re.split(r"\n\s*\n", c.decode("utf-8", "replace")):
            s = re.sub(r"\s+", " ", re.sub(SPDX, " ", p).lower())
            said = {x for x in map(tagged, re.findall(SPDX, p)) if x[0] != "?" and permissive(x)}
            if EITHER.search(s):
                said, s = said | {"Apache-2.0 OR MIT"}, ""
            for n, t in CALLED:
                if t.search(s):
                    said, s = said | {n}, t.sub(" ", s)
            names |= said
            if said or HOLDER.search(p):
                kept.append(p.strip("\n"))
    return (names, "\n\n".join(dict.fromkeys(kept)).encode()) if names else (set(), b"")


def credits(text):
    """The holders that the copyright lines of a text name, as words()."""
    return [plain(words(x.encode())) for x in text.decode("utf-8", "replace").split("\n") if HOLDER.search(x)]


def plain(said):
    """words() without years and what else stands around a holder's name."""
    return " ".join(x for x in re.sub(r"all rights reserved", " ", said).split()
                    if not re.fullmatch(r"\d{4}|copyright|copy|c|by|the|present|spdx|filecopyrighttext", x))
