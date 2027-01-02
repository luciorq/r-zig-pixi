#!/usr/bin/env python3
"""Tests of licences.py, notices.py and what channel.py does with them, with
small made-up packages. No network, no R, no compiler:

  python3 compat/test_notices.py

Python 3.14 or newer, standard library only."""
import hashlib, io, json, os, subprocess, sys, tarfile, tempfile, unittest, zipfile
from compression import zstd

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import licences as L
import notices as N

MIT = b"""Permission is hereby granted, free of charge, to any person obtaining a copy of this software and associated
documentation files (the "Software"), to deal in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell copies of the Software, and to permit persons to
whom the Software is furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR IMPLIED, INCLUDING BUT NOT LIMITED TO THE
WARRANTIES OF MERCHANTABILITY, FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE AUTHORS OR
COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR
OTHERWISE, ARISING FROM, OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE SOFTWARE.
"""
BSD = b"""Redistribution and use in source and binary forms, with or without modification, are permitted provided that the
following conditions are met:
1. Redistributions of source code must retain the above copyright notice, this list of conditions and the following disclaimer.
2. Redistributions in binary form must reproduce the above copyright notice, this list of conditions and the following
disclaimer in the documentation and/or other materials provided with the distribution.
3. Neither the name of ACME nor the names of its contributors may be used to endorse or promote products derived from this
software without specific prior written permission.
THIS SOFTWARE IS PROVIDED BY ACME "AS IS" AND ANY EXPRESS OR IMPLIED WARRANTIES, INCLUDING, BUT NOT LIMITED TO, THE IMPLIED
WARRANTIES OF MERCHANTABILITY AND FITNESS FOR A PARTICULAR PURPOSE ARE DISCLAIMED. IN NO EVENT SHALL ACME BE LIABLE FOR ANY
DIRECT, INDIRECT, INCIDENTAL, SPECIAL, EXEMPLARY, OR CONSEQUENTIAL DAMAGES (INCLUDING, BUT NOT LIMITED TO, PROCUREMENT OF
SUBSTITUTE GOODS OR SERVICES; LOSS OF USE, DATA, OR PROFITS; OR BUSINESS INTERRUPTION) HOWEVER CAUSED AND ON ANY THEORY OF
LIABILITY, WHETHER IN CONTRACT, STRICT LIABILITY, OR TORT (INCLUDING NEGLIGENCE OR OTHERWISE) ARISING IN ANY WAY OUT OF THE
USE OF THIS SOFTWARE, EVEN IF ADVISED OF THE POSSIBILITY OF SUCH DAMAGE.
"""
GPL = """/* %s
   This program is free software; you can redistribute it and/or modify
   it under the terms of the GNU General Public License as published by
   the Free Software Foundation; either version %s.

   You should have received a copy of the GNU General Public License
   along with this program. */
"""
LATER = "%d of the License, or\n   (at your option) any later version"
# As long as the licences, and they begin as they do
FULL = {"GPL-2": b"GNU GENERAL PUBLIC LICENSE Version 2, June 1991 " + b"word " * 2940,
        "GPL-3": b"GNU GENERAL PUBLIC LICENSE Version 3, 29 June 2007 " + b"word " * 5650,
        "AGPL-3": b"GNU AFFERO GENERAL PUBLIC LICENSE Version 3, 19 November 2007 " + b"word " * 5500,
        "LGPL-2.1": b"GNU LESSER GENERAL PUBLIC LICENSE Version 2.1, February 1999 " + b"word " * 4380,
        "Apache-2.0": b"Apache License Version 2.0, January 2004 " + b"word " * 1500, "MIT": MIT, "BSD_3_clause": BSD}
EUPL = "European Union Public License"
DB = "\n\n".join("Name: %s\nAbbrev: %s\nVersion: %s\n%s%sSPDX: %s" % x for x in (
    ("GNU General Public License", "GPL", "2", "SSS: GPL-2\n", "File: share/licenses/GPL-2\n", "GPL-2.0-only"),
    ("GNU General Public License", "GPL", "3", "SSS: GPL-3\n", "File: share/licenses/GPL-3\n", "GPL-3.0-only"),
    ("GNU Lesser General Public License", "LGPL", "2.1", "SSS: LGPL-2.1\n", "File: share/licenses/LGPL-2.1\n", "LGPL-2.1-only"),
    ("GNU Lesser General Public License", "LGPL", "3", "SSS: LGPL-3\n", "", "LGPL-3.0-only"),
    ("GNU Affero General Public License", "AGPL", "3", "SSS: AGPL-3\n", "File: share/licenses/AGPL-3\n", "AGPL-3.0-only"),
    ("Apache License", "Apache License", "2.0", "", "File: share/licenses/Apache-2.0\n", "Apache-2.0"),
    ("Mozilla Public License", "MPL", "2.0", "SSS: MPL-2.0\n", "", "MPL-2.0"),
    (EUPL, "EUPL", "1.1", "", "", "EUPL-1.1"), (EUPL, "EUPL", "1.2", "", "", "EUPL-1.2"),
    ("FreeBSD License", "FreeBSD", "", "", "", "BSD-2-Clause-FreeBSD"),
    ("MIT License", "MIT", "", "SSS: MIT\n", "File: share/licenses/MIT\nNote: template\n", "MIT"),
    ("BSD 3-clause License", "BSD 3-clause", "", "SSS: BSD_3_clause\n", "File: share/licenses/BSD_3_clause\nNote: template\n",
     "BSD-3-Clause")))


def sha(b):
    return hashlib.sha256(b).hexdigest()


def tar(files, mode):
    f = io.BytesIO()
    with tarfile.open(fileobj=f, mode=mode) as t:
        for name, data in files.items():
            i = tarfile.TarInfo(name)
            i.size = len(data)
            t.addfile(i, io.BytesIO(data))
    return f.getvalue()


SOURCE = tar({"lib-1/README": b"made up"}, "w")      # of every library here that has none of its own
SOURCE_SHA = sha(SOURCE)


def write(path, data):
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with open(path, "wb") as f:
        f.write(data)


class World:
    """A build in a temporary directory: an R, two libraries, and the packages a test adds."""
    def __init__(self, subdir="linux-64"):
        self.dir, self.subdir = tempfile.TemporaryDirectory(), subdir
        self.at = lambda *p: os.path.join(self.dir.name, *p)
        self.tables = {"binaries": ["package version built state file bytes sha256"], "sources": ["package version url sha256"],
                       "environment": ["package version build file sha256 url"]}
        self.manifest = ["#rzlibs-manifest\t1\t%s\tx\thttps://channel.example" % subdir]
        self.read = ["kind in what licence when texts remark"]
        zig = {"info/licenses/licenses/zig/" + k: b"the text of " + k.encode() for k in (
            "zig-source/LICENSE", "zig-source/lib/libcxx/LICENSE.TXT", "zig-source/lib/libcxxabi/LICENSE.TXT",
            "zig-source/lib/libunwind/LICENSE.TXT", "zig-source/lib/libc/glibc/LICENSES", "zig-source/lib/libc/mingw/COPYING",
            "building/mingw-defs/DISCLAIMER.PD")}
        src = tar({"zig-0/lib/libc/mingw/winpthreads/%s.c" % k: b"/* Copyright M. Project\n" + MIT + b"*/" for k in "ab"}, "w:xz")
        write(self.at("cache", "src", sha(src)[:16] + "-zig.tar.xz"), src)
        zig["info/licenses/licenses/zig/PROVENANCE.txt"] = \
            b"zig-version: 0.17.1\nzig-source: https://z.example/zig.tar.xz sha256:%s\n" % sha(src).encode()
        zig["info/licenses/licenses/r-zig/LICENSE"] = b"the text of r-zig"
        zig["info/recipe/recipe.yaml"] = b"recipe: {}\n"
        r = {"lib/R/share/licenses/" + k: v for k, v in {**FULL, "license.db": DB.encode()}.items()}
        r.update(("lib/R/bin/toolchain/" + k, b"") for k in {"lin": ("dso_fini.o", "cxx_libcxx.o"), "win": ("cfguard.o",)}.get(subdir[:3], ()))
        self.installed("r-zig-base", "4.6.2", r, zig)
        self.library("zig-foo", "MIT", {"libfoo.a": b"foo"}, {"foo": "Libs: -L${libdir} -lfoo\nRequires: bar >= 1\n"})
        self.library("zig-bar", "Apache-2.0", {"libbar.a": b"bar"}, {"bar": "Libs: -lbar\n"})
        self.library("zig-zlib", "Zlib", {"libz.a": b"..inflate 1.4 Copyright 1995-2026 Mark Adler .."}, {})

    def conda(self, name, version, pkg, info, build="h1_20"):
        file = "%s-%s-%s.conda" % (name, version, build)
        out = io.BytesIO()
        with zipfile.ZipFile(out, "w") as z:
            for part, files in (("pkg", pkg), ("info", info)):
                z.writestr("%s-%s.tar.zst" % (part, file[:-6]), zstd.compress(tar(files, "w")))
        write(self.at("cache", self.subdir, file), out.getvalue())
        return file, out.getvalue()

    def installed(self, name, version, pkg, info):
        """A conda package of the environment."""
        file, b = self.conda(name, version, pkg, info)
        self.tables["environment"].append("%s %s h1_20 %s %s https://channel.example/%s/%s" % (
            name, version, file, sha(b), self.subdir, file))
        return file, b

    def library(self, name, licence, archives, pc, texts=("COPYING",), sources=None, text=b""):
        if not sources:
            sources = [("https://l.example/%s-1.tar.gz" % name, SOURCE_SHA)]
            write(self.at("cache", "src", "%s-%s-1.tar.gz" % (SOURCE_SHA[:16], name)), SOURCE)
        recipe = "recipe:\n  source:\n" + "".join("  - url: %s\n    sha256: %s\n" % x for x in sources) + "  build: {}\n"
        info = {"info/index.json": json.dumps({"license": licence}).encode(), "info/recipe/rendered_recipe.yaml": recipe.encode()}
        info.update(("info/licenses/" + t, text or b"the text of %s/%s" % (name.encode(), t.encode())) for t in texts)
        pkg = {"lib/" + k: v for k, v in archives.items()} | {"lib/pkgconfig/%s.pc" % k: v.encode() for k, v in pc.items()}
        file, b = self.conda(name, "1", pkg, info, "zig_0")
        self.manifest = [x for x in self.manifest if name not in x.split("\t")]
        self.manifest += ["pkg\t%s\t1\tzig_0\t%s\t%s\t%d\t-" % (name, file, sha(b), len(b))]
        self.manifest += ["lib\t%s\t%s" % (x, name) for x in archives] + ["pc\t%s\t%s" % (x, name) for x in pc]

    def package(self, name, licence, source=(), compiled=b"", link="", more="", linking="", archive="", log="", also=(), fetched=()):
        """Its tarball, its binary and its log. compiled: what its .so holds; link: the libraries on the link line;
        archive: a static library that it installs; log: lines before the link; also: more files that it installs; fetched: those that are not in its tarball."""
        d = "Package: %s\nVersion: 1.0\nLicense: %s\n%s%s" % (name, licence, "LinkingTo: %s\n" % linking if linking else "", more)
        built = (b"\x7fELF", b"MZ", b"!<arch>")
        source = {"DESCRIPTION": d, **{"inst/" + k: v for k, v in dict(also).items() if not v.startswith(built)}, **dict(source)}
        src = tar({"%s/%s" % (name, k): v if isinstance(v, bytes) else v.encode() for k, v in source.items()}, "w:gz")
        write(self.at("cache", "src", name + "_1.0.tar.gz"), src)
        files = {name + "/DESCRIPTION": (d + "Built: R 4.6.2; x; 2026-12-31 00:00:00 UTC; unix\n").encode(), name + "/R/" + name: b"code"}
        if compiled:
            files["%s/libs/%s.so" % (name, name)] = b"\x7fELF" + compiled
        if archive:
            files["%s/lib/%s" % (name, archive)] = b"!<arch>\n"
            log += "zig-ar -rs ../inst/lib/%s a.o\n" % archive
        files.update(("%s/%s" % (name, k), v) for k, v in {**dict(also), **dict(fetched)}.items())
        if compiled or archive:
            log = "zig-cc -c a.c -o a.o\n" + log
            if compiled:
                log += "/r/bin/toolchain/zig-cc -shared -L/r/lib -o %s.so a.o %s -lR\n" % (name, link)
            write(self.at("bin", "logs", name + ".log"), log.encode())
        b = tar(files, "w:gz")
        write(self.at("bin", name + ".tar.gz"), b)
        self.tables["binaries"].append("%s 1.0 x ok %s.tar.gz %d %s" % (name, name, len(b), sha(b)))
        self.tables["sources"].append("%s 1.0 https://cran.example/src/contrib/%s_1.0.tar.gz %s" % (name, name, sha(src)))
        return {k: v for k, v in files.items()}

    def tsv(self):
        for k, rows in self.tables.items():
            write(self.at("bin", k + ".tsv"), "".join(x.replace(" ", "\t") + "\n" for x in rows).encode())
        write(self.at("manifest.tsv"), ("\n".join(self.manifest) + "\n").encode())
        write(self.at("licences.tsv"), ("\n".join(x if "\t" in x else x.replace(" ", "\t") for x in self.read) + "\n").encode())

    def notices(self, name, **options):
        """The notices of a package that package() made."""
        self.tsv()
        b = N.Build(self.at("bin"), self.at("manifest.tsv"), self.at("cache"), self.subdir, read=self.at("licences.tsv"), **options)
        with tarfile.open(self.at("bin", name + ".tar.gz")) as t:
            return b.of_package(name, {m.name: t.extractfile(m).read() for m in t})


