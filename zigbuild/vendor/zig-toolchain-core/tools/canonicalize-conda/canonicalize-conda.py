#!/usr/bin/env python3
"""Make a rattler-build .conda byte-for-byte reproducible (docs/10 2026-12-07).

Usage: canonicalize-conda.py --epoch SECONDS --map OLD=NEW [--map ...] PKG.conda...

Two builds of the same recipe at the same commit give the same payload (the
recipes map their build paths and drop the VC revision), but rattler-build
0.81 still writes per-build provenance into the package:
  - every tar member's mtime and index.json `timestamp` = the build time;
  - info/about.json `channels` and info/recipe/rendered_recipe.yaml (build
    directories, channel URLs, the build timestamp, and the url/channel/
    timestamps of each resolved dependency record) = the local paths;
  - each resolved dependency record = conda-forge's repodata at solve time,
    which conda-forge patches after publication.
This rewrites each package in place:
  - mtimes -> EPOCH, uid/gid 0, no user/group names, member order kept;
  - index.json timestamp -> EPOCH (ms); rendered recipe `timestamp:` -> EPOCH;
    `indexed_timestamp:` -> EPOCH (ms);
  - every --map OLD prefix -> NEW in about.json and rendered_recipe.yaml (the
    caller passes the output dir, the local channel dir and the build dir);
  - resolved records -> name, version, build, build_number, subdir, fn,
    channel, sha256, md5, size, sorted by fn;
  - the zip is rewritten with fixed entry dates, the tar.zst members
    recompressed with fixed zstd parameters.
Payload files are not touched (paths.json and every file under the package
prefix keep their bytes). Each stage canonicalizes before the next stage
consumes it, so dependency sha256/md5/size in later rendered recipes match.
Requires Python >= 3.14 (compression.zstd); run with the locked pixi env's
python so the zstd library version is pinned too.
"""
import argparse, io, json, os, re, shutil, sys, tarfile, tempfile, zipfile
from compression import zstd

LEVEL = 19
ZOPTS = {zstd.CompressionParameter.compression_level: LEVEL,
         zstd.CompressionParameter.nb_workers: 4,
         zstd.CompressionParameter.checksum_flag: 1}
ZIP_DATE = (1980, 1, 1, 0, 0, 0)


def rewrite_text(name, data, epoch, maps):
    if name == "info/index.json":
        d = json.loads(data)
        d["timestamp"] = epoch * 1000
        # dependency lists are sets; rattler-build writes the run exports
        # in hash-map order, which differs per build (r-zig-slim's
        # `depends`, r-zig 2026-12-14): sort them
        for k in ("depends", "constrains"):
            if isinstance(d.get(k), list) and all(isinstance(x, str) for x in d[k]):
                d[k] = sorted(d[k])
        return (json.dumps(d, indent=2, sort_keys=True) + "\n").encode()
    if name in ("info/about.json", "info/recipe/rendered_recipe.yaml"):
        t = data.decode()
        for old, new in maps:  # longest first, set by main()
            t = t.replace(old, new)
        # build directory names carry the build time: rattler-build_<pkg>_h<hash>_<secs>
        # (multi-output recipes: rattler-build_<name>-split_<secs>, no hash)
        t = re.sub(r"(rattler-build_[A-Za-z0-9._-]+?)_\d{9,}(?=[/\s\\]|$)", r"\1", t, flags=re.M)
        # the host prefix is padded with _placehold up to a fixed length, so
        # its padding depends on the length of the build path
        t = re.sub(r"host_env_placehold[_placehold]*", "host_env_placehold", t)
        if name.endswith(".yaml"):
            t = sort_unordered_maps(t)
            t = sort_resolved_lists(t)
            t = sort_run_lists(t)
            # build-host facts (glibc version, CPU microarchitecture, kernel,
            # macOS / Windows versions) listed as virtual packages: omega and
            # a GitHub runner differed only by these (2026-12-08)
            t = re.sub(r"(?m)^(\s*- __(?:unix|linux|glibc|archspec|osx|win|cuda))=\S+$", r"\1", t)
            # a GPU on the build host adds __cuda / __cuda_arch (kappa, not a
            # CI runner): whether the host has one is no property of the package
            t = re.sub(r"(?m)^\s*- __cuda(?:_arch)?(?:=\S+)?\n", "", t)
            iso = __import__("datetime").datetime.fromtimestamp(epoch, __import__("datetime").UTC).strftime("%Y-%m-%dT%H:%M:%SZ")
            t = re.sub(r"(?m)^(\s*timestamp: )\d{4}-\d\d-\d\dT[0-9:.]+Z$", rf"\g<1>{iso}", t)
            t = re.sub(r"(?m)^(\s*indexed_timestamp: )\d+$", rf"\g<1>{epoch * 1000}", t)
        return t.encode()
    return None


