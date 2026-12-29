//! sh (and bash, the same program under a second name): a POSIX.1-2024
//! shell, XCU chapter 2, with dash's behaviour as the reference, meant for
//! the configure and cleanup scripts of R packages and makefile recipes.
//! It runs everything in its own process: no fork. A subshell, a command
//! substitution and each stage of a pipeline run on a copy of the shell's
//! state; the working directory is part of that state; file descriptors
//! are a table of streams.
//!
//! The files: sh_lex.zig and sh_parse.zig (tokens, grammar, the syntax
//! tree: read sh_parse.zig's header for the tree), sh_state.zig (options,
//! and the state), sh_expand.zig, sh_arith.zig, sh_exec.zig,
//! sh_builtin.zig. This file is the applet: its command line, and what
//! runs.
//!
//!     sh [-abCefhIimnpsuvVxE] [-o NAME] [+o NAME] [-c COMMAND_STRING [NAME [ARG]...] | -s [ARG]... | SCRIPT [ARG]...]
//!
//! A letter is the option of the `set` built-in of that letter (`+` turns
//! it off); `-o NAME` and `+o NAME` name one (`-o` alone lists them as
//! `set -o` does, `+o` as commands). With `-c` the first operand is the
//! text to run, the next (if any) is `$0` and the rest are the positional
//! parameters. With `-s`, or with no operand and no `-c`, the commands are
//! read from standard input (`ctx.in`) and the operands are the
//! positional parameters. Otherwise the first operand is a script, read
//! through `ctx.cwd`, `$0` is its name and the rest are the parameters.
//! `-` alone or `--` ends the options. `$0` is "sh" (the name the applet
//! was called by) when nothing says otherwise.
//!
//! `-n` reads the whole input and reports syntax errors without running
//! anything: the message is `NAME: LINE: Syntax error: ...` on standard
//! error and the status 2. The text is read one complete command at a
//! time, so for a script from standard input the error is found after the
//! commands before it have been read.
//!
//! The words of the messages follow the name. As `sh` they are dash's: `NAME: LINE:
//! message`, `nosuch: not found`, `cannot open nofile: No such file`, `cd: can't cd to
//! dir` (status 2), `Syntax error: ")" unexpected`. As `bash` they are bash's
//! (testdata/bash_msg.cases, generated from bash 5.3): `NAME: line N: message`;
//! `nosuch: command not found` (127), `./x: No such file or directory` (127, a name
//! with a slash that is no file), `./x: Permission denied` and `./d: Is a directory`
//! (126); a redirection `nofile: No such file or directory`; `cd: dir: No such file or
//! directory` (status 1); `x: unbound variable`; and a syntax error as bash has it,
//! `NAME: line N: syntax error near unexpected token `)'` and a second line with the
//! text of the line, `NAME: line N: `echo )'` (`NAME: -c: line N:` for the text of
//! `-c`), `syntax error: unexpected end of file` (with ` from `if' command on line N`
//! inside a compound command), `unexpected EOF while looking for matching `"'`;
//! the status is the same in both. Not done in bash's words: the messages of
//! arithmetic (`expecting primary`), `[[ ]]`, `set -u` inside `$(( ))` (no error),
//! the usage lines of the built-ins, and a syntax error in the text of `eval`.
//!
//! Exit status: the last command's; 2 for a syntax error or a bad option;
//! 127 when the script file cannot be read. Options this shell has not
//! got are status 2, never ignored: `-i` (no interactive mode) and `-l`.
//! `-v` echoes the commands of a script or of standard input as they are
//! read (not those of `-c`, as dash).
//!
//! Limits that follow from the design (no fork, no threads):
//!
//! - A pipeline's stages run one after the other, each stage's output
//!   collected in memory for the next: a producer that does not end
//!   (`yes | head`) does not end here, and a stage that reads what a later
//!   stage has not yet written sees only what the earlier stages wrote.
//! - `cmd &` starts an external program and does not wait for it (`wait`
//!   does; its stdin is /dev/null); anything else followed by `&` (an
//!   applet, a built-in, a function, a compound command) runs to its end
//!   first, on a copy of the state, and `wait` then reports its status.
//!   A program whose input or output is an in-memory buffer (a pipe, a
//!   here-document, a command substitution) is run to its end too.
//! - Only the EXIT trap (`trap CMD EXIT` or 0) is delivered by itself.
//!   Traps on signals are stored and listed by `trap`; nothing delivers
//!   signals to this shell, with one exception: `kill -SIG $$` (the shell's
//!   own pid) runs the trap of that signal at once, does nothing when the
//!   signal is ignored (by `trap '' SIG`, or by default: CHLD, CONT, URG,
//!   WINCH), and otherwise ends this shell with status 128+signal as the
//!   signal would, without its EXIT trap.
//! - `$$` is the process's id; a nested `sh` (an applet run in this
//!   process) has the same one. The file creation mask is the process's:
//!   a subshell that changes it puts it back when it ends.
//! - A program started by the shell gets descriptors 0, 1 and 2 only
//!   (3 to 9 are the shell's own); a program that reads standard input
//!   after the shell has read part of the same file through a buffer sees
//!   what is left after the buffer.
//! - An applet that runs other commands (env, timeout, xargs, find, nice,
//!   nohup) gets a table in which each word that could name a program is
//!   started by this shell, on the shell's streams, so that
//!   `env X=1 prog | cat` and `env X=1 prog > f` work. A nested `sh` (an
//!   applet run by a pipeline stage) starts its programs on the streams it
//!   was given: a file's own, or a temporary file read back into a buffer.
//! - `/dev/stdin`, `/dev/stdout` and `/dev/stderr` as a redirection
//!   target are the shell's own descriptors 0, 1 and 2; an applet that
//!   opens `/dev/stdin` by itself (`cat /dev/stdin`) opens the process's.
//! - A function may call itself 1000 deep (dash's limit: a message and
//!   status 2); the stack the commands use is also limited (640 KB on
//!   Windows, 6 MB elsewhere) and ends the shell with a message.
//! - Memory: everything lives in the arena of the context and is freed at
//!   the end of the run, so a script that runs millions of commands grows.
//! - Recursion (functions, nested constructs, `$( )`) is on the C stack:
//!   the parser limits nesting to 400; a shell function that calls itself
//!   thousands of deep can exhaust a small stack (1 MB on Windows).
//! - Not there: the interactive mode, job control (`fg`, `bg` say so, `%1` names the Nth background
//!   job of `wait` and `disown`), alias expansion (aliases are stored, listed, and never expanded).
//!   `#!` interpreters other than sh, bash, dash and ash (and `env` of those)
//!   are started by the system on unix; on Windows they are looked up as
//!   commands (an applet such as `env` runs on the process's own standard
//!   streams then: untested).
//! - Windows (what the shell does there on purpose; sh_win.cases and the
//!   Windows tests of sh_exec.zig pin it):
//!   * Programs are found along the shell's PATH split at `;` (an empty entry
//!     is the working directory, `"` around an entry are dropped). A script
//!     that writes `PATH=$d:$PATH` is served too: at the assignment every colon
//!     that separates becomes a `;`, a drive's colon stays (winpath.pathList). A name `foo` finds an applet, a function or a built-in first, then
//!     `foo.exe`, `foo.cmd`, `foo.bat` ... along PATH (the extensions of the
//!     PATHEXT variable, `.COM;.EXE;.BAT;.CMD` when unset; `foo.cmd` as given
//!     is found too), then a file `foo` that starts with `#!`.
//!   * A file the shell is asked to run is started by what it is: a name with
//!     an extension of PATHEXT is the system's to start (a `.cmd` or `.bat` by
//!     cmd.exe, as std.process.spawn does it); else a file that starts with
//!     `#!` is run through its interpreter: sh, bash, dash and ash are this
//!     program again (a process of its own through `ctx.self`, inside this
//!     process when that is null), any other name is looked up as a command
//!     (`#!/usr/bin/env python` is the env applet running `python`); else a
//!     text without NUL is a shell script (as when execve gives ENOEXEC). There
//!     is no execute permission: `chmod +x` changes nothing, `test -x` is the
//!     answer of fsmode.winExecutable (a PATHEXT extension or `#!`).
//!   * MSYS2's `.exe` rule (fsmode.exeFile; testdata/exe_win.cases): a name that names
//!     nothing is `NAME.exe` when that is a file, for a redirection (`> prog`, `< prog`),
//!     `. prog`, the file operands of `test` and `[` (`[ -f prog ]`) and every applet
//!     that takes a file; `cp prog d/` makes `d/prog.exe`. A command `prog` is found as
//!     `prog.exe` along PATH by PATHEXT as before. On linux and macOS `prog` is never
//!     `prog.exe`.
//!   * What the shell prints of a path has `/`: PWD, and a command found along
//!     PATH (`command -v`, `type`, a script's `$0`: `C:/dir/prog.exe`, the added
//!     extension in lower case), as busybox for Windows prints them; such text
//!     reaches a shell again, where a `\` quotes. In a word that is globbed a
//!     backslash that is text separates directories and stays as written
//!     (`'d\e'/*` is `d\e/f`).
//!   * A command written `/bin/NAME` or `/usr/bin/NAME` (`/sbin`, `/usr/sbin`) is
//!     the applet NAME when there is no such file (applet.binName), as in busybox
//!     for Windows: `/usr/bin/find . | xargs sed`, `/bin/sh -c`.
//!   * A command substitution drops the CR before each trailing newline it drops
//!     (winpath.substEnd): `x=$(prog.exe)` is `hi` when the program wrote `hi` CR LF,
//!     as in MSYS2's bash and in busybox for Windows.
//!   * `echo` is bash's under the name sh too (-n -e -E, no escapes without -e),
//!     as the sh of MSYS2 and of busybox for Windows: dash's echo would read the
//!     `\n`, `\t`, `\c` of a Windows path as escapes. The strict switch keeps dash's.
//!   * Paths past MAX_PATH work in the shell and the applets (fsmode.winPathW,
//!     testdata/longpath_win.cases), `cd` into such a directory too (the shell holds the
//!     directory by handle); a program cannot be started there (Windows' limit is 259
//!     characters for the directory of a new process) and the shell says so (126).
//!   * `/dev/null` is the NUL device in a redirection, as an operand of a
//!     built-in or an applet, and for a program, which gets the name `NUL` for
//!     an argument that is exactly `/dev/null`. `/dev/stdin`, `/dev/stdout`
//!     and `/dev/stderr` are the shell's descriptors 0, 1 and 2.
//!   * Names of variables are case sensitive in the shell and not in the
//!     environment of a program. Windows' own names are mixed case (`Path`,
//!     `ComSpec`, `SystemRoot`, `windir`, `ProgramFiles`) and a script writes
//!     `$SYSTEMROOT`, `$COMSPEC`, `$WINDIR`: at the start the names MSYS2's bash
//!     upper-cases (probed by starting it from cmd with each name in several
//!     spellings) are imported in upper case, in any spelling they come in:
//!     PATH, PATHEXT, SYSTEMROOT, WINDIR, COMSPEC, PROGRAMFILES,
//!     COMMONPROGRAMFILES, SYSTEMDRIVE, TEMP and TMP (`winpath.envName`). Every
//!     other name stays as it is (`ProgramData`, `ProgramW6432`, `UserProfile`,
//!     `PSModulePath` are not changed, as under MSYS2), and a name a script
//!     itself sets in lower case (`temp=x`) is another variable than `TEMP`.
//!     Values are imported as they are: no backslash is turned into a slash
//!     (`$SYSTEMROOT` is `C:\Windows`, as under CI's MSYS2 bash). When exporting,
//!     two names that differ only in case are one variable of the environment:
//!     the one in upper case (`PATH`) wins, else the later in byte order.
//!   * Paths are taken apart at `\` and `/`. MSYS2's drive paths are read where the
//!     shell itself uses a path, as winpath.zig says (only drive letters, no
//!     mount table: `/usr/bin` is not a path of the system): `/c/dir` is `C:/dir`
//!     (and `/c` and `/c/` are `C:/`) for a command named by it
//!     (`/c/Windows/System32/whoami.exe`), `cd`, `pushd`, `.`/`source`, the target of
//!     a redirection, and the file operand of `test`/`[` (`[ -f /c/x ]`; the text
//!     operands are not touched). The applets that take file names only
//!     (cat cp mv rm ls mkdir touch stat du wc head tail chmod ln the checksums
//!     ... and `find`'s starting points) get a whole argument that is a drive path
//!     (`cp /c/a x`) as `C:/a`; no other applet is given anything changed (`echo
//!     /c/x` prints `/c/x`, `grep /c/x f` searches for it, `sed`'s script is
//!     its own), and `-I/c/x` or `a=/c/x` is not turned for any applet. A program
//!     that is not this one (a native program, `cmd.exe`, a compiler) gets its
//!     arguments converted as MSYS2's runtime does, narrowed as the project's
//!     busybox patch 0001 was: the whole argument, after one option letter
//!     (`-I/c/x`), after `=` and, in an option, after `,` or `:`; never in an
//!     argument with a quote or a glob character, never a bare `/c`, never a
//!     drive's own colon (`-IC:/a/x` and `-DF=-IC:/a -IC:/b` stay), and nothing at
//!     all when `MSYS_NO_PATHCONV` is in the program's environment or
//!     `MSYS2_ARG_CONV_EXCL` lists the argument (`*` for all); `//c` is `/c` there
//!     (`cmd //c echo x`, as libtool writes it). A program's own name is written
//!     with `\` (cmd.exe needs that). A list `/c/a:/d/b` is not turned into
//!     `C:\a;D:\b`, unlike MSYS2. The working directory (`$PWD`, `pwd`) is
//!     written with `/` (`C:/Users/x`) so that `${PWD##*/}` works; the system takes
//!     that spelling as well; `cd /c/Windows` makes it `C:/Windows`. `cd /` is the
//!     root of the current drive. `$TMPDIR`, else `$TEMP`, else `$TMP` is where
//!     buffers meet a program as temporary files and where `<( )` makes its file,
//!     written with `/` in the word a script sees (`C:/Users/x/Temp/rzsh_1_2_ab.tmp`).
//!   * A program is given the shell's standard descriptors as they are: the
//!     handle of the shell's own standard input, output or error is inherited
//!     (R starts the shell with pipes, which std's `.file` mode cannot open
//!     again), and `2>&1` makes the program's standard error the shell's standard
//!     output handle (`winStd` in sh_exec.zig).
//!   * `uname -s` is `MINGW64_NT-10.0-26100` (uname.zig), as the MINGW64 shell of
//!     MSYS2 says it, so that config.guess and hand-written configure scripts
//!     know the system.
//!   * A program's arguments are quoted by std.process.spawn (the rules of
//!     CommandLineToArgvW); its output is kept byte for byte: a `\r` before a
//!     `\n` is not removed (as in any shell on unix), and here-documents,
//!     command substitutions and the shell's own output use `\n` alone.
//!   * No signals and no fork: `kill -SIG $$` and the EXIT trap are as on
//!     unix (they never needed the OS); `kill` of another process id has no
//!     process to find unless it is a job of this shell (a program started
//!     with `&`, which is ended); `$!` and `$$` are process ids. `umask` is a
//!     number nothing uses; files have no modes beyond the read-only
//!     attribute (which chmod, ls -l and test -w show).
//!   * The umask is a number of our own at 022 (chmod's symbolic modes and `umask`
//!     use it; no file gets a mode from it beyond the read-only attribute).
//!   * The bash variables (under "bash" only), by OS. Linux: the system's own
//!     (OSTYPE `linux-gnu`, HOSTTYPE the CPU, MACHTYPE `CPU-pc-linux-gnu`, UID and
//!     EUID from the system, HOSTNAME from gethostname, PPID the parent's id).
//!     macOS: OSTYPE `darwin` and the kernel's major release (`darwin24`), HOSTTYPE
//!     `arm64` (`x86_64` on an Intel Mac), MACHTYPE `arm64-apple-darwin24.5.0` (the
//!     whole release), UID, EUID, HOSTNAME and PPID from the system. Windows: OSTYPE
//!     `msys`, HOSTTYPE the CPU (`x86_64`, `aarch64`), MACHTYPE `x86_64-pc-msys`, UID
//!     and EUID 1000 (as `id` says: Windows has no numeric ids), HOSTNAME the
//!     COMPUTERNAME variable (`localhost` when it is not set), PPID the id of the
//!     process that started this one (NtQueryInformationProcess; it may be gone),
//!     BASHPID `$$`, and RANDOM, SECONDS and EPOCHSECONDS as elsewhere. GROUPS is not
//!     set on any OS. `kill -0 $$` succeeds (the shell exists); `sh.zig`'s test of
//!     these names pins each OS's values.
//!
//! # One shell under two names
//!
//! Called "bash" the shell behaves as bash 5.3 does; called "sh" (or by any
//! other name) it behaves as dash does wherever dash runs the text without an
//! error, and as bash does where dash would report one: a syntax error, "Bad
//! substitution", a bash built-in that dash does not find (`source`, `let`,
//! `shopt`, `[[`), an operator that dash's arithmetic or `test` does not know.
//! What dash accepts and bash reads differently stays dash's under "sh": the
//! `echo` built-in (escapes always, only `-n`), `$'...'` (a `$` and a quoted
//! string), `&>file` (`&` and `>file`), `{a,b}` and `{1..3}` (not expanded),
//! `{fd}>file` (a word and a redirection), `$((x--1))` (`x - -1`), `$((i++ + 1))`,
//! the bash variables (RANDOM, BASHPID, SECONDS, HOSTNAME, OSTYPE, UID, ...; none
//! is set by the shell under "sh", BASH_VERSION, BASH_VERSINFO and BASH only
//! under "bash"), `. FILE ARGS` (dash ignores ARGS), and the status of a bad
//! expansion (dash ends the shell with 2; bash ends the command line with 1).
//!
//! The one flag is `Shell.bash` (the parser has its own copy: `Parser.bash`),
//! set from the name the applet was called by (`state.isBashName`), by a
//! script's `#!` line (`#!/bin/bash`, `#!/usr/bin/env bash`: the script runs as
//! bash; `#!/bin/sh` as sh; a script with no `#!` line has the shell's own), and
//! by `bash` as a command (an applet of the table: its name is bash). A
//! clone has its parent's. Under "bash" BASH_VERSION is `5.3.0(1)-release`,
//! BASH_VERSINFO is the array (5 3 0 1 release MACHINE) and BASH is the path
//! that started the shell.
//!
//! "sh" reads a command (a line, or a compound command's lines) with dash's
//! grammar first, and once more with bash's when that is a syntax error or
//! when a construct dash does not have was met on the way (`Parser.bash_seen`:
//! `<<<`, `|&`, `;&`, `<( )`, `[[`, arrays, `+=`, `${x:1}` and the like, `for ((`,
//! `function`, `select`, `coproc`, `time`); when both fail the error is dash's.
//! `(( ))` is the one that is read both ways: arithmetic, and (`alt`) the two
//! nested subshells dash makes of it; at run time dash's reading is taken when
//! its first command is an assignment or a plain name that resolves, else the
//! arithmetic. The text of `(( ))`, `for (( ))`, `let` and `[[ -eq ]]` is always
//! bash's arithmetic (sh_arith.zig `evalExt`); of `$(( ))` it is dash's when dash
//! reads the expression, else bash's (variables whose text is an expression are
//! evaluated as such only under "bash").
//!
//! # The strict switch
//!
//! The rule above lets bash in wherever dash would report an error. A user who wants to know
//! that a script is portable needs the opposite, on request: `RZIG_SH_STRICT=1` in the
//! environment the shell is given when it starts (the value is exactly `1`; unset, empty, `0`,
//! `true` and anything else mean off). With it on, and the shell called by a name that is not
//! bash (`sh`, `dash`, `ash`), the shell is dash and nothing else: text that dash rejects is
//! rejected with dash's message and status at the point where dash rejects it, and nothing of
//! bash is there: not its grammar (`[[` is a word that is not found, `;&` is a syntax error,
//! `a=(1)`, `<<<`, `|&`, `<( )`, `function f {`, `for ((`, `((`, `select`, `coproc`, `time` and
//! `f-g()` are what dash makes of them), not its expansions (`${x:1}`, `${x/a/b}`, `${!x}` and
//! the rest are "Bad substitution", `$'..'` is a `$`, `{a,b}` stays), not its arithmetic
//! (`++`, `,`, `**`, bases, arrays: dash's operators only), not its built-ins (`source`, `let`,
//! `declare`, `typeset`, `mapfile`, `readarray`, `shopt`, `builtin`, `enable`, `caller`, `help`,
//! `history`, `fc`, `bind`, `complete`, `compgen`, `compopt`, `disown`, `suspend`, `logout`,
//! `pushd`, `popd`, `dirs` are "not found", and so is `[[` for `type` and `command -v`), not the
//! options and forms of the built-ins that dash has (`read -t`, `wait -n`, `kill -n`, `umask -p`,
//! `printf -v` and `%q`, `export -n`, `local -a`, `unset a[1]`, `exec -a`, `hash -t`, `trap` on
//! ERR DEBUG RETURN, `set -o` and `set -E` of bash's names and letters, `[ a == a ]`) and none of
//! its variables (RANDOM, UID, OSTYPE, BASH_VERSION ... stay unset, as under the lenient "sh").
//!
//! This is exactly the shell as it was before bash's work was added to it. It is one flag,
//! `Shell.strict`, with a copy in the parser (`Parser.strict`), read once at the start:
//! by `newWith` from the environment the shell is given (`state.strictEnv`) and cleared there
//! when the name is bash (`sh.zig` `run`, `exec.runShellScript`). A later assignment to the
//! variable inside the script changes nothing for that script; an exported change reaches
//! the shells the script starts as processes (a program or `sh -c`), which read their own
//! environment. A clone (a subshell, a command substitution, a pipeline stage), `eval`, `.`,
//! a trap and a function have their parent's flag. Called "bash" the switch does nothing: a
//! script with a `#!/bin/bash` line (or `#!/usr/bin/env bash`) started by a strict sh runs as
//! bash; a `#!/bin/sh` script or one with no `#!` line is strict (through the environment).
//!
//! It is consulted in few places: the parser reads one pass with dash's grammar and never
//! retries with bash's (`Parser.next`; the lexer's `;&` `;;&` `|&` `<<<` `<( )` `>( )` arrays
//! and `${ }` forms, and the parser's `[[` `for ((` `((` `function` `select` `coproc` `time` and
//! `+=` / `a[i]=` assignments each step aside); `${ }` of bash's forms are `.bad` and the
//! executor says "Bad substitution"; `$(( ))` is `arith.eval` and not `evalExt`; the built-in
//! table (`builtin.findFor`, `isKeywordFor`) hides bash's built-ins; and the built-ins that
//! take bash's forms where dash has an error (`wantsBash`, `needsBash`, `mentionsPseudo`,
//! `execOptions`, `fromName`) are asked `!sh.strict` first. `printf` and `test` are the applets
//! of that name; under the switch they run as `printf.runDash` (dash's status 2 and message for
//! an invalid directive, no length letters) and `test.runDash` (`==` is an unexpected
//! operator), with the message of dash (`NAME: LINE: printf: ...`).
//!
//! Tests: testdata/sh_strict.in is the 79 cases whose answer bash's work changed from
//! dash's into bash's (the originals, with `% RZIG_SH_STRICT=1`, generated from dash);
//! sh_strict_dash.in is what dash does with 115 more texts of bash's; sh_rule_strict.in is
//! every case of sh_rule.in with dash for reference (two of its texts rewritten so that dash
//! gives one answer on any host: `pushd` printed the working directory's name, `time` found the
//! host's program); sh_strict_hand.cases is the switch itself (the value, the names, scripts,
//! what the variable reaches, the messages). The gates `corpus` and `shstrict` run `sh -n` over
//! 1,768 and 2,028 real scripts with the switch on, against `dash -n`: 0 differ.
//! Differences left: dash has more to say about `printf` (`%a` is valid there, an invalid
//! directive is reported before the output of the directives that came before it) and `test`
//! (`[ ( a ) ]` is a syntax error there) than the applets of that name do; `kill -l` prints
//! the names in dash's layout there and here in one line; `;;&` in a `case` is a syntax error
//! in both, with a different token in the message.
//!
//! Done in stage 1: `[[ ]]` (sh_cond.zig; `=~` without BASH_REMATCH, stage 2 has it),
//! `(( ))`, `for (( ))` (also with `{ }`), `function f { }`, `function f () { }`,
//! `f-g () { }` (names with `- . : @ +` and digits), here-strings, `&>` and `&>>`
//! (as `>f 2>&1`), `|&` (as `2>&1 |`), `;&` and `;;&`, `$'...'` with all its
//! escapes (`\u` is UTF-8 only in a UTF-8 locale, else bash's `\uXXXX`), `$"..."`
//! (a double-quoted string), `==` and `<` `>` in `[ ]` and `test`, `time [-p]`
//! (the real time as measured, user and system times 0; TIMEFORMAT), `+=` on a
//! scalar, `let`, `source`, `shopt -s/-u/-q extglob`, `${v:o:l}` (on a scalar and
//! on `@` and `*`), `${v/p/r}` `//` `/#` `/%` (with `&` in the replacement),
//! `${v^}` `^^` `,` `,,`, `${v@Q}` `@U` `@L` `@u`, `${!v}`, bash's `echo`.
//! No fork, so: `time` runs the pipeline in this process and reports what it
//! measured; `(( ))`, `[[ ]]`, the here-string (a buffer, like a here-document)
//! and `&>` (both descriptors share one stream) need nothing of a child; `|&`
//! is a pipeline's stage whose standard error is the stage's output buffer; an
//! expansion error of bash's (`abortLine`) ends the command line and the shell
//! goes on with the next one (in a clone it ends the clone).
//!
//! Done in stage 2 (variables and expansion; sh_array.zig, sh_vars.zig, sh_decl.zig,
//! sh_read.zig, sh_brace.zig, sh_extglob.zig): indexed (sparse, negative subscripts
//! count from the end) and associative arrays, with every assignment form (`a=( )`
//! with `[k]=v` and `[k]+=v`, `a+=( )`, `a[i]=v`, `a[i]+=v`, `a+=v`), `${a[i]}`,
//! `"${a[@]}"` and `"${a[*]}"`, `${#a[@]}`, `${!a[@]}`, every `${...}` operator on
//! an element and on each element of a list (`${a[@]:o:l}` goes by subscript), `$a`
//! as `${a[0]}`, `unset a[i]`, arrays copied with the state for subshells (each
//! variable layer owns its arrays and copies one before it changes it:
//! sh_array.zig), the attributes of `declare`, `typeset` and `local` (`-a -A -i -l
//! -u -r -x -g -p -F`; `-i` makes assignments arithmetic and `+=` an addition),
//! `local` as bash has it (`local x` makes x unset in the function), `export` and
//! `readonly` in bash's forms (`export -n`, `declare -p` output), `set` listing
//! as bash writes it, `read` with no name (REPLY), `-a -d -n -N -u -t -s -p`,
//! `mapfile`/`readarray` (`-t -n -s -O -d -u`), BASH_REMATCH, `${!ref}` through a
//! name, an element, `$1`, `a[@]`, `${!prefix*}` and `${!prefix@}`, `${v@Q}` `@E`
//! `@U` `@L` `@u` `@a` `@A`, `${@#p}` and the other operators on each of `$@`
//! (under "bash": `${@-d}` on no parameters is `d`), brace expansion under
//! "bash" (lists, sequences with steps, zero padding and letters, nesting, the
//! results not expanded again, an ambiguous redirect), the bash variables
//! (RANDOM SRANDOM SECONDS EPOCHSECONDS EPOCHREALTIME BASHPID HOSTNAME HOSTTYPE
//! OSTYPE MACHTYPE UID EUID SHLVL BASHOPTS SHELLOPTS BASH_VERSINFO as an array, and
//! FUNCNAME BASH_SOURCE BASH_LINENO PIPESTATUS made from the call stack), bash's
//! arithmetic on array elements (`a[i]++`), with numbers that wrap and `$((a[i]))`,
//! extended glob groups (sh_extglob.zig; in `[[ ]]` always, in `case`, `${v#p}` and
//! `${v/p/r}` and pathname expansion after `shopt -s extglob`) and the options
//! `extglob nullglob dotglob nocaseglob failglob nocasematch globstar`
//! (`state.Shopt`, the one place they live; stage 3 added the other options and honours globstar).
//! No fork, so: an array is a pointer in a variable of the shell's table that a
//! clone (a subshell, `$( )`, a pipeline stage) copies before it writes; the
//! stages of a pipeline run one after the other, so PIPESTATUS is the list of the
//! statuses they gave; a `read` or `mapfile` in a stage reads the stage's buffer;
//! `SECONDS` counts from the shell's start and a subshell has the same count;
//! `BASHPID` is the process's id, the same in a subshell as `$$`; RANDOM is one
//! sequence for the whole shell and its copies (`RANDOM=n` does not seed it);
//! brace expansion, extended globs and the arrays need nothing of a child.
//!
//! Done in stage 3 (built-ins, options, and what runs; sh_opts.zig, sh_printf.zig, sh_dirs.zig,
//! sh_procsub.zig, sh_select.zig, sh_trap.zig, sh_misc.zig, sh_print.zig):
//!
//! - Options. `set -o` under "bash" lists bash's 27 names (`set -o NAME` and `+o` take them,
//!   an unknown one is status 2), `$-` is bash's string (`hB`, then the letters on, `c` for
//!   -c), SHELLOPTS follows, and the letters are bash's (`-E` errtrace, `-T` functrace, `-B`
//!   `-H` `-P` `-h` `-k` `-t`); under "sh" the listings and letters are dash's and bash's names
//!   and letters work where dash has none. `set -o pipefail` and PIPESTATUS (also of a single
//!   command: the stages run one after the other, so every status is known), `set -e` as bash
//!   5.3 has it (`[[ ]]`, `(( ))`, `!`, `&&`, `||`, functions, subshells; a command substitution
//!   does not inherit it unless `shopt -s inherit_errexit`, checked against bash), `set -P`
//!   (cd and pwd physical), `+B` (no brace expansion). `posix`, `hashall`, `histexpand`,
//!   `history`, `keyword`, `onecmd` are accepted, stored and shown, and change nothing.
//! - `shopt`: every option of bash 5.3 can be set, unset, queried (`-q`), listed (`shopt`, `-s`,
//!   `-u`, `-p`, `-o`, `-po`, with names or without) in bash's format; compat31 .. compat44
//!   clear each other, login_shell and restricted_shell cannot be changed. Honoured: extglob
//!   nullglob dotglob nocaseglob nocasematch failglob globstar (`**`: no directory, one or more,
//!   links are not followed, at the end of a pattern everything below; `a/**/` directories only),
//!   lastpipe (the last stage of a pipeline runs in the shell itself, with the pipe as its
//!   standard input), inherit_errexit, xpg_echo (echo's escapes), sourcepath (`source` and `.`
//!   look on PATH only when it is on). Stored only: all the others (expand_aliases among them:
//!   aliases are never expanded; checkwinsize, cmdhist, huponexit, progcomp ...).
//! - `printf -v NAME` (also `a[i]`, `-i`, read-only checks), `%q`, `%(fmt)T` (TZ, -1 now, -2 the
//!   shell's start), `%b` as before; under "sh" dash's printf stays, and an option (`-v`) or a
//!   format with `%q` or `%(` (which dash reports as invalid) is bash's. `echo` under "bash" has
//!   -n -e -E and (xpg_echo) escapes. `read` as in stage 2 (REPLY, -a -d -n -N -p -s -t -u):
//!   `-t N` never waits (a reply on a buffer or file is there or is not; -t 0 only polls).
//! - `pushd`, `popd`, `dirs` (+N -N -n -c -l -p -v, `~` for HOME, DIRSTACK), `type` (-t -a -p -P -f),
//!   `command -v/-V/-p` of several names, `builtin`, `enable` (lists; `-n` is status 1: this shell
//!   cannot disable a built-in), `hash` (-r -d -t -p -l; the table is kept and listed, a command
//!   is not looked up through it), `caller`, `help` (a short text), `history` and `fc` (no history),
//!   `bind` (no line editing), `complete` `compgen` `compopt` (specifications kept, nothing uses
//!   them), `disown`, `suspend`, `logout`, `jobs` (the background jobs not waited for), `fg` `bg`
//!   (no job control, status 1), `wait -n`, `wait -p`, `wait` with several ids and `%N`, `exec -a
//!   NAME`, `-c`, `-l`, `kill -n` and `kill -l` in bash's list (the signal numbers of Linux),
//!   `umask -p`, `alias` as `alias NAME='value'` under bash, `getopts` as bash counts OPTIND in a
//!   cluster of options, `source FILE ARGS` and `return` ending it, `return` outside a function
//!   (bash: a message and status 2 and the script goes on; under "sh" it ends the shell as in dash),
//!   `declare -f NAME` `declare -F` `declare -ft` and `export -f` (the function goes to programs
//!   as BASH_FUNC_NAME%% and a bash started by this one reads it back), `type` of a function writes
//!   its text (sh_print.zig writes the tree as bash does: `f () `, `{ `, four spaces, `;`).
//! - Traps ERR, DEBUG, RETURN with `set -E` and `set -T` (sh_trap.zig has when each runs), `trap -p`
//!   and the bare `trap` list as bash lists (`trap -- 'cmd' SIGINT`), `trap -l`; BASH_COMMAND (the
//!   command as bash writes it, kept by the trap that runs), `$_` (the last argument of the
//!   command that ended, empty after an assignment), LINENO in functions, sourced files and `eval`
//!   (numbered from the line of the `eval`).
//! - `select NAME in WORDS` (menu on standard error laid out as bash does, PS3, REPLY, COLUMNS, an
//!   empty reply shows the menu again, the end of input is a newline on standard output and
//!   status 1) and process substitution `<( )` and `>( )` (sh_procsub.zig).
//!
//! No fork, so: `<(cmd)` runs `cmd` to its end when the word is expanded (a temporary file in
//! TMPDIR holds the output and is the word; on unix a path a started program can open, a regular
//! file and not a pipe: `[ -p <(cmd) ]` is false; it is removed when the command that used it
//! has ended); `>(cmd)` is the path of an empty temporary file and `cmd` runs with that file as its
//! input after the command that used it has ended, its output going where the command's did, so in
//! `cmd > >(logger)` its output comes after the command's and `tee >(cmd)` sees all of the input
//! at once; the status of `cmd` is dropped as bash drops it; `diff <(a) <(b)` and `while read ...;
//! done < <(cmd)` and `mapfile -t a < <(cmd)` and `source <(cmd)` work. `wait -n` takes the first
//! background job not waited for: they have all run to their end (see above). `select` and `read`
//! take their lines from the shell's descriptor 0, a buffer or a file as well as a terminal. A
//! trap on a pipeline stage's DEBUG runs in the shell before the stages (so its output comes
//! first, as in bash); a RETURN trap of a sourced file runs after its frame is gone.
//!
//! Failing at run time with "not implemented yet: WHAT" and status 2: `coproc`, `{fd}>` redirections
//! (descriptors above 9 do not exist; no package of the corpus writes one), `${v@P}` `@K` `@k`,
//! `declare -n` and `local -n` (namerefs), `readonly -f`, `mapfile -C`, `[[ -N -O -G ]]`, `a[1]=x
//! cmd` and `a=(..) cmd` (an array assigned before a command); `declare -p` of the shell's own
//! variables (RANDOM, FUNCNAME, ...) says not found.
//! Not there and not failing: alias expansion (the one script of the corpus that sets
//! `shopt -s expand_aliases` defines an alias and uses it: `alias` stores it, the word is not
//! expanded), signals delivered to traps other than `kill -SIG $$`, the listing of `jobs` for a job
//! that has not ended, bash's text of `help` and the key bindings of `bind`.
//! Found by the independent check of this round (testdata/sh_rule.in, bash_adv_1..5.in):
//! under "sh" `time() { ..; }` and `coproc() { ..; }` define functions as dash does (a
//! function named `time` also keeps the word a command name for the rest of the
//! run: `Parser.time_func`); under "bash" `$?` is the status of the last command
//! substitution already expanded in the same command (`echo $(false) $?` prints 1;
//! dash and "sh" keep the old status), `${#@}` and `${#*}` are the number of parameters
//! (dash: the length of the joined text), `unset x` in a function reaches a `local x` of
//! an outer function and removes it (the value it hid shows through), `unset -f f` also
//! ends the export of `f`, `trap` in a subshell lists the parent's traps until the
//! subshell sets one, `${x@Z}` is status 1; in `"${v/pat/rep}"` a backslash and a
//! single quote in the pattern, a single quote in the replacement and `$'..'` quote as
//! bash has it, and a match of `${v//pat/rep}` that reaches the end of the text ends
//! the replacement (`${v//*/X}` is one X); `${-:0:1}` `${?:0:1}` `${$:0:1}` are substrings
//! of the special parameters. `${v//p/r}` on a long text is linear for a pattern
//! that always has the same length or starts with a plain byte.
//! Differences left (found by that check, not changed): dash's `.*` matches `.` and
//! `..` and `[^a]` is not a negation in dash; this shell's glob never lists `.` and `..`
//! and treats `^` as `!`, under both names (the dash-generated cases do not touch it);
//! `$LINENO` is a number here where the host's dash prints nothing; a bad `${x:}` is
//! a syntax error that stops the whole script here and a status 1 for that command in bash;
//! `${x@Z}` of an unset x is an error here and nothing in bash; `s+=x` on a string copies
//! the string each time (300000 appends take 25 s; 100000 take 2 s), `a[i]=v` for
//! falling indices is a sorted insert (20000 take 0.1 s); an array append is linear.
//! Known differences: bash's associative arrays list their keys in the order of
//! their hash table, this shell in the order they were set; `$v{1,2}` is `$v1
//! $v2` as bash has it only for a name written without braces; brace expansion
//! does not expand a `~` made by it other than at the start of the word;
//! `RANDOM=n` does not seed; a `$(` or a backquote inside an extended glob group
//! is not expanded (a message); under "sh" the text dash reads stays dash's even
//! where bash differs (`${@#p}` on the joined parameters, `$((--i))` as `-(-i))`,
//! numbers that saturate, `local x` that keeps the value, `read` of a bad name).
const std = @import("std");
const Io = std.Io;
const applet = @import("applet.zig");
const state = @import("sh_state.zig");
const parse = @import("sh_parse.zig");
const exec = @import("sh_exec.zig");
const sbo = @import("sh_opts.zig");