def things(n):
    return {r[1]: r[0] for r in n.rows}


class Licences(unittest.TestCase):
    def whole(self, *licences):
        return L.whole([(str(i), x) for i, x in enumerate(licences)])[0]

    def test_what_goes_together(self):
        for line in """MIT                                     : MIT
                MIT AND Apache-2.0 AND LGPL-2.1-or-later    : MIT, LGPL-2.1-or-later, Apache-2.0
                MIT AND LGPL-3.0-or-later                   : MIT, LGPL-3.0-or-later OR GPL-2.0-or-later
                MIT                                         : MIT, MIT OR Apache-2.0
                MIT AND CDDL-1.0                            : MIT, CDDL-1.0
                EUPL-1.2 AND MIT                            : EUPL-1.2, MIT
                GPL-2.0-or-later                            : MIT, GPL-2.0-or-later
                GPL-2.0-only                                : GPL-2.0-only, MIT, LGPL-2.1-only
                GPL-2.0-only                                : GPL-2.0-only, Apache-2.0 WITH LLVM-exception
                GPL-3.0-or-later                            : MIT, GPL-2.0-or-later, Apache-2.0
                GPL-3.0-only                                : GPL-2.0-only OR GPL-3.0-only, Apache-2.0
                GPL-3.0-only                                : MIT, MIT AND Apache-2.0 AND GPL-3.0-only
                GPL-2.0-only OR GPL-3.0-only                : EUPL-1.2, GPL-2.0-or-later
                AGPL-3.0-or-later                           : MIT, AGPL-3.0-or-later, GPL-3.0-or-later
                AGPL-3.0-only                               : AGPL-3.0-only, GPL-2.0-or-later
                CECILL-2.0                                  : CECILL-2.0, MIT""".split("\n"):
            want, parts = line.split(" : ")
            with self.subTest(parts):
                self.assertEqual(self.whole(*parts.split(", ")), want.strip())

    def test_what_does_not(self):
        for parts in """GPL-2.0-only, Apache-2.0
                AGPL-3.0-only, GPL-2.0-only
                GPL-2.0-only, GPL-3.0-or-later
                GPL-2.0-only, LGPL-3.0-or-later
                GPL-2.0-only, UCAR
                GPL-2.0-or-later, CDDL-1.0
                GPL-3.0-or-later, CECILL-B
                GPL-3.0-only, BSD-4-Clause""".split("\n"):
            with self.subTest(parts), self.assertRaises(L.Conflict):
                self.whole(*parts.strip().split(", "))
        with self.assertRaises(L.Conflict) as e:          # each pair is named
            self.whole("GPL-2.0-only", "Apache-2.0", "MIT", "GPL-3.0-only")
        self.assertEqual(len(e.exception.args), 2)

    def test_what_is_not_known_is_refused(self):
        for x in ("CC-BY-NC-4.0", "", "MIT AND", "(MIT", "MIT Apache-2.0", "GPL-2.0-only WITH my-exception", "MIT OR Sleepycat", "AND MIT"):
            with self.subTest(x), self.assertRaises(L.Unread):
                L.parse(x)

    def field(self, text, files=()):
        def own_file(name, expr):
            if name not in dict(files):
                raise L.Unread(name + " is not there")
            return dict(files)[name] or expr
        return L.field_licence(text, L.r_table(DB), own_file)

    def test_the_license_field(self):
        for line in """GPL-2                  : GPL-2.0-only
                GPL (>= 2)                 : GPL-2.0-or-later
                GPL (>= 3)                 : GPL-3.0-or-later
                GPL                        : GPL-2.0-or-later
                GPL (== 2)                 : GPL-2.0-only
                GPL-2 | GPL-3              : GPL-2.0-only OR GPL-3.0-only
                LGPL (>= 2.1)              : LGPL-2.1-or-later
                AGPL-3                     : AGPL-3.0-only
                Apache License (== 2.0)    : Apache-2.0
                Apache License 2.0         : Apache-2.0
                Apache License (>= 2)      : Apache-2.0
                MPL-2.0                    : MPL-2.0
                EUPL (>= 1.1)              : EUPL-1.1 OR EUPL-1.2
                FreeBSD                    : BSD-2-Clause
                Unlimited                  : LicenseRef-Unlimited
                MIT + file LICENSE         : MIT
                file COPYING               : BSD-3-Clause AND MIT
                GPL-3 | file COPYING       : GPL-3.0-only OR (BSD-3-Clause AND MIT)
                ACM | GPL-2                : GPL-2.0-only
                file ELSEWHERE | GPL-2     : GPL-2.0-only""".split("\n"):
            text, want = map(str.strip, line.split(" : "))
            with self.subTest(text):
                self.assertEqual(self.field(text, {"LICENSE": "", "COPYING": "BSD-3-Clause AND MIT"}), want)
        for text in ("ACM", "", "file ELSEWHERE", "MIT + LICENSE", "GPL (>= 4)", "Free for academic use"):
            with self.subTest(text), self.assertRaises(L.Unread):
                self.field(text)

    def test_texts(self):
        self.assertEqual(L.text_licence(b"Copyright 2026 A. Person\n" + MIT), "MIT")
        self.assertEqual(L.text_licence(BSD), "BSD-3-Clause")
        self.assertEqual(L.text_licence(FULL["GPL-2"]), "GPL-2.0")
        self.assertIsNone(L.text_licence(FULL["GPL-2"][:2000]))                # not the whole of it
        self.assertEqual(L.text_licence(b"YEAR: 2026\nCOPYRIGHT HOLDER: A. Person and others\n"), "")
        self.assertIsNone(L.text_licence(MIT + b"The files in lib/ are licensed under the GPL."))
        self.assertIsNone(L.text_licence(b"You may look at this software."))
        self.assertEqual(L.text_key(b"Copyright 1999 X\nBe good."), L.text_key(b"(c) 2026 Y\n  BE  good.\n"))
        self.assertEqual(L.text_key(b"Copyright 1999 X\n"), "")

    def test_what_code_names(self):
        bison = GPL % ("Bison", LATER % 3) + "/* As a special exception, you may create a larger work that contains part " \
            "or all of the Bison parser skeleton */\n"
        later, only = {"GPL-2.0-or-later"}, {"GPL-2.0-only"}
        for text, want in (
                (GPL % ("x", LATER % 2), later),
                (GPL % ("x", "2 of the License"), only),
                (GPL % ("x", LATER % 2) + GPL % ("y", "2 of the License"), later | only),
                (bison, set()),
                (bison + GPL % ("the grammar", "2 of the License"), only),
                ("// License: GPL-2", only),
                ("# licensed under the GPL (>= 2)", later),
                ("// Released under the GPL.", later),
                ("licensed under a choice of GPLv2 or GPLv3", {"GPL-2.0-only OR GPL-3.0-only"}),
                (GPL % ("x", "2 or 3 of the License\n   (at your option)"), {"GPL-2.0-only OR GPL-3.0-only"}),
                ("#' under the terms of the GNU General\n#' Public License, version 2", only),
                ("License, go to https://www.r-project.org/Licenses/GPL-2. " + GPL % ("x", LATER % 2), later),
                ("the GNU General Public License", {"? the GNU GPL, of no version that is known"}),
                ("Licensed under the Apache License, Version 2.0", {"Apache-2.0"}),
                ("Licensed under the Apache License, Version 2.0, or the MIT License at your option.", set()),
                ("* Version: MPL 1.1/GPL 2.0/LGPL 2.1\n * ... the GNU General Public License Version 2 or later ...\n"
                 " * the terms of any one of the MPL, the GPL or the LGPL.", {"MPL-1.1 OR GPL-2.0-or-later OR LGPL-2.1-or-later"}),
                ("/* SPDX-License-Identifier: GPL-2.0+ OR MIT */", set()),
                ("// SPDX-License-Identifier: GPL-2.0", only),
                ("// SPDX-License-Identifier: GPL-2.0-only OR Foo", only),
                ("// SPDX-License-Identifier: GPL-2.0-only AND Foo", {"? an SPDX line that says 'GPL-2.0-only AND Foo'"}),
                ("// SPDX-License-Identifier: Foo", {"? an SPDX line that says 'Foo'"}),
                ("# from the web, CC BY-SA 4.0", {"? a Creative Commons licence"}),
                ("! for non-commercial use, see the licence", {"? a limit to non-commercial use"}),
                ("// Released under the GPL (version 2, or later, at your option)", later),
                (GPL.replace("General Public License as", "Lesser General Public License as") % ("x", LATER % 3), {"LGPL-3.0-or-later"}),
                ("see the GNU General Public License for more details", {"? the GNU GPL, of no version that is known"}),
                ("/*! HTML5 Shiv 3.7.2 | MIT/GPL2 Licensed */", set()),
                ("Dual licenced under the MIT license or GPLv3.", set()),
                ("MIT, and the plugin is licensed under GPL2", only),
                ("This code is for academic use only", {"? a limit to non-commercial use"}),
                ("/* CC BY 4.0 licence */", {"CC-BY-4.0"}),
                ("(Icons: CC BY 4.0, Fonts: SIL OFL 1.1, Code: MIT License)", {"CC-BY-4.0", "? the SIL Open Font License"}),
                # an SPDX line does not end the reading
                ("// SPDX-License-Identifier: MIT\n// parts by C. V. under a CC-BY 3.0 licence", {"? a Creative Commons licence"}),
                ("// SPDX-License-Identifier: MIT\n// taken from Abseil, licensed under the Apache License 2.0", {"Apache-2.0"}),
                ("/* SPDX-License-Identifier: LGPL-2.1-or-later */\n" + GPL.replace("General Public License as", "Lesser General Public License as")
                 % ("x", LATER.replace("%d", "2.1")), {"LGPL-2.1-or-later"}),
                ("// used under CC BY http://creativecommons.org/licenses/by/4.0/", {"CC-BY-4.0"}),
                # a licence that is not known, or not by this name
                ("| This source file is subject to version 3.01 of the PHP license,", {"? the PHP License"}),
                ("/* Subject to the terms of the Frobnicate License. */", {"? the licence 'the terms of the frobnicate'"}),
                ("released under this license, see the file; under the same license, under the terms of the license", set()),
                ("under the Artistic License 2.0", {"Artistic-2.0"}), ("the same terms as Perl, the Artistic License", {"? the Artistic License"}),
                # code of R
                ("// Copied from src/main/summary.c with the following changes", later),
                ("# This is taken directly from base::loadNamespace()", later),
                ("// taken from https://github.com/wch/r-source/blob/1/src/main/coerce.c", later),
                ("// copy the result from base layer", set()),
                ("int main() {}", set())):
            with self.subTest(text[:60]):
                self.assertEqual(L.statements(text.encode()), want)

    def test_licences_that_are_only_named(self):
        for text, names, kept in (
                (b"// httplib.h\n//\n//  Copyright (c) 2026 Y. Hirose. All rights reserved.\n//  MIT License\n//\n\nint a;", {"MIT"}, b"Y. Hirose"),
                (b"/* SPDX-License-Identifier: MIT */\n/* Copyright \xc2\xa9 2022 M. Bachmann */\n", {"MIT"}, b"M. Bachmann"),
                (b"/**\n * fast\n *\n * Note: this file is under and MIT license\n */\n\n/**\n * Copyright &copy; 2007, N. G.\n */", {"MIT"}, b"N. G."),
                (b"/* (c) 2011 a.example under <http://www.opensource.org/licenses/mit-license> */", {"MIT"}, b"a.example"),
                (b"// Licensed under Apache-2.0 or MIT, at your option. Copyright X", {"Apache-2.0 OR MIT"}, b"Copyright X"),
                (b"// released under the BSD license", {"BSD"}, b""), (b"/* BSD 2-Clause License */", {"BSD-2-Clause"}, b""),
                (b"// Distributed under the Boost Software License, Version 1.0.", {"BSL-1.0"}, b""),
                (b"/* The author disclaims copyright to this source code. In place of\n** a legal notice, here is a blessing: */", {"blessing"}, b""),
                (b"/* Copyright X. MIT License\n" + MIT + b"*/", set(), b""),              # with its terms: conditions() has it
                (b"// Copyright X. License: GPL-2", set(), b""), (b"int mit_license;", set(), b"")):
            with self.subTest(text[:60]):
                got = L.by_name(text)
                self.assertEqual(got[0], names)
                self.assertIn(kept, got[1])
        long = b"/*\n * Copyright 2026 A\n * MIT License\n *\n * What it does, in many words.\n */"
        self.assertEqual(L.by_name(long)[1], b" Copyright 2026 A\n MIT License")           # not what it does
        self.assertEqual(L.credits(b"Copyright (c) 2001-2026, A. Person <a@b.d>. All rights reserved.\nMIT\n(c) 2020 B"), ["a person a b d", "b"])

    def test_a_choice_of_the_library(self):
        both = {"LGPL-2.1-only", "MPL-1.1"}
        self.assertEqual(L.beyond("LGPL-2.1-only OR MPL-1.1", both | {"Apache-2.0"}), {"Apache-2.0"})
        self.assertEqual(L.beyond("LGPL-2.1-only OR MPL-1.1", {"MPL-1.1"}), {"MPL-1.1"})      # this file gives no choice
        self.assertEqual(L.beyond("MIT AND MPL-1.1", both), both)

    def test_notices_in_code(self):
        c = b"/* a.c\n *\n * Copyright 2026 A. Person\n" + b"".join(b" * " + x + b"\n" for x in MIT.split(b"\n"))
        c += b" */\nint a;\n/* more */\n"
        f = b"C  f.f\n" + b"".join(b"C  " + x + b"\n" for x in BSD.split(b"\n")) + b"      END\n"
        self.assertEqual([L.text_licence(x) for x in L.conditions(c + f)], ["MIT", "BSD-3-Clause"])
        self.assertIn(b"A. Person", L.conditions(c)[0])
        self.assertEqual(L.conditions(b"#' Redistribution and use in all forms\n#' is fine\nf <- 1\n"),
                         [b" Redistribution and use in all forms\n is fine"])
        self.assertEqual(L.conditions(b"/* nothing */ int a;"), [])


