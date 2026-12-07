# r-zig compatibility table

Written 2026-12-04 12:55 UTC by compat/aggregate.R from 34 report(s). One result per package and leg; `table.tsv` has every row, `failures.tsv` every failure with its first error.

## Runs

| leg | reports | rows | finished | minutes (sum) | R | zig | commit | lists |
|---|---|---|---|---|---|---|---|---|
| linux-x86_64-tree-conda-zig | 17 | 19236 | all | 4637.2 | R version 4.6.2 (2026-10-29) | 0.17.1 | 6db481ef0506 | core.tsv rest-01.tsv rest-02.tsv rest-03.tsv rest-04.tsv rest-05.tsv rest-06.tsv rest-07.tsv rest-08.tsv rest-09.tsv rest-10.tsv rest-11.tsv rest-12.tsv rest-13.tsv rest-14.tsv rest-15.tsv rest-16.tsv |
| linux-x86_64-tree-upstream-zig | 17 | 19236 | all | 6408.4 | R version 4.6.2 (2026-10-29) | 0.17.1 | 6db481ef0506 | core.tsv rest-01.tsv rest-02.tsv rest-03.tsv rest-04.tsv rest-05.tsv rest-06.tsv rest-07.tsv rest-08.tsv rest-09.tsv rest-10.tsv rest-11.tsv rest-12.tsv rest-13.tsv rest-14.tsv rest-15.tsv rest-16.tsv |

## Every package installed (targets and dependencies)

| leg | packages | ok | not ok | pass rate | not ok by class |
|---|---|---|---|---|---|
| linux-x86_64-tree-conda-zig | 7123 | 6937 | 186 | 97.4% | dependency 110, package 37, sysdep 35, toolchain 3, network 1 |
| linux-x86_64-tree-upstream-zig | 7123 | 6936 | 187 | 97.4% | dependency 110, package 38, sysdep 35, toolchain 3, network 1 |

## CRAN compiled packages, download ranks 1 to 500

| leg | packages | ok | not ok | pass rate | not ok by class |
|---|---|---|---|---|---|
| linux-x86_64-tree-conda-zig | 500 | 491 | 9 | 98.2% | sysdep 9 |
| linux-x86_64-tree-upstream-zig | 500 | 491 | 9 | 98.2% | sysdep 9 |

## CRAN compiled packages, ranks 501 to 1000

| leg | packages | ok | not ok | pass rate | not ok by class |
|---|---|---|---|---|---|
| linux-x86_64-tree-conda-zig | 500 | 486 | 14 | 97.2% | package 6, dependency 4, sysdep 4 |
| linux-x86_64-tree-upstream-zig | 500 | 485 | 15 | 97.0% | package 7, dependency 4, sysdep 4 |

## CRAN compiled packages, ranks 1001 to 2000

| leg | packages | ok | not ok | pass rate | not ok by class |
|---|---|---|---|---|---|
| linux-x86_64-tree-conda-zig | 999 | 965 | 34 | 96.6% | dependency 18, package 10, sysdep 6 |
| linux-x86_64-tree-upstream-zig | 999 | 965 | 34 | 96.6% | dependency 18, package 10, sysdep 6 |

## CRAN compiled packages, ranks above 2000

| leg | packages | ok | not ok | pass rate | not ok by class |
|---|---|---|---|---|---|
| linux-x86_64-tree-conda-zig | 3710 | 3614 | 96 | 97.4% | dependency 62, package 16, sysdep 16, toolchain 2 |
| linux-x86_64-tree-upstream-zig | 3710 | 3614 | 96 | 97.4% | dependency 62, package 16, sysdep 16, toolchain 2 |

## CRAN compiled packages, all ranks

| leg | packages | ok | not ok | pass rate | not ok by class |
|---|---|---|---|---|---|
| linux-x86_64-tree-conda-zig | 5709 | 5556 | 153 | 97.3% | dependency 84, sysdep 35, package 32, toolchain 2 |
| linux-x86_64-tree-upstream-zig | 5709 | 5555 | 154 | 97.3% | dependency 84, sysdep 35, package 33, toolchain 2 |

## Bioconductor packages of the list

| leg | packages | ok | not ok | pass rate | not ok by class |
|---|---|---|---|---|---|
| linux-x86_64-tree-conda-zig | 50 | 48 | 2 | 96.0% | dependency 1, toolchain 1 |
| linux-x86_64-tree-upstream-zig | 50 | 48 | 2 | 96.0% | dependency 1, toolchain 1 |

## Share of CRAN compiled-package downloads that install

| leg | ranked packages run | their share of downloads | share that installs |
|---|---|---|---|
| linux-x86_64-tree-conda-zig | 5709 | 100.0% | 99.5% |
| linux-x86_64-tree-upstream-zig | 5709 | 100.0% | 99.5% |

## Packages whose result differs between legs

1 of the 7123 packages that more than one leg ran.

| package | linux-x86_64-tree-conda-zig | linux-x86_64-tree-upstream-zig |
|---|---|---|
| rmsb | ok | install-failed (package) |

## Failures

373 results; the first 300 by leg and class, all in `failures.tsv`.