/// What the command line asked for.
pub const Startup = struct {
    options: state.Options = .{},
    /// With -c: the command string; else null (a script's text, or the
    /// reader).
    text: ?[]const u8 = null,
    /// The text comes from `ctx.in`.
    from_stdin: bool = false,
    /// `$0`.
    name0: []const u8,
    /// The positional parameters.
    params: []const []const u8 = &.{},
    /// The script's name when one was given.
    script: ?[]const u8 = null,
    /// Called "bash" (the name the applet was started by).
    bash: bool = false,
    /// RZIG_SH_STRICT=1 in the environment and not called bash.
    strict: bool = false,
};

/// The path that started this shell, for `$BASH`: the name when it is a
/// path, else where PATH has it, else the name.
fn bashPath(sh: *state.Shell, name: []const u8) []const u8 {
    if (exec.hasSlash(name)) return name;
    return (exec.findInPath(sh, name) catch null) orelse name;
}

pub const Start = union(enum) {
    /// Finished already: the status.
    exit: u8,
    go: Startup,
};

fn illegal(ctx: *applet.Ctx, what: []const u8) u8 {
    return ctx.usage("0: Illegal option {s}", .{what});
}

/// Reads the command line: options, then where the commands come from.
pub fn startup(ctx: *applet.Ctx, args: []const []const u8) anyerror!Start {
    var st: Startup = .{ .name0 = ctx.name, .bash = state.isBashName(ctx.name) };
    st.strict = !st.bash and state.strictEnv(ctx.env);
    var command = false;
    var stdin_mode = false;
    var i: usize = 0;
    while (i < args.len) {
        const a = args[i];
        if (a.len == 0 or (a[0] != '-' and a[0] != '+')) break;
        if (a.len == 1) {
            if (a[0] == '-') i += 1;
            break;
        }
        if (std.mem.eql(u8, a, "--")) {
            i += 1;
            break;
        }
        i += 1;
        const on = a[0] == '-';
        for (a[1..]) |c| switch (c) {
            'c' => command = on,
            's' => {
                stdin_mode = on;
                st.options.set(.stdin, on);
            },
            'l' => return .{ .exit = ctx.usage("a login shell (-l) is not implemented", .{}) },
            'o' => {
                if (i >= args.len) {
                    if (on) try st.options.listPlain(ctx.out) else try st.options.listCommands(ctx.out);
                    continue;
                }
                const name = args[i];
                i += 1;
                const o = (if (st.strict) state.fromNameDash(name) else state.fromName(name)) orelse return .{ .exit = ctx.usage("0: Illegal option -o {s}", .{name}) };
                if (o == .interactive and on) return .{ .exit = ctx.usage("an interactive shell (-i) is not implemented", .{}) };
                st.options.set(o, on);
            },
            else => {
                // bash's letters (`-E` is errtrace there); under sh dash's come first
                if (st.bash or (!st.strict and state.fromLetter(c) == null)) if (sbo.letterOpt(c)) |bo| {
                    st.options.set(bo, on);
                    continue;
                };
                const o = state.fromLetter(c) orelse return .{ .exit = illegal(ctx, &.{ a[0], c }) };
                if (o == .interactive and on) return .{ .exit = ctx.usage("an interactive shell (-i) is not implemented", .{}) };
                st.options.set(o, on);
            },
        };
    }
    const operands = args[i..];
    if (command) {
        if (operands.len == 0) return .{ .exit = ctx.usage("0: -c requires an argument", .{}) };
        st.text = try state.scriptText(ctx.arena, operands[0]);
        if (operands.len > 1) st.name0 = operands[1];
        if (operands.len > 2) st.params = operands[2..];
    } else if (stdin_mode or operands.len == 0) {
        st.from_stdin = true;
        st.params = operands;
    } else {
        st.script = operands[0];
        st.name0 = operands[0];
        st.params = operands[1..];
        // the shell's own standard input has these names too (a pipe's buffer is not a file)
        const is_stdin = std.mem.eql(u8, operands[0], "/dev/stdin") or std.mem.eql(u8, operands[0], "/dev/fd/0");
        const text = (if (is_stdin)
            ctx.in.allocRemaining(ctx.arena, .unlimited)
        else
            ctx.cwd.readFileAlloc(ctx.io, operands[0], ctx.arena, .unlimited)) catch |e| {
            // bash: `bash: nosuchfile: No such file or directory`; dash: `sh: 0: cannot open nosuchfile: ...`
            if (st.bash) {
                ctx.err.print("{s}: {s}: {s}\n", .{ ctx.name, operands[0], applet.errText(e) }) catch {};
                return .{ .exit = if (e == error.IsDir) 126 else 127 };
            }
            ctx.err.print("{s}: 0: cannot open {s}: {s}\n", .{ ctx.name, operands[0], applet.errText(e) }) catch {};
            return .{ .exit = 127 };
        };
        // a NUL cannot be part of a script: dash drops it
        if (std.mem.indexOfScalar(u8, text, 0) != null) {
            var kept: std.ArrayList(u8) = .empty;
            for (text) |c| if (c != 0) try kept.append(ctx.arena, c);
            st.text = kept.items;
        } else st.text = text;
        // Windows: CR LF line ends are line ends (state.scriptText)
        st.text = try state.scriptText(ctx.arena, st.text.?);
    }
    return .{ .go = st };
}