def sort_unordered_maps(t):
    """rattler-build 0.81 writes staging_library_name_map.library_to_package
    (a hash map) in a different order on every run (flang-rt-zig, 2026-12-07):
    sort the entries of that block."""
    lines = t.split("\n"); out = []; i = 0
    while i < len(lines):
        out.append(lines[i])
        m = re.match(r"^(\s*)library_to_package:\s*$", lines[i])
        i += 1
        if m:
            ind = len(m.group(1)); block = []
            while i < len(lines) and lines[i].strip() and len(lines[i]) - len(lines[i].lstrip()) > ind:
                block.append(lines[i]); i += 1
            out.extend(sorted(block))
    return "\n".join(out)


def sort_resolved_lists(t):
    """The solver's `resolved:` package lists (finalized_cache_dependencies of
    a staging output, flang-rt-zig) come out in a different order per build
    (omega vs CI, 2026-12-09): sort each list's items by their `fn:`, and
    reduce each record to its identity fields (reduce_record)."""
    lines = t.split("\n"); out = []; i = 0
    while i < len(lines):
        out.append(lines[i])
        m = re.match(r"^(\s*)resolved:\s*$", lines[i])
        i += 1
        if not m:
            continue
        ind = len(m.group(1))
        items = []; item_ind = None
        while i < len(lines):
            ln = lines[i]
            lead = len(ln) - len(ln.lstrip())
            if not ln.strip():
                break
            if item_ind is None and ln.lstrip().startswith("- ") and ind <= lead <= ind + 2:
                item_ind = lead  # items sit at the key's indent or 2 deeper
            if item_ind is not None and lead == item_ind and ln.lstrip().startswith("- "):
                items.append([ln]); i += 1; continue
            if items and lead > item_ind:
                items[-1].append(ln); i += 1; continue
            break
        def key(it):
            for ln in it:
                mm = re.match(r"^\s*-?\s*fn: (.*)$", ln)
                if mm:
                    return mm.group(1)
            return "\n".join(it)
        for it in sorted(items, key=key):
            out.extend(reduce_record(it, item_ind))
    return "\n".join(out)


RUN_PARENTS = ("finalized_dependencies", "finalized_cache_dependencies")


def sort_run_lists(t):
    """The finalized run requirements (`run:` under finalized_dependencies
    and finalized_cache_dependencies: its `depends:` and `constraints:`
    lists) hold the run exports in rattler-build's hash-map order, which
    differs per build (every r-zig output, two builds of one commit,
    2026-12-14). They are sets: sort each list's items (a `- ` line and
    its deeper lines) by their text."""
    lines = t.split("\n"); out = []; i = 0; top = None; in_run = False
    while i < len(lines):
        ln = lines[i]; out.append(ln); i += 1
        lead = len(ln) - len(ln.lstrip())
        if ln.strip() and lead == 0:
            top = ln.split(":", 1)[0] if re.match(r"^[A-Za-z0-9_]+:\s*$", ln) else None
            in_run = False; continue
        if top not in RUN_PARENTS:
            continue
        if lead == 2 and ln.strip():
            in_run = re.match(r"^\s*run:\s*$", ln) is not None; continue
        m = re.match(r"^(\s*)(depends|constraints):\s*$", ln)
        if not in_run or not m:
            continue
        ind = len(m.group(1)); items = []; item_ind = None
        while i < len(lines):
            nx = lines[i]; nl = len(nx) - len(nx.lstrip())
            if not nx.strip():
                break
            dash = nx.lstrip().startswith("- ")
            if item_ind is None and dash and ind <= nl <= ind + 2:
                item_ind = nl
            if item_ind is not None and nl == item_ind and dash:
                items.append([nx]); i += 1; continue
            if items and nl > item_ind:
                items[-1].append(nx); i += 1; continue
            break
        for it in sorted(items, key=lambda it: "\n".join(it)):
            out.extend(it)
    return "\n".join(out)


