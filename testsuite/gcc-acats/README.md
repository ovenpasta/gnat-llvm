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
