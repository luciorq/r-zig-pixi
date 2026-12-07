# r-zig compatibility table

Written 2026-12-06 10:21 UTC by compat/aggregate.R from 5 report(s). One result per package and leg; `table.tsv` has every row, `failures.tsv` every failure with its first error.

## Runs

| leg | reports | rows | finished | minutes (sum) | R | zig | commit | lists |
|---|---|---|---|---|---|---|---|---|
| windows-x86_64-tree | 5 | 1862 | all | 376 | R version 4.6.2 (2026-10-29 ucrt) | 0.17.1 |  | core-01.tsv core-02.tsv core-03.tsv core-04.tsv core-05.tsv |

## Every package installed (targets and dependencies)

| leg | packages | ok | not ok | pass rate | not ok by class |
|---|---|---|---|---|---|
| windows-x86_64-tree | 808 | 781 | 27 | 96.7% | dependency 14, package 10, abi 1, network 1, sysdep 1 |

## CRAN compiled packages, download ranks 1 to 500

| leg | packages | ok | not ok | pass rate | not ok by class |
|---|---|---|---|---|---|
| windows-x86_64-tree | 500 | 482 | 18 | 96.4% | package 9, dependency 8, abi 1 |

## CRAN compiled packages, ranks 501 to 1000

| leg | packages | ok | not ok | pass rate | not ok by class |
|---|---|---|---|---|---|
| windows-x86_64-tree | 5 | 5 | 0 | 100.0% |  |

## CRAN compiled packages, all ranks

| leg | packages | ok | not ok | pass rate | not ok by class |
|---|---|---|---|---|---|
| windows-x86_64-tree | 505 | 487 | 18 | 96.4% | package 9, dependency 8, abi 1 |

## Bioconductor packages of the list

| leg | packages | ok | not ok | pass rate | not ok by class |
|---|---|---|---|---|---|
| windows-x86_64-tree | 50 | 43 | 7 | 86.0% | dependency 5, package 1, sysdep 1 |

## Share of CRAN compiled-package downloads that install

| leg | ranked packages run | their share of downloads | share that installs |
|---|---|---|---|
| windows-x86_64-tree | 505 | 94.7% | 93.8% |

## One leg, two results

A package that two runs of one leg both installed, with different results (the worse one counts):

- windows-x86_64-tree arrow

## Failures

27 results; the first 300 by leg and class, all in `failures.tsv`.

| leg | package | role | status | class | first error |
|---|---|---|---|---|---|
| windows-x86_64-tree | arrow | target | install-failed | abi | lld-link: error: undefined symbol: arrow::ChunkResolver::ChunkResolver(std::__1::vector<std::__1::shared_ptr<arrow::Array>, std::__1::allocator<std::__1::shared_ptr<arrow::Array>>> const&) |
| windows-x86_64-tree | CVXR | target | skipped | dependency | failed dependency: clarabel scs |
| windows-x86_64-tree | glmGamPoi | target | skipped | dependency | failed dependency: HDF5Array h5mread rhdf5 rhdf5filters |
| windows-x86_64-tree | GOSemSim | target | skipped | dependency | failed dependency: GO.db |
| windows-x86_64-tree | gstat | target | skipped | dependency | failed dependency: FNN |
| windows-x86_64-tree | GSVA | target | skipped | dependency | failed dependency: HDF5Array h5mread rhdf5 rhdf5filters |
| windows-x86_64-tree | h5mread | target | skipped | dependency | failed dependency: rhdf5 rhdf5filters |
| windows-x86_64-tree | HDF5Array | dependency | skipped | dependency | failed dependency: h5mread rhdf5 rhdf5filters |
| windows-x86_64-tree | hdrcde | target | skipped | dependency | failed dependency: ks FNN |
| windows-x86_64-tree | ks | target | skipped | dependency | failed dependency: FNN |
| windows-x86_64-tree | rhdf5 | target | skipped | dependency | failed dependency: rhdf5filters |
| windows-x86_64-tree | rugarch | target | skipped | dependency | failed dependency: ks FNN |
| windows-x86_64-tree | Seurat | target | skipped | dependency | failed dependency: uwot FNN |
| windows-x86_64-tree | umap | target | skipped | dependency | failed dependency: reticulate |
| windows-x86_64-tree | uwot | target | skipped | dependency | failed dependency: FNN |
| windows-x86_64-tree | GO.db | dependency | unavailable | network | not in CRAN or Bioconductor for this R |
| windows-x86_64-tree | Cairo | target | install-failed | package | undefined symbol: __declspec(dllimport) DeleteDC |
| windows-x86_64-tree | clarabel | target | install-failed | package | Error in value[[3L]](cond) : |
| windows-x86_64-tree | cubature | target | install-failed | package | ERROR: compilation failed for package 'cubature' |
| windows-x86_64-tree | FNN | target | install-failed | package | error: failed to open object ANN.o: FileNotFound |
| windows-x86_64-tree | pbdZMQ | target | install-failed | package | ../zmqsrc/src\select.hpp:38:10: fatal error: 'vector' file not found |
| windows-x86_64-tree | reticulate | target | install-failed | package | event_loop.cpp:40:10: error: unknown type name 'sig_atomic_t' |
| windows-x86_64-tree | rhdf5filters | target | install-failed | package | ERROR: compilation failed for package 'rhdf5filters' |
| windows-x86_64-tree | rjags | target | install-failed | package | ERROR: configuration failed for package 'rjags' |
| windows-x86_64-tree | scs | target | install-failed | package | ERROR: compilation failed for package 'scs' |
| windows-x86_64-tree | tweedie | target | install-failed | package | error: Semantic errors in findAccelStart.f90 |
| windows-x86_64-tree | Rgraphviz | target | install-failed | sysdep | configure: error: cannot guess build type; you must specify one |
