# Alire packaging for GNAT-LLVM

Users: add the index and see its README for usage,

    alr index --add git+https://github.com/ovenpasta/alire-index-gnat-llvm --name gnat_llvm

Two crates make GNAT-LLVM usable from Alire:

- `gnat_llvm` - binary toolchain crate (provides `gnat` at its own version,
  e.g. `gnat=16.1.3`): the
  compiler, the native and all wasm32 runtimes, the Android ones (x86_64
  Linux), and (in release builds) a bundled static `clang` / `wasm-ld`. Defined
  here. There are binaries for Linux and macOS, x86_64 and aarch64 each.
- `adawebpack` - source crate with the Web API bindings; its manifest is
  `alire.toml` at the root of the adawebpack repository. It depends on
  `gnat_llvm` and selects the runtime.

## Files

- `make-dist.sh` - stage `llvm-interface/bin/llvm-*` and
  `llvm-interface/lib/gnat-llvm` (minus `obj-static`, symlinks
  dereferenced) into `out/gnat_llvm-<ver>-<arch>-<os>.tar.gz`, write the
  platform's manifest `[origin]` block, and generate an index in
  `out/index` (with a `file://` URL unless `URL_BASE` is set).
  `LLVM_PREFIX=...` also bundles clang, lld and llvm-ar; `WASI_SYSROOT=...`
  and `WASI_BUILTINS=...` bundle wasi-libc (wasm32-wasip1) and its
  compiler-rt builtins for linking WASI programs.
- `make-manifest.sh` - merge the template and one origin block per
  platform into the crate manifest (used by the release workflow).
- `gnat_llvm.toml.in` - toolchain crate manifest template.
- `hello_wasm/` - crate depending on `gnat_llvm` only, standalone
  `rts-wasm-eh`; `node run.mjs` prints and raises/catches an exception.
- `hello_wasi/` - crate depending on `gnat_llvm` only, `rts-wasm-wasi-eh`,
  linked with the bundled wasi-libc; `node run.mjs bin/hello_wasi.wasm`
  runs it under node:wasi (args, exception, file I/O, exit status 3).
- `hello_android/` - crate depending on `gnat_llvm` only, a command-line
  program for Android; see "Android" below.
- `hello_web/` - crate depending on `adawebpack` (path pin to the in-tree
  checkout); `alr exec -- node run.mjs` runs it with the real
  `adawebpack.mjs` glue and a minimal DOM stand-in.
- `../ci/build-llvm.sh`, `../ci/build-toolchain.sh`, `../ci/android-sdk.sh`
  and `../../.github/workflows/release.yml` - release builds, see below.

## Selecting a runtime

With adawebpack, the application sets the scenario variable in its
`alire.toml`:

```toml
[gpr-set-externals]
ADAWEBPACK_RUNTIME = "wasm-eh"   # wasm, wasm-eh, wasm-emcc, wasm-emcc-eh,
                                 # wasm-wasi-eh, and *-exnref EH variants
```

and takes target, runtime, compiler and linker switches from
`adawebpack.gpr`:

```ada
with "adawebpack.gpr";
project App is
   for Target use AdaWebPack'Target;
   for Runtime ("Ada") use AdaWebPack'Runtime ("Ada");
   package Compiler renames AdaWebPack.Compiler;
   package Binder is
      for Switches ("Ada") use ("-z");
   end Binder;
   package Linker is
      for Switches ("Ada") use AdaWebPack.Linker_Switches;
   end Linker;
end App;
```

The `*-exnref` runtimes also need `GNAT_WASM_EH=exnref` for the compiler:

```toml
[environment]
GNAT_WASM_EH.set = "exnref"
```

Linker switches are only provided for the standalone runtimes; emcc and
WASI applications are linked by `emcc` / `wasm-ld` after `gprbuild -c -b`.

Without adawebpack, use the `GNAT_LLVM_PREFIX` variable the toolchain
crate exports:

```ada
for Target use "llvm";
for Runtime ("Ada") use
  external ("GNAT_LLVM_PREFIX") & "/lib/gnat-llvm/wasm32/rts-wasm-eh";
```

Selecting a runtime by bare name (`"rts-wasm-eh"`) does not work: gprconfig
does not search the toolchain's `lib/gnat-llvm/wasm32` directory.

## macOS

The toolchain needs macOS 15 or later: the compiler has the runtime of the
GNAT that builds it, and GNAT-FSF-builds makes that for macOS 15. It also
needs Apple's Command Line Tools (`xcode-select --install`) for the linker and
the SDK, as Alire's `gnat_native` does.

A program is built for the macOS of the SDK, unless `MACOSX_DEPLOYMENT_TARGET`
names an older one, as with clang and with GNAT. The native runtime is built
for macOS 15.