/// A parser over what the start-up says to read.
pub fn openParser(ctx: *applet.Ctx, st: *const Startup) parse.Parser {
    var p = if (st.text) |t| parse.Parser.initString(ctx.arena, t, 1) else parse.Parser.initReader(ctx.arena, ctx.in, 1);
    p.bash = st.bash;
    p.strict = st.strict;
    p.utf8 = state.utf8Locale(ctx.env.get("LC_ALL"), ctx.env.get("LC_CTYPE"), ctx.env.get("LANG"));
    return p;
}

/// The text of a syntax error, as dash prints it.
pub fn reportSyntax(ctx: *applet.Ctx, st: *const Startup, e: parse.SyntaxError) void {
    if (st.bash) return parse.writeBash(ctx.err, st.name0, st.text != null and st.script == null, e);
    ctx.err.print("{s}: {d}: {s}\n", .{ st.name0, e.line, e.msg }) catch {};
}

/// `-n`: parse everything, run nothing.
fn check(ctx: *applet.Ctx, st: *const Startup) anyerror!u8 {
    var p = openParser(ctx, st);
    while (true) {
        const next = p.next(ctx.arena) catch |e| switch (e) {
            error.Syntax => {
                reportSyntax(ctx, st, p.err.?);
                return p.err.?.status;
            },
            error.ReadFailed => return ctx.fail("{s}: read error", .{st.name0}),
            else => |other| return other,
        };
        if (next == null) return 0;
    }
}

