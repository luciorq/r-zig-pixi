# rzig's applets

Small POSIX tools in Zig, one file each, that rzig runs under their own
names, so that R's build tools need no shell, sed, awk, grep or
coreutils from the host (unix) or from busybox (Windows). MIT, std only.

Where they run in build 20 (`zigbuild/toolchain/kit.tsv`):

- Windows: the build tools' `usr/bin` has rzig as `sh.exe` and
  `bash.exe`, and r-zig's launcher under each of the other 80 names. The
  launcher starts `sh.exe --rzig-applet NAME`. Inside the shell an
  applet runs by its name in the shell's own process, without a file.
- linux and macOS: no build installs rzig under these names. R and
  package builds run the host's `/bin/sh` and POSIX tools there
  (kit.tsv's `host` rows).
- Every OS: `rzig --rzig-applet NAME [ARG]...` runs the applet NAME, and
  rzig started under an applet's name (a copy or a link) runs that
  applet. rzig's own names and `patch` come first.

## Rules

1. **An applet is one function**: `pub fn run(ctx: *applet.Ctx, args:
   []const []const u8) anyerror!u8` in `<name>.zig`. `args` has no
   program name; the result is the exit status.
2. **Only the context's streams and directory.** Read `ctx.in`, write
   `ctx.out` and `ctx.err`, open files through `ctx.cwd`. Never
   `Io.File.stdin()`, `stdout()`, `stderr()`, `Io.Dir.cwd()`,
   `std.debug.print` or `std.process.exit` in an applet: the shell runs
   applets inside its own process with redirections and its own
   directory, and the tests run them on buffers.
3. **Memory**: `ctx.arena` for everything; nothing is freed.
4. **Options** through `opts.Parser`. An unknown option, a missing
   option argument or a missing operand is exit status 2 with a message
   naming it (`ctx.usage`, `Parser.report`), whatever the reference tool
   exits with. Every other status is the reference tool's.
5. **Messages** go to `ctx.err` as `name: text` (`ctx.warn`,
   `ctx.fail`); a file error uses `applet.errText`. Message wording need
   not equal the reference's; stdout, exit status and files must.
6. **POSIX.1-2024 first**, then the GNU and busybox extensions that
   configure scripts, makefiles and R's own scripts use. Say in the
   file's header which options exist; an option the tool has and the
   applet does not is exit 2, never silently ignored.
7. **Bytes, not characters.** Input is bytes in the C locale; no file
   is assumed to be UTF-8; lines may hold NUL and have no last newline.
8. **Windows.** A path may use `\` or `/` and may start with a drive;
   never split on `/` alone where a path is taken apart (use
   `std.fs.path`). Text output uses `\n`. Code that cannot work on an
   OS (modes, links, signals) is behind `builtin.os.tag` and says what
   the applet does there.
9. **Clean room.** Write from the standard and from what the reference
   tool does when run. Do not read, port or paraphrase the source of
   busybox, GNU coreutils, sed, grep, gawk, bash, dash, or any other
   implementation.
10. **Style** as the files here: a `//!` header that says what the
    applet does and which options it has; comments say why, in plain
    sentences; `zig fmt` clean.

## Files

| file | what |
|---|---|
| `applet.zig` | `Ctx`, `Entry`, `errText`, `toolName` |
| `opts.zig` | the option parser |
| `exec.zig` | `runCommand`: an applet in process, or a program from PATH |
| `casetest.zig` | the fixture runner and the case-file format |
| `cat.zig`, `g_model.zig` | the model applet and group |
| `g_<group>.zig` | a group's `entries` and a `test` block that imports its applets' files |
| `e2e.zig` | scripts that chain applets (pipelines, here-documents, find -exec, sed -i, sort -o, cp -R): one expected output on every OS |
| `table.zig` | the groups joined; `zig test table.zig` runs every test |
| `main.zig` | the applets as a program of their own, for trying them; and `runNamed`, the dispatch rzig's `main.zig` calls (`--rzig-applet NAME`, else the name the program was started by) |
| `sh.zig`, `sh_*.zig` | the shell: `sh` is dash, `bash` is bash 5.3, one program under two names (the header of `sh.zig` is its design) |
| `winpath.zig` | the Windows spellings: MSYS2 drive paths (`/c/x` is `C:/x`), the arguments of a native program, the names of the environment (pure functions, tested on every OS; the header says the rules) |
| `exe_win.zig` | the tests of MSYS2's `.exe` rule (`prog` is `prog.exe` on Windows; the rule is `fsmode.exeFile`) and of paths past MAX_PATH: `testdata/exe_win.cases` and `testdata/longpath_win.cases` run through the shell on Windows (the `~ unix` cases pin that nothing changes elsewhere) |
| `getconf.zig`, `grep_perl.zig` | `getconf` and the Perl-regex matcher of `grep -P` |
| `testdata/<name>.in` | a tool's cases as written: commands, files, stdin |
| `testdata/<name>.cases` | the same with the reference tool's results, generated; the tests embed these |

## The 82 names

`table.zig` joins the groups' `entries`: 82 names (the tools, and their spellings `[`, `egrep`,
`fgrep`, `gawk`, `whoami`, `bash`): awk base64 basename bash cat chmod cksum cmp comm cp cut
date dd diff dirname du echo egrep env expand expr false fgrep find fold gawk getconf grep head
id install join link ln ls md5sum mkdir mktemp mv nl nproc od paste printenv printf pwd readlink
realpath rm rmdir sed seq sh sha1sum sha256sum sha384sum sha512sum sleep sort split stat sum tac
tail tee test timeout touch tr true truncate tsort uname unexpand uniq unlink wc which whoami
xargs yes `[`. A new applet is one file, one `entries` line in its group and a case file.
It also needs its name in the `launcher` row of `zigbuild/toolchain/kit.tsv` (Windows' `usr/bin`):
a test in rzig's `main.zig` fails when that row and the `applets` row do not hold every name of the
table exactly once. Another test there fails when an applet has one of rzig's own tool or
subcommand names, or the name `patch`. The main README's tool table is written from kit.tsv
(`zig run zigbuild/toolchain/kit.zig -- readme`), and `pixi run toolchain-test` checks it.

## The shell's strict switch

The shell (`sh`) reads a text with dash's grammar and runs it as dash does; where dash
reports an error it takes bash's reading (the rule: sh.zig's header, "One shell under two
names"). `RZIG_SH_STRICT=1` in the environment of a shell that is not called `bash` turns
that off: the shell is dash and nothing else (no `[[`, arrays, `${x:1}`, `$((i++))`,
`source`, `let`, `declare`, `shopt`, `pushd`, bash's variables; dash's message and status
where dash rejects the text). Only the value `1` counts; it is read once at the start from
the environment the shell was given (an assignment inside the script changes nothing for that
script, an exported one reaches the shells it starts); the name `bash` is not changed, and a
`#!/bin/bash` script still runs as bash. Use it to find out whether a script is portable:
`RZIG_SH_STRICT=1 sh -n script` is `dash -n script` (gates `corpus` and `shstrict` run it
over 3,796 real scripts). One flag, `Shell.strict`; sh.zig's header, "The strict switch",
says where it is consulted. Tests: `testdata/sh_strict*.in` and `sh_rule_strict.in`
(generated from dash), `sh_strict_hand.cases` (by hand).

## Tests

Each applet has `test "<name>'s cases" { try casetest.run(@embedFile(
"testdata/<name>.cases"), &run); }`. Write `testdata/<name>.in`
(casetest.zig's header has the format), generate the `.cases` from the
reference tool, read what came out (a surprising expectation is a
finding: understand it before the applet copies it), and make the applet
pass. Cover every option, the edges (empty input, no last newline, NUL
bytes, long lines, missing files, directories) and the errors. A case's
`?= 2` marks rule 4's status. Where the reference's output depends on
the machine (dates, user names, sizes of directories), write the
expectation by hand in the `.cases` after generating, with a comment,
or test that function in a Zig `test` block instead.

In the repository the applets' tests are part of rzig's unit tests (rzig's
`main.zig` imports `applets/main.zig` and `applets/table.zig`). `pixi run
rzig-test` runs them on this machine: it starts `zig build --build-file
zigbuild/tools/rzig/build.zig test`. The repository's `zig build rzig-test`
runs the same tests. CI runs `rzig-test` in every leg of
`.github/workflows/build-r.yaml`. For a machine of another OS, the
`test-bin` step of `zigbuild/tools/rzig/build.zig` installs the tests for
`-Dtarget` as `bin/rzig-test`: copy that program there and run it.

## Tests on other OSes

The `.cases` files hold what the reference tools printed on linux, and an
applet must print the same everywhere. A case that cannot mean the same on
an OS is marked in its `.in` and `.cases` with `~ WHERE -- reason`
(casetest.zig's header lists the WHERE words) and is counted as skipped,
never dropped. On Windows the runner makes no symbolic links (they need a
privilege): a case whose command, stdin, output or files name a link of its
fixture is skipped, the others run without the links; a fixture file with a
name Windows does not allow (`"`, `:`, a tab, a trailing dot...) skips its
case too. What each applet does on an OS on purpose (no modes on Windows:
the read-only attribute only) is in its header and pinned by a Zig `test`
guarded by `builtin.os.tag` (`fswin.zig` for the file applets). std 0.17.1
has holes on Windows: `Dir.setFilePermissions`, `Dir.setPermissions` and
`Dir.setTimestamps` panic there, `stat` does not read the read-only
attribute, `File.setTimestamps` needs a handle opened for writing, and
`Permissions.setReadOnly` does not compile; `fsmode.zig` has the
replacements (`setMode`, `setPermsAt`, `setTimes`, `modeAt`, `winAttrs`).
`mv d/. b` and `mv d/.. b` fail with "Device or resource busy" on every
OS, Linux's answer and GNU mv's. macOS's rename(2) answers EINVAL there,
which std takes for a caller's bug and panics on (`dotName` in
`mv.zig`).
Use `fsmode.joinPath` (not `std.fs.path.join`) to join a directory and a name
that are shown to the user, and treat an empty path as "no such file":
Windows' calls take "" as the current directory.

MSYS2's `.exe` rule (Windows only; `fsmode.exeFile` says it, `Ctx.operand` and `Ctx.exe` are the
calls): a program built as `-o prog` is the file `prog.exe`, and MSYS2's tools find it by the name
`prog`; so a file operand that names nothing is `prog.exe` when that is a file. Every applet that
opens, reads, tests, copies, moves, links, removes or changes an operand takes its path from
`ctx.operand(name)` (or `ctx.exe(name)` where `/dev/null` does not apply) and prints the name as given;
`cp`, `install`, `mv` and `ln` also give the new file's name `.exe` as MSYS2 does (the header of
fsmode.zig has the table). A new applet that takes a file operand does the same. Paths past MAX_PATH
need nothing from an applet (std opens by NT paths); a call of kernel32's `...W` functions takes its
path through `fsmode.winPathW`. Under the name `bash` the shell's messages are bash's (sh.zig's header,
`testdata/bash_msg.cases`); under `sh` they are dash's.