The bundled `clang` is a script that asks `xcrun` where the SDK is, unless
`SDKROOT` is set, and then runs the real one, `clang-real`. Apple's own
`/usr/bin/clang` does the same. A clang that Apple did not build finds neither
the C headers nor `libSystem` without it.

The toolchain also has an `ar` and a `ranlib`, which are LLVM's. gprbuild takes
the ones in `PATH`, and Apple's `ranlib` drops the members of a library that are
not Mach-O, so a runtime for an embedded target would end up empty.

## Android

The Android runtimes need the user's Android NDK, r28 or later, in
`ANDROID_NDK`. gprbuild gets the target and the runtime from the runtime's
`android.cgpr`, which only has paths relative to itself:

```sh
export ANDROID_NDK=/path/to/android-ndk-r30
eval "$(alr printenv)"
alr build -- --config=$GNAT_LLVM_PREFIX/lib/gnat-llvm/aarch64-linux-android/rts-android/android.cgpr
```

`share/gnat-llvm/android/app` in the toolchain has the examples of apps. See
[BUILD-ANDROID.md](../../llvm-interface/BUILD-ANDROID.md).

`make-dist.sh` packages the Android runtimes that `make android` has built.
Build them with `ANDROID_CFLAGS=-O2`, as the releases, to leave out the debug
information.

## Local test

```sh
./make-dist.sh
alr index --add "$PWD/out/index" --name gnat_llvm_local
cd hello_wasm && alr build && node run.mjs
cd ../hello_web && alr build && alr exec -- node run.mjs
alr build -- -XADAWEBPACK_RUNTIME=wasm      # other runtimes
```

Alire installs a toolchain once per version, under a directory named after
the tarball hash. After regenerating the tarball with the same version,
delete `~/.local/share/alire/toolchains/gnat_llvm_<version>_*` and the
crate's `alire/` directory so `alr build` deploys the new one.

Remove the local index with `alr index --del gnat_llvm_local`.

**Never publish a locally built tarball.** It links the host's shared `libLLVM` /
`libclang-cpp` (and icu, libxml2, ...), so it only works on the build
machine, and the `.ali` files and debug information of its runtimes have the
paths of your directories. Releases come from `release.yml` only.

## Release builds

`.github/workflows/release.yml` runs on a `v*` tag (or manually) on
`ubuntu-22.04` (x86_64), `ubuntu-22.04-arm` (aarch64), `macos-26` (aarch64)
and `macos-26-intel` (x86_64):

1. GNAT and gprbuild from GNAT-FSF-builds (the binaries behind
   Alire's `gnat_native` / `gprbuild`): GNAT 15.2 on Linux (glibc 2.35
   baseline, so the toolchain runs wherever Alire's own GNAT does), and
   GNAT 16.1 on macOS, as 15.2 has no build for Apple Silicon.
2. `build-llvm.sh`: LLVM 21 + clang + lld, static, with the X86, AArch64,
   WebAssembly, ARM, RISC-V, AVR and MSP430 backends on every host, no
   zlib/zstd/libxml2/terminfo; cached between runs. On Linux GNAT's g++
   builds it, with libstdc++ linked statically. On macOS Apple's clang
   builds it, with the system's libc++; clang++ then also compiles the C++
   sources of GNAT-LLVM, and GNAT's g++ links the compiler without
   libstdc++.
3. `build-toolchain.sh sources compiler wasm`: GCC 16.1.0 + local patches,
   llvm-bindings, adawebpack and bb-runtimes; the Production compiler
   linked statically against LLVM; the native runtime; all wasm32 runtimes
   (legacy and exnref) with emsdk 5.0.2 and wasi-sysroot 34.
   On x86_64, `android-sdk.sh ndk` and `build-toolchain.sh android` then make
   the Android runtimes, without debug information. There is no NDK for
   aarch64 Linux.
4. `make-dist.sh` with the bundled LLVM tools and the release URL, then
   smoke tests of the standalone wasm32 (`hello_wasm`), WASI (`hello_wasi`)
   and native runtimes, and of code generation for each bundled backend
   (there are no runtimes for the embedded targets yet). `hello_android` is
   built for each ABI from the unpacked tarball, and run on the runner
   (x86_64) and under qemu (arm64); the real tests of Android are in
   `android.yml`.
5. The release job merges the per-platform origin blocks into
   `gnat_llvm-<version>.toml` and creates a draft GitHub release with the
   tarballs and the manifest.

After publishing the draft release, add its `gnat_llvm-<version>.toml` to
https://github.com/ovenpasta/alire-index-gnat-llvm under
`index/gn/gnat_llvm/`. Bump `CRATE_VERSION` in the workflow for every new
toolchain build (the last digit counts builds of the same GCC release).

The runtimes are built from the pushed adawebpack branch, not the local
checkout: push local adawebpack changes before tagging.