class Packages(unittest.TestCase):
    def setUp(self):
        self.w = World()
        self.addCleanup(self.w.dir.cleanup)

    def good(self, n, licence):
        self.assertEqual((n.refused, n.licence), ([], licence))
        for r in n.rows:                                   # every text that a row names is there, and every address
            self.assertTrue(r[6] and (r[7] or "r-zig's" in r[1]), r)
            for t in r[8].split():
                self.assertIn(t, n.files)

    def refused(self, n, text):
        self.assertTrue(any(text in x for x in n.refused), n.refused)
        self.assertIn(b"# REFUSED: ", n.files["INSIDE.tsv"])

    def test_no_compiled_code(self):
        self.w.package("plain", "GPL (>= 2)", {"inst/COPYRIGHTS": "(c) A. Person", "R/a.R": "x", "src/COPYING.txt": "see above",
                                               "AUTHORS": "A. Person"})
        n = self.w.notices("plain")
        self.good(n, "GPL-2.0-or-later")
        self.assertEqual(things(n), {"plain": "package"})
        self.assertEqual(sorted(n.files), ["INSIDE.tsv", "LICENSES/plain/AUTHORS", "LICENSES/plain/inst/COPYRIGHTS",
                                           "LICENSES/plain/src/COPYING.txt", "LICENSES/standard/GPL-2.0"])
        self.assertIn("https://cran.example/src/contrib/plain_1.0.tar.gz", n.rows[0])

    def test_template(self):
        self.w.package("mit", "MIT + file LICENSE", {"LICENSE": "YEAR: 2026\nCOPYRIGHT HOLDER: A. Person"})
        n = self.w.notices("mit")
        self.good(n, "MIT")
        self.assertEqual(n.rows[0][8], "LICENSES/mit/LICENSE LICENSES/standard/MIT")

    def test_libraries(self):
        self.w.package("links", "MIT", compiled=b"x", link="-L/r/zig-libs/x/lib -lfoo -lm")
        n = self.w.notices("links")
        self.good(n, "MIT AND Apache-2.0")                 # zig-bar comes by foo.pc
        self.assertEqual([r[1] for r in n.rows], ["links", "zig-bar", "zig-foo", "compiler_rt (zig)",
                                                  "r-zig's link objects (dso_fini.o)", "glibc (zig)"])
        row = n.rows[2]
        self.assertEqual(row[:5], ("static library", "zig-foo", "1", "MIT", "zig-foo-1-zig_0.conda"))
        self.assertEqual((row[6], row[7]), ("https://l.example/zig-foo-1.tar.gz", SOURCE_SHA))
        self.assertEqual(n.files["LICENSES/zig-foo/COPYING"], b"the text of zig-foo/COPYING")

    def test_sources_of_a_staged_build(self):
        """flang-rt and R's recommended packages: their recipes have the sources of the build that several packages are taken from."""
        recipe = "recipe:\n  package: {}\n  staging_caches:\n  - name: x\n    build: {}\n    source:\n%s  inherits_from:\n  - x\nsystem: {}\n"
        r_src = "    - url:\n      - https://r.example/R-4/R-4.6.2.tar.gz\n      - https://cloud.example/R-4.6.2.tar.gz\n      sha256: " + "4" * 64 + \
            "\n      target_directory: R-src\n    - path: ../scripts\n"
        llvm = "    - url: https://l.example/llvm.tar.gz\n      sha256: " + "6" * 64 + "\n      patches:\n      - a.patch\n"
        at = "lib/R/library/Matrix/"
        matrix = {at + "DESCRIPTION": b"Package: Matrix\nVersion: 1.7-5\nLicense: GPL (>= 2) | file LICENCE\nPriority: recommended\n",
                  at + "LICENCE": b"see DESCRIPTION", at + "R/Matrix": b"code"}
        for source, want in ((recipe % (r_src + llvm), ""), (recipe % "    - path: ../R\n", "does not name R's source")):
            self.w.tables["environment"] = self.w.tables["environment"][:2]
            self.w.installed("r-zig-recommended", "4.6.2", matrix, {N.RECIPE: source.encode()})
            self.w.installed("flang-rt-zig", "23.1.5", {}, {N.RECIPE: (recipe % llvm).encode(), "info/licenses/LICENSE.TXT": b"llvm's"})
            self.w.read = self.w.read[:1] + ["text\t%s\tMatrix\t-\t\t\t" % L.text_key(b"see DESCRIPTION")]
            self.w.package("f" + str(len(want)), "GPL-3", compiled=b"x", linking="Matrix", link="-lflang_rt.runtime")
            n = self.w.notices("f" + str(len(want)))
            if want:
                self.refused(n, want)
                continue
            self.good(n, "GPL-3.0-only")
            self.assertIn(("Matrix", "https://r.example/R-4/R-4.6.2.tar.gz", "4" * 64), [(r[1], *r[6:8]) for r in n.rows])
            self.assertIn(("flang-rt", "https://l.example/llvm.tar.gz", "6" * 64), [(r[1], *r[6:8]) for r in n.rows])
        self.w.package("g", "GPL-3", compiled=b"x", link="-lflang_rt.runtime")
        self.good(self.w.notices("g"), "GPL-3.0-only")
        self.w.tables["environment"] = self.w.tables["environment"][:2]
        self.w.installed("flang-rt-zig", "23.1.5", {}, {N.RECIPE: b"recipe: {}\n", "info/licenses/LICENSE.TXT": b"llvm's"})
        self.refused(self.w.notices("g"), "its recipe names no source")

    def test_the_library_of_the_environment(self):
        """What was linked is the environment's, when the manifest names another build."""
        file, b = self.w.installed("zig-foo", "2", {"lib/libfoo.a": b"", "lib/pkgconfig/foo.pc": b"Libs: -lfoo\n"}, {
            "info/index.json": b'{"license": "ISC"}', "info/licenses/LICENSE": b"its text",
            "info/recipe/rendered_recipe.yaml": b"  source:\n  - url: https://l.example/foo-2.tar.gz\n    sha256: " + SOURCE_SHA.encode() + b"\n"})
        write(self.w.at("cache", "src", SOURCE_SHA[:16] + "-foo-2.tar.gz"), SOURCE)
        self.w.package("links", "MIT", compiled=b"x", link="-lfoo")
        n = self.w.notices("links")
        self.good(n, "MIT AND ISC")
        self.assertIn(("static library", "zig-foo", "2", "ISC", file, sha(b), "https://l.example/foo-2.tar.gz"), [r[:7] for r in n.rows])

    def test_a_library_that_the_log_does_not_name(self):
        z = b"deflate 1.4 Copyright 1995-2026 Jean-loup Gailly and Mark Adler"
        self.w.library("zig-zlib", "Zlib", {"libz.a": b".." + z + b"\0"}, {})
        self.w.package("quiet", "MIT", compiled=z)
        self.w.package("own", "MIT", {"src/deflate.c": b'const char c[] = " ' + z + b' ";'}, compiled=z)
        self.assertIn("zig-zlib", things(self.w.notices("quiet")))
        self.assertNotIn("zig-zlib", things(self.w.notices("own")))

    def test_platforms(self):
        for subdir, want, own in (("linux-64", ["glibc (zig)"], ["r-zig's link objects (cxx_libcxx.o, dso_fini.o)"]),
                                  ("osx-arm64", [], []), ("win-64", ["mingw-w64 (zig)"], ["r-zig's link objects (cfguard.o)"])):
            with self.subTest(subdir):
                w = World(subdir)
                self.addCleanup(w.dir.cleanup)
                w.package("links", "MIT", compiled=b"x", link="-L C:/r/zig-libs/x/lib -lfoo -lWs2_32 -lc++")
                n = w.notices("links")
                self.good(n, "MIT AND Apache-2.0")
                self.assertEqual([r[1] for r in n.rows if r[0] == "C library start files"], want)
                self.assertEqual([x for x in things(n) if "r-zig's" in x], own)
                self.assertIn("libc++, libc++abi, libunwind (zig)", things(n))
        self.assertEqual(n.files["LICENSES/r-zig/LICENSE"], b"the text of r-zig")
        text = n.files["LICENSES/zig/mingw-w64/in-source-files.txt"]          # the last one is Windows
        self.assertTrue(text.startswith(b"==== winpthreads/a.c, and 1 files more\n\n Copyright M. Project\nPermission is"), text[:99])

    def test_headers(self):
        self.w.package("Heads", "GPL (>= 2)", {"inst/include/x.h": "// SPDX-License-Identifier: Apache-2.0",
                                               "src/y.c": "// SPDX-License-Identifier: CDDL-1.0", "R/z.R": "# License: AGPL-3"})
        self.w.package("uses", "MIT", compiled=b"x", linking="Heads (>= 0.1)")
        self.w.package("old", "GPL-2", compiled=b"x", linking="Heads")
        n = self.w.notices("uses")
        self.good(n, "GPL-3.0-or-later")
        self.assertEqual(things(n)["Heads"], "headers of an R package")
        self.assertEqual(things(n)["Heads: inst/include/x.h"], "bundled part")
        self.assertIn("LICENSES/standard/GPL-3.0", n.files)
        self.refused(self.w.notices("old"), "old (GPL-2.0-only) and Heads: inst/include/x.h (Apache-2.0) cannot go into one binary")

    def test_the_static_library_of_a_package(self):
        sun = {"src/sun/LICENSE": BSD, "src/sun/s.c": "// SPDX-License-Identifier: MPL-2.0"}
        self.w.package("Loaded", "GPL-3", archive="libloaded.so")
        self.w.package("loads", "MIT", compiled=b"x", link="-L/b/lib/Loaded/lib -lloaded")
        self.good(self.w.notices("loads"), "MIT")
        self.w.package("StanLike", "MIT", sun, archive="libfoo.a")           # the name of a zig-* library
        n = self.w.notices("StanLike")
        self.good(n, "MIT AND BSD-3-Clause AND MPL-2.0")
        self.assertEqual(things(n), {"StanLike": "package", "StanLike: src/sun": "bundled part", "StanLike: src/sun/s.c": "bundled part"})
        for name, link in (("by_l", "-L/b/lib/StanLike/lib/ -lfoo"), ("by_path", "/b/lib/StanLike/lib/libfoo.a")):
            self.w.package(name, "MIT", compiled=b"x", link=link, linking="StanLike")
            n = self.w.notices(name)
            self.good(n, "MIT AND BSD-3-Clause AND MPL-2.0")
            self.assertEqual([r[:2] for r in n.rows if "zig" not in r[1]], [
                ("package", name), ("headers of an R package", "StanLike"), ("static library", "StanLike"),
                ("bundled part", "StanLike: src/sun"), ("bundled part", "StanLike: src/sun/s.c")])
            self.assertNotIn("zig-foo", things(n))

    def test_parts(self):
        mit = b"/* Copyright 2026 B. Person\n" + MIT + b"*/\n"
        self.w.package("parts", "MIT", {
            "src/lib/LICENSE": BSD, "src/same/LICENSE": MIT, "src/COPYING": MIT, "src/a.c": mit, "src/b.c": GPL % ("b", LATER % 2),
            "src/tests/COPYING": "not read, and not asked for", "src/in.tar.gz": tar({"in/c.c": b"/* " + BSD + b" */"}, "w:gz"),
            "src/vendor/Inner/DESCRIPTION": "Package: Inner\nVersion: 3\nLicense: GPL-3\n"}, compiled=b"x")
        n = self.w.notices("parts")
        self.good(n, "GPL-3.0-only")
        self.assertEqual([r[1:4] for r in n.rows if r[0] == "bundled part"], [
            ("parts: src/vendor/Inner", "3", "GPL-3.0-only"), ("parts: src/lib", "", "BSD-3-Clause"), ("parts: src/same", "", "MIT"),
            ("parts: src/in.tar.gz/in/c.c", "", "BSD-3-Clause"), ("parts: src/b.c", "", "GPL-2.0-or-later")])
        text = n.files["LICENSES/parts/in-source-files.txt"]
        self.assertIn(b"==== src/a.c\n", text)
        self.assertIn(b"B. Person", text)
        self.assertIn(b"==== src/in.tar.gz/in/c.c\n", text)

    def test_conflict_and_the_way_out(self):
        self.w.package("sock", "GPL-2", compiled=b"x", link="-lbar")
        n = self.w.notices("sock")
        self.refused(n, "sock (GPL-2.0-only) and zig-bar (Apache-2.0) cannot go into one binary")
        self.assertEqual(n.licence, "")
        n = self.w.notices("sock", allow=[("sock", "its author allows the link")])
        self.good(n, "GPL-2.0-only AND Apache-2.0")
        self.assertIn(b"# let through by hand: sock (GPL-2.0-only) and zig-bar (Apache-2.0) cannot go into one binary. "
                      b"The reason given: its author allows the link\n", n.files["INSIDE.tsv"])

    def test_what_nobody_has_read(self):
        odd = b"Copyright 2026 C. Person\nYou may use this when the moon is full."
        self.w.package("odd", "MIT", {"src/moon/LICENSE": odd, "src/u.f": "C non-commercial use only, see the licence"}, compiled=b"x")
        n = self.w.notices("odd", allow=[("odd", "no way out")])
        self.refused(n, "odd/src/moon/LICENSE has not been read")
        self.refused(n, "odd/src/u.f names a limit to non-commercial use")
        self.w.read += ["text\t%s\todd\tMPL-2.0\t\t\t" % L.text_key(odd), "file\todd\tsrc/u.f\t-\t? a limit to non-commercial use\t\t"]
        n = self.w.notices("odd")
        self.good(n, "MIT AND MPL-2.0")
        self.assertIn("LICENSES/standard/MPL-2.0", n.files)    # kept beside notices.py: R has no text of it
        self.w.package("boost", "MIT", {"src/x/LICENSE": "Boost, see www.boost.org"}, compiled=b"x")
        self.w.read.append("file\tboost\tsrc/x/LICENSE\tBSL-1.0\t\t\t")
        self.good(n := self.w.notices("boost"), "MIT AND BSL-1.0")
        self.assertIn("LICENSES/standard/BSL-1.0", n.files)

    def test_r_code(self):
        """Its comments are not in the binary, and its licence counts."""
        r = {"R/a.R": "# released under the GPL (>= 2)\na <- 1\n",
             "R/unix/b.r": b"#' Copyright B. Person\n#' " + MIT.replace(b"\n", b"\n#' ")}
        self.w.package("plain", "MIT", r)
        self.w.package("comp", "MIT", r, compiled=b"x")
        self.w.package("nest", "MIT", {"src/library/inner/R/c.R": "# License: GPL-3\n"}, compiled=b"x")
        for name in ("plain", "comp"):
            n = self.w.notices(name)
            self.good(n, "GPL-2.0-or-later")
            self.assertEqual(things(n)[name + ": R/a.R"], "bundled part")
            self.assertIn(b"==== R/unix/b.r\n\n Copyright B. Person\n", n.files["LICENSES/%s/in-source-files.txt" % name])
        self.good(self.w.notices("nest"), "GPL-3.0-only")

    def test_libraries_of_its_own(self):
        """A library that is no zig-* package has to be made by the package, and the log has to show it."""
        make = {"src/Makevars": "PKG_LIBS = -Lown -lstatown\nown/libstatown.a: own/a.o\n\t@$(AR) crs $@ $^\n"}
        objects = "zig-cc -c own/a.c -o own/a.o\n"
        for i, (log, link, source, want) in enumerate((
                ("", "\\\n  -lfoo", {}, ""),                                   # goes on in the next line
                ("", "\\\n  -lwhat", {}, "it links -lwhat, which is no zig-* library"),
                ("", "@/b/src/x/src/.rzig/objects.rsp", {}, ""),
                ("", "@/b/more.rsp", {}, "it links what more.rsp lists"),
                ("", "-install_name @rpath/x.dylib", {}, ""),
                ("", "/opt/lib/libwhat.a", {}, "it links libwhat.a, which is in no zig-* package"),
                ("", "/r/zig-libs/x/lib/libnew.a", {}, "it links libnew.a, which is in no zig-* package"),
                ("", "/r/zig-libs/x/lib/libfoo.a", {}, ""),
                ("/r/zig-ar rcs own/libown.a \\\n  own/a.o\n", "own/libown.a -Lown -lown", {}, ""),
                ("zig-ar x /opt/libwhat.a\nzig-ar rcs libown.a what.o\n", "-L. -lown", {}, "an archiver that takes code from libwhat.a"),
                ("zig-ar rcs libown.a a.o /opt/libwhat.a\n", "-L. -lown", {}, "an archiver that takes code from libwhat.a"),
                ("[  9%] Linking CXX static library libabsl.a\n", "/tmp/b/lib/libabsl.a", {}, ""),
                (objects, "-Lown -lstatown", make, ""),
                (objects, "-Lown -lstatown", {}, "it links -lstatown"),
                ("zig-cc -c own/a.c -o other/a.o\n", "-Lown -lstatown", make, "it links -lstatown"),
                (objects, "-Lown -lstatown -lwhat", make, "it links -lwhat"))):
            with self.subTest(link=link, log=log):
                name = "p%d" % i
                self.w.package(name, "MIT", source, compiled=b"x", link=link, log=log)
                n = self.w.notices(name)
                if want:
                    self.refused(n, want)
                else:
                    self.assertEqual(n.refused, [])
                    self.assertEqual("zig-foo" in things(n), "foo" in link)

    def test_crates(self):
        """Those that the tarball brings, and no others."""
        cargo = "[package]\nname = '%s'\nversion = '1.0.0'\nlicense = '%s'\n"
        crate = {"src/rs/vendor/dep/Cargo.toml": cargo % ("dep", "MPL-2.0"), "src/rs/vendor/dep/LICENSE": "its terms",
                 "src/rs/vendor/plotters/Cargo.toml": cargo % ("plotters", "MIT"), "src/rs/vendor/plotters/LICENSE": "../LICENSE",
                 "src/rs/vendor/rest/Cargo.toml": cargo % ("rest", "GPL-3.0-only")}
        own = "cargo build --release\n   Compiling dep v1.0.0\n   Compiling my-rs v1.0.0 (/b/src/rs)\n"
        self.w.installed("rust-std-x", "1.100.0", {}, {"info/licenses/LICENSE-MIT": MIT})
        write(self.w.at("cache", "src", "rustc-1.100.0-src.tar.xz.sha256"), b"9" * 64 + b"  rustc-1.100.0-src.tar.xz\n")
        for name, log, want in (
                ("rs", own, ""), ("quiet", "cargo build --quiet\n", "cargo ran, and its log does not show which crates it compiled"),
                ("git", own + "   Compiling g v1.0.0 (https://g.example/g#1)\n", "the crate g 1.0.0 was compiled, and is not in the tarball"),
                ("path", "   Compiling plotters v1.0.0\n", "plotters-1.0.0/LICENSE is no text, only the path ../LICENSE")):
            self.w.package(name, "MIT", crate, compiled=b"x", link="-Lrs/target -lmy_rs" if name == "rs" else "", log=log)
            n = self.w.notices(name)
            if want:
                self.refused(n, want)
            else:
                self.good(n, "MIT AND MPL-2.0")
                self.assertIn(("bundled part", "rs: crate dep", "1.0.0", "MPL-2.0"), [r[:4] for r in n.rows])
                self.assertEqual(n.files["LICENSES/crates/dep-1.0.0/LICENSE"], b"its terms")
                self.assertIn(("compiler runtime", "Rust's standard library", "1.100.0"), [r[:3] for r in n.rows])

        self.w.read.append("file\tcrate plotters\tLICENSE\tMIT\t\tplotters.txt\t")
        n = self.w.notices("path")
        self.good(n, "MIT")
        self.assertIn(b"Hao Hou", n.files["LICENSES/crates/plotters-1.0.0/plotters.txt"])

    def test_every_compiled_file(self):
        """The log has to show how each came about."""
        zip_exe = b"MZ the program"
        self.w.package("whole", "MIT", compiled=b"x", log="zig-cc t.c \\\n  -o tools/t\n", also={"bin/t.exe": b"MZ t"})
        self.good(self.w.notices("whole"), "MIT")
        self.w.package("half", "MIT", compiled=b"x", log="mv half.so half2.so\n",
                       also={"libs/x64/half2.dll": b"MZ 2", "bin/zip.exe": zip_exe})
        n = self.w.notices("half")
        self.refused(n, "its log does not show how libs/x64/half2.dll was made")
        self.refused(n, "its log does not show how bin/zip.exe was made")
        self.w.read.append("made\thalf\tlibs/*half2.*\t-\tmv half.so\t\t")
        self.w.installed("r-zig-build-tools", "4.6.2", {
            "lib/R/bin/toolchain/usr/LICENSES/zip/LICENSE": b"zip's terms", "lib/R/bin/toolchain/usr/LICENSES/zip/SOURCE": b"altered by r-zig",
            "lib/R/bin/toolchain/usr/LICENSES/make/COPYING": b"make's terms",
            "lib/R/bin/toolchain/usr/SOURCES": ("package: make\nversion: 4\nlicense: GPL-3.0-or-later\nfile: make.exe -> bin/make.exe %s\n\n"
                "package: zip\nversion: 3.0\nurl: https://z.example/zip30.tar.gz\nsha256: %s\nlicense: Info-ZIP\n"
                "file: zip.exe -> bin/zip.exe %s\n" % ("0" * 64, "3" * 64, sha(zip_exe))).encode()}, {})
        n = self.w.notices("half")
        self.good(n, "MIT")
        self.assertIn(("bundled part", "half: bin/zip.exe (not linked)", "3.0", "Info-ZIP"), [r[:4] for r in n.rows])
        self.assertEqual(n.files["LICENSES/r-zig-build-tools/zip/LICENSE"], b"zip's terms")
        self.assertEqual(n.files["LICENSES/r-zig-build-tools/zip/SOURCE"], b"altered by r-zig")
        self.assertNotIn("LICENSES/r-zig-build-tools/make/COPYING", n.files)
        self.w.package("static", "MIT", compiled=b"x", also={"lib/libs.a": b"!<arch>"})
        self.refused(self.w.notices("static"), "its log does not show how lib/libs.a was made")
        self.w.package("later", "MIT", compiled=b"x", also={"libs/x64/half2.dll": b"MZ 2"})
        self.w.read.append("made\tlater\tlibs/*half2.*\t-\tmv half.so\t\t")          # this log does not say so
        self.refused(self.w.notices("later"), "its log does not show how libs/x64/half2.dll was made")

    def test_rows_hold_only_when(self):
        self.w.package("either", "MIT", {"tools/big/LICENSE": "strange terms"}, compiled=b"x", link="-lfoo")
        self.w.package("none", "MIT", {"tools/big/LICENSE": "strange terms"}, compiled=b"x")
        self.w.read += ["file\teither\ttools/*\t-\tzig-foo\t\t", "file\tnone\ttools/*\t-\tzig-foo\t\t"]
        self.good(self.w.notices("either"), "MIT AND Apache-2.0")
        self.refused(self.w.notices("none"), "none/tools/big/LICENSE has not been read")

    def test_data_beside_the_program(self):
        self.w.package("font", "GPL-3", {"inst/fonts/LICENSE": "a font"}, compiled=b"x")
        self.w.read.append("text\t%s\tfont\t+OFL-1.1\t\t\t" % L.text_key(b"a font"))
        n = self.w.notices("font")
        self.good(n, "GPL-3.0-only")
        self.assertIn(("bundled part", "font: inst/fonts/LICENSE (not linked)", "", "OFL-1.1"), [r[:4] for r in n.rows])

    def test_parts_of_a_library(self):
        src = tar({"m-1/third/LICENSE": b"third's terms", "m-1/x.h": b"/* x\n permission to all */\nint x;"}, "w:gz")
        write(self.w.at("cache", "src", sha(src)[:16] + "-m-1.tar.gz"), src)
        self.w.library("zig-many", "MIT", {"libmany.a": b""}, {},
                       sources=[("https://l.example/m-1.tar.gz", sha(src)), ("https://l.example/data.zip", "8" * 64)])
        self.w.package("many", "MIT", compiled=b"x", link="-lmany")
        self.refused(self.w.notices("many"), "zig-many is made from data.zip too, and licences.tsv has no part row for it")
        self.w.read += ["part\tzig-many\tthird\tISC\t\tm-*!third/LICENSE\t", "part\tzig-many\tx\tHPND\t\tm-*!x.h#\t",
                        "part\tzig-many\tdata\t=\t\tdata.zip\t", "part\tzig-many\telsewhere\tCDDL-1.0\twin-*\tm-*!none\t"]
        n = self.w.notices("many")
        self.good(n, "MIT AND HPND AND ISC")
        self.assertEqual(n.files["LICENSES/zig-many/third/third/LICENSE"], b"third's terms")
        self.assertEqual(n.files["LICENSES/zig-many/x/x.h"], b"/* x\n permission to all */\n")
        self.assertIn("zig-many: data", things(n))

    def test_what_a_library_is_compiled_from(self):
        """The notices and licences in its source files: of those that its object files have the names of, and what these include."""
        def ar(*names):
            head = lambda name, size: b"%-16s%-12d%-6d%-6d%-8s%-10d`\n" % (name, 0, 0, 0, b"644", size)
            long = b"".join(n + b"/\n" for n in names)
            out = b"!<arch>\n" + head(b"/", 4) + b"\0" * 4 + head(b"//", len(long)) + long + b"\n" * (len(long) % 2)
            at = 0
            for n in names:
                out, at = out + head(b"/%d" % at, 3) + b"obj\n", at + len(n) + 2
            return out
        mit = lambda who: b"/* Copyright %s\n%s*/\n" % (who, MIT)
        src = tar({"m-1/src/a.c": b'#include "sub/h.h"\n' + mit(b"Mr. A"), "m-1/src/sub/h.h": mit(b"Mrs. H"), "m-1/other/h.h": mit(b"Nobody"),
                   "m-1/tests/a.c": mit(b"a test"), "m-1/src/not.c": "// License: AGPL-3".encode(), "m-1/plug/parsec.c": (GPL % ("parsec", "2 of the License")).encode(),
                   "m-1/src/apache.cpp": b"/* Copyright B. Savric\n * Licensed under the Apache License, Version 2.0 */\n", "m-1/src/odd.c": b"// non-commercial use only",
                   "m-1/prog/a_prog.c": b"// License: GPL-3"}, "w")
        write(self.w.at("cache", "src", sha(src)[:16] + "-m-1.tar.gz"), src)
        where = [("https://l.example/m-1.tar.gz", sha(src))]
        self.assertEqual(N.members(ar(b"libm_la-a.o", b"b.o")), {"libm_la-a.o", "b.o"})
        self.w.library("zig-m", "MIT", {"libm1.a": ar(b"libm_la-a.o", b"apache.cpp.o")}, {}, sources=where)
        self.w.package("uses", "MIT", compiled=b"x", link="-lm1")
        n = self.w.notices("uses")
        self.good(n, "MIT AND Apache-2.0")
        self.assertEqual(things(n)["zig-m: src/apache.cpp"], "bundled part")
        text = n.files["LICENSES/zig-m/in-source-files.txt"]
        self.assertEqual([x for x in (b"Mr. A", b"Mrs. H", b"B. Savric", b"Nobody", b"a test") if x in text], [b"Mr. A", b"Mrs. H", b"B. Savric"])
        self.assertIn("LICENSES/zig-m/in-source-files.txt", n.rows[1][8])
        self.w.package("two", "GPL-2", compiled=b"x", link="-lm1")                # as lwgeom with PROJ
        self.refused(self.w.notices("two"), "two (GPL-2.0-only) and zig-m: src/apache.cpp (Apache-2.0) cannot go into one binary")
        self.w.library("zig-m", "MIT", {"libm1.a": ar(b"parsec.c.obj")}, {}, sources=where)      # as MariaDB's library with OpenSSL
        self.w.package("db", "MIT", compiled=b"x", link="-lm1 -lbar")
        self.refused(self.w.notices("db"), "zig-bar (Apache-2.0) and zig-m: plug/parsec.c (GPL-2.0-only) cannot go into one binary")
        self.w.library("zig-m", "MIT", {"libm1.a": ar(b"odd.ao")}, {}, sources=where)
        self.refused(self.w.notices("uses"), "zig-m/src/odd.c names a limit to non-commercial use")
        self.w.library("zig-m", "MIT", {"libm1.a": ar(b"a_prog.o")}, {}, sources=where)
        self.good(self.w.notices("uses"), "GPL-3.0-only")
        self.w.read.append("file\tzig-m\tprog/*\t-\t\t\tthe program, not the library")
        self.good(self.w.notices("uses"), "MIT")

    def test_the_names_of_object_files(self):
        head = lambda name, size: b"%-16s%-12d%-6d%-6d%-8s%-10d`\n" % (name, 0, 0, 0, b"644", size)
        bsd = b"!<arch>\n" + head(b"#1/20", 23) + b"__.SYMDEF SORTED".ljust(20, b"\0") + b"abc\n" + head(b"#1/12", 15) + b"a_long.c.o\0\0obj\n"
        self.assertEqual(N.members(bsd + head(b"b.o", 3) + b"obj\n"), {"a_long.c.o", "b.o"})
        files = {"src/a.c": b'#include "h.h"\n# include <in/x.h>\n#include <stdio.h>', "src/h.h": b"", "lib/h.h": b"", "src/sub/h.h": b"", "lib/in/x.h": b'#include "../y.inc"',
                 "lib/y.inc": b"", "other/x.h": b"", "a.h": b"", "b/c.c": b"", "examples/a.c": b"", "d/a.cpp": b"", "tests/only.c": b""}
        for objects, want in ((["a.o"], "src/a.c src/h.h lib/in/x.h lib/y.inc d/a.cpp"), (["libx_la-c.lo"], "b/c.c"), (["only.c.obj"], "tests/only.c"),
                              (["none.o", "h.o"], "")):
            self.assertEqual(N.compiled_from(files, objects), set(want.split()), objects)

    def test_what_a_library_ships_is_not_said_twice(self):
        src = tar({"m-1/a.c": b"/* Copyright Mr. A\n" + MIT + b"*/"}, "w")
        write(self.w.at("cache", "src", sha(src)[:16] + "-m-1.tar.gz"), src)
        a = b"!<arch>\n" + b"%-16s%-12d%-6d%-6d%-8s%-10d`\n" % (b"a.o/", 0, 0, 0, b"644", 0)
        for text, more in ((b"m: Copyright Mr. A\n" + MIT, False), (MIT, True)):
            self.w.library("zig-m", "MIT", {"libm1.a": a}, {}, sources=[("https://l.example/m-1.tar.gz", sha(src))], text=text)
            self.w.package("uses%d" % more, "MIT", compiled=b"x", link="-lm1")
            n = self.w.notices("uses%d" % more)
            self.good(n, "MIT")
            self.assertEqual("LICENSES/zig-m/in-source-files.txt" in n.files, more)

    def test_notices_of_a_package_without_compiled_code(self):
        note = b"noUiSlider: originally licensed under WTFPL. Re-licensed under GPL-3 in DT."
        self.w.package("tables", "MIT + file LICENSE", {"LICENSE": "YEAR: 2026\nCOPYRIGHT HOLDER: A. Person", "LICENSE.note": note,
                                                        "inst/lib/x/LICENSE.md": BSD, "src/COPYING": "not in the binary"})
        self.refused(self.w.notices("tables"), "tables/LICENSE.note has not been read")
        self.w.read.append("text\t%s\ttables\tGPL-3.0-only\t\t\t" % L.text_key(note))
        n = self.w.notices("tables")
        self.good(n, "GPL-3.0-only")
        self.assertEqual([r[1:4] for r in n.rows[1:]], [("tables: LICENSE.note", "", "GPL-3.0-only"), ("tables: inst/lib/x/LICENSE.md", "", "BSD-3-Clause")])

    def test_code_of_others_that_only_names_its_licence(self):
        """httplib.h in duckdb, modp_numtoa.h in jsonlite: MIT asks for the notice in every copy. Each has a row."""
        mit = b"// Copyright (c) 2026 %s\n// MIT License\n\nint a;\n"
        code = {"src/third/httplib.hpp": mit % b"Y. Hirose", "src/own.c": mit % b"D. Duck", "src/plain.c": b"// MIT License\n",
                "src/vendor/boost/a.hpp": b"// Copyright P. Dimov\n// Distributed under the Boost Software License, Version 1.0."}
        self.w.package("duck", "MIT + file LICENSE", {"LICENSE": "YEAR: 2020\nCOPYRIGHT HOLDER: D. Duck", **code}, compiled=b"x")
        n = self.w.notices("duck")
        self.good(n, "MIT AND BSL-1.0")
        self.assertEqual([r[1:4] for r in n.rows if r[0] == "bundled part"],
                         [("duck: src/vendor/boost/a.hpp", "", "BSL-1.0"), ("duck: src/third/httplib.hpp", "", "MIT")])
        text = n.files["LICENSES/duck/in-source-files.txt"]
        self.assertEqual([x in text for x in (b"Y. Hirose", b"D. Duck", b"P. Dimov")], [True, False, False])     # Boost's asks for none
        self.assertIn("LICENSES/standard/MIT", n.files)
        for licence, names, want in (("GPL-3", b"BSD", "BSD-3-Clause"), ("BSD_3_clause", b"BSD", None), ("GPL-3", b"ISC", "ISC")):
            self.w.package("p" + want if want else "own", licence, {"src/a.c": b"/* released under the %s license */" % names}, compiled=b"x")
            rows = self.w.notices("p" + want if want else "own").rows
            self.assertEqual([r[3] for r in rows if r[0] == "bundled part"], [want] if want else [])

    def test_a_library_with_code_that_only_names_its_licence(self):
        src = tar({"m-1/a.c": b"/* SPDX-License-Identifier: MIT */\n/* Copyright A. Shelly */", "m-1/b.c": b"/* Copyright M. Self\n * ISC license */"}, "w")
        write(self.w.at("cache", "src", sha(src)[:16] + "-m-1.tar.gz"), src)
        o = b"".join(b"%-16s%-12d%-6d%-6d%-8s%-10d`\n" % (x, 0, 0, 0, b"644", 0) for x in (b"a.o/", b"b.o/"))
        self.w.library("zig-m", "ISC", {"libm1.a": b"!<arch>\n" + o}, {}, sources=[("https://l.example/m-1.tar.gz", sha(src))], text=b"Copyright 2026 M. Self\nISC")
        self.w.package("uses", "MIT", compiled=b"x", link="-lm1")
        n = self.w.notices("uses")
        self.good(n, "MIT AND ISC")
        self.assertIn(("bundled part", "zig-m: a.c", "", "MIT"), [r[:4] for r in n.rows])
        text = n.files["LICENSES/zig-m/in-source-files.txt"]
        self.assertIn(b"A. Shelly", text)
        self.assertNotIn(b"M. Self", text)                                       # the library's own text names them

    def test_what_a_library_leaves_to_a_licence_file(self):
        """Pango has a part of Chromium's with "found in the LICENSE file", and no such file; aom has libyuv's, and does not ship it."""
        points = b"// Copyright 2015 The Chromium Authors. Use of this source code is governed by a\n// BSD-style license that can be found in the LICENSE file."
        php = b"/* +---+\n | Copyright (c) 2006 The PHP Group |\n | subject to version 3.01 of the PHP license | */"
        src = tar({"m-1/COPYING": b"its terms", "m-1/emoji.c": points, "m-1/third/yuv/y.c": points, "m-1/third/yuv/LICENSE": BSD, "m-1/php.c": php,
                   "m-1/odd.c": b"// under the terms of the Frobnicate license"}, "w")
        write(self.w.at("cache", "src", sha(src)[:16] + "-m-1.tar.gz"), src)
        self.w.package("uses", "GPL-3", compiled=b"x", link="-lm1")

        def notices_with(name):
            o = b"!<arch>\n" + b"%-16s%-12d%-6d%-6d%-8s%-10d`\n" % (name + b".o/", 0, 0, 0, b"644", 0)
            self.w.library("zig-m", "LGPL-2.1-or-later", {"libm1.a": o}, {}, sources=[("https://l.example/m-1.tar.gz", sha(src))], text=FULL["LGPL-2.1"])
            return self.w.notices("uses")
        self.refused(notices_with(b"emoji"), "zig-m/emoji.c names a licence file that is not there")
        self.refused(notices_with(b"y"), "zig-m/third/yuv/y.c names a licence file that the library does not ship")
        self.refused(notices_with(b"php"), "zig-m/php.c names the PHP License")
        self.refused(notices_with(b"odd"), "zig-m/odd.c names the licence 'the terms of the frobnicate'")
        self.w.read += ["file\tzig-m\temoji.c\tBSD-3-Clause\t? a licence file that is not there\tchromium.txt\t",
                        "part\tzig-m\tyuv\tBSD-3-Clause\t\tm-*!third/yuv/LICENSE\t",
                        "file\tzig-m\tphp.c\tBSD-3-Clause\t? the PHP License\tphp.txt\t"]
        for name, holder in ((b"emoji", b"Chromium"), (b"y", b"Chromium"), (b"php", b"PHP Group")):
            n = notices_with(name)
            self.good(n, "GPL-3.0-only")
            self.assertIn("BSD-3-Clause", [r[3] for r in n.rows])
            self.assertIn(holder, n.files.get("LICENSES/zig-m/in-source-files.txt", b""), (name, list(n.files)))
        self.assertIn(b"Zend Technologies", n.files["LICENSES/kept/php.txt"])

    def test_scripts_and_fonts(self):
        """Files that are installed as they are name licences too; a font needs a row."""
        css = b"/* Icons: CC BY 4.0, Fonts: SIL OFL 1.1, Code: MIT License */ src: url(data:font/woff;base64," + b"cddl/" * 99 + b")"
        also = {"www/a.js": b"/*! selectize.js | Apache License (v2) */", "www/all.css": css, "www/f.woff2": b"wOF2", "doc/x.html": b"License: AGPL-3"}
        for compiled in (b"", b"x"):
            self.w.package("awesome", "MIT", compiled=compiled, also=also)
            n = self.w.notices("awesome")
            self.refused(n, "awesome/inst/www/f.woff2 names no licence, and it is a font. Read it")
            self.refused(n, "awesome/inst/www/all.css names the SIL Open Font License")
            self.w.read += ["file\tawesome\tinst/www/*.woff2\t+OFL-1.1\t\t\t", "file\tawesome\t*.css\t-\t? the SIL Open Font License\t\t"]
            n = self.w.notices("awesome")
            self.good(n, "MIT AND Apache-2.0 AND CC-BY-4.0")
            self.assertIn(("awesome: inst/www/f.woff2 (not linked)", "OFL-1.1", "LICENSES/standard/OFL-1.1"), [(r[1], r[3], r[8]) for r in n.rows])
            self.w.read, self.w.tables["binaries"], self.w.tables["sources"] = self.w.read[:1], self.w.tables["binaries"][:1], self.w.tables["sources"][:1]

    def test_a_file_that_is_not_in_the_tarball(self):
        """As the list of certificates that openssl's configure fetches."""
        self.w.package("fetch", "MIT", compiled=b"x", link="-lfoo", fetched={"cacert.pem": b"today's"})
        n = self.w.notices("fetch")
        self.refused(n, "it installs cacert.pem, not in its tarball")
        self.w.package("hidden", "MIT", fetched={"www/R/a.js": b"fetched", "data/b.csv": b"too", "data/Rdata.rdb": b"R's", "help/a.rdb": b"R's"})
        self.refused(self.w.notices("hidden"), "it installs data/b.csv and 1 files more")
        self.w.package("made", "MIT", fetched={"maps/a.L": b"made"})
        self.refused(self.w.notices("made"), "it installs maps/a.L")
        self.w.read.append("made\tmade\tmaps/*\t-\t\t\t")
        self.good(self.w.notices("made"), "MIT")
        self.w.package("data", "MIT", compiled=b"x", link="-lfoo", fetched={"share/foo.dat": b"foo"})       # the bytes of a file of zig-foo
        self.good(self.w.notices("data"), "MIT AND Apache-2.0")
        self.w.package("source", "MIT", compiled=b"x", link="-lfoo", fetched={"share/README": b"made up"})  # of its source
        self.good(self.w.notices("source"), "MIT AND Apache-2.0")
        self.w.package("nodata", "MIT", compiled=b"x", fetched={"share/foo.dat": b"foo"})                   # which is not linked here
        self.refused(self.w.notices("nodata"), "it installs share/foo.dat")

    def test_terms_that_are_elsewhere(self):
        """A file that points to a licence file; a licence file that holds only the path of a link."""
        points = "// Copyright The RE2 Authors. Use of this source code is governed by a BSD-style\n// license that can be found in the LICENSE file.\n"
        self.w.package("has", "MIT", {"src/re2/LICENSE": BSD, "src/re2/in/a.cc": points}, compiled=b"x")
        self.good(self.w.notices("has"), "MIT AND BSD-3-Clause")
        self.w.package("duck", "MIT + file LICENSE", {"LICENSE": "YEAR: 2026\nCOPYRIGHT HOLDER: D. Duck", "src/re2/a.cc": points}, compiled=b"x")
        self.refused(self.w.notices("duck"), "duck/src/re2/a.cc names a licence file that is not there")
        self.w.read.append("file\tduck\tsrc/re2/*\tBSD-3-Clause\t? a licence file that is not there\tre2.txt\t")
        n = self.w.notices("duck")
        self.good(n, "MIT AND BSD-3-Clause")
        self.assertIn(b"The RE2 Authors", n.files["LICENSES/kept/re2.txt"])
        self.w.package("note", "MIT + file LICENSE", {"LICENSE": "YEAR: 2026\nCOPYRIGHT HOLDER: N. Note", "LICENSE.note": BSD, "src/a.cc": points}, compiled=b"x")
        self.good(self.w.notices("note"), "MIT AND BSD-3-Clause")                # its own notice says more than a name
        self.w.package("people", "MIT + file LICENSE", {"LICENSE": "YEAR: 2026\nCOPYRIGHT HOLDER: N. Note", "AUTHORS": "N. Note", "src/a.cc": points}, compiled=b"x")
        self.refused(self.w.notices("people"), "people/src/a.cc names a licence file that is not there")
        self.w.package("link", "MIT", {"inst/COPYRIGHT": "../src/x/License.txt\n", "src/x/License.txt": BSD}, compiled=b"x")
        self.good(self.w.notices("link"), "MIT AND BSD-3-Clause")
        self.w.package("lost", "MIT", {"inst/LICENSE": "../LICENSE"})
        self.refused(self.w.notices("lost"), "lost/inst/LICENSE is no text, only the path ../LICENSE")

    def test_refusals(self):
        self.w.package("unknown", "MIT", compiled=b"x", link="-lwhat")
        self.refused(self.w.notices("unknown"), "it links -lwhat, which is no zig-* library")
        self.w.package("loads", "MIT", compiled=b"..libwhat.so.3\0..", link="-lwhat -lKernel32")
        self.good(self.w.notices("loads"), "MIT")
        self.w.package("nolog", "MIT", compiled=b"x")
        os.remove(self.w.at("bin", "logs", "nolog.log"))
        self.refused(self.w.notices("nolog"), "there is no build log of it")
        self.w.library("zig-bare", "MIT", {"libbare.a": b""}, {}, texts=())
        self.w.package("bare", "MIT", compiled=b"x", link="-lbare")
        self.refused(self.w.notices("bare"), "zig-bare ships no licence text")
        self.w.library("zig-cddl", "CDDL-1.0", {"libcddl.a": b""}, {})          # its COPYING is not the licence
        self.w.package("cddl", "MIT", compiled=b"x", link="-lcddl")
        self.refused(self.w.notices("cddl"), "zig-cddl: there is no text of CDDL-1.0")
        self.w.package("notfree", "file LICENSE", {"LICENSE": "For academic use only."}, more="License_restricts_use: yes\n")
        self.refused(self.w.notices("notfree"), "restricts use, or is not free")
        self.w.package("lost", "MIT", compiled=b"x", linking="Gone")
        self.refused(self.w.notices("lost"), "no address and sha256 is known for the source of Gone")
        self.w.package("notext", "MIT", {"src/a.c": "// SPDX-License-Identifier: CDDL-1.0", "AUTHORS": "A. Person"}, compiled=b"x")
        self.refused(self.w.notices("notext"), "notext: src/a.c: there is no text of CDDL-1.0")
        cddl = b"terms of the CDDL 1.0, in the words of another"
        self.w.package("text", "MIT", {"src/x/LICENSE": cddl}, compiled=b"x")
        self.w.read.append("text\t%s\ttext\tCDDL-1.0\t\t\t" % L.text_key(cddl))
        self.good(self.w.notices("text"), "MIT AND CDDL-1.0")
        self.w.package("changed", "MIT")
        write(self.w.at("cache", "src", "changed_1.0.tar.gz"), b"something else")
        self.refused(self.w.notices("changed"), "has not the sha256")

    def test_more_refusals(self):
        """One for each stop that no other test needs."""
        cargo = "[package]\nname = 'c'\nversion = '1.0.0'\nlicense = 'MIT'\n"
        self.w.package("nolink", "MIT", compiled=b"x")
        write(self.w.at("bin", "logs", "nolink.log"), b"zig-cc -c a.c -o a.o\n")
        self.refused(self.w.notices("nolink"), "it has compiled files, and no link line in nolink.log")
        self.w.package("archive", "MIT", {"tools/big-1.0.tar.gz": "x"}, compiled=b"x", log="tar xf ../tools/big-1.0.tar.gz\n")
        self.refused(self.w.notices("archive"), "its log names big-1.0, an archive in tools/")
        self.w.package("quiet", "MIT", {"tools/big-1.0.tar.gz": "x"}, compiled=b"x")
        self.good(self.w.notices("quiet"), "MIT")
        self.w.package("nonfree", "GPL-3", more="License_is_FOSS: no\n")
        self.refused(self.w.notices("nonfree"), "restricts use, or is not free")
        for what, recipe in (("no source", b"recipe: {}\n"), ("no address", b"  source:\n  - path: x\n    sha256: " + b"1" * 64 + b"\n")):
            file, _ = self.w.installed("zig-foo", "3", {"lib/libfoo.a": b""}, {"info/index.json": b'{"license": "MIT"}', "info/licenses/L": MIT, N.RECIPE: recipe})
            self.w.package("bare", "MIT", compiled=b"x", link="-lfoo")
            self.refused(self.w.notices("bare"), "the recipe in %s names no source, or one without an address" % file)
            self.w.tables["environment"].pop()
        self.w.package("part", "MIT", compiled=b"x", link="-lfoo")
        self.w.read.append("part\tzig-foo\tx\tMIT\t\tzig-foo-*!gone/LICENSE\t")
        self.refused(self.w.notices("part"), "licences.tsv: gone/LICENSE is not in the source of zig-foo")
        self.w.read[-1] = "part\tzig-foo\tx\tMIT\t\tother-*!LICENSE\t"
        self.refused(self.w.notices("part"), "licences.tsv: no source of zig-foo is other-*")
        self.w.read.pop()
        self.w.library("zig-zlib", "Zlib", {"libz.a": b"another zlib"}, {})
        self.w.package("plain", "MIT", compiled=b"x")
        self.refused(self.w.notices("plain"), "zig-zlib has nothing that libz.a is known by (ADDED)")
        self.w.library("zig-zlib", "Zlib", {"libz.a": b"inflate 1.4 Copyright 1995-2026 Mark Adler "}, {})
        crate = tar({"c-1.0.0/Cargo.toml": cargo.encode(), "c-1.0.0/LICENSE": MIT}, "w:gz")
        write(self.w.at("cache", "src", sha(crate)[:16] + "-download"), crate)
        self.w.library("zig-rs", "MIT", {"librs.a": b""}, {}, sources=[("https://l.example/zig-rs-1.tar.gz", SOURCE_SHA), ("https://static.crates.io/crates/c/1.0.0/download", sha(crate))])
        write(self.w.at("cache", "src", SOURCE_SHA[:16] + "-zig-rs-1.tar.gz"), SOURCE)
        self.w.package("rust", "MIT", compiled=b"x", link="-lrs")
        n = self.w.notices("rust")
        self.assertIn("zig-rs: crate c", things(n))
        self.refused(n, "is made from Rust crates, and its recipe names no RUST_VERSION")
        self.w.package("broken", "MIT", {"src/x.tar.gz": "no archive"}, compiled=b"x")
        self.refused(self.w.notices("broken"), "src/x.tar.gz of broken cannot be opened")
        write(self.w.at("cache", "src", sha(b"no archive")[:16] + "-m-1.tar.gz"), b"no archive")
        self.w.library("zig-m", "MIT", {"libm1.a": b""}, {}, sources=[("https://l.example/m-1.tar.gz", sha(b"no archive"))])
        self.w.package("uses", "MIT", compiled=b"x", link="-lm1")
        self.refused(self.w.notices("uses"), "m-1.tar.gz, a source of zig-m, cannot be opened")
        self.w.package("absent", "MIT + file LICENSE")
        self.refused(self.w.notices("absent"), "absent/LICENSE is not in the tarball")
        self.w.package("gnu", "MIT", {"src/x/COPYING": FULL["GPL-2"]}, compiled=b"x")       # the text alone does not say "or later"
        self.good(self.w.notices("gnu"), "GPL-2.0-only")
        with self.assertRaisesRegex(SystemExit, "manifest.tsv is for linux-64, not for win-64"):
            N.Build(self.w.at("bin"), self.w.at("manifest.tsv"), self.w.at("cache"), "win-64")
        self.w.tables["environment"] = self.w.tables["environment"][:1]
        self.refused(self.w.notices("gnu"), "environment.tsv names no r-zig-base")

    def test_a_file_from_another_channel(self):
        """Rust's standard library is conda-forge's: the head of INSIDE.tsv has its address."""
        file, b = self.w.conda("rust-std-x", "1.100.0", {}, {"info/licenses/LICENSE-MIT": MIT})
        write(self.w.at("cache", "noarch", file), b)
        self.w.tables["environment"].append("rust-std-x 1.100.0 h1_20 %s %s https://forge.example/noarch/%s" % (file, sha(b), file))
        write(self.w.at("cache", "src", "rustc-1.100.0-src.tar.xz.sha256"), b"9" * 64 + b"  x\n")
        self.w.package("rs", "MIT", {"src/rs/vendor/d/Cargo.toml": "[package]\nname = 'd'\nversion = '1.0.0'\nlicense = 'MIT'\n"}, compiled=b"x", log="   Compiling d v1.0.0\n")
        self.w.package("none", "MIT", compiled=b"x")
        line = b"# but %s: https://forge.example/noarch/%s\n" % (file.encode(), file.encode())
        n = self.w.notices("rs")
        self.good(n, "MIT")
        self.assertIn(line, n.files["INSIDE.tsv"])
        self.assertEqual(N.inside(n.files["INSIDE.tsv"]).recipes, "https://channel.example/linux-64")
        self.assertNotIn(line, self.w.notices("none").files["INSIDE.tsv"])

    def test_same_input_same_bytes(self):
        self.w.package("links", "MIT", {"inst/LICENSE": MIT, "inst/License": BSD, "inst/a b/NOTICE": "x",
                                        "x/../../../out/NOTICE": "y"}, compiled=b"x", link="-lfoo")
        a, b = self.w.notices("links"), self.w.notices("links")
        self.assertEqual(a.files, b.files)
        self.assertIn("LICENSES/links/inst/a_b/NOTICE", a.files)
        self.assertIn("LICENSES/links/x/_/_/_/out/NOTICE", a.files)                # a path in a tarball does not lead out
        self.assertEqual(len([x for x in a.files if "/inst/" in x]), 3)
        self.assertEqual(len({x.lower() for x in a.files}), len(a.files))      # no two that macOS and Windows take for one