More for Windows: a file operand `/dev/null` goes through `applet.devName` (the
NUL device) wherever an applet opens an operand, so `cat /dev/null`, `diff
/dev/null f` and `tee /dev/null` work; the shell maps redirections itself.
`exec.runCommand` looks a bare program name up along the PATH *of the
environment it is given* (`;`, PATHEXT, `.\` for an empty entry), not the
process's own, as `which` does. `fsmode.canWrite` (a read-only file is not
writable), `fsmode.winExecutable` (PATHEXT or `#!`) and `fsmode.setTimesAt`
(a time on a read-only file or directory) are the shared Windows answers for
`test -w/-x`, `find -writable/-executable` and the tests' fixtures. A test that
sets a file's times must use `fsmode.setTimes/setTimesAt`, never
`File.setTimestamps` on a handle opened for reading. Windows keeps times in
100 ns: a test must not expect finer. A timer may wake early there (tick of
15 ms): code that must wait at least a time checks the clock and sleeps on.
A case that runs `sh -c` (awk's `system`, pipes) gets the shell's table
(`sh_testtab.zig`) on Windows, where there is no host sh.

`gen NAME` rewrites `testdata/NAME.cases` from `NAME.in` (`gen`, the generator, is a
development tool that is not in the repository); a case written by hand
only in the `.cases` is lost. Where a `NAME.hand` file exists (bash_msg, dd, du, ls, readlink,
realpath, stat, truncate; `mktemp.hand` exists too, but its cases are not in `mktemp.cases`)
it holds those cases: append it to the generated `.cases`
afterwards (ls.cases = generated + ls.hand; checked 2026-12-20: the generated part
is byte-equal to the old one). For any other file, copy the `.cases` away first and
`diff` after. `sh_win.cases` has no `.in` at all: never run `gen` for it.

## On Windows: what the applets do for scripts written for Rtools

The shell and the tools stand in for Rtools' MSYS2. Since build 20 they replace busybox-w32's shell
and tools in the build tools' `usr/bin`; busybox-w32 stays there for tar, gzip, gunzip, zcat,
uncompress, xz, unzip and patch (`zigbuild/toolchain/kit.tsv`).
CRAN packages that install with Rtools must install here: where a rule below differs from
MSYS2, it is in "Where we differ from MSYS2". Linux and macOS are not touched by any of it:
`/c/x` is an ordinary path there, `prog` never means `prog.exe`, `uname -s` is the system's
(Zig tests in `sh_exec.zig`, `exe_win.zig`, `winpath.zig` and `uname.zig` pin that).
Where each rule lives: `winpath.zig` (pure functions, tested on every OS), `fsmode.zig` (the
`.exe` rule and `\\?\` paths), `sh.zig`'s header ("Windows"), `testdata/sh_win.cases`,
`exe_win.cases`, `longpath_win.cases` (their `~ windows` cases run only on a Windows machine, in rzig's unit tests).

- **Drive paths.** `/c/dir` is `C:/dir` (any letter, upper-cased). The shell takes them for a
  command (`/c/Windows/System32/whoami.exe`), `cd`/`pushd` (`PWD` is then `C:/Windows`, the
  shell's own spelling; there is no `/c/Windows` in output), a redirection's target, `.`/`source`
  and the file operands of `test` and `[` (`[ /c/x = /c/x ]` stays a string comparison). The
  applets that take file names only (cat cp mv rm ls mkdir touch stat du cmp diff tee wc head tail
  chmod ln install the checksums sort split mktemp which find's starting points ... the list is
  `winpath.file_applets`) get a whole argument `/c/x` as `C:/x`; echo, printf, grep, sed, awk,
  expr, basename, cut, tr, env, xargs never do (`echo /c/x` prints `/c/x`, as MSYS2's echo).
  The same holds for a file applet started by its own name without a shell (make runs
  `cp /c/a b`): main.zig applies the same function.
- **Arguments of a native program** (not an applet, not this program) are converted as MSYS2
  does, narrowed as the project's patch 0001 says (`winpath.nativeArg`'s header is the spec):
  `/c/x`, `-I/c/x`, `VAR=/c/x`, `--prefix=/c/x`, `@/c/x`, `-Wl,-rpath,/c/x`. Never with a quote
  or glob character; never a bare `/c` (it is cmd's switch); never a drive's colon
  (`-IC:/a/x` and `-DCMAKE_C_FLAGS=-IC:/a -IC:/b` stay); `//c` becomes `/c` (`cmd //c echo`).
  `MSYS_NO_PATHCONV` (any value) turns all of it off, `MSYS2_ARG_CONV_EXCL` lists `;`-separated
  prefixes or `*`. The program's own name is passed with backslashes. A program started by
  the shell gets the shell's own standard handles (pipes and consoles work: R's `system()`).
- **The `.exe` rule.** A path that names nothing, while the path with `.exe` added names a file,
  is that file, for `test -f/-e/-x prog`, `cat`, `cp`, `mv`, `ln`, `rm`, `ls`, `stat`, `chmod`,
  `touch`, `date -r`, `dd`, `sed`, `sort -o`, redirections, `.` and so on (the call is
  `Ctx.operand`/`Ctx.exe`; every new applet with a file operand must use it). Names are printed as
  given (`ls prog`). `cp`/`install` of a program found only as `.exe` make the copy `.exe`
  (`cp prog d/` is `d/prog.exe`, `cp prog c` is `c.exe`); `mv`/`ln` do it for real programs
  only. A directory `prog` hides `prog.exe`; a plain `prog` wins over `prog.exe`. This is how
  `cc -o unrtf` then `cp -f unrtf ../inst/bin/` works. `mkdir`, `rmdir` and `ln -s` do not use
  it; `which` and `command -v` print the name with its extension (`bin/prog.exe`).
- **`uname`**: `-s` is `MINGW64_NT-<major>.<minor>-<build>` (configure scripts and config.guess
  need it), `-r` is `<major>.<minor>`, `-v` the build, `-m` `x86_64` or `aarch64`, `-o` `Msys`.
- **Environment names.** PATH, PATHEXT, SYSTEMROOT, WINDIR, COMSPEC, PROGRAMFILES,
  COMMONPROGRAMFILES, SYSTEMDRIVE, TEMP and TMP are upper-cased from any spelling; every other name
  (`ProgramData`, `UserProfile`) keeps its spelling; values are never touched (a `C:\...` value
  keeps its backslashes). The search path is split at `;`.
- **Short names.** A program started as `SHA512~1.EXE` (R does) is the applet named by its own long
  file name; any case of the name and of `.exe` works (`CP.EXE`).
- **Long paths.** std opens by NT paths; kernel32 calls take the `\\?\` form past 240
  characters (`fsmode.winPathW`), so `rm -Rf`, `chmod`, `touch`, `ln` work on a 300-character
  tree. `cd` there works in the shell; Windows starts no native program in a directory of 260
  characters or more, and the shell says so (status 126).
- **Names Windows refuses.** A path with `*`, `?`, `<`, `>`, `"`, `|` or a control
  character (past a `\\?\`, `\\.\` or `\??\` prefix) names no file. The access checks of `test`,
  `find`, `which`, `env` and the shell's command search answer false, and an applet that opens
  such a name says "No such file or directory" (`fsmode.winBadName`; std's access panics on it).
- **Checksums**: the long options `--check --status --warn --binary --text --quiet --strict
  --ignore-missing --tag --zero` on all five names; a CR before the LF in a list ends the line.
- **Messages.** Under the name `bash` the messages are bash 5.3's (`NAME: line N: ...`), under
  `sh` dash's.
- **Paths a tool prints have `/`.** What a tool prints goes into a Makefile or a variable and
  reaches a shell again, where a `\` quotes the next character (`-ID:\a\b` is `-ID:ab`,
  `bin\cmake.EXE` is `bincmake.EXE`). So, as the project's busybox for Windows does: `pwd`
  prints `C:/dir` however it is started (make's `$(shell pwd)` starts it without a shell;
  MSYS2's `pwd -W` is accepted and prints the same);
  `which`, `command -v`, `type` and a script's `$0` print `C:/dir/prog.exe`, the directory of
  PATH with `/` and an added extension in lower case; a name is joined to a directory by `/`
  whatever the directory is written with (`cp -v g 'd\e'` says `'d\e/g'`; `find`, `mktemp`,
  `rm -v`, `chmod -v` likewise). Names are otherwise printed as given.
- **`sh`'s echo is bash's**: `-n -e -E`, no escapes without `-e`, as the `sh` of MSYS2 (bash)
  and of busybox for Windows. dash's echo reads `\n`, `\t`, `\c` of a Windows path as escapes
  (`echo C:\new\code` would end at `\c`). The strict switch keeps dash's echo.
- **Globs and backslashes.** In a word that is globbed, a backslash that is text (quoted, or from
  a variable) separates directories and stays as written (`'d\e'/*` gives `d\e/f`,
  `"$TEMP"/*.o` works with `TEMP=C:\Users\x`), and a quoted character is itself (`"r-zig"/*`).
- **The CR of a CR LF that a program wrote.** A native program writes CR LF (cmd's `echo`, a
  `.bat`, a C program on a text-mode stdout). As in MSYS2's bash and tools: a command
  substitution drops the CR before each trailing newline it drops (`x=$(prog.exe)` is `hi`; a CR
  inside the text stays), and `sed`, `grep` and `awk` read a line that ends in CR LF without the
  CR (`grep 'a$'`, awk's `length($0)`, `sed -i` writes LF). Every other tool keeps every byte
  (`cat`, `head`, `tail`, `cut`, `sort`, `tr`, `wc`, `xargs`, the shell's `read`, the checksums),
  as MSYS2's do; busybox for Windows also drops the CR for `read`, `cut`, `sort`, `xargs`
  (`winpath.textLine`, `substEnd`, `crlfInPlace`). awk does it for a file and for its standard
  input, wherever a read ends (`awk_io.zig`'s `add` keeps a CR that ends a read back until the
  next one); the output of a command that awk reads with `cmd | getline` is taken as it is, as
  in MSYS2's gawk (busybox drops the CR there too).
- **PATH written with colons.** When PATH is assigned, every colon that separates entries
  becomes a `;` (`PATH="$HOME/.cargo/bin:$PATH"`, `PATH="$PATH:."`), so the shell's search and
  the programs it starts read one list; a drive's colon stays (the second character of an entry
  after a letter). As busybox for Windows; MSYS2 has colons throughout. A directory named by one
  letter cannot lead an entry (`a:b` is the drive `a:`), and no other variable is touched
  (`winpath.pathList`).
- **`/bin/NAME` and `/usr/bin/NAME` as a command** (`/sbin`, `/usr/sbin` too) are the applet
  NAME when the drive has no such file: a recipe's `/usr/bin/find . | xargs sed`, `/bin/sh -c`,
  `env /usr/bin/find`, `-exec /bin/cat`. As busybox for Windows; MSYS2 has the files. Only a
  command is read so (`applet.binName`): `test -x /usr/bin/find` and `cat /bin/sh` find no file,
  and a name that is no applet (`/usr/bin/cmd`) is not looked up along PATH.
- **`dir/prog` is `dir/prog.exe`** (the extensions of PATHEXT) for the shell and for the
  commands of `env`, `xargs`, `find -exec` and `timeout`.

### Where we differ from MSYS2, and why

- A bare `/c` stays for native programs, `-I/c` too (patch 0001: `cmd /c`); for the file
  applets a bare `/c` is the drive (`ls /c`, as MSYS2), like the shell's own `cd /c`, `test -d /c`.
- No mount table: `/usr/bin`, `/tmp/x`, `/cygdrive/c/x` stay as written; `pwd`, `readlink -e`
  and `PWD` say `C:/dir`, never `/c/dir`.
- No colon-list conversion in an argument: `/c/a:/d/b` is `C:/a:/d/b` (MSYS2: `C:\a;D:\b`); a PATH entry
  written `/c/x/bin` is not read as a drive path.
- Arguments with a quote or glob character are not converted; backslashes inside a converted
  argument stay; only the first path of an argument with spaces is converted.
- Only the listed applets convert drive paths, and only whole arguments; MSYS2's own tools read
  `/c/x` anywhere (`grep`/`sed`/`awk` operands, `dd if=/c/x`, `-t /c/x`).
- `uname -r` and `-v` are `10.0` and the build number (patch 0005), where MSYS2 prints its own
  version and a date; `-s` says MINGW64 (the shell Rtools starts; Git's bash says MSYS).
- `ls -F prog` prints `prog`, MSYS2 `prog*`; `md5sum prog` prints two spaces, MSYS2 ` *` (its
  binary mode); `sum f` prints the name, MSYS2's older `sum` omits it for one file; `printenv`
  finds an environment name in any case.
- `sed -i prog` of a program writes a new file `prog` and keeps `prog.exe`; `ln -s prog l` does
  not use the rule.
- **A script with CR LF line ends** runs: on Windows a CR before a line feed, and one at the end,
  is not part of a script (the file, the text of `-c`, a sourced file, standard input;
  `sh_state.scriptText`). GNU make for Windows hands its recipes over that way, and the project's
  busybox shell read them so. MSYS2's bash does not (it takes the CR for a character, as on
  unix, where the applets do too).
- **The program under an applet's name** (a copy called `sh.exe`) starts itself again for a
  script that is a command as `PROGRAM --rzig-applet sh SCRIPT` (`main.zig`; `Ctx.self` holds the
  two words), so that `sh.exe sh SCRIPT` is never read as the script `sh`. rzig's dispatch
  runs the same function (`runNamed`), so there `Ctx.self` is rzig's own path and the flag.
- A checksum list with CR LF is accepted (MSYS2 fails with `a\r: FAILED open or read`).
- `cp -l` and `cp -s` of a program succeed (MSYS2 refuses); `cp --parents` is not provided.
- Of the device names only `/dev/null` is there (and `/dev/stdin`, `/dev/stdout`, `/dev/stderr` as a
  redirection's target). `/dev/stdin` as an operand, `/dev/zero`, `/dev/urandom`, `/dev/fd/N`, `/dev/tty` and
  `cp f /dev/null` work in MSYS2 and in busybox for Windows and not here. No shell script and no
  make file of CRAN's 5,751 compiled packages names one of them (scanned: the 424 Windows-only
  scripts and every `src/Makevars*`, `src/Makefile*`, `src/*.mk`).
- `id -u` is 1000 (busybox for Windows says 0, MSYS2 a number of its own); `wait` after `kill`
  of a background command gives 0 where both give 143; HOSTNAME is not set under the name `sh`;
  `test -x /usr/bin/NAME` is false as in busybox (MSYS2 has the file).

### Names the applets do not provide

`tar`, `gzip`, `gunzip`, `zcat`, `uncompress`, `xz`, `unzip`, `patch`, `cygpath` and `make` are not
applets, on purpose (a test in rzig's `main.zig` holds it; the applets are 82 names). In Windows'
`usr/bin` (`zigbuild/toolchain/kit.tsv`) the first eight names are r-zig's launcher, which starts
busybox-w32 as `busybox.exe NAME`. `make` is GNU make. `cygpath` is r-zig's own small program beside
the shell (`zigbuild/busybox/cygpath.zig`). On linux and macOS `patch` is rzig under that name
(`zigbuild/tools/rzig/patch_applet.zig`), on `R CMD`'s PATH only.

## The checks before a release

The table is the record of the applets' own gates, measured 2026-12-20, after the independent final check
of the Windows round and before the applets were joined to rzig. `at` in its commands is a development
helper that is not in the repository: `at DIR VERB` copied the directory DIR to a build host and ran VERB
there. The script sets of `corpus`, `corpus2`, `shcorpus`, `confhelp` and `shstrict` are not in the
repository either. In the repository `pixi run rzig-test` runs the tests of the first row on this machine,
and CI runs it on linux, macOS and Windows ("Tests" above). Tests were added after the measurement
(`winBadName` in `fsmode.zig` and `dotName` in `mv.zig`, 2026-12-24), so the counts of the first three rows are not today's.
All of these must hold:

| check | command | result |
|---|---|---|
| every test on linux | `at DIR test table.zig` | 607 passed, 29 skipped, 0 failed |
| every test on macOS (arm64, a real machine) | `at DIR xrun macos table.zig` | 605 passed, 31 skipped, 0 failed |
| every test on Windows 11 (x86_64, a real machine) | `at DIR xrun windows table.zig` | 575 passed, 61 skipped, 0 failed |
| format | `at DIR fmt` | exit 0 (the formatted files come back) |
| five targets compile | `at DIR cross` | windows x86_64 and aarch64, macOS both, linux aarch64: ok |
| `sh -n` under the default rule over 1,768 real scripts | `at DIR corpus2` | 0 differ |
| the same over 2,348 CRAN scripts, under their `#!` names | `at DIR shcorpus` | 0 differ |
| 233 autoconf `configure --help/--version` under dash and under `sh` | `at DIR confhelp` | 466 runs, 0 differ |
| the strict switch: `RZIG_SH_STRICT=1 sh -n` against `dash -n` | `at DIR build`, then `corpus` (1,768) and `shstrict` (2,028) | 0 differ |
| size | `at DIR size` | ReleaseSmall stripped 1,553,784 bytes |

In a `.cases` file `\n` is not an escape (only `\\ \t \r \0 \c \xHH` are, and `x\*N;`: the byte x N times, which the generator writes for a run of 100 or more and a one-time script, not in the repository, wrote into the files that were there): write `tr '\\n' ' '` for a newline in a script line; a bad escape is `BadCaseFile`, which fails the whole file's test. `at`'s `xrun` returns the last 150 lines only: for a failure that scrolled out, run a small root file
(`sh.zig`, `grep.zig`, `getconf.zig`...) and read the `casetest: FAILED line N: title` lines.
