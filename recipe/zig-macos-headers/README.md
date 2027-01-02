# zig-macos-headers

Headers and linker stubs of macOS for zig's C compiler, from open source
releases alone, as one noarch conda package (`share/zig-macos`).

| here | what |
|---|---|
| `zig-macos/` | the files as they are installed; `README`, `SOURCES.tsv` (each header's origin, tag, sha256, licence, change), `licenses/` |
| `zig_macos.zig` | writes the stubs from the headers; its tests hold headers, stubs, origins, licences and names together |
| `recipe.yaml`, `test/` | the package; `test/compile.sh DIR` also runs by hand |

To change a header or the stubs' table: edit it and its row in `SOURCES.tsv`, then

    zig run zig_macos.zig -- "$(command -v zig)" zig-macos
    zig test zig_macos.zig
    test/compile.sh zig-macos

and raise the build number (or the version, for the sources of another macOS).
The directory needs nothing outside of itself.
