# canonicalize-conda

Makes a rattler-build `.conda` package byte-for-byte reproducible:
two builds of the same recipe at the same commit, on any host, give the
same file (register M-10).

Status: the reference implementation is `canonicalize-conda.py`, from
flang-pixi (`scripts/canonicalize-conda.py`, branch fix/win-crt-private-cache, the
commit after 9d390648). Its Zig port (`main.zig` and the files beside
it, below) passes both tests below. flang-pixi keeps the Python tool
until it switches.

## What it rewrites

rattler-build 0.81 writes per-build provenance into each package. The
payload (every file under the package prefix, and `info/paths.json`) is
left byte for byte. Only the following changes:

| where | what | becomes |
|---|---|---|
| every tar member | mtime, uid/gid, uname/gname, pax mtime/atime/ctime | `--epoch`, 0, empty, removed |
| `info/index.json` | `timestamp` | epoch × 1000; JSON rewritten with `indent=2`, sorted keys, trailing newline |
| `info/about.json`, `info/recipe/rendered_recipe.yaml` | each `--map OLD=NEW` prefix, in its `/`, `\` and `\\` spellings and as a `file:///` URL | `NEW` (longest `OLD` first) |
| same two files | `rattler-build_<name>_<9+ digits>` build-dir names | the digits removed |
| same two files | `host_env_placehold_placehold...` padding | `host_env_placehold` |
| `info/index.json` | `depends`, `constrains` (sets; run exports in rattler-build's hash-map order) | sorted (code points), when every item is a string |
| rendered recipe | `library_to_package:` block (a hash map, random order) | its lines sorted |
| rendered recipe | the `depends:` and `constraints:` lists of `run:` under `finalized_dependencies:` and `finalized_cache_dependencies:` (sets; run exports in hash-map order) | items (a `- ` line and its deeper lines) sorted by their text |
| rendered recipe | each `resolved:` list (solver order varies) | items sorted by their `fn:` |
| rendered recipe | each record in a `resolved:` list (copied from the channel's current repodata, which conda-forge patches after publication) | only name, version, build, build_number, subdir, fn, channel, sha256, md5, size; identity fields only, so a different solver pick still differs |
| rendered recipe | `- __unix/__linux/__glibc/__archspec/__osx/__win/__cuda=<version>` | the name only |
| rendered recipe | `- __cuda` and `- __cuda_arch` lines | removed (the build host's GPU) |
| rendered recipe | `timestamp: <ISO-8601>` | the epoch as `%Y-%m-%dT%H:%M:%SZ` |
| rendered recipe | `indexed_timestamp: <digits>` | epoch × 1000 |
| outer zip | entry dates, attributes | 1980-01-01 00:00:00, `create_system` 3, mode 0100644, stored, zip64 entries |
| each `.tar.zst` | the zstd stream | level 19, checksum on, `nb_workers` 4 |

`url` is dropped because it is channel + subdir + fn and depends on the
mirror; `channel` is normalized by the caller's `--map`. Items of a
`resolved:` list that are not records (no `fn:`) stay as they are.
Agreed by flang-pixi, r-zig-pixi and libs-zig-pixi, 2026-12-12
(register M-10). Open limit: a repodata patch to `depends` can change
the solver's pick; only a repodata snapshot guards against that.

The member order of every tar and of the zip stays as rattler-build
wrote it.

zstd mode: the bytes depend on `nb_workers` = 0 versus >= 1 (different
framing). They do not depend on the worker count once it is >= 1, and
libzstd 1.5.7 and 1.6.0 give the same bytes (flang-pixi, 2026-12-11,
2 MB and 96 MB inputs; register ZT-119). The reference uses 4 workers,
so a port must use multi-threaded mode to reproduce the vectors. The
shared mode is decided with the Zig port.

## Use

```sh
python canonicalize-conda.py --epoch SECONDS --map OLD=NEW [--map ...] PKG.conda...
```

Packages are rewritten in place. The caller passes the output dir, the
local channel dir and the build dir as maps. flang-pixi uses
`--epoch 1796688000` (its release's `source_date_epoch`). Each stage is
canonicalized before the next stage reads it, so dependency
sha256/md5/size values in later rendered recipes match. Run with Python
>= 3.14 (`compression.zstd`) from a locked environment, so the libzstd
version is pinned too.

## The Zig port

```sh
zig build install -Dzig-libs=<env>/zig-libs/<triple>   # zig-out/bin/canonicalize-conda
canonicalize-conda --epoch SECONDS [--map OLD=NEW ...] PKG.conda...
canonicalize-conda --version     # also prints the libzstd version
```

The command line, the output and the in-place rewrite are the
reference's. It links libzstd from zig-zstd (libs-zig-pixi's static,
multithreaded libzstd 1.5.7, on universe for every subdir; `<env>` is
an environment with zig-zstd installed, `Library/zig-libs/<triple>` on
Windows). A libzstd without multithread support is refused, since its
single-threaded framing gives other bytes. libzstd 1.5.7 reproduces
the fixture and the vectors, which the reference made with 1.6.0.

| file | the reference's |
|---|---|
| `main.zig` | `main`, `canonicalize`, `canon_tar` |
| `text.zig` | `rewrite_text` for about.json and the rendered recipe, `sort_unordered_maps`, `sort_resolved_lists`, `reduce_record`, the `--map` spellings |
| `pyjson.zig` | `json.loads` and `json.dumps(indent=2, sort_keys=True)` for index.json |
| `tar.zig` | Python 3.14 tarfile: stream reading, PAX_FORMAT writing |
| `zip.zig` | Python 3.14 zipfile: reading, and writing stored ZIP64 entries |
| `zstd.zig` | compression.zstd's stream use: level 19, checksum, 4 workers |

`zig build test` runs the unit tests of `text.zig`, `pyjson.zig` and
`tar.zig`; with `-Dzig-libs` it also runs test 1 (`fixture_test.zig`).

Where the port differs from the reference, it refuses the input (exit
status 1 or 2, the package left as it was) rather than give other bytes:
- zips that rattler-build does not write: compressed, encrypted or
  overlapping entries, a stored entry whose two sizes differ, a
  non-ASCII name without the UTF-8 flag, a name with NUL or `\`, an
  Info-ZIP Unicode Path extra field, and malformed end or ZIP64 records
  that Python happens to read;
- a GNU sparse tar member, a pax keyword that is not UTF-8, a device
  number too large for its field (Python fails on the last two too);
- index.json that is not UTF-8 JSON, nested more than 10000 deep, or
  with an integer of more than 4300 digits (Python's int limit);
- on the command line: an `--epoch` that is not digits or is past
  9999-12-31 (253402300799), the `--` separator and abbreviated
  options.

It also reads every tar.zst entry to its end, so a corrupt tail or a
bad CRC is an error (the reference stops reading at the tar's end
marker). Two inputs give other bytes: in the text rules and in pax
number fields, digits are ASCII 0-9, but Python's int() and `\d` also
take other Unicode digits (rattler-build writes ASCII); and when two
`--map` spellings have the same length and one's NEW contains the
other's OLD, the reference's own order varies per run (a hash-ordered
set), while the port's is fixed.

## Tests for a port

1. **Fixture** (`fixture/`): `in.conda` is a small package that is not
   canonical yet, made by `make-fixture.py`. It exercises every row of
   the table above (including records with repodata fields and a record
   whose first field is dropped) and has a text and a binary payload file.

   ```sh
   cp fixture/in.conda out.conda
   <tool> --epoch 1796688000 --map /home/runner/work/x/o=/o \
     --map /home/runner/work/x/channel=/channel out.conda
   sha256sum -c fixture/expected.sha256
   ```

2. **Idempotence on real packages** (`flang-vectors.tsv`): canonical
   packages come back byte-identical, so the port re-canonicalizes
   flang-pixi's packages with `--epoch 1796688000` and no maps, and each
   sha256 must stay as listed. The packages come from flang-pixi's CI
   run artifacts for the listed commit (too large to check in). The
   reference passes both tests (2026-12-12). The vectors are flang-pixi
   commit 4302f080, CI run 48957478115, each equal to an independent
   local build (omega, omicron, delta win2025 VM). The sorted index.json
   `depends` (2026-12-14) changes 8 of those 30 packages (flang-pixi's
   count: recipe run dependencies, then the `__glibc`/`__osx` run
   export); their vectors are to be made again with the new rule.