pub fn run(ctx: *applet.Ctx, args: []const []const u8) anyerror!u8 {
    const start = try startup(ctx, args);
    const st = switch (start) {
        .exit => |code| return code,
        .go => |s| s,
    };
    if (st.options.get(.noexec)) return check(ctx, &st);
    // the outermost shell of the process notes where its stack starts
    var origin_mark: u8 = 0;
    if (exec.run_depth == 0) exec.noteOrigin(@intFromPtr(&origin_mark));
    exec.run_depth += 1;
    defer exec.run_depth -= 1;
    var g: state.Global = .{
        .arena = ctx.arena,
        .io = ctx.io,
        .ctx = ctx,
        .pid = state.processId(),
        .ppid = state.parentProcessId(),
    };
    const sh = try state.newRoot(&g, st.name0);
    sh.opts = st.options;
    sh.params = st.params;
    sh.bash = st.bash;
    sh.strict = st.strict;
    if (st.script) |script| {
        sh.base_src = script;
        sh.cur_src = script;
    }
    sh.c_string = st.text != null and st.script == null;
    if (st.bash) try state.setBashVars(sh, bashPath(sh, ctx.name));
    if (st.bash) try @import("sh_misc.zig").importFunctions(sh);
    var p = openParser(ctx, &st);
    const status = exec.finish(sh, exec.runStream(sh, &p, st.text == null or st.script != null)) catch |e| switch (e) {
        error.OutOfMemory => return e,
        else => blk: {
            ctx.warn("{s}", .{applet.errText(e)});
            break :blk 1;
        },
    };
    g.closeAll();
    // `exec > >(cmd)`: the commands of the process substitutions that stayed run now
    @import("sh_procsub.zig").finishPersistent(sh);
    g.closeAll();
    // the mask belongs to the process: leave it as this shell found it
    if (sh.umask_cur != sh.umask_parent) _ = @import("fsmode.zig").setUmask(sh.umask_parent);
    return status;
}

