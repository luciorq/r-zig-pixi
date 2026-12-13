#!/usr/bin/env python3
"""Fail when a Mach-O file in a built package holds a non-relocatable path.

Usage: check-macho-relocatable.py PKG.conda...

The recipes turn rattler-build's relinking off on osx (dynamic_linking:
binary_relocation: false; docs/10 2026-12-08): relinking re-signs every
file, and neither signer it can use is reproducible and valid on every host.
Without it nothing rewrites an absolute rpath or install name that a build
step left behind, so check every Mach-O file in the payload instead:
LC_RPATH, LC_ID_DYLIB and every LC_*_DYLIB load command must be relative
(@rpath/, @loader_path, @executable_path) or a system path (/usr/lib/,
/System/Library/). Packages without Mach-O files pass trivially, so the
check runs for every target (and on Linux for cross builds).
"""
import io, struct, sys, tarfile, zipfile
from compression import zstd

LC_ID_DYLIB, LC_RPATH = 0xD, 0x8000001C
DYLIB_CMDS = {0xC: "LC_LOAD_DYLIB", 0x80000018: "LC_LOAD_WEAK_DYLIB",
              0x8000001F: "LC_REEXPORT_DYLIB", 0x20: "LC_LAZY_LOAD_DYLIB",
              0x80000023: "LC_LOAD_UPWARD_DYLIB", LC_ID_DYLIB: "LC_ID_DYLIB"}
OK_PREFIXES = ("@rpath/", "@loader_path", "@executable_path", "/usr/lib/", "/System/Library/")


def cstr(b, off):
    end = b.index(b"\0", off)
    return b[off:end].decode("utf-8", "replace")


def macho_paths(b):
    """Yield (command name, path) for one thin 64-bit Mach-O image."""
    if len(b) < 32 or struct.unpack_from("<I", b, 0)[0] != 0xFEEDFACF:
        return
    ncmds = struct.unpack_from("<I", b, 16)[0]
    off = 32
    for _ in range(ncmds):
        cmd, size = struct.unpack_from("<II", b, off)
        if cmd == LC_RPATH:
            yield "LC_RPATH", cstr(b, off + struct.unpack_from("<I", b, off + 8)[0])
        elif cmd in DYLIB_CMDS:
            yield DYLIB_CMDS[cmd], cstr(b, off + struct.unpack_from("<I", b, off + 8)[0])
        off += size


def thin_images(b):
    magic = struct.unpack_from(">I", b, 0)[0] if len(b) >= 4 else 0
    if magic in (0xCAFEBABE, 0xCAFEBABF):  # fat (big-endian header)
        n = struct.unpack_from(">I", b, 4)[0]
        wide = magic == 0xCAFEBABF
        for i in range(n):
            if wide:
                _, _, o, s, _, _ = struct.unpack_from(">iiQQII", b, 8 + i * 32)
            else:
                _, _, o, s, _ = struct.unpack_from(">iiIII", b, 8 + i * 20)
            yield b[o:o + s]
    else:
        yield b


def check(pkg):
    bad = []; n = 0
    with zipfile.ZipFile(pkg) as z:
        for name in z.namelist():
            if not (name.startswith("pkg-") and name.endswith(".tar.zst")):
                continue
            with z.open(name) as f, zstd.ZstdFile(f) as zf, tarfile.open(fileobj=zf, mode="r|") as t:
                for m in t:
                    if not m.isfile():
                        continue
                    data = t.extractfile(m).read()
                    for img in thin_images(data):
                        found = False
                        for kind, path in macho_paths(img):
                            found = True
                            if not path.startswith(OK_PREFIXES):
                                bad.append(f"{m.name}: {kind} {path}")
                        n += found
    return n, bad


def main():
    rc = 0
    for pkg in sys.argv[1:]:
        n, bad = check(pkg)
        name = pkg.rsplit("/", 1)[-1]
        if bad:
            rc = 1
            print(f"check-macho-relocatable: {name}: {len(bad)} non-relocatable path(s):", file=sys.stderr)
            for line in bad[:50]:
                print("  " + line, file=sys.stderr)
        else:
            print(f"macho relocatable OK: {name} ({n} Mach-O files)")
    sys.exit(rc)


if __name__ == "__main__":
    main()
