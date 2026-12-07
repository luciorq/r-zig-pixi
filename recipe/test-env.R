## The recipe tests' one reset of the caller's settings (b15-recipe SF2).
## Sourced first by test-preflight.R, test-compilers.R, test-build-tools.R,
## test-extras.R, test-toolchain.R and test-native-tools.R, each run as
## `Rscript <file>`: rattler-build's test env passes the caller's
## environment on win-64 (only PATH on unix, SC §3), and pixi run, conda
## run, conda-consume.sh, wheel-test.sh and wheel-test-windows.py always
## do. A test that needs one of these sets it itself, after this file.
##   R_ZIG_EXTRA_ENV      one more environment (pixi.toml sets it)
##   R_ZIG_TOOLCHAIN_ENV  another environment's zig and flang
##   R_ZIG_SYSTEM_LIBS    linux: the host's /usr libraries too
##   R_ZIG_ENV_LIBS       unix: no zig-libs, linux C++ with libstdc++ (b16 T9)
##   R_ZIG_ENV_RPATH      0 or origin: no rpath into the env, which
##                        test-toolchain.R asserts (repo/build-repo.R)
##   R_ZIG_NO_PREFLIGHT   skips the install preflight (patch 0009)
##   R_ZIG_TOOLCHAIN_HINT a line after rzig's not-found texts
##   R_ZIG_PKG_BUILDER    make sends tier 1 to make (patch 0013)
##   R_ZIG_JOBS           rzig build's jobs (patch 0013)
##   R_ZIG_C_STD          a C standard for every compile (patch 0009 sets
##                        it per package)
##   R_ZIG_CONFIGURE      rzig's check as for a configure script (patch
##                        0009 sets it per package)
##   ZIG_BIN              a zig
##   ZIG_LIB_DIR          zig's lib directory
##   ZIG_LOCAL_CACHE_DIR  defeats rzig build's per-install cache (N3)
##   RZIG_TRACE           changes the logs the tests read
##   RZIG_PRINT_ARGV      every compile a dry run
##   RZIG_KEEP_ROOT       rzig build keeps its build root
##   RZIG_OS, RZIG_XCRUN  the OS and xcrun a dry run assumes
##   MAKEFLAGS            an assignment makes rzig build decline (0013)
##   CMAKE_GENERATOR      Windows: R CMD's default (etc/Rcmd_environ)
##   CONFIG_SHELL         a configure script's shell
##   R_CUSTOM_TOOLS_PATH  Windows: R CMD's build tools directory
##   R_ZIPCMD             names another zip
## R's own variables (R_HOME, R_LIBS*, R_ZIG_LIBS, which Rcmd_environ sets)
## stay; each test sets its zig caches and R_MAKEVARS_USER itself.
Sys.unsetenv(c("R_ZIG_EXTRA_ENV", "R_ZIG_TOOLCHAIN_ENV", "R_ZIG_SYSTEM_LIBS", "R_ZIG_ENV_LIBS", "R_ZIG_ENV_RPATH",
               "R_ZIG_NO_PREFLIGHT", "R_ZIG_TOOLCHAIN_HINT", "R_ZIG_PKG_BUILDER", "R_ZIG_JOBS",
               "R_ZIG_C_STD", "R_ZIG_CONFIGURE", "ZIG_BIN", "ZIG_LIB_DIR",
               "ZIG_LOCAL_CACHE_DIR", "RZIG_TRACE", "RZIG_PRINT_ARGV", "RZIG_KEEP_ROOT", "RZIG_OS",
               "RZIG_XCRUN", "MAKEFLAGS", "CMAKE_GENERATOR", "CONFIG_SHELL", "R_CUSTOM_TOOLS_PATH",
               "R_ZIPCMD"))