const cases = @import("casetest.zig");
const testtab = @import("sh_testtab.zig");

test "sh -n's cases" {
    try cases.runTableAs(@embedFile("testdata/sh.cases"), &run, &testtab.table, "bash", "sh");
    try cases.runTable(@embedFile("testdata/sh_hand.cases"), &run, &testtab.table);
}

test "sh's cases: expansion" {
    try cases.runTableAs(@embedFile("testdata/sh_expand.cases"), &run, &testtab.table, "bash", "sh");
}

test "sh's cases: redirections and here-documents" {
    try cases.runTable(@embedFile("testdata/sh_redir.cases"), &run, &testtab.table);
}

test "sh's cases: control flow, functions, set -e" {
    try cases.runTable(@embedFile("testdata/sh_flow.cases"), &run, &testtab.table);
}

test "sh's cases: built-ins" {
    try cases.runTableAs(@embedFile("testdata/sh_builtin.cases"), &run, &testtab.table, "bash", "sh");
}

test "sh's cases: programs, scripts, pipelines, subshells" {
    try cases.runTableAs(@embedFile("testdata/sh_exec.cases"), &run, &testtab.table, "bash", "sh");
}

test "sh's cases: hardening, quoting, splitting, expansion" {
    try cases.runTableAs(@embedFile("testdata/sh_w1.cases"), &run, &testtab.table, "bash", "sh");
    try cases.runTableAs(@embedFile("testdata/sh_w3.cases"), &run, &testtab.table, "bash", "sh");
}

