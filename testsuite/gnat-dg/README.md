gnat.dg for GNAT LLVM
=====================

`gnat_dg.py` runs `gnat.dg`, GCC's regression suite for GNAT, against GNAT
LLVM. The suite comes from the checkout in `llvm-interface/gcc`. It is written
for DejaGnu, which this doesn't need: the script interprets the directives the
suite uses.

It needs Python 3 and a built `llvm-interface`. It works in `work/TARGET` here,
which it erases first; `--work` changes that.

    ./gnat_dg.py

The host GNAT itself, as a control (a test that fails here too says nothing
about GNAT LLVM):

    ./gnat_dg.py --target gcc

Give patterns to run only some tests, and `--keep` to keep what they make:

    ./gnat_dg.py --keep 'aggr*' 'sso/*'

`-j` sets the number of tests that run at once. `--options` adds options to
those of each test, such as `--options=-O2`; the expected failures are for the
suite's own options, so more tests may fail then.

Tests
-----

As in GCC, every `.adb` file of `gnat.dg` is a test, even the bodies that other
tests use, and so is every `.ads` file of `gnat.dg/specs`. Those of
`gnat.dg/sso` run at six optimization levels, such as `sso/conv1-O2`. A test
without directives has to compile without any message.

What only GCC can do doesn't apply to GNAT LLVM:

- Checks of GCC's dumps (`scan-tree-dump` and so on), of the comments that
  `-dA` puts in the assembly output, and the diagnostics of its back end
  (`GCC_WARNINGS` in the script) are left out. The rest of the test still runs,
  and `results.txt` says what was left out.
- Tests that require something that only GCC has, such as `strub`, are
  `UNSUPPORTED`. So are those for which GNAT LLVM says that it doesn't support
  a feature: reverse storage order, and convention C++.

Results
-------

`work/TARGET/results.txt` has the outcome of each test, with the reason, and
`work/TARGET/tests/TEST/log` the commands and their output. The outcomes of
tests that fail say what went wrong, the worst if there are several: among
others, `CRASH` for the compiler, `RUN` and `OUTPUT` for the program,
`REJECTED` for an unexpected error, and `MISSING` for a diagnostic that was not
given. The script lists them all. A compiler that ends without an error
message and without an object file has crashed too.

`expected-native.txt` and `expected-gcc.txt` list the expected failures, with
their outcomes and causes, and how many tests are `UNSUPPORTED` for each
reason. The exit status is 1 if any other test fails, if one of these fails in
another way, or if more tests are unsupported. Expected failures that pass are
reported, but are not an error: remove them from the list.

A debug build of the compiler (`make build`) has assertions that a production
build (`make build-opt`) lacks. The results are the same now, but `biased_uc`,
`discr5` and `discr16` once failed only with a debug build, so CI runs both.

`vect8`, `vect9` and `vect10` have the option `-w`, which `gnatmake` rejects:
under DejaGnu they pass without being compiled. Here the compiler gets it.

Don't run it as root in a container: `lto8` and `test_prio` hang there, with
GCC's GNAT too ([GCC PR 126584](https://gcc.gnu.org/PR126584)). The `gcov` tests
need Clang's profiling runtime (`libclang-rt-21-dev` in Debian).
