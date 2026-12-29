# Contributing to r-zig-pixi

Thank you for trying r-zig. The most useful contribution is a report of
a package that does not build or load: each one becomes a row of the
stress suite or of the compatibility table, and stays tested.

## Report a package that does not build

Open an issue with the "A package does not build" form. It asks for:

- the package and its version, and where it comes from (CRAN,
  Bioconductor, a repository URL);
- your platform (`R.version$platform`) and how you installed r-zig
  (conda packages, wheels, a standalone archive, or built from this
  repository), with the build number
  (`R.version.string` and, for conda, `pixi list r-zig-base`; before
  build 19, `pixi list r-zig-slim`);
- the first error of the install log, and the log itself;
- what `R CMD config CC` prints.

Before you report, check the compatibility table
(`compat/results/`): a known failure is listed there with its cause.

## Report anything else

The "Bug" form: what you ran, what happened, what you expected, the
platform and the build number.

## Change the code

- **Read first:** [the goals and principles](.github/devdocs/CONVENTIONS.md#goals-and-principles)
  (one build path on every OS, in `build.zig` and Zig tools; no host
  path, compiler or library; both zigs) and [the map of the
  records](.github/devdocs/README.md).
- **Build and test:** the README's "Run R from source without
  packaging" section. In short: `pixi run build`, `pixi run toolchain`,
  `pixi run smoke`, `pixi run check`, and `pixi run rzig-test` for rzig,
  the compiler front end and its applets. The stress suite is
  `stress/README.md`, the compatibility table `compat/README.md`.
- **zig-toolchain-core:** a release that the four `build.zig.zon` files
  name by url and hash. To build with a local checkout, pass
  `--fork=<core checkout>` to `zig build` or to `scripts/zig-build.sh`
  (README, "A local zig-toolchain-core"). r-zig takes a change to core
  as a new release: the manifests, `recipe/recipe.yaml` and
  `recipe/emscripten-wasm32/recipe.yaml` move to its url, hash and
  sha256 together. `pixi run rzig-test` checks that they name the same
  url and hash.
- **Both zigs:** a change must work with conda-forge's zig and with
  upstream zig (PyPI's `ziglang`). The README's "Build with upstream
  zig" section says how to run the second.
- **Commits:** Conventional Commits with one of `feat`, `fix`, `chore`,
  `docs`, `test`, `refactor` and no other type (a workflow change is
  `chore`; the scope in `chore(ci):` is optional); one commit per
  topic. No attribution lines in commit messages or pull request
  bodies.
- **Records:** a change that takes a decision, or rests on a finding,
  says so in `.github/devdocs/<branch>/PLAN.md`: the options, the
  reason, the evidence (a run id, a host and a date).
- **Pull requests:** CI's push tier runs on every push that changes
  code. A pull request that changes only docs (`*.md`,
  `.github/devdocs/`, `LICENSE`) starts no run. A maintainer adds the
  `full-ci` label for the full matrix and the conda-forge zig gate. A
  pull request that changes code merges only with a green `full-ci` run
  on its head (`.github/devdocs/b16-ci/PLAN.md`).
  Results are read row by row, never from the job status alone.

## Licence

Contributions are under the repository's MIT licence. Patches to R, to
busybox-w32 and to GNU make keep those projects' licences (the scope
note in `LICENSE`).
