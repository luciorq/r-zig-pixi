#!/usr/bin/env python3
"""Write a small non-canonical .conda that exercises every rewrite of
canonicalize-conda.py (the shared canonicalizer's reference).

Usage: make-fixture.py OUT.conda

The input is made to look like a rattler-build 0.81 package built at
/home/runner/work/x/o with a local channel /home/runner/work/x/channel:
build-time mtimes and owners, index.json timestamp, about.json channels,
and a rendered recipe with build dirs, padded host prefix, an unordered
library_to_package map, an unsorted resolved list whose records carry\nrepodata fields (depends, license, run_exports, url, ...), host virtual packages
(with and without a version, plus __cuda), timestamps and
indexed_timestamp, unsorted finalized run lists and an unsorted
index.json depends and constrains. Payload files (one text, one binary) must come out
byte-identical. Canonicalize with:
  --epoch 1796688000 --map /home/runner/work/x/o=/o
  --map /home/runner/work/x/channel=/channel
"""
import io, json, sys, tarfile, zipfile
from compression import zstd

T0 = 1797000000  # "build time"
B = "/home/runner/work/x"

INDEX = {"name": "fixture", "version": "1.0", "build": "h0_0", "build_number": 0,
         "subdir": "linux-64", "depends": ["zlib >=1.3", "libc", "__glibc >=2.17"],
         "constrains": ["libc-devel 2.17.*", "fixture-extra 1.0.*"],
         "timestamp": T0 * 1000 + 123}
ABOUT = {"channels": [f"file://{B}/channel", "https://prefix.dev/conda-forge"],
         "summary": "fixture"}
RECIPE = f"""recipe:
  package:
    name: fixture
build_configuration:
  directories:
    recipe_dir: {B}/repo/recipe
    host_prefix: {B}/o/bld/rattler-build_fixture_h0_{T0}/host_env_placehold_placehold_placehold_placehold_pl
    build_dir: {B}/o/bld/rattler-build_fixture_h0_{T0}/work
    output_dir: {B}/o
  channels:
  - file:///{B.lstrip('/')}/channel
  timestamp: 2026-12-10T19:20:00.123456Z
  staging_library_name_map:
    library_to_package:
      libz.so.1: zlib
      libc.so.6: glibc
      libm.so.6: glibc
finalized_dependencies:
  build:
    virtual:
    - __unix=0=0
    - __linux=6.8.0=0
    - __glibc=2.39=0
    - __archspec=1=zen4
    - __cuda=12.4=0
    resolved:
    - arch: x86_64
      build: h1
      build_number: 1
      depends:
      - libc >=2.17
      fn: zlib-1.3-h1.conda
      license: Zlib
      md5: 00000000000000000000000000000001
      name: zlib
      platform: linux
      sha256: 0000000000000000000000000000000000000000000000000000000000000001
      size: 101
      subdir: linux-64
      version: '1.3'
      url: file:///{B.lstrip('/')}/channel/linux-64/zlib-1.3-h1.conda
      channel: file:///{B.lstrip('/')}/channel/
      timestamp: 2026-12-09T10:00:00Z
      indexed_timestamp: 1797000001000
    - build: h2
      build_number: 2
      constrains:
      - libc-devel 2.17.*
      depends: []
      license: LGPL-2.1-or-later
      license_family: LGPL
      md5: 00000000000000000000000000000002
      name: libc
      run_exports:
        weak:
        - libc >=2.17
      sha256: 0000000000000000000000000000000000000000000000000000000000000002
      size: 202
      subdir: linux-64
      timestamp: 1767323045000
      version: '2.17'
      fn: libc-2.17-h2.conda
      url: https://prefix.dev/conda-forge/linux-64/libc-2.17-h2.conda
      channel: https://prefix.dev/conda-forge/
  run:
    depends:
    - spec: zlib >=1.3
      from: host
      run_export: zlib
    - source: libc
    - spec: libc >=2.17
      from: host
      run_export: libc
    constraints:
    - spec: libc-devel 2.17.*
    - spec: fixture-extra 1.0.*
"""
PAYLOAD = {"share/fixture/hello.txt": b"hello from /home/runner/work/x (payload, untouched)\n",
           "lib/libfixture.bin": bytes(range(256)) * 4}


def tar_bytes(files):
    buf = io.BytesIO()
    with tarfile.open(fileobj=buf, mode="w", format=tarfile.PAX_FORMAT) as t:
        for name, data in files.items():
            ti = tarfile.TarInfo(name)
            ti.size = len(data); ti.mtime = T0 + len(name); ti.mode = 0o644
            ti.uid = ti.gid = 1001; ti.uname = ti.gname = "runner"
            t.addfile(ti, io.BytesIO(data))
    return zstd.compress(buf.getvalue(), level=3)


def main(out):
    info = {"info/index.json": json.dumps(INDEX).encode(),
            "info/about.json": json.dumps(ABOUT).encode(),
            "info/recipe/rendered_recipe.yaml": RECIPE.encode(),
            "info/paths.json": json.dumps({"paths": sorted(PAYLOAD), "paths_version": 1}).encode()}
    with zipfile.ZipFile(out, "w", zipfile.ZIP_STORED) as z:
        z.writestr(zipfile.ZipInfo("metadata.json", (2026, 12, 10, 19, 20, 0)),
                   json.dumps({"conda_pkg_format_version": 2}))
        z.writestr(zipfile.ZipInfo("info-fixture-1.0-h0_0.tar.zst", (2026, 12, 10, 19, 20, 0)), tar_bytes(info))
        z.writestr(zipfile.ZipInfo("pkg-fixture-1.0-h0_0.tar.zst", (2026, 12, 10, 19, 20, 0)), tar_bytes(PAYLOAD))


if __name__ == "__main__":
    main(sys.argv[1])