class Channel(unittest.TestCase):
    def setUp(self):
        self.w = World()
        self.addCleanup(self.w.dir.cleanup)
        self.w.package("one", "MIT + file LICENSE", {"LICENSE": "YEAR: 2026\nCOPYRIGHT HOLDER: A. Person"}, compiled=b"x", link="-lbar",
                       also={"SHA256": b"%s 4 R/one\n" % sha(b"code").encode()})
        self.w.package("sock", "GPL-2", compiled=b"x", link="-lbar")
        self.w.package("needs", "MIT", more="Imports: sock (>= 1.0), one\n")
        self.w.package("needs2", "MIT", more="Depends: R (>= 4.0), needs\n")
        self.w.tsv()
        self.place = ("--sources-url=https://s.example/v1/", "--commit=" + "c" * 40)
        self.made = ("--manifest=" + self.w.at("manifest.tsv"), "--cache=" + self.w.at("cache"), *self.place)

    def run_it(self, program, out, *options):
        return subprocess.run([sys.executable, "-I", os.path.join(HERE, program), "--bin=" + self.w.at("bin"),
                               "--out=" + self.w.at(out), "--subdir=linux-64", *options], capture_output=True, text=True)

    def pack(self, out, *options):
        return self.run_it("channel.py", out, "--level=1", *options)

    def read(self, out, file):
        with open(self.w.at(out, file), "rb") as f:
            return f.read()

    def files(self, out):
        return sorted(os.path.relpath(os.path.join(d, f), self.w.at(out)) for d, _, fs in os.walk(self.w.at(out)) for f in fs)

    def test_not_without_notices(self):
        r = self.pack("chan", "--abi=1")
        self.assertNotEqual(r.returncode, 0)
        self.assertIn("--private-test", r.stderr)
        r = self.pack("chan", "--abi=1", "--cache=" + self.w.at("cache"))
        self.assertIn("--bin has no zig-libs-manifest.tsv", r.stderr)
        self.assertFalse(os.path.exists(self.w.at("chan")))
        os.rename(self.w.at("manifest.tsv"), self.w.at("bin", "zig-libs-manifest.tsv"))
        self.assertEqual(self.pack("chan", "--abi=1", "--cache=" + self.w.at("cache"), *self.place, "--leave-out-refused").returncode, 0)

    def test_where_the_sources_are(self):
        """A channel for others says where, and of which commit its scripts are."""
        sock = "--allow=sock=its author allows it"
        for left, want in ((0, "lack --sources-url"), (1, "lack --commit")):
            r = self.pack("chan", "--abi=1", sock, *(x for x in self.made if x != self.place[left]))
            self.assertIn(want, r.stderr)
        self.assertFalse(os.path.exists(self.w.at("chan")))
        for wrong in ("--sources-url=http://s.example/", "--sources-url=s.example", "--commit=abc123"):
            self.assertIn(wrong.split("=")[0] + " is", self.pack("chan", *self.made, wrong).stderr)
        write(self.w.at("bin", "build-info.txt"), b"R: x\ncommit: none: not a git checkout\n")
        self.assertIn("lack --commit", self.pack("chan", sock, *self.made[:-1]).stderr)
        write(self.w.at("bin", "build-info.txt"), b"R: x\ncommit: " + b"d" * 40 + b"\n")                # binary.R's
        self.assertEqual(self.pack("chan", "--abi=1", sock, *self.made[:-1]).returncode, 0)
        i = N.inside_of(self.read("chan", "linux-64/rz-cran-one-1.0-r46a1_0.conda"))
        self.assertEqual((i.copies, i.commit, i.recipes), ("https://s.example/v1", "d" * 40, "https://channel.example/linux-64"))
        self.assertIn(b"\nsources: https://s.example/v1\n", self.read("chan", "channel-info-linux-64.txt"))

    def test_read_back(self):
        """What notices.inside() and the others make of an INSIDE.tsv is what was written."""
        self.w.package("font", "GPL-3", {"inst/fonts/LICENSE": "a font"}, compiled=b"x", link="-lbar")
        self.w.read.append("text\t%s\tfont\t+OFL-1.1\t\t\t" % L.text_key(b"a font"))
        for p, allow in (("one", ()), ("font", ()), ("needs", ()), ("sock", [("sock", "its author allows it")])):
            n = self.w.notices(p, allow=allow)
            i = N.inside(n.files["INSIDE.tsv"])
            self.assertEqual((i.licence, i.its_text, i.allowed, i.refused), (n.licence, n.its_text, n.allowed, []))
            self.assertEqual([tuple(r.values()) for r in i.rows], n.rows)
            self.assertEqual(N.whole_of(i), n.licence)
        self.assertEqual(N.named(N.inside(self.w.notices("sock").files["INSIDE.tsv"])) & {"", SOURCE_SHA}, {SOURCE_SHA})
        with self.assertRaises(L.Conflict):
            N.whole_of(N.inside(self.w.notices("sock").files["INSIDE.tsv"]))

    def test_several_builds(self):
        """Two --bin with a build number each are one channel."""
        os.rename(self.w.at("bin"), self.w.at("first"))
        self.w.tables["binaries"], self.w.tables["sources"] = self.w.tables["binaries"][:1], self.w.tables["sources"][:1]
        self.w.package("again", "MIT", more="Imports: one\n")
        self.w.tsv()
        two = ("--bin=" + self.w.at("first") + "=0", "--abi=1", "--leave-out-refused", *self.made)
        run = lambda out, *more: subprocess.run([sys.executable, "-I", os.path.join(HERE, "channel.py"), "--out=" + self.w.at(out),
                                                 "--subdir=linux-64", "--level=1", *more], capture_output=True, text=True)
        r = run("chan", "--bin=" + self.w.at("bin") + "=3", *two)
        self.assertEqual(r.returncode, 0, r.stdout + r.stderr)
        self.assertEqual([x for x in self.files("chan") if x.endswith(".conda")],
                         ["linux-64/rz-cran-again-1.0-r46a1_3.conda", "linux-64/rz-cran-one-1.0-r46a1_0.conda"])
        recs = json.loads(self.read("chan", "linux-64/repodata.json"))["packages.conda"]
        self.assertEqual([r["build_number"] for r in recs.values()], [3, 0])
        self.assertIn(b"\nbuild number: 0, 3\n", self.read("chan", "channel-info-linux-64.txt"))
        self.assertIn("in two --bin directories: again", run("chan2", "--bin=" + self.w.at("bin"), "--bin=" + self.w.at("bin") + "=1", *two).stderr)
        self.assertIn("not in the channel: again needs rz-cran-one", run("chan3", "--bin=" + self.w.at("bin"), *two[1:]).stderr)

    def test_nothing_is_written_before_all_is_known(self):
        """A dependency that is not there, binaries of two Rs, one that is not the file of binaries.tsv, or broken."""
        self.w.tables["binaries"], self.w.tables["sources"] = self.w.tables["binaries"][:2], self.w.tables["sources"][:2]      # one
        self.w.package("lonely", "MIT", more="Imports: gone\n")
        self.w.tsv()
        good = self.read("bin", "one.tar.gz")
        self.assertIn("not in the channel: lonely needs rz-cran-gone", self.pack("chan", "--abi=1", *self.made).stderr)
        write(self.w.at("only"), b"one\n")
        only = ("--abi=1", "--only=" + self.w.at("only"), *self.made)
        write(self.w.at("bin", "one.tar.gz"), good + b"x")
        self.assertIn("one.tar.gz is not the file binaries.tsv names", self.pack("chan", *only).stderr)
        write(self.w.at("bin", "one.tar.gz"), good[:100])
        r = self.pack("chan", *only)
        self.assertIn("one.tar.gz cannot be read: ", r.stderr)
        self.assertNotIn("Traceback", r.stderr)
        write(self.w.at("bin", "one.tar.gz"), good)
        self.w.tables["binaries"] = self.w.tables["binaries"][:2]
        self.w.package("old", "MIT")
        with tarfile.open(self.w.at("bin", "old.tar.gz")) as t:
            files = {m.name: t.extractfile(m).read().replace(b"Built: R 4.6.2", b"Built: R 4.5.3") for m in t}
        b = tar(files, "w:gz")
        write(self.w.at("bin", "old.tar.gz"), b)
        self.w.tables["binaries"][-1] = "old 1.0 x ok old.tar.gz %d %s" % (len(b), sha(b))
        self.w.tsv()
        self.assertIn("the binaries are of more than one R: R 4.5, R 4.6", self.pack("chan", "--abi=1", *self.made).stderr)
        self.assertFalse(os.path.exists(self.w.at("chan")))
        self.assertEqual(self.pack("chan", *only).returncode, 0)
        self.assertIn("holds .conda files already", self.pack("chan", *only).stderr)

    def test_wrong_input_is_a_sentence(self):
        for f in ("binaries", "sources", "environment"):
            os.rename(self.w.at("bin", f + ".tsv"), self.w.at("bin", "x"))
            r = self.run_it("notices.py", "n", *self.made)
            self.assertIn("%s.tsv cannot be read" % f, r.stderr)
            self.assertNotIn("Traceback", r.stderr)
            os.rename(self.w.at("bin", "x"), self.w.at("bin", f + ".tsv"))
        self.assertIn("binaries.tsv names no binary of nosuch", self.run_it("notices.py", "n", *self.made, "nosuch").stderr)
        for options, want in ((("--only=/no/file",), "/no/file cannot be read"), (("--bioc=/no/file",), "/no/file cannot be read"),
                              (("--jobs=0",), "--jobs is 1 or more"), (("--manifest=/no/file",), "--manifest: no such file: /no/file"),
                              (("--allow=scok=a reason",), "--allow names scok, and there is no binary of it")):
            r = self.pack("chan", *self.made, *options)
            self.assertIn(want, r.stderr)
            self.assertNotIn("Traceback", r.stderr)
        write(self.w.at("only"), b"one nosuch\n")
        self.assertIn("named by --only and not built: nosuch", self.pack("chan", "--only=" + self.w.at("only"), *self.made).stderr)
        write(self.w.at("only"), b"MASS\n")
        self.assertIn("no package to pack", self.pack("chan", "--only=" + self.w.at("only"), *self.made).stderr)
        self.assertIn("--abi is a number", self.pack("chan", "--abi=a1", *self.made).stderr)
        self.assertIn("--cache is needed", self.run_it("notices.py", "n", self.made[0]).stderr)
        self.assertIn("--allow names scok", self.run_it("notices.py", "n", *self.made, "--allow=scok=a reason").stderr)
        with tarfile.open(self.w.at("bin", "one.tar.gz")) as t:
            files = {m.name: t.extractfile(m).read().replace(b"Built: ", b"Packaged: ") for m in t}
        b = tar(files, "w:gz")                                                       # a source tarball in --bin
        write(self.w.at("bin", "one.tar.gz"), b)
        self.w.tables["binaries"][1] = "one 1.0 x ok one.tar.gz %d %s" % (len(b), sha(b))
        self.w.tsv()
        r = self.pack("chan", *self.made)
        self.assertIn("one.tar.gz is no binary package: its DESCRIPTION has no Built field", r.stderr)
        self.assertFalse(os.path.exists(self.w.at("chan")))

    def test_windows_and_names(self):
        """A .zip; its MD5 stays as it is. Recommended packages, Bioconductor's, an R to depend on, full addresses."""
        d = "Package: %s\nVersion: 1.0-2\nLicense: MIT\n%sBuilt: R 4.6.2; x; 2026-12-31 00:00:00 UTC; windows\n"
        rows = self.w.tables["binaries"][:1]
        for name, more, file, mode in (("Win.Pkg", "Imports: MASS (>= 7.3), biodep (>= 1.0-1)\n", "libs/x64/Win.Pkg.dll", 0o755),
                                       ("biodep", "", "data/a.txt", 0o644), ("MASS", "", "data/a.txt", 0o644)):
            f = io.BytesIO()
            with zipfile.ZipFile(f, "w") as z:
                z.writestr("%s/DESCRIPTION" % name, d % (name, more))
                z.writestr("%s/MD5" % name, "x")
                z.writestr("%s/%s" % (name, file), "MZ")
                z.writestr("%s/empty/" % name, "")
            write(self.w.at("bin", name + ".zip"), f.getvalue())
            rows.append("%s 1.0-2 x ok %s.zip %d %s" % (name, name, len(f.getvalue()), sha(f.getvalue())))
        self.w.tables["binaries"] = rows
        self.w.tsv()
        write(self.w.at("bioc"), b"biodep\n")
        r = self.pack("chan", "--subdir=win-64", "--abi=1", "--private-test", "--only=" + self.w.at("bioc"), "--bioc=" + self.w.at("bioc"))
        self.assertEqual(r.returncode, 0, r.stderr)
        self.assertEqual([f for f in self.files("chan") if f.endswith(".conda")], ["win-64/rz-bioc-biodep-1.0.2-r46a1_0.conda"])
        r = self.pack("all", "--subdir=win-64", "--abi=1", "--private-test", "--bioc=" + self.w.at("bioc"), "--r-dep=r-zig-base >=4.6",
                      "--base-url=https://c.example/", "--build-number=4")
        self.assertIn("left out, r-zig-recommended owns them: MASS", r.stdout)
        fn = "win-64/rz-cran-win.pkg-1.0.2-r46a1_4.conda"
        raw = self.read("all", fn)
        self.assertEqual(json.loads(self.read("all", "win-64/repodata.json"))["packages.conda"][fn[7:]]["depends"],
                         ["r-zig-base >=4.6", "r-zig-recommended", "rz-bioc-biodep >=1.0.1"])
        self.assertIn(("File: https://c.example/" + fn).encode(), self.read("all", "r/win-64/r46a1/src/contrib/PACKAGES"))
        at = "Library/lib/R/library/Win.Pkg/"
        with zipfile.ZipFile(io.BytesIO(raw)) as z, \
                tarfile.open(fileobj=io.BytesIO(zstd.decompress(z.read("pkg-%s.tar.zst" % fn[7:-6])))) as t:
            self.assertEqual({m.name: (oct(m.mode), m.isdir()) for m in t}, {
                at + "DESCRIPTION": ("0o644", False), at + "MD5": ("0o644", False), at + "empty": ("0o755", True),
                at + "libs/x64/Win.Pkg.dll": ("0o755", False)})

    def test_a_zip_with_a_member_outside(self):
        for name in ("q/x", "p/../x"):
            f = io.BytesIO()
            with zipfile.ZipFile(f, "w") as z:
                z.writestr("p/DESCRIPTION", "x")
                z.writestr(name, "x")
            write(self.w.at("bin", "p.zip"), f.getvalue())
            self.w.tables["binaries"] = self.w.tables["binaries"][:1] + ["p 1 x ok p.zip 1 " + sha(f.getvalue())]
            self.w.tsv()
            self.assertIn("a member outside p/: " + name, self.pack("z", "--subdir=win-64", "--private-test").stderr)

    def test_members(self):
        """A link is kept as one; a member outside the package stops the run."""
        desc = b"Package: p\nVersion: 1\nLicense: MIT\nBuilt: R 4.6.2; ; 2026-12-31 00:00:00 UTC; unix\n"

        def packed(out, *links, kind=tarfile.SYMTYPE):
            f = io.BytesIO()
            with tarfile.open(fileobj=f, mode="w:gz") as t:
                i = tarfile.TarInfo("p/DESCRIPTION")
                i.size = len(desc)
                t.addfile(i, io.BytesIO(desc))
                for name in links:
                    i = tarfile.TarInfo(name)
                    i.type, i.linkname = kind, "DESCRIPTION" if kind == tarfile.SYMTYPE else "p/DESCRIPTION"
                    t.addfile(i)
            write(self.w.at("bin", "p.tar.gz"), f.getvalue())
            self.w.tables["binaries"] = self.w.tables["binaries"][:1] + ["p 1 x ok p.tar.gz 1 " + sha(f.getvalue())]
            self.w.tsv()
            return self.pack(out, "--private-test")
        self.assertEqual(packed("a", "p/link").returncode, 0)
        with zipfile.ZipFile(self.w.at("a", "linux-64", "rz-cran-p-1-r46_0.conda")) as z, \
                tarfile.open(fileobj=io.BytesIO(zstd.decompress(z.read("pkg-rz-cran-p-1-r46_0.tar.zst")))) as t:
            self.assertEqual(t.getmember("lib/R/library/p/link").linkname, "DESCRIPTION")
        self.assertEqual(packed("b", "p/hard", kind=tarfile.LNKTYPE).returncode, 0)
        self.assertIn("a member outside p/: q/x", packed("c", "q/x").stderr)
        self.assertIn("a member with ..: p/../x", packed("c", "p/../x").stderr)
        self.assertIn("a member that is no file, link or directory: p/fifo", packed("c", "p/fifo", kind=tarfile.FIFOTYPE).stderr)

    def test_a_download_is_checked(self):
        write(self.w.at("server", "x"), b"its bytes")
        cache, url = N.Cache(self.w.at("new")), "file://" + self.w.at("server", "x")
        with self.assertRaisesRegex(L.Unread, "has another sha256"):
            cache.get("src", "x", "0" * 64, [url])
        self.assertFalse(os.path.exists(self.w.at("new", "src", "x")))
        self.assertEqual(cache.get("src", "x", sha(b"its bytes"), ["file:///nowhere", url]), b"its bytes")
        write(self.w.at("new", "src", "x"), b"damaged")
        with self.assertRaisesRegex(L.Unread, "has not the sha256"):
            cache.get("src", "x", sha(b"its bytes"), [url])

    def test_private_test(self):
        self.assertEqual(self.pack("chan", "--abi=1", "--private-test").returncode, 0)
        self.assertIn(b"notices: NONE (--private-test): not for publication", self.read("chan", "channel-info-linux-64.txt"))
        file = b"linux-64/rz-cran-one-1.0-r46a1_0.conda\n"
        self.assertIn(b"\nFile: ../../../../../" + file, self.read("chan", "r/linux-64/r46a1/src/contrib/PACKAGES"))
        self.assertIn(b"\nFile: ../../../../" + file, self.read("chan", "r/linux-64/src/contrib/PACKAGES"))
        self.assertNotIn("sources-linux-64.tsv", self.files("chan"))

    def test_refused(self):
        r = self.pack("chan", "--abi=1", *self.made)
        self.assertEqual(r.returncode, 1)
        self.assertIn("REFUSED sock: sock (GPL-2.0-only) and zig-bar (Apache-2.0) cannot go into one binary", r.stdout)
        self.assertFalse(os.path.exists(self.w.at("chan")))

    def test_leave_out(self):
        r = self.pack("chan", "--abi=1", "--leave-out-refused", *self.made)
        self.assertEqual(r.returncode, 0, r.stdout + r.stderr)
        fn = "linux-64/rz-cran-one-1.0-r46a1_0.conda"
        self.assertEqual([x for x in self.files("chan") if x.endswith(".conda")], [fn])
        self.assertEqual(self.read("chan", "refused-linux-64.tsv").decode().splitlines()[1:], [
            "needs\t1.0\tit needs sock, which is left out", "needs2\t1.0\tit needs needs, which is left out",
            "sock\t1.0\tsock (GPL-2.0-only) and zig-bar (Apache-2.0) cannot go into one binary"])
        raw = self.read("chan", fn)
        pkg, info = N.conda_files(raw, "pkg", lambda p: True), N.conda_files(raw, "info", lambda p: True)
        inside = {k.removeprefix("lib/R/library/one/rzig-notices/"): v for k, v in pkg.items() if "/rzig-notices/" in k}
        self.assertEqual(inside, {k.removeprefix("info/licenses/"): v for k, v in info.items() if k.startswith("info/licenses/")})
        self.assertEqual(sorted(inside)[:2], ["INSIDE.tsv", "LICENSES/one/LICENSE"])
        sums = [x.split(" ") for x in pkg["lib/R/library/one/SHA256"].decode().splitlines()]          # R's list has them too
        self.assertEqual(sums[0][2], "R/one")
        self.assertEqual({x[2]: tuple(x[:2]) for x in sums[1:]}, {"rzig-notices/" + k: (sha(v), str(len(v))) for k, v in inside.items()})
        self.assertIn("lib/R/library/one/rzig-notices/INSIDE.tsv", info["info/files"].decode().split("\n"))
        index = json.loads(self.read("chan", "linux-64/repodata.json"))["packages.conda"][fn[9:]]
        for d in (json.loads(info["info/index.json"]), json.loads(info["info/about.json"]), index):
            self.assertEqual(d["license"], "MIT AND Apache-2.0")
        self.assertIn("r/linux-64/r46a1/src/contrib/PACKAGES", self.files("chan"))
        self.assertNotIn("r/linux-64/src/contrib/PACKAGES", self.files("chan"))
        src = [x.split("\t")[::2] for x in self.read("chan", "sources-linux-64.tsv").decode().splitlines()[1:]]
        self.assertEqual(src, [["https://cran.example/src/contrib/one_1.0.tar.gz", "one"],
                               ["https://l.example/zig-bar-1.tar.gz", "zig-bar"], ["https://z.example/zig.tar.xz", "glibc (zig)"]])

    def test_allow(self):
        r = self.pack("chan", "--abi=1", "--allow=sock=its author allows it", *self.made)
        self.assertEqual(r.returncode, 0, r.stdout + r.stderr)
        self.assertIn(b"let through by hand: sock: sock (GPL-2.0-only) and zig-bar", self.read("chan", "channel-info-linux-64.txt"))
        self.assertNotEqual(self.pack("chan2", "--allow=sock", *self.made).returncode, 0)

    def test_notices_made_before(self):
        self.assertEqual(self.run_it("notices.py", "kept", *self.made).returncode, 1)          # sock
        self.assertNotEqual(self.pack("none").returncode, 0)
        r = self.pack("none", "--abi=1", "--notices=" + self.w.at("kept"), "--allow=sock=its author allows it")
        self.assertIn("give --allow to compat/notices.py", r.stderr)
        os.rename(self.w.at("kept"), self.w.at("bin", "notices"))                              # the default
        self.assertEqual(self.pack("b0", "--abi=1", "--leave-out-refused").returncode, 0)
        os.rename(self.w.at("bin", "notices"), self.w.at("kept"))
        self.assertEqual(self.pack("a", "--abi=1", "--leave-out-refused", *self.made).returncode, 0)
        self.assertEqual(self.pack("b", "--abi=1", "--leave-out-refused", "--notices=" + self.w.at("kept")).returncode, 0)
        for out in ("b0", "b"):
            self.assertEqual(self.files("a"), self.files(out))
            for f in self.files("a"):
                self.assertEqual(self.read("a", f), self.read(out, f), f)
        write(self.w.at("only"), b"one\n")
        self.w.tables["binaries"] = self.w.tables["binaries"][:1]
        self.w.package("one", "MIT", compiled=b"another build", link="-lbar")
        self.w.tsv()
        r = self.pack("c", "--abi=1", "--only=" + self.w.at("only"), "--notices=" + self.w.at("kept"))
        self.assertEqual(r.returncode, 1)
        self.assertIn("they are for another binary", r.stderr)
        os.remove(self.w.at("kept", "needs", "LICENSES", "standard", "MIT"))
        self.w.package("needs", "MIT")
        self.w.tsv()
        r = self.pack("d", "--abi=1", "--notices=" + self.w.at("kept"), "--leave-out-refused")
        self.assertIn("; needs: it has no notices made from needs.tar.gz", r.stderr)


if __name__ == "__main__":
    unittest.main()