test "sh's cases: hardening, autoconf and R-package fragments" {
    try cases.runTable(@embedFile("testdata/sh_w4.cases"), &run, &testtab.table);
}

test "sh's cases: hardening, syntax, redirections, pipelines, directories" {
    try cases.runTableAs(@embedFile("testdata/sh_w5.cases"), &run, &testtab.table, "bash", "sh");
}

test "sh's cases: hardening, set -e, traps, eval, dot, scripts" {
    try cases.runTableAs(@embedFile("testdata/sh_w6.cases"), &run, &testtab.table, "bash", "sh");
}

test "sh's cases: hardening, programs started by env and sh on the stage's streams" {
    try cases.runTable(@embedFile("testdata/sh_w7.cases"), &run, &testtab.table);
}

test "sh's cases: hardening, parsing corners, functions, built-ins" {
    try cases.runTableAs(@embedFile("testdata/sh_w8.cases"), &run, &testtab.table, "bash", "sh");
}

test "bash's cases: the words of bash's messages (and sh's, unchanged)" {
    try cases.runTable(@embedFile("testdata/bash_msg.cases"), &run, &testtab.table);
}

test "sh's cases: Windows rules (skipped elsewhere)" {
    try cases.runTable(@embedFile("testdata/sh_win.cases"), &run, &testtab.table);
}

