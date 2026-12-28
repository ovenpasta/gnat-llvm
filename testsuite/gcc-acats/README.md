ACATS 4 for GNAT LLVM
=====================

`gcc_acats.py` runs the ACATS 4 suite that comes with GCC (from the checkout in
`llvm-interface/gcc`) against GNAT LLVM. The `acats` directory at the top of
the repository is for AdaCore's internal driver and is not used.

It needs a host GNAT in `PATH`, Python 3, and a built `llvm-interface`. It
works in `work/TARGET` here, which it erases first; `--work` changes that.

Native:

    ./gcc_acats.py

WebAssembly, run under `node:wasi`:

    ./gcc_acats.py --target wasi \
      --rts ../../llvm-interface/lib/gnat-llvm/wasm32/rts-wasm-wasi-eh \
      --sysroot .../wasi-sysroot-34.0 \
      --builtins .../wasm32-unknown-wasip1/libclang_rt.builtins.a

The sysroot and builtins are those of wasi-sdk, the version in
`.github/workflows/release.yml`. `--builtins` is for a clang without its own
wasm32-wasip1 builtins, such as Debian's.

WebAssembly with an Emscripten runtime, linked by `emcc` and run under node:

    ./gcc_acats.py --target emcc --emcc .../emscripten/emcc \
      --rts ../../llvm-interface/lib/gnat-llvm/wasm32/rts-wasm-emcc-eh

`--emcc` defaults to `$EMCC`. For both wasi and emcc, the exception encoding
(legacy or exnref) follows from the runtime's name.

Android, run on a device or emulator through adb, with the runtime of `make
android`:

    ./gcc_acats.py --target android --adb "adb -s SERIAL"

`--adb` defaults to `$ADB`, or `adb`. Under WSL it may be the Windows
`adb.exe`. `--api` sets the API level to build for (default 29); `--rts`
chooses another runtime, such as the one for armeabi-v7a, and the target
follows from its directory.

For x86_64, `--on-host` links static executables and runs them here, on x86_64
Linux, without a device:

    ./gcc_acats.py --target android --on-host \
      --rts ../../llvm-interface/lib/gnat-llvm/x86_64-linux-android/rts-android

The tests are built here, `-j` at a time, and run on the device in batches of
up to 120, `--device-jobs` at a time (default 4), by `run_android.sh`. That
script gives each test its own directory and time limit, and its results come
back when the batch ends. `c394001`, which measures time, runs with nothing
else running (`RUN_ALONE`).

On the device, everything is in `/data/local/tmp/gnat-llvm-acats`
(`--device-dir`), which is deleted after each batch, and when the run fails or
is interrupted. A batch has at most 120 MB of programs, without their debug
information, and the run stops if the device has less than 1.5 GB free. If adb
fails, the batch starts again, up to 4 times; after that the run ends with an
error and without a `results.txt`. `kill -9` leaves the directory there, until
the next run.

With `--keep`, the programs stay in the work directory with their debug
information: about 3 GB for the whole suite.

The host GNAT itself, as a control (a test that fails here too says nothing
about GNAT LLVM):

    ./gcc_acats.py --target gcc

`-g` compiles the tests with debug information, and `-O` sets the
optimization level (default `-O2`).

Give chapters or test name prefixes to run only those: `./gcc_acats.py cb c954`.

Results
-------

`work/TARGET/results.txt` has the outcome of each test, and
`work/TARGET/tests/CHAPTER/TEST/TEST.log` the commands and output.
`UNSUPPORTED` means that the compiler rejected the test because the runtime
leaves out something it needs, such as tasking. It does not count as a failure,
so watch the number of such tests: 836 for WASI.

A test fails if it reports a failure or no result, or if it exits with an error
or hangs even after reporting success (`BADEXIT`, `TIMEOUT`). Three tests,
listed in `MUST_RAISE`, must instead end with an unhandled exception, shown in
the output. The exit status is 1 if any test fails.

`c394001` expects an aborted task to be terminated within a millisecond, and
fails now and then on a busy machine, with GCC's GNAT too. It only counts as failed
after five failures in a row (`FLAKY`).
