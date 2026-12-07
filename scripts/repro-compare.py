#!/usr/bin/env python3
"""Compare two build-r runs' archives and wheels (b16 CI shape 7a).

    repro-compare.py A B [--summary FILE]

A and B are directories of downloaded artifacts, one subdirectory per
artifact (actions/download-artifact). Compared: every .tar.gz, .tar.xz,
.zip and .whl in the artifacts standalone-*, toolchain-* and
r-zig-wheel-*, by path under A and B. Two runs of one commit (main's push
run and a dispatch on main at that commit) build with the same
SOURCE_DATE_EPOCH, the commit's time (build-r.yaml, toolchain.yaml).

What must be the same bytes, and fails the comparison otherwise:
- the toolchain group archives (compilers, build-tools, extras: the same
  bytes in two runs of one commit, b15-release F60);
- the set of files.
What may differ, member by member, for known reasons (b15-release F59,
F60; backlog N15-4, open): R's clock in methods' and tools' databases
(methods.rdb/.rdx, tools.rdb/.rdx, their Meta/package.rds), and in a
recommended archive or wheel each package's DESCRIPTION (Built:),
Meta/package.rds, help/paths.rds, help and R databases (R CMD INSTALL's
clock and tempdir()), plus a wheel's RECORD. Any other differing member,
or archives whose bytes differ while every member is the same, fails.
Prints a table; exit 0 when nothing failed, 1 otherwise, 2 on bad use.
"""

import hashlib
import os
import re
import sys
import tarfile
import zipfile

ARTIFACTS = ("standalone-", "toolchain-", "r-zig-wheel-")
ARCHIVES = (".tar.gz", ".tar.xz", ".zip", ".whl")
GROUPS = re.compile(r"-(compilers|build-tools|extras)\.(tar\.gz|tar\.xz|zip)$")
KNOWN_BASE = re.compile(
    r"(^|/)library/(methods/R/methods|tools/R/tools)\.rd[bx]$"
    r"|(^|/)library/(methods|tools)/Meta/package\.rds$"
)
KNOWN_RECOMMENDED = re.compile(
    r"(^|/)library/[^/]+/(DESCRIPTION|Meta/package\.rds|help/paths\.rds"
    r"|help/[^/]+\.rd[bx]|R/[^/]+\.rd[bx])$"
)
KNOWN_WHEEL = re.compile(r"\.dist-info/RECORD$")


def files(root):
    out = {}
    for art in sorted(os.listdir(root)):
        if not art.startswith(ARTIFACTS) or not os.path.isdir(os.path.join(root, art)):
            continue
        for d, _, names in os.walk(os.path.join(root, art)):
            for n in names:
                if n.endswith(ARCHIVES):
                    p = os.path.join(d, n)
                    out[os.path.relpath(p, root)] = p
    return out


def sha(path):
    h = hashlib.sha256()
    with open(path, "rb") as f:
        for b in iter(lambda: f.read(1 << 20), b""):
            h.update(b)
    return h.hexdigest()


def members(path):
    """name -> what the member is: type, mode, time and content sha256."""
    out = {}
    if path.endswith((".zip", ".whl")):
        with zipfile.ZipFile(path) as z:
            for i in z.infolist():
                out[i.filename] = (i.date_time, i.external_attr,
                                   hashlib.sha256(z.read(i)).hexdigest())
    else:
        with tarfile.open(path, "r:*") as t:
            for i in t:
                content = ""
                if i.isfile():
                    content = hashlib.sha256(t.extractfile(i).read()).hexdigest()
                out[i.name] = (i.type, i.mode, i.mtime, i.linkname, content)
    return out


def known(rel, member):
    name = os.path.basename(rel)
    if KNOWN_BASE.search(member):
        return True
    if "recommended" in name and KNOWN_RECOMMENDED.search(member):
        return True
    return name.endswith(".whl") and bool(KNOWN_WHEEL.search(member))


def main(argv):
    args = argv[1:]
    summary = None
    if "--summary" in args:
        i = args.index("--summary")
        summary = args[i + 1]
        del args[i:i + 2]
    if len(args) != 2:
        print(__doc__.strip().splitlines()[2].strip(), file=sys.stderr)
        return 2
    a, b = files(args[0]), files(args[1])
    rows, failed = [], False
    for rel in sorted(set(a) | set(b)):
        if rel not in a or rel not in b:
            rows.append((rel, "FAIL", "only in " + ("B" if rel not in a else "A")))
            failed = True
            continue
        if sha(a[rel]) == sha(b[rel]):
            rows.append((rel, "same", "the same bytes"))
            continue
        if GROUPS.search(rel):
            rows.append((rel, "FAIL", "a toolchain group archive differs (F60: the same bytes)"))
            failed = True
            continue
        ma, mb = members(a[rel]), members(b[rel])
        diff = sorted(m for m in set(ma) | set(mb) if ma.get(m) != mb.get(m))
        unknown = [m for m in diff if m not in ma or m not in mb or not known(rel, m)]
        if not diff:
            rows.append((rel, "FAIL", "the bytes differ, every member is the same (order or compression)"))
            failed = True
        elif unknown:
            rows.append((rel, "FAIL", "%d members differ, %d not known: %s" % (
                len(diff), len(unknown), " ".join(unknown[:15]) + (" ..." if len(unknown) > 15 else ""))))
            failed = True
        else:
            rows.append((rel, "known", "%d members differ, all known (F59, F60; N15-4): %s" % (
                len(diff), " ".join(diff[:6]) + (" ..." if len(diff) > 6 else ""))))
    if not rows:
        rows.append(("(no archives)", "FAIL", "no standalone, toolchain or wheel archive in A or B"))
        failed = True
    lines = ["| file | result | detail |", "|---|---|---|"]
    lines += ["| %s | %s | %s |" % r for r in rows]
    counts = {}
    for r in rows:
        counts[r[1]] = counts.get(r[1], 0) + 1
    lines.append("")
    lines.append(", ".join("%s %d" % kv for kv in sorted(counts.items())))
    text = "\n".join(lines)
    print(text)
    if summary:
        with open(summary, "a", encoding="utf-8") as f:
            f.write("## Archives against main's push run of this commit\n\n" + text + "\n")
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