test "sh's cases: fourth round, quoting, expansion, arithmetic" {
    try cases.runTableAs(@embedFile("testdata/sh_x1.cases"), &run, &testtab.table, "bash", "sh");
}

test "sh's cases: fourth round, control flow, functions, set -e, traps" {
    try cases.runTable(@embedFile("testdata/sh_x2.cases"), &run, &testtab.table);
}

test "sh's cases: fourth round, redirections, here-documents, read, getopts" {
    try cases.runTableAs(@embedFile("testdata/sh_x3.cases"), &run, &testtab.table, "bash", "sh");
}

test "sh's cases: fourth round, syntax, set -x, variables, cd, command, exec" {
    try cases.runTableAs(@embedFile("testdata/sh_x4.cases"), &run, &testtab.table, "bash", "sh");
}

test "sh's cases: fourth round, globbing, tilde, splitting, substitutions, arithmetic" {
    try cases.runTableAs(@embedFile("testdata/sh_x5.cases"), &run, &testtab.table, "bash", "sh");
}

test "sh's cases: fourth round, nested sh, scripts, traps, applets in pipelines" {
    try cases.runTable(@embedFile("testdata/sh_x6.cases"), &run, &testtab.table);
    try cases.runTable(@embedFile("testdata/sh_x7.cases"), &run, &testtab.table);
}

test "sh's cases: fourth round, parsing corners and statuses" {
    try cases.runTable(@embedFile("testdata/sh_x8.cases"), &run, &testtab.table);
}

test "sh's cases: fourth round, listings, here-docs, statuses, getopts" {
    try cases.runTable(@embedFile("testdata/sh_x9.cases"), &run, &testtab.table);
}

test "sh's cases: fourth round, test, printf, set -u, nested expansions, scripts, streams" {
    try cases.runTable(@embedFile("testdata/sh_x10.cases"), &run, &testtab.table);
    try cases.runTable(@embedFile("testdata/sh_x11.cases"), &run, &testtab.table);
}

test "sh's cases: fourth round, random programs, set -e, options of the built-ins" {
    try cases.runTable(@embedFile("testdata/sh_x12.cases"), &run, &testtab.table);
    try cases.runTable(@embedFile("testdata/sh_x13.cases"), &run, &testtab.table);
    try cases.runTable(@embedFile("testdata/sh_x14.cases"), &run, &testtab.table);
    try cases.runTableAs(@embedFile("testdata/sh_x15.cases"), &run, &testtab.table, "bash", "sh");
    // (the cases that are `bash` there, bash's answers where dash has an error, run as "sh")
    try cases.runTableAs(@embedFile("testdata/sh_x16.cases"), &run, &testtab.table, "bash", "sh");
    try cases.runTable(@embedFile("testdata/sh_x17.cases"), &run, &testtab.table);
}

/// A case file of bash's constructs: under the name bash, and again under the
/// name sh, where dash reports an error for them and the shell runs them as bash.
fn both(text: []const u8) !void {
    var failed = false;
    cases.runTable(text, &run, &testtab.table) catch {
        failed = true;
    };
    std.debug.print("-- the same cases under the name sh\n", .{});
    cases.runTableAs(text, &run, &testtab.table, "bash", "sh") catch {
        failed = true;
    };
    if (failed) return error.CasesFailed;
}

test "bash's cases: [[ ]]" {
    try both(@embedFile("testdata/bash_cond.cases"));
}

test "bash's cases: (( )), for (( )) and bash's arithmetic" {
    try both(@embedFile("testdata/bash_arith.cases"));
}

test "bash's cases: function forms" {
    try both(@embedFile("testdata/bash_func.cases"));
}

test "bash's cases: here-strings and |&" {
    try both(@embedFile("testdata/bash_redir.cases"));
}

test "bash's cases: ;& and ;;& in case" {
    try both(@embedFile("testdata/bash_case.cases"));
}

test "bash's cases: ${...} forms" {
    try both(@embedFile("testdata/bash_param.cases"));
}

test "bash's cases: +=, let, source, braces that are not expansions" {
    try both(@embedFile("testdata/bash_misc.cases"));
}

test "bash's cases: what real scripts write" {
    try both(@embedFile("testdata/bash_real.cases"));
}

test "bash's cases: syntax (-n)" {
    try both(@embedFile("testdata/bash_syntax.cases"));
}

test "bash's cases: time, and what parses and is not implemented yet" {
    try both(@embedFile("testdata/bash_hand.cases"));
}

test "bash's cases: what the name decides (each case has its dash twin)" {
    try cases.runTable(@embedFile("testdata/bash_only_redir.cases"), &run, &testtab.table);
    try cases.runTable(@embedFile("testdata/bash_only_quote.cases"), &run, &testtab.table);
    try cases.runTable(@embedFile("testdata/bash_only_vars.cases"), &run, &testtab.table);
    try cases.runTable(@embedFile("testdata/bash_hand_only.cases"), &run, &testtab.table);
}

test "bash's cases: indexed arrays" {
    try both(@embedFile("testdata/bash_array.cases"));
}

test "bash's cases: associative arrays" {
    try both(@embedFile("testdata/bash_assoc.cases"));
}

test "bash's cases: ${...} on arrays, indirection, ${!prefix*}, ${v@X}" {
    try both(@embedFile("testdata/bash_arrayparam.cases"));
}

test "bash's cases: declare, typeset" {
    try both(@embedFile("testdata/bash_declare.cases"));
}

test "bash's cases: declare, local, export, readonly, set, unset (bash only)" {
    try cases.runTable(@embedFile("testdata/bash_declare_bash.cases"), &run, &testtab.table);
}

test "bash's cases: brace expansion (bash only)" {
    try cases.runTable(@embedFile("testdata/bash_brace.cases"), &run, &testtab.table);
}

test "bash's cases: extended glob patterns" {
    try both(@embedFile("testdata/bash_extglob.cases"));
}

test "bash's cases: BASH_SOURCE, FUNCNAME and the variables bash keeps (bash only)" {
    try cases.runTable(@embedFile("testdata/bash_vars.cases"), &run, &testtab.table);
}

test "bash's cases: read, mapfile" {
    try both(@embedFile("testdata/bash_read.cases"));
}

test "bash's cases: arithmetic with arrays and bash's operators" {
    try both(@embedFile("testdata/bash_arith2.cases"));
}

test "bash's cases: arithmetic and read as bash's own (bash only)" {
    try cases.runTable(@embedFile("testdata/bash_misc_bash.cases"), &run, &testtab.table);
}

test "bash's cases: what real scripts write with arrays and variables" {
    try cases.runTable(@embedFile("testdata/bash_real2.cases"), &run, &testtab.table);
}

test "bash's cases: shopt options" {
    try both(@embedFile("testdata/bash_shopt.cases"));
}

test "bash's cases: brace expansion, bash variables and local by the name" {
    try cases.runTable(@embedFile("testdata/bash_only_vars2.cases"), &run, &testtab.table);
}

test "bash's cases: set -e, pipefail, the ERR trap" {
    try both(@embedFile("testdata/bash_errexit.cases"));
}

test "bash's cases: what the name decides in the options (each case has its dash twin)" {
    try cases.runTable(@embedFile("testdata/bash_only_opts.cases"), &run, &testtab.table);
    try cases.runTable(@embedFile("testdata/bash_only_traps.cases"), &run, &testtab.table);
    try cases.runTable(@embedFile("testdata/bash_only_shopt.cases"), &run, &testtab.table);
    try cases.runTable(@embedFile("testdata/bash_only_dirs.cases"), &run, &testtab.table);
    try cases.runTable(@embedFile("testdata/bash_only_builtins.cases"), &run, &testtab.table);
    try cases.runTable(@embedFile("testdata/bash_only_builtins2.cases"), &run, &testtab.table);
}