| leg | package | role | status | class | first error |
|---|---|---|---|---|---|
| linux-x86_64-tree-conda-zig | abn | target | skipped | dependency | failed dependency: Rgraphviz rjags |
| linux-x86_64-tree-conda-zig | artma | target | skipped | dependency | failed dependency: box |
| linux-x86_64-tree-conda-zig | baggingbwsel | target | skipped | dependency | failed dependency: misc3d |
| linux-x86_64-tree-conda-zig | bartMachine | dependency | skipped | dependency | failed dependency: bartMachineJARs rJava |
| linux-x86_64-tree-conda-zig | bartMachineJARs | dependency | skipped | dependency | failed dependency: rJava |
| linux-x86_64-tree-conda-zig | bartXViz | target | skipped | dependency | failed dependency: bartMachine bartMachineJARs rJava |
| linux-x86_64-tree-conda-zig | bayescount | target | skipped | dependency | failed dependency: runjags rjags |
| linux-x86_64-tree-conda-zig | BayesTools | target | skipped | dependency | failed dependency: rjags |
| linux-x86_64-tree-conda-zig | beastier | dependency | skipped | dependency | failed dependency: rJava |
| linux-x86_64-tree-conda-zig | Bestie | target | skipped | dependency | failed dependency: BiDAG Rgraphviz |
| linux-x86_64-tree-conda-zig | BiDAG | target | skipped | dependency | failed dependency: Rgraphviz |
| linux-x86_64-tree-conda-zig | bigGP | target | skipped | dependency | failed dependency: Rmpi |
| linux-x86_64-tree-conda-zig | bmggum | target | skipped | dependency | failed dependency: GGUM xlsx rJava xlsxjars |
| linux-x86_64-tree-conda-zig | BNSP | target | skipped | dependency | failed dependency: plot3D misc3d |
| linux-x86_64-tree-conda-zig | boodd | target | skipped | dependency | failed dependency: geoR |
| linux-x86_64-tree-conda-zig | camtrapdp | dependency | skipped | dependency | failed dependency: EML jqr |
| linux-x86_64-tree-conda-zig | clusterProfiler | dependency | skipped | dependency | failed dependency: enrichplot GO.db GOSemSim DOSE |
| linux-x86_64-tree-conda-zig | CohortIncidence | target | skipped | dependency | failed dependency: DatabaseConnector rJava SqlRender |
| linux-x86_64-tree-conda-zig | CohortMethod | target | skipped | dependency | failed dependency: DatabaseConnector FeatureExtraction SqlRender rJava |
| linux-x86_64-tree-conda-zig | CopulaSCR | target | skipped | dependency | failed dependency: Rgraphviz |
| linux-x86_64-tree-conda-zig | cosimmr | target | skipped | dependency | failed dependency: R2jags rjags |
| linux-x86_64-tree-conda-zig | CoSMoS | target | skipped | dependency | failed dependency: plot3D misc3d |
| linux-x86_64-tree-conda-zig | cpr | target | skipped | dependency | failed dependency: plot3D misc3d |
| linux-x86_64-tree-conda-zig | Crossover | target | skipped | dependency | failed dependency: rJava JavaGD |
| linux-x86_64-tree-conda-zig | ct | target | skipped | dependency | failed dependency: camtrapdp EML jqr |
| linux-x86_64-tree-conda-zig | curvHDR | target | skipped | dependency | failed dependency: feature misc3d ptinpoly plot3D |
| linux-x86_64-tree-conda-zig | CytoSimplex | target | skipped | dependency | failed dependency: plot3D misc3d |
| linux-x86_64-tree-conda-zig | DatabaseConnector | dependency | skipped | dependency | failed dependency: rJava SqlRender |
| linux-x86_64-tree-conda-zig | distcomp | target | skipped | dependency | failed dependency: homomorpheR sodium |
| linux-x86_64-tree-conda-zig | doRedis | target | skipped | dependency | failed dependency: redux |
| linux-x86_64-tree-conda-zig | DOSE | dependency | skipped | dependency | failed dependency: GOSemSim GO.db |
| linux-x86_64-tree-conda-zig | ecr | target | skipped | dependency | failed dependency: plot3D plot3Drgl misc3d |
| linux-x86_64-tree-conda-zig | EML | dependency | skipped | dependency | failed dependency: jqr |
| linux-x86_64-tree-conda-zig | emplikDTA | target | skipped | dependency | failed dependency: misc3d |
| linux-x86_64-tree-conda-zig | enrichplot | dependency | skipped | dependency | failed dependency: DOSE GOSemSim GO.db |
| linux-x86_64-tree-conda-zig | espadon | target | skipped | dependency | failed dependency: misc3d sodium |
| linux-x86_64-tree-conda-zig | EthSEQ | target | skipped | dependency | failed dependency: plot3D misc3d |
| linux-x86_64-tree-conda-zig | ExtremeRisks | target | skipped | dependency | failed dependency: plot3D misc3d |
| linux-x86_64-tree-conda-zig | fbati | target | skipped | dependency | failed dependency: pbatR fgui |
| linux-x86_64-tree-conda-zig | fChange | target | skipped | dependency | failed dependency: plot3D misc3d |
| linux-x86_64-tree-conda-zig | fdaPDE | target | skipped | dependency | failed dependency: plot3D misc3d |
| linux-x86_64-tree-conda-zig | feature | dependency | skipped | dependency | failed dependency: plot3D misc3d |
| linux-x86_64-tree-conda-zig | FeatureExtraction | dependency | skipped | dependency | failed dependency: DatabaseConnector rJava SqlRender |
| linux-x86_64-tree-conda-zig | fluidsynth | target | skipped | dependency | failed dependency: av |
| linux-x86_64-tree-conda-zig | forensim | target | skipped | dependency | failed dependency: tcltk2 tkrplot |
| linux-x86_64-tree-conda-zig | gemtc | target | skipped | dependency | failed dependency: rjags |
| linux-x86_64-tree-conda-zig | GGUM | dependency | skipped | dependency | failed dependency: xlsx rJava xlsxjars |
| linux-x86_64-tree-conda-zig | gMCP | target | skipped | dependency | failed dependency: rJava JavaGD xlsxjars |
| linux-x86_64-tree-conda-zig | GOSemSim | target | skipped | dependency | failed dependency: GO.db |
| linux-x86_64-tree-conda-zig | GreedyExperimentalDesign | target | skipped | dependency | failed dependency: rJava |
| linux-x86_64-tree-conda-zig | homomorpheR | dependency | skipped | dependency | failed dependency: sodium |
| linux-x86_64-tree-conda-zig | jagsUI | dependency | skipped | dependency | failed dependency: rjags |
| linux-x86_64-tree-conda-zig | JavaGD | target | skipped | dependency | failed dependency: rJava |
| linux-x86_64-tree-conda-zig | JMbayes | target | skipped | dependency | failed dependency: jagsUI rjags |
| linux-x86_64-tree-conda-zig | kazaam | target | skipped | dependency | failed dependency: pbdMPI |
| linux-x86_64-tree-conda-zig | kmeRtone | target | skipped | dependency | failed dependency: venneuler rJava |
| linux-x86_64-tree-conda-zig | mapscanner | target | skipped | dependency | failed dependency: pdftools |
| linux-x86_64-tree-conda-zig | matchingMarkets | target | skipped | dependency | failed dependency: rJava |
| linux-x86_64-tree-conda-zig | metadynminer3d | target | skipped | dependency | failed dependency: misc3d |
| linux-x86_64-tree-conda-zig | mhazard | target | skipped | dependency | failed dependency: plot3D misc3d |
| linux-x86_64-tree-conda-zig | miscF | target | skipped | dependency | failed dependency: R2jags rjags |
| linux-x86_64-tree-conda-zig | mlts | target | skipped | dependency | failed dependency: pdftools |
| linux-x86_64-tree-conda-zig | morse | target | skipped | dependency | failed dependency: rjags |
| linux-x86_64-tree-conda-zig | mosum | target | skipped | dependency | failed dependency: plot3D misc3d |
| linux-x86_64-tree-conda-zig | neojags | target | skipped | dependency | failed dependency: runjags rjags |
| linux-x86_64-tree-conda-zig | nodeSub | target | skipped | dependency | failed dependency: beastier rJava |
| linux-x86_64-tree-conda-zig | NPCirc | target | skipped | dependency | failed dependency: misc3d |
| linux-x86_64-tree-conda-zig | OceanView | target | skipped | dependency | failed dependency: plot3D plot3Drgl misc3d |
| linux-x86_64-tree-conda-zig | ontologyPlot | dependency | skipped | dependency | failed dependency: Rgraphviz |
| linux-x86_64-tree-conda-zig | orthoDr | target | skipped | dependency | failed dependency: plot3D misc3d |
| linux-x86_64-tree-conda-zig | pbdSLAP | target | skipped | dependency | failed dependency: pbdMPI |
| linux-x86_64-tree-conda-zig | PDFEstimator | target | skipped | dependency | failed dependency: plot3D misc3d |
| linux-x86_64-tree-conda-zig | pexm | target | skipped | dependency | failed dependency: rjags |
| linux-x86_64-tree-conda-zig | plot3D | dependency | skipped | dependency | failed dependency: misc3d |
| linux-x86_64-tree-conda-zig | plot3Drgl | dependency | skipped | dependency | failed dependency: plot3D misc3d |
| linux-x86_64-tree-conda-zig | pmclust | target | skipped | dependency | failed dependency: pbdMPI |
| linux-x86_64-tree-conda-zig | pompp | target | skipped | dependency | failed dependency: geoR |
| linux-x86_64-tree-conda-zig | PortfolioAnalytics | target | skipped | dependency | failed dependency: ROI.plugin.symphony Rsymphony |
| linux-x86_64-tree-conda-zig | PottsUtils | target | skipped | dependency | failed dependency: miscF R2jags rjags |
| linux-x86_64-tree-conda-zig | ptinpoly | target | skipped | dependency | failed dependency: misc3d |
| linux-x86_64-tree-conda-zig | R2jags | dependency | skipped | dependency | failed dependency: rjags |
| linux-x86_64-tree-conda-zig | rcosmo | target | skipped | dependency | failed dependency: geoR |
| linux-x86_64-tree-conda-zig | readtext | dependency | skipped | dependency | failed dependency: pdftools |
| linux-x86_64-tree-conda-zig | reqres | target | skipped | dependency | failed dependency: sodium |
| linux-x86_64-tree-conda-zig | ResultModelManager | dependency | skipped | dependency | failed dependency: DatabaseConnector SqlRender rJava |
| linux-x86_64-tree-conda-zig | RoBMA | target | skipped | dependency | failed dependency: BayesTools rjags |
| linux-x86_64-tree-conda-zig | RoBSA | target | skipped | dependency | failed dependency: BayesTools rjags |
| linux-x86_64-tree-conda-zig | RoBTT | target | skipped | dependency | failed dependency: BayesTools rjags |
| linux-x86_64-tree-conda-zig | RobustBayesianCopas | target | skipped | dependency | failed dependency: rjags |
| linux-x86_64-tree-conda-zig | ROI.plugin.symphony | dependency | skipped | dependency | failed dependency: Rsymphony |
| linux-x86_64-tree-conda-zig | rolog | target | skipped | dependency | failed dependency: rswipl |
| linux-x86_64-tree-conda-zig | runjags | target | skipped | dependency | failed dependency: rjags |
| linux-x86_64-tree-conda-zig | SelfControlledCaseSeries | target | skipped | dependency | failed dependency: DatabaseConnector SqlRender ResultModelManager rJava |
| linux-x86_64-tree-conda-zig | SIBER | target | skipped | dependency | failed dependency: rjags |
| linux-x86_64-tree-conda-zig | SimEUCartelLaw | target | skipped | dependency | failed dependency: plot3D misc3d |
| linux-x86_64-tree-conda-zig | simmr | target | skipped | dependency | failed dependency: R2jags rjags |
| linux-x86_64-tree-conda-zig | SimReg | target | skipped | dependency | failed dependency: ontologyPlot Rgraphviz |
| linux-x86_64-tree-conda-zig | slasso | target | skipped | dependency | failed dependency: plot3D misc3d |
| linux-x86_64-tree-conda-zig | splmm | target | skipped | dependency | failed dependency: plot3D misc3d |
| linux-x86_64-tree-conda-zig | SqlRender | dependency | skipped | dependency | failed dependency: rJava |
| linux-x86_64-tree-conda-zig | stpp | target | skipped | dependency | failed dependency: rpanel plot3D misc3d |
| linux-x86_64-tree-conda-zig | surveyvoi | target | skipped | dependency | failed dependency: Rsymphony |
| linux-x86_64-tree-conda-zig | tall | target | skipped | dependency | failed dependency: pdftools readtext |
| linux-x86_64-tree-conda-zig | tesseract | target | skipped | dependency | failed dependency: pdftools |
| linux-x86_64-tree-conda-zig | tpfp | target | skipped | dependency | failed dependency: xlsx rJava xlsxjars |
| linux-x86_64-tree-conda-zig | TreeBUGS | target | skipped | dependency | failed dependency: runjags rjags |
| linux-x86_64-tree-conda-zig | venneuler | dependency | skipped | dependency | failed dependency: rJava |
| linux-x86_64-tree-conda-zig | xlsx | dependency | skipped | dependency | failed dependency: rJava xlsxjars |
| linux-x86_64-tree-conda-zig | xlsxjars | dependency | skipped | dependency | failed dependency: rJava |
| linux-x86_64-tree-conda-zig | XYomics | target | skipped | dependency | failed dependency: clusterProfiler enrichplot GO.db GOSemSim DOSE |
| linux-x86_64-tree-conda-zig | GO.db | dependency | unavailable | network | not in CRAN or Bioconductor for this R |
| linux-x86_64-tree-conda-zig | AnalyzeFMRI | target | install-failed | package | Error: package or namespace load failed for ‘tcltk’: |
| linux-x86_64-tree-conda-zig | BayesX | dependency | unload-failed | package | Error: (converted from warning) .onUnload failed in unloadNamespace() for 'BayesX', details: |
| linux-x86_64-tree-conda-zig | box | target | smoke-failed | package | Error: package or namespace load failed for ‘box’: |
| linux-x86_64-tree-conda-zig | cartogramR | target | install-failed | package | <env>/include/omp.h:546:39: error: expected 'match', 'adjust_args', or 'append_args' clause on 'omp declare variant' directive |
| linux-x86_64-tree-conda-zig | clustTMB | target | install-failed | package | clustTMB.cpp:128:12: error: reference to 'array' is ambiguous |
| linux-x86_64-tree-conda-zig | DALY | target | install-failed | package | Error: .onLoad failed in loadNamespace() for 'tcltk', details: |
| linux-x86_64-tree-conda-zig | fgui | dependency | install-failed | package | Error: .onLoad failed in loadNamespace() for 'tcltk', details: |
| linux-x86_64-tree-conda-zig | geoR | target | install-failed | package | Error: .onLoad failed in loadNamespace() for 'tcltk', details: |
| linux-x86_64-tree-conda-zig | GTEs | target | install-failed | package | utils.cpp:10:14: error: no member named 'MappedSparseMatrix' in namespace 'Eigen' |
| linux-x86_64-tree-conda-zig | hts | target | install-failed | package | cgm_RcppEigen.cpp:10:14: error: no member named 'MappedSparseMatrix' in namespace 'Eigen' |
| linux-x86_64-tree-conda-zig | IRISSeismic | target | unload-failed | package | Error: (converted from warning) .onUnload failed in unloadNamespace() for 'IRISSeismic', details: |
| linux-x86_64-tree-conda-zig | kpqc | target | install-failed | package | ./native/aimer192s/../common/randombytes.h./native/aimer128s/../common/randombytes.h::9292::2525::  error: error: use of undeclared identifier 'getrandom'use of undeclared identifier 'getrandom' |
| linux-x86_64-tree-conda-zig | LogConcDEAD | target | install-failed | package | Error: .onLoad failed in loadNamespace() for 'tcltk', details: |
| linux-x86_64-tree-conda-zig | lstar | target | install-failed | package | ../inst/include/libzarr/detail/common.hpp:118:11: error: always_inline function '_mm_crc32_u64' requires target feature 'crc32', but would be inlined into function 'crc32c_sse42' that is compiled with |
| linux-x86_64-tree-conda-zig | mable | target | install-failed | package | Error: .onLoad failed in loadNamespace() for 'tcltk', details: |
| linux-x86_64-tree-conda-zig | misc3d | dependency | install-failed | package | Error: .onLoad failed in loadNamespace() for 'tcltk', details: |
| linux-x86_64-tree-conda-zig | misha | target | unload-failed | package | Error: (converted from warning) .onUnload failed in unloadNamespace() for 'misha', details: |
| linux-x86_64-tree-conda-zig | PAMmisc | target | install-failed | package | Error: .onLoad failed in loadNamespace() for 'tcltk', details: |
| linux-x86_64-tree-conda-zig | pbatR | target | install-failed | package | Error: .onLoad failed in loadNamespace() for 'tcltk', details: |
| linux-x86_64-tree-conda-zig | PBSddesolve | target | unload-failed | package | Error: (converted from warning) .onUnload failed in unloadNamespace() for 'PBSddesolve', details: |
| linux-x86_64-tree-conda-zig | PBSmapping | target | unload-failed | package | Error: (converted from warning) .onUnload failed in unloadNamespace() for 'PBSmapping', details: |
| linux-x86_64-tree-conda-zig | PBSmodelling | target | install-failed | package | Error: .onLoad failed in loadNamespace() for 'tcltk', details: |
| linux-x86_64-tree-conda-zig | RAppArmor | target | install-failed | package | ERROR: configuration failed for package ‘RAppArmor’ |
| linux-x86_64-tree-conda-zig | rAverage | target | install-failed | package | Error: package or namespace load failed for ‘tcltk’: |
| linux-x86_64-tree-conda-zig | RcppCWB | target | install-failed | package | undefined symbol: setupterm |
| linux-x86_64-tree-conda-zig | redland | target | install-failed | package | ERROR: configuration failed for package ‘redland’ |
| linux-x86_64-tree-conda-zig | redux | target | install-failed | package | ERROR: configuration failed for package ‘redux’ |
| linux-x86_64-tree-conda-zig | rlibkriging | target | install-failed | package | error: cannot use absolute path as a system library: <prefix>/lib/libomp.so |
| linux-x86_64-tree-conda-zig | rpanel | dependency | install-failed | package | Error: package or namespace load failed for ‘tcltk’: |
| linux-x86_64-tree-conda-zig | rswipl | target | install-failed | package | <env>/lib/zig/libc/include/generic-glibc/threads.h:22:5: error: "threads.h did not exist before glibc 2.28" |
| linux-x86_64-tree-conda-zig | Rsymphony | target | install-failed | package | ERROR: configuration failed for package ‘Rsymphony’ |
| linux-x86_64-tree-conda-zig | stosim | target | install-failed | package | Error: package or namespace load failed for ‘tcltk’: |
| linux-x86_64-tree-conda-zig | tcltk2 | dependency | install-failed | package | Error: package or namespace load failed for ‘tcltk’: |
| linux-x86_64-tree-conda-zig | tkrplot | target | install-failed | package | Error: package or namespace load failed for ‘tcltk’: |
| linux-x86_64-tree-conda-zig | unrtf | target | install-failed | package | ld.lld: error: undefined symbol: libiconv_open |
| linux-x86_64-tree-conda-zig | xrnet | target | install-failed | package | ./CoordDescTypes.h:7:16: error: no template named 'MappedSparseMatrix' in namespace 'Eigen' |
| linux-x86_64-tree-conda-zig | zenplots | target | install-failed | package | Error: .onLoad failed in loadNamespace() for 'tcltk', details: |
| linux-x86_64-tree-conda-zig | av | target | install-failed | sysdep | <run>/zig-cache/tmp/fe10653e9c42e1167452bc906eed31a9-stdin.cpp:1:10: fatal error: 'libavfilter/version.h' file not found |
| linux-x86_64-tree-conda-zig | bigrquerystorage | target | install-failed | sysdep | <run>/zig-cache/tmp/ee4e9b32f390b9909de5fcffd3a1ae2c-stdin.cpp:1:10: fatal error: 'grpc/grpc.h' file not found |
| linux-x86_64-tree-conda-zig | coinclp | target | install-failed | sysdep | error: unable to find dynamic system library "Clp" using strategy paths_first. searched paths: |
| linux-x86_64-tree-conda-zig | colvR | target | install-failed | sysdep | error: unable to find dynamic system library "nlopt" using strategy paths_first. searched paths: |
| linux-x86_64-tree-conda-zig | flint | target | install-failed | sysdep | configure: error: failed to link FLINT library, see https://flintlib.org/ |
| linux-x86_64-tree-conda-zig | GeneralizedUmatrixGPU | target | install-failed | sysdep | ./ocl.h:9:10: fatal error: 'CL/cl.h' file not found |
| linux-x86_64-tree-conda-zig | impARI | target | install-failed | sysdep | CPPcoding_30oct.cpp:11:10: fatal error: 'boost/math/distributions/beta.hpp' file not found |
| linux-x86_64-tree-conda-zig | jqr | target | install-failed | sysdep | <run>/zig-cache/tmp/cc8ad71d2b40f11aa860b07365a988aa-stdin.c:1:10: fatal error: 'jq.h' file not found |
| linux-x86_64-tree-conda-zig | mdbx | target | install-failed | sysdep | <env>/lib/zig/libc/include/generic-glibc/sys/cachectl.h:26:10: fatal error: 'asm/cachectl.h' file not found |
| linux-x86_64-tree-conda-zig | npRmpi | target | install-failed | sysdep | configure: error: "Cannot find mpi.h header file" |
| linux-x86_64-tree-conda-zig | odbc | target | install-failed | sysdep | <run>/zig-cache/tmp/8d7bad059c6746253da65778dd58f4db-stdin.cpp:1:10: fatal error: 'sql.h' file not found |
| linux-x86_64-tree-conda-zig | OpenCL | target | install-failed | sysdep | ./ocl.h:7:10: fatal error: 'CL/opencl.h' file not found |
| linux-x86_64-tree-conda-zig | opencv | target | install-failed | sysdep | <run>/zig-cache/tmp/24910cd73ced93500d71eb83099c87ef-stdin.cpp:1:10: fatal error: 'opencv2/opencv.hpp' file not found |
| linux-x86_64-tree-conda-zig | pbdMPI | target | install-failed | sysdep | configure: error: "Cannot find mpi.h header file" |
| linux-x86_64-tree-conda-zig | pcaL1 | target | install-failed | sysdep | configure: error: Could not find Clp_C_Interface.h: |
| linux-x86_64-tree-conda-zig | pdftools | target | install-failed | sysdep | <run>/zig-cache/tmp/94681661995261952c08f587eb31fe71-stdin.cpp:1:10: fatal error: 'poppler-document.h' file not found |
| linux-x86_64-tree-conda-zig | r2sbml | target | install-failed | sysdep | CMake Error at <R_HOME>/bin/toolchain/cmake/share/cmake-4.4/Modules/FindPackageHandleStandardArgs.cmake:290 (message): |
| linux-x86_64-tree-conda-zig | RapidFuzz | target | install-failed | sysdep | rapidfuzz_distance.cpp:2:10: error: 'rapidfuzz/distance.hpp' file not found with <angled> include; use "quotes" instead |
| linux-x86_64-tree-conda-zig | Rcplex | target | install-failed | sysdep | configure: error: CPLEX include directory ./include does not exist |
| linux-x86_64-tree-conda-zig | Rhpc | target | install-failed | sysdep | configure: error: could not compile MPI program! |
| linux-x86_64-tree-conda-zig | rip.opencv | target | install-failed | sysdep | <run>/zig-cache/tmp/24910cd73ced93500d71eb83099c87ef-stdin.cpp:1:10: fatal error: 'opencv2/opencv.hpp' file not found |
| linux-x86_64-tree-conda-zig | rjags | target | install-failed | sysdep | configure: error: pkg-config file for jags 5 unavailable |
| linux-x86_64-tree-conda-zig | rJava | target | install-failed | sysdep | checking Java support in R... configure: error: absent |
| linux-x86_64-tree-conda-zig | RMariaDB | target | install-failed | sysdep | <run>/zig-cache/tmp/8b02f04f98b83ed8a0319f7463f2010e-stdin.c:1:10: fatal error: 'mysql.h' file not found |
| linux-x86_64-tree-conda-zig | Rmpi | target | install-failed | sysdep | configure: error: "Cannot find mpi.h header file" |
| linux-x86_64-tree-conda-zig | RMySQL | target | install-failed | sysdep | <run>/zig-cache/tmp/8b02f04f98b83ed8a0319f7463f2010e-stdin.c:1:10: fatal error: 'mysql.h' file not found |
| linux-x86_64-tree-conda-zig | RODBC | target | install-failed | sysdep | configure: error: "ODBC headers sql.h and sqlext.h not found" |
| linux-x86_64-tree-conda-zig | Rpoppler | target | install-failed | sysdep | configure: error: cannot determine poppler-glib compile/link flags |
| linux-x86_64-tree-conda-zig | RQuantLib | target | install-failed | sysdep | configure: error: Please install QuantLib before trying to build RQuantLib. |
| linux-x86_64-tree-conda-zig | rzmq | target | install-failed | sysdep | <run>/zig-cache/tmp/0afc81cc5e83e172377b7c65cbe982f7-stdin.cpp:1:10: fatal error: 'zmq.h' file not found |
| linux-x86_64-tree-conda-zig | sodium | target | install-failed | sysdep | <run>/zig-cache/tmp/96aaf95a77d06e66dc2041055cb21eea-stdin.c:1:10: fatal error: 'sodium.h' file not found |
| linux-x86_64-tree-conda-zig | sparselu | target | install-failed | sysdep | configure: error: Unable to determine SuiteSparse/UMFPACK linker flags. |
| linux-x86_64-tree-conda-zig | ssh | target | install-failed | sysdep | <run>/zig-cache/tmp/a7a7b5f5b48ef6c298777af6dfee8bb8-stdin.c:1:10: fatal error: 'libssh/libssh.h' file not found |
| linux-x86_64-tree-conda-zig | SurfaceMesh | target | install-failed | sysdep | <run>/lib/RcppCGAL/include/CGAL/Mesh_3/Is_mesh_domain_field_3.h:24:10: fatal error: 'boost/callable_traits/is_invocable.hpp' file not found |
| linux-x86_64-tree-conda-zig | xslt | target | install-failed | sysdep | <run>/zig-cache/tmp/696a97f5840b7caf270b84f0bddf5e86-stdin.c:1:10: fatal error: 'libxslt/xslt.h' file not found |
| linux-x86_64-tree-conda-zig | MPCR | target | install-failed | toolchain | zig: error: version '.2.17' in target triple 'x86_64-unknown-linux-gnu.2.17' is invalid |
| linux-x86_64-tree-conda-zig | polyglotSQL | target | install-failed | toolchain | error: unsupported linker arg: --exclude-libs |
| linux-x86_64-tree-conda-zig | Rgraphviz | target | install-failed | toolchain | checking dynamic linker characteristics... zig: error: version '.2.17' in target triple 'x86_64-unknown-linux-gnu.2.17' is invalid |
| linux-x86_64-tree-upstream-zig | abn | target | skipped | dependency | failed dependency: Rgraphviz rjags |
| linux-x86_64-tree-upstream-zig | artma | target | skipped | dependency | failed dependency: box |
| linux-x86_64-tree-upstream-zig | baggingbwsel | target | skipped | dependency | failed dependency: misc3d |
| linux-x86_64-tree-upstream-zig | bartMachine | dependency | skipped | dependency | failed dependency: bartMachineJARs rJava |
| linux-x86_64-tree-upstream-zig | bartMachineJARs | dependency | skipped | dependency | failed dependency: rJava |
| linux-x86_64-tree-upstream-zig | bartXViz | target | skipped | dependency | failed dependency: bartMachine bartMachineJARs rJava |
| linux-x86_64-tree-upstream-zig | bayescount | target | skipped | dependency | failed dependency: runjags rjags |
| linux-x86_64-tree-upstream-zig | BayesTools | target | skipped | dependency | failed dependency: rjags |
| linux-x86_64-tree-upstream-zig | beastier | dependency | skipped | dependency | failed dependency: rJava |
| linux-x86_64-tree-upstream-zig | Bestie | target | skipped | dependency | failed dependency: BiDAG Rgraphviz |
| linux-x86_64-tree-upstream-zig | BiDAG | target | skipped | dependency | failed dependency: Rgraphviz |
| linux-x86_64-tree-upstream-zig | bigGP | target | skipped | dependency | failed dependency: Rmpi |
| linux-x86_64-tree-upstream-zig | bmggum | target | skipped | dependency | failed dependency: GGUM xlsx rJava xlsxjars |
| linux-x86_64-tree-upstream-zig | BNSP | target | skipped | dependency | failed dependency: plot3D misc3d |
| linux-x86_64-tree-upstream-zig | boodd | target | skipped | dependency | failed dependency: geoR |
| linux-x86_64-tree-upstream-zig | camtrapdp | dependency | skipped | dependency | failed dependency: EML jqr |
| linux-x86_64-tree-upstream-zig | clusterProfiler | dependency | skipped | dependency | failed dependency: enrichplot GO.db GOSemSim DOSE |
| linux-x86_64-tree-upstream-zig | CohortIncidence | target | skipped | dependency | failed dependency: DatabaseConnector rJava SqlRender |
| linux-x86_64-tree-upstream-zig | CohortMethod | target | skipped | dependency | failed dependency: DatabaseConnector FeatureExtraction SqlRender rJava |
| linux-x86_64-tree-upstream-zig | CopulaSCR | target | skipped | dependency | failed dependency: Rgraphviz |
| linux-x86_64-tree-upstream-zig | cosimmr | target | skipped | dependency | failed dependency: R2jags rjags |
| linux-x86_64-tree-upstream-zig | CoSMoS | target | skipped | dependency | failed dependency: plot3D misc3d |
| linux-x86_64-tree-upstream-zig | cpr | target | skipped | dependency | failed dependency: plot3D misc3d |
| linux-x86_64-tree-upstream-zig | Crossover | target | skipped | dependency | failed dependency: rJava JavaGD |
| linux-x86_64-tree-upstream-zig | ct | target | skipped | dependency | failed dependency: camtrapdp EML jqr |
| linux-x86_64-tree-upstream-zig | curvHDR | target | skipped | dependency | failed dependency: feature misc3d ptinpoly plot3D |
| linux-x86_64-tree-upstream-zig | CytoSimplex | target | skipped | dependency | failed dependency: plot3D misc3d |
| linux-x86_64-tree-upstream-zig | DatabaseConnector | dependency | skipped | dependency | failed dependency: rJava SqlRender |
| linux-x86_64-tree-upstream-zig | distcomp | target | skipped | dependency | failed dependency: homomorpheR sodium |
| linux-x86_64-tree-upstream-zig | doRedis | target | skipped | dependency | failed dependency: redux |
| linux-x86_64-tree-upstream-zig | DOSE | dependency | skipped | dependency | failed dependency: GOSemSim GO.db |
| linux-x86_64-tree-upstream-zig | ecr | target | skipped | dependency | failed dependency: plot3D plot3Drgl misc3d |
| linux-x86_64-tree-upstream-zig | EML | dependency | skipped | dependency | failed dependency: jqr |
| linux-x86_64-tree-upstream-zig | emplikDTA | target | skipped | dependency | failed dependency: misc3d |
| linux-x86_64-tree-upstream-zig | enrichplot | dependency | skipped | dependency | failed dependency: DOSE GOSemSim GO.db |
| linux-x86_64-tree-upstream-zig | espadon | target | skipped | dependency | failed dependency: misc3d sodium |
| linux-x86_64-tree-upstream-zig | EthSEQ | target | skipped | dependency | failed dependency: plot3D misc3d |
| linux-x86_64-tree-upstream-zig | ExtremeRisks | target | skipped | dependency | failed dependency: plot3D misc3d |
| linux-x86_64-tree-upstream-zig | fbati | target | skipped | dependency | failed dependency: pbatR fgui |
| linux-x86_64-tree-upstream-zig | fChange | target | skipped | dependency | failed dependency: plot3D misc3d |
| linux-x86_64-tree-upstream-zig | fdaPDE | target | skipped | dependency | failed dependency: plot3D misc3d |
| linux-x86_64-tree-upstream-zig | feature | dependency | skipped | dependency | failed dependency: plot3D misc3d |
| linux-x86_64-tree-upstream-zig | FeatureExtraction | dependency | skipped | dependency | failed dependency: DatabaseConnector rJava SqlRender |
| linux-x86_64-tree-upstream-zig | fluidsynth | target | skipped | dependency | failed dependency: av |
| linux-x86_64-tree-upstream-zig | forensim | target | skipped | dependency | failed dependency: tcltk2 tkrplot |
| linux-x86_64-tree-upstream-zig | gemtc | target | skipped | dependency | failed dependency: rjags |
| linux-x86_64-tree-upstream-zig | GGUM | dependency | skipped | dependency | failed dependency: xlsx rJava xlsxjars |
| linux-x86_64-tree-upstream-zig | gMCP | target | skipped | dependency | failed dependency: rJava JavaGD xlsxjars |
| linux-x86_64-tree-upstream-zig | GOSemSim | target | skipped | dependency | failed dependency: GO.db |
| linux-x86_64-tree-upstream-zig | GreedyExperimentalDesign | target | skipped | dependency | failed dependency: rJava |
| linux-x86_64-tree-upstream-zig | homomorpheR | dependency | skipped | dependency | failed dependency: sodium |
| linux-x86_64-tree-upstream-zig | jagsUI | dependency | skipped | dependency | failed dependency: rjags |
| linux-x86_64-tree-upstream-zig | JavaGD | target | skipped | dependency | failed dependency: rJava |
| linux-x86_64-tree-upstream-zig | JMbayes | target | skipped | dependency | failed dependency: jagsUI rjags |
| linux-x86_64-tree-upstream-zig | kazaam | target | skipped | dependency | failed dependency: pbdMPI |
| linux-x86_64-tree-upstream-zig | kmeRtone | target | skipped | dependency | failed dependency: venneuler rJava |
| linux-x86_64-tree-upstream-zig | mapscanner | target | skipped | dependency | failed dependency: pdftools |
| linux-x86_64-tree-upstream-zig | matchingMarkets | target | skipped | dependency | failed dependency: rJava |
| linux-x86_64-tree-upstream-zig | metadynminer3d | target | skipped | dependency | failed dependency: misc3d |
| linux-x86_64-tree-upstream-zig | mhazard | target | skipped | dependency | failed dependency: plot3D misc3d |
| linux-x86_64-tree-upstream-zig | miscF | target | skipped | dependency | failed dependency: R2jags rjags |
| linux-x86_64-tree-upstream-zig | mlts | target | skipped | dependency | failed dependency: pdftools |
| linux-x86_64-tree-upstream-zig | morse | target | skipped | dependency | failed dependency: rjags |
| linux-x86_64-tree-upstream-zig | mosum | target | skipped | dependency | failed dependency: plot3D misc3d |
| linux-x86_64-tree-upstream-zig | neojags | target | skipped | dependency | failed dependency: runjags rjags |
| linux-x86_64-tree-upstream-zig | nodeSub | target | skipped | dependency | failed dependency: beastier rJava |
| linux-x86_64-tree-upstream-zig | NPCirc | target | skipped | dependency | failed dependency: misc3d |
| linux-x86_64-tree-upstream-zig | OceanView | target | skipped | dependency | failed dependency: plot3D plot3Drgl misc3d |
| linux-x86_64-tree-upstream-zig | ontologyPlot | dependency | skipped | dependency | failed dependency: Rgraphviz |
| linux-x86_64-tree-upstream-zig | orthoDr | target | skipped | dependency | failed dependency: plot3D misc3d |
| linux-x86_64-tree-upstream-zig | pbdSLAP | target | skipped | dependency | failed dependency: pbdMPI |
| linux-x86_64-tree-upstream-zig | PDFEstimator | target | skipped | dependency | failed dependency: plot3D misc3d |
| linux-x86_64-tree-upstream-zig | pexm | target | skipped | dependency | failed dependency: rjags |
| linux-x86_64-tree-upstream-zig | plot3D | dependency | skipped | dependency | failed dependency: misc3d |
| linux-x86_64-tree-upstream-zig | plot3Drgl | dependency | skipped | dependency | failed dependency: plot3D misc3d |
| linux-x86_64-tree-upstream-zig | pmclust | target | skipped | dependency | failed dependency: pbdMPI |
| linux-x86_64-tree-upstream-zig | pompp | target | skipped | dependency | failed dependency: geoR |
| linux-x86_64-tree-upstream-zig | PortfolioAnalytics | target | skipped | dependency | failed dependency: ROI.plugin.symphony Rsymphony |
| linux-x86_64-tree-upstream-zig | PottsUtils | target | skipped | dependency | failed dependency: miscF R2jags rjags |
| linux-x86_64-tree-upstream-zig | ptinpoly | target | skipped | dependency | failed dependency: misc3d |
| linux-x86_64-tree-upstream-zig | R2jags | dependency | skipped | dependency | failed dependency: rjags |
| linux-x86_64-tree-upstream-zig | rcosmo | target | skipped | dependency | failed dependency: geoR |
| linux-x86_64-tree-upstream-zig | readtext | dependency | skipped | dependency | failed dependency: pdftools |
| linux-x86_64-tree-upstream-zig | reqres | target | skipped | dependency | failed dependency: sodium |
| linux-x86_64-tree-upstream-zig | ResultModelManager | dependency | skipped | dependency | failed dependency: DatabaseConnector SqlRender rJava |
| linux-x86_64-tree-upstream-zig | RoBMA | target | skipped | dependency | failed dependency: BayesTools rjags |
| linux-x86_64-tree-upstream-zig | RoBSA | target | skipped | dependency | failed dependency: BayesTools rjags |
| linux-x86_64-tree-upstream-zig | RoBTT | target | skipped | dependency | failed dependency: BayesTools rjags |
| linux-x86_64-tree-upstream-zig | RobustBayesianCopas | target | skipped | dependency | failed dependency: rjags |
| linux-x86_64-tree-upstream-zig | ROI.plugin.symphony | dependency | skipped | dependency | failed dependency: Rsymphony |
| linux-x86_64-tree-upstream-zig | rolog | target | skipped | dependency | failed dependency: rswipl |
| linux-x86_64-tree-upstream-zig | runjags | target | skipped | dependency | failed dependency: rjags |
| linux-x86_64-tree-upstream-zig | SelfControlledCaseSeries | target | skipped | dependency | failed dependency: DatabaseConnector SqlRender ResultModelManager rJava |
| linux-x86_64-tree-upstream-zig | SIBER | target | skipped | dependency | failed dependency: rjags |
| linux-x86_64-tree-upstream-zig | SimEUCartelLaw | target | skipped | dependency | failed dependency: plot3D misc3d |
| linux-x86_64-tree-upstream-zig | simmr | target | skipped | dependency | failed dependency: R2jags rjags |
| linux-x86_64-tree-upstream-zig | SimReg | target | skipped | dependency | failed dependency: ontologyPlot Rgraphviz |
| linux-x86_64-tree-upstream-zig | slasso | target | skipped | dependency | failed dependency: plot3D misc3d |
| linux-x86_64-tree-upstream-zig | splmm | target | skipped | dependency | failed dependency: plot3D misc3d |
| linux-x86_64-tree-upstream-zig | SqlRender | dependency | skipped | dependency | failed dependency: rJava |
| linux-x86_64-tree-upstream-zig | stpp | target | skipped | dependency | failed dependency: rpanel plot3D misc3d |
| linux-x86_64-tree-upstream-zig | surveyvoi | target | skipped | dependency | failed dependency: Rsymphony |
| linux-x86_64-tree-upstream-zig | tall | target | skipped | dependency | failed dependency: pdftools readtext |
| linux-x86_64-tree-upstream-zig | tesseract | target | skipped | dependency | failed dependency: pdftools |
| linux-x86_64-tree-upstream-zig | tpfp | target | skipped | dependency | failed dependency: xlsx rJava xlsxjars |
| linux-x86_64-tree-upstream-zig | TreeBUGS | target | skipped | dependency | failed dependency: runjags rjags |
| linux-x86_64-tree-upstream-zig | venneuler | dependency | skipped | dependency | failed dependency: rJava |
| linux-x86_64-tree-upstream-zig | xlsx | dependency | skipped | dependency | failed dependency: rJava xlsxjars |
| linux-x86_64-tree-upstream-zig | xlsxjars | dependency | skipped | dependency | failed dependency: rJava |
| linux-x86_64-tree-upstream-zig | XYomics | target | skipped | dependency | failed dependency: clusterProfiler enrichplot GO.db GOSemSim DOSE |
| linux-x86_64-tree-upstream-zig | GO.db | dependency | unavailable | network | not in CRAN or Bioconductor for this R |
| linux-x86_64-tree-upstream-zig | AnalyzeFMRI | target | install-failed | package | Error: package or namespace load failed for ‘tcltk’: |
| linux-x86_64-tree-upstream-zig | BayesX | dependency | unload-failed | package | Error: (converted from warning) .onUnload failed in unloadNamespace() for 'BayesX', details: |
| linux-x86_64-tree-upstream-zig | box | target | smoke-failed | package | Error: package or namespace load failed for ‘box’: |