# conda-forge patches the repodata of published packages (CI 48815756463 vs
# bc2258d, 2026-12-12: license_family added to libnghttp2, vc, vs2022_win-64),
# and rattler-build copies each resolved record from the current repodata:
# keep only the fields that identify the file. url is channel + subdir + fn
# (mirror-dependent); a different solver pick still differs (sha256).
RECORD_KEEP = {"name", "version", "build", "build_number", "subdir", "fn",
               "channel", "sha256", "md5", "size"}


def reduce_record(it, item_ind):
    """Split one resolved item into its fields (first field on the `- ` line,
    later ones 2 deeper, deeper lines continue the field before) and keep the
    RECORD_KEEP fields. Items that are no records stay as they are."""
    fields = []
    for ln in it:
        lead = len(ln) - len(ln.lstrip()); st = ln.lstrip()
        if lead == item_ind and st.startswith("- "):
            fields.append([st[2:]])
        elif lead == item_ind + 2 and not st.startswith("- "):
            fields.append([st])
        else:
            fields[-1].append(ln)
    keys = [re.match(r"([A-Za-z0-9_]+):( |$)", f[0]) for f in fields]
    if not all(keys) or "fn" not in {k.group(1) for k in keys}:
        return it
    out = []
    for k, f in zip(keys, fields):
        if k.group(1) in RECORD_KEEP:
            out.append(" " * item_ind + ("  " if out else "- ") + f[0])
            out.extend(f[1:])
    return out


def canon_tar(src_bytes_reader, dst_writer, epoch, maps):
    with tarfile.open(fileobj=src_bytes_reader, mode="r|") as tin, \
         tarfile.open(fileobj=dst_writer, mode="w|", format=tarfile.PAX_FORMAT) as tout:
        for m in tin:
            m.mtime = epoch
            m.uid = m.gid = 0
            m.uname = m.gname = ""
            m.pax_headers = {k: v for k, v in m.pax_headers.items()
                             if k not in ("mtime", "atime", "ctime")}
            if m.isfile():
                data = tin.extractfile(m).read()
                new = rewrite_text(m.name, data, epoch, maps)
                if new is not None:
                    data = new
                    m.size = len(data)
                tout.addfile(m, io.BytesIO(data))
            else:
                tout.addfile(m)


def canonicalize(path, epoch, maps):
    tmpdir = os.path.dirname(os.path.abspath(path))
    with zipfile.ZipFile(path) as zin, \
         tempfile.NamedTemporaryFile(dir=tmpdir, suffix=".conda.tmp", delete=False) as tf:
        tmp = tf.name
        with zipfile.ZipFile(tf, "w", compression=zipfile.ZIP_STORED, allowZip64=True) as zout:
            for zi in zin.infolist():
                out = zipfile.ZipInfo(zi.filename, ZIP_DATE)
                out.compress_type = zipfile.ZIP_STORED
                out.create_system = 3
                out.external_attr = 0o100644 << 16
                with zin.open(zi) as src, zout.open(out, "w", force_zip64=True) as dst:
                    if zi.filename.endswith(".tar.zst"):
                        with zstd.ZstdFile(src, "r") as zr, \
                             zstd.ZstdFile(dst, "w", options=ZOPTS) as zw:
                            canon_tar(zr, zw, epoch, maps)
                    else:
                        shutil.copyfileobj(src, dst, 1 << 20)
    os.chmod(tmp, 0o644)
    os.replace(tmp, path)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--epoch", type=int, required=True)
    ap.add_argument("--map", action="append", default=[], metavar="OLD=NEW")
    ap.add_argument("pkgs", nargs="+")
    a = ap.parse_args()
    maps = []
    for m in a.map:
        old, _, new = m.partition("=")
        old = old.rstrip("/\\")
        if not old or not _:  # an empty OLD would match between every character
            sys.exit(f"bad --map {m!r}")
        # Windows paths appear as C:\\x, C:/x and (in YAML) C:\\\\x
        forms = {old, old.replace("\\", "/"), old.replace("\\", "\\\\")}
        for f in forms:
            maps += [("file:///" + f.lstrip("/"), "file://" + new), (f, new)]
    maps.sort(key=lambda p: -len(p[0]))
    for p in a.pkgs:
        canonicalize(p, a.epoch, maps)
        print("canonical", os.path.basename(p))


if __name__ == "__main__":
    main()
