GNAT LLVM
=========

[![release](https://github.com/ovenpasta/gnat-llvm/actions/workflows/release.yml/badge.svg)](https://github.com/ovenpasta/gnat-llvm/actions/workflows/release.yml)
[![ACATS native](https://github.com/ovenpasta/gnat-llvm/actions/workflows/acats-native.yml/badge.svg?branch=master)](https://github.com/ovenpasta/gnat-llvm/actions/workflows/acats-native.yml)
[![ACATS native -g](https://github.com/ovenpasta/gnat-llvm/actions/workflows/acats-native-g.yml/badge.svg?branch=master)](https://github.com/ovenpasta/gnat-llvm/actions/workflows/acats-native-g.yml)
[![ACATS gcc](https://github.com/ovenpasta/gnat-llvm/actions/workflows/acats-gcc.yml/badge.svg?branch=master)](https://github.com/ovenpasta/gnat-llvm/actions/workflows/acats-gcc.yml)
[![Android](https://github.com/ovenpasta/gnat-llvm/actions/workflows/android.yml/badge.svg?branch=master)](https://github.com/ovenpasta/gnat-llvm/actions/workflows/android.yml)
[![ACATS wasi](https://github.com/ovenpasta/gnat-llvm/actions/workflows/acats-wasi.yml/badge.svg?branch=master)](https://github.com/ovenpasta/gnat-llvm/actions/workflows/acats-wasi.yml)
[![gnat.dg](https://github.com/ovenpasta/gnat-llvm/actions/workflows/gnat-dg.yml/badge.svg?branch=master)](https://github.com/ovenpasta/gnat-llvm/actions/workflows/gnat-dg.yml)

This is an Ada compiler based on LLVM, connecting the GNAT front-end to the
LLVM code generator to generate LLVM bitcode for Ada and to open the LLVM
ecosystem to Ada.

Note that we are not planning on replacing any existing GNAT port that's
based on GCC: this project is meant to provide additional, not replacement,
GNAT ports.

You are welcome to experiment with this technology and provide
feedback on successes, usages, limitations, pull requests, etc.

- For more information on LLVM, see [llvm.org](https://llvm.org).
- For more information on GNAT, see [adacore.com](https://www.adacore.com).

Building
--------

To build GNAT LLVM from sources, follow these steps:

- First do a checkout of this repository and go to this directory:

      git clone https://github.com/ovenpasta/gnat-llvm.git
      cd gnat-llvm

- Then obtain a checkout of GCC 16.1.0 under the llvm-interface directory:

      git clone --branch releases/gcc-16.1.0 --depth 1 \
          https://github.com/gcc-mirror/gcc.git llvm-interface/gcc

  Apply the local GNAT patches (in `llvm-interface/patches/`):

      git -C llvm-interface/gcc apply ../patches/gcc-16-repinfo-accessors.patch
      git -C llvm-interface/gcc apply ../patches/gcc-16-allow-reraise-no-propagation.patch
      git -C llvm-interface/gcc apply ../patches/gcc-16-wasm-eh-raise-gcc.patch
      git -C llvm-interface/gcc apply ../patches/gcc-16-configurable-rts-library-finalization.patch
      git -C llvm-interface/gcc apply ../patches/gcc-16-android-aarch64-signal-pc.patch
      git -C llvm-interface/gcc apply ../patches/gcc-16-arm-clang-unwind-h.patch
      git -C llvm-interface/gcc apply ../patches/gcc-16-android-exetim-librt.patch
      git -C llvm-interface/gcc apply ../patches/gcc-16-android-sysdep.patch
      git -C llvm-interface/gcc apply ../patches/gcc-16-arm-clang-raise-gcc.patch
      git -C llvm-interface/gcc apply ../patches/gcc-16-android-arm-dorepr.patch
      git -C llvm-interface/gcc apply ../patches/gcc-16-android-abort-signal.patch
      git -C llvm-interface/gcc apply ../patches/gcc-16-android-x86_64.patch
      git -C llvm-interface/gcc apply ../patches/gcc-16-foreign-thread-tasks.patch
      git -C llvm-interface/gcc apply ../patches/gcc-16-interrupt-server-end.patch

  The first is a `Repinfo` accessor patch needed by GNAT-LLVM generally; the
  next two enable the WebAssembly exception-handling runtimes, and the fourth
  makes the binder finalize library-level objects on them. The next eight are
  for the Android runtimes (see `llvm-interface/ANDROID.md`): one makes
  exceptions raised from signals (such as a null dereference) work on aarch64
  Android, one lets Clang compile `tracebak.c` for ARM EHABI targets, one lets
  programs that use `Ada.Execution_Time` link, as Android has no `librt`, one
  makes `Ada.Calendar` know the local time zone and `Get_Immediate` not wait
  for the end of a line, one makes exception handlers work on ARM EHABI
  targets when Clang compiles `raise-gcc.c`, one keeps 32-bit Android from
  needing `fmaf` of the math library, one leaves `SIGABRT` to Android's crash
  reports, and one adds x86_64 Android. The last two are for all targets: a
  subprogram called by a thread that Ada didn't create waits for the tasks
  declared in it, and a program with an interrupt handler doesn't signal a
  thread that has ended, for which Android ends the program.

  then under non Windows systems:

      ln -s gcc/gcc/ada llvm-interface/gnat_src

  under Windows systems:

      mv llvm-interface/gcc/gcc/ada llvm-interface/gnat_src

- Obtain the Ada bindings for LLVM:

      git clone --branch llvm-21 https://github.com/AdaCore/llvm-bindings.git

  Note that there's no need to regenerate the bindings unless you change LLVM.

- Install a recent GNAT (and put it in your PATH).

- Install **LLVM 21** and **Clang 21** (21.1.x recommended)

  GNAT-LLVM requires LLVM 21 specifically - other versions (19, 20, 22, etc.)
  are **not supported** and will fail to build.

  The recommended way to install is via your distribution's LLVM 21 packages
  (e.g. `llvm21`, `clang21` on Arch Linux, or `llvm-21-dev`, `libclang-21-dev`
  on Debian/Ubuntu) or `brew install llvm@21` on macOS. You can also build
  LLVM 21 yourself with the options that suit your needs. You may want to use
  the lightly patched version that we maintain at
  https://github.com/AdaCore/llvm-project. GNAT LLVM checks for the presence
  of our patches at build time. After installing/building, make sure the LLVM
  21 bin directory containing `llvm-config` and `clang` is in your `PATH`.

  Alternatively, you can invoke make with an environment variable named 
  `LLVM_CONFIG` pointing to your `llvm-config` binary, this way the LLVM you
  intend to use does not need to be in your `PATH`.

      make LLVM_CONFIG=/some/path/to/llvm-config

  An alternative only suitable for core GNAT LLVM development on x86 native
  configurations is to use the following command, assuming you have CMake
  version >= 3.20 in your path:

      make llvm

- Finally build GNAT LLVM:

      make

  On systems where the Clang C++ API is packaged as `clang-cpp` rather than
  `clangBasic` (for example Arch Linux), use:

      make CLANG_LINK_LIB=clang-cpp

  If the built tools cannot locate LLVM shared libraries at runtime, pass
  `LD_LIBRARY_PATH` when invoking `make`:

      LD_LIBRARY_PATH=/usr/lib make

  If you build with an Alire-provided GNAT toolchain, remember that
  `llvm-interface/default.cgpr` can lock in whatever Ada/C/C++ drivers were
  detected when it was generated. If you need to switch toolchains, remove
  that file and rebuild.

  On some Linux distributions, Alire's linker selection may fail while
  linking against the LLVM/Clang static libraries. In that case, force `lld`
  instead of symlinking `ld`:

      rm -f llvm-interface/default.cgpr
      make CXXFLAGS=-fuse-ld=lld

  This creates a "ready to use" set of directories "bin" and "lib" under
  llvm-interface which you can put in your PATH:

    PATH=$PWD/llvm-interface/bin:$PATH

- If you want in addition to generate bitcode for the GNAT runtime, you can do:

      make gnatlib-bc

  This will generate `libgnat.bc` and `libgnarl.bc` in the `adalib` directory, along
  with `libgnat.a` and `libgnarl.a`.

Additional docs
---------------

- GCC 15 compiler migration notes: [llvm-interface/PORTING-GCC15.md](llvm-interface/PORTING-GCC15.md)
- Separate runtime packaging support: [llvm-interface/SEPARATE-RUNTIMES.md](llvm-interface/SEPARATE-RUNTIMES.md)
- WebAssembly runtime build workflow: [llvm-interface/BUILD-WASM.md](llvm-interface/BUILD-WASM.md)
- Ada programs and apps for Android: [llvm-interface/BUILD-ANDROID.md](llvm-interface/BUILD-ANDROID.md),
  and how the port works: [llvm-interface/ANDROID.md](llvm-interface/ANDROID.md)
- Running ACATS: [testsuite/gcc-acats/README.md](testsuite/gcc-acats/README.md)
- Running gnat.dg, GCC's regression suite for GNAT:
  [testsuite/gnat-dg/README.md](testsuite/gnat-dg/README.md)

Targets and Runtimes
--------------------

GNAT-LLVM supports several targets and runtime configurations.
All runtimes are installed under `llvm-interface/` after building.

| Target              | Make command                    | Output path                                  |
|---------------------|---------------------------------|----------------------------------------------|
| Native              | `make`                          | `lib/gnat-llvm/<triple>/rts-native/`         |
| ZFP                 | `make zfp`                      | `lib/gnat-llvm/<triple>/rts-zfp/`            |
| WASM standalone     | `make wasm`, `make wasm-eh`     | `lib/gnat-llvm/wasm32/rts-wasm[-eh]/`        |
| WASM Emscripten     | `make wasm-emcc`, `make wasm-emcc-eh` | `lib/gnat-llvm/wasm32/rts-wasm-emcc[-eh]/` |
| WASM WASI           | `make wasm-wasi-eh`             | `lib/gnat-llvm/wasm32/rts-wasm-wasi-eh/`     |
| Android             | `make android ANDROID_ABI=...`  | `lib/gnat-llvm/<triple>/rts-android/`        |
| CCG                 | `make ccg`                      | `lib/gnat-llvm/<triple>/rts-ccg/`            |
| LLVM bitcode        | `make gnatlib-bc`               | `.bc` files alongside native `adalib/`       |
| SymCC               | `make gnatlib-symcc-automated`  | `lib/gnat-llvm/<triple>/rts-native/`         |

**Native** is built by default and is auto-detected by the compiler.

**ZFP** (Zero Footprint Profile) targets bare-metal environments with no OS
support, tasking, or exceptions.

**WASM** builds require AdaWebPack (https://github.com/ovenpasta/adawebpack),
a separate repository checked out as `llvm-interface/adawebpack_src/`. There
are standalone runtimes (`rts-wasm`, `rts-wasm-eh`), runtimes on Emscripten's
libc (`rts-wasm-emcc`, `rts-wasm-emcc-eh`) and a WASI runtime
(`rts-wasm-wasi-eh`, for wasm32-wasip1). Select a runtime with `--RTS=`; see
[llvm-interface/BUILD-WASM.md](llvm-interface/BUILD-WASM.md) for details.

On WASM, Ada exceptions propagate for real (raise/catch across frames,
finalization, `Exception_Name`/`Message`/`Identity`) using native WebAssembly
exception handling, with the `-eh` runtimes: `make wasm-eh` (standalone),
`make wasm-emcc-eh` (Emscripten) or `make wasm-wasi-eh` (WASI, which needs a
wasi-libc sysroot in `WASI_SYSROOT`). The legacy `try`/`catch` encoding is the
default; set `GNAT_WASM_EH=exnref` to use the standardized exnref encoding
instead. The plain `rts-wasm` / `rts-wasm-emcc` runtimes stay
`No_Exception_Propagation` (local handlers only).

**Android** has a full runtime, tasking included, for Android 10 or later on
arm64-v8a, armeabi-v7a and x86_64, for command-line programs and for apps. It
needs the Android NDK; see
[llvm-interface/BUILD-ANDROID.md](llvm-interface/BUILD-ANDROID.md).

**CCG** (C Code Generator) translates Ada to C via LLVM IR. Activate with
the `CCG=1` environment variable, or name the compiler binary `c-*` (e.g.
`c-llvm-gnat1`). On success, produces a `.c` file instead of a `.o` file.
The `rts-ccg` runtime is a copy of `rts-native` compiled for CCG use.

**gnatlib-bc** builds the native runtime as LLVM bitcode, useful for
link-time optimization and program analysis.

**SymCC** builds the native runtime instrumented for symbolic execution.
Requires `libsymcc` from the SymCC project.

Usage
-----

- To run the compiler and produce a native object file:

      llvm-gcc -c file.adb

- To debug the compiler:

      gdb -args llvm-gnat1 -c file.adb

- To build a complete native executable:

      llvm-gnatmake main.adb

- To build a whole project:

      gprbuild -Pprj ...

- To generate LLVM bitcode (will generate a .bc file):

      llvm-gcc -c -emit-llvm file.adb

- To generate LLVM assembly (will generate a .ll file):

      llvm-gcc -c -S -emit-llvm file.adb

- To generate native assembly file (will generate a .s file):

      llvm-gcc -S file.adb

- To generate C code via CCG (will produce a .c file):

      CCG=1 llvm-gcc -c file.adb

Exceptions raised by a signal
-----------------------------

The runtime turns some signals into exceptions, such as `SIGSEGV` (an invalid
address or a stack overflow) into `Storage_Error`. As in GCC's GNAT, the
optimizer allows for them unless checks are suppressed with `-gnatp`;
`-fnon-call-exceptions` and `-fno-non-call-exceptions` override that. These
switches have no effect for WebAssembly, when generating C, or if the runtime
or restrictions rule out handling exceptions.

This only matters for errors that no check detects, because it is suppressed or
because the language has none. The checks that the language requires, for null
for example, don't need a signal. Known differences from GCC:

- The handler must be in a caller of the subprogram that gets the signal. One
  in the same subprogram may not be found, nor may one in a subprogram that the
  code was inlined into, depending on the calls around it. The same goes for
  finalization. So use `No_Inline` for the subprogram with the access. Reading
  an object to pass it by copy, or its tag for a dispatching call, is an access
  in the caller.
- An integer division by a zero that the optimizer can see, or of a dividend
  that it can, may give an arbitrary result instead of a signal, if its check is
  suppressed.
- With `-flto`, the linker optimizes again, without allowing for signals. With
  LLD, `-Wl,--lto-O1,-mllvm,-disable-nounwind-inference` avoids that, with
  less optimization.

As in GCC, a handler may not see the assignments that the subprogram with the
error made before it (RM 11.6).

Link-time optimization
----------------------

The optimizer is told which objects can't overlap, going by their types.
With LTO, that can be wrong for objects that several units access, such as
record components, library-level objects, and array components with a
representation other than that of their type: each unit may describe them under
another name, so the linker may reorder or delete accesses. Compile with
`-fno-strict-aliasing` for LTO.

License
-------

The GNAT LLVM tool is licensed under the GNU General Public License version 3
or later; see file `COPYING3` for details.

The support library and the examples for Android apps, in
`llvm-interface/android/app`, are licensed under the Apache License 2.0; see the
`LICENSE` file there.