test "bash's cases: shopt, every option and the ones that are honoured" {
    try both(@embedFile("testdata/bash_shopt2.cases"));
}

test "bash's cases: printf %q and %(..)T" {
    try both(@embedFile("testdata/bash_printf.cases"));
}

test "bash's cases: pushd, popd, dirs" {
    try both(@embedFile("testdata/bash_dirs.cases"));
}

test "bash's cases: process substitution" {
    try both(@embedFile("testdata/bash_procsub.cases"));
}

test "bash's cases: what is done in one process and differs from bash on purpose" {
    try both(@embedFile("testdata/bash_hand3.cases"));
}

test "bash's cases: what real scripts do with the built-ins of stage 3 (bash only)" {
    try cases.runTable(@embedFile("testdata/bash_real3.cases"), &run, &testtab.table);
}

test "bash's cases: select" {
    try both(@embedFile("testdata/bash_select.cases"));
}

test "bash's cases: traps, BASH_COMMAND, $_, LINENO" {
    try both(@embedFile("testdata/bash_traps.cases"));
}

test "bash's cases: the built-ins a script meets" {
    try both(@embedFile("testdata/bash_builtins.cases"));
}

test "bash's cases: help, history, complete, compgen and the jobs built-ins" {
    try both(@embedFile("testdata/bash_builtins2.cases"));
}

test "bash's cases: getopts, wait, exec, umask, kill, let, source, return" {
    try both(@embedFile("testdata/bash_builtins3.cases"));
}

test "bash's cases: declare -f and how bash writes a function" {
    try both(@embedFile("testdata/bash_declf.cases"));
}

test "the rule's two sides: dash's text stays dash's under sh, dash's errors are bash's" {
    try cases.runTableAs(@embedFile("testdata/sh_rule.cases"), &run, &testtab.table, "bash", "sh");
    try cases.runTableAs(@embedFile("testdata/sh_rule_hand.cases"), &run, &testtab.table, "bash", "sh");
}

test "the strict switch: the originals of what bash's work changed, as dash answers them" {
    // (the same texts as the cases of sh.in, sh_exec.in ... that say `bash` now, with dash's answers)
    try cases.runTable(@embedFile("testdata/sh_strict.cases"), &run, &testtab.table);
}

test "the strict switch: what dash does with the text bash adds" {
    try cases.runTable(@embedFile("testdata/sh_strict_dash.cases"), &run, &testtab.table);
}

test "the strict switch: the rule's cases, every one as dash" {
    try cases.runTable(@embedFile("testdata/sh_rule_strict.cases"), &run, &testtab.table);
}

test "the strict switch: the value, the names, scripts, what the variable reaches" {
    try cases.runTable(@embedFile("testdata/sh_strict_hand.cases"), &run, &testtab.table);
}

test "the strict switch: adversarial, bash behaviour out of a strict sh (every case as dash)" {
    try cases.runTable(@embedFile("testdata/sh_strict_adv.cases"), &run, &testtab.table);
}

test "the strict switch off: the lenient rule holds" {
    try cases.runTableAs(@embedFile("testdata/sh_lenient_adv.cases"), &run, &testtab.table, "bash", "sh");
}

test "the strict switch changes nothing under the name bash" {
    try cases.runTable(@embedFile("testdata/sh_bashname_adv.cases"), &run, &testtab.table);
}

test "the R packages' build scripts' constructs, as sh and as bash" {
    try cases.runTableAs(@embedFile("testdata/sh_rpkg.cases"), &run, &testtab.table, "bash", "sh");
    try cases.runTable(@embedFile("testdata/sh_rpkg.cases"), &run, &testtab.table);
}

test "adversarial bash cases 1" {
    try cases.runTable(@embedFile("testdata/bash_adv_1.cases"), &run, &testtab.table);
}

test "adversarial bash cases 2" {
    try cases.runTable(@embedFile("testdata/bash_adv_2.cases"), &run, &testtab.table);
}

test "adversarial bash cases 3" {
    try cases.runTable(@embedFile("testdata/bash_adv_3.cases"), &run, &testtab.table);
}

test "adversarial bash cases 4" {
    try cases.runTable(@embedFile("testdata/bash_adv_4.cases"), &run, &testtab.table);
}

test "adversarial bash cases 5" {
    try cases.runTable(@embedFile("testdata/bash_adv_5.cases"), &run, &testtab.table);
}

test "the bash variables of each OS: OSTYPE, HOSTTYPE, MACHTYPE, UID, EUID, PPID, BASHPID, HOSTNAME" {
    const builtin = @import("builtin");
    var arena_state: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const r = try @import("sh_testutil.zig").run(arena, "bash -c 'echo \"$OSTYPE|$HOSTTYPE|$MACHTYPE|$UID|$EUID\"; [ \"$PPID\" -gt 0 ] && echo ppid; [ \"$BASHPID\" = \"$$\" ] && echo pid; [ -n \"$HOSTNAME\" ] && echo host; echo \"${BASH_VERSINFO[5]}\"'", "");
    try std.testing.expectEqual(@as(u8, 0), r.status);
    var it = std.mem.splitScalar(u8, r.out, '\n');
    var f = std.mem.splitScalar(u8, it.next().?, '|');
    const ostype = f.next().?;
    const hosttype = f.next().?;
    const machtype = f.next().?;
    const uid = f.next().?;
    const euid = f.next().?;
    try std.testing.expectEqualStrings("ppid", it.next().?);
    try std.testing.expectEqualStrings("pid", it.next().?);
    try std.testing.expectEqualStrings("host", it.next().?);
    try std.testing.expectEqualStrings(machtype, it.next().?);
    switch (builtin.os.tag) {
        .linux => {
            try std.testing.expectEqualStrings("linux-gnu", ostype);
            try std.testing.expect(std.mem.endsWith(u8, machtype, "-pc-linux-gnu"));
            try std.testing.expectEqualStrings(@tagName(builtin.cpu.arch), hosttype);
            try std.testing.expectEqual(std.os.linux.getuid(), try std.fmt.parseInt(u32, uid, 10));
        },
        .macos => {
            // darwin and the major release of the kernel, as bash on macOS says it; arm64, not aarch64
            try std.testing.expect(std.mem.startsWith(u8, ostype, "darwin"));
            _ = try std.fmt.parseInt(u32, ostype["darwin".len..], 10);
            try std.testing.expectEqualStrings(if (builtin.cpu.arch == .aarch64) "arm64" else "x86_64", hosttype);
            const want = try std.fmt.allocPrint(arena, "{s}-apple-{s}.", .{ hosttype, ostype });
            try std.testing.expect(std.mem.startsWith(u8, machtype, want));
            try std.testing.expectEqual(std.c.getuid(), try std.fmt.parseInt(u32, uid, 10));
            try std.testing.expectEqual(std.c.geteuid(), try std.fmt.parseInt(u32, euid, 10));
        },
        .windows => {
            // as bash of MSYS2 says it; the ids are the fixed 1000 of `id`
            try std.testing.expectEqualStrings("msys", ostype);
            try std.testing.expectEqualStrings(@tagName(builtin.cpu.arch), hosttype);
            try std.testing.expectEqualStrings(try std.fmt.allocPrint(arena, "{s}-pc-msys", .{hosttype}), machtype);
            try std.testing.expectEqualStrings("1000", uid);
            try std.testing.expectEqualStrings("1000", euid);
        },
        else => {},
    }
}

test {
    _ = @import("sh_state.zig");
    _ = @import("sh_lex.zig");
    _ = @import("sh_parse.zig");
    _ = @import("sh_arith.zig");
    _ = @import("sh_expand.zig");
    _ = @import("sh_exec.zig");
    _ = @import("sh_builtin.zig");
    _ = @import("sh_cond.zig");
    _ = @import("sh_array.zig");
    _ = @import("sh_vars.zig");
    _ = @import("sh_decl.zig");
    _ = @import("sh_read.zig");
    _ = @import("sh_brace.zig");
    _ = @import("sh_extglob.zig");
    _ = @import("sh_opts.zig");
    _ = @import("sh_printf.zig");
    _ = @import("sh_dirs.zig");
    _ = @import("sh_procsub.zig");
    _ = @import("sh_select.zig");
    _ = @import("sh_trap.zig");
    _ = @import("sh_misc.zig");
    _ = @import("sh_print.zig");
    _ = @import("winpath.zig");
}
